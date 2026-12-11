# NYC Zoning Resolution source snapshot

This package uses the [NYC Department of City Planning Online Zoning Resolution](https://zr.planning.nyc.gov/). The consolidated site and this package cover adopted text changes through November 19, 2026. The sources were checked December 11, 2026 in New York.

- The November 19 update affects the Appendix F index and Appendix F – Queens. It replaces Queens Community District 6 Map 4 and adds Map 6. Council Resolutions 754 and 752 are the respective adoption records.
- The November 12 wording, footnotes and maps already in this package were checked against the newly consolidated site. The earlier verified Council transcriptions retain their passage IDs and list labels. Council Resolutions 736 and 737 remain in `docs/source-evidence/zoning`.
- Coverage includes 14 articles, 101 numbered chapters, 16 appendix pages, 4,156 section and appendix records, 322 tables, 674 current local assets and six retained historical assets.
- The separate DCP amendment-history endpoint remains unreliable. There are 111 recorded history gaps. Prior verified events were retained and the two November 19 resolutions are cited directly. Details and checksums are in `source-manifest.json`.
- The DCP complete PDF archive was dated September 21, 2026. The live HTML and adopted Council records were used for the November 19 changes. The two new JPEGs were extracted from the official Queens appendix with their bytes intact.
- Canonical section and edition IDs are shared across Reader, Search, saved sections, Notes, Projects, and Research. Per-section snapshot labels retain the date of the captured content.
