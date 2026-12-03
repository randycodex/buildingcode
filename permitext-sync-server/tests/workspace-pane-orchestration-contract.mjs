import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";
import { createWorkspacePaneHydrator } from "../public/workspace-pane-hydration.js";

const source = await readFile(new URL("../public/app.js", import.meta.url), "utf8");
function actual(name) {
  const start = source.search(new RegExp(`(?:async )?function ${name}\\(`));
  const end = source.indexOf("\n}", start);
  assert.ok(start >= 0 && end > start, name);
  return source.slice(start, end + 2);
}
const deferred = () => { let resolve, reject; const promise = new Promise((a,b) => { resolve=a; reject=b; }); return { promise, resolve, reject }; };
const tick = async () => { for (let i=0;i<8;i++) await Promise.resolve(); };
let trackScrollLeft = 127, scrollWrites = 0;
const track = { children: [],
  get scrollLeft() { return trackScrollLeft; },
  set scrollLeft(value) { scrollWrites++; trackScrollLeft = value; },
  querySelectorAll() { return this.children; }
};
const reveals = [];
function pane(id, loading=false) {
  const status = { textContent: "Loading" }, retry = { hidden: true }, classes = new Set();
  return {
    dataset: { paneId: id, ...(loading ? { workspacePaneLoading: "true" } : {}) },
    isConnected: false, parentNode: null, scrollTop: 0, draft: "unchanged unsaved text", selection: [4, 12],
    classList: { contains: name => classes.has(name), add: (...names) => names.forEach(name => classes.add(name)),
      remove: (...names) => names.forEach(name => classes.delete(name)),
      toggle(name, enabled) { if(enabled) classes.add(name); else classes.delete(name); } }, setAttribute() {}, querySelectorAll: () => [],
    querySelector: (selector) => selector.includes("retry") ? retry : status,
    replaceWith(next) {
      const index = track.children.indexOf(this); assert.ok(index >= 0);
      track.children[index] = next; next.isConnected = true; next.parentNode = track;
      this.isConnected = false; this.parentNode = null;
    }
  };
}
function element() {
  const node = pane("");
  node.children = [];
  let ownText = "";
  Object.defineProperty(node, "textContent", {
    get: () => ownText + node.children.map(child => child.textContent || "").join(""),
    set: value => { ownText = String(value); node.children = []; }
  });
  node.replaceChildren = (...children) => { ownText = ""; node.children = children; };
  node.listeners = new Map();
  node.append = (...children) => node.children.push(...children);
  node.addEventListener = (type, listener) => node.listeners.set(type, listener);
  node.click = () => node.listeners.get("click")?.();
  node.querySelector = (selector) => {
    const className = selector.includes("retry") ? "workspace-pane-retry" : selector.replace(/^\./, "");
    for (const child of node.children) {
      if ((child.className || "").split(" ").includes(className)) return child;
      const nested = child.querySelector(selector);
      if (nested) return nested;
    }
    return null;
  };
  return node;
}
let descriptors = [], generation = 1, accountCurrent = true, appendCalls = 0, capability = true;
const discarded = []; let pinnedDividerRefreshes = 0;
const sandbox = vm.createContext({notebookReferenceTransition:undefined,isProAccount:()=>true,
  workflowPaneIsVisible: () => true, currentColumnWorkflowView: () => 'research',
  sourceResultReaderOwner: () => '',
  createWorkspacePaneHydrator, Map, Set, JSON, Promise, track, state: {pinnedPaneID: "report"},
  get workspaceRenderGeneration() { return generation; },
  activeWorkspaceID: "workspace", captureAccountRequest: () => ({}), isCurrentAccountRequest: () => accountCurrent,
  pendingWorkspacePaneRevealID: null, pendingWorkspacePaneRevealBehavior: "smooth",
  scrollPaneIntoView(id, behavior) { reveals.push({id, behavior}); sandbox.pendingWorkspacePaneRevealID = ""; },
  workspacePaneDescriptors: () => descriptors.map(item => ({...item})), hasCapability: () => capability, isProAccount: () => capability,
  document: { createElement: element }, circleXIconSVG: () => "",
  appendPaneSequence(panes) {
    appendCalls++;
    track.children.forEach(p => { p.isConnected=false; p.parentNode=null; });
    track.children=panes;
    panes.forEach(p => { p.isConnected=true; p.parentNode=track; });
  },
  disposeUnpublishedWorkspacePane: (p) => discarded.push(p),
  applyPaneWeight() {}, ensureWorkspacePanelAccessibleName() {}, preparePaneCollapse() {}, bindPaneDragging() {},
  refreshColumnGroupPresentation() {}, refreshPinnedPaneDivider() { pinnedDividerRefreshes++; }, updateCollapsedPaneDividers() {}, bindReaderScrollIndicator() {},
  updateReaderScrollIndicator() {}, enhanceSelect() {}, restoreReaderScrollPositions() {}, notifyWorkspaceLayoutChange() {}
});
vm.runInContext(`let workspacePaneHydrator=null,workspacePaneViewportObserver=null,workspacePaneViewportRestore=null; const workspacePaneReadyWaiters=new Set(); ${actual("activePinnedPaneID")}\n${actual("finishWorkspacePaneReady")}\n${actual("whenWorkspacePaneReady")}\n${actual("workspacePaneContextIsCurrent")}\n${actual("createReportPaneHeader")}\n${actual("showColumnLoadingStatus")}\n${actual("createWorkspacePaneLoadingShell")}\n${actual("getWorkspacePaneHydrator")}\n${actual("mountWorkspacePanesIndependently")}\n globalThis.mount=(context, options={})=>mountWorkspacePanesIndependently(context,{...options,shellReady:true}); globalThis.whenReady=whenWorkspacePaneReady; globalThis.hydrator=()=>workspacePaneHydrator;`,sandbox);
const context = () => ({ key:"account:workspace",workspaceID:"workspace",identity:{},generation });
const mountAndSettle = async (context, options) => { await sandbox.mount(context, options); await sandbox.hydrator().settled(); };
const descriptor = (id, load) => ({id,label:id,identity:id,load,close(){}, ...(id === "report" ? {ownerClass:"report-draft-panel"} : {})});

const editor=pane("notebook"); editor.dataset.workspacePaneIdentity="notebook";
track.children=[editor]; editor.isConnected=true; editor.parentNode=track;
const slow=deferred(), search=pane("search");
descriptors=[descriptor("notebook",()=>{throw Error("Healthy editor must not reconstruct");}),descriptor("report",()=>slow.promise),descriptor("search",()=>search)];
let settled=false;
const first=sandbox.mount(context()).then(value=>{settled=true;return value;});
assert.deepEqual(track.children.map(p=>p.dataset.paneId),["notebook","report","search"],"All sized shell slots publish synchronously in requested order.");
const loadingIcon = track.children[1].querySelector('.column-loading-indicator');
assert(loadingIcon, 'A pending column displays the shared loading icon.');
assert.equal((loadingIcon.innerHTML.match(/<rect /g) || []).length, 12);
assert.equal(loadingIcon.querySelector('.sr-only').textContent, 'Loading report…');
const searchReady=sandbox.whenReady("search");
let reportReady=false; const reportTarget=sandbox.whenReady("report").then(value=>{reportReady=value;return value;});
sandbox.pendingWorkspacePaneRevealID = "search";
await tick();
assert.deepEqual(reveals, [{id: "search", behavior: "smooth"}], "Search becoming ready continues the requested smooth opening scroll.");
assert.equal(scrollWrites, 0, "Hydration must not cancel scrolling by assigning the same track position.");
assert.equal(await searchReady,true);
assert.equal(reportReady,false,"Target readiness does not wait for unrelated panes.");
assert.equal(track.children[2],search,"Search publishes while Report is held.");
assert.equal(settled,true,"Shell-ready caller resolves while unrelated Report remains pending.");
assert.equal(track.children[0],editor); assert.equal(editor.draft,"unchanged unsaved text"); assert.deepEqual(editor.selection,[4,12]);
assert.equal(appendCalls,1,"Completion must not republish the whole pane sequence.");
assert.equal(track.scrollLeft,127);
const report=pane("report"); slow.resolve(report); await first; await sandbox.hydrator().settled(); assert.equal(await reportTarget,true);
assert.equal(track.children[1],report); assert.equal(appendCalls,1);
assert.equal(reveals.length, 1, "An unrelated column completion cannot take over the opening scroll.");
assert.equal(scrollWrites, 0, "An unrelated column completion cannot stop the active smooth scroll.");
assert.equal(report.classList.contains("is-pinned"),true,"Async hydration preserves the stored pin on the replacement pane");
assert.equal(pinnedDividerRefreshes,1,"Only pinned hydration reconnects its width observer/divider");

// Explicit refresh creates a fresh attempt even when persistent content identity matches.
const refreshed=pane("search"); descriptors=[descriptor("notebook",()=>editor),descriptor("report",()=>report),descriptor("search",()=>refreshed)];
generation++;
sandbox.pendingWorkspacePaneRevealID = "search";
sandbox.pendingWorkspacePaneRevealBehavior = "auto";
await mountAndSettle(context(),{refreshPaneIDs:["search"]});
assert.deepEqual(reveals.at(-1), {id: "search", behavior: "auto"}, "Explicit instant positioning also retains its requested behavior after hydration.");
assert.equal(track.children[2],refreshed); assert.equal(track.children[0],editor);

// Settings refresh restores its previous internal scroll without moving neighbors.
const settings=pane("utility:settings"); settings.scrollTop=340;
descriptors=[descriptor("notebook",()=>editor),descriptor("utility:settings",()=>settings)]; generation++;
await mountAndSettle(context());
const settingsReplacement=pane("utility:settings");
descriptors=[descriptor("notebook",()=>editor),descriptor("utility:settings",()=>settingsReplacement)]; generation++;
await mountAndSettle(context(),{refreshPaneIDs:["utility:settings"]});
assert.equal(settingsReplacement.scrollTop,340); assert.equal(track.children[0],editor);

// Close/reopen the same ID: the first network result must never replace the new shell.
const old=deferred(), replacement=deferred();
descriptors=[descriptor("notebook",()=>editor),descriptor("late",()=>old.promise)]; generation++;
await sandbox.mount(context()); const oldBatch=sandbox.hydrator().settled(); const closedTarget=sandbox.whenReady("late"); await tick();
descriptors=[descriptor("notebook",()=>editor)]; generation++; await mountAndSettle(context()); assert.equal(await closedTarget,false);
descriptors=[descriptor("notebook",()=>editor),descriptor("late",()=>replacement.promise)]; generation++;
await sandbox.mount(context()); const newBatch=sandbox.hydrator().settled(); const newTarget=sandbox.whenReady("late"); await tick();
const stale=pane("late"), current=pane("late"); old.resolve(stale); await oldBatch;
assert.ok(discarded.includes(stale)); assert.notEqual(track.children[1],stale);
replacement.resolve(current); await newBatch; assert.equal(await newTarget,true); assert.equal(track.children[1],current);

// Rejection and retry are confined to one slot.
let attempts=0; const recovered=pane("failure");
descriptors=[descriptor("notebook",()=>editor),descriptor("failure",()=>{ if (++attempts===1) throw Error("synthetic failure"); return recovered; })]; generation++;
const failureMount=sandbox.mount(context()); const failedTarget=sandbox.whenReady("failure"); await failureMount; await sandbox.hydrator().settled(); assert.equal(await failedTarget,false); const failureShell=track.children[1];
assert.equal(failureShell.querySelector("retry").hidden,false);
assert.equal(failureShell.querySelector('.column-loading-indicator'),null,'A loading icon cannot mask a load error.');
assert.equal(await sandbox.whenReady("failure"),false,"A late readiness subscriber sees terminal failure immediately.");
failureShell.querySelector("retry").click(); assert.equal(failureShell.dataset.workspacePaneUnavailable,"false"); assert(failureShell.querySelector('.column-loading-indicator'),'Retry restores the loading icon.'); const retryTarget=sandbox.whenReady("failure"); await sandbox.hydrator().settled(); assert.equal(await retryTarget,true);
assert.equal(track.children[1],recovered); assert.equal(track.children[0],editor);

// Workspace transition placeholders are not healthy rendered panes.
const transition=pane("transition"); transition.classList.contains=(name)=>name==="workspace-switch-placeholder";
track.children=[transition]; transition.isConnected=true; transition.parentNode=track;
const opened=pane("transition"); descriptors=[descriptor("transition",()=>opened)]; generation++;
await mountAndSettle(context()); assert.equal(track.children[0],opened);

// Capability changes refresh locked surfaces, while unchanged capabilities reuse them.
let accessLoads=0;
descriptors=[descriptor("access",()=>{accessLoads++; return pane("access");})]; generation++;
await mountAndSettle(context()); const enabled=track.children[0];
generation++; await mountAndSettle(context()); assert.equal(track.children[0],enabled);
sandbox.state.pinnedPaneID='access';
capability=false; generation++; await mountAndSettle(context()); assert.notEqual(track.children[0],enabled);
assert.equal(track.children[0].classList.contains('is-pinned'),false,'Free hydration must not activate a stored Pro pin.');
assert.equal(sandbox.state.pinnedPaneID,'access','Free hydration preserves the dormant Pro preference.');
assert.equal(accessLoads,2);

// Use the actual descriptor builder to exercise pane-specific editor access.
const editorCapabilities = new Map([['projects',true],['notebook',true],['professional-exports',true],['research',true],['saved-work',true],['code-question-workspace',true]]);
sandbox.hasCapability = key => editorCapabilities.get(key) ?? false;
const editorBuilds = new Map();
const buildEditor = (id, required) => {
  editorBuilds.set(id,(editorBuilds.get(id)||0)+1);
  const result=pane(id); result.privateContent=editorCapabilities.get(required) ? `Private ${id}` : null;
  return result;
};
const noop=()=>{};
const descriptorContext=vm.createContext({notebookReferenceTransition:undefined,isProAccount:()=>true,
  workspaceColumnsRequireProject:()=>false,workspaceProject:()=>null,
  captureAccountRequest:()=>({}), activeWorkspaceID:"workspace", isCurrentAccountRequest:()=>true,
  state:{utilities:{},utilityInstances:[],readers:[]},detachedProjectWindow:false,
  genericWorkboardIsOpen:()=>true,genericWorkboardIdentity:{id:'board'},
  paneIDForProjectWorkboard:()=> 'workboard',workboardProjectID:p=>p.id,renderProjectWorkboard:()=>buildEditor('workboard','projects'),closeGenericWorkboard:noop,
  openProjectDetails:()=>[{id:'project'}],projectDetailKey:p=>p.id,
  notebookColumnsForProject:()=>[{id:'primary',projectID:'project',open:true}],notebookColumnPaneID:()=> 'notebook',closeNotebookNoteColumn:noop,projectHasOpenNotebook:()=>true,paneIDForProjectNotebook:()=> 'notebook',renderProjectNotebook:()=>buildEditor('notebook','notebook'),closeProjectNotebook:noop,
  projectHasOpenReportDraft:()=>true,paneIDForProjectReportDraft:()=> 'report',renderProjectReportDraft:()=>buildEditor('report','professional-exports'),closeProjectReportDraft:noop,
  releaseSurfaceVisibility:{coordination:false},openCodeQuestionPaneIDs:()=>[],researchConversationPaneIsOpen:()=>false,supplementalResearchConversationIDs:[]
});
vm.runInContext('const initialProjectFoundationScopes=new Set();'+actual('createInitialProjectFoundationScope')+actual('projectInformationStateKey')+actual('restoreAssistantConversationOwners')+actual('workspacePaneDescriptors'),descriptorContext);
descriptors=descriptorContext.workspacePaneDescriptors();generation++;await mountAndSettle(context());
assert.equal(descriptors.find(item=>item.id==='notebook').deferWhileHidden,true,'Actual Notes descriptors opt into deferral');
assert.ok(!descriptors.some(item=>item.paneID === "report"), "Report is a separate screen; its access fence is tested in report-screen-contract");
const liveEditors=new Map(track.children.map(node=>[node.dataset.paneId,node]));
for(const [id,node] of liveEditors) node.draft=`Unsaved ${id} text`;
for(const unrelated of ['research','saved-work','code-question-workspace']) {
 editorCapabilities.set(unrelated,false);generation++;await mountAndSettle(context());
 for(const [id,node] of liveEditors) {
  assert.equal(track.children.find(item=>item.dataset.paneId===id),node,`${unrelated} cannot replace ${id}`);
  assert.equal(node.draft,`Unsaved ${id} text`);
  assert.equal(editorBuilds.get(id),1,`${unrelated} cannot reconstruct the dirty ${id} controller`);
 }
}
for(const [id,required] of [['notebook','notebook'],['workboard','projects']]) {
 const prior=track.children.find(node=>node.dataset.paneId===id);
 editorCapabilities.set(required,false);generation++;
 await sandbox.mount(context());
 assert.equal(prior.isConnected,false,`Revoked ${required} removes the previously private pane before replacement loads`);
 await sandbox.hydrator().settled();
 const locked=track.children.find(node=>node.dataset.paneId===id);
 assert.notEqual(locked,prior);assert.equal(locked.privateContent,null);assert.equal(editorBuilds.get(id),2);
}

// An editor belonging to an unopened workflow keeps its slot without building
// the editor or requesting its foundation. Once opened, hiding must retain the
// same controller, unsaved text, selection and undo history.
let noteVisible=false, lazyBuilds=0, releases=0;
const lazyNote=pane('lazy-note'); lazyNote.undo=['prior edit'];
sandbox.workflowPaneIsVisible=id=>id!=='lazy-note'||noteVisible;
descriptors=[{...descriptor('lazy-note',()=>{lazyBuilds++;return lazyNote;}),deferWhileHidden:true,
  foundationScope:{release(){releases++;}}}, {...descriptor('public-reader',()=>pane('public-reader')),publicContent:true}];
generation++;await mountAndSettle(context());
assert.equal(lazyBuilds,0,'Research must not construct a hidden Notes editor');
assert.equal(track.children[0].dataset.workspacePaneDeferred,'true');
assert.equal(track.children[1].dataset.workspacePaneLoading,undefined,'Public Reader still publishes');
assert(releases>0,'Deferred editor releases its unused foundation lease');
generation++;await mountAndSettle(context());assert.equal(lazyBuilds,0,'Unrelated refreshes cannot wake the hidden editor');
const deferredShell=track.children[0];
noteVisible=true;generation++;await mountAndSettle(context());
assert.equal(lazyBuilds,1);assert.equal(track.children[0],lazyNote);
assert.equal(deferredShell.dataset.workspacePaneDeferred,undefined,'Opening the workflow clears deferred loading state');
lazyNote.draft='still unsaved';lazyNote.selection=[2,8];const undo=lazyNote.undo;
noteVisible=false;generation++;await mountAndSettle(context());
assert.equal(track.children[0],lazyNote,'A mounted editor survives hiding');
noteVisible=true;generation++;await mountAndSettle(context());
assert.equal(lazyBuilds,1);assert.equal(track.children[0],lazyNote);
assert.equal(lazyNote.draft,'still unsaved');assert.deepEqual(lazyNote.selection,[2,8]);assert.equal(lazyNote.undo,undo);
sandbox.workflowPaneIsVisible=()=>true;

// A saved horizontal position determines which columns load during the switch.
let viewportObserver;
const positions = {left:0, onscreen:400, right:800};
track.getBoundingClientRect=()=>({left:0,right:400});
track.scrollTo=({left})=>{trackScrollLeft=left;};
sandbox.IntersectionObserver=class {
  constructor(callback) {this.callback=callback;viewportObserver=this;}
  observe() {} unobserve() {} disconnect() {this.disconnected=true;}
};
const originalLoadingShell = sandbox.createWorkspacePaneLoadingShell;
sandbox.createWorkspacePaneLoadingShell = descriptor => {
  const shell = originalLoadingShell(descriptor);
  shell.getBoundingClientRect = () => ({
    left:positions[descriptor.id]-trackScrollLeft,right:positions[descriptor.id]-trackScrollLeft+400,width:400
  });
  return shell;
};
const viewportStarts=[];
descriptors=Object.keys(positions).map(id=>descriptor(id,()=>{viewportStarts.push(id);return pane(id);}));
generation++;
vm.runInContext('workspacePaneViewportRestore={workspaceID:"workspace",scrollLeft:400}',sandbox);
await mountAndSettle(context());
vm.runInContext('workspacePaneViewportRestore=null',sandbox);
assert.deepEqual(viewportStarts,['onscreen']);
const leftShell=track.children[0], rightShell=track.children[2];
assert.equal(leftShell.dataset.workspacePaneViewportDeferred,"true");
viewportObserver.callback([{target:rightShell,isIntersecting:true}]);
await sandbox.hydrator().settled();
assert.deepEqual(viewportStarts,['onscreen','right']);
assert.equal(await sandbox.whenReady("left"),true,"Explicit navigation wakes an offscreen target without waiting for a scroll.");
assert.deepEqual(viewportStarts,['onscreen','right','left']);
delete sandbox.IntersectionObserver;

// Account invalidation blocks stale publication.
const privateLoad=deferred(); descriptors=[descriptor("private",()=>privateLoad.promise)]; generation++;
await sandbox.mount(context()); const privateBatch=sandbox.hydrator().settled(); await tick(); accountCurrent=false;
const privatePane=pane("private"); privateLoad.resolve(privatePane); await privateBatch;
assert.ok(discarded.includes(privatePane)); assert.notEqual(track.children[0],privatePane);
console.log("Workspace pane orchestration contract passed: actual mounting/publication helpers, independent completion, editor identity, refresh, close/reopen, retry, transition and account guards.");
