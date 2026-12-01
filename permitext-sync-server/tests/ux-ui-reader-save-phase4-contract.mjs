import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";

const serverRoot = new URL("../", import.meta.url);
const [webClient, webStyles] = await Promise.all([
  readFile(new URL("public/app.js", serverRoot), "utf8"),
  readFile(new URL("public/styles.css", serverRoot), "utf8")
]);

function sourceBetween(start, end) {
  const startIndex = webClient.indexOf(start);
  const endIndex = webClient.indexOf(end, startIndex + start.length);
  assert(startIndex >= 0, `Missing source boundary: ${start}`);
  assert(endIndex > startIndex, `Missing source boundary: ${end}`);
  return webClient.slice(startIndex, endIndex);
}

function cssRule(selector) {
  const startIndex = webStyles.indexOf(`\n${selector} {`);
  const endIndex = webStyles.indexOf("\n}", startIndex);
  assert(startIndex >= 0, `Missing CSS selector: ${selector}`);
  assert(endIndex > startIndex, `Unterminated CSS selector: ${selector}`);
  return webStyles.slice(startIndex + 1, endIndex + 2);
}

const readerSave = sourceBetween(
  "async function saveReaderPassage(panel, section, reader, target)",
  "\nconst calculationDraftViews"
);
assert.match(readerSave, /persistSectionBookmark\(payload, true/);
assert.doesNotMatch(readerSave, /SaveConfirmation/, "Reader saves should update the bookmark without a banner.");
assert.doesNotMatch(readerSave, /activeProject|persistSectionInProject/);
const readerBookmark = sourceBetween("function renderInlineCommentBox(", "\nfunction sectionNoteKey(");
assert.match(readerBookmark, /persistSectionBookmark\(payload, false, \{ showUndo: false \}\)/,
  "Reader removals should update the bookmark without an Undo banner.");

const searchResults = sourceBetween(
  "function appendSearchResultGroups(results, searchResults, query, searchInstance)",
  "\nfunction appendSearchLoadMore"
);
const searchSaveControl = sourceBetween("function createSearchResultSaveButton(", "\nasync function renderSearch(");
assert.match(searchResults, /createSearchResultSaveButton\(panel, detail, \{/);
assert.match(searchSaveControl, /saveButton\.className = "search-result-save"/);
assert.match(searchSaveControl, /persistSectionBookmark\(detail, !shouldRemove/);
assert.match(searchSaveControl, /showSearchSaveConfirmation\(panel, detail/);
assert.doesNotMatch(searchResults, /confirmSectionBookmarkRemoval\(results\.closest\("\.search-panel"\)\)/);
assert.match(searchResults, /openSearchResultDetail\(detail, searchInstance/);
assert.match(sourceBetween("async function openSearchResultDetail(", "\nfunction restoreSearchReaderFocus"), /sourceSurface: "search"/);

const sectionDetail = sourceBetween(
  "async function renderSectionDetail(searchID, detail)",
  "\nfunction renderTemplate"
);
const sectionDetailSaveStart = sectionDetail.indexOf('saveButton.addEventListener("click", async () => {');
const sectionDetailSaveEnd = sectionDetail.indexOf("\n  heading.addEventListener", sectionDetailSaveStart);
assert(sectionDetailSaveStart >= 0 && sectionDetailSaveEnd > sectionDetailSaveStart);
const sectionDetailSave = sectionDetail.slice(sectionDetailSaveStart, sectionDetailSaveEnd);
assert.match(sectionDetailSave, /persistSectionBookmark\(sectionPayload, true/);
assert.doesNotMatch(sectionDetailSave, /SaveConfirmation/);
assert.doesNotMatch(sectionDetailSave, /removeSectionDetail/,
  "Unbookmarking in Source Detail must leave the passage open for saving again.");
assert.match(sectionDetail, /actions\.append\(saveButton, backButton\)/,
  "Source Detail keeps its workspace-scoped bookmark and close controls without a separate assignment step.");
assert.doesNotMatch(sectionDetail, /section-detail-project-add|showSectionProjectAssignment\(panel, sectionPayload/,
  "The current workspace supplies the destination without another project picker.");
assert.match(webClient, /if \(!panel \|\| panel\.classList\.contains\("section-detail-panel"\)\) return;/,
  "Source Detail does not show Undo because its bookmark remains available.");
assert.doesNotMatch(sectionDetailSave, /confirmSectionBookmarkRemoval\(panel\)/);
assert.doesNotMatch(sectionDetailSave, /showReaderNotesProjectPicker\(notes, sectionPayload\)/);

assert.match(webClient, /message\.textContent = `\$\{savedScope\} saved to Evidence`/);
assert.match(webClient, /projectButton\.textContent = "Add to Project"/);
// The confirmation names only a Project that actually contains this exact evidence.
let confirmationProject = { id: "p1", name: "Test Project" };
let confirmationLinks = [{ projectID: "p1", key: "BC2022:1020.4" }];
const confirmationPanel = { querySelector: () => null, append(node) { this.current = node; } };
const confirmationState = { syncOutbox: [] };
const confirmationContext = vm.createContext({
  state: confirmationState,
  mutationKindAndRecord: mutation => mutation,
  document: { createElement: () => ({ children: [], setAttribute() {}, addEventListener() {}, append(...nodes) { this.children.push(...nodes); } }) },
  window: { setTimeout() {} },
  workspaceProject: () => confirmationProject,
  currentContentSummary: () => ({ projectSections: confirmationLinks }),
  savedEvidenceKey: item => item.key,
  projectSectionBelongsToProject: (link, project) => link.projectID === project.id
});
vm.runInContext(sourceBetween("function showSearchSaveConfirmation(", "\nasync function saveReaderPassage"), confirmationContext);
confirmationContext.showSearchSaveConfirmation(confirmationPanel, { key: "BC2022:1020.4", sectionNumber:"1020.4", blockID:"passage" });
assert.equal(confirmationPanel.current.children[0].textContent, "Passage · 1020.4 saved to Evidence · Test Project");
assert.equal(confirmationPanel.current.children[2].textContent, "Manage Projects");
confirmationLinks = [{ projectID: "p1", key: "BC2014:1020.4" }];
confirmationContext.showSearchSaveConfirmation(confirmationPanel, { key: "BC2022:1020.4", sectionNumber:"1020.4", blockID:"passage" });
assert.equal(confirmationPanel.current.children[0].textContent, "Passage · 1020.4 saved to Evidence", "A different edition does not confirm this Project destination.");
confirmationProject = null;
confirmationContext.showSearchSaveConfirmation(confirmationPanel, { key: "BC2022:1020.4", sectionNumber:"1020.4", blockID:"passage" });
assert.equal(confirmationPanel.current.children[2].textContent, "Add to Project");

confirmationState.syncOutbox = [{ mutation: { kind: "savedItem", record: { key: "BC2022:1020.4", sectionNumber:"1020.4", blockID:"passage" } } }];
confirmationContext.showSearchSaveConfirmation(confirmationPanel, { key: "BC2022:1020.4", sectionNumber:"1020.4", blockID:"passage" });
assert.equal(confirmationPanel.current.children[0].textContent, "Passage · 1020.4 saved on this device · waiting to sync");
confirmationState.syncOutbox = [{ mutation: { kind: "savedItem", record: { key: "BC2014:1020.4" } } }];
confirmationContext.showSearchSaveConfirmation(confirmationPanel, { key: "BC2022:1020.4", sectionNumber:"1020.4", blockID:"passage" });
assert.equal(confirmationPanel.current.children[0].textContent, "Passage · 1020.4 saved to Evidence");

assert.match(webClient, /confirmation\.classList\.add\("is-leaving"\)/);
assert.match(cssRule(".reader-save-confirmation"), /animation: reader-save-confirmation-enter/);
assert.match(cssRule(".reader-save-confirmation.is-leaving"), /animation: reader-save-confirmation-exit/);
assert.match(webStyles, /@media \(prefers-reduced-motion: reduce\) \{[\s\S]*?\.reader-save-confirmation,[\s\S]*?animation: none;/);
assert.match(webClient, /sheet\.setAttribute\("role", "region"\)/);
assert.doesNotMatch(webClient, /section-save-project-sheet[\s\S]{0,260}aria-modal/);
assert.match(webClient, /if \(event\.key !== "Escape"\) return;[\s\S]*?closeSectionSaveProjectSheet\(panel, focusTarget\)/);
assert.match(webClient, /onClose: \(\) => \{[\s\S]*?panel\.querySelector\("\.section-save-project-sheet"\) !== sheet[\s\S]*?closeSectionSaveProjectSheet\(panel, focusTarget\)/);
assert.match(webClient, /if \(focusTarget\?\.isConnected\) focusTarget\.focus/);

// A delayed completion from an older picker cannot close its replacement.
const assignmentSource = sourceBetween("function showSectionProjectAssignment(", "\nfunction showSearchSaveConfirmation");
const pickerCallbacks = [];
const pickerPanel = { currentSheet: null, classList: { contains: () => false }, append(sheet) { this.currentSheet = sheet; }, querySelector() { return this.currentSheet; } };
let closes = 0;
const assignmentContext = vm.createContext({
  readerPrivateContentAllowed: () => true,
  hasCapability: () => true,
  workspaceProject: () => ({ id: "active-project" }),
  closeSectionSaveProjectSheet(panel) { panel.currentSheet = null; closes += 1; },
  document: { createElement: () => ({ setAttribute() {}, addEventListener() {} }) },
  showReaderNotesProjectPicker(_sheet, optionsPayload, options) { pickerCallbacks.push(options.onClose); },
  showSectionDetailProjectMenu() { throw new Error("Reader assignment retains its existing sheet."); },
  persistSectionInProject() { throw new Error("Explicit destination selection must still open the picker inside a Project."); }
});
vm.runInContext(assignmentSource, assignmentContext);
assignmentContext.showSectionProjectAssignment(pickerPanel, { sectionID: "exact-passage" }, null, { chooseDestination: true });
const firstSheet = pickerPanel.currentSheet;
assignmentContext.showSectionProjectAssignment(pickerPanel, { sectionID: "exact-passage" }, null, { chooseDestination: true });
const replacementSheet = pickerPanel.currentSheet;
assert.notEqual(firstSheet, replacementSheet);
pickerCallbacks[0]();
assert.equal(pickerPanel.currentSheet, replacementSheet, "A delayed old completion must preserve the currently open picker.");
assert.equal(closes, 2);
pickerCallbacks[1]();
assert.equal(pickerPanel.currentSheet, null, "The current picker still closes normally.");
assert.equal(closes, 3);
await import("./section-detail-project-picker.mjs");

assert.equal(
  (webClient.match(/confirmSectionBookmarkRemoval\(/g) || []).length,
  0,
  "Bookmark toggles remove saved passages without a confirmation dialog."
);
// Execute the shared label logic: project removal must name its narrower scope.
await import("./bookmark-action-scope.mjs");
assert.match(webClient, /bookmarkActionLabel\(saved\)/);
assert.doesNotMatch(webClient, /This removes the passage from Saved and from every Project or saved collection linked to it/);

const sourceOpening = sourceBetween(
  "async function openSourceInReader(item, anchorPaneID = \"\", options = {})",
  "\nfunction closeSavedItemDetailsForPane"
);
assert.match(sourceOpening, /candidate.sourceAnchorPaneID === anchorPaneID\) && readerMatchesSource\(candidate, detail\)/);
assert.match(sourceOpening, /find\(readerIsClearlyAvailable\)/);
assert.match(sourceOpening, /if \(isProAccount\(\) \|\| state\.readers\.length < 1\)/);
assert.match(sourceOpening, /options\.sourceSurface === "search"/);
assert.match(sourceOpening, /confirmSearchReaderReplacement/);
assert.match(sourceOpening, /const confirmed = await confirmSearchReaderReplacement[\s\S]*?if \(!confirmed \|\| !navigationIsCurrent\(\)\) return null;[\s\S]*?reader = replacement/,
  "Reader replacement must stop on either cancellation or a stale navigation before assignment.");
assert.match(webClient, /Free includes one Reader and it is in use/);
assert.doesNotMatch(webClient, /The other Reader will stay unchanged/);
assert.match(webClient, /function updateLinkedReaderForSearch[\s\S]*?if \(!reader\) return null;[\s\S]*?Object\.assign\(reader, readerFieldsForSectionDetail\(detail, overrides\)\)/);

assert.match(cssRule(".section-save-project-sheet"), /border: 0;/);
const searchSaveCSS = cssRule(".search-result-save");
assert.match(searchSaveCSS, /width: 40px;[\s\S]*?height: 40px;[\s\S]*?border: 0;/);
assert.match(webStyles, /\.search-result-save:hover,[\s\S]*?\.search-result-save:focus-visible/);
assert.doesNotMatch(searchSaveCSS, /border: 1px/);

// Existing plan limits remain the authority: Free has one Reader and
// the existing saved-item limit is checked by the canonical persistence path.
assert.match(webClient, /!isProAccount\(\) && state\.readers\.length >= 1/);
assert.match(webClient, /!hasCapability\("saved-work"\)/);

console.log("UX/UI Reader and save Phase 4 web contract passed.");
