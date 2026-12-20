(() => {
  const el = (id) => document.getElementById(id);
  const motion = matchMedia("(prefers-reduced-motion: reduce)");
  const switchTiming = { duration: 260, easing: "cubic-bezier(.25,.65,.3,1)" };
  const line = el("line");
  const roller = line.parentElement;
  const messages = [...document.querySelectorAll("#hero-message > span")];
  const workflows = {
    web: ["Search Across Codes.", "Ask with Context.", "Check Calculations.", "Organize Your Notes.", "Build Your Report."],
    iphone: ["Read on Site.", "Find a Provision.", "Ask a Question.", "Check a Calculation.", "Record Field Notes."],
  };
  const workflow = workflows[roller.dataset.platform];
  const headlines = workflow
    ? [line.textContent, ...workflow]
    : messages.map(message => message.dataset.headline);
  let phrase = 0;
  function fitPhrase() {
    line.style.fontSize = "";
    if (line.offsetWidth > roller.clientWidth) {
      line.style.fontSize = (roller.clientWidth / line.offsetWidth) * 99 + "%";
    }
  }
  new ResizeObserver(fitPhrase).observe(roller);
  if (headlines.length > 1) setInterval(async () => {
    if (document.hidden || motion.matches || roller.getBoundingClientRect().top < 70) return;
    const previousMessage = messages[phrase];
    const exitTiming = { duration: 330, easing: "ease-in" };
    const enterTiming = { duration: 480, easing: "cubic-bezier(.2,.65,.3,1)" };
    previousMessage?.animate([{ opacity: 1 }, { opacity: 0 }], exitTiming);
    await line.animate(
      [{ opacity: 1, transform: "translateY(0)" }, { opacity: 0, transform: "translateY(-12%)" }],
      exitTiming,
    ).finished;
    phrase = (phrase + 1) % headlines.length;
    const message = messages[phrase];
    line.textContent = headlines[phrase];
    previousMessage?.setAttribute("aria-hidden", "true");
    message?.removeAttribute("aria-hidden");
    fitPhrase();
    line.animate(
      [{ opacity: 0, transform: "translateY(12%)" }, { opacity: 1, transform: "translateY(0)" }],
      enterTiming,
    );
    message?.animate([{ opacity: 0 }, { opacity: 1 }], enterTiming);
  }, workflow ? 4500 : 3800);

  function initGallery(gallery) {
    const track = gallery.querySelector(".highlight-slides");
    const slides = [...track.children];
    const [back, forward] = gallery.querySelectorAll(".highlight-controls > button");
    const dots = document.createElement("div");
    dots.className = "highlight-dots";
    forward.before(dots);
    let screenIndex = 0;
    function slideWidth() {
      return slides[1].offsetLeft - slides[0].offsetLeft;
    }
    function markScreen(index) {
      const last = Math.round((track.scrollWidth - track.clientWidth) / slideWidth());
      screenIndex = Math.max(0, Math.min(index, last));
      back.disabled = screenIndex === 0;
      forward.disabled = screenIndex === last;
      if (dots.childElementCount !== last + 1) {
        dots.replaceChildren(...slides.slice(0, last + 1).map((slide, i) => {
          const dot = document.createElement("button");
          const title = slide.querySelector("figcaption").firstChild.textContent.trim()
            || slide.querySelector("figcaption span").textContent;
          dot.type = "button";
          dot.setAttribute("aria-label", "Show " + title);
          dot.onclick = () => showScreen(i);
          return dot;
        }));
      }
      for (const dot of dots.children) {
        dot.setAttribute("aria-pressed", dot === dots.children[screenIndex]);
      }
    }
    function showScreen(index) {
      markScreen(index);
      track.scrollTo({
        left: screenIndex * slideWidth(),
        behavior: motion.matches ? "instant" : "smooth",
      });
    }
    back.onclick = () => showScreen(screenIndex - 1);
    forward.onclick = () => showScreen(screenIndex + 1);
    gallery.onkeydown = (event) => {
      if (event.key !== "ArrowLeft" && event.key !== "ArrowRight") return;
      event.preventDefault();
      showScreen(screenIndex + (event.key === "ArrowLeft" ? -1 : 1));
    };
    track.addEventListener("scrollend", () => {
      markScreen(Math.round(track.scrollLeft / slideWidth()));
    });
    new ResizeObserver(() => {
      markScreen(screenIndex);
      track.scrollLeft = screenIndex * slideWidth();
    }).observe(track);
    markScreen(0);
  }
  if (el("phone-gallery")) initGallery(el("phone-gallery"));

  // On small screens, start each scrollable preview at the relevant workspace pane.
  const frameLayout = new ResizeObserver(entries => {
    for (const { target } of entries) {
      target.scrollLeft = (target.scrollWidth - target.clientWidth) * Number(target.dataset.position) / 100;
    }
  });
  for (const frame of document.querySelectorAll(".shot-window")) frameLayout.observe(frame);

  function alignSelection(button) {
    const strip = button.parentElement;
    strip.style.setProperty("--left", button.offsetLeft + "px");
    strip.style.setProperty("--mode-top", button.offsetTop + "px");
    strip.style.setProperty("--mode-height", button.offsetHeight + "px");
    strip.style.setProperty("--width", button.offsetWidth + "px");
  }

  for (const strip of document.querySelectorAll(".device-modes, .layouts, .walk-list")) {
    const align = () => {
      const active = strip.querySelector('[aria-pressed="true"], [aria-selected="true"]');
      if (active) alignSelection(active);
    };
    const observer = new ResizeObserver(align);
    observer.observe(strip);
    for (const button of strip.querySelectorAll("button")) observer.observe(button);
    align();
  }

  // Hidden lazy images may only start loading once revealed. Decode the
  // requested shot first and ignore older requests during rapid switching.
  function prepareSwitcher(buttons, images, show) {
    let revision = 0;
    async function prepare(image) {
      if (!image) return true;
      image.decoding = "sync";
      image.loading = "eager";
      if (!image.hasAttribute("src")) image.src = appearance.path(image.dataset.shot);
      // Wait for the whole transfer before decoding a hidden gallery frame.
      if (!image.complete) {
        await new Promise(resolve => {
          function done() {
            image.removeEventListener("load", done);
            image.removeEventListener("error", done);
            resolve();
          }
          image.addEventListener("load", done);
          image.addEventListener("error", done);
        });
      }
      if (!image.naturalWidth) {
        image.removeAttribute("src");
        return false;
      }
      try {
        await image.decode();
        return image.complete && image.naturalWidth > 0;
      } catch {
        return false;
      }
    }
    buttons.forEach((button, index) => {
      const warm = () => prepare(images[index]);
      button.addEventListener("pointerenter", warm);
      button.addEventListener("focus", warm);
    });
    return async index => {
      const request = ++revision;
      if (await prepare(images[index]) && request === revision) show(index);
    };
  }

  for (const guide of document.querySelectorAll(".walkthrough")) {
    const tabs = [...guide.querySelectorAll('[role="tab"]')];
    function selectTab(active) {
      alignSelection(active);
      for (const tab of tabs) {
        const selected = tab === active;
        tab.setAttribute("aria-selected", selected);
        tab.tabIndex = selected ? 0 : -1;
        el(tab.getAttribute("aria-controls")).inert = !selected;
      }
    }
    const images = tabs.map(tab => el(tab.getAttribute("aria-controls")).querySelector("img"));
    const select = prepareSwitcher(tabs, images, index => selectTab(tabs[index]));
    tabs.forEach((tab, index) => {
      tab.onclick = () => select(index);
      tab.onkeydown = event => {
        const next = {
          ArrowLeft: (index + tabs.length - 1) % tabs.length,
          ArrowRight: (index + 1) % tabs.length,
          Home: 0,
          End: tabs.length - 1,
        }[event.key];
        if (next === undefined) return;
        event.preventDefault();
        select(next);
        tabs[next].focus({ preventScroll: true });
      };
    });
  }

  function initColumns() {
    const demo = document.querySelector(".reader-demo");
    const panes = [...demo.querySelectorAll("article")];
    const dividers = [...demo.querySelectorAll(".splitter")];
    const presets = [...document.querySelectorAll("#project .layouts button")];
    const tips = document.querySelectorAll(".reader-tips p");
    const examples = document.querySelector(".reader-examples");
    const shots = [...examples.querySelectorAll(".shot-window")];
    const layoutCount = presets.length - shots.length;
    const widths = [1, 1, 1];
    const folded = new Set();
    function render(active) {
      if (presets[active].getAttribute("aria-pressed") !== "true") {
        alignSelection(presets[active]);
        tips.forEach((tip, i) => { tip.inert = i !== active; });
        demo.parentElement.hidden = active >= layoutCount;
        examples.hidden = active < layoutCount;
        shots.forEach((shot, i) => { shot.hidden = i + layoutCount !== active; });
      }
      presets.forEach((button, i) => button.setAttribute("aria-pressed", i === active));
      panes.forEach((pane, i) => {
        const closed = folded.has(i);
        pane.classList.toggle("folded", closed);
        pane.style.flexGrow = closed ? 0 : widths[i];
        pane.firstElementChild.setAttribute("aria-expanded", !closed);
        pane.lastElementChild.hidden = closed;
      });
      dividers.forEach((divider, i) => {
        const disabled = folded.has(i) || folded.has(i + 1);
        divider.tabIndex = disabled ? -1 : 0;
        divider.setAttribute("aria-disabled", disabled);
        divider.setAttribute("aria-valuenow", Math.round(100 * widths[i] / (widths[i] + widths[i + 1])));
      });
    }
    const images = presets.map((_, i) => shots[i - layoutCount]?.querySelector("img"));
    const select = prepareSwitcher(presets, images, render);
    presets.forEach((button, i) => {
      button.onclick = () => select(i);
    });
    panes.forEach((pane, i) => {
      pane.firstElementChild.onclick = () => {
        if (folded.has(i)) folded.delete(i);
        else if (folded.size === 2) folded.clear();
        else folded.add(i);
        render(0);
      };
    });
    dividers.forEach((divider, i) => {
      let start;
      function resize(delta) {
        const { left, total, pixels } = start;
        const min = Math.min(total * .38, total * Math.min(155, demo.clientWidth * .19) / pixels);
        widths[i] = Math.max(min, Math.min(total - min, left + total * delta / pixels));
        widths[i + 1] = total - widths[i];
        render(0);
      }
      function measure(x) {
        return { x, left: widths[i], total: widths[i] + widths[i + 1],
          pixels: panes[i].offsetWidth + panes[i + 1].offsetWidth };
      }
      divider.onpointerdown = event => {
        if (event.button || divider.getAttribute("aria-disabled") === "true") return;
        start = measure(event.clientX);
        divider.setPointerCapture(event.pointerId);
        demo.classList.add("dragging");
      };
      divider.onpointermove = event => {
        if (divider.hasPointerCapture(event.pointerId)) resize(event.clientX - start.x);
      };
      divider.onlostpointercapture = () => demo.classList.remove("dragging");
      divider.onkeydown = event => {
        if (!["ArrowLeft", "ArrowRight"].includes(event.key)) return;
        event.preventDefault();
        start = measure(0);
        resize(event.key === "ArrowRight" ? 24 : -24);
      };
    });
    if (matchMedia("(max-width: 540px)").matches) {
      folded.add(0);
      folded.add(1);
    }
    render(0);
  }
  if (el("project")) initColumns();

  const zoom = el("web-zoom");
  const enlarged = zoom.querySelector("img");
  let zoomSource;
  let zoomAnimation;
  function zoomFromCard() {
    const source = (zoomSource.closest(".shot-window") || zoomSource).getBoundingClientRect();
    const target = enlarged.parentElement.getBoundingClientRect();
    const x = source.left + source.width / 2 - target.left - target.width / 2;
    const y = source.top + source.height / 2 - target.top - target.height / 2;
    const scale = Math.min(source.width / target.width, source.height / target.height, 1);
    return { transform: `translate(${x}px, ${y}px) scale(${scale})`, opacity: 0.15 };
  }
  const fullSize = { transform: "none", opacity: 1 };
  function dismissZoom(event) {
    event.preventDefault();
    if (zoom.hasAttribute("data-closing")) return;
    if (motion.matches) {
      zoom.close();
      return;
    }
    zoom.dataset.closing = "";
    if (zoomAnimation?.playState === "running") {
      zoomAnimation.reverse();
    } else {
      zoomAnimation = zoom.animate([fullSize, zoomFromCard()], {
        duration: 250, easing: "cubic-bezier(.4,0,.3,1)",
      });
    }
    zoomAnimation.onfinish = () => {
      zoom.close();
      delete zoom.dataset.closing;
    };
  }
  zoom.oncancel = dismissZoom;
  zoom.querySelector("form").onsubmit = dismissZoom;
  motion.addEventListener("change", () => {
    if (motion.matches) zoomAnimation?.finish();
  });
  async function openZoom(image) {
    zoomSource = image;
    if (image.dataset.shot) {
      const file = image.dataset.shot.split("/").pop();
      enlarged.dataset.shot = file;
      enlarged.src = appearance.path(enlarged.dataset.shot);
    } else {
      delete enlarged.dataset.shot;
      enlarged.src = image.currentSrc || image.src;
    }
    enlarged.alt = image.alt;
    try {
      await enlarged.decode();
    } catch {
      if (zoomSource !== image) return;
      enlarged.src = image.src;
    }
    if (zoomSource !== image || zoom.open) return;
    zoom.showModal();
    const viewport = enlarged.parentElement;
    const frame = image.closest(".shot-window");
    const position = frame && frame.scrollWidth > frame.clientWidth
      ? frame.scrollLeft / (frame.scrollWidth - frame.clientWidth)
      : 0.5;
    viewport.scrollTo((viewport.scrollWidth - viewport.clientWidth) * position, 0);
    if (!motion.matches) {
      zoomAnimation = zoom.animate([zoomFromCard(), fullSize], {
        duration: 360, easing: "cubic-bezier(.2,.75,.25,1)",
      });
    }
  }
  for (const shot of document.querySelectorAll("button.walk-shot")) {
    shot.onclick = () => openZoom(shot.querySelector("img"));
  }
  function enableDeviceZoom(image) {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "device-zoom";
    button.setAttribute("aria-haspopup", "dialog");
    button.setAttribute("aria-label", "Enlarge · " + image.alt);
    button.onclick = () => openZoom(image);
    image.replaceWith(button);
    button.append(image);
  }
  document.querySelectorAll(".devices img, #phone-gallery img").forEach(enableDeviceZoom);
  zoom.onclick = (event) => {
    if (event.target === zoom || event.target === enlarged) dismissZoom(event);
  };

  const comparisons = [
    ["desktop", "context"],
    ["zoning", "zoning"],
    ["search", "search"],
    ["chapter", "reader"],
    ["notes", "notes"],
    ["assistant", "conversation"],
  ];
  const modes = document.querySelectorAll(".device-modes button");
  const pair = document.querySelector(".devices");

  let selected = 0,
    shown = 0;
  el("access-link").onclick = () => el("access").showModal();
  const faq = el("faq");
  const faqButton = el("details");
  faqButton.onclick = () => faq.showModal();
  document.querySelector('.planlinks a[href="#details"]')?.addEventListener("click", event => {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    faq.showModal();
  });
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
      const { codeSources: sources } = await response.json();
      // Fire Code and Zoning Resolution have their own section below.
      const codeSources = sources.filter(({ codePrefix }) =>
        codePrefix !== "FC" && codePrefix !== "ZR"
      );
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
      catalog.closest("section").querySelector("h2 > span").textContent =
        codeSources.length + " Code Sources";
      catalog.dataset.loaded = "true";
    } catch {
      note.textContent =
        "The catalog is unavailable. Open the workspace to browse editions.";
    } finally {
      delete catalog.dataset.busy;
    }
  }
  const catalogButton = el("show-catalog");
  const nextHeading = el("regulations-title");
  function fitCatalog() {
    const space = nextHeading.getBoundingClientRect().top - catalogButton.getBoundingClientRect().bottom;
    catalog.style.setProperty("--catalog-space", Math.max(0, space - 48) + "px");
  }
  // Include the empty space inside each centered screen in the visible gap.
  // The expanded catalog floats in that gap and never changes the section positions.
  if (catalog) {
    loadCatalog();
    const boundaries = [
      [el("library"), catalogButton, el("regulations"), nextHeading],
      [el("regulations"), document.querySelector(".regulation-pair"), el("column-pricing"), el("plans").querySelector("h2")],
    ];
    function balanceSections() {
      const bounds = element => element.getBoundingClientRect();
      const insets = boundaries.map(([before, last, after, first]) =>
        bounds(before).bottom - bounds(last).bottom + bounds(first).top - bounds(after).top
      );
      // Preserve the overall scroll length when possible, without overlapping screens.
      const average = insets.reduce((sum, inset) => sum + inset, 0) / insets.length;
      const base = parseFloat(getComputedStyle(el("column-tour")).marginBlockStart);
      const gap = Math.max(240, ...insets, average + base);
      boundaries.forEach(([, , section], index) => {
        section.style.marginBlockStart = (gap - insets[index]) + "px";
      });
      if (!catalog.hidden) fitCatalog();
    }
    const sectionLayout = new ResizeObserver(balanceSections);
    for (const element of [...boundaries.flat(), el("library").firstElementChild, el("plans")]) {
      sectionLayout.observe(element);
    }
    balanceSections();
    catalogButton.onclick = () => {
      const open = catalogButton.getAttribute("aria-expanded") !== "true";
      catalogButton.setAttribute("aria-expanded", String(open));
      if (open) {
        fitCatalog();
        catalog.hidden = false;
        loadCatalog();
      }
      catalog.getAnimations().forEach(animation => animation.cancel());
      if (motion.matches) {
        catalog.hidden = !open;
        return;
      }
      const frames = [{ clipPath: "inset(0 0 100%)", opacity: 0 }, { clipPath: "inset(0)", opacity: 1 }];
      const animation = catalog.animate(open ? frames : frames.reverse(), { duration: 280, easing: switchTiming.easing });
      if (!open) animation.onfinish = () => { catalog.hidden = true; };
    };
  }
  const expandTiming = { duration: 320, easing: switchTiming.easing };
  const siteHeader = document.querySelector(".site-head");
  const page = document.querySelector('link[rel="canonical"]');
  const path = new URL(page.href).pathname;
  const currentPage = siteHeader.querySelector(`.nav-group > a[href="${path}"]`);
  if (currentPage) {
    currentPage.href = "#top";
    if (el("ios")) document.querySelector('footer a[href="/iphone"]').href = "#ios";
  }
  const navigation = [...siteHeader.querySelectorAll("nav a")].filter(
    link => link !== currentPage && link.pathname === path && link.hash && el(link.hash.slice(1))
  );
  const menu = siteHeader.querySelector(".section-toggle");
  const compactNav = matchMedia("(width < 960px)");
  const phoneMenu = matchMedia("(max-width: 700px)");
  const groups = siteHeader.querySelectorAll(".nav-group");
  let expanded;
  function expandGroup(group) {
    expanded?.firstElementChild.setAttribute("aria-expanded", "false");
    expanded = group;
    group?.firstElementChild.setAttribute("aria-expanded", "true");
  }
  for (const group of groups) {
    const trigger = group.firstElementChild;
    group.onpointerenter = event => {
      if (compactNav.matches || event.pointerType !== "mouse" || expanded === group) return;
      if (!expanded?.querySelector(".nav-options a:focus")) expandGroup(group);
    };
    group.onpointerleave = event => {
      if (!compactNav.matches && event.pointerType === "mouse" && expanded === group && !group.querySelector(".nav-options a:focus")) {
        expandGroup(null);
      }
    };
    const firstLink = group.querySelector(".nav-options a");
    if (trigger.tagName === "BUTTON") {
      trigger.onclick = event => {
        if (compactNav.matches || event.pointerType === "touch" || event.pointerType === "pen") {
          expandGroup(expanded === group ? null : group);
        } else firstLink.click();
      };
    }
    trigger.onkeydown = event => {
      if (event.key !== "ArrowDown") return;
      event.preventDefault();
      if (!phoneMenu.matches) expandGroup(group);
      firstLink.focus();
    };
  }
  function closeMenu() {
    expandGroup(null);
    menu.setAttribute("aria-expanded", "false");
    if (phoneMenu.matches) menu.nextElementSibling.scrollTop = 0;
  }
  menu.onclick = () => {
    if (menu.getAttribute("aria-expanded") === "true") closeMenu();
    else {
      menu.setAttribute("aria-expanded", "true");
      if (!phoneMenu.matches) expandGroup(siteHeader.querySelector(".nav-group:has([aria-current])"));
    }
  };
  document.addEventListener("click", event => {
    if (!menu.contains(event.target) && !event.target.closest(".nav-group > button")) closeMenu();
  });
  document.addEventListener("focusin", event => {
    if (!menu.parentElement.contains(event.target)) closeMenu();
    else if (!compactNav.matches && expanded && !expanded.contains(event.target)) expandGroup(null);
  });
  document.addEventListener("keydown", event => {
    if (event.key !== "Escape") return;
    if (expanded) {
      expanded.firstElementChild.focus();
      expandGroup(null);
    } else if (menu.getAttribute("aria-expanded") === "true") {
      closeMenu();
      menu.focus();
    }
  });
  compactNav.addEventListener("change", closeMenu);
  function syncPhoneMenu() {
    closeMenu();
    for (const group of groups) {
      if (phoneMenu.matches) group.firstElementChild.removeAttribute("aria-expanded");
      else group.firstElementChild.setAttribute("aria-expanded", "false");
    }
  }
  phoneMenu.addEventListener("change", syncPhoneMenu);
  syncPhoneMenu();
  const sections = navigation.map((link) => el(link.hash.slice(1)));
  const heroLink = document.querySelector(".lead .actions .go");
  const phoneEntry = matchMedia("(max-width:767px) and (pointer:coarse)");
  const copyStatus = document.querySelector(".copy-status");
  function syncEntry() {
    const phone = phoneEntry.matches;
    heroLink.textContent = phone ? "Explore Per Codes" : "Start for free";
    heroLink.href = phone ? "#film" : "/workspace";
    copyStatus.replaceChildren();
  }
  if (el("film")) {
    phoneEntry.addEventListener("change", syncEntry);
    syncEntry();
  }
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
    const boundary = siteHeader.offsetHeight + 32;
    const section = sections.findLast((item) => item.getBoundingClientRect().top <= boundary);
    if (section) currentPage?.removeAttribute("aria-current");
    else currentPage?.setAttribute("aria-current", "page");
    for (const link of navigation) {
      if (link.hash === "#" + section?.id) {
        link.setAttribute("aria-current", "location");
      } else link.removeAttribute("aria-current");
    }
  }
  function jumpToLegacyAnchor() {
    if (location.hash === "#across") el("features")?.scrollIntoView({ behavior: "instant" });
    if (["#tour", "#how", "#columns", "#close-ups"].includes(location.hash)) {
      el("project")?.scrollIntoView({ behavior: "instant" });
    }
    if (location.hash === "#details" && !faq.open) {
      faqButton.focus({ preventScroll: true });
      faq.showModal();
    }
  }
  addEventListener("hashchange", jumpToLegacyAnchor);
  addEventListener("load", jumpToLegacyAnchor);
  addEventListener("scroll", highlightSection, { passive: true });
  addEventListener("resize", highlightSection);
  highlightSection();

  // Measure both states while the content is laid out. Closing stays visible
  // through the animation, including in browsers without interpolate-size.
  const disclosures = [...document.querySelectorAll(".vertical details, #faq details")];
  const expanding = new WeakMap();
  function reveal(item, open, from = item.getBoundingClientRect().height) {
    const prior = expanding.get(item);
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
  if (pair) {
    const stage = pair.parentElement;
    const descriptions = el("device-note").children;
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
        "phone-" + phone + ".webp",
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
            j && phone === "context"
              ? "Project context on iPhone"
              : modes[i].textContent + " on " + (j ? "iPhone" : "desktop");
          next.append(img);
          enableDeviceZoom(img);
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
      alignSelection(modes[i]);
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
        next.querySelector("img").getAttribute("src") !==
        appearance.path(folder() + comparisons[i][0] + ".webp")
      )
        return show(i, true);
      stage
        .querySelectorAll(".devices[aria-hidden=true]")
        .forEach((node) => node.remove());
      const previous = current;
      cache.delete(next.querySelector("img").getAttribute("src"));
      previous.inert = true;
      previous.setAttribute("aria-hidden", "true");
      stage.prepend(next);
      current = next;
      if (shown !== i) {
        descriptions[shown].setAttribute("aria-hidden", "true");
        descriptions[i].removeAttribute("aria-hidden");
        if (!motion.matches) descriptions[i].animate([{ opacity: 0 }, { opacity: 1 }], switchTiming);
      }
      shown = i;
      if (motion.matches || resize) {
        previous.remove();
        return;
      }
      const timing = switchTiming;
      const fade = previous.animate([{ opacity: 1 }, { opacity: 0 }], {
        ...timing,
        fill: "forwards",
      });
      fade.onfinish = () => previous.remove();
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
        !current.querySelector("img").dataset.shot.startsWith(folder()) ||
        (!folder() && current.querySelector("img").dataset.shot.includes("/"))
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
  }

})();

(() => {
  const player = document.querySelector(".film-player");
  if (!player) return;
  const video = player.querySelector("video");
  const toggle = player.querySelector(".film-toggle");
  const full = player.querySelector(".film-full");
  const seek = player.querySelector("input");
  const clock = player.querySelector("span");
  const reduced = matchMedia("(prefers-reduced-motion: reduce)");
  const light = matchMedia("(prefers-color-scheme: light)");
  const portrait = matchMedia("(max-aspect-ratio: 4/5)");
  let visible = false;
  let manualPause = reduced.matches || !!navigator.connection?.saveData;
  function poster() {
    video.poster = "/marketing/tour-" + (portrait.matches ? "portrait" : "4k") + (light.matches ? "-light" : "") + ".webp";
  }
  poster();
  function changeFilm() {
    const position = video.currentTime;
    poster();
    video.load();
    video.currentTime = position;
    sync();
  }
  light.addEventListener("change", changeFilm);
  portrait.addEventListener("change", changeFilm);
  function play() {
    video.play().catch(error => {
      if (error.name !== "AbortError") manualPause = true;
    });
  }
  function sync() {
    if (document.hidden || (!visible && !document.fullscreenElement)) video.pause();
    else if (!manualPause && !video.ended) play();
  }
  new IntersectionObserver(([entry]) => {
    visible = entry.intersectionRatio >= .55;
    sync();
  }, {threshold: [0, .55]}).observe(video);
  document.addEventListener("visibilitychange", sync);
  reduced.addEventListener("change", () => {
    if (reduced.matches) { manualPause = true; video.pause(); }
  });
  function switchPlayback() {
    manualPause = !video.paused;
    if (manualPause) video.pause();
    else play();
  }
  toggle.onclick = video.onclick = switchPlayback;
  function updateButton() {
    toggle.setAttribute("aria-label", video.paused ? "Play film" : "Pause film");
    toggle.querySelector("path").setAttribute("d", video.paused ? "M6 4L20 12L6 20Z" : "M6 5h3v14H6zM15 5h3v14h-3z");
  }
  video.onplay = video.onpause = updateButton;
  video.ontimeupdate = () => {
    seek.value = video.currentTime;
    seek.style.setProperty("--played", (seek.value / seek.max * 100) + "%");
    clock.textContent = "0:" + String(Math.max(0, Math.ceil(45 - video.currentTime))).padStart(2, "0");
  };
  seek.oninput = () => { video.currentTime = Number(seek.value); };
  full.onclick = () => {
    if (document.fullscreenElement) document.exitFullscreen();
    else if (player.requestFullscreen) player.requestFullscreen();
    else video.webkitEnterFullscreen?.();
  };
  document.addEventListener("fullscreenchange", () => {
    full.setAttribute("aria-label", document.fullscreenElement ? "Exit fullscreen" : "Enter fullscreen");
  });
})();
