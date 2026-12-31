import Foundation
import AuthenticationServices
import ClerkKit
import CryptoKit
import Network
import Observation
import os
import os.signpost
import Security
import StoreKit
import SwiftUI

extension Notification.Name {
    static let permitextSavedWorkDidChange = Notification.Name("permitext.savedWorkDidChange")
}

enum PermitextReleaseSurfaceVisibility {
    static let firmCollaboration = false
    static let coordination = false

    static func notebookCardIsVisible(_ cardType: String) -> Bool {
        coordination || cardType != "coordination-item"
    }

    static func visibleNotebookCards(_ cards: [ProjectNotebookCardSummary]) -> [ProjectNotebookCardSummary] {
        cards.filter { notebookCardIsVisible($0.cardType) }
    }
}

/// Presentation only. Checking a plan never grants a capability.
enum InitialEntitlementPresentation: Equatable {
    case checking, resolved, unavailable

    func confirmingStoreKitAccess(authorizedPro: Bool) -> Self {
        authorizedPro ? .resolved : self
    }

    func confirmingBackendAccess(hasPro: Bool, storeKitPending: Bool) -> Self {
        hasPro || !storeKitPending ? .resolved : self
    }

    func afterStoreKitTimeout(requestID: UUID, currentRequestID: inout UUID?) -> Self {
        guard currentRequestID == requestID else { return self }
        // Release the presentation wait, not StoreKit authorization. A fresh
        // account retry can now resolve without waiting on a stalled request.
        currentRequestID = nil
        return self == .checking ? .unavailable : self
    }
}

struct SettingsPlanSummary: Equatable {
    let title: String
    let details: String
    let billing: String
}

func permitextUpgradeCallToActionTitle(
    isStoreKitTestProActive: Bool,
    currentPlan: AppPlan,
    proProductDisplayPrice: String?,
    isStoreKitBusy: Bool
) -> String {
    if currentPlan == .pro {
        return isStoreKitTestProActive ? "Pro (Test) Active" : "Pro Active"
    }
    if isStoreKitBusy { return "Starting Apple purchase..." }
    if let displayPrice = proProductDisplayPrice?.trimmingCharacters(in: .whitespacesAndNewlines),
       !displayPrice.isEmpty {
        return "Upgrade to Pro - \(displayPrice)/month"
    }
    return "Upgrade to Pro"
}

func permitextProfessionalWorkspaceRequirementMessage() -> String {
    "Upgrade to Pro to unlock unlimited saved work and notes, Projects, professional exports, and offline access."
}

enum ProjectHubLoadError: LocalizedError {
    case projectUnavailable
    case signInRequired

    var errorDescription: String? {
        switch self {
        case .projectUnavailable:
            return "This Project is no longer available."
        case .signInRequired:
            return "Sign in from Settings to load the synced Notebook and Assistant history."
        }
    }
}

enum ResearchProjectSyncError: LocalizedError {
    case projectNotSynced

    var errorDescription: String? {
        "per codes could not sync this Project before opening Assistant. Check your connection and try again."
    }
}

enum PurchasePolicyError: LocalizedError {
    case acceptanceRequired
    case unavailable

    var errorDescription: String? {
        switch self {
        case .acceptanceRequired:
            return "Review and accept the current policies before subscribing."
        case .unavailable:
            return "Purchases are temporarily unavailable while approved policy versions are being prepared."
        }
    }
}

enum SectionDetailLoadResult {
    case loaded(ReaderSectionDetail)
    case missing
    case failed(String)
}

enum NoteSaveResult: Equatable {
    case saved
    case failed(persistedBody: String, message: String)
}

enum ClerkCallbackRoutingPolicy {
    static func matches(_ url: URL, configuredRedirectURL: String) -> Bool {
        guard
            let actual = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let expected = URLComponents(string: configuredRedirectURL),
            actual.scheme?.lowercased() == expected.scheme?.lowercased()
        else {
            return false
        }

        let expectedHost = expected.host?.lowercased()
        let expectedPath = normalizedPath(expected.path)
        if expectedHost != nil || !expectedPath.isEmpty {
            guard
                actual.host?.lowercased() == expectedHost,
                normalizedPath(actual.path) == expectedPath
            else {
                return false
            }
        }
        return true
    }

    private static func normalizedPath(_ path: String) -> String {
        path.isEmpty || path == "/" ? "" : path
    }
}

// History changes on scroll. Track it only in views that read it.
@MainActor @Observable
private final class SearchActivityState {
    var recentlyViewedSections: [RecentlyViewedEntry] = []
    var projects: [String: ProjectSearchActivity] = [:]
}

@MainActor
final class CodeLibraryViewModel: ObservableObject {
    private enum PostClerkAuthenticationAction: Equatable {
        case none
        case purchasePro
        case restorePurchases
    }

    private struct AuthoredContentSnapshot: Sendable {
        let store: AuthoredCodeStore
        let codeSections: [CodeSectionCategory]
        let resolvedCodeSectionID: Int64?
        let chapters: [CodeChapter]
    }

    private struct SQLiteContentSnapshot: Sendable {
        let database: CodeDatabase
        let loader: SQLiteChapterLoader
        let chapters: [CodeChapter]
    }

    struct ChapterBlockDescriptor: Identifiable, Sendable {
        let sectionID: Int64
        let groupLabel: String?

        var id: Int64 { sectionID }
    }

    struct ChapterReaderBlockSummary: Identifiable, Hashable {
        let id: Int64
        let sectionNumber: String
        let title: String
        let displayTitle: String
        let kind: CodeSectionKind
        let groupLabel: String?
    }

    @Published private(set) var availableVersions: [BundledCodeVersion] = []
    @Published private(set) var availableJurisdictions: [BundledJurisdiction] = []
    @Published private(set) var codeSections: [CodeSectionCategory] = []
    @Published private(set) var chapters: [CodeChapter] = []
    @Published private(set) var searchResults: [CodeSearchResult] = []
    @Published private(set) var isSearchInProgress = false
    @Published private(set) var recentSearches: [String] = []
    @Published private(set) var pinnedSearches: [String] = []
    private let searchActivity = SearchActivityState()
    private(set) var recentlyViewedSections: [RecentlyViewedEntry] {
        get { searchActivity.recentlyViewedSections }
        set { searchActivity.recentlyViewedSections = newValue }
    }
    private var projectSearchActivity: [String: ProjectSearchActivity] {
        get { searchActivity.projects }
        set { searchActivity.projects = newValue }
    }
    @Published private(set) var searchTabRetapCount = 0
    @Published private(set) var bookmarks: [BookmarkedSection] = []
    @Published private(set) var removedSavedPassages: [SavedPassageRemoval] = []
    @Published private(set) var savedRemovalUndoFailed = false
    @Published private(set) var projectBookmarksByFolderID: [Int64: [BookmarkedSection]] = [:]
    @Published private(set) var recoveryEvidenceByFolderID: [Int64: RecoveryEvidence] = [:]
    @Published private(set) var projectEvidenceRecordCountByFolderID: [Int64: Int] = [:]
    @Published private(set) var exportState: BookmarkExportState = .idle
    @Published private(set) var folders: [CodeFolder] = []
    @Published private(set) var readerSaveDestinationChoice: NativeReaderSaveDestination = .unassigned
    @Published private(set) var activeProjectID: Int64?
    // Navigation starts at the chooser on every launch. The last save destination
    // can still be restored without reopening a Project's private workspace.
    @Published private(set) var openProjectID: Int64?
    private(set) var projectWorkspaceSessionID = UUID() { didSet { endVisits() } }
    struct ProjectSaveRequest: Identifiable {
        let id = UUID()
        let accountID: String?
        let codeVersion: String?
        let sectionID: Int64?
        let blockID: String
        let noteBody: String?
        var selectedExcerpts: [Int64: [String]] = [:]
        var excerptOccurrences: [Int64: [String: [Int]]] = [:]
        var evidencePreviews: [BookmarkedSection] = []
    }
    @Published private(set) var projectSaveRequest: ProjectSaveRequest?
    // Only the originating account can resume a protected action. Never persist
    // typed notes or excerpts in preferences while waiting for checkout.
    enum ProjectIntent {
        case create
        case open(Int64)
        case select(ProjectSaveRequest)
    }
    private var pendingProjectIntent: ProjectIntent?
    @Published var presentNewProject = false
    @Published var completingAccountDeletion = false
    @Published var showsPostDeletionWelcome = false
    @Published var sessionExpired = false
    @Published private(set) var hasNetworkReading = false

    func requestProjectAfterUpgrade(_ intent: ProjectIntent) {
        guard signedInAccount != nil, !defersEntitlementPresentation, !hasProjectAccess else {
            requireProjectAccess()
            return
        }
        cancelPendingProAction()
        pendingProjectIntent = intent
        requireProjectAccess()
    }

    func resumeProjectAfterUpgrade() {
        guard ownsAccountSync, signedInAccount != nil, currentPlan == .pro, hasProjectAccess,
              !isProSubscriptionStorePresented, !isClerkAuthenticationPresented else { return }
        let intent = pendingProjectIntent
        pendingProjectIntent = nil
        switch intent {
        case .create: presentNewProject = true
        case .open(let id): openProjectWorkspace(id)
        case .select(let request):
            if request.accountID == signedInAccount?.appUserID { projectSaveRequest = request }
        case nil: resumePendingProSave()
        }
    }

    @Published private(set) var currentPlan: AppPlan {
        didSet {
            if currentPlan == .pro {
                Task { @MainActor [weak self] in self?.resumeProjectAfterUpgrade() }
            }
        }
    }
    @Published var accountPresentationOwnerID: UUID?
    private weak var sharedAccountLibrary: CodeLibraryViewModel?
    // Independent Search readers need bookmark controls immediately, but not
    // account-wide Saved previews. Never export a partial presentation.
    private var hasDeferredSavedPresentation = false
    private var sharedSavedSessionID: UUID?
    private var pendingProSave: PendingProSaveIntent? {
        didSet {
            if ownsAccountSync { PendingProSaveIntent.store(pendingProSave, defaults: preferencesDefaults) }
        }
    }
    @Published private(set) var currentEntitlementSource: EntitlementSource
    @Published private(set) var currentCapabilityContract: PermitextCapabilityContract? = nil
    @Published private(set) var initialEntitlementPresentation: InitialEntitlementPresentation = .resolved
    private var initialBackendEntitlementResolved = false
    private var initialStoreKitPresentationRequestID: UUID?
    @Published private(set) var entitlementPrompt: EntitlementRequirement? {
        didSet {
            if let entitlementPrompt { sharedAccountLibrary?.entitlementPrompt = entitlementPrompt }
        }
    }
    @Published private(set) var activeCodeSources: ActiveCodeSources? = nil
    @Published private(set) var activeCodeSourcesError: String? = nil
    @Published private(set) var activeCodeSourceRevision = UUID()

    @Published private(set) var signedInAccount: SignedInAccount? {
        didSet {
            guard oldValue?.appUserID != signedInAccount?.appUserID else { return }
            pendingProjectIntent = nil
            presentNewProject = false
            showsPostDeletionWelcome = false
            sessionExpired = false
            settingsAccountProfile = nil
            lastSettingsPlanSummary = nil
            deferredContinuitySyncTask?.cancel()
            deferredContinuitySyncTask = nil
            readerSaveDestinationChoice = NativeReaderSaveDestination.load(accountID: signedInAccount?.appUserID, defaults: preferencesDefaults)
            activeProjectID = nil
            openProjectID = nil
            notebookCardOpening = nil
            loadProjectSearchActivity()
            researchHistoryProjectFilter = "all"
            researchHistoryIsPresented = false
            researchTitleUpdates = [:]
            projectSaveRequest = nil
            reloadActiveCodeSourcePreferences(forceInvalidation: true)
            endVisits()
            privateSessionID = UUID()
            notebookAnswerOpening = nil
            initialEntitlementPresentation = signedInAccount == nil ? .resolved : .checking
            initialBackendEntitlementResolved = signedInAccount == nil
            initialStoreKitPresentationRequestID = nil
            contentTrashEntries = []
            contentTrashMessage = nil
            isContentTrashBusy = false
            storeKitOperationMessage = nil
            externallyLoadedBookmarksByCodeVersion.removeAll()
            dismissSavedRemovalUndo()
            restoreWorkspaceSelection(restoringReaderContext: true)
            if oldValue != nil {
                pendingResearchSelections = []
                pendingResearchPrompt = nil
                pendingProSave = nil
            } else if var pending = pendingProSave {
                if pending.accountID == nil || pending.accountID == signedInAccount?.appUserID {
                    pending.accountID = signedInAccount?.appUserID
                    pendingProSave = pending
                } else {
                    pendingProSave = nil
                }
            }
        }
    }
    @Published private(set) var privateSessionID = UUID()
    @Published private(set) var settingsAccountProfile: AccountProfile?
    @Published private(set) var lastSettingsPlanSummary: SettingsPlanSummary?
    private var settingsProfileRequestID = UUID()
    private var researchSelectionID = UUID()

    var privateRequestIdentity: NativePrivateRequestIdentity? {
        signedInAccount.map { NativePrivateRequestIdentity(accountID: $0.appUserID, sessionID: privateSessionID) }
    }

    var researchRequestIdentity: NativeResearchRequestIdentity? {
        privateRequestIdentity.map {
            NativeResearchRequestIdentity(account: $0, conversationID: activeResearchConversationID, selectionID: researchSelectionID)
        }
    }
    @Published private(set) var isAccountBusy = false
    @Published private(set) var showsSignedOutWelcome = false
    @Published private(set) var accountAuthenticationMessage: String?
    @Published private(set) var accountAuthenticationCompletionID: UUID?
    @Published var isClerkAuthenticationPresented = false
    @Published private(set) var pendingPlanChoiceAccountID: String?
    // Survives a Reader reload but deliberately resets on each process launch.
    @Published var enteredAppThisLaunch = false
    var isFirstUseAuthenticationPresented = false
    private var newClerkSignUpSessionID: String?
    private let persistsSignedInAccount: Bool
    private static let pendingPlanChoiceKey = "permitext.account.pendingPlanChoice"
    @Published private(set) var clerkAuthenticationPresentationOwnerID: UUID?
    @Published private(set) var clerkCreatesAccount = false
    @Published private(set) var isResumingClerkAuthenticationCallback = false
    @Published var isProSubscriptionStorePresented = false
    @Published private(set) var organizations: [PermitextOrganization] = []
    @Published private(set) var isOrganizationWorkspaceLoading = false
    @Published private(set) var pendingOrganizationInvitationToken: String?
    @Published private(set) var contentTrashEntries: [ContentTrashEntry] = []
    @Published private(set) var contentTrashMessage: String?
    @Published private(set) var isContentTrashBusy = false
    @Published private(set) var pendingUserContentSyncCount = 0
    @Published private(set) var userContentSyncConflicts: [UserContentSyncConflict] = []
    @Published private(set) var proProductDisplayPrice: String?
    @Published private(set) var researchProductDisplayPrice: String?
    @Published private(set) var isStoreKitResearchActive = false
    @Published private(set) var storeKitLoadedProductIDs: [String] = []
    @Published private(set) var storeKitDebugSummary: String = "not checked"
    @Published private(set) var storeKitTransactionEnvironment: String?
    @Published private(set) var isStoreKitBusy = false
    @Published private(set) var isStoreKitRestoreInProgress = false
    @Published private(set) var storeKitOperationMessage: String?
    @Published private(set) var currentPolicyConfiguration: BackendCurrentPoliciesResponse?
    @Published private(set) var researchTurnAllowance: ResearchTurnAllowance?
    @Published private(set) var researchTurnProductDisplayPrices: [String: String] = [:]
    @Published private(set) var isResearchTurnPurchaseBusy = false
    @Published private(set) var researchTurnPurchaseMessage: String?
    /// sectionID → ordered list of folderIDs containing that section. Cached
    /// up front so the Reader and Saved screens don't make per-section DB
    /// round trips when rendering the Projects row.
    @Published private(set) var folderMembership: [Int64: [Int64]] = [:]
    @Published private(set) var readerEvidence: [Int64: [Int64: ReaderEvidenceText]] = [:]
    private var readerEvidenceSession: UUID?
    private var readerEvidenceVersion: String?
    @Published var selectedVersionFileName: String = ""
    @Published var selectedJurisdictionKey: String = ""
    @Published var selectedCodeSectionID: Int64?
    @Published var statusMessage: String?
    @Published private(set) var accountDeletionServerCode: String?
    @Published var readerTheme: ReaderTheme
    @Published private(set) var isInitialContentLoaded: Bool = false {
        didSet {
            if isInitialContentLoaded { Task { @MainActor [weak self] in self?.resumePendingProSave() } }
            guard ownsAccountSync, isInitialContentLoaded, !oldValue,
                  startupDataReadyDurationMilliseconds == nil else { return }
            let elapsedMilliseconds = startupElapsedMilliseconds
            startupDataReadyDurationMilliseconds = elapsedMilliseconds
            os_signpost(.end, log: AppSignpost.startup, name: "initialDataReady",
                        signpostID: startupSignpostID, "milliseconds=%{public}d", elapsedMilliseconds)
            recordStartupMilestone(.dataReady)
        }
    }
    @Published private(set) var initialLoadProgress: Double = 0
    @Published private(set) var startupDataReadyDurationMilliseconds: Int?
    // App-level readiness after root appearance and splash removal. Correlate
    // with Instruments for OS first-frame timing; data readiness is separate.
    @Published private(set) var startupFirstUsableDurationMilliseconds: Int?
    struct WorkspaceVisit: Identifiable {
        let id = UUID()
        let origin: AppTab
        let destination: AppTab
        let title: String
    }
    @Published private(set) var visits: [WorkspaceVisit] = []

    var previousVisit: WorkspaceVisit? {
        guard let visit = visits.last, visit.destination == selectedTab else { return nil }
        return visit
    }

    func follow(_ tab: AppTab, from title: String? = nil) {
        guard selectedTab != tab else { return }
        if previousVisit == nil { visits.removeAll() }
        let name: String = switch selectedTab {
        case .bookmarks: "Project"
        case .notes: "Note"
        case .research: "Assistant"
        case .search: "Search"
        case .browse: "Reader 1"
        case .browseSecondary: "Reader 2"
        }
        // Revisiting a mounted tab completes the trip instead of creating a loop.
        if let index = visits.lastIndex(where: { $0.origin == tab }) {
            visits.removeSubrange(index...)
        } else {
            visits.append(WorkspaceVisit(origin: selectedTab, destination: tab, title: title ?? name))
        }
        selectedTab = tab
    }

    func endVisits() {
        if !visits.isEmpty { visits.removeAll() }
        if !researchDestinationChoice.isEmpty { researchDestinationChoice = [] }
    }

    func goBack(to visit: WorkspaceVisit) {
        guard previousVisit != nil, let index = visits.firstIndex(where: { $0.id == visit.id }) else { return }
        visits.removeSubrange(index...)
        selectedTab = visit.origin
    }

    @Published private(set) var selectedReaderContext: BrowserContextID = .primary
    @Published var selectedTab: AppTab = .browse {
        didSet {
            guard selectedTab != oldValue else { return }
            if oldValue == .research { notebookAnswerOpening = nil }
            if selectedTab == .browse, selectedReaderContext != .primary { selectedReaderContext = .primary }
            if selectedTab == .browseSecondary, selectedReaderContext != .secondary { selectedReaderContext = .secondary }
            persistWorkspaceSelection()
        }
    }
    @Published var browserTabSwitchRequest: BrowserContextID?
    struct NotebookCardOpening: Equatable {
        let id = UUID()
        let projectID: String
        let cardID: String
    }
    @Published private(set) var notebookCardOpening: NotebookCardOpening?

    func openNotebookCardInNotes(_ cardID: String, projectID: String) {
        guard activeBackendProjectID == projectID, hasProjectAccess, hasCapability(.notebook) else { return }
        notebookCardOpening = NotebookCardOpening(projectID: projectID, cardID: cardID)
        follow(.notes, from: selectedTab == .bookmarks ? "Calculator" : nil)
    }

    func completeNotebookCardOpening(_ opening: NotebookCardOpening) {
        if notebookCardOpening == opening { notebookCardOpening = nil }
    }

    struct NotebookAnswerOpening: Identifiable {
        let id = UUID()
        let conversation: ResearchConversation
        let answerID: String
    }
    @Published var notebookAnswerOpening: NotebookAnswerOpening?
    @Published var activeResearchConversationID: String? {
        didSet {
            if oldValue != activeResearchConversationID {
                researchSelectionID = UUID()
                notebookAnswerOpening = nil
            }
            persistWorkspaceSelection()
        }
    }
    @Published var researchHistoryProjectFilter = "all"
    @Published var researchHistoryIsPresented = false
    private struct ResearchTitleUpdate {
        let title: String
        let confirmedAt: String?

        func applies(over updatedAt: String?) -> Bool {
            guard let confirmedAt, let confirmation = ListTimestamp.date(from: confirmedAt),
                  let updatedAt, let revision = ListTimestamp.date(from: updatedAt) else { return true }
            return confirmation >= revision
        }
    }
    @Published private var researchTitleUpdates: [String: ResearchTitleUpdate] = [:]
    @Published var researchDestinationChoice: [ResearchSelectionRequest] = []
    @Published private(set) var pendingResearchSelections: [ResearchSelectionRequest] = []
    private var pendingResearchPrompt: String?
    @Published private(set) var pendingDeepLinkedSectionID: Int64? = nil
    private var pendingDeepLinkedCodeVersion: String?
    private var pendingCitationHeading: String?
    private var pendingDeepLinkedError: String?
    private var pendingDeepLinkedContext: CodeSourceNavigationContext?
    private var pendingDeepLinkedSessionID: UUID?
    private var pendingDeepLinkedSourceRevision: UUID?

    private let locator: BundleDatabaseLocator
    private let formattingEngine: FormattingEngine
    private let referenceResolver = CodeReferenceResolver()
    private var userContentRepository: UserContentRepository? {
        didSet { cancelProjectPresentationRefresh() }
    }
    private var syncEngine: UserContentSyncEngine
    private let userContentSyncBackend: UserContentSyncBackend
    private let accountUserDataProfiles: AccountUserDataProfileStore?
    private let continuityStore: ContinuityStore
    private let readerThemeStore: ReaderThemeStore
    private let preferencesDefaults: UserDefaults

    // Release notes are per installation. The recovery prompt is only for this account.
    func hasUnreadAppChanges(version: String) -> Bool {
        let key = "percodes.lastOpenedVersion"
        guard let previous = preferencesDefaults.string(forKey: key) else {
            markAppChangesRead(version: version)
            return false
        }
        return previous != version
    }

    func markAppChangesRead(version: String) {
        preferencesDefaults.set(version, forKey: "percodes.lastOpenedVersion")
    }

    func shouldOfferPlanRecovery() -> Bool {
        guard let account = signedInAccount, !defersEntitlementPresentation else { return false }
        let key = "percodes.hadPro." + account.appUserID
        if currentPlan == .pro {
            preferencesDefaults.set(true, forKey: key)
            return false
        }
        return preferencesDefaults.bool(forKey: key)
    }

    func dismissPlanRecovery() {
        if let id = signedInAccount?.appUserID { preferencesDefaults.removeObject(forKey: "percodes.hadPro." + id) }
    }
    private let entitlementService: EntitlementService
    private let lifetimeGrantLookupClient: LifetimeGrantLookupClient
    private let accountBackendClient: AccountBackendClient
    private let ownsAccountSync: Bool
    private let projectHubOfflineCache: ProjectHubOfflineCache
    private var isRestoringWorkspaceSelection = false

    private func persistWorkspaceSelection() {
        guard ownsAccountSync, !isRestoringWorkspaceSelection else { return }
        try? projectHubOfflineCache.store(
            NativeWorkspaceSelection(tab: selectedTab, researchConversationID: activeResearchConversationID,
                                     readerContext: selectedReaderContext),
            accountID: signedInAccount?.appUserID ?? "guest",
            projectID: NativeWorkspaceSelection.cacheProject, scope: NativeWorkspaceSelection.cacheScope
        )
    }

    private func restoreWorkspaceSelection(restoringReaderContext: Bool = false) {
        guard ownsAccountSync else { activeResearchConversationID = nil; return }
        isRestoringWorkspaceSelection = true
        defer { isRestoringWorkspaceSelection = false }
        let saved = try? projectHubOfflineCache.load(
            NativeWorkspaceSelection.self, accountID: signedInAccount?.appUserID ?? "guest",
            projectID: NativeWorkspaceSelection.cacheProject, scope: NativeWorkspaceSelection.cacheScope
        )
        // Launch starts on the left, even when another tab is being restored.
        let readerContext = restoringReaderContext ? (saved?.value.readerContext ?? .primary) : .primary
        guard signedInAccount != nil else {
            activeResearchConversationID = nil
            selectedTab = readerContext == .secondary ? .browseSecondary : .browse
            return
        }
        activeResearchConversationID = saved?.value.researchConversationID
        let savedTab = saved?.value.tab ?? .browse
        let restoredTab: AppTab = !restoringReaderContext && savedTab == .browseSecondary ? .browse : savedTab
        selectedTab = restoredTab == .notes && openProjectID == nil ? .bookmarks : restoredTab
        if selectedTab != .browse && selectedTab != .browseSecondary {
            selectedReaderContext = readerContext
        }
    }
    private let storeKitSubscriptionService = StoreKitSubscriptionService()
    private let storeKitResearchTurnService = StoreKitResearchTurnService()
    private let startupBeganAt = ProcessInfo.processInfo.systemUptime
    private let startupSignpostID: OSSignpostID
    private var postClerkAuthenticationAction: PostClerkAuthenticationAction = .none
    private var clerkAuthenticationAttemptID: UUID?
    private var accountMutationGeneration: UInt64 = 0
    private var startupMilestones = StartupPresentationMilestones()
    private var startupElapsedMilliseconds: Int {
        max(0, Int((ProcessInfo.processInfo.systemUptime - startupBeganAt) * 1_000))
    }

    func recordStartupRootAppeared() {
        guard ownsAccountSync else { return }
        os_signpost(.event, log: AppSignpost.startup, name: "rootNavigationAppeared")
        recordStartupMilestone(.rootAppeared)
    }

    func recordStartupSplashDismissed() {
        guard ownsAccountSync else { return }
        os_signpost(.event, log: AppSignpost.startup, name: "launchSplashDismissed")
        recordStartupMilestone(.splashDismissed)
    }

    private func recordStartupMilestone(_ milestone: StartupPresentationMilestones.Milestone) {
        guard startupMilestones.record(milestone) else { return }
        let elapsedMilliseconds = startupElapsedMilliseconds
        startupFirstUsableDurationMilliseconds = elapsedMilliseconds
        os_signpost(.end, log: AppSignpost.startup, name: "firstUsableContent",
                    signpostID: startupSignpostID, "milliseconds=%{public}d", elapsedMilliseconds)
        os_log(.info, log: AppSignpost.startup,
               "firstUsableContent applicationPresentation milliseconds=%{public}d", elapsedMilliseconds)
    }

    private let recentSearchesDefaultsKey = "recentSearches"
    private let pinnedSearchesDefaultsKey = "pinnedSearches"
    private let recentlyViewedSectionsDefaultsKey = "recentlyViewedSections"
    private var codeDatabase: CodeDatabase?
    private var sqliteChapterLoader: SQLiteChapterLoader?
    private var authoredCodeStore: AuthoredCodeStore?
    private let projectPresentationBuilder = ProjectPresentationBuilder()
    private let projectPresentationSnapshotBuilder = ProjectPresentationSnapshotBuilder()
    private let selectedVersionDefaultsKey = "selectedCodeVersionFileName"
    private let selectedJurisdictionDefaultsKey = "selectedJurisdictionKey"
    private let selectedCodeSectionDefaultsKey = "selectedCodeSectionID"
    private let lastOpenedChapterIDDefaultsKey = "lastOpenedChapterID"
    private var lastChapterPreloadTask: Task<Void, Never>?
    private var speculativeChapterIDs: Set<Int64> = []
    private var codeSectionWarmupTask: Task<Void, Never>?
    private var chapterWarmupTasks: [Int64: Task<Void, Never>] = [:]
    private var warmedChapterIDs: Set<Int64> = []
    private var sectionsCache: [Int64: [CodeSectionSummary]] = [:]
    private var sectionGroupsCache: [Int64: [CodeSectionGroup]] = [:]
    private let sectionDetailCache: NSCache<NSNumber, CachedReaderSectionDetail> = {
        let cache = NSCache<NSNumber, CachedReaderSectionDetail>()
        cache.countLimit = 192
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()
    private let formattedNSTextCache: NSCache<NSString, NSAttributedString> = {
        let cache = NSCache<NSString, NSAttributedString>()
        cache.countLimit = 192
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()
    private let chapterBodyNSTextCache: NSCache<NSString, NSAttributedString> = {
        let cache = NSCache<NSString, NSAttributedString>()
        cache.countLimit = 192
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()
    private var bookmarkedSectionIDs: Set<Int64> = []
    private var versionLoadTask: Task<Void, Never>?
    private var contentLoadTask: Task<Void, Never>?
    private var loadingContentVersionFileName: String?
    private var citationNavigationTask: Task<Void, Never>?
    #if DEBUG
    var debugContentLoadTask: Task<Void, Never>? { contentLoadTask }
    func debugWaitForCitationNavigation() async { await citationNavigationTask?.value }
    var debugBeforeContentPublication: ((String) async -> Void)?
    func debugWaitForContentLoad() async {
        await versionLoadTask?.value
        await contentLoadTask?.value
    }
    #endif

    private var startupWarmupTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    // Tracks the active inner search task so it can be cancelled independently
    // when a new search starts. Without this, Task.detached bodies accumulate
    // concurrently because cancelling the outer Task does not propagate to a
    // detached child.
    private var activeSearchWorkTask: Task<[CodeSearchResult], Never>?
    private var activeExportTask: Task<Void, Never>?
    private var userContentAutoSyncTask: Task<Void, Never>?
    private var scheduledUploadTask: Task<Void, Never>?
    private var deferredContinuitySyncTask: Task<Void, Never>?
    private var savedPresentationRefreshTask: Task<Void, Never>?
    private var projectPresentationRefreshTask: Task<Void, Never>?
    private var projectPresentationRefreshGeneration: UInt64 = 0
    private var isPullingUserContent = false
    private var projectPresentationDeferredForPull = false
    private var foregroundAutomaticSyncTask: Task<Void, Never>?
    private var storeKitUpdatesTask: Task<Void, Never>?
    private var researchTurnStoreKitUpdatesTask: Task<Void, Never>?
    private let networkMonitor = NWPathMonitor()
    private let networkMonitorQueue = DispatchQueue(label: "com.permitext.foreground-sync-network")
    @Published private(set) var isNetworkAvailable = false
    @Published private(set) var networkConnectionGeneration: UInt = 0
    @Published private(set) var notebookReconnectRevision: UInt = 0
    private var notebookDraftEditors: [ObjectIdentifier: NotebookDraftEditorRegistration] = [:]
    private var notebookReconnectTask: Task<Void, Never>?
    private var notebookReconnectRequested = false
    private var notebookReconnectNeedsRetry = false
    private var replayingNotebookDraft: NotebookDraftAddress?
    private var didRunStartupAccountSync = false
    private var activityGate = ActivitySyncGate()
    private var foregroundSyncActive = false
    private var accountAuthorizedStoreKitPlan: AppPlan = .free
    private var activeStoreKitResearch = false
    private var hasActiveBackendProEntitlement = false
    private let automaticSyncRetryDelays: [TimeInterval] = [5, 10, 20, 40, 80]
    @Published private(set) var bookmarkRevision: Int = 0
    private var externallyLoadedBookmarksByCodeVersion: [String: [BookmarkedSection]] = [:]
    @Published private(set) var userContentSyncCheckpoint: UserContentSyncCheckpoint?

#if DEBUG
    var ownsAccountSyncForTesting: Bool { ownsAccountSync }
#endif

    init(
        locator: BundleDatabaseLocator = BundleDatabaseLocator(),
        formattingEngine: FormattingEngine = FormattingEngine(),
        userContentRepository: UserContentRepository? = nil,
        continuityStore: ContinuityStore = .shared,
        readerThemeStore: ReaderThemeStore = ReaderThemeStore(),
        preferencesDefaults: UserDefaults = .standard,
        entitlementService: EntitlementService = LocalEntitlementService(),
        lifetimeGrantLookupClient: LifetimeGrantLookupClient = LocalLifetimeGrantLookupClient(),
        accountBackendClient: AccountBackendClient = PermitextBackendFactory.makeClient(),
        syncBackend: UserContentSyncBackend? = nil,
        loadsInitialContent: Bool = true,
        loadsPersistedAccount: Bool = true,
        persistsSignedInAccount: Bool = true,
        initialSignedInAccount: SignedInAccount? = nil,
        ownsAccountSync: Bool = true,
        privateCacheDirectoryURL: URL? = nil
    ) {
        let startupSignpostID = OSSignpostID(log: AppSignpost.startup)
        self.startupSignpostID = startupSignpostID
        if ownsAccountSync {
            os_signpost(.begin, log: AppSignpost.startup, name: "initialDataReady", signpostID: startupSignpostID)
            os_signpost(.begin, log: AppSignpost.startup, name: "firstUsableContent", signpostID: startupSignpostID)
        }
        self.projectHubOfflineCache = ProjectHubOfflineCache(directoryURL: privateCacheDirectoryURL)
        let loadedSignedInAccount = initialSignedInAccount
            ?? (loadsPersistedAccount ? Self.loadSignedInAccount() : nil)
        if let storedLifetimeUserID = preferencesDefaults.string(
            forKey: LocalEntitlementService.lifetimeGrantUserIDDefaultsKey
        ), loadedSignedInAccount == nil
            || (storedLifetimeUserID != loadedSignedInAccount?.appUserID
                && storedLifetimeUserID != loadedSignedInAccount?.appleUserID) {
            // Migrate away device-global lifetime state left by older builds.
            // A grant is re-applied only after the matching account is
            // authenticated and the backend confirms it.
            LocalEntitlementService.clearLifetimeGrant(defaults: preferencesDefaults)
        }
        let resolvedSyncBackend = syncBackend
            ?? (accountBackendClient as? UserContentSyncBackend)
            ?? NoOpUserContentSyncBackend()
        let resolvedProfiles: AccountUserDataProfileStore?
        let resolvedRepository: UserContentRepository?
        if let userContentRepository {
            resolvedProfiles = nil
            resolvedRepository = userContentRepository
        } else if let profiles = try? AccountUserDataProfileStore(defaults: preferencesDefaults),
                  let databaseURL = try? profiles.databaseURL(accountID: loadedSignedInAccount?.appUserID) {
            resolvedProfiles = profiles
            resolvedRepository = try? UserDataStore(databaseURL: databaseURL)
        } else {
            resolvedProfiles = nil
            resolvedRepository = try? UserDataStore()
        }

        self.locator = locator
        self.formattingEngine = formattingEngine
        self.userContentRepository = resolvedRepository
        self.userContentSyncBackend = resolvedSyncBackend
        self.accountUserDataProfiles = resolvedProfiles
        self.syncEngine = UserContentSyncEngine(
            repository: resolvedRepository,
            backend: resolvedSyncBackend,
            continuityStore: continuityStore
        )
        self.continuityStore = continuityStore
        self.readerThemeStore = readerThemeStore
        self.preferencesDefaults = preferencesDefaults
        self.persistsSignedInAccount = persistsSignedInAccount
        self.pendingPlanChoiceAccountID = preferencesDefaults.string(forKey: Self.pendingPlanChoiceKey)
        self.entitlementService = entitlementService
        self.lifetimeGrantLookupClient = lifetimeGrantLookupClient
        self.accountBackendClient = accountBackendClient
        self.ownsAccountSync = ownsAccountSync
        self.pendingProSave = ownsAccountSync ? PendingProSaveIntent.load(defaults: preferencesDefaults) : nil
        self.currentPlan = entitlementService.currentPlan
        self.currentEntitlementSource = entitlementService.currentEntitlement.source
        self.signedInAccount = loadedSignedInAccount
        self.initialEntitlementPresentation = loadedSignedInAccount != nil && entitlementService.currentPlan != .pro ? .checking : .resolved
        self.readerSaveDestinationChoice = NativeReaderSaveDestination.load(accountID: loadedSignedInAccount?.appUserID, defaults: preferencesDefaults)
        self.userContentSyncCheckpoint = syncEngine.checkpoint(account: loadedSignedInAccount)
        self.readerTheme = readerThemeStore.load()
        self.recentSearches = Self.loadRecentSearches(defaults: preferencesDefaults)
        self.pinnedSearches = Self.loadPinnedSearches(defaults: preferencesDefaults)
        let continuityContext = continuityStore.load()
        self.recentlyViewedSections = continuityContext.recentlyViewedSections
        self.activeProjectID = continuityContext.activeProjectID
        loadProjectSearchActivity()
        reloadActiveCodeSourcePreferences()
        restoreWorkspaceSelection()
        // Independent Readers use the owner's sync pipeline. Opening a passage
        // must not scan pending account work or run account checkpoint migration.
        if ownsAccountSync {
            prepareCanonicalCodeVersionMigration(for: loadedSignedInAccount)
            refreshPendingUserContentSyncCount()
        }
        networkMonitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let becameAvailable = !self.isNetworkAvailable && path.status == .satisfied
                self.isNetworkAvailable = path.status == .satisfied
                self.hasNetworkReading = true
                if becameAvailable {
                    self.networkConnectionGeneration &+= 1
                    self.scheduleNotebookReconnect()
                }
                if becameAvailable,
                   self.isInitialContentLoaded,
                   self.signedInAccount != nil,
                   !self.isAccountBusy {
                    if self.pendingUserContentSyncCount > 0 {
                        await self.performAutomaticUserContentSync()
                    } else {
                        self.recordSyncActivity(returning: true)
                    }
                }
            }
        }
        if ownsAccountSync {
            networkMonitor.start(queue: networkMonitorQueue)
        }
        statusMessage = "Loading code library..."
        isInitialContentLoaded = false
        initialLoadProgress = 0
        #if DEBUG
        runStartupDiagnostics()
        #endif
        if loadsInitialContent {
            reload()
        }
    }

    deinit {
        scheduledUploadTask?.cancel()
        userContentAutoSyncTask?.cancel()
        deferredContinuitySyncTask?.cancel()
        savedPresentationRefreshTask?.cancel()
        projectPresentationRefreshTask?.cancel()
        foregroundAutomaticSyncTask?.cancel()
        notebookReconnectTask?.cancel()
        storeKitUpdatesTask?.cancel()
        researchTurnStoreKitUpdatesTask?.cancel()
        startupWarmupTask?.cancel()
        citationNavigationTask?.cancel()
        networkMonitor.cancel()
    }

    #if DEBUG
    static func preview(includeHistoricalConstruction: Bool = false) -> CodeLibraryViewModel {
        let model = CodeLibraryViewModel(loadsInitialContent: false)
        let version = BundledCodeVersion(
            fileName: "preview-authored-content",
            fileURL: URL(fileURLWithPath: "/dev/null"),
            codeVersion: "2022 Construction Codes",
            contentKind: .authored,
            authoredCodeID: 1,
            jurisdictionID: 1,
            jurisdictionName: "New York City",
            authoredHTMLBundlePath: nil
        )
        let historicalVersion = BundledCodeVersion(
            fileName: "preview-authored-content-2014",
            fileURL: URL(fileURLWithPath: "/dev/null"),
            codeVersion: UserContentSyncCodeVersion.localNYC2014,
            contentKind: .authored,
            authoredCodeID: 41,
            jurisdictionID: 1,
            jurisdictionName: "New York City",
            authoredHTMLBundlePath: nil
        )
        let buildingSectionID: Int64 = 1
        let plumbingSectionID: Int64 = 2

        model.availableVersions = includeHistoricalConstruction
            ? [version, historicalVersion]
            : [version]
        model.availableJurisdictions = [
            BundledJurisdiction(id: "new-york-city", jurisdictionID: 1, name: "New York City")
        ]
        model.codeSections = [
            CodeSectionCategory(id: buildingSectionID, codeID: 1, name: "Building Code"),
            CodeSectionCategory(id: plumbingSectionID, codeID: 1, name: "Plumbing Code")
        ]
        model.chapters = [
            CodeChapter(id: 101, codeSectionID: buildingSectionID, chapterNumber: "1", title: "Administration"),
            CodeChapter(id: 102, codeSectionID: buildingSectionID, chapterNumber: "3", title: "Occupancy Classification and Use"),
            CodeChapter(id: 103, codeSectionID: buildingSectionID, chapterNumber: "5", title: "General Building Heights and Areas"),
            CodeChapter(id: 201, codeSectionID: plumbingSectionID, chapterNumber: "1", title: "Administration"),
            CodeChapter(id: 202, codeSectionID: plumbingSectionID, chapterNumber: "6", title: "Water Supply and Distribution")
        ]
        model.selectedVersionFileName = version.fileName
        model.selectedJurisdictionKey = "new-york-city"
        model.selectedCodeSectionID = buildingSectionID
        model.statusMessage = nil
        model.initialLoadProgress = 1
        model.isInitialContentLoaded = true
        return model
    }
    #endif

    var selectedVersion: BundledCodeVersion? {
        filteredVersions.first { $0.fileName == selectedVersionFileName }
            ?? availableVersions.first { $0.fileName == selectedVersionFileName }
    }

    var isZoningResolutionSelected: Bool {
        guard let codeVersion = selectedVersion?.codeVersion else { return false }
        return UserContentSyncCodeVersion.server(codeVersion) == UserContentSyncCodeVersion.canonicalNYCZoning
    }

    var filteredVersions: [BundledCodeVersion] {
        guard !selectedJurisdictionKey.isEmpty else { return availableVersions }
        return availableVersions.filter { version in
            jurisdictionKey(for: version) == selectedJurisdictionKey
        }
    }

    var enabledBrowseCodeSections: [CodeSectionCategory] {
        guard let preferences = activeCodeSources, let version = selectedVersion else { return [] }
        return codeSections.filter { category in
            Self.activeSourceIdentity(version: version, category: category).map(preferences.isEnabled) ?? true
        }
    }

    // Take one snapshot of the source settings for an entire grid or warmup pass.
    private func browseChapterFilter() -> (CodeChapter) -> Bool {
        guard activeCodeSources != nil else { return { _ in false } }
        guard selectedVersion?.contentKind == .authored else { return { _ in true } }
        let enabled = enabledBrowseCodeSections
        let categoryIDs = Set(enabled.map(\.id))
        let includesUncategorized = enabled.count == codeSections.count
        return { chapter in
            guard let categoryID = chapter.codeSectionID else { return includesUncategorized }
            return categoryIDs.contains(categoryID)
        }
    }

    func isChapterEnabledForBrowsing(_ chapter: CodeChapter) -> Bool {
        let isEnabled = browseChapterFilter()
        return isEnabled(chapter)
    }

    func browseChapters(for codeSectionID: Int64?) -> [CodeChapter] {
        chapters(for: codeSectionID).filter(browseChapterFilter())
    }

    private var browseCategoryMetadata: [String: [CodeSectionCategory]] = [:]
    func isBrowseSourceEnabled(version: BundledCodeVersion?, categoryName: String) -> Bool {
        guard let version, let preferences = activeCodeSources else { return false }
        let canonical = UserContentSyncCodeVersion.server(version.codeVersion)
        // No metadata I/O for the default all-enabled preference.
        guard version.contentKind == .authored,
              preferences.disabledSources.contains(where: { $0.canonicalEdition == canonical }) else { return true }
        let categories: [CodeSectionCategory]
        if version.fileName == selectedVersionFileName { categories = codeSections }
        else if let cached = browseCategoryMetadata[version.fileName] { categories = cached }
        else {
            guard let metadata = try? Self.searchCategoryMetadata(version: version) else { return false }
            if browseCategoryMetadata.count >= 16 { browseCategoryMetadata.removeAll() }
            browseCategoryMetadata[version.fileName] = metadata
            categories = metadata
        }
        guard let category = categories.first(where: {
            ReaderCodePickerIdentity.normalizedName(Self.displayName(forCodeSectionName: $0.name)) ==
                ReaderCodePickerIdentity.normalizedName(categoryName)
        }), let identity = Self.activeSourceIdentity(version: version, category: category) else { return false }
        return preferences.isEnabled(identity)
    }

    func chapters(for codeSectionID: Int64?) -> [CodeChapter] {
        if let authoredCodeStore {
            return authoredCodeStore.chapters(codeSectionID: codeSectionID)
        }

        guard let codeSectionID else { return chapters }
        return chapters.filter { $0.codeSectionID == codeSectionID }
    }

    nonisolated static func activeSourceIdentity(version: BundledCodeVersion, category: CodeSectionCategory) -> ActiveCodeSourceIdentity? {
        guard let jurisdictionID = version.jurisdictionID, let codeID = version.authoredCodeID,
              category.codeID == codeID else { return nil }
        return ActiveCodeSourceIdentity(canonicalEdition: UserContentSyncCodeVersion.server(version.codeVersion),
            jurisdictionID: jurisdictionID, codeID: codeID, categoryID: category.id)
    }

    nonisolated static func allowedSearchCategoryIDs(version: BundledCodeVersion,
        categories: [CodeSectionCategory], preferences: ActiveCodeSources) -> Set<Int64>? {
        let enabled = categories.filter { category in
            guard let identity = activeSourceIdentity(version: version, category: category) else { return true }
            return preferences.isEnabled(identity)
        }
        return enabled.count == categories.count ? nil : Set(enabled.map(\.id))
    }

    // Only needed for editions with disabled sources. Decode category metadata,
    // not prepared section catalogs/search indexes, before deciding to open a store.
    nonisolated static func searchCategoryMetadata(version: BundledCodeVersion) throws -> [CodeSectionCategory] {
        struct Metadata: Decodable {
            struct Category: Decodable { let id: Int64; let codeID: Int64; let name: String }
            let codeSections: [Category]
        }
        let bytes = try Data(contentsOf: version.fileURL)
        let metadata = version.fileURL.pathExtension.lowercased() == "plist"
            ? try PropertyListDecoder().decode(Metadata.self, from: bytes)
            : try JSONDecoder().decode(Metadata.self, from: bytes)
        return metadata.codeSections.filter { version.authoredCodeID == nil || $0.codeID == version.authoredCodeID }
            .map { CodeSectionCategory(id: $0.id, codeID: $0.codeID, name: $0.name) }
    }

    /// Source settings belong to the account owner, including from a second Reader.
    var codeSourceSettingsLibrary: CodeLibraryViewModel { sharedAccountLibrary ?? self }

    struct ActiveCodeSourceOption: Identifiable {
        let id: ActiveCodeSourceIdentity
        let editionLabel: String
        let categoryLabel: String
    }

    /// Settings reads catalog metadata only; it never prepares passage content.
    func activeCodeSourceOptions() async throws -> [ActiveCodeSourceOption] {
        let versions = availableVersions.filter { $0.contentKind == .authored }
        let cached = browseCategoryMetadata
        let work = Task.detached(priority: .userInitiated) {
            try versions.map { version in
                try Task.checkCancellation()
                return (version, try cached[version.fileName] ?? Self.searchCategoryMetadata(version: version))
            }
        }
        let metadata = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        try Task.checkCancellation()
        for (version, categories) in metadata {
            if browseCategoryMetadata.count >= 16, browseCategoryMetadata[version.fileName] == nil {
                browseCategoryMetadata.removeAll()
            }
            browseCategoryMetadata[version.fileName] = categories
        }
        return metadata.flatMap { version, categories in
            categories.compactMap { category in
                guard let identity = Self.activeSourceIdentity(version: version, category: category) else { return nil }
                return ActiveCodeSourceOption(id: identity,
                    editionLabel: NativeReaderEditionLabel.label(for: version.codeVersion),
                    categoryLabel: Self.displayName(forCodeSectionName: category.name))
            }
        }
    }

    private func invalidateActiveSourceWork() {
        activeCodeSourceRevision = UUID()
        allEditionSearchGeneration = UUID()
        searchTask?.cancel()
        activeSearchWorkTask?.cancel()
        searchTask = nil
        activeSearchWorkTask = nil
        isSearchInProgress = false
        searchResults = []
        allEditionSearchSections = []
        allEditionSearchError = nil
        allEditionSearchWarnings = []
        startupWarmupTask?.cancel()
        startupWarmupTask = nil
        cancelSpeculativeChapterWork()
    }

    /// A corrupt preference stays unavailable until repaired; absence alone means all enabled.
    func reloadActiveCodeSourcePreferences(forceInvalidation: Bool = false) {
        let previous = activeCodeSources
        if !ownsAccountSync {
            activeCodeSources = sharedAccountLibrary?.activeCodeSources
            activeCodeSourcesError = sharedAccountLibrary?.activeCodeSourcesError
        } else {
            do {
                activeCodeSources = try ActiveCodeSourcePreferences(defaults: preferencesDefaults)
                    .load(accountID: signedInAccount?.appUserID)
                activeCodeSourcesError = nil
            } catch {
                activeCodeSources = nil
                activeCodeSourcesError = "Code source preferences could not be read. Retry after repairing the saved preferences."
            }
        }
        if forceInvalidation || previous != activeCodeSources || activeCodeSources == nil { invalidateActiveSourceWork() }
    }

    /// Owner-only persistence; independent result Readers inherit the owner's preferences.
    @discardableResult
    func updateActiveCodeSource(_ source: ActiveCodeSourceIdentity, enabled: Bool) -> Bool {
        guard ownsAccountSync else { return false }
        do {
            let updated = try ActiveCodeSourcePreferences(defaults: preferencesDefaults)
                .update(accountID: signedInAccount?.appUserID) { preference in
                    if enabled { preference.enable(source) } else { preference.disable(source) }
                }
            let changed = activeCodeSources != updated
            activeCodeSources = updated
            activeCodeSourcesError = nil
            if changed { invalidateActiveSourceWork() }
            return true
        } catch {
            activeCodeSources = nil
            activeCodeSourcesError = "Code source preferences could not be updated. Existing preferences were preserved."
            invalidateActiveSourceWork()
            return false
        }
    }

    func reload() {
        reload(availableVersions: nil)
    }

    private func reload(availableVersions installedVersions: [BundledCodeVersion]?,
                        preferredVersionFileName: String? = nil, preferredCodeSectionID: Int64? = nil) {
        versionLoadTask?.cancel()
        contentLoadTask?.cancel()
        loadingContentVersionFileName = nil
        statusMessage = "Loading code library..."
        isInitialContentLoaded = false
        initialLoadProgress = 0

        versionLoadTask = Task {
            let availableVersions: [BundledCodeVersion]
            if let installedVersions, !installedVersions.isEmpty {
                availableVersions = installedVersions
            } else {
                availableVersions = await Task.detached(priority: .userInitiated) {
                    BundleDatabaseLocator().availableCodeVersions()
                }.value
            }

            guard !Task.isCancelled else { return }

            self.availableVersions = availableVersions
            self.availableJurisdictions = self.buildJurisdictions(from: availableVersions)
            let continuityContext = self.continuityStore.load()
            let storedSelection = continuityContext.selectedVersionFileName.isEmpty ? nil : continuityContext.selectedVersionFileName
            let storedJurisdiction = continuityContext.selectedJurisdictionKey.isEmpty ? nil : continuityContext.selectedJurisdictionKey
            let authoredSelection = availableVersions.first(where: {
                $0.contentKind == .authored &&
                    UserContentSyncCodeVersion.server($0.codeVersion) ==
                    UserContentSyncCodeVersion.canonicalNYC2022
            })?.fileName ?? availableVersions.first(where: { $0.contentKind == .authored })?.fileName
            let preferredVersion = availableVersions.first { $0.fileName == preferredVersionFileName }
            let defaultJurisdictionKey = preferredVersion.map { self.jurisdictionKey(for: $0) } ?? storedJurisdiction
                .flatMap { stored in
                    self.availableJurisdictions.first(where: { $0.id == stored })?.id
                }
                ?? self.availableJurisdictions.first?.id
                ?? ""
            self.selectedJurisdictionKey = defaultJurisdictionKey

            let candidateVersions = self.filteredVersions.isEmpty ? availableVersions : self.filteredVersions
            let authoredResolvedSelection: String?
            if let authoredSelection {
                authoredResolvedSelection = candidateVersions.first(where: { $0.fileName == authoredSelection })?.fileName
            } else {
                authoredResolvedSelection = nil
            }

            let storedResolvedSelection: String?
            if let storedSelection {
                storedResolvedSelection = candidateVersions.first(where: { $0.fileName == storedSelection })?.fileName
            } else {
                storedResolvedSelection = nil
            }

            let resolvedSelection = preferredVersion?.fileName ?? storedResolvedSelection
                ?? authoredResolvedSelection
                ?? candidateVersions.first?.fileName
                ?? availableVersions.first?.fileName
                ?? ""

            self.selectedVersionFileName = resolvedSelection
            self.persistContinuityContext()
            self.openSelectedContent(codeSectionID: preferredCodeSectionID)
        }
    }

    func updateSelectedJurisdiction(key: String) {
        selectedJurisdictionKey = key
        let candidateVersions = filteredVersions
        if candidateVersions.contains(where: { $0.fileName == selectedVersionFileName }) == false {
            selectedVersionFileName = candidateVersions.first?.fileName ?? ""
        }
        persistContinuityContext()
        openSelectedContent()
    }

    @discardableResult
    func selectReaderPickerVersion(fileName: String) -> Bool {
        updateSelectedVersion(fileName: fileName)
        return selectedVersionFileName == fileName
    }

    func updateSelectedVersion(fileName: String) {
        guard loadingContentVersionFileName != fileName else { return }
        if fileName == selectedVersionFileName, isInitialContentLoaded,
           authoredCodeStore != nil || codeDatabase != nil {
            contentLoadTask?.cancel()
            contentLoadTask = nil
            loadingContentVersionFileName = nil
            statusMessage = nil
            initialLoadProgress = 1
            return
        }
        openSelectedContent(versionFileName: fileName)
    }

    func prepareCodeVersionForEvidence(_ codeVersion: String) async -> Bool {
        let canonicalVersion = UserContentSyncCodeVersion.server(codeVersion)
        guard let version = availableVersions.first(where: {
            UserContentSyncCodeVersion.server($0.codeVersion) == canonicalVersion
        }) else {
            statusMessage = "The code book for this saved evidence is not installed."
            return false
        }

        if selectedVersionFileName != version.fileName || !isInitialContentLoaded {
            updateSelectedVersion(fileName: version.fileName)
        }
        await contentLoadTask?.value
        return UserContentSyncCodeVersion.server(selectedVersion?.codeVersion ?? "") == canonicalVersion &&
            isInitialContentLoaded
    }

    // MARK: - Idle preload of last-opened chapter

    func noteChapterOpened(chapter: CodeChapter) {
        persistContinuityContext(lastOpenedChapterID: chapter.id)
        // The chapter is already being opened, so a pending idle preload is stale.
        lastChapterPreloadTask?.cancel()
    }

    func noteSectionOpened(_ detail: ReaderSectionDetail) {
        recordRecentlyViewed(
            RecentlyViewedEntry(
                sectionID: detail.id,
                sectionNumber: detail.sectionNumber,
                title: detail.displayTitle,
                chapterTitle: detail.chapterTitle,
                codeSectionID: detail.codeSectionID,
                codeSectionName: codeSectionName(id: detail.codeSectionID),
                previewText: sectionPreviewSnippet(from: detail.officialText),
                viewedAt: Date()
            )
        )
    }

    func noteSectionOpened(anchor: PublishedHTMLAnchor, chapter: CodeChapter) {
        guard let summary = sectionSummary(sectionNumber: anchor.sectionNumber, codeSectionID: chapter.codeSectionID) else { return }
        let owner = sharedAccountLibrary ?? self
        guard owner.signedInAccount?.appUserID == signedInAccount?.appUserID else { return }
        let cachedDetail = cachedSectionDetail(for: summary.id)
        var visit = RecentlyViewedEntry(
            sectionID: summary.id,
            sectionNumber: summary.sectionNumber,
            title: summary.displayTitle,
            chapterTitle: chapter.title,
            codeSectionID: chapter.codeSectionID,
            codeSectionName: codeSectionName(id: chapter.codeSectionID),
            viewedAt: Date()
        )
        visit.sourceVersion = selectedVersion?.codeVersion
        visit.previewText = cachedDetail.map { sectionPreviewSnippet(from: $0.officialText) }
            ?? owner.workspaceRecentlyViewedSections.first { $0.historyIdentity == visit.historyIdentity }?.previewText
            ?? ""
        recordRecentlyViewed(visit)
        guard cachedDetail == nil else { return }
        prepareReaderHistoryPreview(for: visit, owner: owner)
    }

    private func prepareReaderHistoryPreview(for visit: RecentlyViewedEntry, owner: CodeLibraryViewModel) {
        // Keep the source and destination from the visit. A different edition or
        // workspace can become active while its text is loading.
        let authoredStore = authoredCodeStore
        let sqliteLoader = sqliteChapterLoader
        let readerSession = privateSessionID
        let ownerSession = owner.privateSessionID
        let projectID = owner.searchWorkspaceProjectID
        let contentRevision = searchContentRevision
        Task.detached(priority: .utility) { [weak self, weak owner] in
            let detail: ReaderSectionDetail?
            let text: String?
            if let authoredStore {
                detail = nil
                text = authoredStore.historyPassageText(sectionID: visit.sectionID)
            } else if let sqliteLoader {
                detail = try? await sqliteLoader.sectionDetail(sectionID: visit.sectionID)
                text = detail?.officialText
            } else {
                return
            }
            guard let text else { return }
            let preview = Self.makeSectionPreviewSnippet(from: text)
            await MainActor.run { [weak self, weak owner] in
                guard let self, let owner, self.privateSessionID == readerSession,
                      owner.privateSessionID == ownerSession, (self.sharedAccountLibrary ?? self) === owner else { return }
                if let detail, self.searchContentRevision == contentRevision {
                    self.storeSectionDetailInCache(detail, sectionID: visit.sectionID)
                }
                owner.fillRecentlyViewedPreview(preview, for: visit, projectID: projectID)
                if owner !== self, projectID == nil {
                    self.fillRecentlyViewedPreview(preview, for: visit, projectID: nil)
                }
            }
        }
    }

    private func fillRecentlyViewedPreview(_ preview: String, for visit: RecentlyViewedEntry, projectID: String?) {
        guard preview != visit.previewText else { return }
        // Match the original visit so a late result cannot move, replace, or revive a row.
        if let projectID {
            guard let index = projectSearchActivity[projectID]?.recentlyViewed.firstIndex(of: visit) else { return }
            projectSearchActivity[projectID]?.recentlyViewed[index].previewText = preview
            persistProjectSearchActivity()
        } else {
            guard let index = recentlyViewedSections.firstIndex(of: visit) else { return }
            recentlyViewedSections[index].previewText = preview
            persistRecentlyViewedSections()
        }
    }

    func noteProjectOpened(_ folderID: Int64) {
        let owner = sharedAccountLibrary ?? self
        if owner !== self { owner.noteProjectOpened(folderID); activeProjectID = owner.activeProjectID; return }
        guard hasProjectAccess,
              let project = folders.first(where: { $0.id == folderID && $0.folderType == .project && $0.deletedAt == nil })
        else { return }
        if openProjectID != nil, openProjectID != folderID {
            openProjectWorkspace(folderID)
            return
        }
        activateProject(project)
    }

    func openProjectWorkspace(_ folderID: Int64) {
        let owner = sharedAccountLibrary ?? self
        if owner !== self { owner.openProjectWorkspace(folderID); return }
        guard hasProjectAccess,
              let project = folders.first(where: { $0.id == folderID && $0.folderType == .project && $0.deletedAt == nil })
        else { return }
        if openProjectID != folderID {
            projectWorkspaceSessionID = UUID()
            notebookCardOpening = nil
            searchAllEditions(query: "")
            if activeResearchConversationID != nil { activeResearchConversationID = nil }
            if !pendingResearchSelections.isEmpty { pendingResearchSelections = [] }
            pendingResearchPrompt = nil
        }
        openProjectID = folderID
        activateProject(project, deferSyncQueue: true)
        researchHistoryProjectFilter = backendProjectID(for: folderID) ?? "unassigned"
        researchHistoryIsPresented = true
        if selectedTab != .bookmarks { selectedTab = .bookmarks }
    }

    private func activateProject(_ project: CodeFolder, deferSyncQueue: Bool = false) {
        let saveDestination = NativeReaderSaveDestination.project(project.clientID)
        if readerSaveDestinationChoice != saveDestination {
            readerSaveDestinationChoice = saveDestination
            saveDestination.store(accountID: signedInAccount?.appUserID, defaults: preferencesDefaults)
        }
        guard activeProjectID != project.id else { return }
        activeProjectID = project.id
        persistContinuityContext(deferSyncQueue: deferSyncQueue)
    }

    func closeProjectWorkspace() {
        let owner = sharedAccountLibrary ?? self
        if owner !== self { owner.closeProjectWorkspace(); return }
        projectWorkspaceSessionID = UUID()
        if openProjectID != nil { searchAllEditions(query: "") }
        openProjectID = nil
        notebookCardOpening = nil
        activeResearchConversationID = nil
        pendingResearchSelections = []
        pendingResearchPrompt = nil
        researchHistoryProjectFilter = "all"
        researchHistoryIsPresented = true
        selectedTab = .bookmarks
        clearActiveProject()
    }

    func clearActiveProject(ifMatches folderID: Int64? = nil) {
        let owner = sharedAccountLibrary ?? self
        if owner !== self { owner.clearActiveProject(ifMatches: folderID); activeProjectID = owner.activeProjectID; return }
        if let folderID, activeProjectID != folderID {
            return
        }
        guard activeProjectID != nil else { return }
        readerSaveDestinationChoice = .unassigned
        readerSaveDestinationChoice.store(accountID: signedInAccount?.appUserID, defaults: preferencesDefaults)
        activeProjectID = nil
        persistContinuityContext()
    }

    func sectionPreviewSnippet(from officialText: String) -> String {
        Self.makeSectionPreviewSnippet(from: officialText)
    }

    private nonisolated static func makeSectionPreviewSnippet(from officialText: String) -> String {
        let normalized = officialText
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return "" }

        let limit = 120
        if normalized.count <= limit {
            return normalized
        }
        let end = normalized.index(normalized.startIndex, offsetBy: limit)
        return String(normalized[..<end]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    func recordRecentlyViewed(_ incoming: RecentlyViewedEntry) {
        var entry = incoming
        if entry.sourceVersion == nil { entry.sourceVersion = selectedVersion?.codeVersion }
        if let owner = sharedAccountLibrary, owner !== self {
            guard signedInAccount?.appUserID == owner.signedInAccount?.appUserID else { return }
            owner.recordRecentlyViewed(entry)
            if owner.searchWorkspaceProjectID != nil { return }
        }
        if updateProjectSearchActivity({ activity in
            activity.recentlyViewed.removeAll { $0.historyIdentity == entry.historyIdentity }
            activity.recentlyViewed.insert(entry, at: 0)
            activity.recentlyViewed = Array(activity.recentlyViewed.prefix(50))
        }) { return }
        var updated = recentlyViewedSections.filter { $0.historyIdentity != entry.historyIdentity }
        updated.insert(entry, at: 0)
        recentlyViewedSections = Array(updated.prefix(50))
        persistRecentlyViewedSections()
    }

    private func persistRecentlyViewedSections() {
        persistContinuityContext()
    }

    private func persistContinuityContext(lastOpenedChapterID: Int64? = nil, deferSyncQueue: Bool = false) {
        continuityStore.update { context in
            context.selectedJurisdictionKey = selectedJurisdictionKey
            context.selectedVersionFileName = selectedVersionFileName
            context.selectedCodeSectionID = selectedCodeSectionID
            if let lastOpenedChapterID {
                context.lastOpenedChapterID = lastOpenedChapterID
            }
            context.activeProjectID = activeProjectID
            // Kept in the continuity payload for compatibility with older app
            // versions. Current clients always expose both reader contexts.
            context.comparisonModeEnabled = true
            context.recentlyViewedSections = recentlyViewedSections
        }
        if deferSyncQueue {
            // Queue maintenance scans pending work. Leave that off the project
            // presentation path while saving the selection locally above.
            deferredContinuitySyncTask?.cancel()
            let session = privateSessionID
            deferredContinuitySyncTask = Task(priority: .utility) { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self, self.privateSessionID == session else { return }
                self.queueContinuityContextForSync()
            }
        } else {
            queueContinuityContextForSync()
        }
    }

    private func queueContinuityContextForSync(scheduleAutomaticSync: Bool = true) {
        deferredContinuitySyncTask?.cancel()
        deferredContinuitySyncTask = nil
        let context = continuityStore.load()
        do {
            try userContentRepository?.queueContinuityContext(
                codeVersion: context.selectedVersionFileName,
                values: continuitySyncValues(from: context)
            )
            if scheduleAutomaticSync { scheduleUserContentAutoSync() }
        } catch {
            #if DEBUG
            print("permitext diagnostics: continuity sync queue failed: \(error.localizedDescription)")
            #endif
        }
    }

    private func continuitySyncValues(from context: ContinuityContext) -> [String: String] {
        var values: [String: String] = [
            "selectedJurisdictionKey": context.selectedJurisdictionKey,
            "selectedVersionFileName": context.selectedVersionFileName,
            "comparisonModeEnabled": context.comparisonModeEnabled ? "true" : "false"
        ]
        if let selectedCodeSectionID = context.selectedCodeSectionID {
            values["selectedCodeSectionID"] = String(selectedCodeSectionID)
        }
        if let lastOpenedChapterID = context.lastOpenedChapterID {
            values["lastOpenedChapterID"] = String(lastOpenedChapterID)
        }
        if let activeProjectID = context.activeProjectID {
            values["activeProjectID"] = String(activeProjectID)
        }
        if let data = try? JSONEncoder().encode(context.recentlyViewedSections),
           let json = String(data: data, encoding: .utf8) {
            values["recentlyViewedSectionsJSON"] = json
        }
        if let data = try? JSONEncoder().encode(recentSearches),
           let json = String(data: data, encoding: .utf8) {
            values["recentSearchesJSON"] = json
        }
        return values
    }

    private func refreshContinuityStateFromStore() {
        let context = continuityStore.load()
        recentlyViewedSections = context.recentlyViewedSections
        recentSearches = Self.loadRecentSearches(defaults: preferencesDefaults)
    }

    #if DEBUG
    private func runStartupDiagnostics() {
        var messages = continuityStore.debugValidationMessages()
        let validDeepLink = URL(string: "https://permitext-sync.vercel.app/open/section/8881")
            .flatMap(Self.deepLinkedSectionID(from:))
        let invalidDeepLink = URL(string: "https://example.com/open/section/8881")
            .flatMap(Self.deepLinkedSectionID(from:))
        if validDeepLink != 8881 || invalidDeepLink != nil {
            messages.append("Shared section link parsing failed")
        }
        let citation = Self.officialSectionCitation(
            codeName: "Building Code",
            sectionNumber: "101.2",
            title: "Scope."
        )
        if citation != "New York City Building Code § 101.2 (2022) — Scope." {
            messages.append("Official section citation formatting failed")
        }
        let diagnosticUserID = "apple:sync-diagnostic"
        let legacyProjectID = "\(diagnosticUserID):project:2022 CONSTRUCTION CODES:2"
        let repeatedProjectID = "\(diagnosticUserID):project:2022 CONSTRUCTION CODES:\(diagnosticUserID):project:2022 CONSTRUCTION CODES:\(legacyProjectID)"
        if UserContentSyncCodeVersion.server("2022 CONSTRUCTION CODES") != UserContentSyncCodeVersion.canonicalNYC2022 ||
            UserContentSyncCodeVersion.local(UserContentSyncCodeVersion.canonicalNYC2022) != "2022 CONSTRUCTION CODES" {
            messages.append("Cross-device code-version normalization failed")
        }
        if UserContentSyncCodeVersion.server("NYC Zoning Resolution") != UserContentSyncCodeVersion.canonicalNYCZoning ||
            UserContentSyncCodeVersion.local(UserContentSyncCodeVersion.canonicalNYCZoning) !=
                UserContentSyncCodeVersion.localNYCZoning {
            messages.append("Cross-device Zoning Resolution normalization failed")
        }
        if UserContentProjectIdentity.stable(repeatedProjectID, userID: diagnosticUserID) != legacyProjectID {
            messages.append("Cross-device project identity normalization failed")
        }
        if let userDataStore = userContentRepository as? UserDataStore {
            do {
                messages.append(contentsOf: try userDataStore.debugSchemaValidationMessages())
                messages.append(contentsOf: try userDataStore.debugSyncQueueLifecycleValidationMessages())
            } catch {
                messages.append("UserDataStore schema validation failed: \(error.localizedDescription)")
            }
        }
        do {
            let report = try syncEngine.previewPendingWork(limit: 25)
            if report.pendingCount > 0 {
                messages.append("Sync queue pending items: \(report.pendingCount) via \(report.backendName)")
            }
        } catch {
            messages.append("Sync queue preview failed: \(error.localizedDescription)")
        }

        if messages.isEmpty {
            print("permitext diagnostics: startup validation passed")
        } else {
            print("permitext diagnostics: " + messages.joined(separator: " | "))
        }
    }
    #endif

    private static func loadRecentlyViewedSections() -> [RecentlyViewedEntry] {
        ContinuityStore.shared.load().recentlyViewedSections
    }

    private func preloadLastOpenedChapterIfNeeded() {
        let storedID = continuityStore.load().lastOpenedChapterID
        guard let chapterID = storedID else { return }
        guard let chapter = chapters.first(where: { $0.id == chapterID }), isChapterEnabledForBrowsing(chapter) else { return }

        lastChapterPreloadTask?.cancel()
        lastChapterPreloadTask = Task { [weak self] in
            // Small delay so this does not compete with the first interaction.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.warmChapterReaderEntry(chapter: chapter, sectionLimit: 8)
        }
    }

    func prewarmCodeSectionForBrowsing(id codeSectionID: Int64?) {
        guard isInitialContentLoaded, !isSearchInProgress else { return }
        // Each Reader owns its category independently of the library's default.
        let targetChapters = startupPriorityChapters(from: browseChapters(for: codeSectionID))
        let targetIDs = Set(targetChapters.map(\.id))
        // Startup may already be preparing this exact shortlist. Preserve its
        // consumers rather than cancelling and decoding the same chapter again.
        // Explicit interaction and memory pressure clear these IDs, so returning
        // to cards after either event still seeds a fresh bounded warmup.
        if !targetIDs.isEmpty, speculativeChapterIDs == targetIDs { return }
        // Retire the previous shortlist even when the new category is empty.
        suspendReaderWarmups()
        speculativeChapterIDs = targetIDs
        guard !targetChapters.isEmpty else { return }

        codeSectionWarmupTask = Task { [weak self] in
            guard let self else { return }
            for chapter in targetChapters.prefix(4) {
                if Task.isCancelled { return }
                await self.warmChapterReaderEntry(chapter: chapter, sectionLimit: 6)
                await Task.yield()
            }
        }
    }

    func prewarmChapterForBrowsing(_ chapter: CodeChapter) {
        guard speculativeChapterIDs.contains(chapter.id),
              !warmedChapterIDs.contains(chapter.id),
              chapterWarmupTasks[chapter.id] == nil,
              isChapterEnabledForBrowsing(chapter)
        else {
            return
        }

        chapterWarmupTasks[chapter.id] = Task { [weak self] in
            guard let self else { return }
            await self.warmChapterReaderEntry(chapter: chapter, sectionLimit: 6)
            guard !Task.isCancelled else { return }
            self.warmedChapterIDs.insert(chapter.id)
            self.chapterWarmupTasks[chapter.id] = nil
        }
    }

    /// Explicit navigation waits for validated native preparation; idle browsing
    /// warmups alone cannot guarantee the chapter is ready when a tile is tapped.
    func prepareChapterForOpening(_ chapter: CodeChapter) async throws -> NativeReaderPreparedOpening? {
        try Task.checkCancellation()
        // Acquire demand ownership before retiring warmups: preserve selected
        // work while removing unrelated preparation from the foreground wait.
        // Also retire warmups on fallback or cancellation before acquisition.
        defer { cancelSpeculativeChapterWork() }
        if chapter.id == 32000013 { return nil }
        if let target = authoredHTMLWarmupTarget(for: chapter),
           let route = await NativeReaderDocumentStore.shared.rolloutRoute(for: target.chapterURL),
           let prepared = try? await NativeReaderDocumentStore.shared.loadPreparedDocument(
               for: route,
               onAcquired: { @MainActor [weak self] in self?.cancelSpeculativeChapterWork() }
           ) {
            try Task.checkCancellation()
            return NativeReaderPreparedOpening(route: route, prepared: prepared)
        }
        try Task.checkCancellation()
        // Native chapters never need a WebKit process. Start it only for an
        // actual HTML opening, while that fallback's content is being prepared.
        if authoredHTMLWarmupTarget(for: chapter) != nil {
            ChapterHTMLWebProcessWarmup.startIfNeeded()
        }
        await warmChapterReaderEntry(chapter: chapter, sectionLimit: 10)
        try Task.checkCancellation()
        return nil
    }

    private func cancelSpeculativeChapterWork() {
        suspendReaderWarmups()
    }

    func prewarmChapterForOpening(_ chapter: CodeChapter) {
        // A previous warmup does not imply the bounded document/HTML caches
        // still contain this chapter. An explicit open must revisit them;
        // each cache already returns its existing prepared value on a hit.
        chapterWarmupTasks[chapter.id]?.cancel()
        chapterWarmupTasks[chapter.id] = Task { [weak self] in
            guard let self else { return }
            await self.warmChapterReaderEntry(chapter: chapter, sectionLimit: 10)
            guard !Task.isCancelled else { return }
            self.warmedChapterIDs.insert(chapter.id)
            self.chapterWarmupTasks[chapter.id] = nil
        }
    }

    func updateSelectedCodeSection(id: Int64?) {
        guard selectedCodeSectionID != id else { return }
        selectedCodeSectionID = id
        persistContinuityContext()
        guard let authoredCodeStore else { return }
        chapters = authoredCodeStore.chapters(codeSectionID: id)
        resetSearchForContentReplacement()
        prewarmCodeSectionForBrowsing(id: id)
    }

    func requestBrowserTabSwitch(to context: BrowserContextID) {
        browserTabSwitchRequest = context
    }

    func syncSelectedCodeSection(from context: BrowserContextID) {
        let codeSectionID: Int64?
        if let stored = BrowserContextID.storedCodeSectionID(for: context),
           codeSections.contains(where: { $0.id == stored }) {
            codeSectionID = stored
        } else if context == .primary {
            codeSectionID = selectedCodeSectionID
        } else {
            // First time the secondary reader appears, default it to a
            // different code section than primary,
            // so the two browsers immediately show distinct content. Falls
            // back to the primary selection if only one section exists.
            codeSectionID = defaultSecondaryCodeSectionID()
            BrowserContextID.persistCodeSectionID(codeSectionID, for: .secondary)
        }
        updateSelectedCodeSection(id: codeSectionID)
    }

    /// Picks a code section for the secondary browser that's different from
    /// the primary when possible. Honors the canonical sort order so the
    /// "next" section is predictable (e.g. primary on Building → secondary
    /// on Fuel Gas).
    private func defaultSecondaryCodeSectionID() -> Int64? {
        let ordered = Self.sortedCodeSections(codeSections)
        guard !ordered.isEmpty else { return nil }
        guard let primaryID = selectedCodeSectionID,
              let primaryIndex = ordered.firstIndex(where: { $0.id == primaryID })
        else {
            return ordered.first?.id
        }
        let nextIndex = (primaryIndex + 1) % ordered.count
        return ordered[nextIndex].id
    }

    func codeSectionName(id: Int64?) -> String {
        guard let id,
              let codeSection = codeSections.first(where: { $0.id == id })
        else {
            return "All Sections"
        }
        return Self.displayName(forCodeSectionName: codeSection.name)
    }

    static func displayName(forCodeSectionName name: String) -> String {
        displayName(forLibraryName: name)
    }

    /// Canonical display order for code sections everywhere they appear in a
    /// list. Names not in this table fall back to alphabetical order at the
    /// end. Matching is case-insensitive and tolerates "Code"/"Codes" suffixes
    /// or jurisdiction prefixes (e.g. "NYC Building Code").
    nonisolated private static let codeSectionOrderKeywords: [String] = [
        "general administrative",
        "building",
        "fuel gas",
        "mechanical",
        "plumbing",
        "energy",
        "electrical",
        "fire",
        "housing maintenance",
        "administrative code title",
        "local laws"
    ]

    nonisolated static func codeSectionOrderRank(forName name: String) -> Int {
        let lowered = name.lowercased()
        for (index, keyword) in codeSectionOrderKeywords.enumerated() {
            if lowered.contains(keyword) { return index }
        }
        return Int.max
    }

    nonisolated static func sortedCodeSections(_ sections: [CodeSectionCategory]) -> [CodeSectionCategory] {
        sections.sorted { lhs, rhs in
            let lhsRank = codeSectionOrderRank(forName: lhs.name)
            let rhsRank = codeSectionOrderRank(forName: rhs.name)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    static func displayName(forLibraryName name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return name }
        if trimmed == trimmed.uppercased() {
            return trimmed.localizedCapitalized
        }
        return trimmed
    }

    func accentColor(for codeSectionID: Int64? = nil) -> PlatformColor {
        let resolvedSectionID = codeSectionID ?? selectedCodeSectionID
        let codeSectionName = codeSections
            .first(where: { $0.id == resolvedSectionID })?
            .name
        return CodeSectionThemeProfile(codeSectionName: codeSectionName).accentColor
    }

    func accentHex(for codeSectionID: Int64? = nil, colorScheme: ColorScheme) -> String {
        let resolvedSectionID = codeSectionID ?? selectedCodeSectionID
        let codeSectionName = codeSections
            .first(where: { $0.id == resolvedSectionID })?
            .name
        return CodeSectionThemeProfile(codeSectionName: codeSectionName).accentHex(for: colorScheme)
    }

    func authoredHTMLStore(for chapter: CodeChapter) -> PublishedHTMLContentStore {
        PublishedHTMLContentStore(
            relativeRootPath: selectedVersion?.authoredHTMLBundlePath,
            codeSectionSlug: authoredCodeSectionSlug(for: chapter),
            chapterID: chapter.id
        )
    }

    func sections(for chapter: CodeChapter) -> [CodeSectionSummary] {
        if let authoredCodeStore {
            return authoredCodeStore.sections(chapterID: chapter.id)
        }
        if let cached = sectionsCache[chapter.id] {
            return cached
        }
        do {
            let loadedSections = try codeDatabase?.sections(chapterID: chapter.id) ?? []
            sectionsCache[chapter.id] = loadedSections
            return loadedSections
        } catch {
            statusMessage = error.localizedDescription
            return []
        }
    }

    func sectionGroups(for chapter: CodeChapter) -> [CodeSectionGroup] {
        if let authoredCodeStore {
            let groups = authoredCodeStore.sectionGroups(chapterID: chapter.id)
            if !groups.isEmpty {
                return groups
            }
            if let htmlGroups = htmlSectionGroups(for: chapter) {
                sectionGroupsCache[chapter.id] = htmlGroups
                sectionsCache[chapter.id] = htmlGroups.flatMap(\.sections)
                return htmlGroups
            }
            return []
        }
        if let cached = sectionGroupsCache[chapter.id] {
            return cached
        }
        do {
            let loadedGroups = try codeDatabase?.sectionGroups(chapterID: chapter.id) ?? []
            sectionGroupsCache[chapter.id] = loadedGroups
            return loadedGroups
        } catch {
            statusMessage = error.localizedDescription
            return []
        }
    }

    func sectionCount(for chapter: CodeChapter) -> Int {
        sections(for: chapter).count
    }

    func firstSectionAsync(for chapter: CodeChapter) async -> CodeSectionSummary? {
        if let cached = firstSection(for: chapter) {
            return cached
        }

        if let authoredCodeStore {
            let authoredSections = authoredCodeStore.sections(chapterID: chapter.id)
            if let firstAuthoredSection = authoredSections.first {
                return firstAuthoredSection
            }
            if let htmlSection = firstHTMLSection(for: chapter) {
                sectionsCache[chapter.id] = [htmlSection]
                return htmlSection
            }
            return nil
        }

        if let cached = sectionsCache[chapter.id] {
            return cached.first
        }

        if let cachedGroups = sectionGroupsCache[chapter.id] {
            return cachedGroups.first?.sections.first
        }

        guard let sqliteChapterLoader else {
            return sections(for: chapter).first
        }

        do {
            let groups = try await sqliteChapterLoader.sectionGroups(chapterID: chapter.id)
            sectionGroupsCache[chapter.id] = groups
            sectionsCache[chapter.id] = groups.flatMap(\.sections)
            return groups.first?.sections.first
        } catch {
            statusMessage = error.localizedDescription
            return nil
        }
    }

    func firstSection(for chapter: CodeChapter) -> CodeSectionSummary? {
        if let cached = sectionsCache[chapter.id] {
            return cached.first
        }

        if let cachedGroups = sectionGroupsCache[chapter.id] {
            return cachedGroups.first?.sections.first
        }

        if let authoredCodeStore {
            let groups = authoredCodeStore.sectionGroups(chapterID: chapter.id)
            sectionGroupsCache[chapter.id] = groups
            sectionsCache[chapter.id] = groups.flatMap(\.sections)
            if let firstSection = sectionsCache[chapter.id]?.first {
                return firstSection
            }
            if let htmlSection = firstHTMLSection(for: chapter) {
                sectionsCache[chapter.id] = [htmlSection]
                return htmlSection
            }
        }

        return nil
    }

    private func htmlSectionGroups(for chapter: CodeChapter) -> [CodeSectionGroup]? {
        guard selectedVersion?.contentKind == .authored,
              let relativeRootPath = selectedVersion?.authoredHTMLBundlePath
        else {
            return nil
        }

        let htmlStore = PublishedHTMLContentStore(
            relativeRootPath: relativeRootPath,
            codeSectionSlug: authoredCodeSectionSlug(for: chapter),
            chapterID: chapter.id
        )
        let anchors = htmlStore.anchors(chapterNumber: chapter.chapterNumber)
        guard !anchors.isEmpty else { return nil }

        let sectionAnchors = anchors.filter { $0.level >= 2 }
        guard !sectionAnchors.isEmpty else { return nil }

        let levelTwoAnchors = sectionAnchors.filter { $0.level == 2 }
        if levelTwoAnchors.isEmpty {
            return [
                CodeSectionGroup(
                    id: "html-\(chapter.chapterNumber)",
                    headerLine: chapter.displayLabel,
                    headingLine: chapter.title,
                    sections: sectionAnchors.map { anchor in
                        CodeSectionSummary(
                            id: Self.syntheticSectionID(for: chapter.chapterNumber, sectionNumber: anchor.sectionNumber),
                            chapterNumber: chapter.chapterNumber,
                            sectionNumber: anchor.sectionNumber,
                            title: anchor.title
                        )
                    }
                )
            ]
        }

        var groups: [CodeSectionGroup] = []
        for (index, groupAnchor) in levelTwoAnchors.enumerated() {
            let nextGroupAnchor = index < levelTwoAnchors.count - 1 ? levelTwoAnchors[index + 1] : nil
            let childAnchors = sectionAnchors.filter { anchor in
                guard anchor.level > groupAnchor.level else { return false }
                if anchor.sectionNumber.compare(groupAnchor.sectionNumber, options: [.numeric, .caseInsensitive]) != .orderedDescending {
                    return false
                }
                if let nextGroupAnchor {
                    return anchor.sectionNumber.compare(nextGroupAnchor.sectionNumber, options: [.numeric, .caseInsensitive]) == .orderedAscending
                }
                return true
            }

            groups.append(
                CodeSectionGroup(
                    id: "html-\(chapter.chapterNumber)-\(groupAnchor.sectionNumber)",
                    headerLine: groupAnchor.title,
                    headingLine: nil,
                    sections: childAnchors.map { anchor in
                        CodeSectionSummary(
                            id: Self.syntheticSectionID(for: chapter.chapterNumber, sectionNumber: anchor.sectionNumber),
                            chapterNumber: chapter.chapterNumber,
                            sectionNumber: anchor.sectionNumber,
                            title: anchor.title
                        )
                    }
                )
            )
        }

        return groups.filter { !$0.sections.isEmpty }
    }

    private func firstHTMLSection(for chapter: CodeChapter) -> CodeSectionSummary? {
        guard selectedVersion?.contentKind == .authored,
              let relativeRootPath = selectedVersion?.authoredHTMLBundlePath
        else {
            return nil
        }

        let htmlStore = PublishedHTMLContentStore(
            relativeRootPath: relativeRootPath,
            codeSectionSlug: authoredCodeSectionSlug(for: chapter),
            chapterID: chapter.id
        )
        guard let chapterURL = htmlStore.chapterURL(chapterNumber: chapter.chapterNumber),
              let firstAnchor = PublishedHTMLContentStore.anchors(in: chapterURL).first
        else {
            return nil
        }

        return CodeSectionSummary(
            id: Self.syntheticSectionID(for: chapter.chapterNumber, sectionNumber: firstAnchor.sectionNumber),
            chapterNumber: chapter.chapterNumber,
            sectionNumber: firstAnchor.sectionNumber,
            title: firstAnchor.title
        )
    }

    private func authoredCodeSectionSlug(for chapter: CodeChapter) -> String? {
        guard let codeSectionID = chapter.codeSectionID,
              let codeSection = codeSections.first(where: { $0.id == codeSectionID })
        else {
            return nil
        }
        return Self.slug(codeSection.name)
    }

    func loadSectionDetail(sectionID: Int64) -> ReaderSectionDetail? {
        if let cached = cachedSectionDetail(for: sectionID) {
            return cached
        }
        if let authoredCodeStore {
            let detail = authoredCodeStore.sectionDetail(sectionID: sectionID)
            if let detail {
                storeSectionDetailInCache(detail, sectionID: sectionID)
            }
            return detail
        }
        do {
            let detail = try codeDatabase?.sectionDetail(sectionID: sectionID)
            if let detail {
                storeSectionDetailInCache(detail, sectionID: sectionID)
            }
            return detail
        } catch {
            statusMessage = error.localizedDescription
            return nil
        }
    }

    func chapterBodyNSText(for detail: ReaderSectionDetail) -> NSAttributedString {
        let cacheKey = Self.formattedTextCacheKey(sectionID: detail.id, theme: readerTheme)
        if let cached = chapterBodyNSTextCache.object(forKey: cacheKey) {
            return cached
        }

        let attributed = formattedNSAttributedText(for: detail)
        let bodyRange = Self.chapterBodyRange(for: detail, in: attributed.string as NSString)
        let renderedText: NSAttributedString
        if bodyRange.length > 0 {
            renderedText = attributed.attributedSubstring(from: bodyRange)
        } else {
            renderedText = Self.fallbackChapterBodyText(for: detail, formattedText: attributed)
        }

        chapterBodyNSTextCache.setObject(renderedText, forKey: cacheKey, cost: Self.attributedTextMemoryCost(renderedText))
        return renderedText
    }

    func bodyNSText(for detail: ReaderSectionDetail) -> NSAttributedString {
        chapterBodyNSText(for: detail)
    }

    func renderPlainTextBlock(_ text: String) -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = readerTheme.lineSpacing
        paragraphStyle.paragraphSpacing = readerTheme.paragraphSpacing

        return NSAttributedString(
            string: text,
            attributes: [
                .font: readerTheme.bodyFont,
                .foregroundColor: UIColor.label,
                .paragraphStyle: paragraphStyle
            ]
        )
    }

    func renderHTMLTextBlock(_ html: String, fallbackText: String) -> NSAttributedString {
        let rendered = Self.inlineHTMLTextBlock(
            html: html,
            fallbackText: fallbackText,
            theme: readerTheme
        )
        return rendered.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? renderPlainTextBlock(fallbackText)
            : rendered
    }

    func chapterBodyNSTextAsync(for detail: ReaderSectionDetail) async -> NSAttributedString {
        let signpostID = OSSignpostID(log: AppSignpost.reader)
        os_signpost(.begin, log: AppSignpost.reader, name: "bodyText", signpostID: signpostID)
        defer { os_signpost(.end, log: AppSignpost.reader, name: "bodyText", signpostID: signpostID) }

        let cacheKey = Self.formattedTextCacheKey(sectionID: detail.id, theme: readerTheme)
        if let cached = chapterBodyNSTextCache.object(forKey: cacheKey) {
            return cached
        }

        let theme = readerTheme
        let renderedBody = await Task.detached(priority: .userInitiated) {
            Self.chapterBodyText(detail: detail, theme: theme)
        }.value
        let renderedText = NSAttributedString(renderedBody)
        chapterBodyNSTextCache.setObject(renderedText, forKey: cacheKey, cost: Self.attributedTextMemoryCost(renderedText))
        return renderedText
    }

    func updateReaderTheme(_ theme: ReaderTheme) {
        let theme = theme.normalized
        guard readerTheme != theme else { return }
        readerTheme = theme
        formattedNSTextCache.removeAllObjects()
        chapterBodyNSTextCache.removeAllObjects()
        readerThemeStore.save(theme)
    }

    /// Mirrors shared account/capability/theme state into a corpus-only Reader
    /// session without giving that session ownership of StoreKit or sync work.
    /// Transient Reader state remains independent.
    func synchronizeIndependentReaderSession(from sharedLibrary: CodeLibraryViewModel) {
        let sharedSavedScopeChanged = sharedAccountLibrary !== sharedLibrary ||
            sharedSavedSessionID != sharedLibrary.privateSessionID
        if sharedSavedScopeChanged {
            // Persistent Reader tabs are constructed independently, unlike
            // Search detail Readers. Bind their account owner on first sync.
            sharedAccountLibrary = sharedLibrary
            savedPresentationRefreshTask?.cancel()
            savedPresentationRefreshTask = nil
            cancelProjectPresentationRefresh()
            userContentRepository = sharedLibrary.userContentRepository
            syncEngine = UserContentSyncEngine(repository: userContentRepository,
                backend: userContentSyncBackend, continuityStore: continuityStore)
            sharedSavedSessionID = sharedLibrary.privateSessionID
        }
        signedInAccount = sharedLibrary.signedInAccount
        if activeCodeSources != sharedLibrary.activeCodeSources || activeCodeSourcesError != sharedLibrary.activeCodeSourcesError {
            activeCodeSources = sharedLibrary.activeCodeSources
            activeCodeSourcesError = sharedLibrary.activeCodeSourcesError
            invalidateActiveSourceWork()
        }
        if sharedSavedScopeChanged { refreshSearchReaderSavedControls() }
        currentPlan = sharedLibrary.currentPlan
        currentEntitlementSource = sharedLibrary.currentEntitlementSource
        currentCapabilityContract = sharedLibrary.currentCapabilityContract
        initialEntitlementPresentation = sharedLibrary.initialEntitlementPresentation
        accountAuthorizedStoreKitPlan = sharedLibrary.accountAuthorizedStoreKitPlan
        activeStoreKitResearch = sharedLibrary.activeStoreKitResearch
        isStoreKitResearchActive = sharedLibrary.isStoreKitResearchActive
        hasActiveBackendProEntitlement = sharedLibrary.hasActiveBackendProEntitlement
        activeProjectID = sharedLibrary.activeProjectID
        readerSaveDestinationChoice = sharedLibrary.readerSaveDestinationChoice
        updateReaderTheme(sharedLibrary.readerTheme)
    }

    func makeIndependentReader(context: BrowserContextID) -> CodeLibraryViewModel {
        let defaults = UserDefaults(suiteName: "com.permitext.reader.\(context.rawValue).continuity") ?? .standard
        return CodeLibraryViewModel(
            userContentRepository: userContentRepository,
            continuityStore: ContinuityStore(defaults: defaults),
            readerThemeStore: ReaderThemeStore(defaults: .standard),
            loadsInitialContent: false,
            loadsPersistedAccount: false,
            initialSignedInAccount: signedInAccount,
            ownsAccountSync: false
        )
    }

    func prepareIndependentReader(from owner: CodeLibraryViewModel, context: BrowserContextID) {
        synchronizeIndependentReaderSession(from: owner)
        let handoff = NativeReaderHandoff.shared.requests[context].flatMap {
            $0.permits(owner.captureCodeSourceNavigationContext()) ? $0 : nil
        }
        let handoffEdition = handoff?.route.sourceVersion.flatMap { source in
            owner.availableVersions.first {
                UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.server(source)
            }?.fileName
        }
        reload(availableVersions: owner.availableVersions,
               preferredVersionFileName: handoffEdition ?? BrowserContextID.storedVersionFileName(for: context),
               preferredCodeSectionID: handoff?.route.codeSectionID ?? BrowserContextID.storedCodeSectionID(for: context))
    }

    /// Reconciles a mutation written by another Reader session. The main app
    /// model owns the single account-sync pipeline; corpus-only sessions only
    /// refresh their local presentation.
    func reconcileExternalSavedWorkChange(scheduleAccountSync: Bool) {
        refreshBookmarks()
        if scheduleAccountSync {
            scheduleUserContentAutoSync()
        }
    }

    /// Keeps saved passages opened from all-edition Search visible in the
    /// shared Saved screen even when their code edition is not the active Reader.
    func reconcileExternalSavedWorkChange(
        from externalLibrary: CodeLibraryViewModel,
        scheduleAccountSync: Bool
    ) {
        guard externalLibrary !== self,
              externalLibrary.signedInAccount?.appUserID == signedInAccount?.appUserID else { return }
        if externalLibrary.sharedAccountLibrary === self {
            externalLibrary.synchronizeIndependentReaderSession(from: self)
        }
        // A first mutation may have updated only one optimistic row. Hydrate
        // the complete edition before replacing the owner's historical rows.
        if externalLibrary.hasDeferredSavedPresentation {
            externalLibrary.refreshBookmarks()
            guard !externalLibrary.hasDeferredSavedPresentation else {
                // The mutation is durable even if presentation hydration fails.
                // Keep its sync pipeline moving without replacing visible rows.
                if scheduleAccountSync { scheduleUserContentAutoSync() }
                return
            }
        }
        if let codeVersion = externalLibrary.selectedVersion?.codeVersion {
            let versionIdentity = UserContentSyncCodeVersion.server(codeVersion)
            externallyLoadedBookmarksByCodeVersion[versionIdentity] = externalLibrary.bookmarks.filter {
                UserContentSyncCodeVersion.server($0.codeVersion) == versionIdentity
            }
        }
        refreshBookmarks()
        if scheduleAccountSync {
            scheduleUserContentAutoSync()
        }
    }

    func resolveReferences(for detail: ReaderSectionDetail) -> [ResolvedCodeReference] {
        if let authoredCodeStore {
            return referenceResolver.resolveReferences(in: detail.officialText, codeSectionID: detail.codeSectionID, database: authoredCodeStore)
        }
        guard let codeDatabase else { return [] }
        return referenceResolver.resolveReferences(in: detail.officialText, codeSectionID: detail.codeSectionID, database: codeDatabase)
    }

    func resolveReferencesAsync(for detail: ReaderSectionDetail) async -> [ResolvedCodeReference] {
        if let authoredCodeStore {
            return await Task.detached(priority: .utility) {
                CodeReferenceResolver().resolveReferences(in: detail.officialText, codeSectionID: detail.codeSectionID, database: authoredCodeStore)
            }.value
        }
        guard let codeDatabase else { return [] }
        return await Task.detached(priority: .utility) {
            CodeReferenceResolver().resolveReferences(in: detail.officialText, codeSectionID: detail.codeSectionID, database: codeDatabase)
        }.value
    }

    func chapterBlockSummaries(for chapter: CodeChapter) async -> [ChapterReaderBlockSummary] {
        let groups: [CodeSectionGroup]
        if let authoredCodeStore {
            groups = authoredCodeStore.sectionGroups(chapterID: chapter.id)
        } else if let cached = sectionGroupsCache[chapter.id] {
            groups = cached
        } else if let sqliteChapterLoader {
            do {
                let loaded = try await sqliteChapterLoader.sectionGroups(chapterID: chapter.id)
                sectionGroupsCache[chapter.id] = loaded
                groups = loaded
            } catch {
                statusMessage = error.localizedDescription
                return []
            }
        } else {
            groups = []
        }

        let codeSectionName = codeSectionName(id: chapter.codeSectionID)

        return groups.flatMap { group in
            group.sections.enumerated().map { index, section in
                ChapterReaderBlockSummary(
                    id: section.id,
                    sectionNumber: section.sectionNumber,
                    title: section.title,
                    displayTitle: section.displayTitle,
                    kind: section.kind,
                    groupLabel: index == 0 ? group.displayLabel(codeSectionName: codeSectionName) : nil
                )
            }
        }
    }

    func chapterBlockDescriptors(for chapter: CodeChapter) async -> [ChapterBlockDescriptor] {
        let codeSectionName = codeSectionName(id: chapter.codeSectionID)

        if let authoredCodeStore {
            return authoredCodeStore.sectionGroups(chapterID: chapter.id).flatMap { group in
                group.sections.enumerated().map { index, section in
                    ChapterBlockDescriptor(
                        sectionID: section.id,
                        groupLabel: index == 0 ? group.displayLabel(codeSectionName: codeSectionName) : nil
                    )
                }
            }
        }

        if let cached = sectionGroupsCache[chapter.id] {
            return cached.flatMap { group in
                group.sections.enumerated().map { index, section in
                    ChapterBlockDescriptor(
                        sectionID: section.id,
                        groupLabel: index == 0 ? group.displayLabel(codeSectionName: codeSectionName) : nil
                    )
                }
            }
        }

        guard let sqliteChapterLoader else { return [] }

        do {
            let groups = try await sqliteChapterLoader.sectionGroups(chapterID: chapter.id)
            sectionGroupsCache[chapter.id] = groups
            return groups.flatMap { group in
                group.sections.enumerated().map { index, section in
                    ChapterBlockDescriptor(
                        sectionID: section.id,
                        groupLabel: index == 0 ? group.displayLabel(codeSectionName: codeSectionName) : nil
                    )
                }
            }
        } catch {
            statusMessage = error.localizedDescription
            return []
        }
    }

    func loadSectionDetailResultAsync(sectionID: Int64) async -> SectionDetailLoadResult {
        let requestedVersion = selectedVersionFileName
        guard !Task.isCancelled else { return .missing }
        if let cached = cachedSectionDetail(for: sectionID) {
            return .loaded(cached)
        }
        if let authoredCodeStore {
            // Move the synchronous JSON read off the MainActor so the
            // scroll/layout thread stays responsive while details warm.
            let detail = await Task.detached(priority: .userInitiated) {
                authoredCodeStore.sectionDetail(sectionID: sectionID)
            }.value
            guard !Task.isCancelled, selectedVersionFileName == requestedVersion,
                  self.authoredCodeStore === authoredCodeStore else { return .missing }
            if let detail {
                storeSectionDetailInCache(detail, sectionID: sectionID)
                return .loaded(detail)
            }
            return .missing
        }

        if let sqliteChapterLoader {
            do {
                let detail = try await sqliteChapterLoader.sectionDetail(sectionID: sectionID)
                guard !Task.isCancelled, selectedVersionFileName == requestedVersion,
                      self.sqliteChapterLoader === sqliteChapterLoader else { return .missing }
                if let detail {
                    storeSectionDetailInCache(detail, sectionID: sectionID)
                    return .loaded(detail)
                }
                return .missing
            } catch {
                guard !Task.isCancelled, selectedVersionFileName == requestedVersion,
                      self.sqliteChapterLoader === sqliteChapterLoader else { return .missing }
                statusMessage = error.localizedDescription
                return .failed(error.localizedDescription)
            }
        }

        guard let codeDatabase else { return .missing }
        do {
            let detail = try codeDatabase.sectionDetail(sectionID: sectionID)
            if let detail {
                storeSectionDetailInCache(detail, sectionID: sectionID)
                return .loaded(detail)
            }
            return .missing
        } catch {
            statusMessage = error.localizedDescription
            return .failed(error.localizedDescription)
        }
    }

    func loadSectionDetailAsync(sectionID: Int64) async -> ReaderSectionDetail? {
        switch await loadSectionDetailResultAsync(sectionID: sectionID) {
        case .loaded(let detail):
            return detail
        case .missing, .failed:
            return nil
        }
    }

    func sectionSummary(sectionNumber: String) -> CodeSectionSummary? {
        let normalized = sectionNumber
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".:;"))

        guard !normalized.isEmpty else { return nil }

        if let authoredCodeStore {
            return try? authoredCodeStore.sectionSummary(sectionNumber: normalized)
        }

        do {
            return try codeDatabase?.sectionSummary(sectionNumber: normalized)
        } catch {
            statusMessage = error.localizedDescription
            return nil
        }
    }

    func sectionSummary(sectionNumber: String, codeSectionID: Int64?) -> CodeSectionSummary? {
        let normalized = sectionNumber
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".:;"))

        guard !normalized.isEmpty else { return nil }

        if let authoredCodeStore {
            return try? authoredCodeStore.sectionSummary(sectionNumber: normalized, codeSectionID: codeSectionID)
        }

        return sectionSummary(sectionNumber: normalized)
    }

    func recentEntry(for codeSectionID: Int64?) -> RecentlyViewedEntry? {
        let entries = searchWorkspaceProjectID == nil ? recentlyViewedSections : workspaceRecentlyViewedSections
        guard let codeSectionID else { return entries.first }
        return entries.first { entry in
            entry.codeSectionID == codeSectionID
        }
    }

    func chapter(for entry: RecentlyViewedEntry) -> CodeChapter? {
        chapter(forSectionID: entry.sectionID)
    }

    func chapter(forSectionID sectionID: Int64) -> CodeChapter? {
        guard let detail = loadSectionDetail(sectionID: sectionID) else { return nil }
        return chapters(for: detail.codeSectionID).first { chapter in
            chapter.chapterNumber == detail.chapterNumber
        }
    }

    func loadSectionDetailsAsync(sectionIDs: [Int64]) async -> [ReaderSectionDetail] {
        guard !Task.isCancelled, !sectionIDs.isEmpty else { return [] }
        let requestedVersion = selectedVersionFileName

        var orderedDetails: [Int64: ReaderSectionDetail] = [:]
        var missingIDs: [Int64] = []
        var seenMissingIDs = Set<Int64>()
        for sectionID in sectionIDs {
            if let cached = cachedSectionDetail(for: sectionID) {
                orderedDetails[sectionID] = cached
            } else if seenMissingIDs.insert(sectionID).inserted {
                missingIDs.append(sectionID)
            }
        }

        if let authoredCodeStore, !missingIDs.isEmpty {
            // Pull all missing details in a single detached batch so we only pay
            // one MainActor hop per chapter open instead of N.
            let requestedIDs = missingIDs
            let work = Task.detached(priority: .userInitiated) { () -> [ReaderSectionDetail] in
                var details: [ReaderSectionDetail] = []
                for sectionID in requestedIDs {
                    guard !Task.isCancelled else { return [] }
                    if let detail = authoredCodeStore.sectionDetail(sectionID: sectionID) {
                        details.append(detail)
                    }
                }
                return details
            }
            let loaded = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard !Task.isCancelled, selectedVersionFileName == requestedVersion,
                  self.authoredCodeStore === authoredCodeStore else { return [] }
            for detail in loaded {
                storeSectionDetailInCache(detail, sectionID: detail.id)
                orderedDetails[detail.id] = detail
            }
            return sectionIDs.compactMap { orderedDetails[$0] }
        }

        if !missingIDs.isEmpty, let sqliteChapterLoader {
            do {
                let loadedDetails = try await sqliteChapterLoader.sectionDetails(sectionIDs: missingIDs)
                guard !Task.isCancelled, selectedVersionFileName == requestedVersion,
                      self.sqliteChapterLoader === sqliteChapterLoader else { return [] }
                for detail in loadedDetails {
                    storeSectionDetailInCache(detail, sectionID: detail.id)
                    orderedDetails[detail.id] = detail
                }
            } catch {
                guard !Task.isCancelled, selectedVersionFileName == requestedVersion,
                      self.sqliteChapterLoader === sqliteChapterLoader else { return [] }
                statusMessage = error.localizedDescription
            }
        }

        return sectionIDs.compactMap { orderedDetails[$0] ?? cachedSectionDetail(for: $0) }
    }

    func sourceProblemContext(sectionID: Int64) -> String {
        let detail = loadSectionDetail(sectionID: sectionID)
        let section = detail.map { "Section \($0.sectionNumber): \($0.displayTitle)" } ?? "Section ID: \(sectionID)"
        let edition = selectedVersion?.codeVersion ?? "Edition unavailable"
        let release = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        return "\(section)\nEdition: \(edition)\nhttps://per.codes/open/section/\(sectionID)\nApp version: \(release)"
    }

    func imageURL(fileName: String) -> URL? {
        codeDatabase?.imageURL(fileName: fileName)
    }

    func makeSearchReaderLibrary(sourceVersion: String? = nil) -> CodeLibraryViewModel {
        let defaults = UserDefaults(suiteName: "com.permitext.search-reader.continuity") ?? .standard
        let model = CodeLibraryViewModel(userContentRepository: userContentRepository,
            continuityStore: ContinuityStore(defaults: defaults),
            loadsInitialContent: false, loadsPersistedAccount: false,
            initialSignedInAccount: signedInAccount, ownsAccountSync: false)
        model.sharedAccountLibrary = self
        model.sharedSavedSessionID = privateSessionID
        model.availableVersions = availableVersions
        model.availableJurisdictions = availableJurisdictions
        model.selectedVersionFileName = selectedVersionFileName
        model.synchronizeIndependentReaderSession(from: self)
        // Reuse the read-only corpus already loaded by a Reader or all-edition
        // Search. Navigation, account sync, and viewport state remain separate.
        let canonical = UserContentSyncCodeVersion.server(sourceVersion ?? selectedVersion?.codeVersion ?? "")
        if let version = availableVersions.first(where: {
            UserContentSyncCodeVersion.server($0.codeVersion) == canonical
        }), let store = reusableAuthoredStore(for: version) {
            model.selectedVersionFileName = version.fileName
            model.selectedJurisdictionKey = jurisdictionKey(for: version)
            model.authoredCodeStore = store
            model.codeSections = Self.sortedCodeSections(store.codeSections())
            model.selectedCodeSectionID = version.fileName == selectedVersionFileName
                ? selectedCodeSectionID : model.codeSections.first?.id
            model.chapters = store.chapters(codeSectionID: model.selectedCodeSectionID)
            model.isInitialContentLoaded = true
            model.initialLoadProgress = 1
            model.statusMessage = nil
            model.refreshSearchReaderSavedControls()
        }
        return model
    }

    private func reusableAuthoredStore(for version: BundledCodeVersion) -> AuthoredCodeStore? {
        guard availableVersions.contains(version) else { return nil }
        if isInitialContentLoaded, selectedVersion == version, let authoredCodeStore { return authoredCodeStore }
        return allEditionSearchStores[version.fileName]
    }

    func searchReaderTarget(sectionID: Int64) -> (chapter: CodeChapter, section: CodeSectionSummary)? {
        authoredCodeStore?.readerTarget(sectionID: sectionID)
    }

    func recentItemParent(for entry: RecentlyViewedEntry) -> String? {
        guard let source = entry.sourceVersion,
              let version = availableVersions.first(where: { $0.codeVersion == source }),
              let store = reusableAuthoredStore(for: version) else { return nil }
        return store.searchParentLabels(sectionID: entry.sectionID).last
    }

    func searchParentLabels(for result: CodeSearchResult) async -> [String] {
        guard let source = result.sourceVersion,
              let version = availableVersions.first(where: { $0.codeVersion == source }),
              let store = allEditionSearchStores[version.fileName] else { return [] }
        let generation = allEditionSearchGeneration
        let labels = await Task.detached(priority: .utility) { store.searchParentLabels(sectionID: result.id) }.value
        guard !Task.isCancelled, allEditionSearchGeneration == generation else { return [] }
        return labels
    }

    func searchPreview(for result: CodeSearchResult, query: String) async -> String {
        guard let preferences = activeCodeSources else { return "" }
        let resultVersion = result.sourceVersion.flatMap { source in
            availableVersions.first(where: { $0.codeVersion == source })
        } ?? (result.sourceVersion == nil ? selectedVersion : nil)
        if let version = resultVersion, version.contentKind == .authored,
           let categoryID = result.codeSectionID, let jurisdictionID = version.jurisdictionID,
           let codeID = version.authoredCodeID {
            let identity = ActiveCodeSourceIdentity(canonicalEdition: UserContentSyncCodeVersion.server(version.codeVersion),
                jurisdictionID: jurisdictionID, codeID: codeID, categoryID: categoryID)
            guard preferences.isEnabled(identity) else { return "" }
        }
        guard result.snippet.isEmpty else { return result.snippet }
        guard let source = result.sourceVersion,
              let version = availableVersions.first(where: { $0.codeVersion == source }),
              let store = allEditionSearchStores[version.fileName] else { return "" }
        let sectionID = result.id
        let generation = allEditionSearchGeneration
        let snippet = await Task.detached(priority: .userInitiated) {
            store.searchSnippet(sectionID: sectionID, query: NativeSearchCitation(query).query)
        }.value
        guard !Task.isCancelled, allEditionSearchGeneration == generation else { return "" }
        return snippet
    }

    @Published private(set) var searchContentRevision = UUID()
    private var allEditionSearchGeneration = UUID()
    private var allEditionSearchStores: [String: AuthoredCodeStore] = [:]
    @Published private(set) var allEditionSearchError: String?
    @Published private(set) var allEditionSearchWarnings: [String] = []
    @Published var allEditionSearchSections: [CodeSectionCategory] = []

    func searchAllEditions(query: String) {
        allEditionSearchError = nil
        allEditionSearchWarnings = []
        allEditionSearchGeneration = UUID()
        let generation = allEditionSearchGeneration
        searchResults = []
        searchTask?.cancel()
        activeSearchWorkTask?.cancel()
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchResults = []
            isSearchInProgress = false
            return
        }
        guard let preferences = activeCodeSources else {
            allEditionSearchSections = []
            allEditionSearchError = activeCodeSourcesError ?? "Code source preferences are unavailable."
            isSearchInProgress = false
            return
        }
        cancelSpeculativeChapterWork()
        // Keep filter identities stable while prioritizing 2022 over 2014 for
        // incremental results. Other installed editions follow newest first.
        let stableVersions = availableVersions.sorted { $0.fileName < $1.fileName }
        let versionIndexes = Dictionary(uniqueKeysWithValues: stableVersions.enumerated().map { ($0.element.fileName, $0.offset) })
        let versions = stableVersions.sorted { lhs, rhs in
            let left = UserContentSyncCodeVersion.server(lhs.codeVersion)
            let right = UserContentSyncCodeVersion.server(rhs.codeVersion)
            if left == UserContentSyncCodeVersion.canonicalNYC2022 { return right != left }
            if right == UserContentSyncCodeVersion.canonicalNYC2022 { return false }
            return lhs.fileName > rhs.fileName
        }
        var cachedStores = allEditionSearchStores
        if isInitialContentLoaded, let store = authoredCodeStore {
            cachedStores[selectedVersionFileName] = store
        }
        let editionLabels = Dictionary(uniqueKeysWithValues: versions.map {
            ($0.fileName, NativeReaderEditionLabel.label(for: $0.codeVersion))
        })
        isSearchInProgress = true
        let searchSignpostID = OSSignpostID(log: AppSignpost.search)
        #if PERMITEXT_LOCAL_PERFORMANCE
        LocalPerformanceRecorder.record(.allEditionSearchStarted)
        #endif
        os_signpost(.begin, log: AppSignpost.search, name: "allEditionSearch", signpostID: searchSignpostID)
        searchTask = Task {
            defer {
                #if PERMITEXT_LOCAL_PERFORMANCE
                LocalPerformanceRecorder.record(Task.isCancelled ? .allEditionSearchCancelled : .allEditionSearchFinished)
                #endif
                os_signpost(.end, log: AppSignpost.search, name: "allEditionSearch", signpostID: searchSignpostID,
                            "cancelled=%{public}d", Task.isCancelled ? 1 : 0)
            }
            let work = Task.detached(priority: .userInitiated) {
                var allowedByVersion: [String: Set<Int64>] = [:]
                var scopedVersions: [BundledCodeVersion] = []
                for version in versions {
                    try Task.checkCancellation()
                    let canonical = UserContentSyncCodeVersion.server(version.codeVersion)
                    if version.contentKind == .authored && preferences.disabledSources.contains(where: { $0.canonicalEdition == canonical }) {
                        let categories = try Self.searchCategoryMetadata(version: version)
                        if let allowed = Self.allowedSearchCategoryIDs(version: version, categories: categories, preferences: preferences) {
                            if allowed.isEmpty { continue }
                            allowedByVersion[version.fileName] = allowed
                        }
                    }
                    scopedVersions.append(version)
                }
                let versions = scopedVersions
                var results: [CodeSearchResult] = []
                var filters: [CodeSectionCategory] = []
                var stores = cachedStores
                var failures: [String] = []
                // Find a possible completed-cache entry using small manifests.
                // A miss must not parse every edition before the first results.
                // These hints never authorize a hit: full stores validate below.
                var revisions: [String] = []
                var declaredRevisions: [String: String] = [:]
                var cacheScope = ["all-editions"]
                for version in versions {
                    try Task.checkCancellation()
                    cacheScope += [version.fileName, version.codeVersion,
                        String(version.authoredCodeID ?? -1), String(version.jurisdictionID ?? -1)]
                    if let allowed = allowedByVersion[version.fileName] {
                        cacheScope += ["allowed-categories"] + allowed.sorted().map(String.init)
                    }
                    guard version.contentKind == .authored else { continue }
                    let revision = stores[version.fileName]?.searchCorpusRevision
                        ?? SearchTextStore.declaredRevision(preparedURL: version.fileURL
                            .deletingLastPathComponent().appendingPathComponent("prepared", isDirectory: true))
                    if let revision {
                        declaredRevisions[version.fileName] = revision
                        revisions.append(revision)
                    }
                }
                let cacheKey: CompletedSearchCache.Key? = revisions.count == versions.count && !versions.isEmpty
                    ? .init(query: query, scope: cacheScope, corpusRevision: revisions.joined(separator: "\n"),
                            engineRevision: "native-all-words-v2") : nil
                if let cacheKey, let cached = await CompletedSearchCache.shared.value(for: cacheKey) {
                    try Task.checkCancellation()
                    var expectedFilters: [CodeSectionCategory] = []
                    var expectedFilterIDs: [String: [Int64: Int64]] = [:]
                    var versionsBySource: [String: BundledCodeVersion] = [:]
                    var categoryNamesByVersion: [String: [Int64: String]] = [:]
                    var validRevisions = true
                    for version in versions {
                        try Task.checkCancellation()
                        if stores[version.fileName] == nil {
                            stores[version.fileName] = try? AuthoredCodeStore(jsonURL: version.fileURL,
                                codeID: version.authoredCodeID, jurisdictionID: version.jurisdictionID)
                        }
                        if stores[version.fileName]?.searchCorpusRevision != declaredRevisions[version.fileName] {
                            validRevisions = false
                        }
                        // Keep the same first-match semantics as the previous lookup.
                        if versionsBySource[version.codeVersion] == nil {
                            versionsBySource[version.codeVersion] = version
                        }
                        let versionIndex = versionIndexes[version.fileName]!
                        let allCategories = stores[version.fileName]?.codeSections() ?? []
                        var names: [Int64: String] = [:]
                        for category in allCategories where names[category.id] == nil {
                            names[category.id] = category.name
                        }
                        categoryNamesByVersion[version.fileName] = names
                        let allowed = allowedByVersion[version.fileName]
                        let categories = allCategories.filter { allowed?.contains($0.id) ?? true }
                        let ids = Dictionary(uniqueKeysWithValues: allCategories.enumerated().map {
                            ($0.element.id, Int64((versionIndex + 1) * 1_000_000 + $0.offset + 1))
                        })
                        expectedFilterIDs[version.fileName] = ids
                        if categories.isEmpty {
                            expectedFilters.append(CodeSectionCategory(id: Int64((versionIndex + 1) * 1_000_000),
                                codeID: 0, name: version.codeVersion))
                        }
                        expectedFilters += categories.map {
                            CodeSectionCategory(id: ids[$0.id]!, codeID: $0.codeID,
                                name: "\($0.name) · \(editionLabels[version.fileName] ?? version.codeVersion)")
                        }
                    }
                    let valid = validRevisions && cached.filters == expectedFilters && cached.results.allSatisfy { result in
                        guard let sourceVersion = result.sourceVersion,
                              let version = versionsBySource[sourceVersion],
                              let store = stores[version.fileName] else { return false }
                        let filterID = result.codeSectionID.flatMap { expectedFilterIDs[version.fileName]?[$0] }
                            ?? Int64((versionIndexes[version.fileName]! + 1) * 1_000_000)
                        return store.validatesSearchResult(result) &&
                            (allowedByVersion[version.fileName].map { allowed in result.codeSectionID.map { allowed.contains($0) } ?? false } ?? true) &&
                            result.searchFilterID == filterID &&
                            result.sourceEdition == (editionLabels[version.fileName] ?? version.codeVersion) &&
                            result.sourceCodeName == result.codeSectionID.flatMap { categoryNamesByVersion[version.fileName]?[$0] }
                    }
                    if valid {
                        #if PERMITEXT_LOCAL_PERFORMANCE
                        LocalPerformanceRecorder.record(.completedSearchCacheHit)
                        #endif
                        os_signpost(.event, log: AppSignpost.search, name: "completedSearchCacheHit",
                                    signpostID: searchSignpostID, "count=%{public}d", cached.results.count)
                        // Publish once in the generation-checked completion below.
                        // A second publication here repeats expensive Search view updates.
                        return (cached.results, cached.filters, stores, failures)
                    }
                    await CompletedSearchCache.shared.removeValue(for: cacheKey)
                }
                for version in versions {
                    try Task.checkCancellation()
                    do {
                        let versionIndex = versionIndexes[version.fileName]!
                        let matches: [CodeSearchResult]
                        let categories: [CodeSectionCategory]
                        let allCategories: [CodeSectionCategory]
                        switch version.contentKind {
                        case .authored:
                            let store: AuthoredCodeStore
                            if let cached = stores[version.fileName] { store = cached }
                            else {
                                store = try AuthoredCodeStore(jsonURL: version.fileURL,
                                    codeID: version.authoredCodeID, jurisdictionID: version.jurisdictionID)
                                stores[version.fileName] = store
                            }
                            allCategories = store.codeSections()
                            let allowed = allowedByVersion[version.fileName]
                            categories = allCategories.filter { allowed?.contains($0.id) ?? true }
                            matches = store.search(query: query, includeSnippets: false, resultLimit: nil,
                                allowedCodeSectionIDs: allowed, matchAllWords: true)
                        case .sqlite:
                            let database = try CodeDatabase(databaseURL: version.fileURL, locator: BundleDatabaseLocator())
                            categories = []
                            allCategories = []
                            matches = try database.search(query: query, matchLastPrefix: true)
                        }
                        let categoryIDs = Dictionary(uniqueKeysWithValues: allCategories.enumerated().map {
                            ($0.element.id, Int64((versionIndex + 1) * 1_000_000 + $0.offset + 1))
                        })
                        if categories.isEmpty {
                            filters.append(CodeSectionCategory(id: Int64((versionIndex + 1) * 1_000_000),
                                codeID: 0, name: version.codeVersion))
                        }
                        filters += categories.map { category in
                            CodeSectionCategory(id: categoryIDs[category.id]!, codeID: category.codeID,
                                name: "\(category.name) · \(editionLabels[version.fileName] ?? version.codeVersion)")
                        }
                        results += matches.map { match in
                            var result = match
                            result.sourceVersion = version.codeVersion
                            result.sourceEdition = editionLabels[version.fileName] ?? version.codeVersion
                            result.sourceCodeName = categories.first { $0.id == match.codeSectionID }?.name
                            result.searchFilterID = match.codeSectionID.flatMap { categoryIDs[$0] } ?? Int64((versionIndex + 1) * 1_000_000)
                            return result
                        }
                        try Task.checkCancellation()
                        let partialResults = results
                        let partialFilters = filters
                        let partialStores = stores
                        await MainActor.run {
                            guard self.allEditionSearchGeneration == generation else { return }
                            self.allEditionSearchStores = partialStores
                            self.allEditionSearchSections = partialFilters
                            if self.searchResults.isEmpty && !partialResults.isEmpty {
                                #if PERMITEXT_LOCAL_PERFORMANCE
                                LocalPerformanceRecorder.record(.firstSearchResultsReady)
                                #endif
                                os_signpost(.event, log: AppSignpost.search, name: "firstSearchResultsReady",
                                            signpostID: searchSignpostID, "count=%{public}d", partialResults.count)
                            }
                            self.searchResults = partialResults
                        }
                    } catch {
                        if error is CancellationError { throw error }
                        failures.append("\(editionLabels[version.fileName] ?? version.codeVersion): \(error.localizedDescription)")
                    }
                }
                try Task.checkCancellation()
                if failures.isEmpty, let cacheKey,
                   versions.allSatisfy({ version in
                       guard let declared = declaredRevisions[version.fileName] else { return false }
                       return stores[version.fileName]?.searchCorpusRevision == declared
                   }) {
                    await CompletedSearchCache.shared.store(results: results, filters: filters, for: cacheKey)
                }
                try Task.checkCancellation()
                return (results, filters, stores, failures)
            }
            do {
                let (results, filters, stores, failures) = try await withTaskCancellationHandler {
                    try await work.value
                } onCancel: { work.cancel() }
                guard !Task.isCancelled, allEditionSearchGeneration == generation else { return }
                allEditionSearchStores = stores
                allEditionSearchSections = filters
                allEditionSearchWarnings = failures
                if searchResults.isEmpty && !results.isEmpty {
                    #if PERMITEXT_LOCAL_PERFORMANCE
                    LocalPerformanceRecorder.record(.firstSearchResultsReady)
                    #endif
                    os_signpost(.event, log: AppSignpost.search, name: "firstSearchResultsReady",
                                signpostID: searchSignpostID, "count=%{public}d", results.count)
                }
                searchResults = results
                isSearchInProgress = false
                #if PERMITEXT_LOCAL_PERFORMANCE
                LocalPerformanceRecorder.record(failures.isEmpty ? .allEditionSearchPublishedComplete : .allEditionSearchPublishedPartial)
                #endif
            } catch {
                guard !Task.isCancelled, allEditionSearchGeneration == generation else { return }
                #if PERMITEXT_LOCAL_PERFORMANCE
                LocalPerformanceRecorder.record(.allEditionSearchFailed)
                #endif
                allEditionSearchError = "Search could not load an installed code: \(error.localizedDescription)"
                searchResults = []
                isSearchInProgress = false
            }
        }
    }

    func search(query: String, restrictToSelectedCodeSection: Bool = true) {
        allEditionSearchGeneration = UUID()
        let generation = allEditionSearchGeneration
        // Cancel both the outer coordination task and the inner work task so
        // concurrent Task.detached bodies don't pile up and saturate the thread
        // pool when the user types quickly.
        searchTask?.cancel()
        activeSearchWorkTask?.cancel()
        activeSearchWorkTask = nil

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            searchResults = []
            isSearchInProgress = false
            return
        }
        guard let preferences = activeCodeSources else {
            searchResults = []
            allEditionSearchError = activeCodeSourcesError ?? "Code source preferences are unavailable."
            isSearchInProgress = false
            return
        }
        allEditionSearchError = nil
        cancelSpeculativeChapterWork()

        isSearchInProgress = true

        if let authoredCodeStore {
            guard let version = selectedVersion else { searchResults = []; isSearchInProgress = false; return }
            let allowed = Self.allowedSearchCategoryIDs(version: version, categories: authoredCodeStore.codeSections(), preferences: preferences)
            if allowed?.isEmpty == true { searchResults = []; isSearchInProgress = false; return }
            let activeScope = allowed.map { ["allowed-categories"] + $0.sorted().map(String.init) } ?? []
            let selectedCodeSectionID = restrictToSelectedCodeSection ? self.selectedCodeSectionID : nil
            let versionScope = [selectedVersionFileName, selectedVersion?.codeVersion ?? "",
                String(selectedVersion?.authoredCodeID ?? -1), String(selectedVersion?.jurisdictionID ?? -1)]
            let workTask = Task.detached(priority: .userInitiated) {
                let cacheKey = authoredCodeStore.searchCorpusRevision.map {
                    CompletedSearchCache.Key(query: trimmedQuery,
                        scope: ["selected-edition"] + versionScope + [selectedCodeSectionID.map(String.init) ?? "all-categories"] + activeScope,
                        corpusRevision: $0, engineRevision: "native-exact-phrase-v3")
                }
                if let cacheKey, let cached = await CompletedSearchCache.shared.value(for: cacheKey),
                   !Task.isCancelled {
                    if cached.results.allSatisfy({ result in authoredCodeStore.validatesSearchResult(result) &&
                        (selectedCodeSectionID == nil || result.codeSectionID == selectedCodeSectionID) &&
                        (allowed.map { ids in result.codeSectionID.map { ids.contains($0) } ?? false } ?? true) }) {
                        return cached.results
                    }
                    await CompletedSearchCache.shared.removeValue(for: cacheKey)
                }
                guard !Task.isCancelled else { return [CodeSearchResult]() }
                let results = authoredCodeStore.search(
                    query: trimmedQuery,
                    codeSectionID: selectedCodeSectionID,
                    includeSnippets: false,
                    // Search filters locally across code books. Keep every
                    // lightweight match so filtering and counts are complete.
                    resultLimit: nil,
                    allowedCodeSectionIDs: allowed
                )
                if !Task.isCancelled, let cacheKey {
                    await CompletedSearchCache.shared.store(results: results, filters: [], for: cacheKey)
                }
                return results
            }
            activeSearchWorkTask = workTask
            searchTask = Task {
                let results = await workTask.value
                guard !Task.isCancelled, !workTask.isCancelled, allEditionSearchGeneration == generation else { return }
                searchResults = results
                isSearchInProgress = false

                // Titles and section numbers are enough to make Search usable
                // immediately. Load passage previews for the first screen in
                // the background instead of blocking every cold search on up
                // to 200 individual prepared-section files.
                guard !results.isEmpty else {
                    activeSearchWorkTask = nil
                    return
                }
                let snippetTask = Task.detached(priority: .utility) {
                    authoredCodeStore.search(
                        query: trimmedQuery,
                        codeSectionID: selectedCodeSectionID,
                        includeSnippets: true,
                        resultLimit: 25,
                        allowedCodeSectionIDs: allowed
                    )
                }
                activeSearchWorkTask = snippetTask
                let enrichedResults = await snippetTask.value
                guard !Task.isCancelled, !snippetTask.isCancelled, allEditionSearchGeneration == generation else { return }
                let enrichedByID = Dictionary(
                    enrichedResults.map { ($0.id, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                searchResults = results.map { enrichedByID[$0.id] ?? $0 }
                activeSearchWorkTask = nil
            }
            return
        }

        guard let databaseURL = selectedVersion?.fileURL else {
            searchResults = []
            isSearchInProgress = false
            return
        }

        let workTask: Task<[CodeSearchResult], Never> = Task.detached(priority: .userInitiated) {
            do {
                let database = try CodeDatabase(databaseURL: databaseURL, locator: BundleDatabaseLocator())
                return (try? database.search(query: trimmedQuery)) ?? []
            } catch {
                return []
            }
        }
        activeSearchWorkTask = workTask
        searchTask = Task {
            let results = await workTask.value
            guard !Task.isCancelled, !workTask.isCancelled, allEditionSearchGeneration == generation else { return }
            searchResults = results
            isSearchInProgress = false
        }
    }

    func notifySearchTabRetap() {
        // Wrap on overflow — this is a sentinel counter, only the change
        // matters, not the absolute value.
        searchTabRetapCount &+= 1
    }

    func handleOpenURL(_ url: URL) {
        if let invitationToken = Self.organizationInvitationToken(from: url) {
            guard PermitextReleaseSurfaceVisibility.firmCollaboration else { return }
            pendingOrganizationInvitationToken = invitationToken
            selectedTab = .research
            return
        }
        guard let sectionID = Self.deepLinkedSectionID(from: url) else { return }
        queueExplicitCitation(sectionID: sectionID, heading: url.fragment?.removingPercentEncoding)
    }

    func prepareResearchCitation(_ route: SearchReaderRoute) async throws -> PreparedSearchReaderDestination {
        let context = captureCodeSourceNavigationContext()
        await versionLoadTask?.value
        await contentLoadTask?.value
        try Task.checkCancellation()
        guard captureCodeSourceNavigationContext() == context else { throw CancellationError() }
        let edition: String
        if let sourceVersion = route.sourceVersion {
            edition = sourceVersion
        } else if let resolved = await citationEdition(for: route.sectionID) {
            edition = resolved
        } else {
            throw PreparedSearchReaderDestination.PreparationError.unavailable
        }
        return try await PreparedSearchReaderDestination.prepare(
            route: SearchReaderRoute(sectionID: route.sectionID, sourceVersion: edition),
            sharedLibrary: self, prepareChapter: false
        )
    }

    func citationEdition(for sectionID: Int64) async -> String? {
        switch await authoredSourceNavigationAccess(sectionID: sectionID) {
        case .allowed(let target), .requiresEnable(let target): return target.source.canonicalEdition
        case .unavailable: return nil
        }
    }

    /// Preserve the current Reader while resolving a new destination. Search
    /// owns the explicit enable prompt and prepares an independent Reader.
    private func queueExplicitCitation(sectionID: Int64, heading: String?) {
        citationNavigationTask?.cancel()
        let pendingVersionLoad = versionLoadTask
        let session = privateSessionID
        let sourceRevision = activeCodeSourceRevision
        let context = captureCodeSourceNavigationContext()
        citationNavigationTask = Task { [weak self] in
            await pendingVersionLoad?.value
            guard !Task.isCancelled, pendingVersionLoad?.isCancelled != true,
                  let self, self.captureCodeSourceNavigationContext() == context else { return }
            // Version discovery creates the content task; snapshot only after
            // discovery finishes so a cold-launch link is not discarded.
            let pendingContent = self.contentLoadTask
            await pendingContent?.value
            guard !Task.isCancelled, pendingContent?.isCancelled != true,
                  self.isInitialContentLoaded,
                  self.captureCodeSourceNavigationContext() == context else { return }
            let resolvedVersion = await self.citationEdition(for: sectionID)
            guard !Task.isCancelled, self.privateSessionID == session,
                  self.activeCodeSourceRevision == sourceRevision,
                  self.captureCodeSourceNavigationContext() == context else { return }
            self.pendingDeepLinkedSourceRevision = sourceRevision
            self.pendingDeepLinkedSessionID = session
            self.pendingDeepLinkedContext = context
            self.pendingDeepLinkedCodeVersion = resolvedVersion
            self.pendingDeepLinkedError = resolvedVersion == nil
                ? "The exact source for this link could not be identified. Open the passage from its code edition or Saved item."
                : nil
            self.pendingCitationHeading = heading
            self.pendingDeepLinkedSectionID = sectionID
            self.selectedTab = .search
        }
    }

    private func selectVersionForDeepLinkedSection(_ sectionID: Int64) {
        guard let version = Self.codeVersion(containingDeepLinkedSectionID: sectionID, in: availableVersions),
              version.fileName != selectedVersionFileName else {
            return
        }
        updateSelectedVersion(fileName: version.fileName)
    }

    struct CodeSourceNavigationContext: Equatable {
        let accountID: String?
        let readerSessionID: UUID
        let readerRevision: UUID
        let ownerSessionID: UUID
        let ownerRevision: UUID
        let ownerIdentity: ObjectIdentifier
    }

    func captureCodeSourceNavigationContext() -> CodeSourceNavigationContext? {
        guard let owner = ownsAccountSync ? self : sharedAccountLibrary,
              owner.ownsAccountSync, signedInAccount?.appUserID == owner.signedInAccount?.appUserID,
              activeCodeSources != nil, owner.activeCodeSources != nil,
              activeCodeSources == owner.activeCodeSources else { return nil }
        return CodeSourceNavigationContext(accountID: signedInAccount?.appUserID,
            readerSessionID: privateSessionID, readerRevision: activeCodeSourceRevision,
            ownerSessionID: owner.privateSessionID, ownerRevision: owner.activeCodeSourceRevision,
            ownerIdentity: ObjectIdentifier(owner))
    }

    /// Explicit prompt acceptance delegates persistence to the account owner.
    /// Tokens reject account/scope changes, including a change away and back.
    @discardableResult
    func enableCodeSourceForNavigation(source: ActiveCodeSourceIdentity,
                                      context: CodeSourceNavigationContext) -> Bool {
        guard captureCodeSourceNavigationContext() == context,
              let owner = ownsAccountSync ? self : sharedAccountLibrary else { return false }
        guard owner.updateActiveCodeSource(source, enabled: true) else {
            if owner !== self { synchronizeIndependentReaderSession(from: owner) }
            return false
        }
        if owner !== self { synchronizeIndependentReaderSession(from: owner) }
        return true
    }

    /// Nonmutating preflight for a new exact-source navigation. Catalog summaries
    /// establish identity; no passage bodies, source enabling or Reader selection.
    /// Integration must branch on contentKind: legacy SQLite routes are unchanged.
    func authoredSourceNavigationAccess(sectionID: Int64, canonicalEdition: String? = nil,
                          categoryID: Int64? = nil) async -> ActiveCodeSourceNavigationAccess {
        guard let preferences = activeCodeSources else { return .unavailable(.preferencesUnavailable) }
        let session = privateSessionID
        let revision = activeCodeSourceRevision
        let accountID = signedInAccount?.appUserID
        let canonical = canonicalEdition.map(UserContentSyncCodeVersion.server)
        let versions = availableVersions.filter { version in
            canonical == nil || UserContentSyncCodeVersion.server(version.codeVersion) == canonical
        }
        guard !versions.isEmpty else { return .unavailable(.sourceNotFound) }
        var reusableStores = allEditionSearchStores
        if isInitialContentLoaded, let authoredCodeStore {
            reusableStores[selectedVersionFileName] = authoredCodeStore
        }
        let stores = reusableStores
        let work = Task.detached(priority: .userInitiated) { () -> ActiveCodeSourceNavigationAccess in
            var candidates: [ActiveCodeSourceNavigationTarget] = []
            for version in versions {
                if Task.isCancelled { return .unavailable(.preferencesUnavailable) }
                // Legacy SQLite has no authored jurisdiction/category identity.
                // Do not invent one or fall through to a different edition.
                guard version.contentKind == .authored else { return .unavailable(.sourceNotFound) }
                do {
                    let store: AuthoredCodeStore
                    if let reused = stores[version.fileName] { store = reused }
                    else {
                        store = try AuthoredCodeStore(jsonURL: version.fileURL,
                            codeID: version.authoredCodeID, jurisdictionID: version.jurisdictionID)
                    }
                    guard let target = store.readerTarget(sectionID: sectionID),
                          let targetCategoryID = target.chapter.codeSectionID,
                          categoryID == nil || targetCategoryID == categoryID,
                          let category = store.codeSections().first(where: { $0.id == targetCategoryID }),
                          let source = Self.activeSourceIdentity(version: version, category: category) else { continue }
                    candidates.append(ActiveCodeSourceNavigationTarget(sectionID: sectionID, source: source))
                } catch {
                    // An unreadable catalog cannot prove absence or uniqueness.
                    return .unavailable(.sourceNotFound)
                }
            }
            return ActiveCodeSourceNavigationAccess.resolve(sectionID: sectionID,
                canonicalEdition: canonical, candidates: candidates, preferences: preferences)
        }
        let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled, privateSessionID == session, signedInAccount?.appUserID == accountID,
              activeCodeSourceRevision == revision else { return .unavailable(.preferencesUnavailable) }
        return result
    }

    /// Resolves a deep link from the IDs actually published in each bundled
    /// code version. Section IDs are source IDs, not a version namespace; do
    /// not infer a code book from their numeric range.
    static func codeVersion(
        containingDeepLinkedSectionID sectionID: Int64,
        in versions: [BundledCodeVersion]
    ) -> BundledCodeVersion? {
        versions.first { version in
            switch version.contentKind {
            case .authored:
                guard let authoredCodeID = version.authoredCodeID,
                      let jurisdictionID = version.jurisdictionID,
                      let store = try? AuthoredCodeStore(
                        jsonURL: version.fileURL,
                        codeID: authoredCodeID,
                        jurisdictionID: jurisdictionID
                      )
                else {
                    return false
                }
                return store.readerTarget(sectionID: sectionID) != nil

            case .sqlite:
                guard let database = try? CodeDatabase(
                    databaseURL: version.fileURL,
                    locator: BundleDatabaseLocator()
                ) else {
                    return false
                }
                return (try? database.sectionDetail(sectionID: sectionID)) != nil
            }
        }
    }

    func consumePendingDeepLinkedDestination() -> (sectionID: Int64, codeVersion: String?, error: String?, heading: String?)? {
        guard let sectionID = pendingDeepLinkedSectionID else { return nil }
        defer {
            pendingDeepLinkedSectionID = nil
            pendingDeepLinkedCodeVersion = nil
            pendingCitationHeading = nil
            pendingDeepLinkedError = nil
            pendingDeepLinkedContext = nil
            pendingDeepLinkedSessionID = nil
            pendingDeepLinkedSourceRevision = nil
        }
        // Search may consume this after restoring its session. A destination
        // queued under another account or source revision must not cross that boundary.
        guard pendingDeepLinkedSessionID == privateSessionID,
              pendingDeepLinkedSourceRevision == activeCodeSourceRevision,
              captureCodeSourceNavigationContext() == pendingDeepLinkedContext else { return nil }
        guard pendingDeepLinkedContext != nil else {
            return (sectionID, pendingDeepLinkedCodeVersion,
                "Source preferences are unavailable. Retry opening this passage.", nil)
        }
        return (sectionID, pendingDeepLinkedCodeVersion, pendingDeepLinkedError, pendingCitationHeading)
    }

    func consumePendingDeepLinkedSectionID() -> Int64? {
        consumePendingDeepLinkedDestination()?.sectionID
    }

    static func deepLinkedSectionID(from url: URL) -> Int64? {
        let isWebLink = url.scheme?.lowercased() == "https" && isAcceptedWebHost(url.host)
        let isReaderHandoff = url.scheme?.lowercased() == "percodes-reader" && url.host == "per.codes"
        guard isWebLink || isReaderHandoff else { return nil }
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.starts(with: ["open", "section"]) else { return nil }
        let rawID: String?
        if components.count == 3 {
            rawID = components[2]
        } else if components.count == 6, components[3] == "chapter" {
            rawID = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "ref" }?.value
        } else {
            return nil
        }
        guard let rawID, let sectionID = Int64(rawID), sectionID > 0 else { return nil }
        return sectionID
    }

    static func organizationInvitationToken(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "https",
              isAcceptedWebHost(url.host),
              url.path == "/" || url.path.isEmpty,
              let token = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?
                .first(where: { $0.name == "organizationInvite" })?
                .value?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            return nil
        }
        return token
    }

    static func sharedSectionURL(sectionID: Int64) -> URL {
        URL(string: "https://per.codes/open/section/\(sectionID)")!
    }

    private static func isAcceptedWebHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == "per.codes" || host == "permitext.com" || host == "permitext-sync.vercel.app"
    }

    static func officialSectionCitation(
        codeName: String,
        sectionNumber: String,
        title: String
    ) -> String {
        let normalizedCodeName = codeName.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSectionNumber = sectionNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let reference = [
            "New York City \(normalizedCodeName.isEmpty ? "Code" : normalizedCodeName)",
            normalizedSectionNumber.isEmpty ? "" : "§ \(normalizedSectionNumber)",
            "(2022)"
        ]
        .filter { !$0.isEmpty }
        .joined(separator: " ")
        return normalizedTitle.isEmpty ? reference : "\(reference) — \(normalizedTitle)"
    }

    /// Search follows the open workspace. The Reader's Evidence save
    /// destination can point to a different Project while in the Code Library.
    var searchWorkspaceProjectID: String? {
        let owner = sharedAccountLibrary ?? self
        guard let folderID = owner.openProjectID else { return nil }
        return owner.backendProjectID(for: folderID) ?? "local-folder:\(folderID)"
    }

    var workspaceRecentSearches: [String] {
        guard let projectID = searchWorkspaceProjectID else { return recentSearches }
        return projectSearchActivity[projectID]?.recentSearches ?? []
    }

    var workspacePinnedSearches: [String] {
        guard let projectID = searchWorkspaceProjectID else { return pinnedSearches }
        return projectSearchActivity[projectID]?.pinnedSearches ?? []
    }

    var workspaceRecentlyViewedSections: [RecentlyViewedEntry] {
        if let owner = sharedAccountLibrary, owner !== self { return owner.workspaceRecentlyViewedSections }
        guard let projectID = searchWorkspaceProjectID else { return recentlyViewedSections }
        return projectSearchActivity[projectID]?.recentlyViewed ?? []
    }

    private func loadProjectSearchActivity() {
        guard ownsAccountSync, let accountID = signedInAccount?.appUserID else {
            projectSearchActivity = [:]
            return
        }
        projectSearchActivity = (try? projectHubOfflineCache.load(
            [String: ProjectSearchActivity].self, accountID: accountID,
            projectID: ProjectSearchActivity.cacheProject, scope: ProjectSearchActivity.cacheScope
        ))?.value ?? [:]
    }

    private func persistProjectSearchActivity() {
        guard ownsAccountSync, let accountID = signedInAccount?.appUserID else { return }
        try? projectHubOfflineCache.store(projectSearchActivity, accountID: accountID,
            projectID: ProjectSearchActivity.cacheProject, scope: ProjectSearchActivity.cacheScope)
    }

    @discardableResult
    private func updateProjectSearchActivity(_ update: (inout ProjectSearchActivity) -> Void) -> Bool {
        guard let projectID = searchWorkspaceProjectID else { return false }
        update(&projectSearchActivity[projectID, default: ProjectSearchActivity()])
        persistProjectSearchActivity()
        return true
    }

    func recordRecentSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var updated = workspaceRecentSearches.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        updated.insert(trimmed, at: 0)
        updated = Array(updated.prefix(50))
        if updateProjectSearchActivity({ $0.recentSearches = updated }) { return }
        recentSearches = updated
        preferencesDefaults.set(recentSearches, forKey: recentSearchesDefaultsKey)
        queueContinuityContextForSync()
    }

    func removeRecentSearch(_ query: String) {
        if updateProjectSearchActivity({ $0.recentSearches.removeAll { $0.caseInsensitiveCompare(query) == .orderedSame } }) { return }
        recentSearches.removeAll { $0.caseInsensitiveCompare(query) == .orderedSame }
        preferencesDefaults.set(recentSearches, forKey: recentSearchesDefaultsKey)
        queueContinuityContextForSync()
    }

    var hasRecentHistory: Bool {
        !recentSearches.isEmpty || !recentlyViewedSections.isEmpty ||
            projectSearchActivity.values.contains { !$0.recentSearches.isEmpty || !$0.recentlyViewed.isEmpty }
    }

    func clearRecentSearches() {
        for projectID in Array(projectSearchActivity.keys) {
            projectSearchActivity[projectID]?.recentSearches = []
            projectSearchActivity[projectID]?.recentlyViewed = []
        }
        persistProjectSearchActivity()
        recentSearches = []
        recentlyViewedSections = []
        preferencesDefaults.removeObject(forKey: recentSearchesDefaultsKey)
        persistRecentlyViewedSections()
        scheduleUserContentAutoSync()
    }

    func pinSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSearchPinned(trimmed) else { return }

        var updated = workspacePinnedSearches.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        updated.insert(trimmed, at: 0)
        if updateProjectSearchActivity({ $0.pinnedSearches = updated }) { return }
        pinnedSearches = updated
        persistPinnedSearches()
    }

    func unpinSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if updateProjectSearchActivity({ $0.pinnedSearches.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame } }) { return }

        pinnedSearches.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        persistPinnedSearches()
    }

    func isSearchPinned(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return workspacePinnedSearches.contains { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    private func persistPinnedSearches() {
        preferencesDefaults.set(pinnedSearches, forKey: pinnedSearchesDefaultsKey)
    }

    private static func loadRecentSearches(defaults: UserDefaults) -> [String] {
        (defaults.array(forKey: "recentSearches") as? [String] ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func loadPinnedSearches(defaults: UserDefaults) -> [String] {
        (defaults.array(forKey: "pinnedSearches") as? [String] ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func refreshSearchReaderSavedControls() {
        defer { bookmarkRevision &+= 1 }
        cancelProjectPresentationRefresh()
        hasDeferredSavedPresentation = true
        bookmarks = []
        externallyLoadedBookmarksByCodeVersion.removeAll()
        projectBookmarksByFolderID = [:]
        projectEvidenceRecordCountByFolderID = [:]
        recoveryEvidenceByFolderID = [:]
        guard let selectedVersion, let userContentRepository else {
            bookmarkedSectionIDs = []
            refreshFolders(scheduleProjectPresentation: false)
            return
        }
        do {
            bookmarkedSectionIDs = Set(try userContentRepository.bookmarkedSectionIDs(
                codeVersion: selectedVersion.codeVersion))
        } catch {
            bookmarkedSectionIDs = []
            statusMessage = error.localizedDescription
        }
        refreshFolders(scheduleProjectPresentation: false)
    }

    func refreshBookmarks(deferRowHydration: Bool = false) {
        // Any caller performing the full Saved/Project presentation refresh
        // has already satisfied a pending debounced note refresh. Cancel it
        // so a quick follow-up edit does not rebuild account-wide Project
        // evidence a second time.
        savedPresentationRefreshTask?.cancel()
        savedPresentationRefreshTask = nil
        // Reader highlights use committed membership even if hydrating notes or
        // reconstructing the Saved list fails later in this refresh.
        refreshFolders()

        guard let selectedVersion, let userContentRepository else {
            let didChange = !bookmarkedSectionIDs.isEmpty || !bookmarks.isEmpty
            bookmarkedSectionIDs = []
            bookmarks = []
            if didChange {
                bookmarkRevision &+= 1
            }
            return
        }

        if deferRowHydration {
            do {
                let ids = Set(try userContentRepository.bookmarkedSectionIDs(
                    codeVersion: selectedVersion.codeVersion))
                if ids != bookmarkedSectionIDs {
                    bookmarkedSectionIDs = ids
                    bookmarkRevision &+= 1
                }
                // Keep complete prior rows visible until the actor publishes a
                // complete replacement. Synchronous export callers still hydrate.
                hasDeferredSavedPresentation = true
            } catch {
                statusMessage = error.localizedDescription
            }
            return
        }

        let previousBookmarkedIDs = bookmarkedSectionIDs
        let previousBookmarks = bookmarks
        guard !hasDeferredSavedPresentation || authoredCodeStore != nil || codeDatabase != nil else { return }

        do {
            let ids = try userContentRepository.bookmarkedSectionIDs(codeVersion: selectedVersion.codeVersion)
            let noteEntries = try userContentRepository.noteEntries(codeVersion: selectedVersion.codeVersion)
            // Deferred readers must fail closed at the export boundary: an
            // unavailable evidence category must not erase the owner's rows.
            let tagEntries = hasDeferredSavedPresentation
                ? try userContentRepository.tagsBySectionID(codeVersion: selectedVersion.codeVersion)
                : (try? userContentRepository.tagsBySectionID(codeVersion: selectedVersion.codeVersion)) ?? [:]
            let annotationEntries = hasDeferredSavedPresentation
                ? try userContentRepository.annotationEntries(codeVersion: selectedVersion.codeVersion)
                : (try? userContentRepository.annotationEntries(codeVersion: selectedVersion.codeVersion)) ?? []
            let bookmarkDates = hasDeferredSavedPresentation
                ? try userContentRepository.bookmarkCreatedAtBySectionID(codeVersion: selectedVersion.codeVersion)
                : (try? userContentRepository.bookmarkCreatedAtBySectionID(codeVersion: selectedVersion.codeVersion)) ?? [:]
            bookmarkedSectionIDs = Set(ids)
            let savedSectionIDs = Array(
                Set(ids)
                    .union(noteEntries.keys)
                    .union(tagEntries.keys)
                    .union(annotationEntries.map(\.sectionID))
            ).sorted()
            if let authoredCodeStore {
                bookmarks = authoredCodeStore.savedSections(
                    ids: savedSectionIDs,
                    codeVersion: selectedVersion.codeVersion,
                    bookmarkedSectionIDs: bookmarkedSectionIDs,
                    notesBySectionID: noteEntries,
                    tagsBySectionID: tagEntries,
                    annotationEntries: annotationEntries,
                    bookmarkCreatedAtBySectionID: bookmarkDates
                )
            } else {
                bookmarks = try codeDatabase?.savedSections(
                    ids: savedSectionIDs,
                    codeVersion: selectedVersion.codeVersion,
                    bookmarkedSectionIDs: bookmarkedSectionIDs,
                    notesBySectionID: noteEntries,
                    tagsBySectionID: tagEntries,
                    annotationEntries: annotationEntries,
                    bookmarkCreatedAtBySectionID: bookmarkDates
                ) ?? []
            }
            hasDeferredSavedPresentation = false
        } catch {
            statusMessage = error.localizedDescription
            // Retain the initial controls and any optimistic mutation until a
            // complete retry succeeds. Do not publish an incomplete snapshot.
            if hasDeferredSavedPresentation { return }
            bookmarkedSectionIDs = []
            bookmarks = []
        }

        let selectedVersionIdentity = UserContentSyncCodeVersion.server(selectedVersion.codeVersion)
        let externalRows = externallyLoadedBookmarksByCodeVersion
            .filter { $0.key != selectedVersionIdentity }
            .values
            .flatMap { $0 }
        if !externalRows.isEmpty {
            var seenRowIDs = Set<String>()
            bookmarks = BookmarkSorter.sorted(
                (bookmarks + externalRows).filter { seenRowIDs.insert($0.rowID).inserted },
                mode: .codeOrder,
                codeSectionName: { [weak self] codeSectionID in
                    self?.codeSectionName(id: codeSectionID) ?? ""
                }
            )
        }

        if bookmarkedSectionIDs != previousBookmarkedIDs || bookmarks != previousBookmarks {
            bookmarkRevision &+= 1
        }

    }

    // MARK: - Folders

    func refreshFolders(scheduleProjectPresentation: Bool = true) {
        guard let selectedVersion, let userContentRepository else {
            cancelProjectPresentationRefresh()
            readerEvidence = [:]
            readerEvidenceSession = nil
            readerEvidenceVersion = nil
            folders = []
            folderMembership = [:]
            projectBookmarksByFolderID = [:]
            projectEvidenceRecordCountByFolderID = [:]
            recoveryEvidenceByFolderID = [:]
            activeProjectID = nil
            return
        }

        do {
            let records = try userContentRepository.allFolders()
            let evidence = try userContentRepository.readerEvidence(codeVersion: selectedVersion.codeVersion)
            folders = records.map { record in
                CodeFolder(
                    id: record.id,
                    clientID: record.clientID,
                    ownerID: record.ownerID.isEmpty ? UserDataDefaults.localOwnerID : record.ownerID,
                    visibility: UserContentVisibility(rawValue: record.visibility) ?? .personal,
                    syncState: UserContentSyncState(rawValue: record.syncState) ?? .localOnly,
                    deletedAt: record.deletedAt.flatMap { ISO8601DateFormatter().date(from: $0) },
                    codeVersion: record.codeVersion,
                    name: record.name,
                    address: record.address,
                    description: record.description,
                    structuredFacts: record.structuredFacts,
                    openQuestions: record.openQuestions,
                    recordsChecklist: record.recordsChecklist,
                    colorHex: record.colorHex,
                    folderType: CodeFolderType(serverValue: record.folderType),
                    sortOrder: record.sortOrder,
                    createdAt: ISO8601DateFormatter().date(from: record.createdAt) ?? Date(),
                    updatedAt: ISO8601DateFormatter().date(from: record.updatedAt) ?? Date()
                )
            }
            readerEvidenceSession = privateSessionID
            readerEvidenceVersion = selectedVersion.codeVersion
            if readerEvidence != evidence { readerEvidence = evidence }
            folderMembership = evidence.mapValues { $0.keys.sorted() }
            validateReaderSaveDestination()
            if let activeProjectID, folders.contains(where: { $0.id == activeProjectID }) == false {
                self.activeProjectID = nil
            }
            if let openProjectID, !folders.contains(where: { $0.id == openProjectID && $0.deletedAt == nil }) {
                closeProjectWorkspace()
            }
            if scheduleProjectPresentation { scheduleProjectPresentationRefresh() }
        } catch {
            cancelProjectPresentationRefresh()
            statusMessage = error.localizedDescription
            // Projects span editions. A failed edition read must not clear the
            // last complete Project list for the current account.
            if readerEvidenceSession == privateSessionID {
                if readerEvidenceVersion != selectedVersion.codeVersion {
                    readerEvidence = [:]
                    folderMembership = [:]
                }
                return
            }
            readerEvidence = [:]
            folders = []
            folderMembership = [:]
            projectBookmarksByFolderID = [:]
            projectEvidenceRecordCountByFolderID = [:]
            recoveryEvidenceByFolderID = [:]
            activeProjectID = nil
        }
    }

    private func scheduleProjectPresentationRefresh(delay: Duration = .milliseconds(140)) {
        projectPresentationRefreshGeneration &+= 1
        let generation = projectPresentationRefreshGeneration
        let identity = privateRequestIdentity
        let sessionID = privateSessionID
        let versionFileName = selectedVersionFileName
        projectPresentationRefreshTask?.cancel()
        projectPresentationRefreshTask = Task { [weak self] in
            let signpostID = OSSignpostID(log: AppSignpost.projects)
            os_signpost(
                .begin,
                log: AppSignpost.projects,
                name: "projectHydration",
                signpostID: signpostID
            )
            defer {
                os_signpost(
                    .end,
                    log: AppSignpost.projects,
                    name: "projectHydration",
                    signpostID: signpostID
                )
            }
            do {
                try await Task.sleep(for: delay)
                guard !Task.isCancelled, let self else { return }
                let snapshot: ProjectPresentationSnapshot
                if let store = self.userContentRepository as? UserDataStore {
                    snapshot = try await self.projectPresentationSnapshotBuilder.build(
                        databaseURL: store.databaseURL,
                        folders: self.folders,
                        availableVersions: self.availableVersions
                    )
                } else {
                    snapshot = try self.projectPresentationSnapshot()
                }
                let presentation = try await self.projectPresentationBuilder.build(snapshot)
                let allSavedRows = try await self.projectPresentationBuilder.buildSavedRows(snapshot)
                try Task.checkCancellation()
                guard generation == self.projectPresentationRefreshGeneration,
                      identity == self.privateRequestIdentity,
                      sessionID == self.privateSessionID,
                      versionFileName == self.selectedVersionFileName else { return }
                self.projectPresentationRefreshTask = nil
                // An incoming batch can still be applying while the background
                // reader assembles a snapshot. Keep the live rows until it finishes.
                if self.isPullingUserContent {
                    self.projectPresentationDeferredForPull = true
                    return
                }
                if self.projectBookmarksByFolderID != presentation.rowsByFolderID {
                    self.projectBookmarksByFolderID = presentation.rowsByFolderID
                }
                if self.recoveryEvidenceByFolderID != presentation.recoveryEvidence {
                    self.recoveryEvidenceByFolderID = presentation.recoveryEvidence
                }
                if self.projectEvidenceRecordCountByFolderID != presentation.recordCountByFolderID {
                    self.projectEvidenceRecordCountByFolderID = presentation.recordCountByFolderID
                }
                // Only synchronous hydration clears the export-completeness flag.
                if self.bookmarks != allSavedRows {
                    self.bookmarks = allSavedRows
                    self.bookmarkRevision &+= 1
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self, generation == self.projectPresentationRefreshGeneration,
                      identity == self.privateRequestIdentity,
                      sessionID == self.privateSessionID,
                      versionFileName == self.selectedVersionFileName else { return }
                self.projectPresentationRefreshTask = nil
                self.statusMessage = error.localizedDescription
            }
        }
    }

    private func cancelProjectPresentationRefresh() {
        projectPresentationRefreshGeneration &+= 1
        projectPresentationRefreshTask?.cancel()
        projectPresentationRefreshTask = nil
    }

    private func projectPresentationSnapshot() throws -> ProjectPresentationSnapshot {
        guard let userContentRepository else {
            return ProjectPresentationSnapshot(folders: [], versions: [:], catalog: [])
        }
        let fallbackCatalog = locator.availableCodeVersions()
        let catalog = Dictionary(
            (availableVersions + fallbackCatalog).map {
                (UserContentSyncCodeVersion.server($0.codeVersion), $0)
            },
            uniquingKeysWith: { first, _ in first }
        ).values.sorted { $0.fileName < $1.fileName }
        return try ProjectPresentationSnapshotAssembler.build(
            repository: userContentRepository,
            folders: folders,
            catalog: catalog
        )
    }

    @discardableResult
    func createFolder(
        name: String,
        address: String = "",
        description: String = "",
        structuredFacts: [ProjectStructuredFact] = [],
        colorHex: String = CodeFolder.defaultColorHex,
        folderType: CodeFolderType = .project
    ) -> CodeFolder? {
        guard let selectedVersion, let userContentRepository else { return nil }
        do {
            if currentPlan != .pro {
                let folderCount = try folderCountForEntitlements()
                guard !denyIfNeeded(entitlementService.canCreateProject(currentCount: folderCount)) else {
                    return nil
                }
            }
            let id = try userContentRepository.createFolder(
                name: name,
                address: address,
                description: description,
                structuredFacts: structuredFacts,
                colorHex: colorHex,
                folderType: folderType,
                codeVersion: selectedVersion.codeVersion
            )
            refreshFolders()
            scheduleUserContentAutoSync()
            NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: self)
            return folders.first { $0.id == id }
        } catch {
            statusMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func updateFolder(
        _ folder: CodeFolder,
        name: String,
        address: String,
        description: String,
        structuredFacts: [ProjectStructuredFact]? = nil,
        colorHex: String
    ) -> Bool {
        guard requireProjectAccess(), let userContentRepository else { return false }
        do {
            try userContentRepository.updateFolder(
                id: folder.id,
                name: name,
                address: address,
                description: description,
                structuredFacts: structuredFacts ?? folder.structuredFacts,
                colorHex: colorHex,
                folderType: folder.folderType,
                codeVersion: folder.codeVersion
            )
            refreshFolders()
            scheduleUserContentAutoSync()
            NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: self)
            return true
        } catch {
            statusMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func updateProjectContext(
        folderID: Int64,
        description: String,
        expectedClientID: String,
        expectedDescription: String,
        sessionID: UUID
    ) -> Bool {
        guard privateSessionID == sessionID,
              let folder = folder(id: folderID),
              folder.clientID == expectedClientID,
              folder.folderType == .project else {
            statusMessage = "This Project is no longer available in this account."
            return false
        }
        guard folder.description == expectedDescription else {
            statusMessage = "Project context changed while you were editing. Cancel to view the latest text before trying again."
            return false
        }
        return updateFolder(folder, name: folder.name, address: folder.address,
                            description: description, colorHex: folder.colorHex)
    }

    @discardableResult
    func updateProjectFacts(
        folderID: Int64,
        facts: [ProjectStructuredFact],
        expectedClientID: String,
        expectedFacts: [ProjectStructuredFact],
        sessionID: UUID
    ) -> Bool {
        guard privateSessionID == sessionID,
              let folder = folder(id: folderID),
              folder.clientID == expectedClientID,
              folder.folderType == .project else {
            statusMessage = "This Project is no longer available in this account."
            return false
        }
        guard folder.structuredFacts == expectedFacts else {
            statusMessage = "Project facts changed while you were editing. Cancel to view the latest facts before trying again."
            return false
        }
        var address = folder.address
        if let fact = facts.first(where: { $0.key == "address" }),
           fact.value != expectedFacts.first(where: { $0.key == "address" })?.value {
            address = fact.value
        }
        return updateFolder(folder, name: folder.name, address: address,
                            description: folder.description, structuredFacts: facts, colorHex: folder.colorHex)
    }

    func searchReportVersions(projectID: String) async throws -> [ProjectReportSummary] {
        let owner = privateRequestIdentity
        guard activeBackendProjectID == projectID, hasProjectAccess, let signedInAccount,
              let backend = accountBackendClient as? PermitextBackendClient else { throw ProjectHubLoadError.projectUnavailable }
        let results = try await backend.savedReportVersions(account: signedInAccount, projectID: projectID)
        guard owner == privateRequestIdentity, activeBackendProjectID == projectID else { throw CancellationError() }
        return results
    }

    func refreshProperty(address: String, bbl: String) async throws -> BackendProjectPropertyContext {
        guard let signedInAccount, let backend = accountBackendClient as? PermitextBackendClient else {
            throw ProjectHubLoadError.signInRequired
        }
        return try await backend.refreshProperty(account: signedInAccount, address: address, bbl: bbl)
    }

    func projectPropertyContext(address: String) async throws -> BackendProjectPropertyContext {
        guard let signedInAccount else { throw ProjectHubLoadError.signInRequired }
        return try await accountBackendClient.projectPropertyContext(
            account: signedInAccount,
            address: address
        )
    }

    @discardableResult
    func moveProject(id: Int64, to targetID: Int64, sessionID: UUID) -> Bool {
        guard sessionID == privateSessionID, requireProjectAccess(),
              let userContentRepository else { return false }
        var ids = folders.filter { $0.folderType == .project && $0.deletedAt == nil }.map(\.id)
        guard let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: targetID), from != to else { return false }
        ids.remove(at: from)
        ids.insert(id, at: to)
        do {
            try userContentRepository.reorderProjects(ids: ids)
            refreshFolders(scheduleProjectPresentation: false)
            scheduleUserContentAutoSync()
            NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: self)
            return true
        } catch {
            statusMessage = error.localizedDescription
            return false
        }
    }

    func deleteFolder(id: Int64) {
        guard let folder = folder(id: id), let userContentRepository else { return }
        do {
            try userContentRepository.deleteFolder(id: id, codeVersion: folder.codeVersion)
            refreshFolders()
            scheduleUserContentAutoSync()
            NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: self)
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    @discardableResult
    func deleteFolders(ids: Set<Int64>) -> Set<Int64> {
        guard !ids.isEmpty, let userContentRepository else { return [] }
        var deletedIDs = Set<Int64>()
        var firstError: Error?
        for id in ids.sorted() {
            do {
                guard let folder = folder(id: id) else { continue }
                try userContentRepository.deleteFolder(id: id, codeVersion: folder.codeVersion)
                deletedIDs.insert(id)
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        refreshFolders()
        if !deletedIDs.isEmpty {
            scheduleUserContentAutoSync()
            NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: self)
        }
        if let firstError {
            statusMessage = firstError.localizedDescription
        }
        return deletedIDs
    }

    func addSection(_ sectionID: Int64, toFolder folderID: Int64) {
        var destinationIDs = Set(folderMembership[sectionID] ?? [])
        destinationIDs.insert(folderID)
        _ = saveSection(sectionID: sectionID, toFolderIDs: destinationIDs)
    }

    /// Saves one section to one or more destinations without ever exposing an
    /// intermediate unassigned bookmark to the UI or sync queue.
    @discardableResult
    func saveSection(sectionID: Int64, toFolderIDs folderIDs: Set<Int64>) -> Bool {
        guard !folderIDs.isEmpty, let selectedVersion, let userContentRepository else {
            statusMessage = "Choose at least one folder before saving."
            return false
        }
        let destinations = folders.filter { folderIDs.contains($0.id) }
        guard destinations.count == folderIDs.count,
              destinations.contains(where: { $0.folderType == .project && $0.deletedAt == nil }) else {
            statusMessage = "One or more selected folders are no longer available."
            return false
        }
        let existingFolderIDs = Set(folderMembership[sectionID] ?? [])
        let newlyAddedFolderIDs = folderIDs.subtracting(existingFolderIDs)
        if destinations.contains(where: {
            $0.folderType == .project && newlyAddedFolderIDs.contains($0.id)
        }) && !hasProjectAccess {
            requestProjectSelection(sectionID: sectionID)
            return false
        }
        if currentPlan != .pro {
            do {
                let bookmarkCount = try bookmarkCountForEntitlements()
                guard !denyIfNeeded(entitlementService.canCreateSavedSection(currentCount: bookmarkCount)) else {
                    preservePendingProSave(sectionID: sectionID)
                    return false
                }
            } catch {
                statusMessage = error.localizedDescription
                return false
            }
        }

        do {
            try userContentRepository.saveSection(
                sectionID,
                toFolderIDs: folderIDs,
                codeVersion: selectedVersion.codeVersion
            )
            applyOptimisticBookmarkState(sectionID: sectionID, isBookmarked: true, codeVersion: selectedVersion.codeVersion)
            applyOptimisticFolderMembership(sectionID: sectionID, folderIDs: folderIDs)
            scheduleProjectPresentationRefresh()
            scheduleUserContentAutoSync()
            NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: self)
            return true
        } catch {
            statusMessage = error.localizedDescription
            return false
        }
    }

    /// Replaces memberships for an already-saved section. Empty membership is
    /// intentionally rejected; the Reader routes that destructive final
    /// unlink through its explicit delete confirmation instead.
    @discardableResult
    func replaceFolderMembership(sectionID: Int64, folderIDs: Set<Int64>) -> Bool {
        guard isBookmarked(sectionID: sectionID) else { return false }
        return saveSection(sectionID: sectionID, toFolderIDs: folderIDs)
    }

    func removeSection(_ sectionID: Int64, fromFolder folderID: Int64, codeVersion: String? = nil) {
        guard let userContentRepository else { return }
        let targetCodeVersion = codeVersion ?? selectedVersion?.codeVersion
        guard let targetCodeVersion else { return }
        do {
            try userContentRepository.removeSection(
                sectionID,
                fromFolder: folderID,
                codeVersion: targetCodeVersion
            )
            if let selectedVersion,
               UserContentSyncCodeVersion.server(selectedVersion.codeVersion)
                == UserContentSyncCodeVersion.server(targetCodeVersion) {
                let remaining = Set(folderMembership[sectionID] ?? []).subtracting([folderID])
                updateReaderMembership(sectionID: sectionID, folderIDs: remaining)
            }
            updateProjectEvidenceRows(inFolder: folderID, removing: [ProjectEvidenceSectionKey(sectionID, targetCodeVersion)])
            scheduleProjectPresentationRefresh()
            scheduleUserContentAutoSync()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func updateReaderMembership(sectionID: Int64, folderIDs: Set<Int64>) {
        let previous = readerEvidence[sectionID] ?? [:]
        let memberships = Dictionary(uniqueKeysWithValues: folderIDs.map { id in
            (id, previous[id] ?? ReaderEvidenceText(excerpts: []))
        })
        readerEvidence[sectionID] = memberships.isEmpty ? nil : memberships
        folderMembership[sectionID] = folderIDs.isEmpty ? nil : folderIDs.sorted()
    }

    private func applyOptimisticFolderMembership(sectionID: Int64, folderIDs: Set<Int64>) {
        let previousFolderIDs = Set(folderMembership[sectionID] ?? [])
        updateReaderMembership(sectionID: sectionID, folderIDs: folderIDs)
        guard let version = selectedVersion?.codeVersion else { return }
        let key = ProjectEvidenceSectionKey(sectionID, version)
        let sectionRows = ProjectEvidenceConsolidator.consolidated(bookmarks.filter { ProjectEvidenceSectionKey($0) == key })
        for folderID in previousFolderIDs.subtracting(folderIDs) {
            updateProjectEvidenceRows(inFolder: folderID, removing: [key])
        }
        for folderID in folderIDs where !bookmarks(inFolder: folderID).contains(where: { ProjectEvidenceSectionKey($0) == key }) {
            updateProjectEvidenceRows(inFolder: folderID, adding: sectionRows)
        }
    }

    private func updateProjectEvidenceRows(
        inFolder folderID: Int64, adding additions: [BookmarkedSection] = [],
        removing keys: Set<ProjectEvidenceSectionKey> = []
    ) {
        let previous = bookmarks(inFolder: folderID)
        var pending = Dictionary(additions.map { (ProjectEvidenceSectionKey($0), $0) }, uniquingKeysWith: { _, latest in latest })
        var updated = previous.compactMap { row -> BookmarkedSection? in
            let key = ProjectEvidenceSectionKey(row)
            guard !keys.contains(key) else { return nil }
            return pending.removeValue(forKey: key) ?? row
        }
        for row in additions {
            if let remaining = pending.removeValue(forKey: ProjectEvidenceSectionKey(row)) { updated.append(remaining) }
        }
        guard updated != previous else { return }
        let previousCount = projectEvidenceRecordCountByFolderID[folderID] ?? previous.count
        projectBookmarksByFolderID[folderID] = updated
        projectEvidenceRecordCountByFolderID[folderID] = updated.isEmpty ? 0 : max(updated.count, previousCount + updated.count - previous.count)
    }

    /// All folders that currently contain a given section.
    func folders(containing sectionID: Int64) -> [CodeFolder] {
        let memberIDs = Set(folderMembership[sectionID] ?? [])
        guard !memberIDs.isEmpty else { return [] }
        return folders.filter { memberIDs.contains($0.id) }
    }

    func folder(id: Int64) -> CodeFolder? {
        folders.first { $0.id == id }
    }

    var activeProject: CodeFolder? {
        guard let activeProjectID else { return nil }
        return folder(id: activeProjectID)
    }

    func projectHeaderPins(for folderID: Int64) -> Set<String>? {
        guard let key = projectPreferenceKey("ProjectHeader.pinnedFacts", for: folderID),
              let pins = preferencesDefaults.stringArray(forKey: key) else { return nil }
        return Set(pins)
    }

    func setProjectHeaderPins(_ pins: Set<String>, for folderID: Int64) {
        guard let key = projectPreferenceKey("ProjectHeader.pinnedFacts", for: folderID) else { return }
        objectWillChange.send()
        preferencesDefaults.set(pins.sorted(), forKey: key)
    }

    private func projectPreferenceKey(_ preference: String, for folderID: Int64) -> String? {
        guard let project = folder(id: folderID), project.folderType == .project else { return nil }
        let accountID = signedInAccount?.appUserID
        let projectID = UserContentProjectIdentity.stable(project.clientID, userID: accountID) ?? project.clientID
        return "\(preference).\(accountID ?? "local").\(projectID)"
    }

    func backendProjectID(for folderID: Int64) -> String? {
        guard let folder = folder(id: folderID),
              folder.folderType == .project,
              let signedInAccount
        else { return nil }
        return UserContentProjectIdentity.stable(
            folder.clientID,
            userID: signedInAccount.appUserID
        ) ?? folder.clientID
    }

    var activeBackendProjectID: String? {
        activeProjectID.flatMap(backendProjectID(for:))
    }

    var notebookDestinationLibrary: CodeLibraryViewModel { sharedAccountLibrary ?? self }

    func folder(forBackendProjectID projectID: String?) -> CodeFolder? {
        guard let projectID, let signedInAccount else { return nil }
        return folders.first { folder in
            guard folder.folderType == .project else { return false }
            return (UserContentProjectIdentity.stable(folder.clientID, userID: signedInAccount.appUserID) ?? folder.clientID) == projectID
        }
    }

    func sendToResearch(_ selection: ResearchSelectionRequest) {
        sendToResearch([selection])
    }

    func sendToResearch(_ selections: [ResearchSelectionRequest]) {
        guard !selections.isEmpty else { return }
        // A secondary or Search Reader must route through the account owner,
        // whose open conversation is authoritative, rather than its own tab state.
        if let owner = sharedAccountLibrary, owner !== self {
            owner.sendToResearch(selections)
            return
        }
        if activeResearchConversationID != nil && selectedTab != .research {
            researchDestinationChoice = selections
            return
        }
        attachSelections(selections)
    }

    func attachSelections(_ selections: [ResearchSelectionRequest]) {
        guard !selections.isEmpty else { return }
        var pending = Set(pendingResearchSelections)
        let newSelections = selections.filter { pending.insert($0).inserted }
        if !newSelections.isEmpty {
            pendingResearchSelections.append(contentsOf: newSelections)
        }
        follow(.research, from: selectedTab == .bookmarks ? "Calculator" : nil)
    }

    func askAssistant(in folderID: Int64, about selections: [ResearchSelectionRequest], prompt: String? = nil) {
        guard hasResearchAccess, !selections.isEmpty else { return }
        if openProjectID != folderID { openProjectWorkspace(folderID) }
        guard openProjectID == folderID, activeBackendProjectID != nil else { return }
        activeResearchConversationID = nil
        pendingResearchPrompt = prompt
        sendToResearch(selections)
    }

    func takeResearchPrompt() -> String? {
        guard pendingResearchSelections.isEmpty else { return nil }
        defer { pendingResearchPrompt = nil }
        return pendingResearchPrompt
    }

    func acknowledgePendingResearchSelections(_ selections: [ResearchSelectionRequest]) {
        guard pendingResearchSelections.starts(with: selections) else { return }
        pendingResearchSelections.removeFirst(selections.count)
    }

    private func performPrivateAccountRequest<Value: Sendable>(
        _ operation: (SignedInAccount) async throws -> Value
    ) async throws -> Value {
        guard let account = signedInAccount, let identity = privateRequestIdentity else {
            throw ProjectHubLoadError.signInRequired
        }
        do {
            let value = try await operation(account)
            guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
            return value
        } catch {
            guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
            throw error
        }
    }

    func researchConversations() async throws -> [ResearchConversationSummary] {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.researchConversations(account: account)
        }
    }

    func researchConversationPage(limit: Int, cursor: String?, query: String, projectID: String?) async throws -> ResearchConversationListResponse {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.researchConversationPage(account: account, limit: limit, cursor: cursor, query: query, projectID: projectID)
        }
    }

    func searchProjectConversations(projectID: String, query: String) async throws -> ResearchConversationListResponse {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.searchProjectConversations(account: account, projectID: projectID, query: query)
        }
    }

    func retainInterruptedResearch(conversationID: String, attempt: ResearchQuestionAttempt, contextRevision: Int) async throws -> ResearchConversation {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.retainInterruptedResearch(account: account, conversationID: conversationID, attempt: attempt, contextRevision: contextRevision)
        }
    }

    func researchConversation(id: String) async throws -> ResearchConversation {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.researchConversation(
                account: account,
                conversationID: id
            )
        }
    }

    func researchCitation(answerID: String, conversationID: String?, citationID: String) async throws -> ResearchSavedCitation {
        let owner = privateRequestIdentity
        let project = activeBackendProjectID
        let scope = "verified-citation:\(conversationID ?? ""):\(answerID):\(citationID)"
        do {
            let answer = try await performPrivateAccountRequest { account in
                try await accountBackendClient.researchSavedAnswer(account: account, answerID: answerID)
            }
            guard answer.id == answerID, conversationID == nil || conversationID == answer.conversationID,
                  let source = answer.source(for: citationID), !source.sourceLibraryVersion.isEmpty else {
                throw PermitextBackendHTTPError.serverStatus(404, "Source [\(citationID)] is unavailable in this answer’s saved sources.")
            }
            if let owner, privateRequestIdentity == owner, let project, project == activeBackendProjectID {
                try? projectHubOfflineCache.store(source, accountID: owner.accountID, projectID: project, scope: scope)
            }
            return source
        } catch {
            guard let owner, privateRequestIdentity == owner, let project, activeBackendProjectID == project else { throw error }
            if NativePrivateCachePolicy.requiresInvalidation(after: error) {
                try? projectHubOfflineCache.remove(accountID: owner.accountID, projectID: project, scope: scope)
            }
            guard NativePrivateCachePolicy.isConnectionFailure(after: error),
                  let saved = try? projectHubOfflineCache.load(ResearchSavedCitation.self, accountID: owner.accountID,
                      projectID: project, scope: scope) else { throw error }
            return saved.value
        }
    }

    func refreshResearchConversation(id: String) async throws -> ResearchConversation {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.refreshResearchConversation(
                account: account,
                conversationID: id
            )
        }
    }

    func reviewResearchProjectContext(
        conversationID: String,
        projectID: String,
        facts: [String]
    ) async throws -> ResearchConversation {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.reviewResearchProjectContext(
                account: account,
                conversationID: conversationID,
                projectID: projectID,
                facts: facts
            )
        }
    }

    func reviewResearchSelection(
        _ selection: ResearchSelectionRequest
    ) async throws -> ResearchSelectionReviewResponse {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.reviewResearchSelection(
                account: account,
                selection: selection
            )
        }
    }

    func createResearchConversation(
        selections: [ResearchSelectionRequest],
        projectID: String?
    ) async throws -> ResearchConversation {
        guard let signedInAccount else { throw ProjectHubLoadError.signInRequired }
        let identity = privateRequestIdentity
        try await ensureAssignedProjectIsSyncedForResearch(projectID)
        guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
        return try await accountBackendClient.createResearchConversation(
            account: signedInAccount,
            projectID: projectID,
            selections: selections
        )
    }

    private func ensureAssignedProjectIsSyncedForResearch(_ projectID: String?) async throws {
        guard let projectID,
              let localProject = folder(forBackendProjectID: projectID),
              localProject.syncState != .synced
        else { return }

        // A newly created Project is queued locally before the delayed account
        // sync runs. Cancel that delay and make the Project durable on the
        // server before Research submits a conversation that references it.
        let identity = privateRequestIdentity
        userContentAutoSyncTask?.cancel()
        userContentAutoSyncTask = nil
        await scheduledUploadTask?.value

        for _ in 0..<80 where isAccountBusy {
            try await Task.sleep(for: .milliseconds(250))
        }
        guard !Task.isCancelled, identity == privateRequestIdentity else { throw CancellationError() }
        guard !isAccountBusy else { throw ResearchProjectSyncError.projectNotSynced }

        _ = await syncPendingUserContentIfPossible()
        refreshFolders()
        guard folder(forBackendProjectID: projectID)?.syncState == .synced else {
            throw ResearchProjectSyncError.projectNotSynced
        }
    }

    func addResearchEvidence(
        conversationID: String,
        selections: [ResearchSelectionRequest]
    ) async throws -> ResearchConversation {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.addResearchEvidence(
                account: account,
                conversationID: conversationID,
                selections: selections
            )
        }
    }

    func sendResearchMessage(
        conversationID: String,
        question: String,
        requestID: String = UUID().uuidString,
        expectedRevision: Int,
        expectedEvidenceSetVersion: Int,
        noteAttachments: [AssistantNoteAttachment]? = nil,
        imageAttachments: [AssistantPhoto]? = nil
    ) async throws -> ResearchConversation {
        guard let signedInAccount else { throw ProjectHubLoadError.signInRequired }
        let identity = privateRequestIdentity
        do {
            let conversation = try await accountBackendClient.sendResearchMessage(
                account: signedInAccount,
                conversationID: conversationID,
                question: question,
                requestID: requestID,
                expectedRevision: expectedRevision,
                expectedEvidenceSetVersion: expectedEvidenceSetVersion,
                noteAttachments: noteAttachments, imageAttachments: imageAttachments
            )
            guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
            await refreshResearchTurnAllowance(showsErrors: false)
            guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
            return conversation
        } catch {
            guard identity == privateRequestIdentity else { throw CancellationError() }
            if let backendError = error as? PermitextBackendHTTPError,
               backendError.serverCode == "RESEARCH_TURNS_REQUIRED" {
                await refreshResearchTurnAllowance(showsErrors: false)
            }
            throw error
        }
    }

    func researchProjectSnapshot(conversationID: String) async throws -> ResearchProjectSnapshot {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.researchProjectSnapshot(account: account, conversationID: conversationID)
        }
    }

    func updateResearchProjectSnapshot(conversationID: String, include: Bool, snapshotHash: String?) async throws -> ResearchConversation {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.updateResearchProjectSnapshot(account: account, conversationID: conversationID, include: include, snapshotHash: snapshotHash)
        }
    }

    func saveResearchFeedback(
        conversationID: String,
        answerID: String,
        category: String,
        comment: String?,
        usefulness: String? = nil,
        outsideChecking: String? = nil,
        supportingReference: String? = nil
    ) async throws -> ResearchFeedback {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.saveResearchFeedback(
                account: account,
                conversationID: conversationID,
                answerID: answerID,
                category: category,
                comment: comment,
                usefulness: usefulness,
                outsideChecking: outsideChecking,
                supportingReference: supportingReference
            )
        }
    }

    func pinResearchConversation(id: String, isPinned: Bool) async throws -> ResearchConversation {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.pinResearchConversation(account: account, conversationID: id, isPinned: isPinned)
        }
    }

    func displayedResearchTitle(id: String, summary: ResearchConversationSummary?) -> String? {
        if let update = researchTitleUpdates[id], update.applies(over: summary?.updatedAt) { return update.title }
        return summary?.displayTitle
    }

    func isRenamingResearchConversation(_ id: String) -> Bool {
        guard let update = researchTitleUpdates[id] else { return false }
        return update.confirmedAt == nil
    }

    func applyingConfirmedResearchTitle(to summary: ResearchConversationSummary) -> ResearchConversationSummary {
        guard let update = researchTitleUpdates[summary.id], let confirmedAt = update.confirmedAt,
              update.applies(over: summary.updatedAt) else { return summary }
        var result = summary
        result.title = update.title
        result.titleSource = "manual"
        result.updatedAt = confirmedAt
        return result
    }

    func renameResearchConversation(id: String, title: String) async throws -> ResearchConversation {
        guard let identity = privateRequestIdentity, !isRenamingResearchConversation(id) else { throw CancellationError() }
        let previous = researchTitleUpdates[id]
        researchTitleUpdates[id] = ResearchTitleUpdate(title: title, confirmedAt: nil)
        do {
            let renamed = try await performPrivateAccountRequest { account in
                try await accountBackendClient.renameResearchConversation(
                    account: account,
                    conversationID: id,
                    title: title
                )
            }
            guard isRenamingResearchConversation(id) else { throw CancellationError() }
            researchTitleUpdates[id] = ResearchTitleUpdate(title: renamed.title, confirmedAt: renamed.updatedAt)
            return renamed
        } catch {
            guard identity == privateRequestIdentity, isRenamingResearchConversation(id) else {
                throw CancellationError()
            }
            researchTitleUpdates[id] = previous
            throw error
        }
    }

    func assignResearchConversation(
        id: String,
        projectID: String?,
        confirmMove: Bool
    ) async throws -> ResearchConversation {
        guard let signedInAccount else { throw ProjectHubLoadError.signInRequired }
        let identity = privateRequestIdentity
        try await ensureAssignedProjectIsSyncedForResearch(projectID)
        guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
        return try await accountBackendClient.assignResearchConversation(
            account: signedInAccount,
            conversationID: id,
            projectID: projectID,
            confirmMove: confirmMove
        )
    }

    func deleteResearchConversation(id: String) async throws {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.deleteResearchConversation(
                account: account,
                conversationID: id
            )
        }
        researchTitleUpdates.removeValue(forKey: id)
    }

    func calculations(projectID: String, revision: String? = nil, write: CalculationWrite? = nil) async throws -> CalculationResponse {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.calculations(account: account, projectID: projectID, revision: revision, write: write)
        }
    }

    func notebookCards(projectID: String) async throws -> NotebookCardListResponse {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.notebookCards(
                account: account,
                projectID: projectID
            )
        }
    }

    func notebookCardVersion(projectID: String, cardID: String) async throws -> Int {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.notebookCardVersion(account: account, projectID: projectID, cardID: cardID)
        }
    }

    func notebookCard(projectID: String, cardID: String) async throws -> NotebookCard {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.notebookCard(
                account: account,
                projectID: projectID,
                cardID: cardID
            )
        }
    }

    // The draft keeps the local ID until the save is acknowledged. Recording the
    // uploaded URL first makes a replay use the same document and mutation ID.
    private struct QueuedNoteImage: Codable, Sendable {
        let width: Int
        let height: Int
        var data: Data?
        var remote: NotebookImageAsset?
    }

    func queueNoteImage(_ data: Data, width: Int, height: Int, projectID: String) async throws -> NotebookImageAsset {
        guard let owner = privateRequestIdentity else { throw CancellationError() }
        let id = "local-" + UUID().uuidString.lowercased()
        try await ProjectHubOfflineCacheWorker.shared.store(QueuedNoteImage(width: width, height: height, data: data),
            in: projectHubOfflineCache, accountID: owner.accountID, projectID: projectID, scope: "queued-image:" + id)
        guard owner == privateRequestIdentity else { throw CancellationError() }
        return NotebookImageAsset(projectID: projectID, assetID: id, url: "permitext-notebook-asset:" + id,
            storageProvider: "local", contentType: "image/jpeg", size: data.count, width: width, height: height,
            uploadedAt: "")
    }

    private func resolveNoteUploads(_ blocks: [NotebookBlock], projectID: String,
                                    owner: NativePrivateRequestIdentity) async throws -> [NotebookBlock] {
        var result = blocks
        for index in blocks.indices {
            let block = blocks[index]
            if !block.children.isEmpty {
                result[index].children = try await resolveNoteUploads(block.children, projectID: projectID, owner: owner)
            }
            guard let url = block.props.url, url.hasPrefix("permitext-notebook-asset:local-") else { continue }
            let scope = "queued-image:" + url.dropFirst("permitext-notebook-asset:".count)
            let worker = ProjectHubOfflineCacheWorker.shared
            guard var image = try await worker.load(QueuedNoteImage.self, from: projectHubOfflineCache,
                accountID: owner.accountID, projectID: projectID, scope: scope)?.value,
                owner == privateRequestIdentity else { throw URLError(.fileDoesNotExist) }
            if let data = image.data, image.remote == nil {
                guard isNetworkAvailable else { throw URLError(.notConnectedToInternet) }
                let remote = try await uploadNotebookAsset(projectID: projectID, data: data, contentType: "image/jpeg",
                                                           width: image.width, height: image.height)
                guard owner == privateRequestIdentity, remote.projectID == projectID else { throw CancellationError() }
                try await worker.store(data, in: projectHubOfflineCache, accountID: owner.accountID, projectID: projectID,
                                       scope: "note-image:" + remote.assetID)
                image.remote = remote
                image.data = nil
                try await worker.store(image, in: projectHubOfflineCache, accountID: owner.accountID,
                                       projectID: projectID, scope: scope)
            }
            guard let remote = image.remote else { throw URLError(.fileDoesNotExist) }
            result[index].props.url = remote.url
        }
        return result
    }

    func saveNotebookCard(
        projectID: String,
        cardID: String?,
        expectedVersion: Int,
        title: String,
        document: NotebookDocument,
        evidenceLinks: [NotebookEvidenceLink],
        clientMutationID: String? = nil,
        openQuestions: [NotebookQuestion]? = nil,
        editedAtMS: Int64? = nil,
        cardType: String = "finding"
    ) async throws -> NotebookCard {
        guard let owner = privateRequestIdentity else { throw ProjectHubLoadError.signInRequired }
        var resolved = document
        resolved.document = try await resolveNoteUploads(document.document, projectID: projectID, owner: owner)
        guard owner == privateRequestIdentity else { throw CancellationError() }
        let payload = resolved
        return try await performPrivateAccountRequest { account in
            try await accountBackendClient.saveNotebookCard(
                account: account,
                projectID: projectID,
                cardID: cardID,
                expectedVersion: expectedVersion,
                title: title,
                document: payload,
                evidenceLinks: evidenceLinks,
                clientMutationID: clientMutationID,
                openQuestions: openQuestions,
                editedAtMS: editedAtMS,
                cardType: cardType
            )
        }
    }

    func deleteNotebookCard(projectID: String, cardID: String, expectedVersion: Int, recoverable: Bool? = nil) async throws {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.deleteNotebookCard(
                account: account,
                projectID: projectID,
                cardID: cardID,
                expectedVersion: expectedVersion,
                recoverable: recoverable
            )
        }
    }

    func uploadNotebookAsset(
        projectID: String,
        data: Data,
        contentType: String,
        width: Int?,
        height: Int?
    ) async throws -> NotebookImageAsset {
        try await performPrivateAccountRequest { account in
            try await accountBackendClient.uploadNotebookAsset(
                account: account,
                projectID: projectID,
                data: data,
                contentType: contentType,
                width: width,
                height: height
            )
        }
    }

    func notebookAsset(projectID: String, assetID: String) async throws -> Data {
        let identity = privateRequestIdentity
        if assetID.hasPrefix("local-"), let identity {
            guard let queued = try await ProjectHubOfflineCacheWorker.shared.load(QueuedNoteImage.self,
                from: projectHubOfflineCache, accountID: identity.accountID, projectID: projectID,
                scope: "queued-image:" + assetID)?.value, identity == privateRequestIdentity else {
                throw URLError(.fileDoesNotExist)
            }
            if let data = queued.data { return data }
            guard let remote = queued.remote, !remote.assetID.hasPrefix("local-") else { throw URLError(.fileDoesNotExist) }
            return try await notebookAsset(projectID: projectID, assetID: remote.assetID)
        }
        let scope = "note-image:\(assetID)"
        if let identity, let saved = try? await ProjectHubOfflineCacheWorker.shared.load(Data.self,
            from: projectHubOfflineCache, accountID: identity.accountID, projectID: projectID, scope: scope),
           identity == privateRequestIdentity { return saved.value }
        let data = try await performPrivateAccountRequest { account in
            try await accountBackendClient.notebookAsset(account: account, projectID: projectID, assetID: assetID)
        }
        guard let identity, identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
        try? await ProjectHubOfflineCacheWorker.shared.store(data, in: projectHubOfflineCache,
            accountID: identity.accountID, projectID: projectID, scope: scope)
        guard identity == privateRequestIdentity else { throw CancellationError() }
        return data
    }
    func bookmarks(inFolder folderID: Int64) -> [BookmarkedSection] {
        projectBookmarksByFolderID[folderID] ?? []
    }

    func bookmarkCount(inFolder folderID: Int64) -> Int {
        projectEvidenceRecordCountByFolderID[folderID] ?? bookmarks(inFolder: folderID).count
    }

    func projectHubSnapshot(folderID: Int64) async throws -> ProjectHubSnapshot {
        guard let folder = folder(id: folderID) else {
            throw ProjectHubLoadError.projectUnavailable
        }
        guard let signedInAccount else {
            throw ProjectHubLoadError.signInRequired
        }
        let projectID = UserContentProjectIdentity.stable(
            folder.clientID,
            userID: signedInAccount.appUserID
        ) ?? folder.clientID
        let identity = privateRequestIdentity
        do {
            let snapshot = try await accountBackendClient.projectHub(
                account: signedInAccount,
                projectID: projectID
            )
            guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
            try? await ProjectHubOfflineCacheWorker.shared.store(
                snapshot, in: projectHubOfflineCache,
                accountID: signedInAccount.appUserID,
                projectID: projectID,
                scope: ProjectHubSnapshot.personalCacheScope
            )
            guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
            return snapshot
        } catch {
            guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
            if NativePrivateCachePolicy.requiresInvalidation(after: error) {
                try? await ProjectHubOfflineCacheWorker.shared.removeProject(
                    from: projectHubOfflineCache, accountID: signedInAccount.appUserID, projectID: projectID
                )
                guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
            }
            guard NativePrivateCachePolicy.permitsOfflineFallback(after: error) else { throw error }
            let cached = try? await ProjectHubOfflineCacheWorker.shared.load(
                ProjectHubSnapshot.self, from: projectHubOfflineCache,
                accountID: signedInAccount.appUserID,
                projectID: projectID,
                scope: ProjectHubSnapshot.personalCacheScope
            )
            guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
            if let cached {
                return cached.value.cachedCopy(at: cached.cachedAt)
            }
            throw error
        }
    }

    func refreshOrganizations() async {
        guard let signedInAccount else {
            organizations = []
            return
        }
        guard !isOrganizationWorkspaceLoading else { return }
        isOrganizationWorkspaceLoading = true
        defer { isOrganizationWorkspaceLoading = false }
        let identity = privateRequestIdentity
        do {
            let loaded = try await accountBackendClient.organizations(account: signedInAccount)
            guard identity == privateRequestIdentity, !Task.isCancelled else { return }
            organizations = loaded
        } catch {
            guard identity == privateRequestIdentity, !Task.isCancelled else { return }
            if handleBackendSessionFailureIfNeeded(error) { return }
            statusMessage = error.localizedDescription
        }
    }

    func acceptPendingOrganizationInvitation() async {
        guard let signedInAccount,
              let invitationToken = pendingOrganizationInvitationToken,
              !invitationToken.isEmpty else {
            statusMessage = signedInAccount == nil
                ? "Sign in before accepting the firm invitation."
                : "This firm invitation is no longer available."
            return
        }
        guard !isOrganizationWorkspaceLoading else { return }
        isOrganizationWorkspaceLoading = true
        defer { isOrganizationWorkspaceLoading = false }
        do {
            let organization = try await accountBackendClient.acceptOrganizationInvitation(
                account: signedInAccount,
                invitationToken: invitationToken
            )
            pendingOrganizationInvitationToken = nil
            organizations = try await accountBackendClient.organizations(account: signedInAccount)
            statusMessage = "Access added to \(organization.name)."
        } catch {
            if handleBackendSessionFailureIfNeeded(error) { return }
            statusMessage = error.localizedDescription
        }
    }

    func organizationProjectSnapshot(
        projectID: String
    ) async throws -> BackendOrganizationProjectSnapshotResponse {
        guard let signedInAccount else {
            throw ProjectHubLoadError.signInRequired
        }
        let identity = privateRequestIdentity
        do {
            let snapshot = try await accountBackendClient.organizationProjectSnapshot(
                account: signedInAccount,
                projectID: projectID
            )
            guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
            try? await ProjectHubOfflineCacheWorker.shared.store(
                snapshot, in: projectHubOfflineCache,
                accountID: signedInAccount.appUserID,
                projectID: projectID,
                scope: "organization"
            )
            guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
            return snapshot
        } catch {
            guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
            if NativePrivateCachePolicy.requiresInvalidation(after: error) {
                try? await ProjectHubOfflineCacheWorker.shared.removeProject(
                    from: projectHubOfflineCache, accountID: signedInAccount.appUserID, projectID: projectID
                )
                guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
            }
            guard NativePrivateCachePolicy.permitsOfflineFallback(after: error) else { throw error }
            let cached = try? await ProjectHubOfflineCacheWorker.shared.load(
                BackendOrganizationProjectSnapshotResponse.self, from: projectHubOfflineCache,
                accountID: signedInAccount.appUserID,
                projectID: projectID,
                scope: "organization"
            )
            guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
            if let cached {
                var snapshot = cached.value
                snapshot.cachedAt = cached.cachedAt
                return snapshot
            }
            throw error
        }
    }

    func organizationProjectReportURL(
        projectID: String,
        projectName: String,
        file: ProjectReportFile
    ) async throws -> URL {
        guard let signedInAccount else {
            throw ProjectHubLoadError.signInRequired
        }
        let identity = privateRequestIdentity
        let data = try await accountBackendClient.projectReportFile(
            account: signedInAccount,
            projectID: projectID,
            generatedReportID: file.generatedReportID
        )
        return try await prepareProjectReportPDF(data, title: projectName, version: file.reportVersion,
                                                 expectedHash: file.contentHash, identity: identity)
    }

    private func prepareProjectReportPDF(_ data: Data, title: String, version: Int, expectedHash: String? = nil,
                                         identity: NativePrivateRequestIdentity?) async throws -> URL {
        guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
        let url = try await Task.detached(priority: .userInitiated) {
            if let expectedHash {
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                guard digest == expectedHash else { throw URLError(.cannotDecodeContentData) }
            }
            return try Self.writeProjectReportPDF(data, title: title, version: version)
        }.value
        guard identity == privateRequestIdentity, !Task.isCancelled else {
            removeTemporaryPDF(url)
            throw CancellationError()
        }
        return url
    }

    private nonisolated static func writeProjectReportPDF(_ data: Data, title: String, version: Int) throws -> URL {
        let safeName = title
            .replacingOccurrences(
                of: #"[^a-zA-Z0-9]+"#,
                with: "-",
                options: .regularExpression
            )
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let fileName = safeName.isEmpty ? "per-codes-Project-Report" : String(safeName.prefix(80))
        // Each open owns its file, even when the same version is opened again
        // while the previous preview is finishing its dismissal.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("per-codes-report-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(fileName)-v\(version).pdf")
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        return url
    }

    func projectReportPDF(manifestID: String, expectedProjectID: String? = nil) async throws -> URL {
        guard let signedInAccount else {
            throw ProjectHubLoadError.signInRequired
        }
        let identity = privateRequestIdentity
        let scope = "issued-report:\(manifestID)"
        let account = signedInAccount.appUserID
        let worker = ProjectHubOfflineCacheWorker.shared
        do {
            let (url, title, version) = try await fetchProjectReportPDF(manifestID: manifestID, expectedProjectID: expectedProjectID)
            if let project = expectedProjectID, identity == privateRequestIdentity {
                let cache = projectHubOfflineCache
                try? await worker.storePDF(url, title: title, version: version, in: cache, accountID: account, projectID: project, scope: scope)
            }
            guard identity == privateRequestIdentity, !Task.isCancelled else {
                removeTemporaryPDF(url)
                throw CancellationError()
            }
            return url
        } catch {
            guard let project = expectedProjectID, identity == privateRequestIdentity else { throw error }
            if NativePrivateCachePolicy.requiresInvalidation(after: error) {
                try? projectHubOfflineCache.remove(accountID: account, projectID: project, scope: scope)
            }
            guard NativePrivateCachePolicy.isConnectionFailure(after: error),
                  let pdf = try? await worker.load(ProjectHubOfflineCacheWorker.ReportCopy.self, from: projectHubOfflineCache, accountID: account,
                      projectID: project, scope: scope) else { throw error }
            return try await prepareProjectReportPDF(pdf.value.data, title: pdf.value.title, version: pdf.value.version, identity: identity)
        }
    }

    private func fetchProjectReportPDF(manifestID: String, expectedProjectID: String?) async throws -> (URL, String, Int) {
        guard let signedInAccount else { throw ProjectHubLoadError.signInRequired }
        let identity = privateRequestIdentity
        let snapshot = try await accountBackendClient.projectReportExportSnapshot(
            account: signedInAccount,
            manifestID: manifestID
        )
        guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
        let manifest = snapshot.manifest
        guard manifest.id == manifestID,
              expectedProjectID == nil || manifest.project.id == expectedProjectID else {
            throw ProjectHubLoadError.projectUnavailable
        }
        // An issued web PDF is already the fixed, richly formatted report.
        // Export its verified bytes instead of rebuilding a text-only copy on
        // the phone and losing its tables, figures, links and Note formatting.
        let storedPDFs = (snapshot.files ?? []).filter { $0.contentType == "application/pdf" }
        if let file = storedPDFs.first(where: { $0.format == "web-pdf" }) ?? storedPDFs.first {
            let url = try await organizationProjectReportURL(
                projectID: manifest.project.id, projectName: manifest.title, file: file)
            guard identity == privateRequestIdentity, !Task.isCancelled else {
                removeTemporaryPDF(url)
                throw CancellationError()
            }
            return (url, manifest.title, manifest.reportVersion)
        }
        let data = try await accountBackendClient.renderProjectReportPDF(account: signedInAccount, manifestID: manifest.id)
        guard identity == privateRequestIdentity, !Task.isCancelled else { throw CancellationError() }
        let url = try await prepareProjectReportPDF(data, title: manifest.title, version: manifest.reportVersion,
                                                    identity: identity)
        return (url, manifest.title, manifest.reportVersion)
    }

    private func denyIfNeeded(_ decision: EntitlementDecision) -> Bool {
        switch decision {
        case .allowed:
            return false
        case .denied(let requirement):
            if deferUnconfirmedEntitlementPrompt() { return true }
            entitlementPrompt = requirement
            statusMessage = requirement.message
            return true
        }
    }

    func cancelPendingProAction() {
        pendingProjectIntent = nil
        pendingProSave = nil
        entitlementPrompt = nil
    }

    func dismissEntitlementPrompt() {
        entitlementPrompt = nil
    }

    var upgradeCallToActionTitle: String {
        permitextUpgradeCallToActionTitle(
            isStoreKitTestProActive: isStoreKitTestProActive,
            currentPlan: currentPlan,
            proProductDisplayPrice: proProductDisplayPrice,
            isStoreKitBusy: isStoreKitBusy
        )
    }

    var isStoreKitTestProActive: Bool {
        isStoreKitTestTransaction && !hasActiveBackendProEntitlement
    }

    var isStoreKitTestTransaction: Bool {
        guard currentPlan == .pro, accountAuthorizedStoreKitPlan == .pro else { return false }
        switch storeKitTransactionEnvironment?.lowercased() {
        case "xcode", "sandbox":
            return true
        default:
            return false
        }
    }

    var isStoreKitTestBackendLinked: Bool {
        isStoreKitTestTransaction && hasActiveBackendProEntitlement
    }

    var planBillingLabel: String {
        guard isStoreKitTestTransaction else { return currentEntitlementSource.label }
        switch storeKitTransactionEnvironment?.lowercased() {
        case "xcode":
            return "Apple subscription (Xcode test)"
        case "sandbox":
            return "Apple subscription (Sandbox/TestFlight)"
        default:
            return "Apple subscription (test)"
        }
    }

    var canRequestAppleRefund: Bool {
        currentPlan == .pro && accountAuthorizedStoreKitPlan == .pro
    }

    var hasProjectAccess: Bool {
        hasCapability(.projects)
    }

    var defersEntitlementPresentation: Bool {
        let owner = sharedAccountLibrary ?? self
        return owner.signedInAccount != nil && owner.currentPlan != .pro && owner.initialEntitlementPresentation != .resolved
    }

    private func deferUnconfirmedEntitlementPrompt() -> Bool {
        guard defersEntitlementPresentation else { return false }
        let owner = sharedAccountLibrary ?? self
        owner.statusMessage = owner.initialEntitlementPresentation == .checking
            ? "Checking your plan…" : "Your plan could not be checked. Open Account to retry."
        return true
    }

    func retryInitialEntitlementCheck() async {
        if let sharedAccountLibrary { await sharedAccountLibrary.retryInitialEntitlementCheck(); return }
        guard signedInAccount != nil, !isAccountBusy else { return }
        let identity = privateRequestIdentity
        if currentPlan != .pro { initialEntitlementPresentation = .checking }
        await pullRemoteUserContentIfPossible(skipIfUnchanged: false)
        finishUnconfirmedEntitlementCheck(for: identity)
    }

    private func finishUnconfirmedEntitlementCheck(for identity: NativePrivateRequestIdentity?) {
        guard identity != nil, identity == privateRequestIdentity,
              currentPlan != .pro, initialEntitlementPresentation == .checking else { return }
        if initialBackendEntitlementResolved && initialStoreKitPresentationRequestID != nil { return }
        initialEntitlementPresentation = .unavailable
    }

    var hasResearchAccess: Bool {
        hasCapability(.research)
    }

    var researchTurnAllowanceSummary: String {
        guard let researchTurnAllowance else { return "100 turns included monthly" }
        let included = researchTurnAllowance.includedRemaining
        let purchased = researchTurnAllowance.purchasedRemaining
        if researchTurnAllowance.totalRemaining == nil {
            return "\(included) included turns remain this month. Continued access is available."
        }
        if purchased > 0 {
            return "\(included) included + \(purchased) additional"
        }
        return "\(included) included turns remain this month."
    }

    var availableResearchTurnPacks: [ResearchTurnPack] {
        guard let researchTurnAllowance,
              researchTurnAllowance.paidContinuationEnabled,
              researchTurnAllowance.canBuyMore else { return [] }
        return researchTurnAllowance.packs.filter { pack in
            guard let productID = pack.appleProductID else { return false }
            return researchTurnProductDisplayPrices[productID] != nil
        }
    }

    func researchTurnDisplayPrice(for pack: ResearchTurnPack) -> String? {
        pack.appleProductID.flatMap { researchTurnProductDisplayPrices[$0] }
    }

    func hasCapability(_ capability: PermitextCapabilityID) -> Bool {
        // A stale server capability contract cannot restore retired Free allowances.
        if [.savedWork, .notes, .projects, .notebook, .professionalExports, .offlineAccess, .research].contains(capability),
           currentPlan != .pro { return false }
        if [.savedWork, .notes].contains(capability) { return currentPlan == .pro }
        if capability == .research, accountAuthorizedStoreKitPlan == .pro {
            return true
        }
        if accountAuthorizedStoreKitPlan == .pro,
           [.projects, .notebook, .professionalExports, .offlineAccess].contains(capability) {
            return true
        }
        if let currentCapabilityContract {
            return currentCapabilityContract.enables(capability)
        }
        switch capability {
        case .savedWork, .notes:
            return currentPlan == .pro
        case .projects, .notebook, .professionalExports, .offlineAccess:
            return currentPlan == .pro
        case .research:
            return entitlementService.currentEntitlement.grantsResearch()
        case .evidenceDiscovery, .collaboration, .organizationAdministration:
            return false
        }
    }

    private func preservePendingProSave(sectionID: Int64) {
        guard let selectedVersion else { return }
        let owner = sharedAccountLibrary ?? self
        owner.pendingProjectIntent = nil
        owner.pendingProSave = PendingProSaveIntent(sectionID: sectionID,
            codeVersion: selectedVersion.codeVersion, accountID: signedInAccount?.appUserID,
            expiresAt: Date().addingTimeInterval(7200))
    }

    private func resumePendingProSave() {
        guard ownsAccountSync, !isProSubscriptionStorePresented, let pending = pendingProSave else { return }
        guard pending.expiresAt > Date() else { pendingProSave = nil; return }
        guard currentPlan == .pro, signedInAccount != nil,
              pending.permits(accountID: signedInAccount?.appUserID) else { return }
        projectSaveRequest = ProjectSaveRequest(accountID: signedInAccount?.appUserID,
            codeVersion: pending.codeVersion, sectionID: pending.sectionID, blockID: "", noteBody: nil)
        pendingProSave = nil
    }

    @discardableResult
    func requireSavedWorkAccess() -> Bool {
        guard !hasCapability(.savedWork) else { return true }
        guard !deferUnconfirmedEntitlementPrompt() else { return false }
        let requirement = EntitlementRequirement(
            feature: .unlimitedSavedItems, requiredPlan: .pro,
            message: "Upgrade to Pro to save sections and organize your work. Existing saved work is preserved."
        )
        entitlementPrompt = requirement
        statusMessage = requirement.message
        return false
    }

    @discardableResult
    func requireProjectAccess() -> Bool {
        guard !hasCapability(.projects) else { return true }
        guard !deferUnconfirmedEntitlementPrompt() else { return false }
        let requirement = EntitlementRequirement(
            feature: .unlimitedProjects,
            requiredPlan: .pro,
            message: "Upgrade to Pro to create and manage projects."
        )
        entitlementPrompt = requirement
        statusMessage = requirement.message
        return false
    }

    func showUpgradePlaceholder() {
        guard !deferUnconfirmedEntitlementPrompt() else { return }
        entitlementPrompt = EntitlementRequirement(
            feature: .unlimitedSavedItems,
            requiredPlan: .pro,
            message: permitextProfessionalWorkspaceRequirementMessage()
        )
    }

    func refreshStoreKitEntitlements(reservedPresentationRequestID: UUID? = nil) async {
        let identity = privateRequestIdentity
        let presentationRequestID: UUID?
        if let reservedPresentationRequestID,
           initialStoreKitPresentationRequestID == reservedPresentationRequestID {
            presentationRequestID = reservedPresentationRequestID
        } else {
            presentationRequestID = defersEntitlementPresentation && initialStoreKitPresentationRequestID == nil ? UUID() : nil
        }
        if let presentationRequestID { initialStoreKitPresentationRequestID = presentationRequestID }
        // Product metadata or StoreKit diagnostics can stall. Keep an unknown
        // plan neutral, but replace the spinner with retry guidance after 10s.
        let presentationTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, let self, let presentationRequestID,
                  self.privateRequestIdentity == identity,
                  self.initialStoreKitPresentationRequestID == presentationRequestID else { return }
            self.initialEntitlementPresentation = self.initialEntitlementPresentation.afterStoreKitTimeout(
                requestID: presentationRequestID, currentRequestID: &self.initialStoreKitPresentationRequestID)
        }
        defer { presentationTimeout.cancel() }
        let snapshot = await storeKitSubscriptionService.snapshot()
        guard identity == privateRequestIdentity else { return }
        _ = await authorizeStoreKitSnapshot(snapshot, allowsNewTestBinding: false)
        guard identity == privateRequestIdentity else { return }
        if let presentationRequestID, initialStoreKitPresentationRequestID == presentationRequestID {
            initialStoreKitPresentationRequestID = nil
            if initialBackendEntitlementResolved { initialEntitlementPresentation = .resolved }
        }
        await refreshResearchTurnAllowance(recoverUnfinishedPurchases: true, showsErrors: false)
    }

    func startStoreKitTransactionObservation() {
        if storeKitUpdatesTask == nil {
            let service = storeKitSubscriptionService
            storeKitUpdatesTask = Task { [weak self] in
                let updates = await service.transactionUpdates()
                for await snapshot in updates {
                    _ = await self?.authorizeStoreKitSnapshot(snapshot, allowsNewTestBinding: false)
                }
            }
        }
        if researchTurnStoreKitUpdatesTask == nil {
            let service = storeKitResearchTurnService
            researchTurnStoreKitUpdatesTask = Task { [weak self] in
                let updates = await service.transactionUpdates()
                for await purchase in updates {
                    await self?.processResearchTurnPurchase(purchase, source: "Apple")
                }
            }
        }
    }

    func requestProSubscriptionStore(clerk: Clerk? = nil, showsErrorAlert: Bool = true) async {
        guard await requireSignedInBillingAccount(clerk: clerk, then: .purchasePro) else { return }
        guard currentPlan != .pro else {
            resumeProjectAfterUpgrade()
            statusMessage = "Pro is already active for this per codes account."
            return
        }
        guard !isStoreKitBusy else { return }
        storeKitOperationMessage = nil
        isStoreKitBusy = true
        defer { isStoreKitBusy = false }

        do {
            let policyConfiguration = try await accountBackendClient.currentPolicies()
            guard policyConfiguration.configured,
                  policyConfiguration.versions != nil,
                  policyConfiguration.documents != nil
            else {
                throw PurchasePolicyError.unavailable
            }
            currentPolicyConfiguration = policyConfiguration
            let product = try await storeKitSubscriptionService.proProductForPurchase(refresh: true)
            proProductDisplayPrice = product.displayPrice
            Self.storeKitPurchaseLogger.info("Presenting Apple's native subscription store.")
            isProSubscriptionStorePresented = true
        } catch {
            statusMessage = error.localizedDescription
            storeKitOperationMessage = error.localizedDescription
            if showsErrorAlert {
                entitlementPrompt = EntitlementRequirement(
                    feature: .unlimitedSavedItems,
                    requiredPlan: .pro,
                    message: error.localizedDescription
                )
            }
        }
    }

    func purchasePro(
        using purchaseAction: PurchaseAction,
        acceptedPolicyVersions: BackendPolicyVersions?
    ) async {
        guard let purchasingAccount = signedInAccount else {
            statusMessage = "Sign in or create a per codes account before purchasing Pro."
            storeKitOperationMessage = statusMessage
            return
        }
        guard let acceptedPolicyVersions else {
            statusMessage = PurchasePolicyError.acceptanceRequired.localizedDescription
            storeKitOperationMessage = statusMessage
            return
        }
        guard !isStoreKitBusy else { return }
        isStoreKitBusy = true
        defer { isStoreKitBusy = false }

        do {
            storeKitOperationMessage = "Preparing the App Store purchase..."
            let preflightSnapshot = try await storeKitSubscriptionService.prepareForPurchase()
            let preflightAuthorized = await authorizeStoreKitSnapshot(
                preflightSnapshot,
                allowsNewTestBinding: false
            )
            if currentPlan == .pro {
                isProSubscriptionStorePresented = false
                statusMessage = isStoreKitTestProActive
                    ? "Pro (Test) is already active on this device."
                    : "Pro is already active."
                storeKitOperationMessage = statusMessage
                return
            }
            if preflightSnapshot.plan == .pro, !preflightAuthorized {
                // An active Apple transaction exists, but this account has not
                // established ownership. Starting another purchase risks a
                // duplicate charge; explicit Restore is the recovery path.
                return
            }

            storeKitOperationMessage = "Confirming your policy acceptance..."
            _ = try await accountBackendClient.recordPolicyAcceptance(
                account: purchasingAccount,
                versions: acceptedPolicyVersions,
                platform: "ios",
                clientRelease: policyAcceptanceClientRelease
            )

            var product = try await storeKitSubscriptionService.proProductForPurchase(refresh: true)
            let appAccountToken = try await accountBackendClient.appleBillingAccountToken(account: purchasingAccount)
            for attempt in 1...2 {
                storeKitOperationMessage = attempt == 1
                    ? "Waiting for Apple to open the purchase confirmation..."
                    : "Refreshing the App Store purchase session..."
                Self.storeKitPurchaseLogger.info(
                    "Starting native StoreKit purchase attempt \(attempt, privacy: .public) for product \(product.id, privacy: .public)."
                )

                guard signedInAccount?.appUserID == purchasingAccount.appUserID else {
                    throw CancellationError()
                }
                guard isProSubscriptionStorePresented else { return }
                if currentPlan == .pro {
                    isProSubscriptionStorePresented = false
                    statusMessage = isStoreKitTestProActive
                        ? "Pro (Test) is already active on this device."
                        : "Pro is already active."
                    storeKitOperationMessage = statusMessage
                    return
                }
                let purchaseResult = try await purchaseAction(
                    product,
                    options: [.appAccountToken(appAccountToken)]
                )
                switch purchaseResult {
                case .success:
                    let snapshot = try await storeKitSubscriptionService.snapshot(after: purchaseResult)
                    guard signedInAccount?.appUserID == purchasingAccount.appUserID else {
                        throw CancellationError()
                    }
                    let authorized = await authorizeStoreKitSnapshot(
                        snapshot,
                        allowsNewTestBinding: true,
                        purchaseToken: appAccountToken
                    )
                    if authorized, currentPlan == .pro {
                        let purchasedSession = privateSessionID
                        await storeKitSubscriptionService.finishActiveProTransactions()
                        guard purchasedSession == privateSessionID, currentPlan == .pro else { return }
                        isProSubscriptionStorePresented = false
                        if isStoreKitTestProActive {
                            statusMessage = "Pro (Test) is active on this device."
                            storeKitOperationMessage = "Apple confirmed Pro (Test) on this device."
                        } else {
                            statusMessage = "Pro is active."
                            storeKitOperationMessage = "Apple confirmed your Pro subscription."
                        }
                        Self.storeKitPurchaseLogger.info("Native StoreKit purchase completed and verified.")
                        return
                    }

                    guard snapshot.plan != .pro else { return }
                    Self.storeKitPurchaseLogger.error(
                        "StoreKit returned an inactive transaction on attempt \(attempt, privacy: .public): \(snapshot.debugSummary, privacy: .public)"
                    )
                    guard attempt == 1 else {
                        let message = "Apple did not open a new purchase. No charge was made. The App Store returned an expired subscription instead of starting checkout."
                        statusMessage = message
                        storeKitOperationMessage = message
                        return
                    }

                    guard isProSubscriptionStorePresented else { return }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    guard isProSubscriptionStorePresented else { return }
                    let retryPreflightSnapshot = try await storeKitSubscriptionService.prepareForPurchase()
                    _ = await authorizeStoreKitSnapshot(
                        retryPreflightSnapshot,
                        allowsNewTestBinding: false
                    )
                    if currentPlan == .pro {
                        if retryPreflightSnapshot.plan == .pro {
                            await storeKitSubscriptionService.finishActiveProTransactions()
                        }
                        isProSubscriptionStorePresented = false
                        statusMessage = isStoreKitTestProActive
                            ? "Pro (Test) is active on this device."
                            : "Pro is active."
                        storeKitOperationMessage = statusMessage
                        return
                    }
                    if retryPreflightSnapshot.plan == .pro {
                        return
                    }
                    product = try await storeKitSubscriptionService.proProductForPurchase(refresh: true)

                case .userCancelled:
                    statusMessage = "Purchase cancelled."
                    storeKitOperationMessage = "Purchase canceled. You can try again or close this screen."
                    Self.storeKitPurchaseLogger.info("Native StoreKit purchase was cancelled by the user.")
                    return

                case .pending:
                    statusMessage = StoreKitSubscriptionServiceError.pendingApproval.localizedDescription
                    storeKitOperationMessage = StoreKitSubscriptionServiceError.pendingApproval.localizedDescription
                    Self.storeKitPurchaseLogger.info("Native StoreKit purchase is pending approval.")
                    return

                @unknown default:
                    statusMessage = StoreKitSubscriptionServiceError.unknownPurchaseResult.localizedDescription
                    storeKitOperationMessage = StoreKitSubscriptionServiceError.unknownPurchaseResult.localizedDescription
                    Self.storeKitPurchaseLogger.error("Native StoreKit returned an unknown purchase result.")
                    return
                }
            }
        } catch {
            let message = error.localizedDescription
            statusMessage = message
            storeKitOperationMessage = message
            Self.storeKitPurchaseLogger.error(
                "Native StoreKit purchase failed: \(message, privacy: .public)"
            )
        }
    }

    func dismissProSubscriptionStore() {
        if currentPlan != .pro { cancelPendingProAction() }
        isProSubscriptionStorePresented = false
    }

    private var policyAcceptanceClientRelease: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        return "ios-\(version)-\(build)"
    }

    func restorePurchases(clerk: Clerk? = nil) async {
        guard await requireSignedInBillingAccount(clerk: clerk, then: .restorePurchases) else { return }
        guard !isStoreKitBusy else { return }
        storeKitOperationMessage = nil
        isStoreKitBusy = true
        isStoreKitRestoreInProgress = true
        defer {
            isStoreKitBusy = false
            isStoreKitRestoreInProgress = false
        }

        do {
            let identity = privateRequestIdentity
            let snapshot = try await storeKitSubscriptionService.restorePurchases()
            guard identity == privateRequestIdentity else { return }
            let authorized = await authorizeStoreKitSnapshot(
                snapshot,
                allowsNewTestBinding: true
            )
            guard identity == privateRequestIdentity else { return }
            if authorized, currentPlan == .pro {
                await storeKitSubscriptionService.finishActiveProTransactions()
                guard identity == privateRequestIdentity else { return }
                resumePendingProSave()
                isProSubscriptionStorePresented = false
                if isStoreKitTestTransaction {
                    if isStoreKitTestBackendLinked {
                        statusMessage = "Pro (Test), including Assistant, was linked to this per codes staging account. No real charge was made."
                        storeKitOperationMessage = "Apple restored and linked Pro (Test) in isolated staging."
                    } else {
                        statusMessage = "Pro (Test), including Assistant, was restored on this device. Test purchases cannot activate production web access."
                        storeKitOperationMessage = "Apple restored Pro (Test) on this device."
                    }
                } else {
                    statusMessage = "Pro, including Assistant, was restored."
                    storeKitOperationMessage = "Your Pro access has been restored. You can continue where you left off."
                }
            } else if snapshot.plan != .pro {
                statusMessage = "No active Pro subscription found."
                storeKitOperationMessage = currentPlan == .pro
                    ? "Your per codes account already has Pro. No active Apple subscription was found, and your Pro access is unchanged."
                    : "No active Apple subscription was found. Check that you are using the App Store account used to subscribe. If you subscribed on the web, sign in to that per codes account."
            }
        } catch {
            let message = Self.restoreFailureMessage(for: error)
            statusMessage = message
            storeKitOperationMessage = message
        }
    }

    static func restoreFailureMessage(for error: Error) -> String {
        if error is CancellationError {
            return "Restore canceled. Your current access is unchanged."
        }
        if let storeError = error as? StoreKitError, case .userCancelled = storeError {
            return "Restore canceled. Your current access is unchanged."
        }
        let nsError = error as NSError
        if nsError.domain == SKErrorDomain, nsError.code == SKError.paymentCancelled.rawValue {
            return "Restore canceled. Your current access is unchanged."
        }
        return "Purchases could not be restored. Try Restore Purchases again. \(error.localizedDescription)"
    }

    func prepareAppleRefundRequest() async -> StoreKit.Transaction.ID? {
        guard canRequestAppleRefund else {
            let message = "Restore the active Apple subscription on this device before requesting a refund."
            statusMessage = message
            storeKitOperationMessage = message
            return nil
        }
        guard !isStoreKitBusy else { return nil }
        isStoreKitBusy = true
        defer { isStoreKitBusy = false }

        guard let transactionID = await storeKitSubscriptionService.activeProTransactionIDForRefund() else {
            let message = "Apple did not find an active Pro transaction on this device. Select Restore Purchases, then try again."
            statusMessage = message
            storeKitOperationMessage = message
            return nil
        }

        storeKitOperationMessage = "Choose the purchase and refund reason in Apple's secure form."
        return transactionID
    }

    func handleAppleRefundRequestStatus(_ status: StoreKit.Transaction.RefundRequestStatus) {
        switch status {
        case .success:
            let message = "Apple received the refund request. per codes will update access after Apple sends the result."
            statusMessage = message
            storeKitOperationMessage = message
        case .userCancelled:
            let message = "The Apple refund form was closed. No refund request was submitted."
            statusMessage = message
            storeKitOperationMessage = message
        @unknown default:
            let message = "Apple returned an unknown refund-request result. No per codes access change was made."
            statusMessage = message
            storeKitOperationMessage = message
        }
    }

    func handleAppleRefundRequestError(_ error: Error) {
        let message = "Apple could not start the refund request: \(error.localizedDescription)"
        statusMessage = message
        storeKitOperationMessage = message
    }

    func handleAppleRefundRequestPresentationFailure() {
        let message = "Apple's refund form could not open because per codes could not find the active app window. Close and reopen per codes, then try again."
        statusMessage = message
        storeKitOperationMessage = message
    }

    func refreshResearchTurnAllowance(
        recoverUnfinishedPurchases: Bool = false,
        showsErrors: Bool = false
    ) async {
        guard let account = signedInAccount, hasResearchAccess else {
            clearResearchTurnState()
            return
        }
        let identity = privateRequestIdentity
        do {
            let allowance = try await accountBackendClient.researchTurnAllowance(account: account)
            guard identity == privateRequestIdentity, !Task.isCancelled else { return }
            researchTurnAllowance = allowance
            let productIDs = allowance.packs.compactMap(\.appleProductID)
            let products = await storeKitResearchTurnService.products(for: productIDs)
            guard identity == privateRequestIdentity, !Task.isCancelled else { return }
            researchTurnProductDisplayPrices = Dictionary(
                uniqueKeysWithValues: products.map { ($0.id, $0.displayPrice) }
            )
            if recoverUnfinishedPurchases, allowance.paidContinuationEnabled {
                await recoverUnfinishedResearchTurnPurchases()
            }
        } catch {
            guard identity == privateRequestIdentity, !Task.isCancelled else { return }
            if showsErrors {
                researchTurnPurchaseMessage = "per codes could not load Assistant turns: \(error.localizedDescription)"
            }
        }
    }

    func purchaseResearchTurnPack(
        _ pack: ResearchTurnPack,
        using purchaseAction: PurchaseAction
    ) async {
        guard let account = signedInAccount else {
            researchTurnPurchaseMessage = "Sign in to buy additional Assistant turns."
            return
        }
        guard currentPlan == .pro, hasResearchAccess else {
            researchTurnPurchaseMessage = "Assistant turn packs require an active Pro plan."
            return
        }
        guard let productID = pack.appleProductID, !productID.isEmpty else {
            researchTurnPurchaseMessage = "This Assistant turn pack is not available from Apple yet."
            return
        }
        guard !isResearchTurnPurchaseBusy else { return }
        isResearchTurnPurchaseBusy = true
        researchTurnPurchaseMessage = nil
        defer { isResearchTurnPurchaseBusy = false }

        do {
            async let accountToken = accountBackendClient.appleBillingAccountToken(account: account)
            async let product = storeKitResearchTurnService.product(for: productID)
            let (resolvedAccountToken, resolvedProduct) = try await (accountToken, product)
            guard signedInAccount?.appUserID == account.appUserID else {
                throw CancellationError()
            }
            let result = try await purchaseAction(
                resolvedProduct,
                options: [.appAccountToken(resolvedAccountToken)]
            )
            guard let purchase = try await storeKitResearchTurnService.purchase(after: result) else {
                researchTurnPurchaseMessage = "Purchase cancelled."
                return
            }
            await processResearchTurnPurchase(purchase, source: "Apple")
        } catch is CancellationError {
            return
        } catch {
            researchTurnPurchaseMessage = error.localizedDescription
        }
    }

    private func recoverUnfinishedResearchTurnPurchases() async {
        let purchases = await storeKitResearchTurnService.unfinishedPurchases()
        for purchase in purchases {
            await processResearchTurnPurchase(purchase, source: "Recovered Apple purchase")
        }
    }

    private func processResearchTurnPurchase(
        _ purchase: StoreKitResearchTurnPurchase,
        source: String
    ) async {
        guard let account = signedInAccount else { return }
        let allowedProductIDs = Set(researchTurnAllowance?.packs.compactMap(\.appleProductID) ?? [])
        guard allowedProductIDs.contains(purchase.transaction.productID) else { return }
        do {
            let response = try await accountBackendClient.verifyAppleResearchTurnPurchase(
                account: account,
                productID: purchase.transaction.productID,
                signedTransactionInfo: purchase.signedTransactionInfo
            )
            guard signedInAccount?.appUserID == account.appUserID else {
                throw CancellationError()
            }
            guard response.credited == true || response.replayed == true,
                  let usage = response.usage else {
                throw StoreKitResearchTurnServiceError.unverifiedTransaction
            }
            researchTurnAllowance = usage
            await storeKitResearchTurnService.finish(purchase)
            researchTurnPurchaseMessage = response.credited == true
                ? "\(source) added Assistant turns to your per codes account."
                : "\(source) was already added to your per codes account."
        } catch is CancellationError {
            return
        } catch {
            if let backendError = error as? PermitextBackendHTTPError,
               backendError.statusCode == 409,
               backendError.serverCode == "RESEARCH_PURCHASE_ALREADY_LINKED" {
                // The verified purchase was already fulfilled for another
                // per codes account. Do not leave it permanently in StoreKit's
                // unfinished queue, but never grant access to this account.
                await storeKitResearchTurnService.finish(purchase)
                researchTurnPurchaseMessage = "This Apple purchase is already linked to another per codes account. Sign in to that account to use the turns."
                return
            }
            researchTurnPurchaseMessage = "Apple confirmed the purchase, but per codes could not add the turns yet: \(error.localizedDescription)"
        }
    }

    private func clearResearchTurnState() {
        researchTurnAllowance = nil
        researchTurnProductDisplayPrices = [:]
        researchTurnPurchaseMessage = nil
        isResearchTurnPurchaseBusy = false
    }

    private func requireSignedInBillingAccount(
        clerk: Clerk?,
        then action: PostClerkAuthenticationAction
    ) async -> Bool {
        if signedInAccount != nil { return true }
        guard let clerk else {
            statusMessage = "Sign in or create a per codes account before purchasing or restoring Pro."
            return false
        }

        requestClerkAuthentication(then: action)
        statusMessage = "Sign in or create a per codes account to continue."
        _ = clerk
        return false
    }

    func handleAppleSignIn(result: Result<ASAuthorization, Error>) async {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                statusMessage = "Sign in with Apple did not return an Apple ID credential."
                return
            }
            let displayName = [credential.fullName?.givenName, credential.fullName?.familyName]
                .compactMap { $0 }
                .joined(separator: " ")
            let identityToken = credential.identityToken.flatMap { String(data: $0, encoding: .utf8) }
            let authorizationCode = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
            do {
                let backendRecord = try await accountBackendClient.signIn(
                    credential: AccountSignInCredential(
                        provider: .apple,
                        providerUserID: credential.user,
                        displayName: displayName.isEmpty ? nil : displayName,
                        signedInAt: Date(),
                        email: credential.email,
                        identityToken: identityToken,
                        authorizationCode: authorizationCode
                    ),
                    linkFrom: nil
                )
                await completeBackendSignIn(backendRecord)
            } catch {
                statusMessage = error.localizedDescription
            }
        case .failure(let error):
            statusMessage = error.localizedDescription
        }
    }

    func requestClerkAuthentication(createAccount: Bool = false, presentationOwnerID: UUID? = nil) {
        requestClerkAuthentication(then: .none, createAccount: createAccount, presentationOwnerID: presentationOwnerID)
    }

    var hasPendingPlanChoice: Bool {
        guard let userID = signedInAccount?.appUserID else { return false }
        return pendingPlanChoiceAccountID == userID
    }

    func offerNewAccountPlanChoice(accountID: String) {
        pendingPlanChoiceAccountID = accountID
        preferencesDefaults.set(accountID, forKey: Self.pendingPlanChoiceKey)
    }

    func finishNewAccountPlanChoice() {
        guard hasPendingPlanChoice else { return }
        pendingPlanChoiceAccountID = nil
        preferencesDefaults.removeObject(forKey: Self.pendingPlanChoiceKey)
    }

    func observeClerkSignUp(clerk: Clerk) async {
        for await event in clerk.auth.events {
            if case .signUpCompleted(let signUp) = event {
                newClerkSignUpSessionID = signUp.createdSessionId
            }
        }
    }

    func finishFirstUseAuthentication(clerk: Clerk) async {
        guard signedInAccount == nil, clerkAuthenticationAttemptID == nil,
              clerk.isAuthFlowComplete else { return }
        accountMutationGeneration &+= 1
        clerkAuthenticationAttemptID = UUID()
        await handleClerkAuthenticationFinished(clerk: clerk)
    }

    private func requestClerkAuthentication(
        then action: PostClerkAuthenticationAction,
        createAccount: Bool = false,
        presentationOwnerID: UUID? = nil
    ) {
        guard !isAccountBusy, !isStoreKitBusy else {
            statusMessage = "Finish the current account or App Store operation before changing accounts."
            return
        }
        accountMutationGeneration &+= 1
        clerkAuthenticationAttemptID = UUID()
        postClerkAuthenticationAction = action
        clerkCreatesAccount = createAccount
        isResumingClerkAuthenticationCallback = false
        accountAuthenticationMessage = nil
        clerkAuthenticationPresentationOwnerID = presentationOwnerID
        isClerkAuthenticationPresented = true
    }

    func handleClerkOpenURL(_ url: URL, clerk: Clerk?) async -> Bool {
        guard
            let clerk,
            ClerkCallbackRoutingPolicy.matches(
                url,
                configuredRedirectURL: clerk.options.redirectConfig.redirectUrl
            )
        else {
            return false
        }

        let createdCallbackAttempt = clerkAuthenticationAttemptID == nil
        if createdCallbackAttempt {
            accountMutationGeneration &+= 1
            clerkAuthenticationAttemptID = UUID()
            postClerkAuthenticationAction = .none
            accountAuthenticationMessage = "Finishing per codes sign-in..."
        }

        do {
            guard try await clerk.handle(url) else {
                if createdCallbackAttempt {
                    clerkAuthenticationAttemptID = nil
                    accountAuthenticationMessage = nil
                }
                return false
            }

            if clerk.session == nil {
                // A cold-open email-link sign-up can require another Clerk step.
                // Mount AuthView without clearing the callback continuation that
                // Clerk just restored from its durable PKCE state.
                isResumingClerkAuthenticationCallback = true
                isClerkAuthenticationPresented = true
            } else if createdCallbackAttempt {
                // A callback received without an existing authentication sheet
                // has no onDismiss completion owner. Existing sheet flows are
                // completed only by onDismiss so the backend exchange cannot
                // race with a second completion task.
                await handleClerkAuthenticationFinished(clerk: clerk)
            }
        } catch {
            if createdCallbackAttempt {
                clerkAuthenticationAttemptID = nil
                postClerkAuthenticationAction = .none
            }
            isResumingClerkAuthenticationCallback = false
            let message = Self.accountAuthenticationFailureMessage(for: error)
            accountAuthenticationMessage = message
            statusMessage = message
        }
        return true
    }

    func handleClerkAuthenticationFinished(clerk: Clerk?) async {
        clerkAuthenticationPresentationOwnerID = nil
        guard let authenticationAttemptID = clerkAuthenticationAttemptID else { return }
        defer { isResumingClerkAuthenticationCallback = false }
        guard let clerk, let session = clerk.session else {
            let pendingAction = postClerkAuthenticationAction
            postClerkAuthenticationAction = .none
            clerkAuthenticationAttemptID = nil
            cancelPendingProAction()
            if pendingAction != .none {
                statusMessage = "Sign-in was canceled. You can continue exploring."
            }
            return
        }

        // Account sync may be finishing as the OAuth sheet closes. Bound this
        // wait so a stalled sync can never hang sign-in or start a purchase
        // after the user has already retried.
        for _ in 0..<40 where isAccountBusy {
            guard !Task.isCancelled else { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard !isAccountBusy, authenticationAttemptID == clerkAuthenticationAttemptID else {
            statusMessage = "per codes is still finishing an account operation. Select sign in and try again."
            postClerkAuthenticationAction = .none
            clerkAuthenticationAttemptID = nil
            return
        }

        let pendingAction = postClerkAuthenticationAction
        postClerkAuthenticationAction = .none
        let inlineSignUpSession = clerk.client?.signUp?.createdSessionId
        let isNewAccount = session.id == newClerkSignUpSessionID || session.id == inlineSignUpSession

        do {
            // Every completed sign-in exchanges the fresh provider session, including
            // reauthentication of an existing Clerk account.
            isAccountBusy = true
            accountAuthenticationMessage = "Finishing per codes sign-in..."
            let sourceAccount = signedInAccount
            let expectedGeneration = accountMutationGeneration

            do {
                Self.accountAuthenticationLogger.info("Clerk native authentication returned an activated session.")
                try await completeClerkBackendSignIn(
                    session: session,
                    linkFrom: sourceAccount,
                    expectedAccountGeneration: expectedGeneration,
                    offersPlanChoice: isNewAccount && sourceAccount == nil && pendingAction == .none
                )
            } catch {
                let message = Self.accountAuthenticationFailureMessage(for: error)
                accountAuthenticationMessage = message
                statusMessage = message
                Self.accountAuthenticationLogger.error(
                    "Clerk native session reconciliation failed: \(String(describing: error), privacy: .public)"
                )
                isAccountBusy = false
                clerkAuthenticationAttemptID = nil
                return
            }
            isAccountBusy = false
        }
        if newClerkSignUpSessionID == session.id { newClerkSignUpSessionID = nil }
        clerkAuthenticationAttemptID = nil

        guard signedInAccount != nil else { return }
        switch pendingAction {
        case .none:
            break
        case .purchasePro:
            await requestProSubscriptionStore()
        case .restorePurchases:
            await restorePurchases()
        }
    }

    func reconcileClerkSessionIfNeeded(clerk: Clerk?) async {
        // Identity cleanup may still need the Clerk session after backend deletion.
        guard !completingAccountDeletion,
              signedInAccount == nil,
              !isAccountBusy,
              !isFirstUseAuthenticationPresented,
              !isClerkAuthenticationPresented,
              clerkAuthenticationAttemptID == nil,
              let clerk,
              clerk.session != nil
        else { return }

        // A locally signed-out per codes account must stay signed out. Older
        // builds could leave a hydrated Clerk session behind; never turn that
        // stale provider session back into a per codes account automatically.
        do {
            do {
                try await clerk.auth.signOut()
            } catch {
                try await Clerk.clearAllKeychainItemsAndWait()
            }
        } catch {
            Self.accountAuthenticationLogger.error(
                "Stale Clerk session cleanup failed: \(String(describing: error), privacy: .public)"
            )
        }
    }

    private func completeClerkBackendSignIn(
        session: Session,
        linkFrom sourceAccount: SignedInAccount?,
        expectedAccountGeneration: UInt64,
        offersPlanChoice: Bool = false
    ) async throws {
        guard let userID = session.user?.id ?? session.publicUserData?.userId else {
            throw PermitextBackendHTTPError.invalidResponse
        }
        guard let sessionToken = try await session.getToken() else {
            throw PermitextBackendHTTPError.invalidResponse
        }
        let backendRecord = try await accountBackendClient.signIn(
            credential: AccountSignInCredential(
                provider: .clerk,
                providerUserID: userID,
                displayName: nil,
                signedInAt: Date(),
                sessionToken: sessionToken
            ),
            linkFrom: sourceAccount
        )
        guard expectedAccountGeneration == accountMutationGeneration else {
            throw CancellationError()
        }
        if offersPlanChoice { offerNewAccountPlanChoice(accountID: backendRecord.account.appUserID) }
        await completeBackendSignIn(backendRecord)
    }

    private func completeBackendSignIn(_ backendRecord: BackendAccountRecord) async {
        let account = backendRecord.account
        let shouldClaimGuestProfile = signedInAccount == nil
        let guestTab = shouldClaimGuestProfile ? selectedTab : nil
        LocalEntitlementService.clearLifetimeGrant(defaults: preferencesDefaults)
        activateUserContentScope(
            account: account,
            claimCurrentGuestForNewAccount: shouldClaimGuestProfile
        )
        signedInAccount = account
        if let guestTab { selectedTab = guestTab }
        accountAuthenticationMessage = nil
        saveSignedInAccount(account)
        prepareCanonicalCodeVersionMigration(for: account)
        refreshUserContentSyncCheckpoint()
        let presentationRequestID = prepareSignInEntitlementForStoreKitCheck(backendRecord.entitlement)
        await refreshStoreKitEntitlements(reservedPresentationRequestID: presentationRequestID)
        await attachLocalDataIfNeeded()
        await pullRemoteUserContentIfPossible()
        await syncPendingUserContentIfPossible()
        await pullRemoteUserContentIfPossible()
        await refreshLifetimeGrant(announcesMissingGrant: false)
        if PermitextReleaseSurfaceVisibility.firmCollaboration {
            await refreshOrganizations()
        }
        if signedInAccount?.appUserID == account.appUserID {
            resumePendingProSave()
            accountAuthenticationCompletionID = UUID()
        }
    }

    // Sign-in receives the backend result before starting the Apple check.
    // Reserve that check first so a backend Free result cannot briefly show
    // upgrade prompts for an account whose bound Apple subscription is pending.
    func prepareSignInEntitlementForStoreKitCheck(_ entitlement: AppEntitlement?) -> UUID? {
        let requestID = signedInAccount == nil ? nil : UUID()
        initialStoreKitPresentationRequestID = requestID
        if requestID != nil {
            initialEntitlementPresentation = .checking
        }
        applyBackendEntitlement(entitlement)
        return requestID
    }

    private static let accountAuthenticationLogger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.randycodex.permitext",
        category: "AccountAuthentication"
    )

    private static let storeKitPurchaseLogger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.randycodex.permitext",
        category: "StoreKitPurchase"
    )

    private static func accountAuthenticationFailureMessage(for error: Error) -> String {
        if error is CancellationError {
            return "Sign-in was cancelled. Select the button to try again."
        }

        let nsError = error as NSError
        if nsError.domain == ASWebAuthenticationSessionError.errorDomain,
           nsError.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
            return "Sign-in was cancelled. Select the button to try again."
        }

        return "Sign-in could not finish: \(error.localizedDescription)"
    }

    func attachLocalDataIfNeeded() async {
        guard let signedInAccount else { return }
        guard signedInAccount.migrationState == .notStarted else { return }
        do {
            let migrationState = try await accountBackendClient.attachLocalData(account: signedInAccount)
            let migratedAccount = SignedInAccount(
                appUserID: signedInAccount.appUserID,
                authProvider: signedInAccount.authProvider,
                authProviderUserID: signedInAccount.authProviderUserID,
                appleUserID: signedInAccount.appleUserID,
                email: signedInAccount.email,
                publicUsername: signedInAccount.publicUsername,
                displayName: signedInAccount.displayName,
                signedInAt: signedInAccount.signedInAt,
                migrationState: migrationState,
                backendSessionToken: signedInAccount.backendSessionToken
            )
            self.signedInAccount = migratedAccount
            saveSignedInAccount(migratedAccount)
            refreshUserContentSyncCheckpoint()
        } catch {
            if handleBackendSessionFailureIfNeeded(error) { return }
            statusMessage = "Signed in. Local data is still only on this device."
        }
    }

    @discardableResult
    func syncPendingUserContentIfPossible() async -> Int {
        guard !isAccountBusy else { return 0 }
        if deferredContinuitySyncTask != nil {
            queueContinuityContextForSync(scheduleAutomaticSync: false)
        }
        let identity = privateRequestIdentity
        isAccountBusy = true
        defer { isAccountBusy = false }

        do {
            let startedAt = Date()
            let report = try await syncEngine.processPendingWork(account: signedInAccount)
            guard identity == privateRequestIdentity else { return 0 }
            let elapsed = Date().timeIntervalSince(startedAt)
            if report.includesAuthoritativeAccountState {
                applyBackendEntitlement(
                    report.entitlement,
                    capabilityContract: report.capabilityContract
                )
            }
            refreshUserContentSyncCheckpoint()
            if let skippedReason = report.skippedReason {
                statusMessage = skippedReason
            } else if !report.rejectedMutationIDs.isEmpty {
                let rejectionMessage = report.rejectedMutationIDs
                    .compactMap { report.rejectionReasons[$0]?.message }
                    .first
                statusMessage = rejectionMessage ??
                    "Synced \(report.completedCount) of \(report.attemptedCount) local changes. Pull latest changes before retrying the rest."
            } else if report.completedCount > 0 {
                statusMessage = "Synced \(report.completedCount) local changes in \(Self.syncDurationText(elapsed))."
            }
            refreshPendingUserContentSyncCount()
            return report.attemptedCount
        } catch {
            guard identity == privateRequestIdentity else { return 0 }
            if handleBackendSessionFailureIfNeeded(error) {
                refreshUserContentSyncCheckpoint()
                refreshPendingUserContentSyncCount()
                return 0
            }
            refreshUserContentSyncCheckpoint()
            statusMessage = error.localizedDescription
            refreshPendingUserContentSyncCount()
            scheduleUserContentRetry()
            return 0
        }
    }

    private func scheduleSavedPresentationRefresh() {
        // A pending actor snapshot must not overwrite a newly persisted note.
        cancelProjectPresentationRefresh()
        savedPresentationRefreshTask?.cancel()
        savedPresentationRefreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled, let self else { return }
            self.savedPresentationRefreshTask = nil
            self.refreshBookmarks()
            NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: self)
        }
    }

    private func scheduleUserContentAutoSync() {
        guard ownsAccountSync else { return }
        guard signedInAccount != nil else { return }
        // Keep sign-out safety current even when the device is offline and
        // the delayed automatic sync cannot run.
        refreshPendingUserContentSyncCount()
        userContentAutoSyncTask?.cancel()
        userContentAutoSyncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            while !Task.isCancelled {
                guard let self else { return }
                if !self.isAccountBusy && self.scheduledUploadTask == nil {
                    await self.runScheduledUserContentSync()
                    return
                }
                try? await Task.sleep(nanoseconds: 600_000_000)
            }
        }
    }

    // A new keystroke can replace the debounce timer while the current upload finishes.
    private func runScheduledUserContentSync() async {
        guard scheduledUploadTask == nil else { return }
        let identity = privateRequestIdentity
        let task = Task { await performAutomaticUserContentSync() }
        scheduledUploadTask = task
        await task.value
        if identity == privateRequestIdentity { scheduledUploadTask = nil }
    }

    private func performAutomaticUserContentSync() async {
        guard signedInAccount != nil, isNetworkAvailable else { return }
        let identity = privateRequestIdentity
        // Prefer the cheap server checkpoint before downloading a full pull payload.
        await pullRemoteUserContentIfPossible(skipIfUnchanged: true)
        guard !Task.isCancelled, privateRequestIdentity == identity else { return }
        let pushedCount = await syncPendingUserContentIfPossible()
        // Trailing pull is only needed after local push work (rejections / concurrent remote
        // events). When the checkpoint already reported no remote changes and nothing was
        // pushed, skip the second pull entirely.
        if pushedCount > 0 && !Task.isCancelled && privateRequestIdentity == identity {
            await pullRemoteUserContentIfPossible(skipIfUnchanged: false)
        }
    }

    func startForegroundAutomaticSync() {
        guard ownsAccountSync else { return }
        guard isInitialContentLoaded, signedInAccount != nil else {
            stopForegroundAutomaticSync()
            return
        }
        scheduleNotebookReconnect()
        foregroundSyncActive = true
    }

    func recordSyncActivity(returning: Bool = false) {
        guard ownsAccountSync, foregroundSyncActive, isInitialContentLoaded, isNetworkAvailable,
              signedInAccount != nil, !isAccountBusy, scheduledUploadTask == nil,
              foregroundAutomaticSyncTask == nil, activityGate.begin(returning: returning) else { return }
        if notebookReconnectNeedsRetry { scheduleNotebookReconnect() }
        let identity = privateRequestIdentity
        foregroundAutomaticSyncTask = Task { [weak self] in
            guard let self, !Task.isCancelled, self.privateRequestIdentity == identity else { return }
            NotificationCenter.default.post(name: ActivitySyncGate.activity, object: self)
            await self.performAutomaticUserContentSync()
            guard !Task.isCancelled, self.privateRequestIdentity == identity else { return }
            self.activityGate.finish(success: self.userContentSyncCheckpoint?.lastErrorMessage == nil)
            self.foregroundAutomaticSyncTask = nil
        }
    }

    func stopForegroundAutomaticSync() {
        foregroundSyncActive = false
        if deferredContinuitySyncTask != nil { queueContinuityContextForSync() }
        foregroundAutomaticSyncTask?.cancel()
        foregroundAutomaticSyncTask = nil
    }

    private func scheduleUserContentRetry() {
        guard signedInAccount != nil else { return }
        userContentAutoSyncTask?.cancel()
        userContentAutoSyncTask = Task { [weak self] in
            guard let self else { return }
            for delay in self.automaticSyncRetryDelays {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled, self.signedInAccount != nil else { return }
                guard !self.isAccountBusy else { continue }
                await self.runScheduledUserContentSync()
                if self.pendingUserContentSyncCount == 0 && self.userContentSyncCheckpoint?.lastErrorMessage == nil {
                    return
                }
            }
        }
    }

    private static func syncDurationText(_ interval: TimeInterval) -> String {
        if interval < 1 {
            return "\(Int((interval * 1_000).rounded())) ms"
        }
        return String(format: "%.1f sec", interval)
    }

    func previewRemoteUserContentMergeIfPossible() async -> UserContentMergePlan? {
        guard !isAccountBusy else { return nil }
        isAccountBusy = true
        defer { isAccountBusy = false }

        do {
            let report = try await syncEngine.pullRemoteChanges(account: signedInAccount)
            refreshUserContentSyncCheckpoint()
            return report.mergePlan
        } catch {
            if handleBackendSessionFailureIfNeeded(error) {
                refreshUserContentSyncCheckpoint()
                return nil
            }
            refreshUserContentSyncCheckpoint()
            statusMessage = error.localizedDescription
            return nil
        }
    }

    func pullRemoteUserContentIfPossible(skipIfUnchanged: Bool = false, fullSnapshot: Bool = false) async {
        guard !isAccountBusy else { return }
        let identity = privateRequestIdentity
        isAccountBusy = true
        isPullingUserContent = true
        defer {
            isAccountBusy = false
            isPullingUserContent = false
            if projectPresentationDeferredForPull {
                projectPresentationDeferredForPull = false
                if projectPresentationRefreshTask == nil { scheduleProjectPresentationRefresh() }
            }
        }

        do {
            let report = try await syncEngine.pullRemoteChanges(
                account: signedInAccount,
                applySafeChanges: true,
                skipIfUnchanged: skipIfUnchanged,
                fullSnapshot: fullSnapshot && userContentSyncConflicts.isEmpty && (try? syncEngine.unresolvedCount()) == 0
            )
            guard identity == privateRequestIdentity else { return }
            if report.includesAuthoritativeAccountState {
                applyBackendEntitlement(
                    report.entitlement,
                    capabilityContract: report.capabilityContract
                )
            }
            if report.appliedRemoteContinuity {
                refreshContinuityStateFromStore()
            }
            let receivedEvidence = report.mergePlan.decisions.contains {
                $0.entityKind == .projectSection && ($0.action == .applyServer || $0.action == .noChange)
            }
            if report.appliedCount > 0 || receivedEvidence || fullSnapshot {
                let revision = bookmarkRevision
                refreshBookmarks(deferRowHydration: true)
                if receivedEvidence {
                    // An excerpt may change on web while the same provision is still open
                    // in a different iPhone Reader or edition. Its bookmark ID won't change.
                    if revision == bookmarkRevision { bookmarkRevision &+= 1 }
                    NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: self)
                }
            }
            refreshUserContentSyncCheckpoint()
            // Checkpoint-skipped automatic pulls are silent; only surface meaningful results.
            if report.skippedReason == "No remote changes." {
                return
            }
            if let skippedReason = report.skippedReason {
                statusMessage = skippedReason
            } else if report.appliedCount > 0 {
                statusMessage = "Applied \(report.appliedCount) remote changes."
            } else if report.conflictCount > 0 {
                statusMessage = "\(report.conflictCount) remote changes need review."
            }
        } catch {
            guard identity == privateRequestIdentity else { return }
            if handleBackendSessionFailureIfNeeded(error) {
                refreshUserContentSyncCheckpoint()
                return
            }
            finishUnconfirmedEntitlementCheck(for: identity)
            refreshUserContentSyncCheckpoint()
            statusMessage = error.localizedDescription
        }
    }

    func performStartupAccountSyncIfNeeded() async {
        guard isInitialContentLoaded else { return }
        guard signedInAccount != nil else { return }
        guard !didRunStartupAccountSync else { return }
        didRunStartupAccountSync = true
        let identity = privateRequestIdentity
        _ = activityGate.begin(returning: true)
        // A cold launch must refresh the authoritative account state even when
        // the content checkpoint is unchanged. This repairs missing local
        // entitlement data after reinstall, migration, or an interrupted sync.
        await pullRemoteUserContentIfPossible(skipIfUnchanged: false)
        let pushedCount = await syncPendingUserContentIfPossible()
        if pushedCount > 0 {
            await pullRemoteUserContentIfPossible(skipIfUnchanged: false)
        }
        finishUnconfirmedEntitlementCheck(for: identity)
    }

    func performForegroundAccountSyncIfNeeded() async {
        guard isInitialContentLoaded else { return }
        guard signedInAccount != nil else { return }
        let identity = privateRequestIdentity
        if currentEntitlementSource.isAppleManagedSubscription && !isStoreKitBusy {
            // An expired renewal can change StoreKit access without changing the content checkpoint.
            await refreshStoreKitEntitlements()
            guard identity == privateRequestIdentity else { return }
        }
        recordSyncActivity(returning: true)
    }

    func dismissTrashNotice() { contentTrashMessage = nil }

    func inspectTrash(_ id: String, projectID: String?) async throws -> [ContentTrashItem] {
        guard let account = signedInAccount, let backend = accountBackendClient as? PermitextBackendClient else {
            throw PermitextBackendHTTPError.invalidResponse
        }
        let session = privateSessionID
        let result = try await backend.contentTrash(account: account, action: "inspect", id: id, projectID: projectID)
        guard session == privateSessionID, result.entry?.id == id, let items = result.entry?.items else {
            throw PermitextBackendHTTPError.invalidResponse
        }
        return items
    }

    func refreshContentTrash(projectID: String? = nil) async {
        guard let account = signedInAccount, let backend = accountBackendClient as? PermitextBackendClient else {
            contentTrashMessage = "Sign in and connect to manage Trash."
            return
        }
        let session = privateSessionID
        do {
            let result = try await backend.contentTrash(account: account, projectID: projectID)
            guard !Task.isCancelled, session == privateSessionID else { return }
            contentTrashEntries = result.entries
            contentTrashMessage = nil
        } catch {
            guard !Task.isCancelled, session == privateSessionID else { return }
            contentTrashMessage = (error as? PermitextBackendHTTPError)?.statusCode == 404
                ? "Trash will be available after the next per codes update. Saved-content deletion is paused."
                : "Trash could not be reached. Check your connection and try again. Nothing was permanently deleted."
        }
    }

    /// Sync existing edits before deleting from Settings. Project removal also verifies Trash.
    func performRecoverableSettingsDeletion(requireTrash: Bool = true, _ delete: () -> Void) async {
        guard !isContentTrashBusy, let account = signedInAccount,
              let backend = accountBackendClient as? PermitextBackendClient else { return }
        let session = privateSessionID
        isContentTrashBusy = true
        defer { if session == privateSessionID { isContentTrashBusy = false } }
        do {
            await syncNow()
            guard session == privateSessionID else { return }
            guard pendingUserContentSyncCount == 0, userContentSyncConflicts.isEmpty else {
                contentTrashMessage = "Finish syncing or resolve sync conflicts before deleting saved content."
                return
            }
            if requireTrash { _ = try await backend.contentTrash(account: account) }
            guard session == privateSessionID else { return }
            delete()
            await syncNow()
            guard session == privateSessionID else { return }
            if requireTrash {
                let result = try await backend.contentTrash(account: account)
                guard session == privateSessionID else { return }
                contentTrashEntries = result.entries
            }
            contentTrashMessage = pendingUserContentSyncCount == 0 && userContentSyncConflicts.isEmpty
                ? (requireTrash ? "Deleted items are available in Trash." : "Saved content was permanently deleted.")
                : "Deletion is waiting to sync. Reconnect to finish."
        } catch {
            guard session == privateSessionID else { return }
            contentTrashMessage = "Recovery could not be verified. Check your connection and try again. If deletion was already queued, it will finish syncing when you reconnect."
        }
    }

    func updateContentTrash(action: String, id: String? = nil, confirmation: String? = nil, projectID: String? = nil) async {
        guard !isContentTrashBusy, let account = signedInAccount,
              let backend = accountBackendClient as? PermitextBackendClient else { return }
        let session = privateSessionID
        isContentTrashBusy = true
        defer { if session == privateSessionID { isContentTrashBusy = false } }
        do {
            await syncNow()
            guard session == privateSessionID else { return }
            guard pendingUserContentSyncCount == 0, userContentSyncConflicts.isEmpty else {
                contentTrashMessage = "Finish syncing or resolve conflicts before changing Trash."
                return
            }
            let result = try await backend.contentTrash(account: account, action: action, id: id, confirmation: confirmation, projectID: projectID)
            guard session == privateSessionID else { return }
            contentTrashEntries = result.entries
            if action == "restore" {
                if id?.hasPrefix("notebook:") == true, result.restoredCount == 1 {
                    notebookReconnectRevision &+= 1
                    contentTrashMessage = "Note restored."
                    return
                }
                await pullRemoteUserContentIfPossible(skipIfUnchanged: false)
                guard session == privateSessionID else { return }
                refreshFolders()
                refreshBookmarks()
                contentTrashMessage = "Restored \(result.restoredCount) items. Newer saved content was kept."
            } else { contentTrashMessage = "Recovery copies permanently removed from Trash." }
        } catch {
            guard session == privateSessionID else { return }
            contentTrashMessage = error.localizedDescription
        }
    }

    func syncNow() async {
        guard signedInAccount != nil else {
            statusMessage = "Sign in before syncing saved work."
            return
        }
        do {
            try syncEngine.retryFailedItems()
        } catch {
            statusMessage = "Could not prepare failed sync items for retry. \(error.localizedDescription)"
        }
        await performAutomaticUserContentSync()
        refreshPendingUserContentSyncCount()
    }

    private func refreshUserContentSyncCheckpoint() {
        userContentSyncCheckpoint = syncEngine.checkpoint(account: signedInAccount)
        refreshPendingUserContentSyncCount()
    }

    /// Activates the database belonging to the current per codes account.
    /// Injected repositories used by tests and previews intentionally retain
    /// their existing behavior.
    private func activateUserContentScope(
        account: SignedInAccount?,
        claimCurrentGuestForNewAccount: Bool = false
    ) {
        guard let accountUserDataProfiles else { return }

        scheduledUploadTask?.cancel()
        scheduledUploadTask = nil
        userContentAutoSyncTask?.cancel()
        userContentAutoSyncTask = nil
        savedPresentationRefreshTask?.cancel()
        savedPresentationRefreshTask = nil
        cancelProjectPresentationRefresh()

        do {
            let databaseURL = try accountUserDataProfiles.databaseURL(
                accountID: account?.appUserID,
                claimCurrentGuestForNewAccount: claimCurrentGuestForNewAccount
            )
            let currentURL = (userContentRepository as? UserDataStore)?.databaseURL
            if currentURL?.standardizedFileURL != databaseURL.standardizedFileURL {
                let repository = try UserDataStore(databaseURL: databaseURL)
                userContentRepository = repository
                syncEngine = UserContentSyncEngine(
                    repository: repository,
                    backend: userContentSyncBackend,
                    continuityStore: continuityStore
                )
            }
        } catch {
            // Fail closed: an account must never inherit the preceding profile
            // merely because its own database could not be opened.
            userContentRepository = nil
            syncEngine = UserContentSyncEngine(
                repository: nil,
                backend: userContentSyncBackend,
                continuityStore: continuityStore
            )
            statusMessage = "Saved work for this account could not be opened. No other account data was shown."
        }

        didRunStartupAccountSync = false
        foregroundAutomaticSyncTask?.cancel()
        foregroundAutomaticSyncTask = nil
        activityGate = ActivitySyncGate()
        userContentSyncCheckpoint = syncEngine.checkpoint(account: account)
        userContentSyncConflicts = []
        refreshBookmarks()
        refreshPendingUserContentSyncCount()
    }

    private func prepareCanonicalCodeVersionMigration(for account: SignedInAccount?) {
        guard let account else { return }
        // Reconcile once from the complete server state after the project and
        // bulk-clear tombstone repairs. Older event cursors could otherwise
        // remain ahead of those repaired records and preserve stale local data.
        let key = "permitext.sync.full-state-reconciliation.v8.\(account.appUserID)"
        guard !preferencesDefaults.bool(forKey: key) else { return }
        guard syncEngine.resetCheckpoint(account: account) else { return }
        preferencesDefaults.set(true, forKey: key)
    }

    private func refreshPendingUserContentSyncCount() {
        do {
            pendingUserContentSyncCount = try syncEngine.unresolvedCount()
            userContentSyncConflicts = try syncEngine.rejectedConflicts(account: signedInAccount)
        } catch {
            pendingUserContentSyncCount = 0
            userContentSyncConflicts = []
        }
    }

    func resolveUserContentSyncConflict(_ conflict: UserContentSyncConflict, keepLocal: Bool) async {
        guard let signedInAccount, !isAccountBusy else { return }
        isAccountBusy = true
        defer { isAccountBusy = false }
        do {
            try await syncEngine.resolveRejectedConflict(conflict, account: signedInAccount, keepLocal: keepLocal)
            refreshBookmarks()
            refreshPendingUserContentSyncCount()
            refreshUserContentSyncCheckpoint()
            statusMessage = keepLocal ? "Kept this device's version and synced it." : "Applied the server version."
        } catch {
            if handleBackendSessionFailureIfNeeded(error) { return }
            refreshUserContentSyncCheckpoint()
            statusMessage = "Could not resolve the sync conflict. \(error.localizedDescription)"
        }
    }

    var syncStatusTitle: String {
        guard signedInAccount != nil else { return "Not signed in" }
        if isAccountBusy { return "Syncing..." }
        if !userContentSyncConflicts.isEmpty { return "\(userContentSyncConflicts.count) change\(userContentSyncConflicts.count == 1 ? "" : "s") need review" }
        if userContentSyncCheckpoint?.lastErrorMessage != nil { return "Sync failed" }
        if pendingUserContentSyncCount > 0 { return "\(pendingUserContentSyncCount) change\(pendingUserContentSyncCount == 1 ? "" : "s") waiting" }
        return "Synced"
    }

    var projectDeviceSyncIssue: String? {
        guard signedInAccount != nil else { return nil }
        if !userContentSyncConflicts.isEmpty { return "Needs attention · Sync conflicts" }
        return nil
    }

    var syncStatusDetail: String {
        guard signedInAccount != nil else {
            return "Sign in to sync saved work across installs and devices."
        }
        if let error = userContentSyncCheckpoint?.lastErrorMessage {
            if !userContentSyncConflicts.isEmpty {
                return "Choose which copy to keep for each server-newer change."
            }
            if Self.isBackendAuthenticationFailureMessage(error) {
                return "Your sync session expired. Sign in again to reconnect saved work."
            }
            return "Last sync failed. Tap Sync Now to retry. \(error)"
        }
        let lastPush = userContentSyncCheckpoint?.lastSuccessfulPushAt
        let lastPull = userContentSyncCheckpoint?.lastSuccessfulPullAt
        let lastSync = [lastPush, lastPull].compactMap { $0 }.max()
        if let lastSync {
            return "Last synced \(lastSync.formatted(date: .abbreviated, time: .shortened))."
        }
        return pendingUserContentSyncCount > 0
            ? "Local changes are queued for upload."
            : "No sync has completed yet."
    }

    var canSyncNow: Bool {
        signedInAccount != nil && !isAccountBusy
    }

    static func normalizedPublicUsername(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutAtPrefix = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        let normalized = withoutAtPrefix.lowercased()
        return normalized.isEmpty ? nil : normalized
    }

    static func publicUsernameValidationMessage(_ value: String) -> String? {
        guard let normalized = normalizedPublicUsername(value) else { return nil }
        if normalized.count < 3 {
            return "Use at least 3 characters."
        }
        if normalized.count > 30 {
            return "Use 30 characters or fewer."
        }
        let allowedCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_-")
        if normalized.unicodeScalars.contains(where: { !allowedCharacters.contains($0) }) {
            return "Use letters, numbers, hyphens, or underscores."
        }
        return nil
    }

    func rememberSettingsPlan(_ summary: SettingsPlanSummary) {
        guard signedInAccount != nil, !defersEntitlementPresentation,
              lastSettingsPlanSummary != summary else { return }
        lastSettingsPlanSummary = summary
    }

    func refreshSettingsAccountProfile() async throws {
        guard let account = signedInAccount, let identity = privateRequestIdentity else {
            throw URLError(.userAuthenticationRequired)
        }
        let requestID = UUID()
        settingsProfileRequestID = requestID
        let profile = try await accountBackendClient.readProfile(account: account)
        try Task.checkCancellation()
        guard privateRequestIdentity == identity, settingsProfileRequestID == requestID else {
            throw CancellationError()
        }
        settingsAccountProfile = profile
    }

    func saveAccountProfile(_ profile: AccountProfile) async throws {
        guard let account = signedInAccount, let identity = privateRequestIdentity else {
            throw URLError(.userAuthenticationRequired)
        }
        let updated = try await accountBackendClient.saveProfile(account: account, profile: profile)
        guard privateRequestIdentity == identity else { throw CancellationError() }
        settingsProfileRequestID = UUID()
        settingsAccountProfile = profile
        signedInAccount = updated
        saveSignedInAccount(updated)
    }

    func updateAccountProfile(publicUsername: String) async {
        guard let signedInAccount else {
            statusMessage = "Sign in before updating your profile."
            return
        }
        guard !isAccountBusy else { return }
        if let validationMessage = Self.publicUsernameValidationMessage(publicUsername) {
            statusMessage = validationMessage
            return
        }

        isAccountBusy = true
        defer { isAccountBusy = false }

        do {
            let normalizedUsername = Self.normalizedPublicUsername(publicUsername)
            let updatedAccount = try await accountBackendClient.updateProfile(
                account: signedInAccount,
                publicUsername: normalizedUsername,
                displayName: signedInAccount.displayName
            )
            self.signedInAccount = updatedAccount
            saveSignedInAccount(updatedAccount)
            refreshUserContentSyncCheckpoint()
            statusMessage = normalizedUsername == nil ? "Public username cleared." : "Public username saved."
        } catch {
            if handleBackendSessionFailureIfNeeded(error) { return }
            statusMessage = error.localizedDescription
        }
    }

    var accountSyncDebugSummary: String {
        let accountText: String
        if let signedInAccount {
            accountText = "\(signedInAccount.authProvider.rawValue): \(signedInAccount.appUserID)"
        } else {
            accountText = "not signed in"
        }

        let checkpointText: String
        if let userContentSyncCheckpoint {
            checkpointText = [
                "last push: \(userContentSyncCheckpoint.lastSuccessfulPushAt?.formatted() ?? "none")",
                "last pull: \(userContentSyncCheckpoint.lastSuccessfulPullAt?.formatted() ?? "none")",
                "last error: \(userContentSyncCheckpoint.lastErrorMessage ?? "none")"
            ].joined(separator: ", ")
        } else {
            checkpointText = "none"
        }

        let backendConfiguration = PermitextBackendConfiguration.load()
        let backendBaseURL = backendConfiguration.apiBaseURLString ?? "none"
        return [
            "Account: \(accountText)",
            "Backend: \(accountBackendClient.name) (\(backendConfiguration.mode.rawValue), base URL: \(backendBaseURL))",
            "Sync checkpoint: \(checkpointText)"
        ].joined(separator: "\n")
    }

    func refreshLifetimeGrant(announcesMissingGrant: Bool = true) async {
        guard let signedInAccount else { return }
        guard !isAccountBusy else { return }
        isAccountBusy = true
        defer { isAccountBusy = false }

        do {
            let result = try await lifetimeGrantLookupClient.lookupLifetimeGrant(appleUserID: signedInAccount.appleUserID)
            if result.hasLifetimeGrant {
                LocalEntitlementService.setLifetimeGrant(
                    userID: result.grantedUserID ?? signedInAccount.appleUserID,
                    defaults: preferencesDefaults
                )
                statusMessage = "Lifetime Pro grant applied."
            } else if result.authoritativelyDeniesGrant && currentEntitlementSource == .lifetimeGrant {
                LocalEntitlementService.clearLifetimeGrant(defaults: preferencesDefaults)
                statusMessage = "No lifetime Pro grant found for this account."
            } else if result.authoritativelyDeniesGrant && announcesMissingGrant {
                statusMessage = "Signed in. No lifetime Pro grant found for this account."
            }
            refreshCurrentEntitlement()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func signOut(clerk: Clerk?) async {
        guard !isAccountBusy, !isStoreKitBusy else {
            statusMessage = "Finish the current account or App Store operation before signing out."
            return
        }
        accountMutationGeneration &+= 1
        clerkAuthenticationAttemptID = nil
        postClerkAuthenticationAction = .none
        isClerkAuthenticationPresented = false
        clerkAuthenticationPresentationOwnerID = nil
        isResumingClerkAuthenticationCallback = false
        accountAuthenticationMessage = nil
        showsSignedOutWelcome = signedInAccount != nil
        completeLocalSignOut()

        isAccountBusy = true
        defer { isAccountBusy = false }

        if let clerk {
            do {
                try await clerk.auth.signOut()
            } catch {
                do {
                    try await Clerk.clearAllKeychainItemsAndWait()
                } catch {
                    let message = "Signed out of per codes. The previous provider session could not be cleared; reconnect and try again before signing into another account."
                    accountAuthenticationMessage = message
                    statusMessage = message
                    Self.accountAuthenticationLogger.error(
                        "Clerk sign-out and local cleanup failed: \(String(describing: error), privacy: .public)"
                    )
                }
            }
        }
    }

    func dismissSignedOutWelcome() {
        if showsSignedOutWelcome { showsSignedOutWelcome = false }
    }

    func signOut() {
        guard !isStoreKitBusy else {
            statusMessage = "Finish the current App Store operation before signing out."
            return
        }
        accountMutationGeneration &+= 1
        clerkAuthenticationAttemptID = nil
        postClerkAuthenticationAction = .none
        isClerkAuthenticationPresented = false
        clerkAuthenticationPresentationOwnerID = nil
        isResumingClerkAuthenticationCallback = false
        completeLocalSignOut()
    }

    private func completeLocalSignOut() {
        let account = signedInAccount
        stopForegroundAutomaticSync()
        signedInAccount = nil
        organizations = []
        userContentSyncConflicts = []
        clearSignedInAccount()
        currentCapabilityContract = nil
        LocalEntitlementService.clearLifetimeGrant(defaults: preferencesDefaults)
        clearAccountAuthorizedStoreKitState()
        clearResearchTurnState()
        applyBackendEntitlement(nil)
        activateUserContentScope(account: nil)
        statusMessage = "Signed out."
        if let account {
            Task {
                try? await accountBackendClient.signOut(account: account)
            }
        }
    }

    var hasUnresolvedWorkBeforeSignOut: Bool {
        pendingUserContentSyncCount > 0 || !userContentSyncConflicts.isEmpty
    }

    var hasAppleManagedBillingForAccountDeletion: Bool {
        let entitlement = entitlementService.currentEntitlement
        if entitlement.source.isAppleManagedSubscription { return true }
        return entitlement.addOns?.values.contains(where: {
            $0.source == EntitlementSource.appleSubscription.rawValue ||
                $0.source == EntitlementSource.subscription.rawValue
        }) == true
    }

    var hasWebManagedBillingForAccountDeletion: Bool {
        let entitlement = entitlementService.currentEntitlement
        if entitlement.source == .webSubscription { return true }
        return entitlement.addOns?.values.contains(where: {
            $0.source == EntitlementSource.webSubscription.rawValue
        }) == true
    }

    @discardableResult
    func deleteAccount() async -> AccountDeletionExecutionResult? {
        guard let account = signedInAccount else { return nil }
        guard !isAccountBusy else { return nil }
        let identity = privateRequestIdentity
        let knownProjectIDs = folders.filter { $0.folderType == .project }.map {
            UserContentProjectIdentity.stable($0.clientID, userID: account.appUserID) ?? $0.clientID
        }
        isAccountBusy = true
        defer { isAccountBusy = false }
        accountDeletionServerCode = nil

        let response: BackendAccountDeleteResponse
        do {
            response = try await accountBackendClient.deleteAccount(account: account)
        } catch {
            guard identity == privateRequestIdentity else { return nil }
            accountDeletionServerCode = (error as? PermitextBackendHTTPError)?.serverCode
            statusMessage = error.localizedDescription
            return nil
        }

        preferencesDefaults.removeObject(forKey: "percodes.hadPro." + account.appUserID)
        let deviceCleanupError = retryDeletedAccountDeviceCleanup(accountID: account.appUserID, knownProjectIDs: knownProjectIDs)
        // Deletion still purges its original owner after an account switch, but
        // its completion cannot sign out or reset another active account.
        guard signedInAccount?.appUserID == account.appUserID else {
            return AccountDeletionExecutionResult(response: response, deviceCleanupError: deviceCleanupError)
        }
        stopForegroundAutomaticSync()
        for (key, value) in preferencesDefaults.dictionaryRepresentation()
            where key.hasPrefix(VerifiedProTransaction.ownerPrefix) && (value as? String) == account.appUserID {
            preferencesDefaults.removeObject(forKey: key)
        }
        if preferencesDefaults.string(forKey: AccountDefaults.storeKitTestOwnerUserIDKey) == account.appUserID {
            preferencesDefaults.removeObject(forKey: AccountDefaults.storeKitTestOwnerUserIDKey)
        }
        signedInAccount = nil
        organizations = []
        userContentSyncConflicts = []
        userContentSyncCheckpoint = nil
        currentCapabilityContract = nil
        clearSignedInAccount()
        LocalEntitlementService.clearLifetimeGrant(defaults: preferencesDefaults)
        clearAccountAuthorizedStoreKitState()
        clearResearchTurnState()
        applyBackendEntitlement(nil)
        activateUserContentScope(account: nil)
        recentSearches = []
        pinnedSearches = []
        recentlyViewedSections = []
        preferencesDefaults.removeObject(forKey: recentSearchesDefaultsKey)
        preferencesDefaults.removeObject(forKey: pinnedSearchesDefaultsKey)
        persistRecentlyViewedSections()
        refreshBookmarks()
        refreshPendingUserContentSyncCount()
        if deviceCleanupError == nil {
            statusMessage = "Your per codes account and synced data were deleted."
        }
        return AccountDeletionExecutionResult(
            response: response,
            deviceCleanupError: deviceCleanupError
        )
    }

    @discardableResult
    func retryDeletedAccountDeviceCleanup(accountID: String, knownProjectIDs preservedProjectIDs: [String] = []) -> String? {
        RunningSearchSessions.remove(accountID: accountID)
        let knownProjectIDs = preservedProjectIDs + (signedInAccount?.appUserID == accountID ? folders.filter { $0.folderType == .project }.map {
            UserContentProjectIdentity.stable($0.clientID, userID: accountID) ?? $0.clientID
        } : [])
        do {
            try projectHubOfflineCache.removeAccount(accountID: accountID, knownProjectIDs: knownProjectIDs)
            if let accountUserDataProfiles {
                let databaseURL = try accountUserDataProfiles.databaseURL(accountID: accountID)
                try UserDataStore(databaseURL: databaseURL).deleteAllUserData()
                accountUserDataProfiles.removeAccountProfile(accountID: accountID)
            } else if signedInAccount?.appUserID == accountID {
                try userContentRepository?.deleteAllUserData()
            }
            return nil
        } catch {
            let message = "Some per codes data stored on this device could not be cleared: \(error.localizedDescription)"
            if signedInAccount?.appUserID == accountID { statusMessage = message }
            return message
        }
    }

    var deletedAccountDeviceCleanupNotice: String? {
        projectHubOfflineCache.retainedLegacyDataNotice
    }

    @discardableResult
    private func handleBackendSessionFailureIfNeeded(_ error: Error) -> Bool {
        guard Self.isBackendAuthenticationFailure(error) else { return false }
        stopForegroundAutomaticSync()
        let interruptedSave = pendingProSave
        signedInAccount = nil
        // Session expiry is recoverable; explicit sign-out still clears the intent.
        // Its original owner must sign in before it can be replayed.
        pendingProSave = interruptedSave
        organizations = []
        clearSignedInAccount()
        currentCapabilityContract = nil
        LocalEntitlementService.clearLifetimeGrant(defaults: preferencesDefaults)
        clearAccountAuthorizedStoreKitState()
        clearResearchTurnState()
        applyBackendEntitlement(nil)
        activateUserContentScope(account: nil)
        userContentSyncCheckpoint = nil
        userContentSyncConflicts = []
        refreshPendingUserContentSyncCount()
        sessionExpired = true
        enteredAppThisLaunch = false
        statusMessage = "Your sync session expired. Sign in again to reconnect saved work."
        return true
    }

    #if DEBUG
    func runDebugRestoreCheck() async {
        refreshCurrentEntitlement()
        refreshUserContentSyncCheckpoint()
        refreshPendingUserContentSyncCount()
        let storeKitSnapshot = await storeKitSubscriptionService.snapshot()
        _ = await authorizeStoreKitSnapshot(storeKitSnapshot, allowsNewTestBinding: false)

        let accountText = signedInAccount == nil ? "account missing" : "account ok"
        let planText = currentPlan == .pro ? "Pro active" : "Free active"
        let queueText = "\(pendingUserContentSyncCount) pending"
        let checkpointText = userContentSyncCheckpoint?.lastErrorMessage == nil ? "sync ok" : "sync has error"
        let backendText: String
        do {
            let health = try await accountBackendClient.health()
            let storageText = health.storage.map { ", \($0)" } ?? ""
            backendText = health.ok ? "backend ok\(storageText)" : "backend unavailable\(storageText)"
        } catch {
            backendText = "backend failed: \(error.localizedDescription)"
        }
        statusMessage = "Restore check: \(accountText), \(planText), \(queueText), \(checkpointText), \(backendText), StoreKit \(storeKitSnapshot.debugSummary)."
    }

    func setDebugPlan(_ plan: AppPlan) {
        LocalEntitlementService.setDebugPlan(plan, defaults: preferencesDefaults)
        let entitlement = entitlementService.currentEntitlement
        currentPlan = entitlement.plan
        currentEntitlementSource = entitlement.source
        statusMessage = "Plan set to \(plan.label) for local testing."
    }

    func setDebugLifetimeGrant(enabled: Bool) {
        if enabled {
            LocalEntitlementService.setLifetimeGrant(userID: "debug-lifetime-grant")
        } else {
            LocalEntitlementService.clearLifetimeGrant()
        }
        let entitlement = entitlementService.currentEntitlement
        currentPlan = entitlement.plan
        currentEntitlementSource = entitlement.source
        statusMessage = enabled ? "Lifetime Pro grant enabled for local testing." : "Lifetime Pro grant cleared."
    }
    #endif

    private func refreshCurrentEntitlement() {
        let entitlement = entitlementService.currentEntitlement
        currentPlan = entitlement.plan
        currentEntitlementSource = entitlement.source
    }

    private func applyBackendEntitlement(
        _ entitlement: AppEntitlement?,
        capabilityContract: PermitextCapabilityContract? = nil
    ) {
        initialBackendEntitlementResolved = true
        if let capabilityContract {
            currentCapabilityContract = capabilityContract
        }
        let activeBackendEntitlement = entitlement.flatMap { $0.grantsPro() ? $0 : nil }
        hasActiveBackendProEntitlement = activeBackendEntitlement != nil
        if let entitlement {
            LocalEntitlementService.setEntitlement(entitlement, defaults: preferencesDefaults)
        } else {
            LocalEntitlementService.clearEntitlement(defaults: preferencesDefaults)
        }
        refreshCurrentEntitlement()
        // An already-running Apple check may still authorize a locally bound
        // test subscription. A backend Free response alone must not flash an
        // upsell before that check completes; neither state grants access.
        initialEntitlementPresentation = initialEntitlementPresentation.confirmingBackendAccess(
            hasPro: currentPlan == .pro, storeKitPending: initialStoreKitPresentationRequestID != nil)
    }

    private func applyStoreKitSnapshot(
        _ snapshot: StoreKitSubscriptionSnapshot,
        authorizedForCurrentAccount: Bool
    ) {
        initialEntitlementPresentation = initialEntitlementPresentation.confirmingStoreKitAccess(
            authorizedPro: authorizedForCurrentAccount && snapshot.plan == .pro)
        let authorizedPlan: AppPlan = authorizedForCurrentAccount ? snapshot.plan : .free
        accountAuthorizedStoreKitPlan = authorizedPlan
        activeStoreKitResearch = authorizedForCurrentAccount
            && (snapshot.plan == .pro || snapshot.researchActive)
        isStoreKitResearchActive = activeStoreKitResearch
        let entitlement = entitlementService.currentEntitlement
        let resolvedEntitlement: AppEntitlement
        if entitlement.plan == .pro {
            resolvedEntitlement = entitlement
        } else if authorizedPlan == .pro {
            resolvedEntitlement = .appleSubscriptionPro
        } else {
            resolvedEntitlement = entitlement
        }
        currentPlan = resolvedEntitlement.plan
        currentEntitlementSource = resolvedEntitlement.source
        proProductDisplayPrice = snapshot.proDisplayPrice
        researchProductDisplayPrice = snapshot.researchDisplayPrice
        storeKitLoadedProductIDs = snapshot.loadedProductIDs
        storeKitDebugSummary = snapshot.debugSummary
        storeKitTransactionEnvironment = snapshot.transactionEnvironment
    }

    private func clearAccountAuthorizedStoreKitState() {
        accountAuthorizedStoreKitPlan = .free
        activeStoreKitResearch = false
        isStoreKitResearchActive = false
    }

    @discardableResult
    private func authorizeStoreKitSnapshot(
        _ snapshot: StoreKitSubscriptionSnapshot,
        allowsNewTestBinding: Bool,
        purchaseToken: UUID? = nil
    ) async -> Bool {
        let identity = privateRequestIdentity
        let account = signedInAccount
        let boundTestUserID = preferencesDefaults.string(
            forKey: AccountDefaults.storeKitTestOwnerUserIDKey
        )
        let ownerKey = snapshot.verifiedPro?.testOwnerKey
        let storedOwner = ownerKey.flatMap { preferencesDefaults.string(forKey: $0) }
        let legacyToken = account.flatMap {
            preferencesDefaults.string(forKey: storeKitTokenKey(for: $0.appUserID)).flatMap(UUID.init(uuidString:))
        }
        let staging = PermitextBackendConfiguration.allowsAppleSandboxBackendVerification(
            apiBaseURLString: PermitextBackendConfiguration.load(defaults: preferencesDefaults).apiBaseURLString
        )
        // Old installs used a device-local token. New purchases use the account's
        // stable server token so an explicit restore can prove ownership after reinstall.
        var matchingToken = legacyToken
        if let account, snapshot.plan == .pro, ownerKey != nil, storedOwner == nil,
           !staging, let token = snapshot.verifiedPro?.accountToken, token != legacyToken {
            if let purchaseToken {
                matchingToken = purchaseToken
            } else if allowsNewTestBinding {
                do {
                    matchingToken = try await accountBackendClient.appleBillingAccountToken(account: account)
                } catch {
                    guard identity == privateRequestIdentity else { return false }
                    applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: false)
                    storeKitOperationMessage = "Could not verify this test purchase. Reconnect and try Restore Purchases again."
                    return false
                }
                guard identity == privateRequestIdentity else { return false }
            } else {
                matchingToken = nil
            }
        }
        let decision = StoreKitAccountBindingPolicy.decision(
            snapshotPlan: snapshot.plan,
            transactionEnvironment: snapshot.transactionEnvironment,
            hasSignedTransactionInfo: !(snapshot.signedTransactionInfo ?? "").isEmpty,
            signedInUserID: account?.appUserID,
            boundTestUserID: boundTestUserID,
            allowsNewTestBinding: allowsNewTestBinding,
            allowsSandboxBackendVerification: staging,
            verifiedPro: snapshot.verifiedPro,
            storedOwner: storedOwner,
            accountTokenForUser: matchingToken
        )

        switch decision {
        case .inactive:
            applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: false)
            return false

        case .signInRequired:
            applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: false)
            statusMessage = "Sign in to the per codes account that owns this Apple subscription, then select Restore Purchases."
            return false

        case .authorizedLocalTest:
            applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: true)
            await storeKitSubscriptionService.finishActiveProTransactions()
            return true

        case .bindLocalTest:
            guard let account, let ownerKey else { return false }
            preferencesDefaults.set(account.appUserID, forKey: ownerKey)
            applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: true)
            await storeKitSubscriptionService.finishActiveProTransactions()
            return true

        case .explicitRestoreRequired:
            applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: false)
            let message = "Apple found an active test subscription. Select Restore Purchases while signed into the per codes account that should own it."
            statusMessage = message
            storeKitOperationMessage = message
            return false

        case .ownedByAnotherAccount:
            applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: false)
            let message = "This Apple test subscription is linked to a different per codes account. Sign into that account to restore Pro."
            statusMessage = message
            storeKitOperationMessage = message
            return false

        case .missingTransactionEvidence:
            applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: false)
            let message = "Apple reported subscription status without a verifiable transaction. Select Restore Purchases and try again."
            statusMessage = message
            storeKitOperationMessage = message
            return false

        case .requiresBackendVerification:
            guard let account,
                  let signedTransactionInfo = snapshot.signedTransactionInfo,
                  !signedTransactionInfo.isEmpty
            else {
                applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: false)
                return false
            }
            do {
                let entitlement = try await accountBackendClient.verifyAppleTransaction(
                    account: account,
                    signedTransactionInfo: signedTransactionInfo
                )
                guard identity == privateRequestIdentity else { return false }
                applyBackendEntitlement(entitlement)
                guard let entitlement, entitlement.grantsPro() else {
                    applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: false)
                    let message = "Apple confirmed the transaction, but Pro is not active for this per codes account."
                    statusMessage = message
                    storeKitOperationMessage = message
                    return false
                }
                applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: true)
                await storeKitSubscriptionService.finishActiveProTransactions()
                return true
            } catch {
                guard identity == privateRequestIdentity else { return false }
                if Self.isApplePurchaseOwnershipConflict(error) {
                    applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: false)
                    await storeKitSubscriptionService.finishActiveProTransactions()
                    let message = "This Apple subscription is already linked to another per codes account. Sign into that account to use Pro."
                    statusMessage = message
                    storeKitOperationMessage = message
                    return false
                }
                if handleBackendSessionFailureIfNeeded(error) {
                    applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: false)
                    storeKitOperationMessage = "per codes sign-in expired before the Apple transaction could be linked. Sign in and restore the subscription."
                    return false
                }
                if StoreKitBackendVerificationContinuityPolicy.preservesAuthorizedTestState(
                    snapshotPlan: snapshot.plan,
                    transactionEnvironment: snapshot.transactionEnvironment,
                    hasActiveBackendProEntitlement: hasActiveBackendProEntitlement,
                    backendEntitlementSource: currentEntitlementSource
                ) {
                    applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: true)
                    storeKitOperationMessage = "per codes kept the verified Apple test subscription active while account verification retries automatically."
                    return true
                }
                applyStoreKitSnapshot(snapshot, authorizedForCurrentAccount: false)
                let message = "Apple confirmed the purchase, but per codes could not link it yet: \(error.localizedDescription) Select Restore Purchases to retry."
                statusMessage = message
                storeKitOperationMessage = message
                return false
            }
        }
    }

    private func storeKitTokenKey(for appUserID: String) -> String {
        let accountDigest = SHA256.hash(data: Data(appUserID.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return AccountDefaults.storeKitAppAccountTokenPrefix + accountDigest
    }

    private static func isApplePurchaseOwnershipConflict(_ error: Error) -> Bool {
        guard let backendError = error as? PermitextBackendHTTPError,
              backendError.statusCode == 409,
              let serverMessage = backendError.serverMessage?.lowercased()
        else { return false }
        return serverMessage.contains("apple purchase")
            && serverMessage.contains("another permitext account")
    }

    private static func isBackendAuthenticationFailure(_ error: Error) -> Bool {
        guard let backendError = error as? PermitextBackendHTTPError else { return false }
        return backendError.isAuthenticationFailure
    }

    private static func isBackendAuthenticationFailureMessage(_ message: String) -> Bool {
        let lowercased = message.lowercased()
        return lowercased.contains("session")
            || lowercased.contains("sign in")
            || lowercased.contains("unauthorized")
            || lowercased.contains("forbidden")
    }

    private static func loadSignedInAccount() -> SignedInAccount? {
        guard let data = UserDefaults.standard.data(forKey: AccountDefaults.signedInAccountKey) else { return nil }
        guard let account = try? JSONDecoder().decode(SignedInAccount.self, from: data) else { return nil }
        var token = AccountSessionTokenStore.loadToken(accountUserID: account.appUserID)
        if token == nil,
           let legacyToken = account.backendSessionToken,
           !legacyToken.isEmpty,
           AccountSessionTokenStore.saveToken(legacyToken, accountUserID: account.appUserID) {
            token = legacyToken
            if let sanitizedData = try? JSONEncoder().encode(
                SignedInAccountPersistence.removingBackendSessionToken(from: account)
            ) {
                UserDefaults.standard.set(sanitizedData, forKey: AccountDefaults.signedInAccountKey)
            }
        }
        return SignedInAccount(
            appUserID: account.appUserID,
            authProvider: account.authProvider,
            authProviderUserID: account.authProviderUserID,
            appleUserID: account.appleUserID,
            email: account.email,
            publicUsername: account.publicUsername,
            displayName: account.displayName,
            signedInAt: account.signedInAt,
            migrationState: account.migrationState,
            backendSessionToken: token ?? account.backendSessionToken
        )
    }

    private func saveSignedInAccount(_ account: SignedInAccount) {
        guard persistsSignedInAccount else { return }
        guard AccountSessionTokenStore.saveToken(
            account.backendSessionToken,
            accountUserID: account.appUserID
        ) else { return }
        let persistedAccount = SignedInAccountPersistence.removingBackendSessionToken(from: account)
        if let data = try? JSONEncoder().encode(persistedAccount) {
            UserDefaults.standard.set(data, forKey: AccountDefaults.signedInAccountKey)
        }
    }

    private func clearSignedInAccount() {
        guard persistsSignedInAccount else { return }
        if let account = Self.loadSignedInAccount() {
            AccountSessionTokenStore.deleteToken(accountUserID: account.appUserID)
        }
        UserDefaults.standard.removeObject(forKey: AccountDefaults.signedInAccountKey)
    }

    private func bookmarkCountForEntitlements() throws -> Int {
        try userContentRepository?.totalBookmarkCount() ?? bookmarkedSectionIDs.count
    }

    private func noteCountForEntitlements() throws -> Int {
        try userContentRepository?.totalNoteCount() ?? bookmarks.filter(\.hasNote).count
    }

    private func folderCountForEntitlements() throws -> Int {
        try userContentRepository?.totalFolderCount() ?? folders.count
    }

    /// Restores membership only; other projects and the original Saved record remain untouched.
    func restoreProjectSections(_ removals: [ProjectEvidenceRemoval], toFolder folderID: Int64) -> [ProjectEvidenceRemoval] {
        guard requireProjectAccess(), let userContentRepository, folder(id: folderID) != nil else { return removals }
        var failed: [ProjectEvidenceRemoval] = []
        var restored: [BookmarkedSection] = []
        for removal in removals {
            var section = removal.section
            do {
                try userContentRepository.restoreSection(section.id, toFolder: folderID, codeVersion: section.codeVersion,
                                                         evidence: removal.evidence, evidenceRemovalID: removal.id)
            } catch {
                failed.append(removal)
                statusMessage = error.localizedDescription
                continue
            }
            let persisted = try? userContentRepository.folderSectionEvidence(
                sectionID: section.id, folderID: folderID, codeVersion: section.codeVersion)
            section.selectedExcerpts = persisted?.excerpts ?? removal.evidence.excerpts
            section.includesWholeSection = (persisted ?? removal.evidence).includesWholeSection == true
            restored.append(section)
        }
        if !restored.isEmpty {
            updateProjectEvidenceRows(inFolder: folderID, adding: restored)
            refreshFolders()
            scheduleUserContentAutoSync()
            NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: self)
        }
        return failed
    }

    @discardableResult
    func removeSections(_ sections: [BookmarkedSection], fromFolder folderID: Int64) -> [ProjectEvidenceRemoval] {
        guard !sections.isEmpty, let userContentRepository else { return [] }
        var removed: [ProjectEvidenceRemoval] = []
        var removedKeys: Set<ProjectEvidenceSectionKey> = []
        var firstError: Error?

        for section in sections {
            let removalID = UUID().uuidString
            do {
                let evidence = try userContentRepository.removeSection(
                    section.id,
                    fromFolder: folderID,
                    codeVersion: section.codeVersion,
                    evidenceRemovalID: removalID
                )
                removedKeys.insert(ProjectEvidenceSectionKey(section))
                if let evidence { removed.append(ProjectEvidenceRemoval(id: removalID, section: section, evidence: evidence)) }
            } catch {
                if firstError == nil {
                    firstError = error
                }
            }
        }

        if !removedKeys.isEmpty {
            updateProjectEvidenceRows(inFolder: folderID, removing: removedKeys)
            refreshFolders()
            scheduleUserContentAutoSync()
            NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: self)
        }
        if let firstError {
            statusMessage = firstError.localizedDescription
        }
        return removed
    }

    // MARK: - PDF export

    /// Kicks off an async PDF build for the supplied subset of bookmarks.
    /// The caller (BookmarksView) decides what to pass — e.g. the currently
    /// filtered list, all bookmarks, or one folder's contents. State
    /// transitions via `exportState`; the view subscribes for progress
    /// and the final URL.
    func startBookmarkExport(
        bookmarks selection: [BookmarkedSection],
        contextLabel: String?
    ) {
        guard !selection.isEmpty else {
            exportState = .failed("No saved sections to export.")
            return
        }
        guard !denyIfNeeded(entitlementService.canUse(.premiumExports)) else {
            exportState = .idle
            return
        }
        activeExportTask?.cancel()
        exportState = .building(progress: 0, sectionTitle: "Preparing…")

        let codeSectionNameMap: [Int64: String] = Dictionary(
            uniqueKeysWithValues: codeSections.map { ($0.id, $0.name) }
        )
        let codeVersionLabel = selectedVersion.map { Self.displayName(forLibraryName: $0.codeVersion) }
            ?? "NYC Construction Codes"

        // Snapshot bookmarks + lookup so the detached body has no
        // MainActor-isolated references.
        let bookmarksSnapshot = selection
        let context = contextLabel

        // We need an MainActor-safe loader that the detached builder can
        // invoke. loadSectionDetailAsync hops through Task.detached inside
        // already, so this hop is cheap.
        let loader: @Sendable (Int64) async -> String? = { [weak self] sectionID in
            guard let self else { return nil }
            let detail = await self.loadSectionDetailAsync(sectionID: sectionID)
            return detail?.officialText
        }

        let updateExportState: @MainActor @Sendable (BookmarkExportState) -> Void = { [weak self] state in
            self?.exportState = state
        }

        activeExportTask = Task { [weak self] in
            let builder = BookmarkExportBuilder(
                bookmarks: bookmarksSnapshot,
                codeSectionNames: codeSectionNameMap,
                metadata: .init(
                    codeVersionLabel: codeVersionLabel,
                    exportContext: context,
                    exportDate: Date()
                ),
                loadFullBody: loader,
                onProgress: { current, total in
                    let progress = Double(current) / Double(max(total, 1))
                    let title = bookmarksSnapshot.indices.contains(current - 1)
                        ? bookmarksSnapshot[current - 1].displayTitle
                        : "Building PDF…"
                    await updateExportState(.building(progress: progress, sectionTitle: title))
                }
            )
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try await builder.build()
                }.value
                await MainActor.run {
                    self?.exportState = .ready(url: url, sectionCount: bookmarksSnapshot.count)
                }
            } catch is CancellationError {
                await MainActor.run { self?.exportState = .idle }
            } catch let error as BookmarkExportBuilder.BuildError {
                await MainActor.run {
                    self?.exportState = .failed(error.localizedDescription)
                }
            } catch {
                await MainActor.run {
                    self?.exportState = .failed(error.localizedDescription)
                }
            }
        }
    }

    /// Cancels an in-flight export. The progress sheet uses this when the
    /// user taps Cancel.
    func cancelBookmarkExport() {
        activeExportTask?.cancel()
        activeExportTask = nil
        exportState = .idle
    }

    /// Resets export state after the share sheet dismisses so the sheet
    /// won't be re-presented by SwiftUI on the next state change.
    func clearBookmarkExportState() {
        activeExportTask = nil
        exportState = .idle
    }

    /// Wipes every folder + membership row. Wired into the existing Settings
    /// clear-data flow so users can reset their organization without losing
    /// the underlying bookmarks.
    func clearAllFolders() {
        guard let userContentRepository else { return }
        do {
            try userContentRepository.clearAllFolders()
            refreshFolders()
            scheduleUserContentAutoSync()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func dismissSavedRemovalUndo() {
        removedSavedPassages = []
        savedRemovalUndoFailed = false
    }

    func undoSavedPassageRemovals() {
        guard requireSavedWorkAccess() else { return }
        guard let userContentRepository else { return }
        var failed: [SavedPassageRemoval] = []
        for removal in removedSavedPassages where removal.sessionID == privateSessionID {
            do {
                try removal.restore(in: userContentRepository)
            } catch {
                failed.append(removal)
                statusMessage = error.localizedDescription
            }
        }
        removedSavedPassages = failed
        savedRemovalUndoFailed = !failed.isEmpty
        refreshBookmarks()
        refreshFolders()
        scheduleUserContentAutoSync()
        NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: self)
    }

    func requestProjectSelection(sectionID: Int64? = nil, blockID: String = "", noteBody: String? = nil) {
        let owner = sharedAccountLibrary ?? self
        let request = ProjectSaveRequest(accountID: owner.signedInAccount?.appUserID,
            codeVersion: sectionID == nil ? nil : selectedVersion?.codeVersion,
            sectionID: sectionID, blockID: blockID, noteBody: noteBody)
        if !owner.hasProjectAccess, owner.signedInAccount != nil {
            owner.requestProjectAfterUpgrade(.select(request))
            return
        }
        guard owner.requireProjectAccess() else { return }
        owner.projectSaveRequest = request
    }

    func cancelProjectSelection() {
        let owner = sharedAccountLibrary ?? self
        owner.projectSaveRequest = nil
    }

    func saveReaderSelectionToEvidence(_ passages: [ResearchSelectionRequest], occurrences: [Int64: [String: [Int]]] = [:]) -> Bool {
        let owner = sharedAccountLibrary ?? self
        guard let codeVersion = selectedVersion?.codeVersion else { return false }
        var excerpts: [Int64: [String]] = [:]
        for passage in passages {
            guard let sectionID = Int64(passage.sectionID), !passage.selectedText.isEmpty else { continue }
            excerpts[sectionID, default: []].append(passage.selectedText)
        }
        guard !excerpts.isEmpty else { return false }
        let previews = excerpts.keys.sorted().compactMap { makeBookmarkedSection(sectionID: $0, codeVersion: codeVersion) }
        if !owner.hasProjectAccess, owner.signedInAccount != nil {
            owner.requestProjectAfterUpgrade(.select(ProjectSaveRequest(accountID: owner.signedInAccount?.appUserID,
                codeVersion: codeVersion, sectionID: nil, blockID: "", noteBody: nil,
                selectedExcerpts: excerpts, excerptOccurrences: occurrences, evidencePreviews: previews)))
            return false
        }
        guard owner.requireSavedWorkAccess(), owner.requireProjectAccess() else { return false }
        guard let project = readerSaveDestinationProject else {
            owner.projectSaveRequest = ProjectSaveRequest(accountID: owner.signedInAccount?.appUserID,
                codeVersion: codeVersion, sectionID: nil, blockID: "", noteBody: nil, selectedExcerpts: excerpts,
                excerptOccurrences: occurrences, evidencePreviews: previews)
            return true
        }
        let saved = owner.storeReaderSelection(excerpts, in: project, codeVersion: codeVersion, occurrences: occurrences, previews: previews)
        if saved, owner !== self { refreshFolders(scheduleProjectPresentation: false) }
        return saved
    }

    private func storeReaderSelection(
        _ excerpts: [Int64: [String]], in project: CodeFolder, codeVersion: String,
        occurrences: [Int64: [String: [Int]]], previews: [BookmarkedSection]
    ) -> Bool {
        guard requireSavedWorkAccess(), requireProjectAccess(), let userContentRepository else { return false }
        do {
            try userContentRepository.saveSelection(excerpts, toProject: project.id, clientID: project.clientID,
                                                    codeVersion: codeVersion, occurrences: occurrences)
            let currentRows = Dictionary(bookmarks(inFolder: project.id).map { (ProjectEvidenceSectionKey($0), $0) },
                                         uniquingKeysWith: { first, _ in first })
            let savedRows = previews.map { preview in
                var row = currentRows[ProjectEvidenceSectionKey(preview)] ?? preview
                let evidence = try? userContentRepository.folderSectionEvidence(
                    sectionID: row.id, folderID: project.id, codeVersion: codeVersion)
                row.selectedExcerpts = evidence?.excerpts ?? excerpts[row.id] ?? []
                if let evidence { row.includesWholeSection = evidence.includesWholeSection == true }
                return row
            }
            updateProjectEvidenceRows(inFolder: project.id, adding: savedRows)
            let previousRevision = bookmarkRevision
            refreshBookmarks(deferRowHydration: true)
            // Other open readers observe this revision. Adding another excerpt
            // to an existing bookmark can leave every Saved-list row unchanged.
            if previousRevision == bookmarkRevision { bookmarkRevision &+= 1 }
            scheduleUserContentAutoSync()
            NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: self)
            let message = "Saved to \(project.name)"
            statusMessage = message
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            UIAccessibility.post(notification: .announcement, argument: message)
            return true
        } catch {
            statusMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return false
        }
    }

    @discardableResult
    func completeProjectSelection(_ project: CodeFolder) async -> Bool {
        let owner = sharedAccountLibrary ?? self
        guard let request = owner.projectSaveRequest,
              request.accountID == owner.signedInAccount?.appUserID,
              owner.readerSaveDestinationProjects.contains(where: { $0.clientID == project.clientID }) else { return false }
        let identity = owner.privateRequestIdentity
        owner.selectReaderSaveDestination(.project(project.clientID))
        if !request.selectedExcerpts.isEmpty, let version = request.codeVersion {
            guard owner.storeReaderSelection(request.selectedExcerpts, in: project, codeVersion: version,
                occurrences: request.excerptOccurrences, previews: request.evidencePreviews) else { return false }
            owner.projectSaveRequest = nil
            return true
        }
        guard let sectionID = request.sectionID, let version = request.codeVersion else {
            owner.projectSaveRequest = nil
            return true
        }
        let reader = owner.makeSearchReaderLibrary(sourceVersion: version)
        guard await reader.prepareCodeVersionForEvidence(version),
              owner.privateRequestIdentity == identity,
              owner.projectSaveRequest?.id == request.id,
              owner.readerSaveDestination.projectClientID == project.clientID,
              let destination = reader.readerSaveDestinationProjects.first(where: { $0.clientID == project.clientID }) else { return false }
        let memberships = Set(reader.folderMembership[sectionID] ?? [])
        guard reader.saveSection(sectionID: sectionID, toFolderIDs: memberships.union([destination.id])) else {
            owner.statusMessage = reader.statusMessage
            return false
        }
        if let body = request.noteBody,
           case .failed(_, let message) = reader.saveNote(sectionID: sectionID, blockID: request.blockID, body: body) {
            owner.statusMessage = message
            return false
        }
        owner.reconcileExternalSavedWorkChange(from: reader, scheduleAccountSync: true)
        owner.projectSaveRequest = nil
        owner.statusMessage = "Saved to \(destination.name)"
        return true
    }

    var readerSaveDestinationProjects: [CodeFolder] {
        let owner = sharedAccountLibrary ?? self
        guard owner.hasProjectAccess, owner.signedInAccount != nil else { return [] }
        return owner.folders.filter { $0.folderType == .project && $0.deletedAt == nil }
    }

    var readerSaveDestination: NativeReaderSaveDestination {
        let owner = sharedAccountLibrary ?? self
        // Explicit device selection is authoritative. Synced reading continuity
        // from web must never redirect the phone's next save.
        return owner.readerSaveDestinationChoice.validated(
            projectClientIDs: Set(readerSaveDestinationProjects.map(\.clientID)))
    }

    var readerSaveDestinationProject: CodeFolder? {
        let selected = readerSaveDestination.projectClientID
        return readerSaveDestinationProjects.first { $0.clientID == selected }
    }

    var readerSaveDestinationName: String { readerSaveDestinationProject?.name ?? "Choose Project" }

    func selectReaderSaveDestination(_ destination: NativeReaderSaveDestination) {
        let owner = sharedAccountLibrary ?? self
        guard destination.projectClientID != nil, owner.requireProjectAccess() else { return }
        let validated = destination.validated(projectClientIDs: Set(readerSaveDestinationProjects.map(\.clientID)))
        guard destination == validated else {
            statusMessage = "That Project is no longer available. Choose a save destination again."
            return
        }
        owner.readerSaveDestinationChoice = validated
        validated.store(accountID: owner.signedInAccount?.appUserID, defaults: owner.preferencesDefaults)
        readerSaveDestinationChoice = validated
        if let project = owner.readerSaveDestinationProjects.first(where: { $0.clientID == validated.projectClientID }) {
            owner.noteProjectOpened(project.id)
            activeProjectID = owner.activeProjectID
        }
        NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: owner)
    }

    private func validateReaderSaveDestination() {
        guard sharedAccountLibrary == nil else { return }
        // Only validate after a successful account-scoped folder read. A loading
        // or failed read must not erase the user's persisted destination.
        let validated = readerSaveDestinationChoice.validated(
            projectClientIDs: Set(folders.filter { $0.folderType == .project && $0.deletedAt == nil }.map(\.clientID)))
        if validated != readerSaveDestinationChoice {
            readerSaveDestinationChoice = validated
            validated.store(accountID: signedInAccount?.appUserID, defaults: preferencesDefaults)
        }
        activeProjectID = folders.first(where: { $0.folderType == .project && $0.deletedAt == nil && $0.clientID == validated.projectClientID })?.id
    }

    func isSavedToReaderDestination(sectionID: Int64) -> Bool {
        guard let project = readerSaveDestinationProject else { return false }
        return (folderMembership[sectionID] ?? []).contains(project.id)
    }

    func readerSaveActionLabel(sectionID: Int64) -> String {
        let saved = isSavedToReaderDestination(sectionID: sectionID)
        if let project = readerSaveDestinationProject {
            return saved ? "Remove from Project: \(project.name)" : "Save to Project: \(project.name)"
        }
        return "Choose a Project to save passage"
    }

    /// Reader, Saved and Research use the same Project selection on this device.
    @discardableResult
    func toggleReaderDestinationSave(sectionID: Int64) -> Bool {
        guard let selectedVersion, let userContentRepository else { return false }
        let requested = readerSaveDestination
        if let projectClientID = requested.projectClientID {
            guard requireProjectAccess(), let project = readerSaveDestinationProjects.first(where: { $0.clientID == projectClientID }) else {
                requestProjectSelection(sectionID: sectionID)
                return isSavedToReaderDestination(sectionID: sectionID)
            }
            do {
                // Revalidate the stable identity against storage at mutation time.
                guard try userContentRepository.allFolders().contains(where: { $0.id == project.id && $0.clientID == projectClientID && $0.deletedAt == nil }) else {
                    statusMessage = "The selected Project is no longer available. Choose a save destination again."
                    return false
                }
                let memberships = Set(try userContentRepository.folderMembership(codeVersion: selectedVersion.codeVersion)[sectionID] ?? [])
                if memberships.contains(project.id) {
                    removeSection(sectionID, fromFolder: project.id, codeVersion: selectedVersion.codeVersion)
                    NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: self)
                    return isSavedToReaderDestination(sectionID: sectionID)
                }
                guard requireSavedWorkAccess() else { return false }
                return saveSection(sectionID: sectionID, toFolderIDs: memberships.union([project.id]))
            } catch {
                statusMessage = error.localizedDescription
                return isSavedToReaderDestination(sectionID: sectionID)
            }
        }
        if !requireSavedWorkAccess() { preservePendingProSave(sectionID: sectionID); return false }
        requestProjectSelection(sectionID: sectionID)
        return false
    }

    func toggleBookmark(sectionID: Int64) -> Bool {
        toggleReaderDestinationSave(sectionID: sectionID)
    }

    private func applyOptimisticBookmarkState(
        sectionID: Int64,
        isBookmarked: Bool,
        codeVersion: String
    ) {
        if isBookmarked {
            bookmarkedSectionIDs.insert(sectionID)
        } else {
            bookmarkedSectionIDs.remove(sectionID)
        }

        let newSectionRow = isBookmarked ? makeBookmarkedSection(sectionID: sectionID, codeVersion: codeVersion) : nil

        bookmarks = BookmarkPresentationReducer.updatedRows(
            bookmarks,
            sectionID: sectionID,
            isBookmarked: isBookmarked,
            newSectionRow: newSectionRow
        )
        bookmarks = BookmarkSorter.sorted(
            bookmarks,
            mode: .codeOrder,
            codeSectionName: { [weak self] codeSectionID in
                self?.codeSectionName(id: codeSectionID) ?? ""
            }
        )

        if !isBookmarked {
            let affectedFolderIDs = folderMembership.removeValue(forKey: sectionID) ?? []
            let key = ProjectEvidenceSectionKey(sectionID, codeVersion)
            for folderID in affectedFolderIDs {
                updateProjectEvidenceRows(inFolder: folderID, removing: [key])
            }
        }
        bookmarkRevision &+= 1
    }

    private func makeBookmarkedSection(sectionID: Int64, codeVersion: String) -> BookmarkedSection? {
        guard let detail = loadSectionDetail(sectionID: sectionID) else { return nil }
        return BookmarkedSection(
            id: detail.id,
            codeVersion: codeVersion,
            codeSectionID: detail.codeSectionID,
            codeSectionName: codeSectionName(id: detail.codeSectionID),
            chapterNumber: detail.chapterNumber,
            chapterTitle: detail.chapterTitle,
            sectionNumber: detail.sectionNumber,
            title: detail.title,
            previewText: detail.officialText.evidenceExcerpt(
                sectionNumber: detail.sectionNumber,
                title: detail.title
            ),
            kind: detail.kind,
            isBookmarked: true,
            bookmarkedAt: Date()
        )
    }

    func isBookmarked(sectionID: Int64) -> Bool {
        guard selectedVersion != nil, userContentRepository != nil else { return false }
        return bookmarkedSectionIDs.contains(sectionID)
    }

    func noteBody(sectionID: Int64) -> String {
        guard let selectedVersion, let userContentRepository else { return "" }
        return (try? userContentRepository.noteBody(sectionID: sectionID, codeVersion: selectedVersion.codeVersion)) ?? ""
    }

    func noteBody(sectionID: Int64, blockID: String) -> String {
        guard let selectedVersion, let userContentRepository else { return "" }
        return (try? userContentRepository.noteBody(sectionID: sectionID, blockID: blockID, codeVersion: selectedVersion.codeVersion)) ?? ""
    }

    func noteBlockIDs(sectionID: Int64) -> [String] {
        guard let selectedVersion, let userContentRepository else { return [] }
        return (try? userContentRepository.noteBlockIDs(sectionID: sectionID, codeVersion: selectedVersion.codeVersion)) ?? []
    }

    @discardableResult
    func saveNote(sectionID: Int64, body: String) -> NoteSaveResult {
        saveNote(sectionID: sectionID, blockID: "", body: body)
    }

    @discardableResult
    func saveNote(sectionID: Int64, blockID: String, body: String) -> NoteSaveResult {
        let normalizedBlockID = blockID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let selectedVersion, let userContentRepository else {
            let message = "The note could not be saved because code content is unavailable."
            statusMessage = message
            return .failed(persistedBody: "", message: message)
        }
        do {
            let existingBody = try userContentRepository.noteBody(sectionID: sectionID, blockID: normalizedBlockID, codeVersion: selectedVersion.codeVersion)
            if currentPlan != .pro {
                let noteCount = try noteCountForEntitlements()
                guard !denyIfNeeded(entitlementService.canCreateNote(currentCount: noteCount)) else {
                    return .failed(
                        persistedBody: existingBody,
                        message: statusMessage ?? "The note was not saved."
                    )
                }
            }
            if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let project = readerSaveDestinationProject else {
                    requestProjectSelection(sectionID: sectionID, blockID: normalizedBlockID, noteBody: body)
                    return .failed(persistedBody: existingBody, message: "Choose a Project to save this note.")
                }
                if !(folderMembership[sectionID] ?? []).contains(project.id) {
                    let ids = Set(folderMembership[sectionID] ?? []).union([project.id])
                    guard saveSection(sectionID: sectionID, toFolderIDs: ids) else {
                        return .failed(persistedBody: existingBody, message: statusMessage ?? "The Project could not be saved.")
                    }
                }
            }
            // Persist every edit immediately, but debounce the heavier Saved
            // and Project evidence rebuild until typing pauses. This keeps
            // visible rows, counts, previews, and Reader decorations current
            // without rebuilding them for every keystroke.
            try userContentRepository.saveNote(sectionID: sectionID, blockID: normalizedBlockID, codeVersion: selectedVersion.codeVersion, body: body)
            scheduleSavedPresentationRefresh()
            scheduleUserContentAutoSync()
            // A temporary card may close before its presentation debounce fires.
            // Hand the persisted mutation to the durable account sync owner now.
            if !ownsAccountSync {
                NotificationCenter.default.post(name: .permitextSavedWorkDidChange, object: self)
            }
            return .saved
        } catch {
            statusMessage = error.localizedDescription
            let persistedBody = (try? userContentRepository.noteBody(
                sectionID: sectionID,
                blockID: normalizedBlockID,
                codeVersion: selectedVersion.codeVersion
            )) ?? ""
            return .failed(persistedBody: persistedBody, message: error.localizedDescription)
        }
    }

    func clearAllBookmarks() {
        guard let userContentRepository else { return }
        do {
            try userContentRepository.clearAllBookmarks()
            dismissSavedRemovalUndo()
            refreshBookmarks()
            scheduleUserContentAutoSync()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    var settingsSavedPassageCount: Int { (try? userContentRepository?.totalBookmarkCount()) ?? 0 }
    var settingsNoteCount: Int { (try? userContentRepository?.totalNoteCount()) ?? 0 }

    func clearAllNotes() {
        guard let userContentRepository else { return }
        do {
            let versions = Set(UserContentSyncCodeVersion.allCanonicalNYC + availableVersions.map { UserContentSyncCodeVersion.server($0.codeVersion) } + (try userContentRepository.savedCodeVersions()).map { UserContentSyncCodeVersion.server($0) })
            for version in versions { try userContentRepository.clearNotes(codeVersion: version) }
            refreshBookmarks()
            scheduleUserContentAutoSync()
        } catch { statusMessage = error.localizedDescription }
    }

    private func openSelectedContent(versionFileName: String? = nil, codeSectionID: Int64? = nil) {
        contentLoadTask?.cancel()
        loadingContentVersionFileName = nil
        startupWarmupTask?.cancel()
        let hasLoadedContent = isInitialContentLoaded && (authoredCodeStore != nil || codeDatabase != nil)
        let requestedVersion = versionFileName.flatMap { requested in
            availableVersions.first { $0.fileName == requested }
        } ?? selectedVersion
        initialLoadProgress = 0
        guard let selectedVersion = requestedVersion else {
            codeSections = []
            selectedCodeSectionID = nil
            chapters = []
            searchResults = []
            bookmarks = []
            codeDatabase = nil
            authoredCodeStore = nil
            statusMessage = "Bundle authored content or a generated SQLite database to browse code content."
            initialLoadProgress = 1
            isInitialContentLoaded = true
            return
        }

        // Keep the currently readable snapshot and tab hierarchy alive until
        // its replacement is ready. The selected edition changes atomically
        // with the content, so old text never receives a new edition heading.
        statusMessage = hasLoadedContent ? nil : "Loading \(selectedVersion.displayName)..."
        loadingContentVersionFileName = selectedVersion.fileName

        switch selectedVersion.contentKind {
        case .sqlite:
            contentLoadTask = Task { [weak self] in
                guard let self else { return }
                defer { if !Task.isCancelled { self.loadingContentVersionFileName = nil } }
                do {
                    let snapshot = try await Task.detached(priority: .userInitiated) {
                        try Self.loadSQLiteContentSnapshot(version: selectedVersion)
                    }.value
                    #if DEBUG
                    await self.debugBeforeContentPublication?(selectedVersion.fileName)
                    #endif
                    guard !Task.isCancelled else { return }

                    self.clearCaches()
                    self.selectedVersionFileName = selectedVersion.fileName
                    self.authoredCodeStore = nil
                    self.codeSections = []
                    self.selectedCodeSectionID = nil
                    self.searchResults = []
                    self.codeDatabase = snapshot.database
                    self.sqliteChapterLoader = snapshot.loader
                    self.initialLoadProgress = 0.35
                    self.chapters = snapshot.chapters
                    self.persistContinuityContext()
                    self.refreshBookmarks(deferRowHydration: true)
                    self.preloadLastOpenedChapterIfNeeded()
                    self.statusMessage = nil
                    self.initialLoadProgress = 1
                    self.isInitialContentLoaded = true
                    self.startupWarmupTask = Task { [weak self] in
                        guard let self else { return }
                        await self.prewarmSQLiteContent(chapters: snapshot.chapters)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    if hasLoadedContent {
                        self.statusMessage = error.localizedDescription
                        self.initialLoadProgress = 1
                        return
                    }
                    self.codeSections = []
                    self.selectedCodeSectionID = nil
                    self.chapters = []
                    self.searchResults = []
                    self.bookmarks = []
                    self.codeDatabase = nil
                    self.sqliteChapterLoader = nil
                    self.authoredCodeStore = nil
                    self.statusMessage = error.localizedDescription
                    self.initialLoadProgress = 1
                    self.isInitialContentLoaded = true
                }
            }
        case .authored:
            let selectedCodeSectionID = codeSectionID ?? self.selectedCodeSectionID
                ?? storedCodeSectionID()
            let reusableStore = sharedAccountLibrary?.reusableAuthoredStore(for: selectedVersion)
            contentLoadTask = Task { [weak self] in
                guard let self else { return }
                defer { if !Task.isCancelled { self.loadingContentVersionFileName = nil } }
                do {
                    let snapshot = try await Task.detached(priority: .userInitiated) {
                        try Self.loadAuthoredContentSnapshot(
                            version: selectedVersion,
                            selectedCodeSectionID: selectedCodeSectionID,
                            reusableStore: reusableStore
                        )
                    }.value
                    #if DEBUG
                    await self.debugBeforeContentPublication?(selectedVersion.fileName)
                    #endif
                    guard !Task.isCancelled else { return }

                    self.clearCaches()
                    self.selectedVersionFileName = selectedVersion.fileName
                    self.initialLoadProgress = 0.35
                    self.codeDatabase = nil
                    self.sqliteChapterLoader = nil
                    self.authoredCodeStore = snapshot.store
                    self.codeSections = snapshot.codeSections
                    self.selectedCodeSectionID = snapshot.resolvedCodeSectionID
                    self.chapters = snapshot.chapters
                    self.searchResults = []
                    self.persistContinuityContext()
                    self.refreshBookmarks(deferRowHydration: true)
                    self.preloadLastOpenedChapterIfNeeded()
                    self.statusMessage = nil
                    self.initialLoadProgress = 1
                    self.isInitialContentLoaded = true
                    // The owning library already warms this shared store. An independent
                    // Reader still preloads its own last chapter above and schedules its
                    // own visible chapters when its tab becomes active.
                    if let owner = self.sharedAccountLibrary,
                       owner.authoredCodeStore === snapshot.store,
                       owner.selectedTab != .browseSecondary {
                        return
                    }
                    self.startupWarmupTask = Task(priority: .utility) { [weak self] in
                        guard let self, !Task.isCancelled else { return }
                        await self.prewarmAuthoredContent(
                            version: selectedVersion,
                            chapters: snapshot.chapters,
                            store: snapshot.store
                        )
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    if hasLoadedContent {
                        self.statusMessage = error.localizedDescription
                        self.initialLoadProgress = 1
                        return
                    }
                    self.codeSections = []
                    self.selectedCodeSectionID = nil
                    self.chapters = []
                    self.searchResults = []
                    self.bookmarks = []
                    self.codeDatabase = nil
                    self.sqliteChapterLoader = nil
                    self.authoredCodeStore = nil
                    self.statusMessage = error.localizedDescription
                    self.initialLoadProgress = 1
                    self.isInitialContentLoaded = true
                }
            }
        }
    }

    private nonisolated static func loadSQLiteContentSnapshot(
        version: BundledCodeVersion
    ) throws -> SQLiteContentSnapshot {
        let database = try CodeDatabase(databaseURL: version.fileURL, locator: BundleDatabaseLocator())
        let loader = try SQLiteChapterLoader(databaseURL: version.fileURL)
        let chapters = try database.chapters()
        return SQLiteContentSnapshot(database: database, loader: loader, chapters: chapters)
    }

    private nonisolated static func loadAuthoredContentSnapshot(
        version: BundledCodeVersion,
        selectedCodeSectionID: Int64?,
        reusableStore: AuthoredCodeStore? = nil
    ) throws -> AuthoredContentSnapshot {
        let store = try reusableStore ?? AuthoredCodeStore(
            jsonURL: version.fileURL,
            codeID: version.authoredCodeID,
            jurisdictionID: version.jurisdictionID
        )
        let availableCodeSections = store.codeSections()
        let resolvedCodeSectionID = availableCodeSections.contains(where: { $0.id == selectedCodeSectionID })
            ? selectedCodeSectionID
            : availableCodeSections.first?.id
        let authoredChapters = store.chapters(codeSectionID: resolvedCodeSectionID)
        let chapters = authoredChapters + Self.htmlOnlyAppendixChapters(
            version: version,
            codeSectionID: resolvedCodeSectionID,
            existingChapters: authoredChapters
        )
        return AuthoredContentSnapshot(
            store: store,
            codeSections: Self.sortedCodeSections(availableCodeSections),
            resolvedCodeSectionID: resolvedCodeSectionID,
            chapters: chapters
        )
    }

    private func storedCodeSectionID() -> Int64? {
        continuityStore.load().selectedCodeSectionID
    }

    private nonisolated static func inlineHTMLTextBlock(
        html: String,
        fallbackText: String,
        theme: ReaderTheme
    ) -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = theme.lineSpacing
        paragraphStyle.paragraphSpacing = theme.paragraphSpacing

        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: theme.bodyFont,
            .foregroundColor: UIColor.label,
            .paragraphStyle: paragraphStyle
        ]
        let attributed = NSMutableAttributedString(string: "", attributes: baseAttributes)
        var styleStack: [(bold: Bool, italic: Bool)] = [(false, false)]
        var cursor = html.startIndex

        while cursor < html.endIndex {
            guard let tagRange = html.range(of: #"<[^>]+>"#, options: .regularExpression, range: cursor..<html.endIndex) else {
                appendHTMLText(String(html[cursor..<html.endIndex]), to: attributed, style: styleStack.last ?? (false, false), theme: theme, paragraphStyle: paragraphStyle)
                break
            }

            appendHTMLText(String(html[cursor..<tagRange.lowerBound]), to: attributed, style: styleStack.last ?? (false, false), theme: theme, paragraphStyle: paragraphStyle)
            let tag = String(html[tagRange])
            let lowercasedTag = tag.lowercased()

            if lowercasedTag.hasPrefix("<br") || lowercasedTag.hasPrefix("</div") || lowercasedTag.hasPrefix("</p") || lowercasedTag.hasPrefix("</li") {
                appendNewlineIfNeeded(to: attributed, attributes: baseAttributes)
            } else if lowercasedTag.hasPrefix("<b") || lowercasedTag.hasPrefix("<strong") {
                let current = styleStack.last ?? (false, false)
                styleStack.append((true, current.italic))
            } else if lowercasedTag.hasPrefix("</b") || lowercasedTag.hasPrefix("</strong") {
                if styleStack.count > 1 { styleStack.removeLast() }
            } else if lowercasedTag.hasPrefix("<i") || lowercasedTag.hasPrefix("<em") {
                let current = styleStack.last ?? (false, false)
                styleStack.append((current.bold, true))
            } else if lowercasedTag.hasPrefix("</i") || lowercasedTag.hasPrefix("</em") {
                if styleStack.count > 1 { styleStack.removeLast() }
            } else if lowercasedTag.contains("font-weight: bold") || lowercasedTag.contains("font-weight:bold") || lowercasedTag.contains("font-style: italic") || lowercasedTag.contains("font-style:italic") {
                let current = styleStack.last ?? (false, false)
                styleStack.append((
                    current.bold || lowercasedTag.contains("font-weight: bold") || lowercasedTag.contains("font-weight:bold"),
                    current.italic || lowercasedTag.contains("font-style: italic") || lowercasedTag.contains("font-style:italic")
                ))
            } else if lowercasedTag.hasPrefix("</span") {
                if styleStack.count > 1 { styleStack.removeLast() }
            }

            cursor = tagRange.upperBound
        }

        normalizeInlineHTMLAttributedText(in: attributed)
        trimWhitespace(in: attributed)
        if attributed.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            attributed.append(NSAttributedString(string: fallbackText, attributes: baseAttributes))
        }
        return attributed
    }

    private nonisolated static func appendHTMLText(
        _ rawText: String,
        to attributed: NSMutableAttributedString,
        style: (bold: Bool, italic: Bool),
        theme: ReaderTheme,
        paragraphStyle: NSParagraphStyle
    ) {
        let decoded = decodeInlineHTMLEntities(rawText)
            .replacingOccurrences(of: #"\r\n?"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"\n+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t\f]+"#, with: " ", options: .regularExpression)
        guard !decoded.isEmpty else { return }

        let font: UIFont
        if style.bold && style.italic,
           let descriptor = theme.boldFont.fontDescriptor.withSymbolicTraits([.traitBold, .traitItalic]) {
            font = UIFont(descriptor: descriptor, size: theme.fontSize)
        } else if style.bold {
            font = theme.boldFont
        } else if style.italic {
            font = theme.italicFont
        } else {
            font = theme.bodyFont
        }

        attributed.append(
            NSAttributedString(
                string: decoded,
                attributes: [
                    .font: font,
                    .foregroundColor: UIColor.label,
                    .paragraphStyle: paragraphStyle
                ]
            )
        )
    }

    private nonisolated static func normalizeInlineHTMLAttributedText(
        in attributed: NSMutableAttributedString
    ) {
        let fullRange = NSRange(location: 0, length: attributed.length)
        guard fullRange.length > 0 else { return }

        let replacements: [(pattern: String, template: String)] = [
            (#"[ \t]+\n"#, "\n"),
            (#"\n{3,}"#, "\n\n"),
            (#"\n([\.\,\;\:\)])"#, "$1"),
            (#"([\(])\n"#, "$1"),
            (#"([^\n])\n((?!\d+(?:\.\d+)+\s|[a-z]\.\s|\d+\.\s)[a-z0-9])"#, "$1 $2"),
            (#" {2,}"#, " ")
        ]

        for (pattern, template) in replacements {
            guard let expression = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            expression.replaceMatches(
                in: attributed.mutableString,
                options: [],
                range: NSRange(location: 0, length: attributed.length),
                withTemplate: template
            )
        }
    }

    private nonisolated static func appendNewlineIfNeeded(
        to attributed: NSMutableAttributedString,
        attributes: [NSAttributedString.Key: Any]
    ) {
        guard !attributed.string.hasSuffix("\n") else { return }
        attributed.append(NSAttributedString(string: "\n", attributes: attributes))
    }

    private nonisolated static func decodeInlineHTMLEntities(_ text: String) -> String {
        var decoded = text
        let replacements = [
            "&nbsp;": " ",
            "&#160;": " ",
            "&amp;": "&",
            "&lt;": "<",
            "&gt;": ">",
            "&quot;": "\"",
            "&#39;": "'",
            "&#176;": "°",
            "&#8211;": "-",
            "&#8212;": "-",
            "&#8216;": "'",
            "&#8217;": "'",
            "&#8220;": "\"",
            "&#8221;": "\""
        ]
        for (entity, replacement) in replacements {
            decoded = decoded.replacingOccurrences(of: entity, with: replacement)
        }
        return decoded
    }

    private nonisolated static func trimWhitespace(in attributed: NSMutableAttributedString) {
        while attributed.length > 0,
              let first = attributed.string.first,
              first.isWhitespace {
            attributed.deleteCharacters(in: NSRange(location: 0, length: 1))
        }
        while attributed.length > 0,
              let last = attributed.string.last,
              last.isWhitespace {
            attributed.deleteCharacters(in: NSRange(location: attributed.length - 1, length: 1))
        }
    }

    private nonisolated static func htmlOnlyAppendixChapters(
        version: BundledCodeVersion,
        codeSectionID: Int64?,
        existingChapters: [CodeChapter]
    ) -> [CodeChapter] {
        guard let authoredHTMLBundlePath = version.authoredHTMLBundlePath else { return [] }

        let existingNumbers = Set(existingChapters.map { $0.chapterNumber.uppercased() })
        let chaptersURL = version.fileURL
            .deletingLastPathComponent()
            .appendingPathComponent("chapters", isDirectory: true)
        guard let chapterURLs = try? FileManager.default.contentsOfDirectory(
            at: chaptersURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            _ = authoredHTMLBundlePath
            return []
        }

        return chapterURLs.compactMap { url -> CodeChapter? in
            guard url.pathExtension.lowercased() == "html" else { return nil }
            let chapterNumber = url.deletingPathExtension().lastPathComponent.uppercased()
            guard chapterNumber.rangeOfCharacter(from: .letters) != nil,
                  existingNumbers.contains(chapterNumber) == false
            else {
                return nil
            }

            return CodeChapter(
                id: Self.syntheticChapterID(for: chapterNumber),
                codeSectionID: codeSectionID,
                chapterNumber: chapterNumber,
                title: Self.htmlChapterTitle(in: url, chapterNumber: chapterNumber)
            )
        }
        .sorted {
            $0.chapterNumber.compare($1.chapterNumber, options: [.numeric, .caseInsensitive]) == .orderedAscending
        }
    }

    private nonisolated static func syntheticChapterID(for chapterNumber: String) -> Int64 {
        let value = chapterNumber.unicodeScalars.reduce(Int64(0)) { partial, scalar in
            partial * 31 + Int64(scalar.value)
        }
        return -1_000_000 - value
    }

    private nonisolated static func slug(_ value: String) -> String {
        let lowercased = value.lowercased()
        let replaced = lowercased.replacingOccurrences(
            of: #"[^a-z0-9]+"#,
            with: "-",
            options: .regularExpression
        )
        return replaced.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    private nonisolated static func syntheticSectionID(for chapterNumber: String, sectionNumber: String) -> Int64 {
        let value = "\(chapterNumber):\(sectionNumber)".unicodeScalars.reduce(Int64(0)) { partial, scalar in
            partial * 31 + Int64(scalar.value)
        }
        return -2_000_000 - value
    }

    private nonisolated static func htmlChapterTitle(in url: URL, chapterNumber: String) -> String {
        guard let html = try? String(contentsOf: url, encoding: .utf8),
              let expression = try? NSRegularExpression(
                pattern: #"<div\s+id="[^"]+"[^>]*class="[^"]*Subarticle[^"]*"[^>]*>.*?<h6[^>]*>(.*?)</h6>"#,
                options: [.caseInsensitive, .dotMatchesLineSeparators]
              )
        else {
            return "Appendix \(chapterNumber)"
        }

        let nsHTML = html as NSString
        let range = NSRange(location: 0, length: nsHTML.length)
        guard let match = expression.firstMatch(in: html, range: range),
              match.numberOfRanges > 1
        else {
            return "Appendix \(chapterNumber)"
        }

        let heading = nsHTML.substring(with: match.range(at: 1))
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#160;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"^#-+\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let appendixPrefix = "Appendix \(chapterNumber)"
        if heading.localizedCaseInsensitiveCompare(appendixPrefix) == .orderedSame {
            return appendixPrefix
        }
        if heading.lowercased().hasPrefix((appendixPrefix + ":").lowercased()) {
            return heading
                .dropFirst((appendixPrefix + ":").count)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return heading
    }

    private func prewarmAuthoredContent(
        version: BundledCodeVersion,
        chapters: [CodeChapter],
        store: AuthoredCodeStore
    ) async {
        let signpostID = OSSignpostID(log: AppSignpost.startup)
        let beganAt = ProcessInfo.processInfo.systemUptime
        os_signpost(
            .begin,
            log: AppSignpost.startup,
            name: "backgroundWarmup",
            signpostID: signpostID,
            "%{public}s",
            "authored"
        )
        defer {
            let elapsedMilliseconds = max(
                0,
                Int((ProcessInfo.processInfo.systemUptime - beganAt) * 1_000)
            )
            os_signpost(
                .end,
                log: AppSignpost.startup,
                name: "backgroundWarmup",
                signpostID: signpostID,
                "authored milliseconds=%{public}d",
                elapsedMilliseconds
            )
            os_log(
                .info,
                log: AppSignpost.startup,
                "backgroundWarmup authored milliseconds=%{public}d",
                elapsedMilliseconds
            )
        }
        guard !Task.isCancelled, let preferences = activeCodeSources,
              Self.allowedSearchCategoryIDs(version: version, categories: store.codeSections(), preferences: preferences)?.isEmpty != true else { return }
        // Warm the search index in the background so the first search doesn't
        // pay the cost of reading + JSON-decoding the 3 MB searchIndex.json on
        // the user's first keystroke.
        await Task.detached(priority: .background) {
            store.warmSearchIndex()
        }.value

        await prewarmStartupPriorityChapters(chapters)
        // Do not sweep the first section of every chapter here. Missing prepared
        // blocks can make that background pass synthesize whole-chapter HTML,
        // keeping the app CPU-bound long after its first usable content appears.
    }

    private func prewarmSQLiteContent(chapters: [CodeChapter]) async {
        let signpostID = OSSignpostID(log: AppSignpost.startup)
        let beganAt = ProcessInfo.processInfo.systemUptime
        os_signpost(
            .begin,
            log: AppSignpost.startup,
            name: "backgroundWarmup",
            signpostID: signpostID,
            "%{public}s",
            "sqlite"
        )
        defer {
            let elapsedMilliseconds = max(
                0,
                Int((ProcessInfo.processInfo.systemUptime - beganAt) * 1_000)
            )
            os_signpost(
                .end,
                log: AppSignpost.startup,
                name: "backgroundWarmup",
                signpostID: signpostID,
                "sqlite milliseconds=%{public}d",
                elapsedMilliseconds
            )
            os_log(
                .info,
                log: AppSignpost.startup,
                "backgroundWarmup sqlite milliseconds=%{public}d",
                elapsedMilliseconds
            )
        }
        await prewarmStartupPriorityChapters(chapters)

        guard let sqliteChapterLoader else { return }
        do {
            let sectionIDs = try await sqliteChapterLoader.firstSectionIDs(chapterIDs: chapters.map(\.id))
            await prewarmSectionDetails(sectionIDs)
        } catch {
            #if DEBUG
            print("permitext diagnostics: SQLite startup warmup failed: \(error.localizedDescription)")
            #endif
        }
    }

    private func prewarmStartupPriorityChapters(_ chapters: [CodeChapter]) async {
        guard !Task.isCancelled else { return }
        let prioritized = startupPriorityChapters(from: chapters.filter(browseChapterFilter()))
        speculativeChapterIDs = Set(prioritized.map(\.id))
        guard !prioritized.isEmpty else { return }

        for chapter in prioritized {
            if Task.isCancelled { return }
            await warmChapterReaderEntry(chapter: chapter, sectionLimit: 8)
            if !isInitialContentLoaded {
                initialLoadProgress = min(0.72, initialLoadProgress + 0.04)
            }
            await Task.yield()
        }
    }

    private func startupPriorityChapters(from chapters: [CodeChapter]) -> [CodeChapter] {
        guard !chapters.isEmpty else { return [] }

        var prioritized: [CodeChapter] = []
        let lastOpenedChapterID = continuityStore.load().lastOpenedChapterID

        func append(_ chapter: CodeChapter?) {
            guard let chapter,
                  prioritized.count < NativeReaderDocumentStore.preparedDocumentCountLimit,
                  prioritized.contains(where: { $0.id == chapter.id }) == false
            else {
                return
            }
            prioritized.append(chapter)
        }

        append(chapters.first { $0.id == lastOpenedChapterID })
        // Resolve recent identities from lightweight catalog summaries, never
        // rich passage decoding. Ignore history from another edition.
        if let authoredCodeStore, let version = selectedVersion?.codeVersion {
            let recentIDs = recentlyViewedSections
                .filter { $0.sourceVersion.map(UserContentSyncCodeVersion.server) == UserContentSyncCodeVersion.server(version) }
                .sorted { $0.viewedAt > $1.viewedAt }
                .map(\.sectionID)
            // The store already indexes section identities. Rebuilding an all-section
            // map here blocks the main actor whenever chapter cards resume warming.
            let candidates = Dictionary(chapters.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for sectionID in recentIDs {
                guard prioritized.count < NativeReaderDocumentStore.preparedDocumentCountLimit else { break }
                guard let target = authoredCodeStore.readerTarget(sectionID: sectionID) else { continue }
                append(candidates[target.chapter.id])
            }
        }
        append(chapters.first)
        for chapter in chapters.prefix(NativeReaderDocumentStore.preparedDocumentCountLimit) {
            append(chapter)
        }

        return prioritized
    }

    private func warmChapterReaderEntry(chapter: CodeChapter, sectionLimit: Int) async {
        guard !Task.isCancelled else { return }
        if let htmlTarget = authoredHTMLWarmupTarget(for: chapter) {
            if let route = await NativeReaderDocumentStore.shared.rolloutRoute(for: htmlTarget.chapterURL),
               let _ = try? await NativeReaderDocumentStore.shared.loadPreparedDocument(for: route, speculative: true) {
                guard !Task.isCancelled else { return }
                warmedChapterIDs.insert(chapter.id)
                return
            }
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .utility) {
                PreparedChapterHTMLCache.preload(
                    chapterURL: htmlTarget.chapterURL,
                    readAccessURL: htmlTarget.readAccessURL
                )
                _ = PublishedHTMLContentStore.anchors(in: htmlTarget.chapterURL)
            }.value
            guard !Task.isCancelled else { return }
        }

        let descriptors = await chapterBlockDescriptors(for: chapter)
        guard !Task.isCancelled else { return }
        guard !descriptors.isEmpty else {
            warmedChapterIDs.insert(chapter.id)
            return
        }

        let sectionIDs = Array(descriptors.prefix(sectionLimit).map(\.sectionID))
        let details = await loadSectionDetailsAsync(sectionIDs: sectionIDs)
        guard !Task.isCancelled else { return }

        if authoredHTMLWarmupTarget(for: chapter) == nil {
            for detail in details {
                if Task.isCancelled { return }
                _ = await chapterBodyNSTextAsync(for: detail)
            }
        }

        guard !Task.isCancelled else { return }
        warmedChapterIDs.insert(chapter.id)
    }

    private func authoredHTMLWarmupTarget(for chapter: CodeChapter) -> (chapterURL: URL, readAccessURL: URL)? {
        guard selectedVersion?.contentKind == .authored else { return nil }
        let htmlStore = authoredHTMLStore(for: chapter)
        guard let chapterURL = htmlStore.chapterURL(chapterNumber: chapter.chapterNumber),
              let readAccessURL = htmlStore.readAccessURL()
        else {
            return nil
        }
        return (chapterURL, readAccessURL)
    }

    private func prewarmSectionDetails(_ sectionIDs: [Int64]) async {
        guard !sectionIDs.isEmpty else { return }

        let batchSize = 24
        let total = max(sectionIDs.count, 1)
        var loadedCount = 0
        for startIndex in stride(from: 0, to: sectionIDs.count, by: batchSize) {
            if Task.isCancelled { return }
            let endIndex = min(startIndex + batchSize, sectionIDs.count)
            let batch = Array(sectionIDs[startIndex..<endIndex])
            _ = await loadSectionDetailsAsync(sectionIDs: batch)
            loadedCount += batch.count
            let progress = Double(loadedCount) / Double(total)
            if !isInitialContentLoaded {
                initialLoadProgress = min(0.9, 0.55 + (progress * 0.35))
            }
            await Task.yield()
        }
    }

    private func formattedNSAttributedText(for detail: ReaderSectionDetail) -> NSAttributedString {
        NSAttributedString(Self.formattedText(detail: detail, theme: readerTheme))
    }

    private nonisolated static func chapterBodyText(detail: ReaderSectionDetail, theme: ReaderTheme) -> AttributedString {
        let formatted = formattedText(detail: detail, theme: theme)
        let attributed = NSAttributedString(formatted)
        let bodyRange = chapterBodyRange(for: detail, in: attributed.string as NSString)

        guard bodyRange.length > 0 else {
            return AttributedString(fallbackChapterBodyText(for: detail, formattedText: attributed))
        }

        return AttributedString(attributed.attributedSubstring(from: bodyRange))
    }

    private nonisolated static let sharedFormattingEngine = FormattingEngine()

    private nonisolated static func formattedText(detail: ReaderSectionDetail, theme: ReaderTheme) -> AttributedString {
        let formattingEngine = sharedFormattingEngine
        if let richTextOverrideData = detail.richTextOverrideData,
           let richText = formattingEngine.renderRichTextOverride(
            richTextOverrideData,
            theme: theme
           ) {
            return richText
        }

        return formattingEngine.render(
            officialText: detail.officialText,
            spans: detail.textSpans,
            theme: theme
        )
    }

    private nonisolated static func chapterBodyRange(for detail: ReaderSectionDetail, in text: NSString) -> NSRange {
        guard text.length > 0 else {
            return NSRange(location: 0, length: 0)
        }

        var location = 0

        while location < text.length {
            let lineRange = text.lineRange(for: NSRange(location: location, length: 0))
            let trimmedLine = trimmedLine(for: lineRange, in: text)

            if trimmedLine.isEmpty || isSectionMetadataLine(trimmedLine) {
                location = lineRange.location + lineRange.length
                continue
            }

            if isNumberedTitleLine(trimmedLine, detail: detail) {
                location = lineRange.location + lineRange.length
                continue
            }

            break
        }

        while location < text.length {
            let character = text.substring(with: NSRange(location: location, length: 1))
            if character.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                location += 1
            } else {
                break
            }
        }

        return NSRange(location: location, length: max(text.length - location, 0))
    }

    private nonisolated static func trimmedLine(for lineRange: NSRange, in text: NSString) -> String {
        var contentLength = lineRange.length

        while contentLength > 0 {
            let lastCharacterRange = NSRange(location: lineRange.location + contentLength - 1, length: 1)
            let character = text.substring(with: lastCharacterRange)
            if character == "\n" || character == "\r" {
                contentLength -= 1
            } else {
                break
            }
        }

        guard contentLength > 0 else { return "" }
        let contentRange = NSRange(location: lineRange.location, length: contentLength)
        return text.substring(with: contentRange).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func isSectionMetadataLine(_ line: String) -> Bool {
        let normalized = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return false }
        if normalized.uppercased().hasPrefix("SECTION BC") {
            return true
        }

        let punctuationTrimmed = normalized.trimmingCharacters(in: CharacterSet(charactersIn: ".:;-"))
        let hasLetters = punctuationTrimmed.unicodeScalars.contains { CharacterSet.letters.contains($0) }
        return hasLetters && punctuationTrimmed == punctuationTrimmed.uppercased() && !punctuationTrimmed.contains(".")
    }

    private nonisolated static func isNumberedTitleLine(_ line: String, detail: ReaderSectionDetail) -> Bool {
        let normalized = normalizedTitleLine(line)
        let expected = normalizedTitleLine("\(detail.sectionNumber) \(detail.displayTitle)")
        return normalized == expected
    }

    private nonisolated static func normalizedTitleLine(_ line: String) -> String {
        line
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".:;-"))
            .lowercased()
    }

    private nonisolated static func fallbackChapterBodyText(
        for detail: ReaderSectionDetail,
        formattedText: NSAttributedString
    ) -> NSAttributedString {
        if detail.kind == .textBlock || !detail.contentBlocks.isEmpty {
            return formattedText
        }

        let trimmedText = formattedText.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            return NSAttributedString(string: "")
        }

        return formattedText
    }

    private func cachedSectionDetail(for sectionID: Int64) -> ReaderSectionDetail? {
        sectionDetailCache.object(forKey: NSNumber(value: sectionID))?.detail
    }

    private func storeSectionDetailInCache(_ detail: ReaderSectionDetail, sectionID: Int64) {
        sectionDetailCache.setObject(
            CachedReaderSectionDetail(detail),
            forKey: NSNumber(value: sectionID),
            cost: Self.sectionDetailMemoryCost(detail)
        )
    }

    private func clearCaches() {
        if sharedAccountLibrary != nil { hasDeferredSavedPresentation = true }
        lastChapterPreloadTask?.cancel()
        codeSectionWarmupTask?.cancel()
        chapterWarmupTasks.values.forEach { $0.cancel() }
        lastChapterPreloadTask = nil
        codeSectionWarmupTask = nil
        chapterWarmupTasks.removeAll()
        speculativeChapterIDs.removeAll()
        warmedChapterIDs.removeAll()
        sectionsCache.removeAll()
        sectionGroupsCache.removeAll()
        sectionDetailCache.removeAllObjects()
        formattedNSTextCache.removeAllObjects()
        chapterBodyNSTextCache.removeAllObjects()
        bookmarkedSectionIDs.removeAll()
        resetSearchForContentReplacement()
    }

    private func resetSearchForContentReplacement() {
        // A queued partial publication must lose ownership before cancellation.
        // The separate revision resubmits the retained query even when the same
        // Reader edition is replaced without changing its selection identity.
        allEditionSearchGeneration = UUID()
        searchTask?.cancel()
        activeSearchWorkTask?.cancel()
        searchTask = nil
        activeSearchWorkTask = nil
        searchResults = []
        allEditionSearchSections = []
        allEditionSearchError = nil
        allEditionSearchWarnings = []
        isSearchInProgress = false
        searchContentRevision = UUID()
    }

    func suspendReaderWarmups() {
        lastChapterPreloadTask?.cancel()
        codeSectionWarmupTask?.cancel()
        chapterWarmupTasks.values.forEach { $0.cancel() }
        startupWarmupTask?.cancel()
        lastChapterPreloadTask = nil
        codeSectionWarmupTask = nil
        chapterWarmupTasks.removeAll(keepingCapacity: false)
        speculativeChapterIDs.removeAll()
        startupWarmupTask = nil
    }

    func handleMemoryWarning() {
        suspendReaderWarmups()
        // Search and independent readers can share the same authored store.
        // Purge each retained instance once without dropping active content,
        // durable Saved state, or the lightweight catalog/search indexes.
        var purgedStores: Set<ObjectIdentifier> = []
        for store in [authoredCodeStore].compactMap({ $0 }) + Array(allEditionSearchStores.values) {
            guard purgedStores.insert(ObjectIdentifier(store)).inserted else { continue }
            store.purgeRecreatableCaches()
        }
        sectionDetailCache.removeAllObjects()
        formattedNSTextCache.removeAllObjects()
        chapterBodyNSTextCache.removeAllObjects()
        warmedChapterIDs.removeAll(keepingCapacity: false)
        os_signpost(.event, log: AppSignpost.memory, name: "readerCachesPurged")
    }

    private static func formattedTextCacheKey(sectionID: Int64, theme: ReaderTheme) -> NSString {
        "\(sectionID)|\(theme.hashValue)" as NSString
    }

    private static func sectionDetailMemoryCost(_ detail: ReaderSectionDetail) -> Int {
        var cost = stringMemoryCost(detail.officialText)
            + stringMemoryCost(detail.title)
            + stringMemoryCost(detail.chapterTitle)
        for block in detail.contentBlocks {
            cost += stringMemoryCost(block.html ?? "")
            cost += stringMemoryCost(block.plainText ?? "")
            cost += stringMemoryCost(block.caption ?? "")
        }
        for table in detail.tableBlocks {
            cost += stringMemoryCost(table.caption ?? "")
            cost += table.cells.reduce(0) { $0 + stringMemoryCost($1.plainText) + stringMemoryCost($1.html) }
        }
        return max(cost, 1)
    }

    private static func attributedTextMemoryCost(_ value: NSAttributedString) -> Int {
        max(stringMemoryCost(value.string) * 3, 1)
    }

    private static func stringMemoryCost(_ value: String) -> Int {
        max(value.utf8.count, value.utf16.count * 2)
    }

    private func buildJurisdictions(from versions: [BundledCodeVersion]) -> [BundledJurisdiction] {
        let grouped = Dictionary(grouping: versions) { jurisdictionKey(for: $0) }
        return grouped.keys.sorted().compactMap { key in
            guard let sample = grouped[key]?.first else { return nil }
            return BundledJurisdiction(
                id: key,
                jurisdictionID: sample.jurisdictionID,
                name: sample.jurisdictionName ?? "Bundled Content"
            )
        }
    }

    private func jurisdictionKey(for version: BundledCodeVersion) -> String {
        if let jurisdictionID = version.jurisdictionID {
            return "jurisdiction-\(jurisdictionID)"
        }
        return "legacy-\(version.contentKind.rawValue)"
    }
}

struct ProjectEvidenceRemoval {
    let id: String
    let section: BookmarkedSection
    let evidence: ReaderEvidenceText
}

private struct ProjectEvidenceSectionKey: Hashable {
    let sectionID: Int64
    let codeVersion: String

    init(_ sectionID: Int64, _ codeVersion: String) {
        self.sectionID = sectionID
        self.codeVersion = UserContentSyncCodeVersion.server(codeVersion)
    }

    init(_ section: BookmarkedSection) {
        self.init(section.id, section.codeVersion)
    }
}

struct ProjectEvidenceVersionSnapshot: Sendable {
    let sectionIDsByFolderID: [Int64: [Int64]]
    let bookmarkedSectionIDs: Set<Int64>
    let notesBySectionID: [Int64: String]
    let tagsBySectionID: [Int64: [String]]
    let annotationEntries: [UserAnnotationEntry]
    let bookmarkCreatedAtBySectionID: [Int64: Date]
    var selectedExcerptsByFolderID: [Int64: [Int64: [String]]] = [:]
    var combinedCapturesByFolderID: [Int64: Set<Int64>] = [:]
}

struct ProjectPresentationSnapshot: Sendable {
    let folders: [CodeFolder]
    let versions: [String: ProjectEvidenceVersionSnapshot]
    let catalog: [BundledCodeVersion]
}

struct RecoveryEvidence: Sendable, Equatable {
    var passages = Set<String>()
    var notes = Set<String>()

    static func summary(_ folders: [CodeFolder], evidence: [Int64: RecoveryEvidence]) -> String {
        guard folders.allSatisfy({ evidence[$0.id] != nil }) else { return "Evidence counts unavailable." }
        let rows = folders.compactMap { evidence[$0.id] }
        let passages = Set(rows.flatMap { $0.passages }).count
        let notes = Set(rows.flatMap { $0.notes }).count
        return "\(passages) saved \(passages == 1 ? "passage" : "passages") · \(notes) section \(notes == 1 ? "annotation" : "annotations")"
    }
}

struct ProjectPresentationResult: Sendable, Equatable {
    let recoveryEvidence: [Int64: RecoveryEvidence]
    let rowsByFolderID: [Int64: [BookmarkedSection]]
    let recordCountByFolderID: [Int64: Int]
}

private enum ProjectPresentationSnapshotAssembler {
    static func build(
        repository: UserContentRepository,
        folders: [CodeFolder],
        catalog: [BundledCodeVersion]
    ) throws -> ProjectPresentationSnapshot {
        var sectionIDsByFolderAndVersion: [Int64: [String: [Int64]]] = [:]
        var excerptsByVersionAndFolder: [String: [Int64: [Int64: [String]]]] = [:]
        var combinedCapturesByVersionAndFolder: [String: [Int64: Set<Int64>]] = [:]
        var requiredCodeVersions = Set(try repository.savedCodeVersions())
        let storedReferences = try (repository as? UserDataStore)?.evidenceReferences(inFolders: folders.map(\.id))
        for folder in folders {
            try Task.checkCancellation()
            let references = try storedReferences?[folder.id] ?? repository.evidenceReferences(inFolder: folder.id)
            for reference in references {
                sectionIDsByFolderAndVersion[folder.id, default: [:]][reference.codeVersion, default: []]
                    .append(reference.sectionID)
                if !reference.selectedExcerpts.isEmpty {
                    excerptsByVersionAndFolder[reference.codeVersion, default: [:]][folder.id, default: [:]][reference.sectionID] =
                        reference.selectedExcerpts
                }
                if reference.includesWholeSection {
                    combinedCapturesByVersionAndFolder[reference.codeVersion, default: [:]][folder.id, default: []].insert(reference.sectionID)
                }
                requiredCodeVersions.insert(reference.codeVersion)
            }
        }

        var versions: [String: ProjectEvidenceVersionSnapshot] = [:]
        for codeVersion in requiredCodeVersions {
            try Task.checkCancellation()
            versions[codeVersion] = ProjectEvidenceVersionSnapshot(
                sectionIDsByFolderID: Dictionary(
                    uniqueKeysWithValues: folders.map { folder in
                        let ids = sectionIDsByFolderAndVersion[folder.id]?[codeVersion] ?? []
                        return (folder.id, Array(Set(ids)).sorted())
                    }
                ),
                bookmarkedSectionIDs: Set(try repository.bookmarkedSectionIDs(codeVersion: codeVersion)),
                notesBySectionID: try repository.noteEntries(codeVersion: codeVersion),
                tagsBySectionID: try repository.tagsBySectionID(codeVersion: codeVersion),
                annotationEntries: try repository.annotationEntries(codeVersion: codeVersion),
                bookmarkCreatedAtBySectionID: try repository.bookmarkCreatedAtBySectionID(codeVersion: codeVersion),
                selectedExcerptsByFolderID: excerptsByVersionAndFolder[codeVersion] ?? [:],
                combinedCapturesByFolderID: combinedCapturesByVersionAndFolder[codeVersion] ?? [:]
            )
        }

        return ProjectPresentationSnapshot(folders: folders, versions: versions, catalog: catalog)
    }
}

actor ProjectPresentationSnapshotBuilder {
    private let locator = BundleDatabaseLocator()
    private var repositoriesByPath: [String: UserDataStore] = [:]

    func build(
        databaseURL: URL,
        folders: [CodeFolder],
        availableVersions: [BundledCodeVersion]
    ) throws -> ProjectPresentationSnapshot {
        try Task.checkCancellation()
        let path = databaseURL.standardizedFileURL.path
        let repository: UserDataStore
        if let cached = repositoriesByPath[path] {
            repository = cached
        } else {
            let loaded = try UserDataStore(readOnlyDatabaseURL: databaseURL)
            repositoriesByPath[path] = loaded
            repository = loaded
        }

        let fallbackCatalog = locator.availableCodeVersions()
        let catalog = Dictionary(
            (availableVersions + fallbackCatalog).map {
                (UserContentSyncCodeVersion.server($0.codeVersion), $0)
            },
            uniquingKeysWith: { first, _ in first }
        ).values.sorted { $0.fileName < $1.fileName }
        return try repository.withReadSnapshot {
            try ProjectPresentationSnapshotAssembler.build(repository: repository, folders: folders, catalog: catalog)
        }
    }
}

enum BookmarkPresentationReducer {
    static func updatedRows(
        _ rows: [BookmarkedSection],
        sectionID: Int64,
        isBookmarked: Bool,
        newSectionRow: BookmarkedSection?
    ) -> [BookmarkedSection] {
        var foundSectionLevelRow = false
        var updated = rows.compactMap { row -> BookmarkedSection? in
            guard row.id == sectionID else { return row }
            if row.annotationBlockID.isEmpty {
                foundSectionLevelRow = true
                let hasOtherEvidence = !row.noteBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !row.tags.isEmpty
                guard isBookmarked || hasOtherEvidence else { return nil }
            }
            return row.withBookmarkState(isBookmarked)
        }

        if isBookmarked, !foundSectionLevelRow, let newSectionRow {
            updated.append(newSectionRow.withBookmarkState(true))
        }
        return updated
    }
}

private extension BookmarkedSection {
    func withBookmarkState(_ isBookmarked: Bool) -> BookmarkedSection {
        BookmarkedSection(
            id: id,
            annotationBlockID: annotationBlockID,
            annotationLabel: annotationLabel,
            codeVersion: codeVersion,
            codeSectionID: codeSectionID,
            codeSectionName: codeSectionName,
            clientID: clientID,
            ownerID: ownerID,
            visibility: visibility,
            syncState: syncState,
            updatedAt: updatedAt,
            deletedAt: deletedAt,
            chapterNumber: chapterNumber,
            chapterTitle: chapterTitle,
            sectionNumber: sectionNumber,
            title: title,
            previewText: previewText,
            kind: kind,
            isBookmarked: isBookmarked,
            noteBody: noteBody,
            tags: tags,
            bookmarkedAt: isBookmarked ? (bookmarkedAt ?? Date()) : nil
        )
    }
}

actor ProjectPresentationBuilder {
    private let locator = BundleDatabaseLocator()
    private var authoredStoresByCodeVersion: [String: AuthoredCodeStore] = [:]
    private var databasesByCodeVersion: [String: CodeDatabase] = [:]

    func buildSavedRows(_ snapshot: ProjectPresentationSnapshot) throws -> [BookmarkedSection] {
        let catalogByCanonicalVersion = Dictionary(
            snapshot.catalog.map {
                (UserContentSyncCodeVersion.server($0.codeVersion), $0)
            },
            uniquingKeysWith: { first, _ in first }
        )
        var resolved: [BookmarkedSection] = []

        for codeVersion in snapshot.versions.keys.sorted() {
            try Task.checkCancellation()
            guard let evidence = snapshot.versions[codeVersion] else { continue }
            let sectionIDs = Array(
                evidence.bookmarkedSectionIDs
                    .union(evidence.notesBySectionID.keys)
                    .union(evidence.tagsBySectionID.keys)
                    .union(evidence.annotationEntries.map(\.sectionID))
            ).sorted()
            guard !sectionIDs.isEmpty else { continue }
            let canonicalVersion = UserContentSyncCodeVersion.server(codeVersion)
            guard let bundledVersion = catalogByCanonicalVersion[canonicalVersion] else { continue }

            switch bundledVersion.contentKind {
            case .authored:
                let store: AuthoredCodeStore
                if let cached = authoredStoresByCodeVersion[canonicalVersion] {
                    store = cached
                } else {
                    let loaded = try AuthoredCodeStore(
                        jsonURL: bundledVersion.fileURL,
                        codeID: bundledVersion.authoredCodeID,
                        jurisdictionID: bundledVersion.jurisdictionID
                    )
                    authoredStoresByCodeVersion[canonicalVersion] = loaded
                    store = loaded
                }
                resolved.append(contentsOf: store.savedSections(
                    ids: sectionIDs,
                    codeVersion: codeVersion,
                    bookmarkedSectionIDs: evidence.bookmarkedSectionIDs,
                    notesBySectionID: evidence.notesBySectionID,
                    tagsBySectionID: evidence.tagsBySectionID,
                    annotationEntries: evidence.annotationEntries,
                    bookmarkCreatedAtBySectionID: evidence.bookmarkCreatedAtBySectionID
                ))
            case .sqlite:
                let database: CodeDatabase
                if let cached = databasesByCodeVersion[canonicalVersion] {
                    database = cached
                } else {
                    let loaded = try CodeDatabase(databaseURL: bundledVersion.fileURL, locator: locator)
                    databasesByCodeVersion[canonicalVersion] = loaded
                    database = loaded
                }
                resolved.append(contentsOf: try database.savedSections(
                    ids: sectionIDs,
                    codeVersion: codeVersion,
                    bookmarkedSectionIDs: evidence.bookmarkedSectionIDs,
                    notesBySectionID: evidence.notesBySectionID,
                    tagsBySectionID: evidence.tagsBySectionID,
                    annotationEntries: evidence.annotationEntries,
                    bookmarkCreatedAtBySectionID: evidence.bookmarkCreatedAtBySectionID
                ))
            }
        }

        var seenRowIDs = Set<String>()
        return BookmarkSorter.sorted(
            resolved.filter { seenRowIDs.insert($0.rowID).inserted },
            mode: .codeOrder,
            codeSectionName: { _ in "" }
        )
    }

    func build(_ snapshot: ProjectPresentationSnapshot) throws -> ProjectPresentationResult {
        var rowsByFolderID: [Int64: [BookmarkedSection]] = [:]
        var recordCountByFolderID: [Int64: Int] = [:]
        var recoveryEvidence: [Int64: RecoveryEvidence] = [:]
        let catalogByCanonicalVersion = Dictionary(
            snapshot.catalog.map {
                (UserContentSyncCodeVersion.server($0.codeVersion), $0)
            },
            uniquingKeysWith: { first, _ in first }
        )

        for folder in snapshot.folders {
            try Task.checkCancellation()
            var resolved: [BookmarkedSection] = []
            for codeVersion in snapshot.versions.keys.sorted() {
                try Task.checkCancellation()
                guard let evidence = snapshot.versions[codeVersion] else { continue }
                let sectionIDs = evidence.sectionIDsByFolderID[folder.id] ?? []
                guard !sectionIDs.isEmpty else { continue }
                let canonicalVersion = UserContentSyncCodeVersion.server(codeVersion)
                guard let bundledVersion = catalogByCanonicalVersion[canonicalVersion] else { continue }

                switch bundledVersion.contentKind {
                case .authored:
                    let store: AuthoredCodeStore
                    if let cached = authoredStoresByCodeVersion[canonicalVersion] {
                        store = cached
                    } else {
                        let loaded = try AuthoredCodeStore(
                            jsonURL: bundledVersion.fileURL,
                            codeID: bundledVersion.authoredCodeID,
                            jurisdictionID: bundledVersion.jurisdictionID
                        )
                        authoredStoresByCodeVersion[canonicalVersion] = loaded
                        store = loaded
                    }
                    resolved.append(contentsOf: store.savedSections(
                        ids: sectionIDs,
                        codeVersion: codeVersion,
                        bookmarkedSectionIDs: evidence.bookmarkedSectionIDs,
                        notesBySectionID: evidence.notesBySectionID,
                        tagsBySectionID: evidence.tagsBySectionID,
                        annotationEntries: evidence.annotationEntries,
                        bookmarkCreatedAtBySectionID: evidence.bookmarkCreatedAtBySectionID,
                        includeProjectOnlySections: true
                    ))
                case .sqlite:
                    let database: CodeDatabase
                    if let cached = databasesByCodeVersion[canonicalVersion] {
                        database = cached
                    } else {
                        let loaded = try CodeDatabase(databaseURL: bundledVersion.fileURL, locator: locator)
                        databasesByCodeVersion[canonicalVersion] = loaded
                        database = loaded
                    }
                    resolved.append(contentsOf: try database.savedSections(
                        ids: sectionIDs,
                        codeVersion: codeVersion,
                        bookmarkedSectionIDs: evidence.bookmarkedSectionIDs,
                        notesBySectionID: evidence.notesBySectionID,
                        tagsBySectionID: evidence.tagsBySectionID,
                        annotationEntries: evidence.annotationEntries,
                        bookmarkCreatedAtBySectionID: evidence.bookmarkCreatedAtBySectionID,
                        includeProjectOnlySections: true
                    ))
                }
            }

            var seenRowIDs = Set<String>()
            let evidenceRecords = resolved.filter { seenRowIDs.insert($0.rowID).inserted }
            recoveryEvidence[folder.id] = RecoveryEvidence(
                passages: Set(evidenceRecords.filter(\.isBookmarked).map(\.rowID)),
                notes: Set(evidenceRecords.filter { !$0.noteBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map(\.rowID))
            )
            recordCountByFolderID[folder.id] = evidenceRecords.count
            rowsByFolderID[folder.id] = ProjectEvidenceConsolidator.consolidated(evidenceRecords).map { row in
                var row = row
                row.selectedExcerpts = snapshot.versions[row.codeVersion]?.selectedExcerptsByFolderID[folder.id]?[row.id] ?? []
                row.includesWholeSection = snapshot.versions[row.codeVersion]?.combinedCapturesByFolderID[folder.id]?.contains(row.id) == true
                return row
            }
        }

        return ProjectPresentationResult(
            recoveryEvidence: recoveryEvidence,
            rowsByFolderID: rowsByFolderID,
            recordCountByFolderID: recordCountByFolderID
        )
    }
}

private actor SQLiteChapterLoader {
    private let database: CodeDatabase

    init(databaseURL: URL) throws {
        self.database = try CodeDatabase(databaseURL: databaseURL, locator: BundleDatabaseLocator())
    }

    func sectionGroups(chapterID: Int64) throws -> [CodeSectionGroup] {
        try database.sectionGroups(chapterID: chapterID)
    }

    func sectionDetail(sectionID: Int64) throws -> ReaderSectionDetail? {
        try database.sectionDetail(sectionID: sectionID)
    }

    func sectionDetails(sectionIDs: [Int64]) throws -> [ReaderSectionDetail] {
        try sectionIDs.compactMap { sectionID in
            try Task.checkCancellation()
            return try database.sectionDetail(sectionID: sectionID)
        }
    }

    func firstSectionIDs(chapterIDs: [Int64]) throws -> [Int64] {
        try database.firstSectionIDs(chapterIDs: chapterIDs)
    }
}

private final class CachedReaderSectionDetail: NSObject {
    let detail: ReaderSectionDetail

    init(_ detail: ReaderSectionDetail) {
        self.detail = detail
    }
}

enum SignedInAccountPersistence {
    static func removingBackendSessionToken(from account: SignedInAccount) -> SignedInAccount {
        SignedInAccount(
            appUserID: account.appUserID,
            authProvider: account.authProvider,
            authProviderUserID: account.authProviderUserID,
            appleUserID: account.appleUserID,
            email: account.email,
            publicUsername: account.publicUsername,
            displayName: account.displayName,
            signedInAt: account.signedInAt,
            migrationState: account.migrationState,
            backendSessionToken: nil
        )
    }
}

private enum AccountSessionTokenStore {
    private static let service = "com.randycodex.permitext.backend-session"

    static func loadToken(accountUserID: String) -> String? {
        var query = baseQuery(accountUserID: accountUserID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func saveToken(_ token: String?, accountUserID: String) -> Bool {
        guard let token, let data = token.data(using: .utf8) else {
            deleteToken(accountUserID: accountUserID)
            return true
        }

        let query = baseQuery(accountUserID: accountUserID)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func deleteToken(accountUserID: String) {
        SecItemDelete(baseQuery(accountUserID: accountUserID) as CFDictionary)
    }

    private static func baseQuery(accountUserID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountUserID
        ]
    }
}

private struct NotebookDraftAddress {
    let owner: NativePrivateRequestIdentity
    let projectID: String
    let scope: String
    let cardID: String?

    func matches(_ other: Self) -> Bool {
        owner == other.owner && projectID == other.projectID &&
            (scope == other.scope || (cardID != nil && cardID == other.cardID))
    }
}

private struct NotebookDraftEditorRegistration {
    weak var editor: NotebookDocumentEditorController?
    let address: NotebookDraftAddress
}

extension CodeLibraryViewModel {
    func claimNotebookDraftEditor(
        _ editor: NotebookDocumentEditorController, owner: NativePrivateRequestIdentity,
        projectID: String, routeID: String, cardID: String?
    ) async {
        guard owner == privateRequestIdentity else { return }
        let address = NotebookDraftAddress(owner: owner, projectID: projectID,
                                           scope: "native-notebook-draft:\(routeID)", cardID: cardID)
        notebookDraftEditors[ObjectIdentifier(editor)] = .init(editor: editor, address: address)
        if replayingNotebookDraft?.matches(address) == true { await notebookReconnectTask?.value }
    }

    func releaseNotebookDraftEditor(_ editor: NotebookDocumentEditorController, retry: Bool) {
        guard notebookDraftEditors.removeValue(forKey: ObjectIdentifier(editor)) != nil else { return }
        if retry { scheduleNotebookReconnect() }
    }

    private func scheduleNotebookReconnect() {
        guard ownsAccountSync, isInitialContentLoaded, isNetworkAvailable, let owner = privateRequestIdentity else { return }
        notebookReconnectRequested = true
        guard notebookReconnectTask == nil else { return }
        notebookReconnectTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.notebookReconnectTask = nil
                if self.notebookReconnectRequested { self.scheduleNotebookReconnect() }
            }
            while !Task.isCancelled, self.notebookReconnectRequested,
                  self.isNetworkAvailable, owner == self.privateRequestIdentity {
                self.notebookReconnectRequested = false
                self.notebookReconnectNeedsRetry = false
                await self.replayClosedNotebookDrafts(owner: owner)
            }
        }
    }

    func queueNotebookCapture(_ draft: NativeNotebookDraft, projectID: String, owner: NativePrivateRequestIdentity) throws {
        guard owner == privateRequestIdentity, let mutation = draft.clientMutationID else { throw CancellationError() }
        let scope = "native-notebook-draft:" + (draft.cardID ?? "new:\(mutation)")
        let address = NotebookDraftAddress(owner: owner, projectID: projectID, scope: scope, cardID: draft.cardID)
        guard replayingNotebookDraft?.matches(address) != true,
              !notebookDraftEditors.values.contains(where: { $0.editor != nil && $0.address.matches(address) }),
              !(try projectHubOfflineCache.entries(NativeNotebookDraft.self, accountID: owner.accountID,
                projectID: projectID, scopePrefix: "native-notebook-draft:")).contains(where: {
                    ($0.scope == scope || (draft.cardID != nil && $0.value.cardID == draft.cardID)) && $0.value.hasUnsynchronizedChanges
              }) else { throw URLError(.cannotWriteToFile) }
        try projectHubOfflineCache.store(draft, accountID: owner.accountID, projectID: projectID, scope: scope)
        notebookReconnectRevision &+= 1
        if isNetworkAvailable { scheduleNotebookReconnect() }
    }

    private func replayClosedNotebookDrafts(owner: NativePrivateRequestIdentity) async {
        let knownProjectIDs = Set(folders.compactMap { backendProjectID(for: $0.id) })
        let cache = projectHubOfflineCache
        let queued = await Task.detached(priority: .utility) {
            (try? cache.notebookDraftEntries(NativeNotebookDraft.self, accountID: owner.accountID,
                                            knownProjectIDs: knownProjectIDs)) ?? []
        }.value
        for entry in queued where entry.value.retryAfterReconnect == true && entry.value.hasUnsynchronizedChanges {
            guard owner == privateRequestIdentity, isNetworkAvailable, !Task.isCancelled else { return }
            let address = NotebookDraftAddress(owner: owner, projectID: entry.projectID, scope: entry.scope,
                                               cardID: entry.value.cardID)
            notebookDraftEditors = notebookDraftEditors.filter { $0.value.editor != nil && $0.value.address.owner == owner }
            guard !notebookDraftEditors.values.contains(where: { $0.address.matches(address) }) else { continue }
            await replayClosedNotebookDraft(at: address)
        }
    }

    private func replayClosedNotebookDraft(at address: NotebookDraftAddress) async {
        let accountID = address.owner.accountID
        let projectID = address.projectID
        let scope = address.scope
        let cache = projectHubOfflineCache
        guard var draft = try? cache.load(NativeNotebookDraft.self, accountID: accountID,
                                          projectID: projectID, scope: scope)?.value,
              draft.retryAfterReconnect == true, draft.hasUnsynchronizedChanges else { return }
        replayingNotebookDraft = address
        defer { replayingNotebookDraft = nil }
        do {
            if let cardID = draft.cardID {
                let type: String
                if let cachedType = nativeNotebookCachedCardType(cache: cache, accountID: accountID,
                                                                  projectID: projectID, cardID: cardID) {
                    type = cachedType
                } else {
                    type = try await notebookCard(projectID: projectID, cardID: cardID).cardType
                }
                guard PermitextReleaseSurfaceVisibility.notebookCardIsVisible(type) else { return }
            }
            // Resolve a previously sent receipt first. If the user edited again
            // while it was pending, save that text against its acknowledged version.
            for _ in 0..<2 {
                guard address.owner == privateRequestIdentity, isNetworkAvailable, !Task.isCancelled else { return }
                let content = draft.editableContent
                let attempt = draft.pendingSave ?? NativeNotebookSaveAttempt(
                    clientMutationID: draft.clientMutationID ?? UUID().uuidString.lowercased(),
                    cardID: draft.cardID, expectedVersion: draft.version, content: content, preservesServerQuestions: true,
                    editedAtMS: draft.editedAt.map { Int64($0.timeIntervalSince1970 * 1000) })
                draft.pendingSave = attempt
                try cache.store(draft, accountID: accountID, projectID: projectID, scope: scope)
                let title = attempt.content.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let saved = try await saveNotebookCard(
                    projectID: projectID, cardID: attempt.cardID, expectedVersion: attempt.expectedVersion,
                    title: title.isEmpty ? "Untitled Note" : title, document: attempt.content.document,
                    evidenceLinks: attempt.content.evidenceLinks, clientMutationID: attempt.clientMutationID,
                    openQuestions: attempt.preservesServerQuestions == true ? nil : attempt.content.openQuestions,
                    editedAtMS: attempt.editedAtMS)
                guard address.owner == privateRequestIdentity, !Task.isCancelled,
                      try cache.load(NativeNotebookDraft.self, accountID: accountID, projectID: projectID, scope: scope)?.value == draft
                else { return }
                try cache.store(saved, accountID: accountID, projectID: projectID, scope: "native-notebook-card:\(saved.id)")
                if draft.cardID == nil {
                    let draftID = String(scope.dropFirst("native-notebook-draft:".count))
                    NativeNotebookDisclosureState(cache: cache, accountID: accountID, projectID: projectID)
                        .move(from: draftID, to: saved.id)
                }
                if content == attempt.content {
                    try cache.remove(accountID: accountID, projectID: projectID, scope: scope)
                    notebookReconnectRevision &+= 1
                    return
                }
                draft.cardID = saved.id
                draft.version = saved.version
                draft.baseContent = .savedCard(saved)
                draft.pendingSave = nil
                if draft.clientMutationID == attempt.clientMutationID { draft.clientMutationID = nil }
                try cache.store(draft, accountID: accountID, projectID: projectID, scope: scope)
            }
        } catch {
            // A confirmed deletion may have removed this draft while its save
            // was in flight. Do not write a discarded or replaced draft back.
            guard address.owner == privateRequestIdentity, !Task.isCancelled,
                  let cached = try? cache.load(NativeNotebookDraft.self, accountID: accountID, projectID: projectID, scope: scope)?.value,
                  cached == draft else { return }
            if NativeNotebookSaveRetryPolicy.isTransient(error) {
                notebookReconnectNeedsRetry = true
            } else if let status = (error as? PermitextBackendHTTPError)?.statusCode, (400..<500).contains(status) {
                // Preserve rejected text and stop automatic replay. An existing
                // note's conflict is handled by the normal review on reopen.
                draft.retryAfterReconnect = nil
                if status == 409, draft.pendingSave?.cardID != nil {
                    draft.pendingSave = nil
                    draft.clientMutationID = nil
                }
                try? cache.store(draft, accountID: accountID, projectID: projectID, scope: scope)
                if NativePrivateCachePolicy.requiresInvalidation(after: error) {
                    try? cache.removeProject(accountID: accountID, projectID: projectID)
                }
                notebookReconnectRevision &+= 1
            }
        }
    }
}

/// State machine driving the Saved screen's PDF export flow.
enum BookmarkExportState: Equatable {
    case idle
    /// `progress` in [0,1]; `sectionTitle` is the latest bookmark being
    /// processed (so the progress sheet can show a meaningful subtitle).
    case building(progress: Double, sectionTitle: String)
    case ready(url: URL, sectionCount: Int)
    case failed(String)
}
