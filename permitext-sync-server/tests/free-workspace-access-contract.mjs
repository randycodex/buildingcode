import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';
const source = await readFile(new URL('../public/app.js', import.meta.url), 'utf8');
const readerLimit = source.slice(source.indexOf('const maximumReaderColumns'), source.indexOf('function newReaderState('));
const actual = name => {
  const match = source.match(new RegExp(`^(?:async )?function ${name}\\([^\\n]*\\) \\{[\\s\\S]*?^}`, 'm'));
  assert.ok(match, name);
  return match[0];
};
let pro = false;
const state = { readers: [{id:'first'}, {id:'second'}, {id:'third'}],
  paneWeights: {'reader:second':300}, paneOrder: ['reader:first','reader:second'],
  searchLinkedReaders: {search:'third'}, utilities: {}, utilityInstances: [] };
const c = vm.createContext({ state, isProAccount:()=>pro,
  paneIDForReader:r=>`reader:${r.id}`, searchLinkedReadersBySearch:()=>state.searchLinkedReaders });
const blocked = ['createGeneralWorkspace', 'duplicateNamedWorkspace', 'openCalculatorColumn',
  'openNewSearchColumn', 'openNewResearchColumn', 'toggleGenericWorkboard'];
vm.runInContext(readerLimit + [...blocked, 'toggleUtilityPane', 'focusUtility', 'focusRecentUtilityColumn',
  'switchWorkflowView', 'enforceReaderPlanLimit', 'defaultActivePaneIDs', 'workflowPaneIsVisible',
  'syncReaderToolbarButton', 'paneCanCollapse', 'paneIsCollapsed'].map(actual).join('\n'), c);
// Denied actions must return before touching storage, prompts, or tool loaders.
for (const name of blocked) assert.equal(await c[name](), false, name);
for (const name of ['toggleUtilityPane','focusUtility','focusRecentUtilityColumn']) {
  for (const key of ['search','analysis','calculator','saved','archive']) assert.equal(await c[name](key), false);
}
assert.equal(await c.switchWorkflowView('notebook'), false);
assert.equal(await c.switchWorkflowView('project'), false);
assert.deepEqual(Array.from(c.defaultActivePaneIDs()), ['reader:first','reader:second']);
assert.equal(c.workflowPaneIsVisible('utility:search'), false);
assert.equal(c.workflowPaneIsVisible('reader:second'), true);
assert.equal(c.workflowPaneIsVisible('reader:first'), true);
assert.equal(c.enforceReaderPlanLimit(), true);
assert.equal(state.readers.length, 2);
assert.deepEqual(state.searchLinkedReaders, {});
assert.equal(state.paneWeights['reader:second'], 300);
assert.equal(c.enforceReaderPlanLimit(), false);
c.workspaceColumnsRequireProject = () => false;
const label = {};
const button = {id:'free-reader',dataset:{}, querySelector:()=>label, classList:{toggle(){}}, setAttribute(){}};
c.syncReaderToolbarButton(button);
assert.equal(button.disabled, false);
assert.equal(button.hidden, false);
assert.equal(label.textContent, 'New reader');
assert.equal(button.title, 'Choose a code to replace either Reader');
assert.equal(c.paneCanCollapse('reader:first'), true);
state.readers.pop();
state.collapsedPaneIDs = ['reader:first'];
assert.equal(c.paneCanCollapse('reader:first'), false);
assert.equal(c.paneIsCollapsed('reader:first'), false, 'A restored Free Reader stays expanded');
state.readers = [];
c.syncReaderToolbarButton(button);
assert.equal(button.disabled, false);
assert.equal(button.hidden, true, 'The welcome provides Reader access instead of the topbar');
const planControls = vm.createContext({
  state, isProAccount: () => pro, detachedProjectWindow: false,
  getProButton: {}, collapseReadersButton: {}, updateWorkspaceLayoutControls() {},
  syncReaderToolbarButton: target => c.syncReaderToolbarButton(target),
  document: {
    querySelector: () => ({classList: {toggle() {}}}),
    querySelectorAll: selector => selector === '[data-open-reader]' ? [button] : []
  }
});
vm.runInContext(actual('updateReaderPlanControls'), planControls);
planControls.updateReaderPlanControls();
assert.equal(planControls.getProButton.hidden, true, 'The welcome has no duplicate topbar Get Pro');
state.readers = [{id:'first'}];
planControls.updateReaderPlanControls();
assert.equal(button.hidden, false);
assert.equal(planControls.getProButton.hidden, false, 'Opening Reader restores both topbar actions');
state.readers = [];
planControls.updateReaderPlanControls();
assert.equal(button.hidden, true);
assert.equal(planControls.getProButton.hidden, true, 'Closing Reader hides both topbar actions again');
pro = true;
planControls.updateReaderPlanControls();
assert.equal(planControls.getProButton.hidden, true, 'Pro never shows an upgrade button');
c.sourceResultReaderOwner = () => null;
c.currentColumnWorkflowView = () => 'research';
assert.equal(c.paneCanCollapse('reader:first'), true);
state.readers = [{id:'first'}, {id:'second'}, {id:'third'}];
assert.equal(c.enforceReaderPlanLimit(), false);
assert.equal(state.readers.length, 3);
c.syncReaderToolbarButton(button);
assert.equal(button.disabled, false);
assert.equal(button.hidden, true, 'The Free Reader navigation is hidden on Pro');
button.id = 'add-reader';
c.syncReaderToolbarButton(button);
assert.equal(button.hidden, false);
assert.equal(label.textContent, 'New reader');
state.readers.push({id:'fourth'}, {id:'fifth'}, {id:'sixth'});
c.syncReaderToolbarButton(button);
assert.equal(button.disabled,true);
assert.match(button.title,/Maximum 6 Reader columns/);
state.readers.pop();
c.syncReaderToolbarButton(button);
assert.equal(button.disabled,false);
const welcome = vm.createContext({
  state: {readers: []}, firstUseWelcomeActive: false, detachedProjectWindow: false,
  isProAccount: () => false, entryHasExternalIntent: () => false,
  workspaceHasPriorUse: () => true, firstUseWelcomeSeenKey: 'welcome',
  localStorage: {getItem: () => 'already-seen'}
});
vm.runInContext(actual('shouldShowFirstUseWelcome'), welcome);
assert.equal(welcome.shouldShowFirstUseWelcome(), true, 'Closing the Free Reader returns home even after prior use');
welcome.state.readers = [{id:'open'}];
assert.equal(welcome.shouldShowFirstUseWelcome(), false, 'The welcome cannot cover an open Reader');
welcome.state.readers = [];
assert.equal(welcome.shouldShowFirstUseWelcome(), true, 'An empty Free workspace still returns home after reloading');
welcome.detachedProjectWindow = true;
assert.equal(welcome.shouldShowFirstUseWelcome(), false);
welcome.detachedProjectWindow = false;
welcome.isProAccount = () => true;
assert.equal(welcome.shouldShowFirstUseWelcome(), false, 'An existing Pro workspace keeps its own empty state');
console.log('Free access passed: blocked tools and workspace actions, restored panes, two-reader limit, Pro readers, and return home after closing.');

// Notebook reuses one Reader launcher as its open-state indicator. Research
// Readers must not make that Notebook control look open.
{
 pro=true;const attrs={},classes=new Map(),readerLabel={};
 const notebookButton={id:'add-notebook-reader',dataset:{},querySelector:()=>readerLabel,classList:{toggle:(name,on)=>classes.set(name,on)},setAttribute:(name,value)=>attrs[name]=value};
 state.readers.push({id:'sixth'});
 state.workflowMembership={};c.syncReaderToolbarButton(notebookButton);assert.equal(attrs['aria-pressed'],'false');assert.equal(classes.get('has-open-reader'),false);assert.equal(readerLabel.textContent,'Reader');
 state.workflowMembership={'reader:first':['notebook']};c.syncReaderToolbarButton(notebookButton);assert.equal(attrs['aria-pressed'],'true');assert.equal(classes.get('has-open-reader'),true);assert.equal(readerLabel.textContent,'Reader');assert.equal(notebookButton.title,'Close Notebook Reader');
 state.notebookReaderHidden=true;c.syncReaderToolbarButton(notebookButton);assert.equal(attrs['aria-pressed'],'false');assert.equal(classes.get('has-open-reader'),false);assert.equal(notebookButton.title,'Open Notebook Reader');
 assert.equal(notebookButton.disabled,false,'An existing Notebook Reader can reopen at the limit');
}
