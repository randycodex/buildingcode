import { createPublicCodeRevisionController, bindPublicCodeRevisionChecks } from "../public/public-code-revision.js";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { performance } from "node:perf_hooks";
import { gzipSync } from "node:zlib";
import vm from "node:vm";
import * as syncIdentity from "../public/sync-identity.js";

const source = await readFile(new URL("../public/app.js", import.meta.url), "utf8");
function between(start, end) { const a = source.indexOf(start); const b = source.indexOf(end, a + start.length); assert.ok(a >= 0 && b > a, `Missing ${start}`); return source.slice(a, b); }
const actualStart = between("async function start() {", "function renderWorkspaceLoadError(");
const catalogHelpers = between("function refreshVisibleReaderTrust()", "async function start() {");
const priorBlockingCatalog = `const [chapterPayload, libraryPayload] = await Promise.all([
  api("/code/chapters?view=startup"), api("/code/libraries")
]); chapters = chapterPayload.chapters || []; codeTrustProfiles = libraryPayload.codeTrustProfiles || [];`;
const priorStart = actualStart.replace("void loadStartupCatalogs();", priorBlockingCatalog);
assert.notEqual(priorStart, actualStart, "The shipped startup must launch optional catalog work without awaiting it.");
function delay(ms) { return new Promise((resolve) => setTimeout(resolve, ms)); }
function node() { return { dataset: {}, scrollLeft: 0, scrollWidth: 100, clientWidth: 100, addEventListener() {}, querySelectorAll: () => [] }; }
async function sample(start, { chapterMs = 120, trustMs = 200, failCatalogs = false, failProfile = false, quarantined = false, dismissed = false, pro = false, savedColumns = [], upgradeReturn = false, retainedUpgrade = false, namedProject = false } = {}) {
  const events = [];
  const issues = [];
  let firstWorkspaceAt;
  let catalogLoads = 0;
  let accessGate;
  const started = performance.now();
  const noop = () => {};
  const sandbox = {
    console: { warn: noop }, Promise, Map, Set, Math, Number, JSON,
    publicCodeRevision: createPublicCodeRevisionController({fetchRevision: async () => ({corpusRevision: "a".repeat(64)}), onInvalidate: noop}),
    URL, location: new URL("http://127.0.0.1/workspace"),
    detachedWorkboardRoute: false, detachedProjectWindow: false,
    pendingProjectWorkspaceLink:namedProject ? {slug:'synthetic-project'} : null, projectURLStartupReady:false,
    refreshProjectURLCatalog() {if(namedProject)events.push('project-url-catalog');},
    async applyProjectWorkspaceURL() {
      assert.ok(events.includes('auth-complete'));
      if(pro)assert.ok(events.includes('verify-complete'));
      events.push('project-url-start');await delay(10);
      context.pendingProjectWorkspaceLink=null;events.push('project-url-ready');
    },
    workspaceMigrationError: null, workspaceRestoreError: null, initialPersistedAccount: null,
    state: { readers: pro ? ["retired-reader"] : [], utilities: {}, trackScrollLeft: 0 }, track: node(),
    activeWorkspaceID: "workspace", workspaceAccessState: null,
    isProAccount: () => pro, captureAccountRequest: () => ({userID:"owner"}), isCurrentAccountRequest: () => true,
    workspaceAccessGateForRender(options) {
      if (!accessGate) {
        events.push("verify-start");
        context.workspaceAccessState = {workspaceID:"workspace",deferInitialPresentation:options.deferInitialPresentation};
        accessGate = {ready:delay(50).then(() => {
          context.state.readers = savedColumns;
          events.push("verify-complete");
        })};
      }
      return accessGate;
    },
    document: { visibilityState:'visible', addEventListener: noop, querySelector: (selector) => ["#collapse-all-columns", "#expand-all-columns"].includes(selector) ? node() : null, querySelectorAll: () => [] },
    window: { navigator:{onLine:true}, setInterval() { assert.fail('Startup must not restore idle version polling'); }, addEventListener: noop, matchMedia: () => ({ addEventListener: noop }) },
    bindPublicCodeRevisionChecks, bindReturnSyncChecks:noop, checkAndApplyActivityUpdates:noop, resumeActivityUpdate:noop, deferredActivityUpdate:null, projectUpdateEditingActivity:noop, retireWorkspaceLayoutSyncState:noop,
    localStorage: { getItem: () => null, removeItem: noop },
    api: async (path) => { catalogLoads += 1; await delay(path.includes("libraries") ? trustMs : chapterMs); if (failCatalogs) throw new Error("Synthetic public catalog failure"); return { chapters: [{ id: "chapter", codePrefix: "BC" }], codeTrustProfiles: [{ codePrefix: "BC" }] }; },
    bindImmediateUtilityControls: () => events.push("bind"),
    resumeClerkSignInReturn: async () => { events.push("auth-start"); await delay(20); events.push("auth-complete"); },
    renderWorkspace: async () => { assert.ok(events.includes("auth-complete"), "Clerk account restoration must finish before private rendering."); if (pro) assert.deepEqual(context.state.readers,savedColumns,"The first Pro render must use the verified layout, including an empty layout."); await delay(20); firstWorkspaceAt = performance.now() - started; events.push("workspace"); },
    codeQuestionWorkspaceEnabled: () => false,
    deepLinkedSectionIDFromLocation: () => "", organizationInvitationTokenFromURL: () => "",
    activeAccount: () => pro ? {userID:"owner"} : null,
    privateWorkspaceMigrationStatus: () => ({ status: quarantined ? "quarantined" : "complete" }),
    legacyWorkspaceNoticeDismissed: () => dismissed,
    presentWorkspaceIssue: (message) => issues.push(message),
    flushPendingSyncAndRender: async () => {}, flushCodeQuestionOutbox: async () => {},
    refreshNotebookPendingStatus: async () => {}, refreshEntitlementAfterCheckoutReturn: async () => {}, refreshOpenSettingsTrash: noop,
    incomingProUpgrade: upgradeReturn, readProUpgradeIntent: () => retainedUpgrade ? {} : null,
    setupAccountProfile: async () => {
      assert.ok(events.includes("workspace"), "Profile setup must follow usable workspace rendering.");
      events.push("profile");
      if (failProfile) throw new Error("Synthetic profile failure");
    },
    resumePendingResearchIntent: async () => { events.push("research-resume"); },
    resumePendingProSave: async () => { events.push("save-resume"); },
    resumeProUpgradeIntent: async () => { events.push("upgrade-resume"); }
  };
  for (const name of ["bindReaderToolbarButton", "saveWorkspaceResumeForRefresh", "restoreWorkspaceAfterRefresh", "syncReferenceReaderLayout", "flushSearchQueryPersistence", "flushResearchDraftPersistence", "openSavedColumnGroupsMenu", "updateConnectionStatus", "repositionActiveCustomSelect", "keepFocusedWorkspacePaneVisible", "scheduleVisibleReaderScrollIndicatorUpdates", "bindWorkspaceKeyboardNavigation", "stopForegroundSyncLoop", "startForegroundSyncLoop", "bindHorizontalWheelScroll", "openMobileMoreSheet", "consumeBrowserSectionURL", "renderReaderTrust", "refreshOpenProjectCalculations"]) sandbox[name] = noop;
  for (const name of ["addReaderButton", "toggleArchiveButton", "toggleSettingsButton", "workspaceActionsButton", "getProButton", "mobileMoreButton", "fitColumnsButton", "collapseReadersButton", "settingsButton"]) sandbox[name] = node();
  const context = vm.createContext(sandbox);
  vm.runInContext(`let chapters = []; let codeTrustProfiles = []; let codeTrustProfilesStatus = "loading"; let startupCatalogPromise = null; ${catalogHelpers} ${start} globalThis.startTest = start; globalThis.catalogState = () => ({chapters,codeTrustProfiles,codeTrustProfilesStatus,startupCatalogPromise});`, context);
  await context.startTest();
  const stateAtWorkspace = context.catalogState();
  if (stateAtWorkspace.startupCatalogPromise) await stateAtWorkspace.startupCatalogPromise;
  return { firstWorkspaceAt, events, issues, catalogLoads, stateAtWorkspace, finalState: context.catalogState(),urlStartupReady:context.projectURLStartupReady };
}
const before = await sample(priorStart);
const after = await sample(actualStart);
assert.ok(before.firstWorkspaceAt >= 230, "The recorded blocking startup must wait for the slow secondary catalog.");
assert.ok(after.firstWorkspaceAt < 110, "A secondary catalog must not block the usable shell.");
assert.ok(before.firstWorkspaceAt - after.firstWorkspaceAt > 100);
const expectedEvents = ["bind", "auth-start", "auth-complete", "workspace", "profile", "research-resume", "save-resume", "upgrade-resume"];
assert.deepEqual(after.events, expectedEvents);
assert.equal(after.catalogLoads, 2);
assert.equal(after.stateAtWorkspace.codeTrustProfilesStatus, "loading");
assert.equal(after.finalState.codeTrustProfilesStatus, "ready");
const namedProject = await sample(actualStart,{namedProject:true,pro:true});
assert.equal(namedProject.urlStartupReady,true);
assert.ok(namedProject.events.indexOf('verify-complete') < namedProject.events.indexOf('project-url-start'));
assert.ok(namedProject.events.indexOf('project-url-ready') < namedProject.events.indexOf('workspace'),
  'A named project URL resolves after account/layout verification and before private rendering');
const failed = await sample(actualStart, { failCatalogs: true });
assert.ok(failed.firstWorkspaceAt < 110, "Metadata failure must not become a failed private workspace load.");
assert.equal(failed.finalState.codeTrustProfilesStatus, "unavailable");
assert.equal(failed.finalState.startupCatalogPromise, null, "Failed metadata can be explicitly retried.");
const quarantined = await sample(actualStart, { quarantined: true });
assert.deepEqual(quarantined.events, expectedEvents);
assert.equal(quarantined.issues.length, 0, "Retained data alone must not prompt at startup; recovery follows verified account sync.");
const dismissedLegacy = await sample(actualStart, { quarantined: true, dismissed: true });
assert.equal(dismissedLegacy.issues.length, 0, "Dismissed legacy notices must not reappear at startup.");
const failedProfile = await sample(actualStart, { failProfile: true });
assert.deepEqual(failedProfile.events, expectedEvents, "Profile setup failure must not prevent pending intents from resuming after the workspace renders.");
for (const intent of [{upgradeReturn:true},{retainedUpgrade:true}]) {
  const upgrade = await sample(actualStart, intent);
  assert.deepEqual(upgrade.events, expectedEvents, "Authentication with a Pro intent offers account setup before resuming checkout review.");
}
for (const savedColumns of [[],["saved-reader","saved-search"]]) {
  const pro = await sample(actualStart,{pro:true,savedColumns});
  assert.ok(pro.events.indexOf("verify-complete") < pro.events.indexOf("workspace"),"Pro startup settles workspace selection before its first render.");
}

// Verify actual neutral Reader trust rendering, including the retry affordance.
const trustFunction = between("function renderReaderTrust(", "function searchCodeFilterPresentation(");
const pieces = new Map();
const trust = { dataset: {}, hidden: true, append(element) { pieces.set(`.${element.className}`, element); }, querySelector(selector) { if (selector === ".reader-trust-retry") return pieces.get(selector) || null; if (!pieces.has(selector)) pieces.set(selector, { textContent: "", hidden: false, append(element) { pieces.set(`.${element.className}`, element); } }); return pieces.get(selector); } };
const trustContext = vm.createContext({
  document: { createElement: () => ({ addEventListener() {} }) },
  codeTrustProfile: () => null, codeDisplayLabel: () => "2022 Building Code",
  codeTrustProfilesStatus: "loading", loadStartupCatalogs() {},
  panel: { querySelector: () => trust }
});
vm.runInContext(`${trustFunction}; renderReaderTrust(panel, {codePrefix:"BC"});`, trustContext);
assert.equal(trust.hidden, false);
assert.equal(pieces.get(".reader-trust-status").textContent, "Source metadata loading");
assert.equal(pieces.get(".reader-trust-source").hidden, true);
trustContext.codeTrustProfilesStatus = "unavailable";
vm.runInContext(`renderReaderTrust(panel, {codePrefix:"BC"});`, trustContext);
assert.equal(pieces.get(".reader-trust-status").textContent, "Source metadata unavailable");
assert.equal(pieces.get(".reader-trust-retry").disabled, false);
trustContext.codeTrustProfilesStatus = "ready";
vm.runInContext(`renderReaderTrust(panel, {codePrefix:"UNAVAILABLE"});`, trustContext);
assert.equal(pieces.get(".reader-trust-status").textContent, "Source metadata unavailable", "An omitted library profile must not claim to be loading forever.");

// The existing visible Reader selector carries edition identity without adding
// a second heading or deriving dates for unrelated administrative/Zoning books.
const codeOptionsSource = between("const codeOptions = [", "function researchCodeEdition(");
const optionHelpers = between("function codeOptionVersion(", "function codeTrustProfile(");
const selector = between("function populateCodeSelect(", "function readerCodeSelectionKey(");
function selectNode() { return { closest: () => ({}), children: [], append(child) { this.children.push(child); }, setAttribute() {} }; }
const codeSelect = selectNode();
const selectorContext = vm.createContext({ ...syncIdentity, Map,
  document: { createElement: selectNode }, panel: { querySelector: (selector) => selector === ".reader-collapse-title" ? selectNode() : codeSelect },
  clear: (element) => { element.children = []; }, resizeCodeSelect() {}, updateReaderLocationTitle() {} });
vm.runInContext(`${codeOptionsSource} ${optionHelpers} ${selector}
  globalThis.showCode = (prefix, version) => { populateCodeSelect(panel, {codePrefix:prefix, codeVersion:version}); return panel.querySelector().title; };`, selectorContext);
assert.equal(selectorContext.showCode("BC", syncIdentity.defaultSyncCodeVersion), "Building Code (2022)");
assert.equal(selectorContext.showCode("BC", syncIdentity.historicalConstructionSyncCodeVersion), "Building Code (2014)");
assert.equal(selectorContext.showCode("AC", syncIdentity.defaultSyncCodeVersion), "General Administrative Code (2022 edition)");
assert.equal(selectorContext.showCode("FC", ""), "Fire Code (2022)");
assert.equal(selectorContext.showCode("EBC", ""), "Existing Building Code (effective July 17, 2027)");
assert.equal(selectorContext.showCode("ZR", ""), "Zoning Resolution");
console.log(JSON.stringify({ check: "actual-start-controlled-catalog-critical-path", chapterDelayMs: 120, trustDelayMs: 200, authenticationDelayMs: 20, workspaceRenderDelayMs: 20, beforeUsableMs: +before.firstWorkspaceAt.toFixed(1), afterUsableMs: +after.firstWorkspaceAt.toFixed(1), improvementMs: +(before.firstWorkspaceAt - after.firstWorkspaceAt).toFixed(1), clientBytes: Buffer.byteLength(source), clientGzipBytes: gzipSync(source).byteLength, boundary: "Controlled request latency and stubbed UI render; not a device paint benchmark." }));

if (process.argv.includes("--profile-catalogs")) {
  const { createServer } = await import("node:http");
  process.env.NODE_ENV = "test"; process.env.VERCEL = ""; process.env.VERCEL_ENV = "";
  for (const key of ["OPENAI_API_KEY", "DATABASE_URL", "PERMITEXT_SYNC_DATABASE_URL", "POSTGRES_URL", "NEON_DATABASE_URL", "STORAGE_URL"]) delete process.env[key];
  const { handleRequest } = await import("../app.mjs");
  const server = createServer(handleRequest);
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  try {
    for (const round of ["cold", "warm"]) {
      const entries = await Promise.all(["/code/chapters?view=startup", "/code/libraries"].map(async (path) => {
        const started = performance.now(); const response = await fetch(`http://127.0.0.1:${server.address().port}${path}`); const text = await response.text(); assert.equal(response.status, 200);
        return { round, path, bytes: Buffer.byteLength(text), milliseconds: +(performance.now() - started).toFixed(1) };
      }));
      console.log(JSON.stringify({ publicCatalogProfile: entries, privateOrProviderRequests: 0 }));
    }
  } finally { server.closeAllConnections(); await new Promise((resolve) => server.close(resolve)); }
}
