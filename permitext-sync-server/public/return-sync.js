// No recurring network timer. Activity is the clock, including after idle.
export const returnSyncIdleMs = 90_000;
let seconds = 90;
export function observeSyncPolicy(value) {
  if (typeof value !== "string" || !/^\d+$/.test(value)) return;
  const n = Number(value);
  if (n === 0 || (n >= 60 && n <= 3600)) seconds = n;
}
export const syncInterval = () => seconds * 1000;

export function bindReturnSyncChecks({window, document, check, context, eligible,
  now = Date.now, interval = syncInterval}) {
  let current = context(), last = now(), flight, failures = 0, retryAt = 0, disposed = false;
  let pendingWorkspace = false;
  async function activity(event) {
    // Window capture sees focus moving between controls in the same tab.
    if (event.type === "focus" && event.target !== window) return;
    const time = now(), key = context(), delay = interval();
    const switched = current !== key;
    if (switched) {
      current = key;
      last = -Infinity;
      retryAt = failures = 0;
      if (flight) pendingWorkspace = true;
    }
    const returning = switched || ["focus", "pageshow", "visibilitychange", "online", "permitext:sync-project"].includes(event.type);
    const spacing = returning ? Math.max(10_000, delay - 90_000) : delay;
    if (disposed || !delay || flight || time < retryAt || time - last < spacing ||
        document.visibilityState !== "visible" || !document.hasFocus() || !eligible()) return;
    last = time;
    // Serialize overlapping checks for this workspace. Each tab keeps its own
    // cursor, so a newly focused tab must still catch up after a handoff.
    const run = async () => {
      if (disposed || key !== context() || !eligible() || !interval() ||
          document.visibilityState !== "visible" || !document.hasFocus()) return;
      const success = await check();
      if (success === false) throw new Error("Sync check deferred");
    };
    const locks = window.navigator?.locks;
    flight = Promise.resolve().then(() => locks
      ? locks.request("percodes-sync:" + key, {ifAvailable:true}, lock => lock ? run() : undefined)
      : run());
    try { await flight; failures = retryAt = 0; }
    catch {
      if (key === current) retryAt = now() + Math.min(900_000, 30_000 * 2 ** Math.min(5, failures++));
    } finally {
      flight = null;
      if (pendingWorkspace && !disposed) {
        pendingWorkspace = false;
        void activity({type:"permitext:sync-project"});
      }
    }
  }
  const bindings = [
    ...["focus", "pageshow", "online"].map(type => [window, type]),
    ...["visibilitychange", "pointerdown", "keydown", "wheel", "touchstart", "permitext:sync-project"].map(type => [document, type])
  ];
  for (const [target, type] of bindings) target.addEventListener(type, activity, {capture:true, passive:true});
  return () => {
    disposed = true;
    for (const [target, type] of bindings) target.removeEventListener(type, activity, {capture:true});
  };
}

// Keep a loaded revision and the exact revisions acknowledged by this browser.
// A local save at revision 8 cannot hide an unseen remote revision 7.
export function observeReturnRevision(previous, revision, {write = false} = {}) {
  revision = Number(revision || 0);
  if (!Number.isSafeInteger(revision) || revision < 0) return previous;
  if (!previous) return {loaded:write ? Math.max(0, revision - 1) : revision, own:write ? [revision] : []};
  return write && revision > previous.loaded
    ? {...previous, own:[...new Set([...previous.own, revision])].sort((a,b) => a-b)} : previous;
}

export function returnRevisionIsNewer(previous, revision) {
  if (!previous) return Number(revision || 0) > 0;
  let known = previous.loaded;
  for (const own of previous.own) { if (own === known + 1) known = own; else if (own > known + 1) break; }
  return Number(revision || 0) > known;
}

export function acknowledgeReturnRevision(previous, revision) {
  const loaded = Math.max(Number(previous?.loaded || 0), Number(revision || 0));
  return {loaded, own:(previous?.own || []).filter(value => value > loaded)};
}

export function hasNewReturnContent(changes, known = new Map()) {
  return Boolean(changes?.truncated || changes?.records?.some(record =>
    Date.parse(known.get(record.recordID) || '') !== Date.parse(record.updatedAt || '')));
}
