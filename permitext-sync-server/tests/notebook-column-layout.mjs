import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFile} from 'node:fs/promises';
import {notebookColumnsLayout, notebookReferenceVisibility, paneBelongsToView} from '../public/workflow-views.js';
import {captureWorkspaceLayout, normalizeWorkspaceLayout} from '../public/workspace-state.js';

for (const width of [1671,1920,3054]) {
 const columns=[{kind:'reader',preferredWidth:900},{kind:'notes'},{kind:'editor'}];
 const sizes=notebookColumnsLayout(columns,width,4);
 assert.equal(sizes.reduce((sum,value)=>sum+value,0)+4,width+220);
 assert.equal(sizes[1],300);assert.ok(sizes[2]>=800);
 assert.equal(columns[0].preferredWidth,900,'Fitting does not change the saved Reader preference.');
}
assert.deepEqual(notebookColumnsLayout([{kind:'reader',collapsed:true},{kind:'notes',collapsed:true},{kind:'editor'}],1671,4),[48,80,1539]);
for (const width of [1671,1920,2288,3054]) for (const shared of [0,300,450,600]) {
 const reference={kind:'reader',preferredWidth:900};
 const expanded=notebookColumnsLayout([reference,{kind:'notes'},{kind:'editor'}],width,4,shared);
 const collapsed=notebookColumnsLayout([reference,{kind:'notes',collapsed:true},{kind:'editor'}],width,4,shared);
 assert.equal(collapsed[0],expanded[0],'Toggling Notes keeps the Reader width.');
 assert.equal(collapsed[2],expanded[2],'The Notes editor keeps its width.');
}
assert.deepEqual(notebookColumnsLayout([{kind:'reader',preferredWidth:900},{kind:'notes',collapsed:true},{kind:'editor'}],1671,4),[787,80,800]);

const source=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
function actual(name) {const start=source.indexOf(`function ${name}(`);assert.ok(start>=0,name);
 return `${source.slice(start-6,start)==='async '?'async ':''}${source.slice(start,source.indexOf('\n}',start)+2)}`;}
const ids=['reader:one','project:notes-index:p','project:notebook:p'];
const state={paneWeights:Object.fromEntries(ids.map((id,index)=>[id,[630,480,2000][index]])),
 utilityInstances:[],notebookReaderHidden:false,notebookReaderVisibilityVersion:1,
 notebookReferenceActive:'reader',notebookReferenceWidth:300,notebookListHidden:false,workflowMembership:{[ids[0]]:['notebook']}};
const panels=ids.map(id=>{const classes=new Set();return {dataset:{paneId:id},style:{},draft:`retained ${id}`,
 classList:{contains:name=>classes.has(name),toggle(name,on){on?classes.add(name):classes.delete(name);}},querySelector:()=>null};});
const track={clientWidth:1671,scrollLeft:200,inert:false,dataset:{},querySelector:()=>null,
 querySelectorAll:()=>Array.from({length:panels.filter(p=>!p.classList.contains('is-workflow-hidden')).length+1},()=>({getBoundingClientRect:()=>({width:1})}))};
let view='notebook',saves=0;
const reader={id:'one'};
const context=vm.createContext({state,track,panels,notebookReferenceVisibility,notebookColumnsLayout,paneBelongsToView,
 notebookReferenceTransition:undefined,notebookReferenceTransitionController:()=>({begin(){}}),
 currentColumnWorkflowView:()=>view,paneIsCollapsed:id=>id.startsWith('project:notes-index:')&&state.notebookListHidden,
 workflowPaneAnchors:()=>({}),defaultPaneWidthForID:id=>id.startsWith('reader:')?630:300,
 getComputedStyle:()=>({paddingLeft:'1px',paddingRight:'1px',getPropertyValue:()=> '1px'}),
 scheduleWorkspaceStateSaveAfterPaint(){saves++;},saveWorkspaceState(){saves++;},applyPaneWeight(){},
 paneIDForReader:()=>ids[0],whenWorkspacePaneReady:async()=>false,
 scrollPaneIntoView(){},CSS:{escape:value=>value},rememberReaderTabPosition(){},workflowScrollStore:{capture(){}},
 appendPaneSequence(){for(const panel of panels){const id=panel.dataset.paneId;
  panel.classList.toggle('is-workflow-hidden',id===ids[0]&&state.notebookReaderHidden);}
  context.syncNotebookColumnLayout(panels);},
 async transitionWorkspace(){context.appendPaneSequence();}});
state.readers=[reader];
vm.runInContext(['activateNotebookReference','reconcileNotebookReferences','syncNotebookColumnLayout',
 'setNotebookReaderHidden','minimumPaneWidthForID','maximumPaneWidthForID'].map(actual).join('\n'),context);
const widths=()=>panels.filter(p=>!p.classList.contains('is-workflow-hidden')).map(p=>parseFloat(p.style.flex.split(' ').at(-1)));
const fit=()=>context.syncNotebookColumnLayout(panels);
fit();
assert.equal(state.notebookReaderHidden,false);
assert.deepEqual(widths(),[300,300,1285]);
const readerGeometry=widths();
assert.equal(context.minimumPaneWidthForID(ids[0]),300,'A compact Reader can resize without snapping past the page boundary.');
assert.equal(context.minimumPaneWidthForID(ids[2]),800);
assert.equal(track.scrollLeft,200,'Layout changes preserve the workspace scroll position.');
await context.setNotebookReaderHidden(reader,true);
assert.equal(state.notebookReaderHidden,true);
assert.deepEqual(widths(),[300,1586]);
await context.setNotebookReaderHidden(reader,false);
assert.equal(state.notebookReaderHidden,false);
assert.deepEqual(widths(),readerGeometry,'Reopening the Reader restores its geometry.');
await context.setNotebookReaderHidden(reader,true);
assert.equal(state.notebookReaderHidden,true,'The second Reader click closes its column.');
track.clientWidth=3054;fit();
assert.equal(state.notebookReaderHidden,true,'Widening keeps the Reader closed.');
await context.setNotebookReaderHidden(reader,false);
assert.equal(state.notebookReaderHidden,false);
assert.deepEqual(widths(),[630,300,2338]);
track.clientWidth=1671;fit();
assert.equal(state.notebookReaderHidden,false,'Shrinking keeps the Reader open.');
state.notebookReferenceWidth=450;fit();assert.equal(widths()[0],450);
state.notebookListHidden=true;fit();assert.equal(widths()[1],80);
const collapsed=widths();
state.notebookListHidden=false;fit();const expanded=widths();
assert.equal(expanded[0],collapsed[0],'Reopening Notes keeps the Reader width.');
assert.equal(expanded[2],collapsed[2],'Reopening Notes keeps the editor width.');
assert.equal(track.dataset.notebookReferenceMode,'shared');
assert.equal(context.maximumPaneWidthForID(ids[0]),600);
assert.deepEqual(panels.map(p=>p.draft),ids.map(id=>`retained ${id}`));
assert.equal(state.utilityInstances.length,0);assert.equal(state.readers[0],reader);
const restored=normalizeWorkspaceLayout(captureWorkspaceLayout(state));
assert.equal(restored.notebookReaderHidden,false);
assert.equal(restored.notebookReferenceWidth,450);assert.equal(restored.notebookReferenceActive,'reader');
view='research';fit();assert.equal(track.dataset.notebookColumnSizing,undefined);
assert.ok(panels.every(p=>!p.dataset.notebookSized));assert.ok(saves>0);
console.log('Notebook responsive layout passed: Reader hide and reopen, width preferences, Notes collapse, editor width and retained drafts.');
