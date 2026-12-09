import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
const source=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
function actual(name){const start=source.search(new RegExp(`(?:async )?function ${name}\\(`)); const end=source.indexOf('\n}',start);assert.ok(start>=0&&end>start);return source.slice(start,end+2);}
let writes=0, update;
const gate={allowed:false};
const panel={__workspaceAccessGate:gate};
const context=vm.createContext({
  document:{createElement:()=>({dataset:{},append(){},addEventListener(name,fn){this[name]=fn;}})},
  annotationTargetForSection:()=>({codeVersion:"2022"}), syncCodeVersion:version=>version,
  noteAddIconSVG:()=>"", setResearchNoteActionLabel(){}, workingResearchNote:()=>null,
  hasCapability:()=>true, subscribeWorkspaceNodeAccess:(button,_gate,callback)=>{update=callback;context.button=button;},
  readerPassagePayload:()=>({sectionID:1}), captureCodeBlocksForNotebook:()=>({exact:"A complete section",blocks:[]}),
  addPassageToNotebook:async()=>{writes++;}, showWebNotice:async()=>assert.fail("unexpected Note error")
});
vm.runInContext(actual("renderInlineCommentBox"),context);
context.renderInlineCommentBox({id:1},{},undefined,{panel,sectionMarker:true});
const button=context.button;
assert.equal(button.hidden,true);
await button.click();
assert.equal(writes,0);
gate.allowed=true;update();
assert.equal(button.hidden,false);
await button.click();
assert.equal(writes,1);
gate.allowed=false;update();
await button.click();
assert.equal(writes,1,"Revoked presentation cannot mutate private Notes");
let guidance=0;
const privateContext=vm.createContext({searchRecentlyViewedEntries(){throw Error('Private history read before verification');},renderSearchPlaceholder(){guidance++;},clear(){},setSearchRecentPopoverOpen(){},normalizeSearchHistory(){throw Error('Private query read before verification');}});
vm.runInContext(actual('renderSearchHistory')+'\n'+actual('renderSearchRecentPopover'),privateContext);
const gatedPanel={__workspaceAccessGate:gate,querySelector:()=>({classList:{contains:()=>false}})};
await privateContext.renderSearchHistory(gatedPanel,{query:''});privateContext.renderSearchRecentPopover(gatedPanel,{});assert.equal(guidance,1);
console.log('Search private presentation passed: no private reads while pending; existing control upgrade; revoked mutation suppression; history boundary.');
