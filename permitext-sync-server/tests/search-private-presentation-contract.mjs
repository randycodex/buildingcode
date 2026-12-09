import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
const source=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
function actual(name){const start=source.search(new RegExp(`(?:async )?function ${name}\\(`)); const end=source.indexOf('\n}',start);assert.ok(start>=0&&end>start);return source.slice(start,end+2);}
const gate={allowed:false};
let guidance=0;
const privateContext=vm.createContext({searchRecentlyViewedEntries(){throw Error('Private history read before verification');},renderSearchPlaceholder(){guidance++;},clear(){},setSearchRecentPopoverOpen(){},normalizeSearchHistory(){throw Error('Private query read before verification');}});
vm.runInContext(actual('renderSearchHistory')+'\n'+actual('renderSearchRecentPopover'),privateContext);
const gatedPanel={__workspaceAccessGate:gate,querySelector:()=>({classList:{contains:()=>false}})};
await privateContext.renderSearchHistory(gatedPanel,{query:''});privateContext.renderSearchRecentPopover(gatedPanel,{});assert.equal(guidance,1);
console.log('Search private presentation passed: no private Search history reads while pending.');
