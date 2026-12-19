import { readFile } from "node:fs/promises";
import { approvedPolicyArtifacts } from "../approved-policy-artifacts.mjs";
import {
  auditPolicyPublication,
  publishedVersionsMatch,
  normalizePolicyPublicBaseURL
} from "../policy-publication-audit.mjs";

const argumentsSet = new Set(process.argv.slice(2));
const publicBaseURL = String(process.env.PERMITEXT_PUBLIC_BASE_URL || "https://per.codes")
  .trim()
  .replace(/\/+$/, "");
const normalizedPublicBaseURL = normalizePolicyPublicBaseURL(publicBaseURL);
const serverRoot = new URL("../", import.meta.url);
const entries = Object.entries(approvedPolicyArtifacts);

const localBodies = Object.fromEntries(await Promise.all(entries.map(async ([key, artifact]) => [
  key,
  await readFile(new URL(artifact.sourcePath, serverRoot))
])));

const versionRequest = normalizedPublicBaseURL
  ? fetch(normalizedPublicBaseURL + "/policies/current", {
      headers: { accept: "application/json" }, redirect: "error", signal: AbortSignal.timeout(15000)
    }).then(response => response.ok ? response.json() : null).catch(() => null)
  : null;
const liveResponses = Object.fromEntries(await Promise.all(entries.map(async ([key, artifact]) => {
  if (!normalizedPublicBaseURL) {
    return [key, {
      statusCode: 0,
      contentType: "",
      body: null,
      error: "PERMITEXT_PUBLIC_BASE_URL must be a canonical HTTPS origin."
    }];
  }
  try {
    const response = await fetch(`${normalizedPublicBaseURL}${artifact.publicPath}`, {
      headers: { accept: "text/html" },
      redirect: "manual"
    });
    return [key, {
      statusCode: response.status,
      contentType: response.headers.get("content-type") || "",
      body: Buffer.from(await response.arrayBuffer())
    }];
  } catch (error) {
    return [key, {
      statusCode: 0,
      contentType: "",
      body: null,
      error: error instanceof Error ? error.message : "Policy route request failed."
    }];
  }
})));

const report = auditPolicyPublication({
  artifacts: approvedPolicyArtifacts,
  localBodies,
  liveResponses,
  publicBaseURL: normalizedPublicBaseURL
});

report.currentVersionsMatch = publishedVersionsMatch(approvedPolicyArtifacts, await versionRequest, normalizedPublicBaseURL);
report.publicationReady &&= report.currentVersionsMatch;

process.stdout.write(`${JSON.stringify(report, null, 2)}\n`);

if (argumentsSet.has("--require-live") && !report.publicationReady) {
  process.exitCode = 1;
}
