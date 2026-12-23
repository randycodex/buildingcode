# Phase 2 — 2022 NYC construction images

Review only. No changes to shipping content, existing registers or cache files. All 388 files remain pending for redistribution. A visual match does not establish authorship, commercial permission, accuracy of every symbol or legal applicability.

## First priority — BC §1811.6.3.2.2 (record 4118)

Hold this section for correction and independent verification before release. These issues predate this review. Baseline equality preserves them.

* Equation 18-3 in both source chapters, native search and downloadable text reads 0.21. [DOB page 32](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_Chapter18_SoilsFoundationsWBwm.pdf#page=32) and [Local Law 126 page 1410](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=1410) show 0.021. This is adjacent text. The flag on the two Equation 18-2 assets identifies the location only.
* Ordinals 4 and 5 in both Chapter 18 copies reuse the Equation 18-5 graphic. [DOB page 33](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_Chapter18_SoilsFoundationsWBwm.pdf#page=33) and [Local Law 126 page 1411](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=1411) show distinct formulas. Preserve 18-5 and verify a separate 18-4 against both publications. Check fractions, subscripts, signs, spacing and references across HTML, native reader, search, offline downloads and exported reports.

## Unresolved mirror references

[36 occurrences](mirrors.tsv) represent 24 distinct missing filenames. All remain untouched. The same-position hints were checked against the primary graphics and DOB pages.

| Appendix | References | Finding |
|---|---:|---|
| K, K1, K2, K3 | 16 | Four repeated candidates on DOB pages 4, 20, 24 and 45. Confirm chapter-specific placement before mapping the repeated copies. Review ASME sources and the 2023 amendments. |
| R | 5 | R102.1 drawings 1A–1C differ from [DOB pages 1–2](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_AppendixR_AcousticalTileWBwm.pdf#page=1). Do not substitute by caption. The two R103.3 hanger details correspond to pages 4–5 and [LL 126 §§67–68](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=2358). Review ASTM artwork separately. |
| S | 15 | Individual panels correspond to DOB pages 2–10. [S101.1](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_AppendixS_ExitPathMarkingsWBwm.pdf#page=1) describes these as illustrative. Preserve panel boundaries, dimensional labels and intended placements. |

## Full inventory

[Comparison](comparison.tsv) covers 318 Building, 32 Fuel Gas, 30 Plumbing and 8 Mechanical files. [Sources](sources.tsv) records 24 PDFs from the [DOB index](https://www.nyc.gov/site/buildings/codes/2022-construction-codes.page) plus LL 126, with SHA-256 digests. The page links identify comparison targets, including uncertain cases.

| Assessment | Files | Interpretation |
|---|---:|---|
| Visual correspondence | 268 | Strong image alignment or reviewed individual panel. Does not certify every label. |
| Context only | 73 | Likely page from adjacent text, equation number, table or sequence. Check each symbol and panel manually. |
| Hold for comparison | 43 | Potential changes in artwork, presentation, ordering or detail. |
| Release blocker | 4 | Two pairs associated with the two Chapter 18 issues above. |

Review the 43 holds by filtering the issue column. Prioritize BC Table 2308.6.1 story symbols where the DOB column appears blank, the Appendix D index and map sequence, the liquefaction chart, fuel-gas air paths and vent details, and plumbing tank and drywell callouts. Distinct presentation does not by itself establish a substantive error.

## Evidence and limitations

- Ordinals are one-based positions within source HTML, not figure numbers. For reused files the register shows the last occurrence. Use [Phase 1 occurrences](../visual-phase-one/occurrences.tsv) for every use. All 33 files with zero resolved references had a single same-size candidate among referenced images and normalized grayscale correlation of at least 0.998. These associations are provisional.
- Compared source images with grayscale PDF renders at 1.65 times PDF size using SIFT features, nearest-neighbor filtering and affine alignment. Inliers count consistent points. Coverage is the fraction of the asset within their convex hull. Similarity measures normalized grayscale correlation after alignment and smoothing. The strong screen used at least 10 inliers, 0.10 coverage and 0.88 similarity. Page context, visual review and explicit holds override scores. Blank scores indicate no accepted alignment on the review page. Repeated equations can yield high scores on the wrong page. Selected difficult pairs were inspected visually. No claim of exhaustive pixel or color identity.
- Compared decoded PDF raster samples with LL 126 and checked selected legislative sections. 39 files have a page containing a matching raster, which may be another panel on that page. Another 12 have section or equation references. The other 337 need legislative tracing beyond this screen. Check predecessor legislation and subsequent amendments. Absence of a raster match in an amendment bill does not show that artwork was never adopted.
- The [working rights register](rights.tsv) leaves all use permissions blank. For each graphic establish exact adoption, original creator, applicable permission or legal basis, attribution and allowed channels. Check map layers, standard-setter material, examples and publisher redrawing separately. [NYC terms §IV](https://www.nyc.gov/main/terms-of-use) provides the agency permission route. No permission requests were sent.

## Verification

Both 388-row registers match the Phase 1 asset paths and SHA-256 values. All 36 candidate references join to this set. The Phase 1 visual verifier and both editorial baseline verifiers passed. These tests confirm preservation, not current-law accuracy. Verify the initial review evidence with the checksums before editing the separate working rights register.
