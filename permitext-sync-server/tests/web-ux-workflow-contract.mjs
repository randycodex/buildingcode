import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import vm from "node:vm";

const source = await readFile(new URL("../public/app.js", import.meta.url), "utf8");

function actual(name) {
  const start = source.search(new RegExp(`(?:async )?function ${name}\\(`));
  const end = source.indexOf("\n}", start);
  assert.ok(start >= 0 && end > start, name);
  return source.slice(start, end + 2);
}

function load(context, ...names) {
  vm.runInContext(names.map(actual).join("\n"), context);
}

test("Search excerpts center the match and preserve exact source identity", () => {
  const context = vm.createContext({
    researchCodeEdition: () => "2022",
    escapeRegExp: value => value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
  });
  load(context, "stripLeadingSectionNumber", "searchResultPresentation");
  const record = {
    sectionID: 291, codePrefix: "BC", codeVersion: "exact-edition",
    sectionNumber: "2.1.", headerLine: "SECTION BC 403", headingLine: "HIGH-RISE BUILDINGS",
    title: "Stairs shall be provided. ".repeat(12), snippet: "Stairs shall be provided. ".repeat(12)
  };
  const before = structuredClone(record);
  const card = context.searchResultPresentation(record, "Stairs");
  assert.equal(card.number, "2.1.");
  assert.equal(card.heading, "HIGH-RISE BUILDINGS");
  assert.ok(card.excerpt.length <= 234);
  assert.match(card.excerpt, /Stairs/);
  assert.deepEqual(record, before);

  const short = context.searchResultPresentation({
    sectionNumber: "403.2", codePrefix: "BC", title: "403.2 Construction",
    snippet: "403.2 Construction The building shall comply."
  }, "building");
  assert.equal(short.heading, "Construction");
  assert.equal(short.excerpt, "The building shall comply.");

  const late = context.searchResultPresentation({
    ...record,
    snippet: "A long context sentence. ".repeat(20) + " stairs shall comply. " + "Following context. ".repeat(20)
  }, "stairs");
  assert.match(late.excerpt, /stairs/);
  assert.ok(late.excerpt.length <= 234);
});

test("Assistant reference labels follow the answer's exact request", () => {
  const context = vm.createContext({});
  load(context, "researchAnswerQuestions");
  const answer = { id: "a2", role: "assistant", requestID: "two", answer: {} };
  const conversation = {
    starterQuestion: "First question",
    messages: [
      { id: "q1", role: "user", question: "First question", requestID: "one" },
      { id: "a1", role: "assistant", requestID: "one", answer: {} },
      { id: "q2", role: "user", question: "Follow-up question", requestID: "two" },
      { id: "q3", role: "user", question: "Later concurrent question", requestID: "three" },
      answer,
      { id: "orphan", role: "assistant", requestID: "missing", answer: {} }
    ]
  };
  assert.deepEqual(Object.fromEntries(context.researchAnswerQuestions(conversation)),
    {a1: "First question", a2: "Follow-up question"});
  const legacy = { messages: [{ role: "user", question: "Legacy follow-up" }, { id: "old", role: "assistant", answer: {} }] };
  assert.equal(context.researchAnswerQuestions(legacy).get("old"), "Legacy follow-up");
});

test("Assistant source timestamps follow the local day and date-only values do not shift", () => {
  const render = actual("renderResearchInterpretation");
  const date = render.slice(render.indexOf("const parsedSourceAsOf ="),render.indexOf("if (codeBasisText ||"));
  const display = vm.runInNewContext("(result) => { " + date + " return sourceAsOf; }");
  const previous = process.env.TZ;
  try {
    process.env.TZ = "America/New_York";
    assert.equal(display({sourceAsOf:"2026-12-23T04:04:05.678Z"}), "2026-12-22");
    assert.equal(display({sourceAsOf:"2026-08-25T23:30:00-04:00"}), "2026-08-25");
    assert.equal(display({sourceAsOf:"2026-12-23"}), "2026-12-23");
    assert.equal(display({sourceAsOf:"invalid"}), "");
    process.env.TZ = "UTC";
    assert.equal(display({sourceAsOf:"2026-12-23T04:04:05.678Z"}), "2026-12-23");
  } finally {
    if (previous === undefined) delete process.env.TZ;
    else process.env.TZ = previous;
  }
});

test("Assistant History pages within the selected Project and opens in the same column", async () => {
  const instance = { id: "assistant-column", key: "analysis" };
  const project = { id: "record-a" };
  const recent = { id: "recent", primaryProjectID: project.id };
  const older = { id: "older", primaryProjectID: project.id };
  const foreign = { id: "foreign", primaryProjectID: "record-b" };
  const firstPage = { conversations: [recent, foreign], nextCursor: "older-page", hasMore: true };
  const requests = [], opened = [];
  const track = {};
  const content = { querySelector: () => null, replaceChildren() {} };
  const panel = { isConnected: true, parentNode: track, classList: { add() {} }, querySelector: () => content };
  let view, finishPage;
  const context = vm.createContext({
    state: { utilityInstances: [instance] }, track, activeWorkspaceID: "workspace-a",
    workspaceProject: () => project, projectDetailKey: item => item.id,
    activeAccount: () => ({ userID: "owner" }), captureAccountRequest: () => 1, isCurrentAccountRequest: () => true,
    hasCapability: () => true, researchV2Rollout: { refresh: async () => ({ available: true }) },
    researchDraftPaneIDs: new Set(), researchNewChatDrafts: new Map(),
    paneIDForUtilityInstance: item => item.id, renderUtility: () => panel, analysisTemplate: {},
    showColumnLoadingStatus() {}, assistantHistoryManagement: () => ({}),
    createResearchV2View(options) { view = options; return { element: {} }; },
    openResearchConversation: async (id, options) => opened.push([id, options.instance, options.refreshList]),
    async postResearch(path, values) {
      assert.equal(path, "/research/conversations/list");
      requests.push({ ...values });
      if (!values.cursor) return firstPage;
      if (values.cursor === "older-page") return { conversations: [older, foreign], nextCursor: "last-page", hasMore: true };
      return new Promise(resolve => { finishPage = resolve; });
    },
    MutationObserver: class {}, requestAnimationFrame() {}
  });
  load(context, "researchWorkspaceProjectID", "researchConversationInWorkspace", "researchConversationHistoryGroups",
    "researchConversationTitle", "renderResearchV2Pane", "renderResearch");

  await context.renderResearch(instance.id);
  assert.ok(view, content.textContent);
  assert.deepEqual(Array.from(view.history), [recent]);
  assert.equal(view.hasMore, true);
  const page = await view.onLoadMore();
  assert.deepEqual(Array.from(page.conversations), [older]);
  await view.onOpen(older.id);
  assert.deepEqual(opened, [[older.id, instance, true]]);

  const pending = view.onLoadMore();
  context.activeWorkspaceID = "workspace-b";
  finishPage({ conversations: [{ ...older, id: "last" }], nextCursor: null, hasMore: false });
  await pending;
  assert.equal(view.isCurrent(), false);
  assert.equal(firstPage.nextCursor, "last-page", "A late response cannot advance the former workspace's history");
  assert.deepEqual(requests, [
    { limit: 30, projectID: project.id },
    { limit: 30, projectID: project.id, cursor: "older-page" },
    { limit: 30, projectID: project.id, cursor: "last-page" }
  ]);
});

test("Workspace tool buttons reflect plan access and open columns", () => {
  const button = () => ({ setAttribute(key, value) { this[key] = value; } });
  let pro = true;
  const context = vm.createContext({
    document: { querySelectorAll: () => [] }, syncReaderToolbarButton() {}, syncTopbarProjectToolStates() {},
    toggleSearchButton: button(), toggleAnalysisButton: button(),
    toggleCalculatorButton: button(), toggleArchiveButton: null, toggleWorkboardButton: null,
    state: { utilityInstances: [{ key: "analysis" }], utilities: { analysis: false } },
    isProAccount: () => pro, currentColumnWorkflowView: () => "research"
  });
  load(context, "setUtilityButtonStates");
  context.setUtilityButtonStates();
  assert.equal(context.toggleAnalysisButton["aria-pressed"], "true");
  context.state.utilityInstances = [];
  context.setUtilityButtonStates();
  assert.equal(context.toggleAnalysisButton["aria-pressed"], "false");
  context.state.utilities.analysis = true;
  context.setUtilityButtonStates();
  assert.equal(context.toggleAnalysisButton["aria-pressed"], "true");

  const buttons = [context.toggleSearchButton, context.toggleAnalysisButton, context.toggleCalculatorButton];
  for (const control of buttons) assert.equal(control.disabled, false);
  pro = false;
  context.setUtilityButtonStates();
  for (const control of buttons) assert.equal(control.disabled, true);
});

test("Report checks that a Note's edits are saved before including it", async () => {
  const identity = { userID: "owner" };
  const sources = [{ kind: "evidence", id: "passage" }, { kind: "notebookCard", id: "note" }];
  for (const scenario of ["saved", "editor-pending", "conflict", "draft-pending", "empty", "account-changed"]) {
    const calls = [];
    let reads = 0, accountCurrent = true;
    const context = vm.createContext({
      isCurrentAccountRequest: request => request === identity && accountCurrent,
      accountContextChangedError: () => new Error("Account changed"),
      notebookColumnMounts: new Map([["open-note", {
        activeCardID: () => "note", hasPendingEdits: () => scenario === "editor-pending",
        async prepareCardMutation() { calls.push("flush-editor"); return false; }
      }]]),
      async loadNotebookDraft(...keys) {
        assert.deepEqual(keys, ["owner", "project", "note"]);
        calls.push("read-draft");
        reads++;
        if (scenario === "conflict") return { recoveryConflict: true };
        if (scenario === "draft-pending" || reads === 1 && scenario === "saved") return { id: "draft" };
        return null;
      },
      async synchronizeNotebookDraft(draft, request) {
        assert.equal(draft.id, "draft");
        assert.equal(request, identity);
        calls.push("sync-draft");
      },
      async postResearch(path, { projectID, cardID }) {
        assert.deepEqual([path, projectID, cardID], ["/notebook/cards/get", "project", "note"]);
        calls.push("read-saved-note");
        if (scenario === "account-changed") accountCurrent = false;
        return { card: { plainText: scenario === "empty" ? "" : "Saved Note content" } };
      }
    });
    load(context, "requireCurrentAccountRequest", "prepareReportNoteSources");
    const checking = context.prepareReportNoteSources("project", sources, identity);
    if (scenario === "saved") {
      await checking;
      assert.deepEqual(calls, ["read-draft", "sync-draft", "read-draft", "read-saved-note"]);
    } else {
      const failures = {
        "editor-pending": /device draft is preserved/, conflict: /save conflict/,
        "draft-pending": /still has pending edits/, empty: /no saved content/, "account-changed": /Account changed/
      };
      await assert.rejects(checking, failures[scenario], scenario);
      if (["editor-pending", "conflict", "draft-pending"].includes(scenario)) {
        assert.equal(calls.includes("read-saved-note"), false, scenario);
      }
    }
  }
});

test("Search and Assistant reuse the recent column within each account and workspace", async () => {
  let account = "owner", project = null;
  const opened = [], focused = [], expanded = [], projectChoices = [];
  const assistant = { id: "research", key: "analysis", draft: "unsent", conversationID: "answer" };
  const state = {
    utilityInstances: [{ id: "first", key: "search" }, { id: "second", key: "search" }, assistant],
    utilities: {}
  };
  const anchor = {};
  const context = vm.createContext({
    isProAccount: () => true, detachedProjectWindow: false, workspaceProject: () => project,
    openWorkspaceContextMenu: (id, button) => projectChoices.push([id, button]), workspaceActionsButton: anchor,
    state, activeWorkspaceID: "one", activeAccount: () => ({ userID: account }),
    paneIDForUtilityInstance: item => item.id, whenWorkspacePaneReady: async () => true, CSS: { escape: value => value },
    track: { querySelector(selector) {
      const id = selector.match(/data-pane-id="([^"]+)"/)[1];
      return { querySelector: () => ({ focus: () => focused.push(id) }) };
    }},
    columnGroupForPane: id => id === "first" ? { collapsed: true } : null,
    setColumnGroupCollapsed: () => expanded.push("group"), paneIsCollapsed: id => id === "first",
    setPaneCollapsed: () => expanded.push("pane"), scrollPaneIntoView() {},
    openNewSearchColumn: async () => opened.push("search"), openNewResearchColumn: async () => opened.push("analysis")
  });
  vm.runInContext("const recentUtilityColumns = new Map();", context);
  load(context, "workspaceColumnsRequireProject", "notifyProjectRequiredForColumn", "rememberUtilityColumn", "focusRecentUtilityColumn");

  assert.equal(await context.focusRecentUtilityColumn("search"), false);
  assert.deepEqual(projectChoices, [["one", anchor]]);
  assert.deepEqual(focused, []);
  project = { id: "project" };
  await context.focusRecentUtilityColumn("search");
  assert.equal(focused.at(-1), "second");
  context.rememberUtilityColumn("first");
  await context.focusRecentUtilityColumn("search");
  assert.equal(focused.at(-1), "first");
  assert.deepEqual(expanded, ["group", "pane"]);

  await context.focusRecentUtilityColumn("analysis");
  assert.equal(focused.at(-1), assistant.id);
  assert.equal(assistant.draft, "unsent");
  assert.equal(assistant.conversationID, "answer");
  assert.deepEqual(opened, [], "Focusing an existing column never duplicates it");

  context.activeWorkspaceID = "two";
  await context.focusRecentUtilityColumn("search");
  assert.equal(focused.at(-1), "second");
  context.activeWorkspaceID = "one";
  account = "other";
  await context.focusRecentUtilityColumn("search");
  assert.equal(focused.at(-1), "second");

  state.utilityInstances = [];
  await context.focusRecentUtilityColumn("search");
  assert.deepEqual(opened, ["search"]);
});

test("New columns and saved layouts remain available from their menus", async () => {
  assert.match(actual("openColumnGroupMenu"), /New search column/);
  assert.match(actual("openColumnGroupMenu"), /New research column/);
  const binding = actual("bindImmediateUtilityControls");
  assert.match(binding, /focusRecentUtilityColumn\("search"\)/);
  assert.match(binding, /focusRecentUtilityColumn\("analysis"\)/);
  const html = await readFile(new URL("../public/index.html", import.meta.url), "utf8");
  assert.match(html, /class="workflow-layout-actions"/);
  assert.match(actual("openWorkspaceContextMenu"), /label: "Saved groups…", run: \(\) => openSavedColumnGroupsMenu/);
});

test("Restoring an old workspace drops the Evidence column and keeps its Readers", async () => {
  const html = await readFile(new URL("../public/index.html", import.meta.url), "utf8");
  assert.doesNotMatch(html, /id="(?:toggle-saved|saved-template)"/);
  const context = vm.createContext({ isProAccount: () => true });
  load(context, "retireEvidenceLayout", "focusUtility", "toggleUtilityPane");
  assert.equal(await context.focusUtility("saved"), false);
  assert.equal(await context.toggleUtilityPane("saved"), false);

  const evidence = "utility:saved:old";
  const readerID = "reader:source";
  const position = { blockID: "exact-block" };
  const reader = { id: "source", codeVersion: "2022", scrollPosition: position, sourceAnchorPaneID: evidence };
  const notes = [{ id: "note-with-citation" }];
  const restored = context.retireEvidenceLayout({
    readers: [reader], notebooks: notes,
    utilityInstances: [{ key: "saved", id: "old" }, { key: "search", id: "lookup" }],
    utilities: { saved: true, calculator: true },
    paneOrder: [evidence, readerID], paneWeights: { [evidence]: 300, [readerID]: 600 },
    pinnedPaneID: evidence, projectHostPaneID: evidence,
    columnGroups: [
      { id: "evidence-only", paneIDs: [evidence] },
      { id: "sources", paneIDs: [evidence, readerID], columns: { [readerID]: { kind: "reader", value: reader } } }
    ]
  });
  assert.deepEqual(Array.from(restored.paneOrder), [readerID]);
  assert.equal(restored.paneWeights[readerID], 600);
  assert.equal(restored.pinnedPaneID, "");
  assert.equal(restored.projectHostPaneID, "");
  assert.equal(restored.utilities.saved, false);
  assert.equal(restored.utilities.calculator, true);
  assert.deepEqual(Array.from(restored.utilityInstances, pane => pane.key), ["search"]);
  assert.equal(restored.readers[0].sourceAnchorPaneID, undefined);
  assert.equal(restored.readers[0].scrollPosition, position);
  assert.equal(restored.notebooks, notes);
  assert.deepEqual(Array.from(restored.columnGroups, group => group.id), ["sources"]);
  assert.equal(restored.columnGroups[0].columns[readerID].value.sourceAnchorPaneID, undefined);
});
