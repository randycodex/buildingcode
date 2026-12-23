# Per Codes product acceptance · December 19, 2026

**Stage 3 remains open.** These results cover the local working tree with synthetic data. They do not establish acceptance of a production build. See the [commercial release checklist](PER_CODES_COMMERCIAL_READINESS_2026-12-19.md) for provider and release dependencies.

## Web checks

| Workflow | Evidence |
| --- | --- |
| Free access | At 390 CSS pixels in Chrome dark mode, opened the free library, selected Building Code (2022) and reached Chapter 1. Free account write restrictions passed server tests. |
| Reader and search | Reader tabs, table rendering, section references, search HTTP and indexing, pagination, recent searches, and session isolation passed. Table 1803.3 resolves to the restored section. In Chrome, collapsing a search chapter survived reload and focus returned after keyboard navigation. |
| Projects and Notes | Created a project, entered a note, attached an image, and saved a BC §101.1 passage. Checked recovery after reload. |
| Reports | Reopened a saved report. Independently read back all 54 paragraphs in order from PDF and DOCX. The PDF matched the editor's three pages. A separate Saved export included tables and 68 images across 63 pages. |
| Calculator | The selected business space example returned 26 for 2,501 ft² and one for 2.5 ft². Zero and negative input replaced the result with a validation message. Calculation sync and report tests passed. |
| Offline | Installed 578 chapters and 32,645 sections across 22 sources. Checked source content with network access blocked, 1,226 scoped results, and nine browser durability cases. |
| Sync | Local conflict, pending edits, account isolation, comments, return sync and activity tests passed. Separate Chrome profiles retained independent layouts through project switches and reload. |
| Assistant controls | With providers disabled, checked unavailable-service feedback and stopped a delayed request. The interface offered Retry. No assessment of answers or changes to AI. |
| Accounts and billing | Local authentication, account verification, billing, routing and public surface tests passed. No external identity, email or payment flow was exercised. |

The search-only browser run passed desktop and tablet keyboard navigation and light and dark detail checks. The combined script still references the retired Evidence screen. Saved passage coverage came from the Notes workflow. The mobile web reader also opened Chapter 18, reached the Table 1803.3 anchor and loaded its 1,247 × 883 image.

## iPhone and previous acceptance

The [September acceptance run](PERMITEXT_AUDIT_ACCEPTANCE_EXECUTION_2026-09-05.md) and [December practitioner audit](../PER_CODES_PRACTITIONER_AUDIT_2026-12-11.md#physical-stress-test-on-the-latest-local-changes) document prior coverage. Nine December device checks passed on an isolated QA build. Reuse those results for unchanged behavior, with targeted checks on the intended release.

Today the installed 1.0 build 637 opened Projects in dark mode. Reader navigation from a URL was inconclusive. The simulator built before the fix but failed to launch twice. No device installation occurred.

**Major issue fixed locally.** Opening a saved note online could display a cached revision while the server checked access, even on a subsequent denial. The editor now waits for verification online. Offline fallback checks identity, deletion, archive status and visibility. Unsynced draft handling is unchanged. All 11 focused native suites passed, including delayed response, denial and offline recovery. Swift parsing passed. The patched app still needs a build and device check.

### Physical update and sync retest

Release 1.0 (638) passed the signed bundle checks and was installed in place over 637 on the iPhone 17 Pro. The device reported 638 and the process stayed running after launch. This is a development-signed Release build. Both SQLite copies in the private pre-update recovery folder passed quick checks. The delayed-response, denial, offline and recovery tests passed again locally. No live account permissions were revoked.

One isolated test project and note were created on the authorized account in the hosted workspace. The first web marker survived a browser reload.

### Apple subscription ownership · local verification

**Live Sandbox acceptance remains open.** The earlier account-link warning could result from a legitimate owner conflict or a stale installation-wide binding. The original transaction was not replayed. No Apple tester was reset and build 638 remains unchanged.

- The local iOS patch scopes test ownership by environment and original Pro transaction. It uses the existing billing account token for new purchases and checks it on explicit local restore. Previously generated device tokens remain readable. If an old device-only token is lost, the patch cannot prove ownership from that token on a new device.
- Two focused XCTest cases ran on macOS against the extracted Swift binding policy. The cases exercise unrelated purchases, renewals, legacy ownership, restore, non-owner rejection and routing to server verification.
- The local billing suite used generated signatures and isolated accounts. The backend accepted a project write after simulated purchase and again after a returning owner verified the same transaction. It rejected a different account's restore and denied project writes before purchase, for the other account, and after refund. This covers the server verification endpoint, not Apple's purchase sheet or AppStore.sync().
- The isolated staging host reported release 04e8f59b934e. Its public sign-in configuration references clerk.permitext.com and accounts.permitext.com. Both failed TLS handshakes from this Mac. Production uses different domains. Check staging sign-in and isolation before attempting a real Sandbox purchase. Keep Sandbox transactions out of production.
- On an isolated signed-in Free test account, verify a Sandbox purchase, a server-backed project write, restoration on a clean test installation, ownership refusal for a second test user and loss of access on revocation. Preserve the main installation and all existing purchase histories.

### Apple Sandbox authentication follow-up

Updated only the three public Clerk settings in the Vercel custom environment `apple-sandbox` on `permitext-apple-sandbox`. The publishable key points to clerk.per.codes, the frontend is https://clerk.per.codes and the portal is https://accounts.per.codes/sign-in. Readback confirmed custom-only scope. No changes to Clerk, signing secrets, authorized origins, production, or deployments. The serving release 04e8f59b934e still returned the previous configuration.

The public settings passed a local configuration check using Clerk's current public signing key. This does not verify the hidden staging JWT key. Database and file isolation flags, expected app and product identifiers, and root enforcement settings matched. The local auth and billing suites passed, including synthetic Apple accounts and independently signed Clerk test sessions across native and web. No live purchase or restore took place.

### Authorized staging deployment · December 19

Redeployed the archived staging source `04e8f59b934e` to the dedicated Apple Sandbox custom environment. Deployment `dpl_8ytaR2t7Dpo6RDV1mohohaTeY9i2` serves staging.permitext.com and permitext-apple-sandbox.vercel.app. Both health checks passed and both hosts returned the new Clerk frontend and sign-in portal. The former deployments remain available for rollback. No production deployment or Git push took place.

Saved a recovery copy of the signed 638 app, its preferences and app support data. Both SQLite copies passed integrity checks. Confirmed sign-out before installing development-signed staging Release 639 in place. Checked its app ID, backend URL, Clerk domain, signature and launch. The live purchase, restore and server access results still require independent confirmation.

### First live attempt on build 639

The native email form reached an additional verification step. Hosted Clerk sign-in succeeded on a different Per Codes account and the Plan screen showed Free. Build 640 compiled locally with an explicit consent step for incomplete registrations. This change was not installed or tested on the phone.

Staging recorded successful policy acceptance and billing-token requests, an Apple notification with HTTP 200, and repeated HTTP 409 verification responses. The isolated account remained Free. A notification receipt does not establish Pro access. The server rejects competing subscriptions and ownership conflicts. The precise rejection was not visible in the request status. Restore requested Sandbox credentials and did not complete. No purchase ownership or history was reset.

### Fresh Sandbox tester · build 639 · December 19

**Backend Pro access passed on staging.** The same Free Per Codes test account received an Apple subscription matching its user ID. The original tester’s conflict did not recur with the new tester. The first notification returned 503 before transaction verification. Subsequent notifications returned 200, with no proof of replay of the first event. Restore was attempted with active access and verification succeeded, but the reported device-only wording and clean-install restoration remain unverified.

At 21:36–21:37 EST, staging logged successful project sync, one note creation (201), four updates (200) and a read after reopening (200). The phone's project database contained Sandbox 639 and the returned note cache contained Pro check 639 at version 5. The personal Notebook endpoint requires backend Pro. This evidence covers the staging app and server only.

### Isolated profile restoration · December 19

Temporary staging Release 641 launched on the same physical iPhone with an empty preferences suite, separate Clerk keychain service, fresh profile mapping and separate project cache. The test profile initially held no saved entitlement. The device retained its StoreKit history. No uninstall or subscription reset occurred.

- Automatic recovery passed. At 21:54 EST the same test login recovered Apple Pro before the user tapped Restore Purchases.
- Explicit revalidation passed. The instrumented restore action began, completed StoreKit sync, received an active Apple subscription matching the signed-in user from staging and reached the linked Sandbox success branch. Staging recorded HTTP 200 verification responses at 21:56:23 and 21:56:28 EST. No new purchase was initiated.
- This verifies recovery without cached Per Codes credentials or entitlement and manual revalidation while Pro is active. It does not demonstrate the button alone unlocking a Free screen, a physical uninstall or a second-device restore.
- The first notification 503 was reproduced with a simulated signed initial notification before ownership binding on the archived staging revision. Subsequent transaction verification succeeded. The live timing supports that explanation, but logs did not include the error body. Later successful notifications do not establish redelivery of the first event.

## Remaining release checks

- On the patched iPhone build, check guest Reader, project search, and saved note opening with delayed, denied and offline access.
- Use a dedicated test account to confirm a web edit reaches iPhone and an offline phone edit reaches web exactly once after reconnection. Check attachments, timestamps, and account switching.
- Verify hosted sign-in and purchase lifecycle separately under the commercial checklist. No real payments, external messages or production changes were authorized here.

## Apple Sandbox initial notification, December 19

Staging deployment `dpl_3Dg42ToomidBPtvnFYyHFPztgdAr` uses base `04e8f59b9` with the notification patch. Both staging addresses returned healthy responses. A malformed notification returned HTTP 422 on the live Sandbox endpoint.

The isolated Vercel build ran the signed simulation twice. Concurrent SUBSCRIBED / INITIAL_BUY deliveries before account verification returned HTTP 200 and stored one receipt. Pro remained unavailable until authenticated transaction verification. Unclaimed renewal still returned 503. Owner restoration, nonowner denial and refunds passed. Local PostgreSQL accepted one receipt across duplicate inserts. The local billing suite passed.

The deployed fix applies only to isolated Sandbox testing. The subsequent live Sandbox test passed on this deployment. No purchase history was cleared.

### Live Sandbox first purchase passed

On December 20, 2026 UTC, staging issued the account token at 03:25:59.752. The initial Apple notification arrived at 03:26:07.785 and returned HTTP 200. The matching request `fdvm7-1797737167785-badf780d6677` logged the early receipt at 03:26:07.927. The app submitted verification at 03:26:09.339, 1.554 seconds after notification arrival, and received HTTP 200. The tester reported purchase success. This confirms the early notification fix on staging only.
