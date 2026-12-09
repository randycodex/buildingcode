import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
import {normalizeWorkspaceResume, readWorkspaceResume, writeWorkspaceResume, restoreWorkspaceResume,
  captureReportResume, restoreReportResumeScroll} from '../public/workspace-resume.js';

const values = new Map();
const storage = {getItem: key => values.get(key), setItem: (key, value) => values.set(key, value)};
const context = {userID:'owner', workspaceID:'workspace-one', projectID:'project-one'};
const report = {draftID:'older-draft', versionID:'frozen-version', flags:{libraryOpen:true, comparisonOpen:true},
  widths:{libraryWidth:640, pdfComparisonWidth:2400}, scrolls:{document:950, columns:480},
  comparisonScroll:{pdf:1300, versions:240}, outlineSections:[['heading-one',false]],
  title:'Private report text', token:'secret'};
assert.equal(writeWorkspaceResume(storage,'tab-one',context,{view:'report', workflowView:'notebook', report}),true);
const snapshot = readWorkspaceResume(storage,'tab-one',context);
assert.equal(snapshot.view,'report');
assert.equal(snapshot.report.draftID,'older-draft','Refresh retains the selected report rather than choosing the newest draft');
assert.equal(snapshot.report.versionID,'frozen-version');
assert.equal(snapshot.report.widths.pdfComparisonWidth,2400);
assert.equal(snapshot.report.scrolls.document,950);
assert.equal(snapshot.report.scrolls.columns,480);
assert.equal(snapshot.report.comparisonScroll.pdf,1300);
assert.deepEqual(snapshot.report.outlineSections,[['heading-one',false]]);
assert.ok(![...values.values()].join('').includes('Private report text'));
assert.ok(![...values.values()].join('').includes('secret'));
assert.equal(readWorkspaceResume(storage,'tab-two',context),null,'A different tab has its own last screen');
for (const changed of [{userID:'other'},{workspaceID:'other'},{projectID:'other'}]) {
  assert.equal(readWorkspaceResume(storage,'tab-one',{...context,...changed}),null,'Never resume a screen in another account, workspace or project');
}
assert.equal(normalizeWorkspaceResume({...context,view:'unknown'},context),null);
assert.equal(normalizeWorkspaceResume({...context,view:'report',report:{widths:{pdfComparisonWidth:Infinity}}},context).report.widths.pdfComparisonWidth,0);
const details = {section:'checklist',contentScroll:360,scrollLeft:280,columnWidths:[400,700,820],columnScrolls:{context:120,facts:540,checklist:360},text:'Private checklist content'};
assert.equal(writeWorkspaceResume(storage,'tab-details',context,{view:'project-details',details}),true);
const resumedDetails = readWorkspaceResume(storage,'tab-details',context).details;
assert.equal(resumedDetails.section,'context');
assert.equal(resumedDetails.contentScroll,0);
assert.deepEqual(resumedDetails.columnScrolls,{context:120,facts:540});
assert.equal(resumedDetails.scrollLeft,280);
assert.deepEqual(resumedDetails.columnWidths,[400,700,820]);
assert.equal(normalizeWorkspaceResume({...context,view:'project-details',details:{columnWidths:[200,700,820]}},context).details.columnWidths,null);
assert.ok(![...values.values()].join('').includes('Private checklist content'));
assert.equal(normalizeWorkspaceResume({...context,view:'project-details',details:{section:'facts',contentScroll:180}},context).details.columnScrolls,null,
  'Older section snapshots retain their legacy scroll fallback');
assert.equal(normalizeWorkspaceResume({...context,view:'project-details',details:{contentScroll:180}},context).details.contentScroll,180,
  'Snapshots without a selected tab keep their Context scroll position');
assert.equal(readWorkspaceResume({getItem(){throw Error('Unavailable');}},'tab',context),null);
assert.equal(writeWorkspaceResume({setItem(){throw Error('Full');}},'tab',context,{view:'report'}),false);

const opened = [];
const adapters = {isCurrent:()=>true, waitForAccess:async()=>true,
  openWorkflow:view=>{opened.push(view);return true;},
  openReport:state=>{opened.push(['report',state.draftID,state.versionID]);return true;},
  openDetails:state=>{opened.push(['project-details',state.section]);return true;},
  openAccount:state=>{opened.push(['account',state.scroll]);return true;}};
assert.equal(await restoreWorkspaceResume(snapshot,adapters),true);
assert.deepEqual(opened.pop(),['report','older-draft','frozen-version']);
for (const view of ['research','notebook','project-details','account']) {
  const resume = normalizeWorkspaceResume({...context,view,details:{section:'facts'},account:{scroll:410}},context);
  assert.equal(await restoreWorkspaceResume(resume,adapters),true);
}
assert.deepEqual(opened,['research','notebook',['project-details','facts'],['account',410]]);
assert.equal(await restoreWorkspaceResume(snapshot,{...adapters,waitForAccess:async()=>false}),false,
  'Restoration must use existing private workspace access verification');
let current = true, finishAccess;
const delayed = restoreWorkspaceResume(snapshot,{...adapters,isCurrent:()=>current,
  waitForAccess:()=>new Promise(resolve=>{finishAccess=resolve;})});
current=false; finishAccess(true);
assert.equal(await delayed,false,'New navigation or an account change while access loads cancels automatic navigation');

const elements = {'.report-document':{scrollTop:950},'.report-document-columns':{scrollTop:0,scrollLeft:480}};
const panel = {dataset:{libraryOpen:'true'},querySelector:selector=>elements[selector]};
const captured = captureReportResume(panel,{draftID:'older-draft',versionID:'frozen-version',outlineSections:[]});
assert.equal(captured.scrolls.columns,480,'Capture the horizontal document viewport separately from vertical report scrolling');
elements['.report-document'].scrollTop=0; elements['.report-document-columns'].scrollLeft=0;
restoreReportResumeScroll(panel,normalizeWorkspaceResume({...context,view:'report',report:captured},context).report);
assert.equal(elements['.report-document'].scrollTop,950);
assert.equal(elements['.report-document-columns'].scrollLeft,480);

// Exercise the actual startup adapter while its Project is still hydrating.
const app = await readFile(new URL('../public/app.js',import.meta.url),'utf8');
const declaration = name => {
  const start = app.indexOf(`function ${name}(`);
  const open = app.indexOf('{',start);
  let end=open+1,depth=1;
  for (;depth;end++) {if(app[end]==='{')depth++;else if(app[end]==='}')depth--;}
  return app.slice(app.lastIndexOf('\n',start)+1,end);
};
let hydratedProject=null, openedReport=null, restoredReport=null, sharedScroll=null;
const gate={allowed:true,ready:Promise.resolve().then(()=>{hydratedProject={id:'project-one'};})};
const startup=vm.createContext({detachedProjectWindow:false,workspaceResumeReady:false,
  state:{account:{userID:'owner'},workflowNavigationGeneration:0,trackScrollLeft:420},activeWorkspaceID:'workspace-one',tabWorkspaceKey:'tab-one',
  track:{scrollWidth:1350,clientWidth:1000,scrollTo:({left})=>{sharedScroll=left;}},
  sessionStorage:storage,readWorkspaceResume,restoreWorkspaceResume,
  workspaceProject:()=>hydratedProject,projectDetailKey:project=>project?.id||'',
  captureAccountRequest:()=>({userID:'owner'}),isCurrentAccountRequest:()=>true,
  workspaceAccessGateForRender:()=>gate,
  openProjectReportDraft:async(project,options)=>{openedReport={project,options};return true;},
  reportScreen:{isOpen:()=>true},reportDraftMounts:new Map([['project-one',{restorePresentation:async report=>{restoredReport=report;}}]])});
vm.runInContext(`${declaration('workspaceResumeContext')}\n${declaration('restoreWorkspaceAfterRefresh')}`,startup);
await startup.restoreWorkspaceAfterRefresh();
assert.equal(openedReport.options.resume.draftID,'older-draft',
  'Startup reads the tab snapshot after access verification has supplied the Project identity');
assert.equal(restoredReport.scrolls.document,950);
assert.equal(sharedScroll,350,'Restore the shared horizontal position after mounting the Report, within the current width.');
assert.equal(startup.workspaceResumeReady,true);

// Data & Recovery keeps its scroll position while retired source-group state is ignored.
const accountLayout={cards:[{id:'settings-column-recovery-title',scroll:425}],sourceGroups:['2022 Construction Codes',null,7],profile:'Private profile data'};
assert.equal(writeWorkspaceResume(storage,'tab-one',context,{view:'account',account:accountLayout}),true);
const savedAccount=readWorkspaceResume(storage,'tab-one',context).account;
assert.deepEqual(savedAccount.sourceGroups,['2022 Construction Codes']);
assert.ok(![...values.values()].join('').includes('Private profile data'));
const edition={dataset:{sourceGroup:'2022 Construction Codes'},open:false};
const recoveryColumn={getAttribute:()=> 'settings-column-recovery-title',set scrollTop(value){this.restoredScroll=value;}};
const accountScroll={scrollTop:0};
const accountDialog={isConnected:true,querySelector:()=>accountScroll,
  querySelectorAll:selector=>selector==='.settings-source-group'?[edition]:[recoveryColumn]};
startup.toggleAccountDialog=()=>{};
startup.activeAccount=()=>startup.state.account;
startup.document={querySelector:()=>accountDialog};
await startup.restoreWorkspaceAfterRefresh();
assert.equal(recoveryColumn.restoredScroll,425);
assert.equal(edition.open,false,'The retired library selector is not reconstructed from a legacy refresh snapshot');
// Guest authentication is a transient action, not a Settings screen to reopen.
let guestAccountReopens=0;
startup.state.account=null;
startup.toggleAccountDialog=()=>{guestAccountReopens++;};
writeWorkspaceResume(storage,'tab-one',{...context,userID:''},{view:'account',account:accountLayout});
await startup.restoreWorkspaceAfterRefresh();
assert.equal(guestAccountReopens,0,'Refreshing a failed guest sign-in returns to the welcome instead of the old account chooser');
// A stored Research or Notebook view can match a Pro tab with no Project.
const emptyContext = {...context, projectID:''};
const resumedWorkflows = [];
startup.state.account = {userID:'owner'};
startup.workspaceAccessGateForRender = () => ({allowed:true, ready:Promise.resolve()});
startup.workspaceColumnsRequireProject = () => startup.isPro && !hydratedProject;
startup.switchWorkflowView = view => { resumedWorkflows.push(view); return true; };
startup.isPro = true;
hydratedProject = null;
for (const view of ['research','notebook']) {
  assert.equal(writeWorkspaceResume(storage,'tab-one',emptyContext,{view}),true);
  await startup.restoreWorkspaceAfterRefresh();
}
assert.deepEqual(resumedWorkflows,[], 'Refreshing an empty Pro workspace cannot invoke the interactive workspace chooser.');

hydratedProject = {id:'project-one'};
writeWorkspaceResume(storage,'tab-one',context,{view:'notebook'});
await startup.restoreWorkspaceAfterRefresh();
assert.deepEqual(resumedWorkflows,['notebook'],'A selected Project can still restore its last workflow.');

hydratedProject = null;
startup.isPro = false;
writeWorkspaceResume(storage,'tab-one',emptyContext,{view:'research'});
await startup.restoreWorkspaceAfterRefresh();
assert.deepEqual(resumedWorkflows,['notebook','research'],'Free reading can still restore without a Project.');

console.log('Workspace resume passed: per-tab/account/project boundaries, selected drafts and PDFs, layout and scroll, all screens, access fences and storage failure.');
