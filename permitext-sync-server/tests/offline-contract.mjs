import "./offline-shell-coherence.mjs";
import assert from "node:assert/strict";
import { readFile, access } from "node:fs/promises";
import vm from "node:vm";
import {
  compareOfflineChapters,
  offlineAssetNamesForChapter,
  offlineFeatureMetadata
} from "../public/offline-storage.js";
import { researchProgressVersion } from "../public/research-progress.js";

const [html, app, offlineStorage, serviceWorker, manifest] = await Promise.all([
  readFile(new URL("../public/index.html", import.meta.url), "utf8"),
  readFile(new URL("../public/app.js", import.meta.url), "utf8"),
  readFile(new URL("../public/offline-storage.js", import.meta.url), "utf8"),
  readFile(new URL("../public/service-worker.js", import.meta.url), "utf8"),
  readFile(new URL("../public/manifest.webmanifest", import.meta.url), "utf8")
]);

assert(html.includes('rel="manifest"'), "Web app does not advertise its install manifest.");
const offlineCard = html.match(/<section\b[^>]*\bclass="[^"]*\bsettings-offline-card\b[^"]*"[^>]*>[\s\S]*?<\/section>/)?.[0];
assert(offlineCard, "Settings does not expose the offline-access card.");
assert.match(offlineCard, /aria-labelledby="settings-offline-title"/, "The offline-access card has no accessible heading reference.");
assert.match(offlineCard, /<h3\b[^>]*\bid="settings-offline-title"[^>]*>Offline<\/h3>/, "The offline-access card does not expose its current heading.");
assert.match(offlineCard, /class="settings-offline-status" role="status"/, "Offline download status is not announced.");
for (const action of ["download", "remove"]) {
  assert.match(offlineCard, new RegExp(`<button\\b[^>]*\\bclass="[^"]*\\bsettings-offline-${action}\\b[^"]*"[^>]*\\btype="button"[^>]*>[^<]+<\\/button>`), `The offline-access card has no labelled ${action} button.`);
}
assert(!html.includes('class="settings-pro-badge"'), "Offline access still renders a redundant Pro feature badge.");
assert(app.includes('offlineStatus.textContent = "Available with Pro."'), "Free users are not told that offline access requires Pro.");
assert.match(app, /offlineDownload\.hidden = !pro;[\s\S]*?if \(!pro\)[\s\S]*?Available with Pro\.[\s\S]*?return;/, "Free users should see a Pro availability notice without a duplicate upgrade button.");
assert(app.includes("isProAccount()"), "Offline access is not connected to the Pro entitlement.");
assert(app.includes("offlineAPI(path)"), "Network failures do not fall back to the offline code library.");
assert(
  offlineStorage.includes('navigator.serviceWorker.register("/service-worker.js", { scope: "/" })'),
  "Offline installation does not register a root-scoped service worker."
);
assert(
  offlineStorage.includes('fetchJSON(`/code/chapters?${publicPin}`') &&
    offlineStorage.includes('fetchJSON(`/code/libraries?${publicPin}`') &&
    offlineStorage.includes("?include=body") &&
    offlineStorage.includes("cacheOfflineAssets([...referencedAssetNames].sort()"),
  "Offline installation does not download the code index, trust metadata, and complete figure library."
);
assert(
  offlineStorage.includes("codeTrustProfiles: librariesPayload.codeTrustProfiles || []") &&
    offlineStorage.includes("librarySchemaVersion: offlineLibrarySchemaVersion") &&
    offlineStorage.includes('if (url.pathname === "/code/libraries")') &&
    offlineStorage.includes("codeTrustProfiles: metadata.codeTrustProfiles || []"),
  "Cold offline startup cannot recover the installed legal-source trust metadata."
);
assert(
  offlineStorage.includes("disableOfflineFeature") &&
    offlineStorage.includes("registration.unregister()"),
  "Losing Pro access does not remove offline storage and registration."
);
assert(
  app.includes('offlineRemove.addEventListener("click"') &&
    app.includes("await disableOfflineFeature();") &&
    !app.includes("await removeOfflineLibrary();"),
  "Removing a download does not unregister the offline service worker."
);
assert(
  offlineStorage.includes("saveOfflineSyncSnapshot") &&
    offlineStorage.includes("loadOfflineSyncSnapshot") &&
    app.includes('status: "offline"'),
  "Cold offline startup does not preserve the last synced Pro account snapshot."
);
assert(
  offlineStorage.includes('const notebookImagesStoreName = "notebook-images"') &&
    offlineStorage.includes("stageNotebookImage") &&
    offlineStorage.includes("markNotebookImageUploaded") &&
    offlineStorage.includes("saveNotebookDraft") &&
    offlineStorage.includes("saveNotebookProjectSnapshot") &&
    offlineStorage.includes("saveNotebookCardSnapshot") &&
    app.includes("flushPendingNotebookImages") &&
    app.includes('permitext:notebook-image-uploaded'),
  "Notebook images do not use the durable offline queue and draft reconciliation path."
);
assert(
  offlineFeatureMetadata.assetCacheName.includes(offlineFeatureMetadata.assetVersion) &&
    offlineStorage.includes("permitext-pro-code-assets-revision-${options.assetRevision}") &&
    serviceWorker.includes("permitext-pro-code-assets-revision-${requestedAssetRevision}") &&
    serviceWorker.includes("offlineAssetCacheName"),
  "Downloaded code figures are not isolated from disposable app-shell cache generations."
);
assert(
  serviceWorker.includes("cacheCoherentShell(cache)") &&
    serviceWorker.includes("event.waitUntil"),
  "A service-worker update can activate before its replacement shell is cached."
);
assert(serviceWorker.includes('cache.match(cacheKey)'), "Service worker has no cached app-shell fallback.");
assert.equal(JSON.parse(manifest).display, "standalone", "Manifest is not installable as a standalone app.");

function constantValue(source, name) {
  return source.match(new RegExp(`const ${name} = "([^"]+)";`))?.[1] || "";
}

assert.equal(
  constantValue(offlineStorage, "shellCacheName"),
  constantValue(serviceWorker, "shellCacheName"),
  "Offline storage and the active service worker use different shell cache generations."
);
assert.equal(
  offlineFeatureMetadata.shellCacheName,
  constantValue(serviceWorker, "shellCacheName"),
  "Exported offline metadata does not describe the active shell cache."
);
assert.equal(
  offlineFeatureMetadata.librarySchemaVersion,
  3,
  "Offline packages must identify complete paged bodies and the historical catalog."
);
const appShellURL = html.match(/<script src="([^\"]*\/app\.js\?v=[^\"]+)"/)?.[1];
const styleShellURL = html.match(/<link\b[^>]*\bdata-workspace-style\s+href="([^"]*\/styles\.css\?v=[^"]+)"/)?.[1];
assert(appShellURL && styleShellURL,"The served shell must identify its versioned app and styles.");
const appShellVersion = new URL(appShellURL, "https://offline.test").searchParams.get("v");
assert(
  app.includes(`./offline-storage.js?v=${appShellVersion}`) &&
    offlineStorage.includes(`/web/offline-storage.js?v=${appShellVersion}`),
  "The served app shell does not consistently reference the active shell asset generation."
);
assert(
  app.includes("v=${offlineFeatureMetadata.assetVersion}") &&
    offlineStorage.includes("?v=${offlineAssetVersion}"),
  "Legacy downloaded figures and rendered requests must retain their cache key."
);
await import("./code-figure-revision-client-contract.mjs");
await import("./offline-asset-revision-contract.mjs");

assert.deepEqual(
  offlineAssetNamesForChapter({
    sections: [{
      blocks: [
        { imageID: "equation-1.png" },
        { html: '<img src="../../assets/diagram-2.svg?legacy=1"><img src="data:image/png;base64,ignored">' },
        { imageID: "equation-1.png" }
      ]
    }]
  }).sort(),
  ["diagram-2.svg", "equation-1.png"],
  "Offline figure discovery missed or duplicated referenced chapter assets."
);

const unsortedChapters = [
  { id: 10, codePrefix: "BC", chapterNumber: "10" },
  { id: 2, codePrefix: "BC", chapterNumber: "2" },
  { id: 28, codePrefix: "AC", chapterNumber: "28" }
];
assert.deepEqual(
  unsortedChapters.sort(compareOfflineChapters).map((chapter) => `${chapter.codePrefix}-${chapter.chapterNumber}`),
  ["AC-28", "BC-2", "BC-10"],
  "Offline chapters are not ordered by code and numeric chapter number."
);

const listeners = new Map();
const navigationCacheWrites = [];
const shellPrecacheURLs = [];
const deletedCacheNames = [];
let cachedNavigationResponse = null;
let nextNetworkResponse = null;
let networkUnavailable = false;
const navigationFetchOptions = [];
const navigationCache = {
  async addAll(urls) {
    shellPrecacheURLs.push(...urls);
  },
  async match(key) {
    return String(key) === "/workspace" ? cachedNavigationResponse : { source: "cached-marketing" };
  },
  async put(key) {
    navigationCacheWrites.push(String(key));
    shellPrecacheURLs.push(String(key));
  }
};
vm.runInNewContext(serviceWorker, {
  URL,
  Promise,
  caches: {
    async open() {
      return navigationCache;
    },
    async keys() {
      return ["permitext-pro-shell-v222", offlineFeatureMetadata.assetCacheName];
    },
    async delete(name) {
      deletedCacheNames.push(name);
      return true;
    }
  },
  async fetch(_request, options) {
    if (networkUnavailable) throw new TypeError("Offline");
    navigationFetchOptions.push(options);
    return nextNetworkResponse || {
      ok: true,
      status: 200,
      headers: new Headers(),
      arrayBuffer: async () => new ArrayBuffer(0),
      text: async () => `<script src="${appShellURL}"></script>`,
      source: options?.cache === "no-cache" ? "current-network-shell" : "older-immutable-http-shell",
      clone() {
        return this;
      }
    };
  },
  self: {
    location: { origin: "https://permitext.test" },
    clients: { claim: async () => {}, matchAll: async () => [] },
    skipWaiting() {},
    addEventListener(type, listener) {
      listeners.set(type, listener);
    }
  }
});

let installCompletion;
listeners.get("install")({
  waitUntil(value) {
    installCompletion = Promise.resolve(value);
  }
});
await installCompletion;
navigationCacheWrites.length = 0;
navigationFetchOptions.length = 0;
assert(shellPrecacheURLs.includes("/workspace") && shellPrecacheURLs.includes("/") && shellPrecacheURLs.includes(appShellURL));
assert(shellPrecacheURLs.includes("/web/project-artifact-checkpoints.js?v=20260817-research-live-sync-v3"));
assert(shellPrecacheURLs.includes(styleShellURL));
assert(shellPrecacheURLs.includes(`/web/${app.match(/"\.\/(research-intent-state\.js\?v=[^"\s]+)"/)[1]}`));
assert(shellPrecacheURLs.includes(`/web/research-progress.js?v=${researchProgressVersion}`));
assert(shellPrecacheURLs.includes("/web/client-reliability.js?v=20260923-request-cancellation-v2"));
assert(shellPrecacheURLs.includes(`/web/${app.match(/"\.\/(workspace-state\.js\?v=[^"\s]+)"/)[1]}`));
assert(!shellPrecacheURLs.some((url) => url.includes("/web/workboard-assets/workboard.css")));
assert(shellPrecacheURLs.includes("/web/code-question-workspace.js?v=20261115-project-url-legacy-v3"));
assert(shellPrecacheURLs.includes("/web/code-question-client-state.js?v=20261115-project-url-state-v5"));
assert(shellPrecacheURLs.includes("/web/code-question-server.js?v=20260817-adaptive-research-answer-v1"));
assert(shellPrecacheURLs.includes("/web/code-question-legacy.js?v=20260806-code-question-legacy-v1"));
assert(shellPrecacheURLs.includes("/web/code-question-issue.js?v=20261206-homepage-brand-v2770"));
assert(shellPrecacheURLs.includes("/web/code-question-define.js?v=20260803-code-question-analyze-v3"));
assert(shellPrecacheURLs.includes("/web/code-question-evidence.js?v=20260807-code-question-phase5a-v1"));
assert(shellPrecacheURLs.includes("/web/code-question-analysis.js?v=20261206-homepage-brand-v2770"));
assert(shellPrecacheURLs.includes("/web/code-question-review.js?v=20261206-homepage-brand-v2770"));
assert(shellPrecacheURLs.includes("/web/fonts/ibm-plex-sans-variable-roman.woff2?v=1da12f0"));
assert(shellPrecacheURLs.includes("/web/fonts/ibm-plex-sans-variable-italic.woff2?v=1da12f0"));
assert(shellPrecacheURLs.includes("/web/fonts/source-serif-4-latin-wght-normal.woff2"));
assert(shellPrecacheURLs.includes("/web/fonts/source-serif-4-latin-wght-italic.woff2"));

let activationCompletion;
listeners.get("activate")({
  waitUntil(value) {
    activationCompletion = Promise.resolve(value);
  }
});
await activationCompletion;
assert.ok(deletedCacheNames.some((name) => name.startsWith("permitext-pro-shell-") && name !== offlineFeatureMetadata.shellCacheName));

function navigationResponse(path) {
  let response;
  listeners.get("fetch")({
    request: {
      method: "GET",
      mode: "navigate",
      url: `https://permitext.test${path}`
    },
    respondWith(value) {
      response = Promise.resolve(value);
    }
  });
  return response;
}

assert.equal(navigationResponse("/internal/"), undefined, "Internal navigation can overwrite the public app fallback.");
assert.equal(
  navigationResponse("/account/apple/callback"),
  undefined,
  "Authentication callback navigation can overwrite the public app fallback."
);
assert.equal(navigationResponse("/health"), undefined, "Health navigation can overwrite the public app fallback.");
assert.equal((await navigationResponse("/")).source, "current-network-shell");
assert.equal((await navigationResponse("/open/section/303")).source, "current-network-shell");
assert.deepEqual(
  navigationFetchOptions.map((options) => options?.cache),
  ["no-cache", "no-cache"],
  "Network-first shell navigation must revalidate any older immutable HTTP entry."
);
assert.deepEqual(
  navigationCacheWrites,
  ["/", "/workspace"],
  "Public app navigation does not refresh only the cached public app shell."
);
cachedNavigationResponse = { source: "cached-shell" };
nextNetworkResponse = { ok: false, status: 503 };
assert.equal((await navigationResponse("/workspace")).source, "cached-shell", "Resolved 503 navigation bypassed the offline shell.");

assert.equal((await navigationResponse("/")).source, "cached-marketing", "The homepage must never fall back to workspace HTML.");
for (const path of ["/web", "/web/", "/iphone", "/iphone/"]) {
  assert.equal((await navigationResponse(path)).source, "cached-marketing");
}
assert.equal((await navigationResponse("/workspace/")).source, "cached-shell");
assert.equal(JSON.parse(manifest).start_url, "/workspace");
assert.equal(JSON.parse(manifest).id, "/", "Installed app identity must survive the start URL change.");
assert.equal(navigationResponse("/support"), undefined);
networkUnavailable = true;
assert.equal((await navigationResponse("/workspace")).source, "cached-shell");
assert.equal((await navigationResponse("/open/section/303")).source, "cached-shell");
assert.equal((await navigationResponse("/")).source, "cached-marketing");
console.log("permitext offline contract passed");

// A removed marketing asset previously made worker installation fail while
// serviceWorker.ready remained pending indefinitely.
for (const path of [...serviceWorker.slice(serviceWorker.indexOf("const shellURLs"), serviceWorker.indexOf("self.addEventListener")).matchAll(/"(\/[^"\n]+)"/g)].map(match => match[1])) {
  if (path === "/" || path === "/workspace") continue;
  const file = path.split("?")[0].replace(/^\/web\//, "/");
  await access(new URL(`../public${file}`, import.meta.url)).catch(() => access(new URL(`../public${path.split("?")[0]}`, import.meta.url)));
}

const cachedShellURLs = new Set([...serviceWorker.slice(serviceWorker.indexOf("const shellURLs"), serviceWorker.indexOf("self.addEventListener")).matchAll(/"(\/[^"\n]+)"/g)].map(match => match[1]));
const cachedModuleImports = new Map();
for (const url of cachedShellURLs) {
  if (!url.startsWith("/web/") || !url.split("?")[0].endsWith(".js")) continue;
  const path = url.split("?")[0];
  const moduleSource = await readFile(new URL(`../public${path.replace(/^\/web\//, "/")}`, import.meta.url), "utf8")
    .catch(() => readFile(new URL(`../public${path}`, import.meta.url), "utf8"));
  const dependencies = [];
  for (const match of moduleSource.matchAll(/(?:from\s*|import\s*)["'](\.\/[^"']+)["']/g)) {
    const dependency = new URL(match[1], `https://offline.test${url}`);
    assert(cachedShellURLs.has(dependency.pathname + dependency.search), `Offline shell omitted static dependency ${dependency.pathname + dependency.search}`);
    dependencies.push(dependency.pathname + dependency.search);
  }
  cachedModuleImports.set(url, dependencies);
}
// A public download worker must not pull the app-release-specific account
// storage module into its graph. That cycle caused missing offline imports on
// unrelated app releases and loaded private storage code in the public worker.
const downloadWorkerURL = [...cachedModuleImports.keys()].find(url => url.startsWith('/web/downloaded-library-worker.js?'));
assert(downloadWorkerURL, 'Offline shell includes the download worker');
const pendingWorkerImports = [downloadWorkerURL], visitedWorkerImports = new Set();
while (pendingWorkerImports.length) {
  const url = pendingWorkerImports.pop();
  if (visitedWorkerImports.has(url)) continue;
  visitedWorkerImports.add(url);
  assert(!url.startsWith('/web/offline-storage.js'), 'Download worker metadata must remain independent of app/account storage');
  pendingWorkerImports.push(...(cachedModuleImports.get(url) || []));
}

const preparationSource = offlineStorage.slice(offlineStorage.indexOf("export async function prepareOfflineShell()"), offlineStorage.indexOf("export async function downloadOfflineLibrary(")).replace("export ", "");
function shellHarness({ state = "activated", neverRegisters = false, cacheFailure = false, discoverFailedUpdate = false, coherentCache = false } = {}) {
  const worker = new EventTarget(); worker.state = state;
  let writes = 0;
  const registration = { update: async () => { if (discoverFailedUpdate) { worker.state = "redundant"; registration.installing = worker; } }, installing: state === "activated" ? null : worker };
  const context = vm.createContext({
    navigator: { serviceWorker: { register: () => neverRegisters ? new Promise(() => {}) : Promise.resolve(registration), ready: Promise.resolve(registration) } },
    hasCoherentCachedShell: async () => coherentCache,
    cacheCoherentShell: async (cache) => cache.addAll(["/workspace"]),
    window: { caches: {} }, caches: { open: async () => ({ addAll: async () => { if (cacheFailure) throw new Error("missing shell asset"); writes += 1; } }) },
    shellCacheName: "test", shellURLs: ["/workspace"],
    setTimeout: (fn) => setTimeout(fn, neverRegisters ? 0 : 1000), clearTimeout
  });
  vm.runInContext(preparationSource, context);
  return { run: () => context.prepareOfflineShell(), worker, get writes() { return writes; } };
}
const successfulShell = shellHarness(); await successfulShell.run(); assert.equal(successfulShell.writes, 1);
const existingShell = shellHarness({ coherentCache: true }); await existingShell.run(); assert.equal(existingShell.writes, 0);
await assert.rejects(shellHarness({ state: "redundant" }).run(), /installation failed/);
await assert.rejects(shellHarness({ discoverFailedUpdate: true }).run(), /installation failed/);
await assert.rejects(shellHarness({ neverRegisters: true }).run(), /timed out/);
await assert.rejects(shellHarness({ cacheFailure: true }).run(), /missing shell asset/);
const delayedShell = shellHarness({ state: "installing" }); const shellPromise = delayedShell.run();
await new Promise(resolve => setImmediate(resolve)); assert.equal(delayedShell.writes, 0);
delayedShell.worker.state = "activated"; delayedShell.worker.dispatchEvent(new Event("statechange"));
await shellPromise; assert.equal(delayedShell.writes, 1);
console.log("Offline shell readiness passed: real asset files, complete import graph, activation, failure and timeout.");
