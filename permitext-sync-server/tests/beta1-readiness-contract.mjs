import {
  beta1ConfigurationReadiness,
  expectedStripeProPrice,
  requiredStripeWebhookEvents,
  resolvedStripePriceTaxBehavior,
  verifyLiveStripeReadiness
} from "../beta1-readiness.mjs";
import { readFile } from "node:fs/promises";

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

import { approvedPolicyEnvironment } from "../approved-policy-artifacts.mjs";
import { expectedAppleRootFingerprints } from "../apple-sandbox-readiness.mjs";

const completeEnvironment = {
  VERCEL_ENV: "production",
  DATABASE_URL: "postgres://contract",
  BLOB_READ_WRITE_TOKEN: "vercel_blob_contract",
  ...approvedPolicyEnvironment("https://permitext.com"),
  STRIPE_SECRET_KEY: "sk_live_contract",
  STRIPE_PRO_PRICE_ID: "price_contract",
  STRIPE_WEBHOOK_SECRET: "whsec_contract",
  PERMITEXT_STRIPE_TAX_MODE: "automatic",
  PERMITEXT_STRIPE_PRICE_TAX_BEHAVIOR: "exclusive",
  APPLE_BUNDLE_ID: "com.randycodex.permitext",
  STOREKIT_PRO_PRODUCT_ID: "com.randycodex.permitext.pro.monthly",
  APPLE_APP_STORE_ROOT_SHA256_FINGERPRINTS: expectedAppleRootFingerprints.join(","),
  CLERK_PUBLISHABLE_KEY: "pk_live_contract",
  CLERK_SECRET_KEY: "sk_live_contract",
  CLERK_AUTHORIZED_PARTIES: "https://permitext.com,https://www.permitext.com",
  CLERK_FRONTEND_API_URL: "https://clerk.permitext.com",
  CLERK_ACCOUNT_PORTAL_URL: "https://accounts.permitext.com/sign-in",
  PERMITEXT_RESEARCH_MAX_REQUEST_USD: "0.50",
  PERMITEXT_RESEARCH_USER_DAILY_CAP_USD: "5",
  PERMITEXT_RESEARCH_USER_MONTHLY_CAP_USD: "7",
  PERMITEXT_RESEARCH_DAILY_CAP_USD: "25",
  PERMITEXT_RESEARCH_MONTHLY_CAP_USD: "100",
  PERMITEXT_RESEARCH_INPUT_USD_PER_MILLION_TOKENS: "1",
  PERMITEXT_RESEARCH_CACHED_INPUT_USD_PER_MILLION_TOKENS: "0.1",
  PERMITEXT_RESEARCH_OUTPUT_USD_PER_MILLION_TOKENS: "5",
  PERMITEXT_RESEARCH_PRICING_VERSION: "contract-v1"
};
assert(beta1ConfigurationReadiness(completeEnvironment).ready, "Complete Beta 1 configuration was rejected.");
assert(
  beta1ConfigurationReadiness({
    ...completeEnvironment,
    PERMITEXT_RESEARCH_PAID_TURNS_ENABLED: "0"
  }).ready,
  "Beta 1 readiness required Research pack configuration while paid turns were disabled."
);
const paidTurnsEnvironment = {
  ...completeEnvironment,
  PERMITEXT_RESEARCH_PAID_TURNS_ENABLED: "1",
  STRIPE_RESEARCH_TURNS_25_PRICE_ID: "price_research_25",
  STRIPE_RESEARCH_TURNS_100_PRICE_ID: "price_research_100",
  STOREKIT_RESEARCH_TURNS_25_PRODUCT_ID: "com.randycodex.permitext.research.turns.25",
  STOREKIT_RESEARCH_TURNS_100_PRODUCT_ID: "com.randycodex.permitext.research.turns.100"
};
assert(
  beta1ConfigurationReadiness(paidTurnsEnvironment).ready,
  "Beta 1 readiness rejected complete paid Research turn pack configuration."
);
const missingPaidTurnsConfiguration = beta1ConfigurationReadiness({
  ...paidTurnsEnvironment,
  STRIPE_RESEARCH_TURNS_100_PRICE_ID: "",
  STOREKIT_RESEARCH_TURNS_25_PRODUCT_ID: ""
});
assert(
  !missingPaidTurnsConfiguration.ready &&
    !missingPaidTurnsConfiguration.checks.find((item) => item.id === "stripe-research-turn-packs")?.ready &&
    !missingPaidTurnsConfiguration.checks.find((item) => item.id === "apple-research-turn-packs")?.ready,
  "Beta 1 readiness accepted incomplete paid Research turn pack configuration."
);
assert(
  !beta1ConfigurationReadiness({ ...completeEnvironment, CLERK_SECRET_KEY: "" }).ready,
  "Beta 1 readiness accepted missing Clerk verification."
);
assert(
  !beta1ConfigurationReadiness({ ...completeEnvironment, DATABASE_URL: "" }).ready,
  "Beta 1 readiness accepted ephemeral JSON storage for public production."
);
assert(
  !beta1ConfigurationReadiness({ ...completeEnvironment, BLOB_READ_WRITE_TOKEN: "" }).ready,
  "Beta 1 readiness accepted missing private asset storage."
);
assert(
  !beta1ConfigurationReadiness({
    ...completeEnvironment,
    PERMITEXT_STRIPE_TAX_MODE: "",
    PERMITEXT_STRIPE_PRICE_TAX_BEHAVIOR: ""
  }).ready,
  "Beta 1 readiness accepted an unconfigured Stripe tax decision."
);
assert(
  !beta1ConfigurationReadiness({
    ...completeEnvironment,
    PERMITEXT_STRIPE_PRICE_TAX_BEHAVIOR: "unspecified"
  }).ready,
  "Beta 1 readiness accepted an unspecified Stripe Price tax behavior."
);
assert(
  resolvedStripePriceTaxBehavior({ currency: "usd", tax_behavior: "unspecified" }, "inferred_by_currency") === "exclusive",
  "Stripe's documented USD inferred tax behavior did not resolve to exclusive."
);
assert(
  resolvedStripePriceTaxBehavior({ currency: "usd", tax_behavior: "inclusive" }) === "inclusive",
  "An explicit inclusive Stripe Price behavior was not preserved."
);
assert(
  resolvedStripePriceTaxBehavior({ currency: "eur", tax_behavior: "unspecified" }) === null,
  "A non-USD inferred tax behavior was accepted without an explicit contract."
);
assert(
  !beta1ConfigurationReadiness({ ...completeEnvironment, PERMITEXT_TERMS_VERSION: "" }).ready,
  "Beta 1 readiness accepted missing approved policy-version configuration."
);
const insufficientUserMonthlyBudget = beta1ConfigurationReadiness({
  ...completeEnvironment,
  PERMITEXT_RESEARCH_USER_MONTHLY_CAP_USD: "6.99"
});
assert(
  !insufficientUserMonthlyBudget.ready &&
    !insufficientUserMonthlyBudget.checks.find((item) =>
      item.id === "research-beta1-user-monthly-budget"
    )?.ready,
  "Beta 1 readiness accepted a per-user monthly spend cap that cannot support the retained 100-turn allowance."
);
const excessiveUserMonthlyBudget = beta1ConfigurationReadiness({
  ...completeEnvironment,
  PERMITEXT_RESEARCH_USER_MONTHLY_CAP_USD: "7.01"
});
assert(
  !excessiveUserMonthlyBudget.ready &&
    !excessiveUserMonthlyBudget.checks.find((item) =>
      item.id === "research-beta1-user-monthly-budget"
    )?.ready,
  "Beta 1 readiness accepted a per-user monthly spend cap above the approved $7 ceiling."
);
assert(
  !beta1ConfigurationReadiness({
    ...completeEnvironment,
    PERMITEXT_RESEARCH_MONTHLY_CAP_USD: "100.01"
  }).ready,
  "Beta 1 readiness accepted a Research budget above the owner's $100 monthly maximum."
);

const liveStripe = await verifyLiveStripeReadiness(completeEnvironment, {
  fetchImplementation: async (url) => {
    if (url.endsWith("/v1/tax/settings")) return Response.json({ defaults: { tax_behavior: "inferred_by_currency" } });
    if (url.includes("/v1/prices/")) {
      return new Response(JSON.stringify({
        id: "price_contract",
        livemode: true,
        active: true,
        type: "recurring",
        currency: expectedStripeProPrice.currency,
        unit_amount: expectedStripeProPrice.unitAmount,
        recurring: { interval_count: 1, usage_type: "licensed", interval: expectedStripeProPrice.interval },
        tax_behavior: "unspecified"
      }), { status: 200 });
    }
    return new Response(JSON.stringify({
      data: [{
        url: "https://permitext.com/billing/stripe/webhook",
        status: "enabled",
        enabled_events: [...requiredStripeWebhookEvents]
      }]
    }), { status: 200 });
  }
});
assert(liveStripe.ready, "Valid live Stripe price and webhook configuration was rejected.");
assert(
  liveStripe.price.currency === "usd" &&
    liveStripe.price.unitAmount === 2_000 &&
    liveStripe.tax.ready &&
    liveStripe.tax.providerPriceBehavior === "unspecified" &&
    liveStripe.tax.resolvedPriceBehavior === "exclusive",
  "Live Stripe readiness did not preserve the expected USD $20 price and tax evidence."
);

const wrongAmountStripe = await verifyLiveStripeReadiness(completeEnvironment, {
  fetchImplementation: async (url) => {
    if (url.includes("/v1/prices/")) {
      return new Response(JSON.stringify({
        id: "price_contract",
        livemode: true,
        active: true,
        type: "recurring",
        currency: "usd",
        unit_amount: 1_499,
        recurring: { interval_count: 1, usage_type: "licensed", interval: "month" },
        tax_behavior: "exclusive"
      }), { status: 200 });
    }
    return new Response(JSON.stringify({
      data: [{
        url: "https://permitext.com/billing/stripe/webhook",
        status: "enabled",
        enabled_events: [...requiredStripeWebhookEvents]
      }]
    }), { status: 200 });
  }
});
assert(!wrongAmountStripe.ready, "Live Stripe readiness accepted a non-$20 Pro price.");

const mismatchedTaxStripe = await verifyLiveStripeReadiness(completeEnvironment, {
  fetchImplementation: async (url) => {
    if (url.includes("/v1/prices/")) {
      return new Response(JSON.stringify({
        id: "price_contract",
        livemode: true,
        active: true,
        type: "recurring",
        currency: "usd",
        unit_amount: 2_000,
        recurring: { interval_count: 1, usage_type: "licensed", interval: "month" },
        tax_behavior: "inclusive"
      }), { status: 200 });
    }
    return new Response(JSON.stringify({
      data: [{
        url: "https://permitext.com/billing/stripe/webhook",
        status: "enabled",
        enabled_events: [...requiredStripeWebhookEvents]
      }]
    }), { status: 200 });
  }
});
assert(
  !mismatchedTaxStripe.ready && !mismatchedTaxStripe.tax.ready,
  "Live Stripe readiness accepted a Price tax behavior that differed from the explicit decision."
);

const migrationEnvironment = {
  ...completeEnvironment,
  PERMITEXT_PUBLIC_BASE_URL: "https://per.codes"
};
const migrationStripeFetch = (endpoint, status = "enabled", events = requiredStripeWebhookEvents) => async (url) =>
  Response.json(url.includes("/v1/prices/") ? {
    id: "price_contract", livemode: true, active: true, type: "recurring",
    currency: "usd", unit_amount: 2000, recurring: { interval_count: 1, usage_type: "licensed", interval: "month" }, tax_behavior: "exclusive"
  } : { data: [{ url: endpoint, status, enabled_events: events }] });
for (const endpoint of [
  "https://permitext.com/billing/stripe/webhook",
  "https://permitext-sync.vercel.app/billing/stripe/webhook"
]) {
  const environment = { ...migrationEnvironment, PERMITEXT_STRIPE_WEBHOOK_URL: endpoint };
  const configuration = beta1ConfigurationReadiness(environment);
  assert(configuration.ready && configuration.endpoints.stripeWebhook === endpoint,
    "Moving the public website must allow an explicitly retained compatible webhook.");
  const result = await verifyLiveStripeReadiness(environment, { fetchImplementation: migrationStripeFetch(endpoint) });
  assert(result.ready && result.webhook.url === endpoint,
    "The retained webhook must still pass live endpoint and Price validation.");
  for (const [status, events] of [["disabled", requiredStripeWebhookEvents], ["enabled", []]]) {
    assert(!(await verifyLiveStripeReadiness(environment, {
      fetchImplementation: migrationStripeFetch(endpoint, status, events)
    })).ready, "Retaining an endpoint must not bypass enabled status or required events.");
  }
}
for (const endpoint of [
  "https://unexpected.example/billing/stripe/webhook",
  "http://permitext.com/billing/stripe/webhook",
  "https://permitext.com/other-path",
  "https://permitext.com/billing/stripe/webhook?override=1",
  "https://permitext.com/billing/stripe/webhook#fragment",
  "https://user:password@permitext.com/billing/stripe/webhook",
  "https://permitext.com:8443/billing/stripe/webhook"
]) {
  const environment = { ...migrationEnvironment, PERMITEXT_STRIPE_WEBHOOK_URL: endpoint };
  assert(!beta1ConfigurationReadiness(environment).ready, "An unsupported webhook override was accepted.");
  let rejected = false, called = false;
  try {
    await verifyLiveStripeReadiness(environment, { fetchImplementation: async () => { called = true; } });
  } catch { rejected = true; }
  assert(rejected && !called, "Invalid webhook configuration must fail before a provider request.");
}

const vercelConfiguration = JSON.parse(
  await readFile(new URL("../vercel.json", import.meta.url), "utf8")
);
const packageConfiguration = JSON.parse(await readFile(new URL("../package.json", import.meta.url), "utf8"));
const productionBuildCommand = vercelConfiguration.buildCommand === "npm run build:production"
  ? packageConfiguration.scripts["build:production"] : vercelConfiguration.buildCommand;
assert(
  productionBuildCommand?.includes("scripts/verify-production-deploy.mjs"),
  "Vercel Production can deploy without the commercial configuration and live Stripe gate."
);
const deployGate = await readFile(
  new URL("../scripts/verify-production-deploy.mjs", import.meta.url),
  "utf8"
);
assert(
  deployGate.includes('process.env.VERCEL_ENV !== "production"') &&
    deployGate.includes("beta1ConfigurationReadiness()") &&
    deployGate.includes("verifyLiveStripeReadiness()") &&
    deployGate.includes("productionDeploymentReadiness({"),
  "The Production deploy gate no longer verifies configuration, live Stripe, release identity, and external monitoring."
);



assert(resolvedStripePriceTaxBehavior({currency:"usd", tax_behavior:"unspecified"}) === null, "Do not guess the account default.");
assert(resolvedStripePriceTaxBehavior({currency:"usd", tax_behavior:"unspecified"}, "inclusive") === "inclusive", "Honor an explicit account override.");
for (const override of [
  {APPLE_APP_STORE_ROOT_SHA256_FINGERPRINTS: "AABBCC"},
  {STOREKIT_PRO_PRODUCT_ID: "wrong"}, {APPLE_BUNDLE_ID: "wrong"},
  {PERMITEXT_STRIPE_PRICE_TAX_BEHAVIOR: "inclusive"},
  {PERMITEXT_PUBLIC_BASE_URL: "https://invalid.example"},
  {PERMITEXT_PRIVACY_VERSION: "stale"}
]) {
  assert(!beta1ConfigurationReadiness({...completeEnvironment,...override}).ready, "Invalid production identifiers passed.");
}
console.log("permitext Beta 1 readiness contract passed");
