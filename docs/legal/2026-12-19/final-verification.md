# Editorial cleanup closeout and retained exceptions

The [final register](editorial-reconciled-register.tsv) covers 1,130 records. Of these, 1,128 passed the approved changes and two are documented exceptions. The earlier [13-record list](official-holds.tsv) is a historical checkpoint. See the [reconciliation](reconciliation.md) for the eleven subsequent decisions and companion edits.

## Exceptions retained without edits

Both records keep their baseline headings, bodies, and editorial notes. The retained notes are editorial material. Their retention does not establish current legal status or redistribution rights.

- **AC §28-103.32.1, record 8887.** [DOB Chapter 1, p. 19](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022GAP_Chapter1_AdministrationWBwm.pdf#page=19) retains the reporting cutoff and permanent access language. [LL 190 of 2018, §5](https://www.nyc.gov/assets/buildings/local_laws/ll190of2018.pdf#page=3) contains a five-year sunset for §4. [LL 126 of 2021](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=32) changed the reporting language. Reopen when authoritative guidance or legislation clarifies the sunset and continuing publication duty.
- **BC §3314.20, record 6719.** [DOB Chapter 33, p. 119](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_Chapter33_Con_DemoSafetyWBwm.pdf#page=119) uses scaffolding terminology. The [2016 state amendment](https://www.nysenate.gov/legislation/bills/2015/2015-s6699) addresses sidewalk sheds and provides a one-time safety renewal. The [2021 revision](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=1941) references the state amendment but prints different language. The retained combined caption and renewal text differ from DOB. Reopen when an authoritative consolidation or clarification resolves both differences.

## Verification results

Baseline commit `4fb547b154b712aedc2696606e9511a95134a5ee` and [baseline manifest](editorial-baseline.json). The original and current web hashes match for each exception. The final checks compared held chapter fragments, available mirrors, prepared sections where present, and native search text against the baseline.

- Source replay and inventory passed across 24,543 paths. Native search matched all 12,896 expected sections. The 1,128 updated web records matched their expected text. All 578 offline reader indexes matched the generated files by SHA-256.
- All 1,457 table and 1,414 image/SVG entries matched after the [approved technical changes](reconciled-technical-deltas.json). Comparing changed HTML with the baseline found three changed cells in Chapter 17 and six in Chapter 26, repeated in the mirrors, with no cell count changes. Only two Appendix M mirror image references changed. All 1,358 registered asset files matched the original bytes, including 1,356 raster images and two stylesheets.
- Fresh DOB PDF renders matched the archived reference renders for [Chapter 17 pp. 15–16](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_Chapter17_SpecialInspectionsWBwm.pdf#page=15), [Chapter 26 pp. 8–9](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_Chapter26_PlasticWBwm.pdf#page=8), Appendix [M pp. 2–3](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_AppendixM_One-TwoWBwm.pdf#page=2), and Chapter 33 p. 119. The live Chapter 1 p. 19 also contained the reporting section and permanent posting language.
- Both Python verification scripts, 38 editorial tests, the amendment date checks, native reader integrity tests and offline shell checks passed. This verifies preservation relative to the original library and reviewed corrections. It does not independently establish that every pre-existing transcription matches every current official publication.

## Repeat the main checks from the repository root

```sh
python3 -B Tools/verify_editorial_phase_one.py
python3 -B Tools/verify_editorial_final.py
python3 -B -m unittest discover -s Tools -p 'test_editorial*.py'
node permitext-sync-server/tests/code-amendments.mjs
npm --prefix permitext-sync-server run test:native-reader-integrity
(cd permitext-sync-server && node tests/offline-shell-coherence.mjs)
```
