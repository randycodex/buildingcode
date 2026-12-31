import { offlineReference } from "./ashrae-citation.js?v=1";
import { searchCitationQuery } from "./search-citation-query.js?v=1";
import { offlineAssetNamesForChapter, validatedOfflineCodeSources, offlineSourceIdentity, offlineSourceScope, offlineSectionMetadata, resolveOfflineSectionMetadata } from "./offline-code-metadata.js?v=2";
import {codeReferenceRequest, createInstalledCodeReferenceResolver} from "./code-reference-resolution.js?v=5";
export { offlineAssetNamesForChapter, validatedOfflineCodeSources, offlineSourceIdentity, offlineSourceScope, offlineSectionMetadata, resolveOfflineSectionMetadata };
import {downloadedLibraryStatus, readDownloadedLibrary, removeDownloadedLibrary, requestPersistentLibraryStorage} from './downloaded-library.js?v=24';
import { searchRelevanceRank, matchingSearchDefinition, initialSearchGroupLimit, searchVocabulary, searchSpellingSuggestions } from "./search-relevance.js?v=20261110-general-provisions-v2";
import { searchWords, matchesSearchWords, searchWordsSnippet } from "./search-words.js?v=20261025-workspace-chrome-v1379";
import { withCodeAssetRevision } from "./code-asset-identity.js?v=20260923-asset-identity-v1";
import {
  historicalConstructionSyncCodeVersion,
  syncCodeVersion,
  syncCodeVersionForPrefix
} from "./sync-identity.js?v=20261220-project-identity-v9";

const databaseName = "permitext-offline";
const databaseVersion = 6;
const offlineLibrarySchemaVersion = 3;
const metadataStoreName = "metadata";
const chaptersStoreName = "chapters";
const sectionsStoreName = "sections";
const syncSnapshotsStoreName = "sync-snapshots";
const notebookImagesStoreName = "notebook-images";
const notebookDraftsStoreName = "notebook-drafts";
const reportDraftsStoreName = "report-drafts";
const notebookProjectsStoreName = "notebook-projects";
const deletedAccountsStoreName = "deleted-accounts";
const activeLibraryKey = "active-library";
const shellCacheName = "permitext-pro-shell-v2870";
const shellAssetVersion = "20261025-workspace-chrome-v1379";
const offlineAssetVersion = "20260901-2014-code-assets-v15";
const offlineAssetCacheName = `permitext-pro-code-assets-${offlineAssetVersion}`;
const defaultCodeVersion = "CodeContent/authored/new-york-city/2022-construction-codes/bundle.json#1";
const shellURLs = [
  "/web/document-layout.js?v=20261202-report-spacing-v5",
  "/web/report-page-layout.js?v=20261202-pdf-memory-v11",
  "/web/report-page-editor.js?v=6",
  "/web/report-branding.js?v=3",
  "/web/report-templates.js",
  "/web/report-elements.js?v=2",
  "/web/report-review.js?v=1",
  "/web/report-collaboration.js?v=2",
  "/web/document-layout.css?v=38",
  "/web/workspace-fields.css?v=9",
  "/web/fonts/DejaVuSans.ttf?v=3fdf69c",
  "/web/fonts/DejaVuSans-Bold.ttf?v=b184b89",
  "/web/note-research.js?v=1",
  "/web/notebook-content.js?v=9",
  "/web/notebook-titles.js?v=1",
  "/web/project-details-columns.js?v=20261019-project-workflow-v2",
  "/web/workflow-views.js?v=28",
  "/web/notebook-reference-transition.js?v=2",
  "/web/workflow-views.js?v=16",
  "/web/active-code-sources.js",
  "/web/offline-code-metadata.js?v=2",
  "/web/code-reference-resolution.js?v=5",
  "/web/ashrae-citation.js?v=1",
  "/web/downloaded-library.js?v=24",
  "/web/downloaded-library-worker.js?v=23",
  "/web/downloaded-library-core.js?v=16",
  "/web/search-citation-query.js?v=1",
  "/web/settings-columns.js?v=3",
  "/web/project-details-columns.js?v=20261021-project-columns-v3",
  "/web/workspace-button-icons.js?v=20261118-sync-refresh-v1386",
  "/web/minimal-workflow.js",
  "/web/notebook-questions.js?v=3",
  "/web/project-workflow.js?v=20261114-report-source-toggle-v9",
  "/web/search-relevance.js?v=20261110-general-provisions-v2",
  "/web/occupant-load-calculation.js?v=47",
  "/web/calculation-drafts.js?v=5",
  "/web/calculation-project-sync.js?v=5",
  "/web/notebook-passage-blocks.js?v=11",
  "/web/code-amendments.js?v=1",
  "/web/evidence-comments.js?v=6",
  "/web/notebook-passage-disclosure.js?v=9",
  "/web/notebook-answer-format.js?v=1",
  "/web/search-words.js?v=20261025-workspace-chrome-v1379",
  "/web/nyc-property-facts.js?v=20261223-zola-facts-v2",
  "/web/active-code-sources.js?v=2",
  "/web/active-code-search-scope.js",
  "/web/active-code-source-controller.js?v=3",
  "/web/active-code-source-navigation.js",
  "/web/code-asset-identity.js?v=20260923-asset-identity-v1",
  "/web/public-code-revision.js?v=20261027-reference-metadata-v5",
  "/web/workspace-access-gate.js?v=20260923-public-panes-v1",
  "/web/workspace-pane-hydration.js?v=20261202-viewport-panes-v2",
  "/web/reader-search-match.js?v=20261211-matching-v6",
  "/web/reader-evidence-selection.js?v=5",
  "/web/report-autosave.js?v=1",
  "/web/report-presentation.js?v=1",
  "/web/workspace-view-presentation.js?v=5",
  "/web/report-undo.js?v=10",
  "/web/scroll-edge-fades.js?v=14",
  "/web/report-outline.js?v=20261115-outline-insert-v15",
  "/web/report-export-review.js?v=20261202-pdf-memory-v15",
  "/web/report-note-review.js?v=3",
  "/web/report-typography.js",
  "/web/notebook-styles.js",
  "/web/report-rich-text.js",
  "/web/report-rich-text.js?v=3",
  "/web/report-comparison.js?v=20261202-pdf-memory-v33",
  "/web/workspace-resume.js?v=20261208-project-details-v2778",
  "/web/reader-navigation-tree.js?v=20261112-label-case-v3",
  "/web/reader-chapter-extent.js?v=20261222-reader-chapter-start-v6",
  "/web/sync-identity.js",
  "/web/analytics.js?v=20261208-privacy-analytics-v2",
  "/web/workspace-entry.js?v=1",
  "/web/workspace-entry.css?v=2",
  "/marketing/wordmark.svg",
  "/marketing/pc.svg",
  "/favicon.ico",
  "/favicon-32.png",
  "/favicon-16.png",
  "/web/reader-definitions.js?v=20261220-definitions-v89",
  "/web/reader-definition-registry.js?v=20260917-definitions-v87",
  "/web/reader-definition-popover.js?v=20260917-definitions-v87",
  "/web/reader-definition-popover.css?v=20261018-definition-theme-v90",
  "/web/definition-matcher.js?v=20260917-definitions-v87",
  "/web/reader-definition-registry.json?v=20261220-definitions-v89",
  "/web/group-catalog.js?v=20260914-v1",
  "/web/workspace-catalog.js?v=20260914-v1",
  "/web/workspace-layout-sync.js?v=6",
  "/web/project-update-notices.js?v=8",
  "/web/return-sync.js?v=2",
  "/web/project-update-policy.js?v=2",
  "/web/project-fact-edits.js?v=1",
  "/web/web-client-version.js?v=20261231-workspace-v2870",
  "/web/web-app-update.js?v=20261206-homepage-brand-v2770",
  "/web/research-delete-controls.js?v=15",
  "/web/assistant-composer-hint.js?v=2",
  "/web/research-related-provisions.js?v=3",
  "/web/nyc-supplement.js",
  "/web/assistant-photos.js?v=1",
  "/web/research-v2.js?v=67",
  "/web/research-inline-format.js?v=1",
  "/web/research-answer-blocks.js?v=1",
  "/web/research-operation-gate.js?v=2",
  "/web/request-rate-limit.js?v=2",
  "/web/research-answer-links.js?v=1",
  "/web/research-answer-reveal.js?v=1",
  "/web/research-question-rail.js?v=9",
  "/web/research-reader-target.js?v=3",
  "/web/research-discovery-query.js?v=3",
  "/web/research-v2-rollout.js?v=2",
  "/web/research-v2.css?v=79",
  "/web/reader-shortcuts.js?v=22",
  "/web/reader-shortcuts.css?v=36",
  "/web/reader-tabs.js?v=4",
  "/web/reader-tabs.js?v=5",
  "/workspace",
  "/",
  "/marketing/home.css?v=20261218-brand",
  "/marketing/home.js?v=20261213-scroll",
  "/web/manifest.webmanifest?v=20261231-workspace-v2870",
  "/web/icons/permitext-192.png",
  "/web/icons/permitext-512.png",
  "/web/styles.css?v=20261231-workspace-v2870",
  "/web/fonts/ibm-plex-sans-variable-roman.woff2?v=1da12f0",
  "/web/fonts/ibm-plex-sans-variable-italic.woff2?v=1da12f0",
  "/web/fonts/source-serif-4-latin-wght-normal.woff2",
  "/web/fonts/source-serif-4-latin-wght-italic.woff2",
  "/web/app.js?v=20261231-workspace-v2870",
  "/web/settings-copy.js?v=20261231-workspace-v2870",
  "/web/project-artifact-checkpoints.js?v=20260817-research-live-sync-v3",
  "/web/research-progress.js?v=20261005-natural-recovery-v127",
  "/web/research-failure-recovery.js?v=20261005-natural-recovery-v4",
  "/web/client-reliability.js?v=20260923-request-cancellation-v2",
  "/web/offline-storage.js?v=20261231-workspace-v2870",
  "/web/research-intent-state.js?v=20261010-project-message-timeout-v780",
  "/web/sync-conflict-resolution.js?v=20260914-question-opt-in-v2",
  "/web/column-expansion.js?v=20261111-selective-menus-v3",
  "/web/workspace-state.js?v=20261220-project-identity-v1308",
  "/web/recent-view-scope.js?v=1",
  "/web/recent-search-scope.js?v=1",
  "/web/workspace-state.js?v=20261012-workflow-views-v18",
  "/web/project-urls.js?v=1",
  "/web/code-question-workspace.js?v=20261115-project-url-legacy-v3",
  "/web/code-question-client-state.js?v=20261115-project-url-state-v5",
  "/web/code-question-server.js?v=20260817-adaptive-research-answer-v1",
  "/web/code-question-legacy.js?v=20260806-code-question-legacy-v1",
  "/web/code-question-issue.js?v=20261206-homepage-brand-v2770",
  "/web/code-question-define.js?v=20260803-code-question-analyze-v3",
  "/web/code-question-evidence.js?v=20260807-code-question-phase5a-v1",
  "/web/code-question-analysis.js?v=20261206-homepage-brand-v2770",
  "/web/code-question-review.js?v=20261206-homepage-brand-v2770",
  "/web/code-references.js?v=20261206-zoning-reader-v21",
  "/web/sync-identity.js?v=20261220-project-identity-v9",
  "/web/private-workspace-state.js?v=20260912-account-recovery-v8",
  "/web/legacy-workspace-restore.js?v=20261115-project-url-cache-v6",
  "/web/sync-state.js?v=20261021-bulk-clear-index-v4",
  "/web/workflow-views.js?v=12",
  "/web/public-content-cache.js?v=1",
  "/web/report-screen.js?v=20261107-floating-panels-v7",
  "/web/floating-workspace-panel.js?v=6",
  "/web/settings-saved-content.js?v=6",
  "/web/profile-preference-menu.js?v=4",
  "/web/report-library.js?v=20261118-report-resize-v17",
  "/web/notebook-note-menu.js?v=20261231-workspace-v2870",
  "/web/notebook-columns.js?v=4",
  "/web/notebook-columns.js?v=20261202-catalog-cache-v6",
  "/web/reader-block-window.js?v=12",
  "/web/reader-section-visibility.js?v=4",
  "/web/reader-render-batches.js?v=20261012-reader-batches-v1",
  "/web/search-query-session.js?v=20261012-search-session-v2",
  "/web/report-pdf-preview.js?v=20261202-pdf-memory-v6",
  "/web/pdf-preview-assets/pdf.min.js",
  "/web/pdf-preview-assets/pdf.worker.min.js"
];

function requestResult(request, fallbackMessage) {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error || new Error(fallbackMessage));
  });
}

function transactionComplete(transaction, fallbackMessage) {
  return new Promise((resolve, reject) => {
    transaction.oncomplete = () => resolve();
    transaction.onerror = () => reject(transaction.error || new Error(fallbackMessage));
    transaction.onabort = () => reject(transaction.error || new Error(fallbackMessage));
  });
}

function openDatabase() {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open(databaseName, databaseVersion);
    request.onupgradeneeded = () => {
      const database = request.result;
      if (!database.objectStoreNames.contains(metadataStoreName)) {
        database.createObjectStore(metadataStoreName, { keyPath: "key" });
      }
      if (!database.objectStoreNames.contains(chaptersStoreName)) {
        const chapters = database.createObjectStore(chaptersStoreName, { keyPath: "key" });
        chapters.createIndex("installID", "installID");
      }
      if (!database.objectStoreNames.contains(sectionsStoreName)) {
        const sections = database.createObjectStore(sectionsStoreName, { keyPath: "key" });
        sections.createIndex("installID", "installID");
        sections.createIndex("identities", "identities", { multiEntry: true });
      }
      if (!database.objectStoreNames.contains(syncSnapshotsStoreName)) {
        database.createObjectStore(syncSnapshotsStoreName, { keyPath: "userID" });
      }
      if (!database.objectStoreNames.contains(notebookImagesStoreName)) {
        const images = database.createObjectStore(notebookImagesStoreName, { keyPath: "localURL" });
        images.createIndex("accountUserID", "accountUserID");
        images.createIndex("uploadState", "uploadState");
      }
      if (!database.objectStoreNames.contains(notebookDraftsStoreName)) {
        database.createObjectStore(notebookDraftsStoreName, { keyPath: "key" });
      }
      if (!database.objectStoreNames.contains(reportDraftsStoreName)) {
        database.createObjectStore(reportDraftsStoreName, { keyPath: "key" });
      }
      if (!database.objectStoreNames.contains(notebookProjectsStoreName)) {
        database.createObjectStore(notebookProjectsStoreName, { keyPath: "key" });
      }
      if (!database.objectStoreNames.contains(deletedAccountsStoreName)) {
        database.createObjectStore(deletedAccountsStoreName, { keyPath: "accountUserID" });
      }
    };
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error || new Error("Could not open offline code storage."));
  });
}

async function withOfflineStore(storeName, mode, operation, fallbackMessage, accountUserID = null) {
  if (typeof indexedDB === "undefined") throw new Error("Offline Notebook storage is unavailable.");
  const database = await openDatabase();
  try {
    // The tombstone and the private data share a transaction. IndexedDB orders
    // conflicting transactions across tabs, so deletion cannot race a check
    // performed in a separate transaction and then be undone by a late put.
    const transaction = database.transaction([storeName, deletedAccountsStoreName], mode);
    const completion = transactionComplete(transaction, fallbackMessage);
    const requireAccount = async (owner) => {
      const userID = String(owner || "").trim();
      if (!userID || owner !== userID) throw new Error("Private offline data requires a normalized account ID.");
      const deleted = await requestResult(transaction.objectStore(deletedAccountsStoreName).get(userID), fallbackMessage);
      if (deleted) {
        const error = new Error("This account was deleted. Its private offline data is unavailable.");
        error.code = "OFFLINE_ACCOUNT_DELETED";
        throw error;
      }
    };
    try {
      if (accountUserID !== null) await requireAccount(accountUserID);
      const result = await operation(transaction.objectStore(storeName), requireAccount);
      await completion;
      return result;
    } catch (error) {
      try { transaction.abort(); } catch { /* The transaction may already have completed. */ }
      await completion.catch(() => {});
      throw error;
    }
  } finally {
    database.close();
  }
}

// Each editor owns a separate recovery record: two tabs must never overwrite
// one another's unsynced Report, even when they opened the same server draft.
export async function saveReportDraftRecovery({ accountUserID, projectID, editorID, draft }) {
  if (!accountUserID || !projectID || !editorID || !draft || !Array.isArray(draft.blocks)) throw new Error("A Report recovery copy requires an account, Project and editor.");
  const key = JSON.stringify([accountUserID, projectID, editorID]);
  const record = { key, accountUserID, projectID, editorID, draft: structuredClone(draft), updatedAt: new Date().toISOString() };
  return withOfflineStore(reportDraftsStoreName, "readwrite", async store => {
    await requestResult(store.put(record), "Could not retain this Report on this device.");
    return record;
  }, "Could not retain this Report on this device.", accountUserID);
}

export async function reportDraftRecoveries(accountUserID, projectID) {
  return withOfflineStore(reportDraftsStoreName, "readonly", async store =>
    (await requestResult(store.getAll())).filter(record => record.accountUserID === accountUserID && record.projectID === projectID)
      .sort((a,b) => b.updatedAt.localeCompare(a.updatedAt)), "Could not read retained Reports.", accountUserID);
}

export async function deleteReportDraftRecovery(accountUserID, key, expectedDraft) {
  return withOfflineStore(reportDraftsStoreName, "readwrite", async store => {
    const current = await requestResult(store.get(key));
    if (!current || current.accountUserID !== accountUserID || JSON.stringify(current.draft) !== JSON.stringify(expectedDraft)) return false;
    await requestResult(store.delete(key));
    return true;
  }, "Could not clear the saved Report recovery copy.", accountUserID);
}

let useNotebookImageBytes = false;

function readableNotebookImage(record) {
  if (!(record?.blob instanceof ArrayBuffer)) return record;
  return { ...record, blob: new Blob([record.blob], { type: record.contentType }) };
}

export async function stageNotebookImage({ accountUserID, projectID, cardID, assetID, blob, name }) {
  const localURL = `permitext-notebook-local:${assetID}`;
  const record = {
    localURL,
    accountUserID,
    projectID,
    cardID: cardID || "",
    assetID,
    blob,
    name: String(name || "Notebook image"),
    contentType: blob.type,
    size: blob.size,
    uploadState: "pending",
    permanentURL: null,
    error: null,
    createdAt: new Date().toISOString(),
    updatedAt: new Date().toISOString()
  };
  const write = (payload) => withOfflineStore(notebookImagesStoreName, "readwrite", async (store) => {
    const previous = await requestResult(store.get(localURL), "Could not check this Notebook image.");
    if (previous && (previous.accountUserID !== accountUserID || previous.projectID !== projectID)) throw new Error("This local Notebook image belongs to another account or Project.");
    await requestResult(store.put(payload), "Could not store this Notebook image offline.");
  }, "Could not store this Notebook image offline.", accountUserID);
  if (!useNotebookImageBytes) {
    try {
      await write(record);
      return record;
    } catch (error) {
      if (error.name !== "DataCloneError" && error.name !== "UnknownError") throw error;
    }
  }
  // WebKit can disable IndexedDB Blob storage in a private browsing context.
  // Read the bytes before opening a fresh transaction, which rechecks account ownership.
  await write({ ...record, blob: await blob.arrayBuffer() });
  useNotebookImageBytes = true;
  return record;
}

export async function notebookImageRecord(localURL, accountUserID = null) {
  return withOfflineStore(notebookImagesStoreName, "readonly", async (store, requireAccount) => {
    const record = await requestResult(store.get(localURL), "Could not read this offline Notebook image.");
    if (!record || (accountUserID !== null && record.accountUserID !== accountUserID)) return null;
    await requireAccount(record.accountUserID);
    return readableNotebookImage(record);
  }, "Could not read this offline Notebook image.", accountUserID);
}

export async function pendingNotebookImages(accountUserID) {
  return withOfflineStore(notebookImagesStoreName, "readonly", (store) =>
    requestResult(store.index("accountUserID").getAll(accountUserID), "Could not read pending Notebook images."),
  "Could not read pending Notebook images.", accountUserID).then((records) =>
    records.filter((record) => record.uploadState === "pending").map(readableNotebookImage));
}

export async function notebookImagesForProject(accountUserID, projectID, cardID) {
  return withOfflineStore(notebookImagesStoreName, "readonly", (store) =>
    requestResult(store.index("accountUserID").getAll(accountUserID), "Could not read local Notebook images."),
  "Could not read local Notebook images.", accountUserID).then((records) => records.filter((record) =>
    record.projectID === projectID && record.cardID === (cardID || "")).map(readableNotebookImage));
}

export async function markNotebookImageUploaded(localURL, asset, accountUserID = null) {
  return withOfflineStore(notebookImagesStoreName, "readwrite", async (store, requireAccount) => {
    const current = await requestResult(store.get(localURL), "Could not read this Notebook image.");
    if (!current || (accountUserID !== null && current.accountUserID !== accountUserID)) return null;
    await requireAccount(current.accountUserID);
    const next = { ...current, uploadState: "uploaded", permanentURL: asset.url, remoteAsset: asset,
      error: null, updatedAt: new Date().toISOString() };
    store.put(next);
    return readableNotebookImage(next);
  }, "Could not finalize this Notebook image upload.", accountUserID);
}

export async function markNotebookImageUploadError(localURL, message, accountUserID = null) {
  return withOfflineStore(notebookImagesStoreName, "readwrite", async (store, requireAccount) => {
    const current = await requestResult(store.get(localURL), "Could not read this Notebook image.");
    if (!current || (accountUserID !== null && current.accountUserID !== accountUserID)) return null;
    await requireAccount(current.accountUserID);
    const next = { ...current, error: String(message || "Upload failed."), updatedAt: new Date().toISOString() };
    store.put(next);
    return readableNotebookImage(next);
  }, "Could not retain this Notebook upload error.", accountUserID);
}

export async function deleteLocalNotebookImage(localURL, accountUserID = null) {
  await withOfflineStore(notebookImagesStoreName, "readwrite", async (store, requireAccount) => {
    const current = await requestResult(store.get(localURL), "Could not read this Notebook image.");
    if (!current || (accountUserID !== null && current.accountUserID !== accountUserID)) return;
    await requireAccount(current.accountUserID);
    store.delete(localURL);
  }, "Could not remove this local Notebook image.", accountUserID);
}

export async function finalizeNotebookImagesForDocument(accountUserID, projectID, cardID, permanentURLs) {
  const expected = new Set(permanentURLs || []);
  const records = await notebookImagesForProject(accountUserID, projectID, cardID);
  await Promise.all(records
    .filter((record) => record.uploadState === "uploaded" && expected.has(record.permanentURL))
    .map((record) => deleteLocalNotebookImage(record.localURL, accountUserID)));
}

function notebookDraftKey(accountUserID, projectID, cardID) {
  return [accountUserID, projectID, cardID || "new"].join(":");
}

export function notebookDraftSaveTitle(draft) {
  const title = String(draft?.title || "").trim();
  if (title) return title;
  const hasContent = (node) => {
    if (!node) return false;
    if (typeof node === "string") return Boolean(node.trim());
    if (Array.isArray(node)) return node.some(hasContent);
    if (String(node.text || node.plainText || "").trim()) return true;
    if (node.type === "permitextReference" && (node.props?.referenceID || node.attrs?.referenceID)) return true;
    if (node.type === "image" && (node.props?.url || node.attrs?.src || node.attrs?.url)) return true;
    return [node.document, node.content, node.children].some(hasContent);
  };
  // An untouched empty editor is not a Note. Authored content and linked
  // references must still save when the user has not supplied a title.
  return draft?.cardID || hasContent(draft?.document) ? "Untitled Note" : "";
}

function draftScope(record) {
  return record?.scope || (record?.cardID === "project-information" ? "collaboration-note" : "notebook-card");
}

function draftMatches(record, accountUserID, projectID, cardID) {
  return record?.accountUserID === accountUserID && record.projectID === projectID && record.cardID === (cardID || "");
}

export async function saveNotebookDraft({ accountUserID, projectID, cardID, title, document, evidenceLinks = [], openQuestions, questionsEditable, baseVersion, cardType, scope, expectedRevision, updatedAt }) {
  if (!String(accountUserID || "").trim() || !String(projectID || "").trim()) {
    throw new Error("A Notebook draft must belong to an account and Project.");
  }
  if (baseVersion != null && (!Number.isSafeInteger(baseVersion) || baseVersion < 0)) {
    throw new Error("A Notebook draft base version must be a nonnegative integer.");
  }
  return withOfflineStore(notebookDraftsStoreName, "readwrite", async (store) => {
    const key = notebookDraftKey(accountUserID, projectID, cardID);
    const previous = await requestResult(store.get(key), "Could not read this Notebook draft.");
    if (previous && !draftMatches(previous, accountUserID, projectID, cardID)) throw new Error("The Notebook draft identity does not match.");
    // The comparison and preservation must share one IDB transaction. A tab
    // may have loaded an older revision (or no draft) before another tab wrote.
    // Keep both authored versions instead of letting the last checkpoint win.
    const localConflict = previous && expectedRevision !== undefined && previous.revision !== expectedRevision;
    const recoveryCopies = [...(previous?.recoveryCopies || [])];
    if (localConflict) {
      const { recoveryCopies: _copies, pendingSave: _pending, ...copy } = previous;
      recoveryCopies.push(copy);
    }
    const record = {
      key, accountUserID, projectID, cardID: cardID || "", title: String(title || ""), document, evidenceLinks,
      ...(openQuestions !== undefined ? {openQuestions} : {}),
      ...(questionsEditable === true ? {questionsEditable:true} : {}),
      baseVersion: localConflict ? baseVersion ?? (cardID ? null : 0)
        : Number.isSafeInteger(previous?.baseVersion) && Number.isSafeInteger(baseVersion)
        ? Math.max(previous.baseVersion, baseVersion)
        : baseVersion != null ? baseVersion : previous?.baseVersion ?? (cardID ? null : 0),
      cardType: cardType || previous?.cardType || "finding",
      scope: scope || draftScope(previous || { cardID }),
      ...(previous?.pendingSave ? { pendingSave: previous.pendingSave } : {}),
      ...(previous?.recoveryConflict || localConflict ? { recoveryConflict: true,
        acceptedCardID: previous.acceptedCardID, acceptedBaseVersion: previous.acceptedBaseVersion } : {}),
      ...(recoveryCopies.length ? { recoveryCopies } : {}),
      revision: crypto.randomUUID(), updatedAt: updatedAt || new Date().toISOString()
    };
    store.put(record);
    return record;
  }, "Could not save this Notebook draft offline.", accountUserID);
}

// Called only after the user has compared the retained versions. Server
// version checking and any immutable in-flight journal remain in force.
export async function resolveNotebookDraftCopiesAfterReview(accountUserID, projectID, cardID, expectedRevision) {
  return withOfflineStore(notebookDraftsStoreName, "readwrite", async (store) => {
    const key = notebookDraftKey(accountUserID, projectID, cardID);
    const current = await requestResult(store.get(key), "Could not read the device versions under review.");
    if (!draftMatches(current, accountUserID, projectID, cardID) || !expectedRevision || current.revision !== expectedRevision) {
      const error = new Error("The device draft changed during review. Compare the current versions again.");
      error.code = "OFFLINE_DRAFT_REVISION_CHANGED";
      throw error;
    }
    if (!current.recoveryCopies?.length) return current;
    const { recoveryCopies: _copies, recoveryConflict: _conflict, ...content } = current;
    const next = { ...content, ...(current.acceptedCardID ? { recoveryConflict: true } : {}),
      revision: crypto.randomUUID(), updatedAt: new Date().toISOString() };
    store.put(next);
    return next;
  }, "Could not retain the reviewed device draft.", accountUserID);
}

export async function loadNotebookDraft(accountUserID, projectID, cardID) {
  return withOfflineStore(notebookDraftsStoreName, "readonly", async (store) => {
    const record = await requestResult(store.get(notebookDraftKey(accountUserID, projectID, cardID)), "Could not load this Notebook draft.");
    return draftMatches(record, accountUserID, projectID, cardID) ? { ...record, scope: draftScope(record) } : null;
  }, "Could not load this Notebook draft.", accountUserID);
}

export async function deleteNotebookDraft(accountUserID, projectID, cardID, expectedRevision) {
  return withOfflineStore(notebookDraftsStoreName, "readwrite", async (store) => {
    const key = notebookDraftKey(accountUserID, projectID, cardID);
    const current = await requestResult(store.get(key), "Could not read the saved draft revision.");
    if (!draftMatches(current, accountUserID, projectID, cardID) ||
        (expectedRevision !== undefined && current.revision !== expectedRevision)) return false;
    store.delete(key);
    return true;
  }, "Could not clear this Notebook draft.", accountUserID);
}

export async function beginNotebookDraftSave(accountUserID, projectID, cardID, revision, prepared = {}) {
  return withOfflineStore(notebookDraftsStoreName, "readwrite", async (store) => {
    const key = notebookDraftKey(accountUserID, projectID, cardID);
    const current = await requestResult(store.get(key), "Could not read the Notebook draft to synchronize.");
    if (!draftMatches(current, accountUserID, projectID, cardID) || current.recoveryConflict) {
      const error = new Error("This Notebook draft needs local recovery before it can synchronize.");
      error.code = "OFFLINE_DRAFT_RECOVERY_REQUIRED";
      throw error;
    }
    if (current.pendingSave) return current.pendingSave;
    if (!revision || current.revision !== revision) {
      const error = new Error("The Notebook draft changed before synchronization began. Retry its current revision.");
      error.code = "OFFLINE_DRAFT_REVISION_CHANGED";
      throw error;
    }
    if (Object.hasOwn(prepared, "noteID") && typeof prepared.noteID !== "string") {
      throw new Error("A prepared Project note ID must be a string.");
    }
    const pendingSave = {
      accountUserID, projectID, cardID: current.cardID, revision: current.revision,
      baseVersion: current.baseVersion, cardType: current.cardType || "finding", scope: draftScope(current),
      title: draftScope(current) === "notebook-card" ? notebookDraftSaveTitle(current) : current.title,
      ...(Object.hasOwn(prepared, "noteID") ? { noteID: prepared.noteID } : {}),
      document: Object.hasOwn(prepared, "document") ? prepared.document : current.document,
      evidenceLinks: current.evidenceLinks || [],
      ...(prepared.omitQuestionUpdates ? { omitQuestionUpdates: true }
        : current.openQuestions !== undefined ? {openQuestions: current.openQuestions} : {}),
      updatedAt: current.updatedAt
    };
    store.put({ ...current, pendingSave });
    return pendingSave;
  }, "Could not retain the pending Notebook save.", accountUserID);
}

// Preserve retired feature data in account recovery exports, outside the sync
// queue. This shares the caller's transaction with journal/acknowledgement work.
function retainNotebookQuestionRecovery(store, current) {
  store.put({ ...current, key: `${current.key}:question-recovery:${current.revision}`,
    scope: "notebook-question-recovery", recoveredAt: new Date().toISOString() });
}

export async function retireRejectedNotebookQuestionSave(accountUserID, projectID, cardID, submittedRevision) {
  return withOfflineStore(notebookDraftsStoreName, "readwrite", async store => {
    const key = notebookDraftKey(accountUserID, projectID, cardID);
    const current = await requestResult(store.get(key), "Could not read the rejected Notebook save.");
    if (!draftMatches(current, accountUserID, projectID, cardID) || current.pendingSave?.revision !== submittedRevision || current.recoveryConflict) {
      throw new Error("The Notebook draft changed while retaining its rejected save. Retry the current draft.");
    }
    retainNotebookQuestionRecovery(store, current);
    const { pendingSave: _pending, ...content } = current;
    const next = { ...content, revision: crypto.randomUUID(), updatedAt: new Date().toISOString() };
    store.put(next);
    return next;
  }, "Could not retain the rejected Notebook metadata.", accountUserID);
}

export async function recordNotebookDraftSaveError(accountUserID, projectID, cardID, revision, message, {rejected = false, retryNeedsReview = false} = {}) {
  return withOfflineStore(notebookDraftsStoreName, "readwrite", async store => {
    const key = notebookDraftKey(accountUserID, projectID, cardID);
    const current = await requestResult(store.get(key), "Could not read the pending Notebook save.");
    if (!draftMatches(current, accountUserID, projectID, cardID) || current.pendingSave?.revision !== revision) return current;
    if (!rejected) {
      const next = {...current,lastError:message,retryNeedsReview}; store.put(next); return next;
    }
    // Only a server-confirmed validation rejection can retire a receipt. Keep
    // its exact content in recovery; a timeout must replay the original bytes.
    store.put({...current,key:`${key}:save-recovery:${revision}`,scope:"notebook-save-recovery",rejectedAt:new Date().toISOString()});
    const {pendingSave: _rejected, ...content} = current;
    const next = {...content,lastError:message,retryNeedsReview,revision:current.revision === revision ? crypto.randomUUID() : current.revision};
    store.put(next); return next;
  }, "Could not retain the Notebook save error.", accountUserID);
}

export async function acknowledgeNotebookDraft(accountUserID, projectID, oldCardID, submittedRevision, savedCard) {
  if (!submittedRevision || !savedCard?.id || !Number.isSafeInteger(savedCard.version) || savedCard.version < 1) {
    throw new Error("Acknowledging a Notebook draft requires its submitted revision and saved card version.");
  }
  return withOfflineStore(notebookDraftsStoreName, "readwrite", async (store) => {
    const key = notebookDraftKey(accountUserID, projectID, oldCardID);
    const current = await requestResult(store.get(key), "Could not read the submitted Notebook draft.");
    if (!draftMatches(current, accountUserID, projectID, oldCardID)) return { acknowledged: false, draft: null };
    if (current.recoveryConflict) return { acknowledged: false, conflict: true, draft: current };
    if (current.pendingSave
      ? current.pendingSave.revision !== submittedRevision
      : current.revision !== submittedRevision) {
      return { acknowledged: false, stale: true, draft: current };
    }
    if (current.revision === submittedRevision) {
      if (current.pendingSave?.omitQuestionUpdates && current.openQuestions?.length &&
          JSON.stringify(current.openQuestions) !== JSON.stringify(savedCard.openQuestions || [])) {
        retainNotebookQuestionRecovery(store, current);
      }
      store.delete(key);
      return { acknowledged: true, draft: null };
    }
    const nextKey = notebookDraftKey(accountUserID, projectID, savedCard.id);
    const { pendingSave: _acknowledgedSave, ...unsubmittedDraft } = current;
    const next = { ...unsubmittedDraft, key: nextKey, cardID: savedCard.id,
      baseVersion: Math.max(Number(current.baseVersion || 0), savedCard.version), scope: draftScope(current) };
    if (nextKey !== key) {
      const target = await requestResult(store.get(nextKey), "Could not check the newer Notebook draft.");
      if (target && target.revision !== current.revision) {
        // Two different local revisions must both remain recoverable. Bind the
        // old checkpoint to the accepted server card but keep its distinct key.
        // Callers must surface this conflict instead of replaying it silently.
        const retained = { ...next, key, cardID: current.cardID, recoveryConflict: true,
          acceptedCardID: savedCard.id, acceptedBaseVersion: savedCard.version };
        store.put(retained);
        return { acknowledged: false, conflict: true, draft: retained };
      }
      store.delete(key);
    }
    store.put(next);
    return { acknowledged: false, draft: next };
  }, "Could not acknowledge the saved Notebook draft.", accountUserID);
}

// This operation is reserved for a user's explicit review of the local draft
// against currentServerCard. It never silently rebases an automatic retry.
export async function rebaseNotebookDraftAfterReview(accountUserID, projectID, cardID, expectedRevision, currentServerCard) {
  if (!expectedRevision || !currentServerCard?.id || !Number.isSafeInteger(currentServerCard.version) || currentServerCard.version < 1) {
    throw new Error("Reviewing a Notebook conflict requires the local revision and current server card version.");
  }
  return withOfflineStore(notebookDraftsStoreName, "readwrite", async (store) => {
    const key = notebookDraftKey(accountUserID, projectID, cardID);
    const current = await requestResult(store.get(key), "Could not read the reviewed Notebook draft.");
    if (!draftMatches(current, accountUserID, projectID, cardID) || current.revision !== expectedRevision) {
      const error = new Error("The local draft changed after review. Review its current text before saving.");
      error.code = "OFFLINE_DRAFT_REVISION_CHANGED";
      throw error;
    }
    if (current.recoveryCopies?.length) {
      const error = new Error("Compare the other device drafts before reviewing the server version.");
      error.code = "OFFLINE_DRAFT_RECOVERY_REQUIRED";
      throw error;
    }
    const nextKey = notebookDraftKey(accountUserID, projectID, currentServerCard.id);
    if (nextKey !== key) {
      const target = await requestResult(store.get(nextKey), "Could not check another local Notebook draft.");
      if (target && target.revision !== current.revision) {
        const error = new Error("Another local draft exists for this card. Both drafts were retained for review.");
        error.code = "OFFLINE_DRAFT_REKEY_CONFLICT";
        throw error;
      }
    }
    const { pendingSave: _pending, recoveryConflict: _conflict,
      acceptedCardID: _acceptedID, acceptedBaseVersion: _acceptedVersion, ...content } = current;
    const next = { ...content, key: nextKey, cardID: currentServerCard.id,
      lastError: "", retryNeedsReview: false, baseVersion: currentServerCard.version, revision: crypto.randomUUID(), updatedAt: new Date().toISOString() };
    if (key !== nextKey) store.delete(key);
    store.put(next);
    return next;
  }, "Could not retain the reviewed Notebook draft.", accountUserID);
}

export async function pendingNotebookDrafts(accountUserID) {
  return withOfflineStore(notebookDraftsStoreName, "readonly", async (store) =>
    (await requestResult(store.getAll(), "Could not read saved Notebook drafts."))
      .filter((draft) => draft.accountUserID === accountUserID && !["notebook-question-recovery","notebook-save-recovery"].includes(draft.scope)).map((draft) => ({ ...draft, scope: draftScope(draft) })),
  "Could not read saved Notebook drafts.", accountUserID);
}

function notebookProjectKey(accountUserID, projectID) {
  return [accountUserID, projectID].join(":");
}

export async function saveNotebookProjectSnapshot({
  accountUserID,
  projectID,
  foundation,
  cardPayload
}) {
  return withOfflineStore(notebookProjectsStoreName, "readwrite", async (store) => {
    const key = notebookProjectKey(accountUserID, projectID);
    const current = await requestResult(store.get(key), "Could not read the cached Notebook.");
    if (current && (current.accountUserID !== accountUserID || current.projectID !== projectID)) throw new Error("The cached Notebook identity does not match.");
    const record = { ...(current || {}), key, accountUserID, projectID, foundation, cardPayload,
      cardDocuments: current?.cardDocuments || {}, updatedAt: new Date().toISOString() };
    store.put(record);
    return record;
  }, "Could not cache this Notebook for offline use.", accountUserID);
}

export async function saveNotebookCardSnapshot(accountUserID, projectID, card) {
  return withOfflineStore(notebookProjectsStoreName, "readwrite", async (store) => {
    const current = await requestResult(store.get(notebookProjectKey(accountUserID, projectID)), "Could not read the cached Notebook.");
    if (!current || current.accountUserID !== accountUserID || current.projectID !== projectID) return null;
    const record = { ...current, cardDocuments: { ...(current.cardDocuments || {}), [card.id]: card },
      updatedAt: new Date().toISOString() };
    store.put(record);
    return record;
  }, "Could not cache this Notebook card for offline use.", accountUserID);
}

export async function deleteNotebookCardSnapshot(accountUserID, projectID, cardID) {
  await withOfflineStore(notebookProjectsStoreName, "readwrite", async (store) => {
    const current = await requestResult(store.get(notebookProjectKey(accountUserID, projectID)), "Could not read the cached Notebook.");
    if (!current || current.accountUserID !== accountUserID || current.projectID !== projectID) return;
    const cardDocuments = { ...(current.cardDocuments || {}) };
    delete cardDocuments[cardID];
    const cards = (current.cardPayload?.cards || []).filter((card) => card.id !== cardID);
    store.put({
      ...current,
      cardPayload: { ...(current.cardPayload || {}), cards },
      cardDocuments,
      updatedAt: new Date().toISOString()
    });
  }, "Could not update this offline Notebook.", accountUserID);
}

export async function offlineAccountRecoverySnapshot(accountUserID) {
  const [drafts, images, projects, syncSnapshot] = await Promise.all([
    withOfflineStore(notebookDraftsStoreName, "readonly", (store) => requestResult(store.getAll()), "Could not read retained drafts.", accountUserID),
    withOfflineStore(notebookImagesStoreName, "readonly", (store) => requestResult(store.index("accountUserID").getAll(accountUserID)), "Could not read retained images.", accountUserID),
    withOfflineStore(notebookProjectsStoreName, "readonly", (store) => requestResult(store.getAll()), "Could not read retained Projects.", accountUserID),
    loadOfflineSyncSnapshot(accountUserID)
  ]);
  return { accountUserID, drafts: drafts.filter((record) => record.accountUserID === accountUserID),
    images: images.filter((record) => record.accountUserID === accountUserID).map(readableNotebookImage),
    projects: projects.filter((record) => record.accountUserID === accountUserID), syncSnapshot };
}

export async function loadNotebookProjectSnapshot(accountUserID, projectID) {
  return withOfflineStore(notebookProjectsStoreName, "readonly", async (store) => {
    const record = await requestResult(store.get(notebookProjectKey(accountUserID, projectID)), "Could not load this offline Notebook.");
    return record?.accountUserID === accountUserID && record.projectID === projectID ? record : null;
  }, "Could not load this offline Notebook.", accountUserID);
}

async function metadataRecord() {
  if (typeof indexedDB === "undefined") return null;
  const database = await openDatabase();
  try {
    const transaction = database.transaction(metadataStoreName, "readonly");
    return await requestResult(
      transaction.objectStore(metadataStoreName).get(activeLibraryKey),
      "Could not read offline code status."
    ) || null;
  } finally {
    database.close();
  }
}

function sectionIdentityValues(installID, section) {
  return Array.from(new Set([
    section?.id,
    section?.sectionID,
    section?.webSectionID
  ].map((value) => String(value || "").trim()).filter(Boolean)))
    .map((value) => `${installID}:${value}`);
}

function offlineSectionCodeVersion(record, chapter, metadata) {
  const prefix = String(record.codePrefix || chapter?.codePrefix || "").trim().toUpperCase();
  if (!prefix || (chapter?.codePrefix && prefix !== chapter.codePrefix)) return "";
  const construction = ["BC", "AC", "PC", "MC", "FGC"].includes(prefix);
  const sectionID = Number(record.id || record.sectionID);
  const historical = sectionID >= 41_000_000 && sectionID < 42_000_000;
  const expectedVersion = construction
    ? historical ? historicalConstructionSyncCodeVersion : defaultCodeVersion
    : syncCodeVersionForPrefix(prefix);
  if (!construction && expectedVersion === defaultCodeVersion) return "";
  const versions = [...new Set([record.codeVersion, chapter?.codeVersion]
    .filter((value) => String(value || "").trim()).map(syncCodeVersion))];
  if (versions.length > 1) return "";
  let version = versions[0] || "";
  if (!version && construction && !historical && sectionID > 0 && sectionID < 15_000_000) {
    // Legacy downloads used an unversioned chapter index. Only its current
    // Construction records can inherit the install's Construction identity.
    // The top-level label never identifies ZR, EBC, or administrative content.
    const installedConstruction = (metadata.libraries || []).find((library) =>
      library.id === "nyc-2022-construction-codes" &&
      library.syncCodeVersion && syncCodeVersion(library.syncCodeVersion) === expectedVersion
    );
    version = installedConstruction?.syncCodeVersion || (
      metadata.codeVersion && syncCodeVersion(metadata.codeVersion) === expectedVersion
        ? metadata.codeVersion : ""
    );
  }
  return version && syncCodeVersion(version) === expectedVersion ? expectedVersion : "";
}

function chapterSectionRecord(installID, chapter, section) {
  const blocks = Array.isArray(section.blocks) ? section.blocks : [];
  const plainText = blocks.map((block) => block.plainText || "").join("\n\n").trim();
  return {
    key: `${installID}:${section.id}`,
    installID,
    identities: sectionIdentityValues(installID, section),
    id: section.id,
    sectionID: Number(section.id),
    webSectionID: section.webSectionID || null,
    chapterID: chapter.id,
    codePrefix: chapter.codePrefix || "BC",
    codeVersion: section.codeVersion || chapter.codeVersion || "",
    codeSectionID: chapter.codeSectionID || null,
    chapterNumber: chapter.chapterNumber || "",
    sectionNumber: section.sectionNumber || "",
    title: section.title || "Section",
    headerLine: section.headerLine || "",
    headingLine: section.headingLine || "",
    blocks,
    plainText,
    searchText: [
      section.sectionNumber,
      section.title,
      section.headerLine,
      section.headingLine,
      plainText
    ].filter(Boolean).join(" ").toLowerCase()
  };
}

async function writeDownloadedChapter(installID, chapter) {
  const database = await openDatabase();
  try {
    const transaction = database.transaction([chaptersStoreName, sectionsStoreName], "readwrite");
    transaction.objectStore(chaptersStoreName).put({
      key: `${installID}:${chapter.id}`,
      installID,
      chapter
    });
    const sectionStore = transaction.objectStore(sectionsStoreName);
    (chapter.sections || []).forEach((section) => {
      sectionStore.put(chapterSectionRecord(installID, chapter, section));
    });
    await transactionComplete(transaction, "Could not store an offline code chapter.");
  } finally {
    database.close();
  }
}

async function deleteRecordsForInstall(store, installID) {
  const index = store.index("installID");
  const request = index.openKeyCursor(IDBKeyRange.only(installID));
  await new Promise((resolve, reject) => {
    request.onsuccess = () => {
      const cursor = request.result;
      if (!cursor) {
        resolve();
        return;
      }
      store.delete(cursor.primaryKey);
      cursor.continue();
    };
    request.onerror = () => reject(request.error || new Error("Could not remove an offline code version."));
  });
}

async function deleteInstall(installID) {
  if (!installID || typeof indexedDB === "undefined") return;
  const database = await openDatabase();
  try {
    const transaction = database.transaction([chaptersStoreName, sectionsStoreName], "readwrite");
    const completion = transactionComplete(transaction, "Could not remove an incomplete offline download.");
    await Promise.all([
      deleteRecordsForInstall(transaction.objectStore(chaptersStoreName), installID),
      deleteRecordsForInstall(transaction.objectStore(sectionsStoreName), installID)
    ]);
    await completion;
  } finally {
    database.close();
  }
}

async function activateInstall(record) {
  const previous = await metadataRecord();
  const database = await openDatabase();
  try {
    const transaction = database.transaction(metadataStoreName, "readwrite");
    transaction.objectStore(metadataStoreName).put({ key: activeLibraryKey, ...record });
    await transactionComplete(transaction, "Could not activate the offline code library.");
  } finally {
    database.close();
  }
  if (previous?.installID && previous.installID !== record.installID) {
    await deleteInstall(previous.installID);
  }
}

const offlineChapterBodyLimit = 25;
const offlineRequestTimeoutMilliseconds = 30_000;

function requireOfflineDownloadActive(signal) {
  if (signal?.aborted) throw signal.reason || new Error("Offline download canceled.");
}

async function readOfflineResponse(path, signal, read) {
  requireOfflineDownloadActive(signal);
  const controller = new AbortController();
  const abort = () => controller.abort(signal.reason);
  signal?.addEventListener("abort", abort, { once: true });
  const timeout = setTimeout(() => controller.abort(new Error(
    "Offline download timed out. Check your connection and try the download again."
  )), offlineRequestTimeoutMilliseconds);
  try {
    const response = await fetch(path, { cache: "no-store", signal: controller.signal });
    if (!response.ok) throw new Error(`Offline download failed: ${response.status}. Try the download again.`);
    const result = await read(response);
    requireOfflineDownloadActive(controller.signal);
    return result;
  } catch (error) {
    requireOfflineDownloadActive(controller.signal);
    throw error;
  } finally {
    clearTimeout(timeout);
    signal?.removeEventListener("abort", abort);
  }
}

async function fetchJSON(path, signal) {
  return readOfflineResponse(path, signal, (response) => response.json());
}

async function mapWithConcurrency(items, concurrency, worker, signal) {
  requireOfflineDownloadActive(signal);
  const controller = new AbortController();
  const abort = () => controller.abort(signal.reason);
  signal?.addEventListener("abort", abort, { once: true });
  let nextIndex = 0;
  try {
    const runners = Array.from({ length: Math.min(concurrency, items.length) }, async () => {
      try {
        while (nextIndex < items.length) {
          requireOfflineDownloadActive(controller.signal);
          const index = nextIndex++;
          await worker(items[index], index, controller.signal);
        }
      } catch (error) {
        controller.abort(error);
      }
    });
    // Finish/abort every in-flight worker before cleanup or UI failure. Otherwise
    // surviving workers can recreate deleted rows and overwrite the error with progress.
    await Promise.all(runners);
    requireOfflineDownloadActive(controller.signal);
  } finally {
    signal?.removeEventListener("abort", abort);
  }
}

async function downloadOfflineChapter(summary, signal, onProgress, publicCorpusRevision = "") {
  const route = `/code/chapters/${encodeURIComponent(summary.id)}`;
  const publicPin = publicCorpusRevision ? `&expectedPublicCorpusRevision=${encodeURIComponent(publicCorpusRevision)}` : "";
  const manifestPayload = await fetchJSON(`${route}?bodyContract=2${publicPin}`, signal);
  const manifest = manifestPayload.chapter;
  if (String(manifest?.id) !== String(summary.id) || manifest?.bodyContract !== 2 ||
      !/^[a-f0-9]{64}$/.test(manifest.corpusRevision || "") || !manifest.codeVersion ||
      !Array.isArray(manifest.sections) || manifest.codePrefix !== summary.codePrefix ||
      (summary.codeVersion && syncCodeVersion(summary.codeVersion) !== syncCodeVersion(manifest.codeVersion))) {
    throw new Error("A code chapter changed during download or its revision is unavailable. Try the download again.");
  }
  const chapter = { ...manifest, sections: manifest.sections.map(section => ({ ...section })) };
  if (Number(summary.id) === 32000013) {
    chapter.sections = manifest.sections.map(offlineReference);
    const total = chapter.sections.length;
    chapter.bodyRange = {start: 0, end: total, total, complete: true};
    onProgress?.({completed: total, total});
    return {chapter, downloadedBytes: JSON.stringify(chapter).length};
  }
  let downloadedBytes = JSON.stringify(manifestPayload).length;
  let start = 0;
  while (start < chapter.sections.length) {
    requireOfflineDownloadActive(signal);
    const payload = await fetchJSON(
      `${route}?include=body&bodyContract=2&expectedCorpusRevision=${encodeURIComponent(chapter.corpusRevision)}&bodyStart=${start}&bodyLimit=${offlineChapterBodyLimit}${publicPin}`,
      signal
    );
    const page = payload.chapter;
    const sections = page?.sections;
    const range = page?.bodyRange;
    const end = Math.min(start + offlineChapterBodyLimit, chapter.sections.length);
    if (String(page?.id) !== String(chapter.id) || page?.bodyContract !== 2 ||
        page.corpusRevision !== chapter.corpusRevision || page.codeVersion !== chapter.codeVersion ||
        page.codePrefix !== chapter.codePrefix) {
      throw new Error("A code chapter changed during download. Try the download again.");
    }
    if (!Array.isArray(sections) || range?.start !== start || range?.end !== end ||
        range?.total !== chapter.sections.length || sections.length !== end - start ||
        sections.some((section, index) => String(section.id) !== String(chapter.sections[start + index].id) || !Array.isArray(section.blocks))) {
      throw new Error("An offline chapter download was incomplete. Try the download again.");
    }
    sections.forEach((section, index) => {
      chapter.sections[start + index] = { ...chapter.sections[start + index], ...section };
    });
    downloadedBytes += JSON.stringify(payload).length;
    start = end;
    onProgress?.({ completed: start, total: chapter.sections.length });
  }
  chapter.bodyRange = { start: 0, end: start, total: start, complete: true };
  return { chapter, downloadedBytes };
}

function offlineAssetURL(name, assetRevision = "") {
  if (/^[a-f0-9]{64}$/.test(assetRevision)) return `/code/assets/${encodeURIComponent(name)}?assetRevision=${assetRevision}`;
  return `/code/assets/${encodeURIComponent(name)}?v=${offlineAssetVersion}`;
}

async function cacheOfflineAssets(assetNames, options = {}) {
  if (!assetNames.length) return 0;
  const cache = await caches.open(options.assetRevision
    ? `permitext-pro-code-assets-revision-${options.assetRevision}` : offlineAssetCacheName);
  let completed = 0;
  let downloadedBytes = 0;
  options.onProgress?.({
    completed: 0,
    total: assetNames.length,
    percent: 0,
    phase: "Downloading figures",
    unit: "figures"
  });
  await mapWithConcurrency(assetNames, 4, async (name, _index, signal) => {
    const url = offlineAssetURL(name, options.assetRevision);
    downloadedBytes += await readOfflineResponse(url, signal, async (response) => {
      if (options.assetRevision && response.headers.get("x-permitext-asset-revision") !== options.assetRevision) {
        throw new Error("A code figure revision changed during download. Try the download again.");
      }
      const bytes = await response.arrayBuffer();
      requireOfflineDownloadActive(signal);
      const headers = new Headers(response.headers);
      // arrayBuffer() has already decoded HTTP compression.
      headers.delete("content-encoding");
      headers.delete("content-length");
      await cache.put(url, new Response(bytes, { headers }));
      return bytes.byteLength;
    });
    requireOfflineDownloadActive(signal);
    completed += 1;
    options.onProgress?.({
      completed,
      total: assetNames.length,
      percent: Math.round((completed / assetNames.length) * 100),
      phase: "Downloading figures",
      unit: "figures"
    });
  }, options.signal);
  return downloadedBytes;
}

// Only retain HTML whose entry point belongs to this shell generation.
async function isMatchingWorkspaceShell(response) {
  const html = await response.clone().text();
  const expected = shellURLs.find((url) => url.startsWith("/web/app.js?"));
  const scripts = html.match(/<script\b[^>]*>/gi) || [];
  return scripts.some((script) => {
    const source = script.match(/\bsrc\s*=\s*(["'])(.*?)\1/i)?.[2];
    if (!source) return false;
    const url = new URL(source.replace(/&amp;/g, "&"), self.location.origin);
    return url.origin === self.location.origin && `${url.pathname}${url.search}` === expected;
  });
}

async function cacheCoherentShell(cache) {
  // Fetch once and validate the entire generation before replacing any known-good entry.
  const entries = await Promise.all(shellURLs.map(async (url) => {
    const response = await fetch(url, { cache: "no-cache" });
    if (!response.ok || response.status === 206 || response.headers.get("vary")?.trim() === "*") {
      throw new Error("Offline app installation failed. Please try again.");
    }
    if (url === "/workspace" && !(await isMatchingWorkspaceShell(response))) {
      throw new Error("The app was updated during offline preparation. Reload and try again.");
    }
    // Drain each body while other requests are still arriving. Holding unread
    // responses until the all-fetch barrier can exhaust browser connections.
    // Keep the original Response (including its URL/redirect metadata) for CacheStorage.
    await response.clone().arrayBuffer();
    return [url, response];
  }));
  await Promise.all(entries.filter(([url]) => url !== "/workspace").map(([url, response]) => cache.put(url, response)));
  const workspace = entries.find(([url]) => url === "/workspace");
  await cache.put(...workspace);
}

async function hasCoherentCachedShell(cache) {
  const workspace = await cache.match("/workspace");
  if (!workspace?.ok || !(await isMatchingWorkspaceShell(workspace))) return false;
  const entries = await Promise.all(shellURLs.map((url) => cache.match(url)));
  return entries.every((response) => response?.ok && response.status !== 206);
}

export async function prepareOfflineShell() {
  if (!("serviceWorker" in navigator) || !("caches" in window)) {
    throw new Error("This browser does not support offline installation.");
  }
  let timer;
  let worker;
  let onStateChange;
  const preparation = (async () => {
    const registration = await navigator.serviceWorker.register("/service-worker.js", { scope: "/" });
    // register() can resolve before an existing registration finishes its update check.
    if (!registration.installing) await registration.update();
    worker = registration.installing || registration.waiting;
    if (worker) {
      await new Promise((resolve, reject) => {
        onStateChange = () => {
          if (worker.state === "activated" || (worker.state === "installed" && registration.active)) resolve();
          else if (worker.state === "redundant") reject(new Error("Offline app installation failed. Please try the download again."));
        };
        worker.addEventListener("statechange", onStateChange);
        onStateChange();
      });
    }
    const cache = await caches.open(shellCacheName);
    if (worker?.state === "installed" && registration.active) {
      // A complete update intentionally waits while older controlled tabs remain.
      // Keep this document's proven shell; fetching its obsolete manifest from
      // the newer server would mix generations or fail an otherwise usable download.
      if (!navigator.serviceWorker.controller || !(await hasCoherentCachedShell(cache))) {
        throw new Error("The app update is ready, but this tab's offline app is incomplete. Close all Per Codes tabs and reopen the app before preparing offline access.");
      }
      return registration;
    }
    await navigator.serviceWorker.ready;
    // A first install already cached this generation before activation. Repair only an incomplete shell.
    if (!await hasCoherentCachedShell(cache)) await cacheCoherentShell(cache);
    return registration;
  })();
  try {
    return await Promise.race([
      preparation,
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error("Offline app preparation timed out. Check your connection and try the download again.")), 45000);
      })
    ]);
  } finally {
    clearTimeout(timer);
    if (worker && onStateChange) worker.removeEventListener("statechange", onStateChange);
  }
}

export async function downloadOfflineLibrary(options = {}) {
  if (typeof indexedDB === "undefined") {
    throw new Error("This browser does not provide offline code storage.");
  }
  const installID = crypto.randomUUID();
  const downloadedAt = new Date().toISOString();
  const referencedAssetNames = new Set();
  let downloadedBytes = 0;
  let completed = 0;
  try {
    options.onProgress?.({ completed: 0, total: 1, percent: 0, phase: "Preparing offline app" });
    await prepareOfflineShell();
    const revisionPayload = await fetchJSON("/code/revision", options.signal);
    if (revisionPayload.cacheContract !== 1 || !/^[a-f0-9]{64}$/.test(revisionPayload.corpusRevision || "") ||
        !/^[a-f0-9]{64}$/.test(revisionPayload.assetRevision || "")) {
      throw new Error("The public code revision is unavailable. Try the download again.");
    }
    const corpusRevision = revisionPayload.corpusRevision;
    const assetRevision = revisionPayload.assetRevision;
    const publicPin = `expectedPublicCorpusRevision=${encodeURIComponent(corpusRevision)}`;
    const [indexPayload, librariesPayload] = await Promise.all([
      fetchJSON(`/code/chapters?${publicPin}`, options.signal),
      fetchJSON(`/code/libraries?${publicPin}`, options.signal)
    ]);
    // The default index excludes historical Construction, even though the
    // library catalog advertises it. Include its separately addressed edition.
    const historicalIndex = (librariesPayload.libraries || []).some((library) =>
      library.syncCodeVersion === historicalConstructionSyncCodeVersion
    ) ? await fetchJSON(`/code/chapters?version=${encodeURIComponent(historicalConstructionSyncCodeVersion)}&${publicPin}`, options.signal)
      : { chapters: [] };
    const chapters = [...new Map([...(indexPayload.chapters || []), ...(historicalIndex.chapters || [])]
      .map((chapter) => [String(chapter.id), chapter])).values()];
    if (!chapters.length) throw new Error("No code chapters were available for offline download.");
    options.onProgress?.({
      completed: 0,
      total: chapters.length,
      percent: 0,
      phase: "Downloading codes",
      unit: "chapters"
    });
    let sectionCount = 0;
    const chapterFractions = new Map();
    const reportChapterProgress = (detail = "") => options.onProgress?.({
      completed,
      total: chapters.length,
      percent: Math.round([...chapterFractions.values()].reduce((sum, value) => sum + value, 0) / chapters.length * 100),
      phase: "Downloading codes",
      unit: "chapters",
      detail
    });
    await mapWithConcurrency(chapters, 4, async (summary, _index, signal) => {
      const result = await downloadOfflineChapter(summary, signal, (page) => {
        requireOfflineDownloadActive(signal);
        chapterFractions.set(summary.id, page.total ? page.completed / page.total : 1);
        reportChapterProgress(`${summary.codePrefix} ${summary.chapterNumber || ""}: ${page.completed} of ${page.total} sections`);
      }, corpusRevision);
      const chapter = { ...summary, ...result.chapter, assetRevision };
      chapter.sections = chapter.sections.map(section => ({ ...section,
        blocks: (section.blocks || []).map(block => withCodeAssetRevision(block, assetRevision)) }));
      if (!chapter?.id) throw new Error(`Chapter ${summary.id} did not return offline content.`);
      const versions = new Set((chapter.sections || []).map((section) =>
        offlineSectionCodeVersion({ ...section, codePrefix: chapter.codePrefix }, chapter, librariesPayload)
      ));
      if (versions.size > 1 || versions.has("") ||
          (summary.codeVersion && chapter.codeVersion &&
            syncCodeVersion(summary.codeVersion) !== syncCodeVersion(chapter.codeVersion))) {
        throw new Error(`Chapter ${summary.id} did not identify one exact offline code edition.`);
      }
      chapter.codeVersion = [...versions][0] || chapter.codeVersion || "";
      offlineAssetNamesForChapter(chapter).forEach((name) => referencedAssetNames.add(name));
      downloadedBytes += result.downloadedBytes;
      requireOfflineDownloadActive(signal);
      await writeDownloadedChapter(installID, chapter);
      requireOfflineDownloadActive(signal);
      sectionCount += chapter.sections.length;
      completed += 1;
      reportChapterProgress();
    }, options.signal);
    downloadedBytes += await cacheOfflineAssets([...referencedAssetNames].sort(), {
      assetRevision,
      onProgress: options.onProgress,
      signal: options.signal
    });
    requireOfflineDownloadActive(options.signal);
    const finalRevision = await fetchJSON(`/code/revision?${publicPin}`, options.signal);
    if (finalRevision.cacheContract !== 1 || finalRevision.corpusRevision !== corpusRevision || finalRevision.assetRevision !== assetRevision) {
      throw new Error("The public code revision changed during download. Try the download again.");
    }
    requireOfflineDownloadActive(options.signal);
    await activateInstall({
      corpusRevision,
      assetRevision,
      installID,
      librarySchemaVersion: offlineLibrarySchemaVersion,
      codeVersion: options.codeVersion || defaultCodeVersion,
      assetVersion: offlineAssetVersion,
      downloadedAt,
      chapterCount: chapters.length,
      sectionCount,
      downloadedBytes,
      ...(librariesPayload.codeSources ? { codeSources: validatedOfflineCodeSources(librariesPayload.codeSources) } : {}),
      libraries: librariesPayload.libraries || [],
      codeTrustProfiles: librariesPayload.codeTrustProfiles || []
    });
    void requestPersistentLibraryStorage();
    return offlineLibraryStatus();
  } catch (error) {
    await deleteInstall(installID).catch(() => {});
    throw error;
  }
}

export async function offlineLibraryStatus() {
  const managed = await downloadedLibraryStatus().catch(() => null);
  if (managed?.available) return managed;
  const record = await metadataRecord();
  if (!record?.installID) {
    return { available: false, supported: managed?.supported ?? typeof indexedDB !== "undefined", pending: managed?.pending };
  }
  return {
    ...record,
    pending: managed?.pending,
    downloadSupported: managed?.supported ?? true,
    available: true,
    supported: true
  };
}

export async function saveOfflineSyncSnapshot(userID, content, {onlineBaseline = false} = {}) {
  const normalizedUserID = String(userID || "").trim();
  if (!normalizedUserID || content?.userID !== normalizedUserID || typeof indexedDB === "undefined") return false;
  if (!onlineBaseline && !(await offlineLibraryStatus())?.installID) return false;
  return withOfflineStore(syncSnapshotsStoreName, "readwrite", (store) => {
    store.put({
      userID: normalizedUserID,
      savedAt: new Date().toISOString(),
      content: {
        userID: normalizedUserID,
        pulledAt: content.pulledAt || null,
        latestEventID: content.latestEventID ?? null,
        syncSchemaVersion: content.syncSchemaVersion,
        entitlementFingerprint: content.entitlementFingerprint,
        contentMapVersion: Number(content.contentMapVersion || 0),
        entitlement: content.entitlement || null,
        mutations: Array.isArray(content.mutations) ? content.mutations : []
      }
    });
    return true;
  }, "Could not save the offline account snapshot.", normalizedUserID);
}

export async function loadOfflineSyncSnapshot(userID, {onlineBaseline = false} = {}) {
  const normalizedUserID = String(userID || "").trim();
  if (!normalizedUserID || typeof indexedDB === "undefined") return null;
  if (!onlineBaseline && !(await offlineLibraryStatus())?.installID) return null;
  return withOfflineStore(syncSnapshotsStoreName, "readonly", async (store) => {
    const record = await requestResult(store.get(normalizedUserID), "Could not read the offline account snapshot.");
    // Never reassign a mismatched snapshot to the active account, including
    // during foreground refresh or recovery. Leave stored bytes untouched.
    return record?.userID === normalizedUserID && record.content?.userID === normalizedUserID
      ? record.content : null;
  }, "Could not read the offline account snapshot.", normalizedUserID);
}

export async function removeOfflineLibrary() {
  await removeDownloadedLibrary();
  if (typeof indexedDB !== "undefined") {
    const database = await openDatabase();
    try {
      const stores = [metadataStoreName, chaptersStoreName, sectionsStoreName];
      const transaction = database.transaction(stores, "readwrite");
      const completion = transactionComplete(transaction, "Could not remove downloaded codes.");
      stores.forEach((name) => transaction.objectStore(name).clear());
      await completion;
    } finally {
      database.close();
    }
  }
  if ("caches" in window) {
    await Promise.all((await caches.keys())
      .filter((name) => name.startsWith("permitext-pro-"))
      .map((name) => caches.delete(name)));
  }
}

// Run only after the new public library is fully active. Keep private drafts,
// image queues, account snapshots and the coherent app shell untouched.
export async function retireLegacyOfflineLibrary() {
  const record = await metadataRecord();
  if (!record?.installID) return;
  await deleteInstall(record.installID);
  const database = await openDatabase();
  try {
    const tx = database.transaction(metadataStoreName, 'readwrite'), done = transactionComplete(tx);
    const store = tx.objectStore(metadataStoreName);
    const current = await requestResult(store.get(activeLibraryKey));
    if (current?.installID === record.installID) store.delete(activeLibraryKey);
    await done;
  } finally { database.close(); }
}

// Only confirmed account deletion may erase private local work. Sign-out,
// subscription changes, and removing public downloads never call this path.
export async function deleteOfflineAccountData(accountUserID) {
  const userID = String(accountUserID || "").trim();
  if (!userID) throw new Error("An account is required to delete private local data.");
  if (typeof indexedDB === "undefined") return;
  const database = await openDatabase();
  try {
    const names = [syncSnapshotsStoreName, notebookImagesStoreName, notebookDraftsStoreName, notebookProjectsStoreName, reportDraftsStoreName];
    const transaction = database.transaction([...names, deletedAccountsStoreName], "readwrite");
    const completion = transactionComplete(transaction, "Could not remove this account's private local work.");
    transaction.objectStore(deletedAccountsStoreName).put({ accountUserID: userID, deletedAt: new Date().toISOString() });
    names.forEach((name) => {
      const request = transaction.objectStore(name).openCursor();
      request.onsuccess = () => {
        const cursor = request.result;
        if (!cursor) return;
        const owner = name === syncSnapshotsStoreName ? cursor.value.userID : cursor.value.accountUserID;
        if (String(owner || "").trim() === userID) cursor.delete();
        cursor.continue();
      };
    });
    await completion;
  } finally {
    database.close();
  }
}

export async function disableOfflineFeature() {
  let removalError = null;
  try {
    await removeOfflineLibrary();
  } catch (error) {
    removalError = error;
  }
  if ("serviceWorker" in navigator) {
    const registrations = await navigator.serviceWorker.getRegistrations();
    await Promise.all(registrations
      .filter((registration) => registration.scope === `${window.location.origin}/`)
      .map((registration) => registration.unregister()));
  }
  if (removalError) throw removalError;
}

export async function reconcileOfflineFeatureAccess(isPro) {
  if (!isPro) {
    await disableOfflineFeature();
    return;
  }
  const status = await offlineLibraryStatus();
  if (status.available) await prepareOfflineShell();
}

async function activeChapterRecords(installID) {
  const database = await openDatabase();
  try {
    const transaction = database.transaction(chaptersStoreName, "readonly");
    return await requestResult(
      transaction.objectStore(chaptersStoreName).index("installID").getAll(installID),
      "Could not read offline chapters."
    ) || [];
  } finally {
    database.close();
  }
}

const resolveInstalledReference = createInstalledCodeReferenceResolver();

async function offlineSectionMetadataRecords(installID) {
  const database = await openDatabase();
  try {
    const request = database.transaction(sectionsStoreName, "readonly").objectStore(sectionsStoreName)
      .index("installID").openCursor(IDBKeyRange.only(installID));
    return await new Promise((resolve, reject) => {
      const records = [];
      request.onsuccess = () => {
        const cursor = request.result;
        if (!cursor) { resolve(records); return; }
        const record = cursor.value;
        records.push({ id: record.id, webSectionID: record.webSectionID, chapterID: record.chapterID,
          sourceChapterNumber: record.sourceChapterNumber, navigationChapterID: record.navigationChapterID,
          navigationChapterNumber: record.navigationChapterNumber,
          codePrefix: record.codePrefix, codeVersion: record.codeVersion, codeSectionID: record.codeSectionID,
          chapterNumber: record.chapterNumber, sectionNumber: record.sectionNumber, title: record.title });
        cursor.continue();
      };
      request.onerror = () => reject(request.error || new Error("Offline source metadata could not be read."));
    });
  } finally { database.close(); }
}

async function matchingOfflineSearchResults(installID, { codeFilter, normalizedQuery, query, tokens, sourceScope = null, exactPattern = null, phrasePattern = null, matchMode = "exact", spellingSections = [], spellingPermits = () => true }) {
  const database = await openDatabase();
  try {
    const transaction = database.transaction(sectionsStoreName, "readonly");
    const request = transaction.objectStore(sectionsStoreName)
      .index("installID")
      .openCursor(IDBKeyRange.only(installID));
    return await new Promise((resolve, reject) => {
      const matches = [];
      request.onsuccess = () => {
        const cursor = request.result;
        if (!cursor) {
          resolve(matches);
          return;
        }
        const section = cursor.value;
        let permitted;
        try { permitted = sourceScope === null || sourceScope.permits(section); }
        catch (error) { reject(error); return; }
        if (permitted && (codeFilter.size === 0 || codeFilter.has(section.codePrefix)) && spellingPermits(section)) {
          spellingSections.push({title: section.title, headingLine: section.headingLine});
        }
        if (
          permitted &&
          (codeFilter.size === 0 || codeFilter.has(section.codePrefix)) &&
          (matchMode === "words" ? matchesSearchWords([section.sectionNumber, section.title, section.headingLine, section.plainText], query) : tokens.every((token) => section.searchText.includes(token))) &&
          (!exactPattern || exactPattern.test([section.sectionNumber, section.title, section.headingLine, section.plainText].filter(Boolean).join(" ").replace(/\s+/g, " ")))
        ) {
          const rank = searchRelevanceRank(section, query, matchMode);
          matches.push({
            rank,
            record: {
              installID: section.installID,
              id: section.id,
              chapterID: section.chapterID,
              codePrefix: section.codePrefix,
              codeVersion: section.codeVersion
            },
            result: {
              id: section.id,
              chapterID: section.chapterID,
              codePrefix: section.codePrefix,
              chapterNumber: section.chapterNumber,
              sectionNumber: section.sectionNumber,
              title: section.title,
              headerLine: section.headerLine,
              headingLine: section.headingLine,
              definitionTerm: matchingSearchDefinition(section, query) || undefined,
              matchKind: phrasePattern?.test([section.sectionNumber, section.title, section.plainText].join(" ")) ? "exact" : "words",
              snippet: (matchMode === "words" ? searchWordsSnippet : searchSnippet)(section.plainText || section.title, query)
            }
          });
        }
        cursor.continue();
      };
      request.onerror = () => reject(request.error || new Error("Could not search offline sections."));
    });
  } finally {
    database.close();
  }
}

async function sectionByIdentity(installID, sectionID) {
  const database = await openDatabase();
  try {
    const transaction = database.transaction(sectionsStoreName, "readonly");
    return await requestResult(
      transaction.objectStore(sectionsStoreName).index("identities").get(`${installID}:${sectionID}`),
      "Could not read an offline section."
    ) || null;
  } finally {
    database.close();
  }
}

function sectionSummary(record, requestedID = null) {
  if (!record) return null;
  return {
    id: record.id,
    webSectionID: record.webSectionID,
    chapterID: record.chapterID,
    codePrefix: record.codePrefix,
    codeVersion: record.codeVersion,
    codeSectionID: record.codeSectionID,
    chapterNumber: record.chapterNumber,
    sectionNumber: record.sectionNumber,
    title: record.title,
    headerLine: record.headerLine,
    headingLine: record.headingLine,
    ...(requestedID ? { requestedID } : {})
  };
}

function sectionPayload(record) {
  return {
    blocks: record.blocks || [],
    chapterID: record.chapterID,
    chapterNumber: record.chapterNumber,
    codePrefix: record.codePrefix,
    codeVersion: record.codeVersion,
    schemaVersion: 1,
    sectionID: Number(record.id),
    sectionNumber: record.sectionNumber,
    title: record.title,
    webSectionID: record.webSectionID
  };
}

async function offlineSectionWithEdition(record, metadata, chapters = new Map()) {
  if (!record || record.installID !== metadata.installID) return null;
  const key = `${metadata.installID}:${record.chapterID}`;
  if (!chapters.has(key)) {
    chapters.set(key, (async () => {
      const database = await openDatabase();
      try {
        const transaction = database.transaction(chaptersStoreName, "readonly");
        const stored = await requestResult(transaction.objectStore(chaptersStoreName).get(key),
          "Could not read the installed source edition.");
        return stored?.chapter ? {
          installID: stored.installID,
          chapter: {
            id: stored.chapter.id,
            codePrefix: stored.chapter.codePrefix,
            codeVersion: stored.chapter.codeVersion,
            chapterNumber: stored.chapter.chapterNumber,
            chapterTitle: stored.chapter.fullTitle || stored.chapter.displayTitle || stored.chapter.title || ""
          }
        } : null;
      } finally {
        database.close();
      }
    })());
  }
  const chapterRecord = await chapters.get(key);
  if (chapterRecord?.installID !== metadata.installID ||
      String(chapterRecord.chapter?.id || "") !== String(record.chapterID)) return null;
  const codeVersion = offlineSectionCodeVersion(record, chapterRecord.chapter, metadata);
  return codeVersion ? { ...record, codeVersion,
    chapterTitle: chapterRecord.chapter.chapterTitle,
    navigationChapterNumber: chapterRecord.chapter.chapterNumber } : null;
}

function tokenizeSearchText(text) {
  const tokens = [];
  let current = "";
  const flush = () => {
    if (current.length >= 2) tokens.push(current);
    current = "";
  };
  for (const character of String(text || "").toLowerCase()) {
    if (/\s/u.test(character)) {
      flush();
    } else if (/[\p{L}\p{N}]/u.test(character) || character === "." || character === "-") {
      current += character;
    } else {
      flush();
    }
  }
  flush();
  return tokens;
}

function searchSnippet(text, query) {
  const normalized = String(text || "").replace(/\s+/g, " ").trim();
  const index = normalized.toLowerCase().indexOf(query.toLowerCase());
  if (index === -1) return normalized.slice(0, 220);
  const start = Math.max(0, index - 80);
  const end = Math.min(normalized.length, index + query.length + 150);
  return `${start > 0 ? "..." : ""}${normalized.slice(start, end)}${end < normalized.length ? "..." : ""}`;
}

function compareChapterNumbers(left, right) {
  return String(left || "").localeCompare(String(right || ""), undefined, {
    numeric: true,
    sensitivity: "base"
  });
}

export function compareOfflineChapters(left, right) {
  return String(left?.codePrefix || "").localeCompare(String(right?.codePrefix || "")) ||
    compareChapterNumbers(left?.chapterNumber, right?.chapterNumber) ||
    String(left?.id || "").localeCompare(String(right?.id || ""), undefined, { numeric: true });
}

async function offlineSearch(metadata, url) {
  const sourceScope = offlineSourceScope(metadata, url);
  const requestedQuery = url.searchParams.get("q")?.trim() || "";
  const citation = searchCitationQuery(requestedQuery), query = citation.query;
  if (sourceScope?.isEmpty) return { query: requestedQuery, totalResults: 0, limited: false, results: [] };
  if (query.length < 2) return { query: requestedQuery, results: [] };
  const tokens = tokenizeSearchText(query);
  if (!tokens.length) return { query: requestedQuery, results: [] };
  const codeFilter = new Set(
    (url.searchParams.get("code") || url.searchParams.get("codes") || "")
      .split(",")
      .map((value) => value.trim().toUpperCase())
      .filter(Boolean)
  );
  if (citation.codePrefix) {
    if (codeFilter.size && !codeFilter.has(citation.codePrefix)) return {query: requestedQuery, results: [], totalResults: 0, hasMore: false, limited: false};
    codeFilter.clear(); codeFilter.add(citation.codePrefix);
  }
  const requestedLimit = Number.parseInt(url.searchParams.get("limit") || "", 10);
  const limit = Number.isFinite(requestedLimit) && requestedLimit > 0 ? Math.min(requestedLimit, 500) : 0;
  const normalizedQuery = query.toLowerCase();
  const requestedVersion = url.searchParams.get("version");
  const offset = Math.max(0, Number.parseInt(url.searchParams.get("offset") || "0", 10) || 0);
  let resultSource = null;
  if (url.searchParams.has("resultSource")) {
    const values = url.searchParams.getAll("resultSource");
    if (values.length !== 1 || values[0].length > 1024) throw new Error("Invalid search result source.");
    resultSource = JSON.parse(values[0]);
    if (!resultSource || typeof resultSource.codePrefix !== "string" ||
        !/^[A-Z][A-Z0-9]{0,8}$/.test(resultSource.codePrefix) ||
        typeof resultSource.codeVersion !== "string" || !resultSource.codeVersion ||
        resultSource.codeVersion.length > 512) throw new Error("Invalid search result source.");
  }
  const needle = query.replace(/\s+/g, " ");
  const escaped = needle.replace(/[.*+?^${}()|[\]\\]/g, "\\$&").split(" ").join("\\s+");
  const phrasePattern = new RegExp(
    `${/^[\p{L}\p{N}_]/u.test(needle) ? "(?<![\\p{L}\\p{N}_])" : ""}${escaped}${/[\p{L}\p{N}_]$/u.test(needle) ? "(?![\\p{L}\\p{N}_])" : ""}`, "iu");
  const exactPattern = url.searchParams.get("match") === "exact" ? phrasePattern : null;
  const chapters = new Map();
  const spellingSections = [];
  const matches = (await Promise.all((await matchingOfflineSearchResults(metadata.installID, {
    codeFilter,
    normalizedQuery,
    query,
    tokens,
    sourceScope,
    exactPattern, phrasePattern, spellingSections,
    spellingPermits: section => (!requestedVersion || requestedVersion === "all" || section.codeVersion === syncCodeVersion(requestedVersion)) &&
      (!resultSource || section.codePrefix === resultSource.codePrefix && section.codeVersion === resultSource.codeVersion),
    matchMode: url.searchParams.get("match") === "words" ? "words" : "exact"
  })).map(async (match) => {
    const record = await offlineSectionWithEdition(match.record, metadata, chapters);
    if (!record || (requestedVersion && requestedVersion !== "all" && record.codeVersion !== syncCodeVersion(requestedVersion))) return null;
    if (resultSource && (record.codePrefix !== resultSource.codePrefix || record.codeVersion !== resultSource.codeVersion)) return null;
    return { rank: match.rank, result: { ...match.result, codeVersion: record.codeVersion,
      chapterTitle: record.chapterTitle, navigationChapterNumber: record.navigationChapterNumber } };
  }))).filter(Boolean)
    .sort((left, right) =>
      left.rank - right.rank ||
      compareChapterNumbers(left.result.chapterNumber, right.result.chapterNumber) ||
      String(left.result.sectionNumber).localeCompare(String(right.result.sectionNumber), undefined, {
        numeric: true,
        sensitivity: "base"
      }) ||
      Number(left.result.id) - Number(right.result.id)
    );
  const suggestions = matches.length ? [] : searchSpellingSuggestions(query, searchVocabulary(spellingSections));
  if (url.searchParams.get("grouped") === "true" && !resultSource) {
    const grouped = new Map();
    for (const match of matches) {
      const key = `${match.result.codePrefix}|${match.result.codeVersion}`;
      if (!grouped.has(key)) grouped.set(key, []);
      grouped.get(key).push(match.result);
    }
    const groups = [], results = [];
    for (const group of grouped.values()) {
      const page = group.slice(0, initialSearchGroupLimit(grouped.size, limit || 25));
      results.push(...page);
      groups.push({ codePrefix: group[0].codePrefix, codeVersion: group[0].codeVersion,
        nextOffset: page.length, nextCandidateOffset: page.length, cursorKind: "offset",
        hasMore: page.length < group.length, totalResults: group.length });
    }
    const hasMore = groups.some(group => group.hasMore);
    return { query: requestedQuery, groups, results, hasMore, limited: hasMore, totalResults: matches.length, suggestions };
  }
  const totalResults = matches.length;
  const selected = limit ? matches.slice(offset, offset + limit) : matches.slice(offset);
  const nextOffset = offset + selected.length;
  const hasMore = nextOffset < totalResults;
  return {
    query: requestedQuery,
    totalResults,
    offset, nextOffset, nextCandidateOffset: nextOffset, cursorKind: "offset", hasMore,
    limited: hasMore,
    results: selected.map(({ result }) => result), suggestions
  };
}

export async function offlineAPI(path) {
  const managed = await readDownloadedLibrary(path, {force: true});
  if (managed) return managed.payload;
  const metadata = await metadataRecord();
  if (!metadata?.installID) return null;
  const url = new URL(path, window.location.origin);
  if (url.pathname === "/code/libraries") {
    return {
      ...(metadata.codeSources ? { codeSources: validatedOfflineCodeSources(metadata.codeSources) } : {}),
      libraries: metadata.libraries || [],
      codeTrustProfiles: metadata.codeTrustProfiles || []
    };
  }
  if (url.pathname === "/code/chapters") {
    const codePrefix = url.searchParams.get("code")?.trim().toUpperCase();
    const chapters = (await activeChapterRecords(metadata.installID))
      .map((record) => {
        const chapter = record.chapter;
        return {
          id: chapter.id,
          codePrefix: chapter.codePrefix,
          codeSectionID: chapter.codeSectionID,
          chapterNumber: chapter.chapterNumber,
          displayTitle: chapter.displayTitle,
          fullTitle: chapter.fullTitle,
          title: chapter.title,
          sourceChapterID: chapter.sourceChapterID || chapter.id,
          sourceChapterNumber: chapter.sourceChapterNumber || chapter.chapterNumber,
          hierarchyKind: chapter.hierarchyKind || "source-chapter",
          navigationChapterID: chapter.navigationChapterID || chapter.id,
          groupID: chapter.groupID || null,
          groupCount: chapter.groups?.length || 0,
          sectionCount: chapter.sections?.length || 0
        };
      })
      .filter((chapter) => !codePrefix || chapter.codePrefix === codePrefix)
      .sort(compareOfflineChapters);
    return { chapters };
  }
  const chapterMatch = url.pathname.match(/^\/code\/chapters\/([a-zA-Z0-9_-]+)$/);
  if (chapterMatch) {
    const database = await openDatabase();
    try {
      const transaction = database.transaction(chaptersStoreName, "readonly");
      const record = await requestResult(
        transaction.objectStore(chaptersStoreName).get(`${metadata.installID}:${chapterMatch[1]}`),
        "Could not read an offline chapter."
      );
      return record?.chapter ? { chapter: record.chapter } : null;
    } finally {
      database.close();
    }
  }
  if (url.pathname === "/code/sections") {
    const ids = (url.searchParams.get("ids") || "").split(",").map((value) => value.trim()).filter(Boolean);
    const chapters = new Map();
    const records = await Promise.all(ids.map(async (id) => offlineSectionWithEdition(
      await sectionByIdentity(metadata.installID, id), metadata, chapters
    )));
    return {
      sections: records.map((record, index) => sectionSummary(record, ids[index])).filter(Boolean)
    };
  }
  if (url.pathname === "/code/references/resolve") {
    const target = codeReferenceRequest(url.searchParams);
    const {section, referenceTarget} = await resolveInstalledReference(metadata.installID, target, () => offlineSectionMetadataRecords(metadata.installID));
    return {section: {...offlineSectionMetadata(section, metadata, [target.version]),
      navigationChapterID: section.navigationChapterID || section.chapterID,
      referenceTarget}};
  }
  if (url.pathname === "/code/sections/resolve" && url.searchParams.get("include") === "metadata") {
    for (const key of ["code", "sectionNumber", "version"]) {
      const values = url.searchParams.getAll(key);
      if (values.length !== 1 || !values[0].trim()) throw new Error("Provide one code, section number, and canonical edition.");
    }
    return { section: resolveOfflineSectionMetadata(await offlineSectionMetadataRecords(metadata.installID), metadata, {
      code: url.searchParams.get("code").trim().toUpperCase(),
      sectionNumber: url.searchParams.get("sectionNumber"), version: url.searchParams.get("version")
    }) };
  }
  const sectionMatch = url.pathname.match(/^\/code\/sections\/(\d+)$/);
  if (sectionMatch) {
    if (url.searchParams.get("include") === "metadata") {
      const record = await sectionByIdentity(metadata.installID, sectionMatch[1]);
      const section = offlineSectionMetadata(record, metadata, url.searchParams.getAll("version"));
      return section ? { section } : null;
    }
    const record = await offlineSectionWithEdition(
      await sectionByIdentity(metadata.installID, sectionMatch[1]), metadata
    );
    return record ? { section: sectionPayload(record) } : null;
  }
  if (url.pathname === "/code/search") {
    return offlineSearch(metadata, url);
  }
  return null;
}

export const offlineFeatureMetadata = {
  assetCacheName: offlineAssetCacheName,
  assetVersion: offlineAssetVersion,
  librarySchemaVersion: offlineLibrarySchemaVersion,
  estimatedDownload: "several hundred MB",
  shellAssetVersion,
  shellCacheName
};
