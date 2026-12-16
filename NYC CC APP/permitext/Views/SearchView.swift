import SwiftUI
import os.signpost
import UIKit

private let searchTypingDelay: Duration = .milliseconds(250)

struct SearchSessionSnapshot: Codable, Equatable, Sendable {
    var query = ""
    var codeSectionIDs: Set<Int64> = []
    var resultPositionID: String?
    var historyPositionID: String?
    var selectedResultID: Int64?
    var selectedResultIdentity: String?

    static let cacheScope = "search-session"

    // Keep UI-only selection and filters transient. Read earlier history-only snapshots.
    private struct HistoryPosition: Codable, Sendable {
        var historyPositionID: String?
        var lastQuery: String?
        var lastResult: String?
    }

    static func canRestoreQuery(original: String, current: String, originalGeneration: UInt64, currentGeneration: UInt64) -> Bool {
        original == current && originalGeneration == currentGeneration
    }

    static func load(cache: ProjectHubOfflineCache, accountID: String, version: String) throws -> Self {
        let history = try cache.load(HistoryPosition.self, accountID: accountID, projectID: version, scope: cacheScope)
        return Self(query: history?.value.lastQuery ?? "", resultPositionID: history?.value.lastResult,
                    historyPositionID: history?.value.historyPositionID)
    }

    func save(cache: ProjectHubOfflineCache, accountID: String, version: String) throws {
        try cache.store(HistoryPosition(historyPositionID: historyPositionID, lastQuery: query.isEmpty ? nil : query,
                                        lastResult: query.isEmpty ? nil : resultPositionID),
            accountID: accountID, projectID: version, scope: Self.cacheScope)
    }
}

struct SearchWorkspaceScope: Hashable, Sendable {
    let accountID: String
    let projectID: String?

    var storageID: String { projectID.map { "project:\($0)" } ?? "all-installed-editions" }
}

@MainActor
enum RunningSearchSessions {
    static var snapshots: [SearchWorkspaceScope: SearchSessionSnapshot] = [:]
    static var nextRevision: UInt64 = 0
    static var deletionGenerations: [String: UInt64] = [:]

    static func save(_ snapshot: SearchSessionSnapshot, scope: SearchWorkspaceScope, historyPositionChanged: Bool) {
        snapshots[scope] = snapshot
        guard historyPositionChanged else { return }
        nextRevision &+= 1
        let revision = nextRevision
        Task { await SearchSessionPersistence.shared.save(snapshot, scope: scope, revision: revision) }
    }

    static func flush(scope: SearchWorkspaceScope) {
        guard let snapshot = snapshots[scope] else { return }
        nextRevision &+= 1
        let revision = nextRevision
        Task { await SearchSessionPersistence.shared.save(snapshot, scope: scope,
            revision: revision, flushImmediately: true) }
    }

    static func remove(accountID: String) {
        deletionGenerations[accountID, default: 0] &+= 1
        snapshots = snapshots.filter { $0.key.accountID != accountID }
    }
}

/// Private continuity, separate from the public completed-result cache. Actor
/// isolation keeps disk work off the UI executor and serializes persistence.
actor SearchSessionPersistence {
    static let shared = SearchSessionPersistence()
    private let cache: ProjectHubOfflineCache
    private var revisions: [SearchWorkspaceScope: UInt64] = [:]
    private var pending: [SearchWorkspaceScope: SearchSessionSnapshot] = [:]

    init(cache: ProjectHubOfflineCache = ProjectHubOfflineCache()) { self.cache = cache }

    func load(scope: SearchWorkspaceScope) -> SearchSessionSnapshot {
        guard !cache.isAccountDeleted(accountID: scope.accountID) else { return SearchSessionSnapshot() }
        if let snapshot = pending[scope] {
            return SearchSessionSnapshot(query: snapshot.query, resultPositionID: snapshot.resultPositionID,
                                         historyPositionID: snapshot.historyPositionID)
        }
        return (try? SearchSessionSnapshot.load(cache: cache, accountID: scope.accountID, version: scope.storageID)) ?? SearchSessionSnapshot()
    }

    func flush() {
        for (scope, snapshot) in pending {
            try? snapshot.save(cache: cache, accountID: scope.accountID, version: scope.storageID)
        }
        pending.removeAll()
    }

    func save(_ snapshot: SearchSessionSnapshot, scope: SearchWorkspaceScope, revision: UInt64, flushImmediately: Bool = false) async {
        guard revision > (revisions[scope] ?? 0) else { return }
        revisions[scope] = revision
        pending[scope] = snapshot
        // Coalesce rapid scroll updates to the recent passages list.
        if !flushImmediately { try? await Task.sleep(for: .milliseconds(100)) }
        guard revisions[scope] == revision, pending[scope] != nil else { return }
        defer { pending.removeValue(forKey: scope) }
        // The cache's deletion tombstone rejects writes after account deletion.
        try? snapshot.save(cache: cache, accountID: scope.accountID, version: scope.storageID)
    }
}

struct SearchReaderRoute: Hashable {
    var sharedHeading: String? = nil
    let sectionID: Int64
    let sourceVersion: String?
    let codeSectionID: Int64?
    let chapterNumber: String?
    let sectionNumber: String?
    let title: String?
    let kind: CodeSectionKind?
    let fireSubsection: NativeFireCodeSubsection?

    init(sectionID: Int64, sourceVersion: String? = nil, codeSectionID: Int64? = nil) {
        self.sectionID = sectionID
        self.sourceVersion = sourceVersion
        self.codeSectionID = codeSectionID
        self.chapterNumber = nil
        self.sectionNumber = nil
        self.title = nil
        self.kind = nil
        self.fireSubsection = nil
    }

    init(result: CodeSearchResult) {
        sectionID = result.id
        sourceVersion = result.sourceVersion
        codeSectionID = result.codeSectionID
        chapterNumber = result.chapterNumber
        sectionNumber = result.sectionNumber
        title = result.title
        kind = result.kind
        fireSubsection = result.fireSubsection
    }
}


/// Prepared offscreen without changing either main Reader's edition or viewport.
@MainActor
struct PreparedSearchReaderDestination: Identifiable {
    let library: CodeLibraryViewModel
    let chapter: CodeChapter
    let section: CodeSectionSummary
    let nativeOpening: NativeReaderPreparedOpening?
    let passage: ReaderView.PreparedPassage?
    let fireSubsection: NativeFireCodeSubsection?

    var isSharedCitation = false

    nonisolated var id: ObjectIdentifier { ObjectIdentifier(library) }

    var canReusePreparedChapter: Bool { nativeOpening != nil }

    var chapterOpeningSection: CodeSectionSummary {
        guard let fireSubsection else { return section }
        return CodeSectionSummary(id: section.id, chapterNumber: chapter.chapterNumber,
                                  sectionNumber: fireSubsection.number, title: fireSubsection.heading,
                                  kind: section.kind)
    }

    static func prepare(route: SearchReaderRoute, sharedLibrary: CodeLibraryViewModel,
                        prepareChapter: Bool = true, searchQuery: String? = nil) async throws -> Self {
        try Task.checkCancellation()
        let context = sharedLibrary.captureCodeSourceNavigationContext()
        let revision = sharedLibrary.activeCodeSourceRevision
        let sourceVersion = route.sourceVersion ?? sharedLibrary.selectedVersion?.codeVersion
        guard let sourceVersion,
              let version = sharedLibrary.availableVersions.first(where: {
                  UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.server(sourceVersion)
              }) else { throw PreparationError.unavailable }
        var verifiedSource: ActiveCodeSourceIdentity?
        if version.contentKind == .authored {
            guard context != nil else { throw PreparationError.unavailable }
            let access = await sharedLibrary.authoredSourceNavigationAccess(sectionID: route.sectionID,
                canonicalEdition: sourceVersion, categoryID: route.codeSectionID)
            try Task.checkCancellation()
            guard sharedLibrary.captureCodeSourceNavigationContext() == context else { throw CancellationError() }
            switch access {
            case .allowed(let target): verifiedSource = target.source
            case .requiresEnable(let target): throw PreparationError.requiresEnable(target)
            case .unavailable: throw PreparationError.unavailable
            }
        }
        let library = sharedLibrary.makeSearchReaderLibrary(sourceVersion: sourceVersion)
        guard await library.prepareCodeVersionForEvidence(sourceVersion),
              library.selectedVersionFileName == version.fileName else {
            throw PreparationError.unavailable
        }
        try Task.checkCancellation()
        let chapter: CodeChapter
        let section: CodeSectionSummary
        if let target = library.searchReaderTarget(sectionID: route.sectionID) {
            chapter = target.chapter
            section = target.section
        } else if let chapterNumber = route.chapterNumber, let sectionNumber = route.sectionNumber,
           let title = route.title, let kind = route.kind,
           let matched = library.chapters(for: route.codeSectionID).first(where: {
               $0.chapterNumber.caseInsensitiveCompare(chapterNumber) == .orderedSame
           }) {
            chapter = matched
            section = CodeSectionSummary(id: route.sectionID, chapterNumber: chapterNumber,
                sectionNumber: sectionNumber, title: title, kind: kind)
        } else {
            guard let detail = await library.loadSectionDetailsAsync(sectionIDs: [route.sectionID]).first,
                  let matched = library.chapters(for: detail.codeSectionID).first(where: {
                      $0.chapterNumber.caseInsensitiveCompare(detail.chapterNumber) == .orderedSame
                  }) else { throw PreparationError.unavailable }
            chapter = matched
            section = CodeSectionSummary(id: detail.id, chapterNumber: detail.chapterNumber,
                sectionNumber: detail.sectionNumber, title: detail.title, kind: detail.kind)
        }
        try Task.checkCancellation()
        var passage: ReaderView.PreparedPassage?
        if !prepareChapter, let readerContext = library.captureCodeSourceNavigationContext(),
           let detail = await library.loadSectionDetailAsync(sectionID: section.id) {
            if let verifiedSource {
                guard let category = library.codeSections.first(where: { $0.id == detail.codeSectionID }),
                      CodeLibraryViewModel.activeSourceIdentity(version: version, category: category) == verifiedSource
                else { throw PreparationError.unavailable }
            }
            passage = ReaderView.PreparedPassage(detail: detail, versionFileName: version.fileName, context: readerContext)
            #if PERMITEXT_LOCAL_PERFORMANCE
            LocalPerformanceRecorder.record(.passageDataReady)
            #endif
            os_signpost(.event, log: AppSignpost.reader, name: "passageDataReady")
        }
        var nativeOpening: NativeReaderPreparedOpening?
        if prepareChapter, let sourceURL = library.authoredHTMLStore(for: chapter).chapterURL(chapterNumber: chapter.chapterNumber),
           let nativeRoute = await NativeReaderDocumentStore.shared.rolloutRoute(for: sourceURL) {
            // Invalid/unsupported native content still takes the Reader's existing
            // HTML fallback. Never substitute a different edition or source.
            if let prepared = try? await NativeReaderDocumentStore.shared.loadPreparedDocument(for: nativeRoute) {
                let sectionNumber = route.sharedHeading ?? route.fireSubsection?.number ?? section.sectionNumber
                let headingTarget = NativeReaderLocationResolver.initialBlockID(in: prepared.document, prepared: prepared,
                    rememberedBlockID: nil, rememberedAnchorID: nil, initialAnchorID: nil,
                    initialSectionNumber: sectionNumber,
                    initialSectionTitle: route.fireSubsection?.heading ?? section.displayTitle)
                let query = searchQuery ?? ""
                let match = await Self.searchOpeningBlock(in: prepared, headingTarget: headingTarget, query: query)
                let highlightedTarget: Int? = headingTarget.flatMap { heading in
                    guard searchQuery != nil, let index = prepared.navigationIndex[heading]?.sectionTargetIndex,
                          let number = prepared.sectionTargets[index].sectionNumber,
                          NativeReaderLocationResolver.normalizedSectionNumber(number) ==
                            NativeReaderLocationResolver.normalizedSectionNumber(sectionNumber) else { return nil }
                    return index
                }
                nativeOpening = NativeReaderPreparedOpening(route: nativeRoute, prepared: prepared,
                    initialBlockID: route.sharedHeading == chapter.chapterNumber ? prepared.displayBlocks.first?.id :
                        (route.sharedHeading != nil ? headingTarget : (query.isEmpty ? nil : match ?? headingTarget)), searchResultTargetIndex: highlightedTarget)
                if let target = match ?? headingTarget, let index = prepared.navigationIndex[target]?.displayIndex {
                    let range = NativeReaderAttributedTextPrefetchPlanner.indexRange(
                        blockCount: prepared.displayBlocks.count, centerIndex: index, direction: 1)
                    await NativeReaderAttributedTextCache.shared.prewarm(
                        items: NativeReaderAttributedTextPrefetchPlanner.items(for: prepared.displayBlocks[range], routeID: nativeRoute.id),
                        theme: library.readerTheme, accentColor: library.accentColor(for: chapter.codeSectionID))
                }
            }
        }
        try Task.checkCancellation()
        guard sharedLibrary.activeCodeSourceRevision == revision,
              sharedLibrary.captureCodeSourceNavigationContext() == context else { throw CancellationError() }
        return Self(library: library, chapter: chapter, section: section, nativeOpening: nativeOpening, passage: passage,
                    fireSubsection: route.fireSubsection, isSharedCitation: route.sharedHeading != nil)
    }

    private static func searchOpeningBlock(in prepared: NativeReaderPreparedDocument,
                                           headingTarget: String?, query: String) async -> String? {
        let phrase = NativeSearchCitation(query).query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard phrase.contains(where: \.isLetter),
              let headingTarget, let location = prepared.navigationIndex[headingTarget] else { return nil }
        return await Task.detached(priority: .userInitiated) {
            for block in prepared.displayBlocks[location.displayIndex...] {
                guard prepared.navigationIndex[block.id]?.sectionTargetIndex == location.sectionTargetIndex else { break }
                let text = NativeReaderSearchIndex.searchableText(for: block.block)
                if !NativeReaderSearchIndex.exactRanges(of: phrase, in: text).isEmpty { return block.id }
            }
            return nil
        }.value
    }

    enum PreparationError: LocalizedError {
        case unavailable
        case requiresEnable(ActiveCodeSourceNavigationTarget)
        var errorDescription: String? { "per codes could not locate this section in its installed code edition." }
    }
}

private struct SearchChapterReuseContext: Equatable {
    let workspace: SearchWorkspaceScope
    let query: String
    let source: CodeLibraryViewModel.CodeSourceNavigationContext
    let contentRevision: UUID
    let bookmarkRevision: Int
}

struct SearchView: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var historyCollection: HistoryCollection?
    @State private var isHistorySheetPresented = false
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var searchesProject = false
    private enum HistoryCollection: String, Identifiable {
        case recent = "Recent searches", pinned = "Pinned searches", viewed = "Last opened"
        var id: String { rawValue }
    }
    @State private var showsOpeningIndicator = false
    @State private var query = ""
    @State private var previewLimiter = SearchPreviewLimiter(limit: 2)
    @State private var resultPreviews: [String: String] = [:]
    @State private var resultParentLabels: [String: String] = [:]
    @State private var expandedSearchGroups: Set<String> = []
    @State private var searchFilterCodeSectionIDs: Set<Int64>
    @State private var searchNavigationPath = NavigationPath()
    @State private var preparedDestinations: [SearchReaderRoute: PreparedSearchReaderDestination] = [:]
    @State private var preparedChapterReuseContext: SearchChapterReuseContext?
    @State private var passageDetail: (prepared: PreparedSearchReaderDestination, opening: EvidenceReaderOpening)?
    @State private var definitionCard = ReaderDefinitionCardState()
    @State private var chapterPrewarmer = SearchChapterPrewarmer()
    @State private var pendingPassageDetail: PreparedSearchReaderDestination?
    @State private var openingRoute: SearchReaderRoute?
    @State private var openingQuery: String?
    @State private var openingFilters: Set<Int64>?
    @State private var openingScope: SearchWorkspaceScope?
    @State private var openingSourceRevision: UUID?
    @State private var openingTask: Task<Void, Never>?
    @State private var openingTimeoutTask: Task<Void, Never>?
    @State private var openingGeneration = UUID()
    private struct SourceEnablePrompt {
        let route: SearchReaderRoute
        let target: ActiveCodeSourceNavigationTarget
        let context: CodeLibraryViewModel.CodeSourceNavigationContext
        let globalProgress: Bool
    }
    @State private var showsCodeSources = false
    @AppStorage("SearchView.recentlyOpenedOrder") private var recentlyOpenedOrder = RecentlyOpenedOrder.recent
    @State private var allInstalledSourcesDisabled: Bool?
    @State private var sourceEnablePrompt: SourceEnablePrompt?
    @State private var deepLinkError: String?
    @State private var openingError: String?
    @State private var failedOpeningRoute: SearchReaderRoute?
    @State private var showsGlobalOpeningProgress = false
    @State private var cachedFilteredResults: [CodeSearchResult] = []
    @State private var cachedGroupedResults: [SearchResultGroup] = []
    @State private var cachedRecentEntries: [RecentlyViewedEntry] = []
    @State private var isSearchRequestPending = false
    @State private var searchDebounceTask: Task<Void, Never>?
    @State private var submittedSearchTaskID: String?
    @State private var restoredSessionScope: SearchWorkspaceScope?
    @State private var queryEditGeneration: UInt64 = 0
    @State private var sessionStorageMessage: String?
    @State private var lastSavedSession = SearchSessionSnapshot()
    @State private var scrollTargetID: String?
    @State private var pendingScrollTargetID: String?
    @State private var resultPositionID: String?
    @State private var historyPositionID: String?
    @State private var selectedResultID: Int64?
    @State private var selectedResultIdentity: String?
    @State private var needsPositionReset = false
    @FocusState private var isSearchFieldFocused: Bool


    private var sessionScope: SearchWorkspaceScope {
        SearchWorkspaceScope(accountID: library.signedInAccount?.appUserID ?? "permitext-signed-out-search",
                             projectID: library.searchWorkspaceProjectID)
    }

    private let tabBarClearance: CGFloat = CodeScreenMetrics.searchTabBarClearance

    private var accentColor: Color {
        Color(uiColor: library.accentColor())
    }

    private var activeSearchFilterCodeSectionIDs: Set<Int64> {
        // Later editions may still be loading; do not silently drop their
        // selected filters and temporarily show results from other editions.
        return searchFilterCodeSectionIDs
    }

    private var searchTaskID: String {
        "\(sessionScope):\(restoredSessionScope == sessionScope):\(library.activeCodeSourceRevision.uuidString):\(library.searchContentRevision.uuidString): \(library.selectedVersionFileName):\(library.selectedCodeSectionID ?? 0):\(library.isInitialContentLoaded):\(query)"
    }

    private var isHistoryVisible: Bool { query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var positionReady: Bool {
        openingRoute == nil && passageDetail == nil && pendingPassageDetail == nil &&
            restoredSessionScope == sessionScope && (isHistoryVisible || (!isSearchRequestPending && !library.isSearchInProgress && !cachedFilteredResults.isEmpty))
    }
    private var scrollPositionBinding: Binding<String?> {
        Binding(get: { scrollTargetID }, set: { value in
            guard positionReady, !needsPositionReset, pendingScrollTargetID == nil, let value else { return }
            scrollTargetID = value
            if isHistoryVisible { historyPositionID = value } else { resultPositionID = value }
            persistSearchSession()
        })
    }

    init() {
        _searchFilterCodeSectionIDs = State(initialValue: [])
    }

    var body: some View {
        NavigationStack(path: $searchNavigationPath) {
            searchWorkspace
            .alert("Enable this code source?", isPresented: Binding(
                get: { sourceEnablePrompt != nil },
                set: { if !$0 { sourceEnablePrompt = nil } }
            ), presenting: sourceEnablePrompt) { prompt in
                Button("Enable and open") {
                    sourceEnablePrompt = nil
                    guard library.captureCodeSourceNavigationContext() == prompt.context else { return }
                    guard library.enableCodeSourceForNavigation(source: prompt.target.source, context: prompt.context) else {
                        openingError = "This code source could not be enabled. Try opening the section again."
                        failedOpeningRoute = prompt.route
                        return
                    }
                    openReader(prompt.route, globalProgress: prompt.globalProgress)
                }
                Button("Cancel", role: .cancel) { sourceEnablePrompt = nil }
            } message: { prompt in
                Text("This passage belongs to a code source you turned off (\(NativeReaderEditionLabel.label(for: prompt.target.source.canonicalEdition))). Enable it to open the original passage in its exact edition.")
            }
            .onChange(of: library.selectedTab) { _, tab in
                if tab != .search { cancelReaderOpening() }
            }
            .onDisappear {
                cancelReaderOpening()
                persistSearchSession()
                if let restoredSessionScope { RunningSearchSessions.flush(scope: restoredSessionScope) }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    persistSearchSession()
                    if let restoredSessionScope { RunningSearchSessions.flush(scope: restoredSessionScope) }
                }
            }
            .task(id: sessionScope) {
                await restoreSearchSession()
            }
            .onChange(of: searchTaskID, initial: true) { _, _ in
                scheduleSearch()
            }
            .task(id: "\(library.activeCodeSourceRevision):\(library.availableVersions.map(\.fileName).sorted())") {
                allInstalledSourcesDisabled = nil
                guard let preferences = library.activeCodeSources,
                      !preferences.disabledSources.isEmpty else { return }
                guard !library.availableVersions.contains(where: { $0.contentKind == .sqlite }) else {
                    allInstalledSourcesDisabled = false
                    return
                }
                let context = library.captureCodeSourceNavigationContext()
                do {
                    let options = try await library.activeCodeSourceOptions()
                    guard !Task.isCancelled,
                          library.captureCodeSourceNavigationContext() == context else { return }
                    allInstalledSourcesDisabled = options.isEmpty ? nil : options.allSatisfy { !preferences.isEnabled($0.id) }
                } catch {
                    guard !Task.isCancelled,
                          library.captureCodeSourceNavigationContext() == context else { return }
                    // Unknown metadata is not evidence that every source is off.
                    allInstalledSourcesDisabled = nil
                }
            }
            .sheet(isPresented: $showsCodeSources) {
                SettingsView(initialSection: .sources)
                    .environmentObject(library.codeSourceSettingsLibrary)
            }
            .sheet(item: $historyCollection, onDismiss: historySheetDidDismiss) { collection in
                historySheet(collection)
            }
            .navigationDestination(for: SearchReaderRoute.self) { route in
                Group {
                    if let prepared = preparedDestinations[route] {
                        SearchChapterReaderDestination(prepared: prepared, sharedLibrary: library)
                            .environment(\.readerDefinitionCard, definitionCard)
                            .toolbar(.visible, for: .navigationBar)
                    } else {
                        ContentUnavailableView("Reader unavailable", systemImage: "text.page.slash",
                            description: Text("Return to Search and open the section again."))
                    }
                }
                .background { DetailBackSwipe() }
            }
        }
        .accessibilityHidden(passageDetail?.opening.isReady == true || definitionCard.isPresented)
        .overlay {
            ReaderDetailPresentation(opening: passageDetail?.opening, definitionCard: definitionCard, onBack: dismissPassage) {
                if let passageDetail {
                    ReaderDetailScreen(backLabel: "Back to Search", backIdentifier: "search-passage-back",
                                       background: Color(uiColor: EvidenceReaderCardSurface.color(for: colorScheme)),
                                       opening: passageDetail.opening, onBack: dismissPassage) {
                        NavigationStack {
                            SearchChapterReaderDestination(prepared: passageDetail.prepared, sharedLibrary: library)
                                .toolbar(.hidden, for: .navigationBar)
                        }
                        .environment(\.isEvidenceReaderCard, true)
                        .environment(\.evidenceReaderOpening, passageDetail.opening)
                        .environment(\.readerDefinitionCard, definitionCard)
                        .environment(\.isBrowserTabActive, true)
                    } title: {
                        searchResultToolbarTitle(passageDetail.prepared)
                    } actions: {
                        if let edition = passageDetail.prepared.library.selectedVersion?.codeVersion {
                            ReaderHandoffMenu { destination in
                                let prepared = passageDetail.prepared
                                dismissPassage()
                                NativeReaderHandoff.shared.open(
                                    SearchReaderRoute(sectionID: prepared.chapterOpeningSection.id, sourceVersion: edition,
                                                      codeSectionID: prepared.chapter.codeSectionID),
                                    in: destination, library: library)
                            }
                            .codeLiquidGlassCircle()
                        }
                    }
                }
            }
        }
        .overlay {
            ReaderDefinitionCardOverlay(card: definitionCard)
        }
    }

    private func searchResultToolbarTitle(_ prepared: PreparedSearchReaderDestination) -> some View {
        let chapter = prepared.chapter
        let source = prepared.library.codeSectionName(id: chapter.codeSectionID)
        let edition = prepared.library.selectedVersion.map { NativeReaderEditionLabel.label(for: $0.codeVersion) }
        let editionLabel = [source, edition].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        let section = prepared.chapterOpeningSection
        let accent = Color(uiColor: prepared.library.accentColor(for: chapter.codeSectionID))
        return VStack(spacing: 1) {
            ReaderChapterTitle(title: chapter.title, currentSection: section.displayTitle, accent: accent, compact: true)
                .sourceProblemReporting(sectionID: section.id)
            if !editionLabel.isEmpty {
                Text(editionLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityIdentifier("reader-source-edition")
            }
        }
        .environmentObject(prepared.library)
    }

    private func searchPages(projectID: String?) -> some View {
        let showsProjectResults = searchesProject && projectID != nil && library.hasProjectAccess && library.activeProject != nil
        let direction: CGFloat = layoutDirection == .rightToLeft ? -1 : 1
        let motion: Animation? = reduceMotion ? nil : .easeInOut(duration: WorkspacePageOffset.duration)
        // Keep both result lists mounted while the shared query and picker stay put.
        return ZStack {
            searchResultsScroll
                .allowsHitTesting(!showsProjectResults)
                .accessibilityHidden(showsProjectResults)
            if let projectID, library.hasProjectAccess, let project = library.activeProject {
                NativeProjectSearchView(project: project, projectID: projectID, query: query,
                                        isSelected: showsProjectResults, dismissKeyboard: dismissKeyboard)
                    .id(sessionScope)
                    .modifier(WorkspacePageOffset(animatableData: direction))
                    .allowsHitTesting(showsProjectResults)
                    .accessibilityHidden(!showsProjectResults)
            }
        }
        .animation(motion) { pages in
            pages.modifier(WorkspacePageOffset(animatableData: showsProjectResults ? -direction : 0))
        }
        .codeTransparentBottomScrollEdge()
    }

    private var searchWorkspace: some View {
        let projectID = library.openProjectID.flatMap(library.backendProjectID(for:))
        return searchPages(projectID: projectID)
        .codePinnedTopBar {
            if projectID != nil && library.hasProjectAccess {
                CodeGlassSectionPicker(title: "Search in", identifier: "search-domain",
                                       selection: $searchesProject, leading: false, trailing: true) { project in
                    project ? "Project" : "Codes"
                }
                .codeTabAlignedHorizontalPadding()
            }
        }
        .overlay(alignment: .bottom) {
            searchField
                .accessibilityIdentifier("bottom-search-bar")
                .codePlacementAboveTabBar()
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar { searchToolbar }
        .onChange(of: sessionScope) { _, _ in searchesProject = false }
        .onChange(of: library.privateSessionID) { _, _ in searchesProject = false }
        .onChange(of: library.hasProjectAccess) { _, allowed in
            if !allowed { searchesProject = false }
        }
        .onChange(of: searchesProject) { _, projectSearch in
            if projectSearch {
                isSearchFieldFocused = false
                cancelReaderOpening()
                searchDebounceTask?.cancel()
            } else {
                scheduleSearch()
            }
        }
        .onAppear {
            rebuildJumpBackInCache()
            scheduleSearch()
            if library.pendingDeepLinkedSectionID != nil {
                openPendingDeepLinkedSectionIfNeeded()
                return
            }
        }
        .onChange(of: searchFilterCodeSectionIDs) { _, _ in
            cancelReaderOpeningIfSearchChanged()
            rebuildSearchCaches()
            resetPositionForChangedSearch()
            persistSearchSession()
        }
        .onChange(of: query) { _, _ in
            queryEditGeneration &+= 1
            expandedSearchGroups.removeAll()
            resultParentLabels.removeAll()
            resultPreviews.removeAll()
            cancelReaderOpeningIfSearchChanged()
            isSearchRequestPending = !isHistoryVisible
            resetPositionForChangedSearch()
            persistSearchSession()
        }
        .onChange(of: library.searchResults) { _, _ in
            rebuildSearchCaches()
        }
        .onChange(of: library.allEditionSearchSections) { _, _ in
            rebuildSearchCaches()
        }
        .onChange(of: recentlyOpenedOrder) { _, _ in
            rebuildJumpBackInCache()
            if isHistoryVisible, let first = cachedRecentEntries.first {
                historyPositionID = "history:\(first.historyIdentity)"
                needsPositionReset = true
                persistSearchSession()
            }
        }
        .onChange(of: library.workspaceRecentlyViewedSections) { _, _ in
            rebuildJumpBackInCache()
        }
        .onChange(of: library.searchTabRetapCount) { _, _ in
            handleSearchTabRetap()
        }
        .onChange(of: library.pendingDeepLinkedSectionID) { _, _ in
            openPendingDeepLinkedSectionIfNeeded()
        }
        .onChange(of: library.isInitialContentLoaded) { _, isLoaded in
            if isLoaded {
                openPendingDeepLinkedSectionIfNeeded()
            }
        }
        .onChange(of: sessionScope) { _, _ in
            preparedChapterReuseContext = nil
            resultPreviews.removeAll()
            historyCollection = nil
            rebuildJumpBackInCache()
            if let openingScope, openingScope != sessionScope { cancelReaderOpening() }
        }
        .onChange(of: library.activeCodeSourceRevision) { _, revision in
            preparedChapterReuseContext = nil
            if let openingSourceRevision, openingSourceRevision != revision {
                cancelReaderOpening()
            }
            if let prompt = sourceEnablePrompt,
               library.captureCodeSourceNavigationContext() != prompt.context {
                sourceEnablePrompt = nil
            }
        }
    }

    private var searchResultsScroll: some View {
        return ScrollView {
            VStack(alignment: .leading, spacing: CodeScreenMetrics.contentSpacingBelowTitle) {

                if showsGlobalOpeningProgress, let openingRoute {
                    readerOpeningProgress(for: openingRoute)
                }
                if let deepLinkError {
                    Text(deepLinkError).font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("search-deep-link-error")
                }
                if let openingError, let failedOpeningRoute {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(openingError).font(.callout).foregroundStyle(.secondary)
                        Button("Retry opening section") { openReader(failedOpeningRoute, globalProgress: true) }
                    }
                    .accessibilityIdentifier("search-reader-opening-error")
                }

                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if !isSearchRequestPending && !library.isSearchInProgress && cachedFilteredResults.isEmpty {
                        searchResultSummary
                    }
                    if !library.allEditionSearchWarnings.isEmpty {
                        Text("Some editions could not be searched. Results from available editions are shown.")
                            .font(.footnote).foregroundStyle(.secondary)
                        ForEach(library.allEditionSearchWarnings, id: \.self) { Text($0).font(.caption) }
                        Button("Retry unavailable editions") { library.searchAllEditions(query: query) }
                    }
                }
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    emptyQueryHistorySection
                } else if isSearchRequestPending || (library.isSearchInProgress && cachedFilteredResults.isEmpty) {
                    searchLoadingState
                } else if let error = library.allEditionSearchError {
                    VStack(spacing: 12) {
                        ContentUnavailableView("Search unavailable", systemImage: "magnifyingglass",
                            description: Text(error))
                        Button("Try Again") { library.searchAllEditions(query: query) }
                    }
                } else if cachedFilteredResults.isEmpty {
                    noResultsState
                } else {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        searchResultSummary
                            .padding(.bottom, 12)
                            .id("search-summary")
                        ForEach(cachedGroupedResults) { group in
                            Section {
                                if expandedSearchGroups.contains(group.id) {
                                    ForEach(group.results, id: \.searchIdentity) { result in
                                        searchResultLink(result, groupID: group.id)
                                    }
                                }
                            } header: {
                                VStack(spacing: 0) {
                                    sectionGroupHeader(group)
                                    Divider()
                                }
                                .background {
                                    // Fade only the results passing under this clear header.
                                    LinearGradient(
                                        colors: [.black.opacity(0.65), .black.opacity(0.92),
                                                 .black.opacity(0.92), .black.opacity(0.65)],
                                        startPoint: .top, endPoint: .bottom
                                    )
                                    .blendMode(.destinationOut)
                                }
                                .id("edition:\(group.id)")
                            }
                        }
                    }
                    .scrollTargetLayout()
                    .compositingGroup()
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .codeTabAlignedHorizontalPadding()
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .accessibilityIdentifier("search-results-scroll")
        .scrollPosition(id: scrollPositionBinding, anchor: .top)
        .task(id: "\(positionReady):\(pendingScrollTargetID ?? ""):\(needsPositionReset)") {
            guard positionReady else { return }
            let target = needsPositionReset
                ? (isHistoryVisible ? historyPositionID : "search-summary")
                : pendingScrollTargetID
            guard let target else { needsPositionReset = false; return }
            await Task.yield()
            guard !Task.isCancelled, positionReady else { return }
            scrollTargetID = target
            pendingScrollTargetID = nil
            needsPositionReset = false
        }
        .contentShape(Rectangle())
        .onTapGesture {
            dismissKeyboard()
        }
        .contentMargins(.bottom, CodeScreenMetrics.bottomSearchScrollClearance, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
        .scrollIndicators(.hidden)
        .codeNavigationTopScrollEdge()
        .background(CodeAppBackdrop(accent: accentColor).ignoresSafeArea())
    }

    @ToolbarContentBuilder
    private var searchToolbar: some ToolbarContent {
        CodeMainScreenToolbarTitle(title: "Search", alignment: .center)
        if !searchesProject {
            IconToolbarGroup {
                Menu {
                    if isHistoryVisible && !cachedRecentEntries.isEmpty {
                        Menu("Sort", systemImage: "arrow.up.arrow.down") {
                            Picker("Sort recently opened passages", selection: $recentlyOpenedOrder) {
                                ForEach(RecentlyOpenedOrder.allCases) { order in
                                    Label(order.label, systemImage: order.systemImage).tag(order)
                                }
                            }
                            .pickerStyle(.inline)
                        }
                    }
                    Button("Code sources", systemImage: "books.vertical") { showsCodeSources = true }
                } label: {
                    ToolbarActionIcon(systemImage: "line.3.horizontal.decrease")
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .accessibilityLabel("Search actions")
                .accessibilityIdentifier("search-actions")
            }
        }
    }

    private func historySheet(_ collection: HistoryCollection) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch collection {
                    case .recent: recentSearchSection(limit: nil)
                    case .pinned: pinnedSearchSection
                    case .viewed: recentlyViewedSection(limit: nil)
                    }
                }
                .padding(CodeScreenMetrics.screenHorizontalPadding)
            }
            .scrollIndicators(.hidden)
            .navigationTitle(collection.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SheetCloseButton(title: "Close \(collection.rawValue)") { historyCollection = nil }
                        .accessibilityIdentifier("search-history-close")
                }
            }
            .background(CodeAppBackdrop(accent: accentColor).ignoresSafeArea())
        }
        .onAppear { isHistorySheetPresented = true }
    }

    private var showsGroupedSearchResults: Bool {
        true
    }

    private func scheduleSearch() {
        guard !searchesProject, restoredSessionScope == sessionScope else { return }
        let requestID = searchTaskID
        guard submittedSearchTaskID != requestID else {
            isSearchRequestPending = false
            return
        }
        searchDebounceTask?.cancel()
        let requestedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !requestedQuery.isEmpty else {
            library.searchAllEditions(query: "")
            submittedSearchTaskID = requestID
            isSearchRequestPending = false
            return
        }
        #if PERMITEXT_LOCAL_PERFORMANCE
        LocalPerformanceRecorder.record(.searchInputScheduled)
        #endif
        os_signpost(.event, log: AppSignpost.search, name: "searchInputScheduled")
        isSearchRequestPending = true
        guard library.isInitialContentLoaded else { return }
        searchDebounceTask = Task { @MainActor in
            try? await Task.sleep(for: searchTypingDelay)
            guard !Task.isCancelled, searchTaskID == requestID else { return }
            library.searchAllEditions(query: requestedQuery)
            submittedSearchTaskID = requestID
            isSearchRequestPending = false
        }
    }

    private func restoreSearchSession() async {
        guard restoredSessionScope != sessionScope else { return }
        // Initial appearance may already have opened a pending deep link.
        // Only discard navigation when replacing an existing workspace.
        if restoredSessionScope != nil {
            dismissPassage()
            pendingPassageDetail = nil
            searchNavigationPath = NavigationPath()
            expandedSearchGroups.removeAll()
        }
        let requestedScope = sessionScope
        let requestedAccountID = requestedScope.accountID
        let originalQuery = query
        let originalQueryGeneration = queryEditGeneration
        let originalOpeningGeneration = openingGeneration
        let deletionGeneration = RunningSearchSessions.deletionGenerations[requestedAccountID, default: 0]
        restoredSessionScope = nil
        needsPositionReset = false
        resultPositionID = nil
        historyPositionID = nil
        selectedResultID = nil
        selectedResultIdentity = nil
        pendingScrollTargetID = nil
        scrollTargetID = nil
        let saved: SearchSessionSnapshot
        if let running = RunningSearchSessions.snapshots[requestedScope] {
            saved = running
        } else {
            saved = await SearchSessionPersistence.shared.load(scope: requestedScope)
        }
        guard !Task.isCancelled, sessionScope == requestedScope,
              RunningSearchSessions.deletionGenerations[requestedAccountID, default: 0] == deletionGeneration else { return }
        // Typing or opening a recent passage while history restoration is
        // pending must take precedence over restoring the list position.
        if !SearchSessionSnapshot.canRestoreQuery(original: originalQuery, current: query,
            originalGeneration: originalQueryGeneration, currentGeneration: queryEditGeneration) ||
            originalOpeningGeneration != openingGeneration {
            restoredSessionScope = requestedScope
            persistSearchSession()
            scheduleSearch()
            return
        }
        query = saved.query
        // The accordion always includes every installed code; discard old chip filters.
        searchFilterCodeSectionIDs = []
        lastSavedSession = saved
        resultPositionID = saved.resultPositionID
        let visibleHistoryIDs = Set(library.workspaceRecentlyViewedSections.map { "history:\($0.historyIdentity)" })
        historyPositionID = saved.historyPositionID.flatMap { visibleHistoryIDs.contains($0) ? $0 : nil }
        selectedResultID = saved.selectedResultID
        selectedResultIdentity = saved.selectedResultIdentity
        pendingScrollTargetID = isHistoryVisible ? historyPositionID : resultPositionID
        scrollTargetID = nil
        sessionStorageMessage = nil
        isSearchRequestPending = !isHistoryVisible
        restoredSessionScope = sessionScope
        // Consume only after restoring the query/filter snapshot. Their deferred
        // onChange callbacks compare that same snapshot, so restoration cannot
        // accidentally cancel the newly prepared deep link.
        openPendingDeepLinkedSectionIfNeeded()
        rebuildSearchCaches()
    }

    private func persistSearchSession() {
        guard restoredSessionScope == sessionScope else { return }
        let snapshot = SearchSessionSnapshot(query: query, codeSectionIDs: searchFilterCodeSectionIDs,
            resultPositionID: resultPositionID, historyPositionID: historyPositionID, selectedResultID: selectedResultID, selectedResultIdentity: selectedResultIdentity)
        guard snapshot != lastSavedSession else { return }
        RunningSearchSessions.save(snapshot, scope: sessionScope,
            historyPositionChanged: snapshot.historyPositionID != lastSavedSession.historyPositionID ||
                snapshot.query != lastSavedSession.query || snapshot.resultPositionID != lastSavedSession.resultPositionID)
        lastSavedSession = snapshot
        sessionStorageMessage = nil
    }

    private func resetPositionForChangedSearch() {
        guard restoredSessionScope == sessionScope,
              query != lastSavedSession.query || searchFilterCodeSectionIDs != lastSavedSession.codeSectionIDs else { return }
        resultPositionID = nil
        selectedResultID = nil
        scrollTargetID = nil
        pendingScrollTargetID = isHistoryVisible ? historyPositionID : nil
        needsPositionReset = true
    }

    /// Rebuilds the filtered + grouped search caches. Called only when the
    /// underlying results or the filter set change.
    private func rebuildSearchCaches() {
        let filtered = searchFilterCodeSectionIDs.isEmpty ? library.searchResults : library.searchResults.filter {
            $0.searchFilterID.map(searchFilterCodeSectionIDs.contains) == true
        }
        cachedFilteredResults = filtered
        cachedGroupedResults = Self.makeGroupedResults(
            filtered,
            codeSections: library.allEditionSearchSections,
            query: query
        )
        if let pendingScrollTargetID, pendingScrollTargetID.hasPrefix("result:"),
           let group = cachedGroupedResults.first(where: { group in
               group.results.contains { "result:" + $0.searchIdentity == pendingScrollTargetID }
           }) {
            expandedSearchGroups.insert(group.id)
        }
    }

    private static func makeGroupedResults(
        _ results: [CodeSearchResult],
        codeSections: [CodeSectionCategory],
        query: String
    ) -> [SearchResultGroup] {
        let tableNumber = NativeSearchCitation.tableNumber(in: query)
        let needle = tableNumber ?? NativeSearchCitation(query).query.trimmingCharacters(in: .whitespacesAndNewlines)
        let grouped = Dictionary(grouping: results) { $0.searchFilterID }
        let groups: [SearchResultGroup] = grouped.map { id, results in
            let name = id.flatMap { codeSectionID in
                codeSections.first(where: { $0.id == codeSectionID })?.name
            }
            var ordered = results
            if !needle.isEmpty, let index = ordered.firstIndex(where: { ($0.fireSubsection?.number ?? $0.sectionNumber).caseInsensitiveCompare(needle) == .orderedSame }), index > 0 {
                let exact = ordered.remove(at: index)
                ordered.insert(exact, at: 0)
            }
            return SearchResultGroup(
                id: id.map(String.init) ?? "other",
                codeSectionName: name ?? "Other",
                results: ordered
            )
        }
        let terms = needle.split(whereSeparator: \.isWhitespace).map(String.init)
        func rank(_ group: SearchResultGroup) -> Int {
            guard let result = group.results.first, !needle.isEmpty else { return 3 }
            if result.fireSubsection?.number == needle ||
                result.sectionNumber.compare(needle, options: .caseInsensitive) == .orderedSame { return 0 }
            if result.title.localizedCaseInsensitiveContains(needle) { return 1 }
            if terms.allSatisfy({ result.title.localizedCaseInsensitiveContains($0) }) { return 2 }
            return 3
        }
        let ranks = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, rank($0)) })
        let familyRanks = Dictionary(grouping: groups, by: \.familyName).mapValues { editions in
            editions.compactMap { ranks[$0.id] }.min() ?? 3
        }
        return groups.sorted { lhs, rhs in
            let leftFamilyRank = familyRanks[lhs.familyName] ?? 3
            let rightFamilyRank = familyRanks[rhs.familyName] ?? 3
            if leftFamilyRank != rightFamilyRank { return leftFamilyRank < rightFamilyRank }
            if lhs.familyRank != rhs.familyRank { return lhs.familyRank < rhs.familyRank }
            if lhs.familyName != rhs.familyName {
                return lhs.familyName.localizedCaseInsensitiveCompare(rhs.familyName) == .orderedAscending
            }
            if ranks[lhs.id] != ranks[rhs.id] { return (ranks[lhs.id] ?? 3) < (ranks[rhs.id] ?? 3) }
            if lhs.editionYear != rhs.editionYear { return lhs.editionYear > rhs.editionYear }
            return lhs.id < rhs.id
        }
    }

    private func rebuildJumpBackInCache() {
        cachedRecentEntries = recentlyOpenedOrder.ordered(library.workspaceRecentlyViewedSections)
    }

    private var searchResultSummary: some View {
        HStack(spacing: 10) {
            Text(resultCountLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityLabel(searchSummaryAccessibilityLabel)

            Spacer(minLength: 8)

            if !activeSearchFilterCodeSectionIDs.isEmpty {
                Button("Clear book filter") {
                    searchFilterCodeSectionIDs.removeAll()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(accentColor)
                .buttonStyle(.plain)
                .accessibilityHint("Clears code-book filters")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var noResultsState: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.title2)
                .foregroundStyle(.secondary)

            Text(allInstalledSourcesDisabled == true ? "No code sources enabled" : "No matches for all words")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)

            if let noResultsGuidance {
                Text(noResultsGuidance)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !activeSearchFilterCodeSectionIDs.isEmpty {
                Button(hasDisabledCodeSources ? "Search Enabled Codes" : "Search All Codes") {
                    searchFilterCodeSectionIDs.removeAll()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accentColor)
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 28)
        .padding(.top, 96)
    }

    private var searchLoadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(accentColor)

            Text(library.isInitialContentLoaded ? "Searching" : "Loading codes")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 112)
        .accessibilityElement(children: .combine)
    }

    private var resultCountLabel: String {
        let count = cachedFilteredResults.count
        if isSearchRequestPending || (library.isSearchInProgress && count == 0) {
            return library.isInitialContentLoaded ? "Searching…" : "Loading codes…"
        }
        if library.isSearchInProgress {
            return "\(count) found · searching more editions"
        }
        if library.allEditionSearchError != nil && count == 0 {
            return "Search unavailable"
        }
        if !library.allEditionSearchWarnings.isEmpty {
            return count == 0
                ? "No results · some editions unavailable"
                : "\(count) found · some editions unavailable"
        }
        if count == 0 { return "No results" }
        return "\(count) \(count == 1 ? "result" : "results") in \(activeSearchScopeName)"
    }

    private var searchSummaryAccessibilityLabel: String {
        if isSearchRequestPending || library.isSearchInProgress {
            return library.isInitialContentLoaded ? "Searching" : "Loading codes"
        }
        return resultCountLabel
    }

    private var hasDisabledCodeSources: Bool {
        library.activeCodeSources?.disabledSources.isEmpty == false
    }

    private var activeSearchScopeName: String {
        guard !activeSearchFilterCodeSectionIDs.isEmpty else { return hasDisabledCodeSources ? "Enabled code sources" : "All installed editions" }
        let names = library.allEditionSearchSections
            .filter { activeSearchFilterCodeSectionIDs.contains($0.id) }
            .map { CodeLibraryViewModel.displayName(forCodeSectionName: $0.name) }
        if names.count == 1 { return names[0] }
        return "\(names.count) code books"
    }

    private var noResultsGuidance: String? {
        if allInstalledSourcesDisabled == true {
            return "Enable a code source in Settings to search it. Your saved passages and search history are preserved."
        }
        if !library.allEditionSearchWarnings.isEmpty {
            return "Nothing matched in the editions that could be searched. Some editions were unavailable."
        }
        return nil
    }

    private func handleSearchTabRetap() {
        if definitionCard.isPresented {
            definitionCard.dismiss()
            return
        }
        if passageDetail != nil {
            dismissPassage()
            return
        }
        if !searchNavigationPath.isEmpty {
            searchNavigationPath.removeLast()
            return
        }

        // Returning to Search must not discard the query or its results.
        // Clearing remains an explicit action in the search field.
        isSearchFieldFocused = true
    }

    private func openPendingDeepLinkedSectionIfNeeded() {
        guard library.isInitialContentLoaded,
              restoredSessionScope == sessionScope,
              let destination = library.consumePendingDeepLinkedDestination() else { return }
        if let error = destination.error {
            cancelReaderOpening()
            deepLinkError = error
            return
        }
        isSearchFieldFocused = false
        searchNavigationPath = NavigationPath()
        var route = SearchReaderRoute(sectionID: destination.sectionID, sourceVersion: destination.codeVersion)
        route.sharedHeading = destination.heading
        openReader(route, globalProgress: true)
    }

    private var searchField: some View {
        let title = searchesProject ? "Search project" : "Search codes"
        return CodeSearchBar(showsClearButton: !query.isEmpty, clearTitle: "Clear search", clear: { query = "" },
                             whiteForegroundInDarkMode: true) { foreground in
            TextField(title, text: $query, prompt: foreground.map {
                Text(title).foregroundColor($0)
            })
                .focused($isSearchFieldFocused)
                .accessibilityLabel(title)
                .accessibilityIdentifier(searchesProject ? "project-search-input" : "Search codes")
                .onSubmit {
                    if !searchesProject { library.recordRecentSearch(query) }
                    isSearchFieldFocused = false
                }
        }
    }

    @ViewBuilder
    private var emptyQueryHistorySection: some View {
        if cachedRecentEntries.isEmpty {
            searchStartState
        } else {
            recentlyViewedSection(limit: nil)
        }
    }

    private func historyHeader(_ collection: HistoryCollection, showsAll: Bool) -> some View {
        HStack {
            Text(collection.rawValue).font(.subheadline.weight(.medium))
            Spacer()
            if showsAll {
                Button("See all") { historyCollection = collection }
                    .font(.subheadline)
                    .fixedSize()
                    .accessibilityLabel("See all \(collection.rawValue.lowercased())")
            }
        }
    }

    private var hasSearchHistoryContent: Bool {
        !library.workspaceRecentlyViewedSections.isEmpty ||
            !library.workspacePinnedSearches.isEmpty ||
            !unpinnedRecentSearches.isEmpty
    }

    private var searchStartState: some View {
        VStack(alignment: .leading, spacing: 14) {
            CodeEmptyStateCard(
                title: "Search NYC Codes",
                systemImage: "text.magnifyingglass",
                description: "Enter a section number, requirement, or phrase in Search to find matching code text.",
                accent: accentColor
            )

            Button {
                library.selectedTab = .browse
                dismiss()
            } label: {
                Label("Browse Codes Instead", systemImage: "books.vertical")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(accentColor)
        }
        .padding(.top, 16)
    }

    private func recentlyOpenedGroupLabels(_ entries: [RecentlyViewedEntry]) -> [String?] {
        switch recentlyOpenedOrder {
        case .title:
            return Array(repeating: nil, count: entries.count)
        case .code:
            return entries.map { "\($0.codeSectionName) · \(NativeReaderEditionLabel.label(for: $0.sourceVersion))" }
        case .recent:
            let now = Date()
            let calendar = Calendar.current
            let yesterday = calendar.date(byAdding: .day, value: -1, to: now)
            let weekAgo = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now))
            return entries.map { entry in
                let date = entry.viewedAt
                if calendar.isDate(date, inSameDayAs: now) { return "Today" }
                if let yesterday, calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
                return weekAgo.map { date >= $0 } == true ? "Previous 7 days" : "Older"
            }
        }
    }

    private func recentlyViewedSection(limit: Int?) -> some View {
        let entries = Array(cachedRecentEntries.prefix(limit ?? cachedRecentEntries.count))
        let groupLabels = recentlyOpenedGroupLabels(entries)
        // History is capped at 50 entries. Measure these rows together so lazy
        // height estimates cannot leave gaps while restoring the scroll position.
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.historyIdentity) { index, entry in
                VStack(alignment: .leading, spacing: 0) {
                    if let group = groupLabels[index], index == 0 || group != groupLabels[index - 1] {
                        Text(group)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.top, index == 0 ? 8 : 28)
                            .padding(.bottom, 12)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Button {
                            historyCollection = nil
                            openReader(SearchReaderRoute(sectionID: entry.sectionID, sourceVersion: entry.sourceVersion))
                        } label: {
                            recentlyViewedTile(entry)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { passageActions(SearchReaderRoute(sectionID: entry.sectionID, sourceVersion: entry.sourceVersion)) }
                        readerOpeningProgress(for: SearchReaderRoute(sectionID: entry.sectionID, sourceVersion: entry.sourceVersion))
                    }
                    .padding(.vertical, 16)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("search-recent-passage-\(entry.sectionID)")
                    Divider()
                }
                .id("history:\(entry.historyIdentity)")
            }
        }
        .scrollTargetLayout()
    }

    private func bookAccent(_ name: String) -> Color {
        Color(uiColor: CodeSectionThemeProfile(codeSectionName: ReaderCodePickerIdentity.normalizedName(name)).accentColor)
    }

    private func sectionHeading(_ number: String, title: String, accent: Color) -> some View {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = number.isEmpty || number.hasPrefix("§") ? number : "§ " + number
        let heading = label.isEmpty || name.lowercased().hasPrefix("section ") || name == number
            ? Text(name.isEmpty ? label : name)
            : Text(label).foregroundColor(accent) + Text(name.isEmpty ? "" : "  " + name)
        return heading.font(.callout.weight(.semibold)).foregroundStyle(.primary)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
    }

    private func itemHeading(_ parent: String, fallback: String, accent: Color) -> some View {
        let parts = parent.split(separator: " ", maxSplits: 1)
        if let number = parts.first, number.first?.isNumber == true {
            let title = parts.count == 2 ? String(parts[1]) : ""
            return sectionHeading(String(number), title: title, accent: accent)
        }
        return sectionHeading("", title: parent.isEmpty ? fallback : parent, accent: accent)
    }

    private func recentlyViewedTile(_ entry: RecentlyViewedEntry) -> some View {
        let accent = bookAccent(entry.codeSectionName)
        let preview = entry.previewText.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = entry.title.displayTitle(for: entry.sectionNumber)
        let book = SearchResultGroup.familyName(for: entry.codeSectionName)
        let edition = SearchResultGroup.editionLabel(for: entry.codeSectionName, version: entry.sourceVersion)
        return VStack(alignment: .leading, spacing: 5) {
            if recentlyOpenedOrder != .code {
                Text(entry.sourceVersion == nil ? entry.codeSectionName : "\(book) · \(edition)")
                    .font(.footnote.weight(.medium)).foregroundStyle(accent)
            }
            if let item = NativeSearchResultPresentation.itemNumber(entry.sectionNumber) {
                itemHeading(library.recentItemParent(for: entry) ?? "", fallback: entry.chapterTitle, accent: accent)
                Text("Item " + item).font(.footnote).foregroundStyle(accent)
            } else {
                sectionHeading(entry.sectionNumber, title: title, accent: accent)
            }
            if !preview.isEmpty && preview != entry.title && preview != entry.sectionNumber + " " + title {
                Text(preview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private var unpinnedRecentSearches: [String] {
        library.workspaceRecentSearches.filter { !library.isSearchPinned($0) }
    }

    private var pinnedSearchSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            searchHistorySectionHeader("Pinned")

            LazyVStack(spacing: 0) {
                ForEach(library.workspacePinnedSearches, id: \.self) { pinnedSearch in
                    searchHistoryRow(
                        pinnedSearch,
                        leadingSystemImage: "pin.fill",
                        showsRemoveButton: false
                    )
                }
            }
        }
    }

    private func recentSearchSection(limit: Int?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            historyHeader(.recent, showsAll: limit != nil && unpinnedRecentSearches.count > (limit ?? 0))

            LazyVStack(spacing: 0) {
                ForEach(Array(unpinnedRecentSearches.prefix(limit ?? unpinnedRecentSearches.count)), id: \.self) { recentSearch in
                    searchHistoryRow(
                        recentSearch,
                        leadingSystemImage: "clock.arrow.circlepath",
                        showsRemoveButton: true
                    )
                }
            }
        }
    }

    private func searchHistorySectionHeader(_ title: String) -> some View {
        Text(title)
            .font(CodeTypography.sectionLabel)
            .foregroundStyle(accentColor)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func searchHistoryRow(
        _ searchQuery: String,
        leadingSystemImage: String,
        showsRemoveButton: Bool
    ) -> some View {
        let isPinned = library.isSearchPinned(searchQuery)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    applySearch(searchQuery)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: leadingSystemImage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Text(searchQuery)
                            .font(.subheadline)
                            .lineLimit(1)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    if isPinned {
                        library.unpinSearch(searchQuery)
                    } else {
                        library.pinSearch(searchQuery)
                    }
                } label: {
                    Image(systemName: isPinned ? "pin.fill" : "pin")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(
                            isPinned
                                ? AnyShapeStyle(accentColor)
                                : AnyShapeStyle(.tertiary)
                        )
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPinned ? "Unpin search" : "Pin search")

                if showsRemoveButton {
                    Button {
                        library.removeRecentSearch(searchQuery)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove recent search")
                }
            }
            .padding(.vertical, CodeScreenMetrics.rowVerticalPadding)

            CodeHairline()
        }
    }

    private func applySearch(_ searchQuery: String) {
        historyCollection = nil
        query = searchQuery
    }

    @ViewBuilder private func passageActions(_ route: SearchReaderRoute) -> some View {
        if route.sourceVersion != nil {
            ForEach(BrowserContextID.allCases, id: \.self) { reader in
                Button(reader == .primary ? "Open in Reader 1" : "Open in Reader 2", systemImage: "book") {
                    historyCollection = nil
                    dismissKeyboard()
                    NativeReaderHandoff.shared.open(route, in: reader, library: library)
                }
            }
        }
    }

    private func searchResultLink(_ result: CodeSearchResult, groupID: String) -> some View {
        VStack(spacing: 0) {
            Button {
                selectedResultID = result.id
                selectedResultIdentity = result.searchIdentity
                library.recordRecentSearch(query)
                openReader(SearchReaderRoute(result: result))
            } label: {
                resultRow(result)
            }
            .buttonStyle(.plain)
            .contextMenu { passageActions(SearchReaderRoute(result: result)) }
            .accessibilityIdentifier("search-result-\(result.searchIdentity)")
            .accessibilityAddTraits(selectedResultIdentity == result.searchIdentity ? .isSelected : [])
            .contentShape(Rectangle())
            readerOpeningProgress(for: SearchReaderRoute(result: result))
            Divider()

        }
        .id("result:\(result.searchIdentity)")
        .task(id: previewRequestID, priority: .utility) {
            guard previewsEnabled, expandedSearchGroups.contains(groupID),
                  let context = chapterReuseContext(for: query) else { return }
            await chapterPrewarmer.prewarm(route: SearchReaderRoute(result: result),
                                           context: context, library: library)
        }
        .task(id: previewRequestID) {
            let requestedQuery = query
            let requestedContext = previewRequestID
            let needsPreview = result.snippet.isEmpty && resultPreviews[result.searchIdentity] == nil
            let needsParent = resultParentLabels[result.searchIdentity] == nil &&
                NativeSearchResultPresentation.needsParentContext(sectionNumber: result.sectionNumber,
                                                                   isParagraph: result.kind == .textBlock, title: result.displayTitle)
            guard previewsEnabled, expandedSearchGroups.contains(groupID), needsPreview || needsParent else { return }
            guard await previewLimiter.acquire() else { return }
            guard !Task.isCancelled, previewRequestID == requestedContext else {
                await previewLimiter.release()
                return
            }
            let preview = needsPreview
                ? await library.searchPreview(for: result, query: requestedQuery)
                : nil
            let parents = needsParent ? await library.searchParentLabels(for: result) : []
            await previewLimiter.release()
            guard !Task.isCancelled, previewRequestID == requestedContext,
                  previewsEnabled, expandedSearchGroups.contains(groupID) else { return }
            if let preview { resultPreviews[result.searchIdentity] = preview }
            if needsParent { resultParentLabels[result.searchIdentity] = parents.last ?? "" }
        }
    }

    private var previewsEnabled: Bool {
        library.selectedTab == .search && openingRoute == nil && passageDetail == nil && pendingPassageDetail == nil
    }

    private var previewRequestID: String {
        "\(sessionScope)|\(library.activeCodeSourceRevision.uuidString)|\(query)|\(searchFilterCodeSectionIDs.sorted())|\(previewsEnabled)"
    }

    private func releaseScrollAnchorForPassageDetail() {
        // `scrollPosition(id:anchor:)` otherwise keeps realigning its last
        // history/family/result ID to the top while the loading state and passage detail
        // change layout. Preserve the recorded return position, but detach the
        // live anchor so the visible list stays exactly where the user tapped.
        if let scrollTargetID {
            if isHistoryVisible {
                historyPositionID = scrollTargetID
            } else {
                resultPositionID = scrollTargetID
            }
        }
        pendingScrollTargetID = nil
        needsPositionReset = false
        scrollTargetID = nil
    }

    private func presentPassageDetail(_ prepared: PreparedSearchReaderDestination) {
        // A warm corpus can finish before the history sheet's dismissal animation.
        // Reveal the detail after the history sheet is gone.
        if isHistorySheetPresented {
            pendingPassageDetail = prepared
            historyCollection = nil
        } else {
            pendingPassageDetail = nil
            showPreparedChapter(prepared)
        }
    }

    private func historySheetDidDismiss() {
        isHistorySheetPresented = false
        guard let prepared = pendingPassageDetail else { return }
        pendingPassageDetail = nil
        guard library.selectedTab == .search, openingScope == sessionScope,
              openingSourceRevision == library.activeCodeSourceRevision else { return }
        showPreparedChapter(prepared)
    }

    private func showPreparedChapter(_ prepared: PreparedSearchReaderDestination) {
        definitionCard.dismiss()
        let opening = EvidenceReaderOpening(started: .searchCardOpeningStarted, settled: .searchCardOpeningSettled,
                                            revealsPositioningPreview: true)
        passageDetail = (prepared, opening)
    }

    private func dismissPassage() {
        definitionCard.dismiss()
        passageDetail = nil
    }

    @ViewBuilder
    private func readerOpeningProgress(for route: SearchReaderRoute) -> some View {
        if openingRoute == route && showsOpeningIndicator {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                    .accessibilityLabel("Loading selected passage")
                Spacer()
                Button { cancelReaderOpening() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 32)
                }
                .accessibilityLabel("Cancel opening section")
            }
            .padding(.vertical, 8)
            .accessibilityIdentifier("search-reader-opening-progress")
        }
    }

    private func cancelReaderOpeningIfSearchChanged() {
        guard openingRoute != nil || failedOpeningRoute != nil || sourceEnablePrompt != nil else { return }
        if openingQuery != query || openingFilters != searchFilterCodeSectionIDs {
            cancelReaderOpening()
        }
    }

    private func cancelReaderOpening() {
        openingGeneration = UUID()
        sourceEnablePrompt = nil
        showsOpeningIndicator = false
        openingTask?.cancel()
        openingTask = nil
        openingTimeoutTask?.cancel()
        openingTimeoutTask = nil
        openingRoute = nil
        openingQuery = nil
        openingFilters = nil
        openingScope = nil
        openingSourceRevision = nil
        openingError = nil
        failedOpeningRoute = nil
        showsGlobalOpeningProgress = false
        pendingPassageDetail = nil
    }

    private func chapterReuseContext(for query: String) -> SearchChapterReuseContext? {
        guard let source = library.captureCodeSourceNavigationContext() else { return nil }
        return SearchChapterReuseContext(workspace: sessionScope, query: query, source: source,
                                         contentRevision: library.searchContentRevision,
                                         bookmarkRevision: library.bookmarkRevision)
    }

    private func acceptPreparedChapter(_ prepared: PreparedSearchReaderDestination, for route: SearchReaderRoute,
                                       reuseContext: SearchChapterReuseContext?) {
        // Session and theme can change while preparation awaits.
        prepared.library.synchronizeIndependentReaderSession(from: library)
        LocalPerformanceRecorder.record(.searchResultDestinationPrepared)
        os_signpost(.event, log: AppSignpost.reader, name: "searchResultDestinationPrepared")
        preparedDestinations = [route: prepared]
        preparedChapterReuseContext = prepared.canReusePreparedChapter ? reuseContext : nil
        presentPassageDetail(prepared)
    }

    private func openReader(_ route: SearchReaderRoute, globalProgress: Bool = false) {
        cancelReaderOpening()
        releaseScrollAnchorForPassageDetail()
        persistSearchSession()
        deepLinkError = nil
        #if PERMITEXT_LOCAL_PERFORMANCE
        LocalPerformanceRecorder.record(.searchResultOpenRequested)
        #endif
        os_signpost(.event, log: AppSignpost.reader, name: "searchResultOpenRequested")
        dismissKeyboard()
        let generation = openingGeneration
        let scope = sessionScope
        let sourceContext = library.captureCodeSourceNavigationContext()
        let sourceRevision = library.activeCodeSourceRevision
        let requestedQuery = route.sharedHeading == nil ? query : ""
        let reuseContext = chapterReuseContext(for: requestedQuery)
        openingScope = scope
        openingSourceRevision = sourceRevision
        if let reuseContext,
           let cached = (reuseContext == preparedChapterReuseContext ? preparedDestinations[route] : nil)
            ?? chapterPrewarmer.prepared(route: route, matching: reuseContext),
           cached.canReusePreparedChapter {
            LocalPerformanceRecorder.record(.searchChapterReuseHit)
            acceptPreparedChapter(cached, for: route, reuseContext: reuseContext)
            return
        }
        openingRoute = route
        openingQuery = query
        openingFilters = searchFilterCodeSectionIDs
        showsGlobalOpeningProgress = globalProgress
        openingTimeoutTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard openingGeneration == generation, openingRoute == route else { return }
            guard library.activeCodeSourceRevision == sourceRevision else { cancelReaderOpening(); return }
            showsOpeningIndicator = true
            do { try await Task.sleep(for: .milliseconds(14_650)) } catch { return }
            guard openingGeneration == generation, openingRoute == route else { return }
            guard library.activeCodeSourceRevision == sourceRevision else { cancelReaderOpening(); return }
            openingTask?.cancel()
            openingTask = nil
            openingGeneration = UUID()
            openingRoute = nil
            openingError = "This section is taking longer to open. Your search is still here."
            failedOpeningRoute = route
        }
        openingTask = Task { @MainActor in
            do {
                let prepared = try await PreparedSearchReaderDestination.prepare(
                    route: route, sharedLibrary: library, searchQuery: requestedQuery
                )
                guard !Task.isCancelled, openingGeneration == generation, sessionScope == scope,
                      library.activeCodeSourceRevision == sourceRevision,
                      library.captureCodeSourceNavigationContext() == sourceContext else { return }
                openingTimeoutTask?.cancel()
                openingTimeoutTask = nil
                openingRoute = nil
                openingTask = nil
                showsOpeningIndicator = false
                acceptPreparedChapter(prepared, for: route, reuseContext: reuseContext)
            } catch PreparedSearchReaderDestination.PreparationError.requiresEnable(let target) {
                guard !Task.isCancelled, openingGeneration == generation, sessionScope == scope,
                      let sourceContext, library.captureCodeSourceNavigationContext() == sourceContext else { return }
                openingTimeoutTask?.cancel()
                openingTimeoutTask = nil
                openingRoute = nil
                openingTask = nil
                showsOpeningIndicator = false
                sourceEnablePrompt = SourceEnablePrompt(route: route, target: target,
                    context: sourceContext, globalProgress: globalProgress)
            } catch is CancellationError {
                if openingGeneration == generation { cancelReaderOpening() }
                return
            } catch {
                guard openingGeneration == generation, sessionScope == scope,
                      library.activeCodeSourceRevision == sourceRevision else { return }
                openingTimeoutTask?.cancel()
                openingTimeoutTask = nil
                openingRoute = nil
                openingTask = nil
                openingError = error.localizedDescription
                failedOpeningRoute = route
            }
        }
    }

    private struct SearchResultGroup: Identifiable {
        let id: String
        let results: [CodeSearchResult]
        let familyName: String
        let editionLabel: String
        let editionYear: Int
        let familyRank: Int

        init(id: String, codeSectionName: String, results: [CodeSearchResult]) {
            self.id = id
            self.results = results
            let sourceName = results.first?.sourceCodeName ?? codeSectionName
            familyName = Self.familyName(for: sourceName)
            let edition = Self.editionLabel(for: sourceName, version: results.first?.sourceVersion)
            editionLabel = edition
            editionYear = edition.range(of: #"\d{4}"#, options: .regularExpression)
                .flatMap { Int(edition[$0]) } ?? 0
            familyRank = Self.familyRank(for: familyName)
        }

        static func familyName(for sourceName: String) -> String {
            var name = sourceName
            name = name.replacingOccurrences(of: #"^\d{4} "#, with: "", options: .regularExpression)
            if name == name.uppercased() { name = name.capitalized }
            return name
        }

        static func editionLabel(for name: String, version: String?) -> String {
            if let range = name.range(of: #"^\d{4}"#, options: .regularExpression) {
                return String(name[range])
            }
            let edition = NativeReaderEditionLabel.label(for: version)
            if edition.hasPrefix("effective ") {
                let dateText = String(edition.dropFirst(10))
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd"
                if let date = formatter.date(from: dateText) {
                    formatter.dateFormat = "MMMM d"
                    return "\(dateText.prefix(4)) · effective \(formatter.string(from: date))"
                }
                return edition
            }
            return edition.prefix(1).uppercased() + edition.dropFirst()
        }

        private static func familyRank(for familyName: String) -> Int {
            let order = ["building code", "existing building code", "fuel gas", "mechanical",
                         "plumbing", "energy", "electrical", "fire", "zoning", "housing",
                         "general administrative", "administrative", "local laws"]
            let lower = familyName.lowercased()
            if lower == "building code" { return 0 }
            return order.dropFirst().firstIndex(where: { lower.contains($0) }) ?? order.count
        }
    }

    private func compactGroupTitle(_ group: SearchResultGroup) -> String {
        "\(group.familyName) · \(group.editionLabel)"
    }

    private func sectionGroupHeader(_ group: SearchResultGroup) -> some View {
        let expanded = expandedSearchGroups.contains(group.id)
        let title = compactGroupTitle(group)
        return Button {
            if expanded {
                expandedSearchGroups.remove(group.id)
            } else {
                expandedSearchGroups.insert(group.id)
            }
        } label: {
            HStack(spacing: 12) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(bookAccent(group.results.first?.sourceCodeName ?? group.familyName))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(groupCountLabel(group))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(groupAccessibilityValue(group, expanded: expanded))
        .accessibilityIdentifier("search-group-\(group.id)")
    }

    private func groupCountLabel(_ group: SearchResultGroup) -> String {
        let count = group.results.count
        return library.isSearchInProgress || isSearchRequestPending ? "\(count) loaded" : "\(count)"
    }

    private func groupAccessibilityValue(_ group: SearchResultGroup, expanded: Bool) -> String {
        let disclosure = expanded ? "Expanded" : "Collapsed"
        if library.isSearchInProgress || isSearchRequestPending {
            return "\(disclosure), still searching"
        }
        let count = group.results.count
        return "\(disclosure), \(count) \(count == 1 ? "result" : "results")"
    }

    private func resultRow(_ result: CodeSearchResult) -> some View {
        let accent = bookAccent(result.sourceCodeName ?? library.codeSectionName(id: result.codeSectionID))
        let presentation = NativeSearchResultPresentation(
            sectionNumber: result.sectionNumber,
            title: result.displayTitle,
            isParagraph: result.kind == .textBlock,
            parentLabel: resultParentLabels[result.searchIdentity],
            snippet: resultPreviews[result.searchIdentity] ?? result.snippet,
            matchedSubsection: result.fireSubsection)
        return VStack(alignment: .leading, spacing: 5) {
            let tableMatch = NativeSearchCitation.tableNumber(in: query) == result.sectionNumber.lowercased()
                && result.snippet.localizedCaseInsensitiveContains("Table " + result.sectionNumber)
            let item = NativeSearchResultPresentation.itemNumber(result.sectionNumber)
            if tableMatch {
                Text("Table " + result.sectionNumber).font(.callout.weight(.semibold))
            } else if let item {
                itemHeading(presentation.context, fallback: "Chapter " + result.chapterNumber, accent: accent)
                Text("Item " + item).font(.footnote).foregroundStyle(accent)
            } else {
                if result.kind == .textBlock || result.fireSubsection != nil {
                    Text(presentation.heading).font(.callout.weight(.semibold))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                } else {
                    sectionHeading(result.sectionNumber, title: result.displayTitle, accent: accent)
                }
                if !presentation.context.isEmpty {
                    Text(presentation.context).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            let excerpt = item != nil && presentation.excerpt.isEmpty ? result.displayTitle : presentation.excerpt
            if !excerpt.isEmpty {
                Text(highlightedSearchText(excerpt, query: query, accent: accent.opacity(0.2)))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func highlightedSearchText(
        _ text: String,
        query: String,
        accent: Color
    ) -> AttributedString {
        var attributed = AttributedString(text)
        let tokens = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { !$0.isEmpty }

        guard !tokens.isEmpty else { return attributed }

        for token in tokens {
            var searchRange = attributed.startIndex..<attributed.endIndex
            while let range = attributed[searchRange].range(of: token, options: [.caseInsensitive, .diacriticInsensitive]) {
                attributed[range].backgroundColor = UIColor(accent)
                searchRange = range.upperBound..<attributed.endIndex
            }
        }

        return attributed
    }

    private func dismissKeyboard() {
        isSearchFieldFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

@MainActor
private final class SearchChapterPrewarmer {
    private var context: SearchChapterReuseContext?
    private var order: [SearchReaderRoute] = []
    private var destinations: [SearchReaderRoute: PreparedSearchReaderDestination] = [:]

    func prepared(route: SearchReaderRoute, matching context: SearchChapterReuseContext) -> PreparedSearchReaderDestination? {
        guard self.context == context else { return nil }
        return destinations.removeValue(forKey: route)
    }

    func prewarm(route: SearchReaderRoute, context: SearchChapterReuseContext, library: CodeLibraryViewModel) async {
        guard !Task.isCancelled else { return }
        if self.context != context {
            self.context = context
            order.removeAll(keepingCapacity: true)
            destinations.removeAll(keepingCapacity: true)
        }
        // Keep only the first visible candidate in each of two chapters.
        guard order.count < 2, !order.contains(where: {
            $0.sourceVersion == route.sourceVersion && $0.codeSectionID == route.codeSectionID
                && $0.chapterNumber == route.chapterNumber
        }) else { return }
        order.append(route)
        do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        guard self.context == context,
              let destination = try? await PreparedSearchReaderDestination.prepare(
                route: route, sharedLibrary: library, searchQuery: context.query
              ), !Task.isCancelled, self.context == context else { return }
        if destination.canReusePreparedChapter {
            destinations[route] = destination
            LocalPerformanceRecorder.record(.searchChapterPrewarmCompleted)
        }
    }
}

struct ReaderHandoffMenu: View {
    let onOpen: (BrowserContextID) -> Void

    var body: some View {
        Menu {
            Button(readerDestinationLabel(.primary)) { onOpen(.primary) }
            Button(readerDestinationLabel(.secondary)) { onOpen(.secondary) }
        } label: {
            ToolbarActionIcon(systemImage: "book")
        }
        .accessibilityLabel("Open passage in a permanent Reader")
    }

    private func readerDestinationLabel(_ destination: BrowserContextID) -> String {
        let reader = destination == .primary ? "Reader 1" : "Reader 2"
        let source = BrowserContextID.rememberedSources()[destination]?.source ?? "Empty"
        return "Open in \(reader) · \(source)"
    }
}

struct PreparedPassagePreview: View {
    let prepared: PreparedSearchReaderDestination
    let library: CodeLibraryViewModel
    let selectedExcerpts: [String]
    let onOpen: (SearchReaderRoute, BrowserContextID) -> Void

    var body: some View {
        NavigationStack {
            SearchChapterReaderDestination(prepared: prepared, sharedLibrary: library, showsDetail: true,
                selectedExcerpts: selectedExcerpts)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        ReaderHandoffMenu { handoff(to: $0) }
                    }
                }
        }
        // Replace the independent library when a different passage is presented.
        .id(prepared.id)
        .environment(\.usesFloatingPassageSurface, true)
    }

    private func handoff(to destination: BrowserContextID) {
        guard let source = prepared.library.selectedVersion?.codeVersion else { return }
        let route = SearchReaderRoute(sectionID: prepared.section.id, sourceVersion: source)
        onOpen(route, destination)
    }
}

private struct NativeProjectSearchView: View {
    private struct Request: Equatable {
        let text: String
        let projectID: String
        let owner: NativePrivateRequestIdentity
        let searchNotes: Bool
        let searchAssistant: Bool
        let bookmarkRevision: Int
        let connectionGeneration: UInt
    }

    private struct Results {
        let request: Request
        let status: String
        let notes: [ProjectNotebookCardSummary]
        let conversations: [ResearchConversationSummary]
        let evidence: [BookmarkedSection]
        var records: [ProjectMatch] = []
    }

    private struct ProjectMatch: Identifiable, Hashable {
        let section: ProjectOverviewSection
        let key: String
        let title: String
        let text: String
        var id: String { section.rawValue + ":" + key }
    }

    private struct VersionList {
        let owner: NativePrivateRequestIdentity
        let projectID: String
        let generation: UInt
        let date: Date
        let reports: [ProjectReportSummary]
    }

    @EnvironmentObject private var library: CodeLibraryViewModel
    @State private var requestedSearch: Request?
    @State private var results: Results?
    @State private var openedRecord: ProjectMatch?
    @State private var versions: VersionList?
    @State private var openedNote: ProjectNotebookCardSummary?
    @State private var openedEvidence: BookmarkedSection?

    let project: CodeFolder
    let projectID: String
    let query: String
    let isSelected: Bool
    let dismissKeyboard: () -> Void

    private var searchRequest: Request? {
        let text = ResearchNotebookHandoffPresentation.boundedText(
            query.trimmingCharacters(in: .whitespacesAndNewlines), maximumUTF16Count: 200)
        guard text.count >= 2, library.selectedTab == .search, library.hasProjectAccess,
              library.activeBackendProjectID == projectID, let owner = library.privateRequestIdentity else { return nil }
        return Request(text: text, projectID: projectID, owner: owner,
                       searchNotes: library.hasCapability(.notebook), searchAssistant: library.hasResearchAccess,
                       bookmarkRevision: library.bookmarkRevision, connectionGeneration: library.networkConnectionGeneration)
    }

    var body: some View {
        let currentResults = results.flatMap { $0.request == searchRequest ? $0 : nil }
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let status = currentResults?.status, !status.isEmpty {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("project-search-status")
                }
                if let records = currentResults?.records, !records.isEmpty {
                    ForEach(ProjectOverviewSection.allCases, id: \.self) { section in
                        let matches = records.filter { $0.section == section }
                        if !matches.isEmpty {
                            Text(section == .reports ? "Report versions" : section.rawValue.capitalized)
                                .font(.headline).accessibilityAddTraits(.isHeader)
                            ForEach(matches.prefix(30)) { match in
                                result(title: match.title, text: match.text) { openedRecord = match }
                            }
                        }
                    }
                }
                if let notes = currentResults?.notes, !notes.isEmpty {
                    Text("Notes").font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(notes) { note in
                        result(title: note.title.isEmpty ? "Untitled note" : note.title, text: note.plainText) {
                            openedNote = note
                        }
                        .accessibilityIdentifier("project-search-note-\(note.id)")
                    }
                }
                if let conversations = currentResults?.conversations, !conversations.isEmpty {
                    Text("Assistant").font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(conversations) { conversation in
                        result(title: conversation.title, text: conversation.searchSnippet ?? conversation.starterQuestion ?? "") {
                            guard library.hasResearchAccess, library.activeBackendProjectID == projectID else { return }
                            library.activeResearchConversationID = conversation.id
                            library.researchHistoryIsPresented = false
                            library.follow(.research)
                        }
                        .accessibilityIdentifier("project-search-conversation-\(conversation.id)")
                    }
                }
                if let evidence = currentResults?.evidence, !evidence.isEmpty {
                    Text("Saved passages").font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(evidence, id: \.self) { item in
                        result(title: "\(item.codeSectionName) · \(NativeReaderEditionLabel.label(for: item.codeVersion)) · § \(item.sectionNumber)",
                               text: [item.displayTitle, evidenceText(item)].filter { !$0.isEmpty }.joined(separator: " — ")) {
                            openedEvidence = item
                        }
                        .accessibilityIdentifier("project-search-evidence-\(item.id)")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .codeTabAlignedHorizontalPadding()
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: dismissKeyboard)
        .contentMargins(.bottom, CodeScreenMetrics.bottomSearchScrollClearance, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
        .scrollIndicators(.hidden)
        .codeNavigationTopScrollEdge()
        .background(CodeAppBackdrop(accent: Color(uiColor: library.accentColor())).ignoresSafeArea())
        .navigationDestination(item: $openedRecord) { match in
            if library.activeBackendProjectID == projectID && library.hasProjectAccess {
                switch match.section {
                case .context:
                    ProjectEditableSection(title: "Context", accentColor: .appChrome) { editing in
                        ProjectContextView(folderID: project.id, isEditing: editing)
                    }
                case .zoning:
                    ProjectEditableSection(title: "Zoning", accentColor: .appChrome) { editing in
                        ProjectFactsView(folderID: project.id, isEditing: editing, initialFactID: match.key)
                    }
                case .calculator:
                    ProjectCalculatorView(initialDraftID: match.key, folderID: project.id, accentColor: .appChrome)
                case .reports:
                    SearchReportPreview(projectID: projectID, reportID: match.key)
                }
            }
        }
        .navigationDestination(item: $openedNote) { note in
            if library.activeBackendProjectID == projectID && library.hasProjectAccess {
                ProjectSearchNotebookDestination(project: project, projectID: projectID, noteID: note.id)
            }
        }
        .navigationDestination(item: $openedEvidence) { item in
            if library.activeBackendProjectID == projectID && library.hasProjectAccess {
                item.chapterReader(in: project.id, library: library)
            }
        }
        .onChange(of: searchRequest, initial: true) { _, request in
            requestedSearch = isSelected ? request : nil
            if results?.request != request { results = nil }
        }
        .onChange(of: isSelected) { _, selected in
            // Keep the request and results alive while Codes is visible.
            if selected { requestedSearch = searchRequest }
        }
        .task(id: requestedSearch) {
            if let requestedSearch { await search(requestedSearch) }
        }
    }

    private func search(_ request: Request) async {
        func isCurrent() -> Bool {
            !Task.isCancelled && requestedSearch == request && searchRequest == request
        }
        guard isCurrent() else { return }
        do {
            try await Task.sleep(for: searchTypingDelay)
        } catch { return }
        guard isCurrent() else { return }
        let text = request.text
        let evidence = Array(library.bookmarks(inFolder: project.id).lazy.filter {
            $0.sectionNumber.localizedCaseInsensitiveContains(text) ||
                $0.displayTitle.localizedCaseInsensitiveContains(text) ||
                evidenceText($0).localizedCaseInsensitiveContains(text)
        }.prefix(30))
        results = Results(request: request, status: "Searching project…", notes: [], conversations: [], evidence: evidence)
        async let notebook = request.searchNotes ? try? library.notebookCards(projectID: projectID) : nil
        async let assistant = request.searchAssistant ?
            try? library.searchProjectConversations(projectID: projectID, query: text) : nil
        async let local = try? ProjectCalculatorDraft.localDrafts(accountID: request.owner.accountID, projectID: projectID)
        let reports: [ProjectReportSummary]?
        if let versions, versions.owner == request.owner, versions.projectID == projectID,
           versions.generation == request.connectionGeneration, Date().timeIntervalSince(versions.date) < 60 {
            reports = versions.reports
        } else {
            reports = try? await library.searchReportVersions(projectID: projectID)
            guard isCurrent() else { return }
            if let reports {
                versions = VersionList(owner: request.owner, projectID: projectID, generation: request.connectionGeneration,
                                       date: Date(), reports: reports)
            }
        }
        let (notebookPage, assistantPage, drafts) = await (notebook, assistant, local)
        guard isCurrent() else { return }
        let notes = Array(PermitextReleaseSurfaceVisibility.visibleNotebookCards(notebookPage?.cards ?? []).lazy.filter {
            $0.archivedAt == nil && ($0.title.localizedCaseInsensitiveContains(text) ||
                                    $0.plainText.localizedCaseInsensitiveContains(text))
        }.prefix(30))
        let conversations = Array((assistantPage?.conversations ?? []).lazy.filter {
            $0.primaryProjectID == projectID && $0.historyHiddenAt == nil &&
                ($0.searchSnippet != nil || $0.title.localizedCaseInsensitiveContains(text) ||
                 ($0.starterQuestion?.localizedCaseInsensitiveContains(text) ?? false))
        }.prefix(30))
        var records = [ProjectMatch(section: .context, key: "context", title: project.name,
                                    text: [project.address, project.description].joined(separator: " · "))]
        records += project.structuredFacts.map {
            ProjectMatch(section: .zoning, key: $0.id, title: $0.label, text: $0.value)
        }
        records += (drafts ?? []).map { draft in
            let values = ["spaceFunction", "spaceLocation", "area", "factor", "seating", "customReason"].compactMap { draft.input[$0] }
            return ProjectMatch(section: .calculator, key: draft.id, title: draft.title,
                                text: (values + [draft.savedNote?.title ?? ""]).filter { !$0.isEmpty }.joined(separator: " · "))
        }
        records += (reports ?? []).map {
            ProjectMatch(section: .reports, key: $0.id, title: "\($0.title) · V\($0.reportVersion)",
                         text: $0.author.displayName + " · " + $0.reportDate)
        }
        records.removeAll { !$0.title.localizedCaseInsensitiveContains(text) && !$0.text.localizedCaseInsensitiveContains(text) }
        let unavailable = [request.searchNotes && notebookPage == nil ? "Notes" : nil,
                           request.searchAssistant && assistantPage == nil ? "Assistant" : nil,
                           drafts == nil ? "Calculations" : nil, reports == nil ? "Report versions" : nil].compactMap { $0 }
        let categories = [request.searchNotes ? "Notes" : nil, request.searchAssistant ? "Assistant" : nil,
                          "saved passages", "context", "zoning", "local calculations", "report versions"].compactMap { $0 }
        var notices: [String] = []
        if !unavailable.isEmpty { notices.append(unavailable.joined(separator: ", ") + " could not be searched.") }
        else if notes.isEmpty && conversations.isEmpty && evidence.isEmpty && records.isEmpty {
            notices.append("No matches in " + categories.joined(separator: ", ") + ".")
        }
        if [notes.count, conversations.count, evidence.count].contains(30) ||
            Dictionary(grouping: records, by: \.section).values.contains(where: { $0.count > 30 }) {
            notices.append("Showing up to 30 matches per category.")
        }
        results = Results(request: request, status: notices.joined(separator: " "), notes: notes,
                          conversations: conversations, evidence: evidence, records: records)
    }

    private func evidenceText(_ item: BookmarkedSection) -> String {
        item.selectedExcerpts.isEmpty ? item.previewText : item.selectedExcerpts.joined(separator: " ")
    }

    private func result(title: String, text: String, open: @escaping () -> Void) -> some View {
        Button {
            dismissKeyboard()
            open()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                if !text.isEmpty { Text(preview(text)).font(.footnote).foregroundStyle(.secondary).lineLimit(3) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func preview(_ value: String) -> String {
        let phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let match = value.range(of: phrase, options: .caseInsensitive)?.lowerBound ?? value.startIndex
        let start = value.index(match, offsetBy: -48, limitedBy: value.startIndex) ?? value.startIndex
        let end = value.index(start, offsetBy: 200, limitedBy: value.endIndex) ?? value.endIndex
        return (start == value.startIndex ? "" : "…") + String(value[start..<end]) + (end == value.endIndex ? "" : "…")
    }
}

private struct SearchReportPreview: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.dismiss) private var dismiss
    let projectID: String
    let reportID: String
    @State private var url: URL?
    @State private var failed = false

    var body: some View {
        Group {
            if let url { ProjectReportPDFPreviewSheet(fileURL: url, manifestID: reportID) { dismiss() } }
            else if failed { Text("This report PDF could not be opened.") }
            else { ProgressView("Opening report…") }
        }.task(id: reportID) {
            do { url = try await library.projectReportPDF(manifestID: reportID, expectedProjectID: projectID) }
            catch { failed = true }
        }
    }
}

private struct ProjectSearchNotebookDestination: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @State private var research: [NativeNotebookReferenceCandidate] = []
    let project: CodeFolder
    let projectID: String
    let noteID: String

    var body: some View {
        let evidence = library.bookmarks(inFolder: project.id).map { bookmark in
            NativeNotebookReferenceCandidate(kind: "canonicalSection", referenceID: String(bookmark.id),
                label: "\(bookmark.codeSectionName) · § \(bookmark.sectionNumber) · \(bookmark.displayTitle)",
                detail: "Saved passage", sectionID: String(bookmark.id), codeVersion: bookmark.codeVersion)
        }
        ProjectNotebookView(projectID: projectID, projectName: project.name, accentColor: Color(uiColor: library.accentColor()),
                            referenceCandidates: evidence + research, initialCardID: noteID)
            .task {
                let owner = library.privateRequestIdentity
                guard let snapshot = try? await library.projectHubSnapshot(folderID: project.id),
                      !Task.isCancelled, owner == library.privateRequestIdentity,
                      library.activeBackendProjectID == projectID else { return }
                research = snapshot.researchAnswers.map {
                    NativeNotebookReferenceCandidate(kind: "researchAnswer", referenceID: $0.id,
                        label: $0.question, detail: "per codes Assistant", conversationID: $0.conversationID)
                }
            }
    }
}

struct SharedReaderLink: Identifiable {
    let id: URL
    let sectionID: Int64

    @MainActor init?(url: URL) {
        guard url.path.contains("/chapter/"),
              let sectionID = CodeLibraryViewModel.deepLinkedSectionID(from: url) else { return nil }
        id = url
        self.sectionID = sectionID
    }
}

struct SharedReaderLinkView: View {
    let link: SharedReaderLink
    @ObservedObject var library: CodeLibraryViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var prepared: PreparedSearchReaderDestination?
    @State private var failure: String?
    @State private var enableAction: (() -> Void)?
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            Group {
                if let prepared {
                    SearchChapterReaderDestination(prepared: prepared, sharedLibrary: library)
                } else if let enableAction {
                    Button("Enable code edition", action: enableAction)
                } else if let failure {
                    VStack {
                        Text(failure)
                        Button("Try again") { attempt += 1 }
                    }
                } else {
                    ProgressView("Opening passage")
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        .task(id: library.isInitialContentLoaded ? attempt : -1) {
            guard library.isInitialContentLoaded else { return }
            failure = nil
            enableAction = nil
            let context = library.captureCodeSourceNavigationContext()
            do {
                guard let edition = await library.citationEdition(for: link.sectionID) else {
                    throw PreparedSearchReaderDestination.PreparationError.unavailable
                }
                var route = SearchReaderRoute(sectionID: link.sectionID, sourceVersion: edition)
                route.sharedHeading = link.id.fragment?.removingPercentEncoding
                prepared = try await PreparedSearchReaderDestination.prepare(route: route, sharedLibrary: library)
            } catch PreparedSearchReaderDestination.PreparationError.requiresEnable(let target) {
                enableAction = {
                    if let context, library.enableCodeSourceForNavigation(source: target.source, context: context) {
                        attempt += 1
                    } else {
                        enableAction = nil
                        failure = "The code edition could not be enabled."
                    }
                }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}

private struct SearchChapterReaderDestination: View {
    @ObservedObject private var sharedLibrary: CodeLibraryViewModel
    @StateObject private var library: CodeLibraryViewModel
    @Environment(\.isEvidenceReaderCard) private var isFloatingChapter
    @State private var accountPresentationID = UUID()
    @State private var offersWorkspace = false
    @State private var createsWorkspace = false
    @State private var workspaceName = ""
    let isSharedCitation: Bool
    let chapter: CodeChapter
    let initialSection: CodeSectionSummary
    let nativeOpening: NativeReaderPreparedOpening?
    let passage: ReaderView.PreparedPassage?
    let fireSubsection: NativeFireCodeSubsection?
    let showsDetail: Bool
    let selectedExcerpts: [String]

    init(prepared: PreparedSearchReaderDestination, sharedLibrary: CodeLibraryViewModel, showsDetail: Bool = false,
         selectedExcerpts: [String] = []) {
        isSharedCitation = prepared.isSharedCitation
        self.showsDetail = showsDetail
        self.selectedExcerpts = selectedExcerpts
        self.sharedLibrary = sharedLibrary
        self.chapter = prepared.chapter
        self.initialSection = showsDetail ? prepared.section : prepared.chapterOpeningSection
        self.nativeOpening = prepared.nativeOpening
        self.passage = prepared.passage
        self.fireSubsection = prepared.fireSubsection
        _library = StateObject(wrappedValue: prepared.library)
    }

    var body: some View {
        Group {
            if showsDetail {
                let verifiedPassage = passage.flatMap { prepared in
                    prepared.context == library.captureCodeSourceNavigationContext() &&
                    prepared.versionFileName == library.selectedVersionFileName ? prepared : nil
                }
                ReaderView(
                    sectionID: initialSection.id,
                    codeVersion: library.selectedVersion?.codeVersion,
                    usesCompactSourceHeader: true,
                    showsSearchPassageHeading: true,
                    selectedExcerpts: selectedExcerpts,
                    fireSubsection: fireSubsection,
                    preparedPassage: verifiedPassage
                )
            } else {
                ChapterHTMLReaderView(chapter: chapter, initialSection: initialSection,
                                      preparedNativeOpening: nativeOpening, opensEvidenceWithContext: isFloatingChapter,
                                      highlightsInitialSection: isFloatingChapter)
            }
        }
        .environmentObject(library)
        .modifier(PermitextAccountFlowPresentation(library: sharedLibrary, ownerID: accountPresentationID))
        .onAppear {
            sharedLibrary.accountPresentationOwnerID = accountPresentationID
            offersWorkspace = isSharedCitation && sharedLibrary.hasProjectAccess &&
                sharedLibrary.signedInAccount != nil && sharedLibrary.readerSaveDestinationProject == nil
        }
        .confirmationDialog("Choose a workspace", isPresented: $offersWorkspace, titleVisibility: .visible) {
            ForEach(sharedLibrary.readerSaveDestinationProjects) { project in
                Button(project.name) { sharedLibrary.selectReaderSaveDestination(.project(project.clientID)) }
            }
            if sharedLibrary.readerSaveDestinationProjects.isEmpty {
                Button("Create Workspace") { createsWorkspace = true }
            }
            Button("Keep Reading", role: .cancel) {}
        }
        .alert("Create Workspace", isPresented: $createsWorkspace) {
            TextField("Workspace name", text: $workspaceName)
            Button("Create") {
                let name = workspaceName.trimmingCharacters(in: .whitespacesAndNewlines)
                if sharedLibrary.hasProjectAccess, !name.isEmpty, let project = sharedLibrary.createFolder(name: name) {
                    sharedLibrary.selectReaderSaveDestination(.project(project.clientID))
                }
            }.disabled(workspaceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Keep Reading", role: .cancel) {}
        }
        .onDisappear {
            if sharedLibrary.accountPresentationOwnerID == accountPresentationID {
                sharedLibrary.accountPresentationOwnerID = nil
            }
        }
        .onChange(of: sharedLibrary.signedInAccount?.appUserID) { _, _ in
            library.synchronizeIndependentReaderSession(from: sharedLibrary)
        }
        .onChange(of: sharedLibrary.bookmarkRevision) { _, _ in
            library.reconcileExternalSavedWorkChange(scheduleAccountSync: false)
        }
        .onChange(of: library.bookmarkRevision) { _, _ in
            sharedLibrary.reconcileExternalSavedWorkChange(from: library, scheduleAccountSync: true)
        }
        .onChange(of: sharedLibrary.readerTheme) { _, _ in
            library.synchronizeIndependentReaderSession(from: sharedLibrary)
        }
        .onChange(of: sharedLibrary.currentCapabilityContract) { _, _ in
            library.synchronizeIndependentReaderSession(from: sharedLibrary)
        }
        .onChange(of: sharedLibrary.activeProjectID) { _, _ in
            library.synchronizeIndependentReaderSession(from: sharedLibrary)
        }
        .onReceive(NotificationCenter.default.publisher(for: .permitextSavedWorkDidChange)) { notification in
            guard (notification.object as? CodeLibraryViewModel) !== library else { return }
            library.reconcileExternalSavedWorkChange(scheduleAccountSync: false)
        }
        .onChange(of: library.pendingResearchSelections) { _, selections in
            guard !selections.isEmpty else { return }
            for selection in selections { sharedLibrary.sendToResearch(selection) }
            library.acknowledgePendingResearchSelections(selections)
        }
        .onChange(of: library.selectedTab) { _, tab in
            if tab == .research { sharedLibrary.selectedTab = .research }
        }
    }

}

#if DEBUG
#Preview("Search") {
    SearchView()
        .environmentObject(CodeLibraryViewModel.preview())
        .preferredColorScheme(.light)
}
#endif


private struct IsGlobalSearchPresentedKey: EnvironmentKey {
    static let defaultValue = false
}

private struct OpenPermitextSearchKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var isGlobalSearchPresented: Bool {
        get { self[IsGlobalSearchPresentedKey.self] }
        set { self[IsGlobalSearchPresentedKey.self] = newValue }
    }
    var openPermitextSearch: (() -> Void)? {
        get { self[OpenPermitextSearchKey.self] }
        set { self[OpenPermitextSearchKey.self] = newValue }
    }
}

struct GlobalSearchPresentation: ViewModifier {
    @EnvironmentObject private var library: CodeLibraryViewModel

    func body(content: Content) -> some View {
        content
            .environment(\.openPermitextSearch, { library.selectedTab = .search })
            .environment(\.isGlobalSearchPresented, library.selectedTab == .search)
    }
}

/// Shared by visible/near-visible rows; permits remain held until synchronous
/// snippet extraction actually returns, even when its UI consumer is cancelled.
actor SearchPreviewLimiter {
    private let limit: Int
    private var active = 0
    private var waiters: [(UUID, CheckedContinuation<Bool, Never>)] = []

    init(limit: Int) { self.limit = max(1, limit) }

    func acquire() async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return false }
            if active < limit {
                active += 1
                return true
            }
            return await withCheckedContinuation { continuation in
                waiters.append((id, continuation))
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.0 == id }) else { return }
        waiters.remove(at: index).1.resume(returning: false)
    }

    func release() {
        if !waiters.isEmpty {
            waiters.removeFirst().1.resume(returning: true)
        } else {
            active -= 1
        }
    }
}
