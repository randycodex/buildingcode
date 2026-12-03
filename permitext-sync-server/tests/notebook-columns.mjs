import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
import {normalizeNotebookColumns, notebookColumnPaneID, createNotebookMountRegistry, createNotebookCatalogCache} from '../public/notebook-columns.js';
import {captureWorkspaceLayout, normalizeWorkspaceLayout} from '../public/workspace-state.js';
import {linkPaneToView} from '../public/workflow-views.js';

const project={id:'project',name:'Test Project'};
const catalogs = createNotebookCatalogCache(() => project.id);
catalogs.set(project.id, [{id:'active'}]);
for (const id of ['a','b','c']) catalogs.set(id, [{id}]);
assert.deepEqual(catalogs.get('a'), [{id:'a'}]);
catalogs.set('d', [{id:'d'}]);
assert.equal(catalogs.size, 4);
assert.equal(catalogs.has('b'), false, 'Discard the oldest inactive list.');
assert.deepEqual(catalogs.get(project.id), [{id:'active'}]);
assert.deepEqual(catalogs.get('a'), [{id:'a'}], 'Recently read lists stay warm.');
catalogs.clear();
assert.equal(catalogs.size, 0);
const initial=[{id:'primary',projectID:'project',cardID:'a',title:'Note A',open:true},
  {id:'second',projectID:'project',cardID:'b',title:'Note B',open:false}];
assert.equal(notebookColumnPaneID(initial[0]),'project:notebook:project');
assert.equal(notebookColumnPaneID(initial[1]),'project:notebook:project:note:second');
assert.equal(normalizeNotebookColumns([...initial,{...initial[0]},{id:'duplicate',projectID:'project',cardID:'a'}]).length,2);
assert.deepEqual(normalizeWorkspaceLayout(captureWorkspaceLayout({notebookColumns:initial})).notebookColumns,initial);

const projects=new Map(),events=[];
const registry=createNotebookMountRegistry(projects,{openCard:(...args)=>events.push(['open',...args])});
const makeMount=(id,cardID)=>({panel:{dataset:{paneId:id,projectId:'project'}},cardID,
  body:`Unsaved text ${cardID}`,scrollTop:123,activeCardID(){return this.cardID;},
  insertionTarget(){return {id:this.cardID,identity:this};},
  insertLinkedReference(id){assert.equal(id,this.cardID);events.push(['insert',id]);},
  async focusCard(id){this.cardID=id;},summary(){return {id:this.cardID,title:this.cardID};},
  hasPendingEdits:()=>true,persistDraft(){events.push(['persist',this.cardID]);},syncDraft(){events.push(['sync',this.cardID]);},
  confirmDiscardIfNeeded:async()=>true,dispose(){events.push(['dispose',this.cardID]);}});
const a=makeMount(notebookColumnPaneID(initial[0]),'a'),b=makeMount(notebookColumnPaneID(initial[1]),'b');
registry.register('project',a.panel.dataset.paneId,a);
const facade=projects.get('project');
registry.register('project',b.panel.dataset.paneId,b);
assert.equal(projects.get('project'),facade,'Adding a column retains the Project facade.');
registry.activate(b.panel.dataset.paneId);assert.equal(facade.insertionTarget().id,'b');
facade.insertLinkedReference('b');assert.deepEqual(events.at(-1),['insert','b']);
await facade.persistDraft();assert(events.some(event=>event[0]==='persist'&&event[1]==='a'));
assert(await facade.syncCard('a'),'Background notes sync through their own mounted editor.');
a.hasPendingEdits=()=>false;
assert.equal(await facade.syncCard('a'),false,'A clean open editor leaves the durable save for the queue to replay.');
assert.equal(await facade.syncCard('missing'),false);
registry.remove(b.panel.dataset.paneId);assert.equal(facade.activeCardID(),'a');
assert.equal(a.body,'Unsaved text a');assert.equal(a.scrollTop,123);
await facade.focusCard('b');assert.deepEqual(events.at(-1),['open','project','b']);

const source=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
function actual(name){const start=source.indexOf(`function ${name}(`);assert(start>=0,name);return source.slice(start,source.indexOf('\n}',start)+2);}
const persistStart=source.indexOf('    async persistForNavigation() {');
const persistEnd=source.indexOf('\n    },',persistStart);
assert(persistStart>=0&&persistEnd>persistStart);
let deviceWrites=0;
const persistence=vm.createContext({notebookRevision:0,async persistFocusedDraft(){if(++deviceWrites===1)persistence.notebookRevision++;}});
vm.runInContext(source.slice(persistStart,persistEnd+6).replace('async persistForNavigation()', 'async function persistForNavigation()'),persistence);
await persistence.persistForNavigation();
assert.equal(deviceWrites,2,'Edits made during a device write must also persist before closing the editor.');
let sequence=0,workspace='workspace',account='account',requests=0,currentView='notebook';
const state={notebooks:[project],notebookColumns:structuredClone(initial),paneWeights:{},paneOrder:[a.panel.dataset.paneId]};
const catalog=new Map([['project',[{id:'a',title:'Note A'},{id:'b',title:'Note B'}]]]);
const context=vm.createContext({state,normalizeNotebookColumns,notebookColumnPaneID,linkPaneToView,
  projectDetailKey:p=>p?.id||'',projectDetailMatches:(a,b)=>a?.id===b?.id,projectIdentity:p=>p,workspaceProject:()=>project,
  projectHasOpenNotebook:p=>state.notebooks.some(item=>item.id===p.id),openNotebooks:()=>state.notebooks,
  captureAccountRequest:()=>account,isCurrentAccountRequest:value=>value===account,
  get activeWorkspaceID(){return workspace;},currentColumnWorkflowView:()=>currentView,hasCapability:()=>true,
  crypto:{randomUUID:()=>`column-${++sequence}`},defaultNotebookPaneWidth:600,
  notebookColumnMounts:registry.mounts,notebookColumnRegistry:registry,notebookMounts:projects,notebookCatalogs:catalog,
  savedPaneIDs:()=>[],placeEvidenceBeforeNotebook(){},saveWorkspaceState(){},
  placePaneAfter(anchor,id){state.paneOrder.splice(state.paneOrder.indexOf(anchor)+1,0,id);},
  async transitionWorkspace(){
    for(const column of state.notebookColumns){const id=notebookColumnPaneID(column);
      if(!column.open){registry.remove(id);continue;}
      if(!registry.mounts.has(id))registry.register('project',id,makeMount(id,column.cardID));
    }
  },whenWorkspacePaneReady:async()=>true,paneIsCollapsed:()=>false,scrollPaneIntoView:id=>events.push(['scroll',id]),syncNotebookNoteTabs(){},syncTopbarProjectToolStates(){assert.equal(context.projectToolTogglePending,false);events.push(['topbar']);},
  projectToolTogglePending:false,notebookNoteOpeningGeneration:0,navigator:{onLine:true},emptyNotebookDocument:()=>({document:[]}),
  async postResearch(path,payload){assert.equal(path,'/notebook/cards/save');requests++;return {card:{id:`new-${requests}`,title:payload.title,document:payload.document}};},
  showWebNotice:async(...args)=>assert.fail(args.join(': '))});
vm.runInContext(['notebookColumnsForProject','notebookPaneIDsForProject','openNotebookNoteColumn','closeNotebookNoteColumn','createNotebookNoteColumn'].map(name=>(['openNotebookNoteColumn','closeNotebookNoteColumn','createNotebookNoteColumn'].includes(name)?'async ':'')+actual(name)).join('\n'),context);
await context.openNotebookNoteColumn(project,{id:'b',title:'Note B'});
assert.equal(registry.mounts.size,1);assert.equal(registry.mounts.has(a.panel.dataset.paneId),false);
assert(events.some(event=>event[0]==='persist'&&event[1]==='a'),'The outgoing Note draft is preserved before its editor closes.');
assert.equal(a.body,'Unsaved text a');assert.equal(a.scrollTop,123);
await context.openNotebookNoteColumn(project,{id:'b',title:'Note B'});
assert.equal(registry.mounts.size,1,'Opening an open note focuses it without duplicating the editor.');
assert.equal(await context.closeNotebookNoteColumn(project,b.panel.dataset.paneId),true);
assert.equal(registry.mounts.size,0,'Closing Notes unmounts its editor.');
assert.equal(state.notebookColumns.find(item=>item.cardID==='b').open,false);
assert.equal(await context.openNotebookNoteColumn(project,{id:'b',title:'Note B'}),true);
assert.equal(registry.mounts.size,1,'The existing Note can be reopened.');
const topbarRefreshesBeforeCreate = events.filter(event=>event[0]==='topbar').length;
await context.createNotebookNoteColumn(project);await context.createNotebookNoteColumn(project);
assert.equal(requests,2);assert.equal(registry.mounts.size,1);
assert.equal(events.filter(event=>event[0]==='topbar').length,topbarRefreshesBeforeCreate+2,'Creation refreshes topbar buttons after clearing the pending state.');
assert.deepEqual(Array.from(catalog.get('project').slice(-2),card=>card.title),['Untitled','Untitled']);
assert.equal(new Set(state.notebookColumns.filter(item=>item.open).map(notebookColumnPaneID)).size,1);
assert.equal(a.body,'Unsaved text a','Closing the old editor preserves its saved draft.');
context.navigator.onLine=false;
await context.createNotebookNoteColumn(project);
const offlineColumn=state.notebookColumns.find(item=>item.newNote);
assert(offlineColumn,'Offline creation opens the pending Note.');
assert.equal(offlineColumn.title,'Untitled');
assert.equal(requests,2,'Offline Note creation does not require a server request.');
assert.equal(registry.mounts.size,1);
await context.createNotebookNoteColumn(project);
assert.equal(registry.mounts.size,1,'Reuse the pending offline Note without duplicating its recovery slot.');
assert.equal(a.body,'Unsaved text a');
assert.equal(normalizeWorkspaceLayout(captureWorkspaceLayout(state)).notebookColumns.find(item=>item.newNote).id,offlineColumn.id);
context.navigator.onLine=true;
let finishSave; const originalSave=context.postResearch;
context.postResearch=()=>new Promise(resolve=>finishSave=resolve);
const lateCreation=context.createNotebookNoteColumn(project);
state.workflowNavigationGeneration=1;
finishSave({card:{id:'late-note',title:'Late Note'}});
await lateCreation;
assert.equal(registry.mounts.size,1,'A late create response cannot open a Note in a subsequently selected view.');
context.postResearch=originalSave;
let release; const activeMount=[...registry.mounts.values()][0];activeMount.confirmDiscardIfNeeded=()=>new Promise(resolve=>release=resolve);
currentView='research';
const closing=context.closeNotebookNoteColumn(project,activeMount.panel.dataset.paneId);workspace='different';release(true);
assert.equal(await closing,false);assert.equal(state.notebookColumns.find(item=>item.id===offlineColumn.id).open,true,'A workspace switch fences a late close.');
workspace='workspace';currentView='notebook';
let releaseEarlier, preparations=0;
activeMount.persistForNavigation=()=>++preparations===1 ? new Promise(resolve=>releaseEarlier=resolve) : Promise.resolve();
const earlier=context.openNotebookNoteColumn(project,{id:'earlier',title:'Earlier'});
const latest=context.openNotebookNoteColumn(project,{id:'latest',title:'Latest'});
assert.equal(await latest,true);releaseEarlier();assert.equal(await earlier,false);
assert.deepEqual(Array.from(state.notebookColumns.filter(item=>item.open),item=>item.cardID),['latest'],'Only the most recent click may leave a Note open.');
const latestMount=[...registry.mounts.values()][0];
latestMount.persistForNavigation=async()=>{throw new Error('Device save failed');};
await assert.rejects(context.openNotebookNoteColumn(project,{id:'unsafe',title:'Unsafe'}),/Device save failed/);
assert.deepEqual(Array.from(state.notebookColumns.filter(item=>item.open),item=>item.cardID),['latest'],'A failed device save leaves the current Note open.');

// A mounted notepad switches documents without replacing its column or showing
// a workspace loading shell, including when a closed per-note record exists.
latestMount.panel.isConnected=true;
const stablePaneID=latestMount.panel.dataset.paneId, stablePanel=latestMount.panel;
context.transitionWorkspace=async()=>assert.fail('A live Note switch must retain the notepad and column layout.');
let liveSelections=0,releaseSelection;
latestMount.focusCard=async(id,{shouldApply})=>{
  liveSelections++;
  if(id==='slow-selection')await new Promise(resolve=>releaseSelection=resolve);
  if(!shouldApply())return;
  latestMount.cardID=id;
  const column=state.notebookColumns.find(item=>notebookColumnPaneID(item)===stablePaneID);
  column.cardID=id;column.title=id;
};
assert.equal(await context.openNotebookNoteColumn(project,{id:'a',title:'Note A'}),true);
assert.equal(registry.mounts.get(stablePaneID).panel,stablePanel);
assert.equal(state.notebookColumns.filter(item=>item.open).length,1);
assert.equal(await context.openNotebookNoteColumn(project,{id:'a',title:'Note A'}),true);
assert.equal(liveSelections,1,'Selecting the current Note does not redraw its editor.');
const slowSelection=context.openNotebookNoteColumn(project,{id:'slow-selection',title:'Slow'});
assert.equal(await context.openNotebookNoteColumn(project,{id:'latest-selection',title:'Latest'}),true);
releaseSelection();assert.equal(await slowSelection,false);
assert.equal(latestMount.activeCardID(),'latest-selection');
latestMount.focusCard=async()=>{throw Error('Incoming Note unavailable');};
await assert.rejects(context.openNotebookNoteColumn(project,{id:'unavailable',title:'Unavailable'}),/Incoming Note unavailable/);
assert.equal(latestMount.activeCardID(),'latest-selection');
assert.equal(registry.mounts.get(stablePaneID).panel,stablePanel,'Failure retains the current editor column.');
facade.dispose();assert.equal(registry.mounts.size,0);assert.equal(projects.size,0);
console.log('Notebook selection passed: only the latest Note stays open, prior drafts persist, offline recovery slots remain reusable, stale opens cannot win and failed saves retain the current editor.');

// The toolbar reflects the actual column order, including an unsaved Note.
const tabColumns=[...initial.map(column=>({...column,open:true})),
  {id:'pending',projectID:'project',cardID:'',title:'Pending Note',open:true},
  {id:'recently-saved',projectID:'project',cardID:'recent',title:'Recently saved Note',open:true}];
const tabs={children:[],replaceChildren(){this.children=[];},append(button){this.children.push(button);}};
const tabState={paneOrder:[notebookColumnPaneID(tabColumns[1]),notebookColumnPaneID(tabColumns[2]),notebookColumnPaneID(tabColumns[0])]};
const tabContext=vm.createContext({syncResearchNoteControls(){},state:tabState,notebookTabs:tabs,newNotebookNoteButton:{},closedNotebookNotesButton:{},closedNotebookNoteChoices:null,notebookClosedMenu:null,
  workspacePrivatePresentationAllowed:()=>true,workspaceProject:()=>project,projectDetailKey:p=>p.id,
  notebookCatalogs:new Map([['project',[{id:'a',title:'Note A'},{id:'closed',title:'Closed Note'},{id:'b',title:'Note B'}]]]),
  notebookColumnsForProject:()=>tabColumns,notebookColumnPaneID,notebookColumnMounts:new Map(),
  hasCapability:()=>true,projectToolTogglePending:false,syncNotebookLanding(notes){tabContext.renderedNotes=notes;},
  document:{createElement(){return {attrs:{},setAttribute(key,value){this.attrs[key]=value;},addEventListener(){}};}}
});
vm.runInContext(actual('syncNotebookNoteTabs'),tabContext);
tabContext.syncNotebookNoteTabs();
assert.deepEqual(tabs.children, [], 'Open notes use the persistent list instead of duplicate toolbar tabs.');
assert.equal(tabs.hidden, true);
assert.deepEqual(Array.from(tabContext.renderedNotes, card=>card.title),['Note A','Closed Note','Note B','Pending Note','Recently saved Note']);
tabState.paneOrder.reverse(); tabContext.syncNotebookNoteTabs();
assert.deepEqual(Array.from(tabContext.renderedNotes, card=>card.title),['Note A','Closed Note','Note B','Pending Note','Recently saved Note'], 'Selecting or moving an editor keeps the note list order stable.');
const savedSummary={id:'recent',title:'Recently saved Note',createdAt:'2026-10-01T12:00:00Z',updatedAt:'2026-11-14T12:00:00Z'};
tabContext.notebookColumnMounts.set(notebookColumnPaneID(tabColumns.at(-1)),{summary:()=>savedSummary});
tabContext.syncNotebookNoteTabs();
assert.equal(tabContext.renderedNotes.find(card=>card.id==='recent').updatedAt,savedSummary.updatedAt,'An open Note retains its edit date while the catalog is unavailable.');
tabColumns[0].open=false;tabContext.syncNotebookNoteTabs();
assert(tabContext.renderedNotes.some(card=>card.id==='a'), 'A closed note remains available in the list.');
const selectedLayout=normalizeWorkspaceLayout({notebookColumns:[{...initial[0],selected:true}, {...initial[1],selected:true}]});
assert.equal(selectedLayout.notebookColumns.filter(column=>column.selected).length,1);
assert.equal(captureWorkspaceLayout(selectedLayout).notebookColumns[0].selected,true,'Selected note survives the workspace snapshot.');

let view='notebook',evidenceID='evidence',visible=true;
const pinState={pinnedPaneID:'reader:research'};
const pinContext=vm.createContext({sourceResultReaderOwner:()=>null,state:pinState,isProAccount:()=>true,currentColumnWorkflowView:()=>view,
  primarySavedPaneID:()=>evidenceID,workflowPaneIsVisible:()=>visible,savedEvidenceColumnGroup:()=>[]});
vm.runInContext(actual('activePinnedPaneID'),pinContext);
assert.equal(pinContext.activePinnedPaneID(),'','Notebook Evidence scrolls with Notes instead of covering them.');
assert.equal(pinState.pinnedPaneID,'reader:research','Notebook leaves the separate Research pin preference intact.');
evidenceID='';assert.equal(pinContext.activePinnedPaneID(),'','Closing Evidence releases the fixed column.');
evidenceID='evidence';visible=false;assert.equal(pinContext.activePinnedPaneID(),'','A hidden Evidence column cannot cover another view.');
visible=true;view='research';assert.equal(pinContext.activePinnedPaneID(),'reader:research');
view='report';assert.equal(pinContext.activePinnedPaneID(),'');
view='notebook';
pinContext.activePaneIDs=()=>['evidence','note:a','note:b'];
pinContext.paneGroupForMove=id=>[id];
pinContext.openCodeQuestionPaneIDs=()=>[];
pinContext.orderWithPaneMoved=(id,target,placement)=>{
  const order=['evidence','note:a','note:b'].filter(item=>item!==id);
  order.splice(order.indexOf(target)+(placement==='after'?1:0),0,id);return order;
};
vm.runInContext(actual('orderWithPaneStepped'),pinContext);
assert.deepEqual(Array.from(pinContext.orderWithPaneStepped('evidence',1)),['note:a','evidence','note:b']);
assert.deepEqual(Array.from(pinContext.orderWithPaneStepped('note:a',-1)),['note:a','evidence','note:b']);
assert.deepEqual(Array.from(pinContext.orderWithPaneStepped('note:b',-1)),['evidence','note:b','note:a']);
console.log('Notebook layout passed: scrolling Evidence, retained Research pin preference and Note buttons in live column order.');

// Closed-note deletion is recoverable and fenced against navigation or local drafts.
for (const mode of ['saved','cancel','navigate','pending-draft','open-saved','open-unsaved','open-changed','open-draft']) {
  let workspaceID='workspace';const requests=[],notices=[];
  const open = mode.startsWith('open-'); let preparations=0;
  const closedProject={id:'project'},closedCard={id:'closed',title:'Closed Note'};
  const closedState={workflowNavigationGeneration:0,notebookColumns:[{id:'closed-column',projectID:'project',cardID:'closed',open},{id:'other-column',projectID:'other',cardID:'other',open:false}]};
  const catalog=new Map([['project',[closedCard,{id:'keep',title:'Retained Note'}]]]);
  const t=vm.createContext({state:closedState,notebookCatalogs:catalog,notebookMounts:new Map(),reportDraftMounts:new Map(),
    captureAccountRequest:()=>({userID:'owner'}),isCurrentAccountRequest:()=>true,get activeWorkspaceID(){return workspaceID;},
    projectDetailKey:p=>p?.id||'',workspaceProject:()=>closedProject,notebookColumnsForProject:()=>closedState.notebookColumns,
    notebookColumnMounts:new Map(open ? [['open',{panel:{dataset:{projectId:'project'}},activeCardID:()=> 'closed',
      async prepareCardMutation(){preparations++;return mode==='open-unsaved'?null:{...closedCard,version:mode==='open-changed'&&preparations>1?8:7};}}]] : []),
    async retireNotebookNoteColumns(){closedState.notebookColumns[0].open=false;},
    loadNotebookDraft:async()=>['pending-draft','open-draft'].includes(mode)?{document:{}}:null,
    async postResearch(path,body){requests.push({path,body});return path.endsWith('/get')?{card:{...closedCard,version:7}}:{};},
    async confirmWebWarning(){if(mode==='navigate')workspaceID='other';return mode!=='cancel';},
    requireCurrentAccountRequest(){},deleteNotebookDraft:async()=>{},deleteNotebookCardSnapshot:async()=>{},loadNotebookProjectSnapshot:async()=>null,
    invalidateInitialProjectFoundation(){},saveWorkspaceState(){},syncNotebookNoteTabs(){},showWebNotice:async(...args)=>notices.push(args)});
  vm.runInContext('async '+actual('moveClosedNotebookNoteToTrash'),t);
  await t.moveClosedNotebookNoteToTrash(closedProject,closedCard,{allowOpen:open});
  const deletion=requests.find(item=>item.path.endsWith('/delete'));
  if(mode==='saved'||mode==='open-saved'){
    assert.equal(deletion.body.recoverable,true);assert.equal(deletion.body.expectedVersion,7);
    assert.equal(closedState.notebookColumns.length,1);assert.equal(closedState.notebookColumns[0].projectID,'other');
    assert.deepEqual(catalog.get('project').map(card=>card.id),['keep']);
  } else assert(!deletion,`${mode} cannot delete a Note.`);
  if(mode==='pending-draft')assert.match(notices[0][1],/draft is preserved/);
}
console.log('Closed-note Trash action passed: current version, recoverable deletion, preserved other Notes, cancelled/stale navigation and pending-draft rejection.');

// Toolbar batch actions keep one recoverable-delete confirmation and preserve version checks.
for(const action of ['trash','cancel','navigate','archive','restore']) {
  const calls=[];let workspaceID='workspace';const currentProject={id:'project'};
  const selected=[{id:'a',title:'A',version:1},{id:'b',title:'B',version:2}];
  const catalog=new Map([['project',[...selected,{id:'keep',title:'Keep',version:3}]]]);
  const t=vm.createContext({state:{workflowNavigationGeneration:0},notebookCatalogs:catalog,notebookColumnMounts:new Map(),notebookMounts:new Map(),reportDraftMounts:new Map(),
    captureAccountRequest:()=>({userID:'owner'}),isCurrentAccountRequest:()=>true,get activeWorkspaceID(){return workspaceID;},projectDetailKey:p=>p?.id||'',workspaceProject:()=>currentProject,
    async confirmWebWarning(){calls.push(['confirm']);if(action==='navigate')workspaceID='other';return action!=='cancel';},
    async moveClosedNotebookNoteToTrash(project,card,options){calls.push(['trash',card.id,options]);return true;},
    loadNotebookDraft:async()=>null,loadNotebookProjectSnapshot:async()=>null,
    async postResearch(path,body){calls.push([path,body]);return {card:{...selected.find(card=>card.id===body.cardID),version:7,archivedAt:body.archived?'2026-10-19':null}};},
    requireCurrentAccountRequest(){},async retireNotebookNoteColumns(project,cardID){calls.push(['retire',cardID]);},syncNotebookNoteTabs(){},refreshOpenSettingsTrash(){},showWebNotice:async(...args)=>assert.fail(args.join(': '))});
  vm.runInContext('async '+actual('mutateNotebookNotesFromMenu'),t);
  const result=await t.mutateNotebookNotesFromMenu(currentProject,selected,{trash:['trash','cancel','navigate'].includes(action),archived:action==='archive'});
  if(action==='cancel'||action==='navigate') {assert.equal(result,false);assert.equal(calls.length,1);continue;}
  assert.equal(result,true);
  if(action==='trash') {
    assert.equal(calls.filter(call=>call[0]==='confirm').length,1);
    const deleted=calls.filter(call=>call[0]==='trash');assert.deepEqual(deleted.map(call=>call[1]),['a','b']);
    assert(deleted.every(call=>call[2].allowOpen&&call[2].skipConfirmation));
  } else {
    const mutations=calls.filter(call=>call[0]==='/notebook/cards/archive');
    assert.deepEqual(mutations.map(call=>call[1].cardID),['a','b']);
    assert(mutations.every(call=>call[1].expectedVersion===7&&call[1].archived===(action==='archive')));
    assert.equal(calls.filter(call=>call[0]==='retire').length,action==='archive'?2:0);
    assert.equal(catalog.get('project').find(card=>card.id==='keep').version,3);
  }
}
console.log('Toolbar Note mutations passed: single Trash confirmation, cancel/navigation fences, archive/restore versions and unrelated Note retention.');

// Removing redundant toolbar actions must not stop Notes list updates.
tabContext.newNotebookNoteButton=null;
tabContext.closedNotebookNotesButton=null;
tabContext.renderedNotes=null;
tabContext.syncNotebookNoteTabs();
assert.ok(tabContext.renderedNotes.some(card=>card.id==='a'));
