import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';
const source = await readFile(new URL('../public/app.js', import.meta.url), 'utf8');
const begin = source.indexOf('  let propertyLookupAddress = "";');
const end = source.indexOf('\n  nameInput.addEventListener', begin);
assert(begin > 0 && end > begin);
function lookupHarness({online=true}={}) {
  const pending = [];
  let current = true;
  const status={dataset:{},children:[],value:'',get textContent(){return this.value;},set textContent(value){this.value=value;this.children=[];},append(...nodes){this.children.push(...nodes);}};
  const c = vm.createContext({ identity: null, selectedFolderType: 'project', isEditing: false, autoSave: false,
    isCurrent: () => current,
    navigator:{onLine:online},document:{createElement:()=>({events:{},addEventListener(type,handler){this.events[type]=handler;}})},
    addressInput: { value: 'Sample address' }, propertyLookupStatus: status,
    activeAccount: () => ({ id: 'isolated' }),
    postResearch: () => new Promise((resolve, reject) => pending.push({resolve, reject})) });
  vm.runInContext(source.slice(begin,end) + '\nglobalThis.lookup = lookupPropertyContext;',c);
  return { c, pending, invalidate: () => { current = false; } };
}
{
  const {c,pending} = lookupHarness(); const p=c.lookup();
  assert.match(c.propertyLookupStatus.textContent,/Looking up/);
  pending[0].resolve({property:{structuredFacts:[{value:'R8A',status:'sourced'},{value:'Unavailable',status:'unknown'}],warnings:['Mapped-area facts were unavailable.'],normalizedAddress:'Normalized address'}});
  await p;
  assert.equal(c.propertyLookupStatus.dataset.state,'warning');
  assert.match(c.propertyLookupStatus.textContent,/Imported 1 existing-property facts from NYC Planning/);
  assert.match(c.propertyLookupStatus.textContent,/Mapped-area facts were unavailable/);
  assert.match(c.propertyLookupStatus.textContent,/tax-lot record uses Normalized address; your entered address was preserved/);
  assert.equal(c.addressInput.value,'Sample address','A tax-lot address cannot replace the entered building address');
}
{
  const {c,pending}=lookupHarness(); const old=c.lookup();
  c.addressInput.value='New address'; const next=c.lookup();
  pending[0].resolve({property:{structuredFacts:[{}],normalizedAddress:'Stale address'}}); await old;
  assert.equal(c.addressInput.value,'New address');
  pending[1].reject(new Error('Unavailable')); await next;
  assert.match(c.propertyLookupStatus.textContent,/could not finish.*manual facts are unchanged.*Try again/);
  const retry=c.propertyLookupStatus.children.find(node=>node?.textContent==='Try again');
  assert.ok(retry);retry.events.click();assert.equal(retry.disabled,true);
  pending[2].resolve({property:{structuredFacts:[{}],warnings:[]}});await c.lookup();
  assert.equal(c.propertyLookupStatus.dataset.state,'success');
}
{
  const {c,pending}=lookupHarness({online:false}),request=c.lookup();
  pending[0].reject(new Error('Offline'));await request;
  assert.match(c.propertyLookupStatus.textContent,/offline.*Reconnect.*manual facts are unchanged/);
  assert.equal(c.addressInput.value,'Sample address');
}
for (const outcome of ['success','failure']) {
  const {c,pending,invalidate}=lookupHarness(); const request=c.lookup();
  const before=c.propertyLookupStatus.textContent;
  invalidate();
  if(outcome==='success') pending[0].resolve({property:{structuredFacts:[{status:'sourced'}],normalizedAddress:'Stale account address'}});
  else pending[0].reject(new Error('Stale account failure'));
  assert.equal(await request,null);
  assert.equal(c.addressInput.value,'Sample address','A closed or replaced account context cannot publish lookup data');
  assert.equal(c.propertyLookupStatus.textContent,before,'A stale completion cannot replace current status');
}
