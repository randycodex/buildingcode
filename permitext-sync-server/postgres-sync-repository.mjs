import { planSavedEvidenceDelete } from "./saved-evidence-delete.mjs";
import {deletedProjectWriteReason, projectTargetForWrite, workspaceContentRetirements} from './workspace-content.mjs';
import { captureProjectTrashBatches, captureTrash, restoreTrash, trashSummary, trashContents, trashBatchForWorkspace, trashBatchWithoutWorkspace } from "./trash-recovery.mjs";
import { freePlanMutationDecision } from "./entitlement-contract.mjs";
import { mergeContinuityMutations } from "./continuity-merge.mjs";
import { mergeProjectSectionSelection } from "./project-section-selections.mjs";
import { planProjectEvidenceRemovals } from "./project-evidence-removal.mjs";
import { materializeProjectFactEdit } from "./public/project-fact-edits.js";

function safeJSON(value, fallback) {
  if (value === null || value === undefined) return fallback;
  return typeof value === "string" ? JSON.parse(value) : value;
}

function canonicalJSONString(value) {
  if (Array.isArray(value)) {
    return `[${value.map((item) => canonicalJSONString(item)).join(",")}]`;
  }
  if (value && typeof value === "object") {
    return `{${Object.keys(value).sort().map((key) =>
      `${JSON.stringify(key)}:${canonicalJSONString(value[key])}`
    ).join(",")}}`;
  }
  return JSON.stringify(value);
}

function mutationEntry(mutation) {
  const [kind, record] = Object.entries(mutation || {})[0] || [];
  return { kind, record };
}

function mutationRecordID(mutation) {
  const { kind, record } = mutationEntry(mutation);
  if (!kind || !record) return null;
  if (kind === "continuity") {
    return [record.userID, "continuity", record.codeVersion].join(":");
  }
  if (kind === "codeVersionClear") {
    return [record.userID, "code-version-clear", record.codeVersion, record.values?.scope]
      .filter(Boolean)
      .join(":");
  }
  return record.id || null;
}

function normalizedDate(value, fallback = null) {
  const timestamp = Date.parse(value || "");
  return Number.isFinite(timestamp) ? new Date(timestamp).toISOString() : fallback;
}

function updatedAt(record) {
  return normalizedDate(record?.updatedAt, new Date().toISOString());
}

function deletedAt(record) {
  return normalizedDate(record?.deletedAt);
}

function blockID(value) {
  return String(value || "").trim();
}

function mutationWithServerEventID(mutation, value) {
  const { kind, record } = mutationEntry(mutation);
  const serverEventID = Number(value || 0);
  if (!kind || !record || !Number.isSafeInteger(serverEventID) || serverEventID <= 0) return mutation;
  return { [kind]: { ...record, serverEventID } };
}

export function postgresMutationRejectionReason({ userID, mutation, context = {} }) {
  const { kind, record = {} } = mutationEntry(mutation);
  const ownerUserID = record.userID || userID;
  const existingUserID = context.existing_user_id || null;
  const activePro = context.active_pro === true;

  if (existingUserID && existingUserID !== ownerUserID) {
    return {
      code: "RECORD_OWNERSHIP_MISMATCH",
      message: "This sync record belongs to a different Per Codes account."
    };
  }
  if (context.deleted_project === true) return deletedProjectWriteReason;

  const planDecision = freePlanMutationDecision({
    mutation, entitlement: activePro ? { plan: "pro" } : null
  });
  if (!planDecision.allowed) {
    return { code: planDecision.code, message: planDecision.message };
  }

  const incomingUpdatedAt = Date.parse(record.updatedAt || "");
  const existingUpdatedAt = Date.parse(context.existing_updated_at || "");
  if (Number.isFinite(existingUpdatedAt) && existingUpdatedAt > incomingUpdatedAt) {
    return {
      code: "SERVER_NEWER",
      message: "A newer version of this item is already on the server. Review it before retrying."
    };
  }
  const existingMutation = safeJSON(context.existing_mutation, null);
  if (
    Number.isFinite(existingUpdatedAt) &&
    existingUpdatedAt === incomingUpdatedAt &&
    existingMutation &&
    canonicalJSONString(existingMutation) !== canonicalJSONString(mutation)
  ) {
    return {
      code: "EQUAL_TIMESTAMP_CONFLICT",
      message: "This item changed in two places at the same time. Review the sync conflict before retrying."
    };
  }
  return {
    code: "SYNC_MUTATION_REJECTED",
    message: "The server could not accept this change. Refresh the item and retry."
  };
}

// Sequence numbers are allocated before commit. Hold this per-account lock until
// commit so a pull cannot advance past a lower-numbered, uncommitted event.
export function syncEventLock(sql, userID) {
  return sql`SELECT pg_advisory_xact_lock(hashtextextended(${userID}::text, 1729))`;
}

export function createPostgresSyncRepository(sql) {
  function activeProPredicate(ownerUserID) {
    return sql`
      EXISTS (
        SELECT 1
        FROM permitext_entitlements
        WHERE user_id = ${ownerUserID}
          AND lower(plan) = 'pro'
          AND (expires_at IS NULL OR expires_at > CURRENT_TIMESTAMP)
      )
    `;
  }

  function quotaPredicate(userID, mutation) {
    const { kind, record } = mutationEntry(mutation);
    const ownerUserID = record.userID || userID;
    const pro = activeProPredicate(ownerUserID);
    if (deletedAt(record) || kind === "continuity" || kind === "codeVersionClear") {
      return sql`TRUE`;
    }
    if (["savedItem", "annotation", "project", "projectSection", "workboard"].includes(kind)) {
      return pro;
    }
    return sql`TRUE`;
  }

  function deletedProjectPredicate(userID, mutation) {
    const {kind, record} = mutationEntry(mutation);
    const key = projectTargetForWrite(mutation, userID);
    if (!key) return sql`FALSE`;
    const projectRecordID = kind === 'project' ? record.id : `${userID}:project:${record.codeVersion}:${key}`;
    return sql`EXISTS (
      SELECT 1 FROM permitext_projects
      WHERE user_id = ${userID} AND deleted_at IS NOT NULL AND folder_type <> 'reference'
      AND (client_id = ${key} OR record_id = ${projectRecordID}
        OR (client_id IS NULL AND 'legacy-project-' || local_folder_id = ${key}))
    )`;
  }

  function compatibilityQuery(userID, mutation, restoring = false, preserveProjectFields = false) {
    const recordID = mutationRecordID(mutation);
    const { kind, record } = mutationEntry(mutation);
    const ownerUserID = record.userID || userID;
    const mutationJSON = JSON.stringify(mutation);
    // Older and partial project writes omit unrelated collections. Merge them
    // from the row being updated, so a concurrent write cannot supply stale values.
    const incomingMutation = preserveProjectFields ? sql`
      jsonb_set(EXCLUDED.mutation, '{project}', COALESCE((
        SELECT jsonb_object_agg(field.key, field.value)
        FROM jsonb_each(permitext_user_content_records.mutation->'project') AS field
        WHERE field.key IN ('structuredFacts', 'recordsChecklist', 'openQuestions')
      ), '{}'::jsonb) || (EXCLUDED.mutation->'project'))
    ` : sql`EXCLUDED.mutation`;
    return sql`
      INSERT INTO permitext_user_content_records (
        record_id, user_id, entity_kind, code_version, mutation,
        updated_at, deleted_at, server_version
      )
      SELECT
        ${recordID}, ${ownerUserID}, ${kind}, ${record.codeVersion || null},
        ${mutationJSON}::jsonb, ${updatedAt(record)}::timestamptz,
        ${deletedAt(record)}::timestamptz, 1
      WHERE ${restoring ? sql`TRUE` : quotaPredicate(userID, mutation)}
        AND NOT (${restoring ? sql`FALSE` : deletedProjectPredicate(ownerUserID, mutation)})
      ON CONFLICT (record_id) DO UPDATE SET
        user_id = EXCLUDED.user_id,
        entity_kind = EXCLUDED.entity_kind,
        code_version = EXCLUDED.code_version,
        mutation = ${incomingMutation},
        updated_at = EXCLUDED.updated_at,
        deleted_at = EXCLUDED.deleted_at,
        server_version = permitext_user_content_records.server_version + 1
      WHERE permitext_user_content_records.user_id = EXCLUDED.user_id
        AND NOT (
          EXCLUDED.entity_kind = 'project'
          AND COALESCE(permitext_user_content_records.mutation->'project'->>'folderType', 'project') = 'reference'
          AND NOT (EXCLUDED.mutation->'project' ? 'folderType')
        )
        AND (
          permitext_user_content_records.updated_at < EXCLUDED.updated_at
          OR (
            permitext_user_content_records.updated_at = EXCLUDED.updated_at
            AND permitext_user_content_records.mutation = ${incomingMutation}
          )
        )
      RETURNING record_id, mutation
    `;
  }

  function continuityCompatibilityQuery(userID, mutation, expectedServerVersion) {
    const recordID = mutationRecordID(mutation);
    const { kind, record } = mutationEntry(mutation);
    const ownerUserID = record.userID || userID;
    const mutationJSON = JSON.stringify(mutation);
    return sql`
      WITH accepted AS (
        INSERT INTO permitext_user_content_records (
          record_id, user_id, entity_kind, code_version, mutation,
          updated_at, deleted_at, server_version
        )
        VALUES (
          ${recordID}, ${ownerUserID}, ${kind}, ${record.codeVersion || null},
          ${mutationJSON}::jsonb, ${updatedAt(record)}::timestamptz, NULL, 1
        )
        ON CONFLICT (record_id) DO UPDATE SET
          user_id = EXCLUDED.user_id,
          entity_kind = EXCLUDED.entity_kind,
          code_version = EXCLUDED.code_version,
          mutation = EXCLUDED.mutation,
          updated_at = EXCLUDED.updated_at,
          deleted_at = NULL,
          server_version = permitext_user_content_records.server_version + 1
        WHERE permitext_user_content_records.user_id = EXCLUDED.user_id
          AND permitext_user_content_records.server_version = ${expectedServerVersion}
        RETURNING record_id, user_id, entity_kind, code_version, updated_at, mutation
      )
      INSERT INTO permitext_sync_events (
        record_id, user_id, entity_kind, code_version, mutation_updated_at, mutation
      )
      SELECT record_id, user_id, entity_kind, code_version, updated_at, mutation
      FROM accepted
      ON CONFLICT (record_id, mutation_updated_at) DO NOTHING
      RETURNING record_id
    `;
  }

  function rejectionContextQuery(userID, mutation) {
    const recordID = mutationRecordID(mutation);
    return sql`
      SELECT
        ${deletedProjectPredicate(userID, mutation)} AS deleted_project,
        EXISTS (
          SELECT 1
          FROM permitext_entitlements
          WHERE user_id = ${userID}
            AND lower(plan) = 'pro'
            AND (expires_at IS NULL OR expires_at > CURRENT_TIMESTAMP)
        ) AS active_pro,
        (
          SELECT user_id FROM permitext_user_content_records
          WHERE record_id = ${recordID} LIMIT 1
        ) AS existing_user_id,
        (
          SELECT updated_at FROM permitext_user_content_records
          WHERE record_id = ${recordID} LIMIT 1
        ) AS existing_updated_at,
        (
          SELECT deleted_at FROM permitext_user_content_records
          WHERE record_id = ${recordID} LIMIT 1
        ) AS existing_deleted_at,
        (
          SELECT mutation FROM permitext_user_content_records
          WHERE record_id = ${recordID} LIMIT 1
        ) AS existing_mutation,
        (
          SELECT count(*) FROM permitext_user_content_records
          WHERE user_id = ${userID}
            AND entity_kind = 'savedItem'
            AND deleted_at IS NULL
        )::int AS saved_item_count,
        (
          SELECT count(*) FROM permitext_user_content_records
          WHERE user_id = ${userID}
            AND entity_kind = 'annotation'
            AND deleted_at IS NULL
            AND coalesce(mutation->'annotation'->>'noteBody', '') <> ''
            AND NOT (mutation->'annotation' ? 'tags')
        )::int AS note_count
      WHERE NOT EXISTS (
        SELECT 1 FROM permitext_user_content_records
        WHERE record_id = ${recordID} AND user_id = ${userID} AND mutation = ${JSON.stringify(mutation)}::jsonb
      )
    `;
  }

  function acceptedMutationPredicate(recordID, ownerUserID, mutationJSON) {
    return sql`
      EXISTS (
        SELECT 1
        FROM permitext_user_content_records
        WHERE record_id = ${recordID}
          AND user_id = ${ownerUserID}
          AND mutation = ${mutationJSON}::jsonb
      )
    `;
  }

  function savedItemQuery(userID, mutation) {
    const recordID = mutationRecordID(mutation);
    const { record } = mutationEntry(mutation);
    const ownerUserID = record.userID || userID;
    const mutationJSON = JSON.stringify(mutation);
    const accepted = acceptedMutationPredicate(recordID, ownerUserID, mutationJSON);
    return sql`
      INSERT INTO permitext_saved_items (
        record_id, user_id, code_version, section_id, mutation,
        updated_at, deleted_at, server_version
      )
      SELECT ${recordID}, ${ownerUserID}, ${record.codeVersion}, ${record.sectionID},
        ${mutationJSON}::jsonb, ${updatedAt(record)}::timestamptz,
        ${deletedAt(record)}::timestamptz, 1
      WHERE ${accepted}
      ON CONFLICT (record_id) DO UPDATE SET
        user_id = EXCLUDED.user_id,
        code_version = EXCLUDED.code_version,
        section_id = EXCLUDED.section_id,
        mutation = EXCLUDED.mutation,
        updated_at = EXCLUDED.updated_at,
        deleted_at = EXCLUDED.deleted_at,
        server_version = permitext_saved_items.server_version + 1
      WHERE permitext_saved_items.mutation IS DISTINCT FROM EXCLUDED.mutation
      RETURNING record_id
    `;
  }

  function annotationQuery(userID, mutation) {
    const recordID = mutationRecordID(mutation);
    const { record } = mutationEntry(mutation);
    const ownerUserID = record.userID || userID;
    const mutationJSON = JSON.stringify(mutation);
    const accepted = acceptedMutationPredicate(recordID, ownerUserID, mutationJSON);
    const tagsJSON = record.tags === undefined || record.tags === null ? null : JSON.stringify(record.tags);
    return sql`
      INSERT INTO permitext_annotations (
        record_id, user_id, code_version, section_id, block_id, note_body,
        tags, mutation, updated_at, deleted_at, server_version
      )
      SELECT ${recordID}, ${ownerUserID}, ${record.codeVersion}, ${record.sectionID},
        ${blockID(record.blockID)}, ${record.noteBody ?? null}, ${tagsJSON}::jsonb,
        ${mutationJSON}::jsonb, ${updatedAt(record)}::timestamptz,
        ${deletedAt(record)}::timestamptz, 1
      WHERE ${accepted}
      ON CONFLICT (record_id) DO UPDATE SET
        user_id = EXCLUDED.user_id,
        code_version = EXCLUDED.code_version,
        section_id = EXCLUDED.section_id,
        block_id = EXCLUDED.block_id,
        note_body = EXCLUDED.note_body,
        tags = EXCLUDED.tags,
        mutation = EXCLUDED.mutation,
        updated_at = EXCLUDED.updated_at,
        deleted_at = EXCLUDED.deleted_at,
        server_version = permitext_annotations.server_version + 1
      WHERE permitext_annotations.mutation IS DISTINCT FROM EXCLUDED.mutation
      RETURNING record_id
    `;
  }

  function projectQuery(userID, mutation) {
    const recordID = mutationRecordID(mutation);
    const { record } = mutationEntry(mutation);
    const ownerUserID = record.userID || userID;
    return sql`
      INSERT INTO permitext_projects (
        record_id, user_id, code_version, client_id, local_folder_id, name,
        address, description, folder_type, color_hex, sort_order, mutation,
        updated_at, deleted_at, server_version
      )
      SELECT ${recordID}, ${ownerUserID}, ${record.codeVersion}, ${record.clientID || null},
        ${record.localFolderID || null}, ${record.name ?? null}, ${record.address ?? null},
        ${record.description ?? null}, ${record.folderType || "project"}, ${record.colorHex ?? null}, ${record.sortOrder ?? null},
        accepted_project.mutation, ${updatedAt(record)}::timestamptz,
        ${deletedAt(record)}::timestamptz, 1
      FROM accepted_project
      WHERE TRUE
      ON CONFLICT (record_id) DO UPDATE SET
        user_id = EXCLUDED.user_id,
        code_version = EXCLUDED.code_version,
        client_id = EXCLUDED.client_id,
        local_folder_id = EXCLUDED.local_folder_id,
        name = EXCLUDED.name,
        address = EXCLUDED.address,
        description = EXCLUDED.description,
        folder_type = EXCLUDED.folder_type,
        color_hex = EXCLUDED.color_hex,
        sort_order = EXCLUDED.sort_order,
        mutation = EXCLUDED.mutation,
        updated_at = EXCLUDED.updated_at,
        deleted_at = EXCLUDED.deleted_at,
        server_version = permitext_projects.server_version + 1
      WHERE permitext_projects.mutation IS DISTINCT FROM EXCLUDED.mutation
      RETURNING record_id
    `;
  }

  function projectWriteQuery(userID, mutation, restoring) {
    const { record } = mutationEntry(mutation);
    const preserveFields = !restoring && !deletedAt(record) &&
      ["structuredFacts", "recordsChecklist", "openQuestions"].some(key => !Object.hasOwn(record, key));
    // Both projections and the delta event must publish the accepted, merged row.
    return sql`
      WITH accepted_project AS (${compatibilityQuery(userID, mutation, restoring, preserveFields)}),
           projected_project AS (${projectQuery(userID, mutation)}),
           project_event AS (${eventQuery(userID, mutation, true)})
      SELECT record_id FROM accepted_project
    `;
  }

  function projectSectionQuery(userID, mutation) {
    const recordID = mutationRecordID(mutation);
    const { record } = mutationEntry(mutation);
    const ownerUserID = record.userID || userID;
    const mutationJSON = JSON.stringify(mutation);
    const accepted = acceptedMutationPredicate(recordID, ownerUserID, mutationJSON);
    return sql`
      INSERT INTO permitext_project_items (
        record_id, user_id, code_version, project_client_id, local_folder_id,
        folder_type, section_id, block_id, scope, mutation, updated_at, deleted_at, server_version
      )
      SELECT ${recordID}, ${ownerUserID}, ${record.codeVersion}, ${record.folderClientID || null},
        ${record.localFolderID || null}, ${record.folderType || "project"}, ${record.sectionID}, ${blockID(record.blockID)},
        ${record.scope || null}, ${mutationJSON}::jsonb, ${updatedAt(record)}::timestamptz,
        ${deletedAt(record)}::timestamptz, 1
      WHERE ${accepted}
      ON CONFLICT (record_id) DO UPDATE SET
        user_id = EXCLUDED.user_id,
        code_version = EXCLUDED.code_version,
        project_client_id = EXCLUDED.project_client_id,
        local_folder_id = EXCLUDED.local_folder_id,
        folder_type = EXCLUDED.folder_type,
        section_id = EXCLUDED.section_id,
        block_id = EXCLUDED.block_id,
        scope = EXCLUDED.scope,
        mutation = EXCLUDED.mutation,
        updated_at = EXCLUDED.updated_at,
        deleted_at = EXCLUDED.deleted_at,
        server_version = permitext_project_items.server_version + 1
      WHERE permitext_project_items.mutation IS DISTINCT FROM EXCLUDED.mutation
      RETURNING record_id
    `;
  }

  function commentQuery(userID, mutation) {
    const recordID = mutationRecordID(mutation);
    const { record } = mutationEntry(mutation);
    const ownerUserID = record.userID || userID;
    const mutationJSON = JSON.stringify(mutation);
    const accepted = acceptedMutationPredicate(recordID, ownerUserID, mutationJSON);
    return sql`
      INSERT INTO permitext_comments (
        record_id, user_id, code_version, section_id, block_id, body,
        visibility, mutation, updated_at, deleted_at, server_version
      )
      SELECT ${recordID}, ${ownerUserID}, ${record.codeVersion}, ${record.sectionID},
        ${blockID(record.blockID)}, ${record.body ?? null}, ${record.visibility || "private"},
        ${mutationJSON}::jsonb, ${updatedAt(record)}::timestamptz,
        ${deletedAt(record)}::timestamptz, 1
      WHERE ${accepted}
      ON CONFLICT (record_id) DO UPDATE SET
        user_id = EXCLUDED.user_id,
        code_version = EXCLUDED.code_version,
        section_id = EXCLUDED.section_id,
        block_id = EXCLUDED.block_id,
        body = EXCLUDED.body,
        visibility = EXCLUDED.visibility,
        mutation = EXCLUDED.mutation,
        updated_at = EXCLUDED.updated_at,
        deleted_at = EXCLUDED.deleted_at,
        server_version = permitext_comments.server_version + 1
      WHERE permitext_comments.mutation IS DISTINCT FROM EXCLUDED.mutation
      RETURNING record_id
    `;
  }

  function domainQuery(userID, mutation) {
    const { kind } = mutationEntry(mutation);
    if (kind === "savedItem") return savedItemQuery(userID, mutation);
    if (kind === "annotation") return annotationQuery(userID, mutation);
    if (kind === "projectSection") return projectSectionQuery(userID, mutation);
    if (kind === "comment") return commentQuery(userID, mutation);
    return null;
  }

  function eventQuery(userID, mutation, projectWrite = false) {
    const recordID = mutationRecordID(mutation);
    const { kind, record } = mutationEntry(mutation);
    const ownerUserID = record.userID || userID;
    const mutationJSON = JSON.stringify(mutation);
    const accepted = projectWrite
      ? sql`FROM accepted_project WHERE TRUE`
      : sql`WHERE ${acceptedMutationPredicate(recordID, ownerUserID, mutationJSON)}`;
    return sql`
      INSERT INTO permitext_sync_events (
        record_id, user_id, entity_kind, code_version, mutation_updated_at, mutation
      )
      SELECT ${recordID}, ${ownerUserID}, ${kind}, ${record.codeVersion || null},
        ${updatedAt(record)}::timestamptz, ${projectWrite ? sql`accepted_project.mutation` : sql`${mutationJSON}::jsonb`}
      ${accepted}
      ON CONFLICT (record_id, mutation_updated_at) DO NOTHING
      RETURNING event_id
    `;
  }

  async function pushContinuity(userID, incomingMutation) {
    const recordID = mutationRecordID(incomingMutation);
    for (let attempt = 1; attempt <= 10; attempt += 1) {
      const existingRows = await sql`
        SELECT user_id, mutation, server_version
        FROM permitext_user_content_records
        WHERE record_id = ${recordID}
        LIMIT 1
      `;
      const existingRow = existingRows[0] || null;
      if (existingRow && existingRow.user_id !== userID) {
        return {
          accepted: false,
          reason: {
            code: "RECORD_OWNERSHIP_MISMATCH",
            message: "This sync record belongs to a different Per Codes account."
          }
        };
      }

      const existingMutation = existingRow ? safeJSON(existingRow.mutation, null) : null;
      const newestTimestamp = Math.max(
        Date.parse(existingMutation?.continuity?.updatedAt || "") || 0,
        Date.parse(incomingMutation?.continuity?.updatedAt || "") || 0
      );
      const mergedAt = new Date(Math.max(Date.now(), newestTimestamp + 1)).toISOString();
      const mergedMutation = existingMutation
        ? mergeContinuityMutations(existingMutation, incomingMutation, { mergedAt })
        : incomingMutation;

      if (
        existingMutation &&
        canonicalJSONString(existingMutation) === canonicalJSONString(mergedMutation)
      ) {
        return { accepted: true };
      }

      let acceptedRows;
      try {
        [, acceptedRows] = await sql.transaction([
          syncEventLock(sql, userID),
          continuityCompatibilityQuery(userID, mergedMutation, Number(existingRow?.server_version || 0))
        ]);
      } catch (error) {
        if (error?.code === "40001") continue;
        throw error;
      }
      if (acceptedRows?.length) {
        return { accepted: true };
      }
    }

    return {
      accepted: false,
      reason: {
        code: "CONTINUITY_RETRY_EXHAUSTED",
        message: "Reading history changed repeatedly during sync. Retry to merge the latest activity."
      }
    };
  }

  async function push(userID, mutations, recoveryBatch = null, deleteInput = null, recoveryRemainder = null, recoveryExpected = null, {projectTrashOnly = false} = {}) {
    const hasEvidenceRemoval = mutations.some(({ projectSection }) => projectSection?.evidenceRemovalID);
    const ids = mutations.flatMap(({ projectSection, project }) => {
      if (project?.structuredFactKeys) return [project.id];
      return !hasEvidenceRemoval && projectSection && !projectSection.deletedAt ? [projectSection.id] : [];
    });
    if (hasEvidenceRemoval && !ids.length) {
      for (let attempt = 1; ; attempt++) {
        try {
          return await writeBatch(userID, mutations, null, null, null, null, null, projectTrashOnly);
        } catch (error) {
          if (!["22012", "40001"].includes(error?.code) || attempt >= 3) throw error;
        }
      }
    }
    if (!ids.length || recoveryBatch || deleteInput) {
      return writeBatch(userID, mutations, recoveryBatch, deleteInput, recoveryRemainder, recoveryExpected, null, projectTrashOnly);
    }
    // Merge excerpts and fact edits against the same snapshot used by the write,
    // projections, and sync events. Retry if another device changed that snapshot.
    const records = sql`FROM permitext_user_content_records
      WHERE user_id = ${userID} AND record_id IN (SELECT jsonb_array_elements_text(${JSON.stringify(ids)}::jsonb))`;
    for (let attempt = 1; ; attempt++) {
      const rows = await sql`SELECT record_id, mutation, server_version ${records}`;
      const previous = new Map(rows.map(row => [row.record_id, safeJSON(row.mutation, {})]));
      const versions = Object.fromEntries(rows.map(row => [row.record_id, Number(row.server_version)]));
      const factRejections = {};
      const merged = mutations.flatMap(mutation => {
        if (!hasEvidenceRemoval && mutation.projectSection && !mutation.projectSection.deletedAt) {
          return [{ projectSection: mergeProjectSectionSelection(
            previous.get(mutation.projectSection.id)?.projectSection, mutation.projectSection
          ) }];
        }
        if (!mutation.project?.structuredFactKeys) return [mutation];
        const { id } = mutation.project;
        const current = previous.get(id)?.project;
        const { project, rejection } = materializeProjectFactEdit(current, mutation.project);
        if (!rejection) return [{ project }];
        factRejections[id] = current?.deletedAt ? deletedProjectWriteReason : rejection;
        return [];
      });
      const guard = sql`SELECT 1 / CASE WHEN (SELECT COALESCE(jsonb_object_agg(record_id, server_version), '{}'::jsonb)
        ${records}) = ${JSON.stringify(versions)}::jsonb THEN 1 ELSE 0 END AS selection_snapshot_guard`;
      try {
        const result = await writeBatch(userID, merged, null, null, null, null, guard, projectTrashOnly);
        return {
          ...result,
          rejectedMutationIDs: [...result.rejectedMutationIDs, ...Object.keys(factRejections)],
          rejectionReasons: { ...result.rejectionReasons, ...factRejections }
        };
      } catch (error) {
        if (!["22012", "40001"].includes(error?.code) || attempt >= 3) throw error;
      }
    }
  }

  async function writeBatch(userID, mutations, recoveryBatch, deleteInput, recoveryRemainder, recoveryExpected, selectionGuard = null, projectTrashOnly = false) {
    let deletePlan = null;
    let cascade = [];
    const nativeEvidenceRemoval = mutations.some(({projectSection}) => projectSection?.evidenceRemovalID);
    let acknowledgedEvidenceActions = [];
    let evidenceActionWrites = [];
    let evidenceUndoSources = [];
    const needsRecovery = nativeEvidenceRemoval || deleteInput || recoveryBatch || mutations.some(m => m.codeVersionClear || Object.values(m).some(r => r?.deletedAt || (m.annotation && !String(r?.noteBody || "").trim())));
    let original = [], expectedEvent = 0, capturedBatches = [], skipped = 0;
    if (needsRecovery) {
      // Native Remove and Undo affect only membership links for the specified sections.
      // Projects and collection clears are also needed to resolve legacy IDs and visibility.
      const onlyEvidenceActions = nativeEvidenceRemoval && mutations.every(m => m.projectSection?.evidenceRemovalID);
      const sectionIDs = mutations.flatMap(m => m.projectSection ? [String(m.projectSection.sectionID)] : []);
      const snapshots = [
        onlyEvidenceActions
          ? sql`SELECT mutation FROM permitext_user_content_records WHERE user_id = ${userID}
                AND (entity_kind IN ('project', 'codeVersionClear') OR (entity_kind = 'projectSection'
                  AND mutation->'projectSection'->>'sectionID' IN (SELECT jsonb_array_elements_text(${JSON.stringify(sectionIDs)}::jsonb))))`
          : sql`SELECT mutation FROM permitext_user_content_records WHERE user_id = ${userID}`,
        sql`SELECT COALESCE(MAX(event_id),0)::bigint AS latest_event_id FROM permitext_sync_events WHERE user_id = ${userID}`
      ];
      if (mutations.some(({projectSection}) => projectSection?.evidenceRemovalID && !projectSection.deletedAt)) {
        const removalIDs = mutations.flatMap(({projectSection}) =>
          projectSection?.evidenceRemovalID && !projectSection.deletedAt ? [projectSection.evidenceRemovalID] : []);
        snapshots.push(sql`SELECT batch FROM permitext_content_trash WHERE user_id = ${userID} AND expires_at > CURRENT_TIMESTAMP
          AND EXISTS (SELECT 1 FROM jsonb_array_elements(batch->'records') item
            WHERE item->>'evidenceRemovalID' IN (SELECT jsonb_array_elements_text(${JSON.stringify(removalIDs)}::jsonb)))`);
      }
      const [rows, events, trashRows = []] = await sql.transaction(snapshots, {isolationLevel:"RepeatableRead",readOnly:true});
      original = rows.map(row => safeJSON(row.mutation,{}));
      expectedEvent = Number(events[0]?.latest_event_id || 0);
      if (nativeEvidenceRemoval) {
        const originalMutations = new Set(mutations);
        const plan = planProjectEvidenceRemovals(userID, original, mutations, trashRows.map(row => safeJSON(row.batch, {})));
        acknowledgedEvidenceActions = plan.additionalAcceptedIDs;
        evidenceActionWrites = plan.mutations.filter(mutation => !originalMutations.has(mutation));
        evidenceUndoSources = plan.usedTrashEntries;
        mutations = plan.mutations;
      }
      if (deleteInput) {
        deletePlan = planSavedEvidenceDelete(userID, original, deleteInput);
        mutations = deletePlan.mutations;
      }
      if (recoveryBatch) {
        const plan = restoreTrash(recoveryBatch, original);
        const removedLinks = new Map(original.flatMap(({projectSection}) =>
          projectSection?.deletedAt ? [[projectSection.id, projectSection]] : []));
        mutations = plan.mutations.map(mutation => mutation.projectSection
          ? {projectSection: mergeProjectSectionSelection(removedLinks.get(mutation.projectSection.id), mutation.projectSection)}
          : mutation);
        skipped = plan.skipped;
      } else {
        cascade = workspaceContentRetirements(userID, original, mutations);
        mutations = [...mutations, ...cascade];
        if (deletePlan) deletePlan.mutations = mutations;
        capturedBatches = projectTrashOnly ? captureProjectTrashBatches(userID, original, mutations)
          : [captureTrash(userID, original, mutations)].filter(Boolean);
      }
    }
    const continuityMutations = mutations.filter(({ continuity }) => Boolean(continuity));
    const standardMutations = mutations.filter(({ continuity }) => !continuity);
    const queries = [syncEventLock(sql, userID)];
    if (selectionGuard) queries.push(selectionGuard);
    if (needsRecovery) {
      queries.push(sql`SELECT 1 / CASE WHEN (SELECT COALESCE(MAX(event_id),0) FROM permitext_sync_events WHERE user_id = ${userID}) = ${expectedEvent} THEN 1 ELSE 0 END AS recovery_guard`);
    }
    if (recoveryBatch) {
      queries.push(sql`SELECT 1 / CASE WHEN EXISTS(SELECT 1 FROM permitext_content_trash WHERE user_id = ${userID} AND id = ${recoveryBatch.id} AND expires_at > CURRENT_TIMESTAMP AND batch = ${JSON.stringify(recoveryExpected || recoveryBatch)}::jsonb) THEN 1 ELSE 0 END AS trash_guard`);
    }
    for (const source of evidenceUndoSources) {
      queries.push(sql`SELECT 1 / CASE WHEN EXISTS(
        SELECT 1 FROM permitext_content_trash WHERE user_id = ${userID} AND id = ${source.id}
          AND expires_at > CURRENT_TIMESTAMP AND batch = ${JSON.stringify(source)}::jsonb
      ) THEN 1 ELSE 0 END AS evidence_undo_guard`);
    }
    const acceptanceIndexes = [];
    const rejectionContextIndexes = [];
    for (const mutation of standardMutations) {
      acceptanceIndexes.push(queries.length);
      const restoring = Boolean(recoveryBatch || deleteInput) || cascade.includes(mutation);
      if (mutation.project) {
        queries.push(projectWriteQuery(userID, mutation, restoring));
      } else {
        queries.push(compatibilityQuery(userID, mutation, restoring));
        const recordQuery = domainQuery(userID, mutation);
        if (recordQuery) queries.push(recordQuery);
        queries.push(eventQuery(userID, mutation));
      }
      rejectionContextIndexes.push(queries.length);
      queries.push(rejectionContextQuery(userID, mutation));
    }
    for (const captured of capturedBatches) {
      // Keep snapshots only for changes actually accepted in this transaction.
      const candidates = captured.records.map(item => ({...item, triggers: standardMutations.filter(mutation =>
        captureTrash(userID, [{[item.kind]: item.record}], [mutation]) !== null
      )}));
      const {records, ...metadata} = captured;
      queries.push(sql`INSERT INTO permitext_content_trash(id,user_id,batch,expires_at)
        SELECT ${captured.id}, ${userID}, ${JSON.stringify(metadata)}::jsonb || jsonb_build_object(
          'records', jsonb_agg(candidate - 'triggers'), 'title', count(*)::text || ' deleted items'
        ), ${captured.expiresAt}::timestamptz
        FROM jsonb_array_elements(${JSON.stringify(candidates)}::jsonb) candidate
        WHERE EXISTS (
          SELECT 1 FROM jsonb_array_elements(candidate->'triggers') trigger_mutation
          JOIN permitext_user_content_records accepted ON accepted.user_id = ${userID} AND accepted.mutation = trigger_mutation
        ) HAVING count(*) > 0 ON CONFLICT(id) DO NOTHING`);
    }
    if (recoveryBatch || deleteInput || cascade.length || evidenceActionWrites.length) {
      // A rejected restore or batch deletion must roll back every write.
      const guardedWrites = recoveryBatch || deleteInput || cascade.length ? standardMutations : evidenceActionWrites;
      for (const mutation of guardedWrites) queries.push(sql`SELECT 1 / CASE WHEN EXISTS(
        SELECT 1 FROM permitext_user_content_records WHERE user_id = ${userID}
        AND record_id = ${mutationRecordID(mutation)} AND mutation = ${JSON.stringify(mutation)}::jsonb
      ) THEN 1 ELSE 0 END AS restore_guard`);
      if (recoveryBatch) {
        if (recoveryRemainder) queries.push(sql`UPDATE permitext_content_trash SET batch = ${JSON.stringify(recoveryRemainder)}::jsonb WHERE user_id = ${userID} AND id = ${recoveryBatch.id}`);
        else queries.push(sql`DELETE FROM permitext_content_trash WHERE user_id = ${userID} AND id = ${recoveryBatch.id}`);
      }
    }
    if (needsRecovery) queries.push(sql`DELETE FROM permitext_content_trash WHERE user_id = ${userID} AND expires_at <= CURRENT_TIMESTAMP`);
    let results;
    for (let attempt = 1; attempt <= 3; attempt += 1) {
      try {
        results = await sql.transaction(queries, { isolationLevel: "Serializable" });
        break;
      } catch (error) {
        if (error?.code !== "40001" || attempt === 3) throw error;
      }
    }
    const acceptedMutationIDs = [...acknowledgedEvidenceActions];
    const rejectedMutationIDs = [];
    const rejectionReasons = {};
    standardMutations.forEach((mutation, index) => {
      const recordID = mutationRecordID(mutation);
      if (results[acceptanceIndexes[index]]?.length) acceptedMutationIDs.push(recordID);
      else {
        rejectedMutationIDs.push(recordID);
        rejectionReasons[recordID] = postgresMutationRejectionReason({
          userID,
          mutation,
          context: results[rejectionContextIndexes[index]]?.[0] || {}
        });
      }
    });

    for (const mutation of continuityMutations) {
      const recordID = mutationRecordID(mutation);
      const result = await pushContinuity(userID, mutation);
      if (result.accepted) {
        acceptedMutationIDs.push(recordID);
      } else {
        rejectedMutationIDs.push(recordID);
        rejectionReasons[recordID] = result.reason;
      }
    }

    const [finalLatestRows, finalEntitlementRows] = await sql.transaction([
      sql`
        SELECT COALESCE(MAX(event_id), 0)::bigint AS latest_event_id
        FROM permitext_sync_events WHERE user_id = ${userID}
      `,
      sql`
        SELECT entitlement FROM permitext_entitlements WHERE user_id = ${userID} LIMIT 1
      `
    ], { isolationLevel: "RepeatableRead", readOnly: true });
    return {
      acceptedMutationIDs,
      rejectedMutationIDs,
      rejectionReasons,
      ...(deletePlan ? deletePlan : {}),
      skippedCount: skipped,
      latestEventID: Number(finalLatestRows?.[0]?.latest_event_id || 0),
      entitlement: finalEntitlementRows?.[0]?.entitlement
        ? safeJSON(finalEntitlementRows[0].entitlement, null)
        : null
    };
  }

  async function pull(userID, { since, sinceEventID }) {
    const hasEventCursor = Number.isSafeInteger(sinceEventID) && sinceEventID >= 0;
    let filteredQuery;
    if (hasEventCursor) {
      filteredQuery = sql`
        SELECT records.mutation,
          (
            SELECT MAX(events.event_id)::bigint
            FROM permitext_sync_events AS events
            WHERE events.user_id = ${userID}
              AND events.record_id = records.record_id
          ) AS server_event_id
        FROM permitext_user_content_records AS records
        WHERE records.user_id = ${userID}
          AND EXISTS (
            SELECT 1 FROM permitext_sync_events AS events
            WHERE events.user_id = ${userID}
              AND events.record_id = records.record_id
              AND events.event_id > ${sinceEventID}
          )
        ORDER BY records.record_id
      `;
    } else if (Number.isFinite(since)) {
      filteredQuery = sql`
        SELECT records.mutation,
          (
            SELECT MAX(events.event_id)::bigint
            FROM permitext_sync_events AS events
            WHERE events.user_id = ${userID}
              AND events.record_id = records.record_id
          ) AS server_event_id
        FROM permitext_user_content_records AS records
        WHERE records.user_id = ${userID}
          AND records.updated_at > ${new Date(since).toISOString()}::timestamptz
        ORDER BY records.record_id
      `;
    } else {
      filteredQuery = sql`
        SELECT records.mutation,
          (
            SELECT MAX(events.event_id)::bigint
            FROM permitext_sync_events AS events
            WHERE events.user_id = ${userID}
              AND events.record_id = records.record_id
          ) AS server_event_id
        FROM permitext_user_content_records AS records
        WHERE records.user_id = ${userID} ORDER BY records.record_id
      `;
    }

    const [filteredRows, dependencyRows, latestRows, entitlementRows] = await sql.transaction([
      filteredQuery,
      sql`
        SELECT records.mutation,
          (
            SELECT MAX(events.event_id)::bigint
            FROM permitext_sync_events AS events
            WHERE events.user_id = ${userID}
              AND events.record_id = records.record_id
          ) AS server_event_id
        FROM permitext_user_content_records AS records
        WHERE records.user_id = ${userID}
          AND records.entity_kind = 'project'
          AND EXISTS (
            SELECT 1 FROM permitext_user_content_records AS sections
            WHERE sections.user_id = ${userID}
              AND sections.entity_kind = 'projectSection'
              AND (
                NULLIF(sections.mutation->'projectSection'->>'folderClientID', '') IN
                  (records.mutation->'project'->>'clientID', records.mutation->'project'->>'id')
                OR (
                  sections.code_version IS NOT DISTINCT FROM records.code_version
                  AND NULLIF(sections.mutation->'projectSection'->>'folderClientID', '') IS NULL
                  AND 'legacy-project-' || (sections.mutation->'projectSection'->>'localFolderID') =
                    COALESCE(NULLIF(records.mutation->'project'->>'clientID', ''),
                      NULLIF(records.mutation->'project'->>'id', ''),
                      'legacy-project-' || (records.mutation->'project'->>'localFolderID'))
                )
              )
              AND (
                (${hasEventCursor} AND EXISTS (
                  SELECT 1 FROM permitext_sync_events AS changed
                  WHERE changed.user_id = ${userID}
                    AND changed.record_id = sections.record_id
                    AND changed.event_id > ${Number.isSafeInteger(sinceEventID) ? sinceEventID : 0}
                ))
                OR (
                  ${!hasEventCursor && Number.isFinite(since)}
                  AND sections.updated_at > ${Number.isFinite(since) ? new Date(since).toISOString() : '1970-01-01T00:00:00.000Z'}::timestamptz
                )
              )
          )
        ORDER BY records.record_id
      `,
      sql`
        SELECT COALESCE(MAX(event_id), 0)::bigint AS latest_event_id
        FROM permitext_sync_events WHERE user_id = ${userID}
      `,
      sql`
        SELECT entitlement FROM permitext_entitlements WHERE user_id = ${userID} LIMIT 1
      `
    ], { isolationLevel: "RepeatableRead", readOnly: true });

    return {
      mutations: filteredRows.map((row) => mutationWithServerEventID(safeJSON(row.mutation, {}), row.server_event_id)),
      // Resolve only parents of changed projectSections. Metadata-only pulls
      // return no dependency rows, including no full Project records.
      allMutations: [...filteredRows, ...dependencyRows]
        .map((row) => mutationWithServerEventID(safeJSON(row.mutation, {}), row.server_event_id)),
      latestEventID: Number(latestRows[0]?.latest_event_id || 0),
      entitlement: entitlementRows[0]?.entitlement
        ? safeJSON(entitlementRows[0].entitlement, null)
        : null
    };
  }

  async function trashAction(userID, action, id, projectID = null) {
    if (action === "inspect") {
      const rows = await sql`SELECT batch FROM permitext_content_trash WHERE user_id = ${userID} AND id = ${id} AND expires_at > CURRENT_TIMESTAMP`;
      if (!rows.length) throw new Error("Trash entry is unavailable or expired.");
      const batch = trashBatchForWorkspace(safeJSON(rows[0].batch, {}), projectID);
      if (!batch) throw new Error('Trash entry is unavailable in this workspace.');
      return {entry: trashContents(batch)};
    }
    let restoredCount = 0, skippedCount = 0;
    if (action === "restore") {
      const rows = await sql`SELECT batch FROM permitext_content_trash WHERE user_id = ${userID} AND id = ${id} AND expires_at > CURRENT_TIMESTAMP`;
      if (!rows.length) throw new Error("Trash entry is unavailable or expired.");
      const originalBatch = safeJSON(rows[0].batch, null);
      const batch = trashBatchForWorkspace(originalBatch, projectID);
      if (!batch) throw new Error('Trash entry is unavailable in this workspace.');
      const result = await push(userID, [], batch, null, trashBatchWithoutWorkspace(originalBatch, projectID), originalBatch);
      restoredCount = result.acceptedMutationIDs.length;
      skippedCount = result.skippedCount;
    } else if (action === 'purge' || action === 'empty') {
      const targets = action === 'purge'
        ? await sql`SELECT batch FROM permitext_content_trash WHERE user_id = ${userID} AND id = ${id}`
        : await sql`SELECT batch FROM permitext_content_trash WHERE user_id = ${userID}`;
      let found = false;
      for (const row of targets) {
        const batch = safeJSON(row.batch, {});
        if (!trashBatchForWorkspace(batch, projectID)) continue;
        found = true;
        const remainder = trashBatchWithoutWorkspace(batch, projectID);
        const result = remainder
          ? await sql`UPDATE permitext_content_trash SET batch = ${JSON.stringify(remainder)}::jsonb WHERE user_id = ${userID} AND id = ${batch.id} AND batch = ${JSON.stringify(batch)}::jsonb RETURNING id`
          : await sql`DELETE FROM permitext_content_trash WHERE user_id = ${userID} AND id = ${batch.id} AND batch = ${JSON.stringify(batch)}::jsonb RETURNING id`;
        if (!result.length) throw new Error('Trash changed. Refresh and retry.');
      }
      if (action === 'purge' && !found) throw new Error('Trash entry is unavailable in this workspace.');
    }
    await sql`DELETE FROM permitext_content_trash WHERE user_id = ${userID} AND expires_at <= CURRENT_TIMESTAMP`;
    const rows = await sql`SELECT batch FROM permitext_content_trash WHERE user_id = ${userID} ORDER BY expires_at DESC`;
    return {entries:rows.map(row => trashBatchForWorkspace(safeJSON(row.batch,{}), projectID)).filter(Boolean).map(trashSummary),restoredCount,skippedCount};
  }
  async function deleteSavedEvidence(userID, input) {
    for (let attempt = 1; attempt <= 3; attempt += 1) {
      try { return await push(userID, [], null, input); }
      catch (error) {
        // Re-read and rebuild the plan after a competing sync write. Never retry
        // stale final-destination decisions against a different snapshot.
        if (!["22012", "40001"].includes(error?.code) || attempt === 3) throw error;
      }
    }
  }
  return { push, pull, trashAction, deleteSavedEvidence };
}
