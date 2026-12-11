import { notebookHighlightColor } from "../public/notebook-styles.js";

export const notebookSchemaName = "permitext-notebook-card";
export const notebookSchemaVersion = 2;
export const notebookDocumentFormat = "blocknote-json";

export const notebookTableMinColumnWidth = 32;
export const notebookTableMinRowHeight = 24;
export const notebookTableMaxSize = 4000;

export function isNotebookTableRowHeight(height) {
  return Number.isInteger(height) && height >= notebookTableMinRowHeight && height <= notebookTableMaxSize;
}

export const notebookReferenceKinds = Object.freeze([
  "canonicalSection",
  "selectedPassage",
  "researchAnswer",
  "notebookCard",
  "attachment"
]);

export const notebookBlockTypes = Object.freeze([
  "paragraph",
  "heading",
  "bulletListItem",
  "numberedListItem",
  "image",
  "table"
]);

export function emptyBlockNoteContent() {
  return [{ type: "paragraph", content: [] }];
}

export function emptyNotebookDocument() {
  return {
    schema: notebookSchemaName,
    schemaVersion: notebookSchemaVersion,
    format: notebookDocumentFormat,
    document: emptyBlockNoteContent()
  };
}

function tiptapMarksToBlockNoteStyles(marks) {
  const styles = {};
  (Array.isArray(marks) ? marks : []).forEach((mark) => {
    if (["bold", "italic", "underline", "strike", "superscript"].includes(mark?.type)) {
      styles[mark.type] = true;
    }
    if (mark?.type === "backgroundColor" && mark.attrs?.stringValue && mark.attrs.stringValue !== "default") {
      styles.backgroundColor = notebookHighlightColor(mark.attrs.stringValue);
    }
  });
  return styles;
}

function tiptapInlineToBlockNote(node) {
  if (node?.type === "text" && typeof node.text === "string") {
    return {
      type: "text",
      text: node.text,
      styles: tiptapMarksToBlockNoteStyles(node.marks)
    };
  }
  if (node?.type === "permitextReference") {
    return {
      type: "permitextReference",
      props: {
        referenceKind: String(node.attrs?.referenceKind || ""),
        ...(node.attrs?.conversationID ? { conversationID: String(node.attrs.conversationID) } : {}),
        referenceID: String(node.attrs?.referenceID || ""),
        label: String(node.attrs?.label || "Linked Per Codes item")
      }
    };
  }
  return null;
}

export function tiptapDocumentToBlockNote(document) {
  const content = Array.isArray(document?.content) ? document.content : [];
  const blocks = content
    .filter((node) => node?.type === "paragraph")
    .map((paragraph) => ({
      type: "paragraph",
      content: (Array.isArray(paragraph.content) ? paragraph.content : [])
        .map(tiptapInlineToBlockNote)
        .filter(Boolean)
    }));
  return blocks.length ? blocks : emptyBlockNoteContent();
}

export function blockNoteBlocksFromNotebookDocument(input) {
  if (Array.isArray(input)) return input.length ? input : emptyBlockNoteContent();
  if (
    input?.schema === notebookSchemaName &&
    input?.schemaVersion === notebookSchemaVersion &&
    input?.format === notebookDocumentFormat &&
    Array.isArray(input.document)
  ) {
    return input.document.length ? input.document : emptyBlockNoteContent();
  }
  if (
    input?.schema === notebookSchemaName &&
    input?.schemaVersion === 1 &&
    input?.format === "tiptap-json"
  ) {
    return tiptapDocumentToBlockNote(input.document);
  }
  if (input?.schemaVersion === 0 && typeof input.plainText === "string") {
    return plainTextToBlockNote(input.plainText);
  }
  return emptyBlockNoteContent();
}

export function plainTextToBlockNote(value) {
  const blocks = String(value || "")
    .split(/\n{2,}/)
    .map((paragraph) => paragraph.replace(/\s*\n\s*/g, " ").trim())
    .filter(Boolean)
    .map((paragraph) => ({
      type: "paragraph",
      content: [{ type: "text", text: paragraph, styles: {} }]
    }));
  return blocks.length ? blocks : emptyBlockNoteContent();
}
