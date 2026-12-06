import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";

const source = await readFile(new URL("../public/app.js", import.meta.url), "utf8");
const start = source.indexOf("function activeAccount() {");
const end = source.indexOf("\nfunction captureAccountRequest()", start);
assert.ok(start >= 0 && end > start, "activeAccount source must remain available");

const state = { account: {
  userID: "clerk:user_test",
  sessionToken: "session",
  authProvider: "clerk",
  displayName: "Randy R",
  email: "person@example.com",
  publicUsername: "randyr",
  entitlement: { plan: "free" }
} };
const context = vm.createContext({ state });
vm.runInContext(`${source.slice(start, end)}; globalThis.result = activeAccount();`, context);
assert.deepEqual(
  JSON.parse(JSON.stringify(context.result)),
  state.account,
  "The authenticated account view must preserve profile and entitlement fields"
);
const profileStart = source.indexOf("function profileNeedsName(account) {");
const profileEnd = source.indexOf("\nfunction profileNeedsSetup", profileStart);
assert(profileStart >= 0 && profileEnd > profileStart);
vm.runInContext(source.slice(profileStart, profileEnd), context);
for (const displayName of ["", "Per Codes account", "per codes account", "Permitext account", "Apple account", "Web browser"]) {
  assert.equal(context.profileNeedsName({ displayName }), true, `${displayName || "Empty name"} must still require profile setup`);
}
for (const displayName of ["Randy R", "Permitext User", "per codes Studio"]) {
  const account = { displayName, onboardingCompleted: true };
  assert.equal(context.profileNeedsName(account), false, "Authored names must not be reclassified by the rebrand");
  assert.equal(account.displayName, displayName, "Profile checks cannot rewrite existing names");
}

const persisted = new Map();
const dialogs = [];
const accountSessionKey = "account-session";
const accountProfileDeferralKey = "profile-deferral";
const originalAccount = { ...state.account, onboardingCompleted: false, policiesAccepted: false };
state.account = originalAccount;
const setup = vm.createContext({
  state, accountSessionKey, accountProfileDeferralKey,
  localStorage: {
    getItem: key => persisted.get(key) ?? null,
    setItem: (key, value) => persisted.set(key, value),
    removeItem: key => persisted.delete(key)
  },
  clientValuesMatch: (left, right) => JSON.stringify(left) === JSON.stringify(right),
  activeAccount: () => state.account,
  refreshAccountProfile: async () => state.account,
  captureAccountRequest: () => state.account.sessionToken,
  requireCurrentAccountRequest: token => assert.equal(token, state.account.sessionToken),
  isCurrentAccountRequest: token => token === state.account.sessionToken,
  loadCurrentPolicyConfiguration: async () => ({ configured: true, versions: {} }),
  location: { hostname: "per.codes" },
  document: {
    body: { append: dialog => dialogs.push(dialog) },
    createElement: () => {
      const cancel = {};
      const elements = Object.fromEntries([
        "displayName", "email", "professionalRole", "professionalRoleOther", "productEmailOptIn"
      ].map(name => [name, { addEventListener() {} }]));
      const form = { elements, querySelector: () => ({}) };
      return {
        cancel, setAttribute() {}, remove() {}, showModal() {},
        querySelector: selector => selector === "form" ? form : cancel,
        addEventListener: (_name, listener) => { cancel.close = listener; },
        close: () => cancel.close()
      };
    }
  }
});
vm.runInContext([
  source.slice(source.indexOf("function persistAccountSession("), source.indexOf("\nfunction codeQuestionAccountStateFromRuntime")),
  source.slice(profileStart, source.indexOf("\nfunction professionalRoleLabel(")),
  source.slice(source.indexOf("async function presentAccountProfile("), source.indexOf("\nfunction showHostedAccountFallback("))
].join("\n"), setup);
setup.persistAccountSession();
const firstSetup = setup.presentAccountProfile();
await new Promise(resolve => setImmediate(resolve));
assert.equal(dialogs.length, 1);
dialogs[0].cancel.onclick();
await firstSetup;
assert.equal(persisted.get(accountProfileDeferralKey), originalAccount.userID);
assert.equal(JSON.parse(persisted.get(accountSessionKey)).policiesAccepted, false);
state.account = JSON.parse(persisted.get(accountSessionKey));
await setup.presentAccountProfile();
assert.equal(dialogs.length, 1, "A reload during the same sign-in must respect Continue later.");
const explicitEdit = setup.presentAccountProfile({ edit: true });
await new Promise(resolve => setImmediate(resolve));
assert.equal(dialogs.length, 2, "The deferral must still allow opening Edit profile.");
dialogs[1].cancel.onclick();
await explicitEdit;
state.account = { ...originalAccount, sessionToken: "new-session" };
setup.persistAccountSession();
assert.equal(persisted.has(accountProfileDeferralKey), false);
const nextSignIn = setup.presentAccountProfile();
await new Promise(resolve => setImmediate(resolve));
assert.equal(dialogs.length, 3, "A new sign-in should offer unfinished profile setup.");
dialogs[2].cancel.onclick();
await nextSignIn;
setup.persistAccountSession(null);
assert.equal(persisted.has(accountProfileDeferralKey), false, "Sign-out must clear the deferral.");
console.log("Account profile client contract passed: authenticated metadata, name handling, and setup deferral across reload and sign-in.");
