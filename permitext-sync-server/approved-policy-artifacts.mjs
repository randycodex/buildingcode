// The hashes track the published HTML, including contact-only updates.
// The versions identify the terms customers accepted.
export const approvedPolicyArtifacts = Object.freeze({
  terms: Object.freeze({
    version: "terms-2026-11-10-rebrand",
    sourcePath: "public/terms.html",
    publicPath: "/terms",
    sha256: "cc06e8362c4e135efb33faad26afe5ea3720d34bc506770a1b47a58ba1e9f877"
  }),
  privacy: Object.freeze({
    version: "privacy-2026-11-10-rebrand",
    sourcePath: "public/privacy.html",
    publicPath: "/privacy",
    sha256: "ceddc6a3acbd7bcc9fd526a8177ba3f6b776c39ff908e89d21924630f3db2500"
  }),
  subscriptionsAndRefunds: Object.freeze({
    version: "subscriptions-2026-11-10-rebrand",
    sourcePath: "public/refunds.html",
    publicPath: "/refunds",
    sha256: "d46c05b2a41907a4e8f98527c26f5ecdb1e1b7ff5c3d5161df98d6e7dc38bb9b"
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
