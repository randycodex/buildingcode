#!/usr/bin/env python3
"""Exercise production Search session persistence in fresh actor instances."""
from pathlib import Path
import subprocess
import tempfile
ROOT = Path(__file__).resolve().parents[2]
source = (ROOT / 'NYC CC APP/permitext/Views/SearchView.swift').read_text()
model = source[source.index('struct SearchSessionSnapshot:'):source.index('struct SearchReaderRoute:')]
cache = (ROOT / 'NYC CC APP/permitext/Data/ProjectHubOfflineCache.swift').read_text()
cache = cache[:cache.index('enum NativePrivateCachePolicy')]
cache += '\nenum ResearchQuestionAttempt { static let cacheScope = "research-question-attempt" }\n'
# Only id and version are used by the cache's unrelated notebook overload.
cache += 'struct NotebookCard: Codable, Sendable { let id: String; let version: Int }\n'
harness = r'''
@main struct Contract {
 static func workspace(_ account: String, _ project: String? = nil) -> SearchWorkspaceScope {
  SearchWorkspaceScope(accountID: account, projectID: project)
 }
 static func main() async throws {
  precondition(!SearchSessionSnapshot.canRestoreQuery(original: "", current: "", originalGeneration: 0, currentGeneration: 2), "Type then clear must defeat stale restoration")
  precondition(SearchSessionSnapshot.canRestoreQuery(original: "", current: "", originalGeneration: 0, currentGeneration: 0))
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let cache = ProjectHubOfflineCache(directoryURL: directory)
  let store = SearchSessionPersistence(cache: cache)
  var concrete = SearchSessionSnapshot(); concrete.query = "concrete"
  concrete.resultPositionID = "2022:261"; concrete.selectedResultIdentity = "2022:261"
  concrete.codeSectionIDs = [1]; concrete.selectedResultID = 261; concrete.historyPositionID = "last"
  let persisted = SearchSessionSnapshot(query: "concrete", resultPositionID: "2022:261", historyPositionID: "last")
  await store.save(concrete, scope: workspace("A"), revision: 1)
  let fresh = SearchSessionPersistence(cache: cache)
  let restored = await fresh.load(scope: workspace("A"))
  precondition(restored == persisted, "Restore query and positions without transient selections or filters")
  let other = await fresh.load(scope: workspace("B"))
  let guest = await fresh.load(scope: workspace("permitext-signed-out-search"))
  precondition(other.query.isEmpty && guest.query.isEmpty, "Account/guest isolation")
  var newer = concrete; newer.query = "steel"
  await store.save(newer, scope: workspace("A", "project-one"), revision: 2, flushImmediately: true)
  let project = await fresh.load(scope: workspace("A", "project-one"))
  let unrelated = await fresh.load(scope: workspace("A", "project-two"))
  let library = await fresh.load(scope: workspace("A"))
  precondition(project.query == "steel" && project.selectedResultID == nil && unrelated.query.isEmpty && library == persisted, "Project/library isolation")
  await store.save(newer, scope: workspace("A"), revision: 3)
  await store.save(concrete, scope: workspace("A"), revision: 2)
  let ordered = await fresh.load(scope: workspace("A"))
  precondition(ordered.query == "steel", "Late older request cannot overwrite newer")
  await store.save(SearchSessionSnapshot(), scope: workspace("A"), revision: 4)
  let cleared = await fresh.load(scope: workspace("A"))
  precondition(cleared.query.isEmpty, "Empty query persists")
  await store.save(concrete, scope: workspace("B"), revision: 5)
  try cache.removeAccount(accountID: "B")
  await store.save(newer, scope: workspace("B"), revision: 6)
  let deleted = await fresh.load(scope: workspace("B"))
  precondition(deleted.query.isEmpty, "Deleted account cannot restore or recreate state")
  let writer = Task { await store.save(concrete, scope: workspace("C"), revision: 7) }
  try await Task.sleep(for: .milliseconds(20))
  await store.flush()
  let flushed = await fresh.load(scope: workspace("C"))
  precondition(flushed == persisted, "Lifecycle flush persists pending snapshot")
  await writer.value
  let burstOld = Task { await store.save(concrete, scope: workspace("D"), revision: 8) }
  try await Task.sleep(for: .milliseconds(20))
  let burstNew = Task { await store.save(newer, scope: workspace("D"), revision: 9) }
  await burstOld.value; await burstNew.value
  let burst = await fresh.load(scope: workspace("D"))
  precondition(burst.query == "steel", "Coalesced burst preserves newest snapshot")
  let deletedPending = Task { await store.save(concrete, scope: workspace("E"), revision: 10) }
  try await Task.sleep(for: .milliseconds(20))
  try cache.removeAccount(accountID: "E")
  let pendingDeleted = await store.load(scope: workspace("E"))
  precondition(pendingDeleted.query.isEmpty, "Tombstone defeats pending in-memory snapshot")
  await deletedPending.value
  await store.save(newer, scope: workspace("F"), revision: 12, flushImmediately: true)
  await store.save(concrete, scope: workspace("F"), revision: 11)
  let immediate = await fresh.load(scope: workspace("F"))
  precondition(immediate.query == "steel", "Immediate lifecycle write defeats older queued save")
  let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)!
  for case let url as URL in enumerator.allObjects where url.pathExtension == "json" {
   try Data("not json".utf8).write(to: url)
  }
  let corrupt = await fresh.load(scope: workspace("A"))
  precondition(corrupt.query.isEmpty, "Corrupt cache safely falls back")
  await MainActor.run {
   RunningSearchSessions.snapshots[workspace("A")] = concrete
   RunningSearchSessions.remove(accountID: "A")
   precondition(RunningSearchSessions.snapshots[workspace("A")] == nil)
   precondition(RunningSearchSessions.deletionGenerations["A"] == 1)
  }
  print("Production Search session persistence checks passed")
 }
}
'''
with tempfile.TemporaryDirectory(prefix='permitext-session-') as tmp:
    path = Path(tmp)
    swift = path / 'contract.swift'
    swift.write_text('import Foundation\n' + cache + '\n' + model + '\n' + harness)
    subprocess.run(['swiftc', '-parse-as-library', '-swift-version', '6', str(swift), '-o', str(path/'contract')], check=True)
    subprocess.run([str(path/'contract')], check=True)
