import {assistantFixtureResponse} from './assistant-passage-provider-fixture.mjs';
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {createHash, randomUUID} from 'node:crypto';
import {mkdtemp, rm, writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
const scratch=await mkdtemp(join(tmpdir(),'permitext-explicit-reference-'));
const serve=process.argv.includes('--serve'), loginPath=`/reference-test/${randomUUID()}`;
let browserAccount;
for(const key of Object.keys(process.env))if(/^(PERMITEXT_|OPENAI_|VERCEL|DATABASE_URL$|STORAGE_URL$|POSTGRES_URL$|NEON_DATABASE_URL$|BLOB_|CLERK_|STRIPE_|RESEND_|APPLE_.*(?:SECRET|KEY))/.test(key))delete process.env[key];
Object.assign(process.env,{NODE_ENV:'test',OPENAI_API_KEY:'offline-reference-double',PERMITEXT_SYNC_DATA_PATH:join(scratch,'store.json'),
 PERMITEXT_LOCAL_PRIVATE_ASSET_PATH:join(scratch,'assets'),PERMITEXT_SYNC_GRANT_ADMIN_TOKEN:'synthetic-reference-grant',
 PERMITEXT_RESEARCH_V2:'1',PERMITEXT_RESEARCH_V2_BUDGET_PATH:join(scratch,'budget.json'),PERMITEXT_RESEARCH_MODEL:'gpt-6-luna',
 PERMITEXT_RESEARCH_MAX_REQUEST_USD:'1',PERMITEXT_RESEARCH_USER_DAILY_CAP_USD:'7',PERMITEXT_RESEARCH_USER_MONTHLY_CAP_USD:'7',
 PERMITEXT_RESEARCH_DAILY_CAP_USD:'7',PERMITEXT_RESEARCH_MONTHLY_CAP_USD:'7',PERMITEXT_RESEARCH_INPUT_USD_PER_MILLION_TOKENS:'.1',
 PERMITEXT_RESEARCH_CACHED_INPUT_USD_PER_MILLION_TOKENS:'.01',PERMITEXT_RESEARCH_OUTPUT_USD_PER_MILLION_TOKENS:'.5',
 PERMITEXT_RESEARCH_PRICING_VERSION:'offline-reference-test'});
const nativeFetch=globalThis.fetch, packets=[];let server;
let tableID, fetchedTable;
const twoPassages='List both selected section numbers. Is the project Alias available? Do not guess.';
const mixed='Room, chair count and selected Reader section label?';
globalThis.fetch=async(input,options)=>assistantFixtureResponse(input,options,(packet,body)=>{
 packets.push(packet);
 const {readerSelections}=JSON.parse(body.input.findLast(item=>item.role==='user').content);
 if(packet.question===twoPassages || packet.question===mixed){
   const both=packet.question===twoPassages;
   assert.deepEqual(readerSelections.map(({id,label})=>[id,label]),
     both?[['S1','BC 1004.1'],['S2','BC 1004.1.1']]:[['S1','BC 1004.1']]);
   assert.equal(packet.attachedPassages[0].title,'BC 1004.1 Design occupant load.');
   assert.match(packet.attachedPassages[0].text,/Section 1004\.1\.3/);
   assert(body.tools.some(tool=>tool.name==='search_library'));
   assert(body.tools.some(tool=>tool.name==='search_web'));
   if(both)return '{{number:S1}} [S1], {{number:S2}} [S2]. Alias unavailable.';
   assert.equal(packet.attachedNotes[0].text,'Room Cedar, 12 chairs.');
   return 'Cedar, 12 chairs. Selected {{label:S1}} [S1]. It references 1004.1.3.';
 }
 if(packet.question==='Explain these rules.')assert.deepEqual(readerSelections.map(item=>item.label),['FGC 308.3.2']);
 if(!packet.attachedPassages.length)assert.deepEqual(readerSelections,[]);
 if(packet.question.startsWith('Using only the selected passage')) {
   assert.deepEqual(body.tools,[]);
   assert.deepEqual(packet.readEvidence,[]);
   assert.deepEqual(packet.priorSourceCandidates,[]);
 }
 if(packet.question!=='Explain these rules.') return 'I will use only the selected passage.';
 const toolResult=body.input.find(item=>item.type==='function_call_output');
 if(!toolResult) return {type:'function_call',name:'read_library',call_id:'read-table',arguments:JSON.stringify({sectionIDs:[tableID]})};
 fetchedTable=packet.readEvidence.find(item=>item.sectionID===tableID);
 assert(fetchedTable,JSON.stringify(toolResult));
 return 'The referenced table and its footnotes are supplied. ['+fetchedTable.id+']';
});
try{
 const {handleRequest, researchCorpusResources, resolveResearchAssemblySection}=await import('../app.mjs');
 const {createResearchCorpusRegistry}=await import('../research-corpus-registry.mjs');
 const corpus=createResearchCorpusRegistry()[0],{catalog}=await researchCorpusResources({selected:[corpus],passageSearch:false});
 const source=await resolveResearchAssemblySection({codePrefix:'FGC',sectionNumber:'308.3.2',corpusID:corpus.id,
  codeVersion:corpus.codeVersion,codeEdition:corpus.codeEdition},catalog);
 const tableRecord=await resolveResearchAssemblySection({codePrefix:'FGC',sectionNumber:'308.2',corpusID:corpus.id,
  codeVersion:corpus.codeVersion,codeEdition:corpus.codeEdition},catalog);
 tableID=String(tableRecord.sectionID);
 server=createServer((request,response)=>{
  if(serve && request.method==='GET' && request.url===loginPath){
   response.writeHead(200,{'content-type':'text/html; charset=utf-8','cache-control':'no-store','referrer-policy':'no-referrer'});
   response.end(`<script>localStorage.setItem('permitext:webAccount:v1',${JSON.stringify(JSON.stringify(browserAccount))});location.replace('/workspace/reference-qa')</script>`);return;
  }
  return handleRequest(request,response);
 });await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 const base=`http://127.0.0.1:${server.address().port}`,userID='apple:synthetic-reference-owner';let token;
 const post=async(path,body={},expected=200,bearer=token)=>{
  const response=await nativeFetch(base+path,{method:'POST',headers:{'content-type':'application/json',...(bearer?{authorization:`Bearer ${bearer}`}:{})},
   body:JSON.stringify({auth:{accountUserID:userID},...body})});
  const result=await response.json();assert.equal(response.status,expected,`${path}: ${JSON.stringify(result).slice(0,1000)}`);return result;
 };
 await post('/admin/lifetime-grants/grant',{userID},200,process.env.PERMITEXT_SYNC_GRANT_ADMIN_TOKEN);
 const account=(await post('/account/sign-in',{credential:{provider:'apple',providerUserID:'synthetic-reference-owner',email:'references@example.test',displayName:'Reference QA'}})).account;
 token=account.backendSessionToken;
 browserAccount={userID:account.appUserID,sessionToken:token,authProvider:'apple',displayName:'Reference QA',entitlement:account.entitlement};
 if(serve)await post('/sync/push',{batch:{user:{id:userID},mutations:[{project:{id:'reference-qa-record',clientID:'reference-qa',userID,
  name:'Reference QA',description:'Synthetic reference retrieval check.',address:'Synthetic test address',codeVersion:corpus.codeVersion,
  colorHex:'#334455',sortOrder:0,updatedAt:new Date().toISOString()}}]}});
 let conversation=(await post('/research/conversations/create',{...(serve?{projectID:'reference-qa'}:{}),analysisMode:'conversation_only',selections:[{sectionID:source.sectionID,selectedText:source.text}]},201)).conversation;
 const attached=JSON.stringify(conversation.sources);
 const input={conversationID:conversation.id,question:'Explain these rules.',requestID:'reference-first',researchEngine:'v2',analysisMode:'conversation_only',
  expectedRevision:conversation.revision,expectedEvidenceSetVersion:conversation.evidenceSetVersion || 1};
 conversation=(await post('/research/conversations/message',input)).conversation;
 const message=conversation.messages.at(-1),answer=message.answer;
 assert.equal(packets.length,2,'The Assistant reads the explicitly referenced section and answers.');
 assert.equal(JSON.stringify(conversation.sources),attached);
 assert.equal(answer.assistant,true);
 assert.equal(answer.verification.status,'unreviewed');
 assert(!answer.retrieval.webSupportSearched);
 assert.equal(answer.codeBasis.retrievalScope,'direct-section-reads');
 assert.deepEqual(answer.codeBasis.searchedCorpora.map(corpus=>corpus.codeVersion),[source.codeVersion]);
 assert.equal(packets[0].attachedPassages[0].text,source.text);
 const table=fetchedTable;
 assert.equal(table.edition,source.codeEdition);assert.equal(table.codeVersion,source.codeVersion);
 assert.equal(table.tables[0].grids.reduce((sum,grid)=>sum+grid.rows.length,0),18);
 for(const marker of 'abcdefghijk')assert(table.text.includes(marker+'. '),'Missing footnote '+marker);
 const record=(await post('/research/answers/get',{answerID:message.id})).answer,frozen=JSON.stringify(record);
 const snapshot=record.evidence.find(entry=>entry.sectionID===tableID);
 assert(snapshot);assert.equal(snapshot.passageText,table.text);
 assert.equal(snapshot.passageTextHash,createHash('sha256').update(table.text).digest('hex'));
 assert.equal(snapshot.sourceLibraryVersion,source.codeVersion);
 assert(answer.citations.some(citation=>String(citation.sectionID)===tableID));
 if(serve){
  await writeFile('/tmp/per-codes-reference-browser-test.json',JSON.stringify({url:base+loginPath,base,conversationID:conversation.id}));
  console.log('Reference QA browser server ready; synthetic account and offline provider only.');
  await new Promise(resolve=>process.once('SIGTERM',resolve));
 }else{
 await post('/research/conversations/message',input);assert.equal(packets.length,2,'Replay reuses the original immutable answer');
 conversation=(await post('/research/conversations/message',{...input,requestID:'reference-selected-only',
  expectedRevision:conversation.revision,question:'Using only the selected passage, explain the wording.'})).conversation;
 assert.equal(packets.length,3);assert.equal(packets[2].attachedPassages.length,1);
 assert(!conversation.messages.at(-1).answer.retrieval.webSupportSearched);
 assert.equal(JSON.stringify((await post('/research/answers/get',{answerID:message.id})).answer),frozen);
 conversation=(await post('/research/conversations/evidence',{conversationID:conversation.id,action:'remove',sourceID:conversation.sources[0].id,
  expectedRevision:conversation.revision,expectedEvidenceSetVersion:conversation.evidenceSetVersion})).conversation;
 conversation=(await post('/research/conversations/message',{...input,requestID:'reference-removed',question:'Using only the selected passage, is any evidence still attached?',
  expectedRevision:conversation.revision,expectedEvidenceSetVersion:conversation.evidenceSetVersion})).conversation;
 assert.equal(packets.length,4);
 assert.equal(packets.at(-1).attachedPassages.length,0,'Removed passages are absent from current attachments.');
 assert.equal(JSON.stringify((await post('/research/answers/get',{answerID:message.id})).answer),frozen);
 // A selection may start after its heading and mention another provision first.
 const selections=[
   {sectionID:'2137',selectedText:'number of occupants for whom means of egress facilities shall be provided shall be established by the largest number computed in accordance with Section 1004.1.3'},
   {sectionID:'2138',selectedText:'Cumulative occupant loads'}
 ];
 for(const question of [twoPassages,mixed]){
   const both=question===twoPassages;
   const thread=(await post('/research/conversations/create',{analysisMode:'conversation_only',
     selections:both?selections:selections.slice(0,1)},201)).conversation;
   const reply=(await post('/research/conversations/message',{...input,conversationID:thread.id,requestID:randomUUID(),
     expectedRevision:thread.revision,expectedEvidenceSetVersion:thread.evidenceSetVersion||1,question,
     ...(!both?{noteAttachments:[{id:'cedar',title:'Cedar field check',text:'Room Cedar, 12 chairs.'}]}:{})})).conversation.messages.at(-1).answer;
   assert.equal(reply.answerText,both?'1004.1 [S1], 1004.1.1 [S2]. Alias unavailable.':
     'Cedar, 12 chairs. Selected BC 1004.1 [S1]. It references 1004.1.3.');
   assert.deepEqual(reply.citations.map(c=>c.sectionNumber),both?['1004.1','1004.1.1']:['1004.1']);
 }
 console.log('Assistant reference HTTP passed: actual library read, correct edition and table grid, source hash, citations, replay, attachment removal and immutable history.');

 }
}finally{globalThis.fetch=nativeFetch;server?.closeAllConnections();if(server)await new Promise(resolve=>server.close(resolve));await rm(scratch,{recursive:true,force:true});}
