import {assistantFixtureResponse, currentConversationVersion, enableAssistantFixture} from './assistant-passage-provider-fixture.mjs';
// Offline provider doubles exercise delivery, durable provenance and rejection.
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { randomUUID } from "node:crypto";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
const scratch = await mkdtemp(join(tmpdir(), "permitext-decision-fact-http-"));
for (const name of Object.keys(process.env)) if (/^(PERMITEXT_|OPENAI_|VERCEL|DATABASE_URL$|STORAGE_URL$|POSTGRES_URL$|NEON_DATABASE_URL$)/.test(name)) delete process.env[name];
enableAssistantFixture(scratch);
Object.assign(process.env, {
  PERMITEXT_SYNC_DATA_PATH: join(scratch, "store.json"),
  PERMITEXT_LOCAL_PRIVATE_ASSET_PATH: join(scratch, "assets"),
  PERMITEXT_ALLOW_WEB_BROWSER_SIGN_IN: "1",
  PERMITEXT_SYNC_GRANT_ADMIN_TOKEN: randomUUID(),
});
const nativeFetch = globalThis.fetch;
const calls=[];
const passage='The slope of other pedestrian ramps shall not be steeper than one unit vertical in eight units horizontal (12.5-percent slope).';
const question='What does our unprovided lender rider require? Use only the selected passage.';
const responseText='The lender rider is not included in this conversation. The selected passage does not establish what that rider requires.';
globalThis.fetch=async(url,options)=>assistantFixtureResponse(url,options,(packet,body)=>{
 calls.push(packet);
 assert(!body.instructions.includes(passage));
 assert.equal(packet.attachedPassages.length,1);
 assert.equal(packet.attachedPassages[0].text,passage);
 assert.equal(packet.projectContext,null);
 assert.doesNotMatch(JSON.stringify(body),/SECRET_UNSELECTED/);
 return responseText;
});
let server;
try {
 const {handleRequest,createFileStoreAdapter}=await import('../app.mjs');
 const {immutableResearchAnswer}=await import('../project-foundation-contract.mjs');
 server=createServer(handleRequest);await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 const request=async(path,body,token)=>{const res=await nativeFetch(`http://127.0.0.1:${server.address().port}${path}`,{method:'POST',headers:{'content-type':'application/json',...(token?{authorization:`Bearer ${token}`}:{})},body:JSON.stringify(body)});return{status:res.status,body:await res.json()};};
 const signed=await request('/account/sign-in',{credential:{provider:'web',providerUserID:randomUUID(),displayName:'Offline scoped material test'}});
 const account=signed.body.account,token=account.backendSessionToken,auth={accountUserID:account.appUserID};
 await request('/admin/lifetime-grants/grant',{userID:account.appUserID},process.env.PERMITEXT_SYNC_GRANT_ADMIN_TOKEN);
 let conversation=(await request('/research/conversations/create',{auth,analysisMode:'conversation_only'},token)).body.conversation;
 const retired=await request('/research/conversations/material',{auth,conversationID:conversation.id,action:'update',
   includeProjectContext:true,factIDs:['old-fact'],noteIDs:['old-note'],comment:'SECRET_UNSELECTED_COMMENT'},token);
 assert.equal(retired.status,410);assert.equal(calls.length,0);
 const adapter=createFileStoreAdapter();
 const raw=(await adapter.read()).researchConversationsByUserID[account.appUserID].find(item=>item.id===conversation.id);
 raw.assistantScope={...raw.assistantScope,includeProjectContext:true,projectContext:{address:'SECRET_UNSELECTED_ADDRESS'},
   facts:[{id:'old-fact',text:'SECRET_UNSELECTED_FACT'}],materials:[{id:'old-note',kind:'note',text:'SECRET_UNSELECTED_NOTE'}]};
 await adapter.saveResearchConversation(account.appUserID,raw,raw.revision);
 const sourceAdded=await request('/research/conversations/evidence',{auth,conversationID:conversation.id,sectionID:'41009495',selectedText:passage},token);
 assert.equal(sourceAdded.status,200,JSON.stringify(sourceAdded.body));assert.equal(calls.length,0);
 const result=await request('/research/conversations/message',{auth,conversationID:conversation.id,question,...currentConversationVersion(sourceAdded.body.conversation),requestID:randomUUID()},token);
 assert.equal(result.status,200,JSON.stringify(result.body));
 const answer=result.body.conversation.messages.at(-1).answer;
 assert.equal(answer.answerText,responseText);assert.deepEqual(answer.citations,[]);assert.equal(answer.verification.status,"unreviewed");
 assert.equal(calls.length,1);
 const stored=await createFileStoreAdapter().read();const record=stored.researchAnswersByUserID[account.appUserID][0];
 assert.equal(record.evidence.length,1);assert.equal(record.evidence[0].passageText,passage);
 assert.equal(record.assistantScopeSnapshot.inputMode,'reader_passages');
 assert.deepEqual(record.assistantScopeSnapshot.materials,[]);assert.deepEqual(record.assistantScopeSnapshot.facts,[]);
 assert.equal(record.assistantScopeSnapshot.projectContext,null);
 assert.doesNotThrow(()=>immutableResearchAnswer(record));
 assert.equal(answer.assistant,true);
 assert.deepEqual(stored.researchConversationsByUserID[account.appUserID].find(item=>item.id===conversation.id).assistantScope,raw.assistantScope);
 console.log('Reader-only provider-double checks passed: exact passage delivery, legacy material excluded, unreviewed response and immutable provenance retained.');
}finally{globalThis.fetch=nativeFetch;if(server){server.closeAllConnections();await new Promise(resolve=>server.close(resolve));}await rm(scratch,{recursive:true,force:true});}
