import Foundation
import SQLite3

/// Occurrences travel with the quote. Offsets refer to the older device-local text layout.
struct ReaderEvidenceText: Equatable {
    var excerpts: [String]
    var offsets: [String: [Int]] = [:]
    var occurrences: [String: [Int]] = [:]
    var includesWholeSection: Bool? = nil

    var coversWholeSection: Bool { includesWholeSection ?? excerpts.isEmpty }

    /// Combine distinct occurrences from concurrent devices and ignore unrelated quote keys.
    mutating func addOccurrences(_ added: [String: [Int]]) {
        for quote in excerpts {
            guard let incoming = added[quote] else { continue }
            let positions = Set((occurrences[quote] ?? []) + incoming.filter { $0 >= 0 })
            if !positions.isEmpty { occurrences[quote] = positions.sorted() }
        }
    }
}

typealias ProjectEvidenceReference = (sectionID: Int64, codeVersion: String, selectedExcerpts: [String], includesWholeSection: Bool)

protocol UserContentRepository {
    func bookmarkedSectionIDs(codeVersion: String) throws -> [Int64]
    func savedCodeVersions() throws -> [String]
    func bookmarkCount(codeVersion: String) throws -> Int
    func totalBookmarkCount() throws -> Int
    func bookmarkCreatedAtBySectionID(codeVersion: String) throws -> [Int64: Date]
    func isBookmarked(sectionID: Int64, codeVersion: String) throws -> Bool
    func toggleBookmark(sectionID: Int64, codeVersion: String) throws
    func saveSection(_ sectionID: Int64, toFolderIDs folderIDs: Set<Int64>, codeVersion: String) throws
    func saveSelection(_ excerptsBySectionID: [Int64: [String]], toProject projectID: Int64, clientID: String, codeVersion: String, occurrences: [Int64: [String: [Int]]]) throws
    func noteBody(sectionID: Int64, codeVersion: String) throws -> String
    func noteBody(sectionID: Int64, blockID: String, codeVersion: String) throws -> String
    func noteBlockIDs(sectionID: Int64, codeVersion: String) throws -> [String]
    func noteCount(codeVersion: String) throws -> Int
    func totalNoteCount() throws -> Int
    func noteEntries(codeVersion: String) throws -> [Int64: String]
    func annotationEntries(codeVersion: String) throws -> [UserAnnotationEntry]
    func saveNote(sectionID: Int64, codeVersion: String, body: String) throws
    func saveNote(sectionID: Int64, blockID: String, codeVersion: String, body: String) throws
    func tags(sectionID: Int64, codeVersion: String) throws -> [String]
    func tags(sectionID: Int64, blockID: String, codeVersion: String) throws -> [String]
    func tagsBySectionID(codeVersion: String) throws -> [Int64: [String]]
    func setTags(_ tags: [String], sectionID: Int64, codeVersion: String) throws
    func setTags(_ tags: [String], sectionID: Int64, blockID: String, codeVersion: String) throws
    func tagUsageCounts(codeVersion: String) throws -> [(tag: String, count: Int)]
    func clearTags(sectionID: Int64, codeVersion: String) throws
    func clearBookmarks(codeVersion: String) throws
    func clearAllBookmarks() throws
    func clearNotes(codeVersion: String) throws
    func clearAllTags(codeVersion: String) throws
    func queueContinuityContext(codeVersion: String, values: [String: String]) throws
    func folders(codeVersion: String) throws -> [FolderRecord]
    func allFolders() throws -> [FolderRecord]
    func folderCount(codeVersion: String) throws -> Int
    func totalFolderCount() throws -> Int
    func folderMembership(codeVersion: String) throws -> [Int64: [Int64]]
    func readerEvidence(codeVersion: String) throws -> [Int64: [Int64: ReaderEvidenceText]]
    func sections(inFolder folderID: Int64, codeVersion: String) throws -> [Int64]
    func evidenceReferences(inFolder folderID: Int64) throws -> [ProjectEvidenceReference]
    func createFolder(name: String, address: String, description: String, structuredFacts: [ProjectStructuredFact], colorHex: String, folderType: CodeFolderType, codeVersion: String) throws -> Int64
    func updateFolder(id: Int64, name: String, address: String, description: String, structuredFacts: [ProjectStructuredFact], colorHex: String, folderType: CodeFolderType, codeVersion: String) throws
    func updateProjectWorkflow(id: Int64, openQuestions: [ProjectOpenQuestion]?, recordsChecklist: [ProjectChecklistRecord]?, codeVersion: String) throws
    func reorderProjects(ids: [Int64]) throws
    func deleteFolder(id: Int64, codeVersion: String) throws
    func addSection(_ sectionID: Int64, toFolder folderID: Int64, codeVersion: String, selectedExcerpts: [String]) throws
    func folderSectionEvidence(sectionID: Int64, folderID: Int64, codeVersion: String) throws -> ReaderEvidenceText?
    func restoreSection(_ sectionID: Int64, toFolder folderID: Int64, codeVersion: String, evidence: ReaderEvidenceText, evidenceRemovalID: String?) throws
    @discardableResult
    func removeSection(_ sectionID: Int64, fromFolder folderID: Int64, codeVersion: String, evidenceRemovalID: String?) throws -> ReaderEvidenceText?
    func removeSectionFromAllFolders(sectionID: Int64, codeVersion: String) throws
    func clearAllFolders(codeVersion: String) throws
    func clearAllFolders() throws
    func unresolvedSyncQueueCount() throws -> Int
    func pendingSyncQueueItems(limit: Int) throws -> [SyncQueueItem]
    func nextSyncQueueItems(limit: Int) throws -> [SyncQueueItem]
    func failedSyncQueueItems(limit: Int) throws -> [SyncQueueItem]
    func prepareSyncQueueForProcessing(now: Date) throws
    func markSyncQueueItemsInFlight(ids: [Int64]) throws
    func markSyncQueueItemSynced(id: Int64) throws
    func markSyncQueueItemFailed(id: Int64, errorMessage: String) throws
    func resetFailedSyncQueueItems() throws
    func retrySyncQueueItems(ids: [Int64], mutationUpdatedAt: Date) throws
    func deleteAllUserData() throws
    func localMergeCandidates(
        for mutations: [ServerUserContentMutation],
        account: SignedInAccount
    ) throws -> [String: UserContentMergeCandidate]
    func discardQueuedMutation(recordID: String, account: SignedInAccount) throws
    func applyServerUserContentMutation(_ mutation: ServerUserContentMutation) throws
}

extension UserContentRepository {
    func unresolvedSyncQueueCount() throws -> Int {
        try pendingSyncQueueItems(limit: Int.max).count + failedSyncQueueItems(limit: Int.max).count
    }

    func nextSyncQueueItems(limit: Int) throws -> [SyncQueueItem] {
        try pendingSyncQueueItems(limit: limit)
    }

    func restoreSection(_ sectionID: Int64, toFolder folderID: Int64, codeVersion: String, evidence: ReaderEvidenceText) throws {
        try restoreSection(sectionID, toFolder: folderID, codeVersion: codeVersion, evidence: evidence, evidenceRemovalID: nil)
    }

    @discardableResult
    func removeSection(_ sectionID: Int64, fromFolder folderID: Int64, codeVersion: String) throws -> ReaderEvidenceText? {
        try removeSection(sectionID, fromFolder: folderID, codeVersion: codeVersion, evidenceRemovalID: nil)
    }
}

/// Recovery keeps source identity and memberships, without overwriting newer notes or links.
struct SavedPassageRemoval: Equatable {
    let sectionID: Int64
    let codeVersion: String
    let folderIDs: Set<Int64>
    let sessionID: UUID

    func restore(in repository: UserContentRepository) throws {
        if try !repository.isBookmarked(sectionID: sectionID, codeVersion: codeVersion) {
            try repository.toggleBookmark(sectionID: sectionID, codeVersion: codeVersion)
        }
        let existingFolderIDs = Set(try repository.allFolders().map(\.id))
        for folderID in folderIDs.intersection(existingFolderIDs).sorted() {
            try repository.addSection(sectionID, toFolder: folderID, codeVersion: codeVersion, selectedExcerpts: [])
        }
    }
}

/// Resolves an isolated on-device database for each per codes account.
///
/// Account IDs are deliberately kept out of filesystem paths. A random profile
/// identifier is persisted for each account instead, while signed-out work uses
/// a separate guest profile. The legacy shared database is left untouched so a
/// prior installation can be recovered without exposing its contents to the
/// next account that signs in.
final class AccountUserDataProfileStore {
    private let baseDirectory: URL
    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let accountProfilesKey = "permitext.user-data.account-profiles.v1"
    private let currentGuestProfileKey = "permitext.user-data.current-guest-profile.v1"

    convenience init(defaults: UserDefaults = .standard) throws {
        let fileManager = FileManager.default
        let baseSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        try self.init(
            baseDirectory: baseSupport
                .appendingPathComponent("permitext", isDirectory: true)
                .appendingPathComponent("profiles", isDirectory: true),
            defaults: defaults,
            fileManager: fileManager
        )
    }

    init(baseDirectory: URL, defaults: UserDefaults, fileManager: FileManager = .default) throws {
        self.baseDirectory = baseDirectory.standardizedFileURL
        self.defaults = defaults
        self.fileManager = fileManager
        try fileManager.createDirectory(
            at: self.baseDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )
    }

    func databaseURL(
        accountID: String?,
        claimCurrentGuestForNewAccount: Bool = false
    ) throws -> URL {
        let profileID: String
        if let accountID, !accountID.isEmpty {
            var profiles = accountProfiles()
            if let existingProfileID = profiles[accountID] {
                profileID = existingProfileID
            } else if claimCurrentGuestForNewAccount {
                profileID = currentGuestProfileID()
                profiles[accountID] = profileID
                defaults.set(profiles, forKey: accountProfilesKey)
                defaults.set(makeProfileID(), forKey: currentGuestProfileKey)
            } else {
                profileID = makeProfileID()
                profiles[accountID] = profileID
                defaults.set(profiles, forKey: accountProfilesKey)
            }
        } else {
            profileID = currentGuestProfileID()
        }

        let profileDirectory = baseDirectory.appendingPathComponent(profileID, isDirectory: true)
        try fileManager.createDirectory(
            at: profileDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )
        return profileDirectory.appendingPathComponent("user_data.sqlite")
    }

    func removeAccountProfile(accountID: String) {
        var profiles = accountProfiles()
        profiles.removeValue(forKey: accountID)
        defaults.set(profiles, forKey: accountProfilesKey)
    }

    private func accountProfiles() -> [String: String] {
        defaults.dictionary(forKey: accountProfilesKey) as? [String: String] ?? [:]
    }

    private func currentGuestProfileID() -> String {
        if let existing = defaults.string(forKey: currentGuestProfileKey), !existing.isEmpty {
            return existing
        }
        let profileID = makeProfileID()
        defaults.set(profileID, forKey: currentGuestProfileKey)
        return profileID
    }

    private func makeProfileID() -> String {
        UUID().uuidString.lowercased()
    }
}

final class UserDataStore: UserContentRepository {
    private struct BookmarkIdentity: Hashable {
        let codeVersion: String
        let sectionID: Int64
    }

    private struct FolderSectionIdentity: Hashable {
        let codeVersion: String
        let folderID: Int64
        let sectionID: Int64
    }

    private struct LocalSyncIntent {
        let queueID: Int64
        let operationType: SyncOperationType
        let updatedAt: Date
    }

    // Increment only when local sync application semantics require a full reconciliation.
    // Re-fetch existing server projects once to hydrate workflow fields that
    // older native builds did not retain. Queued local edits stay intact.
    private static let syncCheckpointSchemaVersion = 2
    private let connection: SQLiteConnection
    let databaseURL: URL
    private let isoFormatter = ISO8601DateFormatter()
    private let jsonEncoder = JSONEncoder()
    private let jsonDecoder = JSONDecoder()
    private let localOwnerID = UserDataDefaults.localOwnerID
    private let personalVisibility = UserContentVisibility.personal.rawValue
    private let pendingSyncState = UserContentSyncState.pendingUpload.rawValue
    private let localOnlySyncState = UserContentSyncState.localOnly.rawValue
    private let syncedContentState = UserContentSyncState.synced.rawValue
    private let pendingQueueState = SyncQueueState.pending.rawValue
    private let inFlightQueueState = SyncQueueState.inFlight.rawValue
    private let failedQueueState = SyncQueueState.failed.rawValue
    private let syncedQueueState = SyncQueueState.synced.rawValue
    private let staleInFlightInterval: TimeInterval = 10 * 60
    private let maximumAutomaticSyncAttempts = 5

    convenience init() throws {
        let fileManager = FileManager.default
        let baseSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let appSupport = baseSupport.appendingPathComponent("permitext", isDirectory: true)
        let legacySupport = baseSupport.appendingPathComponent("NYCCCApp", isDirectory: true)

        if !fileManager.fileExists(atPath: appSupport.path),
           fileManager.fileExists(atPath: legacySupport.path) {
            try fileManager.moveItem(at: legacySupport, to: appSupport)
        }

        try fileManager.createDirectory(at: appSupport, withIntermediateDirectories: true, attributes: nil)
        let databaseURL = appSupport.appendingPathComponent("user_data.sqlite")
        try self.init(databaseURL: databaseURL)
    }

    init(databaseURL: URL) throws {
        self.databaseURL = databaseURL.standardizedFileURL
        connection = try SQLiteConnection(path: databaseURL.path, readOnly: false)
        try createSchema()
    }

    init(readOnlyDatabaseURL databaseURL: URL) throws {
        self.databaseURL = databaseURL.standardizedFileURL
        connection = try SQLiteConnection(path: databaseURL.path, readOnly: true)
    }

    /// Lives beside the records it describes, so replacing or restoring a database
    /// also replaces or restores its cursor. Legacy preferences are not imported.
    func loadSyncCheckpoint(accountUserID: String, backendName: String) throws -> UserContentSyncCheckpoint? {
        let statement = try connection.prepare(
            """
            SELECT payload_json FROM sync_checkpoints
            WHERE account_user_id = ? AND backend_name = ?
              AND schema_version = \(Self.syncCheckpointSchemaVersion);
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: accountUserID, index: 1, to: statement)
        try connection.bind(text: backendName, index: 2, to: statement)
        guard try connection.step(statement) == SQLITE_ROW else { return nil }
        let data = Data(connection.string(at: 0, in: statement).utf8)
        let checkpoint = try JSONDecoder().decode(UserContentSyncCheckpoint.self, from: data)
        guard checkpoint.accountUserID == accountUserID,
              checkpoint.backendName == backendName else { return nil }
        return checkpoint
    }

    func saveSyncCheckpoint(_ checkpoint: UserContentSyncCheckpoint) throws {
        let payload = String(decoding: try JSONEncoder().encode(checkpoint), as: UTF8.self)
        let statement = try connection.prepare(
            """
            INSERT INTO sync_checkpoints (account_user_id, backend_name, schema_version, payload_json)
            VALUES (?, ?, \(Self.syncCheckpointSchemaVersion), ?)
            ON CONFLICT(account_user_id, backend_name, schema_version)
            DO UPDATE SET payload_json = excluded.payload_json;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: checkpoint.accountUserID, index: 1, to: statement)
        try connection.bind(text: checkpoint.backendName, index: 2, to: statement)
        try connection.bind(text: payload, index: 3, to: statement)
        _ = try connection.step(statement)
    }

    func clearSyncCheckpoint(accountUserID: String, backendName: String) throws {
        // Clear every compatibility version so an explicit reset cannot revive
        // an older cursor after a subsequent version change.
        let statement = try connection.prepare(
            "DELETE FROM sync_checkpoints WHERE account_user_id = ? AND backend_name = ?;"
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: accountUserID, index: 1, to: statement)
        try connection.bind(text: backendName, index: 2, to: statement)
        _ = try connection.step(statement)
    }

    func bookmarkedSectionIDs(codeVersion: String) throws -> [Int64] {
        let intents = try latestBookmarkIntents()
        let statement = try connection.prepare(
            """
            SELECT section_id, updated_at
            FROM bookmarks
            WHERE code_version = ?
            ORDER BY created_at DESC;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)

        var ids: [Int64] = []
        while try connection.step(statement) == SQLITE_ROW {
            let sectionID = connection.int64(at: 0, in: statement)
            let updatedAt = dateFromDatabase(connection.string(at: 1, in: statement))
            if bookmarkIsVisible(
                sectionID: sectionID,
                codeVersion: codeVersion,
                rowUpdatedAt: updatedAt,
                intents: intents
            ) {
                ids.append(sectionID)
            }
        }
        return ids
    }

    func bookmarkCount(codeVersion: String) throws -> Int {
        try bookmarkedSectionIDs(codeVersion: codeVersion).count
    }

    func totalBookmarkCount() throws -> Int {
        let intents = try latestBookmarkIntents()
        let statement = try connection.prepare(
            "SELECT code_version, section_id, updated_at FROM bookmarks;"
        )
        defer { connection.finalize(statement) }

        var count = 0
        while try connection.step(statement) == SQLITE_ROW {
            let codeVersion = connection.string(at: 0, in: statement)
            let sectionID = connection.int64(at: 1, in: statement)
            let updatedAt = dateFromDatabase(connection.string(at: 2, in: statement))
            if bookmarkIsVisible(
                sectionID: sectionID,
                codeVersion: codeVersion,
                rowUpdatedAt: updatedAt,
                intents: intents
            ) {
                count += 1
            }
        }
        return count
    }

    func savedCodeVersions() throws -> [String] {
        let statement = try connection.prepare(
            """
            SELECT code_version FROM bookmarks
            UNION
            SELECT code_version FROM notes WHERE TRIM(body) <> ''
            UNION
            SELECT code_version FROM bookmark_tags
            ORDER BY code_version ASC;
            """
        )
        defer { connection.finalize(statement) }

        var versions: [String] = []
        while try connection.step(statement) == SQLITE_ROW {
            versions.append(connection.string(at: 0, in: statement))
        }
        return versions
    }

    func bookmarkCreatedAtBySectionID(codeVersion: String) throws -> [Int64: Date] {
        let intents = try latestBookmarkIntents()
        let statement = try connection.prepare(
            """
            SELECT section_id, created_at, updated_at
            FROM bookmarks
            WHERE code_version = ?;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)

        var result: [Int64: Date] = [:]
        while try connection.step(statement) == SQLITE_ROW {
            let sectionID = connection.int64(at: 0, in: statement)
            let updatedAt = dateFromDatabase(connection.string(at: 2, in: statement))
            if bookmarkIsVisible(
                sectionID: sectionID,
                codeVersion: codeVersion,
                rowUpdatedAt: updatedAt,
                intents: intents
            ), let date = isoFormatter.date(from: connection.string(at: 1, in: statement)) {
                result[sectionID] = date
            }
        }
        return result
    }

    func isBookmarked(sectionID: Int64, codeVersion: String) throws -> Bool {
        let intents = try latestBookmarkIntents()
        let statement = try connection.prepare(
            """
            SELECT updated_at
            FROM bookmarks
            WHERE section_id = ? AND code_version = ?
            LIMIT 1;
            """
        )
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, sectionID)
        try connection.bind(text: codeVersion, index: 2, to: statement)
        guard try connection.step(statement) == SQLITE_ROW else { return false }
        return bookmarkIsVisible(
            sectionID: sectionID,
            codeVersion: codeVersion,
            rowUpdatedAt: dateFromDatabase(connection.string(at: 0, in: statement)),
            intents: intents
        )
    }

    func toggleBookmark(sectionID: Int64, codeVersion: String) throws {
        if try isBookmarked(sectionID: sectionID, codeVersion: codeVersion) {
            let folderTargets = try folderSectionSyncTargets(sectionID: sectionID, codeVersion: codeVersion)
            try performTransaction {
                let statement = try connection.prepare(
                    """
                    DELETE FROM bookmarks
                    WHERE section_id = ? AND code_version = ?;
                    """
                )
                defer { connection.finalize(statement) }
                sqlite3_bind_int64(statement, 1, sectionID)
                try connection.bind(text: codeVersion, index: 2, to: statement)
                _ = try connection.step(statement)

                let folders = try connection.prepare(
                    """
                    DELETE FROM folder_sections
                    WHERE section_id = ? AND code_version = ?;
                    """
                )
                defer { connection.finalize(folders) }
                sqlite3_bind_int64(folders, 1, sectionID)
                try connection.bind(text: codeVersion, index: 2, to: folders)
                _ = try connection.step(folders)

                try enqueueSyncOperation(
                    entityType: .bookmark,
                    operationType: .delete,
                    payload: SyncQueuePayload(codeVersion: codeVersion, sectionID: sectionID)
                )
                for target in folderTargets {
                    try enqueueSyncOperation(
                        entityType: .folderSection,
                        operationType: .delete,
                        payload: SyncQueuePayload(
                            codeVersion: codeVersion,
                            sectionID: sectionID,
                            folderID: target.folderID,
                            values: [
                                "folderClientID": target.folderClientID,
                                "folderType": target.folderType.rawValue
                            ]
                        )
                    )
                }
            }
            return
        }

        let statement = try connection.prepare(
            """
            INSERT INTO bookmarks (
                code_version, section_id, created_at, updated_at, client_id,
                owner_id, visibility, sync_state, deleted_at
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL)
            ON CONFLICT(code_version, section_id) DO UPDATE SET
                created_at = excluded.created_at,
                updated_at = excluded.updated_at,
                client_id = excluded.client_id,
                owner_id = excluded.owner_id,
                visibility = excluded.visibility,
                sync_state = excluded.sync_state,
                deleted_at = NULL;
            """
        )
        defer { connection.finalize(statement) }
        let now = isoFormatter.string(from: Date())
        try connection.bind(text: codeVersion, index: 1, to: statement)
        sqlite3_bind_int64(statement, 2, sectionID)
        try connection.bind(text: now, index: 3, to: statement)
        try connection.bind(text: now, index: 4, to: statement)
        try connection.bind(text: UUID().uuidString, index: 5, to: statement)
        try connection.bind(text: localOwnerID, index: 6, to: statement)
        try connection.bind(text: personalVisibility, index: 7, to: statement)
        try connection.bind(text: pendingSyncState, index: 8, to: statement)
        _ = try connection.step(statement)
        enqueueSyncOperationIfPossible(
            entityType: .bookmark,
            operationType: .upsert,
            payload: SyncQueuePayload(codeVersion: codeVersion, sectionID: sectionID)
        )
    }

    /// Creates one canonical bookmark and its folder memberships as a single
    /// local transaction. A new saved record can never be left unassigned if
    /// one of the destination writes fails.
    func saveSection(_ sectionID: Int64, toFolderIDs folderIDs: Set<Int64>, codeVersion: String) throws {
        guard !folderIDs.isEmpty else {
            throw NSError(
                domain: "UserDataStore",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Choose at least one folder before saving."]
            )
        }

        let destinations = try folderIDs.sorted().map { folderID in
            FolderSectionSyncTarget(
                folderID: folderID,
                folderClientID: try folderClientID(id: folderID, codeVersion: codeVersion),
                folderType: try folderType(id: folderID, codeVersion: codeVersion)
            )
        }
        let existingTargets = try folderSectionSyncTargets(sectionID: sectionID, codeVersion: codeVersion)
        let existingByID = Dictionary(uniqueKeysWithValues: existingTargets.map { ($0.folderID, $0) })
        let destinationByID = Dictionary(uniqueKeysWithValues: destinations.map { ($0.folderID, $0) })
        let alreadyBookmarked = try isBookmarked(sectionID: sectionID, codeVersion: codeVersion)

        try performTransaction {
            if !alreadyBookmarked { try insertBookmark(sectionID: sectionID, codeVersion: codeVersion) }

            for target in existingTargets where destinationByID[target.folderID] == nil {
                do {
                    let deletion = try connection.prepare(
                        "DELETE FROM folder_sections WHERE folder_id = ? AND section_id = ? AND code_version = ?;"
                    )
                    defer { connection.finalize(deletion) }
                    sqlite3_bind_int64(deletion, 1, target.folderID)
                    sqlite3_bind_int64(deletion, 2, sectionID)
                    try connection.bind(text: codeVersion, index: 3, to: deletion)
                    _ = try connection.step(deletion)
                }
                try enqueueSyncOperation(
                    entityType: .folderSection,
                    operationType: .delete,
                    payload: SyncQueuePayload(
                        codeVersion: codeVersion,
                        sectionID: sectionID,
                        folderID: target.folderID,
                        values: [
                            "folderClientID": target.folderClientID,
                            "folderType": target.folderType.rawValue
                        ]
                    )
                )
            }

            for target in destinations where existingByID[target.folderID] == nil {
                try upsertFolderSection(sectionID, target: target, codeVersion: codeVersion, saved: .init(excerpts: []), added: .init(excerpts: []))
            }
        }
    }

    func saveSelection(
        _ excerptsBySectionID: [Int64: [String]], toProject projectID: Int64, clientID: String, codeVersion: String,
        occurrences: [Int64: [String: [Int]]] = [:]
    ) throws {
        try performTransaction {
            guard try allFolders().contains(where: {
                $0.id == projectID && $0.clientID == clientID &&
                    CodeFolderType(serverValue: $0.folderType) == .project && $0.deletedAt == nil
            }) else {
                throw NSError(domain: "UserDataStore", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: "The selected project is no longer available."
                ])
            }
            let target = FolderSectionSyncTarget(folderID: projectID, folderClientID: clientID, folderType: .project)
            let intents = try latestFolderSectionIntents()
            for (sectionID, excerpts) in excerptsBySectionID.sorted(by: { $0.key < $1.key }) {
                if try !isBookmarked(sectionID: sectionID, codeVersion: codeVersion) {
                    try insertBookmark(sectionID: sectionID, codeVersion: codeVersion)
                }
                let existing = try folderSectionEvidence(sectionID: sectionID, folderID: projectID, codeVersion: codeVersion,
                                                         intents: intents)
                var saved = existing ?? ReaderEvidenceText(excerpts: [])
                saved.excerpts = mergeFolderSectionExcerpts(existing?.excerpts, excerpts)
                if !saved.excerpts.isEmpty, existing?.coversWholeSection == true { saved.includesWholeSection = true }
                saved.addOccurrences(occurrences[sectionID] ?? [:])
                guard existing != saved else { continue }
                var added = ReaderEvidenceText(excerpts: excerpts)
                added.addOccurrences(occurrences[sectionID] ?? [:])
                try upsertFolderSection(sectionID, target: target, codeVersion: codeVersion, saved: saved, added: added)
            }
        }
    }

    private func insertBookmark(sectionID: Int64, codeVersion: String) throws {
        let bookmark = try connection.prepare(
            """
            INSERT INTO bookmarks (
                code_version, section_id, created_at, updated_at, client_id,
                owner_id, visibility, sync_state, deleted_at
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL)
            ON CONFLICT(code_version, section_id) DO UPDATE SET
                created_at = excluded.created_at,
                updated_at = excluded.updated_at,
                client_id = excluded.client_id,
                owner_id = excluded.owner_id,
                visibility = excluded.visibility,
                sync_state = excluded.sync_state,
                deleted_at = NULL;
            """
        )
        defer { connection.finalize(bookmark) }
        let now = isoFormatter.string(from: Date())
        try connection.bind(text: codeVersion, index: 1, to: bookmark)
        sqlite3_bind_int64(bookmark, 2, sectionID)
        try connection.bind(text: now, index: 3, to: bookmark)
        try connection.bind(text: now, index: 4, to: bookmark)
        try connection.bind(text: UUID().uuidString, index: 5, to: bookmark)
        try connection.bind(text: localOwnerID, index: 6, to: bookmark)
        try connection.bind(text: personalVisibility, index: 7, to: bookmark)
        try connection.bind(text: pendingSyncState, index: 8, to: bookmark)
        _ = try connection.step(bookmark)
        try enqueueSyncOperation(
            entityType: .bookmark,
            operationType: .upsert,
            payload: SyncQueuePayload(codeVersion: codeVersion, sectionID: sectionID)
        )
    }

    func noteBody(sectionID: Int64, codeVersion: String) throws -> String {
        try noteBody(sectionID: sectionID, blockID: "", codeVersion: codeVersion)
    }

    func noteBody(sectionID: Int64, blockID: String, codeVersion: String) throws -> String {
        let normalizedBlockID = blockID.trimmingCharacters(in: .whitespacesAndNewlines)
        let statement = try connection.prepare(
            """
            SELECT body
            FROM notes
            WHERE section_id = ? AND code_version = ? AND block_id = ?
            LIMIT 1;
            """
        )
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, sectionID)
        try connection.bind(text: codeVersion, index: 2, to: statement)
        try connection.bind(text: normalizedBlockID, index: 3, to: statement)

        guard try connection.step(statement) == SQLITE_ROW else {
            return ""
        }
        return connection.string(at: 0, in: statement)
    }

    func noteBlockIDs(sectionID: Int64, codeVersion: String) throws -> [String] {
        let statement = try connection.prepare(
            """
            SELECT block_id
            FROM notes
            WHERE section_id = ? AND code_version = ? AND block_id <> '' AND TRIM(body) <> ''
            ORDER BY updated_at DESC;
            """
        )
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, sectionID)
        try connection.bind(text: codeVersion, index: 2, to: statement)

        var blockIDs: [String] = []
        while try connection.step(statement) == SQLITE_ROW {
            let blockID = connection.string(at: 0, in: statement)
            if !blockID.isEmpty {
                blockIDs.append(blockID)
            }
        }
        return blockIDs
    }

    func noteCount(codeVersion: String) throws -> Int {
        try countRows(
            sql: """
            SELECT COUNT(*)
            FROM notes
            WHERE code_version = ? AND TRIM(body) <> '';
            """,
            codeVersion: codeVersion
        )
    }

    func totalNoteCount() throws -> Int {
        try countRows(
            sql: """
            SELECT COUNT(*)
            FROM notes
            WHERE TRIM(body) <> '';
            """
        )
    }

    func noteEntries(codeVersion: String) throws -> [Int64: String] {
        let statement = try connection.prepare(
            """
            SELECT section_id, body
            FROM notes
            WHERE code_version = ? AND block_id = ''
            ORDER BY updated_at DESC;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)

        var entries: [Int64: String] = [:]
        while try connection.step(statement) == SQLITE_ROW {
            entries[connection.int64(at: 0, in: statement)] = connection.string(at: 1, in: statement)
        }
        return entries
    }

    func annotationEntries(codeVersion: String) throws -> [UserAnnotationEntry] {
        struct Key: Hashable {
            let sectionID: Int64
            let blockID: String
        }

        var notesByKey: [Key: String] = [:]
        let notesStatement = try connection.prepare(
            """
            SELECT section_id, block_id, body
            FROM notes
            WHERE code_version = ? AND TRIM(body) <> ''
            ORDER BY updated_at DESC;
            """
        )
        defer { connection.finalize(notesStatement) }
        try connection.bind(text: codeVersion, index: 1, to: notesStatement)
        while try connection.step(notesStatement) == SQLITE_ROW {
            let key = Key(
                sectionID: connection.int64(at: 0, in: notesStatement),
                blockID: connection.string(at: 1, in: notesStatement)
            )
            notesByKey[key] = connection.string(at: 2, in: notesStatement)
        }

        var tagsByKey: [Key: [String]] = [:]
        let tagsStatement = try connection.prepare(
            """
            SELECT section_id, block_id, tag
            FROM bookmark_tags
            WHERE code_version = ?
            ORDER BY created_at ASC;
            """
        )
        defer { connection.finalize(tagsStatement) }
        try connection.bind(text: codeVersion, index: 1, to: tagsStatement)
        while try connection.step(tagsStatement) == SQLITE_ROW {
            let key = Key(
                sectionID: connection.int64(at: 0, in: tagsStatement),
                blockID: connection.string(at: 1, in: tagsStatement)
            )
            tagsByKey[key, default: []].append(connection.string(at: 2, in: tagsStatement))
        }

        return Array(Set(notesByKey.keys).union(tagsByKey.keys))
            .map { key in
                UserAnnotationEntry(
                    sectionID: key.sectionID,
                    blockID: key.blockID,
                    noteBody: notesByKey[key] ?? "",
                    tags: tagsByKey[key] ?? []
                )
            }
            .filter(\.hasContent)
            .sorted {
                if $0.sectionID != $1.sectionID { return $0.sectionID < $1.sectionID }
                return $0.blockID.localizedStandardCompare($1.blockID) == .orderedAscending
            }
    }

    func saveNote(sectionID: Int64, codeVersion: String, body: String) throws {
        try saveNote(sectionID: sectionID, blockID: "", codeVersion: codeVersion, body: body)
    }

    func saveNote(sectionID: Int64, blockID: String, codeVersion: String, body: String) throws {
        let normalizedBlockID = blockID.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let statement = try connection.prepare(
                """
                DELETE FROM notes
                WHERE section_id = ? AND code_version = ? AND block_id = ?;
                """
            )
            defer { connection.finalize(statement) }
            sqlite3_bind_int64(statement, 1, sectionID)
            try connection.bind(text: codeVersion, index: 2, to: statement)
            try connection.bind(text: normalizedBlockID, index: 3, to: statement)
            _ = try connection.step(statement)
            var values: [String: String] = [:]
            if !normalizedBlockID.isEmpty {
                values["blockID"] = normalizedBlockID
            }
            enqueueSyncOperationIfPossible(
                entityType: .note,
                operationType: .delete,
                payload: SyncQueuePayload(codeVersion: codeVersion, sectionID: sectionID, values: values)
            )
            return
        }

        let statement = try connection.prepare(
            """
            INSERT INTO notes (
                code_version, section_id, block_id, body, created_at, updated_at, client_id,
                owner_id, visibility, sync_state
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(code_version, section_id, block_id) DO UPDATE SET
                body = excluded.body,
                updated_at = excluded.updated_at,
                sync_state = excluded.sync_state;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)
        sqlite3_bind_int64(statement, 2, sectionID)
        try connection.bind(text: normalizedBlockID, index: 3, to: statement)
        try connection.bind(text: body, index: 4, to: statement)
        let now = isoFormatter.string(from: Date())
        try connection.bind(text: now, index: 5, to: statement)
        try connection.bind(text: now, index: 6, to: statement)
        try connection.bind(text: UUID().uuidString, index: 7, to: statement)
        try connection.bind(text: localOwnerID, index: 8, to: statement)
        try connection.bind(text: personalVisibility, index: 9, to: statement)
        try connection.bind(text: pendingSyncState, index: 10, to: statement)
        _ = try connection.step(statement)
        var values = ["body": body]
        if !normalizedBlockID.isEmpty {
            values["blockID"] = normalizedBlockID
        }
        enqueueSyncOperationIfPossible(
            entityType: .note,
            operationType: .upsert,
            payload: SyncQueuePayload(
                codeVersion: codeVersion,
                sectionID: sectionID,
                values: values
            )
        )
    }

    private func createSchema() throws {
        try connection.execute(
            """
            CREATE TABLE IF NOT EXISTS bookmarks (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                client_id TEXT NOT NULL DEFAULT '',
                owner_id TEXT NOT NULL DEFAULT 'local',
                visibility TEXT NOT NULL DEFAULT 'personal',
                sync_state TEXT NOT NULL DEFAULT 'localOnly',
                code_version TEXT NOT NULL,
                section_id INTEGER NOT NULL,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL DEFAULT '',
                deleted_at TEXT,
                UNIQUE(code_version, section_id)
            );

            CREATE INDEX IF NOT EXISTS idx_bookmarks_version_created
                ON bookmarks(code_version, created_at DESC);

            CREATE TABLE IF NOT EXISTS notes (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                client_id TEXT NOT NULL DEFAULT '',
                owner_id TEXT NOT NULL DEFAULT 'local',
                visibility TEXT NOT NULL DEFAULT 'personal',
                sync_state TEXT NOT NULL DEFAULT 'localOnly',
                code_version TEXT NOT NULL,
                section_id INTEGER NOT NULL,
                block_id TEXT NOT NULL DEFAULT '',
                body TEXT NOT NULL,
                created_at TEXT NOT NULL DEFAULT '',
                updated_at TEXT NOT NULL,
                deleted_at TEXT,
                UNIQUE(code_version, section_id, block_id)
            );

            CREATE TABLE IF NOT EXISTS bookmark_tags (
                client_id TEXT NOT NULL DEFAULT '',
                owner_id TEXT NOT NULL DEFAULT 'local',
                visibility TEXT NOT NULL DEFAULT 'personal',
                sync_state TEXT NOT NULL DEFAULT 'localOnly',
                code_version TEXT NOT NULL,
                section_id INTEGER NOT NULL,
                block_id TEXT NOT NULL DEFAULT '',
                tag TEXT NOT NULL,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL DEFAULT '',
                deleted_at TEXT,
                PRIMARY KEY(code_version, section_id, block_id, tag)
            );

            CREATE INDEX IF NOT EXISTS idx_bookmark_tags_lookup
                ON bookmark_tags(code_version, tag);

            CREATE TABLE IF NOT EXISTS folders (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                client_id TEXT NOT NULL DEFAULT '',
                owner_id TEXT NOT NULL DEFAULT 'local',
                visibility TEXT NOT NULL DEFAULT 'personal',
                sync_state TEXT NOT NULL DEFAULT 'localOnly',
                code_version TEXT NOT NULL,
                folder_type TEXT NOT NULL DEFAULT 'project',
                name TEXT NOT NULL,
                address TEXT NOT NULL DEFAULT '',
                description TEXT NOT NULL DEFAULT '',
                structured_facts_json TEXT NOT NULL DEFAULT '[]',
                color_hex TEXT NOT NULL,
                sort_order INTEGER NOT NULL DEFAULT 0,
                archived_at TEXT,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL DEFAULT '',
                deleted_at TEXT
            );

            CREATE INDEX IF NOT EXISTS idx_folders_version
                ON folders(code_version);

            CREATE UNIQUE INDEX IF NOT EXISTS idx_folders_client_id
                ON folders(client_id)
                WHERE client_id <> '';

            CREATE TABLE IF NOT EXISTS folder_sections (
                client_id TEXT NOT NULL DEFAULT '',
                owner_id TEXT NOT NULL DEFAULT 'local',
                visibility TEXT NOT NULL DEFAULT 'personal',
                sync_state TEXT NOT NULL DEFAULT 'localOnly',
                folder_id INTEGER NOT NULL,
                code_version TEXT NOT NULL,
                section_id INTEGER NOT NULL,
                added_at TEXT NOT NULL,
                updated_at TEXT NOT NULL DEFAULT '',
                deleted_at TEXT,
                PRIMARY KEY(folder_id, code_version, section_id)
            );

            CREATE INDEX IF NOT EXISTS idx_folder_sections_section
                ON folder_sections(section_id, code_version);

            CREATE INDEX IF NOT EXISTS idx_folder_sections_folder
                ON folder_sections(folder_id);

            CREATE INDEX IF NOT EXISTS idx_folder_sections_version_section
                ON folder_sections(code_version, section_id);

            CREATE INDEX IF NOT EXISTS idx_folder_sections_folder_version_added
                ON folder_sections(folder_id, code_version, added_at);

            CREATE TABLE IF NOT EXISTS remote_evidence (
                record_id TEXT PRIMARY KEY, code_version TEXT NOT NULL, folder_id INTEGER NOT NULL,
                section_id INTEGER NOT NULL, payload TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_remote_evidence_section
                ON remote_evidence(code_version, folder_id, section_id);

            CREATE TRIGGER IF NOT EXISTS folder_remote_evidence_cleanup AFTER DELETE ON folders
            BEGIN
                DELETE FROM remote_evidence WHERE folder_id = OLD.id;
            END;

            CREATE TABLE IF NOT EXISTS sync_checkpoints (
                account_user_id TEXT NOT NULL,
                backend_name TEXT NOT NULL,
                schema_version INTEGER NOT NULL,
                payload_json TEXT NOT NULL,
                PRIMARY KEY (account_user_id, backend_name, schema_version)
            );

            CREATE TABLE IF NOT EXISTS sync_queue (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                client_id TEXT NOT NULL,
                entity_type TEXT NOT NULL,
                operation_type TEXT NOT NULL,
                payload_json TEXT NOT NULL,
                state TEXT NOT NULL DEFAULT 'pending',
                attempt_count INTEGER NOT NULL DEFAULT 0,
                last_error TEXT,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL,
                mutation_updated_at TEXT NOT NULL DEFAULT ''
            );

            CREATE INDEX IF NOT EXISTS idx_sync_queue_state_created
                ON sync_queue(state, created_at);
            """
        )
        try migrateSyncColumns()
    }

    private func migrateSyncColumns() throws {
        try addColumnIfMissing(table: "bookmarks", column: "client_id", definition: "TEXT NOT NULL DEFAULT ''")
        try addColumnIfMissing(table: "bookmarks", column: "owner_id", definition: "TEXT NOT NULL DEFAULT 'local'")
        try addColumnIfMissing(table: "bookmarks", column: "visibility", definition: "TEXT NOT NULL DEFAULT 'personal'")
        try addColumnIfMissing(table: "bookmarks", column: "sync_state", definition: "TEXT NOT NULL DEFAULT 'localOnly'")
        try addColumnIfMissing(table: "bookmarks", column: "updated_at", definition: "TEXT NOT NULL DEFAULT ''")
        try addColumnIfMissing(table: "bookmarks", column: "deleted_at", definition: "TEXT")
        try addColumnIfMissing(table: "notes", column: "client_id", definition: "TEXT NOT NULL DEFAULT ''")
        try addColumnIfMissing(table: "notes", column: "owner_id", definition: "TEXT NOT NULL DEFAULT 'local'")
        try addColumnIfMissing(table: "notes", column: "visibility", definition: "TEXT NOT NULL DEFAULT 'personal'")
        try addColumnIfMissing(table: "notes", column: "sync_state", definition: "TEXT NOT NULL DEFAULT 'localOnly'")
        try addColumnIfMissing(table: "notes", column: "created_at", definition: "TEXT NOT NULL DEFAULT ''")
        try addColumnIfMissing(table: "notes", column: "deleted_at", definition: "TEXT")
        try addColumnIfMissing(table: "notes", column: "block_id", definition: "TEXT NOT NULL DEFAULT ''")
        try migrateNotesBlockIDConstraintIfNeeded()
        try addColumnIfMissing(table: "bookmark_tags", column: "client_id", definition: "TEXT NOT NULL DEFAULT ''")
        try addColumnIfMissing(table: "bookmark_tags", column: "owner_id", definition: "TEXT NOT NULL DEFAULT 'local'")
        try addColumnIfMissing(table: "bookmark_tags", column: "visibility", definition: "TEXT NOT NULL DEFAULT 'personal'")
        try addColumnIfMissing(table: "bookmark_tags", column: "sync_state", definition: "TEXT NOT NULL DEFAULT 'localOnly'")
        try addColumnIfMissing(table: "bookmark_tags", column: "updated_at", definition: "TEXT NOT NULL DEFAULT ''")
        try addColumnIfMissing(table: "bookmark_tags", column: "deleted_at", definition: "TEXT")
        try addColumnIfMissing(table: "bookmark_tags", column: "block_id", definition: "TEXT NOT NULL DEFAULT ''")
        try migrateBookmarkTagsBlockIDConstraintIfNeeded()
        try addColumnIfMissing(table: "folders", column: "address", definition: "TEXT NOT NULL DEFAULT ''")
        try addColumnIfMissing(table: "folders", column: "client_id", definition: "TEXT NOT NULL DEFAULT ''")
        try addColumnIfMissing(table: "folders", column: "owner_id", definition: "TEXT NOT NULL DEFAULT 'local'")
        try addColumnIfMissing(table: "folders", column: "visibility", definition: "TEXT NOT NULL DEFAULT 'personal'")
        try addColumnIfMissing(table: "folders", column: "sync_state", definition: "TEXT NOT NULL DEFAULT 'localOnly'")
        try addColumnIfMissing(table: "folders", column: "updated_at", definition: "TEXT NOT NULL DEFAULT ''")
        try addColumnIfMissing(table: "folders", column: "deleted_at", definition: "TEXT")
        try addColumnIfMissing(table: "folders", column: "archived_at", definition: "TEXT")
        try addColumnIfMissing(table: "folders", column: "folder_type", definition: "TEXT NOT NULL DEFAULT 'project'")
        try addColumnIfMissing(table: "folders", column: "structured_facts_json", definition: "TEXT NOT NULL DEFAULT '[]'")
        try addColumnIfMissing(table: "folders", column: "open_questions_json", definition: "TEXT")
        try addColumnIfMissing(table: "folders", column: "records_checklist_json", definition: "TEXT")
        try addColumnIfMissing(table: "folder_sections", column: "client_id", definition: "TEXT NOT NULL DEFAULT ''")
        try addColumnIfMissing(table: "folder_sections", column: "owner_id", definition: "TEXT NOT NULL DEFAULT 'local'")
        try addColumnIfMissing(table: "folder_sections", column: "visibility", definition: "TEXT NOT NULL DEFAULT 'personal'")
        try addColumnIfMissing(table: "folder_sections", column: "sync_state", definition: "TEXT NOT NULL DEFAULT 'localOnly'")
        try addColumnIfMissing(table: "folder_sections", column: "updated_at", definition: "TEXT NOT NULL DEFAULT ''")
        try addColumnIfMissing(table: "folder_sections", column: "deleted_at", definition: "TEXT")
        try migrateFolderSectionsCodeVersionConstraintIfNeeded()
        try addColumnIfMissing(table: "folder_sections", column: "selected_excerpts_json", definition: "TEXT")
        try addColumnIfMissing(table: "folder_sections", column: "reader_excerpt_offsets", definition: "TEXT")
        try addColumnIfMissing(table: "folder_sections", column: "selected_excerpt_occurrences", definition: "TEXT")
        try migrateWholeSectionEvidenceIfNeeded()
        try addColumnIfMissing(table: "sync_queue", column: "mutation_updated_at", definition: "TEXT NOT NULL DEFAULT ''")
        try backfillSyncColumns()
    }

    private func addColumnIfMissing(table: String, column: String, definition: String) throws {
        if try !columnNames(in: table).contains(where: { $0.caseInsensitiveCompare(column) == .orderedSame }) {
            try connection.execute("ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
        }
    }

    private func migrateWholeSectionEvidenceIfNeeded() throws {
        guard try !columnNames(in: "folder_sections").contains("includes_whole_section") else { return }
        try performTransaction {
            try connection.execute("ALTER TABLE folder_sections ADD COLUMN includes_whole_section INTEGER;")
            // Older builds cached both web links but showed only the quote.
            // Recover that whole-section capture without re-uploading anything.
            try connection.execute("""
                UPDATE folder_sections AS local SET includes_whole_section = 1
                WHERE local.selected_excerpts_json IS NOT NULL AND local.selected_excerpts_json <> '[]'
                  AND EXISTS (
                    SELECT 1 FROM remote_evidence AS remote
                    WHERE remote.folder_id = local.folder_id AND remote.code_version = local.code_version
                      AND remote.section_id = local.section_id AND json_valid(remote.payload)
                      AND json_extract(remote.payload, '$.projectSection.deletedAt') IS NULL
                      AND (json_extract(remote.payload, '$.projectSection.includesWholeSection') = 1 OR (
                        json_array_length(remote.payload, '$.projectSection.selectedExcerpts') IS NULL
                        AND substr(remote.record_id, -length(':' || local.section_id || ':manual')) = ':' || local.section_id || ':manual'
                      ))
                  );
                """)
        }
    }

    private func migrateNotesBlockIDConstraintIfNeeded() throws {
        guard try !hasUniqueIndex(table: "notes", columns: ["code_version", "section_id", "block_id"]) else {
            return
        }

        try performTransaction {
            try connection.execute("ALTER TABLE notes RENAME TO notes_legacy;")
            try connection.execute(
                """
                CREATE TABLE notes (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    client_id TEXT NOT NULL DEFAULT '',
                    owner_id TEXT NOT NULL DEFAULT 'local',
                    visibility TEXT NOT NULL DEFAULT 'personal',
                    sync_state TEXT NOT NULL DEFAULT 'localOnly',
                    code_version TEXT NOT NULL,
                    section_id INTEGER NOT NULL,
                    block_id TEXT NOT NULL DEFAULT '',
                    body TEXT NOT NULL,
                    created_at TEXT NOT NULL DEFAULT '',
                    updated_at TEXT NOT NULL,
                    deleted_at TEXT,
                    UNIQUE(code_version, section_id, block_id)
                );
                """
            )
            try connection.execute(
                """
                INSERT INTO notes (
                    id, client_id, owner_id, visibility, sync_state, code_version,
                    section_id, block_id, body, created_at, updated_at, deleted_at
                )
                SELECT
                    id, client_id, owner_id, visibility, sync_state, code_version,
                    section_id, COALESCE(block_id, ''), body, created_at, updated_at, deleted_at
                FROM notes_legacy;
                """
            )
            try connection.execute("DROP TABLE notes_legacy;")
        }
    }

    private func migrateBookmarkTagsBlockIDConstraintIfNeeded() throws {
        guard try !hasPrimaryKey(table: "bookmark_tags", columns: ["code_version", "section_id", "block_id", "tag"]) else {
            return
        }

        try performTransaction {
            try connection.execute("ALTER TABLE bookmark_tags RENAME TO bookmark_tags_legacy;")
            try connection.execute(
                """
                CREATE TABLE bookmark_tags (
                    client_id TEXT NOT NULL DEFAULT '',
                    owner_id TEXT NOT NULL DEFAULT 'local',
                    visibility TEXT NOT NULL DEFAULT 'personal',
                    sync_state TEXT NOT NULL DEFAULT 'localOnly',
                    code_version TEXT NOT NULL,
                    section_id INTEGER NOT NULL,
                    block_id TEXT NOT NULL DEFAULT '',
                    tag TEXT NOT NULL,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL DEFAULT '',
                    deleted_at TEXT,
                    PRIMARY KEY(code_version, section_id, block_id, tag)
                );
                """
            )
            try connection.execute(
                """
                INSERT INTO bookmark_tags (
                    client_id, owner_id, visibility, sync_state, code_version,
                    section_id, block_id, tag, created_at, updated_at, deleted_at
                )
                SELECT
                    client_id, owner_id, visibility, sync_state, code_version,
                    section_id, COALESCE(block_id, ''), tag, created_at, updated_at, deleted_at
                FROM bookmark_tags_legacy;
                """
            )
            try connection.execute(
                """
                CREATE INDEX IF NOT EXISTS idx_bookmark_tags_lookup
                    ON bookmark_tags(code_version, tag);
                """
            )
            try connection.execute("DROP TABLE bookmark_tags_legacy;")
        }
    }

    private func migrateFolderSectionsCodeVersionConstraintIfNeeded() throws {
        guard try !hasPrimaryKey(table: "folder_sections", columns: ["folder_id", "code_version", "section_id"]) else {
            return
        }

        try performTransaction {
            try connection.execute("ALTER TABLE folder_sections RENAME TO folder_sections_legacy;")
            try connection.execute(
                """
                CREATE TABLE folder_sections (
                    client_id TEXT NOT NULL DEFAULT '',
                    owner_id TEXT NOT NULL DEFAULT 'local',
                    visibility TEXT NOT NULL DEFAULT 'personal',
                    sync_state TEXT NOT NULL DEFAULT 'localOnly',
                    folder_id INTEGER NOT NULL,
                    code_version TEXT NOT NULL,
                    section_id INTEGER NOT NULL,
                    added_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL DEFAULT '',
                    deleted_at TEXT,
                    PRIMARY KEY(folder_id, code_version, section_id)
                );
                """
            )
            try connection.execute(
                """
                INSERT INTO folder_sections (
                    client_id, owner_id, visibility, sync_state, folder_id,
                    code_version, section_id, added_at, updated_at, deleted_at
                )
                SELECT
                    client_id, owner_id, visibility, sync_state, folder_id,
                    code_version, section_id, added_at, updated_at, deleted_at
                FROM folder_sections_legacy;
                """
            )
            try connection.execute("DROP TABLE folder_sections_legacy;")
            try connection.execute(
                "CREATE INDEX idx_folder_sections_section ON folder_sections(section_id, code_version);"
            )
            try connection.execute(
                "CREATE INDEX idx_folder_sections_folder ON folder_sections(folder_id);"
            )
            try connection.execute(
                "CREATE INDEX idx_folder_sections_version_section ON folder_sections(code_version, section_id);"
            )
            try connection.execute(
                "CREATE INDEX idx_folder_sections_folder_version_added ON folder_sections(folder_id, code_version, added_at);"
            )
        }
    }

    private func hasUniqueIndex(table: String, columns expectedColumns: [String]) throws -> Bool {
        let indexList = try connection.prepare("PRAGMA index_list(\(table));")
        defer { connection.finalize(indexList) }
        while try connection.step(indexList) == SQLITE_ROW {
            guard connection.int(at: 2, in: indexList) == 1 else { continue }
            let indexName = connection.string(at: 1, in: indexList)
            let indexInfo = try connection.prepare("PRAGMA index_info(\(indexName));")
            defer { connection.finalize(indexInfo) }
            var columns: [String] = []
            while try connection.step(indexInfo) == SQLITE_ROW {
                columns.append(connection.string(at: 2, in: indexInfo))
            }
            if columns == expectedColumns {
                return true
            }
        }
        return false
    }

    private func hasPrimaryKey(table: String, columns expectedColumns: [String]) throws -> Bool {
        let statement = try connection.prepare("PRAGMA table_info(\(table));")
        defer { connection.finalize(statement) }

        var columnsByPosition: [Int: String] = [:]
        while try connection.step(statement) == SQLITE_ROW {
            let columnName = connection.string(at: 1, in: statement)
            let position = connection.int(at: 5, in: statement)
            if position > 0 {
                columnsByPosition[position] = columnName
            }
        }

        let actualColumns = columnsByPosition.keys.sorted().compactMap { columnsByPosition[$0] }
        return actualColumns.map { $0.lowercased() } == expectedColumns.map { $0.lowercased() }
    }

    private func columnNames(in table: String) throws -> Set<String> {
        let statement = try connection.prepare("PRAGMA table_info(\(table));")
        defer { connection.finalize(statement) }
        var columns: Set<String> = []
        while try connection.step(statement) == SQLITE_ROW {
            columns.insert(connection.string(at: 1, in: statement))
        }
        return columns
    }

    #if DEBUG
    func debugSchemaValidationMessages() throws -> [String] {
        let requiredColumns: [String: Set<String>] = [
            "bookmarks": [
                "id", "client_id", "owner_id", "visibility", "sync_state",
                "code_version", "section_id", "created_at", "updated_at", "deleted_at"
            ],
            "notes": [
                "id", "client_id", "owner_id", "visibility", "sync_state",
                "code_version", "section_id", "block_id", "body", "created_at", "updated_at", "deleted_at"
            ],
            "bookmark_tags": [
                "client_id", "owner_id", "visibility", "sync_state",
                "code_version", "section_id", "block_id", "tag", "created_at", "updated_at", "deleted_at"
            ],
            "folders": [
                "id", "client_id", "owner_id", "visibility", "sync_state",
                "code_version", "folder_type", "name", "address", "description", "structured_facts_json", "color_hex", "sort_order",
                "archived_at", "created_at", "updated_at", "deleted_at", "open_questions_json", "records_checklist_json"
            ],
            "folder_sections": [
                "client_id", "owner_id", "visibility", "sync_state", "folder_id",
                "code_version", "section_id", "added_at", "updated_at", "deleted_at"
            ],
            "sync_queue": [
                "id", "client_id", "entity_type", "operation_type", "payload_json",
                "state", "attempt_count", "last_error", "created_at", "updated_at", "mutation_updated_at"
            ]
        ]

        var messages: [String] = []
        for table in requiredColumns.keys.sorted() {
            let actualColumns = try columnNames(in: table)
            let missingColumns = requiredColumns[table, default: []].subtracting(actualColumns)
            if !missingColumns.isEmpty {
                messages.append("\(table) missing columns: \(missingColumns.sorted().joined(separator: ", "))")
            }
        }
        return messages
    }
    #endif

    private func backfillSyncColumns() throws {
        let now = isoFormatter.string(from: Date())
        try connection.execute("UPDATE bookmarks SET client_id = lower(hex(randomblob(16))) WHERE client_id = '';")
        try connection.execute("UPDATE bookmarks SET owner_id = '\(localOwnerID)' WHERE owner_id = '';")
        try connection.execute("UPDATE bookmarks SET visibility = '\(personalVisibility)' WHERE visibility = '';")
        try connection.execute("UPDATE bookmarks SET sync_state = '\(localOnlySyncState)' WHERE sync_state = '';")
        try connection.execute("UPDATE bookmarks SET updated_at = created_at WHERE updated_at = '';")
        try connection.execute("UPDATE notes SET client_id = lower(hex(randomblob(16))) WHERE client_id = '';")
        try connection.execute("UPDATE notes SET owner_id = '\(localOwnerID)' WHERE owner_id = '';")
        try connection.execute("UPDATE notes SET visibility = '\(personalVisibility)' WHERE visibility = '';")
        try connection.execute("UPDATE notes SET sync_state = '\(localOnlySyncState)' WHERE sync_state = '';")
        try connection.execute("UPDATE notes SET created_at = '\(now)' WHERE created_at = '';")
        try connection.execute("UPDATE bookmark_tags SET client_id = lower(hex(randomblob(16))) WHERE client_id = '';")
        try connection.execute("UPDATE bookmark_tags SET owner_id = '\(localOwnerID)' WHERE owner_id = '';")
        try connection.execute("UPDATE bookmark_tags SET visibility = '\(personalVisibility)' WHERE visibility = '';")
        try connection.execute("UPDATE bookmark_tags SET sync_state = '\(localOnlySyncState)' WHERE sync_state = '';")
        try connection.execute("UPDATE bookmark_tags SET updated_at = created_at WHERE updated_at = '';")
        try connection.execute("UPDATE bookmark_tags SET block_id = '' WHERE block_id IS NULL;")
        try connection.execute("UPDATE folders SET client_id = lower(hex(randomblob(16))) WHERE client_id = '';")
        try connection.execute("UPDATE folders SET owner_id = '\(localOwnerID)' WHERE owner_id = '';")
        try connection.execute("UPDATE folders SET visibility = '\(personalVisibility)' WHERE visibility = '';")
        try connection.execute("UPDATE folders SET sync_state = '\(localOnlySyncState)' WHERE sync_state = '';")
        try connection.execute("UPDATE folders SET folder_type = 'project' WHERE folder_type IS NULL OR lower(trim(folder_type)) NOT IN ('project', 'reference');")
        try connection.execute("UPDATE folders SET updated_at = created_at WHERE updated_at = '';")
        try connection.execute("UPDATE folder_sections SET client_id = lower(hex(randomblob(16))) WHERE client_id = '';")
        try connection.execute("UPDATE folder_sections SET owner_id = '\(localOwnerID)' WHERE owner_id = '';")
        try connection.execute("UPDATE folder_sections SET visibility = '\(personalVisibility)' WHERE visibility = '';")
        try connection.execute("UPDATE folder_sections SET sync_state = '\(localOnlySyncState)' WHERE sync_state = '';")
        try connection.execute("UPDATE folder_sections SET updated_at = added_at WHERE updated_at = '';")
        try connection.execute("UPDATE notes SET updated_at = '\(now)' WHERE updated_at = '';")
        try connection.execute("UPDATE sync_queue SET mutation_updated_at = created_at WHERE mutation_updated_at = '';")
    }

    @discardableResult
    func pendingSyncQueueItems(limit: Int = 100) throws -> [SyncQueueItem] {
        try syncQueueItems(state: pendingQueueState, limit: limit)
    }

    func failedSyncQueueItems(limit: Int = 100) throws -> [SyncQueueItem] {
        try syncQueueItems(state: failedQueueState, limit: limit)
    }

    func nextSyncQueueItems(limit: Int) throws -> [SyncQueueItem] {
        try syncQueueItems(state: pendingQueueState, limit: limit, readyToSend: true)
    }

    private func syncQueueItems(state: String, limit: Int, readyToSend: Bool = false) throws -> [SyncQueueItem] {
        // Keep the removal and its Undo in order across failed or interrupted
        // uploads without blocking unrelated evidence from synchronizing.
        let evidenceOrder = readyToSend ? """
          AND (json_extract(candidate.payload_json, '$.values.evidenceRemovalID') IS NULL OR NOT EXISTS (
            SELECT 1 FROM sync_queue prior
            WHERE prior.id < candidate.id AND prior.entity_type = 'folderSection' AND prior.state <> '\(syncedQueueState)'
              AND json_extract(prior.payload_json, '$.folderID') = json_extract(candidate.payload_json, '$.folderID')
              AND json_extract(prior.payload_json, '$.sectionID') = json_extract(candidate.payload_json, '$.sectionID')
              AND json_extract(prior.payload_json, '$.codeVersion') = json_extract(candidate.payload_json, '$.codeVersion')
          ))
        """ : ""
        let statement = try connection.prepare(
            """
            SELECT id, client_id, entity_type, operation_type, payload_json, state, attempt_count, created_at, updated_at, last_error, mutation_updated_at
            FROM sync_queue candidate
            WHERE state = ? \(evidenceOrder)
            ORDER BY created_at ASC, id ASC
            LIMIT ?;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: state, index: 1, to: statement)
        sqlite3_bind_int64(statement, 2, Int64(max(limit, 1)))

        var items: [SyncQueueItem] = []
        while try connection.step(statement) == SQLITE_ROW {
            let payloadData = Data(connection.string(at: 4, in: statement).utf8)
            guard let entityType = SyncEntityType(rawValue: connection.string(at: 2, in: statement)),
                  let operationType = SyncOperationType(rawValue: connection.string(at: 3, in: statement)),
                  let payload = try? jsonDecoder.decode(SyncQueuePayload.self, from: payloadData),
                  let state = SyncQueueState(rawValue: connection.string(at: 5, in: statement))
            else {
                continue
            }

            items.append(
                SyncQueueItem(
                    id: connection.int64(at: 0, in: statement),
                    clientID: connection.string(at: 1, in: statement),
                    entityType: entityType,
                    operationType: operationType,
                    payload: payload,
                    state: state,
                    attemptCount: Int(connection.int64(at: 6, in: statement)),
                    createdAt: isoFormatter.date(from: connection.string(at: 7, in: statement)) ?? Date.distantPast,
                    updatedAt: isoFormatter.date(from: connection.string(at: 8, in: statement)) ?? Date.distantPast,
                    mutationUpdatedAt: isoFormatter.date(from: connection.string(at: 10, in: statement)) ?? Date.distantPast,
                    lastError: connection.stringOrNil(at: 9, in: statement)
                )
            )
        }
        return items
    }

    func prepareSyncQueueForProcessing(now: Date = Date()) throws {
        let staleClaimCutoff = isoFormatter.string(from: now.addingTimeInterval(-staleInFlightInterval))
        let recoverStatement = try connection.prepare(
            """
            UPDATE sync_queue
            SET state = ?, updated_at = ?, last_error = ?
            WHERE state = ? AND updated_at <= ?;
            """
        )
        defer { connection.finalize(recoverStatement) }
        try connection.bind(text: pendingQueueState, index: 1, to: recoverStatement)
        try connection.bind(text: isoFormatter.string(from: now), index: 2, to: recoverStatement)
        try connection.bind(text: "Recovered an interrupted sync attempt.", index: 3, to: recoverStatement)
        try connection.bind(text: inFlightQueueState, index: 4, to: recoverStatement)
        try connection.bind(text: staleClaimCutoff, index: 5, to: recoverStatement)
        _ = try connection.step(recoverStatement)

        let failedStatement = try connection.prepare(
            """
            SELECT id, attempt_count, updated_at
            FROM sync_queue
            WHERE state = ? AND (attempt_count < ? OR last_error LIKE '[transport] %'
              OR last_error IN (?, ?, ?, ?))
              AND COALESCE(last_error, '') NOT LIKE '[SERVER_NEWER] %'
              AND COALESCE(last_error, '') NOT LIKE '[EQUAL_TIMESTAMP_CONFLICT] %'
            ORDER BY updated_at ASC, id ASC;
            """
        )
        defer { connection.finalize(failedStatement) }
        try connection.bind(text: failedQueueState, index: 1, to: failedStatement)
        sqlite3_bind_int64(failedStatement, 2, Int64(maximumAutomaticSyncAttempts))
        // Older clients persisted only the localized transport description.
        let legacyErrors: [URLError.Code] = [.timedOut, .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost]
        for (index, code) in legacyErrors.enumerated() {
            try connection.bind(text: URLError(code).localizedDescription, index: Int32(index + 3), to: failedStatement)
        }

        var retryItemIDs: [Int64] = []
        while try connection.step(failedStatement) == SQLITE_ROW {
            let itemID = connection.int64(at: 0, in: failedStatement)
            let attemptCount = max(Int(connection.int64(at: 1, in: failedStatement)), 1)
            let failedAt = isoFormatter.date(from: connection.string(at: 2, in: failedStatement)) ?? .distantPast
            if now.timeIntervalSince(failedAt) >= automaticRetryDelay(attemptCount: attemptCount) {
                retryItemIDs.append(itemID)
            }
        }
        guard !retryItemIDs.isEmpty else { return }

        let retryStatement = try connection.prepare(
            """
            UPDATE sync_queue
            SET state = ?, updated_at = ?
            WHERE id = ? AND state = ?;
            """
        )
        defer { connection.finalize(retryStatement) }
        let retryAt = isoFormatter.string(from: now)
        for itemID in retryItemIDs {
            sqlite3_reset(retryStatement)
            sqlite3_clear_bindings(retryStatement)
            try connection.bind(text: pendingQueueState, index: 1, to: retryStatement)
            try connection.bind(text: retryAt, index: 2, to: retryStatement)
            sqlite3_bind_int64(retryStatement, 3, itemID)
            try connection.bind(text: failedQueueState, index: 4, to: retryStatement)
            _ = try connection.step(retryStatement)
        }
    }

    func unresolvedSyncQueueCount() throws -> Int {
        try countRows(sql: "SELECT COUNT(*) FROM sync_queue WHERE state != 'synced';")
    }

    private func automaticRetryDelay(attemptCount: Int) -> TimeInterval {
        let exponent = min(max(attemptCount - 1, 0), 6)
        return min(5 * pow(2, Double(exponent)), 5 * 60)
    }

    func markSyncQueueItemsInFlight(ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        let statement = try connection.prepare(
            """
            UPDATE sync_queue
            SET state = ?, updated_at = ?, last_error = NULL
            WHERE id = ? AND state IN (?, ?);
            """
        )
        defer { connection.finalize(statement) }
        let now = isoFormatter.string(from: Date())
        for id in ids {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            try connection.bind(text: inFlightQueueState, index: 1, to: statement)
            try connection.bind(text: now, index: 2, to: statement)
            sqlite3_bind_int64(statement, 3, id)
            try connection.bind(text: pendingQueueState, index: 4, to: statement)
            try connection.bind(text: failedQueueState, index: 5, to: statement)
            _ = try connection.step(statement)
        }
    }

    func markSyncQueueItemSynced(id: Int64) throws {
        guard let item = try syncQueueItem(id: id) else { return }
        try performTransaction {
            let statement = try connection.prepare(
                """
                UPDATE sync_queue
                SET state = ?, updated_at = ?, last_error = NULL
                WHERE id = ?;
                """
            )
            defer { connection.finalize(statement) }
            try connection.bind(text: syncedQueueState, index: 1, to: statement)
            try connection.bind(text: isoFormatter.string(from: Date()), index: 2, to: statement)
            sqlite3_bind_int64(statement, 3, id)
            _ = try connection.step(statement)
            if try !hasUnresolvedQueueItem(matching: item, excludingID: id) {
                try markLocalEntitySynced(for: item)
            }
        }
    }

    private func hasUnresolvedQueueItem(matching item: SyncQueueItem, excludingID: Int64) throws -> Bool {
        let statement = try connection.prepare(
            """
            SELECT payload_json
            FROM sync_queue
            WHERE id <> ? AND entity_type = ? AND state <> ?;
            """
        )
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, excludingID)
        try connection.bind(text: item.entityType.rawValue, index: 2, to: statement)
        try connection.bind(text: syncedQueueState, index: 3, to: statement)
        while try connection.step(statement) == SQLITE_ROW {
            let data = Data(connection.string(at: 0, in: statement).utf8)
            guard let payload = try? jsonDecoder.decode(SyncQueuePayload.self, from: data) else { continue }
            if queuePayload(payload, matches: item.payload, entityType: item.entityType) {
                return true
            }
        }
        return false
    }

    private func queuePayload(_ lhs: SyncQueuePayload, matches rhs: SyncQueuePayload, entityType: SyncEntityType) -> Bool {
        guard lhs.codeVersion == rhs.codeVersion else { return false }
        switch entityType {
        case .bookmark:
            return lhs.sectionID == rhs.sectionID
        case .note, .tagSet:
            return lhs.sectionID == rhs.sectionID && lhs.values["blockID", default: ""] == rhs.values["blockID", default: ""]
        case .folder:
            if let leftID = lhs.folderID, let rightID = rhs.folderID, leftID == rightID { return true }
            let leftClientID = lhs.clientID ?? lhs.values["clientID"]
            let rightClientID = rhs.clientID ?? rhs.values["clientID"]
            return leftClientID?.isEmpty == false && leftClientID == rightClientID
        case .folderSection:
            return lhs.folderID == rhs.folderID && lhs.sectionID == rhs.sectionID
        case .continuity, .codeVersionUserData:
            return true
        }
    }

    private func markLocalEntitySynced(for item: SyncQueueItem) throws {
        let payload = item.payload
        switch item.entityType {
        case .bookmark:
            guard let sectionID = payload.sectionID else { return }
            let statement = try connection.prepare(
                "UPDATE bookmarks SET sync_state = ? WHERE code_version = ? AND section_id = ?;"
            )
            defer { connection.finalize(statement) }
            try connection.bind(text: syncedContentState, index: 1, to: statement)
            try connection.bind(text: payload.codeVersion, index: 2, to: statement)
            sqlite3_bind_int64(statement, 3, sectionID)
            _ = try connection.step(statement)
        case .note:
            guard let sectionID = payload.sectionID else { return }
            let statement = try connection.prepare(
                "UPDATE notes SET sync_state = ? WHERE code_version = ? AND section_id = ? AND block_id = ?;"
            )
            defer { connection.finalize(statement) }
            try connection.bind(text: syncedContentState, index: 1, to: statement)
            try connection.bind(text: payload.codeVersion, index: 2, to: statement)
            sqlite3_bind_int64(statement, 3, sectionID)
            try connection.bind(text: payload.values["blockID"] ?? "", index: 4, to: statement)
            _ = try connection.step(statement)
        case .tagSet:
            guard let sectionID = payload.sectionID else { return }
            let statement = try connection.prepare(
                "UPDATE bookmark_tags SET sync_state = ? WHERE code_version = ? AND section_id = ? AND block_id = ?;"
            )
            defer { connection.finalize(statement) }
            try connection.bind(text: syncedContentState, index: 1, to: statement)
            try connection.bind(text: payload.codeVersion, index: 2, to: statement)
            sqlite3_bind_int64(statement, 3, sectionID)
            try connection.bind(text: payload.values["blockID"] ?? "", index: 4, to: statement)
            _ = try connection.step(statement)
        case .folder:
            let statement = try connection.prepare(
                "UPDATE folders SET sync_state = ? WHERE code_version = ? AND (id = ? OR client_id = ?);"
            )
            defer { connection.finalize(statement) }
            try connection.bind(text: syncedContentState, index: 1, to: statement)
            try connection.bind(text: payload.codeVersion, index: 2, to: statement)
            sqlite3_bind_int64(statement, 3, payload.folderID ?? -1)
            try connection.bind(text: payload.clientID ?? payload.values["clientID"] ?? "", index: 4, to: statement)
            _ = try connection.step(statement)
        case .folderSection:
            guard let folderID = payload.folderID, let sectionID = payload.sectionID else { return }
            let statement = try connection.prepare(
                "UPDATE folder_sections SET sync_state = ? WHERE code_version = ? AND folder_id = ? AND section_id = ?;"
            )
            defer { connection.finalize(statement) }
            try connection.bind(text: syncedContentState, index: 1, to: statement)
            try connection.bind(text: payload.codeVersion, index: 2, to: statement)
            sqlite3_bind_int64(statement, 3, folderID)
            sqlite3_bind_int64(statement, 4, sectionID)
            _ = try connection.step(statement)
        case .continuity, .codeVersionUserData:
            break
        }
    }

    func markSyncQueueItemFailed(id: Int64, errorMessage: String) throws {
        let statement = try connection.prepare(
            """
            UPDATE sync_queue
            SET state = ?, attempt_count = attempt_count + 1, last_error = ?, updated_at = ?
            WHERE id = ?;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: failedQueueState, index: 1, to: statement)
        try connection.bind(text: String(errorMessage.prefix(500)), index: 2, to: statement)
        try connection.bind(text: isoFormatter.string(from: Date()), index: 3, to: statement)
        sqlite3_bind_int64(statement, 4, id)
        _ = try connection.step(statement)
    }

    func resetFailedSyncQueueItems() throws {
        let statement = try connection.prepare(
            """
            UPDATE sync_queue
            SET state = ?, updated_at = ?
            WHERE state = ?;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: pendingQueueState, index: 1, to: statement)
        try connection.bind(text: isoFormatter.string(from: Date()), index: 2, to: statement)
        try connection.bind(text: failedQueueState, index: 3, to: statement)
        _ = try connection.step(statement)
    }

    func deleteAllUserData() throws {
        try performTransaction {
            for table in [
                "folder_sections",
                "bookmark_tags",
                "notes",
                "bookmarks",
                "folders",
                "sync_queue",
                "remote_evidence",
                "sync_checkpoints"
            ] {
                let statement = try connection.prepare("DELETE FROM \(table);")
                defer { connection.finalize(statement) }
                _ = try connection.step(statement)
            }
        }
    }

    func retrySyncQueueItems(ids: [Int64], mutationUpdatedAt: Date) throws {
        guard !ids.isEmpty else { return }
        let statement = try connection.prepare(
            """
            UPDATE sync_queue
            SET state = ?, attempt_count = 0, last_error = NULL,
                updated_at = ?, mutation_updated_at = ?
            WHERE id = ? AND state = ?;
            """
        )
        defer { connection.finalize(statement) }
        let timestamp = isoFormatter.string(from: mutationUpdatedAt)
        for id in ids {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            try connection.bind(text: pendingQueueState, index: 1, to: statement)
            try connection.bind(text: timestamp, index: 2, to: statement)
            try connection.bind(text: timestamp, index: 3, to: statement)
            sqlite3_bind_int64(statement, 4, id)
            try connection.bind(text: failedQueueState, index: 5, to: statement)
            _ = try connection.step(statement)
        }
    }

    #if DEBUG
    func debugSyncQueueLifecycleValidationMessages() throws -> [String] {
        let itemID = try enqueueSyncOperation(
            entityType: .codeVersionUserData,
            operationType: .replace,
            payload: SyncQueuePayload(
                codeVersion: "__debug_sync_queue_lifecycle__",
                values: ["scope": "diagnostic"]
            )
        )
        defer { try? deleteSyncQueueItem(id: itemID) }

        guard let originalItem = try syncQueueItem(id: itemID), originalItem.state == .pending else {
            return ["Sync queue lifecycle validation failed before claim."]
        }

        try markSyncQueueItemsInFlight(ids: [itemID])
        guard let claimedItem = try syncQueueItem(id: itemID),
              claimedItem.state == .inFlight,
              claimedItem.mutationUpdatedAt == originalItem.mutationUpdatedAt
        else {
            return ["Sync queue lifecycle validation failed to mark in-flight."]
        }

        try markSyncQueueItemFailed(id: itemID, errorMessage: "debug validation")
        guard let failedItem = try syncQueueItem(id: itemID),
              failedItem.state == .failed,
              failedItem.attemptCount > 0
        else {
            return ["Sync queue lifecycle validation failed to record failure."]
        }

        try prepareSyncQueueForProcessing(now: failedItem.updatedAt.addingTimeInterval(automaticRetryDelay(attemptCount: failedItem.attemptCount) + 1))
        guard try syncQueueItem(id: itemID)?.state == .pending else {
            return ["Sync queue lifecycle validation failed to prepare automatic retry."]
        }

        try markSyncQueueItemsInFlight(ids: [itemID])
        let interruptedItem = try syncQueueItem(id: itemID)
        try prepareSyncQueueForProcessing(now: (interruptedItem?.updatedAt ?? Date()).addingTimeInterval(staleInFlightInterval + 1))
        guard try syncQueueItem(id: itemID)?.state == .pending else {
            return ["Sync queue lifecycle validation failed to recover an interrupted claim."]
        }

        try markSyncQueueItemSynced(id: itemID)
        guard try syncQueueItem(id: itemID)?.state == .synced else {
            return ["Sync queue lifecycle validation failed to mark synced."]
        }

        return []
    }
    #endif

    @discardableResult
    private func enqueueSyncOperation(
        entityType: SyncEntityType,
        operationType: SyncOperationType,
        payload: SyncQueuePayload
    ) throws -> Int64 {
        let payloadData = try jsonEncoder.encode(payload)
        guard let payloadJSON = String(data: payloadData, encoding: .utf8) else {
            throw NSError(
                domain: "UserDataStore",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Unable to encode sync queue payload."]
            )
        }

        let statement = try connection.prepare(
            """
            INSERT INTO sync_queue (
                client_id, entity_type, operation_type, payload_json, state,
                attempt_count, created_at, updated_at, mutation_updated_at
            )
            VALUES (?, ?, ?, ?, ?, 0, ?, ?, ?);
            """
        )
        defer { connection.finalize(statement) }
        let now = isoFormatter.string(from: Date())
        try connection.bind(text: UUID().uuidString, index: 1, to: statement)
        try connection.bind(text: entityType.rawValue, index: 2, to: statement)
        try connection.bind(text: operationType.rawValue, index: 3, to: statement)
        try connection.bind(text: payloadJSON, index: 4, to: statement)
        try connection.bind(text: pendingQueueState, index: 5, to: statement)
        try connection.bind(text: now, index: 6, to: statement)
        try connection.bind(text: now, index: 7, to: statement)
        try connection.bind(text: now, index: 8, to: statement)
        _ = try connection.step(statement)
        return connection.lastInsertedRowID()
    }

    private func enqueueSyncOperationIfPossible(
        entityType: SyncEntityType,
        operationType: SyncOperationType,
        payload: SyncQueuePayload
    ) {
        do {
            try enqueueSyncOperation(entityType: entityType, operationType: operationType, payload: payload)
        } catch {
            #if DEBUG
            print("permitext diagnostics: sync queue insert failed: \(error.localizedDescription)")
            #endif
        }
    }

    func queueContinuityContext(codeVersion: String, values: [String: String]) throws {
        guard !codeVersion.isEmpty else { return }
        try coalescePendingContinuityQueueItems()
        try enqueueSyncOperation(
            entityType: .continuity,
            operationType: .replace,
            payload: SyncQueuePayload(codeVersion: codeVersion, values: values)
        )
    }

    private func coalescePendingContinuityQueueItems() throws {
        let statement = try connection.prepare(
            """
            DELETE FROM sync_queue
            WHERE entity_type = ?
              AND state = ?;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: SyncEntityType.continuity.rawValue, index: 1, to: statement)
        try connection.bind(text: pendingQueueState, index: 2, to: statement)
        _ = try connection.step(statement)
    }

    private func syncQueueItem(id: Int64) throws -> SyncQueueItem? {
        let statement = try connection.prepare(
            """
            SELECT id, client_id, entity_type, operation_type, payload_json, state, attempt_count, created_at, updated_at, last_error, mutation_updated_at
            FROM sync_queue
            WHERE id = ?
            LIMIT 1;
            """
        )
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, id)
        guard try connection.step(statement) == SQLITE_ROW else { return nil }
        return syncQueueItem(from: statement)
    }

    private func syncQueueItem(from statement: OpaquePointer) -> SyncQueueItem? {
        let payloadData = Data(connection.string(at: 4, in: statement).utf8)
        guard let entityType = SyncEntityType(rawValue: connection.string(at: 2, in: statement)),
              let operationType = SyncOperationType(rawValue: connection.string(at: 3, in: statement)),
              let payload = try? jsonDecoder.decode(SyncQueuePayload.self, from: payloadData),
              let state = SyncQueueState(rawValue: connection.string(at: 5, in: statement))
        else {
            return nil
        }

        return SyncQueueItem(
            id: connection.int64(at: 0, in: statement),
            clientID: connection.string(at: 1, in: statement),
            entityType: entityType,
            operationType: operationType,
            payload: payload,
            state: state,
            attemptCount: Int(connection.int64(at: 6, in: statement)),
            createdAt: isoFormatter.date(from: connection.string(at: 7, in: statement)) ?? Date.distantPast,
            updatedAt: isoFormatter.date(from: connection.string(at: 8, in: statement)) ?? Date.distantPast,
            mutationUpdatedAt: isoFormatter.date(from: connection.string(at: 10, in: statement)) ?? Date.distantPast,
            lastError: connection.stringOrNil(at: 9, in: statement)
        )
    }

    private func deleteSyncQueueItem(id: Int64) throws {
        let statement = try connection.prepare(
            """
            DELETE FROM sync_queue
            WHERE id = ?;
            """
        )
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, id)
        _ = try connection.step(statement)
    }


    // MARK: - Tags

    /// Returns the tags associated with a single annotation target, in the
    /// order they were added (oldest first).
    func tags(sectionID: Int64, codeVersion: String) throws -> [String] {
        try tags(sectionID: sectionID, blockID: "", codeVersion: codeVersion)
    }

    func tags(sectionID: Int64, blockID: String, codeVersion: String) throws -> [String] {
        let normalizedBlockID = blockID.trimmingCharacters(in: .whitespacesAndNewlines)
        let statement = try connection.prepare(
            """
            SELECT tag
            FROM bookmark_tags
            WHERE code_version = ? AND section_id = ? AND block_id = ?
            ORDER BY created_at ASC;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)
        sqlite3_bind_int64(statement, 2, sectionID)
        try connection.bind(text: normalizedBlockID, index: 3, to: statement)

        var tags: [String] = []
        while try connection.step(statement) == SQLITE_ROW {
            tags.append(connection.string(at: 0, in: statement))
        }
        return tags
    }

    /// Returns every tagged section for the given code version, keyed by
    /// sectionID. Used by the bookmarks list so we can show tag chips without
    /// running a query per row.
    func tagsBySectionID(codeVersion: String) throws -> [Int64: [String]] {
        let statement = try connection.prepare(
            """
            SELECT section_id, tag, MIN(created_at) AS first_created
            FROM bookmark_tags
            WHERE code_version = ?
            GROUP BY section_id, tag
            ORDER BY section_id ASC, first_created ASC;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)

        var entries: [Int64: [String]] = [:]
        while try connection.step(statement) == SQLITE_ROW {
            let sectionID = connection.int64(at: 0, in: statement)
            let tag = connection.string(at: 1, in: statement)
            entries[sectionID, default: []].append(tag)
        }
        return entries
    }

    /// Replaces the tag set for one annotation target. Empty `tags` clears the row.
    func setTags(_ tags: [String], sectionID: Int64, codeVersion: String) throws {
        try setTags(tags, sectionID: sectionID, blockID: "", codeVersion: codeVersion)
    }

    func setTags(_ tags: [String], sectionID: Int64, blockID: String, codeVersion: String) throws {
        let normalizedBlockID = blockID.trimmingCharacters(in: .whitespacesAndNewlines)
        // Normalize: trim, drop empty, de-dupe case-insensitively while
        // preserving the user's preferred casing (first occurrence wins).
        var seen = Set<String>()
        let cleaned = tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .filter { seen.insert($0.lowercased()).inserted }

        try connection.withExclusiveAccess {
            try connection.execute("BEGIN IMMEDIATE TRANSACTION;")
            do {
                let delete = try connection.prepare(
                    """
                    DELETE FROM bookmark_tags
                    WHERE code_version = ? AND section_id = ? AND block_id = ?;
                    """
                )
                defer { connection.finalize(delete) }
                try connection.bind(text: codeVersion, index: 1, to: delete)
                sqlite3_bind_int64(delete, 2, sectionID)
                try connection.bind(text: normalizedBlockID, index: 3, to: delete)
                _ = try connection.step(delete)

                if !cleaned.isEmpty {
                    let timestamp = isoFormatter.string(from: Date())
                    let insert = try connection.prepare(
                        """
                        INSERT INTO bookmark_tags (
                            code_version, section_id, block_id, tag, created_at, updated_at, client_id,
                            owner_id, visibility, sync_state
                        )
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                        """
                    )
                    defer { connection.finalize(insert) }

                    for tag in cleaned {
                        sqlite3_reset(insert)
                        sqlite3_clear_bindings(insert)
                        try connection.bind(text: codeVersion, index: 1, to: insert)
                        sqlite3_bind_int64(insert, 2, sectionID)
                        try connection.bind(text: normalizedBlockID, index: 3, to: insert)
                        try connection.bind(text: tag, index: 4, to: insert)
                        try connection.bind(text: timestamp, index: 5, to: insert)
                        try connection.bind(text: timestamp, index: 6, to: insert)
                        try connection.bind(text: UUID().uuidString, index: 7, to: insert)
                        try connection.bind(text: localOwnerID, index: 8, to: insert)
                        try connection.bind(text: personalVisibility, index: 9, to: insert)
                        try connection.bind(text: pendingSyncState, index: 10, to: insert)
                        _ = try connection.step(insert)
                    }
                }

                try connection.execute("COMMIT;")
                var values = ["tags": cleaned.joined(separator: "\n")]
                if !normalizedBlockID.isEmpty {
                    values["blockID"] = normalizedBlockID
                }
                enqueueSyncOperationIfPossible(
                    entityType: .tagSet,
                    operationType: .replace,
                    payload: SyncQueuePayload(
                        codeVersion: codeVersion,
                        sectionID: sectionID,
                        values: values
                    )
                )
            } catch {
                try? connection.execute("ROLLBACK;")
                throw error
            }
        }
    }

    /// Returns every distinct tag in use for this code version with the
    /// number of bookmarks that carry it. Powers the tag chip filter on
    /// the Saved screen.
    func tagUsageCounts(codeVersion: String) throws -> [(tag: String, count: Int)] {
        let statement = try connection.prepare(
            """
            SELECT tag, COUNT(*) AS uses
            FROM bookmark_tags
            WHERE code_version = ?
            GROUP BY tag
            ORDER BY uses DESC, tag COLLATE NOCASE ASC;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)

        var rows: [(tag: String, count: Int)] = []
        while try connection.step(statement) == SQLITE_ROW {
            let tag = connection.string(at: 0, in: statement)
            let count = Int(connection.int64(at: 1, in: statement))
            rows.append((tag, count))
        }
        return rows
    }

    /// Removes all tags belonging to a section. Empty blockID targets section-level tags.
    func clearTags(sectionID: Int64, codeVersion: String) throws {
        try clearTags(sectionID: sectionID, blockID: "", codeVersion: codeVersion)
    }

    func clearTags(sectionID: Int64, blockID: String, codeVersion: String) throws {
        let normalizedBlockID = blockID.trimmingCharacters(in: .whitespacesAndNewlines)
        let statement = try connection.prepare(
            """
            DELETE FROM bookmark_tags
            WHERE code_version = ? AND section_id = ? AND block_id = ?;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)
        sqlite3_bind_int64(statement, 2, sectionID)
        try connection.bind(text: normalizedBlockID, index: 3, to: statement)
        _ = try connection.step(statement)
        var values: [String: String] = [:]
        if !normalizedBlockID.isEmpty {
            values["blockID"] = normalizedBlockID
        }
        enqueueSyncOperationIfPossible(
            entityType: .tagSet,
            operationType: .delete,
            payload: SyncQueuePayload(codeVersion: codeVersion, sectionID: sectionID, values: values)
        )
    }

    func clearBookmarks(codeVersion: String) throws {
        try performTransaction {
            for equivalentVersion in UserContentSyncCodeVersion.equivalentLocalVersions(codeVersion) {
                try deleteRows(sql: "DELETE FROM remote_evidence WHERE code_version = ?;", codeVersion: equivalentVersion)
                try deleteRows(sql: "DELETE FROM bookmarks WHERE code_version = ?;", codeVersion: equivalentVersion)
                // Folder membership references bookmarks. Wipe the junction so
                // folders don't keep ghost section IDs after Clear Bookmarks.
                try deleteRows(sql: "DELETE FROM folder_sections WHERE code_version = ?;", codeVersion: equivalentVersion)
            }
        }

        enqueueSyncOperationIfPossible(
            entityType: .codeVersionUserData,
            operationType: .delete,
            payload: SyncQueuePayload(
                codeVersion: codeVersion,
                values: ["scope": "bookmarks"]
            )
        )
    }

    /// Removes saved sections and their Project memberships across every code
    /// represented in the account. One canonical bulk-clear mutation is queued
    /// per code so another device cannot restore records from a different code
    /// after the local clear.
    func clearAllBookmarks() throws {
        let statement = try connection.prepare(
            """
            SELECT code_version FROM bookmarks
            UNION
            SELECT code_version FROM folder_sections
            ORDER BY code_version ASC;
            """
        )
        defer { connection.finalize(statement) }

        // Include every code the app can sync even when this device has not
        // hydrated that code yet; otherwise a server-only bookmark could
        // survive and reappear after the next pull.
        var canonicalVersions = Set(UserContentSyncCodeVersion.allCanonicalNYC)
        while try connection.step(statement) == SQLITE_ROW {
            canonicalVersions.insert(
                UserContentSyncCodeVersion.server(connection.string(at: 0, in: statement))
            )
        }
        for codeVersion in canonicalVersions.sorted() {
            try clearBookmarks(codeVersion: codeVersion)
        }
    }

    func clearNotes(codeVersion: String) throws {
        for equivalentVersion in UserContentSyncCodeVersion.equivalentLocalVersions(codeVersion) {
            try deleteRows(sql: "DELETE FROM notes WHERE code_version = ?;", codeVersion: equivalentVersion)
        }
        enqueueSyncOperationIfPossible(
            entityType: .codeVersionUserData,
            operationType: .delete,
            payload: SyncQueuePayload(
                codeVersion: codeVersion,
                values: ["scope": "notes"]
            )
        )
    }

    /// Removes every tag for the given code version. Bookmarks and notes are kept.
    func clearAllTags(codeVersion: String) throws {
        for equivalentVersion in UserContentSyncCodeVersion.equivalentLocalVersions(codeVersion) {
            try deleteRows(sql: "DELETE FROM bookmark_tags WHERE code_version = ?;", codeVersion: equivalentVersion)
        }
        enqueueSyncOperationIfPossible(
            entityType: .codeVersionUserData,
            operationType: .delete,
            payload: SyncQueuePayload(
                codeVersion: codeVersion,
                values: ["scope": "tags"]
            )
        )
    }

    // MARK: - Folders

    private func encodedWorkflow<T: Encodable>(_ items: T) throws -> String {
        String(decoding: try jsonEncoder.encode(items), as: UTF8.self)
    }

    private func decodedWorkflow<T: Decodable>(_ value: String?) throws -> [T]? {
        guard let value else { return nil }
        return try jsonDecoder.decode([T].self, from: Data(value.utf8))
    }

    /// Missing fields mean this client has not received them yet. Keep them
    /// omitted on upload so an older snapshot cannot erase the web's records.
    private func folderWorkflowValues(id: Int64, codeVersion: String) throws -> [String: String] {
        let statement = try connection.prepare("SELECT open_questions_json, records_checklist_json FROM folders WHERE id = ? AND code_version = ?;")
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, id)
        try connection.bind(text: codeVersion, index: 2, to: statement)
        guard try connection.step(statement) == SQLITE_ROW else { return [:] }
        var values: [String: String] = [:]
        values["openQuestions"] = connection.stringOrNil(at: 0, in: statement)
        values["recordsChecklist"] = connection.stringOrNil(at: 1, in: statement)
        return values
    }

    /// Send only intentional workflow edits that still await acknowledgement.
    /// A Context edit or reorder must not resend a stale copy of the web's lists.
    private func pendingFolderWorkflowValues(id: Int64, codeVersion: String) throws -> [String: String] {
        let statement = try connection.prepare("SELECT payload_json FROM sync_queue WHERE entity_type = 'folder' AND operation_type = 'upsert' AND state <> 'synced' ORDER BY id;")
        defer { connection.finalize(statement) }
        var values: [String: String] = [:]
        while try connection.step(statement) == SQLITE_ROW {
            let payload = try jsonDecoder.decode(SyncQueuePayload.self,
                from: Data(connection.string(at: 0, in: statement).utf8))
            guard payload.folderID == id,
                  UserContentSyncCodeVersion.server(payload.codeVersion) == UserContentSyncCodeVersion.server(codeVersion) else { continue }
            for key in ["openQuestions", "recordsChecklist"] {
                if let value = payload.values[key] { values[key] = value }
            }
        }
        return values
    }

    private func storeProjectWorkflow(id: Int64, codeVersion: String,
                                      openQuestions: [ProjectOpenQuestion]?,
                                      recordsChecklist: [ProjectChecklistRecord]?) throws {
        let statement = try connection.prepare("UPDATE folders SET open_questions_json = COALESCE(?, open_questions_json), records_checklist_json = COALESCE(?, records_checklist_json) WHERE id = ? AND code_version = ?;")
        defer { connection.finalize(statement) }
        if let openQuestions {
            try connection.bind(text: encodedWorkflow(openQuestions), index: 1, to: statement)
        } else { sqlite3_bind_null(statement, 1) }
        if let recordsChecklist {
            try connection.bind(text: encodedWorkflow(recordsChecklist), index: 2, to: statement)
        } else { sqlite3_bind_null(statement, 2) }
        sqlite3_bind_int64(statement, 3, id)
        try connection.bind(text: codeVersion, index: 4, to: statement)
        _ = try connection.step(statement)
    }

    func updateProjectWorkflow(id: Int64, openQuestions: [ProjectOpenQuestion]?,
                               recordsChecklist: [ProjectChecklistRecord]?, codeVersion: String) throws {
        if let openQuestions { try ProjectOpenQuestion.validate(openQuestions) }
        if let recordsChecklist { try ProjectChecklistRecord.validate(recordsChecklist) }
        try performTransaction {
            guard let record = try allFolders().first(where: { $0.id == id && $0.codeVersion == codeVersion }) else {
                throw NSError(domain: "UserDataStore", code: 6,
                              userInfo: [NSLocalizedDescriptionKey: "This Project is no longer available."])
            }
            try storeProjectWorkflow(id: id, codeVersion: codeVersion,
                                     openQuestions: openQuestions, recordsChecklist: recordsChecklist)
            var changes: [String: String] = [:]
            if let openQuestions { changes["openQuestions"] = try encodedWorkflow(openQuestions) }
            if let recordsChecklist { changes["recordsChecklist"] = try encodedWorkflow(recordsChecklist) }
            try updateFolderRecord(id: id, name: record.name, address: record.address,
                description: record.description, structuredFacts: record.structuredFacts,
                colorHex: record.colorHex, folderType: CodeFolderType(serverValue: record.folderType),
                codeVersion: codeVersion, workflowChanges: changes)
        }
    }

    private func encodedProjectStructuredFacts(_ facts: [ProjectStructuredFact]) throws -> String {
        let data = try jsonEncoder.encode(facts)
        guard let value = String(data: data, encoding: .utf8) else {
            throw NSError(
                domain: "UserDataStore",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "Project facts could not be encoded."]
            )
        }
        return value
    }

    private func decodedProjectStructuredFacts(_ value: String) -> [ProjectStructuredFact] {
        guard let data = value.data(using: .utf8),
              let facts = try? jsonDecoder.decode([ProjectStructuredFact].self, from: data)
        else { return [] }
        return facts
    }

    /// All folders for a code version, ordered by sort_order then name.
    func folders(codeVersion: String) throws -> [FolderRecord] {
        let statement = try connection.prepare(
            """
            SELECT id, client_id, owner_id, visibility, sync_state, deleted_at, code_version, name, address, description, color_hex, folder_type, sort_order, created_at, updated_at, structured_facts_json, open_questions_json, records_checklist_json
            FROM folders
            WHERE code_version = ? AND archived_at IS NULL
            ORDER BY sort_order ASC, name COLLATE NOCASE ASC;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)

        var results: [FolderRecord] = []
        while try connection.step(statement) == SQLITE_ROW {
            results.append(
                FolderRecord(
                    id: connection.int64(at: 0, in: statement),
                    clientID: connection.string(at: 1, in: statement),
                    ownerID: connection.string(at: 2, in: statement),
                    visibility: connection.string(at: 3, in: statement),
                    syncState: connection.string(at: 4, in: statement),
                    deletedAt: connection.stringOrNil(at: 5, in: statement),
                    codeVersion: connection.string(at: 6, in: statement),
                    name: connection.string(at: 7, in: statement),
                    address: connection.string(at: 8, in: statement),
                    description: connection.string(at: 9, in: statement),
                    colorHex: connection.string(at: 10, in: statement),
                    folderType: connection.string(at: 11, in: statement),
                    sortOrder: Int(connection.int64(at: 12, in: statement)),
                    createdAt: connection.string(at: 13, in: statement),
                    updatedAt: connection.string(at: 14, in: statement),
                    structuredFacts: decodedProjectStructuredFacts(connection.string(at: 15, in: statement)),
                    openQuestions: try decodedWorkflow(connection.stringOrNil(at: 16, in: statement)),
                    recordsChecklist: try decodedWorkflow(connection.stringOrNil(at: 17, in: statement))
                )
            )
        }
        return results
    }

    /// Projects and reference folders are account-wide. Their evidence remains
    /// versioned independently in `folder_sections`.
    func allFolders() throws -> [FolderRecord] {
        let statement = try connection.prepare(
            """
            SELECT id, client_id, owner_id, visibility, sync_state, deleted_at, code_version, name, address, description, color_hex, folder_type, sort_order, created_at, updated_at, structured_facts_json, open_questions_json, records_checklist_json
            FROM folders
            WHERE archived_at IS NULL
            ORDER BY sort_order ASC, name COLLATE NOCASE ASC;
            """
        )
        defer { connection.finalize(statement) }

        var results: [FolderRecord] = []
        while try connection.step(statement) == SQLITE_ROW {
            results.append(
                FolderRecord(
                    id: connection.int64(at: 0, in: statement),
                    clientID: connection.string(at: 1, in: statement),
                    ownerID: connection.string(at: 2, in: statement),
                    visibility: connection.string(at: 3, in: statement),
                    syncState: connection.string(at: 4, in: statement),
                    deletedAt: connection.stringOrNil(at: 5, in: statement),
                    codeVersion: connection.string(at: 6, in: statement),
                    name: connection.string(at: 7, in: statement),
                    address: connection.string(at: 8, in: statement),
                    description: connection.string(at: 9, in: statement),
                    colorHex: connection.string(at: 10, in: statement),
                    folderType: connection.string(at: 11, in: statement),
                    sortOrder: Int(connection.int64(at: 12, in: statement)),
                    createdAt: connection.string(at: 13, in: statement),
                    updatedAt: connection.string(at: 14, in: statement),
                    structuredFacts: decodedProjectStructuredFacts(connection.string(at: 15, in: statement)),
                    openQuestions: try decodedWorkflow(connection.stringOrNil(at: 16, in: statement)),
                    recordsChecklist: try decodedWorkflow(connection.stringOrNil(at: 17, in: statement))
                )
            )
        }
        return results
    }

    func folderCount(codeVersion: String) throws -> Int {
        try countRows(
            sql: "SELECT COUNT(*) FROM folders WHERE code_version = ? AND archived_at IS NULL;",
            codeVersion: codeVersion
        )
    }

    func totalFolderCount() throws -> Int {
        try countRows(
            sql: "SELECT COUNT(*) FROM folders WHERE archived_at IS NULL AND folder_type = 'project';"
        )
    }

    /// Returns sectionID → [folderID] for every folder membership in the
    /// version. The view model uses this to render the Projects row in the
    /// Reader without a per-section round trip.
    func folderMembership(codeVersion: String) throws -> [Int64: [Int64]] {
        try readerEvidence(codeVersion: codeVersion).mapValues { $0.keys.sorted() }
    }

    // A single read keeps membership and saved excerpts on the same version of the row.
    func readerEvidence(codeVersion: String) throws -> [Int64: [Int64: ReaderEvidenceText]] {
        let intents = try latestFolderSectionIntents()
        let statement = try connection.prepare(
            """
            SELECT section_id, folder_id, updated_at, selected_excerpts_json, reader_excerpt_offsets, selected_excerpt_occurrences, includes_whole_section
            FROM folder_sections
            WHERE code_version = ?;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)

        var result: [Int64: [Int64: ReaderEvidenceText]] = [:]
        while try connection.step(statement) == SQLITE_ROW {
            let sectionID = connection.int64(at: 0, in: statement)
            let folderID = connection.int64(at: 1, in: statement)
            let updatedAt = dateFromDatabase(connection.string(at: 2, in: statement))
            if folderSectionIsVisible(
                folderID: folderID,
                sectionID: sectionID,
                codeVersion: codeVersion,
                rowUpdatedAt: updatedAt,
                intents: intents
            ) {
                result[sectionID, default: [:]][folderID] = decodeReaderEvidence(
                    excerpts: connection.stringOrNil(at: 3, in: statement),
                    offsets: connection.stringOrNil(at: 4, in: statement), occurrences: connection.stringOrNil(at: 5, in: statement),
                    includesWholeSection: sqlite3_column_type(statement, 6) == SQLITE_NULL ? nil : connection.int64(at: 6, in: statement) != 0)
            }
        }
        return result
    }

    /// Returns sectionIDs that belong to a given folder, ordered by when
    /// they were added (oldest first so the user's project reads forward).
    func sections(inFolder folderID: Int64, codeVersion: String) throws -> [Int64] {
        let intents = try latestFolderSectionIntents()
        let statement = try connection.prepare(
            """
            SELECT section_id, updated_at
            FROM folder_sections
            WHERE folder_id = ? AND code_version = ?
            ORDER BY added_at ASC;
            """
        )
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, folderID)
        try connection.bind(text: codeVersion, index: 2, to: statement)

        var sectionIDs: [Int64] = []
        while try connection.step(statement) == SQLITE_ROW {
            let sectionID = connection.int64(at: 0, in: statement)
            let updatedAt = dateFromDatabase(connection.string(at: 1, in: statement))
            if folderSectionIsVisible(
                folderID: folderID,
                sectionID: sectionID,
                codeVersion: codeVersion,
                rowUpdatedAt: updatedAt,
                intents: intents
            ) {
                sectionIDs.append(sectionID)
            }
        }
        return sectionIDs
    }

    @discardableResult
    func createFolder(
        name: String,
        address: String,
        description: String,
        structuredFacts: [ProjectStructuredFact] = [],
        colorHex: String,
        folderType: CodeFolderType = .project,
        codeVersion: String
    ) throws -> Int64 {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw NSError(
                domain: "UserDataStore",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Folder name cannot be empty."]
            )
        }

        // sort_order = max(existing) + 1 so new folders land at the end of
        // the list until the user reorders.
        let nextSortOrder: Int = {
            guard let stmt = try? connection.prepare(
                "SELECT COALESCE(MAX(sort_order), -1) FROM folders WHERE archived_at IS NULL;"
            ) else { return 0 }
            defer { connection.finalize(stmt) }
            return ((try? connection.step(stmt)) == SQLITE_ROW)
                ? Int(connection.int64(at: 0, in: stmt)) + 1
                : 0
        }()

        let clientID = UUID().uuidString
        let structuredFactsJSON = try encodedProjectStructuredFacts(structuredFacts)
        let statement = try connection.prepare(
            """
            INSERT INTO folders (
                client_id, owner_id, visibility, sync_state, code_version, name,
                address, description, structured_facts_json, color_hex, folder_type, sort_order, created_at, updated_at
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
        )
        defer { connection.finalize(statement) }
        let now = isoFormatter.string(from: Date())
        try connection.bind(text: clientID, index: 1, to: statement)
        try connection.bind(text: localOwnerID, index: 2, to: statement)
        try connection.bind(text: personalVisibility, index: 3, to: statement)
        try connection.bind(text: pendingSyncState, index: 4, to: statement)
        try connection.bind(text: codeVersion, index: 5, to: statement)
        try connection.bind(text: trimmedName, index: 6, to: statement)
        try connection.bind(text: address, index: 7, to: statement)
        try connection.bind(text: description, index: 8, to: statement)
        try connection.bind(text: structuredFactsJSON, index: 9, to: statement)
        try connection.bind(text: colorHex, index: 10, to: statement)
        try connection.bind(text: folderType.rawValue, index: 11, to: statement)
        sqlite3_bind_int64(statement, 12, Int64(nextSortOrder))
        try connection.bind(text: now, index: 13, to: statement)
        try connection.bind(text: now, index: 14, to: statement)
        _ = try connection.step(statement)

        let folderID = connection.lastInsertedRowID()
        try storeProjectWorkflow(id: folderID, codeVersion: codeVersion, openQuestions: [], recordsChecklist: [])
        enqueueSyncOperationIfPossible(
            entityType: .folder,
            operationType: .upsert,
            payload: SyncQueuePayload(
                codeVersion: codeVersion,
                folderID: folderID,
                clientID: clientID,
                values: [
                    "name": trimmedName,
                    "address": address,
                    "description": description,
                    "structuredFacts": structuredFactsJSON,
                    "colorHex": colorHex,
                    "folderType": folderType.rawValue,
                    "sortOrder": String(nextSortOrder)
                ]
            )
        )
        return folderID
    }

    func updateFolder(
        id: Int64,
        name: String,
        address: String,
        description: String,
        structuredFacts: [ProjectStructuredFact] = [],
        colorHex: String,
        folderType: CodeFolderType = .project,
        codeVersion: String
    ) throws {
        try performTransaction {
            try updateFolderRecord(id: id, name: name, address: address, description: description,
                structuredFacts: structuredFacts, colorHex: colorHex, folderType: folderType,
                codeVersion: codeVersion, workflowChanges: [:])
        }
    }

    private func updateFolderRecord(id: Int64, name: String, address: String, description: String,
                                    structuredFacts: [ProjectStructuredFact], colorHex: String,
                                    folderType: CodeFolderType, codeVersion: String,
                                    workflowChanges: [String: String]) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw NSError(
                domain: "UserDataStore",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Folder name cannot be empty."]
            )
        }
        let clientID = try folderClientID(id: id, codeVersion: codeVersion)
        let structuredFactsJSON = try encodedProjectStructuredFacts(structuredFacts)
        let sortOrder = try folderSortOrder(id: id, codeVersion: codeVersion)
        let workflowValues = try pendingFolderWorkflowValues(id: id, codeVersion: codeVersion)
            .merging(workflowChanges) { _, new in new }

        let statement = try connection.prepare(
            """
            UPDATE folders
            SET name = ?, address = ?, description = ?, structured_facts_json = ?, color_hex = ?, folder_type = ?, updated_at = ?, sync_state = ?
            WHERE id = ? AND code_version = ?;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: trimmedName, index: 1, to: statement)
        try connection.bind(text: address, index: 2, to: statement)
        try connection.bind(text: description, index: 3, to: statement)
        try connection.bind(text: structuredFactsJSON, index: 4, to: statement)
        try connection.bind(text: colorHex, index: 5, to: statement)
        try connection.bind(text: folderType.rawValue, index: 6, to: statement)
        try connection.bind(text: isoFormatter.string(from: Date()), index: 7, to: statement)
        try connection.bind(text: pendingSyncState, index: 8, to: statement)
        sqlite3_bind_int64(statement, 9, id)
        try connection.bind(text: codeVersion, index: 10, to: statement)
        _ = try connection.step(statement)
        try enqueueSyncOperation(
            entityType: .folder,
            operationType: .upsert,
            payload: SyncQueuePayload(
                codeVersion: codeVersion,
                folderID: id,
                clientID: clientID,
                values: [
                    "name": trimmedName,
                    "address": address,
                    "description": description,
                    "structuredFacts": structuredFactsJSON,
                    "colorHex": colorHex,
                    "folderType": folderType.rawValue,
                    "sortOrder": String(sortOrder)
                ].merging(workflowValues) { _, new in new }
            )
        )
    }

    /// Save the account's entire project order atomically with its sync mutations.
    /// A stale list cannot overwrite projects added or removed during a drag.
    func reorderProjects(ids: [Int64]) throws {
        try performTransaction {
            let projects = try allFolders().filter {
                CodeFolderType(serverValue: $0.folderType) == .project && $0.deletedAt == nil
            }
            guard ids.count == projects.count, Set(ids).count == ids.count,
                  Set(ids) == Set(projects.map(\.id)) else {
                throw NSError(domain: "UserDataStore", code: 5,
                    userInfo: [NSLocalizedDescriptionKey: "The Projects list changed. Try moving the Project again."])
            }
            let records = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
            let now = isoFormatter.string(from: Date())
            for (order, id) in ids.enumerated() {
                guard let record = records[id], record.sortOrder != order else { continue }
                let statement = try connection.prepare(
                    "UPDATE folders SET sort_order = ?, updated_at = ?, sync_state = ? WHERE id = ?;"
                )
                defer { connection.finalize(statement) }
                sqlite3_bind_int64(statement, 1, Int64(order))
                try connection.bind(text: now, index: 2, to: statement)
                try connection.bind(text: pendingSyncState, index: 3, to: statement)
                sqlite3_bind_int64(statement, 4, id)
                _ = try connection.step(statement)
                // Project upserts replace server fields, so retain all metadata.
                try enqueueSyncOperation(entityType: .folder, operationType: .upsert,
                    payload: SyncQueuePayload(codeVersion: record.codeVersion, folderID: id,
                        clientID: record.clientID, values: [
                            "name": record.name, "address": record.address,
                            "description": record.description,
                            "structuredFacts": try encodedProjectStructuredFacts(record.structuredFacts),
                            "colorHex": record.colorHex, "folderType": record.folderType,
                            "sortOrder": String(order)
                        ].merging(try pendingFolderWorkflowValues(id: id, codeVersion: record.codeVersion)) { _, new in new }))
            }
        }
    }

    private func folderSortOrder(id: Int64, codeVersion: String) throws -> Int {
        let statement = try connection.prepare("SELECT sort_order FROM folders WHERE id = ? AND code_version = ?;")
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, id)
        try connection.bind(text: codeVersion, index: 2, to: statement)
        return try connection.step(statement) == SQLITE_ROW ? Int(connection.int64(at: 0, in: statement)) : 0
    }

    private func folderStructuredFactsJSON(id: Int64, codeVersion: String) throws -> String {
        let statement = try connection.prepare(
            "SELECT structured_facts_json FROM folders WHERE id = ? AND code_version = ? LIMIT 1;"
        )
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, id)
        try connection.bind(text: codeVersion, index: 2, to: statement)
        guard try connection.step(statement) == SQLITE_ROW else { return "[]" }
        return connection.string(at: 0, in: statement)
    }

    func deleteFolder(id: Int64, codeVersion: String) throws {
        let clientID = try folderClientID(id: id, codeVersion: codeVersion)
        let folderType = try folderType(id: id, codeVersion: codeVersion)
        // A Project tombstone retires its links on the server in the same
        // transaction, keeping the whole Project in one recovery snapshot.
        let evidenceReferences = folderType == .project ? [] : try evidenceReferences(inFolder: id)
        try performTransaction {
            // Manual cascade — folder_sections doesn't have a FK constraint, so
            // we wipe membership rows first.
            let cascade = try connection.prepare(
                """
                DELETE FROM folder_sections
                WHERE folder_id = ?;
                """
            )
            defer { connection.finalize(cascade) }
            sqlite3_bind_int64(cascade, 1, id)
            _ = try connection.step(cascade)

            let statement = try connection.prepare(
                """
                DELETE FROM folders
                WHERE id = ? AND code_version = ?;
                """
            )
            defer { connection.finalize(statement) }
            sqlite3_bind_int64(statement, 1, id)
            try connection.bind(text: codeVersion, index: 2, to: statement)
            _ = try connection.step(statement)

            for reference in evidenceReferences {
                try enqueueSyncOperation(
                    entityType: .folderSection,
                    operationType: .delete,
                    payload: SyncQueuePayload(
                        codeVersion: reference.codeVersion,
                        sectionID: reference.sectionID,
                        folderID: id,
                        values: [
                            "folderClientID": clientID,
                            "folderType": folderType.rawValue
                        ]
                    )
                )
            }
            try enqueueSyncOperation(
                entityType: .folder,
                operationType: .delete,
                payload: SyncQueuePayload(
                    codeVersion: codeVersion,
                    folderID: id,
                    clientID: clientID,
                    values: ["folderType": folderType.rawValue]
                )
            )
        }
    }

    func evidenceReferences(inFolder folderID: Int64) throws -> [ProjectEvidenceReference] {
        try evidenceReferences(inFolder: folderID, intents: latestFolderSectionIntents())
    }

    func evidenceReferences(inFolders folderIDs: [Int64]) throws -> [Int64: [ProjectEvidenceReference]] {
        guard !folderIDs.isEmpty else { return [:] }
        let intents = try latestFolderSectionIntents()
        return try Dictionary(uniqueKeysWithValues: folderIDs.map {
            ($0, try evidenceReferences(inFolder: $0, intents: intents))
        })
    }

    private func evidenceReferences(
        inFolder folderID: Int64, intents: [FolderSectionIdentity: LocalSyncIntent]
    ) throws -> [ProjectEvidenceReference] {
        let statement = try connection.prepare(
            """
            SELECT section_id, code_version, selected_excerpts_json, updated_at, includes_whole_section
            FROM folder_sections
            WHERE folder_id = ?;
            """
        )
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, folderID)

        var references: [ProjectEvidenceReference] = []
        while try connection.step(statement) == SQLITE_ROW {
            let sectionID = connection.int64(at: 0, in: statement)
            let codeVersion = connection.string(at: 1, in: statement)
            guard folderSectionIsVisible(folderID: folderID, sectionID: sectionID, codeVersion: codeVersion,
                                        rowUpdatedAt: dateFromDatabase(connection.string(at: 3, in: statement)),
                                        intents: intents) else { continue }
            references.append((
                sectionID: sectionID,
                codeVersion: codeVersion,
                selectedExcerpts: ServerProjectSectionRecord.decodeExcerpts(connection.stringOrNil(at: 2, in: statement)) ?? [],
                includesWholeSection: connection.int64(at: 4, in: statement) != 0
            ))
        }
        return references
    }

    private func folderClientID(id: Int64, codeVersion _: String) throws -> String {
        let statement = try connection.prepare(
            """
            SELECT client_id
            FROM folders
            WHERE id = ?
            LIMIT 1;
            """
        )
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, id)
        guard try connection.step(statement) == SQLITE_ROW else {
            throw NSError(
                domain: "UserDataStore",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Project folder was not found."]
            )
        }
        return connection.string(at: 0, in: statement)
    }

    private func folderType(id: Int64, codeVersion _: String) throws -> CodeFolderType {
        let statement = try connection.prepare(
            "SELECT folder_type FROM folders WHERE id = ? LIMIT 1;"
        )
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, id)
        guard try connection.step(statement) == SQLITE_ROW else {
            throw NSError(
                domain: "UserDataStore",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Folder was not found."]
            )
        }
        return CodeFolderType(serverValue: connection.stringOrNil(at: 0, in: statement))
    }

    private func localFolderIDs(clientID: String?, codeVersion _: String) throws -> [Int64] {
        guard let identity = UserContentProjectIdentity.stable(clientID) else { return [] }
        let statement = try connection.prepare(
            """
            SELECT id, client_id, owner_id
            FROM folders
            ORDER BY id ASC;
            """
        )
        defer { connection.finalize(statement) }

        var matches: [Int64] = []
        while try connection.step(statement) == SQLITE_ROW {
            let storedClientID = connection.string(at: 1, in: statement)
            let ownerID = connection.string(at: 2, in: statement)
            if UserContentProjectIdentity.stable(storedClientID, userID: ownerID) == identity ||
                UserContentProjectIdentity.stable(storedClientID) == identity {
                matches.append(connection.int64(at: 0, in: statement))
            }
        }
        return matches
    }

    private func localFolderID(clientID: String?, codeVersion: String) throws -> Int64? {
        try localFolderIDs(clientID: clientID, codeVersion: codeVersion).first
    }

    func addSection(_ sectionID: Int64, toFolder folderID: Int64, codeVersion: String, selectedExcerpts: [String] = []) throws {
        try restoreSection(sectionID, toFolder: folderID, codeVersion: codeVersion, evidence: .init(excerpts: selectedExcerpts))
    }

    func restoreSection(_ sectionID: Int64, toFolder folderID: Int64, codeVersion: String, evidence: ReaderEvidenceText, evidenceRemovalID: String?) throws {
        try performTransaction {
            let target = FolderSectionSyncTarget(
                folderID: folderID,
                folderClientID: try folderClientID(id: folderID, codeVersion: codeVersion),
                folderType: try folderType(id: folderID, codeVersion: codeVersion)
            )
            let existing = try folderSectionEvidence(sectionID: sectionID, folderID: folderID, codeVersion: codeVersion,
                                                     intents: latestFolderSectionIntents())
            var saved = existing ?? ReaderEvidenceText(excerpts: [])
            saved.excerpts = mergeFolderSectionExcerpts(saved.excerpts, evidence.excerpts)
            let coversWhole = existing?.coversWholeSection == true || evidence.coversWholeSection
            saved.includesWholeSection = saved.excerpts.isEmpty ? (coversWhole ? nil : false) : (coversWhole ? true : nil)
            saved.offsets.merge(evidence.offsets, uniquingKeysWith: { current, _ in current })
            saved.addOccurrences(evidence.occurrences)
            try upsertFolderSection(sectionID, target: target, codeVersion: codeVersion, saved: saved, added: evidence,
                                    evidenceRemovalID: evidenceRemovalID)
        }
    }

    private func decodeReaderEvidence(excerpts: String?, offsets: String?, occurrences: String?, includesWholeSection: Bool?) -> ReaderEvidenceText {
        ReaderEvidenceText(excerpts: ServerProjectSectionRecord.decodeExcerpts(excerpts) ?? [],
            offsets: ServerProjectSectionRecord.decodeOccurrences(offsets) ?? [:],
            occurrences: ServerProjectSectionRecord.decodeOccurrences(occurrences) ?? [:], includesWholeSection: includesWholeSection)
    }

    func folderSectionEvidence(sectionID: Int64, folderID: Int64, codeVersion: String) throws -> ReaderEvidenceText? {
        try folderSectionEvidence(sectionID: sectionID, folderID: folderID, codeVersion: codeVersion, intents: nil)
    }

    private func folderSectionEvidence(
        sectionID: Int64, folderID: Int64, codeVersion: String, intents: [FolderSectionIdentity: LocalSyncIntent]?
    ) throws -> ReaderEvidenceText? {
        let statement = try connection.prepare(
            "SELECT selected_excerpts_json, reader_excerpt_offsets, selected_excerpt_occurrences, updated_at, includes_whole_section FROM folder_sections WHERE folder_id = ? AND code_version = ? AND section_id = ?;"
        )
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, folderID)
        try connection.bind(text: codeVersion, index: 2, to: statement)
        sqlite3_bind_int64(statement, 3, sectionID)
        guard try connection.step(statement) == SQLITE_ROW else { return nil }
        if let intents, !folderSectionIsVisible(folderID: folderID, sectionID: sectionID, codeVersion: codeVersion,
                                                rowUpdatedAt: dateFromDatabase(connection.string(at: 3, in: statement)),
                                                intents: intents) { return nil }
        return decodeReaderEvidence(excerpts: connection.stringOrNil(at: 0, in: statement),
                                    offsets: connection.stringOrNil(at: 1, in: statement), occurrences: connection.stringOrNil(at: 2, in: statement),
                                    includesWholeSection: sqlite3_column_type(statement, 4) == SQLITE_NULL ? nil : connection.int64(at: 4, in: statement) != 0)
    }

    private func mergeFolderSectionExcerpts(_ existing: [String]?, _ added: [String]) -> [String] {
        var seen = Set<String>()
        return ((existing ?? []) + added).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func upsertFolderSection(
        _ sectionID: Int64, target: FolderSectionSyncTarget, codeVersion: String, saved: ReaderEvidenceText,
        added: ReaderEvidenceText, evidenceRemovalID: String? = nil
    ) throws {
        let statement = try connection.prepare(
            """
            INSERT INTO folder_sections (
                client_id, owner_id, visibility, sync_state, folder_id,
                code_version, section_id, added_at, updated_at, deleted_at, selected_excerpts_json, selected_excerpt_occurrences, reader_excerpt_offsets,
                includes_whole_section
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?, ?, ?)
            ON CONFLICT(folder_id, code_version, section_id) DO UPDATE SET
                client_id = excluded.client_id,
                owner_id = excluded.owner_id,
                visibility = excluded.visibility,
                sync_state = excluded.sync_state,
                added_at = excluded.added_at,
                updated_at = excluded.updated_at,
                deleted_at = NULL,
                selected_excerpts_json = excluded.selected_excerpts_json,
                selected_excerpt_occurrences = excluded.selected_excerpt_occurrences,
                reader_excerpt_offsets = excluded.reader_excerpt_offsets,
                includes_whole_section = excluded.includes_whole_section;
            """
        )
        defer { connection.finalize(statement) }
        let now = isoFormatter.string(from: Date())
        try connection.bind(text: UUID().uuidString, index: 1, to: statement)
        try connection.bind(text: localOwnerID, index: 2, to: statement)
        try connection.bind(text: personalVisibility, index: 3, to: statement)
        try connection.bind(text: pendingSyncState, index: 4, to: statement)
        sqlite3_bind_int64(statement, 5, target.folderID)
        try connection.bind(text: codeVersion, index: 6, to: statement)
        sqlite3_bind_int64(statement, 7, sectionID)
        try connection.bind(text: now, index: 8, to: statement)
        try connection.bind(text: now, index: 9, to: statement)
        if !saved.excerpts.isEmpty {
            try connection.bind(text: String(decoding: try JSONEncoder().encode(saved.excerpts), as: UTF8.self), index: 10, to: statement)
        }
        if !saved.occurrences.isEmpty {
            try connection.bind(text: String(decoding: try JSONEncoder().encode(saved.occurrences), as: UTF8.self), index: 11, to: statement)
        }
        if !saved.offsets.isEmpty {
            try connection.bind(text: String(decoding: try JSONEncoder().encode(saved.offsets), as: UTF8.self), index: 12, to: statement)
        }
        if let includesWholeSection = saved.includesWholeSection {
            sqlite3_bind_int(statement, 13, includesWholeSection ? 1 : 0)
        }
        // Send only this action: a concurrent remote delete/re-save may have
        // invalidated earlier selections still present in our local snapshot.
        var values = ["folderClientID": target.folderClientID, "folderType": target.folderType.rawValue]
        if let evidenceRemovalID {
            values["evidenceRemovalID"] = evidenceRemovalID
            values["evidenceActionAt"] = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        }
        if !added.excerpts.isEmpty {
            values["selectedExcerpts"] = String(decoding: try JSONEncoder().encode(added.excerpts), as: UTF8.self)
        }
        if !added.occurrences.isEmpty {
            values["selectedExcerptOccurrences"] = String(decoding: try JSONEncoder().encode(added.occurrences), as: UTF8.self)
        }
        if added.includesWholeSection == true { values["includesWholeSection"] = "true" }
        _ = try connection.step(statement)
        try enqueueSyncOperation(
            entityType: .folderSection,
            operationType: .upsert,
            payload: SyncQueuePayload(codeVersion: codeVersion, sectionID: sectionID, folderID: target.folderID, values: values)
        )
    }

    @discardableResult
    func removeSection(_ sectionID: Int64, fromFolder folderID: Int64, codeVersion: String, evidenceRemovalID: String?) throws -> ReaderEvidenceText? {
        let folderClientID = try folderClientID(id: folderID, codeVersion: codeVersion)
        let folderType = try folderType(id: folderID, codeVersion: codeVersion)
        var values = ["folderClientID": folderClientID, "folderType": folderType.rawValue]
        if let evidenceRemovalID {
            values["evidenceRemovalID"] = evidenceRemovalID
            values["evidenceActionAt"] = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        }
        var removed: ReaderEvidenceText?
        try performTransaction {
            removed = try folderSectionEvidence(sectionID: sectionID, folderID: folderID, codeVersion: codeVersion)
            let statement = try connection.prepare(
                """
                DELETE FROM folder_sections
                WHERE folder_id = ? AND section_id = ? AND code_version = ?;
                """
            )
            defer { connection.finalize(statement) }
            sqlite3_bind_int64(statement, 1, folderID)
            sqlite3_bind_int64(statement, 2, sectionID)
            try connection.bind(text: codeVersion, index: 3, to: statement)
            _ = try connection.step(statement)
            try enqueueSyncOperation(
                entityType: .folderSection,
                operationType: .delete,
                payload: SyncQueuePayload(
                    codeVersion: codeVersion,
                    sectionID: sectionID,
                    folderID: folderID,
                    values: values
                )
            )
        }
        return removed
    }

    /// Removes a section from every folder it belongs to. Called by
    /// toggleBookmark when a bookmark is removed so a section stripped of
    /// its bookmark doesn't keep showing up in folder filters.
    func removeSectionFromAllFolders(sectionID: Int64, codeVersion: String) throws {
        let folderTargets = try folderSectionSyncTargets(sectionID: sectionID, codeVersion: codeVersion)
        try performTransaction {
            let statement = try connection.prepare(
                """
                DELETE FROM folder_sections
                WHERE section_id = ? AND code_version = ?;
                """
            )
            defer { connection.finalize(statement) }
            sqlite3_bind_int64(statement, 1, sectionID)
            try connection.bind(text: codeVersion, index: 2, to: statement)
            _ = try connection.step(statement)
            for target in folderTargets {
                try enqueueSyncOperation(
                    entityType: .folderSection,
                    operationType: .delete,
                    payload: SyncQueuePayload(
                        codeVersion: codeVersion,
                        sectionID: sectionID,
                        folderID: target.folderID,
                        values: [
                            "folderClientID": target.folderClientID,
                            "folderType": target.folderType.rawValue
                        ]
                    )
                )
            }
        }
    }

    private struct FolderSectionSyncTarget {
        let folderID: Int64
        let folderClientID: String
        let folderType: CodeFolderType
    }

    private func folderSectionSyncTargets(sectionID: Int64, codeVersion: String) throws -> [FolderSectionSyncTarget] {
        let intents = try latestFolderSectionIntents()
        let statement = try connection.prepare(
            """
            SELECT fs.folder_id, f.client_id, f.folder_type, fs.updated_at
            FROM folder_sections AS fs
            INNER JOIN folders AS f
                ON f.id = fs.folder_id
            WHERE fs.section_id = ? AND fs.code_version = ?;
            """
        )
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, sectionID)
        try connection.bind(text: codeVersion, index: 2, to: statement)

        var targets: [FolderSectionSyncTarget] = []
        while try connection.step(statement) == SQLITE_ROW {
            let folderID = connection.int64(at: 0, in: statement)
            if folderSectionIsVisible(
                folderID: folderID,
                sectionID: sectionID,
                codeVersion: codeVersion,
                rowUpdatedAt: dateFromDatabase(connection.string(at: 3, in: statement)),
                intents: intents
            ) {
                targets.append(
                    FolderSectionSyncTarget(
                        folderID: folderID,
                        folderClientID: connection.string(at: 1, in: statement),
                        folderType: CodeFolderType(serverValue: connection.stringOrNil(at: 2, in: statement))
                    )
                )
            }
        }
        return targets
    }

    /// Wipes every folder + membership row. Wired into Settings' clear-data
    /// flow so users can reset their organization without losing bookmarks.
    func clearAllFolders(codeVersion: String) throws {
        try performTransaction {
            let folderStmt = try connection.prepare(
                """
                DELETE FROM folder_sections
                WHERE code_version = ?;
                """
            )
            defer { connection.finalize(folderStmt) }
            try connection.bind(text: codeVersion, index: 1, to: folderStmt)
            _ = try connection.step(folderStmt)

            let cleanup = try connection.prepare(
                """
                DELETE FROM folders
                WHERE code_version = ?;
                """
            )
            defer { connection.finalize(cleanup) }
            try connection.bind(text: codeVersion, index: 1, to: cleanup)
            _ = try connection.step(cleanup)
        }

        enqueueSyncOperationIfPossible(
            entityType: .codeVersionUserData,
            operationType: .delete,
            payload: SyncQueuePayload(
                codeVersion: codeVersion,
                values: ["scope": "folders"]
            )
        )
    }

    func clearAllFolders() throws {
        let statement = try connection.prepare(
            """
            SELECT code_version FROM folders
            UNION
            SELECT code_version FROM folder_sections
            ORDER BY code_version ASC;
            """
        )
        defer { connection.finalize(statement) }
        var codeVersions: [String] = []
        while try connection.step(statement) == SQLITE_ROW {
            codeVersions.append(connection.string(at: 0, in: statement))
        }
        for codeVersion in codeVersions {
            try clearAllFolders(codeVersion: codeVersion)
        }
    }

    func localMergeCandidates(
        for mutations: [ServerUserContentMutation],
        account: SignedInAccount
    ) throws -> [String: UserContentMergeCandidate] {
        let queued = try unresolvedMutationsByID(account: account)
        var candidates: [String: UserContentMergeCandidate] = [:]
        for mutation in mutations {
            let localizedMutation = localizedServerMutation(mutation)
            let rowCandidate = try localMergeCandidate(for: localizedMutation)
            let queuedCandidate = queued[mutation.recordID].map { local in
                UserContentMergeCandidate(recordID: mutation.recordID, entityKind: mutation.entityKind,
                    localUpdatedAt: local.updatedAt, serverUpdatedAt: mutation.updatedAt,
                    localDeletedAt: local.deletedAt, serverDeletedAt: mutation.deletedAt, localSyncState: .pendingUpload)
            }
            let localCandidate = [rowCandidate, queuedCandidate]
                .compactMap { $0 }
                .max {
                    ($0.localUpdatedAt ?? .distantPast) < ($1.localUpdatedAt ?? .distantPast)
                }
            let pendingClearUpdatedAt = try pendingBulkClearUpdatedAt(for: localizedMutation)
            if let pendingClearUpdatedAt,
               localCandidate?.localUpdatedAt.map({ $0 >= pendingClearUpdatedAt }) != true {
                // A clear is one mutation that intentionally supersedes many
                // older records. Compare its timestamp against each matching
                // incoming record so the pull-before-push cycle cannot restore
                // bookmarks, annotations, or project memberships just before
                // the clear reaches the server.
                candidates[mutation.recordID] = UserContentMergeCandidate(
                    recordID: mutation.recordID,
                    entityKind: mutation.entityKind,
                    localUpdatedAt: pendingClearUpdatedAt,
                    serverUpdatedAt: mutation.updatedAt,
                    localDeletedAt: pendingClearUpdatedAt,
                    serverDeletedAt: mutation.deletedAt,
                    localSyncState: .pendingUpload
                )
            } else if let candidate = localCandidate {
                candidates[mutation.recordID] = candidate
            }
        }
        return candidates
    }

    private func unresolvedMutationsByID(account: SignedInAccount) throws -> [String: ServerUserContentMutation] {
        var mutations: [String: ServerUserContentMutation] = [:]
        let statement = try connection.prepare(
            """
            SELECT id, client_id, entity_type, operation_type, payload_json, state,
                   attempt_count, created_at, updated_at, last_error, mutation_updated_at
            FROM sync_queue
            WHERE state != ?
            ORDER BY mutation_updated_at DESC, id DESC;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: syncedQueueState, index: 1, to: statement)

        while try connection.step(statement) == SQLITE_ROW {
            guard let item = syncQueueItem(from: statement),
                  let queuedMutation = try? ServerUserContentMutation(
                    syncQueueItem: item,
                    account: account
                  ), mutations[queuedMutation.recordID] == nil else { continue }
            mutations[queuedMutation.recordID] = queuedMutation
        }
        return mutations
    }

    private func pendingBulkClearUpdatedAt(for mutation: ServerUserContentMutation) throws -> Date? {
        let codeVersion: String
        let scopes: [String]
        switch mutation {
        case .savedItem(let record):
            codeVersion = record.codeVersion
            scopes = ["bookmarks"]
        case .annotation(let record):
            codeVersion = record.codeVersion
            scopes = [
                record.noteBody != nil ? "notes" : nil,
                record.tags != nil ? "tags" : nil
            ].compactMap { $0 }
        case .project(let record):
            codeVersion = record.codeVersion
            scopes = ["folders"]
        case .projectSection(let record):
            codeVersion = record.codeVersion
            scopes = ["bookmarks", "folders"]
        case .workboard, .continuity, .codeVersionClear:
            return nil
        }

        return try scopes.compactMap { scope in
            let clearMutation = ServerUserContentMutation.codeVersionClear(
                ServerContinuityRecord(
                    userID: "pending-local-clear",
                    codeVersion: codeVersion,
                    values: ["scope": scope],
                    updatedAt: mutation.updatedAt
                )
            )
            return try queuedMergeCandidate(
                for: clearMutation,
                entityType: .codeVersionUserData,
                codeVersion: codeVersion,
                scope: scope
            )?.localUpdatedAt
        }.max()
    }

    func discardQueuedMutation(recordID: String, account: SignedInAccount) throws {
        let statement = try connection.prepare(
            """
            SELECT id, client_id, entity_type, operation_type, payload_json, state,
                   attempt_count, created_at, updated_at, last_error, mutation_updated_at
            FROM sync_queue
            WHERE state != ?
            ORDER BY id ASC;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: syncedQueueState, index: 1, to: statement)

        var matchingItemIDs: [Int64] = []
        while try connection.step(statement) == SQLITE_ROW {
            guard let item = syncQueueItem(from: statement),
                  let mutation = try? ServerUserContentMutation(syncQueueItem: item, account: account),
                  mutation.recordID == recordID
            else { continue }
            matchingItemIDs.append(item.id)
        }
        for itemID in matchingItemIDs {
            try markSyncQueueItemSynced(id: itemID)
        }
    }

    private func localMergeCandidate(for mutation: ServerUserContentMutation) throws -> UserContentMergeCandidate? {
        switch mutation {
        case .savedItem, .projectSection:
            // Display rows combine several server IDs. Only compare the incoming
            // revision with its own last applied record or its own queued edit.
            let statement = try connection.prepare("SELECT payload FROM remote_evidence WHERE record_id = ?;")
            defer { connection.finalize(statement) }
            try connection.bind(text: mutation.recordID, index: 1, to: statement)
            guard try connection.step(statement) == SQLITE_ROW else { return nil }
            let prior = try JSONDecoder().decode(ServerUserContentMutation.self, from: Data(connection.string(at: 0, in: statement).utf8))
            // A new server revision (including Undo after a tombstone) is authoritative.
            // Unsent edits are compared separately from the acknowledged server snapshot.
            guard prior == mutation else { return nil }
            return UserContentMergeCandidate(recordID: mutation.recordID, entityKind: mutation.entityKind,
                localUpdatedAt: prior.updatedAt, serverUpdatedAt: mutation.updatedAt,
                localDeletedAt: prior.deletedAt, serverDeletedAt: mutation.deletedAt, localSyncState: .synced)
        case .annotation(let record):
            if record.tags != nil {
                let statement = try connection.prepare(
                    """
                    SELECT MIN(sync_state), MAX(updated_at), MAX(deleted_at)
                    FROM bookmark_tags
                    WHERE code_version = ? AND section_id = ? AND block_id = ?;
                    """
                )
                defer { connection.finalize(statement) }
                try connection.bind(text: record.codeVersion, index: 1, to: statement)
                sqlite3_bind_int64(statement, 2, record.sectionID)
                try connection.bind(text: record.normalizedBlockID, index: 3, to: statement)

                guard try connection.step(statement) == SQLITE_ROW else { return nil }
                let syncStateRaw = connection.stringOrNil(at: 0, in: statement) ?? syncedContentState
                let updatedAt = connection.stringOrNil(at: 1, in: statement).flatMap { isoFormatter.date(from: $0) }
                guard updatedAt != nil || connection.stringOrNil(at: 0, in: statement) != nil else { return nil }
                let deletedAt = connection.stringOrNil(at: 2, in: statement).flatMap { isoFormatter.date(from: $0) }
                return UserContentMergeCandidate(
                    recordID: mutation.recordID,
                    entityKind: mutation.entityKind,
                    localUpdatedAt: updatedAt,
                    serverUpdatedAt: mutation.updatedAt,
                    localDeletedAt: deletedAt,
                    serverDeletedAt: mutation.deletedAt,
                    localSyncState: UserContentSyncState(rawValue: syncStateRaw) ?? .synced
                )
            }
            return try localMergeCandidate(
                mutation: mutation,
                record: record
            )
        case .project(let record):
            if let localFolderID = try localFolderID(clientID: record.clientID ?? record.id, codeVersion: record.codeVersion) {
                return try localMergeCandidate(
                    mutation: mutation,
                    sql: "SELECT sync_state, updated_at, deleted_at FROM folders WHERE code_version = ? AND id = ? LIMIT 1;",
                    codeVersion: record.codeVersion,
                    firstID: localFolderID
                )
            }
            return try localMergeCandidate(
                mutation: mutation,
                sql: "SELECT sync_state, updated_at, deleted_at FROM folders WHERE code_version = ? AND id = ? LIMIT 1;",
                codeVersion: record.codeVersion,
                firstID: record.localFolderID
            )
        case .workboard:
            return nil
        case .continuity(let record):
            return try queuedMergeCandidate(
                for: mutation,
                entityType: .continuity,
                codeVersion: record.codeVersion
            )
        case .codeVersionClear(let record):
            return try queuedMergeCandidate(
                for: mutation,
                entityType: .codeVersionUserData,
                codeVersion: record.codeVersion,
                scope: record.values["scope"]
            )
        }
    }

    private func queuedMergeCandidate(
        for mutation: ServerUserContentMutation,
        entityType: SyncEntityType,
        codeVersion: String,
        scope: String? = nil
    ) throws -> UserContentMergeCandidate? {
        let statement = try connection.prepare(
            """
            SELECT id, client_id, entity_type, operation_type, payload_json, state,
                   attempt_count, created_at, updated_at, last_error, mutation_updated_at
            FROM sync_queue
            WHERE entity_type = ?
              AND state != ?
            ORDER BY mutation_updated_at DESC, id DESC;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: entityType.rawValue, index: 1, to: statement)
        try connection.bind(text: syncedQueueState, index: 2, to: statement)

        while try connection.step(statement) == SQLITE_ROW {
            guard let item = syncQueueItem(from: statement) else { continue }
            guard UserContentSyncCodeVersion.server(item.payload.codeVersion) ==
                    UserContentSyncCodeVersion.server(codeVersion) else { continue }
            if let scope, item.payload.values["scope"] != scope { continue }
            return UserContentMergeCandidate(
                recordID: mutation.recordID,
                entityKind: mutation.entityKind,
                localUpdatedAt: item.mutationUpdatedAt,
                serverUpdatedAt: mutation.updatedAt,
                localDeletedAt: nil,
                serverDeletedAt: mutation.deletedAt,
                localSyncState: .pendingUpload
            )
        }
        return nil
    }

    private func localMergeCandidate(
        mutation: ServerUserContentMutation,
        sql: String,
        codeVersion: String,
        firstID: Int64,
        secondID: Int64? = nil
    ) throws -> UserContentMergeCandidate? {
        let statement = try connection.prepare(sql)
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)
        sqlite3_bind_int64(statement, 2, firstID)
        if let secondID {
            sqlite3_bind_int64(statement, 3, secondID)
        }

        guard try connection.step(statement) == SQLITE_ROW else { return nil }
        let syncStateRaw = connection.stringOrNil(at: 0, in: statement) ?? syncedContentState
        let updatedAt = connection.stringOrNil(at: 1, in: statement).flatMap { isoFormatter.date(from: $0) }
        guard updatedAt != nil || connection.stringOrNil(at: 0, in: statement) != nil else { return nil }
        let deletedAt = connection.stringOrNil(at: 2, in: statement).flatMap { isoFormatter.date(from: $0) }
        return UserContentMergeCandidate(
            recordID: mutation.recordID,
            entityKind: mutation.entityKind,
            localUpdatedAt: updatedAt,
            serverUpdatedAt: mutation.updatedAt,
            localDeletedAt: deletedAt,
            serverDeletedAt: mutation.deletedAt,
            localSyncState: UserContentSyncState(rawValue: syncStateRaw) ?? .synced
        )
    }

    private func localMergeCandidate(
        mutation: ServerUserContentMutation,
        record: ServerAnnotationRecord
    ) throws -> UserContentMergeCandidate? {
        let statement = try connection.prepare(
            """
            SELECT sync_state, updated_at, deleted_at
            FROM notes
            WHERE code_version = ? AND section_id = ? AND block_id = ?
            LIMIT 1;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: record.codeVersion, index: 1, to: statement)
        sqlite3_bind_int64(statement, 2, record.sectionID)
        try connection.bind(text: record.normalizedBlockID, index: 3, to: statement)

        guard try connection.step(statement) == SQLITE_ROW else { return nil }
        let syncStateRaw = connection.stringOrNil(at: 0, in: statement) ?? syncedContentState
        let updatedAt = connection.stringOrNil(at: 1, in: statement).flatMap { isoFormatter.date(from: $0) }
        guard updatedAt != nil || connection.stringOrNil(at: 0, in: statement) != nil else { return nil }
        let deletedAt = connection.stringOrNil(at: 2, in: statement).flatMap { isoFormatter.date(from: $0) }
        return UserContentMergeCandidate(
            recordID: mutation.recordID,
            entityKind: mutation.entityKind,
            localUpdatedAt: updatedAt,
            serverUpdatedAt: mutation.updatedAt,
            localDeletedAt: deletedAt,
            serverDeletedAt: mutation.deletedAt,
            localSyncState: UserContentSyncState(rawValue: syncStateRaw) ?? .synced
        )
    }

    func applyServerUserContentMutation(_ mutation: ServerUserContentMutation) throws {
        let localized = localizedServerMutation(mutation)
        switch localized {
        case .savedItem(let record):
            try performTransaction {
                let siblings = try recordRemoteEvidence(localized, codeVersion: record.codeVersion, folderID: 0, sectionID: record.sectionID)
                if record.deletedAt == nil {
                    try upsertServerBookmark(record)
                } else if siblings.isEmpty {
                    try deleteServerBookmark(sectionID: record.sectionID, codeVersion: record.codeVersion)
                }
            }
        case .annotation(let record):
            if record.deletedAt != nil {
                try deleteServerAnnotation(record)
            } else {
                try upsertServerAnnotation(record)
            }
        case .project(let record):
            if record.deletedAt != nil {
                try deleteServerProject(record)
            } else {
                try upsertServerProject(record)
            }
        case .projectSection(let record):
            let legacyID = record.localFolderID.map { "\(record.userID):project:\(record.codeVersion):\($0)" }
            guard let folderID = try localFolderID(clientID: record.folderClientID ?? legacyID, codeVersion: record.codeVersion)
                    ?? (record.folderClientID == nil ? record.localFolderID : nil) else {
                if record.deletedAt != nil { try deleteServerProjectSection(record) }
                return
            }
            try performTransaction {
                let siblings = try recordRemoteEvidence(localized, codeVersion: record.codeVersion, folderID: folderID, sectionID: record.sectionID)
                if record.deletedAt != nil || record.selectionResetAt != nil {
                    if siblings.isEmpty && record.deletedAt != nil {
                        try deleteServerProjectSection(record)
                        return
                    }
                    // Rebuild the display row from the surviving passage identities.
                    if !siblings.isEmpty {
                        try deleteRows(sql: "DELETE FROM folder_sections WHERE code_version = ? AND folder_id = ? AND section_id = ?;",
                                       codeVersion: record.codeVersion, firstID: folderID, secondID: record.sectionID)
                    }
                }
                if record.deletedAt == nil { try upsertServerProjectSection(record) }
                for case .projectSection(let sibling) in siblings {
                    try upsertServerProjectSection(sibling, rebuildingSibling: true)
                }
            }
        case .workboard:
            // Workboards remain web-only. Recognize their sync records so they
            // never prevent iOS from applying the rest of a user's saved data.
            break
        case .continuity:
            break
        case .codeVersionClear(let record):
            try applyServerCodeVersionClear(record)
        }
    }

    private func recordRemoteEvidence(_ mutation: ServerUserContentMutation, codeVersion: String, folderID: Int64,
                                      sectionID: Int64) throws -> [ServerUserContentMutation] {
        let statement = try connection.prepare("""
            INSERT OR REPLACE INTO remote_evidence(record_id, code_version, folder_id, section_id, payload)
            VALUES (?, ?, ?, ?, ?);
            """)
        defer { connection.finalize(statement) }
        try connection.bind(text: mutation.recordID, index: 1, to: statement)
        try connection.bind(text: codeVersion, index: 2, to: statement)
        sqlite3_bind_int64(statement, 3, folderID)
        sqlite3_bind_int64(statement, 4, sectionID)
        let payload = String(decoding: try JSONEncoder().encode(mutation), as: UTF8.self)
        try connection.bind(text: payload, index: 5, to: statement)
        _ = try connection.step(statement)
        if mutation.deletedAt == nil {
            guard case .projectSection(let record) = mutation, record.selectionResetAt != nil else { return [] }
        }
        let siblings = try connection.prepare("""
            SELECT payload FROM remote_evidence WHERE code_version = ? AND folder_id = ? AND section_id = ? AND record_id <> ?
            ORDER BY record_id;
            """)
        defer { connection.finalize(siblings) }
        try connection.bind(text: codeVersion, index: 1, to: siblings)
        sqlite3_bind_int64(siblings, 2, folderID)
        sqlite3_bind_int64(siblings, 3, sectionID)
        try connection.bind(text: mutation.recordID, index: 4, to: siblings)
        var active: [ServerUserContentMutation] = []
        while try connection.step(siblings) == SQLITE_ROW {
            let data = Data(connection.string(at: 0, in: siblings).utf8)
            let sibling = try JSONDecoder().decode(ServerUserContentMutation.self, from: data)
            if sibling.deletedAt == nil { active.append(sibling) }
        }
        return active
    }

    private func localizedServerMutation(_ mutation: ServerUserContentMutation) -> ServerUserContentMutation {
        switch mutation {
        case .savedItem(let record):
            return .savedItem(ServerSavedItemRecord(
                id: record.id,
                userID: record.userID,
                codeVersion: localCodeVersion(record.codeVersion),
                sectionID: record.sectionID,
                updatedAt: record.updatedAt,
                deletedAt: record.deletedAt,
                serverEventID: record.serverEventID
            ))
        case .annotation(let record):
            return .annotation(ServerAnnotationRecord(
                id: record.id,
                userID: record.userID,
                codeVersion: localCodeVersion(record.codeVersion),
                sectionID: record.sectionID,
                blockID: record.blockID,
                noteBody: record.noteBody,
                tags: record.tags,
                updatedAt: record.updatedAt,
                deletedAt: record.deletedAt,
                serverEventID: record.serverEventID
            ))
        case .project(let record):
            return .project(ServerProjectRecord(
                id: record.id,
                userID: record.userID,
                codeVersion: localCodeVersion(record.codeVersion),
                clientID: record.clientID,
                localFolderID: record.localFolderID,
                name: record.name,
                address: record.address,
                description: record.description,
                structuredFacts: record.structuredFacts,
                openQuestions: record.openQuestions,
                recordsChecklist: record.recordsChecklist,
                colorHex: record.colorHex,
                sortOrder: record.sortOrder,
                folderType: record.folderType,
                archivedAt: record.archivedAt,
                updatedAt: record.updatedAt,
                deletedAt: record.deletedAt,
                serverEventID: record.serverEventID
            ))
        case .projectSection(let record):
            return .projectSection(ServerProjectSectionRecord(
                id: record.id,
                userID: record.userID,
                codeVersion: localCodeVersion(record.codeVersion),
                folderClientID: record.folderClientID,
                folderType: record.folderType,
                localFolderID: record.localFolderID,
                sectionID: record.sectionID,
                scope: record.scope,
                updatedAt: record.updatedAt,
                deletedAt: record.deletedAt,
                serverEventID: record.serverEventID,
                selectedExcerpts: record.selectedExcerpts,
                selectedExcerptOccurrences: record.selectedExcerptOccurrences, selectionResetAt: record.selectionResetAt,
                includesWholeSection: record.includesWholeSection, blockID: record.blockID
            ))
        case .workboard:
            return mutation
        case .continuity:
            return mutation
        case .codeVersionClear(let record):
            return .codeVersionClear(ServerContinuityRecord(
                userID: record.userID,
                codeVersion: localCodeVersion(record.codeVersion),
                values: record.values,
                updatedAt: record.updatedAt,
                serverEventID: record.serverEventID
            ))
        }
    }

    private func localCodeVersion(_ codeVersion: String) -> String {
        UserContentSyncCodeVersion.local(codeVersion)
    }

    private func upsertServerBookmark(_ record: ServerSavedItemRecord) throws {
        let timestamp = isoFormatter.string(from: record.updatedAt)
        let statement = try connection.prepare(
            """
            INSERT INTO bookmarks (
                code_version, section_id, created_at, updated_at, client_id,
                owner_id, visibility, sync_state, deleted_at
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL)
            ON CONFLICT(code_version, section_id) DO UPDATE SET
                updated_at = excluded.updated_at,
                sync_state = excluded.sync_state,
                deleted_at = NULL;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: record.codeVersion, index: 1, to: statement)
        sqlite3_bind_int64(statement, 2, record.sectionID)
        try connection.bind(text: timestamp, index: 3, to: statement)
        try connection.bind(text: timestamp, index: 4, to: statement)
        try connection.bind(text: record.id, index: 5, to: statement)
        try connection.bind(text: record.userID, index: 6, to: statement)
        try connection.bind(text: personalVisibility, index: 7, to: statement)
        try connection.bind(text: syncedContentState, index: 8, to: statement)
        _ = try connection.step(statement)
    }

    private func deleteServerBookmark(sectionID: Int64, codeVersion: String) throws {
        try deleteRows(sql: "DELETE FROM bookmarks WHERE code_version = ? AND section_id = ?;", codeVersion: codeVersion, sectionID: sectionID)
        // Project memberships have independent server identities. A legacy
        // project can retain a passage even after its global bookmark is gone.
        try deleteRows(sql: """
            DELETE FROM folder_sections WHERE code_version = ? AND section_id = ?
              AND NOT EXISTS (
                SELECT 1 FROM remote_evidence AS evidence
                WHERE evidence.code_version = folder_sections.code_version
                  AND evidence.folder_id = folder_sections.folder_id
                  AND evidence.section_id = folder_sections.section_id
                  AND json_extract(evidence.payload, '$.projectSection.deletedAt') IS NULL
              );
            """, codeVersion: codeVersion, sectionID: sectionID)
    }

    private func upsertServerAnnotation(_ record: ServerAnnotationRecord) throws {
        if let noteBody = record.noteBody {
            try upsertServerNote(record, body: noteBody)
        }
        if let tags = record.tags {
            try setServerTags(
                tags,
                sectionID: record.sectionID,
                blockID: record.normalizedBlockID,
                codeVersion: record.codeVersion,
                userID: record.userID,
                updatedAt: record.updatedAt
            )
        }
    }

    private func upsertServerNote(_ record: ServerAnnotationRecord, body: String) throws {
        let timestamp = isoFormatter.string(from: record.updatedAt)
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try deleteRows(
                sql: "DELETE FROM notes WHERE code_version = ? AND section_id = ? AND block_id = ?;",
                codeVersion: record.codeVersion,
                sectionID: record.sectionID,
                text: record.normalizedBlockID
            )
            return
        }

        let statement = try connection.prepare(
            """
            INSERT INTO notes (
                code_version, section_id, block_id, body, created_at, updated_at, client_id,
                owner_id, visibility, sync_state, deleted_at
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)
            ON CONFLICT(code_version, section_id, block_id) DO UPDATE SET
                body = excluded.body,
                updated_at = excluded.updated_at,
                sync_state = excluded.sync_state,
                deleted_at = NULL;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: record.codeVersion, index: 1, to: statement)
        sqlite3_bind_int64(statement, 2, record.sectionID)
        try connection.bind(text: record.normalizedBlockID, index: 3, to: statement)
        try connection.bind(text: body, index: 4, to: statement)
        try connection.bind(text: timestamp, index: 5, to: statement)
        try connection.bind(text: timestamp, index: 6, to: statement)
        try connection.bind(text: record.id, index: 7, to: statement)
        try connection.bind(text: record.userID, index: 8, to: statement)
        try connection.bind(text: personalVisibility, index: 9, to: statement)
        try connection.bind(text: syncedContentState, index: 10, to: statement)
        _ = try connection.step(statement)
    }

    private func setServerTags(_ tags: [String], sectionID: Int64, blockID: String = "", codeVersion: String, userID: String, updatedAt: Date) throws {
        let cleaned = tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let normalizedBlockID = blockID.trimmingCharacters(in: .whitespacesAndNewlines)
        let timestamp = isoFormatter.string(from: updatedAt)

        try performTransaction {
            try deleteRows(sql: "DELETE FROM bookmark_tags WHERE code_version = ? AND section_id = ? AND block_id = ?;", codeVersion: codeVersion, sectionID: sectionID, text: normalizedBlockID)
            guard !cleaned.isEmpty else { return }

            let insert = try connection.prepare(
                """
                INSERT INTO bookmark_tags (
                    code_version, section_id, block_id, tag, created_at, updated_at, client_id,
                    owner_id, visibility, sync_state, deleted_at
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL);
                """
            )
            defer { connection.finalize(insert) }
            for tag in cleaned {
                sqlite3_reset(insert)
                sqlite3_clear_bindings(insert)
                try connection.bind(text: codeVersion, index: 1, to: insert)
                sqlite3_bind_int64(insert, 2, sectionID)
                try connection.bind(text: normalizedBlockID, index: 3, to: insert)
                try connection.bind(text: tag, index: 4, to: insert)
                try connection.bind(text: timestamp, index: 5, to: insert)
                try connection.bind(text: timestamp, index: 6, to: insert)
                try connection.bind(text: "\(userID):tags:\(codeVersion):\(sectionID):\(normalizedBlockID):\(tag)", index: 7, to: insert)
                try connection.bind(text: userID, index: 8, to: insert)
                try connection.bind(text: personalVisibility, index: 9, to: insert)
                try connection.bind(text: syncedContentState, index: 10, to: insert)
                _ = try connection.step(insert)
            }
        }
    }

    private func deleteServerAnnotation(_ record: ServerAnnotationRecord) throws {
        let recordID = record.id.lowercased()
        let deletesTags = recordID.contains(":tags:") || recordID.contains("-tags-")
        let deletesNote = !deletesTags
        try performTransaction {
            if deletesNote {
                try deleteRows(
                    sql: "DELETE FROM notes WHERE code_version = ? AND section_id = ? AND block_id = ?;",
                    codeVersion: record.codeVersion,
                    sectionID: record.sectionID,
                    text: record.normalizedBlockID
                )
            }
            if deletesTags {
                try deleteRows(
                    sql: "DELETE FROM bookmark_tags WHERE code_version = ? AND section_id = ? AND block_id = ?;",
                    codeVersion: record.codeVersion,
                    sectionID: record.sectionID,
                    text: record.normalizedBlockID
                )
            }
        }
    }

    private func upsertServerProject(_ record: ServerProjectRecord) throws {
        let clientID = UserContentProjectIdentity.stable(
            record.clientID ?? record.id,
            userID: record.userID
        ) ?? record.clientID ?? record.id
        let localIDs = try localFolderIDs(clientID: clientID, codeVersion: record.codeVersion)
        if let localID = localIDs.first {
            try performTransaction {
                try mergeServerProjectDuplicates(
                    primaryFolderID: localID,
                    duplicateFolderIDs: Array(localIDs.dropFirst()),
                    codeVersion: record.codeVersion
                )
                try updateServerProject(record, localFolderID: localID, clientID: clientID)
            }
            return
        }
        try insertServerProject(record, clientID: clientID)
    }

    private func insertServerProject(_ record: ServerProjectRecord, clientID: String) throws {
        let timestamp = isoFormatter.string(from: record.updatedAt)
        let structuredFactsJSON = try encodedProjectStructuredFacts(record.structuredFacts ?? [])
        let statement = try connection.prepare(
            """
            INSERT INTO folders (
                client_id, owner_id, visibility, sync_state, code_version, name,
                address, description, structured_facts_json, color_hex, folder_type, sort_order, archived_at, created_at, updated_at, deleted_at
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL);
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: clientID, index: 1, to: statement)
        try connection.bind(text: record.userID, index: 2, to: statement)
        try connection.bind(text: personalVisibility, index: 3, to: statement)
        try connection.bind(text: syncedContentState, index: 4, to: statement)
        try connection.bind(text: record.codeVersion, index: 5, to: statement)
        try connection.bind(text: record.name ?? "Project", index: 6, to: statement)
        try connection.bind(text: record.address ?? "", index: 7, to: statement)
        try connection.bind(text: record.description ?? "", index: 8, to: statement)
        try connection.bind(text: structuredFactsJSON, index: 9, to: statement)
        try connection.bind(text: record.colorHex ?? CodeFolder.defaultColorHex, index: 10, to: statement)
        try connection.bind(text: record.folderType.rawValue, index: 11, to: statement)
        sqlite3_bind_int64(statement, 12, Int64(record.sortOrder ?? 0))
        if let archivedAt = record.archivedAt {
            try connection.bind(text: isoFormatter.string(from: archivedAt), index: 13, to: statement)
        } else {
            sqlite3_bind_null(statement, 13)
        }
        try connection.bind(text: timestamp, index: 14, to: statement)
        try connection.bind(text: timestamp, index: 15, to: statement)
        _ = try connection.step(statement)
        try storeProjectWorkflow(id: connection.lastInsertedRowID(), codeVersion: record.codeVersion,
                                 openQuestions: record.openQuestions ?? [], recordsChecklist: record.recordsChecklist ?? [])
    }

    private func mergeServerProjectDuplicates(
        primaryFolderID: Int64,
        duplicateFolderIDs: [Int64],
        codeVersion: String
    ) throws {
        guard !duplicateFolderIDs.isEmpty else { return }

        let copyMemberships = try connection.prepare(
            """
            INSERT OR IGNORE INTO folder_sections (
                client_id, owner_id, visibility, sync_state, folder_id,
                code_version, section_id, added_at, updated_at, deleted_at, selected_excerpts_json, reader_excerpt_offsets, selected_excerpt_occurrences,
                includes_whole_section
            )
            SELECT
                client_id, owner_id, visibility, sync_state, ?,
                code_version, section_id, added_at, updated_at, deleted_at, selected_excerpts_json, reader_excerpt_offsets, selected_excerpt_occurrences,
                includes_whole_section
            FROM folder_sections
            WHERE folder_id = ? AND code_version = ?;
            """
        )
        defer { connection.finalize(copyMemberships) }
        let deleteMemberships = try connection.prepare(
            "DELETE FROM folder_sections WHERE folder_id = ? AND code_version = ?;"
        )
        defer { connection.finalize(deleteMemberships) }
        let deleteFolder = try connection.prepare(
            "DELETE FROM folders WHERE id = ? AND code_version = ?;"
        )
        defer { connection.finalize(deleteFolder) }

        for duplicateFolderID in duplicateFolderIDs where duplicateFolderID != primaryFolderID {
            sqlite3_reset(copyMemberships)
            sqlite3_clear_bindings(copyMemberships)
            sqlite3_bind_int64(copyMemberships, 1, primaryFolderID)
            sqlite3_bind_int64(copyMemberships, 2, duplicateFolderID)
            try connection.bind(text: codeVersion, index: 3, to: copyMemberships)
            _ = try connection.step(copyMemberships)

            sqlite3_reset(deleteMemberships)
            sqlite3_clear_bindings(deleteMemberships)
            sqlite3_bind_int64(deleteMemberships, 1, duplicateFolderID)
            try connection.bind(text: codeVersion, index: 2, to: deleteMemberships)
            _ = try connection.step(deleteMemberships)

            sqlite3_reset(deleteFolder)
            sqlite3_clear_bindings(deleteFolder)
            sqlite3_bind_int64(deleteFolder, 1, duplicateFolderID)
            try connection.bind(text: codeVersion, index: 2, to: deleteFolder)
            _ = try connection.step(deleteFolder)
        }
    }

    private func updateServerProject(_ record: ServerProjectRecord, localFolderID: Int64, clientID: String) throws {
        let timestamp = isoFormatter.string(from: record.updatedAt)
        let knownWorkflow = try folderWorkflowValues(id: localFolderID, codeVersion: record.codeVersion)
        let structuredFactsJSON = try record.structuredFacts.map(encodedProjectStructuredFacts) ??
            folderStructuredFactsJSON(id: localFolderID, codeVersion: record.codeVersion)
        let statement = try connection.prepare(
            """
            UPDATE folders
            SET
                client_id = ?,
                owner_id = ?,
                visibility = ?,
                sync_state = ?,
                name = ?,
                address = ?,
                description = ?,
                structured_facts_json = ?,
                color_hex = ?,
                folder_type = ?,
                sort_order = ?,
                archived_at = ?,
                updated_at = ?,
                deleted_at = NULL
            WHERE id = ? AND code_version = ?;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: clientID, index: 1, to: statement)
        try connection.bind(text: record.userID, index: 2, to: statement)
        try connection.bind(text: personalVisibility, index: 3, to: statement)
        try connection.bind(text: syncedContentState, index: 4, to: statement)
        try connection.bind(text: record.name ?? "Project", index: 5, to: statement)
        try connection.bind(text: record.address ?? "", index: 6, to: statement)
        try connection.bind(text: record.description ?? "", index: 7, to: statement)
        try connection.bind(text: structuredFactsJSON, index: 8, to: statement)
        try connection.bind(text: record.colorHex ?? CodeFolder.defaultColorHex, index: 9, to: statement)
        try connection.bind(text: record.folderType.rawValue, index: 10, to: statement)
        sqlite3_bind_int64(statement, 11, Int64(record.sortOrder ?? 0))
        if let archivedAt = record.archivedAt {
            try connection.bind(text: isoFormatter.string(from: archivedAt), index: 12, to: statement)
        } else {
            sqlite3_bind_null(statement, 12)
        }
        try connection.bind(text: timestamp, index: 13, to: statement)
        sqlite3_bind_int64(statement, 14, localFolderID)
        try connection.bind(text: record.codeVersion, index: 15, to: statement)
        _ = try connection.step(statement)
        try storeProjectWorkflow(id: localFolderID, codeVersion: record.codeVersion,
            openQuestions: record.openQuestions ?? (knownWorkflow["openQuestions"] == nil ? [] : nil),
            recordsChecklist: record.recordsChecklist ?? (knownWorkflow["recordsChecklist"] == nil ? [] : nil))
    }

    private func deleteServerProject(_ record: ServerProjectRecord) throws {
        var folderIDs = try localFolderIDs(
            clientID: record.clientID ?? record.id,
            codeVersion: record.codeVersion
        )
        if folderIDs.isEmpty, record.localFolderID > 0 {
            folderIDs = [record.localFolderID]
        }
        try performTransaction {
            for folderID in folderIDs {
                try deleteRows(sql: "DELETE FROM folder_sections WHERE code_version = ? AND folder_id = ?;", codeVersion: record.codeVersion, sectionID: folderID)
                try deleteRows(sql: "DELETE FROM folders WHERE code_version = ? AND id = ?;", codeVersion: record.codeVersion, sectionID: folderID)
            }
        }
    }

    // Web whole-section links have a separate ":manual" server ID. The
    // local row also holds any independently saved excerpts for that section.
    private func isSeparateManualLink(_ record: ServerProjectSectionRecord, folderID: Int64) throws -> Bool {
        guard record.scope == "manual", record.selectedExcerpts?.isEmpty != false else { return false }
        let statement = try connection.prepare("""
            SELECT 1 FROM folder_sections WHERE folder_id = ? AND code_version = ? AND section_id = ?
              AND client_id <> ? AND selected_excerpts_json IS NOT NULL AND selected_excerpts_json <> '[]';
            """)
        defer { connection.finalize(statement) }
        sqlite3_bind_int64(statement, 1, folderID)
        try connection.bind(text: record.codeVersion, index: 2, to: statement)
        sqlite3_bind_int64(statement, 3, record.sectionID)
        try connection.bind(text: record.id, index: 4, to: statement)
        return try connection.step(statement) == SQLITE_ROW
    }

    private func upsertServerProjectSection(_ record: ServerProjectSectionRecord, rebuildingSibling: Bool = false) throws {
        let legacyClientID = record.localFolderID.map {
            "\(record.userID):project:\(record.codeVersion):\($0)"
        }
        guard let folderID = try localFolderID(
            clientID: record.folderClientID ?? legacyClientID,
            codeVersion: record.codeVersion
        ) else {
            return
        }
        let isManualSibling = try isSeparateManualLink(record, folderID: folderID)
        let previous = try folderSectionEvidence(sectionID: record.sectionID, folderID: folderID, codeVersion: record.codeVersion)
        let incoming = record.selectedExcerpts ?? []
        let incomingWhole = record.blockID?.isEmpty != false && (record.includesWholeSection == true || incoming.isEmpty)
        var saved: ReaderEvidenceText
        var coversWhole = incomingWhole
        if let reset = record.selectionResetAt, !rebuildingSibling {
            saved = ReaderEvidenceText(excerpts: incoming)
            // The server sends a complete post-deletion snapshot. Only newer,
            // unacknowledged local actions belong to this lifetime.
            for item in try localIntentQueueItems(entityType: .folderSection) where item.state != .synced
                && item.mutationUpdatedAt > reset && item.payload.folderID == folderID && item.payload.sectionID == record.sectionID
                && localCodeVersion(item.payload.codeVersion) == record.codeVersion && item.payload.values["scope"] == record.scope
                && item.operationType == .upsert {
                let values = item.payload.values
                let queued = ServerProjectSectionRecord.decodeExcerpts(values["selectedExcerpts"]) ?? []
                coversWhole = coversWhole || queued.isEmpty || values["includesWholeSection"] == "true"
                saved.excerpts = mergeFolderSectionExcerpts(saved.excerpts, queued)
                saved.addOccurrences(ServerProjectSectionRecord.decodeOccurrences(values["selectedExcerptOccurrences"]) ?? [:])
            }
        } else {
            saved = previous ?? ReaderEvidenceText(excerpts: [])
            coversWhole = coversWhole || previous?.coversWholeSection == true
            saved.excerpts = mergeFolderSectionExcerpts(saved.excerpts, incoming)
        }
        saved.includesWholeSection = saved.excerpts.isEmpty ? (coversWhole ? nil : false) : (coversWhole ? true : nil)
        saved.addOccurrences(record.selectedExcerptOccurrences ?? [:])
        let timestamp = isoFormatter.string(from: record.updatedAt)
        let statement = try connection.prepare(
            """
            INSERT INTO folder_sections (
                client_id, owner_id, visibility, sync_state, folder_id,
                code_version, section_id, added_at, updated_at, deleted_at, selected_excerpts_json, selected_excerpt_occurrences,
                includes_whole_section
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?, ?)
            ON CONFLICT(folder_id, code_version, section_id) DO UPDATE SET
                client_id = CASE WHEN ? THEN folder_sections.client_id ELSE excluded.client_id END,
                owner_id = excluded.owner_id, visibility = excluded.visibility,
                sync_state = excluded.sync_state, updated_at = MAX(folder_sections.updated_at, excluded.updated_at), deleted_at = NULL,
                selected_excerpts_json = excluded.selected_excerpts_json,
                selected_excerpt_occurrences = excluded.selected_excerpt_occurrences,
                includes_whole_section = excluded.includes_whole_section,
                reader_excerpt_offsets = CASE WHEN ? THEN NULL ELSE folder_sections.reader_excerpt_offsets END;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: record.id, index: 1, to: statement)
        try connection.bind(text: record.userID, index: 2, to: statement)
        try connection.bind(text: personalVisibility, index: 3, to: statement)
        try connection.bind(text: syncedContentState, index: 4, to: statement)
        sqlite3_bind_int64(statement, 5, folderID)
        try connection.bind(text: record.codeVersion, index: 6, to: statement)
        sqlite3_bind_int64(statement, 7, record.sectionID)
        try connection.bind(text: timestamp, index: 8, to: statement)
        try connection.bind(text: timestamp, index: 9, to: statement)
        if !saved.excerpts.isEmpty {
            let json = String(decoding: try JSONEncoder().encode(saved.excerpts), as: UTF8.self)
            try connection.bind(text: json, index: 10, to: statement)
        }
        if !saved.occurrences.isEmpty {
            let json = String(decoding: try JSONEncoder().encode(saved.occurrences), as: UTF8.self)
            try connection.bind(text: json, index: 11, to: statement)
        }
        if let includesWholeSection = saved.includesWholeSection {
            sqlite3_bind_int(statement, 12, includesWholeSection ? 1 : 0)
        }
        sqlite3_bind_int(statement, 13, isManualSibling ? 1 : 0)
        sqlite3_bind_int(statement, 14, record.selectionResetAt == nil || rebuildingSibling ? 0 : 1)
        _ = try connection.step(statement)
    }

    private func deleteServerProjectSection(_ record: ServerProjectSectionRecord) throws {
        let legacyClientID = record.localFolderID.map {
            "\(record.userID):project:\(record.codeVersion):\($0)"
        }
        if let folderID = try localFolderID(
            clientID: record.folderClientID ?? legacyClientID,
            codeVersion: record.codeVersion
        ) ?? (record.folderClientID == nil ? record.localFolderID : nil) {
            if try isSeparateManualLink(record, folderID: folderID) {
                guard record.blockID?.isEmpty != false else { return }
                let statement = try connection.prepare("""
                    UPDATE folder_sections SET includes_whole_section = NULL
                    WHERE code_version = ? AND folder_id = ? AND section_id = ?;
                    """)
                defer { connection.finalize(statement) }
                try connection.bind(text: record.codeVersion, index: 1, to: statement)
                sqlite3_bind_int64(statement, 2, folderID)
                sqlite3_bind_int64(statement, 3, record.sectionID)
                _ = try connection.step(statement)
                return
            }
            try deleteRows(sql: "DELETE FROM folder_sections WHERE code_version = ? AND folder_id = ? AND section_id = ?;", codeVersion: record.codeVersion, firstID: folderID, secondID: record.sectionID)
        } else if record.folderClientID == nil && record.localFolderID == nil {
            // Legacy untargeted removals cover all memberships. An unknown explicit
            // project must leave other projects and their selection locations intact.
            try deleteRows(sql: "DELETE FROM folder_sections WHERE code_version = ? AND section_id = ?;", codeVersion: record.codeVersion, sectionID: record.sectionID)
        }
    }

    private func applyServerCodeVersionClear(_ record: ServerContinuityRecord) throws {
        let equivalentVersions = UserContentSyncCodeVersion.equivalentLocalVersions(record.codeVersion)
        switch record.values["scope"] {
        case "bookmarks":
            for codeVersion in equivalentVersions {
                try deleteRows(sql: "DELETE FROM remote_evidence WHERE code_version = ?;", codeVersion: codeVersion)
                try deleteRows(sql: "DELETE FROM bookmarks WHERE code_version = ?;", codeVersion: codeVersion)
                try deleteRows(sql: "DELETE FROM folder_sections WHERE code_version = ?;", codeVersion: codeVersion)
            }
        case "notes":
            for codeVersion in equivalentVersions {
                try deleteRows(sql: "DELETE FROM notes WHERE code_version = ?;", codeVersion: codeVersion)
            }
        case "tags":
            for codeVersion in equivalentVersions {
                try deleteRows(sql: "DELETE FROM bookmark_tags WHERE code_version = ?;", codeVersion: codeVersion)
            }
        case "folders":
            try performTransaction {
                for codeVersion in equivalentVersions {
                    try deleteRows(sql: "DELETE FROM remote_evidence WHERE code_version = ? AND folder_id <> 0;", codeVersion: codeVersion)
                    try deleteRows(sql: "DELETE FROM folder_sections WHERE code_version = ?;", codeVersion: codeVersion)
                    try deleteRows(sql: "DELETE FROM folders WHERE code_version = ?;", codeVersion: codeVersion)
                }
            }
        default:
            break
        }
    }

    func withReadSnapshot<T>(_ read: () throws -> T) throws -> T {
        try connection.withExclusiveAccess {
            try connection.execute("BEGIN DEFERRED TRANSACTION;")
            do {
                let snapshot = try read()
                try connection.execute("COMMIT;")
                return snapshot
            } catch {
                try? connection.execute("ROLLBACK;")
                throw error
            }
        }
    }

    private func performTransaction(_ updates: () throws -> Void) throws {
        try connection.withExclusiveAccess {
            try connection.execute("BEGIN IMMEDIATE TRANSACTION;")
            do {
                try updates()
                try connection.execute("COMMIT;")
            } catch {
                try? connection.execute("ROLLBACK;")
                throw error
            }
        }
    }

    private func deleteRows(sql: String, codeVersion: String) throws {
        let statement = try connection.prepare(sql)
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)
        _ = try connection.step(statement)
    }

    private func deleteRows(sql: String, codeVersion: String, sectionID: Int64) throws {
        let statement = try connection.prepare(sql)
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)
        sqlite3_bind_int64(statement, 2, sectionID)
        _ = try connection.step(statement)
    }

    private func deleteRows(sql: String, codeVersion: String, sectionID: Int64, text: String) throws {
        let statement = try connection.prepare(sql)
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)
        sqlite3_bind_int64(statement, 2, sectionID)
        try connection.bind(text: text, index: 3, to: statement)
        _ = try connection.step(statement)
    }

    private func deleteRows(sql: String, codeVersion: String, firstID: Int64, secondID: Int64) throws {
        let statement = try connection.prepare(sql)
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)
        sqlite3_bind_int64(statement, 2, firstID)
        sqlite3_bind_int64(statement, 3, secondID)
        _ = try connection.step(statement)
    }

    /// Synced queue entries are retained as the durable record of what this
    /// device most recently asked the server to do. Older deployments created
    /// more than one server ID for the same saved section, so a full pull can
    /// still contain an old active alias after the canonical delete succeeds.
    /// Keep the newer local intent authoritative until a genuinely newer row
    /// arrives or the user saves the section again.
    private func latestBookmarkIntents() throws -> [BookmarkIdentity: LocalSyncIntent] {
        var intents: [BookmarkIdentity: LocalSyncIntent] = [:]
        for item in try localIntentQueueItems(entityType: .bookmark) {
            guard let sectionID = item.payload.sectionID else { continue }
            let identity = BookmarkIdentity(
                codeVersion: UserContentSyncCodeVersion.server(item.payload.codeVersion),
                sectionID: sectionID
            )
            let intent = LocalSyncIntent(
                queueID: item.id,
                operationType: item.operationType,
                updatedAt: item.mutationUpdatedAt
            )
            if shouldReplace(intents[identity], with: intent) {
                intents[identity] = intent
            }
        }
        return intents
    }

    private func latestFolderSectionIntents() throws -> [FolderSectionIdentity: LocalSyncIntent] {
        var intents: [FolderSectionIdentity: LocalSyncIntent] = [:]
        for item in try localIntentQueueItems(entityType: .folderSection) {
            guard let folderID = item.payload.folderID, let sectionID = item.payload.sectionID else { continue }
            let identity = FolderSectionIdentity(
                codeVersion: UserContentSyncCodeVersion.server(item.payload.codeVersion),
                folderID: folderID,
                sectionID: sectionID
            )
            let intent = LocalSyncIntent(
                queueID: item.id,
                operationType: item.operationType,
                updatedAt: item.mutationUpdatedAt
            )
            if shouldReplace(intents[identity], with: intent) {
                intents[identity] = intent
            }
        }
        return intents
    }

    private func localIntentQueueItems(entityType: SyncEntityType) throws -> [SyncQueueItem] {
        let statement = try connection.prepare(
            """
            SELECT id, client_id, entity_type, operation_type, payload_json, state,
                   attempt_count, created_at, updated_at, last_error, mutation_updated_at
            FROM sync_queue
            WHERE entity_type = ?
            ORDER BY mutation_updated_at ASC, id ASC;
            """
        )
        defer { connection.finalize(statement) }
        try connection.bind(text: entityType.rawValue, index: 1, to: statement)

        var items: [SyncQueueItem] = []
        while try connection.step(statement) == SQLITE_ROW {
            if let item = syncQueueItem(from: statement) {
                items.append(item)
            }
        }
        return items
    }

    private func bookmarkIsVisible(
        sectionID: Int64,
        codeVersion: String,
        rowUpdatedAt: Date,
        intents: [BookmarkIdentity: LocalSyncIntent]
    ) -> Bool {
        let identity = BookmarkIdentity(
            codeVersion: UserContentSyncCodeVersion.server(codeVersion),
            sectionID: sectionID
        )
        return rowIsVisible(updatedAt: rowUpdatedAt, latestIntent: intents[identity])
    }

    private func folderSectionIsVisible(
        folderID: Int64,
        sectionID: Int64,
        codeVersion: String,
        rowUpdatedAt: Date,
        intents: [FolderSectionIdentity: LocalSyncIntent]
    ) -> Bool {
        let identity = FolderSectionIdentity(
            codeVersion: UserContentSyncCodeVersion.server(codeVersion),
            folderID: folderID,
            sectionID: sectionID
        )
        return rowIsVisible(updatedAt: rowUpdatedAt, latestIntent: intents[identity])
    }

    private func rowIsVisible(updatedAt: Date, latestIntent: LocalSyncIntent?) -> Bool {
        guard let latestIntent, latestIntent.updatedAt >= updatedAt else { return true }
        return latestIntent.operationType != .delete
    }

    private func shouldReplace(_ existing: LocalSyncIntent?, with candidate: LocalSyncIntent) -> Bool {
        guard let existing else { return true }
        if candidate.updatedAt != existing.updatedAt {
            return candidate.updatedAt > existing.updatedAt
        }
        return candidate.queueID > existing.queueID
    }

    private func dateFromDatabase(_ value: String) -> Date {
        isoFormatter.date(from: value) ?? .distantPast
    }

    private func countRows(sql: String, codeVersion: String) throws -> Int {
        let statement = try connection.prepare(sql)
        defer { connection.finalize(statement) }
        try connection.bind(text: codeVersion, index: 1, to: statement)
        return try connection.step(statement) == SQLITE_ROW
            ? Int(connection.int64(at: 0, in: statement))
            : 0
    }

    private func countRows(sql: String) throws -> Int {
        let statement = try connection.prepare(sql)
        defer { connection.finalize(statement) }
        return try connection.step(statement) == SQLITE_ROW
            ? Int(connection.int64(at: 0, in: statement))
            : 0
    }
}

/// Database row tuple for a folder. The view model maps this to a
/// `CodeFolder` model so view code never touches SQLite types.
struct FolderRecord: Sendable {
    let id: Int64
    let clientID: String
    let ownerID: String
    let visibility: String
    let syncState: String
    let deletedAt: String?
    let codeVersion: String
    let name: String
    let address: String
    let description: String
    let colorHex: String
    let folderType: String
    let sortOrder: Int
    let createdAt: String
    let updatedAt: String
    let structuredFacts: [ProjectStructuredFact]
    var openQuestions: [ProjectOpenQuestion]? = nil
    var recordsChecklist: [ProjectChecklistRecord]? = nil
}
