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
} else if (location.pathname === "/" || location.pathname === "/home.html") {
  // Preserve bookmarks from the single-page tour.
  function followTourBookmark() {
    const hash = location.hash;
    if (/^#(project|search|assistant|calculator|notes|reports|tour|how|columns|close-ups)$/.test(hash)) {
      location.replace("/web" + location.search + hash);
    } else if (/^#ios(-(?:projects|reader|search|assistant|calculator|notes))?$/.test(hash)) {
      location.replace("/iphone" + location.search + hash);
    }
  }
  followTourBookmark();
  addEventListener("hashchange", followTourBookmark);
}

// Refresh an existing offline installation; do not install one for marketing visitors.
if ("serviceWorker" in navigator) {
  navigator.serviceWorker
    .getRegistration("/")
    .then((registration) => registration?.update())
    .catch(() => {});
}
