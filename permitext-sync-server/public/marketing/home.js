// Keep workspace callbacks and deep links working from the public homepage.
// Installed apps launch directly at /workspace via the web manifest.
const parameters = new URLSearchParams(location.search);
const workspaceParameters = ["checkout", "session_id", "package", "appleSignIn", "clerk_return", "organizationInvite", "detachedWorkboard", "enableCodeQuestionWorkspace"];
if (location.hash.startsWith("#cq/") || workspaceParameters.some(key => parameters.has(key))) {
  location.replace(`/workspace${location.search}${location.hash}`);
}

const constructionNotice = document.querySelector(".construction-notice");
if (constructionNotice) {
  constructionNotice.addEventListener("cancel", event => event.preventDefault());
  constructionNotice.querySelector(".construction-notice-backdrop").addEventListener("click", () => {
    constructionNotice.close();
    document.querySelector("header .brand")?.focus();
  });
  constructionNotice.showModal();
}

// Refresh an existing offline installation; do not install one for marketing visitors.
if ("serviceWorker" in navigator) {
  navigator.serviceWorker.getRegistration("/").then(registration => registration?.update()).catch(() => {});
}

const stickyCTA = document.querySelector(".mobile-cta");
const heroCTA = document.querySelector(matchMedia("(max-width: 760px)").matches ? "#mobile-hero-cta" : "#hero-cta") || document.querySelector("#hero-cta");
if (stickyCTA && heroCTA && "IntersectionObserver" in window) {
  new IntersectionObserver(([entry]) => { stickyCTA.hidden = entry.isIntersecting; }).observe(heroCTA);
}

function openLinkedQuestion() {
  if (location.hash === "#ios-details") document.querySelector("#ios-details")?.setAttribute("open", "");
}
document.querySelector('a[href="#ios-details"]')?.addEventListener("click", () => {
  document.querySelector("#ios-details")?.setAttribute("open", "");
});
addEventListener("hashchange", openLinkedQuestion);
openLinkedQuestion();
