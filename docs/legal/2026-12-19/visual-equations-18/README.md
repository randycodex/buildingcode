# BC §1811.6.3.2.2 — Equation corrections

This closes the two content discrepancies recorded in [Phase 2](../visual-phase-two/README.md). The historical findings and Phase 1 checksums are preserved. Redistribution review remains pending, including for the new equation graphic.

The downloaded DOB and LL 126 PDF hashes matched [the reviewed sources](../visual-phase-two/sources.tsv). [DOB page 32](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_Chapter18_SoilsFoundationsWBwm.pdf#page=32) and [LL 126 page 1410](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=1410) show 0.021 in Equation 18-3. Corrected the decimal in Building Code record 4118 and the duplicate Title 28 extract 31003722.

[Page 33](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_Chapter18_SoilsFoundationsWBwm.pdf#page=33) and [page 1411 of LL 126](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=1411) show different formulas for 18-4 and 18-5. The new 18-4 PNG comes directly from DOB, rendered at 432 dpi with pdftoppm, page 33, x 654, y 486, width 1194, height 168. Both chapter copies now use it for 18-4 only. The original 18-5 references and files remain intact. Title 28 previously had only the 18-4 label. It now includes a linear transcription with underscores for subscripts. The rest of the extract is unchanged.

## Verification

- Replayed the authorized edits from the editorial baseline. All 1,457 tables passed. The only changed image references versus Phase 1 were ordinal 4 in the two 2022 Chapter 18 copies. All original assets retained their hashes. One new graphic brings the inventory to 1,379. No other image holds changed.
- Compared all 32,667 downloaded records in order against the pre-edit manifest. Only the two records above changed, each restricted to its expected plain text. All 724 manifest parts were checked.
- Verified 574 native chapter hashes, decompressed the three affected runtime documents and checked the corrected data. The local section API returned the revised bodies and served the new image. All six search packs passed integrity checks. The offline shell, 578 reader indexes, 38 prior editorial tests and two new regression tests passed.
- Local search and passage data rebuilt with zero provider requests. Embeddings were not refreshed. No physical device test or production release.

Repeat with `python3 -B Tools/verify_editorial_phase_one.py`, `python3 -B Tools/verify_editorial_final.py`, `python3 -B Tools/visual_baseline.py` and `python3 -B -m unittest discover -s Tools -p 'test_editorial*.py'`.
