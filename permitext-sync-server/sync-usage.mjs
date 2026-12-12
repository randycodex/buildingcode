import { AsyncLocalStorage } from 'node:async_hooks';
import { createHash } from 'node:crypto';

const instrumented = new WeakSet();
const scope = new AsyncLocalStorage();
const routes = new Set(['sync/push', 'sync/pull', 'sync/checkpoint', 'projects/artifacts/checkpoint',
  'notebook/cards/list', 'notebook/cards/get', 'notebook/cards/save', 'notebook/assets/upload', 'notebook/assets/read']);

export function syncSeconds(value = process.env.PERMITEXT_ACTIVITY_SYNC_SECONDS) {
  return value === '0' ? 0 : /^\d+$/.test(value) && +value >= 60 && +value <= 3600 ? +value : 90;
}

export function authenticatedSync(userID) {
  const usage = scope.getStore();
  if (usage) usage.principal = createHash('sha256').update('sync-usage-v1:' + userID).digest('hex').slice(0, 24);
}

export function recordCheck(changed) {
  const usage = scope.getStore();
  if (usage) usage.changed = Boolean(changed);
}

// Count SQL statements when the Neon driver actually dispatches them.
// Do not log SQL, parameters, request bodies, or account identifiers.
export function instrumentNeon(config) {
  if (instrumented.has(config)) return;
  instrumented.add(config);
  const original = config.fetchFunction || globalThis.fetch;
  config.fetchFunction = function(url, options) {
    const usage = scope.getStore();
    if (usage) {
      let count = 1;
      if (typeof options?.body === 'string' && options.body.startsWith('{"queries":')) {
        try { count = JSON.parse(options.body).queries.length; } catch { /* One HTTP request */ }
      }
      usage.queries += count;
    }
    return original(url, options);
  };
}

const local = new Map();
const dayStart = () => new Date(Date.now()-29*86400000).toISOString().slice(0,10);
let ready, resumeAfter = 0;
async function connection(databaseURL) {
  if (!databaseURL) return null;
  if (Date.now() < resumeAfter) throw new Error('Counters paused after a storage failure');
  if (!ready) ready = (async () => {
    const { neon } = await import('@neondatabase/serverless');
    const sql = neon(databaseURL, {fetchOptions:{
      // Neon spreads fetchOptions as each statement is dispatched.
      get signal() { return AbortSignal.timeout(1500); }
    }});
    await prepareUsage(sql);
    return sql;
  })().catch(error => { ready = null; throw error; });
  return ready;
}

export async function prepareUsage(sql) {
  await sql`CREATE TABLE IF NOT EXISTS permitext_sync_usage_daily (
      day date NOT NULL, principal text NOT NULL, requests bigint NOT NULL, checks bigint NOT NULL,
      unchanged bigint NOT NULL, failures bigint NOT NULL, bytes bigint NOT NULL, queries bigint NOT NULL,
      PRIMARY KEY(day, principal))`;
}

const counters = ['requests','checks','unchanged','failures','bytes','queries'];
function add(target, row) {
  for (const key of counters) target[key] = (target[key] || 0) + Number(row[key] || 0);
  return target;
}

async function persist(databaseURL, row) {
  if (Date.now() < resumeAfter) return;
  const sql = await connection(databaseURL);
  if (!sql) {
    const key = row.day + row.principal;
    local.set(key, add(local.get(key) || {day:row.day, principal:row.principal}, row));
    return;
  }
  await storeDailyUsage(sql, row);
}

export async function storeDailyUsage(sql, row) {
  await sql`INSERT INTO permitext_sync_usage_daily AS u
    (day,principal,requests,checks,unchanged,failures,bytes,queries)
    VALUES (${row.day},${row.principal},1,${row.checks},${row.unchanged},${row.failures},${row.bytes},${row.queries + 1})
    ON CONFLICT (day,principal) DO UPDATE SET requests=u.requests+1,
      checks=u.checks+excluded.checks, unchanged=u.unchanged+excluded.unchanged,
      failures=u.failures+excluded.failures, bytes=u.bytes+excluded.bytes, queries=u.queries+excluded.queries`;
}

export function withSyncUsage(path, request, run) {
  if (request.method !== 'POST' || !routes.has(path)) return run();
  return scope.run({queries:0}, run);
}

export async function finishSyncUsage(request, response, data, databaseURL) {
  const usage = scope.getStore();
  if (!usage?.principal) return;
  const failed = response.statusCode >= 400;
  const checked = !failed && typeof usage.changed === 'boolean';
  const input = Number(request.headers?.['content-length']);
  const bytes = (Number.isSafeInteger(input) && input > 0 ? input : 0) + (data ? Buffer.byteLength(data) : 0);
  try {
    await scope.exit(() => persist(databaseURL, {
      day:new Date().toISOString().slice(0,10), principal:usage.principal, requests:1,
      checks:Number(checked), unchanged:Number(checked && !usage.changed),
      failures:Number(failed), bytes, queries:usage.queries
    }));
  } catch {
    if (Date.now() >= resumeAfter) {
      console.warn('Sync usage counter unavailable');
      resumeAfter = Date.now() + 60000;
    }
  }
}

export function summarizeSync(rows, rates = {}) {
  const users = new Map();
  for (const row of rows) users.set(row.principal, add(users.get(row.principal) || {principal:row.principal}, row));
  const cost = row => row.requests * rates.perMillion / 1e6 + row.bytes * rates.perGB / 1e9 +
    row.queries * rates.perMillionQueries / 1e6;
  const accounts = [...users.values()].map(row => ({...row, estimate:cost(row)})).sort((a,b) => b.estimate-a.estimate);
  const total = accounts.reduce(add, add({}, {}));
  return {accounts, total, rates, estimate:cost(total), average:accounts.length ? cost(total)/accounts.length : 0,
    maximum:accounts[0]?.estimate || 0};
}

export async function syncUsageReport(databaseURL) {
  const sql = await connection(databaseURL);
  const start = dayStart();
  const rows = sql ? await readDailyUsage(sql, start)
    : [...local.values()].filter(row => row.day >= start);
  const rate = (key, fallback) => {
    const n = Number(process.env[key] || fallback);
    return Number.isFinite(n) && n >= 0 ? n : fallback;
  };
  return {start, seconds:syncSeconds(), storage:sql ? 'Postgres' : 'Process memory',
    ...summarizeSync(rows, {perMillion:rate('PERMITEXT_SYNC_USD_PER_MILLION_REQUESTS',0.60),
      perGB:rate('PERMITEXT_SYNC_USD_PER_GB',0),
      perMillionQueries:rate('PERMITEXT_SYNC_USD_PER_MILLION_QUERIES',0)})};
}

export async function readDailyUsage(sql, start) {
  return sql`SELECT principal, sum(requests) requests, sum(checks) checks,
    sum(unchanged) unchanged, sum(failures) failures, sum(bytes) bytes, sum(queries) queries
    FROM permitext_sync_usage_daily WHERE day >= ${start} GROUP BY principal`;
}
