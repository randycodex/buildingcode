import {calculationDraftContent} from './calculation-drafts.js?v=4';

// The durable local store is the outbox. Requests are serialized per project;
// acknowledgements never erase edits made while a save was in flight.
export function calculationProjectSync({store, projectID, request, isCurrent, visible = () => false,
  onChange = () => {}, debounceMs = 500, pollMs = 30000, interval = () => pollMs}) {
  let flight = null, debounce = null, poll = null, rerun = false, stopped = false;
  let knownRevision = '', localVersions = '';
  const versions = () => JSON.stringify(store.projectRecords(projectID).map(item => [item.id,item.serverVersion || 0]).sort());
  let failures = 0;
  let state = 'pending', error = '';
  const notify = () => onChange({state, error});
  const schedulePoll = () => {
    clearTimeout(poll);
    if (stopped || !isCurrent() || !visible()) return;
    const delay = interval();
    if (delay > 0) poll = setTimeout(() => {
      poll = null;
      if (visible() && interval() > 0) void refresh();
    }, Math.max(delay, Math.min(900000, delay * 2 ** failures)));
  };
  async function run(pull) {
    if (stopped || !isCurrent()) return;
    if (flight) {rerun = true; return flight;}
    const current = () => !stopped && isCurrent();
    flight = (async () => {
      state = store.pending(projectID).length ? 'saving' : 'saved'; error = ''; notify();
      if (pull) {
        const token = knownRevision && localVersions === versions() ? knownRevision : '';
        const result = await request('/projects/calculations/list', {projectID, ...(token ? {knownRevision:token} : {})});
        if (!current()) return;
        if (!result.unchanged) {
          store.merge(projectID, result.calculations || []);
          knownRevision = result.revision || '';
          localVersions = versions();
          notify();
        }
      }
      for (const sent of store.pending(projectID)) {
        if (!current()) return;
        try {
          const result = await request('/projects/calculations/save', {projectID, calculationID: sent.id,
            expectedVersion: sent.serverVersion || 0, ...calculationDraftContent(sent)});
          if (!current()) return;
          store.acknowledge(sent, result.calculation);
        } catch (failure) {
          if (!current()) return;
          if (failure.status === 409 && failure.payload?.calculation) {
            store.merge(projectID, [failure.payload.calculation]); rerun = true;
          } else throw failure;
        }
        notify();
      }
      failures = 0;
      state = store.pending(projectID).length ? 'pending' : 'saved'; notify();
    })().catch(failure => {
      if (!current()) return;
      failures = Math.min(5, failures + 1);
      state = 'error'; error = failure.message || 'Calculation sync is unavailable.'; notify();
    }).finally(() => {
      flight = null;
      if (rerun && current()) {rerun = false; schedule();}
      schedulePoll();
    });
    return flight;
  }
  function schedule() {
    clearTimeout(debounce);
    if (stopped || !isCurrent()) return;
    state = store.pending(projectID).length ? 'pending' : 'saved'; error = ''; notify();
    debounce = setTimeout(() => {debounce = null; void run(false);}, debounceMs);
  }
  function refresh() {clearTimeout(debounce); debounce = null; return run(true);}
  return {schedule, refresh, flush: () => run(false),
    status: () => ({state, error}),
    dispose() {stopped = true; clearTimeout(debounce); clearTimeout(poll);}};
}
