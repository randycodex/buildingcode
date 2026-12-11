import { evidenceCommentBlocks } from "./evidence-comments.js?v=6";

const normalized = text => String(text || "").replace(/\s+/g, " ").trim();

export function notebookPassageBodyText(reference, exact) {
  const text = String(exact || "").trim();
  if (reference?.referenceKind !== "selectedPassage") return text;
  // The citation renders the portion after its metadata as the visible title.
  const parts = String(reference.label || "").split(/\s+·\s+/);
  const title = parts.pop();
  if (!title || !parts.some(part => /^§\s/.test(part))) return text;
  const lines = text.split(/\r?\n/);
  if (normalized(lines[0]) !== normalized(title)) return text;
  return lines.slice(1).join("\n").replace(/^(?:[ \t]*\n)+/, "");
}

function omitCopiedPassageTitle(block, precedingCitation, links) {
  const citation = precedingCitation?.content;
  if (precedingCitation?.type !== "paragraph" || citation?.length !== 1 ||
      citation[0].type !== "permitextReference" || citation[0].props?.referenceKind !== "selectedPassage") return block;
  const reference = citation[0].props;
  const link = links.get(reference.referenceID);
  const content = block.content;
  if (link?.passages?.length !== 1 || block.type !== "paragraph" || block.children?.length ||
      content?.length !== 1 || content[0].type !== "text" || Object.keys(content[0].styles || {}).length) return block;
  const exact = String(link.passages[0].exact || "").trim();
  // Only rewrite the unedited plain copy immediately following its citation.
  if (content[0].text !== exact) return block;
  const body = notebookPassageBodyText(reference, exact);
  return body === exact ? block : { ...block, content: body ? [{ ...content[0], text: body }] : [] };
}

export function notebookReferenceBlocks(reference, passages = [], comments = [], sourceBlocks = null) {
  // The answer body carries its heading ID so the editor can fold just this capture.
  const answerBodyID = reference.referenceKind === "researchAnswer" && sourceBlocks?.[0]?.id;
  const answerHeading = typeof answerBodyID === "string" && /^(assistant-answer-[\w-]+):0(?::formatted)?$/.exec(answerBodyID);
  return [
    { ...(answerHeading ? {id:answerHeading[1]} : {}), type: "paragraph",
      content: [{ type: "permitextReference", props: { ...reference } }] },
    ...(sourceBlocks || (Array.isArray(passages) ? passages : []).flatMap(passage => {
      const text = String(passage?.exact || "").trim();
      return text ? [{ type: "paragraph", content: [{ type: "text", text, styles: {} }] }] : [];
    })),
    ...evidenceCommentBlocks(comments)
  ];
}

// Restore only snapshots belonging to selected-passage references in this Note.
// A per-link marker lets later edits/removals to the copied text remain edits.
export function restoreNotebookPassageText(document, evidenceLinks = []) {
  const links = Array.isArray(evidenceLinks) ? evidenceLinks : [];
  if (!Array.isArray(document?.document) || !links.length) return { document, evidenceLinks: links, changed: false };
  const byID = new Map(links.map(link => [link.id, link]));
  const included = new Set();
  const inlineText = content => (Array.isArray(content) ? content : []).map(node =>
    node.type === "text" ? node.text : node.type === "link" ? inlineText(node.content) : "").join("");
  const hasReference = block => (Array.isArray(block.content) ? block.content : []).some(node => node.type === "permitextReference") ||
    (block.children || []).some(hasReference);
  const blockText = block => [inlineText(block.content), ...(block.children || []).map(blockText)].join("\n");
  let textChanged = false;
  const restoreBlocks = blocks => blocks.flatMap((original, index) => {
    const block = omitCopiedPassageTitle(original, blocks[index - 1], byID);
    if (block !== original) textChanged = true;
    const additions = [];
    for (const node of Array.isArray(block.content) ? block.content : []) {
      const reference = node.props;
      if (node.type !== "permitextReference" || reference?.referenceKind !== "selectedPassage") continue;
      const link = byID.get(reference.referenceID);
      if (!link || link.noteTextVersion === 1 || included.has(link.id)) continue;
      const passages = (Array.isArray(link.passages) ? link.passages : []).filter(passage => String(passage?.exact || "").trim());
      if (!passages.length) continue;
      // Recent Notes may already contain the text, from before the marker was
      // introduced. Recognize nearby copied text without adding it twice.
      const nearby = [blockText(block)];
      for (const next of blocks.slice(index + 1)) {
        if (hasReference(next)) break;
        nearby.push(blockText(next));
      }
      const existing = normalized(nearby.join("\n"));
      const missing = passages.flatMap(({exact}) => {
        const body = notebookPassageBodyText(reference, exact);
        return body && !existing.includes(normalized(exact)) && !existing.includes(normalized(body))
          ? [{exact:body}] : [];
      });
      additions.push(...notebookReferenceBlocks(reference, missing).slice(1));
      included.add(link.id);
      if (missing.length) textChanged = true;
    }
    const next = block.children?.length ? { ...block, children: restoreBlocks(block.children) } : block;
    return [next, ...additions];
  });
  const blocks = restoreBlocks(document.document);
  if (!included.size && !textChanged) return { document, evidenceLinks: links, changed: false };
  return {
    document: textChanged ? { ...document, document: blocks } : document,
    evidenceLinks: links.map(link => included.has(link.id) ? { ...link, noteTextVersion: 1 } : link),
    changed: true
  };
}
