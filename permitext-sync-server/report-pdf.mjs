import { ashraeCitation } from './public/ashrae-citation.js';
import {computeReportTableWidths} from './public/report-table-layout.js';
import {drawLetterhead,letterheadMargins} from './report-letterhead-pdf.mjs';
import PDFDocument from "pdfkit";
import {captureReportEditLayout} from './report-edit-layout.mjs';
import {letterDocumentLayout as documentLayout, reportDocumentLayout} from './public/document-layout.js';
import { notebookTableDisplayData, tableDisplayCells } from './public/notebook-content.js';
import { notebookTextColor, notebookHighlightColors } from './public/notebook-styles.js';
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
  if (manifest.letterhead) {
    const style = manifest.letterhead;
    return {accent:style.accent,coverLabel:style.coverLabel || 'Project report',
      displayName:style.company,website:style.website,footerText:style.footer};
  }
  const accent = String(manifest.presentation?.branding?.accentColorHex || "").trim().toLowerCase();
  return {
    accent: /^#[0-9a-f]{6}$/.test(accent) ? accent : colors.accent,
    coverLabel: manifest.presentation?.template?.coverLabel || "Per Codes Project Report",
    displayName: manifest.presentation?.branding?.displayName || "Per Codes",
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
  const scope = ashraeCitation(item) ? 'Citation only' : {section:'Whole section',table:'Table',passage:'Passage',figure:'Figure'}[item.selectionKind];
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
      } else if (part.citationRuns) drawReportRichText(document, part.citationRuns, {size:9.5,paragraphGap:8});
      else document.font('Report-Regular').fontSize(9.5).text(part.text,{width:contentWidth,lineGap:2,paragraphGap:8});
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
  if (presentation.displayName && presentation.displayName.toLowerCase() !== presentation.coverLabel.toLowerCase()) {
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
  onFirstLine,defaultFace,defaultColor=colors.ink,alignment="left", lineSpacing=documentLayout.lineSpacing, lineHeight = size * lineSpacing, paginate = true, measureOnly = false, keepFinalLine = false} = {}) {
  let line = [], used = 0, measuredHeight = 0;
  const runSize = run => (Number(run.fontSize) || size) * (run.superscript ? 0.7 : 1);
  const font = run => {
    const heavy=run.bold || bold;
    if(!/[^\x20-\xff]/.test(run.text)) {
      if((run.fontFamily||defaultFace)==='serif') return heavy?'Times-Bold':'Times-Roman';
      if((run.fontFamily||defaultFace)==='mono') return heavy?'Courier-Bold':'Courier';
    }
    return heavy?'Report-Bold':'Report-Regular';
  };
  const measure = run => document.font(font(run)).fontSize(runSize(run)).widthOfString(run.text);
  const flush = (wrapped=false) => {
    const height=Math.max(lineHeight,...line.map(run=>runSize(run)*lineHeight/size));
    measuredHeight += height;
    if (measureOnly) {line = []; used = 0; return;}
    const notes=line.filter(run=>run.noteLabel).map(run=>run.noteLabel);
    let noteHeight=0;
    if(notes.length) {
      document.font('Report-Regular').fontSize(8);
      const w=document.page.width-document.page.margins.left-document.page.margins.right;
      noteHeight=document.heightOfString(notes.join('\n'),{width:w,lineGap:1})+8;
      if(noteHeight+height>document.page.height-document.page.margins.top-document.options.margins.bottom)
        throw Error('Too many footnotes on one line. Separate the references.');
    }
    if (paginate) ensureVerticalSpace(document, height + 2+noteHeight);
    if(notes.length) {
      const page=document.page;
      page._originalBottom ??= page.margins.bottom;
      page._notes ||= [];
      page._notes.push(...notes);
      page.margins={...page.margins,bottom:page.margins.bottom+noteHeight};
    }
    const top = document.y;
    if(onFirstLine){onFirstLine(left,top,height);onFirstLine=null;}
    if (keepFinalLine && !line.some(run => run.text.trim())) document._reportBlankLine?.(left, top, height);
    let x = left + Math.max(0,width-used)*(alignment==='center'?.5:alignment==='right'?1:0);
    const justify=wrapped && alignment==='justify';
    const extraSpace=justify?Math.max(0,width-used)/Math.max(1,line.filter(run=>/^\s+$/.test(run.text)).length):0;
    const segments = [];
    for (const run of line) {
      const last = segments.at(-1);
      if (last && !justify && ['fontFamily','highlightColor','bold','italic','strike','underline','highlight','superscript','fontSize','textColor','href'].every(key => last[key] === run[key])) {
        last.text += run.text;
      } else segments.push({...run});
    }
    for (const run of segments) {
      const runWidth = measure(run);
      if (run.highlight || run.highlightColor) document.save().fillColor(notebookHighlightColors[run.highlightColor]?.light || "#f4d35e").fillOpacity(0.5).rect(x, top + 1, runWidth, runSize(run) * 1.25).fill().restore();
      document.fillColor(notebookTextColor(run.textColor)?.light || defaultColor).font(font(run)).fontSize(runSize(run))
        .text(run.text, x, top - (run.superscript ? size * 0.15 : 0), {lineBreak:false, oblique:run.italic || false, strike:run.strike || false,
          underline:run.underline || Boolean(run.href), ...(run.href ? {link:run.href} : {})});
      x += runWidth + (/^\s+$/.test(run.text) ? extraSpace : 0);
    }
    document.x = document.page.margins.left;
    document.y = top + height;
    line = []; used = 0;
  };
  const append = run => {
    const runWidth = measure(run);
    if (used && used + runWidth > width) flush(true);
    if (runWidth > width) {
      for (const char of run.text) {
        const fragment = {...run,text:char}, charWidth = measure(fragment);
        if (used && used + charWidth > width) flush(true);
        line.push(fragment); used += charWidth;
      }
    } else {line.push(run); used += runWidth;}
  };
  if (prefix) append({text:prefix});
  let endsWithBreak = false;
  for (const [index,run] of runs.entries()) {
    const tokens = printableNoteText(run.text).split(/(\n|[^\S\n]+)/u).filter(Boolean);
    for (const token of tokens) {
      endsWithBreak = token === "\n";
      if (endsWithBreak) flush(); else append({...run,text:token});
    }
    if(run.footnote && run.footnote!==runs[index+1]?.footnote && !measureOnly) {
      const number=(document._noteNumber||0)+1;document._noteNumber=number;
      append({text:'['+number+']',superscript:true,noteLabel:number+'. '+run.footnote});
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

function reportTableColumnWidths(document,cells,columns,width,headers,bold,size,padding) {
  return computeReportTableWidths(cells,columns,width,padding,(value,row)=>
    document.font(bold && row<headers?'Report-Bold':'Report-Regular').fontSize(size).widthOfString(value));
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
  const orderedCounts=[];
  const references=[],destinations=new Map();
  const headings=(manifest.items||[]).map((item,index)=>({item,index})).filter(entry=>entry.item.kind==='heading');
  (manifest.items || []).forEach((item, index, items) => {
    if(item.kind!=='list') orderedCounts.length=0;
    document._reportBegin?.(item.id, item.kind);
    try {
    if (document._reportEmptyPreview && item.id === '__empty') return;
    if (item.spaceBeforePoints && document.y > document.page.margins.top) {
      ensureVerticalSpace(document, item.spaceBeforePoints);
      if (document.y > document.page.margins.top) document.y += item.spaceBeforePoints;
    }
    if(item.kind==='documentElement') {
      const {margins,width,height}=document.page;
      const usable=width-margins.left-margins.right;
      if(item.element==='pageBreak') document.addPage();
      if(item.element==='rule') {
        ensureVerticalSpace(document,20);
        document.rect(margins.left,document.y+5,usable,1).fill(presentation.accent);
        document.y+=20;
      }
      if(item.element==='contents') {
        drawReportRichText(document,[{text:'Table of contents',bold:true}],{size:14});
        for(const {item:heading,index:target} of headings) {
          const indent=((heading.headingLevel||1)-1)*14;
          const width=document.page.width-document.page.margins.left-document.page.margins.right-indent-30;
          drawReportRichText(document,[{text:heading.text}],{indent,width,paragraphGap:4,
            onFirstLine:(x,y,height)=>references.push({target,x,y,width,height,page:document.bufferedPageRange().count-1})});
        }
      }
      if(item.element==='table') {
        drawReportRichTable(document,{rows:item.rows.map(row=>row.map(text=>[{text}])),headerRowCount:1},margins.left,usable,{headerBold:true});
        document.y+=10;
      }
      if(item.element==='logo'||item.element==='image') {
        const logo=item.element==='logo',data=logo?manifest.letterhead?.logo:item.image;
        if(!data) throw Error('Upload a company logo in Branding or remove the logo from the report.');
        const image=document.openImage(Buffer.from(data.split(',')[1],'base64'));
        const scale=Math.min(usable/image.width,(logo?manifest.letterhead.size:Math.min(320,height-margins.top-margins.bottom-40))/image.height);
        const h=image.height*scale,w=image.width*scale;
        ensureVerticalSpace(document,h+20);
        const top=document.y;
        const align=logo?manifest.letterhead.align:'center';
        document.image(image,margins.left+(usable-w)*({left:0,center:.5,right:1}[align]),top,{width:w});
        document.y=top+h+10;document.x=margins.left;
        if(item.caption) drawReportRichText(document,[{text:item.caption}],{size:9,alignment:'center'});
      }
      return;
    }
    const sourceParts = annotatedSourceParts(item);
    const markedText = sourceParts.find(part=>part.kind === 'text' && part.runs.some(hasInlineStyle))?.runs;
    if (!["heading","paragraph","list"].includes(item.kind) && hasSourceMarks(sourceParts)) {
      drawSourceItem(document,item,projectMaterialBySourceID,presentation,previousSourceClassification !== item.sourceClassification);
      previousSourceClassification = item.sourceClassification;
      return;
    }
    const brand=manifest.letterhead;
    const heading=item.kind==='heading';
    const brandStyle=brand && !item.presentationRole ? {
      defaultFace:heading?brand.headingFont:brand.bodyFont,
      defaultColor:heading && brand.coloredHeadings?brand.accent:colors.ink,
      size:heading?documentLayout.headingSizes[item.headingLevel||1]*(brand.headingScale||1):brand.bodySize||10
    } : {};
    if(item.paragraphStyle) {
      brandStyle.size=item.paragraphStyle==='title'?28:16;
      brandStyle.bold=item.paragraphStyle==='title';
    }
    const typography={...brandStyle,alignment:item.alignment,lineSpacing:item.lineSpacing,indent:Number(item.indent||0)*18,
      ...(item.spaceAfter!==undefined ? {paragraphGap:Number(item.spaceAfter)} : {})};
    if (item.kind === "heading") {
      if(!destinations.has(index))typography.onFirstLine=(x,y)=>{
        destinations.set(index,document.bufferedPageRange().count);
        document.addNamedDestination('heading-'+index,'XYZ',x,y,null);
      };
      const next = items[index + 1];
      reserveHeading(document, item.text, next?.text || next?.plainText || next?.conclusion || "", {
        size: item.presentationRole === "comment" ? 9 : ({1:17,2:14,3:12}[item.headingLevel] || 17),
        gap: 10, bodySize: 10, nextSpaceBefore: next?.spaceBeforePoints
      });
      if (item.richText || markedText) {
        drawReportRichText(document, item.richText || markedText, {bold:true, size:item.presentationRole === "comment" ? 9 : ({1:17,2:14,3:12}[item.headingLevel] || 17), paragraphGap:item.presentationRole === "comment" ? 4 : 10,...typography});
        return;
      }
      drawReportRichText(document, [{text:item.text}], {bold:true,
        size:item.presentationRole === "comment" ? 9 : documentLayout.headingSizes[item.headingLevel || 1],
        paragraphGap:item.presentationRole === "comment" ? 4 : documentLayout.paragraphGap,...typography});
      return;
    }
    if (item.kind === "paragraph") {
      if(item.blankLine) {
        const line=(brand?.bodySize||10)*Number(item.lineSpacing||1.5);
        ensureVerticalSpace(document,line);
        document._reportBlankLine?.(document.x,document.y,line);
        document.y+=line+Number(item.spaceAfter??10);
        return;
      }
      const noteTitle = item.reportTitle || (item.derivedFrom?.kind === "notebookCard" ? item.derivedFrom.title : "");
      if (noteTitle) {
        reserveHeading(document, noteTitle, item.text, { size: 12, gap: 7, bodySize: 10 });
        document.fillColor(colors.ink).font("Report-Bold").fontSize(12).text(noteTitle, { paragraphGap: 7 });
      } else ensureVerticalSpace(document, 55);
      document._reportEditBody?.();
      if (item.notebookDocument) drawNotebookContent(document, item.notebookDocument, projectMaterialBySourceID);
      else drawReportRichText(document, item.richText || markedText || [{text:item.text}], {keepFinalLine:true,...typography});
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
          const href = reportSectionURL(link.source?.sectionID);
          drawReportRichText(document,[{text:citation,...(href ? {href} : {})}],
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
        const depth=Number(item.indent||0);
        orderedCounts.length=depth+1;
        orderedCounts[depth]=item.listStyle==='ordered'?(orderedCounts[depth]||0)+1:0;
        const prefix = item.listStyle === "ordered" ? `${orderedCounts[depth]}. ` : "- ";
        if (brand || richLines || item.indent || item.alignment || item.lineSpacing || item.spaceAfter) {drawReportRichText(document, richLines?.[index] || [{text:value}], {prefix,paragraphGap:4,...typography,indent:8+typography.indent}); return;}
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
  // Resolve forward references once the final heading locations are known.
  if(references.length) {
    const {x,y}=document;
    for(const ref of references) {
      if(!destinations.has(ref.target))continue;
      document.switchToPage(ref.page);
      const label=String(destinations.get(ref.target));
      document.font('Report-Regular').fontSize(10).fillColor(colors.ink);
      document.text(label,ref.x+ref.width+30-document.widthOfString(label),ref.y,{lineBreak:false});
      document.goTo(ref.x,ref.y,ref.width+30,ref.height,'heading-'+ref.target);
    }
    document.switchToPage(document.bufferedPageRange().count-1);
    document.x=x;document.y=y;
  }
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
  const logo = manifest.letterhead?.logo ? document.openImage(Buffer.from(manifest.letterhead.logo.split(",")[1],"base64")) : null;
  for (let pageIndex = range.start; pageIndex < range.start + range.count; pageIndex += 1) {
    document.switchToPage(pageIndex);
    const page = document.page;
    const originalBottomMargin = page.margins.bottom;
    page.margins.bottom = 0;
    try {
      if(page._notes) {
        const y=page.height-originalBottomMargin;
        document.rect(page.margins.left,y,76,.6).fill(colors.rule);
        document.font('Report-Regular').fontSize(8).fillColor(colors.muted).text(page._notes.join('\n'),page.margins.left,y+4,
          {width:page.width-page.margins.left-page.margins.right,lineGap:1});
      }
      if (manifest.letterhead) {drawLetterhead(document,manifest,pageIndex,range.count,logo,page._originalBottom ?? originalBottomMargin); continue;}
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
  showCover ||= Boolean(manifest.letterhead?.cover);
  if (manifest.letterhead?.orientation === 'landscape') [pageLayout.width,pageLayout.height]=[pageLayout.height,pageLayout.width];
  const document = new PDFDocument({
    size: [pageLayout.width, pageLayout.height],
    margins: letterheadMargins(manifest.letterhead,pageLayout.margin),
    bufferPages: true,
    autoFirstPage: true,
    tagged: true,
    displayTitle: true,
    lang: "en-US",
    info: {
      Title: manifest.title,
      Author: manifest.author?.displayName || "Per Codes user",
      Subject: `${manifest.project?.name || "Project"} code research report`,
      Creator: manifest.generatorVersion || "Per Codes",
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
  if (manifest.letterhead || showCover || !emptyPreview) drawPageFooters(document, manifest);
  document.end();
  return completed;
}
