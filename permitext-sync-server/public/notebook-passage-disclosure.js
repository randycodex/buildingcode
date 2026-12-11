import { notebookCellContent, notebookInlineText } from "./notebook-content.js?v=9";
import { notebookPassageBodyText } from "./notebook-passage-blocks.js?v=10";

let nextScope = 0;
const answerGroupKey = id => `answer-block:${id}`;
const references = block => (Array.isArray(block.content) ? block.content : []).filter(node => node.type === "permitextReference");
const hasReference = block => references(block).length || (block.children || []).some(hasReference);

export function notebookAnswerBodyBlocks(blocks, headingIndex) {
  const heading = blocks[headingIndex];
  if (!heading?.id?.startsWith("assistant-answer-")) return [];
  const body = [];
  for (let index = headingIndex + 1; index < blocks.length && !hasReference(blocks[index]); index++) {
    if (blocks[index].id?.startsWith(`${heading.id}:`)) body.push(blocks[index]);
  }
  return body;
}

export function notebookPassageGroups(document, evidenceLinks = [], previous = new Map()) {
  const links = new Map(evidenceLinks.map(link => [link.id, link]));
  const groups = new Map();
  const normalized = text => String(text || "").replace(/\s+/g, " ").trim();
  const blockText = block => normalized([
    block.type === "table"
      ? (block.content?.rows || []).flatMap(row => row.cells.map(cell => notebookInlineText(notebookCellContent(cell)))).join(" ")
      : notebookInlineText(block.content),
    ...(block.children || []).map(blockText)
  ].join(" "));
  const visit = blocks => (Array.isArray(blocks) ? blocks : []).forEach((block, index) => {
    for (const node of references(block)) {
      const reference = node.props;
      if (reference?.referenceKind === "researchAnswer" && block.id?.startsWith("assistant-answer-")) {
        const ids = notebookAnswerBodyBlocks(blocks, index).map(body => body.id);
        if (ids.length) groups.set(answerGroupKey(block.id), ids);
        continue;
      }
      if (reference?.referenceKind !== "selectedPassage") continue;
      const link = links.get(reference.referenceID);
      if (!link) continue;
      const texts = new Map((link.passages || []).filter(passage => normalized(passage.exact))
        .map(passage => [normalized(passage.exact), normalized(notebookPassageBodyText(reference, passage.exact))]));
      const known = new Set(previous.get(reference.referenceID) || []);
      const ids = groups.get(reference.referenceID) || [];
      for (let start = index + 1; start < blocks.length; start++) {
        const next = blocks[start];
        if (hasReference(next)) break;
        if (!next.id) continue;
        const text = blockText(next);
        if (known.has(next.id)) {
          ids.push(next.id);
          const matching = [...texts].find(([exact, body]) => exact === text || body === text);
          texts.delete(matching?.[0] ?? texts.keys().next().value);
          continue;
        }
        if (!text) continue;
        // A formatted citation may span several adjacent blocks and nested list items.
        for (const [exact, body] of texts) {
          let end = start;
          let copiedText = text;
          while (copiedText !== exact && copiedText !== body &&
              (exact.startsWith(copiedText + " ") || body.startsWith(copiedText + " "))) {
            const following = blocks[end + 1];
            if (!following?.id || hasReference(following)) break;
            const followingText = blockText(following);
            if (!followingText) break;
            copiedText += " " + followingText;
            end++;
          }
          if (copiedText !== exact && copiedText !== body) continue;
          ids.push(...blocks.slice(start, end + 1).map(block => block.id));
          texts.delete(exact);
          start = end;
          break;
        }
      }
      if (ids.length) groups.set(reference.referenceID, [...new Set(ids)]);
    }
    visit(block.children);
  });
  visit(document?.document);
  return groups;
}

export function createNotebookPassageDisclosure(element, { getDocument, getEvidenceLinks, getReferenceTheme, getAnswerTitle, collapsedIDs, onChange }) {
  const document = element.ownerDocument;
  const scope = `notebook-passages-${++nextScope}`;
  const style = document.createElement("style");
  const collapsed = new Set(collapsedIDs);
  const animations = new Map();
  let groups = new Map(), disposed = false, scheduled = false;
  element.dataset.notebookPassages = scope;
  document.head.append(style);
  const blockSelector = id => `.bn-block-outer[data-id="${document.defaultView.CSS.escape(id)}"]`;
  const groupKey = reference => reference.dataset.referenceKind === "researchAnswer"
    ? answerGroupKey(reference.closest?.(".bn-block-outer")?.dataset.id) : reference.dataset.referenceId;
  const scopedRule = (ids, rule) => ids.length ? `${ids.map(id =>
    `[data-notebook-passages="${scope}"] ${blockSelector(id)}`).join(",")} { ${rule} }` : "";
  const paintVisibility = () => {
    const hidden = [...collapsed].flatMap(id => groups.get(id) || []).filter(id => !animations.has(id));
    // Keep folding outside the editor document so it cannot change saved text,
    // undo history, export content, or the editor's mutation observer.
    const rules = scopedRule(hidden, "display: none !important;") +
      scopedRule([...animations.keys()], "overflow: hidden; min-height: 0; pointer-events: none;");
    if (style.textContent !== rules) style.textContent = rules;
  };
  const animate = (ids, closing) => {
    const view = document.defaultView;
    const reduceMotion = view.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
    const blocks = reduceMotion ? [] : ids.flatMap(id => {
      const node = element.querySelector?.(blockSelector(id));
      if (!node?.animate) return [];
      const height = node.getBoundingClientRect().height;
      const appearance = height ? view.getComputedStyle(node) : null;
      return [{ id, node, start: { height: `${height}px`, opacity: appearance?.opacity ?? 0,
        transform: appearance?.transform ?? "translateY(-8px)" } }];
    });
    for (const id of ids) {
      animations.get(id)?.cancel();
      animations.delete(id);
    }
    for (const {id} of blocks) animations.set(id, null);
    paintVisibility();
    const transitions = blocks.map(block => ({
      ...block,
      end: closing
        ? { height: "0px", opacity: 0, transform: "translateY(-8px)" }
        : { height: `${block.node.getBoundingClientRect().height}px`, opacity: 1, transform: "none" }
    }));
    for (const {id, node, start, end} of transitions) {
      const animation = node.animate([start, end], { duration: 200, easing: "ease-in-out", fill: "both" });
      animations.set(id, animation);
      animation.onfinish = () => {
        if (animations.get(id) !== animation) return;
        animations.delete(id);
        paintVisibility();
        animation.cancel();
      };
    }
  };
  const paint = () => {
    paintVisibility();
    // The shared editor renders two controls for a passage. In web Notes,
    // the citation itself folds the copied text and the accessory opens its source.
    element.querySelectorAll("[data-notebook-passage-toggle]").forEach(source => {
      const reference = source.closest("[data-permitext-reference]");
      const header = reference.querySelector(".notebook-passage-source");
      const id = groupKey(reference);
      const isAnswer = reference.dataset.referenceKind === "researchAnswer";
      const liveTitle = isAnswer ? getAnswerTitle?.(reference) : null;
      const storedLabel = reference.dataset.referenceLabel || "Linked item";
      const label = liveTitle || (isAnswer && !reference.dataset.conversationId
        ? storedLabel.replace(/^(?:Research|Assistant):\s*/i, "") : storedLabel);
      if (isAnswer) {
        const title = reference.querySelector(".notebook-reference-title");
        if (title && title.textContent !== label) title.textContent = label;
      }
      const openTitle = isAnswer ? "Open conversation in Assistant" : "Open source in Reader";
      const content = isAnswer ? "answer" : "passage";
      const canFold = groups.has(id);
      source.hidden = !canFold;
      source.setAttribute("aria-label", `${openTitle}: ${label}`);
      source.title = openTitle;
      if (canFold) {
        const expanded = !collapsed.has(id);
        header.setAttribute("aria-expanded", String(expanded));
        header.setAttribute("aria-label", label);
        header.title = `${expanded ? "Collapse" : "Expand"} ${content}`;
      } else {
        header.removeAttribute("aria-expanded");
        header.setAttribute("aria-label", `Open ${label}`);
        header.title = openTitle;
      }
    });
  };
  const refresh = () => {
    if (disposed) return;
    const evidenceLinks = getEvidenceLinks();
    groups = evidenceLinks.length || element.querySelector?.('[data-reference-kind="researchAnswer"]')
      ? notebookPassageGroups(getDocument(), evidenceLinks, groups) : new Map();
    if (getReferenceTheme) {
      const links = new Map(evidenceLinks.map(link => [link.id, link]));
      element.querySelectorAll("[data-permitext-reference]").forEach(reference => {
        const theme = getReferenceTheme(reference, links.get(reference.dataset.referenceId));
        const previous = reference.dataset.referenceCodeTheme;
        if (theme === previous) return;
        if (previous) reference.classList.remove(`code-theme-${previous}`);
        if (theme) {
          reference.classList.add(`code-theme-${theme}`);
          reference.dataset.referenceCodeTheme = theme;
        } else {
          delete reference.dataset.referenceCodeTheme;
        }
      });
    }
    paint();
  };
  const observer = new document.defaultView.MutationObserver(() => {
    if (scheduled || disposed) return;
    scheduled = true;
    queueMicrotask(() => { scheduled = false; refresh(); });
  });
  observer.observe(element, { childList: true, subtree: true, characterData: true });
  refresh();
  return {
    refresh,
    toggle(reference) {
      if (disposed) return false;
      refresh();
      const id = groupKey(reference);
      const blocks = groups.get(id);
      if (!blocks) return false;
      if (collapsed.has(id)) collapsed.delete(id); else collapsed.add(id);
      animate(blocks, collapsed.has(id));
      paint();
      onChange?.(new Set(collapsed));
      return true;
    },
    destroy() {
      disposed = true;
      observer.disconnect();
      for (const animation of animations.values()) animation?.cancel();
      animations.clear();
      style.remove();
      delete element.dataset.notebookPassages;
    }
  };
}
