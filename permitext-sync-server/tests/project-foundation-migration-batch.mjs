import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";
import vm from "node:vm";
import { ownerScope, projectLinkRecord } from "../project-foundation-contract.mjs";
import { syncProjectIdentity } from "../public/sync-identity.js";

const source = await readFile(new URL("../app.mjs", import.meta.url), "utf8");
function extract(start, end, offset = 0) {
  const from = source.indexOf(start, offset);
  const to = source.indexOf(end, from);
  assert.ok(from >= 0 && to > from, start);
  return source.slice(from, to + end.length);
}
const method = (adapter) => extract("    async saveMigratedProjectLinks(", "\n    },", source.indexOf(adapter));
const userID = "migration-owner", other = "independent-owner", projectID = "project";
const updatedAt = "2026-09-02T00:00:00.000Z";
const section = (sectionID, changes) => ({
  projectSection: { id: "source-" + sectionID, sectionID, folderClientID: projectID, updatedAt, ...changes }
});
const mutations = [
  ...Array.from({length: 500}, (_, index) => section(index + 1)),
  section(1, {id: "duplicate"}), section(501), section(502, {deletedAt: updatedAt}),
  {project: {id: "ref", folderType: "reference"}}, section(503, {folderClientID: "ref"}),
  {workboard: {id: "board", projectID, updatedAt}}
];
const tombstone = { id: "retained", projectID, targetKind: "canonicalSection", targetID: "501", deletedAt: updatedAt };
const store = {projectLinksByUserID: {[userID]: [tombstone], [other]: [{id: "foreign"}]}};
let checkpoint, fileWrites = 0, active, commits = 0;
const transactions = [];
const sql = (parts, ...params) => ({text: parts.join("?"), params});
sql.transaction = async writes => transactions.push(writes);
const sandbox = vm.createContext({
  sql, ensureSchema: async () => {}, createHash, ownerScope, projectLinkRecord, syncProjectIdentity,
  projectFoundationSchemaVersion: 1, projectIdentityForRecord: record => record.id,
  mutationKindAndRecord: item => ({kind: Object.keys(item)[0], record: Object.values(item)[0]}),
  storeAdapter: async () => active, storedMigrationCheckpoint: async () => checkpoint,
  saveStoredMigrationCheckpoint: async (id, key, value) => { commits++; checkpoint = value; },
  pendingLegacyResearchConversations: async function* () {}
});
vm.runInContext([
  extract("function validateMigrationLinkOwners(", "\n}"),
  extract("function deterministicFoundationLinkID(", "\n}"),
  extract("async function migrateLegacyProjectFoundation(", "\n}")
].join("\n"), sandbox);
const file = vm.runInContext("({" + method("function createFileStoreAdapter()") + "})", sandbox);
const postgres = vm.runInContext("({" + method("function createPostgresStoreAdapter()") + "})", sandbox);
file.withMutation = async run => { fileWrites++; return run(store); };
file.foundationMigrationInputs = async id => ({mutations, links: store.projectLinksByUserID[id]});
active = file;
const initial = await sandbox.migrateLegacyProjectFoundation(userID);
assert.equal(initial.migratedProjectSections, 500);
assert.equal(initial.migratedWorkboards, 1);
assert.equal(await sandbox.migrateLegacyProjectFoundation(userID), initial);
assert.equal(fileWrites, 1);
assert.equal(commits, 1);
const [existing, ...batch] = store.projectLinksByUserID[userID];
assert.equal(existing, tombstone);
assert.equal(new Set(batch.map(link => link.id)).size, 501);
assert.equal(batch[0].metadata.legacyRecordID, "source-1");
assert.ok(batch.every(link => link.owner.id === userID));
assert.deepEqual(store.projectLinksByUserID[other], [{id: "foreign"}]);
for (const adapter of [file, postgres]) {
  await adapter.saveMigratedProjectLinks(userID, []);
  await assert.rejects(adapter.saveMigratedProjectLinks(userID, [batch[0], {...batch[1], owner: ownerScope(other)}]), /owner mismatch/);
}
assert.equal(fileWrites, 1);
assert.equal(transactions.length, 0);
await postgres.saveMigratedProjectLinks(userID, batch);
assert.equal(transactions.length, 1);
assert.deepEqual(Array.from(transactions[0], write => JSON.parse(write.params[1]).length), [500, 1]);
for (const {text, params} of transactions[0]) {
  assert.equal(params[0], userID);
  assert.equal(params[2], userID);
  assert.match(text, /ON CONFLICT \(id\) DO UPDATE/);
  assert.match(text, /WHERE permitext_project_links.user_id = \?\s+AND permitext_project_links.updated_at <= EXCLUDED.updated_at/);
}
active = {...postgres, foundationMigrationInputs: async () => ({mutations: [section(505)], links: []})};
sql.transaction = async () => {throw Error("synthetic failure");};
await assert.rejects(sandbox.migrateLegacyProjectFoundation(userID), /synthetic failure/);
assert.equal(commits, 1, "failed migration must not advance its checkpoint");
console.log("Batched project migration passed for 500 sections and one workboard, including retries, owner isolation and rollback.");
