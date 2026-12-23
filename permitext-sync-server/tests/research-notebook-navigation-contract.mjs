import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
const source = await readFile(new URL('../public/app.js',import.meta.url),'utf8');
import {notebookReferenceBlocks} from '../public/notebook-passage-blocks.js';
import {generatedNoteTitle} from '../public/notebook-titles.js';
import {formatSavedNotebookAnswers,notebookAnswerTextBlocks} from '../public/notebook-answer-format.js';
import {validateNotebookDocument} from '../notebook-contract.mjs';
const start = source.indexOf('function researchAnswerNoteBlocks(');
const code = source.slice(start, source.indexOf('\nfunction renderResearchMessageCapture(', start));
const questions = source.slice(source.indexOf('function researchAnswerQuestions('), source.indexOf('\nfunction selectedResearchNoteColumn('));
const chat = {id:'conversation', title:'First question', primaryProjectID:'other-project', messages:[
  {id:'q1', role:'user', requestID:'one', question:'First question'},
  {id:'a1', role:'assistant', requestID:'one', answer:{}},
  {id:'q2', role:'user', requestID:'two', question:'Exact follow-up question'},
  {id:'answer', role:'assistant', requestID:'two', answer:{}}
]};
const tick = () => new Promise(resolve => setImmediate(resolve));

for (const mode of ['new', 'existing', 'open', 'leave-dialog', 'leave-save', 'retry']) {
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
    generatedNoteTitle,
    researchAnswerNarrativeText:answer=>answer.answerText, researchDisplayList:items=>items || [],
    researchCorpusMetadataLines:()=>[], researchDisplayText:text=>text || '', notebookReferenceBlocks, notebookAnswerTextBlocks,
    emptyNotebookDocument:()=>({schema:'permitext-notebook-card',schemaVersion:2,format:'blocknote-json',document:[]}),
    chooseResearchNoteDestination:async (target, _container, _current, options)=>{
      assert.equal(target, project);
      assert.match(options.message, /formatted answer/);
      if (mode === 'leave-dialog') await gate;
      if (mode === 'open') return {kind:'open',target:{id:note.id,identity:'already-open'}};
      return mode === 'existing' ? {kind:'saved',card:note} : {kind:'new'};
    },
    appendResearchReferenceToNote:async (target, destination, reference, _mutation, _identity, _current, options)=>{
      assert.equal(target, project);
      if (mode === 'open') assert.equal(destination.target.id, note.id);
      else assert.equal(destination.card, note);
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
  vm.runInContext(questions + code, context);
  const action = context.renderResearchNotebookHandoff(
    chat,
    {id:'answer',answer:{answerText:[
      '## Requirements', 'First **important** paragraph and *qualification* [S1].',
      '3. First check\n   - Nested condition\n4. Second check',
      '| Element | Result |\n| --- | --- |\n| Wall | **Required** |',
      'Complete final paragraph.'
    ].join('\n\n'), citations:[{codePrefix:'BC',sectionNumber:'101.1'}]}}
  );
  assert.equal(action.tag, 'button', 'Only the Note action is rendered');
  assert.equal(action.textContent, 'Add answer and source');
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
  const expected = {new:['save','open'],existing:['append','open'],open:['append','open'],'leave-dialog':[],
    'leave-save':['save'],retry:['save','notice','save','open']};
  assert.deepEqual(calls.map(([type])=>type),expected[mode], mode);
  if (!calls.length) continue;
  if (calls[0][0] === 'save') assert.equal(calls[0][1].title,'Exact follow-up question');
  const blocks = calls[0][0] === 'append' ? calls[0][1] : validateNotebookDocument(calls[0][1].document).document.document;
  assert.equal(blocks[0].id,'assistant-answer-capture-id');
  assert.equal(blocks[0].content[0].props.conversationID,'conversation');
  assert.equal(blocks[0].content[0].props.referenceID,'answer');
  assert.equal(blocks[0].content[0].props.label,'Exact follow-up question');
  assert.deepEqual(Array.from(blocks.slice(1, 6), block => block.type),
    ['heading','paragraph','numberedListItem','numberedListItem','table']);
  assert.equal(blocks[1].props.level, 2);
  assert.equal(blocks[2].content.find(run => run.text === 'important').styles.bold, true);
  assert.equal(blocks[2].content.find(run => run.text === 'qualification').styles.italic, true);
  assert.match(blocks[2].content.at(-1).text, /\[S1\]/);
  assert.equal(blocks[3].props.start, 3);
  assert.equal(blocks[3].children[0].type, 'bulletListItem');
  assert.equal(blocks[5].content.rows[1].cells[1].content[0].styles.bold, true);
  assert.equal(blocks[6].content[0].text,'Complete final paragraph.');
  assert.match(blocks.find(block => block.type === 'bulletListItem').content[0].text,/BC · 101.1/);
}

{
  const references = ['a1','answer','unknown'].map(referenceId => ({dataset:{referenceId,conversationId:chat.id}}));
  const legacy = {dataset:{referenceId:'answer'}};
  const calls = [];
  const context = vm.createContext({
    requestIdentity:{}, isCurrentAccountRequest:()=>true, captureAccountRequest:()=>({}), state:{},
    activeWorkspaceID:'project', disposed:false, renderSequence:1, editorRenderSequence:1, activeCard:{id:'note'}, focusedCardID:'note',
    foundation:{researchAnswers:[{id:'answer',conversationID:chat.id}]}, editorElement:{querySelectorAll:()=>[...references,legacy]},
    fetchAuthoritativeResearchConversation:async id=>{calls.push(id);return chat;},
    researchConversationInWorkspace:()=>true,
    openResearchConversation:async (id,options)=>calls.push([id,options.focusAnswerID,options.anchorPaneID]),
    focusedPassageDisclosure:{refresh(){}}
  });
  const refresh = source.slice(source.indexOf('const answerTitles = new Map();'), source.indexOf('let openingReference;',source.indexOf('const answerTitles = new Map();')));
  const title = source.match(/getAnswerTitle: (reference => answerTitles[^\n]+),/)[1];
  vm.runInContext(questions + source.slice(source.indexOf('function notebookResearchAnswers('),source.indexOf('async function notebookReferenceCandidates(')) +
    source.slice(source.indexOf('async function openNotebookReference('),source.indexOf('function privateCacheFallbackAllowed(')) +
    refresh + '\ngetTitle = ' + title + ';',context);
  context.refreshNotebookAnswerTitles();
  await tick();
  assert.deepEqual(calls,['conversation'],'Reload fetches one authoritative chat for several answers');
  for (const update of [{id:chat.id,title:'New chat name'}, {...chat,title:'Another name'}]) {
    context.refreshNotebookAnswerTitles(update);
    assert.deepEqual(references.map(context.getTitle),['First question','Exact follow-up question',undefined]);
    assert.equal(context.getTitle(legacy),'Exact follow-up question');
  }
  const open = (id,extra={})=>context.openNotebookReference({}, context.foundation,
    {referenceKind:'researchAnswer',referenceID:id,...extra}, null, 'notes');
  await open('answer');
  assert.deepEqual(calls.at(-1),[chat.id,'answer','notes']);
  await assert.rejects(open('missing',{conversationID:chat.id}),/saved answer is unavailable/);
  await open('a1',{conversationID:chat.id,isCurrent:()=>false});
  assert.equal(calls.filter(Array.isArray).length,1,'A stale or missing target must not redirect to another answer');
}

const headingID = 'assistant-answer-legacy';
const intro = {id:'intro',type:'paragraph',content:[{type:'text',text:'My own **literal** text',styles:{}}]};
const existing = notebookReferenceBlocks({referenceKind:'researchAnswer',referenceID:'answer',label:'Thread'},
  [], [], [
    {id:headingID + ':0',type:'paragraph',content:[{type:'text',text:'## Original heading',styles:{}}]},
    {id:headingID + ':1',type:'paragraph',content:[{type:'text',text:'Already formatted',styles:{bold:true}}]}
  ]);
const legacy = {document:[...existing,intro]};
const formatted = formatSavedNotebookAnswers(legacy);
assert.equal(formatted.document[0].id, headingID);
assert.equal(formatted.document[1].type, 'heading');
assert.ok(formatted.document[1].id.startsWith(headingID + ':'));
assert.equal(formatted.document[2], legacy.document[2]);
assert.equal(formatted.document[3], intro);
assert.equal(legacy.document[1].content[0].text, '## Original heading');
assert.equal(formatSavedNotebookAnswers(formatted), formatted);

console.log('Assistant answers save complete snapshots to new and existing Notes in the open Project, then open the Note. Retries retain the mutation ID and outdated navigation stays put.');
