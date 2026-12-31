import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {createHash} from 'node:crypto';
import {mkdtemp,rm} from 'node:fs/promises';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
// This digest comes from the pre-default-context canonical supplied-text record.
// New prompt semantics must not invalidate historical answers or Report sources.
const {assistantSuppliedText,assistantProjectSnapshotHash}=await import('../assistant-conversation-scope.mjs');
assert.equal(createHash('sha256').update(JSON.stringify(assistantSuppliedText({version:'20261019-conversation-only-v1',inputMode:'reader_passages',includeProjectContext:false,projectContext:null,projectID:'historical-project',facts:[],materials:[]},'Explain the selected text.'))).digest('hex'),
 '03011567c2abe7ef4dd45a5e052f60271ff65d21cac0dd78b3c802eef4049086');
const production=process.argv.includes('--production');
const postgres=production?await (await import('./research-v2-local-postgres.mjs')).startResearchV2Postgres():null;
const directory=await mkdtemp(join(tmpdir(),'permitext-current-project-'));
for(const key of Object.keys(process.env))if(/^(PERMITEXT_|OPENAI_|VERCEL|DATABASE_URL$|STORAGE_URL$|POSTGRES_URL$|NEON_DATABASE_URL$|BLOB_|CLERK_|STRIPE_|RESEND_|APPLE_.*(?:SECRET|KEY))/.test(key))delete process.env[key];
Object.assign(process.env,{NODE_ENV:'test',OPENAI_API_KEY:'offline-project-context-double',PERMITEXT_SYNC_DATA_PATH:join(directory,'store.json'),
 PERMITEXT_LOCAL_PRIVATE_ASSET_PATH:join(directory,'assets'),PERMITEXT_SYNC_GRANT_ADMIN_TOKEN:'synthetic-context-grant',PERMITEXT_RESEARCH_V2:'1',
 PERMITEXT_RESEARCH_V2_BUDGET_PATH:join(directory,'budget.json'),PERMITEXT_RESEARCH_MODEL:'gpt-6-luna',PERMITEXT_RESEARCH_MAX_REQUEST_USD:'1',
 PERMITEXT_RESEARCH_USER_DAILY_CAP_USD:'7',PERMITEXT_RESEARCH_USER_MONTHLY_CAP_USD:'7',PERMITEXT_RESEARCH_DAILY_CAP_USD:'7',PERMITEXT_RESEARCH_MONTHLY_CAP_USD:'7',
 PERMITEXT_RESEARCH_INPUT_USD_PER_MILLION_TOKENS:'.1',PERMITEXT_RESEARCH_CACHED_INPUT_USD_PER_MILLION_TOKENS:'.01',PERMITEXT_RESEARCH_OUTPUT_USD_PER_MILLION_TOKENS:'.5',PERMITEXT_RESEARCH_PRICING_VERSION:'offline-context-test'});
if(postgres)process.env.PERMITEXT_SYNC_DATABASE_URL=postgres.connectionString;
const nativeFetch=globalThis.fetch;let server,calls=0,figureCounts=0,figureCalls=0,figureHash,providerGate,failProvider=false;
let photos, observedPhotos;
function assertSelectedFigure(parts){
 const images=parts.filter(part=>part.type==='input_image');
 assert.equal(images.length,1,'Only the selected Reader figure reaches the provider');
 assert.equal(images[0].detail,'high');
 const bytes=Buffer.from(images[0].image_url.split(',')[1],'base64');
 assert.equal(createHash('sha256').update(bytes).digest('hex'),figureHash);
}
let observedNotes;
globalThis.fetch=async(url,options)=>{
 if(String(url)==='https://api.openai.com/v1/responses/input_tokens'){
  figureCounts++;
  const request=JSON.parse(options.body);
  assert.equal(request.model,'gpt-6-luna');
  if (photos) {
   assert.equal(request.input[0].content.length, photos.length);
   return Response.json({object:'response.input_tokens',input_tokens:1900});
  }
  assertSelectedFigure(request.input[0].content);
  assert.equal(request.input[0].content.length,1,'Token counting only needs the public image');
  return Response.json({object:'response.input_tokens',input_tokens:950});
 }
 if(String(url)!=='https://api.openai.com/v1/responses')return nativeFetch(url,options);
 calls++;const body=JSON.parse(options.body);let output;
 if(failProvider)throw new Error('Synthetic provider failure');
 if (providerGate) {
  const gate = providerGate;
  providerGate = null;
  gate.started();
  await gate.wait;
 }
 const text=t=>[{type:'message',role:'assistant',content:[{type:'output_text',text:t}]}];
 if(body.text?.format?.name==='assistant_conversational_intent'){const c=JSON.parse(body.input);if(c.currentQuestion==='Reconsider earlier evidence')assert(c.priorEvidence.length>0);output=text(JSON.stringify({question:c.currentQuestion,subject:'Current question',reference:'latest exchange',clarification:'',evidenceIDs:c.currentQuestion==='Reconsider earlier evidence'?[c.priorEvidence.find(s=>s.sectionID).id]:[]}));}
 else if(body.tools?.some(t=>t.type==='web_search'))output=[{type:'web_search_call',action:{type:'search'}},{type:'message',role:'assistant',content:[{type:'output_text',text:'Public source finding.',annotations:[{type:'url_citation',url:'https://www.nyc.gov/example',title:'Official example'}]}]}];
 else if(Array.isArray(body.input)){
  if(typeof body.input[0].content==='string'){
   const packet=JSON.parse(body.input[0].content);
   if(packet.attachedNotes) observedNotes=packet;
  }
  if(photos && Array.isArray(body.input[0].content)){
   observedPhotos=body.input[0].content.filter(part=>part.type==='input_image').map(part=>part.image_url);
   output=text('Two user photographs are attached.');
  }
  else if(Array.isArray(body.input[0].content)){
   figureCalls++;
   const content=body.input[0].content;
   assertSelectedFigure(content);
   assert.match(content[1].text,/PASSAGE_ID S1/);
   assert.equal(JSON.parse(content[0].text).attachedPassages[0].id,'S1');
   output=figureCalls===1?[{type:'function_call',call_id:'figure-source',name:'read_library',arguments:'{"sectionIDs":["S1"]}'}]:text('The official chapter figure accompanies this code passage. [S1]');
  }
  else if(body.input.at(-1).type==='function_call_output'){const r=JSON.parse(body.input.at(-1).output);if(r.candidates)output=[{type:'function_call',call_id:'read-1',name:'read_library',arguments:JSON.stringify({sectionIDs:[r.candidates[0].id]})}];else output=text(r.sources?.[0]?.id?.startsWith('S')?'A retrieved rule. [S1]':'The public source says this. [W1]');}
  else if(JSON.parse(body.input[0].content).question==='Find provisions')output=[{type:'function_call',call_id:'library-1',name:'search_library',arguments:JSON.stringify({query:'2022 NYC BC 1007.1.1 403.5.1 remoteness interior exit stairways'})}];
  else if(JSON.parse(body.input[0].content).question==='Reconsider earlier evidence'){const recalled=JSON.parse(body.input[0].content).readEvidence;assert(recalled.length>0);output=text(`A recalled rule. [${recalled[0].id}]`);}
  else if(JSON.parse(body.input[0].content).question==='Use web')output=[{type:'function_call',call_id:'web-1',name:'search_web',arguments:JSON.stringify({query:'NYC public code'})}];
  else output=text('Your project context is available.');
 }else output=text(JSON.stringify(body.text.format.name==='permitext_v2_review'?{pass:true,issues:[]}:{answerText:'These are recorded project facts.',claims:[],missingSources:[],missingFacts:[]}));
 const inputTokens=Array.isArray(body.input?.[0]?.content)?1250:200;
 return Response.json({model:body.model,status:'completed',service_tier:'default',usage:{input_tokens:inputTokens,output_tokens:80},output});
};
try{
 const {handleRequest}=await import('../app.mjs');
 server=createServer(handleRequest);await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 const base=`http://127.0.0.1:${server.address().port}`,userID='apple:synthetic-current-context',projectID='current-context-project';let token;
 const post=async(path,body={},expected=200,bearer=token)=>{
  const response=await fetch(base+path,{method:'POST',headers:{'content-type':'application/json',...(bearer?{authorization:`Bearer ${bearer}`}:{})},body:JSON.stringify({auth:{accountUserID:userID},...body})});
  const result=await response.json();assert.equal(response.status,expected,`${path}: ${JSON.stringify(result).slice(0,1200)}`);return result;
 };
 await post('/admin/lifetime-grants/grant',{userID},200,process.env.PERMITEXT_SYNC_GRANT_ADMIN_TOKEN);
 token=(await post('/account/sign-in',{credential:{provider:'apple',providerUserID:'synthetic-current-context',email:'context@example.test',displayName:'Synthetic context test'}})).account.backendSessionToken;
 const project={id:'current-context-record',clientID:projectID,userID,name:'Current context QA',address:'Synthetic address',codeVersion:'2022-construction',colorHex:'#334455',sortOrder:0};
 let update=0;
 const change=async(description,value,status)=>post('/sync/push',{batch:{user:{id:userID},mutations:[{project:{...project,description,
  structuredFacts:[{id:'current-stories',key:'stories-above-grade',label:'Stories Above Grade',value,status,source:'user',sourceText:'Synthetic field survey; verify independently.'}],
  updatedAt:new Date(Date.now()+1000*++update).toISOString()}}]}});
 await change('CONTEXT_ALPHA: proposed office renovation.','3','stated');
 let conversation=(await post('/research/conversations/create',{projectID,analysisMode:'conversation_only',requestID:'create-default-context'},201)).conversation;
 if(production){Object.assign(process.env,{NODE_ENV:'production',VERCEL:'1',VERCEL_ENV:'preview',PERMITEXT_RESEARCH_V2_ROLLOUT:'all',PERMITEXT_RESEARCH_V2_DEFAULT:'v2'});delete process.env.PERMITEXT_RESEARCH_V2_BUDGET_PATH;}

 const send=async(question,assistantMode='experimental',requestID=crypto.randomUUID(),expected=200)=>{
  const result=await post('/research/conversations/message',{conversationID:conversation.id,question,assistantMode,requestID,researchEngine:'v2',analysisMode:'conversation_only',expectedRevision:conversation.revision,expectedEvidenceSetVersion:conversation.evidenceSetVersion||1},expected);
  if(result.conversation)conversation=result.conversation;return result;
 };
 await send('Use web','experimental','web');const answer=conversation.messages.at(-1);assert.equal(answer.answer.verification.pass,false);assert.equal(answer.answer.assistant,true);
 assert.match(answer.answer.answerText,/https:\/\/www.nyc.gov/);assert.equal(answer.answer.supportingSources.length,1);
 const saved=(await post('/research/answers/get',{answerID:answer.id})).answer;
 assert(saved.assistantResearchTrace.length);assert.equal(saved.webEvidenceSnapshot.length,1);assert.deepEqual(saved.officialEvidenceSnapshot,[]);
 const before=calls;await send('Use web','experimental','web');assert.equal(calls,before,'Replay must not spend twice');
 await send('Summarize project facts.');assert.equal(conversation.messages.at(-1).answer.verification.status,'unreviewed');
 await send('Summarize the recorded Project facts.','current');assert.equal(conversation.messages.at(-1).answer.verification.pass,false,'Obsolete Current mode uses the same conversational Assistant');
 await send('Find provisions');
 await send('Reconsider earlier evidence');
 const recalledRecord=(await post('/research/answers/get',{answerID:conversation.messages.at(-1).id})).answer;
 assert(recalledRecord.assistantResearchTrace.some(t=>t.tool==='recall_evidence'&&t.result.sources.length));
 assert(recalledRecord.evidence.length);assert(conversation.messages.at(-1).answer.citations.length);
 process.env.PERMITEXT_ASSISTANT_EXPERIMENTAL='0';await send('Summarize project facts.','current','obsolete-mode');assert.equal(conversation.messages.at(-1).answer.researchEngine,'assistant-luna-20261116-v1');
 const oldClient=await post('/research/conversations/message',{conversationID:conversation.id,question:'Summarize project facts.',requestID:'old-client-no-mode',expectedRevision:conversation.revision,expectedEvidenceSetVersion:conversation.evidenceSetVersion||1});assert.equal(oldClient.conversation.messages.at(-1).answer.researchEngine,'assistant-luna-20261116-v1');
 assert.equal(figureCounts,0,'Text-only Assistant turns do not call image token counting');

 // Hold the first inference open even after a separate client request stops it.
 // This exercises cancellation when the original HTTP connection stays open.
 const draft = (await post('/research/conversations/create', {analysisMode:'conversation_only'}, 201)).conversation;
 const stopInput = {conversationID:draft.id, question:'Use web', requestID:'stopped-native-turn',
  researchEngine:'v2', expectedRevision:draft.revision, expectedEvidenceSetVersion:draft.evidenceSetVersion || 1,
  supportsExplicitStop:true};
 let releaseProvider, providerStarted;
 const started = new Promise(resolve => { providerStarted = resolve; });
 providerGate = {started:providerStarted, wait:new Promise(resolve => { releaseProvider = resolve; })};
 const inFlight = post('/research/conversations/message', stopInput, 499);
 let stopped, callsAtStop;
 try {
  await started;
  callsAtStop = calls;
  const stop = {conversationID:draft.id, requestID:stopInput.requestID, question:stopInput.question,
   contextRevision:draft.contextRevision || 0, stoppedRevision:draft.revision};
  stopped = await post('/research/conversations/retain-interrupted-question', stop);
  assert.equal(stopped.conversation.messages[0].failure.status, 'cancelled');
  assert.equal(stopped.conversation.messages[0].failure.stoppedRevision, draft.revision);
  const repeatedStop = await post('/research/conversations/retain-interrupted-question', stop);
  assert.equal(repeatedStop.conversation.revision, stopped.conversation.revision);
  const staleRetry = await post('/research/conversations/message', stopInput, 499);
  assert.equal(staleRetry.code, 'RESEARCH_CANCELLED');
 } finally {
  releaseProvider();
 }
 assert.equal((await inFlight).code, 'RESEARCH_CANCELLED');
 assert.equal(calls, callsAtStop, 'Stopping blocks all later provider calls for this attempt');
 const stoppedChat = (await post('/research/conversations/get', {conversationID:draft.id})).conversation;
 assert.equal(stoppedChat.revision, stopped.conversation.revision);
 assert.deepEqual(stoppedChat.messages.map(message => message.role), ['user']);
 const retried = await post('/research/conversations/message', {...stopInput, expectedRevision:stoppedChat.revision});
 assert.deepEqual(retried.conversation.messages.map(message => message.role), ['user', 'assistant']);
 assert.equal(retried.conversation.messages[0].requestID, stopInput.requestID);

 const baseConversation=oldClient.conversation;
 const lastQuestion=baseConversation.messages.at(-2);
 const originalAnswerID=baseConversation.messages.at(-1).id;
 const originalLastAnswer=(await post('/research/answers/get',{answerID:originalAnswerID})).answer;
 const edit={conversationID:baseConversation.id,editQuestionID:lastQuestion.id,
  expectedRevision:baseConversation.revision,expectedEvidenceSetVersion:baseConversation.evidenceSetVersion||1,
  researchEngine:'v2',question:'Summarize the project facts in a different way.'};
 const beforeEdit=calls;
 const stale=await post('/research/conversations/message',{...edit,expectedRevision:edit.expectedRevision-1,requestID:'stale-edit'},409);
 assert.equal(stale.code,'RESEARCH_CONVERSATION_CHANGED');assert.equal(stale.passagesChanged,false);
 const stalePassages=await post('/research/conversations/message',{
  ...edit,expectedEvidenceSetVersion:edit.expectedEvidenceSetVersion+1,requestID:'stale-passages'
 },409);
 assert.equal(stalePassages.code,'RESEARCH_CONTEXT_CHANGED');assert.equal(stalePassages.passagesChanged,true);
 await post('/research/conversations/message',{
  ...edit,editQuestionID:baseConversation.messages[0].id,requestID:'edit-earlier-question'
 },409);
 assert.equal(calls,beforeEdit,'Stale context and older edits do not call the provider');
 failProvider=true;
 try {
  await post('/research/conversations/message',{...edit,requestID:'edit-failure'},502);
 } finally {failProvider=false;}
 const failedEdit=(await post('/research/conversations/get',{conversationID:edit.conversationID})).conversation;
 assert.deepEqual(failedEdit.messages,baseConversation.messages,'A failed edit keeps the original question and answer');
 const revised=await post('/research/conversations/message',{...edit,requestID:'edit-latest-question'});
 assert.equal(revised.conversation.messages.length,baseConversation.messages.length);
 assert.deepEqual(revised.conversation.messages.slice(0,-2),baseConversation.messages.slice(0,-2));
 assert.equal(revised.conversation.messages.at(-2).question,edit.question);
 assert.notEqual(revised.conversation.messages.at(-1).id,originalAnswerID);
 assert.deepEqual((await post('/research/answers/get',{answerID:originalAnswerID})).answer,originalLastAnswer);
 const replayedEdit=await post('/research/conversations/message',{...edit,requestID:'edit-latest-question'});
 assert.equal(replayedEdit.replayed,true);
 assert.equal(replayedEdit.conversation.messages.at(-1).id,revised.conversation.messages.at(-1).id);


 const mapPassage={sectionID:'6881',
  selectedText:'Within the boroughs of Staten Island (Richmond County) and Queens, the fire districts shall comprise such areas indicated on the "fire district maps" as per Figures D106.1(1) and D106.1(2).'};
 const reviewed=await post('/research/selections/review',mapPassage);
 assert.equal(reviewed.requiresVisualReview,true);
 assert(reviewed.visualSources.length>reviewed.maximumVisualSelections);
 const figure=reviewed.visualSources[0];
 const readerSelection={...reviewed.selection,visualSourceIDs:[figure.id],visualReviewConfirmed:true};
 await post('/research/conversations/create',{analysisMode:'conversation_only',originSurface:'ios-reader',selections:[reviewed.selection]},400);
 await post('/research/conversations/create',{analysisMode:'conversation_only',originSurface:'ios-reader',
  selections:[{...readerSelection,visualSourceIDs:['visual-source-client-forgery']}]},400);
 const manual=(await post('/research/conversations/create',{analysisMode:'conversation_only',originSurface:'ios-reader',selections:[readerSelection]},201)).conversation;
 assert(manual.sources[0].visualReviewConfirmedAt,'Old clients retain a true manual approval timestamp');

 const maps=await post('/research/selections/review',{...mapPassage,includeOfficialFigures:true});
 assert.equal(maps.requiresVisualReview,false);
 const mapConversation=(await post('/research/conversations/create',{analysisMode:'conversation_only',originSurface:'ios-reader',selections:[maps.selection]},201)).conversation;
 assert.deepEqual(mapConversation.sources[0].visualSources,[],'A large map series is never silently sampled');
 assert(mapConversation.sources[0].visualEvidenceNotice);

 // The highlighted fragment ends before any cross-reference. Resolve the parent section's
 // references in catalog order and keep them distinct from the user's one selection.
 const excerpt={sectionID:'2137',selectedText:'number of occupants for whom means of egress facilities shall be provided',includeOfficialFigures:true};
 const linked=(await post('/research/conversations/create',{projectID,analysisMode:'conversation_only',originSurface:'ios-reader',selections:[excerpt]},201)).conversation;
 assert.equal(linked.sources[0].selectedText,excerpt.selectedText);
 assert.deepEqual(linked.sources.map(s=>[s.kind,s.sectionID,s.sectionNumber]),[
  ['selection','2137','1004.1'],['related','2152','1004.1.3'],['related','2153','1004.1.3.1'],['related','2154','1004.1.3.2']
 ]);
 const readerPassage={sectionID:'12339',selectedText:'Suds pressure zone',includeOfficialFigures:true};
 const official=await post('/research/selections/review',readerPassage);
 assert.equal(official.requiresVisualReview,false);
 assert.equal(official.selection.includeOfficialFigures,true);
 assert.equal(official.visualSources.length,1);
 figureHash=official.visualSources[0].contentHash;
 await post('/research/conversations/create',{originSurface:'ios-reader',selections:[official.selection]},400);
 await post('/research/conversations/create',{analysisMode:'conversation_only',originSurface:'ios-reader',
  selections:[{...official.selection,visualSourceIDs:[official.visualSources[0].id],visualReviewConfirmed:true}]},400);
 // Plain Reader excerpts go straight to create or add. The server must still validate the text and resolve figures.
 await post('/research/conversations/create',{analysisMode:'conversation_only',originSurface:'ios-reader',
  selections:[{...readerPassage,selectedText:'This passage does not appear in the section.'}]},400);
 const created=(await post('/research/conversations/create',{analysisMode:'conversation_only',originSurface:'ios-reader',selections:[readerPassage]},201)).conversation;
 assert.equal(created.sources[0].attachedFigureCount,1);
 assert.equal(created.sources[0].visualReviewConfirmedAt,null,'Automatic attachment never claims manual review');
 assert.equal(created.sources[0].visualSources[0].contentHash,figureHash);
 conversation=(await post('/research/conversations/evidence',{conversationID:mapConversation.id,selections:[readerPassage],originSurface:'ios-reader'})).conversation;
 assert.equal(conversation.sources.find(source=>source.sectionID==='12339').attachedFigureCount,1);
 conversation=created;
 const figureAnswer=(await send('Describe the attached figure and cite its source.','experimental','reader-figure')).conversation.messages.at(-1);
 assert.equal(figureCounts,1,'Repeated model calls in one turn reuse the image token count');
 assert.equal(figureCalls,2,'The figure remains available after a library tool call');
 assert.equal(figureAnswer.answer.citations[0].sectionID,'12339');
 const figureRecord=(await post('/research/answers/get',{answerID:figureAnswer.id})).answer;
 assert.deepEqual(figureRecord.evidence[0].visualSources.map(image=>image.contentHash),[figureHash]);
 await send('Describe the attached figure and cite its source.','experimental','reader-figure');
 assert.deepEqual([figureCounts,figureCalls],[1,2],'Replaying the turn does not count or analyze the figure twice');
 const thread=(await post('/research/conversations/create',{analysisMode:'conversation_only'},201)).conversation;
 const question='Q'.repeat(2000);
 const noteAttachments=['alpha','beta'].map(id=>({id,title:id,text:'a'.repeat(49990)+' END '+id.padEnd(5,'!')}));
 const input={conversationID:thread.id,question,noteAttachments,requestID:'long-notes-1',researchEngine:'v2',
  analysisMode:'conversation_only',expectedRevision:thread.revision,expectedEvidenceSetVersion:thread.evidenceSetVersion||1};
 const path='/research/conversations/message';
 const countBefore=calls;
 await post(path,{...input,question:question+'!'},400);
 await post(path,{...input,noteAttachments:[...noteAttachments,{id:'third',title:'third',text:'x'}]},400);
 await post(path,{...input,noteAttachments:[noteAttachments[0],noteAttachments[0]]},400);
 assert.equal(calls,countBefore);
 const result=await post(path,input);
 assert.equal(observedNotes.question,question);
 assert.deepEqual(observedNotes.attachedNotes,noteAttachments.map(({title,text})=>({title,text})));
 assert.equal(result.conversation.messages.at(-2).question,question);
 assert.deepEqual(result.conversation.messages.at(-2).noteAttachments,noteAttachments);
 const countAfter=calls;
 await post(path,input);
 await post(path,{...input,noteAttachments:noteAttachments.slice(1)},409);
 assert.equal(calls,countAfter);
 console.log('PASS separate notes: exact 100,000 characters plus 2,000 question, invalid inputs, retries and changed-note conflict.');
 if(production){const usage=await postgres.sql`SELECT count(*)::int AS n FROM permitext_research_usage WHERE user_id=${userID} AND mode='openai'`;assert(Number(usage[0].n)>0,'Hosted Assistant uses durable application accounting');}
 const {default:sharp}=await import('sharp');
 photos=await Promise.all(['red','blue'].map(async id=>({id,dataBase64:(await sharp({create:{width:64,height:64,channels:3,background:id}}).jpeg().toBuffer()).toString('base64')})));
 const fresh=(await post('/research/conversations/create',{analysisMode:'conversation_only'},201)).conversation;
 const imageTurn={...input,conversationID:fresh.id,expectedRevision:fresh.revision,expectedEvidenceSetVersion:fresh.evidenceSetVersion||1,
   requestID:'two-images',imageAttachments:photos};
 for(const bad of [[...photos,...photos,photos[0]],[photos[0],photos[0]],[{id:'invalid',dataBase64:'YWJj'}],[{id:'large',dataBase64:'a'.repeat(220004)}]])
   await post(path,{...imageTurn,imageAttachments:bad},400);
 const sent=await post(path,imageTurn);
 assert.deepEqual(observedPhotos,photos.map(p=>'data:image/jpeg;base64,'+p.dataBase64));
 assert.deepEqual(sent.conversation.messages.at(-2).imageAttachments,photos);
 const afterPhotos=calls;
 await post(path,imageTurn);
 await post(path,{...imageTurn,imageAttachments:photos.slice(1)},409);
 assert.equal(calls,afterPhotos);
 console.log('PASS: two private photos, long notes, full question, validation and replay');
 console.log('PASS Assistant HTTP: selected official chapter image reaches the multimodal request, with token counting, citation and replay; default engine and text flows also pass. No paid calls.');
}finally{globalThis.fetch=nativeFetch;server?.closeAllConnections();if(server)await new Promise(resolve=>server.close(resolve));await rm(directory,{recursive:true,force:true});await postgres?.close();}
