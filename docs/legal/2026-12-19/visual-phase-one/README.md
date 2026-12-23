# Phase 1 — image preservation and rights inventory

This snapshot records the local library after editorial reconciliation. It establishes file identity and distribution exposure. Every permission decision is still pending.

Run `python3 -B Tools/visual_baseline.py` at the repository root to reproduce the checks without writing. The SHA-256 of SHA256SUMS at capture is `b3bddb6e0516dad8441edc4ec2162fbe98b124da027e4619c663c4dde6a6d2dd`. Keep this snapshot separate from later revisions. Do not rerun creation over existing evidence.

- [Assets](assets.tsv) lists 1,356 standalone images and 22 embedded zoning images, with 1,372 distinct byte hashes. The two original stylesheets remain covered by [source hashes](sources.json). Collection URLs do not establish an exact legislative source.
- [Occurrences](occurrences.tsv) lists 1,414 image tags across the source chapters, including mirrors and 95 inside tables. Join target to asset. Headings, nearby text, alt text and captions are discovery aids, not verified section assignments. Check the printed figure number and caption on the official page.
- [Aliases](aliases.tsv) tracks 2,762 lookup keys. 673 targets in the 2022 lookup file are absent by exact path. These include numbered copies and unused mappings. This is not a count of missing figures.
- [Rights register](rights.tsv) is a working copy. Preserve the asset and hash columns. Add instrument, page, basis, credit, use-specific decision, reviewer, date and evidence only after review. Blank means unverified. The checksum file covers the fixed inventory, not the editable decisions.

## Distribution findings

The local web asset manifest includes every standalone image with matching package and hash. Its revision matches the download manifest. All 39 assets without a resolved HTML occurrence (33 construction and six historical zoning) are included. The iOS project bundles CodeContent. The offline web cache fetches referenced assets on demand or during download preparation. Embedded graphics travel with HTML. These are potential distribution paths, not proof a specific device downloaded or rendered a figure. Test actual builds, exports, sharing, marketing and research uses before clearance.

## Review queue

1. Check 36 unresolved mirror occurrences in 2022 K, K1–K3, R and S against the primary chapter and DOB pages. They represent 24 distinct source filenames. Same-position hints are unverified. Do not repair by order alone. Review the 159 resolved aliases and 33 files without a resolved chapter use.
2. Trace all 388 construction images from 2022 and 285 from 2014 to legislation. Include the 167 historical table-review crops. Distinguish missing source evidence from missing image data.
3. Review the 702 zoning images, including embedded exhibits and historical maps. APP-F-21765.html contains an empty image tag. Check the DCP source before interpreting it as an omission.
4. Review the three fire figures and check the specialty and existing building publications for omissions. Verify redistribution permissions separately for each intended use.

The 37 unresolved tags are outside the resolved occurrence count. No original content or paths were changed. A reproducible baseline is not a legal clearance or an independent comparison of each illustration to an official enactment.
