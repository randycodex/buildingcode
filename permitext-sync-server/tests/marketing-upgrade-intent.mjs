import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const app = await readFile(new URL('../public/app.js', import.meta.url), 'utf8');
const source = app.slice(app.indexOf('const proUpgradeIntentKey'), app.indexOf('let resumingProSave'));
function browser(search = '', store = new Map()) {
  const opened = [];
  let account = null;
  let dialog = null;
  const context = vm.createContext({
    URL, URLSearchParams, Date,
    location: { search, href: `https://permitext.com/workspace${search}` },
    history: { replaceState(_state, _title, url) { context.cleanedURL = url; } },
    sessionStorage: { getItem: key => store.get(key), setItem: (key, value) => store.set(key, value), removeItem: key => store.delete(key) },
    activeAccount: () => account,
    isProAccount: () => account?.plan === 'pro',
    document: { querySelector: () => dialog },
    toggleAccountDialog: options => opened.push(options)
  });
  vm.runInContext(source, context);
  return { context, opened, store, account: value => { account = value; }, dialog: value => { dialog = value; }, run: () => vm.runInContext('resumeProUpgradeIntent()', context) };
}
const plain = browser();
await plain.run();
assert.equal(plain.opened.length, 0, 'Normal workspace visits must not open checkout');
const guest = browser('?intent=upgrade-pro&other=keep');
await guest.run();
assert.equal(guest.opened.length, 1);
assert.equal(guest.context.cleanedURL, '/workspace?other=keep');
guest.dialog({ open: true, dataset: {proUpgrade: 'true'} });
await guest.run();
assert.equal(guest.opened.length, 1, 'Do not duplicate an open account dialog');
let closedSettings = 0, removedSettings = 0;
const restored = browser('', new Map(guest.store));
restored.dialog({open:true, dataset:{}, close(){closedSettings++;}, remove(){removedSettings++;}});
await restored.run();
assert.equal(closedSettings, 1);
assert.equal(removedSettings, 1);
assert.equal(restored.opened.length, 1, 'A restored generic account screen must continue into Pro signup');
guest.account({ userID: 'new-account' });
guest.dialog({ open: false, remove() {} });
await guest.run();
assert.equal(guest.opened.length, 2, 'Resume after popup sign-in closes its dialog');
const returned = browser('', guest.store);
returned.account({ userID: 'new-account' });
await returned.run();
assert.equal(returned.opened.length, 1, 'Resume after full-page authentication redirect');
vm.runInContext('clearProUpgradeIntent()', returned.context);
await returned.run();
assert.equal(returned.opened.length, 1, 'Canceled intent stays canceled');
const existingPro = browser('?intent=upgrade-pro');
existingPro.account({userID:'pro-account', plan:'pro'});
await existingPro.run();
assert.equal(existingPro.opened.length, 0, 'An existing Pro account returns to the workspace instead of an upgrade screen');
assert.equal(existingPro.store.size, 0, 'An active Pro plan consumes the upgrade intent');
const reviewedPlan = browser('?intent=pro-checkout');
await reviewedPlan.run();
assert.equal(reviewedPlan.opened[0].proIntent, 'pro-checkout');
const reviewedPlanReturn = browser('?clerk_return=1', reviewedPlan.store);
reviewedPlanReturn.account({ userID: 'new-account' });
await reviewedPlanReturn.run();
assert.equal(reviewedPlanReturn.opened[0].proIntent, 'pro-checkout', 'Preserve the reviewed plan after sign-in');
const subscribedReview = browser('?intent=pro-checkout');
subscribedReview.account({ userID: 'pro-account', plan: 'pro' });
await subscribedReview.run();
assert.equal(subscribedReview.opened[0].proIntent, 'pro-checkout', 'Existing subscribers can reach plan management');
for (const intent of [
  { expiresAt: Date.now() - 1 },
  { expiresAt: Date.now() + 10000, accountID: 'another-account' }
]) {
  const invalid = browser('', new Map([['permitext.proUpgradeIntent.v1', JSON.stringify(intent)]]));
  invalid.account({ userID: 'current-account' });
  await invalid.run();
  assert.equal(invalid.opened.length, 0, 'Expired or wrong-account intent must not resume');
}
console.log('Marketing upgrade intent passed: guest, auth return, cancellation, expiry, account isolation, and duplicate-dialog handling.');

const startupStart = app.indexOf('  await refreshEntitlementAfterCheckoutReturn();');
const startupEnd = app.indexOf('\n}', startupStart);
assert.ok(startupStart >= 0 && startupEnd > startupStart, 'Find the workspace startup sign-in sequence');
const signInReturn = app.slice(startupStart, startupEnd);
const storedUpgradeReturn = browser();
vm.runInContext('rememberProUpgradeIntent()', storedUpgradeReturn.context);
for (const resumedIntent of [browser('?clerk_return=1&intent=upgrade-pro'), browser('?clerk_return=1&intent=pro-checkout'), storedUpgradeReturn]) {
  resumedIntent.account({ userID: 'new-account' });
  let closeProfile;
  Object.assign(resumedIntent.context, {
    refreshEntitlementAfterCheckoutReturn: async () => {},
    setupAccountProfile: () => new Promise(resolve => { closeProfile = resolve; }),
    resumePendingResearchIntent: async () => {},
    resumePendingProSave: async () => {}
  });
  const startup = vm.runInContext(`(async () => { ${signInReturn} })()`, resumedIntent.context);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(typeof closeProfile, 'function', 'Get Pro must offer account setup after sign-in');
  assert.equal(resumedIntent.opened.length, 0, 'Checkout must wait for account setup to close');
  closeProfile();
  await startup;
  assert.equal(resumedIntent.opened.length, 1, 'Get Pro must resume checkout when account setup closes');
}
console.log('Get Pro return waits for account setup before resuming checkout.');

const checkoutSource = app.slice(app.indexOf('  checkoutButton.addEventListener("click", async () => {'), app.indexOf('  planSecondaryButton.addEventListener("click", async () => {'));
async function checkout({ pro = false, source = 'webSubscription', accepted = true, failure = false, proIntent = 'upgrade-pro' } = {}) {
  const calls = [];
  let handler;
  const ctx = vm.createContext({
    URL, upgrade: true, proIntent, checkoutInFlight: false, settingsIdentity: {},
    isCurrentAccountRequest: () => true, requireCurrentAccountRequest() {},
    activeAccount: () => ({ userID: 'account-a', sessionToken: 'test-token' }),
    isProAccount: () => pro, currentEntitlement: () => ({ source }),
    checkoutButton: { disabled: false, addEventListener(_event, value) { handler = value; } },
    policyAcceptance: { checked: accepted, disabled: false },
    currentPolicyConfiguration: { policySetID: 'current' },
    loadCurrentPolicyConfiguration: async () => ({ configured: true, policySetID: 'current', versions: { terms: 'current' } }),
    loadReleaseIdentity: async () => ({ releaseID: 'test' }),
    applyPolicyConfiguration() {}, syncAccountState() {}, setStatus() {},
    clearProUpgradeIntent: () => calls.push('clear'),
    postJSON: async (path, body) => {
      calls.push({ path, body });
      if (failure) throw new Error('Offline');
      return { url: path.includes('portal') ? 'https://billing.stripe.com/test' : 'https://checkout.stripe.com/test' };
    },
    location: { origin: 'https://permitext.com' }, window: { location: { href: '' } }
  });
  vm.runInContext(checkoutSource, ctx);
  await Promise.all([handler(), handler()]);
  return { calls, ctx };
}
const free = await checkout();
assert.equal(free.calls.filter(x => x.path === '/billing/web/checkout').length, 1, 'Double click must create only one checkout');
assert.equal(free.calls[0].path, '/account/policy-acceptance');
assert.equal(free.calls[1].body.policySetID, 'current');
assert.equal(free.calls[1].body.recurringChargeConsent, true);
assert.equal(free.calls[1].body.cancelURL, 'https://permitext.com/workspace?intent=upgrade-pro', 'Canceling checkout returns to the workspace upgrade review');
assert.equal(free.ctx.window.location.href, 'https://checkout.stripe.com/test');
const reviewedCheckout = await checkout({ proIntent: 'pro-checkout' });
assert.equal(reviewedCheckout.calls[1].body.cancelURL, 'https://permitext.com/workspace?intent=pro-checkout');
const missingConsent = await checkout({ accepted: false });
assert.equal(missingConsent.calls.length, 0, 'Never record acceptance or create checkout without consent');
const lifetime = await checkout({ pro: true, source: 'lifetimeGrant' });
assert.equal(lifetime.calls.length, 0, 'Lifetime accounts cannot be charged again');
const apple = await checkout({ pro: true, source: 'appleSubscription' });
assert.equal(apple.calls.length, 0);
assert.equal(apple.ctx.window.location.href, 'https://apps.apple.com/account/subscriptions');
const failed = await checkout({ failure: true });
assert.equal(failed.ctx.window.location.href, '');
assert.equal(failed.ctx.checkoutInFlight, false, 'Failed checkout can be retried');
console.log('Marketing checkout passed with mocked services: consent, Stripe redirect, cancellation URL, duplicate prevention, existing access, and failure recovery.');

const acknowledgment = await readFile(new URL('../public/subscription-confirmation.js', import.meta.url), 'utf8');
for (const [search, expected] of [
  ['', '/workspace'],
  ['?session_id=invalid', '/workspace'],
  ['?session_id=cs_test_fixture', '/workspace?checkout=success&package=pro&session_id=cs_test_fixture']
]) {
  let next;
  const link = { setAttribute(key, value) { if (key === 'href') next = value; } };
  vm.runInNewContext(acknowledgment, {
    URL, URLSearchParams, window: {location:{search,origin:'https://per.codes'}},
    document:{querySelector:selector => selector === '.subscription-continue' ? link : null}
  });
  assert.equal(next,'https://per.codes'+expected);
}
console.log('Viewing renewal terms without a Stripe return does not signal payment.');
