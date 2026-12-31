import StoreKit
import SwiftUI
import UIKit
import PhotosUI
import AVFoundation
import ImageIO

enum ResearchDisclosureGate {
    static let currentVersion = 3
    private static let defaultsKeyPrefix = "permitext.research.disclosure.accepted-version"

    static func requiresAcknowledgement(completedVersion: Int) -> Bool {
        completedVersion < currentVersion
    }

    static func defaultsKey(accountID: String?) -> String {
        let normalized = accountID?.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(defaultsKeyPrefix).\(normalized?.isEmpty == false ? normalized! : "signed-out")"
    }

    static func completedVersion(
        accountID: String?,
        defaults: UserDefaults = .standard
    ) -> Int {
        defaults.integer(forKey: defaultsKey(accountID: accountID))
    }

    static func acknowledge(
        accountID: String?,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(currentVersion, forKey: defaultsKey(accountID: accountID))
    }
}

struct ResearchQuestionAttempt: Identifiable, Equatable, Codable, Sendable {
    static let cacheScope = "research-pending-request"

    let id: String
    let question: String
    var failure: ResearchRequestFailurePresentation? = nil
    var contextRevision: Int? = nil
    var startedAt: String? = nil
    var stoppedRevision: Int? = nil
    var noteAttachments: [AssistantNoteAttachment]? = nil
    var imageAttachments: [AssistantPhoto]? = nil

    var recoveryMessage: String {
        failure?.message ?? "Assistant was interrupted before an answer was saved. Retry to recover the same request. Your question is still here."
    }

    func recordingFailure(_ error: Error) -> ResearchQuestionAttempt {
        var saved = self
        saved.failure = ResearchRequestFailurePresentation.resolve(error)
        return saved
    }

    static func serverFailure(_ message: ResearchMessage, messages: [ResearchMessage]) -> ResearchQuestionAttempt? {
        guard message.role == "user", let question = message.question,
              let requestID = message.requestID, !requestID.isEmpty,
              let failure = message.failure,
              ["failed", "cancelled"].contains(failure.status),
              !ResearchRequestReconciliation.containsCompletedRequest(messages: messages, requestID: requestID, question: question)
        else { return nil }
        let presentation = failure.status == "cancelled"
            ? ResearchRequestFailurePresentation.resolve(URLError(.cancelled))
            : ResearchRequestFailurePresentation.resolve(PermitextBackendHTTPError.serverStatus(502, failure.message, code: failure.code))
        return ResearchQuestionAttempt(id: requestID, question: question, failure: presentation, startedAt: message.createdAt, noteAttachments: message.noteAttachments, imageAttachments: message.imageAttachments)
    }

    static func recover(messages: [ResearchMessage], cached: ResearchQuestionAttempt?) -> ResearchQuestionAttempt? {
        if let cached, !ResearchRequestReconciliation.containsCompletedRequest(messages: messages, requestID: cached.id, question: cached.question) {
            if cached.stoppedRevision != nil { return cached }
            return messages.compactMap { serverFailure($0, messages: messages) }.first { $0.id == cached.id } ?? cached
        }
        return messages.reversed().compactMap { serverFailure($0, messages: messages) }.first
    }

    func shouldRetainOnServer(_ conversation: ResearchConversation) -> Bool {
        guard contextRevision == nil || contextRevision == (conversation.contextRevision ?? 0) else { return false }
        let existing = conversation.messages.filter { $0.requestID == id }
        guard let stoppedRevision else { return existing.isEmpty }
        return !existing.contains { message in
            message.role == "assistant" ||
                (message.failure?.stoppedRevision.map { $0 >= stoppedRevision } ?? false)
        }
    }

    var retryAttempt: ResearchQuestionAttempt {
        ResearchQuestionAttempt(id: id, question: question, contextRevision: contextRevision, startedAt: startedAt, noteAttachments: noteAttachments, imageAttachments: imageAttachments)
    }
}

enum ResearchTrustCopy {
    static let composerPrivacyDisclosure = "Assistant sends your question, recent conversation, and selected Reader passages with any attached chapter figures to OpenAI. When enabled, Project context and facts are sent too. Attached photos and note text are also sent to OpenAI and saved with your conversation. Do not include confidential, regulated, or sensitive personal information."
    static let firstUseDisclosure = "per codes sends your question, recent conversation, and selected Reader passages with any attached chapter figures to OpenAI. When enabled, Project context and facts are sent too. Attached photos and note text are also sent to OpenAI and saved with your conversation. Ordinary property information may be included when needed for the feature you request."
    static let visualEvidenceDisclosure = "Selected official images are sent to OpenAI for analysis."
    static let copyAnswerAction = "Copy answer"
    static let reportProblemAction = "Report a problem"
    static let nextStepGuidance = "Review the cited provision and Project facts, then record your own conclusion in a Project Note. Build Reports on per codes Web."
}

enum ResearchHistoryPresentation {
    // The server pages by pin, creation time and then ID. Reposition a changed
    // row immediately, even when the next history refresh is still a while away.
    static func applyingPins(_ changes: [String: Bool], to rows: [ResearchConversationSummary]) -> [ResearchConversationSummary] {
        guard !changes.isEmpty else { return rows }
        return rows.map { item in
            var row = item
            if let pinned = changes[row.id] { row.isPinned = pinned }
            return (row: row, date: ListTimestamp.date(from: row.createdAt) ?? .distantPast)
        }.sorted { a, b in
            if (a.row.isPinned == true) != (b.row.isPinned == true) { return a.row.isPinned == true }
            if a.date != b.date { return a.date > b.date }
            return a.row.id.utf8.lexicographicallyPrecedes(b.row.id.utf8)
        }.map { $0.row }
    }

    // Decoded summaries have a required Int messageCount. Only exact zero is a
    // draft; invalid negative counts stay in ordinary chronology. No records hide.
    static func ordered(_ summaries: [ResearchConversationSummary]) -> [ResearchConversationSummary] {
        summaries.filter { $0.isPinned == true } +
            summaries.filter { $0.isPinned != true && $0.messageCount != 0 } +
            summaries.filter { $0.isPinned != true && $0.messageCount == 0 }
    }

    struct GroupLabels {
        private let dates: HistoryListDates

        init(now: Date = Date()) {
            dates = HistoryListDates(now: now)
        }

        func label(for item: ResearchConversationSummary) -> String {
            if item.isPinned == true { return "Pinned" }
            if item.messageCount == 0 { return "Drafts" }
            return dates.label(for: ListTimestamp.date(from: item.createdAt))
        }
    }
}

enum ResearchComposerDraftCache {
    static let scope = "research-composer-draft"

    static func save(_ text: String, cache: ProjectHubOfflineCache, accountID: String, conversationID: String) throws {
        if text.isEmpty {
            try cache.remove(accountID: accountID, projectID: conversationID, scope: scope)
        } else {
            try cache.store(text, accountID: accountID, projectID: conversationID, scope: scope)
        }
    }

    static func load(cache: ProjectHubOfflineCache, accountID: String, conversationID: String) throws -> String? {
        try cache.load(String.self, accountID: accountID, projectID: conversationID, scope: scope)?.value
    }
}

enum ResearchConversationCacheLifecycle {
    static let conversationScope = "research-conversation"

    static func store<Value: Codable & Sendable>(
        _ value: Value,
        cache: ProjectHubOfflineCache,
        accountID: String,
        conversationID: String
    ) throws {
        try cache.store(
            value,
            accountID: accountID,
            projectID: conversationID,
            scope: conversationScope
        )
    }

    static func load<Value: Codable & Sendable>(
        _ type: Value.Type,
        cache: ProjectHubOfflineCache,
        accountID: String,
        conversationID: String
    ) throws -> ProjectHubOfflineCacheLoad<Value>? {
        try cache.load(
            type,
            accountID: accountID,
            projectID: conversationID,
            scope: conversationScope
        )
    }

    // A history page only contains summaries. Fetch missing bodies serially without
    // blocking the list or overwriting edits made during a background request.
    @MainActor
    static func prepareOfflineCopy(
        _ summary: ResearchConversationSummary, cache: ProjectHubOfflineCache, accountID: String,
        isCurrent: () -> Bool, fetch: () async throws -> ResearchConversation
    ) async throws {
        let previous = try await ProjectHubOfflineCacheWorker.shared.load(
            ResearchConversation.self, from: cache, accountID: accountID,
            projectID: summary.id, scope: conversationScope
        )?.value
        guard isCurrent(), !Task.isCancelled else { return }
        if let previous, previous.id == summary.id,
           previous.primaryProjectID == summary.primaryProjectID,
           previous.updatedAt == summary.updatedAt, previous.messages.count >= summary.messageCount { return }
        let body = try await fetch()
        guard !Task.isCancelled, isCurrent(), body.id == summary.id,
              body.primaryProjectID == summary.primaryProjectID,
              body.messages.count >= summary.messageCount,
              body.updatedAt >= summary.updatedAt else { return }
        let latest = try load(ResearchConversation.self, cache: cache, accountID: accountID,
                              conversationID: summary.id)?.value
        guard latest == previous, latest.map({ $0.updatedAt <= body.updatedAt }) ?? true else { return }
        try store(body, cache: cache, accountID: accountID, conversationID: summary.id)
    }

    static func invalidateServerCopy(
        cache: ProjectHubOfflineCache, accountID: String, conversationID: String, error: Error
    ) throws {
        guard NativePrivateCachePolicy.requiresInvalidation(after: error) else { return }
        if let status = (error as? PermitextBackendHTTPError)?.statusCode, [404, 410].contains(status) {
            try removeDeletedConversation(cache: cache, accountID: accountID, conversationID: conversationID)
        } else {
            // Expired/revoked access hides server data, but is not a request to
            // erase the account's unsent question. Restore it only after access returns.
            try cache.remove(accountID: accountID, projectID: conversationID, scope: conversationScope)
        }
    }

    static func removeDeletedConversation(
        cache: ProjectHubOfflineCache,
        accountID: String,
        conversationID: String
    ) throws {
        try cache.remove(accountID: accountID, projectID: conversationID, scope: ResearchComposerDraftCache.scope)
        try cache.remove(
            accountID: accountID,
            projectID: conversationID,
            scope: ResearchQuestionAttempt.cacheScope
        )
        try cache.remove(
            accountID: accountID,
            projectID: conversationID,
            scope: conversationScope
        )
    }
}

enum ResearchConversationDeletionRoute {
    static func destinationConversationID(
        activeConversationID: String?,
        deletingConversationID: String
    ) -> String? {
        activeConversationID == deletingConversationID ? nil : activeConversationID
    }
}

struct ResearchDeletionBatchResult: Equatable {
    var deletedIDs: [String] = []
    var failedIDs: [String] = []
}

enum ResearchDeletionBatch {
    /// Keep deletions serial and stop when the owning private session changes.
    /// Each success is published separately so a later failure can be retried.
    @MainActor
    static func run(
        conversationIDs: [String],
        canContinue: () -> Bool,
        delete: (String) async throws -> Void,
        didDelete: (String) -> Void
    ) async -> ResearchDeletionBatchResult {
        var result = ResearchDeletionBatchResult()
        var attempted: Set<String> = []
        for id in conversationIDs where !id.isEmpty && attempted.insert(id).inserted {
            guard canContinue(), !Task.isCancelled else { break }
            do {
                try await delete(id)
                guard canContinue(), !Task.isCancelled else { break }
                result.deletedIDs.append(id)
                didDelete(id)
            } catch {
                guard canContinue(), !Task.isCancelled else { break }
                result.failedIDs.append(id)
            }
        }
        return result
    }
}

struct ResearchProjectContextDisclosure: Equatable {
    let isAssigned: Bool
    let facts: [String]

    var title: String {
        guard isAssigned else {
            return "Project facts: Unassigned — no Project facts will be included."
        }
        guard !facts.isEmpty else {
            return "Assigned Project has no saved facts."
        }
        return "Project context included: \(facts.count) \(facts.count == 1 ? "fact" : "facts")"
    }

    static func resolve(
        projectID: String?,
        projectInformation: ResearchProjectInformation?,
        additionalFacts: [String],
        localAddress: String = "",
        localDescription: String = "",
        localStructuredFacts: [ProjectStructuredFact] = []
    ) -> ResearchProjectContextDisclosure {
        guard projectID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            return ResearchProjectContextDisclosure(isAssigned: false, facts: [])
        }
        let serverFacts = projectInformation?.facts ?? []
        let normalizedLocalAddress = localAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        var derivedLocalFacts: [String] = []
        if !normalizedLocalAddress.isEmpty {
            derivedLocalFacts.append("Address: \(normalizedLocalAddress)")
        }
        derivedLocalFacts.append(contentsOf: localStructuredFacts.compactMap { fact -> String? in
            let status = fact.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard ["stated", "confirmed", "sourced"].contains(status),
                  fact.key != "floor-affected",
                  normalizedLocalAddress.isEmpty || fact.key != "address"
            else { return nil }
            let label = fact.label.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = fact.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty, !value.isEmpty else { return nil }
            return "\(label): \(value)"
        })
        let normalizedLocalDescription = localDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalizedLocalDescription.isEmpty {
            derivedLocalFacts.append("Description: \(normalizedLocalDescription)")
        }
        let localFacts = serverFacts.isEmpty ? derivedLocalFacts : serverFacts
        var seen = Set<String>()
        let facts = (localFacts + additionalFacts).compactMap { value -> String? in
            let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { return nil }
            return normalized
        }
        return ResearchProjectContextDisclosure(isAssigned: true, facts: facts)
    }
}

private struct PendingResearchVisualReview: Identifiable, Equatable {
    let id = UUID()
    let originalSelection: ResearchSelectionRequest
    let review: ResearchSelectionReviewResponse
}

private struct PendingResearchDeletion: Identifiable, Equatable {
    let conversationIDs: [String]
    var id: String { conversationIDs.joined(separator: "|") }
    var isMultiple: Bool { conversationIDs.count > 1 }
}

private struct PendingResearchFeedbackReport: Identifiable, Equatable {
    let id = UUID()
    let messageID: String
}

struct ResearchRequestReconciliation {
    static func containsCompletedRequest(
        messages: [ResearchMessage],
        requestID: String,
        question: String
    ) -> Bool {
        let matching = messages.filter { $0.requestID == requestID }
        return matching.contains {
            $0.role == "user" && $0.question == question
        } && matching.contains {
            $0.role == "assistant" && $0.answer != nil
        }
    }

    static func matchesCompletedAttempt(
        messages: [ResearchMessage],
        requestID: String,
        question: String,
        priorMessageIDs: Set<String>
    ) -> Bool {
        let newMessages = messages.filter { !priorMessageIDs.contains($0.id) }
        let messagesForRequest = messages.filter { $0.requestID == requestID }

        if newMessages.contains(where: { $0.requestID != nil }) {
            let containsQuestion = messagesForRequest.contains {
                $0.role == "user" && $0.question == question
            }
            let containsAnswer = messagesForRequest.contains {
                $0.role == "assistant" && $0.answer != nil
            }
            return containsQuestion && containsAnswer
        }

        // Compatibility for conversations created before the server exposed
        // the request identifier on serialized messages.
        let containsQuestion = newMessages.contains {
            $0.role == "user" && $0.question == question
        }
        let containsAnswer = newMessages.contains {
            $0.role == "assistant" && $0.answer != nil
        }
        return containsQuestion && containsAnswer
    }
}

struct ResearchAuthoritativeConversationRecovery {
    static func conversation(
        from error: Error,
        matching conversationID: String
    ) -> ResearchConversation? {
        guard let backendError = error as? PermitextBackendHTTPError,
              let conversation = backendError.authoritativeResearchConversation,
              conversation.id == conversationID
        else { return nil }
        return conversation
    }
}

struct ResearchRequestFailurePresentation: Equatable, Codable, Sendable {
    let message: String

    static func shouldReconcileCompletion(after error: Error) -> Bool {
        // These are explicit pre-commit rejections, not lost responses. Polling
        // four times cannot recover an answer and adds twelve seconds of delay.
        let terminalCodes: Set<String> = [
            "V2_REVIEW_FAILED", "V2_INVALID_OUTPUT", "RESEARCH_V2_DISABLED", "RESEARCH_CONTEXT_CHANGED",
            "RESEARCH_VERIFICATION_FAILED", "INVALID_RESEARCH_RESPONSE", "INVALID_RESEARCH_VERIFICATION", "RESEARCH_SPEND_CAP",
            "RESEARCH_EVAL_SPEND_CAP", "RESEARCH_OFFICIAL_GUIDANCE_UNAVAILABLE",
            "RESEARCH_EVIDENCE_NOT_FOUND", "RESEARCH_EVIDENCE_REQUIRED",
            "RESEARCH_TURNS_REQUIRED", "RESEARCH_CAPACITY_REVIEW", "RESEARCH_CANCELLED"
        ]
        let code = (error as? PermitextBackendHTTPError)?.serverCode?
            .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return !terminalCodes.contains(code ?? "")
    }

    static func resolve(_ error: Error) -> ResearchRequestFailurePresentation {
        if let backendError = error as? PermitextBackendHTTPError {
            return resolve(backendError)
        }

        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return retainedQuestion(
                    "Assistant is taking longer than expected. per codes checked for a completed answer but did not find one yet."
                )
            case .notConnectedToInternet, .networkConnectionLost:
                return retainedQuestion("Assistant could not connect to the internet.")
            case .cancelled:
                return retainedQuestion("Assistant was cancelled.")
            default:
                return retainedQuestion("per codes could not reach Assistant.")
            }
        }

        return retainedQuestion("per codes could not reach Assistant.")
    }

    private static func resolve(
        _ error: PermitextBackendHTTPError
    ) -> ResearchRequestFailurePresentation {
        let code = error.serverCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let serverMessage = error.serverMessage?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let verificationCodes: Set<String> = [
            "V2_REVIEW_FAILED", "V2_INVALID_OUTPUT",
            "INVALID_RESEARCH_RESPONSE",
            "INVALID_RESEARCH_CITATION",
            "INVALID_RESEARCH_WEB_CITATION",
            "INVALID_RESEARCH_EVIDENCE_ANALYSIS",
            "INVALID_RESEARCH_VERIFICATION",
            "RESEARCH_VERIFICATION_FAILED"
        ]
        let providerCodes: Set<String> = [
            "RESEARCH_NOT_CONFIGURED",
            "RESEARCH_PROVIDER_ERROR",
            "RESEARCH_VERIFIER_ERROR",
            "RESEARCH_EVAL_SPEND_CAP",
            "TIMEOUTERROR"
        ]

        switch code {
        case "RESEARCH_INTERRUPTED":
            return retainedQuestion("Assistant was interrupted before an answer was saved.")
        case "INVALID_RESEARCH_RESPONSE":
            return retainedQuestion("Assistant could not finish generating a complete answer.")
        case "INVALID_RESEARCH_VERIFICATION":
            return retainedQuestion("Assistant could not complete its evidence check.")
        case "RESEARCH_SPEND_CAP", "RESEARCH_EVAL_SPEND_CAP":
            return retainedQuestion("Assistant stopped before another model call could exceed its spending limit.")
        case "RESEARCH_OFFICIAL_GUIDANCE_UNAVAILABLE":
            return retainedQuestion(
                "per codes could not retrieve attributable official guidance from the approved sources."
            )
        case "RESEARCH_EVIDENCE_NOT_FOUND":
            return retainedQuestion(
                serverMessage ?? "per codes could not locate enacted text in the current authorized corpus for this question. Try a more specific code topic or citation."
            )
        case "RESEARCH_EVIDENCE_REQUIRED", "RESEARCH_SOURCE_CHANGED", "RESEARCH_REFUSAL":
            return retainedQuestion(serverMessage ?? "Assistant needs updated enacted evidence before it can answer.")
        case "RESEARCH_CAPACITY_REVIEW":
            return retainedQuestion(serverMessage ?? "Assistant is temporarily unavailable while account capacity is reviewed.")
        case "RESEARCH_TURNS_REQUIRED":
            return ResearchRequestFailurePresentation(
                message: "You have used this month's included Assistant turns. Buy more turns to continue; your question is still here."
            )
        case "RESEARCH_CANCELLED":
            return retainedQuestion("Assistant was cancelled.")
        case let value? where verificationCodes.contains(value):
            return retainedQuestion(
                "per codes could not confirm that the draft answer was supported by the cited sources, so it has not shown the draft. This does not mean your question cannot be answered. Try asking about one specific provision, or open the relevant code passage and ask from there."
            )
        case let value? where providerCodes.contains(value):
            return retainedQuestion("Assistant is temporarily unavailable.")
        default:
            break
        }

        if error.isAuthenticationFailure {
            return retainedQuestion("Your per codes session no longer has access to Assistant. Sign in again and retry.")
        }

        if error.statusCode == 502,
           serverMessage?.localizedCaseInsensitiveContains("verified") == true {
            return retainedQuestion(
                "per codes could not confirm that the draft answer was supported by the cited sources, so it has not shown the draft. This does not mean your question cannot be answered. Try asking about one specific provision, or open the relevant code passage and ask from there."
            )
        }

        if let statusCode = error.statusCode, statusCode >= 500 {
            return retainedQuestion("Assistant is temporarily unavailable.")
        }

        if let serverMessage, !serverMessage.isEmpty {
            return retainedQuestion(serverMessage)
        }

        return retainedQuestion("per codes could not reach Assistant.")
    }

    private static func retainedQuestion(_ explanation: String) -> ResearchRequestFailurePresentation {
        let normalized = explanation.trimmingCharacters(in: .whitespacesAndNewlines)
        let punctuation = normalized.last.map { ".!?".contains($0) } == true ? "" : "."
        return ResearchRequestFailurePresentation(
            message: "\(normalized)\(punctuation) Your question is still here."
        )
    }
}

struct ResearchView: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    private let cacheDirectoryURL: URL?
    private let projectFolderID: Int64?

    init(projectFolderID: Int64? = nil, cacheDirectoryURL: URL? = nil) {
        self.projectFolderID = projectFolderID
        self.cacheDirectoryURL = cacheDirectoryURL
    }

    var body: some View {
        ResearchSessionView(owner: library.privateRequestIdentity, projectFolderID: projectFolderID,
                            scopedProjectID: projectFolderID.flatMap { library.backendProjectID(for: $0) },
                            projectSessionID: library.projectWorkspaceSessionID,
                            cacheDirectoryURL: cacheDirectoryURL)
            .id("\(library.privateSessionID):\(projectFolderID == nil ? "all" : library.projectWorkspaceSessionID.uuidString)")
    }
}

private struct ResearchSessionView: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.floatingNavigationClearance) private var floatingNavigationClearance
    @Environment(\.tabNavigationHorizontalInset) private var tabNavigationHorizontalInset
    @Environment(\.purchase) private var purchase
    @Environment(\.scenePhase) private var scenePhase
    @State private var summaries: [ResearchConversationSummary] = []
    @State private var historyPreviews: [String: String] = [:]
    @State private var historyPreviewRevisions: [String: String] = [:]
    @State private var historyNextCursor: String?
    @State private var historyHasMore = false
    @State private var historyLegacySummaries: [ResearchConversationSummary]?
    @State private var isLoadingMoreHistory = false
    @State private var historyLoadedFilterKey: String?
    @State private var historyNetworkFilterKey: String?
    @State private var preparedAllowanceSession: UUID?
    @State private var conversation: ResearchConversation?
    private struct FactReply: Identifiable {
        let id = UUID()
        let fact: String
        let originalQuestion: String
    }
    @State private var factReply: FactReply?
    @State private var factResponse = ""
    @State private var question = ""
    @FocusState private var isComposerFocused: Bool
    private enum ConversationScrollTarget: Equatable {
        case question(String)
        case answer(String, openingID: UUID? = nil)

        // Only an explicit jump from Notes needs extra space to pin a short answer at the top.
        var linkedAnswerID: String? {
            if case .answer(let id, .some) = self { return id }
            return nil
        }
    }
    @State private var conversationScrollTarget: ConversationScrollTarget?
    @State private var conversationViewportHeight: CGFloat = 0
    @State private var composerHeight: CGFloat = CodeScreenMetrics.bottomControlHeight + CodeScreenMetrics.sectionSpacingBelowEyebrow
    @State private var isLoadingHistory = true
    @State private var isLoadingConversation = false
    @State private var offlineHistoryPage: [ResearchConversationSummary] = []
    @State private var historyLoadID: UUID?
    @State private var conversationLoadID: UUID?
    @State private var conversationPublicationID = UUID()
    @State private var isCreatingConversation = false
    @State private var openingSelectionConversationID: String?
    @State private var isConsumingPendingSelection = false
    @State private var retainingInterruptedIdentities: [NativeResearchRequestIdentity] = []
    @State private var isSending = false
    @State private var activeResearchRequestTask: Task<Void, Never>?
    @State private var pendingQuestionAttempt: ResearchQuestionAttempt?
    @State private var pendingDisclosureAttempt: ResearchQuestionAttempt?
    @State private var failedQuestionAttempt: ResearchQuestionAttempt?
    @State private var errorMessage: String?
    @State private var historyErrorMessage: String?
    @State private var questionErrorMessage: String?
    @State private var passagePicker: AssistantPassageMode?
    @State private var showingAttachments = false
    @State private var sentReview: SentReview?
    @State private var stagedPhotos: [AssistantPhoto] = []
    @State private var pickingPhotos = false
    @State private var takingPhoto = false
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var importingPhotos = false
    @State private var photoError: String?
    @State private var stagedNotes: [AssistantNoteAttachment] = []
    @State private var stagedPassages: [AssistantPassage] = []
    @State private var attachingPassage = false
    @State private var pendingVisualReview: PendingResearchVisualReview?
    @State private var showingRename = false
    @State private var draftTitle = ""
    @State private var pendingHistoryPins: [String: Bool] = [:]
    @State private var renameConversationID: String?
    @State private var isUpdatingProjectContext = false
    @State private var pendingAssignmentProjectID: String?
    @State private var showingAssignmentConfirmation = false
    @State private var showingProjectCreator = false
    @State private var pendingDeletion: PendingResearchDeletion?
    @State private var isSelectingHistory = false
    @State private var selectedHistoryIDs: Set<String> = []
    @State private var isDeletingHistoryBatch = false
    @State private var deletingConversationID: String?
    @State private var showingSettings = false
    @State private var recoverySettingsSection: SettingsSection = .account
    @State private var isRefreshingSources = false
    @State private var isConfirmingProjectContext = false
    @State private var pendingFeedbackReport: PendingResearchFeedbackReport?
    @State private var pendingNotebookHandoff: ResearchNotebookHandoff?
    @State private var savedAnswerDestination: CodeLibraryViewModel.NotebookCardOpening?
    @State private var citationRequest: CitationRequest?
    @State private var citationPreview: CitationPreview?
    @State private var pendingCitationReader: (SearchReaderRoute, BrowserContextID, CodeLibraryViewModel.CodeSourceNavigationContext)?
    @State private var inlineCitationRequestID: UUID?
    @State private var citationSourcePrompt: CitationSourcePrompt?
    @State private var feedbackMessageID: String?
    @State private var isVisible = false
    private let cache: ProjectHubOfflineCache
    private let owner: NativePrivateRequestIdentity?
    private let projectFolderID: Int64?
    private let scopedProjectID: String?
    private let projectSessionID: UUID

    private struct CitationRequest: Identifiable {
        let id = UUID()
        let route: SearchReaderRoute
        var excerpts: [String] = []
        var isInline = false
    }

    private struct CitationPreview: Identifiable {
        let id: UUID
        let prepared: PreparedSearchReaderDestination
        let excerpts: [String]
        let isInline: Bool
    }

    private struct CitationSourcePrompt {
        let request: CitationRequest
        let target: ActiveCodeSourceNavigationTarget
        let context: CodeLibraryViewModel.CodeSourceNavigationContext
    }

    init(owner: NativePrivateRequestIdentity?, projectFolderID: Int64?, scopedProjectID: String?, projectSessionID: UUID, cacheDirectoryURL: URL? = nil) {
        self.owner = owner
        self.projectFolderID = projectFolderID
        self.scopedProjectID = scopedProjectID
        self.projectSessionID = projectSessionID
        cache = ProjectHubOfflineCache(directoryURL: cacheDirectoryURL)
    }

    var body: some View {
        chatWorkspace
            .background {
                TabBarReselectListener(selectedIconColor: nil, onReselect: researchTabReselectAction)
            }
            .sheet(item: $citationPreview, onDismiss: finishCitationHandoff) { preview in
                PreparedPassagePreview(prepared: preview.prepared, library: library, selectedExcerpts: preview.excerpts,
                    onOpen: { route, destination in
                        guard let context = library.captureCodeSourceNavigationContext() else { return }
                        pendingCitationReader = (route, destination, context)
                        citationPreview = nil
                    })
                    .environment(\.isCitationReader, preview.isInline)
            }
            .alert("Enable this code source?", isPresented: Binding(
                get: { citationSourcePrompt != nil },
                set: { if !$0 { citationSourcePrompt = nil } }
            ), presenting: citationSourcePrompt) { prompt in
                Button("Enable and open") {
                    guard isCurrentOwner,
                          library.enableCodeSourceForNavigation(source: prompt.target.source, context: prompt.context) else { return }
                    citationRequest = prompt.request
                }
                Button("Cancel", role: .cancel) {}
            } message: { prompt in
                Text("This passage belongs to a code source you turned off (\(NativeReaderEditionLabel.label(for: prompt.target.source.canonicalEdition))). Enable it to open the cited edition.")
            }
            .task(id: citationRequest?.id) {
                if let citationRequest { await prepareCitationPreview(citationRequest) }
            }
            .sheet(item: $pendingVisualReview) { pending in
                ResearchVisualReviewSheet(
                    review: pending.review,
                    onCancel: { cancelVisualReview(pending) },
                    onConfirm: { sourceIDs in
                        Task { await confirmVisualReview(pending, sourceIDs: sourceIDs) }
                    }
                )
            }
            .sheet(item: $pendingDisclosureAttempt) { attempt in
                ResearchDisclosureAcknowledgementSheet(
                    onCancel: { pendingDisclosureAttempt = nil },
                    onContinue: {
                        guard isCurrentOwner else { return }
                        ResearchDisclosureGate.acknowledge(
                            accountID: library.signedInAccount?.appUserID
                        )
                        pendingDisclosureAttempt = nil
                        startQuestionRequest(attempt)
                    }
                )
            }
            .sheet(item: $pendingFeedbackReport) { report in
                ResearchFeedbackSheet(
                    existingFeedback: conversation?.messages.first(where: { $0.id == report.messageID })?.feedback,
                    onCancel: { pendingFeedbackReport = nil },
                    onSubmit: { category, comment, usefulness, checking, reference in
                        pendingFeedbackReport = nil
                        Task { await saveFeedback(messageID: report.messageID, category: category, comment: comment, usefulness: usefulness, outsideChecking: checking, supportingReference: reference) }
                    }
                )
            }
            .permitextAccountSheet(isPresented: $showingSettings) {
                PermitextAccountEntryView(initialSection: recoverySettingsSection)
                    .environmentObject(library)
            }
            .sheet(item: $factReply) { reply in
                let response = factResponse.trimmingCharacters(in: .whitespacesAndNewlines)
                let context = reply.originalQuestion.isEmpty ? "" : "Regarding the earlier question: \(reply.originalQuestion)"
                let addition = [context, "Requested fact: \(reply.fact)", "My response: \(response)"]
                    .filter { !$0.isEmpty }.joined(separator: "\n")
                let draft = [question, addition].filter { !$0.isEmpty }.joined(separator: "\n\n")
                NavigationStack {
                    Form {
                        Section("Requested fact") { Text(reply.fact) }
                        Section("Your reply") { TextField("What do you know?", text: $factResponse, axis: .vertical) }
                        if draft.utf16.count > 2000 { Text("Shorten the reply or message to fit 2,000 characters.") }
                    }
                    .navigationTitle("Reply to fact")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { factReply = nil } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Add to draft") {
                                question = draft
                                persistComposerDraft(draft)
                                factReply = nil
                            }.disabled(response.isEmpty || draft.utf16.count > 2000 || researchSendIsBlocked || isSending)
                        }
                    }
                }
            }
            .sheet(item: $pendingNotebookHandoff, onDismiss: finishNotebookHandoff) { handoff in
                NotebookSourceHandoffSheet(handoff: handoff, owner: owner) { cardID in
                    savedAnswerDestination = .init(projectID: handoff.projectID, cardID: cardID)
                }
                .environmentObject(library)
            }
            .sheet(isPresented: $showingProjectCreator) {
                FolderEditorSheet(
                    existing: nil,
                    defaultFolderType: .project,
                    onSave: { name, address, description, structuredFacts, colorHex, folderType in
                        guard let newProject = library.createFolder(
                            name: name,
                            address: address,
                            description: description,
                            structuredFacts: structuredFacts,
                            colorHex: colorHex,
                            folderType: folderType
                        ), let projectID = library.backendProjectID(for: newProject.id)
                        else { return }

                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            requestAssignment(projectID)
                        }
                    },
                    onDelete: {}
                )
                .environmentObject(library)
            }
            .alert("Rename conversation", isPresented: $showingRename) {
                TextField("Conversation title", text: $draftTitle)
                Button("Cancel", role: .cancel) { renameConversationID = nil }
                Button("Save") {
                    guard let id = renameConversationID else { return }
                    let title = normalizedRenameTitle
                    renameConversationID = nil
                    Task { await renameConversation(id: id, title: title) }
                }
                .disabled(normalizedRenameTitle.isEmpty || normalizedRenameTitle.utf16.count > 120)
            }
            .confirmationDialog(
                "Move this conversation?",
                isPresented: $showingAssignmentConfirmation,
                titleVisibility: .visible
            ) {
                Button("Move Conversation") {
                    Task { await assignConversation(projectID: pendingAssignmentProjectID, confirmed: true) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Assistant will use the destination Project’s current facts for future answers. Existing answers keep their original evidence and context.")
            }
            .alert(
                pendingDeletion?.isMultiple == true ? "Delete selected conversations?" : "Delete conversation?",
                isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { if !$0 { pendingDeletion = nil } }
                ),
                presenting: pendingDeletion
            ) { pending in
                Button(pending.isMultiple ? "Delete \(pending.conversationIDs.count) Conversations" : "Delete Conversation", role: .destructive) {
                    pendingDeletion = nil
                    Task {
                        if isSelectingHistory {
                            await deleteSelectedConversations(ids: pending.conversationIDs)
                        } else if let id = pending.conversationIDs.first {
                            await deleteConversation(id: id)
                        }
                    }
                }
                Button("Cancel", role: .cancel) {
                    pendingDeletion = nil
                }
            } message: { _ in
                Text("This cannot be undone.")
            }
            .task(id: "\(library.privateSessionID):\(library.hasResearchAccess)") {
                guard isCurrentOwner else { return }
                // Restore the selected conversation immediately; billing metadata
                // and history are independent reads, not prerequisites for reading.
                async let allowance: Void = prepareResearchAllowanceIfNeeded()
                if library.pendingResearchSelections.isEmpty {
                    await openActiveConversationIfNeeded()
                } else {
                    // Adding evidence returns the updated conversation, so do not
                    // wait for a redundant fetch of the previous version first.
                    if question.isEmpty, let identity = requestIdentity(), let id = identity.conversationID,
                       let saved = try? ResearchComposerDraftCache.load(
                        cache: cache, accountID: identity.account.accountID, conversationID: id
                       ) { question = saved }
                    await consumePendingSelectionIfNeeded()
                    guard isCurrentOwner, !Task.isCancelled else { return }
                    await openActiveConversationIfNeeded()
                }
                await allowance
            }
            .task(id: offlineHistoryPage, priority: .background) {
                await prepareOfflineHistory(offlineHistoryPage)
            }
            .onChange(of: library.activeResearchConversationID) { previousID, id in
                guard isCurrentOwner else { return }
                // A fast attachment may already have installed its Calculator
                // question or queued the next visual by this render pass.
                let openingSelection = id != nil && id == openingSelectionConversationID
                openingSelectionConversationID = nil
                clearCitationPreview()
                if id != nil {
                    finishSelectingHistory()
                    library.researchHistoryIsPresented = false
                }
                passagePicker = nil
                stagedPhotos = []
                photoSelection = []
                takingPhoto = false
                pickingPhotos = false
                stagedNotes = []
                stagedPassages = []
                if conversation?.id != id { conversation = nil }
                conversationLoadID = nil
                isLoadingConversation = false
                activeResearchRequestTask?.cancel()
                activeResearchRequestTask = nil
                pendingQuestionAttempt = nil
                pendingDisclosureAttempt = nil
                failedQuestionAttempt = nil
                pendingFeedbackReport = nil
                factReply = nil
                pendingNotebookHandoff = nil
                if !openingSelection { pendingVisualReview = nil }
                pendingDeletion = nil
                showingRename = false
                renameConversationID = nil
                isUpdatingProjectContext = false
                showingAssignmentConfirmation = false
                if !openingSelection && !openingNewReaderChat { isComposerFocused = false }
                conversationScrollTarget = nil
                if !openingSelection { question = "" }
                draftTitle = ""
                errorMessage = nil
                questionErrorMessage = nil
                isSending = false
                isRefreshingSources = false
                isConfirmingProjectContext = false
                feedbackMessageID = nil
                if deletingConversationID != previousID { deletingConversationID = nil }
                Task { await openActiveConversationIfNeeded() }
            }
            .onChange(of: historyFilterKey) { selectedHistoryIDs = [] }
            .onChange(of: library.pendingResearchSelections) { _, selections in
                guard !selections.isEmpty else { return }
                Task { await consumePendingSelectionIfNeeded() }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, isVisible else { return }
                Task { await refreshFromWeb() }
            }
            .onAppear { isVisible = true }
            .onDisappear {
                isVisible = false
                isComposerFocused = false
            }
            .onChange(of: library.selectedTab) { _, tab in
                if tab != .research { clearCitationPreview() }
            }
            .onChange(of: library.researchHistoryIsPresented) { _, presented in
                if presented {
                    clearCitationPreview()
                    conversationScrollTarget = nil
                }
            }
    }

    // Let messages scroll under the glass. Reserve space inside the pushed
    // scroll view so the last message can still rest above the controls.
    private var chatWorkspace: some View {
        researchNavigation.overlay(alignment: .bottom) {
            // Keep the same field mounted while Reader review becomes a chat.
            if openingNewReaderChat || conversationRoute.wrappedValue != nil {
                researchComposer
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        composerHeight = height
                    }
                    .padding(.bottom, floatingNavigationClearance)
                    .onChange(of: openingNewReaderChat, initial: true) {
                        if openingNewReaderChat && library.selectedTab == .research {
                            isComposerFocused = true
                        }
                    }
            }
        }
    }

    private var researchNavigation: some View {
        NavigationStack {
            Group {
                if openingReaderPassages {
                    VStack(spacing: 12) {
                        ProgressView("Adding Reader selection…")
                            .accessibilityIdentifier("research-opening-passages")
                        if let first = library.pendingResearchSelections.first, !first.selectedText.isEmpty {
                            Text(first.selectedText).lineLimit(3).foregroundStyle(.secondary)
                                .codeTabAlignedHorizontalPadding()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if canPresentResearch {
                    historyView
                } else {
                    researchAccessScreen
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, CodeScreenMetrics.scrollMeasuredTitleTopPadding)
            .background(CodeAppBackdrop(accent: Color.appChrome).ignoresSafeArea())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if showsHistorySelectionToolbar {
                    ListSelectionToolbar(
                        selectedCount: selectedVisibleHistory.count,
                        availableCount: visibleHistory.count,
                        isBusy: isDeletingHistoryBatch,
                        cancel: finishSelectingHistory,
                        selectAll: { selectedHistoryIDs = Set(visibleHistory.map(\.id)) },
                        deselectAll: { selectedHistoryIDs = [] }
                    ) {
                        Button(role: .destructive, action: requestSelectedDeletion) {
                            ToolbarActionIcon(systemImage: "trash")
                        }
                        .accessibilityLabel("Delete selected conversations")
                    }
                } else {
                    CodeMainScreenToolbarTitle(title: "Assistant", alignment: .center)
                    if canPresentResearch && !openingReaderPassages {
                        IconToolbarGroup { researchHistoryActions }
                    }
                }
            }
            .navigationDestination(item: conversationRoute) { id in
                Group {
                    if let conversation = currentConversation, conversation.id == id {
                        conversationView(conversation)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, CodeScreenMetrics.scrollMeasuredTitleTopPadding)
                .background(CodeAppBackdrop(accent: Color.appChrome).ignoresSafeArea())
                .navigationBarBackButtonHidden()
                .toolbar(.hidden, for: .navigationBar)
                .background { DetailNavigationOpening() }
                .background { DetailBackSwipe(usesSlideFade: true, onBack: closeConversation) }
            }
        }
    }

    @ViewBuilder
    private var researchAccessScreen: some View {
        if library.defersEntitlementPresentation {
            NativeEntitlementStatusView().padding(24)
        } else if library.signedInAccount == nil {
            researchAccessRecovery(
                title: "Assistant requires Pro",
                description: pendingSelectionRecoveryDescription(
                    fallback: "Sign in and upgrade to Pro to use Assistant. Code reading and search remain free."
                ),
                buttonTitle: "Open Account",
                section: .account
            )
        } else {
            researchAccessRecovery(
                title: "Assistant requires Pro",
                description: pendingSelectionRecoveryDescription(
                    fallback: "Upgrade to Pro to use Assistant. Code reading and search remain free."
                ),
                buttonTitle: "View Plans",
                section: .plan
            )
        }
    }

    private var openingNewReaderChat: Bool {
        openingReaderPassages && library.activeResearchConversationID == nil
    }

    private var openingReaderPassages: Bool {
        canPresentResearch && isCurrentOwner && !library.pendingResearchSelections.isEmpty &&
            currentConversation == nil && (errorMessage == nil || isConsumingPendingSelection)
    }

    private var canPresentResearch: Bool {
        !library.defersEntitlementPresentation && library.signedInAccount != nil && library.hasResearchAccess
    }

    private var currentConversation: ResearchConversation? {
        guard canPresentResearch, isCurrentOwner, let conversation,
              conversation.id == library.activeResearchConversationID,
              acceptsConversation(conversation) else { return nil }
        return conversation
    }

    private var conversationRoute: Binding<String?> {
        Binding(
            get: { library.researchHistoryIsPresented ? nil : currentConversation?.id },
            set: { id in
                if id == nil, currentConversation != nil { library.researchHistoryIsPresented = true }
            }
        )
    }

    private var researchTabReselectAction: () -> Void {
        let conversationID = currentConversation?.id
        let wasShowingConversation = conversationRoute.wrappedValue != nil
        return {
            guard let conversationID, currentConversation?.id == conversationID else { return }
            // UIKit can pop the navigation stack before delivering the tap callback.
            if !wasShowingConversation {
                finishSelectingHistory()
                DetailOpeningMotion.open { library.researchHistoryIsPresented = false }
            } else {
                library.researchHistoryIsPresented = true
            }
        }
    }

    private var showsHistorySelectionToolbar: Bool {
        isSelectingHistory && canPresentResearch
    }

    private var visibleHistory: [ResearchConversationSummary] {
        NativeResearchHistory.filtered(summaries, query: "", projectID: historyProjectID)
    }

    private var selectedVisibleHistory: [ResearchConversationSummary] {
        visibleHistory.filter { selectedHistoryIDs.contains($0.id) }
    }

    private func researchAccessRecovery(
        title: String,
        description: String,
        buttonTitle: String,
        section: SettingsSection
    ) -> some View {
        VStack(spacing: 14) {
            Image("Astroid")
                .resizable()
                .scaledToFit()
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(description)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text("AI-assisted—not an official interpretation.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("research-access-trust-boundary")
            Button {
                recoverySettingsSection = section
                showingSettings = true
            } label: {
                Text(buttonTitle)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .background(Color.primary, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("research-recovery-action")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func pendingSelectionRecoveryDescription(fallback: String) -> String {
        guard !library.pendingResearchSelections.isEmpty else { return fallback }
        return "Your selected Reader passage is kept. \(fallback)"
    }

    @ViewBuilder
    private var researchHistoryActions: some View {
        if !visibleHistory.isEmpty {
            ListSelectButton(title: "Select conversations") {
                ListSelectionMotion.run(reduceMotion: reduceMotion) { isSelectingHistory = true }
            }
        }
        Button {
            Task { await createConversation(selections: []) }
        } label: {
            ToolbarActionIcon(systemImage: "plus")
        }
        .accessibilityLabel("New conversation")
        .tint(Color.appChrome)
        .disabled(isCreatingConversation)
    }

    private func finishNotebookHandoff() {
        guard let destination = savedAnswerDestination else { return }
        savedAnswerDestination = nil
        guard isCurrentOwner, library.selectedTab == .research else { return }
        library.openNotebookCardInNotes(destination.cardID, projectID: destination.projectID)
    }

    private func finishCitationHandoff() {
        guard let (route, destination, context) = pendingCitationReader else { return }
        pendingCitationReader = nil
        guard isCurrentOwner, library.captureCodeSourceNavigationContext() == context else { return }
        NativeReaderHandoff.shared.open(route, in: destination, library: library)
    }

    private func researchConversationMenu(_ conversation: ResearchConversation) -> some View {
        Menu {
            if library.previousVisit?.destination == .research {
                Button("Assistant history", systemImage: "clock") {
                    library.endVisits()
                    closeConversation()
                }
            }
            if projectFolderID == nil {
                Menu {
                    Button("Unassigned") { requestAssignment(nil) }
                    ForEach(library.folders.filter { $0.folderType == .project }) { folder in
                        if let projectID = library.backendProjectID(for: folder.id) {
                            Button(folder.name) { requestAssignment(projectID) }
                        }
                    }
                    Divider()
                    Button("New Project…", systemImage: "folder.badge.plus") {
                        if library.hasProjectAccess {
                            showingProjectCreator = true
                        } else {
                            library.requireProjectAccess()
                        }
                    }
                } label: {
                    Label("Project", systemImage: "folder")
                }
                .accessibilityLabel("Project context: \(projectName(for: conversation.primaryProjectID))")
                .accessibilityIdentifier("research-project-context-menu")
            }
        } label: {
            ToolbarActionIcon(systemImage: "ellipsis")
        }
        .disabled(isUpdatingProjectContext)
        .accessibilityLabel("Assistant actions")
        .foregroundStyle(Color.appChrome)
    }

    private var researchHistoryBackButton: some View {
        Button(action: closeConversation) {
            ToolbarActionIcon(systemImage: "chevron.left")
        }
        .foregroundStyle(Color.appChrome)
        .buttonStyle(.plain)
        .codeLiquidGlassCircle()
        .accessibilityLabel("Assistant history")
    }

    private func closeConversation() {
        library.activeResearchConversationID = nil
        conversation = nil
        failedQuestionAttempt = nil
        questionErrorMessage = nil
    }

    private func researchConversationHeader(_ conversation: ResearchConversation) -> some View {
        HStack {
            if library.previousVisit?.destination == .research {
                WorkspaceBackButton(library: library).codeLiquidGlassCircle()
            } else {
                researchHistoryBackButton
            }
            Spacer(minLength: 0)
            if projectFolderID == nil || library.previousVisit?.destination == .research {
                researchConversationMenu(conversation).codeLiquidGlassCircle()
            }
        }
        .padding(.horizontal, CodeScreenMetrics.screenHorizontalPadding)
        .padding(.top, CodeScreenMetrics.fullScreenToolbarTopPadding)
        .padding(.bottom, CodeScreenMetrics.contentSpacingBelowTitle)
    }

    private func loadHistoryPreview(_ summary: ResearchConversationSummary) async {
        guard isCurrentOwner, let owner,
              historyPreviewRevisions[summary.id] != summary.updatedAt else { return }
        let cache = cache
        let work = Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return nil as String? }
            let cached = try? ResearchConversationCacheLifecycle.load(
                ResearchConversation.self, cache: cache,
                accountID: owner.accountID, conversationID: summary.id
            )
            let answer = cached?.value.messages.last(where: { $0.answer != nil })?.answer
            let answerText = answer?.answerText?.trimmingCharacters(in: .whitespacesAndNewlines)
            let preview = answerText?.isEmpty == false ? answerText : (answer?.conclusion ?? summary.starterQuestion)
            guard let preview, !Task.isCancelled else { return nil }
            // A three-line history preview never needs to parse an entire answer.
            let bounded = String(preview.prefix(1_200))
            let text = (try? AttributedString(markdown: bounded)).map { String($0.characters) } ?? bounded
            return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let preview = await withTaskCancellationHandler {
            await work.value
        } onCancel: { work.cancel() }
        guard isCurrentOwner, !Task.isCancelled,
              summaries.contains(where: { $0.id == summary.id && $0.updatedAt == summary.updatedAt }) else { return }
        historyPreviews[summary.id] = preview
        historyPreviewRevisions[summary.id] = summary.updatedAt
    }

    private var historyView: some View {
        let orderedSummaries = ResearchHistoryPresentation.ordered(
            ResearchHistoryPresentation.applyingPins(pendingHistoryPins, to: visibleHistory)
        )
        let groups = ResearchHistoryPresentation.GroupLabels()
        let rowInset = CodeScreenMetrics.bottomControlHorizontalPadding - tabNavigationHorizontalInset
        return List {
            if projectFolderID == nil {
                historyProjectFilter
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if let message = errorMessage ?? historyErrorMessage {
                statusMessage(message)
                    .listRowBackground(Color.clear)
                if errorMessage != nil, !library.pendingResearchSelections.isEmpty {
                    Button("Retry adding selection") { Task { await consumePendingSelectionIfNeeded() } }
                        .listRowBackground(Color.clear)
                }
                if historyErrorMessage != nil {
                    Button("Retry history") { Task { await loadHistory(forceNetwork: true) } }
                        .listRowBackground(Color.clear)
                }
            }

            if orderedSummaries.isEmpty, !isLoading, errorMessage == nil, historyErrorMessage == nil,
               projectFolderID != nil || historyProjectID == nil {
                EmptyWorkspaceAction(title: "No conversations yet", actionTitle: "Ask a question") {
                    Task { await createConversation(selections: []) }
                }
                .disabled(isCreatingConversation)
                .padding(.top, 70)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if projectFolderID == nil, historyProjectID != nil, orderedSummaries.isEmpty,
               !isLoading, errorMessage == nil, historyErrorMessage == nil {
                ContentUnavailableView("No matching conversations", image: "Astroid")
                    .padding(.top, 70)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            ForEach(Array(orderedSummaries.enumerated()), id: \.element.id) { index, item in
                let group = groups.label(for: item)
                if index == 0 || group != groups.label(for: orderedSummaries[index - 1]) {
                    HistoryListGroupLabel(title: group, first: index == 0, horizontalInset: rowInset)
                }
                let title = library.displayedResearchTitle(id: item.id, summary: item) ?? item.displayTitle
                HistoryListRow(title: title, horizontalInset: rowInset,
                    isSelected: isSelectingHistory ? selectedHistoryIDs.contains(item.id) : nil,
                    identifier: "research-history-row") {
                    if isSelectingHistory {
                        if selectedHistoryIDs.contains(item.id) { selectedHistoryIDs.remove(item.id) }
                        else { selectedHistoryIDs.insert(item.id) }
                    } else {
                        DetailOpeningMotion.open {
                            library.researchHistoryIsPresented = false
                            library.activeResearchConversationID = item.id
                        }
                    }
                } options: {
                    if !isSelectingHistory {
                        Menu {
                            Button("Rename", systemImage: "pencil") {
                                renameConversationID = item.id
                                draftTitle = title
                                showingRename = true
                            }
                            .disabled(library.isRenamingResearchConversation(item.id))
                            Button(item.isPinned == true ? "Unpin" : "Pin", systemImage: item.isPinned == true ? "pin.slash" : "pin") {
                                Task { await pinConversation(id: item.id, isPinned: item.isPinned != true) }
                            }
                            .disabled(pendingHistoryPins[item.id] != nil || isSending)
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                requestDeletion(id: item.id)
                            }
                            .disabled(deletingConversationID != nil || isSending || isDeletingHistoryBatch)
                        } label: {
                            HistoryListOptionsIcon()
                        }
                        .accessibilityLabel("Options for \(title)")
                        .accessibilityIdentifier("research-history-options-\(item.id)")
                    }
                }
                .disabled(deletingConversationID == item.id || isDeletingHistoryBatch || isSending)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if !isSelectingHistory {
                        Button(role: .destructive) {
                            requestDeletion(id: item.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .tint(.red)
                        .accessibilityLabel("Delete")
                    }
                }
            }
            if historyHasMore && historyLoadedFilterKey == historyFilterKey {
                Button {
                    Task { await loadMoreHistory() }
                } label: {
                    HStack {
                        Text("Load older conversations")
                        if isLoadingMoreHistory { ProgressView() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(isLoadingHistory || isLoadingMoreHistory)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("research-history-load-more")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .codeNavigationTopScrollEdge()
        .accessibilityIdentifier("research-history-list")
        .contentMargins(.top, CodeScreenMetrics.contentSpacingBelowTitle, for: .scrollContent)
        .contentMargins(.bottom, floatingNavigationClearance, for: .scrollContent)
        .refreshable { await loadHistory(forceNetwork: true) }
        .task(id: visibleHistoryKey) {
            guard let key = visibleHistoryKey else { return }
            await refreshVisibleHistory()
            while !Task.isCancelled, library.isNetworkAvailable {
                do { try await Task.sleep(for: .seconds(max(30, ActivitySyncGate.interval - 60))) }
                catch { return }
                guard !Task.isCancelled, visibleHistoryKey == key else { return }
                if ActivitySyncGate.interval > 0 { await refreshVisibleHistory() }
            }
        }
    }

    private var visibleHistoryKey: String? {
        guard scenePhase == .active, library.selectedTab == .research,
              isCurrentOwner, canPresentResearch, conversationRoute.wrappedValue == nil,
              !openingReaderPassages else { return nil }
        return "\(historyFilterKey):\(library.isNetworkAvailable)"
    }

    private var historyProjectID: String? {
        if projectFolderID != nil { return scopedProjectID ?? "" }
        return library.researchHistoryProjectFilter == "all" ? nil : library.researchHistoryProjectFilter == "unassigned" ? "" : library.researchHistoryProjectFilter
    }

    private var historyFilterKey: String {
        "\(historyProjectID?.utf8.count ?? 0):\(historyProjectID ?? "all")"
    }

    private var historyProjectFilter: some View {
        Menu {
            Picker("Project", selection: $library.researchHistoryProjectFilter) {
                Text("All Projects").tag("all")
                Text("Unassigned").tag("unassigned")
                ForEach(library.folders.filter { $0.folderType == .project }) { project in
                    if let id = library.backendProjectID(for: project.id) {
                        Text(project.name).tag(id)
                    }
                }
            }
        } label: {
            Label(historyProjectID == nil ? "All Projects" : historyProjectID == "" ? "Unassigned" : library.folder(forBackendProjectID: historyProjectID ?? "")?.name ?? "Project", systemImage: "line.3.horizontal.decrease")
                .font(.subheadline)
                .frame(minHeight: 44)
        }
        .accessibilityIdentifier("research-history-project-filter")
    }

    private func conversationView(_ conversation: ResearchConversation) -> some View {
        let visibleMessages = conversation.messages.filter { pendingQuestionAttempt == nil || $0.requestID != pendingQuestionAttempt?.id }
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if let errorMessage { statusMessage(errorMessage) }
                    if conversation.sourceStatus == "changed" {
                        changedSourceWarning(conversation)
                    }
                    if conversation.projectContextReviewRequired {
                        projectContextWarning(conversation)
                    }
                    if conversation.sources.contains(where: { $0.kind == "selection" }) {
                        evidenceSummary(conversation.sources)
                    }
                    ForEach(visibleMessages) { message in
                        messageView(message, sources: conversation.sources)
                            .frame(minHeight: conversationScrollTarget?.linkedAnswerID == message.id && message.id == visibleMessages.last?.id
                                ? max(0, conversationViewportHeight - composerHeight - floatingNavigationClearance) : nil, alignment: .topLeading)
                            .id(message.id)
                    }
                    if let pendingQuestionAttempt {
                        pendingQuestionView(pendingQuestionAttempt)
                            .id("pending:\(pendingQuestionAttempt.id)")
                    } else if let failedQuestionAttempt, !conversation.messages.contains(where: { $0.requestID == failedQuestionAttempt.id && $0.role == "user" }) {
                        failedQuestionView(failedQuestionAttempt)
                            .id("failed:\(failedQuestionAttempt.id)")
                        if let questionErrorMessage {
                            statusMessage(questionErrorMessage)
                                .id("failed-message:\(failedQuestionAttempt.id)")
                        }
                        if library.researchTurnAllowance?.purchaseRequired == true {
                            researchTurnRecoveryView
                                .id("research-turn-recovery:\(failedQuestionAttempt.id)")
                        }
                    }
                    if conversation.messages.isEmpty,
                       pendingQuestionAttempt == nil,
                       failedQuestionAttempt == nil {
                        Text("Ask a question")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .padding(.top, 36)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
                .padding(.top, CodeScreenMetrics.mainHeaderTopPadding)
                .codeTabAlignedHorizontalPadding()
                .padding(.bottom, CodeScreenMetrics.contentSpacingBelowTitle)
            }
            .contentMargins(.bottom, composerHeight + floatingNavigationClearance, for: .scrollContent)
            .defaultScrollAnchor(visibleMessages.isEmpty ? .top : .bottom)
            .scrollIndicators(.hidden, axes: .vertical)
            .scrollDismissesKeyboard(.interactively)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { isComposerFocused = false })
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                conversationViewportHeight = height
            }
            .codeTransparentBottomScrollEdge()
            .codePinnedTopBar { researchConversationHeader(conversation) }
            .workspaceBackSwipe(library, enabled: library.previousVisit?.destination == .research)
            .onChange(of: pendingQuestionAttempt?.id) { _, id in
                if let id { conversationScrollTarget = .question("pending:\(id)") }
            }
            .onChange(of: visibleMessages.last?.id) { _, id in
                guard library.notebookAnswerOpening == nil, let id, let message = visibleMessages.last else { return }
                conversationScrollTarget = message.answer == nil ? .question(id) : .answer(id)
            }
            .onChange(of: library.notebookAnswerOpening?.id, initial: true) { _, _ in
                guard let opening = library.notebookAnswerOpening, isCurrentOwner,
                      opening.conversation.id == conversation.id, conversation.id == library.activeResearchConversationID else { return }
                // The same chat may still be mounted with an older snapshot than the one checked in Notes.
                if !conversation.messages.contains(where: { $0.id == opening.answerID }) {
                    publishLoadedConversation(opening.conversation)
                    cacheConversation(opening.conversation)
                }
                conversationScrollTarget = .answer(opening.answerID, openingID: opening.id)
            }
            .task(id: conversationScrollTarget) {
                guard let target = conversationScrollTarget else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) {
                    switch target {
                    case .question(let id): proxy.scrollTo(id, anchor: .bottom)
                    case .answer(let id, let openingID):
                        if let openingID {
                            guard library.notebookAnswerOpening?.id == openingID else { return }
                            library.notebookAnswerOpening = nil
                        }
                        proxy.scrollTo(id, anchor: .top)
                    }
                }
            }
        }
    }

    private var composedQuestion: String {
        question.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var attachmentSummary: String {
        var parts: [String] = []
        if !stagedPassages.isEmpty {
            parts.append(stagedPassages.count == 1 ? "1 passage" : "\(stagedPassages.count) passages")
        }
        if !stagedPhotos.isEmpty {
            parts.append(stagedPhotos.count == 1 ? "1 photo" : "\(stagedPhotos.count) photos")
        }
        if !stagedNotes.isEmpty {
            parts.append(stagedNotes.count == 1 ? "1 note" : "\(stagedNotes.count) notes")
        }
        return parts.joined(separator: " · ")
    }

    private var researchComposer: some View {
        let isGenerating = pendingQuestionAttempt != nil
        return VStack(alignment: .leading, spacing: 8) {
            if importingPhotos { ProgressView("Preparing photos…").font(.caption) }
            if let composerBlockMessage {
                Text(composerBlockMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if composedQuestion.utf16.count > 2000 {
                Text("Shorten your question to 2,000 characters.").font(.caption)
            }
            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    Group {
                        Button("Camera", systemImage: "camera") {
                            isComposerFocused = false
                            openAssistantCamera()
                        }
                        Button("Photos", systemImage: "photo.on.rectangle") {
                            isComposerFocused = false
                            #if DEBUG
                            if ProcessInfo.processInfo.arguments.contains("--assistant-photos-fixture") {
                                stagedPhotos = AssistantPhoto.samples
                                return
                            }
                            #endif
                            pickingPhotos = true
                        }
                    }
                    .disabled(researchSendIsBlocked || stagedPhotos.count >= AssistantPhoto.maximum)
                    Divider()
                    ForEach(AssistantPassageMode.allCases) { mode in
                        Button {
                            isComposerFocused = false
                            passagePicker = mode
                        } label: { Label(mode.rawValue, systemImage: mode.icon) }
                        .disabled(isSending || isGenerating || researchSendIsBlocked || (mode == .reader && stagedPassages.count >= 24))
                    }
                    if let conversation = currentConversation, conversation.primaryProjectID != nil {
                        Divider()
                        Toggle("Include project context and facts", isOn: Binding(
                            get: { conversation.assistantScope?.projectContextMode != "excluded" },
                            set: { include in
                                Task { await setProjectContextIncluded(include, conversationID: conversation.id) }
                            }
                        ))
                        .disabled(isUpdatingProjectContext || isLoadingConversation || isSending || isRefreshingSources || isConfirmingProjectContext)
                    }
                } label: {
                    Image(systemName: "plus").font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: CodeScreenMetrics.toolbarButtonSize, height: CodeScreenMetrics.toolbarButtonSize)
                        .codeLiquidGlassCircle()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 4)
                .accessibilityLabel("Add attachment")
                .disabled(isSending || isGenerating || (researchSendIsBlocked && currentConversation?.primaryProjectID == nil))
                .sheet(item: $passagePicker) { mode in
                    if mode == .notes {
                        AssistantNotesPicker(library: library,
                            projectID: scopedProjectID ?? conversation?.primaryProjectID ?? library.activeBackendProjectID,
                            staged: $stagedNotes) { note in
                            guard isCurrentOwner, library.activeResearchConversationID == conversation?.id else { return }
                            stagedNotes.append(note)
                        }
                    } else {
                        AssistantPassagePicker(library: library, staged: $stagedPassages) { passage in
                            guard isCurrentOwner, library.activeResearchConversationID == conversation?.id else { return }
                            stagedPassages.append(passage)
                        }
                    }
                }
                let attachmentCount = stagedNotes.count + stagedPassages.count + stagedPhotos.count
                if attachmentCount > 0 {
                    Button { showingAttachments = true } label: {
                        Text(String(attachmentCount))
                            .font(.system(.title3, design: .rounded, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .foregroundStyle(.primary)
                            .frame(width: CodeScreenMetrics.toolbarButtonSize, height: CodeScreenMetrics.toolbarButtonSize)
                            .codeLiquidGlassCircle()
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 4)
                    .accessibilityLabel(attachmentSummary)
                    .accessibilityIdentifier("draft-paperclip")
                    .accessibilityHint("Review or remove attachments")
                    .disabled(attachingPassage)
                }
                HStack(alignment: .bottom, spacing: 4) {
                    TextField("Message", text: Binding(
                        get: { question },
                        set: { text in
                            question = text
                            persistComposerDraft(text)
                        }
                    ), axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.body)
                        .lineLimit(1...6)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, minHeight: CodeScreenMetrics.toolbarButtonSize, alignment: .leading)
                        .disabled(attachingPassage)
                        .focused($isComposerFocused)
                        .accessibilityIdentifier("research-composer")
                    Button {
                        if isGenerating {
                            cancelActiveResearchRequest()
                        } else {
                            startQuestionRequest()
                        }
                    } label: {
                        Image(systemName: isGenerating ? "stop.fill" : "arrow.up")
                            .font(.title3.weight(isGenerating ? .semibold : .bold))
                            .foregroundStyle(.primary)
                            .frame(width: CodeScreenMetrics.toolbarButtonSize, height: CodeScreenMetrics.toolbarButtonSize)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!isGenerating && (isSending || composedQuestion.utf16.count > 2000 || question.trimmingCharacters(in: .whitespacesAndNewlines).count < 3 || researchSendIsBlocked))
                    .accessibilityLabel(isGenerating ? "Stop response" : "Send message")
                    .accessibilityIdentifier(isGenerating ? "research-cancel-request" : "research-send-message")
                }
                .padding(.leading, 16)
                .padding(.trailing, 4)
                .padding(.vertical, 4)
                .frame(minHeight: CodeScreenMetrics.bottomControlHeight)
                .background {
                    GlassInputBacking(
                        shape: RoundedRectangle(cornerRadius: CodeScreenMetrics.researchComposerCornerRadius, style: .continuous),
                        isFocused: isComposerFocused
                    )
                }
                .codeLiquidGlassRoundedRectangle(cornerRadius: CodeScreenMetrics.researchComposerCornerRadius)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("research-composer-bar")
        }
        .photosPicker(isPresented: $pickingPhotos, selection: $photoSelection,
                      maxSelectionCount: max(1, AssistantPhoto.maximum - stagedPhotos.count),
                      selectionBehavior: .ordered, matching: .images)
        .onChange(of: photoSelection) { _, items in
            guard !items.isEmpty else { return }
            photoSelection = []
            importAssistantPhotos(items)
        }
        .fullScreenCover(isPresented: $takingPhoto) {
            AssistantCamera { image in
                takingPhoto = false
                if let image { importAssistantPhotos([], camera: image) }
            }.ignoresSafeArea()
        }
        .alert("Photos", isPresented: Binding(get: { photoError != nil }, set: { if !$0 { photoError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(photoError ?? "") }
        .sheet(item: $sentReview) { review in
            AssistantAttachmentReview(sent: review, photos: .constant(review.photos), stagedNotes: .constant(review.notes), stagedPassages: .constant([]))
        }
        .sheet(isPresented: $showingAttachments) {
            AssistantAttachmentReview(photos: $stagedPhotos, stagedNotes: $stagedNotes, stagedPassages: $stagedPassages)
        }
        .codeTabAlignedHorizontalPadding()
        .padding(.bottom, CodeScreenMetrics.sectionSpacingBelowEyebrow)
    }

    private var researchSendIsBlocked: Bool {
        importingPhotos || openingReaderPassages || attachingPassage || isConsumingPendingSelection || retainingInterruptedIdentities.contains(where: { $0 == requestIdentity() }) ||
        isLoadingConversation || isUpdatingProjectContext ||
        library.researchTurnAllowance?.purchaseRequired == true ||
            conversation?.sourceStatus == "changed" ||
            conversation?.projectContextReviewRequired == true
    }

    private var composerBlockMessage: String? {
        if library.researchTurnAllowance?.purchaseRequired == true {
            return "Buy additional Assistant turns above to continue."
        }
        if conversation?.projectContextReviewRequired == true {
            return "Review the active Project above before asking another question."
        }
        return nil
    }

    private func setProjectContextIncluded(_ include: Bool, conversationID: String) async {
        guard let identity = requestIdentity(), identity.conversationID == conversationID,
              conversation?.id == conversationID, conversation?.primaryProjectID != nil,
              !isUpdatingProjectContext, !isLoadingConversation, !isSending,
              !isRefreshingSources, !isConfirmingProjectContext else { return }
        isUpdatingProjectContext = true
        defer { if isCurrent(identity) { isUpdatingProjectContext = false } }
        do {
            var updated = try await library.updateResearchProjectSnapshot(
                conversationID: conversationID, include: include, snapshotHash: nil
            )
            guard isCurrent(identity) else { return }
            if conversation?.sourceStatus == "changed" {
                updated.sourceStatus = "changed"
            }
            conversation = updated
            cacheConversation(updated)
            errorMessage = nil
        } catch {
            guard isCurrent(identity) else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func changedSourceWarning(_ conversation: ResearchConversation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Enacted source changed", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
            Text("Refresh the source metadata before continuing. If the selected words changed or disappeared, start a new selection from the current Reader.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(isRefreshingSources ? "Refreshing…" : "Refresh Sources", systemImage: "arrow.clockwise") {
                Task { await refreshChangedSources(conversation) }
            }
            .disabled(isRefreshingSources)
            .accessibilityIdentifier("research-refresh-sources")
        }
        .padding(12)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
    }

    private func projectContextWarning(_ conversation: ResearchConversation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Project review required", systemImage: "folder.badge.questionmark")
                .font(.subheadline.weight(.semibold))
            Text("Choose a different Project above, choose Unassigned, or confirm that the current Project and its facts are correct. Existing answers and citations will not change.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if conversation.primaryProjectID != nil {
                Button(isConfirmingProjectContext ? "Confirming…" : "Confirm Current Project") {
                    Task { await confirmCurrentProjectContext(conversation) }
                }
                .disabled(isConfirmingProjectContext)
                .accessibilityIdentifier("research-confirm-project")
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
    }

    private func confirmCurrentProjectContext(_ current: ResearchConversation) async {
        guard let identity = requestIdentity(), identity.conversationID == current.id else { return }
        guard !isConfirmingProjectContext,
              let projectID = current.primaryProjectID
        else { return }
        isConfirmingProjectContext = true
        defer { if isCurrent(identity) { isConfirmingProjectContext = false } }
        do {
            let updated = try await library.reviewResearchProjectContext(
                conversationID: current.id,
                projectID: projectID,
                facts: current.projectContext?.facts ?? []
            )
            guard isCurrent(identity) else { return }
            guard conversation?.id == current.id else { return }
            guard isCurrent(identity) else { return }
            conversation = updated
            cacheConversation(updated)
            await loadHistory(forceNetwork: true)
            guard isCurrent(identity) else { return }
            errorMessage = nil
        } catch {
            guard isCurrent(identity) else { return }
            if let id = identity.conversationID, NativePrivateCachePolicy.requiresInvalidation(after: error) {
                invalidateConversationIfRequired(error, id: id)
                errorMessage = error.localizedDescription
                return
            }
            errorMessage = error.localizedDescription
        }
    }

    private func refreshChangedSources(_ current: ResearchConversation) async {
        guard let identity = requestIdentity(), identity.conversationID == current.id else { return }
        guard !isRefreshingSources else { return }
        isRefreshingSources = true
        defer { if isCurrent(identity) { isRefreshingSources = false } }
        do {
            let updated = try await library.refreshResearchConversation(id: current.id)
            guard isCurrent(identity) else { return }
            guard conversation?.id == current.id else { return }
            guard isCurrent(identity) else { return }
            conversation = updated
            cacheConversation(updated)
            await loadHistory(forceNetwork: true)
            guard isCurrent(identity) else { return }
            errorMessage = nil
        } catch {
            guard isCurrent(identity) else { return }
            if let id = identity.conversationID, NativePrivateCachePolicy.requiresInvalidation(after: error) {
                invalidateConversationIfRequired(error, id: id)
                errorMessage = error.localizedDescription
                return
            }
            errorMessage = error.localizedDescription
        }
    }

    private func openCitation(_ citation: ResearchCitation, sources: [ResearchSource]) {
        inlineCitationRequestID = nil
        let citedSourceIDs = Set(([citation.sourceID].compactMap { $0 }) + (citation.sourceIDs ?? []))
        let matches = sources.filter { citedSourceIDs.contains($0.id) }
        let matchedSource = matches.count == 1 ? matches.first : nil
        let resolvedSectionID = (citation.sectionID ?? matchedSource?.sectionID).flatMap(Int64.init)
        if let resolvedSectionID {
            citationRequest = CitationRequest(route: SearchReaderRoute(sectionID: resolvedSectionID, sourceVersion: citation.codeVersion))
            return
        }
        let sectionNumber = citation.sectionNumber ?? matchedSource?.sectionNumber
        if citation.codeVersion == nil || citation.codeVersion.map(UserContentSyncCodeVersion.server) == library.selectedVersion.map({ UserContentSyncCodeVersion.server($0.codeVersion) }),
           citation.sectionID == nil, matches.count <= 1,
           let sectionNumber, let prefix = citation.codePrefix ?? matchedSource?.codePrefix,
           let book = NativeReaderCodeSectionResolver.codeSectionID(for: prefix, in: library.codeSections),
           let summary = library.sectionSummary(sectionNumber: sectionNumber, codeSectionID: book) {
            citationRequest = CitationRequest(route: SearchReaderRoute(sectionID: summary.id,
                sourceVersion: library.selectedVersion?.codeVersion, codeSectionID: book))
            return
        }
        errorMessage = "The cited provision is not available in the installed code library."
    }

    private func openInlineCitation(_ citationID: String, answerID: String) {
        guard let identity = library.researchRequestIdentity else { return }
        clearCitationPreview()
        let requestID = UUID()
        inlineCitationRequestID = requestID
        Task {
            do {
                let source = try await library.researchCitation(answerID: answerID,
                    conversationID: identity.conversationID, citationID: citationID)
                guard inlineCitationRequestID == requestID, isCurrent(identity), library.selectedTab == .research else { return }
                guard let sectionID = Int64(source.sectionID) else {
                    errorMessage = "The cited provision is not available in the installed code library."
                    return
                }
                let passage = source.passageText.trimmingCharacters(in: .whitespacesAndNewlines)
                citationRequest = CitationRequest(
                    route: SearchReaderRoute(sectionID: sectionID, sourceVersion: source.sourceLibraryVersion),
                    excerpts: passage.isEmpty ? [] : [source.passageText],
                    isInline: true
                )
            } catch {
                if inlineCitationRequestID == requestID, isCurrent(identity), library.selectedTab == .research {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func prepareCitationPreview(_ request: CitationRequest) async {
        defer {
            if citationRequest?.id == request.id { citationRequest = nil }
        }
        guard isCurrentOwner, let context = library.captureCodeSourceNavigationContext() else { return }
        func isCurrentRequest() -> Bool {
            !Task.isCancelled && isCurrentOwner && citationRequest?.id == request.id &&
                library.captureCodeSourceNavigationContext() == context
        }
        do {
            let preview = try await library.prepareResearchCitation(request.route)
            guard isCurrentRequest() else { return }
            preview.library.synchronizeIndependentReaderSession(from: library)
            citationPreview = CitationPreview(id: request.id, prepared: preview, excerpts: request.excerpts,
                isInline: request.isInline)
        } catch PreparedSearchReaderDestination.PreparationError.requiresEnable(let target) {
            guard isCurrentRequest() else { return }
            citationSourcePrompt = CitationSourcePrompt(request: request, target: target, context: context)
        } catch is CancellationError {
        } catch {
            if isCurrentRequest() { errorMessage = error.localizedDescription }
        }
    }

    private func clearCitationPreview() {
        inlineCitationRequestID = nil
        citationRequest = nil
        citationSourcePrompt = nil
        citationPreview = nil
    }

    // Server timestamps are UTC ISO strings. Each selection belongs to the
    // first question after it was added, even when later turns reuse context.
    private func sentAttachments(_ message: ResearchMessage, sources: [ResearchSource]) -> SentReview {
        let previous = conversation?.messages.prefix { $0.id != message.id }.last { $0.role == "user" }
        let passages = sources.filter { source in
            guard source.kind == "selection", source.selectionMode != "section_reference",
                  let added = source.addedAt, added <= message.createdAt,
                  !(source.selectedText ?? "").isEmpty else { return false }
            return previous.map { $0.createdAt < added } ?? true
        }
        return SentReview(notes: message.noteAttachments ?? [], passages: passages, photos: message.imageAttachments ?? [])
    }

    private func evidenceSummary(_ sources: [ResearchSource]) -> some View {
        let selected = sources.filter { $0.kind == "selection" }
        let figureCount = selected.reduce(0) { $0 + ($1.attachedFigureCount ?? 0) }
        let referenceCount = selected.filter { $0.selectionMode == "section_reference" }.count
        let passageCount = selected.count - referenceCount
        let title = [
            passageCount > 0 ? "\(passageCount) selected passage\(passageCount == 1 ? "" : "s")" : nil,
            referenceCount > 0 ? "\(referenceCount) code reference\(referenceCount == 1 ? "" : "s")" : nil,
            figureCount > 0 ? "\(figureCount) figure\(figureCount == 1 ? "" : "s")" : nil
        ].compactMap { $0 }.joined(separator: " · ")
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(selected) { source in
                    VStack(alignment: .leading, spacing: 4) {
                        Text([source.codePrefix, source.sectionNumber.map { "§ \($0)" }].compactMap { $0 }.joined(separator: " "))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.appChrome)
                        if let selectedText = source.selectedText {
                            Button { sentReview = SentReview(notes: [], passages: [source]) } label: {
                                Text(verbatim: selectedText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(5)
                                    .multilineTextAlignment(.leading)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Review full selection")
                        }
                        if let notice = source.visualEvidenceNotice {
                            Text(notice)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(.top, 8)
        } label: {
            Label(title, systemImage: "text.quote")
                .font(.subheadline.weight(.semibold))
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityIdentifier("research-selected-evidence")
    }

    @ViewBuilder
    private func messageView(_ message: ResearchMessage, sources: [ResearchSource]) -> some View {
        if let attempt = ResearchQuestionAttempt.serverFailure(message, messages: conversation?.messages ?? []) {
            VStack(alignment: .leading, spacing: 8) {
                failedQuestionView(attempt)
                statusMessage(attempt.recoveryMessage)
                if library.researchTurnAllowance?.purchaseRequired == true {
                    researchTurnRecoveryView
                }
            }
        } else if message.role == "user", let question = message.question {
            VStack(alignment: .trailing, spacing: 6) {
                Text(question)
                let review = sentAttachments(message, sources: sources)
                if review.count > 0 {
                    Button { sentReview = review } label: {
                        Label(review.count == 1 ? "1 attachment" : "\(review.count) attachments", systemImage: "paperclip")
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sent-attachments")
                }
            }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .foregroundStyle(.primary)
                .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 16))
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else if let answer = message.answer {
            ResearchAnswerView(
                answer: answer,
                feedback: message.feedback,
                isSavingFeedback: feedbackMessageID == message.id,
                onHelpful: { Task { await saveFeedback(messageID: message.id, category: "helpful", comment: nil) } },
                onReportProblem: { pendingFeedbackReport = PendingResearchFeedbackReport(messageID: message.id) },
                onAddToNotebook: {
                    guard isCurrentOwner, let current = conversation,
                          current.messages.contains(where: { $0.id == message.id }) else { return }
                    guard let folderID = library.openProjectID, let projectID = library.backendProjectID(for: folderID),
                          library.hasCapability(.notebook) else {
                        errorMessage = "Open a Project before adding an answer to Notes."
                        return
                    }
                    let question = current.questionsByAnswerID[message.id] ?? "Assistant answer"
                    pendingNotebookHandoff = ResearchNotebookHandoff(
                        id: message.id, question: question, projectID: projectID, conversationID: current.id,
                        answerText: answer.structuredCopyText(sourceStatus: current.sourceStatus)
                    )
                },
                notebookActionID: "research-add-to-notebook-\(message.id)",
                onOpenInlineCitation: { openInlineCitation($0, answerID: message.id) },
                onReply: { fact in
                    guard let conversation, let index = conversation.messages.firstIndex(where: { $0.id == message.id }) else { return }
                    factResponse = ""
                    factReply = FactReply(fact: fact, originalQuestion: conversation.messages[..<index].last(where: { $0.role == "user" })?.question ?? "")
                }
            ) { citation in
                openCitation(citation, sources: sources)
            }
        }
    }

    private func pendingQuestionView(_ attempt: ResearchQuestionAttempt) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            if let photos = attempt.imageAttachments, !photos.isEmpty {
                Button { sentReview = SentReview(notes: [], passages: [], photos: photos) } label: {
                    Label(photos.count == 1 ? "1 photo" : "\(photos.count) photos", systemImage: "photo")
                }
            }
            ForEach(attempt.noteAttachments ?? []) { note in
                Label(note.title, systemImage: "note.text").font(.caption)
            }
            Text(attempt.question)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .foregroundStyle(.primary)
                .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 16))
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Researching")
                .accessibilityIdentifier("research-question-progress")
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func failedQuestionView(_ attempt: ResearchQuestionAttempt) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            if let photos = attempt.imageAttachments, !photos.isEmpty {
                Button { sentReview = SentReview(notes: [], passages: [], photos: photos) } label: {
                    Label(photos.count == 1 ? "1 photo" : "\(photos.count) photos", systemImage: "photo")
                }
            }
            ForEach(attempt.noteAttachments ?? []) { note in
                Label(note.title, systemImage: "note.text").font(.caption)
            }
            Text(attempt.question)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .foregroundStyle(.primary)
                .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 16))
            if library.researchTurnAllowance?.purchaseRequired != true {
                Button("Try again", systemImage: "arrow.clockwise") {
                    startQuestionRequest(attempt)
                }
                .font(.caption.weight(.semibold))
                .disabled(pendingQuestionAttempt != nil || researchSendIsBlocked)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var researchTurnRecoveryView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Assistant turns")
                .font(.subheadline.weight(.semibold))
            Text(library.researchTurnAllowanceSummary)
                .font(.headline)

            if library.availableResearchTurnPacks.isEmpty {
                Text("Additional Assistant turns are temporarily unavailable. Your question is still here. Try again later.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Check again", systemImage: "arrow.clockwise") {
                    Task {
                        await library.refreshResearchTurnAllowance(showsErrors: true)
                    }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.plain)
            } else {
                Text("Need more Assistant turns? Additional turns do not expire and are used after the monthly included turns.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(library.availableResearchTurnPacks) { pack in
                    Button {
                        Task { await library.purchaseResearchTurnPack(pack, using: purchase) }
                    } label: {
                        HStack {
                            Text("Buy \(pack.turns) more turns")
                            Spacer()
                            Text(library.researchTurnDisplayPrice(for: pack) ?? "")
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Color.white.opacity(0.96), in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(library.isResearchTurnPurchaseBusy)
                }
            }

            if library.isResearchTurnPurchaseBusy {
                ProgressView("Contacting Apple...")
                    .font(.caption)
            }
            if let message = library.researchTurnPurchaseMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private func statusMessage(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func projectName(for projectID: String?) -> String {
        guard let projectID,
              !projectID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return "Project Unassigned" }
        return library.folder(forBackendProjectID: projectID)?.name ?? "Project Unassigned"
    }

    private func requestDeletion(id: String) {
        guard deletingConversationID == nil else { return }
        pendingDeletion = PendingResearchDeletion(conversationIDs: [id])
    }

    private func requestSelectedDeletion() {
        guard !isDeletingHistoryBatch, deletingConversationID == nil else { return }
        let ids = selectedVisibleHistory.map(\.id)
        guard !ids.isEmpty else { return }
        pendingDeletion = PendingResearchDeletion(conversationIDs: ids)
    }

    private func finishSelectingHistory() {
        guard isSelectingHistory else { return }
        ListSelectionMotion.run(reduceMotion: reduceMotion) {
            isSelectingHistory = false
            selectedHistoryIDs = []
        }
    }

    private var isLoading: Bool { isLoadingHistory || isLoadingConversation }

    private var isCurrentOwner: Bool {
        owner != nil && owner == library.privateRequestIdentity &&
            (projectFolderID == nil ||
             (scopedProjectID != nil && library.openProjectID == projectFolderID &&
              library.activeBackendProjectID == scopedProjectID &&
              library.projectWorkspaceSessionID == projectSessionID))
    }

    private func acceptsConversation(_ value: ResearchConversation) -> Bool {
        projectFolderID == nil || (scopedProjectID != nil && value.primaryProjectID == scopedProjectID)
    }

    private func returnToProjectHistory() {
        conversation = nil
        question = ""
        library.activeResearchConversationID = nil
        library.researchHistoryIsPresented = true
    }

    private func requestIdentity() -> NativeResearchRequestIdentity? {
        guard isCurrentOwner else { return nil }
        return library.researchRequestIdentity
    }

    private func isCurrent(_ identity: NativeResearchRequestIdentity) -> Bool {
        isCurrentOwner && identity == library.researchRequestIdentity
    }

    private func invalidateConversationIfRequired(_ error: Error, id: String) {
        guard NativePrivateCachePolicy.requiresInvalidation(after: error), let owner, isCurrentOwner else { return }
        try? ResearchConversationCacheLifecycle.invalidateServerCopy(cache: cache, accountID: owner.accountID, conversationID: id, error: error)
        if let status = (error as? PermitextBackendHTTPError)?.statusCode, [401, 403].contains(status) {
            invalidateHistoryCache(accountID: owner.accountID)
        } else {
            removeHistoryConversation(id: id, accountID: owner.accountID)
        }
        if conversation?.id == id { conversation = nil }
        failedQuestionAttempt = nil
        pendingQuestionAttempt = nil
        question = ""
        questionErrorMessage = nil
    }

    private func prepareOfflineHistory(_ page: [ResearchConversationSummary]) async {
        guard let owner, let loadID = historyLoadID else { return }
        for item in page {
            guard !Task.isCancelled, isCurrentOwner, canPresentResearch, historyLoadID == loadID else { return }
            let current = {
                isCurrentOwner && canPresentResearch && historyLoadID == loadID &&
                !isDeletingHistoryBatch && deletingConversationID != item.id &&
                library.activeResearchConversationID != item.id &&
                summaries.contains { $0.id == item.id && $0.updatedAt == item.updatedAt }
            }
            do {
                try await ResearchConversationCacheLifecycle.prepareOfflineCopy(
                    item, cache: cache, accountID: owner.accountID, isCurrent: current
                ) { try await library.researchConversation(id: item.id) }
            } catch {
                guard !Task.isCancelled, current() else { continue }
                if NativePrivateCachePolicy.requiresInvalidation(after: error) {
                    invalidateConversationIfRequired(error, id: item.id)
                    return
                }
                if NativePrivateCachePolicy.permitsOfflineFallback(after: error) { return }
            }
        }
    }

    private var canRefreshHistory: Bool {
        !isLoadingHistory && !isLoadingMoreHistory && !isSelectingHistory && !isDeletingHistoryBatch &&
            deletingConversationID == nil && pendingDeletion == nil && pendingHistoryPins.isEmpty && !showingRename
    }

    private func refreshVisibleHistory() async {
        guard let key = visibleHistoryKey, let owner, !Task.isCancelled else { return }
        guard historyLoadedFilterKey == historyFilterKey, let loadID = historyLoadID else {
            await loadHistory()
            return
        }
        guard library.isNetworkAvailable, canRefreshHistory else { return }
        let previous = summaries
        func stillCurrent() -> Bool {
            !Task.isCancelled && visibleHistoryKey == key && historyLoadID == loadID &&
                canRefreshHistory && summaries == previous
        }
        // Keep the displayed pages and cursor intact until the replacement is complete.
        let depth = max(NativeResearchHistory.pageSize, previous.count)
        var rows: [ResearchConversationSummary] = []
        var cursor: String?
        do {
            while true {
                let page = try await library.researchConversationPage(
                    limit: min(100, depth - rows.count), cursor: cursor, query: "", projectID: historyProjectID
                )
                guard stillCurrent() else { return }
                let loaded = NativeResearchHistory.filtered(page.conversations, query: "", projectID: historyProjectID)
                let count = rows.count
                rows = NativeResearchHistory.appending(loaded, to: rows)
                if page.hasMore == true, let next = page.nextCursor, rows.count < previous.count {
                    guard next != cursor, rows.count > count else { return }
                    // Avoid walking a long history every tick when the head hasn't changed.
                    if cursor == nil, historyLegacySummaries == nil, previous.starts(with: rows) { return }
                    cursor = next
                    continue
                }
                if rows == previous, page.hasMore == historyHasMore, page.nextCursor == historyNextCursor,
                   historyLegacySummaries == nil, historyErrorMessage == nil { return }
                publishHistory(rows, page: page, depth: depth, accountID: owner.accountID)
                return
            }
        } catch {
            guard stillCurrent() else { return }
            if NativePrivateCachePolicy.requiresInvalidation(after: error) {
                invalidateHistoryCache(accountID: owner.accountID)
                historyErrorMessage = error.localizedDescription
            }
        }
    }

    private func publishHistory(_ rows: [ResearchConversationSummary], page: ResearchConversationListResponse,
                                depth: Int, accountID: String) {
        // Older servers return the full list and need local paging.
        historyLegacySummaries = page.hasMore == nil ? rows : nil
        summaries = page.hasMore == nil ? Array(rows.prefix(depth)) : rows
        historyNextCursor = page.nextCursor
        historyHasMore = page.hasMore == nil ? rows.count > summaries.count : page.hasMore == true && page.nextCursor != nil
        cacheHistory(rows, accountID: accountID, replacingAll: page.hasMore != true)
        historyLoadedFilterKey = historyFilterKey
        historyNetworkFilterKey = historyFilterKey
        historyErrorMessage = nil
        offlineHistoryPage = summaries
        let visibleIDs = Set(summaries.map(\.id))
        historyPreviews = historyPreviews.filter { visibleIDs.contains($0.key) }
        historyPreviewRevisions = historyPreviewRevisions.filter { visibleIDs.contains($0.key) }
    }

    private func loadHistory(forceNetwork: Bool = false, allowDuringDeletion: Bool = false) async {
        guard isCurrentOwner, let owner, !isDeletingHistoryBatch || allowDuringDeletion else { return }
        let loadID = UUID()
        let filterKey = historyFilterKey
        offlineHistoryPage = []
        historyNetworkFilterKey = nil
        historyLoadID = loadID
        isLoadingHistory = true
        isLoadingMoreHistory = false
        historyNextCursor = nil
        historyHasMore = false
        historyLegacySummaries = nil
        if historyLoadedFilterKey != filterKey { summaries = [] }
        defer {
            if isCurrentOwner && historyLoadID == loadID {
                isLoadingHistory = false
            }
        }
        if !forceNetwork || summaries.isEmpty, let cached = try? cache.load(
            [ResearchConversationSummary].self, accountID: owner.accountID,
            projectID: "all-research", scope: "research-history"
        ) {
            let cachedMatches = NativeResearchHistory.filtered(cached.value, query: "", projectID: historyProjectID)
            summaries = Array(cachedMatches.prefix(NativeResearchHistory.pageSize))
            historyLegacySummaries = cachedMatches
            historyHasMore = cachedMatches.count > summaries.count
            historyLoadedFilterKey = filterKey
        }
        do {
            let page = try await library.researchConversationPage(limit: NativeResearchHistory.pageSize, cursor: nil, query: "", projectID: historyProjectID)
            guard isCurrentOwner, historyLoadID == loadID, historyFilterKey == filterKey, !Task.isCancelled else { return }
            let loaded = NativeResearchHistory.filtered(page.conversations, query: "", projectID: historyProjectID)
            publishHistory(loaded, page: page, depth: NativeResearchHistory.pageSize, accountID: owner.accountID)
        } catch {
            guard isCurrentOwner, historyLoadID == loadID, historyFilterKey == filterKey, !Task.isCancelled else { return }
            if !NativePrivateCachePolicy.permitsOfflineFallback(after: error) {
                summaries = []
                historyLegacySummaries = nil
                historyHasMore = false
            }
            if NativePrivateCachePolicy.requiresInvalidation(after: error) {
                invalidateHistoryCache(accountID: owner.accountID)
            }
            if NativePrivateCachePolicy.isConnectionFailure(after: error), !summaries.isEmpty {
                historyErrorMessage = nil
            } else {
                historyErrorMessage = error.localizedDescription
            }
        }
    }

    private func loadMoreHistory() async {
        guard isCurrentOwner, !isDeletingHistoryBatch, let owner, let loadID = historyLoadID,
              historyHasMore, !isLoadingHistory, !isLoadingMoreHistory,
              historyLoadedFilterKey == historyFilterKey else { return }
        if let legacy = historyLegacySummaries {
            summaries = Array(legacy.prefix(summaries.count + NativeResearchHistory.pageSize))
            historyHasMore = legacy.count > summaries.count
            cacheHistory(summaries, accountID: owner.accountID)
            if historyNetworkFilterKey == historyFilterKey { offlineHistoryPage = summaries }
            return
        }
        guard let cursor = historyNextCursor else { return }
        let filterKey = historyFilterKey
        isLoadingMoreHistory = true
        defer { if historyLoadID == loadID { isLoadingMoreHistory = false } }
        do {
            let page = try await library.researchConversationPage(limit: NativeResearchHistory.pageSize, cursor: cursor, query: "", projectID: historyProjectID)
            guard isCurrentOwner, historyLoadID == loadID, historyFilterKey == filterKey, !Task.isCancelled else { return }
            let loaded = NativeResearchHistory.filtered(page.conversations, query: "", projectID: historyProjectID)
            summaries = NativeResearchHistory.appending(loaded, to: summaries)
            historyNextCursor = page.nextCursor
            historyHasMore = page.hasMore == true && page.nextCursor != nil && page.nextCursor != cursor
            cacheHistory(summaries, accountID: owner.accountID, replacingAll: page.hasMore == false)
            historyErrorMessage = nil
            offlineHistoryPage = summaries
        } catch {
            guard isCurrentOwner, historyLoadID == loadID, historyFilterKey == filterKey, !Task.isCancelled else { return }
            if NativePrivateCachePolicy.requiresInvalidation(after: error) {
                invalidateHistoryCache(accountID: owner.accountID)
            }
            historyErrorMessage = summaries.isEmpty ? error.localizedDescription
                : "Could not load older conversations. Your current results are still here. \(error.localizedDescription)"
        }
    }

    private func refreshFromWeb() async {
        guard let identity = requestIdentity() else { return }
        async let allowance: Void = library.refreshResearchTurnAllowance(showsErrors: false)
        if let id = identity.conversationID, isCurrent(identity) {
            await loadConversation(id: id, identity: identity, useCache: false)
        }
        await allowance
    }

    private func prepareResearchAllowanceIfNeeded() async {
        let session = library.privateSessionID
        guard preparedAllowanceSession != session else { return }
        await library.refreshResearchTurnAllowance(recoverUnfinishedPurchases: true, showsErrors: false)
        guard isCurrentOwner, !Task.isCancelled, library.privateSessionID == session,
              library.researchTurnAllowance != nil else { return }
        preparedAllowanceSession = session
    }

    private func openActiveConversationIfNeeded() async {
        guard let identity = requestIdentity(), let id = identity.conversationID,
              conversation?.id != id else { return }
        failedQuestionAttempt = nil
        questionErrorMessage = nil
        conversation = nil
        await loadConversation(id: id, identity: identity, useCache: true)
    }

    private func publishLoadedConversation(_ loaded: ResearchConversation) {
        if currentConversation?.id == loaded.id || library.researchHistoryIsPresented {
            conversation = loaded
        } else {
            DetailOpeningMotion.open { conversation = loaded }
        }
    }

    private func loadConversation(id: String, identity: NativeResearchRequestIdentity, useCache: Bool) async {
        guard isCurrent(identity), !Task.isCancelled else { return }
        let loadID = UUID()
        conversationLoadID = loadID
        let publicationID = conversationPublicationID
        isLoadingConversation = true
        defer { if isCurrent(identity), conversationLoadID == loadID { isLoadingConversation = false } }
        let opening = library.notebookAnswerOpening.flatMap { $0.conversation.id == id ? $0 : nil }
        if useCache, opening == nil {
            let cached = try? await ProjectHubOfflineCacheWorker.shared.load(
                ResearchConversation.self, from: cache, accountID: identity.account.accountID,
                projectID: id, scope: ResearchConversationCacheLifecycle.conversationScope
            )
            guard isCurrent(identity), !Task.isCancelled,
                  conversationLoadID == loadID, conversationPublicationID == publicationID else { return }
            if let cached, cached.value.id == id, acceptsConversation(cached.value) { publishLoadedConversation(cached.value) }
        }
        // Restore local edits before publishing a cached conversation's composer.
        // A slow refresh must not expose an empty, editable field over a saved draft.
        if question.isEmpty, let saved = try? ResearchComposerDraftCache.load(
            cache: cache, accountID: identity.account.accountID, conversationID: id
        ) { question = saved }
        var loadedAuthoritativeConversation = false
        do {
            // Notes has just verified the exact answer using the authoritative conversation.
            let loaded: ResearchConversation
            if let opening { loaded = opening.conversation }
            else { loaded = try await library.researchConversation(id: id) }
            guard isCurrent(identity), !Task.isCancelled,
                  conversationLoadID == loadID, conversationPublicationID == publicationID else { return }
            guard acceptsConversation(loaded) else {
                returnToProjectHistory()
                return
            }
            publishLoadedConversation(loaded)
            loadedAuthoritativeConversation = true
            cacheConversation(loaded)
            errorMessage = nil
        } catch {
            guard isCurrent(identity), !Task.isCancelled,
                  conversationLoadID == loadID, conversationPublicationID == publicationID else { return }
            invalidateConversationIfRequired(error, id: id)
            if let backendError = error as? PermitextBackendHTTPError,
               [404, 410].contains(backendError.statusCode ?? 0) {
                // A removed conversation returns quietly to the current history.
                errorMessage = nil
                library.activeResearchConversationID = nil
                isLoadingConversation = false
                return
            }
            if !NativePrivateCachePolicy.permitsOfflineFallback(after: error) { conversation = nil }
            if NativePrivateCachePolicy.isConnectionFailure(after: error) {
                if conversation == nil {
                    returnToProjectHistory()
                    historyErrorMessage = "This conversation hasn’t downloaded yet. Connect to the internet to open it."
                } else {
                    errorMessage = "Offline · Showing saved messages"
                }
            } else {
                errorMessage = conversation == nil ? error.localizedDescription : "Showing a saved conversation. Could not refresh: \(error.localizedDescription)"
            }
        }
        guard isCurrent(identity) else { return }
        if let current = conversation {
            if question.isEmpty, let saved = try? ResearchComposerDraftCache.load(
                cache: cache, accountID: identity.account.accountID, conversationID: current.id
            ) { question = saved }
            restoreCachedQuestionAttempt(for: current, accountID: identity.account.accountID)
            if loadedAuthoritativeConversation, pendingQuestionAttempt == nil,
               let cached = try? cache.load(ResearchQuestionAttempt.self, accountID: identity.account.accountID, projectID: current.id, scope: ResearchQuestionAttempt.cacheScope)?.value {
                retainQuestionOnServer(cached, in: current, identity: identity)
            }
        }
    }

    private func retainQuestionOnServer(_ attempt: ResearchQuestionAttempt, in current: ResearchConversation, identity: NativeResearchRequestIdentity) {
        guard attempt.shouldRetainOnServer(current), !retainingInterruptedIdentities.contains(identity) else { return }
        retainingInterruptedIdentities.append(identity)
        Task {
            defer { retainingInterruptedIdentities.removeAll { $0 == identity } }
            guard library.privateRequestIdentity == identity.account else { return }
            do {
                let recovered = try await library.retainInterruptedResearch(conversationID: current.id, attempt: attempt, contextRevision: current.contextRevision ?? 0)
                guard isCurrent(identity), pendingQuestionAttempt == nil,
                      conversation?.id == current.id, conversation?.updatedAt == current.updatedAt else { return }
                conversation = recovered
                cacheConversation(recovered)
                restoreCachedQuestionAttempt(for: recovered, accountID: identity.account.accountID)
            } catch {
                guard isCurrent(identity) else { return }
                invalidateConversationIfRequired(error, id: current.id)
                if !NativePrivateCachePolicy.permitsOfflineFallback(after: error) {
                    conversation = nil
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func consumePendingSelectionIfNeeded() async {
        guard var identity = requestIdentity() else { return }
        guard library.signedInAccount != nil,
              library.hasResearchAccess,
              !isConsumingPendingSelection,
              pendingVisualReview == nil
        else { return }
        isConsumingPendingSelection = true
        defer { isConsumingPendingSelection = false }

        while !library.pendingResearchSelections.isEmpty {
            guard isCurrentOwner, !Task.isCancelled else { return }
            if isCreatingConversation {
                try? await Task.sleep(for: .milliseconds(150))
                continue
            }
            // Keep Reader order and stop at the first passage that needs manual review.
            let originals = Array(library.pendingResearchSelections.prefix(24))
            var ready: [ResearchSelectionRequest] = []
            do {
                for original in originals {
                    if let direct = original.directAttachment {
                        ready.append(direct)
                        continue
                    }
                    let review = try await library.reviewResearchSelection(original)
                    guard isCurrent(identity), !Task.isCancelled else { return }
                    if review.requiresVisualReview {
                        if !ready.isEmpty { break }
                        pendingVisualReview = PendingResearchVisualReview(originalSelection: original, review: review)
                        return
                    }
                    var reviewed = review.selection
                    reviewed.savedItemID = original.savedItemID
                    ready.append(reviewed)
                }
                guard await persistResearchSelections(ready) else { return }
                guard isCurrentOwner, !Task.isCancelled else { return }
                identity = library.researchRequestIdentity ?? identity
                library.acknowledgePendingResearchSelections(Array(originals.prefix(ready.count)))
            } catch {
                guard isCurrent(identity) else { return }
                errorMessage = error.localizedDescription
                return
            }
        }
        if let prompt = library.takeResearchPrompt(), question.isEmpty { question = prompt }
    }

    private func persistResearchSelections(_ selections: [ResearchSelectionRequest]) async -> Bool {
        guard let identity = requestIdentity() else { return false }
        if let id = library.activeResearchConversationID {
            do {
                let updated = try await library.addResearchEvidence(
                    conversationID: id,
                    selections: selections
                )
                guard isCurrent(identity) else { return false }
                conversation = updated
                cacheConversation(updated)
                Task { await loadHistory(forceNetwork: true) }
                errorMessage = nil
                return true
            } catch {
                guard isCurrent(identity) else { return false }
                errorMessage = error.localizedDescription
                return false
            }
        }
        return await createConversation(selections: selections)
    }

    private func cancelVisualReview(_ pending: PendingResearchVisualReview) {
        guard isCurrentOwner else { return }
        guard pendingVisualReview?.id == pending.id else { return }
        pendingVisualReview = nil
        library.acknowledgePendingResearchSelections([pending.originalSelection])
        errorMessage = "The passage was not added because its official visual evidence was not selected."
        Task { await consumePendingSelectionIfNeeded() }
    }

    private func confirmVisualReview(
        _ pending: PendingResearchVisualReview,
        sourceIDs: [String]
    ) async {
        guard isCurrentOwner else { return }
        guard pendingVisualReview?.id == pending.id, !sourceIDs.isEmpty else { return }
        var selection = pending.review.selection
        selection.savedItemID = pending.originalSelection.savedItemID
        selection.visualSourceIDs = sourceIDs
        selection.visualReviewConfirmed = true
        guard await persistResearchSelections([selection]) else {
            pendingVisualReview = nil
            return
        }
        guard isCurrentOwner, !Task.isCancelled else { return }
        library.acknowledgePendingResearchSelections([pending.originalSelection])
        pendingVisualReview = nil
        await consumePendingSelectionIfNeeded()
    }

    @discardableResult
    private func createConversation(selections: [ResearchSelectionRequest]) async -> Bool {
        guard let identity = requestIdentity() else { return false }
        guard !isCreatingConversation else { return false }
        isCreatingConversation = true
        defer { isCreatingConversation = false }
        do {
            let created = try await library.createResearchConversation(
                selections: selections,
                projectID: scopedProjectID ?? library.activeBackendProjectID
            )
            guard isCurrent(identity) else { return false }
            guard acceptsConversation(created) else {
                returnToProjectHistory()
                if !selections.isEmpty { errorMessage = "Reopen the project to add this selection." }
                return false
            }
            DetailOpeningMotion.open {
                if selections.isEmpty { question = "" }
                openingSelectionConversationID = selections.isEmpty ? nil : created.id
                conversation = created
                library.researchHistoryIsPresented = false
                library.activeResearchConversationID = created.id
            }
            failedQuestionAttempt = nil
            questionErrorMessage = nil
            if !selections.isEmpty, !question.isEmpty { persistComposerDraft(question) }
            cacheConversation(created)
            Task { await loadHistory(forceNetwork: true) }
            errorMessage = nil
            if selections.isEmpty, !library.pendingResearchSelections.isEmpty {
                Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    await consumePendingSelectionIfNeeded()
                }
            }
            return true
        } catch {
            guard isCurrent(identity) else { return false }
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func startQuestionRequest() {
        guard isCurrentOwner, activeResearchRequestTask == nil, !researchSendIsBlocked else { return }
        let normalized = composedQuestion
        guard question.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3, normalized.utf16.count <= 2000 else { return }
        let attempt = ResearchQuestionAttempt(id: UUID().uuidString, question: normalized, contextRevision: conversation?.contextRevision ?? 0, startedAt: ISO8601DateFormatter().string(from: Date()), noteAttachments: stagedNotes.isEmpty ? nil : stagedNotes, imageAttachments: stagedPhotos.isEmpty ? nil : stagedPhotos)
        startQuestionRequest(attempt)
    }

    private func saveFeedback(messageID: String, category: String, comment: String?, usefulness: String? = nil, outsideChecking: String? = nil, supportingReference: String? = nil) async {
        guard let identity = requestIdentity(), identity.conversationID == conversation?.id else { return }
        guard let conversationID = conversation?.id, feedbackMessageID == nil else { return }
        feedbackMessageID = messageID
        defer { if isCurrent(identity) { feedbackMessageID = nil } }
        do {
            let saved = try await library.saveResearchFeedback(
                conversationID: conversationID,
                answerID: messageID,
                category: category,
                comment: comment?.trimmingCharacters(in: .whitespacesAndNewlines),
                usefulness: usefulness,
                outsideChecking: outsideChecking,
                supportingReference: supportingReference
            )
            guard isCurrent(identity) else { return }
            guard conversation?.id == conversationID,
                  let index = conversation?.messages.firstIndex(where: { $0.id == messageID })
            else { return }
            conversation?.messages[index].feedback = saved
            if let updated = conversation { cacheConversation(updated) }
            errorMessage = nil
        } catch {
            guard isCurrent(identity) else { return }
            if let id = identity.conversationID, NativePrivateCachePolicy.requiresInvalidation(after: error) {
                invalidateConversationIfRequired(error, id: id)
                errorMessage = error.localizedDescription
                return
            }
            errorMessage = error.localizedDescription
        }
    }

    private func startQuestionRequest(_ attempt: ResearchQuestionAttempt) {
        guard let identity = requestIdentity(), identity.conversationID == conversation?.id,
              activeResearchRequestTask == nil, !researchSendIsBlocked else { return }
        // Restored attempts can predate this account’s current consent.
        let completedDisclosureVersion = ResearchDisclosureGate.completedVersion(
            accountID: library.signedInAccount?.appUserID
        )
        if ResearchDisclosureGate.requiresAcknowledgement(completedVersion: completedDisclosureVersion) {
            pendingDisclosureAttempt = attempt
            return
        }
        if !stagedPassages.isEmpty {
            let passages = stagedPassages
            attachingPassage = true
            Task {
                defer { attachingPassage = false }
                guard isCurrent(identity), await persistResearchSelections(passages.map(\.request)),
                      isCurrent(identity), stagedPassages == passages else { return }
                stagedPassages = []
                attachingPassage = false
                var updated = attempt
                updated.contextRevision = conversation?.contextRevision
                startQuestionRequest(updated)
            }
            return
        }
        if composedQuestion == attempt.question, stagedNotes == (attempt.noteAttachments ?? []), stagedPhotos == (attempt.imageAttachments ?? []) {
            stagedPhotos = []
            stagedNotes = []
            question = ""
        }
        activeResearchRequestTask = Task {
            await sendQuestion(attempt, identity: identity)
        }
    }

    private func cancelActiveResearchRequest() {
        guard var attempt = pendingQuestionAttempt, let current = conversation,
              let identity = requestIdentity(), identity.conversationID == current.id else { return }
        activeResearchRequestTask?.cancel()
        activeResearchRequestTask = nil
        pendingQuestionAttempt = nil
        isSending = false
        attempt.stoppedRevision = current.revision ?? 0
        retainQuestionFailure(attempt, error: URLError(.cancelled), conversationID: current.id)
        retainQuestionOnServer(attempt, in: current, identity: identity)
    }

    private func sendQuestion(_ attempt: ResearchQuestionAttempt, identity: NativeResearchRequestIdentity) async {
        guard !Task.isCancelled, isCurrent(identity), identity.conversationID == conversation?.id else { return }
        guard let id = conversation?.id, !isSending, !researchSendIsBlocked else {
            activeResearchRequestTask = nil
            return
        }
        let attempt = attempt.retryAttempt
        let messageIDsBeforeRequest = Set(conversation?.messages.map(\.id) ?? [])
        cacheQuestionAttempt(attempt, conversationID: id)
        // Clear only the composer text transferred to the recoverable attempt.
        if let saved = try? ResearchComposerDraftCache.load(cache: cache, accountID: identity.account.accountID, conversationID: id),
           saved.trimmingCharacters(in: .whitespacesAndNewlines) == attempt.question,
           (try? cache.load(ResearchQuestionAttempt.self, accountID: identity.account.accountID,
                            projectID: id, scope: ResearchQuestionAttempt.cacheScope))?.value.id == attempt.id {
            try? ResearchComposerDraftCache.save("", cache: cache, accountID: identity.account.accountID, conversationID: id)
        }
        isSending = true
        pendingQuestionAttempt = attempt
        failedQuestionAttempt = nil
        errorMessage = nil
        questionErrorMessage = nil
        defer {
            if !Task.isCancelled, isCurrent(identity) {
                if pendingQuestionAttempt?.id == attempt.id { pendingQuestionAttempt = nil }
                isSending = false
                activeResearchRequestTask = nil
            }
        }
        do {
            let updated = try await library.sendResearchMessage(
                conversationID: id,
                question: attempt.question,
                requestID: attempt.id,
                expectedRevision: conversation?.revision ?? 0,
                expectedEvidenceSetVersion: conversation?.evidenceSetVersion ?? 1,
                noteAttachments: attempt.noteAttachments, imageAttachments: attempt.imageAttachments
            )
            try Task.checkCancellation()
            guard isCurrent(identity) else { return }
            pendingQuestionAttempt = nil
            conversation = updated
            cacheConversation(updated)
            clearCachedQuestionAttempt(conversationID: id)
            await loadHistory(forceNetwork: true)
            guard isCurrent(identity) else { return }
            errorMessage = nil
            questionErrorMessage = nil
        } catch {
            guard !Task.isCancelled, isCurrent(identity) else { return }
            if let id = identity.conversationID, NativePrivateCachePolicy.requiresInvalidation(after: error) {
                invalidateConversationIfRequired(error, id: id)
                errorMessage = error.localizedDescription
                return
            }
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                retainQuestionFailure(attempt, error: URLError(.cancelled), conversationID: id)
                return
            }
            if let authoritative = ResearchAuthoritativeConversationRecovery.conversation(
                from: error,
                matching: id
            ) {
                guard !Task.isCancelled, isCurrent(identity) else { return }
                conversation = authoritative
                cacheConversation(authoritative)
                await loadHistory(forceNetwork: true)
                guard !Task.isCancelled, isCurrent(identity) else { return }
                if ResearchRequestReconciliation.containsCompletedRequest(
                    messages: authoritative.messages,
                    requestID: attempt.id,
                    question: attempt.question
                ) {
                    clearCachedQuestionAttempt(conversationID: id)
                    await library.refreshResearchTurnAllowance(showsErrors: false)
                    guard !Task.isCancelled, isCurrent(identity) else { return }
                    failedQuestionAttempt = nil
                    questionErrorMessage = nil
                } else {
                    retainQuestionFailure(attempt, error: error, conversationID: id)
                }
                return
            }
            guard ResearchRequestFailurePresentation.shouldReconcileCompletion(after: error) else {
                retainQuestionFailure(attempt, error: error, conversationID: id)
                await library.refreshResearchTurnAllowance(showsErrors: false)
                guard isCurrent(identity) else { return }
                return
            }
            // A network timeout can arrive after Research has completed on the
            // server. Reconcile before offering a retry; the same request ID
            // makes a retry idempotent if the first response was merely lost.
            if let authoritative = await completedConversationAfterLostResponse(
                conversationID: id,
                attempt: attempt,
                priorMessageIDs: messageIDsBeforeRequest
            ) {
                guard !Task.isCancelled, isCurrent(identity) else { return }
                conversation = authoritative
                cacheConversation(authoritative)
                clearCachedQuestionAttempt(conversationID: id)
                await loadHistory(forceNetwork: true)
                guard !Task.isCancelled, isCurrent(identity) else { return }
                await library.refreshResearchTurnAllowance(showsErrors: false)
                guard !Task.isCancelled, isCurrent(identity) else { return }
                errorMessage = nil
                questionErrorMessage = nil
            } else {
                guard !Task.isCancelled, isCurrent(identity) else { return }
                retainQuestionFailure(attempt, error: error, conversationID: id)
            }
        }
    }

    private func completedConversationAfterLostResponse(
        conversationID: String,
        attempt: ResearchQuestionAttempt,
        priorMessageIDs: Set<String>
    ) async -> ResearchConversation? {
        guard let identity = requestIdentity() else { return nil }
        for delay in [0, 2, 4, 6] {
            guard !Task.isCancelled, isCurrent(identity) else { return nil }
            if delay > 0 {
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch is CancellationError {
                    return nil
                } catch {
                    guard isCurrent(identity) else { return nil }
                    return nil
                }
            }
            guard !Task.isCancelled, isCurrent(identity) else { return nil }
            guard let authoritative = try? await library.researchConversation(id: conversationID) else {
                continue
            }
            guard !Task.isCancelled, isCurrent(identity) else { return nil }
            if ResearchRequestReconciliation.matchesCompletedAttempt(
                messages: authoritative.messages,
                requestID: attempt.id,
                question: attempt.question,
                priorMessageIDs: priorMessageIDs
            ) {
                return authoritative
            }
        }
        return nil
    }

    private func pinConversation(id: String, isPinned: Bool) async {
        guard isCurrentOwner, let owner, pendingHistoryPins[id] == nil, !isSending else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            pendingHistoryPins[id] = isPinned
        }
        do {
            let updated = try await library.pinResearchConversation(id: id, isPinned: isPinned)
            guard isCurrentOwner else { return }
            if var current = conversation, current.id == id {
                current.isPinned = updated.isPinned
                current.updatedAt = max(current.updatedAt, updated.updatedAt)
                conversation = current
                cacheConversation(current)
            } else if acceptsConversation(updated) {
                try? ResearchConversationCacheLifecycle.store(updated, cache: cache,
                    accountID: owner.accountID, conversationID: id)
            }
            if let index = summaries.firstIndex(where: { $0.id == id }) {
                var summary = updated.summary
                summary.historyContentFacts = summaries[index].historyContentFacts
                summary.historyHiddenAt = summaries[index].historyHiddenAt
                summaries[index] = summary
                let confirmed = [id: summary.isPinned == true]
                summaries = ResearchHistoryPresentation.applyingPins(confirmed, to: summaries)
                if let legacyIndex = historyLegacySummaries?.firstIndex(where: { $0.id == id }) {
                    historyLegacySummaries?[legacyIndex] = summary
                    historyLegacySummaries = historyLegacySummaries.map { ResearchHistoryPresentation.applyingPins(confirmed, to: $0) }
                }
                cacheHistory(summaries, accountID: owner.accountID)
            }
            pendingHistoryPins[id] = nil
        } catch {
            guard isCurrentOwner else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                pendingHistoryPins[id] = nil
            }
            errorMessage = error.localizedDescription
        }
    }

    private var normalizedRenameTitle: String {
        draftTitle.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func renameConversation(id: String, title: String) async {
        guard isCurrentOwner, let owner else { return }
        do {
            let updated = try await library.renameResearchConversation(id: id, title: title)
            guard isCurrentOwner else { return }
            let isOpen = conversation?.id == id
            let current = isOpen ? conversation : (try? ResearchConversationCacheLifecycle.load(
                ResearchConversation.self, cache: cache, accountID: owner.accountID, conversationID: id
            ))?.value
            if (current?.revision ?? 0) <= (updated.revision ?? 0),
               (ListTimestamp.date(from: current?.updatedAt ?? "") ?? .distantPast)
                   <= (ListTimestamp.date(from: updated.updatedAt) ?? .distantPast) {
                if isOpen {
                    conversation = updated
                    cacheConversation(updated)
                } else {
                    try? ResearchConversationCacheLifecycle.store(updated, cache: cache,
                        accountID: owner.accountID, conversationID: id)
                }
            }
            summaries = summaries.map(library.applyingConfirmedResearchTitle)
            historyLegacySummaries = historyLegacySummaries?.map(library.applyingConfirmedResearchTitle)
            cacheHistory(summaries, accountID: owner.accountID)
        } catch is CancellationError {
            return
        } catch {
            guard isCurrentOwner else { return }
            if conversation?.id == id, !library.researchHistoryIsPresented {
                errorMessage = error.localizedDescription
            } else {
                historyErrorMessage = error.localizedDescription
            }
        }
    }

    private func requestAssignment(_ projectID: String?) {
        guard projectFolderID == nil else { return }
        guard projectID != conversation?.primaryProjectID else { return }
        if conversation?.primaryProjectID != nil {
            pendingAssignmentProjectID = projectID
            showingAssignmentConfirmation = true
        } else {
            Task { await assignConversation(projectID: projectID, confirmed: false) }
        }
    }

    private func assignConversation(projectID: String?, confirmed: Bool) async {
        guard projectFolderID == nil else { return }
        guard let identity = requestIdentity(), identity.conversationID == conversation?.id else { return }
        guard let id = conversation?.id else { return }
        do {
            let updated = try await library.assignResearchConversation(
                id: id,
                projectID: projectID,
                confirmMove: confirmed
            )
            guard isCurrent(identity) else { return }
            conversation = updated
            cacheConversation(updated)
            await loadHistory(forceNetwork: true)
            guard isCurrent(identity) else { return }
        } catch {
            guard isCurrent(identity) else { return }
            if let id = identity.conversationID, NativePrivateCachePolicy.requiresInvalidation(after: error) {
                invalidateConversationIfRequired(error, id: id)
                errorMessage = error.localizedDescription
                return
            }
            errorMessage = error.localizedDescription
        }
    }

    private func deleteConversation(id: String) async {
        guard let identity = requestIdentity(), deletingConversationID == nil else { return }
        deletingConversationID = id
        defer { if isCurrentOwner && deletingConversationID == id { deletingConversationID = nil } }

        let destinationConversationID = ResearchConversationDeletionRoute.destinationConversationID(
            activeConversationID: library.activeResearchConversationID,
            deletingConversationID: id
        )
        if destinationConversationID != library.activeResearchConversationID {
            // Leave the detail route immediately. Any in-flight load for the deleted
            // conversation is invalidated when the active conversation changes, so a
            // late response cannot repaint the detail screen with an error state.
            conversation = nil
            failedQuestionAttempt = nil
            pendingQuestionAttempt = nil
            questionErrorMessage = nil
            library.activeResearchConversationID = destinationConversationID
        }

        do {
            try await library.deleteResearchConversation(id: id)
            guard isCurrentOwner else { return }
            try? ResearchConversationCacheLifecycle.removeDeletedConversation(
                cache: cache, accountID: identity.account.accountID, conversationID: id
            )
            removeHistoryConversation(id: id, accountID: identity.account.accountID)
            if library.activeResearchConversationID == id { library.activeResearchConversationID = nil }
            await loadHistory(forceNetwork: true)
        } catch {
            guard isCurrentOwner else { return }
            await loadHistory(forceNetwork: true)
            guard isCurrentOwner else { return }
            errorMessage = "Couldn’t delete that conversation. Try again."
        }
    }

    private func deleteSelectedConversations(ids: [String]) async {
        guard isCurrentOwner, let owner, !isDeletingHistoryBatch, deletingConversationID == nil else { return }
        isDeletingHistoryBatch = true
        defer { isDeletingHistoryBatch = false }
        // A list refresh started before deletion must not restore deleted rows.
        historyLoadID = nil
        isLoadingHistory = false
        isLoadingMoreHistory = false
        let result = await ResearchDeletionBatch.run(
            conversationIDs: ids,
            canContinue: { isCurrentOwner },
            delete: { id in try await library.deleteResearchConversation(id: id) },
            didDelete: { id in
                try? ResearchConversationCacheLifecycle.removeDeletedConversation(
                    cache: cache, accountID: owner.accountID, conversationID: id
                )
                selectedHistoryIDs.remove(id)
                removeHistoryConversation(id: id, accountID: owner.accountID)
            }
        )
        guard isCurrentOwner, !Task.isCancelled else { return }
        await loadHistory(forceNetwork: true, allowDuringDeletion: true)
        guard isCurrentOwner else { return }
        selectedHistoryIDs.formIntersection(Set(summaries.map(\.id)))
        if result.failedIDs.isEmpty {
            finishSelectingHistory()
        } else {
            errorMessage = "Deleted \(result.deletedIDs.count) of \(ids.count) conversations. \(result.failedIDs.count) couldn’t be deleted and remain selected. Try again."
        }
    }

    private func cacheHistory(_ history: [ResearchConversationSummary], accountID: String, replacingAll: Bool = false) {
        guard isCurrentOwner, owner?.accountID == accountID,
              historyProjectID == nil || projectFolderID != nil else { return }
        let existing = (try? cache.load(
            [ResearchConversationSummary].self, accountID: accountID,
            projectID: "all-research", scope: "research-history"
        ))?.value ?? []
        // A first page is not a complete account snapshot. Keep older offline
        // rows until a complete list or an explicit deletion supersedes them.
        let retained: [ResearchConversationSummary]
        if let scopedProjectID {
            retained = NativeResearchHistory.mergingProjectPage(history, into: existing,
                projectID: scopedProjectID,
                replacingProject: replacingAll)
        } else {
            retained = replacingAll ? history : NativeResearchHistory.appending(existing, to: history)
        }
        try? cache.store(
            retained.map(library.applyingConfirmedResearchTitle),
            accountID: accountID,
            projectID: "all-research",
            scope: "research-history"
        )
    }

    private func removeHistoryConversation(id: String, accountID: String) {
        guard isCurrentOwner, owner?.accountID == accountID else { return }
        historyLoadID = UUID()
        isLoadingHistory = false
        isLoadingMoreHistory = false
        summaries.removeAll { $0.id == id }
        selectedHistoryIDs.remove(id)
        historyLegacySummaries?.removeAll { $0.id == id }
        historyPreviews.removeValue(forKey: id)
        historyPreviewRevisions.removeValue(forKey: id)
        if let legacy = historyLegacySummaries { historyHasMore = legacy.count > summaries.count }
        // Deletion must update the account cache even while a Project/search
        // filter is active; saving the visible subset would discard other rows.
        if let cached = try? cache.load(
            [ResearchConversationSummary].self, accountID: accountID,
            projectID: "all-research", scope: "research-history"
        ) {
            try? cache.store(cached.value.filter { $0.id != id }, accountID: accountID,
                             projectID: "all-research", scope: "research-history")
        }
    }

    private func invalidateHistoryCache(accountID: String) {
        guard isCurrentOwner, owner?.accountID == accountID else { return }
        historyLoadID = UUID()
        isLoadingHistory = false
        isLoadingMoreHistory = false
        summaries = []
        historyLegacySummaries = nil
        historyNextCursor = nil
        historyHasMore = false
        historyLoadedFilterKey = nil
        historyPreviews = [:]
        historyPreviewRevisions = [:]
        try? cache.remove(accountID: accountID, projectID: "all-research", scope: "research-history")
    }

    private func cacheConversation(_ conversation: ResearchConversation) {
        guard isCurrentOwner, let owner else { return }
        guard acceptsConversation(conversation) else {
            returnToProjectHistory()
            return
        }
        // Every accepted mutation invalidates reads begun before its publication.
        // Account/conversation identity alone cannot detect an older same-route GET.
        conversationPublicationID = UUID()
        historyPreviewRevisions.removeValue(forKey: conversation.id)
        try? ResearchConversationCacheLifecycle.store(
            conversation,
            cache: cache,
            accountID: owner.accountID,
            conversationID: conversation.id
        )
    }

    private func retainQuestionFailure(_ attempt: ResearchQuestionAttempt, error: Error, conversationID: String) {
        let failed = attempt.recordingFailure(error)
        cacheQuestionAttempt(failed, conversationID: conversationID)
        failedQuestionAttempt = failed
        questionErrorMessage = failed.recoveryMessage
    }

    private func persistComposerDraft(_ text: String) {
        guard isCurrentOwner, let owner, let id = conversation?.id,
              id == library.activeResearchConversationID else { return }
        let failureMessage = "This draft could not be saved on this device. Keep Assistant open and try editing again."
        do {
            try ResearchComposerDraftCache.save(text, cache: cache, accountID: owner.accountID, conversationID: id)
            if questionErrorMessage == failureMessage { questionErrorMessage = nil }
        } catch {
            questionErrorMessage = failureMessage
        }
    }

    private func cacheQuestionAttempt(_ attempt: ResearchQuestionAttempt, conversationID: String) {
        guard isCurrentOwner, let owner else { return }
        try? cache.store(
            attempt,
            accountID: owner.accountID,
            projectID: conversationID,
            scope: ResearchQuestionAttempt.cacheScope
        )
    }

    private func clearCachedQuestionAttempt(conversationID: String) {
        guard isCurrentOwner, let owner else { return }
        try? cache.remove(
            accountID: owner.accountID,
            projectID: conversationID,
            scope: ResearchQuestionAttempt.cacheScope
        )
    }

    private func restoreCachedQuestionAttempt(
        for conversation: ResearchConversation,
        accountID: String
    ) {
        guard pendingQuestionAttempt == nil else { return }
        let saved = try? cache.load(ResearchQuestionAttempt.self, accountID: accountID,
                                    projectID: conversation.id, scope: ResearchQuestionAttempt.cacheScope)
        let attempt = ResearchQuestionAttempt.recover(messages: conversation.messages, cached: saved?.value)
        if let cached = saved?.value,
           ResearchRequestReconciliation.containsCompletedRequest(messages: conversation.messages, requestID: cached.id, question: cached.question) {
            clearCachedQuestionAttempt(conversationID: conversation.id)
        }
        failedQuestionAttempt = attempt
        questionErrorMessage = attempt?.recoveryMessage

    }
}

private struct ResearchDisclosureAcknowledgementSheet: View {
    let onCancel: () -> Void
    let onContinue: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Before you use Assistant")
                        .font(.title2.weight(.bold))
                    Label("What is sent", systemImage: "arrow.up.doc")
                        .font(.headline)
                    Text(ResearchTrustCopy.firstUseDisclosure)
                        .foregroundStyle(.secondary)
                    Label("How to rely on it", systemImage: "checkmark.shield")
                        .font(.headline)
                    Text("per codes is AI-assisted research, not an official interpretation or professional opinion. Verify cited sources, source status, and Project facts before filing, design, permitting, or construction reliance.")
                        .foregroundStyle(.secondary)
                    Link("Read the Privacy Policy", destination: URL(string: "https://per.codes/privacy")!)
                    Spacer()
                    Button("Allow sharing with OpenAI", action: onContinue)
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                    Button("Cancel", role: .cancel, action: onCancel)
                        .frame(maxWidth: .infinity)
                }
                .padding(20)
            }
            .navigationTitle("Assistant Notice")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled()
        }
    }
}

private struct ResearchFeedbackSheet: View {
    let onCancel: () -> Void
    let onSubmit: (String, String?, String, String, String) -> Void
    @State private var category = "incorrect_misleading"
    @State private var comment = ""
    @State private var usefulness = ""
    @State private var outsideChecking = ""
    @State private var supportingReference = ""

    init(existingFeedback: ResearchFeedback?, onCancel: @escaping () -> Void, onSubmit: @escaping (String, String?, String, String, String) -> Void) {
        self.onCancel = onCancel
        self.onSubmit = onSubmit
        let existingCategory = existingFeedback?.category
        _category = State(initialValue: existingCategory == "helpful" ? "incorrect_misleading" : existingCategory ?? "incorrect_misleading")
        _comment = State(initialValue: existingFeedback?.userComment ?? "")
        _usefulness = State(initialValue: existingFeedback?.usefulness ?? "")
        _outsideChecking = State(initialValue: existingFeedback?.outsideChecking ?? "")
        _supportingReference = State(initialValue: existingFeedback?.supportingReference ?? "")
    }

    private let categories = [
        ("helpful", "Helpful"),
        ("too_slow", "Too slow"),
        ("too_verbose", "Too much explanation"),
        ("incorrect_misleading", "Incorrect or misleading"),
        ("missing_information", "Missing important information"),
        ("citation_problem", "Citation problem"),
        ("other", "Other")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Picker("Feedback", selection: $category) {
                    ForEach(categories, id: \.0) { value, label in
                        Text(label).tag(value)
                    }
                }
                Picker("Could you use this answer?", selection: $usefulness) {
                    Text("Not rated").tag("")
                    Text("Yes, as written").tag("usable_as_is")
                    Text("After corrections").tag("needed_correction")
                    Text("No").tag("not_usable")
                }
                Picker("Outside checking required", selection: $outsideChecking) {
                    Text("Not rated").tag("")
                    Text("None").tag("none")
                    Text("Brief checking").tag("brief")
                    Text("Substantial checking").tag("substantial")
                }
                TextField("Supporting section or official source (optional)", text: $supportingReference)
                TextField("Optional details", text: $comment, axis: .vertical)
                    .lineLimit(3...8)
                Text("Reports help per codes investigate and improve Assistant answers. Internal review notes are never shown here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("Assistant feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Submit") {
                        let normalized = comment.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSubmit(category, normalized.isEmpty ? nil : normalized, usefulness, outsideChecking, supportingReference)
                    }
                }
            }
        }
    }
}

private struct ResearchVisualReviewSheet: View {
    let review: ResearchSelectionReviewResponse
    let onCancel: () -> Void
    let onConfirm: ([String]) -> Void
    @State private var selectedSourceIDs: Set<String> = []

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Review official visual evidence")
                            .font(.title2.weight(.bold))
                        Text("Choose the official images Assistant should analyze with this passage.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("Select up to \(review.maximumVisualSelections) official images.")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }

                    ForEach(review.visualSources) { source in
                        visualSourceButton(source)
                    }

                    Text("per codes will preserve the exact selected image bytes and their integrity identity with the evidence record.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(ResearchTrustCopy.visualEvidenceDisclosure)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("research-visual-openai-disclosure")
                }
                .padding(18)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    onConfirm(review.visualSources.compactMap { source in
                        selectedSourceIDs.contains(source.id) ? source.id : nil
                    })
                } label: {
                    Text(confirmButtonTitle)
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .foregroundStyle(Color(uiColor: .systemBackground))
                        .background(Color.appChrome, in: RoundedRectangle(cornerRadius: 16))
                }
                .disabled(selectedSourceIDs.isEmpty)
                .opacity(selectedSourceIDs.isEmpty ? 0.45 : 1)
                .padding(16)
            }
            .codeNavigationTopScrollEdge()
            .codeTransparentBottomScrollEdge()
            .navigationTitle("Visual Evidence")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onCancel) { Image(systemName: "xmark") }
                        .accessibilityLabel("Cancel")
                }
            }
            .interactiveDismissDisabled()
        }
    }

    private var confirmButtonTitle: String {
        let count = selectedSourceIDs.count
        guard count > 0 else { return "Select an image" }
        return "Add passage with \(count) image\(count == 1 ? "" : "s")"
    }

    private func visualSourceButton(_ source: ResearchVisualSource) -> some View {
        let selected = selectedSourceIDs.contains(source.id)
        let selectionLimitReached = selectedSourceIDs.count >= review.maximumVisualSelections
        return Button {
            if selected {
                selectedSourceIDs.remove(source.id)
            } else if !selectionLimitReached {
                selectedSourceIDs.insert(source.id)
            }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                AsyncImage(url: source.resolvedAssetURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFit()
                    case .failure:
                        ContentUnavailableView(
                            "Preview unavailable",
                            systemImage: "photo",
                            description: Text("The official image can still be selected by its verified identity.")
                        )
                    case .empty:
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 140)
                    @unknown default:
                        EmptyView()
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 120, maxHeight: 300)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? Color.appChrome : Color.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(source.assetName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("\(formattedByteLength(source.byteLength)) · integrity \(source.contentHash.prefix(12))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .background(
                selected ? Color.appChrome.opacity(0.14) : Color.secondary.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 16)
            )
        }
        .buttonStyle(.plain)
        .disabled(!selected && selectionLimitReached)
        .accessibilityLabel("\(selected ? "Deselect" : "Select") official image \(source.assetName)")
    }

    private func formattedByteLength(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }
}

private struct ResearchFormattedNarrative: View, Equatable {
    private struct Block: Identifiable {
        enum Kind {
            case paragraph(String)
            case heading(String)
            case list([String])
            case quote(String)
            case table(header: [String], rows: [[String]])
        }

        let id: Int
        let kind: Kind
    }

    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Self.blocks(in: text)) { block in
                switch block.kind {
                case .paragraph(let value):
                    inlineText(value)
                case .heading(let value):
                    inlineText(value)
                        .font(.headline)
                        .padding(.top, 2)
                case .list(let items):
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("•")
                                inlineText(item)
                            }
                        }
                    }
                case .quote(let value):
                    HStack(alignment: .top, spacing: 10) {
                        Rectangle()
                            .fill(Color.secondary.opacity(0.45))
                            .frame(width: 3)
                        inlineText(value)
                            .foregroundStyle(.secondary)
                    }
                case .table(let header, let rows):
                    narrativeTable(header: header, rows: rows)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inlineText(_ value: String) -> Text {
        var attributed = (try? AttributedString(markdown: value)) ?? AttributedString(value)
        let visibleText = String(attributed.characters)
        let range = NSRange(visibleText.startIndex..., in: visibleText)
        let markers = Self.inlineCitationPattern.matches(in: visibleText, range: range)
        for marker in markers {
            guard let token = Range(marker.range, in: visibleText),
                  let label = Range(marker.range(at: 1), in: visibleText),
                  let start = AttributedString.Index(token.lowerBound, within: attributed),
                  let end = AttributedString.Index(token.upperBound, within: attributed),
                  !attributed[start..<end].runs.contains(where: {
                      $0.link != nil || $0.inlinePresentationIntent?.contains(.code) == true
                  }) else { continue }
            attributed[start..<end].link = URL(string: "permitext-research-citation:\(visibleText[label])")
        }
        return Text(attributed)
    }

    private static let inlineCitationPattern = try! NSRegularExpression(pattern: #"\[(S[1-9][0-9]*)\]"#)

    private func narrativeTable(header: [String], rows: [[String]]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(header.enumerated()), id: \.offset) { _, value in
                        inlineText(value)
                            .font(.subheadline.weight(.bold))
                            .frame(width: 170, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                    }
                }
                Divider()
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, value in
                            inlineText(value)
                                .frame(width: 170, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                        }
                    }
                    Divider()
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Assistant answer comparison table")
    }

    private static func blocks(in value: String) -> [Block] {
        value
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .enumerated()
            .map { index, rawBlock in
                let lines = rawBlock
                    .components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                if let table = tableValue(lines) {
                    return Block(id: index, kind: .table(header: table.header, rows: table.rows))
                }
                if lines.count == 1,
                   let marker = lines[0].range(of: #"^#{2,4}\s+"#, options: .regularExpression) {
                    return Block(id: index, kind: .heading(String(lines[0][marker.upperBound...])))
                }
                if !lines.isEmpty, lines.allSatisfy({ $0.hasPrefix("- ") || $0.hasPrefix("* ") }) {
                    return Block(id: index, kind: .list(lines.map { String($0.dropFirst(2)) }))
                }
                if !lines.isEmpty, lines.allSatisfy({ $0.hasPrefix(">") }) {
                    let quote = lines.map {
                        String($0.dropFirst()).trimmingCharacters(in: .whitespaces)
                    }.joined(separator: "\n")
                    return Block(id: index, kind: .quote(quote))
                }
                return Block(id: index, kind: .paragraph(rawBlock))
            }
    }

    private static func tableValue(_ lines: [String]) -> (header: [String], rows: [[String]])? {
        guard lines.count >= 3, lines.allSatisfy({ $0.contains("|") }) else { return nil }
        let header = tableCells(lines[0])
        let separator = tableCells(lines[1])
        guard header.count >= 2,
              separator.count == header.count,
              separator.allSatisfy(isTableSeparator) else { return nil }
        let rows = lines.dropFirst(2).map(tableCells)
        guard rows.allSatisfy({ $0.count == header.count }) else { return nil }
        return (header, rows)
    }

    private static func tableCells(_ line: String) -> [String] {
        var normalized = line.trimmingCharacters(in: .whitespaces)
        if normalized.hasPrefix("|") { normalized.removeFirst() }
        if normalized.hasSuffix("|") { normalized.removeLast() }
        return normalized
            .split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isTableSeparator(_ value: String) -> Bool {
        let normalized = value.trimmingCharacters(in: .whitespaces)
        return normalized.filter { $0 == "-" }.count >= 3 &&
            normalized.allSatisfy { $0 == "-" || $0 == ":" }
    }
}

private struct ResearchAnswerFactRow {
    enum Group: String, CaseIterable {
        case building = "Building & code"
        case zoning = "Zoning"
        case custom = "Custom facts"
        case projectContext = "Project context"
    }

    var group: Group = .projectContext
    var title: String?
    var value: String
    var originalWording: String?
    var isProjectNarrative = false

    init(_ text: String, parseProjectFact: Bool = true) {
        value = text
        guard parseProjectFact else { return }

        let narrativePrefix = "Additional Project facts (user wording; not independently verified): "
        if text.hasPrefix(narrativePrefix) {
            value = String(text.dropFirst(narrativePrefix.count))
            isProjectNarrative = true
            return
        }

        let projection = text.hasPrefix("Unknown: ") ? String(text.dropFirst("Unknown: ".count)) : text
        let prefixes: [(String, Group)] = [
            ("Building / Code Fact — ", .building), ("Zoning Fact — ", .zoning), ("Custom Fact — ", .custom)
        ]
        guard let (prefix, group) = prefixes.first(where: { projection.hasPrefix($0.0) }) else { return }
        let content = projection.dropFirst(prefix.count)
        let source = content.range(of: " Original user/source wording: ")
        let fact = source.map { content[..<$0.lowerBound] } ?? content
        guard let separator = fact.range(of: ": "),
              let status = fact.range(of: " (", options: .backwards),
              separator.upperBound < status.lowerBound,
              fact.hasSuffix(").") else { return }
        let qualification = fact[status.upperBound...].dropLast(2)
        let knownStatuses = ["user-stated;", "user-confirmed;", "sourced data;", "unknown;", "rejected;"]
        guard knownStatuses.contains(where: { qualification.hasPrefix($0) }) else { return }

        self.group = group
        title = String(fact[..<separator.lowerBound])
        value = String(fact[separator.upperBound..<status.lowerBound])
        originalWording = source.map { String(content[$0.upperBound...]) }
    }
}

private struct ResearchAnswerView: View {
    let answer: ResearchAnswer
    let feedback: ResearchFeedback?
    let isSavingFeedback: Bool
    let onHelpful: () -> Void
    let onReportProblem: () -> Void
    let onAddToNotebook: () -> Void
    let notebookActionID: String
    let onOpenInlineCitation: (String) -> Void
    let onReply: (String) -> Void
    let onOpenCitation: (ResearchCitation) -> Void
    @State private var didCopy = false
    @State private var showsSourcesAndDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var reportedProblem: Bool { feedback.map { $0.category != "helpful" } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if answer.researchEngine?.hasPrefix("research-v2") != true,
               answer.authorityStatus != "supported_by_enacted_text",
               let authorityLabel = answer.researchAuthorityLabel,
               authorityLabel != "Assistant" {
                Text(authorityLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                    .accessibilityIdentifier("research-answer-authority-status")
            }
            ResearchFormattedNarrative(text: primaryNarrative)
                .equatable()
                .environment(\.openURL, OpenURLAction { url in
                    guard url.scheme == "permitext-research-citation" else { return .systemAction }
                    let citationID = url.absoluteString.dropFirst("permitext-research-citation:".count)
                    onOpenInlineCitation(String(citationID))
                    return .handled
                })
                .font(.body)
                .textSelection(.enabled)
            if !answer.missingFacts.isEmpty {
                Text("Project facts still needed").font(.headline)
                ForEach(Array(answer.missingFacts.enumerated()), id: \.offset) { _, fact in
                    VStack(alignment: .leading) {
                        Text(fact)
                        Button("Reply") { onReply(fact) }.accessibilityLabel("Reply to \(fact)")
                    }
                }
            }
            if let nextQuestion = answer.followUpQuestions.first,
               !nextQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !primaryNarrative.contains(nextQuestion) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("To continue").font(.headline)
                    Text(nextQuestion).textSelection(.enabled)
                    Text("Reply below with what you know. If you’re unsure, say so.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("research-next-question")
            }
            if answer.researchEngine?.hasPrefix("research-v2") == true {
                Text(answer.verification?.pass == true ? "AI reviewed · Check cited text" : "Incomplete")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("research-review-status")
            }
            HStack(spacing: 0) {
                answerAction("Sources & details", systemImage: "doc.text") {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        showsSourcesAndDetails.toggle()
                    }
                }
                .accessibilityValue(showsSourcesAndDetails ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("research-answer-details-toggle")
                answerAction(didCopy ? "Copied" : ResearchTrustCopy.copyAnswerAction, systemImage: didCopy ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = primaryNarrative
                    didCopy = true
                }
                answerAction("Helpful", systemImage: feedback?.category == "helpful" ? "hand.thumbsup.fill" : "hand.thumbsup", action: onHelpful)
                    .accessibilityAddTraits(feedback?.category == "helpful" ? .isSelected : [])
                    .disabled(isSavingFeedback)
                answerAction(ResearchTrustCopy.reportProblemAction,
                             systemImage: reportedProblem ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                             action: onReportProblem)
                    .accessibilityAddTraits(reportedProblem ? .isSelected : [])
                    .disabled(isSavingFeedback)
                answerAction("Add answer and source", systemImage: "note.text.badge.plus", action: onAddToNotebook)
                    .accessibilityIdentifier(notebookActionID)
            }
            .foregroundStyle(.secondary)
            .buttonStyle(.plain)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("research-answer-actions")
            if showsSourcesAndDetails {
                sourcesAndDetails
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .move(edge: .top)),
                        removal: .opacity
                    ))
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topLeading) {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Assistant answer ready")
                .accessibilityIdentifier("research-answer")
                .allowsHitTesting(false)
        }
    }

    private func answerAction(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ToolbarActionIcon(systemImage: systemImage)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }

    private var sourcesAndDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                projectFactsDisclosure
                citedSourcesDisclosure
                if hasReviewDetails {
                    detailsDisclosure("Review details") {
                        supportedPointsSection(answer.supportedPoints)
                        answerSection("Assumptions used", items: answer.assumptions)
                        answerSection("Questions that would materially advance this answer", items: answer.followUpQuestions)
                        answerSection("Related evidence to add", items: answer.additionalEvidenceNeeded)
                        supportingSourcesSection
                    }
                }
                sourceInformation
            }
            Divider()
            Text("AI assisted answer. Verify text.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var primaryNarrative: String {
        answer.narrativeText
    }

    private var hasReviewDetails: Bool {
        !answer.supportedPoints.isEmpty ||
            !answer.assumptions.isEmpty ||
            !answer.followUpQuestions.isEmpty ||
            !answer.additionalEvidenceNeeded.isEmpty ||
            !(answer.supportingSources ?? []).isEmpty
    }

    private var hasFactUsage: Bool {
        let usage = answer.factUsage
        return !(usage?.projectContext ?? []).isEmpty ||
            !(usage?.conversation ?? []).isEmpty ||
            !(usage?.other ?? []).isEmpty
    }

    private func detailsDisclosure<Content: View>(
        _ title: String, @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .tint(.secondary)
    }

    @ViewBuilder
    private var projectFactsDisclosure: some View {
        if let usage = answer.factUsage, hasFactUsage {
            detailsDisclosure("Facts used in this answer") {
                let projectFacts = (usage.projectContext ?? []).map { ResearchAnswerFactRow($0) }
                ForEach(ResearchAnswerFactRow.Group.allCases, id: \.self) { group in
                    factRows(group.rawValue, rows: projectFacts.filter { $0.group == group })
                }
                factRows("Assistant conversation", rows: (usage.conversation ?? []).map { ResearchAnswerFactRow($0, parseProjectFact: false) })
                factRows("Other supplied facts", rows: (usage.other ?? []).map { ResearchAnswerFactRow($0, parseProjectFact: false) })
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("research-answer-facts-used")
        }
    }

    @ViewBuilder
    private func factRows(_ heading: String, rows: [ResearchAnswerFactRow]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(heading)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 2)
                ForEach(rows.indices, id: \.self) { index in
                    let row = rows[index]
                    if index > 0 { Divider() }
                    if row.isProjectNarrative {
                        detailsDisclosure("Project narrative") {
                            ResearchFormattedNarrative(text: row.value)
                                .foregroundStyle(.primary)
                        }
                        .padding(.vertical, 6)
                    } else if let title = row.title {
                        ProjectFactRowLayout {
                            Text(title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                        } value: { alignment in
                            VStack(alignment: alignment, spacing: 3) {
                                Text(row.value).foregroundStyle(.primary)
                                if let originalWording = row.originalWording {
                                    Text("Original user/source wording")
                                        .font(.caption.weight(.semibold))
                                        .padding(.top, 3)
                                    Text(originalWording).font(.caption)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Text(row.value)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .padding(.vertical, 6)
                    }
                }
            }
            .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private var citedSourcesDisclosure: some View {
        if !answer.citations.isEmpty {
            detailsDisclosure("Cited sources") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(answer.citations.indices, id: \.self) { index in
                        if index > 0 { Divider() }
                        let citation = answer.citations[index]
                        Button {
                            onOpenCitation(citation)
                        } label: {
                            HStack(alignment: .center, spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(citationLabel(citation))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if let title = citationTitle(citation) {
                                        Text(title).font(.subheadline).foregroundStyle(.primary)
                                    }
                                    if let metadata = citationMetadata(citation) { Text(metadata) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, 8)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens in Reader")
                        .accessibilityIdentifier(citationAccessibilityIdentifier(citation))
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("research-answer-cited-sources")
        }
    }

    @ViewBuilder
    private var sourceInformation: some View {
        let basis = answer.codeBasis
        let searched = basis?.searchedCorpora ?? []
        let pinned = basis?.pinnedCorpora ?? []
        let notes = basis.flatMap(ResearchSourcePresentation.disclosureNotes)?
            .components(separatedBy: " · ")
            .filter { $0 != "Project default applied" }
            .joined(separator: " · ")
        let limitation = basis?.limitation
        if !searched.isEmpty || !pinned.isEmpty || notes?.isEmpty == false || limitation?.isEmpty == false {
            detailsDisclosure("Source editions & scope") {
                if let notes, !notes.isEmpty { Text(notes) }
                if let limitation, !limitation.isEmpty { Text(limitation) }
                corpusRows(searched)
                if !pinned.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Explicit evidence reviewed")
                            .fontWeight(.semibold)
                            .foregroundStyle(.primary)
                        corpusRows(pinned)
                    }
                }
            }
            .textSelection(.enabled)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("research-answer-corpus-metadata")
        }
    }

    @ViewBuilder
    private func corpusRows(_ corpora: [ResearchCorpusBasis]) -> some View {
        if !corpora.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(corpora.indices, id: \.self) { index in
                    let corpus = corpora[index]
                    let name = corpus.label ?? corpus.codeEdition ?? corpus.id ?? "Code library"
                    let applicability = answer.researchApplicabilityStatusLabel(corpus.applicabilityStatus)
                    let edition = ResearchSourcePresentation.editionDetail(corpus.codeEdition, after: name, applicability: applicability)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).foregroundStyle(.primary)
                        if let edition { Text(edition) }
                        Text(applicability)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var supportingSourcesSection: some View {
        let sources = answer.supportingSources ?? []
        if !sources.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text("Supporting context — noncontrolling")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                ForEach(Array(sources.enumerated()), id: \.offset) { _, source in
                    let claim = source.claim?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let label = "• " + [source.displayTitle, claim]
                        .compactMap { $0 }
                        .filter { !$0.isEmpty }
                        .joined(separator: ": ")
                    if let url = source.webURL {
                        Link(label, destination: url)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityLabel("Open \(source.displayTitle)")
                    } else {
                        Text(label)
                    }
                }
            }
            .accessibilityIdentifier("research-answer-supporting-context")
        }
    }

    @ViewBuilder
    private func supportedPointsSection(_ points: [ResearchSupportedPoint]) -> some View {
        if !points.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("What the cited evidence establishes")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                ForEach(points, id: \.self) { point in
                    Text(
                        "\u{2022} " + [evidenceRoleLabel(point.evidenceRole), point.heading, point.explanation]
                            .compactMap { $0 }
                            .filter { !$0.isEmpty }
                            .joined(separator: " \u{2014} ")
                    )
                    .accessibilityIdentifier(supportedPointAccessibilityIdentifier(point.evidenceRole))
                }
            }
        }
    }

    @ViewBuilder
    private func answerSection(_ title: String, items: [String]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                ForEach(items, id: \.self) { item in
                    Text("• \(item)")
                }
            }
        }
    }

    private func citationLabel(_ citation: ResearchCitation) -> String {
        guard let section = citation.sectionNumber, !section.isEmpty else {
            return citation.title ?? citation.codePrefix ?? "Source"
        }
        return [citation.codePrefix, "§ \(section)"].compactMap { $0 }.joined(separator: " ")
    }

    private func citationTitle(_ citation: ResearchCitation) -> String? {
        guard let section = citation.sectionNumber, !section.isEmpty else { return nil }
        return ResearchSource.sectionTitle(citation.title, number: section, codePrefix: citation.codePrefix)
    }

    private func citationMetadata(_ citation: ResearchCitation) -> String? {
        let code = citation.corpusLabel?.components(separatedBy: " — ").first ?? citation.codePrefix
        let yearPattern = #"\b(?:19|20)\d{2}\b"#
        if let code, code.range(of: yearPattern, options: .regularExpression) != nil { return code }

        let year = [citation.codeEdition, citation.codeVersion].compactMap { edition -> String? in
            guard let edition, let range = edition.range(of: yearPattern, options: .regularExpression) else { return nil }
            return String(edition[range])
        }.first
        let metadata = [code, year].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return metadata.isEmpty ? nil : metadata
    }

    private func citationAccessibilityIdentifier(_ citation: ResearchCitation) -> String {
        let identity = citation.sectionID ?? citation.sourceID ?? citation.id
        let safeIdentity = identity.map { character in
            character.isLetter || character.isNumber ? character : "-"
        }
        return "research-citation-\(String(safeIdentity))"
    }

    private func evidenceRoleLabel(_ role: String?) -> String {
        switch role?.lowercased() {
        case "contextual": return "Context"
        case "supporting": return "Supporting"
        default: return "Governing"
        }
    }

    private func supportedPointAccessibilityIdentifier(_ role: String?) -> String {
        switch role?.lowercased() {
        case "contextual": return "research-supported-point-contextual"
        case "supporting": return "research-supported-point-supporting"
        default: return "research-supported-point-governing"
        }
    }
}

#if DEBUG
#Preview {
    ResearchView()
        .environmentObject(CodeLibraryViewModel())
}
#endif

private enum AssistantPassageMode: String, CaseIterable, Identifiable {
    case reader = "Choose from Reader"
    case notes = "Notes"

    var id: Self { self }
    var icon: String {
        switch self {
        case .reader: "book"
        case .notes: "note.text"
        }
    }
}

struct AssistantPassage: Equatable {
    let original: ResearchSelectionRequest
    let title: String
    var request: ResearchSelectionRequest

    init?(title: String, version: String, sectionID: Int64, text: String) {
        let excerpt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !excerpt.isEmpty, !version.isEmpty else { return nil }
        self.title = title
        original = ResearchSelectionRequest(sectionID: String(sectionID), selectedText: excerpt,
                                           codeVersion: UserContentSyncCodeVersion.server(version))
        request = original
    }
}

private struct AssistantSectionChoice: Hashable {
    let version: String
    let id: Int64
    let label: String
}

private extension BundledCodeVersion {
    var pickerLines: [String] {
        let name = codeVersion
            .replacingOccurrences(of: "NYC ", with: "")
            .replacingOccurrences(of: "CONSTRUCTION CODES", with: "Construction Codes")
            .replacingOccurrences(of: " — ", with: " - ")
        return name.components(separatedBy: " - ")
    }
}

private extension View {
    func pickerClose(_ label: String, _ close: @escaping () -> Void) -> some View {
        codeNavigationTopScrollEdge()
            .codeTransparentBottomScrollEdge()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: close) { Image(systemName: "xmark") }
                        .accessibilityLabel(label)
                }
            }
    }
}

private struct SentReview: Identifiable {
    let id = UUID()
    let notes: [AssistantNoteAttachment]
    let passages: [ResearchSource]
    var photos: [AssistantPhoto] = []
    var count: Int { notes.count + passages.count + photos.count }
}

private struct AssistantAttachmentReview: View {
    var sent: SentReview? = nil
    @Binding var photos: [AssistantPhoto]
    @State private var selectedPhoto: AssistantPhoto?
    @Binding var stagedNotes: [AssistantNoteAttachment]
    @Binding var stagedPassages: [AssistantPassage]
    @Environment(\.dismiss) private var dismiss

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = 0
    @State private var reading = false

    private var passages: [(title: String, text: String)] {
        if let sent {
            return sent.passages.map { source in
                (source.attachmentTitle, source.selectedText ?? "")
            }
        }
        return stagedPassages.map { ($0.title, $0.request.selectedText) }
    }

    private var count: Int { stagedNotes.count + passages.count }

    var body: some View {
        NavigationStack {
            ScrollView { attachmentCards.padding() }
                .navigationTitle("Attachments")
                .pickerClose("Close attachments") { dismiss() }
                .navigationDestination(isPresented: $reading) {
                    if count > 0 { preview }
                }
        }
        .fullScreenCover(item: $selectedPhoto, onDismiss: {
            if count + photos.count == 0 { dismiss() }
        }) { selected in
            AssistantGallery(photos: $photos, initial: selected.id, editable: sent == nil)
        }
        .onChange(of: count + photos.count) { _, remaining in
            if remaining == 0 && selectedPhoto == nil { dismiss() }
        }
    }

    private func remove(at index: Int) {
        guard (0..<count).contains(index) else { return }
        if index < stagedNotes.count {
            stagedNotes.remove(at: index)
        } else {
            stagedPassages.remove(at: index - stagedNotes.count)
        }
        position = min(index, max(0, count - 1))
    }

    private var preview: some View {
        let index = min(position, count - 1)
        let isNote = index < stagedNotes.count
        let title = isNote ? stagedNotes[index].title : passages[index - stagedNotes.count].title
        let text = isNote ? stagedNotes[index].text : passages[index - stagedNotes.count].text
        let page = "\(count)-\(index)"
        return ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(verbatim: title).font(.headline)
                    Text(verbatim: text)
                        .font(.body)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("attachment-full-text")
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .id(page)
            .transition(.opacity)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: page)
        .navigationTitle(isNote ? "Note" : "Passage")
        .pickerClose("Close attachments") { dismiss() }
        .toolbar {
            ToolbarItem(placement: .principal) {
                AttachmentArrows(index: index, count: count, kind: "attachment") { position = $0 }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if sent == nil {
                Button { remove(at: index) } label: {
                    Label("Remove attachment", systemImage: "minus.circle")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .codeLiquidGlassCapsule()
                }
                .buttonStyle(.plain)
                .padding(.vertical, 8)
            }
        }
    }

    private var attachmentCards: some View {
        LazyVStack(spacing: 8) {
            ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                HStack {
                    Button { selectedPhoto = photo } label: {
                        HStack {
                            if let image = photo.image {
                                Image(uiImage: image).resizable().scaledToFill()
                                    .frame(width: 76, height: 60).clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            Text("Photo \(index + 1)").font(.subheadline.weight(.semibold))
                            Spacer()
                        }.contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("review-photo")
                    if sent == nil {
                        Button { photos.removeAll { $0.id == photo.id } } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        }.accessibilityLabel("Remove photo")
                    }
                }.buttonStyle(.plain)
            }
            ForEach(Array(stagedNotes.enumerated()), id: \.element.id) { index, note in
                attachmentCard(title: note.title, text: note.text, isNote: true, index: index)
            }
            ForEach(Array(passages.enumerated()), id: \.offset) { index, passage in
                attachmentCard(title: passage.title, text: passage.text,
                               isNote: false, index: stagedNotes.count + index)
            }
        }
    }

    private func attachmentCard(title: String, text: String, isNote: Bool, index: Int) -> some View {
        HStack(spacing: 8) {
            Button {
                position = index
                reading = true
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label(title, systemImage: isNote ? "note.text" : "book")
                        .font(.caption.bold()).lineLimit(isNote ? 1 : 2)
                    Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isNote ? "Read attached note" : "Read attached passage")
            .accessibilityIdentifier(isNote ? "review-note" : "review-passage")
            if sent == nil {
                Button { remove(at: index) } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel(isNote ? "Remove note" : "Remove passage")
            }
        }
        .padding(.trailing, sent == nil ? 0 : 16)
        .padding(.leading, 16)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct AssistantAttachmentFooter: View {
    let count: Int
    let limit: Int
    let done: () -> Void

    var body: some View {
        HStack {
            Text("\(count) of \(limit) attached").font(.subheadline)
            Spacer()
            Button(action: done) {
                Text("Done")
                    .font(.headline)
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .background(Color.appChrome, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding()
        .opacity(count == 0 ? 0 : 1)
        .allowsHitTesting(count > 0)
        .accessibilityHidden(count == 0)
    }
}

private struct AssistantPassagePicker: View {
    @ObservedObject var library: CodeLibraryViewModel
    @Binding var staged: [AssistantPassage]
    let attach: (AssistantPassage) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            NavigationStack {
                List(library.availableVersions) { version in
                    NavigationLink {
                        AssistantEditionBrowser(library: library, version: version, staged: $staged,
                                                close: { dismiss() }, attach: attach)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(version.pickerLines[0]).font(.body.weight(.medium))
                            if version.pickerLines.count > 1 {
                                Text(version.pickerLines.dropFirst().joined(separator: " · "))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .navigationTitle("Choose from Reader")
                .pickerClose("Close Reader") { dismiss() }
            }
            .tint(Color.appChrome)
            AssistantAttachmentFooter(count: staged.count, limit: 24) { dismiss() }
        }
    }
}

private struct AssistantEditionBrowser: View {
    let library: CodeLibraryViewModel
    let version: BundledCodeVersion
    @Binding var staged: [AssistantPassage]
    let close: () -> Void
    let attach: (AssistantPassage) -> Void
    @State private var reader: CodeLibraryViewModel?
    @State private var failed = false

    var body: some View {
        Group {
            if let reader {
                List {
                    if reader.codeSections.isEmpty {
                        chapters(reader, category: nil)
                    } else {
                        ForEach(reader.codeSections) { category in
                            if library.isBrowseSourceEnabled(version: version, categoryName: category.name) {
                                NavigationLink(category.name) {
                                    List { chapters(reader, category: category.id) }.navigationTitle(category.name).pickerClose("Close Reader", close)
                                }
                            }
                        }
                    }
                }
            } else if failed {
                ContentUnavailableView("Edition unavailable", systemImage: "book.closed")
            } else { ProgressView() }
        }
        .navigationTitle(version.pickerLines[0])
        .pickerClose("Close Reader", close)
        .task {
            guard reader == nil else { return }
            let model = library.makeSearchReaderLibrary(sourceVersion: version.codeVersion)
            if await model.prepareCodeVersionForEvidence(version.codeVersion) { reader = model }
            else { failed = true }
        }
    }

    private func chapters(_ model: CodeLibraryViewModel, category: Int64?) -> some View {
        ForEach(model.chapters(for: category)) { chapter in
            NavigationLink("\(chapter.displayLabel) · \(chapter.title)") {
                AssistantChapterOutline(reader: model, chapter: chapter) { section, label, text in
                    AssistantExcerptPicker(library: library, row: AssistantSectionChoice(
                        version: version.codeVersion, id: section.id, label: label), text: text, staged: $staged, attach: attach)
                        .pickerClose("Close Reader", close)
                }
                .navigationTitle(chapter.displayLabel)
                .pickerClose("Close Reader", close)
            }
        }
    }
}

private struct AssistantChapterOutline<Destination: View>: View {
    let reader: CodeLibraryViewModel
    let chapter: CodeChapter
    let destination: (CodeSectionSummary, String, String?) -> Destination
    @State private var toggled: Set<String> = []

    var body: some View {
        let groups = reader.sectionGroups(for: chapter).filter { !$0.sections.isEmpty }
        List {
            if groups.isEmpty {
                rows(reader.sections(for: chapter), header: "")
            } else {
                ForEach(groups) { group in
                    let expanded = (group.id == groups.first?.id) != toggled.contains(group.id)
                    Section {
                        Button {
                            withAnimation { toggled.formSymmetricDifference([group.id]) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(group.headerLine).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    if let heading = group.headingLine, !heading.isEmpty {
                                        Text(heading).font(.headline)
                                    }
                                }
                                Spacer()
                                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                    .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                        if expanded { rows(group.sections, header: group.headerLine) }
                    }
                }
            }
        }
    }

    private struct Row: Identifiable {
        let section: CodeSectionSummary
        let depth: Int
        let parent: String?
        var id: Int64 { section.id }
        var label: String {
            guard let parent else { return section.displayLabel }
            return "\(parent) · Item \(section.displayLabel)"
        }
    }

    private func outline(_ sections: [CodeSectionSummary], header: String) -> [Row] {
        // Local list numbers (e.g. 2.1. in BC 1101.3.1) restart inside a provision.
        // Only infer this relationship for matching numbered section groups.
        let root = header.split(separator: " ").last.map(String.init) ?? ""
        var parent: String?
        var depth = 0
        return sections.map { section -> Row in
            let number = section.sectionNumber
            if !root.isEmpty, number.hasPrefix(root + ".") {
                parent = number
                depth = max(0, number.split(separator: ".").count - 2)
                return Row(section: section, depth: depth, parent: nil)
            }
            if let parent, section.kind == .title,
               number.range(of: #"^\d{1,2}\.\d+(?:\.\d+)*\.?$"#, options: .regularExpression) != nil {
                return Row(section: section, depth: depth + 1, parent: parent)
            }
            parent = nil
            return Row(section: section, depth: 0, parent: nil)
        }
    }

    private func pager(startingAt row: Row) -> some View {
        let groups = reader.sectionGroups(for: chapter)
        let entries = groups.isEmpty ? outline(reader.sections(for: chapter), header: "")
            : groups.flatMap { outline($0.sections, header: $0.headerLine) }
        return Pager(reader: reader, entries: entries.isEmpty ? [row] : entries, start: row, destination: destination)
    }

    private struct Pager: View {
        let reader: CodeLibraryViewModel
        let entries: [Row]
        let start: Row
        let destination: (CodeSectionSummary, String, String?) -> Destination
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var position: Int?
        @State private var displayed: Page?

        private struct Page {
            let row: Row
            let text: String?
        }

        var body: some View {
            let index = position ?? entries.firstIndex { $0.id == start.id } ?? 0
            let current = entries[index]
            ZStack {
                if let displayed {
                    destination(displayed.row.section, displayed.row.label, displayed.text)
                        .id(displayed.row.id)
                        .transition(.opacity)
                        .allowsHitTesting(displayed.row.id == current.id)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: current.id) {
                guard displayed?.row.id != current.id else { return }
                let text = await reader.loadSectionDetailAsync(sectionID: current.id)?.officialText
                guard !Task.isCancelled else { return }
                let page = Page(row: current, text: text)
                withAnimation(displayed == nil || reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                    displayed = page
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    AttachmentArrows(index: index, count: entries.count, kind: "passage") { position = $0 }
                }
            }
        }
    }

    private func rows(_ sections: [CodeSectionSummary], header: String) -> some View {
        ForEach(outline(sections, header: header)) { row in
            NavigationLink {
                pager(startingAt: row)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    if row.section.kind == .title {
                        let number = row.section.sectionNumber.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                        Text(row.parent == nil ? number : "Item " + number)
                            .font(.subheadline.weight(.semibold))
                    }
                    Text(row.section.displayTitle)
                        .font(row.parent == nil ? .body : .subheadline)
                        .foregroundStyle(row.parent == nil ? Color.primary : Color.secondary)
                        .lineLimit(row.parent == nil ? 3 : 2)
                }
                .padding(.leading, CGFloat(min(row.depth, 3)) * 14)
                .padding(.vertical, 3)
            }
            .accessibilityLabel(row.label)
        }
    }
}

private struct AttachmentArrows: View {
    let index: Int
    let count: Int
    let kind: String
    let move: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button { move(index - 1) } label: {
                Image(systemName: "chevron.up").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Previous \(kind)")
            .disabled(index == 0)
            Text("\(index + 1) of \(count)")
                .font(.subheadline.weight(.medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            Button { move(index + 1) } label: {
                Image(systemName: "chevron.down").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Next \(kind)")
            .disabled(index == count - 1)
        }
        .buttonStyle(.plain)
    }
}

private struct AssistantAttachButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Color(uiColor: .systemBackground))
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Color.appChrome, in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

private struct AssistantExcerptPicker: View {
    let library: CodeLibraryViewModel
    let row: AssistantSectionChoice
    let text: String?
    @Binding var staged: [AssistantPassage]

    private func add(_ passage: AssistantPassage) {
        guard staged.count < 24 else { problem = "You can attach up to 24 passages."; return }
        guard !staged.contains(passage) else { problem = "Already attached."; return }
        attach(passage)
    }
    let attach: (AssistantPassage) -> Void
    @State private var selection = ""
    @State private var problem: String?
    @State private var reviewing = false
    @State private var visual: PendingResearchVisualReview?
    @State private var reviewTask: Task<Void, Never>?

    private var title: String { "\(NativeReaderEditionLabel.label(for: row.version)) · \(row.label)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).lineLimit(3)
            if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let candidate = AssistantPassage(title: title, version: row.version, sectionID: row.id,
                    text: selection.isEmpty ? text : selection)
                let attached = staged.contains { $0.original == candidate?.original }
                Text("Select text to attach just part of this passage.").font(.footnote).foregroundStyle(.secondary)
                AssistantSelectableText(text: text, selection: $selection)
                if let problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
                Button(attached ? "Attached" : (selection.isEmpty ? "Attach section" : "Attach selection")) {
                    guard let passage = candidate else { return }
                    reviewing = true
                    problem = nil
                    reviewTask = Task {
                        defer { reviewing = false }
                        do {
                            let review = try await library.reviewResearchSelection(passage.request)
                            guard !Task.isCancelled else { return }
                            if review.requiresVisualReview {
                                visual = PendingResearchVisualReview(originalSelection: passage.request, review: review)
                            } else {
                                var result = passage
                                result.request = review.selection
                                add(result)
                            }
                        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
                    }
                }
                .buttonStyle(AssistantAttachButtonStyle())
                .disabled(reviewing || attached || candidate == nil)
                .overlay(alignment: .trailing) {
                    if reviewing {
                        ProgressView().tint(Color(uiColor: .systemBackground))
                            .padding(.trailing, 16).allowsHitTesting(false)
                    }
                }
            } else {
                ContentUnavailableView("Section text unavailable", systemImage: "book.closed")
            }
        }
        .padding()
        .navigationTitle("Attach passage")
        .onDisappear { reviewTask?.cancel() }
        .sheet(item: $visual) { pending in
            ResearchVisualReviewSheet(review: pending.review, onCancel: { visual = nil }) { ids in
                guard var result = AssistantPassage(title: title, version: row.version, sectionID: row.id,
                    text: pending.originalSelection.selectedText), !ids.isEmpty else { return }
                result.request = pending.review.selection
                result.request.visualSourceIDs = ids
                result.request.visualReviewConfirmed = true
                visual = nil
                add(result)
            }
        }
    }
}

private struct AssistantSelectableText: UIViewRepresentable {
    let text: String
    @Binding var selection: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.text = text
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator($selection) }

    final class Coordinator: NSObject, UITextViewDelegate {
        let selection: Binding<String>
        init(_ selection: Binding<String>) { self.selection = selection }
        func textViewDidChangeSelection(_ textView: UITextView) {
            selection.wrappedValue = textView.selectedTextRange.flatMap { textView.text(in: $0) } ?? ""
        }
    }
}

private struct AssistantNotesPicker: View {
    @ObservedObject var library: CodeLibraryViewModel
    let projectID: String?
    @Binding var staged: [AssistantNoteAttachment]
    let attach: (AssistantNoteAttachment) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            NavigationStack {
                if let projectID {
                    notes(in: projectID)
                } else {
                    List(library.folders.filter { $0.folderType == .project && $0.deletedAt == nil }) { folder in
                        if let id = library.backendProjectID(for: folder.id) {
                            NavigationLink(folder.name) { notes(in: id) }
                        }
                    }
                    .navigationTitle("Notes")
                    .pickerClose("Close Notes") { dismiss() }
                }
            }
            .tint(Color.appChrome)
            AssistantAttachmentFooter(count: staged.count, limit: AssistantNoteAttachment.maximumNotes) { dismiss() }
        }
    }

    private func notes(in id: String) -> some View {
        AssistantNoteList(library: library, projectID: id, staged: $staged, attach: attach, close: { dismiss() })
            .pickerClose("Close Notes") { dismiss() }
    }
}

private struct AssistantNoteList: View {
    let library: CodeLibraryViewModel
    let projectID: String
    @Binding var staged: [AssistantNoteAttachment]
    let attach: (AssistantNoteAttachment) -> Void
    let close: () -> Void
    @State private var cards: [ProjectNotebookCardSummary]?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        Group {
            if let cards, !cards.isEmpty {
                List(cards) { card in
                    let attached = staged.contains { $0.id == card.id }
                    NavigationLink {
                        AssistantNotePreview(library: library, projectID: projectID, cards: cards, startID: card.id,
                            staged: $staged, attach: attach)
                            .pickerClose("Close Notes", close)
                    } label: {
                        HStack {
                            Text(card.title.isEmpty ? "Untitled note" : card.title).lineLimit(2)
                            if attached {
                                Spacer()
                                Image(systemName: "checkmark.circle.fill").accessibilityLabel("Attached")
                            }
                        }
                    }
                }
            } else if failed {
                Button("Retry loading notes") { retry += 1 }
            } else if cards != nil {
                ContentUnavailableView("No notes in this project", systemImage: "note.text")
            } else { ProgressView() }
        }
        .navigationTitle("Notes")
        .task(id: retry) {
            failed = false
            do {
                let result = try await library.notebookCards(projectID: projectID)
                guard !Task.isCancelled, result.projectID == projectID else { return }
                cards = PermitextReleaseSurfaceVisibility.visibleNotebookCards(result.cards)
                    .filter { $0.archivedAt == nil }.sorted { $0.updatedAt > $1.updatedAt }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

private struct AssistantNotePreview: View {
    let library: CodeLibraryViewModel
    let projectID: String
    let cards: [ProjectNotebookCardSummary]
    let startID: String
    @Binding var staged: [AssistantNoteAttachment]
    let attach: (AssistantNoteAttachment) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedID: String?
    @State private var displayed: Page?

    private struct Page {
        let id: String
        let card: NotebookCard?
    }

    var body: some View {
        let index = cards.firstIndex { $0.id == (selectedID ?? startID) } ?? 0
        let id = cards[index].id
        ZStack {
            if let displayed {
                Group {
                    if let card = displayed.card {
                        NoteContent(card: card, staged: $staged, attach: attach)
                    } else {
                        ContentUnavailableView("Note text unavailable", systemImage: "note.text")
                    }
                }
                .id(displayed.id)
                .transition(.opacity)
                .disabled(displayed.id != id)
            } else { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
        .navigationTitle("Attach note")
        .toolbar {
            ToolbarItem(placement: .principal) {
                AttachmentArrows(index: index, count: cards.count, kind: "note") { selectedID = cards[$0].id }
            }
        }
        .task(id: id) {
            guard displayed?.id != id else { return }
            let loaded = try? await library.notebookCard(projectID: projectID, cardID: id)
            guard !Task.isCancelled else { return }
            let valid = loaded?.id == id && loaded?.archivedAt == nil && loaded?.deletedAt == nil
                && loaded?.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            withAnimation(displayed == nil || reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                displayed = Page(id: id, card: valid ? loaded : nil)
            }
        }
    }

    private struct NoteContent: View {
        let card: NotebookCard
        @Binding var staged: [AssistantNoteAttachment]
        let attach: (AssistantNoteAttachment) -> Void
        @State private var selection = ""

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                let note = AssistantNoteAttachment(id: card.id,
                    title: card.title.isEmpty ? "Untitled note" : card.title,
                    text: (selection.isEmpty ? card.plainText : selection).trimmingCharacters(in: .whitespacesAndNewlines))
                let attached = staged.contains { $0.id == note.id }
                let fits = AssistantNoteAttachment.fits(staged + [note])
                Text(note.title).font(.headline).lineLimit(2)
                Text("Select an excerpt or attach the full text. The title and attached text will be sent to OpenAI with your question.")
                    .font(.footnote).foregroundStyle(.secondary)
                AssistantSelectableText(text: card.plainText, selection: $selection)
                if !attached && !fits {
                    Text("Attach up to 24 notes totaling 100,000 characters. Remove a note or select an excerpt.").font(.subheadline.bold())
                }
                Button(attached ? "Attached" : (selection.isEmpty ? "Attach note" : "Attach selection")) {
                    guard !staged.contains(where: { $0.id == note.id }) else { return }
                    attach(note)
                }
                    .buttonStyle(AssistantAttachButtonStyle())
                    .disabled(attached || note.text.isEmpty || !fits)
                    .opacity(!attached && (note.text.isEmpty || !fits) ? 0.55 : 1)
            }
        }
    }
}

private extension ResearchSessionView {
    func openAssistantCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            photoError = "Camera unavailable. Choose Photos instead."
            return
        }
        guard let identity = requestIdentity() else { return }
        Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard isCurrent(identity) else { return }
            if allowed { takingPhoto = true }
            else { photoError = "Allow camera access in Settings or choose Photos." }
        }
    }

    func importAssistantPhotos(_ items: [PhotosPickerItem], camera: UIImage? = nil) {
        guard !importingPhotos, let identity = requestIdentity() else { return }
        importingPhotos = true
        Task {
            defer { importingPhotos = false }
            do {
                var photos = [AssistantPhoto]()
                if let camera {
                    let photo = try await Task.detached(priority: .userInitiated) {
                        guard let data = camera.jpegData(compressionQuality: 0.95) else { throw CocoaError(.fileReadCorruptFile) }
                        return try AssistantPhoto.prepare(data)
                    }.value
                    photos.append(photo)
                }
                for item in items {
                    guard isCurrent(identity) else { return }
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                    let photo = try await Task.detached(priority: .userInitiated) { try AssistantPhoto.prepare(data) }.value
                    photos.append(photo)
                }
                guard isCurrent(identity) else { return }
                guard stagedPhotos.count + photos.count <= AssistantPhoto.maximum else {
                    photoError = "Attach up to four photos per question."
                    return
                }
                stagedPhotos.append(contentsOf: photos)
            } catch {
                if isCurrent(identity) { photoError = "Couldn’t prepare the selected photos. Please try again." }
            }
        }
    }
}

extension AssistantPhoto {
    var image: UIImage? { Data(base64Encoded: dataBase64).flatMap { UIImage(data: $0) } }

    // ImageIO can add APP1 and APP13 even to a new bitmap. Remove those
    // segments from our encoder output while preserving the compressed scan.
    nonisolated private static func withoutMetadata(_ jpeg: Data) throws -> Data {
        var result = Data(jpeg.prefix(2))
        var offset = 2
        while offset + 4 <= jpeg.count, jpeg[offset] == 0xff {
            let marker = jpeg[offset + 1]
            if marker == 0xda {
                result.append(jpeg[offset...])
                return result
            }
            let length = Int(jpeg[offset + 2]) * 256 + Int(jpeg[offset + 3])
            let end = offset + length + 2
            guard length >= 2, end <= jpeg.count else { break }
            if marker != 0xe1 && marker != 0xed { result.append(jpeg[offset..<end]) }
            offset = end
        }
        throw CocoaError(.fileReadCorruptFile)
    }

    nonisolated static func prepare(_ data: Data) throws -> AssistantPhoto {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw CocoaError(.fileReadCorruptFile) }
        for dimension in [1920, 1440, 1080, 800, 600, 400] {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: dimension
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { break }
            guard let canvas = CGContext(data: nil, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { break }
            let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            canvas.setFillColor(gray: 1, alpha: 1)
            canvas.fill(rect)
            canvas.draw(image, in: rect)
            guard let pixels = canvas.makeImage() else { break }
            for quality in [0.86, 0.7, 0.53] {
                // Encode only the oriented pixels, never the original GPS or camera metadata.
                let bytes = NSMutableData()
                guard let writer = CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil) else { continue }
                CGImageDestinationAddImage(writer, pixels, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                if CGImageDestinationFinalize(writer), bytes.length <= 165_000 {
                    return AssistantPhoto(id: UUID().uuidString, dataBase64: try withoutMetadata(bytes as Data).base64EncodedString())
                }
            }
        }
        throw CocoaError(.fileReadCorruptFile)
    }
}

private struct AssistantCamera: UIViewControllerRepresentable {
    let finish: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (UIImage?) -> Void
        init(_ finish: @escaping (UIImage?) -> Void) { self.finish = finish }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finish(info[.originalImage] as? UIImage)
        }
    }
}

private struct AssistantGallery: View {
    @Binding var photos: [AssistantPhoto]
    let editable: Bool
    @State private var selection: String
    @Environment(\.dismiss) private var dismiss

    init(photos: Binding<[AssistantPhoto]>, initial: String, editable: Bool) {
        _photos = photos
        _selection = State(initialValue: initial)
        self.editable = editable
    }

    var body: some View {
        ZStack {
            if let index = photos.firstIndex(where: { $0.id == selection }), let image = photos[index].image {
                ZoomableImageViewer(image: image, accessibilityText: "Attached photo") { offset in
                    let next = index + offset
                    guard photos.indices.contains(next) else { return }
                    withAnimation(.easeInOut(duration: 0.18)) { selection = photos[next].id }
                }
                .id(selection)
                .transition(.opacity)
            } else {
                Button("Close image") { dismiss() }.foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if let index = photos.firstIndex(where: { $0.id == selection }) {
                HStack {
                    Text("\(index + 1) of \(photos.count)").monospacedDigit()
                    if editable {
                        Spacer()
                        Button("Remove photo", systemImage: "trash") {
                            if photos.count == 1 { dismiss() }
                            else { selection = photos[index == photos.count - 1 ? index - 1 : index + 1].id }
                            photos.remove(at: index)
                        }
                    }
                }.padding().foregroundStyle(.white).background(Color.black)
            }
        }
    }
}

#if DEBUG
extension AssistantPhoto {
    static var samples: [AssistantPhoto] {
        [UIColor.red, .blue].compactMap { color in
            let sample = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200)).image { ctx in
                color.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
            }
            return sample.pngData().flatMap { try? prepare($0) }
        }
    }
}
#endif
