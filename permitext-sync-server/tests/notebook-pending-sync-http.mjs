import assert from "node:assert/strict";
import { createServer } from "node:http";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { notebookDraftSaveTitle } from "../public/offline-storage.js";

const temporary = await mkdtemp(join(tmpdir(), "permitext-pending-note-http-"));
Object.assign(process.env, {
  NODE_ENV: "test", VERCEL: "", VERCEL_ENV: "", PERMITEXT_TEST_RESEARCH_MOCK: "1",
  PERMITEXT_SYNC_DATA_PATH: join(temporary, "sync.json"),
  PERMITEXT_LOCAL_PRIVATE_ASSET_PATH: join(temporary, "assets"),
  PERMITEXT_SYNC_GRANT_ADMIN_TOKEN: "synthetic-note-grant"
});
for (const key of ["OPENAI_API_KEY", "DATABASE_URL", "PERMITEXT_SYNC_DATABASE_URL", "POSTGRES_URL", "NEON_DATABASE_URL", "STORAGE_URL", "BLOB_READ_WRITE_TOKEN", "VERCEL_OIDC_TOKEN", "BLOB_STORE_ID"]) delete process.env[key];
const { handleRequest, createFileStoreAdapter } = await import("../app.mjs");
const server = createServer(handleRequest);
await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
const base = `http://127.0.0.1:${server.address().port}`;
const originalFetch = globalThis.fetch;
globalThis.fetch = (input, options) => {
  const url = new URL(typeof input === "string" ? input : input.url);
  assert.equal(url.origin, base, "This synthetic HTTP test forbids external/provider calls.");
  return originalFetch(input, options);
};
const userID = "apple:synthetic-note-owner";
let token;
async function request(path, body, bearer = token) {
  const response = await fetch(`${base}${path}`, {
    method: "POST", headers: { "content-type": "application/json", ...(bearer ? { authorization: `Bearer ${bearer}` } : {}) },
    body: JSON.stringify({ auth: { accountUserID: userID }, ...body })
  });
  return { status: response.status, json: await response.json() };
}
try {
  assert.equal((await request("/admin/lifetime-grants/grant", { userID }, process.env.PERMITEXT_SYNC_GRANT_ADMIN_TOKEN)).status, 200);
  const signedIn = await request("/account/sign-in", { credential: { provider: "apple", providerUserID: "synthetic-note-owner", email: "note@example.test", displayName: "Synthetic test" } });
  assert.equal(signedIn.status, 200);
  token = signedIn.json.account.backendSessionToken;
  const projectID = "synthetic-note-project";
  assert.equal((await request("/sync/push", { batch: { user: { id: userID }, mutations: [{ project: {
    id: "synthetic-project-record", userID, clientID: projectID, name: "Synthetic Note Project",
    codeVersion: "CodeContent/authored/new-york-city/2022-construction-codes/bundle.json#1",
    colorHex: "#334455", sortOrder: 0, updatedAt: "2026-10-14T12:00:00Z"
  } }] } })).status, 200);
  const question = "q".repeat(2_000);
  const answer = { id: "synthetic-saved-answer", projectID, question,
    answer: { answerText: "Synthetic fixture only." }, createdAt: "2026-10-14T12:00:00Z" };
  const adapter = createFileStoreAdapter();
  await adapter.saveResearchAnswer(userID, answer);
  await adapter.saveResearchAnswer("apple:other-owner", { ...answer, id: "foreign-answer" });
  const document = { schema: "permitext-notebook-card", schemaVersion: 2, format: "blocknote-json",
    document: [{ type: "paragraph", content: [{ type: "permitextReference", props: {
      referenceKind: "researchAnswer", referenceID: answer.id, label: `Research: ${question}`
    } }] }] };
  const draft = { projectID, expectedVersion: 0, clientMutationID: "original-create-receipt", cardType: "finding",
    title: notebookDraftSaveTitle({ title: "", document }), document, evidenceLinks: [] };
  const saved = await request("/notebook/cards/save", draft);
  assert.equal(saved.status, 201, JSON.stringify(saved));
  assert.equal(saved.json.card.title, "Untitled Note");
  assert.deepEqual(saved.json.card.references, [{ referenceKind: "researchAnswer", referenceID: answer.id, label: `Research: ${question}` }]);
  const replay = await request("/notebook/cards/save", draft);
  assert.equal(replay.json.replayed, true);
  assert.equal(replay.json.card.id, saved.json.card.id, "Retry creates no duplicate Note.");
  const read = await request("/notebook/cards/get", { projectID, cardID: saved.json.card.id });
  assert.equal(read.status, 200);
  assert.deepEqual(read.json.card.document, saved.json.card.document);
  assert.equal((await request("/notebook/cards/save", { ...draft, title: "Changed receipt" })).status, 409);
  const cardID = saved.json.card.id;
  const editedAtMS = Date.now() - 5_000;
  const initial = await request("/notebook/cards/save", {...draft, clientMutationID: "clocked-create", editedAtMS});
  const clockedID = initial.json.card.id;
  const edit = (id, title, offset, expectedVersion = 1) => ({...draft, cardID: clockedID, clientMutationID: id,
    expectedVersion, title, editedAtMS: editedAtMS + offset});
  const web = edit("web", "Web edit", 100);
  const phone = edit("phone", "Later phone edit", 200);
  assert.equal((await request("/notebook/cards/save", web)).json.card.version, 2);
  const expectConflict = async (attempt, title, version) => {
    const response = await request("/notebook/cards/save", attempt);
    assert.equal(response.status,409);
    assert.equal(response.json.code,"NOTEBOOK_VERSION_CONFLICT");
    assert.equal(response.json.card.title,title);
    assert.equal(response.json.card.version,version);
    return response.json.card;
  };
  await expectConflict(phone, web.title, 2);
  const reviewedPhone = edit("phone-reviewed",phone.title,200,2);
  assert.equal((await request("/notebook/cards/save",reviewedPhone)).json.card.version,3);
  assert.equal((await request("/notebook/cards/save",reviewedPhone)).json.replayed,true);
  await expectConflict(web, phone.title, 3);
  await expectConflict(edit("web-again","Stale client with fast clock",300),phone.title,3);
  const laterWeb = edit("web-reviewed","Latest web edit",300,3);
  assert.equal((await request("/notebook/cards/save",laterWeb)).json.card.version,4);
  await expectConflict(phone,laterWeb.title,4);
  const probe = await request("/notebook/cards/get", {projectID, cardID: clockedID, versionOnly: true});
  assert.deepEqual(probe.json, {version: 4, archivedAt: null});
  assert.equal((await request("/notebook/cards/get", {projectID: "other-project", cardID, versionOnly: true})).status, 404);
  assert.equal((await request("/notebook/cards/save", {...draft, clientMutationID: "clocked-create", editedAtMS})).json.card.version, 4);
  await expectConflict(edit("z-last", "Same millisecond", 300,3),laterWeb.title,4);
  const simultaneous = [edit("newer","Concurrent web",500,4),edit("older","Concurrent phone",400,4)];
  const responses = await Promise.all(simultaneous.map(body => request("/notebook/cards/save", body)));
  assert.deepEqual(responses.map(r=>r.status).sort(),[200,409]);
  const winner = responses.findIndex(r=>r.status === 200);
  const accepted = simultaneous[winner];
  await expectConflict(simultaneous[1-winner],accepted.title,5);
  assert.equal((await request("/notebook/cards/save",accepted)).json.replayed,true);
  assert.equal((await request("/notebook/cards/get", {projectID, cardID: clockedID})).json.card.title,accepted.title);

  const bodyDocument = text => ({ ...document, document: [
    { type: "paragraph", content: [{ type: "text", text, styles: {} }] },
    ...document.document
  ] });
  const bodyDraft = { ...draft, title: "Cross-device body edit", document: bodyDocument("Initial text"),
    clientMutationID: "body-create", editedAtMS };
  const bodyNote = await request("/notebook/cards/save", bodyDraft);
  assert.equal(bodyNote.status, 201);
  const bodyEdit = (clientMutationID, text, editOffset) => ({ ...bodyDraft, cardID: bodyNote.json.card.id,
    expectedVersion: bodyNote.json.card.version, clientMutationID, document: bodyDocument(text),
    editedAtMS: editedAtMS + editOffset });
  const offlinePhone = bodyEdit("offline-phone-body", "Older iPhone body text", 100);
  const onlineWeb = bodyEdit("online-web-body", "Newer web body text", 200);
  const webSave = await request("/notebook/cards/save", onlineWeb);
  assert.equal(webSave.status, 200);
  const savedWebDocument = webSave.json.card.document;
  assert.equal(savedWebDocument.document[0].content[0].text, "Newer web body text");
  assert.deepEqual(savedWebDocument.document.slice(1), bodyNote.json.card.document.document.slice(1));
  const phoneReconnect = await request("/notebook/cards/save", offlinePhone);
  assert.equal(phoneReconnect.status, 409);
  assert.equal(phoneReconnect.json.code, "NOTEBOOK_VERSION_CONFLICT");
  assert.equal(phoneReconnect.json.card.version, webSave.json.card.version);
  assert.deepEqual(phoneReconnect.json.card.document, savedWebDocument,
    "The reconnecting iPhone receives the newer web body on its first upload of the older edit.");
  const bodyRead = await request("/notebook/cards/get", { projectID, cardID: bodyNote.json.card.id });
  assert.equal(bodyRead.status, 200);
  assert.equal(bodyRead.json.card.version, webSave.json.card.version);
  assert.deepEqual(bodyRead.json.card.document, savedWebDocument,
    "Reading the Note after the iPhone upload still returns the web body and its existing reference.");

  const sharedBase = { ...bodyDraft, cardID: bodyNote.json.card.id, expectedVersion: bodyRead.json.card.version };
  const olderOfflineWeb = { ...sharedBase, clientMutationID: "offline-web-body",
    document: bodyDocument("Older offline web text"), editedAtMS: editedAtMS + 300 };
  const newerOfflinePhone = { ...sharedBase, clientMutationID: "newer-offline-phone-body",
    document: bodyDocument("Newer offline iPhone text"), editedAtMS: editedAtMS + 400 };
  const savedPhone = await request("/notebook/cards/save", newerOfflinePhone);
  assert.equal(savedPhone.status, 200);
  const fastClockWeb = {...olderOfflineWeb, clientMutationID:"later-web-stale-body", editedAtMS:editedAtMS+900};
  const current = await expectConflict(fastClockWeb,bodyDraft.title,savedPhone.json.card.version);
  assert.deepEqual(current.document,savedPhone.json.card.document,"A later timestamp cannot erase a different phone body");
  const webReconnect = await request("/notebook/cards/save", olderOfflineWeb);
  assert.equal(webReconnect.status, 409);
  assert.equal(webReconnect.json.code, "NOTEBOOK_VERSION_CONFLICT");
  assert.equal(webReconnect.json.card.version, savedPhone.json.card.version);
  assert.deepEqual(webReconnect.json.card.document, savedPhone.json.card.document);
  const afterWebReconnect = await request("/notebook/cards/get", { projectID, cardID: sharedBase.cardID });
  assert.equal(afterWebReconnect.status, 200);
  assert.equal(afterWebReconnect.json.card.version, savedPhone.json.card.version);
  assert.equal(afterWebReconnect.json.card.document.document[0].content[0].text, "Newer offline iPhone text");
  assert.deepEqual(afterWebReconnect.json.card.document.document.slice(1), bodyNote.json.card.document.document.slice(1));

  const foreign = structuredClone(document);
  foreign.document[0].content[0].props.referenceID = "foreign-answer";
  const rejected = await request("/notebook/cards/save", { ...draft, clientMutationID: "foreign-reference", document: foreign });
  assert.equal(rejected.status, 400);
  assert.match(rejected.json.error, /reference is unavailable/);
  console.log("Pending Note HTTP passed: full Research question, default title, immutable retry identity, owner isolation, and first delayed body uploads in both reconnect orders; no provider calls.");
} finally {
  globalThis.fetch = originalFetch;
  server.closeAllConnections();
  await new Promise(resolve => server.close(resolve));
  await rm(temporary, { recursive: true, force: true });
}
