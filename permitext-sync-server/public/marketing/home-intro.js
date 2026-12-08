const isTopEntry = !location.hash || location.hash === "#top";
const isReload = performance.getEntriesByType("navigation")[0]?.type === "reload";

// A reload can restore the top of the page even when a section hash is still in the URL.
if ((isTopEntry || isReload) && matchMedia("(prefers-reduced-motion: no-preference)").matches) {
  const root = document.documentElement;
  root.dataset.homeIntro = "pending";

  // Keep the page usable if the deferred homepage script is unavailable.
  setTimeout(() => {
    if (root.dataset.homeIntro === "pending") delete root.dataset.homeIntro;
  }, 1000);

  document.addEventListener("focusin", () => {
    delete root.dataset.homeIntro;
  }, { once: true });
}
