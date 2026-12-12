import { renderResearchSpendPanel } from "./research-spend.js";

const accountSessionKey = "permitext:webAccount:v1";
const consoleGate = document.querySelector("#console-gate");
const consoleContent = document.querySelector("#console-content");
const statusElement = document.querySelector("#status");
const researchNav = document.querySelector("#research-nav");
const caseNav = document.querySelector("#case-nav");
const archivePanel = document.querySelector("#review-workspace");
const tabButtons = [...consoleContent.querySelectorAll("button[data-tab]")];
const panels = Object.fromEntries([...document.querySelectorAll(".tab-panel")].map((panel) => [panel.id, panel]));
const caseTabs = new Set(["cases", "retrieval", "zoning"]);
const reviewTabs = new Set(["feedback", ...caseTabs, "runs"]);
const researchTabs = new Set([...reviewTabs, "spend"]);
let data = null;
let pendingEvaluations = null;
let selectedCaseID = "";
let caseQuery = "";
let caseStatus = "needs-review";
const queueViews = { retrieval: "needs-review", zoning: "needs-review" };
let activeTab = "lifetime-grants";
const renderedTabs = new Set();
const loadingTabs = new Set();
let refreshCaseQueue = null;
let selectedRetrievalCaseID = "";
let selectedZoningCaseID = "";
let selectedFeedbackStatus = "open";
let selectedFeedbackCategory = "all";
const expandedFeedback = new Set();
let lifetimeGrantData = { invitations: [], audit: [] };
let lifetimeGrantLookup = null;
let lifetimeGrantMessage = "";
let lifetimeGrantHistoryError = "";
let reviewView = "active";

const evaluationData = (view = reviewView) => internalRequest("/internal/evaluations/data", { reviewView: view });

function renderReviewWorkspace() {
  const archive = data?.reviewArchive;
  archivePanel.hidden = !archive?.enabled || !reviewTabs.has(activeTab);
  if (archivePanel.hidden) return;
  const details = element("details", { className: "secondary-details" });
  details.open = reviewView === "archive";
  details.append(element("summary", { text: details.open ? "Viewing archived reviews" : "Review archive" }));
  const counts = archive.archivedCounts;
  details.append(element("p", { className: "meta", text: `Archived ${formattedConsoleDate(archive.resetAt)} · ${counts.feedback} feedback reports · ${counts.researchCases + counts.retrievalCases + counts.zoningCases} cases · ${counts.reviews} reviews · ${counts.runs} runs` }));
  const actions = element("div", { className: "actions" }), status = element("p", { className: "meta" });
  status.setAttribute("role", "status");
  const toggle = element("button", { text: reviewView === "archive" ? "Return to current workspace" : "View archive" });
  const download = element("button", { text: "Download archive backup" });
  toggle.type = download.type = "button";
  toggle.addEventListener("click", async () => {
    toggle.disabled = download.disabled = true;
    try {
      const nextView = reviewView === "archive" ? "active" : "archive";
      const next = await evaluationData(nextView);
      data = next; reviewView = nextView;
      selectedCaseID = selectedRetrievalCaseID = selectedZoningCaseID = "";
      caseQuery = ""; caseStatus = reviewView === "archive" ? "all" : "needs-review";
      queueViews.retrieval = queueViews.zoning = reviewView === "archive" ? "all" : "needs-review";
      selectedFeedbackStatus = reviewView === "archive" ? "all" : "open";
      selectedFeedbackCategory = "all";
      reviewTabs.forEach(tab => renderedTabs.delete(tab));
      await renderActiveTab();
    } catch (error) { status.textContent = error.message; toggle.disabled = download.disabled = false; }
  });
  download.addEventListener("click", async () => {
    download.disabled = true; status.textContent = "Preparing archive backup…";
    try {
      const response = await internalResponse("/internal/evaluations/archive/export");
      const url = URL.createObjectURL(await response.blob()), link = element("a");
      link.href = url; link.download = `internal-review-archive-${archive.resetAt.slice(0, 10)}.json`; link.click();
      setTimeout(() => URL.revokeObjectURL(url), 1000); status.textContent = "Archive backup downloaded.";
    } catch (error) { status.textContent = error.message; }
    finally { download.disabled = false; }
  });
  actions.append(toggle, download);
  details.append(actions, status);
  archivePanel.replaceChildren(details);
}
let researchSpendReport = null;

function account() {
  try {
    const value = JSON.parse(localStorage.getItem(accountSessionKey) || "null");
    return value?.userID && value?.sessionToken ? value : null;
  } catch {
    return null;
  }
}

async function internalResponse(path, values = {}) {
  const current = account();
  if (!current) throw new Error("Sign in to Per Codes in this browser before opening the owner console.");
  const response = await fetch(path, {
    method: "POST",
    headers: { "content-type": "application/json", authorization: `Bearer ${current.sessionToken}` },
    body: JSON.stringify({ auth: { accountUserID: current.userID }, ...values })
  });
  if (!response.ok) {
    const payload = await response.json().catch(() => ({}));
    throw new Error(payload.error || `Request failed (${response.status}).`);
  }
  const latest = account();
  if (latest?.userID !== current.userID || latest?.sessionToken !== current.sessionToken) {
    throw new Error("Your account changed. Reload the owner console.");
  }
  return response;
}

async function internalRequest(path, values = {}) {
  return (await internalResponse(path, values)).json();
}

function element(name, options = {}) {
  const node = document.createElement(name);
  if (options.className) node.className = options.className;
  if (options.text !== undefined) node.textContent = options.text;
  return node;
}

function appendList(parent, title, items) {
  parent.append(element("h3", { text: title }));
  const list = element("ul");
  (items || []).forEach((item) => list.append(element("li", { text: item })));
  if (!items?.length) list.append(element("li", { text: "None" }));
  parent.append(list);
}

async function saveFeedbackTriage(feedback, triageStatus, reviewer, notes, formStatus) {
  formStatus.textContent = "Saving triage decision…";
  try {
    await internalRequest("/internal/evaluations/feedback/triage", {
      feedbackID: feedback.id,
      triageStatus,
      reviewer,
      notes
    });
    formStatus.textContent = "Triage decision saved.";
    await refreshEvaluations();
    renderFeedback();
  } catch (error) {
    formStatus.textContent = error.message;
  }
}

async function saveReview(values, formStatus) {
  formStatus.textContent = "Saving review…";
  try {
    await internalRequest("/internal/evaluations/review", values);
    formStatus.textContent = "Review saved.";
    await refreshEvaluations();
  } catch (error) {
    formStatus.textContent = error.message;
  }
}

function reviewForm(testCase, options = {}) {
  if (reviewView === "archive") return element("p", { className: "meta", text: "Archived review material is read-only." });
  const form = element("section", { className: "review-form" });
  const reviewKind = options.runID ? "run" : options.reviewKind || "case";
  form.append(element("h3", {
    text: options.runID ? "Human answer review (one case)" : "Knowledgeable-human case decision"
  }));
  const reviewer = element("input");
  reviewer.placeholder = "Reviewer";
  reviewer.value = testCase.reviewer || "Per Codes owner";
  const notes = element("textarea");
  notes.rows = 3;
  notes.placeholder = "Reviewer notes";
  const overrides = {};
  if (options.metrics) {
    Object.entries(options.metrics).forEach(([dimension, metric]) => {
      const row = element("label", { className: "metric" });
      row.append(element("span", { text: `${dimension}: ${metric.rationale}` }));
      const input = element("input");
      input.type = "number";
      input.min = "0";
      input.max = "4";
      input.step = ".01";
      input.placeholder = String(metric.score);
      input.addEventListener("input", () => {
        if (input.value === "") delete overrides[dimension];
        else overrides[dimension] = Number(input.value);
      });
      row.append(input);
      form.append(row);
    });
  }
  const actions = element("div", { className: "actions" });
  const result = element("p", { className: "meta" });
  const decisions = options.runID
    ? [
        ["approved", "Approve this answer", ""],
        ["rejected", "Reject this answer", "reject"]
      ]
    : [
        ["approved", "Approve case", ""],
        ["revise", "Send for revision", "revise"],
        ["rejected", "Reject case", "reject"]
      ];
  decisions.forEach(([decision, label, className]) => {
    const button = element("button", { text: label, className });
    button.type = "button";
    if (decision === "approved" && options.approvalDisabled) {
      button.disabled = true;
      button.title = options.approvalDisabledReason || "Approval prerequisites are incomplete.";
    }
    button.addEventListener("click", () => saveReview({
      kind: reviewKind,
      caseID: testCase.id,
      runID: options.runID || "",
      decision,
      reviewer: reviewer.value,
      notes: notes.value,
      scoreOverrides: overrides
    }, result));
    actions.append(button);
  });
  form.prepend(reviewer, notes);
  if (!options.runID) {
    form.append(element("p", {
      className: "meta",
      text: "Approve, revise, and reject are explicit local-only decisions. No automatic score or generated answer can choose one."
    }));
  }
  form.append(actions, result);
  return form;
}

function latestReview(kind, caseID, runID = null) {
  return [...(data.reviews || [])].reverse().find((review) =>
    review.kind === kind && review.caseID === caseID && (kind !== "run" || review.runID === runID)
  );
}

function appendPreviousReview(parent, review) {
  if (!review) return;
  const card = element("aside", { className: "evidence previous-review" });
  card.append(element("strong", { text: `Latest human decision: ${review.decision}` }));
  card.append(element("p", { className: "meta", text: `${review.reviewer} · ${review.reviewedAt}` }));
  if (review.notes) card.append(element("p", { text: review.notes }));
  if (Object.keys(review.scoreOverrides || {}).length) {
    card.append(element("p", { className: "meta", text: `Overrides: ${JSON.stringify(review.scoreOverrides)}` }));
  }
  parent.append(card);
}

function formatCaseTime(value) {
  if (!value || !Number.isFinite(Date.parse(value))) return "Not recorded";
  return new Intl.DateTimeFormat("en-US", {
    timeZone: "America/New_York", month: "short", day: "numeric", year: "numeric",
    hour: "numeric", minute: "2-digit", timeZoneName: "short"
  }).format(new Date(value));
}

function caseDates(testCase) {
  const submittedAt = testCase.submittedAt || testCase.createdAt;
  const recordedAt = data.caseTimeline?.[testCase.id]?.firstRecordedAt;
  const review = latestReview("case", testCase.id);
  return {
    label: submittedAt ? "Submitted" : recordedAt ? "First recorded" : "Submitted",
    timestamp: submittedAt || recordedAt,
    reviewedAt: review?.reviewedAt || testCase.reviewedAt,
    provenance: !submittedAt && recordedAt ? "First appearance in Git history; the original submission time was not recorded." : ""
  };
}

function caseDetail(testCase, options = {}) {
  const reviewKind = options.reviewKind || "case";
  const detail = element("article", { className: "card" });
  const body = element("div", { className: "case-content" });
  body.append(element("h2", { text: testCase.title }));
  const meta = element("p", { className: "meta", text: `${testCase.id} · ${testCase.codeEdition} · ${testCase.difficulty} · ${testCase.sourceType}` });
  body.append(meta);
  const dates = caseDates(testCase);
  const timeline = element("div", { className: "case-timeline" });
  timeline.append(element("p", { text: `${dates.label}: ${formatCaseTime(dates.timestamp)}` }),
    element("p", { text: `Last reviewed: ${formatCaseTime(dates.reviewedAt)}` }));
  if (dates.provenance) timeline.append(element("p", { className: "meta", text: dates.provenance }));
  body.append(timeline);
  body.append(element("p", { className: "meta", text: `${testCase.jurisdiction || "Jurisdiction unavailable"} · ${testCase.sourceReference || "Source reference unavailable"}` }));
  testCase.topics.forEach((topic) => body.append(element("span", { className: "badge", text: topic })));
  body.append(
    element("h3", { text: "Project context" }),
    element("div", { className: "evidence", text: Object.entries(testCase.projectContext || {}).map(([key, value]) => `${key}: ${Array.isArray(value) ? value.join(", ") : typeof value === "object" ? JSON.stringify(value) : value}`).join("\n") })
  );
  body.append(element("h3", { text: "Question" }), element("p", { text: testCase.question }));
  body.append(element("h3", { text: "Selected evidence" }));
  testCase.selectedEvidence.forEach((source) => {
    body.append(element("strong", { text: `${source.reference} · canonical section ${source.sectionID || "legacy result"}` }));
    source.exactPassages.forEach((passage) => body.append(element("div", { className: "evidence", text: passage })));
  });
  const expectedLevel = testCase.expectedUncertainty?.level || testCase.expectedCertainty || "unspecified";
  const expectedDescription = testCase.expectedUncertainty?.description || "";
  body.append(element("h3", { text: `Expected conclusion (${expectedLevel})` }), element("p", { text: testCase.expectedConclusion }));
  if (expectedDescription) body.append(element("p", { className: "meta", text: expectedDescription }));
  appendList(body, "Required citations", testCase.requiredCitations);
  appendList(body, "Required concepts", testCase.requiredConcepts);
  appendList(body, "Missing facts", testCase.missingFacts);
  appendList(body, "Forbidden claims", testCase.forbiddenClaims);
  if (testCase.notes) body.append(element("h3", { text: "Case notes" }), element("p", { text: testCase.notes }));
  appendPreviousReview(body, latestReview(reviewKind, testCase.id));
  detail.append(body, reviewForm(testCase, { reviewKind }));
  return detail;
}

function renderCases() {
  if (!data.dataset.cases.length) {
    panels.cases.replaceChildren(element("p", { className: "meta", text: "No research test cases here." }));
    return;
  }
  const previousListScroll = panels.cases.querySelector(".case-results")?.scrollTop || 0;
  const wrapper = element("div", { className: "split case-workspace" });
  const list = element("aside", { className: "card case-sidebar" });
  const detail = element("section", { className: "case-detail" });
  const controls = element("div", { className: "case-controls" });
  controls.append(element("h2", { text: "Research cases" }));
  const search = element("input");
  search.type = "search";
  search.placeholder = "Search title, question, or topic";
  search.setAttribute("aria-label", "Search research cases");
  search.value = caseQuery;
  const status = element("select");
  status.setAttribute("aria-label", "Case status");
  for (const [value, label] of [["needs-review", "Needs review"], ["approved", "Approved library"], ["all", "All statuses"], ["draft", "Draft"], ["revise", "Needs revision"], ["rejected", "Rejected"]]) {
    const option = element("option", { text: label }); option.value = value; status.append(option);
  }
  status.value = caseStatus;
  const count = element("p", { className: "meta" });
  count.setAttribute("aria-live", "polite");
  const results = element("div", { className: "list case-results" });
  selectedCaseID ||= data.dataset.cases.find(item => caseStatus === "all" || (caseStatus === "needs-review" ? !["approved", "rejected"].includes(item.status) : item.status === caseStatus))?.id || "";
  const drawResults = () => {
    const scrollTop = results.scrollTop;
    const query = caseQuery.trim().toLowerCase();
    const cases = data.dataset.cases.filter(item => (caseStatus === "all" || (caseStatus === "needs-review" ? !["approved", "rejected"].includes(item.status) : item.status === caseStatus)) &&
      [item.title, item.question, ...(item.topics || [])].join(" ").toLowerCase().includes(query));
    count.textContent = `${cases.length} of ${data.dataset.cases.length} cases`;
    results.replaceChildren();
    for (const testCase of cases) {
      const button = element("button");
      button.setAttribute("aria-pressed", String(testCase.id === selectedCaseID));
      button.append(element("strong", { text: testCase.title }), element("span", { className: `badge ${testCase.status}`, text: testCase.status === "revise" ? "Needs revision" : testCase.status }));
      const dates = caseDates(testCase);
      const dateLine = element("span", { className: "case-date", text: `${dates.label}: ${formatCaseTime(dates.timestamp)}` });
      dateLine.title = dates.provenance || `${dates.label} in New York time`;
      button.append(dateLine);
      button.addEventListener("click", () => {
        selectedCaseID = testCase.id;
        detail.replaceChildren(caseDetail(testCase));
        detail.scrollTop = 0;
        drawResults();
      });
      results.append(button);
    }
    results.scrollTop = scrollTop;
    if (!cases.length) results.append(element("p", { className: "meta", text: "No matching cases. Try another search or status." }));
  };
  refreshCaseQueue = drawResults;
  search.addEventListener("input", () => { caseQuery = search.value; drawResults(); });
  status.addEventListener("change", () => { caseStatus = status.value; selectedCaseID = ""; renderCases(); });
  controls.append(search, status, count);
  drawResults();
  const selected = data.dataset.cases.find(item => item.id === selectedCaseID);
  if (selected) detail.append(caseDetail(selected));
  list.append(controls, results);
  wrapper.append(list, detail);
  panels.cases.replaceChildren(wrapper);
  results.scrollTop = previousListScroll;
}

function queueCases(cases) {
  const view = queueViews[activeTab] || "needs-review";
  return cases.filter(item => view === "all" || (view === "approved" ? item.status === "approved" : !["approved", "rejected"].includes(item.status)));
}

function reviewQueueList(cases, selectedID, onSelect) {
  const list = element("aside", { className: "card list" });
  const view = element("select");
  view.setAttribute("aria-label", "Case library view");
  for (const [value, label] of [["needs-review", "Needs review"], ["approved", "Approved library"], ["all", "All cases"]]) {
    const option = element("option", { text: label }); option.value = value; view.append(option);
  }
  view.value = queueViews[activeTab] || "needs-review";
  view.addEventListener("change", () => { queueViews[activeTab] = view.value; onSelect(queueCases(cases)[0]?.id || ""); });
  list.append(view);
  const visible = queueCases(cases);
  visible.forEach(testCase => {
    const button = element("button");
    button.setAttribute("aria-pressed", String(testCase.id === selectedID));
    button.append(element("strong", { text: testCase.title || testCase.id }), element("div", { className: `badge ${testCase.status}`, text: testCase.status }));
    button.addEventListener("click", () => onSelect(testCase.id)); list.append(button);
  });
  if (!visible.length) list.append(element("p", { className: "meta", text: "No cases in this view. Approved cases remain in the Approved library." }));
  return list;
}

function retrievalCaseDetail(retrievalCase) {
  const researchCase = data.dataset.cases.find(
    (testCase) => testCase.id === retrievalCase.sourceResearchCaseID
  );
  const detail = element("article", { className: "card" });
  detail.append(
    element("h2", { text: retrievalCase.id }),
    element("p", {
      className: "meta",
      text: `${retrievalCase.status} · ${retrievalCase.expectedBehavior} · depth ${retrievalCase.evaluationDepth}`
    })
  );
  retrievalCase.scenarioCategories.forEach((category) =>
    detail.append(element("span", { className: "badge", text: category }))
  );
  detail.append(
    element("h3", { text: "Project question" }),
    element("p", { text: researchCase?.question || "Referenced Research case is unavailable." }),
    element("h3", { text: "Review intent" }),
    element("p", { text: retrievalCase.notes })
  );
  if (researchCase) {
    detail.append(element("h3", { text: "Proposed expected evidence" }));
    researchCase.selectedEvidence.forEach((source) => {
      detail.append(element("strong", { text: `${source.reference} · canonical section ${source.sectionID}` }));
      source.exactPassages.forEach((passage) =>
        detail.append(element("div", { className: "evidence", text: passage }))
      );
    });
    if (researchCase.status !== "approved") {
      detail.append(element("p", {
        className: "meta",
        text: "Approval is locked until the linked Research evidence case is approved."
      }));
    }
  }
  appendPreviousReview(detail, latestReview("retrieval-case", retrievalCase.id));
  detail.append(reviewForm(retrievalCase, {
    reviewKind: "retrieval-case",
    approvalDisabled: researchCase?.status !== "approved",
    approvalDisabledReason: "Approve the linked Research evidence case first."
  }));
  return detail;
}

function renderRetrievalCases() {
  const cases = data.retrievalDataset.cases;
  if (!cases.length) {
    panels.retrieval.replaceChildren(element("p", { className: "meta", text: "No retrieval test cases here." }));
    return;
  }
  selectedRetrievalCaseID ||= queueCases(cases)[0]?.id || "";
  const wrapper = element("div", { className: "split" });
  wrapper.append(
    reviewQueueList(cases, selectedRetrievalCaseID, (caseID) => {
      selectedRetrievalCaseID = caseID;
      renderRetrievalCases();
    })
  );
  const detail = element("section");
  const selected = queueCases(cases).find((testCase) => testCase.id === selectedRetrievalCaseID);
  if (selected) detail.append(retrievalCaseDetail(selected));
  wrapper.append(detail);
  panels.retrieval.replaceChildren(wrapper);
}

function zoningCaseDetail(testCase) {
  const detail = element("article", { className: "card" });
  detail.append(
    element("h2", { text: testCase.id }),
    element("p", {
      className: "meta",
      text: `${testCase.status} · ${testCase.category} · ${data.zoningDataset.codeVersion}`
    }),
    element("p", {
      className: "meta",
      text: "Reviewing or approving a case does not enable Zoning in public AI Research."
    }),
    element("h3", { text: "Question" }),
    element("p", { text: testCase.question }),
    element("h3", { text: "Selected official evidence" })
  );
  (testCase.selectedEvidence || []).forEach((source) => {
    const evidence = element("div", { className: "evidence" });
    const sourceLink = element("a", { text: `${source.reference} — ${source.title}` });
    sourceLink.href = source.sourceURL;
    sourceLink.target = "_blank";
    sourceLink.rel = "noreferrer";
    evidence.append(
      sourceLink,
      element("p", {
        className: "meta",
        text: `${source.version || "Version unavailable"} · last amended ${source.lastAmended || "not stated"} · section ${source.sectionID}`
      }),
      element("p", { text: source.previewText })
    );
    detail.append(evidence);
  });
  appendList(detail, "Required concepts", testCase.requiredConcepts);
  appendList(detail, "Forbidden claims", testCase.forbiddenClaims);
  appendPreviousReview(detail, latestReview("zoning-case", testCase.id));
  detail.append(reviewForm(testCase, { reviewKind: "zoning-case" }));
  return detail;
}

function renderZoningCases() {
  const cases = data.zoningReviewCases;
  if (!cases.length) {
    panels.zoning.replaceChildren(element("p", { className: "meta", text: "No zoning test cases here." }));
    return;
  }
  selectedZoningCaseID ||= queueCases(cases)[0]?.id || "";
  const wrapper = element("div", { className: "split" });
  wrapper.append(
    reviewQueueList(cases, selectedZoningCaseID, (caseID) => {
      selectedZoningCaseID = caseID;
      renderZoningCases();
    })
  );
  const detail = element("section");
  const selected = queueCases(cases).find((testCase) => testCase.id === selectedZoningCaseID);
  if (selected) detail.append(zoningCaseDetail(selected));
  wrapper.append(detail);
  panels.zoning.replaceChildren(wrapper);
}

function runLabel(run) {
  return `${run.createdAt || "Unknown date"} · ${run.configuration?.answerModel || "model"} · ${run.configuration?.promptVersion || "prompt"}`;
}

function appendRunReviewStatus(parent, run) {
  const runID = run?.configuration?.runID;
  const status = data.runReviewStatuses?.[runID];
  if (!status) return;
  const card = element("aside", { className: "evidence" });
  card.append(element("strong", { text: `Human baseline status: ${status.status}` }));
  card.append(element("p", {
    className: "meta",
    text: `${status.approvedCaseIDs.length}/${status.caseIDs.length} case answers approved`
  }));
  if (status.rejectedCaseIDs.length) {
    card.append(element("p", { className: "fail", text: `Rejected: ${status.rejectedCaseIDs.join(", ")}` }));
  }
  if (status.unreviewedCaseIDs.length) {
    card.append(element("p", { text: `Unreviewed: ${status.unreviewedCaseIDs.join(", ")}` }));
  }
  if (status.eligibilityErrors.length) {
    card.append(element("p", {
      className: "fail",
      text: `Not baseline-eligible: ${status.eligibilityErrors.join(" ")}`
    }));
  }
  parent.append(card);
}

function answerText(result) {
  const answer = result?.answer;
  return answer ? [
    answer.answerText || [answer.conclusion, answer.explanation].filter(Boolean).join("\n\n"),
    ...(answer.supportedPoints || []).map((point, index) =>
      `${index + 1}. ${point.heading}: ${point.explanation}`
    ),
    ...(answer.assumptions || []).map((item) => `Assumption: ${item}`),
    ...(answer.missingFacts || []).map((item) => `Missing fact: ${item}`),
    ...(answer.evidenceLimitations || []).map((item) => `Evidence limitation: ${item}`),
    ...(answer.additionalEvidenceNeeded || []).map((item) => `Additional evidence: ${item}`)
  ].join("\n\n") : "No result for this case.";
}

function runResultCard(run, caseID) {
  const result = run?.results?.find((item) => item.testCase.id === caseID);
  const card = element("article", { className: "card" });
  card.append(element("h2", { text: run ? runLabel(run) : "No run selected" }));
  if (!result) return card;
  if (result.error) {
    card.append(element("p", { className: "fail", text: `ERROR · ${result.error.message}` }));
    return card;
  }
  card.append(element("p", { className: result.scoring.passed ? "pass" : "fail", text: `${result.scoring.passed ? "PASS" : "FAIL"} · ${result.scoring.overallScore}/4` }));
  if (result.scoring.criticalFailures?.length) {
    card.append(element("p", { className: "fail", text: `Critical: ${result.scoring.criticalFailures.join(", ")}` }));
  }
  appendRunReviewStatus(card, run);
  card.append(element("h3", { text: "Run configuration" }));
  card.append(element("div", {
    className: "evidence",
    text: [
      `Run: ${run.configuration?.runID || "unknown"}`,
      `Requested model: ${run.configuration?.answerModel || "unknown"}`,
      `Returned model: ${result.answer?.model || "unknown"}`,
      `Prompt: ${run.configuration?.promptVersion || "unknown"}`,
      `Evidence: ${run.configuration?.evidenceVersion || "unknown"}`,
      `Retrieval: ${run.configuration?.retrievalVersion || "unknown"}`,
      `Commit: ${run.configuration?.gitCommit || "unknown"}`
    ].join("\n")
  }));
  card.append(element("h3", { text: "Generated answer" }), element("div", { className: "answer", text: answerText(result) }));
  appendList(card, "Returned citations", (result.answer?.citations || []).map((citation) =>
    `${citation.codePrefix} ${citation.sectionNumber} [${citation.sectionID}]: ${citation.relevance}`
  ));
  card.append(element("h3", { text: "Quality scores" }));
  Object.entries(result.scoring.metrics).forEach(([name, metric]) => card.append(element("p", { className: "meta", text: `${name}: ${metric.score}/4 — ${metric.rationale}` })));
  if (result.scoring.deterministic) {
    card.append(element("h3", { text: "Deterministic validation" }));
    card.append(element("div", {
      className: "evidence",
      text: JSON.stringify({
        structuralValidity: result.scoring.deterministic.structuralValidity,
        citationValidation: result.scoring.deterministic.citationValidation,
        operational: result.scoring.deterministic.operational
      }, null, 2)
    }));
  } else {
    card.append(element("p", {
      className: "meta",
      text: `Legacy operational data: ${result.answerTimeMilliseconds || "—"} ms; ${result.answer?.usage?.inputTokens || 0} input tokens; ${result.answer?.usage?.outputTokens || 0} output tokens; estimated answer cost ${result.answer?.estimatedCost?.estimatedUSD ?? result.answer?.estimatedCostUSD ?? "unavailable"}.`
    }));
  }
  if (result.scoring.semantic) {
    card.append(element("h3", { text: "Semantic grader detail" }));
    Object.entries(result.scoring.semantic.metrics || {}).forEach(([name, metric]) => {
      card.append(element("div", {
        className: "evidence",
        text: `${name}: ${metric.score}/4\n${metric.rationale}\nConfidence: ${metric.confidence}; type: ${metric.judgmentType}${metric.failureExcerpt ? `\nFailure excerpt: ${metric.failureExcerpt}` : ""}`
      }));
    });
    [
      ["Required concepts", result.scoring.semantic.rubricChecks?.requiredConcepts],
      ["Forbidden claims", result.scoring.semantic.rubricChecks?.forbiddenClaims],
      ["Missing facts", result.scoring.semantic.rubricChecks?.missingFacts]
    ].forEach(([title, items]) => {
      appendList(card, title, (items || []).map((item) =>
        `${item.id}: ${item.rationale} (${item.confidence}, ${item.judgmentType})${item.failureExcerpt ? ` — ${item.failureExcerpt}` : ""}`
      ));
    });
  }
  appendPreviousReview(card, latestReview("run", caseID, run.configuration.runID));
  card.append(reviewForm(result.testCase, { runID: run.configuration.runID, metrics: result.scoring.metrics }));
  return card;
}

function renderRuns() {
  const section = element("section");
  section.append(element("h2", { text: "Evaluation results" }));
  if (!data.runs.length) {
    section.append(element("p", { className: "meta", text: "No evaluation runs here." }));
    panels.runs.replaceChildren(section);
    return;
  }
  const controls = element("div", { className: "compare-controls" });
  const left = element("select");
  const right = element("select");
  data.runs.forEach((run, index) => {
    [left, right].forEach((select) => {
      const option = element("option", { text: runLabel(run) });
      option.value = String(index);
      select.append(option);
    });
  });
  right.value = String(Math.min(1, data.runs.length - 1));
  const caseSelect = element("select");
  data.dataset.cases.filter((item) => item.status === "approved").forEach((testCase) => {
    const option = element("option", { text: testCase.title });
    option.value = testCase.id;
    caseSelect.append(option);
  });
  const grid = element("div", { className: "compare-grid" });
  const redraw = () => grid.replaceChildren(
    runResultCard(data.runs[Number(left.value)], caseSelect.value),
    runResultCard(data.runs[Number(right.value)], caseSelect.value)
  );
  [left, right, caseSelect].forEach((control) => control.addEventListener("change", redraw));
  for (const [name, control] of [["First run", left], ["Second run", right], ["Test case", caseSelect]]) {
    const label = element("label", { className: "control-label" });
    label.append(element("span", { text: name }), control);
    controls.append(label);
  }
  section.append(controls, grid);
  panels.runs.replaceChildren(section);
  redraw();
}

function feedbackStatusLabel(status) {
  return {
    new: "New",
    reviewing: "Reviewing",
    evaluation_candidate: "Evaluation candidate",
    resolved: "Resolved",
    dismissed: "Dismissed"
  }[status] || "New";
}

function renderFeedbackItem(feedback) {
  const entry = element("details", { className: "feedback-item card" });
  const summary = element("summary");
  const triageStatus = feedback.triageStatus || "new";
  summary.append(
    element("strong", { className: "feedback-summary-title", text: feedback.question || "Question unavailable" }),
    element("span", { className: `badge ${triageStatus}`, text: feedbackStatusLabel(triageStatus) })
  );
  const item = element("div", { className: "feedback-detail" });
  entry.append(summary, item);
  entry.open = expandedFeedback.has(feedback.id);
  entry.addEventListener("toggle", () => {
    if (entry.open) expandedFeedback.add(feedback.id);
    else expandedFeedback.delete(feedback.id);
  });
  item.append(
    element("span", { className: "badge", text: feedback.category.replaceAll("_", " ") }),
    element("p", {
      className: "meta",
      text: [
        formattedConsoleDate(feedback.updatedAt || feedback.createdAt),
        feedback.model || "Unknown model",
        feedback.promptVersion || "Unknown prompt",
        feedback.evidenceVersion || "Unknown evidence version"
      ].join(" · ")
    })
  );
  if (feedback.professionalRole) {
    item.append(element("p", { className: "meta", text: `Self-described role: ${feedback.professionalRole.replaceAll("_", " ")}` }));
  }
  item.append(
    element("h3", { text: "User feedback" }),
    element("p", { text: feedback.userComment || "No written comment." })
  );
  if (feedback.supportingReference) {
    item.append(
      element("h3", { text: "Source supplied by the user" }),
      element("p", { text: feedback.supportingReference })
    );
  }
  item.append(
    element("h3", { text: "Original answer" }),
    element("div", { className: "answer evidence", text: feedback.answer?.answerText || [
      feedback.answer?.conclusion,
      ...(feedback.answer?.supportedPoints || []).map((point, index) =>
        `${index + 1}. ${point.heading}: ${point.explanation}`
      ),
      feedback.answer?.explanation
    ].filter(Boolean).join("\n\n") || "Answer unavailable." })
  );
  item.append(element("p", { className: "meta", text: `Usefulness: ${feedback.usefulness?.replaceAll("_", " ") || "Not rated"} · Outside checking: ${feedback.outsideChecking || "Not rated"}` }));
  if (feedback.operation) item.append(element("p", { className: "meta", text: `Response: ${(feedback.operation.durationMilliseconds / 1000).toFixed(1)} seconds · Estimated API cost: ${feedback.operation.estimatedCostUSD == null ? "Unavailable" : `$${feedback.operation.estimatedCostUSD.toFixed(6)}`}` }));
  appendList(
    item,
    "Returned citations",
    (feedback.citations || []).map((citation) =>
      `${citation.sectionID || "Unknown section"} · ${(citation.sourceIDs || []).join(", ") || "No source IDs"} · ${citation.relevance || "No relevance statement"}`
    )
  );
  appendList(
    item,
    "Selected evidence identifiers",
    (feedback.selectedEvidence || []).map((source) =>
      `${source.codePrefix || "Code"} ${source.sectionNumber || source.sectionID || "Unknown"} · section ${source.sectionID || "unknown"} · source ${source.sourceID || "unknown"}`
    )
  );
  if (feedback.triageNotes) {
    item.append(
      element("h3", { text: "Latest triage note" }),
      element("p", { text: feedback.triageNotes }),
      element("p", { className: "meta", text: `${feedback.triagedBy || "Unknown reviewer"} · ${feedback.triagedAt || "Unknown date"}` })
    );
  }
  if (reviewView === "archive") {
    item.append(element("p", { className: "meta", text: "Archived feedback is read-only." }));
    return entry;
  }
  const form = element("section", { className: "review-form" });
  form.append(element("h3", { text: "Review feedback" }));
  const reviewer = element("input");
  reviewer.placeholder = "Reviewer";
  reviewer.setAttribute("aria-label", "Reviewer");
  reviewer.value = feedback.triagedBy || "Per Codes owner";
  const notes = element("textarea");
  notes.rows = 3;
  notes.placeholder = "Review notes";
  notes.setAttribute("aria-label", "Review notes");
  notes.value = feedback.triageNotes || "";
  const actions = element("div", { className: "actions" });
  [
    ["reviewing", "Start review", ""],
    ["evaluation_candidate", "Queue for testing", ""],
    ["resolved", "Mark resolved", ""],
    ["dismissed", "Dismiss", "reject"],
    ["new", "Return to new", "reject"]
  ].forEach(([status, label, className]) => {
    const button = element("button", { text: label, className });
    button.type = "button";
    button.addEventListener("click", () =>
      saveFeedbackTriage(feedback, status, reviewer.value, notes.value, formStatus)
    );
    actions.append(button);
  });
  const formStatus = element("p", { className: "meta" });
  form.append(reviewer, notes, actions, formStatus);
  item.append(form);
  item.append(feedbackCaseForm(feedback));
  return entry;
}

function feedbackCaseForm(feedback) {
  const panel = element("details", { className: "feedback-case" });
  const saved = feedback.regressionCase;
  panel.append(element("summary", { text: saved ? `Regression case · ${saved.status} · revision ${saved.revision}` : "Create a regression case" }));
  if (feedback.sourceRecordsError) {
    panel.append(element("p", { className: "status is-error",
      text: `${feedback.sourceRecordsError} Case editing is unavailable for this report.` }));
    if (!saved) return panel;
  }
  panel.append(element("p", { className: "meta", text: "Write the expected answer after checking its sources. Edit the question and facts to remove identifying details before export. Saving a draft does not approve it or change Research." }));
  const fields = {};
  const field = (key, label, value, rows = 3) => {
    const wrapper = element("label", { text: label });
    const input = element("textarea"); input.rows = rows; input.value = value || ""; input.setAttribute("aria-label", label);
    fields[key] = input; wrapper.append(input); panel.append(wrapper); return input;
  };
  field("question", "Regression question", saved?.question || feedback.question);
  field("facts", "Facts and assumptions for this test", saved?.facts || "");
  const capturedContext = element("details"); capturedContext.append(element("summary", { text: "Captured research context" }), element("pre", { text: JSON.stringify(feedback.contextSnapshot || {}, null, 2) })); panel.append(capturedContext);
  field("expectedAnswer", "Expected answer", saved?.expectedAnswer, 5);
  field("requiredConcepts", "Required points (one per line)", saved?.requiredConcepts?.join("\n"));
  field("forbiddenClaims", "Claims the answer must not make (one per line)", saved?.forbiddenClaims?.join("\n"));
  const selected = [];
  panel.append(element("h3", { text: "Evidence supporting the expected answer" }));
  const sources = saved?.sources || feedback.sourceRecords || [];
  for (const source of sources) {
    const row = element("details"); const summary = element("summary"); const label = element("label", { className: "feedback-source-choice" });
    const checkbox = element("input"); checkbox.type = "checkbox"; checkbox.checked = saved?.requiredSourceKeys?.includes(source.key) || false;
    checkbox.setAttribute("aria-label", `Require ${source.reference}`); selected.push({ key: source.key, checkbox });
    label.append(checkbox, document.createTextNode(` ${source.reference} · ${source.codeEdition || source.sourceVersion || "Recorded source"}`));
    summary.append(label); row.append(summary, element("pre", { className: "evidence", text: source.text }));
    if (source.snapshotOrigin) row.append(element("p", { className: "meta", text: source.snapshotOrigin }));
    if (source.url) { const link = element("a", { text: "Open source" }); try { const url = new URL(source.url); if (url.protocol === "https:") { link.href = url.href; link.target = "_blank"; link.rel = "noopener noreferrer"; row.append(link); } } catch {} }
    panel.append(row);
  }
  const extra = element("details"); extra.append(element("summary", { text: "Add a missing official source" }), element("p", { className: "meta", text: "Enter an exact excerpt you checked. Save the draft, then select that source above. Added excerpts are labeled as reviewer-supplied." }));
  const extraFields = {};
  for (const [key, label] of [["reference", "Source reference"], ["url", "Official source URL"], ["codeEdition", "Source edition or date"], ["text", "Exact source passage"]]) {
    const wrapper = element("label", { text: label }), input = element(key === "text" ? "textarea" : "input");
    input.setAttribute("aria-label", label); extraFields[key] = input; wrapper.append(input); extra.append(wrapper);
  }
  panel.append(extra);
  const reviewer = field("reviewer", "Case reviewer", saved?.reviewer || feedback.triagedBy || "", 1);
  const notes = field("notes", "Source review or comparison notes", saved?.reviewNotes || "");
  const status = element("p", { className: "meta" }); status.setAttribute("role", "status");
  const actions = element("div", { className: "actions" });
  const perform = async (action, extraValues = {}) => {
    status.textContent = "Saving…";
    panel.querySelectorAll("button").forEach(button => button.disabled = true);
    try {
      const additionalSources = [...(saved?.additionalSources || [])];
      if (action === "save" && Object.values(extraFields).some(input => input.value.trim())) additionalSources.push(Object.fromEntries(Object.entries(extraFields).map(([key, input]) => [key, input.value])));
      await internalRequest("/internal/evaluations/feedback/case", { feedbackID: feedback.id, action,
        revision: saved?.revision || 0, reviewer: reviewer.value, notes: notes.value,
        case: { question: fields.question.value, facts: fields.facts.value, expectedAnswer: fields.expectedAnswer.value,
          requiredConcepts: fields.requiredConcepts.value, forbiddenClaims: fields.forbiddenClaims.value,
          requiredSourceKeys: selected.filter(item => item.checkbox.checked).map(item => item.key), additionalSources }, ...extraValues });
      await refreshEvaluations();
      if (activeTab === "feedback") renderFeedback();
    } catch (error) { status.textContent = error.message; panel.querySelectorAll("button").forEach(button => button.disabled = false); }
  };
  if (!feedback.sourceRecordsError) {
    for (const [action, label] of [["save", "Save draft"], ["approve", "Approve saved revision"], ["reject", "Reject saved revision"]]) {
      const button = element("button", { text: label }); button.disabled = action !== "save" && !saved;
      button.addEventListener("click", () => perform(action)); actions.append(button);
    }
    panel.append(element("p", { className: "meta", text: "Approval applies to the saved revision. Save any edits first. A knowledgeable reviewer must check the expected answer against every selected source." }), actions);
  }
  panel.append(status);
  if (saved?.status === "approved") {
    const compare = element("select"); compare.setAttribute("aria-label", "Reported answer to compare");
    for (const target of data.feedbackRecords || []) { const option = element("option", { text: `${target.question} · ${target.createdAt}` }); option.value = target.id; compare.append(option); }
    panel.append(element("h3", { text: "Record a regression comparison" }), element("p", { className: "meta", text: "Choose a reported answer, compare its question and facts with this reference, and record a human pass or fail in the notes above. No API test is started." }), compare);
    const comparisonPreview = element("details");
    comparisonPreview.append(element("summary", { text: "Answer and context being compared" }));
    const comparisonBody = element("pre"); comparisonPreview.append(comparisonBody); panel.append(comparisonPreview);
    const showComparison = () => {
      const target = (data.feedbackRecords || []).find(item => item.id === compare.value);
      comparisonBody.textContent = JSON.stringify({ question: target?.question, answer: target?.answer, context: target?.contextSnapshot, citations: target?.citations }, null, 2);
    };
    compare.addEventListener("change", showComparison); showComparison();
    for (const decision of ["pass", "fail"]) { const button = element("button", { text: `Record ${decision}` }); button.addEventListener("click", () => perform("record_result", { targetFeedbackID: compare.value, decision })); panel.append(button); }
    const download = element("button", { text: "Export approved test case" }); download.addEventListener("click", async () => {
      try { const result = await internalRequest("/internal/evaluations/feedback/case", { action: "export", feedbackID: feedback.id });
        const url = URL.createObjectURL(new Blob([JSON.stringify(result.dataset, null, 2)], { type: "application/json" }));
        const link = element("a"); link.href = url; link.download = `${saved.id}.json`; link.click(); setTimeout(() => URL.revokeObjectURL(url), 1000);
      } catch (error) { status.textContent = error.message; }
    }); panel.append(download);
  }
  appendList(panel, "Recorded comparisons", (saved?.comparisons || []).map(result => `${result.decision.toUpperCase()} · reference revision ${result.caseRevision} · ${result.reviewer} · ${result.reviewedAt} · ${result.notes}`));
  return panel;
}

function renderFeedback() {
  const section = element("section");
  section.append(element("h2", { text: "Feedback" }));
  const records = data.feedbackRecords || data.feedbackCandidates || [];
  const quality = data.feedbackQuality;
  if (quality) {
    const report = element("details", { className: "secondary-details" });
    report.append(element("summary", { text: data.reviewArchive?.enabled && reviewView === "active" ? "Tester outcomes since reset" : "Tester outcomes this month" }), element("p", { text: `${quality.ratedAnswers} rated answers · ${quality.usableAsIs} usable as written · ${quality.neededCorrection} needing correction · ${quality.notUsable} not usable` }),
      element("p", { text: `Outside checking: ${quality.outsideChecking.none} none, ${quality.outsideChecking.brief} brief, ${quality.outsideChecking.substantial} substantial.` }),
      element("p", { text: `Rating coverage: ${quality.ratedCompletedTurns}/${quality.completedTurns} completed live turns. Failed or cancelled turns: ${quality.failedTurns}.` }),
      element("p", { text: `Estimated API cost per usable answer: ${quality.estimatedCostPerUsableAnswerUSD == null ? "Not established — incomplete ratings or cost data" : `$${quality.estimatedCostPerUsableAnswerUSD.toFixed(4)}`}` }),
      element("p", { className: "meta", text: quality.costMetricLimitation }));
    section.append(report);
  }
  const controls = element("div", { className: "feedback-controls" });
  const statusFilter = element("select");
  statusFilter.setAttribute("aria-label", "Feedback status");
  [
    ["open", "Open feedback"],
    ["all", "All feedback"],
    ["new", "New"],
    ["reviewing", "Reviewing"],
    ["evaluation_candidate", "Evaluation candidates"],
    ["resolved", "Resolved"],
    ["dismissed", "Dismissed"]
  ].forEach(([value, label]) => {
    const option = element("option", { text: label });
    option.value = value;
    statusFilter.append(option);
  });
  statusFilter.value = selectedFeedbackStatus;
  const categoryFilter = element("select");
  categoryFilter.setAttribute("aria-label", "Feedback category");
  const categories = Array.from(new Set(records.map((item) => item.category))).filter(Boolean).sort();
  [["all", "All categories"], ...categories.map((category) => [category, category.replaceAll("_", " ")])].forEach(([value, label]) => {
    const option = element("option", { text: label });
    option.value = value;
    categoryFilter.append(option);
  });
  categoryFilter.value = selectedFeedbackCategory;
  [statusFilter, categoryFilter].forEach((control) => control.addEventListener("change", () => {
    selectedFeedbackStatus = statusFilter.value;
    selectedFeedbackCategory = categoryFilter.value;
    renderFeedback();
  }));
  controls.append(statusFilter, categoryFilter);
  section.append(controls);
  const visible = records
    .filter((feedback) => {
      const status = feedback.triageStatus || "new";
      const statusMatches = selectedFeedbackStatus === "all" ||
        (selectedFeedbackStatus === "open" && ["new", "reviewing", "evaluation_candidate"].includes(status)) ||
        status === selectedFeedbackStatus;
      return statusMatches && (selectedFeedbackCategory === "all" || feedback.category === selectedFeedbackCategory);
    })
    .sort((left, right) => String(right.updatedAt || "").localeCompare(String(left.updatedAt || "")));
  if (!visible.length) section.append(element("p", { text: "No feedback matches these filters." }));
  visible.forEach((feedback) => section.append(renderFeedbackItem(feedback)));
  panels.feedback.replaceChildren(section);
}

function renderResearchSpend() {
  const report = researchSpendReport;
  renderResearchSpendPanel(panels.spend, report, {
    loadReport: async filters => {
      researchSpendReport = (await internalRequest("/internal/research-spend/data", { filters })).report;
      renderResearchSpend();
    },
    exportCSV: async (filters, view) => {
      const response = await internalResponse("/internal/research-spend/export", { filters, view });
      const url = URL.createObjectURL(await response.blob());
      const link = element("a"); link.href = url; link.download = `research-spend-${view}-${filters.period}.csv`;
      link.click(); setTimeout(() => URL.revokeObjectURL(url), 1000);
    }
  });
  const benchmark = element("details", { className: "spend-benchmark" });
  benchmark.append(element("summary", { text: "Operational benchmark" }));
  const content = element("div");
  renderResearchSpendBenchmark(content, report);
  benchmark.append(content);
  panels.spend.append(renderSyncUsage(), benchmark);
}

function renderSyncUsage() {
  const panel = element("details", {className:"spend-benchmark"});
  panel.append(element("summary", {text:"Sync usage and cost · last 30 UTC days"}));
  const refresh = element("button", {text:"Refresh usage"});
  const body = element("div");
  panel.append(refresh, body);
  const usd = n => "$" + n.toFixed(6);
  async function load() {
    if (refresh.disabled) return;
    refresh.disabled = true;
    body.replaceChildren(element("p", {text:"Loading usage…"}));
    try {
      const report = await internalRequest("/internal/sync-usage/data");
      const {total, rates, accounts, seconds} = report;
      const status = seconds ? "Active checks every " + seconds + " seconds during use" : "Optional checks paused";
      const coverage = rates.perGB && rates.perMillionQueries ? "Modeled usage" : "Partial estimate";
      body.replaceChildren(
        element("p", {text:status + " · " + report.storage + " · since " + report.start}),
        element("p", {text:`${accounts.length} active account${accounts.length === 1 ? "" : "s"} · ${total.requests} requests · ${total.failures} failures`}),
        element("p", {text:`${coverage} ${usd(report.estimate)} · average ${usd(report.average)} · highest ${usd(report.maximum)} per active account`}),
        element("p", {text:`Planning target $0.10 per active account. Rates in USD are ${rates.perMillion} per million requests, ${rates.perGB} per GB and ${rates.perMillionQueries} per million queries. Zero rates exclude that component. Provider credits, fixed fees and unconfigured compute costs are excluded.`}),
        element("p", {text:"Authenticated sync, project checkpoint and Notes list, read, save and image traffic. Bytes count JSON payloads before compression. Unchanged percentages cover account and activity checks. Account keys are pseudonymous."})
      );
      const scroll = element("div", {className:"spend-table-scroll"});
      const table = element("table", {className:"spend-table"});
      function row(tag, cells) {
        const tr = element("tr");
        for (const value of cells) tr.append(element(tag, {text:String(value)}));
        table.append(tr);
      }
      row("th", ["Account","Requests","Checks","Unchanged","SQL queries","Bytes","Failures","Estimate"]);
      for (const entry of [{...total, principal:"Total", estimate:report.estimate}, ...accounts]) {
        row("td", [entry.principal,entry.requests,entry.checks,
          entry.checks ? (100*entry.unchanged/entry.checks).toFixed(1)+"%" : "—",
          entry.queries,entry.bytes,entry.failures,usd(entry.estimate)]);
      }
      scroll.append(table);
      body.append(scroll);
    } catch {
      body.replaceChildren(element("p", {text:"Sync usage could not be loaded. Refresh to retry."}));
    } finally { refresh.disabled = false; }
  }
  refresh.addEventListener("click", load);
  panel.addEventListener("toggle", () => { if (panel.open && !body.childElementCount) void load(); });
  return panel;
}

function renderResearchSpendBenchmark(parent, report) {
  const economics = report.economics || {};
  const sample = economics.sample || {};
  const cost = economics.economics || {};
  const latency = economics.latencyMilliseconds || {};
  const routing = economics.routing || {};
  const charging = economics.charging || {};
  const section = element("section");
  section.append(element("p", { className: "meta", text: "These operational projections use conservative spending bounds where available. The account report above uses recorded provider cost and shows unresolved allowances separately. No questions, answers, or Project facts are included." }));
  const benchmark = element("div", { className: "summary" });
  [
    [
      "Projected cost per 100 completed turns",
      cost.projectedCostPer100TurnsUSD == null
        ? "Unmeasured"
        : `$${Number(cost.projectedCostPer100TurnsUSD).toFixed(2)}`
    ],
    [
      "Completed benchmark turns",
      `${Number(sample.completedCharged || 0).toLocaleString()} / ${Number(economics.targets?.minimumCompletedTurns || 25).toLocaleString()}`
    ],
    [
      "Turn cost p50 / p90",
      cost.completedTurnCostUSD?.p50 == null
        ? "Unmeasured"
        : `$${Number(cost.completedTurnCostUSD.p50).toFixed(4)} / $${Number(cost.completedTurnCostUSD.p90).toFixed(4)}`
    ],
    [
      "Latency p50 / p90",
      latency.p50 == null
        ? "Unmeasured"
        : `${Math.round(Number(latency.p50) / 1000)}s / ${Math.round(Number(latency.p90) / 1000)}s`
    ],
    [
      "Terra escalations",
      routing.escalationRate == null
        ? "Unmeasured"
        : `${Number(routing.escalatedTurns || 0).toLocaleString()} (${(Number(routing.escalationRate) * 100).toFixed(1)}%)`
    ],
    [
      "Charging integrity",
      sample.operations == null
        ? "Unmeasured"
        : charging.integrityPass === false ? "Failed" : "Passed"
    ]
  ].forEach(([label, value]) => {
    const card = element("article");
    card.append(element("strong", { text: value }), element("span", { text: label }));
    benchmark.append(card);
  });
  section.append(
    element("h2", { text: "Hybrid benchmark" }),
    element("p", {
      className: "meta",
      text: economics.readyForPricingDecision
        ? "The sample, cost target, and charging-integrity gates currently pass. Quality review remains a separate requirement."
        : "Pricing remains provisional until at least 25 completed metered turns, the cost target, and charging-integrity gates all pass."
    }),
    benchmark
  );
  const diagnostics = element("table", { className: "spend-table" });
  const diagnosticsHead = element("thead");
  const diagnosticsHeadRow = element("tr");
  ["Operational signal", "Count"].forEach((label) =>
    diagnosticsHeadRow.append(element("th", { text: label }))
  );
  diagnosticsHead.append(diagnosticsHeadRow);
  const diagnosticsBody = element("tbody");
  const diagnosticRows = [
    ...(routing.models || []).map((item) => [`Model · ${item.key}`, item.count]),
    ...(routing.escalationStages || []).map((item) => [`Escalation · ${item.key}`, item.count]),
    ...(economics.failures?.codes || []).map((item) => [`Failure · ${item.key}`, item.count])
  ];
  if (!diagnosticRows.length) diagnosticRows.push(["No benchmark operations recorded yet", 0]);
  diagnosticRows.forEach(([label, count]) => {
    const row = element("tr");
    row.append(
      element("td", { text: label }),
      element("td", { text: Number(count || 0).toLocaleString() })
    );
    diagnosticsBody.append(row);
  });
  diagnostics.append(diagnosticsHead, diagnosticsBody);
  section.append(diagnostics);
  parent.replaceChildren(section);
}

function formattedConsoleDate(value) {
  const timestamp = Date.parse(value || "");
  return Number.isFinite(timestamp) ? new Date(timestamp).toLocaleString() : "—";
}

async function lookupLifetimeGrant(email, resultStatus) {
  resultStatus.classList.remove("is-error");
  resultStatus.textContent = "Finding account…";
  lifetimeGrantMessage = "";
  try {
    const result = await internalRequest("/internal/lifetime-grants/lookup", { email });
    if (!resultStatus.isConnected) return;
    lifetimeGrantLookup = result;
    renderLifetimeGrants();
  } catch (error) {
    if (!resultStatus.isConnected) return;
    lifetimeGrantLookup = null;
    resultStatus.textContent = error.message;
    resultStatus.classList.add("is-error");
  }
}

async function changeLifetimeGrant(action, values, resultStatus) {
  resultStatus.classList.remove("is-error");
  resultStatus.textContent = action === "invite" ? "Sending invitation…" : "Revoking Lifetime Pro…";
  try {
    const payload = await internalRequest(`/internal/lifetime-grants/${action}`, values);
    lifetimeGrantLookup = payload.state || null;
    lifetimeGrantMessage = payload.message;
    lifetimeGrantHistoryError = "";
    try {
      lifetimeGrantData = await internalRequest("/internal/lifetime-grants/data");
    } catch {
      if (payload.invitation) {
        lifetimeGrantData.invitations = lifetimeGrantData.invitations.map((item) =>
          item.id === payload.invitation.id ? { ...item, ...payload.invitation } : item
        );
      }
      lifetimeGrantHistoryError = "Reload this page to refresh grant history.";
    }
    renderLifetimeGrants();
    if (payload.invitation) panels["lifetime-grants"].querySelector(".status.is-success")?.focus();
  } catch (error) {
    resultStatus.textContent = error.message;
    resultStatus.classList.add("is-error");
  }
}

function lifetimeGrantStateCopy(state) {
  if (state.entitlement?.source === "lifetimeGrant") return "Lifetime Pro is active.";
  if (state.entitlement) return "Pro is managed by the billing provider.";
  if (state.invitation?.status === "pending") {
    return "Invitation pending. Access starts after the recipient signs in with this verified email.";
  }
  if (state.invitation?.status === "revoked") return "Lifetime Pro was revoked.";
  if (state.permitextAccountExists) return "This account is on Free.";
  return "This email has yet to sign in to Per Codes.";
}

function renderLifetimeGrantResult(section) {
  const state = lifetimeGrantLookup;
  if (!state) return;
  const card = element("article", { className: "card lifetime-result" });
  card.append(
    element("h3", { text: state.email }),
    element("p", { className: "grant-state", text: lifetimeGrantStateCopy(state) })
  );
  renderLifetimeGrantAction(card, state);
  const details = element("details", { className: "secondary-details" });
  details.append(element("summary", { text: "Account details" }));
  const facts = element("dl", { className: "grant-facts" });
  [
    ["Clerk identity", state.clerkAccountExists ? "Found" : "Not created"],
    ["Per Codes account", state.permitextAccountExists ? "Signed in before" : "Not signed in yet"],
    ["Invitation", state.invitation?.status || "None"],
    ["Current access", state.entitlement ? `${state.entitlement.plan || "Pro"} · ${state.entitlement.source}` : "Free / no entitlement"],
    ["Per Codes user ID", state.target?.userID || "Assigned after sign-in"]
  ].forEach(([label, value]) => {
    facts.append(element("dt", { text: label }), element("dd", { text: value }));
  });
  details.append(facts);
  card.append(details);
  section.append(card);
}

function renderLifetimeGrantAction(card, state) {
  const hasLifetimeAccess = state.entitlement?.source === "lifetimeGrant";
  const hasPendingInvitation = state.invitation?.status === "pending";
  const revoke = hasLifetimeAccess || hasPendingInvitation;
  if (!revoke && state.entitlement) return;

  const action = revoke ? "revoke" : "invite";
  const actionTitle = hasLifetimeAccess ? "Revoke Lifetime Pro"
    : hasPendingInvitation ? "Cancel Lifetime Pro invitation"
    : state.invitation?.status === "revoked" ? "Send a new Lifetime Pro invitation"
    : "Invite to Lifetime Pro";
  const disclosure = element("details", { className: "grant-change" });
  disclosure.append(element("summary", {
    className: revoke ? "reject" : "",
    text: actionTitle
  }));
  const form = element("form", { className: "grant-confirmation" });
  const confirmLabel = element("label", { className: "confirmation-field" });
  confirmLabel.append(element("span", { text: `Type ${state.email} to confirm this action` }));
  const confirmation = element("input");
  confirmation.type = "email";
  confirmation.required = true;
  confirmation.autocomplete = "off";
  confirmation.spellcheck = false;
  confirmLabel.append(confirmation);

  const actions = element("div", { className: "actions grant-actions" });
  const resultStatus = element("p", { className: "meta operation-status" });
  resultStatus.setAttribute("role", "status");
  const submit = element("button", {
    className: revoke ? "reject" : "",
    text: hasPendingInvitation && !hasLifetimeAccess ? "Confirm cancellation" : revoke ? "Confirm revocation" : "Confirm invitation"
  });
  submit.type = "submit";
  const updateActionState = () => {
    submit.disabled = confirmation.disabled || confirmation.value.trim().toLowerCase() !== state.email;
  };
  confirmation.addEventListener("input", updateActionState);
  form.addEventListener("submit", async (event) => {
    event.preventDefault();
    updateActionState();
    if (submit.disabled) return;
    confirmation.disabled = true;
    updateActionState();
    try {
      await changeLifetimeGrant(action, {
        email: state.email,
        confirmationEmail: confirmation.value
      }, resultStatus);
    } finally {
      confirmation.disabled = false;
      updateActionState();
    }
  });
  updateActionState();
  actions.append(submit);
  form.append(confirmLabel, actions, resultStatus);
  disclosure.append(form);
  card.append(disclosure);
}

function renderLifetimeGrantRowAction(row, header, item, email) {
  if (item.status !== "active" && item.status !== "pending") return;
  const title = item.status === "pending" ? "Cancel invitation" : "Revoke";
  const action = element("button", { className: "grant-row-action", text: title });
  action.type = "button";
  action.setAttribute("aria-label", `${title} for ${email}`);
  const resultStatus = element("p", { className: "meta operation-status" });
  resultStatus.setAttribute("role", "status");
  action.addEventListener("click", async () => {
    const question = item.status === "pending"
      ? `Cancel the Lifetime Pro invitation for ${email}?`
      : `Revoke Lifetime Pro for ${email}?`;
    if (!window.confirm(question)) return;
    action.disabled = true;
    try {
      await changeLifetimeGrant("revoke", {
        invitationID: item.id,
        invitationUpdatedAt: item.updatedAt,
        emailHash: item.emailHash,
        email: item.email
      }, resultStatus);
    } finally {
      action.disabled = false;
    }
  });
  header.append(action);
  row.append(resultStatus);
}

function renderLifetimeGrantActivity(section) {
  const invitations = element("article", { className: "card" });
  invitations.append(element("h3", { text: "Invitations and access" }));
  if (!lifetimeGrantData.invitations?.length) {
    invitations.append(element("p", { className: "meta", text: "No Lifetime Pro invitations yet." }));
  }
  const listedGrants = [...(lifetimeGrantData.invitations || [])].sort(
    (left, right) => Number(left.status === "revoked") - Number(right.status === "revoked")
  );
  listedGrants.forEach((item) => {
    const email = item.email || item.emailMasked || "Email unavailable";
    const row = element("div", { className: "grant-activity-row" });
    const header = element("div", { className: "grant-row-header" });
    const identity = element("div", { className: "grant-row-identity" });
    identity.append(
      element("strong", { text: email }),
      element("span", { className: `badge grant-${item.status}`, text: item.status })
    );
    header.append(identity);
    row.append(header, element("p", {
      className: "meta",
      text: `Updated ${formattedConsoleDate(item.updatedAt)}`
    }));
    renderLifetimeGrantRowAction(row, header, item, email);
    invitations.append(row);
  });

  const audit = element("details", { className: "secondary-details grant-history" });
  audit.append(element("summary", { text: "Audit history" }));
  if (!lifetimeGrantData.audit?.length) {
    audit.append(element("p", { className: "meta", text: "No Lifetime Pro changes recorded yet." }));
  }
  (lifetimeGrantData.audit || []).forEach((item) => {
    const row = element("div", { className: "grant-activity-row" });
    row.append(
      element("strong", { text: `${item.action.replaceAll("_", " ")} · ${item.targetEmail || item.targetEmailMasked || "Email unavailable"}` }),
      element("p", {
        className: "meta",
        text: `${formattedConsoleDate(item.createdAt)} · ${item.performedBy || "owner-console"} · ${item.actorUserID}`
      })
    );
    audit.append(row);
  });
  section.append(invitations, audit);
}

function renderLifetimeGrants() {
  const section = element("section", { className: "lifetime-grants" });
  const heading = element("header", { className: "section-heading" });
  heading.append(element("h2", { text: "Lifetime grants" }));
  section.append(heading);
  if (lifetimeGrantMessage) {
    const message = element("p", { className: "status is-success", text: lifetimeGrantMessage });
    message.tabIndex = -1;
    message.setAttribute("role", "status");
    section.append(message);
  }
  if (lifetimeGrantHistoryError) section.append(element("p", { className: "meta", text: lifetimeGrantHistoryError }));
  renderLifetimeGrantActivity(section);

  const manage = element("details", { className: "secondary-details grant-manage" });
  manage.open = Boolean(lifetimeGrantLookup);
  manage.append(element("summary", { text: "Find or invite an account" }));
  const search = element("form", { className: "grant-search" });
  const emailLabel = element("label");
  emailLabel.append(element("span", { text: "Account email" }));
  const email = element("input");
  email.type = "email";
  email.required = true;
  email.autocomplete = "off";
  email.placeholder = "person@example.com";
  email.value = lifetimeGrantLookup?.email || "";
  emailLabel.append(email);
  const searchButton = element("button", { text: "Find account" });
  searchButton.type = "submit";
  const resultStatus = element("p", { className: "meta operation-status" });
  resultStatus.setAttribute("role", "status");
  search.addEventListener("submit", (event) => {
    event.preventDefault();
    lookupLifetimeGrant(email.value, resultStatus);
  });
  search.append(emailLabel, searchButton, resultStatus);
  manage.append(search);
  renderLifetimeGrantResult(manage);
  section.append(manage);
  panels["lifetime-grants"].replaceChildren(section);
}

function renderEmailSubscribers() {
  const section = element("section", { className: "email-subscribers" });
  const heading = element("header", { className: "section-heading" });
  heading.append(element("h2", { text: "Email subscribers" }));
  const actions = element("div", { className: "actions" });
  const refresh = element("button", { text: "Refresh list" });
  const download = element("button", { text: "Export CSV" });
  refresh.type = download.type = "button";
  actions.append(refresh, download);
  const status = element("p", { className: "meta" });
  status.setAttribute("role", "status");
  const results = element("div", { className: "subscriber-results" });
  heading.append(actions);
  section.append(heading, status, results);
  panels["email-subscribers"].replaceChildren(section);

  async function refreshList() {
    refresh.disabled = true;
    status.textContent = "Loading subscribers…";
    try {
      const { subscribers } = await internalRequest("/internal/email-subscribers/data");
      results.replaceChildren();
      status.textContent = `${subscribers.length} currently subscribed ${subscribers.length === 1 ? "user" : "users"}`;
      if (!subscribers.length) {
        results.append(element("p", { text: "No email subscribers yet." }));
        return;
      }
      const table = element("table", { className: "subscriber-table" });
      const head = element("thead");
      const headings = element("tr");
      ["Name", "Email", "Opt-in date"].forEach(label => {
        const cell = element("th", { text: label });
        cell.scope = "col";
        headings.append(cell);
      });
      head.append(headings);
      const body = element("tbody");
      subscribers.forEach(subscriber => {
        const row = element("tr");
        [subscriber.name || "—", subscriber.email,
          subscriber.subscribedAt ? new Date(subscriber.subscribedAt).toLocaleString() : "Not recorded"
        ].forEach(value => row.append(element("td", { text: value })));
        body.append(row);
      });
      table.append(head, body);
      results.append(table);
    } catch (error) {
      results.replaceChildren();
      status.textContent = error.message;
    } finally {
      refresh.disabled = false;
    }
  }

  refresh.addEventListener("click", () => void refreshList());
  download.addEventListener("click", async () => {
    download.disabled = true;
    status.textContent = "Preparing CSV…";
    try {
      const response = await internalResponse("/internal/email-subscribers/export");
      const blob = await response.blob();
      const url = URL.createObjectURL(blob);
      const link = element("a");
      link.href = url;
      link.download = response.headers.get("content-disposition")?.match(/filename="([^"]+)"/)?.[1] || "permitext-email-subscribers.csv";
      link.click();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
      status.textContent = `Exported ${response.headers.get("x-subscriber-count")} currently subscribed users`;
    } catch (error) {
      status.textContent = error.message;
    } finally {
      download.disabled = false;
    }
  });
  void refreshList();
}

const tabRenderers = { cases: renderCases, retrieval: renderRetrievalCases, zoning: renderZoningCases,
  runs: renderRuns, feedback: renderFeedback, spend: renderResearchSpend, "lifetime-grants": renderLifetimeGrants,
  "email-subscribers": renderEmailSubscribers };

async function renderActiveTab() {
  const tab = activeTab;
  if (renderedTabs.has(tab) || loadingTabs.has(tab)) {
    renderReviewWorkspace();
    return;
  }
  const panel = panels[tab];
  loadingTabs.add(tab);
  try {
    if (reviewTabs.has(tab) && !data) {
      panel.replaceChildren(element("p", { className: "meta", text: "Loading research reviews…" }));
      pendingEvaluations ||= evaluationData().then(result => { data = result; })
        .finally(() => { pendingEvaluations = null; });
      await pendingEvaluations;
    }
    if (tab === "spend" && !researchSpendReport) {
      panel.replaceChildren(element("p", { className: "meta", text: "Loading research spend…" }));
      researchSpendReport = (await internalRequest("/internal/research-spend/data")).report;
    }
    if (tab === activeTab) {
      tabRenderers[tab]();
      renderedTabs.add(tab);
    }
  } catch (error) {
    const status = element("div", { className: "status is-error" });
    const retry = element("button", { text: "Retry" });
    retry.type = "button";
    retry.addEventListener("click", () => void renderActiveTab());
    status.append(element("p", { text: error.message }), retry);
    panel.replaceChildren(status);
  } finally {
    loadingTabs.delete(tab);
    renderReviewWorkspace();
  }
}

async function refreshEvaluations() {
  const view = reviewView;
  const next = await evaluationData(view);
  if (view !== reviewView) return;
  data = next;
  // Keep the live review form, notes, focus, and scroll in place.
  reviewTabs.forEach(tab => renderedTabs.delete(tab));
  if (activeTab === "retrieval" || activeTab === "zoning") {
    const isRetrieval = activeTab === "retrieval";
    const cases = isRetrieval ? data.retrievalDataset.cases : data.zoningDataset.cases;
    const selectedID = isRetrieval ? selectedRetrievalCaseID : selectedZoningCaseID;
    const oldList = panels[activeTab].querySelector("aside.list");
    oldList?.replaceWith(reviewQueueList(cases, selectedID, id => {
      if (isRetrieval) { selectedRetrievalCaseID = id; renderRetrievalCases(); }
      else { selectedZoningCaseID = id; renderZoningCases(); }
    }));
  }
  if (activeTab === "cases") {
    refreshCaseQueue?.();
    const body = panels.cases.querySelector(".case-content");
    if (body) {
      body.querySelector(".previous-review")?.remove();
      appendPreviousReview(body, latestReview("case", selectedCaseID));
      const selected = data.dataset.cases.find(item => item.id === selectedCaseID);
      const reviewLine = body.querySelector(".case-timeline p:nth-child(2)");
      if (selected && reviewLine) reviewLine.textContent = `Last reviewed: ${formatCaseTime(caseDates(selected).reviewedAt)}`;
    }
  }

}

function selectConsoleTab(tab) {
  activeTab = tab;
  const inResearch = researchTabs.has(tab);
  const inCases = caseTabs.has(tab);
  researchNav.hidden = !inResearch;
  caseNav.hidden = !inCases;
  archivePanel.hidden = true;
  for (const button of tabButtons) {
    const selected = button.hasAttribute("data-research-root") ? inResearch
      : button.hasAttribute("data-cases-root") ? inCases
      : button.dataset.tab === tab;
    button.setAttribute("aria-pressed", String(selected));
  }
  Object.entries(panels).forEach(([name, panel]) => { panel.hidden = name !== tab; });
  void renderActiveTab();
}

async function loadConsole() {
  try {
    lifetimeGrantData = await internalRequest("/internal/lifetime-grants/data");
    consoleContent.hidden = false;
    consoleGate.hidden = true;
    selectConsoleTab(activeTab);
  } catch (error) {
    consoleContent.hidden = true;
    consoleGate.hidden = false;
    statusElement.classList.add("is-error");
    statusElement.textContent = error.message;
  }
}

for (const button of tabButtons) {
  button.addEventListener("click", () => selectConsoleTab(button.dataset.tab));
}

loadConsole();
