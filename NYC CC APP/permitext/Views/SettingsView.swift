import AuthenticationServices
import ClerkKit
import StoreKit
import SwiftUI
import UIKit
import SafariServices
import MessageUI

private struct AccountLink: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct AccountBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private struct FeedbackComposer: UIViewControllerRepresentable {
    let url: URL
    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            controller.dismiss(animated: true)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        mail.setToRecipients(["support@per.codes"])
        mail.setSubject(fields?.first { $0.name == "subject" }?.value ?? "Per Codes feedback")
        mail.setMessageBody(fields?.first { $0.name == "body" }?.value ?? "", isHTML: false)
        return mail
    }
    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}
}

struct AccountLinksInApp: ViewModifier {
    @State private var destination: AccountLink?
    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { url in
            guard (url.scheme == "https" && url.host == "per.codes") ||
                    (url.scheme == "mailto" && url.path == "support@per.codes") else { return .systemAction }
            destination = AccountLink(url: url)
            return .handled
        })
        .sheet(item: $destination) { link in
            if link.url.scheme == "https" {
                AccountBrowser(url: link.url).ignoresSafeArea()
            } else if MFMailComposeViewController.canSendMail() {
                FeedbackComposer(url: link.url).ignoresSafeArea()
            } else {
                NavigationStack {
                    VStack(spacing: 16) {
                        Text("Mail isn’t configured on this device. Send feedback to")
                        Text("support@per.codes").font(.headline).textSelection(.enabled)
                        Button("Copy email address") { UIPasteboard.general.string = "support@per.codes" }
                    }
                    .multilineTextAlignment(.center).padding()
                    .navigationTitle("Send feedback").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { destination = nil } }
                }
            }
        }
    }
}


enum SettingsSection: Hashable {
    case plan
    case account
    case sources
}

private struct AccountClerkAuthenticationRequestKey: EnvironmentKey {
    static let defaultValue: ((Bool) -> Void)? = nil
}

private extension EnvironmentValues {
    var requestAccountClerkAuthentication: ((Bool) -> Void)? {
        get { self[AccountClerkAuthenticationRequestKey.self] }
        set { self[AccountClerkAuthenticationRequestKey.self] = newValue }
    }
}

extension View {
    func permitextAccountSheet<SheetContent: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> SheetContent
    ) -> some View {
        modifier(PermitextAccountSheet(isPresented: isPresented, sheetContent: content))
    }
}

private struct PermitextAccountSheet<SheetContent: View>: ViewModifier {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Binding var isPresented: Bool
    @State private var pendingCreateAccount: Bool?
    @State private var authenticationOwnerID = UUID()
    let sheetContent: () -> SheetContent

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented, onDismiss: presentPendingAuthentication) {
                sheetContent()
                    .environment(\.requestAccountClerkAuthentication) { createAccount in
                        guard !library.isAccountBusy, !library.isStoreKitBusy else { return }
                        pendingCreateAccount = createAccount
                        isPresented = false
                    }
            }
            .modifier(PermitextClerkAuthenticationPresentation(library: library) {
                library.clerkAuthenticationPresentationOwnerID == authenticationOwnerID
            })
    }

    private func presentPendingAuthentication() {
        guard let pendingCreateAccount else { return }
        self.pendingCreateAccount = nil
        library.requestClerkAuthentication(createAccount: pendingCreateAccount, presentationOwnerID: authenticationOwnerID)
    }
}

struct PermitextAccountEntryView: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.permitextClerk) private var clerk
    @Environment(\.requestAccountClerkAuthentication) private var requestAuthentication
    @Environment(\.colorScheme) private var colorScheme
    var initialSection: SettingsSection = .account

    var body: some View {
        Group {
        if library.signedInAccount != nil || library.completingAccountDeletion {
            SettingsView(initialSection: initialSection)
        } else {
            GeometryReader { geometry in
                ScrollView {
                    welcomeContent.frame(minHeight: geometry.size.height)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(Color(uiColor: .systemBackground))
        }
        }
        .onChange(of: library.accountAuthenticationCompletionID) { _, completionID in
            if completionID != nil { dismiss() }
        }
        .onChange(of: library.showsSignedOutWelcome) { _, showsWelcome in
            if showsWelcome { dismiss() }
        }
    }
    private var welcomeContent: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 32)
            Text("per codes")
                .font(.system(size: 38, weight: .semibold))
                .padding(.bottom, 28)
            Text("Your account, your workspace.")
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            Text("Read and search for free. Saving, Projects, and Assistant require Pro.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 12)
            Spacer(minLength: 40)
            if clerk != nil {
                Button { beginAuthentication(createAccount: true) } label: {
                    Text("Create account")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(Color(uiColor: .systemBackground))
                        .background(Color.primary, in: Capsule())
                }
                .accessibilityIdentifier("account-welcome-create")
                Button("Sign in") { beginAuthentication(createAccount: false) }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .accessibilityIdentifier("account-welcome-sign-in")
            } else {
                SignInWithAppleButton(.continue) { request in
                    request.requestedScopes = [.fullName, .email]
                } onCompletion: { result in
                    Task { await library.handleAppleSignIn(result: result) }
                }
                .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                .frame(height: 50)
            }
            if let message = library.accountAuthenticationMessage {
                HStack(spacing: 8) {
                    if library.isAccountBusy { ProgressView() }
                    Text(message)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.footnote)
                .foregroundStyle(library.isAccountBusy ? Color.secondary : Color.red)
                .padding(.top, 8)
                .accessibilityIdentifier("account-welcome-feedback")
            }
            Button("Continue exploring") { dismiss() }
                .frame(minHeight: 44)
                .padding(.top, 24)
                .padding(.bottom, 20)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 28)
        .disabled(library.isAccountBusy)
        .accessibilityIdentifier("account-welcome")
    }

    private func beginAuthentication(createAccount: Bool) {
        if let requestAuthentication {
            requestAuthentication(createAccount)
        } else {
            library.requestClerkAuthentication(createAccount: createAccount)
        }
    }
}

private enum AccountDeletionStageStatus: String {
    case waiting = "Waiting"
    case active = "In progress"
    case complete = "Complete"
    case failed = "Needs attention"
    case skipped = "Not applicable"

    var color: Color {
        switch self {
        case .active: Color.appChrome
        case .complete: .green
        case .failed: .red
        case .waiting, .skipped: .secondary
        }
    }
}

private struct AccountDeletionStage: Identifiable {
    let id: String
    let title: String
    var status: AccountDeletionStageStatus = .waiting
    var detail = ""

    static let initial = [
        AccountDeletionStage(id: "billing", title: "Canceling Stripe billing"),
        AccountDeletionStage(id: "data", title: "Deleting per codes data"),
        AccountDeletionStage(id: "device", title: "Clearing this device"),
        AccountDeletionStage(id: "identity", title: "Removing per codes sign-in identity")
    ]
}

private struct AppleSubscriptionManagementButton<Label: View>: View {
    @State private var isPresented = false
    let isSandbox: Bool
    @ViewBuilder let label: () -> Label

    @ViewBuilder
    var body: some View {
        if isSandbox {
            manageButton
                .alert("Manage sandbox subscription", isPresented: $isPresented) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("On your iPhone, open Settings → Developer → Sandbox Apple Account → Manage.")
                }
        } else {
            manageButton
                .manageSubscriptionsSheet(isPresented: $isPresented)
        }
    }

    private var manageButton: some View {
        Button {
            isPresented = true
        } label: {
            label()
        }
    }
}

struct AppChanges: View {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Label("Create your first project from Projects.", systemImage: "folder.badge.plus")
                Label("Start a note or conversation directly from an empty list.", systemImage: "list.bullet.clipboard")
                Label("Review sync problems and manage your plan in Settings.", systemImage: "gearshape")
            }
            .navigationTitle("What’s new")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.purchase) private var purchase
    @Environment(\.permitextClerk) private var clerk
    @Environment(\.requestAccountClerkAuthentication) private var requestAuthentication
    @State private var sourceOptions: [CodeLibraryViewModel.ActiveCodeSourceOption] = []
    @State private var sourceOptionsContext: CodeLibraryViewModel.CodeSourceNavigationContext?
    @State private var sourceOptionsLoading = true
    @State private var sourceOptionsError: String?
    @State private var sourceOptionsRetry = UUID()
    @State private var sourceOptionsRequestID: String?
    @State private var sourceOptionsLoadedCatalog: String?
    @State private var showsContentTrash = false
    @State private var showsChanges = false
    @State private var syncFeedback: String?
    @State private var deletionIncludedAppleBilling = false
    @State private var pendingClearAction: ClearSettingsAction?
    @State private var selectedProjectIDs = Set<Int64>()
    @State private var syncedNoteCounts: [String: Int] = [:]
    @State private var showsProjectDeleteWarning = false
    @State private var showsAccountDeleteWarning = false
    @State private var accountDeletionConfirmation = ""
    @State private var accountDeletionAppleAcknowledged = false
    @State private var accountDeletionStages = AccountDeletionStage.initial
    @State private var accountDeletionHasStarted = false
    @State private var accountDeletionResultMessage: String?
    @State private var accountDeletionPreflightMessage: String?
    @State private var accountDeletionDeviceError: String?
    @State private var accountDeletionIdentityError: String?
    @State private var deletedAccountForCleanup: SignedInAccount?
    @State private var deletionClerkSessionID: String?
    @State private var accountDeletionOperationInProgress = false
    @StateObject private var deletionVerification = AccountDeletionVerificationModel()
    @State private var showsSignOutConfirmation = false
    @State private var showsSyncOfflineAlert = false
    @State private var path: [Page]
    @State private var pendingSyncConflictResolution: PendingSyncConflictResolution?
    private let tabBarClearance: CGFloat = CodeScreenMetrics.tabBarClearance
    private let privacyPolicyURL = URL(string: "https://per.codes/privacy")!
    private let termsURL = URL(string: "https://per.codes/terms")!
    private let refundsURL = URL(string: "https://per.codes/refunds")!
    private let supportURL = URL(string: "https://per.codes/support")!
    let initialSection: SettingsSection?

    init(initialSection: SettingsSection? = nil) {
        self.initialSection = initialSection
        _path = State(initialValue: initialSection == .plan ? [.plan] : [])
    }

    private var isSourcesScreen: Bool { initialSection == .sources }
    private var screenTitle: String { isSourcesScreen ? "Active Code Sources" : "Settings" }

    private var sourceOptionsCatalogID: String {
        let versions = library.availableVersions.map {
            "\($0.fileName):\($0.codeVersion):\($0.authoredCodeID ?? -1):\($0.jurisdictionID ?? -1)"
        }.sorted().joined(separator: "|")
        return "\(library.privateSessionID)|\(versions)"
    }

    private var sourceOptionsTaskID: String {
        "\(sourceOptionsCatalogID)|\(library.activeCodeSourceRevision)|\(sourceOptionsRetry)"
    }

    private var activeSourcesCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let error = library.activeCodeSourcesError ?? (sourceOptionsRequestID == sourceOptionsTaskID ? sourceOptionsError : nil) {
                Text(error).font(.callout).foregroundStyle(.secondary)
                Text("Your existing choices have not been reset.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Retry loading sources") {
                    library.reloadActiveCodeSourcePreferences()
                    sourceOptionsRetry = UUID()
                }
                .accessibilityIdentifier("settings-sources-retry")
            } else if sourceOptionsLoadedCatalog != sourceOptionsCatalogID || sourceOptionsLoading || sourceOptionsContext != library.captureCodeSourceNavigationContext() {
                ProgressView("Loading code sources…")
            } else if sourceOptions.isEmpty {
                Text("No configurable code sources are installed.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(sourceOptions) { option in
                    Toggle(isOn: Binding(
                        get: { library.activeCodeSources?.isEnabled(option.id) ?? false },
                        set: { enabled in
                            guard let context = sourceOptionsContext,
                                  library.captureCodeSourceNavigationContext() == context else { return }
                            if library.updateActiveCodeSource(option.id, enabled: enabled) {
                                sourceOptionsContext = library.captureCodeSourceNavigationContext()
                            } else {
                                sourceOptionsError = library.activeCodeSourcesError ?? "This choice could not be saved. Please try again."
                            }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(option.categoryLabel).font(.body)
                            Text(option.editionLabel).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tint(Color(uiColor: .systemGreen))
                    .accessibilityIdentifier("settings-source-\(option.id.canonicalEdition)-\(option.id.categoryID)")
                }
                if let preferences = library.activeCodeSources,
                   sourceOptions.allSatisfy({ !preferences.isEnabled($0.id) }) {
                    Text("All configurable sources are off. Turn one on here to show its chapters and search results. Saved references remain available and will ask you to enable their source when opened.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings-sources-all-disabled")
                }
            }
        }
        .accessibilityIdentifier("settings-active-code-sources")
    }

    @MainActor
    private func loadSourceOptions() async {
        sourceOptionsRequestID = sourceOptionsTaskID
        guard let context = library.captureCodeSourceNavigationContext() else {
            sourceOptionsLoading = false
            sourceOptionsError = library.activeCodeSourcesError ?? "Code source choices are unavailable. Please try again."
            return
        }
        // Source selection changes do not change installed catalog metadata.
        // Keep loaded rows in place while rebinding them to the current context.
        if sourceOptionsLoadedCatalog == sourceOptionsCatalogID, sourceOptionsError == nil {
            sourceOptionsContext = context
            sourceOptionsLoading = false
            return
        }
        let catalogID = sourceOptionsCatalogID
        sourceOptionsLoading = true
        sourceOptionsError = nil
        sourceOptions = []
        sourceOptionsContext = nil
        do {
            let options = try await library.activeCodeSourceOptions()
            guard !Task.isCancelled, library.captureCodeSourceNavigationContext() == context,
                  sourceOptionsCatalogID == catalogID else { return }
            sourceOptions = options
            sourceOptionsLoadedCatalog = catalogID
            sourceOptionsContext = context
            sourceOptionsLoading = false
        } catch {
            guard !Task.isCancelled, library.captureCodeSourceNavigationContext() == context,
                  sourceOptionsCatalogID == catalogID else { return }
            sourceOptionsLoading = false
            sourceOptionsError = error.localizedDescription
        }
    }

    private var readerPreviewAccent: Color {
        Color(uiColor: library.accentColor())
    }

    private var settingsChromeColor: Color {
        Color(uiColor: .secondaryLabel)
    }

    private var appVersionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "Per Codes \(version) (Build \(build))"
    }

    private var feedbackURL: URL {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = "support@per.codes"
        components.queryItems = [
            URLQueryItem(name: "subject", value: "per codes feedback — \(appVersionLabel)"),
            URLQueryItem(
                name: "body",
                value: "What happened?\n\nWhat did you expect?\n\n\(appVersionLabel)"
            )
        ]
        return components.url ?? URL(string: "mailto:support@per.codes")!
    }

    private enum Page: String, Hashable {
        case profile = "Profile"
        case plan = "Plan"
        case reader = "Reader"
        case data = "Data & Storage"
        case help = "Help & Legal"

        var icon: String {
            switch self {
            case .profile: "person.crop.circle"
            case .plan: "creditcard"
            case .reader: "book"
            case .data: "internaldrive"
            case .help: "questionmark.circle"
            }
        }
    }

    private func menuRow(_ page: Page, detail: String? = nil) -> some View {
        NavigationLink(value: page) {
            HStack(spacing: 12) {
                Image(systemName: page.icon).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(page.rawValue)
                    if page == .profile, let account = library.signedInAccount {
                        if let name = normalizedAccountIdentityValue(library.settingsAccountProfile?.displayName ?? account.displayName) {
                            Text(name).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let email = library.settingsAccountProfile?.email ?? signedInPrimaryEmail(for: account) {
                            Text(email).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings-\(page.rawValue)")
    }

    private var planLabel: String? {
        if let plan = verifiedSettingsPlan { return plan.title }
        return library.lastSettingsPlanSummary.map { "\($0.title) · Last verified" }
    }

    private var accountSettingsSections: some View {
        VStack(alignment: .leading, spacing: 18) {
            if library.signedInAccount == nil {
                accountCard
            }
            VStack(spacing: 0) {
                if library.signedInAccount != nil {
                    menuRow(.profile).padding(.vertical, 8)
                    CodeHairline()
                }
                menuRow(.plan, detail: planLabel)
                CodeHairline()
                menuRow(.reader)
                CodeHairline()
                menuRow(.data)
                CodeHairline()
                menuRow(.help)
            }
            if library.signedInAccount != nil {
                if let message = library.accountAuthenticationMessage {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                if !library.userContentSyncConflicts.isEmpty {
                    syncConflictReviewCard
                } else if library.hasNetworkReading && !library.isNetworkAvailable {
                    Text(library.pendingUserContentSyncCount > 0 ? "Offline. Changes will sync when you reconnect." : "Offline")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if library.userContentSyncCheckpoint?.lastErrorMessage != nil || library.pendingUserContentSyncCount > 0 {
                    syncRecoveryControls
                }
                if let syncFeedback {
                    Text(syncFeedback).font(.footnote).foregroundStyle(.secondary)
                }
                signOutButton
            }
        }
        .onChange(of: verifiedSettingsPlan, initial: true) { _, summary in
            if let summary { library.rememberSettingsPlan(summary) }
        }
    }

    private func detailPage(_ page: Page) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch page {
                case .profile:
                    accountCard
                case .plan:
                    planCard
                case .reader:
                    themePreviewCard
                    CodeHairline()
                    fontSizeSlider
                    lineSpacingSlider
                    Button("Reset to defaults") {
                        var theme = library.readerTheme
                        theme.fontSize = ReaderTheme.default.fontSize
                        theme.lineSpacing = ReaderTheme.default.lineSpacing
                        library.updateReaderTheme(theme)
                    }
                    .disabled(library.readerTheme.fontSize == ReaderTheme.default.fontSize && library.readerTheme.lineSpacing == ReaderTheme.default.lineSpacing)
                    Text("Applies to all readers on this iPhone.").font(.footnote).foregroundStyle(.secondary)
                case .data:
                    dataAndStorageCard
                case .help:
                    Button("What’s new") {
                        library.markAppChangesRead(version: AppChanges.version)
                        showsChanges = true
                    }
                        .sheet(isPresented: $showsChanges) { AppChanges() }
                    Link("Support", destination: supportURL)
                    Link("Sources & Copyright", destination: URL(string: "https://per.codes/sources")!)
                    Link("Send feedback", destination: feedbackURL)
                    CodeHairline()
                    Link("Privacy Policy", destination: privacyPolicyURL)
                    Link("Terms of Use", destination: termsURL)
                    Link("Subscriptions & Refunds", destination: refundsURL)
                    CodeHairline()
                    Text("Per Codes is an unofficial reference tool. Verify legal, permitting, design, and construction decisions against enacted code text and agency guidance.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("\(appVersionLabel) · Beta").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(CodeScreenMetrics.screenHorizontalPadding)
        }
        .modifier(AccountLinksInApp())
        .navigationTitle(page.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { closeButton }
        }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            ToolbarActionIcon(systemImage: "xmark")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close Settings")
        .accessibilityIdentifier("account-close")
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: CodeScreenMetrics.contentSpacingBelowTitle) {
                    if isSourcesScreen {
                        CodeSurface(accent: settingsChromeColor, showsBorder: false) {
                            activeSourcesCard
                        }
                        .id(SettingsSection.sources)
                    } else {
                        accountSettingsSections
                    }

                }
                .padding(.horizontal, CodeScreenMetrics.screenHorizontalPadding)
                .padding(.top, CodeScreenMetrics.scrollMeasuredTitleTopPadding)
                .padding(.bottom, tabBarClearance)
            }
            .codeSoftTopScrollEdges(isEnabled: !isSourcesScreen)
            .background(CodeAppBackdrop(accent: settingsChromeColor).ignoresSafeArea())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if isSourcesScreen {
                    ToolbarItem(placement: .topBarLeading) {
                        SheetCloseButton(title: "Close \(screenTitle)") { dismiss() }
                            .accessibilityIdentifier("active-sources-close")
                    }
                } else {
                    CodeMainScreenToolbarTitle(title: screenTitle)
                    ToolbarItem(placement: .topBarTrailing) {
                        closeButton
                    }
                }
            }
            .contentMargins(.top, CodeScreenMetrics.contentSpacingBelowTitle, for: .scrollContent)
            .tint(Color.appChrome)
            .navigationDestination(for: Page.self) { page in detailPage(page) }
        }
        .task {
            guard !isSourcesScreen else { return }
            await library.refreshStoreKitEntitlements()
        }
        .task(id: library.privateSessionID) {
            guard !isSourcesScreen, library.signedInAccount != nil else { return }
            // Keep the previous value on screen. Profile offers retry if unavailable.
            try? await library.refreshSettingsAccountProfile()
        }
        .task(id: sourceOptionsTaskID) {
            guard isSourcesScreen else { return }
            await loadSourceOptions()
        }
        .onChange(of: library.folders.map(\.id)) { _, folderIDs in
            selectedProjectIDs.formIntersection(folderIDs)
        }
        .onChange(of: library.privateSessionID) { _, _ in
            syncFeedback = nil
            syncedNoteCounts.removeAll()
            deletionVerification.invalidateIfNeeded()
        }
        .onChange(of: clerk?.session?.id) { _, _ in deletionVerification.invalidateIfNeeded() }
        .onChange(of: showsAccountDeleteWarning) { _, visible in
            if !visible { deletionVerification.cancel() }
        }
        .onDisappear { deletionVerification.cancel() }
        // Keep the cleanup surface mounted after backend deletion signs out.
        .sheet(isPresented: $showsAccountDeleteWarning, onDismiss: {
            guard library.completingAccountDeletion else { return }
            if library.signedInAccount == nil {
                library.enteredAppThisLaunch = false
                library.sessionExpired = false
                library.showsPostDeletionWelcome = true
                dismiss()
            }
            library.completingAccountDeletion = false
        }) {
            accountDeletePopover
                .presentationDetents([.large])
                .interactiveDismissDisabled(accountDeletionOperationInProgress && !deletionVerification.isPresented)
        }
    }

    private var planCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let plan = verifiedSettingsPlan ?? library.lastSettingsPlanSummary {
                VStack(alignment: .leading, spacing: 8) {
                    if library.defersEntitlementPresentation {
                        Text("Last verified plan")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if library.defersEntitlementPresentation {
                        Text(plan.title).font(.headline)
                    } else {
                        Label(plan.title, systemImage: "checkmark.circle.fill").font(.headline)
                    }
                    Text(plan.details)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if library.defersEntitlementPresentation || library.currentEntitlementSource != .lifetimeGrant {
                        Text("Billing: \(plan.billing)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if library.defersEntitlementPresentation &&
                (library.lastSettingsPlanSummary == nil || library.initialEntitlementPresentation == .unavailable) {
                NativeEntitlementStatusView(showsProgress: false)
            }

            if library.currentPlan == .free && !library.defersEntitlementPresentation {
                Button {
                    Task {
                        await library.requestProSubscriptionStore(clerk: clerk)
                        // The surrounding view presents checkout or sign-in after Account closes.
                        if library.isProSubscriptionStorePresented || library.isClerkAuthenticationPresented {
                            dismiss()
                        }
                    }
                } label: {
                    Label(upgradeButtonTitle, systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(upgradeButtonForegroundColor)
                        .padding(.vertical, 12)
                        .background(
                            Capsule(style: .continuous)
                                .fill(upgradeButtonBackgroundColor)
                        )
                }
                .buttonStyle(.plain)
                .disabled(library.isStoreKitBusy)
                .opacity(library.isStoreKitBusy ? 0.55 : 1)
            }

            if library.currentPlan == .pro {
                researchTurnPurchaseSection
            }

            if library.currentPlan == .pro,
               library.hasAppleManagedBillingForAccountDeletion {
                AppleSubscriptionManagementButton(isSandbox: isStoreKitSandboxSubscription) {
                    Text("Manage Subscription")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            if library.hasWebManagedBillingForAccountDeletion {
                Link("Manage Subscription on web", destination: URL(string: "https://per.codes/workspace?intent=pro-checkout")!)
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }

            if library.canRequestAppleRefund {
                Button {
                    Task { @MainActor in
                        guard let transactionID = await library.prepareAppleRefundRequest() else { return }
                        guard let windowScene = UIApplication.shared.connectedScenes
                            .compactMap({ $0 as? UIWindowScene })
                            .first(where: { $0.activationState == .foregroundActive })
                        else {
                            library.handleAppleRefundRequestPresentationFailure()
                            return
                        }
                        do {
                            let status = try await StoreKit.Transaction.beginRefundRequest(
                                for: transactionID,
                                in: windowScene
                            )
                            library.handleAppleRefundRequestStatus(status)
                        } catch {
                            library.handleAppleRefundRequestError(error)
                        }
                    }
                } label: {
                    Text("Request Refund from Apple")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            Capsule(style: .continuous)
                                .fill(.secondary.opacity(0.12))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
                .disabled(library.isStoreKitBusy)
                .opacity(library.isStoreKitBusy ? 0.55 : 1)
                .accessibilityIdentifier("request-apple-refund")

                Text("Apple reviews refund eligibility. Opening the form does not cancel the subscription or issue a refund; a request is sent only if you submit Apple's form.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                Task { await library.restorePurchases(clerk: clerk) }
            } label: {
                Text(library.isStoreKitRestoreInProgress ? "Checking purchases..." : "Restore Purchases")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(library.isStoreKitBusy || library.isAccountBusy)
            .accessibilityIdentifier("account-restore-purchases")

            AccountOperationFeedback(message: library.storeKitOperationMessage)

            #if DEBUG
            DisclosureGroup("Diagnostics") {
                Text(library.accountSyncDebugSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(storeKitDebugText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    Task { await library.runDebugRestoreCheck() }
                } label: {
                    Label("Run Restore Check", systemImage: "arrow.clockwise.circle")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            Capsule(style: .continuous)
                                .fill(.secondary.opacity(0.12))
                        )
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            #endif
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var verifiedSettingsPlan: SettingsPlanSummary? {
        guard !library.defersEntitlementPresentation else { return nil }
        return SettingsPlanSummary(title: currentPlanTitle, details: planSummaryText, billing: library.planBillingLabel)
    }

    private var researchTurnPurchaseSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()

            Text("Assistant turns")
                .font(.subheadline.weight(.semibold))

            if let turns = library.researchTurnAllowance, turns.includedLimit > 0 {
                Text("\(turns.includedRemaining) of \(turns.includedLimit) remaining")
                    .font(.title3.weight(.semibold)).monospacedDigit()
                ProgressView(value: Double(turns.includedRemaining), total: Double(turns.includedLimit))
                    .tint(.primary).accessibilityHidden(true)
                Text("Resets \(turns.resetsAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote).foregroundStyle(.secondary)
                if turns.purchasedRemaining > 0 { Text("\(turns.purchasedRemaining) additional turns") }
                if turns.totalRemaining == nil && turns.canResearch {
                    Text("Assistant stays available after your included turns run out.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text(library.researchTurnAllowanceSummary).font(.subheadline)
            }

            if !library.availableResearchTurnPacks.isEmpty {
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
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(Color.white.opacity(0.96), in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(library.isResearchTurnPurchaseBusy)
                    .opacity(library.isResearchTurnPurchaseBusy ? 0.6 : 1)
                }
            }

            if library.isResearchTurnPurchaseBusy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Contacting Apple...")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if let message = library.researchTurnPurchaseMessage {
                Text(message)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func beginClerkAuthentication() {
        if let requestAuthentication {
            requestAuthentication(false)
        } else {
            library.requestClerkAuthentication()
        }
    }

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            if library.signedInAccount == nil {
                Text("Sign in to access your account. Saving, Projects, and synced work require Pro; reading and in-chapter search are free.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let message = library.accountAuthenticationMessage {
                Label(
                    message,
                    systemImage: library.isAccountBusy ? "hourglass" : "exclamationmark.triangle.fill"
                )
                .font(.footnote.weight(.medium))
                .foregroundStyle(library.isAccountBusy ? Color.secondary : Color.red)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(message)
            }

            if library.signedInAccount == nil, clerk != nil {
                Button {
                    beginClerkAuthentication()
                } label: {
                    Label("Sign in or create an account", systemImage: "person.crop.circle.badge.checkmark")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundStyle(upgradeButtonForegroundColor)
                        .background(upgradeButtonBackgroundColor, in: Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(library.isAccountBusy)
                .opacity(library.isAccountBusy ? 0.55 : 1)

            } else if library.signedInAccount == nil {
                SignInWithAppleButton(.signIn) { request in
                    request.requestedScopes = [.fullName, .email]
                } onCompletion: { result in
                    Task {
                        await library.handleAppleSignIn(result: result)
                    }
                }
                .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                .frame(height: 46)
                .clipShape(Capsule(style: .continuous))
                .disabled(library.isAccountBusy)
                .opacity(library.isAccountBusy ? 0.55 : 1)

            } else if let account = library.signedInAccount {
                VStack(alignment: .leading, spacing: 20) {
                    SharedAccountProfileView()
                        .id(library.privateSessionID)

                    if clerk != nil, account.authProvider != .clerk {
                        Button {
                            beginClerkAuthentication()
                        } label: {
                            Label("Link a sign-in method", systemImage: "person.crop.circle.badge.plus")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .foregroundStyle(Color.appChrome)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color.appChrome.opacity(0.10))
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(library.isAccountBusy)
                    }

                    CodeHairline()
                    Button(role: .destructive) {
                        resetAccountDeletionFlow()
                        showsAccountDeleteWarning = true
                    } label: {
                        Label("Delete Account", systemImage: "person.crop.circle.badge.minus")
                            .font(.subheadline).foregroundStyle(.red)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .disabled(library.isAccountBusy)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var signOutButton: some View {
        Button {
            showsSignOutConfirmation = true
        } label: {
            Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundStyle(.primary)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("account-sign-out")
        .disabled(library.isAccountBusy || library.isStoreKitBusy)
        .alert("Sign out of Per Codes?", isPresented: $showsSignOutConfirmation) {
            Button("Cancel", role: .cancel) {}
            if !library.userContentSyncConflicts.isEmpty {
                // The conflict review is already visible in this account section.
                Button("Review Conflicts") {}
            }
            Button(library.hasUnresolvedWorkBeforeSignOut ? "Sign Out Anyway" : "Sign Out", role: .destructive) {
                signOut()
            }
        } message: {
            Text(signOutConfirmationMessage)
        }
    }

    private func signedInPrimaryEmail(for account: SignedInAccount) -> String? {
        if let email = normalizedAccountIdentityValue(account.email) {
            return email
        }
        guard account.authProvider == .clerk,
              clerk?.user?.id == account.authProviderUserID
        else {
            return nil
        }
        return normalizedAccountIdentityValue(clerk?.user?.primaryEmailAddress?.emailAddress)
    }

    private func normalizedAccountIdentityValue(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private var planSummaryText: String {
        if library.currentPlan == .pro {
            if library.isStoreKitTestBackendLinked {
                return "Pro (Test) is linked to this per codes account in isolated Apple Sandbox staging. No real charge was made."
            }
            if library.isStoreKitTestProActive {
                return "Pro (Test) is active only on this device. Use an account grant to test Pro across iOS and web."
            }
            if library.currentEntitlementSource == .lifetimeGrant {
                return "Includes Assistant. No subscription or renewal required."
            }
            return "Includes Projects, Notes, Reports, offline access, and Assistant."
        }
        return "Read and search within a chapter for free. Upgrade to save work and use Assistant."
    }

    private var currentPlanTitle: String {
        guard library.currentPlan == .pro else { return "Free" }
        if library.isStoreKitTestTransaction { return "Pro (Test)" }
        if library.currentEntitlementSource == .lifetimeGrant { return "Lifetime Pro" }
        return "Pro"
    }

    private var isStoreKitSandboxSubscription: Bool {
        library.isStoreKitTestTransaction && library.storeKitTransactionEnvironment?.lowercased() == "sandbox"
    }

    private var upgradeButtonTitle: String {
        library.upgradeCallToActionTitle
    }

    private var upgradeButtonBackgroundColor: Color {
        if library.currentPlan == .pro {
            return Color(red: 0, green: 185 / 255, blue: 232 / 255)
        }
        if library.isStoreKitBusy {
            return Color(uiColor: .tertiarySystemGroupedBackground)
        }
        return colorScheme == .dark ? Color.white.opacity(0.96) : Color.appChrome
    }

    private var upgradeButtonForegroundColor: Color {
        if library.currentPlan == .pro {
            return Color(red: 0, green: 16 / 255, blue: 20 / 255)
        }
        if library.isStoreKitBusy {
            return Color.secondary
        }
        return colorScheme == .dark ? Color.black.opacity(0.9) : Color.white
    }

    #if DEBUG
    private var storeKitDebugText: String {
        let productsText = library.storeKitLoadedProductIDs.isEmpty
            ? "0 products loaded"
            : library.storeKitLoadedProductIDs.joined(separator: ", ")
        return "StoreKit: \(productsText)\nTransactions: \(library.storeKitDebugSummary)"
    }
    #endif

    private var themePreviewCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            CodeEyebrow(text: "Reader Preview", accent: readerPreviewAccent)

            Text("SECTION BC 101: GENERAL")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(readerPreviewAccent)

            Text("101.2 Scope.")
                .font(library.readerTheme.swiftUIFont(size: previewFontSize + 2, emphasized: true))
                .foregroundStyle(.primary)

            Text("The provisions of this code shall apply to the construction, alteration, movement, addition, replacement, repair, equipment, use and occupancy of every building or structure.")
                .font(library.readerTheme.swiftUIFont(size: previewFontSize))
                .foregroundStyle(.primary)
                .lineSpacing(library.readerTheme.lineSpacing)

        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var fontSizeSlider: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Font size")
                Spacer()
                Text("\(Int(library.readerTheme.fontSize)) pt")
                    .foregroundStyle(.secondary)
            }
            Slider(value: Binding(
                get: { library.readerTheme.fontSize },
                set: { newValue in
                    var theme = library.readerTheme
                    theme.fontSize = newValue
                    library.updateReaderTheme(theme)
                }
            ), in: ReaderTheme.minimumFontSize...ReaderTheme.maximumFontSize, step: 1)
            .accessibilityLabel("Reader font size")
            .accessibilityValue("\(Int(library.readerTheme.fontSize)) points")
            .accessibilityIdentifier("settings-reader-font-size")
        }
    }

    private var lineSpacingSlider: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Extra line spacing")
                Spacer()
                Text("\(Int(library.readerTheme.lineSpacing)) pt")
                    .foregroundStyle(.secondary)
            }
            Slider(value: Binding(
                get: { library.readerTheme.lineSpacing },
                set: { newValue in
                    var theme = library.readerTheme
                    theme.lineSpacing = newValue
                    library.updateReaderTheme(theme)
                }
            ), in: ReaderTheme.minimumLineSpacing...ReaderTheme.maximumLineSpacing, step: 1)
            .accessibilityLabel("Reader line spacing")
            .accessibilityValue("\(Int(library.readerTheme.lineSpacing)) points")
            .accessibilityIdentifier("settings-reader-line-spacing")
        }
    }

    private var dataAndStorageCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Search history").font(.headline)
            Text(library.hasRecentHistory ? "Clears searches and recently viewed sections. Pinned searches stay saved." : "No recent searches or viewed sections.")
                .font(.footnote).foregroundStyle(.secondary)
            settingsDangerButton(title: "Clear Recent Searches", systemImage: "magnifyingglass.circle", action: .clearSearches, disabled: !library.hasRecentHistory)
            if library.signedInAccount != nil {
                CodeHairline()
                Button { showsContentTrash = true } label: {
                    Label("Trash", systemImage: "trash")
                }
                .sheet(isPresented: $showsContentTrash, onDismiss: { library.dismissTrashNotice() }) { ContentTrashView().environmentObject(library) }
                Text("Restore deleted items within 30 days.")
                    .font(.footnote).foregroundStyle(.secondary)
                if let message = library.contentTrashMessage {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                CodeHairline()
                VStack(alignment: .leading, spacing: 16) {
                    projectManagementSection
                    CodeHairline()
                    Text("Saved content").font(.headline)
                    settingsDangerButton(title: "Move All Saved Passages to Trash", systemImage: "bookmark.slash", action: .clearBookmarks, disabled: library.settingsSavedPassageCount == 0)
                    settingsDangerButton(title: "Move All Section Notes to Trash", systemImage: "note.text", action: .clearNotes, disabled: library.settingsNoteCount == 0)
                }.disabled(library.isContentTrashBusy)
                if library.isContentTrashBusy { ProgressView("Verifying recovery and syncing…") }
            }
        }
    }

    private var projectManagementSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Projects and saved collections")
                    .font(.subheadline.weight(.semibold))

                Spacer(minLength: 0)

                Button(selectedProjectIDs.count == library.folders.count && !library.folders.isEmpty ? "Deselect All" : "Select All") {
                    if selectedProjectIDs.count == library.folders.count {
                        selectedProjectIDs.removeAll()
                    } else {
                        selectedProjectIDs = Set(library.folders.map(\.id))
                    }
                }
                .buttonStyle(.plain)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .disabled(library.folders.isEmpty)
            }

            if library.folders.isEmpty {
                Text("No Projects or saved collections yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(library.folders.enumerated()), id: \.element.id) { index, folder in
                        projectSelectionRow(folder)

                        if index < library.folders.count - 1 {
                            CodeHairline()
                        }
                    }
                }

            }

            Button(role: .destructive) {
                showsProjectDeleteWarning = true
            } label: {
                Label(
                    selectedProjectIDs.isEmpty
                        ? "Move to Trash"
                        : "Move \(selectedProjectIDs.count) to Trash",
                    systemImage: "trash"
                )
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .disabled(selectedProjectIDs.isEmpty)
            .sheet(isPresented: $showsProjectDeleteWarning) {
                NavigationStack {
                    ScrollView { projectDeletePopover }
                        .toolbar { Button("Cancel") { showsProjectDeleteWarning = false } }
                }.presentationDetents([.medium, .large])
            }
        }
    }

    private func projectSelectionRow(_ folder: CodeFolder) -> some View {
        let isSelected = selectedProjectIDs.contains(folder.id)
        let projectID = library.backendProjectID(for: folder.id)
        let evidence = RecoveryEvidence.summary([folder], evidence: library.recoveryEvidenceByFolderID)
        let noteSummary = projectID.flatMap { syncedNoteCounts[$0] }.map {
            "\($0) \($0 == 1 ? "document" : "documents") in Notes at last sync"
        } ?? "Documents in Notes are counted separately."
        return Button {
            if isSelected {
                selectedProjectIDs.remove(folder.id)
            } else {
                selectedProjectIDs.insert(folder.id)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.appChrome : Color.secondary)

                Circle()
                    .fill(Color(uiColor: PlatformColor(hex: folder.colorHex) ?? .systemBlue))
                    .frame(width: 12, height: 12)

                VStack(alignment: .leading, spacing: 2) {
                    Text(folder.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(folder.folderType == .project ? "Project" : "Saved collection")
                        .font(.caption)
                    Text(evidence)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if folder.folderType == .project {
                        Text(noteSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .padding(.vertical, 9)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(folder.folderType == .project ? "Project" : "Saved collection") \(folder.name), \(isSelected ? "selected" : "not selected")")
        .accessibilityValue(folder.folderType == .project ? "\(evidence), \(noteSummary)" : evidence)
        .task(id: "\(library.privateSessionID):\(projectID ?? "")") {
            guard let projectID, let owner = library.privateRequestIdentity else { return }
            guard folder.folderType == .project, library.hasCapability(.notebook) else { return }
            // The attachment picker can see a newer list than the offline Notes cache.
            // Refresh only the summary for this row, without fetching document bodies.
            let list: NotebookCardListResponse?
            do {
                guard library.isNetworkAvailable else { throw URLError(.notConnectedToInternet) }
                list = try await library.notebookCards(projectID: projectID)
            } catch {
                guard !Task.isCancelled, owner == library.privateRequestIdentity else { return }
                guard NativePrivateCachePolicy.permitsOfflineFallback(after: error) else {
                    syncedNoteCounts[projectID] = nil
                    return
                }
                list = try? await ProjectHubOfflineCacheWorker.shared.load(
                    NotebookCardListResponse.self, from: ProjectHubOfflineCache(),
                    accountID: owner.accountID, projectID: projectID, scope: "native-notebook-list")?.value
            }
            guard !Task.isCancelled, owner == library.privateRequestIdentity else { return }
            syncedNoteCounts[projectID] = list.flatMap { page in
                guard page.projectID == projectID else { return nil }
                return PermitextReleaseSurfaceVisibility.visibleNotebookCards(page.cards).count
            }
        }
    }

    private var projectDeletePopover: some View {
        let selectedFolders = library.folders.filter { selectedProjectIDs.contains($0.id) }
        let projectCount = selectedFolders.filter { $0.folderType == .project }.count
        let collectionCount = selectedFolders.filter { $0.folderType == .reference }.count
        let deletionDescription = folderDeletionDescription(
            projectCount: projectCount,
            collectionCount: collectionCount
        )
        return VStack(alignment: .leading, spacing: 18) {
            Text("Move selected items to Trash?")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)

            Text(RecoveryEvidence.summary(selectedFolders, evidence: library.recoveryEvidenceByFolderID))
                .font(.footnote)
            Text("Move \(deletionDescription) and unshared project evidence to Trash across synced devices. Shared evidence and documents in Notes are kept. Restore within 30 days.")
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button("Move to Trash", role: .destructive) {
                let ids = Set(selectedFolders.map(\.id))
                showsProjectDeleteWarning = false
                Task {
                    await library.performRecoverableSettingsDeletion(requireTrash: true) {
                        let deletedIDs = library.deleteFolders(ids: ids)
                        selectedProjectIDs.subtract(deletedIDs)
                    }
                    showsContentTrash = true
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24)
    }

    private func folderDeletionDescription(projectCount: Int, collectionCount: Int) -> String {
        let parts = [
            projectCount > 0 ? "\(projectCount) \(projectCount == 1 ? "Project" : "Projects")" : nil,
            collectionCount > 0 ? "\(collectionCount) saved \(collectionCount == 1 ? "collection" : "collections")" : nil
        ].compactMap { $0 }
        return parts.isEmpty ? "the selected items" : parts.joined(separator: " and ")
    }

    private var accountDeletePopover: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(accountDeletionResultMessage != nil
                     ? (library.signedInAccount == nil && accountDeletionDeviceError == nil && accountDeletionIdentityError == nil
                        ? "Account deleted" : "Deletion needs attention")
                     : (accountDeletionHasStarted ? "Deleting per codes account" : "Delete per codes account?"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)

                if deletionVerification.isPresented {
                    AccountDeletionVerificationView(model: deletionVerification)
                } else if accountDeletionHasStarted {
                    accountDeletionProgress
                } else {
                    accountDeletionConfirmationView
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var accountDeletionBillingMessage: String {
        if library.hasAppleManagedBillingForAccountDeletion &&
            library.hasWebManagedBillingForAccountDeletion {
            return "Your Stripe subscription will be canceled first. Deleting per codes does not cancel your App Store subscription; Apple may continue billing you."
        }
        if library.hasAppleManagedBillingForAccountDeletion {
            return "Deleting per codes does not cancel your App Store subscription. Apple may continue billing you."
        }
        if library.hasWebManagedBillingForAccountDeletion {
            return "Your Stripe subscription will be canceled first. If cancellation cannot be confirmed, nothing will be deleted."
        }
        if library.currentEntitlementSource == .lifetimeGrant {
            return "Your Lifetime Pro grant will be permanently removed."
        }
        return "No recurring per codes subscription is linked to this account."
    }

    @ViewBuilder
    private var accountDeletionConfirmationView: some View {
        if let accountDeletionPreflightMessage {
            Text(accountDeletionPreflightMessage)
                .font(.footnote).foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
        Text("This is permanent and cannot be undone.")
            .font(.body.weight(.semibold))
            .foregroundStyle(.red)

        accountDeletionDisclosure("per codes will delete", items: [
            "Your per codes account and sign-in sessions",
            "Saved passages and notes",
            "Projects and their stored content",
            "Assistant history and reports",
            "Private images and synchronized data",
            "Unused additional Assistant turns (they are forfeited and are not automatically refunded)",
            "Entitlements and organizations you own",
            "per codes data stored on this device"
        ])

        VStack(alignment: .leading, spacing: 8) {
            Text("Billing")
                .font(.subheadline.weight(.semibold))
            Text(accountDeletionBillingMessage)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if library.hasAppleManagedBillingForAccountDeletion {
                AppleSubscriptionManagementButton(isSandbox: isStoreKitSandboxSubscription) {
                    Label("Manage Apple Subscription", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.appChrome)

                Toggle(
                    "I understand that deleting per codes does not cancel App Store billing.",
                    isOn: $accountDeletionAppleAcknowledged
                )
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

        accountDeletionDisclosure("per codes will not delete", items: [
            "Your Google/Gmail, Apple, or Microsoft account",
            "Records retained by Apple, Stripe, or Clerk for billing or legal purposes",
            "A minimal purchase-ownership record used to prevent fraud and restore qualifying purchases"
        ])

        VStack(alignment: .leading, spacing: 8) {
            Text("Type DELETE to confirm")
                .font(.subheadline.weight(.semibold))
            TextField("DELETE", text: $accountDeletionConfirmation)
                .accessibilityIdentifier("account-deletion-confirmation")
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
        }

        HStack {
            Button("Cancel") {
                showsAccountDeleteWarning = false
            }
            .buttonStyle(.plain)

            Spacer()

            Button("Delete Account", role: .destructive) {
                Task { await beginAccountDeletion() }
            }
            .accessibilityIdentifier("account-deletion-submit")
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(
                accountDeletionConfirmation.trimmingCharacters(in: .whitespacesAndNewlines) != "DELETE" ||
                    (library.hasAppleManagedBillingForAccountDeletion && !accountDeletionAppleAcknowledged) ||
                    library.isAccountBusy || accountDeletionOperationInProgress
            )
        }
    }

    private func accountDeletionDisclosure(_ title: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            ForEach(items, id: \.self) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•")
                    Text(item)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var accountDeletionProgress: some View {
        Text("Keep this window open until every stage finishes.")
            .font(.footnote)
            .foregroundStyle(.secondary)

        VStack(spacing: 10) {
            ForEach(accountDeletionStages) { stage in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(stage.title)
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text(stage.status.rawValue)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(stage.status.color)
                    }
                    if !stage.detail.isEmpty {
                        Text(stage.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }

        if let accountDeletionResultMessage {
            Text(accountDeletionResultMessage)
                .font(.footnote)
                .foregroundStyle(accountDeletionDeviceError == nil && accountDeletionIdentityError == nil ? Color.secondary : Color.red)
                .fixedSize(horizontal: false, vertical: true)

            if accountDeletionDeviceError != nil || accountDeletionIdentityError != nil {
                Button("Retry cleanup") {
                    Task { await retryAccountDeletionCleanup() }
                }
                .buttonStyle(.bordered)
                .disabled(library.isAccountBusy || accountDeletionOperationInProgress)
            } else if library.signedInAccount != nil {
                Button("Retry deletion") {
                    Task { await beginAccountDeletion() }
                }
                .buttonStyle(.bordered)
                .disabled(library.isAccountBusy || accountDeletionOperationInProgress)
            }

            Link("Contact Support", destination: URL(string: "mailto:support@per.codes?subject=Account%20deletion%20cleanup")!)
                .font(.subheadline.weight(.medium))

            Button("Done") {
                showsAccountDeleteWarning = false
            }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func resetAccountDeletionFlow() {
        deletionVerification.cancel()
        deletionClerkSessionID = nil
        accountDeletionPreflightMessage = nil
        accountDeletionConfirmation = ""
        accountDeletionAppleAcknowledged = false
        accountDeletionStages = AccountDeletionStage.initial
        accountDeletionHasStarted = false
        accountDeletionResultMessage = nil
        accountDeletionDeviceError = nil
        accountDeletionIdentityError = nil
        deletedAccountForCleanup = nil
    }

    private func updateAccountDeletionStage(
        _ id: String,
        status: AccountDeletionStageStatus,
        detail: String = ""
    ) {
        guard let index = accountDeletionStages.firstIndex(where: { $0.id == id }) else { return }
        accountDeletionStages[index].status = status
        accountDeletionStages[index].detail = detail
    }

    @MainActor
    private func beginAccountDeletion() async {
        guard !accountDeletionOperationInProgress, let account = library.signedInAccount,
              let identity = library.privateRequestIdentity else { return }
        accountDeletionOperationInProgress = true
        accountDeletionPreflightMessage = nil
        defer { accountDeletionOperationInProgress = false }
        do {
            if account.authProvider == .clerk {
                guard let clerk, let user = clerk.user, let session = clerk.session,
                      user.id == account.authProviderUserID, user.deleteSelfEnabled else {
                    throw AccountDeletionVerificationError.unavailable
                }
                deletionClerkSessionID = session.id
                try await deletionVerification.verify(
                    client: .clerk(session: session, hasSecondFactor: user.twoFactorEnabled),
                    isCurrent: {
                        library.privateRequestIdentity == identity &&
                        clerk.user?.id == account.authProviderUserID && clerk.session?.id == session.id
                    }
                )
            }
            guard library.privateRequestIdentity == identity, !Task.isCancelled else {
                throw AccountDeletionVerificationError.identityChanged
            }
            if account.authProvider == .clerk {
                guard clerk?.user?.id == account.authProviderUserID,
                      clerk?.session?.id == deletionClerkSessionID else {
                    throw AccountDeletionVerificationError.identityChanged
                }
            }
        } catch {
            if library.privateRequestIdentity == identity {
                accountDeletionPreflightMessage = error is CancellationError
                    ? "Identity verification was canceled. No account data was deleted."
                    : "\(error.localizedDescription) No account data was deleted."
                library.statusMessage = accountDeletionPreflightMessage
            }
            return
        }
        deletedAccountForCleanup = account
        accountDeletionHasStarted = true
        accountDeletionResultMessage = nil
        updateAccountDeletionStage("billing", status: .active)
        updateAccountDeletionStage("data", status: .active)
        updateAccountDeletionStage("device", status: .waiting)
        updateAccountDeletionStage("identity", status: .waiting)

        deletionIncludedAppleBilling = library.hasAppleManagedBillingForAccountDeletion
        library.completingAccountDeletion = true
        guard let result = await library.deleteAccount() else {
            library.completingAccountDeletion = false
            let billingCompletedBeforeFailure = library.accountDeletionServerCode.map {
                ["PRIVATE_ASSET_DELETION_FAILED", "ACCOUNT_DATA_DELETION_FAILED"].contains($0)
            } ?? false
            updateAccountDeletionStage(
                "billing",
                status: billingCompletedBeforeFailure
                    ? (library.hasWebManagedBillingForAccountDeletion ? .complete : .skipped)
                    : .failed,
                detail: billingCompletedBeforeFailure
                    ? (library.hasWebManagedBillingForAccountDeletion ? "Stripe cancellation completed before data deletion failed." : "No Stripe subscription was linked.")
                    : "Stripe cancellation was not confirmed or the deletion request did not finish."
            )
            updateAccountDeletionStage("data", status: .failed, detail: library.statusMessage ?? "per codes data deletion was not confirmed.")
            updateAccountDeletionStage("device", status: .skipped, detail: "Not started because server deletion did not finish.")
            updateAccountDeletionStage("identity", status: .skipped, detail: "Not started because server deletion did not finish.")
            accountDeletionResultMessage = library.statusMessage ?? "per codes could not complete account deletion. Nothing on this device was cleared."
            return
        }

        let stripe = result.response.billingCancellation?.stripe
        updateAccountDeletionStage(
            "billing",
            status: stripe?.status == "canceled" ? .complete : .skipped,
            detail: stripe?.status == "canceled" ? "Stripe confirmed cancellation." : "No Stripe subscription was linked."
        )
        updateAccountDeletionStage(
            "data",
            status: .complete,
            detail: "per codes data and \(result.response.deletedPrivateAssetCount) private images were deleted."
        )
        accountDeletionDeviceError = result.deviceCleanupError
        updateAccountDeletionStage(
            "device",
            status: result.deviceCleanupError == nil ? .complete : .failed,
            detail: result.deviceCleanupError ?? library.deletedAccountDeviceCleanupNotice ?? "Account-scoped per codes data stored on this device was cleared."
        )

        await removeAccountDeletionIdentity(account: account)
        finishAccountDeletionResult()
    }

    @MainActor
    private func removeAccountDeletionIdentity(account: SignedInAccount) async {
        guard account.authProvider == .clerk else {
            accountDeletionIdentityError = nil
            updateAccountDeletionStage("identity", status: .skipped, detail: "No separate Clerk identity needed removal.")
            return
        }
        updateAccountDeletionStage("identity", status: .active)
        do {
            guard let clerk, let user = clerk.user else {
                throw NSError(
                    domain: "PermitextAccountDeletion",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "The signed-in Clerk identity is unavailable."]
                )
            }
            guard user.id == account.authProviderUserID else {
                throw NSError(domain: "PermitextAccountDeletion", code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "The active sign-in identity changed. Only the original account’s identity may be removed."])
            }
            guard let session = clerk.session, session.id == deletionClerkSessionID,
                  library.signedInAccount == nil else {
                throw AccountDeletionVerificationError.identityChanged
            }
            let cleanupSessionID = library.privateSessionID
            // Reverification can expire while backend/device cleanup is running.
            // Retry only the captured Clerk deletion, never the backend deletion.
            do {
                try await user.delete()
            } catch {
                guard (error as? ClerkAPIError)?.code == "session_reverification_required" else { throw error }
                try await deletionVerification.verify(
                    client: .clerk(session: session, hasSecondFactor: user.twoFactorEnabled),
                    isCurrent: {
                        library.signedInAccount == nil && library.privateSessionID == cleanupSessionID &&
                        clerk.user?.id == account.authProviderUserID &&
                        clerk.session?.id == session.id
                    }
                )
                guard library.signedInAccount == nil, library.privateSessionID == cleanupSessionID,
                      clerk.user?.id == user.id,
                      clerk.session?.id == session.id, !Task.isCancelled else {
                    throw AccountDeletionVerificationError.identityChanged
                }
                try await user.delete()
            }
            accountDeletionIdentityError = nil
            updateAccountDeletionStage("identity", status: .complete, detail: "The per codes Clerk sign-in identity was removed.")
        } catch {
            accountDeletionIdentityError = error.localizedDescription
            updateAccountDeletionStage("identity", status: .failed, detail: error.localizedDescription)
        }
    }

    @MainActor
    private func retryAccountDeletionCleanup() async {
        guard !accountDeletionOperationInProgress, let account = deletedAccountForCleanup else { return }
        accountDeletionOperationInProgress = true
        defer { accountDeletionOperationInProgress = false }
        if accountDeletionDeviceError != nil {
            updateAccountDeletionStage("device", status: .active)
            accountDeletionDeviceError = library.retryDeletedAccountDeviceCleanup(accountID: account.appUserID)
            updateAccountDeletionStage(
                "device",
                status: accountDeletionDeviceError == nil ? .complete : .failed,
                detail: accountDeletionDeviceError ?? library.deletedAccountDeviceCleanupNotice ?? "Account-scoped per codes data stored on this device was cleared."
            )
        }
        if accountDeletionIdentityError != nil {
            await removeAccountDeletionIdentity(account: account)
        }
        finishAccountDeletionResult()
    }

    private func finishAccountDeletionResult() {
        if accountDeletionDeviceError == nil && accountDeletionIdentityError == nil {
            accountDeletionResultMessage = deletionIncludedAppleBilling
                ? "Your account was deleted. Cancel your subscription in Apple’s subscription settings to stop billing."
                : "Your per codes account and synced data were deleted."
        } else {
            accountDeletionResultMessage = "per codes data was deleted, but the stages marked Needs attention remain. Retry cleanup or contact support."
        }
    }

    private var signOutConfirmationMessage: String {
        guard library.hasUnresolvedWorkBeforeSignOut else {
            return "Your saved work stays in your account. Signing out won’t cancel a subscription."
        }

        let pendingCount = library.pendingUserContentSyncCount
        let conflictCount = library.userContentSyncConflicts.count
        let pendingText = pendingCount == 1 ? "1 local change is waiting to sync" : "\(pendingCount) local changes are waiting to sync"
        let conflictText = conflictCount == 1 ? "1 conflict needs review" : "\(conflictCount) conflicts need review"
        let detail = pendingCount > 0 && conflictCount > 0
            ? "\(pendingText), and \(conflictText)."
            : (pendingCount > 0 ? "\(pendingText)." : "\(conflictText).")

        return "\(detail) Your work stays on this iPhone and reappears when you sign back in to this account."
    }

    private func signOut() {
        Task {
            await library.signOut(clerk: clerk)
        }
    }

    private var syncRecoveryControls: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(library.userContentSyncCheckpoint?.lastErrorMessage == nil ? library.syncStatusTitle : "Sync paused", systemImage: "arrow.triangle.2.circlepath")
                .font(.subheadline.weight(.semibold))
            Button(library.userContentSyncCheckpoint?.lastErrorMessage == nil ? "Sync now" : "Retry sync") {
                guard library.isNetworkAvailable else {
                    showsSyncOfflineAlert = true
                    return
                }
                let session = library.privateSessionID
                Task {
                    await library.syncNow()
                    guard library.privateSessionID == session else { return }
                    syncFeedback = library.syncStatusTitle
                }
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .disabled(!library.canSyncNow)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .alert("Connect to the internet to retry sync", isPresented: $showsSyncOfflineAlert) {
            Button("OK", role: .cancel) {}
        }
    }

    private var syncConflictReviewCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Label("Sync Conflicts", systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)

                Spacer(minLength: 0)

                Text("\(library.userContentSyncConflicts.count)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.orange.opacity(0.14), in: Capsule(style: .continuous))
            }

            Text("Choose which copy to keep for each item before signing out. Resolve important work one item at a time.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                ForEach(Array(library.userContentSyncConflicts.enumerated()), id: \.element.id) { index, conflict in
                    syncConflictRow(conflict)

                    if index < library.userContentSyncConflicts.count - 1 {
                        CodeHairline()
                    }
                }
            }

            if library.isAccountBusy {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Resolving conflict…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(colorScheme == .dark ? 0.12 : 0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .popover(item: $pendingSyncConflictResolution, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) { request in
            syncConflictResolutionPopover(request)
                .presentationCompactAdaptation(.popover)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sync conflicts requiring review")
    }

    private func syncConflictRow(_ conflict: UserContentSyncConflict) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(conflict.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text("Record \(conflict.recordReference)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } icon: {
                Image(systemName: conflict.systemImage)
                    .foregroundStyle(.orange)
            }

            Text(conflict.message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    syncConflictChoiceButtons(conflict)
                }

                VStack(spacing: 8) {
                    syncConflictChoiceButtons(conflict)
                }
            }
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func syncConflictChoiceButtons(_ conflict: UserContentSyncConflict) -> some View {
        Button("Keep This iPhone") {
            pendingSyncConflictResolution = PendingSyncConflictResolution(conflict: conflict, keepLocal: true)
        }
        .buttonStyle(.borderedProminent)
        .disabled(library.isAccountBusy)

        Button("Use Server Copy") {
            pendingSyncConflictResolution = PendingSyncConflictResolution(conflict: conflict, keepLocal: false)
        }
        .buttonStyle(.bordered)
        .disabled(library.isAccountBusy)
    }

    private func syncConflictResolutionPopover(_ request: PendingSyncConflictResolution) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(request.keepLocal ? "Keep this iPhone’s copy?" : "Use the server copy?")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)

            Text(request.keepLocal
                ? "per codes will retry this iPhone’s \(request.conflict.displayTitle.lowercased()) and replace the server copy if the server accepts it."
                : "per codes will discard this iPhone’s conflicting change and apply the current server copy. This local change cannot be recovered afterward."
            )
            .font(.body)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Button(request.keepLocal ? "Keep This iPhone" : "Use Server Copy", role: request.keepLocal ? nil : .destructive) {
                pendingSyncConflictResolution = nil
                Task {
                    let session = library.privateSessionID
                    await library.resolveUserContentSyncConflict(request.conflict, keepLocal: request.keepLocal)
                    guard library.privateSessionID == session else { return }
                    syncFeedback = library.statusMessage
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(request.keepLocal ? Color.appChrome : .red)

            Button("Cancel", role: .cancel) {
                pendingSyncConflictResolution = nil
            }
            .buttonStyle(.plain)
        }
        .frame(width: 320, alignment: .leading)
        .padding(24)
    }

    private var previewFontSize: CGFloat {
        CGFloat(library.readerTheme.fontSize)
    }

    private func settingsDangerButton(
        title: String,
        systemImage: String,
        action: ClearSettingsAction,
        disabled: Bool = false
    ) -> some View {
        Button {
            pendingClearAction = action
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)

                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .frame(minHeight: 44)
        .alert(action.confirmationTitle, isPresented: Binding(
            get: { pendingClearAction == action },
            set: { if !$0 && pendingClearAction == action { pendingClearAction = nil } }
        )) {
            Button("Cancel", role: .cancel) {}
            Button(action.confirmationButtonTitle, role: .destructive) { performClearAction(action) }
        } message: { Text(clearActionMessage(action)) }
    }

    private func clearActionMessage(_ action: ClearSettingsAction) -> String {
        let count: Int
        switch action {
        case .clearBookmarks: count = library.settingsSavedPassageCount
        case .clearNotes: count = library.settingsNoteCount
        case .clearSearches:
            return library.signedInAccount == nil
                ? "This removes recent searches and recently viewed sections on this device."
                : action.message
        }
        let recovery = " Restore from Trash within 30 days."
        return "\(count) items on this device. " + action.message + recovery
    }

    private func performClearAction(_ action: ClearSettingsAction) {
        pendingClearAction = nil
        if action == .clearSearches { library.clearRecentSearches(); return }
        Task {
            await library.performRecoverableSettingsDeletion(requireTrash: true) {
                switch action {
                case .clearBookmarks: library.clearAllBookmarks()
                case .clearNotes: library.clearAllNotes()
                case .clearSearches: break
                }
            }
            showsContentTrash = true
        }
    }

}

struct ProSubscriptionStoreView: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.purchase) private var purchase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
#if DEBUG
    var previewPrice: String? = nil
#endif
    @State private var policiesAccepted = false
    private let defaultTermsURL = URL(string: "https://per.codes/terms")!
    private let defaultPrivacyPolicyURL = URL(string: "https://per.codes/privacy")!
    private let defaultRefundsURL = URL(string: "https://per.codes/refunds")!

    private var termsURL: URL {
        URL(string: library.currentPolicyConfiguration?.documents?.terms.url ?? "") ?? defaultTermsURL
    }

    private var privacyPolicyURL: URL {
        URL(string: library.currentPolicyConfiguration?.documents?.privacy.url ?? "") ?? defaultPrivacyPolicyURL
    }

    private var refundsURL: URL {
        URL(string: library.currentPolicyConfiguration?.documents?.subscriptionsAndRefunds.url ?? "") ?? defaultRefundsURL
    }

    private var displayPrice: String? {
#if DEBUG
        if let previewPrice { return previewPrice }
#endif
        return library.proProductDisplayPrice
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        HStack(spacing: 10) {
                            (UIImage(named: "Section Symbol60x60").map { Image(uiImage: $0) } ?? Image("LaunchSection"))
                                .resizable()
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .accessibilityHidden(true)
                            Text("Per Codes")
                                .font(.headline)
                        }

                        Text("Pro Monthly")
                            .font(.largeTitle.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)

                        VStack(alignment: .leading, spacing: 14) {
                            benefit("Unlimited saved passages and notes", systemImage: "bookmark")
                            benefit("Projects, Notes, and reports", systemImage: "folder")
                            benefit("Professional exports, sync, and offline access", systemImage: "arrow.down.document")
                            benefit("100 Assistant turns per UTC calendar month", systemImage: "sparkle")
                        }

                        Spacer(minLength: 0)

                        VStack(alignment: .leading, spacing: 16) {
                            billingDetails
                            policyControls
                            purchaseControls
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 440, minHeight: geometry.size.height, alignment: .topLeading)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        library.dismissProSubscriptionStore()
                        dismiss()
                    } label: {
                        ToolbarActionIcon(systemImage: "xmark")
                    }
                    .buttonStyle(.plain)
                    .disabled(library.isStoreKitBusy)
                    .accessibilityLabel("Close Pro")
                }
            }
            .modifier(AccountLinksInApp())
            .interactiveDismissDisabled(library.isStoreKitBusy)
        }
    }

    private func benefit(_ title: LocalizedStringKey, systemImage: String) -> some View {
        Label {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
                .frame(width: 25)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
    }

    private var billingDetails: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if let displayPrice {
                    Text("\(displayPrice) per month")
                } else {
                    Text("See the price in the App Store")
                }
            }
            .font(.title2.weight(.semibold))
            .accessibilityIdentifier("pro-monthly-price")

            Text("No free trial. Apple bills you when you subscribe and renews monthly until canceled. Cancel before renewal in Apple subscription settings.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("Reading and in-chapter search are free. Pro includes 100 Assistant turns per UTC calendar month.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var policyControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("I agree to the linked policies and monthly renewal at the price shown until I cancel.", isOn: $policiesAccepted)
                .font(.footnote.weight(.medium))

            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 14))
            layout {
                Link("Terms", destination: termsURL)
                Link("Privacy", destination: privacyPolicyURL)
                Link("Subscription and Refunds", destination: refundsURL)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private var purchaseControls: some View {
        VStack(spacing: 6) {
            Button {
                Task {
                    await library.purchasePro(
                        using: purchase,
                        acceptedPolicyVersions: policiesAccepted
                            ? library.currentPolicyConfiguration?.versions
                            : nil
                    )
                }
            } label: {
                HStack(spacing: 10) {
                    if library.isStoreKitBusy && !library.isStoreKitRestoreInProgress {
                        ProgressView()
                            .tint(subscribeButtonForegroundColor)
                    }
                    Text(library.isStoreKitBusy && !library.isStoreKitRestoreInProgress ? "Contacting Apple…" : "Subscribe")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(subscribeButtonForegroundColor)
                .background(subscribeButtonBackgroundColor, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .disabled(library.isStoreKitBusy || !policiesAccepted)

            AccountOperationFeedback(message: library.storeKitOperationMessage)

            Button {
                Task { await library.restorePurchases() }
            } label: {
                HStack(spacing: 10) {
                    if library.isStoreKitRestoreInProgress { ProgressView() }
                    Text(library.isStoreKitRestoreInProgress ? "Checking purchases…" : "Restore Purchases")
                        .font(.subheadline.weight(.medium))
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .disabled(library.isStoreKitBusy)
        }
    }

    private var subscribeButtonBackgroundColor: Color {
        if library.isStoreKitBusy || !policiesAccepted { return Color(uiColor: .secondarySystemBackground) }
        return Color.primary
    }

    private var subscribeButtonForegroundColor: Color {
        if library.isStoreKitBusy || !policiesAccepted { return Color.secondary }
        return Color(uiColor: .systemBackground)
    }
}

private struct PendingSyncConflictResolution: Identifiable, Equatable {
    let conflict: UserContentSyncConflict
    let keepLocal: Bool

    var id: String {
        "\(conflict.id):\(keepLocal ? "local" : "server")"
    }
}

private enum ClearSettingsAction: Identifiable, Equatable {
    case clearSearches
    case clearBookmarks
    case clearNotes

    var id: String { buttonTitle }

    var buttonTitle: String {
        switch self {
        case .clearSearches:
            return "Clear Recent Searches"
        case .clearBookmarks:
            return "Move All Saved Passages to Trash"
        case .clearNotes:
            return "Move All Section Notes to Trash"
        }
    }

    var confirmationButtonTitle: String {
        switch self {
        case .clearSearches: buttonTitle
        case .clearBookmarks, .clearNotes: "Move to Trash"
        }
    }

    var confirmationTitle: String {
        switch self {
        case .clearSearches:
            return "Clear recent searches?"
        case .clearBookmarks:
            return "Move all saved passages to Trash?"
        case .clearNotes:
            return "Move all section notes to Trash?"
        }
    }

    var message: String {
        switch self {
        case .clearSearches:
            return "This removes recent searches and Recently Viewed sections from this account across synced devices. Pinned searches remain."
        case .clearBookmarks:
            return "This removes every passage in Saved and every saved Project evidence item across all code versions. Projects and notes are not affected."
        case .clearNotes:
            return "This affects section notes across all code versions. Documents in Notes, saved passages and tags remain."
        }
    }
}

#if DEBUG
#Preview("Settings") {
    SettingsView()
        .environmentObject(CodeLibraryViewModel.preview())
        .preferredColorScheme(.light)
}
#endif

private struct AccountOperationFeedback: View {
    let message: String?

    var body: some View {
        if let message {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("storekit-operation-message")
        }
    }
}

private struct SharedAccountProfileView: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @State private var draftProfile: AccountProfile?
    @State private var isSaving = false
    @State private var errorMessage: String?

    private let roles: [(String, String)] = [
        ("", "Select a role"), ("architect_designer", "Architect or designer"),
        ("engineer", "Engineer"), ("code_zoning_consultant", "Code or zoning consultant"),
        ("expeditor_filing_representative", "Expeditor or filing representative"),
        ("contractor", "Contractor"), ("owner_operator", "Owner or operator"),
        ("student", "Student"), ("other", "Other")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let profile = draftProfile ?? library.settingsAccountProfile {
                if draftProfile != nil {
                    TextField("Name", text: textBinding(\.displayName))
                        .textContentType(.name)
                    Text(profile.email ?? "Email unavailable").foregroundStyle(.secondary)
                    Picker("Professional role", selection: textBinding(\.professionalRole)) {
                        ForEach(roles, id: \.0) { role in Text(role.1).tag(role.0) }
                    }
                    if profile.professionalRole == "other" {
                        TextField("Describe your role", text: textBinding(\.professionalRoleOther))
                    }
                    Toggle("Product updates, tips, and announcements", isOn: Binding(
                        get: { draftProfile?.productEmailOptIn ?? false },
                        set: { draftProfile?.productEmailOptIn = $0 }
                    ))
                    HStack {
                        Button("Cancel") { draftProfile = nil }
                        Spacer()
                        Button(isSaving ? "Saving…" : "Save changes") { Task { await save() } }
                            .disabled((profile.displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .disabled(isSaving)
                } else {
                    Text(profile.displayName ?? "Your profile").font(.title2.weight(.semibold))
                    Label(profile.email ?? "Email unavailable", systemImage: "envelope")
                        .foregroundStyle(.secondary).textSelection(.enabled)
                    if let role = profile.professionalRole, !role.isEmpty {
                        Label(role == "other" ? (profile.professionalRoleOther ?? "Other") : (roles.first { $0.0 == role }?.1 ?? role), systemImage: "briefcase")
                            .foregroundStyle(.secondary)
                    }
                    Button { draftProfile = profile } label: {
                        Label("Edit profile", systemImage: "pencil").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
                }
            } else {
                Text(library.signedInAccount?.displayName ?? "Your profile").font(.headline)
                Text(library.signedInAccount?.email ?? "Email unavailable").foregroundStyle(.secondary)
            }
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundStyle(.red)
                if library.settingsAccountProfile == nil { Button("Retry") { Task { await load() } } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(isSaving)
        .task { if library.settingsAccountProfile == nil { await load() } }
    }

    private func textBinding(_ keyPath: WritableKeyPath<AccountProfile, String?>) -> Binding<String> {
        Binding(get: { draftProfile?[keyPath: keyPath] ?? "" }, set: { draftProfile?[keyPath: keyPath] = $0 })
    }

    private func load() async {
        errorMessage = nil
        do { try await library.refreshSettingsAccountProfile() }
        catch is CancellationError { }
        catch {
            if library.settingsAccountProfile == nil, draftProfile == nil {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func save() async {
        guard var profile = draftProfile else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        if profile.professionalRole != "other" { profile.professionalRoleOther = "" }
        do {
            try await library.saveAccountProfile(profile)
            draftProfile = nil
            await load()
        } catch is CancellationError { }
        catch { errorMessage = error.localizedDescription }
    }
}


private struct ContentTrashView: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var projectID: String?
    @State private var kind = ""
    @State private var loaded = false
    @State private var loading = true
    @State private var permanent: ContentTrashEntry?
    @State private var confirmation = ""

    private static let types = ["project": "Projects", "collection": "Collections", "notebookCard": "Notes",
                                "savedItem": "Passages", "annotation": "Section notes", "projectSection": "Passage links"]
    private var visibleEntries: [ContentTrashEntry] {
        library.contentTrashEntries.filter { entry in
            kind.isEmpty || entry.kinds?.contains(kind) == true
        }
    }

    private func refresh() async {
        loading = true
        await library.refreshContentTrash(projectID: projectID)
        guard !Task.isCancelled else { return }
        loaded = library.contentTrashMessage == nil
        loading = false
    }

    private func parentNames(_ entry: ContentTrashEntry) -> String {
        let names = (entry.projectIDs ?? []).compactMap { library.folder(forBackendProjectID: $0)?.name }
        return Set(names + (entry.projectNames ?? [])).subtracting([entry.title]).sorted().joined(separator: ", ")
    }

    private func row(_ entry: ContentTrashEntry) -> some View {
        Section {
            DisclosureGroup {
                TrashPreview(entryID: entry.id, projectID: projectID)
                    .id(entry.id)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title).font(.headline)
                    let detail = [entry.description ?? "", parentNames(entry)].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !detail.isEmpty { Text(detail).font(.subheadline) }
                    if let expiry = ListTimestamp.date(from: entry.expiresAt) {
                        Text("Expires \(expiry.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .contextMenu {
                Button("Delete Permanently", role: .destructive) { confirmation = ""; permanent = entry }
            }
            Button("Restore") {
                Task { await library.updateContentTrash(action: "restore", id: entry.id, projectID: projectID) }
            }.accessibilityLabel("Restore \(entry.title)")
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Scope", selection: $projectID) {
                        Text("All my items").tag(nil as String?)
                        if let id = library.activeBackendProjectID { Text("This project").tag(Optional(id)) }
                    }
                    Picker("Type", selection: $kind) {
                        Text("All types").tag("")
                        ForEach(Self.types.keys.sorted(), id: \.self) { key in Text(Self.types[key] ?? key).tag(key) }
                    }
                }.disabled(loading)
                if loading || library.isContentTrashBusy { ProgressView("Loading Trash…") }
                if let message = library.contentTrashMessage { Text(message).font(.footnote) }
                if loaded && !loading {
                    if visibleEntries.isEmpty {
                        Text(!kind.isEmpty ? "No deleted items of this type." : projectID == nil ? "Trash is empty." : "No deleted items in this project.")
                        if projectID != nil || !kind.isEmpty {
                            Button("View all Trash") { kind = ""; projectID = nil }
                        }
                    }
                    ForEach(visibleEntries) { entry in row(entry) }
                } else if !loading && library.contentTrashMessage != nil {
                    Button("Retry") { Task { await refresh() } }
                }
            }
            .disabled(library.isContentTrashBusy)
            .navigationTitle("Trash")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: projectID) { await refresh() }
            .onChange(of: library.activeBackendProjectID) { _, _ in projectID = nil }
            .refreshable { await refresh() }
            .alert("Permanently delete \(permanent?.title ?? "")?", isPresented: Binding(
                get: { permanent != nil }, set: { if !$0 { permanent = nil } }
            ), presenting: permanent) { entry in
                TextField("Type DELETE", text: $confirmation).autocorrectionDisabled()
                Button("Delete Permanently", role: .destructive) {
                    guard confirmation == "DELETE" else { return }
                    Task { await library.updateContentTrash(action: "purge", id: entry.id, confirmation: "DELETE", projectID: projectID) }
                }.disabled(confirmation != "DELETE")
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("All included items will be removed. Type DELETE to confirm. This cannot be undone.") }
        }
    }
}

private struct TrashPreview: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    let entryID: String
    let projectID: String?
    @State private var items: [ContentTrashItem]?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let items {
                ForEach(items.indices, id: \.self) { index in
                    let item = items[index]
                    let labels = ["project": item.folderType == "reference" ? "Collection" : "Project", "notebookCard": "Note",
                                  "annotation": "Section note", "savedItem": "Passage", "projectSection": "Passage link"]
                    let parts = [labels[item.kind], item.name, item.codeLabel, item.editionLabel, item.sectionNumber, item.title]
                    Text(parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline.bold())
                    if let excerpt = item.excerpt, !excerpt.isEmpty { Text(excerpt).font(.footnote) }
                }
            } else if failed {
                Button("Retry loading contents") { attempt += 1 }
            } else { ProgressView("Loading contents…") }
        }.task(id: attempt) {
            failed = false
            do { items = try await library.inspectTrash(entryID, projectID: projectID) }
            catch { failed = true }
        }
    }
}
