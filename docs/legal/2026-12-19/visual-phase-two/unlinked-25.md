# Internal review of 25 unlinked 2022 image copies

Keep all 25. There is no evidence of a missing chapter illustration that these copies need to fill. Each has a distinct linked counterpart with one resolved occurrence. The files total 2,027,219 bytes. None matches its counterpart byte for byte. No commercial clearance or removal decision follows from similarity.

[File-level comparisons and official page links](unlinked-25.tsv) · [Rights register](rights.tsv) · [Internal exceptions](../internal-exceptions.tsv)

| Code | Identical decoded RGBA | Different pixels |
|---|---:|---:|
| Plumbing | 10 | 1 |
| Fuel Gas | 1 | 10 |
| Mechanical | 0 | 3 |
| Total | 11 | 14 |

The 25 exclude four alternate Plumbing and four alternate Fuel Gas files already covered by internal exceptions. Together these account for all 33 images with zero resolved HTML uses in the 2022 inventory.

## Findings and priorities

1. **Preserve the 14 distinct renderings.** The PNG copies and linked JPEGs have equal dimensions but different decoded pixels. Compression may explain some differences. Do not assume technical equivalence. Start any further comparison with Fuel Gas equations 4-1 and 4-2, then the remaining diagrams. Keep the existing chapter choices. No repair of an active broken reference was indicated.
2. **Keep the 11 pixel matches available.** Their filename stems resolve to existing PNG files through prepared/images.json. Confirm whether saved references or older clients use these identifiers before considering any packaging exclusion. Matching pixels establish neither permission nor identical metadata.
3. **Check prior clients before changing distribution.** The other 14 stem entries point to absent JPGs. ContentBlockView.swift can probe a PNG with the same stem if manifest lookup fails. The active reader sources contain no corresponding stem requests. Do not redirect these aliases to different artwork without an actual failing lookup and a verified target.

## Evidence and limits

* Compared dimensions, SHA-256 and decoded RGBA against the paired assets from provenance.tsv. Checked resolved paths in the native corpus inventory. Scanned the active permitext source, prepared JSON and HTML and server source for the 25 literal stems separately from manifest metadata. No matches outside the excluded manifests in those scanned text formats. Verified hashes and searched all 724 local downloaded-library parts, including the decompressed reader indexes. No matching stem appeared.
* The Xcode project includes permitext/Resources/CodeContent. The separate NYCCCApp source tree contains references to every stem in older HTML and prepared sections. Its same-named PNGs are all one identical 68-byte, 1×1 file that fails PNG IDAT checksum verification. They are unsuitable as recovery sources. The legacy alias column records existence at the alias filename only.
* Each web manifest entry and local readCodeAsset response matched the recorded hash. The offline worker discovers assets from chapter image IDs and HTML. Manifest inclusion alone does not establish offline cache use. This audit covers local source and generated data. It does not establish production traffic, installed-device contents, prior-client caches, private saved reports or shared links.
* No image, alias, chapter, app, export, cache or deployment was changed. All holds are internal review records. For rights inquiries, use the linked source pages and existing provenance leads. Original artist and permission scope remain unverified for these copies.
