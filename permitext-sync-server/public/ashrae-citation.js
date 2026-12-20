// Stable specialty section IDs and printed start pages in the 2025 NYC edition.
const pages = new Map([
  [33000362, 2],
  [33000363, 2],
  [33000049, 2],
  [33000050, 35],
  [33000051, 41],
  [33000052, 63],
  [33000053, 94],
  [33000054, 107],
  [33000364, 130],
  [33000055, 132],
  [33000056, 133],
  [33000057, 137],
  [33000058, 141],
  [33000059, 171],
  [33000060, 183],
  [33000061, 188],
  [33000062, 208],
  [33000063, 225],
  [33000365, 231],
  [33000366, 286],
  [33000367, 288],
  [33000368, 296],
  [33000369, 298],
  [33000064, 302],
  [33000370, 308],
  [33000371, 347],
  [33000065, 357],
  [33000372, 361],
  [33000373, 369],
  [33000374, 375],
  [33000066, 397],
  [33000067, 403],
]);
const documentURL = 'https://www.nyc.gov/assets/buildings/codes-pdf/energy_code_2025/2025nyc_ashrae.pdf';

export function ashraeCitation(section) {
  const page = pages.get(Number(section.sectionID ?? section.id));
  if (!page && Number(section.chapterID) !== 32000013 &&
      !/^ASHRAE$/i.test(section.chapterNumber ?? section.chapter) &&
      !/^ASHRAE-/i.test(section.sectionNumber)) return null;
  const url = documentURL + (page ? '#page=' + page : '');
  const label = '2025 NYC ASHRAE 90.1 · NYC Department of Buildings' + (page ? ' · page ' + page : '');
  return {url, label, text: label + '\n' + url};
}

export function offlineReference(section) {
  const {url, label, text} = ashraeCitation(section);
  return {...section, plainText: text, previewText: text, officialText: text,
    blocks: [{kind: 'html', id: 'specialty-' + section.id + '-block-001',
      plainText: text, html: '<p><a href="' + url + '">' + label + '</a></p><p>Connect to read this section.</p>'}]};
}
