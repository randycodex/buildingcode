// Keep workspace callbacks and deep links working from the public homepage.
// Installed apps launch directly at /workspace via the web manifest.
const parameters = new URLSearchParams(location.search);
const workspaceParameters = ["checkout", "session_id", "package", "appleSignIn", "clerk_return", "organizationInvite", "detachedWorkboard", "enableCodeQuestionWorkspace"];
if (location.hash.startsWith("#cq/") || workspaceParameters.some(key => parameters.has(key))) {
  location.replace(`/workspace${location.search}${location.hash}`);
}

const heroHeading = document.querySelector(".hero h1");
if (heroHeading && document.documentElement.dataset.homeIntro === "pending") {
  const root = document.documentElement;
  const lines = Array.from(heroHeading.children);
  let lastLetterDelay = 0;
  heroHeading.setAttribute("aria-label", lines.map(line => line.textContent).join(" "));

  lines.forEach((line, lineIndex) => {
    const words = line.textContent.split(" ");
    const letters = document.createDocumentFragment();
    let letterIndex = 0;

    words.forEach((word, wordIndex) => {
      if (wordIndex) letters.append(" ");
      const wordElement = document.createElement("span");
      wordElement.className = "hero-word";

      for (const character of word) {
        const letter = document.createElement("span");
        letter.className = "hero-letter";
        letter.textContent = character;
        const stagger = (letterIndex * 7 + lineIndex * 5) % 13;
        const delay = stagger * 38 + lineIndex * 72;
        letter.style.setProperty("--hero-letter-delay", `${delay}ms`);
        lastLetterDelay = Math.max(lastLetterDelay, delay);
        letter.style.setProperty("--hero-letter-offset", letterIndex % 2 ? "-.55em" : ".55em");
        wordElement.append(letter);
        letterIndex++;
      }

      letters.append(wordElement);
    });

    line.setAttribute("aria-hidden", "true");
    line.replaceChildren(letters);
  });

  root.style.setProperty("--hero-last-letter-delay", `${lastLetterDelay}ms`);
  root.dataset.homeIntro = "running";
}

const siteHeader = document.querySelector("body > header");
if (siteHeader) {
  const wordmark = siteHeader.querySelector(".brand");
  const buttonFadeDistance = 600;
  let wordmarkOffset = 0;
  let buttonFadeProgress = 0;
  const updateHeader = () => {
    const scrollTop = Math.max(0, window.scrollY);
    if (scrollTop > 8) delete document.documentElement.dataset.homeIntro;
    const offset = Math.min(scrollTop, siteHeader.offsetHeight);
    siteHeader.toggleAttribute("data-scrolled", scrollTop > 8);
    const fadeProgress = Math.min(scrollTop / buttonFadeDistance, 1);
    if (fadeProgress !== buttonFadeProgress) {
      buttonFadeProgress = fadeProgress;
      siteHeader.style.setProperty("--header-button-fade-progress", fadeProgress);
    }
    if (wordmark && offset !== wordmarkOffset) {
      wordmarkOffset = offset;
      wordmark.style.setProperty("--wordmark-scroll-offset", `${-offset}px`);
    }
  };
  updateHeader();
  window.addEventListener("scroll", updateHeader, { passive: true });
  window.addEventListener("resize", updateHeader);
  window.addEventListener("pageshow", updateHeader);
}

const isIOS = /iPhone|iPad|iPod/.test(navigator.userAgent) ||
  (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);
if (isIOS) {
  for (const link of document.querySelectorAll("[data-ios-app-link]")) {
    link.href = "percodes-reader://per.codes/";
    link.textContent = "Open Per Codes";
  }
}

const appStorePreview = document.querySelector(".app-store-preview");
if (appStorePreview && ["127.0.0.1", "localhost", "[::1]"].includes(location.hostname)) {
  appStorePreview.hidden = false;
}

for (const workspaceGallery of document.querySelectorAll(".workspace-gallery")) {
  const cards = Array.from(workspaceGallery.children);
  const buttons = cards.map(card => card.querySelector("button"));
  const titles = cards.map(card => card.querySelector("h3").textContent);
  const sampleLink = workspaceGallery.querySelector(".workspace-sample");
  const sampleCard = sampleLink?.closest("li");
  const pagination = workspaceGallery.parentElement.querySelector(".workspace-gallery-pagination");
  const previews = Array.from(workspaceGallery.parentElement.querySelectorAll(".workspace-gallery-preview"), button => ({
    button,
    step: Number(button.dataset.step),
    title: button.querySelector(".workspace-gallery-preview-title"),
    image: button.querySelector("img"),
  }));
  const indicators = cards.map((card, index) => {
    const button = document.createElement("button");
    button.type = "button";
    button.setAttribute("aria-controls", card.id);
    button.setAttribute("aria-label", `Go to ${titles[index]} slide`);
    return button;
  });
  pagination.append(...indicators);
  const lastIndex = cards.length - 1;
  const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");
  const loops = previews.length > 0;
  const firstPosition = loops ? 1 : 0;
  const slides = loops ? [loopCopy(cards[lastIndex]), ...cards, loopCopy(cards[0])] : cards;
  const supportsScrollEnd = "onscrollend" in workspaceGallery;
  let destinationPosition = null;
  let activeIndex = -1;
  let pendingStep = 0;
  let scrollTimer;
  let paginationFade;

  function loopCopy(card) {
    const copy = card.cloneNode(true);
    copy.removeAttribute("id");
    copy.setAttribute("aria-hidden", "true");
    copy.inert = true;
    return copy;
  }

  function slideLeft(position) {
    return slides[position].offsetLeft - slides[0].offsetLeft;
  }

  function scrollPosition() {
    const step = slideLeft(1);
    return step ? Math.max(0, Math.min(slides.length - 1, Math.round(workspaceGallery.scrollLeft / step))) : firstPosition;
  }

  function selectedIndex() {
    return wrapIndex((destinationPosition ?? scrollPosition()) - firstPosition);
  }

  function wrapIndex(index) {
    return (index + cards.length) % cards.length;
  }

  function updateSlideState() {
    const current = selectedIndex();
    if (current === activeIndex) return;
    if (sampleLink) sampleLink.tabIndex = cards[current] === sampleCard ? 0 : -1;
    buttons.forEach((button, index) => {
      const label = index === current
        ? `Next workspace, ${titles[wrapIndex(index + 1)]}`
        : `Show ${titles[index]}`;
      if (button.getAttribute("aria-label") !== label) button.setAttribute("aria-label", label);
      if (previews.length) button.tabIndex = index === current ? 0 : -1;
    });
    for (const { button, step, title, image } of previews) {
      const index = wrapIndex(current + step);
      const direction = step < 0 ? "Previous" : "Next";
      title.textContent = titles[index];
      image.src = cards[index].querySelector("img").dataset.preview;
      button.setAttribute("aria-label", `${direction} workspace, ${titles[index]}`);
    }
    indicators[activeIndex]?.removeAttribute("aria-current");
    indicators[current].setAttribute("aria-current", "true");
    activeIndex = current;
  }

  function showSlide(position) {
    cancelPaginationFade();
    const left = slideLeft(position);
    if (destinationPosition === position || (destinationPosition === null && Math.abs(workspaceGallery.scrollLeft - left) < 1)) return;
    slides[position].querySelector("img").loading = "eager";
    pendingStep = 0;
    const animate = !reducedMotion.matches;
    destinationPosition = animate ? position : null;
    workspaceGallery.scrollTo({
      left,
      behavior: animate ? "smooth" : "auto",
    });
    if (animate) updateSlideState();
    else syncAfterScroll();
  }

  function cancelPaginationFade() {
    paginationFade?.cancel();
    paginationFade = undefined;
  }

  async function fadeToSlide(position) {
    const opacity = getComputedStyle(workspaceGallery).opacity;
    cancelPaginationFade();
    slides[position].querySelector("img").loading = "eager";
    const fadeOut = workspaceGallery.animate([{ opacity }, { opacity: 0 }], {
      duration: 110,
      easing: "ease-in",
      fill: "forwards",
    });
    paginationFade = fadeOut;
    try {
      await fadeOut.finished;
    } catch {
      return;
    }
    if (paginationFade !== fadeOut) return;

    pendingStep = 0;
    workspaceGallery.scrollTo({ left: slideLeft(position), behavior: "auto" });
    syncAfterScroll();
    fadeOut.cancel();
    paginationFade = workspaceGallery.animate([{ opacity: 0 }, { opacity: 1 }], {
      duration: 210,
      easing: "ease-out",
    });
  }

  function stepSlide(step) {
    const position = (destinationPosition ?? scrollPosition()) + step;
    if (position < 0 || position >= slides.length) {
      pendingStep = step;
      return;
    }
    showSlide(position);
  }

  function syncAfterScroll() {
    destinationPosition = null;
    const position = scrollPosition();
    const realPosition = firstPosition + wrapIndex(position - firstPosition);
    // Move from an end copy to the identical real card after it has snapped into view.
    if (position !== realPosition) workspaceGallery.scrollLeft = slideLeft(realPosition);
    updateSlideState();
    const step = pendingStep;
    pendingStep = 0;
    if (step) stepSlide(step);
  }

  if (loops) {
    workspaceGallery.prepend(slides[0]);
    workspaceGallery.append(slides[slides.length - 1]);
  }
  const initialIndex = cards.findIndex(card => `#${card.id}` === location.hash);
  workspaceGallery.scrollLeft = slideLeft(firstPosition + Math.max(0, initialIndex));

  buttons.forEach((button, index) => {
    let wasCenteredOnPress;
    button.addEventListener("pointerdown", () => {
      wasCenteredOnPress = index === selectedIndex();
    });
    button.addEventListener("click", event => {
      const centered = (event.detail > 0 ? wasCenteredOnPress : undefined) ?? (index === selectedIndex());
      const target = centered ? wrapIndex(index + 1) : index;
      if (loops && centered) stepSlide(1);
      else showSlide(firstPosition + target);
      if (event.detail === 0) buttons[target].focus({ preventScroll: true });
      wasCenteredOnPress = undefined;
    });
    button.disabled = false;
  });

  indicators.forEach((indicator, index) => {
    indicator.addEventListener("click", () => {
      const current = selectedIndex();
      if (index === current) cancelPaginationFade();
      else if (!loops || reducedMotion.matches) showSlide(firstPosition + index);
      else if (loops && index === wrapIndex(current + 1)) stepSlide(1);
      else if (loops && index === wrapIndex(current - 1)) stepSlide(-1);
      else if (Math.abs(index - current) === 1) showSlide(firstPosition + index);
      else void fadeToSlide(firstPosition + index);
    });
  });

  for (const { button, step } of previews) {
    button.addEventListener("click", () => stepSlide(step));
  }

  workspaceGallery.addEventListener("pointerdown", cancelPaginationFade);
  workspaceGallery.addEventListener("wheel", cancelPaginationFade, { passive: true });
  workspaceGallery.addEventListener("scroll", () => {
    updateSlideState();
    if (!supportsScrollEnd) {
      clearTimeout(scrollTimer);
      scrollTimer = setTimeout(syncAfterScroll, 100);
    }
  }, { passive: true });
  workspaceGallery.addEventListener("scrollend", syncAfterScroll);
  workspaceGallery.addEventListener("keydown", event => {
    if (event.key !== "ArrowLeft" && event.key !== "ArrowRight") return;
    event.preventDefault();
    const direction = event.key === "ArrowRight" ? 1 : -1;
    const next = selectedIndex() + direction;
    const target = loops ? wrapIndex(next) : Math.max(0, Math.min(lastIndex, next));
    if (loops) stepSlide(direction);
    else showSlide(target);
    if (event.target !== workspaceGallery) buttons[target].focus({ preventScroll: true });
  });
  new ResizeObserver(() => {
    if (loops && activeIndex >= 0) {
      workspaceGallery.scrollLeft = slideLeft(firstPosition + activeIndex);
      pendingStep = 0;
    }
    syncAfterScroll();
  }).observe(workspaceGallery);
  workspaceGallery.setAttribute("data-enhanced", "");
  updateSlideState();
  for (const { button } of previews) button.hidden = false;
  pagination.hidden = false;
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
