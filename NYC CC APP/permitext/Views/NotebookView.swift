import Combine
import ImageIO
import JavaScriptCore
import PhotosUI
import SwiftUI
import UIKit

struct NativeNotebookReferenceCandidate: Identifiable, Hashable, Sendable {
    let kind: String
    let referenceID: String
    let label: String
    let detail: String
    var conversationID: String? = nil
    var sectionID: String? = nil
    var codeVersion: String? = nil
    var source: NotebookEvidenceSource? = nil
    var passages: [NotebookEvidencePassage] = []

    var id: String { "\(kind):\(referenceID)" }
}

struct ResearchNotebookHandoff: Identifiable {
    let id: String
    let question: String
    let projectID: String
    let conversationID: String
    let answerText: String
}

@MainActor
private enum NotebookAnswerFormat {
    private static let context: JSContext? = {
        guard let script = Bundle.main.url(forResource: "notebook-answer-format", withExtension: "js",
                                           subdirectory: "NotebookEditor"),
              let content = try? String(contentsOf: script, encoding: .utf8),
              let context = JSContext() else { return nil }
        context.evaluateScript(content)
        return context.exception == nil ? context : nil
    }()

    static func blocks(from text: String, headingID: String) throws -> [NotebookBlock] {
        try format("notebookAnswerTextBlocks", arguments: [text, headingID])
    }

    static func displayDocument(_ document: NotebookDocument) -> NotebookDocument {
        guard document.document.contains(where: { $0.id.hasPrefix("assistant-answer-") }),
              let payload = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) else { return document }
        return (try? format("formatSavedNotebookAnswers", arguments: [payload])) ?? document
    }

    private static func format<Result: Decodable>(_ method: String, arguments: [Any]) throws -> Result {
        guard let context else { throw NotebookDocumentEditorError.unavailable }
        context.exception = nil
        guard let formatter = context.objectForKeyedSubscript("PermitextNotebookAnswerFormat"),
              let result = formatter.invokeMethod(method, withArguments: arguments)?.toObject(),
              context.exception == nil else { throw NotebookDocumentEditorError.invalidDocument }
        return try JSONDecoder().decode(Result.self, from: JSONSerialization.data(withJSONObject: result))
    }
}

struct ReaderNotebookHandoff: Identifiable {
    let id = UUID().uuidString.lowercased()
    let sectionID: Int64
    let codeVersion: String
    let projectID: String?
}

struct ReaderNotebookSelectionHandoff: Identifiable {
    struct Passage: Identifiable {
        let id = UUID().uuidString.lowercased()
        let section: CodeSectionSummary
        let quote: NotebookEvidencePassage
    }

    let id = UUID().uuidString.lowercased()
    let owner: NativePrivateRequestIdentity
    let createdAt = ISO8601DateFormatter().string(from: Date())
    let projectID: String?
    let codeName: String
    let codeVersion: String
    let passages: [Passage]
}

/// Choose a Note for an Assistant citation or Reader text.
struct NoteDestinationPicker: View {
    let cards: [ProjectNotebookCardSummary]
    @Binding var selection: String
    let recentID: String?

    var body: some View {
        Picker("Note", selection: $selection) {
            Text("New note").tag("")
            if let recent = cards.first(where: { $0.id == recentID }) {
                Text("Last used · \(recent.title.isEmpty ? "Untitled" : recent.title)").tag(recent.id)
            }
            ForEach(cards.filter { $0.id != recentID }.sorted { $0.updatedAt > $1.updatedAt }) { note in
                Text(note.title.isEmpty ? "Untitled" : note.title).tag(note.id)
            }
        }
    }
}

struct NotebookSourceHandoffSheet: View {
    private enum Source {
        case answer(ResearchNotebookHandoff, onSaved: (String) -> Void)
        case section(ReaderNotebookHandoff)
        case selection(ReaderNotebookSelectionHandoff)
    }

    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.dismiss) private var dismiss
    private let source: Source
    let owner: NativePrivateRequestIdentity?
    @State private var projectID: String
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var savedCardID: String?
    @State private var appendedBlockID: String?
    @State private var mutationID = UUID().uuidString.lowercased()
    @State private var destinations: [ProjectNotebookCardSummary] = []
    @State private var selectedNoteID = ""
    @State private var loadedProject: String?
    @State private var loadAttempt = 0
    @State private var readOnly = false
    private var preferenceKey: String { "research.destination.\(owner?.accountID ?? "").\(projectID)" }

    init(handoff: ResearchNotebookHandoff, owner: NativePrivateRequestIdentity?, onSaved: @escaping (String) -> Void) {
        source = .answer(handoff, onSaved: onSaved)
        self.owner = owner
        _projectID = State(initialValue: handoff.projectID)
    }

    init(section: ReaderNotebookHandoff, owner: NativePrivateRequestIdentity?) {
        source = .section(section)
        self.owner = owner
        _projectID = State(initialValue: section.projectID ?? "")
    }

    init(selection: ReaderNotebookSelectionHandoff) {
        source = .selection(selection)
        owner = selection.owner
        _projectID = State(initialValue: selection.projectID ?? "")
    }

    private var answer: ResearchNotebookHandoff? {
        if case let .answer(handoff, _) = source { return handoff }
        return nil
    }

    private var readerSelection: ReaderNotebookSelectionHandoff? {
        if case let .selection(handoff) = source { return handoff }
        return nil
    }

    @State private var offlineCapture = false
    private var addTitle: String { answer != nil ? "Add answer and source" : readerSelection == nil ? "Add section" : "Add to Note" }

    private var isCurrentOwner: Bool {
        owner != nil && owner == library.privateRequestIdentity &&
            (answer == nil || library.activeBackendProjectID == projectID)
    }
    private var projectName: String { library.folder(forBackendProjectID: projectID)?.name ?? "Project" }
    private var hasProject: Bool {
        library.folders.contains { $0.folderType == .project && library.backendProjectID(for: $0.id) == projectID }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let savedCardID {
                    ProjectNotebookView(
                        projectID: projectID, projectName: projectName, accentColor: .appChrome,
                        referenceCandidates: [], initialCardID: savedCardID
                    )
                    .environment(\.appendedNotebookBlockID, appendedBlockID)
                } else {
                    Form {
                        Section("Destination") {
                            if hasProject && (answer != nil || library.activeBackendProjectID == projectID) {
                                LabeledContent("Project", value: projectName)
                            } else if answer == nil {
                                Picker("Project", selection: $projectID) {
                                    Text("Choose a Project").tag("")
                                    ForEach(library.folders.filter { $0.folderType == .project }) { folder in
                                        if let id = library.backendProjectID(for: folder.id) {
                                            Text(folder.name).tag(id)
                                        }
                                    }
                                }
                                .disabled(isSaving)
                            }
                            if hasProject {
                                if loadedProject == projectID {
                                    NoteDestinationPicker(cards: destinations, selection: $selectedNoteID,
                                                          recentID: UserDefaults.standard.string(forKey: preferenceKey))
                                    .disabled(isSaving || readOnly)
                                    if readOnly { Text("This project’s notes are read-only.") }
                                    if offlineCapture { Text("Available offline. Changes will sync when you reconnect.").font(.footnote) }
                                } else if errorMessage != nil {
                                    Button("Retry loading notes") { loadAttempt += 1 }
                                } else {
                                    ProgressView("Loading notes")
                                }
                            }
                        }
                        if let answer {
                            Section("Answer and source") {
                                Text(answer.question)
                            }
                        } else if let readerSelection {
                            Section("Selected text") {
                                Text(readerSelection.passages.map(\.quote.exact).joined(separator: "\n"))
                                    .lineLimit(5)
                                    .accessibilityIdentifier("reader-note-selection-preview")
                            }
                        } else {
                            Section("Reader section") {
                                Text("The Note will include the whole section and a link to its code edition.")
                            }
                        }
                        if let errorMessage {
                            Section { Text(errorMessage).foregroundStyle(.secondary) }
                        }
                        Section {
                            Button {
                                Task { await addToNotebook() }
                            } label: {
                                HStack {
                                    Text(isSaving ? "Adding…" : addTitle)
                                    if isSaving { ProgressView() }
                                }
                            }
                            .disabled(!isCurrentOwner || !hasProject || isSaving || loadedProject != projectID || readOnly)
                            .accessibilityIdentifier("research-add-to-notebook-confirm")
                        }
                    }
                }
            }
            .navigationTitle(savedCardID == nil ? "Add to Note" : "Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if savedCardID == nil { Button("Cancel") { dismiss() }.disabled(isSaving) }
                    else { Button("Done") { dismiss() } }
                }
            }
            .interactiveDismissDisabled(isSaving)
            .task(id: "\(projectID):\(loadAttempt)") {
                let target = projectID
                loadedProject = nil
                offlineCapture = false
                selectedNoteID = ""
                errorMessage = nil
                guard hasProject, isCurrentOwner else { return }
                do {
                    let response = try await library.notebookCards(projectID: target)
                    guard !Task.isCancelled, isCurrentOwner, projectID == target else { return }
                    destinations = PermitextReleaseSurfaceVisibility.visibleNotebookCards(response.cards)
                    if let last = UserDefaults.standard.string(forKey: preferenceKey),
                       destinations.contains(where: { $0.id == last }) { selectedNoteID = last }
                    readOnly = response.access?.readOnly == true
                    if !readOnly { NotebookDocumentEditor.preload() }
                    loadedProject = target
                } catch {
                    guard !Task.isCancelled, isCurrentOwner, projectID == target, let owner else { return }
                    let cache = ProjectHubOfflineCache()
                    if let list = try? cache.load(NotebookCardListResponse.self, accountID: owner.accountID,
                        projectID: target, scope: "native-notebook-list")?.value,
                       NativeNotebookOfflineDraftPolicy.permitsDraftEditing(cachedAccess: list.access, after: error) {
                        destinations = PermitextReleaseSurfaceVisibility.visibleNotebookCards(list.cards).filter {
                            $0.archivedAt == nil && (try? cache.load(NotebookCard.self, accountID: owner.accountID,
                                projectID: target, scope: "native-notebook-card:\($0.id)")?.value.version) == $0.version
                        }
                        offlineCapture = true
                        readOnly = false
                        loadedProject = target
                    } else { errorMessage = error.localizedDescription }
                }
            }
            .onChange(of: selectedNoteID) { _, _ in
                errorMessage = nil
                mutationID = UUID().uuidString.lowercased()
            }
            .onChange(of: projectID) { _, _ in
                // A retry for the same payload retains its mutation identity.
                mutationID = UUID().uuidString.lowercased()
                errorMessage = nil
            }
            .onChange(of: library.privateSessionID) { _, _ in dismiss() }
            .onChange(of: library.activeBackendProjectID) { _, _ in
                if answer != nil && !isCurrentOwner { dismiss() }
            }
            .onChange(of: library.selectedTab) { _, tab in
                if savedCardID != nil && tab == .research { dismiss() }
            }
        }
    }

    private func addToNotebook() async {
        guard isCurrentOwner, hasProject, !isSaving else { return }
        isSaving = true
        defer { if isCurrentOwner { isSaving = false } }
        // The picker may have outlived the preloaded page. Start the editor
        // shell alongside the save so opening the saved note can reuse it.
        NotebookDocumentEditor.preload()
        do {
            let existing: NotebookCard?
            if selectedNoteID.isEmpty { existing = nil }
            else if offlineCapture, let owner {
                guard let saved = try ProjectHubOfflineCache().load(NotebookCard.self, accountID: owner.accountID,
                    projectID: projectID, scope: "native-notebook-card:\(selectedNoteID)")?.value,
                    saved.deletedAt == nil, saved.archivedAt == nil else { throw URLError(.fileDoesNotExist) }
                existing = saved
            } else { existing = try await library.notebookCard(projectID: projectID, cardID: selectedNoteID) }
            guard isCurrentOwner, !Task.isCancelled else { return }
            if let existing, let owner {
                let drafts = try ProjectHubOfflineCache().entries(NativeNotebookDraft.self, accountID: owner.accountID,
                    projectID: projectID, scopePrefix: "native-notebook-draft:")
                if drafts.contains(where: { $0.value.blocksAnswerAppend(to: existing) }) {
                    errorMessage = "This Note has unsynced edits. Open it to sync your changes before adding the answer."
                    return
                }
            }
            let capture = try await captureSource(cardID: existing?.id ?? "")
            guard isCurrentOwner, !Task.isCancelled else { return }
            if let existing {
                if documentAlreadyContains(existing, capture: capture) {
                    if let referenceID = capture.links.first?.id {
                        appendedBlockID = existing.document.document.first { block in
                            block.content?.contains { $0.props?.referenceID == referenceID } == true
                        }?.id
                    }
                    openSavedNote(existing.id)
                    return
                }
            }
            var document = existing?.document ?? NotebookDocument(document: [])
            document.document.append(contentsOf: capture.blocks)
            if offlineCapture, let owner {
                let draft = NativeNotebookDraft(cardID: existing?.id, version: existing?.version ?? 0,
                    title: existing?.title ?? ResearchNotebookHandoffPresentation.boundedText(capture.title, maximumUTF16Count: 160),
                    document: document, evidenceLinks: (existing?.evidenceLinks ?? []) + capture.links,
                    openQuestions: existing?.openQuestions, editedAt: Date(), clientMutationID: mutationID,
                    baseContent: existing.map { .savedCard($0) }, retryAfterReconnect: true)
                try library.queueNotebookCapture(draft, projectID: projectID, owner: owner)
                dismiss()
                return
            }
            let card = try await library.saveNotebookCard(
                projectID: projectID, cardID: existing?.id, expectedVersion: existing?.version ?? 0,
                title: existing?.title ?? ResearchNotebookHandoffPresentation.boundedText(capture.title, maximumUTF16Count: 160),
                document: document, evidenceLinks: (existing?.evidenceLinks ?? []) + capture.links,
                clientMutationID: mutationID, openQuestions: existing?.openQuestions
            )
            guard isCurrentOwner, !Task.isCancelled else { return }
            // The editor opens from disk first. Publish the acknowledged append before presenting it.
            if let owner {
                try? await ProjectHubOfflineCacheWorker.shared.storeNotebookIfNewer(
                    card, in: ProjectHubOfflineCache(), accountID: owner.accountID, projectID: projectID)
            }
            guard isCurrentOwner, !Task.isCancelled else { return }
            UserDefaults.standard.set(card.id, forKey: preferenceKey)
            if existing != nil { appendedBlockID = capture.blocks.first?.id }
            openSavedNote(card.id)
            errorMessage = nil
        } catch {
            guard isCurrentOwner, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func openSavedNote(_ cardID: String) {
        if case let .answer(_, onSaved) = source {
            onSaved(cardID)
            dismiss()
        } else {
            savedCardID = cardID
        }
    }

    private struct SourceCapture {
        let title: String
        let blocks: [NotebookBlock]
        let links: [NotebookEvidenceLink]
    }

    private func documentAlreadyContains(_ card: NotebookCard, capture: SourceCapture) -> Bool {
        if !capture.links.isEmpty {
            // One surviving link proves that this atomic append already landed.
            let evidenceIDs = Set(card.evidenceLinks.map(\.id))
            return capture.links.contains { evidenceIDs.contains($0.id) }
        }
        guard let first = capture.blocks.first else { return false }
        return card.document.document.contains { $0.id == first.id }
    }

    private func captureSource(cardID: String) async throws -> SourceCapture {
        switch source {
        case let .answer(handoff, _):
            var reference = NotebookBlock.reference(
                kind: "researchAnswer", id: handoff.id,
                label: ResearchNotebookHandoffPresentation.boundedText(handoff.question, maximumUTF16Count: 2_000),
                conversationID: handoff.conversationID
            )
            reference.id = "assistant-answer-\(mutationID)"
            let body = try NotebookAnswerFormat.blocks(from: handoff.answerText, headingID: reference.id)
            return SourceCapture(title: handoff.question, blocks: [reference] + body, links: [])
        case let .section(handoff):
            let reader = library.makeSearchReaderLibrary(sourceVersion: handoff.codeVersion)
            guard await reader.prepareCodeVersionForEvidence(handoff.codeVersion),
                  case let .loaded(detail) = await reader.loadSectionDetailResultAsync(sectionID: handoff.sectionID),
                  let category = reader.codeSections.first(where: { $0.id == detail.codeSectionID }) else {
                throw NotebookReferenceEvidencePreparer.Failure.unavailable
            }
            let edition = NativeReaderEditionLabel.label(for: handoff.codeVersion)
            let prefix = try NotebookReferenceEvidencePreparer.codePrefix(for: category.name)
            let title = detail.title.displayTitle(for: detail.sectionNumber)
            let label = "\(prefix) · \(edition) · § \(detail.sectionNumber) · \(title)"
            var link = try NotebookReferenceEvidencePreparer.makeLink(label: label, projectID: projectID, cardID: cardID,
                codeName: category.name, codeVersion: UserContentSyncCodeVersion.server(handoff.codeVersion),
                codeEdition: edition, sectionID: String(detail.id), sectionNumber: detail.sectionNumber,
                sectionTitle: title, officialText: detail.officialText, scope: "section", linkID: handoff.id)
            link.noteTextVersion = 1
            let body = detail.officialText.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return SourceCapture(title: title,
                blocks: [.reference(kind: "selectedPassage", id: link.id, label: label)] + body.map(NotebookBlock.paragraph),
                links: [link])
        case let .selection(handoff):
            let edition = NativeReaderEditionLabel.label(for: handoff.codeVersion)
            let prefix = try NotebookReferenceEvidencePreparer.codePrefix(for: handoff.codeName)
            let version = UserContentSyncCodeVersion.server(handoff.codeVersion)
            let links = try handoff.passages.map { passage in
                let section = passage.section
                let label = "\(prefix) · \(edition) · § \(section.sectionNumber) · \(section.displayTitle)"
                var link = try NotebookReferenceEvidencePreparer.makeLink(label: label, projectID: projectID, cardID: cardID,
                    codeName: handoff.codeName, codeVersion: version, codeEdition: edition,
                    sectionID: String(section.id), sectionNumber: section.sectionNumber, sectionTitle: section.displayTitle,
                    passage: passage.quote, linkID: passage.id, createdAt: handoff.createdAt)
                link.noteTextVersion = 1
                return link
            }
            guard let first = links.first else { throw NotebookReferenceEvidencePreparer.Failure.unavailable }
            let blocks = zip(handoff.passages, links).flatMap { passage, link in
                let blocks = [NotebookBlock.reference(kind: "selectedPassage", id: link.id, label: link.label)] +
                    passage.quote.exact.components(separatedBy: "\n").map(NotebookBlock.paragraph)
                return blocks.enumerated().map { index, block in
                    var stableBlock = block
                    stableBlock.id = "\(link.id):\(index)"
                    return stableBlock
                }
            }
            return SourceCapture(title: first.source.sectionTitle, blocks: blocks, links: links)
        }
    }
}

private struct NativeNotebookEditorRoute: Identifiable, Hashable {
    let id: String
    let cardID: String?
    let openingID: UUID?

    init(cardID: String? = nil, draftID: String? = nil, openingID: UUID? = nil) {
        self.id = draftID ?? cardID ?? "new:\(UUID().uuidString.lowercased())"
        self.cardID = cardID
        self.openingID = openingID
    }
}

struct ProjectNotebookView: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.scenePhase) private var scenePhase

    let projectID: String
    let projectName: String
    let accentColor: Color
    let referenceCandidates: [NativeNotebookReferenceCandidate]
    let initialCardID: String?
    let startNewNote: Bool
    let acceptsNoteHandoffs: Bool
    var cacheDirectoryURL: URL? = nil
    var onChanged: (() -> Void)? = nil

    init(
        projectID: String,
        projectName: String,
        accentColor: Color,
        referenceCandidates: [NativeNotebookReferenceCandidate],
        initialCardID: String? = nil,
        startNewNote: Bool = false,
        acceptsNoteHandoffs: Bool = false,
        cacheDirectoryURL: URL? = nil,
        onChanged: (() -> Void)? = nil
    ) {
        self.projectID = projectID
        self.projectName = projectName
        self.accentColor = accentColor
        self.referenceCandidates = referenceCandidates
        self.initialCardID = initialCardID
        self.startNewNote = startNewNote
        self.acceptsNoteHandoffs = acceptsNoteHandoffs
        self.cacheDirectoryURL = cacheDirectoryURL
        self.onChanged = onChanged
    }

    var body: some View {
        ProjectNotebookSessionView(
            projectID: projectID, projectName: projectName, accentColor: accentColor,
            referenceCandidates: referenceCandidates, initialCardID: initialCardID, startNewNote: startNewNote,
            acceptsNoteHandoffs: acceptsNoteHandoffs,
            onChanged: onChanged, owner: library.privateRequestIdentity, cacheDirectoryURL: cacheDirectoryURL
        ).id("\(library.privateSessionID):\(projectID)")
    }
}

func nativeNotebookCachedCardType(
    cache: ProjectHubOfflineCache, accountID: String, projectID: String, cardID: String
) -> String? {
    if let card = try? cache.load(NotebookCard.self, accountID: accountID, projectID: projectID,
                                  scope: "native-notebook-card:\(cardID)")?.value {
        return card.cardType
    }
    return (try? cache.load(NotebookCardListResponse.self, accountID: accountID, projectID: projectID,
                            scope: "native-notebook-list"))?.value.cards.first { $0.id == cardID }?.cardType
}

enum NativeNotebookOfflineDraftPolicy {
    static func permitsDraftEditing(cachedAccess: NotebookAccess?, after error: Error) -> Bool {
        guard let cachedAccess, !cachedAccess.readOnly,
              ["owner", "editor", "admin"].contains(cachedAccess.role.lowercased()) else { return false }
        return NativePrivateCachePolicy.permitsOfflineFallback(after: error)
    }
}

private struct ProjectNotebookSessionView: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.tabNavigationHorizontalInset) private var tabNavigationHorizontalInset
    @Environment(\.floatingNavigationClearance) private var floatingNavigationClearance

    let projectID: String
    let projectName: String
    let accentColor: Color
    let referenceCandidates: [NativeNotebookReferenceCandidate]
    let initialCardID: String?
    let startNewNote: Bool
    let acceptsNoteHandoffs: Bool
    var onChanged: (() -> Void)? = nil

    @State private var cards: [ProjectNotebookCardSummary] = []
    @State private var localDrafts: [(scope: String, value: NativeNotebookDraft)] = []
    @State private var access = NotebookAccess(role: "viewer", readOnly: true)
    @State private var hasResolvedAccess = false
    @State private var permitsLocalDraftEditing = false
    @State private var isLoading = true
    @State private var loadID: UUID?
    @State private var errorMessage: String?
    @State private var didLoseConnection = false
    @State private var editorRoute: NativeNotebookEditorRoute?
    @State private var isVisible = false
    @State private var shouldRefreshAfterBackground = false
    @State private var listGate = ActivitySyncGate()
    @State private var hasPresentedInitialCard = false
    @State private var isSelectingNotes = false
    @State private var selectedNoteIDs: Set<String> = []
    @State private var isMovingNotes = false
    @State private var showingMoveConfirmation = false
    @State private var moveError: String?
    @State private var pinnedNoteIDs: Set<String> = []
    @State private var noteToRename: NoteListRow?
    @State private var renameTitle = ""
    @State private var showingRename = false
    @State private var renamingNoteID: String?
    @State private var directEditorID = "new:\(UUID().uuidString.lowercased())"
    private let cache: ProjectHubOfflineCache
    private let owner: NativePrivateRequestIdentity?
    private var isCurrentOwner: Bool { owner != nil && owner == library.privateRequestIdentity }
    private var isListActive: Bool {
        isVisible && scenePhase == .active && editorRoute == nil && initialCardID == nil &&
            !startNewNote && (!acceptsNoteHandoffs || library.selectedTab == .notes)
    }
    private var listLoadKey: String {
        guard acceptsNoteHandoffs else { return "project" }
        guard library.selectedTab == .notes else { return "hidden" }
        return library.notebookCardOpening?.id.uuidString ?? "notes"
    }
    private var canRenameNote: Bool { isCurrentOwner && (!access.readOnly || permitsLocalDraftEditing) }
    private var canCreateNote: Bool { !access.readOnly || permitsLocalDraftEditing }
    private var selectableNoteIDs: Set<String> {
        guard access.role == "owner", !access.readOnly else { return [] }
        return Set(cards.map(\.id))
    }
    private var editorReferenceCandidates: [NativeNotebookReferenceCandidate] {
        referenceCandidates + cards.map { card in
            let title = card.title.isEmpty ? "Untitled Note" : card.title
            return NativeNotebookReferenceCandidate(kind: "notebookCard", referenceID: card.id,
                label: "Notebook: \(title)", detail: "Other Note")
        }
    }

    private struct NoteListRow: Identifiable {
        let id: String
        let cardID: String?
        let draftScope: String?
        let title: String
        let date: Date?
        var isPinned = false

        var displayTitle: String {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Untitled Note" : trimmed
        }
    }

    private var noteRows: [NoteListRow] {
        let cardIDs = Set(cards.map(\.id))
        let draftsByCardID = Dictionary(localDrafts.compactMap { entry in
            entry.value.cardID.map { ($0, entry) }
        }, uniquingKeysWith: { newest, _ in newest })
        let savedRows = cards.map { card in
            let draft = draftsByCardID[card.id]
            return NoteListRow(id: card.id, cardID: card.id, draftScope: draft?.scope,
                title: draft?.value.title ?? card.title,
                date: draft?.value.editedAt ?? ListTimestamp.date(from: card.updatedAt) ?? ListTimestamp.date(from: card.createdAt),
                isPinned: pinnedNoteIDs.contains(card.id))
        }
        let draftRows = localDrafts.filter { entry in
            entry.value.cardID.map { !cardIDs.contains($0) } ?? true
        }.map { entry in
            NoteListRow(id: entry.scope, cardID: entry.value.cardID, draftScope: entry.scope,
                title: entry.value.title, date: entry.value.editedAt)
        }
        return (savedRows + draftRows).sorted {
            if $0.isPinned != $1.isPinned { return $0.isPinned }
            if ($0.cardID == nil) != ($1.cardID == nil) { return $0.cardID != nil }
            let first = $0.date ?? .distantPast
            let second = $1.date ?? .distantPast
            return first == second ? $0.id < $1.id : first > second
        }
    }

    init(
        projectID: String,
        projectName: String,
        accentColor: Color,
        referenceCandidates: [NativeNotebookReferenceCandidate],
        initialCardID: String? = nil,
        startNewNote: Bool = false,
        acceptsNoteHandoffs: Bool = false,
        onChanged: (() -> Void)? = nil,
        owner: NativePrivateRequestIdentity?,
        cacheDirectoryURL: URL? = nil
    ) {
        self.owner = owner
        self.cache = ProjectHubOfflineCache(directoryURL: cacheDirectoryURL)
        self.projectID = projectID
        self.projectName = projectName
        self.accentColor = accentColor
        self.referenceCandidates = referenceCandidates
        self.initialCardID = initialCardID
        self.startNewNote = startNewNote
        self.acceptsNoteHandoffs = acceptsNoteHandoffs
        self.onChanged = onChanged
    }

    var body: some View {
        Group {
            if initialCardID != nil || startNewNote {
                if hasPresentedInitialCard && startNewNote && access.readOnly && !permitsLocalDraftEditing {
                    ContentUnavailableView("Read-only Notebook", systemImage: "lock",
                        description: Text("Your project role does not allow creating notes."))
                } else if hasPresentedInitialCard {
                    NotebookCardEditorView(
                        projectID: projectID, projectName: projectName,
                        routeID: directEditorID, cardID: initialCardID,
                        readOnly: access.readOnly && !permitsLocalDraftEditing, localDraftOnly: permitsLocalDraftEditing,
                        accentColor: accentColor,
                        referenceCandidates: editorReferenceCandidates, owner: owner,
                        onSaved: { onChanged?() }, cache: cache
                    )
                } else if let errorMessage {
                    ContentUnavailableView("Note unavailable", systemImage: "note.text",
                        description: Text(errorMessage))
                } else {
                    ProgressView().accessibilityLabel("Opening note")
                }
            } else {
                notebookList
            }
        }
        .task(id: downloadBatch, priority: .background) { await downloadNotes(downloadBatch) }
        .task(id: listLoadKey) {
            guard !acceptsNoteHandoffs || library.selectedTab == .notes else { return }
            let opening = acceptsNoteHandoffs ? library.notebookCardOpening : nil
            if opening == nil && editorRoute != nil { return }
            if let opening {
                guard isCurrentOwner, !Task.isCancelled, opening.projectID == projectID,
                      library.selectedTab == .notes else { return }
                // Saving already cached this document. Resolve its draft before routing.
                // On first launch we still need the project role to configure the editor.
                if hasResolvedAccess {
                    presentNotebookOpening(opening)
                    return
                }
            }
            await loadCards(openingList: opening == nil)
            guard !Task.isCancelled, isCurrentOwner else { return }
            if let opening { presentNotebookOpening(opening) }
            if !hasPresentedInitialCard, initialCardID != nil || startNewNote {
                if let initialCardID { directEditorID = noteRoute(for: initialCardID).id }
                hasPresentedInitialCard = true
                // Render the editor in this destination itself. Done returns
                // directly to the project that opened it, without a second list.
            }
        }
        .task(id: isListActive) {
            guard isListActive else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(max(30, ActivitySyncGate.interval - 60))) }
                catch { return }
                guard !Task.isCancelled, isListActive else { return }
                await refreshVisibleList()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { shouldRefreshAfterBackground = true }
            guard phase == .active, shouldRefreshAfterBackground else { return }
            shouldRefreshAfterBackground = false
            Task { await refreshVisibleList() }
        }
        .onAppear {
            isVisible = true
            if isCurrentOwner { NotebookDocumentEditor.preload() }
        }
        .onDisappear { isVisible = false }
        .onChange(of: editorRoute) { _, route in
            if route == nil {
                if isCurrentOwner { NotebookDocumentEditor.preload() }
                refreshLocalDrafts()
                Task { await refreshVisibleList() }
            }
        }
        .onChange(of: library.notebookReconnectRevision) {
            guard isVisible, editorRoute == nil, initialCardID == nil, !startNewNote else { return }
            Task { await loadCards() }
            onChanged?()
        }
        .navigationDestination(isPresented: Binding(
            get: { editorRoute != nil },
            set: { if !$0 { editorRoute = nil } }
        )) {
            if let route = editorRoute {
                NotebookCardEditorView(
                    projectID: projectID,
                    projectName: projectName,
                    routeID: route.id,
                    cardID: route.cardID,
                    readOnly: access.readOnly && !permitsLocalDraftEditing,
                    localDraftOnly: permitsLocalDraftEditing,
                    accentColor: accentColor,
                    referenceCandidates: editorReferenceCandidates,
                    owner: owner,
                    onSaved: {
                        guard isCurrentOwner else { return }
                        Task { await loadCards() }
                        onChanged?()
                    },
                    cache: cache
                )
                .id(route)
                // The list's task is suspended under a pushed editor. Replace its
                // contents in place when another tab hands us a different Note.
                .onChange(of: listLoadKey, initial: true) {
                    guard acceptsNoteHandoffs, let opening = library.notebookCardOpening else { return }
                    presentNotebookOpening(opening)
                }
                .environmentObject(library)
                .background { DetailNavigationOpening() }
            }
        }
    }

    private func presentNotebookOpening(_ opening: CodeLibraryViewModel.NotebookCardOpening) {
        guard isCurrentOwner, opening.projectID == projectID, library.selectedTab == .notes,
              library.notebookCardOpening == opening else { return }
        refreshLocalDrafts()
        editorRoute = noteRoute(for: opening.cardID, openingID: opening.id)
        library.completeNotebookCardOpening(opening)
    }

    private func openEditor(_ route: NativeNotebookEditorRoute) {
        DetailOpeningMotion.open { editorRoute = route }
    }

    private var notebookList: some View {
        let rows = noteRows
        let isEmpty = rows.isEmpty
        let dates = HistoryListDates()
        let groups = rows.map { $0.isPinned ? "Pinned" : $0.cardID == nil ? "Drafts" : dates.label(for: $0.date) }
        let rowInset = CodeScreenMetrics.bottomControlHorizontalPadding - tabNavigationHorizontalInset
        return List {
            if didLoseConnection {
                offlineRetry
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else if !isEmpty, let errorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    Text(errorMessage).font(.footnote).foregroundStyle(.secondary)
                    Button("Retry") { Task { await loadCards() } }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index == 0 || groups[index] != groups[index - 1] {
                    HistoryListGroupLabel(title: groups[index], first: index == 0, horizontalInset: rowInset)
                }
                HistoryListRow(title: row.displayTitle, horizontalInset: rowInset,
                    isSelected: isSelectingNotes ? selectedNoteIDs.contains(row.id) : nil,
                    identifier: "note-list-row-\(row.id)") {
                    if isSelectingNotes {
                        if !selectedNoteIDs.insert(row.id).inserted { selectedNoteIDs.remove(row.id) }
                    } else {
                        openEditor(NativeNotebookEditorRoute(cardID: row.cardID, draftID: row.draftScope.map(draftRouteID)))
                    }
                } options: {
                    if !isSelectingNotes {
                        noteOptions(for: row)
                    }
                }
                .disabled(renamingNoteID == row.id || (isSelectingNotes && !selectableNoteIDs.contains(row.id)))
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden, axes: .vertical)
        .codeNavigationTopScrollEdge()
        .codeTransparentBottomScrollEdge()
        .contentMargins(.top, CodeScreenMetrics.contentSpacingBelowTitle, for: .scrollContent)
        .contentMargins(.bottom, floatingNavigationClearance, for: .scrollContent)
        .accessibilityIdentifier("note-list")
        .refreshable { await loadCards() }
        .overlay {
            if isEmpty {
                Group {
                    if isLoading {
                        ProgressView("Loading Notebook…")
                    } else if !didLoseConnection, let errorMessage {
                        NativeNotebookLoadFailureView(message: errorMessage) {
                            Task { await loadCards() }
                        }
                    } else if !didLoseConnection && hasResolvedAccess {
                        if canCreateNote {
                            EmptyWorkspaceAction(title: "No notes yet", actionTitle: "Create a note", action: openNewNote)
                        } else {
                            Text("No notes yet").foregroundStyle(.secondary)
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarBackButtonHidden(isSelectingNotes)
        .disabled(isMovingNotes)
        .toolbar {
            if !isSelectingNotes {
                CodeMainScreenToolbarTitle(title: "Notes", alignment: .center)
            }
            if isSelectingNotes {
                ListSelectionToolbar(
                    selectedCount: selectedNoteIDs.intersection(selectableNoteIDs).count,
                    availableCount: selectableNoteIDs.count,
                    isBusy: isMovingNotes,
                    cancel: finishSelectingNotes,
                    selectAll: { selectedNoteIDs = selectableNoteIDs },
                    deselectAll: { selectedNoteIDs = [] }
                ) {
                    Button(role: .destructive) {
                        showingMoveConfirmation = true
                    } label: {
                        ToolbarActionIcon(systemImage: "trash")
                    }
                    .accessibilityLabel("Move selected notes to Trash")
                    .disabled(isLoading)
                }
            } else if #available(iOS 26.0, *) {
                if !selectableNoteIDs.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Select notes", systemImage: "checklist", action: beginSelectingNotes)
                            .labelStyle(.iconOnly)
                            .tint(Color.appChrome)
                            .accessibilityLabel("Select notes")
                            .disabled(isLoading)
                    }
                }
                // Keep the glass in place during the push while authorization is pending.
                if canCreateNote || (isCurrentOwner && !hasResolvedAccess) {
                    ProjectPrimaryToolbarItem(title: "New Note", systemImage: "plus",
                                              isPlaceholder: !canCreateNote, action: openNewNote)
                }
            } else if !selectableNoteIDs.isEmpty || canCreateNote {
                IconToolbarGroup {
                    if !selectableNoteIDs.isEmpty {
                        ListSelectButton(title: "Select notes", action: beginSelectingNotes)
                            .disabled(isLoading)
                    }
                    if canCreateNote {
                        Button(action: openNewNote) {
                            ToolbarActionIcon(systemImage: "plus")
                        }
                        .accessibilityLabel("New Note")
                    }
                }
            }
        }
        .onChange(of: selectableNoteIDs) { _, ids in
            selectedNoteIDs.formIntersection(ids)
        }
        .alert("Rename Note", isPresented: $showingRename) {
            TextField("Note title", text: $renameTitle)
            Button("Cancel", role: .cancel) { noteToRename = nil }
            Button("Save") {
                guard let row = noteToRename else { return }
                let title = renameTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                noteToRename = nil
                Task { await renameNote(row, title: title) }
            }
            .disabled(renameTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || renameTitle.utf16.count > 300)
        }
        .alert(selectedNoteIDs.count == 1 ? "Move this note to Trash?" : "Move \(selectedNoteIDs.count) notes to Trash?",
               isPresented: $showingMoveConfirmation) {
            Button("Move to Trash", role: .destructive) { Task { await deleteSelectedNotes() } }
                .disabled(selectedNoteIDs.isEmpty)
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(noteDeletionMessage)
        }
        .alert("Could not move all selected notes to Trash", isPresented: Binding(get: { moveError != nil }, set: { if !$0 { moveError = nil } })) {
            Button("OK", role: .cancel) { moveError = nil }
        } message: {
            Text(moveError ?? "")
        }
        .tint(accentColor)
    }

    private var offlineRetry: some View {
        NoInternetRetry { Task { await loadCards() } }
            .accessibilityIdentifier("native-notebook-retry")
            .disabled(isLoading)
    }

    private func openNewNote() {
        guard canCreateNote else { return }
        LocalPerformanceRecorder.record(.newNoteOpenRequested)
        openEditor(NativeNotebookEditorRoute())
    }

    private func beginSelectingNotes() {
        ListSelectionMotion.run(reduceMotion: reduceMotion) { isSelectingNotes = true }
    }

    private func finishSelectingNotes() {
        guard isSelectingNotes else { return }
        ListSelectionMotion.run(reduceMotion: reduceMotion) {
            isSelectingNotes = false
            selectedNoteIDs = []
        }
    }

    private func removeDeletedNotes(_ ids: Set<String>) {
        guard !ids.isEmpty, isCurrentOwner, let owner else { return }
        // Discard any list response started before the deletion was confirmed.
        loadID = nil
        let drafts = try? cache.entries(NativeNotebookDraft.self, accountID: owner.accountID,
            projectID: projectID, scopePrefix: "native-notebook-draft:")
        for entry in drafts ?? [] where entry.value.cardID.map(ids.contains) == true {
            try? cache.remove(accountID: owner.accountID, projectID: projectID, scope: entry.scope)
        }
        let disclosure = NativeNotebookDisclosureState(cache: cache, accountID: owner.accountID, projectID: projectID)
        for id in ids {
            try? cache.remove(accountID: owner.accountID, projectID: projectID, scope: "native-notebook-card:\(id)")
            try? disclosure.store([], for: id)
        }
        if !pinnedNoteIDs.isDisjoint(with: ids) {
            pinnedNoteIDs.subtract(ids)
            try? cache.store(pinnedNoteIDs, accountID: owner.accountID, projectID: projectID, scope: Self.pinsScope)
        }
        ListSelectionMotion.run(reduceMotion: reduceMotion) {
            isLoading = false
            cards.removeAll { ids.contains($0.id) }
            localDrafts.removeAll { entry in
                entry.value.cardID.map(ids.contains) == true
            }
            selectedNoteIDs.subtract(ids)
        }
        if let cached = try? cache.load(NotebookCardListResponse.self, accountID: owner.accountID,
            projectID: projectID, scope: "native-notebook-list")?.value {
            let remaining = cached.cards.filter { !ids.contains($0.id) }
            try? cache.store(NotebookCardListResponse(schemaVersion: cached.schemaVersion,
                projectID: cached.projectID, cards: remaining, access: cached.access),
                accountID: owner.accountID, projectID: projectID, scope: "native-notebook-list")
        }
        onChanged?()
    }

    @MainActor
    private func deleteSelectedNotes() async {
        guard isCurrentOwner, !isMovingNotes, !isLoading else { return }
        let targets = cards.filter { selectedNoteIDs.contains($0.id) && selectableNoteIDs.contains($0.id) }
        guard !targets.isEmpty, let owner else { return }
        isMovingNotes = true
        defer { isMovingNotes = false }
        var movedIDs: Set<String> = []
        do {
            let ids = Set(targets.map(\.id))
            guard try notebookTrashIsSafe(cache: cache, accountID: owner.accountID, projectID: projectID, ids: ids) else {
                moveError = noteTrashBlockedMessage
                return
            }
            for card in targets {
                guard isCurrentOwner else { return }
                try await library.deleteNotebookCard(projectID: projectID, cardID: card.id,
                    expectedVersion: card.version, recoverable: true)
                guard isCurrentOwner else { return }
                movedIDs.insert(card.id)
            }
            removeDeletedNotes(movedIDs)
            finishSelectingNotes()
        } catch {
            guard isCurrentOwner else { return }
            removeDeletedNotes(movedIDs)
            let detail = nativeNotebookRequestErrorMessage(error)
            moveError = movedIDs.isEmpty ? detail : "\(movedIDs.count) moved to Trash. \(detail)"
            await loadCards()
            if selectableNoteIDs.isEmpty { finishSelectingNotes() }
        }
    }

    private func draftRouteID(_ scope: String) -> String {
        String(scope.dropFirst("native-notebook-draft:".count))
    }

    private func noteRoute(for cardID: String, openingID: UUID? = nil) -> NativeNotebookEditorRoute {
        let localDraft = localDrafts.first { $0.value.cardID == cardID }
        return NativeNotebookEditorRoute(cardID: cardID, draftID: localDraft.map { draftRouteID($0.scope) }, openingID: openingID)
    }

    private func refreshLocalDrafts(serverCards: [ProjectNotebookCardSummary]? = nil) {
        guard isCurrentOwner, let owner else {
            localDrafts = []
            return
        }
        let storedDrafts = (try? cache.entries(NativeNotebookDraft.self, accountID: owner.accountID, projectID: projectID, scopePrefix: "native-notebook-draft:"))?.filter {
            $0.value.hasUnsynchronizedChanges
        }.sorted { ($0.value.editedAt ?? .distantPast) > ($1.value.editedAt ?? .distantPast) } ?? []
        let previouslyVisibleDrafts = Set(localDrafts.map(\.scope))
        localDrafts = storedDrafts.filter { entry in
            guard let cardID = entry.value.cardID else { return true }
            if let serverCards {
                guard let card = serverCards.first(where: { $0.id == cardID })
                else { return previouslyVisibleDrafts.contains(entry.scope) }
                return PermitextReleaseSurfaceVisibility.notebookCardIsVisible(card.cardType)
            }
            guard let type = nativeNotebookCachedCardType(cache: cache, accountID: owner.accountID, projectID: projectID, cardID: cardID)
            else { return PermitextReleaseSurfaceVisibility.coordination }
            return PermitextReleaseSurfaceVisibility.notebookCardIsVisible(type)
        }
    }

    // Refresh full documents separately from the list so opening a Note never
    // waits for the other documents. Drafts have their own storage and revision.
    @State private var downloadBatch: [ProjectNotebookCardSummary] = []

    private func downloadImages(_ blocks: [NotebookBlock]) async {
        let prefix = "permitext-notebook-asset:"
        for block in blocks {
            guard isCurrentOwner, !Task.isCancelled, library.isNetworkAvailable else { return }
            if let url = block.props.url, url.hasPrefix(prefix) {
                _ = try? await library.notebookAsset(projectID: projectID, assetID: String(url.dropFirst(prefix.count)))
            }
            if !block.children.isEmpty { await downloadImages(block.children) }
        }
    }

    private func downloadNotes(_ batch: [ProjectNotebookCardSummary]) async {
        guard let owner, isCurrentOwner else { return }
        let worker = ProjectHubOfflineCacheWorker.shared
        for summary in batch where summary.archivedAt == nil {
            guard !Task.isCancelled, isCurrentOwner, library.isNetworkAvailable else { return }
            let scope = "native-notebook-card:\(summary.id)"
            let cached = try? await worker.load(NotebookCard.self, from: cache, accountID: owner.accountID,
                                               projectID: projectID, scope: scope)?.value
            if let cached, cached.version >= summary.version {
                await downloadImages(cached.document.document)
                continue
            }
            do {
                let card = try await library.notebookCard(projectID: projectID, cardID: summary.id)
                guard !Task.isCancelled, isCurrentOwner, card.id == summary.id, card.version >= summary.version,
                      card.deletedAt == nil, card.archivedAt == nil,
                      PermitextReleaseSurfaceVisibility.notebookCardIsVisible(card.cardType) else { continue }
                try await worker.storeNotebookIfNewer(card, in: cache, accountID: owner.accountID, projectID: projectID)
                await downloadImages(card.document.document)
            } catch {
                guard isCurrentOwner, !Task.isCancelled else { return }
                if NativePrivateCachePolicy.requiresInvalidation(after: error) {
                    try? cache.remove(accountID: owner.accountID, projectID: projectID, scope: scope)
                }
                if NativePrivateCachePolicy.isConnectionFailure(after: error) { return }
            }
        }
    }

    private func refreshVisibleList() async {
        guard isCurrentOwner, isListActive, !isLoading, !isSelectingNotes, !showingRename, !isMovingNotes,
              library.isNetworkAvailable, listGate.begin(returning: true) else { return }
        await loadCards()
        listGate.finish(success: errorMessage == nil)
    }

    private func loadCards(openingList: Bool = false) async {
        guard isCurrentOwner, let owner else {
            cards = []
            localDrafts = []
            access = NotebookAccess(role: "viewer", readOnly: true)
            hasResolvedAccess = true
            errorMessage = "Sign in to load this Notebook."
            didLoseConnection = false
            isLoading = false
            return
        }
        refreshLocalDrafts()
        pinnedNoteIDs = (try? cache.load(Set<String>.self, accountID: owner.accountID,
            projectID: projectID, scope: Self.pinsScope)?.value) ?? []
        let previousList = (try? cache.load(NotebookCardListResponse.self, accountID: owner.accountID,
            projectID: projectID, scope: "native-notebook-list"))?.value
        let cachedAccess = previousList?.access
        let requestID = UUID()
        loadID = requestID
        if openingList, acceptsNoteHandoffs, library.isNetworkAvailable, !isSelectingNotes {
            // Returning from another tab can reuse this view with old titles.
            // Keep drafts, but wait for the current list before showing synced rows.
            cards = []
        }
        if cards.isEmpty, !library.isNetworkAvailable, let previousList {
            cards = PermitextReleaseSurfaceVisibility.visibleNotebookCards(previousList.cards)
            // Cached access is descriptive; an online response authorizes edits.
            access = NotebookAccess(role: "viewer", readOnly: true)
        }
        isLoading = true
        defer {
            if isCurrentOwner && loadID == requestID {
                if !Task.isCancelled { hasResolvedAccess = true }
                isLoading = false
            }
        }
        do {
            let response = try await library.notebookCards(projectID: projectID)
            guard isCurrentOwner, loadID == requestID, !Task.isCancelled else { return }
            cards = PermitextReleaseSurfaceVisibility.visibleNotebookCards(response.cards).sorted { $0.updatedAt > $1.updatedAt }
            refreshLocalDrafts(serverCards: response.cards)
            access = response.access ?? NotebookAccess(role: "editor", readOnly: false)
            permitsLocalDraftEditing = false
            errorMessage = nil
            didLoseConnection = false
            try? cache.store(response, accountID: owner.accountID, projectID: projectID, scope: "native-notebook-list")
            let ids = Set(cards.map(\.id))
            for old in previousList?.cards ?? [] where !ids.contains(old.id) {
                try? cache.remove(accountID: owner.accountID, projectID: projectID, scope: "native-notebook-card:\(old.id)")
            }
            downloadBatch = cards
        } catch {
            downloadBatch = []
            guard isCurrentOwner, loadID == requestID, !Task.isCancelled else { return }
            permitsLocalDraftEditing = access.readOnly && NativeNotebookOfflineDraftPolicy.permitsDraftEditing(cachedAccess: cachedAccess, after: error)
            if NativePrivateCachePolicy.permitsOfflineFallback(after: error) {
                if cards.isEmpty, let previousList {
                    cards = PermitextReleaseSurfaceVisibility.visibleNotebookCards(previousList.cards)
                }
            } else {
                cards = []
                access = NotebookAccess(role: "viewer", readOnly: true)
            }
            if NativePrivateCachePolicy.requiresInvalidation(after: error) {
                try? cache.removeProject(accountID: owner.accountID, projectID: projectID)
                localDrafts = []
                editorRoute = nil
            }
            errorMessage = nativeNotebookRequestErrorMessage(error)
            didLoseConnection = NativePrivateCachePolicy.isConnectionFailure(after: error)
        }
    }

    private static let pinsScope = "native-notebook-pins"

    private func noteOptions(for row: NoteListRow) -> some View {
        Menu {
            Button("Rename", systemImage: "pencil") {
                noteToRename = row
                renameTitle = row.title
                showingRename = true
            }
            .disabled(!canRenameNote || (access.readOnly && row.draftScope == nil))
            Button(row.isPinned ? "Unpin on this iPhone" : "Pin on this iPhone", systemImage: row.isPinned ? "pin.slash" : "pin") {
                if let cardID = row.cardID { togglePin(cardID) }
            }
            .disabled(row.cardID == nil)
        } label: {
            HistoryListOptionsIcon()
        }
        .tint(.secondary)
        .accessibilityLabel("Options for \(row.displayTitle)")
        .accessibilityIdentifier("note-list-options-\(row.id)")
    }

    private func togglePin(_ cardID: String) {
        guard isCurrentOwner, let owner else { return }
        var pins = pinnedNoteIDs
        if !pins.insert(cardID).inserted { pins.remove(cardID) }
        do {
            try cache.store(pins, accountID: owner.accountID, projectID: projectID, scope: Self.pinsScope)
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { pinnedNoteIDs = pins }
        } catch {
            errorMessage = nativeNotebookRequestErrorMessage(error)
        }
    }

    private func renameDraft(for row: NoteListRow, title: String, accountID: String) throws -> Bool {
        let entries = try cache.entries(NativeNotebookDraft.self, accountID: accountID,
            projectID: projectID, scopePrefix: "native-notebook-draft:")
        guard let entry = entries.first(where: { entry in
            entry.value.hasUnsynchronizedChanges &&
                (entry.scope == row.draftScope || (row.cardID != nil && entry.value.cardID == row.cardID))
        }) else { return false }
        var draft = entry.value
        draft.title = title
        try cache.store(draft, accountID: accountID, projectID: projectID, scope: entry.scope)
        refreshLocalDrafts()
        return true
    }

    private func renameNote(_ row: NoteListRow, title: String) async {
        guard canRenameNote, let owner, renamingNoteID == nil,
              !title.isEmpty, title.utf16.count <= 300, title != row.title else { return }
        renamingNoteID = row.id
        defer { renamingNoteID = nil }
        do {
            if try renameDraft(for: row, title: title, accountID: owner.accountID) { return }
            guard let cardID = row.cardID, !access.readOnly else { return }
            let current = try await library.notebookCard(projectID: projectID, cardID: cardID)
            guard isCurrentOwner, !Task.isCancelled, current.archivedAt == nil, current.deletedAt == nil else { return }
            if try renameDraft(for: row, title: title, accountID: owner.accountID) { return }
            let saved = try await library.saveNotebookCard(projectID: projectID, cardID: current.id,
                expectedVersion: current.version, title: title, document: current.document, evidenceLinks: current.evidenceLinks,
                clientMutationID: UUID().uuidString, cardType: current.cardType)
            guard isCurrentOwner, !Task.isCancelled else { return }
            try? cache.store(saved, accountID: owner.accountID, projectID: projectID, scope: "native-notebook-card:\(saved.id)")
            if let index = cards.firstIndex(where: { $0.id == saved.id }) {
                cards[index] = ProjectNotebookCardSummary(id: saved.id, version: saved.version, cardType: saved.cardType,
                    title: saved.title, plainText: saved.plainText, referenceCount: cards[index].referenceCount,
                    createdAt: saved.createdAt, updatedAt: saved.updatedAt, openQuestions: saved.openQuestions,
                    archivedAt: saved.archivedAt)
            }
            await loadCards()
            if isCurrentOwner { onChanged?() }
        } catch {
            if isCurrentOwner { errorMessage = nativeNotebookRequestErrorMessage(error) }
        }
    }
}

private let noteTrashBlockedMessage = "Sync your edits or resolve conflicts before moving these notes to Trash."

private func notebookTrashIsSafe(cache: ProjectHubOfflineCache, accountID: String, projectID: String, ids: Set<String>) throws -> Bool {
    let drafts = try cache.entries(NativeNotebookDraft.self, accountID: accountID,
                                   projectID: projectID, scopePrefix: "native-notebook-draft:")
    return !drafts.contains { entry in
        entry.value.cardID.map(ids.contains) == true && entry.value.hasUnsynchronizedChanges
    }
}

private let noteDeletionMessage = "Restore from Trash in Settings within 30 days."

struct NativeNotebookDisclosureState {
    let cache: ProjectHubOfflineCache
    let accountID: String
    let projectID: String

    func load(for noteID: String) -> Set<String> {
        (try? cache.load(Set<String>.self, accountID: accountID, projectID: projectID, scope: scope(noteID))?.value) ?? []
    }

    func store(_ ids: Set<String>, for noteID: String) throws {
        if ids.isEmpty {
            try cache.remove(accountID: accountID, projectID: projectID, scope: scope(noteID))
        } else {
            try cache.store(ids, accountID: accountID, projectID: projectID, scope: scope(noteID))
        }
    }

    func move(from draftID: String, to noteID: String) {
        guard draftID != noteID else { return }
        let collapsedIDs = load(for: draftID)
        guard !collapsedIDs.isEmpty else { return }
        do {
            try store(collapsedIDs, for: noteID)
            try store([], for: draftID)
        } catch {
            // Treat disclosure as a local display preference. A cache
            // write failure must not undo or interrupt the Note save.
        }
    }

    private func scope(_ noteID: String) -> String { "native-notebook-collapsed-references:\(noteID)" }
}

private func nativeNotebookRequestErrorMessage(_ error: Error) -> String {
    if let status = (error as? PermitextBackendHTTPError)?.statusCode, status == 404 || status == 403 {
        return "This Note is unavailable. It may have been removed or your access may have changed. Check that the Note still exists and you have access to its project."
    }
    if let error = error as? URLError {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return "Unable to connect. Check your internet connection, then try again."
        case .fileDoesNotExist:
            return "This Note is unavailable. It may have been removed or your access may have changed. Check that the Note still exists and you have access to its project."
        case .timedOut:
            return "The Notebook request timed out. Try again."
        default:
            return "The Notebook request could not be completed. Try again."
        }
    }
    if error is CancellationError { return "The request was interrupted. Your draft is still available to retry." }
    return error.localizedDescription
}

struct NativeNotebookLoadFailureView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Notebook unavailable", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
        } description: {
            Text(message)
        } actions: {
            Button("Retry", action: retry)
                .accessibilityIdentifier("native-notebook-retry")
        }
    }
}

/// The explicit overwrite review includes nested text, images and evidence.
private struct NativeNotebookConflictPreview: View {
    let projectID: String
    let document: NotebookDocument
    let evidenceLinks: [NotebookEvidenceLink]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(flattened(document.document), id: \.block.id) { entry in
                VStack(alignment: .leading, spacing: 6) {
                    if entry.block.type == "image" {
                        NotebookAssetImage(projectID: projectID, url: entry.block.props.url ?? "")
                        Text(entry.block.props.name ?? "Image").font(.caption)
                        if let caption = entry.block.props.caption, !caption.isEmpty { Text(caption) }
                    } else {
                        Text(inlineText(entry.block.content ?? []))
                            .font(entry.block.type == "heading" ? .headline : .body)
                    }
                }
                .padding(.leading, CGFloat(entry.depth) * 12)
            }
            ForEach(evidenceLinks) { link in
                Label(link.label, systemImage: "text.quote").font(.footnote)
                Text("\(link.source.codePrefix) \(link.source.sectionNumber) · \(link.source.codeEdition)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func flattened(_ blocks: [NotebookBlock], depth: Int = 0) -> [(block: NotebookBlock, depth: Int)] {
        blocks.flatMap { [($0, depth)] + flattened($0.children, depth: depth + 1) }
    }

    private func inlineText(_ values: [NotebookInlineContent]) -> AttributedString {
        values.reduce(into: AttributedString()) { result, value in
            var text = AttributedString(value.text ?? value.props?.label ?? "")
            if value.styles?.bold == true { text.inlinePresentationIntent = .stronglyEmphasized }
            if value.styles?.italic == true { text.inlinePresentationIntent = (text.inlinePresentationIntent ?? []).union(.emphasized) }
            if value.styles?.strike == true { text.strikethroughStyle = .single }
            result.append(text)
            if let children = value.content { result.append(inlineText(children)) }
            if let href = value.href { result.append(AttributedString(" (\(href))")) }
        }
    }
}

struct NativeNotebookDraft: Codable, Hashable, Sendable {
    var cardID: String?
    var version: Int
    var title: String
    var document: NotebookDocument
    var evidenceLinks: [NotebookEvidenceLink]
    var openQuestions: [NotebookQuestion]? = nil
    var editedAt: Date? = nil
    var clientMutationID: String? = nil
    var pendingSave: NativeNotebookSaveAttempt? = nil
    var baseContent: NativeNotebookEditableContent? = nil
    var retryAfterReconnect: Bool? = nil

    // Compare with the fresh card as well as the draft base. Never discard
    // an in-flight receipt, even if the current text matches the server.
    func blocksAnswerAppend(to card: NotebookCard) -> Bool {
        guard cardID == card.id, hasUnsynchronizedChanges else { return false }
        return pendingSave != nil || editableContent != .savedCard(card)
    }

    var hasUnsynchronizedChanges: Bool {
        pendingSave != nil || baseContent != NativeNotebookEditableContent(title: title, document: document, evidenceLinks: evidenceLinks, openQuestions: openQuestions)
    }

    var editableContent: NativeNotebookEditableContent {
        let hasQuestions = !(openQuestions ?? []).isEmpty ||
            !(baseContent?.openQuestions ?? []).isEmpty || !(pendingSave?.content.openQuestions ?? []).isEmpty
        return NativeNotebookEditableContent(title: title, document: document, evidenceLinks: evidenceLinks,
                                             openQuestions: hasQuestions ? (openQuestions ?? []) : nil)
    }
}

/// Persist the exact request until its acknowledgement arrives. A later edit must
/// not turn an uncertain create into a second create with a different key/body.
struct NativeNotebookSaveAttempt: Codable, Hashable, Sendable {
    let clientMutationID: String
    let cardID: String?
    let expectedVersion: Int
    let content: NativeNotebookEditableContent
    // Missing on older receipts: replay their original question field unchanged.
    var preservesServerQuestions: Bool? = nil
    var editedAtMS: Int64? = nil
}

struct NativeNotebookEditableContent: Codable, Hashable, Sendable {
    var title: String
    var document: NotebookDocument
    var evidenceLinks: [NotebookEvidenceLink]
    var openQuestions: [NotebookQuestion]? = nil

    static func savedCard(_ card: NotebookCard) -> Self {
        Self(title: card.title, document: card.document, evidenceLinks: card.evidenceLinks,
             openQuestions: card.openQuestions?.isEmpty == false ? card.openQuestions : nil)
    }
}

/// Decide from the live draft after a refresh completes, never a snapshot made
/// before awaiting the server. A pending mutation must keep its original receipt.
enum NativeNotebookRefreshDecision: Equatable {
    case applyServer, preservePending, reviewConflict, preserveDraft

    static func resolve(draft: NativeNotebookDraft?, serverVersion: Int,
                        serverContent: NativeNotebookEditableContent) -> Self {
        guard let draft, draft.hasUnsynchronizedChanges else { return .applyServer }
        if draft.pendingSave != nil { return .preservePending }
        let current = NativeNotebookEditableContent(title: draft.title, document: draft.document,
                                                    evidenceLinks: draft.evidenceLinks,
                                                    openQuestions: draft.openQuestions?.isEmpty == false ? draft.openQuestions : nil)
        if current == serverContent { return .applyServer }
        return draft.version == serverVersion ? .preserveDraft : .reviewConflict
    }
}

enum NativeNotebookSaveRetryPolicy {
    static func isTransient(_ error: Error) -> Bool {
        if let status = (error as? PermitextBackendHTTPError)?.statusCode, [408, 425, 429].contains(status) { return true }
        return NativePrivateCachePolicy.permitsOfflineFallback(after: error)
    }
}

/// SwiftUI can deliver title/document onChange after a cached or server apply.
/// Track that programmatic baseline separately from the last synced revision.
struct NativeNotebookEditObservation {
    private(set) var content: NativeNotebookEditableContent?

    mutating func reset(to content: NativeNotebookEditableContent) {
        self.content = content
    }

    mutating func consumeChange(to content: NativeNotebookEditableContent) -> Bool {
        guard self.content != content else { return false }
        self.content = content
        return true
    }
}

private struct NotebookLinkEditor: Identifiable {
    let id: String
}

private enum NotebookReferencePicker: String, Identifiable {
    case sources, notes
    var id: Self { self }
}

private extension EnvironmentValues {
    @Entry var appendedNotebookBlockID: String? = nil
}

private struct NotebookCardEditorView: View {
    @Environment(\.appendedNotebookBlockID) private var appendedBlockID
    @State private var didRevealAppend = false
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var documentEditor = NotebookDocumentEditorController()
    @State private var editorRecovery = NotebookEditorRecovery()
    @FocusState private var isTitleFocused: Bool
    @State private var editorHeight: CGFloat = 360
    @State private var showingPhotoPicker = false
    @State private var referenceRoute: NativeNotebookReferenceRoute?
    @State private var isLeaving = false
    @State private var versionGate = ActivitySyncGate()
    @State private var checkingRemoteVersion = false
    @State private var isEditorVisible = false
    @State private var isKeyboardPresented = false
    @State private var restoreCaretOnReturn = false
    @State private var openingReferenceRequest: UUID?

    let projectID: String
    let projectName: String
    let routeID: String
    let cardID: String?
    let readOnly: Bool
    var localDraftOnly: Bool = false
    let accentColor: Color
    let referenceCandidates: [NativeNotebookReferenceCandidate]
    let owner: NativePrivateRequestIdentity?
    private var isCurrentOwner: Bool { owner != nil && owner == library.privateRequestIdentity }
    let onSaved: () -> Void

    @State private var hasDeniedWriteAccess = false
    private var editingReadOnly: Bool { readOnly || hasDeniedWriteAccess }
    @State private var freshWriteRole: String?
    private var canPerformNetworkWrites: Bool { !editingReadOnly && (!localDraftOnly || freshWriteRole != nil) }

    @State private var currentCardID: String?
    @State private var version = 0
    @State private var title = "Untitled Note"
    @State private var document = NotebookDocument.empty
    @State private var evidenceLinks: [NotebookEvidenceLink] = []
    @State private var answerQuestions: [String: String] = [:]
    @State private var openQuestions: [NotebookQuestion] = []
    @State private var isLoading = false
    @State private var isSaving = false
    @State private var needsSave = false
    @State private var hasLoaded = false
    @State private var errorMessage: String?
    @State private var autosaveDebounceTask: Task<Void, Never>?
    @State private var referencePicker: NotebookReferencePicker?
    @State private var editingLinkedNote = false
    @State private var linkedNoteRoute: NativeNotebookEditorRoute?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var imageUploadCount = 0
    private var isUploadingImage: Bool { imageUploadCount > 0 }
    @State private var linkEditor: NotebookLinkEditor?
    @State private var linkLabel = ""
    @State private var linkURL = ""
    @State private var linkError: String?
    @State private var pendingLinkInsertion: (url: String, text: String)?
    @State private var lastSyncedContent: NativeNotebookEditableContent?
    @State private var lastLocalEditAt: Date?
    @State private var draftMutationID = UUID().uuidString.lowercased()
    @State private var mutationContent: NativeNotebookEditableContent?
    @State private var editObservation = NativeNotebookEditObservation()
    @State private var pendingSave: NativeNotebookSaveAttempt?
    @State private var retryAfterReconnect = false
    @State private var automaticSaveRetryTask: Task<Void, Never>?
    @State private var saveRetryCount = 0
    @State private var hasLocalDraft = false
    @State private var requiresConflictReview = false
    @State private var conflictingCard: NotebookCard?
    @State private var showingConflictReview = false
    @State private var showingTableSize = false
    @State private var tableRows = 5
    @State private var tableColumns = 5
    @State private var pendingTableSize: String?
    let cache: ProjectHubOfflineCache
    private var disclosureState: NativeNotebookDisclosureState? {
        guard isCurrentOwner, let owner else { return nil }
        return NativeNotebookDisclosureState(cache: cache, accountID: owner.accountID, projectID: projectID)
    }
    private var disclosureNoteID: String { currentCardID ?? cardID ?? routeID }

    var body: some View {
        Group {
            if !hasLoaded && (isLoading || errorMessage == nil) {
                ProgressView("Loading Note…")
            } else if !hasLoaded, let errorMessage {
                NativeNotebookLoadFailureView(message: errorMessage) {
                    Task { await loadCard(forceNetwork: true) }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        TextField("Note title", text: $title)
                            .font(.title3.weight(.semibold))
                            .focused($isTitleFocused)
                            .disabled(editingReadOnly)

                        if !editingReadOnly, let noteSyncStatus {
                            Text(noteSyncStatus)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("native-notebook-sync-status")
                        }
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                        if editorRecovery.needsRetry {
                            Button("Retry note editor") { recoverEditorIfNeeded(manual: true) }
                        }
                        if requiresConflictReview {
                            Button("Review latest version") { Task { await reviewLatestVersion() } }
                                .accessibilityIdentifier("native-notebook-review-conflict")
                        }

                        #if DEBUG
                        if ProcessInfo.processInfo.arguments.contains("--native-notebook-reference-fixture") && ProcessInfo.processInfo.arguments.contains("--native-notebook-input-diagnostics") {
                            Text("Synthetic input diagnostics")
                                .font(.caption2)
                                .accessibilityIdentifier("native-notebook-input-diagnostics")
                                .accessibilityValue(documentEditor.inputDiagnostics)
                        }
                        if ProcessInfo.processInfo.arguments.contains("--native-notebook-layout-diagnostics") {
                            Text("Note layout diagnostics")
                                .font(.caption2)
                                .accessibilityIdentifier("native-notebook-layout-diagnostics")
                                .accessibilityValue(documentEditor.layoutDiagnostics)
                        }
                        #endif

                        NotebookDocumentEditor(
                            document: $document, isReadOnly: editingReadOnly || !isCurrentOwner,
                            sessionID: editorSessionID, controller: documentEditor,
                            evidenceLinks: evidenceLinks,
                            answerReferenceTitles: answerReferenceTitles,
                            initialCollapsedReferenceIDs: { disclosureState?.load(for: disclosureNoteID) ?? [] },
                            onCollapsedReferenceIDsChange: { ids in
                                try? disclosureState?.store(ids, for: disclosureNoteID)
                            },
                            onHeightChange: { editorHeight = max(300, $0) },
                            onOpenReference: { reference, hadEditorFocus in
                                let restoresCaret = hadEditorFocus && isKeyboardPresented
                                Task { await openReference(reference, restoresCaret: restoresCaret) }
                            },
                            onRequestInsertReference: { Task { await prepareReferencePicker() } },
                            onRequestInsertImage: { showingPhotoPicker = true },
                            onError: { errorMessage = $0 },
                            onProcessExit: {
                                guard isCurrentOwner, !isLeaving else { return }
                                if hasLoaded && !editingReadOnly && currentDraft.hasUnsynchronizedChanges { cacheDraft() }
                                editorRecovery.pending = true
                                recoverEditorIfNeeded()
                            },
                            onReplacementConflict: { retained, _ in
                                guard isCurrentOwner else { return }
                                autosaveDebounceTask?.cancel()
                                autosaveDebounceTask = nil
                                document = retained
                                lastLocalEditAt = Date()
                                needsSave = true
                                if cacheDraft() { Task { await saveNow() } }
                            },
                            resolveAsset: { url in try await resolveEditorAsset(url) },
                            uploadImage: { data, _, _ in try await uploadEditorImageData(data) }
                        )
                        .id(editorSessionID)
                        .frame(height: editorHeight)
                        .accessibilityIdentifier("native-notebook-continuous-page")
                        .task(id: documentEditor.isReady && !isLoading) {
                            guard documentEditor.isReady, !isLoading, let appendedBlockID, !didRevealAppend,
                                  document.document.contains(where: { $0.id == appendedBlockID }) else { return }
                            didRevealAppend = await documentEditor.revealBlock(appendedBlockID)
                        }



                    }
                    .padding(.vertical, 18)
                    .codeTabAlignedHorizontalPadding()
                }
                .scrollIndicators(.hidden, axes: .vertical)
                .scrollDismissesKeyboard(.interactively)
                .codeNavigationTopScrollEdge()
                .codeTransparentBottomScrollEdge()
            }
        }
        .workspaceBackSwipe(library, enabled: returnsToWorkspace, prepare: prepareWorkspaceReturn)
        .navigationTitle("Note")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .background {
            DetailBackSwipe(isEnabled: !returnsToWorkspace && !isLeaving && !isUploadingImage,
                            usesSlideFade: true, prepareToClose: prepareToLeaveEditor) {
                Task { await finishLeavingEditor() }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                backButton
            }
        }
        .modifier(NotebookKeyboardToolbar(isVisible: hasLoaded && !editingReadOnly,
                                         isKeyboardPresented: $isKeyboardPresented) { keyboardIsVisible in
            formattingBar(keyboardIsVisible: keyboardIsVisible).tint(accentColor)
        })
        #if DEBUG
        .overlay(alignment: .topLeading) {
            if hasLoaded && !editingReadOnly && ProcessInfo.processInfo.arguments.contains("--native-notebook-save-diagnostics") {
                let saveFinished = isCurrentOwner && !isSaving && pendingSave == nil &&
                    editableContent == lastSyncedContent && !requiresConflictReview && errorMessage == nil
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Note save status")
                    .accessibilityValue(saveFinished ? "saved" : isSaving ? "saving" : "unsaved")
                    .accessibilityIdentifier("native-notebook-save-status")
                    .allowsHitTesting(false)
            }
        }
        #endif
        .tint(accentColor)
        .onChange(of: currentCardID, initial: true) { _, id in
            if let id, let owner, isCurrentOwner, !readOnly, !localDraftOnly {
                UserDefaults.standard.set(id, forKey: "research.destination.\(owner.accountID).\(projectID)")
            }
        }
        .navigationDestination(item: $linkedNoteRoute) { route in
            Group {
                NotebookCardEditorView(
                    projectID: projectID, projectName: projectName,
                    routeID: route.id, cardID: route.cardID, readOnly: !editingLinkedNote,
                    accentColor: accentColor, referenceCandidates: referenceCandidates,
                    owner: owner, onSaved: onSaved, cache: cache
                )
                .id(editingLinkedNote)
                .safeAreaInset(edge: .top) {
                    if !editingLinkedNote {
                        HStack {
                            Text("Preview").foregroundStyle(.secondary)
                            Spacer()
                            if !readOnly && !localDraftOnly && isCurrentOwner && route.cardID != cardID {
                                Button("Open in Notes") { editingLinkedNote = true }
                            }
                        }.padding(.horizontal).padding(.vertical, 6).background(.regularMaterial)
                    }
                }
                .environmentObject(library)
                .background { DetailNavigationOpening() }
            }
        }
        .navigationDestination(item: $referenceRoute) { route in
            NativeNotebookReferenceDestination(route: route, projectID: projectID, sharedLibrary: library)
        }
        .task(id: answerReferenceTitleRequest) {
            await refreshAnswerReferenceTitles()
        }
        .photosPicker(isPresented: $showingPhotoPicker, selection: $selectedPhoto, matching: .images)
        .sheet(isPresented: $showingTableSize, onDismiss: insertCustomTable) {
            NavigationStack {
                Form {
                    Stepper("Rows: \(tableRows)", value: $tableRows, in: 1...50)
                    Stepper("Columns: \(tableColumns)", value: $tableColumns, in: 1...20)
                }
                .navigationTitle("Table Size")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingTableSize = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Insert Table") {
                            pendingTableSize = "insert-\(tableRows)x\(tableColumns)"
                            showingTableSize = false
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .onChange(of: library.networkConnectionGeneration) {
            Task {
                await retryOfflineSaveIfReady()
                await checkRemoteVersion(returning: true)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                recoverEditorIfNeeded()
                Task {
                    await retryOfflineSaveIfReady()
                    await checkRemoteVersion(returning: true)
                }
            } else {
                Task { if await flushEditorDraft(finalizeEditing: true) { await saveNow() } }
            }
        }
        .sheet(isPresented: $showingConflictReview) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Your draft").font(.headline)
                        Text(title).font(.title3)
                        NativeNotebookConflictPreview(projectID: projectID, document: document, evidenceLinks: evidenceLinks)
                        if let latest = conflictingCard {
                            Divider()
                            Text("Latest saved Note · version \(latest.version)").font(.headline)
                            Text(latest.title).font(.title3)
                            NativeNotebookConflictPreview(projectID: projectID, document: latest.document, evidenceLinks: latest.evidenceLinks)
                            Text("Saving your draft replaces this reviewed version. If it changes again, per codes will ask you to review the conflict again.")
                                .font(.footnote).foregroundStyle(.secondary)
                            Button("Save my draft over version \(latest.version)") { resolveConflict(using: latest) }
                                .buttonStyle(.bordered)
                                .tint(accentColor)
                                .foregroundStyle(.primary)
                                .accessibilityIdentifier("native-notebook-confirm-conflict")
                        }
                    }.padding(20)
                }
                .navigationTitle("Review Note conflict")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Keep draft") { showingConflictReview = false } } }
            }
        }
        .task { await loadCard(); await restoreEditorCaretIfNeeded() }
        .task(id: scenePhase == .active && isEditorVisible) {
            guard scenePhase == .active, isEditorVisible else { return }
            // SwiftUI cancels this sleep on lock, backgrounding or navigation.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(max(30, ActivitySyncGate.interval - 60))) }
                catch { return }
                guard !Task.isCancelled, scenePhase == .active, isEditorVisible else { return }
                guard ActivitySyncGate.interval > 0, canRefreshCleanNote,
                      await documentEditor.permitsRemoteRefresh(), !Task.isCancelled else { continue }
                await checkRemoteVersion(returning: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ActivitySyncGate.activity)) { event in
            guard event.object as? CodeLibraryViewModel === library else { return }
            Task { await checkRemoteVersion(returning: false) }
        }
        .onAppear {
            isEditorVisible = true
            recoverEditorIfNeeded()
            let returning = hasLoaded
            Task {
                if returning { await checkRemoteVersion(returning: true) }
                await restoreEditorCaretIfNeeded()
                await retryOfflineSaveIfReady()
            }
        }
        .onChange(of: isLoading) { _, loading in
            if !loading { Task { await restoreEditorCaretIfNeeded() } }
        }
        .onChange(of: documentEditor.isReady) { _, ready in
            if ready {
                LocalPerformanceRecorder.record(.notebookEditorReady)
                Task { await restoreEditorCaretIfNeeded() }
            }
        }
        .onChange(of: referenceRoute) { previous, current in
            if previous != nil && current == nil { Task { await restoreEditorCaretIfNeeded() } }
        }
        .onChange(of: linkedNoteRoute) { previous, current in
            if previous != nil && current == nil { Task { await restoreEditorCaretIfNeeded() } }
        }
        .onChange(of: title) { _, _ in scheduleAutosave() }
        .onChange(of: document) { _, _ in scheduleAutosave() }
        .onChange(of: openQuestions) { _, _ in scheduleAutosave() }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task { await uploadImage(item) }
        }
        .sheet(item: $referencePicker) { picker in
            NavigationStack {
                List(pickerCandidates(for: picker)) { candidate in
                    Button {
                        referencePicker = nil
                        Task { await insertReferenceCandidate(candidate) }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(candidate.label)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(candidate.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .navigationTitle(picker == .notes ? "Other Notes" : "Link to answer")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { referencePicker = nil }
                    }
                }
            }
        }
        .sheet(item: $linkEditor, onDismiss: {
            guard let insertion = pendingLinkInsertion else { return }
            pendingLinkInsertion = nil
            Task {
                await performEditorCommand {
                    try await documentEditor.createLink(url: insertion.url, text: insertion.text)
                }
            }
        }) { _ in
            NavigationStack {
                Form {
                    Section {
                        TextField("Link text", text: $linkLabel)
                            .accessibilityIdentifier("native-notebook-link-label")
                        TextField("https://", text: $linkURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .accessibilityIdentifier("native-notebook-link-url")
                    } footer: {
                        Text(linkError ?? "Links must use HTTPS, HTTP, or mailto.")
                            .foregroundStyle(linkError == nil ? Color.secondary : Color.red)
                    }
                }
                .navigationTitle("Add link")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { linkEditor = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") { applyLink() }
                            .accessibilityIdentifier("native-notebook-confirm-link")
                    }
                }
            }
        }
        .onChange(of: library.selectedTab) { _, _ in openingReferenceRequest = nil }
        .onDisappear {
            isEditorVisible = false
            openingReferenceRequest = nil
            autosaveDebounceTask?.cancel()
            automaticSaveRetryTask?.cancel()
            automaticSaveRetryTask = nil
            if !isLeaving && hasLoaded && !editingReadOnly {
                cacheDraft()
                Task { await saveNow() }
            }
        }
    }

    private var editorSessionID: String { "\(owner?.accountID ?? ""):\(projectID):\(routeID):\(editorRecovery.generation)" }

    private func recoverEditorIfNeeded(manual: Bool = false) {
        guard isCurrentOwner, !isLeaving, scenePhase == .active, isEditorVisible else { return }
        guard editorRecovery.resume(manual: manual) else { return }
        // Rebuild only the WebKit view. SwiftUI owns the document, receipt,
        // draft queue and conflict state. Never reload a server copy here.
        restoreCaretOnReturn = false
        isKeyboardPresented = false
    }

    private var returnsToWorkspace: Bool {
        library.previousVisit?.destination == .notes
    }

    private func prepareWorkspaceReturn() async -> Bool {
        guard !isLeaving, !isUploadingImage else { return false }
        await captureEditorSelection()
        return await flushEditorDraft(finalizeEditing: true)
    }

    @ViewBuilder private var backButton: some View {
        if returnsToWorkspace {
            WorkspaceBackButton(library: library, prepare: prepareWorkspaceReturn)
                .disabled(isLeaving || isUploadingImage)
        } else {
            Button { Task { await leaveEditor() } } label: { Label("Back", systemImage: "chevron.left") }
                .disabled(isLeaving || isUploadingImage)
                .accessibilityIdentifier("native-notebook-back")
        }
    }

    @State private var showingTrailingTools = false

    private func formattingBar(keyboardIsVisible: Bool) -> some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                HStack(spacing: 0) {
                    ScrollView(.horizontal) {
                        formattingTools
                            .padding(.horizontal, 6)
                            .frame(height: CodeScreenMetrics.bottomControlHeight)
                    }
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.never)
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .accessibilityIdentifier("native-notebook-formatting-toolbar")
                    Button {
                        showingTrailingTools.toggle()
                        proxy.scrollTo(showingTrailingTools ? "last-note-tool" : "first-note-tool",
                                       anchor: showingTrailingTools ? .trailing : .leading)
                    } label: {
                        formattingItem(Image(systemName: showingTrailingTools ? "chevron.left" : "chevron.right")
                            .font(.system(size: 14, weight: .semibold)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showingTrailingTools ? "Show text styles" : "Show more note tools")
                }
            }
            .disabled(!documentEditor.isReady || isLeaving || !isCurrentOwner)

            if keyboardIsVisible {
                Button {
                    dismissNoteKeyboard()
                } label: {
                    formattingItem(Image(systemName: "keyboard.chevron.compact.down").font(.system(size: 18)))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 6)
                .disabled(isLeaving || !isCurrentOwner)
                .accessibilityLabel("Hide keyboard")
                .accessibilityIdentifier("native-notebook-hide-keyboard")
            }
        }
        .clipShape(Capsule())
        .codeLiquidGlassCapsule()
        .codeTabAlignedHorizontalPadding()
        .padding(.vertical, 4)
    }

    private func dismissNoteKeyboard() {
        if isTitleFocused {
            isTitleFocused = false
        } else if documentEditor.isReady {
            Task {
                do { try await documentEditor.dismissKeyboard() }
                catch { if isCurrentOwner { errorMessage = nativeNotebookRequestErrorMessage(error) } }
            }
        }
    }

    private var formattingTools: some View {
        let formatting = documentEditor.formatting
        return HStack(spacing: 0) {
            Menu {
                Button("Body") { Task { await performEditorCommand { try await documentEditor.setBlockType("paragraph") } } }
                ForEach(1...3, id: \.self) { level in
                    Button("Heading \(level)") { Task { await performEditorCommand { try await documentEditor.setBlockType("heading", level: level) } } }
                }
                Menu("Font size") {
                    formatButton("Default", command: .fontSize, value: "default")
                    ForEach([8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48], id: \.self) { size in
                        formatButton("\(size) pt", command: .fontSize, value: String(size))
                    }
                }
                Menu("Line spacing") {
                    formatButton("Default", command: .lineSpacing, value: "normal")
                    formatButton("Single", command: .lineSpacing, value: "1")
                    formatButton("1.15", command: .lineSpacing, value: "1.15")
                    formatButton("1.5", command: .lineSpacing, value: "1.5")
                    formatButton("Double", command: .lineSpacing, value: "2")
                }
            } label: { formattingItem(Text("Aa").font(.system(size: 19, weight: .medium))) }
            .accessibilityLabel("Text formatting")
            .accessibilityValue(formatting.blockType)
            .id("first-note-tool")
            styleButton("Bold", icon: "bold", style: "bold", isActive: formatting.bold)
            styleButton("Italic", icon: "italic", style: "italic", isActive: formatting.italic)
            styleButton("Underline", icon: "underline", style: "underline", isActive: formatting.underline)
            styleButton("Strikethrough", icon: "strikethrough", style: "strike", isActive: formatting.strike)
            Menu {
                formatButton("No highlight", command: .highlightColor, value: "default")
                ForEach(["Yellow", "Orange", "Green", "Blue", "Purple", "Pink"], id: \.self) { color in
                    formatButton(color, command: .highlightColor, value: color.lowercased())
                }
            } label: {
                formattingItem(Image(systemName: "highlighter"))
                    .foregroundStyle(formatting.highlightColor == "default" ? Color.primary : accentColor)
            }
            .accessibilityLabel("Highlight")
            .accessibilityValue(formatting.highlightColor == "default" ? "No highlight" : formatting.highlightColor.capitalized)
            Menu {
                formatButton("Default", command: .textColor, value: "default")
                ForEach(["Gray", "Red", "Orange", "Yellow", "Green", "Blue", "Purple", "Pink"], id: \.self) { color in
                    formatButton(color, command: .textColor, value: color.lowercased())
                }
            } label: {
                formattingItem(Image(systemName: "paintpalette"))
                    .foregroundStyle(formatting.textColor == "default" ? Color.primary : accentColor)
            }
            .accessibilityLabel("Text color")
            .accessibilityValue(formatting.textColor.capitalized)
            Menu {
                Button("Bulleted list", systemImage: "list.bullet") { Task { await performEditorCommand { try await documentEditor.setBlockType("bulletListItem") } } }
                Button("Numbered list", systemImage: "list.number") { Task { await performEditorCommand { try await documentEditor.setBlockType("numberedListItem") } } }
            } label: { formattingItem(Image(systemName: "list.bullet")) }
            .accessibilityLabel("Lists")
            Button {
                Task {
                    await captureEditorSelection()
                    showingPhotoPicker = true
                }
            } label: { formattingItem(Image(systemName: isUploadingImage ? "arrow.up.circle" : "photo")) }
            .accessibilityLabel(isUploadingImage ? "Uploading image" : "Insert image")
            .disabled(isUploadingImage || !canPerformNetworkWrites)
            Menu {
                Button("Link to answer", systemImage: "text.quote") { Task { await prepareReferencePicker() } }
                    .disabled(pickerCandidates(for: .sources).isEmpty)
                Button("Other Note", systemImage: "note.text") { Task { await prepareReferencePicker(.notes) } }
                    .disabled(pickerCandidates(for: .notes).isEmpty)
                Button("Web link", systemImage: "link") { Task { await prepareLinkEditor() } }
                Button("Finding template", systemImage: "doc.text") {
                    Task { await performEditorCommand { try await documentEditor.insertFindingTemplate() } }
                }
            } label: { formattingItem(Image(systemName: "plus")) }
            .accessibilityLabel("Insert")
            Menu {
                Button("Custom size…") {
                    Task {
                        await captureEditorSelection()
                        showingTableSize = true
                    }
                }
                ForEach(formatting.tableActions) { action in
                    formatButton(action.label, command: .table, value: action.value,
                        role: action.value.hasPrefix("remove-") ? .destructive : nil)
                        .disabled(action.disabled)
                }
            } label: { formattingItem(Image(systemName: "tablecells")) }
            .accessibilityLabel("Table")
            Button { Task { await performEditorCommand { try await documentEditor.undo() } } } label: {
                formattingItem(Image(systemName: "arrow.uturn.backward"))
            }
            .accessibilityLabel("Undo")
            .disabled(!formatting.canUndo)
            Button { Task { await performEditorCommand { try await documentEditor.redo() } } } label: {
                formattingItem(Image(systemName: "arrow.uturn.forward"))
            }
            .accessibilityLabel("Redo")
            .disabled(!formatting.canRedo)
            .id("last-note-tool")
        }
        .font(.system(size: 18))
    }

    private func styleButton(_ title: String, icon: String, style: String, isActive: Bool) -> some View {
        Button {
            Task { await performEditorCommand { try await documentEditor.toggleStyle(style) } }
        } label: {
            formattingItem(Image(systemName: icon))
                .foregroundStyle(isActive ? accentColor : Color.primary)
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func formattingItem(_ label: some View) -> some View {
        label.frame(width: CodeScreenMetrics.toolbarButtonSize, height: CodeScreenMetrics.toolbarButtonSize)
            .contentShape(Rectangle())
    }

    private func insertCustomTable() {
        guard let size = pendingTableSize else { return }
        pendingTableSize = nil
        Task { await performEditorCommand { try await documentEditor.applyFormat(.table, value: size) } }
    }

    private func formatButton(_ title: String, command: NotebookDocumentEditorController.FormatCommand,
                              value: String, role: ButtonRole? = nil) -> some View {
        Button(title, role: role) {
            Task { await performEditorCommand { try await documentEditor.applyFormat(command, value: value) } }
        }
    }

    @MainActor
    private func performEditorCommand(_ command: () async throws -> Void) async {
        guard isCurrentOwner, !editingReadOnly else { return }
        do {
            try await command()
            guard isCurrentOwner else { return }
            _ = cacheDraft()
        } catch { if isCurrentOwner { errorMessage = nativeNotebookRequestErrorMessage(error) } }
    }

    @MainActor
    private func captureEditorSelection() async {
        guard documentEditor.isReady, isCurrentOwner else { return }
        do { try await documentEditor.captureSelection() }
        catch { errorMessage = nativeNotebookRequestErrorMessage(error) }
    }

    @MainActor
    @discardableResult
    private func flushEditorDraft(finalizeEditing: Bool = false) async -> Bool {
        guard hasLoaded, isCurrentOwner, !editingReadOnly else { return true }
        if documentEditor.isReady {
            do { document = try await documentEditor.flush(finalizeEditing: finalizeEditing) }
            catch { errorMessage = nativeNotebookRequestErrorMessage(error); return false }
        }
        return cacheDraft()
    }

    @MainActor
    private func leaveEditor() async {
        guard await prepareToLeaveEditor() else { return }
        dismiss()
        await finishLeavingEditor()
    }

    @MainActor
    private func prepareToLeaveEditor() async -> Bool {
        guard !isLeaving, !isUploadingImage else { return false }
        isLeaving = true
        guard await flushEditorDraft(finalizeEditing: true) else { isLeaving = false; return false }
        autosaveDebounceTask?.cancel()
        if hasLocalDraft && !requiresConflictReview && (!library.isNetworkAvailable || isLoading) {
            retryAfterReconnect = true
            guard cacheDraft() else { isLeaving = false; return false }
        }
        return true
    }

    @MainActor
    private func finishLeavingEditor() async {
        // An active write retains the editor's claim until its final acknowledgement.
        guard !isSaving else { return }
        if !retryAfterReconnect { await saveNow() }
        releaseClosedDraft()
    }

    private func releaseClosedDraft() {
        library.releaseNotebookDraftEditor(documentEditor, retry: retryAfterReconnect && !requiresConflictReview)
    }

    @MainActor
    private func pickerCandidates(for picker: NotebookReferencePicker) -> [NativeNotebookReferenceCandidate] {
        referenceCandidates.filter { candidate in
            if picker == .notes {
                return candidate.kind == "notebookCard" && candidate.referenceID != (currentCardID ?? cardID)
            }
            return candidate.kind == "researchAnswer"
        }
    }

    private func prepareReferencePicker(_ picker: NotebookReferencePicker = .sources) async {
        await captureEditorSelection()
        referencePicker = picker
    }

    @MainActor
    private func insertReferenceCandidate(_ candidate: NativeNotebookReferenceCandidate) async {
        await performEditorCommand {
            guard candidate.kind == "canonicalSection" else {
                try await documentEditor.insertReference(NotebookReferenceProps(
                    referenceKind: candidate.kind, referenceID: candidate.referenceID, label: candidate.label,
                    conversationID: candidate.conversationID))
                return
            }
            // A bookmark preview is not an exact quotation. Read the saved edition
            // independently, without switching the user's current Reader.
            guard let savedVersion = candidate.codeVersion, !savedVersion.isEmpty,
                  let sectionID = candidate.sectionID.flatMap(Int64.init) else {
                throw NotebookReferenceEvidencePreparer.Failure.unavailable
            }
            let reader = library.makeSearchReaderLibrary(sourceVersion: savedVersion)
            guard await reader.prepareCodeVersionForEvidence(savedVersion),
                  case .loaded(let detail) = await reader.loadSectionDetailResultAsync(sectionID: sectionID),
                  let category = reader.codeSections.first(where: { $0.id == detail.codeSectionID }) else {
                throw NotebookReferenceEvidencePreparer.Failure.unavailable
            }
            let link = try NotebookReferenceEvidencePreparer.makeLink(
                label: candidate.label, projectID: projectID, cardID: currentCardID ?? "",
                codeName: category.name, codeVersion: UserContentSyncCodeVersion.server(savedVersion),
                codeEdition: NativeReaderEditionLabel.label(for: savedVersion),
                sectionID: String(detail.id), sectionNumber: detail.sectionNumber,
                sectionTitle: detail.title, officialText: detail.officialText)
            guard isCurrentOwner, !editingReadOnly, !isLeaving, !Task.isCancelled else { throw CancellationError() }
            guard evidenceLinks.count < 100 else { throw NotebookReferenceEvidencePreparer.Failure.tooManyLinks }
            // Persist metadata before the chip can emit an autosavable change.
            // Keep it if the bridge acknowledgement is uncertain: an unused
            // evidence link is safe, whereas a chip without its edition is not.
            evidenceLinks.append(link)
            guard cacheDraft() else { evidenceLinks.removeAll { $0.id == link.id }; return }
            try await documentEditor.insertReference(NotebookReferenceProps(
                referenceKind: "selectedPassage", referenceID: link.id, label: candidate.label))
            scheduleAutosave()
        }
    }

    @MainActor
    private func prepareLinkEditor() async {
        await captureEditorSelection()
        // Transfer focus out of WebKit before UIKit presents editable fields.
        // Keeping both editors active can leave the alert laid out against a
        // keyboard that has already moved and discard pending composed input.
        guard await flushEditorDraft(finalizeEditing: true), isCurrentOwner else { return }
        linkLabel = documentEditor.formatting.selectedText
        linkURL = documentEditor.formatting.linkURL.isEmpty ? "https://" : documentEditor.formatting.linkURL
        linkError = nil
        pendingLinkInsertion = nil
        linkEditor = NotebookLinkEditor(id: UUID().uuidString)
    }

    @MainActor
    private func openReference(_ reference: NotebookReferenceProps, restoresCaret: Bool) async {
        let request = UUID()
        openingReferenceRequest = request
        let tab = library.selectedTab
        let workspace = library.projectWorkspaceSessionID
        func isCurrent() -> Bool {
            openingReferenceRequest == request && isCurrentOwner && isEditorVisible && !isLeaving &&
                library.selectedTab == tab && library.projectWorkspaceSessionID == workspace && !Task.isCancelled
        }
        defer { if openingReferenceRequest == request { openingReferenceRequest = nil } }
        guard isCurrent() else { return }
        await captureEditorSelection()
        guard isCurrent(), await flushEditorDraft(finalizeEditing: true), isCurrent() else { return }
        let mayRestoreCaret = restoresCaret && !editingReadOnly
        if reference.referenceKind == "researchCitation", let citationID = reference.citationID {
            do {
                let citation = try await library.researchCitation(answerID: reference.referenceID,
                    conversationID: reference.conversationID, citationID: citationID)
                guard isCurrent() else { return }
                let source = NotebookEvidenceSource(jurisdiction: citation.jurisdiction, codePrefix: citation.codeBook,
                    codeEdition: citation.codeEdition, codeVersion: citation.sourceLibraryVersion, sourceID: citation.sourceID,
                    sectionID: citation.sectionID, sectionNumber: citation.sectionNumber, sectionTitle: citation.sectionNumber,
                    sourceLibraryVersion: citation.sourceLibraryVersion)
                let passages = citation.passageText.isEmpty ? [] : [
                    NotebookEvidencePassage(exact: citation.passageText, prefix: "", suffix: "", start: nil, end: nil)
                ]
                restoreCaretOnReturn = mayRestoreCaret
                referenceRoute = NativeNotebookReferenceRoute(referenceKind: "selectedPassage", referenceID: citation.sectionID,
                    label: reference.label, source: source, passages: passages)
            } catch {
                if isCurrent() { errorMessage = nativeNotebookRequestErrorMessage(error) }
            }
            return
        }
        if reference.referenceKind == "researchAnswer" {
            await openAssistantConversation(for: reference, restoresCaret: mayRestoreCaret, isCurrent: isCurrent)
            return
        }
        restoreCaretOnReturn = mayRestoreCaret
        if reference.referenceKind == "notebookCard" {
            DetailOpeningMotion.open {
                editingLinkedNote = false
                linkedNoteRoute = NativeNotebookEditorRoute(cardID: reference.referenceID)
            }
            return
        }
        // A legacy numeric section ID carries no edition. A newly saved
        // bookmark with the same ID cannot supply that missing identity.
        let candidate = NativeNotebookReferenceIdentity.acceptsCandidateMetadata(kind: reference.referenceKind, referenceID: reference.referenceID)
            ? referenceCandidates.first { $0.kind == reference.referenceKind && $0.referenceID == reference.referenceID } : nil
        let evidence = evidenceLinks.first { $0.id == reference.referenceID }
        referenceRoute = NativeNotebookReferenceRoute(
            referenceKind: reference.referenceKind, referenceID: candidate?.sectionID ?? reference.referenceID,
            label: reference.label,
            source: evidence?.source ?? candidate?.source, passages: evidence?.passages ?? candidate?.passages ?? [],
            codeVersion: evidence?.source.codeVersion ?? candidate?.codeVersion)
    }

    private var answerReferenceConversations: [String: String] {
        let legacy = Dictionary(referenceCandidates.filter { $0.kind == "researchAnswer" }.compactMap { candidate in
            candidate.conversationID.map { (candidate.referenceID, $0) }
        }, uniquingKeysWith: { first, _ in first })
        var result: [String: String] = [:]
        func visit(_ blocks: [NotebookBlock]) {
            for block in blocks {
                for item in block.content ?? [] {
                    guard let reference = item.props, reference.referenceKind == "researchAnswer" else { continue }
                    let directID = reference.conversationID.flatMap { $0.isEmpty ? nil : $0 }
                    if let id = directID ?? legacy[reference.referenceID] {
                        result[reference.referenceID] = id
                    }
                }
                visit(block.children)
            }
        }
        visit(document.document)
        return result
    }

    private struct AnswerReferenceTitleRequest: Equatable {
        let isNotesTab: Bool
        let conversations: [String: String]
    }

    private var answerReferenceTitleRequest: AnswerReferenceTitleRequest {
        AnswerReferenceTitleRequest(isNotesTab: library.selectedTab == .notes, conversations: answerReferenceConversations)
    }

    private var answerReferenceTitles: [String: String] {
        guard isCurrentOwner, library.hasResearchAccess else { return [:] }
        return answerQuestions
    }

    private func refreshAnswerReferenceTitles() async {
        let request = answerReferenceTitleRequest
        guard request.isNotesTab, isCurrentOwner, library.hasResearchAccess else { return }
        var questions = answerQuestions.filter { request.conversations[$0.key] != nil }
        for id in Set(request.conversations.values) {
            guard !Task.isCancelled, isCurrentOwner else { return }
            if let conversation = try? await library.researchConversation(id: id), conversation.id == id {
                let titles = conversation.questionsByAnswerID
                for (answerID, conversationID) in request.conversations where conversationID == id {
                    questions[answerID] = titles[answerID]
                }
            }
        }
        if !Task.isCancelled, isCurrentOwner, request == answerReferenceTitleRequest { answerQuestions = questions }
    }

    private func openAssistantConversation(for reference: NotebookReferenceProps, restoresCaret: Bool,
                                           isCurrent: () -> Bool) async {
        guard library.hasResearchAccess else { return }
        do {
            var conversationID = reference.conversationID.flatMap { $0.isEmpty ? nil : $0 }
                ?? answerReferenceConversations[reference.referenceID]
            if conversationID == nil, let folder = library.folder(forBackendProjectID: projectID) {
                let snapshot = try await library.projectHubSnapshot(folderID: folder.id)
                conversationID = snapshot.researchAnswers.first { $0.id == reference.referenceID }?.conversationID
            }
            guard isCurrent() else { return }
            guard let conversationID else {
                errorMessage = "Could not find the conversation for this answer."
                return
            }
            let conversation = try await library.researchConversation(id: conversationID)
            guard isCurrent() else { return }
            guard conversation.id == conversationID,
                  conversation.messages.contains(where: { $0.id == reference.referenceID && $0.answer != nil }) else {
                errorMessage = "The saved answer is unavailable in this conversation."
                return
            }
            guard let destinationID = conversation.primaryProjectID,
                  let folder = library.folder(forBackendProjectID: destinationID) else {
                errorMessage = "This answer’s conversation is unavailable in your Projects."
                return
            }
            if library.activeBackendProjectID != destinationID { library.openProjectWorkspace(folder.id) }
            guard library.activeBackendProjectID == destinationID else { return }
            restoreCaretOnReturn = restoresCaret
            library.activeResearchConversationID = conversation.id
            library.notebookAnswerOpening = .init(conversation: conversation, answerID: reference.referenceID)
            library.researchHistoryIsPresented = false
            library.follow(.research)
        } catch {
            if isCurrent() { errorMessage = nativeNotebookRequestErrorMessage(error) }
        }
    }

    @MainActor
    private func restoreEditorCaretIfNeeded() async {
        guard restoreCaretOnReturn, isEditorVisible, !isLoading, isCurrentOwner, !editingReadOnly,
              referenceRoute == nil, linkedNoteRoute == nil, documentEditor.isReady else { return }
        do {
            try await documentEditor.focus()
            restoreCaretOnReturn = false
        } catch { if isCurrentOwner { errorMessage = nativeNotebookRequestErrorMessage(error) } }
    }

    @MainActor
    private func resolveEditorAsset(_ url: String) async throws -> Data {
        let read: () async throws -> Data
        if url.hasPrefix("permitext-notebook-asset:") {
            let assetID = String(url.dropFirst("permitext-notebook-asset:".count))
            if assetID.hasPrefix("local-") {
                return try await library.notebookAsset(projectID: projectID, assetID: assetID)
            }
            if let owner, let cached = try? await ProjectHubOfflineCacheWorker.shared.load(Data.self, from: cache,
                accountID: owner.accountID, projectID: projectID, scope: "note-image:\(assetID)"), isCurrentOwner {
                return cached.value
            }
            read = { [library, projectID] in try await library.notebookAsset(projectID: projectID, assetID: assetID) }
        } else if let remote = URL(string: url), remote.scheme == "https" {
            read = { try await URLSession.shared.data(from: remote).0 }
        } else { throw NotebookDocumentEditorError.assetUnavailable }

        while isCurrentOwner, !Task.isCancelled {
            let generation = library.networkConnectionGeneration
            if library.isNetworkAvailable {
                do {
                    let data = try await read()
                    guard isCurrentOwner, !Task.isCancelled else { throw CancellationError() }
                    return data
                } catch let error as URLError where error.code == .notConnectedToInternet || error.code == .networkConnectionLost {
                    // Keep the image's pending request alive until the next connection.
                }
            }
            guard await library.$networkConnectionGeneration.values.first(where: { $0 != generation }) != nil else { break }
        }
        throw CancellationError()
    }

    private var canRefreshCleanNote: Bool {
        scenePhase == .active && UIApplication.shared.isProtectedDataAvailable && isEditorVisible && isCurrentOwner && hasLoaded && !isSaving && !isLoading &&
        !isLeaving && !isKeyboardPresented && !requiresConflictReview &&
        library.isNetworkAvailable && !currentDraft.hasUnsynchronizedChanges
    }

    private func checkRemoteVersion(returning: Bool) async {
        guard canRefreshCleanNote, !checkingRemoteVersion, let id = currentCardID,
              versionGate.begin(returning: returning) else { return }
        checkingRemoteVersion = true
        defer { checkingRemoteVersion = false }
        let original = version
        do {
            let remote = try await library.notebookCardVersion(projectID: projectID, cardID: id)
            versionGate.finish(success: true)
            guard remote > original, await documentEditor.permitsRemoteRefresh(),
                  !Task.isCancelled, canRefreshCleanNote, id == currentCardID, version == original else { return }
            await loadCard(forceNetwork: true, automatic: true)
        } catch { versionGate.finish(success: false) }
    }

    private func loadCard(forceNetwork: Bool = false, automatic: Bool = false) async {
        guard isCurrentOwner, !isLoading, !isSaving, !isLeaving else { return }
        if hasLoaded && documentEditor.isReady { guard await flushEditorDraft() else { return } }
        guard isCurrentOwner, !isLoading, !isSaving, !isLeaving, let accountID = owner?.accountID else { return }
        isLoading = true
        var refreshSucceeded = false
        var deferredDraft: NativeNotebookDraft?
        defer {
            isLoading = false
            // Resume autosave after the active load clears.
            if !isLeaving, retryAfterReconnect, !Task.isCancelled {
                scheduleAutomaticSaveRetry()
            } else if !isLeaving, refreshSucceeded, isCurrentOwner, !Task.isCancelled, needsSave, !requiresConflictReview {
                Task { await saveNow() }
            }
        }

        if let owner, !editingReadOnly {
            await library.claimNotebookDraftEditor(documentEditor, owner: owner, projectID: projectID,
                                                   routeID: routeID, cardID: currentCardID ?? cardID)
            guard isCurrentOwner, !Task.isCancelled, !isLeaving else { return }
        }

        if !hasLoaded {
            // Unsynchronized drafts must also survive a forced retry after an
            // offline type-validation failure. Only the server copy is skipped.
            if let cachedDraft = try? cache.load(
                NativeNotebookDraft.self,
                accountID: accountID,
                projectID: projectID,
                scope: "native-notebook-draft:\(routeID)"
            )?.value, cachedDraft.hasUnsynchronizedChanges {
                let cachedType = cachedDraft.cardID.flatMap {
                    nativeNotebookCachedCardType(cache: cache, accountID: accountID, projectID: projectID, cardID: $0)
                }
                if let cachedType, !PermitextReleaseSurfaceVisibility.notebookCardIsVisible(cachedType) {
                    showUnavailableCoordinationCard()
                    return
                }
                if cachedDraft.cardID != nil && cachedType == nil && !PermitextReleaseSurfaceVisibility.coordination {
                    // An older draft has no type metadata. Keep it on disk and
                    // validate the saved card before revealing its contents.
                    deferredDraft = cachedDraft
                    currentCardID = cachedDraft.cardID
                } else {
                    apply(cachedDraft)
                }
            } else {
                currentCardID = cardID
                hasLoaded = cardID == nil
                // When online, verify access and the current revision before showing a saved copy.
                if !library.isNetworkAvailable, !forceNetwork, let cardID,
                   let saved = try? cache.load(NotebookCard.self, accountID: accountID,
                    projectID: projectID, scope: "native-notebook-card:\(cardID)")?.value,
                   saved.id == cardID, saved.deletedAt == nil, saved.archivedAt == nil,
                   PermitextReleaseSurfaceVisibility.notebookCardIsVisible(saved.cardType) {
                    apply(saved)
                    return
                }
            }
        }

        guard let cardID = currentCardID ?? cardID else {
            hasLoaded = true
            return
        }
        do {
            let card = try await library.notebookCard(projectID: projectID, cardID: cardID)
            guard isCurrentOwner, !Task.isCancelled, !isLeaving else { return }
            if automatic || (hasLoaded && !currentDraft.hasUnsynchronizedChanges && !forceNetwork) {
                guard await documentEditor.permitsRemoteRefresh(), !Task.isCancelled,
                      isCurrentOwner, !isLeaving, scenePhase == .active, isEditorVisible,
                      currentCardID == cardID, card.version > version, !isKeyboardPresented,
                      !currentDraft.hasUnsynchronizedChanges, !requiresConflictReview else { return }
                // iOS can focus the title automatically with a hardware keyboard.
                // A body-only update must leave the focused field and selection intact.
                guard !isTitleFocused || card.title == title else { return }
            }
            guard PermitextReleaseSurfaceVisibility.notebookCardIsVisible(card.cardType) else {
                showUnavailableCoordinationCard()
                return
            }
            if let deferredDraft { apply(deferredDraft) }
            let draft = hasLoaded ? currentDraft : nil
            let decision = NativeNotebookRefreshDecision.resolve(
                draft: draft, serverVersion: card.version,
                serverContent: editableContent(for: card))
            switch decision {
            case .preservePending:
                retryAfterReconnect = true
                _ = cacheDraft()
            case .reviewConflict where draft?.editedAt != nil:
                // Submit the original edit time so both clients use the same winner.
                requiresConflictReview = false
                needsSave = true
                retryAfterReconnect = true
                _ = cacheDraft()
            case .reviewConflict:
                conflictingCard = card
                requiresConflictReview = true
                retryAfterReconnect = false
                _ = cacheDraft()
                errorMessage = "This Note changed elsewhere. Your draft and its original version are preserved. Review the latest Note before saving."
            case .preserveDraft:
                break
            case .applyServer:
                if automatic {
                    guard await documentEditor.releaseIdleCaretForUpdate(), !Task.isCancelled,
                          isCurrentOwner, isEditorVisible, scenePhase == .active, !isLeaving,
                          currentCardID == cardID, card.version > version, !isKeyboardPresented,
                          !currentDraft.hasUnsynchronizedChanges, !requiresConflictReview else { return }
                }
                apply(card)
                errorMessage = nil
                if draft?.hasUnsynchronizedChanges == true { _ = cacheDraft() }
            }
            refreshSucceeded = true
            try? cache.store(
                card,
                accountID: accountID,
                projectID: projectID,
                scope: "native-notebook-card:\(card.id)"
            )
        } catch {
            guard isCurrentOwner, !Task.isCancelled else { return }
            if NativePrivateCachePolicy.requiresInvalidation(after: error) {
                // Preserve the draft, but do not display or edit revoked server content.
                try? cache.removeProject(accountID: accountID, projectID: projectID)
                hasLoaded = false
            } else if !isLeaving, !hasLoaded, deferredDraft == nil,
                      NativePrivateCachePolicy.permitsOfflineFallback(after: error),
                      let cachedCard = try? cache.load(
                        NotebookCard.self,
                        accountID: accountID,
                        projectID: projectID,
                        scope: "native-notebook-card:\(cardID)"
                      )?.value {
                guard cachedCard.id == cardID, cachedCard.deletedAt == nil, cachedCard.archivedAt == nil,
                      PermitextReleaseSurfaceVisibility.notebookCardIsVisible(cachedCard.cardType) else {
                    showUnavailableCoordinationCard()
                    return
                }
                apply(cachedCard)
            }
            guard !isLeaving else { return }
            if hasLoaded, NativeNotebookSaveRetryPolicy.isTransient(error), pendingSave != nil || retryAfterReconnect {
                retryAfterReconnect = true
                _ = cacheDraft()
                return
            }
            let detail = nativeNotebookRequestErrorMessage(error)
            errorMessage = hasLoaded ? "Could not refresh this Note. \(detail)" : detail
        }
    }

    private func showUnavailableCoordinationCard() {
        hasLoaded = false
        needsSave = false
        autosaveDebounceTask?.cancel()
        autosaveDebounceTask = nil
        errorMessage = "This item is not available in Notebook."
    }

    private func apply(_ card: NotebookCard) {
        var saved = editableContent(for: card)
        saved.document = NotebookAnswerFormat.displayDocument(saved.document)
        currentCardID = card.id
        version = card.version
        if title != card.title { title = card.title }
        document = saved.document
        evidenceLinks = card.evidenceLinks
        openQuestions = card.openQuestions ?? []
        lastSyncedContent = saved
        lastLocalEditAt = nil
        hasLoaded = true
        hasLocalDraft = false
        pendingSave = nil
        retryAfterReconnect = false
        draftMutationID = UUID().uuidString.lowercased()
        requiresConflictReview = false
        conflictingCard = nil
        mutationContent = editableContent
        editObservation.reset(to: editableContent)
    }

    private func apply(_ draft: NativeNotebookDraft) {
        currentCardID = draft.cardID
        version = draft.version
        title = draft.title
        document = draft.document
        evidenceLinks = draft.evidenceLinks
        openQuestions = draft.openQuestions ?? []
        lastSyncedContent = draft.baseContent
        lastLocalEditAt = draft.editedAt
        draftMutationID = draft.clientMutationID ?? UUID().uuidString.lowercased()
        pendingSave = draft.pendingSave
        retryAfterReconnect = draft.retryAfterReconnect == true
        mutationContent = editableContent(for: draft)
        hasLocalDraft = true
        hasLoaded = true
        editObservation.reset(to: editableContent)
    }

    private func scheduleAutosave() {
        guard isCurrentOwner else { return }
        guard hasLoaded, !editingReadOnly else { return }
        guard editObservation.consumeChange(to: editableContent) else { return }
        if editableContent == lastSyncedContent {
            // A reverted edit still matters while an earlier write is uncertain:
            // persist it without cancelling that request or claiming it synced.
            if pendingSave != nil || isSaving || requiresConflictReview {
                lastLocalEditAt = Date()
                cacheDraft()
                return
            }
            autosaveDebounceTask?.cancel()
            autosaveDebounceTask = nil
            needsSave = false
            lastLocalEditAt = nil
            guard cacheDraft() else { return }
            errorMessage = nil
            return
        }
        lastLocalEditAt = Date()
        guard cacheDraft() else { return }
        if isLoading {
            needsSave = true
            return
        }
        guard !requiresConflictReview else { return }
        if isSaving {
            needsSave = true
            return
        }
        if retryAfterReconnect {
            scheduleAutomaticSaveRetry()
            return
        }
        autosaveDebounceTask?.cancel()
        autosaveDebounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            // Subsequent edits can cancel the delay, then queue another save
            // once a request has started. The in-flight request owns its receipt.
            autosaveDebounceTask = nil
            await saveNow()
        }
    }

    @MainActor
    private func retryOfflineSaveIfReady() async {
        guard retryAfterReconnect, library.isNetworkAvailable, isCurrentOwner, isEditorVisible,
              hasLoaded, !editingReadOnly, !isLoading, !isSaving, !isLeaving,
              !requiresConflictReview else { return }
        automaticSaveRetryTask?.cancel()
        automaticSaveRetryTask = nil
        guard await flushEditorDraft(), retryAfterReconnect, library.isNetworkAvailable else { return }
        await saveNow()
    }

    private func scheduleAutomaticSaveRetry() {
        guard automaticSaveRetryTask == nil, retryAfterReconnect, isCurrentOwner, isEditorVisible,
              library.isNetworkAvailable, !isLeaving, !requiresConflictReview else { return }
        let delay = min(30, 1 << saveRetryCount)
        saveRetryCount = min(saveRetryCount + 1, 5)
        automaticSaveRetryTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            automaticSaveRetryTask = nil
            await retryOfflineSaveIfReady()
        }
    }

    @MainActor
    private func saveNow() async {
        guard isCurrentOwner, hasLoaded, !editingReadOnly, !isLoading, !requiresConflictReview else { return }
        if isSaving { needsSave = true; return }
        guard pendingSave != nil || editableContent != lastSyncedContent else { return }
        autosaveDebounceTask?.cancel()
        autosaveDebounceTask = nil
        isSaving = true
        needsSave = false
        defer {
            isSaving = false
            if isLeaving, retryAfterReconnect { releaseClosedDraft() }
            else if retryAfterReconnect { scheduleAutomaticSaveRetry() }
            else if isCurrentOwner, needsSave, !requiresConflictReview {
                Task { await saveNow() }
            } else if isLeaving { releaseClosedDraft() }
        }
        guard cacheDraft() else { return }
        errorMessage = nil
        if !canPerformNetworkWrites {
            do {
                let response = try await library.notebookCards(projectID: projectID)
                guard isCurrentOwner, !Task.isCancelled else { return }
                guard let confirmed = response.access, !confirmed.readOnly,
                      ["owner", "editor", "admin"].contains(confirmed.role.lowercased()) else {
                    throw PermitextBackendHTTPError.serverStatus(403, "Your project role does not allow editing this Notebook.")
                }
                freshWriteRole = confirmed.role
                if let owner {
                    try? cache.store(response, accountID: owner.accountID, projectID: projectID, scope: "native-notebook-list")
                }
            } catch {
                guard isCurrentOwner else { return }
                retryAfterReconnect = NativeNotebookSaveRetryPolicy.isTransient(error)
                guard cacheDraft() else { return }
                freshWriteRole = nil
                if NativePrivateCachePolicy.requiresInvalidation(after: error) {
                    hasDeniedWriteAccess = true
                    // Match the existing read invalidation policy; keep the live
                    // draft in memory, but stop displaying private source content.
                    if let owner { try? cache.removeProject(accountID: owner.accountID, projectID: projectID) }
                    hasLoaded = false
                }
                if !retryAfterReconnect { errorMessage = nativeNotebookRequestErrorMessage(error) }
                return
            }
        }
        let attempt = pendingSave ?? NativeNotebookSaveAttempt(
            clientMutationID: draftMutationID, cardID: currentCardID, expectedVersion: version, content: editableContent, preservesServerQuestions: true,
            editedAtMS: lastLocalEditAt.map { Int64($0.timeIntervalSince1970 * 1000) }
        )
        pendingSave = attempt
        guard cacheDraft() else { return }
        do {
            let saved = try await library.saveNotebookCard(
                projectID: projectID, cardID: attempt.cardID, expectedVersion: attempt.expectedVersion,
                title: normalizedTitle(attempt.content.title), document: attempt.content.document,
                evidenceLinks: attempt.content.evidenceLinks, clientMutationID: attempt.clientMutationID,
                openQuestions: attempt.preservesServerQuestions == true ? nil : attempt.content.openQuestions,
                editedAtMS: attempt.editedAtMS
            )
            guard isCurrentOwner, !Task.isCancelled else { return }
            pendingSave = nil
            completeSave(saved, contentAtStart: attempt.content)
        } catch let error as PermitextBackendHTTPError where error.statusCode == 409 {
            guard isCurrentOwner else { return }
            retryAfterReconnect = false
            await reconcileVersionConflict(error)
        } catch let error as PermitextBackendHTTPError where error.statusCode == 400 && attempt.preservesServerQuestions != true && NotebookQuestion.validationMessage(in: attempt.content.openQuestions ?? []) != nil {
            // An older app may have persisted an invalid question attempt.
            // This definitive rejection permits a corrected body with a new
            // identity; timeouts and other uncertain outcomes keep the receipt.
            guard isCurrentOwner else { return }
            pendingSave = nil
            retryAfterReconnect = false
            draftMutationID = UUID().uuidString.lowercased()
            guard cacheDraft() else { return }
            errorMessage = nil
            needsSave = true
        } catch {
            guard isCurrentOwner else { return }
            retryAfterReconnect = NativeNotebookSaveRetryPolicy.isTransient(error)
            guard cacheDraft() else { return }
            if !retryAfterReconnect { errorMessage = nativeNotebookRequestErrorMessage(error) }
        }
    }

    private var noteSyncStatus: String? {
        if requiresConflictReview || errorMessage != nil && !retryAfterReconnect { return "Needs attention" }
        return nil
    }

    private var currentDraft: NativeNotebookDraft {
        NativeNotebookDraft(cardID: currentCardID, version: version, title: title, document: document,
            evidenceLinks: evidenceLinks, openQuestions: editableContent.openQuestions, editedAt: lastLocalEditAt, clientMutationID: draftMutationID, pendingSave: pendingSave, baseContent: lastSyncedContent,
            retryAfterReconnect: retryAfterReconnect ? true : nil)
    }

    @discardableResult
    private func cacheDraft() -> Bool {
        guard isCurrentOwner, let accountID = owner?.accountID else { return false }
        if mutationContent != editableContent {
            draftMutationID = UUID().uuidString.lowercased()
            mutationContent = editableContent
        }
        do {
            // Questions are no longer editable here. Retain unsent legacy metadata
            // separately before a normal note save restores the server metadata.
            // Use the receipt identity so a rejected old request remains recoverable.
            if editableContent.openQuestions != lastSyncedContent?.openQuestions ||
                (pendingSave?.preservesServerQuestions != true && pendingSave?.content.openQuestions != nil) {
                let recoveryID = pendingSave?.clientMutationID ?? draftMutationID
                try cache.store(currentDraft, accountID: accountID, projectID: projectID,
                    scope: "native-notebook-legacy-metadata:\(routeID):\(recoveryID)")
            }
            try cache.store(currentDraft, accountID: accountID, projectID: projectID, scope: "native-notebook-draft:\(routeID)")
            hasLocalDraft = editableContent != lastSyncedContent || pendingSave != nil
            return true
        } catch {
            errorMessage = "Could not save the local draft. Keep this Note open and try again after freeing space. \(error.localizedDescription)"
            return false
        }
    }

    @MainActor
    private func reconcileVersionConflict(_ error: PermitextBackendHTTPError) async {
        guard isCurrentOwner else { return }
        requiresConflictReview = true
        needsSave = false
        conflictingCard = error.authoritativeNotebookCard
        guard cacheDraft() else { return }
        errorMessage = "This Note changed elsewhere. Your draft and its original version are preserved. Review the latest Note before saving."
    }

    private func reviewLatestVersion() async {
        guard await flushEditorDraft() else { return }
        guard isCurrentOwner else { return }
        let id = currentCardID ?? pendingSave?.cardID ?? conflictingCard?.id
        guard let id else {
            errorMessage = "The original save could not be confirmed. Your draft is preserved; retry after reconnecting before creating another Note."
            return
        }
        do {
            let latest = try await library.notebookCard(projectID: projectID, cardID: id)
            guard isCurrentOwner, !Task.isCancelled else { return }
            conflictingCard = latest
            showingConflictReview = true
        } catch {
            guard isCurrentOwner else { return }
            errorMessage = "Could not load the latest Note. Your draft is still on this iPhone."
        }
    }

    private func resolveConflict(using reviewed: NotebookCard) {
        guard isCurrentOwner, conflictingCard == reviewed else { return }
        // Only this explicit action adopts a newer base version. The next save
        // remains conditional, so a change after review returns another conflict.
        if currentCardID == nil, cardID == nil { disclosureState?.move(from: routeID, to: reviewed.id) }
        currentCardID = reviewed.id
        version = reviewed.version
        lastSyncedContent = editableContent(for: reviewed)
        pendingSave = nil
        draftMutationID = UUID().uuidString.lowercased()
        mutationContent = editableContent
        requiresConflictReview = false
        showingConflictReview = false
        conflictingCard = nil
        errorMessage = nil
        guard cacheDraft() else { return }
        Task { await saveNow() }
    }

    @MainActor
    private func completeSave(
        _ saved: NotebookCard,
        contentAtStart: NativeNotebookEditableContent
    ) {
        retryAfterReconnect = false
        saveRetryCount = 0
        if currentCardID == nil, cardID == nil { disclosureState?.move(from: routeID, to: saved.id) }
        let changedDuringSave = editableContent != contentAtStart
        if changedDuringSave {
            currentCardID = saved.id
            version = saved.version
            lastSyncedContent = editableContent(for: saved)
            needsSave = true
        } else {
            apply(saved)
        }
        errorMessage = nil
        storeServerCard(saved)
        cacheDraft()
        onSaved()
    }

    private var editableContent: NativeNotebookEditableContent {
        NativeNotebookEditableContent(
            title: title,
            document: document,
            evidenceLinks: evidenceLinks,
            // Omission preserves existing server questions. An explicit empty
            // array removes the last saved (or still-pending) question.
            openQuestions: openQuestions.isEmpty && (lastSyncedContent?.openQuestions ?? []).isEmpty && (pendingSave?.content.openQuestions ?? []).isEmpty ? nil : openQuestions
        )
    }

    private func editableContent(for card: NotebookCard) -> NativeNotebookEditableContent {
        .savedCard(card)
    }

    private func editableContent(for draft: NativeNotebookDraft) -> NativeNotebookEditableContent {
        draft.editableContent
    }

    private func normalizedTitle(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Note" : value
    }

    private func notebookDateValue(_ value: String) -> Date {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value) ?? .distantPast
    }

    private func storeServerCard(_ card: NotebookCard) {
        guard isCurrentOwner else { return }
        guard let accountID = owner?.accountID else { return }
        try? cache.store(
            card,
            accountID: accountID,
            projectID: projectID,
            scope: "native-notebook-card:\(card.id)"
        )
    }

    private func uploadImage(_ item: PhotosPickerItem) async {
        guard canPerformNetworkWrites else { return }
        guard isCurrentOwner else { return }
        imageUploadCount += 1
        defer {
            imageUploadCount -= 1
            selectedPhoto = nil
        }
        do {
            guard let originalData = try await item.loadTransferable(type: Data.self) else {
                throw NotebookUploadImagePreparer.PreparationError.invalidImage
            }
            guard isCurrentOwner, !Task.isCancelled else { return }
            let asset = try await prepareAndUploadNotebookImage(originalData)
            guard isCurrentOwner, !Task.isCancelled else { return }
            try await documentEditor.insertImage(.image(url: asset.url, name: "Notebook image", width: asset.width))
            _ = cacheDraft()
        } catch {
            guard isCurrentOwner else { return }
            errorMessage = nativeNotebookRequestErrorMessage(error)
        }
    }

    @MainActor
    private func uploadEditorImageData(_ originalData: Data) async throws -> String {
        guard canPerformNetworkWrites, isCurrentOwner, !Task.isCancelled else { throw NotebookDocumentEditorError.unavailable }
        imageUploadCount += 1
        defer { imageUploadCount -= 1 }
        return try await prepareAndUploadNotebookImage(originalData).url
    }

    @MainActor
    private func prepareAndUploadNotebookImage(_ originalData: Data) async throws -> NotebookImageAsset {
        guard canPerformNetworkWrites, isCurrentOwner, !Task.isCancelled else { throw NotebookDocumentEditorError.unavailable }
        let preparation = Task.detached(priority: .userInitiated) {
            try NotebookUploadImagePreparer.prepare(originalData)
        }
        let prepared = try await withTaskCancellationHandler {
            try await preparation.value
        } onCancel: { preparation.cancel() }
        guard canPerformNetworkWrites, isCurrentOwner, !Task.isCancelled else { throw CancellationError() }
        let asset: NotebookImageAsset
        do {
            guard library.isNetworkAvailable else { throw URLError(.notConnectedToInternet) }
            asset = try await library.uploadNotebookAsset(
                projectID: projectID, data: prepared.data, contentType: "image/jpeg",
                width: prepared.width, height: prepared.height)
        } catch where NativePrivateCachePolicy.isConnectionFailure(after: error) {
            guard isCurrentOwner, !Task.isCancelled else { throw CancellationError() }
            asset = try await library.queueNoteImage(prepared.data, width: prepared.width, height: prepared.height,
                                                     projectID: projectID)
        }
        guard canPerformNetworkWrites, isCurrentOwner, !Task.isCancelled else { throw CancellationError() }
        return asset
    }

    @MainActor
    private func applyLink() {
        let destination = linkURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isCurrentOwner, !editingReadOnly,
              destination.utf16.count <= 2000, let url = URL(string: destination),
              ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? ""),
              (url.scheme?.lowercased() == "mailto" ? !url.path.isEmpty : url.host?.isEmpty == false) else {
            linkError = "Enter a valid HTTPS, HTTP, or mailto link."
            return
        }
        pendingLinkInsertion = (destination, linkLabel)
        linkEditor = nil
    }

}

/// ImageIO downsamples before decoding; a full-resolution camera bitmap never
/// lands on the UI executor. The encoded payload fits the server's 8 MiB limit.
private enum NotebookUploadImagePreparer {
    struct Prepared: Sendable {
        let data: Data
        let width: Int
        let height: Int
    }

    enum PreparationError: LocalizedError {
        case invalidImage
        case tooLarge
        var errorDescription: String? {
            switch self {
            case .invalidImage: return "This photo could not be prepared. Try a different image."
            case .tooLarge: return "This image is too large to upload. Try a smaller image."
            }
        }
    }

    nonisolated static func prepare(_ original: Data, maximumBytes: Int = 8 * 1_024 * 1_024) throws -> Prepared {
        try Task.checkCancellation()
        guard maximumBytes > 0,
              let source = CGImageSourceCreateWithData(original as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw PreparationError.invalidImage
        }
        for longestEdge in [4_096, 3_072, 2_048, 1_024] {
            try Task.checkCancellation()
            let result: Prepared? = try autoreleasepool {
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: longestEdge
                ] as CFDictionary) else { throw PreparationError.invalidImage }
                for quality in [0.86, 0.72] {
                    try Task.checkCancellation()
                    let bytes = NSMutableData()
                    guard let destination = CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil) else {
                        throw PreparationError.invalidImage
                    }
                    CGImageDestinationAddImage(destination, image, [
                        kCGImageDestinationLossyCompressionQuality: quality
                    ] as CFDictionary)
                    guard CGImageDestinationFinalize(destination) else { throw PreparationError.invalidImage }
                    if bytes.length <= maximumBytes {
                        return Prepared(data: bytes as Data, width: image.width, height: image.height)
                    }
                }
                return nil
            }
            if let result { return result }
        }
        throw PreparationError.tooLarge
    }
}

// Decode display pixels only. Original asset bytes remain owned by the asset service.
private enum NotebookDisplayImageDecoder {
    nonisolated static func decode(_ data: Data, pixelWidth: Int) -> CGImage? {
        guard pixelWidth > 0,
              let source = CGImageSourceCreateWithData(data as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let rotated = (5...8).contains(orientation)
        let displayWidth = rotated ? height.doubleValue : width.doubleValue
        let displayHeight = rotated ? width.doubleValue : height.doubleValue
        guard displayWidth > 0, displayHeight > 0 else { return nil }
        // ImageIO limits the longest edge; a portrait must still fill the requested width.
        let ratio = min(1, Double(pixelWidth) / displayWidth)
        let longestEdge = ceil(max(displayWidth, displayHeight) * ratio)
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longestEdge
        ] as CFDictionary)
    }
}

private struct NotebookAssetImage: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    let projectID: String
    let url: String
    @State private var image: UIImage?
    @State private var failed = false
    @Environment(\.displayScale) private var displayScale
    @State private var pixelWidth = 0
    @State private var loadedRequest: Request?

    private struct Request: Equatable {
        let session: UUID
        let project: String
        let url: String
        let pixelWidth: Int
    }
    private var request: Request {
        Request(session: library.privateSessionID, project: projectID, url: url, pixelWidth: pixelWidth)
    }

    var body: some View {
        Group {
            if loadedRequest == request, let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else if failed {
                ContentUnavailableView("Image unavailable", systemImage: "photo.badge.exclamationmark")
                    .frame(minHeight: 120)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .onGeometryChange(for: Int.self) { geometry in
            Int(ceil(max(0, geometry.size.width) * displayScale))
        } action: { pixelWidth = $0 }
        .task(id: request) { await load(request) }
    }

    private func load(_ request: Request) async {
        guard request.pixelWidth > 0, request == self.request, !Task.isCancelled else { return }
        let identity = library.privateRequestIdentity
        image = nil
        failed = false
        guard identity != nil else { failed = true; return }
        guard !url.isEmpty else { failed = true; return }
        do {
            let data: Data
            if url.hasPrefix("permitext-notebook-asset:") {
                let assetID = String(url.dropFirst("permitext-notebook-asset:".count))
                data = try await library.notebookAsset(projectID: projectID, assetID: assetID)
            } else if let remoteURL = URL(string: url), remoteURL.scheme == "https" {
                let (remoteData, _) = try await URLSession.shared.data(from: remoteURL)
                data = remoteData
            } else {
                throw PermitextBackendHTTPError.invalidResponse
            }
            guard identity == library.privateRequestIdentity, !Task.isCancelled else { return }
            let decoding = Task.detached(priority: .userInitiated) {
                guard !Task.isCancelled else { return nil as CGImage? }
                return NotebookDisplayImageDecoder.decode(data, pixelWidth: request.pixelWidth)
            }
            let decoded = await withTaskCancellationHandler {
                await decoding.value
            } onCancel: { decoding.cancel() }
            guard identity == library.privateRequestIdentity, !Task.isCancelled,
                  request == self.request else { return }
            image = decoded.map { UIImage(cgImage: $0, scale: displayScale, orientation: .up) }
            loadedRequest = request
            failed = image == nil
        } catch {
            guard identity == library.privateRequestIdentity, !Task.isCancelled,
                  request == self.request else { return }
            failed = true
        }
    }
}

private extension Array {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}


/// Captures the complete authored section with its exact edition. Never turns a
/// bookmark search preview into a claimed exact passage or guesses a code book.
private enum NotebookReferenceEvidencePreparer {
    enum Failure: LocalizedError {
        case unavailable, unsupportedCode, passageTooLarge, tooManyLinks
        var errorDescription: String? {
            switch self {
            case .unavailable: return "This saved source's exact edition or section is unavailable. Open it in Reader before linking it."
            case .unsupportedCode: return "This source's code identity could not be verified. No link was inserted."
            case .passageTooLarge: return "This section is too long to attach as one source. Select a shorter passage in Reader."
            case .tooManyLinks: return "This Note already has 100 evidence links."
            }
        }
    }

    static func codePrefix(for name: String) throws -> String {
        let name = name.uppercased()
        let identities = [("FUEL GAS", "FGC"), ("EXISTING BUILDING", "EBC"),
            ("ENERGY", "ECC"), ("ELECTRICAL", "EC"), ("FIRE CODE", "FC"),
            ("MECHANICAL", "MC"), ("PLUMBING", "PC"), ("ZONING", "ZR"),
            ("HOUSING MAINTENANCE", "HMC"), ("TITLE 24", "T24"),
            ("TITLE 25", "T25"), ("TITLE 26", "T26"), ("TITLE 28", "T28"),
            ("LOCAL LAW", "LL"), ("GENERAL ADMIN", "AC"), ("1968 BUILDING", "BC68"), ("BUILDING CODE", "BC")]
        guard let match = identities.first(where: { name.contains($0.0) }) else { throw Failure.unsupportedCode }
        return match.1
    }

    static func makeLink(label: String, projectID: String, cardID: String, codeName: String,
                         codeVersion: String, codeEdition: String, sectionID: String, sectionNumber: String,
                         sectionTitle: String, officialText: String, scope: String? = nil,
                         linkID: String = UUID().uuidString.lowercased()) throws -> NotebookEvidenceLink {
        try makeLink(label: label, projectID: projectID, cardID: cardID, codeName: codeName, codeVersion: codeVersion,
            codeEdition: codeEdition, sectionID: sectionID, sectionNumber: sectionNumber, sectionTitle: sectionTitle,
            passage: .init(exact: officialText, prefix: "", suffix: "", start: nil, end: nil), scope: scope, linkID: linkID)
    }

    static func makeLink(label: String, projectID: String, cardID: String, codeName: String,
                         codeVersion: String, codeEdition: String, sectionID: String, sectionNumber: String,
                         sectionTitle: String, passage: NotebookEvidencePassage, scope: String? = nil,
                         linkID: String, createdAt: String = ISO8601DateFormatter().string(from: Date())) throws -> NotebookEvidenceLink {
        guard !codeVersion.isEmpty, !sectionID.isEmpty, !sectionNumber.isEmpty,
              !passage.exact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.unavailable }
        guard passage.exact.utf16.count <= 50_000 else { throw Failure.passageTooLarge }
        let source = NotebookEvidenceSource(jurisdiction: "New York City", codePrefix: try codePrefix(for: codeName),
            codeEdition: codeEdition, codeVersion: codeVersion, sourceID: sectionID, sectionID: sectionID,
            sectionNumber: sectionNumber, sectionTitle: sectionTitle.isEmpty ? "Section" : sectionTitle,
            sourceLibraryVersion: codeVersion, scope: scope)
        return NotebookEvidenceLink(id: linkID, label: label, relationshipRole: "context",
            projectID: projectID, notebookCardID: cardID, source: source,
            passages: [passage],
            createdAt: createdAt,
            noteTarget: NotebookEvidenceNoteTarget(scope: "card", blockID: "", exact: ""))
    }
}


struct NotebookEditorRecovery {
    var pending = false
    private(set) var generation = 0
    private(set) var needsRetry = false
    private var attempts: [TimeInterval] = []

    mutating func resume(manual: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard pending else { return false }
        attempts.removeAll { now - $0 >= 60 }
        guard manual || attempts.count < 2 else {
            needsRetry = true
            return false
        }
        attempts.append(now)
        needsRetry = false
        pending = false
        generation += 1
        return true
    }
}
