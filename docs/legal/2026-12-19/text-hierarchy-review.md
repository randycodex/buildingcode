# Text and hierarchy review

The [12-record comparison](text-hierarchy-review.tsv) records exact body hashes before each annotation and compares the source text, web download, native search projection, draft, and available prepared and duplicate HTML. All 12 remain in the 75-record hold list. No law, annotation, equation, image or index was changed.

## Five isolated pointers

BC 310.3, BC 2306.1, BC Q104.1 and MC 603.9 use an en dash in the web text and a hyphen in native search. BC Q105.1 has four opening single quotes represented as straight apostrophes in both text projections. The following Q105 and Q106 headings remain outside their respective notes. Before any removal, verify the four LL 77/2023 relationships and the MC 603.9 reference to LL 85/2009. Preserve the existing punctuation separately in each representation.

## Seven holds

| Record | Evidence and next check |
|---|---|
| AC 28-424.3 | Draft items 2.1–2.4 are marked as headings. Keep the qualifications together and retain the following Article 425 heading. |
| BC 406.4.10 | The apostrophe differs between HTML and indexed text. Items 4.1 and 4.2 are also catalog entries 359 and 360. Verify cross-links to both. |
| BC 406.9.8 | The open-lot provision has similar draft markers and punctuation but lacks matching standalone entries. Keep it distinct from the garage requirements. |
| BC 507.4 | Items 2.1 and 2.2 exist in the parent and in neighboring titles 882 and 883. Those entries have empty web bodies and native fallback text. Test deep links before editing. |
| BC 1109.7.2.2.1.1 | Seven draft delimiter hyphens correspond to a leading hyphen in the catalog title. The HTML heading has none. Check the hierarchy alongside sibling 2840. |
| MC 1105.6.3.1 | Native search retains the multiplication entity. Preserve the superscripts. Also refer the temperature-rise conversion to a technical reviewer. |
| PC 1114.3.1 | Native search retains three multiplication entities and one Greek capital sigma entity. The parent contains eight coefficient rows, including two each for 0.7 and 0.2. IDs 12719–12724 represent six rows. Green roof and grass remain in the parent. Check equation rendering, indexing and navigation separately. |

The native search decoder in AuthoredCodeStore.swift explicitly substitutes dashes and quotes but does not list decimal entities 215 or 931. This observation concerns stored search text. No device display failure was established.

[Local Law 77 of 2023 §340](https://www.nyc.gov/assets/buildings/local_laws/ll77of2023.pdf#page=169) contains the same temperature-rise pair as the local source. An 18°F interval converts to 10°C, whereas −7.8°C is the conversion of an absolute 18°F temperature. Preserve the enacted language and check for authoritative clarification separately. [Section 84, PDF pages 54–55](https://www.nyc.gov/assets/buildings/local_laws/ll77of2023.pdf#page=54) contains the runoff equations and coefficients. Keep the displayed summation operator and subscripts under separate review.

Run `python3 -B Tools/editorial_discrepancy_review.py` to print the comparison. The diagnostic comparison never writes normalized text to the library.
