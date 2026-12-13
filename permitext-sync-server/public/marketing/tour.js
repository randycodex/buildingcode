(() => {
  const slides = [
    [
      "Search",
      "search",
      "Find a provision across code books and editions.",
      "Section lookup",
    ],
    [
      "Reader",
      "reader",
      "Compare requirements without losing your place.",
      "Code comparison",
    ],
    [
      "Assistant",
      "assistant",
      "Ask a question and check the sources behind the answer.",
      "Project facts",
    ],
    [
      "Notes",
      "notes",
      "Keep observations and cited passages together.",
      "Site visit",
    ],
    [
      "Reports",
      "report-sheet",
      "Turn your research into a structured PDF report.",
      "Design review",
    ],
  ];
  const el = (id) => document.getElementById(id),
    steps = document.querySelector(".steps");
  let image = el("example");
  const motion = matchMedia("(prefers-reduced-motion: reduce)");
  const lines = [
    "IN CONTEXT.",
    "SIDE BY SIDE.",
    "WITH CITATIONS.",
    "IN YOUR NOTES.",
    "ON THE GO.",
  ];
  let active = 0,
    phrase = 0;
  let rotating = false;
  setInterval(async () => {
    const line = el("line");
    if (
      rotating ||
      motion.matches ||
      document.hidden ||
      line.getBoundingClientRect().top < 70 ||
      !line.offsetWidth
    )
      return;
    rotating = true;
    try {
      await line.animate(
        [
          { opacity: 1, transform: "translateY(0)" },
          { opacity: 0, transform: "translateY(-12%)" },
        ],
        { duration: 330, easing: "ease-in" },
      ).finished;
      line.textContent = lines[++phrase % lines.length];
      await line.animate(
        [
          { opacity: 0, transform: "translateY(12%)" },
          { opacity: 1, transform: "translateY(0)" },
        ],
        { duration: 480, easing: "cubic-bezier(.2,.65,.3,1)" },
      ).finished;
    } finally {
      rotating = false;
    }
  }, 3800);
  let requestID = 0,
    visibleStep = 0;
  function alignStep() {
    const tab = steps.children[active];
    steps.style.setProperty("--step-x", tab.offsetLeft + "px");
    steps.style.setProperty("--step-width", tab.offsetWidth + "px");
  }
  function selectStep(i) {
    active = i;
    [...steps.children].forEach((b, j) =>
      b.setAttribute("aria-pressed", String(j === i)),
    );
    alignStep();
  }

  const frame = image.parentElement;
  const prepared = new Map();
  function workflowFile(name) {
    const pixels = frame.clientWidth * devicePixelRatio;
    const folder = pixels > 3104 ? "" : pixels <= 1164 ? "1164/" : "3104/";
    return folder + name + ".webp";
  }
  function prepareShot(file) {
    const src = appearance.path(file);
    if (prepared.has(src)) return prepared.get(src);
    const next = new Image();
    next.decoding = "async";
    next.dataset.shot = file;
    next.src = src;
    const ready = next.decode().then(() => next);
    prepared.set(src, ready);
    ready.catch(() => prepared.delete(src));
    if (prepared.size > 2) prepared.delete(prepared.keys().next().value);
    return ready;
  }
  function warmShot(name) {
    if (navigator.connection?.saveData) return;
    const file = workflowFile(name);
    if (image.getAttribute("src") !== appearance.path(file)) prepareShot(file);
  }
  async function display(i) {
    const ticket = ++requestID;
    selectStep(i);
    const [, name, copy, topic] = slides[i];
    const file = workflowFile(name),
      src = appearance.path(file);
    if (image.getAttribute("src") === src) return;
    const brief = document.querySelector(".brief");
    if (image.hasAttribute("src")) {
      let incoming;
      try {
        incoming = await prepareShot(file);
      } catch {
        if (ticket === requestID) selectStep(visibleStep);
        return;
      }
      if (ticket !== requestID) return;
      if (src !== appearance.path(file)) return display(i);
      prepared.delete(src);
      const outgoing = image;
      frame
        .querySelectorAll("img[aria-hidden]")
        .forEach((node) => node.remove());
      outgoing.removeAttribute("id");
      outgoing.setAttribute("aria-hidden", "true");
      incoming.id = "example";
      frame.prepend(incoming);
      image = incoming;
      if (motion.matches) outgoing.remove();
      else {
        outgoing.animate([{ opacity: 1 }, { opacity: 0 }], {
          duration: 260,
          easing: "cubic-bezier(.25,.65,.3,1)",
          fill: "forwards",
        }).onfinish = () => outgoing.remove();
        for (const text of brief.children) {
          text.getAnimations().forEach((a) => a.cancel());
          text.animate([{ opacity: 0.4 }, { opacity: 1 }], {
            duration: 200,
            easing: "ease-out",
          });
        }
      }
    }
    visibleStep = i;
    brief.querySelector(".project-tag").textContent = topic;
    el("explain").textContent = copy;
    image.dataset.shot = file;
    if (image.getAttribute("src") !== src) image.src = src;
    image.alt = el("explain").textContent;
  }
  slides.forEach(([label], i) => {
    const b = document.createElement("button");
    b.textContent = label;
    b.onclick = () => display(i);
    steps.append(b);
    b.onpointerenter = b.onfocus = () => warmShot(slides[i][1]);
  });
  display(0);
  {
    image.addEventListener(
      "load",
      () => {
        if (active === 0) warmShot("reader");
      },
      { once: true },
    );
    const syncSize = () => {
      const name = image.dataset.shot.split("/").pop().slice(0, -5);
      if (image.dataset.shot !== workflowFile(name)) display(active);
    };
    new ResizeObserver(syncSize).observe(frame);
    matchMedia("(prefers-color-scheme: light)").addEventListener("change", () =>
      prepared.clear(),
    );
  }
  new ResizeObserver(alignStep).observe(steps);
  const comparisons = [
    [
      "desktop",
      "project",
      "Set the scope of work on the web and open Context from the project dashboard on iPhone.",
    ],
    [
      "zoning",
      "project",
      "Compare the 6,000 sq ft lot area in Zoning with the site facts on your phone.",
    ],
    ["search", "search", "Look up BC 1005.3.2 in the office or on site."],
    [
      "chapter",
      "reader",
      "Compare Chapter 10, Means of Egress, on both screens.",
    ],
  ];
  const modes = document.querySelectorAll(".device-modes button");
  const strip = document.querySelector(".device-modes");
  const pair = document.querySelector(".devices");

  let selected = 0,
    shown = 0;
  function alignMode() {
    const button = modes[selected];
    strip.style.setProperty("--left", button.offsetLeft + "px");
    strip.style.setProperty("--width", button.offsetWidth + "px");
  }
  new ResizeObserver(alignMode).observe(strip);
  alignMode();
  function showComparison() {
    if (location.hash === "#across")
      requestAnimationFrame(() =>
        document
          .querySelector(".continuity")
          .scrollIntoView({ block: "start", behavior: "instant" }),
      );
  }
  window.addEventListener("load", showComparison);
  window.addEventListener("hashchange", showComparison);

  // Reserve the tallest caption at this width, across every tab.
  const captionBar = document.querySelector(".brief");
  function sizeCaption() {
    if (!captionBar.offsetWidth) return;
    const probe = captionBar.cloneNode(true);
    probe.style.cssText =
      "position:absolute;visibility:hidden;pointer-events:none;width:" +
      captionBar.getBoundingClientRect().width +
      "px";
    probe.inert = true;
    probe
      .querySelectorAll("[id]")
      .forEach((node) => node.removeAttribute("id"));
    probe.querySelector("p").removeAttribute("aria-live");
    captionBar.after(probe);
    let height = 0;
    for (const [, , copy, topic] of slides) {
      probe.firstElementChild.textContent = topic;
      probe.querySelector("p").textContent = copy;
      height = Math.max(height, probe.offsetHeight);
    }
    probe.remove();
    captionBar.style.minHeight = height + "px";
  }
  new ResizeObserver(sizeCaption).observe(
    document.querySelector(".workflow-frame"),
  );
  document.fonts.ready.then(sizeCaption);

  const tasks4 = [...document.querySelectorAll(".task>button")];
  const shots4 = [
    ...document.querySelectorAll(".taskshots img:not(.task-detail)"),
  ];
  const details4 = [...document.querySelectorAll(".taskshots .task-detail")];
  let shotRequest = 0;
  async function selectTask(index, detail) {
    const request = ++shotRequest;
    const next = (detail ? details4 : shots4)[index];
    const active = tasks4[index];
    tasks4.forEach((button, i) => {
      button.setAttribute("aria-expanded", i === index);
      button.nextElementSibling.inert = i !== index;
    });
    active.nextElementSibling
      .querySelectorAll(".task-switch button")
      .forEach((option, i) => {
        option.setAttribute("aria-pressed", i === Number(detail));
      });
    if (matchMedia("(max-width:900px)").matches) {
      document
        .getElementById("how")
        .scrollTo({ top: 0, behavior: motion.matches ? "instant" : "smooth" });
    }
    next.loading = "eager";
    for (let attempt = 0; attempt < 3; attempt++) {
      if (request !== shotRequest) return;
      const url = appearance.path(next.dataset.shot);
      if (next.getAttribute("src") !== url || attempt) next.src = url;
      try {
        await next.decode();
        break;
      } catch {
        if (attempt === 2) {
          if (request === shotRequest)
            for (const img of [...shots4, ...details4])
              img.setAttribute("aria-hidden", img !== next);
          return;
        }
        await new Promise((resolve) =>
          setTimeout(resolve, 120 * (attempt + 1)),
        );
      }
    }
    if (request !== shotRequest) return;
    for (const img of [...shots4, ...details4])
      img.setAttribute("aria-hidden", img !== next);
  }
  tasks4.forEach((button, i) => {
    button.onclick = () => selectTask(i, false);
    button.nextElementSibling
      .querySelectorAll(".task-switch button")
      .forEach((option, j) => {
        option.onclick = () => selectTask(i, j === 1);
      });
  });

  // Reserve one answer so the pricing panel stays still at the bottom.
  const faq = document.querySelector(".questions");
  let measuredWidth = 0;
  function sizeQuestions() {
    const width = faq.getBoundingClientRect().width;
    if (!width || width === measuredWidth) return;
    measuredWidth = width;
    const probe = faq.cloneNode(true);
    probe.inert = true;
    probe.style.cssText =
      "position:absolute;inset:0 auto auto 0;visibility:hidden;min-height:0;width:" +
      width +
      "px";
    for (const item of probe.querySelectorAll("details")) {
      item.removeAttribute("name");
      item.open = true;
    }
    faq.after(probe);
    const heights = [...probe.querySelectorAll("p")].map(
      (p) => p.getBoundingClientRect().height,
    );
    const collapsed =
      probe.getBoundingClientRect().height -
      heights.reduce((sum, h) => sum + h, 0);
    probe.remove();
    faq.style.minHeight = Math.ceil(collapsed + Math.max(...heights)) + "px";
  }
  new ResizeObserver(() => requestAnimationFrame(sizeQuestions)).observe(faq);
  document.fonts.ready.then(() => {
    measuredWidth = 0;
    sizeQuestions();
  });

  comparisons[0][2] = el("device-note").textContent;
  el("access-link").onclick = () => el("access").showModal();
  const catalog = document.querySelector(".catalog");
  async function loadCatalog() {
    if (catalog.dataset.loaded || catalog.dataset.busy) return;
    catalog.dataset.busy = "true";
    const note = catalog.querySelector(".verification");
    note.textContent = "Loading editions…";
    try {
      const response = await fetch("/code/libraries", {
        signal: AbortSignal.timeout(5000),
      });
      if (!response.ok) throw Error();
      const { codeSources } = await response.json();
      const list = catalog.querySelector("ul");
      list.style.setProperty(
        "--catalog-rows",
        Math.ceil(codeSources.length / 2),
      );
      list.replaceChildren(
        ...codeSources.map((source) => {
          const row = document.createElement("li");
          const edition = source.editionLabel.match(
            /^(\d{4}) (?:NYC )?Construction Codes\b/i,
          );
          row.textContent =
            (edition ? edition[1] + " " : "") +
            source.categoryLabel
              .toLowerCase()
              .replace(/\b\w/g, (c) => c.toUpperCase())
              .replace("Nyc", "NYC");
          return row;
        }),
      );
      note.textContent = "";
      note.hidden = true;
      catalog.closest("section").querySelector("h2").textContent =
        codeSources.length + " code sources and editions.";
      catalog.dataset.loaded = "true";
    } catch {
      note.textContent =
        "The catalog is unavailable. Open the workspace to browse editions.";
    } finally {
      delete catalog.dataset.busy;
    }
  }
  loadCatalog();
  catalog.addEventListener("toggle", () => {
    if (catalog.open) loadCatalog();
  });
  const switchTiming = { duration: 260, easing: "cubic-bezier(.25,.65,.3,1)" };
  const expandTiming = { duration: 320, easing: switchTiming.easing };
  const sections = [...document.querySelectorAll(".switch-section")];
  const navigation = [...document.querySelectorAll('.site-head a[href^="#"]')];
  const narrow = matchMedia("(max-width:950px)");
  const heroLink = document.querySelector(".lead .actions .go");
  const workspaceLink = document.querySelector(".site-head .workspace-link");
  // Measure the reserved FAQ space before layout observers run on rotation.
  window.addEventListener("resize", sizeQuestions);
  const phoneEntry = matchMedia("(max-width:767px) and (pointer:coarse)");
  const copyStatus = document.querySelector(".copy-status");
  function syncEntry() {
    const phone = phoneEntry.matches;
    heroLink.textContent = phone ? "Explore Per Codes" : "Start for free";
    heroLink.href = phone ? "#features" : "/workspace";
    workspaceLink.textContent = phone ? "View iPhone app" : "Open workspace";
    workspaceLink.href = phone ? "#ios" : "/workspace";
    copyStatus.replaceChildren();
  }
  phoneEntry.addEventListener("change", syncEntry);
  syncEntry();
  for (const button of document.querySelectorAll(".phone-copy")) {
    button.onclick = async () => {
      const link = button.previousElementSibling;
      try {
        await navigator.clipboard.writeText(link.href);
        copyStatus.textContent =
          link.id === "get-pro"
            ? "Pro checkout link copied."
            : "Workspace link copied.";
      } catch {
        const field = document.createElement("input");
        field.readOnly = true;
        field.value = link.href;
        field.setAttribute("aria-label", "Link to copy");
        copyStatus.replaceChildren("Select and copy this link:", field);
        field.focus();
        field.select();
      }
    };
  }
  function highlightSection() {
    const covered =
      heroLink.getBoundingClientRect().bottom <=
      workspaceLink.parentElement.getBoundingClientRect().bottom;
    if (workspaceLink.inert === covered) workspaceLink.inert = !covered;
    let current = "top";
    for (const link of navigation) {
      if (
        document.querySelector(link.hash).getBoundingClientRect().top <=
        workspaceLink.parentElement.offsetHeight + 32
      )
        current = link.hash.slice(1);
    }
    if (scrollY + innerHeight >= document.documentElement.scrollHeight - 2)
      current = "details";
    for (const link of navigation) {
      if (link.hash === "#" + current)
        link.setAttribute("aria-current", "location");
      else link.removeAttribute("aria-current");
    }
  }
  const groups = sections.map((section) => {
    const strip = section.querySelector(".tour-platforms");
    const buttons = [...strip.children];
    const panels = buttons.map((b) =>
      document.getElementById(b.getAttribute("aria-controls")),
    );
    const body = section.querySelector(".switch-body");
    let selected = 0;
    function align() {
      const b = buttons[selected];
      strip.style.setProperty("--tour-pill-left", b.offsetLeft + "px");
      strip.style.setProperty("--tour-pill-width", b.offsetWidth + "px");
      strip.dataset.pill = "";
      const height = narrow.matches ? panels[selected].offsetHeight + "px" : "";
      if (body.style.height !== height) body.style.height = height;
    }
    function choose(i) {
      selected = i;
      panels[i].querySelectorAll("img[data-gallery]").forEach((img) => {
        img.dataset.shot = img.dataset.gallery;
        img.src = appearance.path(img.dataset.shot);
        delete img.dataset.gallery;
      });
      buttons.forEach((b, j) => {
        b.setAttribute("aria-pressed", i === j);
        panels[j].inert = i !== j;
      });
      const title = section.querySelector("h2");
      const label = panels[i].getAttribute("aria-label");
      if (title.textContent !== label) {
        title.textContent = label;
        title.getAnimations().forEach((a) => a.cancel());
        if (!motion.matches)
          title.animate([{ opacity: 0.35 }, { opacity: 1 }], switchTiming);
      }
      align();
      highlightSection();
    }
    buttons.forEach(
      (b, i) =>
        (b.onclick = () => {
          choose(i);
          history.replaceState(null, "", "#" + panels[i].id);
        }),
    );
    const observer = new ResizeObserver(() => requestAnimationFrame(align));
    for (const el of [strip, ...panels]) observer.observe(el);
    narrow.addEventListener("change", align);
    choose(0);
    return { section, panels, choose };
  });
  function jump(hash, animate) {
    if (hash === "#tour" || hash === "#close-ups") hash = "#how";
    const group = groups.find(
      (g) =>
        g.panels.some((p) => hash === "#" + p.id) ||
        hash === "#" + g.section.id,
    );
    if (!group) return false;
    const index = group.panels.findIndex((p) => hash === "#" + p.id);
    if (index >= 0) group.choose(index);
    group.section.scrollIntoView({
      behavior: animate && !motion.matches ? "smooth" : "instant",
      block: "start",
    });
    return true;
  }
  document.addEventListener("click", (event) => {
    const link = event.target.closest('a[href^="#"]');
    if (
      !link ||
      event.metaKey ||
      event.ctrlKey ||
      event.shiftKey ||
      event.altKey
    )
      return;
    if (jump(link.hash, true)) {
      event.preventDefault();
      if (location.hash !== link.hash) history.pushState(null, "", link.hash);
    }
  });
  addEventListener("hashchange", () => jump(location.hash, false));
  addEventListener("load", () => jump(location.hash, false));
  addEventListener("scroll", highlightSection, { passive: true });
  addEventListener("resize", highlightSection);
  highlightSection();

  // Start each task on its detail. The overview already shows the full workspace.
  tasks4.forEach((button, i) => {
    button.onclick = () => {
      selectTask(i, true);
      const preview = document.querySelector(".taskshots");
      if (
        matchMedia("(max-width:900px)").matches &&
        preview.getBoundingClientRect().bottom <
          document.querySelector(".site-head").offsetHeight + 40
      ) {
        preview.scrollIntoView({
          block: "start",
          behavior: motion.matches ? "instant" : "smooth",
        });
      }
    };
  });
  // Measure both states while the content is laid out. Closing stays visible
  // through the animation, including in browsers without interpolate-size.
  const disclosures = [...document.querySelectorAll(".vertical details")];
  const expanding = new WeakMap();
  function reveal(item, open) {
    const prior = expanding.get(item);
    const from = item.getBoundingClientRect().height;
    prior?.animation.cancel();
    expanding.delete(item);
    const group = item.dataset.exclusive;
    if (motion.matches) {
      item.open = open;
      if (group) item.setAttribute("name", group);
      return;
    }
    if (!open && group) item.removeAttribute("name");
    // Measure the actual endpoint, including fractional borders at browser zoom.
    // Keep the answer visible for the closing frames without toggling focus.
    item.open = true;
    if (!open) item.classList.add("measure-closed");
    const to = item.getBoundingClientRect().height;
    item.classList.remove("measure-closed");
    const animation = item.animate(
      [{ height: from + "px" }, { height: to + "px" }],
      { ...expandTiming, fill: "both" },
    );
    expanding.set(item, { animation, open });
    animation.onfinish = () => {
      if (expanding.get(item)?.animation !== animation) return;
      expanding.delete(item);
      item.open = open;
      animation.cancel();
      if (group) item.setAttribute("name", group);
    };
  }
  for (const item of disclosures) {
    if (item.hasAttribute("name"))
      item.dataset.exclusive = item.getAttribute("name");
    item.querySelector("summary").addEventListener("click", (event) => {
      event.preventDefault();
      const open = !(expanding.get(item)?.open ?? item.open);
      if (open && item.dataset.exclusive) {
        for (const other of disclosures) {
          if (
            other !== item &&
            other.dataset.exclusive === item.dataset.exclusive &&
            (expanding.get(other)?.open ?? other.open)
          )
            reveal(other, false);
        }
      }
      reveal(item, open);
    });
  }
  motion.addEventListener("change", () => {
    if (motion.matches)
      for (const item of disclosures) expanding.get(item)?.animation.finish();
  });

  // Decode both screens before swapping the pair. Keep the outgoing image
  // above the new one so the page background never shows through.
  (() => {
    const stage = pair.parentElement,
      note = el("device-note");
    // Reserve the longest caption without changing the live region.
    const probe = note.cloneNode(false);
    probe.removeAttribute("id");
    probe.removeAttribute("aria-live");
    probe.setAttribute("aria-hidden", "true");
    probe.className = "caption-probe";
    note.after(probe);
    let measured = 0;
    function reserveCaption() {
      if (!note.clientWidth || note.clientWidth === measured) return;
      measured = note.clientWidth;
      probe.style.width = measured + "px";
      const heights = comparisons.map(([, , text]) => {
        probe.textContent = text;
        return probe.offsetHeight;
      });
      note.style.minHeight = Math.max(...heights) + "px";
    }
    new ResizeObserver(() => requestAnimationFrame(reserveCaption)).observe(
      note,
    );
    document.fonts.ready.then(() => {
      measured = 0;
      reserveCaption();
    });
    let current = pair,
      serial = 0,
      visible = false;
    const cache = new Map();
    function folder() {
      const w = current.firstElementChild.clientWidth * devicePixelRatio;
      return w <= 1164 ? "1164/" : w <= 3104 ? "3104/" : "";
    }
    function prepare(i) {
      const [web, phone] = comparisons[i];
      const files = [
        folder() + web + ".webp",
        phone === "project"
          ? "phone-dashboard.webp"
          : "phone-" + phone + ".webp",
      ];
      const key = appearance.path(files[0]);
      if (cache.has(key)) return cache.get(key);
      const next = document.createElement("div");
      next.className = "devices";
      const ready = Promise.all(
        files.map(async (file, j) => {
          const img = new Image();
          img.decoding = "async";
          img.dataset.shot = file;
          img.alt =
            j && phone === "project"
              ? "Cedar Arts Center project dashboard on iPhone"
              : modes[i].textContent + " on " + (j ? "iPhone" : "desktop");
          next.append(img);
          img.src = appearance.path(file);
          await img.decode();
        }),
      ).then(() => next);
      cache.set(key, ready);
      ready.catch(() => {
        if (cache.get(key) === ready) cache.delete(key);
      });
      return ready;
    }
    function warm(i) {
      if (i !== shown && !navigator.connection?.saveData) prepare(i);
    }
    function mark(i) {
      selected = i;
      alignMode();
      modes.forEach((b, j) => b.setAttribute("aria-pressed", i === j));
    }
    async function show(i, resize = false) {
      const ticket = ++serial;
      mark(i);
      if (!resize && i === shown) return;
      let next;
      try {
        next = await prepare(i);
      } catch {
        if (ticket === serial) mark(shown);
        return;
      }
      if (ticket !== serial) return;
      if (
        next.firstElementChild.getAttribute("src") !==
        appearance.path(folder() + comparisons[i][0] + ".webp")
      )
        return show(i, true);
      stage
        .querySelectorAll(".devices[aria-hidden=true]")
        .forEach((node) => node.remove());
      const previous = current;
      const samePhone =
        previous.lastElementChild.src === next.lastElementChild.src;
      cache.delete(next.firstElementChild.getAttribute("src"));
      previous.setAttribute("aria-hidden", "true");
      stage.prepend(next);
      current = next;
      shown = i;
      note.textContent = comparisons[i][2];
      if (motion.matches || resize) {
        previous.remove();
        return;
      }
      const timing = switchTiming;
      if (samePhone) previous.lastElementChild.style.visibility = "hidden";
      const fade = previous.animate([{ opacity: 1 }, { opacity: 0 }], {
        ...timing,
        fill: "forwards",
      });
      fade.onfinish = () => previous.remove();
      note.getAnimations().forEach((a) => a.cancel());
      note.animate([{ opacity: 0.45 }, { opacity: 1 }], timing);
      warm((i + 1) % modes.length);
    }
    modes.forEach((button, i) => {
      button.onpointerenter = button.onfocus = () => warm(i);
      button.onclick = () => {
        if (selected !== i) show(i);
      };
    });
    new IntersectionObserver(
      ([entry]) => {
        visible = entry.isIntersecting;
        if (visible) warm((shown + 1) % modes.length);
        else cache.clear();
      },
      { rootMargin: "280px" },
    ).observe(stage);
    new ResizeObserver(() => {
      if (
        !current.firstElementChild.dataset.shot.startsWith(folder()) ||
        (!folder() && current.firstElementChild.dataset.shot.includes("/"))
      ) {
        cache.clear();
        show(selected, true);
      }
    }).observe(stage);
    matchMedia("(prefers-color-scheme: light)").addEventListener(
      "change",
      () => {
        cache.clear();
        if (visible) warm((shown + 1) % modes.length);
      },
    );
  })();

  for (const strip of document.querySelectorAll(".task-switch")) {
    function alignSelection() {
      const selected = strip.querySelector('[aria-pressed="true"]');
      if (!selected || !selected.offsetWidth) return;
      strip.style.setProperty("--tour-pill-left", selected.offsetLeft + "px");
      strip.style.setProperty("--tour-pill-width", selected.offsetWidth + "px");
      strip.dataset.pill = "";
    }
    new MutationObserver(alignSelection).observe(strip, {
      subtree: true,
      attributeFilter: ["aria-pressed"],
    });
    const sizes = new ResizeObserver(alignSelection);
    for (const button of strip.children) sizes.observe(button);
    alignSelection();
  }
})();
