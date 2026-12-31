import Foundation

// MARK: - Research

struct ResearchConversationListRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    var limit: Int? = nil
    var cursor: String? = nil
    var q: String? = nil
    var projectID: String? = nil
    var searchMessages: Bool? = nil
}

struct ResearchRetainInterruptedRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let conversationID: String
    let requestID: String
    let question: String
    let contextRevision: Int
    var startedAt: String? = nil
    var stoppedRevision: Int? = nil
    var noteAttachments: [AssistantNoteAttachment]? = nil
    var imageAttachments: [AssistantPhoto]? = nil
}

struct ResearchRetainInterruptedResponse: Codable, Hashable, Sendable {
    let conversation: ResearchConversation
    let requestID: String
    let retained: Bool
    let replayed: Bool
}

struct ResearchConversationGetRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let conversationID: String
    var analysisMode: String = "conversation_only"
}

struct ResearchConversationRefreshRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let conversationID: String
}

struct ResearchProjectContextReviewRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let conversationID: String
    let projectID: String
    let facts: [String]
}

struct ResearchSelectionRequest: Codable, Hashable, Sendable {
    let sectionID: String
    let selectedText: String
    var selectionMode: String? = nil
    var codeVersion: String? = nil
    var savedItemID: String? = nil
    var richSourceIDs: [String]? = nil
    var visualSourceIDs: [String]? = nil
    var visualReviewConfirmed: Bool? = nil
    var includeOfficialFigures: Bool? = nil

    // Create and add both validate the excerpt and resolve official figures on the server.
    // Plain Reader passages use the same automatic figure policy as the review endpoint.
    var directAttachment: Self? {
        if selectionMode == "section_reference" { return self }
        guard selectionMode == nil, codeVersion == nil, savedItemID == nil,
              richSourceIDs == nil, visualSourceIDs == nil,
              visualReviewConfirmed == nil, includeOfficialFigures == nil else { return nil }
        var passage = self
        passage.includeOfficialFigures = true
        return passage
    }

    static func sectionReference(id: Int64, codeVersion: String) -> Self {
        Self(sectionID: String(id), selectedText: "", selectionMode: "section_reference",
             codeVersion: UserContentSyncCodeVersion.server(codeVersion))
    }
}

struct ResearchSelectionReviewRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let sectionID: String
    let selectedText: String
    var includeOfficialFigures: Bool? = nil
    var codeVersion: String? = nil
}

struct ResearchVisualSource: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let kind: String
    let assetName: String
    let assetURL: String
    let mediaType: String
    let contentHash: String
    let byteLength: Int
    var displayWidth: Double? = nil
    var displayHeight: Double? = nil

    var resolvedAssetURL: URL? {
        if let absolute = URL(string: assetURL), absolute.scheme != nil {
            return absolute
        }
        let configuration = PermitextBackendConfiguration.load()
        guard let baseURLString = configuration.apiBaseURLString,
              let baseURL = URL(string: baseURLString)
        else { return nil }
        return URL(string: assetURL, relativeTo: baseURL)?.absoluteURL
    }
}

struct ResearchSelectionReviewResponse: Codable, Hashable, Sendable {
    let selection: ResearchSelectionRequest
    let requiresVisualReview: Bool
    let maximumVisualSelections: Int
    let visualSources: [ResearchVisualSource]
}

struct ResearchConversationCreateRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let projectID: String?
    let selections: [ResearchSelectionRequest]?
    let originSurface: String
    var analysisMode: String = "conversation_only"
}

struct ResearchConversationEvidenceRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let conversationID: String
    let selections: [ResearchSelectionRequest]
    let originSurface: String
}

struct ResearchConversationMessageRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let conversationID: String
    let question: String
    let requestID: String
    let expectedRevision: Int
    let expectedEvidenceSetVersion: Int
    var researchEngine: String = "v2"
    var analysisMode: String = "conversation_only"
    var supportsExplicitStop: Bool = true
    var noteAttachments: [AssistantNoteAttachment]? = nil
    var imageAttachments: [AssistantPhoto]? = nil
}

struct ResearchProjectSnapshotRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let conversationID: String
    var preview: Bool = true
}

struct ResearchProjectSnapshot: Codable, Hashable, Sendable {
    let projectID: String
    let projectInformation: ResearchProjectInformation
    let contentHash: String
    var reviewedAt: String? = nil
}

struct ResearchProjectSnapshotResponse: Codable, Hashable, Sendable {
    let snapshot: ResearchProjectSnapshot
}

struct ResearchProjectSnapshotUpdateRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let conversationID: String
    let include: Bool
    let snapshotHash: String?
}

struct ResearchAssistantScope: Codable, Hashable, Sendable {
    var includeProjectContext: Bool = false
    var projectContext: ResearchProjectSnapshot? = nil
    var projectContextMode: String? = nil
}

struct ResearchFeedbackRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let conversationID: String
    let answerID: String
    let category: String
    var comment: String? = nil
    var professionalRole: String? = nil
    var supportingReference: String? = nil
    var usefulness: String? = nil
    var outsideChecking: String? = nil
}

struct ResearchFeedbackResponse: Codable, Hashable, Sendable {
    let feedback: ResearchFeedback
}

struct ResearchConversationPinRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let conversationID: String
    let isPinned: Bool
}

struct ResearchConversationRenameRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let conversationID: String
    let title: String
}

struct ResearchConversationDeleteRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let conversationID: String
}

struct ResearchConversationAssignProjectRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let conversationID: String
    let projectID: String?
    let confirmMove: Bool
}

struct ResearchConversationListResponse: Codable, Hashable, Sendable {
    let conversations: [ResearchConversationSummary]
    var nextCursor: String? = nil
    var hasMore: Bool? = nil
}

enum NativeResearchHistory {
    static let pageSize = 30

    static func filtered(_ summaries: [ResearchConversationSummary], query: String, projectID: String?) -> [ResearchConversationSummary] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return summaries.filter { summary in
            let matchesProject = projectID == nil || (summary.primaryProjectID ?? "") == projectID
            let matchesText = needle.isEmpty || summary.title.lowercased().contains(needle)
                || (summary.starterQuestion ?? "").lowercased().contains(needle)
            return matchesProject && matchesText
        }
    }

    static func appending(_ page: [ResearchConversationSummary], to existing: [ResearchConversationSummary]) -> [ResearchConversationSummary] {
        var seen = Set(existing.map(\.id))
        return existing + page.filter { seen.insert($0.id).inserted }
    }

    static func mergingProjectPage(_ page: [ResearchConversationSummary], into existing: [ResearchConversationSummary],
                                   projectID: String, replacingProject: Bool) -> [ResearchConversationSummary] {
        let retained = replacingProject ? existing.filter { $0.primaryProjectID != projectID } : existing
        return appending(retained, to: page.filter { $0.primaryProjectID == projectID })
    }
}

struct ResearchConversationResponse: Codable, Hashable, Sendable {
    let conversation: ResearchConversation
}

struct ResearchSavedAnswerRequest: Codable, Sendable {
    let auth: BackendAuthContext
    let answerID: String
}

struct ResearchSavedAnswerResponse: Decodable, Sendable {
    let answer: ResearchSavedAnswer
}

struct ResearchSavedAnswer: Decodable, Sendable {
    let id: String
    let conversationID: String
    let evidence: [ResearchSavedCitation]

    func source(for citationID: String) -> ResearchSavedCitation? {
        guard citationID.first == "S", let number = Int(citationID.dropFirst()), number > 0,
              citationID == "S\(number)", evidence.indices.contains(number - 1) else { return nil }
        return evidence[number - 1]
    }
}

struct ResearchSavedCitation: Codable, Sendable {
    let sectionID: String
    let sectionNumber: String
    let sourceID: String
    let jurisdiction: String
    let codeBook: String
    let codeEdition: String
    let sourceLibraryVersion: String
    let passageText: String
}

struct ResearchConversationEvidenceResponse: Codable, Hashable, Sendable {
    let conversation: ResearchConversation
    var replayed: Bool? = nil
    var addedSelectionCount: Int? = nil
}

struct ResearchConversationMessageResponse: Codable, Hashable, Sendable {
    let conversation: ResearchConversation
    var replayed: Bool? = nil
    var requestID: String? = nil
}

struct ResearchConversationDeleteResponse: Codable, Hashable, Sendable {
    let deleted: Bool
}

/// Optional additive list metadata. Older summaries cannot establish emptiness.
struct ResearchHistoryContentFacts: Codable, Hashable, Sendable {
    let schemaVersion: Int
    let complete: Bool
    let hasMessages: Bool
    let hasSources: Bool
    let hasAttachments: Bool
    let hasRetainedContext: Bool
    let hasTitleIntent: Bool

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, complete, hasMessages, hasSources, hasAttachments, hasRetainedContext, hasTitleIntent
    }

    init(from decoder: Decoder) throws {
        // Optional new metadata must not make otherwise valid old history fail.
        // A partial or malformed object becomes unknown, never empty.
        if let fields = try? decoder.container(keyedBy: CodingKeys.self),
           let version = try? fields.decode(Int.self, forKey: .schemaVersion),
           let known = try? fields.decode(Bool.self, forKey: .complete),
           let messages = try? fields.decode(Bool.self, forKey: .hasMessages),
           let sources = try? fields.decode(Bool.self, forKey: .hasSources),
           let attachments = try? fields.decode(Bool.self, forKey: .hasAttachments),
           let context = try? fields.decode(Bool.self, forKey: .hasRetainedContext),
           let title = try? fields.decode(Bool.self, forKey: .hasTitleIntent) {
            schemaVersion = version
            complete = known
            hasMessages = messages
            hasSources = sources
            hasAttachments = attachments
            hasRetainedContext = context
            hasTitleIntent = title
        } else {
            schemaVersion = 0
            complete = false
            hasMessages = false
            hasSources = false
            hasAttachments = false
            hasRetainedContext = false
            hasTitleIntent = false
        }
    }

    /// Local presence must be established for the current owner/workspace first.
    /// Nil local flags mean unknown; this helper performs no reads or mutations.
    func classification(
        serverHasRetainedContent: Bool,
        localStateKnown: Bool,
        hasAuthoredText: Bool?, hasPendingRequest: Bool?,
        hasSelectedEvidence: Bool?, hasLocalAttachments: Bool?, hasLocalContext: Bool?
    ) -> String {
        let local = [hasAuthoredText, hasPendingRequest, hasSelectedEvidence, hasLocalAttachments, hasLocalContext]
        if serverHasRetainedContent || local.contains(where: { $0 == true }) { return "retained" }
        guard schemaVersion == 1 else { return "unknown" }
        if hasMessages || hasSources || hasAttachments || hasRetainedContext || hasTitleIntent { return "retained" }
        guard complete, localStateKnown, local.allSatisfy({ $0 == false }) else { return "unknown" }
        return "confirmed-empty"
    }
}

struct ResearchConversationSummary: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var title: String
    let createdAt: String
    var updatedAt: String
    var titleSource: String? = nil
    var isPinned: Bool? = nil
    var historyContentFacts: ResearchHistoryContentFacts? = nil
    var historyHiddenAt: String? = nil
    var sourceCount: Int = 0
    var sourceSectionIDs: [String] = []
    var messageCount: Int = 0
    var primaryProjectID: String? = nil
    var starterQuestion: String? = nil
    var searchSnippet: String? = nil
    var projectContextReviewRequired: Bool = false
    var sourceStatus: String = "current"

    var displayTitle: String {
        let title = self.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if ["manual", "summary"].contains(titleSource ?? ""), !title.isEmpty { return title }
        let legacyPlaceholder = titleSource == "default" && title == "New Research"
        let automaticTitle = title.isEmpty || legacyPlaceholder
            || title.range(of: #"^(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+\d{1,2},\s+\d{4}\s*·"#, options: .regularExpression) != nil
        if !automaticTitle { return title }
        if let question = starterQuestion?.trimmingCharacters(in: .whitespacesAndNewlines), !question.isEmpty { return question }
        if messageCount == 0 { return sourceCount > 0 ? "Draft with selected evidence" : "Assistant draft" }
        return title.isEmpty || legacyPlaceholder ? "Assistant conversation" : title
    }
}

struct ResearchConversation: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var title: String
    let createdAt: String
    var updatedAt: String
    var titleSource: String? = nil
    var isPinned: Bool? = nil
    var starterQuestion: String? = nil
    var primaryProjectID: String? = nil
    var projectContext: ResearchProjectContext? = nil
    var projectInformation: ResearchProjectInformation? = nil
    var projectContextReviewRequired: Bool = false
    var sourceStatus: String = "current"
    var sources: [ResearchSource] = []
    var messages: [ResearchMessage] = []
    var contextRevision: Int? = nil
    var revision: Int? = nil
    var evidenceSetVersion: Int? = nil
    var assistantScope: ResearchAssistantScope? = nil

    /// A conversation title can be renamed and may describe only the first turn.
    var questionsByAnswerID: [String: String] {
        var questions: [String: String] = [:]
        var answers: [String: String] = [:]
        var previousUser: ResearchMessage?
        for message in messages {
            if message.role == "user" {
                previousUser = message
                if let id = message.requestID { questions[id] = message.question }
            } else if message.answer != nil {
                let matched = message.requestID.flatMap { questions[$0] }
                // Only older records without request IDs need positional pairing.
                let adjacent = message.requestID == nil || previousUser?.requestID == nil ? previousUser?.question : nil
                if let question = (matched ?? message.question ?? adjacent)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !question.isEmpty {
                    answers[message.id] = question
                }
            }
        }
        return answers
    }

    var summary: ResearchConversationSummary {
        ResearchConversationSummary(
            id: id,
            title: title,
            createdAt: createdAt,
            updatedAt: updatedAt,
            titleSource: titleSource,
            isPinned: isPinned,
            sourceCount: sources.filter { $0.kind == "selection" }.count,
            sourceSectionIDs: Array(Set(sources.compactMap(\.sectionID))).sorted(),
            messageCount: messages.count,
            primaryProjectID: primaryProjectID,
            starterQuestion: starterQuestion ?? messages.first(where: { $0.role == "user" })?.question,
            projectContextReviewRequired: projectContextReviewRequired,
            sourceStatus: sourceStatus
        )
    }
}

struct ResearchProjectContext: Codable, Hashable, Sendable {
    var projectID: String? = nil
    var facts: [String]? = nil
    var source: String? = nil
    var updatedAt: String? = nil
}

/// The current saved Project information returned alongside a Research
/// conversation. These facts are assembled by the server and are the same
/// Project context made available to the Research pipeline.
struct ResearchProjectInformation: Codable, Hashable, Sendable {
    var address: String? = nil
    var description: String? = nil
    var facts: [String]? = nil
}

struct ResearchSource: Codable, Hashable, Identifiable, Sendable {
    var addedAt: String? = nil
    let id: String
    let kind: String
    var relationship: String? = nil
    var sectionID: String? = nil
    var sectionNumber: String? = nil
    var title: String? = nil
    var codePrefix: String? = nil
    var selectedText: String? = nil
    var selectionMode: String? = nil
    var attachedFigureCount: Int? = nil
    var visualEvidenceNotice: String? = nil
}

extension ResearchSource {
    var attachmentTitle: String {
        let detail = Self.sectionTitle(title, number: sectionNumber, codePrefix: codePrefix)
        let parts = [codePrefix, sectionNumber, detail].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "Passage" : parts.joined(separator: " ")
    }

    static func sectionTitle(_ title: String?, number sectionNumber: String?, codePrefix: String?) -> String? {
        guard let section = sectionNumber, !section.isEmpty, let title else { return title }
        let number = NSRegularExpression.escapedPattern(for: section)
        let prefix = NSRegularExpression.escapedPattern(for: codePrefix ?? "")
        let deduplicated = title.replacingOccurrences(
            of: "^\\s*(?:SECTION\\s+)?(?:\(prefix)\\s+)?(?:§\\s*)?\(number)(?=$|[\\s:–—]|\\.(?![0-9]))\\s*[.:–—]?\\s*",
            with: "", options: [.regularExpression, .caseInsensitive]
        )
        return deduplicated.isEmpty ? nil : deduplicated
    }
}

struct ResearchMessageFailure: Codable, Hashable, Sendable {
    let code: String
    let status: String
    let failedAt: String
    let message: String
    var stoppedRevision: Int? = nil
}

struct ResearchMessage: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let role: String
    var question: String? = nil
    var answer: ResearchAnswer? = nil
    var requestID: String? = nil
    var feedback: ResearchFeedback? = nil
    var failure: ResearchMessageFailure? = nil
    let createdAt: String
    var noteAttachments: [AssistantNoteAttachment]? = nil
    var imageAttachments: [AssistantPhoto]? = nil
}

struct ResearchFeedback: Codable, Hashable, Sendable {
    let id: String
    var status: String? = nil
    let category: String
    var userComment: String? = nil
    var professionalRole: String? = nil
    var supportingReference: String? = nil
    var usefulness: String? = nil
    var outsideChecking: String? = nil
    var updatedAt: String? = nil

    var displayStatus: String {
        switch status {
        case "under_review", "triaged": return "Under review"
        case "resolved": return "Resolved"
        case "closed": return "Closed"
        default: return "Received"
        }
    }
}

struct ResearchAnswer: Codable, Hashable, Sendable {
    var mode: String? = nil
    var answerText: String? = nil
    var conclusion: String = ""
    var explanation: String = ""
    var authorityStatus: String? = nil
    var authorityLabel: String? = nil
    var codeEdition: String? = nil
    var codeBasis: ResearchCodeBasis? = nil
    var sourceAsOf: String? = nil
    var sourceSummary: ResearchSourceSummary? = nil
    var factUsage: ResearchFactUsage? = nil
    var supportedPoints: [ResearchSupportedPoint] = []
    var assumptions: [String] = []
    var missingFacts: [String] = []
    var evidenceLimitations: [String] = []
    var followUpQuestions: [String] = []
    var additionalEvidenceNeeded: [String] = []
    var supportingSources: [ResearchSupportingSource]? = nil
    var citations: [ResearchCitation] = []
    var disclaimer: String? = nil
    var researchEngine: String? = nil
    var verification: ResearchAnswerVerification? = nil
}

struct ResearchAnswerVerification: Codable, Hashable, Sendable {
    var status: String? = nil
    var pass: Bool? = nil
}

struct ResearchCodeBasis: Codable, Hashable, Sendable {
    var disclosure: String? = nil
    var limitation: String? = nil
    var searchedCorpora: [ResearchCorpusBasis]? = nil
    var pinnedCorpora: [ResearchCorpusBasis]? = nil
}

struct ResearchCorpusBasis: Codable, Hashable, Sendable {
    var id: String? = nil
    var label: String? = nil
    var codeEdition: String? = nil
    var codeVersion: String? = nil
    var codeYear: Int? = nil
    var applicabilityStatus: String? = nil
    var routeReason: String? = nil
    var blockedReason: String? = nil
    var codePrefixes: [String]? = nil
}

enum ResearchSourcePresentation {
    static func disclosureNotes(_ basis: ResearchCodeBasis) -> String? {
        guard let disclosure = basis.disclosure else { return nil }
        let separator = " · "
        var notes = separator + disclosure + separator
        let sourceLists = [
            ("Sources searched", basis.searchedCorpora ?? []),
            ("Explicit evidence reviewed", basis.pinnedCorpora ?? [])
        ]
        for (label, corpora) in sourceLists {
            let names = corpora.compactMap { $0.label ?? $0.codeEdition }.joined(separator: separator)
            if !names.isEmpty {
                notes = notes.replacingOccurrences(of: "\(separator)\(label): \(names)\(separator)", with: separator)
            }
        }
        let trimmed = notes.trimmingCharacters(in: CharacterSet(charactersIn: " ·"))
        return trimmed.isEmpty ? nil : trimmed
    }

    static func editionDetail(_ edition: String?, after name: String?, applicability: String? = nil) -> String? {
        guard let edition = edition?.trimmingCharacters(in: .whitespacesAndNewlines), !edition.isEmpty else { return nil }
        guard let name, !name.isEmpty else { return edition }
        let normalizedName = normalized(name)
        let normalizedEdition = normalized(edition)
        if normalizedEdition == normalizedName ||
            (normalizedEdition.range(of: #"^[0-9]{4}$"#, options: .regularExpression) != nil &&
             normalizedName.split(separator: " ").first == Substring(normalizedEdition)) {
            return nil
        }

        guard let divider = edition.range(of: #" [—–-] "#, options: .regularExpression) else { return edition }
        let heading = String(edition[..<divider.lowerBound])
        let nameDivider = name.range(of: #" [—–-] "#, options: .regularExpression)
        let nameHeading = nameDivider.map { String(name[..<$0.lowerBound]) } ?? name
        guard normalized(heading) == normalized(nameHeading) else { return edition }
        let detail = String(edition[divider.upperBound...])
        let normalizedDetail = normalized(detail)
        if normalizedDetail == applicability.map(normalized) ||
            (normalizedDetail == "current consolidated text" && applicability.map(normalized) == "current consolidation") {
            return nil
        }
        return detail.isEmpty ? nil : detail
    }

    private static func normalized(_ value: String) -> String {
        value.lowercased()
            .replacingOccurrences(of: #"\bnyc\b"#, with: "new york city", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ResearchSourceSummary: Codable, Hashable, Sendable {
    var projectFactCount: Int? = nil
    var sourcedProjectFactCount: Int? = nil
    var enactedProvisionCount: Int? = nil
    var contextualProvisionCount: Int? = nil
    var citedProvisionCount: Int? = nil
    var governingCitationCount: Int? = nil
    var supportingCitationCount: Int? = nil
    var contextualCitationCount: Int? = nil
    var reviewedOnlyProvisionCount: Int? = nil
    var userPinnedCount: Int? = nil
    var permitextDiscoveredCount: Int? = nil
    var crossReferenceCount: Int? = nil
    var supportingWebSourceCount: Int? = nil
    var unresolvedProjectFactCount: Int? = nil
}

struct ResearchFactUsage: Codable, Hashable, Sendable {
    var projectContext: [String]? = nil
    var conversation: [String]? = nil
    var other: [String]? = nil
}

struct ResearchSupportingSource: Codable, Hashable, Sendable {
    var id: String? = nil
    var title: String? = nil
    var publisher: String? = nil
    var url: String? = nil
    var authorityClass: String? = nil
    var role: String? = nil
    var claim: String? = nil

    var displayTitle: String {
        [title, publisher]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "Supporting source"
    }

    var webURL: URL? {
        guard
            let value = url?.trimmingCharacters(in: .whitespacesAndNewlines),
            !value.isEmpty,
            let resolved = URL(string: value),
            resolved.scheme?.lowercased() == "https",
            resolved.host != nil
        else {
            return nil
        }
        return resolved
    }
}

extension ResearchAnswer {
    /// The answer shown in the conversation and copied by Copy Answer.
    /// Separate source details, prompts and disclosure copy stay outside it.
    var narrativeText: String {
        if let text = answerText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return text
        }
        return [conclusion, explanation]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    var researchAuthorityLabel: String? {
        if let supplied = authorityLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !supplied.isEmpty {
            return supplied
        }
        switch authorityStatus {
        case "supported_by_enacted_text": return "Supported by enacted text"
        case "official_supporting_guidance": return "Official supporting guidance — noncontrolling"
        case "conditional": return "Conditional on Project facts"
        case "insufficient_evidence": return "Insufficient enacted evidence"
        case "project_context": return "Project facts only — not code authority"
        default: return nil
        }
    }

    func researchMetadataText(sourceStatus: String, includeEdition: Bool = true) -> String {
        var parts: [String] = []
        if includeEdition, let edition = codeEdition?.trimmingCharacters(in: .whitespacesAndNewlines), !edition.isEmpty {
            parts.append("Edition: \(edition)")
        }
        let normalizedStatus = sourceStatus.trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalizedStatus.isEmpty {
            parts.append("Source status: \(normalizedStatus == "changed" ? "Changed — review before relying" : "Current when researched")")
        }
        if let date = researchSourceDateLabel {
            parts.append("Sources checked: \(date)")
        }
        return parts.joined(separator: " · ")
    }

    func structuredCopyText(sourceStatus: String) -> String {
        var sections: [String] = ["per codes Assistant"]
        if let label = researchAuthorityLabel { sections.append(label) }

        let narrative = narrativeText
        if !narrative.isEmpty { sections.append(narrative) }

        let metadata = researchMetadataText(sourceStatus: sourceStatus)
        if !metadata.isEmpty { sections.append(metadata) }
        if let disclosure = codeBasis?.disclosure, !disclosure.isEmpty { sections.append("Code basis\n\(disclosure)") }
        if let limitation = codeBasis?.limitation, !limitation.isEmpty { sections.append("Code-basis limitation\n\(limitation)") }
        if !researchCorpusMetadataLines.isEmpty {
            sections.append("Corpus basis\n" + researchCorpusMetadataLines.map { "• \($0)" }.joined(separator: "\n"))
        }

        func appendList(_ title: String, _ items: [String]) {
            let cleaned = items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !cleaned.isEmpty { sections.append(title + "\n" + cleaned.map { "• \($0)" }.joined(separator: "\n")) }
        }
        appendList("Assumptions", assumptions)
        appendList("Missing Project facts", missingFacts)
        appendList("Limitations", evidenceLimitations)
        appendList("Follow-up questions", followUpQuestions)
        appendList("Additional evidence needed", additionalEvidenceNeeded)

        if !citations.isEmpty {
            let lines = citations.map { citation in
                var identity = [citation.corpusLabel, citation.codePrefix, citation.sectionNumber, citation.title]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                let detail = [citation.codeEdition, citation.applicabilityStatus, citation.relevance]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                if !detail.isEmpty { identity += " — \(detail)" }
                return "• \(identity)"
            }
            sections.append("Citations\n" + lines.joined(separator: "\n"))
        }

        let warning = disclaimer?.trimmingCharacters(in: .whitespacesAndNewlines)
        sections.append((warning?.isEmpty == false ? warning! + "\n" : "") + "per codes is AI-assisted research, not an official interpretation. Verify the cited sources before filing, design, permitting, or construction reliance.")
        return sections.joined(separator: "\n\n")
    }

    var researchSourceDateLabel: String? {
        researchSourceDateLabel(in: .autoupdatingCurrent)
    }

    func researchSourceDateLabel(in timeZone: TimeZone) -> String? {
        guard
            let value = sourceAsOf?.trimmingCharacters(in: .whitespacesAndNewlines),
            !value.isEmpty
        else {
            return nil
        }

        let dateOnly = value.count == 10
        let parsingOptions: [ISO8601DateFormatter.Options] = dateOnly ? [[.withFullDate]] : [
            [.withInternetDateTime, .withFractionalSeconds],
            [.withInternetDateTime]
        ]
        let parsedDate = parsingOptions.lazy.compactMap { options -> Date? in
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = options
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            return formatter.date(from: value)
        }.first
        guard let parsedDate else { return nil }

        let displayFormatter = DateFormatter()
        displayFormatter.calendar = Calendar(identifier: .gregorian)
        displayFormatter.locale = Locale(identifier: "en_US_POSIX")
        displayFormatter.timeZone = dateOnly ? TimeZone(secondsFromGMT: 0) : timeZone
        displayFormatter.dateFormat = "yyyy-MM-dd"
        return displayFormatter.string(from: parsedDate)
    }

    var researchCorpusMetadataLines: [String] {
        let entries = (codeBasis?.searchedCorpora ?? []).map { ("Searched", $0) }
            + (codeBasis?.pinnedCorpora ?? []).map { ("Explicit evidence", $0) }
        return entries.map { kind, corpus in
            let identity = [corpus.label, corpus.id]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty }) ?? "Code library"
            let edition = corpus.codeEdition?.trimmingCharacters(in: .whitespacesAndNewlines)
            let editionLabel = if let edition, !edition.isEmpty {
                "Edition: \(edition)"
            } else {
                "Edition not provided"
            }
            return [
                kind,
                identity,
                editionLabel,
                "Applicability: \(researchApplicabilityStatusLabel(corpus.applicabilityStatus))"
            ].joined(separator: " · ")
        }
    }

    func researchApplicabilityStatusLabel(_ value: String?) -> String {
        let status = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        switch status {
        case "current-enacted-edition": return "Current enacted edition"
        case "historical": return "Historical"
        case "future-effective": return "Future effective"
        case "": return "Applicability status not provided"
        default:
            return status
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
                .split(separator: " ")
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")
        }
    }

    var researchSourceBoundaryText: String {
        let summary = sourceSummary
        let cited = summary?.citedProvisionCount ?? 0
        let reviewed = summary?.reviewedOnlyProvisionCount ?? 0
        let supporting = summary?.supportingCitationCount ?? 0
        let contextual = summary?.contextualProvisionCount ?? 0
        let unresolved = summary?.unresolvedProjectFactCount ?? missingFacts.count
        let limits = evidenceLimitations.count
        var parts: [String] = []

        if authorityStatus == "official_supporting_guidance" {
            let fallbackOfficialSourceKeys = Set(
                (supportingSources ?? []).compactMap { source -> String? in
                    let sourceID = source.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !sourceID.isEmpty {
                        return sourceID
                    }
                    let sourceURL = source.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return sourceURL.isEmpty ? nil : sourceURL
                }
            )
            let officialSources = fallbackOfficialSourceKeys.isEmpty
                ? summary?.supportingWebSourceCount ?? 0
                : fallbackOfficialSourceKeys.count
            if officialSources > 0 {
                parts.append("Based on \(officialSources) approved official supporting \(officialSources == 1 ? "source" : "sources")")
            } else {
                parts.append("Based on approved official supporting guidance")
            }
            parts.append("No enacted provision cited")
        } else if mode == "project_context", let projectFacts = summary?.projectFactCount, projectFacts > 0 {
            parts.append("Based on \(projectFacts) saved Project \(projectFacts == 1 ? "fact" : "facts")")
        } else if cited > 0 {
            parts.append("Cited \(cited) enacted \(cited == 1 ? "provision" : "provisions")")
            if supporting > 0 {
                parts.append("\(supporting) supporting \(supporting == 1 ? "citation" : "citations")")
            }
            if reviewed > 0 {
                parts.append("\(reviewed) additional \(reviewed == 1 ? "provision" : "provisions") reviewed")
            }
        } else if let enacted = summary?.enactedProvisionCount, enacted > 0 {
            parts.append("Based on \(enacted) enacted \(enacted == 1 ? "provision" : "provisions")")
            if let pinned = summary?.userPinnedCount, pinned > 0 {
                parts.append("\(pinned) pinned by you")
            }
            if let discovered = summary?.permitextDiscoveredCount, discovered > 0 {
                parts.append("\(discovered) identified by per codes")
            }
            if let crossReferences = summary?.crossReferenceCount, crossReferences > 0 {
                parts.append("\(crossReferences) cross-references reviewed")
            }
        } else {
            parts.append("Grounded in the cited sources")
        }

        if contextual > 0, cited == 0, authorityStatus != "official_supporting_guidance" {
            parts.append("\(contextual) contextual \(contextual == 1 ? "provision" : "provisions") reviewed separately")
        }
        parts.append(unresolved == 0
            ? "No unresolved project facts identified"
            : "\(unresolved) project \(unresolved == 1 ? "fact remains" : "facts remain") unresolved")
        parts.append(limits == 0
            ? "No additional evidence limits identified"
            : "\(limits) evidence \(limits == 1 ? "limit" : "limits")")
        return parts.joined(separator: " · ")
    }
}

struct ResearchSupportedPoint: Codable, Hashable, Sendable {
    var heading: String = ""
    var explanation: String? = nil
    var sectionID: String? = nil
    var sourceIDs: [String]? = nil
    var evidenceRole: String? = nil
}

struct ResearchCitation: Codable, Hashable, Identifiable, Sendable {
    var sourceID: String? = nil
    var sectionID: String? = nil
    var sourceIDs: [String]? = nil
    var codePrefix: String? = nil
    var sectionNumber: String? = nil
    var title: String? = nil
    var evidenceRole: String? = nil
    var relevance: String? = nil
    var codeVersion: String? = nil
    var codeEdition: String? = nil
    var corpusID: String? = nil
    var corpusLabel: String? = nil
    var applicabilityStatus: String? = nil

    var id: String {
        let boundIdentity = [sectionID, sourceIDs?.sorted().joined(separator: ",")]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ":")
        if !boundIdentity.isEmpty { return boundIdentity }
        return sourceID ?? [codePrefix, sectionNumber, title].compactMap { $0 }.joined(separator: ":")
    }
}

// MARK: - Notebook

struct NotebookAccess: Codable, Hashable, Sendable {
    let role: String
    let readOnly: Bool
}

struct NotebookCardListRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let projectID: String
}

struct NotebookCardGetRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let projectID: String
    let cardID: String
    var versionOnly: Bool? = nil
}

struct NotebookCardVersionResponse: Decodable {
    let version: Int
}

struct NotebookCardSaveRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let projectID: String
    let cardID: String?
    let expectedVersion: Int
    let cardType: String
    let title: String
    let document: NotebookDocument
    var evidenceLinks: [NotebookEvidenceLink] = []
    var clientMutationID: String? = nil
    var openQuestions: [NotebookQuestion]? = nil
    var editedAtMS: Int64? = nil
}

struct NotebookCardDeleteRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let projectID: String
    let cardID: String
    let expectedVersion: Int
    var recoverable: Bool? = nil
}

struct NotebookCardListResponse: Codable, Hashable, Sendable {
    let schemaVersion: Int
    let projectID: String
    let cards: [ProjectNotebookCardSummary]
    var access: NotebookAccess? = nil
}

struct NotebookCardResponse: Codable, Hashable, Sendable {
    let card: NotebookCard
}

struct NotebookCardDeleteResponse: Codable, Hashable, Sendable {
    let cardID: String
    let deletedAt: String
}

struct NotebookAssetUploadRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let projectID: String
    let assetID: String
    let contentType: String
    let width: Int?
    let height: Int?
}

struct NotebookAssetReadRequest: Codable, Hashable, Sendable {
    let auth: BackendAuthContext
    let projectID: String
    let assetID: String
}

struct NotebookAssetUploadResponse: Codable, Hashable, Sendable {
    let asset: NotebookImageAsset
}

struct NotebookImageAsset: Codable, Hashable, Sendable {
    let projectID: String
    let assetID: String
    let url: String
    let storageProvider: String
    let contentType: String
    let size: Int
    let width: Int?
    let height: Int?
    let uploadedAt: String
}

struct NotebookQuestion: Codable, Hashable, Identifiable, Sendable {
    var id: String = UUID().uuidString.lowercased()
    var text: String
    var why: String = ""
    var status: String = "open"
    var resolution: String = ""

    /// Match the server's question contract before an autosave becomes an
    /// immutable retry attempt. Incomplete text stays in the local draft.
    static func validationMessage(in questions: [Self]) -> String? {
        guard questions.count <= 40 else { return "A Note supports up to 40 questions." }
        var ids = Set<String>()
        let forbidden = CharacterSet(charactersIn: "\u{0000}"..."\u{0008}")
            .union(CharacterSet(charactersIn: "\u{000B}"..."\u{000C}"))
            .union(CharacterSet(charactersIn: "\u{000E}"..."\u{001F}"))
        for (index, question) in questions.enumerated() {
            let number = index + 1
            let id = question.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, id.utf16.count <= 100, id.rangeOfCharacter(from: forbidden) == nil,
                  ids.insert(id).inserted else { return "Question \(number) has an invalid or repeated ID." }
            guard ["open", "resolved"].contains(question.status) else { return "Question \(number) has an invalid status." }
            for (value, label, maximum, required) in [
                (question.text, "question text", 1000, true),
                (question.why, "why it matters", 2000, false),
                (question.resolution, "resolution explanation or source", 4000, question.status == "resolved")
            ] {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if required && trimmed.isEmpty { return "Question \(number) needs \(label) before it can sync." }
                if trimmed.utf16.count > maximum { return "Question \(number): keep \(label) within \(maximum) characters." }
                if trimmed.rangeOfCharacter(from: forbidden) != nil { return "Question \(number): remove unsupported control characters from \(label)." }
            }
        }
        return nil
    }
}

struct NotebookCard: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var version: Int
    let createdAt: String
    var updatedAt: String
    var archivedAt: String? = nil
    var deletedAt: String? = nil
    var projectIDs: [String] = []
    var schemaVersion: Int = 2
    var cardType: String = "finding"
    var title: String
    var document: NotebookDocument
    var evidenceLinks: [NotebookEvidenceLink] = []
    var plainText: String = ""
    var openQuestions: [NotebookQuestion]? = nil
}

enum ResearchNotebookHandoffPresentation {
    static func boundedText(_ text: String, maximumUTF16Count: Int) -> String {
        guard text.utf16.count > maximumUTF16Count else { return text }
        var result = ""
        var count = 0
        for character in text {
            let length = String(character).utf16.count
            guard count + length < maximumUTF16Count else { break }
            result.append(character)
            count += length
        }
        return result + "…"
    }

}

struct NotebookDocument: Codable, Hashable, Sendable {
    var schema: String = "permitext-notebook-card"
    var schemaVersion: Int = 2
    var format: String = "blocknote-json"
    var document: [NotebookBlock]

    static var empty: NotebookDocument {
        NotebookDocument(document: [NotebookBlock.paragraph()])
    }
}

struct NotebookBlock: Codable, Hashable, Identifiable, Sendable {
    var id: String
    // Source and calculation handoffs may not have passed through BlockNote
    // yet. Give those blocks stable presentation IDs without rewriting their
    // saved document merely by opening it on another device.
    var hadExplicitID = true
    var type: String
    var props: NotebookBlockProps
    var content: [NotebookInlineContent]?
    var children: [NotebookBlock]
    var tableContent: NotebookJSONValue? = nil

    static func paragraph(_ text: String = "") -> NotebookBlock {
        NotebookBlock(
            id: UUID().uuidString,
            type: "paragraph",
            props: .text,
            content: text.isEmpty ? [] : [.text(text)],
            children: []
        )
    }

    static func textBlock(type: String, text: String = "", level: Int? = nil) -> NotebookBlock {
        var props = NotebookBlockProps.text
        props.level = level
        return NotebookBlock(
            id: UUID().uuidString,
            type: type,
            props: props,
            content: text.isEmpty ? [] : [.text(text)],
            children: []
        )
    }

    static func reference(kind: String, id: String, label: String, conversationID: String? = nil) -> NotebookBlock {
        NotebookBlock(
            id: UUID().uuidString,
            type: "paragraph",
            props: .text,
            content: [
                NotebookInlineContent(
                    type: "permitextReference",
                    props: NotebookReferenceProps(
                        referenceKind: kind,
                        referenceID: id,
                        label: label,
                        conversationID: conversationID
                    )
                )
            ],
            children: []
        )
    }

    static func image(url: String, name: String, caption: String = "", width: Int? = nil) -> NotebookBlock {
        var props = NotebookBlockProps.text
        props.url = url
        props.name = name
        props.caption = caption
        props.showPreview = true
        props.previewWidth = width
        return NotebookBlock(
            id: UUID().uuidString,
            type: "image",
            props: props,
            content: nil,
            children: []
        )
    }
}

// BlockNote tables store an object rather than the inline-content array used
// by text blocks. Keep the complete object so native open/save cannot flatten
// rows or discard cell formatting, links, spans and column widths.
indirect enum NotebookJSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Decimal)
    case string(String)
    case array([NotebookJSONValue])
    case object([String: NotebookJSONValue])

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let result = try? value.decode(Bool.self) { self = .bool(result) }
        else if let result = try? value.decode(String.self) { self = .string(result) }
        else if let result = try? value.decode(Decimal.self) { self = .number(result) }
        else if let result = try? value.decode([NotebookJSONValue].self) { self = .array(result) }
        else { self = .object(try value.decode([String: NotebookJSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .bool(let result): try value.encode(result)
        case .number(let result): try value.encode(result)
        case .string(let result): try value.encode(result)
        case .array(let result): try value.encode(result)
        case .object(let result): try value.encode(result)
        }
    }
}

extension NotebookBlock {
    private enum CodingKeys: String, CodingKey { case id, type, props, content, children }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let savedID = try fields.decodeIfPresent(String.self, forKey: .id)
        hadExplicitID = savedID != nil
        let path = decoder.codingPath.compactMap(\.intValue).map(String.init).joined(separator: "-")
        id = savedID ?? "native-idless-block:\(path.isEmpty ? "root" : path)"
        type = try fields.decode(String.self, forKey: .type)
        props = try fields.decode(NotebookBlockProps.self, forKey: .props)
        children = try fields.decode([NotebookBlock].self, forKey: .children)
        if type == "table" {
            let value = try fields.decode(NotebookJSONValue.self, forKey: .content)
            guard case .object(let object) = value, object["type"] == .string("tableContent") else {
                throw DecodingError.dataCorruptedError(forKey: .content, in: fields, debugDescription: "Expected BlockNote table content.")
            }
            tableContent = value
            content = nil
        } else {
            tableContent = nil
            content = try fields.decodeIfPresent([NotebookInlineContent].self, forKey: .content)
        }
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        if hadExplicitID { try fields.encode(id, forKey: .id) }
        try fields.encode(type, forKey: .type)
        try fields.encode(props, forKey: .props)
        try fields.encode(children, forKey: .children)
        if let tableContent { try fields.encode(tableContent, forKey: .content) }
        else { try fields.encodeIfPresent(content, forKey: .content) }
    }
}

struct NotebookBlockProps: Codable, Hashable, Sendable {
    var backgroundColor: String? = "default"
    var textColor: String? = "default"
    var textAlignment: String? = "left"
    var level: Int? = nil
    var start: Int? = nil
    var isToggleable: Bool? = nil
    var url: String? = nil
    var name: String? = nil
    var caption: String? = nil
    var showPreview: Bool? = nil
    var previewWidth: Int? = nil
    var lineSpacing: String? = nil

    static var text: NotebookBlockProps { NotebookBlockProps() }
}

struct NotebookInlineContent: Codable, Hashable, Sendable {
    var type: String
    var text: String? = nil
    var styles: NotebookTextStyles? = nil
    var href: String? = nil
    var content: [NotebookInlineContent]? = nil
    var props: NotebookReferenceProps? = nil

    static func text(_ value: String, bold: Bool = false, italic: Bool = false) -> NotebookInlineContent {
        NotebookInlineContent(
            type: "text",
            text: value,
            styles: NotebookTextStyles(bold: bold ? true : nil, italic: italic ? true : nil)
        )
    }
}

struct NotebookTextStyles: Codable, Hashable, Sendable {
    var strike: Bool? = nil
    var bold: Bool? = nil
    var italic: Bool? = nil
    var underline: Bool? = nil
    var code: Bool? = nil
    var textColor: String? = nil
    var backgroundColor: String? = nil
    var superscript: Bool? = nil
    var fontSize: String? = nil
}

struct NotebookReferenceProps: Codable, Hashable, Sendable {
    let referenceKind: String
    let referenceID: String
    let label: String
    var conversationID: String? = nil
    var citationID: String? = nil
}

// Older WebKit snapshots supplied an empty conversation ID for every
// reference. A missing ID and an empty ID represent the same saved link.
extension NotebookReferenceProps {
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        referenceKind = try fields.decode(String.self, forKey: .referenceKind)
        referenceID = try fields.decode(String.self, forKey: .referenceID)
        label = try fields.decode(String.self, forKey: .label)
        let conversation = try fields.decodeIfPresent(String.self, forKey: .conversationID)
        conversationID = conversation == "" ? nil : conversation
        citationID = try fields.decodeIfPresent(String.self, forKey: .citationID)
    }
}

struct NotebookEvidenceLink: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let label: String
    let relationshipRole: String
    let projectID: String
    let notebookCardID: String
    let source: NotebookEvidenceSource
    let passages: [NotebookEvidencePassage]
    let createdAt: String
    let noteTarget: NotebookEvidenceNoteTarget
    var noteTextVersion: Int? = nil
}

struct NotebookEvidenceSource: Codable, Hashable, Sendable {
    let jurisdiction: String
    let codePrefix: String
    let codeEdition: String
    let codeVersion: String
    let sourceID: String
    let sectionID: String
    let sectionNumber: String
    let sectionTitle: String
    let sourceLibraryVersion: String
    var scope: String? = nil
    var blockID: String? = nil
}

struct NotebookEvidencePassage: Codable, Hashable, Sendable {
    let exact: String
    let prefix: String
    let suffix: String
    let start: Int?
    let end: Int?
}

struct NotebookEvidenceNoteTarget: Codable, Hashable, Sendable {
    let scope: String
    let blockID: String
    let exact: String
}

struct AssistantNoteAttachment: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let title: String
    let text: String

    static let maximumCharacters = 100_000
    static let maximumNotes = 24

    static func fits(_ notes: [Self]) -> Bool {
        notes.count <= maximumNotes && notes.reduce(0) { $0 + $1.text.utf16.count } <= maximumCharacters
    }
}


struct AssistantPhoto: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let dataBase64: String
    static let maximum = 4
}
