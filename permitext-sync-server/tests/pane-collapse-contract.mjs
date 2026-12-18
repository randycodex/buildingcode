import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';
import { normalizeColumnGroups, orderColumnGroups, normalizeWorkspaceLayout, canGroupColumn } from '../public/workspace-state.js';
import { capturePaneScrollPositions } from '../public/workflow-views.js';

const source = await readFile(new URL('../public/app.js', import.meta.url), 'utf8');
const actual = name => {
  const start = source.indexOf(`function ${name}(`);
  assert.ok(start >= 0);
  return source.slice(start, source.indexOf('\n}', start) + 2);
};
const classes = new Set();
const draft = { value: 'Unsubmitted question', scrollTop: 460, scrollLeft: 0 };
const title = { setAttribute() {}, focus() {}, animate() {} };
const rail = { ...title, hidden: true };
const animations = [];
const panel = {
  dataset: { paneId: 'utility:search:1' }, style: {}, children: [],
  classList: { contains: name => classes.has(name), toggle: (name, on) => on ? classes.add(name) : classes.delete(name) },
  querySelector: selector => selector.includes('pane-collapsed-tab') ? rail : title,
  querySelectorAll: () => [draft],
  getBoundingClientRect: () => ({ left: 0, width: classes.has('is-collapsed') ? 48 : 720 }),
  animate(frames, options) {
    let finish;
    const animation = { frames, options, finished: new Promise(resolve => { finish = resolve; }), cancel() {}, finish: () => finish() };
    animations.push(animation);
    return animation;
  }
};
const state = { collapsedPaneIDs: [], paneWeights: { 'utility:search:1': 720 }, paneOrder: ['utility:search:1'] };
let reducedMotion = false;
let saves = 0;
const context = vm.createContext({
  columnGroupingEnabled: true,
  state, Set, Map, Array, Object, workspaceColumnExpansion: null, workspaceColumnMotion:{duration:280}, workspaceColumnCollapseMotion:{duration:160}, isProAccount:()=>false,
  currentColumnWorkflowView:()=> 'research', workflowPaneIsVisible:()=>true,
  columnGroupForPane: id => state.columnGroups?.find(group => group.paneIDs.includes(id)),
  visibleWorkspaceColumns: () => [panel],
  track: { querySelectorAll: () => [], getBoundingClientRect: () => ({left: 0}), scrollLeft: 0 },
  window: { matchMedia: () => ({ matches: reducedMotion }) },
  getComputedStyle: () => ({ paddingInline: '24px' }),
  capturePaneScrollPositions, captureReaderScrollPositions: () => new Map(), restoreReaderScrollPositions() {},
  applyPaneWeight() {}, closeActiveCustomSelect() {}, notifyWorkspaceLayoutChange() {},
  saveWorkspaceState: () => saves++
});
vm.runInContext(['sourceResultReaderOwner', 'activePinnedPaneID', 'paneCanCollapse', 'columnGroupCanCollapse', 'columnGroupIsCollapsed', 'paneIsCollapsed', 'applyPaneCollapsedState', 'updateCollapsedPaneDividers', 'captureWorkspaceColumnMotion', 'animateWorkspaceColumnMotion', 'setPaneCollapsed'].map(actual).join('\n'), context);
context.setPaneCollapsed(panel, true);
assert.equal(context.paneIsCollapsed(panel.dataset.paneId), true);
assert.equal(rail.hidden, false);
assert.equal(animations[0].frames[0].minWidth, '720px');
assert.equal(animations[0].frames[1].minWidth, '48px');
assert.equal(animations[0].options.duration, 160);
animations[0].finish();
await Promise.resolve();
// Simulate the browser resetting the hidden scroll container, then restore it.
draft.scrollTop = 0;
context.setPaneCollapsed(panel, false);
assert.equal(draft.scrollTop, 460);
assert.equal(draft.value, 'Unsubmitted question');
assert.equal(rail.hidden, true);
assert.deepEqual(state.paneWeights, { 'utility:search:1': 720 });
assert.deepEqual(state.paneOrder, ['utility:search:1']);
assert.equal(animations[1].frames[1].minWidth, '720px');
animations[1].finish();
await Promise.resolve();
reducedMotion = true;
context.setPaneCollapsed(panel, true);
assert.equal(animations.length, 2, 'Reduced motion skips both transitions');
context.setPaneCollapsed(panel, false);
assert.equal(animations.length, 2);
assert.equal(saves, 4);
console.log('Column collapse preserves live drafts, scroll, widths and order; animation and reduced motion passed.');

// Expanded handles and collapsed title tabs share the same reorder behavior.
function eventNode() {
  const listeners = {};
  return { dataset: {}, listeners, addEventListener(type, callback) {
    (listeners[type] ||= []).push(callback);
  }, emit(type, event = {}) { for (const callback of listeners[type] || []) callback(event); } };
}
const grip = eventNode(), collapsedTab = eventNode(), dragPane = eventNode();
dragPane.dataset.paneId = 'reader:drag';
dragPane.classList = { add() {}, remove() {}, contains() { return false; } };
dragPane.querySelector = () => grip;
grip.classList = { add() {} };
dragPane.querySelectorAll = () => [grip, collapsedTab];
const dragState = { collapsedPaneIDs: ['reader:drag'], paneOrder: ['reader:drag', 'reader:target'] };
const eventDocument = new EventTarget();
const targetPane = {dataset:{paneId:'reader:target'},getBoundingClientRect:()=>({left:0,right:100})};
dragPane.isConnected=true;
dragPane.getBoundingClientRect=()=>({left:100,right:200});
const dragContext = vm.createContext({
  paneCanCollapse: () => true, Date, activeWorkspaceID:'project', AbortController,
  document:eventDocument, dragPreviewOrder: [],
  track:{getBoundingClientRect:()=>({left:0,top:25,bottom:600}),scrollLeft:0},
  visibleWorkspaceColumns:()=>[targetPane,dragPane],
  orderWithPaneMoved:(id,target,position)=>position==='before'?[id,target]:[target,id],
  applyDragPreviewOrder(order){dragContext.dragPreviewOrder=order;},
  clearDragPreviewOrder(){dragContext.dragPreviewOrder=[];},
  commitWorkspaceColumnOrder(order){dragState.paneOrder=order;}
});
vm.runInContext(['workspaceDropDestination','bindPaneDragging'].map(actual).join('\n'), dragContext);
dragContext.bindPaneDragging([dragPane]);
dragContext.bindPaneDragging([dragPane]);
for (const handle of [grip, collapsedTab]) {
  assert.equal(handle.draggable, false);
  assert.equal(handle.listeners.pointerdown.length, 1, 'Reusing a pane cannot duplicate drag listeners');
}
const pointerStart=(handle,control=false)=>handle.emit('pointerdown',{button:0,pointerId:1,clientX:140,clientY:45,
  target:{closest:()=>control?{tagName:'BUTTON'}:null}});
const pointer=(type,clientX)=>eventDocument.dispatchEvent(Object.assign(new Event(type,{cancelable:true}),{pointerId:1,clientX,clientY:45}));
pointerStart(collapsedTab);
pointer('pointermove',75);
pointer('pointerup',75);
assert.deepEqual(Array.from(dragState.paneOrder), ['reader:target', 'reader:drag']);
assert.deepEqual(dragState.collapsedPaneIDs, ['reader:drag'], 'Dragging must not expand the column');
assert.ok(collapsedTab._suppressExpandUntil > Date.now());
pointerStart(grip,true);
pointer('pointermove',12);
pointer('pointerup',12);
assert.equal(dragState.paneOrder[0],'reader:target','Clicking a header control cannot drag the pane');
pointerStart(grip);
pointer('pointermove',12);
pointer('pointerup',12);
assert.equal(dragState.paneOrder[0],'reader:drag','A pane can be dropped before the first column');
console.log('Collapsed and expanded drag handles support the first slot and keep header controls interactive.');

const tabRow = eventNode(), readerHeader = eventNode(), readerPane = eventNode();
readerPane.dataset.paneId = 'reader:tabs';
readerHeader.classList = new Set();
tabRow.classList = new Set();
readerPane.classList = {add() {}, remove() {}, contains: name => name === 'reader-panel'};
readerPane.querySelector = selector => selector.includes('reader-column-tabs') ? tabRow : readerHeader;
readerPane.querySelectorAll = () => [];
readerPane.isConnected = true;
readerPane.getBoundingClientRect = dragPane.getBoundingClientRect;
dragContext.visibleWorkspaceColumns = () => [targetPane, readerPane];
let dragTime = Date.now();
dragContext.Date = { now: () => dragTime };
dragContext.bindPaneDragging([readerPane]); dragContext.bindPaneDragging([readerPane]);
for (const area of [readerHeader, tabRow]) {
  assert.ok(area.classList.has('pane-header-drag-area'));
  assert.equal(area.draggable, false);
  assert.equal(area.listeners.pointerdown.length, 1);
  dragState.paneOrder = ['reader:target', 'reader:tabs'];
  pointerStart(area,true); pointer('pointermove',12); pointer('pointerup',12);
  assert.equal(dragState.paneOrder[0],'reader:target','Header and tab controls do not start a drag.');
  pointerStart(area); pointer('pointermove',12); pointer('pointerup',12);
  assert.equal(dragState.paneOrder[0],'reader:tabs','Empty header and tab-row space drag the Reader column.');
}
console.log('Blank Reader header and tab-row space reorder entire columns, with interactive controls excluded.');

const railFixture = () => ({ setAttribute() {}, querySelector: () => ({ textContent: '' }) });
const collapseCalls = [];
Object.assign(readerHeader, { setAttribute() {}, querySelector: () => null, querySelectorAll: () => [] });
const readerRail = railFixture();
readerPane.querySelector = selector => ({ ':scope > header': readerHeader, ':scope > .pane-collapsed-tab': readerRail })[selector] || null;
let columnView = 'research';
Object.assign(dragContext, {
  detachedProjectWindow: false, state: { readers: [] }, sourceResultReaderOwner: () => '',
  isProAccount: () => true, currentColumnWorkflowView: () => columnView,
  workspacePrivatePresentationAllowed: () => false, columnGroupIsCollapsed: () => false,
  prepareColumnGroupControls() {}, applyPaneCollapsedState() {},
  setPaneCollapsed: (...args) => collapseCalls.push(args)
});
vm.runInContext(['paneCanCollapse', 'preparePaneCollapse'].map(actual).join('\n'), dragContext);
dragContext.preparePaneCollapse(readerPane);
dragContext.preparePaneCollapse(readerPane);
const blankHeaderClick = { target: { closest: () => null }, preventDefault() {}, stopPropagation() {} };
readerHeader.emit('click', blankHeaderClick);
assert.equal(collapseCalls.length, 0, 'The click that follows a drag must not collapse the Reader.');
dragTime = readerHeader._suppressExpandUntil;
readerHeader.emit('click', { target: { closest: selector => selector.includes('button') ? readerHeader : null } });
assert.equal(collapseCalls.length, 0, 'Reader header controls keep their own click behavior.');
readerHeader.emit('click', blankHeaderClick);
assert.equal(collapseCalls.length, 1, 'Clicking blank header space collapses the Reader once.');
assert.equal(collapseCalls[0][0], readerPane);
assert.equal(collapseCalls[0][1], true);
assert.equal(collapseCalls[0][2].focus, true, 'Collapse moves focus to the Reader rail.');

function columnFixture(id, panelClass = 'workspace-panel') {
  const header = eventNode();
  Object.assign(header, { setAttribute() {}, querySelector: () => null, querySelectorAll: () => [] });
  const selectors = new Map([
    [panelClass === 'shared-report-column' ? '.report-draft-header' : ':scope > header', header],
    [':scope > .pane-collapsed-tab', railFixture()]
  ]);
  const panel = {
    dataset: { paneId: id },
    classList: { contains: name => name === panelClass },
    querySelector: selector => selectors.get(selector) || null
  };
  dragContext.preparePaneCollapse(panel);
  return { panel, header };
}

const notebook = columnFixture('project:notebook:p:note:a', 'notebook-panel');
const sharedNotes = columnFixture('project:notes-index:p', 'notebook-index-panel');
sharedNotes.panel.nextElementSibling = { nextElementSibling: notebook.panel };
const otherColumns = [
  columnFixture('utility:search:one'),
  columnFixture('utility:saved:one'),
  columnFixture('utility:calculator'),
  columnFixture('utility:analysis'),
  columnFixture('project:report-draft:p', 'shared-report-column'),
  notebook,
  sharedNotes
];
for (const column of otherColumns) {
  collapseCalls.length = 0;
  column.header.emit('click', blankHeaderClick);
  assert.equal(collapseCalls.length, 1, `${column.panel.dataset.paneId} collapses from its blank header.`);
  assert.equal(collapseCalls[0][0], column === sharedNotes ? notebook.panel : column.panel);
  assert.match(column.header.title, /Click to collapse/);
}
columnView = 'notebook';
collapseCalls.length = 0;
for (const { header } of otherColumns) header.emit('click', blankHeaderClick);
assert.equal(collapseCalls.length, 0, 'A retained header respects the current view’s collapse rules.');
console.log('Blank-header clicks collapse all eligible columns, with the shared Notes header targeting its editor.');

// Evidence, Notebook and Report move independently; only Evidence detail follows its list.
const savedID = 'utility:saved:one', notebookID = 'project:notebook:p', reportID = 'project:report-draft:p';
const detailID = 'section:detail:evidence';
const orderState = { utilities: {}, utilityInstances: [], paneOrder: ['reader:one', notebookID, savedID, reportID], collapsedPaneIDs: [notebookID] };
const orderContext = vm.createContext({
  columnGroupingEnabled: true,
  applyLinkedPanePlacements: ids => ids, requestLinkedPanePlacement() {}, workspaceProject:()=>null,
  state: orderState, currentColumnWorkflowView:()=> 'research', Set, normalizeColumnGroups, orderColumnGroups, canGroupColumn,
  defaultActivePaneIDs: () => [savedID, notebookID, reportID, 'reader:one'],
  savedPaneIDs: () => [savedID], primarySavedPaneID: () => savedID,
  savedItemDetailIDsForPane: () => [], paneIDForSectionDetail: id => `section:detail:${id}`,
  openProjectDetails: () => [{ id: 'p' }],
  paneIDForProjectNotebook: () => notebookID, paneIDForProjectReportDraft: () => reportID,
  isCodeQuestionPaneID: () => false, openResearchConversationPaneIDs: () => [], openCodeQuestionPaneIDs: () => [],
  isProjectDetailPaneID: () => false, isProjectToolPaneID: () => false,
  searchIDForLinkedReaderPane: () => '', paneIDForResearchConversation: () => ''
});
vm.runInContext(['paneIDForReader', 'sourceResultReaderOwner', 'includeSourceResultReaders', 'orderSourceResultReaders', 'savedEvidenceColumnGroup', 'pairSavedEvidenceDetails', 'pinCriticalWorkflowPanesToLeft', 'workspaceColumnRank', 'orderedWorkspaceColumnIDs', 'isProjectReportDraftPaneID', 'activePaneIDs', 'columnGroupForPane', 'reconcileColumnGroups', 'basePaneGroupForMove', 'paneGroupForMove', 'orderWithPaneMoved'].map(actual).join('\n'), orderContext);
assert.deepEqual(Array.from(orderContext.activePaneIDs()), ['reader:one', notebookID, savedID, reportID]);
for (const member of [savedID, notebookID, reportID]) {
  orderState.paneOrder = ['reader:one', notebookID, savedID, reportID];
  assert.deepEqual(Array.from(orderContext.basePaneGroupForMove(member)), [member]);
  orderState.paneOrder = orderContext.orderWithPaneMoved(member, 'reader:one', 'before');
  assert.deepEqual(Array.from(orderContext.activePaneIDs()), [member, 'reader:one', ...[notebookID, savedID, reportID].filter(id => id !== member)]);
}
orderState.paneOrder = ['reader:one', savedID, notebookID, reportID];
orderState.paneOrder = orderContext.orderWithPaneMoved(notebookID, reportID, 'after');
assert.deepEqual(Array.from(orderContext.activePaneIDs()), ['reader:one', savedID, reportID, notebookID]);
assert.deepEqual(orderState.collapsedPaneIDs, [notebookID]);

// Previously scattered details, custom groups and linked Readers cannot separate the Evidence pair.
orderState.utilityInstances = [{id: 'evidence', key: 'sdc'}];
orderContext.defaultActivePaneIDs = () => [savedID, notebookID, reportID, 'reader:one', detailID];
orderContext.savedItemDetailIDsForPane = id => id === savedID ? ['evidence'] : [];
orderContext.paneIDForUtilityInstance = instance => `utility:${instance.key}:${instance.id}`;
orderContext.sectionDetailsBySearch = () => ({evidence: {sectionID:'5'}});
orderContext.sectionDetailAnchorsBySearch = () => ({evidence: savedID});
orderContext.searchIDForLinkedReaderPane = id => id === 'reader:one' ? 'evidence' : '';
orderState.paneOrder = [savedID, notebookID, 'reader:one', detailID, reportID];
orderState.columnGroups = [{id:'old',paneIDs:[detailID,'reader:one']}];
assert.deepEqual(Array.from(orderContext.activePaneIDs()), [savedID, detailID, notebookID, 'reader:one', reportID]);
assert.deepEqual(Array.from(orderState.columnGroups[0].paneIDs), ['reader:one']);
vm.runInContext(actual('canGroupWorkspaceColumn'), orderContext);
assert.equal(orderContext.canGroupWorkspaceColumn(detailID), false, 'Evidence details cannot be detached into a custom group');
assert.equal(orderContext.canGroupWorkspaceColumn('reader:one'), true);
for (const member of [savedID, detailID]) {
  assert.deepEqual(Array.from(orderContext.basePaneGroupForMove(member)), [savedID, detailID]);
  orderState.paneOrder = orderContext.orderWithPaneMoved(member, reportID, 'after');
  assert.deepEqual(Array.from(orderContext.activePaneIDs()), [notebookID, 'reader:one', reportID, savedID, detailID]);
}
assert.deepEqual(Array.from(orderContext.basePaneGroupForMove('reader:one')), ['reader:one']);
assert.equal(orderContext.orderWithPaneMoved(detailID, savedID, 'before'), null);
const restoredPairOrder = [...orderState.paneOrder];
orderState.paneOrder = JSON.parse(JSON.stringify(restoredPairOrder));
assert.deepEqual(Array.from(orderContext.activePaneIDs()), restoredPairOrder);
// A stored detail pin resolves to Evidence, and the rendered order pairs the detail after that pin.
orderContext.isProAccount = () => true;
orderContext.currentColumnWorkflowView = () => 'research';
vm.runInContext(actual('activePinnedPaneID'), orderContext);
orderState.pinnedPaneID = detailID;
assert.equal(orderContext.activePinnedPaneID(), savedID);
assert.deepEqual(Array.from(orderContext.pairSavedEvidenceDetails([savedID, notebookID, reportID, detailID])), [savedID, detailID, notebookID, reportID]);
assert.deepEqual(orderState.collapsedPaneIDs, [notebookID]);
orderState.pinnedPaneID = '';
orderState.utilityInstances = [];
orderState.columnGroups = [];
orderContext.defaultActivePaneIDs = () => [savedID, notebookID, reportID, 'reader:one'];
orderContext.savedItemDetailIDsForPane = () => [];
orderContext.searchIDForLinkedReaderPane = () => '';
console.log('Evidence, Notebook and Report move independently; saved details stay next to Evidence through moves, group reconciliation, pinning and restored order, without moving Readers.');

vm.runInContext(actual('placeProjectToolPaneInControlOrder'), orderContext);
orderState.paneOrder = [reportID, 'reader:one', savedID];
orderContext.placeProjectToolPaneInControlOrder({id:'p'});
assert.deepEqual(Array.from(orderState.paneOrder).filter(id => id !== notebookID), [reportID, 'reader:one', savedID], 'Opening Notebook preserves Report and other existing column positions');
orderState.paneOrder = [notebookID, 'reader:one', savedID];
orderContext.placeProjectToolPaneInControlOrder({id:'p'});
assert.deepEqual(Array.from(orderState.paneOrder).filter(id => id !== reportID), [notebookID, 'reader:one', savedID], 'Opening Report preserves Notebook and other existing column positions');

context.assistantHistoryOnlyPane = () => false;
vm.runInContext(actual('singleExpandedDividerEdge'), context);
state.collapsedPaneIDs = ['collapsed'];
assert.equal(context.singleExpandedDividerEdge('reader', 'collapsed').side, 'right');
assert.equal(context.singleExpandedDividerEdge('collapsed', 'reader'), null);
assert.equal(context.singleExpandedDividerEdge('reader', 'other-reader'), null);
assert.equal(context.singleExpandedDividerEdge('collapsed', ''), null);
assert.equal(context.singleExpandedDividerEdge('', 'reader').side, 'left');
console.log('Research dividers share width between open neighbors and resize single exposed edges independently.');

// Unique project columns are stripped from both active and stored groups.
orderState.columnGroups = normalizeColumnGroups([{ id: 'mixed', name: 'Research pack', paneIDs: ['reader:one', savedID, notebookID, reportID], columns: { [savedID]: { kind: 'utility' } }, collapsed: true }]);
assert.deepEqual(orderState.columnGroups[0].paneIDs, ['reader:one']);
assert.deepEqual(orderState.columnGroups[0].columns, {});
orderContext.reconcileColumnGroups([]);
assert.deepEqual(Array.from(orderState.columnGroups[0].paneIDs), ['reader:one']);
assert.deepEqual(normalizeColumnGroups([{ id: 'unique-only', paneIDs: [savedID, notebookID, reportID] }]), []);
assert.deepEqual(normalizeWorkspaceLayout(orderState).columnGroups, JSON.parse(JSON.stringify(orderState.columnGroups)));
assert.deepEqual(orderColumnGroups(['a','b','c','d'], [{paneIDs:['a','c']}]), ['a','c','b','d']);
console.log('Saved, Notebook and Report are excluded from active and persisted custom groups; remaining columns are preserved.');

orderContext.columnGroupingEnabled = false;
orderState.columnGroups = [{ id: 'saved', paneIDs: ['reader:one', savedID], collapsed: true }];
orderState.paneOrder = ['reader:one', notebookID, savedID, reportID];
const savedGroups = JSON.stringify(orderState.columnGroups);
assert.equal(orderContext.canGroupWorkspaceColumn('reader:one'), false);
assert.deepEqual(Array.from(orderContext.activePaneIDs()), ['reader:one', notebookID, savedID, reportID]);
assert.deepEqual(Array.from(orderContext.paneGroupForMove('reader:one')), ['reader:one']);
assert.equal(JSON.stringify(orderState.columnGroups), savedGroups);
orderState.columnGroups = [];
orderContext.columnGroupingEnabled = true;

// Reset updates the future expanded widths without changing visibility or group membership.
const resetState = { paneWeights: { a: 950, b: 820 }, collapsedPaneIDs: ['a'], columnGroups: [{ id: 'g', paneIDs: ['b'], collapsed: true }] };
const resetContext = vm.createContext({columnWidthsRestoredContext:"",updateWorkspaceLayoutControls(){},
  columnGroupingEnabled: true,
  state: resetState, track: { scrollLeft: 0, scrollWidth: 1200, clientWidth: 1000, querySelector: () => null, querySelectorAll: () => [] },
  reportScreen: null, workflowPaneIsVisible:()=>true, currentColumnWorkflowView:()=> 'research', workspaceColumnExpansion: null, syncResearchColumnLayout() {},
  activePaneIDs: () => ['a', 'b'], defaultActivePaneIDs: () => ['a', 'b'], defaultPaneWidthForID: () => 600,
  saveWorkspaceState() {}, appendPaneSequence() {}, captureWorkspaceColumnMotion:()=>null, animateWorkspaceColumnMotion() {}
});
vm.runInContext(['isProjectReportDraftPaneID','workspaceColumnRank','orderedWorkspaceColumnIDs','restoreDefaultColumnOrder'].map(actual).join('\n') + '\nasync ' + actual('resetVisibleColumnWidths'), resetContext);
await resetContext.resetVisibleColumnWidths();
assert.deepEqual(JSON.parse(JSON.stringify(resetState.paneWeights)), { a: 600, b: 600 });
assert.deepEqual(resetState.collapsedPaneIDs, ['a']);
assert.equal(resetState.columnGroups[0].collapsed, true);
console.log('Reset restores default widths while preserving collapsed columns and groups.');

// Reopening a saved group restores its own identities, alongside ungrouped columns of the same kinds.
const reopenState = {
  readers: [{ id: 'outside-reader' }],
  utilityInstances: [{ id: 'outside-search', key: 'search', query: 'outside' }, { id: 'outside-research', key: 'analysis' }],
  paneWeights: {}, paneOrder: ['reader:outside-reader'], collapsedPaneIDs: [],
  columnGroups: [{ id: 'saved-group', paneIDs: ['reader:owned', 'utility:search:owned-search', 'utility:analysis:owned-research'], columns: {
    'reader:owned': { kind: 'reader', value: {id:'owned', chapterID: 4}, width: 850, collapsed: true },
    'utility:search:owned-search': { kind:'utility', value:{id:'owned-search',key:'search',query:'fire'},width:600 },
    'utility:analysis:owned-research': { kind:'utility', value:{id:'owned-research',key:'analysis',conversationID:'conversation'},width:700 }
  }}]
};
const reopenContext = vm.createContext({state:reopenState, isProAccount:()=>true, readerColumnLimitReached:()=>false, CSS:{escape:x=>x}, captureColumnGroupContents(){},
  defaultActivePaneIDs:()=>[...reopenState.readers.map(r=>'reader:'+r.id),...reopenState.utilityInstances.map(i=>'utility:'+i.key+':'+i.id)],
  track:{querySelector:()=>null}, pendingGroupReaderPositions:new Map(), researchNewChatDrafts:new Map(), researchDraftPaneIDs:new Set(),
  paneIDForUtilityInstance:i=>'utility:'+i.key+':'+i.id, defaultPaneWidthForID:()=>600, saveWorkspaceState(){}, async transitionWorkspace(){}, showWebNotice(){throw Error('Unexpected missing snapshot');}
});
vm.runInContext('async '+actual('restoreSavedColumnGroup'), reopenContext);
await reopenContext.restoreSavedColumnGroup('saved-group');
assert.equal(reopenState.readers.length,2);
assert.equal(reopenState.utilityInstances.length,4);
assert.equal(reopenState.utilityInstances[0].query,'outside');
assert.equal(reopenState.utilityInstances[2].query,'fire');
assert.equal(reopenState.paneWeights['reader:owned'],850);
assert.ok(reopenState.collapsedPaneIDs.includes('reader:owned'));
const restoredOrder=[...reopenState.paneOrder];
await reopenContext.restoreSavedColumnGroup('saved-group');
assert.equal(reopenState.readers.length,2);
assert.equal(reopenState.utilityInstances.length,4);
assert.deepEqual([...reopenState.paneOrder],restoredOrder);
const roundTrip=normalizeWorkspaceLayout(JSON.parse(JSON.stringify(reopenState)));
assert.equal(roundTrip.columnGroups[0].columns['utility:search:owned-search'].value.query,'fire');
console.log('Saved group reopening restores owned Reader/Search/Research identities, widths and state without duplicates or taking over ungrouped columns.');

// Keyboard/menu stepping reuses the same real grouping + ordering functions as drag.
vm.runInContext(actual('orderWithPaneStepped'), orderContext);
orderState.columnGroups=[];
orderState.paneOrder=['reader:one',savedID,notebookID,reportID];
assert.equal(orderContext.orderWithPaneStepped('reader:one',-1),null);
assert.deepEqual(Array.from(orderContext.orderWithPaneStepped(notebookID,-1)),['reader:one',notebookID,savedID,reportID]);
assert.equal(orderContext.orderWithPaneStepped(reportID,1),null);
orderState.utilities.settings=true;
orderContext.defaultActivePaneIDs=()=>['utility:settings',savedID,notebookID,reportID,'reader:one','reader:two'];
orderState.paneOrder=['utility:settings','reader:one',savedID,notebookID,reportID,'reader:two'];
assert.equal(orderContext.orderWithPaneStepped('utility:settings',1),null,'Pinned Settings cannot move right');
assert.equal(orderContext.orderWithPaneStepped('reader:one',-1),null,'Columns cannot move before pinned Settings');
orderState.columnGroups=[{id:'readers',paneIDs:['reader:one','reader:two']}];
assert.deepEqual(Array.from(orderContext.orderWithPaneStepped('reader:two',1)),['utility:settings',savedID,'reader:one','reader:two',notebookID,reportID]);
assert.deepEqual(orderState.collapsedPaneIDs,[notebookID]);
console.log('Keyboard column moves preserve independent project columns and named groups, boundaries and pinned Settings.');

// Menu activation invokes real movement/collapse helpers without rerendering editors.
let focused=null, menu=null, mountedPass=null, menuSaves=0, collapsedCall=null, expandedPanel=null;
function menuNode(tag='button') {
  return {tag,children:[],attrs:{},listeners:{},style:{},offsetWidth:180,offsetHeight:200,
    get lastElementChild(){return this.children.at(-1);},
    getAttribute(k){return this.attrs[k];},setAttribute(k,v){this.attrs[k]=v;}, addEventListener(k,fn){this.listeners[k]=fn;},
    append(...nodes){this.children.push(...nodes);}, remove(){this.removed=true;},
    focus(){focused=this;}, getBoundingClientRect(){return {left:0,right:600,bottom:50,width:600};},
    getClientRects(){return [this.getBoundingClientRect()];},
    querySelectorAll(){return this.children.filter(x=>x.tag==='button'&&!x.disabled);},
    querySelector(){return this.querySelectorAll()[0]||null;}, contains(){return false;}};
}
const anchor=menuNode(), menuRail=menuNode();
const retainedEditor={value:'Unsent live question',scrollTop:321};
let menuReader=false;
const menuPanel={dataset:{paneId:'reader:one'},editor:retainedEditor,
  getBoundingClientRect:anchor.getBoundingClientRect,
  querySelector:selector=>selector==='.reader-trust'||selector.includes('data-collapse-title-bound')?null:selector.includes('pane-collapsed-tab')?menuRail:anchor,
  classList:{contains:name=>menuReader&&name==='reader-panel'}};
const peerPanel={dataset:{paneId:'reader:two'}};
let menuOrder=['reader:one','reader:two'], menuPro=false;
const menuState={paneOrder:menuOrder,columnGroups:[],readers:[]};
const menuItems = () => menu.children.filter(item => item.tag === 'button');
const menuContext=vm.createContext({state:menuState,columnGroupingEnabled:true,primarySavedPaneID:()=>'',AbortController,isProAccount:()=>menuPro,currentColumnWorkflowView:()=> 'research',workflowPaneIsVisible:()=>true,
  document:{querySelector:()=>null,createElement:tag=>menuNode(tag),body:{append:n=>{menu=n;}},addEventListener(){},get activeElement(){return focused;}},
  window:{innerWidth:1200,innerHeight:800},
  track:{querySelectorAll:()=>[menuPanel,peerPanel]},
  activePaneIDs:()=>menuOrder,paneGroupForMove:id=>[id],openCodeQuestionPaneIDs:()=>[],
  orderWithPaneMoved:()=>[...menuOrder].reverse(),
  appendPaneSequence:nodes=>{mountedPass=nodes;menuOrder=Array.from(menuState.paneOrder);},
  saveWorkspaceState:()=>menuSaves++,workspacePrivatePresentationAllowed:()=>false,
  canGroupColumn:()=>false,columnGroupForPane:()=>{throw Error('Private group lookup for guest');},
  columnExpansionController:()=>({isExpanded:panel=>expandedPanel===panel,expand:panel=>{expandedPanel=panel;},restore:()=>{expandedPanel=null;}}),
  appendReaderMenuControls(){},paneIsCollapsed:()=>false,
  setPaneCollapsed:(...args)=>{collapsedCall=args;menuRail.focus();}
});
vm.runInContext(['paneIDForReader','sourceResultReaderOwner','paneCanCollapse','columnGroupCanCollapse','columnGroupIsCollapsed','canGroupWorkspaceColumn','activePinnedPaneID','togglePinnedPane','orderWithPaneStepped','movePaneOneStep','openColumnGroupMenu'].map(actual).join('\n'),menuContext);
menuState.pinnedPaneID='reader:one';
menuReader=true;
menuContext.openColumnGroupMenu(menuPanel,anchor);
assert.deepEqual(menuItems().map(x=>x.textContent),[], 'Free Reader menus omit Pro actions, even with a stored Pro pin.');
menuReader=false;
assert.equal(menuContext.activePinnedPaneID(),'','A stored Pro pin is inactive on Free.');
menuContext.togglePinnedPane(menuPanel);
assert.equal(menuState.pinnedPaneID,'reader:one','Free cannot change a pin through a stale action handler.');
assert.equal(menuSaves,0);
menuPro=true;
assert.equal(menuContext.activePinnedPaneID(),'reader:one','The original pin preference remains available to Pro.');
for (const view of ['notebook', 'report', 'project-details']) {
  menuContext.currentColumnWorkflowView = () => view;
  menuContext.openColumnGroupMenu(menuPanel,anchor);
  assert(!menuItems().some(item => ['Pin','Unpin'].includes(item.textContent)), `${view} menus omit pin actions.`);
  assert.equal(menuContext.activePinnedPaneID(),'', `A saved Research pin is inactive in ${view}.`);
  menuContext.togglePinnedPane(menuPanel);
  assert.equal(menuState.pinnedPaneID,'reader:one', `A stale action in ${view} cannot change the Research pin.`);
  assert.equal(menuSaves,0);
}
menuContext.currentColumnWorkflowView = () => 'research';
assert.equal(menuContext.activePinnedPaneID(),'reader:one','Returning to Research restores its pin.');
menuContext.openColumnGroupMenu(menuPanel,anchor);
assert(menuItems().some(item => item.textContent === 'Unpin'), 'Research retains the Unpin action.');
menuState.pinnedPaneID='';
menuContext.openColumnGroupMenu(menuPanel,anchor);
assert.equal(menu.attrs['aria-label'],'Column options');assert.equal(anchor.attrs['aria-expanded'],'true');
assert.deepEqual(menuItems().map(x=>x.textContent),['Widen column','Collapse','Pin','Move Left','Move Right']);
assert.equal(menuItems()[3].disabled,true);assert.equal(menuItems()[4].disabled,false);
assert.equal(focused,menuItems()[0]);
menuItems()[2].focus();
menu.listeners.keydown({key:'ArrowDown',preventDefault(){}});assert.equal(focused,menuItems()[4],'Arrow keys skip disabled move');
menuItems()[4].listeners.click();
assert.equal(anchor.attrs['aria-expanded'],'false');assert.equal(focused,anchor);
assert.equal(mountedPass[0],menuPanel);assert.equal(mountedPass[1],peerPanel);
assert.equal(menuPanel.editor,retainedEditor);assert.equal(retainedEditor.value,'Unsent live question');assert.equal(retainedEditor.scrollTop,321);
assert.equal(menuSaves,1);
menuContext.openColumnGroupMenu(menuPanel,anchor);menuItems()[1].listeners.click();
assert.equal(collapsedCall[0],menuPanel);assert.equal(collapsedCall[1],true);assert.equal(collapsedCall[2].focus,true);assert.equal(focused,menuRail);
menuContext.openColumnGroupMenu(menuPanel,anchor);menu.listeners.keydown({key:'Escape',preventDefault(){}});
assert.equal(focused,anchor);assert.equal(anchor.attrs['aria-expanded'],'false');
// Expansion is offered by the shared column menu, including Calculator.
menuContext.openColumnGroupMenu(menuPanel,anchor);menuItems()[0].listeners.click();
assert.equal(expandedPanel,menuPanel);assert.equal(menuPanel.editor,retainedEditor);
menuContext.openColumnGroupMenu(menuPanel,anchor);assert.equal(menuItems()[0].textContent,'Restore width');menuItems()[0].listeners.click();assert.equal(expandedPanel,null);
menuContext.currentColumnWorkflowView=()=> 'notebook';
menuPanel.dataset.paneId='utility:saved:one'; menuContext.openColumnGroupMenu(menuPanel,anchor);
assert(!menu.children.some(item=>item.textContent==='Collapse'), 'Notebook Evidence menus do not offer collapse.');
assert(menu.children.some(item=>item.textContent==='Widen column'), 'Notebook Evidence retains the shared expansion control.');
menuReader=true;
menuPanel.dataset.paneId='reader:one';
menuPanel.dataset.readerId='one';
menuState.readers=[{id:'one',tabs:[{id:'first'},{id:'second'}]}];
menuContext.openColumnGroupMenu(menuPanel,anchor);
assert.deepEqual(menuItems().map(item=>item.textContent), ['Widen column','Move Left','Move Right'],
  'Notebook Reader column actions exclude collapse and tab actions.');
menuContext.currentColumnWorkflowView=()=> 'research';
menuContext.openColumnGroupMenu(menuPanel,anchor);
assert.deepEqual(menuItems().map(item=>item.textContent), ['Widen column','Collapse','Pin','Move Left','Move Right'],
  'Research Reader column actions exclude tab actions even with multiple code tabs.');
menuReader=false;
// Named-group focus restoration selects the first visible member, never hidden siblings.
const groupRail=menuNode(),groupAnchor=menuNode();
const groupPanel={dataset:{paneId:'a'},classList:{contains:()=>false},querySelector:s=>s.includes('pane-collapsed-tab')?groupRail:groupAnchor};
menuContext.track.querySelectorAll=()=>[{dataset:{paneId:'hidden'},classList:{contains:()=>true}},groupPanel];
vm.runInContext(actual('focusColumnGroupControl'),menuContext);
menuContext.paneIsCollapsed=()=>true;menuContext.focusColumnGroupControl({paneIDs:['hidden','a']});assert.equal(focused,groupRail);
menuContext.paneIsCollapsed=()=>false;menuContext.focusColumnGroupControl({paneIDs:['hidden','a']});assert.equal(focused,groupAnchor);
console.log('Column menu actual handlers preserve mounted editors, skip disabled actions, return focus, and keep private groups unavailable to guests.');

// Supplemental Research is independent; unified primary identity is never substituted for it.
orderState.columnGroups=[];
orderState.utilities={analysis:true};
orderState.researchConversationID='primary';
orderState.utilityInstances=[];
orderContext.paneIDForUtilityInstance=instance=>`utility:${instance.key}:${instance.id}`;
vm.runInContext(actual('paneIDForResearchConversation'),orderContext);
const supplemental='research:conversation:retained';
orderContext.defaultActivePaneIDs=()=>['utility:analysis',savedID,supplemental];
orderContext.openResearchConversationPaneIDs=()=>['utility:analysis',supplemental];
orderState.paneOrder=['utility:analysis',savedID];
assert.deepEqual(Array.from(orderContext.activePaneIDs()),['utility:analysis',supplemental,savedID], 'First-open placement stays beside History');
orderState.paneOrder=['utility:analysis',savedID,supplemental];
assert.deepEqual(Array.from(orderContext.basePaneGroupForMove('utility:analysis')),['utility:analysis']);
assert.deepEqual(Array.from(orderContext.basePaneGroupForMove(supplemental)),[supplemental]);
orderState.paneOrder=orderContext.orderWithPaneStepped(supplemental,-1);
assert.deepEqual(Array.from(orderContext.activePaneIDs()),['utility:analysis',supplemental,savedID]);
orderState.paneOrder=orderContext.orderWithPaneStepped(supplemental,-1);
assert.deepEqual(Array.from(orderContext.activePaneIDs()),[supplemental,'utility:analysis',savedID]);
orderState.researchConversationID='';
assert.deepEqual(Array.from(orderContext.basePaneGroupForMove(supplemental)),[supplemental]);
// Use groupable Reader rather than Saved; explicit normalized groups still override independence.
orderState.columnGroups=[{id:'explicit',paneIDs:['utility:analysis',supplemental]}];
assert.deepEqual(Array.from(orderContext.paneGroupForMove(supplemental)),['utility:analysis',supplemental]);
console.log('Supplementary Research moves independently through real identity/order functions and retains its position after normalization.');

// Legacy Code Decisions anchors cannot advertise moves that normalization undoes.
menuState.utilities={analysis:true};
menuContext.openCodeQuestionPaneIDs=()=>['cq:index','cq:record'];
menuContext.openResearchConversationPaneIDs=()=>['research:conversation:retained'];
menuOrder=['utility:analysis','research:conversation:retained','cq:index','cq:record','reader:one','reader:two'];
assert.equal(menuContext.orderWithPaneStepped('research:conversation:retained',1),null);
assert.equal(menuContext.orderWithPaneStepped('cq:record',1),null);
assert.equal(menuContext.orderWithPaneStepped('reader:one',-1),null,'Cannot move across anchored target');
assert.ok(menuContext.orderWithPaneStepped('reader:one',1),'Unrelated neighboring columns remain movable');
console.log('Code Decisions legacy anchors disable only affected move units/targets; unrelated columns remain movable.');

const notebookCollapseContext=vm.createContext({state:{},currentColumnWorkflowView:()=> 'notebook',isProAccount:()=>true});
vm.runInContext(['sourceResultReaderOwner','paneCanCollapse'].map(actual).join('\n'),notebookCollapseContext);
assert.equal(notebookCollapseContext.paneCanCollapse('project:notebook:project:note:a'),false);
assert.equal(notebookCollapseContext.paneCanCollapse('project:notebook:project'),false);
assert.equal(notebookCollapseContext.paneCanCollapse('project:notes-index:project'),false);
assert.equal(notebookCollapseContext.paneCanCollapse('reader:a'),false);
assert.equal(notebookCollapseContext.paneCanCollapse('utility:saved:a'),false,'Notebook Evidence stays expanded.');
console.log('All Notebook columns stay expanded, including Evidence, Readers, the Notes list and editor.');

const searchOwner='utility:search:paired';
const searchReader='reader:search-result', evidenceReader='reader:evidence-result', independent='reader:independent';
orderState.utilityInstances=[];
orderState.utilities={};
orderState.columnGroups=[];
orderState.readers=[{id:'search-result',sourceOwnerPaneID:searchOwner},{id:'evidence-result',sourceOwnerPaneID:savedID},{id:'independent'}];
orderState.paneOrder=[searchReader,savedID,independent,searchOwner,evidenceReader];
orderContext.openCodeQuestionPaneIDs=()=>[];
orderContext.openResearchConversationPaneIDs=()=>[];
orderContext.savedItemDetailIDsForPane=()=>[];
orderContext.defaultActivePaneIDs=()=>orderState.paneOrder;
assert.deepEqual(Array.from(orderContext.activePaneIDs()),[savedID,evidenceReader,independent,searchOwner,searchReader],
  'Restoring a layout places each Reader immediately after its own list.');
assert.deepEqual(Array.from(orderContext.orderWithPaneMoved(searchReader,evidenceReader,'before')),
  [searchOwner,searchReader,savedID,evidenceReader,independent],'Dragging either half moves the list and Reader together.');
assert.deepEqual(Array.from(orderContext.paneGroupForMove(independent)),[independent],'An explicit new Reader moves on its own.');
orderState.pinnedPaneID=searchReader;
assert.equal(orderContext.activePinnedPaneID(),searchOwner,'A stored pin on an attached Reader applies to its list.');
