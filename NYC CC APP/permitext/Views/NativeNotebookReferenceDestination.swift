import SwiftUI

extension EnvironmentValues {
    @Entry var isCitationReader = false
}

/// A route carries source identity, never a title parsed as a locator. Legacy
/// canonical references may contain a bookmark client ID instead of a section ID.
struct NativeNotebookReferenceRoute: Identifiable, Hashable {
    let referenceKind: String
    let referenceID: String
    let label: String
    var source: NotebookEvidenceSource? = nil
    var passages: [NotebookEvidencePassage] = []
    var codeVersion: String? = nil

    var id: String { "\(referenceKind):\(referenceID):\(source?.codeVersion ?? codeVersion ?? "")" }
}

private struct NativeNotebookReaderTarget: Hashable {
    let sectionID: Int64
    let codeVersion: String
    let codeSectionID: Int64?
}

enum NativeNotebookReferenceIdentity {
    static func acceptsCandidateMetadata(kind: String, referenceID: String) -> Bool {
        kind != "canonicalSection" || Int64(referenceID) == nil
    }

    /// A section number alone does not establish an edition. Only a saved
    /// client identity, or an explicit section + canonical edition pair, can
    /// resolve through bookmarks; bare numeric IDs need catalog uniqueness.
    static func bookmarkMatches(referenceID: String, canonicalEdition: String?, sectionID: String,
                                clientID: String?, bookmarkEdition: String) -> Bool {
        guard !referenceID.isEmpty else { return false }
        let identityMatches = clientID == referenceID || (canonicalEdition != nil && sectionID == referenceID)
        return identityMatches && (canonicalEdition == nil || canonicalEdition == bookmarkEdition)
    }

    static func citationSectionID(explicit: String?, matchedSourceSectionIDs: [String]) -> String? {
        if let explicit, !explicit.isEmpty { return explicit }
        let unique = Set(matchedSourceSectionIDs.filter { !$0.isEmpty })
        return unique.count == 1 ? unique.first : nil
    }
}

/// Pushed by the Note, so ordinary Back navigation leaves its mounted editor
/// and draft intact. Opening a reference never changes the selected main tab.
struct NativeNotebookReferenceDestination: View {
    let route: NativeNotebookReferenceRoute
    let projectID: String
    @ObservedObject var sharedLibrary: CodeLibraryViewModel
    @State private var readerTarget: NativeNotebookReaderTarget?
    @State private var errorMessage: String?
    @State private var isLoading = true
    private let owner: NativePrivateRequestIdentity?

    init(route: NativeNotebookReferenceRoute, projectID: String, sharedLibrary: CodeLibraryViewModel) {
        self.route = route
        self.projectID = projectID
        self.sharedLibrary = sharedLibrary
        self.owner = sharedLibrary.privateRequestIdentity
    }

    private var isCurrentOwner: Bool { owner != nil && owner == sharedLibrary.privateRequestIdentity }

    var body: some View {
        Group {
            if !isCurrentOwner {
                ContentUnavailableView("Reference unavailable", systemImage: "lock", description: Text("Sign in again to open this Note’s sources."))
            } else if let readerTarget {
                LinkedChapterReaderDestination(sectionID: readerTarget.sectionID, codeVersion: readerTarget.codeVersion,
                    codeSectionID: readerTarget.codeSectionID, passages: route.passages,
                    isWholeSection: route.source?.scope == "section", sourceBlockID: route.source?.blockID,
                    sharedLibrary: sharedLibrary)
                    .environment(\.isCitationReader, true)
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("Reference unavailable", systemImage: "doc.questionmark")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Retry") { Task { await loadReference() } }
                }
            } else if isLoading {
                ProgressView("Opening reference…")
            }
        }
        .navigationTitle("Linked source")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: route.id) { await loadReference() }
        .onChange(of: sharedLibrary.privateSessionID) { _, _ in
            readerTarget = nil
        }
    }

    @MainActor private func loadReference() async {
        guard isCurrentOwner else { return }
        isLoading = true
        errorMessage = nil
        defer { if isCurrentOwner { isLoading = false } }
        guard ["canonicalSection", "selectedPassage", "evidence"].contains(route.referenceKind) else {
            errorMessage = "This reference type cannot be opened on this iPhone yet."
            return
        }
        if let source = route.source {
            guard let sectionID = Int64(source.sectionID), !source.codeVersion.isEmpty else {
                errorMessage = "This passage is missing its exact section and edition. No alternative source was opened."
                return
            }
            readerTarget = NativeNotebookReaderTarget(sectionID: sectionID, codeVersion: source.codeVersion, codeSectionID: nil)
            return
        }
        if route.referenceKind == "selectedPassage" {
            errorMessage = "This passage link is missing its exact source locator. No alternative source was opened."
            return
        }
        let projectBookmarks = sharedLibrary.folders.first(where: { sharedLibrary.backendProjectID(for: $0.id) == projectID })
            .map { sharedLibrary.bookmarks(inFolder: $0.id) } ?? []
        let matches = (projectBookmarks + sharedLibrary.bookmarks).filter {
            NativeNotebookReferenceIdentity.bookmarkMatches(referenceID: route.referenceID,
                canonicalEdition: route.codeVersion.map(UserContentSyncCodeVersion.server), sectionID: String($0.id),
                clientID: $0.clientID, bookmarkEdition: UserContentSyncCodeVersion.server($0.codeVersion))
        }
        let targets = Set(matches.map { NativeNotebookReaderTarget(sectionID: $0.id, codeVersion: UserContentSyncCodeVersion.server($0.codeVersion), codeSectionID: $0.codeSectionID) })
        if targets.count == 1, let target = targets.first {
            readerTarget = target
            return
        }
        guard targets.isEmpty, let sectionID = Int64(route.referenceID) else {
            errorMessage = "This saved reference does not identify a unique section and edition. No alternative source was opened."
            return
        }
        if let codeVersion = route.codeVersion, !codeVersion.isEmpty {
            readerTarget = NativeNotebookReaderTarget(sectionID: sectionID, codeVersion: codeVersion, codeSectionID: nil)
            return
        }
        let access = await sharedLibrary.authoredSourceNavigationAccess(sectionID: sectionID)
        guard isCurrentOwner, !Task.isCancelled else { return }
        switch access {
        case .allowed(let target), .requiresEnable(let target):
            readerTarget = NativeNotebookReaderTarget(sectionID: target.sectionID, codeVersion: target.source.canonicalEdition, codeSectionID: target.source.categoryID)
        case .unavailable:
            errorMessage = "The exact source and edition could not be identified in the installed library. No alternative source was opened."
        }
    }
}

/// Pushed on the originating stack. Its chapter, library and viewport belong to
/// this destination, independently of the tabs and handoff for the main Reader.
struct LinkedChapterReaderDestination: View {
    let sectionID: Int64
    let codeVersion: String
    let codeSectionID: Int64?
    let passages: [NotebookEvidencePassage]
    var isWholeSection = false
    var evidenceFolderID: Int64? = nil
    var sourceBlockID: String? = nil
    @Environment(\.isEvidenceReaderCard) private var isEvidenceReaderCard
    @Environment(\.evidenceReaderOpening) private var opening
    @ObservedObject private var sharedLibrary: CodeLibraryViewModel
    @State private var prepared: PreparedSearchReaderDestination?
    @State private var fallbackLibrary: CodeLibraryViewModel?
    @State private var accountPresentationID = UUID()
    @State private var rememberedSectionID: Int64?
    @State private var rememberedBlockID: String?
    @State private var rememberedViewport: NativeReaderViewportPosition?
    @State private var rememberedAnchorID: String?
    @State private var rememberedScrollOffset: Double?
    @State private var sessionID: UUID
    @State private var originTab: AppTab

    init(sectionID: Int64, codeVersion: String, codeSectionID: Int64?, passages: [NotebookEvidencePassage],
         isWholeSection: Bool = false, evidenceFolderID: Int64? = nil, sourceBlockID: String? = nil,
         sharedLibrary: CodeLibraryViewModel) {
        self.sectionID = sectionID
        self.codeVersion = codeVersion
        self.codeSectionID = codeSectionID
        self.passages = passages
        self.isWholeSection = isWholeSection
        self.evidenceFolderID = evidenceFolderID
        self.sourceBlockID = sourceBlockID
        self.sharedLibrary = sharedLibrary
        _sessionID = State(initialValue: sharedLibrary.privateSessionID)
        _originTab = State(initialValue: sharedLibrary.selectedTab)
    }

    private var isActive: Bool { sharedLibrary.selectedTab == originTab }

    var body: some View {
        Group {
            if sharedLibrary.privateSessionID != sessionID {
                ContentUnavailableView("Passage unavailable", systemImage: "lock")
                    .onAppear { opening?.contentReady() }
            } else if let prepared {
                chapter(prepared)
            } else if let fallbackLibrary {
                readerSession(fallbackLibrary) {
                    ReaderView(sectionID: sectionID, codeVersion: codeVersion, codeSectionID: codeSectionID,
                        usesCompactSourceHeader: true,
                        selectedExcerpts: isWholeSection ? [] : passages.map(\.exact))
                }
            } else {
                if isEvidenceReaderCard {
                    NativeReaderLoadingPlaceholder()
                } else {
                    ProgressView("Opening passage…")
                }
            }
        }
        .task(id: sharedLibrary.activeCodeSourceRevision) {
            guard prepared == nil, fallbackLibrary == nil, sharedLibrary.privateSessionID == sessionID else { return }
            do {
                let destination = try await PreparedSearchReaderDestination.prepare(
                    route: SearchReaderRoute(sectionID: sectionID, sourceVersion: codeVersion, codeSectionID: codeSectionID),
                    sharedLibrary: sharedLibrary)
                guard !Task.isCancelled, sharedLibrary.privateSessionID == sessionID else { return }
                LocalPerformanceRecorder.record(.linkedChapterPrepared)
                prepared = destination
                if isEvidenceReaderCard, destination.nativeOpening != nil {
                    // Recently Viewed uses this text when the saved section first becomes visible.
                    _ = await destination.library.loadSectionDetailAsync(sectionID: destination.section.id)
                }
            } catch {
                guard !Task.isCancelled, sharedLibrary.privateSessionID == sessionID else { return }
                // The single-section Reader retains source-enabling and legacy-edition recovery.
                fallbackLibrary = sharedLibrary.makeSearchReaderLibrary(sourceVersion: codeVersion)
            }
        }
    }

    private func chapter(_ prepared: PreparedSearchReaderDestination) -> some View {
        let library = prepared.library
        let occurrences = evidenceFolderID.flatMap { library.readerEvidence[sectionID]?[$0]?.occurrences } ?? [:]
        let linkedPassage = isWholeSection || passages.isEmpty ? nil : LinkedReaderPassage(
            passages: passages, occurrences: occurrences, sourceBlockID: sourceBlockID)
        return readerSession(library) {
            ChapterHTMLReaderView(chapter: prepared.chapter, initialSection: prepared.section,
                rememberedNativeSectionID: $rememberedSectionID, rememberedNativeBlockID: $rememberedBlockID,
                rememberedNativeViewport: $rememberedViewport, rememberedAnchorID: $rememberedAnchorID,
                rememberedScrollOffset: $rememberedScrollOffset, preparedNativeOpening: prepared.nativeOpening,
                linkedPassage: linkedPassage, opensEvidenceWithContext: evidenceFolderID != nil)
        }
    }

    private func readerSession<Content: View>(_ library: CodeLibraryViewModel, @ViewBuilder content: () -> Content) -> some View {
        content()
            .environmentObject(library)
            .environment(\.isBrowserTabActive, isActive)
            .modifier(PermitextAccountFlowPresentation(library: sharedLibrary, ownerID: accountPresentationID))
            .onAppear { updateAccountPresentation(active: isActive) }
            .onChange(of: isActive) { _, active in updateAccountPresentation(active: active) }
            .onDisappear { updateAccountPresentation(active: false) }
            .onChange(of: sharedLibrary.privateSessionID) { _, _ in library.synchronizeIndependentReaderSession(from: sharedLibrary) }
            .onChange(of: sharedLibrary.readerTheme) { _, _ in library.synchronizeIndependentReaderSession(from: sharedLibrary) }
            .onChange(of: sharedLibrary.currentCapabilityContract) { _, _ in library.synchronizeIndependentReaderSession(from: sharedLibrary) }
            .onChange(of: sharedLibrary.activeProjectID) { _, _ in library.synchronizeIndependentReaderSession(from: sharedLibrary) }
            .onChange(of: sharedLibrary.activeCodeSourceRevision) { _, _ in library.synchronizeIndependentReaderSession(from: sharedLibrary) }
            .onChange(of: sharedLibrary.bookmarkRevision) { _, _ in library.reconcileExternalSavedWorkChange(scheduleAccountSync: false) }
            .onChange(of: library.bookmarkRevision) { _, _ in sharedLibrary.reconcileExternalSavedWorkChange(from: library, scheduleAccountSync: true) }
            .onChange(of: library.pendingResearchSelections) { _, selections in
                guard !selections.isEmpty else { return }
                for selection in selections { sharedLibrary.sendToResearch(selection) }
                library.acknowledgePendingResearchSelections(selections)
            }
    }

    private func updateAccountPresentation(active: Bool) {
        if active {
            sharedLibrary.accountPresentationOwnerID = accountPresentationID
        } else if sharedLibrary.accountPresentationOwnerID == accountPresentationID {
            sharedLibrary.accountPresentationOwnerID = nil
        }
    }
}
