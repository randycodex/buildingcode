import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import {
  settingsAccountSummary,
  settingsCopy,
  settingsPlanCopy,
  settingsResearchAllowanceSummary,
  webStripePriceDisclosure
} from "../public/settings-copy.js";

const iosSettings = await readFile(
  new URL("../../NYC CC APP/permitext/Views/SettingsView.swift", import.meta.url),
  "utf8"
);
const iosResearch = await readFile(
  new URL("../../NYC CC APP/permitext/Views/ResearchView.swift", import.meta.url),
  "utf8"
);
const iosViewModel = await readFile(
  new URL("../../NYC CC APP/permitext/ViewModels/CodeLibraryViewModel.swift", import.meta.url),
  "utf8"
);
const webIndex = await readFile(new URL("../public/index.html", import.meta.url), "utf8");
const webApp = await readFile(new URL("../public/app.js", import.meta.url), "utf8");

const signedOut = {
  plan: settingsPlanCopy(),
  account: settingsAccountSummary(null)
};
assert.equal(signedOut.plan.title, "Free");
assert.equal(signedOut.plan.summary, settingsCopy.freePlanSummary);
assert.equal(signedOut.plan.details, settingsCopy.freePlanDetails);
assert.equal(signedOut.account, settingsCopy.signedOutAccountSummary);

const signedInFree = {
  plan: settingsPlanCopy({ pro: false }),
  account: settingsAccountSummary({ email: "user@example.com", displayName: "per codes User", authProvider: "clerk" })
};
assert.equal(signedInFree.plan.title, "Free");
assert.equal(
  signedInFree.account,
  "Signed in as user@example.com. Pro unlocks saved sections, notes, Projects, and sync across your devices."
);

const signedInPro = {
  plan: settingsPlanCopy({ pro: true, source: "webSubscription" }),
  account: settingsAccountSummary({ email: "user@example.com", displayName: "per codes User", authProvider: "clerk" })
};
assert.equal(signedInPro.plan.title, "Pro");
assert.equal(signedInPro.plan.summary, settingsCopy.proPlanSummary);
assert.equal(signedInPro.plan.details, null);
assert.equal(signedInPro.account, signedInFree.account);
assert(webIndex.includes('class="account-identity-name"'));
assert(webIndex.includes('class="account-identity-email"'));
assert(!webIndex.includes('data-profile-edit="publicUsername"'));
assert(!webApp.includes('name="publicUsername"'));
assert(!iosSettings.includes('TextField("Username'));
assert(!iosSettings.includes('Text("@\\(username)")'));
assert(webApp.includes('accountIdentityName.textContent = account.displayName || "Per Codes account"'));
assert(webApp.includes('accountIdentityEmail.textContent = account.email || "Email unavailable"'));
assert(webApp.includes('accountCopy.textContent = account ? "" : settingsAccountSummary(null)'));
assert(webApp.includes('replaceActiveAccount(null);\n      panel.closest(".account-dialog")?.close();'));
assert(webApp.includes("signInButton.hidden = Boolean(account)"));
assert(!webApp.includes('signInButton.textContent = "Link Apple"'));
assert(webApp.includes('panel.querySelector(".panel-header")?.remove()'));
assert(webApp.includes('dialog.className = "account-dialog account-screen"'));
assert.match(webApp, /dialog\.setAttribute\("aria-label", [^\n]*"Settings workspace"\)/);
assert(!webApp.includes("account-welcome-close"));
assert(webApp.includes('(mount || document.querySelector(".workspace-shell")).append(dialog)'));

const lifetimePro = settingsPlanCopy({ pro: true, source: "lifetimeGrant" });
assert.equal(lifetimePro.title, "Lifetime Pro");
assert.equal(lifetimePro.summary, settingsCopy.lifetimePlanSummary);
assert.equal(lifetimePro.details, null);

assert.equal(settingsResearchAllowanceSummary(null), "—/100");
assert.equal(
  settingsResearchAllowanceSummary({
    includedRemaining: 100,
    purchasedRemaining: 0,
    totalRemaining: 100
  }),
  "100/100"
);
assert.equal(
  settingsResearchAllowanceSummary({
    includedRemaining: 0,
    purchasedRemaining: 25,
    totalRemaining: 25
  }),
  "0/100"
);
assert.equal(
  settingsResearchAllowanceSummary({
    includedRemaining: 12,
    purchasedRemaining: 0,
    totalRemaining: null
  }),
  "12/100"
);
assert.equal(settingsResearchAllowanceSummary({ includedRemaining: 99, includedLimit: 100 }), "99/100");
assert.equal(settingsResearchAllowanceSummary({ includedRemaining: 87, includedLimit: 100 }), "87/100");
assert.equal(settingsResearchAllowanceSummary({ includedRemaining: 187, includedLimit: 200 }), "187/200");
assert.equal(settingsResearchAllowanceSummary({ includedRemaining: -1 }), "0/100");
assert.equal(settingsResearchAllowanceSummary({ includedRemaining: 101 }), "100/100");
assert.equal(settingsResearchAllowanceSummary({ includedRemaining: "invalid" }), "—/100");
const planUsageBody = webApp.match(/function planUsageRows\(\) \{([\s\S]*?)\n\}/)?.[1];
assert.ok(planUsageBody);
const planRows = (pro, usage) => new Function("isProAccount", "researchUsage", "settingsResearchAllowanceSummary", planUsageBody)(
  () => pro, usage, settingsResearchAllowanceSummary
);
assert.deepEqual(planRows(true, { includedRemaining: 87, includedLimit: 100 }), [{ label: "Research", value: "87/100" }]);
assert.deepEqual(planRows(false, null), []);

// Native Settings uses shorter summaries and StoreKit pricing.
assert(iosSettings.includes("Read and search within a chapter for free."));
assert(iosSettings.includes("Includes Projects, Notes, Reports, offline access, and Assistant."));
assert(iosSettings.includes("100 Assistant turns per UTC calendar month"));
assert(iosSettings.includes("No free trial."));
assert(iosSettings.includes("Cancel before renewal in Apple subscription settings."));
for (const copy of [settingsCopy.lifetimePlanSummary, settingsCopy.signedOutAccountSummary]) {
  const iosCopy = copy.replace(/(?:AI-assisted )?Research/g, "Assistant");
  assert(iosSettings.includes(iosCopy), `iOS Settings no longer contains shared Account copy: ${iosCopy}`);
}
assert(iosSettings.includes('SharedAccountProfileView()'), 'Signed-in identity uses the shared name/email profile.');
assert(!iosSettings.includes(settingsCopy.signedInAccountSuffix), 'The retired signed-in plan disclaimer stays out of the identity presentation.');

for (const copy of [
  settingsCopy.freePlanSummary,
  settingsCopy.proPlanSummary,
  settingsCopy.freePlanDetails
]) {
  assert(webIndex.includes(copy), `Web Settings template no longer contains shared Account copy: ${copy}`);
}

assert(!iosSettings.includes('CodeEyebrow(text: "Offline Access"'));
assert(webIndex.includes('id="settings-offline-title"'));

const additionalTurnCopy = "Need more Research? Additional turns do not expire and are used after the monthly included turns.";
const iosAdditionalTurnCopy = additionalTurnCopy.replace("Research?", "Assistant turns?");
assert(iosSettings.includes(iosAdditionalTurnCopy));
assert(iosResearch.includes(iosAdditionalTurnCopy));
assert(webIndex.includes(additionalTurnCopy));
assert(iosSettings.includes("if !library.availableResearchTurnPacks.isEmpty"));
assert(iosResearch.includes("if library.availableResearchTurnPacks.isEmpty"));
assert(iosResearch.includes("Additional Assistant turns are temporarily unavailable. Your question is still here. Try again later."));
assert(iosViewModel.includes("included turns remain this month."));
assert(iosViewModel.includes("included + \\(purchased) additional"));
assert(iosViewModel.includes("Continued access is available."));
assert(webApp.includes("settingsResearchAllowanceSummary(researchUsage)"));
assert(webApp.includes("function hasAvailableWebResearchTurnPack"));
assert(webApp.includes("hasAvailableWebResearchTurnPack()"));
const turnPackHelper = webApp.match(/function hasAvailableWebResearchTurnPack\(usage = researchUsage\) \{([\s\S]*?)\n\}/);
assert.ok(turnPackHelper);
const turnPackState = { packs: [] };
const turnPacksAvailable = new Function("researchUsage", `return function(usage = researchUsage) {${turnPackHelper[1]}}`)(turnPackState);
assert.equal(turnPacksAvailable(), false);
turnPackState.packs.push({ webAvailable: true });
assert.equal(turnPacksAvailable(), true, "The default must read the current usage packs.");
assert.equal(turnPacksAvailable({ packs: [{ webAvailable: false }] }), false);
assert.equal(turnPacksAvailable(null), false);
assert(webIndex.includes(webStripePriceDisclosure));
assert(webApp.includes("stripeTaxDisclosure.textContent = webStripePriceDisclosure"));
assert(!iosSettings.includes(webStripePriceDisclosure));

console.log("permitext settings wording parity contract passed");
