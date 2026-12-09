# Permitext Deferred Features

This register preserves working capabilities that are intentionally outside the
release-critical workflow. A deferred feature must remain recoverable unless a
separate entry documents a concrete technical reason for deletion.

## Status meanings

- **Hidden**: preserved, but unavailable through normal release navigation.
- **Frozen**: preserved and maintained for compatibility, with no new product
  development planned during the current release cycle.
- **Disabled**: execution is blocked as well as hidden.
- **Deleted**: implementation or data was removed for a documented technical
  reason.

## Removed client screens

| Screen | Removal and retained data |
| --- | --- |
| Project dashboards and activity feeds | The old web Project detail column and the iOS organization hub had no navigation callers. Their renderers and activity feeds were removed. Project history records and Coordination thread activity remain available to their existing data consumers. Older Project information drafts can be downloaded from Pending changes. |
| Web Firm Settings | The organization administration renderer had no caller and the feature is retired. The server compatibility routes, stored membership records, and firm data used by historical reports remain. |
| Notebook Questions and Checklist editor | The editor had no caller after Notes moved to the document editor. Existing question text, note synchronization, offline recovery, and report formatting remain supported. |
| Assistant evidence split pane | The renderer built a duplicate evidence tree even though its pane was always hidden. The conversation retains inline sources and shows source refresh warnings beside the thread. |

## Workboard

| Field | Decision |
| --- | --- |
| Status | Hidden and frozen |
| Deferred on | 2026-08-11 |
| Product reason | Workboard is not required for the release-critical Project -> Ask -> Research -> Evidence -> Conclusion -> Save -> Export workflow. |
| Web release surface | Hide the top-toolbar entry point, do not restore Workboard columns in ordinary workspaces, and omit Workboard from Notebook and Code Decision legacy-source navigation. |
| iOS release surface | Already hidden: there is no Workboard editor, preview, Project Hub section, or capability promotion in the current SwiftUI views. |
| Preserved web implementation | `permitext-sync-server/src/workboard.jsx`, Workboard styles/assets, detached-window support, local IndexedDB records, server sync routes, private assets, and flattened previews. |
| Preserved iOS implementation | Workboard record decoding, sync compatibility, Project foundation preview models, diagnostics, and backend transport support. |
| Preserved downstream compatibility | Existing Workboard records, images, previews, immutable report sources, account deletion coverage, and sync-conflict recovery. |
| Development state | Freeze feature development except for security, privacy, data integrity, compatibility, or restoration work. |
| Restore | Set the centralized web release visibility for `workboard` to `true`, restore the toolbar button to the default toolbar order, then re-verify web navigation, persisted workspace restoration, detached windows, sync, report previews, and the intended iOS presentation. |
| Delete only if | A migration or dependency removal provides a concrete technical reason and includes an explicit data-retention/export plan. |

### Verification required while deferred

- Workboard does not appear in ordinary web navigation or Project workflows.
- Previously open Workboard columns do not return in an ordinary workspace.
- Workboard code, stored records, previews, and report compatibility remain intact.
- iOS does not advertise or display Workboard, while existing records still
  decode safely and account deletion language remains accurate.

## Research history management controls

| Field | Decision |
| --- | --- |
| Status | Deletion restored in Assistant History locally on 2026-11-07; other management remains hidden |
| Deferred on | 2026-08-11 |
| Product reason | The release-critical Previous chats list needs only the original question and creation date. Per-chat renaming, deletion, Project reassignment, and Code Decision linking add management choices before reopening Research. |
| Web release surface | Assistant History provides per-chat deletion, selection for bulk deletion, and access to hidden conversations. Reviewed permanent deletion uses the existing preview/token endpoints and keeps saved copies in Notes and Reports. Data & Recovery no longer duplicates conversation management. Per-chat rename, Project assignment, and active-decision linking remain behind the release visibility boundary. |
| Preserved implementation | Keep all existing rename, delete, Project assignment, and Code Decision linking handlers, routes, authorization, persistence, and UI construction behind the centralized release visibility boundary. |
| Preserved data | Conversation titles, Project links, Code Decision links, messages, sources, and timestamps remain unchanged. Existing conversations derive their original question from the first user message when a stored starter question is absent. |
| Restore | Set `releaseSurfaceVisibility.researchHistoryManagement` to `true`, then re-verify per-chat actions, Project assignment, Code Decision linking, keyboard focus, and narrow-column layout. |
| Delete only if | A replacement management workflow is shipped with an explicit migration and data-retention plan. |

## Research conversation evidence pane

| Field | Decision |
| --- | --- |
| Status | Deleted client pane |
| Deferred on | 2026-08-11 |
| Product reason | The separate evidence pane, expand-all control, and resizable split duplicate evidence details already available with the Research answer and interrupt the release-critical conversation flow. |
| Web release surface | Use the full column for the conversation. Show source refresh warnings and answer sources there. |
| Preserved implementation | Evidence assembly, passage rendering in the conversation, and source inspection from the answer. |
| Preserved data | Selected and automatically retrieved evidence, citations, source snapshots, code-basis metadata, and immutable Research answer records remain unchanged. |
| Restore | A new evidence panel would need a new implementation and a separate product decision. |

## Firm and collaboration compatibility

| Field | Decision |
| --- | --- |
| Status | Retired from the product; hidden and frozen for stored-data compatibility |
| Deferred on | 2026-08-11 |
| Product reason | The owner decided Permitext will not offer firm administration or collaboration. Dormant readers remain only so legacy records can be retained, exported, or deleted safely. |
| Web release surface | Hide the Firm & Collaboration Settings card and do not load its organization administration UI during ordinary Settings rendering. |
| iOS release surface | Hide the Firm & Collaboration Settings card, do not load organization lists for that card, and do not route firm invitation links into a hidden Settings workflow. |
| Preserved web implementation | Legacy server routes, firm controls for historical reports, and shared-record access checks. The unreachable Settings renderer and invitation startup routing were removed. |
| Preserved iOS implementation | Organization models, backend transport, invitation parsing and acceptance for compatibility, offline snapshots, and report provenance. The unreachable organization hub was removed. |
| Preserved data | Existing organizations, memberships, invitations, shared Projects, collaboration records, reports, and account-deletion coverage remain unchanged. |
| Restore | No product restoration is planned. Any future access must be limited to an explicit legacy export, migration, or deletion tool and reviewed as a new product decision. |
| Delete only if | A replacement collaboration model is shipped with explicit membership, shared-record, invitation, retention, and export migrations. |

## Coordination

| Field | Decision |
| --- | --- |
| Status | Hidden and frozen |
| Deferred on | 2026-08-12 |
| Product reason | Coordination requests, assignments, and review-thread columns are outside the release-critical Project -> Ask -> Research -> Evidence -> Conclusion -> Save -> Export workflow. |
| Web release surface | Hide the Project Coordination tool, Project summary, Notebook and evidence-review entry points, Report action, and persisted Coordination columns. Direct open calls are blocked while hidden. |
| iOS release surface | Omit Coordination from Project navigation and Project Search. |
| Preserved web implementation | Keep Coordination panes, composer, threads, statuses, comments, permissions, routes, sync, and compatibility adapters behind `releaseSurfaceVisibility.coordination`. |
| Preserved iOS implementation | Coordination models, snapshot decoding, transport, and legacy Notebook visibility rules. |
| Preserved data | Existing requests, responses, assignees, statuses, linked targets, timestamps, and activity records remain unchanged. |
| Restore | Verify the web panes and add a current iOS entry point before offering Coordination again. Verify persisted records, permissions, thread transitions, linked records, and cross-platform behavior. |
| Delete only if | A replacement review workflow ships with an explicit migration and retention/export plan for existing Coordination records. |
