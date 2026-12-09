import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
import {writeSearchQuerySession,withoutPersistentSearchQueries} from '../public/search-query-session.js';
const source=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
function actual(name){const start=source.search(new RegExp(`(?:async )?function ${name}\\(`));const end=source.indexOf('\n}',start);assert.ok(start>=0&&end>start);return source.slice(start,end+2);}
let epoch=1,clock=0,next=0,writes=0,searches=0,history=0,cancels=0;
const timers=new Map(),stored=new Map(),sessionStored=new Map();
const instance={id:"search-1",key:"search",query:""};
const c=vm.createContext({activeWorkspaceID:'a',captureAccountRequest:()=>epoch,isCurrentAccountRequest:x=>x===epoch,setTimeout(fn,delay){const id=++next;timers.set(id,{fn,time:clock+delay});return id;},clearTimeout:id=>timers.delete(id),workspaceRestoreError:false,restoreResearchWorkspaceState(){},captureResearchWorkspaceState(){},detachedProjectWindow:false,persistCodeQuestionAccountState(){},captureColumnGroupContents(){},state:{searchQuery:'',utilityInstances:[instance]},track:{scrollLeft:0},captureWorkspaceLayout:s=>({...s}),workspaceSnapshotKey:id=>id,workspaceLayoutWithoutCodeQuestionData:x=>x,localStorage:{setItem(k,v){writes++;stored.set(k,v);}},workspaceRegistry:null,globalWorkspaceStateKeys:[],baseWorkspaceKey:'global',writeSearchQuerySession,withoutPersistentSearchQueries,sessionStorage:{setItem(k,v){sessionStored.set(k,v);},removeItem(k){sessionStored.delete(k);}},tabWorkspaceKey:'tab',updateConnectionStatus(){},searchTimers:new Map(),cancelSearchPanelRequest(){cancels++;},updateSearchDock(){},sectionDetailsBySearch:()=>({}),transitionWorkspace(){},renderSearchResults(){searches++;},setSearchRecentPopoverOpen(){},recordRecentSearch(){history++;}});
const debounce = source.match(/^const searchInputDebounceMs = \d+;/m)?.[0];
assert.ok(debounce);
vm.runInContext('let pendingSearchQueryPersistence=null;let pendingResearchDraftPersistence=null;\n'+debounce+'\n'+['consumeResearchDraftPersistence','consumeSearchQueryPersistence','flushSearchQueryPersistence','scheduleSearchQueryPersistence','saveWorkspaceState','installSearchQueryInputHandlers'].map(actual).join('\n'),c);
function advance(ms){clock+=ms;for(const [id,t] of [...timers])if(t.time<=clock){timers.delete(id);t.fn();}}
const listeners={};const input={value:'',addEventListener(k,fn){listeners[k]=fn;},getAttribute:()=>null};const panel={isConnected:true};
c.installSearchQueryInputHandlers(panel,instance,input,'search:1');
for(const value of ['c','co','con','conc','concr','concre','concret','concrete']){input.value=value;listeners.input({});advance(20);}
assert.equal(writes,0,'typing does not serialize on each keystroke');advance(325);assert.equal(writes,2,'one real workspace snapshot and global write');assert.equal(JSON.parse(sessionStored.get('tab:search-queries:a')).queries['search-1'].query,'concrete');assert.equal(searches,1);
input.value='final';listeners.input({});listeners.blur();assert.equal(writes,4);advance(400);assert.equal(writes,4,'blur consumes idle write');
input.value='durable';listeners.input({});c.saveWorkspaceState();assert.equal(writes,6);advance(400);assert.equal(writes,6,'unrelated durable save consumes pending query');
input.value='old account';listeners.input({});epoch++;advance(400);assert.equal(writes,6,'stale identity never writes into replacement account');
// Rebind for current account, then verify composition suppression and final edit.
c.installSearchQueryInputHandlers(panel,instance,input,'search:2');const beforeSearch=searches;
listeners.compositionstart();input.value='中';listeners.input({isComposing:true});listeners.keydown({key:'Enter',isComposing:true});advance(400);assert.equal(searches,beforeSearch);assert.equal(history,0);
input.value='中文';listeners.compositionend();listeners.input({isComposing:false});advance(400);assert.equal(searches,beforeSearch+1,'compositionend + final input coalesce');assert.equal(JSON.parse(sessionStored.get('tab:search-queries:a')).queries['search-1'].query,'中文');listeners.keydown({key:'Enter'});assert.equal(history,1);
input.value='navigation';listeners.input({});c.flushSearchQueryPersistence();c.activeWorkspaceID='b';advance(400);assert.equal(JSON.parse(sessionStored.get('tab:search-queries:a')).queries['search-1'].query,'navigation');assert.equal(stored.has('b'),false);
assert.ok(cancels>=12);
assert.equal(JSON.parse(stored.get('a')).utilityInstances[0].query,'','Saved layouts do not retain the live query');
assert.match(actual('replaceActiveAccount'),/flushSearchQueryPersistence\(\)/);
{
  const switcher = actual('switchWorkspace');
  assert.ok(switcher.indexOf('saveWorkspaceState();') < switcher.indexOf('activeWorkspaceID = workspaceID;'),
    'Persist outgoing Search state before the visual handoff changes its workspace owner');
}
assert.match(source,/addEventListener\("pagehide", flushSearchQueryPersistence\)/);
c.activeWorkspaceID='a';
input.value='water supply';listeners.input({});
const beforeEnter=searches;listeners.keydown({key:'Enter'});
assert.equal(searches,beforeEnter+1,'Enter starts the current query without waiting for the typing debounce.');
advance(400);assert.equal(searches,beforeEnter+1,'The cleared debounce must not submit the query twice.');
panel.__searchRequestController=new AbortController();panel.querySelector=()=>({dataset:{restoringSearch:'true'}});
listeners.keydown({key:'Enter'});assert.equal(searches,beforeEnter+1,'Enter preserves an in-flight request instead of canceling and restarting it.');
panel.__searchRequestController=null;
let inProject=true;
const projectQueries=[];
const projectSearch={
  isSelected:()=>inProject,
  queryChanged:()=>projectQueries.push(instance.query),
  search:()=>projectQueries.push(instance.query),
  reset(){}
};
c.installSearchQueryInputHandlers(panel,instance,input,'search:2',projectSearch);
input.value='101.2';
listeners.input({});
listeners.keydown({key:'Enter'});
advance(400);
assert.equal(instance.query,'101.2','Project typing saves the shared query.');
assert.deepEqual(projectQueries,['101.2','101.2']);
assert.equal(searches,beforeEnter+1,'Project typing and Enter do not search Codes.');
inProject=false;
listeners.keydown({key:'Enter'});
assert.equal(searches,beforeEnter+2,'Codes can immediately use the shared query.');
console.log('Search query persistence passed: real write counts, final snapshot, idle/blur/durable flush, account/workspace safety, IME and immediate Enter without duplicate submission or restarting in-flight searches.');
