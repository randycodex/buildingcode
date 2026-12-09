// Questions are authored note content, covered by the note's version/conflict
// checks. They inherit that note's linked evidence and saved Assistant answers.
export function normalizeNotebookQuestions(value = []) {
  if (!Array.isArray(value) || value.length > 40) throw new Error('A Note supports up to 40 questions.');
  const ids = new Set();
  const text = (value, label, limit, required = false) => {
    if (value !== undefined && typeof value !== 'string') throw new Error(`Invalid ${label}.`);
    const result = (value || '').trim();
    if ((required && !result) || result.length > limit || /[\u0000-\u0008\u000b\u000c\u000e-\u001f]/.test(result)) {
      throw new Error(`Invalid ${label}.`);
    }
    return result;
  };
  return value.map(question => {
    if (!question || typeof question !== 'object') throw new Error('Invalid Note question.');
    const id = text(question.id, 'question ID', 100, true);
    if (ids.has(id)) throw new Error('Question IDs must be unique within a Note.');
    ids.add(id);
    const status = question.status || 'open';
    if (!['open', 'resolved'].includes(status)) throw new Error('Invalid question status.');
    const kind = question.kind || 'question';
    if (!['question','action'].includes(kind)) throw new Error('Invalid Note item kind.');
    return {id, ...(kind === 'action' ? {kind} : {}), ...(question.includeInReport === true ? {includeInReport:true} : {}), text: text(question.text, 'question', 1000, true),
      why: text(question.why, 'question context', 2000), status,
      resolution: text(question.resolution, 'resolution explanation', 4000, status === 'resolved' && kind === 'question')};
  });
}

export function notebookQuestionsText(questions = []) {
  if (!questions.length) return '';
  return ['Questions and actions', ...questions.map(question => [
    `${question.kind === 'action' ? 'Action' : 'Question'} · ${question.status === 'resolved' ? 'Resolved' : 'Open'}: ${question.text}`,
    question.why ? `Why it matters: ${question.why}` : '',
    question.resolution ? `Resolution: ${question.resolution}` : ''
  ].filter(Boolean).join('\n')), 'Resolution records research progress; it does not certify compliance.'].join('\n\n');
}
