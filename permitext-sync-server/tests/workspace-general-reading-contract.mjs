import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFile} from 'node:fs/promises';

const source = await readFile(new URL('../public/app.js', import.meta.url), 'utf8');
const start = source.indexOf('function renderWorkspaceTabs(');
const actual = source.slice(start, source.indexOf('\n}', start) + 2);
let account = null, allowed = false, projects = [], panes = [], view = 'research', created = 0, privateReads = 0;
let selectedWorkspace = null, openedMenus = 0;
const workspaceActionsLabel = {textContent: ''};
const toolbar = {hidden: true};
const attributes = new Map();
const workspaceActionsButton = {
  closest: () => toolbar,
  querySelector: () => workspaceActionsLabel,
  setAttribute: (key, value) => attributes.set(key, value),
  removeAttribute: key => attributes.delete(key)
};
const prompt = {hidden: true, querySelector: () => button};
const button = {};
const classes = new Set();
const shell = {classList: {toggle(name, enabled) { enabled ? classes.add(name) : classes.delete(name); }}, querySelector: () => prompt};
const context = vm.createContext({
  isProAccount: () => Boolean(account),
  workspaceColumnsRequireProject: () => Boolean(account) && projects.length === 0,
  document: {querySelector: () => shell},
  syncProjectWorkspaceURL() {}, renderProjectUpdateBadge() {}, detachedProjectWindow: false,
  workspaceMenu: null, workspaceContextMenu: null,
  closeWorkspaceMenu() {}, openWorkspaceMenu() { openedMenus++; },
  activeWorkspaceRecord: () => selectedWorkspace,
  workspacePrivatePresentationAllowed: () => allowed,
  activeAccount: () => account,
  visibleWorkspaceRecords() { privateReads++; assert(allowed); return projects; },
  currentColumnWorkflowView: () => view,
  defaultActivePaneIDs: () => panes.map(pane => pane.id),
  workflowPaneIsVisible: id => panes.find(pane => pane.id === id)?.view === view,
  workspaceActionsButton,
  createNewWorkspace: async () => { created++; }
});
vm.runInContext(actual, context);
context.renderWorkspaceTabs();
assert.equal(privateReads, 0, 'A guest can open the reading shell without inspecting private Projects.');
assert.equal(prompt.hidden, true, 'Guests keep the public first-use welcome instead of a project-creation overlay.');

for (const id of ['reader:loading', 'utility:search:loading']) {
  panes = [{id, view: 'research'}];
  context.renderWorkspaceTabs();
  assert.equal(prompt.hidden, true, 'A requested public column, including its loading shell, takes precedence over project creation.');
}
panes = [];
context.renderWorkspaceTabs();
assert.equal(prompt.hidden, true, 'Closing a guest column does not turn project creation into a reading prerequisite.');
view = 'notebook';
context.renderWorkspaceTabs();
assert.equal(prompt.hidden, true, 'The Research empty-state action cannot cover another working view.');
view = 'research';
account = {userID: 'owner'};
context.renderWorkspaceTabs();
assert.equal(privateReads, 0, 'Pending/denied private access must not expose cached Project names.');
assert.equal(prompt.hidden, true, 'Unverified private access is not proof of an empty account.');
assert.equal(attributes.get('aria-label'), 'Workspace and view options');
allowed = true;
context.renderWorkspaceTabs();
assert.equal(prompt.hidden, true, 'The workspace-required screen supplies the action without a duplicate overlay.');
assert.equal(workspaceActionsLabel.textContent, 'Add Workspace');
assert.equal(attributes.get('aria-label'), 'Add Workspace');
assert.equal(attributes.has('aria-controls'), false, 'The creation action does not control the workspace menu.');
workspaceActionsButton.onclick();
assert.equal(created, 1, 'Clicking the toolbar opens creation directly for a verified empty account.');
assert.equal(openedMenus, 0);
panes = [{id: 'reader:pro-loading', view: 'research'}];
context.renderWorkspaceTabs();
assert.equal(prompt.hidden, true, 'The legacy add-workspace overlay stays out of Pro column gating.');
panes = [];
context.renderWorkspaceTabs();
assert.equal(prompt.hidden, true, 'The workspace-required screen keeps ownership of the empty state.');
projects = [{id: 'project:p1', name: 'P1'}];
context.renderWorkspaceTabs();
assert.equal(classes.has('has-no-workspace'), false);
assert.equal(prompt.hidden, true, 'An existing Project keeps its normal workspace navigation.');
assert.equal(attributes.get('aria-label'), 'Choose Workspace');
workspaceActionsButton.onclick();
assert.equal(openedMenus, 1, 'An unselected account with existing workspaces still opens the chooser.');
selectedWorkspace = projects[0];
context.renderWorkspaceTabs();
assert.equal(workspaceActionsLabel.textContent, 'P1');
assert.equal(attributes.get('aria-label'), 'Open P1 Workspace menu');
assert.equal(attributes.get('aria-controls'), 'workspace-menu-panel');
assert.deepEqual(projects, [{id: 'project:p1', name: 'P1'}]);
console.log('General workspace shell passed: public Free welcome, no duplicate workspace-required overlay, view isolation and private-access fencing.');
