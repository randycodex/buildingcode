# Per Codes release and source review

December 19, 2026 · Local changes only. This record does not certify legal clearance, delivery of a notice, or owner approval of a deployment.

## Publication

The previous pages and acceptance hashes can be recovered from Git revision c4a5ab73b under permitext-sync-server. The new HTML hashes are in approved-policy-artifacts.mjs. Support and Sources are public information pages. The three accepted documents have new IDs.

| Deployment setting | Value for this revision |
|---|---|
| PERMITEXT_TERMS_VERSION | terms-2026-12-19 |
| PERMITEXT_PRIVACY_VERSION | privacy-2026-12-19 |
| PERMITEXT_SUBSCRIPTION_POLICY_VERSION | subscriptions-2026-12-19 |

1. Review the effective date before release. If publication moves, align page dates, version identifiers and hashes. Keep prior accepted versions and records. No price, trial, renewal interval or refund window change is proposed.
2. Decide notice and renewed consent for existing users separately from new checkout. Notify affected users through the appropriate channel, including applicable [New York change notices](https://www.nysenate.gov/legislation/laws/GBS/527-A). Preserve cancellation access. Do not infer consent from previously recorded IDs.
3. Publish matching web assets, server and version settings together. Run `npm run audit:policy-publication -- --require-live` in permitext-sync-server. This checks the served bytes and the ID and URL of each policy returned by /policies/current. Verify /sources and /sources/ before releasing iOS links. Roll back policies and IDs together if mismatched.
4. Confirm the signed-in subscriber can open Manage Subscription and complete cancellation, even after using a sign-in relay or switching devices. Verify Stripe portal and Apple settings on real accounts under separate authorization. Verify the subscriber receives a retainable acknowledgment even when closing Checkout before returning to the printable page.

### Suggested account notice

We’ve clarified how Per Codes handles property lookups, project information and report exports. On iOS, leaving a changed address field or saving a project can start a lookup. You can leave the field blank. Our new Sources & Copyright page lists coverage dates and links to City publications. We’ve also explained how cancellation affects access to projects, notes and reports. Review the [Terms](https://per.codes/terms), [Privacy Policy](https://per.codes/privacy) and [Subscription and Refund Policy](https://per.codes/refunds).

## Support and billing

- Preserve the first refund request timestamp, including requests from alternate addresses. Compare it with the verified charge time in UTC. Check ownership separately before acting. Apply the 72-hour rule to initial and renewal Stripe charges regardless of use. Consider statutory and exceptional remedies outside the window. Direct Apple refund requests to Apple. Do not collect secrets, card numbers or unredacted receipts.
- Acknowledge urgent issues within one business day and routine requests within two as operating targets. Verify delivery and reply handling at support@per.codes. Escalate security cases privately. For privacy requests, check hosted content, authentication cleanup, mailbox records and entitled retention exceptions separately.
- For a correction or rights concern, log date, affected edition, provision or asset, authority link, asserted interest, affected uses, owner and outcome. Preserve original evidence. Verify against the enactment and applicable date. Escalate unresolved claims to counsel. This review authorizes no library changes.
- Confirm provider responsibility for annual reminders and obtain delivery evidence. [California guidance](https://oag.ca.gov/node/608083) describes the communication channel and required content. Reconcile covered subscriptions separately from marketing email preferences. A product-email subscriber list excludes some paying users and includes some non-subscribers.

### Annual reminder review

From permitext-sync-server, feed a verified, private JSON array to `node scripts/renewal-reminders.mjs` on standard input. The script runs locally. It does not retrieve accounts, schedule work, send messages or record delivery. Use opaque subscription references without customer names, email or payment information. Include active renewing plans only or mark nonrenewing plans false. Verify the actual provider price before use.

```json
[{"ref":"example-1","provider":"stripe","renewing":true,"started":"2026-01-10","lastDelivered":null,"monthlyUSDCents":2000,"nextCharge":"2027-01-10"}]
```

Use UTC dates and provider apple or stripe. The tool flags anniversaries within 30 days and overdue records. The 30 days are a planning buffer. Review weekly, reconcile missing or uncertain subscriptions separately, use the appropriate enrollment or interaction channel, and update lastDelivered only from confirmed delivery. Investigate failures and suppress duplicate provider notices. Do not commit real inputs or output.

## Evidence for counsel

- [Visual review register](visual-review.tsv) contains 1,358 tracked asset paths with SHA-256 digests. All 680 zoning files, 77 matched 2022 construction files and three FDNY files agreed with prior hashes. 598 other files had no comparison in the two manifests used. A hash establishes file identity only. Collection URLs are starting points. Review embedded images separately. Record authorship, enactment page, acquisition terms, legal basis and scope for viewing, downloads, AI processing, reports and marketing before changing any pending status.
- [Editorial review register](editorial-review.tsv) contains 1,130 document records flagged by a case-insensitive editor’s note scan, with record IDs and download hashes. Repeated notes may represent a single work. Verify the source of each distinct note and separate enacted footnotes from commentary. The registers include identifiers and hashes only, with no excerpted code or copied artwork.
- The [Council enactment](https://legistar.council.nyc.gov/View.ashx?M=F&ID=11077547&GUID=0E06EFD0-1270-46D1-81E1-73F6B48B3548) contains figure numbers and captions at PDF pages 192, 195 and 197 for FC 503.2.7.2.1, 503.2.9 and 503.4.1 respectively. The separate [FDNY publication](https://www.nyc.gov/assets/fdny/downloads/pdf/about/chapter-5-2022.pdf) supplies the locally recorded images at pages 7, 9 and 11. Legislative references support provenance. This check did not establish pixel identity, original authorship or a use-specific license.
- For the XML compilation, ask the City and American Legal for applicable download terms, any publisher-only material to exclude and any required attribution. For graphics, ask agencies about third-party artwork or basemaps and permitted commercial offline and report uses. Keep replies with acquisition evidence.
- Administrative snapshot differences, history gaps and rights decisions remain open. See the [original findings](../../PER_CODES_LEGAL_REVIEW_2026-12-19.md). The library, rights settings and source manifests were deliberately left unchanged.
