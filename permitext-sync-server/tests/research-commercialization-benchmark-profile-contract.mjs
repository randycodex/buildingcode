import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { applyResearchProjectFactCoverage } from "../research-project-fact-coverage.mjs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import {
  researchCommercializationBenchmark,
  researchCommercializationBenchmarkEnvironment,
  validateResearchCommercializationBenchmark,
  verifyResearchCommercializationProviderAccess
} from "../scripts/run-research-commercialization-benchmark.mjs";

const root = dirname(fileURLToPath(import.meta.url));
const [datasetText, evaluationSource, appSource, readme] = await Promise.all([
  readFile(join(root, "../evals/research-cases.json"), "utf8"),
  readFile(join(root, "research-evals.mjs"), "utf8"),
  readFile(join(root, "../app.mjs"), "utf8"),
  readFile(join(root, "../README.md"), "utf8")
]);
const dataset = JSON.parse(datasetText);
const profile = validateResearchCommercializationBenchmark();
const frozenResult = JSON.parse(
  await readFile(join(root, "..", profile.resultFile), "utf8")
);
const diagnosticCases = dataset.cases.filter((testCase) =>
  ["approved", "draft"].includes(testCase.status) &&
  !profile.excludedSafetyCaseIDs.includes(testCase.id)
);
const environment = researchCommercializationBenchmarkEnvironment({
  OPENAI_API_KEY: "not-a-real-key"
});

assert.equal(diagnosticCases.length, profile.targetQuestionCount);
assert.equal(profile.targetQuestionCount, 20);
assert.equal(profile.minimumCompletedTurns, 20);
assert.deepEqual(profile.excludedSafetyCaseIDs, ["nyc-018-fire-district-map-boundary"]);
assert.equal(profile.promptVersion, "20260827-explicit-unknown-coverage-v29");
assert.equal(profile.completedAt, "2026-08-27T22:08:25.090Z");
assert.equal(profile.gitCommit, "30ecbb657a1a051d264c7916f74c3d91e728cf80");
assert.equal(
  profile.resultFile,
  "evals/results/2026-08-27T21-53-23-508Z-bf772b34-fb6e-4b54-b303-7adab469edb5.json"
);
assert.equal(frozenResult.configuration.gitCommit, profile.gitCommit);
assert.equal(frozenResult.configuration.actualUSD, 1.726035);
assert.equal(frozenResult.economics.sample.completedCharged, 20);
assert.equal(frozenResult.economics.economics.projectedCostPer100TurnsUSD, 5.35);
assert.equal(frozenResult.economics.charging.integrityPass, true);
assert.equal(frozenResult.economics.readyForPricingDecision, true);
assert.equal(frozenResult.results.filter((result) => result.scoring?.passed).length, 9);
assert.equal(environment.PERMITEXT_RESEARCH_ROUTING_MODE, "hybrid");
assert.equal(environment.PERMITEXT_RESEARCH_FAST_MODEL, "gpt-5.6-luna");
assert.equal(environment.PERMITEXT_RESEARCH_ACCURATE_MODEL, "gpt-5.6-terra");
assert.equal(environment.PERMITEXT_RESEARCH_PROMPT_VERSION, profile.promptVersion);
assert.equal(environment.PERMITEXT_RESEARCH_ECONOMICS_MINIMUM_COMPLETED_TURNS, "20");
assert.equal(environment.PERMITEXT_RESEARCH_TARGET_100_TURN_COST_MIN_USD, "4.00");
assert.equal(environment.PERMITEXT_RESEARCH_TARGET_100_TURN_COST_MAX_USD, "6.00");
assert.equal(environment.PERMITEXT_RESEARCH_KILL_SWITCH, "0");
assert.equal(environment.PERMITEXT_RESEARCH_PAID_TURNS_ENABLED, "0");
assert.equal(environment.PERMITEXT_RESEARCH_EVAL_MAX_USD, "4.00");
assert.match(readme, /which runs 20 distinct/);
assert.match(readme, /map-only fire-district case remains in the safety suite/);
let preflightRequest = null;
const preflight = await verifyResearchCommercializationProviderAccess({
  environment,
  fetchImplementation: async (url, options) => {
    preflightRequest = { url, options };
    return {
      ok: true,
      status: 200,
      async json() {
        return { id: "resp_preflight", model: "gpt-5.6-luna-2026-08-24" };
      }
    };
  }
});
assert.equal(preflight.responseID, "resp_preflight");
assert.equal(preflightRequest.url, "https://api.openai.com/v1/responses");
assert.equal(JSON.parse(preflightRequest.options.body).max_output_tokens, 16);
assert.equal(JSON.parse(preflightRequest.options.body).store, false);
await assert.rejects(
  verifyResearchCommercializationProviderAccess({
    environment,
    fetchImplementation: async () => ({
      ok: false,
      status: 429,
      async json() {
        return { error: { code: "credit_balance_exhausted" } };
      }
    })
  }),
  /provider preflight failed \(credit_balance_exhausted\).*available API credits/
);
assert.match(
  evaluationSource,
  /terminalEvaluationOperationStatuses[\s\S]*terminalEvaluationOperation\([\s\S]*awaitingOperationTelemetry[\s\S]*result\.operationMetric = operationMetric/,
  "Failed paid turns can advance before terminal no-charge telemetry is durably available."
);
assert.match(
  evaluationSource,
  /function evaluationProjectFacts[\s\S]*flatMap[\s\S]*Array\.isArray\(value\)[\s\S]*\.map\(\(item\) => `\$\{label\}: \$\{item\}`\)/,
  "Evaluation Project unknowns are still collapsed into one comma-separated fact."
);
assert.deepEqual(
  applyResearchProjectFactCoverage({missingFacts: []}, [
    "Unknowns: approved occupancy record", "Unknowns: plumbing fixture quantities"
  ]).missingFacts,
  ["Approved occupancy record.", "Plumbing fixture quantities."]
);
assert.match(appSource, /interpretation: applyResearchProjectFactCoverage\(\s*candidate\.interpretation,\s*evidenceAnalysisResult\.analysis\.unresolvedProjectFacts/);
assert.match(appSource, /Fail with missed_material_conclusion when the answer replaces material unresolved inputs with a generic phrase[^"]*approved-record bases, quantities, rates, capacities, dimensions[^"]*only when they can change or authorize the requested conclusion/);

console.log("Permitext frozen commercialization benchmark profile contract passed; paid model calls: no.");
