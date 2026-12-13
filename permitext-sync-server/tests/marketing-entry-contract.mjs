import assert from "node:assert/strict";
import { readFile, mkdtemp, rm } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import vm from "node:vm";
import { parse } from "parse5";

const source = await readFile(new URL("../public/marketing/home.js", import.meta.url), "utf8");

function entry(search = "", hash = "", standalone = false, { device = {}, appLinks = [], hostname = "per.codes", appStorePreview = null } = {}) {
  const redirects = [];
  vm.runInNewContext(source, {
    URLSearchParams,
    location: { search, hash, hostname, replace: value => redirects.push(value) },
    matchMedia: () => ({ matches: standalone }),
    navigator: device, window: {},
    document: {
      querySelector: selector => selector === ".app-store-preview" ? appStorePreview : null,
      querySelectorAll: selector => selector === "[data-ios-app-link]" ? appLinks : []
    },
    addEventListener() {}
  });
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
const downloadPreview = { hidden: true };
entry("", "", false, { appStorePreview: downloadPreview });
assert.equal(downloadPreview.hidden, true, "Keep the App Store placeholder off the public page");
entry("", "", false, { hostname: "127.0.0.1", appStorePreview: downloadPreview });
assert.equal(downloadPreview.hidden, false, "Show the placeholder in the local preview");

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
  const missing = await fetch(base + "/missing-test-page", { headers: { accept: "text/html" } });
  assert.equal(missing.status, 404);
  assert.match(await missing.text(), /<h1>Page not found<\/h1>/);
  const wrongMethod = await fetch(base + "/sync/push", { headers: { accept: "text/html" } });
  assert.equal(wrongMethod.status, 405);
  for (const path of ["/homepage-original", "/homepage-columns", "/homepage-columns-three", "/homepage-norma"]) assert.equal((await request(path, 308)).headers.get("location"), "/");
  assert.match(home, /<script src="\/marketing\/home\.js[^"]*" defer>/);
  assert.doesNotMatch(home, /home-intro\.js|workspace-overview-carousel|showcase-evidence|127\.0\.0\.1:/);
  assert.doesNotMatch(home, /construction-notice|This site is still under construction/);
  assert.match(home, /<html lang="en">/);
  const styles = await (await request("/marketing/home-columns.css?v=20261209-home-columns")).text();
  assert.match(styles, /:root\s*\{\s*color-scheme:light;/);
  assert.match(styles, /@media\s*\(prefers-color-scheme:dark\)\s*\{\s*:root\s*\{\s*color-scheme:dark;/);
  assert.doesNotMatch(home, /data-theme="dark"|id="theme"|theme-toggle|permitext-norma-theme/);
  assert.doesNotMatch(source, /themeButton|localStorage/);
  assert.doesNotMatch(home, /noindex|homepage preview/);
  assert.doesNotMatch(home, /id="panel-track"|src="\/web\/app\.js/);
  assert.match(home, /id="get-pro" href="\/workspace\?intent=pro-checkout"/);
  assert.equal((await fetch(`${base}/pro`, { redirect: "manual" })).ok, false, "The intermediate Pro page is gone");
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
  const heroHeading = elements.find(element => element.tagName === "h1");
  const heroHeadingText = heroHeading.childNodes
    .flatMap(node => node.childNodes ?? [node])
    .map(node => node.value)
    .join("")
    .replace(/\s+/g, " ")
    .trim();
  assert.equal(heroHeadingText, "Find your way through NYC codes");
  const appStorePreview = elements.find(element => attrs(element).class === "app-store-preview");
  assert.equal(attrs(appStorePreview).hidden, "");
  const header = elements.find(element => element.tagName === "header");
  const [pricing, wordmark] = header.childNodes.filter(element => element.tagName === "a");
  assert.equal(pricing.childNodes[0].value, "Pricing");
  assert.equal(attrs(pricing).href, "#plans");
  assert.equal(wordmark.childNodes[0].tagName, "img");
  assert.equal(attrs(wordmark.childNodes[0]).alt, "Per Codes");
  assert.equal(attrs(wordmark.childNodes[0]).src, "/marketing/wordmark.svg");
  for (const html of [home, workspace, ...await Promise.all(
    ["/privacy", "/support", "/terms", "/refunds"].map(async path => (await request(path)).text())
  )]) {
    assert.equal(html.split('src="/marketing/wordmark.svg"').length - 1, 2);
    assert.ok(html.includes('href="/marketing/pc.svg"'));
  }
  for (const asset of ["wordmark", "pc"]) {
    const svg = await (await request(`/marketing/${asset}.svg`)).text();
    assert.match(svg, /#216740/);
    assert.match(svg, /#C6FFB8/);
    assert.match(svg, /prefers-color-scheme:dark/);
  }
  assert.equal(attrs(wordmark).href, "#overview");
  const headerActions = elements.find(element => element.tagName === "nav" && attrs(element).class === "header-actions");
  const headerLinks = headerActions?.childNodes.filter(element => element.tagName === "a") ?? [];
  assert.deepEqual(headerLinks.map(link => link.childNodes[0].value), ["Workspace", "Explore Per Codes"]);
  const [openWorkspaceLink] = headerLinks;
  assert.equal(attrs(openWorkspaceLink).href, "/workspace");
  const ids = elements.map(attrs).map(a => a.id).filter(Boolean);
  assert.equal(ids.length, new Set(ids).size, "No duplicate IDs");
  const columnControls = elements.filter(element => element.tagName === "button" && attrs(element).class === "column-control");
  assert.deepEqual(columnControls.map(control => attrs(control)["aria-controls"]), ["column-overview", "column-tour", "column-pricing"]);
  assert.deepEqual(columnControls.map(control => attrs(control)["aria-expanded"]), ["true", "false", "false"]);
  const tourTabs = elements.filter(element => attrs(element)["data-tour-view"]);
  assert.deepEqual(tourTabs.map(tab => attrs(tab)["aria-controls"]), ["how", "close-ups", "ios"]);
  const sample = elements.find(element => attrs(element).class === "workspace-sample");
  assert.equal(await (await request(attrs(sample).href)).text(), workspace);
  for (const element of elements) {
    const a = attrs(element);
    if (a.href?.startsWith("#")) assert(ids.includes(a.href.slice(1)), `Missing anchor ${a.href}`);
    if (a.src?.startsWith("/")) await request(a.src);
    if (a["data-preview"]?.startsWith("/")) await request(a["data-preview"]);
    for (const candidate of a.srcset?.split(",") || []) {
      const [url] = candidate.trim().split(/\s+/);
      if (url.startsWith("/")) await request(url);
    }
    if (element.tagName === "link" && a.href?.startsWith("/")) await request(a.href);
  }
  for (const path of ["/privacy", "/terms", "/refunds", "/support", "/web/styles.css", "/web/app.js", "/service-worker.js", "/web/manifest.webmanifest"]) await request(path);
  const manifest = await (await request("/web/manifest.webmanifest")).json();
  assert.equal(manifest.start_url, "/workspace");
  assert.equal(manifest.id, "/");
  assert.equal(elements.filter(e => e.tagName === "h1").length, 1);
  const mobileLinks = elements.filter(e => e.tagName === "a" && Object.hasOwn(attrs(e), "data-ios-app-link"));
  assert.equal(mobileLinks.length, 2);
  for (const device of [
    { userAgent: "Mozilla/5.0 (iPhone)", opensApp: true },
    { userAgent: "Mozilla/5.0 (Macintosh)", platform: "MacIntel", maxTouchPoints: 5, opensApp: true },
    { userAgent: "Mozilla/5.0 (Linux; Android)", opensApp: false }
  ]) {
    const appLinks = mobileLinks.map(link => ({ href: attrs(link).href, textContent: link.childNodes[0].value }));
    entry("", "", false, { device, appLinks });
    for (const link of appLinks) {
      assert.equal(link.href, device.opensApp ? "percodes-reader://per.codes/" : "#how");
      assert.equal(link.textContent, device.opensApp ? "Open Per Codes" : "Explore Per Codes");
    }
  }
  assert.doesNotMatch(home, /apps\.apple\.com|mailto:|Book a demo|Start free trial/);
  console.log("Permitext marketing entry passed: live HTTP routes, assets, anchors, legacy callbacks, and installed-app entry.");
} finally {
  await new Promise(resolve => server.close(resolve));
  await rm(temp, { recursive: true, force: true });
}
