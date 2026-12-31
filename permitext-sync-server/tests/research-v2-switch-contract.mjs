import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFile} from 'node:fs/promises';
import {researchV2RetryContext} from '../public/research-v2.js';
import {createResearchOperationGate} from '../public/research-operation-gate.js';
const source=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
const actual=name=>{const start=source.search(new RegExp(`(?:async )?function ${name}\\(`));assert(start>=0,name);return source.slice(start,source.indexOf('\n}',start)+2);};
const imageAttachments=[{id:'first',dataBase64:'YQ=='},{id:'second',dataBase64:'Yg=='}];
function harness(instanceMode=false){
 const calls={requests:[],loading:0,disposed:0,created:0,layout:0,contentSwaps:0,commits:0},header={},rail={scrollTop:83,contains:()=>false,querySelector:()=>null};
 const content={children:[],querySelector:()=>content.children.length?rail:null,replaceChildren(...children){calls.contentSwaps++;this.children=children;}};
 const panel={isConnected:true,parentNode:null,classList:{add(){}},dataset:{},querySelector:()=>content};
 const instance=instanceMode?{id:'instance',key:'analysis',conversationID:'a'}:null;
 const state={researchConversationID:'a',utilityInstances:instance?[instance]:[],workflowNavigationGeneration:0};
 const track={querySelector:selector=>selector.includes('.research-v2-panel')?panel:null};panel.parentNode=track;
 const conversations={a:{id:'a',primaryProjectID:'project-a',title:'Question A',messages:[],sources:[]},b:{id:'b',primaryProjectID:'project-a',title:'Question B',messages:[],sources:[]}};
 let accountCurrent=true, options;
 const context=vm.createContext({researchV2RetryContext,state,track,CSS:{escape:v=>v},researchOperations:createResearchOperationGate(),researchOperationScope:()=> 'owner:workspace',researchDraftPaneIDs:new Set(),researchNewChatDrafts:new Map(),researchPhotoDrafts:new Map(),supplementalResearchConversations:new Map(),activeResearchConversation:conversations.a,
  researchHistoryShowing:false,researchConversationPaneOpened:true,activeWorkspaceID:'workspace',activeAccount:()=>({userID:'owner'}),captureAccountRequest:()=>1,isCurrentAccountRequest:()=>accountCurrent,
  paneIDForUtilityInstance:i=>'instance:'+i.id,renderUtility:()=>{calls.created++;return panel;},analysisTemplate:{},showColumnLoadingStatus(){calls.loading++;},
  postResearch:async(path,body)=>{calls.requests.push(path);if(path.endsWith('/list'))return{conversations:Object.values(conversations),nextCursor:null,hasMore:false};if(path.endsWith('/get'))return{conversation:conversations[body.conversationID]};throw Error(path);},
  researchWorkspaceProjectID:()=> 'project-a',researchConversationInWorkspace:conversation=>conversation.primaryProjectID==='project-a',
  assistantHistoryManagement:()=>({dispose(){}}),
  createResearchV2View(value){options=value;const element=value.presentation?.root || {id:value.conversation?.id};
   return{element,capturePresentation:()=>({root:element}),commit(){calls.commits++;},dispose(){calls.disposed++;}};},
  crypto:{randomUUID:()=> 'new-request'},sessionStorage:{getItem:()=>null},document:{activeElement:null},MutationObserver:class{observe(){}disconnect(){}},requestAnimationFrame:fn=>fn(),
  hasCapability:()=>true,scheduleResearchDraftPersistence(){},notifyWorkspaceLayoutChange(){calls.layout++;}
 });
 vm.runInContext([actual('researchHistoryDayIndex'),actual('researchConversationHistoryGroups'),actual('researchConversationTitle'),actual('researchAssistantContentIdentity'),actual('renderResearchV2Pane'),actual('refreshResearchConversationInPlace')].join('\n'),context);
 return{context,panel,header,calls,state,instance,conversations,get options(){return options;},get accountCurrent(){return accountCurrent;},set accountCurrent(v){accountCurrent=v;}};
}
for(const mode of [false,true]){
 const f=harness(mode),paneID=mode?'instance:instance':'utility:analysis';
 await f.context.renderResearchV2Pane(paneID,{available:true});
 assert.deepEqual(f.calls.requests,['/research/conversations/list','/research/conversations/get']);
 assert.equal(f.calls.loading,1);assert.equal(f.calls.created,1);
 f.options.onDraft('Unsent follow-up in A');
 for(const id of ['b','a','b']){
  if(mode){f.instance.conversationID=id;f.context.supplementalResearchConversations.set(id,f.conversations[id]);}
  else{f.state.researchConversationID=id;f.context.activeResearchConversation=f.conversations[id];}
  assert.equal(await f.context.refreshResearchConversationInPlace(paneID,id,f.instance),'updated');
  assert.equal(f.options.conversation.id,id);
 }
 assert.equal(f.calls.requests.length,2,'Switch rendering must not repeat configuration, history or conversation requests');
 assert.equal(f.calls.loading,1,'An already visible Assistant never goes back to a loading screen');
 assert.equal(f.calls.created,1,'The original column and its header/close controls stay mounted');
 assert.equal(f.calls.contentSwaps,1,'Switching conversations retains the grid instead of detaching and remounting it.');
 assert.equal(f.calls.commits,4,'Each complete conversation is committed once.');
 assert.equal(f.options.history[0].id,'a','Numbered history ordering stays stable');
 f.state.researchConversationID='a';
 if(mode){f.instance.conversationID='a';f.context.supplementalResearchConversations.set('a',f.conversations.a);}else f.context.activeResearchConversation=f.conversations.a;
 await f.context.refreshResearchConversationInPlace(paneID,'a',f.instance);
 assert.equal(f.options.initialDraft,'Unsent follow-up in A','Each conversation retains its own unsent draft');
 f.accountCurrent=false;
 assert.equal(await f.context.refreshResearchConversationInPlace(paneID,'a',f.instance),'stale');
 assert.equal(f.calls.loading,1);
}
console.log('V2 switching passed: primary/repeated columns, no loading-shell rebuild, no redundant requests, stable history order, per-conversation drafts and stale-account rejection.');

// Cold mounts receive the just-saved conversation through the workspace loader.
for(const mode of [false,true]){
 const f=harness(mode),paneID=mode?'instance:instance':'utility:analysis';
 await f.context.renderResearchV2Pane(paneID,{available:true},{conversation:f.conversations.a});
 assert.deepEqual(f.calls.requests,['/research/conversations/list'],'A saved conversation is not fetched again while opening its column');
 assert.equal(f.options.conversation,f.conversations.a);
}

// Reader attachments require one durable mutation, with no history/config/get
// readback and no remount of the destination or its unsent question.
for(const mode of [false,true]){
 const f=harness(mode),paneID=mode?'instance:instance':'utility:analysis';
 await f.context.renderResearchV2Pane(paneID,{available:true});f.options.onDraft('Keep my unsent question');
 const selected={sectionID:'2152',selectedText:'The complete selected passage, including its exception.',codeVersion:'2022'};
 const saved={...f.conversations.a,revision:2,sources:[{...selected,id:'exact-source',kind:'selection'}]};
 let finishWrite,scrolled=0;
 Object.assign(f.context,{researchConversationList:[f.conversations.a],paneIDForResearchConversation:()=>paneID,
  window:{getSelection:()=>({removeAllRanges(){}})},scrollPaneIntoView:()=>scrolled++,
  transitionWorkspace:async()=>{throw Error('Do not rebuild a mounted Assistant to attach a passage');},
  postResearch:async(path,values)=>{f.calls.requests.push(path);assert.equal(values.conversationID,'a');assert.equal(values.selections[0].selectedText,selected.selectedText);return new Promise(resolve=>{finishWrite=resolve;});}});
 vm.runInContext(actual('addResearchSelectionToCurrent'),f.context);
 const adding=f.context.addResearchSelectionToCurrent(selected,'a');
 assert.match(f.context.researchOperations.status('owner:workspace'),/Adding passage/);
 finishWrite({conversation:saved});await adding;
 assert.deepEqual(f.calls.requests.slice(2),['/research/conversations/evidence']);
 assert.equal(f.options.conversation,saved);assert.equal(f.options.initialDraft,'Keep my unsent question');
 assert.equal(f.calls.created,1);assert.equal(f.calls.loading,1);assert.equal(f.calls.contentSwaps,1);assert.equal(scrolled,1);
 assert.equal(f.context.researchOperations.status('owner:workspace'),'');
}
for(const change of ['account','workspace','workflow']){
 const f=harness();await f.context.renderResearchV2Pane('utility:analysis',{available:true});
 let finishWrite;
 Object.assign(f.context,{postResearch:()=>new Promise(resolve=>{finishWrite=resolve;}),researchConversationList:[f.conversations.a]});
 vm.runInContext(actual('addResearchSelectionToCurrent'),f.context);
 const adding=f.context.addResearchSelectionToCurrent({sectionID:'2152',selectedText:'Exact selected passage'},'a');
 if(change==='account')f.accountCurrent=false;
 else if(change==='workspace')f.context.activeWorkspaceID='another-workspace';
 else f.state.workflowNavigationGeneration+=2;
 finishWrite({conversation:{...f.conversations.a,revision:2,sources:[{id:'late'}]}});
 assert.equal(await adding,null);assert.equal(f.options.conversation.sources.length,0);
 assert.equal(f.context.researchOperations.status('owner:workspace'),'');
}
console.log('Reader attachments passed: one write, no readback/remount, cold response hydration, retained drafts and account/workspace/navigation fences.');

for(const mode of [false,true]){
 const f=harness(mode),paneID=mode?'instance:instance':'utility:analysis';
 const selected={id:'remove-this-source',kind:'selection',selectedText:'The selected provision.'};
 const historical={id:'saved-answer',role:'assistant',answer:{answerText:'Earlier saved answer. [S1]',evidenceSnapshot:[selected]}};
 f.conversations.a={...f.conversations.a,revision:4,evidenceSetVersion:2,sources:[selected],messages:[historical]};
 if(!mode)f.context.activeResearchConversation=f.conversations.a;
 let finishWrite;
 Object.assign(f.context,{researchConversationList:[f.conversations.a],researchHistoryPageReaders:new Map(),supplementalResearchConversationIDs:[],
  readResearchConversationList:{invalidate(){}},refreshResearchUsage:{invalidate(){}},saveWorkspaceState(){},
  postResearch:async(path,body)=>{f.calls.requests.push(path);if(path.endsWith('/list'))return{conversations:[f.conversations.a]};if(path.endsWith('/get'))return{conversation:f.conversations.a};
   assert.equal(body.action,'remove');assert.equal(body.sourceID,selected.id);assert.equal(body.expectedRevision,4);assert.equal(body.expectedEvidenceSetVersion,2);
   return new Promise(resolve=>{finishWrite=resolve;});}});
 await f.context.renderResearchV2Pane(paneID,{available:true});f.options.onDraft('Retain my follow-up');
 const removing=f.options.onRemove(selected);
 assert.match(f.context.researchOperations.status('owner:workspace'),/Removing passage/);
 finishWrite({conversation:{...f.conversations.a,revision:5,evidenceSetVersion:3,sources:[]}});await removing;
 assert.equal(f.options.conversation.sources.length,0);assert.equal(f.options.conversation.messages[0],historical,'Earlier answers retain their original passage snapshot');
 assert.equal(f.options.initialDraft,'Retain my follow-up');assert.equal(f.options.revealAnswerID,'');
 assert.equal(f.calls.created,1);assert.equal(f.calls.contentSwaps,1);assert.equal(f.calls.requests.length,3);
 assert.equal(f.context.researchOperations.status('owner:workspace'),'');
}
console.log('Direct removal passed: exact source/revision, one write, retained drafts/saved answers and no readback or remount.');

// A completed turn is published from its authoritative mutation response.
// It must not reopen the pane or perform list/get/configuration reads.
for(const mode of [false,true]){
 const f=harness(mode),paneID=mode?'instance:instance':'utility:analysis';
 let saved=0,invalidated=0;
 const result={conversation:{...f.conversations.a,revision:2,messages:[
  {id:'question-new',role:'user',question:'State the rule.'},
  {id:'answer-new',role:'assistant',answer:{answerText:'The saved, checked answer. [S1]'}}
 ],sources:[]},usage:{used:1}};
 Object.assign(f.context,{postResearchWithProgress:async request=>{assert.deepEqual(request.imageAttachments,imageAttachments);return result;},
  researchConversationList:[{id:'a',title:'Question A'}],researchHistoryPageReaders:new Map(),
  readResearchConversationList:{invalidate(){invalidated++;}},refreshResearchUsage:{invalidate(){invalidated++;}},
  saveWorkspaceState(){saved++;},supplementalResearchConversationIDs:[],sessionStorage:{getItem:()=>null,removeItem(){}}});
 await f.context.renderResearchV2Pane(paneID,{available:true});
 f.options.onDraft('State the rule.');
 await f.options.onSend({question:'State the rule.',imageAttachments,requestID:'unique-request',signal:new AbortController().signal});
 assert.equal(f.calls.requests.length,2,'Completion does not refetch the history or the just-saved answer');
 assert.equal(f.calls.loading,1,'Completion never restores the column loading screen');
 assert.equal(f.calls.created,1,'The column and header survive the answer');
 assert.equal(f.options.conversation.messages.at(-1).id,'answer-new');
 assert.equal(f.options.revealAnswerID,'answer-new','Only the new saved answer receives the reveal animation');
 assert.equal(f.options.initialDraft,'','The sent draft is cleared in the completed view');
 assert.equal(saved,1);assert.equal(invalidated,2);
 assert.ok(!('messages' in f.context.researchConversationList[0]),'History summaries do not retain whole conversations');
}
console.log('V2 completion passed: publish authoritative result in place, no reload/readback, cleared sent draft and targeted new-answer reveal.');

for (const mode of [false,true]) {
 const f=harness(mode),paneID=mode?'instance:instance':'utility:analysis';
 const cancelled={id:'cancelled',role:'user',researchRequestID:'same-question',question:'Find the source',failure:{status:'cancelled'}};
 f.conversations.a={...f.conversations.a,revision:4,messages:[cancelled]};
 const attempts=[],progress=[];
 const finished={...f.conversations.a,revision:5,messages:[{...cancelled,failure:null},{id:'saved',role:'assistant',answer:{answerText:'Saved.'}}]};
 Object.assign(f.context,{setTimeout:(done)=>setTimeout(done,0),clearTimeout,
  researchConversationList:[],researchHistoryPageReaders:new Map(),supplementalResearchConversationIDs:[],
  readResearchConversationList:{invalidate(){}},refreshResearchUsage:{invalidate(){}},saveWorkspaceState(){},
  sessionStorage:{getItem:()=>null,removeItem(){}},
  postResearchWithProgress:async request=>{
   attempts.push({...request});
   if (attempts.length<3)throw Object.assign(Error('Releasing reservation'),{code:'RESEARCH_REQUEST_IN_PROGRESS',payload:{requestID:request.requestID}});
   return {conversation:finished};
  }});
 await f.context.renderResearchV2Pane(paneID,{available:true});
 f.options.onDraft('Unrelated draft');
 await f.options.onSend({question:cancelled.question,requestID:cancelled.researchRequestID,preserveDraft:true,
  signal:new AbortController().signal,onProgress:event=>progress.push(event.stage)});
 assert.deepEqual(progress,['waiting_for_stop','waiting_for_stop']);
 assert.equal(attempts.length,3);
 assert(attempts.every(request=>request.requestID==='same-question' && request.expectedRevision===4));
 assert.deepEqual(attempts[0],attempts[2]);
 assert.equal(f.options.conversation,finished);
 assert.equal(f.options.initialDraft,'Unrelated draft');
 assert.equal(f.calls.requests.length,2);

 const view=f.panel._researchV2View;
 let receive,rail;
 view.canRefreshConversation=()=>true;
 view.replaceHistory=items=>{rail=items;return true;};
 const phone={id:'phone',isPinned:true,title:'New phone chat',primaryProjectID:'project-a'};
 f.context.readResearchHistoryPage=async()=>({conversations:[phone,finished]});
 f.context.fetchAuthoritativeResearchConversation=()=>new Promise(resolve=>{receive=resolve;});
 const syncing=f.panel._syncResearchV2();
 await new Promise(resolve=>setImmediate(resolve));
 assert.equal(rail[0].id,'phone');assert(rail[0].isPinned);
 const edit={...finished,revision:6,messages:[{id:'edited-question',role:'user',question:'Changed question'},
  {id:'edited-answer',role:'assistant',answer:{answerText:'Replacement.'}}]};
 f.context.postResearchWithProgress=async request=>{assert.equal(request.editQuestionID,cancelled.id);return {conversation:edit};};
 await f.options.onSend({question:'Changed question',editQuestionID:cancelled.id,requestID:'replacement',signal:new AbortController().signal});
 receive(finished);
 assert.equal(await syncing,'deferred','A late background read must not replace the edited answer.');
 assert.equal(await f.panel._refreshResearchV2(finished),'stale','Older revisions of the same chat cannot overwrite an edit.');
 assert.equal(f.options.conversation,edit);
 assert.equal(f.options.revealAnswerID,'edited-answer');
 assert.equal(f.options.initialDraft,'Unrelated draft');
 assert.equal(f.options.history[0].id,'phone');
}
console.log('Stopped turn retry, draft preservation, phone pin refresh and delayed sync after an edit passed.');

{
 const f=harness(),controller=new AbortController();
 const cancelled={id:'cancelled',role:'user',researchRequestID:'same-question',question:'Find the source',failure:{status:'cancelled'}};
 f.conversations.a={...f.conversations.a,revision:4,messages:[cancelled]};
 let attempts=0,retained=0;
 Object.assign(f.context,{setTimeout,clearTimeout,researchConversationList:[],researchHistoryPageReaders:new Map(),
  readResearchConversationList:{invalidate(){}},refreshResearchUsage:{invalidate(){}},saveWorkspaceState(){},
  sessionStorage:{getItem:()=>null,removeItem(){}},postResearchWithProgress:async()=>{
    attempts++;
    throw Object.assign(Error('Releasing reservation'),{code:'RESEARCH_REQUEST_IN_PROGRESS'});
  }});
 await f.context.renderResearchV2Pane('utility:analysis',{available:true});
 f.context.postResearch=async(path,body)=>{
  assert.equal(path,'/research/conversations/retain-interrupted-question');
  assert.deepEqual(body.imageAttachments,imageAttachments);
  assert.equal(body.requestID,'same-question');retained++;return {conversation:f.conversations.a};
 };
 const sending=f.options.onSend({question:cancelled.question,requestID:cancelled.researchRequestID,
  imageAttachments,preserveDraft:true,signal:controller.signal,onProgress:()=>queueMicrotask(()=>controller.abort('assistant-stop'))});
 await sending;
 assert.equal(attempts,1,'Stop during backoff cancels all remaining requests');
 assert.equal(retained,1);
}

for(const stale of ['account','workspace','closed-pane']){
 const f=harness();let finish;
 Object.assign(f.context,{postResearchWithProgress:()=>new Promise(resolve=>finish=resolve),sessionStorage:{getItem:()=>null,removeItem(){throw Error('Late response cleared recovery state');}}});
 await f.context.renderResearchV2Pane('utility:analysis',{available:true});
 f.options.onDraft('Keep my draft');
 const pending=f.options.onSend({question:'Keep my draft',requestID:'stale-turn',signal:new AbortController().signal});
 if(stale==='account')f.accountCurrent=false;
 if(stale==='workspace')f.context.activeWorkspaceID='elsewhere';
 if(stale==='closed-pane')f.panel.isConnected=false;
 finish({conversation:{...f.conversations.a,messages:[{id:'late',role:'assistant'}]}});await pending;
 assert.equal(f.context.researchNewChatDrafts.get('followup:a'),'Keep my draft',stale);
 assert.equal(f.calls.loading,1);assert.equal(f.calls.created,1);
}
console.log('Late completion passed: account, workspace and closed-pane changes preserve drafts and recovery state.');

// Starting a new chat while this pane is sending delegates to an independent
// Assistant. The original response stays associated with the mounted pane.
for(const mode of [false,true]){
 const f=harness(mode),paneID=mode?'instance:instance':'utility:analysis';
 let finishAnswer,columns=0;
 Object.assign(f.context,{
  openNewResearchColumn:async()=>{columns++;},
  postResearchWithProgress:()=>new Promise(resolve=>{finishAnswer=resolve;}),
  researchConversationList:[],researchHistoryPageReaders:new Map(),supplementalResearchConversationIDs:[],
  readResearchConversationList:{invalidate(){}},refreshResearchUsage:{invalidate(){}},saveWorkspaceState(){},
  sessionStorage:{getItem:()=>null,removeItem(){}}
 });
 await f.context.renderResearchV2Pane(paneID,{available:true});
 const inFlight=f.options.onSend({question:'Finish this question',requestID:'answering',signal:new AbortController().signal});
 await f.options.onNew({answerPending:true});
 assert.equal(columns,1);
 assert.equal(f.options.conversation.id,'a');
 assert.equal(f.calls.disposed,0);
 assert.equal(f.calls.requests.length,2,'New chat does not create a replacement in the answering pane');
 const reply={id:'completed',role:'assistant',answer:{answerText:'Original answer'}};
 finishAnswer({conversation:{...f.conversations.a,messages:[reply]}});
 await inFlight;
 assert.equal(f.options.conversation.id,'a');
 assert.equal(f.options.conversation.messages[0],reply);
}

// Creating a new question in a repeated column must retire its former owner,
// while retaining that former conversation's unsent draft for a later reopen.
{
 const f=harness(true);const created={id:'created',primaryProjectID:'project-a',title:'New question',messages:[],sources:[]};
 f.state.paneOrder=['instance:instance','research:conversation:a'];f.state.paneWeights={'research:conversation:a':920};
 Object.assign(f.context,{crypto:{randomUUID:()=> 'new-request'},researchConversationList:[{id:'a'}],researchHistoryPageReaders:new Map(),
  readResearchConversationList:{invalidate(){}},refreshResearchUsage:{invalidate(){}},saveWorkspaceState(){},
  supplementalResearchConversationIDs:['a'],researchConversationPaneIsOpen:()=>false});
 f.context.supplementalResearchConversations.set('a',f.conversations.a);
 await f.context.renderResearchV2Pane('instance:instance',{available:true});
 f.options.onDraft('Retain the former draft');
 let finishCreate;
 f.context.postResearch=async (path,body)=>{assert.equal(path,'/research/conversations/create');assert.equal(body.projectID,'project-a');return new Promise(resolve=>finishCreate=resolve);};
 const starting=f.options.onNew();
 assert.equal(f.options.operationGate.blocksInput(),true,'Creation is locked before yielding');
 await f.context.renderResearchV2Pane('instance:instance',{available:true},{panel:f.panel,conversation:f.conversations.a,
  listed:{conversations:[f.conversations.a],hasMore:false,nextCursor:null}});
 assert.equal(f.options.operationGate.blocksInput(),true,'A remounted adapter retains the pending creation lock');
 finishCreate({conversation:created});await starting;
 assert.equal(f.options.operationGate.blocksInput(),false,'The lock releases only after publication');
 assert.equal(f.instance.conversationID,'created');assert.equal(f.instance.draft,'');
 assert.equal(f.context.researchNewChatDrafts.get('followup:a'),'Retain the former draft');
 assert.deepEqual([...f.context.supplementalResearchConversationIDs],['created']);
 assert.ok(!f.context.supplementalResearchConversations.has('a'));
 assert.deepEqual([...f.state.paneOrder],['instance:instance']);assert.ok(!('research:conversation:a' in f.state.paneWeights));
 assert.equal(f.calls.loading,1);assert.equal(f.options.history[0].id,'created');
}
console.log('New-question publication passed: retain the column, retire the former owner and keep its draft.');

// Historical unassigned answers remain readable, but new work belongs to a Project.
{
 const f=harness();f.context.researchWorkspaceProjectID=()=>'';
 f.conversations.a.primaryProjectID=null;f.conversations.b.primaryProjectID=null;
 f.context.researchConversationInWorkspace=c=>!c.primaryProjectID;
 let choices=0,sends=0;
 Object.assign(f.context,{chooseProjectForSaving:async()=>{choices++;},postResearchWithProgress:async()=>{sends++;}});
 await f.context.renderResearchV2Pane('utility:analysis',{available:true});
 assert(!('projectControl' in f.options),'The workspace owns the project; the view cannot reassign it.');
 f.options.onDraft('Keep this unsent historical follow-up');
 const disposed=f.calls.disposed,requests=f.calls.requests.length;
 await f.options.onNew();
 assert.equal(choices,1);assert.equal(f.calls.requests.length,requests);
 assert.equal(f.calls.disposed,disposed,'Choosing a Project cannot dispose the current view prematurely.');
 await assert.rejects(f.options.onSend({question:'Keep this unsent historical follow-up',requestID:'unassigned'}),/Open a Project/);
 assert.equal(sends,0,'An unassigned conversation cannot start a paid answer.');
 assert.equal(f.context.researchNewChatDrafts.get('followup:a'),'Keep this unsent historical follow-up');
}
{
 const f=harness();let notice='';
 f.context.showWebNotice=async(_title,message)=>{notice=message;};
 await f.context.renderResearchV2Pane('utility:analysis',{available:true});
 f.options.onDraft('Preserve this draft');const disposed=f.calls.disposed;
 f.context.postResearch=async()=>{throw Error('Project sync unavailable');};
 await f.options.onNew();
 assert.equal(f.calls.disposed,disposed);assert.equal(notice,'Project sync unavailable');
 assert.equal(f.context.researchNewChatDrafts.get('followup:a'),'Preserve this draft');
}
{
 const f=harness();f.conversations.a.primaryProjectID='another-project';
 await f.context.renderResearchV2Pane('utility:analysis',{available:true});
 assert.equal(f.options,undefined,'Restoring a stale pane must not reveal another project’s conversation.');
}
console.log('Workspace Project ownership passed: automatic creation scope, no selector, preserved historical answers/drafts, and no unassigned paid calls.');

// A blank Project chat can submit once without a separate context-inclusion step.
// Creation must not dispose the sending view or lose durable retry identity.
for(const mode of [false,true]){
 const f=harness(mode),paneID=mode?'instance:instance':'utility:analysis',store=new Map();
 f.state.researchConversationID='';if(f.instance)f.instance.conversationID='';
 let sends=0,creates=0,remountsDuringSend;
 const created={id:'created-default',primaryProjectID:'project-a',revision:1,messages:[],sources:[]};
 Object.assign(f.context,{supplementalResearchConversationIDs:[],researchConversationList:[],researchHistoryPageReaders:new Map(),
  readResearchConversationList:{invalidate(){}},refreshResearchUsage:{invalidate(){}},saveWorkspaceState(){},
  sessionStorage:{getItem:key=>store.get(key)||null,setItem:(key,value)=>store.set(key,value),removeItem:key=>store.delete(key)},
  postResearchWithProgress:async args=>{sends++;assert.equal(args.conversationID,created.id);assert.equal(args.requestID,'stable-question');
   remountsDuringSend=f.calls.disposed;if(sends===1)throw Error('Interrupted response');
   return{conversation:{...created,messages:[{id:'saved',role:'assistant',answer:{answerText:'Recorded Project context.'}}]}};}
 });
 const post=f.context.postResearch;
 f.context.postResearch=async(path,body)=>{
  if(path.endsWith('/create')){creates++;assert.equal(body.projectID,'project-a');assert.equal(body.requestID,'chat:stable-question');return{conversation:created};}
  if(path.endsWith('/get')&&body.conversationID===created.id)return{conversation:created};
  return post(path,body);
 };
 await f.context.renderResearchV2Pane(paneID,{available:true});f.options.onDraft('Keep this question');
 f.options.requestStore.write({requestID:'stable-question',question:'Keep this question'});
 const send=()=>f.options.onSend({question:'Keep this question',requestID:'stable-question'});
 await assert.rejects(send(),/Interrupted response/);
 assert.equal(remountsDuringSend,0,'Creation must not abort the view that owns the request');
 assert.equal(creates,1);assert.equal(f.context.researchNewChatDrafts.get('followup:created-default'),'Keep this question');
 assert.equal(store.size,1);assert([...store.keys()][0].endsWith(':created-default'));
 assert.equal(f.options.requestStore.read().requestID,'stable-question');
 await send();assert.equal(creates,1,'Retry uses the already-created chat');assert.equal(sends,2);
 assert.equal(store.size,0);assert.equal(f.options.conversation.id,created.id);assert.equal(f.options.initialDraft,'');
}
for(const stale of ['account','workspace','closed-pane']){
 const f=harness();f.state.researchConversationID='';let resolve;
 await f.context.renderResearchV2Pane('utility:analysis',{available:true});f.options.onDraft('Retain blank-chat draft');
 f.context.postResearch=()=>new Promise(done=>resolve=done);
 const pending=f.options.onSend({question:'Retain blank-chat draft',requestID:'late-create'});
 if(stale==='account')f.accountCurrent=false;
 if(stale==='workspace')f.context.activeWorkspaceID='another';
 if(stale==='closed-pane')f.panel.isConnected=false;
 resolve({conversation:{id:'late',primaryProjectID:'project-a'}});await pending;
 assert.equal(f.state.researchConversationID,'');assert.equal(f.context.researchNewChatDrafts.get('utility:analysis'),'Retain blank-chat draft');
}
console.log('Default-context first send passed: blank primary/repeated chat, no premature remount, durable retry identity/draft and stale creation fences.');

// A pin-only update can arrive just after opening a chat. Another return during
// the cooldown must get a trailing read, without replacing the active thread.
for (const mode of [false,true]) {
 const f=harness(mode), paneID=mode?'instance:instance':'utility:analysis';
 let now=1000, refresh, pinned=false, reads=0, timers=0, visible=true;
 Object.assign(f.context,{
  Date:class extends Date {static now(){return now;}},
  canRunForegroundSync:()=>visible,syncInterval:()=>90000,
  setTimeout:callback=>{refresh=callback;return ++timers;},clearTimeout:()=>{refresh=null;},
  readResearchHistoryPage:async()=>{reads++;return {conversations:[{...f.conversations.a,isPinned:true},f.conversations.b]};}
 });
 f.panel.getClientRects=()=>[{}];
 f.panel.classList.contains=()=>true;
 await f.context.renderResearchV2Pane(paneID,{available:true});
 const view=f.panel._researchV2View;
 view.replaceHistory=items=>{pinned=items[0].isPinned;return true;};
 f.options.onDraft('Keep this draft');
 f.options.onCheckHistory(false);
 f.options.onCheckHistory(false);
 assert.equal(timers,1);assert.equal(reads,0);
 now+=10000;refresh();await new Promise(resolve=>setImmediate(resolve));
 assert.equal(pinned,true);assert.equal(reads,1);
 assert.equal(f.panel._researchV2View,view);
 f.options.onCheckHistory(false);
 visible=false;now+=10000;refresh();
 assert.equal(reads,1);
 visible=true;f.context.syncInterval=()=>0;f.options.onCheckHistory(false);
 assert.equal(reads,1);
 f.options.onCheckHistory(true);await new Promise(resolve=>setImmediate(resolve));
 assert.equal(reads,2);
}
console.log('History catches pin-only changes after a rapid return and respects hidden and manual-sync states.');
