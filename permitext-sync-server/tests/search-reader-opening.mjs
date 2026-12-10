const visibleReaderReveals = [];
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
const source=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
function actual(name){const start=source.indexOf(`function ${name}(`);const end=source.indexOf('\n}',start);assert.ok(start>=0&&end>start);const before=source.slice(Math.max(0,start-6),start);return (before==='async '?'async ':'')+source.slice(start,end+2);}
const calls=[],requests=[],reveals=[],placements=[],sourceNavigations=[];
let readerID=0;
const existing={id:'reader',codePrefix:'BC',codeVersion:'edition',chapterID:'2',sectionID:'114',searchPreviewPaneID:'search'};
const untouched={id:'other',codePrefix:'PC',chapterID:'10',sectionID:'100'};
const content={classList:{contains:()=>false},querySelectorAll:()=>[{dataset:{sectionId:'113',sectionAliases:'114 115'},classList:{contains:()=>false}}]};
const panel={dataset:{readerPublicCorpusGeneration:'1'},querySelector:name=>name==='.reader-content'?content:{value:''}};
const c=vm.createContext({columnExpansionController:()=>({reveal:node=>visibleReaderReveals.push(node)}),paneIsCollapsed:()=>false,state:{readers:[existing,untouched],paneWeights:{}},activeWorkspaceID:'workspace',
  workspaceColumnsRequireProject:()=>false,currentColumnWorkflowView:()=> 'research',workingResearchNote:()=>null,captureAccountRequest:()=>1,isCurrentAccountRequest:()=>true,
  workflowPaneIsVisible:()=>true,resolveReaderSource:item=>new Promise(resolve=>requests.push(()=>resolve(item))),
  searchResultDetail:item=>item,readerFieldsForSectionDetail:(item,options)=>({...item,...options}),normalizeAnnotationBlockID:id=>id||'',
  readerMatchesSource:()=>false,readerIsClearlyAvailable:()=>false,isProAccount:()=>true,notifyReaderColumnLimit:()=>false,newReaderState:item=>({id:`new-${++readerID}`,...item}),
  paneIDForReader:reader=>reader.id,defaultPaneWidthForID:()=>480,placePaneAfter:(anchor,pane)=>placements.push([anchor,pane]),appendPaneIfMissing(){},
  updateBrowserSectionURL(){},scheduleContinuitySync(){},saveWorkspaceState(){},
  transitionWorkspace:async(_type,options)=>{
    calls.push([...options.refreshPaneIDs]);
    sourceNavigations.push(options.readerSourceNavigation);
  },whenWorkspacePaneReady:async()=>true,
  revealReaderSourceTarget:(reader,item,anchor,options)=>{calls.push(item.sectionID);reveals.push({reader,item,anchor,options});},scrollPaneIntoView(){},
  resolvedReaderSourceNavigations:new WeakMap(),searchReaderOpeningAttempts:new Map(),publicCodeRevision:{generation:1},
  workspaceReaderContentIdentity:reader=>reader.sectionID,readerContentScrollKey:reader=>reader.sectionID,setTitle(){},
  track:{querySelector:()=>panel},CSS:{escape:value=>value},savedReaderTarget:()=>({})
});
vm.runInContext(['retainReaderForSource','reusableSearchReader','openSourceInReader'].map(actual).join('\n'),c);
const opening=c.openSourceInReader({...existing,sectionID:'115'},'search',{sourceSurface:'search'});
requests.shift()();await opening;
assert.deepEqual(calls,[[], '115'],'Existing chapter and target reuse text without a Reader rebuild');
assert.equal(c.state.readers.length,2);assert.equal(untouched.sectionID,'100');
assert.equal(panel.dataset.workspacePaneIdentity,'115');
const target=id=>({codePrefix:'BC',codeVersion:'edition',chapterID:'2',sectionID:id});
calls.length=0;
const first=c.openSourceInReader(target('114'),'search',{sourceSurface:'search'});
const second=c.openSourceInReader(target('115'),'search',{sourceSurface:'search'});
requests[1]();await second;requests[0]();await first;
assert.equal(existing.sectionID,'115','A late older result cannot replace the latest click');
assert.deepEqual(calls,[[],'115']);
assert.equal(c.retainReaderForSource(existing,{...target('115'),codeVersion:'other-edition'}),null,'Different editions cannot reuse text');
assert.equal(c.retainReaderForSource(existing,target('999')),null,'Unloaded passages require real hydration');
c.publicCodeRevision.generation=2;
assert.equal(c.retainReaderForSource(existing,target('115')),null,'Invalidated corpus forces fresh manifest and body validation');
console.log('Actual result-opening flow reuses loaded text, keeps latest click and rejects mismatched sources.');

assert(visibleReaderReveals.length > 0, 'Explicit source navigation reveals its destination through the shared column layout.');

// Assistant owns its Reader independently of Search, and preserves the exact passage.
vm.runInContext(actual('readerMatchesSource'),c);
requests.length=0;
const evidenceAnchor={sectionID:'115',blockID:'exact-paragraph'};
existing.sourceAnchorPaneID='assistant';
const originalReaderCount=c.state.readers.length;
const researchOpening=c.openSourceInReader(target('115'),'assistant',{
  sourceSurface:'research',projectID:'project-a',evidenceAnchor
});
assert.equal(requests.length,1,'A Research citation resolves its source before choosing a Reader.');
requests.shift()();
const assistantReader=await researchOpening;
assert.notEqual(assistantReader,existing,'A Reader owned by Search stays independent.');
assert.equal(c.state.readers.length,originalReaderCount+1);
assert.equal(assistantReader.sourceProjectID,'project-a');
assert.equal(assistantReader.sourceOwnerPaneID,'assistant');
assert.deepEqual(placements.at(-1),['assistant',assistantReader.id]);
assert.equal(sourceNavigations.at(-1).options.researchPassage,true,'Passage targeting runs during Reader hydration.');
assert.equal(reveals.at(-1).anchor,evidenceAnchor);
assert.equal(reveals.at(-1).options.preferPassage,true);
assert.equal(reveals.at(-1).options.researchPassage,true);
assert.equal(untouched.sectionID,'100','Opening a citation preserves an unrelated Reader.');

const olderCitation=c.openSourceInReader(target('114'),'assistant',{sourceSurface:'research'});
const newerCitation=c.openSourceInReader({...target('116'),codeVersion:'other-edition'},'assistant',{sourceSurface:'research'});
requests.pop()();assert.equal(await newerCitation,assistantReader);
requests.shift()();assert.equal(await olderCitation,null);
assert.equal(assistantReader.sectionID,'116');
assert.equal(c.state.readers.length,originalReaderCount+1);
assert.equal(existing.sectionID,'115');

const detailOpening=c.openSourceInReader(target('116'),'search-detail',{sourceSurface:'search-detail'});
requests.shift()();const detailReader=await detailOpening;
assert.notEqual(detailReader.id,assistantReader.id,'Search details preserve a Reader belonging to Assistant.');
assert.deepEqual(placements.at(-1),['search-detail',detailReader.id]);
assert.equal(reveals.at(-1).options.preferPassage,true);
assert.equal(reveals.at(-1).options.researchPassage,false);

const notebookOpening=c.openSourceInReader(target('117'),'assistant',{projectID:'project-a'});
requests.shift()();assert.equal(await notebookOpening,existing);
assert.equal(reveals.at(-1).options.preferPassage,false,'Ordinary source links keep section-based positioning.');
assert.equal(reveals.at(-1).options.researchPassage,false);

let current=true;
c.isCurrentAccountRequest=()=>current;
const beforeLateSource=c.state.readers.map(reader=>({...reader}));
const beforeLateReveal=reveals.length,beforeLatePlacement=placements.length;
const staleOpening=c.openSourceInReader(target('118'),'assistant',{sourceSurface:'research'});
current=false;requests.shift()();
assert.equal(await staleOpening,null);
assert.deepEqual(c.state.readers.map(reader=>({...reader})),beforeLateSource,'A late Research source cannot alter another account’s Readers.');
assert.equal(reveals.length,beforeLateReveal);
assert.equal(placements.length,beforeLatePlacement);
console.log('Research, Search-detail and ordinary Reader links passed: exact resolution, adjacent reuse, Project/anchor retention, passage targeting and stale-account isolation.');

// Result publication reserves its final chapter geometry and aligns once in
// the same turn. No delayed section alignment can pull the passage elsewhere.
{
  const events=[],timers=[];
  const target={classList:{add(){}},closest:()=>target};
  const content={__sectionAlignmentTimers:[1,2],querySelectorAll:()=>[],_readerPrepareSourceNavigation:()=>events.push('extent')};
  const pane={querySelector:()=>content};
  const reader={id:'result'};
  const publication=vm.createContext({crypto:{randomUUID:()=> 'reveal'},paneIDForReader:r=>r.id,
    track:{querySelector:()=>pane},CSS:{escape:value=>value},savedReaderTarget:()=>target,
    window:{setTimeout:callback=>timers.push(callback),clearTimeout:()=>{}},
    readerSearchMatchScrollTarget:()=>target,readerSectionTitleNode:node=>node,
    cancelReaderScrollRestore:()=>events.push('cancel-restore'),
    positionReaderSourceBeforePaint:()=>events.push('align'),
    watchReaderSourcePosition(){},
    stabilizeReaderSectionAtHeader:()=>assert.fail('Result publication must not schedule repeated alignment')});
  vm.runInContext(['cancelReaderSectionAlignment','revealReaderSourceTarget'].map(actual).join('\n'),publication);
  content.clientWidth=0;content.clientHeight=0;
  assert.equal(publication.revealReaderSourceTarget(reader,{sectionID:'result'},null,{immediate:true,requireVisibleColumn:true}),false);
  assert.deepEqual(events,[],'A hidden Reader must be shown before aligning a Note citation.');
  assert.equal(publication.revealReaderSourceTarget(reader,{sectionID:'result'},null,{preferPassage:true,immediate:true}),true);
  assert.deepEqual(events,['extent','cancel-restore','align']);assert.equal(timers.length,0);
  assert.equal(reader.sourceRevealToken,null);
}
console.log('Result publication passed: synchronous extent preparation, one exact alignment and no deferred repositioning.');
{
  const section={style:{contentVisibility:'auto'}};
  let top=500,scrolls=0;
  const containmentOffset=()=>section.style.contentVisibility==='auto'?-84:0;
  const target={closest:()=>section,getBoundingClientRect:()=>({top:top+containmentOffset()})};
  const panel={getBoundingClientRect:()=>({top:0})};
  const content={querySelectorAll:()=>[section],closest:()=>panel};
  const c=vm.createContext({getComputedStyle:()=>({height:'100px'}),
    scrollReaderContentToNode(_content,_target,behavior){
      assert.equal(behavior,'instant');
      scrolls++;
      top=(scrolls===1?120:100)-containmentOffset();
    }});
  vm.runInContext(actual('positionReaderSourceBeforePaint'),c);
  c.positionReaderSourceBeforePaint(content,target);
  assert.equal(target.getBoundingClientRect().top,100,'The passage stays aligned after normal containment returns.');
  assert.equal(scrolls,3,'Both the measured and final layouts settle synchronously before publication.');
  assert.equal(section.style.contentVisibility,'auto','Bounded measurement restores chapter containment');
}
{
  let resized,mutated,top=100,alignments=0,disconnected=0;
  const pane=Object.assign(new EventTarget(),{getBoundingClientRect:()=>({top:10})});
  const target={isConnected:true,getBoundingClientRect:()=>({top})};
  const content={isConnected:true,closest:()=>pane,querySelectorAll:()=>[{}]};
  const c=vm.createContext({AbortController,getComputedStyle:()=>({height:'90px'}),
    requestAnimationFrame(){assert.fail('A live citation must be corrected before the current frame paints.');},
    ResizeObserver:class {constructor(callback){resized=callback;}observe(){}disconnect(){disconnected++;}},
    MutationObserver:class {constructor(callback){mutated=callback;}observe(){}disconnect(){disconnected++;}},
    scrollReaderContentToNode(_content,_target,behavior){assert.equal(behavior,'instant');alignments++;top=100;}});
  vm.runInContext(actual('watchReaderSourcePosition'),c);
  c.watchReaderSourcePosition(content,target);
  top=130;resized();resized();assert.equal(top,100,'Resize delivery preserves the source in the same frame.');
  assert.equal(alignments,1,'A second delivery with no drift does not scroll again.');
  top=150;mutated();assert.equal(top,100,'New neighboring section windows preserve the selected source.');
  pane.dispatchEvent(new Event('wheel'));assert.equal(disconnected,2);
  top=180;resized();assert.equal(top,180,'User scrolling releases automatic alignment.');
  assert.equal(content._readerSourcePosition,undefined);assert.equal(alignments,2);
}
console.log('Source anchor lifecycle passed: layout changes retain the passage, user input releases it and queued observers stay cancelled.');
