# Nine critical 2014 Building Code repairs

Local verification passed against the unchanged [opening baseline](baseline.json) and [listed differences](critical-delta.json). The nine cases affect ten sections because §720.1 holds the tables that had spilled into §720.1.5. Keep the original flags as historical evidence. Other unresolved findings remain open.

## Official sources and decisions

The [NYC DOB Chapter 7 PDF](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapter_7_Fire-Resistance-Rated_Construction.pdf) has SHA-256 `f943f5ff2ed95d15528e81e030066857b49c09f76bcac1718f81e616a3fcfd62`. Page numbers refer to PDF pages.

| Section | Pages | Local repair |
|---|---|---|
| 721.2.1.1.4 | 65 | Restore Equation 7-3 and variable definitions |
| 721.5.1.2 | 85 | Restore Equation 7-12 and variable definitions |
| 721.5.1.4 | 86 | Restore Equation 7-14 and variable definitions |
| 721.2.2.3 | 73 | Show both panels and SI note for Figure 721.2.2.3(2) |
| 721.2.1.2.2 | 66 | Restore foam insulation reading order and exponent |
| 720.1.5 | 46–63 | Remove table spill and show Tables 720.1(1)–(3) in §720.1 in 20 ordered images, including notes |
| 721.2.1.4.2 | 67–68 | Remove duplicate continuation and retain the parent table |
| 721.5.2.2 | 87, 90–93 | Remove duplicate continuations and retain the parent tables |

The [NYC DOB Chapter 10 PDF](https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2014/2014CC_BC_Chapte_10_Means_of_Egress.pdf#page=37) has SHA-256 `cdac0477eb744ed215557e18d6ef6980625231dca533abd90a1f419b5aa5e3cb`. On page 37, Table 1016.1 note a now has all 13 lines including both distinct §1028.7 entries. Notes b and c remain with the table and their stray duplicates were removed.

## Verification and limitations

All 285 original image files remain intact. Five partial crops were superseded. Five incomplete structured fragments were retired, leaving 187 structured tables in this edition. The three tables and three restored equations use PDF images. Their values are unavailable as searchable cells or validated numerical evidence. No redistribution clearance or end-to-end AI claim review is implied.

The edition comparison covers 10,417 files including 24 new PNGs and 22 modified files. Native verification covered 574 chapter hashes and all 24 new image references in the decoded chapter. Web checks covered 578 reader indexes and local delivery of the ten sections and 25 images. Regeneration also synchronized the 2022 revision and the earlier Queens map anchor order. No embeddings were regenerated.

Run these read-only checks from the project root with the two source PDFs and Git revision `951d7b607ed72dab4b85b71c47926091876e0c91` available.

```sh
python3 -B Tools/phase3_2014_repair.py /path/to/7.pdf /path/to/10.pdf
python3 -B Tools/phase3_2014_baseline.py
python3 -B Tools/visual_baseline.py
python3 -B Tools/verify_editorial_phase_one.py
python3 -B Tools/verify_editorial_final.py
python3 -B -m unittest discover -s Tools -p 'test_editorial*.py'
```
