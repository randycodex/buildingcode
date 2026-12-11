import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
const source = await readFile(new URL('../public/app.js',import.meta.url),'utf8');
import {notebookReferenceBlocks} from '../public/notebook-passage-blocks.js';
import {validateNotebookDocument} from '../notebook-contract.mjs';
const start = source.indexOf('function researchAnswerNoteBlocks(');
const code = source.slice(start, source.indexOf('\nfunction renderResearchMessageCapture(', start));
const tick = () => new Promise(resolve => setImmediate(resolve));

for (const mode of ['new', 'existing', 'leave-dialog', 'leave-save', 'retry']) {
  let release;
  const gate = new Promise(resolve => { release = resolve; });
  const calls = [];
  const project = {id:'p'};
  const note = {id:'note', title:'Existing writing'};
  const saved = {card:note};
  const context = vm.createContext({
    state:{workflowNavigationGeneration:0}, activeWorkspaceID:'workspace',
    document:{createElement:tag=>({tag,isConnected:true,closest:()=>({}),addEventListener(type, action){this[type]=action;}})},
    workspacePrivatePresentationAllowed:()=>true, workspaceProject:()=>project, researchProjectID:p=>p?.id,
    hasCapability:()=>true, researchAnswerHasVerificationRecovery:()=>false, navigator:{onLine:true},
    crypto:{randomUUID:()=> 'capture-id'}, captureAccountRequest:()=>({userID:'owner'}),
    isCurrentAccountRequest:()=>true, requireCurrentAccountRequest(){},
    generatedNoteTitle:title=>title, researchAnswerQuestion:()=> 'Question', researchConversationTitle:conversation=>conversation.title,
    researchAnswerNarrativeText:answer=>answer.answerText, researchDisplayList:items=>items || [],
    researchCorpusMetadataLines:()=>[], researchDisplayText:text=>text || '', notebookReferenceBlocks,
    emptyNotebookDocument:()=>({schema:'permitext-notebook-card',schemaVersion:2,format:'blocknote-json',document:[]}),
    chooseResearchNoteDestination:async (target, _container, _current, options)=>{
      assert.equal(target, project);
      assert.equal(options.offerChoices, true);
      if (mode === 'leave-dialog') await gate;
      return mode === 'existing' ? {kind:'saved',card:note} : {kind:'new'};
    },
    appendResearchReferenceToNote:async (target, destination, reference, _mutation, _identity, _current, options)=>{
      assert.equal(target, project);
      assert.equal(destination.card, note);
      assert.equal(options.sync, true);
      calls.push(['append', notebookReferenceBlocks(reference, [], [], options.blocks)]);
      return note;
    },
    postResearch:async (path, payload)=>{
      assert.equal(path, '/notebook/cards/save');
      calls.push(['save', payload]);
      if (mode === 'leave-save') return gate;
      if (mode === 'retry' && calls.length === 1) throw Error('Synthetic timeout');
      return saved;
    },
    saveNotebookCardSnapshot:async()=>{}, publishSavedNotebookCard(){}, rememberWorkingResearchNote(){},
    openNotebookNoteColumn:async (target, card)=>{assert.equal(target,project);assert.equal(card,note);calls.push(['open']);},
    showWebNotice:async()=>calls.push(['notice'])
  });
  vm.runInContext(code, context);
  const action = context.renderResearchNotebookHandoff(
    {id:'conversation',title:'Conversation title',primaryProjectID:'other-project'},
    {id:'answer',answer:{answerText:'First paragraph.\n\nComplete second paragraph.', citations:[{codePrefix:'BC',sectionNumber:'101.1'}]}}
  );
  assert.equal(action.tag, 'button', 'Only the Note action is rendered');
  assert.equal(action.textContent, 'Add to Note');
  const click = action.click();
  if (mode.startsWith('leave-')) {
    await tick();
    context.state.workflowNavigationGeneration++;
  }
  release(saved);
  await click;
  if (mode === 'retry') {
    await action.click();
    assert.equal(calls[0][1].clientMutationID, calls[2][1].clientMutationID);
  }
  const expected = {new:['save','open'],existing:['append','open'],'leave-dialog':[],
    'leave-save':['save'],retry:['save','notice','save','open']};
  assert.deepEqual(calls.map(([type])=>type),expected[mode], mode);
  if (!calls.length) continue;
  const blocks = calls[0][0] === 'append' ? calls[0][1] : validateNotebookDocument(calls[0][1].document).document.document;
  assert.equal(blocks[0].id,'assistant-answer-capture-id');
  assert.equal(blocks[0].content[0].props.conversationID,'conversation');
  assert.equal(blocks[0].content[0].props.label,'Conversation title');
  assert.equal(blocks[2].content[0].text,'Complete second paragraph.');
  assert.match(blocks[3].content[0].text,/BC · 101.1/);
}
console.log('Assistant answers save complete snapshots to new and existing Notes in the open Project, then open the Note. Retries retain the mutation ID and outdated navigation stays put.');
