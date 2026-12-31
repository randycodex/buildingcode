import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";

const source = await readFile(new URL("../public/app.js", import.meta.url), "utf8");
const functions = ["readerLibraryGroups", "readerLibraryLabel", "readerCodeOptionLabel"].map(name => {
  const start = source.indexOf("function " + name + "(");
  assert.ok(start >= 0);
  return source.slice(start, source.indexOf("\n}", start) + 2);
});
const { options, groups, label } = vm.runInNewContext([
  source.slice(source.indexOf("const codeOptions = ["), source.indexOf("function researchCodeEdition(")),
  ...functions,
  "({ options: codeOptions, groups: readerLibraryGroups(), label: readerLibraryLabel })"
].join("\n"), { historicalConstructionSyncCodeVersion: "2014", defaultSyncCodeVersion: "2022",
  codeOptionVersion: code => code.codeVersion || "2022" });
assert.deepEqual([...groups.keys()], ["Construction Codes", "Specialty Codes", "Zoning & Planning", "Administrative & Regulatory"]);
assert.deepEqual([...groups.values()].map(rows => rows.map(row => row.prefix).join(" ")), [
  "BC PC MC FGC BC PC MC FGC BC68 EBC", "ECC EC FC HMC", "ZR T25", "T28 AC AC LL T24 T26"
]);
const books = [...groups.values()].flat();
assert.equal(books.length, 22);
assert.ok(options.every(option => books.filter(book => book === option).length === 1));
assert.equal(new Set(books.map(label)).size, 22);
assert.equal(label(books[0]), "Building Code (2022)");
assert.equal(label(books[4]), "Building Code (2014)");
assert.match(label(books[9]), /effective July 17, 2027/);
console.log("All 22 Reader choices retain their original source identity in four groups.");
