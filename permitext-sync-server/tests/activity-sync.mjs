import assert from 'node:assert/strict';
import {readFile, writeFile, mkdtemp, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {execFileSync} from 'node:child_process';
import {bindReturnSyncChecks, observeSyncPolicy, syncInterval} from '../public/return-sync.js';
import {syncSeconds, summarizeSync, instrumentNeon, authenticatedSync, recordCheck, withSyncUsage, finishSyncUsage, syncUsageReport} from '../sync-usage.mjs';

const tick = () => new Promise(resolve => setImmediate(resolve));
const window = new EventTarget(), document = new EventTarget();
let time = 0, requests = 0, focused = true, fail = false;
document.visibilityState = 'visible';
document.hasFocus = () => focused;
const stop = bindReturnSyncChecks({window, document, now:()=>time, context:()=>'session',
  eligible:()=>true, check:async()=>{ requests++; return !fail; }});
for (let i=1; i<=7200; ++i) {
  time += 1000;
  document.dispatchEvent(new Event('wheel'));
  document.dispatchEvent(new Event('keydown'));
  await tick();
}
assert.equal(requests,80,'Two hours at 90 seconds, even with overlapping triggers');
time += 3600000;
await tick();
assert.equal(requests,80,'An idle hour adds no requests');
focused=false;
document.dispatchEvent(new Event('keydown'));
await tick();
assert.equal(requests,80);
focused=true;
window.dispatchEvent(new Event('focus'));
window.dispatchEvent(new Event('online'));
await tick();
assert.equal(requests,81);
observeSyncPolicy('0');
time += 1000000;
window.dispatchEvent(new Event('focus'));
await tick();
assert.equal(requests,81);
for (const invalid of ['', '1', '-2', '3601', null]) observeSyncPolicy(invalid);
assert.equal(syncInterval(),0);
observeSyncPolicy('300');
window.dispatchEvent(new Event('focus'));
await tick();
time+=200000;
window.dispatchEvent(new Event('focus'));
await tick();
assert.equal(requests,82);
observeSyncPolicy('90');
fail=true;
for (const delta of [10000,11000,20000,31000,30000]) {
  time+=delta; window.dispatchEvent(new Event('focus')); await tick();
}
assert.equal(requests,85,'Failed checks wait 30 then 60 seconds');
stop();
assert.equal(syncSeconds('0'),0);
assert.equal(syncSeconds('59'),90);
assert.equal(syncSeconds('3600'),3600);
assert.equal(syncSeconds('3601'),90);

const config = {fetchFunction:async()=>true};
instrumentNeon(config);
const fake = {method:'POST', headers:{'content-length':'12'}};
await Promise.all(['private-a','private-b','private-a'].map((name,i) => withSyncUsage('sync/checkpoint',fake, async()=>{
  authenticatedSync(name);
  await config.fetchFunction('',{body:'{"queries":[{},{}]}'});
  recordCheck(i === 1);
  await tick();
  await finishSyncUsage(fake,{statusCode: i===2 ? 503 : 200},'abcd');
})));
const report = await syncUsageReport();
assert.equal(report.accounts.length,2);
assert.deepEqual(report.total,{requests:3,checks:2,unchanged:1,failures:1,bytes:48,queries:6});
assert.ok(!JSON.stringify(report).includes('private-'));
const cost=summarizeSync(report.accounts,{perMillion:1,perGB:1,perMillionQueries:1});
assert.equal(cost.maximum,cost.accounts[0].estimate);
assert.equal(cost.average,cost.estimate/2);
assert.ok(Math.abs(cost.estimate-0.000009048)<1e-12);

if(process.platform==='darwin'){
  const models = await readFile(new URL('../../NYC CC APP/permitext/Models/CodeModels.swift',import.meta.url),'utf8');
  const gate = models.slice(models.indexOf('struct ActivitySyncGate'),models.indexOf('enum BundledCodeContentKind'));
  const dir = await mkdtemp(join(tmpdir(),'pc-activity-'));
  try {
    const file=join(dir,'main.swift');
    await writeFile(file,'import Foundation\n'+gate+`
var active = ActivitySyncGate()
var checks = 0
for t in 0..<7200 {
    if active.begin(returning:false,now:Double(t),interval:90) { checks += 1 }
}
precondition(checks == 80)
precondition(!active.begin(returning:true, now:7300, interval:0))
precondition(active.begin(returning:true, now:7300, interval:90))
precondition(!active.begin(returning:true, now:7305, interval:90))
active.finish(success:false,now:7300)
precondition(!active.begin(returning:true,now:7329,interval:90))
precondition(active.begin(returning:true,now:7330,interval:90))
active.finish(success:false,now:7330)
precondition(!active.begin(returning:true,now:7370,interval:90))
precondition(active.begin(returning:true,now:7390,interval:90))
`);
    execFileSync('xcrun',['swift',file], {stdio:'inherit'});
  } finally { await rm(dir,{recursive:true,force:true}); }
}
console.log('Activity sync checks passed for foreground, idle, overlap, backoff, server pause and per-user traffic.');

// A switch during an in-flight check must service the new workspace once.
// A stale failure must not force the new workspace into backoff.
{
  let key = 'one', release;
  const seen = [];
  const dispose = bindReturnSyncChecks({window,document,now:()=>time,context:()=>key,eligible:()=>true,
    check:async()=>{
      seen.push(key);
      if(key==='one')return new Promise(resolve=>{release=resolve;});
      return true;
    }});
  time+=10000;
  window.dispatchEvent(new Event('focus'));
  await tick();
  key='two';
  document.dispatchEvent(new Event('permitext:sync-project'));
  release(false);
  await tick();
  assert.deepEqual(seen,['one','two']);
  dispose();
}

// The WKWebView can be first responder while the user is only reading.
// Exercise the actual focus predicate used before and after downloading a Note.
{
  const {runInNewContext} = await import('node:vm');
  const views = new URL('../../NYC CC APP/permitext/Views/', import.meta.url);
  const editor = await readFile(new URL('NotebookDocumentEditor.swift', views), 'utf8');
  const notebook = await readFile(new URL('NotebookView.swift', views), 'utf8');
  const script = editor.match(/func permitsRemoteRefresh\(\)[\s\S]*?let script = """([\s\S]*?)"""/)[1];
  const permits = (tag, editable = false, childFocused = false) => runInNewContext(script, {
    document: {
      activeElement: tag && {isContentEditable: editable, matches: selector => selector.split(', ').includes(tag)},
      querySelector: selector => selector === '[contenteditable="true"]:focus-within' && childFocused
    }
  });
  assert.equal(permits('body'), true);
  assert.equal(permits(null), false);
  assert.equal(permits('div', true), false);
  assert.equal(permits('button', false, true), false);
  for (const tag of ['input', 'textarea', 'select']) assert.equal(permits(tag), false);
  assert.match(notebook, /remote > original, await documentEditor\.permitsRemoteRefresh\(\)[\s\S]*?await library\.notebookCard\([\s\S]*?if automatic \|\| \(hasLoaded && !currentDraft\.hasUnsynchronizedChanges && !forceNetwork\) \{\s+guard await documentEditor\.permitsRemoteRefresh\(\)[\s\S]*?!currentDraft\.hasUnsynchronizedChanges/);
}

// A hardware keyboard can make SwiftUI focus the title on opening a Note.
// Unchanged titles should not block body refresh or reset the selection.
{
  const source = await readFile(new URL('../../NYC CC APP/permitext/Views/NotebookView.swift', import.meta.url), 'utf8');
  const gate = source.slice(source.indexOf('private var canRefreshCleanNote'), source.indexOf('private func checkRemoteVersion'));
  assert.match(gate, /!currentDraft\.hasUnsynchronizedChanges/);
  assert.doesNotMatch(gate, /isTitleFocused/);
  assert.match(source, /guard !isTitleFocused \|\| card\.title == title else \{ return \}/);
  assert.match(source, /if title != card\.title \{ title = card\.title \}/);
}

{
  const source = await readFile(new URL('../../NYC CC APP/permitext/Views/NotebookView.swift', import.meta.url), 'utf8');
  const watcher = source.slice(source.indexOf('.task(id: scenePhase == .active && isEditorVisible)'), source.indexOf('.onReceive(NotificationCenter.default.publisher(for: ActivitySyncGate.activity))'));
  assert.match(watcher, /Task.sleep[\s\S]*!Task.isCancelled, scenePhase == .active, isEditorVisible[\s\S]*ActivitySyncGate.interval > 0, canRefreshCleanNote[\s\S]*permitsRemoteRefresh[\s\S]*checkRemoteVersion/);
  assert.match(source, /private var canRefreshCleanNote: Bool \{\s*scenePhase == .active && UIApplication.shared.isProtectedDataAvailable/);
}

{
  const {runInNewContext} = await import('node:vm');
  const src = await readFile(new URL('../../NYC CC APP/permitext/Views/NotebookDocumentEditor.swift',import.meta.url),'utf8');
  let time=0, collapsed=true;
  const document=new EventTarget();
  document.activeElement={isContentEditable:true};
  document.getSelection=()=>({isCollapsed:collapsed});
  const context={document,performance:{now:()=>time}};
  runInNewContext(src.match(/let idleCaretScript = """([\s\S]*?)"""/)[1],context);
  const check=()=>runInNewContext(src.match(/func permitsRemoteRefresh\(\)[\s\S]*?let script = """([\s\S]*?)"""/)[1],context);
  assert.equal(check(),false);
  time+=10001;
  assert.equal(check(),true);
  for (const [start,end] of [['compositionstart','compositionend'],['pointerdown','pointerup']]) {
    document.dispatchEvent(new Event(start));time+=20000;
    assert.equal(check(),false);
    document.dispatchEvent(new Event(end));time+=11000;
    assert.equal(check(),true);
  }
  collapsed=false;
  assert.equal(check(),false);
}

// A whole-document replacement maps an active caret to the end and can
// scroll the editor. Only a previously confirmed idle caret may be released.
{
  const {runInNewContext} = await import('node:vm');
  const src = await readFile(new URL('../../NYC CC APP/permitext/Views/NotebookDocumentEditor.swift',import.meta.url),'utf8');
  const script = src.match(/func releaseIdleCaretForUpdate\(\)[\s\S]*?let script = """([\s\S]*?)"""/)[1];
  let idle=false, focused=true;
  const document={activeElement:{isContentEditable:true,matches:()=>false,blur(){focused=false;}},querySelector:()=>focused};
  const release=()=>runInNewContext(script,{document,permitextIdleCaret:()=>idle});
  assert.equal(release(),false);
  assert.equal(focused,true);
  idle=true;
  assert.equal(release(),true);
  assert.equal(focused,false);
}
