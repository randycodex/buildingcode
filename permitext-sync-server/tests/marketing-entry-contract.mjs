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
  for (const version of ["4k", "portrait", "4k-light", "portrait-light"]) {
    const url = "/marketing/tour-" + version + ".mp4";
    assert.ok(home.includes(url));
    const chunk = await fetch(base + url, { headers: { Range: "bytes=4-7" } });
    assert.equal(chunk.status, 206);
    assert.equal(chunk.headers.get("content-type"), "video/mp4");
    assert.equal(await chunk.text(), "ftyp");
  }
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
  const styles = await (await request("/marketing/home.css?v=20261218-brand")).text();
  assert.match(styles, /:root\s*\{\s*color-scheme:\s*light;/);
  assert.match(styles, /@media\s*\(prefers-color-scheme:\s*dark\)\s*\{\s*:root\s*\{\s*color-scheme:\s*dark;/);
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
  assert.match(heroHeading.childNodes[0].value, /NYC Codes/);
  const header = elements.find(element => element.tagName === "header");
  const [wordmark,openWorkspaceLink] = header.childNodes.filter(element => element.tagName === "a");
  assert.equal(wordmark.childNodes[0].tagName, "img");
  assert.equal(attrs(wordmark.childNodes[0]).alt, "Per Codes");
  assert.equal(attrs(wordmark.childNodes[0]).src, "/marketing/wordmark.svg");
  assert.equal(home.split('src="/marketing/wordmark.svg"').length - 1, 1);
  for (const html of [workspace, ...await Promise.all(
    ["/privacy", "/support", "/terms", "/refunds"].map(async path => (await request(path)).text())
  )]) {
    assert.equal(html.split('src="/marketing/wordmark.svg"').length - 1, 2);
    assert.ok(html.includes('href="/marketing/pc.svg"'));
  }
  for (const asset of ["wordmark", "pc"]) {
    const svg = await (await request(`/marketing/${asset}.svg`)).text();
    assert.match(svg, /#2C5F2D/);
    assert.match(svg, /#FFE77A/);
    assert.match(svg, /prefers-color-scheme:\s*dark/);
  }
  assert.equal(attrs(wordmark).href, "#top");
  assert.equal(attrs(openWorkspaceLink).href, "/workspace");
  const nav = header.childNodes.find(e => e.tagName === "nav");
  assert.deepEqual(header.childNodes.filter(element => element.tagName), [wordmark, openWorkspaceLink, nav]);
  const links = nav.childNodes.find(e => e.attrs && attrs(e).id === "section-links");
  const items = links.childNodes.filter(e => e.tagName);
  assert.deepEqual(items.map(item => item.tagName === "a" ? item.childNodes[0].value :
    item.childNodes.find(child => child.tagName === "button").childNodes[0].value),
    ["Product", "Workspace", "iPhone", "Library", "Pricing"]);
  const sectionLinks = items.flatMap(item => item.tagName === "a" ? [item] :
    item.childNodes.find(child => child.tagName === "div").childNodes.filter(child => child.tagName === "a"));
  const phoneGuides = ["projects", "reader", "search", "assistant", "calculator", "notes"].map(tool => "ios-" + tool);
  assert.deepEqual(sectionLinks.map(link => attrs(link).href),
    ["#film", "#features", "#project", "#search", "#assistant", "#calculator", "#notes", "#reports",
     "#ios", ...phoneGuides.map(id => "#" + id), "#library", "#regulations", "#plans"]);
  const ids = elements.map(attrs).map(a => a.id).filter(Boolean);
  assert.equal(ids.length, new Set(ids).size, "No duplicate IDs");
  assert.doesNotMatch(home, /homepage-columns|column-control|combined\.html|vertical\.html|localhost/);
  for (const id of ["overview","film","project","ios","pricing","plans","details"]) assert(ids.includes(id));
  const footer = elements.find(element => element.tagName === "footer");
  const footerPanel = footer.childNodes.find(e => e.attrs && attrs(e).class === "footer-panel");
  const footerNav = footerPanel.childNodes.find(element => element.tagName === "nav" && attrs(element)["aria-label"] === "Footer");
  const footerItems = footerNav.childNodes.find(element => element.tagName === "ul").childNodes.filter(element => element.tagName === "li");
  const [support, faqButton, accessibility] = footerItems.map(item => item.childNodes.find(element => element.tagName));
  assert.equal(attrs(support).href, "/support");
  assert.equal(attrs(accessibility).id, "access-link");
  const legal = elements.find(e => e.attrs && attrs(e)["aria-label"] === "Legal");
  assert.deepEqual(legal.childNodes.find(e => e.tagName === "ul").childNodes.filter(e => e.tagName === "li").map(li => attrs(li.childNodes[0]).href), ["/refunds", "/terms", "/privacy"]);
  assert.equal(faqButton.tagName, "button");
  assert.equal(faqButton.childNodes[0].value, "FAQ");
  const faq = elements.find(element => attrs(element).id === attrs(faqButton)["aria-controls"]);
  assert.equal(faq.tagName, "dialog");
  assert.equal(attrs(faq).open, undefined);
  const questions = faq.childNodes.find(element => element.attrs && attrs(element).class === "questions");
  assert.equal(questions.childNodes.filter(element => element.tagName === "details").length, 9);
  const overview = elements.find(element => attrs(element).id === "column-overview");
  assert.deepEqual(overview.childNodes.filter(element => element.tagName).map(element => attrs(element).id),
    ["overview", "film", "features", "project", "search", "assistant", "calculator", "notes", "reports"]);
  assert.ok(!ids.includes("web-gallery") && !ids.includes("detail-gallery"));
  const gallery = elements.find(element => attrs(element).id === "phone-gallery");
  const track = gallery.childNodes.find(node => node.attrs && attrs(node).class === "highlight-slides");
  assert.equal(track.childNodes.filter(node => node.tagName === "figure").length, 6);
  const project = elements.find(element => attrs(element).id === "project");
  assert.ok(project.childNodes.some(node => node.attrs && attrs(node).class === "reader-frame"));
  assert.equal(elements.filter(element => attrs(element).class === "detail-link").length, 0);
  for (const id of ["search", "assistant", "calculator", "notes", "reports", ...phoneGuides]) {
    const stepCount = phoneGuides.includes(id) ? 3 : 6;
    const guide = elements.find(element => attrs(element).id === id);
    const body = guide.childNodes.find(node => node.attrs && attrs(node).class === "walk-body");
    const [list, stage] = body.childNodes.filter(node => node.tagName);
    assert.equal(list.childNodes.filter(node => node.tagName).length, stepCount);
    assert.equal(stage.childNodes.filter(node => node.tagName).length, stepCount);
  }
  assert.equal(elements.filter(element => attrs(element).class === "splitter").length, 2);
  const preview = await request("/marketing/design-review.pdf");
  assert.equal(Buffer.from(await preview.arrayBuffer()).subarray(0, 5).toString(), "%PDF-");
  const comparison = elements.find(element => attrs(element).id === "features");
  assert.ok(!Object.hasOwn(attrs(comparison), "hidden"));
  assert.ok(!elements.some(element => attrs(element).class === "workflow-frame"));
  const tour = elements.find(element => attrs(element).id === "column-tour");
  assert.deepEqual(tour.childNodes.filter(element => element.tagName === "section").map(element => attrs(element).id), ["ios", ...phoneGuides, "library", "regulations"]);
  const modes = elements.find(element => attrs(element).class === "device-modes");
  assert.deepEqual(modes.childNodes.filter(element => element.tagName === "button").map(element => element.childNodes[0].value),
    ["Context", "Zoning", "Search", "Reader", "Notes", "Assistant"]);
  assert.equal(elements.filter(element => attrs(element).class === "plan-check").length, 10);
  const files = new Set(elements.map(attrs).map(a => a["data-shot"]).filter(Boolean));
  for (const name of ["notes", "search", "reader", "cited-answer"]) files.add("phone-" + name + ".webp");
  for (const size of ["", "1164/", "3104/"]) {
    for (const name of ["search","reader","assistant","calculator","notes","report-sheet","desktop","zoning","chapter"])
      files.add(size + name + ".webp");
  }
  for (const theme of ["", "light/"]) for (const file of files) {
    const image = await request("/marketing/screens/" + theme + file);
    assert.match(image.headers.get("content-type"), /^image\/webp/);
    await image.arrayBuffer();
  }
  for (const element of elements) {
    const a = attrs(element);
    if (a.href?.startsWith("#")) assert(ids.includes(a.href.slice(1)), `Missing anchor ${a.href}`);
    if (a.src?.startsWith("/")) await (await request(a.src)).body.cancel();
    if (a["data-preview"]?.startsWith("/")) await request(a["data-preview"]);
    for (const candidate of a.srcset?.split(",") || []) {
      const [url] = candidate.trim().split(/\s+/);
      if (url.startsWith("/")) await request(url);
    }
    if (element.tagName === "link" && a.href?.startsWith("/")) await request(a.href);
  }
  for (const path of ["/privacy", "/terms", "/refunds", "/support", "/legal.css", "/web/styles.css", "/web/app.js", "/service-worker.js", "/web/manifest.webmanifest"]) await request(path);
  const manifest = await (await request("/web/manifest.webmanifest")).json();
  assert.equal(manifest.start_url, "/workspace");
  assert.equal(manifest.id, "/");
  assert.equal(elements.filter(e => e.tagName === "h1").length, 1);
  assert.equal(elements.filter(e => attrs(e).class?.includes("phone-copy")).length, 2);
  assert.deepEqual(footerPanel.childNodes.filter(e => e.tagName).map(e => e.tagName), ["a", "nav", "nav", "small", "nav"]);
  assert.doesNotMatch(home, /apps\.apple\.com|mailto:|Book a demo|Start free trial/);
  console.log("Permitext marketing entry passed: live HTTP routes, assets, anchors, legacy callbacks, and installed-app entry.");
} finally {
  await new Promise(resolve => server.close(resolve));
  await rm(temp, { recursive: true, force: true });
}
