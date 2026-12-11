import {
  parseZoningHomepageHTML,
  zoningResolutionContract
} from "./zoning-resolution.mjs";

function validISODate(value) {
  return /^\d{4}-\d{2}-\d{2}$/.test(String(value || ""));
}

export function evaluateZoningFreshness({ homepageHTML, sourceManifest, retrievedAt = new Date().toISOString() }) {
  const homepage = parseZoningHomepageHTML(homepageHTML);
  const officialTextChangesThrough = homepage.textChangesThrough;
  const importedTextChangesThrough = sourceManifest?.textChangesThrough;
  const consolidatedTextChangesThrough = sourceManifest?.consolidatedTextChangesThrough;

  if (!validISODate(officialTextChangesThrough)) {
    throw new Error("The official Zoning Resolution page did not expose a valid text-change date.");
  }
  if (!validISODate(importedTextChangesThrough)) {
    throw new Error("The imported Zoning Resolution contract has no valid text-change date.");
  }

  const adoptions = sourceManifest?.adoptedAmendments || [];
  const evidence = [[736, "sourceSHA256"], [737, "sourceSHA256"], [752, "mapSHA256"], [754, "mapSHA256"]];
  const adoptionsComplete = evidence.every(([resolution, hashField]) => adoptions.some(item =>
    item.resolution === resolution && item.incorporatedInConsolidation === true &&
    validISODate(item.adoptedDate) && /^[a-f0-9]{64}$/.test(item[hashField] || "") && item.affectedSections?.length));
  const expectedSnapshot = importedTextChangesThrough === zoningResolutionContract.textChangesThrough &&
    consolidatedTextChangesThrough === zoningResolutionContract.consolidatedTextChangesThrough && adoptionsComplete;
  const status = !expectedSnapshot ? "incomplete-import"
    : officialTextChangesThrough === consolidatedTextChangesThrough
    ? "current"
    : officialTextChangesThrough > consolidatedTextChangesThrough
      ? "stale"
      : "source-behind-contract";

  return {
    schemaVersion: 1,
    retrievedAt,
    sourceAuthority: "New York City Department of City Planning",
    sourceURL: zoningResolutionContract.sourceHomepageURL,
    importedTextChangesThrough,
    consolidatedTextChangesThrough,
    officialTextChangesThrough,
    adoptedSupplementCount: adoptions.filter(item => !item.incorporatedInConsolidation).length,
    consolidatedAdoptionCount: adoptions.filter(item => item.incorporatedInConsolidation).length,
    status,
    corpusFresh: status === "current",
    requiredAction: status === "current"
      ? "DCP consolidation matches the imported snapshot. Continue monitoring DCP and the Council for adopted amendments."
      : status === "stale"
        ? `Refresh and validate the imported corpus through ${officialTextChangesThrough} before any Zoning Research enablement.`
        : status === "incomplete-import" ? "Refresh and validate the imported snapshot and adopted Council evidence."
        : "Stop and investigate why the official source date is older than the imported consolidation."
  };
}
