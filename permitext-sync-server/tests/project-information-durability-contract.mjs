import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { webcrypto } from "node:crypto";
import vm from "node:vm";

const source = await readFile(new URL("../public/app.js", import.meta.url), "utf8");
const offline = await readFile(new URL("../public/offline-storage.js", import.meta.url), "utf8");
function actual(script, name) {
  const start = script.search(new RegExp(`(?:async )?function ${name}\\(`));
  const end = script.indexOf("\n}", start);
  assert.ok(start >= 0 && end > start, name);
  return script.slice(start, end + 2);
}

const owner = { userID: "synthetic-owner", generation: 1 };
const projectID = "project";
const legacy = {
  accountUserID: owner.userID, projectID, cardID: "project-information",
  title: "Older Project information", document: { text: "Unsent context" }, baseVersion: 3,
  pendingSave: { revision: "legacy-pending", noteID: "server-note", baseVersion: 3, document: { text: "Exact submitted content" } }
};
const note = { accountUserID: owner.userID, projectID, cardID: "normal-note", scope: "notebook-card" };
const deviceDrafts = [legacy, note, { ...legacy, accountUserID: "other-account" }, { ...legacy, projectID: "other-project" }];
const submissions = [];
let generation = owner.generation;
const context = vm.createContext({
  Date,
  navigator: { onLine: true },
  notebookDraftsStoreName: "drafts",
  requestResult: async result => result,
  withOfflineStore: async (_store, mode, read) => {
    assert.equal(mode, "readonly");
    return read({ getAll: () => structuredClone(deviceDrafts) });
  },
  captureAccountRequest: () => owner,
  requireCurrentAccountRequest(identity) {
    assert.equal(identity.userID, owner.userID);
    if (identity.generation !== generation) throw new Error("Account changed.");
  },
  offlineAccountRecoverySnapshot: async () => ({ drafts: structuredClone(deviceDrafts), images: [] }),
  isProAccount: () => true,
  canRetryNotebookDraft: () => true,
  notebookMounts: new Map(),
  async synchronizeNotebookDraft(draft) { submissions.push(draft.cardID); },
  async refreshNotebookPendingStatus() {}
});
vm.runInContext([
  "let notebookDraftSyncPromise = null;",
  actual(offline, "draftScope"),
  actual(offline, "pendingNotebookDrafts"),
  actual(source, "flushPendingNotebookDrafts"),
  actual(source, "notebookDeviceRecoveryBundle")
].join("\n"), context);

assert.doesNotMatch(source, /\bfunction projectNoteEditor\(/);
const pending = await context.pendingNotebookDrafts(owner.userID);
assert.equal(pending.find(draft => draft.cardID === legacy.cardID).scope, "collaboration-note");
await context.flushPendingNotebookDrafts();
await context.flushPendingNotebookDrafts({ automatic: true });
assert.deepEqual(submissions, [note.cardID, note.cardID], "Retired drafts do not replay as Notebook cards.");
const recovery = await context.notebookDeviceRecoveryBundle(projectID, owner);
assert.deepEqual(Array.from(recovery.drafts), [legacy, note], "The export retains exact pending bytes and omits other Projects and accounts.");
generation++;
await assert.rejects(context.notebookDeviceRecoveryBundle(projectID, owner), /Account changed/);
console.log("Retired Project information drafts retain their original save journal, avoid the active Notes sync queue, and remain exportable.");
