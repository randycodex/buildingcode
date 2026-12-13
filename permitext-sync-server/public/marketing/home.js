// Keep workspace callbacks and deep links working from the public homepage.
// Installed apps launch directly at /workspace via the web manifest.
const parameters = new URLSearchParams(location.search);
const workspaceParameters = [
  "checkout",
  "session_id",
  "package",
  "appleSignIn",
  "clerk_return",
  "organizationInvite",
  "detachedWorkboard",
  "enableCodeQuestionWorkspace",
];
if (
  location.hash.startsWith("#cq/") ||
  workspaceParameters.some((key) => parameters.has(key))
) {
  location.replace(`/workspace${location.search}${location.hash}`);
}

// Refresh an existing offline installation; do not install one for marketing visitors.
if ("serviceWorker" in navigator) {
  navigator.serviceWorker
    .getRegistration("/")
    .then((registration) => registration?.update())
    .catch(() => {});
}
