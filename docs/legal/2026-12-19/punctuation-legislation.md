# Legislative review of five editorial pointers

All five records have a direct connection to a cited enactment. The local change removes only the publisher's Appendix A pointer. It retains the amendment history, technical content and each representation's existing punctuation. The [record-level evidence](punctuation-legislation.json) includes the original text hashes, exact source IDs and citation targets. This review establishes legislative relationships, not current applicability or redistribution rights for referenced private standards.

| Record | Legislative evidence | Material preserved |
|---|---|---|
| 178 · BC 310.3 | [LL 77/2023 §116, PDF p. 60](https://legistar.council.nyc.gov/View.ashx?M=F&ID=12212866&GUID=AFBAB5B0-CC64-4C1F-8105-73F3D7F9DA09#page=60) amends the Residential Group R-1 provision. | Occupancy list and dash in the boarding house entry |
| 4981 · BC 2306.1 | [LL 77/2023 §219, PDF p. 123](https://legistar.council.nyc.gov/View.ashx?M=F&ID=12212866&GUID=AFBAB5B0-CC64-4C1F-8105-73F3D7F9DA09#page=123) amends allowable stress design. | Reference list and APA punctuation |
| 7825 · BC Q104.1 | [LL 77/2023 §309, PDF p. 157](https://legistar.council.nyc.gov/View.ashx?M=F&ID=12212866&GUID=AFBAB5B0-CC64-4C1F-8105-73F3D7F9DA09#page=157) addresses the modification to 3.3.9 within Q104. | All amendment instructions, antifreeze wording and Q105 heading |
| 7826 · BC Q105.1 | [LL 77/2023 §§310–315, PDF pp. 157–160](https://legistar.council.nyc.gov/View.ashx?M=F&ID=12212866&GUID=AFBAB5B0-CC64-4C1F-8105-73F3D7F9DA09#page=157) addresses 4.6.2.1, 5.3.3, 6.4.5.2, 7.2.3.1, 7.5.1 and 7.9.1 within Q105. | Replacement instructions, quotation marks and Q106 heading |
| 10795 · MC 603.9 | [LL 85/2009 §24, PDF pp. 19–20](https://www.nyc.gov/assets/buildings/local_laws/ll85of2009.pdf#page=19) amends duct joints, seams and connections. | Duct construction requirements and reference punctuation |

The web and native search texts were checked against their own pre-edit hashes. Four recorded dash offsets are used only to reconstruct the historical web text for comparison. No replacements are written to the original HTML punctuation. The [remaining 70 records](editorial-open-after-punctuation.tsv) include all seven unresolved text and hierarchy cases.

Run `python3 -B Tools/verify_editorial_phase_one.py` to verify cumulative preservation and `python3 -B -m unittest discover -s Tools -p 'test_editorial*.py'` for the regression suite. Semantic embeddings remain outside this update.
