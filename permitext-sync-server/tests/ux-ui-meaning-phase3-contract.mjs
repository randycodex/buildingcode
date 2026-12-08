import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const serverRoot = new URL("../", import.meta.url);
const iosRoot = new URL("../../NYC CC APP/permitext/", import.meta.url);

const [
  webClient,
  webStyles,
  webIndex,
  serviceWorker,
  iosApp,
  iosSaved,
  iosResearch,
  iosResearchModels,
  iosViewModel,
  iosNotebook,
  iosOrganizationHub,
  iosSettings
] = await Promise.all([
  readFile(new URL("public/app.js", serverRoot), "utf8"),
  readFile(new URL("public/styles.css", serverRoot), "utf8"),
  readFile(new URL("public/index.html", serverRoot), "utf8"),
  readFile(new URL("public/service-worker.js", serverRoot), "utf8"),
  readFile(new URL("PermitextApp.swift", iosRoot), "utf8"),
  readFile(new URL("Views/BookmarksView.swift", iosRoot), "utf8"),
  readFile(new URL("Views/ResearchView.swift", iosRoot), "utf8"),
  readFile(new URL("Models/ResearchNotebookModels.swift", iosRoot), "utf8"),
  readFile(new URL("ViewModels/CodeLibraryViewModel.swift", iosRoot), "utf8"),
  readFile(new URL("Views/NotebookView.swift", iosRoot), "utf8"),
  readFile(new URL("Views/OrganizationProjectHubView.swift", iosRoot), "utf8"),
  readFile(new URL("Views/SettingsView.swift", iosRoot), "utf8")
]);

// Canonical product meanings:
// Saved = preserved code; Project = scoped job context; Report = professional artifact;
// Export = an action or produced file.
assert.match(iosApp, /\.accessibilityLabel\("Saved"\)/, "The acceptance shell retains the Saved destination.");
assert(iosApp.includes('.accessibilityLabel(projectScoped ? "Project" : "Saved")'),
  "The main shell names the scoped Project and the unscoped Saved collection explicitly.");
assert.doesNotMatch(iosApp, /\.accessibilityLabel\("Projects"\)/);
assert.match(iosSaved, /private var screenTitle: String \{ onOpenProject == nil \? "Saved" : "Projects" \}/);
assert.match(iosSaved, /\.codePinnedTopBar \{\s*pinnedSavedHeader/);
assert.match(iosSaved, /private var pinnedSavedHeader[\s\S]*?CodeScreenTitleRow\(title: screenTitle/);
assert.match(iosSaved, /CodeScreenTitleRow\(title: "Saved"/);
assert.match(iosSaved, /if showsProjectsSection \{ folderGrid\(projectFolders\)/);
assert.match(iosSaved, /NavigationLink \{\s*ProjectView\(folderID: folder\.id\)\s*\.id\(library\.privateSessionID\)/);
assert.match(iosSaved, /CodeScreenSectionEyebrow\(text: "References"/);
assert.match(iosSaved, /private var savedBookmarkList[\s\S]*?NavigationLink \{[\s\S]*?bookmarkDestination\(for: bookmark\)/);
assert.match(iosSaved, /library\.folders\.filter \{ \$0\.folderType == \.project && \$0\.deletedAt == nil \}/);
assert.match(iosSaved, /library\.folders\.filter \{ \$0\.folderType == \.reference \}/);
assert.match(iosSaved, /if isProjectFolder \{[\s\S]*?projectHub/);
assert.match(iosSettings, /CodeEyebrow\(text: "Data & Storage"/);
assert.match(iosSettings, /Text\("Projects and saved collections"\)/);
assert.match(iosSettings, /folder\.folderType == \.project \? "Project" : "Saved collection"/);
assert.match(iosSettings, /folderDeletionDescription\(/);
assert.doesNotMatch(iosSettings, /Delete project\?|Delete projects\?/);

assert.match(iosResearch, /researchAccessRecovery\([\s\S]*?buttonTitle: "Open Account"[\s\S]*?section: \.account/);
assert.match(iosResearch, /researchAccessRecovery\([\s\S]*?buttonTitle: "View Plans"[\s\S]*?section: \.plan/);
assert.match(iosResearch, /Your selected Reader passage is kept/);
assert.match(iosResearch, /guard library\.signedInAccount != nil,[\s\S]*?library\.hasResearchAccess/);
assert.match(iosResearch, /library\.folders\.filter \{ \$0\.folderType == \.project \}/);
assert.match(iosResearch, /Project context: \\\(projectName/);
assert.match(iosResearch, /conversation\.sourceStatus == "changed"[\s\S]*?Refresh Sources/);
assert.match(iosResearch, /conversation\.projectContextReviewRequired[\s\S]*?projectContextWarning/);
assert.match(iosResearch, /Confirm Current Project/);
assert.match(iosResearchModels, /struct ResearchProjectContextReviewRequest/);
assert.match(iosResearch, /researchSendIsBlocked/);
assert.match(iosResearch, /Button \{[\s\S]*?onOpenCitation\(citation\)/);
assert.match(iosResearch, /onOpenCitation\(citation\)[\s\S]*?\.accessibilityHint\("Opens in Reader"\)[\s\S]*?citationAccessibilityIdentifier\(citation\)/);
for (const label of [
  "What the cited evidence establishes",
  "Assumptions used",
  "Project facts still needed",
  "Limits of this answer",
  "Questions that would materially advance this answer",
  "Related evidence to add",
  "Cited sources"
]) {
  assert(iosResearch.includes(label), `iPhone Research is missing ${label}.`);
}
assert.match(iosResearch, /if !answer\.missingFacts\.isEmpty[\s\S]*?Text\("Project facts still needed"\)[\s\S]*?ForEach\(Array\(answer\.missingFacts/);
for (const field of ["sectionID", "sourceIDs", "relevance", "codeVersion", "codeEdition", "corpusLabel", "evidenceRole"]) {
  assert(iosResearchModels.includes(`var ${field}:`), `iPhone citation model is missing ${field}.`);
}
assert.match(iosResearch, /func openCitation\(_ citation: ResearchCitation[\s\S]*?SearchReaderRoute\(sectionID: resolvedSectionID, sourceVersion: citation\.codeVersion\)/);
assert.match(iosViewModel, /pendingDeepLinkedSectionID = sectionID[\s\S]*?selectedTab = \.search/);
assert.match(iosViewModel, /func reviewResearchProjectContext\(/);
assert.match(iosNotebook, /\.navigationTitle\("Notes"\)/);

assert.match(iosSaved, /ProjectSectionScreen\(title: "Reports"/);
assert.match(iosSaved, /isProjectReportBuilding \? "Opening PDF…" : "Open PDF"/);
assert.match(iosSaved, /library\.projectReportPDF\(manifestID: report\.id\)/);
assert.doesNotMatch(iosSaved, /projectHubSection\(title: "Exports"|Create & Save iOS PDF/);
assert.match(iosOrganizationHub, /label: "Reports"/);
assert.match(iosOrganizationHub, /projectSection\(title: "Reports"/);

const readerCreationSource = webClient.slice(webClient.indexOf("async function startNewResearchFromSelection("),
  webClient.indexOf("async function addResearchSelectionToCurrent("));
assert.match(readerCreationSource, /postResearch\("\/research\/conversations\/create", \{[\s\S]*?selections: passages\.map/);
assert.match(readerCreationSource, /projectID: selection\.projectID \|\| ""/, "Passage-based Research retains the Project association.");
assert.match(webClient, /function researchProjectChoices[\s\S]*?activeProjectRecords\(currentContentSummary\(\)\.projects \|\| \[\]\)/);
assert.doesNotMatch(webClient, /folders\.filter\(\(folder\) => !folderIsProject\(folder\)\)\.forEach/);
assert.match(webClient, /const exactSource = answerSources\.find[\s\S]*?openSourceInReader\(exactSource/);
assert.match(webClient, /if \(citation\.sectionID \|\| citation\.sectionNumber\)[\s\S]*?openSourceInReader\(citation/);
assert.match(webClient, /: "Governing"/);
assert.doesNotMatch(webClient, /projectOwnership\.textContent = `Project: \$\{identity\.name\}`/);
assert.match(webClient, /function renderProjectNotebook[\s\S]*?headingTitle\.textContent = "Notes"[\s\S]*?heading\.append\(headingTitle\)/);
assert.match(webClient, /function createReportPaneHeader[\s\S]*?title\.textContent = "Report"[\s\S]*?heading\.append\(title\)/);
assert.doesNotMatch(webClient, /Project Report Manifest as PDF/);
assert.match(webIndex, /\/web\/app\.js\?v=[^"']+/);

console.log("UX/UI meaning Phase 3 contract passed.");
