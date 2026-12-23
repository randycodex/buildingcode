# Per Codes internal rights review · December 19, 2026

[Open the register](register.tsv) · [Read-only verifier](verify.py)

**Release decision remains open.** No specific current file was established to require a new paid license in every channel. No blanket commercial grant was established either. An internal hold means clearance evidence is incomplete. It neither changes the product nor determines infringement. This review covers the local NYC library, excluding software dependencies, user uploads, branding, historical deployment archives and signed account agreements unavailable for review.

## How to use the register

Import as UTF-8, tab-separated text with all columns treated as text. Filter by authorization and route, then use package, kind and item together as the key. Priority 1 covers decisions to address first. Priority 2 covers verification and potential omissions. The 5,132 rows include overlapping evidence about the same content. Never sum them as licenses or separate works.

| Decision | Rows | Meaning |
|---|---:|---|
| HOLD | 1,405 | 1,381 files, 22 embedded graphics and two retained editorial records. Review exact use before signing off. |
| TRACE | 17 | One XML input, two ICC HTML references and 14 specialty PDFs. Retrieve acquisition terms and original grants. A source entry does not imply full reproduction. |
| BOUNDARY | 5 | Do not add protected NFPA, ASHRAE, ICC, publisher or map material outside the adopted scope without permission or a documented independent basis. These rows are exclusions to check, not findings that the works ship. |
| GAP | 9 | Three Appendix R mirror references, one empty zoning tag and five selected specialty or existing-building references. No separate graphic confirmed for these occurrences. |
| VERIFY | 3,696 | Verify enacted scope, provenance and exclusions. Includes two COMcheck name mentions, two stylesheets and 1,128 completed editorial decisions. |

## Authorization queue in order

1. **AL-XML and AL-DOB.** Retrieve any export, account and download terms in effect at acquisition. Ask NYC Law Department and American Legal about the XML archive, 388 image origin leads and retained notes AC 28-103.32.1 and BC 3314.20. Confirm publisher-only additions and downstream grants. The 389th image is included in the DOB review. Do not assume publisher ownership from a hostname. [Bulk access provision](https://codelibrary.amlegal.com/codes/newyorkcity/latest/NYCadmin/0-0-0-4104) and [publisher relationship](https://www.nyc.gov/site/law/public-resources/laws-of-the-city-of-new-york.page).
2. **Private standards.** Filter authorization to “Trace private standards” for eight exact files. Four K101.1 elevator panels, two Appendix R hanger details and two soil table files warrant source tracing. Ask DOB for credits, modification history and grants before approaching ASME, ASTM or another creator. Distinguish the hanger details from the three R102.1 exceptions. [Legislative page leads](../visual-phase-two/phase-two-final.md).
3. **ICC, ENERGY, ASHRAE and ELECTRIC.** Check the two recorded 2014 BC Chapters 7 and 10 semantic references for retained proprietary structure and acquisition restrictions. Verify the 19 records in ECC/32000013 against NYC adoption, separately from the private ASHRAE 90.1 publication. Retain the NYC-only electrical boundary. Use the [ICC request form](https://www.iccsafe.org/copyright-permission-request-form/) only for identified protected material that requires permission. No general ICC license recommendation.
4. **DCP and AL-DOB maps.** Trace 702 zoning graphics and 100 construction cartographic or sheet files to enactment, base layers, credits and authors. Check offline and export rights to the complete sheet. [DCP disclaimer](https://zr.planning.nyc.gov/disclaimer).
5. **DOB14, AL-DOB and FDNY.** Review the remaining artwork by origin. Separate faithful in-context use of functional content from standalone artwork and promotional use. Include all 309 historical graphics and FDNY Figures 503.2.7.2.1, 503.2.9 and 503.4.1. Check the 19 graphic exceptions and two notes by filtering exception to nonempty. EBC, STATUTE and STYLE cover future-edition material, statutory extracts and CSS authorship respectively.

For each channel record a basis, supporting document, territory, edition, term, permitted modifications, attribution, downstream sharing and restrictions. Separate free display, paid features, native bundling, persistent offline copies, PDF/DOCX embeds, redistribution by clients, marketing and research processing. Initial states are conservative review recommendations, not measurements of where each item appears. Silence, a hash match, attribution and internal approval do not grant permission. Where protected expression remains without another defensible basis, secure a written grant covering the intended channel or withhold that use pending a decision. Refer disputed adoption, contract and fair-use questions to counsel. No correspondence has been sent.

The legal distinctions follow [Georgia v. Public.Resource.Org](https://www.supremecourt.gov/opinions/19pdf/18-1150_new_d18e.pdf), [ICC v. UpCodes](https://www.copyright.gov/fair-use/summaries/intlcodecouncil-upcodes-sdny2020.pdf), [17 USC 106](https://www.law.cornell.edu/uscode/text/17/106), [17 USC 107](https://www.law.cornell.edu/uscode/text/17/107) and [NYC site terms](https://www.nyc.gov/main/terms-of-use). Review separately for each use. This inventory is not legal advice.

## Reconciliation

The snapshot covers 574 chapter files, two companion HTML files, 1,452 table occurrences and 32,667 web document records including vocabulary, grouped into 536 rows with exact member IDs. The editorial rows overlap web groups. Table hashes cover structure, chapter hashes cover original bytes, and web group hashes cover canonical sorted ID and record pairs. Each embedded image is keyed by chapter and ordinal. Labels are lookup aids. Source URLs may be collection leads rather than proof of adoption. The 44 standalone graphics without resolved chapter use still appear in the active web asset manifest.

Run `python3 -B docs/legal/2026-12-19/rights-register/verify.py` from the project root. It compares the full snapshot without writing. Later approval entries or corpus changes will cause a difference requiring deliberate reconciliation. Never discard recorded permissions to restore a passing comparison.
