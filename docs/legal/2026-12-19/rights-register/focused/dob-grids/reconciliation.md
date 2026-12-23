# Follow-up on 31 NYC Building Code tables

This review supplements the [frozen comparison](comparison.tsv). The [local reader candidates](reader-candidates.json) contain replacement table objects and matching prepared blocks for three tables. Coordinates are zero-based. These are separate from the shipping library because the source blocks also supply research evidence. No AI, app, search or offline package was rebuilt. Preserve the original identity and provenance if these candidates are later integrated.

## Numerical decisions

| Table | NYC sources | Local decision |
|---|---|---|
| 715.5 | [DOB p. 33](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapter_7_Fire-Resistance-Rated_Construction.pdf#page=33) and [Local Law 141 p. 462](https://www.nyc.gov/assets/buildings/local_laws/ll141of2013.pdf#page=462) | Fill the blank required assembly rating for fire partitions with 1 hour. Keep the adjacent fire window rating of ¾ hour. |
| 721.5.1(7) | [DOB p. 95](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapter_7_Fire-Resistance-Rated_Construction.pdf#page=95) and [Local Law 141 p. 557](https://www.nyc.gov/assets/buildings/local_laws/ll141of2013.pdf#page=557) | **Hold** the shared W14 × 233 and × 176 cell under 3 hours. DOB prints ½ inch. The law prints 1½ inches. Baseline is 1½. Neither value is certified here. No candidate supplied. Reopen on authoritative correction or clarification. |
| 1028.6.2 | [DOB p. 56](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapte_10_Means_of_Egress.pdf#page=56) and [Local Law 141 p. 797](https://www.nyc.gov/assets/buildings/local_laws/ll141of2013.pdf#page=797) | Complete the last row label with 25,000. Keep all four width factors unchanged. |

## Spacing decisions

[291 cell comparisons](spacing-review.tsv) cover all 28 tables. The text and position check used the chapter PDFs and HTML superscripts and subscripts. Six script-position exceptions were checked visually against the printed law. These include the four note c markers in Table 721.2.3(5) on [pp. 529–530](https://www.nyc.gov/assets/buildings/local_laws/ll141of2013.pdf#page=529) and the W12 × 190 mixed number in Table 721.5.1(9) on [p. 559](https://www.nyc.gov/assets/buildings/local_laws/ll141of2013.pdf#page=559). Keep the existing 1½ formatting there. The spacing decisions address the flagged cells only.

Keep 27 tables unchanged. In Table 721.2.3(3), restore the third line of each beam width and cover list across the two restraint groups. Compare [DOB p. 74](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapter_7_Fire-Resistance-Rated_Construction.pdf#page=74) with [Local Law 141 p. 526](https://www.nyc.gov/assets/buildings/local_laws/ll141of2013.pdf#page=526). Twelve cells now have three separately verified lines. No numerical characters, note markers or grid spans changed in that table.

## Reproduction

Use the [original verification instructions](README.md) and add the cited Local Law 141 PDF as 141.pdf. Run the following commands from this folder.

    python3 -B verify.py /path/to/pdfs
    python3 -B rehearse.py
    python3 -B reconcile.py /path/to/pdfs

The last check verifies the three PDF hashes, baseline table digests, numerical source regions, flagged spacing cells and exact candidate files. It preserves the visual review decisions for atypical glyphs. All 54 source table hashes remain unchanged, including 3,395 cells and 134 footnotes. No device rendering, legal clearance or release approval is implied.

## Local reader integration

The iOS and web readers now apply the three candidates during presentation. Their authored HTML, packed native documents, search indexes, AI research sources and saved report snapshots retain the original data. The changes do not correct numerical research or export behavior outside the reader. Table 721.5.1(7) remains unchanged.

Run the following on macOS from this directory using a fresh project scratch directory.

    python3 -B verify_reader.py "$(/usr/bin/python3 -I "$HOME/.local/share/project-storage/guard.py" --scratch)"

The check decodes the packaged chapters and runs Swift presentation code against native cells, structured HTML and complete chapter fallback HTML. It also runs the web reader projection on the prepared blocks. The expected differences cover two numerical cells and twelve line breaks. The original 54 table digests, including the disputed steel table, must remain intact. Rerun this check whenever native table IDs or reader markup change.
