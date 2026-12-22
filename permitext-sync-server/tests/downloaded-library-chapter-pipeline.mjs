import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";
import { offlineReference } from "../public/ashrae-citation.js";

const worker = await readFile(new URL("../public/downloaded-library-worker.js", import.meta.url), "utf8");
const extract = (from, to) => worker.slice(worker.indexOf(from), worker.indexOf(to, worker.indexOf(from)));
const source = extract("async function fetchResponse", "const digest =") +
  extract("async function chapterDownload", "async function saveChapter");
const pin = "expectedPublicCorpusRevision=fixture";
const catalog = [1, 2, 3, 4, 5, 32000013].map(id => ({ id, codeVersion: "edition" }));
const tick = () => new Promise(resolve => setImmediate(resolve));

for (const mode of ["success", "oversize", "revision", "cancel", "write-error"]) {
  const controller = new AbortController();
  const requests = [], commits = [], progress = [], aborted = [];
  let release;
  const gate = new Promise(resolve => { release = resolve; });
  async function fetch(path, { signal }) {
    const url = new URL(path, "https://fixture.invalid");
    const id = Number(url.pathname.split("/").pop()), params = url.searchParams;
    assert.equal(params.get("expectedPublicCorpusRevision"), "fixture");
    const chapter = { id, bodyContract: 2, codeVersion: "edition", corpusRevision: "rev" + id };
    const ok = () => ({ ok: true, json: () => ({ chapter }) });
    if (!params.has("include")) {
      requests.push(id);
      if (id === 1) await gate;
      if (mode === "cancel" || (id === 4 && ["revision", "write-error"].includes(mode))) {
        return new Promise((_, reject) => signal.addEventListener("abort", () => {
          aborted.push(id);
          reject(signal.reason);
        }, { once: true }));
      }
      chapter.sections = Array.from({ length: id === 32000013 ? 1 : 101 }, (_, i) => ({
        id: id === 32000013 ? 33000362 : i + 1
      }));
      return ok();
    }
    assert.notEqual(id, 32000013, "Never request offline ASHRAE bodies");
    assert.equal(params.get("expectedCorpusRevision"), chapter.corpusRevision);
    const start = Number(params.get("bodyStart")), limit = Number(params.get("bodyLimit"));
    if (mode === "oversize" && start === 50 && limit === 50) return { ok: false, status: 413 };
    if (mode === "revision" && id === 2) chapter.corpusRevision = "changed";
    const end = Math.min(101, start + limit);
    chapter.bodyRange = { start, end, total: 101 };
    chapter.sections = Array.from({ length: end - start }, (_, i) => ({ id: start + i + 1, blocks: [start + i] }));
    return ok();
  }
  const { downloadChapters } = vm.runInNewContext(source + "\n({ downloadChapters })",
    { AbortController, fetch, clearTimeout, setTimeout, offlineReference });
  const run = (async () => {
    for await (const chapter of downloadChapters(catalog, pin, controller.signal,
      (summary, end) => progress.push([summary.id, end]))) {
      if (mode === "write-error") throw Error("quota");
      if (chapter.id === 32000013) assert.match(chapter.sections[0].blocks[0].plainText, /nyc\.gov/);
      else assert.deepEqual(Array.from(chapter.sections, s => s.blocks[0]), Array.from({ length: 101 }, (_, i) => i));
      commits.push(chapter.id);
    }
  })();
  await tick();
  assert.deepEqual(requests, [1, 2, 3, 4]);
  assert.deepEqual(commits, []);
  assert.deepEqual(progress, [], "A later chapter cannot advance the current progress");
  release();
  if (mode === "cancel") {
    await tick();
    controller.abort();
    await assert.rejects(run, { name: "AbortError" });
    assert.equal(aborted.length, 4);
    assert.deepEqual(commits, []);
  } else if (mode === "revision" || mode === "write-error") {
    await assert.rejects(run, mode === "revision" ? /Incomplete chapter/ : /quota/);
    assert.deepEqual(aborted, [4]);
    assert.deepEqual(commits, mode === "revision" ? [1] : []);
  } else {
    await run;
    assert.deepEqual(commits, catalog.map(c => c.id));
    assert.deepEqual(progress.filter(([id]) => id === 1).map(([, end]) => end),
      mode === "oversize" ? [50, 75, 100, 101] : [50, 100, 101]);
  }
}
console.log("Ordered chapter downloads passed: overlap, bounded reads, range fallback, cancellation, failure and citation-only ASHRAE.");
