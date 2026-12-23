# Phase 2 legislative verification

The [reference register](editorial-legislation.tsv) covers 93 references across 85 records and 26 cited local laws. A verified relationship means the enactment adds, amends or carries the named provision, directly or through a documented change in numbering. The decision applies to removing the publisher's Appendix A pointer only. It does not certify present applicability, provide copyright clearance or remove the underlying legislative history. Dates and conditions in enacted text remain unchanged.

The review links to source pages and commencement clauses. The five numbering changes rely on these additional citations.

| Current provision | Legislative path |
|---|---|
| BC 1504.9 | Former 1504.8 in [LL 141/2013, p. 904](https://legistar.council.nyc.gov/View.ashx?M=F&ID=2945499&GUID=C6FE8279-6759-4848-AECB-42B1499DC0C3#page=904) |
| BC 1512.2 | Former 1511.2 in [LL 126/2021, p. 1188](https://legistar.council.nyc.gov/View.ashx?M=F&ID=10437878&GUID=0E171CF9-85D8-44C4-84B8-02E1F8782226#page=1188) |
| BC 1913.2 | 1918.1 became 1917.2 in [LL 141/2013, p. 1252](https://legistar.council.nyc.gov/View.ashx?M=F&ID=2945499&GUID=C6FE8279-6759-4848-AECB-42B1499DC0C3#page=1252) and then 1913.2 in [LL 126/2021, p. 1485](https://legistar.council.nyc.gov/View.ashx?M=F&ID=10437878&GUID=0E171CF9-85D8-44C4-84B8-02E1F8782226#page=1485) |
| MC 507.6 | Former 507.16 in [LL 126/2021, p. 2476](https://legistar.council.nyc.gov/View.ashx?M=F&ID=10437878&GUID=0E171CF9-85D8-44C4-84B8-02E1F8782226#page=2476) |
| MC 903.6 | Former 903.5 in [LL 126/2021, p. 2556](https://legistar.council.nyc.gov/View.ashx?M=F&ID=10437878&GUID=0E171CF9-85D8-44C4-84B8-02E1F8782226#page=2556) |

## Two unresolved relationships

- BC 101.4.6 remains intact. [LL 85/2009 §7](https://www.nyc.gov/assets/buildings/local_laws/ll85of2009.pdf#page=11) amends it and identifies LL 33/2007 as the originating law. I could not confirm the separate connection to LL 26/2008.
- AC 28-505.8 remains intact. [LL 144/2025 §2](https://legistar.council.nyc.gov/View.ashx?M=F&ID=14995216&GUID=9AD137E6-EF6B-4D1C-9417-9030F6AEEE97#page=2) changes the reporting provisions of LL 1/2018 §4. I could not establish the precise connection to the stop-work provision, so all three references remain together.

The [119 open records](editorial-open.tsv) include both holds. The earlier 202-record report is retained as historical evidence. The 83 local changes span AC 41, BC 30, MC 7 and PC 5. Native search, local downloads and the web Reader indexes were rebuilt. No semantic vectors were generated. The prior semantic release hold remains in place.

## Recheck

Run `python3 -B Tools/verify_editorial_phase_one.py` for the cumulative original-blob comparison and `python3 -B -m unittest discover -s Tools -p 'test_editorial*.py'` for the editorial tests. The verifier uses the locally built web manifest. Run `npm --prefix permitext-sync-server run test:native-reader-integrity` and `npm --prefix permitext-sync-server run verify:deploy-content` for the Reader checks.
