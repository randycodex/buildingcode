import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
const webClient = await readFile(new URL("../public/app.js", import.meta.url), "utf8");
const start = webClient.indexOf("async function openSourceInReader(");
const end = webClient.indexOf("\n}", start);
assert.ok(start >= 0 && end > start);
const sourceOpening = webClient.slice(start, end + 2);
assert.match(sourceOpening, /candidate.sourceAnchorPaneID === anchorPaneID\) && readerMatchesSource\(candidate, detail\)/);
assert.match(sourceOpening, /find\(readerIsClearlyAvailable\)/);
assert.match(sourceOpening, /if \(isProAccount\(\) \|\| state\.readers\.length < 1\)/);
assert.match(sourceOpening, /options\.sourceSurface === "search"/);
assert.match(sourceOpening, /confirmSearchReaderReplacement/);
assert.match(sourceOpening, /const confirmed = await confirmSearchReaderReplacement[\s\S]*?if \(!confirmed \|\| !navigationIsCurrent\(\)\) return null;[\s\S]*?reader = replacement/,
  "Reader replacement must stop on either cancellation or a stale navigation before assignment.");
assert.match(webClient, /Free includes one Reader and it is in use/);
assert.doesNotMatch(webClient, /The other Reader will stay unchanged/);
assert.match(webClient, /function updateLinkedReaderForSearch[\s\S]*?if \(!reader\) return null;[\s\S]*?Object\.assign\(reader, readerFieldsForSectionDetail\(detail, overrides\)\)/);

assert.doesNotMatch(webClient, /function saveReaderPassage\(|function createSearchResultSaveButton\(/);
console.log("Reader source opening and retired save actions passed.");
