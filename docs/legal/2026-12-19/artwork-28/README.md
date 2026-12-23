# Internal review of the final 28 artwork files

This follows the [113-file review](../artwork-followup/README.md). It covers 14 drawing subjects across 28 files. Of these, 18 have a resolved HTML occurrence and 10 have none. The latter still appear in the asset inventory. No drawings, captions, technical content, paths, private records, user-facing messages or permission decisions changed. The [five existing internal exceptions](../internal-exceptions.tsv) are unchanged.

[All 28 file decisions](review.tsv) · [Source URLs and hashes](sources.tsv) · [Chart comparison](chart-samples.tsv)

## Priorities

### 1. Plumbing — keep eight files on hold

**Six detention tank files.** The three Per Codes panels closely track [LL 14 of 2020, pp. 181–183](https://home4.nyc.gov/assets/buildings/local_laws/ll14of2020.pdf#page=181). Matching the primary graphics directly inside the legislative panels gave grayscale correlations above 0.998 without resizing. The backwater-valve notes cite PC 1101.9. [DOB Chapter 11, pp. 2–3](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022PC_Chapter11_StormDrainageWBwm.pdf#page=2) cites Building Code Appendix G and uses cellar where the law artwork uses basement.

The cross-references address different circumstances. [PC 1101.9, p. 4](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022PC_Chapter11_StormDrainageWBwm.pdf#page=4) points to [PC 715, p. 22](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022PC_Chapter7_SanitaryDrainageWBwm.pdf#page=22) for sanitary backflow. [Appendix G, p. 34](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_AppendixG_FloodResistantWBwm.pdf#page=34) addresses protection below specified elevations. The reviewed [LL 77 of 2023 changes, p. 54](https://home4.nyc.gov/assets/buildings/local_laws/ll77of2023.pdf#page=54) do not resolve the callouts. No conclusion about applicability to a particular installation follows from this comparison.

**Two drywell files.** The sand-column detail closely tracks [LL 14 p. 202](https://home4.nyc.gov/assets/buildings/local_laws/ll14of2020.pdf#page=202). [DOB p. 19](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022PC_Chapter11_StormDrainageWBwm.pdf#page=19) includes a filter fabric wrap callout and a six-inch dimension not identified in the local or legislative artwork. Section 1114.4 references the drawing directly. Do not merge the diagrams or infer a new specification.

**Clarification for DOB, unsent.** Which published versions of Figures 1101.5.2.1(1)–(3) and 1114.4(2) should be reproduced? Please identify the authority for the changed valve notes, overflow details and drywell annotations, including any applicable corrections to LL 14.

### 2. Fuel Gas — eight older-style files and four layout files

Compare Figures 304.5.3 and 304.6.1(1)–(3) with [LL 126 pp. 2719–2722](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=2719), excluding superseded panels, and [DOB pp. 7–9](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022FGC_Chapter3_GenRegsWB.pdf#page=7). The local illustrations have features of the [2014 edition pp. 5–6](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_FGC_Chapter3_General_Regulations.pdf#page=5). In particular, the local attic inlet panel includes 305 mm alongside one foot. The 2022 panel uses one foot and the adjacent SI note gives 304.8 mm. This is a rounding and placement difference. The four subjects are candidates for source replacement review after rights confirmation. Verify leaders, inlet and outlet locations, and labels before any substitution.

The wall protector and termination drawings cover the same panel subjects with different arrangement or compression. Compare [LL 126 pp. 2736–2737](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=2736) and [pp. 2803–2804](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=2803). No specific numeric correction was established. Preserve both pairs.

### 3. Fire maps — preserve all six files

The Staten Island index and legend align with the combined [LL 126 p. 2084](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=2084) plate. DOB separates the index and legend. Queens sheet 10 A&B (Flushing Bay) appears locally before 9 C&D (Bowery Bay). The [2014](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Appendix_D_Fire_Districts.pdf#page=23) and [2022](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_AppendixD_FireDistrictsWBwm.pdf#page=23) PDFs have 9 C&D on page 23, then 10 A&B on page 24. Both sheets are present. Corresponding 2022 map images align at over 90% feature coverage after registration. Review ordering separately. Do not infer parcel boundaries or exchange the two identities.

### 4. Liquefaction chart — preserve both files

[LL 126 pp. 1430–1431](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=1430) uses color and revision marks. [DOB p. 45](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_Chapter18_SoilsFoundationsWBwm.pdf#page=45) uses monochrome and moves legend and category labels. The two plotted traces were sampled at eight unobscured heights on both local images and both official rasters. Maximum horizontal spread at the sampled rows was under 0.3% of plot width. This is an image comparison only. The sample cannot validate the curves for engineering use.

## Method and limits

The file register reports geometric alignment as matched inliers / fraction of local area covered by their convex hull / normalized grayscale correlation after affine registration and smoothing. A dash means insufficient alignment. A value rounded to 1.000 does not mean byte identity. Crops and composite panels can yield low scores despite shared features. Visual review and document context determined the findings. For FGC 503.5.4 the alignment tests the first panel only, with both panels inspected visually. Chart positions are fractions of the plot frame. Samples exclude label-obscured rows and use dark-pixel centroids near each trace.

Commercial rights remain pending for all 28 files. The evidence supports provenance review only. No permission request was sent. No changes were made to the library or to its distribution. All 45 editorial tests, the visual baseline and both editorial baseline verifiers passed.
