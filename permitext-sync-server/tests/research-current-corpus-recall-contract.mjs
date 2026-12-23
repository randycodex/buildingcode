import assert from "node:assert/strict";
import { createResearchCorpusRegistry, researchCorpusPlanRequestsCorpus, routeResearchCorpora } from "../research-corpus-registry.mjs";

const registry = createResearchCorpusRegistry({ zoningResearchEligibility: true });
const question = "May hot ashes be put in a combustible container?";
const selected = (question, extra = {}) => routeResearchCorpora({ question, registry, ...extra }).selected.map(c => c.id);
const previous = process.env.PERMITEXT_RESEARCH_CURRENT_CORPUS_RECALL;
const previousSemantic = process.env.PERMITEXT_RESEARCH_SEMANTIC_SEARCH;
const originalFetch = globalThis.fetch;
try {
  delete process.env.PERMITEXT_RESEARCH_CURRENT_CORPUS_RECALL;
  assert.deepEqual(selected(question), ["nyc-2022-construction-codes"]);
  process.env.PERMITEXT_RESEARCH_CURRENT_CORPUS_RECALL = "1";
  const plan = routeResearchCorpora({ question, registry });
  // Keep new eligible books searchable without treating them as requested authorities.
  for (const id of ["nyc-2022-construction-codes", "nyc-2022-fire-code", "nyc-2025-energy-code",
    "nyc-2025-electrical-amendments", "nyc-zoning-resolution"]) {
    assert(plan.selected.some(corpus => corpus.id === id), `Missing current collection: ${id}`);
  }
  for (const corpus of plan.selected) {
    assert(corpus.automaticResearchEligible && !corpus.optInRequired, corpus.id);
    assert(["current-enacted-edition", "current-consolidation", "continuously-amended"].includes(corpus.applicabilityStatus), corpus.id);
    const requested = corpus.id === "nyc-2022-construction-codes";
    assert.equal(corpus.retrievalRole, requested ? "requested" : "recall_only", corpus.id);
    assert.equal(researchCorpusPlanRequestsCorpus(plan, corpus.id), requested, corpus.id);
  }
  assert.deepEqual(selected("Under the 2014 Building Code, what ceiling height is required?"), ["nyc-2014-construction-codes"]);
  assert.deepEqual(selected("Under the 1968 Building Code, what ceiling height is required?"), ["nyc-1968-building-code"]);
  assert.deepEqual(selected("Under the 2008 Building Code, what ceiling height is required?"), []);
  assert.deepEqual(selected("Under the future 2027 Existing Building Code, what applies?"), ["nyc-existing-building-code-2027"]);
  assert.deepEqual(selected("Based only on the selected Building Code passages, explain this requirement."), ["nyc-2022-construction-codes"]);
  const prior = registry.find(corpus => corpus.id === "nyc-2014-construction-codes");
  const ceiling = "What ceiling height is required?";
  for (const projectCodeVersion of [prior.id, prior.codeVersion, prior.codeEdition, prior.label, ...prior.aliases]) {
    assert.deepEqual(selected(ceiling, { projectCodeVersion }), [prior.id], projectCodeVersion);
  }
  const project = { projectCodeVersion: prior.codeVersion };
  const current = selected(ceiling);
  assert.deepEqual(selected("Under the current code, what ceiling height is required?", project), current);
  assert.deepEqual(selected("Under the 2022 Building Code, what ceiling height is required?", project), current);
  assert.deepEqual(selected(ceiling, { ...project, previousMessages: [
    { role: "user", question: "Under the 2022 Building Code, how much headroom do we need?" }
  ] }), current);
  assert.deepEqual(selected("Compare the 2014 and 2022 Building Codes for ceiling height.", project),
    ["nyc-2022-construction-codes", prior.id]);
  assert.deepEqual(selected("What ceiling height is required? Also address the 2025 NYC Energy Code.", project), current);
  assert.deepEqual(selected("What does the 2025 Electrical Code require for grounding?", project), current);
  const restricted = createResearchCorpusRegistry();
  assert(!selected(question, { registry: restricted }).includes("nyc-zoning-resolution"));
  assert.deepEqual(selected("Under ZR 43-22, what is the yard level?", { registry: restricted }), [], "An ineligible requested corpus must not be bypassed with another source library.");

  // Exercise the real retrieval path with no model or embedding calls.
  process.env.PERMITEXT_RESEARCH_SEMANTIC_SEARCH = "0";
  globalThis.fetch = () => { throw new Error("Network access forbidden during the recall test."); };
  const { assembledResearchEvidenceForTurn } = await import("../app.mjs");
  for (const passageSearch of [false, true]) {
    const packet = await assembledResearchEvidenceForTurn({
      question, messages: [], projectFacts: [], pinnedEvidence: [], corpusPlan: { ...plan, passageSearch }
    });
    const rule = packet.sources.slice(0, 3).find(source => source.codePrefix === "FC" && source.sectionNumber === "305");
    assert(rule, `FC 305 should rank near the top for hot ashes (passage search: ${passageSearch}).`);
    assert.equal(rule.canonicalContextComplete, true);
    assert.match(rule.text, /305\.2 Hot ashes[\s\S]+combustible container[\s\S]+Exception:[\s\S]+covered, noncombustible container/i);
  }
} finally {
  globalThis.fetch = originalFetch;
  if (previousSemantic === undefined) delete process.env.PERMITEXT_RESEARCH_SEMANTIC_SEARCH;
  else process.env.PERMITEXT_RESEARCH_SEMANTIC_SEARCH = previousSemantic;
  if (previous === undefined) delete process.env.PERMITEXT_RESEARCH_CURRENT_CORPUS_RECALL;
  else process.env.PERMITEXT_RESEARCH_CURRENT_CORPUS_RECALL = previous;
}
console.log("Current-corpus recall passed with broad source coverage, project edition overrides and complete FC 305.2 evidence.");
