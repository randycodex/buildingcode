import assert from "node:assert/strict";
import { join } from "node:path";

export function enableAssistantFixture(directory) {
  Object.assign(process.env, {
    NODE_ENV: "test",
    OPENAI_API_KEY: "offline-passage-fixture",
    PERMITEXT_RESEARCH_V2: "1",
    PERMITEXT_RESEARCH_V2_BUDGET_PATH: join(directory, "budget.json"),
    PERMITEXT_RESEARCH_MODEL: "gpt-6-luna",
    PERMITEXT_RESEARCH_MAX_REQUEST_USD: "1",
    PERMITEXT_RESEARCH_USER_DAILY_CAP_USD: "7",
    PERMITEXT_RESEARCH_USER_MONTHLY_CAP_USD: "7",
    PERMITEXT_RESEARCH_DAILY_CAP_USD: "7",
    PERMITEXT_RESEARCH_MONTHLY_CAP_USD: "7",
    PERMITEXT_RESEARCH_INPUT_USD_PER_MILLION_TOKENS: ".1",
    PERMITEXT_RESEARCH_CACHED_INPUT_USD_PER_MILLION_TOKENS: ".01",
    PERMITEXT_RESEARCH_OUTPUT_USD_PER_MILLION_TOKENS: ".5",
    PERMITEXT_RESEARCH_PRICING_VERSION: "offline-fixture",
  });
}

// These fixtures exercise the production Assistant's request/response format.
export function assistantFixtureResponse(url, options, respond) {
  assert.equal(String(url), "https://api.openai.com/v1/responses");
  const body = JSON.parse(options.body);
  assert.equal(body.model, "gpt-6-luna");
  assert.equal(body.store, false);
  assert(Array.isArray(body.input));
  const content = body.input[0].content;
  const packet = JSON.parse(typeof content === "string" ? content : content[0].text);
  const result = respond(packet, body);
  const output = typeof result === "string"
    ? [{ type: "message", role: "assistant", content: [{ type: "output_text", text: result }] }]
    : [result];
  return Response.json({
    model: body.model, status: "completed", service_tier: "default",
    usage: { input_tokens: 200, output_tokens: 80 }, output,
  });
}

export function currentConversationVersion(conversation) {
  return {
    expectedRevision: conversation.revision,
    expectedEvidenceSetVersion: conversation.evidenceSetVersion || 1,
  };
}
