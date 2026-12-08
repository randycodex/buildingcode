import assert from "node:assert/strict";

const baseURL = String(process.env.PERMITEXT_SYNC_PREVIEW_URL || process.argv[2] || "")
  .trim()
  .replace(/\/+$/, "");

assert(baseURL, "Set PERMITEXT_SYNC_PREVIEW_URL or pass the Preview URL as the first argument.");

async function request(path, expectedStatus = 200) {
  const response = await fetch(`${baseURL}${path}`, { redirect: "manual" });
  const body = await response.text();
  assert([expectedStatus].flat().includes(response.status), `${path} returned HTTP ${response.status}.`);
  return { response, body };
}

const root = await request("/");
assert.match(root.response.headers.get("content-type") || "", /text\/html/);
assert.match(root.body, /<section class="hero">\s*<h1\b/);
assert.doesNotMatch(root.body, /id="panel-track"/);
const workspace = await request("/workspace");
assert.match(workspace.body, /id="panel-track"/);
const legacy = await request("/web?clerk_return=1", 308);
assert.equal(legacy.response.headers.get("location"), "/workspace?clerk_return=1");

const app = await request("/web/app.js");
assert.match(app.response.headers.get("content-type") || "", /javascript/);
assert.match(app.response.headers.get("cache-control") || "", /max-age=0, must-revalidate/);
assert(app.body.length > 100_000, "The static web client is unexpectedly small.");

const versionedApp = await request("/web/app.js?v=preview-routing-contract");
assert.match(versionedApp.response.headers.get("cache-control") || "", /immutable/);

const deepLink = await request("/open/section/1026");
assert.match(deepLink.response.headers.get("content-type") || "", /text\/html/);
assert.match(deepLink.body, /id="panel-track"/);

const privacy = await request("/privacy");
assert.match(privacy.response.headers.get("content-type") || "", /text\/html/);

const health = await request("/health");
assert.equal(JSON.parse(health.body)?.ok, true, "The Preview health endpoint is not healthy.");

const libraries = await request("/code/libraries");
assert.doesNotThrow(() => JSON.parse(libraries.body), "The code-library API did not return JSON.");

const association = await request("/.well-known/apple-app-site-association");
assert.doesNotThrow(() => JSON.parse(association.body), "The Apple association endpoint did not return JSON.");

const missing = await request("/audit-missing-public-page", 404);
assert.match(missing.response.headers.get("content-type") || "", /text\/html/);
const unknown = await request("/wp-login.php", [403, 404]);
assert.doesNotMatch(
  unknown.response.headers.get("content-type") || "",
  /^application\/json/,
  "Unknown bot traffic still appears to be handled by the application Function."
);

console.log(`Permitext Preview routing passed: ${baseURL}`);
