export const settingsCopy = Object.freeze({
  freePlanSummary: "Browse enacted codes, read the text, follow code references, and search within a chapter. Saving, Projects, Research, Notebook, and Reports require Pro.",
  proPlanSummary: "Pro is active. Projects, Notebook, Report, professional exports, offline access, and AI-assisted Research are unlocked.",
  lifetimePlanSummary: "Lifetime Pro is active, including Research. This gifted account does not need an App Store subscription.",
  freePlanDetails: "Pro has no trial and renews monthly until canceled. To stop the next charge, cancel before the next monthly renewal using Manage Subscription on web or Apple subscription settings on iOS. Pro includes unlimited saved sections and notes, Projects, Notebook, Report, professional exports, offline access, and 100 Assistant turns per UTC calendar month. Reading and in-chapter search remain free. Cross-code search requires Pro.",
  signedOutAccountSummary: "Sign in to access your account. Saving, Projects, and synced work require Pro; reading and in-chapter search are free.",
  signedInAccountSuffix: "Pro unlocks saved sections, notes, Projects, and sync across your devices."
});

export const webProMonthlyPrice = "$20";
export const webStripePriceDisclosure = `${webProMonthlyPrice}/month plus applicable taxes shown by Stripe.`;

export function settingsPlanCopy({ pro = false, source = null } = {}) {
  if (!pro) {
    return {
      title: "Free",
      summary: settingsCopy.freePlanSummary,
      details: settingsCopy.freePlanDetails
    };
  }
  if (source === "lifetimeGrant") {
    return {
      title: "Lifetime Pro",
      summary: settingsCopy.lifetimePlanSummary,
      details: null
    };
  }
  return {
    title: "Pro",
    summary: settingsCopy.proPlanSummary,
    details: null
  };
}

export function settingsAccountSummary(account) {
  if (!account) return settingsCopy.signedOutAccountSummary;
  const email = String(account.email || "").trim();
  if (email) {
    return `Signed in as ${email}. ${settingsCopy.signedInAccountSuffix}`;
  }
  const displayName = String(account.displayName || "").trim();
  if (displayName) {
    return `Signed in as ${displayName}. ${settingsCopy.signedInAccountSuffix}`;
  }
  const provider = String(account.authProvider || "Per Codes").trim() || "Per Codes";
  return `Signed in with ${provider}. ${settingsCopy.signedInAccountSuffix}`;
}

export function settingsResearchAllowanceSummary(usage) {
  const configuredLimit = Number(usage?.includedLimit);
  const limit = Number.isSafeInteger(configuredLimit) && configuredLimit > 0 ? configuredLimit : 100;
  if (usage?.includedRemaining == null || !Number.isFinite(Number(usage.includedRemaining))) return `—/${limit}`;
  const remaining = Math.min(limit, Math.max(0, Math.trunc(Number(usage.includedRemaining))));
  return `${remaining}/${limit}`;
}
