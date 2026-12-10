// Keep workspace callbacks and deep links working from the public homepage.
// Installed apps launch directly at /workspace via the web manifest.
const parameters = new URLSearchParams(location.search);
const workspaceParameters = ["checkout", "session_id", "package", "appleSignIn", "clerk_return", "organizationInvite", "detachedWorkboard", "enableCodeQuestionWorkspace"];
if (location.hash.startsWith("#cq/") || workspaceParameters.some(key => parameters.has(key))) {
  location.replace(`/workspace${location.search}${location.hash}`);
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

// Refresh an existing offline installation; do not install one for marketing visitors.
if ("serviceWorker" in navigator) {
  navigator.serviceWorker.getRegistration("/").then(registration => registration?.update()).catch(() => {});
}

(() => {
  const deck = document.querySelector('.homepage-columns');
  if (!deck) return;
  const columns = Array.from(deck.querySelectorAll('.homepage-column'), group => ({
    group,
    control: group.querySelector('.column-control'),
    panel: group.querySelector('.column-content'),
  }));
  const controls = columns.map(column => column.control);
  const compact = matchMedia('(max-width: 900px)');
  const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');
  let selected;
  let slideVersion = 0;

  const tourButtons = [...deck.querySelectorAll('[data-tour-view]')];
  const tourSwitcher = deck.querySelector('.tour-platforms');
  const tourHeading = document.getElementById('tour-title');
  const tourHeader = tourHeading.parentElement;
  const tourViews = deck.querySelector('.tour-views');
  const tourControls = deck.querySelector('.tour-feature-controls');
  let activeView = document.getElementById('how');
  const workspaceGallery = activeView.querySelector('.tour-scenes');
  let viewAnimations = [];

  function alignTourPill() {
    const chosen = tourButtons.find(button => button.getAttribute('aria-pressed') === 'true');
    if (!chosen?.offsetWidth) return;
    tourSwitcher.style.setProperty('--tour-pill-left', chosen.offsetLeft + 'px');
    tourSwitcher.style.setProperty('--tour-pill-width', chosen.offsetWidth + 'px');
    tourSwitcher.dataset.pill = '';
  }

  new ResizeObserver(alignTourPill).observe(tourSwitcher);

  new ResizeObserver(() => {
    const { height } = tourHeader.getBoundingClientRect();
    if (height) tourHeader.parentElement.style.setProperty('--tour-heading-height', `${height}px`);
  }).observe(tourHeader);

  function placeTourHeading() {
    const container = activeView.id === 'how' && !compact.matches ? workspaceGallery : tourHeader;
    if (tourHeading.parentElement !== container) container.prepend(tourHeading);
  }

  compact.addEventListener('change', placeTourHeading);

  function switchTourView(view, animate) {
    const next = document.getElementById(view);
    if (next !== activeView) {
      const panels = [...tourViews.children];
      const motion = animate && !reducedMotion.matches;
      const visiblePanels = motion ? panels.filter(panel => !panel.hidden || panel === next) : [next];
      const startingOpacities = motion
        ? visiblePanels.map(panel => panel.hidden ? 0 : Number(getComputedStyle(panel).opacity))
        : [];

      for (const animation of viewAnimations) animation.cancel();
      activeView = next;
      tourHeading.textContent = next.getAttribute('aria-label');
      tourControls.hidden = !next.hasAttribute('data-tour-gallery');

      for (const panel of panels) {
        panel.hidden = !visiblePanels.includes(panel);
        panel.inert = panel !== next;
        panel.toggleAttribute('data-tour-leaving', panel !== next && !panel.hidden);
      }

      if (motion) {
        const timing = { duration: 260, easing: 'ease-in-out', fill: 'forwards' };
        const transition = visiblePanels.map((panel, index) => panel.animate([
          { opacity: startingOpacities[index] },
          { opacity: panel === next ? 1 : 0 },
        ], timing));
        viewAnimations = transition;
        Promise.allSettled(transition.map(animation => animation.finished)).then(() => {
          if (viewAnimations !== transition) return;
          for (const panel of visiblePanels) {
            panel.hidden = panel !== next;
            delete panel.dataset.tourLeaving;
          }
          for (const animation of transition) animation.cancel();
          viewAnimations = [];
        });
      } else {
        viewAnimations = [];
      }
    }

    for (const button of tourButtons) {
      button.setAttribute('aria-pressed', String(button.dataset.tourView === view));
    }
    placeTourHeading();
    alignTourPill();
  }

  const galleries = new Map();

  for (const section of deck.querySelectorAll('[data-tour-gallery]')) {
    const gallery = section.querySelector('.tour-scenes');
    const figures = [...gallery.querySelectorAll(':scope > figure')];
    const sample = gallery.querySelector('.workspace-sample');
    let currentFigure = figures[0];
    let horizontal = compact.matches;
    let scrollTarget;
    let settleTimer;

    function selectFigure(figure) {
      currentFigure = figure;
      if (sample) sample.tabIndex = !horizontal || figure.contains(sample) ? 0 : -1;
    }

    function scrollPosition() {
      return horizontal ? gallery.scrollLeft : gallery.scrollTop;
    }

    function offsetFor(figure) {
      const frame = figure.getBoundingClientRect();
      if (!horizontal) {
        const fromFirst = frame.top - figures[0].getBoundingClientRect().top;
        return Math.min(gallery.scrollHeight - gallery.clientHeight, fromFirst);
      }
      const origin = gallery.getBoundingClientRect();
      const offset = frame.left - origin.left + gallery.scrollLeft - (gallery.clientWidth - frame.width) / 2;
      return Math.max(0, Math.min(gallery.scrollWidth - gallery.clientWidth, offset));
    }

    function showImage(figure, animate = true) {
      if (!figure) return;
      horizontal = compact.matches;
      selectFigure(figure);
      scrollTarget = offsetFor(figure);
      const axis = horizontal ? 'left' : 'top';
      gallery.scrollTo({ [axis]: scrollTarget, behavior: animate && !reducedMotion.matches ? 'smooth' : 'instant' });
    }

    function restoreLayout() {
      if (horizontal !== compact.matches && gallery.clientWidth) showImage(currentFigure, false);
    }

    function syncCurrentImage() {
      if (!gallery.clientWidth || horizontal !== compact.matches) return;
      const position = scrollPosition();
      if (scrollTarget !== undefined && Math.abs(scrollTarget - position) < 3) {
        scrollTarget = undefined;
        return;
      }
      scrollTarget = undefined;
      let nearest = figures[0];
      for (const figure of figures) {
        if (Math.abs(offsetFor(figure) - position) <= Math.abs(offsetFor(nearest) - position)) nearest = figure;
      }
      selectFigure(nearest);
    }

    function stepImage(direction) {
      const next = (figures.indexOf(currentFigure) + direction + figures.length) % figures.length;
      showImage(figures[next]);
    }

    if ('onscrollend' in gallery) {
      gallery.addEventListener('scrollend', syncCurrentImage);
    } else {
      gallery.addEventListener('scroll', () => {
        clearTimeout(settleTimer);
        settleTimer = setTimeout(syncCurrentImage, 150);
      }, { passive: true });
    }

    gallery.addEventListener('keydown', event => {
      if (event.target !== gallery || !['ArrowLeft', 'ArrowRight'].includes(event.key)) return;
      event.preventDefault();
      stepImage(event.key === 'ArrowRight' ? 1 : -1);
    });

    compact.addEventListener('change', restoreLayout);
    galleries.set(section.id, { showImage, stepImage, restoreLayout });
  }

  for (const step of tourControls.querySelectorAll('[data-tour-step]')) {
    step.addEventListener('click', () => {
      galleries.get(activeView.id)?.stepImage(Number(step.dataset.tourStep));
    });
  }

  for (const button of tourButtons) {
    button.addEventListener('click', () => {
      navigateTo(controlForHash('#tour'), '#' + button.dataset.tourView);
    });
  }

  function sectionID(hash) {
    const id = hash.slice(1);
    if (id === 'workspace-details') return 'close-ups';
    if (id === 'ios-details') return 'ios';
    return id;
  }

  function revealSection(hash, animateWithinColumn = false) {
    const id = sectionID(hash);
    const figure = document.getElementById(id)?.closest('.tour-scenes figure');
    const view = figure?.closest('[data-tour-gallery]').id ?? (id === 'tour' ? 'how' : id);
    if (['how', 'close-ups', 'ios'].includes(view)) {
      switchTourView(view, animateWithinColumn);
      const gallery = galleries.get(view);
      if (figure) gallery.showImage(figure, false);
      else gallery?.restoreLayout();
      document.getElementById('column-tour').scrollTop = 0;
    }

    if (['plans', 'details', 'footer', 'pricing'].includes(id)) {
      const panel = document.getElementById('column-pricing');
      const target = document.getElementById(id);
      const top = id === 'plans' || id === 'pricing' ? 0
        : panel.scrollTop + target.getBoundingClientRect().top - panel.getBoundingClientRect().top;
      panel.scrollTo({
        top,
        behavior: animateWithinColumn && !reducedMotion.matches ? 'smooth' : 'instant'
      });
    }
  }


  function finishSlide() {
    delete deck.dataset.sliding;
    for (const { group, control, panel } of columns) {
      group.removeAttribute('data-closing');
      panel.hidden = control !== selected;
    }
  }

  function controlForHash(hash) {
    const id = sectionID(hash);
    if (!id || id === 'top' || id === 'overview') return controls[0];
    const group = document.getElementById(id)?.closest('[data-column]') ||
      controls.find(control => control.parentElement.dataset.column === id)?.parentElement;
    return group?.querySelector('.column-control');
  }

  function openColumn(control, reveal) {
    if (control !== selected) {
      const slide = Boolean(selected) && !compact.matches && !reducedMotion.matches;
      selected = control;
      const version = ++slideVersion;
      deck.toggleAttribute('data-sliding', slide);

      for (const { group, control: item, panel } of columns) {
        const open = item === selected;
        item.setAttribute('aria-expanded', String(open));
        if (open) item.setAttribute('aria-disabled', 'true');
        else item.removeAttribute('aria-disabled');
        group.toggleAttribute('data-open', open);
        group.toggleAttribute('data-closing', slide && !open && !panel.hidden);
        panel.inert = !open;
        if (!slide || open) panel.hidden = !open;
      }

      const tracks = controls.map(item => item === selected ? 'var(--open-track)' : 'var(--rail-size)');
      deck.style.setProperty('--column-tracks', tracks.join(' '));

      // Let the previous content stay visible behind its shrinking edge.
      if (slide) {
        const panelSlide = deck.getAnimations().find(animation => animation.transitionProperty === 'grid-template-columns');
        if (panelSlide) {
          const settle = () => { if (version === slideVersion) finishSlide(); };
          panelSlide.finished.then(settle, settle);
        } else {
          finishSlide();
        }
      } else {
        finishSlide();
      }
    }

    if (reveal && compact.matches) {
      control.scrollIntoView({ block: 'nearest', behavior: 'instant' });
    }
  }

  function navigateTo(control, hash) {
    const sameColumn = selected === control;
    openColumn(control, true);
    revealSection(hash, sameColumn);
    if (hash === '#top') {
      columns[0].panel.scrollTop = 0;
      deck.scrollTop = 0;
    }
    if (location.hash !== hash) history.pushState(null, '', hash);
  }

  for (const { group, control, panel } of columns) {
    control.addEventListener('click', event => {
      if (control.getAttribute('aria-expanded') === 'true') return;
      navigateTo(control, '#' + group.dataset.column);
      if (!compact.matches && event.detail === 0) panel.focus({ preventScroll: true });
    });
  }

  document.addEventListener('click', event => {
    const link = event.target.closest('a[href^="#"]');
    if (!link || event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    const hash = link.getAttribute('href');
    const control = controlForHash(hash);
    if (!control) return;
    event.preventDefault();
    navigateTo(control, hash);
  });

  const restoreColumn = () => {
    openColumn(controlForHash(location.hash) ?? controls[0], Boolean(location.hash));
    revealSection(location.hash);
  };
  const interruptSlide = () => {
    slideVersion++;
    finishSlide();
  };
  compact.addEventListener('change', interruptSlide);
  reducedMotion.addEventListener('change', interruptSlide);
  window.addEventListener('hashchange', restoreColumn);
  window.addEventListener('popstate', restoreColumn);
  deck.dataset.enhanced = '';
  restoreColumn();
})();
