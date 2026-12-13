import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
const source=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
const begin=source.indexOf('function renderResearchNotebookHandoff(');
const code=source.slice(begin,source.indexOf('\nfunction renderResearchMessageCapture(',begin));
for (const project of [null, {id:'p',sharedRole:'viewer'}, {id:'p'}]) {
 const c=vm.createContext({
  document:{createElement:tag=>({tag,addEventListener(){}})},
  hasCapability:()=>true,researchAnswerHasVerificationRecovery:()=>false,
  workspacePrivatePresentationAllowed:()=>true,workspaceProject:()=>project,researchProjectID:p=>p?.id
 });
 vm.runInContext(code,c);
 const action=c.renderResearchNotebookHandoff({id:'conversation'},{id:'answer',answer:{}});
 assert.equal(action?.textContent,project && project.sharedRole !== 'viewer' ? 'Add answer and source' : undefined);
}
console.log('Assistant answers offer the Note handoff in writable Projects only.');
