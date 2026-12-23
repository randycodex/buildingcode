import {createHash} from 'node:crypto';
import * as library from '../../../../permitext-sync-server/enacted-code-content.mjs';
const source=library.researchEdition ?? library;
const hash=x=>createHash('sha256').update(JSON.stringify(x)).digest('hex');
const catalog=await source.enactedSectionCatalog();
const sections=catalog.filter(x=>['ECC','EC'].includes(x.codePrefix));
const bodies=[];
for(const row of sections) bodies.push(hash(await source.enactedSection(row.id)));
console.log(JSON.stringify({catalog:hash(catalog),chapters:hash(await source.enactedChapterIndex()),index:hash([...await source.enactedSearchIndex()]),bodies:hash(bodies),count:sections.length},null,2));
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const baseline=JSON.parse(await readFile(new URL('./research-before.json',import.meta.url)));
assert.deepEqual({catalog:hash(catalog),chapters:hash(await source.enactedChapterIndex()),index:hash([...await source.enactedSearchIndex()]),bodies:hash(bodies),count:sections.length},baseline);
const publicRows=(await library.enactedSectionCatalog()).filter(x=>String(x.chapterID)==='32000013');
assert.equal(publicRows.length,32);
for(const row of publicRows) {
  assert((await library.enactedSection(row.id)).blocks[0].html.includes('/2025nyc_ashrae.pdf#page='));
  if(Number(row.id)>=33000362) assert.equal(await source.enactedSection(row.id),null);
}
