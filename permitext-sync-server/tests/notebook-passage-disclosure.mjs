import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
import {Schema} from '@tiptap/pm/model';
import {TextSelection} from '@tiptap/pm/state';
import {notebookReferenceKinds} from '../src/notebook-schema.js';
import {notebookAnswerReturn} from '../src/notebook-answer-return.js';
import {notebookAnswerCitationOwners} from '../src/notebook-answer-citations.js';
import {notebookPassageGroups,createNotebookPassageDisclosure} from '../public/notebook-passage-disclosure.js';

const header=id=>({id:`header-${id}`,type:'paragraph',content:[{type:'permitextReference',props:{referenceKind:'selectedPassage',referenceID:id,label:`Section ${id}`}}]});
const text=(id,value)=>({id,type:'paragraph',content:[{type:'text',text:value,styles:{}}]});
const answerHeading = (id, referenceID = 'answer') => ({id, type:'paragraph', content:[
  {type:'permitextReference',props:{referenceKind:'researchAnswer',referenceID,label:'Conversation'}}
]});
const savedAnswer = { document: [
  answerHeading('assistant-answer-one'), text('assistant-answer-one:0','Full answer'),
  text('my-addition','My writing'), text('assistant-answer-one:1','More of the answer'),
  answerHeading('assistant-answer-two'), text('assistant-answer-two:0','Second capture of the same answer'),
  answerHeading('legacy'), text('legacy-next','Unassociated writing')
] };
assert.deepEqual([...notebookPassageGroups(savedAnswer)], [
  ['answer-block:assistant-answer-one', ['assistant-answer-one:0','assistant-answer-one:1']],
  ['answer-block:assistant-answer-two', ['assistant-answer-two:0']]
], 'Each captured answer folds separately without hiding other writing or a legacy link.');
const owners = notebookAnswerCitationOwners(savedAnswer.document);
assert.deepEqual([...owners.keys()], ['assistant-answer-one:0','assistant-answer-one:1','assistant-answer-two:0']);
assert.equal(owners.get('assistant-answer-one:0').referenceID, 'answer');

const schema = new Schema({nodes: {
  doc: {content: 'paragraph+'}, paragraph: {content: 'inline*'},
  text: {group: 'inline'}, answerLink: {group: 'inline', inline: true, atom: true}
}});
const headingDocument = schema.node('doc', null, [schema.node('paragraph', null, [schema.node('answerLink')])]);
const afterTitle = TextSelection.create(headingDocument, 2);
const editingView = {editable:true, state:{selection:afterTitle}};
const blocks = structuredClone(savedAnswer.document);
const editor = {
  document: blocks,
  getTextCursorPosition: () => ({block:blocks[0]}),
  getParentBlock: () => undefined,
  transact: operation => operation(),
  insertBlocks: (insertions, anchor, position) => {
    assert.equal(position, 'after');
    assert.equal(anchor.id, 'assistant-answer-one:1');
    assert.deepEqual(insertions, [{type:'paragraph', content:[]}]);
    const inserted = {...insertions[0], id:'new-paragraph'};
    blocks.splice(blocks.indexOf(anchor) + 1, 0, inserted);
    return [inserted];
  },
  setTextCursorPosition: (block, end) => {
    assert.equal(block.id, 'new-paragraph');
    assert.equal(end, 'start');
  }
};
const returnHandlers = notebookAnswerReturn()({editor}).prosemirrorPlugins[0].props.handleDOMEvents;
for (const [handler, input] of [
  ['keydown', {key:'Enter'}],
  ['beforeinput', {inputType:'insertParagraph'}]
]) {
  let prevented = false;
  assert.equal(returnHandlers[handler](editingView, {...input, cancelable:true, preventDefault:() => { prevented = true; }}), true);
  assert.equal(prevented, true);
  assert.equal(blocks[4].id, 'new-paragraph');
  assert.equal(blocks[5].id, 'assistant-answer-two');
  blocks.splice(4, 1);
}
editingView.state.selection = TextSelection.create(headingDocument, 1);
assert.equal(returnHandlers.keydown(editingView, {key:'Enter', cancelable:true}), false, 'Return before the title keeps its normal behavior.');
assert.deepEqual(blocks, savedAnswer.document);

let document={document:[header('a'),text('body-a','Captured A'),text('comment','My own comments'),text('duplicate','Captured A'),header('b'),text('body-b','Captured B')]};
const links=[{id:'a',passages:[{exact:'Captured A'}]},{id:'b',passages:[{exact:'Captured B'}]}];
const before=JSON.stringify(document);
let groups=notebookPassageGroups(document,links);
assert.deepEqual([...groups],[['a',['body-a']],['b',['body-b']]],'Only each captured paragraph folds, not authored comments or a later duplicate quote.');
const edited=structuredClone(document);edited.document[1].content[0].text='Edited passage';
assert.deepEqual(notebookPassageGroups(edited,links,groups).get('a'),['body-a'],'An already-associated passage remains foldable during edits.');
edited.document.splice(1,1);edited.document=edited.document.filter(block=>block.id!=='duplicate');
assert.equal(notebookPassageGroups(edited,links,groups).has('a'),false,'Deleting a passage never assigns an unrelated comment to its title.');
assert.equal(JSON.stringify(document),before);

const formatLink = { id: 'formatted', passages: [{ exact: 'First paragraph. Main rule Nested requirement. Last paragraph.' }] };
const formatted = { document: [
  header('formatted'), text('start', 'First paragraph.'),
  { ...text('list', 'Main rule'), type: 'numberedListItem', children: [text('nested', 'Nested requirement.')] },
  text('end', 'Last paragraph.'), text('author-note', 'My own notes.')
] };
assert.deepEqual(notebookPassageGroups(formatted, [formatLink]).get('formatted'), ['start','list','end'],
  'A formatted passage folds all its blocks, including nested lists, as one unit.');
const split = structuredClone(formatted);
split.document.splice(2, 0, text('not-saved', 'Author text between blocks.'));
assert.equal(notebookPassageGroups(split, [formatLink]).has('formatted'), false,
  'A partial match cannot hide adjacent author text or cross another block.');

const control=()=>({hidden:true,attrs:{},
 setAttribute(name,value){this.attrs[name]=value;},
 removeAttribute(name){delete this.attrs[name];}});
const headers=['a','b','missing'].map(control);
const references=['a','b','missing'].map((id,index)=>({
  dataset:{referenceId:id,referenceLabel:`Section ${id}`},
  classList:new Set(), querySelector:()=>headers[index]
}));
for (const reference of references) reference.classList.remove=reference.classList.delete;
const buttons=references.map(reference=>({...control(),closest:()=>reference}));
const styles=[],observers=[];
const ownerDocument={createElement:()=>({textContent:'',remove(){this.removed=true;}}),head:{append(style){styles.push(style);}},
 defaultView:{CSS:{escape:value=>value},MutationObserver:class {constructor(callback){this.callback=callback;observers.push(this);}observe(_element,options){assert.equal(options.attributes,undefined);}disconnect(){this.disconnected=true;}}}};
const element={dataset:{},ownerDocument,querySelectorAll:selector=>selector==='[data-permitext-reference]'?references:buttons};
let themes={a:'building',b:'mechanical'};
let collapsedIDs;
const disclosure=createNotebookPassageDisclosure(element,{getDocument:()=>document,getEvidenceLinks:()=>links,
 getReferenceTheme:(_reference,link)=>themes[link?.id], onChange:ids=>{collapsedIDs=ids;}});
const ref=(id,kind='selectedPassage')=>({dataset:{referenceId:id,referenceKind:kind}});
assert.deepEqual(buttons.map(button=>button.hidden),[false,false,true]);
assert.equal(buttons[0].title,'Open source in Reader');
assert.equal(headers[0].title,'Collapse passage');
assert.equal(headers[2].attrs['aria-expanded'],undefined);
assert.deepEqual(references.map(reference=>Array.from(reference.classList)),[['code-theme-building'],['code-theme-mechanical'],[]]);
assert.equal(headers[0].attrs['aria-expanded'],'true');
assert.equal(disclosure.toggle(ref('a')),true);
assert.equal(headers[0].attrs['aria-expanded'],'false');
assert.match(styles[0].textContent,/body-a/);assert.doesNotMatch(styles[0].textContent,/comment|duplicate|body-b/);
disclosure.toggle(ref('b'));disclosure.toggle(ref('a'));
assert.equal(headers[0].attrs['aria-expanded'],'true');assert.equal(headers[1].attrs['aria-expanded'],'false');
assert.doesNotMatch(styles[0].textContent,/body-a/);assert.match(styles[0].textContent,/body-b/);
assert.equal(JSON.stringify(document),before,'Collapsing cannot mutate the saved document or its exports.');
themes={a:'electrical'};
observers[0].callback();await Promise.resolve();
assert.equal(headers[1].attrs['aria-expanded'],'false','A view refresh retains each section’s independent state.');
assert.deepEqual(references.map(reference=>Array.from(reference.classList)),[['code-theme-electrical'],[],[]]);
disclosure.destroy();assert.equal(styles[0].removed,true);assert.equal(observers[0].disconnected,true);
assert.equal(disclosure.toggle(ref('a')),false);
const reopened=createNotebookPassageDisclosure(element,{getDocument:()=>document,getEvidenceLinks:()=>links,collapsedIDs});
assert.equal(headers[0].attrs['aria-expanded'],'true');
assert.equal(headers[1].attrs['aria-expanded'],'false','Reopening the note restores its collapsed passage IDs.');
reopened.destroy();

let reduceMotion = false;
const transitions = [];
ownerDocument.defaultView.matchMedia = () => ({matches: reduceMotion});
ownerDocument.defaultView.getComputedStyle = () => ({opacity: "1", transform: "none"});
element.querySelector = selector => selector.includes("body-a") ? {
  getBoundingClientRect: () => ({height: styles.at(-1).textContent.includes("display: none") ? 0 : 64}),
  animate(keyframes, options) {
    const animation = { cancel() { this.cancelled = true; } };
    transitions.push({keyframes, options, animation});
    return animation;
  }
} : null;
const animated = createNotebookPassageDisclosure(element, { getDocument: () => document, getEvidenceLinks: () => links });
animated.toggle(ref('a'));
assert.deepEqual(transitions[0].options, {duration: 200, easing: "ease-in-out", fill: "both"});
assert.equal(transitions[0].keyframes[1].height, "0px");
assert.doesNotMatch(styles.at(-1).textContent, /display: none/, "Closing keeps the passage on screen as it animates.");
transitions[0].animation.onfinish();
assert.match(styles.at(-1).textContent, /display: none/);
animated.toggle(ref('a'));
assert.equal(transitions[1].keyframes[0].height, "0px");
animated.toggle(ref('a'));
assert.equal(transitions[1].animation.cancelled, true, "Toggling mid-animation reverses from the current view.");
transitions[1].animation.onfinish();
assert.doesNotMatch(styles.at(-1).textContent, /display: none/, "An older completion cannot interrupt a newer transition.");
transitions[2].animation.onfinish();
reduceMotion = true;
animated.toggle(ref('a'));
assert.equal(transitions.length, 3, "Reduce Motion updates visibility immediately.");
assert.doesNotMatch(styles.at(-1).textContent, /display: none/);
animated.destroy();

const editorSource=await readFile(new URL('../src/notebook-editor.js',import.meta.url),'utf8');
const renderer=editorSource.slice(editorSource.indexOf('const notebookReferenceCodeNames'),editorSource.indexOf('const notebookBlockSpecs'));
const c=vm.createContext({notebookReferenceKinds,React:{createElement:(type,props,...children)=>({type,props,children})},
 createReactInlineContentSpec:(_schema,implementation)=>implementation});
vm.runInContext(renderer+'\nglobalThis.referenceRenderer=PermitextReference;',c);
const view=c.referenceRenderer.render({inlineContent:{props:{referenceKind:'selectedPassage',referenceID:'a',label:'BC · 2022 · § 101.2 · Scope'}}});
assert.equal(view.type,'span');assert.equal(view.children.length,2);
const [sourceButton,toggleButton]=view.children;
assert.equal(sourceButton.type,'button');
assert.equal(sourceButton.props['aria-label'],'Open BC · 2022 · § 101.2 · Scope');
assert.equal(sourceButton.props['data-notebook-passage-toggle'],undefined);
assert.equal(sourceButton.children[0].children[0],'BC · 2022 · § 101.2');
assert.equal(sourceButton.children[1].children[0],'Scope');
assert.equal(toggleButton.type,'button');
assert.equal(toggleButton.props['data-notebook-passage-toggle'],'true');
assert.equal(toggleButton.props.hidden,true);

const app=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
const themeStart=app.indexOf('function notebookReferenceTheme(');
const themeSource=app.slice(themeStart,app.indexOf('function notebookCanonicalReferenceLabel',themeStart));
const codeOptions=[{prefix:'BC',theme:'building'},{prefix:'MC',theme:'mechanical'}];
const referenceTheme=vm.runInNewContext(`${themeSource}\nnotebookReferenceTheme`,{
 codeOptions,notebookReferenceCodeTitle:prefix=>prefix==='BC'?'Building Code':'Mechanical Code'
});
const citation=(referenceKind,referenceLabel)=>({dataset:{referenceKind,referenceLabel}});
assert.equal(referenceTheme(citation('selectedPassage','BC · Title'),{source:{codePrefix:' MC '}}),'mechanical');
assert.equal(referenceTheme(citation('canonicalSection','Building Code · 2022 · § 101.2 · Scope')),'building');
assert.equal(referenceTheme(citation('selectedPassage','MC § 101.2')),'mechanical');
assert.equal(referenceTheme(citation('researchAnswer','BC · Title')),undefined);
assert.equal(referenceTheme(citation('selectedPassage','Unrecognized · Title')),undefined);
const start=app.indexOf('      let openingReference;');
const handlers=app.slice(start,app.indexOf('      const footer =',start));
const listeners={},calls=[];
const context=vm.createContext({renderSequence:1,editorRenderSequence:1,
 referenceIsCurrent:()=>context.renderSequence===context.editorRenderSequence,
 activeCard:{id:'note',evidenceLinks:links},focusedCardID:'note',focusedPassageDisclosure:{toggle(reference){
   if(reference.dataset.referenceKind==='canonicalSection' || reference.dataset.referenceId!=='a')return false;
   calls.push('toggle');return true;
 }},
 editorElement:{addEventListener:(name,listener)=>listeners[name]=listener},identity:{},foundation:{},loadCard(){},paneID:'notes',projectID:'project',
 openNotebookReference:async(_project,_foundation,reference)=>{
   calls.push(reference.referenceKind==='researchCitation' ? reference.citationID : 'source');
 },showWebNotice:()=>assert.fail('Unexpected navigation error')});
vm.runInContext(handlers,context);
const event=(source,key,reference=ref('a'))=>({key,target:{closest:selector=>selector==='[data-permitext-reference]'?reference:source?{}:null},preventDefault(){},stopPropagation(){}});
listeners.click(event(false));listeners.keydown(event(false,'Enter'));listeners.keydown(event(false,' '));
listeners.click(event(false,undefined,ref('a','researchAnswer')));
assert.deepEqual(calls,['toggle','toggle','toggle','toggle'],'Citation and answer headings toggle with pointer or keyboard.');
listeners.click(event(true));listeners.keydown(event(true,'Enter'));
listeners.click(event(false,undefined,ref('missing')));
listeners.click(event(false,undefined,ref('a','canonicalSection')));
assert.deepEqual(calls.slice(-4),['source','source','source','source'],'The source control and references without copied text still open Reader.');
const inAnswer = ref('a','researchCitation');
inAnswer.dataset.citationId = 'S1';
listeners.click(event(false,undefined,inAnswer));
listeners.keydown(event(false,'Enter',inAnswer));
assert.deepEqual(calls.slice(-2),['S1','S1'],'Inline citation click and Enter open its source without toggling the linked answer.');
context.editorRenderSequence++;listeners.click(event(false));assert.equal(calls.length,10,'A stale Note cannot toggle or navigate.');
console.log('Notebook citations passed: multi-block disclosure, Return after linked answers, keyboard, source navigation, code colors, and content preservation.');
