import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFile} from 'node:fs/promises';
import {normalizeProjectQuestions} from '../public/project-workflow.js';
const source = await readFile(new URL('../public/app.js',import.meta.url),'utf8');
assert.throws(()=>normalizeProjectQuestions([{id:'q',question:42,answer:''}]));
assert.throws(()=>normalizeProjectQuestions([{id:'q',question:'',answer:''},{id:'q',question:'',answer:''}]));

{
  const prior = {id:'one',name:'Project',openQuestions:[{id:'old-question'}],recordsChecklist:[{id:'old-record'}]};
  const writes = [];
  const state = {localProjects:[],syncOutbox:[]};
  const noop = () => {};
  const context = vm.createContext({
    state, hasCapability:()=>true, requirePrivateWorkspaceWritable:noop, captureAccountRequest:()=>1,
    projectRecordID:project=>project.id, projectDetailMatches:(a,b)=>a.id===b.id,
    visibleProjectRecords:projects=>projects, currentContentSummary:()=>({projects:[prior]}),
    folderType:()=> 'project', projectColor:()=> '#334455', syncCodeVersion:()=> 'nyc-2022',
    projectStructuredFacts:()=>[],
    activeAccount:()=>({userID:'owner'}), syncProjectWorkspaceURL:noop,
    openProjectDetails:()=>[], setOpenProjectDetails:noop, saveWorkspaceState:noop,
    refreshOpenProjectPaneTheme:noop, refreshOpenSettingsWorkspace:noop, refreshProjectURLCatalog:noop,
    requireCurrentAccountRequest:noop, isSessionAuthenticationError:()=>false, projectIdentity:project=>project,
    projectDetailKey:project=>project.id, visibleProjectArtifactIDs:()=>[],
    projectMutationForRecord:project=>({project:{...project}}),
    syncMutationRecordID:mutation=>`owner:project:${mutation.project.id}`,
    pushMutation:async mutation=>{
      assert.deepEqual(state.localProjects[0].openQuestions, prior.openQuestions);
      assert.deepEqual(state.localProjects[0].recordsChecklist, prior.recordsChecklist);
      writes.push(mutation.project);
    }
  });
  const start = source.indexOf('async function updateProjectFolder(');
  vm.runInContext(source.slice(start,source.indexOf('\n}',start)+2),context);
  await context.updateProjectFolder(prior,{description:'Changed context'});
  assert(!Object.hasOwn(writes[0],'openQuestions') && !Object.hasOwn(writes[0],'recordsChecklist'));

  const pendingQuestions = [{id:'pending-question',question:'Keep my offline edit.',answer:''}];
  const pendingRecords = [{id:'pending-record',label:'Survey',status:'requested'}];
  state.syncOutbox = [
    {accountUserID:'other',recordID:'owner:project:one',mutation:{project:{openQuestions:[{id:'other-account'}]}}},
    {accountUserID:'owner',recordID:'owner:project:one',mutation:{project:{openQuestions:pendingQuestions,recordsChecklist:pendingRecords}}}
  ];
  await context.updateProjectFolder(prior,{description:'Another context edit'});
  assert.deepEqual(writes[1].openQuestions,pendingQuestions);
  assert.deepEqual(writes[1].recordsChecklist,pendingRecords);
}
console.log('Project context edits preserve saved workflow data and queued legacy changes.');
