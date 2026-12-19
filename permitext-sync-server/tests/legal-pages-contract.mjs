import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { approvedPolicyArtifacts, approvedPolicyEnvironment } from "../approved-policy-artifacts.mjs";
import { policyVersionConfiguration } from "../policy-acceptance.mjs";
import { publishedVersionsMatch } from "../policy-publication-audit.mjs";

const base = "https://per.codes";
const configuration = policyVersionConfiguration(approvedPolicyEnvironment(base));
const current = { ...configuration, configured: configuration.ready };
assert(publishedVersionsMatch(approvedPolicyArtifacts, current, base));
assert(!publishedVersionsMatch(approvedPolicyArtifacts, null, base));
assert(!publishedVersionsMatch(approvedPolicyArtifacts, { ...current, configured: false }, base));
assert(!publishedVersionsMatch(approvedPolicyArtifacts, { ...current, versions: { ...current.versions, terms: "old" } }, base));
assert(!publishedVersionsMatch(approvedPolicyArtifacts, current, "https://example.org"));
const names = ["privacy","support","terms","refunds","sources","subscription-confirmation","index","home"];
const pages = Object.fromEntries(await Promise.all(names.map(async name =>
  [name, await readFile(new URL("../public/" + name + ".html", import.meta.url), "utf8")])));
for (const [name, page] of Object.entries(pages)) {
  assert(page.includes('href="/sources"'), name);
  for (const match of page.matchAll(/href="(?:\/(terms|privacy|support|refunds|sources))?#([\w-]+)"/g)) {
    if (["index","home"].includes(name) && !match[1]) continue;
    assert(pages[match[1] || name].includes('id="' + match[2] + '"'), name + " " + match[0]);
  }
}
assert.match(pages.sources, /July 17, 2027/);
assert.match(pages.sources, /November 19, 2026/);
assert.match(pages.sources, /July 25, 2026/);
assert.match(pages.sources, /503\.2\.7\.2\.1, 503\.2\.9 and 503\.4\.1/);
assert.match(pages.privacy, /leaving the address field/);
assert.match(pages.privacy, /CARTO service and NYC Open Data/);
assert.match(pages.terms, /prepare and share reports/);
assert.match(pages.refunds, /time of your first refund request/);
assert.match(pages.index, /recurring charge of \$20 plus applicable tax each month until I cancel/);
const routes = JSON.parse(await readFile(new URL("../vercel.json", import.meta.url), "utf8"));
for (const source of ["/sources", "/sources/"]) {
  assert(routes.rewrites.some(r => r.source === source && r.destination === "/sources.html"));
}
console.log("Legal pages, sources, cross-links, disclosures and policy version checks passed.");
