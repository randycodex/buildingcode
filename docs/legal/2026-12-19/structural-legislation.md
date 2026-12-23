# Structural and paired annotation review

[The occurrence register](structural-legislation.tsv) traces 34 references from 29 distinct source nodes across 20 records. It identifies the section or heading to which each note was attached. The links verify legislative relationships. They do not establish a complete amendment history, applicability for any particular project or distribution rights for other content.

## Findings

- All 11 single-note records had matching legislative support. BC 1008.2.1 traces to [LL 47/2010 §3](https://www.nyc.gov/assets/buildings/local_laws/ll47of2010.pdf#page=2) through the [2021 renumbering on PDF page 929](https://legistar.council.nyc.gov/View.ashx?M=F&ID=10437878&GUID=0E171CF9-85D8-44C4-84B8-02E1F8782226#page=929).
- Seven paired Administrative Code records cross an article boundary. The second annotations appear under Articles 308, 309, 311, 312, 314, 421 and 422 respectively. The text and all headings remain intact. Article 314 is expressly reserved in [LL 126/2021, PDF page 203](https://legistar.council.nyc.gov/View.ashx?M=F&ID=10437878&GUID=0E171CF9-85D8-44C4-84B8-02E1F8782226#page=203).
- For AC 28-308.7, the rules provision appeared under [former §28-308.9](https://www.nyc.gov/assets/buildings/local_laws/ll87of2009.pdf#page=21). The [renumbering on PDF page 192](https://legistar.council.nyc.gov/View.ashx?M=F&ID=10437878&GUID=0E171CF9-85D8-44C4-84B8-02E1F8782226#page=192) distinguishes it from the former early compliance provision.
- The two Appendix K records contain four separate editorial pointers. [LL 77/2023, PDF page 150](https://legistar.council.nyc.gov/View.ashx?M=F&ID=12212866&GUID=AFBAB5B0-CC64-4C1F-8105-73F3D7F9DA09#page=150) covers conveyor headings 6.11 and 6.12 and the antislide device amendment. [PDF page 156](https://legistar.council.nyc.gov/View.ashx?M=F&ID=12212866&GUID=AFBAB5B0-CC64-4C1F-8105-73F3D7F9DA09#page=156) covers Part X scope. The legislative instructions to delete or revise sections were preserved.

## Scope of the local changes

Only the identified editorial elements and corresponding text projections were removed. The [75 records still on hold](editorial-open-after-structure.tsv) include the other 12 structural cases. No table, drawing, equation or image was selected. The historical reviews remain reproducible from pinned inputs. Run `python3 -B Tools/verify_editorial_phase_one.py` for the cumulative comparison and `python3 -B -m unittest discover -s Tools -p 'test_editorial*.py'` for the regression suite. The separate semantic index release hold remains in effect.
