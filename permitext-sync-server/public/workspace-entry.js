(() => {
  const phoneNotice = matchMedia("(max-width: 767px) and (pointer: coarse)");
  const module = document.querySelector("#workspace-entry-module").content.querySelector("script");

  document.querySelector("#copy-workspace-link").addEventListener("click", async () => {
    const status = document.querySelector("#workspace-link-status");
    const url = new URL("/workspace", location.origin).href;
    try {
      await navigator.clipboard.writeText(url);
      status.textContent = "Workspace link copied.";
    } catch {
      status.textContent = url;
    }
  });

  function hasSavedSession() {
    try {
      return localStorage.getItem("permitext:webAccount:v1") || localStorage.getItem("permitext:webWorkspace:v1") ||
        sessionStorage.getItem("permitext.proUpgradeIntent.v1");
    } catch {
      return true;
    }
  }

  function loadWorkspaceWhenNeeded() {
    // Only a plain phone landing can skip startup. Deep links and account or
    // checkout returns must run the workspace even while its UI is hidden.
    if (phoneNotice.matches && /^\/workspace\/?$/.test(location.pathname) && !location.search && !location.hash && !hasSavedSession()) return;
    phoneNotice.removeEventListener("change", loadWorkspaceWhenNeeded);
    for (const event of navigationEvents) window.removeEventListener(event, loadWorkspaceWhenNeeded);
    const styles = [...document.querySelectorAll("link[data-workspace-style]")].map(link => new Promise(resolve => {
      link.addEventListener("load", resolve, {once:true});
      link.addEventListener("error", resolve, {once:true});
      link.rel = "stylesheet";
      link.media = "all";
    }));
    Promise.all(styles).then(() => {
      document.documentElement.removeAttribute("data-workspace-styles-pending");
      const script = document.createElement("script");
      script.type = "module";
      script.src = module.src;
      document.head.append(script);
    });
  }

  const navigationEvents = ["pageshow", "hashchange", "popstate", "storage"];
  phoneNotice.addEventListener("change", loadWorkspaceWhenNeeded);
  for (const event of navigationEvents) window.addEventListener(event, loadWorkspaceWhenNeeded);
  loadWorkspaceWhenNeeded();
})();
