const appearance = (() => {
  const system = matchMedia("(prefers-color-scheme: light)");
  const path = (file) =>
    "/marketing/screens/" + (system.matches ? "light/" : "") + file;
  function update() {
    document.documentElement.dataset.mode = system.matches ? "light" : "dark";
    for (const img of document.images) {
      if (
        img.matches(".taskshots img[aria-hidden=true], .shot-window[hidden] img, [role=tabpanel][inert] .walk-shot img") &&
        !img.hasAttribute("src")
      )
        continue;
      const file =
        img.dataset.shot ||
        (img.getAttribute("src") &&
          new URL(img.src).pathname.match(
            /^\/marketing\/screens\/(?:light\/)?([^/]+\.webp)$/,
          )?.[1]);
      if (file && img.getAttribute("src") !== path(file)) img.src = path(file);
    }
  }
  update();
  system.addEventListener("change", update);
  document.addEventListener("DOMContentLoaded", update);
  return { path };
})();
