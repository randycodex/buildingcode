# Local library launch review · December 19, 2026

**Distribution clearance remains open.** This review covers the local working tree. No correspondence, release approval, new distribution permission or production change is implied.

## 1. Administrative Code

[Section decisions](admin-review.tsv) · [Initial comparison](../../../PER_CODES_LEGAL_REVIEW_2026-12-19.md) · [Publisher currency](https://codelibrary.amlegal.com/codes/newyorkcity/latest/NYCadmin/0-0-0-1)

Reparsed the published bulk XML with SHA-256 `b965a08ce4a7e446c193f9baff4339fad00ebcaabc4a1fc0eeb638ed284a4abe` using the project importer's title boundaries and section parser. Compared whitespace-collapsed paragraph sequences against local download bodies by title. This yielded 44 nonempty differences across Titles 25, 26 and 28. The earlier count of 43 was not reproducible. The reserved §28-320.3.3 is separately accounted for. This check cannot detect shared parser omissions or establish currency of the separate local-law appendix.

- Thirteen effective differences led to seventeen amendment notices including parallel 2022 entries. These preserve the dated wording and point to later authority. New §26-2703 is referenced from §26-2701. Its full text was not imported. The archive remains dated July 25. Do not advertise an updated December consolidation.
- Twenty-nine future provisions remain separate. Review §§26-3901–3908 on January 26, 2027, §§28-508.1–508.4 on July 7, 2027 and §§26-851–867 on November 10, 2027. Recheck applicability at each date.
- Preserve the capitalization of §28-507.1 and the corrected BC 1811 equations. [DOB p. 32](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_Chapter18_SoilsFoundationsWBwm.pdf#page=32) confirms 0.021. The XML rendering of 0.21 would introduce an error.

Key enactments include [LL 123 §3](https://www.nyc.gov/assets/buildings/local_laws/ll123of2026.pdf), [Chapter 206 of the Laws of 2026](https://www.nysenate.gov/legislation/bills/2025/A9058/amendment/A) and [§28-302.2](https://codelibrary.amlegal.com/codes/newyorkcity/latest/NYCadmin/0-0-0-157995). Search and report excerpts can still quote historical language. Check the dated notice and linked provision when relying on an excerpt.

## 2. Exceptions

[All 21 prior holds](../internal-exceptions.tsv) remain unchanged. The scaffold permit and renewal conflict in BC 3314.20 and the plumbing valve, cellar and drywell details are material. Preserve the AC reporting sunset question, three Appendix R support drawings, eight Plumbing files and eight earlier Fuel Gas files pending definitive authority. The 16 Plumbing and Fuel Gas files include alternate copies. No substitution by ordinal or appearance.

## 3. Historical construction codes

[Source screening](historical-screen.tsv) · [Earlier 2014 baseline](../phase-three-2014/README.md)

Screened the 88 flagged texts by prior disposition with focused review of context, media and math. Corrected exponent and subscript notation in Equations 7-7, 7-9, 7-10, 7-11 and 7-16 against [DOB Chapter 7](https://www.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapter_7_Fire-Resistance-Rated_Construction.pdf) pp. 78, 80, 81 and 86. Preserved the earlier repairs covering the four extraction flags and three deferred tables.

The other 375 records comprise 19 reserved documents, 71 amendment reconciliation records and 285 original graphic records. All 349 flagged citation occurrences were located as strings in the hash-matched update packets. This establishes source references only. Whether every amendment was consolidated remains open. For 48 hash-matched PDFs, compared 285 retained graphics against the original crop rectangles with importer margins at 180 dpi. Used 90 × 90 grayscale thumbnails with mean absolute difference 17 as a screening threshold. Visually checked the two outliers, BC Chapter 24 p. 6 and PC Chapter 6 p. 7. No replacement justified. This is not cell-level certification.

## 4. Specialty and existing building publications

Verified the 14 specialty PDF hashes and the [270-page enactment](https://legistar.council.nyc.gov/View.ashx?GUID=90ED7A3B-B000-43BE-ACC0-117D267BFBDE&ID=15436471&M=F). Corrected detached subscripts in Equations 3-1 and H-1, including variable keys. Added eleven source links for Energy Code climate maps, daylight zones, commissioning checklist, NYC ASHRAE illustrations and Existing Building Code Appendix A drawings on pp. 175–180, 182–187 and 189–194. These are external references, not offline artwork. Some viewers ignore PDF page fragments. No private standard or new drawing was bundled.

## 5. Dates and applicability

All seven [dated construction notices](../effective-dates.json) were present in source HTML and download text. Review elevator §§28-304.6.6.2 and 28-304.8 on January 1, 2027 under [LL 42 §152](https://www.nyc.gov/assets/buildings/local_laws/ll42of2026.pdf#page=88). Preserve the [2028 provisions](https://www.nyc.gov/assets/buildings/local_laws/ll12of2026.pdf) and [2030 application filing condition](https://www.nyc.gov/assets/buildings/local_laws/ll23of2026.pdf#page=11). The [Existing Building Code](https://www.nyc.gov/site/buildings/codes/existing-building-code.page) remains future-effective until July 17, 2027. The [Energy Code](https://www.nyc.gov/assets/buildings/bldgs_bulletins/bb_2026-020.pdf) governs new applications from March 30, 2026. [Electrical](https://www.nyc.gov/site/buildings/codes/electrical-code.page) took full effect December 21, 2025, with only NYC amendments included locally. [Zoning](https://zr.planning.nyc.gov/) displayed November 19, 2026. Recheck before publication.

## 6. Local acceptance

[Comparison ledger](comparison.json) · [Rights register](../rights-register/README.md)

Run `python3 -B Tools/launch_library.py` from the project root. See also the editorial, historical, reader search, native integrity, asset and rights checks. The two editions of older notices remain distinguishable by the ledger's pre-change and post-change hashes. Existing holds remain internal. Live delivery, physical iPhone behavior, external rights and commercial release remain unverified.
