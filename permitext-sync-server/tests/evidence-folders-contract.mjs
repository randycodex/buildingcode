import * as recentViewScope from "../public/recent-view-scope.js";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { settingsSavedContentSnapshot } from "../public/settings-saved-content.js";

const [appSource, stylesSource, indexSource, serverSource, entitlementSource, swiftModelSource, swiftStoreSource] = await Promise.all([
  readFile(new URL("../public/app.js", import.meta.url), "utf8"),
  readFile(new URL("../public/styles.css", import.meta.url), "utf8"),
  readFile(new URL("../public/index.html", import.meta.url), "utf8"),
  readFile(new URL("../app.mjs", import.meta.url), "utf8"),
  readFile(new URL("../entitlement-contract.mjs", import.meta.url), "utf8"),
  readFile(new URL("../../NYC CC APP/permitext/Models/CodeModels.swift", import.meta.url), "utf8"),
  readFile(new URL("../../NYC CC APP/permitext/Data/UserDataStore.swift", import.meta.url), "utf8")
]);

assert.match(appSource, /showProjectContext: !selectedFolder/, "Folder-scoped Saved Evidence must suppress redundant Project ownership labels.");
assert.match(appSource, /if \(options\.showProjectContext !== false\) \{[\s\S]*?projectNamesForItem/, "Combined Saved Evidence must retain useful ownership labels.");

function functionSource(source, name) {
  const asyncStart = source.indexOf(`async function ${name}(`);
  const start = asyncStart >= 0 ? asyncStart : source.indexOf(`function ${name}(`);
  assert.notEqual(start, -1, `${name} must exist.`);
  const parametersStart = source.indexOf("(", start);
  let parameterDepth = 0;
  let parametersEnd = -1;
  for (let index = parametersStart; index < source.length; index += 1) {
    if (source[index] === "(") parameterDepth += 1;
    if (source[index] === ")") parameterDepth -= 1;
    if (parameterDepth === 0) {
      parametersEnd = index;
      break;
    }
  }
  const bodyStart = source.indexOf("{", parametersEnd);
  let depth = 0;
  let quote = "";
  let escaped = false;
  let lineComment = false;
  let blockComment = false;
  for (let index = bodyStart; index < source.length; index += 1) {
    const character = source[index];
    const nextCharacter = source[index + 1];
    if (lineComment) {
      if (character === "\n") lineComment = false;
      continue;
    }
    if (blockComment) {
      if (character === "*" && nextCharacter === "/") {
        blockComment = false;
        index += 1;
      }
      continue;
    }
    if (quote) {
      if (escaped) escaped = false;
      else if (character === "\\") escaped = true;
      else if (character === quote) quote = "";
      continue;
    }
    if (character === "/" && nextCharacter === "/") {
      lineComment = true;
      index += 1;
      continue;
    }
    if (character === "/" && nextCharacter === "*") {
      blockComment = true;
      index += 1;
      continue;
    }
    if (character === '"' || character === "'" || character === "`") {
      quote = character;
      continue;
    }
    if (character === "{") depth += 1;
    if (character === "}") depth -= 1;
    if (depth === 0) return source.slice(start, index + 1);
  }
  throw new Error(`Could not parse ${name}.`);
}

const recentlyViewedPreviewHasEnactedText = new Function(
  `${functionSource(appSource, "escapeRegExp")};\n` +
  `${functionSource(appSource, "sectionDisplayTitle")};\n` +
  `${functionSource(appSource, "stripLeadingSectionNumber")};\n` +
  `${functionSource(appSource, "snippetWithoutDuplicateTitle")};\n` +
  `${functionSource(appSource, "recentlyViewedPreviewHasEnactedText")};\n` +
  "return recentlyViewedPreviewHasEnactedText;"
)();
assert.equal(
  recentlyViewedPreviewHasEnactedText({ sectionNumber: "101.4", title: "101.4 Referenced codes.", previewText: "Referenced codes." }),
  false,
  "A Recently Viewed preview that only repeats the title must be rehydrated from enacted text."
);
assert.equal(
  recentlyViewedPreviewHasEnactedText({ sectionNumber: "101.4", title: "101.4 Referenced codes.", previewText: "The other codes listed in Sections 101.4.1 through 101.4.6 apply." }),
  true,
  "A Recently Viewed preview containing enacted body text must not be fetched again."
);

const recentState = {
  recentlyViewedSections: [{ sectionID: 1, identity: "local", previewText: "", viewedAt: 10 }]
};
let recentStateSaveCount = 0;
const mergeRecentlyViewedDetails = new Function(
  "state",
  "recentViewIdentity",
  "recentViewLimit",
  "limitRecentViewsByProject",
  "saveWorkspaceState",
  `${functionSource(appSource, "mergeRecentlyViewedDetails")};\nreturn mergeRecentlyViewedDetails;`
)(recentState, (entry) => entry.identity || "", 50, recentViewScope.limitRecentViewsByProject, () => { recentStateSaveCount += 1; });
assert.equal(
  mergeRecentlyViewedDetails([
    { sectionID: 1, identity: "local", previewText: "Cached enacted text", viewedAt: 20 },
    { sectionID: 2, identity: "synced-only", previewText: "Synced enacted text", viewedAt: 30 }
  ]),
  true,
  "Hydrated Recently Viewed details should change the local cache."
);
assert.deepEqual(
  recentState.recentlyViewedSections,
  [
    { sectionID: 1, identity: "local", previewText: "Cached enacted text", viewedAt: 10 },
    { sectionID: 2, identity: "synced-only", previewText: "Synced enacted text", viewedAt: 30 }
  ],
  "Hydration should enrich existing views and retain synced-only views for the next Search open."
);
assert.equal(recentStateSaveCount, 1, "Hydrated Recently Viewed details should be persisted once.");
assert.match(
  functionSource(appSource, "cacheRecentlyViewedReaderPreview"),
  /if \(changed\) scheduleRecentSearchContinuitySync\(reader\);/,
  "Reader previews should reschedule continuity after their enacted text becomes available."
);
assert.match(
  functionSource(appSource, "scheduleRecentSearchContinuitySync"),
  /continuityValuesForReader\(reader, \{ promoteReader: false \}\)/,
  "Background preview and search sync should not promote an unrelated Reader."
);

const folderType = new Function(`${functionSource(appSource, "folderType")}; return folderType;`)();
assert.equal(folderType({}), "project", "Legacy folders must default to Project.");
assert.equal(folderType({ folderType: "reference" }), "reference");
assert.equal(folderType({ folderType: "invalid" }), "project");

const savedEvidenceKey = new Function(
  "syncCodeVersion",
  "defaultSyncCodeVersion",
  `${functionSource(appSource, "normalizeAnnotationBlockID")};\n${functionSource(appSource, "savedEvidenceKey")}; return savedEvidenceKey;`
)((value) => value || "default-library", "default-library");
assert.notEqual(
  savedEvidenceKey({ codeVersion: "library-a", sectionID: 101 }),
  savedEvidenceKey({ codeVersion: "library-b", sectionID: 101 }),
  "The same numeric section in two libraries must remain two canonical saved records."
);
assert.notEqual(
  savedEvidenceKey({ codeVersion: "library-a", sectionID: 101, blockID: "paragraph-1" }),
  savedEvidenceKey({ codeVersion: "library-a", sectionID: 101, blockID: "paragraph-2" }),
  "Two selected paragraphs in the same section must remain independent saved records."
);

const unassignedSavedEvidenceKeys = new Function(
  "savedEvidenceKey", "activeProjectRecords", "projectSectionBelongsToProject",
  `${functionSource(appSource, "unassignedSavedEvidenceKeys")}; return unassignedSavedEvidenceKeys;`
)(savedEvidenceKey, (projects) => projects.filter((project) => !project.deletedAt && !project.archivedAt && project.folderType !== "reference"),
  (link, project) => link.folderClientID === project.id);
const wholeSectionSave = { codeVersion: "library-a", sectionID: 101 };
const historicalSectionSave = { codeVersion: "library-b", sectionID: 101 };
const paragraphSave = { ...wholeSectionSave, blockID: "paragraph-1" };
const savedScopeFixture = [wholeSectionSave, historicalSectionSave, paragraphSave,
  { codeVersion: "library-a", blockID: "orphan-block" }, null];
assert.deepEqual(
  [...unassignedSavedEvidenceKeys(savedScopeFixture, [])],
  [wholeSectionSave, historicalSectionSave, paragraphSave].map(savedEvidenceKey),
  "Unassigned Saved must retain whole-section Search saves and paragraph saves across editions, while rejecting records without a section."
);
assert.deepEqual(
  [...unassignedSavedEvidenceKeys(savedScopeFixture,
    [{ ...wholeSectionSave, folderClientID: "collection" }], [{ id: "collection" }])],
  [historicalSectionSave, paragraphSave].map(savedEvidenceKey),
  "Assigning a whole section must only remove that exact edition and scope from Unassigned Saved."
);
assert.deepEqual(
  [...unassignedSavedEvidenceKeys(savedScopeFixture,
    [{ ...wholeSectionSave, folderClientID: "collection" }], [{ id: "collection", deletedAt: "2026-09-05" }])],
  [wholeSectionSave, historicalSectionSave, paragraphSave].map(savedEvidenceKey),
  "A deleted collection must not hide its former whole-section saves."
);

assert.deepEqual(
  [...unassignedSavedEvidenceKeys([wholeSectionSave],
    [{ ...wholeSectionSave, folderClientID: "legacy" }], [{ id: "legacy", folderType: "reference" }])],
  [savedEvidenceKey(wholeSectionSave)],
  "A retained collection link must not hide an otherwise Unassigned passage."
);

assert.match(functionSource(appSource, 'renderReaderChapterSection'), /buildReaderChapterSection\(panel, reader, section, groupLabelsByFirstSection, options\)/, 'Reader rendering delegates to the section builder');
const readerChapterSectionSource = functionSource(appSource, "buildReaderChapterSection");
assert.match(
  readerChapterSectionSource,
  /privateContentAllowed && isSectionSaved\(\{[\s\S]*?sectionID: target\.sectionID,[\s\S]*?codeVersion: target\.codeVersion,[\s\S]*?blockID: target\.blockID[\s\S]*?\}, "", savedKeys\)/,
  "Each Reader block must resolve its bookmark state using its own block identity."
);
assert.doesNotMatch(
  readerChapterSectionSource,
  /blocks\[0\].*block-1/,
  "A subsection-level bookmark must never be guessed to belong to the first paragraph."
);

const sectionDetailPayloadSource = functionSource(appSource, "makeSectionPayloadFromDetail");
assert.match(
  sectionDetailPayloadSource,
  /blockID: normalizeAnnotationBlockID\(detail\.blockID \|\| detail\.annotationBlockID \|\| detail\.contentBlockID\)/,
  "Source Detail must retain the saved paragraph identity."
);
const sectionDetailSource = functionSource(appSource, "renderSectionDetail");
assert.match(
  sectionDetailSource,
  /sectionTarget\.blockID && detailBlocks\.length > 1[\s\S]*?data-annotation-block-id[\s\S]*?markNotebookEvidenceRange/,
  "Source Detail must highlight the saved paragraph only when the subsection has multiple saveable blocks."
);
const projectEvidenceCountSource = functionSource(appSource, "projectEvidenceCount");
assert.match(
  projectEvidenceCountSource,
  /savedTargets[\s\S]*?savedEvidenceKey\(item\)[\s\S]*?savedTargets\.has\(key\)/,
  "Project counts must ignore stale subsection links that have no exact saved target."
);
const projectDetailSource = functionSource(appSource, "renderProjectDetail");
assert.match(
  projectDetailSource,
  /savedByTarget\.get\(savedEvidenceKey\(link\)\)[\s\S]*?if \(!savedItem\) return null/,
  "Project detail must not revive a stale subsection link when only paragraph saves exist."
);
const openSavedItemSource = functionSource(appSource, "openSavedItemInReader");
assert.match(
  openSavedItemSource,
  /openSourceInReader\(item, savedPaneID, \{ sourceSurface: "saved", isCurrent,\s*forceNewReader: forceNewReader \|\| \(!fromEvidence && currentColumnWorkflowView\(\) !== 'notebook'\),[\s\S]*?evidenceAnchor: item\.evidenceAnchor/,
  "A saved passage opens its exact source directly in Reader."
);
assert.doesNotMatch(openSavedItemSource, /openOrUpdateLinkedReaderForSearch/,
  "Opening a saved passage must not create a Reader until the user explicitly opens the enacted source.");
assert.match(sectionDetailSource, /heading\.addEventListener\("click"[\s\S]*?openOrUpdateLinkedReaderForSearch\([\s\S]*?revealReaderSourceTarget/,
  "Source Detail must provide an explicit path to its exact enacted source in Reader.");
assert.match(
  sectionDetailSource,
  /const commentScope = sectionTarget\.blockID \? "Passage comment" : "Section comment";[\s\S]*?createEvidenceCommentsEditor\(noteBody, `\$\{commentScope\} for/,
  "Evidence detail must distinguish passage comments from section comments."
);
const setAnnotationNoteValueSource = functionSource(appSource, "setAnnotationNoteValue");
assert.match(
  setAnnotationNoteValueSource,
  /deleteEmptyAnnotation = !nextNote\.trim\(\) && existingTags\.length === 0[\s\S]*?deletedAt: deleteEmptyAnnotation \? new Date\(\)\.toISOString\(\) : null/,
  "Clearing the last annotation field must write a deletion tombstone instead of consuming note quota invisibly."
);

const normalizeAnnotationTags = new Function(
  `${functionSource(appSource, "normalizeAnnotationTags")}; return normalizeAnnotationTags;`
)();
assert.deepEqual(
  normalizeAnnotationTags(["  Fire   safety ", "fire safety", "Egress", ""]),
  ["Fire safety", "Egress"],
  "Tags must normalize Unicode whitespace and merge case-insensitive duplicates."
);

const normalizeProjectStructuredFact = new Function(
  "projectStructuredFactStatuses",
  `${functionSource(appSource, "normalizeProjectStructuredFact")}; return normalizeProjectStructuredFact;`
)(new Set(["stated", "confirmed", "sourced", "unknown", "rejected"]));
const projectStructuredFacts = new Function(
  "normalizeProjectStructuredFact",
  `${functionSource(appSource, "projectStructuredFacts")}; return projectStructuredFacts;`
)(normalizeProjectStructuredFact);
const migratedProjectStructuredFacts = new Function(
  "projectStructuredFacts",
  "projectStructuredFactAliases",
  `${functionSource(appSource, "migratedProjectStructuredFacts")}; return migratedProjectStructuredFacts;`
)(projectStructuredFacts, new Map([
  ["stories", ["stories-above-grade", "Stories Above Grade"]],
  ["sprinkler-status", ["sprinkler-protection", "Sprinkler Protection"]],
  ["work-type", ["work-filing-type", "Work / Filing Type"]]
]));
assert.deepEqual(
  normalizeProjectStructuredFact({ key: "occupancy", label: "Occupancy", value: "Group R-2", source: "user" }),
  {
    id: "project-fact:occupancy",
    key: "occupancy",
    label: "Occupancy",
    value: "Group R-2",
    status: "stated",
    source: "user",
    sourceText: "",
    updatedAt: null
  },
  "Manually entered structured facts must normalize into the Project record."
);
const migratedFacts = migratedProjectStructuredFacts({
  structuredFacts: [
    { key: "stories", label: "Stories", value: "6", status: "stated" },
    { key: "travel-distance", label: "Travel Distance", value: "95 feet", status: "stated" },
    { key: "exit-separation", label: "Exit Separation", value: "112 feet", status: "stated" },
    { key: "dead-end-length", label: "Dead-End Length", value: "27 feet", status: "stated" },
    { key: "floor-affected", label: "Floor affected", value: "Third floor", status: "stated" }
  ]
});
assert.deepEqual(
  migratedFacts.map(({ key, label, value }) => [key, label, value]),
  [
    ["stories-above-grade", "Stories Above Grade", "6"],
    ["travel-distance", "Travel Distance", "95 feet"],
    ["exit-separation", "Exit Separation", "112 feet"],
    ["dead-end-length", "Dead-End Length", "27 feet"],
    ["floor-affected", "Floor affected", "Third floor"]
  ],
  "Legacy Structured Facts did not migrate without data loss."
);

assert.match(appSource, /function persistSectionFolderSelection\([\s\S]*?if \(!selectedByID\.size \|\| !selectedFolders\.some\(folderIsProject\)\) return/);
assert.match(appSource, /destinationList\.setAttribute\("aria-multiselectable", "true"\)/);
assert.match(appSource, /confirmButton\.disabled = selected\.length === 0/);
assert.match(appSource, /await persistSectionFolderSelection\(sectionPayload, selectedFolders, projects\)/);
assert.match(appSource, /function unlinkEvidenceFromFolder\([\s\S]*?title: "Remove final destination\?"[\s\S]*?removeBookmark: true/);
assert.match(appSource, /if \(options\.removeBookmark === true\)/);
// Settings now clears the selected workspace through the recoverable batch API.
// The HTTP deletion contract separately verifies shared records, memberships and Trash restore.
{
  let project = {id: "workspace-a"}, writable = true;
  const calls = [];
  const passage = {id: "saved-a", sectionID: 101, codeVersion: "nyc-2022"};
  const otherPassage = {id: "saved-b", sectionID: 202, codeVersion: "nyc-2014"};
  const note = {...passage, id: "note-a", noteBody: "Keep the source context"};
  const summary = {
    projects: [project, {id: "workspace-b"}], savedItems: [passage, otherPassage], annotations: [note],
    projectSections: [
      {...passage, folderClientID: "workspace-a"},
      {...passage, folderClientID: "workspace-b"},
      {...otherPassage, folderClientID: "workspace-b"}
    ]
  };
  const clear = new Function("requirePrivateWorkspaceWritable", "workspaceProject", "settingsSavedContentForSummary", "deleteSavedEvidenceBatch",
    `${functionSource(appSource, "clearSettingsWorkspaceContent")}\n` +
    `${functionSource(appSource, "clearSettingsBookmarks")}\n` +
    `${functionSource(appSource, "clearSettingsNotes")}\n` +
    "return {bookmarks: clearSettingsBookmarks, notes: clearSettingsNotes};"
  )(
    () => { if (!writable) throw new Error("Read only"); },
    () => project,
    () => settingsSavedContentSnapshot(summary, {workspace: project}),
    async (items, workspace, onProgress, options) => {
      calls.push({items, workspace, options});
      return items.length;
    }
  );
  assert.equal(await clear.bookmarks(), 1);
  assert.deepEqual(calls[0], {items: [passage], workspace: project, options: {scope: "bookmarks"}},
    "Bookmark clearing must preserve edition identity and pass the selected workspace to the recoverable batch API.");
  assert.equal(await clear.notes(), 1);
  assert.deepEqual(calls[1], {items: [note], workspace: project, options: {scope: "notes"}});
  project = {id: "empty-workspace"};
  assert.equal(await clear.bookmarks(), 0);
  project = null;
  await assert.rejects(clear.bookmarks(), /Choose a workspace/);
  project = summary.projects[0];
  writable = false;
  await assert.rejects(clear.bookmarks(), /Read only/);
  assert.equal(calls.length, 2, "An empty, missing or read-only workspace must not submit a deletion.");
}
assert.match(
  appSource,
  /function retryRejectedDeletionConflictsOnce\(account\)[\s\S]*?\["savedItem", "projectSection"\][\s\S]*?codeVersionClear[\s\S]*?SYNC_MUTATION_REJECTED[\s\S]*?enqueueSyncMutation/,
  "The web client must retry deletions rejected by the former Postgres acceptance defect."
);
assert.match(
  appSource,
  /async function persistSectionFolderSelection\([\s\S]*?saveWorkspaceState\(\);[\s\S]*?await refreshProjectMembershipPanes\([\s\S]*?await pushMutationBatch\(mutations\)/,
  "Saving evidence to a Project must update open Project columns before the network round-trip."
);
assert.match(appSource, /function renderUnassignedEvidenceNotice\([\s\S]*?return selectedFolder \? new Set\(\) : unassignedIDs;/);
assert.doesNotMatch(appSource, /These passages are saved safely without a Project|Return to All Saved/);
assert.match(functionSource(appSource, "renderSavedFolderContext"), /is-unassigned-context[\s\S]*?savedSection\.className = "saved-inbox"[\s\S]*?title\.remove\(\)[\s\S]*?savedSection\.append\(heading, inlineFilters, planUsage, savedContent\)/);
assert.doesNotMatch(functionSource(appSource, "renderSavedFolderContext"), /is-project is-unassigned-context|id: "unassigned-saved"/);
assert(!appSource.includes("No archived folders."), "An empty archive should not render a redundant placeholder row.");
const savedFolderContextSource = functionSource(appSource, "renderSavedFolderContext");
assert.match(savedFolderContextSource, /projectsSection\.hidden = true/);
assert.match(savedFolderContextSource, /if \(!folder\) \{[\s\S]*?return null;/);
assert.doesNotMatch(savedFolderContextSource, /appendSavedProjectFactEditor|saved-project-summary/);
assert.match(savedFolderContextSource, /releaseSurfaceVisibility\.coordination[\s\S]*?"Coordination"/);
assert.doesNotMatch(savedFolderContextSource, /"Workboard"/);
assert.match(savedFolderContextSource, /context\.dataset\.projectId = projectDetailKey\(identity\)/);
assert.match(savedFolderContextSource, /releaseSurfaceVisibility\.coordination[\s\S]*?"Coordination"[\s\S]*?if \(controls\.childElementCount\) context\.append\(controls\)[\s\S]*?populateSavedEvidenceSection/);
assert.doesNotMatch(savedFolderContextSource, /Blocknotes|appendProjectNotes|appendProjectResearchHistory|loadProjectCoordinationFoundation/);
assert.doesNotMatch(savedFolderContextSource, /appendProjectActivity|Recent Activities/);
const savedEvidenceHeadingSource = functionSource(appSource, "createSavedEvidenceHeading");
const savedEvidenceSectionSource = functionSource(appSource, "populateSavedEvidenceSection");
assert.match(savedEvidenceHeadingSource, /saved-evidence-section-toggle section-label/);
assert.doesNotMatch(savedEvidenceHeadingSource, /saved-evidence-collapse-toggle|researchChevronIconsSVG/);
assert.match(savedEvidenceSectionSource, /aria-controls[\s\S]*?collapsedEvidenceFolderIDs[\s\S]*?wireProjectSectionMotion[\s\S]*?\[title\][\s\S]*?onChange: recordExpandedState/);
assert.match(savedEvidenceSectionSource, /select\.addEventListener[\s\S]*?setExpanded\(true\)[\s\S]*?recordExpandedState\(true\)/);
assert.match(appSource, /instance\.collapsedEvidenceFolderIDs = Array\.from\(new Set/);
[
  "openProjectNotebook",
  "closeProjectNotebook",
  "openProjectReportDraft",
  "closeProjectReportDraft",
  "openProjectCoordination",
  "closeProjectCoordination"
].forEach((name) => {
  const source = functionSource(appSource, name);
  assert.doesNotMatch(
    source,
    /projectOverviewRefreshPaneIDs/,
    `${name} must keep Projects, Research, and Settings mounted.`
  );
  assert.match(source, /syncProjectToolButtonStates/);
  if (name === "openProjectReportDraft") assert.match(source, /createReportScreen/);
  else if (name === "closeProjectReportDraft") assert.match(source, /reportScreen\.close\(\)/);
  else assert.match(source, /transitionWorkspace\("utility"/);
});
const deactivateProjectStudioSource = functionSource(appSource, "deactivateProjectStudio");
assert.ok(
  deactivateProjectStudioSource.indexOf("confirmNotebookDiscard") <
    deactivateProjectStudioSource.indexOf("closeProjectDetailForProject"),
  "Project deactivation must confirm Notebook edits before changing workspace state."
);
const activateProjectStudioSource = functionSource(appSource, "activateProjectStudio");
assert.match(activateProjectStudioSource, /confirmNotebookDiscard\(current\)[\s\S]*?confirmReportDraftDiscard\(current\)/);
assert.match(deactivateProjectStudioSource, /!options\.skipDiscardConfirmation && !\(await confirmNotebookDiscard\(current\)\)/);
assert.match(activateProjectStudioSource, /!options\.skipDiscardConfirmation && !\(await confirmNotebookDiscard\(current\)\)/);
assert.match(activateProjectStudioSource, /replaceCurrentProjectOwner[\s\S]*?reassignedNotebookRecords[\s\S]*?reassignedReportRecords/);
assert.match(activateProjectStudioSource, /remapProjectPane\(paneIDForProjectNotebook\(current\), paneIDForProjectNotebook\(identity\)\)[\s\S]*?remapProjectPane\(paneIDForProjectReportDraft\(current\), paneIDForProjectReportDraft\(identity\)\)/);
assert.match(activateProjectStudioSource, /!projectDetailMatches\(identity, detail\) && \(!current \|\| !projectDetailMatches\(current, detail\)\)/);
assert.match(functionSource(appSource, "openProjectNotebook"), /openNotebooks\(\)\.filter/);
assert.match(functionSource(appSource, "openProjectReportDraft"), /reportScreen\?\.projectID === projectID/);
assert.ok(
  deactivateProjectStudioSource.indexOf("confirmReportDraftDiscard") <
    deactivateProjectStudioSource.indexOf("closeProjectDetailForProject"),
  "Project deactivation must confirm Report edits before changing workspace state."
);
assert.match(
  functionSource(appSource, "transitionProjectSelection"),
  /settleSavedPanelAfterProjectTransition/
);
assert.match(appSource, /const projectSelectionControllers = new Map\(\)/);
const requestProjectSelectionSource = functionSource(appSource, "requestProjectSelection");
assert.match(requestProjectSelectionSource, /controller\.pending = \{ \.\.\.intent, workspaceID, paneID, instanceID \}/);
assert.match(requestProjectSelectionSource, /if \(!controller\.running\) controller\.promise = drainProjectSelectionController\(controller\)/);
assert.match(functionSource(appSource, "syncProjectSelectionControllerUI"), /activeWorkspaceID !== controller\.workspaceID/);
const confirmLatestProjectSelectionSource = functionSource(appSource, "confirmLatestProjectSelectionIntent");
assert.ok(
  confirmLatestProjectSelectionSource.indexOf("confirmNotebookDiscard(current)") <
    confirmLatestProjectSelectionSource.indexOf("confirmReportDraftDiscard(current)"),
  "Serialized Project selection must confirm Notebook before Report without mutating Project ownership."
);
assert.match(confirmLatestProjectSelectionSource, /takeLatestProjectSelectionIntent\(controller, intent\)[\s\S]*?confirmReportDraftDiscard\(current\)[\s\S]*?takeLatestProjectSelectionIntent\(controller, intent\)/);
const applyProjectSelectionSource = functionSource(appSource, "applyProjectSelectionIntent");
assert.match(applyProjectSelectionSource, /activateProjectStudio\(intent\.project,[\s\S]*?skipDiscardConfirmation: true/);
assert.match(applyProjectSelectionSource, /deactivateProjectStudio\(openProjectDetails\(\)\[0\],[\s\S]*?skipDiscardConfirmation: true/);
assert.match(applyProjectSelectionSource, /liveInstance\.selectedFolderID = intent\.kind === "project" \? intent\.folderID : "";[\s\S]*?liveInstance\.organizeUnassigned = intent\.kind === "unassigned"/);
assert.match(applyProjectSelectionSource, /renderProjectSelectionImmediately\(controller, liveInstance, intent\)[\s\S]*?saveWorkspaceState\(\)/);
const immediateProjectSelectionSource = functionSource(appSource, "renderProjectSelectionImmediately");
assert.match(immediateProjectSelectionSource, /\.saved-project-tile[\s\S]*?classList\.toggle\("is-selected", selected\)/);
assert.match(immediateProjectSelectionSource, /renderSavedFolderContext\(panel, savedInstance, controller\.paneID, folders\)/);
assert.doesNotMatch(savedFolderContextSource, /appendSavedProjectResearchConversations|saved-project-research/, "Saved must not duplicate the Project's Research conversations.");
assert.match(
  functionSource(appSource, "settleSavedPanelAfterProjectTransition"),
  /refreshSavedPanelInPlace/
);
assert.match(functionSource(appSource, "refreshSavedPanelInPlace"), /scrollTop[\s\S]*?hydrateSavedPanel[\s\S]*?scrollTop/);
const syncedRefreshSource = functionSource(appSource, "refreshSyncedWorkspaceInPlace");
assert.doesNotMatch(
  syncedRefreshSource,
  /transitionWorkspace|closeDeletedProjectDetails/,
  "Background sync must not run the Project-deletion cleanup that can unmount active editors."
);
assert.match(
  syncedRefreshSource,
  /renderUtilityWorkspace\(\{[\s\S]*?skipDeletedProjectCleanup: true[\s\S]*?deferStateSave: true/,
  "Background sync must selectively reconcile pane eligibility while preserving open Project editors."
);
assert.match(
  functionSource(appSource, "renderUtilityWorkspace"),
  /if \(!options\.skipDeletedProjectCleanup\) closeDeletedProjectDetails\(\)/,
  "Only the background-sync path may bypass deleted-Project cleanup."
);
assert.match(
  syncedRefreshSource,
  /refreshSavedPanelInPlace\(paneID,\s*\{[\s\S]*?reconcileProjectStudio:\s*false[\s\S]*?preserveProjectChrome:\s*true[\s\S]*?reuseVerifiedSync:\s*true/,
  "Sync must hydrate Saved in place using the verified snapshot without steering or closing the active Project."
);
assert.match(
  functionSource(appSource, "refreshVisibleSyncedDerivedState"),
  /syncReaderNoteBookmarkButtons[\s\S]*?detailNoteValueForTarget[\s\S]*?refreshOpenAnnotationProjectEditors/,
  "Background sync must update visible notes and bookmarks without rebuilding readers or editors."
);
assert.match(syncedRefreshSource, /refreshBlankSearchHistoryPanes\(\)/);
assert.match(syncedRefreshSource, /updateOpenProjectSyncWarning\(projectReconciliation\)/);
assert.match(functionSource(appSource, "updateOpenProjectSyncWarning"), /Project archived on another device/);
assert.match(functionSource(appSource, "handleForegroundSyncSignal"), /refreshSyncedWorkspaceInPlace/);
assert.match(functionSource(appSource, "flushPendingSyncAndRender"), /refreshSyncedWorkspaceInPlace/);
const foregroundSyncSource = functionSource(appSource, "performForegroundSync");
assert.match(foregroundSyncSource, /refreshSyncedWorkspaceInPlace\(\{\s*accountUserID,\s*shouldApply:\s*options\.shouldApply\s*\}\)/);
assert.equal(
  (foregroundSyncSource.match(/renderWorkspace\(\)/g) || []).length,
  0,
  "Foreground sync must stop on an account change without remounting another account's workspace."
);
let foregroundAccountCurrent = true;
let continueForegroundImages;
let continuedDraftSyncs = 0;
const foregroundImages = new Promise((resolve) => { continueForegroundImages = resolve; });
const guardedForegroundSync = new Function(
  "canRunForegroundSync", "captureAccountRequest", "activeAccount",
  "flushPendingProjectCalculations",
  "flushPendingNotebookImages", "requireCurrentAccountRequest", "flushPendingNotebookDrafts",
  "isCurrentAccountRequest", "updateConnectionStatus",
  `let foregroundSyncPromise = null; let syncedContent = null; ${foregroundSyncSource}; return performForegroundSync;`
)(
  () => true, () => ({ userID: "account-A" }), () => ({ userID: "account-A" }),
  async () => {},
  () => foregroundImages,
  () => { if (!foregroundAccountCurrent) throw new Error("ACCOUNT_CONTEXT_CHANGED"); },
  () => { continuedDraftSyncs += 1; }, () => foregroundAccountCurrent, () => {}
);
const interruptedForegroundSync = guardedForegroundSync();
foregroundAccountCurrent = false;
continueForegroundImages();
await assert.rejects(interruptedForegroundSync, /ACCOUNT_CONTEXT_CHANGED/);
assert.equal(continuedDraftSyncs, 0, "The prior account's sync must stop before touching the next account's drafts.");
assert.match(functionSource(appSource, "closeAllColumns"), /filter\(item => workflowPaneIsVisible\(item\.id\)\)[\s\S]*?if \(await descriptor\.close\(\) === false\) return false;/,
  "Close All must close visible columns through each tool's unsaved-edit guard.");
assert.doesNotMatch(functionSource(appSource, "closeAllColumns"), /state\.coordinationFilters = \{\}/);
assert.match(functionSource(appSource, "primarySavedPaneID"), /state\.projectHostPaneID/);
const pinnedWorkflowSource = functionSource(appSource, "pinCriticalWorkflowPanesToLeft");
assert.doesNotMatch(pinnedWorkflowSource, /savedPaneIDs|openProjectDetails/, "Saved and project tools must not be pinned as a group.");
const pinCriticalWorkflowPanesToLeft = new Function(
  "state",
  "columnGroupForPane",
  `${pinnedWorkflowSource}; return pinCriticalWorkflowPanesToLeft;`
)(
  { utilities: { settings: true, analysis: true } },
  () => null
);
assert.deepEqual(
  pinCriticalWorkflowPanesToLeft([
    "reader:one",
    "utility:analysis",
    "project:notebook:project-1",
    "utility:saved:projects",
    "utility:settings",
    "utility:search:one"
  ]),
  [
    "utility:settings",
    "reader:one",
    "utility:analysis",
    "project:notebook:project-1",
    "utility:saved:projects",
    "utility:search:one"
  ],
  "Only Account is pinned; Saved retains its position among the other columns."
);
const toggleUtilityPaneSource = functionSource(appSource, "toggleUtilityPane");
assert.match(
  toggleUtilityPaneSource,
  /repeatableUtilityKeys\.has\(key\)[\s\S]*?appendPaneIfMissing\(paneID\)[\s\S]*?scrollPaneIntoView\(paneID\)[\s\S]*?return;/
);
assert.match(toggleUtilityPaneSource, /key === "settings"[\s\S]*?movePaneToFront\(paneID\)/);
assert.match(toggleUtilityPaneSource, /key === "archive"[\s\S]*?placeArchiveAfterProjectsStack\(\)/);
assert.match(toggleUtilityPaneSource, /else \{[\s\S]*?appendPaneIfMissing\(paneID\)/);
assert.match(toggleUtilityPaneSource, /if \(willOpen\) \{[\s\S]*?scrollPaneIntoView\(paneID\)/);
const openResearchConversationSource = functionSource(appSource, "openResearchConversation");
assert.match(openResearchConversationSource, /workflowIsCurrent/);
assert.match(openResearchConversationSource, /if \(options\.anchorPaneID\)[\s\S]*?placePaneAfter\(options\.anchorPaneID, "utility:analysis"\)/);
assert.match(openResearchConversationSource, /placePaneAfter\(options\.anchorPaneID, "utility:analysis"\)/);
assert.match(functionSource(appSource, "selectedReaderResearchPassages"), /originPaneID: panel\.dataset\.paneId/);
[
  "closeUtilityInstance",
  "closeResearchWorkspace",
  "closeResearchConversation",
  "closeProjectNotebook",
  "closeProjectReportDraft",
  "closeAllColumns"
].forEach((functionName) => {
  const closeSource = functionSource(appSource, functionName);
  assert.doesNotMatch(
    closeSource,
    /deleteResearchConversationFromList|deleteNotebookCard|removeSectionFromProject|removeSectionFromAllProjects|deleteArchivedProjectData/,
    `${functionName} must close presentation state without deleting user records.`
  );
});
assert.match(functionSource(appSource, "activePaneIDs"), /pinCriticalWorkflowPanesToLeft\(paired\)/);
const projectToolControlOrderSource = functionSource(appSource, "placeProjectToolPaneInControlOrder");
assert.match(projectToolControlOrderSource, /paneIDForProjectNotebook\(detail\)[\s\S]*?paneIDForProjectReportDraft\(detail\)/, "Project tool placement must follow the Notebook then Report button order.");
assert.match(projectToolControlOrderSource, /if \(ordered\.includes\(paneID\)\) return;[\s\S]*?ordered\.splice\(insertIndex, 0, paneID\)/, "Opening a tool must preserve existing sibling positions.");
assert.match(functionSource(appSource, "openProjectNotebook"), /if \(!wasOpen\) placeProjectToolPaneInControlOrder\(identity\)/);
assert.match(functionSource(appSource, "openProjectReportDraft"), /mount: track,\s*screenClass: "shared-report-column"/);
assert.match(functionSource(appSource, "orderWithPaneMoved"), /pinCriticalWorkflowPanesToLeft\(order\)/);
assert.match(functionSource(appSource, "reconcileProjectStudioWithSavedFolders"), /projectHostSavedInstance/);
assert.match(savedFolderContextSource, /if \(!folder\)[\s\S]*?inlineFilters\.hidden = !savedInstance\.organizeUnassigned;[\s\S]*?savedContent\.hidden = !savedInstance\.organizeUnassigned;/);
assert.match(savedFolderContextSource, /inlineFilters\.hidden = false;[\s\S]*?savedContent\.hidden = false;/);
assert.match(functionSource(appSource, "performSavedPanelHydration"), /renderSavedProjects[\s\S]*?const showingUnassigned = !selectedFolder && savedInstance\.organizeUnassigned;[\s\S]*?if \(!selectedFolder && !showingUnassigned\) return;/);
assert.match(functionSource(appSource, "reconcileProjectStudioWithSavedFolders"), /outcome\.value === "cancelled"[\s\S]*?expectedHostPaneID[\s\S]*?expectedSelectedFolderID/);
assert.doesNotMatch(savedFolderContextSource, /loadProjectCoordinationFoundation/);
assert.match(savedFolderContextSource, /previousContext\.replaceWith\(context\)/);
assert.doesNotMatch(savedFolderContextSource, /previousContext\?\.remove\(\)[\s\S]*?const folder/);
assert.match(functionSource(appSource, "renderSavedProjects"), /addButton\.onclick[\s\S]*?projectsMenuToggle\.onclick[\s\S]*?archiveButton\.onclick/);
assert.match(indexSource, /saved-projects-add-button[\s\S]*?saved-projects-archive-button[\s\S]*?saved-projects-select-button/);
assert.match(functionSource(appSource, "renderSavedProjects"), /selectButton\.onclick = \(\) => setSelecting\(!selecting\)/);
const savedProjectsSource = functionSource(appSource, "renderSavedProjects");
assert.doesNotMatch(savedProjectsSource, /folderTransition/);
assert.match(savedProjectsSource, /void requestProjectSelection\(paneID, instance\.id, \{[\s\S]*?kind: nextFolderID \? "project" : "none"/);
assert.match(savedProjectsSource, /workspaceProject\(workspaceProjects\)[\s\S]*?saved-projects-section[\s\S]*?hidden = true/, "Project workspaces use the main Project switcher rather than a duplicate in Evidence.");
assert.match(savedProjectsSource, /archiveSelectedButton\.onclick[\s\S]*?archiveProjects\(selectedProjects, \{ preserveSavedPanes: true \}\)/);
assert.match(savedProjectsSource, /selectionActions\.append\(cancelSelectionButton, archiveSelectedButton, deleteSelectedButton\)[\s\S]*?headingActions\.append\(selectionActions\)/);
assert.doesNotMatch(savedProjectsSource, /saved-projects-bulk-bar|section\.insertBefore\(bulkBar, list\)/);
assert.doesNotMatch(savedProjectsSource, /saved-projects-bulk-count|selectionCount/);
assert.doesNotMatch(savedProjectsSource, /selectAllButton|"Select all"|"Clear all"/);
assert.match(savedProjectsSource, /if \(showingArchived\) \{[\s\S]*?restoreArchivedProject\(project\)/);
assert.match(savedProjectsSource, /saved-project-tile-edit[\s\S]*?event\.stopPropagation\(\)[\s\S]*?showProjectCreateSheet\(panel, project\)/);
assert.doesNotMatch(savedProjectsSource, /editSelectedButton/);
assert.match(savedProjectsSource, /deleteSelectedButton\.onclick[\s\S]*?deleteArchivedProjects\(selectedProjects, \{ preserveSavedPanes: true \}\)/);
assert.match(savedProjectsSource, /const setSelecting = \(nextSelecting\) => \{[\s\S]*?selectedProjectIDs\.clear\(\);\n    updateSelectionControls\(\);\n  \};/);
assert.match(savedProjectsSource, /addButton\.hidden = showingArchived \|\| selecting;[\s\S]*?archiveButton\.hidden = selecting;/);
assert.match(stylesSource, /\.saved-projects-add-button\[hidden\],[\s\S]*?\.saved-projects-archive-button\[hidden\] \{[\s\S]*?visibility: hidden;[\s\S]*?pointer-events: none;/);
assert.match(functionSource(appSource, "refreshProjectOverviewPreservingSavedPanes"), /savedPaneIDs\(\)[\s\S]*?refreshSavedPanelInPlace[\s\S]*?failedSavedIDs[\s\S]*?transitionWorkspace/);
assert.match(functionSource(appSource, "renderSavedProjects"), /archiveSelectedButton\.innerHTML = showingArchived \? archiveRestoreIconSVG\(\) : archiveIconSVG\(\)/);
assert.match(stylesSource, /\.saved-project-tile-edit \{[\s\S]*?width: 22px;[\s\S]*?background: transparent;/);
assert.match(stylesSource, /\.saved-projects-selection-actions \{[\s\S]*?display: flex;[\s\S]*?gap: var\(--space-1\);/);
assert.match(stylesSource, /\.saved-projects-selection-cancel \{[\s\S]*?width: auto;[\s\S]*?font-size:/);
assert.match(stylesSource, /\.saved-projects-selection-action \{[\s\S]*?width: 24px;[\s\S]*?background: transparent;/);
assert.match(functionSource(appSource, "renderSavedProjects"), /project\.sharedOnly[\s\S]*?return/);
assert.match(savedFolderContextSource, /state\.projectHostPaneID = paneID[\s\S]*?await (?:closeTool|openTool)/);
assert.match(functionSource(appSource, "closeUtilityInstance"), /successorFolder[\s\S]*?activateProjectStudio\(successorFolder/);
for (const renderName of ["renderWorkspace", "renderUtilityWorkspace"]) {
  assert.match(functionSource(appSource, renderName), /renderGeneration = \+\+workspaceRenderGeneration[\s\S]*?mountWorkspacePanesIndependently/);
}
assert.match(functionSource(appSource, "mountWorkspacePanesIndependently"), /if \(!workspacePaneContextIsCurrent\(context\)\) return false;[\s\S]*?appendPaneSequence[\s\S]*?hydrator\.reconcile/);
assert.match(functionSource(appSource, "workspacePaneContextIsCurrent"), /context\.generation === workspaceRenderGeneration[\s\S]*?context\.workspaceID === activeWorkspaceID[\s\S]*?isCurrentAccountRequest/);
assert.doesNotMatch(functionSource(appSource, "projectCollaborationRefresh"), /projectOverviewRefreshPaneIDs/);
assert.doesNotMatch(functionSource(appSource, "focusLinkedProjectRecord"), /projectOverviewRefreshPaneIDs/);
assert.doesNotMatch(functionSource(appSource, "refreshProjectMembershipPanes"), /transitionWorkspace/);
assert.match(
  functionSource(appSource, "refreshProjectMembershipPanes"),
  /await Promise\.all[\s\S]*?panel\.__refreshProjectMembership\(project\)/,
  "Project membership refreshes should await each narrow Saved-pane hydration."
);
assert.ok(
  functionSource(appSource, "performSavedPanelHydration").indexOf("renderSavedFolderContext") <
    functionSource(appSource, "performSavedPanelHydration").indexOf("renderSavedProjects"),
  "Saved tiles and context must swap in the same render turn after the Project foundation is ready."
);
const renderSavedSource = functionSource(appSource, "renderSaved");
assert.ok(
  renderSavedSource.indexOf("renderSavedProjects(") >= 0 &&
    renderSavedSource.indexOf("renderSavedProjects(") < renderSavedSource.indexOf("requestAnimationFrame("),
  "Projects should render from the cached content summary before deferred Saved hydration."
);
assert.match(
  functionSource(appSource, "renderSavedProjects"),
  /headingActions\.querySelector\("\.saved-projects-selection-actions"\)\?\.remove\(\)/,
  "Refreshing cached Projects should replace the existing bulk-selection controls instead of duplicating them."
);
[
  "detachProjectWorkboard",
  "reattachProjectWorkboard"
].forEach((name) => {
  const source = functionSource(appSource, name);
  assert.doesNotMatch(source, /projectOverviewRefreshPaneIDs/);
  assert.match(source, /syncProjectToolButtonStates/);
});
const savedHydrationSource = functionSource(appSource, "performSavedPanelHydration");
const savedEvidenceMatchesQuery = new Function(
  "codeDisplayLabel",
  `${functionSource(appSource, "savedEvidenceMatchesQuery")}; return savedEvidenceMatchesQuery;`
)((prefix) => prefix);
const resolveSavedSearchPage = new Function(
  `${functionSource(appSource, "resolveSavedSearchPage")}; return resolveSavedSearchPage;`
)();
assert.match(
  savedHydrationSource,
  /if \(options\.reconcileProjectStudio !== false\) \{[\s\S]*?reconcileProjectStudioWithSavedFolders/,
  "Ordinary Saved hydration must keep Project reconciliation while background sync can explicitly bypass it."
);
assert.doesNotMatch(
  savedHydrationSource,
  /if \(!selectedFolder\) \{[\s\S]*?panel\.__applySavedView = null;[\s\S]*?return;/,
  "All Saved must not become an empty column merely because no Project or Reference is selected."
);
assert.match(
  savedHydrationSource,
  /const selectedFolderLinks = [\s\S]*?projectSectionBelongsToProject\(link, selectedFolder\)[\s\S]*?const selectedFolderEvidenceKeys = selectedFolder[\s\S]*?new Set\(selectedFolderLinks\.map[\s\S]*?const folderHydrationItems = selectedFolder && !savedInstance\.showAllSaved[\s\S]*?const savedCandidates = sortSavedItems\(folderHydrationItems/,
  "Selected Projects should hydrate only their linked evidence instead of the full Saved corpus."
);
assert.match(
  savedHydrationSource,
  /panel\.__refreshProjectMembership = \(\) => refreshSavedPanelInPlace\(paneID, \{[\s\S]*?reconcileProjectStudio: false/,
  "Membership changes should rebuild the affected Saved pane so newly linked evidence is included."
);
assert.match(
  savedHydrationSource,
  /resolveSavedSearchPage\(\{[\s\S]*?candidates: savedCandidates\.filter[\s\S]*?limit: allSavedLimit[\s\S]*?batchSize: savedItemsPageSize/,
  "Search must scan bounded hydrated batches while the non-search view remains lazily paginated."
);
assert.doesNotMatch(savedHydrationSource, /savedItems\.slice\(0, 48\)|annotatedItems\.slice\(0, 48\)/);
assert.doesNotMatch(savedHydrationSource, /allowUnhydrated|savedEvidenceNeedsHydrationForSearch/);
assert.match(savedHydrationSource, /button\.textContent = "Show more"[\s\S]*?allSavedLimit \+= savedItemsPageSize/);
assert.match(appSource, /collapsedCodePrefixes: searchActive \? \[\] : savedInstance\.collapsedCodePrefixes/);
assert.match(appSource, /collapsedCodePrefixes: pane\?\.collapsedCodePrefixes/);
assert.equal(
  savedEvidenceMatchesQuery({ savedContentComparisonText: "A remote cross-device clause" }, "cross-device"),
  true,
  "Saved search must match the full hydrated section comparison text."
);
assert.equal(
  savedEvidenceMatchesQuery({ previewText: "Hydrated smoke-control language" }, "smoke-control"),
  true,
  "Saved search must match hydrated preview text."
);
const crossDeviceCandidates = Array.from({ length: 60 }, (_, index) => ({
  id: `ios-bookmark-${index + 1}`,
  sectionID: index + 1
}));
const hydratedBatchSizes = [];
const crossDeviceSearchPage = await resolveSavedSearchPage({
  candidates: crossDeviceCandidates,
  limit: 48,
  batchSize: 48,
  hydrateItems: async (items) => {
    hydratedBatchSizes.push(items.length);
    return items.map((item) => item.sectionID === 60
      ? { ...item, savedContentComparisonText: "The obscure remote-only requirement applies." }
      : item);
  },
  matchesItem: (item) => savedEvidenceMatchesQuery(item, "remote-only"),
  normalizeMatches: (items) => items
});
assert.deepEqual(
  crossDeviceSearchPage.items.map((item) => item.sectionID),
  [60],
  "All Saved search stopped at the first 48 ID-only iOS bookmarks and missed a later match."
);
assert.deepEqual(hydratedBatchSizes, [48, 12], "Saved search hydration did not stay within bounded batches.");
assert.equal(crossDeviceSearchPage.exhausted, true);
assert.equal(crossDeviceSearchPage.hasMore, false);
const commonMatchBatchSizes = [];
const commonMatchSearchPage = await resolveSavedSearchPage({
  candidates: Array.from({ length: 120 }, (_, index) => ({ sectionID: index + 1 })),
  limit: 48,
  batchSize: 48,
  hydrateItems: async (items) => {
    commonMatchBatchSizes.push(items.length);
    return items.map((item) => ({ ...item, previewText: "common hydrated phrase" }));
  },
  matchesItem: (item) => savedEvidenceMatchesQuery(item, "common hydrated"),
  normalizeMatches: (items) => items
});
assert.equal(commonMatchSearchPage.items.length, 48);
assert.equal(commonMatchSearchPage.hasMore, true);
assert.equal(commonMatchSearchPage.exhausted, false);
assert.deepEqual(
  commonMatchBatchSizes,
  [48, 1],
  "Saved search should stop scanning once it has a visible page plus a has-more sentinel."
);
assert.doesNotMatch(appSource, /bookmarkIcon\.setAttribute\("aria-label", "Bookmarked"\)/);
assert.doesNotMatch(appSource, /className = "saved-section-status"/);
assert.match(appSource, /function projectLinkForAnnotationTarget[\s\S]*?normalizeAnnotationBlockID\(item\.blockID \|\| item\.anchorID \|\| item\.contentBlockID\) === targetBlockID/);
assert.match(appSource, /function projectSectionRecordForSection[\s\S]*?const blockID = normalizeAnnotationBlockID\(sectionPayload\.blockID\)/);
assert.match(appSource, /function savedEvidenceKey[\s\S]*?return `\$\{version\}:\$\{sectionID\}:\$\{blockID\}`/);
assert.doesNotMatch(appSource, /if \(saved && blockID && normalizeAnnotationBlockID\(savedRecord\?\.blockID\) !== blockID\)/);
assert.match(appSource, /item\.savedColumnKind === "bookmark" &&[\s\S]*?!normalizeAnnotationBlockID\(item\.blockID\)[\s\S]*?projectSavedScope: "section"/);
assert.match(appSource, /if \(searchActive\) return;[\s\S]*?savedInstance\.collapsedCodePrefixes/);
assert.doesNotMatch(savedEvidenceHeadingSource, /saved-evidence-search-toggle/);
assert.match(functionSource(appSource, "openColumnGroupMenu"), /_savedEvidenceSearch[\s\S]*?Search saved evidence/);
assert.match(indexSource, /class="saved-evidence-search"[\s\S]*?class="saved-evidence-search-input"[\s\S]*?class="saved-evidence-search-close"/);
assert.match(indexSource, /class="saved-projects-section[^>]*aria-label="Projects"/);
assert.match(indexSource, /class="code-filter-menu-toggle saved-projects-menu-toggle"[^>]*aria-label="Expand Projects"/);
assert.doesNotMatch(appSource, /heading\.textContent = showingArchived \? "Archived saved collections" : "Saved collections"/);
assert.match(appSource, /const visibleFolders = visibleRecords;/);
assert.match(appSource, /folderType\(visibleFolders\[sourceIndex\]\) !== folderType\(visibleFolders\[targetIndex\]\)/);
assert.match(stylesSource, /\.saved-collections-section \{[\s\S]*?border-top: 1px solid var\(--border\);/);
assert.doesNotMatch(indexSource, /class="code-filter-menu saved-code-filter-menu"/);
assert.match(appSource, /control\.setAttribute\("aria-expanded", String\(nextExpanded\)\)/);
assert.match(appSource, /if \(!expanded\) body\.hidden = true/);
assert.match(appSource, /options\.onCodeGroupToggle\(groupKey, collapsed\)/);
assert.match(appSource, /wireProjectSectionMotion\([\s\S]*?codeGroup,[\s\S]*?codeBody,[\s\S]*?onChange: \(expanded\)/);
assert.match(stylesSource, /\.saved-code-group\.is-collapsed \.saved-code-toggle-chevron/);
assert.match(stylesSource, /\.project-section-motion > \.project-section-motion-body[\s\S]*?max-height 420ms cubic-bezier/);
const projectFactEditorSource = functionSource(appSource, "appendSavedProjectFactEditor");
const structuredFactGroupsSource = appSource.match(/const projectStructuredFactGroups = \[[\s\S]*?\n\];/)?.[0] || "";
assert.match(projectFactEditorSource, /toggle\.textContent = "Project context"/);
assert.match(projectFactEditorSource, /address\.setAttribute\("aria-label", "Project address"\)/);
assert.match(projectFactEditorSource, /description\.setAttribute\("aria-label", "Project context"\)/);
assert.match(projectFactEditorSource, /projectSectionExpanded\(identity, "projectFacts", false\)/);
assert.match(projectFactEditorSource, /structuredToggle\.textContent = "Structured facts"/);
assert.match(projectFactEditorSource, /projectSectionExpanded\(identity, "structuredFacts", false\)/);
assert.match(projectFactEditorSource, /presentationGroups\.forEach/);
assert.doesNotMatch(projectFactEditorSource, /saved-project-structured-suggestion-menu|structuredSuggestionMenus/);
assert.doesNotMatch(projectFactEditorSource, /setAttribute\("role", "combobox"\)|aria-autocomplete|aria-haspopup/);
assert.doesNotMatch(projectFactEditorSource, /suggestions/);
assert.doesNotMatch(projectFactEditorSource, /createElement\("datalist"\)/);
assert.match(structuredFactGroupsSource, /label: "Building & code"[\s\S]*?Stories Above Grade[\s\S]*?Levels Below Grade[\s\S]*?Building Area/);
assert.match(structuredFactGroupsSource, /label: "Zoning"[\s\S]*?Tax Lot\(s\)[\s\S]*?Zoning Lot Composition[\s\S]*?Zoning District\(s\)[\s\S]*?Street Frontage\(s\)/);
assert.doesNotMatch(structuredFactGroupsSource, /Travel Distance|Exit Separation|Dead-End Length|Floor affected/);
assert.match(appSource, /\["stories", \["stories-above-grade", "Stories Above Grade"\]\]/);
assert.match(appSource, /\["sprinkler-status", \["sprinkler-protection", "Sprinkler Protection"\]\]/);
assert.match(appSource, /\["work-type", \["work-filing-type", "Work \/ Filing Type"\]\]/);
assert.match(projectFactEditorSource, /projectSectionExpanded\(identity, `structuredFacts:\$\{group\.key\}`, groupIndex === 0\)/);
assert.doesNotMatch(projectFactEditorSource, /saved-project-structured-custom-group|Add another fact|Additional fact name/);
assert.doesNotMatch(appSource, /function extractedProjectStructuredFacts/);
assert.doesNotMatch(projectFactEditorSource, /Proposed from the narrative|saved-project-structured-fact-status/);
assert.doesNotMatch(projectFactEditorSource, /Research may use as user-provided context/);
assert.doesNotMatch(projectFactEditorSource, /value\.placeholder = "Add value"/);
assert.match(projectFactEditorSource, /address\.addEventListener\("blur", save\)/);
assert.match(projectFactEditorSource, /description\.addEventListener\("blur", save\)/);
assert.match(projectFactEditorSource, /updateProjectFolder\(folder,/);
assert.match(stylesSource, /\.saved-project-fact-input \{[^}]*background: transparent;[^}]*font: inherit;/);
assert.match(stylesSource, /\.saved-project-fact-input:focus-visible \{[\s\S]*?box-shadow: none;/);
assert.match(stylesSource, /\.saved-project-structured-fact-value \{[^}]*background: transparent;/);
assert.match(stylesSource, /\.saved-project-structured-fact-value \{[^}]*text-align: right;/);
assert.match(stylesSource, /\.saved-project-structured-fact-value \{[^}]*min-width: 144px;[^}]*max-width: 100%;[^}]*justify-self: end;[^}]*field-sizing: content;/);
assert.match(stylesSource, /\.saved-project-structured-fact \+ \.saved-project-structured-fact::before,[\s\S]*?\.saved-project-evidence-body \.saved-code-group \.saved-row::after \{[^}]*right: 0;[^}]*left: 0;[^}]*height: 1px;[^}]*background: var\(--border\);/);
assert.match(stylesSource, /\.saved-project-structured-fact-value:focus-visible \{[^}]*box-shadow: none;/);
assert.match(stylesSource, /\.saved-evidence-heading-actions button,[\s\S]*?button\[aria-pressed="true"\] \{[\s\S]*?border-radius: 0;[\s\S]*?background: transparent;[\s\S]*?box-shadow: none;/);
assert.match(stylesSource, /\.saved-project-list:has\(\.saved-project-tile\.is-selected\) \.saved-project-tile:not\(\.is-selected\) \{[\s\S]*?opacity: 0\.58;/);
assert.match(stylesSource, /\.saved-project-tile\.is-selected \{[\s\S]*?box-shadow: none;/);
assert.match(stylesSource, /\.saved-project-tile\.is-selected \.saved-project-count \{[\s\S]*?color: #ffffff;/);
assert.match(stylesSource, /\.saved-projects-section\.is-selecting \.saved-project-tile\[data-bulk-selectable="true"\] \{[\s\S]*?opacity: 0\.58;/);
assert.match(stylesSource, /\.saved-project-tile\.is-bulk-selected \{[\s\S]*?opacity: 1 !important;[\s\S]*?box-shadow: none;/);
assert.match(indexSource, /id="workspace-actions"[^>]*aria-label="Choose Workspace"/);
assert.doesNotMatch(indexSource, /id="add-workspace"/);
assert.match(stylesSource, /\.workspace-add-button,[\s\S]*?\.workspace-actions-button \{[\s\S]*?display: inline-flex;[\s\S]*?padding: 0 11px;/);
assert.match(stylesSource, /\.saved-folder-context\.is-project \.project-coordination-button \{[^}]*height: 40px;[^}]*min-height: 40px;/);
assert.doesNotMatch(savedFolderContextSource, /project-notebook-button|project-report-draft-button/, "Notebook and Report belong in the Project's top menu.");
assert.match(stylesSource, /\.report-draft-shell \{[^}]*display: flex;[^}]*flex-direction: column;/, "Report sections must use a vertical flow that can animate without overlapping.");
assert.match(stylesSource, /\.report-draft-shell > \* \{[^}]*flex: 0 0 auto;/, "Expanded Report sources must scroll instead of collapsing earlier Report sections.");
assert.match(stylesSource, /\.report-draft-primary-actions \{[^}]*position: static;/, "Save Report and Export Report must scroll with the Report content.");
assert.match(stylesSource, /\.report-draft-panel :is\([^}]*\.project-section-motion \{[^}]*gap: 0;/, "Collapsed Report sections must not retain a grid gap that jumps away after motion settles.");
assert.match(stylesSource, /\.saved-folder-context\.is-project \.saved-project-facts-section > \.saved-project-facts-heading,[\s\S]*?\.saved-project-evidence-section > \.saved-evidence-heading \{[^}]*height: 40px;[^}]*min-height: 40px;/);
assert.match(stylesSource, /\.saved-folder-context\.is-project \.saved-project-facts-section > \.saved-project-facts-heading[\s\S]*?\.saved-project-structured-section > \.saved-project-facts-heading > \.saved-project-facts-toggle \{[^}]*height: 40px;[^}]*min-height: 40px;/);
assert.match(stylesSource, /\.saved-folder-context\.is-project \.project-section-motion >[^}]*\.project-section-toggle-chevron \{[^}]*width: 40px;[^}]*height: 40px;[^}]*flex-basis: 40px;/);
assert.match(stylesSource, /\.saved-folder-context\.is-project > \.project-studio-section > \.project-studio-section-heading \{[^}]*min-height: 30px;/);
assert.doesNotMatch(stylesSource, /\.reader-chapter-select-menu \[role="treeitem"\]\[aria-selected="true"\]/);
assert.match(stylesSource, /\.reader-nav-row \{[^}]*color: var\(--text-secondary\);[\s\S]*?\.reader-nav-label,[\s\S]*?background: transparent;/);
assert.doesNotMatch(stylesSource, /\.reader-nav-chapter-row:hover/, "Removed Reader contents row styling must not return.");
assert.doesNotMatch(stylesSource, /\.reader-nav-section\[aria-selected="true"\] \{[^}]*background: (?!transparent)[^;]+;/);
assert.match(stylesSource, /\.saved-panel \.saved-content\[hidden\] \{[\s\S]*?display: none;/, "Deactivating a Project must hide its Saved Evidence list.");
assert.match(stylesSource, /\.saved-project-fact-description \{[^}]*field-sizing: content;[^}]*height: auto;[^}]*min-height: 0;[^}]*max-height: none;[^}]*overflow: hidden;[^}]*resize: none;/);
assert.doesNotMatch(appSource, /descriptionResizeHandle/);
assert.doesNotMatch(stylesSource, /\.saved-project-fact-resize-handle/);
assert.match(sectionDetailSource, /createEvidenceCommentsEditor\(noteBody,[\s\S]*?evidenceCommentUndoState\(sectionTarget\)\)/, 'Evidence detail uses the shared comment editor with target-specific undo history');
assert.match(stylesSource, /\.section-detail-note-box textarea \{[\s\S]*?max-height: min\(70vh, 760px\);[\s\S]*?resize: none;/);
assert.match(stylesSource, /\.section-detail-note-resize-handle::after \{[\s\S]*?left: 50%;[\s\S]*?width: 36px;[\s\S]*?height: 2px;[\s\S]*?transform: translateX\(-50%\);/);
assert.doesNotMatch(functionSource(appSource, "renderReaderChapterSection"), /reader-section-project-context|renderReaderSectionProjectContext/);
assert.doesNotMatch(appSource, /description\.addEventListener\("input", resizeDescription\)/);
assert.doesNotMatch(appSource, /saved-project-facts-status/);
assert.doesNotMatch(functionSource(appSource, "appendSavedProjectFactEditor"), /status\.textContent = "Saving…"|status\.textContent = "Saved"/);
assert.match(appSource, /showWebNotice\(factsOnly \? "Project facts not saved" : "Project context not saved", error\.message \|\| "Could not save Project edits"\)/);
assert.match(stylesSource, /\.project-research-history-card strong \{[\s\S]*?font-weight: 400;/);
assert.match(stylesSource, /\.project-research-history-card:hover,[\s\S]*?\.project-research-history-card:focus-visible \{[\s\S]*?background: transparent;[\s\S]*?color: var\(--project-color\);/, "Project Research history hover should color the text without filling the row.");
assert.match(stylesSource, /\.project-research-history-card:hover :is\(strong, p, span\),[\s\S]*?color: inherit;/, "Project Research history child text does not follow the row hover color.");
assert.match(appSource, /function animateSavedMembershipUpdate\(content, previousHeight\)[\s\S]*?duration: 420,[\s\S]*?cubic-bezier\(0\.22, 1, 0\.36, 1\)/, "Saved Evidence membership updates do not animate their height with the standard disclosure motion.");
assert.match(appSource, /const preserveProjectChrome = options\.preserveProjectChrome === true;[\s\S]*?if \(preserveProjectChrome\) \{[\s\S]*?\.saved-project-count[\s\S]*?renderSavedProjects/, "Saved Evidence membership updates still rebuild the Project card instead of updating its count in place.");
assert.match(appSource, /panel\.__refreshProjectMembership = \(\) => refreshSavedPanelInPlace\(paneID, \{[\s\S]*?preserveProjectChrome: true,[\s\S]*?animateContentUpdate: true/, "Project-chip changes do not use the non-blinking Saved Evidence refresh path.");
assert.doesNotMatch(appSource, /appendSavedProjectResearchConversations|saved-project-research/);
assert.doesNotMatch(stylesSource, /saved-project-research/);
assert.match(appSource, /content\.style\.minHeight = `\$\{savedSearchContentMinHeight\}px`;[\s\S]*?const preservedScrollTop = scrollContainer\?\.scrollTop \|\| 0;\s*clear\(content\);[\s\S]*?scrollContainer\.scrollTop = preservedScrollTop;/);
assert.match(stylesSource, /\.saved-project-structured-group \{[\s\S]*?gap: 0;[\s\S]*?\.saved-project-structured-group\.project-section-motion\.is-open > \.saved-project-structured-group-body \{[\s\S]*?padding-top: 2px;/);
assert.match(stylesSource, /\.saved-project-structured-facts-list \{[^}]*width: calc\(100% \+ \(2 \* var\(--space-3\)\)\);[^}]*margin-inline: calc\(-1 \* var\(--space-3\)\);/);
assert.match(stylesSource, /\.saved-project-structured-fact \{[^}]*padding: var\(--space-2\) var\(--space-3\);/);
const evidenceRowStyle = stylesSource.match(/\.saved-panel \.saved-folder-context\.is-project \.saved-project-evidence-body \.saved-code-group \.saved-row \{([^}]+)\}/)?.[1] || "";
assert.match(evidenceRowStyle, /margin-inline: var\(--saved-evidence-start-inset\) var\(--panel-content-end-inset\);/);
assert.match(evidenceRowStyle, /padding: var\(--workspace-list-item-padding\);/, "Evidence highlights share Search's row padding.");
assert.doesNotMatch(evidenceRowStyle, /padding-inline(?:-start|-end)?:/, "Both sides use the shared padding.");
assert.doesNotMatch(stylesSource, /\.saved-folder-context\.is-project \.saved-project-blocknote/);
assert.doesNotMatch(stylesSource, /\.saved-folder-context\.is-project \.project-studio-research/);
assert.match(stylesSource, /\.saved-folder-context\.is-project \.saved-project-tool-controls \{[\s\S]*?display: grid;[\s\S]*?grid-auto-flow: column;[\s\S]*?grid-auto-columns: minmax\(0, 1fr\);[\s\S]*?width: 100%;/);
assert.doesNotMatch(appSource, /\["Research", "project-code-decisions-button", projectHasOpenCodeDecisions, openProjectCodeDecisions, closeProjectCodeDecisions\]/);
assert.match(appSource, /"toggle-analysis"/);
assert.match(appSource, /async function openProjectCodeDecisions[\s\S]*?await focusUtility\("analysis", "\.evidence-discovery textarea"\);/);
assert.match(appSource, /function projectHasOpenCodeDecisions[\s\S]*?return indexIsOpen && scopedResearchIsOpen;/);
assert.match(appSource, /function clearProjectSpecificResearch[\s\S]*?state\.researchConversationID = ""[\s\S]*?id\.startsWith\("research:conversation:"\)/);
assert.doesNotMatch(functionSource(appSource, "clearProjectSpecificResearch"), /state\.utilities\.analysis = false|id !== "utility:analysis"/, "Selecting a different Project folder still closes Research.");
assert.match(stylesSource, /\.saved-folder-context\.is-project \.saved-project-tool-controls button \{[\s\S]*?width: 100%;[\s\S]*?min-width: 0;[\s\S]*?font-weight: 400;/);
assert.doesNotMatch(stylesSource, /saved-evidence-collapse-toggle/);
const projectToolControlsRule = stylesSource.match(/\.saved-folder-context\.is-project \.saved-project-tool-controls \{([\s\S]*?)\n\}/)?.[1] || "";
const projectSectionRule = stylesSource.match(/\.saved-folder-context\.is-project > \.project-studio-section,\n\.saved-folder-context\.is-project > \.saved-project-overview-warning \{([\s\S]*?)\n\}/)?.[1] || "";
assert.doesNotMatch(projectToolControlsRule, /border-top/);
assert.doesNotMatch(projectSectionRule, /border-top/);
assert.match(stylesSource, /\.project-folder-type button \{[\s\S]*?background: var\(--menu-subtle-surface\);[\s\S]*?color: var\(--text-primary\);[\s\S]*?box-shadow: none;/);
assert.match(stylesSource, /\.project-folder-type button\[aria-pressed="true"\] \{[\s\S]*?background: var\(--surface-raised\);[\s\S]*?color: var\(--text-primary\);[\s\S]*?box-shadow: var\(--shadow-panel\);/);
assert.match(stylesSource, /\.saved-panel \.saved-code-toggle \{[\s\S]*?padding: var\(--space-1\) 0;/, "Saved Evidence code headers should keep the same compact height when expanded or collapsed.");
assert.doesNotMatch(stylesSource, /\.saved-panel \.saved-code-group\.is-collapsed \.saved-code-toggle/, "Saved Evidence code headers should not change spacing between collapsed and expanded states.");
assert.doesNotMatch(stylesSource, /\.saved-panel \.saved-code-group\.is-collapsed \+ \.saved-code-group\.is-collapsed/, "Collapsed Saved Evidence groups should not override the standard inter-group spacing.");
assert.match(stylesSource, /\.saved-panel \.saved-code-group \+ \.saved-code-group \{[\s\S]*?margin-top: var\(--space-2\);/, "Saved Evidence code-group spacing should remain stable in every expanded state.");
assert.match(stylesSource, /\.saved-row-actions button \{[\s\S]*?border-radius: 1000px;/, "Saved Evidence row actions must share the pill shape.");
assert.match(stylesSource, /\.saved-row-actions \{[\s\S]*?justify-content: flex-end;/, "Saved Evidence row actions must align to the right edge.");
assert.match(stylesSource, /\.is-saved-selecting \.saved-row-actions \{[\s\S]*?visibility: hidden;[\s\S]*?pointer-events: none;/, "Saved Evidence row actions must be hidden without changing row height during bulk selection.");
assert.doesNotMatch(stylesSource, /\.saved-panel\.is-saved-selecting \.saved-content[\s\S]*?padding-bottom:/, "Saved Evidence selection must not expand the evidence section with obsolete bulk-action padding.");
assert.match(stylesSource, /\.saved-row-actions button \{[\s\S]*?background: transparent;[\s\S]*?color: #404040;[\s\S]*?font-weight: 400;[\s\S]*?opacity: 0;/, "Saved Evidence actions must be hidden until their row is engaged.");
assert.match(stylesSource, /\.saved-section-row:hover \.saved-row-actions button,[\s\S]*?\.saved-section-row:focus-within \.saved-row-actions button \{[\s\S]*?opacity: 1;/, "Saved Evidence action text must reveal across the row hover area or keyboard focus.");
assert.match(stylesSource, /\.saved-row-actions button:hover,[\s\S]*?\.saved-row-actions button:focus-visible \{[\s\S]*?background: color-mix/, "Saved Evidence pill fills must appear only on direct action hover or focus.");
assert.match(stylesSource, /\.search-results \{[\s\S]*?width: calc\(100% \+ \(2 \* var\(--panel-padding\)\)\);[\s\S]*?margin-inline: calc\(-1 \* var\(--panel-padding\)\);[\s\S]*?overflow-x: hidden;/, "Search rows must span the column without horizontal overflow.");
assert.match(stylesSource, /\.result-row \{[\s\S]*?padding: var\(--space-4\) var\(--panel-padding\);/, "Search result dividers must retain a full-width row with an inner text gutter.");
assert.match(stylesSource, /--workspace-list-item-padding: 12px;/);
assert.match(stylesSource, /\.search-jump-open \{[^}]*padding: var\(--workspace-list-item-padding\);/, "Recently Viewed rows share their padding with Evidence.");
assert.match(stylesSource, /\.notebook-reference-chip \{[\s\S]*?display: inline-grid;[\s\S]*?border-radius: 0;[\s\S]*?background: transparent;[\s\S]*?box-shadow: none;/, "Notebook links must read as compact evidence previews rather than pills.");
assert.match(stylesSource, /\.notebook-card-row\.is-active-title \{[^}]*grid-template-columns: minmax\(0, 1fr\) auto;[^}]*align-items: center;[\s\S]*?\.notebook-card-list-title-editor \{[^}]*width: 100%;[^}]*background: transparent;[^}]*font-weight: 400;/, "The selected Notebook Note title must remain editable in the Notes list.");
assert.match(stylesSource, /\.notebook-reference-meta \{[\s\S]*?color: var\(--text-tertiary\);[\s\S]*?\.notebook-reference-title \{[\s\S]*?font-weight: 700;[\s\S]*?\.notebook-reference-preview \{[\s\S]*?-webkit-line-clamp: 2;/, "Notebook references must expose a compact source, title, and preview hierarchy.");
assert.match(stylesSource, /\.notebook-card-tile:hover strong,[\s\S]*?\.notebook-card-tile\[aria-pressed="true"\] strong \{[^}]*color: color-mix\(in srgb, var\(--project-color\) 35%, var\(--text-primary\)\);/, "Notebook card hover must keep a readable Project tint on its title.");
assert.match(stylesSource, /\.notebook-card-row\.is-selected \.notebook-card-tile strong \{[^}]*color: light-dark\(color-mix\(in srgb, var\(--project-color\) 35%, var\(--text-primary\)\), color-mix\(in srgb, var\(--project-color\) 72%, #fff\)\);/, "Notebook card selection must keep a readable Project tint in both themes.");
assert.match(stylesSource, /\.notebook-card-row\.is-selected \{[\s\S]*?background: transparent;/, "Notebook card selection must not use a filled row highlight.");
assert.match(stylesSource, /\.notebook-focus \{[^}]*grid-template-rows: auto minmax\(220px, 1fr\);[^}]*padding: var\(--space-2\) var\(--space-4\) var\(--space-3\);/, "Notebook content must use the same bottom inset as Report without an empty status row.");
assert.match(stylesSource, /\.notebook-draft-status \{[^}]*position: absolute;[^}]*bottom: 0;[\s\S]*?\.notebook-draft-status:empty \{ display: none; \}/, "Notebook sync status must overlay the column footer without reserving content height.");
assert.match(stylesSource, /\.workspace-context-menu \{[\s\S]*?grid-template-columns: minmax\(0, 1fr\);[\s\S]*?\.workspace-context-menu button \{[\s\S]*?width: 100%;[\s\S]*?min-width: 0;[\s\S]*?max-width: 100%;/, "Workspace menu rows must remain within the menu card.");
assert.match(stylesSource, /\.workspace-context-menu \.workspace-context-switch \{[\s\S]*?grid-template-columns: minmax\(0, 1fr\) auto;[\s\S]*?overflow: hidden;/, "Long workspace names must truncate before the fixed Current label.");
assert.match(appSource, /const selectedFolderType = isEditing && folderType\(project\) === "reference" \? "reference" : "project";/, "New records must be Projects while editing preserves legacy collection identity.");
assert.doesNotMatch(appSource, /typeGroup\.setAttribute\("aria-label", "Record type"\)/);
assert.doesNotMatch(appSource, /\["reference", "Saved collection", "Reusable research that is not attached to a job yet"\]/);
assert.match(appSource, /nameInput\.placeholder = isEditing && selectedFolderType === "reference" \? "Name" : "Project Name"/);
assert.match(appSource, /addressLabel\.hidden = selectedFolderType === "reference"/);
assert.match(appSource, /sheet\.classList\.toggle\("is-reference-folder", selectedFolderType === "reference"\)/);
assert.match(appSource, /address: selectedFolderType === "reference" \? "" : property\?\.enteredAddress \|\| addressInput\.value/,
  "Project edits must retain the entered address rather than replacing it with the lookup's normalized address.");
assert.match(appSource, /postResearch\("\/projects\/property\/lookup", \{ address, \.\.\.\(bbl \? \{bbl\} : \{\}\) \}\)/,
  "Address lookup must retain its optional lot identity.");
assert.match(appSource, /details\.structuredFacts = property\?\.structuredFacts \|\| \[\]/);
assert.doesNotMatch(appSource, /colorGroup\.hidden = selectedFolderType === "reference"/);
assert.match(stylesSource, /\.project-sheet-field\[hidden\] \{[\s\S]*?display: none;/);
assert.match(stylesSource, /\.project-create-sheet\.is-reference-folder \.project-description-input \{[\s\S]*?min-height: calc\(126px \+ var\(--space-3\)\);[\s\S]*?max-height: 230px;/);
assert.doesNotMatch(appSource, /typeLegend\.textContent = "Folder type"/);
assert.match(appSource, /function activeProjectsIconSVG\(\)[\s\S]*?<rect x="3" y="3"[\s\S]*?<rect x="14" y="14"/);
assert.match(appSource, /instance\.projectsMenuOpen = overrides\.projectsMenuOpen === undefined[\s\S]*?\? true[\s\S]*?: Boolean\(overrides\.projectsMenuOpen\);/);
assert.match(appSource, /archiveButton\.innerHTML = showingArchived \? activeProjectsIconSVG\(\) : archiveIconSVG\(\)/);
assert.match(appSource, /const defaultNonReaderPaneWidth = 400;/);
assert.match(appSource, /const legacyCoordinationPaneWidth = 430;[\s\S]*?const defaultCoordinationPaneWidth = 600;/);
assert.match(appSource, /const defaultReaderPaneWidth = 630;/);
assert.match(appSource, /const defaultSourceLinkedReaderPaneWidth = 630;/);
assert.match(appSource, /const defaultResearchPaneWidth = assistantHistoryWidth \+ 600;/);
assert.match(appSource, /const defaultCodeDecisionPaneWidth = 600;/);
assert.match(appSource, /const defaultSearchPaneWidth = 600;/);
assert.match(appSource, /paneID === "utility:search" \|\| paneID\.startsWith\("utility:search:"\)\) return defaultSearchPaneWidth;/);
assert.match(appSource, /return Math\.max\(defaultCodeDecisionPaneWidth, minimumWidthForPaneRole\(parsed\?\.paneRole\) \|\| 0\);/);
assert.match(appSource, /paneID === "utility:analysis" \|\| paneID\.startsWith\("utility:analysis:"\) \|\| paneID\.startsWith\("research:conversation:"\)\) return defaultResearchPaneWidth;/);
const migrateReaderWidth = new Function([
  'const currentColumnWorkflowView = () => "notebook"; const defaultPaneWidthForID = () => 630;',
  appSource.match(/const defaultReaderPaneWidth = [^;]+;/)[0],
  ...["minimumPaneWidthForID", "maximumPaneWidthForID", "constrainPaneWidth", "migrateLegacyPaneWidth"]
    .map(name => functionSource(appSource, name)),
  "return migrateLegacyPaneWidth;"
].join("\n"))();
for (const [stored, expected] of [[350,630], [400,630], [520,630], [600,630], [630,630], [900,900], [1000,1000], [1600,1600], [40,630], [0,630], [NaN,630]]) {
  assert.equal(migrateReaderWidth("reader:fixture", stored), expected,
    "Restored Reader widths preserve manual choices above the 630px minimum and default invalid/strip widths to 630px.");
}
assert.match(appSource, /if \(isProjectCoordinationPaneID\(paneID\) && value === legacyCoordinationPaneWidth\) \{[\s\S]*?return defaultCoordinationPaneWidth;/);
assert.match(appSource, /projectsMenuToggle\.onclick = \(\) => \{[\s\S]*?if \(instance\.projectsMenuOpen \|\| !showingArchived\) return;[\s\S]*?instance\.projectsArchiveMode = false;/);
assert.match(functionSource(appSource, "defaultActivePaneIDs"), /projectHasOpenNotebook/);
assert.doesNotMatch(functionSource(appSource, "defaultActivePaneIDs"), /paneIDForProjectDetail/);
assert.doesNotMatch(functionSource(appSource, "renderWorkspace"), /renderProjectDetail/);
assert.doesNotMatch(functionSource(appSource, "renderUtilityWorkspace"), /renderProjectDetail/);
assert.match(appSource, /convert\.disabled = !hasCapability\("projects"\)/);
assert.match(
  appSource,
  /if \(projectIsArchived\(project\)\) \{[\s\S]*?archivedLabel\.className = "settings-project-archive-label";[\s\S]*?archivedLabel\.textContent = "Archived";/,
  "Settings must mark only archived folders when active and archived folders share a name."
);
assert.match(appSource, /typeLabel\.textContent = folderTypeLabel\(project\)/, "Settings must identify each record as a Project or saved collection.");
assert.match(appSource, /folderRecordCountLabel\(selectedCollections\)/, "Legacy collection deletion must name the selected collections and leave ordinary Projects out of that action.");
assert.match(indexSource, /<button[^>]*class="[^"]*settings-project-clear-all[^"]*"[^>]*>Move all to Trash<\/button>/,
  "Settings keeps its compact visible bulk-action label.");
// Exercise the live Settings refresh path instead of an obsolete one-time snapshot.
await import("./settings-content-management-contract.mjs");
assert.match(
  appSource,
  /function projectOverviewRefreshPaneIDs\([\s\S]*?state\.utilities\.settings \? "utility:settings" : ""/,
  "Open Settings must refresh immediately after a folder is archived, restored, or deleted elsewhere."
);
assert.match(
  appSource,
  /refresh\.has\(descriptor\.id\) && descriptor\.id === "utility:settings"\) descriptor\.scrollTop = pane\?\.scrollTop/,
  "Refreshing Settings must preserve its vertical scroll position."
);
assert.doesNotMatch(appSource, /function renameAnnotationTag\(/);
assert.doesNotMatch(appSource, /function renderAnnotationTagEditor\(/);
assert.doesNotMatch(appSource, /saved-tag-filter/);
assert.match(appSource, /function wireCodeFilterMenu\([\s\S]*?"ArrowDown"[\s\S]*?"Home"[\s\S]*?"End"[\s\S]*?"Escape"/);
assert.match(stylesSource, /\.reader-notes-project-options \{[\s\S]*?max-height:[\s\S]*?overflow-y: auto;[\s\S]*?scrollbar-gutter: stable;/);
assert.match(appSource, /function renderAnnotationProjectEditor[\s\S]*?const projectListLabel = selectedProjects\.length === 0[\s\S]*?chips\.inert = !open;[\s\S]*?projectListToggle\.textContent = projectListLabel/);
assert.match(appSource, /selectedProjects\.length === 1[\s\S]*?primarySelectedProjectName[\s\S]*?: "MULTIPLE PROJECTS";/, "Multi-project Reader notes should use a stable MULTIPLE PROJECTS disclosure label.");
assert.match(stylesSource, /\.annotation-project-list-toggle\[aria-expanded="true"\]::after \{[\s\S]*?transform: rotate\(90deg\);/);
assert.match(appSource, /container\.dataset\.projectListOpen = "true";[\s\S]*?renderAnnotationProjectEditor\(container, target, sectionPayload, options\);/);
assert.match(stylesSource, /\.annotation-project-list-motion \{[\s\S]*?grid-template-rows: 0fr;[\s\S]*?420ms cubic-bezier\(0\.22, 1, 0\.36, 1\)/);
assert.match(stylesSource, /\.annotation-project-list-motion\.is-open \{[\s\S]*?grid-template-rows: 1fr;[\s\S]*?opacity: 1;/);
assert.match(stylesSource, /\.annotation-project-chip \+ \.annotation-project-chip \{[\s\S]*?border-top: 1px solid/);
assert.match(stylesSource, /@media \(prefers-reduced-motion: reduce\) \{[\s\S]*?\.annotation-project-list-motion,[\s\S]*?\.annotation-project-list-toggle::after \{[\s\S]*?transition: none;/);
assert.match(stylesSource, /\.saved-projects-menu\.is-open \.saved-project-list \{[\s\S]*?max-height:[\s\S]*?overflow-y: auto;/);
assert.match(stylesSource, /\.settings-project-archive-label \{[\s\S]*?text-transform: none;/);

assert.match(serverSource, /folder_type TEXT NOT NULL DEFAULT 'project'/);
assert.match(serverSource, /referenceProjectIDs\.has\(projectID\)/);
assert.match(serverSource, /record\.folderType !== "reference"/);
assert.match(entitlementSource, /project: \["PRO_REQUIRED_PROJECTS", "Projects and saved collections require Pro\."\]/);
assert.match(swiftModelSource, /enum CodeFolderType: String, Codable/);
assert.match(swiftModelSource, /case reference/);
assert.match(swiftStoreSource, /folder_type/);

console.log("permitext evidence folder contract passed");

assert.match(functionSource(appSource, "getWorkspacePaneHydrator"), /job\.descriptor\.scrollTop != null\) pane\.scrollTop = job\.descriptor\.scrollTop/, "Hydrated Settings restores captured scroll without rebuilding neighbors.");
