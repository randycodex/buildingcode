import { researchAnswerBlocks } from "./research-answer-blocks.js?v=1";
import { researchInlineRuns } from "./research-inline-format.js?v=1";
import { notebookAnswerBodyBlocks } from "./notebook-passage-disclosure.js?v=9";

const textRun = (text, styles = {}) => ({ type: "text", text, styles });
const defaultProps = { backgroundColor: "default", textColor: "default", textAlignment: "left" };
const noteBlock = (type, content, props = {}, children = []) =>
  ({ type, content, props: { ...defaultProps, ...props }, children });

function inlineContent(value, emphasis = {}) {
  return researchInlineRuns(value).flatMap(({ text, bold, italic, code }) => {
    const styles = { ...emphasis, ...(bold ? { bold: true } : {}), ...(italic ? { italic: true } : {}) };
    // Keep the notation for inline code, which the Notes schema doesn't store as a mark.
    if (code) return [textRun("`" + text + "`", styles)];
    return [textRun(text, styles)];
  });
}

function tableCells(value) {
  return value.trim().replace(/^\||(?<!\\)\|$/g, "").split(/(?<!\\)\|/).map(cell => cell.trim().replace(/\\\|/g, "|"));
}

function tableBlock(lines) {
  if (lines.length < 3 || !lines.every(line => line.includes("|"))) return null;
  const [header, separator, ...rows] = lines.map(tableCells);
  if (header.length < 2 || header.length > 100 || separator.length !== header.length ||
      !separator.every(cell => /^:?-{3,}:?$/.test(cell)) || rows.some(row => row.length !== header.length) ||
      rows.length >= 500) return null;
  return noteBlock("table", {
    type: "tableContent",
    columnWidths: header.map(() => null),
    headerRows: 1,
    rows: [header, ...rows].map(row => ({ cells: row.map(cell => ({
      type: "tableCell",
      props: { ...defaultProps, colspan: 1, rowspan: 1 },
      content: inlineContent(cell)
    })) }))
  });
}

function paragraphBlocks(value) {
  const lines = value.split("\n");
  if (lines.length === 1) {
    const heading = /^\s*(#{1,6})\s+(\S.*)$/.exec(value);
    if (heading) return [noteBlock("heading", inlineContent(heading[2]), { level: heading[1].length, isToggleable: false })];
  }
  const table = tableBlock(lines);
  if (table) return [table];
  if (lines.every(line => /^\s*>\s/.test(line))) {
    return [noteBlock("paragraph", inlineContent(lines.map(line => line.replace(/^\s*>\s?/, "")).join("\n"), { italic: true }))];
  }
  return [noteBlock("paragraph", inlineContent(value))];
}

function formattedBlocks(blocks, depth = 0) {
  return blocks.flatMap(block => {
    if (block.type === "paragraph") return paragraphBlocks(block.text);
    const type = block.ordered ? "numberedListItem" : "bulletListItem";
    const repeated = block.ordered && block.items.every(item => item.number === block.items[0].number);
    return block.items.flatMap((item, index) => {
      const [{ text }, ...following] = item.blocks;
      const number = repeated ? block.items[0].number + index : item.number;
      const props = block.ordered && number >= 1 && number <= 100_000 ? { start: number } : {};
      // Notes accepts eight levels of nesting. A deeper list continues at that level.
      const nested = formattedBlocks(following, Math.min(depth + 1, 8));
      const row = noteBlock(type, inlineContent(text), props, depth < 8 ? nested : []);
      return depth < 8 ? [row] : [row, ...nested];
    });
  });
}

function numberBlocks(blocks, id) {
  return blocks.map((block, index) => {
    const blockID = `${id}:${index}:formatted`;
    return { ...block, id: blockID, children: numberBlocks(block.children, blockID) };
  });
}

const blockCount = blocks => blocks.reduce((count, block) => count + 1 + blockCount(block.children ?? []), 0);

export function notebookAnswerTextBlocks(text, headingID) {
  const blocks = formattedBlocks(researchAnswerBlocks(text));
  const fitting = blockCount(blocks) < 500 ? blocks
    : text.split(/\r?\n\s*\r?\n/).filter(part => part.trim()).map(part => noteBlock("paragraph", [textRun(part)]));
  return numberBlocks(fitting, headingID);
}

export function formatSavedNotebookAnswers(document) {
  const blocks = document?.document;
  if (!Array.isArray(blocks) || !blocks.some(block => block.id?.startsWith("assistant-answer-"))) return document;
  let available = 500 - blockCount(blocks);
  const replacements = new Map();
  blocks.forEach((heading, index) => {
    if (!Array.isArray(heading.content) || !heading.content.some(node =>
      node.type === "permitextReference" && node.props?.referenceKind === "researchAnswer")) return;
    for (const block of notebookAnswerBodyBlocks(blocks, index)) {
      const suffix = block.id.slice(heading.id.length + 1);
      if (!/^\d+$/.test(suffix) || block.type !== "paragraph" || block.children?.length || block.content?.length !== 1) continue;
      const [inline] = block.content;
      const { backgroundColor = "default", textColor = "default", textAlignment = "left", lineSpacing = "normal" } = block.props ?? {};
      if (inline.type !== "text" || Object.keys(inline.styles ?? {}).length || backgroundColor !== "default" ||
          textColor !== "default" || textAlignment !== "left" || lineSpacing !== "normal") continue;
      const formatted = formattedBlocks(researchAnswerBlocks(inline.text));
      const needsFormatting = formatted.some(part => part.type !== "paragraph" ||
        part.content.some(run => Object.keys(run.styles).length));
      const extra = blockCount(formatted) - 1;
      if (!needsFormatting || extra > available) continue;
      available -= extra;
      replacements.set(block, numberBlocks(formatted, block.id));
    }
  });
  return replacements.size
    ? { ...document, document: blocks.flatMap(block => replacements.get(block) ?? [block]) } : document;
}
