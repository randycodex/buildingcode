import assert from 'node:assert/strict';
import {calculationDraftStore} from '../public/calculation-drafts.js';
const values = new Map();
const storage = {getItem: key => values.get(key) ?? null, setItem: (key,value) => values.set(key,value)};
const store = calculationDraftStore(storage, 'private-account-A:calculator-drafts:v1');
const context = JSON.stringify(['projectA','2152','2022','manual']);
let first = store.open(context, {area:'300',spaceName:'Meeting room'});
first = store.update(first, {...first.input,area:'600',spaceLocation:'interior'});
const reloaded = calculationDraftStore(storage,'private-account-A:calculator-drafts:v1');
assert.equal(reloaded.open(context).input.area,'600');
assert.equal(reloaded.open(context).input.spaceLocation,'interior','An explicitly stated location survives reload and entry-point changes.');
assert.equal(reloaded.open(context).id,first.id,'Reader and toolbar share the active manual calculation');
const stale = reloaded.open(context);
first = store.update(first,{...first.input,area:'900'});
assert.throws(()=>reloaded.update(stale,{area:'100'}),/changed in another view/);
assert.equal(store.open(context).input.area,'900');
first = store.markSaved(first,{id:'note1',title:'Meeting room'},'snapshot-input');
const second = store.create(context);
assert.notEqual(second.id,first.id);assert.equal(store.list(context).length,2);
assert.equal(store.list(context).find(r=>r.id===first.id).savedNote.id,'note1');
assert.equal(store.open(context,{},first.id).input.spaceName,'Meeting room');
for (const isolated of [['projectB','2152','2022','manual'],['projectA','2152','2014','manual'],['projectA','2152','2022','answer:one']]) {
 const record=store.open(JSON.stringify(isolated));assert.notEqual(record.id,first.id);assert.equal(record.input.area,undefined);
}
assert.equal(calculationDraftStore(storage,'private-account-B:calculator-drafts:v1').list(context).length,0);
values.set('broken','{bad');assert.throws(()=>calculationDraftStore(storage,'broken').open(context));assert.equal(values.get('broken'),'{bad');
const quota=calculationDraftStore({getItem:()=>null,setItem(){throw Error('Quota exceeded');}},'quota');assert.throws(()=>quota.open(context),/Quota/);
console.log('Calculation drafts: reload, shared entry points, named rooms, saved snapshots, new calculations, stale writes, project/edition/answer/account isolation and storage failures passed.');

const blankStore = calculationDraftStore(storage, 'blank-drafts');
const blank = blankStore.open(context);
assert.equal(blankStore.create(context).id, blank.id);
assert.equal(blankStore.create(context).id, blank.id);
assert.equal(blankStore.list(context).length, 1);
const editedBlank = blankStore.update(blank, {area: '450', factorMode: 'table'});
const newBlank = blankStore.create(context);
assert.notEqual(newBlank.id, editedBlank.id);
assert.equal(blankStore.list(context).find(item => item.id === editedBlank.id).input.area, '450');
const legacy = JSON.parse(values.get('blank-drafts'));
legacy.records.push({...newBlank, id:'legacy-empty'});
values.set('blank-drafts', JSON.stringify(legacy));
assert.equal(blankStore.list(context).length, 2, 'Legacy duplicate empty drafts are consolidated in Recents while all device records remain stored');
assert.equal(JSON.parse(values.get('blank-drafts')).records.length, 3);
console.log('Blank calculation reuse passed, including meaningful inputs and legacy duplicate drafts.');

const synced = calculationDraftStore(storage, 'shared-calculator');
const cedar = synced.open(context, {area:'450',spaceName:'Cedar'});
synced.acknowledge(cedar, {...cedar,version:1});
const withNote = {...cedar, input:{spaceName:'Cedar',area:'450'}, version:2,
  savedNote:{id:'phone', title:'Saved from iPhone'}, savedFingerprint:'phone-snapshot'};
synced.merge('projectA', [withNote]);
const refreshed = synced.update(cedar, cedar.input);
assert.equal(refreshed.savedNote.id,'phone');
assert.equal(synced.pending('projectA').length,0,'A delayed repaint must not stage a new change.');
const edited = synced.update(cedar, {...cedar.input,area:'500'});
assert.equal(edited.savedFingerprint,'phone-snapshot');
assert.equal(edited.input.area,'500');
assert.throws(()=>synced.update(cedar, {...cedar.input,area:'400'}),/changed in another view/);
assert.equal(synced.get(cedar.id).input.area,'500');
