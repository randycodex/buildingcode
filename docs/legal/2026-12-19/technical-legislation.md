# Review of editorial pointers beside tables

The [citation register](technical-legislation.tsv) links each of 37 references to an official enactment and identifies its commencement provision. All 24 selected records have a direct link to the provision, an accompanying schedule, or an identifiable predecessor. These checks establish the cited relationship only. They do not resolve current applicability or distribution rights for the table artwork.

The edits remove the separate publisher pointer to Appendix A. They retain the law numbers in the review metadata. No new statutory interpretation or correction was inserted.

## Cases requiring context

- **BC 504.3** was formerly headed Rooftop structures. [LL 20/2011 §4](https://www.nyc.gov/assets/buildings/local_laws/ll20of2011.pdf#page=2) addresses the rooftop and solar collector exclusions. [LL 126/2021 p. 567](https://legistar.council.nyc.gov/View.ashx?M=F&ID=10437878&GUID=0E171CF9-85D8-44C4-84B8-02E1F8782226#page=567) shows the heading change and the exceptions. The 2011 connection concerns these exclusions, not the modern height table as a whole.
- **BC 509.1** incorporates Table 509 on incidental uses. [LL 77/2023 §125](https://legistar.council.nyc.gov/View.ashx?M=F&ID=12212866&GUID=AFBAB5B0-CC64-4C1F-8105-73F3D7F9DA09#page=65) amends that table. A reference to MC 509.1 elsewhere in the law concerns another code.
- **FGC 503.10.2.3.2 and 503.10.2.3.3** appear under their renumbered headings in [LL 77/2023 p. 182](https://legistar.council.nyc.gov/View.ashx?M=F&ID=12212866&GUID=AFBAB5B0-CC64-4C1F-8105-73F3D7F9DA09#page=182).
- **MC 401.5** concerns the replacement of the intake opening protection table in [LL 51/2014 §26](https://www.nyc.gov/assets/buildings/local_laws/ll51of2014.pdf#page=17).

## Preservation

The 24 primary HTML regions include 43 table tags and 2,060 header and data cells. These counts include nested markup. For each primary region and ten duplicate BC regions, the complete pre-edit fragment minus the single matched note exactly equals the resulting fragment. No image-bearing record was selected.

The earlier technical review remains a pre-edit snapshot. [The current queue](editorial-open-after-technical.tsv) retains 95 records including the other 26 technical holds. Run `python3 -B Tools/verify_editorial_phase_one.py` for the cumulative baseline comparison and `python3 -B -m unittest discover -s Tools -p 'test_editorial*.py'` for the editorial tests.
