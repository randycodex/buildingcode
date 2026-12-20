// Render only from the immutable manifest. No live source lookup or snapshot rewrite.
import { ashraeCitation } from './public/ashrae-citation.js';
import {createHash} from 'node:crypto';
const text = (value) => String(value || '').trim();

// Correct a known whitespace defect in the imported BC 1020.6 display only.
// Keep the captured enacted-source text and hash unchanged.
export function reportEvidenceDisplayText(value) {
  return String(value || '').replaceAll(
    'intervening rooms.Where the path of egress travel',
    'intervening rooms. Where the path of egress travel');
}

export function reportResearchPlainText(value) {
  return String(value || '')
    .replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, '$1 ($2)')
    .replace(/(?<!\\)(\*\*|__)(?=\S)([\s\S]*?\S)\1/g, '$2')
    .replace(/(?<![\\\w])([*_])(?=\S)([^\n]*?\S)\1(?!\w)/g, '$2')
    .replace(/`([^`\n]+)`/g, '$1')
    .replace(/^ {0,3}#{1,6}[ \t]+(.+?)(?:[ \t]+#+)?[ \t]*$/gm, '$1')
    .trim();
}

export function reportResearchDisplayText(value) {
  return reportResearchPlainText(value)
    .replace(/\s*[\[(][^)\]]*\b(?:SECTION_ID|PASSAGE_IDS?)\b[^)\]]*[\])]/gi, "")
    .replace(/\s*(?:[;,]\s*)?\b(?:SECTION_ID|PASSAGE_IDS?)\s*:?\s*[A-Za-z0-9._:-]+(?:\s*,\s*[A-Za-z0-9._:-]+)*/gi, "")
    .replace(/\s+([,.;:!?])/g, "$1")
    .replace(/[;,]\s*$/, "")
    .trim();
}

export function reportSectionURL(sectionID) {
  const id = text(sectionID);
  return /^\d+$/.test(id) ? `https://per.codes/open/section/${id}` : '';
}

export function reportCitationLabel(citation, evidence = [], answerEdition = '') {
  return reportCitation(citation, evidence, answerEdition).label;
}

function reportCitation(citation, evidence, answerEdition) {
  const matching = evidence.filter((source) =>
    Boolean(text(citation.sectionID)) && text(source.sectionID) === text(citation.sectionID) &&
    (!(citation.sourceIDs || []).length || (citation.sourceIDs || []).some((id) =>
      [source.sourceID, source.passageID, source.id].includes(id)
    ))
  );
  const source = matching[0] || {};
  const sectionNumber = text(citation.sectionNumber || source.sectionNumber);
  if (!sectionNumber) return {label:'Citation details unavailable in this saved Report; review the original Research evidence.',href:''};
  const code = text(citation.codePrefix || source.codeBook || source.codePrefix);
  const edition = text(citation.codeEdition || source.codeEdition || answerEdition);
  const label = [
    [code, `§ ${sectionNumber}`, text(citation.title || source.title)].filter(Boolean).join(' · '),
    edition || 'Edition not recorded'
  ].join(' — ');
  const external = text(citation.sourceURL || source.sourceURL || citation.url || source.url);
  return {label, href:reportSectionURL(citation.sectionID || source.sectionID) || (/^https:\/\/[^\s]+$/i.test(external) ? external : '')};
}

export function reportCodeBasisLines(manifest) {
  const research = (manifest.items || []).filter((item) => item.kind === 'researchAnswer');
  const editions = [...new Set(research.flatMap((item) => [
    item.codeEdition, ...(item.citations || []).map((citation) => citation.codeEdition)
  ]).map(text).filter(Boolean))];
  const evidence = (manifest.items || []).filter(item => item.kind === 'evidence');
  const evidenceEditions = [...new Set(evidence.map(reportEvidenceEdition))];
  // Compare construction editions only. Zoning revision dates and separately
  // enacted sources are independent of the project's construction code year.
  const projectYear = text(manifest.codeEdition).match(/^(1968|2008|2014|2022) (?:NYC )?(?:Construction Codes|Building Code|Codes)$/i)?.[1];
  const otherYears = new Set();
  if (projectYear) {
    for (const item of evidence) {
      const year = text(item.sourceLibraryVersion).match(/(?:^|\/)(1968|2008|2014|2022)-(?:construction|building)-codes?\b/i)?.[1];
      if (year && year !== projectYear) otherYears.add(year);
    }
  }
  return [
    ...(evidence.length ? [`Included code passages: ${evidenceEditions.join('; ')}`] : []),
    manifest.codeEdition ? `Project default: ${manifest.codeEdition}` : 'Project default: not recorded',
    ...(otherYears.size ? [`Review cited ${[...otherYears].sort().join(' and ')} provisions against the ${projectYear} project default.`] : []),
    ...(research.length ? [
      `Included Research basis: ${editions.length ? editions.join('; ') : 'not recorded; review the original sources'}`,
      'Source applicability must be verified for this Project.'
    ] : [])
  ];
}

export function reportEvidenceEdition(item = {}) {
  if (text(item.codeEdition)) return text(item.codeEdition);
  const version = text(item.sourceLibraryVersion || item.codeVersion);
  if (text(item.codePrefix || item.codeBook) === 'BC68') return '1968 NYC Building Code';
  if (version.includes('2026-zoning-resolution')) return 'NYC Zoning Resolution';
  if (/^NYC Zoning Resolution — text through \d{4}-\d{2}-\d{2}$/i.test(version)) return version;
  if (version.includes('2026-existing-building-code')) return 'NYC Existing Building Code — effective 2027-07-17';
  if (version.includes('2026-enacted-administrative-code')) return 'NYC Administrative Code — through 2026-07-25';
  const year = version.match(/(?:^|\/)(1968|2008|2014|2022|2025)-(?:construction|specialty|building)-codes?\b/i)?.[1];
  return year ? `${year} NYC Codes` : 'Edition not recorded';
}

export function reportCalculationPresentation(item) {
  const input = item.input || {};
  if (!input.area || !input.factor || !Number.isSafeInteger(item.people)) return null;
  const locations = {interior: 'Interior only - no rooftop or terrace', rooftop: 'Rooftop',
    terrace: 'Terrace', mixed: 'Mixed / other'};
  const context = (() => {try {return JSON.parse(item.context);} catch {return [];}})();
  const source = String(context?.[2] || '').includes('/2022-construction-codes/')
    ? '2022 NYC Building Code - Table 1004.1.3' : String(context?.[2] || 'Edition not recorded');
  const custom = input.factorMode === 'custom';
  return {
    result: `${item.people} ${item.people === 1 ? 'person' : 'people'}`,
    equation: `${input.area} ft² ÷ ${input.factor} ft²/person = ${item.people} ${item.people === 1 ? 'person' : 'people'} (rounded up)`,
    rows: [
      {label: 'Function of space', value: input.spaceFunction},
      {label: 'Floor area', value: `${input.area} ft² (${input.areaBasis})`},
      {label: custom ? 'Custom factor' : 'Occupant-load factor', value: `${input.factor} ft²/person`},
      {label: 'Seating', value: 'Without fixed seating'},
      ...(input.spaceLocation ? [{label: 'Location (user-stated)', value: locations[input.spaceLocation] || input.spaceLocation}] : []),
      ...(custom ? [{label: 'BC table factor', value: `${input.tableFactor} ft²/person`},
        {label: 'Reason / reference', value: input.customReason}] : [])
    ],
    basis: String(input.factorBasis || ''), source,
    review: 'Needs review: confirm applicable footnotes, exceptions, and cumulative occupant loads.'
  };
}

// Preview the same source fields that the PDF renders, without trusting HTML.
export function reportItemPreview(item) {
  const parts = [];
  const add = (label, content) => {
    const value = Array.isArray(content) ? content.filter(Boolean).join('\n\n') : String(content || '');
    if (value.trim()) parts.push({kind:'text',label,text:item.kind === 'researchAnswer' ? reportResearchDisplayText(value) : item.kind === 'evidence' ? reportEvidenceDisplayText(value.trim()) : value.trim()});
  };
  if (item.kind === 'evidence') {
    const citation = ashraeCitation(item);
    if (citation) return [{kind:'text', label:'', text:citation.text,
      citationRuns:[{text:citation.label+'\n'}, {text:citation.url, href:citation.url}]}];
    let remaining = item.passageText || '';
    const visuals = [...(item.tables || []).map(table=>({...table,kind:'table'})),...(item.figures || []).map(figure=>({...figure,kind:'image'}))]
      .sort((a,b)=>remaining.indexOf(a.text)-remaining.indexOf(b.text));
    for (const table of visuals) {
      const position = remaining.indexOf(table.text);
      if (position < 0) continue;
      add('',remaining.slice(0,position));
      parts.push(table.kind === 'image' ? {kind:'image',url:table.url,caption:table.caption} :
        {kind:'table',rows:table.rows,headerRowCount:table.headerRowCount || 0,...(table.cellSpans?{cellSpans:table.cellSpans}:{}),...(table.cellSuperscripts?{cellSuperscripts:table.cellSuperscripts}:{})});
      remaining = remaining.slice(position + table.text.length);
    }
    add('',remaining);
  } else if (item.kind === 'researchAnswer') {
    add('Question',item.question);
    if (item.authorityStatus === 'unreviewed') add('Answer status','Fast answer · Unreviewed');
    add('Research basis',[...(item.includeResearchMetadata === false ? [] : [item.authorityLabel || item.authorityStatus,item.codeEdition,item.sourceAsOf]),
      item.codeBasis?.disclosure,item.codeBasis?.limitation]);
    add('Corpus basis', [...(item.codeBasis?.searchedCorpora || []).map(corpus=>({kind:'Searched',corpus})),
      ...(item.codeBasis?.pinnedCorpora || []).map(corpus=>({kind:'Explicit evidence',corpus}))]
      .map(({kind,corpus})=>[kind,corpus.label || corpus.id || 'Research corpus',
        corpus.codeEdition ? `Edition: ${corpus.codeEdition}` : 'Edition not provided',
        corpus.applicabilityStatus ? `Applicability: ${String(corpus.applicabilityStatus).replace(/[-_]+/g,' ')}` : 'Applicability status not provided'].join(' · ')));
    add('Conclusion',item.conclusion);
    add('What the selected evidence establishes',(item.supportedPoints || []).map(point=>[point.heading,point.explanation].filter(Boolean).join(': ')));
    add('Explanation',item.explanation);
    add('Assumptions',item.assumptions);
    add('Project facts to verify',item.missingFacts);
    add('Limits of this answer',item.limitations);
    add('Additional evidence needed',item.additionalEvidenceNeeded);
    const citations = new Map();
    for (const citation of item.citations || []) {
      const {label, href} = reportCitation(citation, item.evidence || [], item.codeEdition);
      if (!citations.get(label) || href) citations.set(label, href);
    }
    if (citations.size) {
      const runs = [...citations].flatMap(([label, href], index) => [
        ...(index ? [{text:'\n\n'}] : []), {text:reportResearchDisplayText(label), ...(href ? {href} : {})}
      ]);
      parts.push({kind:'text',label:'Citations',text:runs.map(run => run.text).join(''),citationRuns:runs});
    }
    add('Professional-use notice',item.disclaimer);
  } else if (item.kind === 'calculation') {
    add('', item.plainText);
    const presentation = reportCalculationPresentation(item);
    if (presentation && parts[0]) parts[0].calculation = presentation;
  } else if (item.kind === 'projectFacts') {
    add('Address',item.address);
    const facts = reportFactPresentation(item);
    add(item.title === 'Project Context' ? 'Project context' : 'Project facts',facts.rows.map(row => [row.text,
      ...[row.qualification,row.source].filter(Boolean).map(id => `[${id}]`)].join(' ')));
    add('Fact qualifications and sources',facts.notes.map((note,index) => `[${index+1}] ${note.kind}: ${note.displayText || note.text}`));
  } else {
    add('',item.plainText || item.text);
  }
  const keyed = parts.map((part,index)=>({...part,key:part.kind === 'table'
    ? `${item.kind}:table:${index}:${createHash('sha256').update(JSON.stringify(part.rows)).digest('hex')}`
    : `${item.kind}:text:${item.reportCommentKey || ''}:${index}`}));
  if (item.kind !== 'researchAnswer' || item.includeResearchMetadata !== false) return keyed;
  const seen = new Set();
  return keyed.filter(part => {
    if (['Question', 'Corpus basis'].includes(part.label)) return false;
    const comparable = part.text.replace(/\s+/g, ' ').trim();
    if (seen.has(comparable)) return false;
    seen.add(comparable); return true;
  });
}

// Compact only the known fact-projection envelope. Unrecognized/legacy prose
// remains verbatim; every qualification and source string stays in the snapshot.
export function reportFactPresentation(item) {
  const notes = [];
  const reference = (kind, value) => {
    if (!value) return null;
    let index = notes.findIndex(note => note.kind === kind && note.text === value);
    if (index < 0) {
      index = notes.length;
      const displayText = kind === 'Qualification' ? value.split(';').map(part => part.trim())
        .filter(part => part !== 'preserve the stated negation, scope and uncertainty').join('; ') : value;
      notes.push({ kind, text: value, ...(displayText !== value ? { displayText: displayText || 'Scope and uncertainty as stated' } : {}) });
    }
    return index + 1;
  };
  const rows = String(item.facts || '').split(/\n\n/).map(original => {
    if (!/^(?:Unknown: )?(?:Building \/ Code|Zoning|Custom) Fact — /.test(original)) return { text: original };
    const marker = ' Original user/source wording: ';
    const position = original.indexOf(marker);
    const source = position < 0 ? '' : original.slice(position + marker.length);
    const line = position < 0 ? original : original.slice(0, position);
    const match = line.match(/ \(([^()]*)\)\.$/);
    if (!match) return { text: original };
    return { text: line.slice(0, match.index),
      qualification: reference('Qualification', match[1]), source: reference('Original user/source wording', source) };
  });
  return { rows, notes };
}
