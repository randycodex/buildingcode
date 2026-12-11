import { createExtension, docToBlocks } from "@blocknote/core";
import { Plugin } from "@tiptap/pm/state";
import { Decoration, DecorationSet } from "@tiptap/pm/view";
import { notebookAnswerBodyBlocks } from "../public/notebook-passage-disclosure.js";

export function notebookAnswerCitationOwners(blocks) {
  const owners = new Map();
  function visit(siblings, inherited) {
    siblings.forEach((block, index) => {
      const reference = Array.isArray(block.content) && block.content.find(inline =>
        inline.type === "permitextReference" && inline.props?.referenceKind === "researchAnswer");
      if (reference?.props?.referenceID) {
        for (const body of notebookAnswerBodyBlocks(siblings, index)) owners.set(body.id, reference.props);
      }
      const owner = owners.get(block.id) ?? inherited;
      if (owner) owners.set(block.id, owner);
      visit(block.children ?? [], owner);
    });
  }
  visit(blocks);
  return owners;
}

function citationDecorations(doc) {
  if (!doc.textContent.includes("[S")) return DecorationSet.empty;
  const owners = notebookAnswerCitationOwners(docToBlocks(doc));
  const decorations = [];
  doc.descendants((node, position) => {
    if (node.type.name !== "blockContainer") return;
    const owner = owners.get(node.attrs.id);
    if (!owner) return;
    node.firstChild?.descendants((inline, offset) => {
      if (!inline.isText || inline.marks.some(mark => mark.type.name === "link")) return;
      for (const match of inline.text.matchAll(/`[^`\n]*`|\[(S[1-9]\d*)\]/g)) {
        const citationID = match[1];
        if (!citationID) continue;
        const start = position + 2 + offset + match.index;
        decorations.push(Decoration.inline(start, start + match[0].length, {
          nodeName: "a", role: "link", tabindex: "0",
          class: "notebook-answer-citation",
          "aria-label": `Open citation ${citationID}`,
          "data-permitext-reference": "true",
          "data-reference-kind": "researchCitation",
          "data-reference-id": owner.referenceID,
          "data-reference-label": match[0],
          "data-citation-id": citationID,
          ...(owner.conversationID ? { "data-conversation-id": owner.conversationID } : {})
        }));
      }
    });
  });
  return DecorationSet.create(doc, decorations);
}

export const notebookAnswerCitations = createExtension({
  key: "permitextNotebookAnswerCitations",
  prosemirrorPlugins: [new Plugin({
    state: {
      init: (_, state) => citationDecorations(state.doc),
      apply: (transaction, decorations) => transaction.docChanged ? citationDecorations(transaction.doc) : decorations
    },
    props: {
      decorations(state) { return this.getState(state); }
    }
  })]
});
