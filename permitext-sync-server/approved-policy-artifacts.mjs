// The hashes track the published HTML, including contact-only updates.
// The versions identify the terms customers accepted.
export const approvedPolicyArtifacts = Object.freeze({
  terms: Object.freeze({
    version: "terms-2026-12-19",
    sourcePath: "public/terms.html",
    publicPath: "/terms",
    sha256: "3b760ca6d5b461dd82291dc2e96d90f96713e7a54425e8447e1680e0856e12d2"
  }),
  privacy: Object.freeze({
    version: "privacy-2026-12-19",
    sourcePath: "public/privacy.html",
    publicPath: "/privacy",
    sha256: "2aab91b690e8384518ef27f08cf413ccdd3445a16d848f11980f82c0837360e0"
  }),
  subscriptionsAndRefunds: Object.freeze({
    version: "subscriptions-2026-12-19",
    sourcePath: "public/refunds.html",
    publicPath: "/refunds",
    sha256: "a05bf77d5651e9066b6f490e326e13ec336050d025318a0dbd35a0a23f43ca59"
  })
});

export function approvedPolicyEnvironment(publicBaseURL) {
  return {
    PERMITEXT_PUBLIC_BASE_URL: publicBaseURL,
    PERMITEXT_TERMS_VERSION: approvedPolicyArtifacts.terms.version,
    PERMITEXT_PRIVACY_VERSION: approvedPolicyArtifacts.privacy.version,
    PERMITEXT_SUBSCRIPTION_POLICY_VERSION: approvedPolicyArtifacts.subscriptionsAndRefunds.version
  };
}
