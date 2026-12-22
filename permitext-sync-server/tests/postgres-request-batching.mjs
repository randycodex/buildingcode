import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { runInNewContext } from "node:vm";
import { createPostgresAccountLifecycle } from "../account-lifecycle.mjs";
import { createPostgresOrganizationRepository } from "../postgres-organization-repository.mjs";
import { createPostgresRateLimitRepository } from "../postgres-rate-limit-repository.mjs";

const source = await readFile(new URL("../app.mjs", import.meta.url), "utf8");
function method(adapter, name) {
  const start = source.indexOf(`    async ${name}(`, source.indexOf(adapter));
  const end = source.indexOf("\n    },", start);
  assert.ok(start >= 0 && end > start, name);
  return source.slice(start, end + 6);
}
const tag = (parts, ...params) => ({ text: parts.join("?"), params });
const readOnly = { isolationLevel: "RepeatableRead", readOnly: true };

test("only a verified empty normalized store is eligible for legacy import", async () => {
  const start = source.indexOf("  const migrateLegacyStateIfNeeded =");
  const end = source.indexOf("\n  });", start);
  let populated, imports = 0;
  const migrate = runInNewContext(`${source.slice(start, end + 6)}\n migrateLegacyStateIfNeeded`, {
    createSingleFlightInitializer: operation => operation,
    sql: async parts => {
      const query = parts.join("?");
      assert.match(query, /SELECT EXISTS/);
      assert.deepEqual(Array.from(query.matchAll(/FROM permitext_(\w+)/g), m => m[1]),
        ["users", "entitlements", "sessions", "passkey_credentials", "user_content_records",
         "saved_items", "annotations", "projects", "project_items"]);
      return [{ populated }];
    },
    readLegacyStore: async () => ({}), storeHasData: () => true,
    writeNormalizedStore: async () => { imports++; }
  });
  await assert.rejects(migrate(), /readiness/);
  populated = true;
  await migrate();
  assert.equal(imports, 0);
  populated = false;
  await migrate();
  assert.equal(imports, 1);
});

test("normalized rate limiter reuses readiness and fails closed if it cannot verify the schema", async () => {
  const statements = [];
  let ready = false;
  const limits = createPostgresRateLimitRepository(async parts => {
    statements.push(parts.join("?"));
    return [{ request_count: 2 }];
  }, { ensureSchema: async () => { if (!ready) throw Error("unavailable"); } });
  const consume = () => limits.consume({ scope: "sync", principal: "a", limit: 1, windowMs: 60000 });
  await assert.rejects(consume(), /unavailable/);
  assert.equal(statements.length, 0);
  ready = true;
  assert.equal((await consume()).allowed, false);
  assert.equal(statements.length, 2);
  assert.match(statements[0], /INSERT INTO permitext_rate_limit_buckets/);
  assert.match(statements[1], /DELETE FROM permitext_rate_limit_buckets/);
});

test("checkpoint registers the operation and reads only its own cursor in one round trip", async () => {
  let batches = 0;
  const sql = (parts, ...params) => {
    const query = tag(parts, ...params);
    if (/AS session_active/.test(query.text)) return [{ session_active: true, deletion_id: "claimed" }];
    return query;
  };
  sql.transaction = async (queries, options) => {
    assert.deepEqual(options, { isolationLevel: "ReadCommitted" });
    assert.equal(queries.length, 2);
    const [guard, cursor] = queries;
    assert.match(guard.text, /revoked_at IS NULL AND expires_at > now\(\)/);
    assert.match(guard.text, /WHERE permitext_account_lifecycle.deletion_id IS NULL/);
    assert.match(cursor.text, /FROM permitext_sync_events\s+WHERE user_id = \?/);
    assert.match(cursor.text, /WHERE user_id = \? AND deletion_id IS NULL AND operations \? \?::text/);
    assert.deepEqual(cursor.params, ["owner", "owner", guard.params[0]]);
    return [++batches === 1 ? [{ user_id: "owner" }] : [], [{ latest_event_id: "17" }]];
  };
  const lifecycle = createPostgresAccountLifecycle(sql);
  const options = { sessionToken: "synthetic", readSyncRevision: true };
  assert.equal(await lifecycle.begin("owner", "op", options), "17");
  assert.equal(batches, 1);
  await assert.rejects(lifecycle.begin("owner", "late", options), { code: "ACCOUNT_DELETION_IN_PROGRESS" });
});

test("sync metadata reads one user-scoped snapshot, excluding revoked and unrelated memberships", async () => {
  const organization = { id: "org", status: "active" };
  const membership = { userID: "a", status: "active", role: "owner" };
  const other = { userID: "b", status: "active" };
  const checkpoint = { schemaVersion: 1 };
  const names = ["syncResponseMetadata", "listOrganizationsForUser", "listProjectMembershipsForUser", "migrationCheckpoint"];
  const file = runInNewContext(`({${names.map(name => method("function createFileStoreAdapter()", name)).join(",")}})`);
  let reads = 0;
  file.read = async () => {
    reads++;
    return {
      organizations: { org: organization },
      organizationMembershipsByOrganizationID: { org: [membership, other] },
      projectMembershipsByProjectID: { p: [membership, other], q: [{ ...membership, status: "revoked" }] },
      migrationCheckpointsByUserID: { a: { foundation: checkpoint }, b: { foundation: { schemaVersion: 2 } } }
    };
  };
  const expected = { organizationEntries: [{ organization, membership }], projectMemberships: [membership], migrationCheckpoint: checkpoint };
  assert.deepEqual(JSON.parse(JSON.stringify(await file.syncResponseMetadata("a", "foundation"))), expected);
  assert.equal(reads, 1);
  let batches = 0;
  const sql = (...args) => tag(...args);
  sql.transaction = async (queries, options) => {
    assert.deepEqual(options, readOnly);
    assert.deepEqual(queries.map(q => q.params), [["a"], ["a"], ["a", "foundation"]]);
    assert.match(queries[0].text, /memberships.status = 'active'\s+AND organizations.status = 'active'/);
    assert.match(queries[1].text, /WHERE user_id = \? AND status = 'active'/);
    assert.match(queries[2].text, /WHERE user_id = \? AND checkpoint_name = \?/);
    return ++batches === 1 ? [[{ organization, membership }], [{ membership }], [{ checkpoint }]] : [[], [], []];
  };
  const postgres = createPostgresOrganizationRepository(sql);
  assert.deepEqual(await postgres.syncResponseMetadata("a", "foundation"), expected);
  assert.equal(batches, 1);
  assert.deepEqual(await postgres.syncResponseMetadata("a", "foundation"),
    { organizationEntries: [], projectMemberships: [], migrationCheckpoint: null });
});

test("project bootstrap reads links and activity in one snapshot with identical owner and project bounds", async () => {
  let batches = 0;
  const sql = (...args) => tag(...args);
  sql.transaction = async (queries, options) => {
    batches++;
    assert.deepEqual({ ...options }, readOnly);
    assert.equal(queries.length, 2);
    for (const q of queries) {
      assert.deepEqual(q.params, ["owner", "project"]);
      assert.match(q.text, /WHERE user_id = \? AND project_id = \?/);
    }
    assert.match(queries[0].text, /ORDER BY updated_at DESC/);
    assert.match(queries[1].text, /ORDER BY created_at DESC/);
    return [[{ link: { id: 1 } }], [{ event: { id: 2 } }]];
  };
  const queries = source.slice(source.indexOf("  const projectLinksQuery ="), source.indexOf("  async function readLegacyStore()"));
  const postgres = runInNewContext(`${queries}\n({${method("function createPostgresStoreAdapter()", "projectLinksAndActivity")}})`,
    { sql, ensureSchema: async () => {}, safeJSON: value => value });
  const result = await postgres.projectLinksAndActivity("owner", "project");
  assert.deepEqual({ ...result }, { links: [{ id: 1 }], activity: [{ id: 2 }] });
  assert.equal(batches, 1);
});
