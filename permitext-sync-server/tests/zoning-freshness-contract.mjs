import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { evaluateZoningFreshness } from "../zoning-freshness.mjs";

const sourceManifest = JSON.parse(await readFile(new URL(
  "../../NYC CC APP/permitext/Resources/CodeContent/authored/new-york-city/2026-zoning-resolution/source-manifest.json", import.meta.url
)));
const homepage = date => `<p>All text changes approved by the city council as of ${date}</p>`;
const check = (date, source = sourceManifest) => evaluateZoningFreshness({
  homepageHTML: homepage(date), sourceManifest: source, retrievedAt: "2026-12-11T20:00:00Z"
});

const current = check("Nov 19, 2026");
assert.equal(current.status, "current");
assert.equal(current.corpusFresh, true);
assert.equal(current.importedTextChangesThrough, "2026-11-19");
assert.equal(current.officialTextChangesThrough, "2026-11-19");
assert.equal(current.adoptedSupplementCount, 0);
assert.equal(current.consolidatedAdoptionCount, 4);
assert.equal(check("Dec 10, 2026").status, "stale");
assert.equal(check("Nov 12, 2026").status, "source-behind-contract");
assert.equal(check("Nov 19, 2026", { ...sourceManifest,
  adoptedAmendments: sourceManifest.adoptedAmendments.filter(item => item.resolution !== 752) }).status, "incomplete-import");
assert.equal(check("Nov 19, 2026", { ...sourceManifest, textChangesThrough: "2026-11-12" }).corpusFresh, false);
assert.throws(() => evaluateZoningFreshness({ homepageHTML: "<p>No source date</p>" }), /valid text-change date/i);
console.info("Zoning freshness contract passed.");
