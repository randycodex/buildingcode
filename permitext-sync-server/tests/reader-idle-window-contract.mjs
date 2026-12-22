import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";

const source = await readFile(new URL("../public/app.js", import.meta.url), "utf8");
const start = source.indexOf("async function progressivelyRenderReaderChapter(");
const hydrate = source.slice(start, source.indexOf("\n}", start) + 2);
const tick = () => new Promise(resolve => setImmediate(resolve));

for (const mode of ["idle", "hidden", "data-saver", "ashrae", "close", "navigate", "scroll", "miss"]) {
  let timer, idle, onScroll, foreground, resolveWarm, rejectWarm;
  const warm = new Promise((resolve, reject) => { resolveWarm = resolve; rejectWarm = reject; });
  const calls = [], commits = [];
  const status = { dataset: {}, isConnected: true, setAttribute() {}, remove() {} };
  const content = {
    clientWidth: 600, clientHeight: 500, append() {}, removeEventListener() {},
    addEventListener(name, callback) { if (name === "scroll") onScroll = callback; }
  };
  const panel = { isConnected: true, classList: { contains: () => false }, dataset: { readerRenderToken: "a" } };
  const extent = {
    loadedCount: 5,
    nextWindow(limit, threshold, ahead) {
      assert.equal(limit, 12);
      if (ahead) {
        assert.equal(threshold, 0);
        assert.equal(ahead, 1500);
        return { start: 5, end: 17 };
      }
      return foreground;
    },
    replace(first, nodes) { commits.push([first, nodes.length]); foreground = null; }
  };
  const context = vm.createContext({
    AbortController, document: { hidden: mode === "hidden", createElement: () => status },
    window: {
      setTimeout(fn) { timer = fn; return 1; }, clearTimeout() { timer = null; },
      requestIdleCallback(fn) { idle = fn; return 2; }, cancelIdleCallback() { idle = null; },
      navigator: { connection: { saveData: mode === "data-saver" } }
    },
    ResizeObserver: class { observe() {} disconnect() {} },
    requestAnimationFrame: fn => setImmediate(fn), cancelAnimationFrame: clearImmediate,
    readerProgressiveSectionBatchSize: 12, readerPanelIntersectsTrack: () => true,
    createReaderChapterExtent: () => extent, restorePendingReaderScrollPosition() {},
    updateReaderScrollIndicator() {}, readerSectionWithWindowBody: s => s,
    renderReaderChapterSection: () => ({}),
    fetchChapterBodyWindow: async (_, first, count, manifest, { signal }) => {
      calls.push({ first, count, signal });
      return calls.length === 1 ? warm : {};
    }
  });
  vm.runInContext(hydrate, context);
  const reader = { chapterID: mode === "ashrae" ? 32000013 : 10 };
  await context.progressivelyRenderReaderChapter(panel, reader, content, Array(100).fill({}), new Map(), 0, 5, "a", {});
  assert.equal(calls.length, 0, "Initial rendering is never blocked by the idle request");
  const scheduled = timer?.();
  if (["hidden", "data-saver", "ashrae"].includes(mode)) {
    assert.equal(calls.length, 0);
    continue;
  }
  assert.equal(calls.length, 1);
  assert.equal(status.hidden, true);
  if (mode === "close") {
    content._readerProgressiveCleanup();
    assert.equal(calls[0].signal.aborted, true);
  }
  if (mode === "scroll") {
    foreground = { start: 60, end: 72 };
    onScroll();
    await tick();
    assert.deepEqual(commits, [[60, 12]], "A jump cannot wait for speculative I/O");
    panel.dataset.readerRenderToken = "b";
  }
  if (mode === "miss") rejectWarm(Error("offline"));
  else resolveWarm({});
  await scheduled;
  if (mode === "navigate") panel.dataset.readerRenderToken = "b";
  idle?.();
  await tick();
  if (mode === "miss") {
    assert.equal(status.hidden, true);
    foreground = { start: 5, end: 17 };
    onScroll();
    await tick();
  }
  const expected = mode === "scroll" ? [[60, 12]] : ["idle", "miss"].includes(mode) ? [[5, 12]] : [];
  assert.deepEqual(commits, expected, mode);
  assert.equal(calls.length, ["scroll", "miss"].includes(mode) ? 2 : 1);
  content._readerProgressiveCleanup();
}
console.log("Reader idle window passed: one bounded read, exclusions, navigation, foreground priority and recovery.");
