(() => {
  const el = (id) => document.getElementById(id);
  const motion = matchMedia("(prefers-reduced-motion: reduce)");
  const switchTiming = { duration: 260, easing: "cubic-bezier(.25,.65,.3,1)" };
  const line = el("line");
  const roller = line.parentElement;
  const phrases = [line.textContent, "side by side.", "with citations.", "in your notes.", "on the go."];
  let phrase = 0;
  function fitPhrase() {
    line.style.fontSize = "";
    if (line.offsetWidth > roller.clientWidth) {
      line.style.fontSize = (roller.clientWidth / line.offsetWidth) * 99 + "%";
    }
  }
  new ResizeObserver(fitPhrase).observe(roller);
  setInterval(async () => {
    if (document.hidden || motion.matches || roller.getBoundingClientRect().top < 70) return;
    await line.animate(
      [{ opacity: 1, transform: "translateY(0)" }, { opacity: 0, transform: "translateY(-12%)" }],
      { duration: 330, easing: "ease-in" },
    ).finished;
    phrase = (phrase + 1) % phrases.length;
    line.textContent = phrases[phrase];
    fitPhrase();
    line.animate(
      [{ opacity: 0, transform: "translateY(12%)" }, { opacity: 1, transform: "translateY(0)" }],
      { duration: 480, easing: "cubic-bezier(.2,.65,.3,1)" },
    );
  }, 3800);

  function screenFolder(pixels) {
    return pixels <= 1164 ? "1164/" : pixels <= 3104 ? "3104/" : "";
  }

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
  initGallery(el("web-gallery"));
  initGallery(el("detail-gallery"));
  initGallery(el("phone-gallery"));

  for (const guide of document.querySelectorAll(".walkthrough")) {
    const steps = [...guide.querySelectorAll(".walk-step button")];
    const shots = guide.querySelectorAll(".walk-shot");
    steps.forEach((button, index) => {
      button.onclick = () => {
        steps.forEach((step, i) => {
          step.setAttribute("aria-expanded", i === index);
          el(step.getAttribute("aria-controls")).inert = i !== index;
          shots[i].inert = i !== index;
        });
      };
    });
  }

  function initColumns() {
    const demo = document.querySelector(".reader-demo");
    const panes = [...demo.querySelectorAll("article")];
    const dividers = [...demo.querySelectorAll(".splitter")];
    const presets = [...document.querySelectorAll("#columns .layouts button")];
    const widths = [1, 1, 1];
    const folded = new Set();
    function render(active) {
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
    presets.forEach((button, i) => {
      button.onclick = () => {
        folded.clear();
        widths.splice(0, 3, ...(i === 1 ? [.68, .68, 1.64] : [1, 1, 1]));
        if (i === 2) { folded.add(0); folded.add(1); }
        render(i);
      };
    });
    panes.forEach((pane, i) => {
      pane.firstElementChild.onclick = () => {
        if (folded.has(i)) folded.delete(i);
        else if (folded.size === 2) folded.clear();
        else folded.add(i);
        render(folded.size ? 2 : widths.every(w => w === 1) ? 0 : 1);
      };
    });
    dividers.forEach((divider, i) => {
      let start;
      function resize(delta) {
        const { left, total, pixels } = start;
        const min = Math.min(total * .38, total * Math.min(155, demo.clientWidth * .19) / pixels);
        widths[i] = Math.max(min, Math.min(total - min, left + total * delta / pixels));
        widths[i + 1] = total - widths[i];
        render(1);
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
    if (matchMedia("(max-width: 540px)").matches) presets[2].click();
    else render(0);
  }
  initColumns();

  const zoom = el("web-zoom");
  const enlarged = zoom.querySelector("img");
  let zoomSource;
  let zoomAnimation;
  function zoomFromCard() {
    const source = zoomSource.getBoundingClientRect();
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
  for (const shot of document.querySelectorAll(".web-shot, .project-preview, button.walk-shot")) {
    shot.onclick = async () => {
      const image = shot.querySelector("img");
      zoomSource = image;
      if (image.dataset.shot) {
        const file = image.dataset.shot.split("/").pop();
        enlarged.dataset.shot = shot.closest("#web-gallery") ? "3104/" + file : file;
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
      enlarged.parentElement.scrollTo(0, 0);
      if (!motion.matches) {
        zoomAnimation = zoom.animate([zoomFromCard(), fullSize], {
          duration: 360, easing: "cubic-bezier(.2,.75,.25,1)",
        });
      }
    };
  }
  zoom.onclick = (event) => {
    if (event.target === zoom || event.target === enlarged) dismissZoom(event);
  };

  const webImages = [...document.querySelectorAll("#web-gallery .web-shot img")];
  const originals = webImages.map(image => image.dataset.shot.split("/").pop());
  new ResizeObserver(() => {
    const folder = screenFolder(webImages[0].parentElement.clientWidth * devicePixelRatio);
    webImages.forEach((image, i) => {
      const file = folder + originals[i];
      if (file === image.dataset.shot) return;
      image.dataset.shot = file;
      image.src = appearance.path(file);
    });
  }).observe(webImages[0].parentElement);

  const comparisons = [
    ["desktop", "project"],
    ["zoning", "project"],
    ["search", "search"],
    ["chapter", "reader"],
    ["notes", "notes"],
    ["assistant", "cited-answer"],
  ];
  const modes = document.querySelectorAll(".device-modes button");
  const strip = document.querySelector(".device-modes");
  const pair = document.querySelector(".devices");

  let selected = 0,
    shown = 0;
  function alignMode() {
    const button = modes[selected];
    strip.style.setProperty("--left", button.offsetLeft + "px");
    strip.style.setProperty("--mode-top", button.offsetTop + "px");
    strip.style.setProperty("--mode-height", button.offsetHeight + "px");
    strip.style.setProperty("--width", button.offsetWidth + "px");
  }
  new ResizeObserver(alignMode).observe(strip);
  alignMode();
  document.fonts.ready.then(alignMode);

  el("access-link").onclick = () => el("access").showModal();
  const faq = el("faq");
  const faqButton = el("details");
  faqButton.onclick = () => faq.showModal();
  document.querySelector('.planlinks a[href="#details"]').onclick = (event) => {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    faq.showModal();
  };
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
      const open = expanding.get(catalog)?.open ?? catalog.open;
      const previousHeight = open ? catalog.getBoundingClientRect().height : null;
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
      if (previousHeight !== null) reveal(catalog, true, previousHeight);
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
  const expandTiming = { duration: 320, easing: switchTiming.easing };
  const siteHeader = document.querySelector(".site-head");
  const navigation = [...siteHeader.querySelectorAll('nav a[href^="#"]')];
  const menu = siteHeader.querySelector(".section-toggle");
  const webMenu = siteHeader.querySelector(".web-menu");
  const hoverMenu = matchMedia("(min-width: 761px) and (any-hover: hover)");
  const webTrigger = webMenu.querySelector(".web-trigger");
  let leaveTimer;
  let openedByHover = false;
  function closeWebMenu() {
    clearTimeout(leaveTimer);
    openedByHover = false;
    webTrigger.setAttribute("aria-expanded", "false");
  }
  webMenu.addEventListener("pointerenter", event => {
    if (!hoverMenu.matches || event.pointerType !== "mouse") return;
    clearTimeout(leaveTimer);
    if (webTrigger.getAttribute("aria-expanded") === "false") {
      openedByHover = true;
      webTrigger.setAttribute("aria-expanded", "true");
    }
  });
  webMenu.addEventListener("pointerleave", event => {
    if (!hoverMenu.matches || event.pointerType !== "mouse") return;
    leaveTimer = setTimeout(() => {
      if (!webMenu.querySelector("a:focus") && !webTrigger.matches(":focus-visible")) closeWebMenu();
    }, 140);
  });
  webTrigger.addEventListener("click", event => {
    // A click that follows hover should leave the links available.
    if (openedByHover && event.detail) openedByHover = false;
    else if (webTrigger.getAttribute("aria-expanded") === "true") closeWebMenu();
    else webTrigger.setAttribute("aria-expanded", "true");
  });
  function closeMenu() {
    closeWebMenu();
    menu.setAttribute("aria-expanded", "false");
  }
  menu.onclick = () => {
    if (menu.getAttribute("aria-expanded") === "true") closeMenu();
    else menu.setAttribute("aria-expanded", "true");
  };
  document.addEventListener("click", event => {
    if (!menu.contains(event.target) && !webTrigger.contains(event.target)) closeMenu();
  });
  document.addEventListener("focusin", event => {
    if (!webMenu.contains(event.target)) closeWebMenu();
    if (!menu.parentElement.contains(event.target)) closeMenu();
  });
  document.addEventListener("keydown", event => {
    if (event.key !== "Escape") return;
    if (webTrigger.getAttribute("aria-expanded") === "true") {
      closeWebMenu();
      webTrigger.focus();
    } else if (menu.getAttribute("aria-expanded") === "true") {
      closeMenu();
      menu.focus();
    }
  });
  matchMedia("(max-width: 760px)").addEventListener("change", closeMenu);
  const sections = navigation.map((link) => el(link.hash.slice(1)));
  const heroLink = document.querySelector(".lead .actions .go");
  const workspaceLink = siteHeader.querySelector(".workspace-link");
  const phoneEntry = matchMedia("(max-width:767px) and (pointer:coarse)");
  const copyStatus = document.querySelector(".copy-status");
  function syncEntry() {
    const phone = phoneEntry.matches;
    heroLink.textContent = phone ? "Explore Per Codes" : "Start for free";
    heroLink.href = phone ? "#how" : "/workspace";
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
      heroLink.getBoundingClientRect().bottom <= siteHeader.getBoundingClientRect().bottom;
    if (workspaceLink.inert === covered) workspaceLink.inert = !covered;
    const boundary = siteHeader.offsetHeight + 32;
    const section = sections.findLast((item) => item.getBoundingClientRect().top <= boundary);
    for (const link of navigation) {
      if (link.hash === "#" + section?.id)
        link.setAttribute("aria-current", "location");
      else link.removeAttribute("aria-current");
    }
  }
  function jumpToLegacyAnchor() {
    if (location.hash === "#across") el("features").scrollIntoView({ behavior: "instant" });
    if (location.hash === "#tour") {
      el("how").scrollIntoView({ behavior: "instant" });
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
  (() => {
    const stage = pair.parentElement;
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
              ? "Project dashboard on iPhone"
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
      cache.delete(next.firstElementChild.getAttribute("src"));
      previous.setAttribute("aria-hidden", "true");
      stage.prepend(next);
      current = next;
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

})();
