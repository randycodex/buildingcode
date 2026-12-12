import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFile} from 'node:fs/promises';
import {automaticContentUpdatesEnabled} from '../public/project-update-policy.js';
import {observeProjectUpdate,projectUpdateNotice,acknowledgeProjectUpdates,requireProjectUpdateReview} from '../public/project-update-notices.js';
import {normalizeProjectArtifactRevisionEnvelope,normalizeAccountArtifactRevisionEnvelope,accountArtifactRevisionKey,reduceProjectArtifactRevisions,projectArtifactRevisionKey} from '../public/project-artifact-checkpoints.js';
import {foregroundSyncSchedule,syncCheckpointRequiresFullPull} from '../public/sync-state.js';

assert.equal(automaticContentUpdatesEnabled,false);
const source=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
const actual=name=>{const start=source.search(new RegExp(`(?:async )?function ${name}\\(`));assert(start>=0,name);return source.slice(start,source.indexOf('\n}',start)+2);};
const event=n=>({projectID:'p',domain:'artifacts',version:n,updatedAt:`2026-10-24T04:00:0${n}Z`,details:['notebook'],manual:true});

// Reloaded workflow views render data from the completed pull even if another
// Project change is still awaiting explicit review.
{
 const earlier = {id:'p',name:'Previous name',openQuestions:[],recordsChecklist:[]};
 const pulled = {id:'p',name:'New name',openQuestions:[{id:'phone-question'}],recordsChecklist:[{id:'phone-record'}]};
 const c = vm.createContext({
  activeAccount:()=>({userID:'u'}),
  projectUpdateRecords:()=>({p:{domains:{project:{pending:true}},project:earlier}}),
  projectRecordID:project=>project.id,
  projectIsArchived:()=>false,
  projectUpdateIsApplying:()=>false
 });
 vm.runInContext(actual('projectSummaryWithPendingUpdates'),c);
 const [visible] = c.projectSummaryWithPendingUpdates({projects:[pulled]}).projects;
 assert.equal(visible.name, earlier.name);
 assert.equal(visible.openQuestions, pulled.openQuestions);
 assert.equal(visible.recordsChecklist, pulled.recordsChecklist);
}

// Busy feedback follows the actual in-flight operation and clears afterward.
for(const [syncing,online] of [[false,true],[true,true],[false,false]]) {
 const attributes={},classes=new Set();
 const button={setAttribute:(key,value)=>attributes[key]=value,querySelector:()=>null,classList:{toggle:(name,on)=>on?classes.add(name):classes.delete(name)}};
 const c=vm.createContext({automaticContentUpdatesEnabled,connectionStatus:null,document:{querySelector:()=>button},navigator:{onLine:online},
  activeWorkspaceRecord:()=>({projectID:'p',name:'Test project'}),hasCapability:()=>false,activeAccount:()=>({userID:'u'}),detachedProjectWindow:false,
  projectUpdateRuntimeKey:()=> 'u:p',projectUpdatesApplying:new Set(syncing?['u:p']:[])});
 vm.runInContext(actual('renderProjectUpdateBadge'),c);c.renderProjectUpdateBadge();
 assert.equal(button.hidden,!syncing);assert.equal(button.disabled,syncing||!online);
 assert.equal(classes.has('is-syncing'),syncing);assert.equal(attributes['aria-busy'],String(syncing));
 assert.equal(button.title,!online?'Connect to the internet to sync':`${syncing?'Syncing':'Sync project changes'} · Test project`);
}

// Even an old open tab must use the cheap checkpoint before downloading a full
// sync snapshot. Unchanged data needs no full pull; changed data still does.
for(const changed of [false,true]) {
 const calls=[];
 const content={status:'ready',latestEventID:7,contentMapVersion:9,entitlementFingerprint:'pro'};
 const c=vm.createContext({publicCodeRevision:{probe(){}},canRunForegroundSync:()=>true,foregroundSyncPromise:null,
  captureAccountRequest:()=>1,requireCurrentAccountRequest(){},isCurrentAccountRequest:()=>true,activeAccount:()=>({userID:'u',sessionToken:'token'}),
  syncedContent:content,syncLoadPromise:null,foregroundSyncLastFullPullAt:0,foregroundSyncSchedule,syncCheckpointRequiresFullPull,
  flushPendingProjectCalculations:async()=>{},flushPendingNotebookImages:async()=>{},flushPendingNotebookDrafts:async()=>{},flushSyncOutbox:async()=>({}),syncResultChangesWorkspace:()=>false,
  postJSON:async route=>{assert.equal(route,'/sync/checkpoint');calls.push('checkpoint');return {...content,changed};},
  loadSyncedContent:async()=>{calls.push('full');return {...content,latestEventID:8};},
  migrateLegacyArchivedProjects:async()=>false,refreshSyncedWorkspaceInPlace:async()=>calls.push('render'),updateConnectionStatus(){}});
 vm.runInContext(actual('performForegroundSync'),c);await c.performForegroundSync({manual:true,shouldApply:()=>true});
 assert.deepEqual(calls,changed?['checkpoint','full','render']:['checkpoint']);
}

// A local edit can share a Project revision with an unseen remote Note edit.
// Its receipt must not suppress the next manual check of mounted consumers.
{
 const scope={accountUserID:'u',workspaceID:'w',visibleProjectIDs:new Set(['p'])};
 const envelope=revision=>normalizeProjectArtifactRevisionEnvelope({projectID:'p',storageOwnerUserID:'u',revision,domains:['notebook'],updatedAt:`2026-10-24T04:00:0${revision}Z`},scope);
 let stored=observeProjectUpdate({}, {...event(1),local:true}, 'here');
 const revisions=new Map([[projectArtifactRevisionKey(envelope(1)),envelope(1)]]);
 const c=vm.createContext({rememberReturnSyncRevision(){},automaticContentUpdatesEnabled,projectArtifactRevisions:revisions,accountArtifactRevisions:new Map(),
  currentProjectArtifactScope:()=>scope,normalizeProjectArtifactRevisionEnvelope,normalizeAccountArtifactRevisionEnvelope,accountArtifactRevisionKey,reduceProjectArtifactRevisions,
  broadcastForegroundSyncSignal(){},pendingProjectUpdate:()=>projectUpdateNotice(stored,'p'),
  rememberProjectUpdate:change=>stored=observeProjectUpdate(stored,change,'here'),
  enqueueProjectArtifactConsumerRefresh:()=>assert.fail('Manual revision checks must defer consumer reads to explicit application')});
 vm.runInContext(actual('observeLocalProjectArtifactRevisions')+'\n'+actual('applyProjectArtifactRevisionEnvelopes'),c);
 c.observeLocalProjectArtifactRevisions({projects:[envelope(3)]});
 assert.equal(revisions.get(projectArtifactRevisionKey(envelope(1))).revision,1);
 const result=await c.applyProjectArtifactRevisionEnvelopes([envelope(3)],{manual:true});
 assert.equal(result.refreshes.length,1);assert.equal(projectUpdateNotice(stored,'p').domains.artifacts.version,3);
}

// The visible Evidence/Reader check uses the ordinary cursor pull and refreshes
// only Evidence consumers. Other Project views retain their manual update policy.
{
 const content = {status:'connected',userID:'u',latestEventID:7,contentMapVersion:9,entitlementFingerprint:'pro'};
 const project = {id:'p'};
 const reader = {hidden:false, dataset:{paneId:'reader'}, classList:{contains:name=>name==='reader-panel'}};
 const evidence = {id:'link',projectID:'p',sectionID:101,selectedExcerpts:['Exact passage']};
 let checkpoint, nextSummary, allowResponse;
 let summary = {projectSections:[evidence],savedItems:[],annotations:[]};
 const calls = [], timers = new Map();
 const c = vm.createContext({visibleEvidenceSyncScope:null,visibleEvidenceSyncTimer:null,
  activeWorkspaceID:'w',activeWorkspaceRecord:()=>({projectID:'p'}),accountGeneration:1,syncedContent:content,
  workspaceProject:()=>project,projectDetailKey:item=>item.id,
  workspaceProjectUnavailable:()=>false, renderWorkspaceDeletionWarning(){},
  setWorkspaceProjectAvailability(id, available) { assert.equal(id,'p'); if (!available) calls.push('deleted'); },
  track:{querySelectorAll:()=>[reader]}, readerPrivateContentAllowed:()=>true,
  workspacePrivatePresentationAllowed:()=>true,canRunForegroundSync:()=>true,hasCapability:()=>true,
  activeAccount:()=>({userID:'u',sessionToken:'token'}),
  captureAccountRequest:()=>c.accountGeneration,isCurrentAccountRequest:identity=>identity===c.accountGeneration,
  document:{querySelector:()=>null},
  window:{clearTimeout:id=>timers.delete(id),setTimeout(fn,delay){const id=Symbol();timers.set(id,{fn,delay});return id;}},
  currentContentSummary:()=>summary, projectSectionBelongsToProject:(item,target)=>item.projectID===target.id,
  visibleSyncedTargetKey:item=>String(item.sectionID),syncCheckpointRequiresFullPull,
  async postJSON(path,body){
   assert.equal(path,'/sync/checkpoint'); assert.equal(body.sinceEventID,c.syncedContent.latestEventID);
   assert.equal(body.watchProjectID,'p');
   calls.push('checkpoint'); if (allowResponse) await allowResponse; return checkpoint;
  },
  async loadSyncedContent(){calls.push('pull');summary=nextSummary;c.syncedContent={...content,latestEventID:checkpoint.latestEventID};},
  async refreshSavedPanelInPlace(id,options){
   assert.equal(id,'saved'); assert.equal(options.reuseVerifiedSync,true); assert.equal(options.shouldApply(),true);
   calls.push('evidence'); return true;
  },
  refreshVisibleSyncedDerivedState(){calls.push('reader');}
 });
 vm.runInContext(['visibleEvidenceSyncPanels','projectEvidenceSyncSnapshot','checkVisibleEvidenceSync','scheduleVisibleEvidenceSync'].map(actual).join('\n'),c);
 const checkReader = async () => {
  assert.equal(timers.size,0, "No idle Reader polling");
  const scope = c.visibleEvidenceSyncScope;
  return c.checkVisibleEvidenceSync(scope, () => c.accountGeneration === scope.identity);
 };
 const fire = async delay => {
  assert.equal(timers.size,1);
  const [id,timer]=timers.entries().next().value; assert.equal(timer.delay,delay);timers.delete(id);
  await timer.fn();
 };
 checkpoint={...content,changed:false}; c.scheduleVisibleEvidenceSync();
 await fire(0); assert.deepEqual(calls.splice(0),['checkpoint']);

 checkpoint={...content,latestEventID:8,changed:true};
 nextSummary={...summary,projectSections:[evidence,{...evidence,id:'other',projectID:'other'}]};
 await checkReader(); assert.deepEqual(calls.splice(0),['checkpoint','pull'],'Unrelated changes do not repaint the visible list');

 checkpoint={...content,latestEventID:9,changed:true};
 nextSummary={...summary,projectSections:[]};
 await checkReader(); assert.deepEqual(calls.splice(0),['checkpoint','pull','reader'],'Removal refreshes the visible Reader');

 reader.hidden=true;c.scheduleVisibleEvidenceSync();
 checkpoint={...content,projectAvailable:false,changed:true};
 await checkReader();
 assert.deepEqual(calls.splice(0),['checkpoint','deleted'],'Deletion is reported in Notes without reloading any editor');
 reader.hidden=false;c.scheduleVisibleEvidenceSync();
 checkpoint={...content,latestEventID:10,projectAvailable:true,changed:true}; nextSummary={...summary,projectSections:[evidence]};
 await fire(0); assert.deepEqual(calls.splice(0),['checkpoint','pull','reader'],'Reopening checks immediately and publishes Undo');

 let release; allowResponse=new Promise(resolve=>{release=resolve;});
 const checking=checkReader(); await Promise.resolve(); c.accountGeneration++;
 release();await checking;
 assert.deepEqual(calls.splice(0),['checkpoint'],'An old account response cannot pull or paint');
}

// Repeated lifecycle/mount notifications and cross-tab announcements must never
// schedule a timer or query remote content. Reconnect can still upload our edits.
{
 let writes=0,stops=0;
 const c=vm.createContext({automaticContentUpdatesEnabled,
  stopForegroundSyncLoop:()=>stops++,stopProjectArtifactCheckpointLoop:()=>stops++,
  canRunForegroundSync:()=>true,flushPendingContentWrites:async()=>writes++,
  setTimeout:()=>assert.fail('Manual mode scheduled polling'),
  performForegroundSync:()=>assert.fail('Manual mode fetched remote content'),
  checkVisibleProjectArtifactRevisions:()=>assert.fail('Manual mode checked revisions')});
 vm.runInContext(['startForegroundSyncLoop','startProjectArtifactCheckpointLoop','scheduleProjectUpdateAutoApply','handleForegroundSyncSignal'].map(actual).join('\n'),c);
 c.startForegroundSyncLoop({immediate:true});c.startProjectArtifactCheckpointLoop({immediate:true});c.scheduleProjectUpdateAutoApply();
 for(const type of ['sync-invalidated','sync-complete','project-artifact-revisions','leader-released']) await c.handleForegroundSyncSignal({type});
 assert.equal(stops,2);assert.equal(writes,1);
}
{
 const calls=[];
 const c=vm.createContext({captureAccountRequest:()=>1,requireCurrentAccountRequest:()=>{},
  flushPendingProjectCalculations:async()=>calls.push('calculations'),flushPendingNotebookImages:async()=>calls.push('images'),flushPendingNotebookDrafts:async()=>calls.push('drafts'),
  flushSyncOutbox:async options=>{assert.equal(options.refresh,false);calls.push('writes');}});
 vm.runInContext(actual('flushPendingContentWrites'),c);await c.flushPendingContentWrites();
 assert.deepEqual(calls,['calculations','images','drafts','writes']);
}

function harness(scenario='changed') {
 let stored={},current=true,publicProbes=0;const calls=[];
 const c=vm.createContext({automaticContentUpdatesEnabled,
  notebookColumnMounts:new Map(),connectionStatus:{dataset:{state:scenario.startsWith('pending')?'pending':'clean'}},
  flushPendingContentWrites:async()=>{calls.push('retry-writes');if(scenario==='pending-success')c.connectionStatus.dataset.state='clean';},
  openPendingSyncDetails:async()=>calls.push('pending-details'),
  projectUpdatesApplying:new Set(),projectUpdateAutoGuards:new Map(),projectUpdateReviewRequired:new Set(),projectUpdateEditingGeneration:0,
  publicCodeRevision:{probe:options=>{assert.equal(options.force,true);publicProbes++;return new Promise(()=>{});}},
  activeWorkspaceID:'w',activeWorkspaceRecord:()=>({projectID:'p'}),canonicalUpdateProjectID:x=>x,projectUpdateRuntimeKey:()=> 'u:p',
  captureAccountRequest:()=>({userID:'u'}),isCurrentAccountRequest:()=>current,canRunForegroundSync:()=>scenario!=='offline',
  pendingProjectUpdate:()=>projectUpdateNotice(stored,'p'),projectUpdateRecords:()=>stored,writeProjectUpdateRecords:next=>stored=next,
  acknowledgeProjectUpdates,acknowledgeReturnSyncRevisions(){},renderProjectUpdateBadge(){},workspaceProject:()=>({id:'p'}),projectDetailKey:p=>p.id,projectDetailsScreen:null,
  requirePendingProjectUpdateReview(){stored=requireProjectUpdateReview(stored,'p');},
  confirmWorkspaceTransition:async()=>{calls.push('confirm');return scenario!=='cancel';},
  performForegroundSync:async options=>{calls.push('sync-check');assert(options.shouldApply());
   if(scenario==='editing')c.projectUpdateEditingGeneration++;
   if(scenario==='account')current=false;
   if(scenario==='workspace')c.activeWorkspaceID='other';
   if(scenario==='check-failure')throw Error('offline');
   return {status:'ready'};
  },
  checkVisibleProjectArtifactRevisions:async options=>{calls.push('artifact-check');assert(options.manual);assert(options.shouldApply());
   if(scenario!=='unchanged')stored=observeProjectUpdate(stored,event(2),'here');
   assert.equal(await c.applyProjectUpdatesFromBadge(),false,'Double click cannot duplicate requests');
  },
  refreshSyncedWorkspaceInPlace:()=>assert.fail('A Note update cannot download/render the whole project'),
  refreshProjectArtifactConsumers:async(id,domains,options)=>{calls.push('artifact-read');assert.equal(id,'p');assert.deepEqual(Array.from(domains),['notebook']);assert(options.shouldApply());
   if(scenario==='read-failure')throw Error('offline');
   if(scenario==='newer')stored=observeProjectUpdate(stored,event(3),'here');
   if(scenario==='editing-during-read')c.projectUpdateEditingGeneration++;
   if(options.shouldApply())calls.push('render');
  },saveWorkspaceState:()=>calls.push('save'),showWebNotice:async()=>calls.push('error')});
 vm.runInContext(actual('applyPendingProjectUpdates')+'\n'+actual('applyProjectUpdatesFromBadge'),c);
 return {c,calls,publicProbes:()=>publicProbes,notice:()=>projectUpdateNotice(stored,'p')};
}
{
 const blocked=harness('pending-blocked');assert.equal(await blocked.c.applyProjectUpdatesFromBadge(),false);
 assert.deepEqual(blocked.calls,['retry-writes','pending-details']);
 const saved=harness('pending-success');assert.equal(await saved.c.applyProjectUpdatesFromBadge(),true);
 assert.equal(saved.calls[0],'retry-writes');assert(!saved.calls.includes('pending-details'));
}
for(const scenario of ['changed','unchanged','offline','cancel','editing','editing-during-read','account','workspace','check-failure','read-failure','newer']) {
 const h=harness(scenario);const applied=await h.c.applyProjectUpdatesFromBadge();
 assert.equal(h.publicProbes(),['offline','cancel'].includes(scenario)?0:1,'Only an eligible explicit SYNC checks the app version, once, without waiting for discovery');
 if(scenario==='changed') {assert.equal(applied,true);assert.equal(h.notice(),null);assert(h.calls.includes('render'));}
 if(scenario==='unchanged') {assert.equal(applied,true);assert.deepEqual(h.calls,['confirm','sync-check','artifact-check']);}
 if(scenario==='offline')assert.deepEqual(h.calls,[]);
 if(scenario==='cancel')assert.deepEqual(h.calls,['confirm']);
 if(['editing','editing-during-read','account','workspace'].includes(scenario))assert(!h.calls.includes('render'));
 if(scenario==='read-failure') {assert(h.notice());assert(h.calls.includes('error'));}
 if(scenario==='check-failure')assert(h.calls.includes('error'));
 if(scenario==='newer')assert.equal(h.notice().domains.artifacts.version,3);
 if(scenario==='editing-during-read')assert(h.notice(),'Interrupted reads remain available for the next UPDATE');
}
const disabled=harness();assert.equal(await disabled.c.applyPendingProjectUpdates({automatic:true}),false);assert.deepEqual(disabled.calls,[]);

// Both an open Project tab and a closed cached screen must stop presenting the
// previous snapshot after a manual pull. Mount the replacement directly in an
// open menu, where selecting the current top-level tab is a no-op.
for (const scenario of ['open', 'closed', 'refresh-failed']) {
 const calls=[];
 const presentation={section:'questions',columnScrolls:{questions:72}};
 let synced=false;
 let stored=observeProjectUpdate({}, {projectID:'p',domain:'project',version:2,
  updatedAt:'2026-10-24T04:00:02Z',manual:true}, 'here');
 const panel={};
 const mount={contains:element=>element===panel};
 const screen={element:panel,isOpen:()=>scenario!=='closed',getPresentationState:()=>presentation,
  dispose(){calls.push('dispose');context.projectDetailsScreen=null;}};
 const context=vm.createContext({automaticContentUpdatesEnabled,connectionStatus:null,
  projectUpdatesApplying:new Set(),projectUpdateAutoGuards:new Map(),projectUpdateReviewRequired:new Set(),projectUpdateEditingGeneration:0,
  activeWorkspaceID:'w',activeWorkspaceRecord:()=>({projectID:'p'}),canonicalUpdateProjectID:id=>id,projectUpdateRuntimeKey:()=> 'u:p',
  captureAccountRequest:()=>({userID:'u'}),isCurrentAccountRequest:()=>true,confirmWorkspaceTransition:async()=>true,
  pendingProjectUpdate:()=>projectUpdateNotice(stored,'p'),projectUpdateRecords:()=>stored,
  writeProjectUpdateRecords(records){calls.push('acknowledge');stored=records;},acknowledgeProjectUpdates,
  acknowledgeReturnSyncRevisions(){},renderProjectUpdateBadge(){},saveWorkspaceState(){},
  projectDetailsScreen:screen,workspaceMenu:scenario==='closed'?null:{tab:'project',panels:{project:mount}},
  detachedProjectWindow:false,workspaceProject:()=>({id:'p',openQuestions:synced?[{id:'phone-question'}]:[]}),
  refreshSyncedWorkspaceInPlace:async({shouldApply})=>{assert(shouldApply());synced=true;},
  async openProjectDetailsScreen(section,options){
   assert.equal(section,'questions');assert.equal(options.mount,mount);assert(options.shouldApply());
   assert.deepEqual(context.workspaceProject().openQuestions,[{id:'phone-question'}]);
   if (scenario==='refresh-failed') return false;
   context.projectDetailsScreen={isOpen:()=>true,restorePresentation:snapshot=>{assert.equal(snapshot,presentation);calls.push('restore');}};
   return true;
  },requirePendingProjectUpdateReview(){stored=requireProjectUpdateReview(stored,'p');},showWebNotice:async()=>calls.push('error')});
 vm.runInContext(actual('applyPendingProjectUpdates'),context);
 assert.equal(await context.applyPendingProjectUpdates(),scenario!=='refresh-failed');
 assert.deepEqual(calls,scenario==='open'?['dispose','restore','acknowledge']:
  scenario==='closed'?['dispose','acknowledge']:['dispose','error']);
 assert.equal(Boolean(projectUpdateNotice(stored,'p')),scenario==='refresh-failed');
}
console.log('Manual content updates: no periodic or cross-tab downloads, durable local uploads, one explicit version check, first-use refresh, unchanged fast path, double-click coalescing, cancellation, errors, newer revisions and account/workspace/editor races passed.');

// A foreground user can explicitly check for phone edits before the idle window.
{
 const menu = actual('openWorkspaceContextMenu');
 const start = menu.indexOf('    if (!actionLabel && !onSelected && !detachedProjectWindow');
 assert.ok(start >= 0);
 const action = menu.slice(start,menu.indexOf('    appendMenuAction(projectSection, { label: "Manage workspaces"',start));
 const actions=[], requests=[];
 const c=vm.createContext({actionLabel:'',onSelected:null,detachedProjectWindow:false,activeWorkspaceRecord:()=>({projectID:'p'}),
   projectSection:{},appendMenuAction:(_,a)=>actions.push(a),canRunForegroundSync:()=>true,
   applyPendingProjectUpdates:options=>requests.push(options)});
 vm.runInContext(actual('applyProjectUpdatesFromBadge')+action,c);
 assert.equal(actions[0].label,'Sync project');
 assert.equal(requests.length,0);
 actions[0].run();
 assert.equal(requests[0].checkForUpdates,true);
 c.actionLabel='Add to Note';
 vm.runInContext(action,c);
 assert.equal(actions.length,1);
}
