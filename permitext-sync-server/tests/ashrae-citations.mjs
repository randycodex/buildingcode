import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {ashraeCitation, offlineReference} from '../public/ashrae-citation.js';
import {prepareSavedEvidenceItems, savedExportSourceText} from '../report-evidence.mjs';
import {reportItemPreview} from '../report-presentation.mjs';

const base = new URL('../../NYC CC APP/permitext/Resources/CodeContent/authored/new-york-city/2025-specialty-codes/', import.meta.url);
const chapter = await readFile(new URL('chapters/32000013.html',base),'utf8');
const ids = [...chapter.matchAll(/id="section-(\d+)"/g)].map(m=>m[1]);
assert.equal(ids.length,32);
for (const id of ids) {
  const body = JSON.parse(await readFile(new URL('prepared/sections/'+id+'.json',base),'utf8'));
  const citation = ashraeCitation({id});
  assert.equal(citation.url,body.blocks[0].html.match(/href="([^"]+)"/)[1]);
  const offline = offlineReference(body);
  assert.equal(offline.officialText,citation.text);
  assert.equal(offline.previewText,citation.text);
  assert.equal(offline.blocks.length,1);
  assert.equal(savedExportSourceText(body),citation.text);
  for (const blockID of ['', body.blocks[0].id]) {
    const {items} = await prepareSavedEvidenceItems({
      selections:[{sectionID:id,codeVersion:'test',blockID,notes:[{label:'Selected words',body:'Keep my note'}]}],
      resolveSource:async()=>({section:{id,codePrefix:'ECC',sectionNumber:body.sectionNumber,title:body.title},
        body,source:{canonicalEdition:'test',editionLabel:'2025 NYC Energy Conservation Code'}})
    });
    assert.equal(items[0].passageText,citation.text);
    assert(!items[0].figures && !items[0].tables.length);
    assert(JSON.stringify(items).includes('Keep my note'));
    assert(!JSON.stringify(items).includes('Selected words'));
    const old={...items[0],passageText:'Stored passage',figures:[{text:'Stored passage'}]};
    assert.equal(reportItemPreview(old)[0].text,citation.text);
    assert.equal(old.passageText,'Stored passage');
  }
}
assert.equal(ashraeCitation({id:33000068,sectionNumber:'C401'}),null);
assert.equal(savedExportSourceText({id:33000068,blocks:[{plainText:'Unrelated provision'}]}),'Unrelated provision');
console.log('32 section and paragraph references, export links, old evidence, comments and unrelated source controls passed.');
