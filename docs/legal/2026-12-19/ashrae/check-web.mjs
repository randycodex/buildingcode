// Run from the isolated server root. No account, remote backend or live credentials.
import {createServer} from 'node:http';
import {readFile,writeFile} from 'node:fs/promises';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import assert from 'node:assert/strict';
const base=process.cwd();
const from=name=>import(pathToFileURL(resolve(base,name)));
for (const k of Object.keys(process.env)) if (/DATABASE|POSTGRES|STORAGE_URL|NEON|OPENAI|CLERK|VERCEL|API_KEY/.test(k)) delete process.env[k];
const dir=resolve(process.argv[2]);
if (process.argv.includes('--integrated')) {
  assert.equal(pathToFileURL(base+'/').href,new URL('../../../../permitext-sync-server/',import.meta.url).href);
} else assert.equal(base,resolve(dir,'work/permitext-sync-server'));
process.env.PERMITEXT_SYNC_DATA_PATH=resolve(dir,'qa.json');
process.env.NODE_ENV='test';
const localFetch=globalThis.fetch;
globalThis.fetch=()=>{throw Error('External requests disabled')};
const [{handleRequest},{immutableReportManifest},{prepareSavedEvidenceItems},{renderReportPDF},{renderReportDOCX}]=await Promise.all(
  ['app.mjs','report-contract.mjs','report-evidence.mjs','report-pdf.mjs','report-docx.mjs'].map(from));
const server=createServer(handleRequest);
await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
try {
 const get=async path=>{
   const response=await localFetch('http://127.0.0.1:'+server.address().port+path,{redirect:'error'});
   assert.equal(response.status,200,path);
   return response.json();
 };
 const {chapter}=await get('/code/chapters/32000013?bodyContract=2&include=body&bodyStart=0&bodyLimit=50');
 assert.equal(chapter.sections.length,32);
 const {chapter:catalog}=await get('/code/chapters/32000013?bodyContract=2');
 const stats=[];
 for(const [index,body] of chapter.sections.entries()){
   const section=catalog.sections[index];
   const ref=JSON.parse(await readFile('../NYC CC APP/permitext/Resources/CodeContent/authored/new-york-city/2025-specialty-codes/prepared/sections/'+section.id+'.json'));
   assert.equal(ref.sectionNumber,section.sectionNumber);
   assert.equal(body.id,section.id);
   assert.equal(body.blocks[0].html,ref.blocks[0].html);
   const {section:single}=await get('/code/sections/'+section.id);
   assert.equal(single.blocks[0].html,ref.blocks[0].html);
   const prepared=await prepareSavedEvidenceItems({selections:[{sectionID:String(section.id),codeVersion:chapter.codeVersion,notes:[]}],
     resolveSource:async()=>({section:{...section,codePrefix:'ECC',chapterNumber:'ASHRAE'},body,
       source:{canonicalEdition:chapter.codeVersion,editionLabel:'2025 NYC Energy Conservation Code',categoryLabel:'Energy Code'}})});
   const manifest=immutableReportManifest({id:'ashrae-test',project:{id:'test',name:'Reader verification'},draftID:'test',
     title:section.sectionNumber,reportDate:'2026-12-20',author:{userID:'test',displayName:'Local QA'},codeEdition:'2025 NYC ASHRAE',
     items:prepared.items,reportVersion:1,sourceVersions:{selections:prepared.sources}});
   const text=manifest.items.map(x=>x.passageText||'').join('');
   const links=Array.from(ref.blocks[0].html.matchAll(/href="([^"]+)"/g),m=>m[1]);
   for(const link of links)assert(text.replace(/\s/g,'').includes(link),section.sectionNumber+' '+link);
   const pdf=await renderReportPDF(manifest);
   const docx=await renderReportDOCX(manifest,new Map());
   await Promise.all([['pdf',pdf],['docx',docx],['txt',text]].map(([ext,data])=>writeFile(resolve(dir,section.id+'.'+ext),data)));
   stats.push({id:section.id,links:links.length,pdf:pdf.length,docx:docx.length});
 }
 console.log('Section and chapter data, PDF and DOCX:',stats.length,'sections',stats.reduce((a,s)=>a+s.links,0),'links');
} finally {server.closeAllConnections();server.close();}
