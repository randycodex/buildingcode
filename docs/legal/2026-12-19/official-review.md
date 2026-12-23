# Comparison with the official 2022 publications

[All 39 decisions](official-comparison.tsv) · [13 unchanged records](official-holds.tsv) · [Updated register of 1,130 records](editorial-current-register.tsv)

This pass compares the disputed wording, heading, reference or caption in each of the 39 records with the [Department of Buildings publications](https://www.nyc.gov/site/buildings/codes/2022-construction-codes.page). It does not certify every line of a whole chapter or the visual identity of every image. The earlier editorial-final register describes the previous snapshot. The current register preserves the original baseline hashes.

## Local changes

26 records changed. The original 40 note elements in these records included editorial suggestions, duplicate-number warnings and Appendix A pointers. The façade inspection record now includes the City's effective-date wording. The other changes retain existing amendment history. No table, figure or image was replaced.

* [AC 28-302.2](https://www.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022GAP_Chapter3_MaintenanceWBwm.pdf#page=1) and [LL 49/2025 §§2–3](https://www.nyc.gov/assets/buildings/local_laws/ll49of2025.pdf) agree on the October 1, 2026 change. The text now shows the 6–12 year range, eighth-year initial examination and the revised conjunction.
* [BC 908.10](https://www.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_Chapter09_FireProtectionWBwm.pdf#page=43) and [LL 126/2021 p. 867](https://legistar.council.nyc.gov/View.ashx?M=F&ID=10437878&GUID=0E171CF9-85D8-44C4-84B8-02E1F8782226#page=867) exclude equality from the printed flammable-gas threshold. [LL 102/2025 §3](https://www.nyc.gov/assets/buildings/local_laws/ll102of2025.pdf#page=2) concerns the second use of the number for natural gas alarms. The adjacent historical entry remains untouched.
* [BC 1803.3](https://www.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_Chapter18_SoilsFoundationsWBwm.pdf#page=3) retains ID 3930. In [BC 1812.2.5](https://www.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_Chapter18_SoilsFoundationsWBwm.pdf#page=37) and BC 1406.4.2 the DOB correction marks were retained with the published references. No table data changed.
* For BC 2308.6.5.1 the direct DOB download was unavailable. [LL 126/2021 p. 1631](https://legistar.council.nyc.gov/View.ashx?M=F&ID=10437878&GUID=0E171CF9-85D8-44C4-84B8-02E1F8782226#page=1631) and the archived DOB chapter on PDF page 56 confirm the printed measurement. The suggested conversion was removed. No inferred unit or caption correction was inserted.
* AC 28-320.3.3 and BC 3105 retain their catalog IDs and headings without publisher-only body text. Native search falls back to a title for these two entries. Overlapping native projections in records 112 and 5605 were checked separately. The web catalog has exactly 26 changed records and no other changes across the 12,894 construction records.

## Review before further editing

Prioritize the conflicting identities in AC 28-103.38 and 28-312.6 and the two technical tables. DOB shows the rooftop provision at 28-103.40 and the natural gas replacement provision at 28-312.7. The local records require a coordinated mapping of multiple IDs to preserve existing links. The complete held HTML fragments and native and web search text remain identical to their original baseline.

Keep the effective dates separate for [LL 42/2026 §§152–153](https://www.nyc.gov/assets/buildings/local_laws/ll42of2026.pdf#page=88), [LL 12/2026 §§3–5 and 7](https://www.nyc.gov/assets/buildings/local_laws/ll12of2026.pdf#page=2), and [LL 23/2026 §§4–5](https://www.nyc.gov/assets/buildings/local_laws/ll23of2026.pdf#page=11). The other open questions involve the sunset in [LL 190/2018](https://www.nyc.gov/assets/buildings/local_laws/ll190of2018.pdf#page=3), the caption in [NY State chapter 18 of 2016](https://www.nysenate.gov/legislation/bills/2015/2015-s6699), and two unresolved Appendix M image paths.

## Recheck

Run the checks in editorial-phase-one.md plus `python3 -B Tools/verify_editorial_final.py`. The official review has independent checks in Tools/test_editorial_official.py. The semantic embeddings were intentionally left unchanged. Generated plain-text assets are local only.

### Local validation

Build the native search text pack before generating the dependent web assets. The web revision depends on that pack's manifest. The final offline manifest and all 578 downloaded Reader indexes matched the regenerated assets. A fresh loopback server returned successful chapter searches for all 26 records using their navigation chapter IDs, including chapter 46 for Appendix K. The pre-existing December 2 preview on port 8788 has a different cached revision and returned HTTP 503 for Find. Its original temporary launcher is missing, so the process was left undisturbed.

All 38 editorial tests passed. The baseline verifier checked 24,541 library paths, 574 native document hashes and 12,894 search entries. Git reports trailing whitespace in 15 touched HTML lines. Surrounding source whitespace was retained to avoid unrelated changes.
