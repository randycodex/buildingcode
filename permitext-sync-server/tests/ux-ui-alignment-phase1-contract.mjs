import assert from "node:assert/strict";
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import {
  candidateSectionIDs,
  canonicalConstructionNavigationChapters,
  handleRequest,
  searchTextMatchesExactQuery
} from "../app.mjs";

const [clientSource, stylesSource, indexSource, projectSource] = await Promise.all([
  readFile(new URL("../public/app.js", import.meta.url), "utf8"),
  readFile(new URL("../public/styles.css", import.meta.url), "utf8"),
  readFile(new URL("../public/index.html", import.meta.url), "utf8"),
  readFile(new URL("../../NYC CC APP/NYC CC APP.xcodeproj/project.pbxproj", import.meta.url), "utf8")
]);

assert.equal(searchTextMatchesExactQuery(["Systems   required\nby this section"], "systems required by this"), true);
assert.equal(searchTextMatchesExactQuery(["fire-resistant construction"], "resistant construction"), true);
assert.equal(searchTextMatchesExactQuery(["systematically required"], "system"), false);
assert.equal(searchTextMatchesExactQuery(["Section 101.2."], "101.2"), true);
assert.equal(searchTextMatchesExactQuery(["Section 101.20"], "101.2"), false);
assert.deepEqual(
  [...candidateSectionIDs(
    new Map([["101.2", [1]], ["101.2.1", [2]], ["101.20", [3]]]),
    ["101.2"],
    "101.2",
    "101.2"
  )].sort(),
  [1, 2, 3],
  "Numeric prefix candidates must remain available for exact filtering of nested sections."
);
const canonicalized = canonicalConstructionNavigationChapters([
  { id: "46", codePrefix: "BC", chapterNumber: "K", fullTitle: "Appendix K: Elevators", sectionCount: 1 },
  { id: "47", codePrefix: "BC", chapterNumber: "K1", fullTitle: "Appendix K: Elevators", sectionCount: 3 },
  { id: "48", codePrefix: "BC", chapterNumber: "K2", fullTitle: "Appendix K: Elevators", sectionCount: 4 },
  { id: "49", codePrefix: "BC", chapterNumber: "K3", fullTitle: "Appendix K: Elevators", sectionCount: 5 }
]);
assert.equal(canonicalized.length, 1);
assert.equal(canonicalized[0].id, "46");
assert.deepEqual(canonicalized[0].sourceChapterIDs, ["46", "47", "48", "49"]);
assert.equal(canonicalized[0].sectionCount, 13);

assert.match(clientSource, /&match=\$\{matchMode\}&readerSourceMetadata=1&limit=\$\{searchResultPageSize\}&offset=0&candidateOffset=0&grouped=true\$\{sourceScope\.querySuffix\}/);
assert.match(clientSource, /&match=\$\{options\.matchMode \|\| "words"\}` \+[\s\S]*?&candidateOffset=\$\{encodeURIComponent\(String\(options\.candidateOffset\)\)\}\$\{options\.sourceScope\.querySuffix\}/);
assert.match(clientSource, /matchMode === "words" \|\| searchResultMatchesExactQuery\(result, query\)/, "Phrase mode must still exact-filter initial results.");
assert.match(clientSource, /options\.matchMode === "words" \|\| searchResultMatchesExactQuery\(result, options\.query\)/, "Phrase mode must still exact-filter later pages.");
assert.match(clientSource, /function renderWorkspaceLoadError\(error\)[\s\S]*?role", "alert"[\s\S]*?Try again[\s\S]*?window\.location\.reload\(\)/);
assert.match(clientSource, /async function resumeClerkSignInReturn\(\)[\s\S]*?searchParams\.delete\("clerk_return"\)[\s\S]*?state\.utilities\.settings = true;[\s\S]*?catch \(error\)[\s\S]*?Sign-in could not be completed\./);
assert.doesNotMatch(clientSource, /async function resumeClerkSignInReturn\(\)[\s\S]*?if \(!config\.available\) throw new Error\("Secure sign-in is not configured\."\)/);
assert.match(clientSource, /if \(clerkSignInReturnNotice\) \{[\s\S]*?setStatus\(clerkSignInReturnNotice\.message, clerkSignInReturnNotice\.isError\)/);
assert.match(stylesSource, /\.workspace-load-error \.toolbar-button \{[\s\S]*?border: 0;[\s\S]*?background: transparent;[\s\S]*?box-shadow: none;/);
assert.match(stylesSource, /\.workspace-panel:not\(\.reader-panel\),[\s\S]*?scrollbar-width: none;[\s\S]*?\.workspace-panel:not\(\.reader-panel\) \*::-webkit-scrollbar \{[\s\S]*?display: none;/);
assert.doesNotMatch(stylesSource, /\.reader-content[^}]*scrollbar-width: none;/);
assert.match(stylesSource, /\.reader-panel \.reader-content \{[^}]*margin-right: 0;[^}]*padding-inline: var\(--space-4\);[^}]*scrollbar-gutter: stable both-edges;[^}]*scrollbar-color: auto;[^}]*scrollbar-width: auto;/);
assert.match(stylesSource, /\.reader-panel \.reader-content::\-webkit-scrollbar-track \{[\s\S]*?margin-top: calc\(var\(--reader-scrollbar-track-top\) \+ var\(--space-5\)\);/);
assert.match(stylesSource, /\.reader-panel \.reader-body \{[^}]*grid-row: 1;[^}]*margin-bottom: 0;/, "Reader content must stop at the shared column bottom baseline.");
assert.match(stylesSource, /\.search-dock \{[^}]*--search-field-height: 48px;/);
assert.match(stylesSource, /\.search-panel \.search-box \{[^}]*height: var\(--search-field-height\);[^}]*min-height: var\(--search-field-height\);[^}]*border: 0;[^}]*border-radius: var\(--radius-pill\);/, "The main Search field must be 48 pixels high.");
assert.match(stylesSource, /\.report-draft-add-controls button \{[^}]*width: auto;[^}]*height: 40px;[^}]*min-height: 40px;/, "Compact Report add controls must remain 40 pixels high.");
assert.match(stylesSource, /\.report-draft-primary-actions button \{[^}]*width: auto;[^}]*height: 40px;[^}]*min-height: 40px;/, "Compact Report save/export controls must remain 40 pixels high.");
assert.match(clientSource, /function confirmAccountDeletion\([\s\S]*?Type DELETE to confirm[\s\S]*?confirmButton\.disabled = true/);
assert.match(clientSource, /I understand that deleting Per Codes does not cancel App Store billing\./);
assert.match(clientSource, /Per Codes will delete[\s\S]*?Per Codes will not delete/);
assert.match(clientSource, /Canceling Stripe billing[\s\S]*?Deleting Per Codes data[\s\S]*?Clearing this device[\s\S]*?Removing Per Codes sign-in identity/);
assert.match(clientSource, /Retry cleanup/);
assert.match(clientSource, /Contact Support/);
assert.doesNotMatch(clientSource, /clerk\?\.user\?\.delete\(\)/);
assert.doesNotMatch(clientSource, /deleteLocalWorkboard\(projectID\)\.catch\(\(\) => \{\}\)/);
assert.doesNotMatch(clientSource, /start\(\)\.catch\([\s\S]*?settingsTemplate[\s\S]*?\.settings-list/);
assert.match(clientSource, /const replacesReader = !pro && state\.readers\.length >= 1;/);
assert.match(clientSource, /Choose another code for this Reader/);
assert.match(clientSource, /const visibleFolders = visibleRecords;[\s\S]*?visibleFolders\.forEach/);
assert.doesNotMatch(clientSource, /const visibleProjects = visibleRecords\.filter\(folderIsProject\)/);
assert.match(clientSource, /function unassignedSavedEvidenceKeys[\s\S]*?activeProjectRecords\(projects \|\| \[\]\)/);
assert.match(clientSource, /typeLabel\.textContent = folderTypeLabel\(project\)/);
assert.match(clientSource, /folderRecordCountLabel\(selectedCollections\)/);
assert.match(indexSource, /id="add-reader"[^>]*aria-label="New reader"[^>]*title="New reader"[^>]*data-workspace-icon="plus"[\s\S]*?<span>New reader<\/span>/);
assert.match(indexSource, /class="workflow-layout-actions"[^>]*aria-label="Column layout"/);
assert.match(indexSource, /id="collapse-all-columns"[^>]*data-workspace-icon="panel-left-close"[\s\S]*?id="expand-all-columns"[^>]*data-workspace-icon="panel-left-open"[\s\S]*?id="fit-columns"[^>]*data-workspace-icon="rotate-ccw"/);
assert.match(indexSource, /settings-project-clear-all[\s\S]*?Move all saved collections to Trash/);
assert.match(indexSource, /<summary aria-label="Trash"><span[^>]*>Trash<\/span>/);
assert.match(indexSource, /Restore deleted items within 30 days\./);
assert.match(stylesSource, /\.search-result-summary \{[\s\S]*?color: var\(--text-primary\);/);
assert.doesNotMatch(projectSource, /TARGETED_DEVICE_FAMILY = "1,2";/);
assert.equal((projectSource.match(/TARGETED_DEVICE_FAMILY = 1;/g) || []).length, 8);

const server = createServer((request, response) => {
  handleRequest(request, response).catch((error) => {
    response.statusCode = 500;
    response.end(error instanceof Error ? error.message : String(error));
  });
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const port = server.address().port;
const getJSON = async (path) => {
  const response = await fetch(`http://127.0.0.1:${port}${path}`);
  if (response.status !== 200) {
    const body = await response.text();
    assert.fail(`${path} returned ${response.status}: ${body}`);
  }
  return response.json();
};

try {
  const chapterList = await getJSON("/code/chapters?code=BC");
  const appendixKOptions = chapterList.chapters.filter((chapter) =>
    String(chapter.fullTitle || "").startsWith("Appendix K:")
  );
  assert.equal(appendixKOptions.length, 1);
  assert.equal(String(appendixKOptions[0].id), "46");
  assert.deepEqual(appendixKOptions[0].sourceChapterIDs, ["46", "47", "48", "49"]);

  const appendixK = (await getJSON("/code/chapters/46")).chapter;
  const sectionNumbers = appendixK.sections.map((section) => String(section.sectionNumber || ""));
  for (const sectionNumber of ["K101.1", "K201.1", "K301.1"]) {
    const sectionIndex = sectionNumbers.indexOf(sectionNumber);
    assert.notEqual(sectionIndex, -1, `Canonical Appendix K omitted ${sectionNumber}.`);
    const windowed = (await getJSON(
      `/code/chapters/46?include=body&bodyStart=${sectionIndex}&bodyLimit=1`
    )).chapter;
    const bodyText = (windowed.sections[sectionIndex]?.blocks || [])
      .map((block) => block.plainText || block.html || "")
      .join(" ")
      .trim();
    assert(bodyText, `Canonical Appendix K did not hydrate ${sectionNumber}.`);
  }

  const query = encodeURIComponent("systems required by this");
  const broad = await getJSON(`/code/search?q=${query}&code=BC&limit=25&offset=0`);
  assert.equal(
    broad.results.some((result) => searchTextMatchesExactQuery([
      result.sectionNumber,
      result.title,
      result.headingLine,
      result.snippet
    ], "systems required by this")),
    true,
    "Broad search should surface literal phrase matches after the search-ranking improvements."
  );
  const exact = await getJSON(`/code/search?q=${query}&code=BC&match=exact&limit=25&offset=0`);
  assert.equal(exact.totalResults, 5);
  assert.equal(exact.results.length, 5);
  assert(exact.results.some((result) => String(result.id) === "1840"));
  assert.equal(exact.hasMore, false);
  for (const result of exact.results) {
    assert(searchTextMatchesExactQuery([result.sectionNumber, result.title, result.headingLine, result.snippet],
      "systems required by this"), "Exact mode must return only literal phrase matches.");
  }

  const commonQuery = encodeURIComponent("of");
  const commonPageOne = await getJSON(
    `/code/search?q=${commonQuery}&match=exact&limit=25&offset=0&candidateOffset=0`
  );
  assert.equal(commonPageOne.results.length, 25);
  assert.equal(commonPageOne.hasMore, true);
  assert.equal(commonPageOne.totalResults, null);
  assert(Number(commonPageOne.nextCandidateOffset) > 0);
  const commonPageTwo = await getJSON(
    `/code/search?q=${commonQuery}&match=exact&limit=25&offset=25&candidateOffset=${commonPageOne.nextCandidateOffset}`
  );
  assert.equal(commonPageTwo.results.length, 25);
  assert.equal(commonPageTwo.offset, 25);
  const firstPageIDs = new Set(commonPageOne.results.map((result) => String(result.id)));
  assert.equal(commonPageTwo.results.some((result) => firstPageIDs.has(String(result.id))), false);
  for (const result of [...commonPageOne.results, ...commonPageTwo.results]) {
    assert.equal(searchTextMatchesExactQuery([
      result.sectionNumber,
      result.title,
      result.headingLine,
      result.snippet
    ], "of"), true);
  }
} finally {
  await new Promise((resolve, reject) => server.close((error) => error ? reject(error) : resolve()));
}

console.log("UX/UI alignment Phase 1 contract passed.");
