# Phase 3 opening review of the 2014 NYC Building Code

This page records the original findings. See [critical repairs](critical-repairs.md) for current local status and verification. The opening review script below requires the original corpus.

**Decision — preserve the corpus and hold nine sections for priority review.** No repair, restriction or publication was applied. The review covers all 88 text flags and seven extraction and table flags. Four page flags overlap the three tables. The seven flags do not represent seven different tables.

[Baseline](baseline.json) · [88 section decisions](text-88.tsv) · [Seven issue decisions](extraction-7.tsv) · [Page-by-page table evidence](table-pages.tsv)

## Findings to address before relying on the affected material

1. **Research exposure.** All 88 sections have historical metadata marking them eligible. Each of the nine P0 sections was the first candidate returned for a local exact-section query using discoverRelevantEvidence with the historical catalog, search index, historicalConstructionSection and a limit of 12. The query was “2014 NYC Building Code section” followed by the section number. Candidate data included the interleaved words from §721.2.1.2.2 and the displaced fraction from the p. 55 table. This is a retrieval test only. No generated answer, live production behavior or downstream response filter was tested. Before enabling numerical reliance, test exclusion of unresolved passages and their continuations at the claim stage. Preserve public source access and edition labels.
2. **Missing raster material.** [Chapter 7 p. 65](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapter_7_Fire-Resistance-Rated_Construction.pdf#page=65) continues §721.2.1.1.4 with Equation 7-3. Pages 85 and 86 contain Equations 7-12 and 7-14 for §§721.5.1.2 and 721.5.1.4. Each prepared section stops before its formula and variable key. The PDF carries these as image objects outside the stored crops. Figure 721.2.2.3(2) on p. 73 has a mineral board panel (c) above the glass fiber board panel (d). The local crop starts below (c). Review all four with their labels, definitions and units together.
3. **Interleaved text.** In §721.2.1.2.2, [p. 66](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapter_7_Fire-Resistance-Rated_Construction.pdf#page=66), line order breaks the foam insulation provision and its power expression. Compare the typeset math directly before any transcription. The same broken sequence appears in local chapter HTML, prepared text, native search and web data.
4. **Lost reference context.** [Chapter 10 p. 37](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapte_10_Means_of_Egress.pdf#page=37) contains 13 modification lines under Table 1016.1 note a. The local table retains three through §407.4. Ten lines are absent from that note, beginning with §§408.6.1 and 408.8.1 and ending at §3104.9. The two §1028.7 entries have different purposes. Reconcile the complete note and the duplicated material from b and c. The local table is flagged eligible.
5. **Table boundaries.** §720.1.5 carries table continuations as prose. §721.2.1.4.2 contains interleaved headings for the nonfire-exposed side in the fire-exposed section. §721.5.2.2 joins p. 87 with numerical continuations on pp. 91 and 93. Resolve row, header, unit and parent relationships before treating these numbers as usable. These are priority holds, not a determination that all values are wrong.

## Three deferred fire-resistance tables

Review [Chapter 7 pp. 46–63](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapter_7_Fire-Resistance-Rated_Construction.pdf#page=46) as a continuous sequence. The import flags identify pages 48, 51, 52 and 57 for low extraction agreement. The stored agreement numbers are historical parser diagnostics, not probabilities that individual values are correct.

| Table | Actual review span | Evidence |
|---|---|---|
| 720.1(1) | 46–49 | The manifest range ends on p. 48. The final rows and notes continue on p. 49. The top crop ends before notes a and b, whose wording was absent in the chapter HTML. |
| 720.1(2) | 49–56 | The p. 52 crop excludes the group 15 label. Page 53 uses a body row as headers. In p. 55 item 15-2.3 the denominator 8 appears after the sentence in the extracted cell. Notes continue on p. 56. |
| 720.1(3) | 56–63 | The start and continuation are attached to different sections. Page 57 loses grid context. Preserve the two duration groups and notes through q. |

The three complete tables failed promotion. Four image fragments are marked ineligible for claims, while five structured fragments on pp. 49, 53, 55, 56 and 62 are marked eligible. Review all fragments and residual prose together. The importer’s whole-table rejection does not prove downstream exclusion. No full cell certification is implied.

## Text evidence and limits

The archive identifies 70 Chapter 7 and 18 Chapter 10 mismatches with a secondary structural source. All retain PDF-derived text. The comparison used the [DOB archive](https://www.nyc.gov/site/buildings/codes/2014-construction-codes.page) PDFs from the City's alternate host. Both SHA-256 digests match source-manifest.json. ICC snapshots were not used to decide enacted wording.

PyMuPDF 1.26.5 extracted text from the stored page rectangles with two points of horizontal and four points of vertical margin. The comparison includes the section number, title and body. After NFC normalization, soft-hyphen removal and removal of whitespace, 76 matched their windows, one was contained within a larger window and 11 differed. The field named exact refers only to this normalized sequence. A match can miss graphics, boundary problems and lost superscripts. Visual checks covered suspect equations, figures and table pages. They did not certify every glyph or cell.

The separate risk classification assigns nine P0 holds, ten context and ten notation holds, four associated-media checks, 36 spacing reviews and 19 aligned texts. A hold is an internal review disposition only. Retain line-break hyphens pending inspection. In particular, do not infer a new mathematical operator or combine fraction digits from normalized text.

All 88 officialText bodies match their prepared plain text and native search slices. All appear at the start of their web documents. Of these, 75 match the full web body and 13 have appended material or separators. All 88 first HTML blocks are present in their stored chapters. Agreement across surfaces can propagate an extraction defect.

## Baseline and repeatability

The original baseline contains SHA-256 fingerprints for 10,393 edition files, 111 indexed native chapters, 285 web images, 192 structured tables, 9,762 search sections and 9,767 web records including five vocabulary entries. It also pins the shared download manifest and 724 parts, so cross-edition changes can trigger a difference. It is a comparison record, not a replacement archive. Never overwrite it to silence drift.

Run from the repository root with copies of the original DOB PDFs. The second check rejects an unexpected PDF digest. The normal commands write no output files.

```sh
python3 -B Tools/phase3_2014_baseline.py
python3 -B Tools/phase3_2014_review.py /path/to/7.pdf /path/to/10.pdf
node permitext-sync-server/tests/research-2014-construction-retrieval-contract.mjs
```

The findings are limited to this local historical edition. They do not establish current applicability, verify individual amendment effective dates or resolve redistribution rights. The remaining 375 manifest records are outside this batch, including image entries that overlap the page review.
