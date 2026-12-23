# Per Codes 643 · US content rights review

**Keep the declaration pending.** This internal review records what is in the library, what supports each use and where a decision remains open. No content or account changes. The earlier [register](../register.tsv) remains the controlling inventory.

## 1. Retained notes

Keep both [hash-identified records](../../internal-exceptions.tsv) unchanged. See the [official comparisons](../../final-verification.md) for the DOB and legislative page references.

- AC 28-103.32.1 (8887). [LL 190 §5](https://www.nyc.gov/assets/buildings/local_laws/ll190of2018.pdf#page=3) sets a sunset for §4. Later reporting wording and ongoing public availability create separate questions. Do not use the publisher's calendar annotation to decide which text to display. Reopen on a consolidation addressing both the reporting period and continuing access.
- BC 3314.20 (6719). The [state amendment](https://www.nysenate.gov/legislation/bills/2015/2015-s6699) covers sidewalk sheds and one safety renewal. DOB prints scaffolding language. Neither the combined heading nor the handling of the exception can be resolved by deleting an isolated caption. Require an authoritative reconciliation before splitting the record.

## 2. Historical table structure

[54 grids](tables.tsv) cover 43 tables from Chapter 7 and 11 from Chapter 10. Fresh NYC DOB downloads using the home4.nyc.gov mirror matched the recorded SHA-256 values for [Chapter 7](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapter_7_Fire-Resistance-Rated_Construction.pdf) and [Chapter 10](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapte_10_Means_of_Egress.pdf). The importer records reconciliation of 3,395 cells and five corrections. This review checked the provenance, hashes and stored results. It did not rerun cell extraction.

The importer copies the ICC semantic grid before reconciliation. Independent formatting remains unverified. To resolve without outreach, reconstruct rows, spans, headers and footnotes from DOB alone and compare against both PDFs before replacing anything. Preserve the three deferred Chapter 7 PDF fallbacks. Review section structure separately. [ICC terms](https://www.iccsafe.org/website-user-agreement/) restrict commercial reuse. The particular acquisition agreement remains unverified.

## 3. Graphics

[Graphics inventory](graphics.tsv) groups 1,381 files and 22 embedded occurrences by actual chapter links and previous visual evidence. There are 1,397 distinct hashes. Each record has one primary context.

| Context | Records | Decision needed |
|---|---:|---|
| [Appendix F](https://zr.planning.nyc.gov/index.php/node/21424) | 214 | Maps define boundaries. Check individual exhibit adoption and base layers before reuse. |
| Other linked zoning exhibits | 482 | Match to adoption schedules or identify explanatory material. |
| Construction maps and sheets | 100 | Verify legal boundaries, legends, artwork and credits separately. |
| Linked illustration candidates | 21 | Check instructional function and enactment before treating as supplementary. |
| Other linked figures, symbols and tables | 542 | Keep technical context and match each item to the law and source. |
| No HTML link | 44 | Preserve all 33 current construction files, five historical construction files and six zoning files. Check other consumers before any exclusion. |

Of 389 construction files screened in the earlier [comparison](../../visual-phase-two/final-assessment.tsv), 156 have legislative raster leads. Similarity alone cannot establish enactment, authorship or permission. Lack of a raster match does not establish supplementary status. [NYC terms](https://www.nyc.gov/main/terms-of-use) reserve rights. Do not assume a general artwork license.

## 4. Local distribution check

Run from this directory with Python 3. The default command verifies the existing baseline and both new snapshots. It makes no writes. Channel checks are manual and independent of shipping software.

    python3 -B review.py
    python3 -B review.py --channel native
    python3 -B review.py --channel offline
    python3 -B review.py --channel pdf --inventory /path/to/code-image-hashes.txt
    python3 -B review.py --channel docx --inventory /path/to/code-image-hashes.txt

Use one lowercase SHA-256 per line for source graphics before rendering. Without an inventory the check covers the full register conservatively. It does not inspect a finished binary, download or report. All graphics currently have a review hold. Exit 2 on a channel hold. Treat any error, unknown hash or incomplete inventory as unresolved. A successful snapshot check never authorizes distribution. Do not use this check for user attachments.

Web downloaded-library-worker.js caches chapter assets. Embedded images can travel inside HTML. report-evidence.mjs supplies selected figures to report-presentation.mjs and the PDF and Word renderers. No runtime blocking is enabled. Blocking all held files would interfere with official material, including technical tables. Once specific restrictions are established, gate new exports with a clearly identified source link for affected optional figures. For required material, hold the affected package intact pending a decision. Preserve existing saved copies and reports.

## 5. Basis for US use

[NYC Administrative Code §7-111](https://codelibrary.amlegal.com/codes/newyorkcity/latest/NYCadmin/0-0-0-4104) supports bulk access. [ICC v. UpCodes](https://www.copyright.gov/fair-use/summaries/intlcodecouncil-upcodes-sdny2020.pdf) supports distinguishing adopted law from publisher additions. Prefer exact adopted material in its legal context. Keep publisher markup, unadopted standards and standalone illustration rights separate. Assess [fair use](https://www.law.cornell.edu/uscode/text/17/107) by purpose, nature, amount and market effect for each use. A paid tool, a durable offline package and a client report may involve different markets and amounts. Record territory, source terms, exact scope, attribution and supporting evidence before lifting individual holds.

## 6. Apple decision

[Content Rights](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information/) permits a legal basis other than a license. [Guideline 5.2.2](https://developer.apple.com/app-store/review/guidelines/#intellectual-property) separately addresses third-party service terms. Neither a blanket affirmative declaration nor an absence-of-third-party-content answer is supported by this review. Reassess after resolving the two records, grid provenance, acquisition terms and use-specific graphics decisions. No paid license requirement established by this inventory alone.
