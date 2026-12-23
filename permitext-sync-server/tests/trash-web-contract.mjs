import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import * as identity from '../public/sync-identity.js';
const source=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
const between=(a,b)=>source.slice(source.indexOf(a),source.indexOf(b,source.indexOf(a)));
const preflightSource=between('async function prepareRecoverableDeletion()', 'function attachSettingsTrash(');
async function preflight(state, post=async()=>({entries:[]})) {
 const values={state,requirePrivateWorkspaceWritable(){},captureAccountRequest(){return 'owner';},activeAccount(){return {userID:'owner'};},flushSyncOutbox:async()=>{},requireCurrentAccountRequest(){},loadSyncedContent:async()=>{},postResearch:post};
 return new Function(...Object.keys(values),preflightSource+';return prepareRecoverableDeletion();')(...Object.values(values));
}
await assert.rejects(preflight({syncOutbox:[{accountUserID:'owner'}]}),/Finish syncing/);
await assert.rejects(preflight({syncConflicts:[{accountUserID:'owner'}]}),/resolve sync conflicts/);
await assert.rejects(preflight({},async()=>{throw new Error('Recovery service unavailable')}),/unavailable/);
await preflight({syncOutbox:[{accountUserID:'other'}]});
const notesSource=between('async function clearSettingsWorkspaceContent(', 'async function performSettingsClearAction(');
const project={id:'workspace-a'};
const note={sectionID:545,codeVersion:identity.defaultSyncCodeVersion,noteBody:'Keep tags',tags:['Keep']};
const requestsForClear=[];
let chosenProject=project;
const values={requirePrivateWorkspaceWritable(){},workspaceProject:()=>chosenProject,
 settingsSavedContentForSummary:()=>({notes:[{item:note}],passages:[]}),
 deleteSavedEvidenceBatch:async(...args)=>{requestsForClear.push(args);return 1;}};
const clearNotes=new Function(...Object.keys(values),notesSource+';return clearSettingsNotes();');
assert.equal(await clearNotes(...Object.values(values)),1);
assert.equal(requestsForClear[0][1],project);
assert.equal(requestsForClear[0][3].scope,'notes');
assert.deepEqual(requestsForClear[0][0],[note]);
chosenProject=null;
await assert.rejects(clearNotes(...Object.values(values)),/Choose a workspace/);
assert.equal(requestsForClear.length,1,'A missing workspace cannot send an account-wide clear.');
console.log('Web Trash preflight and workspace-only note cleanup passed.');

// Exercise the rendered row actions with synthetic recovery copies and no backend.
class Element {
 constructor(tag='div'){this.tagName=tag;this.children=[];this.events={};this.className='';this.value='';this.disabled=false;this.textContent='';this.dataset={};}
 classList={add:name=>{this.className+=` ${name}`;},contains:name=>this.className.split(' ').includes(name)};
 setAttribute(name,value){(this.attributes ||= {})[name]=value;}
 getAttribute(name){return this.attributes?.[name] ?? null;}
 append(...nodes){for(const node of nodes){node.parent=this;this.children.push(node);}}
 replaceChildren(...nodes){this.children=[];this.append(...nodes);}
 addEventListener(name,handler){this.events[name]=handler;}
 fire(name){if(!this.disabled)return this.events[name]?.();}
 focus(){}
 remove(){this.parent.children=this.parent.children.filter(node=>node!==this);}
 querySelector(selector){return this.querySelectorAll(selector)[0]||null;}
 querySelectorAll(selector){return this.children.flatMap(node=>[
  ...(selector.split(',').some(part=>part.trim().startsWith('.')?node.className.split(' ').includes(part.trim().slice(1)):node.tagName===part.trim())?[node]:[]),
  ...node.querySelectorAll(selector)
 ]);}
}
const nodes=Object.fromEntries(['settings-trash','settings-trash-list','settings-trash-status','settings-trash-toolbar'].map(name=>[`.${name}`,new Element()]));
let contentRefreshes=0;
const panel={querySelector:selector=>nodes[selector],__refreshSettingsContent:()=>{contentRefreshes++;}};
const entries=[{id:'copy-one',title:'Synthetic note',expiresAt:'2026-11-01T12:00:00Z'},{id:'copy-two',title:'Synthetic evidence',expiresAt:'2026-11-02T12:00:00Z'}];
nodes['.settings-trash'].open=true;
const requests=[];let current=true,preflights=0,refreshes=0,failNextRequest=false,holdInspection=false,finishInspection,mutateEntries=false,failOnID,holdList=false,finishList;
let chosenWorkspace={id:'project-one'};
const trashValues={workspaceProject:()=>chosenWorkspace,activeAccount:()=>({userID:'owner'}),syncProjectIdentity:identity.syncProjectIdentity,document:{createElement:tag=>new Element(tag)},captureAccountRequest:()=> 'owner',isCurrentAccountRequest:()=>current,
 stripLeadingSectionNumber:value=>value,
 prepareRecoverableDeletion:async()=>{preflights++;},requireCurrentAccountRequest(){assert(current);},
 postResearch:async(path,body)=>{
  requests.push({path,...body});
  if(holdList&&body.action==='list')return new Promise(resolve=>{finishList=resolve;});
  if(holdInspection&&body.action==='inspect')return new Promise(resolve=>{finishInspection=resolve;});
  if(failNextRequest||body.id===failOnID&&failOnID){failNextRequest=false;failOnID=undefined;throw Error('Synthetic retry failure');}
  if(mutateEntries&&['restore','purge'].includes(body.action)){const index=entries.findIndex(entry=>entry.id===body.id);if(index>=0)entries.splice(index,1);}
  return {entries,entry:{id:body.id,items:[{kind:'savedItem',codeLabel:'Building Code',editionLabel:'2022',sectionNumber:'1020.2',title:'Width and capacity.',excerpt:'Synthetic preserved passage <script>plain text</script>'}]}};
 },
 loadSyncedContent:async()=>{},refreshWorkspaceAfterSettingsClear:async()=>{refreshes++;},settingsPanelScrollTop:()=>0,track:{scrollLeft:0},openTrashAfterSettingsDeletion:false};
new Function(...Object.keys(trashValues),'panel',between('function attachSettingsTrash(', 'async function clearSettingsBookmarks(')+';attachSettingsTrash(panel);')(...Object.values(trashValues),panel);
await panel.__refreshSettingsTrash();
assert.equal(contentRefreshes,1,'Reading Trash refreshes the open Saved Content counters.');
const list=nodes['.settings-trash-list'],row=list.children[0],actions=row.querySelector('.settings-trash-actions');
assert.deepEqual(actions.children.map(button=>button.textContent),['Restore']);
assert.match(row.querySelector('p').textContent,/^Less than a day left/);
assert.equal(nodes['.settings-trash-status'].textContent,'','Routine guidance does not take up a row above populated Trash.');
const title=row.querySelector('.settings-trash-title'),contents=row.querySelector('.settings-trash-contents');
assert.equal(contents.hidden,true);
await title.fire('click');
assert.equal(contents.hidden,false);
assert.equal(title.getAttribute('aria-expanded'),'true');
assert.equal(contents.querySelector('ol').children.length,1,'Deleted contents use an ordered list.');
assert.deepEqual(requests.at(-1),{path:'/content/trash',action:'inspect',id:'copy-one',projectID:'project-one'});
assert.equal(contents.querySelector('strong').textContent,'§ 1020.2 · Width and capacity.');
assert.match(contents.querySelector('.settings-trash-item-meta').textContent,/Building Code · 2022/);
assert.match(contents.querySelector('.settings-trash-item-excerpt').textContent,/<script>plain text<\/script>/,'Excerpts render as literal text.');
const afterInspect=requests.length;
await title.fire('click');await title.fire('click');
assert.equal(requests.length,afterInspect,'Reopening a loaded entry uses its read-only details.');
await title.fire('click');
assert.equal(list.querySelectorAll('button').some(button=>['Delete Permanently','Empty Trash…','Delete Selected'].includes(button.textContent)),false,'Default Trash offers Restore and inspection, with no competing permanent-deletion shortcuts.');
await list.children[1].querySelector('.settings-trash-actions').children[0].fire('click');
assert.equal(requests.at(-1).action,'restore');assert.equal(requests.at(-1).id,'copy-two');assert.equal(refreshes,1);
assert.equal(preflights,1);
const secondTitle=list.children[1].querySelector('.settings-trash-title');
failNextRequest=true;await secondTitle.fire('click');
const secondContents=list.children[1].querySelector('.settings-trash-contents');
assert.match(secondContents.querySelector('p').textContent,/Synthetic retry failure/);
await secondContents.querySelector('button').fire('click');
assert.equal(secondContents.querySelector('strong').textContent,'§ 1020.2 · Width and capacity.');
current=false;const requestCount=requests.length;
await secondTitle.fire('click');
assert.equal(secondTitle.getAttribute('aria-expanded'),'true','A stale Account cannot reveal different recovery contents.');
await list.children[0].querySelector('.settings-trash-actions').children[0].fire('click');
assert.equal(requests.length,requestCount,'A stale Account view cannot mutate recovery copies.');
current=true;await panel.__refreshSettingsTrash();
assert.equal(list.children[1].querySelector('.settings-trash-title'),secondTitle,'Refreshing retains the mounted row and its inspected contents.');
entries[0]={...entries[0],title:'Fresh recovery copy'};
await panel.__refreshSettingsTrash();
entries[0]={...entries[0],description:'Project · 2 passage links'};
await panel.__refreshSettingsTrash();
assert.match(list.children[0].querySelector('p').textContent,/^Project · 2 passage links · Less than a day left/,'Included link counts stay beside expiry with the project type.');
holdInspection=true;
const staleContents=list.children[0].querySelector('.settings-trash-contents');
const pendingInspection=list.children[0].querySelector('.settings-trash-title').fire('click');
current=false;finishInspection({entry:{id:'copy-one',items:[{kind:'annotation',excerpt:'Previous account only'}]}});
await pendingInspection;
assert.equal(staleContents.querySelector('ol'),null,'An inspection completed after switching accounts cannot render private content.');
console.log('Compact Trash passed: Restore-only rows, exact copy identity, inspection, retained contents and account fencing.');

current=true;holdInspection=false;
await panel.__refreshSettingsTrash();
const selection=nodes['.settings-trash-toolbar'].querySelector('.settings-trash-select');
const findButton=(root,text)=>root.querySelectorAll('button').find(button=>button.textContent===text);
const beforeSelection=requests.length;
selection.fire('click');
assert.equal(selection.textContent,'Done');
assert.equal(selection.getAttribute('aria-pressed'),'true');
assert.equal(list.querySelectorAll('.settings-trash-checkbox').length,2);
assert.equal(requests.length,beforeSelection,'Selecting copies does not refetch or mutate Trash.');
let form,bulk=list.querySelector('.settings-trash-bulk-actions');
assert.equal(findButton(bulk,'Restore Selected').disabled,true);
const firstCheck=list.querySelector('.settings-trash-checkbox');
firstCheck.checked=true;firstCheck.fire('change');
assert.equal(findButton(bulk,'Restore Selected').disabled,false);
findButton(bulk,'Delete Selected').fire('click');
assert.match(bulk.querySelector('.settings-trash-confirm').querySelector('p').textContent,/1 selected Trash entry and its included items/);
assert.equal(bulk.querySelector('.settings-trash-confirm-button').disabled,true);
firstCheck.checked=false;firstCheck.fire('change');
assert.equal(bulk.querySelector('.settings-trash-confirm'),null,'Changing the selection cancels its pending permanent-deletion form.');
assert.equal(requests.length,beforeSelection);
findButton(list,'Select All').fire('click');
assert(list.querySelectorAll('.settings-trash-checkbox').every(input=>input.checked));
findButton(bulk,'Delete Selected').fire('click');
form=bulk.querySelector('.settings-trash-confirm');
const input=form.querySelector('input'),confirm=form.querySelector('.settings-trash-confirm-button');
input.value='delete';input.fire('input');assert.equal(confirm.disabled,true);
const beforeFailedRead=requests.length;
failNextRequest=true;await panel.__refreshSettingsTrash();
assert.equal(confirm.disabled,true,'Failed reads do not enable an unconfirmed permanent deletion.');
assert.equal(findButton(bulk,'Delete Selected').disabled,false,'A failed read leaves the selected deletion action retryable.');
form.querySelectorAll('button')[1].fire('click');
assert.equal(bulk.querySelector('.settings-trash-confirm'),null);
assert.equal(requests.length,beforeFailedRead+1,'Cancel does not submit a deletion.');
findButton(bulk,'Delete Selected').fire('click');form=bulk.querySelector('.settings-trash-confirm');
form.querySelector('input').value='DELETE';form.querySelector('input').fire('input');
await form.querySelector('.settings-trash-confirm-button').fire('click');
assert.deepEqual(requests.slice(-2).map(request=>[request.action,request.id,request.confirmation]),[['purge','copy-one','DELETE'],['purge','copy-two','DELETE']]);
assert.equal(selection.textContent,'Select','Successful selected-copy removal exits selection mode.');
assert.equal(list.querySelectorAll('.settings-trash-checkbox').length,0);

selection.fire('click');findButton(list,'Select All').fire('click');
mutateEntries=true;failOnID='copy-two';
await findButton(list,'Restore Selected').fire('click');
assert.match(nodes['.settings-trash-status'].textContent,/Synthetic retry failure/);
assert.equal(selection.textContent,'Done','An incomplete restore keeps the remaining selection available.');
assert.equal(list.querySelectorAll('.settings-trash-checkbox').length,1,'A restored copy cannot remain selected after a partial failure.');
assert.equal(list.querySelector('.settings-trash-checkbox').dataset.entryId,'copy-two');
assert.equal(findButton(list,'Restore Selected').disabled,false);
await findButton(list,'Restore Selected').fire('click');
assert.equal(requests.at(-1).id,'copy-two','Retry restores only the remaining selected copy.');
assert.equal(entries.length,0);
assert.equal(selection.textContent,'Select');
assert.equal(selection.disabled,true,'Empty Trash has no selectable copies.');
console.log('Trash selection passed: Select/Done, exact selected IDs, typed bulk purge, cancellation, partial restore recovery and empty state.');

nodes['.settings-trash'].open=false;
const closedRequests=requests.length;
await panel.__refreshSettingsTrash();
assert.equal(requests.length,closedRequests,'Automatic updates do not fetch a collapsed Trash section.');
nodes['.settings-trash'].open=true;
const beforeAutomatic=requests.length;
holdList=true;
const loading=panel.__refreshSettingsTrash();
panel.__refreshSettingsTrash();panel.__refreshSettingsTrash();
entries.push({id:'remote-copy',title:'Copy added by another client',expiresAt:'2026-11-02T12:00:00Z'});
holdList=false;finishList({entries:[]});
await loading;
await new Promise(resolve=>setImmediate(resolve));
assert.equal(requests.length-beforeAutomatic,2,'Concurrent update signals coalesce into one follow-up read.');
assert.equal(list.querySelector('.settings-trash-title').textContent,'Copy added by another client','A change received during an in-flight read appears without a Refresh button.');
assert.equal(selection.disabled,false);
console.log('Automatic Trash updates passed: collapsed guard, coalesced reads, and changes arriving during an in-flight request.');

// An old workspace response cannot leak into the newly selected workspace.
holdList=true;
const obsolete=panel.__refreshSettingsTrash();
const oldRowRestore=findButton(list,'Restore');
chosenWorkspace={id:'project-two'};
panel.__refreshSettingsTrash();
assert.equal(list.children.length,0,'Changing workspace clears the previous recovery rows immediately.');
const beforeObsoleteClick=requests.length;
await oldRowRestore.fire('click');
assert.equal(requests.length,beforeObsoleteClick,'A detached action cannot restore into a newly selected workspace.');
holdList=false; finishList({entries:[{id:'old-workspace',title:'Private old workspace',expiresAt:'2026-11-02'}]});
await obsolete; await new Promise(resolve=>setImmediate(resolve));
assert.equal(requests.at(-1).projectID,'project-two');
assert(!list.querySelectorAll('.settings-trash-title').some(node=>node.textContent==='Private old workspace'));
chosenWorkspace=null;
const beforeNoWorkspace=requests.length;
await panel.__refreshSettingsTrash();
assert.equal(requests.length,beforeNoWorkspace,'No workspace never falls back to account-wide Trash.');
assert.equal(list.children.length,0);
console.log('Workspace Trash fencing passed: late responses, detached actions and no-workspace guard.');

// The production controls start account-wide. Type changes reuse the same response.
const scope = nodes[".trash-scope"] = new Element("select");
scope.options = [{},{}]; scope.value = "all";
const type = nodes[".trash-kind"] = new Element("select");
const reset = nodes[".trash-reset"] = new Element("button");
chosenWorkspace={id:"project-one"};
const recoveryRows=[{id:"workspace",title:"Office",kinds:["project"],containsWorkspaces:true},
  {id:"note",title:"Shared note",kinds:["notebookCard"],projectIDs:["one","two"]},
  {id:"passage",title:"Evidence",kinds:["savedItem","projectSection"]}].map(row=>({...row,expiresAt:"2026-12-31"}));
const catalogCalls=[];
const catalogValues={...trashValues,currentContentSummary:()=>({projects:[]}),postResearch:async(path,body)=>{
  catalogCalls.push(body);return {entries:body.projectID ? [] : recoveryRows};
}};
new Function(...Object.keys(catalogValues),'panel',between('function attachSettingsTrash(', 'async function clearSettingsBookmarks(')+';attachSettingsTrash(panel);')(...Object.values(catalogValues),panel);
await panel.__refreshSettingsTrash();
assert.equal(list.children.length,3);
assert.equal(catalogCalls[0].projectID,null);
nodes['.settings-trash'].openWorkspaces();
assert.equal(list.children.length,1);
assert.equal(list.querySelector('.settings-trash-title').textContent,'Office');
type.value="notebookCard"; await type.fire("change");
assert.equal(list.children.length,1);
assert.equal(catalogCalls.length,1);
type.value="";scope.value="project";await scope.fire("change");
assert.equal(list.children.length,0);
assert.equal(nodes[".settings-trash-status"].textContent,"No deleted items in this project.");
assert.equal(reset.hidden,false);
await reset.fire("click");
assert.equal(list.children.length,3);
assert.equal(catalogCalls.at(-1).projectID,null);

const {contentGroups,workspaceGroup}=await import('../public/settings-saved-content.js');
nodes['.trash-count']=new Element('span');
list.ownerDocument=trashValues.document;
chosenWorkspace={id:'one',name:'Office'};
const groupedValues={...catalogValues,contentGroups,workspaceGroup,folderIsProject:()=>true,
  readableProjectName:project=>project.name,IntersectionObserver:class {observe(){}},
  currentContentSummary:()=>({projects:[chosenWorkspace,{id:'two',name:'Store'}]})};
new Function(...Object.keys(groupedValues),'panel',between('function attachSettingsTrash(', 'async function clearSettingsBookmarks(')+';attachSettingsTrash(panel);')(...Object.values(groupedValues),panel);
await panel.__refreshSettingsTrash();
assert.deepEqual(list.children.map(group=>group.children[0].children[0].textContent),['Office + Store','Unassigned','Deleted workspaces']);
assert.deepEqual(list.children.map(group=>group.open),[true,false,false]);
assert.equal(list.querySelectorAll('.settings-trash-title').length,3);
assert.equal(list.children[0].querySelector('.settings-trash-title').textContent,'Shared note');
console.log('Grouped Trash rendered each recoverable batch once.');
