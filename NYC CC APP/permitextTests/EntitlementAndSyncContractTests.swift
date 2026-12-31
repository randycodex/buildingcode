import XCTest
import Observation
import StoreKit
import SQLite3
import UIKit
import CryptoKit
import PDFKit
import WebKit
@testable import permitext

extension EntitlementAndSyncContractTests {
    func testNYCSupplement() throws {
        let entries = NYCSupplement.entries
        XCTAssertEqual(entries.count, 19)
        XCTAssertEqual(entries.filter { $0.ids.contains(33000002) }.count, 2)
        XCTAssertTrue(entries.allSatisfy { $0.url.scheme == "https" })
        XCTAssertTrue(entries.contains { $0.ids.contains(9175) && $0.date.contains("June 17, 2027") })
        XCTAssertTrue(entries.contains { $0.ids.contains(31001996) && $0.date.contains("October 19, 2028") })
    }

    @MainActor
    func testSettledReaderHistoryKeepsColdPassagePreviews() async throws {
        func makeLibrary() -> CodeLibraryViewModel {
            let defaults = isolatedEntitlementDefaults()
            return CodeLibraryViewModel(continuityStore: ContinuityStore(defaults: defaults),
                preferencesDefaults: defaults, loadsPersistedAccount: false,
                ownsAccountSync: false)
        }
        let cold = makeLibrary()
        let prepared = makeLibrary()
        for library in [cold, prepared] {
            for _ in 0..<600 where !library.isInitialContentLoaded {
                try await Task.sleep(for: .milliseconds(100))
            }
            let loaded = await library.prepareCodeVersionForEvidence(UserContentSyncCodeVersion.canonicalNYC2022)
            XCTAssertTrue(loaded)
        }
        let building = try XCTUnwrap(prepared.codeSections.first { $0.name == "BUILDING CODE" })
        let clock = ContinuousClock()
        var coldCommit = Duration.zero
        var preparedCommit = Duration.zero
        let targets = try ["101.1", "101.2", "1001.1", "D106.1"].map { number in
            let section = try XCTUnwrap(prepared.sectionSummary(sectionNumber: number, codeSectionID: building.id))
            let target = try XCTUnwrap(prepared.searchReaderTarget(sectionID: section.id))
            let anchor = PublishedHTMLAnchor(sectionNumber: number, title: section.title, anchorID: number, level: 3)
            return (section: section, chapter: target.chapter, anchor: anchor)
        }
        let start = clock.now
        let historyChanged = expectation(description: "Search observes a Reader visit")
        withObservationTracking {
            _ = cold.workspaceRecentlyViewedSections
        } onChange: {
            historyChanged.fulfill()
        }
        var wholeLibraryChangeCount = 0
        let libraryChanges = cold.objectWillChange.sink { _ in wholeLibraryChangeCount += 1 }
        for (section, chapter, anchor) in targets {
            coldCommit += clock.measure { cold.noteSectionOpened(anchor: anchor, chapter: chapter) }
            XCTAssertEqual(cold.recentlyViewedSections.first?.sectionID, section.id, "The visit must appear immediately")
        }
        libraryChanges.cancel()
        XCTAssertEqual(wholeLibraryChangeCount, 0, "Recording visits must leave the Reader's library subscription idle")
        await fulfillment(of: [historyChanged], timeout: 1)
        let immediateVisits = cold.recentlyViewedSections
        let expectedIDs = targets.map { $0.section.id }.reversed()
        XCTAssertEqual(immediateVisits.map(\.sectionID), Array(expectedIDs))
        while cold.recentlyViewedSections.contains(where: { $0.previewText.isEmpty }),
              start.duration(to: clock.now) < .seconds(5) {
            try await Task.sleep(for: .milliseconds(5))
        }
        let previewCompletion = start.duration(to: clock.now)

        var expectedPreviews: [Int64: String] = [:]
        for (section, chapter, anchor) in targets {
            let loaded = await prepared.loadSectionDetailAsync(sectionID: section.id)
            let detail = try XCTUnwrap(loaded)
            preparedCommit += clock.measure { prepared.noteSectionOpened(anchor: anchor, chapter: chapter) }
            let visit = try XCTUnwrap(prepared.recentlyViewedSections.first)
            XCTAssertEqual(visit.sectionID, section.id)
            XCTAssertFalse(visit.previewText.isEmpty)
            XCTAssertEqual(visit.previewText, prepared.sectionPreviewSnippet(from: detail.officialText))
            expectedPreviews[section.id] = visit.previewText
        }
        let completedVisits = cold.recentlyViewedSections
        XCTAssertEqual(completedVisits.map(\.sectionID), immediateVisits.map(\.sectionID))
        XCTAssertEqual(completedVisits.map(\.viewedAt), immediateVisits.map(\.viewedAt))
        for visit in completedVisits {
            XCTAssertEqual(visit.previewText, expectedPreviews[visit.sectionID])
        }
        print("Reader history across four sections, cold main-thread commit \(coldCommit), prepared main-thread commit \(preparedCommit), all cold previews available \(previewCompletion)")
    }

    func testSearchBreadcrumbsFollowSectionRootsAndRestartedLists() throws {
        let version = try XCTUnwrap(BundleDatabaseLocator().availableCodeVersions().first {
            UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.canonicalNYC2022
        })
        let store = try AuthoredCodeStore(jsonURL: version.fileURL, codeID: version.authoredCodeID, jurisdictionID: version.jurisdictionID)
        for (name, number, expected) in [
            ("PLUMBING CODE", "403.1", []),
            ("MECHANICAL CODE", "403.1", []),
            ("PLUMBING CODE", "403.1.1", ["403.1"]),
            ("MECHANICAL CODE", "403.3.1.1", ["403.3", "403.3.1"]),
            ("MECHANICAL CODE", "1.1.", ["401.2"]),
            ("MECHANICAL CODE", "3.1.", ["403.3", "403.3.1", "403.3.1.1"])
        ] as [(String, String, [String])] {
            let category = try XCTUnwrap(store.codeSections().first { $0.name == name }?.id)
            let listID: Int64? = number == "1.1." ? 10403 : number == "3.1." ? 10422 : nil
            let section = try XCTUnwrap(listID.flatMap { store.readerTarget(sectionID: $0)?.section }
                ?? store.sectionSummary(sectionNumber: number, codeSectionID: category))
            let labels = store.searchParentLabels(sectionID: section.id)
            XCTAssertEqual(labels.map { String($0.prefix { !$0.isWhitespace }) }, expected, "\(name) \(number)")
            XCTAssertEqual(store.sectionDetail(sectionID: section.id)?.parentSectionLabels, labels, "Search and Reader use the same hierarchy")
            let presentation = NativeSearchResultPresentation(sectionNumber: number, title: section.title,
                isParagraph: listID != nil, parentLabel: labels.last, snippet: "")
            XCTAssertEqual(presentation.context, listID == nil ? "" : labels.last ?? "")
        }
        for chapter in store.chapters() {
            for section in store.sectionGroups(chapterID: chapter.id).flatMap(\.sections) {
                let number = section.sectionNumber
                guard number.range(of: #"^[A-Z]?\d{3,}(?:\.\d+)*$"#, options: .regularExpression) != nil else { continue }
                for label in store.searchParentLabels(sectionID: section.id) {
                    let parent = label.prefix { !$0.isWhitespace }.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
                    XCTAssertTrue(number.hasPrefix(parent + "."), "A canonical section cannot inherit a neighboring root: \(number) → \(label)")
                }
            }
        }
    }

    func testP7WebHandoffBlocksOpenWithoutRewritingMissingIDs() throws {
        let data = Data(#"""
        {"schema":"permitext-notebook-card","schemaVersion":2,"format":"blocknote-json","document":[
          {"type":"paragraph","props":{},"children":[],"content":[{"type":"text","text":"Calculation: 26 people","styles":{"bold":true,"superscript":true}}]},
          {"type":"paragraph","props":{},"children":[{"type":"paragraph","props":{},"children":[],"content":[]}],"content":[{"type":"permitextReference","props":{"referenceKind":"researchAnswer","referenceID":"answer-1","label":"Saved answer"}}]},
          {"type":"image","props":{"url":"https://per.codes/code/assets/figure.jpg"},"children":[]}
        ]}
        """#.utf8)
        let first = try JSONDecoder().decode(NotebookDocument.self, from: data)
        let second = try JSONDecoder().decode(NotebookDocument.self, from: data)
        XCTAssertEqual(first, second, "Repeated opens must not invent changing draft identities")
        XCTAssertEqual(Set(first.document.map(\.id)).count, 3)
        XCTAssertNotEqual(first.document[1].id, first.document[1].children[0].id)
        XCTAssertEqual(first.document[0].content?.first?.styles?.superscript, true)
        XCTAssertEqual(first.document[1].content?.first?.props?.referenceID, "answer-1")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: JSONEncoder().encode(first)) as? NSDictionary,
                       try JSONSerialization.jsonObject(with: data) as? NSDictionary,
                       "Opening a web handoff retains its original wire document")
    }

    func testP7ReportProvenanceSupportsWebSelectionsAndLegacyScalars() throws {
        let data = Data(#"""
        {"id":"manifest","immutable":true,"schemaVersion":2,"generatorVersion":"permitext-report-v2",
         "project":{"id":"project","name":"Test","address":"","description":""},"draftID":"draft","title":"Report",
         "reportDate":"2026-11-11T00:00:00Z","author":{"userID":"test","displayName":"Tester"},"codeEdition":"2022",
         "items":[],"disclaimers":[],"reportVersion":1,"createdAt":"2026-11-11T00:00:00Z","contentHash":"hash",
         "sourceVersions":{"draftVersion":2,"edition":"2022","selections":[{"sectionID":"2152","hasTables":true,"version":null}]}}
        """#.utf8)
        let manifest = try JSONDecoder().decode(ProjectReportManifest.self, from: data)
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(manifest)) as? [String: Any]
        let original = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(encoded?["sourceVersions"] as? NSDictionary, original?["sourceVersions"] as? NSDictionary)
    }

    func testP7PublishedIllustratedSectionsKeepAllFigures() throws {
        let version = try XCTUnwrap(BundleDatabaseLocator().availableCodeVersions().first {
            UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.canonicalNYC2022
        })
        let store = try AuthoredCodeStore(jsonURL: version.fileURL, codeID: version.authoredCodeID, jurisdictionID: version.jurisdictionID)
        let building = try XCTUnwrap(store.codeSections().first { $0.name == "BUILDING CODE" }?.id)
        for (number, expected) in [("D106.1", 41), ("S101.1", 15), ("M103.1", 2)] {
            let section = try XCTUnwrap(store.sectionSummary(sectionNumber: number, codeSectionID: building))
            let detail = try XCTUnwrap(store.sectionDetail(sectionID: section.id))
            let images = detail.contentBlocks.filter { $0.kind == .image }
            XCTAssertEqual(images.count, expected, number)
            for image in images {
                let id = try XCTUnwrap(image.imageID)
                let root = version.fileURL.deletingLastPathComponent()
                // The Reader also resolves original assets that do not have a
                // prepared-image manifest entry.
                let url = PublishedHTMLContentStore.resolvedImageURL(imageID: id, readAccessURL: root)
                    ?? root.appendingPathComponent("assets").appendingPathComponent(id)
                XCTAssertNotNil(UIImage(contentsOfFile: url.path), "Every restored figure resolves to a decodable bundled image: \(id)")
            }
        }
    }

    @MainActor
    func testP7PDFPreviewReadsFixedBytesAndNavigatesBeforeExport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("per-codes-report-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("Report-v1.pdf")
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { context in
            for number in 1...3 {
                context.beginPage()
                ("Fixed report page \(number)" as NSString).draw(at: CGPoint(x: 40, y: 40), withAttributes: nil)
            }
        }
        try data.write(to: url)
        try autoreleasepool {
            let preview = NativeReportPDFPreviewModel(fileURL: url)
            let view = PDFView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
            view.document = preview.document
            preview.pdfView = view
            XCTAssertEqual(preview.pageCount, 3)
            preview.goToPage(3)
            XCTAssertEqual(preview.currentPage, 3)
            XCTAssertEqual(preview.document?.index(for: try XCTUnwrap(view.currentPage)), 2)
            preview.goToPage(0)
            preview.goToPage(4)
            XCTAssertEqual(preview.currentPage, 3, "Invalid page requests cannot leave the document")
            XCTAssertEqual(try Data(contentsOf: preview.fileURL), data, "Previewing and navigating never rebuilds the fixed export")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "Closing the preview releases its temporary PDF")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path), "Preview cleanup removes only its own temporary directory")
    }

    func testP7PrefixedCitationsRespectCodeAndEnabledScopes() throws {
        let version = try XCTUnwrap(BundleDatabaseLocator().availableCodeVersions().first {
            UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.canonicalNYC2022
        })
        let store = try AuthoredCodeStore(jsonURL: version.fileURL, codeID: version.authoredCodeID, jurisdictionID: version.jurisdictionID)
        for (query, name, number) in [("BC 1004.1.3", "BUILDING CODE", "1004.1.3"),
                                     ("PC § 403.1", "PLUMBING CODE", "403.1"),
                                     ("MC 403.1", "MECHANICAL CODE", "403.1")] {
            let category = try XCTUnwrap(store.codeSections().first { $0.name == name }?.id)
            let matches = store.search(query: query, includeSnippets: false, resultLimit: nil)
            XCTAssertTrue(matches.contains { $0.sectionNumber == number && $0.codeSectionID == category }, query)
            XCTAssertTrue(matches.allSatisfy { $0.codeSectionID == category }, "A prefix never searches a neighboring code")
            XCTAssertTrue(store.search(query: query, allowedCodeSectionIDs: []).isEmpty, "Prefixes cannot enable disabled sources")
        }
        XCTAssertEqual(NativeSearchCitation("BC egress").query, "BC egress")
        XCTAssertNil(NativeSearchCitation("\"BC 1004.1.3\"").codePrefix)
        XCTAssertEqual(NativeSearchCitation("Table BC D106.1").query, "D106.1")
    }
}

private final class ScopedPermitextURLProtocol: URLProtocol {
    typealias Handler = (URLRequest) throws -> (statusCode: Int, data: Data)

    private final class HandlerStore: @unchecked Sendable {
        private let lock = NSLock()
        private var handlers: [String: Handler] = [:]

        func install(_ handler: @escaping Handler, for host: String) {
            lock.lock()
            handlers[host] = handler
            lock.unlock()
        }

        func remove(for host: String) {
            lock.lock()
            handlers.removeValue(forKey: host)
            lock.unlock()
        }

        func handler(for host: String) -> Handler? {
            lock.lock()
            defer { lock.unlock() }
            return handlers[host]
        }
    }

    private static let handlerStore = HandlerStore()

    static func install(_ handler: @escaping Handler, for host: String) {
        handlerStore.install(handler, for: host)
    }

    static func removeHandler(for host: String) {
        handlerStore.remove(for: host)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host else { return false }
        return handlerStore.handler(for: host) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url,
              let host = url.host,
              let handler = Self.handlerStore.handler(for: host)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }

        do {
            let result = try handler(request)
            let response = HTTPURLResponse(
                url: url,
                statusCode: result.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: result.data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private final class ResearchRequestPathRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [String] = []

    func record(_ path: String) {
        lock.lock()
        paths.append(path)
        lock.unlock()
    }

    func contains(_ path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return paths.contains(path)
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return paths
    }
}

private final class RequestTimeoutRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var valuesByPath: [String: TimeInterval] = [:]

    func record(_ request: URLRequest) {
        lock.lock()
        valuesByPath[request.url?.path ?? ""] = request.timeoutInterval
        lock.unlock()
    }

    func timeout(for path: String) -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        return valuesByPath[path]
    }
}

private func permitextRequestBody(_ request: URLRequest) throws -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { throw URLError(.cannotDecodeContentData) }

    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeContentData) }
        if count == 0 { break }
        data.append(buffer, count: count)
    }
    return data
}

private actor StoreKitFinishBarrierProbe {
    private(set) var operationStartCount = 0
    private var isReleased = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func holdOperation() async {
        operationStartCount += 1
        guard !isReleased else { return }
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func releaseOperations() {
        isReleased = true
        let pendingContinuations = continuations
        continuations.removeAll()
        pendingContinuations.forEach { $0.resume() }
    }
}

private actor SyncPullRecorder {
    private var contentMapVersions: [Int?] = []
    private var pullCount = 0
    private var cursors: [Int64?] = []
    private var checkpointCount = 0
    private var excludedMutationKinds: [[String]] = []
    private var checkpointChanged: Bool

    init(checkpointChanged: Bool = true) {
        self.checkpointChanged = checkpointChanged
    }

    func setCheckpointChanged(_ changed: Bool) {
        checkpointChanged = changed
    }

    func recordPull(contentMapVersion: Int?, excludedMutationKinds: [String], sinceEventID: Int64? = nil) {
        cursors.append(sinceEventID)
        pullCount += 1
        contentMapVersions.append(contentMapVersion)
        self.excludedMutationKinds.append(excludedMutationKinds)
    }

    func recordCheckpoint() {
        checkpointCount += 1
    }

    func recordedContentMapVersions() -> [Int?] {
        contentMapVersions
    }

    func recordedCursors() -> [Int64?] { cursors }

    func recordedPullCount() -> Int {
        pullCount
    }

    func recordedCheckpointCount() -> Int {
        checkpointCount
    }

    func recordedExcludedMutationKinds() -> [[String]] {
        excludedMutationKinds
    }

    func currentCheckpointChanged() -> Bool {
        checkpointChanged
    }
}

private actor InitialEntitlementPullGate {
    private var started = 0
    private var waitingForStart: [(Int, CheckedContinuation<Void, Never>)] = []
    private var pending: [CheckedContinuation<Void, Error>] = []

    func hold() async throws {
        started += 1
        let ready = waitingForStart.filter { $0.0 <= started }
        waitingForStart.removeAll { $0.0 <= started }
        ready.forEach { $0.1.resume() }
        try await withCheckedThrowingContinuation { pending.append($0) }
    }

    func waitUntilStarted(_ count: Int = 1) async {
        if started >= count { return }
        await withCheckedContinuation { waitingForStart.append((count, $0)) }
    }

    func release(failing: Bool = false) {
        let requests = pending
        pending.removeAll()
        for request in requests {
            if failing { request.resume(throwing: URLError(.notConnectedToInternet)) }
            else { request.resume() }
        }
    }
}

private struct RecordingUserContentSyncBackend: UserContentSyncBackend {
    let name = "recording-sync"
    let recorder: SyncPullRecorder
    let returnedContentMapVersion: Int
    let returnedEntitlementFingerprint: String
    let returnedLatestEventID: Int64
    let mutations: [ServerUserContentMutation]
    let pullError: Error?
    let simulatesRestoredServer: Bool
    let fullPullError: Error?
    let returnedEntitlement: AppEntitlement?
    let pullGate: InitialEntitlementPullGate?

    init(
        recorder: SyncPullRecorder,
        returnedContentMapVersion: Int,
        returnedEntitlementFingerprint: String = "fingerprint-v1",
        returnedLatestEventID: Int64 = 42,
        mutations: [ServerUserContentMutation] = [],
        pullError: Error? = nil,
        simulatesRestoredServer: Bool = false,
        fullPullError: Error? = nil,
        returnedEntitlement: AppEntitlement? = nil,
        pullGate: InitialEntitlementPullGate? = nil
    ) {
        self.recorder = recorder
        self.returnedContentMapVersion = returnedContentMapVersion
        self.returnedEntitlementFingerprint = returnedEntitlementFingerprint
        self.returnedLatestEventID = returnedLatestEventID
        self.mutations = mutations
        self.pullError = pullError
        self.simulatesRestoredServer = simulatesRestoredServer
        self.fullPullError = fullPullError
        self.returnedEntitlement = returnedEntitlement
        self.pullGate = pullGate
    }

    func preview(items: [SyncQueueItem]) throws -> UserContentSyncPreviewReport {
        UserContentSyncPreviewReport(
            pendingCount: items.count,
            backendName: name,
            sampledItemIDs: items.map(\.id)
        )
    }

    func push(batch: UserContentSyncBatch, account: SignedInAccount) async throws -> UserContentSyncPushReport {
        let records = try ServerUserContentBatch(account: account, syncQueueItems: batch.items)
        return UserContentSyncPushReport(
            attemptedCount: batch.items.count,
            completedCount: batch.items.count,
            backendName: name,
            accountUserID: account.appUserID,
            skippedReason: nil,
            sampledItemIDs: batch.items.map(\.id),
            acceptedMutationIDs: records.mutations.map(\.recordID),
            rejectedMutationIDs: [],
            rejectionReasons: [:],
            latestEventID: returnedLatestEventID,
            entitlement: nil,
            capabilityContract: nil
        )
    }

    func checkpoint(
        account: SignedInAccount,
        sinceEventID: Int64?,
        contentMapVersion: Int?,
        entitlementFingerprint: String?
    ) async throws -> ServerUserContentCheckpointResult {
        await recorder.recordCheckpoint()
        let changed = await recorder.currentCheckpointChanged()
        return ServerUserContentCheckpointResult(
            userID: account.appUserID,
            checkedAt: Date(),
            changed: changed,
            latestEventID: returnedLatestEventID,
            syncRevision: returnedLatestEventID,
            contentMapVersion: returnedContentMapVersion,
            entitlementFingerprint: returnedEntitlementFingerprint
        )
    }

    func pull(
        account: SignedInAccount,
        since: Date?,
        sinceEventID: Int64?,
        contentMapVersion: Int?,
        excludedMutationKinds: [String]
    ) async throws -> ServerUserContentPullResult {
        await recorder.recordPull(
            contentMapVersion: contentMapVersion,
            excludedMutationKinds: excludedMutationKinds,
            sinceEventID: sinceEventID
        )
        if let pullError { throw pullError }
        try await pullGate?.hold()
        if sinceEventID == nil, let fullPullError { throw fullPullError }
        return ServerUserContentPullResult(
            userID: account.appUserID,
            pulledAt: Date(),
            latestEventID: returnedLatestEventID,
            contentMapVersion: returnedContentMapVersion,
            entitlement: returnedEntitlement,
            entitlementFingerprint: returnedEntitlementFingerprint,
            mutations: simulatesRestoredServer && sinceEventID != nil ? [] : mutations
        )
    }

    func previewMerge(
        incoming: ServerUserContentPullResult,
        localCandidates: [String: UserContentMergeCandidate]
    ) throws -> UserContentMergePlan {
        UserContentMergeResolver.plan(incomingServerMutations: incoming.mutations, localCandidates: localCandidates)
    }
}

final class EntitlementAndSyncContractTests: XCTestCase {
    func testStartupPresentationWaitsForAllSignalsInEitherOrderAndReportsOnce() {
        let milestones = StartupPresentationMilestones.Milestone.allCases
        for first in milestones {
            for second in milestones where second != first {
                let third = milestones.first { $0 != first && $0 != second }!
                var gate = StartupPresentationMilestones()
                XCTAssertFalse(gate.record(first))
                XCTAssertFalse(gate.record(first), "Repeated lifecycle signals cannot complete startup early.")
                XCTAssertFalse(gate.record(second))
                XCTAssertTrue(gate.record(third))
                XCTAssertTrue(gate.hasReportedPresentation)
                for repeated in milestones { XCTAssertFalse(gate.record(repeated)) }
            }
        }
    }

    func testSavedEvidenceIdentitySeparatesEditionsAndCodeFamilies() {
        let current = SavedEvidenceIdentity.source(version: UserContentSyncCodeVersion.canonicalNYC2022, codeID: 1, codeName: "Building Code")
        let energy = SavedEvidenceIdentity.source(version: "2025 Energy Conservation Code", codeID: 1, codeName: "Energy Conservation Code")
        let historical = SavedEvidenceIdentity.source(version: UserContentSyncCodeVersion.localNYC2014, codeID: 1, codeName: "Building Code")
        XCTAssertEqual(Set([current, energy, historical]).count, 3)
        XCTAssertNotEqual(SavedEvidenceIdentity.section(version: UserContentSyncCodeVersion.localNYC2014, sectionID: 1), SavedEvidenceIdentity.section(version: UserContentSyncCodeVersion.canonicalNYC2022, sectionID: 1))
    }

    func testExactPhraseSearchAndSnippetPreparationCost() throws {
        let version = try XCTUnwrap(BundleDatabaseLocator(defaults: isolatedEntitlementDefaults()).availableCodeVersions().first {
            UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.canonicalNYC2022
        })
        let store = try AuthoredCodeStore(jsonURL: version.fileURL, codeID: version.authoredCodeID, jurisdictionID: version.jurisdictionID)
        let results = store.search(query: "stair enclosure", includeSnippets: true, resultLimit: nil)
        XCTAssertFalse(results.isEmpty)
        let regex = try NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_])stair\s+enclosure(?![\p{L}\p{N}_])"#, options: [.caseInsensitive])
        for result in results {
            let detail = try XCTUnwrap(store.sectionDetail(sectionID: result.id))
            let text = [detail.sectionNumber, detail.title, detail.officialText].joined(separator: " ")
            XCTAssertNotNil(regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)))
        }
        _ = store.search(query: "concrete", includeSnippets: false, resultLimit: nil)
        let start = Date()
        let withSnippets = store.search(query: "concrete", includeSnippets: true, resultLimit: nil)
        let eager = Date().timeIntervalSince(start)
        let lazyStart = Date()
        let withoutSnippets = store.search(query: "concrete", includeSnippets: false, resultLimit: nil)
        let lazy = Date().timeIntervalSince(lazyStart)
        XCTAssertEqual(withSnippets.map(\.id), withoutSnippets.map(\.id))
        print("PARITY_SEARCH_PROFILE matches=\(withSnippets.count) eager=\(eager) lazy=\(lazy)")
    }

    func testGlobalSearchMatchesUnfinishedLastWord() throws {
        let version = try XCTUnwrap(BundleDatabaseLocator(defaults: isolatedEntitlementDefaults()).availableCodeVersions().first {
            UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.canonicalNYC2022
        })
        let store = try AuthoredCodeStore(jsonURL: version.fileURL, codeID: version.authoredCodeID, jurisdictionID: version.jurisdictionID)
        let exact = store.search(query: "fire extinguisher", resultLimit: nil)
        XCTAssertFalse(exact.isEmpty)
        for query in ["fire extingui", "Extingui"] {
            let hits = store.search(query: query, resultLimit: nil, matchAllWords: true)
            XCTAssertTrue(Set(exact.map(\.id)).isSubset(of: Set(hits.map(\.id))))
        }
        XCTAssertTrue(store.search(query: "fire extingui").isEmpty)
    }

    func testGlobalWordSearchFindsTheZoningWindowRule() throws {
        let version = try XCTUnwrap(BundleDatabaseLocator(defaults: isolatedEntitlementDefaults())
            .availableCodeVersions().first {
                UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.canonicalNYCZoning
            })
        let store = try AuthoredCodeStore(jsonURL: version.fileURL, codeID: version.authoredCodeID,
            jurisdictionID: version.jurisdictionID)
        let query = "distance windows lot lines"
        let ranked = store.search(query: query, matchAllWords: true)
        XCTAssertEqual(ranked.first?.sectionNumber, "23-372")
        XCTAssertEqual(ranked.first?.title, "Distance between legally required windows and lot lines")
        XCTAssertFalse(store.search(query: query).contains { $0.sectionNumber == "23-372" })
        XCTAssertEqual(store.search(query: "ZR 23-372", matchAllWords: true).first?.sectionNumber, "23-372")
    }

    func testQueensAppendixFRefreshWorksFromTheBundledLibrary() throws {
        let version = try XCTUnwrap(BundleDatabaseLocator(defaults: isolatedEntitlementDefaults())
            .availableCodeVersions().first {
                UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.canonicalNYCZoning
            })
        let store = try AuthoredCodeStore(jsonURL: version.fileURL, codeID: version.authoredCodeID,
            jurisdictionID: version.jurisdictionID)
        XCTAssertEqual(store.readerTarget(sectionID: 20_021_768)?.chapter.chapterNumber, "APP-F-21768")
        let index = try XCTUnwrap(store.sectionDetail(sectionID: 20_021_424))
        let queens = try XCTUnwrap(store.sectionDetail(sectionID: 20_021_768))
        XCTAssertTrue(index.officialText.contains("Maps 1, 2, 4, 6"))
        XCTAssertTrue(queens.officialText.contains("Map 4 - (11/19/26)"))
        XCTAssertTrue(queens.officialText.contains("Map 6 - (11/19/26)"))
        XCTAssertTrue(store.search(query: "Queens Community District 6", matchAllWords: true).contains { $0.id == 20_021_768 })
        let assets = version.fileURL.deletingLastPathComponent().appendingPathComponent("assets")
        for name in [
            "zr-e371455aa677a8cd-queens-cd6-map-4.jpg",
            "zr-98e1abacda5dc521-queens-cd6-map-6.jpg",
            "zr-4b735a62cd690f0e-APPX-F_QN_CD6_Map4_MIHa4-5-7-01_0.jpg"
        ] {
            XCTAssertNotNil(UIImage(contentsOfFile: assets.appendingPathComponent(name).path), name)
        }
    }

    @MainActor
    func testNativeReportPDFPreservesQualifiedProjectFacts() throws {
        let qualification = "Only the cellar is sprinklered. The building is not fully sprinklered. Upper-floor conversion remains an assumption, not established work."
        let facts = (1...24).map { "Synthetic item \($0): \(qualification)" }.joined(separator: "\n")
            + "\nRetained ending qualification."
        let fixture: [String: Any] = [
            "id": "synthetic-facts-manifest", "immutable": true, "schemaVersion": 1,
            "generatorVersion": "synthetic-acceptance", "draftID": "synthetic-draft",
            "title": "Synthetic qualified Project facts", "reportDate": "2026-09-05T00:00:00Z",
            "project": ["id": "synthetic-project", "name": "Synthetic project", "address": "100 Synthetic Test Street", "description": qualification],
            "author": ["userID": "synthetic-user", "displayName": "Synthetic reviewer"],
            "codeEdition": "2022", "reportVersion": 1, "sourceVersions": ["draftVersion": 2],
            "createdAt": "2026-09-05T00:00:00Z", "contentHash": String(repeating: "a", count: 64),
            "disclaimers": ["Synthetic acceptance artifact; verify enacted sources."],
            "items": [["id": "facts", "kind": "projectFacts", "order": 0,
                       "sourceClassification": "project-material", "title": "Project facts",
                       "address": "100 Synthetic Test Street", "facts": facts]]
        ]
        let manifest = try JSONDecoder().decode(ProjectReportManifest.self, from: JSONSerialization.data(withJSONObject: fixture))
        XCTAssertEqual(manifest.items.first?.facts, facts)
        let url = try ProjectReportExportBuilder(manifest: manifest).build()
        let document = try XCTUnwrap(PDFDocument(url: url))
        let text = try XCTUnwrap(document.string).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertGreaterThan(document.pageCount, 1)
        XCTAssertTrue(text.contains("100 Synthetic Test Street"))
        XCTAssertTrue(text.contains(qualification))
        XCTAssertTrue(text.contains("Synthetic item 24:"))
        XCTAssertTrue(text.contains("Retained ending qualification."))
        XCTAssertTrue(text.contains("verify enacted sources."))
        XCTAssertFalse(text.contains("Included Project material"))
        let attachment = XCTAttachment(data: try Data(contentsOf: url), uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "native-qualified-project-facts.pdf"
        attachment.lifetime = .keepAlways
        add(attachment)
        let historical = try JSONDecoder().decode(ProjectReportManifestItem.self, from: Data(#"{"id":"old","kind":"paragraph","order":0,"sourceClassification":"user-authored","text":"Historical note"}"#.utf8))
        XCTAssertNil(historical.facts)
        XCTAssertEqual(historical.text, "Historical note")
    }

    @MainActor
    func testNativeReportResearchPresentationUsesSavedEditionAndCitationLabels() throws {
        let fixture: [String: Any] = [
            "id": "synthetic-handoff-manifest", "immutable": true, "schemaVersion": 2,
            "generatorVersion": "synthetic-acceptance", "draftID": "synthetic-draft",
            "title": "Synthetic Research handoff", "reportDate": "2026-09-06T00:00:00Z",
            "project": ["id": "synthetic-project", "name": "Synthetic project", "address": "No real property", "description": "Assumed 2014 applicability"],
            "author": ["userID": "synthetic-user", "displayName": "Synthetic reviewer"],
            "codeEdition": "2022 NYC Construction Codes", "reportVersion": 1, "sourceVersions": ["draftVersion": 2],
            "createdAt": "2026-09-06T00:00:00Z", "contentHash": String(repeating: "b", count: 64),
            "disclaimers": ["Synthetic acceptance artifact; verify enacted sources."],
            "items": [
                ["id": "intro", "kind": "paragraph", "order": 0, "sourceClassification": "user-authored", "text": "Research → Note → Report. Only the cellar is sprinklered."],
                ["id": "answer", "kind": "researchAnswer", "order": 1, "sourceClassification": "ai-assisted",
                 "question": "Summarize the selected 2014 ramp slope passage.",
                 "conclusion": "**Use 1:12** for an *assumed* means-of-egress ramp; verify applicability.",
                 "explanation": "The **1:7** garage exception remains conditional.",
                 "supportedPoints": [["heading": "Conditional exception", "explanation": "No more than three stories; verify below-grade levels and nonaccessible egress."]],
                 "codeEdition": "2014 NYC Construction Codes", "authorityLabel": "Conditional on Project facts",
                 "codeBasis": ["disclosure": "Only the selected 2014 evidence was reviewed."],
                 "sourceAsOf": "2026-09-06T00:00:00Z",
                 "citations": [["sectionID": "internal-section", "sourceIDs": ["internal-source"], "codePrefix": "BC", "sectionNumber": "1010.2", "title": "Slope", "codeEdition": "2014 NYC Construction Codes"]],
                 "limitations": ["Only the cellar is sprinklered; whole-building coverage is unconfirmed."],
                 "disclaimer": "AI-assisted review, not an official determination."]
            ]
        ]
        let manifest = try JSONDecoder().decode(ProjectReportManifest.self, from: JSONSerialization.data(withJSONObject: fixture))
        let url = try ProjectReportExportBuilder(manifest: manifest).build()
        let document = try XCTUnwrap(PDFDocument(url: url))
        let text = try XCTUnwrap(document.string).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for expected in ["Project default: 2022", "Included Research basis: 2014", "BC · § 1010.2 · Slope", "Conditional on Project facts", "Only the selected 2014 evidence", "Conditional exception", "No more than three stories", "Only the cellar is sprinklered", "Research → Note → Report", "Use 1:12", "assumed", "1:7"] {
            XCTAssertTrue(text.contains(expected), "Missing \(expected)")
        }
        for absent in ["**", "*assumed*", "internal-section", "internal-source"] {
            XCTAssertFalse(text.contains(absent), "Unexpected \(absent)")
        }
        XCTAssertEqual(document.pageCount, 1, "This compact Report must not create a trailing page containing only its hash.")
        let unknownCitation = try JSONDecoder().decode(ProjectReportCitation.self, from: Data("{}".utf8))
        let unidentifiedEvidence = try JSONDecoder().decode(ProjectReportEvidenceSnapshot.self, from: Data(#"{"sectionNumber":"1010.2","codeEdition":"2022"}"#.utf8))
        XCTAssertTrue(ProjectReportExportBuilder.citationLabel(unknownCitation, evidence: [unidentifiedEvidence], answerEdition: nil).contains("unavailable"))
        XCTAssertEqual(manifest.items[1].conclusion, "**Use 1:12** for an *assumed* means-of-egress ramp; verify applicability.")
        XCTAssertEqual(manifest.codeEdition, "2022 NYC Construction Codes")
        let attachment = XCTAttachment(data: try Data(contentsOf: url), uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "native-research-handoff-presentation.pdf"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPublishedHTMLStoreResolvesStableChapterIDBeforeRepeatedChapterNumber() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let chapters = root.appendingPathComponent("bundle/chapters")
        try FileManager.default.createDirectory(at: chapters, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["30000001.html", "30000002.html", "1.html"] {
            try "<html>\(name)</html>".write(to: chapters.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        for id: Int64 in [30000001, 30000002] {
            let store = PublishedHTMLContentStore(resourceURL: root, relativeRootPath: "bundle", codeSectionSlug: "1968-building-code", chapterID: id)
            XCTAssertEqual(store.chapterURL(chapterNumber: "1")?.lastPathComponent, "\(id).html")
        }
    }

    func testPublishedHTMLStoreResolvesFlat2014ChapterFilesByCodeFamily() throws {
        let resourceURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-flat-2014-html-\(UUID().uuidString)", isDirectory: true)
        let relativeRootPath = "CodeContent/authored/new-york-city/2014-construction-codes"
        let chaptersURL = resourceURL
            .appendingPathComponent(relativeRootPath, isDirectory: true)
            .appendingPathComponent("chapters", isDirectory: true)
        try FileManager.default.createDirectory(at: chaptersURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: resourceURL) }

        let expectedFiles = [
            "administrative-provisions": "ac-1.html",
            "building-code": "bc-7.html",
            "plumbing-code": "pc-7.html",
            "mechanical-code": "mc-7.html",
            "fuel-gas-code": "fgc-7.html"
        ]
        for fileName in expectedFiles.values {
            try "<html><body>\(fileName)</body></html>".write(
                to: chaptersURL.appendingPathComponent(fileName),
                atomically: true,
                encoding: .utf8
            )
        }

        for (slug, expectedFileName) in expectedFiles {
            let chapterNumber = slug == "administrative-provisions" ? "1" : "7"
            let store = PublishedHTMLContentStore(
                resourceURL: resourceURL,
                relativeRootPath: relativeRootPath,
                codeSectionSlug: slug
            )
            XCTAssertEqual(
                store.chapterURL(chapterNumber: chapterNumber)?.lastPathComponent,
                expectedFileName,
                slug
            )
        }
    }

    func testPublishedHTMLStoreFindsEachCombinedAppendixKSubchapter() throws {
        let store = PublishedHTMLContentStore(
            relativeRootPath: "CodeContent/authored/new-york-city/2022-construction-codes",
            codeSectionSlug: "building-code"
        )
        for chapter in ["K1", "K2", "K3"] {
            let url = try XCTUnwrap(store.chapterURL(chapterNumber: chapter))
            XCTAssertEqual(url.lastPathComponent, "K.html")
            XCTAssertTrue(PublishedHTMLContentStore.anchors(in: url).contains { $0.sectionNumber == chapter })
        }
        XCTAssertNil(store.chapterURL(chapterNumber: "K4"))
    }

    func testPublishedHTMLStoreKeepsNestedChapterResolutionAndDoesNotGuessUnknownFlatPrefix() throws {
        let resourceURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-html-layout-\(UUID().uuidString)", isDirectory: true)
        let relativeRootPath = "CodeContent/authored/new-york-city/2022-construction-codes"
        let baseURL = resourceURL.appendingPathComponent(relativeRootPath, isDirectory: true)
        let nestedChaptersURL = baseURL
            .appendingPathComponent("code-sections/building-code/chapters", isDirectory: true)
        let flatChaptersURL = baseURL.appendingPathComponent("chapters", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedChaptersURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: flatChaptersURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: resourceURL) }

        try "<html><body>nested</body></html>".write(
            to: nestedChaptersURL.appendingPathComponent("7.html"),
            atomically: true,
            encoding: .utf8
        )
        try "<html><body>unrelated</body></html>".write(
            to: flatChaptersURL.appendingPathComponent("mystery-7.html"),
            atomically: true,
            encoding: .utf8
        )

        let nestedStore = PublishedHTMLContentStore(
            resourceURL: resourceURL,
            relativeRootPath: relativeRootPath,
            codeSectionSlug: "building-code",
            chapterID: 42
        )
        try "<html><body>different chapter</body></html>".write(
            to: nestedChaptersURL.appendingPathComponent("42.html"),
            atomically: true,
            encoding: .utf8
        )
        XCTAssertEqual(nestedStore.chapterURL(chapterNumber: "7")?.lastPathComponent, "7.html")

        let unknownStore = PublishedHTMLContentStore(
            resourceURL: resourceURL,
            relativeRootPath: relativeRootPath,
            codeSectionSlug: "mystery-code"
        )
        XCTAssertNil(unknownStore.chapterURL(chapterNumber: "7"))
    }

    func testPublishedHTMLStoreResolvesBundled2014BuildingChapterSeven() throws {
        let version = try XCTUnwrap(
            BundleDatabaseLocator(defaults: isolatedEntitlementDefaults())
                .availableCodeVersions().first {
                UserContentSyncCodeVersion.server($0.codeVersion) ==
                    UserContentSyncCodeVersion.canonicalNYC2014
            }
        )
        let relativeRootPath = try XCTUnwrap(version.authoredHTMLBundlePath)
        let store = PublishedHTMLContentStore(
            relativeRootPath: relativeRootPath,
            codeSectionSlug: "building-code"
        )
        let chapterURL = try XCTUnwrap(store.chapterURL(chapterNumber: "7"))

        XCTAssertEqual(chapterURL.lastPathComponent, "bc-7.html")
        XCTAssertTrue(PublishedHTMLContentStore.containsInlineTables(in: chapterURL))
        XCTAssertTrue(PublishedHTMLContentStore.containsInlineImages(in: chapterURL))
    }

    @MainActor
    func testSearchCardCommentsShareRepositoryAndNotifySyncOwner() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("search-comments-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try UserDataStore(databaseURL: url)
        let defaults = isolatedEntitlementDefaults()
        LocalEntitlementService.setDebugPlan(.pro, defaults: defaults)
        let account = SignedInAccount(appUserID: "apple:search-comments", appleUserID: "search-comments",
            displayName: "Search comments", signedInAt: Date())
        let main = CodeLibraryViewModel(userContentRepository: store, preferencesDefaults: defaults,
            entitlementService: LocalEntitlementService(defaults: defaults), loadsInitialContent: true,
            loadsPersistedAccount: false, initialSignedInAccount: account, ownsAccountSync: false)
        for _ in 0..<600 where !main.isInitialContentLoaded {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(main.isInitialContentLoaded)
        let version = try XCTUnwrap(main.selectedVersion?.codeVersion)
        let project = try store.createFolder(name: "Search comments", address: "", description: "",
            colorHex: CodeFolder.defaultColorHex, folderType: .project, codeVersion: version)
        main.refreshFolders()
        let clientID = try XCTUnwrap(main.folders.first { $0.id == project }).clientID
        main.selectReaderSaveDestination(.project(clientID))
        let card = main.makeSearchReaderLibrary()
        let notification = expectation(forNotification: .permitextSavedWorkDidChange, object: card)
        _ = card.saveNote(sectionID: 101, body: "Search card comment")
        XCTAssertEqual(try store.noteBody(sectionID: 101, codeVersion: version), "Search card comment")
        XCTAssertEqual(main.noteBody(sectionID: 101), "Search card comment")
        await fulfillment(of: [notification], timeout: 2)
        _ = card.saveNote(sectionID: 101, blockID: "paragraph-2", body: "Passage comment")
        XCTAssertEqual(main.noteBody(sectionID: 101, blockID: "paragraph-2"), "Passage comment")
        XCTAssertEqual(main.selectedVersion?.codeVersion, version)
    }

    @MainActor
    func testSearchReaderDefersSavedRowsButPreservesControlsAndEvidenceOnExport() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("search-deferred-saved-\(UUID().uuidString).sqlite")
        defer { for suffix in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        let store = try UserDataStore(databaseURL: url)
        let defaults = isolatedEntitlementDefaults()
        LocalEntitlementService.setDebugPlan(.pro, defaults: defaults)
        let main = CodeLibraryViewModel(userContentRepository: store, preferencesDefaults: defaults,
            entitlementService: LocalEntitlementService(defaults: defaults),
            loadsInitialContent: true, loadsPersistedAccount: false, ownsAccountSync: false)
        for _ in 0..<600 where !main.isInitialContentLoaded {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(main.isInitialContentLoaded)
        let version = try XCTUnwrap(main.selectedVersion?.codeVersion)
        let chapter = try XCTUnwrap(main.chapters.first)
        let sections = main.sections(for: chapter)
        XCTAssertGreaterThanOrEqual(sections.count, 3)
        guard sections.count >= 3 else { return }
        let savedID = sections[0].id, noteID = sections[1].id, otherID = sections[2].id
        let folderID = try store.createFolder(name: "Existing", address: "", description: "",
            colorHex: CodeFolder.defaultColorHex, folderType: .project, codeVersion: version)
        try store.saveSection(savedID, toFolderIDs: [folderID], codeVersion: version)
        try store.toggleBookmark(sectionID: otherID, codeVersion: version)
        try store.saveNote(sectionID: noteID, codeVersion: version, body: "Existing note-only evidence")
        try store.saveNote(sectionID: savedID, blockID: "paragraph-2", codeVersion: version, body: "Existing passage note")
        let card = main.makeSearchReaderLibrary()
        XCTAssertTrue(card.bookmarks.isEmpty, "Opening a detail should not construct the Saved list.")
        XCTAssertTrue(card.isBookmarked(sectionID: savedID))
        XCTAssertTrue(card.isBookmarked(sectionID: otherID))
        XCTAssertEqual(card.noteBody(sectionID: noteID), "Existing note-only evidence")
        XCTAssertEqual(card.noteBody(sectionID: savedID, blockID: "paragraph-2"), "Existing passage note")
        XCTAssertEqual(Set(card.folderMembership[savedID] ?? []), [folderID])
        XCTAssertTrue(card.folders.contains { $0.id == folderID })
        XCTAssertTrue(card.projectBookmarksByFolderID.isEmpty)
        // Another reader removes this legacy bookmark before the card exports its deferred rows.
        try store.toggleBookmark(sectionID: otherID, codeVersion: version)
        main.reconcileExternalSavedWorkChange(from: card, scheduleAccountSync: false)
        XCTAssertFalse(card.isBookmarked(sectionID: otherID))
        XCTAssertTrue(card.bookmarks.contains { $0.id == savedID && $0.isBookmarked })
        XCTAssertTrue(card.bookmarks.contains { $0.id == noteID })
        XCTAssertTrue(main.bookmarks.contains { $0.id == savedID && $0.isBookmarked })
        XCTAssertTrue(main.bookmarks.contains { $0.id == noteID })
        XCTAssertFalse(main.isBookmarked(sectionID: otherID))
        XCTAssertEqual(main.selectedVersion?.codeVersion, version)
    }

    @MainActor
    func testIndependentReaderSessionSeparatesTransientStateAndDoesNotOwnAccountSync() {
        let mainDefaults = isolatedEntitlementDefaults()
        let readerDefaults = isolatedEntitlementDefaults()
        mainDefaults.set(AppPlan.pro.rawValue, forKey: LocalEntitlementService.planDefaultsKey)

        let main = CodeLibraryViewModel(
            continuityStore: ContinuityStore(defaults: mainDefaults),
            readerThemeStore: ReaderThemeStore(defaults: mainDefaults),
            preferencesDefaults: mainDefaults,
            entitlementService: LocalEntitlementService(defaults: mainDefaults),
            loadsInitialContent: false,
            loadsPersistedAccount: false,
            ownsAccountSync: true
        )
        let secondReader = CodeLibraryViewModel(
            continuityStore: ContinuityStore(defaults: readerDefaults),
            readerThemeStore: ReaderThemeStore(defaults: readerDefaults),
            preferencesDefaults: readerDefaults,
            entitlementService: LocalEntitlementService(defaults: readerDefaults),
            loadsInitialContent: false,
            loadsPersistedAccount: false,
            ownsAccountSync: false
        )

        main.selectedVersionFileName = "primary-version"
        main.selectedCodeSectionID = 101
        secondReader.selectedVersionFileName = "secondary-version"
        secondReader.selectedCodeSectionID = 202

        XCTAssertNotEqual(main.selectedVersionFileName, secondReader.selectedVersionFileName)
        XCTAssertNotEqual(main.selectedCodeSectionID, secondReader.selectedCodeSectionID)
        XCTAssertTrue(main.ownsAccountSyncForTesting)
        XCTAssertFalse(secondReader.ownsAccountSyncForTesting)

        var updatedTheme = ReaderTheme.default
        updatedTheme.fontSize = ReaderTheme.default.fontSize + 2
        main.updateReaderTheme(updatedTheme)
        secondReader.synchronizeIndependentReaderSession(from: main)

        XCTAssertEqual(secondReader.currentPlan, .pro)
        XCTAssertEqual(secondReader.readerTheme, updatedTheme.normalized)
        XCTAssertEqual(main.selectedVersionFileName, "primary-version")
        XCTAssertEqual(secondReader.selectedVersionFileName, "secondary-version")
    }

    func testReaderTypographyUsesSystemFontAndMigratesLegacyChoices() throws {
        XCTAssertEqual(ReaderFontChoice.allCases, [.sfPro])
        XCTAssertEqual(ReaderTheme.default.fontChoice, .sfPro)
        XCTAssertEqual(ReaderTheme.default.bodyFont, UIFont.systemFont(ofSize: 13))
        XCTAssertEqual(ReaderTheme.default.boldFont, UIFont.systemFont(ofSize: 13, weight: .semibold))
        XCTAssertTrue(ReaderTheme.default.italicFont.fontDescriptor.symbolicTraits.contains(.traitItalic))
        XCTAssertEqual(ReaderTheme.minimumFontSize, 10)
        XCTAssertEqual(ReaderTheme.maximumFontSize, 24)
        XCTAssertEqual(ReaderTheme.default.fontSize, 13)
        XCTAssertEqual(ReaderTheme.minimumLineSpacing, 0)
        XCTAssertEqual(ReaderTheme.maximumLineSpacing, 6)
        XCTAssertEqual(ReaderTheme.default.lineSpacing, 0)
        var negative = ReaderTheme.default
        negative.lineSpacing = -3
        XCTAssertEqual(negative.normalized.lineSpacing, 0)
        var undersizedTheme = ReaderTheme.default
        undersizedTheme.fontSize = 8
        XCTAssertEqual(undersizedTheme.normalized.fontSize, 10)

        let legacyChoices: [ReaderFontChoice] = [
            .sourceSerif4, .sfCompact, .sfMono, .newYork,
            .sanFrancisco, .serif, .rounded, .monospaced
        ]
        XCTAssertTrue(legacyChoices.allSatisfy { $0.normalizedChoice == .sfPro })

        let suiteName = "reader-system-font-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var legacyTheme = ReaderTheme.default
        legacyTheme.fontChoice = .sourceSerif4
        legacyTheme.fontSize = 21
        legacyTheme.lineSpacing = 2
        let store = ReaderThemeStore(defaults: defaults)
        store.save(legacyTheme)
        let restoredTheme = store.load()
        XCTAssertEqual(restoredTheme.fontChoice, .sfPro)
        XCTAssertEqual(restoredTheme.fontSize, 21)
        XCTAssertEqual(restoredTheme.lineSpacing, 2)
        XCTAssertEqual(store.load(), restoredTheme)
    }

    func testDistributionMetadataIsIPhoneOnly() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let projectSource = try String(
            contentsOf: projectRoot.appendingPathComponent("NYC CC APP.xcodeproj/project.pbxproj"),
            encoding: .utf8
        )

        XCTAssertFalse(projectSource.contains("TARGETED_DEVICE_FAMILY = \"1,2\";"))
        XCTAssertEqual(
            projectSource.components(separatedBy: "TARGETED_DEVICE_FAMILY = 1;").count - 1,
            8
        )
        XCTAssertEqual(
            projectSource.components(separatedBy: "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = NO;").count - 1,
            2
        )
        XCTAssertEqual(
            projectSource.components(separatedBy: "SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD = NO;").count - 1,
            2
        )
    }

    func testPreparedChapterHTMLInjectsOneMobileViewportBeforeLoading() throws {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-reader-viewport-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let missingViewportURL = directoryURL.appendingPathComponent("missing.html")
        try "<html><head></head><body>Chapter</body></html>".write(
            to: missingViewportURL,
            atomically: true,
            encoding: .utf8
        )
        let preparedMissing = try XCTUnwrap(
            PreparedChapterHTMLCache.preparedHTML(
                chapterURL: missingViewportURL,
                readAccessURL: directoryURL,
                colorScheme: .dark
            )
        )
        XCTAssertEqual(preparedMissing.components(separatedBy: "name=\"viewport\"").count - 1, 1)
        XCTAssertTrue(preparedMissing.contains("width=device-width, initial-scale=1.0"))
        XCTAssertFalse(preparedMissing.contains("maximum-scale=1.0"))
        XCTAssertFalse(preparedMissing.contains("user-scalable=no"))

        let existingViewportURL = directoryURL.appendingPathComponent("existing.html")
        try "<html><head><meta name='viewport' content='width=device-width'></head><body>Chapter</body></html>".write(
            to: existingViewportURL,
            atomically: true,
            encoding: .utf8
        )
        let preparedExisting = try XCTUnwrap(
            PreparedChapterHTMLCache.preparedHTML(
                chapterURL: existingViewportURL,
                readAccessURL: directoryURL,
                colorScheme: .dark
            )
        )
        XCTAssertEqual(
            preparedExisting.lowercased().components(separatedBy: "name='viewport'").count - 1,
            1
        )
        XCTAssertFalse(preparedExisting.contains("user-scalable=no"))
    }

    func testPhase2ReaderNavigationAndFilterAccessibilitySourceContract() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = { (relativePath: String) throws -> String in
            try String(
                contentsOf: projectRoot.appendingPathComponent(relativePath),
                encoding: .utf8
            )
        }
        let browse = try source("permitext/Views/BrowseView.swift")
        let htmlReader = try source("permitext/Views/ChapterHTMLReaderView.swift")
        let nativeReader = try source("permitext/Views/ChapterReaderView.swift")
        let filters = try source("permitext/Views/CodeSectionMultiFilterChips.swift")
        let research = try source("permitext/Views/ResearchView.swift")
        let webView = try source("permitext/Views/ChapterHTMLWebView.swift")

        let navigationSources = [browse, htmlReader, nativeReader].joined(separator: "\n")
        XCTAssertFalse(navigationSources.contains("disablesInteractivePopGesture"))
        XCTAssertFalse(navigationSources.contains("InteractivePopGestureDisabler"))
        XCTAssertTrue(filters.contains("minimumHitHeight: CGFloat = 44"))
        XCTAssertTrue(filters.contains("Image(systemName: \"checkmark\")"))
        XCTAssertTrue(filters.contains(".accessibilityAddTraits(isSelected ? .isSelected : [])"))
        XCTAssertTrue(research.contains("Ask a question or attach a passage from Reader."))
        XCTAssertFalse(research.localizedCaseInsensitiveContains("tap the Astroid"))
        XCTAssertTrue(webView.contains("maximumZoomScale = 5"))
        XCTAssertFalse(webView.contains("user-scalable=no"))
    }

    func testReaderBrowserPinsChapterAndAppendixHeadingsWithoutDuplicateProjectMenu() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let browseSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/BrowseView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(browseSource.contains("ReaderBrowseHeaderSelection.heading(at: boundaries)"))
        XCTAssertTrue(browseSource.contains("chapterGrid(chapterItems, kind: .chapter"))
        XCTAssertTrue(browseSource.contains("chapterGrid(appendices, kind: .appendix"))
        XCTAssertTrue(browseSource.contains("ReaderAppendixSectionHeading("))
        XCTAssertTrue(browseSource.contains(".accessibilityAddTraits(.isHeader)"))
        XCTAssertFalse(browseSource.contains("ReaderProjectMenu()"))
    }

    func testWelcomeIsIndependentOfReaderContinuityAndRespectsExternalIntents() {
        func eligible(_ sectionID: Int64?, _ invitation: String?, _ count: Int) -> Bool {
            PermitextFirstUseGate.canPresent(wasOffered: true,
                pendingDeepLinkedSectionID: sectionID, pendingInvitationToken: invitation,
                pendingResearchSelectionCount: count)
        }
        XCTAssertTrue(eligible(nil, nil, 0))
        XCTAssertFalse(eligible(101, nil, 0))
        XCTAssertFalse(eligible(nil, "invite-token", 0))
        XCTAssertFalse(eligible(nil, nil, 1))
    }

    #if DEBUG
    @MainActor
    private func upgradeLibrary(defaults: UserDefaults, id: String) -> CodeLibraryViewModel {
        LocalEntitlementService.setDebugPlan(.pro, defaults: defaults)
        return CodeLibraryViewModel(continuityStore: ContinuityStore(defaults: defaults),
            readerThemeStore: ReaderThemeStore(defaults: defaults), preferencesDefaults: defaults,
            entitlementService: LocalEntitlementService(defaults: defaults),
            loadsInitialContent: false, loadsPersistedAccount: false, persistsSignedInAccount: false,
            initialSignedInAccount: SignedInAccount(appUserID: id, appleUserID: id,
                displayName: "Test", signedInAt: Date()))
    }

    @MainActor
    func testUpgradeResumesSelectionOnceAfterDismissal() {
        let library = upgradeLibrary(defaults: isolatedEntitlementDefaults(), id: UUID().uuidString)
        library.setDebugPlan(.free)
        library.requestProjectSelection(sectionID: 42, blockID: "anchor", noteBody: "Draft")
        XCTAssertNil(library.projectSaveRequest)
        library.isProSubscriptionStorePresented = true
        library.setDebugPlan(.pro)
        library.resumeProjectAfterUpgrade()
        XCTAssertNil(library.projectSaveRequest)
        library.dismissProSubscriptionStore()
        library.resumeProjectAfterUpgrade()
        XCTAssertEqual(library.projectSaveRequest?.sectionID, 42)
        XCTAssertEqual(library.projectSaveRequest?.blockID, "anchor")
        XCTAssertEqual(library.projectSaveRequest?.noteBody, "Draft")
        library.cancelProjectSelection()
        library.resumeProjectAfterUpgrade()
        XCTAssertNil(library.projectSaveRequest)
    }

    @MainActor
    func testCancelledUpgradeDoesNotReopenCreation() {
        let library = upgradeLibrary(defaults: isolatedEntitlementDefaults(), id: UUID().uuidString)
        library.setDebugPlan(.free)
        library.requestProjectAfterUpgrade(.create)
        XCTAssertNotNil(library.entitlementPrompt)
        library.dismissProSubscriptionStore()
        library.setDebugPlan(.pro)
        library.resumeProjectAfterUpgrade()
        XCTAssertFalse(library.presentNewProject)
    }

    @MainActor
    func testRecoveryIsAccountScopedAndNewsIsVersionScoped() {
        let defaults = isolatedEntitlementDefaults()
        let first = upgradeLibrary(defaults: defaults, id: UUID().uuidString)
        XCTAssertFalse(first.shouldOfferPlanRecovery())
        first.setDebugPlan(.free)
        XCTAssertTrue(first.shouldOfferPlanRecovery())
        XCTAssertFalse(first.hasUnreadAppChanges(version: "1.0"))
        let second = upgradeLibrary(defaults: defaults, id: UUID().uuidString)
        second.setDebugPlan(.free)
        XCTAssertFalse(second.shouldOfferPlanRecovery())
        XCTAssertTrue(second.hasUnreadAppChanges(version: "1.1"))
        second.markAppChangesRead(version: "1.1")
        XCTAssertFalse(first.hasUnreadAppChanges(version: "1.1"))
        first.dismissPlanRecovery()
        XCTAssertFalse(first.shouldOfferPlanRecovery())
    }
    #endif

    private func isolatedEntitlementDefaults() -> UserDefaults {
        let suiteName = "permitext-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    private func freeService() -> LocalEntitlementService {
        LocalEntitlementService(defaults: isolatedEntitlementDefaults())
    }

    private func temporaryLegacySearchDatabase() throws -> URL {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-legacy-search-\(UUID().uuidString).sqlite")
        let connection = try SQLiteConnection(path: databaseURL.path, readOnly: false)
        try connection.execute(
            """
            CREATE TABLE chapters (
                id INTEGER PRIMARY KEY,
                chapter_number TEXT NOT NULL,
                title TEXT NOT NULL
            );
            CREATE TABLE sections (
                id INTEGER PRIMARY KEY,
                chapter_id INTEGER NOT NULL,
                section_number TEXT NOT NULL,
                title TEXT NOT NULL,
                sort_key TEXT NOT NULL,
                official_text TEXT NOT NULL
            );
            CREATE VIRTUAL TABLE fts_paragraphs USING fts5(
                paragraph_text,
                section_number,
                chapter_number
            );
            INSERT INTO chapters (id, chapter_number, title) VALUES (1, '1', 'General');
            INSERT INTO sections (id, chapter_id, section_number, title, sort_key, official_text) VALUES
                (1, 1, '101.1', 'Fire resistance', '101.1', 'fire resistance'),
                (2, 1, '101.2', 'Operator', '101.2', 'OR'),
                (3, 1, '101.3', 'Near', '101.3', 'NEAR'),
                (4, 1, '101.4', 'Punctuation', '101.4', 'foo bar');
            INSERT INTO fts_paragraphs (paragraph_text, section_number, chapter_number) VALUES
                ('fire resistance assembly', '101.1', '1'),
                ('the literal OR operator', '101.2', '1'),
                ('the literal NEAR token', '101.3', '1'),
                ('foo bar punctuation', '101.4', '1');
            """
        )
        return databaseURL
    }

    private func scalarString(_ sql: String, connection: SQLiteConnection) throws -> String {
        let statement = try connection.prepare(sql)
        defer { connection.finalize(statement) }
        XCTAssertEqual(try connection.step(statement), SQLITE_ROW)
        return connection.string(at: 0, in: statement)
    }

    private func scalarInt(_ sql: String, connection: SQLiteConnection) throws -> Int {
        let statement = try connection.prepare(sql)
        defer { connection.finalize(statement) }
        XCTAssertEqual(try connection.step(statement), SQLITE_ROW)
        return connection.int(at: 0, in: statement)
    }

    func testWritableSQLiteConnectionEnablesWALAndBusyTimeout() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-sqlite-durability-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: databaseURL.path + suffix)
            }
        }

        let connection = try SQLiteConnection(path: databaseURL.path, readOnly: false)

        XCTAssertEqual(try scalarString("PRAGMA journal_mode;", connection: connection).lowercased(), "wal")
        XCTAssertEqual(try scalarInt("PRAGMA busy_timeout;", connection: connection), 5_000)
        XCTAssertEqual(try scalarInt("PRAGMA foreign_keys;", connection: connection), 1)
    }

    func testSQLiteConnectionSerializesConcurrentStatementLifetimes() async throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-sqlite-serialized-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: databaseURL.path + suffix)
            }
        }

        let connection = try SQLiteConnection(path: databaseURL.path, readOnly: false)
        try connection.execute("CREATE TABLE concurrent_writes (value INTEGER NOT NULL);")

        try await withThrowingTaskGroup(of: Void.self) { group in
            for worker in 0..<8 {
                group.addTask {
                    for index in 0..<40 {
                        let statement = try connection.prepare(
                            "INSERT INTO concurrent_writes (value) VALUES (?);"
                        )
                        defer { connection.finalize(statement) }
                        sqlite3_bind_int64(statement, 1, Int64(worker * 40 + index))
                        _ = try connection.step(statement)
                    }
                }
            }
            try await group.waitForAll()
        }

        XCTAssertEqual(
            try scalarInt("SELECT COUNT(*) FROM concurrent_writes;", connection: connection),
            320
        )
    }

    func testLegacySQLiteFTSSearchTreatsOperatorsAndMalformedSyntaxAsLiteralText() throws {
        let databaseURL = try temporaryLegacySearchDatabase()
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let database = try CodeDatabase(databaseURL: databaseURL, locator: BundleDatabaseLocator())

        XCTAssertEqual(try database.search(query: "fire resis", matchLastPrefix: true).map(\.id), [1])
        XCTAssertEqual(try database.search(query: "fire-resistance").map(\.id), [1])
        XCTAssertEqual(try database.search(query: "OR").map(\.id), [2])
        XCTAssertEqual(try database.search(query: "NEAR(").map(\.id), [3])
        XCTAssertEqual(try database.search(query: "foo:bar").map(\.id), [4])
        XCTAssertEqual(try database.search(query: "\"fire resistance").map(\.id), [1])
        XCTAssertNoThrow(try database.search(query: "*"))
        XCTAssertNoThrow(try database.search(query: "\""))
        XCTAssertEqual(CodeDatabase.literalFTSQuery(for: "\""), "\"\"\"\"")
    }

    func testProjectEvidenceIncludesProjectOnlySectionsAndConsolidatesAnnotations() throws {
        let databaseURL = try temporaryLegacySearchDatabase()
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let database = try CodeDatabase(databaseURL: databaseURL, locator: BundleDatabaseLocator())
        let codeVersion = UserContentSyncCodeVersion.localNYC2022

        let projectOnly = try database.savedSections(
            ids: [1],
            codeVersion: codeVersion,
            bookmarkedSectionIDs: [],
            notesBySectionID: [:],
            includeProjectOnlySections: true
        )
        XCTAssertEqual(projectOnly.count, 1)
        XCTAssertFalse(try XCTUnwrap(projectOnly.first).isBookmarked)

        let baseAndAnnotation = try database.savedSections(
            ids: [1],
            codeVersion: codeVersion,
            bookmarkedSectionIDs: [1],
            notesBySectionID: [:],
            annotationEntries: [
                UserAnnotationEntry(
                    sectionID: 1,
                    blockID: "paragraph-1",
                    noteBody: "Commenting commenting",
                    tags: ["Field note"]
                )
            ],
            includeProjectOnlySections: true
        )
        let consolidated = ProjectEvidenceConsolidator.consolidated(baseAndAnnotation)
        XCTAssertEqual(baseAndAnnotation.count, 2)
        XCTAssertEqual(consolidated.count, 1)
        XCTAssertFalse(try XCTUnwrap(consolidated.first).isBlockAnnotation)
        XCTAssertEqual(consolidated.first?.noteBody, "Commenting commenting")
        XCTAssertEqual(consolidated.first?.tags, ["Field note"])

        let paragraphOnly = try database.savedSections(
            ids: [2],
            codeVersion: codeVersion,
            bookmarkedSectionIDs: [],
            notesBySectionID: [:],
            annotationEntries: [
                UserAnnotationEntry(sectionID: 2, blockID: "paragraph-2", noteBody: "Paragraph note")
            ],
            includeProjectOnlySections: true
        )
        let consolidatedParagraph = ProjectEvidenceConsolidator.consolidated(paragraphOnly)
        XCTAssertEqual(paragraphOnly.count, 1)
        XCTAssertEqual(consolidatedParagraph.count, 1)
        XCTAssertTrue(try XCTUnwrap(consolidatedParagraph.first).isBlockAnnotation)
    }

    func testSavedEvidenceSuppressesPreviewThatRepeatsItsTitle() {
        let repeated = BookmarkedSection(
            id: 1,
            codeVersion: UserContentSyncCodeVersion.localNYC2022,
            chapterNumber: "1",
            chapterTitle: "Fuel Gas",
            sectionNumber: "1.1",
            title: "Underground inspection and/or testing of installed piping.",
            previewText: "underground inspection and/or testing of installed piping"
        )
        XCTAssertEqual(repeated.nonRepeatingPreviewText, "")

        let distinct = BookmarkedSection(
            id: 2,
            codeVersion: UserContentSyncCodeVersion.localNYC2022,
            chapterNumber: "1",
            chapterTitle: "Fuel Gas",
            sectionNumber: "1.2",
            title: "Required inspection.",
            previewText: "The inspection must occur before backfill."
        )
        XCTAssertEqual(distinct.nonRepeatingPreviewText, "The inspection must occur before backfill.")
    }

    func testSavedEvidenceExcerptMatchesWebHierarchyWithoutRepeatingHeading() {
        let officialText = "101.1 Title. This code shall be known and may be cited as the New York City Building Code."
        XCTAssertEqual(
            officialText.evidenceExcerpt(sectionNumber: "101.1", title: "101.1 Title."),
            "This code shall be known and may be cited as the New York City Building Code."
        )

        let annotation = BookmarkedSection(
            id: 1,
            annotationBlockID: "paragraph-1",
            annotationLabel: "Paragraph annotation",
            codeVersion: UserContentSyncCodeVersion.localNYC2022,
            chapterNumber: "1",
            chapterTitle: "Building Code",
            sectionNumber: "101.1",
            title: "101.1 Title.",
            previewText: "This code shall be known and may be cited as the New York City Building Code."
        )
        XCTAssertEqual(annotation.evidenceDisplayTitle, "Title.")
        XCTAssertFalse(annotation.evidenceDisplayTitle.localizedCaseInsensitiveContains("paragraph"))
    }

    func testBundledProjectEvidenceMatchesSevenWebEvidenceRowsAndCodeGroups() throws {
        let versions = BundleDatabaseLocator().availableCodeVersions()
        let constructionVersion = try XCTUnwrap(versions.first {
            UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.canonicalNYC2022
        })
        let enactedVersion = try XCTUnwrap(versions.first {
            UserContentSyncCodeVersion.server($0.codeVersion) ==
                UserContentSyncCodeVersion.canonicalNYCEnactedAdministrative
        })
        let constructionStore = try AuthoredCodeStore(
            jsonURL: constructionVersion.fileURL,
            codeID: try XCTUnwrap(constructionVersion.authoredCodeID),
            jurisdictionID: try XCTUnwrap(constructionVersion.jurisdictionID)
        )
        let enactedStore = try AuthoredCodeStore(
            jsonURL: enactedVersion.fileURL,
            codeID: try XCTUnwrap(enactedVersion.authoredCodeID),
            jurisdictionID: try XCTUnwrap(enactedVersion.jurisdictionID)
        )

        let constructionSections = constructionStore.codeSections()
        let buildingID = try XCTUnwrap(constructionSections.first { $0.name == "BUILDING CODE" }?.id)
        let generalAdminID = try XCTUnwrap(
            constructionSections.first { $0.name.contains("GENERAL ADMINISTRATIVE") }?.id
        )
        let mechanicalID = try XCTUnwrap(constructionSections.first { $0.name == "MECHANICAL CODE" }?.id)
        let building1062 = try XCTUnwrap(
            constructionStore.sectionSummary(sectionNumber: "106.2", codeSectionID: buildingID)
        )
        let building1063 = try XCTUnwrap(
            constructionStore.sectionSummary(sectionNumber: "106.3", codeSectionID: buildingID)
        )
        let administrative284061 = try XCTUnwrap(
            constructionStore.sectionSummary(sectionNumber: "28-406.1", codeSectionID: generalAdminID)
        )
        let mechanical11 = try XCTUnwrap(
            constructionStore.sectionSummary(sectionNumber: "1.1.", codeSectionID: mechanicalID)
                ?? constructionStore.sectionSummary(sectionNumber: "1.1", codeSectionID: mechanicalID)
        )

        let constructionRows = constructionStore.savedSections(
            ids: [building1062.id, building1063.id, administrative284061.id, mechanical11.id],
            codeVersion: UserContentSyncCodeVersion.localNYC2022,
            bookmarkedSectionIDs: [building1062.id, administrative284061.id],
            notesBySectionID: [:],
            annotationEntries: [
                UserAnnotationEntry(
                    sectionID: building1062.id,
                    blockID: "paragraph-106.2",
                    noteBody: "Commenting commenting"
                ),
                UserAnnotationEntry(sectionID: mechanical11.id, blockID: "paragraph-1.1")
            ],
            includeProjectOnlySections: true
        )

        let enactedSections = enactedStore.codeSections()
        let historicalID = try XCTUnwrap(enactedSections.first { $0.name.contains("1968 BUILDING") }?.id)
        let title28ID = try XCTUnwrap(enactedSections.first { $0.name.contains("TITLE 28") }?.id)
        XCTAssertEqual(historicalID, 4)
        XCTAssertEqual(title28ID, 6)
        let historical27867ID: Int64 = 31_001_660
        let current284061ID: Int64 = 31_003_026
        XCTAssertTrue(enactedStore.sections(chapterID: 30_000_072).contains { $0.id == historical27867ID })
        XCTAssertTrue(enactedStore.sections(chapterID: 30_000_085).contains { $0.id == current284061ID })
        let enactedRows = enactedStore.savedSections(
            ids: [historical27867ID, current284061ID],
            codeVersion: UserContentSyncCodeVersion.localNYCEnactedAdministrative,
            bookmarkedSectionIDs: [],
            notesBySectionID: [:],
            includeProjectOnlySections: true
        )

        let projectRows = constructionRows + enactedRows
        XCTAssertEqual(projectRows.count, 7)
        XCTAssertEqual(projectRows.filter(\.isBlockAnnotation).count, 2)
        XCTAssertTrue(projectRows.contains {
            $0.sectionNumber == "106.2" && $0.annotationBlockID == "paragraph-106.2"
        })

        let consolidated = ProjectEvidenceConsolidator.consolidated(projectRows)
        let groups = ProjectEvidenceOrganizer.codeGroups(consolidated)
        XCTAssertEqual(consolidated.count, 6)
        XCTAssertEqual(groups.flatMap(\.items).count, 6)
        XCTAssertEqual(
            groups.map(\.displayTitle),
            [
                "Building Code",
                "General Administrative Code (2022 Edition)",
                "Mechanical Code",
                "1968 Building Code (Historical)",
                "Administrative Code Title 28 — Current Consolidation"
            ]
        )
        XCTAssertEqual(groups.first?.items.map(\.sectionNumber), ["106.2", "106.3"])
        XCTAssertEqual(groups.first?.items.map(\.isBlockAnnotation), [false, false])
        XCTAssertEqual(groups.first?.items.first?.noteBody, "Commenting commenting")
        let alphabetized = ProjectEvidenceOrganizer.codeGroups(consolidated, alphabetizeCodeBooks: true)
        XCTAssertEqual(alphabetized.map(\.displayTitle),
                       groups.map(\.displayTitle).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        XCTAssertEqual(alphabetized.first { $0.displayTitle == "Building Code" }?.items.map(\.sectionNumber),
                       ["106.2", "106.3"])
    }

    func testLegacyAuthoredMonolithIsNotShippedInAppResources() {
        XCTAssertNil(
            Bundle.main.url(forResource: "nyc_code_authored", withExtension: "json")
        )
    }

    @MainActor
    func testDeepLinksResolveTheirCodeVersionFromBundledSectionMetadata() throws {
        let versions = BundleDatabaseLocator(defaults: isolatedEntitlementDefaults())
            .availableCodeVersions()
        let construction = try XCTUnwrap(versions.first {
            UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.canonicalNYC2022
        })
        let zoning = try XCTUnwrap(versions.first {
            UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.canonicalNYCZoning
        })

        XCTAssertEqual(
            CodeLibraryViewModel.codeVersion(containingDeepLinkedSectionID: 1, in: versions)?.fileName,
            construction.fileName
        )
        XCTAssertEqual(
            CodeLibraryViewModel.codeVersion(containingDeepLinkedSectionID: 20_018_455, in: versions)?.fileName,
            zoning.fileName
        )
    }

    func testBundledWebViewNavigationPolicyAllowsOnlyLocalReaderPaths() {
        let root = URL(fileURLWithPath: "/tmp/permitext-reader", isDirectory: true)

        XCTAssertTrue(
            BundledWebViewNavigationPolicy.allowsTopLevelNavigation(
                to: root.appendingPathComponent("chapters/1.html"),
                under: root
            )
        )
        XCTAssertTrue(
            BundledWebViewNavigationPolicy.allowsTopLevelNavigation(
                to: root.appendingPathComponent("assets/figure.png"),
                under: root
            )
        )
        XCTAssertTrue(
            BundledWebViewNavigationPolicy.allowsTopLevelNavigation(
                to: URL(string: "about:blank"),
                under: root
            )
        )
        XCTAssertFalse(
            BundledWebViewNavigationPolicy.allowsTopLevelNavigation(
                to: URL(string: "https://example.com/reader"),
                under: root
            )
        )
        XCTAssertFalse(
            BundledWebViewNavigationPolicy.allowsTopLevelNavigation(
                to: URL(fileURLWithPath: "/tmp/unrelated.html"),
                under: root
            )
        )
        XCTAssertFalse(
            BundledWebViewNavigationPolicy.allowsNavigation(
                to: URL(string: "https://example.com/embedded"),
                under: root,
                isMainFrame: false
            )
        )
        XCTAssertFalse(
            BundledWebViewNavigationPolicy.allowsNavigation(
                to: root.appendingPathComponent("chapters/embedded.html"),
                under: root,
                isMainFrame: nil
            )
        )
        XCTAssertEqual(
            BundledWebViewNavigationPolicy.externalURLForUserActivatedNavigation(
                to: URL(string: "https://zr.planning.nyc.gov/article-i/chapter-1"),
                isUserActivated: true,
                isMainFrame: nil
            )?.scheme,
            "https"
        )
        XCTAssertNil(
            BundledWebViewNavigationPolicy.externalURLForUserActivatedNavigation(
                to: URL(string: "javascript:alert(1)"),
                isUserActivated: true,
                isMainFrame: true
            )
        )
        XCTAssertNil(
            BundledWebViewNavigationPolicy.externalURLForUserActivatedNavigation(
                to: URL(string: "https://example.com/iframe"),
                isUserActivated: true,
                isMainFrame: false
            )
        )
    }

    @MainActor
    func testHTMLScrollCheckpointsCoalesceAndFlushToTheOriginalChapter() async throws {
        let checkpoint = ChapterHTMLScrollCheckpoint()
        var first: [CGFloat] = []
        var second: [CGFloat] = []
        let periodicSave = expectation(description: "latest position during a continuous scroll")
        for pixel in 1...120 {
            checkpoint.record(CGFloat(pixel)) { value in
                first.append(value)
                periodicSave.fulfill()
            }
        }
        XCTAssertTrue(first.isEmpty)
        await fulfillment(of: [periodicSave], timeout: 3)
        XCTAssertEqual(first, [120])

        checkpoint.record(135.5) { first.append($0) }
        checkpoint.finishDocument()
        XCTAssertEqual(first, [120, 135.5])
        checkpoint.record(135.5) { second.append($0) }
        checkpoint.flush()
        checkpoint.record(135.5) { second.append($0) }
        checkpoint.flush()
        // Leaving before a confirmed jump settles must restore its anchor.
        var storedPixel: CGFloat? = 135.5
        var storedAnchor: String?
        checkpoint.record(160) { second.append($0) }
        checkpoint.acceptJump {
            storedAnchor = "402.1"
            storedPixel = nil
        }
        checkpoint.flush()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(first, [120, 135.5])
        XCTAssertEqual(second, [135.5])
        XCTAssertEqual(storedAnchor, "402.1")
        XCTAssertNil(storedPixel)
        // An observed arrival can equal the last value saved before the jump.
        checkpoint.record(135.5) { storedPixel = $0 }
        checkpoint.flush()
        XCTAssertEqual(storedPixel, 135.5)
    }

    func testChapterHTMLLoadRecoveryPolicyRetriesFailuresButNotCancellation() {
        XCTAssertTrue(
            ChapterHTMLLoadRecoveryPolicy.shouldRetry(
                error: NSError(domain: "permitext.reader.test", code: 1),
                attempt: 0
            )
        )
        XCTAssertFalse(
            ChapterHTMLLoadRecoveryPolicy.shouldRetry(
                error: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled),
                attempt: 0
            )
        )
        XCTAssertFalse(
            ChapterHTMLLoadRecoveryPolicy.shouldRetry(
                error: NSError(domain: "permitext.reader.test", code: 1),
                attempt: ChapterHTMLLoadRecoveryPolicy.maximumAutomaticAttempts
            )
        )
    }

    func testSyncConflictErrorsRecognizeProductionCodesAndLegacyMessages() {
        let serverNewer = BackendUserContentRejection(
            code: "SERVER_NEWER",
            message: "A newer version of this item is already on the server. Review it before retrying."
        )
        let equalTimestamp = BackendUserContentRejection(
            code: "EQUAL_TIMESTAMP_CONFLICT",
            message: "This item changed in two places at the same time. Review the sync conflict before retrying."
        )

        XCTAssertEqual(
            UserContentSyncConflictError.message(
                from: UserContentSyncConflictError.persistedDescription(for: serverNewer)
            ),
            serverNewer.message
        )
        XCTAssertEqual(
            UserContentSyncConflictError.message(
                from: UserContentSyncConflictError.persistedDescription(for: equalTimestamp)
            ),
            equalTimestamp.message
        )
        XCTAssertNotNil(UserContentSyncConflictError.message(from: serverNewer.message))
        XCTAssertNotNil(UserContentSyncConflictError.message(from: equalTimestamp.message))
        XCTAssertNotNil(UserContentSyncConflictError.message(from: "Server has newer data for this record."))
        XCTAssertNil(
            UserContentSyncConflictError.message(
                from: "[PRO_REQUIRED_PROJECTS] Projects require Pro."
            )
        )
        XCTAssertTrue(UserContentSyncConflictError.shouldAutomaticallyUseServerCopy(serverNewer))
        XCTAssertTrue(UserContentSyncConflictError.shouldAutomaticallyUseServerCopy(equalTimestamp))
        XCTAssertFalse(
            UserContentSyncConflictError.shouldAutomaticallyUseServerCopy(
                BackendUserContentRejection(
                    code: "PRO_REQUIRED_PROJECTS",
                    message: "Projects require Pro."
                )
            )
        )
    }

    func testSyncConflictPresentationIdentifiesEverySupportedRecordKind() {
        let expected: [(ServerUserContentEntityKind, String, String)] = [
            (.savedItem, "Saved section", "bookmark"),
            (.annotation, "Annotation", "note.text"),
            (.project, "Project", "folder"),
            (.projectSection, "Project evidence", "folder.badge.plus"),
            (.workboard, "Workboard", "rectangle.3.group"),
            (.continuity, "Reading position", "clock.arrow.circlepath"),
            (.codeVersionClear, "Cleared saved data", "trash.slash")
        ]

        for (kind, title, systemImage) in expected {
            let conflict = UserContentSyncConflict(
                recordID: "record-with-a-very-long-identifier-1234567890",
                entityKind: kind,
                message: "Changed in two places."
            )
            XCTAssertEqual(conflict.displayTitle, title)
            XCTAssertEqual(conflict.systemImage, systemImage)
            XCTAssertEqual(conflict.recordReference, "…ifier-1234567890")
        }

        let shortReference = UserContentSyncConflict(
            recordID: "short-record",
            entityKind: .savedItem,
            message: "Server copy is newer."
        )
        XCTAssertEqual(shortReference.recordReference, "short-record")
    }

    func testStoreKitTransactionPolicyTracksInactiveOwnedProducts() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        XCTAssertTrue(StoreKitTransactionPolicy.isKnownProductID(StoreKitProductID.proMonthly))
        XCTAssertTrue(StoreKitTransactionPolicy.isKnownProductID(StoreKitProductID.researchMonthly))
        XCTAssertFalse(StoreKitTransactionPolicy.isKnownProductID("unrelated.product"))

        XCTAssertTrue(
            StoreKitTransactionPolicy.isActive(
                productID: StoreKitProductID.proMonthly,
                expectedProductID: StoreKitProductID.proMonthly,
                revocationDate: nil,
                expirationDate: now.addingTimeInterval(60),
                now: now
            )
        )
        XCTAssertFalse(
            StoreKitTransactionPolicy.isActive(
                productID: StoreKitProductID.proMonthly,
                expectedProductID: StoreKitProductID.proMonthly,
                revocationDate: now,
                expirationDate: nil,
                now: now
            )
        )
        XCTAssertTrue(
            StoreKitTransactionPolicy.shouldFinishInactiveTransaction(
                productID: StoreKitProductID.proMonthly,
                revocationDate: nil,
                expirationDate: now,
                now: now
            )
        )
        XCTAssertTrue(
            StoreKitTransactionPolicy.shouldFinishInactiveTransaction(
                productID: StoreKitProductID.researchMonthly,
                revocationDate: now,
                expirationDate: nil,
                now: now
            )
        )
        XCTAssertFalse(
            StoreKitTransactionPolicy.shouldFinishInactiveTransaction(
                productID: StoreKitProductID.proMonthly,
                revocationDate: nil,
                expirationDate: nil,
                now: now
            )
        )
        XCTAssertFalse(
            StoreKitTransactionPolicy.shouldFinishInactiveTransaction(
                productID: StoreKitProductID.proMonthly,
                revocationDate: nil,
                expirationDate: now.addingTimeInterval(60),
                now: now
            )
        )
        XCTAssertFalse(
            StoreKitTransactionPolicy.shouldFinishInactiveTransaction(
                productID: "unrelated.product",
                revocationDate: now,
                expirationDate: now,
                now: now
            )
        )
        XCTAssertFalse(
            StoreKitTransactionPolicy.isActive(
                productID: StoreKitProductID.researchMonthly,
                expectedProductID: StoreKitProductID.researchMonthly,
                revocationDate: nil,
                expirationDate: now,
                now: now
            )
        )
        XCTAssertEqual(
            StoreKitTransactionPolicy.resolvedPlan(snapshotPlan: .free, verifiedPurchaseIsActive: true),
            .pro
        )
        XCTAssertEqual(
            StoreKitTransactionPolicy.resolvedPlan(snapshotPlan: .free, verifiedPurchaseIsActive: false),
            .free
        )
    }

    func testStoreKitTransactionFinishBarrierCoalescesOnlyConcurrentCleanup() async {
        let barrier = StoreKitTransactionFinishBarrier()
        let probe = StoreKitFinishBarrierProbe()
        let transactionID: UInt64 = 42

        let first = await barrier.finishingTask(transactionID: transactionID) {
            await probe.holdOperation()
        }
        let second = await barrier.finishingTask(transactionID: transactionID) {
            await probe.holdOperation()
        }
        XCTAssertEqual(first, second)

        await probe.releaseOperations()
        await second.value
        let coalescedStarts = await probe.operationStartCount
        XCTAssertEqual(coalescedStarts, 1)

        await barrier.finishOnce(transactionID: transactionID) {
            await probe.holdOperation()
        }
        let subsequentStarts = await probe.operationStartCount
        XCTAssertEqual(subsequentStarts, 2)
    }

    func testStoreKitTransactionDrainPolicyUsesBoundedBackoff() {
        XCTAssertEqual(StoreKitTransactionDrainPolicy.maximumPasses, 3)
        XCTAssertGreaterThan(StoreKitTransactionDrainPolicy.initialSettlingDelayNanoseconds, 0)
        XCTAssertEqual(
            StoreKitTransactionDrainPolicy.settlingDelayNanoseconds(afterCompletedPass: 1),
            StoreKitTransactionDrainPolicy.initialSettlingDelayNanoseconds
        )
        XCTAssertEqual(
            StoreKitTransactionDrainPolicy.settlingDelayNanoseconds(afterCompletedPass: 2),
            StoreKitTransactionDrainPolicy.initialSettlingDelayNanoseconds * 2
        )
        XCTAssertEqual(
            StoreKitTransactionDrainPolicy.settlingDelayNanoseconds(afterCompletedPass: 3),
            StoreKitTransactionDrainPolicy.initialSettlingDelayNanoseconds * 4
        )
        XCTAssertEqual(
            StoreKitTransactionDrainPolicy.settlingDelayNanoseconds(afterCompletedPass: 4),
            StoreKitTransactionDrainPolicy.initialSettlingDelayNanoseconds * 4
        )
        XCTAssertEqual(
            StoreKitSubscriptionServiceError.inactiveTransactionQueueDidNotSettle.localizedDescription,
            "The App Store is still clearing an expired subscription. No charge was made. Wait a moment, then select Subscribe again."
        )
    }

    func testStoreKitAccountBindingPolicyRequiresAccountSpecificAuthorization() {
        XCTAssertEqual(
            StoreKitAccountBindingPolicy.decision(
                snapshotPlan: .free,
                transactionEnvironment: "sandbox",
                hasSignedTransactionInfo: true,
                signedInUserID: "user-a",
                boundTestUserID: "user-a",
                allowsNewTestBinding: true
            ),
            .inactive
        )
        XCTAssertEqual(
            StoreKitAccountBindingPolicy.decision(
                snapshotPlan: .pro,
                transactionEnvironment: "sandbox",
                hasSignedTransactionInfo: true,
                signedInUserID: nil,
                boundTestUserID: nil,
                allowsNewTestBinding: true
            ),
            .signInRequired
        )
        XCTAssertEqual(
            StoreKitAccountBindingPolicy.decision(
                snapshotPlan: .pro,
                transactionEnvironment: "sandbox",
                hasSignedTransactionInfo: true,
                signedInUserID: "user-a",
                boundTestUserID: nil,
                allowsNewTestBinding: true
            ),
            .bindLocalTest
        )
        XCTAssertEqual(
            StoreKitAccountBindingPolicy.decision(
                snapshotPlan: .pro,
                transactionEnvironment: "xcode",
                hasSignedTransactionInfo: true,
                signedInUserID: "user-a",
                boundTestUserID: nil,
                allowsNewTestBinding: false
            ),
            .explicitRestoreRequired
        )
        XCTAssertEqual(
            StoreKitAccountBindingPolicy.decision(
                snapshotPlan: .pro,
                transactionEnvironment: "sandbox",
                hasSignedTransactionInfo: true,
                signedInUserID: "user-a",
                boundTestUserID: "user-a",
                allowsNewTestBinding: false
            ),
            .authorizedLocalTest
        )
        XCTAssertEqual(
            StoreKitAccountBindingPolicy.decision(
                snapshotPlan: .pro,
                transactionEnvironment: "sandbox",
                hasSignedTransactionInfo: true,
                signedInUserID: "user-b",
                boundTestUserID: "user-a",
                allowsNewTestBinding: true
            ),
            .ownedByAnotherAccount
        )
        XCTAssertEqual(
            StoreKitAccountBindingPolicy.decision(
                snapshotPlan: .pro,
                transactionEnvironment: "production",
                hasSignedTransactionInfo: true,
                signedInUserID: "user-a",
                boundTestUserID: nil,
                allowsNewTestBinding: false
            ),
            .requiresBackendVerification
        )
        XCTAssertEqual(
            StoreKitAccountBindingPolicy.decision(
                snapshotPlan: .pro,
                transactionEnvironment: "sandbox",
                hasSignedTransactionInfo: true,
                signedInUserID: "user-a",
                boundTestUserID: "user-a",
                allowsNewTestBinding: false,
                allowsSandboxBackendVerification: true
            ),
            .requiresBackendVerification
        )
        XCTAssertEqual(
            StoreKitAccountBindingPolicy.decision(
                snapshotPlan: .pro,
                transactionEnvironment: "sandbox",
                hasSignedTransactionInfo: false,
                signedInUserID: "user-a",
                boundTestUserID: nil,
                allowsNewTestBinding: true,
                allowsSandboxBackendVerification: true
            ),
            .missingTransactionEvidence
        )
        XCTAssertEqual(
            StoreKitAccountBindingPolicy.decision(
                snapshotPlan: .pro,
                transactionEnvironment: nil,
                hasSignedTransactionInfo: false,
                signedInUserID: "user-a",
                boundTestUserID: nil,
                allowsNewTestBinding: false
            ),
            .missingTransactionEvidence
        )
    }

    func testScopedSandboxOwnership() {
        let tokenA = UUID(), tokenB = UUID()
        let first = VerifiedProTransaction(jws: "first", environment: "Sandbox", originalID: 11, accountToken: tokenA)
        let renewal = VerifiedProTransaction(jws: "renewal", environment: "sandbox", originalID: 11, accountToken: tokenA)
        let second = VerifiedProTransaction(jws: "second", environment: "Sandbox", originalID: 22, accountToken: tokenB)
        let legacy = VerifiedProTransaction(jws: "legacy", environment: "Sandbox", originalID: 33, accountToken: nil)
        let production = VerifiedProTransaction(jws: "live", environment: "Production", originalID: 11, accountToken: tokenA)
        let xcode = VerifiedProTransaction(jws: "xcode", environment: "Xcode", originalID: 11, accountToken: tokenA)
        var owners: [String: String] = [:]
        func decision(_ transaction: VerifiedProTransaction, user: String, token: UUID?,
                      prior: String? = "A", explicit: Bool = true, staging: Bool = false) -> StoreKitAccountBindingDecision {
            StoreKitAccountBindingPolicy.decision(
                snapshotPlan: .pro, transactionEnvironment: transaction.environment,
                hasSignedTransactionInfo: !transaction.jws.isEmpty, signedInUserID: user,
                boundTestUserID: prior, allowsNewTestBinding: explicit,
                allowsSandboxBackendVerification: staging, verifiedPro: transaction,
                storedOwner: transaction.testOwnerKey.flatMap { owners[$0] }, accountTokenForUser: token)
        }
        XCTAssertEqual(first.testOwnerKey, renewal.testOwnerKey)
        XCTAssertNotEqual(first.testOwnerKey, second.testOwnerKey)
        XCTAssertNotEqual(first.testOwnerKey, xcode.testOwnerKey)
        XCTAssertNil(production.testOwnerKey)
        XCTAssertEqual(decision(first, user: "A", token: nil, prior: nil, explicit: false), .explicitRestoreRequired)
        XCTAssertEqual(decision(first, user: "A", token: tokenA, prior: nil), .bindLocalTest)
        XCTAssertEqual(decision(first, user: "B", token: tokenB, prior: nil), .ownedByAnotherAccount)
        XCTAssertEqual(decision(first, user: "A", token: tokenA), .bindLocalTest)
        owners[first.testOwnerKey!] = "A"
        XCTAssertEqual(decision(renewal, user: "A", token: tokenA, explicit: false), .authorizedLocalTest)
        XCTAssertEqual(decision(renewal, user: "B", token: tokenB), .ownedByAnotherAccount)
        XCTAssertEqual(decision(second, user: "B", token: tokenB), .bindLocalTest)
        owners[second.testOwnerKey!] = "B"
        XCTAssertEqual(decision(second, user: "B", token: tokenB), .authorizedLocalTest)
        XCTAssertEqual(decision(second, user: "A", token: tokenA), .ownedByAnotherAccount)
        XCTAssertEqual(decision(legacy, user: "B", token: tokenB), .ownedByAnotherAccount)
        XCTAssertEqual(decision(legacy, user: "A", token: nil), .bindLocalTest)
        XCTAssertEqual(decision(legacy, user: "B", token: nil, prior: nil, explicit: false), .explicitRestoreRequired)
        XCTAssertEqual(decision(first, user: "B", token: tokenB, staging: true), .requiresBackendVerification)
        XCTAssertEqual(decision(production, user: "B", token: tokenB), .requiresBackendVerification)
    }

    func testStoreKitBackendVerificationContinuityPreservesOnlyLinkedTestAccess() {
        XCTAssertTrue(
            StoreKitBackendVerificationContinuityPolicy.preservesAuthorizedTestState(
                snapshotPlan: .pro,
                transactionEnvironment: "sandbox",
                hasActiveBackendProEntitlement: true,
                backendEntitlementSource: .appleSubscription
            )
        )
        XCTAssertTrue(
            StoreKitBackendVerificationContinuityPolicy.preservesAuthorizedTestState(
                snapshotPlan: .pro,
                transactionEnvironment: "xcode",
                hasActiveBackendProEntitlement: true,
                backendEntitlementSource: .subscription
            )
        )
        XCTAssertFalse(
            StoreKitBackendVerificationContinuityPolicy.preservesAuthorizedTestState(
                snapshotPlan: .pro,
                transactionEnvironment: "sandbox",
                hasActiveBackendProEntitlement: false,
                backendEntitlementSource: .appleSubscription
            )
        )
        XCTAssertFalse(
            StoreKitBackendVerificationContinuityPolicy.preservesAuthorizedTestState(
                snapshotPlan: .pro,
                transactionEnvironment: "sandbox",
                hasActiveBackendProEntitlement: true,
                backendEntitlementSource: .webSubscription
            )
        )
        XCTAssertFalse(
            StoreKitBackendVerificationContinuityPolicy.preservesAuthorizedTestState(
                snapshotPlan: .pro,
                transactionEnvironment: "production",
                hasActiveBackendProEntitlement: true,
                backendEntitlementSource: .appleSubscription
            )
        )
        XCTAssertFalse(
            StoreKitBackendVerificationContinuityPolicy.preservesAuthorizedTestState(
                snapshotPlan: .free,
                transactionEnvironment: "sandbox",
                hasActiveBackendProEntitlement: true,
                backendEntitlementSource: .appleSubscription
            )
        )
    }

    func testSignedInAccountPersistenceRemovesLegacySessionToken() {
        let account = SignedInAccount(
            appUserID: "apple:persistence-test",
            authProvider: .apple,
            authProviderUserID: "persistence-test",
            appleUserID: "persistence-test",
            email: "owner@example.com",
            publicUsername: "permitext-test",
            displayName: "Persistence Test",
            signedInAt: Date(timeIntervalSince1970: 100),
            migrationState: .localDataAttached,
            backendSessionToken: "sensitive-session-token"
        )
        let sanitized = SignedInAccountPersistence.removingBackendSessionToken(from: account)

        XCTAssertNil(sanitized.backendSessionToken)
        XCTAssertEqual(sanitized.appUserID, account.appUserID)
        XCTAssertEqual(sanitized.email, account.email)
        XCTAssertEqual(sanitized.migrationState, account.migrationState)
    }

    func testCanonicalBackendMigrationPreservesExplicitDebugOverrides() {
        for oldDefault in ["https://permitext-sync.vercel.app", " https://permitext-sync.vercel.app/ "] {
            XCTAssertEqual(PermitextBackendConfiguration.resolvedAPIBaseURLString(
                defaultsBaseURL: oldDefault,
                bundleBaseURL: "https://per.codes",
                allowsDebugOverride: true
            ), "https://per.codes")
        }
        for explicit in ["http://localhost:8787", "https://permitext-apple-sandbox.vercel.app", "https://custom.example.test"] {
            XCTAssertEqual(PermitextBackendConfiguration.resolvedAPIBaseURLString(
                defaultsBaseURL: explicit,
                bundleBaseURL: "https://per.codes",
                allowsDebugOverride: true
            ), explicit)
        }
        XCTAssertEqual(PermitextBackendConfiguration.resolvedAPIBaseURLString(
            defaultsBaseURL: "https://permitext-sync.vercel.app",
            bundleBaseURL: "https://per.codes",
            allowsDebugOverride: false
        ), "https://per.codes")
    }

    func testReleaseBackendURLPolicyFailsClosed() {
        XCTAssertEqual(
            PermitextBackendConfiguration.resolvedAPIBaseURLString(
                defaultsBaseURL: "https://permitext-sync.vercel.app",
                bundleBaseURL: "https://permitext-apple-sandbox.vercel.app",
                allowsDebugOverride: false
            ),
            "https://permitext-apple-sandbox.vercel.app"
        )
        XCTAssertEqual(
            PermitextBackendConfiguration.resolvedAPIBaseURLString(
                defaultsBaseURL: "https://permitext-sync.vercel.app",
                bundleBaseURL: "https://permitext-apple-sandbox.vercel.app",
                allowsDebugOverride: true
            ),
            "https://permitext-sync.vercel.app"
        )
        XCTAssertTrue(
            PermitextBackendConfiguration.allowsAppleSandboxBackendVerification(
                apiBaseURLString: "https://permitext-apple-sandbox.vercel.app"
            )
        )
        XCTAssertFalse(
            PermitextBackendConfiguration.allowsAppleSandboxBackendVerification(
                apiBaseURLString: "https://permitext-sync.vercel.app"
            )
        )
        XCTAssertFalse(
            PermitextBackendConfiguration.allowsAppleSandboxBackendVerification(
                apiBaseURLString: "https://permitext-apple-sandbox.vercel.app.evil.example"
            )
        )
        XCTAssertFalse(
            PermitextBackendConfiguration.allowsAppleSandboxBackendVerification(
                apiBaseURLString: "http://permitext-apple-sandbox.vercel.app"
            )
        )
        XCTAssertNotNil(
            PermitextBackendConfiguration.validatedHTTPBaseURL(
                "https://permitext.com",
                allowsInsecureLocalhost: false
            )
        )
        XCTAssertNil(
            PermitextBackendConfiguration.validatedHTTPBaseURL(
                "http://permitext.com",
                allowsInsecureLocalhost: false
            )
        )
        XCTAssertNil(
            PermitextBackendConfiguration.validatedHTTPBaseURL(
                "not a URL",
                allowsInsecureLocalhost: false
            )
        )
        XCTAssertNotNil(
            PermitextBackendConfiguration.validatedHTTPBaseURL(
                "http://localhost:8787",
                allowsInsecureLocalhost: true
            )
        )
    }

    func testColdSignInAllowsLongerReconciliationWithoutRelaxingOrdinaryRequests() async throws {
        let host = "backend-timeout-\(UUID().uuidString.lowercased()).test"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScopedPermitextURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer {
            ScopedPermitextURLProtocol.removeHandler(for: host)
            session.invalidateAndCancel()
        }

        let recorder = RequestTimeoutRecorder()
        ScopedPermitextURLProtocol.install({ request in
            recorder.record(request)
            if request.url?.path == "/health" {
                return (200, Data(#"{"ok":true,"storage":"test"}"#.utf8))
            }
            return (503, Data(#"{"error":"Synthetic response."}"#.utf8))
        }, for: host)

        let transport = PermitextBackendHTTPTransport(
            baseURL: try XCTUnwrap(URL(string: "https://\(host)/")),
            session: session,
            requestTimeout: 20
        )
        _ = try await transport.health()

        do {
            _ = try await transport.signIn(
                BackendSignInRequest(
                    credential: AccountSignInCredential(
                        provider: .clerk,
                        providerUserID: "user_timeout_test",
                        displayName: nil,
                        signedInAt: Date(timeIntervalSince1970: 100),
                        sessionToken: "test-session-token"
                    ),
                    linkFrom: nil
                )
            )
            XCTFail("Expected the synthetic sign-in response to fail.")
        } catch let error as PermitextBackendHTTPError {
            XCTAssertEqual(error.statusCode, 503)
        }

        XCTAssertEqual(recorder.timeout(for: "/health"), 20)
        XCTAssertEqual(recorder.timeout(for: "/account/sign-in"), 60)
    }

    func testFreePlanIncludesContinuityAndCrossDeviceSync() {
        let service = freeService()

        XCTAssertEqual(service.currentPlan, .free)
        XCTAssertEqual(service.canUse(.continuity), .allowed)
        XCTAssertEqual(service.canUse(.crossDeviceSync), .allowed)
    }

    func testFreePlanRequiresProForAllSavedWork() {
        let service = freeService()

        XCTAssertNotEqual(service.canCreateSavedSection(currentCount: 0), .allowed)
        XCTAssertNotEqual(service.canCreateSavedSection(currentCount: 25), .allowed)
        XCTAssertNotEqual(service.canCreateNote(currentCount: 0), .allowed)
        XCTAssertNotEqual(service.canCreateNote(currentCount: 10), .allowed)
        XCTAssertNotEqual(service.canCreateProject(currentCount: 0), .allowed)
    }

    func testFreePlanSavedAndNoteLimitsCountAcrossCodeVersions() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-account-wide-counts-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }

        let store = try UserDataStore(databaseURL: databaseURL)
        let firstCodeVersion = "nyc-2022"
        let secondCodeVersion = "nyc-2014"

        for sectionID in Int64(1)...24 {
            try store.toggleBookmark(sectionID: sectionID, codeVersion: firstCodeVersion)
        }
        try store.toggleBookmark(sectionID: 100, codeVersion: secondCodeVersion)

        for sectionID in Int64(1)...9 {
            try store.saveNote(
                sectionID: sectionID,
                codeVersion: firstCodeVersion,
                body: "Note \(sectionID)"
            )
        }
        try store.saveNote(sectionID: 100, codeVersion: secondCodeVersion, body: "Tenth note")

        XCTAssertEqual(try store.bookmarkCount(codeVersion: firstCodeVersion), 24)
        XCTAssertEqual(try store.bookmarkCount(codeVersion: secondCodeVersion), 1)
        XCTAssertEqual(try store.totalBookmarkCount(), 25)
        XCTAssertEqual(try store.noteCount(codeVersion: firstCodeVersion), 9)
        XCTAssertEqual(try store.noteCount(codeVersion: secondCodeVersion), 1)
        XCTAssertEqual(try store.totalNoteCount(), 10)

        let service = freeService()
        XCTAssertNotEqual(
            service.canCreateSavedSection(currentCount: try store.totalBookmarkCount()),
            .allowed
        )
        XCTAssertNotEqual(
            service.canCreateNote(currentCount: try store.totalNoteCount()),
            .allowed
        )
    }

    func testClearAllBookmarksRemovesEvidenceAcrossEveryCodeVersion() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-clear-account-bookmarks-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: databaseURL.path + suffix)
            }
        }

        let store = try UserDataStore(databaseURL: databaseURL)
        let projectVersion = UserContentSyncCodeVersion.localNYC2022
        let otherVersion = UserContentSyncCodeVersion.localNYCEnactedAdministrative
        let projectID = try store.createFolder(
            name: "Cross-code evidence",
            address: "",
            description: "",
            colorHex: CodeFolder.defaultColorHex,
            folderType: .project,
            codeVersion: projectVersion
        )
        try store.saveSection(101, toFolderIDs: [projectID], codeVersion: projectVersion)
        try store.saveSection(202, toFolderIDs: [projectID], codeVersion: otherVersion)

        XCTAssertEqual(try store.totalBookmarkCount(), 2)
        XCTAssertEqual(try store.evidenceReferences(inFolder: projectID).count, 2)

        try store.clearAllBookmarks()

        XCTAssertEqual(try store.totalBookmarkCount(), 0)
        XCTAssertTrue(try store.evidenceReferences(inFolder: projectID).isEmpty)
        XCTAssertEqual(try store.allFolders().map(\.id), [projectID])

        let clearMutations = try store.pendingSyncQueueItems(limit: 50).filter {
            $0.entityType == .codeVersionUserData
                && $0.operationType == .delete
                && $0.payload.values["scope"] == "bookmarks"
        }
        XCTAssertEqual(
            Set(clearMutations.map { UserContentSyncCodeVersion.server($0.payload.codeVersion) }),
            Set(UserContentSyncCodeVersion.allCanonicalNYC)
        )
    }

    func testOpeningUserStoreOnlyBackfillsMissingBookmarkTimestamps() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("bookmarks.sqlite")
        _ = try UserDataStore(databaseURL: url)
        let connection = try SQLiteConnection(path: url.path, readOnly: false)
        try connection.execute("""
            INSERT INTO bookmarks (section_id, code_version, client_id, created_at, updated_at) VALUES
                (1, 'test', 'current', '2026-01-01', '2026-01-03'),
                (2, 'test', 'legacy', '2026-01-02', '');
            CREATE TABLE timestamp_updates (section_id INTEGER);
            CREATE TRIGGER record_timestamp_update AFTER UPDATE OF updated_at ON bookmarks
                BEGIN INSERT INTO timestamp_updates VALUES (new.section_id); END;
            """)
        _ = try UserDataStore(databaseURL: url)
        _ = try UserDataStore(databaseURL: url)
        XCTAssertEqual(try scalarInt("SELECT count(*) FROM timestamp_updates", connection: connection), 1)
        XCTAssertEqual(try scalarString("SELECT updated_at FROM bookmarks WHERE section_id = 1", connection: connection), "2026-01-03")
        XCTAssertEqual(try scalarString("SELECT updated_at FROM bookmarks WHERE section_id = 2", connection: connection), "2026-01-02")
    }

    func testLegacyFoldersMigrateAsProjects() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-folder-type-migration-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: databaseURL.path + suffix)
            }
        }

        do {
            let connection = try SQLiteConnection(path: databaseURL.path, readOnly: false)
            try connection.execute(
                """
                CREATE TABLE folders (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    client_id TEXT NOT NULL DEFAULT '',
                    owner_id TEXT NOT NULL DEFAULT 'local',
                    visibility TEXT NOT NULL DEFAULT 'personal',
                    sync_state TEXT NOT NULL DEFAULT 'localOnly',
                    code_version TEXT NOT NULL,
                    name TEXT NOT NULL,
                    address TEXT NOT NULL DEFAULT '',
                    description TEXT NOT NULL DEFAULT '',
                    color_hex TEXT NOT NULL,
                    sort_order INTEGER NOT NULL DEFAULT 0,
                    archived_at TEXT,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL DEFAULT '',
                    deleted_at TEXT
                );
                INSERT INTO folders (
                    client_id, code_version, name, description, color_hex, sort_order, created_at
                ) VALUES (
                    'legacy-project-1', 'nyc-2022', 'Legacy project', '', '#6674c8', 0, '2026-01-01T00:00:00Z'
                );
                """
            )
        }

        let store = try UserDataStore(databaseURL: databaseURL)
        let folder = try XCTUnwrap(store.folders(codeVersion: "nyc-2022").first)
        XCTAssertEqual(folder.folderType, CodeFolderType.project.rawValue)
        #if DEBUG
        XCTAssertTrue(try store.debugSchemaValidationMessages().isEmpty)
        #endif
    }

    func testProjectFactSourcesDeduplicateMessagesWithoutLosingDatesOrFactAssociation() {
        let firstDate = Date(timeIntervalSince1970: 100)
        let secondDate = Date(timeIntervalSince1970: 200)
        func fact(_ label: String, text: String = "", source: String = "", date: Date? = nil) -> ProjectStructuredFact {
            ProjectStructuredFact(id: label, key: label, label: label, value: "", status: "unknown",
                                  source: source, sourceText: text, updatedAt: date)
        }
        let notes = ProjectFactSourceNote.grouped(from: [
            fact("BBL", text: " NYC Planning MapPLUTO ", date: secondDate),
            fact("Building area", text: "NYC Planning MapPLUTO", date: firstDate),
            fact("BBL", text: "NYC Planning MapPLUTO", date: firstDate),
            fact("Zoning", text: "Mapped zoning layers", date: firstDate),
            fact("Unknown"),
            fact("Agency", source: "nyc-planning"),
            fact("Date only", date: secondDate)
        ])
        XCTAssertEqual(notes.count, 4)
        XCTAssertEqual(notes[0].message, "NYC Planning MapPLUTO")
        XCTAssertEqual(notes[0].factLabels, ["BBL", "Building area"])
        XCTAssertEqual(notes[0].updatedDates, [firstDate, secondDate])
        XCTAssertEqual(notes[1].factLabels, ["Zoning"])
        XCTAssertEqual(notes[2].message, "NYC Department of City Planning")
        XCTAssertEqual(notes[3].message, "Source not recorded.")
        XCTAssertEqual(notes[3].updatedDates, [secondDate])
    }

    @MainActor
    func testProjectContextSavePreservesLatestOtherFieldsAndRejectsStaleDrafts() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("project-context-\(UUID().uuidString).sqlite")
        defer { for suffix in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        let store = try UserDataStore(databaseURL: url)
        let defaults = isolatedEntitlementDefaults()
        LocalEntitlementService.setDebugPlan(.pro, defaults: defaults)
        let library = CodeLibraryViewModel(userContentRepository: store, preferencesDefaults: defaults,
            entitlementService: LocalEntitlementService(defaults: defaults),
            loadsInitialContent: true, loadsPersistedAccount: false, ownsAccountSync: false)
        for _ in 0..<600 where !library.isInitialContentLoaded {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(library.isInitialContentLoaded)
        let fact = ProjectStructuredFact(id: "area", key: "area", label: "Area", value: "12000", status: "stated",
                                         source: "user", sourceText: "Owner provided", updatedAt: nil)
        let original = try XCTUnwrap(library.createFolder(name: "Original", address: "1 Centre Street",
            description: "Original context", colorHex: CodeFolder.defaultColorHex))
        let sessionID = library.privateSessionID
        XCTAssertTrue(library.updateFolder(original, name: "Renamed", address: "2 Centre Street",
            description: original.description, structuredFacts: [fact], colorHex: CodeFolder.presetColorHexes[1]))
        XCTAssertTrue(library.updateProjectContext(folderID: original.id, description: "Revised context",
            expectedClientID: original.clientID, expectedDescription: original.description, sessionID: sessionID))
        let updated = try XCTUnwrap(library.folder(id: original.id))
        XCTAssertEqual(updated.name, "Renamed")
        XCTAssertEqual(updated.address, "2 Centre Street")
        XCTAssertEqual(updated.structuredFacts, [fact])
        XCTAssertEqual(updated.colorHex, CodeFolder.presetColorHexes[1])
        XCTAssertEqual(updated.description, "Revised context")
        XCTAssertEqual(try store.folders(codeVersion: updated.codeVersion).first?.description, "Revised context")
        XCTAssertFalse(library.updateProjectContext(folderID: original.id, description: "Stale draft",
            expectedClientID: original.clientID, expectedDescription: original.description, sessionID: sessionID))
        XCTAssertFalse(library.updateProjectContext(folderID: original.id, description: "Wrong session",
            expectedClientID: original.clientID, expectedDescription: updated.description, sessionID: UUID()))
        XCTAssertFalse(library.updateProjectContext(folderID: original.id, description: "Wrong Project",
            expectedClientID: "other-client", expectedDescription: updated.description, sessionID: sessionID))
        XCTAssertEqual(library.folder(id: original.id)?.description, "Revised context")
    }

    func testProjectStructuredFactsRoundTripThroughSQLiteAndSync() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-property-facts-\(UUID().uuidString).sqlite")
        let remoteDatabaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-property-facts-remote-\(UUID().uuidString).sqlite")
        defer {
            for url in [databaseURL, remoteDatabaseURL] {
                for suffix in ["", "-shm", "-wal"] {
                    try? FileManager.default.removeItem(atPath: url.path + suffix)
                }
            }
        }

        let facts = [
            ProjectStructuredFact(
                id: "nyc-planning:bbl",
                key: "bbl",
                label: "BBL",
                value: "2028500003",
                status: "sourced",
                source: "nyc-planning",
                sourceText: "NYC Planning MapPLUTO",
                updatedAt: nil
            ),
            ProjectStructuredFact(
                id: "nyc-planning:zoning-districts",
                key: "zoning-districts",
                label: "Zoning District(s)",
                value: "R8A",
                status: "sourced",
                source: "nyc-planning",
                sourceText: "NYC Planning mapped zoning layers",
                updatedAt: nil
            )
        ]
        let store = try UserDataStore(databaseURL: databaseURL)
        let codeVersion = UserContentSyncCodeVersion.localNYC2022
        _ = try store.createFolder(
            name: "1760 Jerome Avenue",
            address: "1760 JEROME AVENUE, Bronx, NY 10453",
            description: "",
            structuredFacts: facts,
            colorHex: CodeFolder.defaultColorHex,
            folderType: .project,
            codeVersion: codeVersion
        )

        XCTAssertEqual(try XCTUnwrap(store.folders(codeVersion: codeVersion).first).structuredFacts, facts)

        let account = SignedInAccount(
            appUserID: "apple:property-context-test",
            appleUserID: "property-context-test",
            displayName: "Property Context Test",
            signedInAt: Date()
        )
        let queueItem = try XCTUnwrap(
            store.pendingSyncQueueItems(limit: 20).first { $0.entityType == .folder }
        )
        let mutation = try ServerUserContentMutation(syncQueueItem: queueItem, account: account)
        guard case .project(let record) = mutation else {
            return XCTFail("Expected a project mutation for the folder queue item.")
        }
        XCTAssertEqual(record.structuredFacts, facts)

        let remoteStore = try UserDataStore(databaseURL: remoteDatabaseURL)
        try remoteStore.applyServerUserContentMutation(mutation)
        XCTAssertEqual(
            try XCTUnwrap(remoteStore.folders(codeVersion: codeVersion).first).structuredFacts,
            facts
        )
    }

    func testServerProjectRecordDefaultsLegacyFolderTypeAndEncodesReferenceType() throws {
        let legacyJSON = Data(
            """
            {
              "id": "project-legacy",
              "userID": "apple:folder-test",
              "codeVersion": "nyc-construction-codes-2022",
              "updatedAt": 0
            }
            """.utf8
        )
        let legacyRecord = try JSONDecoder().decode(ServerProjectRecord.self, from: legacyJSON)
        XCTAssertEqual(legacyRecord.folderType, .project)
        XCTAssertEqual(legacyRecord.localFolderID, 0)

        let referenceRecord = ServerProjectRecord(
            id: "reference-1",
            userID: "apple:folder-test",
            codeVersion: "nyc-construction-codes-2022",
            clientID: "reference-client-1",
            localFolderID: 1,
            name: "Egress",
            address: nil,
            description: "Reusable research",
            colorHex: nil,
            sortOrder: 0,
            folderType: .reference,
            archivedAt: nil,
            updatedAt: Date(timeIntervalSinceReferenceDate: 0),
            deletedAt: nil
        )
        let decodedReference = try JSONDecoder().decode(
            ServerProjectRecord.self,
            from: JSONEncoder().encode(referenceRecord)
        )
        XCTAssertEqual(decodedReference.folderType, .reference)
    }

    func testReferenceFolderTypeRoundTripsThroughSQLiteAndSyncMutations() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-reference-folder-sync-\(UUID().uuidString).sqlite")
        let remoteDatabaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-reference-folder-pull-\(UUID().uuidString).sqlite")
        defer {
            for url in [databaseURL, remoteDatabaseURL] {
                for suffix in ["", "-shm", "-wal"] {
                    try? FileManager.default.removeItem(atPath: url.path + suffix)
                }
            }
        }

        let store = try UserDataStore(databaseURL: databaseURL)
        let codeVersion = UserContentSyncCodeVersion.localNYC2022
        let folderID = try store.createFolder(
            name: "Egress",
            address: "",
            description: "Reusable research",
            colorHex: CodeFolder.defaultColorHex,
            folderType: .reference,
            codeVersion: codeVersion
        )
        XCTAssertEqual(
            try XCTUnwrap(store.folders(codeVersion: codeVersion).first).folderType,
            CodeFolderType.reference.rawValue
        )

        try store.addSection(77, toFolder: folderID, codeVersion: codeVersion)
        let queued = try store.pendingSyncQueueItems(limit: 20)
        let account = SignedInAccount(
            appUserID: "apple:folder-test",
            appleUserID: "folder-test",
            displayName: "Folder Test",
            signedInAt: Date()
        )

        let folderQueueItem = try XCTUnwrap(queued.first { $0.entityType == .folder })
        let folderMutation = try ServerUserContentMutation(syncQueueItem: folderQueueItem, account: account)
        guard case .project(let projectRecord) = folderMutation else {
            return XCTFail("Expected a project mutation for the folder queue item.")
        }
        XCTAssertEqual(projectRecord.folderType, .reference)

        let membershipQueueItem = try XCTUnwrap(queued.first { $0.entityType == .folderSection })
        let membershipMutation = try ServerUserContentMutation(syncQueueItem: membershipQueueItem, account: account)
        guard case .projectSection(let membershipRecord) = membershipMutation else {
            return XCTFail("Expected a projectSection mutation for the membership queue item.")
        }
        XCTAssertEqual(membershipRecord.resolvedFolderType, .reference)

        let remoteStore = try UserDataStore(databaseURL: remoteDatabaseURL)
        try remoteStore.applyServerUserContentMutation(folderMutation)
        XCTAssertEqual(
            try XCTUnwrap(remoteStore.folders(codeVersion: codeVersion).first).folderType,
            CodeFolderType.reference.rawValue
        )

        try store.deleteFolder(id: folderID, codeVersion: codeVersion)
        let queuedDelete = try XCTUnwrap(
            store.pendingSyncQueueItems(limit: 50).first {
                $0.entityType == .folder && $0.operationType == .delete
            }
        )
        guard case .project(let deletedRecord) = try ServerUserContentMutation(
            syncQueueItem: queuedDelete,
            account: account
        ) else {
            return XCTFail("Expected a project delete mutation for the folder queue item.")
        }
        XCTAssertEqual(deletedRecord.folderType, .reference)
    }

    func testAmbiguousPassageDeletionPreservesProjectsAndNotes() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        }
        let store = try UserDataStore(databaseURL: url)
        let account = SignedInAccount(appUserID: "apple:collision", appleUserID: "collision", displayName: "Fixture", signedInAt: Date())
        let version = UserContentSyncCodeVersion.localNYC2022
        let local = try store.createFolder(name: "Local", address: "", description: "",
            colorHex: CodeFolder.defaultColorHex, folderType: .project, codeVersion: version)
        let other = try store.createFolder(name: "Other", address: "", description: "",
            colorHex: CodeFolder.defaultColorHex, folderType: .project, codeVersion: version)
        try store.saveSection(1026, toFolderIDs: [local, other], codeVersion: version)
        try store.saveNote(sectionID: 1026, codeVersion: version, body: "Private note")
        func remove(_ client: String?, _ number: Int64?) throws {
            let link = ServerProjectSectionRecord(id: UUID().uuidString, userID: account.appUserID,
                codeVersion: version, folderClientID: client, folderType: .project, localFolderID: number,
                sectionID: 1026, scope: nil, updatedAt: Date(), deletedAt: Date())
            try store.applyServerUserContentMutation(.projectSection(link))
        }
        try remove(nil, local)
        try remove(nil, nil)
        try remove("another-device", local)
        XCTAssertEqual(Set(try store.folderMembership(codeVersion: version)[1026] ?? []), [local, other])
        let target = try XCTUnwrap(store.allFolders().first { $0.id == other })
        try remove(target.clientID, local)
        XCTAssertEqual(try store.folderMembership(codeVersion: version)[1026], [local])
        XCTAssertTrue(try store.isBookmarked(sectionID: 1026, codeVersion: version))
        XCTAssertEqual(try store.noteBody(sectionID: 1026, codeVersion: version), "Private note")
    }

    func testRemoteProjectRowNumberCannotSuppressOrDeleteAnotherProject() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        }
        let store = try UserDataStore(databaseURL: url)
        let account = SignedInAccount(appUserID: "apple:collision", appleUserID: "collision", displayName: "Fixture", signedInAt: Date())
        let version = UserContentSyncCodeVersion.localNYC2022
        let local = try store.createFolder(name: "Local", address: "", description: "",
            colorHex: CodeFolder.defaultColorHex, folderType: .project, codeVersion: version)
        func incoming(_ id: String, deleted: Bool) -> ServerUserContentMutation {
            .project(ServerProjectRecord(id: id, userID: account.appUserID, codeVersion: version,
                clientID: id, localFolderID: local, name: "Remote", address: nil, description: nil,
                colorHex: nil, sortOrder: 0, archivedAt: nil, updatedAt: Date(), deletedAt: deleted ? Date() : nil))
        }
        let remote = incoming("web-project-other", deleted: false)
        XCTAssertNil(try store.localMergeCandidates(for: [remote], account: account)[remote.recordID])
        try store.applyServerUserContentMutation(remote)
        try store.applyServerUserContentMutation(incoming("web-project-gone", deleted: true))
        XCTAssertEqual(Set(try store.allFolders().map(\.name)), ["Local", "Remote"])
        try store.applyServerUserContentMutation(incoming("web-project-other", deleted: true))
        XCTAssertEqual(try store.allFolders().map(\.name), ["Local"])
    }

    func testProjectsRemainAccountWideWhileEvidenceKeepsItsOwnCodeVersion() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-account-wide-project-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: databaseURL.path + suffix)
            }
        }

        let store = try UserDataStore(databaseURL: databaseURL)
        let projectVersion = UserContentSyncCodeVersion.localNYC2022
        let evidenceVersion = UserContentSyncCodeVersion.localNYCZoning
        let projectID = try store.createFolder(
            name: "Broadway renovation",
            address: "100 Broadway",
            description: "",
            colorHex: CodeFolder.defaultColorHex,
            folderType: .project,
            codeVersion: projectVersion
        )

        XCTAssertEqual(try store.totalFolderCount(), 1)
        XCTAssertEqual(try store.allFolders().map(\.id), [projectID])
        XCTAssertEqual(try store.allFolders().first?.codeVersion, projectVersion)
        XCTAssertTrue(try store.folders(codeVersion: evidenceVersion).isEmpty)

        // Section identifiers are only unique inside a code version. Preserve
        // both memberships when two code books reuse the same numeric ID.
        let reusedSectionID: Int64 = 9_900
        try store.saveSection(reusedSectionID, toFolderIDs: [projectID], codeVersion: projectVersion)
        try store.saveSection(reusedSectionID, toFolderIDs: [projectID], codeVersion: evidenceVersion)

        XCTAssertEqual(
            Set(try store.folderMembership(codeVersion: evidenceVersion)[reusedSectionID] ?? []),
            [projectID]
        )
        let accountWideEvidence = try store.evidenceReferences(inFolder: projectID)
        XCTAssertEqual(accountWideEvidence.count, 2)
        XCTAssertTrue(accountWideEvidence.contains {
            $0.sectionID == reusedSectionID && $0.codeVersion == projectVersion
        })
        XCTAssertTrue(accountWideEvidence.contains {
            $0.sectionID == reusedSectionID && $0.codeVersion == evidenceVersion
        })
        let queuedMembership = try XCTUnwrap(
            store.pendingSyncQueueItems(limit: 20).first {
                $0.entityType == .folderSection && $0.payload.codeVersion == evidenceVersion
            }
        )
        XCTAssertEqual(queuedMembership.payload.folderID, projectID)
        XCTAssertNotNil(queuedMembership.payload.values["folderClientID"])

        try store.deleteFolder(id: projectID, codeVersion: projectVersion)
        XCTAssertTrue(try store.allFolders().isEmpty)
        XCTAssertTrue(try store.folderMembership(codeVersion: evidenceVersion).isEmpty)
        let deletions = try store.pendingSyncQueueItems(limit: 50).filter { $0.operationType == .delete }
        XCTAssertEqual(deletions.count, 1)
        XCTAssertEqual(deletions.first?.entityType, .folder)
        XCTAssertEqual(deletions.first?.payload.folderID, projectID)
    }

    func testLegacyProjectEvidenceSchemaMigratesToCodeVersionAwareIdentity() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-project-evidence-migration-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: databaseURL.path + suffix)
            }
        }

        do {
            let legacyConnection = try SQLiteConnection(path: databaseURL.path, readOnly: false)
            try legacyConnection.execute(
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
                    PRIMARY KEY(folder_id, section_id)
                );
                """
            )
        }

        let store = try UserDataStore(databaseURL: databaseURL)
        let projectVersion = UserContentSyncCodeVersion.localNYC2022
        let evidenceVersion = UserContentSyncCodeVersion.localNYCZoning
        let projectID = try store.createFolder(
            name: "Migrated Project",
            address: "",
            description: "",
            colorHex: CodeFolder.defaultColorHex,
            folderType: .project,
            codeVersion: projectVersion
        )
        let reusedSectionID: Int64 = 4_321

        try store.saveSection(reusedSectionID, toFolderIDs: [projectID], codeVersion: projectVersion)
        try store.saveSection(reusedSectionID, toFolderIDs: [projectID], codeVersion: evidenceVersion)

        XCTAssertEqual(try store.evidenceReferences(inFolder: projectID).count, 2)
    }

    @MainActor
    func testLatestReaderEditionChoiceCancelsPendingReplacementWithoutReloadingPublishedSnapshot() async throws {
        let library = CodeLibraryViewModel(preferencesDefaults: isolatedEntitlementDefaults(), loadsInitialContent: true, loadsPersistedAccount: false, ownsAccountSync: false)
        await library.debugWaitForContentLoad()
        XCTAssertTrue(library.isInitialContentLoaded)
        let originalVersion = library.selectedVersionFileName
        let originalChapters = library.chapters.map(\.id)
        let other = CodeLibraryViewModel(preferencesDefaults: isolatedEntitlementDefaults(), loadsInitialContent: true, loadsPersistedAccount: false, ownsAccountSync: false)
        await other.debugWaitForContentLoad()
        let otherVersion = other.selectedVersionFileName
        let alternatives = library.availableVersions.filter { $0.contentKind == .authored && $0.fileName != originalVersion }
        let second = try XCTUnwrap(alternatives.first)
        let third = try XCTUnwrap(alternatives.dropFirst().first)
        var release: CheckedContinuation<Void, Never>?
        var publicationRequests: [String] = []
        let negativeBlocked = expectation(description: "Original picker guard negative control")
        library.debugBeforeContentPublication = { version in
            if version == second.fileName {
                await withCheckedContinuation { continuation in release = continuation; negativeBlocked.fulfill() }
            }
        }
        library.updateSelectedVersion(fileName: second.fileName)
        let negativePending = try XCTUnwrap(library.debugContentLoadTask)
        await fulfillment(of: [negativeBlocked], timeout: 20)
        // Original BrowseView guard omitted dispatch when A was still published.
        if library.selectedVersionFileName != originalVersion {
            library.updateSelectedVersion(fileName: originalVersion)
        }
        release?.resume(); release = nil
        await negativePending.value
        XCTAssertEqual(library.selectedVersionFileName, second.fileName, "Negative control must reproduce stale B publication")
        library.debugBeforeContentPublication = nil
        library.updateSelectedVersion(fileName: originalVersion)
        await library.debugWaitForContentLoad()
        let blocked = expectation(description: "Replacement snapshot ready but unpublished")
        library.debugBeforeContentPublication = { version in
            publicationRequests.append(version)
            if version == second.fileName {
                await withCheckedContinuation { continuation in
                    release = continuation
                    blocked.fulfill()
                }
            }
        }
        library.selectReaderPickerVersion(fileName: second.fileName)
        let pending = try XCTUnwrap(library.debugContentLoadTask)
        await fulfillment(of: [blocked], timeout: 20)
        library.selectReaderPickerVersion(fileName: originalVersion)
        release?.resume(); release = nil
        await pending.value
        XCTAssertEqual(library.selectedVersionFileName, originalVersion)
        XCTAssertEqual(library.chapters.map(\.id), originalChapters)
        XCTAssertEqual(publicationRequests, [second.fileName], "Current snapshot must not reload")
        XCTAssertEqual(other.selectedVersionFileName, otherVersion)
        let blockedAgain = expectation(description: "Second replacement snapshot held")
        library.debugBeforeContentPublication = { version in
            if version == second.fileName {
                await withCheckedContinuation { continuation in release = continuation; blockedAgain.fulfill() }
            }
        }
        library.selectReaderPickerVersion(fileName: second.fileName)
        let superseded = try XCTUnwrap(library.debugContentLoadTask)
        await fulfillment(of: [blockedAgain], timeout: 20)
        library.selectReaderPickerVersion(fileName: third.fileName)
        await library.debugWaitForContentLoad()
        release?.resume(); release = nil
        await superseded.value
        XCTAssertEqual(library.selectedVersionFileName, third.fileName)
        XCTAssertEqual(other.selectedVersionFileName, otherVersion)
        let chapter = try XCTUnwrap(library.chapters.first)
        let url = try XCTUnwrap(library.authoredHTMLStore(for: chapter).chapterURL(chapterNumber: chapter.chapterNumber))
        XCTAssertTrue(url.path.contains(try XCTUnwrap(third.authoredHTMLBundlePath)))
        library.debugBeforeContentPublication = nil
    }

    @MainActor
    func testReaderCardPalettesMatchAcrossConstructionEditions() throws {
        let versions = BundleDatabaseLocator().availableCodeVersions()
        let expected: [String: ChapterTilePalette] = [
            "building code": .building, "general administrative code": .administrative,
            "plumbing code": .plumbing, "mechanical code": .mechanical, "fuel gas code": .fuelGas
        ]
        for bundle in ["2014-construction-codes", "2022-construction-codes"] {
            let version = try XCTUnwrap(versions.first { $0.authoredHTMLBundlePath?.hasSuffix(bundle) == true })
            let store = try AuthoredCodeStore(jsonURL: version.fileURL,
                codeID: try XCTUnwrap(version.authoredCodeID), jurisdictionID: try XCTUnwrap(version.jurisdictionID))
            let sections = store.codeSections()
            for (name, palette) in expected {
                let section = try XCTUnwrap(sections.first { ReaderCodePickerIdentity.normalizedName($0.name) == name }, name)
                XCTAssertEqual(ChapterTilePalette.resolve(section.name), palette, "\(bundle) – \(name)")
            }
        }
        XCTAssertEqual(ChapterTilePalette.resolve("Existing Building Code"), .existingBuilding)
    }

    @MainActor
    func testReaderAdministrativePickerResolvesBothBundledConstructionEditions() throws {
        let versions = BundleDatabaseLocator().availableCodeVersions()
        let target = ReaderCodePickerIdentity.normalizedName("General Administrative Code")
        for (bundle, expectedName) in [("2014-construction-codes", "ADMINISTRATIVE PROVISIONS"),
                                       ("2022-construction-codes", "GENERAL ADMINISTRATIVE PROVISIONS")] {
            let version = try XCTUnwrap(versions.first { $0.authoredHTMLBundlePath?.hasSuffix(bundle) == true })
            let store = try AuthoredCodeStore(jsonURL: version.fileURL,
                codeID: try XCTUnwrap(version.authoredCodeID), jurisdictionID: try XCTUnwrap(version.jurisdictionID))
            let matching = store.codeSections().filter {
                ReaderCodePickerIdentity.normalizedName(CodeLibraryViewModel.displayName(forCodeSectionName: $0.name)) == target
            }
            XCTAssertEqual(matching.count, 1, bundle)
            XCTAssertEqual(matching.first?.name, expectedName, bundle)
            XCTAssertFalse(store.chapters(codeSectionID: matching.first?.id).isEmpty, bundle)
        }
        XCTAssertNotEqual(ReaderCodePickerIdentity.normalizedName("Administrative Code Title 28"), target)
        XCTAssertNotEqual(ReaderCodePickerIdentity.normalizedName("Plumbing Code"), target)
    }

    @MainActor
    func testReaderCatalogIncludesEveryBundledEditionAndKeepsDisabledSourcePreferences() async throws {
        let defaults = isolatedEntitlementDefaults()
        let database = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
        defer { for suffix in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: database.path + suffix) } }
        let library = CodeLibraryViewModel(userContentRepository: try UserDataStore(databaseURL: database),
            continuityStore: ContinuityStore(defaults: defaults), preferencesDefaults: defaults,
            loadsInitialContent: true, loadsPersistedAccount: false)
        for _ in 0..<600 where !library.isInitialContentLoaded { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(library.isInitialContentLoaded)
        let bundles = Set(library.availableVersions.compactMap { $0.authoredHTMLBundlePath?.components(separatedBy: "/").last })
        XCTAssertEqual(bundles, ["2014-construction-codes", "2022-construction-codes", "2025-specialty-codes",
                                 "2026-enacted-administrative-code", "2026-existing-building-code", "2026-zoning-resolution"])
        let groups = ReaderLibraryGroup.enabled(in: library)
        XCTAssertEqual(groups.map(\.title), ["Construction Codes", "Specialty Codes", "Zoning & Planning", "Administrative & Regulatory"])
        XCTAssertEqual(groups.map { $0.choices.count }, [10, 4, 2, 6])
        let books = groups.flatMap(\.choices)
        XCTAssertEqual(Set(books.map(\.id)).count, 22)
        for version in library.availableVersions {
            let categories = try CodeLibraryViewModel.searchCategoryMetadata(version: version)
            let expected = categories.map { ReaderCodePickerIdentity.normalizedName(CodeLibraryViewModel.displayName(forCodeSectionName: $0.name)) }
            let actual = books.filter { $0.version == version }.map { ReaderCodePickerIdentity.normalizedName($0.name) }
            XCTAssertEqual(actual.sorted(), expected.sorted(), version.codeVersion)
        }
        let options = try await library.activeCodeSourceOptions()
        XCTAssertTrue(options.allSatisfy { library.activeCodeSources?.isEnabled($0.id) == true })
        let historical = try XCTUnwrap(options.first { $0.id.canonicalEdition == UserContentSyncCodeVersion.canonicalNYC2014 && $0.categoryLabel == "Building Code" })
        let version = try XCTUnwrap(library.availableVersions.first { $0.authoredHTMLBundlePath?.hasSuffix("2014-construction-codes") == true })
        XCTAssertTrue(library.isBrowseSourceEnabled(version: version, categoryName: "Building Code"))
        XCTAssertTrue(library.updateActiveCodeSource(historical.id, enabled: false))
        XCTAssertFalse(library.isBrowseSourceEnabled(version: version, categoryName: "Building Code"))
        XCTAssertFalse(try ActiveCodeSourcePreferences(defaults: defaults).load(accountID: nil).isEnabled(historical.id))
        XCTAssertTrue(library.isBrowseSourceEnabled(version: version, categoryName: "Plumbing Code"))
        let remaining = ReaderLibraryGroup.enabled(in: library).flatMap(\.choices)
        XCTAssertEqual(remaining.count, 21)
        XCTAssertFalse(remaining.contains { $0.label == "Building Code (2014)" })
        XCTAssertTrue(remaining.contains { $0.label == "Building Code (2022)" })
    }

    @MainActor
    func testSelectionColorReachesOpenReadersWhenSavedListHydrationFails() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("reader.sqlite")
        let store = try UserDataStore(databaseURL: url)
        let defaults = isolatedEntitlementDefaults()
        LocalEntitlementService.setDebugPlan(.pro, defaults: defaults)
        let account = SignedInAccount(appUserID: "clerk:reader-selection", authProvider: .clerk,
            authProviderUserID: "reader-selection", appleUserID: "", displayName: "Reader",
            signedInAt: Date(), backendSessionToken: "test-token")
        let owner = CodeLibraryViewModel(userContentRepository: store, preferencesDefaults: defaults,
            entitlementService: LocalEntitlementService(defaults: defaults), loadsInitialContent: true,
            loadsPersistedAccount: false, initialSignedInAccount: account, ownsAccountSync: false)
        for _ in 0..<600 where !owner.isInitialContentLoaded { try await Task.sleep(for: .milliseconds(100)) }
        let version = try XCTUnwrap(owner.selectedVersion?.codeVersion)
        let project = try store.createFolder(name: "Project", address: "", description: "",
            colorHex: CodeFolder.defaultColorHex, folderType: .project, codeVersion: version)
        owner.refreshFolders()
        let clientID = try XCTUnwrap(owner.folders.first { $0.id == project }).clientID
        owner.selectReaderSaveDestination(.project(clientID))
        XCTAssertEqual(owner.readerSaveDestinationProject?.id, project)
        let source = owner.makeSearchReaderLibrary()
        let other = owner.makeSearchReaderLibrary()
        let sectionID: Int64 = 101
        let quote = "the same words"
        let selection = ResearchSelectionRequest(sectionID: String(sectionID), selectedText: quote)
        XCTAssertTrue(source.saveReaderSelectionToEvidence([selection], occurrences: [sectionID: [quote: [0]]]))

        let db = try SQLiteConnection(path: url.path, readOnly: false)
        try db.execute("ALTER TABLE notes RENAME TO unavailable_notes;")
        XCTAssertThrowsError(try store.noteEntries(codeVersion: version))
        let revision = owner.bookmarkRevision
        XCTAssertTrue(source.saveReaderSelectionToEvidence([selection], occurrences: [sectionID: [quote: [32]]]))
        XCTAssertNotEqual(revision, owner.bookmarkRevision)
        other.reconcileExternalSavedWorkChange(scheduleAccountSync: false)
        for reader in [owner, source, other] {
            XCTAssertEqual(reader.readerEvidence[sectionID]?[project], ReaderEvidenceText(excerpts: [quote], occurrences: [quote: [0, 32]]))
        }
    }

    func testSavingSelectionKeepsTheSyncedWholeSection() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("local.sqlite")
        let store = try UserDataStore(databaseURL: url)
        let version = UserContentSyncCodeVersion.localNYC2022
        let folder = try store.createFolder(name: "Evidence", address: "", description: "",
            colorHex: CodeFolder.defaultColorHex, folderType: .project, codeVersion: version)
        let clientID = try XCTUnwrap(store.allFolders().first { $0.id == folder }).clientID
        let section: Int64 = 101
        let now = Date()
        let whole = ServerProjectSectionRecord(id: "owner:project-section:\(version):\(clientID):\(section):manual", userID: "owner", codeVersion: version,
            folderClientID: clientID, folderType: .project, localFolderID: folder, sectionID: section,
            scope: "manual", updatedAt: now, deletedAt: nil)
        try store.applyServerUserContentMutation(.projectSection(whole))
        let quote = "An exact saved selection"
        try store.saveSelection([section: [quote]], toProject: folder, clientID: clientID, codeVersion: version)
        let reopened = try UserDataStore(databaseURL: url)
        XCTAssertEqual(try reopened.folderSectionEvidence(sectionID: section, folderID: folder, codeVersion: version),
                       ReaderEvidenceText(excerpts: [quote], includesWholeSection: true))
        XCTAssertEqual(try reopened.evidenceReferences(inFolder: folder).first?.includesWholeSection, true)

        let selected = ServerProjectSectionRecord(id: "selection", userID: "owner", codeVersion: version,
            folderClientID: clientID, folderType: .project, localFolderID: folder, sectionID: section,
            scope: nil, updatedAt: now.addingTimeInterval(1), deletedAt: nil, selectedExcerpts: [quote])
        try reopened.applyServerUserContentMutation(.projectSection(selected))
        try reopened.applyServerUserContentMutation(.projectSection(whole))
        XCTAssertEqual(try reopened.readerEvidence(codeVersion: version)[section]?[folder]?.coversWholeSection, true)

        let legacyDatabase = try SQLiteConnection(path: url.path, readOnly: false)
        try legacyDatabase.execute("ALTER TABLE folder_sections DROP COLUMN includes_whole_section;")
        let upgraded = try UserDataStore(databaseURL: url)
        XCTAssertEqual(try upgraded.evidenceReferences(inFolder: folder).first?.includesWholeSection, true)

        let removedAt = now.addingTimeInterval(2)
        let removed = ServerProjectSectionRecord(id: whole.id, userID: whole.userID, codeVersion: version,
            folderClientID: clientID, folderType: .project, localFolderID: folder, sectionID: section,
            scope: "manual", updatedAt: removedAt, deletedAt: removedAt)
        try upgraded.applyServerUserContentMutation(.projectSection(removed))
        XCTAssertEqual(try upgraded.folderSectionEvidence(sectionID: section, folderID: folder, codeVersion: version),
                       ReaderEvidenceText(excerpts: [quote]))

        let block = ServerProjectSectionRecord(id: "web-block", userID: "owner", codeVersion: version,
            folderClientID: clientID, folderType: .project, localFolderID: folder, sectionID: 102,
            scope: "manual", updatedAt: now, deletedAt: nil, blockID: "102-html-1")
        try upgraded.applyServerUserContentMutation(.projectSection(block))
        try upgraded.saveSelection([102: [quote]], toProject: folder, clientID: clientID, codeVersion: version)
        XCTAssertEqual(try upgraded.readerEvidence(codeVersion: version)[102]?[folder]?.coversWholeSection, false)
    }

    func testSavingSelectionsPreservesExactExcerptsPerProjectAndSyncsThem() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try UserDataStore(databaseURL: directory.appendingPathComponent("local.sqlite"))
        let version = UserContentSyncCodeVersion.localNYC2022
        func project(_ name: String) throws -> Int64 {
            try store.createFolder(name: name, address: "", description: "", colorHex: CodeFolder.defaultColorHex,
                                   folderType: .project, codeVersion: version)
        }
        let first = try project("First")
        let second = try project("Second")
        let clientID = try XCTUnwrap(store.allFolders().first(where: { $0.id == first })).clientID
        try store.saveSection(101, toFolderIDs: [second], codeVersion: version)
        let firstQuote = "end of the first paragraph."
        let secondQuote = "101.2 Scope.\nStart of the second"
        let excerpts: [Int64: [String]] = [101: [firstQuote], 102: [secondQuote]]
        XCTAssertThrowsError(try store.saveSelection(excerpts, toProject: first, clientID: "stale", codeVersion: version))
        XCTAssertFalse(try store.isBookmarked(sectionID: 102, codeVersion: version))
        try store.saveSelection(excerpts, toProject: first, clientID: clientID, codeVersion: version,
                                occurrences: [101: [firstQuote: [90, 2, 90, -1]], 102: [secondQuote: [0]]])
        let anotherOccurrence: [Int64: [String: [Int]]] = [101: [firstQuote: [90, 150]]]
        try store.saveSelection(excerpts, toProject: first, clientID: clientID, codeVersion: version, occurrences: anotherOccurrence)
        try store.saveSelection(excerpts, toProject: first, clientID: clientID, codeVersion: version, occurrences: anotherOccurrence)
        let reopened = try UserDataStore(databaseURL: directory.appendingPathComponent("local.sqlite"))
        let evidence = try reopened.readerEvidence(codeVersion: version)
        XCTAssertEqual(evidence[101]?[first], ReaderEvidenceText(excerpts: [firstQuote], occurrences: [firstQuote: [2, 90, 150]]))
        XCTAssertEqual(evidence[102]?[first], ReaderEvidenceText(excerpts: [secondQuote], occurrences: [secondQuote: [0]]))
        XCTAssertEqual(evidence[101]?[second], ReaderEvidenceText(excerpts: []))
        XCTAssertTrue(try reopened.readerEvidence(codeVersion: UserContentSyncCodeVersion.localNYC2014).isEmpty)
        let saved = try store.evidenceReferences(inFolder: first)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: saved.map { ($0.sectionID, $0.selectedExcerpts) }), excerpts)
        XCTAssertEqual(try store.evidenceReferences(inFolder: second).first?.selectedExcerpts, [])
        XCTAssertTrue(try store.isBookmarked(sectionID: 102, codeVersion: version))

        let account = SignedInAccount(appUserID: "apple:evidence-selection", appleUserID: "evidence-selection",
                                      displayName: "Evidence Selection", signedInAt: Date())
        let remote = try UserDataStore(databaseURL: directory.appendingPathComponent("remote.sqlite"))
        var selectionMutations = 0
        for item in try store.pendingSyncQueueItems(limit: 50) {
            let mutation = try ServerUserContentMutation(syncQueueItem: item, account: account)
            if case .projectSection(let section) = mutation, let selection = section.selectedExcerpts {
                XCTAssertEqual(selection, excerpts[section.sectionID])
                XCTAssertNotNil(section.selectedExcerptOccurrences)
                selectionMutations += 1
                try store.applyServerUserContentMutation(mutation)
            }
            try remote.applyServerUserContentMutation(mutation)
        }
        XCTAssertEqual(selectionMutations, 3)
        let remoteFolder = try XCTUnwrap(remote.allFolders().first(where: { $0.name == "First" }))
        let downloaded = try remote.evidenceReferences(inFolder: remoteFolder.id)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: downloaded.map { ($0.sectionID, $0.selectedExcerpts) }), excerpts)
        XCTAssertEqual(try store.readerEvidence(codeVersion: version), evidence)
        XCTAssertEqual(try remote.readerEvidence(codeVersion: version)[101]?[remoteFolder.id],
                       ReaderEvidenceText(excerpts: [firstQuote], occurrences: [firstQuote: [2, 90, 150]]))
        XCTAssertEqual(try remote.readerEvidence(codeVersion: version)[102]?[remoteFolder.id],
                       ReaderEvidenceText(excerpts: [secondQuote], occurrences: [secondQuote: [0]]))

        // A web selection of the same words adds another occurrence. A replay or
        // a legacy client lacking locations must preserve all known occurrences.
        var webRecord = try XCTUnwrap(try store.pendingSyncQueueItems(limit: 50).compactMap { item -> ServerProjectSectionRecord? in
            guard case let .projectSection(section) = try ServerUserContentMutation(syncQueueItem: item, account: account),
                  section.sectionID == 101, section.selectedExcerpts != nil else { return nil }
            return section
        }.first)
        let olderQueuedSelection = UserContentMergeCandidate(recordID: webRecord.id, entityKind: .projectSection,
            localUpdatedAt: webRecord.updatedAt.addingTimeInterval(-1), serverUpdatedAt: webRecord.updatedAt,
            localSyncState: .pendingUpload)
        XCTAssertEqual(UserContentMergeResolver.decision(for: olderQueuedSelection).action, .uploadLocal)
        webRecord.selectedExcerptOccurrences = [firstQuote: [1, 2], "unrelated quote": [9]]
        try remote.applyServerUserContentMutation(.projectSection(webRecord))
        webRecord.selectedExcerptOccurrences = nil
        try remote.applyServerUserContentMutation(.projectSection(webRecord))
        XCTAssertEqual(try remote.readerEvidence(codeVersion: version)[101]?[remoteFolder.id]?.occurrences,
                       [firstQuote: [1, 2, 90, 150]])

        webRecord.selectedExcerpts = ["Fresh words"]
        webRecord.selectedExcerptOccurrences = ["Fresh words": [0]]
        webRecord.selectionResetAt = webRecord.updatedAt
        XCTAssertEqual(UserContentMergeResolver.plan(incomingServerMutations: [.projectSection(webRecord)],
            localCandidates: [webRecord.id: olderQueuedSelection]).decisions.first?.action, .applyServer)
        try remote.applyServerUserContentMutation(.projectSection(webRecord))
        XCTAssertEqual(try remote.readerEvidence(codeVersion: version)[101]?[remoteFolder.id],
                       ReaderEvidenceText(excerpts: ["Fresh words"], occurrences: ["Fresh words": [0]]))

        let manualTombstone = ServerProjectSectionRecord(id: webRecord.id + ":manual", userID: webRecord.userID,
            codeVersion: webRecord.codeVersion, folderClientID: webRecord.folderClientID, folderType: webRecord.folderType,
            localFolderID: webRecord.localFolderID, sectionID: webRecord.sectionID, scope: "manual",
            updatedAt: webRecord.updatedAt, deletedAt: webRecord.updatedAt)
        try remote.applyServerUserContentMutation(.projectSection(manualTombstone))
        XCTAssertEqual(try remote.readerEvidence(codeVersion: version)[101]?[remoteFolder.id],
                       ReaderEvidenceText(excerpts: ["Fresh words"], occurrences: ["Fresh words": [0]]))

        // A device can add a new quote while offline after the remote membership
        // was deleted. The next reset snapshot keeps only that pending action.
        let addedQuote = "New local words"
        try remote.saveSelection([101: [addedQuote]], toProject: remoteFolder.id, clientID: remoteFolder.clientID,
                                 codeVersion: version, occurrences: [101: [addedQuote: [1]]])
        webRecord.selectionResetAt = webRecord.updatedAt.addingTimeInterval(-10)
        webRecord.selectedExcerpts = ["Server words"]
        webRecord.selectedExcerptOccurrences = ["Server words": [0]]
        try remote.applyServerUserContentMutation(.projectSection(webRecord))
        let postReset = try XCTUnwrap(remote.readerEvidence(codeVersion: version)[101]?[remoteFolder.id])
        XCTAssertEqual(Set(postReset.excerpts), Set(["Server words", addedQuote]))
        XCTAssertEqual(postReset.occurrences, ["Server words": [0], addedQuote: [1]])

        try store.removeSection(101, fromFolder: first, codeVersion: version)
        try store.addSection(101, toFolder: first, codeVersion: version, selectedExcerpts: excerpts[101] ?? [])
        XCTAssertEqual(try store.evidenceReferences(inFolder: first).first(where: { $0.sectionID == 101 })?.selectedExcerpts, excerpts[101])
        XCTAssertEqual(try store.readerEvidence(codeVersion: version)[101]?[first], ReaderEvidenceText(excerpts: [firstQuote]))
    }

    func testSavingEvidenceRequiresDestinationAndAtomicallyCreatesOneBookmarkWithManyMemberships() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-folder-save-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: databaseURL.path + suffix)
            }
        }

        let store = try UserDataStore(databaseURL: databaseURL)
        let codeVersion = UserContentSyncCodeVersion.localNYC2022
        let firstFolderID = try store.createFolder(
            name: "Egress",
            address: "",
            description: "Reusable research",
            colorHex: CodeFolder.defaultColorHex,
            folderType: .reference,
            codeVersion: codeVersion
        )
        let secondFolderID = try store.createFolder(
            name: "Accessibility",
            address: "",
            description: "",
            colorHex: CodeFolder.defaultColorHex,
            folderType: .reference,
            codeVersion: codeVersion
        )

        XCTAssertThrowsError(try store.saveSection(705, toFolderIDs: [], codeVersion: codeVersion))
        XCTAssertFalse(try store.isBookmarked(sectionID: 705, codeVersion: codeVersion))

        try store.saveSection(
            705,
            toFolderIDs: [firstFolderID, secondFolderID],
            codeVersion: codeVersion
        )

        XCTAssertTrue(try store.isBookmarked(sectionID: 705, codeVersion: codeVersion))
        XCTAssertEqual(try store.bookmarkCount(codeVersion: codeVersion), 1)
        XCTAssertEqual(
            Set(try store.folderMembership(codeVersion: codeVersion)[705] ?? []),
            [firstFolderID, secondFolderID]
        )

        let queued = try store.pendingSyncQueueItems(limit: 50)
        XCTAssertEqual(
            queued.filter { $0.entityType == .bookmark && $0.operationType == .upsert }.count,
            1
        )
        XCTAssertEqual(
            queued.filter { $0.entityType == .folderSection && $0.operationType == .upsert }.count,
            2
        )
    }

    func testImmediateSaveRemainsUnassignedUntilProjectFollowUp() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-immediate-save-follow-up-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: databaseURL.path + suffix)
            }
        }

        let store = try UserDataStore(databaseURL: databaseURL)
        let codeVersion = UserContentSyncCodeVersion.localNYC2022
        let projectID = try store.createFolder(
            name: "Acceptance Project",
            address: "",
            description: "",
            colorHex: CodeFolder.defaultColorHex,
            folderType: .project,
            codeVersion: codeVersion
        )
        let sectionID: Int64 = 1_011

        try store.toggleBookmark(sectionID: sectionID, codeVersion: codeVersion)

        XCTAssertTrue(try store.isBookmarked(sectionID: sectionID, codeVersion: codeVersion))
        XCTAssertEqual(try store.bookmarkCount(codeVersion: codeVersion), 1)
        XCTAssertNil(try store.folderMembership(codeVersion: codeVersion)[sectionID])

        try store.saveSection(sectionID, toFolderIDs: [projectID], codeVersion: codeVersion)

        XCTAssertTrue(try store.isBookmarked(sectionID: sectionID, codeVersion: codeVersion))
        XCTAssertEqual(try store.bookmarkCount(codeVersion: codeVersion), 1)
        XCTAssertEqual(try store.folderMembership(codeVersion: codeVersion)[sectionID], [projectID])
    }

    func testSavedRemovalUndoRestoresMembershipsWithoutReplacingNewerWork() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("saved-undo-\(UUID().uuidString).sqlite")
        defer { for suffix in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        let store = try UserDataStore(databaseURL: url)
        let version = UserContentSyncCodeVersion.localNYC2022
        let a = try store.createFolder(name: "A", address: "", description: "", colorHex: CodeFolder.defaultColorHex, folderType: .project, codeVersion: version)
        let b = try store.createFolder(name: "B", address: "", description: "", colorHex: CodeFolder.defaultColorHex, folderType: .project, codeVersion: version)
        try store.saveSection(1026, toFolderIDs: [a], codeVersion: version)
        try store.saveNote(sectionID: 1026, codeVersion: version, body: "Original note")
        let removal = SavedPassageRemoval(sectionID: 1026, codeVersion: version, folderIDs: [a], sessionID: UUID())
        try store.toggleBookmark(sectionID: 1026, codeVersion: version)
        XCTAssertFalse(try store.isBookmarked(sectionID: 1026, codeVersion: version))
        XCTAssertTrue(try store.folderMembership(codeVersion: version)[1026, default: []].isEmpty)
        try store.saveSection(1026, toFolderIDs: [b], codeVersion: version)
        try store.saveNote(sectionID: 1026, codeVersion: version, body: "Newer note")
        try removal.restore(in: store)
        try removal.restore(in: store)
        XCTAssertEqual(Set(try store.folderMembership(codeVersion: version)[1026] ?? []), [a, b])
        XCTAssertEqual(try store.noteBody(sectionID: 1026, codeVersion: version), "Newer note")
        XCTAssertEqual(try store.bookmarkCount(codeVersion: version), 1)
        try store.toggleBookmark(sectionID: 1026, codeVersion: version)
        try store.deleteFolder(id: a, codeVersion: version)
        try removal.restore(in: store)
        XCTAssertTrue(try store.isBookmarked(sectionID: 1026, codeVersion: version))
        XCTAssertFalse(try store.allFolders().contains { $0.id == a })
        XCTAssertEqual(try store.noteBody(sectionID: 1026, codeVersion: version), "Newer note")
    }

    func testProjectRemovalUndoPreservesOtherMembershipsAndNotes() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("project-undo-\(UUID().uuidString).sqlite")
        defer { for suffix in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        let store = try UserDataStore(databaseURL: url)
        let version = UserContentSyncCodeVersion.localNYC2022
        let a = try store.createFolder(name: "A", address: "", description: "", colorHex: CodeFolder.defaultColorHex, folderType: .project, codeVersion: version)
        let b = try store.createFolder(name: "B", address: "", description: "", colorHex: CodeFolder.defaultColorHex, folderType: .project, codeVersion: version)
        try store.saveSection(1026, toFolderIDs: [a, b], codeVersion: version)
        let folder = try XCTUnwrap(store.allFolders().first { $0.id == a })
        let excerpt = "A selected part of the passage"
        try store.saveSelection([1026: [excerpt]], toProject: a, clientID: folder.clientID,
                                codeVersion: version, occurrences: [1026: [excerpt: [8, 32]]])
        try store.saveNote(sectionID: 1026, codeVersion: version, body: "Private note")
        let removal = try XCTUnwrap(store.removeSection(1026, fromFolder: a, codeVersion: version))
        XCTAssertEqual(removal, ReaderEvidenceText(excerpts: [excerpt], occurrences: [excerpt: [8, 32]], includesWholeSection: true))
        XCTAssertEqual(Set(try store.folderMembership(codeVersion: version)[1026] ?? []), [b])
        XCTAssertTrue(try store.isBookmarked(sectionID: 1026, codeVersion: version))
        let delete = try XCTUnwrap(try store.pendingSyncQueueItems(limit: 30).first {
            $0.entityType == .folderSection && $0.operationType == .delete
        })
        try store.markSyncQueueItemSynced(id: delete.id)
        var stale = ServerProjectSectionRecord(id: "legacy-project-section", userID: "apple:project-undo",
            codeVersion: UserContentSyncCodeVersion.server(version), folderClientID: folder.clientID,
            folderType: .project, localFolderID: a, sectionID: 1026, scope: nil,
            updatedAt: delete.mutationUpdatedAt.addingTimeInterval(-10), deletedAt: nil)
        stale.selectedExcerpts = [excerpt]
        stale.selectedExcerptOccurrences = [excerpt: [999]]
        try store.applyServerUserContentMutation(.projectSection(stale))
        let references = try store.evidenceReferences(inFolders: [a, b])
        XCTAssertEqual(references[a]?.map(\.sectionID), [])
        XCTAssertEqual(references[b]?.map(\.sectionID), [1026])
        try store.saveSelection([1026: [excerpt]], toProject: a, clientID: folder.clientID,
                                codeVersion: version, occurrences: [1026: [excerpt: [999]]])
        XCTAssertEqual(try store.evidenceReferences(inFolder: a).map(\.sectionID), [1026])
        try store.removeSection(1026, fromFolder: a, codeVersion: version)
        try store.restoreSection(1026, toFolder: a, codeVersion: version, evidence: removal)
        XCTAssertEqual(Set(try store.folderMembership(codeVersion: version)[1026] ?? []), [a, b])
        XCTAssertEqual(try store.readerEvidence(codeVersion: version)[1026]?[a], removal)
        XCTAssertEqual(try store.readerEvidence(codeVersion: version)[1026]?[b], ReaderEvidenceText(excerpts: []))
        XCTAssertEqual(try store.noteBody(sectionID: 1026, codeVersion: version), "Private note")
        XCTAssertEqual(try store.bookmarkCount(codeVersion: version), 1)
    }

    func testProjectEvidenceUndoQueuesAfterTheRemovalForTheSameSection() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("project-evidence-queue-\(UUID().uuidString).sqlite")
        defer { for suffix in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        let store = try UserDataStore(databaseURL: url)
        let version = UserContentSyncCodeVersion.localNYC2022
        let folder = try store.createFolder(name: "Project", address: "", description: "", colorHex: CodeFolder.defaultColorHex,
                                            folderType: .project, codeVersion: version)
        try store.saveSection(10747, toFolderIDs: [folder], codeVersion: version)
        try store.saveSection(10452, toFolderIDs: [folder], codeVersion: version)
        let firstID = UUID().uuidString
        let lastID = UUID().uuidString
        try store.removeSection(10747, fromFolder: folder, codeVersion: version, evidenceRemovalID: firstID)
        let last = try XCTUnwrap(store.removeSection(10452, fromFolder: folder, codeVersion: version, evidenceRemovalID: lastID))
        try store.restoreSection(10452, toFolder: folder, codeVersion: version, evidence: last, evidenceRemovalID: lastID)

        let engine = UserContentSyncEngine(repository: store)
        let saves = try engine.claimNextBatch()
        XCTAssertFalse(saves.isEmpty)
        XCTAssertTrue(saves.items.allSatisfy { $0.payload.values["evidenceRemovalID"] == nil })
        for item in saves.items { try engine.markCompleted(item) }
        let removals = try engine.claimNextBatch()
        XCTAssertEqual(removals.items.map(\.operationType), [.delete, .delete])
        XCTAssertEqual(removals.items.compactMap { $0.payload.values["evidenceRemovalID"] }, [firstID, lastID])
        let firstRemoval = try XCTUnwrap(removals.items.first)
        let lastRemoval = try XCTUnwrap(removals.items.last)
        try engine.markCompleted(firstRemoval)
        try engine.markFailed(lastRemoval, error: URLError(.notConnectedToInternet))
        XCTAssertTrue(try engine.claimNextBatch().isEmpty, "Undo waits for the failed removal to retry.")
        try engine.retryFailedItems()
        let retry = try engine.claimNextBatch()
        XCTAssertEqual(retry.items.map(\.id), [lastRemoval.id])
        for item in retry.items { try engine.markCompleted(item) }

        let undo = try XCTUnwrap(try engine.claimNextBatch().items.first)
        let account = SignedInAccount(appUserID: "apple:evidence-test", appleUserID: "evidence-test",
                                      displayName: "Evidence", signedInAt: Date())
        guard case .projectSection(let wire) = try ServerUserContentMutation(syncQueueItem: undo, account: account) else {
            return XCTFail("Undo must sync a project membership.")
        }
        XCTAssertEqual(wire.evidenceRemovalID, lastID)
        XCTAssertNotNil(wire.evidenceActionAt)
        XCTAssertNil(wire.deletedAt)
        XCTAssertEqual(wire.sectionID, 10452)
        XCTAssertEqual(try store.evidenceReferences(inFolder: folder).map(\.sectionID), [10452])
    }

    func testReplacingFolderMembershipPreservesBookmarkAndRejectsFinalUnlink() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-folder-replace-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: databaseURL.path + suffix)
            }
        }

        let store = try UserDataStore(databaseURL: databaseURL)
        let codeVersion = UserContentSyncCodeVersion.localNYC2022
        let firstFolderID = try store.createFolder(
            name: "Project Alpha",
            address: "1 Centre Street",
            description: "",
            colorHex: CodeFolder.defaultColorHex,
            folderType: .project,
            codeVersion: codeVersion
        )
        let secondFolderID = try store.createFolder(
            name: "Reusable references",
            address: "",
            description: "",
            colorHex: CodeFolder.defaultColorHex,
            folderType: .reference,
            codeVersion: codeVersion
        )

        try store.saveSection(
            1026,
            toFolderIDs: [firstFolderID, secondFolderID],
            codeVersion: codeVersion
        )
        try store.saveSection(1026, toFolderIDs: [secondFolderID], codeVersion: codeVersion)

        XCTAssertTrue(try store.isBookmarked(sectionID: 1026, codeVersion: codeVersion))
        XCTAssertEqual(try store.bookmarkCount(codeVersion: codeVersion), 1)
        XCTAssertEqual(
            Set(try store.folderMembership(codeVersion: codeVersion)[1026] ?? []),
            [secondFolderID]
        )

        XCTAssertThrowsError(try store.saveSection(1026, toFolderIDs: [], codeVersion: codeVersion))
        XCTAssertTrue(try store.isBookmarked(sectionID: 1026, codeVersion: codeVersion))
        XCTAssertEqual(
            Set(try store.folderMembership(codeVersion: codeVersion)[1026] ?? []),
            [secondFolderID]
        )
    }

    func testUpgradeCallToActionUsesStoreKitLocalizedPrice() {
        XCTAssertEqual(
            permitextUpgradeCallToActionTitle(
                isStoreKitTestProActive: false,
                currentPlan: .free,
                proProductDisplayPrice: "$8.99",
                isStoreKitBusy: false
            ),
            "Upgrade to Pro - $8.99/month"
        )
        XCTAssertEqual(
            permitextUpgradeCallToActionTitle(
                isStoreKitTestProActive: false,
                currentPlan: .free,
                proProductDisplayPrice: nil,
                isStoreKitBusy: true
            ),
            "Starting Apple purchase..."
        )
    }

    func testFreeUpgradeCallToActionIgnoresStaleActiveSandboxState() {
        XCTAssertEqual(
            permitextUpgradeCallToActionTitle(
                isStoreKitTestProActive: true,
                currentPlan: .free,
                proProductDisplayPrice: "$20.00",
                isStoreKitBusy: false
            ),
            "Upgrade to Pro - $20.00/month"
        )
    }

    func testForegroundAppleEntitlementRefreshRunsBeforeContentSyncThrottle() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/ViewModels/CodeLibraryViewModel.swift"),
            encoding: .utf8
        )
        let foreground = try XCTUnwrap(source.range(of: "func performForegroundAccountSyncIfNeeded()"))
        let nextMethod = try XCTUnwrap(source.range(of: "func refreshContentTrash()", range: foreground.upperBound..<source.endIndex))
        let body = source[foreground.upperBound..<nextMethod.lowerBound]
        XCTAssertTrue(body.contains("currentEntitlementSource.isAppleManagedSubscription && !isStoreKitBusy"))
        let refresh = try XCTUnwrap(body.range(of: "await refreshStoreKitEntitlements()"))
        let throttle = try XCTUnwrap(body.range(of: "recordSyncActivity(returning: true)"))
        XCTAssertLessThan(refresh.lowerBound, throttle.lowerBound)
    }

    func testStoreKitPurchaseUsesPurchaseActionWithSafeTransactionPreflight() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/SettingsView.swift"),
            encoding: .utf8
        )
        let appSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/PermitextApp.swift"),
            encoding: .utf8
        )
        let storeKitSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Models/CodeModels.swift"),
            encoding: .utf8
        )
        let viewModelSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/ViewModels/CodeLibraryViewModel.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(settingsSource.contains("@Environment(\\.purchase) private var purchase"))
        XCTAssertTrue(settingsSource.contains("acceptedPolicyVersions: policiesAccepted"))
        XCTAssertTrue(settingsSource.contains("Toggle(\"I have reviewed and agree to the current policies.\""))
        XCTAssertTrue(settingsSource.contains(".manageSubscriptionsSheet(isPresented: $isPresented)"))
        XCTAssertTrue(settingsSource.contains(".alert(\"Manage sandbox subscription\", isPresented: $isPresented)"))
        XCTAssertTrue(settingsSource.contains("Settings → Developer → Sandbox Apple Account → Manage"))
        XCTAssertTrue(settingsSource.contains("library.isStoreKitTestTransaction && library.storeKitTransactionEnvironment?.lowercased() == \"sandbox\""))
        XCTAssertEqual(settingsSource.components(separatedBy: "AppleSubscriptionManagementButton(isSandbox: isStoreKitSandboxSubscription)").count - 1, 2)
        XCTAssertFalse(settingsSource.contains("https://apps.apple.com/account/subscriptions"))
        XCTAssertTrue(appSource.contains("ProSubscriptionStoreView()"))
        XCTAssertTrue(viewModelSource.contains("try await storeKitSubscriptionService.prepareForPurchase()"))
        XCTAssertTrue(viewModelSource.contains("accountBackendClient.recordPolicyAcceptance("))
        XCTAssertTrue(viewModelSource.contains("platform: \"ios\""))
        XCTAssertTrue(viewModelSource.contains("let appAccountToken = try await accountBackendClient.appleBillingAccountToken(account: purchasingAccount)"))
        XCTAssertTrue(viewModelSource.contains("let purchaseResult = try await purchaseAction("))
        XCTAssertTrue(viewModelSource.contains("options: [.appAccountToken(appAccountToken)]"))
        XCTAssertTrue(viewModelSource.contains("for attempt in 1...2"))

        let backendVerificationStart = try XCTUnwrap(
            viewModelSource.range(of: "case .requiresBackendVerification:")
        )
        let backendVerificationEnd = try XCTUnwrap(
            viewModelSource.range(
                of: "private func storeKitTokenKey",
                range: backendVerificationStart.upperBound..<viewModelSource.endIndex
            )
        )
        let backendVerificationSource = String(
            viewModelSource[backendVerificationStart.lowerBound..<backendVerificationEnd.lowerBound]
        )
        let clearOrApplyBackendResult = try XCTUnwrap(
            backendVerificationSource.range(of: "applyBackendEntitlement(entitlement)")
        )
        let requireActiveBackendPro = try XCTUnwrap(
            backendVerificationSource.range(of: "guard let entitlement, entitlement.grantsPro()")
        )
        XCTAssertLessThan(clearOrApplyBackendResult.lowerBound, requireActiveBackendPro.lowerBound)

        let purchaseLoopStart = try XCTUnwrap(viewModelSource.range(of: "for attempt in 1...2"))
        let policyAcceptanceStart = try XCTUnwrap(
            viewModelSource.range(
                of: "accountBackendClient.recordPolicyAcceptance(",
                range: viewModelSource.startIndex..<purchaseLoopStart.lowerBound
            )
        )
        XCTAssertLessThan(policyAcceptanceStart.lowerBound, purchaseLoopStart.lowerBound)
        let purchaseInvocationStart = try XCTUnwrap(
            viewModelSource.range(
                of: "let purchaseResult = try await purchaseAction(",
                range: purchaseLoopStart.upperBound..<viewModelSource.endIndex
            )
        )
        let immediatePurchaseGuards = String(
            viewModelSource[purchaseLoopStart.lowerBound..<purchaseInvocationStart.lowerBound]
        )
        XCTAssertTrue(immediatePurchaseGuards.contains("signedInAccount?.appUserID == purchasingAccount.appUserID"))
        XCTAssertTrue(immediatePurchaseGuards.contains("guard isProSubscriptionStorePresented else { return }"))
        XCTAssertTrue(immediatePurchaseGuards.contains("if currentPlan == .pro"))
        XCTAssertFalse(settingsSource.contains("SubscriptionStoreView(groupID:"))
        XCTAssertFalse(appSource.contains("@Environment(\\.purchase)"))
        XCTAssertFalse(storeKitSource.contains("product.purchase()"))

        let preflightStart = try XCTUnwrap(storeKitSource.range(of: "func prepareForPurchase()"))
        let purchaseStart = try XCTUnwrap(
            storeKitSource.range(
                of: "func snapshot(after result: Product.PurchaseResult)",
                range: preflightStart.upperBound..<storeKitSource.endIndex
            )
        )
        let preflightSource = String(storeKitSource[preflightStart.lowerBound..<purchaseStart.lowerBound])
        XCTAssertTrue(preflightSource.contains("drainInactiveUnfinishedTransactions()"))

        let updatesStartForSafety = try XCTUnwrap(storeKitSource.range(of: "func transactionUpdates()"))
        let activeFinishStart = try XCTUnwrap(
            storeKitSource.range(
                of: "func finishActiveProTransactions()",
                range: updatesStartForSafety.upperBound..<storeKitSource.endIndex
            )
        )
        let updatesSource = String(
            storeKitSource[updatesStartForSafety.lowerBound..<activeFinishStart.lowerBound]
        )
        XCTAssertTrue(updatesSource.contains("case .unverified:"))
        XCTAssertTrue(updatesSource.contains("inactiveKnownTransaction(from: result)"))
        XCTAssertFalse(updatesSource.contains("case .unverified(let transaction"))

        let cleanupStart = try XCTUnwrap(storeKitSource.range(of: "private nonisolated func inactiveKnownTransaction"))
        let productLoaderStart = try XCTUnwrap(
            storeKitSource.range(
                of: "private func proProducts()",
                range: cleanupStart.upperBound..<storeKitSource.endIndex
            )
        )
        let cleanupSource = String(storeKitSource[cleanupStart.lowerBound..<productLoaderStart.lowerBound])
        XCTAssertTrue(cleanupSource.contains("case .unverified(let unverifiedTransaction, _)"))
        XCTAssertTrue(cleanupSource.contains("shouldFinishInactiveTransaction"))
        XCTAssertTrue(cleanupSource.contains("finishBarrier.finishOnce(transactionID: transaction.id)"))
        XCTAssertTrue(cleanupSource.contains("for pass in 1...StoreKitTransactionDrainPolicy.maximumPasses"))
        XCTAssertTrue(cleanupSource.contains("let inactiveTransactions = await inactiveUnfinishedTransactions()"))
        XCTAssertTrue(cleanupSource.contains("guard !inactiveTransactions.isEmpty else { return true }"))
        XCTAssertTrue(cleanupSource.contains("try await Task.sleep"))
        XCTAssertTrue(cleanupSource.contains("afterCompletedPass: pass"))
        XCTAssertTrue(cleanupSource.contains("return await inactiveUnfinishedTransactions().isEmpty"))
        XCTAssertTrue(cleanupSource.contains("private func inactiveUnfinishedTransactions()"))
        XCTAssertTrue(cleanupSource.contains("for await verification in Transaction.unfinished"))
        XCTAssertFalse(storeKitSource.contains("completedTransactionIDs"))
        XCTAssertTrue(preflightSource.contains("inactiveTransactionQueueDidNotSettle"))

        XCTAssertTrue(viewModelSource.contains("let retryPreflightSnapshot = try await storeKitSubscriptionService.prepareForPurchase()"))
        XCTAssertTrue(settingsSource.contains("subscribeButtonBackgroundColor"))
        XCTAssertTrue(settingsSource.contains("colorScheme == .dark ? Color.white.opacity(0.96) : Color.appChrome"))

        let restoreStart = try XCTUnwrap(storeKitSource.range(of: "func restorePurchases()"))
        let updatesStart = try XCTUnwrap(
            storeKitSource.range(
                of: "func transactionUpdates()",
                range: restoreStart.upperBound..<storeKitSource.endIndex
            )
        )
        let restoreSource = String(storeKitSource[restoreStart.lowerBound..<updatesStart.lowerBound])
        XCTAssertTrue(restoreSource.contains("try await AppStore.sync()"))
        XCTAssertFalse(restoreSource.contains("try? await AppStore.sync()"))

        let storeKitActorStart = try XCTUnwrap(storeKitSource.range(of: "actor StoreKitSubscriptionService"))
        let storeKitActorEnd = try XCTUnwrap(
            storeKitSource.range(
                of: "enum BookmarkSortMode",
                range: storeKitActorStart.upperBound..<storeKitSource.endIndex
            )
        )
        let storeKitActorSource = String(
            storeKitSource[storeKitActorStart.lowerBound..<storeKitActorEnd.lowerBound]
        )
        XCTAssertFalse(storeKitActorSource.contains("LocalEntitlementService.setVerifiedPlan"))
    }

    func testAppleRefundRequestUsesVerifiedActiveTransactionAndNativePresentation() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/SettingsView.swift"),
            encoding: .utf8
        )
        let storeKitSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Models/CodeModels.swift"),
            encoding: .utf8
        )
        let viewModelSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/ViewModels/CodeLibraryViewModel.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(settingsSource.contains("Text(\"Request Refund from Apple\")"))
        XCTAssertTrue(settingsSource.contains("StoreKit.Transaction.beginRefundRequest("))
        XCTAssertTrue(settingsSource.contains("$0.activationState == .foregroundActive"))
        XCTAssertTrue(settingsSource.contains(".accessibilityIdentifier(\"request-apple-refund\")"))
        XCTAssertTrue(settingsSource.contains("Capsule(style: .continuous)"))
        XCTAssertTrue(settingsSource.contains("library.prepareAppleRefundRequest()"))
        XCTAssertTrue(settingsSource.contains("Opening the form does not cancel the subscription or issue a refund"))
        XCTAssertTrue(viewModelSource.contains("currentPlan == .pro && accountAuthorizedStoreKitPlan == .pro"))
        XCTAssertTrue(viewModelSource.contains("storeKitSubscriptionService.activeProTransactionIDForRefund()"))
        XCTAssertTrue(viewModelSource.contains("Apple received the refund request"))
        XCTAssertTrue(viewModelSource.contains("handleAppleRefundRequestPresentationFailure"))

        let refundLookupStart = try XCTUnwrap(
            storeKitSource.range(of: "func activeProTransactionIDForRefund()")
        )
        let updatesStart = try XCTUnwrap(
            storeKitSource.range(
                of: "func transactionUpdates()",
                range: refundLookupStart.upperBound..<storeKitSource.endIndex
            )
        )
        let refundLookupSource = String(
            storeKitSource[refundLookupStart.lowerBound..<updatesStart.lowerBound]
        )
        XCTAssertTrue(refundLookupSource.contains("Transaction.currentEntitlements"))
        XCTAssertTrue(refundLookupSource.contains("case .verified(let transaction)"))
        XCTAssertTrue(refundLookupSource.contains("isActiveProTransaction(transaction)"))
        XCTAssertFalse(refundLookupSource.contains("case .unverified"))
    }

    func testPendingSaveSurvivesRelaunchWithEditionAndAccountIsolation() throws {
        let defaults = isolatedEntitlementDefaults()
        let now = Date(timeIntervalSince1970: 1000)
        let intent = PendingProSaveIntent(sectionID: 123, codeVersion: "nyc-1968",
            accountID: "account-a", expiresAt: now.addingTimeInterval(7200))
        PendingProSaveIntent.store(intent, defaults: defaults)
        let restored = try XCTUnwrap(PendingProSaveIntent.load(defaults: defaults, now: now))
        XCTAssertEqual(restored, intent)
        XCTAssertTrue(restored.permits(accountID: "account-a", now: now))
        XCTAssertFalse(restored.permits(accountID: "account-b", now: now))
        XCTAssertFalse(restored.permits(accountID: nil, now: now))
        XCTAssertNil(PendingProSaveIntent.load(defaults: defaults, now: now.addingTimeInterval(7200)))
        XCTAssertNil(defaults.data(forKey: PendingProSaveIntent.defaultsKey))
    }

    func testPendingSaveCancellationAndInvalidDataDoNotReplay() {
        let defaults = isolatedEntitlementDefaults()
        let intent = PendingProSaveIntent(sectionID: 456, codeVersion: "nyc-2022",
            accountID: nil, expiresAt: Date().addingTimeInterval(7200))
        PendingProSaveIntent.store(intent, defaults: defaults)
        PendingProSaveIntent.store(nil, defaults: defaults)
        XCTAssertNil(PendingProSaveIntent.load(defaults: defaults))
        defaults.set(Data("invalid".utf8), forKey: PendingProSaveIntent.defaultsKey)
        XCTAssertNil(PendingProSaveIntent.load(defaults: defaults))
        XCTAssertNil(defaults.data(forKey: PendingProSaveIntent.defaultsKey))
    }

    @MainActor
    func testRestoreCancellationIsDistinctFromFailure() {
        let canceled = "Restore canceled. Your current access is unchanged."
        XCTAssertEqual(CodeLibraryViewModel.restoreFailureMessage(for: StoreKitError.userCancelled), canceled)
        XCTAssertEqual(CodeLibraryViewModel.restoreFailureMessage(for: CancellationError()), canceled)
        XCTAssertEqual(CodeLibraryViewModel.restoreFailureMessage(for: NSError(domain: SKErrorDomain, code: SKError.paymentCancelled.rawValue)), canceled)
        XCTAssertNotEqual(CodeLibraryViewModel.restoreFailureMessage(for: URLError(.notConnectedToInternet)), canceled)
    }

    @MainActor
    func testCanceledAccountFlowLeavesReadingAvailableAndDoesNotPresentPurchase() async {
        let defaults = isolatedEntitlementDefaults()
        let library = CodeLibraryViewModel(
            continuityStore: ContinuityStore(defaults: defaults),
            readerThemeStore: ReaderThemeStore(defaults: defaults),
            preferencesDefaults: defaults,
            entitlementService: LocalEntitlementService(defaults: defaults),
            loadsInitialContent: false,
            loadsPersistedAccount: false,
            ownsAccountSync: false
        )
        XCTAssertFalse(library.requireSavedWorkAccess())
        XCTAssertNotNil(library.entitlementPrompt)
        library.requestClerkAuthentication()
        await library.handleClerkAuthenticationFinished(clerk: nil)
        XCTAssertNil(library.entitlementPrompt)
        XCTAssertNil(library.signedInAccount)
        XCTAssertFalse(library.isProSubscriptionStorePresented)
        XCTAssertEqual(library.currentPlan, .free)
        XCTAssertNil(library.accountAuthenticationCompletionID)
    }

    @MainActor
    func testClosingUpgradeClearsBlockedActionWithoutChangingFreeAccess() {
        let defaults = isolatedEntitlementDefaults()
        let library = CodeLibraryViewModel(
            continuityStore: ContinuityStore(defaults: defaults),
            readerThemeStore: ReaderThemeStore(defaults: defaults),
            preferencesDefaults: defaults,
            entitlementService: LocalEntitlementService(defaults: defaults),
            loadsInitialContent: false,
            loadsPersistedAccount: false,
            ownsAccountSync: false
        )
        XCTAssertFalse(library.requireProjectAccess())
        library.isProSubscriptionStorePresented = true
        library.dismissProSubscriptionStore()
        XCTAssertFalse(library.isProSubscriptionStorePresented)
        XCTAssertNil(library.entitlementPrompt)
        XCTAssertEqual(library.currentPlan, .free)
    }

    func testClerkAuthenticationRequiresFreshSessionAndSignsOutLocallyFirst() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/PermitextApp.swift"),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/SettingsView.swift"),
            encoding: .utf8
        )
        let bookmarksSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/BookmarksView.swift"),
            encoding: .utf8
        )
        let viewModelSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/ViewModels/CodeLibraryViewModel.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(appSource.contains("PermitextAuthenticationView(clerk: clerk, createsAccount:"))
        XCTAssertTrue(appSource.contains(".onChange(of: clerk?.isAuthFlowComplete)"))
        XCTAssertTrue(appSource.contains("guard clerk.session == nil"))
        XCTAssertFalse(appSource.contains("AuthView(mode:"))
        XCTAssertTrue(appSource.contains("clerk.auth.signIn(address)"))
        XCTAssertTrue(appSource.contains("clerk.auth.signUp(emailAddress: address)"))
        XCTAssertTrue(appSource.contains("Clerk.clearAllKeychainItemsAndWait()"))
        XCTAssertFalse(appSource.contains("try? await clerk.auth.signOut()"))
        XCTAssertTrue(settingsSource.contains("await library.signOut(clerk: clerk)"))
        XCTAssertFalse(bookmarksSource.contains("@Environment(\\.permitextClerk) private var clerk"))
        XCTAssertFalse(bookmarksSource.contains("library.signOut(clerk:"))
        XCTAssertFalse(viewModelSource.contains("while isAccountBusy"))
        XCTAssertFalse(settingsSource.contains("try? await clerk.auth.signOut()"))

        let signOutStart = try XCTUnwrap(viewModelSource.range(of: "func signOut(clerk: Clerk?) async"))
        let convenienceSignOutStart = try XCTUnwrap(
            viewModelSource.range(
                of: "func signOut()",
                range: signOutStart.upperBound..<viewModelSource.endIndex
            )
        )
        let signOutSource = String(viewModelSource[signOutStart.lowerBound..<convenienceSignOutStart.lowerBound])
        let localSignOut = try XCTUnwrap(signOutSource.range(of: "completeLocalSignOut()"))
        let providerSignOut = try XCTUnwrap(signOutSource.range(of: "clerk.auth.signOut()"))
        XCTAssertLessThan(localSignOut.lowerBound, providerSignOut.lowerBound)
        XCTAssertFalse(signOutSource.contains("try? await clerk.auth.signOut()"))

        let reconcileStart = try XCTUnwrap(viewModelSource.range(of: "func reconcileClerkSessionIfNeeded"))
        let completeSignInStart = try XCTUnwrap(
            viewModelSource.range(
                of: "private func completeClerkBackendSignIn",
                range: reconcileStart.upperBound..<viewModelSource.endIndex
            )
        )
        let reconcileSource = String(viewModelSource[reconcileStart.lowerBound..<completeSignInStart.lowerBound])
        XCTAssertTrue(reconcileSource.contains("Clerk.clearAllKeychainItemsAndWait()"))
        XCTAssertFalse(reconcileSource.contains("completeClerkBackendSignIn(session: session, linkFrom: nil)"))
    }

    func testClerkCallbackSupportsColdPasswordlessEmailAndFreshBackendExchange() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let infoURL = projectRoot.appendingPathComponent("permitext/Info.plist")
        let infoData = try Data(contentsOf: infoURL)
        let info = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any]
        )
        let urlTypes = try XCTUnwrap(info["CFBundleURLTypes"] as? [[String: Any]])
        let registeredSchemes = urlTypes.flatMap { entry in
            entry["CFBundleURLSchemes"] as? [String] ?? []
        }
        XCTAssertTrue(registeredSchemes.contains("com.randycodex.permitext"))

        XCTAssertTrue(
            ClerkCallbackRoutingPolicy.matches(
                URL(string: "com.randycodex.permitext://callback?flow_id=flow&approval_token=token")!,
                configuredRedirectURL: "com.randycodex.permitext://callback"
            )
        )
        XCTAssertFalse(
            ClerkCallbackRoutingPolicy.matches(
                URL(string: "permitext://section/123")!,
                configuredRedirectURL: "com.randycodex.permitext://callback"
            )
        )

        let appSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/PermitextApp.swift"),
            encoding: .utf8
        )
        let viewModelSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/ViewModels/CodeLibraryViewModel.swift"),
            encoding: .utf8
        )

        let openURLStart = try XCTUnwrap(appSource.range(of: ".onOpenURL { url in"))
        let openURLEnd = try XCTUnwrap(
            appSource.range(of: ".onAppear {", range: openURLStart.upperBound..<appSource.endIndex)
        )
        let openURLSource = String(appSource[openURLStart.lowerBound..<openURLEnd.lowerBound])
        let clerkRoute = try XCTUnwrap(openURLSource.range(of: "await library.handleClerkOpenURL(url, clerk: clerk)"))
        let appRoute = try XCTUnwrap(openURLSource.range(of: "library.handleOpenURL(url)"))
        XCTAssertLessThan(clerkRoute.lowerBound, appRoute.lowerBound)
        XCTAssertTrue(appSource.contains("if library.isResumingClerkAuthenticationCallback"))
        XCTAssertTrue(appSource.contains("AuthView()"))

        let callbackStart = try XCTUnwrap(viewModelSource.range(of: "func handleClerkOpenURL"))
        let finishedStart = try XCTUnwrap(
            viewModelSource.range(
                of: "func handleClerkAuthenticationFinished",
                range: callbackStart.upperBound..<viewModelSource.endIndex
            )
        )
        let callbackSource = String(viewModelSource[callbackStart.lowerBound..<finishedStart.lowerBound])
        let attemptRegistration = try XCTUnwrap(callbackSource.range(of: "clerkAuthenticationAttemptID = UUID()"))
        let clerkHandler = try XCTUnwrap(callbackSource.range(of: "try await clerk.handle(url)"))
        XCTAssertLessThan(attemptRegistration.lowerBound, clerkHandler.lowerBound)
        XCTAssertTrue(callbackSource.contains("if clerk.session == nil"))
        XCTAssertTrue(callbackSource.contains("isResumingClerkAuthenticationCallback = true"))
        XCTAssertTrue(callbackSource.contains("else if createdCallbackAttempt"))
        XCTAssertTrue(callbackSource.contains("await handleClerkAuthenticationFinished(clerk: clerk)"))
        XCTAssertFalse(callbackSource.contains("else if !isClerkAuthenticationPresented"))

        let exchangeStart = try XCTUnwrap(viewModelSource.range(of: "private func completeClerkBackendSignIn"))
        let backendCompletionStart = try XCTUnwrap(
            viewModelSource.range(
                of: "private func completeBackendSignIn",
                range: exchangeStart.upperBound..<viewModelSource.endIndex
            )
        )
        let exchangeSource = String(viewModelSource[exchangeStart.lowerBound..<backendCompletionStart.lowerBound])
        XCTAssertTrue(exchangeSource.contains("session.getToken()"))
        XCTAssertTrue(exchangeSource.contains("provider: .clerk"))
        XCTAssertTrue(exchangeSource.contains("sessionToken: sessionToken"))
        XCTAssertTrue(exchangeSource.contains("expectedAccountGeneration == accountMutationGeneration"))
    }

    func testSavedAccountButtonOpensSettingsDirectlyWithoutDuplicateSyncBadges() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let bookmarksSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/BookmarksView.swift"),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/SettingsView.swift"),
            encoding: .utf8
        )

        let accountButtonStart = try XCTUnwrap(bookmarksSource.range(of: "private var accountButton: some View"))
        let nextPropertyStart = try XCTUnwrap(
            bookmarksSource.range(
                of: "\n    }",
                range: accountButtonStart.upperBound..<bookmarksSource.endIndex
            )
        )
        let accountButtonSource = String(bookmarksSource[accountButtonStart.lowerBound..<nextPropertyStart.lowerBound])

        XCTAssertTrue(accountButtonSource.contains("Button {\n            showingSettings = true"))
        XCTAssertTrue(accountButtonSource.contains(".accessibilityLabel(\"Open Account\")"))
        XCTAssertFalse(accountButtonSource.contains("Menu {"))
        XCTAssertFalse(bookmarksSource.contains("Label(library.syncStatusTitle, systemImage: syncStatusSystemImage)"))
        XCTAssertFalse(bookmarksSource.contains("Label(\"Sync: \\(library.syncStatusTitle)\""))
        XCTAssertFalse(bookmarksSource.contains("Label(\"Settings\", systemImage: \"gearshape\")"))
        XCTAssertTrue(settingsSource.contains("CodeMainScreenToolbarTitle(title: screenTitle)"))
        XCTAssertTrue(settingsSource.contains("isSourcesScreen ? \"Active Code Sources\" : \"Settings\""))
        XCTAssertFalse(settingsSource.contains("Label(library.syncStatusTitle, systemImage: syncStatusSystemImage)"))
        XCTAssertTrue(bookmarksSource.contains(".permitextAccountSheet(isPresented: $showingSettings)"))
    }

    func testSettingsSignInButtonMatchesUpgradeButtonStyle() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/SettingsView.swift"),
            encoding: .utf8
        )
        let signInLabelStart = try XCTUnwrap(
            settingsSource.range(of: "Label(\"Sign in or create an account\"")
        )
        let signInButtonEnd = try XCTUnwrap(
            settingsSource.range(
                of: ".disabled(library.isAccountBusy)",
                range: signInLabelStart.upperBound..<settingsSource.endIndex
            )
        )
        let signInButtonSource = String(
            settingsSource[signInLabelStart.lowerBound..<signInButtonEnd.upperBound]
        )

        XCTAssertTrue(signInButtonSource.contains(".foregroundStyle(upgradeButtonForegroundColor)"))
        XCTAssertTrue(signInButtonSource.contains(".background(upgradeButtonBackgroundColor, in: Capsule(style: .continuous))"))
        XCTAssertFalse(signInButtonSource.contains(".foregroundStyle(.white)"))
    }

    func testAccountDeletionRequiresExplicitDisclosureAndReportsCleanupStages() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/SettingsView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(settingsSource.contains("This is permanent and cannot be undone."))
        XCTAssertTrue(settingsSource.contains("per codes will delete"))
        XCTAssertTrue(settingsSource.contains("per codes will not delete"))
        XCTAssertTrue(settingsSource.contains("Type DELETE to confirm"))
        XCTAssertTrue(settingsSource.contains("Manage Apple Subscription"))
        XCTAssertTrue(settingsSource.contains("I understand that deleting per codes does not cancel App Store billing."))
        XCTAssertTrue(settingsSource.contains("Canceling Stripe billing"))
        XCTAssertTrue(settingsSource.contains("Deleting per codes data"))
        XCTAssertTrue(settingsSource.contains("Clearing this device"))
        XCTAssertTrue(settingsSource.contains("Removing per codes sign-in identity"))
        XCTAssertTrue(settingsSource.contains("Retry cleanup"))
        XCTAssertTrue(settingsSource.contains("Contact Support"))
        XCTAssertTrue(settingsSource.contains(".sheet(isPresented: $showsAccountDeleteWarning,"))
        XCTAssertTrue(settingsSource.contains(".presentationDetents([.large])"))
        XCTAssertFalse(settingsSource.contains("try? await clerk.user?.delete()"))
        XCTAssertTrue(settingsSource.contains("guard user.id == account.authProviderUserID"))
        XCTAssertTrue(settingsSource.contains("library.deletedAccountDeviceCleanupNotice"))
    }

    func testSettingsDoesNotExposeWebWorkspaceCard() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/SettingsView.swift"),
            encoding: .utf8
        )

        XCTAssertFalse(settingsSource.contains("webWorkspaceCard"))
        XCTAssertFalse(settingsSource.contains("webWorkspaceURL"))
        XCTAssertFalse(settingsSource.contains("Web Workspace"))
        XCTAssertFalse(settingsSource.contains("Open Permitext Web"))
    }

    func testSettingsReaderControlsOmitTypefaceAndMetricPills() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/SettingsView.swift"),
            encoding: .utf8
        )

        XCTAssertFalse(settingsSource.contains("readerTypefaceRow"))
        XCTAssertFalse(settingsSource.contains("Reader Typeface"))
        XCTAssertFalse(settingsSource.contains("CodeStatPill(value: \"\\(Int(library.readerTheme.fontSize)) pt\""))
        XCTAssertFalse(settingsSource.contains("CodeStatPill(value: \"\\(Int(library.readerTheme.lineSpacing))\""))
    }

    func testContentTrashTransportUsesAuthenticatedRecoveryEndpoint() async throws {
        let host = "trash-\(UUID().uuidString.lowercased()).test"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScopedPermitextURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { ScopedPermitextURLProtocol.removeHandler(for: host); session.invalidateAndCancel() }
        ScopedPermitextURLProtocol.install({ request in
            XCTAssertEqual(request.url?.path, "/content/trash")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: permitextRequestBody(request)) as? [String: Any])
            XCTAssertEqual(object["action"] as? String, "purge")
            XCTAssertEqual(object["id"] as? String, "recovery-id")
            XCTAssertEqual(object["confirmation"] as? String, "DELETE")
            XCTAssertEqual((object["auth"] as? [String: Any])?["accountUserID"] as? String, "trash-owner")
            return (200, Data(#"{"entries":[],"restoredCount":0,"skippedCount":0}"#.utf8))
        }, for: host)
        let client = PermitextBackendClient(transport: PermitextBackendHTTPTransport(baseURL: URL(string: "https://\(host)/")!, session: session))
        let account = SignedInAccount(appUserID: "trash-owner", authProvider: .guest, authProviderUserID: "trash-owner", appleUserID: "", displayName: "Test", signedInAt: Date(), backendSessionToken: "test-token")
        let result = try await client.contentTrash(account: account, action: "purge", id: "recovery-id", confirmation: "DELETE")
        XCTAssertTrue(result.entries.isEmpty)
    }

    @MainActor
    func testBulkDeletionStopsWhenRecoveryBackendIsUnavailable() async throws {
        let defaults = isolatedEntitlementDefaults()
        let account = SignedInAccount(appUserID: "trash-owner", authProvider: .guest, authProviderUserID: "trash-owner", appleUserID: "", displayName: "Test", signedInAt: Date(), backendSessionToken: "test-token")
        let model = CodeLibraryViewModel(continuityStore: ContinuityStore(defaults: defaults), readerThemeStore: ReaderThemeStore(defaults: defaults), preferencesDefaults: defaults,
            entitlementService: LocalEntitlementService(defaults: defaults), accountBackendClient: PermitextBackendClient(transport: LocalPermitextBackendTransport()), loadsInitialContent: false, loadsPersistedAccount: false, initialSignedInAccount: account, ownsAccountSync: false)
        var deleted = false
        await model.performRecoverableSettingsDeletion { deleted = true }
        XCTAssertFalse(deleted)
        XCTAssertNotNil(model.contentTrashMessage)
        XCTAssertFalse(model.isContentTrashBusy)
    }

    @MainActor
    func testClearAllNotesPreservesSavedPassagesAndTagsAcrossCodeVersions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try UserDataStore(databaseURL: directory.appendingPathComponent("notes.sqlite"))
        let versions = [UserContentSyncCodeVersion.localNYC2022, UserContentSyncCodeVersion.localNYCEnactedAdministrative]
        for version in versions {
            try store.toggleBookmark(sectionID: 101, codeVersion: version)
            try store.saveNote(sectionID: 101, codeVersion: version, body: "Recoverable note")
            try store.setTags(["Keep"], sectionID: 101, codeVersion: version)
        }
        let defaults = isolatedEntitlementDefaults()
        let model = CodeLibraryViewModel(userContentRepository: store, continuityStore: ContinuityStore(defaults: defaults), readerThemeStore: ReaderThemeStore(defaults: defaults), preferencesDefaults: defaults, entitlementService: LocalEntitlementService(defaults: defaults), loadsInitialContent: false, loadsPersistedAccount: false, ownsAccountSync: false)
        XCTAssertEqual(model.settingsNoteCount, 2)
        model.clearAllNotes()
        XCTAssertEqual(try store.totalNoteCount(), 0)
        XCTAssertEqual(try store.totalBookmarkCount(), 2)
        for version in versions { XCTAssertEqual(try store.tags(sectionID: 101, codeVersion: version), ["Keep"]) }
        let clears = try store.pendingSyncQueueItems(limit: 100).filter { $0.entityType == .codeVersionUserData && $0.payload.values["scope"] == "notes" }
        XCTAssertEqual(Set(clears.map { UserContentSyncCodeVersion.server($0.payload.codeVersion) }), Set(UserContentSyncCodeVersion.allCanonicalNYC))
    }

    func testSettingsDataAndStorageMatchesWebStructureAndTerminology() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("permitext/Views/SettingsView.swift").path) else {
            throw XCTSkip("Source-layout check runs on the development host; physical devices do not contain repository source files.")
        }
        let settingsSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/SettingsView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(settingsSource.contains("dataAndStorageCard"))
        XCTAssertTrue(settingsSource.contains("case data = \"Data & Storage\""))
        XCTAssertTrue(settingsSource.contains("Text(\"Projects and saved collections\")"))
        XCTAssertTrue(settingsSource.contains("Text(\"No Projects or saved collections yet.\")"))
        XCTAssertFalse(settingsSource.contains("Delete All Projects and Saved Collections"))
        XCTAssertFalse(settingsSource.contains("case .clearProjects:"))
        XCTAssertTrue(settingsSource.contains("Deselect All"))
        XCTAssertTrue(settingsSource.contains("library.deleteFolders(ids: ids)"))
        XCTAssertFalse(settingsSource.contains("projectManagementCard"))
        XCTAssertFalse(settingsSource.contains("savedDataTools"))
        XCTAssertFalse(settingsSource.contains("Projects and References"))
    }

    func testAccountUserDataProfilesNeverExposeSavedPassagesAcrossAccounts() throws {
        let suiteName = "permitext-tests.account-profiles.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-account-profiles-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let profiles = try AccountUserDataProfileStore(
            baseDirectory: directoryURL,
            defaults: defaults
        )
        let codeVersion = UserContentSyncCodeVersion.localNYC2022

        let initialGuestURL = try profiles.databaseURL(accountID: nil)
        let initialGuestStore = try UserDataStore(databaseURL: initialGuestURL)
        try initialGuestStore.toggleBookmark(sectionID: 101, codeVersion: codeVersion)

        let accountAURL = try profiles.databaseURL(
            accountID: "account-a",
            claimCurrentGuestForNewAccount: true
        )
        XCTAssertEqual(accountAURL, initialGuestURL)
        XCTAssertEqual(
            try UserDataStore(databaseURL: accountAURL).bookmarkedSectionIDs(codeVersion: codeVersion),
            [101]
        )

        let signedOutURL = try profiles.databaseURL(accountID: nil)
        XCTAssertNotEqual(signedOutURL, accountAURL)
        XCTAssertTrue(
            try UserDataStore(databaseURL: signedOutURL).bookmarkedSectionIDs(codeVersion: codeVersion).isEmpty
        )

        let accountBURL = try profiles.databaseURL(
            accountID: "account-b",
            claimCurrentGuestForNewAccount: true
        )
        XCTAssertEqual(accountBURL, signedOutURL)
        let accountBStore = try UserDataStore(databaseURL: accountBURL)
        try accountBStore.toggleBookmark(sectionID: 202, codeVersion: codeVersion)

        XCTAssertEqual(
            try UserDataStore(
                databaseURL: profiles.databaseURL(accountID: "account-a")
            ).bookmarkedSectionIDs(codeVersion: codeVersion),
            [101]
        )
        XCTAssertEqual(
            try UserDataStore(
                databaseURL: profiles.databaseURL(accountID: "account-b")
            ).bookmarkedSectionIDs(codeVersion: codeVersion),
            [202]
        )
    }

    func testProfessionalWorkspaceUpgradeCopyOnlyNamesProFeatures() {
        let message = permitextProfessionalWorkspaceRequirementMessage()

        XCTAssertEqual(
            message,
            "Upgrade to Pro to unlock unlimited saved work and notes, Projects, professional exports, and offline access."
        )
        XCTAssertFalse(message.localizedCaseInsensitiveContains("continuity"))
        XCTAssertFalse(message.localizedCaseInsensitiveContains("cross-device sync"))
    }

    func testNYC2022SyncAliasesUseCanonicalServerIdentity() {
        XCTAssertEqual(
            UserContentSyncCodeVersion.server("2022 Construction Codes"),
            UserContentSyncCodeVersion.canonicalNYC2022
        )
        XCTAssertEqual(
            UserContentSyncCodeVersion.server("nyc-2022"),
            UserContentSyncCodeVersion.canonicalNYC2022
        )
        XCTAssertEqual(
            UserContentSyncCodeVersion.local(UserContentSyncCodeVersion.canonicalNYC2022),
            UserContentSyncCodeVersion.localNYC2022
        )
    }

    func testNYCZoningSyncAliasesRemainStableAcrossCorpusDates() {
        XCTAssertEqual(
            UserContentSyncCodeVersion.server("NYC Zoning Resolution — text through 2026-08-13"),
            UserContentSyncCodeVersion.canonicalNYCZoning
        )
        XCTAssertEqual(
            UserContentSyncCodeVersion.server("NYC Zoning Resolution — text through 2026-07-16"),
            UserContentSyncCodeVersion.canonicalNYCZoning
        )
        XCTAssertEqual(
            UserContentSyncCodeVersion.local(UserContentSyncCodeVersion.canonicalNYCZoning),
            UserContentSyncCodeVersion.localNYCZoning
        )
        XCTAssertTrue(UserContentSyncCodeVersion.equivalentLocalVersions(UserContentSyncCodeVersion.canonicalNYCZoning)
            .contains("NYC Zoning Resolution — text through 2026-11-12"))
    }

    @MainActor
    func testAllEditionSearchTiming() async throws {
        let library = CodeLibraryViewModel(preferencesDefaults: isolatedEntitlementDefaults(),
            loadsInitialContent: true, loadsPersistedAccount: false, ownsAccountSync: true)
        for _ in 0..<600 {
            if library.isInitialContentLoaded { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        var coldIdentities: Set<String> = []
        for run in 1...2 {
            let start = Date()
            var first: TimeInterval?
            library.searchAllEditions(query: "concrete")
            for _ in 0..<6000 {
                if first == nil, !library.searchResults.isEmpty {
                    first = Date().timeIntervalSince(start)
                    XCTAssertEqual(library.searchResults.first?.sourceEdition, "2022")
                    print("SEARCH_TIMING run=\(run) firstEdition=\(library.searchResults.first?.sourceEdition ?? "")")
                }
                if !library.isSearchInProgress { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertFalse(library.isSearchInProgress)
            XCTAssertNil(library.allEditionSearchError)
            XCTAssertFalse(library.searchResults.isEmpty)
            let identities = Set(library.searchResults.map(\.searchIdentity))
            if run == 1 { coldIdentities = identities }
            else { XCTAssertEqual(identities, coldIdentities) }
            print("SEARCH_TIMING run=\(run) first=\(first ?? -1) total=\(Date().timeIntervalSince(start)) count=\(library.searchResults.count)")
        }
    }

    @MainActor
    func testAllEditionSearchFindsHistoricalTextWithoutChangingMainReader() async throws {
        let defaults = isolatedEntitlementDefaults()
        let library = CodeLibraryViewModel(preferencesDefaults: defaults,
            loadsInitialContent: true, loadsPersistedAccount: false, ownsAccountSync: true)
        for _ in 0..<600 {
            if library.isInitialContentLoaded { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(library.isInitialContentLoaded)
        let current = try XCTUnwrap(library.availableVersions.first {
            UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.canonicalNYC2022
        })
        library.selectedVersionFileName = current.fileName
        library.searchAllEditions(query: "concrete")
        for _ in 0..<600 {
            if !library.isSearchInProgress { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(library.isSearchInProgress)
        XCTAssertEqual(library.selectedVersionFileName, current.fileName)
        XCTAssertTrue(library.searchResults.contains { $0.sourceVersion == current.codeVersion })
        let historical = try XCTUnwrap(library.searchResults.first {
            $0.sourceCodeName?.contains("1968") == true
        })
        let historicalPreview = await library.searchPreview(for: historical, query: "concrete")
        XCTAssertFalse(historicalPreview.isEmpty)
        XCTAssertEqual(Set(library.searchResults.map(\.searchIdentity)).count, library.searchResults.count)
        let reader = library.makeSearchReaderLibrary()
        let opened = await reader.prepareCodeVersionForEvidence(try XCTUnwrap(historical.sourceVersion))
        XCTAssertTrue(opened)
        XCTAssertEqual(library.selectedVersionFileName, current.fileName)
        XCTAssertFalse(reader.ownsAccountSyncForTesting)
        XCTAssertTrue(reader.chapters(for: historical.codeSectionID).contains {
            $0.chapterNumber == historical.chapterNumber
        })

        // Broad searches must hydrate hits beyond the initial preview budget,
        // using the hit's own edition rather than the active Reader edition.
        library.searchAllEditions(query: "fire")
        for _ in 0..<600 {
            if !library.isSearchInProgress { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(library.isSearchInProgress)
        for number in ["27-293", "27-294", "L.L. 1987/032"] {
            let hit = try XCTUnwrap(library.searchResults.first { $0.sectionNumber == number })
            let preview = await library.searchPreview(for: hit, query: "fire")
            XCTAssertFalse(preview.isEmpty, "Missing preview for \(number)")
            XCTAssertTrue(preview.localizedCaseInsensitiveContains("fire"), preview)
        }
        XCTAssertEqual(library.selectedVersionFileName, current.fileName)

        // The owner reported a section-number lookup, not just keyword search.
        // Replace an in-flight broad query and ensure it cannot overwrite the
        // exact historical result after the newer request completes.
        library.searchAllEditions(query: "building")
        library.searchAllEditions(query: "27-598")
        for _ in 0..<600 {
            if !library.isSearchInProgress { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(library.isSearchInProgress)
        XCTAssertNil(library.allEditionSearchError)
        let exact = try XCTUnwrap(library.searchResults.first {
            $0.sectionNumber == "27-598" && $0.sourceCodeName?.contains("1968") == true
        })
        XCTAssertTrue(exact.title.localizedCaseInsensitiveContains("concrete"))
        XCTAssertEqual(exact.sourceVersion, historical.sourceVersion)
        XCTAssertEqual(library.selectedVersionFileName, current.fileName)

        // Prepare the exact historical destination before navigation. The same
        // independent model and validated document must be ready at publication.
        let primaryCodeSection = library.selectedCodeSectionID
        let cachedReader = library.makeSearchReaderLibrary(sourceVersion: exact.sourceVersion)
        XCTAssertTrue(cachedReader.isInitialContentLoaded, "Search must reuse the loaded edition rather than reload its corpus.")
        let cachedTarget = try XCTUnwrap(cachedReader.searchReaderTarget(sectionID: exact.id))
        XCTAssertEqual(cachedTarget.section.sectionNumber, exact.sectionNumber)
        XCTAssertEqual(cachedTarget.chapter.chapterNumber, exact.chapterNumber)
        XCTAssertNil(cachedReader.searchReaderTarget(sectionID: Int64.max))
        let destination = try await PreparedSearchReaderDestination.prepare(
            route: SearchReaderRoute(result: exact), sharedLibrary: library)
        XCTAssertEqual(destination.section.id, exact.id)
        XCTAssertEqual(destination.section.sectionNumber, "27-598")
        XCTAssertEqual(destination.chapter.chapterNumber, exact.chapterNumber)
        XCTAssertEqual(UserContentSyncCodeVersion.server(destination.library.selectedVersion?.codeVersion ?? ""),
                       UserContentSyncCodeVersion.server(try XCTUnwrap(exact.sourceVersion)))
        XCTAssertFalse(destination.library.ownsAccountSyncForTesting)
        XCTAssertEqual(library.selectedVersionFileName, current.fileName)
        XCTAssertEqual(library.selectedCodeSectionID, primaryCodeSection)
        let sourceURL = try XCTUnwrap(destination.library.authoredHTMLStore(for: destination.chapter)
            .chapterURL(chapterNumber: destination.chapter.chapterNumber))
        let nativeRoute = try XCTUnwrap(NativeReaderDocumentStore.shared.cachedRolloutRoute(for: sourceURL))
        let prepared = try XCTUnwrap(NativeReaderDocumentStore.shared.preparedDocumentIfCached(for: nativeRoute))
        let target = try XCTUnwrap(NativeReaderLocationResolver.initialBlockID(in: prepared.document,
            rememberedBlockID: nil, rememberedAnchorID: nil, initialAnchorID: nil,
            initialSectionNumber: destination.section.sectionNumber, initialSectionTitle: destination.section.displayTitle))
        XCTAssertTrue(prepared.displayBlocks.contains { $0.id == target && $0.block.plainText.contains("27-598") })
        let historyDestination = try await PreparedSearchReaderDestination.prepare(
            route: SearchReaderRoute(sectionID: exact.id, sourceVersion: exact.sourceVersion), sharedLibrary: library)
        XCTAssertEqual(historyDestination.section.id, destination.section.id)
        XCTAssertEqual(historyDestination.chapter.id, destination.chapter.id)
        let cancelled = Task { @MainActor in
            try await PreparedSearchReaderDestination.prepare(route: SearchReaderRoute(result: exact), sharedLibrary: library)
        }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            XCTFail("A cancelled preparation must not publish a destination.")
        } catch is CancellationError { }
        let resultIDs = library.searchResults.map(\.searchIdentity)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(library.searchResults.map(\.searchIdentity), resultIDs)
        library.searchAllEditions(query: "building")
        library.searchAllEditions(query: "")
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(library.isSearchInProgress)
        XCTAssertTrue(library.searchResults.isEmpty)
    }

    @MainActor
    func testEveryBundledLibraryChapterResolvesItsOwnPublishedSource() async throws {
        executionTimeAllowance = 120
        let library = CodeLibraryViewModel(preferencesDefaults: isolatedEntitlementDefaults(),
            loadsInitialContent: true, loadsPersistedAccount: false, ownsAccountSync: false)
        for _ in 0..<450 {
            if library.isInitialContentLoaded { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(library.isInitialContentLoaded)
        let versions = library.availableVersions.filter { $0.contentKind == .authored && $0.authoredHTMLBundlePath != nil }
        let expectedBundles: Set<String> = ["2014-construction-codes", "2022-construction-codes", "2025-specialty-codes",
            "2026-enacted-administrative-code", "2026-existing-building-code", "2026-zoning-resolution"]
        XCTAssertEqual(Set(versions.compactMap { $0.authoredHTMLBundlePath?.components(separatedBy: "/").last }), expectedBundles)
        let resourceURL = try XCTUnwrap(Bundle.main.resourceURL)
        let familySlugs = ["BUILDING CODE": "building-code", "GENERAL ADMINISTRATIVE PROVISIONS": "general-administrative-provisions",
            "FUEL GAS CODE": "fuel-gas-code", "PLUMBING CODE": "plumbing-code", "MECHANICAL CODE": "mechanical-code"]
        let prefixes2014 = ["ADMINISTRATIVE PROVISIONS": "ac", "BUILDING CODE": "bc", "FUEL GAS CODE": "fgc",
            "PLUMBING CODE": "pc", "MECHANICAL CODE": "mc"]
        let combinedAppendices = ["FUEL GAS CODE": Set(["A", "B", "C", "D", "E", "F", "G"]),
            "PLUMBING CODE": Set(["A", "B", "C", "D", "E", "F", "G"]), "MECHANICAL CODE": Set(["A", "B", "C"])]
        var chapterCount = 0
        var distinctFiles = Set<String>()
        var sharedAppendixRoutes = 0
        var sharedHTML: [String: String] = [:]
        for version in versions {
            let loaded = await library.prepareCodeVersionForEvidence(version.codeVersion)
            XCTAssertTrue(loaded, version.codeVersion)
            let bundlePath = try XCTUnwrap(version.authoredHTMLBundlePath)
            let bundleName = try XCTUnwrap(bundlePath.components(separatedBy: "/").last)
            let bundleRoot = resourceURL.appendingPathComponent(bundlePath).standardizedFileURL
            let authored = try AuthoredCodeStore(jsonURL: version.fileURL,
                codeID: try XCTUnwrap(version.authoredCodeID), jurisdictionID: try XCTUnwrap(version.jurisdictionID))
            XCTAssertEqual(Set(library.codeSections.map(\.id)), Set(authored.codeSections().map(\.id)), bundleName)
            var visitedChapterIDs = Set<Int64>()
            for family in library.codeSections {
                let chapters = library.chapters(for: family.id)
                XCTAssertEqual(Set(chapters.map(\.id)), Set(authored.chapters(codeSectionID: family.id).map(\.id)), family.name)
                for chapter in chapters {
                    XCTAssertEqual(chapter.codeSectionID, family.id)
                    XCTAssertTrue(visitedChapterIDs.insert(chapter.id).inserted, "Duplicate chapter routing: \(bundleName)/\(chapter.id)")
                    let context = "\(bundleName) / \(family.name) / \(chapter.chapterNumber) / \(chapter.id)"
                    let store = library.authoredHTMLStore(for: chapter)
                    let url = try XCTUnwrap(store.chapterURL(chapterNumber: chapter.chapterNumber), context).standardizedFileURL
                    XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), context)
                    XCTAssertEqual(url.pathExtension, "html", context)
                    XCTAssertEqual(store.readAccessURL()?.standardizedFileURL, bundleRoot, context)
                    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                    XCTAssertGreaterThan((attributes[.size] as? NSNumber)?.intValue ?? 0, 0, context)
                    let number = chapter.chapterNumber
                    let expectedRelativePath: String
                    switch bundleName {
                    case "2014-construction-codes":
                        let prefix = try XCTUnwrap(prefixes2014[family.name], context)
                        expectedRelativePath = "chapters/\(prefix)-\(number).html"
                    case "2022-construction-codes":
                        let slug = try XCTUnwrap(familySlugs[family.name], context)
                        let fileName: String
                        if family.name == "BUILDING CODE" {
                            if ["K1", "K2", "K3"].contains(number) {
                                fileName = "K.html"
                                XCTAssertTrue(PublishedHTMLContentStore.anchors(in: url).contains { $0.sectionNumber == number }, context)
                                sharedAppendixRoutes += 1
                            } else { fileName = "\(number).html" }
                        } else if combinedAppendices[family.name]?.contains(number) == true {
                            fileName = "Appendices.html"
                            let html = try sharedHTML[url.path] ?? String(contentsOf: url, encoding: .utf8)
                            sharedHTML[url.path] = html
                            XCTAssertNotNil(html.range(of: "Appendix\\s+\(NSRegularExpression.escapedPattern(for: number))\\s*:",
                                options: [.regularExpression, .caseInsensitive]), context)
                            sharedAppendixRoutes += 1
                        } else { fileName = "Chapter \(number).html" }
                        expectedRelativePath = "code-sections/\(slug)/chapters/\(fileName)"
                    case "2025-specialty-codes", "2026-enacted-administrative-code":
                        // Stable chapter identity is required where numbering
                        // repeats between code families in the same flat bundle.
                        expectedRelativePath = "chapters/\(chapter.id).html"
                    case "2026-existing-building-code", "2026-zoning-resolution":
                        expectedRelativePath = "chapters/\(number).html"
                    default:
                        XCTFail("Unreviewed publication family: \(bundleName)")
                        continue
                    }
                    XCTAssertEqual(url, bundleRoot.appendingPathComponent(expectedRelativePath).standardizedFileURL, context)
                    distinctFiles.insert(url.path)
                    chapterCount += 1
                }
            }
            XCTAssertEqual(visitedChapterIDs, Set(authored.chapters().map(\.id)), bundleName)
        }
        XCTAssertGreaterThan(chapterCount, 0)
        XCTAssertEqual(sharedAppendixRoutes, 20, "Three Building K routes and 17 reviewed Fuel Gas/Mechanical/Plumbing appendix aliases")
        // Library chapters and indexed native documents are different inventories.
        print("BUNDLED_LIBRARY_ROUTES chapters=\(chapterCount) distinctFiles=\(distinctFiles.count) reviewedSharedAppendixRoutes=\(sharedAppendixRoutes)")
    }

    func testRecentHistoryPreservesEditionIdentityThroughPersistence() throws {
        var current = RecentlyViewedEntry(sectionID: 42, sectionNumber: "1.1", title: "Example",
            chapterTitle: "Administration", codeSectionID: 1, codeSectionName: "Building Code", viewedAt: Date())
        current.sourceVersion = "2022 Construction Codes"
        var historical = current
        historical.sourceVersion = "1968 Building Code"
        XCTAssertNotEqual(current.historyIdentity, historical.historyIdentity)
        let restored = try JSONDecoder().decode([RecentlyViewedEntry].self,
            from: JSONEncoder().encode([current, historical]))
        XCTAssertEqual(restored.map(\.sourceVersion), [current.sourceVersion, historical.sourceVersion])
    }

    func testAuthoredSearchCanRetainAllMatchesBeforeCodeFiltering() throws {
        let version = try XCTUnwrap(
            BundleDatabaseLocator(defaults: isolatedEntitlementDefaults())
                .availableCodeVersions().first {
                    UserContentSyncCodeVersion.server($0.codeVersion) ==
                        UserContentSyncCodeVersion.canonicalNYC2022
                }
        )
        let store = try AuthoredCodeStore(
            jsonURL: version.fileURL,
            codeID: version.authoredCodeID,
            jurisdictionID: version.jurisdictionID
        )
        let limited = store.search(query: "concrete", includeSnippets: false)
        let complete = store.search(query: "concrete", includeSnippets: false, resultLimit: nil)
        XCTAssertEqual(limited.count, 200)
        XCTAssertGreaterThan(complete.count, limited.count)
        XCTAssertEqual(Array(complete.prefix(200)).map(\.id), limited.map(\.id))
        let codeIDs = Set(complete.compactMap(\.codeSectionID))
        XCTAssertGreaterThan(codeIDs.count, 1)
        for codeID in codeIDs {
            let scoped = store.search(query: "concrete", codeSectionID: codeID, includeSnippets: false, resultLimit: nil)
            XCTAssertEqual(Set(scoped.map(\.id)), Set(complete.filter { $0.codeSectionID == codeID }.map(\.id)))
        }
    }

    func testPlumbingFixtureSectionUsesPublishedOfficialTable() throws {
        let version = try XCTUnwrap(
            BundleDatabaseLocator(defaults: isolatedEntitlementDefaults())
                .availableCodeVersions().first {
                UserContentSyncCodeVersion.server($0.codeVersion) ==
                    UserContentSyncCodeVersion.canonicalNYC2022
            }
        )
        let store = try AuthoredCodeStore(
            jsonURL: version.fileURL,
            codeID: version.authoredCodeID,
            jurisdictionID: version.jurisdictionID
        )
        let section = try XCTUnwrap(store.sectionDetail(sectionID: 11_909))
        let tableBlock = try XCTUnwrap(
            section.contentBlocks.first { block in
                block.kind == .table &&
                    block.html?.range(
                        of: #"<ScrollTable\b"#,
                        options: [.regularExpression, .caseInsensitive]
                    ) != nil
            }
        )

        XCTAssertEqual(section.sectionNumber, "403.1")
        XCTAssertTrue(tableBlock.html?.localizedCaseInsensitiveContains("<table") == true)
    }

    func test2014Chapter10TablesLoadOfflineAndUseNativeRenderingPaths() throws {
        let version = try XCTUnwrap(
            BundleDatabaseLocator(defaults: isolatedEntitlementDefaults())
                .availableCodeVersions().first {
                UserContentSyncCodeVersion.server($0.codeVersion) ==
                    UserContentSyncCodeVersion.canonicalNYC2014
            }
        )
        let store = try AuthoredCodeStore(
            jsonURL: version.fileURL,
            codeID: version.authoredCodeID,
            jurisdictionID: version.jurisdictionID
        )

        let occupantLoad = try XCTUnwrap(store.sectionDetail(sectionID: 41_009_379))
        let occupantLoadTable = try XCTUnwrap(
            occupantLoad.tableBlocks.first {
                $0.id == "nyc-2014-table-bc-10-1004-1-1"
            }
        )
        XCTAssertEqual(occupantLoadTable.rowCount, 57)
        XCTAssertEqual(occupantLoadTable.columnCount, 2)
        XCTAssertEqual(occupantLoadTable.cells.count, 114)
        XCTAssertTrue(isNativeSimpleTable(occupantLoadTable))
        XCTAssertFalse(
            occupantLoad.contentBlocks.contains {
                $0.html?.localizedCaseInsensitiveContains("codes.iccsafe.org") == true
            },
            "The bundled Reader must not load ICC at runtime."
        )

        let corridorRating = try XCTUnwrap(store.sectionDetail(sectionID: 41_009_583))
        let corridorRatingTable = try XCTUnwrap(
            corridorRating.tableBlocks.first {
                $0.id == "nyc-2014-table-bc-10-1018-1-1"
            }
        )
        XCTAssertEqual(corridorRatingTable.columnCount, 4)
        XCTAssertTrue(corridorRatingTable.cells.contains { $0.rowSpan == 2 })
        XCTAssertTrue(corridorRatingTable.cells.contains { $0.columnSpan == 2 })
        XCTAssertFalse(isNativeSimpleTable(corridorRatingTable))

        let dualAccess = try XCTUnwrap(store.sectionDetail(sectionID: 41_009_713))
        let dualAccessTable = try XCTUnwrap(
            dualAccess.tableBlocks.first {
                $0.id == "nyc-2014-table-bc-10-1028-10-1"
            }
        )
        let tenThousandRow = try XCTUnwrap(
            dualAccessTable.cells.first { $0.plainText == "10,000" }?.row
        )
        XCTAssertTrue(
            dualAccessTable.cells.contains {
                $0.row == tenThousandRow && $0.plainText == "17"
            },
            "The iOS bundle must retain the official NYC PDF value rather than ICC's erroneous 7."
        )
        XCTAssertFalse(isNativeSimpleTable(dualAccessTable))
    }

    func testConstructionRelatedLocalLawsLoadPreparedChapterSections() throws {
        let version = try XCTUnwrap(
            BundleDatabaseLocator().availableCodeVersions().first {
                $0.fileURL.path.contains("2026-enacted-administrative-code")
            }
        )
        let store = try AuthoredCodeStore(
            jsonURL: version.fileURL,
            codeID: version.authoredCodeID,
            jurisdictionID: version.jurisdictionID
        )
        let localLaws = try XCTUnwrap(store.codeSections().first {
            $0.name.localizedCaseInsensitiveContains("construction-related local laws")
        })
        let chapters = store.chapters(codeSectionID: localLaws.id)
        let firstChapter = try XCTUnwrap(chapters.first)

        XCTAssertEqual(chapters.count, 39)
        XCTAssertFalse(store.sections(chapterID: firstChapter.id).isEmpty)
    }

    func testSyncDeclaresVersionedCrossPlatformCapabilities() throws {
        let request = BackendUserContentPullRequest(
            auth: BackendAuthContext(accountUserID: "test-user", bearerToken: nil),
            since: nil,
            contentMapVersion: 7,
            excludedMutationKinds: UserContentSyncClientPolicy.excludedMutationKinds
        )
        let data = try JSONEncoder().encode(request)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let capabilities = try XCTUnwrap(object["clientCapabilities"] as? [String])
        let excluded = try XCTUnwrap(object["excludedMutationKinds"] as? [String])

        XCTAssertEqual(object["syncSchemaVersion"] as? Int, 2)
        XCTAssertEqual(object["contentMapVersion"] as? Int, 7)
        XCTAssertEqual(excluded, ["workboard"])
        XCTAssertEqual(Set(capabilities), Set(PermitextCapabilityID.allCases.map(\.rawValue)))
        XCTAssertTrue(capabilities.contains("notebook"))
        XCTAssertTrue(capabilities.contains("professional-exports"))
        XCTAssertTrue(capabilities.contains("organization-administration"))
    }

    func testSyncPullPersistsAndReusesServerContentMapVersion() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("checkpoint-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = try UserDataStore(databaseURL: url)
        let defaults = isolatedEntitlementDefaults()
        let checkpointStore = UserContentSyncCheckpointStore(defaults: defaults)
        let account = SignedInAccount(
            appUserID: "apple:content-map-version-test",
            appleUserID: "content-map-version-test",
            displayName: "Content Map Version Test",
            signedInAt: Date()
        )
        checkpointStore.save(
            UserContentSyncCheckpoint(
                accountUserID: account.appUserID,
                backendName: "recording-sync",
                latestEventID: 41,
                contentMapVersion: 6
            )
        )
        let recorder = SyncPullRecorder()
        let engine = UserContentSyncEngine(
            repository: repository,
            backend: RecordingUserContentSyncBackend(
                recorder: recorder,
                returnedContentMapVersion: 7
            ),
            checkpointStore: checkpointStore
        )

        _ = try await engine.pullRemoteChanges(account: account, applySafeChanges: true)
        XCTAssertEqual(engine.checkpoint(account: account)?.contentMapVersion, 7)
        XCTAssertEqual(engine.checkpoint(account: account)?.entitlementFingerprint, "fingerprint-v1")

        _ = try await engine.pullRemoteChanges(account: account, applySafeChanges: true)
        let recordedVersions = await recorder.recordedContentMapVersions()
        XCTAssertEqual(recordedVersions.count, 2)
        XCTAssertEqual(recordedVersions[0], 6)
        XCTAssertEqual(recordedVersions[1], 7)
        let excludedKinds = await recorder.recordedExcludedMutationKinds()
        XCTAssertEqual(excludedKinds.count, 2)
        XCTAssertEqual(excludedKinds[0], ["workboard"])
        XCTAssertEqual(excludedKinds[1], ["workboard"])
    }

    func testAutomaticPullSkipsWhenServerCheckpointIsUnchanged() async throws {
        let defaults = isolatedEntitlementDefaults()
        let checkpointStore = UserContentSyncCheckpointStore(defaults: defaults)
        let account = SignedInAccount(
            appUserID: "apple:checkpoint-skip-test",
            appleUserID: "checkpoint-skip-test",
            displayName: "Checkpoint Skip Test",
            signedInAt: Date()
        )
        checkpointStore.save(
            UserContentSyncCheckpoint(
                accountUserID: account.appUserID,
                backendName: "recording-sync",
                lastSuccessfulPullAt: Date(timeIntervalSince1970: 1_700_000_000),
                latestEventID: 42,
                contentMapVersion: 7,
                entitlementFingerprint: "fingerprint-v1"
            )
        )
        let recorder = SyncPullRecorder(checkpointChanged: false)
        let engine = UserContentSyncEngine(
            repository: nil,
            backend: RecordingUserContentSyncBackend(
                recorder: recorder,
                returnedContentMapVersion: 7,
                returnedEntitlementFingerprint: "fingerprint-v1",
                returnedLatestEventID: 42
            ),
            checkpointStore: checkpointStore
        )

        let report = try await engine.pullRemoteChanges(
            account: account,
            applySafeChanges: true,
            skipIfUnchanged: true
        )

        XCTAssertEqual(report.skippedReason, "No remote changes.")
        XCTAssertEqual(report.pulledCount, 0)
        XCTAssertFalse(report.includesAuthoritativeAccountState)
        let emptyPushReport = try await engine.processPendingWork(account: account)
        XCTAssertEqual(emptyPushReport.attemptedCount, 0)
        XCTAssertFalse(emptyPushReport.includesAuthoritativeAccountState)
        let pullCount = await recorder.recordedPullCount()
        let checkpointCount = await recorder.recordedCheckpointCount()
        XCTAssertEqual(pullCount, 0)
        XCTAssertEqual(checkpointCount, 1)
    }

    func testExplicitSnapshotBypassesUnchangedCheckpointAndCursor() async throws {
        let store = UserContentSyncCheckpointStore(defaults: isolatedEntitlementDefaults())
        let account = SignedInAccount(appUserID: "snapshot", appleUserID: "snapshot", displayName: "Snapshot", signedInAt: Date())
        let recorder = SyncPullRecorder(checkpointChanged: false)
        let backend = RecordingUserContentSyncBackend(recorder: recorder, returnedContentMapVersion: 7, returnedLatestEventID: 20)
        store.save(UserContentSyncCheckpoint(accountUserID: account.appUserID, backendName: backend.name,
            lastSuccessfulPullAt: Date(), latestEventID: 42, contentMapVersion: 7, entitlementFingerprint: "fingerprint-v1"))
        let engine = UserContentSyncEngine(repository: nil, backend: backend, checkpointStore: store)

        _ = try await engine.pullRemoteChanges(account: account, skipIfUnchanged: true, fullSnapshot: true)

        let cursors = await recorder.recordedCursors()
        let checks = await recorder.recordedCheckpointCount()
        let versions = await recorder.recordedContentMapVersions()
        XCTAssertEqual(checks, 0)
        XCTAssertEqual(cursors, [nil])
        XCTAssertEqual(versions, [7])
    }

    func testAutomaticPullRunsWhenServerCheckpointIsChanged() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("checkpoint-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = try UserDataStore(databaseURL: url)
        let defaults = isolatedEntitlementDefaults()
        let checkpointStore = UserContentSyncCheckpointStore(defaults: defaults)
        let account = SignedInAccount(
            appUserID: "apple:checkpoint-change-test",
            appleUserID: "checkpoint-change-test",
            displayName: "Checkpoint Change Test",
            signedInAt: Date()
        )
        checkpointStore.save(
            UserContentSyncCheckpoint(
                accountUserID: account.appUserID,
                backendName: "recording-sync",
                lastSuccessfulPullAt: Date(timeIntervalSince1970: 1_700_000_000),
                latestEventID: 40,
                contentMapVersion: 7,
                entitlementFingerprint: "fingerprint-v1"
            )
        )
        let recorder = SyncPullRecorder(checkpointChanged: true)
        let engine = UserContentSyncEngine(
            repository: repository,
            backend: RecordingUserContentSyncBackend(
                recorder: recorder,
                returnedContentMapVersion: 7,
                returnedEntitlementFingerprint: "fingerprint-v1",
                returnedLatestEventID: 43
            ),
            checkpointStore: checkpointStore
        )

        let report = try await engine.pullRemoteChanges(
            account: account,
            applySafeChanges: true,
            skipIfUnchanged: true
        )

        XCTAssertNil(report.skippedReason)
        XCTAssertTrue(report.includesAuthoritativeAccountState)
        let pullCount = await recorder.recordedPullCount()
        let checkpointCount = await recorder.recordedCheckpointCount()
        XCTAssertEqual(pullCount, 1)
        XCTAssertEqual(checkpointCount, 1)
        XCTAssertEqual(engine.checkpoint(account: account)?.latestEventID, 43)
    }

    func testDatabaseCheckpointSurvivesRelaunchAndSkipsUnchangedPull() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("checkpoint-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let account = SignedInAccount(appUserID: "checkpoint-owner", appleUserID: "checkpoint-owner", displayName: "Test", signedInAt: Date())
        let recorder = SyncPullRecorder(checkpointChanged: false)
        let backend = RecordingUserContentSyncBackend(recorder: recorder, returnedContentMapVersion: 7, returnedLatestEventID: 42)
        do {
            let repository = try UserDataStore(databaseURL: url)
            let engine = UserContentSyncEngine(repository: repository, backend: backend)
            _ = try await engine.pullRemoteChanges(account: account, applySafeChanges: true)
            XCTAssertEqual(engine.checkpoint(account: account)?.latestEventID, 42)
        }
        let reopened = try UserDataStore(databaseURL: url)
        let engine = UserContentSyncEngine(repository: reopened, backend: backend)
        let report = try await engine.pullRemoteChanges(account: account, applySafeChanges: true, skipIfUnchanged: true)
        XCTAssertEqual(report.skippedReason, "No remote changes.")
        let pulls = await recorder.recordedPullCount()
        XCTAssertEqual(pulls, 1)
        try reopened.deleteAllUserData()
        XCTAssertNil(engine.checkpoint(account: account)?.latestEventID)
        let needsPull = await engine.remoteSyncMayHaveChanges(account: account)
        XCTAssertTrue(needsPull)
    }

    func testDatabaseCheckpointsAreScopedAndNeverImportLegacyPreferences() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("checkpoint-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let defaults = isolatedEntitlementDefaults()
        let checkpoint = UserContentSyncCheckpoint(accountUserID: "A", backendName: "server", lastSuccessfulPullAt: Date(), latestEventID: 42)
        UserContentSyncCheckpointStore(defaults: defaults).save(checkpoint)
        do {
            let repository = try UserDataStore(databaseURL: url)
            let store = UserContentSyncCheckpointStore(defaults: defaults, repository: repository)
            XCTAssertNil(store.load(accountUserID: "A", backendName: "server").latestEventID)
            store.save(checkpoint)
            XCTAssertEqual(store.load(accountUserID: "A", backendName: "server").latestEventID, 42)
            XCTAssertNil(store.load(accountUserID: "B", backendName: "server").latestEventID)
            XCTAssertNil(store.load(accountUserID: "A", backendName: "other").latestEventID)
        }
        try FileManager.default.removeItem(at: url)
        let replacement = try UserDataStore(databaseURL: url)
        let store = UserContentSyncCheckpointStore(defaults: defaults, repository: replacement)
        XCTAssertNil(store.load(accountUserID: "A", backendName: "server").latestEventID)
    }

    func testPopulatedCheckpointRelaunchAvoidsFullPayloadAndRecordApplication() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("populated-sync-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let account = SignedInAccount(appUserID: "populated-sync", appleUserID: "populated-sync", displayName: "Test", signedInAt: Date())
        let canonical = UserContentSyncCodeVersion.canonicalNYC2022
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        let mutations: [ServerUserContentMutation] = (1...500).map { section in
            .savedItem(ServerSavedItemRecord(id: "\(account.appUserID):saved:\(canonical):\(section)", userID: account.appUserID, codeVersion: canonical, sectionID: Int64(section), updatedAt: timestamp, deletedAt: nil))
        }
        let recorder = SyncPullRecorder(checkpointChanged: false)
        let backend = RecordingUserContentSyncBackend(recorder: recorder, returnedContentMapVersion: 7, returnedLatestEventID: 500, mutations: mutations)
        do {
            let repository = try UserDataStore(databaseURL: url)
            let engine = UserContentSyncEngine(repository: repository, backend: backend)
            let full = try await engine.pullRemoteChanges(account: account, applySafeChanges: true, skipIfUnchanged: true)
            XCTAssertEqual(full.appliedCount, 500)
        }
        let reopened = try UserDataStore(databaseURL: url)
        let engine = UserContentSyncEngine(repository: reopened, backend: backend)
        let unchanged = try await engine.pullRemoteChanges(account: account, applySafeChanges: true, skipIfUnchanged: true)
        XCTAssertEqual(unchanged.skippedReason, "No remote changes.")
        XCTAssertEqual(unchanged.appliedCount, 0)
        XCTAssertEqual(try reopened.totalBookmarkCount(), 500)
        let pullCount = await recorder.recordedPullCount()
        let probeCount = await recorder.recordedCheckpointCount()
        XCTAssertEqual(pullCount, 1)
        XCTAssertEqual(probeCount, 1)
        let fixtureBytes = try JSONEncoder().encode(mutations).count
        print("PERF08 synthetic fixture: saved=500 mutation_payload_bytes=\(fixtureBytes) full_applied=500 reopen_pull_calls=0 reopen_applied=0 checkpoint_probes=1")
    }

    func testWebPassageAliasesCheckpointRemoveAndUndoIndependently() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("passage-alias-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let account = SignedInAccount(appUserID: "web", appleUserID: "web", displayName: "QA", signedInAt: Date())
        let version = UserContentSyncCodeVersion.canonicalNYC2022
        let repo = try UserDataStore(databaseURL: url)
        let folderID = try repo.createFolder(name: "QA", address: "", description: "", colorHex: CodeFolder.defaultColorHex,
                                             codeVersion: UserContentSyncCodeVersion.localNYC2022)
        let folder = try XCTUnwrap(repo.allFolders().first)
        for item in try repo.pendingSyncQueueItems(limit: 10) { try repo.markSyncQueueItemSynced(id: item.id) }
        func passage(_ quote: String, _ second: Int, deleted: Bool = false) -> ServerUserContentMutation {
            let date = Date(timeIntervalSince1970: Double(1_700_000_000 + second))
            return .projectSection(.init(id: "web:\(quote)", userID: account.appUserID, codeVersion: version,
                folderClientID: folder.clientID, folderType: .project, localFolderID: nil, sectionID: 601,
                scope: nil, updatedAt: date, deletedAt: deleted ? date : nil, selectedExcerpts: [quote]))
        }
        func pull(_ rows: [ServerUserContentMutation], cursor: Int64) async throws {
            let backend = RecordingUserContentSyncBackend(recorder: SyncPullRecorder(), returnedContentMapVersion: 7,
                                                         returnedLatestEventID: cursor, mutations: rows)
            let engine = UserContentSyncEngine(repository: repo, backend: backend)
            _ = try await engine.pullRemoteChanges(account: account, applySafeChanges: true)
            XCTAssertEqual(engine.checkpoint(account: account)?.latestEventID, cursor)
        }
        func excerpts() throws -> Set<String> {
            Set(try repo.folderSectionEvidence(sectionID: 601, folderID: folderID,
                codeVersion: UserContentSyncCodeVersion.localNYC2022)?.excerpts ?? [])
        }
        try repo.applyServerUserContentMutation(passage("B", 2))
        try await pull([passage("A", 1), passage("B", 2)], cursor: 2)
        XCTAssertEqual(try excerpts(), ["A", "B"])
        try await pull([passage("B", 3, deleted: true)], cursor: 3)
        XCTAssertEqual(try excerpts(), ["A"])
        try await pull([passage("A", 4, deleted: true)], cursor: 4)
        XCTAssertEqual(try excerpts(), [])
        try await pull([passage("A", 5)], cursor: 5)
        XCTAssertEqual(try excerpts(), ["A"])
        let deletedAt = Date(timeIntervalSince1970: 1_700_000_006)
        try await pull([.savedItem(.init(id: "global:601", userID: account.appUserID, codeVersion: version,
                                        sectionID: 601, updatedAt: deletedAt, deletedAt: deletedAt))], cursor: 6)
        XCTAssertEqual(try excerpts(), ["A"], "A global tombstone must preserve an independently saved project passage.")
        XCTAssertEqual(try repo.unresolvedSyncQueueCount(), 0)
    }

    func testTransportFailureRemainsVisibleAndRetriesBeyondFiveAttempts() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("retry-sync-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let repo = try UserDataStore(databaseURL: url)
        try repo.toggleBookmark(sectionID: 601, codeVersion: UserContentSyncCodeVersion.localNYC2022)
        let engine = UserContentSyncEngine(repository: repo)
        for _ in 0..<6 {
            let item = try XCTUnwrap(repo.nextSyncQueueItems(limit: 1).first)
            try repo.markSyncQueueItemsInFlight(ids: [item.id])
            try engine.markFailed(item, error: URLError(.timedOut))
            XCTAssertEqual(try engine.unresolvedCount(), 1)
            XCTAssertTrue(try repo.nextSyncQueueItems(limit: 1).isEmpty)
            try repo.prepareSyncQueueForProcessing(now: Date().addingTimeInterval(301))
        }
        let item = try XCTUnwrap(repo.nextSyncQueueItems(limit: 1).first)
        try repo.markSyncQueueItemSynced(id: item.id)
        XCTAssertEqual(try engine.unresolvedCount(), 0)
    }

    func testRegressedServerCursorRetriesFullSnapshotAndPreservesPendingWork() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("restored-server-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = try UserDataStore(databaseURL: url)
        let account = SignedInAccount(appUserID: "restored-server", appleUserID: "restored-server", displayName: "Test", signedInAt: Date())
        let version = UserContentSyncCodeVersion.localNYC2022
        let canonical = UserContentSyncCodeVersion.canonicalNYC2022
        try repository.toggleBookmark(sectionID: 103, codeVersion: version)
        let queued = try XCTUnwrap(repository.pendingSyncQueueItems(limit: 10).first)
        let record = ServerUserContentMutation.savedItem(ServerSavedItemRecord(id: "\(account.appUserID):saved:\(canonical):101", userID: account.appUserID, codeVersion: canonical, sectionID: 101, updatedAt: Date(), deletedAt: nil))
        let recorder = SyncPullRecorder()
        let backend = RecordingUserContentSyncBackend(recorder: recorder, returnedContentMapVersion: 7, returnedLatestEventID: 20, mutations: [record], simulatesRestoredServer: true)
        try repository.saveSyncCheckpoint(UserContentSyncCheckpoint(accountUserID: account.appUserID, backendName: backend.name, lastSuccessfulPullAt: Date(), latestEventID: 100))
        let engine = UserContentSyncEngine(repository: repository, backend: backend)
        _ = try await engine.pullRemoteChanges(account: account, applySafeChanges: true)
        let cursors = await recorder.recordedCursors()
        XCTAssertEqual(cursors, [100, nil])
        XCTAssertTrue(try repository.isBookmarked(sectionID: 101, codeVersion: version))
        XCTAssertTrue(try repository.isBookmarked(sectionID: 103, codeVersion: version))
        XCTAssertTrue(try repository.pendingSyncQueueItems(limit: 10).contains { $0.id == queued.id })
        XCTAssertEqual(engine.checkpoint(account: account)?.latestEventID, 20)
    }

    func testFailedRegressedCursorRecoveryRetainsPreviousCheckpoint() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("failed-recovery-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = try UserDataStore(databaseURL: url)
        let account = SignedInAccount(appUserID: "failed-recovery", appleUserID: "failed-recovery", displayName: "Test", signedInAt: Date())
        let recorder = SyncPullRecorder()
        let backend = RecordingUserContentSyncBackend(recorder: recorder, returnedContentMapVersion: 7, returnedLatestEventID: 20, simulatesRestoredServer: true, fullPullError: URLError(.networkConnectionLost))
        try repository.saveSyncCheckpoint(UserContentSyncCheckpoint(accountUserID: account.appUserID, backendName: backend.name, lastSuccessfulPullAt: Date(), latestEventID: 100))
        let engine = UserContentSyncEngine(repository: repository, backend: backend)
        do {
            _ = try await engine.pullRemoteChanges(account: account, applySafeChanges: true)
            XCTFail("Expected full recovery to fail")
        } catch { XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost) }
        XCTAssertEqual(engine.checkpoint(account: account)?.latestEventID, 100)
        let cursors = await recorder.recordedCursors()
        XCTAssertEqual(cursors, [100, nil])
    }

    func testPartialSyncApplicationReplaysFromOldCursorAfterReopen() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("partial-sync-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let account = SignedInAccount(appUserID: "partial-sync", appleUserID: "partial-sync", displayName: "Test", signedInAt: Date())
        let version = UserContentSyncCodeVersion.canonicalNYC2022
        let mutations: [ServerUserContentMutation] = [101, 102].map { section in
            .savedItem(ServerSavedItemRecord(id: "\(account.appUserID):saved:\(version):\(section)", userID: account.appUserID, codeVersion: version, sectionID: Int64(section), updatedAt: Date(), deletedAt: nil))
        }
        let recorder = SyncPullRecorder()
        let backend = RecordingUserContentSyncBackend(recorder: recorder, returnedContentMapVersion: 7, returnedLatestEventID: 20, mutations: mutations)
        do {
            let repository = try UserDataStore(databaseURL: url)
            try repository.saveSyncCheckpoint(UserContentSyncCheckpoint(accountUserID: account.appUserID, backendName: backend.name, lastSuccessfulPullAt: Date(), latestEventID: 10))
            let connection = try SQLiteConnection(path: url.path, readOnly: false)
            try connection.execute("CREATE TRIGGER fail_second BEFORE INSERT ON bookmarks WHEN NEW.section_id = 102 BEGIN SELECT RAISE(ABORT, 'injected interruption'); END;")
            let engine = UserContentSyncEngine(repository: repository, backend: backend)
            do {
                _ = try await engine.pullRemoteChanges(account: account, applySafeChanges: true)
                XCTFail("Expected second mutation to fail")
            } catch { XCTAssertTrue(error.localizedDescription.contains("injected interruption")) }
            XCTAssertTrue(try repository.isBookmarked(sectionID: 101, codeVersion: UserContentSyncCodeVersion.localNYC2022))
            XCTAssertFalse(try repository.isBookmarked(sectionID: 102, codeVersion: UserContentSyncCodeVersion.localNYC2022))
            XCTAssertEqual(engine.checkpoint(account: account)?.latestEventID, 10)
            try connection.execute("DROP TRIGGER fail_second;")
        }
        let reopened = try UserDataStore(databaseURL: url)
        let engine = UserContentSyncEngine(repository: reopened, backend: backend)
        _ = try await engine.pullRemoteChanges(account: account, applySafeChanges: true)
        XCTAssertEqual(try reopened.totalBookmarkCount(), 2)
        XCTAssertEqual(engine.checkpoint(account: account)?.latestEventID, 20)
        let cursors = await recorder.recordedCursors()
        XCTAssertEqual(cursors, [10, 10])
    }

    func testAcceptingOneConflictDoesNotConsumeOtherRemoteRecords() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("conflict-sync-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = try UserDataStore(databaseURL: url)
        let account = SignedInAccount(appUserID: "conflict-sync", appleUserID: "conflict-sync", displayName: "Test", signedInAt: Date())
        let version = UserContentSyncCodeVersion.localNYC2022
        try repository.toggleBookmark(sectionID: 101, codeVersion: version)
        let queued = try XCTUnwrap(repository.pendingSyncQueueItems(limit: 10).first)
        let original = try ServerUserContentMutation(syncQueueItem: queued, account: account)
        try repository.markSyncQueueItemFailed(id: queued.id, errorMessage: "Server has newer data for this record.")
        let canonical = UserContentSyncCodeVersion.canonicalNYC2022
        let mutations: [ServerUserContentMutation] = [
            .savedItem(ServerSavedItemRecord(id: original.recordID, userID: account.appUserID, codeVersion: canonical, sectionID: 101, updatedAt: queued.mutationUpdatedAt.addingTimeInterval(10), deletedAt: nil)),
            .savedItem(ServerSavedItemRecord(id: "\(account.appUserID):saved:\(canonical):102", userID: account.appUserID, codeVersion: canonical, sectionID: 102, updatedAt: Date(), deletedAt: nil))
        ]
        let recorder = SyncPullRecorder()
        let backend = RecordingUserContentSyncBackend(recorder: recorder, returnedContentMapVersion: 7, returnedLatestEventID: 20, mutations: mutations)
        try repository.saveSyncCheckpoint(UserContentSyncCheckpoint(accountUserID: account.appUserID, backendName: backend.name, lastSuccessfulPullAt: Date(), latestEventID: 10))
        let engine = UserContentSyncEngine(repository: repository, backend: backend)
        let conflict = try XCTUnwrap(engine.rejectedConflicts(account: account).first)
        try await engine.resolveRejectedConflict(conflict, account: account, keepLocal: false)
        XCTAssertEqual(engine.checkpoint(account: account)?.latestEventID, 10)
        XCTAssertFalse(try repository.isBookmarked(sectionID: 102, codeVersion: version))
        _ = try await engine.pullRemoteChanges(account: account, applySafeChanges: true)
        XCTAssertTrue(try repository.isBookmarked(sectionID: 102, codeVersion: version))
        XCTAssertEqual(engine.checkpoint(account: account)?.latestEventID, 20)
        let cursors = await recorder.recordedCursors()
        XCTAssertEqual(cursors, [nil, 10])
    }

    func testFailedInitialPullCannotBecomeCompleteAfterPendingUpload() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("failed-sync-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let repository = try UserDataStore(databaseURL: url)
        let account = SignedInAccount(appUserID: "failed-sync", appleUserID: "failed-sync", displayName: "Test", signedInAt: Date())
        try repository.toggleBookmark(sectionID: 103, codeVersion: UserContentSyncCodeVersion.localNYC2022)
        let recorder = SyncPullRecorder(checkpointChanged: false)
        let backend = RecordingUserContentSyncBackend(recorder: recorder, returnedContentMapVersion: 7, pullError: URLError(.userAuthenticationRequired))
        let engine = UserContentSyncEngine(repository: repository, backend: backend)
        do {
            _ = try await engine.pullRemoteChanges(account: account, applySafeChanges: true)
            XCTFail("Expected rejected session")
        } catch { XCTAssertEqual((error as? URLError)?.code, .userAuthenticationRequired) }
        let failed = try XCTUnwrap(engine.checkpoint(account: account))
        XCTAssertNil(failed.lastSuccessfulPullAt)
        XCTAssertNil(failed.latestEventID)
        let push = try await engine.processPendingWork(account: account)
        XCTAssertEqual(push.completedCount, 1)
        XCTAssertTrue(try repository.pendingSyncQueueItems(limit: 10).isEmpty)
        let needsPull = await engine.remoteSyncMayHaveChanges(account: account)
        XCTAssertTrue(needsPull)
        let probes = await recorder.recordedCheckpointCount()
        XCTAssertEqual(probes, 0)
        XCTAssertNil(engine.checkpoint(account: account)?.latestEventID)
    }

    func testCheckpointRestoreCorruptionAndCompatibilityFailClosed() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("user.sqlite")
        let backup = directory.appendingPathComponent("backup.sqlite")
        let old = UserContentSyncCheckpoint(accountUserID: "A", backendName: "server", lastSuccessfulPullAt: Date(), latestEventID: 10)
        do { try UserDataStore(databaseURL: url).saveSyncCheckpoint(old) }
        // Every connection is closed before copying a WAL database snapshot.
        try FileManager.default.copyItem(at: url, to: backup)
        do { try UserDataStore(databaseURL: url).saveSyncCheckpoint(old.markingPullSucceeded(at: Date(), latestEventID: 20)) }
        try FileManager.default.removeItem(at: url)
        try FileManager.default.copyItem(at: backup, to: url)
        let repository = try UserDataStore(databaseURL: url)
        let store = UserContentSyncCheckpointStore(repository: repository)
        XCTAssertEqual(store.load(accountUserID: "A", backendName: "server").latestEventID, 10)
        let connection = try SQLiteConnection(path: url.path, readOnly: false)
        try connection.execute("UPDATE sync_checkpoints SET schema_version = 999;")
        XCTAssertNil(store.load(accountUserID: "A", backendName: "server").latestEventID)
        store.save(old)
        try connection.execute("UPDATE sync_checkpoints SET payload_json = 'invalid';")
        XCTAssertNil(store.load(accountUserID: "A", backendName: "server").latestEventID)
        XCTAssertTrue(store.clear(accountUserID: "A", backendName: "server"))
        store.save(old)
        let readOnly = try UserDataStore(readOnlyDatabaseURL: url)
        XCTAssertFalse(UserContentSyncCheckpointStore(repository: readOnly).clear(accountUserID: "A", backendName: "server"))
        XCTAssertEqual(store.load(accountUserID: "A", backendName: "server").latestEventID, 10)
    }

    func testMissingRepositoryCannotPersistPullProgress() async throws {
        let account = SignedInAccount(appUserID: "missing-repository-test", appleUserID: "missing-repository-test", displayName: "Test", signedInAt: Date())
        let recorder = SyncPullRecorder(checkpointChanged: false)
        let engine = UserContentSyncEngine(repository: nil, backend: RecordingUserContentSyncBackend(recorder: recorder, returnedContentMapVersion: 7))
        _ = try await engine.pullRemoteChanges(account: account, applySafeChanges: true)
        XCTAssertNil(engine.checkpoint(account: account)?.latestEventID)
        XCTAssertNil(engine.checkpoint(account: account)?.lastSuccessfulPullAt)
        let needsPull = await engine.remoteSyncMayHaveChanges(account: account)
        XCTAssertTrue(needsPull)
        XCTAssertFalse(engine.resetCheckpoint(account: account))
    }

    func testPushCannotAdvancePullCursorOrEstablishInitialPull() {
        let fresh = UserContentSyncCheckpoint(accountUserID: "A", backendName: "server")
        let pushed = fresh.markingPushSucceeded(at: Date(), latestEventID: 99)
        XCTAssertNil(pushed.latestEventID)
        XCTAssertNil(pushed.lastSuccessfulPullAt)
        let pulled = fresh.markingPullSucceeded(at: Date(), latestEventID: 42)
        XCTAssertEqual(pulled.markingPushSucceeded(at: Date(), latestEventID: 99).latestEventID, 42)
    }

    func testLegacySyncCheckpointDecodesWithoutContentMapVersion() throws {
        let legacyData = Data(
            #"{"accountUserID":"apple:legacy-checkpoint","backendName":"permitext-http","latestEventID":41}"#.utf8
        )

        let checkpoint = try JSONDecoder().decode(UserContentSyncCheckpoint.self, from: legacyData)

        XCTAssertEqual(checkpoint.latestEventID, 41)
        XCTAssertNil(checkpoint.contentMapVersion)
        XCTAssertNil(checkpoint.entitlementFingerprint)
    }

    func testCapabilityContractDecodesResearchPackaging() throws {
        let data = Data(
            """
            {
              "schemaVersion": 2,
              "plan": "pro",
              "packages": {
                "pro": { "active": true },
                "research": { "active": false, "requiresPro": true, "mode": "unavailable" }
              },
              "capabilities": {
                "projects": { "enabled": true },
                "offline-access": { "enabled": true },
                "research": { "enabled": false, "monthlyLimit": 0, "requiresPro": true }
              }
            }
            """.utf8
        )
        let contract = try JSONDecoder().decode(PermitextCapabilityContract.self, from: data)

        XCTAssertEqual(contract.schemaVersion, 2)
        XCTAssertTrue(contract.enables(.projects))
        XCTAssertTrue(contract.enables(.offlineAccess))
        XCTAssertFalse(contract.enables(.research))
    }

    @MainActor
    private func entitlementPresentationModel(
        accountID: String? = "entitlement-owner", cached: AppEntitlement? = nil,
        response: AppEntitlement? = nil, gate: InitialEntitlementPullGate? = nil
    ) throws -> CodeLibraryViewModel {
        let defaults = isolatedEntitlementDefaults()
        if let cached { LocalEntitlementService.setEntitlement(cached, defaults: defaults) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let account = accountID.map { SignedInAccount(appUserID: $0, appleUserID: $0, displayName: "Test", signedInAt: Date()) }
        return CodeLibraryViewModel(
            userContentRepository: try UserDataStore(databaseURL: directory.appendingPathComponent("data.sqlite")),
            continuityStore: ContinuityStore(defaults: defaults), readerThemeStore: ReaderThemeStore(defaults: defaults),
            preferencesDefaults: defaults, entitlementService: LocalEntitlementService(defaults: defaults),
            syncBackend: RecordingUserContentSyncBackend(recorder: SyncPullRecorder(), returnedContentMapVersion: 7,
                returnedEntitlement: response, pullGate: gate),
            loadsInitialContent: false, loadsPersistedAccount: false, initialSignedInAccount: account,
            ownsAccountSync: false, privateCacheDirectoryURL: directory.appendingPathComponent("cache"))
    }

    @MainActor
    func testInitialEntitlementPresentationKeepsValidProAndDefersUnknownAccount() throws {
        let pro = AppEntitlement(plan: .pro, source: .webSubscription, grantedUserID: "entitlement-owner")
        let known = try entitlementPresentationModel(cached: pro)
        XCTAssertEqual(known.initialEntitlementPresentation, .resolved)
        XCTAssertFalse(known.defersEntitlementPresentation)
        XCTAssertTrue(known.hasCapability(.savedWork))
        let unknown = try entitlementPresentationModel()
        XCTAssertEqual(unknown.initialEntitlementPresentation, .checking)
        XCTAssertTrue(unknown.defersEntitlementPresentation)
        XCTAssertFalse(unknown.hasCapability(.savedWork))
        XCTAssertFalse(unknown.requireSavedWorkAccess())
        XCTAssertFalse(unknown.requireProjectAccess())
        unknown.showUpgradePlaceholder()
        XCTAssertNil(unknown.entitlementPrompt, "Unknown is not an established Free plan")
        let guest = try entitlementPresentationModel(accountID: nil)
        XCTAssertFalse(guest.defersEntitlementPresentation)
        XCTAssertFalse(guest.requireSavedWorkAccess())
        XCTAssertNotNil(guest.entitlementPrompt)
        let expired = try entitlementPresentationModel(cached: AppEntitlement(plan: .pro, source: .webSubscription,
            grantedUserID: "entitlement-owner", expiresAt: Date(timeIntervalSince1970: 1)))
        XCTAssertTrue(expired.defersEntitlementPresentation)
        XCTAssertFalse(expired.hasCapability(.savedWork), "Checking never extends an expired grant")
    }

    @MainActor
    func testInitialEntitlementPresentationWaitsForAuthoritativeFreeOrPro() async throws {
        for plan in [AppPlan.free, .pro] {
            let gate = InitialEntitlementPullGate()
            let response = AppEntitlement(plan: plan, source: plan == .pro ? .webSubscription : .none, grantedUserID: "entitlement-owner")
            let model = try entitlementPresentationModel(response: response, gate: gate)
            let check = Task { await model.retryInitialEntitlementCheck() }
            await gate.waitUntilStarted()
            XCTAssertEqual(model.initialEntitlementPresentation, .checking)
            XCTAssertTrue(model.defersEntitlementPresentation)
            XCTAssertFalse(model.hasCapability(.savedWork))
            await gate.release()
            await check.value
            XCTAssertEqual(model.initialEntitlementPresentation, .resolved)
            XCTAssertFalse(model.defersEntitlementPresentation)
            XCTAssertEqual(model.currentPlan, plan)
            XCTAssertEqual(model.requireSavedWorkAccess(), plan == .pro)
            XCTAssertEqual(model.entitlementPrompt == nil, plan == .pro)
        }
    }

    @MainActor
    func testInitialEntitlementPresentationFailureCanRetryWithoutFreeUpsell() async throws {
        let gate = InitialEntitlementPullGate()
        let model = try entitlementPresentationModel(response: .free, gate: gate)
        let first = Task { await model.retryInitialEntitlementCheck() }
        await gate.waitUntilStarted()
        await gate.release(failing: true)
        await first.value
        XCTAssertEqual(model.initialEntitlementPresentation, .unavailable)
        XCTAssertTrue(model.defersEntitlementPresentation)
        XCTAssertFalse(model.requireSavedWorkAccess())
        XCTAssertNil(model.entitlementPrompt)
        let retry = Task { await model.retryInitialEntitlementCheck() }
        await gate.waitUntilStarted(2)
        XCTAssertEqual(model.initialEntitlementPresentation, .checking)
        await gate.release()
        await retry.value
        XCTAssertEqual(model.initialEntitlementPresentation, .resolved)
        XCTAssertFalse(model.hasCapability(.savedWork))
    }

    @MainActor
    func testInitialEntitlementPresentationIgnoresOldAccountCompletion() async throws {
        for nextAccount in [String?.none, "another-owner"] {
            let gate = InitialEntitlementPullGate()
            let oldResponse = AppEntitlement(plan: .pro, source: .webSubscription, grantedUserID: "entitlement-owner")
            let model = try entitlementPresentationModel(response: oldResponse, gate: gate)
            let next = try entitlementPresentationModel(accountID: nextAccount)
            let check = Task { await model.retryInitialEntitlementCheck() }
            await gate.waitUntilStarted()
            // Use the real independent-reader account transition. This rotates
            // the private session without touching the device's signed-in keychain.
            model.synchronizeIndependentReaderSession(from: next)
            await gate.release()
            await check.value
            XCTAssertEqual(model.signedInAccount?.appUserID, nextAccount)
            XCTAssertEqual(model.currentPlan, .free)
            XCTAssertEqual(model.initialEntitlementPresentation, next.initialEntitlementPresentation)
            XCTAssertFalse(model.hasCapability(.savedWork), "Account A's delayed Pro cannot authorize account B or a guest")
        }
    }

    @MainActor
    func testSignInBackendFreeWaitsForReservedAppleCheckWithoutGrantingAccess() throws {
        let model = try entitlementPresentationModel()
        let requestID = model.prepareSignInEntitlementForStoreKitCheck(.free)
        XCTAssertNotNil(requestID)
        XCTAssertEqual(model.initialEntitlementPresentation, .checking,
            "The backend sign-in response precedes StoreKit and must not establish Free yet")
        XCTAssertTrue(model.defersEntitlementPresentation)
        XCTAssertFalse(model.hasCapability(.savedWork))
        XCTAssertFalse(model.requireSavedWorkAccess())
        XCTAssertNil(model.entitlementPrompt, "Reserving Apple verification suppresses upsell, never grants access")

        let pro = AppEntitlement(plan: .pro, source: .webSubscription, grantedUserID: "entitlement-owner")
        let rechecking = try entitlementPresentationModel(cached: pro)
        let previousPlan = SettingsPlanSummary(title: "Pro", details: "Previously verified", billing: "Web")
        rechecking.rememberSettingsPlan(previousPlan)
        XCTAssertNotNil(rechecking.prepareSignInEntitlementForStoreKitCheck(.free))
        XCTAssertTrue(rechecking.defersEntitlementPresentation,
            "A newly returned Free result still waits for Apple after replacing a cached backend grant")
        XCTAssertFalse(rechecking.hasCapability(.savedWork))
        XCTAssertEqual(rechecking.lastSettingsPlanSummary, previousPlan)
        rechecking.synchronizeIndependentReaderSession(from: try entitlementPresentationModel(accountID: "another-owner"))
        XCTAssertNil(rechecking.lastSettingsPlanSummary)
        let verified = try entitlementPresentationModel()
        XCTAssertNotNil(verified.prepareSignInEntitlementForStoreKitCheck(pro))
        XCTAssertEqual(verified.initialEntitlementPresentation, .resolved)
        XCTAssertTrue(verified.hasCapability(.savedWork), "Authoritative backend Pro need not wait for Apple")


    }

    func testInactiveStoreKitDoesNotDeclareWebAccountFree() {
        XCTAssertEqual(InitialEntitlementPresentation.checking.confirmingStoreKitAccess(authorizedPro: false), .checking)
        XCTAssertEqual(InitialEntitlementPresentation.unavailable.confirmingStoreKitAccess(authorizedPro: false), .unavailable)
        XCTAssertEqual(InitialEntitlementPresentation.checking.confirmingStoreKitAccess(authorizedPro: true), .resolved)
        XCTAssertEqual(InitialEntitlementPresentation.checking.confirmingBackendAccess(hasPro: false, storeKitPending: true), .checking)
        XCTAssertEqual(InitialEntitlementPresentation.unavailable.confirmingBackendAccess(hasPro: false, storeKitPending: true), .unavailable)
        XCTAssertEqual(InitialEntitlementPresentation.checking.confirmingBackendAccess(hasPro: true, storeKitPending: true), .resolved)
        XCTAssertEqual(InitialEntitlementPresentation.checking.confirmingBackendAccess(hasPro: false, storeKitPending: false), .resolved)
    }

    func testTimedOutStoreKitPresentationAllowsRetryAndIgnoresStaleTimeout() {
        let request = UUID()
        var pending: UUID? = request
        let timedOut = InitialEntitlementPresentation.checking.afterStoreKitTimeout(requestID: request, currentRequestID: &pending)
        XCTAssertEqual(timedOut, .unavailable)
        XCTAssertNil(pending, "A stalled Apple check cannot keep blocking authoritative account retries")
        XCTAssertEqual(timedOut.confirmingBackendAccess(hasPro: false, storeKitPending: pending != nil), .resolved)
        let newerRequest = UUID()
        pending = newerRequest
        XCTAssertEqual(InitialEntitlementPresentation.checking.afterStoreKitTimeout(requestID: request, currentRequestID: &pending), .checking)
        XCTAssertEqual(pending, newerRequest, "An old timeout cannot clear a newer check")
        XCTAssertEqual(InitialEntitlementPresentation.resolved.afterStoreKitTimeout(requestID: newerRequest, currentRequestID: &pending), .resolved)
        XCTAssertNil(pending, "A timeout releases its wait without hiding already verified Pro")
    }

    func testPackagedProLegacyAndLifetimePlansIncludeResearch() {
        let packagedPro = AppEntitlement(
            plan: .pro,
            source: .webSubscription,
            grantedUserID: "user",
            packageID: "pro",
            provider: .init(permitextPackage: "pro")
        )
        XCTAssertTrue(packagedPro.grantsResearch())

        let proWithResearch = AppEntitlement(
            plan: .pro,
            source: .webSubscription,
            grantedUserID: "user",
            packageID: "pro",
            provider: .init(permitextPackage: "pro"),
            addOns: [
                "research": .init(
                    enabled: true,
                    source: "webSubscription",
                    expiresAt: nil,
                    provider: .init(permitextPackage: "research")
                )
            ]
        )
        XCTAssertTrue(proWithResearch.grantsResearch())
        XCTAssertTrue(AppEntitlement.lifetimeGrant(userID: "user").grantsResearch())
        XCTAssertTrue(AppEntitlement(plan: .pro, source: .webSubscription, grantedUserID: "legacy").grantsResearch())
    }

    func testStoreKitPlanChangesDoNotReplaceBackendEntitlementMetadata() throws {
        let defaults = isolatedEntitlementDefaults()
        let backendEntitlement = AppEntitlement(
            plan: .pro,
            source: .webSubscription,
            grantedUserID: "backend-user",
            packageID: "pro",
            provider: .init(permitextPackage: "pro"),
            addOns: [
                "research": .init(
                    enabled: true,
                    source: "webSubscription",
                    expiresAt: nil,
                    provider: .init(permitextPackage: "research")
                )
            ]
        )
        LocalEntitlementService.setEntitlement(backendEntitlement, defaults: defaults)
        let storedBackendData = try XCTUnwrap(
            defaults.data(forKey: LocalEntitlementService.entitlementDefaultsKey)
        )

        LocalEntitlementService.setVerifiedPlan(.pro, defaults: defaults)
        XCTAssertEqual(
            defaults.data(forKey: LocalEntitlementService.entitlementDefaultsKey),
            storedBackendData
        )
        XCTAssertEqual(
            LocalEntitlementService(defaults: defaults).currentEntitlement,
            backendEntitlement
        )
        XCTAssertTrue(LocalEntitlementService(defaults: defaults).currentEntitlement.grantsResearch())

        LocalEntitlementService.setVerifiedPlan(.free, defaults: defaults)
        XCTAssertEqual(
            defaults.data(forKey: LocalEntitlementService.entitlementDefaultsKey),
            storedBackendData
        )
        XCTAssertEqual(
            LocalEntitlementService(defaults: defaults).currentEntitlement,
            backendEntitlement
        )
    }

    func testLegacyVerifiedStoreKitPlanAloneNeverGrantsPro() {
        let defaults = isolatedEntitlementDefaults()
        let service = LocalEntitlementService(defaults: defaults)
        LocalEntitlementService.setVerifiedPlan(.pro, defaults: defaults)

        XCTAssertEqual(service.currentEntitlement, .free)

        LocalEntitlementService.setEntitlement(.free, defaults: defaults)
        XCTAssertEqual(service.currentEntitlement, .free)

        LocalEntitlementService.setEntitlement(
            AppEntitlement(
                plan: .pro,
                source: .webSubscription,
                grantedUserID: "expired-backend-user",
                expiresAt: Date(timeIntervalSince1970: 1)
            ),
            defaults: defaults
        )
        XCTAssertEqual(service.currentEntitlement, .free)

        LocalEntitlementService.setVerifiedPlan(.free, defaults: defaults)
        XCTAssertEqual(service.currentEntitlement, .free)
    }

    @MainActor
    func testStartupClearsLifetimeGrantThatBelongsToAnotherAccount() {
        let defaults = isolatedEntitlementDefaults()
        LocalEntitlementService.setLifetimeGrant(userID: "user-a", defaults: defaults)
        let accountB = SignedInAccount(
            appUserID: "user-b",
            authProvider: .clerk,
            authProviderUserID: "clerk-b",
            appleUserID: "clerk-b",
            displayName: "Account B",
            signedInAt: Date()
        )

        _ = CodeLibraryViewModel(
            continuityStore: ContinuityStore(defaults: defaults),
            readerThemeStore: ReaderThemeStore(defaults: defaults),
            preferencesDefaults: defaults,
            entitlementService: LocalEntitlementService(defaults: defaults),
            loadsInitialContent: false,
            loadsPersistedAccount: false,
            initialSignedInAccount: accountB,
            ownsAccountSync: false
        )

        XCTAssertEqual(LocalEntitlementService(defaults: defaults).currentEntitlement, .free)
        XCTAssertNil(
            defaults.string(forKey: LocalEntitlementService.lifetimeGrantUserIDDefaultsKey)
        )
    }

    #if DEBUG
    func testDebugFreeOverrideWinsOverVerifiedStoreKitPro() {
        let defaults = isolatedEntitlementDefaults()
        LocalEntitlementService.setVerifiedPlan(.pro, defaults: defaults)
        LocalEntitlementService.setDebugPlan(.free, defaults: defaults)

        XCTAssertEqual(
            LocalEntitlementService(defaults: defaults).currentEntitlement,
            .debugOverride(.free)
        )
    }
    #endif

    func testReleaseLifetimeLookupCannotRevokeBackendGrant() async throws {
        let result = try await LocalLifetimeGrantLookupClient()
            .lookupLifetimeGrant(appleUserID: "backend-lifetime-user")

        #if DEBUG
        XCTAssertTrue(result.isAuthoritative)
        #else
        XCTAssertFalse(result.hasLifetimeGrant)
        XCTAssertFalse(result.isAuthoritative)
        #endif

        XCTAssertFalse(
            LifetimeGrantLookupResult(
                hasLifetimeGrant: false,
                grantedUserID: nil,
                isAuthoritative: false
            ).authoritativelyDeniesGrant
        )
        XCTAssertTrue(
            LifetimeGrantLookupResult(
                hasLifetimeGrant: false,
                grantedUserID: nil,
                isAuthoritative: true
            ).authoritativelyDeniesGrant
        )
    }

    func testPhaseSevenBookmarkPresentationReducerAppliesImmediateSaveAndRemoveState() {
        let plainBookmark = BookmarkedSection(
            id: 101,
            codeVersion: "nyc-test",
            chapterNumber: "1",
            chapterTitle: "Administration",
            sectionNumber: "101.1",
            title: "Scope"
        )
        let notedBookmark = BookmarkedSection(
            id: 202,
            codeVersion: "nyc-test",
            chapterNumber: "2",
            chapterTitle: "Definitions",
            sectionNumber: "202.1",
            title: "General",
            noteBody: "Keep this note"
        )
        let paragraphEvidence = BookmarkedSection(
            id: 202,
            annotationBlockID: "paragraph-2",
            codeVersion: "nyc-test",
            chapterNumber: "2",
            chapterTitle: "Definitions",
            sectionNumber: "202.1",
            title: "General",
            noteBody: "Paragraph note"
        )

        let removedPlain = BookmarkPresentationReducer.updatedRows(
            [plainBookmark],
            sectionID: 101,
            isBookmarked: false,
            newSectionRow: nil
        )
        XCTAssertTrue(removedPlain.isEmpty)

        let retainedEvidence = BookmarkPresentationReducer.updatedRows(
            [notedBookmark, paragraphEvidence],
            sectionID: 202,
            isBookmarked: false,
            newSectionRow: nil
        )
        XCTAssertEqual(retainedEvidence.count, 2)
        XCTAssertTrue(retainedEvidence.allSatisfy { !$0.isBookmarked })

        let added = BookmarkPresentationReducer.updatedRows(
            [],
            sectionID: 101,
            isBookmarked: true,
            newSectionRow: plainBookmark
        )
        XCTAssertEqual(added.map(\.id), [101])
        XCTAssertTrue(added.allSatisfy(\.isBookmarked))
    }

    func testPhaseSevenProjectPresentationBuildsFromAnImmutableSnapshot() async throws {
        let databaseURL = try temporaryLegacySearchDatabase()
        defer { try? FileManager.default.removeItem(at: databaseURL) }

        let codeVersion = "nyc-phase-seven-test"
        let folder = CodeFolder(
            id: 77,
            clientID: "phase-seven-folder",
            ownerID: UserDataDefaults.localOwnerID,
            visibility: .personal,
            syncState: .localOnly,
            deletedAt: nil,
            codeVersion: codeVersion,
            name: "Phase Seven",
            address: "",
            description: "",
            colorHex: CodeFolder.defaultColorHex,
            folderType: .project,
            sortOrder: 0,
            createdAt: Date(timeIntervalSince1970: 10),
            updatedAt: Date(timeIntervalSince1970: 10)
        )
        let snapshot = ProjectPresentationSnapshot(
            folders: [folder],
            versions: [
                codeVersion: ProjectEvidenceVersionSnapshot(
                    sectionIDsByFolderID: [folder.id: [1]],
                    bookmarkedSectionIDs: [1],
                    notesBySectionID: [:],
                    tagsBySectionID: [:],
                    annotationEntries: [],
                    bookmarkCreatedAtBySectionID: [1: Date(timeIntervalSince1970: 20)]
                )
            ],
            catalog: [
                BundledCodeVersion(
                    fileName: "phase-seven.sqlite",
                    fileURL: databaseURL,
                    codeVersion: codeVersion,
                    contentKind: .sqlite,
                    authoredCodeID: nil,
                    jurisdictionID: nil,
                    jurisdictionName: "New York City",
                    authoredHTMLBundlePath: nil
                )
            ]
        )

        let result = try await ProjectPresentationBuilder().build(snapshot)

        XCTAssertEqual(result.recordCountByFolderID[folder.id], 1)
        XCTAssertEqual(result.rowsByFolderID[folder.id]?.map(\.id), [1])
        XCTAssertEqual(result.rowsByFolderID[folder.id]?.first?.title, "Fire resistance")
    }

    func testReaderUsesNotesInsteadOfBookmarkControls() throws {
        let currentSectionControl = ReaderAddSectionToNoteButton(sectionID: nil)
        XCTAssertNil(currentSectionControl.sectionID)

        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let htmlSourceURL = projectRoot.appendingPathComponent("permitext/Views/ChapterHTMLWebView.swift")
        // Swift source files are available to simulator tests running from the
        // Mac checkout, but not inside a physical-device test process. The
        // device still compiles and constructs the production control above;
        // retain the stronger source-removal assertions wherever the checkout
        // is reachable.
        guard FileManager.default.fileExists(atPath: htmlSourceURL.path) else { return }
        let htmlSource = try String(
            contentsOf: htmlSourceURL,
            encoding: .utf8
        )
        let chapterSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/ChapterReaderView.swift"),
            encoding: .utf8
        )
        let nativeSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/NativeChapterTextReaderView.swift"),
            encoding: .utf8
        )
        let htmlReaderSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/ChapterHTMLReaderView.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(htmlSource.contains("installParagraphBookmarkSwipe"))
        XCTAssertFalse(htmlSource.contains("nyccc-swipe-bookmark"))
        XCTAssertFalse(htmlSource.contains("action: 'toggleBookmark'"))
        XCTAssertFalse(chapterSource.contains("ParagraphBookmarkSwipeModifier"))
        XCTAssertTrue(chapterSource.contains("struct ReaderAddSectionToNoteButton"))
        XCTAssertTrue(chapterSource.contains("NotebookSourceHandoffSheet(section: handoff"))
        XCTAssertFalse(chapterSource.contains("toggleReaderDestinationSave"))
        XCTAssertFalse(nativeSource.contains("selection.saveToEvidence"))
        XCTAssertTrue(nativeSource.contains("selection.addToNote"))
        XCTAssertTrue(htmlReaderSource.contains("ReaderAddSectionToNoteButton"))
    }

    func testQueuedBookmarkDeleteSurvivesPullUntilItUploads() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-delete-merge-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let store = try UserDataStore(databaseURL: databaseURL)
        let account = SignedInAccount(
            appUserID: "apple:delete-test",
            appleUserID: "delete-test",
            displayName: "Delete Test",
            signedInAt: Date()
        )
        let codeVersion = UserContentSyncCodeVersion.localNYC2022
        let sectionID: Int64 = 77

        try store.toggleBookmark(sectionID: sectionID, codeVersion: codeVersion)
        let initialUpsert = try XCTUnwrap(store.pendingSyncQueueItems(limit: 10).first)
        try store.markSyncQueueItemSynced(id: initialUpsert.id)
        try store.toggleBookmark(sectionID: sectionID, codeVersion: codeVersion)

        XCTAssertFalse(try store.isBookmarked(sectionID: sectionID, codeVersion: codeVersion))
        let queuedDelete = try XCTUnwrap(store.pendingSyncQueueItems(limit: 10).first)
        XCTAssertEqual(queuedDelete.operationType, .delete)

        let serverRecord = ServerSavedItemRecord(
            id: [
                account.appUserID,
                "saved",
                UserContentSyncCodeVersion.canonicalNYC2022,
                String(sectionID)
            ].joined(separator: ":"),
            userID: account.appUserID,
            codeVersion: UserContentSyncCodeVersion.canonicalNYC2022,
            sectionID: sectionID,
            updatedAt: queuedDelete.mutationUpdatedAt.addingTimeInterval(-10),
            deletedAt: nil
        )
        let mutation = ServerUserContentMutation.savedItem(serverRecord)
        let candidate = try XCTUnwrap(
            store.localMergeCandidates(for: [mutation], account: account)[mutation.recordID]
        )

        XCTAssertEqual(candidate.localSyncState, .pendingUpload)
        XCTAssertEqual(candidate.localDeletedAt, queuedDelete.mutationUpdatedAt)
        XCTAssertEqual(UserContentMergeResolver.decision(for: candidate).action, .uploadLocal)
    }

    func testSyncedDeleteHidesOlderSavedAliasesUntilANewerSaveArrives() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-synced-delete-intent-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: databaseURL.path + suffix)
            }
        }

        let store = try UserDataStore(databaseURL: databaseURL)
        let codeVersion = UserContentSyncCodeVersion.localNYC2022
        let canonicalVersion = UserContentSyncCodeVersion.canonicalNYC2022
        let sectionID: Int64 = 77
        let folderID = try store.createFolder(
            name: "Life Safety",
            address: "",
            description: "",
            colorHex: CodeFolder.defaultColorHex,
            codeVersion: codeVersion
        )
        try store.saveSection(sectionID, toFolderIDs: [folderID], codeVersion: codeVersion)
        for item in try store.pendingSyncQueueItems(limit: 20) {
            try store.markSyncQueueItemSynced(id: item.id)
        }

        let folder = try XCTUnwrap(store.folders(codeVersion: codeVersion).first)
        try store.toggleBookmark(sectionID: sectionID, codeVersion: codeVersion)
        let queuedDeletes = try store.pendingSyncQueueItems(limit: 20)
        let bookmarkDelete = try XCTUnwrap(queuedDeletes.first {
            $0.entityType == .bookmark && $0.operationType == .delete
        })
        for item in queuedDeletes {
            try store.markSyncQueueItemSynced(id: item.id)
        }

        let olderServerDate = bookmarkDelete.mutationUpdatedAt.addingTimeInterval(-10)
        try store.applyServerUserContentMutation(.savedItem(ServerSavedItemRecord(
            id: "legacy-web-saved-77",
            userID: "apple:delete-test",
            codeVersion: canonicalVersion,
            sectionID: sectionID,
            updatedAt: olderServerDate,
            deletedAt: nil
        )))
        try store.applyServerUserContentMutation(.projectSection(ServerProjectSectionRecord(
            id: "legacy-web-project-section-77",
            userID: "apple:delete-test",
            codeVersion: canonicalVersion,
            folderClientID: folder.clientID,
            folderType: .project,
            localFolderID: folderID,
            sectionID: sectionID,
            scope: nil,
            updatedAt: olderServerDate,
            deletedAt: nil
        )))

        XCTAssertFalse(try store.isBookmarked(sectionID: sectionID, codeVersion: codeVersion))
        XCTAssertEqual(try store.bookmarkedSectionIDs(codeVersion: codeVersion), [])
        XCTAssertEqual(try store.bookmarkCount(codeVersion: codeVersion), 0)
        XCTAssertEqual(try store.totalBookmarkCount(), 0)
        XCTAssertEqual(try store.folderMembership(codeVersion: codeVersion)[sectionID], nil)
        XCTAssertEqual(try store.sections(inFolder: folderID, codeVersion: codeVersion), [])

        try store.saveSection(sectionID, toFolderIDs: [folderID], codeVersion: codeVersion)
        XCTAssertTrue(try store.isBookmarked(sectionID: sectionID, codeVersion: codeVersion))
        XCTAssertEqual(try store.folderMembership(codeVersion: codeVersion)[sectionID], [folderID])
        let resaveItems = try store.pendingSyncQueueItems(limit: 20)
        XCTAssertTrue(resaveItems.contains {
            $0.entityType == .bookmark && $0.operationType == .upsert
        })
        XCTAssertTrue(resaveItems.contains {
            $0.entityType == .folderSection && $0.operationType == .upsert
        })
        for item in resaveItems {
            try store.markSyncQueueItemSynced(id: item.id)
        }

        try store.toggleBookmark(sectionID: sectionID, codeVersion: codeVersion)
        let secondDelete = try XCTUnwrap(
            store.pendingSyncQueueItems(limit: 20).first {
                $0.entityType == .bookmark && $0.operationType == .delete
            }
        )
        for item in try store.pendingSyncQueueItems(limit: 20) {
            try store.markSyncQueueItemSynced(id: item.id)
        }

        let newerServerDate = secondDelete.mutationUpdatedAt.addingTimeInterval(10)
        try store.applyServerUserContentMutation(.savedItem(ServerSavedItemRecord(
            id: "newer-web-saved-77",
            userID: "apple:delete-test",
            codeVersion: canonicalVersion,
            sectionID: sectionID,
            updatedAt: newerServerDate,
            deletedAt: nil
        )))
        try store.applyServerUserContentMutation(.projectSection(ServerProjectSectionRecord(
            id: "newer-web-project-section-77",
            userID: "apple:delete-test",
            codeVersion: canonicalVersion,
            folderClientID: folder.clientID,
            folderType: .project,
            localFolderID: folderID,
            sectionID: sectionID,
            scope: nil,
            updatedAt: newerServerDate,
            deletedAt: nil
        )))

        XCTAssertTrue(try store.isBookmarked(sectionID: sectionID, codeVersion: codeVersion))
        XCTAssertEqual(try store.bookmarkedSectionIDs(codeVersion: codeVersion), [sectionID])
        XCTAssertEqual(try store.folderMembership(codeVersion: codeVersion)[sectionID], [folderID])
        XCTAssertEqual(try store.sections(inFolder: folderID, codeVersion: codeVersion), [sectionID])
    }

    func testNewerServerEditConflictsWithQueuedLocalDelete() {
        let deletionTime = Date()
        let candidate = UserContentMergeCandidate(
            recordID: "saved-1",
            entityKind: .savedItem,
            localUpdatedAt: deletionTime,
            serverUpdatedAt: deletionTime.addingTimeInterval(1),
            localDeletedAt: deletionTime,
            serverDeletedAt: nil,
            localSyncState: .pendingUpload
        )

        XCTAssertEqual(UserContentMergeResolver.decision(for: candidate).action, .flagConflict)
    }

    func testQueuedContinuityUploadsIntoServerPerEntryMergeEvenWhenServerSnapshotIsNewer() {
        let now = Date()
        let candidate = UserContentMergeCandidate(
            recordID: "apple:continuity-test:continuity:nyc-2022",
            entityKind: .continuity,
            localUpdatedAt: now,
            serverUpdatedAt: now.addingTimeInterval(10),
            localSyncState: .pendingUpload
        )

        let decision = UserContentMergeResolver.decision(for: candidate)

        XCTAssertEqual(decision.action, .uploadLocal)
        XCTAssertTrue(decision.reason.contains("histories merge per entry"))
    }

    func testServerTombstoneUsesApplyServerAction() {
        let now = Date()
        let candidate = UserContentMergeCandidate(
            recordID: "saved-1",
            entityKind: .savedItem,
            localUpdatedAt: now.addingTimeInterval(-10),
            serverUpdatedAt: now,
            localDeletedAt: nil,
            serverDeletedAt: now,
            localSyncState: .synced
        )

        XCTAssertEqual(UserContentMergeResolver.decision(for: candidate).action, .applyServer)
    }

    @MainActor
    func testPermitextUniversalLinksAcceptPrimaryAndLegacyHosts() throws {
        let readable = "https://per.codes/open/section/nyc-building-code-2022/chapter/1/administration"
        XCTAssertEqual(CodeLibraryViewModel.deepLinkedSectionID(from: try XCTUnwrap(URL(string: readable + "?ref=2#101.2"))), 2)
        XCTAssertNil(CodeLibraryViewModel.deepLinkedSectionID(from: try XCTUnwrap(URL(string: readable + "#101.2"))))
        for host in ["per.codes", "permitext.com", "permitext-sync.vercel.app"] {
            let invitationURL = try XCTUnwrap(
                URL(string: "https://\(host)/?organizationInvite=private-token-123")
            )
            XCTAssertEqual(
                CodeLibraryViewModel.organizationInvitationToken(from: invitationURL),
                "private-token-123"
            )
            XCTAssertEqual(
                CodeLibraryViewModel.deepLinkedSectionID(
                    from: URL(string: "https://\(host)/open/section/101")!
                ),
                101
            )
        }

        XCTAssertEqual(
            CodeLibraryViewModel.sharedSectionURL(sectionID: 101).absoluteString,
            "https://per.codes/open/section/101"
        )
        XCTAssertNil(
            CodeLibraryViewModel.organizationInvitationToken(
                from: URL(string: "https://example.com/?organizationInvite=private-token-123")!
            )
        )
        XCTAssertNil(
            CodeLibraryViewModel.deepLinkedSectionID(
                from: URL(string: "https://example.com/open/section/101")!
            )
        )
        XCTAssertNil(
            CodeLibraryViewModel.organizationInvitationToken(
                from: URL(string: "https://permitext-sync.vercel.app/open/section/101?organizationInvite=token")!
            )
        )
        for host in ["per.codes.evil.example", "clerk.per.codes", "accounts.per.codes"] {
            XCTAssertNil(CodeLibraryViewModel.deepLinkedSectionID(
                from: URL(string: "https://\(host)/open/section/101")!
            ))
            XCTAssertNil(CodeLibraryViewModel.organizationInvitationToken(
                from: URL(string: "https://\(host)/?organizationInvite=synthetic-token")!
            ))
        }
    }

    func testFirmCollaborationReleaseSurfaceIsDeferred() {
        XCTAssertFalse(PermitextReleaseSurfaceVisibility.firmCollaboration)
    }

    func testOrganizationSnapshotDecodesNotebookAndGeneratedReportArtifacts() throws {
        let data = Data(
            """
            {
              "access": {
                "role": "reviewer",
                "permissions": ["project.view", "project.review", "evidence.review", "report.download"],
                "readOnly": true,
                "organization": null
              },
              "project": {
                "schemaVersion": 1,
                "projects": [{
                  "id": "project-1",
                  "sourceRecordID": "folder-1",
                  "name": "225 Broadway",
                  "address": "225 Broadway",
                  "description": "Filing review",
                  "colorHex": "#315A72",
                  "archivedAt": null,
                  "updatedAt": "2026-07-24T20:00:00.000Z",
                  "originalOwnerUserID": "owner-1",
                  "role": "reviewer",
                  "permissions": ["project.view"]
                }],
                "links": [{
                  "id": "link-1",
                  "projectID": "project-1",
                  "targetKind": "canonicalSection",
                  "targetID": "101",
                  "relationship": "reference",
                  "deletedAt": null
                }],
                "artifacts": [
                  {
                    "envelope": {
                      "id": "card-1",
                      "type": "notebookCard",
                      "createdAt": "2026-07-24T20:00:00.000Z",
                      "updatedAt": "2026-07-24T20:10:00.000Z",
                      "deletedAt": null,
                      "version": 2
                    },
                    "payload": {
                      "cardType": "coordination-item",
                      "title": "Filing sequence",
                      "plainText": "Coordinate submission order.",
                      "referenceCount": 1
                    }
                  },
                  {
                    "envelope": {
                      "id": "report-1",
                      "type": "generatedReport",
                      "createdAt": "2026-07-24T21:00:00.000Z",
                      "updatedAt": "2026-07-24T21:00:00.000Z",
                      "deletedAt": null,
                      "version": 1
                    },
                    "payload": {
                      "manifestID": "manifest-1",
                      "reportVersion": 3,
                      "title": "Permit Review",
                      "createdAt": "2026-07-24T21:00:00.000Z",
                      "file": {
                        "format": "web-pdf",
                        "pathname": "private/report.pdf",
                        "contentType": "application/pdf",
                        "size": 1024,
                        "contentHash": "abc123",
                        "createdAt": "2026-07-24T21:00:00.000Z"
                      }
                    }
                  }
                ],
                "researchConversations": [],
                "researchAnswers": [],
                "activity": [],
                "workboardPreview": null
              }
            }
            """.utf8
        )
        let response = try JSONDecoder().decode(
            BackendOrganizationProjectSnapshotResponse.self,
            from: data
        )

        XCTAssertEqual(response.access.role, "reviewer")
        XCTAssertTrue(response.access.readOnly)
        XCTAssertEqual(response.project.links?.count, 1)
        XCTAssertEqual(response.project.artifacts?.compactMap(\.notebookCard).first?.title, "Filing sequence")
        XCTAssertEqual(response.project.artifacts?.compactMap(\.generatedReportFile).first?.reportVersion, 3)
    }

    func testPersonalProjectFoundationDecodesWithoutOrganizationAccessFields() throws {
        let data = Data(
            """
            {
              "schemaVersion": 1,
              "projects": [{
                "id": "project-1",
                "sourceRecordID": "folder-1",
                "name": "Permitext QA",
                "address": "QA only",
                "description": "Cross-device release walkthrough.",
                "colorHex": "#6678D4",
                "archivedAt": null,
                "updatedAt": "2026-07-26T19:00:00.000Z"
              }],
              "links": [],
              "artifacts": [],
              "researchConversations": [],
              "researchAnswers": [],
              "activity": [],
              "workboardPreview": null
            }
            """.utf8
        )

        let response = try JSONDecoder().decode(
            BackendProjectFoundationResponse.self,
            from: data
        )

        let project = try XCTUnwrap(response.projects?.first)
        XCTAssertEqual(project.id, "project-1")
        XCTAssertEqual(project.sourceRecordID, "folder-1")
        XCTAssertEqual(project.name, "Permitext QA")
    }

    func testProjectFoundationDecodesWaitingCoordinationThread() throws {
        let data = Data(
            """
            {
              "schemaVersion": 1,
              "projects": [],
              "links": [],
              "artifacts": [{
                "envelope": {
                  "id": "review-thread-1",
                  "type": "reviewThread",
                  "createdAt": "2026-08-01T14:00:00.000Z",
                  "updatedAt": "2026-08-01T15:00:00.000Z",
                  "deletedAt": null,
                  "version": 2
                },
                "payload": {
                  "schemaVersion": 2,
                  "projectID": "project-1",
                  "kind": "missing-project-fact",
                  "status": "waiting",
                  "targetKind": "notebook-card",
                  "targetID": "card-1",
                  "linkedItemSnapshot": {
                    "label": "Filing assumptions",
                    "description": "Confirm the proposed occupancy group.",
                    "updatedAt": "2026-08-01T13:30:00.000Z"
                  },
                  "title": "Confirm occupancy group",
                  "body": "Waiting for the architect's response.",
                  "createdByUserID": "reviewer-1",
                  "updatedByUserID": "reviewer-1",
                  "createdByDisplayName": "Reviewer",
                  "updatedByDisplayName": "Reviewer",
                  "assigneeUserID": "architect-1",
                  "resolvedByUserID": null,
                  "resolvedByDisplayName": "",
                  "resolvedAt": null,
                  "resolution": null
                }
              }],
              "researchConversations": [],
              "researchAnswers": [],
              "activity": [],
              "workboardPreview": null
            }
            """.utf8
        )

        let response = try JSONDecoder().decode(
            BackendProjectFoundationResponse.self,
            from: data
        )

        let thread = try XCTUnwrap(response.artifacts?.first)
        XCTAssertEqual(thread.envelope.type, "reviewThread")
        XCTAssertEqual(thread.payload.status, "waiting")
    }

    func testProjectFoundationPreservesCodeQuestionArtifactWithoutCrashing() throws {
        let data = Data(
            """
            {
              "schemaVersion": 1,
              "projects": [],
              "links": [],
              "artifacts": [{
                "envelope": {
                  "id": "cq-1",
                  "type": "codeQuestion",
                  "createdAt": "2026-08-03T12:00:00.000Z",
                  "updatedAt": "2026-08-03T12:00:00.000Z",
                  "deletedAt": null,
                  "version": 1
                },
                "payload": {
                  "schemaVersion": 1,
                  "projectID": "project-1",
                  "displayID": "Q-001",
                  "questionNumber": 1,
                  "title": "Synthetic corridor width",
                  "questionText": "What minimum clear width applies in this synthetic fixture?",
                  "recordState": "active",
                  "definitionRevision": 1,
                  "futureUnknownField": "must-not-break-decode"
                }
              }, {
                "envelope": {
                  "id": "review-1",
                  "type": "reviewThread",
                  "createdAt": "2026-08-03T13:00:00.000Z",
                  "updatedAt": "2026-08-03T13:00:00.000Z",
                  "deletedAt": null,
                  "version": 1
                },
                "payload": {
                  "schemaVersion": 2,
                  "projectID": "project-1",
                  "kind": "general-review",
                  "requestType": "interpretation-review",
                  "status": "open",
                  "targetKind": "professionalConclusion",
                  "targetID": "conclusion-1",
                  "questionID": "cq-1",
                  "reviewRound": 1,
                  "title": "Interpret exception",
                  "body": "Please confirm applicability.",
                  "createdByUserID": "reviewer-1",
                  "updatedByUserID": "reviewer-1"
                }
              }],
              "researchConversations": [],
              "researchAnswers": [],
              "activity": [],
              "workboardPreview": null
            }
            """.utf8
        )

        let response = try JSONDecoder().decode(
            BackendProjectFoundationResponse.self,
            from: data
        )

        XCTAssertEqual(response.artifacts?.count, 2)
        let question = try XCTUnwrap(response.artifacts?.first { $0.envelope.type == "codeQuestion" })
        XCTAssertEqual(question.payload.displayID, "Q-001")
        XCTAssertEqual(question.payload.questionNumber, 1)
        XCTAssertEqual(question.payload.recordState, "active")
        XCTAssertEqual(question.payload.questionText?.contains("synthetic fixture"), true)

        let review = try XCTUnwrap(response.artifacts?.first { $0.envelope.type == "reviewThread" })
        XCTAssertEqual(review.payload.requestType, "interpretation-review")
        XCTAssertEqual(review.payload.questionID, "cq-1")
        XCTAssertEqual(review.payload.reviewRound, 1)
    }

    func testProjectHubDerivesCompleteCodeQuestionLifecycleWithoutChangingSemanticIdentity() throws {
        func artifact(_ id: String, _ type: String, _ payload: String, version: Int = 1) -> String {
            """
            {
              "envelope": {
                "id": "\(id)",
                "type": "\(type)",
                "createdAt": "2026-08-06T12:00:00.000Z",
                "updatedAt": "2026-08-06T12:00:00.000Z",
                "deletedAt": null,
                "version": \(version)
              },
              "payload": \(payload)
            }
            """
        }

        let artifacts = [
            artifact("cq-9", "codeQuestion", """
            {
              "schemaVersion": 1,
              "projectID": "project-1",
              "displayID": "Q-009",
              "questionNumber": 9,
              "title": "Exit enclosure continuity",
              "questionText": "Does the proposed enclosure maintain the required continuity?",
              "scope": "Synthetic filing review",
              "jurisdiction": "New York City",
              "recordState": "active",
              "definitionRevision": 3,
              "currentEvidenceSetVersion": 2,
              "currentAnalysisID": "analysis-2",
              "currentConclusionRevision": 2,
              "latestIssuedRecordID": "issued-2",
              "futureField": { "preserveDecode": true }
            }
            """),
            artifact("input-1", "questionInput", """
            {
              "id": "input-1",
              "questionID": "cq-9",
              "inputKind": "confirmedFact",
              "statement": "The enclosure serves three stories.",
              "state": "confirmed",
              "revision": 1
            }
            """),
            artifact("snapshot-b", "evidenceSnapshotV2", """
            {
              "id": "snapshot-b",
              "sourceIdentity": "Building Code 2022",
              "passageLocator": "BC 1023.5",
              "quotedText": "Openings and penetrations shall be protected.",
              "textHash": "hash-text-b",
              "sourceVersion": "2022"
            }
            """),
            artifact("snapshot-a", "evidenceSnapshotV2", """
            {
              "id": "snapshot-a",
              "sourceIdentity": "Building Code 2022",
              "passageLocator": "BC 1023.1",
              "quotedText": "Interior exit stairways shall be enclosed.",
              "textHash": "hash-text-a",
              "sourceVersion": 2022
            }
            """),
            artifact("set-2", "questionEvidenceSet", """
            {
              "id": "set-2",
              "questionID": "cq-9",
              "version": 2,
              "entries": [
                { "snapshotID": "snapshot-b", "role": "supporting", "analysisEligible": true },
                { "snapshotID": "snapshot-a", "role": "governing", "analysisEligible": true }
              ],
              "contentHash": "hash-evidence-set-2"
            }
            """),
            artifact("analysis-2", "questionAnalysis", """
            {
              "id": "analysis-2",
              "questionID": "cq-9",
              "definitionRevision": 3,
              "definitionHash": "hash-definition-3",
              "inputSnapshotIDs": ["input-1"],
              "inputSetHash": "hash-inputs",
              "evidenceSetID": "set-2",
              "evidenceSetVersion": 2,
              "evidenceSetHash": "hash-evidence-set-2",
              "dependencyHash": "hash-dependency",
              "researchAnswerID": "answer-1",
              "analysisPolicyID": "selected-evidence-only-v1",
              "citationValidation": "valid"
            }
            """),
            artifact("conclusion-2", "professionalConclusion", """
            {
              "id": "conclusion-2",
              "questionID": "cq-9",
              "revision": 2,
              "definitionRevision": 3,
              "evidenceSetID": "set-2",
              "evidenceSetVersion": 2,
              "evidenceSetHash": "hash-evidence-set-2",
              "conclusionText": "The proposed detail requires revision.",
              "reasoning": "The selected evidence requires protected continuity.",
              "citations": ["snapshot-a", "snapshot-b"],
              "assumptions": ["Submitted detail is current."],
              "unknowns": [],
              "aiAssistanceDisclosure": "AI assisted with organization; the professional authored the conclusion."
            }
            """),
            artifact("approval-2", "conclusionApproval", """
            {
              "id": "approval-2",
              "questionID": "cq-9",
              "conclusionID": "conclusion-2",
              "conclusionRevision": 2,
              "dependencyHash": "hash-dependency",
              "reviewRound": 2,
              "approvalBasis": "Reviewed against the approved evidence.",
              "approvedByUserID": "reviewer-1",
              "approvedAt": "2026-08-06T13:00:00.000Z"
            }
            """),
            artifact("review-9", "reviewThread", """
            {
              "questionID": "cq-9",
              "requestType": "interpretation-review",
              "reviewRound": 2,
              "status": "resolved",
              "title": "Confirm continuity interpretation",
              "body": "Reviewed and resolved."
            }
            """),
            artifact("ready-2", "codeMemoReadiness", """
            {
              "id": "ready-2",
              "questionID": "cq-9",
              "draftID": "memo-draft-2",
              "draftRevision": 2,
              "draftHash": "hash-draft-2",
              "checks": [{ "id": "citations", "label": "Citations", "ready": true, "message": "Validated" }]
            }
            """),
            artifact("memo-approval-2", "codeMemoApproval", """
            {
              "id": "memo-approval-2",
              "questionID": "cq-9",
              "draftID": "memo-draft-2",
              "draftRevision": 2,
              "draftHash": "hash-draft-2",
              "conclusionID": "conclusion-2",
              "conclusionRevision": 2,
              "conclusionHash": "hash-conclusion-2",
              "approvalBasis": "Approved for issue."
            }
            """),
            artifact("issued-1", "issuedDecisionRecord", """
            {
              "id": "issued-1",
              "questionID": "cq-9",
              "issueVersion": 1,
              "status": "superseded",
              "reportManifestID": "manifest-1",
              "componentVersions": { "definition": 2, "client": "web" },
              "componentHashes": { "memo": "hash-memo-1" },
              "successorID": "issued-2",
              "supersessionReason": "Definition revision 3 approved.",
              "issuedAt": "2026-08-05T12:00:00.000Z"
            }
            """),
            artifact("issued-2", "issuedDecisionRecord", """
            {
              "id": "issued-2",
              "questionID": "cq-9",
              "issueVersion": 2,
              "status": "issued",
              "reportManifestID": "manifest-2",
              "componentVersions": { "definition": 3, "evidenceSet": 2 },
              "componentHashes": { "memo": "hash-memo-2", "evidenceSet": "hash-evidence-set-2" },
              "predecessorID": "issued-1",
              "issuedAt": "2026-08-06T14:00:00.000Z"
            }
            """),
            artifact("promotion-1", "codeQuestionPromotion", """
            {
              "id": "promotion-1",
              "projectID": "project-1",
              "questionID": "cq-9",
              "sourceKind": "workboard",
              "sourceID": "workboard-1",
              "sourceLabel": "Project Workboard",
              "status": "linked",
              "recoveryCount": 1
            }
            """)
        ]
        let json = """
        {
          "schemaVersion": 1,
          "projects": [],
          "links": [],
          "artifacts": [\(artifacts.joined(separator: ","))],
          "researchConversations": [],
          "researchAnswers": [{
            "id": "answer-1",
            "conversationID": "conversation-1",
            "projectID": "project-1",
            "question": "Does continuity comply?",
            "conclusion": "The selected evidence identifies a continuity gap.",
            "evidenceCount": 2,
            "reviewStatus": "reviewed",
            "createdAt": "2026-08-06T12:30:00.000Z"
          }],
          "activity": [],
          "workboardPreview": null
        }
        """
        let foundation = try JSONDecoder().decode(
            BackendProjectFoundationResponse.self,
            from: Data(json.utf8)
        )
        let records = ProjectCodeQuestionRecord.records(
            artifacts: try XCTUnwrap(foundation.artifacts),
            researchAnswers: foundation.researchAnswers
        )
        let record = try XCTUnwrap(records.first)

        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(record.displayID, "Q-009")
        XCTAssertEqual(record.stage, .issue)
        XCTAssertEqual(record.stateLabel, "Issued v2")
        XCTAssertEqual(record.inputs.first?.payload.statement, "The enclosure serves three stories.")
        XCTAssertEqual(record.latestEvidenceSet?.payload.contentHash, "hash-evidence-set-2")
        XCTAssertEqual(record.evidenceSnapshots.map(\.id), ["snapshot-a", "snapshot-b"])
        XCTAssertEqual(record.evidenceSnapshots.map(\.payload.textHash), ["hash-text-a", "hash-text-b"])
        XCTAssertEqual(record.latestAnalysis?.payload.dependencyHash, "hash-dependency")
        XCTAssertFalse(record.analysisIsStale)
        XCTAssertEqual(record.researchAnswer?.id, "answer-1")
        XCTAssertEqual(record.latestConclusion?.payload.citations, ["snapshot-a", "snapshot-b"])
        XCTAssertEqual(record.latestIssuedRecord?.payload.reportManifestID, "manifest-2")
        XCTAssertEqual(record.issuedRecords.map { $0.payload.issueVersion }, [1, 2])
        XCTAssertEqual(record.issuedRecords.first?.payload.successorID, "issued-2")
        XCTAssertEqual(record.promotions.first?.payload.sourceLabel, "Project Workboard")
        XCTAssertEqual(record.memoReadiness.first?.payload.checks?.first?.id, "citations")
    }

    func testProjectHubOfflineCacheIsAccountScopedAndPreservesCodeQuestionArtifacts() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ProjectHubOfflineCache(directoryURL: directory)
        let data = Data(
            """
            {
              "schemaVersion": 1,
              "projects": [],
              "links": [],
              "artifacts": [{
                "envelope": {
                  "id": "cq-cache",
                  "type": "codeQuestion",
                  "createdAt": "2026-08-06T12:00:00.000Z",
                  "updatedAt": "2026-08-06T12:00:00.000Z",
                  "deletedAt": null,
                  "version": 1
                },
                "payload": {
                  "projectID": "project-cache",
                  "displayID": "Q-001",
                  "questionNumber": 1,
                  "title": "Cached question",
                  "questionText": "Does the cached record preserve identity?",
                  "definitionRevision": 1,
                  "recordState": "active"
                }
              }],
              "researchConversations": [],
              "researchAnswers": [],
              "activity": [],
              "workboardPreview": null
            }
            """.utf8
        )
        let foundation = try JSONDecoder().decode(BackendProjectFoundationResponse.self, from: data)
        let snapshot = ProjectHubSnapshot(
            projectID: "project-cache",
            notebookCards: [],
            researchConversations: [],
            researchAnswers: [],
            activity: [],
            reports: [],
            foundationArtifacts: try XCTUnwrap(foundation.artifacts)
        )

        try cache.store(snapshot, accountID: "account-a", projectID: snapshot.projectID, scope: "personal")
        let loaded = try XCTUnwrap(
            cache.load(
                ProjectHubSnapshot.self,
                accountID: "account-a",
                projectID: snapshot.projectID,
                scope: "personal"
            )
        )
        XCTAssertEqual(loaded.value.foundationArtifacts.first?.id, "cq-cache")
        XCTAssertEqual(
            ProjectCodeQuestionRecord.records(
                artifacts: loaded.value.foundationArtifacts,
                researchAnswers: loaded.value.researchAnswers
            ).first?.displayID,
            "Q-001"
        )
        XCTAssertNil(
            try cache.load(
                ProjectHubSnapshot.self,
                accountID: "account-b",
                projectID: snapshot.projectID,
                scope: "personal"
            )
        )
    }

    func testSearchSessionRelaunchRestoresQueryAndPositionsByAccountAndEdition() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ProjectHubOfflineCache(directoryURL: directory)
        let saved = SearchSessionSnapshot(query: "concrete", codeSectionIDs: [1, 3],
            resultPositionID: "result:1454", historyPositionID: "history:25", selectedResultID: 1454)
        try cache.store(saved, accountID: "a", projectID: "2022", scope: SearchSessionSnapshot.cacheScope)
        let expected = SearchSessionSnapshot(historyPositionID: "history:25")
        XCTAssertEqual(try SearchSessionSnapshot.load(cache: cache, accountID: "a", version: "2022"), expected)
        try saved.save(cache: cache, accountID: "a", version: "2022")
        let reopened = ProjectHubOfflineCache(directoryURL: directory)
        let encoded = try XCTUnwrap(reopened.load([String: String].self, accountID: "a",
            projectID: "2022", scope: SearchSessionSnapshot.cacheScope))
        XCTAssertEqual(encoded.value, ["historyPositionID": "history:25", "lastQuery": "concrete", "lastResult": "result:1454"])
        XCTAssertEqual(try SearchSessionSnapshot.load(cache: reopened, accountID: "a", version: "2022"),
                       SearchSessionSnapshot(query: "concrete", resultPositionID: "result:1454", historyPositionID: "history:25"))
        XCTAssertEqual(try SearchSessionSnapshot.load(cache: reopened, accountID: "b", version: "2022"), SearchSessionSnapshot())
        XCTAssertEqual(try SearchSessionSnapshot.load(cache: reopened, accountID: "a", version: "2014"), SearchSessionSnapshot())
        let other = SearchSessionSnapshot(historyPositionID: "history:53")
        try other.save(cache: reopened, accountID: "b", version: "2022")
        try SearchSessionSnapshot().save(cache: reopened, accountID: "a", version: "2022")
        XCTAssertEqual(try SearchSessionSnapshot.load(cache: reopened, accountID: "a", version: "2022"), SearchSessionSnapshot())
        try saved.save(cache: reopened, accountID: "a", version: "2022")
        try reopened.removeAccount(accountID: "a")
        XCTAssertEqual(try SearchSessionSnapshot.load(cache: reopened, accountID: "a", version: "2022"), SearchSessionSnapshot())
        XCTAssertThrowsError(try saved.save(cache: reopened, accountID: "a", version: "2022"))
        XCTAssertEqual(try SearchSessionSnapshot.load(cache: reopened, accountID: "b", version: "2022"), other)
    }

    func testNotebookPrefetchCannotReplaceLaterRevision() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ProjectHubOfflineCache(directoryURL: directory)
        let worker = ProjectHubOfflineCacheWorker.shared
        var card = NotebookCard(id: "test", version: 3, createdAt: "", updatedAt: "",
                                projectIDs: ["p"], title: "Saved", document: .init(document: []))
        try await worker.storeNotebookIfNewer(card, in: cache, accountID: "a", projectID: "p")
        card.version = 2
        card.title = "Older"
        try await worker.storeNotebookIfNewer(card, in: cache, accountID: "a", projectID: "p")
        XCTAssertEqual(try cache.load(NotebookCard.self, accountID: "a", projectID: "p",
                                      scope: "native-notebook-card:test")?.value.title, "Saved")
        XCTAssertNil(try cache.load(NotebookCard.self, accountID: "b", projectID: "p",
                                    scope: "native-notebook-card:test"))
        try cache.removeProject(accountID: "a", projectID: "p")
        XCTAssertNil(try cache.load(NotebookCard.self, accountID: "a", projectID: "p",
                                    scope: "native-notebook-card:test"))
    }

    func testProjectCacheUsesExistingSupportDirectorySpelling() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        for spelling in ["permitext", "Permitext"] {
            let support = base.appendingPathComponent(spelling == "permitext" ? "new" : "legacy", isDirectory: true)
            let root = support.appendingPathComponent(spelling, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let cacheURL = ProjectHubOfflineCache.defaultDirectoryURL(in: support)
            XCTAssertEqual(cacheURL.deletingLastPathComponent().lastPathComponent, spelling)
            let cache = ProjectHubOfflineCache(directoryURL: cacheURL)
            try SearchSessionSnapshot(historyPositionID: "history:25").save(cache: cache, accountID: "a", version: "v")
            let reopened = ProjectHubOfflineCache(directoryURL: ProjectHubOfflineCache.defaultDirectoryURL(in: support))
            XCTAssertEqual(try SearchSessionSnapshot.load(cache: reopened, accountID: "a", version: "v").historyPositionID, "history:25")
        }
    }

    @MainActor
    func testWorkspaceSelectionRestoresForOwnerAndIndependentReaderCannotOverwrite() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func model(_ id: String?, ownsSync: Bool = true) throws -> CodeLibraryViewModel {
            let defaults = isolatedEntitlementDefaults()
            let account = id.map {
                SignedInAccount(appUserID: $0, authProvider: .clerk,
                    authProviderUserID: $0, appleUserID: "", displayName: $0,
                    signedInAt: Date(), backendSessionToken: "test-token")
            }
            return CodeLibraryViewModel(
                userContentRepository: try UserDataStore(databaseURL: directory.appendingPathComponent("\(UUID().uuidString).sqlite")),
                continuityStore: ContinuityStore(defaults: defaults),
                readerThemeStore: ReaderThemeStore(defaults: defaults), preferencesDefaults: defaults,
                entitlementService: LocalEntitlementService(defaults: defaults),
                loadsInitialContent: false, loadsPersistedAccount: false,
                initialSignedInAccount: account, ownsAccountSync: ownsSync,
                privateCacheDirectoryURL: directory.appendingPathComponent("cache"))
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let first = try model("owner-a")
        first.selectedTab = .notes
        first.follow(.research)
        let note = try XCTUnwrap(first.previousVisit)
        first.follow(.browseSecondary)
        XCTAssertEqual(first.visits.map(\.origin), [.notes, .research])
        first.goBack(to: try XCTUnwrap(first.previousVisit))
        XCTAssertEqual(first.selectedTab, .research)
        first.goBack(to: note)
        XCTAssertEqual(first.selectedTab, .notes)
        XCTAssertNil(first.previousVisit)
        first.follow(.research)
        first.follow(.notes)
        XCTAssertTrue(first.visits.isEmpty)
        first.follow(.browse)
        first.endVisits()
        first.goBack(to: note)
        XCTAssertEqual(first.selectedTab, .browse)
        first.activeResearchConversationID = "conversation-a"
        first.selectedTab = .browseSecondary
        first.selectedTab = .research
        XCTAssertEqual(first.selectedReaderContext, .secondary)
        let other = try model("owner-b")
        XCTAssertEqual(other.selectedTab, .browse)
        XCTAssertNil(other.activeResearchConversationID)
        let secondary = try model("owner-a", ownsSync: false)
        secondary.selectedTab = .browseSecondary
        secondary.activeResearchConversationID = "must-not-replace"
        let reopened = try model("owner-a")
        XCTAssertEqual(reopened.selectedTab, .research)
        XCTAssertEqual(reopened.selectedReaderContext, .primary)
        XCTAssertEqual(other.selectedReaderContext, .primary)
        XCTAssertEqual(reopened.activeResearchConversationID, "conversation-a")
        reopened.activeResearchConversationID = nil
        XCTAssertNil(try model("owner-a").activeResearchConversationID)

        reopened.selectedTab = .browseSecondary
        let reopenedFromReader = try model("owner-a")
        XCTAssertEqual(reopenedFromReader.selectedTab, .browse)
        XCTAssertEqual(reopenedFromReader.selectedReaderContext, .primary)

        let guest = try model(nil)
        guest.selectedTab = .browseSecondary
        let reopenedGuest = try model(nil)
        XCTAssertEqual(reopenedGuest.selectedTab, .browse)
        XCTAssertEqual(reopenedGuest.selectedReaderContext, .primary)
    }

    @MainActor
    func testAssistantOfflineCopies() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ProjectHubOfflineCache(directoryURL: directory)
        let chat = ResearchConversation(id: "chat", title: "History", createdAt: "1", updatedAt: "2",
            primaryProjectID: "project", messages: [
                ResearchMessage(id: "q", role: "user", question: "Question", createdAt: "1"),
                ResearchMessage(id: "a", role: "assistant", answer: ResearchAnswer(answerText: "Saved answer"), createdAt: "2")
            ])
        try await ResearchConversationCacheLifecycle.prepareOfflineCopy(chat.summary, cache: cache,
            accountID: "owner", isCurrent: { true }, fetch: { chat })
        let reopened = ProjectHubOfflineCache(directoryURL: directory)
        func read(_ account: String) throws -> ResearchConversation? {
            try ResearchConversationCacheLifecycle.load(ResearchConversation.self, cache: reopened,
                accountID: account, conversationID: chat.id)?.value
        }
        XCTAssertEqual(try read("owner"), chat)
        XCTAssertNil(try read("other"))
        try await ResearchConversationCacheLifecycle.prepareOfflineCopy(chat.summary, cache: reopened,
            accountID: "owner", isCurrent: { true }) {
            XCTFail("An unchanged local conversation should not need a download")
            throw URLError(.notConnectedToInternet)
        }
        var newer = chat
        newer.updatedAt = "3"
        do {
            try await ResearchConversationCacheLifecycle.prepareOfflineCopy(newer.summary, cache: reopened,
                accountID: "owner", isCurrent: { true }) { throw URLError(.notConnectedToInternet) }
            XCTFail("Expected offline fetch failure")
        } catch { XCTAssertTrue(NativePrivateCachePolicy.permitsOfflineFallback(after: error)) }
        XCTAssertEqual(try read("owner")?.messages.last?.answer?.answerText, "Saved answer")
        var current = true
        try await ResearchConversationCacheLifecycle.prepareOfflineCopy(newer.summary, cache: reopened,
            accountID: "owner", isCurrent: { current }) { current = false; return newer }
        XCTAssertEqual(try read("owner"), chat)
        try await ResearchConversationCacheLifecycle.prepareOfflineCopy(newer.summary, cache: reopened,
            accountID: "owner", isCurrent: { true }) {
            try ResearchConversationCacheLifecycle.removeDeletedConversation(cache: reopened,
                accountID: "owner", conversationID: chat.id)
            return newer
        }
        XCTAssertNil(try read("owner"))
    }

    func testProjectResearchCacheRetainsOtherProjectsAndPartialPages() {
        func summary(_ id: String, project: String?) -> ResearchConversationSummary {
            ResearchConversation(id: id, title: id, createdAt: "2026-11-12T12:00:00Z",
                                 updatedAt: "2026-11-12T12:00:00Z", primaryProjectID: project).summary
        }
        let existing = [summary("old-a", project: "a"), summary("b", project: "b"), summary("unassigned", project: nil)]
        let page = [summary("new-a", project: "a")]
        let partial = NativeResearchHistory.mergingProjectPage(page, into: existing, projectID: "a", replacingProject: false)
        XCTAssertEqual(Set(partial.map(\.id)), ["new-a", "old-a", "b", "unassigned"])
        let complete = NativeResearchHistory.mergingProjectPage(page, into: existing, projectID: "a", replacingProject: true)
        XCTAssertEqual(Set(complete.map(\.id)), ["new-a", "b", "unassigned"])
        let removed = NativeResearchHistory.mergingProjectPage([], into: complete, projectID: "a", replacingProject: true)
        XCTAssertEqual(Set(removed.map(\.id)), ["b", "unassigned"])
        let pollutedPage = NativeResearchHistory.mergingProjectPage(existing, into: [], projectID: "a", replacingProject: true)
        XCTAssertEqual(pollutedPage.map(\.id), ["old-a"])
    }

    @MainActor
    func testProjectWorkspaceSwitchClearsConversationAndPendingPassages() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = isolatedEntitlementDefaults()
        LocalEntitlementService.setDebugPlan(.pro, defaults: defaults)
        let account = SignedInAccount(appUserID: "clerk:project-navigation", authProvider: .clerk,
            authProviderUserID: "project-navigation", appleUserID: "", displayName: "Navigation",
            signedInAt: Date(), backendSessionToken: "test-token")
        let store = try UserDataStore(databaseURL: directory.appendingPathComponent("projects.sqlite"))
        let library = CodeLibraryViewModel(userContentRepository: store,
            continuityStore: ContinuityStore(defaults: defaults), preferencesDefaults: defaults,
            entitlementService: LocalEntitlementService(defaults: defaults),
            loadsInitialContent: true, loadsPersistedAccount: false,
            initialSignedInAccount: account, ownsAccountSync: false)
        for _ in 0..<600 where !library.isInitialContentLoaded {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(library.isInitialContentLoaded)
        let first = try XCTUnwrap(library.createFolder(name: "First"))
        let second = try XCTUnwrap(library.createFolder(name: "Second"))
        XCTAssertNil(library.openProjectID)

        library.openProjectWorkspace(first.id)
        let firstWorkspaceSession = library.projectWorkspaceSessionID
        XCTAssertEqual(library.openProjectID, first.id)
        XCTAssertEqual(library.activeProjectID, first.id)
        XCTAssertEqual(library.readerSaveDestinationProject?.id, first.id)
        XCTAssertEqual(library.researchHistoryProjectFilter, library.backendProjectID(for: first.id))
        XCTAssertEqual(library.selectedTab, .bookmarks)
        XCTAssertEqual(ContinuityStore(defaults: defaults).load().activeProjectID, first.id)
        func queuedActiveProjectID() throws -> String? {
            try store.pendingSyncQueueItems(limit: 100).first { $0.entityType == .continuity }?.payload.values["activeProjectID"]
        }
        XCTAssertNil(try queuedActiveProjectID(), "Opening a Project must not write to the sync queue during the tap.")
        library.stopForegroundAutomaticSync()
        XCTAssertEqual(try queuedActiveProjectID(), String(first.id), "Backgrounding flushes the deferred continuity update.")
        library.activeResearchConversationID = "first-project-conversation"
        library.sendToResearch(ResearchSelectionRequest(sectionID: "101", selectedText: "First Project evidence"))
        let firstRequest = try XCTUnwrap(library.researchRequestIdentity)

        // Choosing another destination from Reader switches the entire workspace.
        library.selectReaderSaveDestination(.project(second.clientID))
        XCTAssertEqual(library.openProjectID, second.id)
        XCTAssertNotEqual(library.projectWorkspaceSessionID, firstWorkspaceSession)
        XCTAssertEqual(library.activeProjectID, second.id)
        XCTAssertEqual(library.readerSaveDestinationProject?.id, second.id)
        XCTAssertEqual(library.researchHistoryProjectFilter, library.backendProjectID(for: second.id))
        XCTAssertNil(library.activeResearchConversationID)
        XCTAssertTrue(library.pendingResearchSelections.isEmpty)
        XCTAssertNotEqual(library.researchRequestIdentity, firstRequest)
        XCTAssertTrue(library.researchHistoryIsPresented)

        library.activeResearchConversationID = "second-project-conversation"
        library.closeProjectWorkspace()
        XCTAssertNil(library.openProjectID)
        XCTAssertNil(library.activeProjectID)
        XCTAssertNil(library.activeResearchConversationID)
        XCTAssertEqual(library.selectedTab, .bookmarks)
        XCTAssertNil(try queuedActiveProjectID(), "Closing the Project overrides its pending open update.")
        library.openProjectWorkspace(-1)
        XCTAssertNil(library.openProjectID, "A missing Project cannot expose the workspace tabs")
        library.openProjectWorkspace(first.id)
        XCTAssertNotEqual(library.projectWorkspaceSessionID, firstWorkspaceSession,
                          "Reopening the same Project must reject work from its previous session")
        library.deleteFolder(id: first.id)
        XCTAssertNil(library.openProjectID, "Deleting the open Project returns to the chooser")
    }

    func testLegacyWorkspaceSelectionDecodesWithoutReaderContext() throws {
        let legacy = Data(#"{"tab":"browseSecondary","researchConversationID":null}"#.utf8)
        let decoded = try JSONDecoder().decode(NativeWorkspaceSelection.self, from: legacy)
        XCTAssertEqual(decoded.tab, .browseSecondary)
        XCTAssertNil(decoded.readerContext)
        let current = NativeWorkspaceSelection(tab: .bookmarks, researchConversationID: nil, readerContext: .secondary)
        let reopened = try JSONDecoder().decode(NativeWorkspaceSelection.self, from: JSONEncoder().encode(current))
        XCTAssertEqual(reopened.readerContext, .secondary)
        XCTAssertEqual(reopened.tab, .bookmarks)
    }

    func testResearchComposerDraftSurvivesRelaunchAndIsIsolatedAndDeleted() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ProjectHubOfflineCache(directoryURL: directory)
        try ResearchComposerDraftCache.save("Unsent question", cache: cache, accountID: "a", conversationID: "one")
        let reopened = ProjectHubOfflineCache(directoryURL: directory)
        XCTAssertEqual(try ResearchComposerDraftCache.load(cache: reopened, accountID: "a", conversationID: "one"), "Unsent question")
        XCTAssertNil(try ResearchComposerDraftCache.load(cache: reopened, accountID: "b", conversationID: "one"))
        XCTAssertNil(try ResearchComposerDraftCache.load(cache: reopened, accountID: "a", conversationID: "two"))
        try ResearchComposerDraftCache.save("", cache: reopened, accountID: "a", conversationID: "one")
        XCTAssertNil(try ResearchComposerDraftCache.load(cache: reopened, accountID: "a", conversationID: "one"))
        try ResearchComposerDraftCache.save("Another draft", cache: reopened, accountID: "a", conversationID: "one")
        try ResearchConversationCacheLifecycle.removeDeletedConversation(cache: reopened, accountID: "a", conversationID: "one")
        XCTAssertNil(try ResearchComposerDraftCache.load(cache: reopened, accountID: "a", conversationID: "one"))
    }

    func testDeletingOpenResearchConversationReturnsToHistory() {
        XCTAssertNil(
            ResearchConversationDeletionRoute.destinationConversationID(
                activeConversationID: "conversation-a",
                deletingConversationID: "conversation-a"
            )
        )
        XCTAssertEqual(
            ResearchConversationDeletionRoute.destinationConversationID(
                activeConversationID: "conversation-b",
                deletingConversationID: "conversation-a"
            ),
            "conversation-b"
        )
    }

    func testResearchQuestionAttemptPersistsForRelaunchAndCanBeRemovedAfterCompletion() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ProjectHubOfflineCache(directoryURL: directory)
        let attempt = ResearchQuestionAttempt(
            id: "stable-request-id",
            question: "What official guidance applies?"
        )

        try cache.store(
            attempt,
            accountID: "account-a",
            projectID: "conversation-a",
            scope: ResearchQuestionAttempt.cacheScope
        )
        let recovered = try XCTUnwrap(
            cache.load(
                ResearchQuestionAttempt.self,
                accountID: "account-a",
                projectID: "conversation-a",
                scope: ResearchQuestionAttempt.cacheScope
            )
        )
        XCTAssertEqual(recovered.value, attempt)
        XCTAssertNil(
            try cache.load(
                ResearchQuestionAttempt.self,
                accountID: "account-b",
                projectID: "conversation-a",
                scope: ResearchQuestionAttempt.cacheScope
            )
        )

        try cache.remove(
            accountID: "account-a",
            projectID: "conversation-a",
            scope: ResearchQuestionAttempt.cacheScope
        )
        XCTAssertNil(
            try cache.load(
                ResearchQuestionAttempt.self,
                accountID: "account-a",
                projectID: "conversation-a",
                scope: ResearchQuestionAttempt.cacheScope
            )
        )
    }

    func testQuestionFirstResearchCreationOmitsEmptySelections() throws {
        let request = ResearchConversationCreateRequest(
            auth: BackendAuthContext(accountUserID: "account-1", bearerToken: "token"),
            projectID: "project-1",
            selections: nil,
            originSurface: "ios-reader"
        )
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any]
        )

        XCTAssertNil(object["selections"])
        XCTAssertEqual(object["projectID"] as? String, "project-1")
        XCTAssertEqual(object["originSurface"] as? String, "ios-reader")
        XCTAssertEqual(object["analysisMode"] as? String, "conversation_only")
    }

    func testNativeResearchV2RequestUsesObservedEvidenceRevisionAndPreservesFullAsk() async throws {
        let host = "native-research-v2-\(UUID().uuidString.lowercased()).test"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScopedPermitextURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { ScopedPermitextURLProtocol.removeHandler(for: host); session.invalidateAndCancel() }
        let originalAsk = "Explain the names assigned to this code using only the selected passage."
        ScopedPermitextURLProtocol.install({ request in
            XCTAssertEqual(request.url?.path, "/research/conversations/message")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer native-test-token")
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: permitextRequestBody(request)) as? [String: Any])
            XCTAssertEqual(object["researchEngine"] as? String, "v2")
            XCTAssertEqual(object["analysisMode"] as? String, "conversation_only")
            XCTAssertEqual(object["expectedRevision"] as? Int, 7)
            XCTAssertEqual(object["expectedEvidenceSetVersion"] as? Int, 3)
            XCTAssertEqual(object["question"] as? String, originalAsk)
            XCTAssertEqual(object["requestID"] as? String, "same-retry-id")
            XCTAssertNil(object["answerMode"], "The native app cannot choose the old Fast or Verified pipeline.")
            let response: [String: Any] = ["conversation": [
                "id": "native-chat", "title": "Names of the Building Code", "titleSource": "summary",
                "starterQuestion": originalAsk, "revision": 8, "evidenceSetVersion": 3,
                "createdAt": "2026-11-10T12:00:00Z", "updatedAt": "2026-11-10T12:01:00Z",
                "projectContextReviewRequired": false, "sourceStatus": "current", "sources": [],
                "messages": [["id": "question", "role": "user", "question": originalAsk, "requestID": "same-retry-id", "createdAt": "2026-11-10T12:00:00Z"],
                             ["id": "answer", "role": "assistant", "requestID": "same-retry-id", "createdAt": "2026-11-10T12:01:00Z",
                              "answer": ["answerText": "The selected code is called the New York City Building Code. [S1]", "conclusion": "", "explanation": "",
                                         "researchEngine": "research-v2-20261110-r4", "verification": ["pass": true, "status": "passed"],
                                         "supportedPoints": [], "assumptions": [], "missingFacts": [], "evidenceLimitations": [], "followUpQuestions": [], "additionalEvidenceNeeded": [], "citations": []]]
                ]
            ]]
            return (200, try JSONSerialization.data(withJSONObject: response))
        }, for: host)
        let transport = PermitextBackendHTTPTransport(baseURL: try XCTUnwrap(URL(string: "https://\(host)/")), session: session)
        let client = PermitextBackendClient(transport: transport)
        let account = SignedInAccount(appUserID: "clerk:native-test", authProvider: .clerk, authProviderUserID: "native-test", appleUserID: "", displayName: "Native test", signedInAt: Date(), backendSessionToken: "native-test-token")
        let conversation = try await client.sendResearchMessage(account: account, conversationID: "native-chat", question: originalAsk, requestID: "same-retry-id", expectedRevision: 7, expectedEvidenceSetVersion: 3)
        XCTAssertEqual(conversation.title, "Names of the Building Code")
        XCTAssertEqual(conversation.summary.titleSource, "summary")
        XCTAssertEqual(conversation.summary.starterQuestion, originalAsk)
        XCTAssertEqual(conversation.revision, 8)
        XCTAssertEqual(conversation.evidenceSetVersion, 3)
        XCTAssertEqual(conversation.messages.last?.answer?.verification?.pass, true)
    }

    func testNativeResearchV2RejectsStaleContextAndFailedReviewWithoutReconciliationDelay() {
        for code in ["RESEARCH_CONTEXT_CHANGED", "RESEARCH_V2_DISABLED", "V2_REVIEW_FAILED"] {
            let error = PermitextBackendHTTPError.serverStatus(409, "Reopen the conversation.", code: code)
            XCTAssertFalse(ResearchRequestFailurePresentation.shouldReconcileCompletion(after: error))
        }
        XCTAssertTrue(ResearchRequestFailurePresentation.resolve(PermitextBackendHTTPError.serverStatus(422, nil, code: "V2_REVIEW_FAILED")).message.contains("has not shown the draft"))
    }

    func testNativeResearchPinRoundTripUsesOwnerAndPreservesHistoryMetadata() async throws {
        let host = "research-pin-\(UUID().uuidString.lowercased()).test"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScopedPermitextURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { ScopedPermitextURLProtocol.removeHandler(for: host); session.invalidateAndCancel() }
        ScopedPermitextURLProtocol.install({ request in
            XCTAssertEqual(request.url?.path, "/research/conversations/pin")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer pin-token")
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: permitextRequestBody(request)) as? [String: Any])
            XCTAssertEqual(object["conversationID"] as? String, "older-chat")
            let pinned = try XCTUnwrap(object["isPinned"] as? Bool)
            let conversation = ResearchConversation(id: "older-chat", title: "Original short title", createdAt: "before", updatedAt: "now", titleSource: "summary", isPinned: pinned, starterQuestion: "The entire original question")
            return (200, try JSONEncoder().encode(ResearchConversationResponse(conversation: conversation)))
        }, for: host)
        let client = PermitextBackendClient(transport: PermitextBackendHTTPTransport(baseURL: try XCTUnwrap(URL(string: "https://\(host)/")), session: session))
        let account = SignedInAccount(appUserID: "clerk:pin", authProvider: .clerk, authProviderUserID: "pin", appleUserID: "", displayName: "Pin test", signedInAt: Date(), backendSessionToken: "pin-token")
        for target in [true, false] {
            let result = try await client.pinResearchConversation(account: account, conversationID: "older-chat", isPinned: target)
            XCTAssertEqual(result.summary.isPinned, target)
            XCTAssertEqual(result.summary.titleSource, "summary")
            XCTAssertEqual(result.summary.starterQuestion, "The entire original question")
        }
    }

    func testNativeResearchProjectSnapshotRequiresTheReviewedHash() async throws {
        let host = "native-project-snapshot-\(UUID().uuidString.lowercased()).test"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScopedPermitextURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { ScopedPermitextURLProtocol.removeHandler(for: host); session.invalidateAndCancel() }
        let snapshot = ResearchProjectSnapshot(projectID: "project", projectInformation: ResearchProjectInformation(description: "Office renovation", facts: ["Occupancy: Group B (assumed)"]), contentHash: String(repeating: "a", count: 64))
        ScopedPermitextURLProtocol.install({ request in
            XCTAssertEqual(request.url?.path, "/research/conversations/project-context")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer native-test-token")
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: permitextRequestBody(request)) as? [String: Any])
            if object["preview"] as? Bool == true {
                return (200, try JSONEncoder().encode(ResearchProjectSnapshotResponse(snapshot: snapshot)))
            }
            XCTAssertEqual(object["include"] as? Bool, true)
            XCTAssertEqual(object["snapshotHash"] as? String, snapshot.contentHash)
            let conversation = ResearchConversation(id: "chat", title: "Office renovation facts", createdAt: "before", updatedAt: "now", assistantScope: ResearchAssistantScope(includeProjectContext: true, projectContext: snapshot))
            return (200, try JSONEncoder().encode(ResearchConversationResponse(conversation: conversation)))
        }, for: host)
        let client = PermitextBackendClient(transport: PermitextBackendHTTPTransport(baseURL: try XCTUnwrap(URL(string: "https://\(host)/")), session: session))
        let account = SignedInAccount(appUserID: "clerk:native-test", authProvider: .clerk, authProviderUserID: "native-test", appleUserID: "", displayName: "Native test", signedInAt: Date(), backendSessionToken: "native-test-token")
        let reviewed = try await client.researchProjectSnapshot(account: account, conversationID: "chat")
        let updated = try await client.updateResearchProjectSnapshot(account: account, conversationID: "chat", include: true, snapshotHash: reviewed.contentHash)
        XCTAssertEqual(updated.assistantScope?.projectContext?.projectInformation.facts, ["Occupancy: Group B (assumed)"])
        XCTAssertEqual(updated.assistantScope?.includeProjectContext, true)
    }

    func testReviewedResearchSelectionEncodesExplicitVisualApproval() throws {
        let selection = ResearchSelectionRequest(
            sectionID: "section-1107",
            selectedText: "The selected enacted accessibility passage.",
            visualSourceIDs: ["visual-source-figure"],
            visualReviewConfirmed: true
        )
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(selection)) as? [String: Any]
        )

        XCTAssertEqual(object["sectionID"] as? String, "section-1107")
        XCTAssertEqual(object["visualSourceIDs"] as? [String], ["visual-source-figure"])
        XCTAssertEqual(object["visualReviewConfirmed"] as? Bool, true)
    }

    func testResearchSelectionReviewDecodesVerifiedVisualInventory() throws {
        let data = Data(
            """
            {
              "selection": {
                "sectionID": "section-1107",
                "selectedText": "The selected enacted accessibility passage.",
                "codePrefix": "BC",
                "sectionNumber": "1107.2.2.7.3.1"
              },
              "requiresVisualReview": true,
              "maximumVisualSelections": 4,
              "visualSources": [{
                "id": "visual-source-figure",
                "kind": "image",
                "assetName": "figure-1107.png",
                "assetURL": "/code/assets/figure-1107.png",
                "mediaType": "image/png",
                "contentHash": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                "byteLength": 2048,
                "displayWidth": 800,
                "displayHeight": 600
              }]
            }
            """.utf8
        )

        let decoded = try JSONDecoder().decode(ResearchSelectionReviewResponse.self, from: data)

        XCTAssertTrue(decoded.requiresVisualReview)
        XCTAssertEqual(decoded.maximumVisualSelections, 4)
        XCTAssertEqual(decoded.selection.sectionID, "section-1107")
        XCTAssertEqual(decoded.visualSources.first?.assetName, "figure-1107.png")
        XCTAssertEqual(decoded.visualSources.first?.byteLength, 2048)
    }

    func testResearchFailurePresentsInsufficientEvidenceOutcome() {
        let error = PermitextBackendHTTPError.serverStatus(
            422,
            "per codes could not locate enacted text in the current authorized corpus for this question. Try a more specific code topic or citation.",
            code: "RESEARCH_EVIDENCE_NOT_FOUND"
        )

        XCTAssertEqual(error.statusCode, 422)
        XCTAssertEqual(error.serverCode, "RESEARCH_EVIDENCE_NOT_FOUND")
        XCTAssertEqual(
            ResearchRequestFailurePresentation.resolve(error).message,
            "per codes could not locate enacted text in the current authorized corpus for this question. Try a more specific code topic or citation. Your question is still here."
        )
    }

    func testInterruptedResearchMigrationPreservesIdentityAndRejectsExistingOrChangedContext() throws {
        let attempt = ResearchQuestionAttempt(id: "original", question: "Retained question", contextRevision: 2, startedAt: "2026-09-18T01:00:00Z")
        var conversation = ResearchConversation(id: "conversation", title: "Test", createdAt: "before", updatedAt: "now", contextRevision: 2)
        XCTAssertTrue(attempt.shouldRetainOnServer(conversation))
        XCTAssertEqual(attempt.retryAttempt.id, attempt.id)
        XCTAssertEqual(attempt.retryAttempt.contextRevision, 2)
        XCTAssertEqual(attempt.retryAttempt.startedAt, attempt.startedAt)
        conversation.contextRevision = 3
        XCTAssertFalse(attempt.shouldRetainOnServer(conversation))
        conversation.contextRevision = 2
        conversation.messages = [ResearchMessage(id: "server", role: "user", question: attempt.question, requestID: attempt.id, createdAt: "now")]
        XCTAssertFalse(attempt.shouldRetainOnServer(conversation))
        let legacy = try JSONDecoder().decode(ResearchQuestionAttempt.self, from: Data(#"{"id":"old","question":"Legacy retained question"}"#.utf8))
        XCTAssertNil(legacy.contextRevision)
        XCTAssertTrue(legacy.shouldRetainOnServer(conversation))
        XCTAssertEqual(legacy.id, "old")
    }

    func testServerResearchFailureRestoresOriginalRequestWithoutLocalCache() throws {
        let data = Data(#"{"id":"server-question","role":"user","question":"Original question","requestID":"original-request","createdAt":"2026-09-18T00:00:00Z","failure":{"code":"INVALID_RESEARCH_RESPONSE","status":"failed","failedAt":"2026-09-18T00:01:00Z","message":"Unsafe diagnostic detail"}}"#.utf8)
        let message = try JSONDecoder().decode(ResearchMessage.self, from: data)
        XCTAssertEqual(try JSONDecoder().decode(ResearchMessage.self, from: JSONEncoder().encode(message)), message)
        let attempt = try XCTUnwrap(ResearchQuestionAttempt.recover(messages: [message], cached: nil))
        XCTAssertEqual(attempt.id, "original-request")
        XCTAssertEqual(attempt.question, "Original question")
        XCTAssertEqual(attempt.retryAttempt.id, attempt.id)
        XCTAssertNil(attempt.retryAttempt.failure)
        XCTAssertEqual(attempt.recoveryMessage, "Assistant could not finish generating a complete answer. Your question is still here.")
        XCTAssertEqual(ResearchQuestionAttempt.recover(messages: [message], cached: attempt), attempt)
        var completedQuestion = message
        completedQuestion.failure = nil
        let answer = ResearchMessage(id: "answer", role: "assistant", answer: ResearchAnswer(conclusion: "Completed"), requestID: attempt.id, createdAt: "now")
        XCTAssertNil(ResearchQuestionAttempt.recover(messages: [completedQuestion, answer], cached: attempt))
        XCTAssertTrue(ResearchRequestReconciliation.matchesCompletedAttempt(messages: [completedQuestion, answer], requestID: attempt.id, question: attempt.question, priorMessageIDs: [message.id]))
        var cancelled = message
        cancelled.requestID = "older-request"
        cancelled.failure = ResearchMessageFailure(code: "CANCELLED", status: "cancelled", failedAt: "before", message: "unsafe")
        XCTAssertNotNil(ResearchQuestionAttempt.serverFailure(cancelled, messages: [cancelled, message]))
        XCTAssertEqual(ResearchQuestionAttempt.recover(messages: [cancelled, message], cached: nil)?.id, attempt.id)
        XCTAssertEqual(ResearchQuestionAttempt.serverFailure(cancelled, messages: [cancelled])?.recoveryMessage, "Assistant was cancelled. Your question is still here.")
        var migrated = message
        migrated.failure = ResearchMessageFailure(code: "RESEARCH_INTERRUPTED", status: "failed", failedAt: "now", message: "Client recovery")
        let restoredMigration = try XCTUnwrap(ResearchQuestionAttempt.serverFailure(migrated, messages: [migrated]))
        XCTAssertEqual(restoredMigration.recoveryMessage, "Assistant was interrupted before an answer was saved. Your question is still here.")
        XCTAssertEqual(restoredMigration.startedAt, message.createdAt)
        XCTAssertEqual(restoredMigration.retryAttempt.startedAt, message.createdAt)
        var legacy = message
        legacy.failure = nil
        XCTAssertNil(ResearchQuestionAttempt.recover(messages: [legacy], cached: nil))
    }

    func testResearchGenerationAndEvidenceCheckFailuresUseDistinctCopy() {
        XCTAssertEqual(ResearchRequestFailurePresentation.resolve(PermitextBackendHTTPError.serverStatus(502, "unsafe", code: "INVALID_RESEARCH_RESPONSE")).message, "Assistant could not finish generating a complete answer. Your question is still here.")
        XCTAssertEqual(ResearchRequestFailurePresentation.resolve(PermitextBackendHTTPError.serverStatus(502, "unsafe", code: "INVALID_RESEARCH_VERIFICATION")).message, "Assistant could not complete its evidence check. Your question is still here.")
        XCTAssertEqual(ResearchRequestFailurePresentation.resolve(PermitextBackendHTTPError.serverStatus(502, "unsafe", code: "RESEARCH_VERIFICATION_FAILED")).message, "per codes could not confirm that the draft answer was supported by the cited sources, so it has not shown the draft. This does not mean your question cannot be answered. Try asking about one specific provision, or open the relevant code passage and ask from there. Your question is still here.")
    }

    func testInterruptedResearchMigrationUsesAuthenticatedMetadataEndpoint() async throws {
        let host = "research-retain-\(UUID().uuidString.lowercased()).test"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScopedPermitextURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { ScopedPermitextURLProtocol.removeHandler(for: host); session.invalidateAndCancel() }
        ScopedPermitextURLProtocol.install({ request in
            XCTAssertEqual(request.url?.path, "/research/conversations/retain-interrupted-question")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: permitextRequestBody(request)) as? [String: Any])
            XCTAssertEqual(object["question"] as? String, "Retained question")
            XCTAssertEqual(object["contextRevision"] as? Int, 2)
            let requestID = try XCTUnwrap(object["requestID"] as? String)
            if requestID == "stopped-request" {
                XCTAssertEqual(object["stoppedRevision"] as? Int, 7)
            } else {
                XCTAssertEqual(requestID, "original-request")
                XCTAssertNil(object["stoppedRevision"])
            }
            let conversation = ResearchConversation(id: "conversation", title: "Retained", createdAt: "before", updatedAt: "now", contextRevision: 2)
            return (200, try JSONEncoder().encode(ResearchRetainInterruptedResponse(conversation: conversation, requestID: requestID, retained: true, replayed: false)))
        }, for: host)
        let transport = PermitextBackendHTTPTransport(baseURL: try XCTUnwrap(URL(string: "https://\(host)/")), session: session)
        let client = PermitextBackendClient(transport: transport)
        let account = SignedInAccount(appUserID: "clerk:retain", authProvider: .clerk, authProviderUserID: "retain", appleUserID: "", displayName: "Test", signedInAt: Date(), backendSessionToken: "test-token")
        let result = try await client.retainInterruptedResearch(account: account, conversationID: "conversation", attempt: ResearchQuestionAttempt(id: "original-request", question: "Retained question", contextRevision: 2), contextRevision: 2)
        XCTAssertEqual(result.id, "conversation")
        let stopped = ResearchQuestionAttempt(id: "stopped-request", question: "Retained question", contextRevision: 2, stoppedRevision: 7)
        let stoppedResult = try await client.retainInterruptedResearch(account: account, conversationID: "conversation", attempt: stopped, contextRevision: 2)
        XCTAssertEqual(stoppedResult.id, "conversation")
    }

    func testResearch409RetainsAuthoritativeConversationForRecovery() async throws {
        let host = "research-recovery-\(UUID().uuidString.lowercased()).test"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScopedPermitextURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer {
            ScopedPermitextURLProtocol.removeHandler(for: host)
            session.invalidateAndCancel()
        }

        ScopedPermitextURLProtocol.install({ request in
            let body = try permitextRequestBody(request)
            let object = try XCTUnwrap(
                JSONSerialization.jsonObject(with: body) as? [String: Any]
            )
            let conversationID = try XCTUnwrap(object["conversationID"] as? String)
            let isProjectReview = conversationID == "conversation-project-review"
            let conversation = ResearchConversation(
                id: conversationID,
                title: "Recovery contract",
                createdAt: "2026-08-26T12:00:00.000Z",
                updatedAt: "2026-08-26T12:01:00.000Z",
                primaryProjectID: isProjectReview ? "project-1" : nil,
                projectContext: isProjectReview
                    ? ResearchProjectContext(
                        projectID: "project-1",
                        facts: ["Occupancy is Group B."],
                        source: "user-provided",
                        updatedAt: "2026-08-26T12:01:00.000Z"
                    )
                    : nil,
                projectContextReviewRequired: isProjectReview,
                sourceStatus: isProjectReview ? "current" : "changed"
            )
            let conversationData = try JSONEncoder().encode(conversation)
            let conversationObject = try XCTUnwrap(
                JSONSerialization.jsonObject(with: conversationData) as? [String: Any]
            )
            let payload: [String: Any] = [
                "error": isProjectReview
                    ? "Confirm the updated Project facts before continuing."
                    : "Refresh the changed enacted source before continuing.",
                "code": isProjectReview
                    ? "RESEARCH_PROJECT_REVIEW_REQUIRED"
                    : "RESEARCH_SOURCE_CHANGED",
                "conversation": conversationObject
            ]
            return (409, try JSONSerialization.data(withJSONObject: payload))
        }, for: host)

        let transport = PermitextBackendHTTPTransport(
            baseURL: try XCTUnwrap(URL(string: "https://\(host)/")),
            session: session
        )
        let client = PermitextBackendClient(transport: transport)
        let account = SignedInAccount(
            appUserID: "clerk:research-recovery",
            authProvider: .clerk,
            authProviderUserID: "research-recovery",
            appleUserID: "",
            displayName: "Research Recovery",
            signedInAt: Date(),
            backendSessionToken: "test-token"
        )

        for conversationID in ["conversation-source-changed", "conversation-project-review"] {
            do {
                _ = try await client.sendResearchMessage(
                    account: account,
                    conversationID: conversationID,
                    question: "What changed?",
                    requestID: "request-\(conversationID)",
                    expectedRevision: 4,
                    expectedEvidenceSetVersion: 2
                )
                XCTFail("Expected the backend recovery response to remain a 409.")
            } catch let error as PermitextBackendHTTPError {
                let authoritative = try XCTUnwrap(
                    ResearchAuthoritativeConversationRecovery.conversation(
                        from: error,
                        matching: conversationID
                    )
                )
                XCTAssertEqual(authoritative.id, conversationID)
                if conversationID == "conversation-source-changed" {
                    XCTAssertEqual(authoritative.sourceStatus, "changed")
                    XCTAssertFalse(authoritative.projectContextReviewRequired)
                } else {
                    XCTAssertEqual(authoritative.sourceStatus, "current")
                    XCTAssertTrue(authoritative.projectContextReviewRequired)
                    XCTAssertEqual(authoritative.projectContext?.facts, ["Occupancy is Group B."])
                }
                XCTAssertNil(
                    ResearchAuthoritativeConversationRecovery.conversation(
                        from: error,
                        matching: "different-conversation"
                    )
                )
            }
        }
    }

    @MainActor
    func testNewAssignedProjectSyncsBeforeResearchConversationCreation() async throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("permitext-research-project-sync-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: databaseURL.path + suffix)
            }
        }

        let host = "research-project-sync-\(UUID().uuidString.lowercased()).test"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScopedPermitextURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer {
            ScopedPermitextURLProtocol.removeHandler(for: host)
            session.invalidateAndCancel()
        }

        let recorder = ResearchRequestPathRecorder()
        let importedFacts = [
            ProjectStructuredFact(
                id: "nyc-planning:bbl",
                key: "bbl",
                label: "BBL",
                value: "2028500003",
                status: "sourced",
                source: "nyc-planning",
                sourceText: "NYC Planning MapPLUTO",
                updatedAt: Date(timeIntervalSince1970: 1_787_745_600)
            ),
            ProjectStructuredFact(
                id: "nyc-planning:zoning-districts",
                key: "zoning-districts",
                label: "Zoning District(s)",
                value: "R8A",
                status: "sourced",
                source: "nyc-planning",
                sourceText: "NYC Planning mapped zoning layers",
                updatedAt: Date(timeIntervalSince1970: 1_787_745_600)
            )
        ]
        ScopedPermitextURLProtocol.install({ request in
            let path = request.url?.path ?? ""
            let body = try permitextRequestBody(request)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .custom { _, encoder in
                var container = encoder.singleValueContainer()
                try container.encode("2026-08-26T12:00:00.000Z")
            }

            switch path {
            case "/projects/property/lookup":
                recorder.record(path)
                let lookup = try decoder.decode(BackendProjectPropertyLookupRequest.self, from: body)
                guard lookup.address == "1760 Jerome Ave, Bronx" else {
                    return (422, Data(#"{"error":"Unexpected property address."}"#.utf8))
                }
                let response = BackendProjectPropertyLookupResponse(
                    property: BackendProjectPropertyContext(
                        schemaVersion: 1,
                        query: lookup.address,
                        normalizedAddress: "1760 JEROME AVENUE, Bronx, NY 10453",
                        bbl: "2028500003",
                        zolaURL: "https://zola.planninglabs.nyc/l/lot/2/2850/3",
                        retrievedAt: Date(timeIntervalSince1970: 1_787_745_600),
                        source: BackendProjectPropertyLookupSource(
                            agency: "NYC Department of City Planning",
                            datasets: ["MapPLUTO", "Zoning Tax Lot Database"]
                        ),
                        structuredFacts: importedFacts,
                        warnings: ["Tax-lot facts do not establish zoning-lot composition."]
                    )
                )
                return (200, try encoder.encode(response))

            case "/sync/push":
                recorder.record(path)
                let push = try decoder.decode(BackendUserContentPushRequest.self, from: body)
                let project = push.batch.mutations.compactMap { mutation -> ServerProjectRecord? in
                    guard case .project(let record) = mutation else { return nil }
                    return record
                }.first
                guard project?.address == "1760 JEROME AVENUE, Bronx, NY 10453",
                      project?.structuredFacts == importedFacts
                else {
                    return (422, Data(#"{"error":"Imported Project facts were not synchronized."}"#.utf8))
                }
                let response = BackendUserContentPushResponse(
                    acceptedMutationIDs: push.batch.mutations.map(\.recordID),
                    rejectedMutationIDs: [],
                    rejectionReasons: [:],
                    serverTime: Date(timeIntervalSince1970: 1_787_745_600)
                )
                return (200, try encoder.encode(response))

            case "/research/conversations/create":
                recorder.record(path)
                guard recorder.contains("/sync/push") else {
                    return (404, Data(#"{"error":"Project was not synced first."}"#.utf8))
                }
                let create = try decoder.decode(ResearchConversationCreateRequest.self, from: body)
                let response = ResearchConversationResponse(
                    conversation: ResearchConversation(
                        id: "research-after-project-sync",
                        title: "New Project Research",
                        createdAt: "2026-08-26T12:00:00.000Z",
                        updatedAt: "2026-08-26T12:00:00.000Z",
                        primaryProjectID: create.projectID
                    )
                )
                return (200, try encoder.encode(response))

            default:
                return (404, Data(#"{"error":"Unexpected test route."}"#.utf8))
            }
        }, for: host)

        let defaults = isolatedEntitlementDefaults()
        LocalEntitlementService.setDebugPlan(.pro, defaults: defaults)
        let store = try UserDataStore(databaseURL: databaseURL)
        let account = SignedInAccount(
            appUserID: "clerk:new-project-research",
            authProvider: .clerk,
            authProviderUserID: "new-project-research",
            appleUserID: "",
            displayName: "New Project Research",
            signedInAt: Date(),
            backendSessionToken: "test-token"
        )
        let transport = PermitextBackendHTTPTransport(
            baseURL: try XCTUnwrap(URL(string: "https://\(host)/")),
            session: session
        )
        let client = PermitextBackendClient(transport: transport)
        let model = CodeLibraryViewModel(
            userContentRepository: store,
            continuityStore: ContinuityStore(defaults: defaults),
            readerThemeStore: ReaderThemeStore(defaults: defaults),
            preferencesDefaults: defaults,
            entitlementService: LocalEntitlementService(defaults: defaults),
            accountBackendClient: client,
            syncBackend: client,
            loadsInitialContent: true,
            loadsPersistedAccount: false,
            initialSignedInAccount: account,
            ownsAccountSync: false
        )

        for _ in 0..<200 where !model.isInitialContentLoaded {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(model.isInitialContentLoaded)
        let property = try await model.projectPropertyContext(address: "1760 Jerome Ave, Bronx")
        XCTAssertEqual(property.structuredFacts, importedFacts)
        let folder = try XCTUnwrap(
            model.createFolder(
                name: "Immediate Research Project",
                address: property.normalizedAddress,
                structuredFacts: property.structuredFacts
            )
        )
        XCTAssertNotEqual(folder.syncState, .synced)
        let projectID = try XCTUnwrap(model.backendProjectID(for: folder.id))

        let conversation = try await model.createResearchConversation(
            selections: [],
            projectID: projectID
        )

        XCTAssertEqual(conversation.primaryProjectID, projectID)
        XCTAssertEqual(model.folder(id: folder.id)?.syncState, .synced)
        XCTAssertEqual(
            recorder.snapshot().filter {
                $0 == "/projects/property/lookup" ||
                $0 == "/sync/push" ||
                $0 == "/research/conversations/create"
            },
            ["/projects/property/lookup", "/sync/push", "/research/conversations/create"]
        )
    }

    func testResearchAnswerDecodesCrossPlatformTrustAndContextDetails() throws {
        let data = Data(
            """
            {
              "mode": "openai",
              "answerText": "The enacted provision controls; DOB guidance is supporting context.",
              "conclusion": "The enacted provision controls.",
              "explanation": "DOB guidance is supporting context.",
              "codeEdition": "2022 NYC Construction Codes",
              "codeBasis": {
                "disclosure": "Sources searched: 2022 NYC Construction Codes",
                "limitation": "Zoning was not searched."
              },
              "sourceSummary": {
                "enactedProvisionCount": 2,
                "citedProvisionCount": 1,
                "supportingCitationCount": 1,
                "reviewedOnlyProvisionCount": 1,
                "supportingWebSourceCount": 1,
                "unresolvedProjectFactCount": 0
              },
              "factUsage": {
                "projectContext": ["Exterior wall assembly uses foam plastic."],
                "conversation": ["The building is fully sprinklered."],
                "other": []
              },
              "supportedPoints": [],
              "assumptions": [],
              "missingFacts": [],
              "evidenceLimitations": ["DOB guidance is noncontrolling."],
              "followUpQuestions": [],
              "additionalEvidenceNeeded": [],
              "supportingSources": [{
                "id": "web-source-bb-2022-013",
                "title": "Buildings Bulletin 2022-013",
                "publisher": "NYC Department of Buildings",
                "url": "https://www.nyc.gov/assets/buildings/bldgs_bulletins/bb_2022-013.pdf",
                "authorityClass": "official_guidance",
                "role": "supporting",
                "claim": "The bulletin discusses fireblocking in exterior wall assemblies."
              }],
              "citations": []
            }
            """.utf8
        )

        let answer = try JSONDecoder().decode(ResearchAnswer.self, from: data)

        XCTAssertEqual(answer.mode, "openai")
        XCTAssertEqual(answer.codeBasis?.disclosure, "Sources searched: 2022 NYC Construction Codes")
        XCTAssertEqual(answer.sourceSummary?.supportingWebSourceCount, 1)
        XCTAssertEqual(answer.factUsage?.projectContext?.first, "Exterior wall assembly uses foam plastic.")
        XCTAssertEqual(answer.factUsage?.conversation?.first, "The building is fully sprinklered.")
        XCTAssertEqual(answer.supportingSources?.first?.title, "Buildings Bulletin 2022-013")
        XCTAssertEqual(answer.supportingSources?.first?.claim, "The bulletin discusses fireblocking in exterior wall assemblies.")
        XCTAssertEqual(
            answer.supportingSources?.first?.webURL?.absoluteString,
            "https://www.nyc.gov/assets/buildings/bldgs_bulletins/bb_2022-013.pdf"
        )
        XCTAssertEqual(answer.supportingSources?.first?.displayTitle, "Buildings Bulletin 2022-013")
        XCTAssertEqual(
            answer.researchSourceBoundaryText,
            "Cited 1 enacted provision · 1 supporting citation · 1 additional provision reviewed · No unresolved project facts identified · 1 evidence limit"
        )
    }

    func testResearchConversationDecodesSharedV6ClientResponseContract() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixtureURL = repositoryRoot
            .appendingPathComponent("permitext-sync-server/tests/fixtures/research-client-response-v1.json")
        let response = try JSONDecoder().decode(
            ResearchConversationMessageResponse.self,
            from: Data(contentsOf: fixtureURL)
        )
        let answer = try XCTUnwrap(response.conversation.messages.last?.answer)

        XCTAssertEqual(response.requestID, "request-contract-v1")
        XCTAssertEqual(answer.authorityStatus, "conditional")
        XCTAssertEqual(answer.authorityLabel, "Conditional on Project facts")
        XCTAssertEqual(answer.sourceAsOf, "2026-08-28T02:26:08.978Z")
        XCTAssertEqual(answer.factUsage?.projectContext, ["Occupancy: Group R-2"])
        XCTAssertEqual(answer.supportedPoints.first?.sourceIDs, ["passage-contract-v1"])
        XCTAssertEqual(answer.citations.first?.corpusID, "nyc-2022-construction-codes")
        XCTAssertEqual(answer.supportingSources?.first?.authorityClass, "official_guidance")
        XCTAssertEqual(answer.codeBasis?.searchedCorpora?.first?.applicabilityStatus, "current-enacted-edition")
        XCTAssertEqual(answer.codeBasis?.pinnedCorpora?.first?.applicabilityStatus, "historical")
        XCTAssertEqual(
            answer.researchCorpusMetadataLines,
            [
                "Searched · 2022 NYC Construction Codes · Edition: 2022 New York City Construction Codes · Applicability: Current enacted edition",
                "Explicit evidence · 1968 NYC Building Code · Edition: 1968 NYC Building Code — historical · Applicability: Historical"
            ]
        )

        let copied = answer.structuredCopyText(sourceStatus: response.conversation.sourceStatus)
        XCTAssertTrue(copied.contains("Corpus basis"))
        XCTAssertTrue(copied.contains("Applicability: Current enacted edition"))
        XCTAssertTrue(copied.contains("Conditional on Project facts"))
        XCTAssertTrue(copied.contains("Confirm the enclosure rating and material."))
        XCTAssertTrue(copied.contains("not an official interpretation"))
    }

    func testResearchAnswerProjectContextBoundaryAndSupportingSourceFallbacks() throws {
        let data = Data(
            """
            {
              "mode": "project_context",
              "conclusion": "The saved Project facts identify the property.",
              "explanation": "No enacted code conclusion was requested.",
              "sourceSummary": {
                "projectFactCount": 3,
                "sourcedProjectFactCount": 2,
                "unresolvedProjectFactCount": 0
              },
              "supportedPoints": [],
              "assumptions": [],
              "missingFacts": [],
              "evidenceLimitations": [],
              "followUpQuestions": [],
              "additionalEvidenceNeeded": [],
              "citations": []
            }
            """.utf8
        )

        let answer = try JSONDecoder().decode(ResearchAnswer.self, from: data)
        XCTAssertEqual(answer.sourceSummary?.projectFactCount, 3)
        XCTAssertEqual(answer.sourceSummary?.sourcedProjectFactCount, 2)
        XCTAssertEqual(
            answer.researchSourceBoundaryText,
            "Based on 3 saved Project facts · No unresolved project facts identified · No additional evidence limits identified"
        )

        let publisherFallback = ResearchSupportingSource(
            title: "  ",
            publisher: "NYC Department of Buildings",
            url: "ftp://example.com/not-allowed"
        )
        XCTAssertEqual(publisherFallback.displayTitle, "NYC Department of Buildings")
        XCTAssertNil(publisherFallback.webURL)

        let genericFallback = ResearchSupportingSource(title: "", publisher: "")
        XCTAssertEqual(genericFallback.displayTitle, "Supporting source")

        XCTAssertNil(ResearchSupportingSource(url: "http://www.nyc.gov/not-secure").webURL)
        XCTAssertEqual(
            ResearchSupportingSource(url: "https://www.nyc.gov/official").webURL?.absoluteString,
            "https://www.nyc.gov/official"
        )
    }

    func testNotebookAnswersResolveFollowUpsByMessageAndRequestID() {
        let answer = ResearchAnswer(answerText: "Saved answer")
        let chat = ResearchConversation(id: "chat", title: "Renamed conversation", createdAt: "1", updatedAt: "2",
            starterQuestion: "First", messages: [
                ResearchMessage(id: "q1", role: "user", question: "First", requestID: "one", createdAt: "1"),
                ResearchMessage(id: "a1", role: "assistant", answer: answer, requestID: "one", createdAt: "1"),
                ResearchMessage(id: "q2", role: "user", question: "Follow-up", requestID: "two", createdAt: "2"),
                ResearchMessage(id: "q3", role: "user", question: "Concurrent", requestID: "three", createdAt: "3"),
                ResearchMessage(id: "a2", role: "assistant", answer: answer, requestID: "two", createdAt: "4"),
                ResearchMessage(id: "orphan", role: "assistant", answer: answer, requestID: "missing", createdAt: "5"),
                ResearchMessage(id: "q4", role: "user", question: "Legacy", createdAt: "6"),
                ResearchMessage(id: "a4", role: "assistant", answer: answer, createdAt: "7")
            ])
        XCTAssertEqual(chat.questionsByAnswerID, ["a1": "First", "a2": "Follow-up", "a4": "Legacy"])
    }

    func testResearchSourceDateUsesLocalTimeAndKeepsDateOnlyValues() throws {
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        var answer = ResearchAnswer(
            mode: "openai",
            conclusion: "",
            explanation: "",
            supportedPoints: [],
            assumptions: [],
            missingFacts: [],
            evidenceLimitations: [],
            followUpQuestions: [],
            additionalEvidenceNeeded: [],
            citations: []
        )

        answer.sourceAsOf = "2026-08-25T23:30:00-04:00"
        XCTAssertEqual(answer.researchSourceDateLabel(in: newYork), "2026-08-25")
        XCTAssertEqual(answer.researchSourceDateLabel(in: utc), "2026-08-26")

        answer.sourceAsOf = "2026-12-23T04:04:05.678Z"
        XCTAssertEqual(answer.researchSourceDateLabel(in: newYork), "2026-12-22")
        XCTAssertEqual(answer.researchSourceDateLabel(in: utc), "2026-12-23")
        let localDate = try XCTUnwrap(answer.researchSourceDateLabel(in: .current))
        XCTAssertTrue(answer.structuredCopyText(sourceStatus: "current").contains("Sources checked: \(localDate)"))

        answer.sourceAsOf = "2026-08-25"
        XCTAssertEqual(answer.researchSourceDateLabel(in: newYork), "2026-08-25")
        XCTAssertEqual(answer.researchSourceDateLabel, "2026-08-25")

        answer.sourceAsOf = "not-a-date"
        XCTAssertNil(answer.researchSourceDateLabel)
    }

    func testResearchAnswerOfficialGuidanceBoundaryDoesNotClaimEnactedSupport() throws {
        let data = Data(
            """
            {
              "mode": "openai",
              "authorityStatus": "official_supporting_guidance",
              "authorityLabel": "Official supporting guidance — noncontrolling",
              "conclusion": "Official supporting guidance — noncontrolling and not an enacted-code conclusion.",
              "explanation": "- DOB guidance claim.",
              "sourceSummary": {
                "enactedProvisionCount": 16,
                "contextualProvisionCount": 4,
                "citedProvisionCount": 0,
                "supportingWebSourceCount": 4,
                "unresolvedProjectFactCount": 0
              },
              "supportedPoints": [],
              "assumptions": [],
              "missingFacts": [],
              "evidenceLimitations": ["The assembled enacted evidence did not establish the requested rule."],
              "followUpQuestions": [],
              "additionalEvidenceNeeded": [],
              "supportingSources": [{
                "id": "web-source-boiler",
                "title": "Boiler Compliance",
                "publisher": "NYC Department of Buildings",
                "url": "https://www.nyc.gov/site/buildings/safety/boiler-compliance.page",
                "authorityClass": "official_guidance",
                "role": "supporting",
                "claim": "DOB guidance claim."
              }],
              "citations": []
            }
            """.utf8
        )

        let answer = try JSONDecoder().decode(ResearchAnswer.self, from: data)
        XCTAssertEqual(
            answer.researchSourceBoundaryText,
            "Based on 1 approved official supporting source · No enacted provision cited · No unresolved project facts identified · 1 evidence limit"
        )
        XCTAssertEqual(answer.sourceSummary?.supportingWebSourceCount, 4)
        XCTAssertFalse(answer.researchSourceBoundaryText.contains("Based on 16 enacted provisions"))

        let duplicateFallbackData = Data(
            """
            {
              "mode": "openai",
              "authorityStatus": "official_supporting_guidance",
              "conclusion": "Official guidance only.",
              "explanation": "Two claims from one source.",
              "sourceSummary": {},
              "supportedPoints": [],
              "assumptions": [],
              "missingFacts": [],
              "evidenceLimitations": [],
              "followUpQuestions": [],
              "additionalEvidenceNeeded": [],
              "supportingSources": [
                { "url": "https://www.nyc.gov/same-source", "claim": "First claim." },
                { "url": "https://www.nyc.gov/same-source", "claim": "Second claim." }
              ],
              "citations": []
            }
            """.utf8
        )
        let duplicateFallbackAnswer = try JSONDecoder().decode(ResearchAnswer.self, from: duplicateFallbackData)
        XCTAssertEqual(
            duplicateFallbackAnswer.researchSourceBoundaryText,
            "Based on 1 approved official supporting source · No enacted provision cited · No unresolved project facts identified · No additional evidence limits identified"
        )
    }

    func testResearchFailureDistinguishesVerificationFromProviderFailure() {
        let verificationError = PermitextBackendHTTPError.serverStatus(
            502,
            "The research model could not return a verified, cited answer.",
            code: "RESEARCH_VERIFICATION_FAILED"
        )
        let providerError = PermitextBackendHTTPError.serverStatus(
            502,
            "The Research evidence-analysis request failed.",
            code: "RESEARCH_PROVIDER_ERROR"
        )
        let verifierProviderError = PermitextBackendHTTPError.serverStatus(
            502,
            "The Research verifier request failed.",
            code: "RESEARCH_VERIFIER_ERROR"
        )
        let officialGuidanceError = PermitextBackendHTTPError.serverStatus(
            502,
            "Unsafe server wording that the app must not show.",
            code: "RESEARCH_OFFICIAL_GUIDANCE_UNAVAILABLE"
        )

        XCTAssertEqual(
            ResearchRequestFailurePresentation.resolve(verificationError).message,
            "per codes could not confirm that the draft answer was supported by the cited sources, so it has not shown the draft. This does not mean your question cannot be answered. Try asking about one specific provision, or open the relevant code passage and ask from there. Your question is still here."
        )
        XCTAssertEqual(
            ResearchRequestFailurePresentation.resolve(providerError).message,
            "Assistant is temporarily unavailable. Your question is still here."
        )
        XCTAssertEqual(
            ResearchRequestFailurePresentation.resolve(verifierProviderError).message,
            "Assistant is temporarily unavailable. Your question is still here."
        )
        XCTAssertEqual(
            ResearchRequestFailurePresentation.resolve(officialGuidanceError).message,
            "per codes could not retrieve attributable official guidance from the approved sources. Your question is still here."
        )
    }

    func testResearchFailurePreservesQuestionAfterNetworkTimeout() {
        XCTAssertEqual(
            ResearchRequestFailurePresentation.resolve(URLError(.timedOut)).message,
            "Assistant is taking longer than expected. per codes checked for a completed answer but did not find one yet. Your question is still here."
        )
        XCTAssertEqual(
            ResearchRequestFailurePresentation.resolve(URLError(.cancelled)).message,
            "Assistant was cancelled. Your question is still here."
        )
    }

    func testResearchTerminalFailureSurvivesCacheReloadWithoutBecomingAnInterruption() throws {
        let attempt = ResearchQuestionAttempt(id: "retained-request", question: "Accessible ramp requirements?")
        let error = PermitextBackendHTTPError.serverStatus(
            502, "Untrusted server details", code: "RESEARCH_VERIFICATION_FAILED"
        )
        let failed = attempt.recordingFailure(error)
        let reloaded = try JSONDecoder().decode(ResearchQuestionAttempt.self, from: JSONEncoder().encode(failed))
        XCTAssertEqual(reloaded.id, attempt.id)
        XCTAssertEqual(reloaded.question, attempt.question)
        XCTAssertEqual(reloaded.recoveryMessage, ResearchRequestFailurePresentation.resolve(error).message)
        XCTAssertFalse(reloaded.recoveryMessage.contains("interrupted"))
        XCTAssertFalse(reloaded.recoveryMessage.contains("Untrusted"))
        XCTAssertEqual(reloaded.retryAttempt, attempt)

        let legacy = try JSONDecoder().decode(ResearchQuestionAttempt.self, from: Data(
            #"{"id":"legacy","question":"Pending question"}"#.utf8
        ))
        XCTAssertNil(legacy.failure)
        XCTAssertTrue(legacy.recoveryMessage.contains("interrupted"))
    }

    func testResearchReconcilesLostResponsesButNotExplicitVerificationOrSpendRejections() {
        for code in ["RESEARCH_VERIFICATION_FAILED", "RESEARCH_SPEND_CAP", "RESEARCH_EVAL_SPEND_CAP", "RESEARCH_CANCELLED"] {
            let error = PermitextBackendHTTPError.serverStatus(502, "Rejected", code: code)
            XCTAssertFalse(ResearchRequestFailurePresentation.shouldReconcileCompletion(after: error))
        }
        XCTAssertTrue(ResearchRequestFailurePresentation.shouldReconcileCompletion(after: URLError(.timedOut)))
        XCTAssertTrue(ResearchRequestFailurePresentation.shouldReconcileCompletion(after: URLError(.networkConnectionLost)))
        XCTAssertTrue(ResearchRequestFailurePresentation.shouldReconcileCompletion(after:
            PermitextBackendHTTPError.serverStatus(502, "Unknown failure", code: nil)
        ))
        XCTAssertTrue(ResearchRequestFailurePresentation.resolve(
            PermitextBackendHTTPError.serverStatus(503, "Do not show this", code: "RESEARCH_SPEND_CAP")
        ).message.contains("spending limit"))
    }

    func testResearchRequestCanCancelAndReconciledCompletionRefreshesAllowance() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let researchSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/ResearchView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(researchSource.contains("@State private var activeResearchRequestTask: Task<Void, Never>?"))
        XCTAssertTrue(researchSource.contains("\"stop.fill\""))
        XCTAssertTrue(researchSource.contains("\"Stop response\""))
        XCTAssertTrue(researchSource.contains("\"research-cancel-request\""))
        XCTAssertTrue(researchSource.contains("activeResearchRequestTask?.cancel()"))
        XCTAssertTrue(researchSource.contains("try Task.checkCancellation()"))
        XCTAssertTrue(researchSource.contains("failedQuestionAttempt = attempt"))

        let reconciliationStart = try XCTUnwrap(
            researchSource.range(of: "if let authoritative = await completedConversationAfterLostResponse(")
        )
        let reconciliationEnd = try XCTUnwrap(
            researchSource.range(
                of: "} else {",
                range: reconciliationStart.upperBound..<researchSource.endIndex
            )
        )
        let reconciliationSource = String(
            researchSource[reconciliationStart.lowerBound..<reconciliationEnd.lowerBound]
        )
        XCTAssertTrue(reconciliationSource.contains("await library.refreshResearchTurnAllowance(showsErrors: false)"))
    }

    func testResearchRequestReconciliationRequiresMatchingRequestPair() {
        let messages = [
            ResearchMessage(
                id: "user-new",
                role: "user",
                question: "What are the requirements for a bike room?",
                requestID: "request-new",
                createdAt: "2026-08-17T12:00:00.000Z"
            ),
            ResearchMessage(
                id: "assistant-other",
                role: "assistant",
                answer: ResearchAnswer(conclusion: "An unrelated answer"),
                requestID: "request-other",
                createdAt: "2026-08-17T12:00:01.000Z"
            ),
            ResearchMessage(
                id: "assistant-new",
                role: "assistant",
                answer: ResearchAnswer(conclusion: "The verified answer"),
                requestID: "request-new",
                createdAt: "2026-08-17T12:00:02.000Z"
            )
        ]

        XCTAssertTrue(
            ResearchRequestReconciliation.matchesCompletedAttempt(
                messages: messages,
                requestID: "request-new",
                question: "What are the requirements for a bike room?",
                priorMessageIDs: []
            )
        )
        XCTAssertFalse(
            ResearchRequestReconciliation.matchesCompletedAttempt(
                messages: Array(messages.dropLast()),
                requestID: "request-new",
                question: "What are the requirements for a bike room?",
                priorMessageIDs: []
            )
        )
        XCTAssertTrue(
            ResearchRequestReconciliation.containsCompletedRequest(
                messages: messages,
                requestID: "request-new",
                question: "What are the requirements for a bike room?"
            )
        )
        XCTAssertFalse(
            ResearchRequestReconciliation.containsCompletedRequest(
                messages: Array(messages.dropLast()),
                requestID: "request-new",
                question: "What are the requirements for a bike room?"
            )
        )
    }

    func testResearchRequestReconciliationSupportsLegacyMessagesWithoutRequestID() {
        let messages = [
            ResearchMessage(
                id: "old",
                role: "assistant",
                answer: ResearchAnswer(conclusion: "Earlier answer"),
                createdAt: "2026-08-17T11:59:00.000Z"
            ),
            ResearchMessage(
                id: "user-new",
                role: "user",
                question: "What are the requirements for a bike room?",
                createdAt: "2026-08-17T12:00:00.000Z"
            ),
            ResearchMessage(
                id: "assistant-new",
                role: "assistant",
                answer: ResearchAnswer(conclusion: "The verified answer"),
                createdAt: "2026-08-17T12:00:01.000Z"
            )
        ]

        XCTAssertTrue(
            ResearchRequestReconciliation.matchesCompletedAttempt(
                messages: messages,
                requestID: "request-new",
                question: "What are the requirements for a bike room?",
                priorMessageIDs: ["old"]
            )
        )
    }

    func testResearchMessageResponseDecodesPublicRequestID() throws {
        let data = Data(
            """
            {
              "conversation": {
                "id": "research-1",
                "title": "Bike room requirements",
                "createdAt": "2026-08-17T12:00:00.000Z",
                "updatedAt": "2026-08-17T12:00:01.000Z",
                "projectContextReviewRequired": false,
                "sourceStatus": "current",
                "sources": [],
                "messages": [{
                  "id": "user-1",
                  "role": "user",
                  "question": "What are the requirements for a bike room?",
                  "requestID": "request-1",
                  "createdAt": "2026-08-17T12:00:00.000Z"
                }]
              },
              "replayed": true,
              "requestID": "request-1"
            }
            """.utf8
        )

        let decoded = try JSONDecoder().decode(ResearchConversationMessageResponse.self, from: data)

        XCTAssertEqual(decoded.requestID, "request-1")
        XCTAssertEqual(decoded.conversation.messages.first?.requestID, "request-1")
        XCTAssertEqual(decoded.replayed, true)
    }

    func testResearchAnswerRetainsTrustAndCitationBindings() throws {
        let data = Data(
            """
            {
              "answerText": "The cited provision governs.",
              "conclusion": "The cited provision governs.",
              "explanation": "The condition applies when the stated facts are true.",
              "supportedPoints": [{
                "heading": "The limit applies",
                "explanation": "The selected passage states the controlling limit.",
                "sectionID": "101",
                "sourceIDs": ["passage-101"],
                "evidenceRole": "governing"
              }],
              "assumptions": ["The occupancy is Group B."],
              "missingFacts": ["Confirm the actual occupant load."],
              "evidenceLimitations": ["Only the cited enacted provisions were reviewed."],
              "followUpQuestions": ["What is the occupant load?"],
              "additionalEvidenceNeeded": ["Add the applicable table."],
              "citations": [{
                "sourceID": "legacy-source-binding",
                "sectionID": "101",
                "sourceIDs": ["passage-101"],
                "codePrefix": "BC",
                "sectionNumber": "101.2",
                "title": "Scope",
                "evidenceRole": "governing",
                "relevance": "Controls the scope question.",
                "codeVersion": "2022 Construction Codes",
                "codeEdition": "2022",
                "corpusID": "nyc-construction",
                "corpusLabel": "NYC Construction Codes",
                "applicabilityStatus": "current"
              }]
            }
            """.utf8
        )

        let answer = try JSONDecoder().decode(ResearchAnswer.self, from: data)
        let point = try XCTUnwrap(answer.supportedPoints.first)
        let citation = try XCTUnwrap(answer.citations.first)

        XCTAssertEqual(point.explanation, "The selected passage states the controlling limit.")
        XCTAssertEqual(point.sectionID, "101")
        XCTAssertEqual(point.sourceIDs, ["passage-101"])
        XCTAssertEqual(citation.sectionID, "101")
        XCTAssertEqual(citation.sourceIDs, ["passage-101"])
        XCTAssertEqual(citation.relevance, "Controls the scope question.")
        XCTAssertEqual(citation.codeVersion, "2022 Construction Codes")
        XCTAssertEqual(citation.corpusLabel, "NYC Construction Codes")
        XCTAssertTrue(citation.id.contains("101"))
        XCTAssertTrue(citation.id.contains("passage-101"))
        XCTAssertNotEqual(citation.id, "legacy-source-binding")
    }

    func testLegacyResearchCitationStillDecodesWithoutSourceBindings() throws {
        let data = Data(
            """
            {
              "codePrefix": "BC",
              "sectionNumber": "101.2",
              "title": "Scope"
            }
            """.utf8
        )

        let citation = try JSONDecoder().decode(ResearchCitation.self, from: data)

        XCTAssertNil(citation.sectionID)
        XCTAssertNil(citation.sourceIDs)
        XCTAssertEqual(citation.id, "BC:101.2:Scope")
    }

    func testResearchProjectContextRetainsFactsForReview() throws {
        let data = Data(
            """
            {
              "id": "conversation-1",
              "title": "Exit width review",
              "createdAt": "2026-08-20T12:00:00.000Z",
              "updatedAt": "2026-08-20T12:05:00.000Z",
              "primaryProjectID": "project-1",
              "projectContext": {
                "projectID": "project-1",
                "facts": ["Occupancy is Group B", "Building is six stories"],
                "source": "user-provided",
                "updatedAt": "2026-08-20T12:04:00.000Z"
              },
              "projectContextReviewRequired": true,
              "sourceStatus": "current",
              "sources": [],
              "messages": []
            }
            """.utf8
        )

        let conversation = try JSONDecoder().decode(ResearchConversation.self, from: data)

        XCTAssertEqual(conversation.projectContext?.projectID, "project-1")
        XCTAssertEqual(
            conversation.projectContext?.facts,
            ["Occupancy is Group B", "Building is six stories"]
        )
        XCTAssertTrue(conversation.projectContextReviewRequired)
    }

    func testResearchSourcePresentationCollapsesRepeatedEditionNames() {
        XCTAssertNil(ResearchSourcePresentation.editionDetail(
            "2022 New York City Construction Codes", after: "2022 NYC Construction Codes"))
        XCTAssertNil(ResearchSourcePresentation.editionDetail(
            "2022 NYC Fire Code — current consolidated text", after: "2022 NYC Fire Code",
            applicability: "Current Consolidation"))
        XCTAssertNil(ResearchSourcePresentation.editionDetail("2022", after: "2022 NYC Construction Codes"))
        XCTAssertEqual(ResearchSourcePresentation.editionDetail(
            "2025 NYC Energy Conservation Code — integrated NYC publication", after: "2025 NYC Energy Conservation Code"),
            "integrated NYC publication")
        XCTAssertEqual(ResearchSourcePresentation.editionDetail(
            "2025 NYC Electrical Code — NYC amendments to 2020 NEC; base NEC absent",
            after: "2025 NYC Electrical Code — local amendments"), "NYC amendments to 2020 NEC; base NEC absent")
        XCTAssertEqual(ResearchSourcePresentation.editionDetail(
            "NYC Zoning Resolution — text through 2026-11-12", after: "NYC Zoning Resolution"),
            "text through 2026-11-12")
        XCTAssertEqual(ResearchSourcePresentation.editionDetail(
            "2014 New York City Construction Codes", after: "2022 NYC Construction Codes"),
            "2014 New York City Construction Codes")
        let basis = ResearchCodeBasis(
            disclosure: "Sources searched: Construction Codes · Fire Code · Explicit evidence reviewed: Fire Code · Project default applied",
            searchedCorpora: [ResearchCorpusBasis(label: "Construction Codes"), ResearchCorpusBasis(label: "Fire Code")],
            pinnedCorpora: [ResearchCorpusBasis(label: "Fire Code")]
        )
        XCTAssertEqual(ResearchSourcePresentation.disclosureNotes(basis), "Project default applied")
    }

    @MainActor
    func testResearchCitationPreparesExactHistoricalEditionWithoutSwitchingTabs() async throws {
        let model = CodeLibraryViewModel(preferencesDefaults: isolatedEntitlementDefaults(), loadsInitialContent: true,
                                         loadsPersistedAccount: false, ownsAccountSync: true)
        await model.debugWaitForContentLoad()
        let originalVersion = model.selectedVersionFileName
        model.selectedTab = .research
        let route = SearchReaderRoute(sectionID: 41_002_646, sourceVersion: UserContentSyncCodeVersion.canonicalNYC2014)
        let prepared = try await model.prepareResearchCitation(route)
        XCTAssertEqual(prepared.section.id, route.sectionID)
        XCTAssertEqual(prepared.library.selectedVersion.map { UserContentSyncCodeVersion.server($0.codeVersion) },
                       UserContentSyncCodeVersion.canonicalNYC2014)
        XCTAssertEqual(model.selectedVersionFileName, originalVersion)
        XCTAssertNil(model.pendingDeepLinkedSectionID)
        XCTAssertEqual(model.selectedTab, .research)
    }

    func testNativeNotebookSimpleDocumentRoundTripsWithoutLosingReferencesOrImages() throws {
        let document = NotebookDocument(document: [
            NotebookBlock.textBlock(type: "heading", text: "Finding", level: 2),
            NotebookBlock(
                id: "paragraph-1",
                type: "paragraph",
                props: .text,
                content: [
                    .text("Enacted text", bold: true),
                    NotebookInlineContent(
                        type: "link",
                        href: "https://example.com/source",
                        content: [.text("Source", italic: true)]
                    )
                ],
                children: []
            ),
            NotebookBlock.textBlock(type: "bulletListItem", text: "Verify occupancy"),
            NotebookBlock.reference(
                kind: "canonicalSection",
                id: "section-101-2",
                label: "Building Code · § 101.2 · Scope"
            ),
            NotebookBlock.image(
                url: "/notebook/assets/read?projectID=project-1&assetID=image-1",
                name: "site-photo.jpg",
                caption: "Existing condition",
                width: 1200
            )
        ])

        let decoded = try JSONDecoder().decode(
            NotebookDocument.self,
            from: JSONEncoder().encode(document)
        )

        XCTAssertEqual(decoded, document)
        XCTAssertEqual(decoded.document.map(\.type), [
            "heading", "paragraph", "bulletListItem", "paragraph", "image"
        ])
        XCTAssertEqual(decoded.document[1].content?[1].href, "https://example.com/source")
        XCTAssertEqual(decoded.document[3].content?.first?.props?.referenceKind, "canonicalSection")
        XCTAssertEqual(decoded.document[4].props.caption, "Existing condition")
    }

    func testNativeNotebookTableAndRichMarksRoundTripWithoutLosingCellData() throws {
        let data = Data(#"""
        {"schema":"permitext-notebook-card","schemaVersion":2,"format":"blocknote-json","document":[
          {"id":"table-1","type":"table","props":{"backgroundColor":"default","textColor":"default"},"children":[],"content":{
            "type":"tableContent","columnWidths":[240,null,180],"headerRows":1,"headerCols":0,
            "rows":[{"cells":[{"type":"tableCell","props":{"colspan":2,"rowspan":1,"backgroundColor":"yellow","textAlignment":"right"},"content":[
              {"type":"text","text":"Styled cell","styles":{"bold":true,"italic":true,"underline":true,"strike":true,"code":true,"textColor":"red"}},
              {"type":"link","href":"https://per.codes/support","content":[{"type":"text","text":"Support","styles":{"italic":true}}]}
            ]},[{"type":"text","text":"Plain cell","styles":{}}]]}]
          }},
          {"id":"paragraph-1","type":"paragraph","props":{"lineSpacing":"2"},"children":[],"content":[{"type":"text","text":"Rich paragraph","styles":{"underline":true,"code":true,"textColor":"blue","backgroundColor":"yellow","fontSize":"24"}}]}
        ]}
        """#.utf8)
        let decoded = try JSONDecoder().decode(NotebookDocument.self, from: data)
        XCTAssertNotNil(decoded.document[0].tableContent)
        XCTAssertNil(decoded.document[0].content)
        let encoded = try JSONEncoder().encode(decoded)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: encoded) as? NSDictionary,
                       try JSONSerialization.jsonObject(with: data) as? NSDictionary,
                       "Native table open/save must preserve the complete existing web document")
        let invalid = Data(#"{"id":"bad","type":"table","props":{},"children":[],"content":[]}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(NotebookBlock.self, from: invalid))
    }

    func testResearchTurnAllowanceDecodesServerContract() throws {
        let data = Data(
            """
            {
              "usage": {
                "includedLimit": 100,
                "includedUsed": 100,
                "includedRemaining": 0,
                "purchasedRemaining": 25,
                "totalRemaining": 25,
                "periodStart": "2026-08-01T00:00:00Z",
                "resetsAt": "2026-09-01T00:00:00Z",
                "canResearch": true,
                "purchaseRequired": false,
                "paidContinuationEnabled": true,
                "canBuyMore": true,
                "packs": [
                  {
                    "id": "research_25",
                    "turns": 25,
                    "webAvailable": true,
                    "appleProductID": "com.randycodex.permitext.research.turns.25"
                  }
                ],
                "mockMode": false,
                "evidenceDiscoveryEnabled": true
              }
            }
            """.utf8
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let response = try decoder.decode(BackendResearchUsageResponse.self, from: data)

        XCTAssertEqual(response.usage.includedLimit, 100)
        XCTAssertEqual(response.usage.includedRemaining, 0)
        XCTAssertEqual(response.usage.purchasedRemaining, 25)
        XCTAssertTrue(response.usage.canResearch)
        XCTAssertTrue(response.usage.paidContinuationEnabled)
        XCTAssertEqual(response.usage.packs.first?.appleProductID, StoreKitProductID.researchTurns25)
    }

    func testResearchTurnStoreKitConfigContainsOnlyLocalTestConsumables() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let configurationURL = projectRoot.appendingPathComponent("permitext/Resources/Permitext.storekit")
        let object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: configurationURL)) as? [String: Any]
        )
        let products = try XCTUnwrap(object["products"] as? [[String: Any]])
        let productsByID = Dictionary(
            uniqueKeysWithValues: products.compactMap { product -> (String, [String: Any])? in
                guard let productID = product["productID"] as? String else { return nil }
                return (productID, product)
            }
        )

        for productID in StoreKitProductID.researchTurnPacks {
            let product = try XCTUnwrap(productsByID[productID])
            XCTAssertEqual(product["type"] as? String, "Consumable")
            XCTAssertEqual(product["displayPrice"] as? String, "0.99")
            XCTAssertTrue((product["referenceName"] as? String)?.contains("Local Test") == true)
        }
    }

    func testResearchTurnPurchaseRequiresServerAcknowledgementBeforeStoreKitFinish() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let modelSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Models/CodeModels.swift"),
            encoding: .utf8
        )
        let viewModelSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/ViewModels/CodeLibraryViewModel.swift"),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/SettingsView.swift"),
            encoding: .utf8
        )
        let researchSource = try String(
            contentsOf: projectRoot.appendingPathComponent("permitext/Views/ResearchView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(modelSource.contains("post(\"billing/apple/account-token\""))
        XCTAssertTrue(modelSource.contains("post(\"billing/apple/transactions/verify\""))
        XCTAssertTrue(modelSource.contains("post(\"research/usage\""))
        XCTAssertTrue(viewModelSource.contains("options: [.appAccountToken(resolvedAccountToken)]"))

        let processingStart = try XCTUnwrap(
            viewModelSource.range(of: "private func processResearchTurnPurchase(")
        )
        let processingEnd = try XCTUnwrap(
            viewModelSource.range(
                of: "private func clearResearchTurnState()",
                range: processingStart.upperBound..<viewModelSource.endIndex
            )
        )
        let processingSource = String(
            viewModelSource[processingStart.lowerBound..<processingEnd.lowerBound]
        )
        let verification = try XCTUnwrap(
            processingSource.range(of: "verifyAppleResearchTurnPurchase(")
        )
        let acknowledgement = try XCTUnwrap(
            processingSource.range(of: "response.credited == true || response.replayed == true")
        )
        let finish = try XCTUnwrap(
            processingSource.range(of: "storeKitResearchTurnService.finish(purchase)")
        )
        XCTAssertLessThan(verification.lowerBound, acknowledgement.lowerBound)
        XCTAssertLessThan(acknowledgement.lowerBound, finish.lowerBound)
        XCTAssertTrue(processingSource.contains("backendError.serverCode == \"RESEARCH_PURCHASE_ALREADY_LINKED\""))
        XCTAssertFalse(processingSource.contains("backendError.statusCode == 409 {"))
        XCTAssertTrue(processingSource.contains("This Apple purchase is already linked to another per codes account."))

        XCTAssertTrue(settingsSource.contains("Assistant turns"))
        XCTAssertTrue(settingsSource.contains("Need more Assistant turns? Additional turns do not expire and are used after the monthly included turns."))
        XCTAssertTrue(settingsSource.contains("if !library.availableResearchTurnPacks.isEmpty"))
        XCTAssertTrue(settingsSource.contains("Unused additional Assistant turns (they are forfeited and are not automatically refunded)"))
        XCTAssertTrue(researchSource.contains("You have used this month's included Assistant turns. Buy more turns to continue; your question is still here."))
        XCTAssertTrue(researchSource.contains("Additional Assistant turns are temporarily unavailable. Your question is still here. Try again later."))
    }
}

final class NativeReaderPhase3ContractTests: XCTestCase {
    private var corpusRootURL: URL {
        guard let resourceURL = Bundle.main.resourceURL else {
            preconditionFailure("The host app must expose its bundled resources.")
        }
        return resourceURL
            .appendingPathComponent("CodeContent", isDirectory: true)
            .appendingPathComponent("authored", isDirectory: true)
            .appendingPathComponent("new-york-city", isDirectory: true)
    }

    func testDebugPilotRoutesAndLoadsValidatedPhaseThreeAndFourDocuments() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        XCTAssertEqual(NativeReaderDocumentStore.debugPilotSourcePaths.count, 8)

        for sourcePath in NativeReaderDocumentStore.debugPilotSourcePaths.sorted() {
            let sourceURL = corpusRootURL.appendingPathComponent(sourcePath)
            let resolvedRoute = await store.debugRoute(for: sourceURL)
            let route = try XCTUnwrap(resolvedRoute, sourcePath)
            let document = try await store.loadDocument(for: route)

            XCTAssertEqual(document.documentID, route.documentID)
            XCTAssertEqual(document.sourcePath, sourcePath)
            XCTAssertTrue(document.isValidatedNativeContent)
            XCTAssertFalse(document.blocks.isEmpty)
            XCTAssertFalse(document.blocks.contains { $0.kind == .unsupportedHTML })
            if sourcePath != "2026-zoning-resolution/chapters/APP-D-21241.html" {
                XCTAssertFalse(document.blocks.contains { $0.kind == .table })
            }
        }

        let eligibleButNotPiloted = corpusRootURL
            .appendingPathComponent("2026-existing-building-code/chapters/2.html")
        let ineligibleRoute = await store.debugRoute(for: eligibleButNotPiloted)
        XCTAssertNil(ineligibleRoute)
    }

    func testPhaseNineAllEligibleDocumentsPassSemanticAndAssetParity() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let sourcePaths = await store.debugValidatedSourcePaths()

        XCTAssertEqual(sourcePaths.count, 574)
        XCTAssertEqual(Set(sourcePaths.map { $0.split(separator: "/").first.map(String.init) }), [
            "2014-construction-codes",
            "2022-construction-codes",
            "2025-specialty-codes",
            "2026-enacted-administrative-code",
            "2026-existing-building-code",
            "2026-zoning-resolution"
        ])

        for sourcePath in sourcePaths {
            let resolvedRoute = await store.debugValidatedRoute(
                forRelativeSourcePath: sourcePath
            )
            let route = try XCTUnwrap(
                resolvedRoute,
                sourcePath
            )
            let document = try await store.loadDocument(for: route)
            let indexedRolloutTier = await store.debugRolloutTier(
                forRelativeSourcePath: sourcePath
            )

            XCTAssertEqual(document.sourcePath, sourcePath)
            XCTAssertEqual(indexedRolloutTier, document.rolloutTier, sourcePath)
            XCTAssertTrue(document.isValidatedNativeContent, sourcePath)
            XCTAssertTrue(document.validation.normalizedTextMatches, sourcePath)
            XCTAssertTrue(document.validation.anchorSequenceMatches, sourcePath)
            XCTAssertTrue(document.validation.linkTargetsMatch, sourcePath)
            XCTAssertTrue(document.validation.tableStructuresMatch, sourcePath)
            XCTAssertTrue(document.validation.imageInventoryMatches, sourcePath)
            XCTAssertEqual(document.validation.unsupportedBlockCount, 0, sourcePath)
            XCTAssertFalse(document.blocks.contains { $0.kind == .unsupportedHTML }, sourcePath)
            let renderedText = document.blocks.map(\.plainText).joined(separator: " ")
            XCTAssertFalse(renderedText.contains("â"), "UTF-8 mojibake: \(sourcePath)")
            XCTAssertFalse(renderedText.contains("Ã"), "UTF-8 mojibake: \(sourcePath)")
            XCTAssertFalse(renderedText.contains("Â"), "UTF-8 mojibake: \(sourcePath)")

            for table in document.blocks.compactMap(\.table) {
                XCTAssertEqual(table.structureSHA256.count, 64, "\(sourcePath): \(table.id)")
                XCTAssertEqual(Set(table.cells.map(\.id)).count, table.cells.count, sourcePath)
                if table.renderingClassification == .isolatedHTML {
                    XCTAssertTrue(table.sourceHTML?.localizedCaseInsensitiveContains("<table") == true, sourcePath)
                }
            }

            for media in document.blocks.flatMap(\.media) {
                if media.assetExists {
                    let assetURL = try XCTUnwrap(
                        NativeReaderDocumentStore.resolvedMediaURL(for: media, route: route),
                        "\(sourcePath): \(media.id)"
                    )
                    let assetData = try Data(contentsOf: assetURL, options: [.mappedIfSafe])
                    XCTAssertNotNil(
                        UIImage(data: assetData),
                        "Bundled media must decode: \(sourcePath): \(assetURL.lastPathComponent)"
                    )
                } else {
                    XCTAssertNil(media.assetSHA256, sourcePath)
                    XCTAssertNil(
                        NativeReaderDocumentStore.resolvedMediaURL(for: media, route: route),
                        sourcePath
                    )
                }
            }
        }
    }

    func test2014ConstructionCodesUseValidatedNativeTablesAndLocalMedia() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let sourcePaths = await store.debugValidatedSourcePaths().filter {
            $0.hasPrefix("2014-construction-codes/")
        }

        XCTAssertEqual(NativeReaderDocumentStore.supportedDocumentSchemaVersion, 2)
        XCTAssertEqual(NativeReaderDocumentStore.supportedParserSchemaVersion, "native-reader-document-v3")
        XCTAssertEqual(sourcePaths.count, 111)

        var tableCount = 0
        var mediaCount = 0
        for sourcePath in sourcePaths {
            let resolvedRoute = await store.debugValidatedRoute(forRelativeSourcePath: sourcePath)
            let route = try XCTUnwrap(resolvedRoute, sourcePath)
            let document = try await store.loadDocument(for: route)
            XCTAssertEqual(document.eligibility.state, .native, sourcePath)
            XCTAssertEqual(document.eligibility.reasons, [], sourcePath)
            XCTAssertTrue(document.isValidatedNativeContent, sourcePath)
            XCTAssertFalse(
                document.allTables.contains { $0.renderingClassification == .isolatedHTML },
                sourcePath
            )
            XCTAssertTrue(document.allTables.allSatisfy { $0.sourceHTML == nil }, sourcePath)
            tableCount += document.allTables.count
            mediaCount += document.blocks.flatMap(\.media).count
        }

        // Verified against the pre-renderer-change build 672 across all 111 chapters.
        XCTAssertEqual(tableCount, 187)
        XCTAssertEqual(mediaCount, 304)

        let chapter10Path = "2014-construction-codes/chapters/bc-10.html"
        let resolvedChapter10Route = await store.debugValidatedRoute(
            forRelativeSourcePath: chapter10Path
        )
        let chapter10Route = try XCTUnwrap(resolvedChapter10Route)
        let chapter10 = try await store.loadDocument(for: chapter10Route)
        XCTAssertEqual(chapter10.allTables.count, 11)
        XCTAssertTrue(chapter10.allTables.allSatisfy { $0.renderingClassification == .nativeComplex })
        XCTAssertTrue(chapter10.allTables.contains { table in
            table.cells.contains { $0.rowSpan > 1 || $0.columnSpan > 1 }
        })
        XCTAssertTrue(chapter10.allTables.flatMap(\.cells).flatMap(\.runs).contains {
            $0.styles.contains(.superscript)
        })

        let chapter7Path = "2014-construction-codes/chapters/bc-7.html"
        let resolvedChapter7Route = await store.debugValidatedRoute(
            forRelativeSourcePath: chapter7Path
        )
        let chapter7Route = try XCTUnwrap(resolvedChapter7Route)
        let chapter7 = try await store.loadDocument(for: chapter7Route)
        XCTAssertEqual(chapter7.allTables.count, 43)
        XCTAssertEqual(chapter7.blocks.flatMap(\.media).count, 40)
        XCTAssertTrue(chapter7.allTables.contains { table in
            table.rowCount == 25
                && table.columnCount == 3
                && table.renderingClassification == .nativeComplex
        })
        XCTAssertTrue(chapter7.blocks.flatMap(\.media).contains {
            $0.caption == "FIGURE 705.7" && $0.assetExists
        })
    }

    func testUniversalNativeRoutingCoversEveryKnownCodeCollectionAndFormerFallback() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let representativePaths = [
            "2022-construction-codes/chapters/1.html",
            "2025-specialty-codes/chapters/32000001.html",
            "2026-enacted-administrative-code/chapters/30000001.html",
            "2026-existing-building-code/chapters/1.html",
            "2026-zoning-resolution/chapters/APP-B-21239.html"
        ]

        for sourcePath in representativePaths {
            let resolvedRoute = await store.debugValidatedRoute(
                forRelativeSourcePath: sourcePath
            )
            let route = try XCTUnwrap(
                resolvedRoute,
                sourcePath
            )
            let document = try await store.loadDocument(for: route)
            XCTAssertTrue(document.isValidatedNativeContent, sourcePath)
            XCTAssertFalse(document.blocks.isEmpty, sourcePath)
        }

        let formerlyUnsupportedPath = "2026-zoning-resolution/chapters/APP-C-21242.html"
        let formerlyUnsupportedRoute = await store.debugValidatedRoute(
            forRelativeSourcePath: formerlyUnsupportedPath
        )
        let route = try XCTUnwrap(formerlyUnsupportedRoute)
        let document = try await store.loadDocument(for: route)
        XCTAssertTrue(document.isValidatedNativeContent)
        XCTAssertTrue(document.blocks.contains {
            $0.table?.renderingClassification == .isolatedHTML
        })
    }

    func testPhaseNineVisualSnapshotManifestCoversRequiredTraitMatrix() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let checkoutMarker = projectRoot
            .appendingPathComponent("permitext/Views/NativeChapterTextReaderView.swift")

        // Physical-device test processes cannot read the Mac checkout. The
        // simulator suite validates the committed screenshots and manifest.
        guard FileManager.default.fileExists(atPath: checkoutMarker.path) else { return }

        let phaseNineRoot = projectRoot
            .appendingPathComponent("docs/native-reader/phase-9", isDirectory: true)
        let manifestURL = phaseNineRoot.appendingPathComponent("visual-snapshot-manifest.json")
        let manifestData = try Data(contentsOf: manifestURL)
        let manifest = try XCTUnwrap(
            JSONSerialization.jsonObject(with: manifestData) as? [String: Any]
        )
        let items = try XCTUnwrap(manifest["items"] as? [[String: Any]])

        XCTAssertEqual(manifest["schemaVersion"] as? Int, 1)
        XCTAssertEqual(
            manifest["corpusSHA256"] as? String,
            "0709f1f425bd47b29fe89543cb604065c511802869ea6c08c6181273b5c49d88"
        )
        XCTAssertEqual(manifest["parserSchemaVersion"] as? String, "native-reader-document-v2")
        XCTAssertEqual(items.count, 5)
        XCTAssertEqual(Set(items.compactMap { $0["collection"] as? String }), [
            "2022-construction-codes",
            "2025-specialty-codes",
            "2026-enacted-administrative-code",
            "2026-existing-building-code",
            "2026-zoning-resolution"
        ])
        XCTAssertEqual(Set(items.compactMap { $0["appearance"] as? String }), ["light", "dark"])
        XCTAssertEqual(Set(items.compactMap { $0["orientation"] as? String }), ["portrait", "landscape"])
        XCTAssertEqual(Set(items.compactMap { $0["effectiveWidth"] as? Int }), [320, 375, 402, 720])
        XCTAssertTrue(
            items.contains { ($0["contentSize"] as? String) == "accessibility-extra-extra-extra-large" }
        )

        for item in items {
            let fileName = try XCTUnwrap(item["file"] as? String)
            let expectedHash = try XCTUnwrap(item["sha256"] as? String)
            let screenshotURL = phaseNineRoot
                .appendingPathComponent("screenshots", isDirectory: true)
                .appendingPathComponent(fileName)
            let screenshotData = try Data(contentsOf: screenshotURL)
            let actualHash = SHA256.hash(data: screenshotData)
                .map { String(format: "%02x", $0) }
                .joined()

            XCTAssertEqual(item["reviewStatus"] as? String, "reviewed", fileName)
            XCTAssertEqual(actualHash, expectedHash, fileName)
            XCTAssertGreaterThan(screenshotData.count, 50_000, fileName)
        }
    }

    func testPhaseTenFeatureFlagDefaultsInternalDebugToNativeAndFailsClosed() {
        XCTAssertEqual(
            NativeReaderRolloutPolicy.resolvedStage(arguments: ["permitext"]),
            .isolatedTableFallback
        )
        XCTAssertEqual(
            NativeReaderRolloutPolicy.resolvedStage(
                arguments: ["permitext"],
                bundledValue: "media"
            ),
            .media
        )
        XCTAssertEqual(
            NativeReaderRolloutPolicy.resolvedStage(
                arguments: [
                    "permitext",
                    NativeReaderRolloutPolicy.stageArgument,
                    "text-only"
                ],
                bundledValue: "off"
            ),
            .textOnly
        )
        XCTAssertEqual(
            NativeReaderRolloutPolicy.resolvedStage(
                arguments: ["permitext"],
                bundledValue: "unknown-stage"
            ),
            .disabled
        )
        for stage in NativeReaderRolloutStage.allCases {
            XCTAssertEqual(
                NativeReaderRolloutPolicy.resolvedStage(arguments: [
                    "permitext",
                    NativeReaderRolloutPolicy.stageArgument,
                    stage.featureFlagValue
                ]),
                stage
            )
        }
        XCTAssertEqual(
            NativeReaderRolloutPolicy.resolvedStage(arguments: [
                "permitext",
                NativeReaderRolloutPolicy.stageArgument,
                "unknown-stage"
            ]),
            .disabled
        )
        XCTAssertFalse(NativeReaderRolloutStage.media.includes(.nativeTable))
        XCTAssertTrue(NativeReaderRolloutStage.nativeTable.includes(.nativeTable))
        XCTAssertFalse(NativeReaderRolloutStage.nativeTable.includes(.isolatedTableFallback))
        XCTAssertEqual(
            NativeReaderRolloutPolicy.resolvedStage(arguments: [
                "permitext",
                NativeReaderRolloutPolicy.stageArgument
            ]),
            .disabled
        )
    }

    func testPhaseTenRolloutStagesAreMonotonicAndCoverEveryValidatedTier() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let stages: [NativeReaderRolloutStage] = [
            .textOnly,
            .media,
            .nativeTable,
            .isolatedTableFallback
        ]
        var previousPaths: Set<String> = []
        var observedTiers: Set<NativeReaderRolloutTier> = []
        var rolloutCounts: [Int] = []

        let disabledPaths = await store.debugRolloutSourcePaths(for: .disabled)
        XCTAssertTrue(disabledPaths.isEmpty)

        for stage in stages {
            let paths = Set(await store.debugRolloutSourcePaths(for: stage))
            rolloutCounts.append(paths.count)
            XCTAssertTrue(paths.isSuperset(of: previousPaths), stage.featureFlagValue)
            XCTAssertGreaterThanOrEqual(paths.count, previousPaths.count, stage.featureFlagValue)
            for path in paths {
                let resolvedTier = await store.debugRolloutTier(
                    forRelativeSourcePath: path
                )
                let tier = try XCTUnwrap(
                    resolvedTier,
                    path
                )
                XCTAssertTrue(stage.includes(tier), path)
                observedTiers.insert(tier)
            }
            previousPaths = paths
        }

        XCTAssertEqual(observedTiers, [.textOnly, .media, .nativeTable, .isolatedTableFallback])
        XCTAssertEqual(rolloutCounts, [320, 381, 422, 574])
        let allValidatedPaths = await store.debugValidatedSourcePaths()
        XCTAssertEqual(
            previousPaths,
            Set(allValidatedPaths)
        )
    }

    func testPhaseTenRoutingHonorsEveryStageAndKeepsUnknownContentOnHTML() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let allPaths = await store.debugValidatedSourcePaths()
        var representativePathByTier: [NativeReaderRolloutTier: String] = [:]
        for path in allPaths where representativePathByTier.count < NativeReaderRolloutTier.allCases.count {
            if let tier = await store.debugRolloutTier(forRelativeSourcePath: path),
               representativePathByTier[tier] == nil {
                representativePathByTier[tier] = path
            }
        }

        let observedTiers: Set<NativeReaderRolloutTier> = [
            .textOnly,
            .media,
            .nativeTable,
            .isolatedTableFallback
        ]
        XCTAssertEqual(Set(representativePathByTier.keys), observedTiers)
        for tier in observedTiers {
            let path = try XCTUnwrap(representativePathByTier[tier])
            let sourceURL = corpusRootURL.appendingPathComponent(path)
            for stage in NativeReaderRolloutStage.allCases {
                XCTAssertNil(store.cachedRolloutRoute(for: sourceURL, stage: stage))
                let route = await store.rolloutRoute(for: sourceURL, stage: stage)
                XCTAssertEqual(route != nil, stage.includes(tier), "\(stage.featureFlagValue): \(path)")
                XCTAssertEqual(store.cachedRolloutRoute(for: sourceURL, stage: stage)?.documentID, route?.documentID)
            }
        }

        let unknownSourceURL = corpusRootURL.appendingPathComponent(
            "unknown-package/chapters/not-indexed.html"
        )
        let unknownRoute = await store.rolloutRoute(
            for: unknownSourceURL,
            stage: .isolatedTableFallback
        )
        XCTAssertNil(unknownRoute)
        XCTAssertNil(store.cachedRolloutRoute(for: unknownSourceURL, stage: .isolatedTableFallback))
    }

    func testPhaseElevenBuildFlagsMakeValidatedNativeDefaultAndRetainHTMLFallback() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let projectURL = projectRoot.appendingPathComponent(
            "NYC CC APP.xcodeproj/project.pbxproj"
        )
        guard FileManager.default.fileExists(atPath: projectURL.path) else { return }

        let projectSource = try String(contentsOf: projectURL, encoding: .utf8)
        let readerSource = try String(
            contentsOf: projectRoot.appendingPathComponent(
                "permitext/Views/ChapterHTMLReaderView.swift"
            ),
            encoding: .utf8
        )
        let infoData = try Data(
            contentsOf: projectRoot.appendingPathComponent("permitext/Info.plist")
        )
        let info = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: infoData, format: nil)
                as? [String: Any]
        )

        XCTAssertEqual(
            info[NativeReaderRolloutPolicy.infoPlistKey] as? String,
            "$(NATIVE_READER_ROLLOUT_STAGE)"
        )
        XCTAssertEqual(
            projectSource.components(
                separatedBy: "NATIVE_READER_ROLLOUT_STAGE = \"isolated-table-fallback\";"
            ).count - 1,
            2
        )
        XCTAssertFalse(projectSource.contains("NATIVE_READER_ROLLOUT_STAGE = off;"))
        XCTAssertTrue(readerSource.contains("Native (Default)"))
        XCTAssertTrue(readerSource.contains("HTML (Diagnostic)"))
        XCTAssertTrue(
            readerSource.contains(
                "#if DEBUG\n            if !isEvidenceReaderCard && NativeReaderRolloutPolicy.activeStage != .disabled {\n                ToolbarItem(placement: .topBarTrailing) {\n                    readerDiagnosticSelector\n                }\n            }\n#endif"
            )
        )
        XCTAssertTrue(
            readerSource.contains(
                "readerPresentation = .html\n#if DEBUG\n                            nativeReaderFallbackMessage = message\n#endif"
            )
        )
        XCTAssertTrue(
            readerSource.contains(
                "#if DEBUG\n        .alert(\n            \"Native reader used HTML fallback\""
            )
        )
        XCTAssertTrue(
            readerSource.contains(
                "NativeReaderRolloutPolicy.activeStage != .disabled"
            )
        )
    }

    func testNativeReaderScrollPersistenceIsDebouncedAndTextRowsKeepStableIdentity() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let nativeReaderURL = projectRoot
            .appendingPathComponent("permitext/Views/NativeChapterTextReaderView.swift")
        let attributedTextURL = projectRoot
            .appendingPathComponent("permitext/Views/AttributedTextView.swift")

        // Source contracts run in the simulator checkout. Physical-device
        // tests still exercise the compiled implementation.
        guard FileManager.default.fileExists(atPath: nativeReaderURL.path) else { return }
        let nativeReaderSource = try String(contentsOf: nativeReaderURL, encoding: .utf8)
        let attributedTextSource = try String(contentsOf: attributedTextURL, encoding: .utf8)

        XCTAssertTrue(nativeReaderSource.contains("scheduleSettledScrollWork"))
        XCTAssertTrue(nativeReaderSource.contains("Task.sleep(for: .milliseconds(250))"))
        XCTAssertTrue(nativeReaderSource.contains(".onScrollPhaseChange"))
        XCTAssertTrue(nativeReaderSource.contains("guard !scrollState.isScrollActive"))
        XCTAssertTrue(nativeReaderSource.contains("phase == .decelerating"))
        XCTAssertFalse(nativeReaderSource.contains("NativeReaderModernScrollPositionModifier"))
        XCTAssertFalse(nativeReaderSource.contains(".scrollPosition($scrollPosition)"))
        XCTAssertTrue(nativeReaderSource.contains(".equatable()"))
        XCTAssertTrue(nativeReaderSource.contains("NativeReaderTextBlockView: View, Equatable"))
        XCTAssertTrue(nativeReaderSource.contains("let source = saved.applying(to: baseAttributedText"))
        XCTAssertTrue(nativeReaderSource.contains("NativeReaderFindTint.applying(to: content.text"))
        XCTAssertTrue(nativeReaderSource.contains("supportsInlineImages: false"))
        XCTAssertTrue(nativeReaderSource.contains("cache.countLimit = 256"))
        XCTAssertTrue(nativeReaderSource.contains("cache.totalCostLimit = 24 * 1024 * 1024"))
        XCTAssertFalse(nativeReaderSource.contains(".onScrollTargetVisibilityChange"))
        XCTAssertTrue(nativeReaderSource.contains("NativeReaderBlockOffsetModifier"))
        XCTAssertTrue(nativeReaderSource.contains("NativeReaderVisibleBlockResolver.topBlockID"))
        XCTAssertTrue(nativeReaderSource.contains(".accessibilityHidden(pendingInitialBlockID != nil)"))
        XCTAssertTrue(nativeReaderSource.contains(".allowsHitTesting(pendingInitialBlockID == nil)"))
        XCTAssertTrue(nativeReaderSource.contains("transaction.animation = nil"))
        XCTAssertTrue(nativeReaderSource.contains("if pendingInitialBlockID != nil"))
        XCTAssertFalse(nativeReaderSource.contains(".scrollPosition(id: $visibleBlockID"))
        XCTAssertFalse(nativeReaderSource.contains("Text(fallbackText)"))
        XCTAssertTrue(nativeReaderSource.contains("NativeReaderAttributedTextPrefetchPlanner.indexRange"))
        XCTAssertTrue(nativeReaderSource.contains("Task.detached(priority: .utility)"))
        XCTAssertTrue(nativeReaderSource.contains("aheadCount: Int = 24"))
        XCTAssertTrue(attributedTextSource.contains("let id: Int"))
        XCTAssertFalse(attributedTextSource.contains("let id = UUID()"))
        XCTAssertTrue(attributedTextSource.contains("requiresTextUpdate"))
        XCTAssertTrue(attributedTextSource.contains("cachedMeasuredSize"))
        XCTAssertTrue(attributedTextSource.contains("guard !replacements.isEmpty else {"))
        XCTAssertTrue(attributedTextSource.contains("return ReaderEnactedTextLinkStyle.applying(to: attributedText, differentiateWithoutColor: differentiateWithoutColor)"))
    }

    func testChapterSelectionClipsEndpointsAndKeepsSubsectionCitationsInDocumentOrder() {
        let source: [(NativeReaderRuntimeBlockKind, String)] = [
            (.paragraph, "Read first excerpt."),
            (.heading, "101.2 Scope."),
            (.paragraph, "Second excerpt. Leave this out.")
        ]
        let blocks = NativeReaderDisplayBlock.blocks(from: source.enumerated().map { index, item in
            NativeReaderRuntimeBlock(id: String(index), kind: item.0, sourceOrder: index,
                sectionID: nil, anchorIDs: [], plainText: item.1, runs: [],
                headingLevel: item.0 == .heading ? 3 : nil, listItems: [])
        })
        let start = NativeChapterSelectionPosition(address: .init(block: 0), offset: "Read ".utf16.count)
        let end = NativeChapterSelectionPosition(address: .init(block: 2), offset: "Second excerpt.".utf16.count)

        // Selecting backwards still copies and cites in source order.
        let result = NativeReaderChapterSelectionText.resolve(.init(end, start), in: blocks) { blockID in
            blockID == "0" ? 1011 : 1012
        }
        XCTAssertEqual(result.text, "first excerpt.\n101.2 Scope.\nSecond excerpt.")
        XCTAssertEqual(result.citations, [
            ResearchSelectionRequest(sectionID: "1011", selectedText: "first excerpt."),
            ResearchSelectionRequest(sectionID: "1012", selectedText: "101.2 Scope.\nSecond excerpt.")
        ])
    }

    func testBuildingCodeHeadingsGroupWithTheirOwnProvisionText() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let source = corpusRootURL.appendingPathComponent("2022-construction-codes/code-sections/building-code/chapters/1.html")
        let resolved = await store.debugRoute(for: source)
        let route = try XCTUnwrap(resolved)
        let prepared = try await store.loadPreparedDocument(for: route)
        let groups = NativeReaderTextGroup.plan(prepared)
        for number in ["101.1", "101.2", "101.3"] {
            let targetIndex = try XCTUnwrap(prepared.sectionTargets.firstIndex { $0.sectionNumber == number })
            let headingID = prepared.sectionTargets[targetIndex].blockID
            let group = try XCTUnwrap(groups.first { $0.id == headingID })
            XCTAssertEqual(group.rows.first?.block.kind, .heading)
            let paragraph = try XCTUnwrap(group.rows.dropFirst().first)
            XCTAssertEqual(paragraph.block.kind, .paragraph)
            XCTAssertTrue(group.rows.allSatisfy { prepared.navigationIndex[$0.id]?.sectionTargetIndex == targetIndex },
                          "Section \(number) must keep its own passage and citation target.")
        }
    }

    func testHTMLChapterFindUsesPreparedPassagesAndKeepsTitleAndNumericOrder() {
        let prefix = String(repeating: "👩🏽‍🔧", count: 70)
        let body = "\(prefix) Résumé of egress. " + String(repeating: "🪟", count: 95)
        let entries = [
            ChapterSearchSourceEntry(sectionID: 10, sectionNumber: "101.10", title: "Egress", anchorID: "ten", displayText: ""),
            ChapterSearchSourceEntry(sectionID: 1, sectionNumber: "101.1", title: "Scope", anchorID: "scope", displayText: body),
            ChapterSearchSourceEntry(sectionID: 2, sectionNumber: "101.2", title: "Egress", anchorID: "two", displayText: ""),
            ChapterSearchSourceEntry(sectionID: 3, sectionNumber: "101.3", title: "References", anchorID: "refs")
        ]
        XCTAssertEqual(ChapterSearchIndex.sectionIDsNeedingDetails(in: entries), [3])
        let index = ChapterSearchIndex.build(entries: entries, details: [])
        XCTAssertEqual(ChapterSearchIndex.matches("egress", in: index).map(\.anchorID), ["two", "ten", "scope"])
        let snippet = ChapterSearchIndex.matches("resume", in: index).first?.snippet
        XCTAssertTrue(snippet?.contains("Résumé of egress") == true)
        XCTAssertFalse(snippet?.contains("\u{FFFD}") == true)
    }

    func testLinkedNoteHighlightsAcrossNativeSubsectionBoundary() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let source = corpusRootURL.appendingPathComponent("2022-construction-codes/code-sections/building-code/chapters/1.html")
        let route = await store.debugRoute(for: source)
        let prepared = try await store.loadPreparedDocument(for: XCTUnwrap(route))
        let section = try XCTUnwrap(prepared.sectionTargets.firstIndex { $0.sectionNumber == "101.4" })
        let subsection = try XCTUnwrap(prepared.sectionTargets.firstIndex { $0.sectionNumber == "101.4.1" })
        let paragraphTail = "each such reference."
        let openingWords = "101.4.1 Electrical."
        func link(_ exact: String) -> LinkedReaderPassage {
            .init(passages: [.init(exact: exact, prefix: "", suffix: "", start: nil, end: nil)], occurrences: [:])
        }
        let highlight = try XCTUnwrap(NativeReaderLinkedHighlight.resolve(link("\(paragraphTail)\n\n\(openingWords)"),
            sectionNumber: "§ 101.4", anchorID: prepared.sectionTargets[section].anchorID, prepared: prepared))
        let first = try XCTUnwrap(highlight.firstBlockID.flatMap { prepared.navigationIndex[$0]?.displayIndex })
        let second = try XCTUnwrap(prepared.navigationIndex[prepared.sectionTargets[subsection].blockID]?.displayIndex)
        let paragraph = prepared.displayBlocks[first].block.plainText as NSString
        XCTAssertEqual(highlight.savedTextByTarget, [
            section: .linkedRanges([.init(block: first): [paragraph.range(of: paragraphTail)]]),
            subsection: .linkedRanges([.init(block: second): [NSRange(location: 0, length: openingWords.utf16.count)]])
        ])
        XCTAssertNil(NativeReaderLinkedHighlight.resolve(link("101.3 Intent."), sectionNumber: "101.4",
            anchorID: prepared.sectionTargets[section].anchorID, prepared: prepared), "A different provision must never be highlighted.")
        XCTAssertNil(NativeReaderLinkedHighlight.resolve(link("the"), sectionNumber: "101.4",
            anchorID: prepared.sectionTargets[section].anchorID, prepared: prepared), "An ambiguous quote must never pick an occurrence by guessing.")
        let headingAnchor = try XCTUnwrap(prepared.sectionTargets[subsection].anchorID)
        XCTAssertNil(NativeReaderLinkedHighlight.resolve(link("Electrical"), sectionNumber: "101.4.1",
            anchorID: headingAnchor, prepared: prepared))
        var anchored = link("Electrical")
        anchored.sourceBlockID = headingAnchor
        let blockHighlight = try XCTUnwrap(NativeReaderLinkedHighlight.resolve(anchored, sectionNumber: "101.4.1",
            anchorID: headingAnchor, prepared: prepared))
        XCTAssertEqual(blockHighlight.savedTextByTarget, [subsection: .linkedRanges([
            .init(block: second): [NSRange(location: "101.4.1 ".utf16.count, length: "Electrical".utf16.count)]
        ])])
    }

    func testPreparedChapterFindUsesEnactedTextAndExactSectionTargets() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let source = corpusRootURL.appendingPathComponent("2022-construction-codes/code-sections/building-code/chapters/1.html")
        let resolved = await store.debugRoute(for: source)
        let document = try await store.loadPreparedDocument(for: XCTUnwrap(resolved))
        let index = NativeReaderChapterFindIndex(document)
        let scope = try XCTUnwrap(document.sectionTargets.firstIndex { $0.sectionNumber == "101.2" })
        let jump = index.matches("Section BC 101.2")
        XCTAssertEqual(jump.map(\.sectionIndex), [scope])
        XCTAssertEqual(jump.map(\.kind), [.sectionNumber])
        XCTAssertEqual(jump.first?.anchor.blockID, document.sectionTargets[scope].blockID)

        let words = try XCTUnwrap(index.matches("maintenance demolition").first { $0.sectionIndex == scope })
        XCTAssertEqual(words.kind, .keywords)
        XCTAssertEqual(words.highlights.count, 2)
        let highlights = try words.highlights.map { match in
            let block = try XCTUnwrap(document.displayBlocks.first { $0.id == match.blockID }).block
            let text = block.runs.isEmpty ? block.plainText : block.runs.map(\.text).joined()
            return (text as NSString).substring(with: match.range)
        }
        XCTAssertEqual(highlights, ["maintenance", "demolition"])
    }

    @MainActor
    func testReaderFindTintPreservesSavedEvidenceForeground() {
        let content = NSAttributedString(string: "This code", attributes: [.foregroundColor: UIColor.label])
        let range = NSRange(location: 5, length: 4)
        let address = NativeChapterSelectionAddress(block: 1)
        let saved = NativeReaderSavedText.ranges([address: [range]])
            .applying(to: content, address: address, accent: .systemOrange)
        let tinted = NativeReaderFindTint.applying(to: saved, ranges: [range], activeRanges: [range])
        let whole = NativeReaderSavedText.whole.applying(to: content, address: address, accent: .systemOrange)
        XCTAssertEqual(tinted.string, content.string)
        XCTAssertEqual(tinted.attribute(.foregroundColor, at: 5, effectiveRange: nil) as? UIColor, ReaderSavedEvidenceStyle.foreground)
        XCTAssertEqual(whole.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, ReaderSavedEvidenceStyle.foreground)
        XCTAssertEqual(ReaderSavedEvidenceStyle.foreground.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)), UIColor(hex: "#00636D"))
        XCTAssertEqual(ReaderSavedEvidenceStyle.foreground.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)), UIColor(hex: "#91E8EF"))
        XCTAssertNotNil(tinted.attribute(.backgroundColor, at: 5, effectiveRange: nil))
        XCTAssertNil(saved.attribute(.backgroundColor, at: 5, effectiveRange: nil))
    }

    @MainActor
    func testClearingMountedReaderSelectionRetainsLinkedColorAndFindTint() throws {
        let selection = NativeChapterSelectionController()
        let first = NativeChapterSelectionAddress(block: 10)
        let firstLine = "Room 🪟"
        let secondLine = "Room again"
        let secondOffset = firstLine.utf16.count + 1
        let savedWord = NSRange(location: secondOffset, length: 4)
        let original = NSAttributedString(string: "\(firstLine)\n\(secondLine)", attributes: [.foregroundColor: UIColor.label])
        let linked = NativeReaderSavedText.linkedRanges([first: [savedWord]])
            .applying(to: original, address: first, accent: .systemOrange)
        let tinted = NativeReaderFindTint.applying(to: linked, ranges: [savedWord], activeRanges: [savedWord])
        let view = RichTextView()
        view.attributedText = tinted
        view.chapterSelectionTarget = NativeChapterSelectionTarget(controller: selection, address: first, components: [
            NSRange(location: 0, length: firstLine.utf16.count),
            NSRange(location: secondOffset, length: secondLine.utf16.count)
        ])
        selection.register(view, address: first)

        selection.clear()
        let displayed = try XCTUnwrap(view.attributedText)

        XCTAssertEqual(displayed.string, original.string)
        XCTAssertEqual(displayed.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, .label)
        XCTAssertEqual(displayed.attribute(.foregroundColor, at: secondOffset, effectiveRange: nil) as? UIColor, ReaderSavedEvidenceStyle.foreground)
        XCTAssertEqual(displayed.attribute(.nativeReaderSavedForeground, at: secondOffset + 3, effectiveRange: nil) as? UIColor, ReaderSavedEvidenceStyle.foreground)
        XCTAssertNil(displayed.attribute(.nativeReaderSavedForeground, at: secondOffset + 4, effectiveRange: nil))
        XCTAssertEqual(displayed.attribute(.backgroundColor, at: secondOffset, effectiveRange: nil) as? UIColor,
                       tinted.attribute(.backgroundColor, at: secondOffset, effectiveRange: nil) as? UIColor)
    }

    @MainActor
    func testGroupedReaderMapsSelectionAndTintsOnlySavedCharacters() throws {
        let lines = ["101.2 Scope.", "  Room 🪟 windows.  ", "Room again."]
        let blocks = NativeReaderDisplayBlock.blocks(from: lines.enumerated().map { index, text in
            NativeReaderRuntimeBlock(id: String(index), kind: index == 0 ? .heading : .paragraph,
                sourceOrder: index, sectionID: "scope", anchorIDs: [], plainText: text, runs: [],
                headingLevel: index == 0 ? 3 : nil, listItems: [])
        })
        let passage = NativeReaderPassageText(rows: blocks[...])
        let last = NativeChapterSelectionAddress(block: 2)
        let word = NativeChapterSelectionRange(.init(address: last, offset: 0), .init(address: last, offset: 4))
        let offset = try XCTUnwrap(passage.offset(for: word, quote: "Room"))
        XCTAssertEqual(offset, "101.2 Scope.\nRoom 🪟 windows.\n".utf16.count)
        XCTAssertEqual(passage.highlight(.init(excerpts: ["Room"], offsets: ["Room": [offset]])), .ranges([:]))
        let saved = passage.highlight(.init(excerpts: ["Room"], occurrences: ["Room": [1]]))
        XCTAssertEqual(saved, .ranges([last: [NSRange(location: 0, length: 4)]]))
        XCTAssertEqual(passage.highlight(.init(excerpts: ["Room"])), .ranges([:]))
        func linkedRoom(prefix: String = "", suffix: String = "", occurrences: [String: [Int]] = [:]) -> LinkedReaderPassage {
            .init(passages: [.init(exact: "Room", prefix: prefix, suffix: suffix, start: nil, end: nil)], occurrences: occurrences)
        }
        XCTAssertEqual(passage.linkedRanges(linkedRoom()), [:])
        XCTAssertEqual(passage.linkedRanges(linkedRoom(prefix: "windows.", suffix: "again.")),
                       [last: [NSRange(location: 0, length: 4)]])
        XCTAssertEqual(passage.linkedRanges(linkedRoom(occurrences: ["Room": [1]])),
                       [last: [NSRange(location: 0, length: 4)]])
        XCTAssertEqual(passage.linkedRanges(linkedRoom(suffix: "missing context")), [:])
        XCTAssertEqual(passage.occurrences(for: word, quote: "Room"), [1])
        XCTAssertEqual(passage.highlight(.init(excerpts: ["again."], occurrences: ["again.": [1]])), .ranges([:]))
        XCTAssertEqual(passage.highlight(.init(excerpts: ["again."], offsets: ["again.": [9999]])),
                       .ranges([last: [NSRange(location: 5, length: 6)]]))
        XCTAssertEqual(passage.highlight(.init(excerpts: ["Room"], occurrences: ["Room": [-1, 2]])), .ranges([:]))
        XCTAssertEqual(passage.highlight(.init(excerpts: ["windows.\nRoom"])),
                       passage.highlight(.init(excerpts: ["windows.  \u{00A0}Room"], occurrences: ["windows.  \u{00A0}Room": [0]])))
        let repeated = NativeReaderDisplayBlock.blocks(from: [NativeReaderRuntimeBlock(
            id: "repeat", kind: .paragraph, sourceOrder: 0, sectionID: "scope", anchorIDs: [],
            plainText: "🪟 ababa", runs: [], headingLevel: nil, listItems: [])])
        let overlapping = NativeReaderPassageText(rows: repeated[...])
        let secondABA = NativeChapterSelectionRange(.init(address: .init(block: 0), offset: 5),
                                                    .init(address: .init(block: 0), offset: 8))
        XCTAssertEqual(overlapping.occurrences(for: secondABA, quote: "aba"), [1])
        XCTAssertEqual(overlapping.highlight(.init(excerpts: ["aba"])), .ranges([:]))
        XCTAssertEqual(overlapping.highlight(.init(excerpts: ["aba"], occurrences: ["aba": [1]])),
                       .ranges([.init(block: 0): [NSRange(location: 5, length: 3)]]))
        let paragraphs = passage.highlight(.init(excerpts: ["windows.\nRoom"]))
        XCTAssertEqual(paragraphs, .ranges([
            .init(block: 1): [NSRange(location: "  Room 🪟 ".utf16.count, length: 8)],
            last: [NSRange(location: 0, length: 4)]
        ]))
        let original = NSAttributedString(string: "Room again.", attributes: [.foregroundColor: UIColor.label])
        let highlighted = saved.applying(to: original, address: last, accent: .systemOrange)
        XCTAssertEqual(highlighted.attribute(.foregroundColor, at: 3, effectiveRange: nil) as? UIColor, ReaderSavedEvidenceStyle.foreground)
        XCTAssertEqual(highlighted.attribute(.foregroundColor, at: 4, effectiveRange: nil) as? UIColor, .label)
        XCTAssertEqual(original.attribute(.foregroundColor, at: 3, effectiveRange: nil) as? UIColor, .label)
        let authored = NSAttributedString(string: "Room again.", attributes: [.foregroundColor: UIColor.label, .backgroundColor: UIColor.systemYellow])
        let linked = NativeReaderSavedText.linkedRanges([last: [NSRange(location: 0, length: 4)]])
            .applying(to: authored, address: last, accent: .systemOrange)
        XCTAssertEqual(linked.attribute(.foregroundColor, at: 3, effectiveRange: nil) as? UIColor, ReaderSavedEvidenceStyle.foreground)
        XCTAssertEqual(linked.attribute(.foregroundColor, at: 4, effectiveRange: nil) as? UIColor, .label)
        XCTAssertEqual(linked.attribute(.backgroundColor, at: 3, effectiveRange: nil) as? UIColor, .systemYellow)
        XCTAssertEqual(passage.range?.start.address.block, 0)
        XCTAssertEqual(passage.range?.end, .init(address: last, offset: lines.last!.utf16.count))

        let host = NativeChapterSelectionTarget(controller: NativeChapterSelectionController(),
            address: .init(block: 1), components: [NSRange(location: 0, length: lines[1].utf16.count),
                NSRange(location: lines[1].utf16.count + 1, length: lines[2].utf16.count)])
        let selection = NSRange(location: 2, length: lines[1].utf16.count + 3)
        let mapped = host.documentRange(selection)
        XCTAssertEqual(mapped.start, .init(address: .init(block: 1), offset: 2))
        XCTAssertEqual(mapped.end, .init(address: last, offset: 4))
        XCTAssertEqual(host.localRange(mapped, length: lines[1].utf16.count + 1 + lines[2].utf16.count), selection)
    }

    func testNativeReaderVisibleBlockResolutionObservesWithoutReassertingScrollPosition() {
        XCTAssertEqual(
            NativeReaderVisibleBlockResolver.topBlockID(
                from: ["previous": -24, "current": 8, "next": 90],
                threshold: 10
            ),
            "current"
        )
        XCTAssertEqual(
            NativeReaderVisibleBlockResolver.topBlockID(
                from: ["first": 24, "second": 90],
                threshold: 10
            ),
            "first"
        )
        XCTAssertNil(
            NativeReaderVisibleBlockResolver.topBlockID(from: [:], threshold: 10)
        )
    }

    func testNativeReaderTextPrefetchWindowIsBoundedAndDirectional() {
        XCTAssertEqual(
            NativeReaderAttributedTextPrefetchPlanner.indexRange(
                blockCount: 100,
                centerIndex: 10,
                direction: 1
            ),
            6..<35
        )
        XCTAssertEqual(
            NativeReaderAttributedTextPrefetchPlanner.indexRange(
                blockCount: 100,
                centerIndex: 10,
                direction: -1
            ),
            0..<15
        )
        XCTAssertEqual(
            NativeReaderAttributedTextPrefetchPlanner.indexRange(
                blockCount: 100,
                centerIndex: 98,
                direction: 1
            ),
            94..<100
        )
        XCTAssertEqual(
            NativeReaderAttributedTextPrefetchPlanner.indexRange(
                blockCount: 0,
                centerIndex: 0,
                direction: 1
            ),
            0..<0
        )
    }

    func testNativeReaderNearbyTextPrewarmsTheBoundedFinalCache() async throws {
        let cache = NativeReaderAttributedTextCache.shared
        cache.removeAll()
        defer { cache.removeAll() }
        let cacheID = "prefetched-row"
        let theme = ReaderTheme.default
        let accentColor = UIColor.systemBlue
        await cache.prewarm(
            items: [
                NativeReaderAttributedTextPrefetchItem(
                    cacheID: cacheID,
                    runs: [
                        NativeReaderRuntimeTextRun(
                            text: "PREFETCHED",
                            styles: [.bold],
                            linkTarget: nil
                        )
                    ],
                    fallbackText: "",
                    role: .body
                )
            ],
            theme: theme,
            accentColor: accentColor
        )

        let cached = cache.baseAttributedText(
            cacheKey: NativeReaderAttributedTextCacheKey.base(
                cacheID: cacheID,
                theme: theme,
                accentColor: accentColor
            ),
            runs: [],
            fallbackText: "cache miss",
            theme: theme,
            role: .note,
            accentColor: .systemRed
        )
        XCTAssertEqual(cached.string, "PREFETCHED")
    }

    func testNativeReaderNormalRowsUseFinalBoundedAttributedTextImmediately() throws {
        let cache = NativeReaderAttributedTextCache.shared
        cache.removeAll()
        defer { cache.removeAll() }
        let cacheKey = "final-row-typography"
        let first = cache.baseAttributedText(
            cacheKey: cacheKey,
            runs: [
                NativeReaderRuntimeTextRun(
                    text: "SECTION 101",
                    styles: [.bold],
                    linkTarget: nil
                )
            ],
            fallbackText: "",
            theme: .default,
            role: .majorHeading(level: 2),
            accentColor: .systemBlue
        )
        let second = cache.baseAttributedText(
            cacheKey: cacheKey,
            runs: [],
            fallbackText: "ignored because the cached final row wins",
            theme: .default,
            role: .body,
            accentColor: .systemRed
        )

        XCTAssertTrue(first === second)
        XCTAssertEqual(first.string, "SECTION 101")
        let font = try XCTUnwrap(first.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
        XCTAssertTrue(
            (first.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor)?
                .isEqual(UIColor.systemBlue) == true
        )
    }

    func testBundledTableRouting() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let paths = await store.debugRolloutSourcePaths(for: .isolatedTableFallback)
        var native = 0, web = 0, promoted = 0, projections = 0
        for path in paths where path != "2025-specialty-codes/chapters/32000013.html" {
            let resolved = await store.debugValidatedRoute(forRelativeSourcePath: path)
            let document = try await store.loadDocument(for: XCTUnwrap(resolved, path))
            for table in document.allTables {
                let grid = table.canUseTextGrid(searchQuery: "")
                if table.structureSHA256 == "699636b9331df8e547610a86091d3f6013d182047b46194bea995f83a71d7e74" {
                    projections += 1
                    XCTAssertTrue(grid, path)
                }
                if table.renderingClassification != .isolatedHTML {
                    native += 1
                } else if grid {
                    promoted += 1
                    XCTAssertEqual(table.cells.count, table.columnCount * table.rowCount)
                    XCTAssertFalse(table.canUseTextGrid(searchQuery: "Height"))
                    XCTAssertTrue(table.cells.allSatisfy { $0.columnSpan == 1 && $0.rowSpan == 1 })
                } else {
                    web += 1
                    XCTAssertTrue(table.sourceHTML?.contains("<table") == true, path)
                }
            }
        }
        print("Table inventory: native \(native), promoted \(promoted), web \(web)")
        XCTAssertGreaterThan(projections, 0)
        XCTAssertGreaterThan(promoted, projections)
        XCTAssertGreaterThan(web, 0)
        XCTAssertGreaterThan(native, 0)
    }

    @MainActor
    func testTableWebViewRecovery() async throws {
        let coordinator = TableWebView.Coordinator()
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.windows.first)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 340, height: 180))
        window.addSubview(view)
        defer { coordinator.stop(); view.removeFromSuperview() }
        view.navigationDelegate = coordinator
        let table = "<table><tr><td>Reader recovery</td></tr></table>"
        func waitFor(_ condition: () -> Bool) async throws {
            for _ in 0..<300 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTFail("Timed out waiting for the table renderer")
        }
        func isLoadingTable() -> Bool {
            view.subviews.compactMap { $0 as? UIStackView }.contains { row in
                row.arrangedSubviews.contains { ($0 as? UIActivityIndicatorView)?.isAnimating == true }
            }
        }
        var measured = false
        coordinator.heightChanged = { measured = $0 > 0 }
        coordinator.display(table, in: view)
        XCTAssertTrue(isLoadingTable())
        try await waitFor { measured }
        XCTAssertFalse(isLoadingTable())
        view.removeFromSuperview()
        coordinator.webViewWebContentProcessDidTerminate(view)
        measured = false
        window.addSubview(view)
        coordinator.resume(view)
        XCTAssertTrue(isLoadingTable())
        try await waitFor { measured }
        XCTAssertFalse(isLoadingTable())
        _ = try await view.evaluateJavaScript("document.body.innerHTML = ''")
        coordinator.foreground()
        measured = false
        try await waitFor { measured }
        XCTAssertFalse(isLoadingTable())
        let content = try await view.evaluateJavaScript("document.body.innerText")
        XCTAssertEqual((content as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), "Reader recovery")
        coordinator.display("<body></body>", in: view)
        try await waitFor { view.subviews.contains { $0 is UIButton } }
        XCTAssertFalse(isLoadingTable())
        coordinator.display(table, in: view)
        XCTAssertTrue(isLoadingTable())
        XCTAssertFalse(view.subviews.contains { $0 is UIButton })
    }

    func testPhaseFiveComplexTablePilotUsesBoundedIsolatedHTML() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let sourcePath = "2026-zoning-resolution/chapters/APP-D-21241.html"
        let resolvedRoute = await store.debugRoute(for: corpusRootURL.appendingPathComponent(sourcePath))
        let route = try XCTUnwrap(resolvedRoute)
        let document = try await store.loadDocument(for: route)
        let tables = document.blocks.compactMap(\.table)

        XCTAssertEqual(document.eligibility.state, .nativeWithTableFallback)
        XCTAssertEqual(document.eligibility.reasons, ["isolatedHTMLTableCount: 1"])
        XCTAssertEqual(tables.count, 1)
        let table = try XCTUnwrap(tables.first)
        XCTAssertEqual(table.rowCount, 139)
        XCTAssertEqual(table.columnCount, 5)
        XCTAssertEqual(table.renderingClassification, .isolatedHTML)
        XCTAssertTrue(table.classificationReasons.contains("mergedCells"))
        XCTAssertTrue(table.classificationReasons.contains("customBorders"))
        XCTAssertTrue(table.sourceHTML?.localizedCaseInsensitiveContains("<table") == true)
        XCTAssertEqual(Set(table.cells.map(\.id)).count, table.cells.count)

        let oversizedRoute = await store.debugValidatedRoute(
            forRelativeSourcePath: "2026-zoning-resolution/chapters/APP-C-21242.html"
        )
        let loadedOversizedRoute = try XCTUnwrap(oversizedRoute)
        let oversizedDocument = try await store.loadDocument(for: loadedOversizedRoute)
        let oversizedTable = try XCTUnwrap(oversizedDocument.blocks.compactMap(\.table).first)
        XCTAssertEqual(oversizedDocument.eligibility.state, .nativeWithTableFallback)
        XCTAssertEqual(oversizedTable.rowCount, 6_965)
        XCTAssertEqual(oversizedTable.cells.count, 23_612)
        XCTAssertEqual(oversizedTable.renderingClassification, .isolatedHTML)
    }

    func testPhaseFourMediaPilotsResolveBundledAssetsAndAccessibilityText() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let expectedMediaCounts = [
            "2022-construction-codes/code-sections/building-code/chapters/30.html": 1,
            "2022-construction-codes/code-sections/building-code/chapters/M.html": 2,
            "2022-construction-codes/code-sections/building-code/chapters/R.html": 5,
            "2022-construction-codes/code-sections/building-code/chapters/S.html": 15,
            "2026-enacted-administrative-code/chapters/30000095.html": 3
        ]

        for (sourcePath, expectedCount) in expectedMediaCounts {
            let resolvedRoute = await store.debugRoute(for: corpusRootURL.appendingPathComponent(sourcePath))
            let route = try XCTUnwrap(resolvedRoute)
            let document = try await store.loadDocument(for: route)
            let media = document.blocks.flatMap(\.media)

            XCTAssertEqual(media.count, expectedCount, sourcePath)
            XCTAssertEqual(Set(media.map(\.id)).count, expectedCount, sourcePath)
            for item in media {
                let url = try XCTUnwrap(NativeReaderDocumentStore.resolvedMediaURL(for: item, route: route))
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), item.id)
                XCTAssertNotNil(item.assetSHA256)
            }
            if sourcePath.contains("enacted-administrative-code") {
                XCTAssertTrue(media.allSatisfy { $0.accessibilityText?.isEmpty == false })
            }
        }
    }

    func testMissingPhaseFourMediaAssetRequiresWholeChapterFallback() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let sourcePath = "2022-construction-codes/code-sections/building-code/chapters/30.html"
        let resolvedRoute = await store.debugRoute(for: corpusRootURL.appendingPathComponent(sourcePath))
        let route = try XCTUnwrap(resolvedRoute)
        let temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("native-reader-phase-4-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryRoot) }

        let copiedSourceURL = temporaryRoot.appendingPathComponent(sourcePath)
        try FileManager.default.createDirectory(
            at: copiedSourceURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.copyItem(at: route.sourceURL, to: copiedSourceURL)
        let missingAssetRoute = NativeReaderDocumentRoute(
            relativeSourcePath: route.relativeSourcePath,
            sourceURL: copiedSourceURL,
            documentURL: route.documentURL,
            sourceSHA256: route.sourceSHA256,
            documentID: route.documentID,
            documentSHA256: route.documentSHA256,
            compressedSHA256: route.compressedSHA256,
            uncompressedByteCount: route.uncompressedByteCount,
            compressedByteCount: route.compressedByteCount
        )

        do {
            _ = try await store.loadDocument(for: missingAssetRoute)
            XCTFail("A chapter with an unavailable media asset must not remain native.")
        } catch let error as NativeReaderDocumentStoreError {
            guard case .mediaValidationFailed(let reason) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(reason.contains("unreadable asset") || reason.contains("unresolved asset"), reason)
        }
    }

    func testUnusuallyLargeMapDownsamplesToRequestedPixelBound() throws {
        let mapURL = corpusRootURL.appendingPathComponent(
            "2026-zoning-resolution/assets/zr-140ad79f747c8e92-TransitZoneMap14.jpg"
        )
        let data = try Data(contentsOf: mapURL, options: [.mappedIfSafe])
        let image = try XCTUnwrap(ImageBlockCache.downsampledImage(data: data, maxPixelSize: 512))
        let maximumPixelDimension = max(image.size.width * image.scale, image.size.height * image.scale)

        XCTAssertLessThanOrEqual(maximumPixelDimension, 512)
        XCTAssertGreaterThan(data.count, 2_000_000)
    }

    func testNativeDocumentIntegrityFailureRequiresFallback() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let sourcePath = try XCTUnwrap(NativeReaderDocumentStore.debugPilotSourcePaths.sorted().first)
        let sourceURL = corpusRootURL.appendingPathComponent(sourcePath)
        let resolvedRoute = await store.debugRoute(for: sourceURL)
        let route = try XCTUnwrap(resolvedRoute)
        let invalidRoute = NativeReaderDocumentRoute(
            relativeSourcePath: route.relativeSourcePath,
            sourceURL: route.sourceURL,
            documentURL: route.documentURL,
            sourceSHA256: route.sourceSHA256,
            documentID: route.documentID,
            documentSHA256: route.documentSHA256,
            compressedSHA256: String(repeating: "0", count: 64),
            uncompressedByteCount: route.uncompressedByteCount,
            compressedByteCount: route.compressedByteCount
        )

        do {
            _ = try await store.loadDocument(for: invalidRoute)
            XCTFail("A document with a mismatched compressed hash must not render natively.")
        } catch let error as NativeReaderDocumentStoreError {
            XCTAssertEqual(error, .hashMismatch(sourcePath))
        }
    }

    func testNativeSearchParagraphResolvesToItsTextBlock() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let sourcePath = "2022-construction-codes/code-sections/general-administrative-provisions/chapters/Chapter 1.html"
        let availablePaths = await store.debugValidatedSourcePaths()
        XCTAssertTrue(availablePaths.contains(sourcePath), "Missing paragraph fixture at \(corpusRootURL.path); related paths: \(availablePaths.filter { $0.contains("general-administrative") })")
        let resolved = await store.debugValidatedRoute(forRelativeSourcePath: sourcePath)
        let route = try XCTUnwrap(resolved)
        let document = try await store.loadDocument(for: route)
        let target = try XCTUnwrap(NativeReaderLocationResolver.initialBlockID(
            in: document, rememberedBlockID: nil, rememberedAnchorID: nil,
            initialAnchorID: nil, initialSectionNumber: "5.12.", initialSectionTitle: "Concrete operations."
        ))
        let block = try XCTUnwrap(NativeReaderDisplayBlock.blocks(from: document.blocks).first { $0.id == target })
        XCTAssertTrue(block.block.plainText.contains("Concrete operations"))
        XCTAssertNotEqual(target, document.blocks.first?.id)
    }

    @MainActor
    func testAttributedCachePreservesAttributeAndLayoutInvalidation() {
        let seed = NSAttributedString(string: "Code source", attributes: [.font: UIFont.systemFont(ofSize: 17), .link: URL(string: "https://example.invalid/a")!])
        let equalCopy = NSAttributedString(attributedString: seed)
        let same = AttributedTextView.debugCacheProbe(seed: seed, candidate: equalCopy)
        XCTAssertFalse(same.requiresUpdate)
        XCTAssertTrue(same.hasMeasurement)
        for key in [NSAttributedString.Key.font, .link] {
            let changed = NSMutableAttributedString(attributedString: seed)
            changed.addAttribute(key, value: key == .font ? UIFont.systemFont(ofSize: 22) : URL(string: "https://example.invalid/b")!, range: NSRange(location: 0, length: changed.length))
            let result = AttributedTextView.debugCacheProbe(seed: seed, candidate: changed)
            XCTAssertTrue(result.requiresUpdate)
            XCTAssertFalse(result.hasMeasurement)
        }
        let width = AttributedTextView.debugCacheProbe(seed: seed, candidate: equalCopy, width: 400)
        XCTAssertTrue(width.requiresUpdate); XCTAssertFalse(width.hasMeasurement)
        let category = AttributedTextView.debugCacheProbe(seed: seed, candidate: equalCopy, category: .accessibilityExtraExtraExtraLarge)
        XCTAssertTrue(category.requiresUpdate); XCTAssertFalse(category.hasMeasurement)
        XCTAssertTrue(AttributedTextView.debugCacheProbe(seed: seed, candidate: equalCopy, fillImages: true).requiresUpdate)
    }

    func testBoundedEagerStackPolicyAndActualChapterSizes() async throws {
        func rows(_ count: Int, text: String, kind: NativeReaderRuntimeBlockKind = .paragraph) -> [NativeReaderDisplayBlock] {
            (0..<count).map { index in
                let block = NativeReaderRuntimeBlock(id: "row-\(index)", kind: kind, sourceOrder: index,
                    sectionID: nil, anchorIDs: [], plainText: text, runs: [], headingLevel: nil, listItems: [])
                return NativeReaderDisplayBlock(id: block.id, sourceBlockID: block.id, block: block,
                    hierarchyIndentation: 0, usesCompactSpacing: false)
            }
        }
        XCTAssertTrue(NativeReaderStackPolicy.usesEagerStack(rows(32, text: "x")))
        XCTAssertFalse(NativeReaderStackPolicy.usesEagerStack(rows(33, text: "x")))
        XCTAssertTrue(NativeReaderStackPolicy.usesEagerStack(rows(1, text: String(repeating: "x", count: 32_768))))
        XCTAssertFalse(NativeReaderStackPolicy.usesEagerStack(rows(1, text: String(repeating: "x", count: 32_769))))
        XCTAssertFalse(NativeReaderStackPolicy.usesEagerStack(rows(2, text: String(repeating: "x", count: 20_000))))
        XCTAssertFalse(NativeReaderStackPolicy.usesEagerStack(rows(1, text: String(repeating: "😀", count: 16_385))))
        for kind in [NativeReaderRuntimeBlockKind.table, .image, .figure, .unsupportedHTML] {
            XCTAssertFalse(NativeReaderStackPolicy.usesEagerStack(rows(1, text: "x", kind: kind)))
        }
        let list = NativeReaderRuntimeBlock(id: "list", kind: .orderedList, sourceOrder: 0,
            sectionID: nil, anchorIDs: [], plainText: "item", runs: [], headingLevel: nil,
            listItems: [NativeReaderRuntimeListItem(id: "item", depth: 0, ordinal: 1, plainText: "item", runs: [], segments: [], children: [])])
        XCTAssertFalse(NativeReaderStackPolicy.usesEagerStack([NativeReaderDisplayBlock(id: list.id,
            sourceBlockID: list.id, block: list, hierarchyIndentation: 0, usesCompactSpacing: false)]))
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        for (path, expected) in [("2026-existing-building-code/chapters/15.html", true),
                                 ("2026-existing-building-code/chapters/1.html", false),
                                 ("2014-construction-codes/chapters/bc-7.html", false)] {
            let resolved = await store.debugValidatedRoute(forRelativeSourcePath: path)
            let route = try XCTUnwrap(resolved)
            let document = try await store.loadDocument(for: route)
            let blocks = NativeReaderDisplayBlock.blocks(from: document.blocks)
            XCTAssertEqual(NativeReaderStackPolicy.usesEagerStack(blocks), expected,
                "\(path): \(blocks.count) display rows, \(blocks.reduce(0) { $0 + $1.block.plainText.utf16.count }) UTF-16 units")
        }
    }

    func testFireCodeNumberedParagraphLocation() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let source = "2026-enacted-administrative-code/chapters/30000095.html"
        let resolved = await store.debugValidatedRoute(forRelativeSourcePath: source)
        let route = try XCTUnwrap(resolved)
        let prepared = try await store.loadPreparedDocument(for: route)
        let subsection = try XCTUnwrap(prepared.displayBlocks.first {
            $0.block.kind == .paragraph && $0.block.plainText.hasPrefix("403.1 General.")
        })
        XCTAssertEqual(NativeReaderLocationResolver.initialBlockID(
            in: prepared.document, prepared: prepared, rememberedBlockID: nil,
            rememberedAnchorID: nil, initialAnchorID: nil,
            initialSectionNumber: "403.1", initialSectionTitle: "403.1 General."
        ), subsection.id)
        let owner = try XCTUnwrap(prepared.navigationIndex[subsection.id]?.sectionTargetIndex)
        XCTAssertTrue(prepared.sectionTargets[owner].title.localizedCaseInsensitiveContains("Public Gatherings"))
    }

    func testStableBlockAndAnchorLocationResolution() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let sourcePath = "2026-existing-building-code/chapters/1.html"
        let resolvedRoute = await store.debugRoute(for: corpusRootURL.appendingPathComponent(sourcePath))
        let route = try XCTUnwrap(resolvedRoute)
        let document = try await store.loadDocument(for: route)
        let anchor = try XCTUnwrap(document.anchors.first(where: { $0.blockID != nil }))
        let anchorBlockID = try XCTUnwrap(anchor.blockID)
        let rememberedBlockID = try XCTUnwrap(document.blocks.last?.id)

        XCTAssertEqual(
            NativeReaderLocationResolver.initialBlockID(
                in: document,
                opensAtChapterTop: true,
                rememberedBlockID: rememberedBlockID,
                rememberedAnchorID: anchor.id,
                initialAnchorID: anchor.id,
                initialSectionNumber: ""
            ),
            document.blocks.first?.id
        )

        XCTAssertEqual(
            NativeReaderLocationResolver.initialBlockID(
                in: document,
                rememberedBlockID: rememberedBlockID,
                rememberedAnchorID: anchor.id,
                initialAnchorID: nil,
                initialSectionNumber: ""
            ),
            rememberedBlockID
        )
        XCTAssertEqual(
            NativeReaderLocationResolver.initialBlockID(
                in: document,
                rememberedBlockID: "missing-block",
                rememberedAnchorID: anchor.id,
                initialAnchorID: nil,
                initialSectionNumber: ""
            ),
            anchorBlockID
        )
        XCTAssertEqual(
            NativeReaderLocationResolver.blockID(forAnchorID: anchor.id, in: document),
            anchorBlockID
        )

        let segmentedBlock = try XCTUnwrap(
            NativeReaderDisplayBlock.blocks(from: document.blocks)
                .first(where: { $0.id != $0.sourceBlockID })
        )
        XCTAssertEqual(
            NativeReaderLocationResolver.initialBlockID(
                in: document,
                rememberedBlockID: segmentedBlock.id,
                rememberedAnchorID: nil,
                initialAnchorID: nil,
                initialSectionNumber: ""
            ),
            segmentedBlock.id
        )
        XCTAssertEqual(
            NativeReaderDisplayBlock.sourceBlockID(for: segmentedBlock.id, in: document),
            segmentedBlock.sourceBlockID
        )
    }

    func testLineBreakProvisionsBecomeStableDisplayBlocks() {
        let paragraph = NativeReaderRuntimeBlock(
            id: "authored-paragraph",
            kind: .paragraph,
            sourceOrder: 0,
            sectionID: "ebc-101",
            anchorIDs: ["rid-ebc-101"],
            plainText: "101.1 General.\nFirst continuation.\n101.2 Scope.\nSecond continuation.",
            runs: [
                NativeReaderRuntimeTextRun(
                    text: "101.1 General.\nFirst continuation.\n",
                    styles: [.bold],
                    linkTarget: nil
                ),
                NativeReaderRuntimeTextRun(
                    text: "101.2 Scope.\nSecond continuation.",
                    styles: [],
                    linkTarget: nil
                )
            ],
            headingLevel: nil,
            listItems: []
        )

        let displayBlocks = NativeReaderDisplayBlock.blocks(from: [paragraph])

        XCTAssertEqual(displayBlocks.map(\.id), ["authored-paragraph", "authored-paragraph::segment-1"])
        XCTAssertEqual(displayBlocks.map(\.sourceBlockID), ["authored-paragraph", "authored-paragraph"])
        XCTAssertEqual(
            displayBlocks.map(\.block.plainText),
            ["101.1 General.\nFirst continuation.", "101.2 Scope.\nSecond continuation."]
        )
        XCTAssertTrue(displayBlocks.allSatisfy(\.usesCompactSpacing))
        XCTAssertEqual(displayBlocks.first?.block.runs.first?.styles, [.bold])
        XCTAssertEqual(displayBlocks.last?.block.sectionID, paragraph.sectionID)
        XCTAssertEqual(displayBlocks.last?.block.anchorIDs, paragraph.anchorIDs)
    }

    @MainActor
    func testReaderContextsRememberNativeBlocksIndependently() {
        let chapterID: Int64 = -9_900_003
        defer {
            BrowserContextID.clearChapterPosition(for: chapterID, context: .primary)
            BrowserContextID.clearChapterPosition(for: chapterID, context: .secondary)
        }

        let first = BrowserContextID.chapterPositionBinding(for: chapterID, context: .primary, \.nativeBlockID)
        let second = BrowserContextID.chapterPositionBinding(for: chapterID, context: .secondary, \.nativeBlockID)
        first.wrappedValue = "reader-one-block"
        second.wrappedValue = "reader-two-block"
        XCTAssertEqual(first.wrappedValue, "reader-one-block")
        XCTAssertEqual(second.wrappedValue, "reader-two-block")
        BrowserContextID.clearChapterPosition(for: chapterID, context: .primary)
        XCTAssertFalse(BrowserContextID.hasChapterPosition(for: chapterID, context: .primary))
        XCTAssertEqual(second.wrappedValue, "reader-two-block")
    }

    func testAttributedTextPreservesInlineFormattingAndLinks() throws {
        let url = try XCTUnwrap(URL(string: "#section-102"))
        let text = NativeReaderAttributedTextBuilder.attributedText(
            runs: [
                NativeReaderRuntimeTextRun(
                    text: "Linked provision",
                    styles: [.bold, .italic, .underline],
                    linkTarget: url.absoluteString
                )
            ],
            fallbackText: "",
            theme: .default,
            role: .body,
            accentColor: .systemBlue
        )
        let attributes = text.attributes(at: 0, effectiveRange: nil)
        let font = try XCTUnwrap(attributes[.font] as? UIFont)

        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitItalic))
        XCTAssertEqual(attributes[.underlineStyle] as? Int, NSUnderlineStyle.single.rawValue)
        XCTAssertEqual((attributes[.link] as? URL)?.fragment, "section-102")

        let plainText = NativeReaderAttributedTextBuilder.attributedText(
            runs: [NativeReaderRuntimeTextRun(text: "Body", styles: [], linkTarget: nil)],
            fallbackText: "",
            theme: .default,
            role: .body,
            accentColor: .systemBlue
        )
        let plainFont = try XCTUnwrap(plainText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertEqual(plainFont.familyName, ReaderTheme.default.bodyFont.familyName)
    }

    func testNativeHeadingPresentationRecoversPublishedHierarchy() {
        func heading(_ text: String, sourceLevel: Int) -> NativeReaderRuntimeBlock {
            NativeReaderRuntimeBlock(
                id: text,
                kind: .heading,
                sourceOrder: 0,
                sectionID: nil,
                anchorIDs: [],
                plainText: text,
                runs: [],
                headingLevel: sourceLevel,
                listItems: []
            )
        }

        XCTAssertEqual(
            NativeReaderHeadingPresentation(block: heading("Chapter 1: Administration", sourceLevel: 6)),
            NativeReaderHeadingPresentation(level: 1, style: .chapter)
        )
        XCTAssertEqual(
            NativeReaderHeadingPresentation(block: heading("Section BC 101: General", sourceLevel: 6)),
            NativeReaderHeadingPresentation(level: 2, style: .majorSection)
        )
        XCTAssertEqual(
            NativeReaderHeadingPresentation(block: heading("101.4 Referenced codes.", sourceLevel: 6)),
            NativeReaderHeadingPresentation(level: 3, style: .provision)
        )
        XCTAssertEqual(
            NativeReaderHeadingPresentation(block: heading("101.4.2.1 Prior code buildings.", sourceLevel: 6)),
            NativeReaderHeadingPresentation(level: 5, style: .provision)
        )
        XCTAssertEqual(
            NativeReaderHeadingPresentation(block: heading("EBC 101 GENERAL", sourceLevel: 3)),
            NativeReaderHeadingPresentation(level: 3, style: .provision)
        )

        let nestedHeading = heading("101.4.2.1 Prior code buildings.", sourceLevel: 6)
        let nestedParagraph = NativeReaderRuntimeBlock(
            id: "nested-paragraph",
            kind: .paragraph,
            sourceOrder: 1,
            sectionID: nil,
            anchorIDs: [],
            plainText: "Nested body",
            runs: [],
            headingLevel: nil,
            listItems: []
        )
        let displayBlocks = NativeReaderDisplayBlock.blocks(from: [nestedHeading, nestedParagraph])
        XCTAssertEqual(displayBlocks.map(\.hierarchyIndentation), [24, 24])
    }

    func testPhaseSixSearchIndexFindsOrderedCaseInsensitiveMatches() {
        let paragraph = NativeReaderRuntimeBlock(
            id: "search-paragraph",
            kind: .paragraph,
            sourceOrder: 4,
            sectionID: "section-101",
            anchorIDs: ["JD_BC101"],
            plainText: "General requirements. A GENERAL rule remains generally applicable.",
            runs: [],
            headingLevel: nil,
            listItems: []
        )
        let displayBlocks = NativeReaderDisplayBlock.blocks(from: [paragraph])

        let matches = NativeReaderSearchIndex.matches(query: "general", in: displayBlocks)

        XCTAssertEqual(matches.count, 3)
        XCTAssertEqual(matches.map(\.blockID), Array(repeating: "search-paragraph", count: 3))
        XCTAssertEqual(matches.map(\.range.location), matches.map(\.range.location).sorted())
        XCTAssertTrue(matches.allSatisfy { $0.snippet.localizedCaseInsensitiveContains("general") })
        XCTAssertTrue(NativeReaderSearchIndex.matches(query: "   ", in: displayBlocks).isEmpty)
    }

    func testReaderSearchPrioritizesDefinitionAndAcceptsSingleTypo() {
        let texts = ["Handling hazardous materials safely.", "HAZARDOUS MATERIALS. Those chemicals or substances that are physical hazards."]
        let blocks = texts.enumerated().map { index, text in
            NativeReaderRuntimeBlock(id: "definition-search-\(index)", kind: .paragraph,
                sourceOrder: index, sectionID: "section-202", anchorIDs: [], plainText: text,
                runs: [], headingLevel: nil, listItems: [])
        }
        let display = NativeReaderDisplayBlock.blocks(from: blocks)
        for query in ["hazardous materials", "harzadous materials", "HAZARDOUS   MATERIALS"] {
            let matches = NativeReaderSearchIndex.matches(query: query, in: display)
            XCTAssertEqual(matches.first?.blockID, "definition-search-1", query)
            XCTAssertEqual(matches.first?.range.location, 0, query)
            XCTAssertEqual(matches.first?.sourceBlockID, "definition-search-1", query)
        }
        XCTAssertTrue(NativeReaderSearchIndex.matches(query: "unrelated materials", in: display).isEmpty)
    }

    func testPhaseSixSearchHighlightsActiveMatchWithoutLosingText() throws {
        let source = "Scope and scope"
        let ranges = NativeReaderSearchIndex.ranges(of: "scope", in: source)
        let text = NativeReaderAttributedTextBuilder.attributedText(
            runs: [NativeReaderRuntimeTextRun(text: source, styles: [.bold], linkTarget: nil)],
            fallbackText: "",
            theme: .default,
            role: .body,
            accentColor: .systemTeal,
            highlightRanges: ranges,
            activeHighlightRange: ranges.last
        )

        XCTAssertEqual(text.string, source)
        XCTAssertEqual(ranges.count, 2)
        XCTAssertNil(text.attribute(.backgroundColor, at: ranges[0].location, effectiveRange: nil))
        XCTAssertEqual(
            text.attribute(.underlineStyle, at: ranges[1].location, effectiveRange: nil) as? Int,
            NSUnderlineStyle.single.rawValue
        )
        let font = try XCTUnwrap(text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
    }

    func testPhaseSixSelectionMenuPreservesCopyShareAndAddsSingularSparkleResearch() {
        let menu = ReaderSelectionMenuBuilder.menu(
            selectedText: "  enacted requirement  ",
            addToNote: UIAction(title: "Add to Note") { _ in },
            suggestedActions: [
                UIAction(title: "Copy") { _ in },
                UIAction(title: "Share") { _ in }
            ],
            onResearchSelection: { _ in }
        )
        let actions = menu.children.compactMap { $0 as? UIAction }

        XCTAssertEqual(actions.map(\.title), ["Add to Note", "Ask Assistant", "Copy", "Share"])
        XCTAssertEqual(ReaderSelectionMenuBuilder.researchSystemImageName, "sparkle")
        XCTAssertEqual(
            ReaderSelectionMenuBuilder.selectableTextAccessibilityIdentifier,
            "native-reader-enacted-text"
        )
    }

    func testFirstUseResearchExampleAlwaysUsesBundledBuildingCodeTitle() throws {
        let versions = BundleDatabaseLocator().availableCodeVersions()
        let example = try XCTUnwrap(
            FirstUseResearchExample.bundledBuildingCodeTitle(in: versions)
        )

        XCTAssertEqual(example.section.sectionNumber, "101.1")
        XCTAssertEqual(example.codePrefix, "BC")
        XCTAssertEqual(
            UserContentSyncCodeVersion.server(try XCTUnwrap(example.codeVersion)),
            UserContentSyncCodeVersion.canonicalNYC2022
        )
        XCTAssertFalse(example.officialText.isEmpty)
    }

    func testPhaseSixLinkResolverDecodesAuthoredTemplatesAndCrossCodeAnchors() throws {
        let templateURL = try XCTUnwrap(
            NativeReaderLinkResolver.linkURL(
                for: "{{ pathname: '/codes/newyorkcity/latest/NYCadmin/0-0-0-194709', hash: '#JD_MC702' }}"
            )
        )
        XCTAssertEqual(templateURL.fragment, "JD_MC702")
        XCTAssertEqual(
            NativeReaderLinkResolver.reference(for: templateURL),
            NativeReaderReference(kind: .section, codePrefix: "MC", token: "702")
        )

        let tableURL = try XCTUnwrap(NativeReaderLinkResolver.fragmentURL("JD_BCTable1607.1"))
        XCTAssertEqual(
            NativeReaderLinkResolver.reference(for: tableURL),
            NativeReaderReference(kind: .section, codePrefix: "BC", token: "1607.1")
        )

        let chapterURL = try XCTUnwrap(NativeReaderLinkResolver.fragmentURL("JD_BCCh.16"))
        XCTAssertEqual(
            NativeReaderLinkResolver.reference(for: chapterURL),
            NativeReaderReference(kind: .chapter, codePrefix: "BC", token: "16")
        )

        let zoningURL = try XCTUnwrap(URL(string: "https://zr.planning.nyc.gov/article-i/chapter-1#11-122"))
        XCTAssertEqual(
            NativeReaderLinkResolver.reference(for: zoningURL),
            NativeReaderReference(kind: .section, codePrefix: "ZR", token: "11-122")
        )

        let title28ChapterURL = try XCTUnwrap(NativeReaderLinkResolver.fragmentURL("JD_T28C001"))
        XCTAssertEqual(
            NativeReaderLinkResolver.reference(for: title28ChapterURL),
            NativeReaderReference(kind: .chapter, codePrefix: "T28", token: "1")
        )

        let title28ArticleURL = try XCTUnwrap(NativeReaderLinkResolver.fragmentURL("JD_28-103"))
        XCTAssertEqual(
            NativeReaderLinkResolver.reference(for: title28ArticleURL),
            NativeReaderReference(kind: .article, codePrefix: "T28", token: "28-103")
        )

        let title24AlphaChapterURL = try XCTUnwrap(NativeReaderLinkResolver.fragmentURL("JD_T24C005A"))
        XCTAssertEqual(
            NativeReaderLinkResolver.reference(for: title24AlphaChapterURL),
            NativeReaderReference(kind: .chapter, codePrefix: "T24", token: "5-A")
        )

        let title24SectionURL = try XCTUnwrap(NativeReaderLinkResolver.fragmentURL("JD_24-526"))
        XCTAssertEqual(
            NativeReaderLinkResolver.reference(for: title24SectionURL),
            NativeReaderReference(kind: .section, codePrefix: "T24", token: "24-526")
        )

        let title25ChapterURL = try XCTUnwrap(NativeReaderLinkResolver.fragmentURL("JD_T25C003"))
        XCTAssertEqual(
            NativeReaderLinkResolver.reference(for: title25ChapterURL),
            NativeReaderReference(kind: .chapter, codePrefix: "T25", token: "3")
        )

        let title26SectionURL = try XCTUnwrap(NativeReaderLinkResolver.fragmentURL("JD_26-101"))
        XCTAssertEqual(
            NativeReaderLinkResolver.reference(for: title26SectionURL),
            NativeReaderReference(kind: .section, codePrefix: "T26", token: "26-101")
        )

        let housingSectionURL = try XCTUnwrap(NativeReaderLinkResolver.fragmentURL("JD_27-2077"))
        XCTAssertEqual(
            NativeReaderLinkResolver.reference(for: housingSectionURL),
            NativeReaderReference(kind: .section, codePrefix: "T27", token: "27-2077")
        )

        let localLawURL = try XCTUnwrap(NativeReaderLinkResolver.fragmentURL("JD_L.L.2023/077"))
        XCTAssertEqual(
            NativeReaderLinkResolver.reference(for: localLawURL),
            NativeReaderReference(kind: .section, codePrefix: "LL", token: "L.L. 2023/077")
        )

        for (law, record) in [("2009/085", "205686"), ("2013/141", "203359"), ("2024/128", "229581")] {
            let path = "/codes/newyorkcity/latest/NYCadmin/0-0-0-\(record)"
            let fragment = "JD_L.L.\(law)"
            let target = "{{ pathname: '\(path)', hash: '#\(fragment)' }}"
            let expected = "https://codelibrary.amlegal.com\(path)#\(fragment)"
            XCTAssertEqual(NativeReaderLinkResolver.linkURL(for: target)?.absoluteString, expected)
            let html = "<Link class=\"Jump\" to=\"\(target)\">L.L. \(law)</Link>"
            XCTAssertEqual(NativeReaderLinkResolver.rewritePublishedLocalLawLinks(in: html),
                           "<a href=\"\(expected)\">L.L. \(law)</a>")
        }
        XCTAssertEqual(
            NativeReaderSectionNavigator.sectionNumber(from: "SECTION BC 101 General", anchorID: nil),
            "101"
        )
        XCTAssertEqual(
            NativeReaderSectionNavigator.sectionNumber(from: "EBC 101 General", anchorID: nil),
            "101"
        )
    }

    func testNativeReaderCodeSectionResolverUsesExactCollectionsAndFailsClosed() {
        let codeSections = [
            CodeSectionCategory(id: 1, codeID: 1, name: "BUILDING CODE"),
            CodeSectionCategory(id: 2, codeID: 1, name: "GENERAL ADMINISTRATIVE PROVISIONS"),
            CodeSectionCategory(id: 3, codeID: 1, name: "ADMINISTRATIVE CODE TITLE 24"),
            CodeSectionCategory(id: 4, codeID: 1, name: "ADMINISTRATIVE CODE TITLE 28"),
            CodeSectionCategory(id: 5, codeID: 1, name: "HOUSING MAINTENANCE CODE"),
            CodeSectionCategory(id: 6, codeID: 1, name: "CONSTRUCTION-RELATED LOCAL LAWS"),
            CodeSectionCategory(id: 7, codeID: 1, name: "1968 BUILDING CODE"),
            CodeSectionCategory(id: 8, codeID: 1, name: "ADMINISTRATIVE CODE TITLE 25"),
            CodeSectionCategory(id: 9, codeID: 1, name: "ADMINISTRATIVE CODE TITLE 26")
        ]

        XCTAssertEqual(NativeReaderCodeSectionResolver.codeSectionID(for: "BC", in: codeSections), 1)
        XCTAssertEqual(NativeReaderCodeSectionResolver.codeSectionID(for: "AC", in: codeSections), 2)
        XCTAssertEqual(NativeReaderCodeSectionResolver.codeSectionID(for: "T24", in: codeSections), 3)
        XCTAssertEqual(NativeReaderCodeSectionResolver.codeSectionID(for: "T25", in: codeSections), 8)
        XCTAssertEqual(NativeReaderCodeSectionResolver.codeSectionID(for: "T26", in: codeSections), 9)
        XCTAssertEqual(NativeReaderCodeSectionResolver.codeSectionID(for: "T28", in: codeSections), 4)
        XCTAssertEqual(
            NativeReaderCodeSectionResolver.codeSectionID(
                for: "T28",
                in: Array(codeSections.prefix(2))
            ),
            2
        )
        XCTAssertEqual(NativeReaderCodeSectionResolver.codeSectionID(for: "T27", in: codeSections), 5)
        XCTAssertEqual(NativeReaderCodeSectionResolver.codeSectionID(for: "LL", in: codeSections), 6)

        let unavailableFireReference = NativeReaderReference(
            kind: .section,
            codePrefix: "FC",
            token: "105"
        )
        XCTAssertNil(
            NativeReaderCodeSectionResolver.targetCodeSectionID(
                for: unavailableFireReference,
                sourceCodeSectionID: 1,
                codeSections: codeSections
            )
        )

        let sameCodeReference = NativeReaderReference(
            kind: .section,
            codePrefix: nil,
            token: "101.1"
        )
        XCTAssertEqual(
            NativeReaderCodeSectionResolver.targetCodeSectionID(
                for: sameCodeReference,
                sourceCodeSectionID: 1,
                codeSections: codeSections
            ),
            1
        )
    }

    func testQuickPreviewReferencesStayInBuildingCodeForBothEditions() throws {
        for edition in [UserContentSyncCodeVersion.canonicalNYC2022, UserContentSyncCodeVersion.canonicalNYC2014] {
            let version = try XCTUnwrap(BundleDatabaseLocator().availableCodeVersions().first {
                UserContentSyncCodeVersion.server($0.codeVersion) == edition
            })
            let store = try AuthoredCodeStore(jsonURL: version.fileURL, codeID: version.authoredCodeID, jurisdictionID: version.jurisdictionID)
            let buildingID = try XCTUnwrap(store.codeSections().first { $0.name == "BUILDING CODE" }?.id)
            let source = try XCTUnwrap(store.sectionSummary(sectionNumber: "107.5", codeSectionID: buildingID))
            let detail = try XCTUnwrap(store.sectionDetail(sectionID: source.id))
            let references = CodeReferenceResolver().resolveReferences(in: detail.officialText, codeSectionID: detail.codeSectionID, database: store)
            let reference = try XCTUnwrap(references.first { $0.label == "Chapter 10" })
            guard case .chapter(let chapter) = reference.destination else { return XCTFail("Expected chapter destination") }
            XCTAssertEqual(chapter.codeSectionID, buildingID, edition)
            XCTAssertEqual(chapter.chapterNumber, "10", edition)
            XCTAssertTrue(chapter.title.localizedCaseInsensitiveContains("Means of Egress"), chapter.title)
            XCTAssertFalse(store.sections(chapterID: chapter.id).isEmpty)
        }
    }

    func testQuickPreviewReferenceScopeDoesNotFallBackToAnotherCode() throws {
        let version = try XCTUnwrap(BundleDatabaseLocator().availableCodeVersions().first {
            UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.canonicalNYC2022
        })
        let store = try AuthoredCodeStore(jsonURL: version.fileURL, codeID: version.authoredCodeID, jurisdictionID: version.jurisdictionID)
        let resolver = CodeReferenceResolver()
        for code in store.codeSections() {
            let references = resolver.resolveReferences(in: "Section 101.1. Chapter 10. Appendix A.", codeSectionID: code.id, database: store)
            for reference in references {
                switch reference.destination {
                case .chapter(let chapter): XCTAssertEqual(chapter.codeSectionID, code.id)
                case .section(let section):
                    XCTAssertEqual(store.sectionDetail(sectionID: section.id)?.codeSectionID, code.id)
                }
            }
        }
        XCTAssertTrue(resolver.resolveReferences(in: "Section 101.1. Chapter 10. Appendix A.", codeSectionID: Int64.max, database: store).isEmpty)
        XCTAssertNil(try store.chapter(chapterNumber: "10", codeSectionID: nil), "An ambiguous chapter must not pick an arbitrary code")
    }

    func testFuelGasTitle28LinkRendersAndResolvesAgainstBundled2022Content() async throws {
        let sourcePath = "2022-construction-codes/code-sections/fuel-gas-code/chapters/Chapter 1.html"
        let documentStore = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let resolvedRoute = await documentStore.debugValidatedRoute(
            forRelativeSourcePath: sourcePath
        )
        let route = try XCTUnwrap(resolvedRoute)
        let document = try await documentStore.loadDocument(for: route)
        let target = try XCTUnwrap(
            document.blocks
                .flatMap(\.runs)
                .first(where: { $0.linkTarget?.contains("JD_T28C001") == true })?
                .linkTarget
        )
        let url = try XCTUnwrap(NativeReaderLinkResolver.linkURL(for: target))
        let reference = try XCTUnwrap(NativeReaderLinkResolver.reference(for: url))

        let version = try XCTUnwrap(
            BundleDatabaseLocator().availableCodeVersions().first {
                UserContentSyncCodeVersion.server($0.codeVersion) ==
                    UserContentSyncCodeVersion.canonicalNYC2022
            }
        )
        let authoredStore = try AuthoredCodeStore(
            jsonURL: version.fileURL,
            codeID: version.authoredCodeID,
            jurisdictionID: version.jurisdictionID
        )
        let fuelGasCodeSectionID = try XCTUnwrap(
            authoredStore.codeSections().first { $0.name == "FUEL GAS CODE" }?.id
        )
        let destination = NativeReaderReferenceDestinationResolver.destination(
            for: reference,
            sourceCodeSectionID: fuelGasCodeSectionID,
            codeSections: authoredStore.codeSections(),
            chapters: { authoredStore.chapters(codeSectionID: $0) },
            sections: { authoredStore.sections(chapterID: $0.id) },
            sectionSummary: {
                try? authoredStore.sectionSummary(sectionNumber: $0, codeSectionID: $1)
            }
        )

        XCTAssertEqual(reference, NativeReaderReference(kind: .chapter, codePrefix: "T28", token: "1"))
        XCTAssertEqual(destination?.chapterNumber, "1")
        XCTAssertEqual(destination?.sectionNumber, "28-101.1")
        XCTAssertEqual(destination?.id, 8_779)
    }

    func testBuildingCodeTitle28ArticleLinksRenderAndResolveAgainstBundled2022Content() async throws {
        let sourcePath = "2022-construction-codes/code-sections/building-code/chapters/1.html"
        let documentStore = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let resolvedRoute = await documentStore.debugValidatedRoute(
            forRelativeSourcePath: sourcePath
        )
        let route = try XCTUnwrap(resolvedRoute)
        let document = try await documentStore.loadDocument(for: route)

        let version = try XCTUnwrap(
            BundleDatabaseLocator().availableCodeVersions().first {
                UserContentSyncCodeVersion.server($0.codeVersion) ==
                    UserContentSyncCodeVersion.canonicalNYC2022
            }
        )
        let authoredStore = try AuthoredCodeStore(
            jsonURL: version.fileURL,
            codeID: version.authoredCodeID,
            jurisdictionID: version.jurisdictionID
        )
        let buildingCodeSectionID = try XCTUnwrap(
            authoredStore.codeSections().first { $0.name == "BUILDING CODE" }?.id
        )
        let cases: [(fragment: String, linkedText: String, destinationNumber: String, destinationID: Int64)] = [
            ("JD_28-103", "Article 103 of Chapter 1 of Title 28", "28-103.1", 8_812),
            ("JD_28-105", "Article 105 of Chapter 1 of Title 28", "28-105.1", 8_979)
        ]

        for item in cases {
            let linkedRun = try XCTUnwrap(
                document.blocks
                    .flatMap(\.runs)
                    .first(where: { $0.linkTarget?.contains(item.fragment) == true })
            )
            let target = try XCTUnwrap(linkedRun.linkTarget)
            let url = try XCTUnwrap(NativeReaderLinkResolver.linkURL(for: target))
            let reference = try XCTUnwrap(NativeReaderLinkResolver.reference(for: url))
            let destination = NativeReaderReferenceDestinationResolver.destination(
                for: reference,
                sourceCodeSectionID: buildingCodeSectionID,
                codeSections: authoredStore.codeSections(),
                chapters: { authoredStore.chapters(codeSectionID: $0) },
                sections: { authoredStore.sections(chapterID: $0.id) },
                sectionSummary: {
                    try? authoredStore.sectionSummary(sectionNumber: $0, codeSectionID: $1)
                }
            )

            XCTAssertEqual(
                reference,
                NativeReaderReference(kind: .article, codePrefix: "T28", token: item.fragment.replacingOccurrences(of: "JD_", with: ""))
            )
            XCTAssertEqual(linkedRun.text, item.linkedText)
            XCTAssertEqual(destination?.sectionNumber, item.destinationNumber)
            XCTAssertEqual(destination?.id, item.destinationID)
        }
    }

    func testZoningSourceMenu() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let route = await store.debugValidatedRoute(forRelativeSourcePath: "2026-zoning-resolution/chapters/II-4.html")
        let document = try await store.loadDocument(for: XCTUnwrap(route))
        let rows = NativeReaderDisplayBlock.blocks(from: document.blocks)
        let targets = NativeReaderSectionNavigator.targets(in: document, displayBlocks: rows)
        XCTAssertFalse(rows.contains { $0.block.plainText == "Official NYC Planning source" })
        for section in ["24-02", "24-03", "24-04"] {
            let target = try XCTUnwrap(targets.first { $0.title.hasPrefix(section) })
            XCTAssertEqual(target.planningURL?.absoluteString, "https://zr.planning.nyc.gov/article-ii/chapter-4/" + section)
        }
    }

    func testPhaseSixSectionNavigatorTracksNearestPublishedHeading() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let sourcePath = "2026-existing-building-code/chapters/1.html"
        let resolvedRoute = await store.debugRoute(for: corpusRootURL.appendingPathComponent(sourcePath))
        let route = try XCTUnwrap(resolvedRoute)
        let document = try await store.loadDocument(for: route)
        let displayBlocks = NativeReaderDisplayBlock.blocks(from: document.blocks)
        let targets = NativeReaderSectionNavigator.targets(in: document, displayBlocks: displayBlocks)
        let lastDisplayBlock = try XCTUnwrap(displayBlocks.last)
        let target = try XCTUnwrap(
            NativeReaderSectionNavigator.target(
                forDisplayBlockID: lastDisplayBlock.id,
                in: document,
                targets: targets
            )
        )

        XCTAssertFalse(targets.isEmpty)
        XCTAssertEqual(targets.map(\.sourceOrder), targets.map(\.sourceOrder).sorted())
        XCTAssertLessThanOrEqual(target.sourceOrder, lastDisplayBlock.block.sourceOrder)
        XCTAssertTrue(targets.allSatisfy { !$0.menuLabel.isEmpty })
    }

    func testSectionPickerIndentsAdministrationHeadingsByTheirNumbering() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let url = corpusRootURL.appendingPathComponent("2022-construction-codes/code-sections/building-code/chapters/1.html")
        let resolvedRoute = await store.debugRoute(for: url)
        let route = try XCTUnwrap(resolvedRoute)
        let document = try await store.loadDocument(for: route)
        let targets = NativeReaderSectionNavigator.targets(in: document, displayBlocks: NativeReaderDisplayBlock.blocks(from: document.blocks))
        let examples = targets.prefix(7)

        XCTAssertEqual(examples.map(\.menuLabel), [
            "Chapter 1: Administration", "Section BC 101: General", "101.1 Title.", "101.2 Scope.",
            "101.3 Intent.", "101.4 Referenced codes.", "101.4.1 Electrical."
        ])
        XCTAssertEqual(examples.map(\.pickerDepth), [0, 1, 2, 2, 2, 2, 3])
    }

    func testPreparedDocumentImmediateLookupIsMemoryOnlyAndRouteSpecific() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let resolved = await store.debugRoute(for: corpusRootURL.appendingPathComponent("2026-existing-building-code/chapters/1.html"))
        let otherResolved = await store.debugRoute(for: corpusRootURL.appendingPathComponent("2022-construction-codes/code-sections/building-code/chapters/1.html"))
        let route = try XCTUnwrap(resolved)
        let other = try XCTUnwrap(otherResolved)
        XCTAssertNil(store.preparedDocumentIfCached(for: route))
        XCTAssertEqual(store.metrics().diskLoadCount, 0)
        let prepared = try await store.loadPreparedDocument(for: route)
        XCTAssertEqual(store.preparedDocumentIfCached(for: route), prepared)
        XCTAssertNil(store.preparedDocumentIfCached(for: other))
        XCTAssertEqual(store.metrics().diskLoadCount, 1)
        let opening = try XCTUnwrap(NativeReaderPreparedOpening(route: route, prepared: prepared))
        store.handleMemoryWarning()
        XCTAssertNil(store.preparedDocumentIfCached(for: route))
        XCTAssertEqual(opening.document(matching: route), prepared,
                       "Selected navigation retains validated content independently of cache eviction.")
        XCTAssertNil(opening.document(matching: other), "A retained opening must never seed another source route.")
    }

    func testPhaseEightPreparedDocumentCacheIsBoundedAndPurgedOnMemoryWarning() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        store.resetPreparedDocumentsForTesting()
        let sourcePath = "2026-existing-building-code/chapters/1.html"
        let resolvedRoute = await store.debugRoute(for: corpusRootURL.appendingPathComponent(sourcePath))
        let route = try XCTUnwrap(resolvedRoute)

        let first = try await store.loadPreparedDocument(for: route)
        let second = try await store.loadPreparedDocument(for: route)
        XCTAssertEqual(first, second)

        var metrics = store.metrics()
        XCTAssertEqual(metrics.requestCount, 2)
        XCTAssertEqual(metrics.cacheHitCount, 1)
        XCTAssertEqual(metrics.diskLoadCount, 1)
        XCTAssertEqual(metrics.cachedDocumentCount, 1)
        XCTAssertLessThanOrEqual(
            metrics.cachedMemoryCost,
            NativeReaderDocumentStore.preparedDocumentCostLimit
        )

        store.handleMemoryWarning()
        metrics = store.metrics()
        XCTAssertEqual(metrics.memoryWarningCount, 1)
        XCTAssertEqual(metrics.cachedDocumentCount, 0)
        XCTAssertEqual(metrics.cachedMemoryCost, 0)

        _ = try await store.loadPreparedDocument(for: route)
        metrics = store.metrics()
        XCTAssertEqual(metrics.diskLoadCount, 2)
        XCTAssertEqual(metrics.cachedDocumentCount, 1)
    }

    func testConcurrentChapterPreparationSharesOneDiskLoad() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let resolved = await store.debugValidatedRoute(
            forRelativeSourcePath: "2026-enacted-administrative-code/chapters/30000088.html")
        let route = try XCTUnwrap(resolved)
        let documents = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 {
                group.addTask { try await store.loadPreparedDocument(for: route).document.documentID }
            }
            var ids: [String] = []
            for try await id in group { ids.append(id) }
            return ids
        }
        XCTAssertEqual(documents.count, 8)
        XCTAssertEqual(Set(documents), [route.documentID])
        XCTAssertEqual(store.metrics().diskLoadCount, 1)
    }

    func testCancellingWarmupDoesNotCancelAnotherReaderPreparation() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let resolved = await store.debugValidatedRoute(
            forRelativeSourcePath: "2026-enacted-administrative-code/chapters/30000088.html")
        let route = try XCTUnwrap(resolved)
        let warmup = Task { try await store.loadPreparedDocument(for: route) }
        let reader = Task { try await store.loadPreparedDocument(for: route) }
        for _ in 0..<500 where store.metrics().requestCount < 2 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.metrics().requestCount, 2)
        warmup.cancel()
        do {
            _ = try await warmup.value
            XCTFail("Cancelled warmup must not publish a result")
        } catch { XCTAssertTrue(error is CancellationError) }
        let prepared = try await reader.value
        XCTAssertEqual(prepared.document.documentID, route.documentID)
        XCTAssertEqual(store.metrics().diskLoadCount, 1)
    }

    func testCancelledLastPreparationConsumerCanRetry() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let resolved = await store.debugValidatedRoute(
            forRelativeSourcePath: "2026-enacted-administrative-code/chapters/30000088.html")
        let route = try XCTUnwrap(resolved)
        let request = Task { try await store.loadPreparedDocument(for: route) }
        for _ in 0..<500 where store.metrics().requestCount == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.metrics().requestCount, 1)
        request.cancel()
        do {
            _ = try await request.value
            XCTFail("Cancelled request must not return content")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(store.metrics().cachedDocumentCount, 0)
        let retried = try await store.loadPreparedDocument(for: route)
        XCTAssertEqual(retried.document.documentID, route.documentID)
        XCTAssertEqual(store.metrics().diskLoadCount, 1)
    }

    func testMemoryWarningDuringPreparationDoesNotRefillCache() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let resolved = await store.debugValidatedRoute(
            forRelativeSourcePath: "2026-enacted-administrative-code/chapters/30000088.html")
        let route = try XCTUnwrap(resolved)
        let request = Task { try await store.loadPreparedDocument(for: route) }
        for _ in 0..<500 where store.metrics().requestCount == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.metrics().requestCount, 1)
        store.handleMemoryWarning()
        let prepared = try await request.value
        XCTAssertEqual(prepared.document.documentID, route.documentID)
        XCTAssertEqual(store.metrics().cachedDocumentCount, 0)
        XCTAssertEqual(store.metrics().cachedMemoryCost, 0)
    }

    func testEveryBundledChapterPreparesDisplayContentFromColdCache() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        let paths = await store.debugValidatedSourcePaths()
        XCTAssertEqual(paths.count, 574)
        var timings: [(path: String, milliseconds: Double)] = []
        for path in paths {
            store.resetPreparedDocumentsForTesting()
            let resolved = await store.debugValidatedRoute(forRelativeSourcePath: path)
            let route = try XCTUnwrap(resolved, path)
            let start = ProcessInfo.processInfo.systemUptime
            let prepared = try await store.loadPreparedDocument(for: route)
            timings.append((path, (ProcessInfo.processInfo.systemUptime - start) * 1_000))
            XCTAssertEqual(prepared.document.sourcePath, path)
            XCTAssertFalse(prepared.displayBlocks.isEmpty, path)
            XCTAssertEqual(store.metrics().diskLoadCount, 1, path)
            XCTAssertLessThanOrEqual(store.metrics().cachedMemoryCost,
                                     NativeReaderDocumentStore.preparedDocumentCostLimit, path)
        }
        let sorted = timings.sorted { $0.milliseconds < $1.milliseconds }
        // Diagnostic timings, not brittle device-speed assertions or UI latency claims.
        for fraction in [0.5, 0.9, 0.99] {
            let sample = sorted[min(Int(Double(sorted.count - 1) * fraction), sorted.count - 1)]
            print("COLD_PREPARE p\(Int(fraction * 100))=\(sample.milliseconds)ms")
        }
        for sample in sorted.suffix(5).reversed() {
            print("COLD_PREPARE slow=\(sample.milliseconds)ms path=\(sample.path)")
        }
    }

    func testPhaseEightPreparedDocumentCacheNeverExceedsCountOrMemoryLimits() async throws {
        let store = NativeReaderDocumentStore(corpusRootURL: corpusRootURL)
        store.resetPreparedDocumentsForTesting()

        for sourcePath in NativeReaderDocumentStore.debugPilotSourcePaths.sorted() {
            let sourceURL = corpusRootURL.appendingPathComponent(sourcePath)
            guard let route = await store.debugRoute(for: sourceURL) else { continue }
            _ = try await store.loadPreparedDocument(for: route)
            let metrics = store.metrics()
            XCTAssertLessThanOrEqual(
                metrics.cachedDocumentCount,
                NativeReaderDocumentStore.preparedDocumentCountLimit
            )
            XCTAssertLessThanOrEqual(
                metrics.cachedMemoryCost,
                NativeReaderDocumentStore.preparedDocumentCostLimit
            )
        }
    }

    func testResearchDisclosureGateIsVersioned() {
        XCTAssertTrue(ResearchDisclosureGate.requiresAcknowledgement(completedVersion: 0))
        XCTAssertFalse(
            ResearchDisclosureGate.requiresAcknowledgement(
                completedVersion: ResearchDisclosureGate.currentVersion
            )
        )
        let suiteName = "ResearchDisclosureGateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        ResearchDisclosureGate.acknowledge(accountID: "account-a", defaults: defaults)
        XCTAssertEqual(
            ResearchDisclosureGate.completedVersion(accountID: "account-a", defaults: defaults),
            ResearchDisclosureGate.currentVersion
        )
        XCTAssertEqual(
            ResearchDisclosureGate.completedVersion(accountID: "account-b", defaults: defaults),
            0,
            "Each signed-in account must receive its own first-use disclosure."
        )
    }

    func testResearchProjectContextDisclosureIncludesServerProjectInformation() throws {
        let conversation = try JSONDecoder().decode(
            ResearchConversation.self,
            from: Data(
                """
                {
                  "id":"conversation-a",
                  "title":"Parking review",
                  "createdAt":"2026-08-27T00:00:00Z",
                  "updatedAt":"2026-08-27T00:01:00Z",
                  "primaryProjectID":"project-a",
                  "projectContext":{
                    "projectID":"project-a",
                    "facts":["Additional Research Fact: Existing use remains in place."]
                  },
                  "projectInformation":{
                    "address":"1760 Jerome Avenue, Bronx, NY",
                    "description":"Proposed enlargement",
                    "facts":[
                      "Zoning Fact — Address: 1760 Jerome Avenue, Bronx, NY (user-confirmed; not independently verified)",
                      "Zoning Fact — Zoning Districts: R7-1 (NYC Planning sourced data; verify current official records)"
                    ],
                    "structuredFacts":[]
                  },
                  "projectContextReviewRequired":false,
                  "sourceStatus":"current",
                  "sources":[],
                  "messages":[]
                }
                """.utf8
            )
        )

        let disclosure = ResearchProjectContextDisclosure.resolve(
            projectID: conversation.primaryProjectID,
            projectInformation: conversation.projectInformation,
            additionalFacts: conversation.projectContext?.facts ?? []
        )

        XCTAssertTrue(disclosure.isAssigned)
        XCTAssertEqual(disclosure.title, "Project context included: 3 facts")
        XCTAssertEqual(disclosure.facts.count, 3)
        XCTAssertTrue(disclosure.facts.contains { $0.contains("1760 Jerome Avenue") })
        XCTAssertTrue(disclosure.facts.contains { $0.contains("R7-1") })
        XCTAssertTrue(disclosure.facts.contains { $0.contains("Existing use remains in place") })

        let localFallback = ResearchProjectContextDisclosure.resolve(
            projectID: "project-a",
            projectInformation: nil,
            additionalFacts: [],
            localAddress: "47 Cooper Street, Manhattan, NY",
            localDescription: "Interior renovation",
            localStructuredFacts: [
                ProjectStructuredFact(
                    id: "zoning-districts",
                    key: "zoning-districts",
                    label: "Zoning Districts",
                    value: "R7A",
                    status: "sourced",
                    source: "nyc-planning",
                    sourceText: "NYC Planning",
                    updatedAt: nil
                ),
                ProjectStructuredFact(
                    id: "floor-affected",
                    key: "floor-affected",
                    label: "Floor affected",
                    value: "3",
                    status: "confirmed",
                    source: "project",
                    sourceText: "",
                    updatedAt: nil
                )
            ]
        )
        XCTAssertEqual(localFallback.title, "Project context included: 3 facts")
        XCTAssertTrue(localFallback.facts.contains("Address: 47 Cooper Street, Manhattan, NY"))
        XCTAssertTrue(localFallback.facts.contains("Zoning Districts: R7A"))
        XCTAssertTrue(localFallback.facts.contains("Description: Interior renovation"))
        XCTAssertFalse(localFallback.facts.contains { $0.contains("Floor affected") })

        XCTAssertEqual(
            ResearchProjectContextDisclosure.resolve(
                projectID: nil,
                projectInformation: conversation.projectInformation,
                additionalFacts: ["This must not be included."]
            ).title,
            "Project facts: Unassigned — no Project facts will be included."
        )
    }

    func testResearchStructuredCopyPreservesTrustMetadataAndCitations() {
        var answer = ResearchAnswer(
            conclusion: "A cited conclusion.",
            explanation: "A bounded explanation.",
            authorityStatus: "supported_by_enacted_text",
            codeEdition: "2022 NYC Construction Codes",
            codeBasis: ResearchCodeBasis(
                disclosure: "Sources searched: 2022 NYC Construction Codes",
                limitation: "Zoning was not searched."
            ),
            sourceAsOf: "2026-08-26T00:00:00Z",
            evidenceLimitations: ["Project occupancy remains unverified."],
            citations: [
                ResearchCitation(
                    sectionID: "2675",
                    codePrefix: "BC",
                    sectionNumber: "101.1",
                    title: "Title",
                    relevance: "Governs the cited conclusion.",
                    codeEdition: "2022",
                    corpusLabel: "NYC Construction Codes",
                    applicabilityStatus: "current"
                )
            ],
            disclaimer: "AI-generated research assistance."
        )
        answer.missingFacts = ["Confirm occupancy classification."]

        let copied = answer.structuredCopyText(sourceStatus: "changed")

        XCTAssertEqual(answer.researchAuthorityLabel, "Supported by enacted text")
        XCTAssertTrue(copied.contains("Supported by enacted text"))
        XCTAssertTrue(copied.contains("Edition: 2022 NYC Construction Codes"))
        XCTAssertTrue(copied.contains("Source status: Changed — review before relying"))
        XCTAssertTrue(copied.contains("Zoning was not searched."))
        XCTAssertTrue(copied.contains("BC · 101.1 · Title"))
        XCTAssertTrue(copied.contains("Project occupancy remains unverified."))
        XCTAssertTrue(copied.contains("not an official interpretation"))
    }

    func testResearchFeedbackDecodesAdditivelyAndMapsNeutralStatus() throws {
        let response = try JSONDecoder().decode(
            ResearchFeedbackResponse.self,
            from: Data(
                """
                {"feedback":{"id":"feedback-1","status":"candidate","category":"citation_problem","userComment":"Wrong section","updatedAt":"2026-08-27T00:00:00Z"}}
                """.utf8
            )
        )
        XCTAssertEqual(response.feedback.category, "citation_problem")
        XCTAssertEqual(response.feedback.displayStatus, "Received")

        let olderMessage = try JSONDecoder().decode(
            ResearchMessage.self,
            from: Data(
                """
                {"id":"answer-1","role":"assistant","createdAt":"2026-08-27T00:00:00Z"}
                """.utf8
            )
        )
        XCTAssertNil(olderMessage.feedback)
    }

    func testResearchViewContainsPrivacyVisualAndCacheDeletionContracts() throws {
        XCTAssertTrue(ResearchTrustCopy.composerPrivacyDisclosure.contains("Only note text you attach is included."))
        XCTAssertTrue(ResearchTrustCopy.firstUseDisclosure.contains("Only note text you attach is included."))
        XCTAssertTrue(
            ResearchTrustCopy.visualEvidenceDisclosure.contains(
                "Selected official images are sent to OpenAI for analysis."
            )
        )
        XCTAssertEqual(ResearchTrustCopy.copyAnswerAction, "Copy answer")
        XCTAssertEqual(ResearchTrustCopy.reportProblemAction, "Report a problem")
        XCTAssertTrue(ResearchTrustCopy.nextStepGuidance.contains("your own conclusion in a Project Note"))
        XCTAssertTrue(ResearchTrustCopy.nextStepGuidance.contains("Build Reports on per codes Web"))

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ResearchConversationCacheLifecycle.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ProjectHubOfflineCache(directoryURL: directory)
        let accountID = "account-a"
        let conversationID = "conversation-a"
        let cachedConversation = ResearchQuestionAttempt(id: "answer-a", question: "Completed answer")
        let pendingAttempt = ResearchQuestionAttempt(id: "request-a", question: "Pending question")

        try ResearchConversationCacheLifecycle.store(
            cachedConversation,
            cache: cache,
            accountID: accountID,
            conversationID: conversationID
        )
        try cache.store(
            pendingAttempt,
            accountID: accountID,
            projectID: conversationID,
            scope: ResearchQuestionAttempt.cacheScope
        )
        XCTAssertNotNil(
            try ResearchConversationCacheLifecycle.load(
                ResearchQuestionAttempt.self,
                cache: cache,
                accountID: accountID,
                conversationID: conversationID
            ),
            "Caching a completed Research result must preserve it for offline access."
        )

        try ResearchConversationCacheLifecycle.removeDeletedConversation(
            cache: cache,
            accountID: accountID,
            conversationID: conversationID
        )
        XCTAssertNil(
            try ResearchConversationCacheLifecycle.load(
                ResearchQuestionAttempt.self,
                cache: cache,
                accountID: accountID,
                conversationID: conversationID
            ),
            "Deleting a Research conversation must remove its offline conversation cache."
        )
        XCTAssertNil(
            try cache.load(
                ResearchQuestionAttempt.self,
                accountID: accountID,
                projectID: conversationID,
                scope: ResearchQuestionAttempt.cacheScope
            ),
            "Deleting a Research conversation must remove its interrupted-request cache."
        )
    }

    func testHostedUnitTestsSkipNormalAppLifecycleSideEffects() {
        XCTAssertFalse(
            PermitextLifecyclePolicy.runsNormalDebugLifecycle(
                hasPhysicalStressConfiguration: false,
                hasPhase3ResearchConfiguration: false,
                environment: ["XCTestConfigurationFilePath": "/tmp/permitext.xctestconfiguration"]
            )
        )
        XCTAssertFalse(
            PermitextLifecyclePolicy.runsNormalDebugLifecycle(
                hasPhysicalStressConfiguration: true,
                hasPhase3ResearchConfiguration: false,
                environment: [:]
            )
        )
        XCTAssertTrue(
            PermitextLifecyclePolicy.runsNormalDebugLifecycle(
                hasPhysicalStressConfiguration: false,
                hasPhase3ResearchConfiguration: false,
                environment: [:]
            )
        )
    }
}

private extension String {
    func range(from start: String, to end: String) -> Range<String.Index>? {
        guard let lower = range(of: start)?.lowerBound,
              let upper = range(of: end, range: lower..<endIndex)?.lowerBound,
              lower < upper
        else { return nil }
        return lower..<upper
    }
}

extension EntitlementAndSyncContractTests {
    @MainActor
    func testNativePrivateIdentityRejectsAccountReentryAndConversationReentry() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func model(_ accountID: String, file: String) throws -> CodeLibraryViewModel {
            let defaults = isolatedEntitlementDefaults()
            let account = SignedInAccount(appUserID: accountID, authProvider: .guest,
                authProviderUserID: accountID, appleUserID: "", displayName: "Synthetic account", signedInAt: Date())
            return CodeLibraryViewModel(
                userContentRepository: try UserDataStore(databaseURL: directory.appendingPathComponent(file)),
                continuityStore: ContinuityStore(defaults: defaults), readerThemeStore: ReaderThemeStore(defaults: defaults),
                preferencesDefaults: defaults, entitlementService: LocalEntitlementService(defaults: defaults),
                accountBackendClient: PermitextBackendClient(transport: LocalPermitextBackendTransport()),
                loadsInitialContent: false, loadsPersistedAccount: false, initialSignedInAccount: account, ownsAccountSync: false)
        }
        let current = try model("synthetic-a", file: "current.sqlite")
        let accountA = try model("synthetic-a", file: "a.sqlite")
        let accountB = try model("synthetic-b", file: "b.sqlite")
        current.activeResearchConversationID = "conversation-a"
        let pendingRead = try XCTUnwrap(current.researchRequestIdentity)
        current.activeResearchConversationID = "conversation-b"
        XCTAssertNotEqual(current.researchRequestIdentity, pendingRead)
        current.activeResearchConversationID = "conversation-a"
        XCTAssertNotEqual(current.researchRequestIdentity, pendingRead, "Returning to the same conversation must not revive a stale result.")
        let pendingSession = current.privateRequestIdentity
        current.synchronizeIndependentReaderSession(from: accountB)
        XCTAssertNil(current.activeResearchConversationID)
        XCTAssertNotEqual(current.privateRequestIdentity, pendingSession)
        current.synchronizeIndependentReaderSession(from: accountA)
        XCTAssertNotEqual(current.privateRequestIdentity, pendingSession, "The same account in a new session must reject old callbacks.")
        XCTAssertEqual(current.privateRequestIdentity?.accountID, "synthetic-a")
    }

    func testNativePrivateCacheFallbackRejectsPermissionDeletionAndCancellation() {
        for status in [401, 403, 404, 410] {
            let error = PermitextBackendHTTPError.serverStatus(status, "Unavailable")
            XCTAssertFalse(NativePrivateCachePolicy.permitsOfflineFallback(after: error))
            XCTAssertTrue(NativePrivateCachePolicy.requiresInvalidation(after: error))
        }
        for status in [400, 409, 422, 429] {
            XCTAssertFalse(NativePrivateCachePolicy.permitsOfflineFallback(after: PermitextBackendHTTPError.serverStatus(status, "Rejected")))
        }
        XCTAssertFalse(NativePrivateCachePolicy.permitsOfflineFallback(after: CancellationError()))
        XCTAssertFalse(NativePrivateCachePolicy.permitsOfflineFallback(after: URLError(.cancelled)))
        XCTAssertFalse(NativePrivateCachePolicy.permitsOfflineFallback(after: URLError(.serverCertificateUntrusted)))
        XCTAssertTrue(NativePrivateCachePolicy.permitsOfflineFallback(after: URLError(.notConnectedToInternet)))
        XCTAssertTrue(NativePrivateCachePolicy.permitsOfflineFallback(after: URLError(.timedOut)))
        XCTAssertTrue(NativePrivateCachePolicy.permitsOfflineFallback(after: PermitextBackendHTTPError.serverStatus(503, "Unavailable")))
    }

    func testNativeCacheRevocationPreservesDraftAndAccountDeletionPreservesOtherAccounts() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ProjectHubOfflineCache(directoryURL: directory)
        for account in ["synthetic-a", "synthetic-b"] {
            for scope in ["native-notebook-draft:new-route", "native-notebook-card:card", "personal", "organization", "research-conversation", ResearchQuestionAttempt.cacheScope] {
                try cache.store(["owner": account], accountID: account, projectID: "project", scope: scope)
            }
        }
        try cache.removeProject(accountID: "synthetic-a", projectID: "project")
        XCTAssertNotNil(try cache.load([String: String].self, accountID: "synthetic-a", projectID: "project", scope: "native-notebook-draft:new-route"))
        XCTAssertNil(try cache.load([String: String].self, accountID: "synthetic-a", projectID: "project", scope: "personal"))
        try cache.removeAccount(accountID: "synthetic-a")
        XCTAssertNil(try cache.load([String: String].self, accountID: "synthetic-a", projectID: "project", scope: "native-notebook-draft:new-route"))
        XCTAssertNotNil(try cache.load([String: String].self, accountID: "synthetic-b", projectID: "project", scope: "native-notebook-draft:new-route"))
        XCTAssertNotNil(try cache.load([String: String].self, accountID: "synthetic-b", projectID: "project", scope: "personal"))
    }

    func testNativeLegacyCacheMigrationVerifiesFullOwnerKeyAndPreservesAnonymousDrafts() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let cache = ProjectHubOfflineCache(directoryURL: directory)
        func legacy(_ account: String, _ project: String, _ scope: String, value: [String: String]) throws -> URL {
            let digest = SHA256.hash(data: Data([account, project, scope].joined(separator: "\u{1f}").utf8)).map { String(format: "%02x", $0) }.joined()
            let file = directory.appendingPathComponent("\(digest).json")
            let envelope: [String: Any] = ["schemaVersion": 1, "cachedAt": "2026-09-04T00:00:00Z", "value": value]
            try JSONSerialization.data(withJSONObject: envelope).write(to: file)
            return file
        }
        let oldA = try legacy("synthetic-a", "project", "native-notebook-draft:card", value: ["cardID": "card", "title": "A draft"])
        let oldB = try legacy("synthetic-b", "project", "native-notebook-draft:card", value: ["cardID": "card", "title": "B draft"])
        let unidentified = try legacy("synthetic-a", "project", "native-notebook-draft:new:unknown-route", value: ["title": "Unattributable legacy draft"])
        try cache.removeAccount(accountID: "synthetic-a", knownProjectIDs: ["project"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldA.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldB.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unidentified.path), "No owner metadata exists for this legacy route; never guess and remove another account's work.")
        XCTAssertNotNil(cache.retainedLegacyDataNotice, "Deletion must disclose retained unattributed legacy bytes rather than claim all local data was cleared.")
        let restored = try cache.load([String: String].self, accountID: "synthetic-b", projectID: "project", scope: "native-notebook-draft:card")
        XCTAssertEqual(restored?.value["title"], "B draft")
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldB.path), "An exact-key read should migrate legacy data.")
        let migratedDrafts = try cache.entries([String: String].self, accountID: "synthetic-b", projectID: "project", scopePrefix: "native-notebook-draft:")
        XCTAssertEqual(migratedDrafts.first?.scope, "native-notebook-draft:card", "Ownership-proven legacy drafts remain discoverable without opening the old card first.")
    }

    func testNativeReaderEditionLabelDistinguishesHistoricalCanonicalAndLocalVersions() {
        XCTAssertEqual(NativeReaderEditionLabel.label(for: UserContentSyncCodeVersion.localNYC2014), "2014")
        XCTAssertEqual(NativeReaderEditionLabel.label(for: UserContentSyncCodeVersion.canonicalNYC2014), "2014")
        XCTAssertEqual(NativeReaderEditionLabel.label(for: UserContentSyncCodeVersion.localNYC2022), "2022")
        XCTAssertEqual(NativeReaderEditionLabel.label(for: UserContentSyncCodeVersion.canonicalNYC2022), "2022")
        XCTAssertEqual(NativeReaderEditionLabel.label(for: nil), "Edition unavailable")
        XCTAssertEqual(NativeReaderEditionLabel.label(for: "Future edition"), "Future edition")
    }
}

extension EntitlementAndSyncContractTests {
    @MainActor
    func testLatePrivateResponseAndErrorAreRejectedAfterSameAccountReentry() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for status in [200, 403] {
            let host = "native-private-\(UUID().uuidString.lowercased()).invalid"
            let barrier = DispatchSemaphore(value: 0)
            let recorder = ResearchRequestPathRecorder()
            defer { barrier.signal(); ScopedPermitextURLProtocol.removeHandler(for: host) }
            let response = ResearchConversationResponse(conversation: ResearchConversation(
                id: "old-conversation", title: "Synthetic private result", createdAt: "2026-09-04T00:00:00Z", updatedAt: "2026-09-04T00:00:00Z"))
            let responseData = status == 200 ? try JSONEncoder().encode(response) : Data(#"{"error":"Synthetic revoked response"}"#.utf8)
            ScopedPermitextURLProtocol.install({ request in
                recorder.record(request.url?.path ?? "")
                _ = barrier.wait(timeout: .now() + 10)
                return (status, responseData)
            }, for: host)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [ScopedPermitextURLProtocol.self]
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            let client = PermitextBackendClient(transport: PermitextBackendHTTPTransport(baseURL: URL(string: "https://\(host)/")!, session: session))
            func model(_ accountID: String, file: String) throws -> CodeLibraryViewModel {
                let defaults = isolatedEntitlementDefaults()
                let account = SignedInAccount(appUserID: accountID, authProvider: .guest,
                    authProviderUserID: accountID, appleUserID: "", displayName: "Synthetic", signedInAt: Date(), backendSessionToken: "synthetic-token")
                return CodeLibraryViewModel(
                    userContentRepository: try UserDataStore(databaseURL: directory.appendingPathComponent("\(status)-\(file)")),
                    continuityStore: ContinuityStore(defaults: defaults), readerThemeStore: ReaderThemeStore(defaults: defaults),
                    preferencesDefaults: defaults, entitlementService: LocalEntitlementService(defaults: defaults),
                    accountBackendClient: client, loadsInitialContent: false, loadsPersistedAccount: false,
                    initialSignedInAccount: account, ownsAccountSync: false)
            }
            let current = try model("synthetic-a", file: "current.sqlite")
            let accountB = try model("synthetic-b", file: "b.sqlite")
            let accountA = try model("synthetic-a", file: "a.sqlite")
            let pending = Task { try await current.researchConversation(id: "old-conversation") }
            for _ in 0..<200 where !recorder.contains("/research/conversations/get") {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(recorder.contains("/research/conversations/get"))
            current.synchronizeIndependentReaderSession(from: accountB)
            current.synchronizeIndependentReaderSession(from: accountA)
            current.activeResearchConversationID = "new-conversation"
            barrier.signal()
            do {
                _ = try await pending.value
                XCTFail("A response captured by the previous session must not be delivered to its caller.")
            } catch {
                XCTAssertTrue(error is CancellationError, "A stale failure must not become an error for the new session: \(error)")
            }
            XCTAssertEqual(current.activeResearchConversationID, "new-conversation")
        }
    }
}

extension EntitlementAndSyncContractTests {
    @MainActor
    func testAccountDeletionCompletionDoesNotClearAnotherAccount() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let host = "native-delete-\(UUID().uuidString.lowercased()).invalid"
        let barrier = DispatchSemaphore(value: 0)
        let recorder = ResearchRequestPathRecorder()
        defer { barrier.signal(); ScopedPermitextURLProtocol.removeHandler(for: host) }
        ScopedPermitextURLProtocol.install({ request in
            recorder.record(request.url?.path ?? "")
            _ = barrier.wait(timeout: .now() + 10)
            return (200, Data(#"{"deleted":true,"deletedPrivateAssetCount":0,"deletedAt":"2026-09-04T00:00:00Z"}"#.utf8))
        }, for: host)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScopedPermitextURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = PermitextBackendClient(transport: PermitextBackendHTTPTransport(baseURL: URL(string: "https://\(host)/")!, session: session))
        func model(_ id: String) throws -> CodeLibraryViewModel {
            let defaults = isolatedEntitlementDefaults()
            let account = SignedInAccount(appUserID: id, authProvider: .guest, authProviderUserID: id,
                appleUserID: "", displayName: "Synthetic", signedInAt: Date(), backendSessionToken: "synthetic-token")
            return CodeLibraryViewModel(userContentRepository: try UserDataStore(databaseURL: directory.appendingPathComponent("\(id).sqlite")),
                continuityStore: ContinuityStore(defaults: defaults), readerThemeStore: ReaderThemeStore(defaults: defaults),
                preferencesDefaults: defaults, entitlementService: LocalEntitlementService(defaults: defaults), accountBackendClient: client,
                loadsInitialContent: false, loadsPersistedAccount: false, initialSignedInAccount: account, ownsAccountSync: false,
                privateCacheDirectoryURL: directory.appendingPathComponent("cache"))
        }
        let current = try model("synthetic-a")
        let other = try model("synthetic-b")
        let cache = ProjectHubOfflineCache(directoryURL: directory.appendingPathComponent("cache"))
        try cache.store("keep B", accountID: "synthetic-b", projectID: "project", scope: "personal")
        let pending = Task { await current.deleteAccount() }
        for _ in 0..<200 where !recorder.contains("/account/delete") { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(recorder.contains("/account/delete"))
        current.synchronizeIndependentReaderSession(from: other)
        current.activeResearchConversationID = "account-b-conversation"
        barrier.signal()
        let result = await pending.value
        XCTAssertEqual(result?.response.deleted, true)
        XCTAssertEqual(current.signedInAccount?.appUserID, "synthetic-b")
        XCTAssertEqual(current.activeResearchConversationID, "account-b-conversation")
        XCTAssertEqual(try cache.load(String.self, accountID: "synthetic-b", projectID: "project", scope: "personal")?.value, "keep B")
        XCTAssertThrowsError(try cache.store("late A", accountID: "synthetic-a", projectID: "project", scope: "personal"))
    }

    func testNativeResearchPermissionLossPreservesUnsentQuestionUntilDeletion() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ProjectHubOfflineCache(directoryURL: directory)
        let attempt = ResearchQuestionAttempt(id: "synthetic-request", question: "Unsent synthetic question")
        try cache.store(attempt, accountID: "synthetic-a", projectID: "conversation", scope: ResearchQuestionAttempt.cacheScope)
        try ResearchConversationCacheLifecycle.store(["id": "conversation"], cache: cache, accountID: "synthetic-a", conversationID: "conversation")
        try ResearchConversationCacheLifecycle.invalidateServerCopy(cache: cache, accountID: "synthetic-a", conversationID: "conversation", error: PermitextBackendHTTPError.serverStatus(403, "Revoked"))
        XCTAssertNil(try ResearchConversationCacheLifecycle.load([String: String].self, cache: cache, accountID: "synthetic-a", conversationID: "conversation"))
        XCTAssertEqual(try cache.load(ResearchQuestionAttempt.self, accountID: "synthetic-a", projectID: "conversation", scope: ResearchQuestionAttempt.cacheScope)?.value.id, attempt.id)
        try ResearchConversationCacheLifecycle.invalidateServerCopy(cache: cache, accountID: "synthetic-a", conversationID: "conversation", error: PermitextBackendHTTPError.serverStatus(404, "Deleted"))
        XCTAssertNil(try cache.load(ResearchQuestionAttempt.self, accountID: "synthetic-a", projectID: "conversation", scope: ResearchQuestionAttempt.cacheScope))
    }
}

extension EntitlementAndSyncContractTests {
    func testNativeNotebookPendingCreateRetainsExactReceiptAcrossNewerDraftAndRelaunch() throws {
        let original = NativeNotebookEditableContent(title: "Original draft", document: .empty, evidenceLinks: [])
        let attempt = NativeNotebookSaveAttempt(clientMutationID: "11111111-1111-4111-8111-111111111111", cardID: nil, expectedVersion: 0, content: original)
        let draft = NativeNotebookDraft(cardID: nil, version: 0, title: "Newer unsynchronized edit", document: .empty,
            evidenceLinks: [], editedAt: Date(), clientMutationID: "22222222-2222-4222-8222-222222222222", pendingSave: attempt)
        let restored = try JSONDecoder().decode(NativeNotebookDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(restored.pendingSave, attempt)
        XCTAssertNil(restored.pendingSave?.cardID)
        XCTAssertEqual(restored.pendingSave?.expectedVersion, 0)
        XCTAssertNotEqual(restored.clientMutationID, restored.pendingSave?.clientMutationID)
        XCTAssertNotEqual(restored.title, restored.pendingSave?.content.title)
        XCTAssertEqual(restored.version, 0, "Reopening must not silently adopt a later server base version.")
    }

    func testNativeNotebookAcknowledgedDraftIsNotMistakenForAnUnsavedConflict() {
        let content = NativeNotebookEditableContent(title: "Saved Note", document: .empty, evidenceLinks: [])
        var draft = NativeNotebookDraft(cardID: "card", version: 1, title: content.title, document: content.document,
            evidenceLinks: [], baseContent: content)
        XCTAssertFalse(draft.hasUnsynchronizedChanges, "An unchanged acknowledged cache must load the current server version without a false conflict.")
        draft.title = "Unsaved edit"
        XCTAssertTrue(draft.hasUnsynchronizedChanges)
        draft.title = content.title
        draft.pendingSave = NativeNotebookSaveAttempt(clientMutationID: "pending", cardID: "card", expectedVersion: 1, content: content)
        XCTAssertTrue(draft.hasUnsynchronizedChanges, "An unacknowledged receipt always needs reconciliation.")
    }

    func testNativeNotebookNewDraftRemainsDiscoverableWithinItsAccountAndProject() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ProjectHubOfflineCache(directoryURL: directory)
        let draft = NativeNotebookDraft(cardID: nil, version: 0, title: "Unsent new Note", document: .empty, evidenceLinks: [], clientMutationID: "synthetic-revision")
        try cache.store(draft, accountID: "synthetic-a", projectID: "project-a", scope: "native-notebook-draft:new:synthetic-route")
        let entries = try cache.entries(NativeNotebookDraft.self, accountID: "synthetic-a", projectID: "project-a", scopePrefix: "native-notebook-draft:")
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.scope, "native-notebook-draft:new:synthetic-route")
        XCTAssertEqual(entries.first?.value, draft)
        XCTAssertTrue(try cache.entries(NativeNotebookDraft.self, accountID: "synthetic-b", projectID: "project-a", scopePrefix: "native-notebook-draft:").isEmpty)
        XCTAssertTrue(try cache.entries(NativeNotebookDraft.self, accountID: "synthetic-a", projectID: "project-b", scopePrefix: "native-notebook-draft:").isEmpty)
    }

    func testNotebookSaveEncodesStableClientMutationAndOriginalVersion() throws {
        let request = NotebookCardSaveRequest(auth: BackendAuthContext(accountUserID: "synthetic-a", bearerToken: nil), projectID: "project",
            cardID: nil, expectedVersion: 0, cardType: "finding", title: "Draft", document: .empty,
            clientMutationID: "11111111-1111-4111-8111-111111111111")
        let first = try JSONEncoder().encode(request)
        let replay = try JSONEncoder().encode(JSONDecoder().decode(NotebookCardSaveRequest.self, from: first))
        let firstBody = try XCTUnwrap(JSONSerialization.jsonObject(with: first) as? NSDictionary)
        let replayBody = try XCTUnwrap(JSONSerialization.jsonObject(with: replay) as? NSDictionary)
        XCTAssertEqual(firstBody, replayBody)
        XCTAssertNil(firstBody["cardID"])
        XCTAssertEqual(firstBody["expectedVersion"] as? Int, 0)
        XCTAssertEqual(firstBody["clientMutationID"] as? String, request.clientMutationID)
    }
}

extension EntitlementAndSyncContractTests {
    func testNativeDeletedAccountTombstoneRejectsLateCacheWriters() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ProjectHubOfflineCache(directoryURL: directory)
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                group.addTask { try? cache.store(["revision": index], accountID: "deleted-synthetic-a", projectID: "project", scope: "native-notebook-draft:route") }
            }
            group.addTask { try? cache.removeAccount(accountID: "deleted-synthetic-a") }
        }
        XCTAssertNil(try cache.load([String: Int].self, accountID: "deleted-synthetic-a", projectID: "project", scope: "native-notebook-draft:route"))
        XCTAssertThrowsError(try cache.store(["revision": 21], accountID: "deleted-synthetic-a", projectID: "project", scope: "native-notebook-draft:route"))
        let reopenedCache = ProjectHubOfflineCache(directoryURL: directory)
        XCTAssertThrowsError(try reopenedCache.store(["revision": 22], accountID: "deleted-synthetic-a", projectID: "project", scope: "personal"))
        try reopenedCache.store(["revision": 1], accountID: "synthetic-b", projectID: "project", scope: "personal")
        XCTAssertNotNil(try reopenedCache.load([String: Int].self, accountID: "synthetic-b", projectID: "project", scope: "personal"))
    }
}

@MainActor
final class TabBarReselectNavigationTests: XCTestCase {
    private final class NavigationDelegate: NSObject, UITabBarControllerDelegate {}

    func testProjectIconUsesProjectColorBeforeAppearanceCompletes() {
        let tabs = UITabBarController()
        let listener = TabBarReselectListener.ListenerViewController()
        let coordinator = TabBarReselectListener.Coordinator(selectedIconColor: .systemTeal) {}
        listener.coordinator = coordinator
        tabs.viewControllers = [listener]
        tabs.tabBar.standardAppearance = UITabBarAppearance()
        tabs.tabBar.scrollEdgeAppearance = UITabBarAppearance()
        listener.viewWillAppear(false)
        XCTAssertEqual(tabs.tabBar.standardAppearance.stackedLayoutAppearance.selected.iconColor, .systemTeal)
        tabs.tabBar.scrollEdgeAppearance = UITabBarAppearance()
        listener.viewIsAppearing(false)
        XCTAssertEqual(tabs.tabBar.scrollEdgeAppearance?.stackedLayoutAppearance.selected.iconColor, .systemTeal)
        coordinator.detach()
    }

    func testSearchObserverDoesNotReplaceNavigationDelegateAcrossUpdatesAndDismissal() {
        let tabs = UITabBarController()
        let navigationDelegate = NavigationDelegate()
        tabs.delegate = navigationDelegate
        let reader = UIViewController()
        let saved = UIViewController()
        let search = UIViewController()
        let research = UIViewController()
        tabs.viewControllers = [reader, saved, search, research]
        let listener = UIViewController()
        search.addChild(listener)
        let observer = TabBarReselectListener.Coordinator(onReselect: {})
        let originalGestureCount = tabs.tabBar.gestureRecognizers?.count ?? 0
        for selected in [saved, research, search, saved, research] {
            tabs.selectedViewController = selected
            observer.attach(to: tabs, listener: listener)
            XCTAssertTrue(tabs.delegate === navigationDelegate)
            XCTAssertTrue(tabs.selectedViewController === selected)
        }
        XCTAssertEqual(tabs.tabBar.gestureRecognizers?.count, originalGestureCount + 1)
        observer.detach()
        XCTAssertTrue(tabs.delegate === navigationDelegate)
        XCTAssertTrue(tabs.selectedViewController === research)
        XCTAssertEqual(tabs.tabBar.gestureRecognizers?.count ?? 0, originalGestureCount)
    }

    func testOnlyRepeatedSearchSelectionNotifiesAndDoesNotNavigate() {
        let tabs = UITabBarController()
        let search = UIViewController()
        let reader = UIViewController()
        let research = UIViewController()
        tabs.viewControllers = [reader, search, research]
        let listener = UIViewController()
        search.addChild(listener)
        var reselections = 0
        let observer = TabBarReselectListener.Coordinator { reselections += 1 }
        observer.attach(to: tabs, listener: listener)
        tabs.selectedViewController = search
        observer.notifyReselection(in: tabs, previouslySelected: reader)
        XCTAssertEqual(reselections, 0)
        observer.notifyReselection(in: tabs, previouslySelected: search)
        XCTAssertEqual(reselections, 1)
        tabs.selectedViewController = research
        observer.notifyReselection(in: tabs, previouslySelected: search)
        observer.notifyReselection(in: tabs, previouslySelected: research)
        XCTAssertEqual(reselections, 1)
        XCTAssertTrue(tabs.selectedViewController === research)
        observer.detach()
        tabs.selectedViewController = search
        observer.notifyReselection(in: tabs, previouslySelected: search)
        XCTAssertEqual(reselections, 1)
    }
}

final class ReaderDefinitionContractTests: XCTestCase {
    @MainActor
    func testMatcherReuseRespectsSectionScopes() {
        func matcher(_ section: String?, bundle: String = "2022-construction-codes", code: Int64 = 1,
                     chapter: String = "4", chapterID: Int64? = nil) -> ReaderDefinitionMatcher {
            ReaderDefinitionStore.shared.matcher(for: ReaderDefinitionContext(
                versionFileName: "/new-york-city/\(bundle)/bundle.json", codeSectionID: code,
                chapterNumber: chapter, chapterID: chapterID, sectionNumber: section))
        }

        let ordinary = matcher("402.1")
        XCTAssertTrue(ordinary === matcher("409.5"))
        let scoped = matcher("410.1")
        XCTAssertTrue(scoped === matcher("410.4.1"))
        XCTAssertTrue(ordinary.entries.contains { $0.term == "PLATFORM" })
        XCTAssertFalse(scoped.entries.contains { $0.term == "PLATFORM" })
        XCTAssertTrue(scoped.entries.contains { $0.term == "PLATFORM (SPECIAL USE)" })
        XCTAssertFalse(matcher(nil).entries.contains { $0.term == "PLATFORM" })

        let code1968 = "2026-enacted-administrative-code"
        let phrase = NSAttributedString(string: "same grade of oil")
        let offset = ("same " as NSString).length
        XCTAssertNotNil(matcher("27-829", bundle: code1968, code: 4, chapter: "14")
            .decorating(phrase).attribute(.link, at: offset, effectiveRange: nil))
        XCTAssertNil(matcher("27-830.1", bundle: code1968, code: 4, chapter: "14")
            .decorating(phrase).attribute(.link, at: offset, effectiveRange: nil))

        let exact = matcher("26-2403", bundle: code1968, code: 3, chapter: "24", chapterID: 30_000_042)
        let child = matcher("26-2403.1", bundle: code1968, code: 3, chapter: "24", chapterID: 30_000_042)
        XCTAssertTrue(exact.entries.contains { $0.term == "Buyout agreement" })
        XCTAssertFalse(child.entries.contains { $0.term == "Buyout agreement" })
    }

    private func registry() throws -> ReaderDefinitionRegistry {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "reader-definition-registry", withExtension: "json", subdirectory: "CodeContent"))
        return try JSONDecoder().decode(ReaderDefinitionRegistry.self, from: Data(contentsOf: url))
    }

    func testDefinitionItalicRequirementChecksEveryAuthoredRunAndKeepsLegacyEntries() throws {
        var entry = ReaderDefinitionEntry(id: "italic", term: "floor area ratio", aliases: [], text: "Fixture", resolution: "direct", applicability: "definition-chapter", source: .init(file: "fixture", anchor: "fixture", sectionNumber: "12-10", chapter: "I-2", code: "ZONING RESOLUTION", bundle: "2026-zoning-resolution"))
        let legacy = try JSONDecoder().decode(ReaderDefinitionEntry.self, from: JSONEncoder().encode(entry))
        XCTAssertNil(legacy.requiresItalic)
        XCTAssertNotNil(ReaderDefinitionMatcher(entries: [legacy]).decorating(NSAttributedString(string: entry.term)).attribute(.link, at: 0, effectiveRange: nil))
        entry.requiresItalic = true
        let matcher = ReaderDefinitionMatcher(entries: [entry])
        let plain = NSMutableAttributedString(string: entry.term, attributes: [.font: UIFont.systemFont(ofSize: 17)])
        XCTAssertNil(matcher.decorating(plain).attribute(.link, at: 0, effectiveRange: nil))
        plain.addAttribute(.font, value: UIFont.italicSystemFont(ofSize: 17), range: NSRange(location: 0, length: 5))
        XCTAssertNil(matcher.decorating(plain).attribute(.link, at: 0, effectiveRange: nil))
        let full = NSMutableAttributedString(string: "floor \narea ratio", attributes: [.font: UIFont.italicSystemFont(ofSize: 17)])
        full.addAttribute(.font, value: UIFont.systemFont(ofSize: 17), range: NSRange(location: 5, length: 2))
        let boldItalic = try XCTUnwrap(UIFont.boldSystemFont(ofSize: 17).fontDescriptor.withSymbolicTraits([.traitBold, .traitItalic]))
        full.addAttribute(.font, value: UIFont(descriptor: boldItalic, size: 17), range: NSRange(location: 7, length: 4))
        XCTAssertNotNil(matcher.decorating(full).attribute(.link, at: 0, effectiveRange: nil))
        let reference = try XCTUnwrap(URL(string: "https://example.com/source"))
        full.addAttribute(.link, value: reference, range: NSRange(location: 7, length: 4))
        let retained = matcher.decorating(full)
        XCTAssertNil(retained.attribute(.link, at: 0, effectiveRange: nil))
        XCTAssertEqual(retained.attribute(.link, at: 7, effectiveRange: nil) as? URL, reference)
    }

    func testBundledZoningFloorAreaRatioPreservesAuthoredItalics() async throws {
        let registry = try registry()
        let version = "CodeContent/authored/new-york-city/2026-zoning-resolution/bundle.json"
        let context = ReaderDefinitionContext(versionFileName: version, codeSectionID: 1, chapterNumber: "II-3")
        let entry = try XCTUnwrap(registry.entries(for: context).first { $0.id == "156c661c58f40dac9e05" })
        XCTAssertEqual(entry.requiresItalic, true)
        XCTAssertEqual(entry.applicableChapters, ["II-3"])
        XCTAssertEqual(entry.source.sectionNumber, "12-10")
        for chapter in ["I-2", "II-2", "III-3"] {
            XCTAssertFalse(registry.entries(for: ReaderDefinitionContext(versionFileName: version, codeSectionID: 1, chapterNumber: chapter)).contains { $0.id == entry.id })
        }
        let matcher = ReaderDefinitionMatcher(entries: [entry])
        let root = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("CodeContent/authored/new-york-city")
        let store = NativeReaderDocumentStore(corpusRootURL: root)
        let resolved = await store.debugValidatedRoute(forRelativeSourcePath: "2026-zoning-resolution/chapters/II-3.html")
        let document = try await store.loadDocument(for: XCTUnwrap(resolved))
        let expression = try NSRegularExpression(pattern: "\\bfloor\\s+area\\s+ratio\\b", options: .caseInsensitive)
        var italicMatches = 0
        var plainMatches = 0
        for block in document.blocks {
            let attributed = NativeReaderAttributedTextBuilder.attributedText(runs: block.runs, fallbackText: block.plainText, theme: .default, role: .body, accentColor: .systemBlue)
            let decorated = matcher.decorating(attributed)
            XCTAssertEqual(decorated.string, attributed.string)
            for match in expression.matches(in: attributed.string, range: NSRange(location: 0, length: attributed.length)) {
                var allItalic = true
                attributed.enumerateAttribute(.font, in: match.range) { value, range, _ in
                    if !(attributed.string as NSString).substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        allItalic = allItalic && (value as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitItalic) == true
                    }
                }
                if allItalic { italicMatches += 1 } else { plainMatches += 1 }
                let originalLink = attributed.attribute(.link, at: match.range.location, effectiveRange: nil) as? URL
                let resultingLink = decorated.attribute(.link, at: match.range.location, effectiveRange: nil) as? URL
                if let originalLink {
                    XCTAssertEqual(resultingLink, originalLink)
                } else {
                    XCTAssertEqual(resultingLink?.scheme == "permitext-definition", allItalic)
                }
            }
        }
        XCTAssertGreaterThan(italicMatches, 0)
        XCTAssertGreaterThan(plainMatches, 0)
        XCTAssertFalse(ReaderTheme.default.bodyFont.fontDescriptor.symbolicTraits.contains(.traitItalic))
    }

    func testBundledZoningReviewedII3TermsKeepCompleteSourcesAndItalicBoundaries() throws {
        let registry = try registry()
        let version = "CodeContent/authored/new-york-city/2026-zoning-resolution/bundle.json"
        let context = ReaderDefinitionContext(versionFileName: version, codeSectionID: 1, chapterNumber: "II-3")
        let entries = registry.entries(for: context)
        // Frozen from the source-reviewed registry before enabling these meanings.
        // Full-body hashes catch omitted qualifications, lists, and paragraph tails.
        let expected: [(term: String, id: String, bodySHA256: String)] = [
            ("base plane", "738c21b6fac32325004c", "83a2f9618074b3cc19068b805c12f836d5d261d8e6b398cb6ce7c2c2819140a3"),
            ("building", "0977c768bf42794dca00", "cfbfa9387cbe5c1bb5762e188416bc688c70a871b46ca9ecf60a89f493be8c65"),
            ("building or other structure", "8ce4b46a5efb5efcc5f5", "32cded88407dbf8b10a249e3e92cb1e3bd2f58fed95300a4123f5c760443f44e"),
            ("curb level", "7fa66d202656112274b7", "a844cecd0acd1cc0320645e650a694c5a5bccfee02ae7f5df111dea50701e27e"),
            ("dwelling unit", "5a5f421800019d92bea9", "3ba8587725f79bc67b4253a6c98648584a962f4649f05ebe96a33404159e6c5d"),
            ("floor area ratio", "156c661c58f40dac9e05", "002f900d242cecacf721b0e916e6bd3c4a9c38d1516fece97e7f4ff0e22e77e6"),
            ("lot area", "f2ea9c8bb59e935a833a", "5fab2d25c946c18cc9a1a80dea090b61ffc3624f140797b7f78f09ccfdcad81f"),
            ("lot coverage", "8b8cdf7a17e906a07c09", "ddfa9eeffbe7a128b2b11b7ac1ac64f9d514d0aef61c23a3ab38279aa90d70ee"),
            ("lot width", "e6db9ca18c3d75244416", "6ea4919edf46dda0adea48a4751a779a1b82c1c50ddf6cec6b0935d65ef7325d"),
            ("story", "4bac6f74b552a521ab80", "55a3b079506cc65097bdb699a46f7b5874e0f2298957607c5ffdd858f36fddd6"),
            ("street line", "4e57f532d3db381b4d70", "6d91932a9c090333cd8c7366d632de23a05f59090dc0face07b16fa46ea90c76"),
            ("street wall", "391e2e1cab0a6c109994", "d04f2c9ed643c08074ae2ffd761ae4b5e2e11d9e0cc1b919983db98a2d11982d"),
            ("yard", "3f95782d4da51c921cd5", "a3ced58b4097d3c01ff11e42c318da6da4e575dbb5a24f15b5eae759ec5f363f")
        ]
        XCTAssertEqual(Set(entries.map(\.id)), Set(expected.map(\.id)))
        let explicitPlurals = [
            "floor area ratio": "floor area ratios", "building": "buildings",
            "building or other structure": "buildings or other structures",
            "street wall": "street walls", "street line": "street lines",
            "story": "stories", "yard": "yards", "base plane": "base planes",
            "lot coverage": "lot coverages",
            "dwelling unit": "dwelling units"
        ]
        let matcher = ReaderDefinitionMatcher(entries: entries)
        for record in expected {
            let entry = try XCTUnwrap(entries.first { $0.id == record.id }, record.term)
            XCTAssertEqual(entry.term, record.term)
            XCTAssertEqual(entry.aliases, explicitPlurals[record.term].map { [$0] } ?? [], record.term)
            XCTAssertEqual(SHA256.hash(data: Data(entry.text.utf8)).map { String(format: "%02x", $0) }.joined(), record.bodySHA256)
            XCTAssertEqual(entry.requiresItalic, true)
            XCTAssertEqual(entry.applicableChapters, ["II-3"])
            XCTAssertEqual(entry.source.file, "2026-zoning-resolution/chapters/I-2.html")
            XCTAssertEqual(entry.source.anchor, "term-" + record.term)
            XCTAssertEqual(entry.source.sectionNumber, "12-10")
            XCTAssertEqual(entry.source.chapter, "I-2")
            XCTAssertEqual(entry.source.bundle, "2026-zoning-resolution")
            XCTAssertEqual(entry.source.code, "ZONING RESOLUTION")
            for phrase in [entry.term] + entry.aliases {
                let italic = NSAttributedString(string: phrase, attributes: [.font: UIFont.italicSystemFont(ofSize: 17)])
                let decorated = matcher.decorating(italic)
                let url = try XCTUnwrap(decorated.attribute(.link, at: 0, effectiveRange: nil) as? URL, phrase)
                XCTAssertEqual(matcher.definitions(for: url).map(\.id), [entry.id], phrase)
                XCTAssertEqual(decorated.string, phrase)
                let plain = NSAttributedString(string: phrase, attributes: [.font: UIFont.systemFont(ofSize: 17)])
                XCTAssertNil(matcher.decorating(plain).attribute(.link, at: 0, effectiveRange: nil), phrase)
            }
        }
        for chapter in ["I-2", "II-2", "II-4", "III-3"] {
            XCTAssertTrue(registry.entries(for: ReaderDefinitionContext(versionFileName: version, codeSectionID: 1, chapterNumber: chapter)).isEmpty, chapter)
        }
        let phrase = "building or other structure"
        let attributed = NSAttributedString(string: phrase, attributes: [.font: UIFont.italicSystemFont(ofSize: 17)])
        let decorated = matcher.decorating(attributed)
        var range = NSRange(location: 0, length: 0)
        let url = try XCTUnwrap(decorated.attribute(.link, at: 0, effectiveRange: &range) as? URL)
        XCTAssertEqual(range, NSRange(location: 0, length: (phrase as NSString).length))
        XCTAssertEqual(matcher.definitions(for: url).map(\.term), [phrase])
    }

    func testHousingPersonAndMultipleDwellingContextExclusions() throws {
        let registry = try registry()
        let version = "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json"
        func entries(_ term: String, _ section: String?, _ chapter: String) -> [ReaderDefinitionEntry] {
            registry.entries(for: ReaderDefinitionContext(versionFileName: version, codeSectionID: 5, chapterNumber: chapter, sectionNumber: section)).filter { $0.term == term }
        }
        XCTAssertEqual(entries("Person", "27-2074", "3").count, 1)
        for (section, chapter) in [("27-2073", "3"), ("27-2081", "3"), ("27-2005", "1"), ("27-2041", "2")] {
            XCTAssertTrue(entries("Person", section, chapter).isEmpty)
        }
        XCTAssertTrue(entries("Person", nil, "5").isEmpty)
        let person = try XCTUnwrap(entries("Person", "27-2074", "3").first)
        XCTAssertEqual(person.source.sectionNumber, "27-2004")
        XCTAssertTrue(person.text.contains("any adult or child over the age of four years"))
        XCTAssertTrue(person.text.contains("subchapters four and five"))
        for (term, section, chapter, phrase) in [
            ("Person", "27-2114", "5", "injury to person or property"),
            ("Person", "27-2115", "5", "in person or electronically"),
            ("Person", "27-2098", "4", "natural person"),
            ("Person", "27-2098", "4", "For the purposes of this subdivision, any person owning a share"),
            ("Multiple dwelling", "27-2074", "3", "nonresidential space within the multiple dwelling"),
            ("Multiple dwelling", "27-2056.22", "2", "title to such multiple dwelling"),
            ("Multiple dwelling", "27-2056.23", "2", "The address of the multiple dwelling"),
            ("Multiple dwelling", "27-2056.24", "2", "each such dwelling unit in such multiple dwelling")
        ] {
            let selected = entries(term, section, chapter)
            XCTAssertFalse(selected.isEmpty)
            let matcher = ReaderDefinitionMatcher(entries: selected, sectionNumber: section)
            let text = phrase + "; " + phrase + "; " + term
            let decorated = matcher.decorating(NSAttributedString(string: text))
            let expression = try NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: term), options: .caseInsensitive)
            let occurrences = expression.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
            XCTAssertEqual(occurrences.count, 3)
            for occurrence in occurrences.dropLast() { XCTAssertNil(decorated.attribute(.link, at: occurrence.range.location, effectiveRange: nil), phrase) }
            XCTAssertNotNil(decorated.attribute(.link, at: try XCTUnwrap(occurrences.last).range.location, effectiveRange: nil), phrase)
        }
        let multiple = entries("Multiple dwelling", "27-2074", "3")
        let rules = try XCTUnwrap(multiple.first?.excludedOccurrences)
        for phrase in ["multiple dwelling law", "class A multiple dwelling"] {
            let rule = try XCTUnwrap(rules.first { $0.phrases.contains { $0.text.lowercased() == phrase.lowercased() } }, phrase)
            let matcher = ReaderDefinitionMatcher(entries: multiple, sectionNumber: rule.section)
            let text = phrase + "; multiple dwelling"
            let decorated = matcher.decorating(NSAttributedString(string: text))
            XCTAssertNil(decorated.attribute(.link, at: (text as NSString).range(of: "multiple dwelling", options: .caseInsensitive).location, effectiveRange: nil))
            XCTAssertNotNil(decorated.attribute(.link, at: (text as NSString).range(of: "multiple dwelling", options: .backwards).location, effectiveRange: nil))
        }
    }

    func testHousingLivingRoomDeclarationKeepsOtherActualSectionUsesLinked() async throws {
        let registry = try registry()
        let version = "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json"
        let context = ReaderDefinitionContext(versionFileName: version, codeSectionID: 5, chapterNumber: "3", sectionNumber: "27-2058")
        let entries = registry.entries(for: context)
        let livingRoom = try XCTUnwrap(entries.first { $0.term == "Living room" })
        let matcher = ReaderDefinitionMatcher(entries: entries, sectionNumber: "27-2058")
        let root = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("CodeContent/authored/new-york-city")
        let store = NativeReaderDocumentStore(corpusRootURL: root)
        let resolved = await store.debugValidatedRoute(forRelativeSourcePath: "2026-enacted-administrative-code/chapters/30000079.html")
        let document = try await store.loadDocument(for: XCTUnwrap(resolved))
        let heading = try XCTUnwrap(document.blocks.first { $0.kind == .heading && $0.plainText.hasPrefix("27-2058 ") })
        let blocks = document.blocks.filter { $0.sectionID == heading.sectionID && $0.kind != .heading }
        let declaration = try XCTUnwrap(blocks.first { $0.plainText.contains("A living room does not include a kitchen under this paragraph") })
        XCTAssertTrue(declaration.plainText.hasPrefix("(4)"))
        let expression = try NSRegularExpression(pattern: "living\\s+room\\b", options: .caseInsensitive)
        var total = 0, linked = 0, declarationMatches = 0
        for block in blocks {
            let original = NativeReaderAttributedTextBuilder.attributedText(runs: block.runs, fallbackText: block.plainText, theme: .default, role: .body, accentColor: .systemBlue)
            let decorated = matcher.decorating(original)
            XCTAssertEqual(decorated.string, original.string)
            for match in expression.matches(in: original.string, range: NSRange(location: 0, length: original.length)) {
                total += 1
                let url = decorated.attribute(.link, at: match.range.location, effectiveRange: nil) as? URL
                let hasMeaning = url.map { matcher.definitions(for: $0).contains { $0.id == livingRoom.id } } ?? false
                if block.id == declaration.id { declarationMatches += 1; XCTAssertFalse(hasMeaning) }
                else { XCTAssertTrue(hasMeaning); linked += hasMeaning ? 1 : 0 }
            }
        }
        XCTAssertEqual(declarationMatches, 1)
        XCTAssertEqual(total, 4)
        XCTAssertEqual(linked, 3)
    }

    func testHousingPrivateDwellingUsesGeneralMeaningExceptLocalReplacement() throws {
        let registry = try registry()
        let version = "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json"
        func meanings(_ section: String?, chapter: String, code: Int64 = 5) -> [ReaderDefinitionEntry] {
            registry.entries(for: ReaderDefinitionContext(versionFileName: version, codeSectionID: code, chapterNumber: chapter, sectionNumber: section)).filter { $0.term == "Private dwelling" }
        }
        let generalID = "410ba6bf4d899fb45ae2"
        let localID = "639f34b0e2cfc26f7f93"
        for (chapter, section) in [("1", "27-2005"), ("2", "27-2041"), ("3", "27-2074"), ("4", "27-2097"), ("5", "27-2115")] {
            let entries = meanings(section, chapter: chapter)
            XCTAssertEqual(entries.map(\.id), [generalID], chapter)
            let general = try XCTUnwrap(entries.first)
            XCTAssertEqual(general.source.sectionNumber, "27-2004")
            XCTAssertEqual(general.source.anchor, "section-31001849")
            XCTAssertEqual(general.source.file, "2026-enacted-administrative-code/chapters/30000077.html")
            XCTAssertTrue(general.text.hasPrefix("A private dwelling is any building or structure designed and occupied for residential purposes by not more than two families."))
            XCTAssertTrue(general.text.hasSuffix("approved as a legal one-family or two-family dwelling."))
            XCTAssertTrue(meanings(nil, chapter: chapter).isEmpty)
        }
        for section in ["27-2045", "27-2045.1"] {
            let entries = meanings(section, chapter: "2")
            XCTAssertEqual(entries.map(\.id), [localID])
            let local = try XCTUnwrap(entries.first)
            XCTAssertEqual(local.source.sectionNumber, "27-2045")
            XCTAssertEqual(local.source.anchor, "section-31001911")
            XCTAssertEqual(local.source.file, "2026-enacted-administrative-code/chapters/30000078.html")
            XCTAssertEqual(local.source.chapter, "2")
            XCTAssertEqual(local.text, "Private dwelling. The term \"private dwelling\" means a dwelling unit in a one-family or two-family home that is occupied by a person or persons other than the owner of such unit or the owner's family.")
        }
        XCTAssertEqual(meanings("27-2046", chapter: "2").map(\.id), [generalID])
        for section in ["27-2004", "27-2017", "27-2020", "27-2052", "27-2056.1", "27-2056.2", "27-2056.21", "27-2109.51", "27-2150"] {
            XCTAssertTrue(meanings(section, chapter: "2").isEmpty, section)
        }
        XCTAssertTrue(meanings("27-2045", chapter: "3").isEmpty)
        XCTAssertTrue(meanings("27-2041", chapter: "6").isEmpty)
        XCTAssertTrue(meanings("27-2041", chapter: "2", code: 4).isEmpty)
    }

    func testHousingReviewedGeneralMeaningsKeepCodeAndSectionBoundaries() throws {
        let registry = try registry()
        let version = "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json"
        let names = Set(["Public hall", "Living room", "Dining space", "Foyer", "Kitchenette", "Fire-retarded", "Cellar", "Basement", "Shaft", "Stair", "Fire escape"])
        let exclusions = ["27-2004", "27-2020", "27-2052", "27-2056.1", "27-2056.2", "27-2056.21", "27-2109.51", "27-2150"]
        func selected(_ section: String?, chapter: String = "3", code: Int64 = 5) -> [ReaderDefinitionEntry] {
            registry.entries(for: ReaderDefinitionContext(versionFileName: version, codeSectionID: code, chapterNumber: chapter, sectionNumber: section)).filter { names.contains($0.term) }
        }
        for (chapter, section) in [("1", "27-2005"), ("2", "27-2041"), ("3", "27-2074"), ("4", "27-2097"), ("5", "27-2115")] {
            let entries = selected(section, chapter: chapter)
            XCTAssertEqual(Set(entries.map(\.term)), names)
            for entry in entries {
                XCTAssertEqual(entry.applicableChapters, ["1", "2", "3", "4", "5"])
                XCTAssertEqual(Set(entry.excludedSections ?? []), Set(exclusions))
                XCTAssertEqual(entry.excludedExactSections, ["27-2017"])
                XCTAssertEqual(entry.aliases, [])
                XCTAssertEqual(entry.source.sectionNumber, "27-2004")
                XCTAssertEqual(entry.source.file, "2026-enacted-administrative-code/chapters/30000077.html")
            }
        }
        for section in exclusions { XCTAssertTrue(selected(section).isEmpty); XCTAssertTrue(selected(section + ".1").isEmpty) }
        XCTAssertTrue(selected("27-2017").isEmpty)
        for section in ["27-2017.1", "27-2017.8"] {
            XCTAssertEqual(Set(selected(section, chapter: "2").map(\.term)), names)
        }
        XCTAssertTrue(selected(nil).isEmpty)
        XCTAssertTrue(selected("27-2074", chapter: "6").isEmpty)
        XCTAssertTrue(selected("27-2074", code: 4).isEmpty)
        for section in ["27-2074", "27-2082", "27-2087"] { XCTAssertEqual(selected(section).count, 11) }
    }

    func testActualHousingSpacedHeadingPreservesSectionIdentityAndDefinitionContext() async throws {
        let root = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("CodeContent/authored/new-york-city")
        let store = NativeReaderDocumentStore(corpusRootURL: root)
        let route = await store.debugValidatedRoute(forRelativeSourcePath: "2026-enacted-administrative-code/chapters/30000078.html")
        let document = try await store.loadDocument(for: XCTUnwrap(route))
        let heading = try XCTUnwrap(document.blocks.first { $0.kind == .heading && $0.plainText.contains("27- 2017.4.") })
        XCTAssertTrue(heading.plainText.contains("Violation for pests"))
        XCTAssertTrue(heading.anchorIDs.contains("section-31001869") || document.anchors.contains { $0.id == "section-31001869" && $0.blockID == heading.id })
        let section = try XCTUnwrap(NativeReaderSectionNavigator.sectionNumber(from: heading.plainText, anchorID: "section-31001869"))
        XCTAssertEqual(section, "27-2017.4")
        let targets = NativeReaderSectionNavigator.targets(in: document, displayBlocks: NativeReaderDisplayBlock.blocks(from: document.blocks))
        XCTAssertEqual(targets.first { $0.sourceBlockID == heading.id }?.sectionNumber, "27-2017.4")
        let registry = try registry()
        let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json", codeSectionID: 5, chapterNumber: "2", sectionNumber: section)
        let entries = registry.entries(for: context)
        let premises = try XCTUnwrap(entries.first { $0.term == "Premises" })
        let paragraph = try XCTUnwrap(document.blocks.first { $0.sourceOrder > heading.sourceOrder && $0.plainText.contains("premises are infested by pests") })
        let matcher = ReaderDefinitionMatcher(entries: entries, sectionNumber: section)
        let decorated = matcher.decorating(NSAttributedString(string: paragraph.plainText))
        let offset = (paragraph.plainText as NSString).range(of: "premises").location
        let link = try XCTUnwrap(decorated.attribute(.link, at: offset, effectiveRange: nil) as? URL)
        XCTAssertEqual(matcher.definitions(for: link).map(\.id), [premises.id])
        for (text, expected) in [("27-2017.4. Violation for pests", "27-2017.4"), ("SECTION BC 101 General", "101"), ("1613.2 Definitions", "1613.2"), ("27-598 General", "27-598")] {
            XCTAssertEqual(NativeReaderSectionNavigator.sectionNumber(from: text, anchorID: nil), expected)
        }
    }

    func testHousingNextElevenMeaningsPreserveSourceAndActualOccurrenceBoundaries() throws {
        let registry = try registry()
        let version = "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json"
        let originals: [(String, String, String)] = [
            ("Class B multiple dwelling", "658a8aa006483c9ac77e", "f9acdaf25c7140dc40e4c8df72d4ff7fcf7a0f7e9750b98e27af7749e47b4a26"),
            ("Converted dwelling", "5210d5bce56ae7f586c5", "45e9b764e4db2ffc9d68421d3f069b06fb5069a39af41bb2c9fe43850b5d2e8a"),
            ("Apartment", "0cf12124ac2705caf148", "12ba19310246dc4386534f5f9943ebce829b7efbd25a5ee88ba4a4b21bffe37d"),
            ("Rooming unit", "3a0b9f650939fd10eb68", "74df8543194738cbc2f288d65cf98005928de959302026fccf68f74bbab5374c"),
            ("Rooming house", "8f0ac2f336c0ee849e64", "2dbfa04beeb026fa0d9f046b770369cac4243decf0ffd8117569872dab1d58e1"),
            ("Lodging house", "bb9bc9834d7bf5a3f886", "8ebe116c2d3ca7c320119a283db9f0d66b96120c4275d225bb06dac8a4c0c553"),
            ("Premises", "2cba47198507dc7f9177", "86f205c3706a2844a90ac52f76e9c773ce96823756313b7e8f3eb7c6882b4411"),
            ("Structure", "8fcb2f653e7dfc66ec4c", "25d86ceab4920159809a191f95e57e9c12e26ff5e408ed4d557a100d24cfcf0b"),
            ("Summer resort dwelling", "02206ef5c4fe44e424c2", "a41c045e9d8723e6d18bb1563641e12abedb2285e4717e28447751e84dac4ada"),
            ("Self-closing door", "5f4728fff3e09f5e496b", "52fae93110a0dd598631bddc640144b7960e134ec3135418fa3ecf7170ea61b8"),
            ("Unoccupied dwelling unit", "2b2c6b5551350b682287", "7f81a0bfbaa6753cdd0cbef1b6f28bee64653b0ef9cafd3f5640364fcdd7a61a")
        ]
        let names = Set(originals.map { $0.0 })
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2026-enacted-administrative-code" && $0.codeSectionID == 5 && $0.definitionChapter == "1" })
        for (term, id, digest) in originals {
            let entry = try XCTUnwrap(book.entries.first { $0.term == term })
            XCTAssertEqual(entry.id, id, term)
            XCTAssertEqual(SHA256.hash(data: Data(entry.text.utf8)).map { String(format: "%02x", $0) }.joined(), digest, term)
            XCTAssertEqual(entry.source.file, "2026-enacted-administrative-code/chapters/30000077.html")
            XCTAssertEqual(entry.source.anchor, "section-31001849")
            XCTAssertEqual(entry.source.sectionNumber, "27-2004")
            XCTAssertEqual(entry.applicability, "definition-chapter")
            XCTAssertEqual(entry.applicableChapters, ["1", "2", "3", "4", "5"])
            XCTAssertEqual(entry.aliases, [])
            XCTAssertEqual(Set(entry.excludedSections ?? []), Set(["27-2004", "27-2020", "27-2052", "27-2056.1", "27-2056.2", "27-2056.21", "27-2109.51", "27-2150"]))
            XCTAssertEqual(entry.excludedExactSections, ["27-2017"])
        }
        func selected(_ section: String?, chapter: String, code: Int64 = 5) -> [ReaderDefinitionEntry] {
            registry.entries(for: ReaderDefinitionContext(versionFileName: version, codeSectionID: code, chapterNumber: chapter, sectionNumber: section))
        }
        for (chapter, section) in [("1", "27-2005"), ("2", "27-2041"), ("3", "27-2074"), ("4", "27-2097"), ("5", "27-2115")] {
            XCTAssertEqual(Set(selected(section, chapter: chapter).filter { names.contains($0.term) }.map(\.term)), names)
            XCTAssertTrue(selected(nil, chapter: chapter).allSatisfy { !names.contains($0.term) })
            XCTAssertTrue(selected(section, chapter: chapter, code: 4).allSatisfy { !names.contains($0.term) })
        }
        for section in ["27-2004", "27-2017", "27-2020", "27-2052", "27-2056.1", "27-2056.2", "27-2056.21", "27-2109.51", "27-2150"] {
            XCTAssertTrue(selected(section, chapter: "2").allSatisfy { !names.contains($0.term) }, section)
        }
        let cases: [(String, String, String, String, Int, Bool)] = [
            ("Apartment", "2", "27-2041", "In every dwelling the owner shall provide and maintain a peephole in the entrance door of each dwelling unit. Such peephole shall be located, as prescribed by the department, in such a place that the person in each dwelling unit may view from the inside any person immediately outside the entrance door. However, such peephole need not be installed in any tenant-occupied one- or two-family home where it is possible to see from the inside any person immediately outside the entrance door. This section shall not apply to hotels, apartment hotels, college or school dormitories, or owner-occupied dwelling units in one- and two-family homes.", 530, false),
            ("Apartment", "3", "27-2063", "c.In any apartment, a water closet may be placed in a separate compartment or in a bathroom.", 9, true),
            ("Rooming unit", "3", "27-2074", "f.As used in subdivisions a and e of this section, an alteration shall mean the subdivision of any previously existing residential units; the combination of residential units with nonresidential space within the multiple dwelling, any of which results in new dwelling units or rooming units; or the conversion without physical change to a rooming unit, whenever permitted under the provisions of section 27-2077 of this article.", 339, false),
            ("Rooming unit", "2", "27-2036", "The owner shall cause an inspection to be made by a licensed plumber, utility company, or other qualified gas service person of each gas-fueled space heater and, in an old law tenement or in any rooming unit, of each gas appliance, at least once a year. The findings on inspection shall be recorded on forms approved by the department and shall be kept on file by the owner for a period of one year. Such inspection reports shall be submitted to the department upon request but shall not be subject to inspection by others or to subpoena, or used in or as the basis of prosecution for the existence of a defect on the date of inspection.", 195, true),
            ("Premises", "2", "27-2017.1", "The existence of an indoor allergen hazard in any dwelling unit in a multiple dwelling is hereby declared to constitute a condition dangerous to health. An owner of a dwelling shall keep the premises free from pests and other indoor allergen hazards and from any condition conducive to indoor allergen hazards, and shall prevent the reasonably foreseeable occurrence of such a conditions and shall expeditiously remediate such conditions and any underlying defect, when such underlying defect exists, consistent with section 27-2017.8 and the rules promulgated pursuant to section 27-2017.9.", 191, true),
            ("Premises", "2", "27-2017.8", "a.When any premises are subject to infestation by pests, or subject to a violation of subdivision a of section 27-2017.4 where directed by the department, or subject to a violation of subdivision b of section 27-2017.4, the owner shall use integrated pest management measures and eliminate conditions conducive to pests, and comply with following work practices:", 11, true),
            ("Class B multiple dwelling", "3", "27-2068", "a.Fireproof multiple dwelling. In a fireproof multiple dwelling erected after April eighteenth, nineteen hundred twenty-nine, in which any living room opens directly upon a public hall without any intervening room, foyer or passage, or in which any suites of two living rooms open upon a foyer giving direct access to a public hall, there shall be one water closet for every three such living rooms on a story. Every such water closet shall be accessible to one or more such rooms without passage through a public hall or bedroom. In a class B multiple dwelling, where any such living room does not have access to a water closet without passage through a public hall or bedroom, there shall be at least one water closet for every such fifteen living rooms or fraction thereof, and every such living room shall have access to a water closet through a public hall.", 536, true)
        ]
        for (term, chapter, section, paragraph, offset, allowed) in cases {
            let matcher = ReaderDefinitionMatcher(entries: selected(section, chapter: chapter), sectionNumber: section)
            let decorated = matcher.decorating(NSAttributedString(string: paragraph))
            XCTAssertEqual(decorated.string, paragraph)
            let url = decorated.attribute(.link, at: offset, effectiveRange: nil) as? URL
            if allowed {
                let link = try XCTUnwrap(url, "\(term) \(section)")
                XCTAssertEqual(matcher.definitions(for: link).map(\.term), [term], "\(term) \(section)")
            } else {
                XCTAssertNil(url, "\(term) \(section)")
            }
            if term == "Class B multiple dwelling" {
                let innerRange = (paragraph as NSString).range(of: "multiple dwelling", options: .caseInsensitive, range: NSRange(location: offset, length: (term as NSString).length))
                XCTAssertNotEqual(innerRange.location, NSNotFound)
                let innerOffset = innerRange.location
                let innerURL = try XCTUnwrap(decorated.attribute(.link, at: innerOffset, effectiveRange: nil) as? URL)
                XCTAssertEqual(matcher.definitions(for: innerURL).map(\.term), [term])
            }
        }
    }

    func testHousingPhysicalMeaningsPreserveActualAliasesAndContextBoundaries() throws {
        let registry = try registry()
        let originals: [(String, String, String, [String])] = [
            ("Kitchen", "f718baa6ce9c1dbf6327", "59152b4961714c944cd0fc80d8636d821f749c4b8184d136dbfed8ac5d1a4a96", ["kitchens"]),
            ("Story", "b9e891da96ccb84702ec", "ade184e693198776d0355bdd3b80be91ab5efa31eb64ac593a2225072e85f8eb", ["stories"]),
            ("Firestair", "29eb184df76fa831577e", "b4b2032f1fb94d4ebc68448ba111dcd2756d78e56474c82d24ccac3c75b49f6c", ["fire stair", "fire stairs"]),
            ("Firetower", "1742520a7d5477fcea23", "c9f198a41353b29869a32e9f42cb51f4de4473b7cfab240d6c65447b3b73c387", ["fire tower", "fire towers"]),
            ("Fireproof", "95155de6e1b52f5f333b", "69a09ce9db2863c98226507a591fe3cfe3d1dcef355e8b2caf4cb8963148e272", []),
            ("Nonfireproof", "06fe02a35dc290a6c094", "69a09ce9db2863c98226507a591fe3cfe3d1dcef355e8b2caf4cb8963148e272", ["non-fireproof"])
        ]
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2026-enacted-administrative-code" && $0.codeSectionID == 5 && $0.definitionChapter == "1" })
        for (term, id, hash, aliases) in originals {
            let entry = try XCTUnwrap(book.entries.first { $0.term == term })
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(SHA256.hash(data: Data(entry.text.utf8)).map { String(format: "%02x", $0) }.joined(), hash, term)
            XCTAssertEqual(entry.aliases, aliases, term)
            XCTAssertEqual(entry.source.sectionNumber, "27-2004")
            XCTAssertEqual(entry.source.anchor, "section-31001849")
            XCTAssertEqual(entry.source.file, "2026-enacted-administrative-code/chapters/30000077.html")
            XCTAssertEqual(entry.applicability, "definition-chapter")
            XCTAssertEqual(entry.applicableChapters, ["1", "2", "3", "4", "5"])
        }
        let cases: [(String, String, String, String, Int, Int, Bool)] = [
            ("Kitchen", "2", "27-2037", "The owner shall equip every dwelling for lighting by electricity. Such owner shall provide and maintain light fixtures to provide lighting for all public parts in a dwelling, including the means of egress, for every room, water closet compartment and bathroom in every dwelling unit, and for every water closet without the dwelling unit. In addition to required light fixtures, the owner shall install and maintain such receptacle outlets as may be required by the electrical code. Except as otherwise provided in this code or in the electrical code, the owner may substitute an additional receptacle outlet for a required light fixture in living rooms other than kitchens.", 664, 8, true),
            ("Kitchen", "3", "27-2058", "(4)A completely enclosed balcony or space above a setback in a fireproof multiple dwelling if: the enclosure is not more than one story in height; the outer enclosing walls and roof are of incombustible materials; an area, glazed with clear plate glass or plastic equivalent, on the outer enclosing walls if at least fifty percent of the area of the interior enclosing walls; and at least fifty percent of such glazed area opens on a street, legal yard or court. One-half of such glazed area shall be openable. A living room does not include a kitchen under this paragraph.", 544, 7, false),
            ("Nonfireproof", "3", "27-2058", "(2)In any dwelling unit in a non-fireproof multiple dwelling or in a dwelling unit of three rooms or less in a fireproof multiple dwelling, no part of any room shall be more than thirty feet from a window opening on a street or yard unless such room also opens on a legal court.", 29, 13, true),
            ("Nonfireproof", "3", "27-2058", "e.Openings on lot line. Every window and its assembly in a wall situated on a lot line, except a street line, shall be fireproof; the assembly shall have a fire resistive rating of at least three-quarters of an hour; and the window shall be glazed with wire glass at least one-quarter of an inch thick. Every such window shall be of automatic self-closing construction whenever it is less than fifty feet above the non-fireproof roof of another structure located thirty feet or less from the lot line.", 415, 13, false),
            ("Fireproof", "3", "27-2058", "(4)A completely enclosed balcony or space above a setback in a fireproof multiple dwelling if: the enclosure is not more than one story in height; the outer enclosing walls and roof are of incombustible materials; an area, glazed with clear plate glass or plastic equivalent, on the outer enclosing walls if at least fifty percent of the area of the interior enclosing walls; and at least fifty percent of such glazed area opens on a street, legal yard or court. One-half of such glazed area shall be openable. A living room does not include a kitchen under this paragraph.", 63, 9, true),
            ("Firestair", "2", "27-2038", "a.Subject to any stricter minimum lighting requirement that may be applicable pursuant to the multiple dwelling law, in every multiple dwelling and tenant-occupied two-family dwelling light from electric lighting fixtures and daylight shall in the aggregate provide an illumination level of no less than one foot-candle, measured at the floor level, throughout all public hallways, stairs, fire stairs, and fire towers at all times of the day and night and throughout common laundry rooms at all times that such rooms are occupied. The owner shall install, position, operate and maintain sufficient electric lighting fixtures to assure that the required illumination level is maintained.", 390, 11, true),
            ("Firestair", "2", "27-2038", "b.The owner of a multiple dwelling shall keep electric lighting fixtures on continuously, during the day as well as at night, in every fire stair and fire tower and in every stairway and public hall with no window opening on a street, court, yard, space above a setback or shaft supplying sufficient illumination to maintain the required illumination level during the daylight hours.", 135, 10, true),
            ("Firetower", "2", "27-2038", "a.Subject to any stricter minimum lighting requirement that may be applicable pursuant to the multiple dwelling law, in every multiple dwelling and tenant-occupied two-family dwelling light from electric lighting fixtures and daylight shall in the aggregate provide an illumination level of no less than one foot-candle, measured at the floor level, throughout all public hallways, stairs, fire stairs, and fire towers at all times of the day and night and throughout common laundry rooms at all times that such rooms are occupied. The owner shall install, position, operate and maintain sufficient electric lighting fixtures to assure that the required illumination level is maintained.", 407, 11, true),
            ("Firetower", "2", "27-2038", "b.The owner of a multiple dwelling shall keep electric lighting fixtures on continuously, during the day as well as at night, in every fire stair and fire tower and in every stairway and public hall with no window opening on a street, court, yard, space above a setback or shaft supplying sufficient illumination to maintain the required illumination level during the daylight hours.", 150, 10, true),
            ("Story", "3", "27-2082", "f.A cellar occupied hereunder for dwelling purposes shall be counted as a story for the purpose of the requirements of the multiple dwelling law with respect to means of egress, but shall not be counted as a separate story for the purpose of determining when a dwelling must be of fireproof construction.", 74, 5, true),
            ("Story", "3", "27-2082", "f.A cellar occupied hereunder for dwelling purposes shall be counted as a story for the purpose of the requirements of the multiple dwelling law with respect to means of egress, but shall not be counted as a separate story for the purpose of determining when a dwelling must be of fireproof construction.", 217, 5, true),
            ("Story", "2", "27-2044", "a.In every old law tenement which is less than four stories in height:", 52, 7, true)
        ]
        for (term, chapter, section, paragraph, offset, length, allowed) in cases {
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json", codeSectionID: 5, chapterNumber: chapter, sectionNumber: section)
            let matcher = ReaderDefinitionMatcher(entries: registry.entries(for: context), sectionNumber: section)
            let decorated = matcher.decorating(NSAttributedString(string: paragraph))
            XCTAssertEqual(decorated.string, paragraph)
            for index in offset..<(offset + length) {
                let link = decorated.attribute(.link, at: index, effectiveRange: nil) as? URL
                if allowed {
                    XCTAssertEqual(matcher.definitions(for: try XCTUnwrap(link, "\(term) \(section) at \(index)")).map(\.term), [term])
                } else {
                    XCTAssertNil(link, "Neither excluded longer term nor affirmative inner-word fallback may link: \(term) \(section)")
                }
            }
        }
    }

    func testHousingQualifiedOccupancyMeaningsPreserveActualCorpusBoundaries() throws {
        let registry = try registry()
        let originals: [(String, String, String, String)] = [
            ("Tenement", "cb82004890d12b1f78e9", "b259f89de705823fe24867f1bba2b87ca7cce68c6706bdaf9ad92baf55414ebc", "tenements"),
            ("Dormitory", "bee3855926d65cc9bd1d", "426e975124e0cc38517cadbe7b503ba801564ba344262bf0c5f01bb3851f798b", "dormitories")
        ]
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2026-enacted-administrative-code" && $0.codeSectionID == 5 && $0.definitionChapter == "1" })
        for (term, id, digest, alias) in originals {
            let entry = try XCTUnwrap(book.entries.first { $0.term == term })
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(SHA256.hash(data: Data(entry.text.utf8)).map { String(format: "%02x", $0) }.joined(), digest)
            XCTAssertEqual(entry.aliases, [alias])
            XCTAssertEqual(entry.source.file, "2026-enacted-administrative-code/chapters/30000077.html")
            XCTAssertEqual(entry.source.anchor, "section-31001849")
            XCTAssertEqual(entry.source.sectionNumber, "27-2004")
            XCTAssertEqual(entry.applicability, "definition-chapter")
        }
        // All 29 actual audited source paragraphs, including definition and rejected compound contexts.
        let cases: [(String, String, String, [(Int, Int, [String])])] = [
            ("1", "27-2004", "8.(a)A class A multiple dwelling is a multiple dwelling that is occupied for permanent residence purposes. This class shall include tenements, flat houses, maisonette apartments, apartment houses, apartment hotels, bachelor apartments, studio apartments, duplex apartments, kitchenette apartments, garden-type maisonette dwelling projects, and all other multiple dwellings except class B multiple dwellings. A class A multiple dwelling shall only be used for permanent residence purposes. For the purposes of this subparagraph, \"permanent residence purposes\" shall consist of occupancy of a dwelling unit by the same natural person or family for thirty consecutive days or more, and a natural person or family so occupying a dwelling unit shall be referred to herein as the permanent occupants of such dwelling unit. The following uses of a dwelling unit by the permanent occupants thereof shall not be deemed to be inconsistent with occupancy of such dwelling unit for permanent residence purposes:", [(132, 9, [])]),
            ("1", "27-2004", "9.A class B multiple dwelling is a multiple dwelling which is occupied, as a rule, transiently, as the more or less temporary abode of individuals or families who are lodged with or without meals. This class includes hotels, lodging houses, rooming houses, boarding houses, boarding schools, furnished room houses, lodgings, club houses, and college and school dormitories.", [(361, 11, [])]),
            ("1", "27-2004", "11.A tenement is any building or structure or any portion thereof, erected before April eighteenth, nineteen hundred twenty-nine, which is occupied, wholly or in part, as the residence of three families or more living independently of each other and doing their cooking upon the premises and includes apartment houses, flat houses and all other houses so erected and occupied, except that a tenement shall not be deemed to include any converted dwelling. An old law tenement is a tenement existing before April twelfth, nineteen hundred one, and recorded as such in the tenement house department before April eighteenth, nineteen hundred twenty-nine, except that it shall not be deemed to include any converted dwelling.", [(5, 8, []), (391, 8, []), (466, 8, []), (480, 8, []), (570, 8, [])]),
            ("1", "27-2004", "27.Dormitory shall mean a space occupied for sleeping purposes by three or more persons who are not members of a family maintaining a common household in:", [(3, 9, [])]),
            ("1", "27-2004", "b.A college or school dormitory legally recorded and classified in the department prior to May fifteenth, nineteen hundred fifty-four, or converted to such use prior to April thirtieth, nineteen hundred fifty-six; or", [(22, 9, [])]),
            ("2", "27-2036", "The owner shall cause an inspection to be made by a licensed plumber, utility company, or other qualified gas service person of each gas-fueled space heater and, in an old law tenement or in any rooming unit, of each gas appliance, at least once a year. The findings on inspection shall be recorded on forms approved by the department and shall be kept on file by the owner for a period of one year. Such inspection reports shall be submitted to the department upon request but shall not be subject to inspection by others or to subpoena, or used in or as the basis of prosecution for the existence of a defect on the date of inspection.", [(176, 8, ["Tenement"])]),
            ("2", "27-2041", "In every dwelling the owner shall provide and maintain a peephole in the entrance door of each dwelling unit. Such peephole shall be located, as prescribed by the department, in such a place that the person in each dwelling unit may view from the inside any person immediately outside the entrance door. However, such peephole need not be installed in any tenant-occupied one- or two-family home where it is possible to see from the inside any person immediately outside the entrance door. This section shall not apply to hotels, apartment hotels, college or school dormitories, or owner-occupied dwelling units in one- and two-family homes.", [(566, 11, [])]),
            ("2", "27-2044", "a.In every old law tenement which is less than four stories in height:", [(19, 8, ["Tenement"])]),
            ("2", "27-2044", "b.In every old law tenement which is four stories or more in height:", [(19, 8, ["Tenement"])]),
            ("3", "27-2060", "a.Required windows. Every living room in a new law tenement shall have a window opening on:", [(51, 8, [])]),
            ("3", "27-2061", "a.Required windows. Every living room in an old law tenement shall either have a window opening:", [(52, 8, ["Tenement"])]),
            ("3", "27-2065", "b.Nothing in this section shall require any change to be made in the lighting or ventilation of water closets, bathrooms, or general toilet rooms in any portion of any old law tenement or any converted dwelling if such lighting or ventilation was lawful on July first, nineteen hundred sixty-one and in one or two family dwellings if such lighting or ventilation was lawful on August second, nineteen hundred sixty-seven.", [(176, 8, ["Tenement"])]),
            ("3", "27-2066", "c.New law tenements.", [(10, 9, [])]),
            ("3", "27-2066", "(1)Every apartment in a new law tenement shall contain a water closet and a bath.", [(32, 8, [])]),
            ("3", "27-2066", "d.Old law tenements.", [(10, 9, ["Tenement"])]),
            ("3", "27-2066", "(1)In every old law tenement a water closet shall be provided for the exclusive use of the occupants of every apartment. If it is not located within the apartment, the water closet shall be located on the same story as the apartment and shall be equipped with lock and key.", [(20, 8, ["Tenement"])]),
            ("3", "27-2066", "e.New apartments in converted dwellings or tenements. After December ninth, nineteen hundred fifty-five, in any converted dwelling or tenement in which:", [(43, 9, ["Tenement"]), (134, 8, ["Tenement"])]),
            ("3", "27-2066", "f.Requirements for all apartments in multiple dwellings effective January first, nineteen hundred seventy-three: Effective January first, nineteen hundred seventy-three, there shall be provided for the exclusive use of the occupants of each apartment in a multiple dwelling a water closet, a bath or shower; and a wash basin, except that in tenements, no wash basin shall be required pursuant to this section where there is a sink within the apartment.", [(341, 9, ["Tenement"])]),
            ("3", "27-2074", "(6)A room in a lodging house, other than an apartment occupied by the owner, janitor, superintendent or caretaker, shall comply with the provisions of section sixty-six of the multiple dwelling law and rules and regulations issued pursuant thereto by the department. No living room, except dormitories in a lodging house, shall be subdivided or otherwise enclosed unless each such portion complies with the provisions of this section and those for light and ventilation required in section 27-2058 of article one of this subchapter.", [(290, 11, ["Dormitory"])]),
            ("3", "27-2074", "c.In a new law tenement, every living room shall have a least horizontal dimension of seven feet, except that if a living room is either located in a dwelling erected prior to nineteen hundred twelve, or is a kitchen or a sleeping room for a maid in a fireproof tenement where a passenger elevator is operated, a least minimum dimension of only six feet is required. Except as provided in subdivision e, one living room shall have a minimum floor area of one hundred twenty square feet, and every other room shall contain seventy square feet if the minimum height of the room is nine feet, or eighty square feet if such room has a minimum height of eight feet, unless it is:", [(15, 8, []), (262, 8, [])]),
            ("3", "27-2074", "d.In an old law tenement, every living room shall have a minimum floor area of sixty square feet, except as provided in subdivision e.", [(16, 8, ["Tenement"])]),
            ("3", "27-2075", "b.The maximum number of persons who may occupy a dormitory shall not exceed the occupancy permitted under section sixty-six of the multiple dwelling law, and the regulations issued thereunder by the department.", [(49, 9, ["Dormitory"])]),
            ("3", "27-2081", "c.Such cellar or basement is free from dampness. In all new law tenements or multiple dwellings erected after April eighteenth, nineteen hundred twenty-nine, and in all other dwellings whenever the department determines that the subsoil conditions on the lot so require, the cellar or other lowest floor and all exterior walls shall be dampproofed and waterproofed to the height of the ground level; and", [(64, 9, [])]),
            ("3", "27-2085", "Except as provided in section 27-2082 of this article, no dwelling unit in the cellar or basement of a new law tenement may be occupied unless:", [(111, 8, [])]),
            ("3", "27-2086", "a.No dwelling unit in the cellar of an old law tenement may be occupied unless it complies with the requirements of sections 27-2082, 27-2083, 27-2085 of this article or all of the following provisions:", [(47, 8, ["Tenement"])]),
            ("3", "27-2086", "b.No dwelling unit in the basement of an old law tenement may be occupied unless it complies with the requirements of sections 27-2082, 27-2083, 27-2085 of this article, subdivision a of this section, or all of the following provisions:", [(49, 8, ["Tenement"])]),
            ("3", "27-2086", "c.A room in the basement of an old law tenement may be occupied by a family solely in conjunction with their occupancy of the entire story above, if such room has a minimum height of seven feet in every part and is not occupied for sleeping purposes.", [(39, 8, ["Tenement"])]),
            ("3", "27-2089", "(3)any old law or new law tenement for which no certificate of occupancy has been issued, two or more apartments are being combined to create larger residential units, the total legal number of families within the building is being decreased and the bulk of the building is not being increased.", [(26, 8, [])]),
            ("4", "27-2093.1", "(8)is a college or school dormitory.", [(26, 9, [])])
        ]
        var counts: [String: Int] = [:]
        for (chapter, section, paragraph, variants) in cases {
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json", codeSectionID: 5, chapterNumber: chapter, sectionNumber: section)
            let matcher = ReaderDefinitionMatcher(entries: registry.entries(for: context), sectionNumber: section)
            let decorated = matcher.decorating(NSAttributedString(string: paragraph))
            XCTAssertEqual(decorated.string, paragraph)
            for (offset, length, expected) in variants {
                for index in offset..<(offset + length) {
                    let link = decorated.attribute(.link, at: index, effectiveRange: nil) as? URL
                    if expected.isEmpty {
                        XCTAssertNil(link, "Rejected compound or defining prose must remain plain in \(section): \(paragraph)")
                    } else {
                        XCTAssertEqual(matcher.definitions(for: try XCTUnwrap(link, section)).map(\.term), expected, section)
                    }
                }
                for term in expected { counts[term, default: 0] += 1 }
            }
        }
        XCTAssertEqual(counts, ["Tenement": 14, "Dormitory": 2])
        for term in ["Public part of a dwelling"] {
            XCTAssertEqual(book.entries.first { $0.term == term }?.applicability, "review-required")
        }
    }

    func testHousingClassAPreservesFullSourceAndAllOccurrenceBoundaries() throws {
        let originalRegistry = try registry()
        let original = try XCTUnwrap(originalRegistry.books.flatMap(\.entries).first { $0.id == "dc9d3eef2b81427fac2f" })
        XCTAssertEqual(original.text.components(separatedBy: "\n\n").count, 10)
        XCTAssertEqual(SHA256.hash(data: Data(original.text.utf8)).map { String(format: "%02x", $0) }.joined(), "908b2a9330d178e6355da5b6ae43ff9c8109d06579618c14e0174c816a1a6673")
        XCTAssertEqual(original.source.file, "2026-enacted-administrative-code/chapters/30000077.html")
        XCTAssertEqual(original.source.anchor, "section-31001849")
        XCTAssertEqual(original.source.sectionNumber, "27-2004")
        // Verify the published entry exactly matches the reviewed metadata and complete source.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        object["applicability"] = "definition-chapter"
        object["aliases"] = ["class A multiple dwellings"]
        object["applicableChapters"] = ["2", "3", "5"]
        object["applicableSections"] = ["27-2033.1", "27-2041.2", "27-2043", "27-2063", "27-2140"]
        object["excludedSections"] = ["27-2004", "27-2020", "27-2052", "27-2056.1", "27-2056.2", "27-2056.21", "27-2109.51", "27-2150"]
        object["excludedExactSections"] = ["27-2017"]
        object["applicableExactSections"] = ["27-2045"]
        let candidate = try JSONDecoder().decode(ReaderDefinitionEntry.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(candidate, original)
        XCTAssertEqual(candidate.id, original.id)
        XCTAssertEqual(candidate.text, original.text)
        XCTAssertEqual(candidate.source, original.source)
        let local = try XCTUnwrap(originalRegistry.books.flatMap(\.entries).first { $0.term == original.term && $0.source.sectionNumber == "27-2045" })
        XCTAssertEqual(local.id, "3f92fb27b805373fcf42")
        XCTAssertEqual(local.text.utf16.count, 882)
        XCTAssertEqual(local.text.components(separatedBy: "\n\n").count, 3)
        XCTAssertEqual(SHA256.hash(data: Data(local.text.utf8)).map { String(format: "%02x", $0) }.joined(), "82c4f001be2913e5a392e4cdf73e4f0574593df775b73772d27cf78adb9408aa")
        XCTAssertEqual(local.source.file, "2026-enacted-administrative-code/chapters/30000078.html")
        XCTAssertEqual(local.source.anchor, "section-31001911")
        XCTAssertEqual(local.applicableExactSections, ["27-2045"])
        XCTAssertEqual(original.applicableExactSections, ["27-2045"])
        XCTAssertEqual(original.excludedOccurrences, local.excludedOccurrences)
        XCTAssertEqual(local.excludedOccurrences?.first?.phrases.count, 3)
        XCTAssertEqual(local.excludedOccurrences?.first?.phrases.map(\.occurrence), [0, 1, 2])
        XCTAssertEqual(local.excludedOccurrences?.first?.phrases.map(\.text), Array(repeating: local.text.components(separatedBy: "\n\n")[1], count: 3))
        for wrongSection in [nil, "", "27-2045.1", "27-20450", "27-2033.1"] as [String?] {
            XCTAssertFalse(local.applies(toSection: wrongSection))
        }
        let proposed = originalRegistry
        // Frozen complete actual-source paragraphs, including local-meaning and defining exclusions.
        let cases: [(String, String, String, [(Int, Int, Bool)])] = [
            ("1", "27-2004", "8.(a)A class A multiple dwelling is a multiple dwelling that is occupied for permanent residence purposes. This class shall include tenements, flat houses, maisonette apartments, apartment houses, apartment hotels, bachelor apartments, studio apartments, duplex apartments, kitchenette apartments, garden-type maisonette dwelling projects, and all other multiple dwellings except class B multiple dwellings. A class A multiple dwelling shall only be used for permanent residence purposes. For the purposes of this subparagraph, \"permanent residence purposes\" shall consist of occupancy of a dwelling unit by the same natural person or family for thirty consecutive days or more, and a natural person or family so occupying a dwelling unit shall be referred to herein as the permanent occupants of such dwelling unit. The following uses of a dwelling unit by the permanent occupants thereof shall not be deemed to be inconsistent with occupancy of such dwelling unit for permanent residence purposes:", [(7, 25, false), (410, 25, false)]),
            ("1", "27-2004", "(2)In a class A multiple dwelling owned by an accredited not-for-profit college or university or leased by such a college or university under a net lease for a term of forty-nine years or more, the use of designated dwelling units for occupancy for fewer than thirty consecutive days shall not be inconsistent with the occupancy of such multiple dwelling for permanent residence purposes if:", [(8, 25, false)]),
            ("1", "27-2004", "10.A converted dwelling is a dwelling (i) erected before April eighteenth, nineteen hundred twenty-nine, to be occupied by one or two families living independently of each other and subsequently occupied as a multiple dwelling or (ii) a dwelling three stories or less in height erected after April eighteenth, nineteen hundred twenty-nine, to be occupied by one or two families living independently of each other and subsequently occupied by not more than three families in all, with a maximum occupancy of two families on each floor in a two story building and one family on each floor in a three story building. A converted dwelling occupied as a class A multiple dwelling is a class A converted dwelling; every other converted dwelling is a class B converted dwelling.", [(649, 25, false)]),
            ("1", "27-2004", "17.Single room occupancy is the occupancy by one or two persons of a single room, or of two or more rooms which are joined together, separated from all other rooms within an apartment in a multiple dwelling, so that the occupant or occupants thereof reside separately and independently of the other occupant or occupants of the same apartment. When a class A multiple dwelling is used wholly or in part for single room occupancy, it remains a class A multiple dwelling.", [(351, 25, false), (443, 25, false)]),
            ("2", "27-2033.1", "b.1.No later than July 1, 2024, and every year thereafter, the department shall select 50 class A multiple dwellings that shall be subject to the requirements of this subdivision. The department shall select such class A multiple dwellings pursuant to criteria set forth in rules of the department, which shall include, but need not be limited to: (i) the number of violations of subdivision a of section 27-2029 over the preceding two years, and (ii) whether the department has received heat complaints from more than one dwelling unit in such class A multiple dwelling.", [(90, 26, true), (213, 26, true), (545, 25, true)]),
            ("2", "27-2033.1", "2.Annually, for the duration of heat season, the department shall conduct inspections of each class A multiple dwelling selected pursuant to this subdivision at least twice each month, without receipt of complaints, for compliance with the requirements of this section, section 27-2028 and subdivision a of section 27-2029, consistent with applicable law and in accordance with rules of the department. In the course of such inspections, the department shall also inspect to ensure the device is installed in accordance with subparagraph (b) of paragraph 3 of this subdivision. The department may discontinue such inspections in such class A multiple dwelling, provided that there are no open violations of paragraph 3 of this subdivision as of January 31 in such heat season and no violations of section 27-2028 or subdivision a of section 27-2029 were issued since October 1 of such heat season. The department may by rule provide for a fee for any inspection conducted after January 31 for the remainder of such heat season.", [(94, 25, true), (634, 25, true)]),
            ("2", "27-2033.1", "3.For a period of no more than four years, beginning on the date a class A multiple dwelling was last selected pursuant to this subdivision, the owner of each such class A multiple dwelling shall:", [(67, 25, true), (164, 25, true)]),
            ("2", "27-2033.1", "(b)Provide and install one internet capable temperature reporting device in one living room of the tenant’s choice in each dwelling unit, except where a tenant has refused such device pursuant to paragraph 7 of this subdivision, in such class A multiple dwelling by October 1 of the year in which such class A multiple dwelling was selected pursuant to this subdivision;", [(237, 25, true), (302, 25, true)]),
            ("2", "27-2033.1", "5.The tenant of each dwelling unit in a class A multiple dwelling in which an internet capable temperature reporting device has been provided and installed by the owner pursuant to this section shall:", [(40, 25, true)]),
            ("2", "27-2033.1", "7.A tenant of a dwelling unit in a class A multiple dwelling selected pursuant to this subdivision shall have the option to refuse an internet capable temperature reporting device installed in such tenant's dwelling unit. The owner of such class A multiple dwelling shall receive from the tenant written confirmation of the tenant's decision to opt out of such installation.", [(35, 25, true), (240, 25, true)]),
            ("2", "27-2033.1", "8.An owner of a class A multiple dwelling who is required to install an internet capable temperature reporting device pursuant to this section may apply to the department for discharge from such obligation in less than four years as follows:", [(16, 25, true)]),
            ("2", "27-2033.1", "(a)A class A multiple dwelling shall be discharged from the requirements of this section at the end of the heat season, provided that the owner of such multiple dwelling has (i) complied with the requirements of this section to install and, as appropriate, replace an internet capable temperature reporting device in each dwelling unit, (ii) not been issued a notice of violation of section 27-2028 or subdivision a of section 27-2029 during such heat season, (iii) supplied all requested records required to be maintained pursuant to subparagraphs e, f and g of paragraph 3 of this subdivision for the preceding heat season, and (iv) is currently registered with the department in accordance with section 27-2097.", [(5, 25, true)]),
            ("2", "27-2033.1", "2.A list of the class A multiple dwellings selected in the most recent selection cycle pursuant to subdivision b of this section;", [(16, 26, true)]),
            ("2", "27-2033.1", "3.The number of heat complaints from each of the two immediately preceding heat seasons associated with each class A multiple dwelling on such list;", [(109, 25, true)]),
            ("2", "27-2033.1", "4.The number of violations of section 27-2028 and subdivision a of section 27-2029 issued in each of the two immediately preceding heat seasons to each class A multiple dwelling on such list;", [(152, 25, true)]),
            ("2", "27-2033.1", "5.Where such information is available to the department, whether the owner of a class A multiple dwelling on such list corrected the condition that resulted in any violation of section 27-2028 or subdivision a of section 27-2029;", [(80, 25, true)]),
            ("2", "27-2041.2", "a. General. The department shall develop a process, to be implemented by July 1, 2023, to periodically inspect certain self-closing doors in class A multiple dwellings in accordance with this section.", [(141, 26, true)]),
            ("2", "27-2041.2", "b. Multiple dwellings to be inspected. The department shall establish by rule criteria for annually selecting 300 class A multiple dwellings to be inspected pursuant to this section. Such criteria shall include, but need not be limited to, buildings identified in consultation with the fire department. Notwithstanding the criteria established by the department, the annual selection of multiple dwellings to be inspected pursuant to this section shall not include any building that: (i) is currently the subject of a court order appointing or a proceeding brought by the department seeking the appointment of an administrator pursuant to article 7-A of the real property actions and proceedings law, or (ii) has been included in the alternative enforcement program pursuant to section 27-2153 and has not been discharged from such program. Any multiple dwelling inspected under this section shall not be subject to inspection under this section again for at least five years.", [(114, 26, true)]),
            ("2", "27-2043", "a.The owner of a dwelling shall provide a key lock in the entrance door to each dwelling unit and at least one key. In a class A multiple dwelling such door shall be equipped with a heavy duty latch set and a heavy duty dead bolt operable by a key from the outside and a thumb-turn from the inside.", [(121, 25, true)]),
            ("2", "27-2043", "b.Each dwelling unit entrance door in a class A multiple dwelling shall also be equipped with a chain door guard so as to permit partial opening of the door.", [(40, 25, true)]),
            ("2", "27-2045", "Class A multiple dwelling. The term \"class A multiple dwelling\" means a class A multiple dwelling as defined in paragraph 8 of subdivision a of section 27-2004, except that such term shall include garden-type maisonette dwellings constructed before April 18, 1954.", [(0, 25, false), (37, 25, false), (72, 25, false)]),
            ("2", "27-2045", "b.The owner of a class A multiple dwelling, class B multiple dwelling or private dwelling shall:", [(17, 25, false)]),
            ("2", "27-2045", "3.(a)For a class A multiple dwelling or private dwelling, replace any such device that has been stolen, removed, found missing or rendered inoperable during a prior occupancy of the dwelling unit and that has not been replaced by the prior occupant before commencement of a new occupancy of such dwelling unit, except that this paragraph shall not apply to smoke detecting devices in private dwellings;", [(11, 25, false)]),
            ("2", "27-2045", "c.Notwithstanding the provisions of subdivision a of section 27-2005 and subdivision c of section 27-2006, the occupant of each dwelling unit in a class A multiple dwelling or private dwelling in which a device required by paragraph 1 of subdivision b of this section has been provided and installed shall:", [(147, 25, false)]),
            ("2", "27-2045", "e.The occupant of a dwelling unit within a class A multiple dwelling or private dwelling in which a battery-operated smoke detecting device, carbon monoxide detecting device or natural gas detecting device is newly installed, or installed to replace a device that has exceeded the manufacturer's useful life or that has been lost or damaged by such occupant or installed as a result of such occupant's failure to maintain such device, shall reimburse the owner for the cost of providing and installing such device an amount not to exceed (i) $25 for each smoke detecting device, carbon monoxide detecting device or natural gas detecting device, (ii) $50 for each combined smoke and carbon monoxide detecting device, combined smoke and natural gas detecting device or combined carbon monoxide and natural gas detecting device and (iii) $75 for each combined smoke, carbon monoxide and natural gas detecting device.", [(43, 25, false)]),
            ("3", "27-2063", "e.In a class A multiple dwelling, a general toilet room containing more than one water closet is prohibited, unless such water closets are supplementary to the facilities required for each apartment, or serve the nonresidential portions of the premises.", [(7, 25, true)]),
            ("5", "27-2140", "2.If the department has not revoked or extended the order pursuant to subdivision b of section 27-2142 of this article, where such dwelling is a class B multiple dwelling or a class A multiple dwelling used for single room occupancy pursuant to section two hundred forty-eight of the multiple dwelling law, the owner of such dwelling shall be subject to a civil penalty of five thousand dollars for each dwelling unit which is included in said order. The fine shall be recoverable by the department by civil action in a court of appropriate jurisdiction. Such action must be commenced or notice of pendency filed within one year of the effective date of the vacate order.", [(176, 25, true)])
        ]
        XCTAssertEqual(cases.count, 27)
        var accepted = 0
        var excluded = 0
        for (chapter, section, paragraph, ranges) in cases {
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json", codeSectionID: 5, chapterNumber: chapter, sectionNumber: section)
            let matcher = ReaderDefinitionMatcher(entries: proposed.entries(for: context), sectionNumber: section)
            let baseline = ReaderDefinitionMatcher(entries: originalRegistry.entries(for: context).filter { $0.id != candidate.id && $0.id != local.id }, sectionNumber: section)
            let decorated = matcher.decorating(NSAttributedString(string: paragraph))
            let before = baseline.decorating(NSAttributedString(string: paragraph))
            XCTAssertEqual(decorated.string, paragraph)
            for (offset, length, generalExpected) in ranges {
                let isLocalOperative = section == "27-2045" && ranges.count == 1
                let expected = generalExpected || isLocalOperative
                let phrase = (paragraph as NSString).substring(with: NSRange(location: offset, length: length)).lowercased()
                XCTAssertTrue(["class a multiple dwelling", "class a multiple dwellings"].contains(phrase))
                for index in offset..<(offset + length) {
                    let url = decorated.attribute(.link, at: index, effectiveRange: nil) as? URL
                    let ids = Set(url.map { matcher.definitions(for: $0).map(\.id) } ?? [])
                    XCTAssertEqual(ids.contains(candidate.id), expected, "\(section) offset \(index)")
                    XCTAssertEqual(ids.contains(local.id), isLocalOperative, "Local companion \(section) offset \(index)")
                }
                if expected { accepted += 1 } else { excluded += 1 }
            }
            // Other definitions must remain unchanged across the entire paragraph.
            for index in 0..<decorated.length {
                func ids(_ text: NSAttributedString, _ using: ReaderDefinitionMatcher) -> Set<String> {
                    guard let url = text.attribute(.link, at: index, effectiveRange: nil) as? URL else { return [] }
                    return Set(using.definitions(for: url).map(\.id).filter { $0 != candidate.id && $0 != local.id })
                }
                XCTAssertEqual(ids(decorated, matcher), ids(before, baseline), "Other native matches changed: \(section) offset \(index)")
            }
        }
        XCTAssertEqual(accepted, 28)
        XCTAssertEqual(excluded, 9)
        for context in [
            ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json", codeSectionID: 1, chapterNumber: "2", sectionNumber: "27-2043"),
            ReaderDefinitionContext(versionFileName: "CodeContent/2022/bundle.json", codeSectionID: 5, chapterNumber: "2", sectionNumber: "27-2043"),
            ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json", codeSectionID: 5, chapterNumber: "4", sectionNumber: "27-2043"),
            ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json", codeSectionID: 5, chapterNumber: "2", sectionNumber: nil)
        ] {
            XCTAssertFalse(proposed.entries(for: context).contains { $0.id == candidate.id })
        }
    }

    func testHousingHarassmentPreservesCompleteSourceAndAllOccurrenceBoundaries() throws {
        let registry = try registry()
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2026-enacted-administrative-code" && $0.codeSectionID == 5 && $0.definitionChapter == "1" })
        let entry = try XCTUnwrap(book.entries.first { $0.term == "Harassment" })
        XCTAssertEqual(entry.id, "e7eabb36ef1f70ffd848")
        XCTAssertEqual(entry.aliases, [])
        XCTAssertEqual(entry.text.utf16.count, 11330)
        XCTAssertEqual(entry.text.components(separatedBy: "\n\n").count, 45)
        XCTAssertEqual(SHA256.hash(data: Data(entry.text.utf8)).map { String(format: "%02x", $0) }.joined(), "3c926c779378f57def8911099e20fd710e9c1a384e0ca512aff2db98277ae415")
        XCTAssertEqual(entry.source.file, "2026-enacted-administrative-code/chapters/30000077.html")
        XCTAssertEqual(entry.source.anchor, "section-31001849")
        XCTAssertEqual(entry.source.sectionNumber, "27-2004")
        // All 125 source occurrences in complete paragraphs; nested definitions,
        // local meanings, certification compounds and mixed scope remain plain.
        let cases: [(String, String, String, [(Int, Int, Bool)])] = [
            ("1", "27-2004", "48.Except where otherwise provided, the term \"harassment\" shall mean any act or omission by or on behalf of an owner that (i) causes or is intended to cause any person lawfully entitled to occupancy of a dwelling unit to vacate such dwelling unit or to surrender or waive any rights in relation to such occupancy, and (ii) includes one or more of the following acts or omissions, provided that there shall be a rebuttable presumption that such acts or omissions were intended to cause such person to vacate such dwelling unit or to surrender or waive any rights in relation to such occupancy, except that such presumption shall not apply to such acts or omissions with respect to a private dwelling, as defined in paragraph six of subdivision a of section 27-2004:", [(46, 10, false)]),
            ("4", "27-2093", "a.For the purposes of this section, \"harassment\" shall mean any conduct by or on behalf of an owner of a single room occupancy multiple dwelling that includes:", [(37, 10, false)]),
            ("4", "27-2093", "c.The commissioner shall certify whether there has been no harassment of the lawful occupants of a single room occupancy multiple dwelling, as such term is defined in section 27-198 of article nineteen of subchapter one of the building code, during the thirty-six month period prior to the date of the submission of an application for a certification of no harassment by an owner of such multiple dwelling. With respect to an application for a certification of no harassment which is submitted pursuant to paragraph three of subdivision b of section 27-198 of article nineteen of subchapter one of the building code, the date of submission of such application shall be deemed to be the date of submission of an application for plan approval.", [(59, 10, false), (357, 10, false), (464, 10, false)]),
            ("4", "27-2093", "d.An application for certification of no harassment shall be in such form and shall contain such information and provisions as shall be prescribed by the commissioner including, but not limited to, consent by the applicant to access to the premises by governmental agencies, and shall be determined in accordance with the following procedure:", [(41, 10, false)]),
            ("4", "27-2093", "(1)Upon the receipt of an application for a certification of no harassment, the commissioner shall publish notice in such publication as the commissioner deems appropriate for a period of seven consecutive days, shall mail notice to the owner of record, such occupants as the department shall identify, such other interested persons as the department shall identify, the local community board and appropriate government agencies and shall post notice in a conspicuous place on the premises of the multiple dwelling for which the certification is sought.", [(64, 10, false)]),
            ("4", "27-2093", "(d)in plain language, a description of conduct constituting harassment; and", [(60, 10, false)]),
            ("4", "27-2093", "(3)Upon the expiration of such thirty day comment period, the commissioner may (i) determine that no harassment has occurred within the stated period of time and forthwith grant such certification, (ii) determine that a waiver of certification may be granted pursuant to subdivision e of this section and forthwith grant such waiver, or (iii) deny such certification without a prior hearing if there has been a finding by the office of rent control, the conciliation and appeals board or any court having jurisdiction that there has been harassment, unlawful eviction or arson by or on behalf of the owner at the multiple dwelling for which certification is sought during the stated period of time; or (iv) where there has been no prior determination of harassment, unlawful eviction or arson by or on behalf of the owner, provide that a hearing be held in the manner provided in section 27-2092 of this article if the commissioner has reasonable cause to believe that harassment has occurred within such stated period of time and that a waiver of certification may not be granted. At such hearing, the owner of the multiple dwelling for which such certification is sought, shall have the opportunity to be heard by the commissioner or a designee prior to the granting or denial of certification or of a waiver thereof. Notice of such hearing shall be given to the applicant and to other interested parties, governmental agencies and local community board in the manner to be prescribed by rules and regulations of the commissioner. Within forty-five days after such hearing, the commissioner shall either grant or deny such certification or waiver thereof.", [(101, 10, false), (538, 10, false), (754, 10, false), (969, 10, false)]),
            ("4", "27-2093", "(5)Neither such certification nor a waiver thereof shall be granted unless the applicant submits a sworn statement, in such form as the commissioner shall prescribe, by all the owners of the multiple dwelling representing that there will be no harassment of the occupants of such multiple dwelling by or on behalf of such owners. The corporation counsel may institute any action or proceeding in any court of competent jurisdiction that may be appropriate or necessary for the enforcement of this representation and agreement. Nothing contained herein shall preclude an occupant of such multiple dwelling from applying on his or her own behalf for similar relief.", [(244, 10, false)]),
            ("4", "27-2093", "e.The commissioner may grant a waiver of certification of no harassment although the commissioner determines that harassment has occurred at the multiple dwelling for which such certification is sought during the thirty-six month period prior to the date of the submission of an application for a certification of no harassment if the commissioner finds that:", [(61, 10, false), (114, 10, false), (317, 10, false)]),
            ("4", "27-2093", "(b)such owner was not the owner of such multiple dwelling during any period of time in which such harassment occurred and did not at such multiple dwelling (i) otherwise engage or participate in such harassment; or (ii) with intent that harassment be performed, agree with one or more persons to engage in or cause the performance of harassment; or (iii) with intent that another person engage in conduct constituting harassment, solicit, request, command, importune or otherwise attempt to cause such person to engage in conduct constituting harassment; and", [(98, 10, false), (200, 10, false), (237, 10, false), (334, 10, false), (418, 10, false), (543, 10, false)]),
            ("4", "27-2093", "(2)the owner acquired the multiple dwelling by sale pursuant to foreclosure of a mortgage or pursuant to a deed in lieu of foreclosure of a mortgage; provided, however, that such conveyance was a bona fide transaction for the purpose of enforcing the debt and not intended to evade the provisions of this section and either (i) a certification of no harassment or waiver thereof was granted with respect to such multiple dwelling within a sixty day period prior to the date of the recording of such mortgage and no suspension or rescission thereof was recorded prior to such date; or (ii) such mortgage was recorded prior to May fifth, nineteen hundred eighty-three, or, if such owner is a banking organization as defined in section two of the banking law, a national banking association, a federal savings and loan association, the mortgage facilities corporation, savings banks life insurance fund, the savings banks retirement system, an authorized insurer as defined in section four of the insurance law, or a trust company or other corporation organized under the laws of this state all the capital stock of which is owned by at least twenty savings banks or by at least twenty savings and loan associations or a subsidiary corporation all of the capital stock of which is owned by such trust company or other corporation, a commitment for such mortgage was made prior to May fifth, nineteen hundred eighty-three.", [(350, 10, false)]),
            ("4", "27-2093", "(3)In determining whether such transaction was bona fide, the commissioner may consider whether at such multiple dwelling or any other such multiple dwelling such owner did (i) otherwise engage or participate in harassment; or (ii) with intent that harassment be performed, agree with one or more persons to engage in or cause the performance of harassment; or (iii) with intent that another person engage in conduct constituting harassment, solicit, request, command, importune or otherwise attempt to cause such person to engage in conduct constituting harassment. The commissioner may also consider the relationship between the parties to the transaction.", [(212, 10, false), (249, 10, false), (346, 10, false), (430, 10, false), (555, 10, false)]),
            ("4", "27-2093", "f.(1)The commissioner may rescind a certification of no harassment or a waiver thereof granted with respect to the alteration or demolition of a multiple dwelling if the commissioner finds that harassment has occurred at the multiple dwelling with respect to which such certification or waiver thereof was issued after the period of time covered by such certification but prior to the commencement of substantial work pursuant to an alteration permit or demolition permit issued on the basis of such certification or waiver thereof.", [(56, 10, false), (194, 10, false)]),
            ("4", "27-2093", "(2)If the commissioner has reasonable cause to believe that such harassment has occurred, the commissioner shall suspend the certification of no harassment or waiver thereof and upon the request of the commissioner, the commissioner of buildings shall not approve any plans or issue an alteration or demolition permit with respect to the alteration or demolition of such multiple dwelling or, if such plans have been approved and an alteration or demolition permit has been issued with respect to such alteration or demolition, issue a stop-work notice and order pursuant to section 27-227 of article twenty-four of subchapter one of the building code. Notice of such suspension shall be mailed to the owner of record of such multiple dwelling and shall be filed with the city register.", [(65, 10, false), (145, 10, false)]),
            ("4", "27-2093", "(3)As soon as reasonably possible, but not later than thirty days after such suspension, the commissioner shall hold a hearing in the manner provided in section 27-2092 of this article upon appropriate notice and shall determine whether to rescind such certification; provided, however, that if, prior to the commencement of substantial work, the owner has been found by the office of rent control, the conciliation and appeals board or any court having jurisdiction, to have engaged in harassment, unlawful eviction or arson at the multiple dwelling, the commissioner may rescind such certification without holding a hearing. At such hearing the owner shall have an opportunity to be heard by the commissioner or a designee of the commissioner.", [(487, 10, false)]),
            ("4", "27-2093", "(g)For the purpose of any subsequent certification proceeding with respect to such multiple dwelling pursuant to this section, the granting of a certification of no harassment or a waiver thereof for any period of time shall be conclusive proof only for the purposes of this section that either no harassment occurred within the time period covered by such certification or that the waiver of such certification for such period of time was appropriate.", [(165, 10, false), (298, 10, false)]),
            ("4", "27-2093.1", "Building qualification index. The term \"building qualification index\" means an index created by the department and promulgated in rules to evaluate prospective pilot program buildings for distress based on the department's records of open and closed hazardous and immediately hazardous violations of the housing maintenance code, records of paid and unpaid liens for expenses incurred by the department for the repair or elimination of dangerous conditions under the emergency repair program, change of ownership or any other factor that reasonably indicates distress and would qualify such building for the certification of no harassment pilot program as determined by the department.", [(628, 10, false)]),
            ("4", "27-2093.1", "Certification of no harassment. The term \"certification of no harassment\" means a certification by the department that no harassment of any lawful occupants of a pilot program building occurred during the 60 month period prior to the filing of an application for such certification pursuant to this section.", [(20, 10, false), (62, 10, false), (122, 10, false)]),
            ("4", "27-2093.1", "Harassment. The term \"harassment\" has the meaning set forth in subdivision 48 of section 27-2004.", [(0, 10, false), (22, 10, false)]),
            ("4", "27-2093.1", "(1)is subject to any other provision of law or rules, including the zoning resolution, that requires a certification of no harassment as a condition to obtaining approval of construction documents or an initial or reinstated permit in connection therewith from the department of buildings;", [(123, 10, false)]),
            ("4", "27-2093.1", "(3)contains dwelling units that are required to be and actually are restricted based on income pursuant to an agreement pursuant to the mandatory inclusionary housing program or the voluntary inclusionary housing program and the income-restricted units that are required pursuant to such agreement are occupied at the time of application for a certification of no harassment;", [(364, 10, false)]),
            ("4", "27-2093.1", "Tenant harassment prevention task force. The term \"tenant harassment prevention task force\" or \"task force\" means representatives of city and state agencies that combine to combat tenant harassment through coordinated enforcement actions.", [(7, 10, false), (58, 10, false), (187, 10, false)]),
            ("4", "27-2093.1", "(3)Buildings where there has been a final determination by New York state homes and community renewal or any court having jurisdiction that one or more acts of harassment were committed at such building within the 60 months prior to the effective date of the local law that added this section or on or after the effective date of the local law that added this section. The department shall establish a method of identifying buildings where there have been adjudications of harassment after the effective date of the local law that added this section, and may request the cooperation of the tenant harassment prevention task force to establish and effectuate such method. The department shall add a building to the pilot program list within 30 days after it is identified in accordance with such method; and", [(160, 10, true), (473, 10, true), (597, 10, false)]),
            ("4", "27-2093.1", "c. Certification of no harassment required.", [(23, 10, false)]),
            ("4", "27-2093.1", "(1)In accordance with article 505 of chapter 5 of title 28, a pilot program building shall be required to obtain a certification of no harassment or waiver of such certification as a condition to obtaining approval of construction documents or an initial or reinstated permit in connection therewith by the department of buildings for any covered categories of work.", [(135, 10, false)]),
            ("4", "27-2093.1", "(2)Except as otherwise provided in this section, if a certification of no harassment is denied no such approval or permit shall be issued by the department of buildings for 60 months after such denial.", [(74, 10, false)]),
            ("4", "27-2093.1", "(1)An application for a certification of no harassment shall be in such form and shall contain such information as shall be prescribed by the department.", [(44, 10, false)]),
            ("4", "27-2093.1", "(2)Upon the receipt of an application for a certification of no harassment, the department shall publish notice in a publication of general circulation for a period of seven consecutive days, shall mail notice to the owner at the address provided on the application and the address provided in the last registration with the department, as well as to the owner who appears on the last deed recorded on the records of the department of finance, such occupants as the department shall identify, any community group designated by the department to survey the building, such other interested persons as the department shall identify, the local community board, city council member representing the district in which such building is situated, and appropriate government agencies, and shall post notice in a conspicuous place at the pilot program building for which the certification of no harassment is sought.", [(64, 10, false), (885, 10, false)]),
            ("4", "27-2093.1", "(iv)the period of time covered by the inquiry, which shall be 60 months prior to the filing of the application for a certificate of no harassment pursuant to this section;", [(135, 10, false)]),
            ("4", "27-2093.1", "(v)a description of conduct constituting harassment; and", [(41, 10, true)]),
            ("4", "27-2093.1", "(4)The department may designate a community group to conduct a survey of the occupants of the pilot program building with respect to harassment in the pilot program building and to report its findings to the department. The community group shall provide a copy of the notice required by this subdivision to occupants. Based upon the findings of such community group or the department's review of records and other data, the department may determine that it is necessary to conduct a further investigation.", [(133, 10, true)]),
            ("4", "27-2093.1", "(A)determine that no harassment has occurred within the stated period of time and forthwith grant such certification of no harassment.", [(21, 10, true), (123, 10, false)]),
            ("4", "27-2093.1", "(B)deny a certification of no harassment without a hearing if there has been a finding by New York state homes and community renewal or any court having jurisdiction that there has been harassment, unlawful eviction, or arson by or on behalf of the owner during the stated period of time; or", [(30, 10, false), (186, 10, true)]),
            ("4", "27-2093.1", "(C)where there has been no prior determination of harassment, unlawful eviction, or arson by or on behalf of the owner, provide that a hearing be held at the office of administrative trials and hearings if the department has reasonable cause to believe that harassment has occurred within such stated period of time. The owner of the pilot program building for which a certification of no harassment is sought shall have the opportunity to be heard at such hearing prior to the granting or denial of such certification. The department may receive testimony from tenants, community groups and any other interested parties. Notice of such hearing shall be given to the applicant in the manner prescribed by the office of administrative trials and hearings. Within 45 days after the office of administrative trials and hearings issues a report and recommendation, the department shall either grant or deny such certification of no harassment.", [(50, 10, true), (258, 10, true), (389, 10, false), (928, 10, false)]),
            ("4", "27-2093.1", "(6)If a certification of no harassment is denied, notice of such denial accompanied by written findings indicating the grounds for such denial shall be mailed to the applicant and owner of record and shall be filed in the office of the city register or the Richmond county clerk.", [(28, 10, false)]),
            ("4", "27-2093.1", "(7)A final determination on an application for a certification of no harassment shall be subject to review pursuant to article 78 of the civil practice law and rules.", [(69, 10, false)]),
            ("4", "27-2093.1", "(8)Where the department has denied or rescinded a certification of no harassment for a pilot program building the department of buildings shall not approve construction documents or issue or renew permits for covered categories of work in such building for a period of 60 months after such denial or rescission unless the owner enters into an agreement with the department to cure the record of harassment in accordance with subdivision e.", [(70, 10, false), (395, 10, true)]),
            ("4", "27-2093.1", "(9)Before a certification of no harassment may be granted, an applicant shall submit a sworn statement, in such form as the department shall prescribe, by all the owners of the pilot program building representing that there will be no harassment of the occupants of such building by or on behalf of such owners. The corporation counsel may institute any action or proceeding in any court of competent jurisdiction that may be appropriate or necessary for the enforcement of this representation and agreement. Nothing contained herein shall preclude an occupant of such pilot program building from applying on his or her own behalf for similar relief.", [(32, 10, false), (235, 10, true)]),
            ("4", "27-2093.1", "(10)Where the department of buildings issues a stop-work notice or order or rescinds an approval of construction documents at the request of the department pursuant to section 28-505.8 for work without a permit or the required certification of no harassment or the department denies a certification of no harassment pursuant to subparagraph (C) of paragraph (5) of this subdivision, such stop-work notice, rescission or denial shall be deemed to be a per se finding of harassment in violation of subdivision d of section 27-2005, and the certification of no harassment shall be denied or rescinded, as applicable, and the building shall be restored to its legal configuration prior to commencement of such work.", [(247, 10, false), (305, 10, false), (469, 10, true), (558, 10, false)]),
            ("4", "27-2093.1", "(1)An agreement to cure the record of harassment at a pilot program building shall require the owner to engage in or provide for, through an entity identified by the department as capable of developing new affordable housing in the same community district as the pilot program building, the construction of floor area of low income housing, either within the pilot program building, in a new building at the same site as the pilot program building or such same community district, in accordance with rules promulgated by the department, provided that such owner shall construct or provide within such building or community district no less than the greater of: (i) 25 percent of the total residential floor area of such pilot program building undergoing covered work in which harassment has occurred, or (ii) 20 percent of the total floor area of any new or pilot program building undergoing covered work on the lot containing the pilot program building subject to such agreement.", [(38, 10, true), (776, 10, true)]),
            ("4", "27-2093.1", "(3)The department shall promulgate rules providing for the administration and enforcement of such an agreement, and shall establish criteria for such an agreement to ensure the effective implementation thereof. Such rules shall include a requirement that lawful tenants who resided in the pilot program building during the 60 month period prior to the determination to deny the certification of no harassment or prior to the rescission of a certification of no harassment shall have priority in the allocation of low income units constructed by the owner within the pilot program building or in a new building at the same site as the pilot program building if they otherwise qualify for such units.", [(398, 10, false), (461, 10, false)]),
            ("4", "27-2093.1", "(1)The department may rescind a certification of no harassment that was granted for a pilot program building if it finds that harassment has occurred at such building while such certification was in effect, as described by this subdivision.", [(52, 10, false), (126, 10, true)]),
            ("4", "27-2093.1", "(2)If the department has reasonable cause to believe that harassment has occurred during the effective period of a certification of no harassment, the commissioner shall suspend the certification of no harassment for the pilot program building. Upon the request of the department, the department of buildings shall not approve any construction documents or issue an initial or reinstated permit in connection with covered categories of work or, if such documents have been approved or such permit has been issued, issue a stop-work notice and order pursuant to section 28-505.6. Notice of such a suspension of a certification of no harassment shall be mailed to the applicant, the owner of record of such pilot program building and known tenants of such building and shall be filed with the city register or Richmond county clerk.", [(58, 10, true), (135, 10, false), (202, 10, false), (632, 10, false)]),
            ("4", "27-2093.1", "(3)As soon as reasonably possible after a request for a hearing by an owner who has received a notice of suspension, but not later than 30 days after such suspension, the department shall commence a proceeding at the office of administrative trials and hearings by filing the required pleadings. At the hearing, the owner of a pilot program building for which a certification of no harassment has been suspended shall have the opportunity to be heard. Notice of such hearing shall be given to the applicant, such other persons and known tenants of such building in the manner prescribed by the office of administrative trials and hearings. The department may receive testimony from such other persons and known tenants of such building. The department shall determine whether to rescind the certification of no harassment within 45 days of receiving the report and recommendation from the office of administrative trials and hearings.", [(382, 10, false), (811, 10, false)]),
            ("4", "27-2093.1", "(4)If the owner has been found by New York state homes and community renewal or any court having jurisdiction to have engaged in harassment, unlawful eviction, or arson at the pilot program building after the certification of no harassment was granted, the department may determine whether to rescind such certification without commencing a proceeding at the office of administrative trials and hearings.", [(129, 10, true), (229, 10, false)]),
            ("4", "27-2093.1", "(5)If the department determines not to rescind such certification of no harassment, the department shall notify the department of buildings of such determination and any stop work notice and order issued by the department of buildings pursuant to section 28-505.6 shall be vacated immediately. Notice of such determination shall be mailed to the owner of record of such pilot program building, the known tenants of such building and filed with the city register or the Richmond county clerk.", [(72, 10, false)]),
            ("4", "27-2093.1", "(6)If the department determines that such certification of no harassment shall be rescinded, notice of such determination accompanied by written findings indicating the grounds for such determination shall be provided to the department of buildings and shall be mailed to the owner of record of such pilot program building and filed with the city register or the Richmond county clerk. Such determination shall be subject to review pursuant to article 78 of the civil practice law and rules.", [(62, 10, false)]),
            ("4", "27-2093.1", "g.For the purpose of any subsequent proceeding with respect to a pilot program building, the granting of a certification of no harassment or a waiver thereof for any period of time shall be conclusive proof only for the purposes of this section that no harassment occurred within the time period covered by such certification or that the waiver of such certification for such time period was appropriate.", [(127, 10, false), (253, 10, true)]),
            ("4", "27-2093.1", "h. Fees. The department is authorized to establish by rule reasonable fees from applicants for the administrative expenses incurred by the department for issuing the certification of no harassment pursuant to this section, including costs for publication and notices.", [(186, 10, false)]),
            ("4", "27-2093.1", "i. Waiver. The commissioner may grant a waiver of certification of no harassment although the commissioner determines that harassment has occurred at the pilot program building for which such certification is sought during the 60 month period prior to the date of the submission of an application for a certification of no harassment if the commissioner finds that:", [(70, 10, false), (123, 10, true), (323, 10, false)]),
            ("4", "27-2093.1", "(B)such owner was not the owner of such multiple dwelling during any period of time in which such harassment occurred and did not at such pilot program building (i) otherwise engage or participate in such harassment; or (ii) with intent that harassment be performed, agree with one or more persons to engage in or cause the performance of harassment; or (iii) with intent that another person engage in conduct constituting harassment, solicit, request, command, importune or otherwise attempt to cause such person to engage in conduct constituting harassment; and", [(98, 10, true), (205, 10, true), (242, 10, true), (339, 10, true), (423, 10, true), (548, 10, true)]),
            ("4", "27-2093.1", "(A)a certification of no harassment or waiver thereof was granted with respect to such multiple dwelling within a 60 day period prior to the date of the recording of such mortgage and no suspension or rescission thereof was recorded prior to such date; or", [(25, 10, false)]),
            ("4", "27-2093.1", "(3)In determining whether a transaction described in this subdivision was bona fide, the commissioner may consider whether at such pilot project building or any other multiple dwelling such owner did (i) otherwise engage or participate in harassment; or (ii) with intent that harassment be performed, agree with one or more persons to engage in or cause the performance of harassment; or (iii) with intent that another person engage in conduct constituting harassment, solicit, request, command, importune or otherwise attempt to cause such person to engage in conduct constituting harassment. The commissioner may also consider the relationship between the parties to the transaction.", [(239, 10, true), (276, 10, true), (373, 10, true), (457, 10, true), (582, 10, true)]),
            ("4", "27-2109.2", "The department shall maintain through the department's website a publicly accessible electronic interface that reports portfolio information based on the name of a property owner. The report shall be based on the last valid information registered with the department pursuant to section 27-2097. Such report shall include (i) the address of each registered property owned by such registered owner; (ii) the current number of outstanding violations issued by the department, disaggregated by class, for each property; (iii) the number of findings of harassment currently on record with the department; (iv) the number and types of departmental orders pending on each property; (v) the number of violations issued by the department of buildings pursuant to sections 28-207.2.6 or 28-213.1.2 for each property, including the status of each violation and the date each violation was issued; (vi) findings from the appropriate state agency of rent overcharges against a property, including the reasons provided by the owner for such overcharge, if available, or why such findings could not be included; and (vii) findings from the appropriate state agency indicating illegal removal from rent-regulation, if available, or why such findings could not be included. The department may provide the aggregate data used to create such website to the public advocate upon request in a form that permits automated processing and downloading.", [(549, 10, false)]),
            ("4", "27-2109.52", "b.The department shall promulgate by rule the criteria for inclusion of a multiple dwelling on the speculation watch list established pursuant to subdivision a. Such rules shall define a qualified transaction for purposes of analyzing capitalization rate, and may also include, but need not be limited to, establishing the amount or ratio per dwelling unit of open hazardous and immediately hazardous violations, the amount or ratio per dwelling unit of paid or unpaid emergency repair charges, and the number of dwelling units, for purposes of including a multiple dwelling on the speculation watch list. The department may also promulgate by rule the criteria for removal of a multiple dwelling from the speculation watch list in instances where the department's analysis of the multiple dwelling has changed, or the multiple dwelling has entered into a regulatory agreement with the department requiring the operation of such building as affordable housing or the stabilization of rents in such building, or the multiple dwelling has obtained a certification of no harassment from the department.", [(1068, 10, false)]),
            ("5", "27-2115", "(h)(1)Should the department fail to issue a notice of violation upon the request of a lawful occupant or group of lawful occupants within thirty days of the date of such request, or if there is a notice of violation outstanding respecting the premises in which the lawful occupant or group of lawful occupants resides, or, if there is a claim of harassment pursuant to subdivision d of section 27-2005 of this chapter, the lawful occupant or any group of lawful occupants, may individually or jointly apply to the housing part for an order directing the owner and the department to appear before the court. Such order shall be issued at the discretion of the court for good cause shown, and shall be served as the court may direct. If the court finds a condition constituting a violation exists, it shall direct the owner to correct the violation and, upon failure to do so within the time set for certifying the correction of such violation pursuant to subdivision (c) of this section, it shall impose a penalty in accordance with subdivision (a) of this section. Nothing in this section shall preclude any person from seeking relief pursuant to any other applicable provision of law.", [(346, 10, true)]),
            ("5", "27-2115", "(2)(i)Notwithstanding the provisions of paragraph one of this subdivision, where one or more allegations of harassment pursuant to subparagraphs b, c and g of paragraph 48 of subdivision a of section 27-2004 of this chapter is made, to the extent that any such allegation is based on physical conditions of a dwelling or dwelling unit, such allegation must be based at least in part on one or more violations of record issued by the department or any other agency. Where any allegation of harassment is based on more than one physical condition, the existence of at least one violation of record with respect to any such physical condition shall be deemed sufficient to meet the requirements of this paragraph.", [(108, 10, true), (489, 10, true)]),
            ("5", "27-2115", "(ii)The provisions of subparagraph i of this paragraph shall apply to any counterclaim or defense presented by a tenant in any proceeding in the housing part of the civil court if such counterclaim or defense is based on one or more allegations of harassment. In the event there is no violation of record with respect to at least one physical condition alleged by such tenant such counterclaim or defense shall be dismissed without prejudice.", [(248, 10, true)]),
            ("5", "27-2115", "(3)An owner may seek an order by the court enjoining a tenant from initiating any further judicial proceedings against such owner pursuant to this section claiming harassment without prior leave of the court if (i) within a ten-year period such tenant has initiated two judicial proceedings pursuant to this section against such owner claiming harassment that have been dismissed on the merits and (ii) a third or subsequent proceeding initiated by such tenant against such owner pursuant to this section claiming harassment during such ten-year period is determined at the time of its adjudication to be frivolous. Except for an order on consent such order may be sought by such owner simultaneously with the adjudication of such third or subsequent judicial proceeding.", [(164, 10, true), (344, 10, true), (514, 10, true)]),
            ("5", "27-2115", "(4)Where the court determines that a claim of harassment by a tenant against an owner is so lacking in merit as to be frivolous, the court may award attorneys fees to such owner in an amount to be determined by the court.", [(46, 10, true)]),
            ("5", "27-2115", "(7)A court of competent jurisdiction may find that acts of harassment that caused the issuance of a determination by the department denying a certification of no harassment pursuant to section 27-2093 or section 27-2093.1 of this code constitute conduct in violation of subdivision d of section 27-2005 by the applicant for such certification where such applicant was the owner of record when such acts of harassment occurred. Notwithstanding subdivision (o) of this section, as added by local law number 148 for the year 2017, the court upon such finding shall, in addition to any other relief such court determines to be appropriate, award to each lawful occupant of a dwelling unit that was subject to such harassment $5,000 per dwelling unit, plus reasonable attorneys' fees and costs.", [(59, 10, false), (162, 10, false), (406, 10, false), (710, 10, false)]),
            ("5", "27-2120", "b.Any tenant, or person or group of persons lawfully entitled to occupancy may individually or jointly apply to the housing part of the civil court for an order restraining the owner of the property from engaging in harassment. Except for an order on consent, such order may be granted upon or subsequent to a determination that a violation of subdivision d of section 27-2005 of this chapter has occurred.", [(216, 10, true)])
        ]
        var linked = 0
        var rejected = 0
        for (chapter, section, paragraph, ranges) in cases {
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json", codeSectionID: 5, chapterNumber: chapter, sectionNumber: section)
            let matcher = ReaderDefinitionMatcher(entries: registry.entries(for: context), sectionNumber: section)
            let decorated = matcher.decorating(NSAttributedString(string: paragraph))
            XCTAssertEqual(decorated.string, paragraph)
            for (offset, length, expected) in ranges {
                XCTAssertEqual((paragraph as NSString).substring(with: NSRange(location: offset, length: length)).lowercased(), "harassment")
                for index in offset..<(offset + length) {
                    let url = decorated.attribute(.link, at: index, effectiveRange: nil) as? URL
                    let matches = url.map { matcher.definitions(for: $0).contains { $0.id == entry.id } } ?? false
                    XCTAssertEqual(matches, expected, "\(section), offset \(index): \(paragraph)")
                }
                if expected { linked += 1 } else { rejected += 1 }
            }
        }
        XCTAssertEqual(linked, 38)
        XCTAssertEqual(rejected, 87)
    }

    func testHousingFamilyPreservesFullSourceAndAllOccurrenceBoundaries() throws {
        let registry = try registry()
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2026-enacted-administrative-code" && $0.codeSectionID == 5 && $0.definitionChapter == "1" })
        let entry = try XCTUnwrap(book.entries.first { $0.id == "89e60949d0b76dbdfcfe" })
        XCTAssertEqual(entry.term, "Family")
        XCTAssertEqual(entry.aliases, ["families"])
        XCTAssertEqual(entry.applicability, "definition-chapter")
        XCTAssertEqual(entry.applicableSections, [])
        XCTAssertEqual(entry.applicableExactSections, ["27-2076", "27-2078", "27-2083", "27-2085", "27-2086", "27-2089"])
        XCTAssertEqual(entry.source.file, "2026-enacted-administrative-code/chapters/30000077.html")
        XCTAssertEqual(entry.source.anchor, "section-31001849")
        XCTAssertEqual(entry.source.sectionNumber, "27-2004")
        XCTAssertEqual(entry.text.components(separatedBy: "\n\n").count, 13)
        XCTAssertEqual(SHA256.hash(data: Data(entry.text.utf8)).map { String(format: "%02x", $0) }.joined(), "03bc922059f2b4705ba26f5570437f2b2535c4e20733e8506a3b256c7c7cf5b7")
        // Every singular/plural range from all five frozen HMC sources, including
        // complete defining, qualified-occupancy, compound and kinship paragraphs.
        let cases: [(String, String, String, [(Int, Int, Bool)])] = [
            ("1", "27-2004", "4.A family is:", [(4, 6, false)]),
            ("1", "27-2004", "A common household is deemed to exist if every member of the family has access to all parts of the dwelling unit. Lack of access to all parts of the dwelling unit establishes a rebuttable presumption that no common household exists.", [(61, 6, false)]),
            ("1", "27-2004", "6.A private dwelling is any building or structure designed and occupied for residential purposes by not more than two families. Private dwellings shall also be deemed to include a series of one-family or two-family dwelling units each of which faces or is accessible to a legal street or public thoroughfare, if each such dwelling unit is equipped as a separate dwelling unit with all essential services, and if each such unit is arranged so that it may be approved as a legal one-family or two-family dwelling.", [(118, 8, false), (194, 6, false), (208, 6, false), (481, 6, false), (495, 6, false)]),
            ("1", "27-2004", "7.A multiple dwelling is a dwelling which is either rented, leased, let or hired out, to be occupied, or is occupied, as the residence or home of three or more families living independently of each other. A multiple dwelling shall also include residential quarters for members or personnel of any hospital staff which are not located in any building used primarily for hospital use, but any building which was erected, altered or converted prior to July first, nineteen hundred fifty-five, to be occupied by such members or personnel or is so occupied on such date shall not be subject to the requirements of this code only so long as it continues to be so occupied if there are local laws applicable to such building and such building is in compliance with such local laws. A multiple dwelling does not include (i) a hospital, convent, monastery, asylum or public institution; or (ii) a fireproof building used wholly for commercial purposes except for not more than one janitor's apartment and not more than one penthouse occupied by not more than two families. For the purposes of this chapter, multiple dwellings are divided into two classes: \"class A\" and \"class B.\"", [(160, 8, false), (1054, 8, false)]),
            ("1", "27-2004", "8.(a)A class A multiple dwelling is a multiple dwelling that is occupied for permanent residence purposes. This class shall include tenements, flat houses, maisonette apartments, apartment houses, apartment hotels, bachelor apartments, studio apartments, duplex apartments, kitchenette apartments, garden-type maisonette dwelling projects, and all other multiple dwellings except class B multiple dwellings. A class A multiple dwelling shall only be used for permanent residence purposes. For the purposes of this subparagraph, \"permanent residence purposes\" shall consist of occupancy of a dwelling unit by the same natural person or family for thirty consecutive days or more, and a natural person or family so occupying a dwelling unit shall be referred to herein as the permanent occupants of such dwelling unit. The following uses of a dwelling unit by the permanent occupants thereof shall not be deemed to be inconsistent with occupancy of such dwelling unit for permanent residence purposes:", [(635, 6, false), (703, 6, false)]),
            ("1", "27-2004", "(C)Only designated dwelling units on the certified list are used for occupancy for fewer than thirty consecutive days and only by (i) natural persons, other than persons whose only relationship with the college or university is as a student, for whom the college or university has undertaken to provide housing accommodations such as visiting professors and academics, graduate students with research or teaching fellowships, researchers and persons presenting academic papers, interviewing for positions of employment or having other similar business with the college or university, or (ii) natural persons for whom a hospital affiliated with such college or university has undertaken to provide housing accommodations such as patients, patients' families and/or accompanying escorts, medical professionals and healthcare consultants or persons having other similar business with such hospital. A log shall be maintained on the premises of the names and addresses of such persons and the duration and reason for their stay. Such log shall be accessible upon request for inspection by the department and the fire department of such municipality;", [(748, 8, false)]),
            ("1", "27-2004", "9.A class B multiple dwelling is a multiple dwelling which is occupied, as a rule, transiently, as the more or less temporary abode of individuals or families who are lodged with or without meals. This class includes hotels, lodging houses, rooming houses, boarding houses, boarding schools, furnished room houses, lodgings, club houses, and college and school dormitories.", [(150, 8, false)]),
            ("1", "27-2004", "10.A converted dwelling is a dwelling (i) erected before April eighteenth, nineteen hundred twenty-nine, to be occupied by one or two families living independently of each other and subsequently occupied as a multiple dwelling or (ii) a dwelling three stories or less in height erected after April eighteenth, nineteen hundred twenty-nine, to be occupied by one or two families living independently of each other and subsequently occupied by not more than three families in all, with a maximum occupancy of two families on each floor in a two story building and one family on each floor in a three story building. A converted dwelling occupied as a class A multiple dwelling is a class A converted dwelling; every other converted dwelling is a class B converted dwelling.", [(134, 8, false), (369, 8, false), (462, 8, false), (511, 8, false), (566, 6, false)]),
            ("1", "27-2004", "11.A tenement is any building or structure or any portion thereof, erected before April eighteenth, nineteen hundred twenty-nine, which is occupied, wholly or in part, as the residence of three families or more living independently of each other and doing their cooking upon the premises and includes apartment houses, flat houses and all other houses so erected and occupied, except that a tenement shall not be deemed to include any converted dwelling. An old law tenement is a tenement existing before April twelfth, nineteen hundred one, and recorded as such in the tenement house department before April eighteenth, nineteen hundred twenty-nine, except that it shall not be deemed to include any converted dwelling.", [(194, 8, false)]),
            ("1", "27-2004", "14.Apartment shall mean one or more living rooms, arranged to be occupied as a unit separate from all other rooms within a dwelling, with lawful sanitary facilities and a lawful kitchen or kitchenette for the exclusive use of the family residing in such unit.", [(230, 6, false)]),
            ("1", "27-2004", "15.Rooming unit shall mean one or more living rooms arranged to be occupied as a unit separate from all other living rooms, and which does not have both lawful sanitary facilities and lawful cooking facilities for the exclusive use of the family residing in such unit. It may be located either within an apartment or within any class A or class B multiple dwelling. A rooming unit shall not include a living room in a class B hotel or any other dwelling complying with section sixty-seven of the multiple dwelling law and so classified and recorded in the department.", [(239, 6, false)]),
            ("1", "27-2004", "27.Dormitory shall mean a space occupied for sleeping purposes by three or more persons who are not members of a family maintaining a common household in:", [(113, 6, false)]),
            ("1", "27-2004", "46.Summer resort dwelling shall mean a dwelling, located in a summer resort community, which is occupied in whole or in part for living purposes only for a seasonal period of the year between June first and September thirtieth, other than by the family of the owner or the family of a caretaker.", [(246, 6, false), (273, 6, false)]),
            ("1", "27-2004", "(iii)such person was providing care for a family member or a member of such person's household who was diagnosed with COVID-19;", [(42, 6, false)]),
            ("2", "27-2005", "c.The owner of a one- or two-family dwelling shall keep the premises in good repair, and shall be responsible for compliance with the provisions of this code, except to the extent otherwise agreed between such owner and any tenant of such dwelling by lease or other contract in writing, or except insofar as responsibility for compliance with this code is imposed upon the tenant alone.", [(29, 6, false)]),
            ("2", "27-2006", "(1)It is caused by his or her own wilful act or that of a member of his or her family or household, or a guest; or", [(79, 6, false)]),
            ("2", "27-2006", "(2)It is the result of such tenant's gross negligence, neglect or abuse, or the gross negligence, neglect or abuse of a member of his or her family, or household or a guest.", [(141, 6, false)]),
            ("2", "27-2006", "b.The tenant, any member of his or her family or household, or his or her guest shall, with respect to the public parts of the premises, be liable if a violation is caused by such tenant's own wilful act, gross negligence, neglect or abuse.", [(39, 6, false)]),
            ("2", "27-2010", "The owner of a dwelling containing two or more dwelling units, and the occupant of a single family dwelling shall keep the roof, yard, courts and other open spaces clean and free from dirt, filth, garbage or other offensive material.", [(92, 6, false)]),
            ("2", "27-2013", "a.In the public parts of a multiple dwelling, and in a tenant-occupied dwelling unit in a one- or two-family dwelling, the owner shall:", [(102, 6, false)]),
            ("2", "27-2013", "c.The department may require a tenant of a dwelling unit in a multiple dwelling to repaint or re-cover the interior walls and ceilings of such tenant's dwelling unit with wallpaper or other acceptable wall covering if such walls and ceilings become unsanitary at any time within three years from the date of the last refinishing by the owner. However, if the tenant can show, to the satisfaction of the department, that the walls and ceilings have become unsanitary through no act or neglect of his or her own or of such tenant's family or guests, the department may require the owner to repaint or re-cover the same. This subdivision does not relieve the owner from his or her duties under paragraph two of subdivision b of this section.", [(530, 6, false)]),
            ("2", "27-2017.12", "c.The provisions of this article, other than section 27-2017.10, shall not apply to a dwelling unit in a multiple dwelling where (i) title to such multiple dwelling is held by a cooperative housing corporation or such dwelling unit is owned as a condominium unit, and (ii) such dwelling unit is occupied by the shareholder of record on the proprietary lease for such dwelling unit or the owner of record of such condominium unit, as is applicable, or the shareholder's or record owner's family.", [(487, 6, false)]),
            ("2", "27-2023", "The owner and occupants of a one or two-family dwelling shall provide for the regular collection of waste matter from dwelling units and its deposit in the receptacles required by section 27-2021 of this article, and shall not permit ashes or any type of waste matter to accumulate in any part of the premises so as to create a condition which is unsanitary or a fire hazard in the judgment of the department.", [(40, 6, false)]),
            ("2", "27-2028", "Except as otherwise provided in this article, every multiple dwelling and every tenant-occupied one or two-family dwelling shall be provided with heat from a central heating system constructed in accordance with the provisions of the building code and the regulations of the department. A system of gas or electric heating provided for each dwelling unit may, if approved by the department, be utilized in lieu of a central heating system if:", [(107, 6, false)]),
            ("2", "27-2030", "Covered dwelling. The term “covered dwelling” means a multiple dwelling or a tenant-occupied 1- or 2-family dwelling, other than a multiple dwelling utilized for emergency temporary housing by or on behalf of the city.", [(101, 6, false)]),
            ("2", "27-2031", "Except as otherwise provided in this article, every bath, shower, washbasin and sink in any dwelling unit in a multiple dwelling or tenant-occupied one-family or two-family dwelling shall be supplied at all times between the hours of six a.m. and midnight with hot water at a constant minimum temperature of one hundred twenty degrees Fahrenheit from a central source of supply constructed in accordance with the provisions of the building code and the regulations of the department, provided however that baths and showers equipped with balanced-pressure mixing valves, thermostatic mixing valves or combination pressure balancing/thermostatic valves may produce a discharge temperature less than one hundred twenty degrees Fahrenheit but in no event less than one hundred ten degrees Fahrenheit. Gas or electric water heaters may, if approved by the department, be utilized in lieu of a central source of supply of hot water if such heaters:", [(152, 6, false), (166, 6, false)]),
            ("2", "27-2038", "a.Subject to any stricter minimum lighting requirement that may be applicable pursuant to the multiple dwelling law, in every multiple dwelling and tenant-occupied two-family dwelling light from electric lighting fixtures and daylight shall in the aggregate provide an illumination level of no less than one foot-candle, measured at the floor level, throughout all public hallways, stairs, fire stairs, and fire towers at all times of the day and night and throughout common laundry rooms at all times that such rooms are occupied. The owner shall install, position, operate and maintain sufficient electric lighting fixtures to assure that the required illumination level is maintained.", [(168, 6, false)]),
            ("2", "27-2041", "In every dwelling the owner shall provide and maintain a peephole in the entrance door of each dwelling unit. Such peephole shall be located, as prescribed by the department, in such a place that the person in each dwelling unit may view from the inside any person immediately outside the entrance door. However, such peephole need not be installed in any tenant-occupied one- or two-family home where it is possible to see from the inside any person immediately outside the entrance door. This section shall not apply to hotels, apartment hotels, college or school dormitories, or owner-occupied dwelling units in one- and two-family homes.", [(384, 6, false), (628, 6, false)]),
            ("2", "27-2045", "Private dwelling. The term \"private dwelling\" means a dwelling unit in a one-family or two-family home that is occupied by a person or persons other than the owner of such unit or the owner's family.", [(77, 6, false), (91, 6, false), (192, 6, false)]),
            ("2", "27-2056.1", "For the purposes of this article, the term \"multiple dwelling\" includes a private dwelling where at least one dwelling unit within such dwelling is occupied by persons other than the owner of such dwelling or a member of such owner's family, provided, however, that the provisions of this article, other than section 27-2056.14, shall not apply to a dwelling unit that is occupied by such owner or a member of such owner's family.", [(234, 6, false), (423, 6, false)]),
            ("2", "27-2056.15", "c.The provisions of this article, other than section 27-2056.14, shall not apply to a dwelling unit in a multiple dwelling where (i) title to such multiple dwelling is held by a cooperative housing corporation or such dwelling unit is owned as a condominium unit, and (ii) such dwelling unit is occupied by the shareholder of record on the proprietary lease for such dwelling unit or the owner of record of such condominium unit, as is applicable, or the shareholder's or record owner's family.", [(487, 6, false)]),
            ("2", "27-2056.22", "e.The provisions of this article shall not apply to a covered dwelling unit in a covered multiple dwelling where (i) title to such multiple dwelling is held by a cooperative housing corporation or such dwelling unit is owned as a condominium unit, and (ii) such dwelling unit is occupied by the shareholder of record on the proprietary lease for such dwelling unit or the owner of record of such condominium unit, as is applicable, or the shareholder’s or record owner’s family.", [(471, 6, false)]),
            ("3", "27-2062", "(1)A living room in a one- or two-family dwelling constructed after January first, nineteen hundred thirty-eight which meets the minimum room size requirements of article four of this subchapter but does not comply with subdivision a of this section may not be occupied unless it has a single unbroken opening of not less than sixty square feet into an immediately adjoining room. The adjoining room shall have at least one window opening to the outer air and such window shall be not less than one-tenth of the combined floor area of the room.", [(34, 6, false)]),
            ("3", "27-2062", "(2)In a one- or two-family dwelling constructed prior to January first, nineteen hundred thirty-eight, an opening shall be required between a room without a window and an immediately adjoining living room with at least one window. Such opening shall have a minimum size of thirty-two and one-half square feet.", [(20, 6, false)]),
            ("3", "27-2065", "b.Nothing in this section shall require any change to be made in the lighting or ventilation of water closets, bathrooms, or general toilet rooms in any portion of any old law tenement or any converted dwelling if such lighting or ventilation was lawful on July first, nineteen hundred sixty-one and in one or two family dwellings if such lighting or ventilation was lawful on August second, nineteen hundred sixty-seven.", [(314, 6, false)]),
            ("3", "27-2069", "The owner of a one- or two-family dwelling shall provide for the exclusive use of the occupants of each dwelling unit at least one water closet, one washbasin, and one bath or shower. Such facilities shall be located on the same story as each dwelling unit, or on any of the stories to which a dwelling unit extends.", [(27, 6, false)]),
            ("3", "27-2073", "The following requirements shall govern one- and two-family dwellings:", [(53, 6, false)]),
            ("3", "27-2075", "(1)Every person occupying an apartment in a class A or class B multiple dwelling or in a tenant-occupied apartment in a one- or two-family dwelling shall have a livable area of not less than eighty square feet. The maximum number of persons who may occupy any such apartment shall be determined by dividing the total livable floor area of the apartment by eighty square feet. For every two persons who may lawfully occupy an apartment, one child under four may also reside therein, except that a child under four is permitted in an apartment lawfully occupied by one person. No residual floor area of less than eighty square feet shall be counted in determining the maximum permitted occupancy for such apartment. The floor area of a kitchen or kitchenette shall be included in measuring the total liveable floor area of an apartment but the floor area for private halls, foyers, bathrooms or water closets shall be excluded.", [(132, 6, false)]),
            ("3", "27-2076", "b.No rooming unit shall be occupied by a family with a child under the age of sixteen years, except that if a child is born to a family residing in such accommodations, the unlawful occupancy shall not commence until one year after the birth of such child. In any case where such an unlawful occupancy continues for ten days after the service of a notice of violation upon both the tenant and owner, the department may, in addition to all other remedies, institute a proceeding for an injunction pursuant to article four of subchapter five of this chapter to obtain an order requiring that such violation be remedied by eviction or removal of the tenant. The provisions of this subdivision shall not prohibit such occupancy (1) in rooming units operated without profit by an educational, religious or charitable institution of the type described and for the purposes set forth in subdivision a of section 27-2077 of this article, or (2) in a summer resort dwelling.", [(41, 6, true), (129, 6, true)]),
            ("3", "27-2078", "a.A family may rent one or more living rooms in an apartment to not more than two boarders, roomers or lodgers, if every living room in such apartment has free and unobstructed access to each required exit from such apartment as provided in paragraphs (a), (b) and (c) of subdivision four of section two hundred forty-eight or paragraph (a) of subdivision one of section fifty-three of the multiple dwelling law, and if each such boarder, roomer or lodger has access to, and the right to use, at least one water closet, bath or shower and one washbasin as may be required in or for an apartment in this code.", [(4, 6, true)]),
            ("3", "27-2078", "c.A family may rent one or more living rooms in a private dwelling to not more than two boarders, roomers or lodgers, except as otherwise prohibited under the zoning resolution of the city of New York.", [(4, 6, true)]),
            ("3", "27-2083", "f.Except as provided in subdivision g, not more than one apartment, as recorded in the certificate of occupancy, shall be located in the cellar unless the yard is sixty feet or more in depth. Such apartment shall contain no more than five rooms and a bathroom and shall be occupied either by the janitor or a rent-paying tenant, if no member of the family is under the age of sixteen years. No required window in any room of such apartment shall open upon a court less than five feet in width. Every part of the apartment shall be:", [(349, 6, true)]),
            ("3", "27-2085", "f.Not more than one apartment, as recorded either in the certificate of occupancy or legally existing and recorded in the department prior to nineteen hundred twenty-nine, shall be located in the cellar unless the yard is sixty feet or more in depth. Such dwelling unit shall contain no more than five rooms and a bathroom and shall be occupied either by the janitor or a rent-paying tenant if no member of the family is under the age of sixteen years. No required window in any room of such apartment shall open upon a court less than five feet six inches in width. Every part of such dwelling unit shall be located within twenty-five feet of the inner surface of the front or rear wall of the dwelling or shall have a window opening upon a court not less than twelve feet in width.", [(411, 6, true)]),
            ("3", "27-2086", "c.A room in the basement of an old law tenement may be occupied by a family solely in conjunction with their occupancy of the entire story above, if such room has a minimum height of seven feet in every part and is not occupied for sleeping purposes.", [(69, 6, true)]),
            ("3", "27-2087", "(1)No room in the cellar of a one- or two-family dwelling shall be rented except for the rental and use of an ancillary dwelling unit, as defined in section U102.1 of the New York city building code, that is located in a cellar and for which a certificate of occupancy or temporary certificate of occupancy has been issued.", [(42, 6, false)]),
            ("3", "27-2087", "(2)No member of the family or families occupying the one- or two-family dwelling shall use a room in the cellar for sleeping, eating, or cooking purposes, except that a secondary kitchen for accessory cooking may be located in the cellar.", [(20, 6, false), (30, 8, false), (65, 6, false)]),
            ("3", "27-2087", "b. Use of basement by occupants of the dwelling: A room in the basement of a one- or two-family dwelling may be occupied for living purposes by members of the family or families in conjunction with their occupancy of the dwelling if the following conditions are met:", [(89, 6, false), (159, 6, false), (169, 8, false)]),
            ("3", "27-2087", "(1)Such room complies with all of the requirements of this code for rooms which are not located in the cellar or basement; except that the minimum ceiling height required in one family dwellings shall be seven feet.", [(178, 6, false)]),
            ("3", "27-2087", "c. Rental of basement: An apartment, in the basement of a one-family dwelling may be occupied, unless otherwise prohibited under the zoning resolution of the city of New York, if it meets the requirements of subdivision b and all of the following conditions:", [(62, 6, false)]),
            ("3", "27-2087", "(1)Such basement occupancy is limited to one family which, for the purposes of this section, shall not include boarders.", [(45, 6, false)]),
            ("3", "27-2089", "(3)any old law or new law tenement for which no certificate of occupancy has been issued, two or more apartments are being combined to create larger residential units, the total legal number of families within the building is being decreased and the bulk of the building is not being increased.", [(194, 8, true)]),
            ("4", "27-2093.1", "Low income housing. The term \"low income housing\" means dwelling units that, upon initial rental and upon each subsequent rental following a vacancy, is affordable to and restricted to occupancy by individuals or families whose household income does not exceed an average of 50 percent of the area median income, adjusted for family size, at the time that such household initially occupies the dwelling unit, provided that with respect to low income housing units provided pursuant to a cure agreement in accordance with subdivision e of this section, one-third of such low income housing units shall be available at 40 percent of the area median income, one-third of such units shall be available at 50 percent of the area median income and one-third of such units shall be available at 60 percent of the area median income.", [(213, 8, false), (326, 6, false)]),
            ("4", "27-2094", "a.Notwithstanding any other provision of this chapter, the department, its officers or inspectors, shall have no authority to inspect a one- or two-family dwelling, at least one dwelling unit of which is owner-occupied, for violations of this code, unless the department has received a signed complaint relating to conditions in such dwelling or has a warrant for such inspection.", [(148, 6, false)]),
            ("4", "27-2094", "b.The owner of a one- or two-family dwelling who occupies a dwelling unit in such dwelling, may notify the department of such owner-occupancy, without payment of a fee, by filing a form to be prescribed by the department including the following information:", [(29, 6, false)]),
            ("4", "27-2097", "(3)For all one- and two-family dwellings where neither the owner nor any family member occupies the dwelling and thereafter not later than ten days after the date neither the owner nor any family member occupies the dwelling. For purposes of this paragraph, \"family member\" shall mean an owner's spouse, domestic partner, parent, parent-in-law, child, sibling, sibling-in-law, grandparent or grandchild.", [(24, 6, false), (73, 6, false), (189, 6, false), (259, 6, false)]),
            ("4", "27-2098", "(4)If the dwelling is a multiple dwelling or a one- or two-family dwelling where neither the owner nor any family member occupies the dwelling, the number of a telephone within the greater metropolitan area, as identified by the department, where an owner or officer, if the owner is a corporation, or the managing agent may reasonably be expected to be reached at all times. The telephone number contained in the registration statement shall not constitute a public record and shall be accessible only to duly authorized employees or officers of the department and used exclusively by such personnel in connection with an emergency arising on the premises for which the owner is responsible under the provisions of the multiple dwelling law or this code. The department may promulgate regulations to implement the provisions of this paragraph.", [(59, 6, false), (107, 6, false)]),
            ("4", "27-2098", "(5)If the dwelling is a one- or two-family dwelling and neither the owner nor any family member occupies the dwelling, the name and address of a natural person who is over the age of twenty-one years and a resident of the city, designated by the owner to receive service of notices, orders or summonses issued by the department.", [(36, 6, false), (82, 6, false)])
        ]
        var accepted = 0, rejected = 0
        for (chapter, section, paragraph, ranges) in cases {
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json", codeSectionID: 5, chapterNumber: chapter, sectionNumber: section)
            let matcher = ReaderDefinitionMatcher(entries: registry.entries(for: context), sectionNumber: section)
            let decorated = matcher.decorating(NSAttributedString(string: paragraph))
            XCTAssertEqual(decorated.string, paragraph)
            for (offset, length, expected) in ranges {
                for index in offset..<(offset + length) {
                    let url = decorated.attribute(.link, at: index, effectiveRange: nil) as? URL
                    let matches = url.map { matcher.definitions(for: $0).contains { $0.id == entry.id } } ?? false
                    XCTAssertEqual(matches, expected, "\(section), offset \(index): \(paragraph)")
                }
                if expected { accepted += 1 } else { rejected += 1 }
            }
        }
        XCTAssertEqual(accepted, 8)
        XCTAssertEqual(rejected, 76)
        let version = "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json"
        for section in ["27-2076", "27-2078", "27-2083", "27-2085", "27-2086", "27-2089"] {
            let context = ReaderDefinitionContext(versionFileName: version, codeSectionID: 5, chapterNumber: "3", sectionNumber: section)
            XCTAssertTrue(registry.entries(for: context).contains { $0.id == entry.id })
            let descendant = ReaderDefinitionContext(versionFileName: version, codeSectionID: 5, chapterNumber: "3", sectionNumber: section + ".1")
            XCTAssertFalse(registry.entries(for: descendant).contains { $0.id == entry.id })
        }
        for context in [
            ReaderDefinitionContext(versionFileName: version, codeSectionID: 1, chapterNumber: "3", sectionNumber: "27-2076"),
            ReaderDefinitionContext(versionFileName: "CodeContent/2022/bundle.json", codeSectionID: 5, chapterNumber: "3", sectionNumber: "27-2076"),
            ReaderDefinitionContext(versionFileName: version, codeSectionID: 5, chapterNumber: "1", sectionNumber: "27-2004"),
            ReaderDefinitionContext(versionFileName: version, codeSectionID: 5, chapterNumber: "3", sectionNumber: "27-2087"),
            ReaderDefinitionContext(versionFileName: version, codeSectionID: 5, chapterNumber: "3", sectionNumber: nil)
        ] {
            XCTAssertFalse(registry.entries(for: context).contains { $0.id == entry.id })
        }
    }

    func testHousingHotelPreservesActualSourceAndQualifiedBoundaries() throws {
        let registry = try registry()
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2026-enacted-administrative-code" && $0.codeSectionID == 5 && $0.definitionChapter == "1" })
        let entry = try XCTUnwrap(book.entries.first { $0.term == "Hotel" })
        XCTAssertEqual(entry.id, "43ebeca3182a8fe2e536")
        XCTAssertEqual(entry.text, "A hotel is an inn having thirty or more sleeping rooms.")
        XCTAssertEqual(entry.aliases, ["hotels"])
        XCTAssertEqual(entry.source.file, "2026-enacted-administrative-code/chapters/30000077.html")
        XCTAssertEqual(entry.source.anchor, "section-31001849")
        XCTAssertEqual(entry.source.sectionNumber, "27-2004")
        // Complete paragraph inventory: only bare hotels in 27-2041 links.
        // Apartment hotels, exempt luxury hotel, and defining prose stay plain.
        let cases: [(String, String, String, [(Int, Int, Bool)])] = [
            ("1", "27-2004", "8.(a)A class A multiple dwelling is a multiple dwelling that is occupied for permanent residence purposes. This class shall include tenements, flat houses, maisonette apartments, apartment houses, apartment hotels, bachelor apartments, studio apartments, duplex apartments, kitchenette apartments, garden-type maisonette dwelling projects, and all other multiple dwellings except class B multiple dwellings. A class A multiple dwelling shall only be used for permanent residence purposes. For the purposes of this subparagraph, \"permanent residence purposes\" shall consist of occupancy of a dwelling unit by the same natural person or family for thirty consecutive days or more, and a natural person or family so occupying a dwelling unit shall be referred to herein as the permanent occupants of such dwelling unit. The following uses of a dwelling unit by the permanent occupants thereof shall not be deemed to be inconsistent with occupancy of such dwelling unit for permanent residence purposes:", [(207, 6, false)]),
            ("1", "27-2004", "9.A class B multiple dwelling is a multiple dwelling which is occupied, as a rule, transiently, as the more or less temporary abode of individuals or families who are lodged with or without meals. This class includes hotels, lodging houses, rooming houses, boarding houses, boarding schools, furnished room houses, lodgings, club houses, and college and school dormitories.", [(217, 6, false)]),
            ("1", "27-2004", "12.A hotel is an inn having thirty or more sleeping rooms.", [(5, 5, false)]),
            ("1", "27-2004", "15.Rooming unit shall mean one or more living rooms arranged to be occupied as a unit separate from all other living rooms, and which does not have both lawful sanitary facilities and lawful cooking facilities for the exclusive use of the family residing in such unit. It may be located either within an apartment or within any class A or class B multiple dwelling. A rooming unit shall not include a living room in a class B hotel or any other dwelling complying with section sixty-seven of the multiple dwelling law and so classified and recorded in the department.", [(426, 5, false)]),
            ("1", "27-2004", "18.A lodging house is a multiple dwelling, other than a hotel, a rooming house or a furnished room house, in which persons are housed for hire for a single night, or for less than a week at one time, or any part of which is let for any person to sleep in for any term less than a week.", [(56, 5, false)]),
            ("2", "27-2041", "In every dwelling the owner shall provide and maintain a peephole in the entrance door of each dwelling unit. Such peephole shall be located, as prescribed by the department, in such a place that the person in each dwelling unit may view from the inside any person immediately outside the entrance door. However, such peephole need not be installed in any tenant-occupied one- or two-family home where it is possible to see from the inside any person immediately outside the entrance door. This section shall not apply to hotels, apartment hotels, college or school dormitories, or owner-occupied dwelling units in one- and two-family homes.", [(522, 6, true), (540, 6, false)]),
            ("4", "27-2093.1", "(4)is an exempt luxury hotel as defined by the department in rules;", [(23, 5, false)])
        ]
        var linked = 0
        var rejected = 0
        for (chapter, section, paragraph, ranges) in cases {
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json", codeSectionID: 5, chapterNumber: chapter, sectionNumber: section)
            let matcher = ReaderDefinitionMatcher(entries: registry.entries(for: context), sectionNumber: section)
            let decorated = matcher.decorating(NSAttributedString(string: paragraph))
            XCTAssertEqual(decorated.string, paragraph)
            for (offset, length, expected) in ranges {
                for index in offset..<(offset + length) {
                    let url = decorated.attribute(.link, at: index, effectiveRange: nil) as? URL
                    let matches = url.map { matcher.definitions(for: $0).contains { $0.id == entry.id } } ?? false
                    XCTAssertEqual(matches, expected, "\(section), offset \(index): \(paragraph)")
                }
                if expected { linked += 1 } else { rejected += 1 }
            }
        }
        XCTAssertEqual(linked, 1)
        XCTAssertEqual(rejected, 7)
    }

    func testHousingThisCodePreservesActualSourceAndReferenceBoundaries() throws {
        let registry = try registry()
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2026-enacted-administrative-code" && $0.codeSectionID == 5 && $0.definitionChapter == "1" })
        let entry = try XCTUnwrap(book.entries.first { $0.term == "This code" })
        XCTAssertEqual(entry.id, "36ec815a89e5f6032f66")
        XCTAssertEqual(entry.text, "This code shall mean the housing maintenance code.")
        XCTAssertEqual(entry.source.file, "2026-enacted-administrative-code/chapters/30000077.html")
        XCTAssertEqual(entry.source.anchor, "section-31001849")
        XCTAssertEqual(entry.source.sectionNumber, "27-2004")
        // Frozen complete source paragraphs: all seven external references, both inline
        // declarations, all six general-definition uses, and representative positives.
        // The mixed 27-2056.9 paragraph must retain its ordinary HMC reference.
        let cases: [(String, String, String, [(Int, Int, Bool)])] = [
            ("1", "27-2004", "5.\"Person,\" for the purposes of article four of subchapter three of this chapter, means any adult or child over the age of four years. The term \"person\" as used in subchapters four and five of this code shall include the owner, mortgagee or vendee in possession, assignee of rents, receiver, executor, trustee, lessee, agent or any other person, firm or corporation directly or indirectly in control of a dwelling or part thereof. Whenever a multiple dwelling shall have been declared a public nuisance to any extent pursuant to section 27-2114 of article one of subchapter five of this chapter and such declaration shall have been filed as therein provided, the term \"person\" shall be deemed to include, in addition to those mentioned hereinabove, all the officers, directors and persons having an interest in more than ten percent of the issued and outstanding stock of the owner as herein defined, as holder or beneficial owner thereof, if such person be a corporation other than a banking organization as defined in section two of the banking law, a national banking association, a federal savings and loan association, the mortgage facilities corporation, savings banks life insurance fund, the savings banks retirement system, an authorized insurer as defined in section one hundred seven of the insurance law, or a trust company or other corporation organized under the laws of this state all the capital stock of which is owned by at least twenty savings banks or by at least twenty savings and loan associations or a subsidiary corporation all of the capital stock of which is owned by such trust company or other corporation.", [(193, 9, false)]),
            ("1", "27-2004", "7.A multiple dwelling is a dwelling which is either rented, leased, let or hired out, to be occupied, or is occupied, as the residence or home of three or more families living independently of each other. A multiple dwelling shall also include residential quarters for members or personnel of any hospital staff which are not located in any building used primarily for hospital use, but any building which was erected, altered or converted prior to July first, nineteen hundred fifty-five, to be occupied by such members or personnel or is so occupied on such date shall not be subject to the requirements of this code only so long as it continues to be so occupied if there are local laws applicable to such building and such building is in compliance with such local laws. A multiple dwelling does not include (i) a hospital, convent, monastery, asylum or public institution; or (ii) a fireproof building used wholly for commercial purposes except for not more than one janitor's apartment and not more than one penthouse occupied by not more than two families. For the purposes of this chapter, multiple dwellings are divided into two classes: \"class A\" and \"class B.\"", [(609, 9, false)]),
            ("1", "27-2004", "45.The term \"owner\" shall mean and include the owner or owners of the freehold of the premises or lesser estate therein, a mortgagee or vendee in possession, assignee of rents, receiver, executor, trustee, lessee, agent, or any other person, firm or corporation, directly or indirectly in control of a dwelling. Whenever a multiple dwelling shall have been declared a public nuisance to any extent pursuant to section 27-2114 of article one of subchapter five of this chapter and such declaration shall have been filed, as therein provided, and for the purposes of section 27-198 of article nineteen of subchapter one and section 27-2093 of article one of subchapter four of this code, the term \"owner\" shall be deemed to include, in addition to those mentioned hereinabove, all the officers, directors and persons having an interest in more than ten per cent of the issued and outstanding stock of the owner as herein defined, as holder or beneficial owner thereof, if such owner be a corporation other than a banking organization as defined in section two of the banking law, a national banking association, a federal savings and loan association, the mortgage facilities corporation, savings banks life insurance fund, the savings banks retirement system, an authorized insurer as defined in section one hundred seven of the insurance law, or a trust company or other corporation organized under the laws of this state all the capital stock of which is owned by at least twenty savings banks or by at least twenty savings and loan associations or a subsidiary corporation all of the capital stock of which is owned by such trust company or other corporation.", [(675, 9, false)]),
            ("1", "27-2004", "47.This code shall mean the housing maintenance code.", [(3, 9, false)]),
            ("1", "27-2004", "b-2.repeated failures to correct hazardous or immediately hazardous violations of this code or major or immediately hazardous violations of the New York city construction codes, relating to the dwelling unit or the common areas of the building containing such dwelling unit, within the time required for such corrections;", [(82, 9, false)]),
            ("1", "27-2004", "b-3.repeated false certifications that a violation of this code or the New York city construction codes, relating to the building containing such dwelling unit, has been corrected;", [(54, 9, false)]),
            ("2", "27-2056.4", "c.All leases offered to tenants or prospective tenants in such multiple dwellings must contain a notice, conspicuously set forth therein, which advises tenants of the obligations of the owner and tenant as set forth in this section. Such notice must be in a manner approved by the department, the content of which shall, at a minimum, be in English and Spanish. The owner of such multiple dwelling shall provide the occupant of such multiple dwelling with the pamphlet described in subdivision b of section 17-179 of this code.", [(517, 9, false)]),
            ("2", "27-2056.4", "(iv)by delivering said notice in conjunction with the annual notice required pursuant to section 17-123 of this code and the rules of the department of health and mental hygiene pertaining to the installation of window guards.", [(107, 9, false)]),
            ("2", "27-2056.9", "d.The pamphlet developed by the department of health and mental hygiene pursuant to section 17-179 of this code shall be left at the premises of the dwelling unit at the time of an inspection made by the department pursuant to this section.", [(102, 9, false)]),
            ("2", "27-2056.13", "The department shall send a notice which shall be addressed to the dwelling unit in the multiple dwelling, when a dwelling unit is identified, for which a violation of this article was issued. Such notice shall include a telephone number for the department of health and mental hygiene. The department shall also refer to the department of health and mental hygiene the address of the unit in the multiple dwelling for which such violation was issued, where applicable, the name of the complainant, if any, and the complainant's telephone number, if available. The department of health and mental hygiene, pursuant to section 17-179 of this code, shall refer to appropriate medical providers any person who requests assistance in blood lead screening, testing, diagnosis or treatment for any child who requires screening and whose parent or guardian is unable to obtain a lead test because the child is uninsured or the child's insurance does not cover such screening.", [(636, 9, false)]),
            ("4", "27-2093", "(3)the failure to comply with the provisions of subdivision c of section 27-2140 of article seven of subchapter five of this code which causes or is intended to cause such person lawfully entitled to occupancy of such dwelling unit to vacate such unit or to waive any rights in relation to such occupancy; or", [(120, 9, false)]),
            ("4", "27-2109.1", "3.The department shall maintain on its website a list of all properties with twenty or more units, identified by block and lot number along with the name, mailing address and telephone number of the mortgagee plaintiff and the name of the defendant for which notice pursuant to paragraph one of this subdivision has been received. Such list shall be updated at a minimum on the first business day of each month. The department shall report on its website each three months: (i) the total number of foreclosure actions commenced during the immediately preceding three months for which notice pursuant to paragraph one of this subdivision has been received by the department, disaggregated by community district; and (ii) the total number of foreclosure actions pending, for which notice pursuant to paragraphs one and two of this subdivision has been received by the department, disaggregated by community district. The department shall provide the information provided to it pursuant to paragraphs one and two of this subdivision to one or more agencies for which the department determines that such information furthers such agency or agencies' duties, including but not limited to the enforcement of section 28-210.1 of this code or related provisions, and to any other city agency upon request by such agency.", [(1222, 9, false)]),
            ("5", "27-2118", "(b)A person commits a willful violation when such person intentionally acts, or intentionally fails to act, to cause a desired result that violates this chapter. A person commits a reckless violation when such person acts, or fails to act, with a conscious disregard of a substantial risk that the act or failure to act will result in a condition, constituting a violation of this code, which will endanger the life, health or safety of another person.", [(376, 9, false)]),
            ("5", "27-2129.1", "(ii)the number of multiple dwellings for which the department of buildings issued immediately hazardous elevator-related violations that were corrected before referral to the department was required pursuant to section 28-219.4 of this code;", [(231, 9, false)]),
            ("5", "27-2151", "2.any single room occupancy dwelling unit with respect to which a payment has been made or a replacement unit has been provided pursuant to subparagraph a of paragraph four of subdivision d of section 27-198.2 of this code.", [(213, 9, false)]),
            ("2", "27-2005", "b.The owner of a multiple dwelling, in addition to the duty imposed upon such owner by subdivision a of this section, shall be responsible for compliance with the requirements of this code, except insofar as responsibility for compliance is imposed upon the tenant alone.", [(179, 9, true)]),
            ("3", "27-2078", "a.A family may rent one or more living rooms in an apartment to not more than two boarders, roomers or lodgers, if every living room in such apartment has free and unobstructed access to each required exit from such apartment as provided in paragraphs (a), (b) and (c) of subdivision four of section two hundred forty-eight or paragraph (a) of subdivision one of section fifty-three of the multiple dwelling law, and if each such boarder, roomer or lodger has access to, and the right to use, at least one water closet, bath or shower and one washbasin as may be required in or for an apartment in this code.", [(598, 9, true)]),
            ("4", "27-2090", "The department shall have power to promulgate such regulations as it may consider necessary or convenient to interpret or carry out any of the provisions of this code.", [(157, 9, true)]),
            ("5", "27-2110", "a.All actions or proceedings instituted to recover penalties imposed by this code, or to recover any costs, expenses and disbursements incurred by the department for the repair or rehabilitation of a dwelling that are reimbursable under the provisions of this code, shall be brought in the name of the department by the corporation counsel.", [(72, 9, true), (255, 9, true)])
        ]
        var linked = 0
        var rejected = 0
        for (chapter, section, paragraph, ranges) in cases {
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json", codeSectionID: 5, chapterNumber: chapter, sectionNumber: section)
            let matcher = ReaderDefinitionMatcher(entries: registry.entries(for: context), sectionNumber: section)
            let decorated = matcher.decorating(NSAttributedString(string: paragraph))
            XCTAssertEqual(decorated.string, paragraph)
            for (offset, length, expected) in ranges {
                for index in offset..<(offset + length) {
                    let url = decorated.attribute(.link, at: index, effectiveRange: nil) as? URL
                    let matches = url.map { matcher.definitions(for: $0).contains { $0.id == entry.id } } ?? false
                    XCTAssertEqual(matches, expected, "\(section), offset \(index): \(paragraph)")
                }
                if expected { linked += 1 } else { rejected += 1 }
            }
        }
        XCTAssertEqual(linked, 5)
        XCTAssertEqual(rejected, 15)
    }

    func testHousingContextualFourPreserveReviewedActualParagraphBoundaries() throws {
        let registry = try registry()
        // Frozen source paragraphs from the four source-guarded applicability audits.
        // Each positive section and every rejected context class is represented.
        let cases: [(String, String, String, String, [(Int, Int, Bool)])] = [
            ("Court", "1", "27-2004", "34.A court is an open space other than a side or rear yard, on the same lot as a dwelling. A court not extending to the street or rear yard is an inner court. A court extending to the street or rear yard is an outer court.", [(5, 5, false), (93, 5, false), (152, 5, false), (161, 5, false), (216, 5, false)]),
            ("Court", "2", "27-2010", "The owner of a dwelling containing two or more dwelling units, and the occupant of a single family dwelling shall keep the roof, yard, courts and other open spaces clean and free from dirt, filth, garbage or other offensive material.", [(135, 6, true)]),
            ("Court", "2", "27-2015", "a.The owner of a multiple dwelling shall whitewash the walls enclosing all courts and shafts not made of light-colored brick or stone or shall paint such walls a light color, and shall maintain them in a clean condition.", [(75, 6, true)]),
            ("Court", "2", "27-2027", "a.The owner of a dwelling shall grade and maintain the grading of all roofs, terraces, shafts, courts, yards, and other open spaces on the lot, and shall provide and maintain unobstructed drainage from these areas and spaces through a drain connected to a street storm-water main or combined sewer and street storm-water main. In the absence of a street storm-water main or combined sewer and street storm-water main, the department may permit the storm water from such areas to drain into a street gutter leading to a natural channel, water course, or dry well.", [(95, 6, true)]),
            ("Court", "2", "27-2034", "h.Each heater shall be connected to a flue or outlet pipe conforming to the provisions of the building code. No heater shall be vented to an inner court. A flue or outlet pipe may be extended to an inner court if the flue or pipe is connected with an outside chimney which conforms with the provisions of the building code.", [(147, 5, true), (204, 5, true)]),
            ("Court", "2", "27-2038", "b.The owner of a multiple dwelling shall keep electric lighting fixtures on continuously, during the day as well as at night, in every fire stair and fire tower and in every stairway and public hall with no window opening on a street, court, yard, space above a setback or shaft supplying sufficient illumination to maintain the required illumination level during the daylight hours.", [(235, 5, true)]),
            ("Court", "2", "27-2040", "b.The owner of a multiple dwelling shall install and maintain in every yard and court one or more lights of at least one hundred watts of incandescent illumination or its equivalent, in such locations as the department may prescribe. The lights required by this subdivision shall be kept burning from sunset on each day to sunrise on the day following.", [(80, 5, true)]),
            ("Court", "2", "27-2041.2", "b. Multiple dwellings to be inspected. The department shall establish by rule criteria for annually selecting 300 class A multiple dwellings to be inspected pursuant to this section. Such criteria shall include, but need not be limited to, buildings identified in consultation with the fire department. Notwithstanding the criteria established by the department, the annual selection of multiple dwellings to be inspected pursuant to this section shall not include any building that: (i) is currently the subject of a court order appointing or a proceeding brought by the department seeking the appointment of an administrator pursuant to article 7-A of the real property actions and proceedings law, or (ii) has been included in the alternative enforcement program pursuant to section 27-2153 and has not been discharged from such program. Any multiple dwelling inspected under this section shall not be subject to inspection under this section again for at least five years.", [(518, 5, false)]),
            ("Court", "3", "27-2058", "(2)a lawful yard or court on the same lot;", [(20, 5, true)]),
            ("Court", "3", "27-2059", "(2)A yard or outer court which complies with the provisions of section one hundred seventy-two of the multiple dwelling law, or", [(19, 5, true)]),
            ("Court", "3", "27-2060", "(2)A lawful yard or court.", [(20, 5, true)]),
            ("Court", "3", "27-2061", "(3)On a court or shaft at least twenty square feet in area open to the sky without a roof or skylight; or", [(8, 5, true)]),
            ("Court", "3", "27-2062", "a.Required windows. Every living room shall have at least one window open to a street, public place or an open and unobstructed yard, court or other required open space on the same lot as the dwelling.", [(134, 5, true)]),
            ("Court", "3", "27-2063", "a.Water closets are prohibited in any yard, court or other open space. The owner shall remove any such existing water closet or other similar receptacle and, under the direction of the department, disinfect the area where such receptacle was located.", [(44, 5, true)]),
            ("Court", "3", "27-2065", "(1)There shall be a window opening upon a street, yard, court, partially enclosed balcony or space above a setback, on an offset or recess which may be less than six feet in width. Every such window shall be at least three square feet in area and one-half of its area shall open.", [(56, 5, true)]),
            ("Court", "3", "27-2071", "b.A kitchenette constructed after July first, nineteen hundred forty-nine, shall have a window opening upon a street, a yard, court, shaft, any partially enclosed balcony or space above a setback, as described in paragraph three of subdivision a of section 27-2058 of article one of this subchapter, or an offset or recess less than six feet in width. Such window shall be at least one foot wide, have a total area of at least three square feet and be at least ten percent of the floor area of such kitchenette. In lieu of such window, such kitchenette may have mechanical ventilation to provide at least six changes per hour of the air volume of such kitchenette, or, when such kitchenette is on the top story, may have a skylight of at least one foot wide with a total area of at least four square feet or one-eighth of the area of the kitchenette, whichever is greater, and shall have ventilating openings of at least one-half of the area of the skylight.", [(126, 5, true)]),
            ("Court", "3", "27-2073", "b.Every kitchenette constructed on or after July fourteenth, nineteen hundred sixty-seven shall be provided with a window opening upon a street, yard, or court. Such window shall be at least one foot wide, have a total area of at least three square feet and be at least ten percent of the floor area of such kitchenette. However, when a kitchenette is on the top story, it may have, in lieu of such window, a skylight at least one foot wide with a total area of at least four square feet or one-eighth of the area of the kitchenette, whichever is greater, and which shall have ventilating openings of at least one-half of the area of the skylight. In lieu of a window, a kitchenette may have mechanical ventilation to provide at least six changes per hour of the air volume of such kitchenette.", [(154, 5, true)]),
            ("Court", "3", "27-2081", "d.Every yard, court, or other required open space on the same lot as the dwelling containing a dwelling unit in the cellar or basement is adequately drained to the satisfaction of the department; and", [(14, 5, true)]),
            ("Court", "3", "27-2083", "c.The level of any yard or court upon which a required window opens conforms to the requirements of subdivision eight of section twenty-six of the multiple dwelling law.", [(27, 5, true)]),
            ("Court", "3", "27-2085", "c.The level of any yard or court upon which such a room opens conforms to the requirements of subdivision eight of section twenty-six of the multiple dwelling law.", [(27, 5, true)]),
            ("Court", "3", "27-2086", "(2)Every room has at least one window opening upon a street, a yard with a minimum depth of twelve feet or a court with dimensions of not less than six feet by twelve feet. Such room is a part of a dwelling unit containing at least one room with a window opening upon a street or such a yard.", [(109, 5, true)]),
            ("Floor area", "1", "27-2004", "22.The floor area is the clear area of the floor contained within the partitions or walls enclosing any room, space, foyer, hall or passageway of any dwelling.", [(7, 10, false)]),
            ("Floor area", "2", "27-2030", "Approved cooling system. The term “approved cooling system” means (i) a non-central cooling system with a cooling capacity of no less than 20 British thermal units per hour for each square foot of floor area within such cooling system’s cooling area or an alternative cooling capacity established by the department by rule consistent with the purposes of this section that has been approved by the department of buildings, where such approval is required pursuant to the New York city building code, provided that the cooling capacity in British thermal units or such other cooling capacity is visible at the front of such cooling system, and provided further that, where such cooling system is installed in a window, such cooling system is installed in compliance with chapter 12 of title 24 of the rules of the city of New York; or (ii) a centrally-supplied cooling system with a cooling capacity designated by the department of buildings by rule that complies with section 1204.2.1 of the building code and is approved for installation by the department of buildings in accordance with applicable requirements.", [(197, 10, false)]),
            ("Floor area", "3", "27-2058", "(3)a partially enclosed balcony or space above a setback which opens directly to a street, yard or court if the area of the front of such balcony or space open to the outer air is at least equal to seventy-five percent of the floor area of such balcony or space; or", [(226, 10, true)]),
            ("Floor area", "3", "27-2059", "(1)The total area of all windows in the room shall be at least one-tenth the floor area of such room.", [(77, 10, true)]),
            ("Floor area", "3", "27-2060", "(1)The total area of all windows in the room shall be at least one-tenth the floor area of such room.", [(77, 10, true)]),
            ("Floor area", "3", "27-2061", "(2)Has an area not less than one-eighth the floor area of such dining space.", [(44, 10, true)]),
            ("Floor area", "3", "27-2062", "(1)The total area of all windows in the room shall be at least one-tenth the floor area of such room, or twelve square feet, whichever is greater.", [(77, 10, true)]),
            ("Floor area", "3", "27-2071", "b.A kitchenette constructed after July first, nineteen hundred forty-nine, shall have a window opening upon a street, a yard, court, shaft, any partially enclosed balcony or space above a setback, as described in paragraph three of subdivision a of section 27-2058 of article one of this subchapter, or an offset or recess less than six feet in width. Such window shall be at least one foot wide, have a total area of at least three square feet and be at least ten percent of the floor area of such kitchenette. In lieu of such window, such kitchenette may have mechanical ventilation to provide at least six changes per hour of the air volume of such kitchenette, or, when such kitchenette is on the top story, may have a skylight of at least one foot wide with a total area of at least four square feet or one-eighth of the area of the kitchenette, whichever is greater, and shall have ventilating openings of at least one-half of the area of the skylight.", [(480, 10, true)]),
            ("Floor area", "3", "27-2073", "b.Every kitchenette constructed on or after July fourteenth, nineteen hundred sixty-seven shall be provided with a window opening upon a street, yard, or court. Such window shall be at least one foot wide, have a total area of at least three square feet and be at least ten percent of the floor area of such kitchenette. However, when a kitchenette is on the top story, it may have, in lieu of such window, a skylight at least one foot wide with a total area of at least four square feet or one-eighth of the area of the kitchenette, whichever is greater, and which shall have ventilating openings of at least one-half of the area of the skylight. In lieu of a window, a kitchenette may have mechanical ventilation to provide at least six changes per hour of the air volume of such kitchenette.", [(289, 10, true)]),
            ("Floor area", "3", "27-2074", "a.In all multiple dwellings erected after April eighteenth, nineteen hundred twenty-nine, every living room shall have a minimum height of eight feet, except as required for cellars and basements in section 27-2082 or 27-2083 of article five of this subchapter. In a multiple dwelling erected after April eighteenth, nineteen hundred twenty-nine pursuant to plans filed and approved prior to December ninth, nineteen hundred fifty-five, and classified and recorded in the department, at least one living room in an apartment shall have a minimum floor area of one hundred thirty-two square feet; if erected, constructed or altered pursuant to plans filed on or after December ninth, nineteen hundred fifty-five, one living room shall have a minimum floor area of one hundred fifty square feet. Every other living room of an apartment in a multiple dwelling erected after April eighteenth, nineteen hundred twenty-nine shall contain eighty square feet and have a least minimum dimension of eight feet, except:", [(546, 10, true), (749, 10, true)]),
            ("Floor area", "3", "27-2075", "(1)Every person occupying an apartment in a class A or class B multiple dwelling or in a tenant-occupied apartment in a one- or two-family dwelling shall have a livable area of not less than eighty square feet. The maximum number of persons who may occupy any such apartment shall be determined by dividing the total livable floor area of the apartment by eighty square feet. For every two persons who may lawfully occupy an apartment, one child under four may also reside therein, except that a child under four is permitted in an apartment lawfully occupied by one person. No residual floor area of less than eighty square feet shall be counted in determining the maximum permitted occupancy for such apartment. The floor area of a kitchen or kitchenette shall be included in measuring the total liveable floor area of an apartment but the floor area for private halls, foyers, bathrooms or water closets shall be excluded.", [(325, 10, false), (587, 10, false), (718, 10, false), (807, 10, false), (842, 10, false)]),
            ("Floor area", "3", "27-2075", "(2)A living room in a rooming unit may be occupied by not more than two persons if it has a minimum floor area not less than one hundred ten square feet in a rooming house, or one hundred thirty square feet in a single room occupancy.", [(100, 10, true)]),
            ("Floor area", "3", "27-2083", "e.A required window in every room shall comply with the provisions of subdivision c of section 27-2058 of article one of this subchapter, except that the total area of all windows in such room shall be at least one-eighth of the floor area of the room and the top of each window shall be located not more than one foot from the ceiling.", [(229, 10, true)]),
            ("Floor area", "3", "27-2085", "e.A required window shall comply with the provisions of subdivision b of section 27-2060 of article one of this subchapter, except that the total area of all windows in a room shall be at least one-eighth the floor area of the room and the top of each window shall be located not more than one foot from the ceiling.", [(209, 10, true)]),
            ("Floor area", "4", "27-2093.1", "(4)the zoning map amendments increased the permitted residential floor area ratio within the rezoned area by at least 33 percent; and", [(65, 10, false)]),
            ("Floor area", "4", "27-2093.1", "(1)An agreement to cure the record of harassment at a pilot program building shall require the owner to engage in or provide for, through an entity identified by the department as capable of developing new affordable housing in the same community district as the pilot program building, the construction of floor area of low income housing, either within the pilot program building, in a new building at the same site as the pilot program building or such same community district, in accordance with rules promulgated by the department, provided that such owner shall construct or provide within such building or community district no less than the greater of: (i) 25 percent of the total residential floor area of such pilot program building undergoing covered work in which harassment has occurred, or (ii) 20 percent of the total floor area of any new or pilot program building undergoing covered work on the lot containing the pilot program building subject to such agreement.", [(307, 10, false), (701, 10, false), (833, 10, false)]),
            ("Floor area", "4", "27-2093.1", "(4)The owner shall attest, as part of such agreement, that no such construction of floor area of low income housing required under paragraph (1) of this subdivision shall be used by the owner to satisfy an eligibility requirement of any real property tax abatement or exemption program, or of a floor area ratio increase pursuant to section 23-90 of the zoning resolution, for which the owner otherwise may be eligible to apply, or to apply for a hardship waiver from any existing code or zoning resolution requirements. The department shall ensure that floor area of low income housing required under paragraph (1) of this subdivision is in addition to and not in substitution for floor area of low income housing that may be used by the owner to satisfy an eligibility requirement of any real property tax abatement or exemption program, or of a floor area ratio increase pursuant to section 23-90 of the zoning resolution, for which the owner may apply. The department shall ensure that a city, state or federal subsidy shall not be used for the construction of low income housing required under paragraph (1) of this subdivision.", [(83, 10, false), (295, 10, false), (554, 10, false), (682, 10, false), (848, 10, false)]),
            ("Alteration", "1", "27-2004", "30.Alteration, as applied to a building or structure, shall mean any change or rearrangement in the structural parts or in the existing facilities of any such building or structure, or any enlargement thereof, whether by extension on any side or by any increase in height, or the moving of such building or structure from one location or position to another.", [(3, 10, false)]),
            ("Alteration", "2", "27-2009.2", "1.Contemporaneously with an application for a permit for work not constituting minor alterations or ordinary repairs, contemporaneously with the owner's notification of the department that an emergency work permit is being sought, or, for new buildings, immediately upon application for a temporary certificate of occupancy, the owner of a multiple dwelling shall (i) distribute a notice, titled the \"Safe Construction Bill of Rights,\" to each occupied dwelling unit or (ii) post such notice, in a conspicuous manner in the building lobby, adjacent to the posted notice required pursuant to chapter 11 of title 26 of the code, and on every floor within 10 feet of every elevator bank, or, in a building with no elevator, within 10 feet of or inside every main stairwell.", [(85, 11, false)]),
            ("Alteration", "2", "27-2044", "(2)For all stories below the fourth story, any application for an alteration permit for alterations to be made in an apartment below the fourth story shall include the provision that every door of such apartment opening into any entrance hall, stair or into any public hall connected therewith, unless such entrance hall, stair or public hall is protected by an approved sprinkler system, shall have a fire resistance rating of at least one hour. Existing door frames in good condition may be retained.", [(66, 10, false), (88, 11, true)]),
            ("Alteration", "2", "27-2056.5", "b.The owner of a dwelling or a dwelling unit may apply to the department to have such dwelling or dwelling unit exempted from the presumption contained in subdivision a of this section when either (i) an inspection for lead-based paint in such dwelling or dwelling unit, performed in accordance with 40 CFR § 745.227, or any successor regulation, has determined that there is no lead-based paint present in such dwelling or dwelling unit, or (ii) substantial alterations have been made to such dwelling or dwelling unit and such alterations have resulted in the removal or permanent covering of all lead-based paint in that dwelling or dwelling unit. The department shall by rule determine the requirements needed to qualify for such an exemption. Sections 27-2056.4, 27-2056.8 and 27-2056.9 of this article shall not apply to any dwelling or dwelling unit that has been granted an exemption by the department.", [(459, 11, true), (529, 11, true)]),
            ("Alteration", "3", "27-2066", "(1)the number of apartments in the dwelling is increased by any alteration, including the subdivision of existing apartments, the conversion of non-residential space or rooming units to apartments, or the enlargement of the dwelling; or", [(64, 10, true)]),
            ("Alteration", "3", "27-2074", "f.As used in subdivisions a and e of this section, an alteration shall mean the subdivision of any previously existing residential units; the combination of residential units with nonresidential space within the multiple dwelling, any of which results in new dwelling units or rooming units; or the conversion without physical change to a rooming unit, whenever permitted under the provisions of section 27-2077 of this article.", [(54, 10, false)]),
            ("Alteration", "3", "27-2077", "a.No rooming unit which was not classified and recorded as such in the department prior to May fifteenth, nineteen hundred fifty-four or converted to such use prior to April thirtieth, nineteen hundred fifty-six, shall be created in any dwelling, whether such conversion is effected with or without physical alterations, except for rooming units:", [(308, 11, true)]),
            ("Alteration", "3", "27-2089", "(1)any multiple dwelling which is vacant or partly vacant because of a current alteration being performed under application and plan approved by the department for the elimination of interior rooms or the installation of sanitary facilities as required by the provisions of the administrative code or the multiple dwelling law, or", [(79, 10, true)]),
            ("Alteration", "4", "27-2093", "(1)(a)the owner of record of the multiple dwelling with respect to which such certification is sought was the owner of record of such multiple dwelling prior to May fifth, nineteen hundred eighty-three or had entered into a contract of sale for the purchase of such multiple dwelling which was recorded prior to such date or, with respect to a certification proceeding where the alterations sought to be performed are of the type prescribed by regulation of the commissioner pursuant to subdivision b of section 27-198 of article nineteen of subchapter one of the building code, the owner of record of such multiple dwelling was the owner of record of such multiple dwelling prior to the date of the first publication of the regulations requiring certification for such type of alterations or had entered into a contract of sale for the purchase of such multiple dwelling which was recorded prior to such date;", [(379, 11, false), (778, 11, false)]),
            ("Alteration", "4", "27-2093", "f.(1)The commissioner may rescind a certification of no harassment or a waiver thereof granted with respect to the alteration or demolition of a multiple dwelling if the commissioner finds that harassment has occurred at the multiple dwelling with respect to which such certification or waiver thereof was issued after the period of time covered by such certification but prior to the commencement of substantial work pursuant to an alteration permit or demolition permit issued on the basis of such certification or waiver thereof.", [(115, 10, false), (433, 10, false)]),
            ("Alteration", "4", "27-2093", "(2)If the commissioner has reasonable cause to believe that such harassment has occurred, the commissioner shall suspend the certification of no harassment or waiver thereof and upon the request of the commissioner, the commissioner of buildings shall not approve any plans or issue an alteration or demolition permit with respect to the alteration or demolition of such multiple dwelling or, if such plans have been approved and an alteration or demolition permit has been issued with respect to such alteration or demolition, issue a stop-work notice and order pursuant to section 27-227 of article twenty-four of subchapter one of the building code. Notice of such suspension shall be mailed to the owner of record of such multiple dwelling and shall be filed with the city register.", [(286, 10, false), (338, 10, false), (433, 10, false), (502, 10, false)]),
            ("Alteration", "4", "27-2093.1", "(1)(A)the owner of record of the pilot program building was the owner of record prior to November 29, 2017; or (ii) with respect to buildings added to the pilot program list on or after October 31, 2021, where eligibility for inclusion on the pilot program list resulted from the amendment of paragraph (1) or the addition of paragraph (4) of subdivision b of this section made by the local law that amended this subparagraph, such owner of record was the owner of record prior to the date of enactment of such local law; or (iii) such owner of record had entered into a contract of sale for the purchase of such pilot program building, which was recorded prior to such relevant date; or (iv) with respect to a certification proceeding where the alterations sought to be performed are of the type prescribed by rule of the commissioner pursuant to item 5 of section 28-505.3, the owner of record of such multiple dwelling was the owner of record of such multiple dwelling prior to the date of the first publication of such rule or had entered into a contract of sale for the purchase of such multiple dwelling which was recorded prior to such date;", [(746, 11, false)]),
            ("Single room occupancy", "1", "27-2004", "17.Single room occupancy is the occupancy by one or two persons of a single room, or of two or more rooms which are joined together, separated from all other rooms within an apartment in a multiple dwelling, so that the occupant or occupants thereof reside separately and independently of the other occupant or occupants of the same apartment. When a class A multiple dwelling is used wholly or in part for single room occupancy, it remains a class A multiple dwelling.", [(3, 21, false), (407, 21, false)]),
            ("Single room occupancy", "2", "27-2012", "b.The owner of all rooming units in a rooming house or an entire multiple dwelling used for single room occupancy, or the person in control of an apartment containing rooming units, shall clean any such unit before any change in occupancy and at least once a week during the period of occupancy and shall at all times maintain the same in a clean and sanitary condition.", [(92, 21, true)]),
            ("Single room occupancy", "2", "27-2051", "A manager, who may be the owner, shall reside in every rooming house or multiple dwelling used for single room occupancy, except that two adjoining or connected rooming houses may be under the same supervision. The manager shall be responsible for the operation and maintenance of the dwelling.", [(99, 21, true)]),
            ("Single room occupancy", "3", "27-2067", "a.Every building containing rooming units, and each individual apartment used for single room occupancy, shall contain at least one water closet, washbasin and bath or shower for each six persons lawfully occupying rooming units therein, and for any remainder of less than six persons. At least one water closet shall be located on any floor containing a rooming unit. If there are not more than two rooms on the first story above the basement in said rooming house, no water closet is required on such floor but the occupants of the room shall be counted in determining the required number of facilities.", [(82, 21, true)]),
            ("Single room occupancy", "3", "27-2074", "(1)At least one living room in an apartment and any room used for single room occupancy shall have a minimum floor area of one hundred fifty square feet.", [(66, 21, true)]),
            ("Single room occupancy", "3", "27-2075", "(2)A living room in a rooming unit may be occupied by not more than two persons if it has a minimum floor area not less than one hundred ten square feet in a rooming house, or one hundred thirty square feet in a single room occupancy.", [(212, 21, true)]),
            ("Single room occupancy", "3", "27-2078", "b.Where a tenant rents any part of an apartment in a multiple dwelling to more than two boarders, roomers or lodgers, such rental shall constitute a use of the apartment for single room occupancy and such rental in an apartment of a converted dwelling shall constitute an unlawful use as a rooming unit.", [(174, 21, true)]),
            ("Single room occupancy", "3", "27-2079", "Every building containing rooming units, and each individual apartment used for single room occupancy, shall contain at least one water closet, washbasin and bath or shower for each six persons lawfully occupying rooming units therein, and for any remainder of less than six persons. At least one water closet shall be located on any floor containing a rooming unit. If there are not more than two rooms on the first story above the basement in a rooming house, no water closet is required on such floor but the occupants of the room shall be counted in determining the required number of facilities.", [(80, 21, true)]),
            ("Single room occupancy", "3", "27-2080", "An owner or lessee of any dwelling containing rooming house accommodations or any room or rooms used for single room occupancy shall keep a register in such dwelling in the custody of a responsible agent. The register shall show: The name, signature, age, previous residence, date of arrival and date of departure of each tenant of rooming house accommodations or of a room or rooms used for single room occupancy; the room or rooms occupied by such tenant; and the names and ages of all persons residing in or occupying such room or rooms with such tenant. The owner or lessee of such a dwelling and the agent who maintains the register in such dwelling shall permit any officer or employee of the department or any inspector from any city department to inspect the register. It shall be unlawful for such owner or lessee knowingly to cause or permit any false entry to be made in such register. It shall be unlawful for any tenant to provide the owner or lessee of such dwelling with any false information on any matter required to be included in the register.", [(105, 21, true), (392, 21, true)]),
            ("Single room occupancy", "4", "27-2093", "a.For the purposes of this section, \"harassment\" shall mean any conduct by or on behalf of an owner of a single room occupancy multiple dwelling that includes:", [(105, 21, false)]),
            ("Single room occupancy", "4", "27-2093.1", "(2)is the subject of a program approved by the commissioner and related to the rehabilitation or preservation of a single room occupancy multiple dwelling or the provision of housing for persons of low or moderate income, other than a program consisting solely of real property tax abatement or tax exemption pursuant to the real property tax law, and has been exempted from the provisions of this section by the commissioner;", [(115, 21, false)]),
            ("Single room occupancy", "5", "27-2140", "2.If the department has not revoked or extended the order pursuant to subdivision b of section 27-2142 of this article, where such dwelling is a class B multiple dwelling or a class A multiple dwelling used for single room occupancy pursuant to section two hundred forty-eight of the multiple dwelling law, the owner of such dwelling shall be subject to a civil penalty of five thousand dollars for each dwelling unit which is included in said order. The fine shall be recoverable by the department by civil action in a court of appropriate jurisdiction. Such action must be commenced or notice of pendency filed within one year of the effective date of the vacate order.", [(211, 21, false)]),
            ("Single room occupancy", "5", "27-2151", "a.On and after June first, nineteen hundred eighty-seven, an owner of a single room occupancy multiple dwelling which is subject to the provisions of this section shall have a duty (1) to make habitable and maintain in a habitable condition all single room occupancy dwelling units and (2) to rent such habitable single room occupancy dwelling units to bona fide tenants. The duty to rent shall be satisfied by the owner if the owner has in fact rented all such units to bona fide tenants or has, in good faith, made a continuing public offer to rent such units at rents no greater than the rent authorized by law.", [(72, 21, false), (245, 21, false), (313, 21, false)]),
            ("Single room occupancy", "5", "27-2152", "f.All civil penalties recovered pursuant to subdivision e of this section shall be paid to the single room occupancy housing development fund company established pursuant to subdivision i of section 27-198.2 of the administrative code.", [(95, 21, false)])
        ]
        var linked: [String: Int] = [:]
        var rejected = 0
        for (term, chapter, section, paragraph, ranges) in cases {
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json", codeSectionID: 5, chapterNumber: chapter, sectionNumber: section)
            let matcher = ReaderDefinitionMatcher(entries: registry.entries(for: context), sectionNumber: section)
            let decorated = matcher.decorating(NSAttributedString(string: paragraph))
            XCTAssertEqual(decorated.string, paragraph)
            for (offset, length, expected) in ranges {
                for index in offset..<(offset + length) {
                    let url = decorated.attribute(.link, at: index, effectiveRange: nil) as? URL
                    let matches = url.map { matcher.definitions(for: $0).contains { $0.term == term } } ?? false
                    XCTAssertEqual(matches, expected, "\(term), \(section), offset \(index): \(paragraph)")
                }
                if expected { linked[term, default: 0] += 1 } else { rejected += 1 }
            }
        }
        XCTAssertEqual(linked, ["Court": 20, "Floor area": 12, "Alteration": 6, "Single room occupancy": 9])
        XCTAssertEqual(rejected, 44)
    }

    func testHousingMissingInventoryStaysWithheldAndPreservesCompleteGroups() throws {
        let registry = try registry()
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2026-enacted-administrative-code" && $0.codeSectionID == 5 && $0.definitionChapter == "1" })
        let general = book.entries.filter { $0.source.sectionNumber == "27-2004" }
        XCTAssertEqual(general.count, 50)
        let missing = ["Person", "Class A multiple dwelling", "Fireproof", "Nonfireproof", "Rear yard", "Side yard", "Curb level", "This code", "Harassment", "Self-closing door", "Unoccupied dwelling unit"]
        for term in missing {
            let entry = try XCTUnwrap(general.first { $0.term == term }, term)
            XCTAssertEqual(entry.applicability, ["Person", "Class A multiple dwelling", "Self-closing door", "Unoccupied dwelling unit", "Fireproof", "Nonfireproof", "This code", "Harassment"].contains(term) ? "definition-chapter" : "review-required", term)
            XCTAssertEqual(entry.source.file, "2026-enacted-administrative-code/chapters/30000077.html")
            XCTAssertEqual(entry.source.anchor, "section-31001849")
            XCTAssertFalse(entry.text.contains("(Am. L.L."))
            XCTAssertFalse(entry.text.contains("b.Except as otherwise provided herein"))
        }
        for (term, count, digest) in [
            ("Class A multiple dwelling", 10, "908b2a9330d178e6355da5b6ae43ff9c8109d06579618c14e0174c816a1a6673"),
            ("Harassment", 45, "3c926c779378f57def8911099e20fd710e9c1a384e0ca512aff2db98277ae415")
        ] {
            let entry = try XCTUnwrap(general.first { $0.term == term })
            XCTAssertEqual(entry.text.components(separatedBy: "\n\n").count, count)
            XCTAssertEqual(SHA256.hash(data: Data(entry.text.utf8)).map { String(format: "%02x", $0) }.joined(), digest)
        }
        let last = try XCTUnwrap(general.first { $0.term == "Unoccupied dwelling unit" })
        XCTAssertEqual(last.text, "The term “unoccupied dwelling unit” means a dwelling unit that is not occupied for permanent residence or temporary residence purposes.")
        let version = "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json"
        for chapter in ["1", "2", "3", "4", "5"] {
            let context = ReaderDefinitionContext(versionFileName: version, codeSectionID: 5, chapterNumber: chapter, sectionNumber: "27-2056.3")
            XCTAssertTrue(registry.entries(for: context).allSatisfy { !missing.filter { !["Person", "Self-closing door", "Unoccupied dwelling unit", "Fireproof", "Nonfireproof", "This code", "Harassment"].contains($0) }.contains($0.term) })
        }
    }

    func testHousingArticle14MultipleDwellingKeepsGeneralMeaningAndExpansion() throws {
        let registry = try registry()
        let version = "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json"
        func entries(_ section: String?, chapter: String = "2") -> [ReaderDefinitionEntry] {
            registry.entries(for: ReaderDefinitionContext(versionFileName: version, codeSectionID: 5, chapterNumber: chapter, sectionNumber: section)).filter { $0.term.lowercased() == "multiple dwelling" }
        }
        let allowed = (3...18).map { "27-2056.\($0)" } + ["27-2056.6.1"]
        for section in allowed {
            let meanings = entries(section)
            XCTAssertEqual(meanings.count, 2, section)
            XCTAssertEqual(Set(meanings.map(\.source.sectionNumber)), Set(["27-2004", "27-2056.1"]), section)
            XCTAssertEqual(Set(meanings.map(\.id)).count, 2)
        }
        for section in [nil, "27-2004", "27-2056.1", "27-2056.2", "27-2056.21"] as [String?] {
            XCTAssertTrue(entries(section).isEmpty, section ?? "missing section")
        }
        for (chapter, section) in [("1", "27-2005"), ("2", "27-2056.22"), ("3", "27-2074"), ("4", "27-2097"), ("5", "27-2115")] {
            XCTAssertEqual(entries(section, chapter: chapter).map(\.source.sectionNumber), ["27-2004"])
        }
        let meanings = entries("27-2056.3")
        let general = try XCTUnwrap(meanings.first { $0.source.sectionNumber == "27-2004" })
        let expansion = try XCTUnwrap(meanings.first { $0.source.sectionNumber == "27-2056.1" })
        XCTAssertTrue(general.text.contains("three or more families living independently of each other"))
        XCTAssertTrue(general.text.contains("A multiple dwelling does not include"))
        XCTAssertTrue(expansion.text.contains("For the purposes of this article"))
        XCTAssertTrue(expansion.text.contains("other than section 27-2056.14"))
        XCTAssertTrue(expansion.text.contains("shall not apply to a dwelling unit"))
        for entry in meanings {
            XCTAssertEqual(entry.source.bundle, "2026-enacted-administrative-code")
            XCTAssertEqual(entry.source.code, "HOUSING MAINTENANCE CODE")
        }
        let matcher = ReaderDefinitionMatcher(entries: meanings, sectionNumber: "27-2056.3")
        let text = "The owner of a multiple dwelling shall comply."
        let decorated = matcher.decorating(NSAttributedString(string: text))
        XCTAssertEqual(decorated.string, text)
        let url = try XCTUnwrap(decorated.attribute(.link, at: (text as NSString).range(of: "multiple dwelling").location, effectiveRange: nil) as? URL)
        XCTAssertEqual(Set(matcher.definitions(for: url).map(\.source.sectionNumber)), Set(["27-2004", "27-2056.1"]))
        for section in ["27-2056.1", "27-2056.2"] {
            let declaration = ReaderDefinitionMatcher(entries: entries(section), sectionNumber: section).decorating(NSAttributedString(string: expansion.text))
            var links = 0
            declaration.enumerateAttribute(.link, in: NSRange(location: 0, length: declaration.length)) { value, _, _ in
                if value != nil { links += 1 }
            }
            XCTAssertEqual(links, 0)
        }
    }

    func testExplicitChapterScopeIsRespected() throws {
        let registry = try registry()
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2022-construction-codes" && $0.entries.contains { $0.term == "CELL" && $0.applicableChapters == ["21"] } })
        for chapter in ["3", "21"] {
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/\(book.bundle)/bundle.json", codeSectionID: book.codeSectionID, chapterNumber: chapter)
            XCTAssertEqual(registry.entries(for: context).contains { $0.term == "CELL" && $0.applicableChapters == ["21"] }, chapter == "21")
        }
    }

    func testAppendixReferenceAndDirectDefinitionDoNotRepeat() throws {
        let registry = try registry()
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2026-existing-building-code" && $0.scope == "general" })
        let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-existing-building-code/bundle.json", codeSectionID: book.codeSectionID, chapterNumber: "D3")
        let entries = registry.entries(for: context)
        XCTAssertEqual(entries.filter { $0.term == "MDL" }.count, 1)
        XCTAssertEqual(entries.filter { $0.term == "BASEMENT (MDL 4(38))" }.count, 1)
    }

    func testNamedDefinitionListKeepsAllSourceLabels() throws {
        let registry = try registry()
        let entries = registry.books.filter { $0.bundle == "2014-construction-codes" && $0.codeSectionID == 2 }.flatMap(\.entries).filter { $0.term == "DAMPER" }
        XCTAssertEqual(entries.count, 4)
        XCTAssertEqual(Set(entries.map(\.id)).count, 4)
        XCTAssertEqual(Set(entries.compactMap(\.source.term)), Set(["CEILING RADIATION DAMPER", "COMBINATION FIRE/SMOKE DAMPER", "FIRE DAMPER", "SMOKE DAMPER"]))
    }

    func testAirPollutionDefinitionsStayInTheirSourceChapter() throws {
        let registry = try registry()
        let version = "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json"
        let chapterOne = ReaderDefinitionContext(versionFileName: version, codeSectionID: 1, chapterNumber: "1")
        let entries = registry.entries(for: chapterOne)
        XCTAssertEqual(entries.count, 82)
        XCTAssertFalse(entries.contains { ["Board", "Department"].contains($0.term) })
        XCTAssertEqual(entries.first { $0.term == "Air" }?.source.sectionNumber, "24-104")
        let chapterTwo = ReaderDefinitionContext(versionFileName: version, codeSectionID: 1, chapterNumber: "2")
        XCTAssertTrue(registry.entries(for: chapterTwo).isEmpty)
    }

    func testTitle25DeedRestrictionDefinitionsKeepChapterAndSourceScope() throws {
        let registry = try registry()
        let bundle = "2026-enacted-administrative-code"
        let version = "CodeContent/authored/new-york-city/\(bundle)/bundle.json"
        let context = ReaderDefinitionContext(versionFileName: version, codeSectionID: 2, chapterNumber: "8")
        let entries = registry.entries(for: context)
        XCTAssertEqual(Set(entries.map(\.term)), Set(["Commissioner", "Deed restriction"]))
        let book = try XCTUnwrap(registry.books.first { $0.bundle == bundle && $0.entries.contains { $0.term == "Deed restriction" } })
        XCTAssertEqual(book.entries.first { $0.term == "Department" }?.applicability, "review-required")
        for entry in entries {
            XCTAssertEqual(entry.applicableChapters, ["8"])
            XCTAssertEqual(entry.source.file, "2026-enacted-administrative-code/chapters/30000019.html")
            XCTAssertEqual(entry.source.anchor, "section-31000664")
            XCTAssertEqual(entry.source.sectionNumber, "25-801")
            XCTAssertEqual(entry.source.chapter, "8")
            XCTAssertEqual(entry.source.code, "ADMINISTRATIVE CODE TITLE 25")
            XCTAssertEqual(entry.source.bundle, bundle)
        }
        for chapter in ["1", "3", "7", "9"] {
            XCTAssertTrue(registry.entries(for: ReaderDefinitionContext(versionFileName: version, codeSectionID: 2, chapterNumber: chapter)).isEmpty)
        }
        let otherEdition = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2022-construction-codes/bundle.json", codeSectionID: 2, chapterNumber: "8")
        XCTAssertFalse(registry.entries(for: otherEdition).contains { entries.map(\.id).contains($0.id) })
        let matcher = ReaderDefinitionMatcher(entries: entries)
        let text = "The commissioner reviews a deed restriction with the department of city planning."
        let linked = matcher.decorating(NSAttributedString(string: text))
        XCTAssertEqual(linked.string, text)
        for term in ["commissioner", "deed restriction"] {
            let range = (text as NSString).range(of: term)
            XCTAssertNotNil(linked.attribute(.link, at: range.location, effectiveRange: nil))
        }
        XCTAssertNil(linked.attribute(.link, at: (text as NSString).range(of: "department").location, effectiveRange: nil))
        for entry in entries {
            let declaration = matcher.decorating(NSAttributedString(string: entry.text))
            var links = 0
            declaration.enumerateAttribute(.link, in: NSRange(location: 0, length: declaration.length)) { value, _, _ in
                if value != nil { links += 1 }
            }
            XCTAssertEqual(links, 0)
        }
    }

    func testEmbeddedFireDefinitionsRemainAvailableInContainerChapter() throws {
        let registry = try registry()
        let book = try XCTUnwrap(registry.books.first { $0.excludeWholeChapter == false && $0.entries.contains { $0.term == "AEROSOL CONTAINER" } })
        let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/\(book.bundle)/bundle.json", codeSectionID: book.codeSectionID, chapterNumber: "2")
        XCTAssertTrue(registry.entries(for: context).contains { $0.term == "AEROSOL CONTAINER" })
    }

    func testEBCAdministrativeDefinitionsPreserveAmendmentPublication() throws {
        let registry = try registry()
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2026-existing-building-code" && $0.scope == "general" })
        let definitions = book.entries.filter { $0.source.publication?.hasPrefix("Local Law 42/2026") == true }
        XCTAssertEqual(definitions.count, 65)
        let addition = try XCTUnwrap(definitions.first { $0.term == "ADDITION" })
        XCTAssertEqual(addition.source.publication, "Local Law 42/2026 §4 (effective with Existing Building Code)")
        XCTAssertEqual(addition.source.sectionNumber, "28-101.5")
        XCTAssertEqual(addition.text, "An alteration to an existing building that results in the increase of its floor area, number of stories, or height.")
        XCTAssertTrue(registry.books.filter { $0.bundle != book.bundle }.flatMap(\.entries).allSatisfy { $0.source.publication?.hasPrefix("Local Law 42/2026") != true })
    }

    func testEnergyDefinitionReferencesPreserveActualTitle28Source() throws {
        let registry = try registry()
        let entries = registry.books.filter { $0.bundle == "2025-specialty-codes" }.flatMap(\.entries).filter { $0.source.publication != nil }
        XCTAssertEqual(entries.count, 10)
        XCTAssertTrue(entries.allSatisfy { $0.source.bundle == "2026-enacted-administrative-code" && $0.source.code == "ADMINISTRATIVE CODE TITLE 28" && $0.source.sectionNumber == "28-101.5" })
        XCTAssertTrue(entries.allSatisfy { $0.source.publication == "Title 28 — source current through July 25, 2026" })
    }

    func testReviewedBuildingReferencesAndPlatformScope() throws {
        let registry = try registry()
        let ebc = try XCTUnwrap(registry.books.first { $0.bundle == "2026-existing-building-code" && $0.scope == "general" })
        let dwelling = try XCTUnwrap(ebc.entries.first { $0.term == "DWELLING UNIT" })
        XCTAssertEqual(dwelling.source.bundle, "2022-construction-codes")
        XCTAssertEqual(dwelling.source.sectionNumber, "202")
        XCTAssertEqual(dwelling.source.publication, "2022 Building Code Chapter 2 — reviewed for EBC enacted 2026")
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2022-construction-codes" && $0.entries.contains { $0.term == "PLATFORM (SPECIAL USE)" } })
        for (section, expected) in [("410.3", "PLATFORM (SPECIAL USE)"), ("3302.1", "PLATFORM")] {
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2022-construction-codes/bundle.json", codeSectionID: book.codeSectionID, chapterNumber: section.hasPrefix("410") ? "4" : "33", sectionNumber: section)
            let matcher = ReaderDefinitionMatcher(entries: registry.entries(for: context))
            let value = matcher.decorating(NSAttributedString(string: "A platform is here."))
            let url = try XCTUnwrap(value.attribute(.link, at: 3, effectiveRange: nil) as? URL)
            XCTAssertEqual(matcher.definitions(for: url).map(\.term), [expected])
        }
    }

    func testEBCUtilityAlternativesPreserveStateLawSource() throws {
        let registry = try registry()
        let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-existing-building-code/bundle.json", codeSectionID: 1, chapterNumber: "3")
        let matcher = ReaderDefinitionMatcher(entries: registry.entries(for: context))
        let value = matcher.decorating(NSAttributedString(string: "A utility company provides service."))
        let url = try XCTUnwrap(value.attribute(.link, at: 3, effectiveRange: nil) as? URL)
        let entries = matcher.definitions(for: url)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.source.bundle, "new-york-state-public-service-law")
        XCTAssertEqual(entries.first?.source.sectionNumber, "2(23)")
        XCTAssertEqual(entries.first?.source.publication, "Revision December 23, 2022")
        XCTAssertTrue(entries.first?.text.contains("other than article 11") == true)
    }

    func testDefinitionChaptersDoNotDecorateTerms() throws {
        let registry = try registry()
        for book in registry.books {
            guard book.excludeWholeChapter != false, let chapter = book.definitionChapter else { continue }
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/\(book.bundle)/bundle.json", codeSectionID: book.codeSectionID, chapterNumber: chapter)
            XCTAssertTrue(registry.entries(for: context).isEmpty, "Definition chapter \(book.bundle) \(chapter)")
        }
    }

    func testBundledRegistryPreservesHistoricalDefinitionIdentity() throws {
        let registry = try registry()
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2026-enacted-administrative-code" && $0.entries.contains { $0.term == "BUILDING" && $0.source.code == "1968 BUILDING CODE" } })
        let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/\(book.bundle)/bundle.json", codeSectionID: book.codeSectionID, chapterNumber: "1")
        let matcher = ReaderDefinitionMatcher(entries: registry.entries(for: context))
        let value = matcher.decorating(NSAttributedString(string: "A building is here."))
        let url = try XCTUnwrap(value.attribute(.link, at: 3, effectiveRange: nil) as? URL)
        let definitions = matcher.definitions(for: url)
        XCTAssertEqual(definitions.map(\.term), ["BUILDING"])
        XCTAssertEqual(definitions.first?.source.sectionNumber, "27-232")
        XCTAssertEqual(value.string, "A building is here.")
    }

    func testDefinitionLinksPreserveExistingReferencesAndTextAttributes() throws {
        let entry = ReaderDefinitionEntry(id: "fixture", term: "FIRE WALL", aliases: [], text: "Fixture definition.", resolution: "direct", applicability: "definition-chapter", source: .init(file: "fixture", anchor: "fixture", sectionNumber: "202", chapter: "2", code: "BC", bundle: "2022"))
        let original = NSMutableAttributedString(string: "fire wall and fire wall")
        let reference = try XCTUnwrap(URL(string: "https://example.com/source"))
        original.addAttribute(.link, value: reference, range: NSRange(location: 0, length: 9))
        original.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 17), range: NSRange(location: 14, length: 4))
        let matcher = ReaderDefinitionMatcher(entries: [entry])
        let linked = matcher.decorating(original)
        XCTAssertEqual(linked.string, original.string)
        XCTAssertEqual(linked.attribute(.link, at: 0, effectiveRange: nil) as? URL, reference)
        let definition = try XCTUnwrap(linked.attribute(.link, at: 14, effectiveRange: nil) as? URL)
        XCTAssertEqual(matcher.definitions(for: definition).map(\.id), ["fixture"])
        XCTAssertEqual(linked.attribute(.font, at: 14, effectiveRange: nil) as? UIFont, UIFont.boldSystemFont(ofSize: 17))
        let definitionColor = try XCTUnwrap(linked.attribute(.foregroundColor, at: 14, effectiveRange: nil) as? UIColor)
        XCTAssertEqual(definitionColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)), UIColor(hex: "#2473AD"))
        XCTAssertEqual(definitionColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)), UIColor(hex: "#8FC7FF"))
        XCTAssertNil(linked.attribute(.underlineStyle, at: 14, effectiveRange: nil))
    }

    func testEnactedTextLinkStylePreservesCodeAccentAndPlainText() throws {
        let original = NativeReaderAttributedTextBuilder.attributedText(
            runs: [
                .init(text: "Chapter 1", styles: [], linkTarget: "#JD_T28C001"),
                .init(text: " and ", styles: [], linkTarget: nil),
                .init(text: "outside source", styles: [], linkTarget: "https://example.com/source")
            ],
            fallbackText: "",
            theme: ReaderTheme(),
            role: .body,
            accentColor: .systemOrange
        )
        let styled = ReaderEnactedTextLinkStyle.applying(to: original)

        XCTAssertEqual(styled.string, original.string)
        XCTAssertEqual(styled.attribute(.link, at: 0, effectiveRange: nil) as? URL, URL(string: "#JD_T28C001"))
        XCTAssertEqual(styled.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, .systemOrange)
        XCTAssertNil(styled.attribute(.underlineStyle, at: 0, effectiveRange: nil))
        XCTAssertEqual(styled.attribute(.foregroundColor, at: 10, effectiveRange: nil) as? UIColor, .label)
        XCTAssertEqual(styled.attribute(.foregroundColor, at: 18, effectiveRange: nil) as? UIColor, .secondaryLabel)
        let differentiated = ReaderEnactedTextLinkStyle.applying(to: original, differentiateWithoutColor: true)
        XCTAssertEqual(differentiated.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int, NSUnderlineStyle.single.rawValue)
        XCTAssertNil(differentiated.attribute(.underlineStyle, at: 18, effectiveRange: nil))
    }

    func testInlineSectionRangeLinksOnlyTheTwoReferences() throws {
        let passage = "The other codes listed in Sections 101.4.1 through 101.4.6 and referenced elsewhere."
        let style = UITraitCollection(userInterfaceStyle: .dark)
        for profile in [CodeSectionThemeProfile.building, .plumbing] {
            let accent = profile.accentColor
            let rendered = NativeReaderAttributedTextBuilder.attributedText(
                runs: [], fallbackText: passage, theme: .default, role: .body, accentColor: accent
            )
            let styled = ReaderEnactedTextLinkStyle.applying(to: rendered)
            let source = styled.string as NSString
            for (label, section) in [("Sections 101.4.1", "101.4.1"), ("101.4.6", "101.4.6")] {
                let offset = source.range(of: label).location
                let url = try XCTUnwrap(styled.attribute(.link, at: offset, effectiveRange: nil) as? URL)
                XCTAssertEqual(NativeReaderLinkResolver.reference(for: url)?.token, section)
                let color = try XCTUnwrap(styled.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? UIColor)
                XCTAssertEqual(color.resolvedColor(with: style), UIColor(hex: profile.darkAccentHex))
            }
            let separator = source.range(of: "through").location
            XCTAssertNil(styled.attribute(.link, at: separator, effectiveRange: nil))
            XCTAssertEqual(styled.attribute(.foregroundColor, at: separator, effectiveRange: nil) as? UIColor, .label)
            XCTAssertEqual(styled.string, passage)
        }
        let qualified = "See Section 303.1, Exception 2 of the New York City Building Code."
        let link = try XCTUnwrap(NativeReaderLinkResolver.inlineSectionLinks(in: qualified).first?.1)
        XCTAssertEqual(NativeReaderLinkResolver.reference(for: link),
                       NativeReaderReference(kind: .section, codePrefix: "BC", token: "303.1", exceptionNumber: "2"))
    }

    func testSavedCharactersInDefinitionAndAuthoredLinksKeepTheirColorAndDestination() throws {
        let entry = ReaderDefinitionEntry(id: "fixture", term: "FIRE WALL", aliases: [], text: "Fixture", resolution: "direct", applicability: "definition-chapter", source: .init(file: "fixture", anchor: "fixture", sectionNumber: "202", chapter: "2", code: "BC", bundle: "2022"))
        let source = NSMutableAttributedString(string: "fire wall and § 203")
        let reference = try XCTUnwrap(URL(string: "#JD_BC203"))
        source.addAttribute(.link, value: reference, range: NSRange(location: 14, length: 5))
        source.addAttribute(.foregroundColor, value: UIColor.systemPurple, range: NSRange(location: 14, length: 5))
        let address = NativeChapterSelectionAddress(block: 0)
        let saved = NativeReaderSavedText.ranges([address: [NSRange(location: 5, length: 4), NSRange(location: 16, length: 3)]])
        let accent = UIColor.systemOrange
        let savedColor = ReaderSavedEvidenceStyle.foreground
        let matcher = ReaderDefinitionMatcher(entries: [entry])
        // The ungrouped Reader decorates definitions after applying the saved color.
        let decorated = matcher.decorating(saved.applying(to: source, address: address, accent: accent))
        let styled = ReaderEnactedTextLinkStyle.applying(to: decorated)
        let definition = try XCTUnwrap(styled.attribute(.link, at: 5, effectiveRange: nil) as? URL)
        XCTAssertEqual(matcher.definitions(for: definition).map(\.id), ["fixture"])
        XCTAssertEqual(styled.attribute(.link, at: 16, effectiveRange: nil) as? URL, reference)
        for offset in [0, 4] {
            XCTAssertEqual(styled.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? UIColor, ReaderEnactedTextLinkStyle.definitionColor)
        }
        for offset in [14, 15] {
            XCTAssertEqual(styled.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? UIColor, .systemPurple)
        }
        for offset in [5, 8, 16, 18] {
            XCTAssertEqual(styled.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? UIColor, savedColor)
        }
        XCTAssertNil(ReaderEnactedTextLinkStyle.textViewAttributes[.foregroundColor])

        let differentiated = ReaderEnactedTextLinkStyle.applying(to: decorated, differentiateWithoutColor: true)
        let single = NSUnderlineStyle.single.rawValue
        let expected: [(Int, URL, Int?)] = [(0, definition, nil), (5, definition, nil),
                                           (14, reference, single), (16, reference, single)]
        for (offset, url, underline) in expected {
            XCTAssertEqual(differentiated.attribute(.link, at: offset, effectiveRange: nil) as? URL, url)
            XCTAssertEqual(differentiated.attribute(.underlineStyle, at: offset, effectiveRange: nil) as? Int, underline)
            XCTAssertEqual(differentiated.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? UIColor,
                           styled.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? UIColor)
            XCTAssertNil(styled.attribute(.underlineStyle, at: offset, effectiveRange: nil))
        }
        XCTAssertNil(differentiated.attribute(.underlineStyle, at: 10, effectiveRange: nil))
    }

    func testDefinitionRegistryDoesNotDefaultUnknownEdition() throws {
        let registry = try registry()
        let context = ReaderDefinitionContext(versionFileName: "unknown", codeSectionID: 1, chapterNumber: "1")
        XCTAssertTrue(registry.entries(for: context).isEmpty)
    }

    func testDefinitionMatcherUsesWholeTermsAndWrappedPhrases() throws {
        let entry = ReaderDefinitionEntry(id: "fixture", term: "FIRE WALL", aliases: [], text: "Fixture", resolution: "direct", applicability: "definition-chapter", source: .init(file: "fixture", anchor: "fixture", sectionNumber: "202", chapter: "2", code: "BC", bundle: "2022"))
        let value = ReaderDefinitionMatcher(entries: [entry]).decorating(NSAttributedString(string: "fire\nwall; fire wallboard"))
        XCTAssertNotNil(value.attribute(.link, at: 1, effectiveRange: nil))
        XCTAssertNil(value.attribute(.link, at: 12, effectiveRange: nil))
    }

    func testInlineDefinitionPassageKeepsOnlyPrecedingApplicationLinks() throws {
        let entry = ReaderDefinitionEntry(id: "fixture", term: "LICENSE", aliases: [], text: "Fixture", resolution: "direct", applicability: "definition-chapter", source: .init(file: "fixture", anchor: "fixture", sectionNumber: "28-401.3", chapter: "4", code: "AC", bundle: "2014"))
        let matcher = ReaderDefinitionMatcher(entries: [entry])
        let text = "A license is required. **§28-401.3 Definitions. LICENSE. A license meaning."
        let decorated = matcher.decorating(NSAttributedString(string: text))
        XCTAssertEqual(decorated.string, text)
        XCTAssertNotNil(decorated.attribute(.link, at: 2, effectiveRange: nil))
        let last = (text as NSString).range(of: "license", options: .backwards).location
        XCTAssertNil(decorated.attribute(.link, at: last, effectiveRange: nil))
        XCTAssertNotNil(matcher.decorating(NSAttributedString(string: "A license in a later passage.")).attribute(.link, at: 2, effectiveRange: nil))
    }
}

private final class DefinitionWebViewLoadDelegate: NSObject, WKNavigationDelegate {
    let loaded: XCTestExpectation
    init(loaded: XCTestExpectation) { self.loaded = loaded }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded.fulfill() }
}

extension ReaderDefinitionContractTests {
    @MainActor
    func testHTMLFallbackUsesSharedDefinitionPopupWithoutChangingText() async throws {
        let scriptURL = try XCTUnwrap(Bundle.main.url(forResource: "reader-definition-webview", withExtension: "js", subdirectory: "CodeContent"))
        let script = try String(contentsOf: scriptURL, encoding: .utf8)
        let registry = try registry()
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2022-construction-codes" && $0.entries.contains { $0.term == "PERMIT" && $0.source.code == "GENERAL ADMINISTRATIVE PROVISIONS" } })
        let entry = try XCTUnwrap(book.entries.first { $0.term == "PERMIT" })
        let json = try XCTUnwrap(String(data: JSONEncoder().encode([entry]), encoding: .utf8))
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let loaded = expectation(description: "Definition fixture loaded")
        let delegate = DefinitionWebViewLoadDelegate(loaded: loaded)
        webView.navigationDelegate = delegate
        webView.loadHTMLString("<html><head><meta name='viewport' content='width=device-width'></head><body><p>A permit is required.</p></body></html>", baseURL: nil)
        await fulfillment(of: [loaded], timeout: 15)
        _ = try await webView.evaluateJavaScript(script + "\nwindow.permitextInstallDefinitions(\(json),false);")
        let text = try await webView.evaluateJavaScript("document.querySelector('p').textContent") as? String
        XCTAssertEqual(text, "A permit is required.")
        let definitionStyle = try await webView.evaluateJavaScript("const style=getComputedStyle(document.querySelector('.reader-definition-term')); [style.color,style.textDecorationLine]") as? [String]
        XCTAssertEqual(definitionStyle, ["rgb(36, 115, 173)", "none"])
        let darkDefinitionColor = try await webView.evaluateJavaScript("""
            document.documentElement.style.colorScheme = 'dark';
            getComputedStyle(document.querySelector('.reader-definition-term')).color
            """) as? String
        XCTAssertEqual(darkDefinitionColor, "rgb(143, 199, 255)")
        let popup = try await webView.evaluateJavaScript("document.querySelector('.reader-definition-term').click(); document.querySelector('[role=dialog]').textContent") as? String
        XCTAssertTrue(popup?.contains("An official document") == true)
        XCTAssertTrue(popup?.contains("2022 edition") == true)
        let closed = try await webView.evaluateJavaScript("document.querySelector('.reader-definition-close').click(); document.querySelector('[role=dialog]') === null") as? Bool
        XCTAssertEqual(closed, true)
        webView.navigationDelegate = nil
    }
}

extension ReaderDefinitionContractTests {
    func testDefinitionContextUsesTheRenderedSourcePath() {
        let context = ReaderDefinitionContext(versionFileName: "/App/CodeContent/authored/new-york-city/2014-construction-codes/chapters/bc-1.html", codeSectionID: 2, chapterNumber: "1")
        XCTAssertEqual(context.bundle, "2014-construction-codes")
        XCTAssertEqual(context.codeSectionID, 2)
    }
}

extension ReaderDefinitionContractTests {
    func testEBCHeightReferralKeepsAppendixOnlyScope() throws {
        let registry = try registry()
        let books = registry.books.filter { $0.bundle == "2026-existing-building-code" }
        let heights = books.flatMap(\.entries).filter { $0.term == "HEIGHT (MDL 4(35))" }
        XCTAssertEqual(heights.count, 2)
        for height in heights {
            XCTAssertEqual(height.applicableChapters, (1...10).map { "D\($0)" })
            XCTAssertEqual(height.source.file, "2026-existing-building-code/chapters/D2.html")
        }
        let book = try XCTUnwrap(books.first)
        for chapter in ["15", "D3", "D2", "D11"] {
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/\(book.bundle)/bundle.json", codeSectionID: book.codeSectionID, chapterNumber: chapter)
            XCTAssertEqual(registry.entries(for: context).contains { entry in heights.contains { $0.id == entry.id } }, chapter == "D3", chapter)
        }
    }

    func test1968GradeExcludesReviewedMaterialSectionsAndPreservesGroundUses() throws {
        let registry = try registry()
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2026-enacted-administrative-code" && $0.codeSectionID == 4 })
        let grade = try XCTUnwrap(book.entries.first { $0.term == "GRADE" })
        let excluded = ["27-588", "27-599", "27-601", "27-604", "27-617", "27-618", "27-619", "27-622", "27-630", "27-641"]
        XCTAssertEqual(grade.excludedSections, excluded)
        XCTAssertEqual(grade.text, "The finished surface of the ground, either paved or unpaved.")
        XCTAssertEqual(grade.source.sectionNumber, "27-232")
        for section in excluded + ["27-585", "27-607", "27-621", "27-623", "27-646", "27-503", "27-679"] {
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/\(book.bundle)/bundle.json", codeSectionID: 4, chapterNumber: "10", sectionNumber: section)
            XCTAssertEqual(registry.entries(for: context).contains { $0.id == grade.id }, !excluded.contains(section), section)
        }
    }

    func testTitle26HousingReportingFullBodiesAndAll35Ranges() throws {
        let registry = try registry()
        let version = "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json"
        let bodies: [String: String] = [
            "e7a124e72f1d546db343": "As used in this chapter, the term \"certification of correction\" means the paper or electronic document filed with the department of buildings or the department of housing preservation and development by a property owner or managing agent to affirm that the violating conditions cited on a notice of violation have been corrected within the required timeframe.",
            "dc3135f6b86adb1bc27f": "Affordable housing unit. The term \"affordable housing unit\" means a dwelling unit that is (i) required, pursuant to a federal, state or local law, rule or program administered by the city or an agreement with the city or a person acting on the city's behalf, to be affordable for an extremely low income household, a very low income household, a low income household, a moderate income household or a middle income household and (ii) operates pursuant to an agreement administered by the department.",
            "d06b35266f88ef4d2a92": "Area median income. The term \"area median income\" means the income limits as defined annually by the United States department of housing and urban development (HUD) for the New York, NY HUD Metro FMR Area (HMFA), as established in section 3 of the housing act of 1937, as amended.",
            "bd962ad29520a2738190": "Department. The term \"department\" means the department of housing preservation and development.",
            "553cea11e3d261436730": "Extremely low income household. The term \"extremely low income household\" means a household that has an income of no more than 30 percent of the area median income, adjusted for the size of the household.",
            "e59a14b4a26af46a0f04": "Low income household. The term \"low income household\" means a household that has an income of more than 50 percent of the area median income but no more than 80 percent of the area median income, adjusted for the size of the household.",
            "44de0f2e336dbc7bf5c9": "Middle income household. The term \"middle income household\" means a household that has an income of more than 120 percent of the area median income but no more than 165 percent of the area median income, adjusted for the size of the household.",
            "98b5a5b2befe5e8e64ce": "Moderate income household. The term \"moderate income household\" means a household that has an income of more than 80 percent of the area median income but no more than 120 percent of the area median income, adjusted for the size of the household.",
            "723030229b5775b31e1a": "Very low income household. The term \"very low income household\" means a household that has an income of more than 30 percent of the area median income but no more than 50 percent of the area median income, adjusted for the size of the household.",
            "efcedcf1d1d93b0a2699": "Department. The term \"department\" means the department of housing preservation and development.",
            "5c684a9c7c17d291fc43": "Mitchell-Lama development. The term \"Mitchell-Lama development\" means a housing development organized pursuant to article two of the private housing finance law and supervised by the department.",
            "c4f4140733859ce2dfd3": "Waiting list. The term \"waiting list\" means a list of applicants from which the managing agent of a Mitchell-Lama development is required to process potential tenants or shareholders as applicable for subsequent occupancies of such development."
        ]
        let ids = Set(bodies.keys)
        let entries = registry.books.flatMap(\.entries).filter { ids.contains($0.id) }
        XCTAssertEqual(entries.count, 12)
        for entry in entries { XCTAssertEqual(entry.text, bodies[entry.id]) }
        let affordable = try XCTUnwrap(entries.first { $0.term == "Affordable housing unit" })
        XCTAssertEqual(affordable.resolution, "resolved-reference")
        XCTAssertEqual(affordable.source.file, "2026-enacted-administrative-code/chapters/30000041.html")
        XCTAssertEqual(affordable.source.anchor, "section-31000816")
        XCTAssertEqual(affordable.source.sectionNumber, "26-2201")
        let registryURL = try XCTUnwrap(Bundle.main.url(forResource: "reader-definition-registry", withExtension: "json", subdirectory: "CodeContent"))
        let rawRegistry = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: registryURL)) as? [String: Any])
        let rawBooks = try XCTUnwrap(rawRegistry["books"] as? [[String: Any]])
        let rawEntries = rawBooks.flatMap { $0["entries"] as? [[String: Any]] ?? [] }
        let rawAffordable = try XCTUnwrap(rawEntries.first { $0["id"] as? String == affordable.id })
        XCTAssertEqual(rawAffordable["referenceText"] as? String, "Affordable housing unit. The term \"affordable housing unit\" means \"affordable housing unit\" as defined in section 26-2201.")
        func context(_ id: Int64?, _ chapter: String, _ section: String?, code: Int64 = 3, edition: String? = nil) -> ReaderDefinitionContext {
            ReaderDefinitionContext(versionFileName: edition ?? version, codeSectionID: code, chapterNumber: chapter, chapterID: id, sectionNumber: section)
        }
        let cases: [(Int64, String, String, String, [(Int, Int, String)])] = [
            (30000043, "25", "26-2502", "a.The department of buildings shall audit no fewer than 15 percent of certifications of correction of immediately hazardous violations filed with such department. Such audit shall include, at minimum, an inspection by such department to ensure that the violating conditions cited in the notice of violation have been corrected.", [(70, 28, "e7a124e72f1d546db343")]),
            (30000043, "25", "26-2502", "b.The department of housing preservation and development shall audit no fewer than 15 percent of all certifications of correction of class C violations filed with such department. Such audit shall include, at minimum, an inspection by such department to ensure that the violating conditions cited in the notice of violation have been corrected.", [(101, 28, "e7a124e72f1d546db343")]),
            (30000043, "25", "26-2503", "2.The percentage of certifications of correction audited;", [(20, 28, "e7a124e72f1d546db343")]),
            (30000043, "25", "26-2503", "3.The percentage of audited certifications of correction found to have been false;", [(28, 28, "e7a124e72f1d546db343")]),
            (30000043, "25", "26-2503", "4.For audited certifications of correction found to have been false, the total amount of civil penalties collected and, if applicable, the number of additional sanctions imposed, disaggregated by type; and", [(14, 28, "e7a124e72f1d546db343")]),
            (30000043, "25", "26-2503", "5.For buildings where an audited certification of correction is found to have been false in the reporting period, whether a certification of correction filed for such building has been audited by the department of buildings or the department of housing preservation and development in the previous five years, and whether such audit or audits resulted in a finding or findings of false certification.", [(33, 27, "e7a124e72f1d546db343"), (124, 27, "e7a124e72f1d546db343")]),
            (30000044, "26", "26-2602", "a.No later than September 1, 2021 and on September 1 of each third year thereafter, the department shall submit to the mayor and the council, and publicly post on its website, a report on each lottery for affordable housing units that was administered by or on behalf of the department during the prior three fiscal years, provided that each affordable housing unit available through each such lottery was leased or purchased.", [(88, 10, "bd962ad29520a2738190"), (205, 24, "dc3135f6b86adb1bc27f"), (275, 10, "bd962ad29520a2738190"), (342, 23, "dc3135f6b86adb1bc27f")]),
            (30000044, "26", "26-2602", "2.Applicant household income, broken down into bands of extremely low income households, very low income households, low income households, moderate income households and middle income households.", [(56, 31, "553cea11e3d261436730"), (89, 26, "723030229b5775b31e1a"), (117, 21, "e59a14b4a26af46a0f04"), (140, 26, "98b5a5b2befe5e8e64ce"), (171, 24, "44de0f2e336dbc7bf5c9")]),
            (30000044, "26", "26-2602", "1.Race or ethnicity of applicants, to the extent such information is reported to the department; and", [(85, 10, "bd962ad29520a2738190")]),
            (30000044, "26", "26-2602", "d.As described in subdivisions b and c, data for applicants who had applied through the housing lottery system for affordable housing units shall be provided for each of the following:", [(115, 24, "dc3135f6b86adb1bc27f")]),
            (30000044, "26", "26-2602", "1.The number of applications received for affordable housing units;", [(42, 24, "dc3135f6b86adb1bc27f")]),
            (30000044, "26", "26-2602", "2.The number of applicants invited to confirm their eligibility for affordable housing units;", [(68, 24, "dc3135f6b86adb1bc27f")]),
            (30000044, "26", "26-2602", "3.The number of applicants selected for affordable housing units;", [(40, 24, "dc3135f6b86adb1bc27f")]),
            (30000044, "26", "26-2602", "4.The number of applicants who signed leases for affordable housing units; and", [(49, 24, "dc3135f6b86adb1bc27f")]),
            (30000044, "26", "26-2602", "5.The number of applicants who were selected for, but declined to sign a lease for, affordable housing units.", [(84, 24, "dc3135f6b86adb1bc27f")]),
            (30000044, "26", "26-2602", "2.The number of applicants with a mobility, or vision or hearing, disability who signed a lease for an affordable housing unit that is designated as accessible for a person with such disability, disaggregated only at the borough level.", [(103, 23, "dc3135f6b86adb1bc27f")]),
            (30000045, "27", "26-2702", "By September 1, 2021 and by September 1 of each year thereafter, the department shall submit to the mayor, the speaker of the council and the public advocate, and post to its website, a report on waiting lists for Mitchell-Lama developments that have been digitized and are incorporated into the housing portal required by section 26-1802. Such report shall be disaggregated by each Mitchell-Lama development and include, but need not be limited to, the following:", [(69, 10, "efcedcf1d1d93b0a2699"), (196, 13, "c4f4140733859ce2dfd3"), (214, 26, "5c684a9c7c17d291fc43"), (383, 25, "5c684a9c7c17d291fc43")]),
            (30000045, "27", "26-2702", "1.The number of unique applicants on the waiting list on the last day of the prior calendar year;", [(41, 12, "c4f4140733859ce2dfd3")]),
            (30000045, "27", "26-2702", "2.The number of applicants on the waiting list:", [(34, 12, "c4f4140733859ce2dfd3")]),
            (30000045, "27", "26-2702", "(b)Whose position on the waiting list was sequentially prior to a person other than a veteran who was selected for occupancy in such development within the prior calendar year;", [(25, 12, "c4f4140733859ce2dfd3")]),
            (30000045, "27", "26-2702", "3.The number of substantiated complaints received within the prior calendar year regarding the waiting list for such development, including, but not limited to:", [(95, 12, "c4f4140733859ce2dfd3")]),
            (30000045, "27", "26-2702", "(a)The selection for occupancy of an applicant whose position on the waiting list was sequentially later than applicants who were not selected for occupancy in such development from the same waiting list within the prior calendar year; and", [(69, 12, "c4f4140733859ce2dfd3"), (191, 12, "c4f4140733859ce2dfd3")]),
            (30000045, "27", "26-2702", "(b)The waiting list process; and", [(7, 12, "c4f4140733859ce2dfd3")])
        ]
        var count = 0
        for (id, chapter, section, text, ranges) in cases {
            let matcher = ReaderDefinitionMatcher(entries: registry.entries(for: context(id, chapter, section)), sectionNumber: section)
            let decorated = matcher.decorating(NSAttributedString(string: text))
            XCTAssertEqual(decorated.string, text)
            for (offset, length, expectedID) in ranges {
                for index in offset..<(offset + length) {
                    let url = try XCTUnwrap(decorated.attribute(.link, at: index, effectiveRange: nil) as? URL, section)
                    // Exact identity also protects low-income suffixes inside longer labels.
                    XCTAssertEqual(matcher.definitions(for: url).filter { ids.contains($0.id) }.map(\.id), [expectedID])
                }
                count += 1
            }
        }
        XCTAssertEqual(count, 35)
        for (id, chapter, section) in [(Int64(30_000_043), "25", "26-2502"), (30_000_044, "26", "26-2602"), (30_000_045, "27", "26-2702")] {
            let own = Set(entries.filter { $0.applicableChapterIDs == [id] }.map(\.id))
            for rejected in [context(nil, chapter, section), context(id + 1, chapter, section), context(id, "99", section), context(id, chapter, nil), context(id, chapter, section + ".1"), context(id, chapter, "26-" + chapter + "01"), context(id, chapter, section, code: 5), context(id, chapter, section, edition: "CodeContent/2022/bundle.json")] {
                XCTAssertTrue(own.isDisjoint(with: registry.entries(for: rejected).map(\.id)))
            }
        }
        let area = try XCTUnwrap(entries.first { $0.term == "Area median income" })
        XCTAssertFalse(registry.entries(for: context(30_000_044, "26", "26-2602")).contains { $0.id == area.id })
    }

    func testTitle26BuyoutActualRegistryFullBodiesAndOccurrenceBoundaries() throws {
        let registry = try registry()
        let version = "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json"
        let ids = Set(["a917f5f0c292e65b109a", "8260599dfc3ab7a761ab", "797b243c809a9d16fb46"])
        let entries = registry.books.flatMap(\.entries).filter { ids.contains($0.id) }
        XCTAssertEqual(entries.count, 3)
        let bodies: [String: String] = [
            "a917f5f0c292e65b109a": "Buyout agreement. The term \"buyout agreement\" means an agreement wherein the owner of a dwelling unit exchanges money or other valuable consideration to induce any person lawfully entitled to occupancy of such unit to surrender or waive any rights in relation to such occupancy that results in the tenant vacating such unit.",
            "8260599dfc3ab7a761ab": "Commissioner. The term \"commissioner\" means the commissioner of housing preservation and development and any successor thereto.",
            "797b243c809a9d16fb46": "Department. The term \"department\" means the department of housing preservation and development and any successor thereto."
        ]
        for entry in entries {
            XCTAssertEqual(entry.text, bodies[entry.id])
            XCTAssertEqual(entry.source.file, "2026-enacted-administrative-code/chapters/30000042.html")
            XCTAssertEqual(entry.source.anchor, "section-31000822")
            XCTAssertEqual(entry.source.sectionNumber, "26-2402")
            XCTAssertEqual(entry.applicableChapterIDs, [30_000_042])
            XCTAssertEqual(entry.applicableExactSections, ["26-2401", "26-2403", "26-2404", "26-2405"])
        }
        XCTAssertEqual(entries.first { $0.id == "a917f5f0c292e65b109a" }?.aliases, ["buyout agreements"])
        func context(_ section: String?, id: Int64? = 30_000_042, chapter: String = "24", code: Int64 = 3, edition: String? = nil) -> ReaderDefinitionContext {
            ReaderDefinitionContext(versionFileName: edition ?? version, codeSectionID: code, chapterNumber: chapter, chapterID: id, sectionNumber: section)
        }
        let paragraphs: [(String, String)] = [
            ("26-2401", "This chapter applies to all buyout agreements executed on or after the effective date of this chapter."),
            ("26-2403", "Within 90 days after the execution of a buyout agreement for a dwelling unit, the owner of such unit must electronically provide the following to the department in a manner prescribed by the commissioner of the department:"),
            ("26-2403", "2.The address of the dwelling unit that is the subject of the buyout agreement;"),
            ("26-2403", "3.The amount of money or, if applicable, a description of other valuable consideration agreed upon in the buyout agreement. If such other valuable consideration included the dismissal of a pending action or proceeding, the caption, index number and county in which the pending action or proceeding was venued;"),
            ("26-2403", "4.The date that the buyout agreement was executed; and"),
            ("26-2404", "No later than January 31, 2021, and by January 31 of each year thereafter, the commissioner shall submit a report to the mayor and the speaker of the council that contains the total number of buyout agreements executed during the prior calendar year. Such report shall include, but need not be limited to, the following for each census tract:"),
            ("26-2405", "An owner who is required to file a buyout agreement under this chapter and who fails to file in the time required by section 26-2403 shall be liable for a non-hazardous violation pursuant to section 27-2115.")
        ]
        let pattern = try NSRegularExpression(pattern: "\\b(buyout agreements?|commissioner|department)\\b", options: [.caseInsensitive])
        var counts: [String: Int] = [:]
        for (section, text) in paragraphs {
            let matcher = ReaderDefinitionMatcher(entries: registry.entries(for: context(section)), sectionNumber: section)
            let decorated = matcher.decorating(NSAttributedString(string: text))
            XCTAssertEqual(decorated.string, text)
            for match in pattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
                let term = (text as NSString).substring(with: match.range).lowercased()
                let expectedID = term.hasPrefix("buyout") ? "a917f5f0c292e65b109a" : term == "commissioner" ? "8260599dfc3ab7a761ab" : "797b243c809a9d16fb46"
                counts[expectedID, default: 0] += 1
                for offset in match.range.location..<NSMaxRange(match.range) {
                    let url = try XCTUnwrap(decorated.attribute(.link, at: offset, effectiveRange: nil) as? URL, section + ": " + term)
                    XCTAssertTrue(matcher.definitions(for: url).contains { $0.id == expectedID })
                }
            }
        }
        XCTAssertEqual(counts, ["a917f5f0c292e65b109a": 7, "8260599dfc3ab7a761ab": 2, "797b243c809a9d16fb46": 2])
        for rejected in [context("26-2402"), context(nil), context("26-2403.1"), context("26-2403", id: nil), context("26-2403", id: 30_000_041), context("26-2403", chapter: "23"), context("26-2403", code: 5), context("26-2403", edition: "CodeContent/2022/bundle.json")] {
            XCTAssertTrue(ids.isDisjoint(with: registry.entries(for: rejected).map(\.id)))
        }
    }

    func testChapterIdentitySeparatesDuplicateTitle26NumbersAndPreservesLegacyRegistry() throws {
        let version = "CodeContent/authored/new-york-city/2026-enacted-administrative-code/bundle.json"
        let entry = ReaderDefinitionEntry(id: "chapter-identity-fixture", term: "TEST TERM", aliases: [], text: "Fixture only", resolution: "direct", applicability: "definition-chapter", applicableChapters: ["21"], applicableChapterIDs: [30_000_039], applicableExactSections: ["26-2101"], source: .init(file: "fixture", anchor: "fixture", sectionNumber: "26-2100", chapter: "21", code: "ADMIN", bundle: "2026-enacted-administrative-code"))
        let decoded = try JSONDecoder().decode(ReaderDefinitionEntry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(decoded.applicableChapterIDs, [30_000_039])
        var invalid = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any])
        for malformed in [["30000039"], [30_000_039.5]] as [Any] {
            invalid["applicableChapterIDs"] = malformed
            XCTAssertThrowsError(try JSONDecoder().decode(ReaderDefinitionEntry.self, from: JSONSerialization.data(withJSONObject: invalid)))
        }
        func registry(_ value: ReaderDefinitionEntry, definitionChapter: String? = nil, definitionChapterID: Int64? = nil) -> ReaderDefinitionRegistry {
            ReaderDefinitionRegistry(schemaVersion: 1, books: [.init(bundle: "2026-enacted-administrative-code", codeSectionID: 3, scope: "general", definitionChapter: definitionChapter, chapterID: definitionChapterID, excludeWholeChapter: true, entries: [value])])
        }
        func context(id: Int64?, chapter: String = "21", section: String? = "26-2101", code: Int64 = 3, edition: String? = nil) -> ReaderDefinitionContext {
            ReaderDefinitionContext(versionFileName: edition ?? version, codeSectionID: code, chapterNumber: chapter, chapterID: id, sectionNumber: section)
        }
        let scoped = registry(decoded)
        XCTAssertEqual(scoped.entries(for: context(id: 30_000_039)).map(\.id), [entry.id])
        for rejected in [context(id: 30_000_040), context(id: nil), context(id: 30_000_039, chapter: "22"), context(id: 30_000_039, section: nil), context(id: 30_000_039, section: "26-2101.1"), context(id: 30_000_039, code: 5), context(id: 30_000_039, edition: "CodeContent/authored/new-york-city/2022-construction-codes/bundle.json")] {
            XCTAssertTrue(scoped.entries(for: rejected).isEmpty)
        }
        // HTML preselection may defer section checks, but never chapter identity.
        XCTAssertTrue(scoped.entries(for: context(id: nil), includeSectionScoped: true).isEmpty)
        XCTAssertTrue(scoped.entries(for: context(id: 30_000_040), includeSectionScoped: true).isEmpty)
        XCTAssertEqual(scoped.entries(for: context(id: 30_000_039, section: nil), includeSectionScoped: true).count, 1)
        var empty = decoded
        empty.applicableChapterIDs = []
        XCTAssertTrue(registry(empty).entries(for: context(id: 30_000_039)).isEmpty)
        var legacy = decoded
        legacy.applicableChapterIDs = nil
        let legacyDecoded = try JSONDecoder().decode(ReaderDefinitionEntry.self, from: JSONEncoder().encode(legacy))
        XCTAssertNil(legacyDecoded.applicableChapterIDs)
        for id in [nil, 30_000_039, 30_000_040] as [Int64?] {
            XCTAssertEqual(registry(legacyDecoded).entries(for: context(id: id)).count, 1)
        }
        let definitionGuard = registry(legacy, definitionChapter: "21", definitionChapterID: 30_000_039)
        XCTAssertTrue(definitionGuard.entries(for: context(id: 30_000_039)).isEmpty)
        XCTAssertTrue(definitionGuard.entries(for: context(id: nil)).isEmpty)
        XCTAssertEqual(definitionGuard.entries(for: context(id: 30_000_040)).count, 1)
        XCTAssertTrue(registry(legacy, definitionChapter: "21").entries(for: context(id: 30_000_040)).isEmpty)
    }

    func testExactSectionExclusionsPreserveSiblingSectionsAndLegacyPrefixes() throws {
        let entry = ReaderDefinitionEntry(id: "exact", term: "BASEMENT", aliases: [], text: "Fixture", resolution: "direct", applicability: "definition-chapter", excludedExactSections: [" 27-2017 "], source: .init(file: "fixture", anchor: "fixture", sectionNumber: "27-2004", chapter: "1", code: "HMC", bundle: "edition"))
        let decoded = try JSONDecoder().decode(ReaderDefinitionEntry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(decoded.excludedExactSections, [" 27-2017 "])
        let registry = ReaderDefinitionRegistry(schemaVersion: 1, books: [.init(bundle: "edition", codeSectionID: 5, scope: "general", definitionChapter: "1", excludeWholeChapter: false, entries: [decoded])])
        for section in [nil, "", "27-2017", " 27-2017 ", "27-2017.1", "27-2017.8"] as [String?] {
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/edition/bundle.json", codeSectionID: 5, chapterNumber: "2", sectionNumber: section)
            XCTAssertEqual(registry.entries(for: context).count, ["27-2017.1", "27-2017.8"].contains(section ?? "") ? 1 : 0, section ?? "missing")
            XCTAssertEqual(registry.entries(for: context, includeSectionScoped: true).count, 1)
            let decorated = ReaderDefinitionMatcher(entries: registry.entries(for: context), sectionNumber: section).decorating(NSAttributedString(string: "The basement shall be maintained."))
            XCTAssertEqual(decorated.attribute(.link, at: 4, effectiveRange: nil) != nil, ["27-2017.1", "27-2017.8"].contains(section ?? ""), section ?? "missing")
        }
        var legacy = decoded
        legacy.excludedExactSections = nil
        legacy.excludedSections = ["1613"]
        XCTAssertFalse(legacy.applies(toSection: "1613"))
        XCTAssertFalse(legacy.applies(toSection: "1613.2"))
        XCTAssertFalse(legacy.applies(toSection: nil))
        XCTAssertTrue(legacy.applies(toSection: "1614"))
        legacy.excludedExactSections = ["1614"]
        XCTAssertFalse(legacy.applies(toSection: "1614"))
        XCTAssertTrue(legacy.applies(toSection: "1614.1"))
    }

    func testExactPositiveSectionScopesRoundTripUnionAndExclusionPrecedence() throws {
        let entry = ReaderDefinitionEntry(id: "exact-positive", term: "UNIT", aliases: [], text: "Fixture", resolution: "direct", applicability: "definition-chapter", applicableExactSections: [" 27-2045 "], source: .init(file: "fixture", anchor: "fixture", sectionNumber: "202", chapter: "2", code: "BC", bundle: "edition"))
        let data = try JSONEncoder().encode(entry)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["applicableExactSections"] as? [String], [" 27-2045 "])
        let decoded = try JSONDecoder().decode(ReaderDefinitionEntry.self, from: data)
        XCTAssertEqual(decoded, entry)
        let registry = ReaderDefinitionRegistry(schemaVersion: 1, books: [.init(bundle: "edition", codeSectionID: 1, scope: "general", definitionChapter: "2", excludeWholeChapter: true, entries: [decoded])])
        for section in [nil, "", "27-2045", " 27-2045 ", "27-2045.1", "27-20450", "unknown"] as [String?] {
            let expected = section?.trimmingCharacters(in: .whitespacesAndNewlines) == "27-2045"
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/edition/bundle.json", codeSectionID: 1, chapterNumber: "3", sectionNumber: section)
            XCTAssertEqual(registry.entries(for: context).count, expected ? 1 : 0)
            XCTAssertEqual(registry.entries(for: context, includeSectionScoped: true).count, 1)
            let result = ReaderDefinitionMatcher(entries: registry.entries(for: context), sectionNumber: section).decorating(NSAttributedString(string: "UNIT"))
            XCTAssertEqual(result.attribute(.link, at: 0, effectiveRange: nil) != nil, expected)
        }
        var mixed = decoded
        mixed.applicableSections = ["27-2063"]
        XCTAssertTrue(mixed.applies(toSection: "27-2045"))
        XCTAssertTrue(mixed.applies(toSection: "27-2063.1"))
        XCTAssertFalse(mixed.applies(toSection: "27-2045.1"))
        mixed.excludedExactSections = ["27-2045"]
        XCTAssertFalse(mixed.applies(toSection: "27-2045"))
        mixed.excludedSections = ["27-2063"]
        XCTAssertFalse(mixed.applies(toSection: "27-2063.1"))
        var empty = decoded
        empty.applicableExactSections = []
        XCTAssertFalse(empty.applies(toSection: "27-2045"))
        empty.applicableExactSections = nil
        XCTAssertTrue(empty.applies(toSection: nil)) // Legacy unrestricted entry.
        empty.applicableSections = []
        XCTAssertFalse(empty.applies(toSection: "27-2045"))
    }

    func testSectionScopesIncludeDescendantsAndRejectMissingIdentity() throws {
        let entry = ReaderDefinitionEntry(id: "scoped", term: "UNIT", aliases: [], text: "Fixture", resolution: "direct", applicability: "definition-chapter", applicableSections: ["27-2045"], excludedSections: ["27-2045.2"], source: .init(file: "fixture", anchor: "fixture", sectionNumber: "202", chapter: "2", code: "BC", bundle: "edition"))
        let registry = ReaderDefinitionRegistry(schemaVersion: 1, books: [.init(bundle: "edition", codeSectionID: 1, scope: "general", definitionChapter: "2", excludeWholeChapter: true, entries: [entry])])
        for section in [nil, "", "27-2045", "27-2045.1", "27-2045.2", "27-2045.2.1", "27-20450"] as [String?] {
            let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/edition/bundle.json", codeSectionID: 1, chapterNumber: "3", sectionNumber: section)
            XCTAssertEqual(registry.entries(for: context).count, ["27-2045", "27-2045.1"].contains(section ?? "") ? 1 : 0, section ?? "missing")
            XCTAssertEqual(registry.entries(for: context, includeSectionScoped: true).count, 1)
        }
    }
}

extension ReaderDefinitionContractTests {
    @MainActor
    func testHTMLFallbackExactSectionExclusionKeepsOperativeSiblingsAndLegacyPrefixes() async throws {
        let registry = try registry()
        var entry = try XCTUnwrap(registry.books.filter { $0.bundle == "2026-enacted-administrative-code" && $0.codeSectionID == 5 }.flatMap(\.entries).first { $0.term == "Basement" })
        XCTAssertEqual(entry.excludedExactSections, ["27-2017"])
        // Add a separate legacy prefix solely to this local test copy.
        entry.excludedSections = (entry.excludedSections ?? []) + ["1613"]
        let scriptURL = try XCTUnwrap(Bundle.main.url(forResource: "reader-definition-webview", withExtension: "js", subdirectory: "CodeContent"))
        let script = try String(contentsOf: scriptURL, encoding: .utf8)
        let json = try XCTUnwrap(String(data: JSONEncoder().encode([entry]), encoding: .utf8))
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let loaded = expectation(description: "Exact-section fallback fixture loaded")
        let delegate = DefinitionWebViewLoadDelegate(loaded: loaded)
        webView.navigationDelegate = delegate
        webView.loadHTMLString("""
        <html><body>
        <p id="unknown">The basement shall be maintained.</p>
        <h3>27-2017 Definitions.</h3><p id="definition">The basement shall be maintained.</p>
        <h3>27-2017 Scope fixture.</h3><p id="exact">The basement shall be maintained.</p>
        <h3>27-2017.1 Duties.</h3><p id="sibling">The basement shall be maintained.</p>
        <h3>27-2017.8 Integrated pest management.</h3><p id="actual">2.eliminate points of entry and passage for pests by repairing and sealing any holes, gaps or cracks in walls, ceilings, floors, molding, base boards, around pipes and conduits, or around and within cabinets by using sealants, plaster, cement, wood, escutcheon plates, or other durable material. Attach door sweeps to any door leading to a hallway, basement, or outside the building to reduce gaps to no more than one-quarter inch; and</p>
        <h3>1613 Scope fixture.</h3><p id="legacy">The basement shall be maintained.</p>
        <h3>1613.2 Scope fixture.</h3><p id="descendant">The basement shall be maintained.</p>
        <h3>1614 Scope fixture.</h3><p id="neighbor">The basement shall be maintained.</p>
        </body></html>
        """, baseURL: nil)
        await fulfillment(of: [loaded], timeout: 15)
        _ = try await webView.evaluateJavaScript(script + "\nwindow.permitextInstallDefinitions(\(json),false);")
        let counts = try await webView.evaluateJavaScript("['unknown','definition','exact','sibling','actual','legacy','descendant','neighbor'].map(id=>document.getElementById(id).querySelectorAll('.reader-definition-term').length)") as? [Int]
        XCTAssertEqual(counts, [0,0,0,1,1,0,0,1])
        let popup = try await webView.evaluateJavaScript("document.querySelector('#actual button').click();document.querySelector('[role=dialog]').textContent") as? String
        XCTAssertTrue(popup?.contains(entry.text) == true)
        XCTAssertTrue(popup?.contains("27-2004") == true)
        webView.navigationDelegate = nil
    }

    @MainActor
    func testHTMLFallbackHonorsHousingSectionScopeAndSkipsDeclaration() async throws {
        let registry = try registry()
        let entry = try XCTUnwrap(registry.books.flatMap(\.entries).first { $0.term == "Private dwelling" && $0.applicableSections == ["27-2045"] })
        let scriptURL = try XCTUnwrap(Bundle.main.url(forResource: "reader-definition-webview", withExtension: "js", subdirectory: "CodeContent"))
        let script = try String(contentsOf: scriptURL, encoding: .utf8)
        let json = try XCTUnwrap(String(data: JSONEncoder().encode([entry]), encoding: .utf8))
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let loaded = expectation(description: "Scoped definition fixture loaded")
        let delegate = DefinitionWebViewLoadDelegate(loaded: loaded)
        webView.navigationDelegate = delegate
        webView.loadHTMLString("<html><body><h3>27-2045 Devices.</h3><p id='declaration'>Private dwelling. The term &quot;private dwelling&quot; means a rented unit.</p><p id='allowed'>The owner of a private dwelling shall install equipment.</p><h3>27-2046 Other.</h3><p id='outside'>A private dwelling.</p></body></html>", baseURL: nil)
        await fulfillment(of: [loaded], timeout: 15)
        _ = try await webView.evaluateJavaScript(script + "\nwindow.permitextInstallDefinitions(\(json),false);")
        let counts = try await webView.evaluateJavaScript("['declaration','allowed','outside'].map(id=>document.getElementById(id).querySelectorAll('.reader-definition-term').length)") as? [Int]
        XCTAssertEqual(counts, [0,1,0])
        let popup = try await webView.evaluateJavaScript("document.querySelector('#allowed button').click();document.querySelector('[role=dialog]').textContent") as? String
        XCTAssertTrue(popup?.contains("occupied by a person or persons other than the owner") == true)
        XCTAssertTrue(popup?.contains("27-2045") == true)
        webView.navigationDelegate = nil
    }
}

extension ReaderDefinitionContractTests {
    func testBundled2014SeismicMeaningsStayWithinSection1613() throws {
        let registry = try registry()
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2014-construction-codes" && $0.entries.contains { $0.id == "199eaaba2675da979fca" } })
        let seismic = book.entries.filter { $0.source.file == "2014-construction-codes/chapters/bc-16.html" && $0.source.sectionNumber == "1613.2" }
        XCTAssertEqual(seismic.count, 10)
        for entry in seismic {
            XCTAssertEqual(entry.applicableSections, ["1613"], entry.term)
            for section in ["1613", "1613.5", "1613.5.2"] { XCTAssertTrue(entry.applies(toSection: section), entry.term) }
            for section in [nil, "", "1612", "1614", "16130", "3004.4"] as [String?] { XCTAssertFalse(entry.applies(toSection: section), entry.term) }
        }
        func selected(chapter: String, section: String?) -> [ReaderDefinitionEntry] {
            registry.entries(for: ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2014-construction-codes/bundle.json", codeSectionID: book.codeSectionID, chapterNumber: chapter, sectionNumber: section))
        }
        let mechanical = try XCTUnwrap(seismic.first { $0.term == "MECHANICAL SYSTEMS" })
        XCTAssertTrue(selected(chapter: "16", section: "1613.5").contains { $0.id == mechanical.id })
        XCTAssertFalse(selected(chapter: "16", section: "1614.1").contains { $0.id == mechanical.id })
        XCTAssertTrue(selected(chapter: "2", section: "202").isEmpty)
        let prose = "Plumbing and mechanical systems shall not be located in an elevator shaft."
        let decorated = ReaderDefinitionMatcher(entries: selected(chapter: "30", section: "3004.4")).decorating(NSAttributedString(string: prose))
        let location = (prose as NSString).range(of: "mechanical systems").location
        XCTAssertNil(decorated.attribute(.link, at: location, effectiveRange: nil))
    }
}

final class NativeNotebookOfflineDraftPolicyTests: XCTestCase {
    func testOnlyPreviouslyEditableCacheAllowsDraftsForTransientFailures() {
        let offline = URLError(.notConnectedToInternet)
        XCTAssertTrue(NativeNotebookOfflineDraftPolicy.permitsDraftEditing(cachedAccess: NotebookAccess(role: "owner", readOnly: false), after: offline))
        XCTAssertTrue(NativeNotebookOfflineDraftPolicy.permitsDraftEditing(cachedAccess: NotebookAccess(role: "editor", readOnly: false), after: offline))
        for access in [nil, NotebookAccess(role: "viewer", readOnly: true), NotebookAccess(role: "viewer", readOnly: false)] as [NotebookAccess?] {
            XCTAssertFalse(NativeNotebookOfflineDraftPolicy.permitsDraftEditing(cachedAccess: access, after: offline))
        }
        for status in [401, 403, 404, 410] {
            XCTAssertFalse(NativeNotebookOfflineDraftPolicy.permitsDraftEditing(cachedAccess: NotebookAccess(role: "owner", readOnly: false), after: PermitextBackendHTTPError.serverStatus(status, "Denied")))
        }
    }
}

extension ReaderDefinitionContractTests {
    func testMixedMeaningOccurrencesUseActualNativeSourceAndKeepValidMeanings() async throws {
        let registry = try registry()
        let root = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("CodeContent/authored/new-york-city")
        let store = NativeReaderDocumentStore(corpusRootURL: root)
        for (file, section, term, expectedTotal, expectedLinked) in [
            ("2026-enacted-administrative-code/chapters/30000071.html", "27-828", "GRADE", 2, 0),
            ("2026-enacted-administrative-code/chapters/30000071.html", "27-830", "GRADE", 4, 1),
            ("2026-existing-building-code/chapters/D3.html", "D305", "HEIGHT (MDL 4(35))", 10, 3),
            ("2026-existing-building-code/chapters/D3.html", "D306", "HEIGHT (MDL 4(35))", 11, 9),
            ("2026-existing-building-code/chapters/D6.html", "D602", "HEIGHT (MDL 4(35))", 5, 4),
            ("2026-existing-building-code/chapters/D6.html", "D603", "HEIGHT (MDL 4(35))", 5, 2),
            ("2026-existing-building-code/chapters/D6.html", "D604", "HEIGHT (MDL 4(35))", 8, 7),
            ("2026-existing-building-code/chapters/D7.html", "D702", "HEIGHT (MDL 4(35))", 22, 20),
            ("2026-existing-building-code/chapters/D7.html", "D703", "HEIGHT (MDL 4(35))", 24, 19),
            ("2026-existing-building-code/chapters/D7.html", "D704", "HEIGHT (MDL 4(35))", 1, 0)
        ] {
            let resolved = await store.debugValidatedRoute(forRelativeSourcePath: file)
            let route = try XCTUnwrap(resolved)
            let document = try await store.loadDocument(for: route)
            let heading = try XCTUnwrap(document.blocks.first { $0.kind == .heading && $0.plainText.contains(section + " ") })
            let blocks = document.blocks.filter { $0.sectionID == heading.sectionID && $0.kind != .heading }
            let text = blocks.map(\.plainText).joined(separator: "\n")
            let entries = registry.books.flatMap(\.entries).filter {
                $0.term == term && $0.excludedOccurrences?.contains(where: { $0.section == section }) == true
            }
            XCTAssertEqual(entries.count, term == "GRADE" ? 1 : 2)
            let word = term == "GRADE" ? "grade" : "height"
            let expression = try NSRegularExpression(pattern: "\\b" + word + "\\b", options: .caseInsensitive)
            let occurrences = expression.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
            XCTAssertEqual(occurrences.count, expectedTotal, file)
            let decorated = ReaderDefinitionMatcher(entries: entries, sectionNumber: section).decorating(NSAttributedString(string: text))
            let linked = occurrences.filter { decorated.attribute(.link, at: $0.range.location, effectiveRange: nil) != nil }
            XCTAssertEqual(linked.count, expectedLinked, file)
            XCTAssertEqual(decorated.string, text)
            if word == "grade" {
                XCTAssertTrue(linked.allSatisfy { (text as NSString).substring(with: NSRange(location: max(0, $0.range.location - 12), length: 12)).contains("above") })
            }
        }
    }

    func testOccurrenceContextHandlesWrappingUnicodeAndPreservesExistingLinks() throws {
        let entry = try XCTUnwrap(registry().books.flatMap(\.entries).first { $0.id == "8ade0cf6fcc0d00d20bc" })
        let source = NSMutableAttributedString(string: "😀 SAME grade\nOF OIL; above grade. grade B seamless. grade.")
        let final = (source.string as NSString).range(of: "grade", options: .backwards)
        let existing = URL(string: "https://example.invalid/source")!
        source.addAttribute(.link, value: existing, range: final)
        let value = ReaderDefinitionMatcher(entries: [entry], sectionNumber: "27-830.1").decorating(source)
        let expression = try NSRegularExpression(pattern: "\\bgrade\\b")
        let ranges = expression.matches(in: source.string, range: NSRange(location: 0, length: source.length)).map(\.range)
        XCTAssertNil(value.attribute(.link, at: ranges[0].location, effectiveRange: nil))
        XCTAssertNotNil(value.attribute(.link, at: ranges[1].location, effectiveRange: nil))
        XCTAssertNil(value.attribute(.link, at: ranges[2].location, effectiveRange: nil))
        XCTAssertEqual(value.attribute(.link, at: final.location, effectiveRange: nil) as? URL, existing)
        var repeatedEntry = entry
        repeatedEntry.excludedOccurrences = [.init(section: "1", phrases: [.init(text: "grade versus grade", occurrence: 1)])]
        let repeated = ReaderDefinitionMatcher(entries: [repeatedEntry], sectionNumber: "1").decorating(NSAttributedString(string: "grade versus grade; grade"))
        XCTAssertNotNil(repeated.attribute(.link, at: 0, effectiveRange: nil))
        XCTAssertNil(repeated.attribute(.link, at: 13, effectiveRange: nil))
        XCTAssertNotNil(repeated.attribute(.link, at: 20, effectiveRange: nil))
        let neighbor = ReaderDefinitionMatcher(entries: [entry], sectionNumber: "27-8300").decorating(source)
        XCTAssertNotNil(neighbor.attribute(.link, at: ranges[0].location, effectiveRange: nil))
    }
}

extension ReaderDefinitionContractTests {
    @MainActor
    func testHTMLFallbackOccurrenceRulesPreserveInlineMarkupAndSourceLinks() async throws {
        let entry = try XCTUnwrap(registry().books.flatMap(\.entries).first { $0.id == "8ade0cf6fcc0d00d20bc" })
        let json = try XCTUnwrap(String(data: JSONEncoder().encode([entry]), encoding: .utf8))
        let scriptURL = try XCTUnwrap(Bundle.main.url(forResource: "reader-definition-webview", withExtension: "js", subdirectory: "CodeContent"))
        let script = try String(contentsOf: scriptURL, encoding: .utf8)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let loaded = expectation(description: "Mixed occurrence HTML loaded")
        let delegate = DefinitionWebViewLoadDelegate(loaded: loaded)
        webView.navigationDelegate = delegate
        webView.loadHTMLString("<html><body><h3>27-830 Fuel oil.</h3><p id='mixed'>😀 same <strong>grade</strong><br>of oil; at or above grade. <a href='#source'>grade</a> B seamless.</p><h3>27-831 Other.</h3><p id='outside'>same grade of oil</p></body></html>", baseURL: nil)
        await fulfillment(of: [loaded], timeout: 15)
        let before = try await webView.evaluateJavaScript("document.querySelector('#mixed').textContent") as? String
        _ = try await webView.evaluateJavaScript(script + "\nwindow.permitextInstallDefinitions(\(json),false);")
        let result = try await webView.evaluateJavaScript("[document.querySelector('#mixed').textContent,document.querySelector('#mixed strong').textContent,document.querySelector('#mixed a').getAttribute('href'),document.querySelectorAll('#mixed .reader-definition-term').length,document.querySelectorAll('#outside .reader-definition-term').length]") as? [Any]
        XCTAssertEqual(result?[0] as? String, before)
        XCTAssertEqual(result?[1] as? String, "grade")
        XCTAssertEqual(result?[2] as? String, "#source")
        XCTAssertEqual(result?[3] as? Int, 1)
        XCTAssertEqual(result?[4] as? Int, 1)
        webView.navigationDelegate = nil
    }
}

extension ReaderDefinitionContractTests {
    @MainActor
    func testActualD305HTMLRepeatedDecorationPreservesDimensionalExclusions() async throws {
        let registry = try registry()
        let book = try XCTUnwrap(registry.books.first { $0.bundle == "2026-existing-building-code" && $0.scope == "general" })
        let context = ReaderDefinitionContext(versionFileName: "CodeContent/authored/new-york-city/2026-existing-building-code/bundle.json", codeSectionID: book.codeSectionID, chapterNumber: "D3", sectionNumber: "D305")
        let entries = registry.entries(for: context)
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(entries), encoding: .utf8))
        let root = try XCTUnwrap(Bundle.main.resourceURL)
        let source = try String(contentsOf: root.appendingPathComponent("CodeContent/authored/new-york-city/2026-existing-building-code/chapters/D3.html"), encoding: .utf8)
        let expression = try NSRegularExpression(pattern: "<section[^>]*><h3>EBC D305.*?</section>", options: .dotMatchesLineSeparators)
        let range = try XCTUnwrap(expression.firstMatch(in: source, range: NSRange(location: 0, length: (source as NSString).length)))
        let html = (source as NSString).substring(with: range.range)
        let script = try String(contentsOf: root.appendingPathComponent("CodeContent/reader-definition-webview.js"), encoding: .utf8)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let loaded = expectation(description: "Actual D305 HTML loaded")
        let delegate = DefinitionWebViewLoadDelegate(loaded: loaded)
        webView.navigationDelegate = delegate
        webView.loadHTMLString("<html><body>" + html + "</body></html>", baseURL: nil)
        await fulfillment(of: [loaded], timeout: 15)
        _ = try await webView.evaluateJavaScript(script)
        let counts = try await webView.evaluateJavaScript("const entries=\(json); const before=document.body.textContent; window.permitextInstallDefinitions(entries,false); const first=[...document.querySelectorAll('.reader-definition-term')].filter(b=>b.textContent.toLowerCase()==='height').length; window.permitextInstallDefinitions(entries,false); [first,[...document.querySelectorAll('.reader-definition-term')].filter(b=>b.textContent.toLowerCase()==='height').length,before===document.body.textContent]") as? [Any]
        XCTAssertEqual(counts?[0] as? Int, 3)
        XCTAssertEqual(counts?[1] as? Int, 3)
        XCTAssertEqual(counts?[2] as? Bool, true)
        webView.navigationDelegate = nil
    }
}

final class PublishedHTMLSourceAnchorTests: XCTestCase {
    func testActualHousingChaptersPreserveEveryAuthoredSectionAnchor() throws {
        let root = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("CodeContent/authored/new-york-city/2026-enacted-administrative-code/chapters")
        let sectionPattern = try NSRegularExpression(pattern: #"<section\s+id="([^"]+)""#)
        for chapter in 30000077...30000081 {
            let url = root.appendingPathComponent("\(chapter).html")
            let html = try String(contentsOf: url, encoding: .utf8)
            let source = html as NSString
            let expectedIDs = Set(sectionPattern.matches(in: html, range: NSRange(location: 0, length: source.length)).map { source.substring(with: $0.range(at: 1)) })
            let anchors = PublishedHTMLContentStore.anchors(in: url)
            XCTAssertFalse(expectedIDs.isEmpty)
            XCTAssertEqual(Set(anchors.map(\.anchorID)), expectedIDs, "Chapter \(chapter)")
            XCTAssertTrue(anchors.allSatisfy { $0.sectionNumber.hasPrefix("27-") })
            if chapter == 30000078 {
                XCTAssertEqual(anchors.first { $0.sectionNumber == "27-2017.4" }?.anchorID, "section-31001869")
            }
            if chapter == 30000081 {
                XCTAssertEqual(anchors.first { $0.sectionNumber == "27-2115" }?.anchorID, "section-31002017")
                XCTAssertEqual(anchors.first { $0.sectionNumber == "27-2116" }?.anchorID, "section-31002018")
            }
        }
    }

    func testAuthoredParentIdentityAndLegacyPublisherHeadingsCoexist() throws {
        let html = """
        <div id="rid-article" class="Article"><h6>Article 1: General</h6></div>
        <div id="rid-section" class="Section"><h6>1601.1 Scope.</h6></div>
        <section id="section-31002017"><h3 id="heading-alias">27-2115 Imposition of civil penalty.</h3><p>Body remains source text.</p></section>
        <section id="spaced"><h3>27- 2017.4. Violation for pests.</h3></section>
        """
        let anchors = PublishedHTMLContentStore.parseAnchors(in: html)
        XCTAssertEqual(anchors["1"]?.anchorID, "rid-article")
        XCTAssertEqual(anchors["1601.1"]?.anchorID, "rid-section")
        XCTAssertEqual(anchors["27-2115"]?.anchorID, "section-31002017")
        XCTAssertEqual(anchors["27-2115"]?.title, "Imposition of civil penalty.")
        XCTAssertEqual(anchors["27-2017.4"]?.anchorID, "spaced")
    }

    func testOpaqueReportedIDsCannotResolveByArticleSubstring() throws {
        let article = PublishedHTMLAnchor(sectionNumber: "1", title: "Article 1", anchorID: "article-one", level: 2)
        let section = PublishedHTMLAnchor(sectionNumber: "27-2115", title: "Civil penalty", anchorID: "section-31002017", level: 3)
        let anchors = [article, section]
        XCTAssertEqual(PublishedHTMLContentStore.anchor(matchingReportedID: section.anchorID, in: anchors), section)
        XCTAssertEqual(PublishedHTMLContentStore.anchor(matchingReportedID: "27-2115", in: anchors), section)
        XCTAssertNil(PublishedHTMLContentStore.anchor(matchingReportedID: "section-31002018", in: anchors))
        XCTAssertNil(PublishedHTMLContentStore.anchor(matchingReportedID: "unrelated-1", in: anchors))
        XCTAssertNil(PublishedHTMLContentStore.anchor(matchingReportedID: "", in: anchors))
    }
}

final class NativeNotebookRefreshDecisionTests: XCTestCase {
    func testProgrammaticPendingDraftRestoreDoesNotBecomeAnAutosaveEdit() {
        let saved = NativeNotebookEditableContent(title: "Saved", document: .empty, evidenceLinks: [])
        let restored = NativeNotebookEditableContent(title: "Pending draft", document: saved.document, evidenceLinks: [])
        var observation = NativeNotebookEditObservation()
        observation.reset(to: saved)
        observation.reset(to: restored)
        // Delayed title and document callbacks observe the applied live content.
        XCTAssertFalse(observation.consumeChange(to: restored))
        XCTAssertFalse(observation.consumeChange(to: restored))
        let pending = NativeNotebookSaveAttempt(clientMutationID: "original", cardID: "note",
                                                expectedVersion: 7, content: restored)
        let draft = NativeNotebookDraft(cardID: "note", version: 7, title: restored.title,
            document: restored.document, evidenceLinks: [], editedAt: Date(timeIntervalSince1970: 100),
            clientMutationID: "original", pendingSave: pending, baseContent: saved)
        XCTAssertEqual(NativeNotebookRefreshDecision.resolve(draft: draft, serverVersion: 8, serverContent: restored), .preservePending)
        XCTAssertEqual(draft.editedAt, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(draft.pendingSave, pending)
    }

    func testGenuineEditDuringRefreshIsObservedOnceDespiteDelayedApplyCallbacks() {
        let cached = NativeNotebookEditableContent(title: "Cached", document: .empty, evidenceLinks: [])
        var edited = cached
        edited.title = "Typed while refreshing"
        var observation = NativeNotebookEditObservation()
        observation.reset(to: cached)
        // The first callback may be from apply, but must inspect current content.
        XCTAssertTrue(observation.consumeChange(to: edited))
        XCTAssertFalse(observation.consumeChange(to: edited))
        let live = NativeNotebookDraft(cardID: "note", version: 7, title: edited.title,
            document: edited.document, evidenceLinks: [], clientMutationID: "edit", baseContent: cached)
        XCTAssertEqual(NativeNotebookRefreshDecision.resolve(draft: live, serverVersion: 7, serverContent: cached), .preserveDraft)
        observation.reset(to: edited) // Subsequent server acknowledgement.
        XCTAssertFalse(observation.consumeChange(to: edited))
        edited.title += " again"
        XCTAssertTrue(observation.consumeChange(to: edited))
    }

    func testRefreshUsesLiveEditInsteadOfCachedOpeningSnapshot() throws {
        let saved = NativeNotebookEditableContent(title: "Saved Note", document: .empty, evidenceLinks: [])
        var draft = NativeNotebookDraft(cardID: "note", version: 7, title: saved.title,
            document: saved.document, evidenceLinks: [], clientMutationID: "draft-revision", baseContent: saved)
        XCTAssertEqual(NativeNotebookRefreshDecision.resolve(draft: draft, serverVersion: 7, serverContent: saved), .applyServer)
        // A keystroke arrives while the refresh response is outstanding.
        draft.title = "Saved Note with an unsynced edit"
        XCTAssertEqual(NativeNotebookRefreshDecision.resolve(draft: draft, serverVersion: 7, serverContent: saved), .preserveDraft)
        XCTAssertEqual(NativeNotebookRefreshDecision.resolve(draft: draft, serverVersion: 8, serverContent: saved), .reviewConflict)
        let roundTrip = try JSONDecoder().decode(NativeNotebookDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(roundTrip.title, draft.title)
        XCTAssertEqual(roundTrip.version, 7)
        XCTAssertEqual(roundTrip.clientMutationID, "draft-revision")
    }

    func testRefreshKeepsUncertainOriginalMutationAheadOfNewerLocalEdit() {
        let submitted = NativeNotebookEditableContent(title: "Submitted", document: .empty, evidenceLinks: [])
        let pending = NativeNotebookSaveAttempt(clientMutationID: "original-mutation", cardID: "note",
                                                expectedVersion: 7, content: submitted)
        let draft = NativeNotebookDraft(cardID: "note", version: 7, title: "Newer local edit",
            document: submitted.document, evidenceLinks: [], clientMutationID: "newer-draft", pendingSave: pending,
            baseContent: submitted)
        XCTAssertEqual(NativeNotebookRefreshDecision.resolve(draft: draft, serverVersion: 8, serverContent: submitted), .preservePending)
        XCTAssertEqual(draft.pendingSave?.clientMutationID, "original-mutation")
        XCTAssertEqual(draft.pendingSave?.content, submitted)
        XCTAssertEqual(draft.version, 7)
    }

    func testRefreshAdoptsCleanOrAlreadyAcknowledgedContent() {
        let saved = NativeNotebookEditableContent(title: "Saved", document: .empty, evidenceLinks: [])
        XCTAssertEqual(NativeNotebookRefreshDecision.resolve(draft: nil, serverVersion: 9, serverContent: saved), .applyServer)
        let clean = NativeNotebookDraft(cardID: "note", version: 7, title: saved.title,
            document: saved.document, evidenceLinks: [], baseContent: saved)
        XCTAssertFalse(clean.hasUnsynchronizedChanges)
        XCTAssertEqual(clean.document, saved.document)
        XCTAssertEqual(NativeNotebookRefreshDecision.resolve(draft: clean, serverVersion: 9, serverContent: saved), .applyServer)
        var acknowledged = clean
        acknowledged.baseContent = NativeNotebookEditableContent(title: "Older", document: saved.document, evidenceLinks: [])
        XCTAssertTrue(acknowledged.hasUnsynchronizedChanges)
        XCTAssertEqual(acknowledged.document, saved.document)
        XCTAssertEqual(NativeNotebookRefreshDecision.resolve(draft: acknowledged, serverVersion: 7, serverContent: saved), .applyServer)
        acknowledged.openQuestions = []
        XCTAssertEqual(NativeNotebookRefreshDecision.resolve(draft: acknowledged, serverVersion: 9, serverContent: saved), .applyServer)
    }
}


final class ReaderBrowseHeaderSelectionTests: XCTestCase {
    func testAppendixReplacesChaptersAtTheRestingCardTopAndRestoresOnScrollBack() {
        func boundaries(appendixY: CGFloat) -> [ReaderBrowseHeadingBoundary] {
            [
                .init(order: 0, heading: .chapters, cardTop: -600),
                .init(order: 1, heading: .appendix, cardTop: appendixY)
            ]
        }
        let restingCardTop = ReaderBrowseHeaderSelection.cardTopInset
        XCTAssertEqual(ReaderBrowseHeaderSelection.heading(at: boundaries(appendixY: restingCardTop + 1)), .chapters)
        XCTAssertEqual(ReaderBrowseHeaderSelection.heading(at: boundaries(appendixY: restingCardTop)), .appendix)
        XCTAssertEqual(ReaderBrowseHeaderSelection.heading(at: boundaries(appendixY: -40)), .appendix)
        XCTAssertEqual(ReaderBrowseHeaderSelection.heading(at: boundaries(appendixY: restingCardTop + 1)), .chapters)
    }

    func testNextCodeGroupRestoresChaptersRegardlessOfPreferenceDeliveryOrder() {
        let boundaries: [ReaderBrowseHeadingBoundary] = [
            .init(order: 3, heading: .appendix, cardTop: 900),
            .init(order: 1, heading: .appendix, cardTop: -350),
            .init(order: 2, heading: .chapters, cardTop: ReaderBrowseHeaderSelection.cardTopInset),
            .init(order: 0, heading: .chapters, cardTop: -1000)
        ]
        XCTAssertEqual(ReaderBrowseHeaderSelection.heading(at: boundaries), .chapters)
    }

    func testAppendixOnlyAndNewSourceHaveNoStaleChapterHeading() {
        XCTAssertEqual(ReaderBrowseHeaderSelection.heading(at: [
            .init(order: 1, heading: .appendix, cardTop: 16)
        ]), .appendix)
        XCTAssertEqual(ReaderBrowseHeaderSelection.heading(at: []), .chapters)
        XCTAssertEqual(ReaderBrowseHeaderSelection.heading(at: [
            .init(order: 0, heading: .chapters, cardTop: 16),
            .init(order: 1, heading: .appendix, cardTop: 1000)
        ]), .chapters)
    }
}

final class ProjectReorderingTests: XCTestCase {
    func testProjectOrderPersistsAcrossEditionsAndEditsAndQueuesCompleteSyncRecords() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("project-order-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        }
        let store = try UserDataStore(databaseURL: url)
        let version = UserContentSyncCodeVersion.localNYC2022
        let otherVersion = UserContentSyncCodeVersion.localNYCEnactedAdministrative
        let fact = ProjectStructuredFact(id: "stories", key: "stories", label: "Stories", value: "3", status: "confirmed", source: "user", sourceText: "Field notes", updatedAt: nil)
        let a = try store.createFolder(name: "A", address: "1 Main Street", description: "Keep context", structuredFacts: [fact], colorHex: "#6674c8", codeVersion: version)
        let b = try store.createFolder(name: "B", address: "", description: "", colorHex: "#6674c8", codeVersion: otherVersion)
        let reference = try store.createFolder(name: "Reference", address: "", description: "", colorHex: "#6674c8", folderType: .reference, codeVersion: version)
        let c = try store.createFolder(name: "C", address: "", description: "", colorHex: "#6674c8", codeVersion: version)
        let referenceOrder = try XCTUnwrap(store.allFolders().first { $0.id == reference }).sortOrder
        for item in try store.pendingSyncQueueItems(limit: 100) { try store.markSyncQueueItemSynced(id: item.id) }

        try store.reorderProjects(ids: [c, a, b])
        let reopened = try UserDataStore(databaseURL: url)
        XCTAssertEqual(try reopened.allFolders().filter { $0.folderType == "project" }.map(\.id), [c, a, b])
        XCTAssertEqual(try XCTUnwrap(reopened.allFolders().first { $0.id == reference }).sortOrder, referenceOrder)
        let queued = try store.pendingSyncQueueItems(limit: 100)
        XCTAssertEqual(queued.count, 3)
        let account = SignedInAccount(appUserID: "apple:project-order", appleUserID: "project-order", displayName: "Project Order", signedInAt: Date())
        let records = try queued.map { item -> ServerProjectRecord in
            guard case .project(let record) = try ServerUserContentMutation(syncQueueItem: item, account: account) else {
                throw NSError(domain: "ProjectReorderingTests", code: 1)
            }
            return record
        }
        let aRecord = try XCTUnwrap(records.first { $0.localFolderID == a })
        XCTAssertEqual(aRecord.sortOrder, 1)
        XCTAssertEqual(aRecord.name, "A")
        XCTAssertEqual(aRecord.address, "1 Main Street")
        XCTAssertEqual(aRecord.description, "Keep context")
        XCTAssertEqual(aRecord.colorHex, "#6674c8")
        XCTAssertEqual(aRecord.structuredFacts, [fact])
        XCTAssertEqual(records.first { $0.localFolderID == b }?.codeVersion, UserContentSyncCodeVersion.server(otherVersion))
        try store.reorderProjects(ids: [c, a, b])
        XCTAssertEqual(try store.pendingSyncQueueItems(limit: 100).count, queued.count, "An unchanged order queues nothing")

        try store.updateFolder(id: a, name: "Edited A", address: "1 Main Street", description: "Edited context", structuredFacts: [fact], colorHex: "#6674c8", codeVersion: version)
        let edit = try XCTUnwrap(store.pendingSyncQueueItems(limit: 100).last)
        guard case .project(let editedRecord) = try ServerUserContentMutation(syncQueueItem: edit, account: account) else {
            return XCTFail("Expected a Project update")
        }
        XCTAssertEqual(editedRecord.sortOrder, 1, "Editing a Project must retain its order in sync")
        let d = try store.createFolder(name: "D", address: "", description: "", colorHex: "#6674c8", codeVersion: otherVersion)
        XCTAssertEqual(try store.allFolders().filter { $0.folderType == "project" }.map(\.id), [c, a, b, d], "New Projects append across code editions")
        let before = try store.allFolders().map(\.id)
        let pendingCount = try store.pendingSyncQueueItems(limit: 100).count
        XCTAssertThrowsError(try store.reorderProjects(ids: [c, a, b]))
        XCTAssertThrowsError(try store.reorderProjects(ids: [c, a, b, b]))
        XCTAssertEqual(try store.allFolders().map(\.id), before)
        XCTAssertEqual(try store.pendingSyncQueueItems(limit: 100).count, pendingCount)
    }
}


final class ProjectWorkflowSyncTests: XCTestCase {
    func testDashboardMatchesActiveDraftDespiteNewerIncompleteRemoteRecord() throws {
        let context = String(decoding: try JSONEncoder().encode(["project", "2152", ProjectOccupantLoadSource.codeVersion, "manual"]), as: UTF8.self)
        let records: [[String: Any]] = [
            ["id": "one", "context": context, "revision": 1, "updatedAt": "2026-12-22", "input": ["spaceName": "Cedar"]],
            ["id": "two", "context": context, "revision": 1, "updatedAt": "2026-12-23", "input": ["seating": "fixed"]],
            ["id": "three", "context": context, "revision": 1, "updatedAt": "2026-12-24", "input": ["spaceName": "Elm"]]
        ]
        let data = try JSONSerialization.data(withJSONObject: ["records": records, "active": [context: "one"]])
        let raw = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(try ProjectCalculatorDraft.dashboardDraft(raw: raw, projectID: "project")?.title, "Cedar")
        XCTAssertNil(try ProjectCalculatorDraft.dashboardDraft(raw: raw, projectID: "another"))
    }

    func testAttachmentLabelOnlyStripsTheExactLeadingSectionNumber() {
        var source = ResearchSource(id: "a", kind: "passage", sectionNumber: "1004.1",
                                    title: "1004.1 Design occupant load.", codePrefix: "BC")
        XCTAssertEqual(source.attachmentTitle, "BC 1004.1 Design occupant load.")
        source.title = "BC § 1004.1. Design occupant load."
        XCTAssertEqual(source.attachmentTitle, "BC 1004.1 Design occupant load.")
        source.title = "1004.1.3 Reference"
        XCTAssertEqual(source.attachmentTitle, "BC 1004.1 1004.1.3 Reference")
        source.title = "1004.1"
        XCTAssertEqual(source.attachmentTitle, "BC 1004.1")
        source.sectionNumber = nil
        XCTAssertEqual(source.attachmentTitle, "BC 1004.1")
    }

    func testCalculatorCardFindsLatestSyncedManualDraftWithoutOpeningCalculator() throws {
        func record(_ name: String, updated: String, mode: String = "manual", section: String = "2152") throws -> NotebookJSONValue {
            let context = try JSONEncoder().encode(["project", section, ProjectOccupantLoadSource.codeVersion, mode])
            return .object([
                "id": .string("calculation-\(name)"),
                "context": .string(String(decoding: context, as: UTF8.self)),
                "version": .number(2), "updatedAt": .string(updated),
                "input": .object(["spaceName": .string(name)])
            ])
        }
        let records: [NotebookJSONValue] = try [
            record("Classroom", updated: "2026-12-12T13:00:00Z"),
            record("Cedar", updated: "2026-12-12T14:00:00Z"),
            record("Assistant", updated: "2026-12-12T15:00:00Z", mode: "answer:a"),
            record("Other section", updated: "2026-12-12T16:00:00Z", section: "9999"),
            record("  ", updated: "2026-12-12T17:00:00Z")
        ]
        let response = CalculationResponse(revision: "revision", unchanged: false, calculations: records, calculation: nil)
        XCTAssertEqual(ProjectCalculatorDraft.latestSyncedDraft(response, projectID: "project")?.title, "Cedar")
        XCTAssertNil(ProjectCalculatorDraft.latestSyncedDraft(response, projectID: "other"))
    }

    func testNoteHistoryGroupsSeparateTheLastWeekFromTheLastMonth() throws {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let dates = HistoryListDates(now: now)
        XCTAssertEqual(dates.label(for: Calendar.current.date(byAdding: .day, value: -7, to: now)), "7 days")
        XCTAssertEqual(dates.label(for: Calendar.current.date(byAdding: .day, value: -8, to: now)), "30 days")
    }

    func testCalculatorUsesBundledSourceAndAppendsToAnExistingCitedNote() throws {
        let source = try ProjectOccupantLoadSource.load()
        XCTAssertEqual(source.source.sectionID, "2152")
        XCTAssertEqual(source.source.codeVersion, UserContentSyncCodeVersion.server(UserContentSyncCodeVersion.localNYC2022))
        XCTAssertTrue(source.blocks.contains { $0.html?.contains("Function of Space") == true })
        XCTAssertTrue(source.excerpt.contains("permanent fixtures and amenities"))

        let id = try XCTUnwrap(UUID(uuidString: "4D625B79-2D75-49F6-A2EC-E45417ACB82A"))
        let oldDraftStore = #"""
        {"version":1,"records":[{"id":"prior-calculation","context":"[\"project\",\"2152\",\"\#(ProjectOccupantLoadSource.codeVersion)\",\"manual\"]","input":{"spaceName":"Classroom","tableRowID":"bc-1004.1.3:Educational — Classroom area","area":"101","seating":"without-fixed-seating","areaMeasurementBasis":"net"},"revision":1,"updatedAt":"2026-11-23T16:48:00Z"}],"active":{"[\"project\",\"2152\",\"\#(ProjectOccupantLoadSource.codeVersion)\",\"manual\"]":"prior-calculation"}}
        """#
        let engine = try ProjectCalculatorEngine(source: source, projectID: "project", drafts: oldDraftStore)
        XCTAssertEqual(engine.rows.count, 52)
        XCTAssertTrue(engine.rows.contains { $0.method == .fixed })
        XCTAssertTrue(engine.rows.contains { $0.method == .special })
        let draft = try engine.open()
        XCTAssertEqual(draft.record.id, "prior-calculation")
        XCTAssertEqual(draft.record.input["spaceName"], "Classroom")
        XCTAssertTrue(draft.result.valid)
        XCTAssertEqual(draft.result.previewPeople, 6)

        let custom = try engine.update(draft.record, input: draft.record.input.merging([
            "factorMode": "custom", "factor": "48", "customReason": "User-entered reference"
        ], uniquingKeysWith: { _, next in next }))
        XCTAssertTrue(custom.result.valid)
        XCTAssertEqual(custom.result.previewPeople, 3)
        XCTAssertEqual(custom.record.input["tableFactor"], "20")
        let restoredEngine = try ProjectCalculatorEngine(source: source, projectID: "project", drafts: custom.raw)
        XCTAssertEqual(try restoredEngine.open().result.previewPeople, 3)
        XCTAssertFalse(try engine.create().result.valid)
        XCTAssertEqual(try engine.open(draft.record.id).result.previewPeople, 3)

        let original = NotebookBlock.paragraph("Keep the existing Note.")
        let existing = NotebookCard(id: "existing-note", version: 2, createdAt: "", updatedAt: "",
            projectIDs: ["project"], title: "Site visit", document: NotebookDocument(document: [original]))
        let request = try engine.note(input: draft.record.input, id: id, createdAt: "2026-11-23T16:48:00Z")
        XCTAssertTrue(request.blocks.flatMap { $0.content ?? [] }.contains { $0.text?.contains("6 people") == true })
        let saved = try request.adding(to: existing, projectID: "project", source: source)
        XCTAssertEqual(saved.document.document, [original] + request.blocks)
        XCTAssertEqual(saved.links.first?.source, source.source)
        XCTAssertEqual(saved.links.first?.notebookCardID, existing.id)
        XCTAssertEqual(saved.links.first?.passages.first?.exact, source.excerpt)
        XCTAssertEqual(try request.adding(to: existing, projectID: "project", source: source).links, saved.links,
            "Retrying a Note save must preserve the evidence payload.")
    }

    func testWorkflowQueueFailureRollsBackSavedFields() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("workflow-rollback-\(UUID().uuidString).sqlite")
        defer { for suffix in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        let store = try UserDataStore(databaseURL: url)
        let version = UserContentSyncCodeVersion.localNYC2022
        let id = try store.createFolder(name: "Original", address: "", description: "Original context", colorHex: "#6674c8", codeVersion: version)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_exec(database, "CREATE TRIGGER fail_workflow_queue BEFORE INSERT ON sync_queue BEGIN SELECT RAISE(FAIL, 'synthetic queue failure'); END;", nil, nil, nil), SQLITE_OK)
        XCTAssertThrowsError(try store.updateProjectWorkflow(id: id, openQuestions: [.init(question: "Must not claim saved")], recordsChecklist: nil, codeVersion: version))
        XCTAssertEqual(try store.allFolders().first?.openQuestions, [])
        XCTAssertThrowsError(try store.updateFolder(id: id, name: "Must roll back", address: "", description: "New context", colorHex: "#6674c8", codeVersion: version))
        XCTAssertEqual(try store.allFolders().first?.name, "Original")
        XCTAssertEqual(try store.allFolders().first?.description, "Original context")
    }

    func testMetadataUpdatesOmitAcknowledgedWorkflowsAndOnlySendEditedList() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("workflow-intent-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try UserDataStore(databaseURL: root.appendingPathComponent("user.sqlite"))
        let version = UserContentSyncCodeVersion.localNYC2022
        let id = try store.createFolder(name: "Project", address: "", description: "", colorHex: "#6674c8", codeVersion: version)
        let records = [ProjectChecklistRecord(label: "Survey", status: .requested)]
        try store.updateProjectWorkflow(id: id, openQuestions: [.init(question: "Original")], recordsChecklist: records, codeVersion: version)
        for queued in try store.pendingSyncQueueItems(limit: 100) { try store.markSyncQueueItemSynced(id: queued.id) }
        try store.updateFolder(id: id, name: "Renamed", address: "", description: "New context", colorHex: "#6674c8", codeVersion: version)
        let metadata = try XCTUnwrap(store.pendingSyncQueueItems(limit: 100).last)
        XCTAssertNil(metadata.payload.values["openQuestions"], "Unrelated edits leave newer web Questions untouched")
        XCTAssertNil(metadata.payload.values["recordsChecklist"])
        let questions = [ProjectOpenQuestion(question: "Edited on phone")]
        try store.updateProjectWorkflow(id: id, openQuestions: questions, recordsChecklist: nil, codeVersion: version)
        let edit = try XCTUnwrap(store.pendingSyncQueueItems(limit: 100).last)
        XCTAssertNotNil(edit.payload.values["openQuestions"])
        XCTAssertNil(edit.payload.values["recordsChecklist"], "A Questions edit cannot overwrite a newer web Checklist")
        XCTAssertEqual(try store.allFolders().first?.recordsChecklist, records)
        // A later metadata mutation must retain intentional edits not yet synced.
        try store.updateFolder(id: id, name: "Renamed again", address: "", description: "", colorHex: "#6674c8", codeVersion: version)
        XCTAssertEqual(try store.pendingSyncQueueItems(limit: 100).last?.payload.values["openQuestions"], edit.payload.values["openQuestions"])
    }

    func testReorderKeepsPendingWorkflowEditsIsolatedAcrossProjects() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try UserDataStore(databaseURL: directory.appendingPathComponent("user.sqlite"))
        let firstVersion = UserContentSyncCodeVersion.localNYC2022
        let secondVersion = UserContentSyncCodeVersion.localNYC2014
        let first = try store.createFolder(name: "First", address: "", description: "", colorHex: "#6674c8", codeVersion: firstVersion)
        let second = try store.createFolder(name: "Second", address: "", description: "", colorHex: "#6674c8", codeVersion: secondVersion)
        let questions = [ProjectOpenQuestion(question: "Confirm tenant use")]
        let checklist = [ProjectChecklistRecord(label: "Survey")]
        try store.updateProjectWorkflow(id: first, openQuestions: questions, recordsChecklist: nil, codeVersion: firstVersion)
        try store.updateProjectWorkflow(id: second, openQuestions: nil, recordsChecklist: checklist, codeVersion: secondVersion)

        try store.reorderProjects(ids: [second, first])
        let payloads = try store.pendingSyncQueueItems(limit: 100).map(\.payload)
        let firstValues = try XCTUnwrap(payloads.last { $0.folderID == first }?.values)
        let secondValues = try XCTUnwrap(payloads.last { $0.folderID == second }?.values)
        let firstQuestions = try XCTUnwrap(firstValues["openQuestions"])
        let secondChecklist = try XCTUnwrap(secondValues["recordsChecklist"])
        XCTAssertEqual(try JSONDecoder().decode([ProjectOpenQuestion].self, from: Data(firstQuestions.utf8)), questions)
        XCTAssertEqual(try JSONDecoder().decode([ProjectChecklistRecord].self, from: Data(secondChecklist.utf8)), checklist)
        XCTAssertNil(firstValues["recordsChecklist"])
        XCTAssertNil(secondValues["openQuestions"])
    }

    @MainActor
    func testProjectContextEditPreservesLegacyWorkflowData() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("workflow-fences-\(UUID().uuidString).sqlite")
        let suite = "workflow-fences-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            for suffix in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        }
        let store = try UserDataStore(databaseURL: url)
        let version = UserContentSyncCodeVersion.localNYC2022
        let folderID = try store.createFolder(name: "Project", address: "", description: "", colorHex: CodeFolder.defaultColorHex,
                                             codeVersion: version)
        let records = [ProjectChecklistRecord(label: "Survey", status: .requested)]
        let questions = [ProjectOpenQuestion(question: "Is the survey current?", answer: "Requested")]
        try store.updateProjectWorkflow(id: folderID, openQuestions: questions, recordsChecklist: records, codeVersion: version)

        LocalEntitlementService.setDebugPlan(.pro, defaults: defaults)
        let library = CodeLibraryViewModel(userContentRepository: store, preferencesDefaults: defaults,
            entitlementService: LocalEntitlementService(defaults: defaults),
            loadsInitialContent: true, loadsPersistedAccount: false, ownsAccountSync: false)
        for _ in 0..<600 where !library.isInitialContentLoaded { try await Task.sleep(for: .milliseconds(100)) }
        let original = try XCTUnwrap(library.folder(id: folderID))
        XCTAssertTrue(library.updateFolder(original, name: original.name, address: "100 Acceptance Court",
                                           description: "Updated context", colorHex: original.colorHex))

        let updated = try XCTUnwrap(store.allFolders().first { $0.id == folderID })
        XCTAssertEqual(updated.description, "Updated context")
        XCTAssertEqual(updated.recordsChecklist, records)
        XCTAssertEqual(updated.openQuestions, questions)
    }

    func testWorkflowUpgradeRequiresFreshServerCheckpoint() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("workflow-upgrade-\(UUID().uuidString).sqlite")
        defer { for suffix in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        let store = try UserDataStore(databaseURL: url)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_exec(database, "INSERT INTO sync_checkpoints (account_user_id, backend_name, schema_version, payload_json) VALUES ('workflow-user', 'cloud', 1, '{}');", nil, nil, nil), SQLITE_OK)
        XCTAssertNil(try store.loadSyncCheckpoint(accountUserID: "workflow-user", backendName: "cloud"), "Older native checkpoints must not skip loading existing web Questions and Checklist")
    }

    func testWebWorkflowImportsEditsAndSurvivesProjectMetadataAndReordering() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("workflow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("user.sqlite")
        let store = try UserDataStore(databaseURL: url)
        let version = UserContentSyncCodeVersion.localNYC2022
        let json = Data("""
        {"id":"web-project","userID":"workflow-user","codeVersion":"nyc-2022",
         "clientID":"workflow-project","localFolderID":123,"name":"Web Project","address":"1 Main St",
         "description":"Keep context","colorHex":"#6674c8","sortOrder":0,
         "updatedAt":"2026-11-13T14:00:00Z",
         "openQuestions":[{"id":"q1","question":"Is a survey needed?","answer":"Obtain the current survey."}],
         "recordsChecklist":[{"id":"r1","label":"Survey","status":"requested"}]}
        """.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let web = try decoder.decode(ServerProjectRecord.self, from: json)
        try store.applyServerUserContentMutation(.project(web))
        var local = try XCTUnwrap(store.allFolders().first)
        XCTAssertEqual(local.openQuestions, web.openQuestions)
        XCTAssertEqual(local.recordsChecklist?.first?.status, .requested)
        XCTAssertEqual(local.recordsChecklist?.first?.note, "")
        let editedQuestions = [ProjectOpenQuestion(id: "q1", question: "Is a survey needed?", answer: "Yes, requested today.")]
        let editedRecords = [ProjectChecklistRecord(id: "r1", label: "Survey", status: .received, note: "Received on phone")]
        try store.updateProjectWorkflow(id: local.id, openQuestions: editedQuestions, recordsChecklist: nil, codeVersion: local.codeVersion)
        XCTAssertEqual(try store.allFolders().first?.recordsChecklist, local.recordsChecklist)
        try store.updateProjectWorkflow(id: local.id, openQuestions: nil, recordsChecklist: editedRecords, codeVersion: local.codeVersion)
        try store.updateFolder(id: local.id, name: "Renamed", address: local.address, description: "Edited context", colorHex: local.colorHex, codeVersion: local.codeVersion)
        let other = try store.createFolder(name: "Other", address: "", description: "", colorHex: "#6674c8", codeVersion: version)
        try store.reorderProjects(ids: [other, local.id])
        let reopened = try UserDataStore(databaseURL: url)
        local = try XCTUnwrap(reopened.allFolders().first { $0.clientID == "workflow-project" })
        XCTAssertEqual(local.openQuestions, editedQuestions)
        XCTAssertEqual(local.recordsChecklist, editedRecords)
        let account = SignedInAccount(appUserID: "workflow-user", appleUserID: "workflow", displayName: "Workflow", signedInAt: Date())
        let queued = try XCTUnwrap(store.pendingSyncQueueItems(limit: 100).last { $0.entityType == .folder && $0.payload.folderID == local.id })
        guard case .project(let outbound) = try ServerUserContentMutation(syncQueueItem: queued, account: account) else { return XCTFail("Expected project") }
        XCTAssertEqual(outbound.openQuestions, editedQuestions)
        XCTAssertEqual(outbound.recordsChecklist, editedRecords)
        let remote = try UserDataStore(databaseURL: root.appendingPathComponent("remote.sqlite"))
        try remote.applyServerUserContentMutation(.project(outbound))
        XCTAssertEqual(try remote.allFolders().first?.openQuestions, editedQuestions)
        XCTAssertEqual(try remote.allFolders().first?.recordsChecklist, editedRecords)
        // Legacy clients omit workflow fields; omission preserves known content.
        let legacy = ServerProjectRecord(id: outbound.id, userID: outbound.userID, codeVersion: outbound.codeVersion,
            clientID: outbound.clientID, localFolderID: outbound.localFolderID, name: "Legacy rename", address: "", description: "",
            colorHex: outbound.colorHex, sortOrder: 0, archivedAt: nil, updatedAt: Date(), deletedAt: nil)
        try remote.applyServerUserContentMutation(.project(legacy))
        XCTAssertEqual(try remote.allFolders().first?.openQuestions, editedQuestions)
        XCTAssertEqual(try remote.allFolders().first?.recordsChecklist, editedRecords)
        try store.updateProjectWorkflow(id: local.id, openQuestions: [], recordsChecklist: [], codeVersion: local.codeVersion)
        XCTAssertEqual(try store.allFolders().first { $0.id == local.id }?.openQuestions, [])
        XCTAssertEqual(try store.allFolders().first { $0.id == local.id }?.recordsChecklist, [])
    }

    func testWorkflowValidationRejectsInvalidEditsWithoutMutatingSavedRecords() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("workflow-invalid-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try UserDataStore(databaseURL: root.appendingPathComponent("user.sqlite"))
        let version = UserContentSyncCodeVersion.localNYC2022
        let id = try store.createFolder(name: "Project", address: "", description: "", colorHex: "#6674c8", codeVersion: version)
        let q = ProjectOpenQuestion(id: "q", question: "Keep this", answer: "")
        try store.updateProjectWorkflow(id: id, openQuestions: [q], recordsChecklist: nil, codeVersion: version)
        XCTAssertThrowsError(try store.updateProjectWorkflow(id: id, openQuestions: [q, q], recordsChecklist: nil, codeVersion: version))
        XCTAssertThrowsError(try store.updateProjectWorkflow(id: id, openQuestions: nil, recordsChecklist: [.init(label: " ")], codeVersion: version))
        XCTAssertThrowsError(try ProjectOpenQuestion.validate([.init(question: String(repeating: "😀", count: 1001))]))
        XCTAssertEqual(try store.allFolders().first?.openQuestions, [q])
        XCTAssertEqual(try store.allFolders().first?.recordsChecklist, [])
    }
}

extension EntitlementAndSyncContractTests {
    func testResearchPassageAttachment() throws {
        let version = UserContentSyncCodeVersion.canonicalNYC2022
        let passage = try XCTUnwrap(AssistantPassage(title: "2022 · BC 101", version: version,
            sectionID: 42, text: "  A façade\nwith openings.  "))
        XCTAssertEqual(passage.request.sectionID, "42")
        XCTAssertEqual(passage.request.codeVersion, version)
        XCTAssertEqual(passage.request.selectedText, "A façade\nwith openings.")
        XCTAssertNil(AssistantPassage(title: "", version: version, sectionID: 42, text: " \n"))
        XCTAssertNil(AssistantPassage(title: "", version: "", sectionID: 42, text: "text"))
    }
}

extension EntitlementAndSyncContractTests {
    func testIndependentAssistantNoteAttachments() throws {
        let question = String(repeating: "Q", count: 2000)
        let note = AssistantNoteAttachment(id: "one", title: "Title", text: String(repeating: "a", count: 49997) + "END")
        let second = AssistantNoteAttachment(id: "two", title: "More", text: note.text)
        XCTAssertTrue(AssistantNoteAttachment.fits([note, second]))
        XCTAssertFalse(AssistantNoteAttachment.fits([note, second, note]))
        let attempt = ResearchQuestionAttempt(id: "request", question: question, noteAttachments: [note, second])
        let data = try JSONEncoder().encode(attempt)
        let retry = try JSONDecoder().decode(ResearchQuestionAttempt.self, from: data).retryAttempt
        XCTAssertEqual(retry.question, question)
        XCTAssertEqual(retry.noteAttachments, [note, second])
        let legacy = try JSONDecoder().decode(ResearchQuestionAttempt.self, from: Data(#"{"id":"old","question":"Old question"}"#.utf8))
        XCTAssertNil(legacy.noteAttachments)
    }
}
