import {canEditSharedReport} from '../public/report-collaboration.js';
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";

const app = await readFile(new URL("../public/app.js", import.meta.url), "utf8");
const shell = await readFile(new URL("../public/index.html", import.meta.url), "utf8");
function actual(name) {
  const start = app.search(new RegExp(`(?:async )?function ${name}\\(`));
  const end = app.indexOf("\n}", start);
  assert.ok(start >= 0 && end > start, name);
  return app.slice(start, end + 2);
}
const tools = shell.match(/<nav class="workflow-toolbar"[\s\S]*?<\/nav>/)[0];
assert.match(tools,/data-workflow-tools="research"[\s\S]*id="toggle-notebook"[\s\S]*id="toggle-report"/);
assert.match(shell, /id="workspace-actions"[^>]*aria-controls="workspace-menu-panel"/);
assert.match(actual("openWorkspaceMenu"), /\["project", "Project"\]/);
assert.match(shell,/data-workflow-tools="research"[\s\S]*id="add-reader"[\s\S]*id="toggle-search"[\s\S]*id="toggle-analysis"/);
assert.doesNotMatch(shell, /id="toggle-saved"/);

function button() {
  return { attributes: {}, disabled: false, setAttribute(key, value) { this.attributes[key] = value; } };
}
let reportOpen = false;
let reducedMotion = false, pinnedColumn = null;
let project = { id: "a", name: "Alpha" };
let allowed = true, privateAllowed = true, discard = true, heldOpen = null, requiresProject = false;
const capabilities = new Set(["projects", "notebook", "professional-exports"]);
const calls = [];
const scrollRequests = [];
const reportColumn = {
  isConnected: true, hidden: false,
  dataset: { paneId: "report:a" },
  getBoundingClientRect: () => ({left: 1500, right: 2500, width: 1000})
};
const track = {
  scrollLeft: 0, scrollWidth: 2500, clientWidth: 1400,
  querySelector: () => pinnedColumn,
  getBoundingClientRect: () => ({left: 0, right: 1400, width: 1400}),
  scrollTo: options => scrollRequests.push({...options})
};
const factsButton = button(), notebookButton = button(), reportButton = button();
const state = { notebooks: [], reportDrafts: [], paneOrder: [], paneWeights: {} };
const c = vm.createContext({canEditSharedReport,
  state, toggleFactsButton: factsButton, toggleNotebookButton: notebookButton, toggleReportButton: reportButton,
  toggleNotesListButton: button(),
  workspaceProject: () => project,
  workspacePrivatePresentationAllowed: () => privateAllowed,
  workspaceColumnsRequireProject: () => requiresProject,
  projectIdentity: value => ({ ...value }), projectDetailKey: value => value.id,
  projectDetailMatches: (a, b) => a.id === b.id,
  hasCapability: name => allowed && capabilities.has(name),
  openNotebooks: () => state.notebooks, openReportDrafts: () => state.reportDrafts,
  projectHasOpenNotebook: value => state.notebooks.some(item => item.id === value.id),
  projectHasOpenReportDraft: () => reportOpen,
  reportScreen: {element: reportColumn,get projectID(){return project?.id;},isOpen:()=>reportOpen,close(){reportOpen=false;}},
  syncNotebookNoteTabs() {}, syncResearchNoteControls() {}, syncNotebookListControls() {},
  currentColumnWorkflowView: () => "research",
  paneIDForProjectNotebook: value => `notebook:${value.id}`,
  notebookPaneIDsForProject: value => [`notebook:${value.id}`], notebookColumnsForProject: () => [],
  selectedNotebookColumn: value => ({id: value.id}),
  notebookColumnPaneID: value => `notebook:${value.id}`,
  revealWorkspacePane: async id => { calls.push(["show", id]); return true; },
  paneIDForProjectReportDraft: value => `report:${value.id}`,
  paneIsCollapsed: id => state.collapsedPaneIDs?.includes(id),
  setPaneCollapsed: (column, collapsed) => {
    assert.equal(column, reportColumn);
    assert.equal(collapsed, false);
    state.collapsedPaneIDs = [];
  },
  notebookColumnMounts: { get: () => ({confirmDiscardIfNeeded: async () => discard}) },
  captureAccountRequest: () => ({}), isCurrentAccountRequest: () => true, activeWorkspaceID: "workspace",
  confirmReportDraftDiscard: async () => discard,
  syncProjectToolButtonStates: () => c.syncTopbarProjectToolStates(),
  async openProjectNotebook(value) { calls.push(["notebook", value.id]); state.notebooks.push(value); if (heldOpen) await heldOpen; return true; },
  async openProjectReportDraft(value) { calls.push(["report", value.id]); state.reportDrafts.push(value); reportOpen=true; return true; },
  track, window: {matchMedia: query => ({matches: query.includes('reduced-motion') ? reducedMotion : true})},
  getComputedStyle: () => ({marginInlineEnd:'228px'}),
  saveWorkspaceState() {}, transitionWorkspace: async () => c.syncTopbarProjectToolStates(),
  presentWorkspaceIssue: message => calls.push(["error", message])
});
vm.runInContext("let projectToolTogglePending = false, workspaceColumnNavigationGeneration = 0, pendingWorkspacePaneRevealID = '';\n" +
  ["syncTopbarProjectToolStates", "openOrRevealProjectTool", "closeNotebookNoteColumn", "closeProjectReportDraft",
    "revealReportColumn", "scrollWorkspaceColumnIntoView"].map(actual).join("\n"), c);

c.syncTopbarProjectToolStates();
assert.equal(factsButton.disabled, false);
assert.equal(factsButton.attributes["aria-pressed"], "false");
state.projectFactsOpen = true;
c.syncTopbarProjectToolStates();
assert.equal(factsButton.attributes["aria-pressed"], "true");
assert.equal(factsButton.title, "Close Facts · Alpha");
state.projectFactsOpen = false;
c.syncTopbarProjectToolStates();
assert.equal(notebookButton.disabled, false);
assert.equal(reportButton.disabled, false);
await c.openOrRevealProjectTool("notebook");
await c.openOrRevealProjectTool("report");
assert.deepEqual(calls, [["notebook", "a"], ["report", "a"]]);
assert.equal(notebookButton.attributes["aria-pressed"], "true");
assert.equal(reportButton.attributes["aria-pressed"], "true");

// Repeated toolbar clicks reveal the retained columns. Explicit close honors discard decisions.
discard = false;
assert.equal(await c.openOrRevealProjectTool("notebook"), true);
assert.deepEqual(calls.at(-1), ["show", "notebook:a"]);
assert.equal(await c.openOrRevealProjectTool("report"), true);
assert.deepEqual(scrollRequests.at(-1), {left: 1100, behavior: "smooth"});
assert.equal(reportOpen, true);
assert.equal(state.notebooks.length, 1);
assert.equal(state.reportDrafts.length, 1);
assert.equal(notebookButton.attributes["aria-pressed"], "true");
assert.equal(notebookButton.disabled, false);
assert.equal(notebookButton.title, "Show Notes · Alpha");
assert.equal(reportButton.title, "Show Report · Alpha");
const previousScrollRequests = scrollRequests.length;
let finishReportExpansion;
state.collapsedPaneIDs = [reportColumn.dataset.paneId];
reportColumn._collapseAnimation = { finished: new Promise(resolve => { finishReportExpansion = resolve; }) };
await c.openOrRevealProjectTool("report");
assert.deepEqual(state.collapsedPaneIDs, [], "Showing a collapsed Report expands the existing column");
assert.equal(scrollRequests.length, previousScrollRequests, "Toolbar navigation waits for the expanded width");
finishReportExpansion();
await reportColumn._collapseAnimation.finished;
delete reportColumn._collapseAnimation;
assert.equal(scrollRequests.length, previousScrollRequests + 1);
reducedMotion = true;
await c.openOrRevealProjectTool("report");
assert.deepEqual(scrollRequests.at(-1), {left: 1100, behavior: "instant"});
reducedMotion = false;
pinnedColumn = {getBoundingClientRect: () => ({width: 400})};
track.scrollLeft = 500;
c.scrollWorkspaceColumnIntoView({getBoundingClientRect: () => ({left: 100, right: 700, width: 600})});
assert.deepEqual(scrollRequests.at(-1), {left: 200, behavior: "smooth"}, "A left-hand destination clears the pinned column");
track.scrollWidth = 3100;
c.scrollWorkspaceColumnIntoView({getBoundingClientRect: () => ({left: 550, right: 2200, width: 1650})});
assert.deepEqual(scrollRequests.at(-1), {left: 650, behavior: "smooth"}, "For a wide column, show its leading edge");
pinnedColumn = null;
track.scrollLeft = 0;
const readerColumn = { getBoundingClientRect: () => ({left: 1000, right: 1630, width: 630}) };
const citationAt = (left, right) => ({isConnected: true, getBoundingClientRect: () => ({left, right, width: right-left})});
c.scrollWorkspaceColumnIntoView(readerColumn, 'instant', {includeElement: citationAt(1770, 1900)});
assert.deepEqual(scrollRequests.at(-1), {left: 500, behavior: 'instant'}, 'Scroll far enough to show both the Reader and the nearby Note link.');
c.scrollWorkspaceColumnIntoView(readerColumn, 'instant', {includeElement: citationAt(2500, 2650)});
assert.deepEqual(scrollRequests.at(-1), {left: 230, behavior: 'instant'}, 'The Reader stays visible when the Note link is too far away to include.');
c.scrollWorkspaceColumnIntoView({
  classList:{contains:name=>name==='research-v2-panel'},
  getBoundingClientRect:()=>({left:50,right:1300,width:1250})
});
assert.deepEqual(scrollRequests.at(-1), {left:50,behavior:"smooth"}, "When Assistant and its sidebars exceed the viewport, align its leading edge.");
c.scrollWorkspaceColumnIntoView({
  classList:{contains:name=>name==='research-v2-panel'},
  getBoundingClientRect:()=>({left:450,right:1370,width:920})
});
assert.deepEqual(scrollRequests.at(-1), {left:198,behavior:"smooth"}, "Reveal the full Assistant including its open sidebar.");
const followingColumn=(left,right,collapsed=true)=>({
  dataset:{},matches:()=>collapsed,
  getBoundingClientRect:()=>({left,right,width:right-left})
});
const reopened=followingColumn(650,1450,false);
const firstRail=followingColumn(1451,1499);
const secondRail=followingColumn(1500,1548);
const interveningColumn=followingColumn(1549,1950,false);
const thirdRail=followingColumn(1951,1999);
const tooFar=followingColumn(2000,2048);
const outside=followingColumn(2049,2097);
const follow=[reopened,firstRail,secondRail,interveningColumn,thirdRail,tooFar,outside];
follow.forEach((column,index)=>column.nextElementSibling=follow[index+1]);
c.scrollWorkspaceColumnIntoView(reopened);
assert.deepEqual(scrollRequests.at(-1), {left:50,behavior:"smooth"}, "Ordinary navigation reveals only its target.");
c.scrollWorkspaceColumnIntoView(reopened,"smooth",{includeCollapsedToRight:true});
assert.deepEqual(scrollRequests.at(-1), {left:648,behavior:"smooth"}, "Reopening reveals right-hand rails that fit and leaves the target fully visible.");
pinnedColumn={getBoundingClientRect:()=>({width:100})};
c.scrollWorkspaceColumnIntoView(reopened,"smooth",{includeCollapsedToRight:true});
assert.deepEqual(scrollRequests.at(-1), {left:148,behavior:"smooth"}, "A pinned column's width limits which rails can fit.");
pinnedColumn=null;
assert.equal(await c.closeNotebookNoteColumn(project, `notebook:${project.id}`), false);
discard = true;
await c.closeNotebookNoteColumn(project, `notebook:${project.id}`);
await c.closeProjectReportDraft(project);
assert.equal(notebookButton.attributes["aria-pressed"], "false");
assert.equal(reportButton.attributes["aria-pressed"], "false");

// Resolve the active Project on each click; never reuse the previous Saved owner.
project = { id: "b", name: "Beta" };
await c.openOrRevealProjectTool("notebook");
assert.deepEqual(calls.at(-1), ["notebook", "b"]);
assert.equal(notebookButton.title, "Show Notes · Beta");
await c.closeNotebookNoteColumn(project, `notebook:${project.id}`);
let release;
heldOpen = new Promise(resolve => { release = resolve; });
const opening = c.openOrRevealProjectTool("notebook");
assert.equal(notebookButton.disabled, true);
assert.equal(reportButton.disabled, true);
assert.equal(factsButton.disabled, true);
assert.equal(await c.openOrRevealProjectTool("notebook"), false, "Repeated clicks cannot create duplicate columns.");
release(); await opening; heldOpen = null;
assert.equal(state.notebooks.length, 1);
assert.equal(notebookButton.disabled, false);

project = null; c.syncTopbarProjectToolStates();
assert.equal(factsButton.disabled, true);
assert.equal(factsButton.attributes["aria-pressed"], "false");
assert.equal(notebookButton.disabled, true);
assert.equal(reportButton.disabled, true);
assert.equal(notebookButton.attributes["aria-pressed"], "false");
const before = calls.length;
assert.equal(await c.openOrRevealProjectTool("report"), false);
assert.equal(calls.length, before);
requiresProject = true; c.syncTopbarProjectToolStates();
for (const [control, label] of [[factsButton, "Facts"], [notebookButton, "Notes"], [reportButton, "Report"]]) {
  assert.equal(control.disabled, false, `${label} remains clickable to explain the Project requirement`);
  assert.equal(control.attributes["aria-pressed"], "false");
  assert.equal(control.title, `Choose a workspace first to open ${label}`);
}
assert.equal(await c.openOrRevealProjectTool("report"), false);
assert.equal(calls.length, before, "Enabling the control cannot bypass Project ownership");
requiresProject = false;
project = { id: "a", name: "Alpha" }; allowed = false;
c.syncTopbarProjectToolStates();
assert.equal(notebookButton.disabled, true);
assert.equal(await c.openOrRevealProjectTool("notebook"), false);
allowed = true; privateAllowed = false;
c.syncTopbarProjectToolStates();
assert.equal(notebookButton.disabled, true);
assert.equal(await c.openOrRevealProjectTool("notebook"), false);
privateAllowed = true; project.sharedOnly = true;
c.syncTopbarProjectToolStates();
assert.equal(notebookButton.disabled, false);
assert.equal(reportButton.disabled, true);
assert.equal(factsButton.disabled, false, "Shared Projects can open their read-only Facts.");
assert.equal(await c.openOrRevealProjectTool("report"), false);

// Closing the Saved host only removes that column in a Project workspace.
let activeProject = { id: "a" }, deactivations = 0, permitDiscard = true;
const saved = { key: "saved", id: "saved-a" };
const search = { key: "search", id: "search-a" };
const savedState = {
  utilityInstances: [saved, search], projectHostPaneID: "saved-a",
  notebooks: [{ id: "a" }], reportDrafts: [{ id: "a" }], projectDetails: [{ id: "a" }],
  researchConversationID: "conversation-a", paneOrder: ["saved-a", "search-a"], paneWeights: {}
};
const savedContext = vm.createContext({
  state: savedState, workspaceProject: () => activeProject,
  currentColumnWorkflowView: () => 'research',
  paneIDForUtilityInstance: instance => instance.id,
  savedItemOpeningAttempts: new Map(), openProjectDetails: () => savedState.projectDetails,
  async deactivateProjectStudio() { deactivations++; return permitDiscard; },
  closeLinkedReaderForSavedPane() {}, closeSavedItemDetailsForPane() {},
  saveWorkspaceState() {}, transitionWorkspace: async () => {}
});
vm.runInContext(actual("closeUtilityInstance"), savedContext);
assert.equal(await savedContext.closeUtilityInstance(saved), true);
assert.equal(deactivations, 0);
assert.deepEqual(savedState.utilityInstances, [search]);
assert.equal(savedState.notebooks[0].id, "a");
assert.equal(savedState.reportDrafts[0].id, "a");
assert.equal(savedState.projectDetails[0].id, "a");
assert.equal(savedState.researchConversationID, "conversation-a");
assert.equal(savedState.projectHostPaneID, "");

// Retain the existing discard guard for a legacy, non-Project workspace.
activeProject = null; permitDiscard = false;
savedState.utilityInstances = [saved]; savedState.projectHostPaneID = saved.id;
assert.equal(await savedContext.closeUtilityInstance(saved), false);
assert.equal(deactivations, 1);
assert.deepEqual(savedState.utilityInstances, [saved]);
console.log("Project tool toolbar passed: active Project ownership, independent Saved closure, toggle state, discard cancellation, repeated clicks, access boundaries and legacy protection.");
