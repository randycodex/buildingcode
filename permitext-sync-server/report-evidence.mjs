import { ashraeCitation } from './public/ashrae-citation.js';
import { evidenceCommentsText } from "./public/evidence-comments.js";
import { reportCommentKey } from "./public/project-workflow.js";
import { createHash } from "node:crypto";
import { parseFragment } from "parse5";
import {codeFigureName} from './report-images.mjs';
import {loadCodeAssetManifest} from './code-asset-manifest.mjs';

function text(value, label, maximum = 1024, required = false) {
  const result = String(value ?? "").trim();
  if ((required && !result) || result.length > maximum) throw new Error(`Invalid ${label}.`);
  return result;
}

export function normalizeSavedExportSelections(items) {
  if (!Array.isArray(items) || !items.length || items.length > 50) {
    throw new Error("Select between 1 and 50 saved items to export.");
  }
  return items.map(item => {
    const notes = item?.notes ?? [];
    if (!Array.isArray(notes) || notes.length > 100) throw new Error("Select fewer notes for this export.");
    return {
      sectionID: text(item?.sectionID, "section ID", 256, true),
      codeVersion: text(item?.codeVersion, "code edition", 1024, true),
      blockID: text(item?.blockID, "paragraph ID", 256),
      notes: notes.map(note => ({
        blockID: text(note.blockID, "note paragraph ID", 256),
        label: text(note.label, "note label", 500),
        body: text(note.body, "note text", 20_000, true)
      }))
    };
  });
}

const attributes = node => Object.fromEntries((node.attrs || []).map(attr => [attr.name, attr.value]));
function figureText(node) {
  const name = codeFigureName(attributes(node).src || '');
  if (!name) throw Error('This source figure is unavailable. Reopen the source before exporting.');
  return `[Figure: ${name}]`;
}
function collectFigureReferences(node, figures) {
  if (node.tagName === 'img') {
    const {src, alt} = attributes(node);
    figures.push({name: codeFigureName(src || ''), text: figureText(node), caption: alt || ''});
    return;
  }
  for (const child of node.childNodes || []) collectFigureReferences(child, figures);
}
const inlineExportText = value => value.replace(/[ \t]+/g,' ').replace(/([a-zA-Z]) +(?=[⁰¹²³⁴⁵⁶⁷⁸⁹])/g,'$1').replace(/ +([),.;:!?])/g,'$1');
function findNode(node, id) {
  if (attributes(node).id === id) return node;
  for (const child of node.childNodes || []) {
    const found = findNode(child, id);
    if (found) return found;
  }
  return null;
}

// Preserve letter-footnote positions without changing source text or its hash.
// Numeric superscripts already have raised Unicode source text.
function sourceCellText(node) {
  const value=nodeText(node);
  if (node.tagName==='sup' || /vertical-align\s*:\s*super/i.test(attributes(node).style || '')) {
    const label=(node.childNodes || []).map(nodeText).join('').trim();
    const start=value.indexOf(label);
    return {text:value,ranges:label && !/^\d+$/.test(label) && start>=0 ? [[start,start+label.length]] : []};
  }
  let offset=0;const ranges=[];
  for (const child of node.childNodes || []) {
    const part=sourceCellText(child);
    ranges.push(...part.ranges.map(([a,b])=>[a+offset,b+offset]));offset+=part.text.length;
  }
  return {text:value,ranges};
}

function tableGrid(table, {withSpans = false} = {}) {
  const rows = [];
  const collect = node => {
    if (node !== table && node.tagName === "table") throw new Error("Nested tables are not supported by this text export.");
    if (node.tagName === "tr") rows.push(node);
    else (node.childNodes || []).forEach(collect);
  };
  collect(table);
  const grid = [];
  const spans = [];
  const superscripts = [];
  rows.forEach((row, rowIndex) => {
    grid[rowIndex] ||= [];
    let column = 0;
    for (const cell of row.childNodes || []) {
      if (!["td", "th"].includes(cell.tagName)) continue;
      while (grid[rowIndex][column] !== undefined) column++;
      const attrs = attributes(cell);
      const columnSpan = Number(attrs.colspan || 1);
      const rowSpan = Number(attrs.rowspan || 1);
      if (![columnSpan, rowSpan].every(value => Number.isInteger(value) && value >= 1 && value <= 100)) {
        throw new Error("This table layout is not supported by this text export.");
      }
      const value = inlineExportText((cell.childNodes || []).map(nodeText).join("").replace(/\s+/g, " ")).trim();
      if (withSpans) {
        const marked=sourceCellText({childNodes:cell.childNodes});
        const position=end=>inlineExportText(marked.text.slice(0,end).replace(/\s+/g,' ')).trimStart().length;
        const ranges=marked.ranges.map(([a,b])=>[position(a),position(b)]).filter(([a,b])=>b>a&&b<=value.length);
        if (ranges.length) superscripts.push({row:rowIndex,column,ranges});
      }
      if(rowSpan>1||columnSpan>1)spans.push({row:rowIndex,column,rowSpan,colSpan:columnSpan});
      for (let r = rowIndex; r < rowIndex + rowSpan; r++) {
        grid[r] ||= [];
        for (let c = column; c < column + columnSpan; c++) grid[r][c] = value;
      }
      column += columnSpan;
    }
  });
  // Repeat spanning headers/cells so each text row retains its column basis.
  const rowMap=new Map();
  const result=grid.map(row=>row.map(value=>value||'')).filter((row,index)=>{if(!row.some(Boolean))return false;rowMap.set(index,rowMap.size);return true;});
  return withSpans ? {rows:result,cellSpans:spans.filter(span=>rowMap.has(span.row)).map(span=>({...span,row:rowMap.get(span.row),
    rowSpan:Array.from({length:span.rowSpan},(_,i)=>span.row+i).filter(row=>rowMap.has(row)).length})),
    cellSuperscripts:superscripts.filter(cell=>rowMap.has(cell.row)).map(cell=>({...cell,row:rowMap.get(cell.row)}))} : result;
}

// Reader HTML may contain a separate sticky header copy. Omit it only when
// the actual body table repeats exactly the same opening rows.
function isRepeatedTableHeader(node) {
  if (!String(attributes(node).class || "").split(/\s+/).includes("xsl-table--header")) return false;
  const findTable = root => root?.tagName === "table" ? root : (root?.childNodes || []).map(findTable).find(Boolean);
  const header = findTable(node);
  const body = (node.parentNode?.childNodes || []).find(sibling => String(attributes(sibling).class || "").split(/\s+/).includes("xsl-table--body"));
  const actual = findTable(body);
  if (!header || !actual) return false;
  const rows = tableGrid(header), actualRows = tableGrid(actual);
  return rows.length > 0 && JSON.stringify(rows) === JSON.stringify(actualRows.slice(0, rows.length));
}

function tableText(table) { return tableGrid(table).map(row => row.join(" | ")).join("\n"); }
function tableHeaderRowCount(table, rows) {
  // The enacted HTML carries a separate sticky header with multi-row spans.
  const parent = table.parentNode;
  const header = (parent?.parentNode?.childNodes || []).find(node =>
    String(attributes(node).class || '').split(/\s+/).includes('xsl-table--header'));
  const findTable = node => node?.tagName === 'table' ? node : (node?.childNodes || []).map(findTable).find(Boolean);
  const headerTable = findTable(header);
  if (headerTable) {
    const headings = tableGrid(headerTable);
    if (JSON.stringify(headings) === JSON.stringify(rows.slice(0,headings.length))) return headings.length;
  }
  const head = (table.childNodes || []).find(node => node.tagName === 'thead');
  if (head) return tableGrid(head).length;
  const body = (table.childNodes || []).find(node => node.tagName === 'tbody') || table;
  let count = 0;
  for (const row of (body.childNodes || []).filter(node => node.tagName === 'tr')) {
    const cells = (row.childNodes || []).filter(node => ['td','th'].includes(node.tagName));
    if (!cells.length || !cells.every(node => node.tagName === 'th')) break;
    count++;
  }
  return count;
}

function collectTables(node, tables) {
  if (isRepeatedTableHeader(node)) return;
  if (node.tagName === "table") {
    const {rows,cellSpans,cellSuperscripts} = tableGrid(node,{withSpans:true});
    tables.push({ text: rows.map(row => row.join(" | ")).join("\n"), rows, headerRowCount: tableHeaderRowCount(node, rows), ...(cellSpans.length?{cellSpans}:{}),...(cellSuperscripts.length?{cellSuperscripts}:{}) });
    return;
  }
  for (const child of node.childNodes || []) collectTables(child, tables);
}

// Retain row/cell boundaries in a text export instead of concatenating table
// values into an ambiguous single sentence. Never use a Saved preview here.
function nodeText(node) {
  if (isRepeatedTableHeader(node)) return "";
  if (node.nodeName === "#text") {
    for(let parent=node.parentNode;parent;parent=parent.parentNode)if(parent.tagName==='pre')return node.value;
    return node.value.replace(/[\t\r\n\f ]+/g,' ');
  }
  if (["script", "style"].includes(node.tagName)) return "";
  if (node.tagName === "img") {
    return `\n${figureText(node)}\n`;
  }
  if (node.tagName === "table") return `\n${tableText(node)}\n`;
  const content = (node.childNodes || []).map(nodeText).join("");
  // Plain-text report snapshots otherwise discard the DOB page target.
  if (node.tagName === "a" && /^(?:Informative note · DOB page |Open .+ · NYC DOB pages |NYC Department of Buildings · PDF page |Official DOB figures · page )/.test(content)) {
    const {href} = attributes(node);
    if (/^https:\/\/www\.nyc\.gov\/assets\/buildings\/codes-pdf\/energy_code_2025\/2025nyc_ashrae\.pdf#page=[1-9]\d{0,2}$/.test(href)) {
      return content + " (" + href + ")";
    }
  }
  if (["td", "th"].includes(node.tagName)) return `${content.trim()} | `;
  if (["p", "div", "tr", "li", "table", "h1", "h2", "h3", "h4"].includes(node.tagName)) return `${content}\n`;
  if (node.tagName === "br") return "\n";
  if (node.tagName === "sup" || /vertical-align\s*:\s*super/i.test(attributes(node).style || '')) {
    const value=content.trim();
    return /^\d+$/.test(value) ? value.replace(/\d/g,digit=>'⁰¹²³⁴⁵⁶⁷⁸⁹'[Number(digit)]) : ` ${value}`;
  }
  return content;
}

function containsTable(node) {
  return node.tagName === "table" || (node.childNodes || []).some(containsTable);
}

function exportBlockText(block, node) {
  if (block.kind === "image" && !block.html) throw new Error('This source figure is unavailable. Reopen the source before exporting.');
  if (node) {
    return nodeText(node).replace(/[ \t]+/g, " ").replace(/ *\| *\n/g, "\n")
      .replace(/([a-zA-Z]) +(?=[⁰¹²³⁴⁵⁶⁷⁸⁹])/g,'$1').replace(/ +([),.;:!?])/g,'$1')
      .replace(/ *\n */g, "\n").replace(/\n{3,}/g, "\n\n").trim();
  }
  return String(block.plainText || block.text || "").trim();
}

// Parse each source block once and discard its tree before opening the next.
// The same selected node supplies its text, tables and figure references.
function selectedSourceContent(body, blockID, includeMedia) {
  const blocks = Array.isArray(body?.blocks) ? body.blocks : [];
  const texts = [], tables = [], figureReferences = [];
  let hasTables = false;
  for (const block of blocks) {
    const root = block.html ? parseFragment(block.html) : null;
    let node = root;
    if (blockID && String(block.id || block.tableID || block.imageID || "") !== blockID) {
      node = root && findNode(root, blockID);
      if (!node) continue;
    }
    if (!blockID || !texts.length) {
      const value = exportBlockText(block, node);
      if (value) texts.push(value);
    }
    if (node && includeMedia) {
      hasTables ||= containsTable(node);
      collectFigureReferences(node, figureReferences);
      collectTables(node, tables);
    }
    if (blockID && texts.length && !includeMedia) break;
  }
  if (!texts.length) throw new Error(blockID
    ? "The selected paragraph is no longer available. Reopen the source and select it again."
    : "The complete source text is unavailable. Reopen the source and try again.");
  return {passageText: texts.join("\n\n"), tables, figureReferences, hasTables};
}

export function savedExportSourceText(body, blockID = "") {
  const selected = selectedSourceContent(body, blockID, false);
  return ashraeCitation(body)?.text ?? selected.passageText;
}

function fullTextChunks(value, maximum = 45_000) {
  const chunks = [];
  let remaining = value;
  while (remaining.length > maximum) {
    const boundary = Math.max(remaining.lastIndexOf("\n", maximum), remaining.lastIndexOf(" ", maximum));
    if (boundary < 1) throw new Error("The source contains an unsupported oversized text block.");
    chunks.push(remaining.slice(0, boundary));
    remaining = remaining.slice(boundary).trimStart();
  }
  chunks.push(remaining);
  return chunks;
}

export async function prepareSavedEvidenceItems({ selections, resolveSource }) {
  const items = [];
  const sources = [];
  let characterCount = 0;
  for (const selection of normalizeSavedExportSelections(selections)) {
    const { section, body, source } = await resolveSource(selection);
    if (!section || !source || source.canonicalEdition !== selection.codeVersion) {
      throw new Error("The selected source does not match its saved code edition. Reopen the source and try again.");
    }
    const citation = ashraeCitation(section);
    const selected = selectedSourceContent(body, selection.blockID, !citation);
    const {passageText, hasTables, figureReferences, tables} = citation
      ? {passageText: citation.text, hasTables: false, figureReferences: [], tables: []}
      : selected;
    const selectionKind = !selection.blockID ? "section" : hasTables ? "table" : figureReferences.length ? "figure" : "passage";
    const codeEdition = section.codePrefix === "FC" && source.family === "enacted"
      ? source.editionLabel.replace("NYC Enacted Administrative Code", "2022 NYC Fire Code") : source.editionLabel;
    characterCount += passageText.length + selection.notes.reduce((total, note) => total + note.body.length, 0);
    if (characterCount > 1_000_000) throw new Error("This export is too large. Select fewer items and try again.");
    const sourceIndex = sources.length;
    sources.push({
      sectionID: String(section.id), blockID: selection.blockID,
      codeVersion: selection.codeVersion, codePrefix: section.codePrefix,
      codeEdition, categoryLabel: source.categoryLabel,
      sectionNumber: section.sectionNumber, title: section.title,
      hasTables, selectionKind,
      passageTextHash: createHash("sha256").update(passageText).digest("hex")
    });
    const chunks = fullTextChunks(passageText);
    const assets = figureReferences.length ? await loadCodeAssetManifest() : null;
    const figures = figureReferences.map(({name, text, caption}) => {
      const entry = assets.assets[name];
      if (!entry) throw Error('This code figure is unavailable in the published source assets.');
      return {text,url:`https://per.codes/code/assets/${encodeURIComponent(name)}?assetRevision=${assets.assetRevision}`,
        contentHash:entry.sha256,caption};
    });
    const sectionTitle = String(section.title || "Section");
    const titlePrefix = `${section.sectionNumber} `;
    const title = sectionTitle.startsWith(titlePrefix) ? sectionTitle.slice(titlePrefix.length) : sectionTitle;
    chunks.forEach((chunk, index) => items.push({
      id: `evidence-${sourceIndex}-${index}`, kind: "evidence",
      sectionID: String(section.id), sectionNumber: section.sectionNumber,
      codeBook: section.codePrefix, codeEdition,
      chapter: String(section.navigationChapterNumber || section.chapterNumber || "unknown"), selectionKind,
      title: `${title}${selection.blockID ? ` · Selected ${selectionKind}` : ""}${chunks.length > 1 ? ` · Part ${index + 1} of ${chunks.length}` : ""}`,
      passageText: chunk, tables: tables.filter(table => chunk.includes(table.text)), passageTextHash: createHash("sha256").update(chunk).digest("hex"),
      ...(figures.length ? {figures:figures.filter(figure=>chunk.includes(figure.text))} : {}),
      sourceLibraryVersion: selection.codeVersion
    }));
    const notes = new Set();
    selection.notes.forEach((note, index) => {
      const key = JSON.stringify([note.blockID, note.body]);
      if (notes.has(key)) return;
      notes.add(key);
      items.push({ id: `note-label-${sourceIndex}-${index}`, kind: "heading",
        reportCommentKey: reportCommentKey(note), presentationRole: "comment", text: `Your comment · ${section.codePrefix} § ${section.sectionNumber}${!citation && note.label ? ` · ${note.label}` : ""}` });
      items.push({ id: `note-${sourceIndex}-${index}`, kind: "paragraph", reportCommentKey: reportCommentKey(note), text: evidenceCommentsText(note.body) });
    });
  }
  return { items, sources };
}

// Stable source identities preserve existing whole-section draft references.
// A saved paragraph has its own identity and never expands into its section.
export function reportSavedSourceID(record) {
  const blockID = record.scope === "section" ? "" : String(record.blockID || "").trim();
  return blockID ? `${record.sectionID}-passage-${createHash("sha256").update(blockID).digest("hex").slice(0, 16)}` : String(record.sectionID);
}

export function reportSavedSelection(record, annotations = [], savedItems = []) {
  const blockID = record.scope === "section" ? "" : String(record.blockID || "").trim();
  const sameSource = candidate => !candidate.deletedAt &&
    String(candidate.sectionID) === String(record.sectionID) && candidate.codeVersion === record.codeVersion;
  const matching = annotations.filter(note => sameSource(note) &&
    (!blockID || String(note.blockID || "").trim() === blockID));
  const notes = matching.filter(note => String(note.noteBody || "").trim()).map(note => ({
    blockID: String(note.blockID || "").trim(), label: note.blockID ? "Passage comment" : "Section comment", body: note.noteBody
  }));
  // A current empty/deleted annotation is authoritative over legacy Saved text.
  const annotationTargets = new Set(annotations.filter(note =>
    String(note.sectionID) === String(record.sectionID) && note.codeVersion === record.codeVersion && note.noteBody !== undefined
  ).map(note => String(note.blockID || "").trim()));
  savedItems.filter(item => sameSource(item) && (!blockID || String(item.blockID || "").trim() === blockID)).forEach(item => {
    const noteBlockID = String(item.blockID || "").trim();
    if (!annotationTargets.has(noteBlockID) && String(item.noteBody || "").trim()) notes.push({
      blockID: noteBlockID, label: noteBlockID ? "Passage comment" : "Section comment", body: item.noteBody
    });
  });
  return { sectionID: String(record.sectionID), codeVersion: record.codeVersion, blockID, notes };
}
