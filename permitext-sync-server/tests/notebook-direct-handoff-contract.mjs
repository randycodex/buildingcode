import { evidenceComments, serializeEvidenceComments } from "../public/evidence-comments.js";
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFile} from 'node:fs/promises';
import {normalizeNotebookEvidenceLinks} from '../notebook-contract.mjs';
import {notebookPassageBodyText,notebookReferenceBlocks} from '../public/notebook-passage-blocks.js';
const source=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
const start=source.indexOf('async function addReaderSelectionToNotebook(');
const code=source.slice(start,source.indexOf('\nfunction sectionNoteKey(',start));
const destinationsStart=source.indexOf('function selectedResearchNoteColumn(');
const destinationCode=source.slice(destinationsStart,source.indexOf('\nfunction renderResearchNotebookHandoff(',destinationsStart));
for(const mode of ['current','unsaved','new','cancel','changed','account','detached','other-project','include','omit','comment-cancel']) {
 const calls=[]; let complete,linkSequence=0;
 const pending=new Promise(resolve=>complete=resolve);
 const hasOpenNote=['current','unsaved','account','detached','include','omit','comment-cancel'].includes(mode);
 const target={id:mode==='unsaved'?'':'note',title:'Existing writing'};
 const mount={panel:{isConnected:true},insertionTarget:()=>target,insertLinkedReference:async(...args)=>calls.push(['insert',...args])};
 const context=vm.createContext({evidenceComments,detailNoteValueForTarget:()=>['include','omit','comment-cancel'].includes(mode)?serializeEvidenceComments(['First comment','Second comment']):'',window:{requestAnimationFrame:()=>{}},workspaceProject:()=>({id:'p'}),captureAccountRequest:()=>({userID:'u'}),
 isReaderSelectionCurrent:selection=>selection.workspaceID===context.activeWorkspaceID&&selection.panel.isConnected,
 readerPrivateContentAllowed:()=>true,hasCapability:()=>true,isCurrentAccountRequest:()=>mode!=='account',requireCurrentAccountRequest(){},activeWorkspaceID:'w',state:{workflowNavigationGeneration:0},
 researchProjectID:p=>p.id,workspacePrivatePresentationAllowed:()=>true,
 selectedNotebookColumn:()=>hasOpenNote?{id:'editor',cardID:target.id,title:target.title}:null,
 notebookColumnPaneID:column=>column.id,notebookColumnMounts:new Map(hasOpenNote?[['editor',mount]]:mode==='other-project'?[['other',mount]]:[]),
 loadInitialNotebookCardList:async()=>({cards:[]}),publishSavedNotebookCard(){},saveWorkspaceState(){},
 openWebWarning:options=>{calls.push(['choose',options]);return pending;},
 crypto:{randomUUID:()=> `link-${++linkSequence}`},Date,researchCodeEdition:()=> '2014',navigator:{onLine:true},
 notebookPassageBodyText,notebookReferenceBlocks,generatedNoteTitle:title=>title,emptyNotebookDocument:()=>({document:[]}),postResearch:async(path,payload)=>{calls.push(['save',payload]);return {card:{id:'created'}};},
 saveNotebookCardSnapshot:async()=>{},showNotebookSavedLink:(...args)=>calls.push(['saved',...args])});
 vm.runInContext(destinationCode+code,context);
 const panel={isConnected:mode!=='detached',querySelector:()=>null};
 const title='106.7.5 Outdoor advertising company.';
 const body='If the sign or sign location is under the cont';
 const exact=['current','new'].includes(mode)?`${title}\n\n${body}`:body;
 const passages=[{source:{sectionID:'123',sectionNumber:'106.7.5',title,codePrefix:'BC',codeVersion:'historical/2014'},
   selectedText:exact}];
 if (['current','new'].includes(mode)) passages.push({source:{...passages[0].source,sectionID:'124',sectionNumber:'1020.5'}, selectedText:'The next selected excerpt.'});
 const action=context.addReaderSelectionToNotebook({}, {panel,workspaceID:'w',passages});
 if(mode==='changed')context.activeWorkspaceID='different';
 complete(['cancel','comment-cancel'].includes(mode)?false:mode==='include'?'include':mode==='omit'?'omit':'new');await action;
 const mutations=calls.filter(call=>['insert','save','saved'].includes(call[0]));
 if(['cancel','comment-cancel','changed','account','detached'].includes(mode)){assert.equal(mutations.length,0);continue;}
 if(mode==='include')assert.match(JSON.stringify(mutations[0][5]),/First comment.*Second comment/);
 if(mode==='omit')assert.doesNotMatch(JSON.stringify(mutations[0][5]),/First comment/);
 const link=hasOpenNote?mutations[0][3]:mutations[0][1].evidenceLinks[0];
 if(mode==='current'){
   assert.equal(mutations[0][6].additionalEvidenceLinks[0].source.sectionID,'124');
   assert.equal(mutations[0][5][0].content[0].text,body);
   assert.match(JSON.stringify(mutations[0][5]),/The next selected excerpt/);
 }
 if(mode==='new'){
   assert.equal(mutations[0][1].evidenceLinks[1].source.sectionID,'124');
   assert.equal(mutations[0][1].document.document[3].content[0].text,'The next selected excerpt.');
 }
 const normalized=normalizeNotebookEvidenceLinks([link])[0];
 assert.equal(normalized.passages[0].exact,exact);
 assert.equal(normalized.source.codeVersion,'historical/2014');assert.equal(normalized.source.codeEdition,'2014');
 assert.equal(normalized.source.sectionID,'123');
 if(hasOpenNote){assert.equal(calls.length,['include','omit'].includes(mode)?2:1,'Adding to the selected Note does not insert a confirmation or link into the passage controls.');assert.equal(mutations.length,1);assert.equal(mutations[0][1],mode==='unsaved'?'':'note');assert.equal(mutations[0][2].referenceKind,'selectedPassage');}
 else {assert.equal(calls[0][0],'choose');assert.equal(mutations[0][0],'save');assert.equal(mutations[0][1].projectID,'p');assert.equal(mutations[1][0],'saved');assert.equal(mutations[0][1].document.document[0].content[0].props.referenceID,link.id);assert.equal(mutations[0][1].document.document[1].content[0].text,body);}
}
const mountStart=source.indexOf('    mountState.insertLinkedReference = async');
const mountCode=source.slice(mountStart,source.indexOf('\n    };',mountStart)+7);
for(const changed of ['none','card','disposed','readonly','conflict','loading']){
 const oldLinks=[];const card={id:'note',evidenceLinks:oldLinks};let inserts=0,writes=0;
 const c=vm.createContext({mountState:{},requestIdentity:{},requireCurrentAccountRequest(){},disposed:changed==='disposed',
 notebookReadOnly:changed==='readonly',saveConflict:changed==='conflict',activeCard:card,draftDocument:null,
 editorMount:{appendReference:(_reference,passages)=>{inserts++;assert.equal(passages[0].exact,'Full captured passage.');return changed!=='loading';},insertReference:()=>assert.fail('External passages must append instead of using the caret'),getDocument:()=>({retained:'Existing text plus reference'})},
 markNotebookDirty(){},persistFocusedDraft:async()=>{writes++;}});
 vm.runInContext(mountCode,c);
 const action=c.mountState.insertLinkedReference(changed==='card'?'other':'note',{referenceID:'answer'},{id:'evidence',passages:[{exact:'Full captured passage.'}]});
 if(changed==='none'){await action;assert.equal(writes,1);assert.equal(c.draftDocument.retained,'Existing text plus reference');}
 else {await assert.rejects(action);assert.equal(writes,0);assert.equal(card.evidenceLinks,oldLinks);if(changed!=='loading')assert.equal(inserts,0);}
}
console.log('Direct Note handoff: open saved/unsaved Note without dialog, exact edition/passage, same-Project destination, new Note fallback and editor guards passed.');
const handoffStart=source.indexOf('function renderResearchNotebookHandoff(');
const handoffCode=source.slice(handoffStart,source.indexOf('\nfunction renderResearchMessageCapture(',handoffStart));
for(const changed of [false,true]){
 const nodes=[],insertions=[];let finish;
 const inserted=new Promise(resolve=>finish=resolve);
 const element=tag=>{const e={tag,dataset:{},children:[],isConnected:true,value:'',append(...children){this.children.push(...children);if(tag==='select')this.value=children[0].value;},setAttribute(){},addEventListener(type,fn){this[type]=fn;},closest:()=>({dataset:{paneId:'assistant'}})};nodes.push(e);return e;};
 const target={id:'existing',title:'My writing'};
 const mount={panel:{isConnected:true},insertionTarget:()=>target,insertLinkedReference:async(...args)=>{insertions.push(args);await inserted;}};
 const c=vm.createContext({window:{requestAnimationFrame:()=>{}},document:{createElement:element},hasCapability:()=>true,researchAnswerHasVerificationRecovery:()=>false,researchProjects:()=>[{id:'p'}],
 researchProjectID:p=>p.id,readableProjectName:()=> 'Project',crypto:{randomUUID:()=> 'mutation'},
 captureAccountRequest:()=>({userID:'u'}),isCurrentAccountRequest:()=>true,state:{workflowNavigationGeneration:0},activeWorkspaceID:'w',researchAnswerQuestion:()=> 'Question',
 workspaceProject:()=>({id:'p'}),workspacePrivatePresentationAllowed:()=>true,
 selectedNotebookColumn:()=>({id:'editor',cardID:target.id,title:target.title}),notebookColumnPaneID:column=>column.id,
 notebookColumnMounts:new Map([['editor',mount]]),generatedNoteTitle:text=>text,saveWorkspaceState(){},
 navigator:{onLine:true},loadInitialNotebookCardList:()=>assert.fail('The current Note needs no list request'),
 pendingNotebookCardByProject:new Map(),
 openWebWarning:()=>assert.fail('The selected Note needs no confirmation'),
 showWebNotice:async()=>assert.fail('Unexpected notice')});
 vm.runInContext(destinationCode+handoffCode,c);c.renderResearchNotebookHandoff({primaryProjectID:'p'},{id:'answer',answer:{}});
 const pending=nodes.find(e=>e.textContent==='Add to My writing').click();
 await new Promise(resolve=>setImmediate(resolve));
 if(changed)c.state.workflowNavigationGeneration++;
 finish();await pending;
 assert.equal(insertions.length,1);
 assert.equal(insertions[0][0],'existing');assert.equal(insertions[0][1].referenceID,'answer');
 assert.equal(nodes.find(e=>e.tag==='button').textContent,changed?'Add to My writing':'Open Note: My writing','A stale completion must not update the new view.');
}
console.log('Research insertion names and confirms the selected Note, and ignores stale completion UI.');
