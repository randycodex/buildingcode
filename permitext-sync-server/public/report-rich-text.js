import {reportTypeOptions,validatedReportStyle} from './report-typography.js';
// Portable authored text only. Code excerpts and Research snapshots never use
// this representation, and no arbitrary HTML or CSS is accepted.
export function reportLinkURL(value) {
  try {
    const url = new URL(String(value || '').trim());
    return ['http:', 'https:', 'mailto:'].includes(url.protocol) ? url.href : '';
  } catch { return ''; }
}

export const reportRunsText = runs => (runs || []).map(run => run.text).join('');
const sameStyle = (a, b) => ['bold', 'italic', 'underline', 'strike', 'highlight', 'href', 'footnote',...Object.keys(reportTypeOptions)].every(key => a[key] === b[key]);
function compact(runs) {
  const result = [];
  for (const run of runs) {
    if (!run.text) continue;
    if (result.length && sameStyle(result.at(-1), run)) result.at(-1).text += run.text;
    else result.push({...run});
  }
  return result;
}
export function sliceReportRuns(runs, start, end) {
  let offset = 0;
  return compact(runs.flatMap(run => {
    const from = Math.max(0, start - offset), to = Math.min(run.text.length, end - offset);
    offset += run.text.length;
    return to > from ? [{...run, text: run.text.slice(from, to)}] : [];
  }));
}
export function trimReportParagraph(text, preserveTrailingSpaces = true) {
  if (preserveTrailingSpaces) return text.trimStart();
  const end = text.trimEnd().length;
  const tail = text.slice(end);
  const lastBreak = Math.max(tail.lastIndexOf('\n'), tail.lastIndexOf('\r'));
  return text.slice(0, end + lastBreak + 1).trimStart();
}

function trimRuns(runs, {paragraph = false, preserveTrailingSpaces = true} = {}) {
  const text = reportRunsText(runs);
  const start = text.length - text.trimStart().length;
  const end = paragraph ? start + trimReportParagraph(text, preserveTrailingSpaces).length : text.trimEnd().length;
  return sliceReportRuns(runs, start, end);
}
export function reportRunsLines(runs) {
  const text = reportRunsText(runs);
  let start = 0;
  return text.split('\n').map(line => {
    const value = sliceReportRuns(runs, start, start + line.length);
    start += line.length + 1;
    return value;
  });
}
export function canonicalReportRuns(value, {list = false, paragraph = false, preserveTrailingSpaces = true} = {}) {
  if (!Array.isArray(value) || value.length > 5000) throw new Error('Invalid Report formatting.');
  let total = 0;
  let runs = value.map(run => {
    if (!run || typeof run.text !== 'string') throw new Error('Invalid Report formatted text.');
    total += run.text.length;
    if (total > 210000) throw new Error('Report formatted text is too long.');
    const result = {text: run.text,...validatedReportStyle(run,reportTypeOptions)};
    for (const key of ['bold', 'italic', 'underline', 'strike', 'highlight']) {
      if (run[key] !== undefined && typeof run[key] !== 'boolean') throw new Error('Invalid Report text style.');
      if (run[key]) result[key] = true;
    }
    if(run.footnote!==undefined) {
      if(typeof run.footnote!=='string' || run.footnote.length>500)throw Error('Footnotes are limited to 500 characters.');
      if(run.footnote.trim())result.footnote=run.footnote.trim();
    }
    if (run.href) {
      if (typeof run.href !== 'string' || run.href.length > 2048 || !reportLinkURL(run.href)) throw new Error('Invalid Report link.');
      result.href = reportLinkURL(run.href);
    }
    return result;
  });
  if (list) {
    const lines = reportRunsLines(runs).map(line => trimRuns(line)).filter(line => reportRunsText(line));
    runs = lines.flatMap((line, index) => index ? [{text:'\n'}, ...line] : line);
  }
  return compact(trimRuns(runs, {paragraph, preserveTrailingSpaces}));
}
export function normalizeReportRuns(value, expectedText, options) {
  const runs = canonicalReportRuns(value, options);
  if (reportRunsText(runs) !== expectedText) throw new Error('Report formatting does not match its text.');
  return runs;
}
export function reportBlockRuns(block) {
  const text = block.kind === 'list' ? (block.items || []).join('\n') : block.text || '';
  return block.richText || [{text}];
}
export function reportRunsDocument(runs) {
  return {type:'doc', content:reportRunsLines(runs).map(line => ({type:'paragraph', content:line.map(run => ({
    type:'text', text:run.text,
    marks:[...['bold','italic','underline','strike','highlight'].filter(key => run[key]).map(type => ({type})),
      ...(Object.keys(reportTypeOptions).some(key=>run[key])?[{type:'reportType',attrs:validatedReportStyle(run,reportTypeOptions)}]:[]),
      ...(run.footnote?[{type:'footnote',attrs:{note:run.footnote}}]:[]),
      ...(run.href ? [{type:'link', attrs:{href:run.href}}] : [])]
  }))}))};
}
export function reportDocumentRuns(doc) {
  return compact((doc.content || []).flatMap((paragraph, index) => [
    ...(index ? [{text:'\n'}] : []),
    ...(paragraph.content || []).map(node => {
      const run = {text:node.type === 'hardBreak' ? '\n' : node.text || ''};
      for (const mark of node.marks || []) {
        if (['bold','italic','underline','strike','highlight'].includes(mark.type)) run[mark.type] = true;
        if(mark.type==='footnote')run.footnote=mark.attrs.note;
        if (mark.type==='reportType') Object.assign(run,validatedReportStyle(mark.attrs,reportTypeOptions));
        if (mark.type === 'link' && reportLinkURL(mark.attrs?.href)) run.href = reportLinkURL(mark.attrs.href);
      }
      return run;
    })
  ]));
}
