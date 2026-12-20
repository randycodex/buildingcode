export const defaultSyncCodeVersion = "CodeContent/authored/new-york-city/2022-construction-codes/bundle.json#1";
export const historicalConstructionSyncCodeVersion =
  "CodeContent/authored/new-york-city/2014-construction-codes/bundle.json#1";
export const zoningSyncCodeVersion = "CodeContent/authored/new-york-city/2026-zoning-resolution/bundle.json#1";
export const existingBuildingSyncCodeVersion =
  "CodeContent/authored/new-york-city/2026-existing-building-code/bundle.json#1";
export const enactedAdministrativeSyncCodeVersion =
  "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json#1";
export const specialtyCodesSyncCodeVersion =
  "CodeContent/authored/new-york-city/2025-specialty-codes/bundle.json#1";
const enactedAdministrativePrefixes = new Set([
  "T24", "T25", "T26", "BC68", "HMC", "T28", "FC", "LL"
]);
const specialtyCodePrefixes = new Set(["ECC", "EC"]);
const canonicalSyncCodeVersions = new Set([
  defaultSyncCodeVersion, historicalConstructionSyncCodeVersion, zoningSyncCodeVersion,
  existingBuildingSyncCodeVersion, enactedAdministrativeSyncCodeVersion, specialtyCodesSyncCodeVersion
]);
const syncCodeVersionAliases = new Map([
  [defaultSyncCodeVersion, ["nyc-2022", "2022 construction codes"]],
  [historicalConstructionSyncCodeVersion, ["nyc-2014", "2014 construction codes", "2014 nyc construction codes"]],
  [zoningSyncCodeVersion, ["nyc-zoning-resolution", "nyc zoning resolution"]],
  [existingBuildingSyncCodeVersion, ["nyc-existing-building-code", "nyc existing building code", "nyc existing building code - enacted 2026-01-17; effective 2027-07-17"]],
  [enactedAdministrativeSyncCodeVersion, ["nyc-enacted-administrative-code", "nyc enacted administrative code"]],
  [specialtyCodesSyncCodeVersion, ["nyc-2025-specialty-codes", "2025 nyc energy conservation and electrical codes"]]
].flatMap(([canonical, aliases]) => [canonical.toLocaleLowerCase("en-US"), ...aliases].map(alias => [alias, canonical])));

export function syncCodeVersion(value) {
  const candidate = String(value || "").trim();
  // Most records already carry the exact canonical identity. Avoid repeated
  // locale conversion while comparing every saved record against durable clears.
  if (!candidate) return defaultSyncCodeVersion;
  if (canonicalSyncCodeVersions.has(candidate)) return candidate;
  const exactAlias = syncCodeVersionAliases.get(candidate);
  if (exactAlias) return exactAlias;
  const normalized = candidate.toLocaleLowerCase("en-US");
  return syncCodeVersionAliases.get(normalized) ||
    (normalized.startsWith("nyc zoning resolution — text through ") ? zoningSyncCodeVersion : candidate);
}

export function syncCodeVersionForPrefix(prefix) {
  const normalized = String(prefix || "").trim().toUpperCase();
  if (normalized === "ZR") return zoningSyncCodeVersion;
  if (normalized === "EBC") return existingBuildingSyncCodeVersion;
  if (enactedAdministrativePrefixes.has(normalized)) return enactedAdministrativeSyncCodeVersion;
  if (specialtyCodePrefixes.has(normalized)) return specialtyCodesSyncCodeVersion;
  return defaultSyncCodeVersion;
}

function nonEmpty(value) {
  const candidate = String(value ?? "").trim();
  return candidate || null;
}

export function syncProjectIdentity(value, userID = null) {
  let candidate = nonEmpty(value);
  if (!candidate) return null;

  while (candidate) {
    const explicitPrefix = nonEmpty(userID) ? `${String(userID).trim()}:project:` : null;
    const markerIndex = explicitPrefix
      ? (candidate.startsWith(explicitPrefix) ? 0 : -1)
      : candidate.indexOf(":project:");
    if (markerIndex === -1) return candidate;

    const prefixEnd = explicitPrefix
      ? explicitPrefix.length
      : markerIndex + ":project:".length;
    const prefix = candidate.slice(0, prefixEnd);
    const remainder = candidate.slice(prefixEnd);
    const separatorIndex = remainder.indexOf(":");
    if (separatorIndex === -1) return candidate;
    const codeVersion = remainder.slice(0, separatorIndex);
    const identity = remainder.slice(separatorIndex + 1).trim();
    if (!identity) return candidate;
    if (identity.startsWith(prefix)) {
      candidate = identity;
      continue;
    }
    if (codeVersion.toLocaleLowerCase("en-US") === defaultSyncCodeVersion.toLocaleLowerCase("en-US")) {
      return identity;
    }
    return candidate;
  }
  return null;
}

// SQLite row numbers are scoped to a single device. Keep legacy-only keys
// separate from stable identities even when the two happen to be numeric.
export function projectAliases(project) {
  const ids = [project?.clientID, project?.id].map(nonEmpty).filter(Boolean);
  if (!ids.length && nonEmpty(project?.localFolderID)) return [`legacy-project-${project.localFolderID}`];
  return [...new Set(ids.flatMap(id => [id, syncProjectIdentity(id, project.userID)]))];
}

export function sameProject(left, right) {
  if (!left || !right) return false;
  if (left.clientID && right.clientID) {
    return syncProjectIdentity(left.clientID, left.userID) === syncProjectIdentity(right.clientID, right.userID);
  }
  const ids = projectAliases(left);
  return projectAliases(right).some(id => ids.includes(id));
}

export function passageProjectKey(link) {
  const stable = syncProjectIdentity(link.folderClientID, link.userID) || syncProjectIdentity(link.projectID, link.userID);
  if (stable) return stable;
  const row = nonEmpty(link.localFolderID) || nonEmpty(link.folderID);
  return row ? `legacy-project-${row}` : null;
}

export function passageInProject(link, project) {
  const clientID = nonEmpty(link?.folderClientID) || nonEmpty(link?.projectID);
  if (clientID) return projectAliases(project).includes(syncProjectIdentity(clientID, link.userID));
  const row = nonEmpty(link?.localFolderID) || nonEmpty(link?.folderID);
  if (!row) return false;
  const ids = projectAliases(project);
  return ids.includes(`legacy-project-${row}`) ||
    Boolean(link.userID && link.codeVersion && ids.includes(`${link.userID}:project:${link.codeVersion}:${row}`));
}

export function syncMutationRecordID(mutation) {
  const [kind, record] = Object.entries(mutation || {})[0] || [];
  if (!kind || !record?.userID) return null;

  const userID = nonEmpty(record.userID);
  const codeVersion = syncCodeVersion(record.codeVersion);
  const sectionID = nonEmpty(record.sectionID);

  if (kind === "savedItem") {
    return sectionID
      ? [userID, "saved", codeVersion, sectionID, nonEmpty(record.blockID)].filter(Boolean).join(":")
      : null;
  }
  if (kind === "annotation") {
    if (!sectionID) return null;
    return [
      userID,
      record.tags !== undefined ? "tags" : "note",
      codeVersion,
      sectionID,
      nonEmpty(record.blockID)
    ].filter(Boolean).join(":");
  }
  if (kind === "project") {
    const projectID = syncProjectIdentity(record.clientID, userID) ||
      syncProjectIdentity(record.id, userID) ||
      nonEmpty(record.localFolderID);
    return projectID ? [userID, "project", codeVersion, projectID].join(":") : null;
  }
  if (kind === "projectSection") {
    const projectID = syncProjectIdentity(record.folderClientID, userID) || nonEmpty(record.localFolderID);
    if (!sectionID) return null;
    return [
      userID,
      "project-section",
      codeVersion,
      projectID,
      sectionID,
      nonEmpty(record.blockID),
      nonEmpty(record.scope)
    ]
      .filter(Boolean)
      .join(":");
  }
  if (kind === "workboard") {
    const projectID = nonEmpty(record.projectID);
    return projectID ? [userID, "workboard", projectID].join(":") : null;
  }
  if (kind === "continuity") {
    return [userID, "continuity", codeVersion].join(":");
  }
  if (kind === "codeVersionClear") {
    const scope = nonEmpty(record.values?.scope);
    return scope ? [userID, "code-version-clear", codeVersion, scope].join(":") : null;
  }
  return nonEmpty(record.id);
}
