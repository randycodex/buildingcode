# Per Codes commercial readiness · December 19, 2026

**Hold the public paid launch pending release-specific evidence.** This is a local engineering review for US subscriptions. It does not authorize a purchase, release, provider configuration change, notice or legal sign-off. All production approval fields remain untouched.

## Prioritized launch checklist

| Priority | Decision and owner | Evidence needed to close |
|---|---|---|
| P0 · Web sales | Operator and engineering — confirm final Stripe configuration | Run the production gate for the chosen commit. Verify the live $20 USD price, one-month interval, no trial, exclusive automatic tax and webhook events. The runtime key needs Price read access and Tax Settings read access if the Price inherits its tax behavior. Confirm the portal allows cancellation. Record only the result and timestamp. |
| P0 · Web sales | Operator — exercise the purchase lifecycle with separate authorization | On the chosen release verify consent, activation once, cancellation, a refund request inside 72 hours, reversal and replay handling. Capture a retainable acknowledgment even when the customer closes Stripe before returning. The September exercise passed on an earlier release. Do not repeat a real charge without approval. |
| P0 · Recurring billing | Operator — confirm subscriber communications | Verify the acknowledgment and any material-change notice or renewed consent for existing accounts. Assign responsibility for applicable annual reminders separately for Apple and Stripe, with delivery evidence. The offline reminder script produces drafts only. Confirm support receives cancellation, refund and privacy requests. |
| P0 · Apple sales | Release owner — verify actual StoreKit behavior | Verify the submitted product and bundle on the intended TestFlight build. Demonstrate fresh purchase, restore after reinstall, correct account ownership, revocation, cancellation route and review access. Isolate Sandbox from live payments and customer data. Match App Store privacy answers to the shipping binary. |
| P0 · Accounts | Engineering — verify hosted identity and data lifecycle | On dedicated authorized accounts exercise new and returning sign-in for each offered provider, sign-out, account switch, export and deletion. Verify Clerk, hosted PostgreSQL, private files, entitlement cleanup and offline data boundaries. Confirm a second user's records remain intact. |
| P0 · Operations | Operator — close loss and spend controls | Confirm delivery of monitoring and spend alerts, stop and recovery behavior, and rollback ownership. Reuse existing accepted evidence where applicable. The prior manual pause alone did not prove automatic threshold linkage. No customer-facing pause drill. |
| P0 · Release | Release owner — reconcile evidence | Select the precise candidate, run the deployment and policy audits against the serving release, and bind receipts to that commit. Reconcile the already recorded NY registration, saved certificate and Stripe tax decision. Check the December 21 filing reminder in the [acceptance record](BETA1_PUBLIC_RELEASE_ACCEPTANCE_RECORD.md) against the actual assigned schedule. Do not repeat registration. |

These workstreams overlap the machine release gates. A failed evidence gate alone does not establish a product failure. The [release record](BETA1_PUBLIC_RELEASE_ACCEPTANCE_RECORD.md) also includes noncommercial requirements, including Research limitations and separate owner approval. The library rights review remains independent.

## Evidence from this pass

- Live [policies](https://per.codes/policies/current) matched the three December 19 approved identifiers, canonical URLs and exact local hashes. No policy text was rewritten. Recheck after deployment.
- The public [release](https://per.codes/release) identified commit 4fb547b154b712aedc2696606e9511a95134a5ee. [Health](https://per.codes/health) reported PostgreSQL storage and throttling, configured authentication, a live publishable key and configured monitoring. Configuration does not prove successful delivery. Public Clerk metadata indicated production mode, email verification, Apple, Google, Microsoft, native API and Apple association. The shell lacked current server configuration for a complete portal check.
- Vercel declined permission to list project environment metadata. No secret values were requested from Vercel. No usable live Stripe key and Price pair was available in the local production snapshot. No authenticated Stripe lookup, live transaction, identity deletion, hosted database exercise, customer message or production change took place.
- Local fixes cover per-checkout renewal consent and policy identification, Stripe plan validation, cancellation when the sale price is unavailable, printable renewal terms before and after checkout, Apple configuration checks, exact policy file checks, offline account ownership and sanitized diagnostics. A checkout record in Stripe requires an actual submitted session. No automatic email service was enabled.
- Passed the full beta suite, public policy audit, legal pages and renewal draft tests, account isolation and offline contracts, private-file checks, iOS manifest checks, notebook dependency checks and web checkout simulation. Chrome verified mobile dark and desktop light pages and the two acknowledgment return paths. These checks did not use a physical iPhone or complete a purchase.
- A disposable local PostgreSQL cluster passed the event-order and readiness tests with synthetic records, 1,673 bridged requests, zero external database requests and zero provider requests. Concurrent throttling allowed 30 of 50 requests and reset on schedule. The cluster was stopped.
- The Apple root pin set matched the three [Apple PKI root certificates](https://www.apple.com/certificateauthority/). Verify the deployed values independently. No approval of an unverified certificate set is implied.

## Release checks

From permitext-sync-server, run the following read-only or mock checks. The release audit continues to fail until production receipts have been accepted. Live Stripe verification requires a separately configured operator environment. Keep keys and personal records out of the repository.

```sh
npm run test:beta1
npm run test:privacy
npm run test:rate-limit
npm run test:admin-auth
node tests/legal-pages-contract.mjs
node tests/marketing-upgrade-intent.mjs
node tests/renewal-reminders.mjs
node tests/web-account-isolation-contract.mjs
node tests/web-account-mutation-isolation-contract.mjs
node tests/offline-notebook-durability-contract.mjs
node scripts/audit-policy-publication.mjs --require-live
node scripts/audit-public-beta-readiness.mjs --require-ready
```

Review [NY GBL §527-a](https://www.nysenate.gov/legislation/laws/GBS/527-A) for renewal consent, notices and cancellation, [California AG guidance](https://oag.ca.gov/node/608083) for applicable annual reminders, [Stripe Tax behavior](https://docs.stripe.com/tax/products-prices-tax-codes-tax-behavior) for inherited settings, and [Apple review guidelines](https://developer.apple.com/app-store/review/guidelines/) for subscriptions and privacy. Confirm jurisdiction and applicability before changing customer terms.
