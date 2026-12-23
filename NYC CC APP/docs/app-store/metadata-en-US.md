# Per Codes App Store Metadata — English (U.S.)

Local candidate updated December 19, 2026. The remote draft fields saved during the migration are listed in the receipt below. Bundle and product IDs remain unchanged. No submission or release is authorized by this metadata.

Prepared for App Store version 1.0. The prior `permitext` listing was saved in
App Store Connect on September 7. Those historical checks do not establish that
the rebranded listing, screenshots, native authentication, or reviewer path is
ready. Reconcile the remote fields against this target before submission.

Do not submit or release during this migration. Retain manual release and the
existing bundle ID, subscription group, products, and account identities.

## Listing

- Name: `Per Codes`
- Subtitle: `NYC Construction Codes Library`
- Primary category: `Reference`
- Secondary category: `Productivity`
- App price: `Free`
- Availability: `United States only`
- Copyright: `2026 Higinio Jimenez Manzano`
- Support URL: `https://per.codes/support`
- Marketing URL: `https://per.codes`
- Privacy Policy URL: `https://per.codes/privacy`

## Promotional text

Read and search NYC codes for free. With Pro, organize passages by project, write notes, and follow citations from Assistant answers back to the code.

## Keywords

NYC,building code,construction code,zoning,code search,projects,notes,bookmarks,reference

## Description

Per Codes is a professional workspace for reading, searching, and organizing New York City code references.

READ AND SEARCH FREE

Choose Browse codes to start without an account. Open a chapter, jump to a section, or search for a phrase across the available codes.

WORK BY PROJECT WITH PRO

Keep project details, saved passages, notes, and reports together. Ask the Assistant a question, follow citations to the source text, and add an answer to your notes. Verify answers against the cited sources.

Sign in with email, Apple, or Google to access your workspace. Pro includes 100 Assistant turns per UTC calendar month. A turn counts when an answer is completed and saved.

SUBSCRIPTION

The App Store shows the monthly price before you confirm. Apple charges your account at confirmation. Pro renews monthly unless canceled at least 24 hours before the end of the current billing period. Manage or cancel in your Apple Account subscription settings. Reading and code search remain free.

IMPORTANT SOURCE BOUNDARY

Per Codes is an independent product and is not affiliated with or endorsed by the City of New York or any government agency. Per Codes provides code-research tools, not an official agency interpretation or legal advice. Always verify consequential decisions against the identified official source and current requirements.

Terms of Service: https://per.codes/terms

Privacy Policy: https://per.codes/privacy

Subscription and Refund Policy: https://per.codes/refunds

## App Review notes

1. Select Browse codes on the welcome screen to read chapters and use Search without signing in.
2. For the Pro workspace, start at Welcome and continue with the reviewer email and password provided in the secure review fields. This account has complimentary Pro access. Open Projects, create a project, and explore Notes and Assistant. The Assistant asks for permission before sharing data with OpenAI.
3. From Projects, tap the account icon to open Settings. Plan shows access and Restore Purchases. Sign Out is in Settings. Open Profile for Delete Account. Deletion requires confirmation and does not cancel Apple billing.
4. To test the monthly subscription separately, use a signed-in Free account. Open Settings → Plan, choose the upgrade, review the terms and price, then tap Subscribe. Apple handles confirmation. The complimentary Pro account will already have access.

## Internal checks before copying review notes

Verify the reviewer credentials on a clean Release device without access to the owner's inbox. Confirm a separate Free subscription review path. Avoid deleting the reviewer account. Use disposable accounts for destructive tests. See the [historical reviewer checkpoint](../../../docs/PERMITEXT_REVIEWER_ACCESS_2026-09-07.md).

The iOS app uses StoreKit. Production transactions require Per Codes backend verification and account binding. On the current Production-targeted build, Sandbox transactions bind to the signed-in account on the device; they do not create a Production backend Pro entitlement. A local Pro display therefore does not demonstrate access to backend Pro features. Sandbox backend verification is enabled only for the separately configured isolated staging host.

**Internal submission blocker:** verify the reviewer subscription and backend-feature path on the actual final candidate. The supplied account's complimentary backend Pro grant is now explicit and disclosed in Apple notes; it is separate from a purchase. Do not describe a Sandbox purchase as activating Production backend Pro or weaken the transaction-environment guard. The completed staging Sandbox lifecycle does not establish this final-candidate path.

Confirm the actual price, trial configuration, turn allowance and payment terms in the final storefront before publication.

Per Codes Pro Monthly:

- Product ID: `com.randycodex.permitext.pro.monthly`
- Price: verify the U.S. storefront in App Store Connect
- Trial: none
- Auto-renewal: monthly until canceled

Support: `support@per.codes`

## Subscription group localization

- Subscription group display name: `Per Codes Pro`
- App Name Display Options: `Use App Name`

## Subscription localization

- Display name: `Per Codes Pro Monthly`
- Description: `Pro workspace and up to 100 Assistant turns`

## Release control

Use manual release for version 1.0 so approval does not publish the app before the final production and device checks are complete.

Manual release was saved and verified after reload on September 7. No Add for
Review, Submit for Review or public-release action has been performed. Final
submission remains after the outstanding acceptance and reviewer-access work.


## Remote draft receipt — December 19, 2026

Verified the English (U.S.) listing in App Store Connect with the name **Per Codes** and subtitle **NYC Construction Codes Library**. The subscription group displays **Per Codes Pro** and the monthly plan displays **Per Codes Pro Monthly**. Pricing and product IDs remain unchanged. No release was submitted.

## Remote draft receipt — November 10, 2026

Saved to the existing App Store Connect app 6774385434: name **per codes**, the November description and support/marketing/privacy URLs, and rebranded review notes. Reviewer credentials and contact details were retained. The existing subscription group 22140923 now displays **per codes Pro**; subscription 6777744460 displays **per codes Pro Monthly**, retaining product ID `com.randycodex.permitext.pro.monthly`, duration and pricing.

Production Server Notifications now use `https://per.codes/billing/apple/notifications`. The isolated sandbox notification URL is unchanged. The inspected iPhone screenshot slot contains no uploaded previews or screenshots. The app remains Prepare for Submission with manual release selected. No build was uploaded and no App Store submission or release was performed.
