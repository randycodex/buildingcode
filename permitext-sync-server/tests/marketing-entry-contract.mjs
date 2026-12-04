import assert from "node:assert/strict";
import { readFile, mkdtemp, rm } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import vm from "node:vm";
import { parse } from "parse5";

const source = await readFile(new URL("../public/marketing/home.js", import.meta.url), "utf8");
function entry(search = "", hash = "", standalone = false) {
  const redirects = [];
  let dismissNotice;
  let cancelNotice;
  let brandFocused = false;
  const notice = {
    open: false,
    showModal() { this.open = true; },
    close() { this.open = false; },
    addEventListener(event, handler) { if (event === "cancel") cancelNotice = handler; },
    querySelector: selector => selector === ".construction-notice-backdrop"
      ? { addEventListener: (event, handler) => { if (event === "click") dismissNotice = handler; } }
      : null
  };
  vm.runInNewContext(source, {
    URLSearchParams,
    location: { search, hash, replace: value => redirects.push(value) },
    matchMedia: () => ({ matches: standalone }),
    navigator: {}, window: {},
    document: { querySelector: selector => ({
      ".construction-notice": notice,
      "header .brand": { focus: () => { brandFocused = true; } }
    })[selector] },
    addEventListener() {}
  });
  assert.equal(notice.open, true);
  let canceled = false;
  cancelNotice({ preventDefault: () => { canceled = true; } });
  assert.equal(canceled, true);
  assert.equal(notice.open, true);
  dismissNotice();
  assert.equal(notice.open, false);
  assert.equal(brandFocused, true);
  return redirects;
}
const homepageEntry = [];
assert.deepEqual(entry(), homepageEntry);
assert.deepEqual(entry("?utm_source=example", "#explore"), homepageEntry);
assert.deepEqual(entry("", "#ios-details"), homepageEntry);
assert.deepEqual(entry("", "", true), homepageEntry);
for (const parameter of ["checkout", "session_id", "package", "appleSignIn", "clerk_return", "organizationInvite", "detachedWorkboard", "enableCodeQuestionWorkspace"]) {
  assert.deepEqual(entry(`?${parameter}=example`, "#explore"), [`/workspace?${parameter}=example#explore`]);
}
assert.deepEqual(entry("", "#cq/example"), ["/workspace#cq/example"]);

const temp = await mkdtemp(join(tmpdir(), "permitext-marketing-test-"));
process.env.PERMITEXT_SYNC_DATA_PATH = join(temp, "store.json");
const { handleRequest } = await import("../app.mjs");
const server = createServer(handleRequest);
await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
const base = `http://127.0.0.1:${server.address().port}`;
async function request(path, status = 200) {
  const response = await fetch(`${base}${path}`, { redirect: "manual" });
  assert.equal(response.status, status, `${path} status`);
  return response;
}
try {
  const home = await (await request("/")).text();
  const workspace = await (await request("/workspace")).text();
  for (const path of ["/homepage-original", "/homepage-columns", "/homepage-columns-three", "/homepage-norma"]) assert.equal((await request(path, 308)).headers.get("location"), "/");
  assert.match(home, /FIND YOUR WAY THROUGH NYC CODES/);
  assert.match(home, /marketing\/home.js/);
  assert.match(home, /<dialog class="construction-notice"/);
  assert.match(home, /This site is still under construction/);
  assert.match(home, /aria-label="Dismiss construction notice"/);
  assert.match(home, /<html lang="en">/);
  assert.match(home, /:root\{color-scheme:light;/);
  assert.match(home, /@media\(prefers-color-scheme:dark\)\{:root\{color-scheme:dark;/);
  assert.doesNotMatch(home, /data-theme="dark"|id="theme"|theme-toggle|permitext-norma-theme/);
  assert.doesNotMatch(source, /themeButton|localStorage/);
  assert.doesNotMatch(home, /noindex|homepage preview/);
  assert.doesNotMatch(home, /id="panel-track"|src="\/web\/app\.js/);
  assert.match(workspace, /id="panel-track"/);
  assert.doesNotMatch(workspace, /marketing\/home/);
  for (const path of ["/web", "/web/", "/workspace/"]) {
    assert.equal((await request(`${path}?clerk_return=1&checkout=cancel`, 308)).headers.get("location"), "/workspace?clerk_return=1&checkout=cancel");
  }
  assert.equal(await (await request("/open/section/1026")).text(), workspace);
  const elements = [];
  function walk(node) { if (node.tagName) elements.push(node); for (const child of node.childNodes || []) walk(child); }
  walk(parse(home));
  const attrs = element => Object.fromEntries(element.attrs.map(({ name, value }) => [name, value]));
  const ids = elements.map(attrs).map(a => a.id).filter(Boolean);
  assert.equal(ids.length, new Set(ids).size, "No duplicate IDs");
  for (const element of elements) {
    const a = attrs(element);
    if (a.href?.startsWith("#")) assert(ids.includes(a.href.slice(1)), `Missing anchor ${a.href}`);
    if (a.src?.startsWith("/")) await request(a.src);
    if (element.tagName === "link" && a.href?.startsWith("/")) await request(a.href);
  }
  for (const path of ["/privacy", "/terms", "/refunds", "/support", "/web/styles.css", "/web/app.js", "/service-worker.js", "/web/manifest.webmanifest"]) await request(path);
  const manifest = await (await request("/web/manifest.webmanifest")).json();
  assert.equal(manifest.start_url, "/workspace");
  assert.equal(manifest.id, "/");
  assert.equal(elements.filter(e => e.tagName === "h1").length, 1);
  assert.equal(elements.filter(e => e.tagName === "a" && attrs(e).href === "#how").length, 3);
  assert.doesNotMatch(home, /apps\.apple\.com|mailto:|Book a demo|Start free trial/);
  console.log("Permitext marketing entry passed: live HTTP routes, assets, anchors, legacy callbacks, and installed-app entry.");
} finally {
  await new Promise(resolve => server.close(resolve));
  await rm(temp, { recursive: true, force: true });
}
