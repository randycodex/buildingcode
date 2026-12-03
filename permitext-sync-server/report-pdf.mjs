import PDFDocument from "pdfkit";
import {captureReportEditLayout} from './report-edit-layout.mjs';
import {letterDocumentLayout as documentLayout, reportDocumentLayout} from './public/document-layout.js';
import { notebookTableDisplayData, tableDisplayCells } from './public/notebook-content.js';
import { notebookTextColor } from './public/notebook-styles.js';
import {researchAnswerURL} from './public/research-answer-links.js';

// Source indentation is presentation whitespace, never a printed control glyph.
const printableNoteText = value => String(value || '').replace(/\r\n?/g, '\n')
  .replace(/[\t\v\f\u00a0\u2007\u202f]+/g, ' ').replace(/[\u0000-\u0008\u000e-\u001f\u007f]/g, '')
  .replace(/ {2,}/g, ' ');

function noteRuns(content) {
  return (Array.isArray(content) ? content : []).flatMap(node => node.type === 'link'
    ? noteRuns(node.content).map(run => ({...run, href:node.href}))
    : node.type === 'permitextReference' && node.props?.referenceKind === 'researchAnswer' && researchAnswerURL(node.props.referenceID)
      ? [{text:printableNoteText(node.props.label),href:researchAnswerURL(node.props.referenceID)},
        {text:`\nOpen saved Research answer: ${researchAnswerURL(node.props.referenceID)}`,href:researchAnswerURL(node.props.referenceID)}]
    : [{text:printableNoteText(node.type === 'permitextReference' ? node.props.label : node.text),
      ...node.styles, ...(node.styles?.backgroundColor === 'yellow' ? {highlight:true} : {})}]);
}

function drawReportImage(document, url, caption, material) {
  const image = material.get(url);
  if (!image?.body) throw Error('A Report image is unavailable. Check its URL or upload the image before exporting.');
  const source = document.openImage(image.body);
  const left = document.page.margins.left, width = document.page.width-left-document.page.margins.right;
  const scale = Math.min(width/source.width,430/source.height,1), height=source.height*scale;
  ensureVerticalSpace(document,height+25);
  const top = document.y;
  document.image(source,left,top,{width:source.width*scale});
  document.y = top+height+8;document.x=left;
  if (caption) drawReportRichText(document,[{text:printableNoteText(caption)}],{size:9});
}

function drawNotebookContent(document, notebookDocument, material) {
  const left = document.page.margins.left, width = document.page.width - left - document.page.margins.right;
  const draw = (block, depth = 0, number = 1) => {
    document.x = left;
    if (block.type === 'image' && block.props?.url) {
      drawReportImage(document,block.props.url,block.props.caption,material);
    } else if (block.type === 'table') {
      const table = notebookTableDisplayData(block.content, {preserveInlineContent:true,preserveCellSpans:true});
      table.rows = table.rows.map(row => row.map(noteRuns));
      drawReportTableOnce(document, table, left, width, {headerBold:true, published:false});
      document.x = left; document.moveDown(0.7);
    } else {
      const size=block.type === 'heading' ? documentLayout.headingSizes[block.props?.level || 1] : documentLayout.bodySize;
      drawReportRichText(document, noteRuns(block.content), {size,
        ...(block.props?.lineSpacing ? {lineHeight:size*Number(block.props.lineSpacing)} : {}),
        bold:block.type === 'heading', indent:Math.min(depth * 12, 60),
        prefix:block.type === 'bulletListItem' ? '• ' : block.type === 'numberedListItem' ? `${number}. ` : ''});
    }
    drawBlocks(block.children || [], depth + 1);
  };
  const drawBlocks = (blocks, depth = 0) => {
    let number = 0;
    for (const block of blocks) {
      number = block.type === 'numberedListItem' ? block.props?.start || number + 1 : 0;
      draw(block, depth, number);
    }
  };
  drawBlocks(notebookDocument.document);
  document.x = left;
}
import { fileURLToPath } from "node:url";
import { reportEvidenceDisplayText, reportCodeBasisLines, reportEvidenceEdition, reportFactPresentation, reportItemPreview, reportCalculationPresentation, reportSectionURL } from "./report-presentation.mjs";
import { reportBlockRuns, reportRunsLines } from "./public/report-rich-text.js";
import { sourceFormattingRuns, sourceTextStyles } from "./public/report-source-formatting.js";

const colors = Object.freeze({
  ink: "#171717",
  muted: "#626262",
  rule: "#d8d3cd",
  accent: "#a65318",
  paper: "#ffffff"
});

function reportDate(value) {
  const date = new Date(value);
  if (!Number.isFinite(date.getTime())) return "";
  return new Intl.DateTimeFormat("en-US", {
    year: "numeric",
    month: "long",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
    timeZoneName: "short",
    timeZone: "UTC"
  }).format(date);
}

function stringList(value) {
  return (Array.isArray(value) ? value : [])
    .map((item) => String(item || "").trim())
    .filter(Boolean);
}

function reportPresentation(manifest) {
  const accent = String(manifest.presentation?.branding?.accentColorHex || "").trim().toLowerCase();
  return {
    accent: /^#[0-9a-f]{6}$/.test(accent) ? accent : colors.accent,
    coverLabel: manifest.presentation?.template?.coverLabel || "per codes Project Report",
    displayName: manifest.presentation?.branding?.displayName || "per codes",
    website: manifest.presentation?.branding?.website || "",
    footerText: manifest.presentation?.branding?.footerText || ""
  };
}

function ensureVerticalSpace(document, height = 72) {
  if (document.y + height <= document.page.height - document.page.margins.bottom) return;
  document.addPage();
}

function reserveHeading(document, title, body = "", { size = 9, gap = 4, bodySize = 9.5, nextSpaceBefore = 0 } = {}) {
  const width = document.page.width - document.page.margins.left - document.page.margins.right;
  document.font("Report-Bold").fontSize(size);
  const heading = document.heightOfString(title, { width, paragraphGap: gap });
  document.font("Report-Regular").fontSize(bodySize);
  const firstParagraph = String(body || "").split(/\n\s*\n/)[0];
  const first = document.heightOfString(firstParagraph || "Text", { width, lineGap: 2 });
  ensureVerticalSpace(document, heading + gap + nextSpaceBefore + Math.min(80, Math.max(55, first)));
}

function drawTextSection(document, title, body, runs) {
  if (!String(body || "").trim()) return;
  reserveHeading(document, title, body);
  document.fillColor(colors.ink).font("Report-Bold").fontSize(9).text(title, { paragraphGap: 4 });
  if (runs) drawReportRichText(document, runs, {size:9.5,paragraphGap:8});
  else document.font("Report-Regular").fontSize(9.5).text(body, { lineGap: 2, paragraphGap: 8 });
}

function drawCalculation(document, item, startX, width) {
  const calculation = reportCalculationPresentation(item);
  document.fillColor(colors.ink).font('Report-Bold').fontSize(12).text(item.title, {paragraphGap: 8});
  if (!calculation) {
    document.font('Report-Regular').fontSize(9.5).text(printableNoteText(item.plainText || ''), {width});
    return;
  }
  document.font('Report-Regular').fontSize(8.5).fillColor(colors.muted).text('Occupant load', {paragraphGap: 3});
  document.font('Report-Bold').fontSize(17).fillColor(colors.ink).text(calculation.result, {paragraphGap: 6});
  document.font('Report-Regular').fontSize(9.5).text(calculation.equation, {width, paragraphGap: 14});
  const labelWidth = 126, gap = 16, valueWidth = width - labelWidth - gap;
  for (const row of calculation.rows) {
    document.font('Report-Regular').fontSize(9.5);
    const height = Math.max(document.heightOfString(row.label, {width: labelWidth, lineGap: 2}),
      document.heightOfString(row.value, {width: valueWidth, lineGap: 2}));
    ensureVerticalSpace(document, height + 8);
    const top = document.y;
    document.fillColor(colors.muted).text(row.label, startX, top, {width: labelWidth, lineGap: 2});
    document.fillColor(colors.ink).text(row.value, startX + labelWidth + gap, top, {width: valueWidth, lineGap: 2});
    document.x = startX; document.y = top + height + 8;
  }
  document.moveDown(0.5);
  drawTextSection(document, 'Table row and footnotes', calculation.basis);
  drawTextSection(document, 'Source', calculation.source);
  ensureVerticalSpace(document, 38);
  document.font('Report-Regular').fontSize(8.5).fillColor(colors.muted).text(calculation.review, {width, lineGap: 2});
}

function drawList(document, title, values) {
  const items = stringList(values);
  if (!items.length) return;
  reserveHeading(document, title.toUpperCase(), items[0], { size: 8.5 });
  document
    .fillColor(colors.ink)
    .font("Report-Bold")
    .fontSize(8.5)
    .text(title.toUpperCase(), { characterSpacing: 0.6 });
  document.moveDown(0.35);
  items.forEach((item) => {
    document
      .fillColor(colors.ink)
      .font("Report-Regular")
      .fontSize(9.5)
      .text(`- ${item}`, { indent: 8, paragraphGap: 4 });
  });
  document.moveDown(0.25);
}

export function drawReportTable(document, table, startX, contentWidth) {
  if (!table.rows?.length) return;
  if (!document._reportTables) registerReportFonts(document);
  drawFormattedSourceTable(document,table,[],startX,contentWidth);
}

function reportSourceTitle(item) {
  const number = item.sectionNumber.startsWith(item.codeBook + " ")
    ? item.sectionNumber : [item.codeBook, item.sectionNumber].join(" ");
  const title = item.title.startsWith(number + ':')
    ? item.title.slice(number.length + 1).trim() : item.title;
  return `${number}: ${title}`;
}

function drawEvidenceTitle(document, item) {
  drawReportRichText(document, [{text:reportSourceTitle(item),href:reportSectionURL(item.sectionID)}],
    {size:12,bold:true,paragraphGap:5});
  const scope = {section:'Whole section',table:'Table',passage:'Passage',figure:'Figure'}[item.selectionKind];
  document.font('Report-Regular').fontSize(9).fillColor(colors.muted)
    .text([`Edition: ${reportEvidenceEdition(item)}`,scope].filter(Boolean).join(' · '),{paragraphGap:8});
}

function drawSourceItem(document, item, projectMaterialBySourceID, presentation, showClassification = true) {
  const width = document.page.width - document.page.margins.left - document.page.margins.right;
  document.font("Report-Bold").fontSize(12);
  const sourceTitle = item.reportTitle || item.title || (item.kind === "researchAnswer" && item.question?.length > 96
    ? `${item.question.slice(0, 95).trimEnd()}…` : item.question) || "Project content";
  const titleHeight = document.heightOfString(sourceTitle, { width, paragraphGap: 7 });
  document.font("Report-Regular").fontSize(9.5);
  const calculationHeight = item.kind === "calculation" || item.kind === "notebookCard" && item.cardType === "calculation"
    ? document.heightOfString(item.plainText || "", { width, lineGap: 2, paragraphGap: 8 }) + titleHeight + 55 : 0;
  const pageSpace = document.page.height - document.page.margins.top - document.page.margins.bottom;
  ensureVerticalSpace(document, calculationHeight && calculationHeight < pageSpace ? calculationHeight : Math.max(105, titleHeight + 65));
  const startX = document.x;
  const contentWidth = document.page.width - document.page.margins.left - document.page.margins.right;

  const formatted = annotatedSourceParts(item);
  if (hasSourceMarks(formatted)) {
    const question = formatted.find(part=>part.label === 'Question');
    const questionIsTitle = sourceTitle === item.question;
    if (item.kind === 'evidence') drawEvidenceTitle(document, item);
    else drawReportRichText(document,questionIsTitle && question ? question.runs : [{text:sourceTitle}],{size:12,bold:true,paragraphGap:7});
    for (const part of formatted) {
      if (part === question && questionIsTitle) continue;
      if (part.kind === 'image') {
        drawReportImage(document,part.url,part.caption,projectMaterialBySourceID);
      } else if (part.kind === 'table') {
        drawFormattedSourceTable(document,part,item.sourceFormatting,startX,contentWidth);
        document.moveDown(0.7);
      } else {
        if (part.label) {
          reserveHeading(document, part.label, part.text);
          document.fillColor(colors.ink).font('Report-Bold').fontSize(9).text(part.label,{paragraphGap:4});
        }
        drawReportRichText(document,part.runs,{size:9.5,paragraphGap:8});
      }
    }
  } else if (item.kind === "evidence") {
    drawEvidenceTitle(document, item);
    document.font("Report-Regular").fontSize(9.5).fillColor(colors.ink);
    for (const part of reportItemPreview(item)) {
      if (part.kind === 'image') drawReportImage(document,part.url,part.caption,projectMaterialBySourceID);
      else if (part.kind === 'table') {
        ensureVerticalSpace(document,90);document.font('Report-Regular').fontSize(8);
        drawReportTable(document,part,startX,contentWidth);
        document.x=startX;document.moveDown(0.7);
      } else document.font('Report-Regular').fontSize(9.5).text(part.text,{width:contentWidth,lineGap:2,paragraphGap:8});
    }
  } else if (item.kind === 'calculation') {
    drawCalculation(document, item, startX, contentWidth);
  } else if (item.kind === "notebookCard") {
    document
      .fillColor(colors.ink)
      .font("Report-Bold")
      .fontSize(12)
      .text(item.title, { paragraphGap: 7 });
    if (item.document) drawNotebookContent(document, item.document, projectMaterialBySourceID);
    else if (item.plainText) {
      document
        .font("Report-Regular")
        .fontSize(9.5)
        .text(printableNoteText(item.plainText), startX, document.y, {width:contentWidth, lineGap: 2, paragraphGap: 8 });
    }
  } else if (item.kind === "researchAnswer") {
    const title = item.reportTitle || (item.question.length > 96 ? `${item.question.slice(0, 95).trimEnd()}…` : item.question);
    reserveHeading(document, title, item.conclusion, { size: 12, gap: 7 });
    document.fillColor(colors.ink).font("Report-Bold").fontSize(12).text(title, { paragraphGap: 7 });
    for (const part of reportItemPreview(item)) drawTextSection(document, part.label, part.text, part.citationRuns);

  } else {
    document
      .fillColor(colors.ink)
      .font("Report-Bold")
      .fontSize(12)
      .text(item.title || "Project material", { paragraphGap: 7 });
    const material = projectMaterialBySourceID.get(item.sourceID);
    if (item.kind === "workboardPreview" && material?.body) {
      try {
        ensureVerticalSpace(document, 240);
        document.image(material.body, {
          fit: [contentWidth, 360],
          align: "center"
        });
        document.moveDown(0.6);
      } catch {
        document
          .font("Report-Regular")
          .fontSize(9.5)
          .text("The stored Workboard preview could not be rendered.", { paragraphGap: 8 });
      }
    } else {
      document
        .font("Report-Regular")
        .fontSize(9.5)
        .text(item.contentType || "Included Project material", { paragraphGap: 8 });
    }
  }

  document.x = startX;
  document
    .moveDown(0.4)
    .strokeColor(colors.rule)
    .lineWidth(0.5)
    .moveTo(startX, document.y)
    .lineTo(startX + contentWidth, document.y)
    .stroke()
    .moveDown(1);
}

function drawCover(document, manifest, unversioned) {
  const presentation = reportPresentation(manifest);
  const contentWidth = document.page.width - document.page.margins.left - document.page.margins.right;
  document.moveDown(4);
  document
    .fillColor(presentation.accent)
    .font("Report-Bold")
    .fontSize(9)
    .text(presentation.coverLabel.toUpperCase(), { characterSpacing: 1.25 });
  if (presentation.displayName.toLowerCase() !== presentation.coverLabel.toLowerCase()) {
    document
      .moveDown(0.5)
      .fillColor(colors.muted)
      .font("Report-Regular")
      .fontSize(8)
      .text(
        [presentation.displayName, presentation.website].filter(Boolean).join("  /  "),
        { characterSpacing: 0.25 }
      );
  }
  document.moveDown(1.4);
  document._reportBegin?.('__title', 'title');
  document
    .fillColor(colors.ink)
    .font("Report-Bold")
    .fontSize(28)
    .text(manifest.title, { width: contentWidth, lineGap: 3 });
  document._reportEnd?.();
  document.moveDown(1.2);
  document
    .font("Report-Bold")
    .fontSize(16)
    .text(manifest.project?.name || "Project");
  const metadata = [
    manifest.project?.address,
    reportDate(manifest.reportDate),
    manifest.author?.displayName,
    unversioned ? "" : `Report version ${manifest.reportVersion}`,
    ...reportCodeBasisLines(manifest)
  ].filter(Boolean);
  document.moveDown(0.8);
  document
    .fillColor(colors.muted)
    .font("Report-Regular")
    .fontSize(10)
    .text(metadata.join("\n"), { lineGap: 3 });
}

// Lay out authored runs explicitly so marks, links and printed highlights stay
// attached to their text across wrapping and page breaks.
export function drawReportRichText(document, runs, {size = documentLayout.bodySize, bold = false, paragraphGap = documentLayout.paragraphGap, indent = 0, prefix = "",
  left = document.page.margins.left + indent, width = document.page.width - document.page.margins.right - left,
  lineHeight = size * documentLayout.lineSpacing, paginate = true, measureOnly = false, keepFinalLine = false} = {}) {
  let line = [], used = 0, measuredHeight = 0;
  const runSize = run => (Number(run.fontSize) || size) * (run.superscript ? 0.7 : 1);
  const measure = run => document.font(run.bold || bold ? "Report-Bold" : "Report-Regular").fontSize(runSize(run)).widthOfString(run.text);
  const flush = () => {
    const height=Math.max(lineHeight,...line.map(run=>runSize(run)*lineHeight/size));
    measuredHeight += height;
    if (measureOnly) {line = []; used = 0; return;}
    if (paginate) ensureVerticalSpace(document, height + 2);
    const top = document.y;
    if (keepFinalLine && !line.some(run => run.text.trim())) document._reportBlankLine?.(left, top, height);
    let x = left;
    const segments = [];
    for (const run of line) {
      const last = segments.at(-1);
      if (last && ['bold','italic','strike','underline','highlight','superscript','fontSize','textColor','href'].every(key => last[key] === run[key])) {
        last.text += run.text;
      } else segments.push({...run});
    }
    for (const run of segments) {
      const runWidth = measure(run);
      if (run.highlight) document.save().fillColor("#f4d35e").fillOpacity(0.5).rect(x, top + 1, runWidth, runSize(run) * 1.25).fill().restore();
      document.fillColor(notebookTextColor(run.textColor)?.light || colors.ink).font(run.bold || bold ? "Report-Bold" : "Report-Regular").fontSize(runSize(run))
        .text(run.text, x, top - (run.superscript ? size * 0.15 : 0), {lineBreak:false, oblique:run.italic || false, strike:run.strike || false,
          underline:run.underline || Boolean(run.href), ...(run.href ? {link:run.href} : {})});
      x += runWidth;
    }
    document.x = document.page.margins.left;
    document.y = top + height;
    line = []; used = 0;
  };
  const append = run => {
    const runWidth = measure(run);
    if (used && used + runWidth > width) flush();
    if (runWidth > width) {
      for (const char of run.text) {
        const fragment = {...run,text:char}, charWidth = measure(fragment);
        if (used && used + charWidth > width) flush();
        line.push(fragment); used += charWidth;
      }
    } else {line.push(run); used += runWidth;}
  };
  if (prefix) append({text:prefix});
  let endsWithBreak = false;
  for (const run of runs) {
    const tokens = printableNoteText(run.text).split(/(\n|[^\S\n]+)/u).filter(Boolean);
    for (const token of tokens) {
      endsWithBreak = token === "\n";
      if (endsWithBreak) flush(); else append({...run,text:token});
    }
  }
  if (line.length || (keepFinalLine && endsWithBreak)) flush();
  if (!measureOnly) document.y += paragraphGap;
  return measuredHeight + paragraphGap;
}

function annotatedSourceParts(item) {
  if (!item.sourceFormatting?.length) return [];
  return reportItemPreview(item).map(part => part.kind === 'text'
    ? {...part,runs:part.citationRuns || sourceFormattingRuns(part,item.sourceFormatting)} : {...part,formatting:item.sourceFormatting});
}
const hasInlineStyle = run => sourceTextStyles.some(style=>run[style]);
function hasSourceMarks(parts) {
  return parts.some(part=>part.kind === 'text' ? part.runs.some(hasInlineStyle) : part.kind === 'table' && part.rows.some((row,r)=>row.some((text,c)=>
    sourceFormattingRuns({key:`${part.key}:${r}:${c}`,text},part.formatting || []).some(hasInlineStyle))));
}
function drawFormattedSourceTable(document,part,formatting,startX,contentWidth) {
  const rows = part.rows.map((row,r)=>row.map((text,c)=>sourceFormattingRuns({key:`${part.key}:${r}:${c}`,text,
    superscriptRanges:part.cellSuperscripts?.find(mark=>mark.row===r&&mark.column===c)?.ranges},formatting)));
  drawReportTableOnce(document, {rows,headerRowCount:part.headerRowCount || 0,cellSpans:part.cellSpans},
    startX, contentWidth, {headerBold:true,published:true});
}

function drawReportTableOnce(document, table, startX, contentWidth, {headerBold, published}) {
  const tracker = document._reportTables;
  const cells = tableDisplayCells(table.rows, table.cellSpans || []);
  const plain = cells.map(row => row.map(cell => cell && [cell.rowSpan,cell.colSpan,
    (cell.content || []).map(run => run.text).join('').normalize('NFKC').replace(/[\s\u00ad\u200b-\u200d\ufeff]+/g,'')]));
  // Retain distinctly formatted or linked tables even when the text matches.
  const marked = table.rows.some(row => row.some(cell => cell.some(run =>
    run.highlight || run.href || run.textColor || published && hasInlineStyle(run))));
  const key = !marked && JSON.stringify(plain);
  const prior = key && tracker?.seen.get(key);
  if (prior && (prior.published || published)) {
    tracker.duplicates++;
    drawReportRichText(document,[{text:`Identical table shown on page ${prior.page}.`,italic:true}],
      {size:9,left:startX,width:contentWidth,paragraphGap:3});
    return;
  }
  const page = drawReportRichTable(document, table, startX, contentWidth, {headerBold});
  if (key && page) tracker?.seen.set(key,{page,published});
}

function reportTableColumnWidths(document, cells, columns, contentWidth, headerRows, headerBold, size, padding) {
  const minimum = Array(columns).fill(padding * 2 + 8);
  const preferred = minimum.slice();
  const measurements = [];
  for (const cell of cells.flat().filter(Boolean)) {
    const plain = (cell.content || []).map(run => run.text).join('');
    document.font(headerBold && cell.row < headerRows ? 'Report-Bold' : 'Report-Regular').fontSize(size);
    const word = Math.max(0,...plain.split(/\s+/).map(value => document.widthOfString(value)));
    const width = document.widthOfString(plain);
    measurements.push({cell,minimum:word+padding*2,preferred:Math.max(word,Math.min(width,Math.sqrt(width*38)))+padding*2});
  }
  // Fit individual words before assigning extra room to long descriptions.
  for (const entry of measurements.sort((a,b) => a.cell.colSpan-b.cell.colSpan)) {
    const {column,colSpan} = entry.cell;
    const covered = minimum.slice(column,column+colSpan).reduce((sum,value)=>sum+value,0);
    const added = Math.max(0,entry.minimum-covered)/colSpan;
    for(let i=column;i<column+colSpan;i++) {
      minimum[i]+=added;
      preferred[i]=Math.max(preferred[i],minimum[i],entry.preferred/colSpan);
    }
  }
  const total = minimum.reduce((sum,value)=>sum+value,0);
  if (total >= contentWidth) return {fits:false, widths:minimum.map(value=>value/total*contentWidth)};
  const weights=preferred.map((value,i)=>value-minimum[i]);
  const weight=weights.reduce((sum,value)=>sum+value,0);
  return {fits:true, widths:minimum.map((value,i)=>value+(contentWidth-total)*(weight ? weights[i]/weight : 1/columns))};
}

// Measure and paint the same runs so cell marks and links survive wrapping,
// repeated headers and page breaks in both Notes and formatted code tables.
export function drawReportRichTable(document, table, startX, contentWidth, {headerBold = false} = {}) {
  if (!table.rows?.length) return;
  const columns = Math.max(...table.rows.map(row=>row.length)), padding = columns >= 7 ? 3 : 5;
  if (contentWidth / columns <= padding*2+4) throw new Error('This Report table has too many columns for the PDF page. Split it into smaller tables before exporting.');
  const runs = table.rows;
  const headers = table.headerRowCount || 0;
  const cells=tableDisplayCells(runs,table.cellSpans || []);
  let size = documentLayout.tableSize;
  let sizing = reportTableColumnWidths(document,cells,columns,contentWidth,headers,headerBold,size,padding);
  if (!sizing.fits && size > 7) {
    size = 7;
    sizing = reportTableColumnWidths(document,cells,columns,contentWidth,headers,headerBold,size,padding);
  }
  const offsets = [0];
  for (const width of sizing.widths) offsets.push(offsets.at(-1)+width);
  const cellWidth = cell => offsets[cell.column+cell.colSpan]-offsets[cell.column];
  const lineHeight = size * documentLayout.tableLineSpacing;
  const measure=cell=>drawReportRichText(document,cell.content || [],{size,bold:headerBold && cell.row<headers,width:Math.max(1,cellWidth(cell)-padding*2),lineHeight,paragraphGap:0,measureOnly:true})+12;
  const heights=cells.map(row=>Math.max(lineHeight+12,...row.filter(cell=>cell && cell.rowSpan===1).map(measure)));
  for(const cell of cells.flat().filter(cell=>cell && cell.rowSpan>1)){
    if(cell.row<headers && cell.row+cell.rowSpan>headers)throw new Error('A Report table cell crosses the header boundary. Review its header rows before exporting.');
    const existing=heights.slice(cell.row,cell.row+cell.rowSpan).reduce((sum,h)=>sum+h,0);
    heights[cell.row+cell.rowSpan-1]+=Math.max(0,measure(cell)-existing);
  }
  const groupEnd=start=>{
    let end=start+1;
    for(let row=start;row<end;row++)for(const cell of cells[row] || [])if(cell)end=Math.max(end,cell.row+cell.rowSpan);
    return end;
  };
  const sum=(start,end)=>heights.slice(start,end).reduce((a,b)=>a+b,0);
  const pageHeight = document.page.height-document.page.margins.bottom-2-document.page.margins.top;
  const oversizedGroups = [];
  for (let start=headers; start<runs.length;) {
    const end=groupEnd(start);
    if (sum(0,headers)+sum(start,end)>pageHeight) oversizedGroups.push([start,end]);
    start=end;
  }
  // Some published tables merge a classification cell across more rows than
  // fit on one page. Repeat that shared label with each of its rows instead of
  // treating the entire group as indivisible. Keep horizontal spans, marks and
  // links, and leave the frozen source grid and source text unchanged.
  const splitSpans=(table.cellSpans || []).filter(span=>span.rowSpan>1 &&
    oversizedGroups.some(([start,end])=>span.row>=start && span.row<end));
  if (splitSpans.length) {
    const expanded = runs.map(row=>row.slice());
    const spans = (table.cellSpans || []).flatMap(span=>{
      if (!splitSpans.includes(span)) return [span];
      return Array.from({length:span.rowSpan},(_,offset)=>{
        expanded[span.row+offset][span.column]=runs[span.row][span.column];
        return {...span,row:span.row+offset,rowSpan:1};
      });
    });
    return drawReportRichTable(document,{...table,rows:expanded,cellSpans:spans},startX,contentWidth,{headerBold});
  }
  const completeHeight = sum(0, runs.length);
  if (completeHeight <= pageHeight) ensureVerticalSpace(document, completeHeight + 2);
  let position = headers, firstPage;
  while (position < runs.length || position === headers && position === runs.length) {
    const bottom = document.page.height-document.page.margins.bottom-2;
    const headerHeight = sum(0,headers), nextEnd=position<runs.length?groupEnd(position):position;
    if(headerHeight+sum(position,nextEnd)>bottom-document.page.margins.top)throw new Error('A Report table row group is too tall for a PDF page. Split it into a smaller table before exporting.');
    if (document.y+headerHeight+sum(position,nextEnd)>bottom) document.addPage();
    firstPage ??= document.bufferedPageRange().count;
    const indices = Array.from({length:headers},(_,i)=>i); let height = headerHeight;
    while(position<runs.length){
      const end=groupEnd(position),groupHeight=sum(position,end);
      if(document.y+height+groupHeight>bottom)break;
      for(let row=position;row<end;row++)indices.push(row);
      height+=groupHeight;position=end;
    }
    if (indices.length === headers && position < runs.length) throw new Error('A Report table row is too tall for a PDF page. Narrow the selection before exporting.');
    for (const r of indices) {
      const top = document.y;
      for (const cell of cells[r].filter(Boolean)) {
        const x = startX+offsets[cell.column],width=cellWidth(cell),cellHeight=sum(r,r+cell.rowSpan);
        document.save().lineWidth(0.5).strokeColor(colors.rule);
        if (r < headers) document.rect(x,top,width,cellHeight).fillAndStroke('#f0f0f0',colors.rule);
        else document.rect(x,top,width,cellHeight).stroke();
        document.restore(); document.y=top+5;
        drawReportRichText(document,cell.content || [],{size,bold:headerBold && r < headers,left:x+padding,width:Math.max(1,width-padding*2),lineHeight,paragraphGap:0,paginate:false});
      }
      document.x=startX; document.y=top+heights[r];
    }
    if (position>=runs.length) break;
    document.addPage();
  }
  return firstPage;
}

function drawBody(document, manifest, projectMaterialBySourceID) {
  const presentation = reportPresentation(manifest);
  let previousSourceClassification = null;
  (manifest.items || []).forEach((item, index, items) => {
    document._reportBegin?.(item.id, item.kind);
    try {
    if (document._reportEmptyPreview && item.id === '__empty') return;
    if (item.spaceBeforePoints && document.y > document.page.margins.top) {
      ensureVerticalSpace(document, item.spaceBeforePoints);
      if (document.y > document.page.margins.top) document.y += item.spaceBeforePoints;
    }
    const sourceParts = annotatedSourceParts(item);
    const markedText = sourceParts.find(part=>part.kind === 'text' && part.runs.some(hasInlineStyle))?.runs;
    if (!["heading","paragraph","list"].includes(item.kind) && hasSourceMarks(sourceParts)) {
      drawSourceItem(document,item,projectMaterialBySourceID,presentation,previousSourceClassification !== item.sourceClassification);
      previousSourceClassification = item.sourceClassification;
      return;
    }
    if (item.kind === "heading") {
      const next = items[index + 1];
      reserveHeading(document, item.text, next?.text || next?.plainText || next?.conclusion || "", {
        size: item.presentationRole === "comment" ? 9 : ({1:17,2:14,3:12}[item.headingLevel] || 17),
        gap: 10, bodySize: 10, nextSpaceBefore: next?.spaceBeforePoints
      });
      if (item.richText || markedText) {
        drawReportRichText(document, item.richText || markedText, {bold:true, size:item.presentationRole === "comment" ? 9 : ({1:17,2:14,3:12}[item.headingLevel] || 17), paragraphGap:item.presentationRole === "comment" ? 4 : 10});
        return;
      }
      drawReportRichText(document, [{text:item.text}], {bold:true,
        size:item.presentationRole === "comment" ? 9 : documentLayout.headingSizes[item.headingLevel || 1],
        paragraphGap:item.presentationRole === "comment" ? 4 : documentLayout.paragraphGap});
      return;
    }
    if (item.kind === "paragraph") {
      const noteTitle = item.reportTitle || (item.derivedFrom?.kind === "notebookCard" ? item.derivedFrom.title : "");
      if (noteTitle) {
        reserveHeading(document, noteTitle, item.text, { size: 12, gap: 7, bodySize: 10 });
        document.fillColor(colors.ink).font("Report-Bold").fontSize(12).text(noteTitle, { paragraphGap: 7 });
      } else ensureVerticalSpace(document, 55);
      document._reportEditBody?.();
      if (item.notebookDocument) drawNotebookContent(document, item.notebookDocument, projectMaterialBySourceID);
      else drawReportRichText(document, item.richText || markedText || [{text:item.text}], {keepFinalLine:true});
      if (item.derivedFrom?.kind === "notebookCard" && item.evidenceLinks?.length) {
        const evidenceHeading = `Evidence linked to ${item.derivedFrom.title}`;
        const firstCitation = item.evidenceLinks.find(link => link.label || link.source?.sectionNumber);
        reserveHeading(document, evidenceHeading, firstCitation?.label || firstCitation?.source?.sectionNumber || "", {size: 8, gap: 3, bodySize: 8});
        document
          .fillColor(colors.muted)
          .font("Report-Bold")
          .fontSize(8)
          .text(evidenceHeading, { paragraphGap: 3 });
        item.evidenceLinks.forEach((link) => {
          const citation = link.label || [
            link.source?.codePrefix,
            link.source?.sectionNumber
          ].filter(Boolean).join(" § ");
          if (!citation) return;
          drawReportRichText(document,[{text:citation,href:reportSectionURL(link.source?.sectionID)}],
            {size:8,indent:8,prefix:'- ',paragraphGap:2});
        });
        document.moveDown(0.5);
      }
      return;
    }
    if (item.kind === "list") {
      ensureVerticalSpace(document, 55);
      const richLines = item.richText ? reportRunsLines(reportBlockRuns(item)) : null;
      stringList(item.items).forEach((value, index) => {
        const prefix = item.listStyle === "ordered" ? `${index + 1}. ` : "- ";
        if (richLines) {drawReportRichText(document, richLines[index] || [{text:value}], {indent:8,prefix,paragraphGap:4}); return;}
        document
          .fillColor(colors.ink)
          .font("Report-Regular")
          .fontSize(10)
          .text(`${prefix}${value}`, { indent: 8, paragraphGap: 4 });
      });
      document.moveDown(0.6);
      return;
    }
    if (item.kind === "projectFacts") {
      ensureVerticalSpace(document, 90);
      document
        .fillColor(colors.ink)
        .font("Report-Bold")
        .fontSize(12)
        .text(item.title || "Project facts", { paragraphGap: 7 });
      const facts = reportFactPresentation(item);
      if (item.address) document.font("Report-Regular").fontSize(9.5).text(item.address, { paragraphGap: 8 });
      for (const row of facts.rows) {
        const references = [row.qualification, row.source].filter(Boolean).map(id => `[${id}]`).join(" ");
        document.fillColor(colors.ink).font("Report-Regular").fontSize(9.5)
          .text([row.text, references].filter(Boolean).join(" "), { lineGap: 2, paragraphGap: 8 });
      }
      if (facts.notes.length) {
        ensureVerticalSpace(document, 45);
        document.fillColor(colors.muted).font("Report-Bold").fontSize(9)
          .text("Fact qualifications and sources", { paragraphGap: 6 });
        facts.notes.forEach((note, index) => document.font("Report-Regular").fontSize(8)
          .text(`[${index + 1}] ${note.kind}: ${note.displayText || note.text}`, { lineGap: 2, paragraphGap: 5 }));
      }
      document.moveDown(0.8);
      return;
    }
    drawSourceItem(document, item, projectMaterialBySourceID, presentation,
      previousSourceClassification !== item.sourceClassification);
    previousSourceClassification = item.sourceClassification;
    } finally {document._reportEnd?.();}
  });

}

function drawProfessionalNotice(document, manifest) {
  // Reserve the measured notice, not a fixed 130pt block that can force an
  // otherwise unnecessary final page for a short notice.
  document.font("Report-Bold").fontSize(10);
  const noticeHeadingHeight = document.heightOfString("Professional-use notice", { paragraphGap: 6 });
  document.font("Report-Regular").fontSize(8);
  const noticeHeight = stringList(manifest.disclaimers).reduce((height, value) =>
    height + document.heightOfString(value, { lineGap: 2, paragraphGap: 5 }), noticeHeadingHeight + 28);
  ensureVerticalSpace(document, noticeHeight);
  document
    .moveDown(1)
    .strokeColor(colors.rule)
    .lineWidth(0.75)
    .moveTo(document.x, document.y)
    .lineTo(
      document.page.width - document.page.margins.right,
      document.y
    )
    .stroke()
    .moveDown(1);
  document
    .fillColor(colors.ink)
    .font("Report-Bold")
    .fontSize(10)
    .text("Professional-use notice", { paragraphGap: 6 });
  stringList(manifest.disclaimers).forEach((value) => {
    document
      .fillColor(colors.muted)
      .font("Report-Regular")
      .fontSize(8)
      .text(value, { lineGap: 2, paragraphGap: 5 });
  });

}

function drawPageFooters(document, manifest) {
  const footerLabel = reportPresentation(manifest).footerText;
  const range = document.bufferedPageRange();
  for (let pageIndex = range.start; pageIndex < range.start + range.count; pageIndex += 1) {
    document.switchToPage(pageIndex);
    const page = document.page;
    const originalBottomMargin = page.margins.bottom;
    page.margins.bottom = 0;
    try {
      document
        .fillColor(colors.muted)
        .font("Report-Regular")
        .fontSize(7)
        .text(
          footerLabel ? `${footerLabel}  /  ${pageIndex + 1} of ${range.count}` : String(pageIndex + 1),
          page.margins.left,
          page.height - 32,
          {
            width: page.width - page.margins.left - page.margins.right,
            align: "right",
            lineBreak: false
          }
        );
    } finally {
      page.margins.bottom = originalBottomMargin;
    }
  }
}

function registerReportFonts(document) {
  document.registerFont("Report-Regular", fileURLToPath(new URL("./fonts/DejaVuSans.ttf", import.meta.url)));
  document.registerFont("Report-Bold", fileURLToPath(new URL("./fonts/DejaVuSans-Bold.ttf", import.meta.url)));
}

export async function renderReportPDF(manifest, {
  projectMaterialBySourceID = new Map(), onLayout, emptyPreview = false, unversioned = false, showCover = true
} = {}) {
  const pageLayout = reportDocumentLayout(manifest.pageFormat || 'letter');
  const document = new PDFDocument({
    size: [pageLayout.width, pageLayout.height],
    margins: { top: pageLayout.margin, right: pageLayout.margin, bottom: pageLayout.margin, left: pageLayout.margin },
    bufferPages: true,
    autoFirstPage: true,
    tagged: true,
    displayTitle: true,
    lang: "en-US",
    info: {
      Title: manifest.title,
      Author: manifest.author?.displayName || "per codes user",
      Subject: `${manifest.project?.name || "Project"} code research report`,
      Creator: manifest.generatorVersion || "per codes",
      CreationDate: new Date(manifest.createdAt),
      ModDate: new Date(manifest.createdAt)
    }
  });
  registerReportFonts(document);
  const readLayout = onLayout ? captureReportEditLayout(document) : null;
  document._reportTables = {seen:new Map(),duplicates:0};
  document._reportEmptyPreview = emptyPreview;
  const chunks = [];
  document.on("data", (chunk) => chunks.push(Buffer.from(chunk)));
  const completed = new Promise((resolve, reject) => {
    document.once("end", () => resolve(Buffer.concat(chunks)));
    document.once("error", reject);
  });

  if (showCover) {
    drawCover(document, manifest, unversioned);
    drawProfessionalNotice(document, manifest);
    document.addPage();
  } else {
    document.font("Report-Regular").fontSize(10);
  }
  const bodyStartPage = document.bufferedPageRange().count;
  drawBody(document, manifest, projectMaterialBySourceID);
  if (readLayout) onLayout({...readLayout(), bodyStartPage, duplicateTables:document._reportTables.duplicates});
  if (showCover || !emptyPreview) drawPageFooters(document, manifest);
  document.end();
  return completed;
}
