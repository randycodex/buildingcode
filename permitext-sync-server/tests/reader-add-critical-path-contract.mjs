import {readerTabs,addReaderTab,openRecentReaderTab,canAddReaderTab,maximumReaderTabs} from '../public/reader-tabs.js';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
import {randomUUID} from 'node:crypto';
import * as syncIdentity from '../public/sync-identity.js';
import {linkPaneToView} from '../public/workflow-views.js';
import {orderColumnGroups} from '../public/workspace-state.js';
const source=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
const readerLimit = source.slice(source.indexOf('const maximumReaderColumns'), source.indexOf('function newReaderState('));
function actual(name) {
  const start=source.search(new RegExp(`(?:async )?function ${name}\\(`));
  assert.ok(start>=0,name);
  return source.slice(start,source.indexOf('\n}',start)+2);
}
function fixture({pro=true,view='notebook',paneIDs=[],groups=[],hidden=[]}={}) {
  let finishRender;
  const rendering=new Promise(resolve=>{finishRender=resolve;});
  const pickers=[], scrolled=[];
  const c=vm.createContext({
    readerTabs,addReaderTab,openRecentReaderTab,canAddReaderTab,maximumReaderTabs,rememberReaderTabPosition(){},retainReaderColumn(){},showWebNotice:async()=>{},confirmWebWarning:async()=>false,
    ...syncIdentity,crypto:{randomUUID},state:{readers:[],paneOrder:[...paneIDs],columnGroups:groups,workflowNavigationGeneration:0},
    pendingLinkedPanePlacements:new Map(),
    CSS:{escape:value=>value},track:{dataset:{},querySelector:()=>null},workflowScrollStore:{capture(){},restore(){}},
    whenWorkspacePaneReady:async()=>true,restoreReaderScrollPositions(){},
    activeWorkspaceID:'project-a',view,accountCurrent:true,needsProject:false,
    isProAccount:()=>pro,
    notifyProjectRequiredForColumn:()=>c.needsProject,
    workspaceColumnsRequireProject:()=>c.needsProject,
    captureAccountRequest:()=>1,isCurrentAccountRequest:()=>c.accountCurrent,
    currentColumnWorkflowView:()=>c.view,
    openReaderCodePicker:(button,pick)=>pickers.push(pick),
    codeOptionVersion:code=>code.version,paneIDForReader:reader=>`reader:${reader.id}`,
    linkPaneToView,saveWorkspaceState(){},enforceReaderPlanLimit(){},
    defaultActivePaneIDs:()=>[...paneIDs,...c.state.readers.map(reader=>`reader:${reader.id}`)],
    activePaneIDs:()=>orderColumnGroups([...c.state.paneOrder,...c.state.readers.map(reader=>`reader:${reader.id}`).filter(id=>!c.state.paneOrder.includes(id))],c.state.columnGroups),
    workflowPaneIsVisible:id=>!hidden.includes(id),
    columnGroupForPane:id=>c.state.columnGroups.find(group=>group.paneIDs.includes(id)),
    readerShortcuts:{activePaneID:()=>c.activeColumn || ''},
    transitionWorkspace:()=>rendering,scrollPaneIntoView:id=>scrolled.push(id)
  });
  vm.runInContext(readerLimit + ['newReaderState','requestLinkedPanePlacement','placePaneAfter','placePaneBefore','applyLinkedPanePlacements','activateNotebookReference','setNotebookReaderHidden','replaceFreeReader','chooseFreeReaderReplacement','openReaderFromToolbar'].map(actual).join('\n'),c);
  return {c,pickers,scrolled,finishRender};
}
const code={prefix:'PC',version:'2022'};
for (const view of ['research','notebook','report','project-details']) {
  const f=fixture({view});
  await f.c.openReaderFromToolbar({});
  assert.equal(f.c.state.readers.length,0,'Wait for an explicit code selection');
  const pending=f.pickers[0](code);
  const reader=f.c.state.readers[0];
  assert.equal(reader.codePrefix,'PC');assert.equal(reader.codeVersion,'2022');
  if(view==='notebook') assert.equal(f.c.state.notebookReferenceActive,'reader');
  assert.equal(reader.chapterID,'','Navigation resolves the first chapter asynchronously');
  assert.deepEqual(Array.from(f.c.state.workflowMembership[`reader:${reader.id}`]),[view]);
  f.finishRender();await pending;
  assert.deepEqual(f.scrolled,[`reader:${reader.id}`]);
}
// A menu opened before a context change must not insert a Reader into the new view.
for (const change of [c=>{c.view='report';},c=>{c.activeWorkspaceID='project-b';},c=>{c.accountCurrent=false;},c=>{c.needsProject=true;},c=>{c.state.workflowNavigationGeneration+=2;}]) {
  const f=fixture();await f.c.openReaderFromToolbar({});change(f.c);
  await f.pickers[0](code);assert.equal(f.c.state.readers.length,0);
}
// Reserve slots synchronously so overlapping menu selections respect plan limits.
for (const pro of [false,true]) {
  const f=fixture({pro,view:'research'});
  await Promise.all(Array.from({length:8}, () => f.c.openReaderFromToolbar({})));
  const pending=f.pickers.map(pick=>pick(code));
  assert.equal(f.c.state.readers.length,pro?6:2);
  assert.equal(new Set(f.c.state.readers.map(r=>r.id)).size,f.c.state.readers.length);
  f.c.view='report';f.finishRender();await Promise.all(pending);
  assert.equal(f.scrolled.length,0,'Late rendering must not reveal a pane over another selected view');
}
{
  const f=fixture({view:'research'});
  f.c.state.readers=Array.from({length:7}, (_,i) => ({id:`legacy-${i}`}));
  const saved=JSON.stringify(f.c.state.readers);
  assert.equal(await f.c.openReaderFromToolbar({}),false);
  assert.equal(JSON.stringify(f.c.state.readers),saved,'Existing Reader sessions above the limit are preserved');
  f.c.state.readers.pop();
  assert.equal(await f.c.openReaderFromToolbar({}),false,'Six columns still fill the available slots');
  f.c.state.readers.pop();
  assert.equal(await f.c.openReaderFromToolbar({}),true,'Closing a Reader makes space for another');
  f.finishRender();await f.pickers[0](code);
  assert.equal(f.c.state.readers.length,6);
  for (const reader of f.c.state.readers) {
    for (let i=1; i<6; i++) addReaderTab(reader,{codePrefix:code.prefix,codeVersion:code.version},`tab-${i}`);
    assert.equal(addReaderTab(reader,code,'seventh'),null);
  }
  assert.equal(f.c.state.readers.reduce((total,reader)=>total+readerTabs(reader).length,0),36);
}
const guarded=fixture();guarded.c.needsProject=true;
assert.equal(await guarded.c.openReaderFromToolbar({}),false);assert.equal(guarded.pickers.length,0);
const free=fixture({pro:false,view:'research'});
await free.c.openReaderFromToolbar({});
free.finishRender();await free.pickers[0](code);
const readerID=free.c.state.readers[0].id;
await free.c.openReaderFromToolbar({});
await free.pickers[1]({prefix:'MC',version:'2022'});
assert.equal(free.c.state.readers.length,2);
assert.equal(free.c.state.readers[0].id,readerID);
assert.equal(free.c.state.readers[0].codePrefix,'PC');
const second=free.c.state.readers[1];
assert.equal(second.codePrefix,'MC');
await free.c.openReaderFromToolbar({});
free.c.confirmWebWarning=async()=>false;
await free.pickers[2]({prefix:'BC',version:'2022'});
assert.equal(free.c.state.readers[0].codePrefix,'PC');
free.c.confirmWebWarning=async(title,message,{alternatives})=>alternatives[0].value;
await free.c.openReaderFromToolbar({});
await free.pickers[3]({prefix:'BC',version:'2022'});
assert.equal(free.c.state.readers.length,2);
assert.equal(free.c.state.readers[0].codePrefix,'BC');
assert.equal(free.c.state.readers[0].id,readerID);
assert.equal(free.c.state.readers[1],second);

// Reader + always inserts first, regardless of the active column or delayed hydration.
const adjacent=fixture({view:'research',paneIDs:['reader:left','utility:search:one','reader:right']});
adjacent.c.activeColumn='utility:search:one';
await adjacent.c.openReaderFromToolbar({});
adjacent.c.activeColumn='reader:right';
const placed=adjacent.pickers[0](code), addedID=`reader:${adjacent.c.state.readers[0].id}`;
assert.deepEqual(Array.from(adjacent.c.state.paneOrder),[addedID,'reader:left','utility:search:one','reader:right']);
adjacent.finishRender();await placed;
assert.deepEqual(adjacent.scrolled,[addedID]);
const grouped=fixture({view:'research',paneIDs:['utility:search:one','utility:analysis:one','reader:right'],groups:[{id:'g',paneIDs:['utility:search:one','utility:analysis:one']}]});
grouped.c.activeColumn='utility:search:one';
await grouped.c.openReaderFromToolbar({});const groupedPending=grouped.pickers[0](code);
assert.equal(grouped.c.state.paneOrder[0],`reader:${grouped.c.state.readers[0].id}`,'New Readers precede the first group without splitting it.');
grouped.finishRender();await groupedPending;
const hidden=fixture({view:'research',paneIDs:['utility:search:hidden','reader:visible'],hidden:['utility:search:hidden']});
await hidden.c.openReaderFromToolbar({});const hiddenPending=hidden.pickers[0](code);
assert.deepEqual(Array.from(hidden.c.state.paneOrder),['utility:search:hidden',`reader:${hidden.c.state.readers[0].id}`,'reader:visible'],'Only visible columns determine the first toolbar position.');
hidden.finishRender();await hiddenPending;
const concurrent=fixture({view:'research',paneIDs:['utility:search:one']});
await concurrent.c.openReaderFromToolbar({});await concurrent.c.openReaderFromToolbar({});
const concurrentPending=concurrent.pickers.map(pick=>pick(code));
assert.deepEqual(Array.from(concurrent.c.state.paneOrder),[...concurrent.c.state.readers].reverse().map(reader=>`reader:${reader.id}`).concat('utility:search:one'),'The newest Reader stays immediately after Reader +, including overlapping selections.');
concurrent.finishRender();await Promise.all(concurrentPending);
console.log('Readers passed: explicit source selection, four working views, project/account/navigation guards, concurrent plan limits and late-render fencing.');

// Notebook's launcher always adds tabs to one Reader, including overlapping
// pickers opened before its first column exists.
{
 const f=fixture({view:'notebook'});
 await Promise.all([f.c.openReaderFromToolbar({}),f.c.openReaderFromToolbar({}),f.c.openReaderFromToolbar({})]);
 const pending=f.pickers.map(pick=>pick(code));assert.equal(f.c.state.readers.length,1);assert.equal(readerTabs(f.c.state.readers[0]).length,1);
 f.finishRender();await Promise.all(pending);
 for(let index=0;index<5;index++)addReaderTab(f.c.state.readers[0],{codePrefix:'BC',codeVersion:'2022'},`extra-${index}`);
 assert.equal(readerTabs(f.c.state.readers[0]).length,6);assert.equal(f.c.state.readers.length,1);
 const reader=f.c.state.readers[0];reader.scrollPosition={contentKey:'PC:2022',sectionID:'kept',blockID:'paragraph',anchorOffset:-83};
 const before=JSON.stringify(f.c.state.readers);let notices=0;f.c.showWebNotice=async()=>notices++;
 const panel={querySelector:()=>null};f.c.track.querySelector=()=>panel;
 let captures=0,restores=0;f.c.workflowScrollStore={capture:()=>captures++,restore:()=>restores++};
 const positions=[];f.c.restoreReaderScrollPositions=map=>positions.push(map.get(`reader:${reader.id}`));
 const pickerCount=f.pickers.length;
 assert.equal(await f.c.openReaderFromToolbar({}),true);assert.equal(f.c.state.notebookReaderHidden,true);assert.equal(captures,1);assert.equal(panel._workflowReaderPosition,reader.scrollPosition);
 assert.equal(JSON.stringify(f.c.state.readers),before,'Closing retains all six tabs and their exact reading sessions');
 assert.equal(await f.c.openReaderFromToolbar({}),true);assert.equal(f.c.state.notebookReaderHidden,false);assert.equal(restores,1);assert.equal(positions[0],reader.scrollPosition);
 assert.equal(notices,0);assert.equal(f.pickers.length,pickerCount,'Reopening restores the same Reader without a picker or a seventh tab');assert.equal(JSON.stringify(f.c.state.readers),before);
}
console.log('Notebook launcher passed: one control/column, concurrent picker safety, six independent tabs and close/reopen with exact reading positions.');
