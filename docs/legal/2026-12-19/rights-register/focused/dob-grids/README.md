# NYC 2014 Building Code table reconstruction

[Independent grids](structures.jsonl) · [Comparison by table](comparison.tsv) · [Frozen baseline](../tables.tsv)

All 54 numbered structures were rebuilt locally from the NYC Department of Buildings [Chapter 7](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapter_7_Fire-Resistance-Rated_Construction.pdf) and [Chapter 10](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapte_10_Means_of_Egress.pdf) PDFs. The files matched both source digests in the previous inventory. The three deferred §720.1 tables fall outside these 54 and remain unchanged.

## How to read the results

Each JSON line identifies the chapter, printed reference and caption page. Each panel contains the PDF page, x and y boundaries in points from the top left and physical boxes. The outer cells array contains the logical grid after page joins and aligned subrows. A cell is [zero-based row, zero-based column, row span, column span]. Only geometry is delivered. No PDF text extraction replaces the original typesetting, scientific notation, figures or footnotes.

The 60 panels contain 3,311 physical boxes. Logical expansion and continuation joins produce 3,427 positions versus 3,395 cells in the original bundle. The 32 extra positions are a net structural difference, not additional legal provisions. Poppler confirmed 8,085 edge segments at 216 dpi. Twelve open ends correspond to six label continuations. Distinct edges may share partial segments. The check measures ink along each expected rule, with a five-pixel tolerance and 90% coverage. It cannot prove semantic equivalence.

| Result | Count | Interpretation |
|---|---:|---|
| match | 7 | Identical dimensions, cell locations, spans and plain text after collapsing whitespace runs. Eligible for in-memory rehearsal only. |
| spacing-review | 28 | Same geometry. Text matches only after dropping whitespace. Inspect fractions, footnote markers, indices and breaks before use. |
| hold-text | 12 | Same geometry. Some extracted strings differ beyond whitespace. |
| hold-structure | 7 | Different spans, grouping or dimensions. Keep the original until reconciled. |

No application data was replaced. The historical importer and its original provenance are unchanged. Reconstructing coordinates does not resolve redistribution rights or independently source every caption and note.

## Review order

1. Check **715.5** (Ch 7 p. 33, fire partitions rating shows 1 where the baseline plain-text cell is empty), **1028.6.2** (Ch 10 p. 56, last threshold includes 25,000), and **721.5.1(7)** (Ch 7 p. 95, W14 × 233 under 3 hours appears as a half in the PDF versus a mixed fraction in the baseline). Verify against the printed edition and amendments before making any numerical change.
2. Check **1004.1.1** for the heading above concentrated seating, **715.4** and **721.2.1.4(2)** for groups of aligned values. A shifted row creates many downstream comparison differences. The same-box mismatch count does not count actual errors.
3. Check **721.5.1(6)** for the steel pipe band, **1021.2** for story group spans, and **1028.10.1** for the right header width. The baseline has unoccupied coordinates in these three grids.
4. Check the remaining text differences for dash types, superscripts, stacked fractions, missing markers and reading order. Do not assume the extraction is a correction. Keep the spacing group separate from all automated substitutions.

## Reproduce

Use Python 3, PyMuPDF 1.26.5, Pillow and Poppler pdftoppm. Place the two cited PDFs in an isolated directory as 7.pdf and 10.pdf. From this directory run

    python3 -B verify.py /path/to/pdfs
    python3 -B rehearse.py

The extractor accepts only the two pinned PDFs. It reads printed headings and line geometry, joins open page edges and separates aligned lists from the page layouts. The verifier opens the independent baseline after reconstruction, checks each full table digest, validates coverage without gaps or overlap, checks rendered edges, compares cell coordinates and strings, and requires byte-identical evidence files. The rehearsal applies only matching coordinates to copies in memory and checks full serialized table hashes before and after. The pre-existing register verifier also runs. No build, network or credentials are needed for the checks once the PDFs are available.
