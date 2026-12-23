# Appendix image reference repairs

All 33 supported mirror paths now resolve directly to 21 existing JPEGs. The [original review](../visual-phase-two/mirrors.tsv) remains historical. See [repairs](repairs.tsv) for the source page, path and hash of each confirmed mapping. The downloaded DOB PDFs matched all three [reviewed source hashes](../visual-phase-two/sources.tsv). No graphic was added or replaced.

| Appendix | Paths repaired | Source |
|---|---:|---|
| K, K1, K2, K3 | 16 | [DOB Appendix K](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_AppendixK_ElevatorStandardsWBwm.pdf) pages 4, 20, 24 and 45. Each copy contains the same four figure anchors. |
| R | 2 | [DOB Appendix R](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_AppendixR_AcousticalTileWBwm.pdf#page=4) pages 4–5, R103.3 only. |
| S | 15 | [DOB Appendix S](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_AppendixS_ExitPathMarkingsWBwm.pdf#page=2) pages 2–10, including multiple panels on a page. |

Each mirror matched the primary chapter by record identifier, text on both sides and the remaining image attributes. Updated the native lookup for those filenames and their legacy identifiers. The three R102.1 drawings on Appendix R pages 1–2 still differ from DOB. Their references and the unrelated empty zoning tag remain unchanged. No redistribution status changed.

## Verification against the post-equation snapshot

- Reversing only the 33 source attributes reproduced the [six original chapter hashes](../visual-equations-18/sources.json). All 1,379 image identities and all 1,457 table entries passed. The visual audit compared every occurrence.
- All 574 native chapters retained the same normalized text hashes. Only the six mirrored native document entries changed. Decompressed those six and checked every repaired reference.
- All 21 revisioned asset URLs returned the expected bytes through the local Reader API. Verified sections 7287, 7843 and 7868, all 32,667 unchanged downloadable records, and 578 unchanged Reader projections apart from revision metadata. Native integrity, offline shell and all 42 editorial tests passed. No physical iPhone test was performed.
- Run `python3 -B Tools/visual_baseline.py`, `python3 -B Tools/verify_editorial_phase_one.py`, `python3 -B Tools/verify_editorial_final.py` and `python3 -B -m unittest discover -s Tools -p 'test_editorial*.py'` from the repository root.
