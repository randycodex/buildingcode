# Internal artwork review — 2022 NYC construction codes

The [five retained exceptions](../internal-exceptions.tsv) are tracked only in review documents and tests. The three Appendix R rows in the [working rights register](../visual-phase-two/rights.tsv) now record the original legislative source and unresolved reuse status. See [Appendix R evidence](../appendix-r-investigation/README.md) and [the two editorial exceptions](../final-verification.md). No application annotations, notifications or distribution decisions were added.

## Scope and findings

The [113 file-level findings](findings.tsv) cover 40 earlier comparison holds after removing the three R102.1 drawings, plus all 73 prior context-only files. The four earlier equation flags were addressed [separately](../visual-equations-18/README.md). These are file counts. JPEG and PNG counterparts can represent a single drawing. A high similarity score is useful for grouping only. The review compared representative artwork with rendered pages, labels, adjacent text, table rows and legislative graphics, and verified both variants against their recorded hashes. It does not certify each character in every copy or grant republication rights.

| Priority | Files | Finding and next decision |
|---|---:|---|
| 1 | 8 | Plumbing. Keep all four pairs on hold. Confirm which cross-references and callouts are authoritative before any substitution. |
| 2 | 12 | Fuel Gas. Verify the source of the alternate linework, inlet and outlet notes, wall protection details and chimney termination panels. |
| 3 | 6 | Appendix D maps. Verify sheet sequence and index composition. Preserve the existing order while unresolved. |
| 4 | 2 | BC 1816.1. Preserve the color chart. Confirm chart provenance and legend before considering a replacement. |
| 5 | 12 | BC Table 2308.6.1. Six symbols are supported by the legislative table. Preserve them. |
| 6 | 73 | Technical files. Visual correspondence found for the earlier context-only group. No additional numeric correction established. |

## Evidence for decisions

- **PC 1101.5.2.1(1)–(3).** The local drawings follow [LL 14 of 2020 pp. 181–183](https://home4.nyc.gov/assets/buildings/local_laws/ll14of2020.pdf#page=181) in citing §1101.9 for the backwater valve. [DOB pp. 2–3](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022PC_Chapter11_StormDrainageWBwm.pdf#page=2) instead cite Building Code Appendix G. Both sources still contain §1101.9 on backwater valves (LL 14 p. 184 and DOB p. 4). The drawings also use basement versus cellar labels. Ask DOB which figure set and callouts apply. Separately compare drywell Figure 1114.4(2), LL 14 p. 202 and DOB p. 19, including the dimension and filter details. The [LL 77 of 2023 amendments around p. 54](https://home4.nyc.gov/assets/buildings/local_laws/ll77of2023.pdf#page=54) did not resolve these drawings in this review.
- **FGC 304, 308 and 503.** [LL 126 pp. 2719–2722](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=2719) includes revision markings. Do not treat crossed-out artwork as adopted. Figure 304.6.1(2) has a local metric parenthetical absent from the corresponding DOB inlet label. Compare all panels of 308.2(2) and 503.5.4 before deciding whether the rearrangement affects interpretation.
- **BC Appendix D.** [LL 126 p. 2084](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=2084) supports a combined Staten Island index and legend. The local Queens images at positions 20 and 21 correspond visually to DOB pp. 24 and 23 respectively. These are HTML positions, not official sheet numbers. The sheets have similar geographic content after rotation. No boundary determination was made.
- **BC 1816.1.** The color chart resembles [LL 126 p. 1430](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=1430) with legislative edits incorporated. DOB Chapter 18 p. 45 is monochrome with different legend placement. No numerical curve validation was performed.
- **BC 2308.6.1.** [LL 126 p. 1626](https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=1626) contains all six story configurations. The [DOB Chapter 23 p. 51](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_Chapter23_WoodWBwm.pdf#page=51) column appears empty in both MuPDF and Poppler. A blank column is insufficient reason to delete the graphics.
- **Technical references.** Equation 23-2 and its SI version are on DOB Chapter 23 p. 26 and LL 126 p. 1584. The follow-up corrects the earlier p. 24 locator, which belongs to Equation 23-1. The earlier audit remains intact.

[Source URLs and SHA-256 values](sources.tsv) include the published chapters, enactments and historical comparison sources. The baseline checks and all 45 editorial tests passed. Run the two editorial verification scripts, Tools/visual_baseline.py and the test_editorial*.py suite in Tools to repeat the checks.
