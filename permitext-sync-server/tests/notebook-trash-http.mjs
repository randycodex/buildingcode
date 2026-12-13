import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {applyNotebookCardMutation} from '../notebook-persistence.mjs';
import {planNotebookTrashMutation} from '../notebook-trash.mjs';
const temporary=await mkdtemp(join(tmpdir(),'permitext-notebook-trash-'));
Object.assign(process.env,{NODE_ENV:'test',VERCEL:'',VERCEL_ENV:'',PERMITEXT_TEST_RESEARCH_MOCK:'1',
  PERMITEXT_SYNC_DATA_PATH:join(temporary,'sync.json'),PERMITEXT_LOCAL_PRIVATE_ASSET_PATH:join(temporary,'assets'),
  PERMITEXT_SYNC_GRANT_ADMIN_TOKEN:'synthetic-trash-grant'});
for(const key of ['OPENAI_API_KEY','DATABASE_URL','PERMITEXT_SYNC_DATABASE_URL','POSTGRES_URL','NEON_DATABASE_URL','STORAGE_URL','BLOB_READ_WRITE_TOKEN','VERCEL_OIDC_TOKEN','BLOB_STORE_ID'])delete process.env[key];
const pg = process.env.PERMITEXT_TEST_TRASH_POSTGRES === '1'
  ? await (await import('./research-v2-local-postgres.mjs')).startResearchV2Postgres() : null;
let captured = [];
if (pg) {
  process.env.PERMITEXT_SYNC_DATABASE_URL = pg.connectionString;
  const {neonConfig} = await import('@neondatabase/serverless');
  const local = neonConfig.fetchFunction;
  neonConfig.fetchFunction = async (...args) => {
    const response = await local(...args);
    captured.push({bytes:(await response.clone().arrayBuffer()).byteLength});
    return response;
  };
}
const {handleRequest,createFileStoreAdapter}=await import('../app.mjs');
const server=createServer(handleRequest);await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
const base=`http://127.0.0.1:${server.address().port}`,originalFetch=globalThis.fetch;
globalThis.fetch=(url,options)=>{assert.equal(new URL(url).origin,base,'No external/provider requests.');return originalFetch(url,options);};
let userID,token;
const post=async(path,body={},bearer=token)=>{const response=await fetch(base+path,{method:'POST',headers:{'content-type':'application/json',...(bearer?{authorization:`Bearer ${bearer}`}:{})},body:JSON.stringify({auth:{accountUserID:userID},...body})});return {status:response.status,body:await response.json()};};
try{
  const signed=await post('/account/sign-in',{credential:{provider:'apple',providerUserID:'synthetic-trash-owner'}});
  assert.equal(signed.status,200);userID=signed.body.account.appUserID;token=signed.body.account.backendSessionToken;
  assert.equal((await post('/admin/lifetime-grants/grant',{userID},process.env.PERMITEXT_SYNC_GRANT_ADMIN_TOKEN)).status,200);
  const projectID='synthetic-trash-project';
  assert.equal((await post('/sync/push',{batch:{user:{id:userID},mutations:[{project:{id:'project',clientID:projectID,userID,name:'Trash fixture',codeVersion:'nyc-2022',updatedAt:new Date().toISOString()}}]}})).status,200);
  const document={schema:'permitext-notebook-card',schemaVersion:2,format:'blocknote-json',document:[{type:'paragraph',content:[{type:'text',text:'Keep the full Note and its formatting.',styles:{bold:true,backgroundColor:'yellow'}}]}]};
  const save=async title=>{const result=await post('/notebook/cards/save',{projectID,expectedVersion:0,clientMutationID:title.replaceAll(" ","-"),cardType:'finding',title,document,evidenceLinks:[]});assert.equal(result.status,201,JSON.stringify(result));return result.body.card;};
  const a=await save('Disposable Note A'),b=await save('Untouched Note B');
  const measured = async (name, callback) => {
    captured = [];
    const result = await callback();
    assert.equal(result.status,200,JSON.stringify(result.body).slice(0,180));
    const bytes=captured.reduce((total,row)=>total+row.bytes,0);
    console.log(name, {calls:captured.length,bytes});

    assert.ok(bytes<65000, name+' must not fetch unrelated large records');
    return result.body;
  };
  if (pg) {
    await pg.sql`INSERT INTO permitext_projects (record_id,user_id,code_version,mutation)
      SELECT 'noise-'||i,${userID},'nyc-2022',jsonb_build_object('project',jsonb_build_object(
        'id','noise-'||i,'clientID','noise-'||i,'name','test','context',repeat('x',6000)))
      FROM generate_series(1,66) i`;
    await pg.sql`INSERT INTO permitext_foundation_artifacts(id,user_id,artifact_type,envelope,payload)
      VALUES ('big',${userID},'reportManifest','{"id":"big","type":"reportManifest"}',
        jsonb_build_object('unrelated',repeat('z',1000000)))`;
    const version = await measured('version',()=>post('/notebook/cards/get',{projectID,cardID:a.id,versionOnly:true}));
    assert.deepEqual(version,{version:a.version,archivedAt:null});
    assert.equal((await post('/notebook/cards/get',{projectID:'noise-1',cardID:a.id,versionOnly:true})).status,404);
    const urls = await measured('urls',()=>post('/projects/urls',{}));
    assert.ok(urls.projects.some(row=>row.projectID===projectID));
    assert.ok(captured.length < 20,'No per-project ownership loop');
    const hub=await measured('dashboard',()=>post('/projects/hub/bootstrap',{projectID}));
    assert.deepEqual(hub.notebook.cards.map(c=>c.id).sort(),[a.id,b.id].sort());
    assert.deepEqual(hub.reports.reports,[]);
    assert.equal(hub.foundation.projects.length,1);
    const check=await measured('checkpoint',()=>post('/projects/artifacts/checkpoint',{projectIDs:[projectID,'noise-1']}));
    assert.equal(check.projects.length,2);
  }
  const trash=async(action='list',id,confirmation,identity=userID,bearer=token)=>post('/content/trash',{auth:{accountUserID:identity},action,id,confirmation},bearer);
  assert.equal((await post('/notebook/cards/delete',{projectID,cardID:a.id,expectedVersion:99,recoverable:true})).status,409);
  assert.equal((await trash()).body.entries.length,0,'A rejected delete cannot create Trash.');
  assert.equal((await post('/notebook/cards/delete',{projectID,cardID:a.id,expectedVersion:a.version,recoverable:true})).status,200);
  if (pg) {
    await measured('trash',()=>trash());
    assert.equal((await post('/notebook/cards/get',{projectID,cardID:a.id,versionOnly:true})).status,404);
  }
  let entries=(await trash()).body.entries;assert.equal(entries.length,1);let id=entries[0].id;
  assert.match(entries[0].title,/Disposable Note A/);
  assert.deepEqual(entries[0].kinds,['notebookCard']);
  assert.deepEqual(entries[0].projectIDs,[projectID]);
  assert.equal((await post('/notebook/cards/get',{projectID,cardID:a.id})).status,404);
  assert.deepEqual((await post('/notebook/cards/list',{projectID})).body.cards.map(card=>card.id),[b.id]);
  const inspected=await trash('inspect',id);assert.equal(inspected.status,200);assert.equal(inspected.body.entry.items[0].kind,'notebookCard');
  assert.match(inspected.body.entry.items[0].excerpt,/Keep the full Note/);
  assert(!('records' in inspected.body.entry));assert(!('userID' in inspected.body.entry.items[0]));
  const other=await post('/account/sign-in',{credential:{provider:'apple',providerUserID:'synthetic-trash-foreign'}});
  assert.equal((await trash('inspect',id,undefined,other.body.account.appUserID,other.body.account.backendSessionToken)).status,409);
  assert.equal((await trash('restore',id,undefined,other.body.account.appUserID,other.body.account.backendSessionToken)).status,409);
  const adapter=pg ? {async read() {
    return {foundationArtifactsByUserID:{[userID]:await pg.sql`SELECT envelope,payload FROM permitext_foundation_artifacts WHERE user_id=${userID} AND id=${a.id}`},
      projectLinksByUserID:{[userID]:(await pg.sql`SELECT link FROM permitext_project_links WHERE user_id=${userID}`).map(r=>r.link)}};
  }} : createFileStoreAdapter();let stored=await adapter.read();
  const tombstone=stored.foundationArtifactsByUserID[userID].find(item=>item.envelope.id===a.id);
  assert.throws(()=>applyNotebookCardMutation(structuredClone(stored),userID,{artifact:{...tombstone,envelope:{...tombstone.envelope,deletedAt:null,version:tombstone.envelope.version+1}},expectedVersion:tombstone.envelope.version}),/changed/,'Ordinary saves cannot resurrect a deleted Note.');
  const restored=await trash('restore',id);assert.equal(restored.status,200,JSON.stringify(restored));assert.equal(restored.body.restoredCount,1);assert.equal(restored.body.entries.length,0);
  const get=await post('/notebook/cards/get',{projectID,cardID:a.id});assert.equal(get.status,200);assert.deepEqual(get.body.card.document,a.document);assert.equal(get.body.card.id,a.id);assert(!('_notebookTrash' in get.body.card));
  assert.equal((await trash('restore',id)).status,409,'A stale Trash entry cannot overwrite a restored Note.');
  const keep=await post('/notebook/cards/get',{projectID,cardID:b.id});assert.equal(keep.body.card.version,b.version);assert.deepEqual(keep.body.card.document,b.document);
  assert.equal((await post('/notebook/cards/delete',{projectID,cardID:a.id,expectedVersion:get.body.card.version,recoverable:true})).status,200);
  id=(await trash()).body.entries[0].id;
  assert.equal((await trash('purge',id)).status,400,'Permanent removal requires the existing DELETE confirmation.');
  const purged=await trash('purge',id,'DELETE');assert.equal(purged.status,200);assert.equal(purged.body.entries.length,0);
  stored=await adapter.read();const purgedNote=stored.foundationArtifactsByUserID[userID].find(item=>item.envelope.id===a.id);
  assert(purgedNote.envelope.deletedAt);assert.equal(purgedNote.payload.plainText,'');assert.deepEqual(purgedNote.payload.document.document,[]);
  assert.equal((await trash('restore',id)).status,409);
  const c=await save('Disposable Note C');await post('/notebook/cards/delete',{projectID,cardID:c.id,expectedVersion:c.version,recoverable:true});
  assert.equal((await trash('empty')).status,400);assert.equal((await trash('empty',undefined,'DELETE')).body.entries.length,0);
  assert.equal((await post('/notebook/cards/get',{projectID,cardID:b.id})).body.card.version,b.version);
  const withImage=structuredClone(tombstone);withImage.payload.imageAssets=['retained-image'];
  assert.deepEqual(planNotebookTrashMutation(withImage,stored.projectLinksByUserID[userID].filter(link=>link.targetID===a.id).map(link=>({...link,version:2,deletedAt:withImage.envelope.deletedAt})),'restore').artifact.payload.imageAssets,['retained-image']);
  console.log('Notebook Trash HTTP passed: recoverable delete, full styled document/identity/link restore, owner isolation, stale-generation rejection, retained unrelated Notes, guarded purge/empty and image-reference preservation.');
}finally{globalThis.fetch=originalFetch;server.closeAllConnections();await new Promise(resolve=>server.close(resolve));if(pg) await pg.close();await rm(temporary,{recursive:true,force:true});}
