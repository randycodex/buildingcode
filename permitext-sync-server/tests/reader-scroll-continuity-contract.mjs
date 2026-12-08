import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { randomUUID } from "node:crypto";
import vm from "node:vm";

const source = await readFile(new URL("../public/app.js", import.meta.url), "utf8");
function actual(name) {
  const start = source.search(new RegExp(`(?:async )?function ${name}\\(`));
  const end = source.indexOf("\n}", start);
  assert.ok(start >= 0 && end > start, name);
  return source.slice(start, end + 2);
}
const frames = [], windows = [], panels = [];
const sections = Array.from({ length: 60 }, (_, index) => ({ id: `s${index}`, readerAliasSectionIDs: [], blocks: [] }));
function panel(id, reader, scrollTop = 0) {
  const events = new EventTarget();
  const content = { children: [], dataset: {}, scrollTop, clientHeight: 600,
    addEventListener: (...args) => events.addEventListener(...args),
    dispatchEvent: event => events.dispatchEvent(event),
    classList: { remove() {}, contains: () => false },
    get scrollHeight() { return this.children.reduce((height, node) => height + node.height, 0); },
    getBoundingClientRect: () => ({ top: 0, bottom: 600 }),
    querySelectorAll: () => content.children,
    querySelector(selector) { return this.children.find(child => selector.includes(`"${child.dataset.sectionId}"`)) || null; },
    append(child) { this.children.push(child); } };
  const p = { classList: { contains: () => false }, isConnected: true, dataset: { paneId: id }, querySelector: selector => selector === ".reader-content" ? content : null, content, reader };
  return p;
}
function sectionNode(content, section) {
  let measured = false;
  const node = { style: {}, dataset: { sectionId: section.id }, querySelectorAll: () => [], querySelector: () => null,
    // Match Chrome's initially skipped text: 600px intrinsic placeholder,
    // replaced by remembered 200px geometry after it is measured. CSS uses
    // contain-intrinsic-size:auto, so restoring auto does not forget that size.
    get height() { if (node.style.contentVisibility === "visible") measured = true; return measured ? 200 : 600; },
    getBoundingClientRect() {
      const top = content.children.slice(0, content.children.indexOf(node))
        .reduce((height, child) => height + child.height, 0) - content.scrollTop;
      return { top, bottom: top + node.height };
    } };
  return node;
}
const context = vm.createContext({
    cancelReaderInternalSearch(panel) { panel._readerSearchAbort?.abort(); panel.dataset.readerSearchToken = "cancelled"; },
  Map, AbortController, CSS: { escape: value => value }, crypto: { randomUUID }, publicCodeRevision: {generation: 1},
  track: { querySelectorAll: () => panels, querySelector: selector => panels.find(p => selector.includes(`"${p.dataset.paneId}"`)) },
  requestAnimationFrame: callback => frames.push(callback), updateReaderScrollIndicator() {},
  clear: content => { content.children = []; content.scrollTop = 0; }, stopReaderProgressiveHydration() {}, startReaderSectionVisibility() {},
  setReaderDefinitionContext() {}, syncCodeVersion: value => value,
  emptyReader() {}, blankReader() {}, fetchChapter: async () => ({ sections }),
  readerSectionsWithoutRepeatedCatalogAliases: value => value,
  readerTargetSectionIndex: (value, reader) => value.findIndex(s => s.id === reader.sectionID),
  readerInitialSectionWindowSize: 5,
  fetchChapterBodyWindow: async (id, start, count) => { windows.push({ id, start, count }); return { sections: sections.slice(start, start + count) }; },
  groupLabelsForChapter: () => new Map(), readerSectionWithWindowBody: section => section,
  renderReaderChapterSection: (p, _reader, section) => sectionNode(p.content, section),
  cacheRecentlyViewedReaderPreview() {}, collapseRepeatedReaderCatalogAliases() {}, progressivelyRenderReaderChapter() {},
  scrollReaderContentToSection: () => { throw new Error("A stale requested-section alignment overrode the captured viewport"); }
});
const names = ["workspaceReaderContentIdentity", "readerContentScrollKey", "captureReaderScrollPositions", "restoreReaderScrollPositions", "renderSectionContent",
  "cancelReaderScrollRestore", "applyReaderScrollPosition", "restorePendingReaderScrollPosition"];
if (source.includes("function readerScrollPositionFor(")) names.push("readerScrollPositionFor");
vm.runInContext("const readerResolvedWorkspaceIdentities = new WeakMap();\n" + names.map(actual).join("\n"), context);

const a = { id: "a", codePrefix: "BC", codeVersion: "2022", chapterID: "2", sectionID: "s0" };
const b = { ...a, id: "b", chapterID: "1", sectionID: "" };
const originalReaders = JSON.stringify([a, b]);
for (const [reader, top] of [[a, 4025], [b, 8070]]) {
  const p = panel(`reader:${reader.id}`, reader, top);
  p.dataset.readerContentKey = context.readerContentScrollKey(reader);
  p.content.children = sections.map(section => sectionNode(p.content, section));
  p.content.children.forEach(node => { node.style.contentVisibility = "visible"; });
  panels.push(p);
}
const positions = context.captureReaderScrollPositions();
// A full workspace render starts each progressive Reader from a small window.
// It must choose that window from the captured visible section, rather than
// clamping an old document-wide pixel offset into the chapter's first 5 rows.
panels.splice(0, panels.length, panel("reader:a", a), panel("reader:b", b));
for (const p of panels) {
  await context.renderSectionContent(p, p.reader, { scrollPosition: positions.get(p.dataset.paneId) });
  p.dataset.readerContentKey = context.readerContentScrollKey(p.reader);
}
assert.deepEqual(windows.map(w => w.start), [18, 38], "Each progressive Reader must start around its own visible section");
context.restoreReaderScrollPositions(positions);
for (const callback of frames.splice(0)) callback();
for (const p of panels) {
  assert.ok(p.content._readerPendingScrollPosition, "Short initial windows keep a recoverable anchor until nearby content arrives");
  const last = Number(p.content.children.at(-1).dataset.sectionId.slice(1));
  p.content.append(sectionNode(p.content, sections[last + 1]));
  context.restorePendingReaderScrollPosition(p);
  assert.equal(p.content._readerPendingScrollPosition, undefined);
}
const restored = context.captureReaderScrollPositions();
for (const id of ["reader:a", "reader:b"]) {
  assert.equal(restored.get(id).sectionID, positions.get(id).sectionID);
  assert.equal(restored.get(id).anchorOffset, positions.get(id).anchorOffset, "The visible passage offset must survive a reduced DOM window");
}
assert.equal(JSON.stringify([a, b]), originalReaders, "Viewport restoration cannot change requested citations or persist new navigation");

// A late hydration callback cannot reposition a newly navigated chapter/edition.
context.restoreReaderScrollPositions(positions);
panels[0].dataset.readerContentKey = "new-navigation";
panels[0].content.scrollTop = 11;
for (const callback of frames.splice(0)) callback();
assert.equal(panels[0].content.scrollTop, 11);

// Input before the next frame and another render of the same citation also
// invalidate restoration, even when the content key itself has not changed.
context.restoreReaderScrollPositions(positions);
panels[1].content.dispatchEvent(new Event("wheel"));
panels[1].content.scrollTop = 13;
for (const callback of frames.splice(0)) callback();
assert.equal(panels[1].content.scrollTop, 13);
context.restoreReaderScrollPositions(positions);
panels[1].dataset.readerRenderToken = "new-render";
for (const callback of frames.splice(0)) callback();
assert.equal(panels[1].content.scrollTop, 13);
panels[1].isConnected = false;
context.applyReaderScrollPosition(panels[1], positions.get("reader:b"));
assert.equal(panels[1].content.scrollTop, 13);
panels[1].isConnected = true;

// User input takes precedence over deferred hydration restoration.
const pending = panels[1];
pending.content.children.pop();
context.applyReaderScrollPosition(pending, positions.get("reader:b"));
assert.ok(pending.content._readerPendingScrollPosition);
pending.content.dispatchEvent(new Event("wheel"));
pending.content.scrollTop = 12;
context.restorePendingReaderScrollPosition(pending);
assert.equal(pending.content.scrollTop, 12);

// Back to top is outside the scroll area. Even a synthetic click must cancel
// both the queued frame and the previous section's alignment timers.
{
  const topButton = new EventTarget();
  const current = panels[1], scroller = current.content;
  const originalQuery = current.querySelector;
  current.querySelector = selector => selector === ".reader-to-top" ? topButton : originalQuery(selector);
  const input = new EventTarget();
  current.addEventListener = input.addEventListener.bind(input);
  scroller.isConnected = true;
  scroller.scrollTo = ({top, behavior}) => {assert.equal(behavior, "instant"); scroller.scrollTop = top;};
  const cancelled = [];
  let reducedMotion = false;
  scroller.__sectionAlignmentTimers = [1, 2];
  scroller._readerSourcePosition = new AbortController();
  context.window = {clearTimeout: timer => cancelled.push(timer), matchMedia: () => ({matches: reducedMotion})};
  vm.runInContext(["cancelReaderSectionAlignment", "bindReaderScrollIndicator"].map(actual).join("\n"), context);
  context.bindReaderScrollIndicator(current);
  context.restoreReaderScrollPositions(positions);
  scroller.scrollTop = 1000;
  topButton.dispatchEvent(new Event("click"));
  const paint = time => frames.splice(0).forEach(callback => callback(time));
  paint(0);
  paint(120);
  assert.ok(scroller.scrollTop > 0 && scroller.scrollTop < 1000, "The Reader scrolls through intermediate positions");
  scroller.scrollTop += 40; // A chapter hydration adjustment cannot end the scroll.
  paint(340);
  assert.equal(scroller.scrollTop, 0);
  assert.equal(scroller._readerSourcePosition.signal.aborted, true);
  assert.deepEqual(cancelled, [1, 2]);
  scroller.scrollTop = 900;
  topButton.dispatchEvent(new Event("click"));
  paint(400);
  input.dispatchEvent(new Event("wheel"));
  paint(840);
  assert.equal(scroller.scrollTop, 900, "Reader input cancels the animation");
  reducedMotion = true;
  topButton.dispatchEvent(new Event("click"));
  assert.equal(scroller.scrollTop, 0, "Reduced motion jumps immediately to the top");
  current.querySelector = originalQuery;
}

const changedEdition = { ...a, codeVersion: "2014" };
assert.notEqual(context.readerContentScrollKey(a), context.readerContentScrollKey(changedEdition), "Edition belongs in viewport identity");
windows.length = 0;
const changed = panel("reader:a", changedEdition);
await context.renderSectionContent(changed, changedEdition, { scrollPosition: positions.get("reader:a") });
assert.equal(windows[0].start, 0, "Another edition must ignore the old viewport");
assert.equal(changed.dataset.readerContentKey, context.readerContentScrollKey(changedEdition), "In-place navigation updates the displayed-content key");
frames.length = 0;

const missing = { ...positions.get("reader:a"), sectionID: "removed-source-section" };
windows.length = 0;
await context.renderSectionContent(changed, a, { scrollPosition: missing });
assert.equal(windows[0].start, 0, "Missing source anchors fall back to requested navigation, not unrelated text");
frames.length = 0;
panels[0].dataset.readerContentKey = "";
assert.equal(context.captureReaderScrollPositions().has("reader:a"), false, "Loading content cannot become a recovery anchor");

assert.match(actual("renderWorkspace"), /mountWorkspacePanesIndependently\(context, \{ \.\.\.options, readerScrollPositions, accessGate, shellReady: true \}\)/);
assert.match(actual("workspacePaneDescriptors"), /const scrollPosition = options\.readerTabSwitchPaneID === id \? reader\.scrollPosition\s*: options\.readerScrollPositions\?\.get\(id\) \|\| reader\.scrollPosition/);
const readerPositionAssignment=actual("workspacePaneDescriptors").match(/const scrollPosition = options\.readerTabSwitchPaneID[\s\S]*?;/)[0];
const projectPosition=new Function('reader','options','id',readerPositionAssignment+'return scrollPosition;');
const incomingPosition={contentKey:'same-code-and-chapter',sectionID:'saved-section',anchorOffset:-260};
const outgoingPosition={contentKey:'same-code-and-chapter',sectionID:'different-section',anchorOffset:-15};
assert.equal(projectPosition({scrollPosition:incomingPosition},{readerTabSwitchPaneID:'reader:one',readerScrollPositions:new Map([['reader:one',outgoingPosition]])},'reader:one'),incomingPosition,'A tab switch must restore the incoming tab, even when both tabs show the same code and chapter');
assert.equal(projectPosition({scrollPosition:incomingPosition},{readerScrollPositions:new Map([['reader:one',outgoingPosition]])},'reader:one'),outgoingPosition,'An ordinary layout refresh still preserves its mounted viewport');
assert.match(actual("workspacePaneDescriptors"), /renderReader\(reader, \{ scrollPosition: sourceNavigation \? undefined : scrollPosition,/);
assert.match(actual("getWorkspacePaneHydrator"), /restoreReaderScrollPositions\(new Map\(\[\[job\.id, job\.descriptor\.scrollPosition\]\]\)\)/);
assert.match(actual("renderReader"), /refreshReaderContent\(panel, reader,\s*\{\s*scrollPosition: options\.scrollPosition/);
assert.match(actual("refreshReaderContent"), /renderSectionContent\(panel, reader, options\)/);
assert.match(actual("beginReaderNavigation"), /delete panel\.dataset\.readerContentKey/);
assert.match(actual("navigateReaderToSection"), /panel\.dataset\.readerContentKey = readerContentScrollKey\(reader\)/);
console.log("Reader scroll continuity passed: independent progressive anchors, unchanged citations, edition/navigation guards and real render wiring.");

// The Reader header overlays its scroll container. Anchoring text hidden
// behind that header changes the visible passage when the DOM window changes.
{
  const covered={dataset:{sectionId:'covered'},getBoundingClientRect:()=>({top:-20,bottom:80})};
  const block={dataset:{blockId:'visible-block'},getBoundingClientRect:()=>({top:120,bottom:200})};
  const visible={dataset:{sectionId:'visible'},getBoundingClientRect:()=>({top:100,bottom:300}),querySelectorAll:()=>[block]};
  const content={scrollTop:0,clientWidth:500,scrollHeight:1000,childElementCount:2,classList:{contains:()=>false},
    getBoundingClientRect:()=>({top:0}),querySelectorAll:()=>[covered,visible]};
  const panel={dataset:{paneId:'reader:header',readerContentKey:'chapter',readerRenderToken:'render'},classList:{contains:()=>false},
    getBoundingClientRect:()=>({top:0}),querySelector:()=>content};
  context.getComputedStyle=()=>({height:'100px'});
  const position=context.captureReaderScrollPositions(panel).get('reader:header');
  assert.equal(position.sectionID,'visible','Choose a passage inside the usable Reader viewport');
  assert.equal(position.blockID,'visible-block');assert.equal(position.anchorOffset,120);
  delete context.getComputedStyle;
}

// Capturing a painted paragraph must not probe skipped offscreen sections.
{
  const block={dataset:{blockId:'painted'},getBoundingClientRect:()=>({top:140,bottom:250}),closest:()=>section};
  const section={dataset:{sectionId:'painted-section'},getBoundingClientRect:()=>({top:100,bottom:300})};
  const content={scrollTop:100,clientWidth:500,scrollHeight:1000,childElementCount:2,classList:{contains:()=>false},
    ownerDocument:{elementFromPoint:()=>({closest:()=>block})},contains:node=>node===block,
    getBoundingClientRect:()=>({left:0,top:0,width:500,bottom:600}),
    querySelectorAll(){assert.fail('Do not measure offscreen sections when a painted passage is available');},
    _readerChapterExtent:{unloadedScrollPosition(){assert.fail('A visible paragraph owns the reading anchor');}}};
  const panel={dataset:{paneId:'reader:painted',readerContentKey:'chapter'},classList:{contains:()=>false},querySelector:()=>content};
  const position=context.captureReaderScrollPositions(panel).get('reader:painted');
  assert.equal(position.blockID,'painted');assert.equal(position.anchorOffset,140);
}

// Real content-visibility containment prevents a paragraph's margin from
// collapsing. Measuring it as visible and then restoring auto shifts it 14px.
{
  const content={scrollTop:0,clientHeight:600,scrollHeight:2000,dataset:{chapterFullyLoaded:'true'},
    getBoundingClientRect:()=>({top:0}),querySelector:()=>section,querySelectorAll:()=>[section]};
  const section={dataset:{sectionId:'margin'},style:{contentVisibility:'auto'},querySelector:()=>null,
    getBoundingClientRect:()=>({top:(section.style.contentVisibility==='visible'?100:114)-content.scrollTop,height:200})};
  const panel={isConnected:true,dataset:{readerContentKey:'margin-chapter'},classList:{contains:()=>false},querySelector:()=>content};
  context.applyReaderScrollPosition(panel,{contentKey:'margin-chapter',sectionID:'margin',sectionOffset:0});
  assert.equal(content.scrollTop,114,'Restore against the final contained layout, including paragraph margins');
  assert.equal(section.getBoundingClientRect().top,0);
  assert.equal(section.style.contentVisibility,'auto');
  context.applyReaderScrollPosition(panel,{contentKey:'margin-chapter',sectionID:'margin',sectionOffset:0});
  assert.equal(content.scrollTop,114,'Repeated restores cannot accumulate a paragraph-margin drift');
}

// A restored tab stays anchored while nearby reserved chapter slots resolve,
// then wheel/key/pointer input immediately gives control back to the reader.
{
  const events=new EventTarget();let heightBefore=400;
  const content={scrollTop:0,clientHeight:600,scrollHeight:2000,dataset:{chapterFullyLoaded:'true'},
    addEventListener:(...args)=>events.addEventListener(...args),
    getBoundingClientRect:()=>({top:0}),querySelector:()=>section,querySelectorAll:()=>[section]};
  const section={dataset:{sectionId:'late'},style:{},querySelector:()=>null,
    getBoundingClientRect:()=>({top:heightBefore-content.scrollTop,height:200})};
  const panel={isConnected:true,dataset:{readerContentKey:'late-chapter'},classList:{contains:()=>false},querySelector:()=>content};
  const position={contentKey:'late-chapter',sectionID:'late',sectionOffset:150};
  context.applyReaderScrollPosition(panel,position,{retain:true});
  assert.equal(section.getBoundingClientRect().top,150);
  heightBefore+=43;context.restorePendingReaderScrollPosition(panel);
  assert.equal(section.getBoundingClientRect().top,150,'Late chapter geometry cannot move the restored passage');
  events.dispatchEvent(new Event('wheel'));assert.equal(content._readerPendingScrollPosition,undefined);
  content.scrollTop=321;heightBefore+=23;context.restorePendingReaderScrollPosition(panel);
  assert.equal(content.scrollTop,321,'User scrolling releases the retained anchor immediately');
}

frames.length = 0;
await context.renderSectionContent(changed, a, {sourceNavigation: true});
assert.equal(frames.length, 0, 'Explicit results skip the deferred section scroll; publication aligns the exact passage before paint.');

// A hidden Reader retains its passage anchor while other columns rerender.
const collapsed = panels[0];
collapsed.classList.contains = name => name === "is-collapsed";
collapsed.dataset.readerContentKey = positions.get("reader:a").contentKey;
collapsed._collapsedReaderPosition = positions.get("reader:a");
assert.deepEqual(context.captureReaderScrollPositions().get("reader:a"), positions.get("reader:a"));
const frameCount = frames.length;
context.restoreReaderScrollPositions(new Map([["reader:a", positions.get("reader:a")]]));
assert.equal(frames.length, frameCount, "Hidden Readers defer geometry restoration until expanded");
assert.deepEqual(collapsed._collapsedReaderPosition, positions.get("reader:a"));

// Indexed matches may only open the corpus revision that produced their targets.
{
  const savedFetch = context.fetchChapter, savedEmpty = context.emptyReader;
  const messages = [];
  context.emptyReader = (_content, title) => messages.push(title);
  context.chapterCache = new Map([["2:summary", {}], ["2:body", {}], ["other:summary", {}]]);
  let calls = 0;
  context.fetchChapter = async () => ({ sections, corpusRevision: ++calls === 1 ? "old" : "new" });
  windows.length = 0;
  const target = panel("reader:a", a);
  await context.renderSectionContent(target, a, { expectedCorpusRevision: "new" });
  assert.equal(calls, 2);
  assert.equal(windows.length, 1, "refreshed matching revision can hydrate");
  assert.deepEqual([...context.chapterCache.keys()], ["other:summary"], "evict only stale chapter cache");
  context.fetchChapter = async () => ({ sections, corpusRevision: "different" });
  windows.length = 0;
  await context.renderSectionContent(target, a, { expectedCorpusRevision: "new" });
  assert.equal(windows.length, 0, "wrong revision must never fetch bodies");
  assert.equal(messages.at(-1), "Code text changed");
  let resolveRefresh;
  calls = 0;
  context.fetchChapter = () => ++calls === 1 ? Promise.resolve({ sections, corpusRevision: "old" }) : new Promise(resolve => { resolveRefresh = resolve; });
  const pending = context.renderSectionContent(target, a, { expectedCorpusRevision: "new" });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(typeof resolveRefresh, "function");
  target.dataset.readerRenderToken = "newer-navigation";
  resolveRefresh({ sections, corpusRevision: "new" });
  await pending;
  assert.equal(windows.length, 0, "late revision refresh cannot hydrate over newer navigation");
  context.fetchChapter = savedFetch; context.emptyReader = savedEmpty;
}

// Deployment between manifest and window restarts from the new manifest once,
// resolving the selected section identity again rather than reusing old offsets.
{
  const savedFetch=context.fetchChapter, savedWindow=context.fetchChapterBodyWindow, savedEmpty=context.emptyReader;
  const selected={...a,sectionID:'s20'};
  const reordered=[...sections.filter(s=>s.id!=='s20')];reordered.splice(40,0,sections[20]);
  let manifests=0;const requested=[];
  context.fetchChapter=async()=>({sections:++manifests===1?sections:reordered});
  context.fetchChapterBodyWindow=async(_id,start,count,manifest)=>{
    requested.push(start);
    if(requested.length===1){const error=Error('deployment');error.code='CHAPTER_WINDOW_MISMATCH';throw error;}
    return{sections:manifest.sections.slice(start,start+count)};
  };
  const target=panel('reader:a',selected);
  await context.renderSectionContent(target,selected);
  assert.equal(manifests,2);assert.deepEqual(requested,[18,38]);
  assert.ok(target.content.children.some(child=>child.dataset.sectionId==='s20'));
  manifests=0;requested.length=0;const messages=[];
  context.emptyReader=(_content,title)=>messages.push(title);
  context.fetchChapter=async()=>({sections:++manifests===1?sections:sections.filter(s=>s.id!=='s20')});
  await context.renderSectionContent(target,selected);
  assert.deepEqual(requested,[18]);assert.equal(messages.at(-1),'Section changed');
  manifests=0;let failures=0;
  context.fetchChapter=async()=>({sections});
  context.fetchChapterBodyWindow=async()=>{failures++;const error=Error('continual deployment');error.code='CHAPTER_WINDOW_MISMATCH';throw error;};
  await assert.rejects(context.renderSectionContent(target,selected),{code:'CHAPTER_WINDOW_MISMATCH'});assert.equal(failures,2);
  context.fetchChapter=savedFetch;context.fetchChapterBodyWindow=savedWindow;context.emptyReader=savedEmpty;
}
console.log('Reader revision recovery passed: fresh manifest, recomputed target offsets, disappeared target guard and bounded retry.');

// Measuring a preceding skipped block can change the chosen anchor after the
// boundary search read it. Persist final geometry rather than its old bounds.
{
 let finalGeometry=false,selectedReads=0;
 const previous={dataset:{blockId:'previous'},getBoundingClientRect(){if(selectedReads)finalGeometry=true;return{top:-100,bottom:-1};}};
 const selected={dataset:{blockId:'selected'},getBoundingClientRect(){selectedReads++;return{top:finalGeometry?-53:-25,bottom:200};}};
 const section={dataset:{sectionId:'geometry'},getBoundingClientRect:()=>({top:-100,bottom:500}),querySelectorAll:()=>[previous,selected]};
 const content={scrollTop:1306,classList:{contains:()=>false},getBoundingClientRect:()=>({top:0}),querySelectorAll:()=>[section]};
 const fixture={dataset:{paneId:'reader:geometry',readerContentKey:'geometry'},classList:{contains:()=>false},querySelector:()=>content};
 assert.equal(context.captureReaderScrollPositions(fixture).get('reader:geometry').anchorOffset,-53,'A skipped-neighbor layout cannot introduce a cumulative tab-restoration shift');
}

// A closed Notebook Reader may finish laying out text after it reopens. Hold
// the saved passage offset through those changes, then yield to user input.
{
 let resize,extent=400,scroll=0,corrections=0;
 const events=new EventTarget();
 const panel={addEventListener:(...args)=>events.addEventListener(...args)};
 const target={isConnected:true,getBoundingClientRect:()=>({top:extent-scroll})};
 const content={isConnected:true,closest:()=>panel,querySelectorAll:()=>[target],getBoundingClientRect:()=>({top:0})};
 const position={sectionID:'kept',sectionOffset:-17};
 let frame;
 const watcher=vm.createContext({AbortController,requestAnimationFrame(fn){frame=fn;return 1;},cancelAnimationFrame(){frame=null;},
  ResizeObserver:class {constructor(fn){resize=fn;}observe(){}disconnect(){}},
  MutationObserver:class {observe(){}disconnect(){}},
  applyReaderScrollPosition:(_panel,saved)=>{assert.equal(saved,position);scroll=extent-saved.sectionOffset;corrections++;}});
 vm.runInContext(actual('watchReaderSourcePosition'),watcher);
 watcher.watchReaderSourcePosition(content,target,position);assert.equal(scroll,417);
 extent+=55;resize();assert.equal(scroll,417);frame();assert.equal(scroll,472);assert.equal(corrections,2);
 events.dispatchEvent(new Event('wheel'));extent+=80;resize();assert.equal(scroll,472,'User scrolling ends automatic anchor correction');
}
console.log('Reopened Notebook Reader anchor passed: late layout preserves the exact passage offset until user input.');
