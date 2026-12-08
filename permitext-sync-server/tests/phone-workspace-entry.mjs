import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import vm from "node:vm";

const source = name => readFile(new URL(`../public/${name}`, import.meta.url), "utf8");
const [entry, html, worker, storage] = await Promise.all(
  ["workspace-entry.js", "index.html", "service-worker.js", "offline-storage.js"].map(source)
);
const bundleURL = html.match(/<template id="workspace-entry-module">\s*<script src="([^"]+)"/)?.[1];
assert.ok(bundleURL, "The full workspace module belongs in an inert template.");
const bootstrap = html.match(/<script defer src="(\/web\/workspace-entry\.js[^"]+)"/)?.[1];
assert.ok(bootstrap && worker.includes(bootstrap) && storage.includes(bootstrap), "Offline shells need their entry script.");
const noticeMedia = "(max-width: 767px) and (pointer: coarse)";
assert.ok(html.includes(`href="${bundleURL}" media="not all and ${noticeMedia}"`), "Preload the same bundle on supported viewports.");

async function visit(path = "/workspace", narrowTouch = true, persisted = new Map(), styles = []) {
  const location = new URL(path, "https://per.codes");
  const win = new EventTarget();
  const screen = Object.assign(new EventTarget(), {matches: narrowTouch});
  const button = new EventTarget();
  const status = {};
  const copies = [];
  const scripts = [];
  const navigator = {clipboard: {writeText: async url => copies.push(url)}};
  const elements = {
    "#workspace-entry-module": {content: {querySelector: () => ({src: bundleURL})}},
    "#copy-workspace-link": button, "#workspace-link-status": status
  };
  const storage = {getItem: key => persisted.get(key) || null};
  vm.runInNewContext(entry, {URL, location, navigator, window: win, localStorage: storage, sessionStorage: storage,
    matchMedia(query) { assert.equal(query,noticeMedia); return screen; },
    document: {querySelector: selector => elements[selector], querySelectorAll: () => styles,
      documentElement: {removeAttribute() {}}, createElement: () => ({}),
      head: {append(script) { assert.equal(script.type, "module"); scripts.push(script.src); }}}});
  await new Promise(resolve => setImmediate(resolve));
  return {location, win, screen, button, status, copies, scripts, navigator};
}

const phone = await visit();
assert.equal(phone.scripts.length, 0);
phone.button.dispatchEvent(new Event("click"));
await new Promise(resolve => setImmediate(resolve));
assert.deepEqual(phone.copies, ["https://per.codes/workspace"]);
assert.equal(phone.status.textContent, "Workspace link copied.");
delete phone.navigator.clipboard;
phone.button.dispatchEvent(new Event("click"));
assert.equal(phone.status.textContent, "https://per.codes/workspace");
phone.screen.matches = false;
phone.screen.dispatchEvent(new Event("change"));
phone.screen.dispatchEvent(new Event("change"));
phone.win.dispatchEvent(new Event("popstate"));
await new Promise(resolve => setImmediate(resolve));
assert.deepEqual(phone.scripts, [bundleURL]);
assert.deepEqual((await visit("/workspace", false)).scripts, [bundleURL]);

for (const path of ["/workspace?clerk_return=1", "/workspace?checkout=success", "/workspace?appleSignIn=1",
                    "/workspace?intent=pro-checkout", "/workspace#cq/example", "/detached-workboard", "/open/section/2152"]) {
  assert.deepEqual((await visit(path)).scripts, [bundleURL], path);
}
for (const key of ["permitext:webAccount:v1", "permitext:webWorkspace:v1", "permitext.proUpgradeIntent.v1"]) {
  assert.deepEqual((await visit("/workspace", true, new Map([[key, "saved"]]))).scripts, [bundleURL]);
}
for (const [event, dest] of [["hashchange", "#cq/example"], ["popstate", "?ref=example"]]) {
  const resting = await visit();
  resting.location.href = new URL(dest, resting.location).href;
  resting.win.dispatchEvent(new Event(event));
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(resting.scripts, [bundleURL]);
}
const pendingSheet = new EventTarget();
const desktop = await visit("/workspace", false, new Map(), [pendingSheet]);
assert.equal(pendingSheet.rel, "stylesheet");
assert.deepEqual(desktop.scripts, []);
pendingSheet.dispatchEvent(new Event("load"));
await new Promise(resolve => setImmediate(resolve));
assert.deepEqual(desktop.scripts, [bundleURL]);
console.log("Phone workspace notice, copy fallback, resize, navigation returns, provider callbacks and deep links passed.");
