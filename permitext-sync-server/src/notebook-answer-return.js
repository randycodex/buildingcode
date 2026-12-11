import { createExtension } from "@blocknote/core";
import { Plugin, TextSelection } from "@tiptap/pm/state";
import { notebookAnswerBodyBlocks } from "../public/notebook-passage-disclosure.js";

export const notebookAnswerReturn = createExtension(({ editor }) => {
  function insertAfterAnswer(view, event) {
    const { selection } = view.state;
    if (!view.editable || view.composing || event.isComposing || !event.cancelable || event.defaultPrevented ||
        !(selection instanceof TextSelection) || !selection.empty) return false;
    const { $from } = selection;
    if ($from.parent.type.name !== "paragraph" || $from.parentOffset !== $from.parent.content.size) return false;

    const heading = editor.getTextCursorPosition().block;
    if (heading.content.length !== 1 || heading.content[0].props?.referenceKind !== "researchAnswer") return false;
    const siblings = editor.getParentBlock(heading)?.children ?? editor.document;
    const headingIndex = siblings.findIndex(block => block.id === heading.id);
    const lastAnswerBlock = notebookAnswerBodyBlocks(siblings, headingIndex).at(-1);
    if (!lastAnswerBlock) return false;

    // A folded answer is still in the document, immediately before the new paragraph.
    editor.transact(() => {
      const [paragraph] = editor.insertBlocks([{ type: "paragraph", content: [] }], lastAnswerBlock, "after");
      editor.setTextCursorPosition(paragraph, "start");
    });
    event.preventDefault();
    return true;
  }

  return {
    key: "permitextNotebookAnswerReturn",
    prosemirrorPlugins: [new Plugin({
      props: {
        handleDOMEvents: {
          keydown: (view, event) => event.key === "Enter" && !event.shiftKey &&
            !event.ctrlKey && !event.altKey && !event.metaKey && insertAfterAnswer(view, event),
          beforeinput: (view, event) => event.inputType === "insertParagraph" && insertAfterAnswer(view, event)
        }
      }
    })]
  };
});
