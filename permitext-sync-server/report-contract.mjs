import {normalizeReportElement} from './public/report-elements.js';
import {validatedReportStyle,reportParagraphOptions} from './public/report-typography.js';
import {normalizeLetterhead} from './report-letterhead.mjs';
import { createHash, randomUUID } from "node:crypto";
import { normalizeNotebookEvidenceLinks, validateNotebookDocument, notebookPlainText } from "./notebook-contract.mjs";
import { normalizedResearchProjectStructuredFacts, projectFactProjectionVersion } from "./project-fact-projection.mjs";
import { normalizeReportRuns, trimReportParagraph } from "./public/report-rich-text.js";
import { normalizeSourceFormatting } from "./public/report-source-formatting.js";
import { tableDisplayCells } from "./public/notebook-content.js";
import {normalizeReportCalculation} from './calculation-contract.mjs';
import {normalizeReportPageFormat, reportSpacingBeforeOptions} from './public/document-layout.js';

export const reportDraftSchemaVersion = 1;
export const reportDraftSchemaVersionV2 = 2;
export const reportManifestSchemaVersion = 2;
export const reportManifestSchemaVersionV3 = 3;
export const reportGeneratorVersion = "permitext-report-v2";
export const reportGeneratorVersionV3 = "permitext-report-v3";
export const codeDecisionMemoRecordType = "codeDecisionMemo";

const unavailableReportEvidenceCodes = new Set([
  "ENOENT",
  "INCOMPLETE_RESEARCH_SECTION",
  "INVALID_RESEARCH_SECTION"
]);

export function unavailableReportEvidenceWarning(error, section = {}) {
  if (!unavailableReportEvidenceCodes.has(error?.code)) return null;
  return {
    kind: "evidence",
    sourceID: String(section.canonicalID || section.requestedID || ""),
    code: error.code,
    message: [section.sectionNumber, section.title].filter(Boolean).join(" ") ||
      `Linked section ${section.requestedID || section.canonicalID || "is unavailable"}`
  };
}

export const reportDraftBlockKinds = Object.freeze([
  "documentElement",
  "heading",
  "paragraph",
  "list",
  "projectFacts",
  "evidence",
  "notebookCard",
  "calculation",
  "researchAnswer",
  "workboardPreview",
  "attachment"
]);

const authoredBlockKinds = new Set(["heading", "paragraph", "list","documentElement"]);
const referencedBlockKinds = new Set(
  reportDraftBlockKinds.filter((kind) => !authoredBlockKinds.has(kind))
);
const maximumDraftBlocks = 200;
const maximumAuthoredTextLength = 20_000;

function requiredText(value, label, maximum = 500, normalize = text => text.trim()) {
  const normalized = normalize(String(value || ""));
  if (!normalized || normalized.length > maximum) {
    throw new Error(`Invalid ${label}.`);
  }
  return normalized;
}

function optionalText(value, maximum = 20_000) {
  const normalized = String(value || "").trim();
  if (normalized.length > maximum) throw new Error("Report text is too long.");
  return normalized;
}

function requiredISO(value, label) {
  const parsed = Date.parse(value);
  if (!Number.isFinite(parsed)) throw new Error(`Invalid ${label}.`);
  return new Date(parsed).toISOString();
}

function positiveInteger(value, label) {
  const normalized = Number(value);
  if (!Number.isSafeInteger(normalized) || normalized < 1) {
    throw new Error(`Invalid ${label}.`);
  }
  return normalized;
}

function normalizeReportPresentation(presentation) {
  if (!presentation) return null;
  const accentColorHex = String(presentation.branding?.accentColorHex || "").trim().toLowerCase();
  if (!/^#[0-9a-f]{6}$/.test(accentColorHex)) {
    throw new Error("Invalid Report branding accent color.");
  }
  return {
    firmControlsVersion: positiveInteger(
      presentation.firmControlsVersion,
      "Report firm controls version"
    ),
    organization: presentation.organization ? {
      id: requiredText(presentation.organization.id, "Report organization ID", 256),
      name: requiredText(presentation.organization.name, "Report organization name", 160)
    } : null,
    template: {
      id: requiredText(presentation.template?.id, "Report template ID", 256),
      name: requiredText(presentation.template?.name, "Report template name", 120),
      coverLabel: requiredText(
        presentation.template?.coverLabel,
        "Report template cover label",
        160
      )
    },
    branding: {
      displayName: requiredText(
        presentation.branding?.displayName,
        "Report branding name",
        160
      ),
      accentColorHex,
      website: optionalText(presentation.branding?.website, 500) || null,
      footerText: optionalText(presentation.branding?.footerText, 500) || null
    }
  };
}

function stableValue(value) {
  if (Array.isArray(value)) return value.map(stableValue);
  if (!value || typeof value !== "object") return value;
  return Object.fromEntries(
    Object.keys(value)
      .sort()
      .map((key) => [key, stableValue(value[key])])
  );
}

function normalizePromotedNoteProvenance(block) {
  if (!block?.derivedFrom) return {};
  if (block.derivedFrom.kind !== "notebookCard") {
    throw new Error("Unsupported Report paragraph provenance.");
  }
  const rawEvidenceLinks = Array.isArray(block.evidenceLinks) ? block.evidenceLinks : [];
  if (rawEvidenceLinks.length > 100 || JSON.stringify(rawEvidenceLinks).length > 1_000_000) {
    throw new Error("Report paragraph evidence provenance is too large.");
  }
  const evidenceLinks = normalizeNotebookEvidenceLinks(rawEvidenceLinks);
  return {
    derivedFrom: {
      kind: "notebookCard",
      id: requiredText(block.derivedFrom.id, "source Notebook card ID", 256),
      title: requiredText(block.derivedFrom.title, "source Notebook card title", 300),
      version: positiveInteger(block.derivedFrom.version, "source Notebook card version")
    },
    sourceSnapshotAt: requiredISO(block.sourceSnapshotAt, "Report source snapshot date"),
    evidenceLinks
  };
}

export function stableReportJSON(value) {
  return JSON.stringify(stableValue(value));
}

function normalizeAuthoredBlock(block, kind, {preserveTrailingSpaces = false} = {}) {
  if(kind==="documentElement") return normalizeReportElement(block);
  if (block.notebookDocument) {
    if (kind !== 'paragraph' || block.derivedFrom?.kind !== 'notebookCard') throw new Error('Rich Note snapshots require Note provenance.');
    const notebookDocument = validateNotebookDocument(block.notebookDocument).document;
    return {text:notebookPlainText(notebookDocument), notebookDocument, ...normalizePromotedNoteProvenance(block)};
  }
  if (kind === "heading" && block.headingLevel !== undefined && ![1, 2, 3].includes(block.headingLevel)) {
    throw new Error("Invalid Report heading level.");
  }
  if (kind === "list") {
    const items = (Array.isArray(block.items) ? block.items : [])
      .map((item) => optionalText(item, 2_000))
      .filter(Boolean);
    if (!items.length || items.length > 100) throw new Error("Report lists require 1 to 100 items.");
    return { items,...validatedReportStyle(block,reportParagraphOptions),
      ...(block.listStyle === "ordered" ? {listStyle: "ordered"} : {}),
      ...(block.richText ? {richText: normalizeReportRuns(block.richText, items.join("\n"), {list:true})} : {}),
      ...normalizePromotedNoteProvenance(block)
    };
  }
  const paragraph = kind === "paragraph";
  if(paragraph && block.blankLine===true && block.text==='' && !block.derivedFrom && !block.richText?.length)
    return {text:'',blankLine:true,...validatedReportStyle(block,reportParagraphOptions)};
  const text = requiredText(
    block.text,
    kind === "heading" ? "Report heading" : "Report paragraph",
    kind === "heading" ? 500 : maximumAuthoredTextLength,
    paragraph ? value => trimReportParagraph(value, preserveTrailingSpaces) : undefined
  );
  return {
    text,...validatedReportStyle(block,reportParagraphOptions),
    ...(kind==='heading' && ['title','subtitle'].includes(block.paragraphStyle)?{paragraphStyle:block.paragraphStyle}:{}),
    ...(kind === "heading" && block.headingLevel !== undefined ? {
      headingLevel: block.headingLevel
    } : {}),
    ...(block.richText ? {richText: normalizeReportRuns(block.richText, text, {paragraph, preserveTrailingSpaces})} : {}),
    ...normalizePromotedNoteProvenance(block)
  };
}

function reportSpacingBeforeField(points) {
  if (points === undefined || points === 0) return {};
  if (!reportSpacingBeforeOptions.includes(points)) throw new Error("Invalid Report item spacing.");
  return {spaceBeforePoints: points};
}

export function normalizeReportDraftBlock(block, index = 0) {
  const kind = requiredText(block?.kind, "Report block kind", 64);
  if (!reportDraftBlockKinds.includes(kind)) throw new Error("Unsupported Report block kind.");
  const normalized = {
    id: requiredText(block?.id || randomUUID(), "Report block ID", 256),
    kind,
    order: index,
    ...reportSpacingBeforeField(block.spaceBeforePoints),
    ...(block.reportTitle !== undefined ? { reportTitle: optionalText(block.reportTitle, 240) } : {}),
    ...(kind === "researchAnswer" && typeof block.includeResearchMetadata === "boolean" ? { includeResearchMetadata: block.includeResearchMetadata } : {}),
    ...(block.sourceFormatting !== undefined ? {sourceFormatting: normalizeSourceFormatting(block.sourceFormatting)} : {})
  };
  if (authoredBlockKinds.has(kind)) {
    return {
      ...normalized,
      sourceClassification: "user-authored",
      ...normalizeAuthoredBlock(block, kind, {preserveTrailingSpaces: kind === "paragraph"})
    };
  }
  if (!referencedBlockKinds.has(kind)) throw new Error("Unsupported Report source block.");
  if (kind === "evidence" && block.excludedCommentKeys !== undefined &&
      (!Array.isArray(block.excludedCommentKeys) || block.excludedCommentKeys.length > 100)) {
    throw new Error("Select no more than 100 Report comment exclusions.");
  }
  return {
    ...normalized,
    sourceID: requiredText(block?.sourceID, "Report source ID", 256),
    label: requiredText(block?.label, "Report source label", kind === "researchAnswer" ? 2_000 : 500).slice(0, 500),
    ...(kind === "evidence" ? {
      excludedCommentKeys: Array.isArray(block.excludedCommentKeys)
        ? [...new Set(block.excludedCommentKeys.map(key => requiredText(key, "Report comment key", 256)))]
        : []
    } : {})
  };
}

export function normalizeReportDraftPayload({
  title,
  reportDate,
  pageFormat,
  letterhead,
  introduction = "",
  blocks,
  createdBy,
  updatedBy
}) {
  const sourceBlocks = Array.isArray(blocks) ? blocks : [];
  if (sourceBlocks.length > maximumDraftBlocks) {
    throw new Error(`Report Drafts are limited to ${maximumDraftBlocks} blocks.`);
  }
  const normalizedBlocks = sourceBlocks.map(normalizeReportDraftBlock);
  const seenIDs = new Set();
  normalizedBlocks.forEach((block) => {
    if (seenIDs.has(block.id)) throw new Error("Report block IDs must be unique.");
    seenIDs.add(block.id);
  });
  return {
    schemaVersion: reportDraftSchemaVersion,
    title: requiredText(title, "Report title", 300),
    reportDate: requiredISO(reportDate, "Report date"),
    ...(letterhead ? {letterhead:normalizeLetterhead(letterhead)} : {}),
    ...(pageFormat === undefined ? {} : {pageFormat: normalizeReportPageFormat(pageFormat)}),
    introduction: optionalText(introduction, maximumAuthoredTextLength),
    blocks: normalizedBlocks,
    createdBy: requiredText(createdBy, "Report Draft creator", 256),
    updatedBy: requiredText(updatedBy, "Report Draft editor", 256)
  };
}

/**
 * Report Draft v2 for typed Code Decision Memos (and future typed drafts).
 * Does not mutate stored v1 payloads — callers must store v2 as a distinct revision.
 */
export function normalizeReportDraftPayloadV2({
  title,
  reportDate,
  pageFormat,
  letterhead,
  introduction = "",
  blocks,
  createdBy,
  updatedBy,
  recordType = codeDecisionMemoRecordType,
  questionID,
  projectID = null,
  draftRevision = 1,
  codeMemo = null
}) {
  const base = normalizeReportDraftPayload({
    title,
    reportDate,
    pageFormat,
    letterhead,
    introduction,
    blocks,
    createdBy,
    updatedBy
  });
  const normalizedRecordType = requiredText(recordType, "Report record type", 64);
  if (normalizedRecordType === codeDecisionMemoRecordType && !questionID) {
    throw new Error("Code Decision Memo drafts require a questionID.");
  }
  const normalized = {
    ...base,
    schemaVersion: reportDraftSchemaVersionV2,
    recordType: normalizedRecordType,
    questionID: questionID
      ? requiredText(questionID, "Code Question ID", 256)
      : null,
    projectID: projectID
      ? requiredText(projectID, "Project ID", 256)
      : null,
    draftRevision: positiveInteger(draftRevision, "draft revision"),
    codeMemo: codeMemo && typeof codeMemo === "object" && !Array.isArray(codeMemo)
      ? {
          conclusionRevision: codeMemo.conclusionRevision == null
            ? null
            : positiveInteger(codeMemo.conclusionRevision, "conclusion revision"),
          evidenceSetVersion: codeMemo.evidenceSetVersion == null
            ? null
            : positiveInteger(codeMemo.evidenceSetVersion, "evidence set version"),
          definitionRevision: codeMemo.definitionRevision == null
            ? null
            : positiveInteger(codeMemo.definitionRevision, "definition revision"),
          analysisRunID: codeMemo.analysisRunID
            ? requiredText(codeMemo.analysisRunID, "analysis run ID", 256)
            : null,
          readinessState: optionalText(codeMemo.readinessState, 64) || null,
          includeAnalysis: codeMemo.includeAnalysis !== false,
          definitionHash: optionalText(codeMemo.definitionHash, 256) || null,
          inputSetHash: optionalText(codeMemo.inputSetHash, 256) || null,
          evidenceSetID: optionalText(codeMemo.evidenceSetID, 256) || null,
          evidenceSetHash: optionalText(codeMemo.evidenceSetHash, 256) || null,
          conclusionID: optionalText(codeMemo.conclusionID, 256) || null,
          conclusionHash: optionalText(codeMemo.conclusionHash, 256) || null,
          conclusionApprovalID: optionalText(codeMemo.conclusionApprovalID, 256) || null,
          correctionOfIssuedRecordID: optionalText(codeMemo.correctionOfIssuedRecordID, 256) || null
        }
      : null
  };
  return {
    ...normalized,
    contentHash: createHash("sha256").update(stableReportJSON(normalized)).digest("hex")
  };
}

/**
 * Adapter: lift a stored v1 draft view to a v2-shaped object without rewriting storage.
 * Never mutates the input.
 */
export function adaptReportDraftV1ToV2View(v1Payload, extras = {}) {
  if (!v1Payload || typeof v1Payload !== "object") {
    throw new Error("Invalid Report Draft payload.");
  }
  if (Number(v1Payload.schemaVersion) === reportDraftSchemaVersionV2) {
    return { ...v1Payload };
  }
  if (Number(v1Payload.schemaVersion) !== reportDraftSchemaVersion) {
    throw new Error("Unsupported Report Draft schema version.");
  }
  return {
    ...v1Payload,
    schemaVersion: reportDraftSchemaVersionV2,
    recordType: extras.recordType || "genericReport",
    questionID: extras.questionID || null,
    projectID: extras.projectID || null,
    draftRevision: extras.draftRevision || 1,
    codeMemo: extras.codeMemo || null,
    adaptedFromSchemaVersion: reportDraftSchemaVersion
  };
}

/**
 * Strip unknown v2 fields when presenting to a v1-only client (does not rewrite storage).
 */
export function reportDraftV1CompatibleView(payload) {
  if (!payload || typeof payload !== "object") return payload;
  return {
    schemaVersion: reportDraftSchemaVersion,
    title: payload.title,
    reportDate: payload.reportDate,
    ...(payload.letterhead ? {letterhead:payload.letterhead} : {}),
    ...(payload.pageFormat ? {pageFormat: payload.pageFormat} : {}),
    introduction: payload.introduction,
    blocks: payload.blocks,
    createdBy: payload.createdBy,
    updatedBy: payload.updatedBy
  };
}

export function reportDraftForClient(artifact, projectIDs = []) {
  return {
    id: artifact.envelope.id,
    version: artifact.envelope.version,
    createdAt: artifact.envelope.createdAt,
    updatedAt: artifact.envelope.updatedAt,
    projectIDs,
    ...artifact.payload
  };
}

function manifestSourceClassification(kind) {
  if (kind === "evidence") return "published-code";
  if (kind === "researchAnswer") return "ai-assisted";
  if (["projectFacts", "workboardPreview", "attachment"].includes(kind)) return "project-material";
  return "user-authored";
}

function normalizeEvidenceManifestItem(item, base) {
  return {
    ...base,
    sectionID: requiredText(item.sectionID, "Report evidence section ID", 256),
    sectionNumber: requiredText(item.sectionNumber || item.sectionID, "Report evidence section number", 256),
    codeBook: requiredText(item.codeBook, "Report evidence code book", 256),
    codeEdition: optionalText(item.codeEdition, 256),
    chapter: requiredText(item.chapter || "unknown", "Report evidence chapter", 256),
    ...(["section", "passage", "table", "figure"].includes(item.selectionKind) ? { selectionKind: item.selectionKind } : {}),
    title: requiredText(item.title, "Report evidence title", 1_000),
    passageText: requiredText(item.passageText, "Report evidence passage", 50_000),
    ...(item.figures?.length ? {figures:item.figures.map(figure => {
      if (!item.passageText.includes(figure.text) || !/^https:\/\/per\.codes\/code\/assets\/[a-zA-Z0-9._%-]+\?assetRevision=[a-f0-9]{64}$/.test(figure.url) ||
          !/^[a-f0-9]{64}$/.test(figure.contentHash)) throw Error('Invalid Report source figure.');
      return {text:requiredText(figure.text,'Report figure text',500),url:figure.url,contentHash:figure.contentHash,caption:optionalText(figure.caption,1000)};
    })} : {}),
    ...(Array.isArray(item.tables) && item.tables.length ? { tables: item.tables.map(table => {
      if (!Array.isArray(table.rows) || !table.rows.length || table.rows.length > 1000 ||
          table.rows.some(row => !Array.isArray(row) || !row.length || row.length > 100 || row.some(cell => typeof cell !== "string"))) {
        throw new Error("Invalid Report evidence table.");
      }
      const text = table.rows.map(row => row.join(" | ")).join("\n");
      if (text !== table.text || !item.passageText.includes(text)) throw new Error("Report table does not match its source text.");
      const headerRowCount = table.headerRowCount ?? 0;
      if (!Number.isInteger(headerRowCount) || headerRowCount < 0 || headerRowCount > table.rows.length) {
        throw new Error("Invalid Report table header rows.");
      }
      let cellSpans;
      if (table.cellSpans !== undefined) {
        if (!Array.isArray(table.cellSpans) || table.cellSpans.length > 10_000) throw new Error('Invalid Report table cell spans.');
        cellSpans=table.cellSpans.map(({row,column,rowSpan,colSpan})=>({row,column,rowSpan,colSpan}));
        tableDisplayCells(table.rows,cellSpans);
        for(const span of cellSpans)for(let r=span.row;r<span.row+span.rowSpan;r++)for(let c=span.column;c<span.column+span.colSpan;c++){
          if(table.rows[r]?.[c]!==table.rows[span.row][span.column])throw new Error('Report table span does not match its source cells.');
        }
      }
      let cellSuperscripts;
      if (table.cellSuperscripts !== undefined) {
        const seen=new Set();let count=0;
        if (!Array.isArray(table.cellSuperscripts) || table.cellSuperscripts.length>10000) throw new Error('Invalid Report table superscripts.');
        cellSuperscripts=table.cellSuperscripts.map(({row,column,ranges})=>{
          const key=`${row}:${column}`,value=table.rows[row]?.[column];
          if (!Number.isSafeInteger(row)||row<0||!Number.isSafeInteger(column)||column<0||typeof value!=='string'||seen.has(key)||!Array.isArray(ranges)) throw new Error('Invalid Report table superscripts.');
          seen.add(key);count+=ranges.length;
          if (count>10000||ranges.some(range=>!Array.isArray(range)||range.length!==2||!range.every(Number.isSafeInteger)||range[0]<0||range[1]<=range[0]||range[1]>value.length)) throw new Error('Invalid Report table superscripts.');
          return {row,column,ranges:ranges.map(range=>[...range])};
        });
      }
      return {text, rows: structuredClone(table.rows), headerRowCount,...(cellSpans?.length?{cellSpans}:{}),...(cellSuperscripts?.length?{cellSuperscripts}:{})};
    }) } : {}),
    passageTextHash: requiredText(item.passageTextHash, "Report evidence hash", 256),
    sourceLibraryVersion: requiredText(item.sourceLibraryVersion, "Report evidence source version", 1_024)
  };
}

function normalizeNotebookManifestItem(item, base) {
  return {
    ...base,
    cardID: requiredText(item.cardID || item.sourceID, "Report Notebook card ID", 256),
    cardType: requiredText(item.cardType, "Report Notebook card type", 64),
    title: requiredText(item.title, "Report Notebook title", 500),
    plainText: optionalText(item.plainText, 350_000),
    ...(item.document ? {document:validateNotebookDocument(item.document).document} : {}),
    references: Array.isArray(item.references) ? structuredClone(item.references).slice(0, 100) : []
  };
}

function normalizeResearchManifestItem(item, base) {
  return {
    ...base,
    answerID: requiredText(item.answerID || item.sourceID, "Report Research answer ID", 256),
    conversationID: requiredText(item.conversationID, "Report Research conversation ID", 256),
    question: requiredText(item.question, "Report Research question", 2_000),
    conclusion: requiredText(item.conclusion, "Report Research conclusion", maximumAuthoredTextLength),
    supportedPoints: (Array.isArray(item.supportedPoints) ? item.supportedPoints : [])
      .slice(0, 20)
      .map((point) => ({
        heading: requiredText(point.heading, "Report Research supported-point heading", 500),
        explanation: requiredText(
          point.explanation,
          "Report Research supported-point explanation",
          maximumAuthoredTextLength
        ),
        sectionID: requiredText(point.sectionID, "Report Research supported-point section", 256),
        sourceIDs: (Array.isArray(point.sourceIDs) ? point.sourceIDs : [])
          .slice(0, 100)
          .map((value) => requiredText(value, "Report Research supported-point source", 256))
      })),
    explanation: optionalText(item.explanation, maximumAuthoredTextLength),
    assumptions: (Array.isArray(item.assumptions) ? item.assumptions : []).map((value) => optionalText(value, 2_000)),
    missingFacts: (Array.isArray(item.missingFacts) ? item.missingFacts : []).map((value) => optionalText(value, 2_000)),
    limitations: (Array.isArray(item.limitations) ? item.limitations : []).map((value) => optionalText(value, 2_000)),
    additionalEvidenceNeeded: (Array.isArray(item.additionalEvidenceNeeded) ? item.additionalEvidenceNeeded : [])
      .map((value) => optionalText(value, 2_000)),
    citations: Array.isArray(item.citations) ? structuredClone(item.citations).slice(0, 100) : [],
    evidence: Array.isArray(item.evidence) ? structuredClone(item.evidence).slice(0, 100) : [],
    authorityStatus: optionalText(item.authorityStatus, 64),
    authorityLabel: optionalText(item.authorityLabel, 256),
    codeEdition: optionalText(item.codeEdition, 256),
    codeBasis: item.codeBasis && typeof item.codeBasis === "object"
      ? structuredClone(item.codeBasis)
      : null,
    sourceAsOf: item.sourceAsOf
      ? requiredISO(item.sourceAsOf, "Report Research source date")
      : "",
    disclaimer: optionalText(item.disclaimer, 2_000),
    reviewStatus: requiredText(item.reviewStatus || "unreviewed", "Report Research review status", 64)
  };
}

function normalizeProjectFactsManifestItem(item, base) {
  return {
    ...base,
    sourceID: requiredText(item.sourceID, "Report Project facts source ID", 256),
    title: requiredText(item.title || "Project facts", "Report Project facts title", 500),
    address: optionalText(item.address, 2_000),
    facts: requiredText(item.facts, "Report Project facts", maximumAuthoredTextLength),
    ...(Array.isArray(item.structuredFacts) ? {
      structuredFacts: normalizedResearchProjectStructuredFacts({ structuredFacts: item.structuredFacts }),
      projectionVersion: optionalText(item.projectionVersion || projectFactProjectionVersion, 256)
    } : {})
  };
}

export function normalizeReportManifestItem(item, index = 0) {
  const kind = requiredText(item?.kind, "Report item kind", 64);
  if (!reportDraftBlockKinds.includes(kind)) throw new Error("Unsupported Report manifest item.");
  const base = {
    id: requiredText(item?.id || randomUUID(), "Report item ID", 256),
    kind,
    order: index,
    ...reportSpacingBeforeField(item.spaceBeforePoints),
    ...(item.reportTitle !== undefined ? { reportTitle: optionalText(item.reportTitle, 240) } : {}),
    ...(kind === "researchAnswer" && typeof item.includeResearchMetadata === "boolean" ? { includeResearchMetadata: item.includeResearchMetadata } : {}),
    sourceClassification: manifestSourceClassification(kind),
    ...(item.sourceFormatting !== undefined ? {sourceFormatting: normalizeSourceFormatting(item.sourceFormatting)} : {}),
    ...(item.reportCommentKey ? {reportCommentKey: requiredText(item.reportCommentKey,"Report comment key",256)} : {})
  };
  if (authoredBlockKinds.has(kind)) return { ...base, ...normalizeAuthoredBlock(item, kind), ...(kind === "heading" && item.presentationRole === "comment" ? {presentationRole: "comment"} : {}) };
  if (kind === "evidence") return normalizeEvidenceManifestItem(item, base);
  if (kind === "projectFacts") return normalizeProjectFactsManifestItem(item, base);
  if (kind === "notebookCard") return normalizeNotebookManifestItem(item, base);
  if (kind === "calculation") return normalizeReportCalculation(item, base);
  if (kind === "researchAnswer") return normalizeResearchManifestItem(item, base);
  return {
    ...base,
    sourceID: requiredText(item.sourceID, "Report source ID", 256),
    title: requiredText(item.title || item.label, "Report source title", 500),
    contentType: optionalText(item.contentType, 256),
    contentHash: requiredText(item.contentHash, "Report source hash", 256),
    readPath: optionalText(item.readPath, 2_000)
  };
}

export function immutableReportManifest({
  id = randomUUID(),
  project,
  draftID,
  title,
  reportDate,
  pageFormat = 'letter',
  letterhead,
  author,
  codeEdition,
  items,
  disclaimers,
  presentation = null,
  reportVersion,
  sourceVersions,
  createdAt = new Date().toISOString()
}) {
  const normalizedItems = (Array.isArray(items) ? items : []).map(normalizeReportManifestItem);
  if (!normalizedItems.length) throw new Error("A generated Report requires at least one item.");
  const normalized = {
    id: requiredText(id, "Report Manifest ID", 256),
    immutable: true,
    schemaVersion: reportManifestSchemaVersion,
    generatorVersion: reportGeneratorVersion,
    project: {
      id: requiredText(project?.id, "Report Project ID", 256),
      name: requiredText(project?.name, "Report Project name", 500),
      address: optionalText(project?.address, 1_000),
      description: optionalText(project?.description, maximumAuthoredTextLength)
    },
    draftID: requiredText(draftID, "Report Draft ID", 256),
    title: requiredText(title, "Report title", 300),
    reportDate: requiredISO(reportDate, "Report date"),
    pageFormat: normalizeReportPageFormat(pageFormat),
    ...(letterhead ? {letterhead:normalizeLetterhead(letterhead)} : {}),
    author: {
      userID: requiredText(author?.userID, "Report author user ID", 256),
      displayName: requiredText(author?.displayName || "Per Codes user", "Report author", 500)
    },
    codeEdition: requiredText(codeEdition, "Report code edition", 500),
    items: normalizedItems,
    disclaimers: (Array.isArray(disclaimers) ? disclaimers : [])
      .map((value) => requiredText(value, "Report disclaimer", 5_000)),
    presentation: normalizeReportPresentation(presentation),
    reportVersion: positiveInteger(reportVersion, "Report version"),
    sourceVersions: sourceVersions && typeof sourceVersions === "object" && !Array.isArray(sourceVersions)
      ? structuredClone(sourceVersions)
      : {},
    createdAt: requiredISO(createdAt, "Report creation date")
  };
  return {
    ...normalized,
    contentHash: createHash("sha256").update(stableReportJSON(normalized)).digest("hex")
  };
}

/**
 * Report Manifest v3 for Code Question issued records.
 * Retains all v2 fields and adds question snapshot + lineage metadata.
 * Never mutates stored v1/v2 manifests — create a new immutable v3 record.
 */
export function immutableReportManifestV3({
  id = randomUUID(),
  project,
  draftID,
  title,
  reportDate,
  pageFormat = 'letter',
  letterhead,
  author,
  codeEdition,
  items,
  disclaimers,
  presentation = null,
  reportVersion,
  sourceVersions,
  createdAt = new Date().toISOString(),
  questionSnapshot,
  evidenceSetIdentity = null,
  conclusionRevision = null,
  approval = null,
  issueLineage = null,
  evidenceRoles = null,
  inputSnapshots = null,
  analysisIdentity = null,
  conclusionIdentity = null,
  memoApproval = null
}) {
  const base = immutableReportManifest({
    id,
    project,
    draftID,
    title,
    reportDate,
    pageFormat,
    letterhead,
    author,
    codeEdition,
    items,
    disclaimers,
    presentation,
    reportVersion,
    sourceVersions,
    createdAt
  });
  // Rebuild without v2 contentHash so v3 hash covers the extended body.
  const {
    contentHash: _ignored,
    schemaVersion: _sv,
    generatorVersion: _gv,
    ...rest
  } = base;
  const normalized = {
    ...rest,
    immutable: true,
    schemaVersion: reportManifestSchemaVersionV3,
    generatorVersion: reportGeneratorVersionV3,
    questionSnapshot: {
      questionID: requiredText(questionSnapshot?.questionID, "question snapshot ID", 256),
      displayID: requiredText(questionSnapshot?.displayID, "question display ID", 32),
      title: requiredText(questionSnapshot?.title, "question title", 240),
      questionText: requiredText(questionSnapshot?.questionText, "question text", 8_000),
      definitionRevision: positiveInteger(
        questionSnapshot?.definitionRevision,
        "definition revision"
      ),
      definitionHash: requiredText(questionSnapshot?.definitionHash, "definition hash", 128)
    },
    evidenceSetIdentity: evidenceSetIdentity
      ? {
          evidenceSetID: requiredText(evidenceSetIdentity.evidenceSetID, "evidence set ID", 256),
          version: positiveInteger(evidenceSetIdentity.version, "evidence set version"),
          contentHash: requiredText(evidenceSetIdentity.contentHash, "evidence set hash", 128)
        }
      : null,
    conclusionRevision: conclusionRevision == null
      ? null
      : positiveInteger(conclusionRevision, "conclusion revision"),
    approval: approval
      ? {
          actorUserID: requiredText(approval.actorUserID, "approval actor", 256),
          approvedAt: requiredISO(approval.approvedAt, "approval date"),
          basis: optionalText(approval.basis, 4_000)
        }
      : null,
    issueLineage: issueLineage
      ? {
          issueVersion: positiveInteger(issueLineage.issueVersion, "issue version"),
          predecessorID: issueLineage.predecessorID
            ? requiredText(issueLineage.predecessorID, "predecessor ID", 256)
            : null,
          successorID: issueLineage.successorID
            ? requiredText(issueLineage.successorID, "successor ID", 256)
            : null
        }
      : null,
    evidenceRoles: Array.isArray(evidenceRoles)
      ? evidenceRoles.map((entry) => ({
          snapshotID: requiredText(entry.snapshotID, "evidence role snapshot ID", 256),
          role: requiredText(entry.role, "evidence role", 32),
          analysisEligible: entry.analysisEligible === true,
          qualification: optionalText(entry.qualification, 2_000),
          projectApplicabilityNote: optionalText(entry.projectApplicabilityNote, 2_000)
        }))
      : null,
    inputSnapshots: Array.isArray(inputSnapshots)
      ? inputSnapshots.map((input) => ({
          id: requiredText(input.id, "question input ID", 256),
          inputKind: requiredText(input.inputKind, "question input kind", 64),
          state: requiredText(input.state, "question input state", 64),
          statement: requiredText(input.statement, "question input statement", 4_000),
          revision: positiveInteger(input.revision, "question input revision")
        }))
      : null,
    analysisIdentity: analysisIdentity
      ? {
          analysisRunID: requiredText(analysisIdentity.analysisRunID, "analysis run ID", 256),
          dependencyHash: requiredText(analysisIdentity.dependencyHash, "analysis dependency hash", 256),
          researchAnswerID: requiredText(analysisIdentity.researchAnswerID, "Research answer ID", 256)
        }
      : null,
    conclusionIdentity: conclusionIdentity
      ? {
          conclusionID: requiredText(conclusionIdentity.conclusionID, "conclusion ID", 256),
          revision: positiveInteger(conclusionIdentity.revision, "conclusion revision"),
          contentHash: requiredText(conclusionIdentity.contentHash, "conclusion hash", 256)
        }
      : null,
    memoApproval: memoApproval
      ? {
          approvalID: requiredText(memoApproval.approvalID, "Code Memo approval ID", 256),
          actorUserID: requiredText(memoApproval.actorUserID, "Code Memo approval actor", 256),
          approvedAt: requiredISO(memoApproval.approvedAt, "Code Memo approval date"),
          basis: requiredText(memoApproval.basis, "Code Memo approval basis", 4_000),
          draftHash: requiredText(memoApproval.draftHash, "Code Memo Draft hash", 256)
        }
      : null
  };
  return {
    ...normalized,
    contentHash: createHash("sha256").update(stableReportJSON(normalized)).digest("hex")
  };
}

/**
 * Reader adapter for mixed v1/v2/v3 manifests without mutating storage.
 */
export function reportManifestForClient(manifest) {
  if (!manifest || typeof manifest !== "object") return manifest;
  const version = Number(manifest.schemaVersion) || reportManifestSchemaVersion;
  return {
    ...manifest,
    schemaVersion: version,
    isCodeQuestionManifest: version >= reportManifestSchemaVersionV3 &&
      Boolean(manifest.questionSnapshot?.questionID)
  };
}

/**
 * v1/v2-compatible summary that drops v3-only fields for older clients (view only).
 */
export function reportManifestV2CompatibleView(manifest) {
  if (!manifest || typeof manifest !== "object") return manifest;
  const summary = reportManifestSummary({
    ...manifest,
    schemaVersion: reportManifestSchemaVersion,
    generatorVersion: manifest.generatorVersion || reportGeneratorVersion
  });
  return {
    ...summary,
    schemaVersion: Math.min(Number(manifest.schemaVersion) || 2, reportManifestSchemaVersion)
  };
}

export function reportManifestSummary(manifest) {
  return {
    id: manifest.id,
    projectID: manifest.project.id,
    draftID: manifest.draftID,
    title: manifest.title,
    reportDate: manifest.reportDate,
    ...(manifest.sourceVersions?.editableSnapshot ? {editableCopy:true} : {}),
    pageFormat: manifest.pageFormat || 'letter',
    author: manifest.author,
    codeEdition: manifest.codeEdition,
    reportVersion: manifest.reportVersion,
    itemCount: manifest.items.length,
    presentation: manifest.presentation ? structuredClone(manifest.presentation) : null,
    contentHash: manifest.contentHash,
    generatorVersion: manifest.generatorVersion,
    createdAt: manifest.createdAt
  };
}
