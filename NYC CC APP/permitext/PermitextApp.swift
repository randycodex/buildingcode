import AuthenticationServices
import Security
import SwiftUI
import UIKit
import os.signpost
import ClerkKit
import ClerkKitUI
import StoreKit

private struct PermitextClerkEnvironmentKey: EnvironmentKey {
    static let defaultValue: Clerk? = nil
}

extension EnvironmentValues {
    var permitextClerk: Clerk? {
        get { self[PermitextClerkEnvironmentKey.self] }
        set { self[PermitextClerkEnvironmentKey.self] = newValue }
    }
}

private struct PermitextAuthenticationView: View {
    let clerk: Clerk?
    var createsAccount = false
    var onBrowse: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: CodeLibraryViewModel
    @State private var step: Step = .methods
    @State private var email = ""
    @State private var secret = ""
    @State private var resetting = false
    @State private var switched = false
    @State private var busy = false
    @State private var prepared = false
    @State private var message: String?
    @State private var recovery = false
    @State private var signIn: SignIn?
    @State private var signUp: SignUp?
    @State private var factor: SignIn.MfaType?

    private enum Step { case methods, email, password, code, consent }
    @State private var acceptedTerms = false
    private var registering: Bool { createsAccount != switched }
    private var welcome: Bool { onBrowse != nil }
    private var title: String {
        switch step {
        case .methods: registering ? "Create account" : "Sign in"
        case .email: registering ? "Create your account" : "Sign in with email"
        case .password: resetting ? "Choose a new password" : (signUp == nil ? "Enter your password" : "Create a password")
        case .code: "Enter verification code"
        case .consent: "Finish creating your account"
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    if !welcome || step != .methods {
                        HStack {
                            Button {
                                if step == .methods { dismiss() }
                                else { reset() }
                            } label: {
                                Image(systemName: step == .methods ? "xmark" : "chevron.left")
                                    .frame(width: 44, height: 44)
                                    .background(.quaternary, in: Circle())
                            }.accessibilityLabel(step == .methods ? "Close" : "Back")
                            Spacer()
                        }
                    }
                    if step == .methods {
                        Spacer(minLength: 12)
                        if welcome {
                            ZStack {
                                ForEach(0..<8, id: \.self) { index in
                                    Image("LaunchGlyph\(index)")
                                        .resizable()
                                        .scaledToFit()
                                }
                            }
                            .aspectRatio(3, contentMode: .fit)
                            .frame(maxWidth: 300)
                            .offset(y: -6)
                            .foregroundStyle(.primary)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Per Codes")
                            .accessibilityAddTraits([.isImage, .isHeader])
                            .accessibilityIdentifier("welcome-wordmark")
                            .frame(maxWidth: .infinity)
                        } else {
                            Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                        }
                        if welcome && library.sessionExpired {
                            Text("Your session expired. Sign in again to reconnect your saved work.")
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 16)
                        action("Continue with email", icon: "envelope.fill", primary: true) { step = .email }
                        action("Continue with Apple", icon: "apple.logo") {
                            run { try await advance($0.auth.signInWithApple()) }
                        }
                        action("Continue with Google") {
                            run { try await advance($0.auth.signInWithOAuth(provider: .google, prefersEphemeralWebBrowserSession: true)) }
                        }
                    } else {
                        Text(title).font(.title.bold()).frame(maxWidth: .infinity, alignment: .leading)
                        fields
                        Spacer(minLength: 12)
                    }
                    if let error = message ?? (welcome ? library.accountAuthenticationMessage : nil) {
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                    }
                    if welcome, let clerk, prepared, clerk.isAuthFlowComplete, library.accountAuthenticationMessage != nil, !library.isAccountBusy {
                        Button("Finish signing in") { Task { await library.finishFirstUseAuthentication(clerk: clerk) } }
                    }
                    if recovery {
                        Button("More sign-in options") {
                            run { try await $0.auth.startHostedAuth(mode: registering ? .signUp : .signIn, prefersEphemeralWebBrowserSession: true) }
                        }
                    }
                    if busy || library.isAccountBusy { ProgressView() }
                    if step != .methods {
                        action(step == .code ? "Verify" : "Continue", primary: true, perform: submit)
                            .disabled(step == .consent ? !acceptedTerms :
                                step == .email ? email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : secret.isEmpty)
                    }
                    if step == .email || (!welcome && step == .methods) {
                        Button(registering ? "Already have an account? Sign in" : "New to Per Codes? Create account") {
                            switched.toggle()
                            message = nil
                            recovery = false
                        }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
                        .accessibilityIdentifier("authentication-switch-mode")
                    }
                    if let onBrowse, step == .methods {
                        Button("Browse codes", action: onBrowse).font(.headline).frame(minHeight: 44)
                    }
                    OnboardingPolicyLinks()
                }
                .multilineTextAlignment(.center)
                .buttonStyle(.plain)
                .padding(24)
                .frame(maxWidth: 460, minHeight: proxy.size.height)
                .frame(maxWidth: .infinity)
                .disabled(busy || library.isAccountBusy)
            }.scrollDismissesKeyboard(.interactively)
        }
        .interactiveDismissDisabled(busy)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .onChange(of: clerk?.isAuthFlowComplete) { _, complete in
            guard prepared, complete == true, let clerk else { return }
            if welcome { Task { await library.finishFirstUseAuthentication(clerk: clerk) } }
            else { dismiss() }
        }
    }

    private func action(_ label: String, icon: String? = nil, primary: Bool = false, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack {
                if let icon { Image(systemName: icon) }
                Text(label)
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(primary ? Color(uiColor: .systemBackground) : Color.primary)
            .background(primary ? Color.primary : Color(uiColor: .secondarySystemBackground), in: Capsule())
        }
    }

    @ViewBuilder private var fields: some View {
        Group {
            switch step {
            case .email, .methods:
                TextField("Email address", text: $email).textContentType(.emailAddress)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            case .password:
                SecureField("Password", text: $secret).textContentType(signUp == nil && !resetting ? .password : .newPassword)
            case .code:
                TextField("Verification code", text: $secret).textContentType(.oneTimeCode).keyboardType(.numberPad)
            case .consent:
                Toggle("I agree to the Terms of Use and acknowledge the Privacy Policy.", isOn: $acceptedTerms)
                    .accessibilityIdentifier("authentication-legal-consent")
            }
        }
        .multilineTextAlignment(.leading).padding(16)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .onSubmit(submit)
        if step == .code {
            if factor == .totp {
                Text("Use your authenticator app.")
            } else {
                Text(factor == .phoneCode ? "Check your text messages." : "Check your email for a code.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Resend code") {
                    run { _ in
                        if let signUp { self.signUp = try await signUp.sendEmailCode() }
                        if let signIn {
                            if resetting && factor == nil {
                                self.signIn = try await signIn.sendResetPasswordEmailCode()
                                message = "A new code was sent."
                                return
                            }
                            switch factor {
                            case .phoneCode: self.signIn = try await signIn.sendMfaPhoneCode()
                            case .emailCode: self.signIn = try await signIn.sendMfaEmailCode()
                            default: self.signIn = try await signIn.sendEmailCode()
                            }
                        }
                        message = "A new code was sent."
                    }
                }.frame(minHeight: 44)
            }
        }
        if step == .password && signUp == nil && !resetting {
            if let attempt = signIn, attempt.supportedFirstFactors?.contains(where: { $0.strategy == .emailCode }) == true {
                Button("Email me a code instead") {
                    run { _ in
                        signIn = try await attempt.sendEmailCode()
                        secret = ""
                        step = .code
                    }
                }.frame(minHeight: 44)
            }
            Button("Forgot password?") {
                run { _ in
                    self.signIn = try await signIn?.sendResetPasswordEmailCode()
                    resetting = true
                    secret = ""
                    step = .code
                }
            }
        }
    }

    private func reset() {
        acceptedTerms = false
        step = .methods
        secret = ""
        signIn = nil
        signUp = nil
        factor = nil
        resetting = false
        message = nil
        recovery = false
    }

    private func run(_ operation: @escaping @MainActor (Clerk) async throws -> Void) {
        guard !busy else { return }
        guard let clerk else { message = "Sign-in is unavailable. Try again later."; return }
        busy = true
        message = nil
        recovery = false
        Task {
            defer { busy = false }
            do {
                if !prepared {
                    // Wait for persisted sessions before accepting any new authentication.
                    for _ in 0..<40 where !clerk.isLoaded {
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    guard clerk.isLoaded else {
                        message = "Sign-in is unavailable. Check your connection and try again."
                        return
                    }
                    if clerk.session != nil {
                        do { try await clerk.auth.signOut() }
                        catch { try await Clerk.clearAllKeychainItemsAndWait() }
                        guard clerk.session == nil else { throw PermitextAuthenticationPreparationError.staleSessionRemains }
                    }
                    prepared = true
                }
                try await operation(clerk)
            } catch is CancellationError {
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            } catch let error as ASAuthorizationError where error.code == .canceled {
            } catch {
                message = (error as? ClerkAPIError)?.longMessage ?? "Couldn’t continue. Please try again."
                recovery = true
            }
        }
    }

    private func submit() {
        run { clerk in
            switch step {
            case .methods: break
            case .consent:
                guard acceptedTerms, let signUp, signUp.missingFields.contains(.legalAccepted) else { return }
                try await advance(.signUp(signUp.update(legalAccepted: true)))
            case .email:
                let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
                if registering {
                    try await advance(.signUp(clerk.auth.signUp(emailAddress: address)))
                } else {
                    do {
                        try await advance(.signIn(clerk.auth.signIn(address)))
                    } catch let error as ClerkAPIError where error.code == "form_identifier_not_found" {
                        switched.toggle()
                        message = "No account found. Continue to create one with this email."
                    }
                }
            case .password:
                if let signUp { try await advance(.signUp(signUp.update(password: secret))) }
                else if let signIn {
                    if resetting { try await advance(.signIn(signIn.resetPassword(newPassword: secret))) }
                    else { try await advance(.signIn(signIn.authenticateWithPassword(secret))) }
                }
            case .code:
                if let signUp { try await advance(.signUp(signUp.verifyEmailCode(secret))) }
                else if let signIn {
                    if let factor { try await advance(.signIn(signIn.verifyMfaCode(secret, type: factor))) }
                    else { try await advance(.signIn(signIn.verifyCode(secret))) }
                }
            }
        }
    }

    private func advance(_ result: TransferFlowResult) async throws {
        secret = ""
        switch result {
        case .signUp(let attempt):
            signUp = attempt
            signIn = nil
            if attempt.status == .complete { return }
            if attempt.missingFields.contains(.password) { step = .password; return }
            if attempt.unverifiedFields.contains(.emailAddress) {
                signUp = try await attempt.sendEmailCode()
                step = .code
                return
            }
            if attempt.missingFields.contains(.legalAccepted) {
                acceptedTerms = false
                step = .consent
                return
            }
        case .signIn(let attempt):
            signIn = attempt
            signUp = nil
            switch attempt.status {
            case .complete: return
            case .needsNewPassword: resetting = true; step = .password; return
            case .needsFirstFactor:
                let methods = attempt.supportedFirstFactors?.map(\.strategy) ?? []
                if methods.contains(.password) { step = .password; return }
                if methods.contains(.emailCode) {
                    signIn = try await attempt.sendEmailCode()
                    step = .code
                    return
                }
            case .needsSecondFactor, .needsClientTrust:
                let methods = attempt.supportedSecondFactors?.map(\.strategy) ?? []
                if methods.contains(.emailCode) {
                    signIn = try await attempt.sendMfaEmailCode()
                    factor = .emailCode
                } else if methods.contains(.totp) { factor = .totp }
                else if methods.contains(.phoneCode) {
                    signIn = try await attempt.sendMfaPhoneCode()
                    factor = .phoneCode
                }
                if factor != nil { step = .code; return }
            default: break
            }
        }
        message = "Your account needs another verification step."
        recovery = true
    }
}

private enum PermitextAuthenticationPreparationError: Error {
    case staleSessionRemains
}

enum PermitextLifecyclePolicy {
    static func isHostedUnitTest(environment: [String: String]) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCInjectBundleInto"] != nil
    }

    static func runsNormalDebugLifecycle(
        hasPhysicalStressConfiguration: Bool,
        hasPhase3ResearchConfiguration: Bool,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        !hasPhysicalStressConfiguration
            && !hasPhase3ResearchConfiguration
            && !isHostedUnitTest(environment: environment)
    }
}

@main
struct PermitextApp: App {
    @StateObject private var library: CodeLibraryViewModel
    @State private var sharedReaderLink: SharedReaderLink?
    @State private var savedReportLink: SavedProjectReportLink?
    @State private var openedExternalDestination = false
    @Environment(\.scenePhase) private var scenePhase
    private let clerk: Clerk?

#if DEBUG
    private let physicalStressConfiguration: NativeReaderPhysicalStressConfiguration?
    private let phase3ResearchConfiguration: Phase3EntitledResearchConfiguration?
    private let freshInstallTestDefaults: UserDefaults?

    init() {
        if ProcessInfo.processInfo.arguments.contains("--permitext-end-fresh-install-test") {
            UserDefaults.standard.removeObject(forKey: "permitext.debug.pendingFreshSignIn")
        }
        let requestedFreshStart = Self.consumeFreshInstallTestRequest()
        if requestedFreshStart { UserDefaults.standard.set(true, forKey: "permitext.debug.pendingFreshSignIn") }
        let freshInstallTestDefaults = UserDefaults.standard.bool(forKey: "permitext.debug.pendingFreshSignIn")
            ? UserDefaults(suiteName: "com.randycodex.permitext.fresh-install-test") : nil
        self.freshInstallTestDefaults = freshInstallTestDefaults
        if requestedFreshStart { freshInstallTestDefaults?.removePersistentDomain(forName: "com.randycodex.permitext.fresh-install-test") }
        clerk = Self.configuredClerkIfAvailable(isolatesCredentials: freshInstallTestDefaults != nil)
        if let preparedResearchHarness = Phase3EntitledResearchConfiguration.prepareIfRequested() {
            phase3ResearchConfiguration = preparedResearchHarness.configuration
            physicalStressConfiguration = nil
            _library = StateObject(wrappedValue: preparedResearchHarness.library)
        } else if let preparedStressHarness = NativeReaderPhysicalStressConfiguration.prepareIfRequested() {
            phase3ResearchConfiguration = nil
            physicalStressConfiguration = preparedStressHarness.configuration
            _library = StateObject(wrappedValue: preparedStressHarness.library)
        } else {
            phase3ResearchConfiguration = nil
            physicalStressConfiguration = nil
            if UserDefaults.standard.string(forKey: PermitextBackendConfiguration.apiBaseURLDefaultsKey) == nil {
                PermitextBackendConfiguration.setDebugHTTPBaseURL("https://per.codes")
            }
            if let defaults = freshInstallTestDefaults {
                _library = StateObject(wrappedValue: CodeLibraryViewModel(
                    locator: BundleDatabaseLocator(defaults: defaults),
                    continuityStore: ContinuityStore(defaults: defaults),
                    readerThemeStore: ReaderThemeStore(defaults: defaults),
                    preferencesDefaults: defaults,
                    entitlementService: LocalEntitlementService(defaults: defaults),
                    lifetimeGrantLookupClient: LocalLifetimeGrantLookupClient(defaults: defaults),
                    loadsPersistedAccount: false,
                    persistsSignedInAccount: false
                ))
            } else {
                _library = StateObject(wrappedValue: CodeLibraryViewModel())
            }
        }
        Self.configureTabBarAppearance()
    }

    private static func consumeFreshInstallTestRequest() -> Bool {
        if ProcessInfo.processInfo.arguments.contains("--permitext-fresh-install-test") { return true }
        let files = FileManager.default
        guard let documents = files.urls(for: .documentDirectory, in: .userDomainMask).first else { return false }
        let request = documents.appendingPathComponent(".permitext-fresh-install-test")
        // Keep the isolated profile through relaunch until authentication succeeds.
        do {
            guard try request.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return false }
            try files.removeItem(at: request)
            return true
        } catch {
            return false
        }
    }
#else
    init() {
        clerk = Self.configuredClerkIfAvailable()
        _library = StateObject(wrappedValue: CodeLibraryViewModel())
        Self.configureTabBarAppearance()
    }
#endif

    private var runsNormalLifecycle: Bool {
#if DEBUG
        PermitextLifecyclePolicy.runsNormalDebugLifecycle(
            hasPhysicalStressConfiguration: physicalStressConfiguration != nil,
            hasPhase3ResearchConfiguration: phase3ResearchConfiguration != nil
        )
#else
        true
#endif
    }

    private static func configureTabBarAppearance() {
        let appearance = UITabBarAppearance()
        // Leave the native Liquid Glass background to the system on current iOS.
        if #unavailable(iOS 26.0) {
            appearance.configureWithTransparentBackground()
            appearance.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterial)
            appearance.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.22)
            appearance.shadowColor = UIColor.separator.withAlphaComponent(0.35)
        }

        let stacked = appearance.stackedLayoutAppearance
        stacked.normal.iconColor = UIColor.secondaryLabel
        stacked.normal.titleTextAttributes = [
            .foregroundColor: UIColor.secondaryLabel,
            .font: UIFont.systemFont(ofSize: 10, weight: .semibold)
        ]
        stacked.selected.iconColor = UIColor.appChrome
        stacked.selected.titleTextAttributes = [
            .foregroundColor: UIColor.appChrome,
            .font: UIFont.systemFont(ofSize: 10, weight: .semibold)
        ]

        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    private static func configuredClerkIfAvailable(isolatesCredentials: Bool = false) -> Clerk? {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--permitext-disable-clerk") {
            return nil
        }
#endif
        guard
            let publishableKey = Bundle.main.object(forInfoDictionaryKey: "PermitextClerkPublishableKey") as? String,
            !publishableKey.isEmpty,
            !publishableKey.contains("$(")
        else { return nil }
#if DEBUG && targetEnvironment(simulator)
        // Unsigned QA installs lack Keychain access. Clerk asserts during setup
        // in that environment. Keep local browsing available as in guest mode.
        let probe: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.randycodex.permitext.entitlement-check",
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        if SecItemCopyMatching(probe as CFDictionary, nil) == errSecMissingEntitlement {
            NSLog("Per Codes simulator requires a signed build for Clerk Keychain access.")
            return nil
        }
#endif
        if isolatesCredentials {
            return Clerk.configure(publishableKey: publishableKey,
                                   options: .init(keychainConfig: .init(service: "com.randycodex.permitext.clerk-fresh-install-test")))
        }
        return Clerk.configure(publishableKey: publishableKey)
    }

    var body: some Scene {
        WindowGroup {
            Group {
#if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--native-pro-presentation-fixture") {
                    // Presentation-only verification; no purchase or account mutation is started.
                    ProSubscriptionStoreView(previewPrice: "$20.00")
                } else if ProcessInfo.processInfo.arguments.contains("--native-project-facts-fixture") {
                    NavigationStack {
                        ScrollView {
                            VStack(alignment: .leading) {
                                ProjectStructuredFactRow(fact: ProjectStructuredFact(
                                    id: "unknown", key: "occupancy", label: "Occupancy", value: "", status: "unknown",
                                    source: "", sourceText: "", updatedAt: nil))
                                ProjectStructuredFactRow(fact: ProjectStructuredFact(
                                    id: "sourced", key: "sample", label: "Sample imported fact", value: "Sample value for display verification", status: "sourced",
                                    source: "fixture", sourceText: "Sample source record. Retrieved September 15, 2026. This is isolated verification data, not a building determination.",
                                    updatedAt: Date(timeIntervalSince1970: 1_789_430_400)))
                            }.padding()
                        }.navigationTitle("Project facts fixture")
                    }
                } else if let phase3ResearchConfiguration {
                    if ProcessInfo.processInfo.arguments.contains("--native-launch-grid-fixture") {
                        LaunchRoot(externalDestination: false)
                    } else if ProcessInfo.processInfo.arguments.contains("--native-entitlement-delayed-fixture") {
                        NativeDelayedEntitlementHarness()
                    } else if ProcessInfo.processInfo.arguments.contains("--native-access-flow-fixture") {
                        if library.isInitialContentLoaded {
                            PermitextRootNavigation(
                                offersFirstUseExperience: PermitextFirstUseGate.isDebugPresentationForced() && !openedExternalDestination
                            )
                                .task { await library.performStartupAccountSyncIfNeeded() }
                        } else {
                            ProgressView("Loading code library...")
                        }
                    } else if ProcessInfo.processInfo.arguments.contains("--native-project-partial-lookup-fixture") {
                        NativeProjectPartialLookupHarness()
                    } else if ProcessInfo.processInfo.arguments.contains("--native-notebook-retry-fixture") || ProcessInfo.processInfo.arguments.contains("--native-notebook-conflict-fixture") || ProcessInfo.processInfo.arguments.contains("--native-notebook-reference-fixture") || ProcessInfo.processInfo.arguments.contains("--native-notebook-http-fixture") || ProcessInfo.processInfo.arguments.contains("--native-notebook-cold-offline-fixture") {
                        NavigationStack {
                            ProjectNotebookView(projectID: phase3ResearchConfiguration.notebookProjectID, projectName: "Notebook fixture", accentColor: .blue, referenceCandidates: [],
                                // Conflict/deletion acceptance must open its seeded draft
                                // from the real list so dismiss returns to that list.
                                initialCardID: ProcessInfo.processInfo.arguments.contains("--native-notebook-reference-fixture") ? "native-reference-card" : nil,
                                startNewNote: ProcessInfo.processInfo.arguments.contains("--native-notebook-cold-offline-fixture") || (ProcessInfo.processInfo.arguments.contains("--native-notebook-http-fixture") && !ProcessInfo.processInfo.arguments.contains("--native-notebook-http-list-fixture")),
                                cacheDirectoryURL: phase3ResearchConfiguration.cacheDirectoryURL)
                                .safeAreaInset(edge: .top) {
                                    if NativeNotebookRefreshFixtureDiagnostics.enabled {
                                        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                                            Text(NativeNotebookRefreshFixtureDiagnostics.label)
                                                .font(.caption2)
                                                .accessibilityIdentifier("native-notebook-refresh-diagnostics")
                                        }
                                    }
                                }
                        }
                    } else {
                        Phase3EntitledResearchHarness(configuration: phase3ResearchConfiguration)
                    }
                } else if let physicalStressConfiguration {
                    NativeReaderPhysicalStressHarness(configuration: physicalStressConfiguration)
                } else if let snapshotConfiguration = NativeReaderPhase9SnapshotConfiguration.active {
                    NativeReaderPhase9SnapshotHarness(configuration: snapshotConfiguration)
                } else {
                    LaunchRoot(externalDestination: openedExternalDestination)
                }
#else
                LaunchRoot(externalDestination: openedExternalDestination)
#endif
            }
            .codeSoftTopScrollEdges()
            .tint(Color.appChrome)
            .modifier(PermitextAccountFlowPresentation(library: library, ownerID: nil))
            .task { if let clerk { await library.observeClerkSignUp(clerk: clerk) } }
            .onChange(of: library.browserTabSwitchRequest) { _, requestedContext in
                guard let requestedContext else { return }
                library.selectedTab = requestedContext == .primary ? .browse : .browseSecondary
                library.browserTabSwitchRequest = nil
            }
            .simultaneousGesture(TapGesture().onEnded {
                if runsNormalLifecycle { library.recordSyncActivity() }
            })
            .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { _ in
                if runsNormalLifecycle { library.recordSyncActivity() }
            })
            .onChange(of: library.openProjectID) { _, _ in
                if runsNormalLifecycle { library.recordSyncActivity(returning: true) }
            }
            .onChange(of: library.selectedTab) { _, newTab in
                if runsNormalLifecycle { library.recordSyncActivity() }
                switch newTab {
                case .browse:
                    library.syncSelectedCodeSection(from: .primary)
                case .browseSecondary:
                    // Reader 2 owns an independent library model. Switching
                    // tabs must not retarget Reader 1's corpus or cancel its
                    // active content load.
                    break
                default:
                    break
                }
            }
            .onChange(of: library.isInitialContentLoaded) { _, isLoaded in
                guard runsNormalLifecycle else { return }
                guard isLoaded else { return }
                switch library.selectedTab {
                case .browse:
                    library.syncSelectedCodeSection(from: .primary)
                case .browseSecondary:
                    break
                default:
                    break
                }
                Task {
                    await library.reconcileClerkSessionIfNeeded(clerk: clerk)
                    await library.performStartupAccountSyncIfNeeded()
                    if scenePhase == .active {
                        library.startForegroundAutomaticSync()
                    }
                }
            }
            .onChange(of: library.signedInAccount?.appUserID) { _, userID in
                guard runsNormalLifecycle else { return }
                if userID != nil, scenePhase == .active {
                    library.startForegroundAutomaticSync()
                } else {
                    library.stopForegroundAutomaticSync()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                guard runsNormalLifecycle else { return }
                switch phase {
                case .active:
                    library.startForegroundAutomaticSync()
                    Task {
                        await library.reconcileClerkSessionIfNeeded(clerk: clerk)
                        await library.performForegroundAccountSyncIfNeeded()
                    }
                case .inactive, .background:
                    library.stopForegroundAutomaticSync()
                    library.suspendReaderWarmups()
                @unknown default:
                    break
                }
            }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: UIApplication.didReceiveMemoryWarningNotification
                )
            ) { _ in
                library.handleMemoryWarning()
                PreparedChapterHTMLCache.removeAll()
                ChapterHTMLReaderRuntimeCaches.handleMemoryWarning()
                ContentBlockRuntimeCaches.handleMemoryWarning()
                NativeReaderAttributedTextCache.shared.removeAll()
                NativeReaderDocumentStore.shared.handleMemoryWarning()
                os_signpost(.event, log: AppSignpost.memory, name: "memoryWarningHandled")
                os_log(.info, log: AppSignpost.memory, "memoryWarningHandled")
            }
            .onOpenURL { url in
                guard runsNormalLifecycle || PermitextFirstUseGate.isDebugPresentationForced() else { return }
                if let link = SharedReaderLink(url: url) {
                    openedExternalDestination = true
                    library.dismissSignedOutWelcome()
                    sharedReaderLink = link
                    return
                }
                if let report = SavedProjectReportLink(url: url) {
                    openedExternalDestination = true
                    library.dismissSignedOutWelcome()
                    savedReportLink = report
                    return
                }
                if CodeLibraryViewModel.deepLinkedSectionID(from: url) != nil ||
                    (PermitextReleaseSurfaceVisibility.firmCollaboration &&
                     CodeLibraryViewModel.organizationInvitationToken(from: url) != nil) {
                    openedExternalDestination = true
                    library.dismissSignedOutWelcome()
                }
                Task {
                    if await library.handleClerkOpenURL(url, clerk: clerk) { return }
                    library.handleOpenURL(url)
                }
            }
            .sheet(item: $sharedReaderLink) { link in
                SharedReaderLinkView(link: link, library: library)
            }
            .modifier(SavedReportLinkPresentation(library: library, savedReportLink: $savedReportLink))
            .environmentObject(library)
            .environment(\.permitextClerk, clerk)
            .onAppear {
                guard runsNormalLifecycle else { return }
                library.startStoreKitTransactionObservation()
                Task {
                    await library.refreshStoreKitEntitlements()
                }
                guard library.isInitialContentLoaded else { return }
                switch library.selectedTab {
                case .browse:
                    library.syncSelectedCodeSection(from: .primary)
                case .browseSecondary:
                    break
                default:
                    break
                }
                Task {
                    await library.reconcileClerkSessionIfNeeded(clerk: clerk)
                    await library.performStartupAccountSyncIfNeeded()
                    if scenePhase == .active {
                        library.startForegroundAutomaticSync()
                    }
                }
            }
        }
    }

}

private struct SavedReportLinkPresentation: ViewModifier {
    @ObservedObject var library: CodeLibraryViewModel
    @Binding var savedReportLink: SavedProjectReportLink?
    @State private var savedReportLinkStatus: String?
    @State private var savedReportLinkRetry = UUID()
    @State private var savedReportAccountPresented = false
    @State private var linkedReportPDF: URL?

    func body(content: Content) -> some View {
        content
            .task(id: SavedReportLinkAttempt(link: savedReportLink, account: library.privateRequestIdentity, retry: savedReportLinkRetry)) {
                await openLinkedReport()
            }
            .onChange(of: savedReportLink) { _, link in
                if link != nil { linkedReportPDF = nil }
            }
            .onChange(of: library.privateRequestIdentity) { _, _ in linkedReportPDF = nil }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let status = savedReportLinkStatus {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(status).font(.footnote)
                        HStack {
                            Button(library.signedInAccount == nil ? "Sign in" : "Switch account") {
                                savedReportAccountPresented = true
                            }
                            if library.signedInAccount != nil {
                                Button("Retry") { savedReportLinkRetry = UUID() }
                            }
                            Spacer()
                            Button("Dismiss") {
                                savedReportLinkStatus = nil
                                savedReportLink = nil
                            }
                        }
                        .font(.footnote.weight(.semibold))
                    }
                    .padding(12)
                    .background(.regularMaterial)
                    .accessibilityIdentifier("saved-report-link-status")
                }
            }
            .permitextAccountSheet(isPresented: $savedReportAccountPresented) {
                PermitextAccountEntryView(initialSection: .account).environmentObject(library)
            }
            .sheet(isPresented: Binding(
                get: { linkedReportPDF != nil && !savedReportAccountPresented && !library.isClerkAuthenticationPresented },
                set: { if !$0 { linkedReportPDF = nil } }
            )) {
                if let linkedReportPDF {
                    ProjectReportPDFPreviewSheet(fileURL: linkedReportPDF) { self.linkedReportPDF = nil }
                }
            }
    }

    @MainActor
    private func openLinkedReport() async {
        guard let link = savedReportLink else { return }
        guard let account = library.signedInAccount else {
            savedReportLinkStatus = "Sign in to open this saved PDF."
            return
        }
        let attempt = savedReportLinkRetry
        let identity = library.privateRequestIdentity
        savedReportLinkStatus = nil
        do {
            let pdf = try await library.projectReportPDF(manifestID: link.manifestID, expectedProjectID: link.projectID)
            guard !Task.isCancelled, savedReportLink == link, attempt == savedReportLinkRetry,
                  identity == library.privateRequestIdentity else {
                try? FileManager.default.removeItem(at: pdf.deletingLastPathComponent())
                return
            }
            savedReportLink = nil
            savedReportAccountPresented = false
            linkedReportPDF = pdf
        } catch {
            guard !Task.isCancelled, savedReportLink == link, attempt == savedReportLinkRetry,
                  identity == library.privateRequestIdentity else { return }
            let name = account.email ?? account.displayName ?? "your current account"
            savedReportLinkStatus = "Could not open this saved PDF as \(name). Switch to the account with access or retry."
        }
    }
}

private struct SavedReportLinkAttempt: Equatable {
    let link: SavedProjectReportLink?
    let account: NativePrivateRequestIdentity?
    let retry: UUID
}

struct SavedProjectReportLink: Hashable {
    let projectID: String
    let manifestID: String

    init(projectID: String, manifestID: String) {
        self.projectID = projectID
        self.manifestID = manifestID
    }

    init?(url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == "per.codes" else { return nil }
        let segments = parts.percentEncodedPath.split(separator: "/")
        guard segments.count == 4, segments[0] == "open", segments[1] == "report",
              let projectID = segments[2].removingPercentEncoding, !projectID.isEmpty,
              let manifestID = segments[3].removingPercentEncoding, !manifestID.isEmpty else { return nil }
        self.init(projectID: projectID, manifestID: manifestID)
    }

    var url: URL? {
        let characters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard let project = projectID.addingPercentEncoding(withAllowedCharacters: characters),
              let manifest = manifestID.addingPercentEncoding(withAllowedCharacters: characters) else { return nil }
        return URL(string: "https://per.codes/open/report/\(project)/\(manifest)")
    }
}

#if DEBUG
// Only the isolated Phase3 launch route uses this gate and synthetic account.
private actor NativeDelayedEntitlementGate {
    static let shared = NativeDelayedEntitlementGate()
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func waitForResponse() async {
        if released { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        released = true
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume() }
    }
}

private struct NativeDelayedEntitlementBackend: UserContentSyncBackend {
    let name = "isolated-delayed-entitlement-fixture"
    private let fallback = NoOpUserContentSyncBackend()

    func preview(items: [SyncQueueItem]) throws -> UserContentSyncPreviewReport {
        try fallback.preview(items: items)
    }
    func push(batch: UserContentSyncBatch, account: SignedInAccount) async throws -> UserContentSyncPushReport {
        try await fallback.push(batch: batch, account: account)
    }
    func checkpoint(account: SignedInAccount, sinceEventID: Int64?, contentMapVersion: Int?, entitlementFingerprint: String?) async throws -> ServerUserContentCheckpointResult {
        try await fallback.checkpoint(account: account, sinceEventID: sinceEventID, contentMapVersion: contentMapVersion, entitlementFingerprint: entitlementFingerprint)
    }
    func pull(account: SignedInAccount, since: Date?, sinceEventID: Int64?, contentMapVersion: Int?, excludedMutationKinds: [String]) async throws -> ServerUserContentPullResult {
        await NativeDelayedEntitlementGate.shared.waitForResponse()
        return ServerUserContentPullResult(userID: account.appUserID, pulledAt: Date(),
            entitlement: AppEntitlement(plan: .pro, source: .webSubscription, grantedUserID: account.appUserID), mutations: [])
    }
    func previewMerge(incoming: ServerUserContentPullResult, localCandidates: [String: UserContentMergeCandidate]) throws -> UserContentMergePlan {
        try fallback.previewMerge(incoming: incoming, localCandidates: localCandidates)
    }
}

private struct NativeDelayedEntitlementHarness: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @State private var presentsPlan = false

    var body: some View {
        PermitextRootNavigation(offersFirstUseExperience: false)
            .safeAreaInset(edge: .top) {
                HStack {
                    Button("Fixture plan") { presentsPlan = true }
                        .accessibilityIdentifier("native-entitlement-fixture-plan")
                    Button("Confirm fixture Pro") {
                        Task { await NativeDelayedEntitlementGate.shared.release() }
                    }
                    .accessibilityIdentifier("native-entitlement-fixture-release")
                }.font(.caption).padding(8)
            }
            .permitextAccountSheet(isPresented: $presentsPlan) {
                PermitextAccountEntryView(initialSection: .plan).environmentObject(library)
            }
            .task { await library.retryInitialEntitlementCheck() }
    }
}

private struct Phase3EntitledResearchConfiguration {
    struct PreparedHarness {
        let configuration: Phase3EntitledResearchConfiguration
        let library: CodeLibraryViewModel
    }

    static let launchArgument = "--phase3-entitled-research-fixture"
    static let seededSelectionLaunchArgument = "--phase3-seeded-selection-fixture"
    private static let defaultsSuiteName = "com.randycodex.permitext.phase3-entitled-research"
    private static let temporaryDirectoryName = "permitext-phase3-entitled-research"

    let defaults: UserDefaults
    let cacheDirectoryURL: URL
    let seedsReaderSelection: Bool
    let notebookProjectID: String

    @MainActor
    static func prepareIfRequested() -> PreparedHarness? {
        guard ProcessInfo.processInfo.arguments.contains(launchArgument) else { return nil }
        guard let defaults = UserDefaults(suiteName: defaultsSuiteName) else {
            fatalError("Unable to create the isolated Phase 3 Research defaults suite.")
        }
        // A second process in the guest launch test reopens the same isolated
        // defaults and database, including the Reader continuity saved on first use.
        let resumingGuest = ProcessInfo.processInfo.arguments.contains("--native-access-guest")
            && ProcessInfo.processInfo.arguments.contains("--native-resume-guest-fixture")
        if !resumingGuest { defaults.removePersistentDomain(forName: defaultsSuiteName) }
        let freeAccess = ProcessInfo.processInfo.arguments.contains("--native-access-free")
            || ProcessInfo.processInfo.arguments.contains("--native-access-guest")
            || ProcessInfo.processInfo.arguments.contains("--native-entitlement-delayed-fixture")
        LocalEntitlementService.setDebugPlan(freeAccess ? .free : .pro, defaults: defaults)

        let fileManager = FileManager.default
        let testDirectory = fileManager.temporaryDirectory
            .appendingPathComponent(temporaryDirectoryName, isDirectory: true)
        do {
            if !resumingGuest && fileManager.fileExists(atPath: testDirectory.path) {
                try fileManager.removeItem(at: testDirectory)
            }
            try fileManager.createDirectory(
                at: testDirectory,
                withIntermediateDirectories: true
            )
            let repository = try UserDataStore(
                databaseURL: testDirectory.appendingPathComponent("user_data.sqlite")
            )
            let keepsUnsyncedWork = ProcessInfo.processInfo.arguments.contains("--native-unsynced-sign-out-fixture")
            if ProcessInfo.processInfo.arguments.contains("--native-launch-grid-fixture") {
                for (index, color) in ["#505a99", "#328477", "#c45525", "#953c88", "#748750", "#967464"].enumerated() {
                    _ = try repository.createFolder(
                        name: "Project \(index + 1)", address: "Queens, NY", description: "",
                        structuredFacts: [], colorHex: color, folderType: .project, codeVersion: "2022 CONSTRUCTION CODES"
                    )
                }
            }
            if keepsUnsyncedWork {
                _ = try repository.createFolder(
                    name: "Unsynced Project", address: "", description: "",
                    structuredFacts: [], colorHex: CodeFolder.defaultColorHex,
                    folderType: .project, codeVersion: "2022 CONSTRUCTION CODES"
                )
            }
            let localTransport = LocalPermitextBackendTransport(
                phase3ResearchFixtureEnabled: true,
                phase3ResearchFailureCode: ProcessInfo.processInfo.arguments.contains("--research-verification-failure-fixture")
                    ? "RESEARCH_VERIFICATION_FAILED" : nil,
                notebookListFailureOnce: ProcessInfo.processInfo.arguments.contains("--native-notebook-retry-fixture"),
                researchResponseDelay: ProcessInfo.processInfo.arguments.contains("--research-delayed-response-fixture"),
                notebookConflictFixture: ProcessInfo.processInfo.arguments.contains("--native-notebook-conflict-fixture")
                    || ProcessInfo.processInfo.arguments.contains("--assistant-note-picker-fixture"),
                notebookReferenceFixture: ProcessInfo.processInfo.arguments.contains("--native-notebook-reference-fixture")
                    || ProcessInfo.processInfo.arguments.contains("--native-project-notes-toolbar-fixture"),
                notebookSaveFailureOnce: ProcessInfo.processInfo.arguments.contains("--native-notebook-save-offline-fixture"),
                projectPartialLookupFixture: ProcessInfo.processInfo.arguments.contains("--native-project-partial-lookup-fixture")
            )
            let transport: any PermitextBackendTransport
            let usesHTTPFixture = ProcessInfo.processInfo.arguments.contains("--native-notebook-http-fixture")
            let fixtureToken: String?
            let fixtureUserID: String
            let notebookProjectID: String
            if usesHTTPFixture {
#if targetEnvironment(simulator)
                let environment = ProcessInfo.processInfo.environment
                guard let rawURL = environment["PERMITEXT_NOTEBOOK_HTTP_FIXTURE_URL"],
                      let url = URL(string: rawURL), url.scheme == "http", url.host == "127.0.0.1",
                      url.port != nil, url.user == nil, url.password == nil,
                      url.query == nil, url.fragment == nil, ["", "/"].contains(url.path),
                      let token = environment["PERMITEXT_NOTEBOOK_HTTP_FIXTURE_TOKEN"], !token.isEmpty else {
                    fatalError("Native HTTP fixture requires an explicit loopback URL and synthetic session.")
                }
                transport = PermitextBackendHTTPTransport(baseURL: url, name: "isolated-notebook-http-fixture", requestTimeout: 5)
                fixtureToken = token
                fixtureUserID = environment["PERMITEXT_NOTEBOOK_HTTP_FIXTURE_USER_ID"] ?? "apple:synthetic-native-notebook"
                notebookProjectID = environment["PERMITEXT_NOTEBOOK_HTTP_FIXTURE_PROJECT_ID"] ?? "native-notebook-fixture"
                guard fixtureUserID.hasPrefix("apple:synthetic-") else {
                    fatalError("Native HTTP fixture requires a synthetic account.")
                }
#else
                fatalError("Native HTTP recovery fixture is restricted to the Simulator.")
#endif
            } else {
                transport = localTransport
                fixtureToken = nil
                fixtureUserID = "guest:phase3-entitled-research"
                notebookProjectID = "native-notebook-fixture"
            }
            let fixtureSubject = String(fixtureUserID.split(separator: ":", maxSplits: 1).last ?? "")
            let account = SignedInAccount(
                appUserID: fixtureUserID,
                authProvider: usesHTTPFixture ? .apple : .guest,
                authProviderUserID: fixtureSubject,
                appleUserID: usesHTTPFixture ? fixtureSubject : "",
                displayName: "Phase 3 Fixture",
                signedInAt: Date(timeIntervalSince1970: 1_787_220_000),
                migrationState: .localDataAttached,
                backendSessionToken: fixtureToken
            )
            if ProcessInfo.processInfo.arguments.contains("--research-server-failure-fixture") {
                UserDefaults.standard.set(1, forKey: ResearchDisclosureGate.defaultsKey(accountID: account.appUserID))
            } else if ProcessInfo.processInfo.arguments.contains("--research-notice-fixture") {
                UserDefaults.standard.removeObject(forKey: ResearchDisclosureGate.defaultsKey(accountID: account.appUserID))
            }
            let library = CodeLibraryViewModel(
                locator: BundleDatabaseLocator(defaults: defaults),
                userContentRepository: repository,
                continuityStore: ContinuityStore(defaults: defaults),
                readerThemeStore: ReaderThemeStore(defaults: defaults),
                preferencesDefaults: defaults,
                entitlementService: LocalEntitlementService(defaults: defaults),
                lifetimeGrantLookupClient: LocalLifetimeGrantLookupClient(defaults: defaults),
                accountBackendClient: PermitextBackendClient(transport: transport),
                syncBackend: ProcessInfo.processInfo.arguments.contains("--native-entitlement-delayed-fixture")
                    ? NativeDelayedEntitlementBackend()
                    : NoOpUserContentSyncBackend(pushError: keepsUnsyncedWork ? URLError(.notConnectedToInternet) : nil),
                loadsPersistedAccount: false,
                initialSignedInAccount: ProcessInfo.processInfo.arguments.contains("--native-access-guest") ? nil : account,
                privateCacheDirectoryURL: testDirectory.appendingPathComponent("research-cache", isDirectory: true)
            )
            if ProcessInfo.processInfo.arguments.contains("--assistant-cold-offline-fixture") {
                let cache = ProjectHubOfflineCache(directoryURL: testDirectory.appendingPathComponent("research-cache"))
                let earlier = (0..<24).map { index in
                    ResearchMessage(id: "earlier-\(index)", role: "user",
                                    question: "Earlier question \(index)", createdAt: "2026-11-30T12:00:00Z")
                }
                let chat = ResearchConversation(id: "cached-chat", title: "Cached history", createdAt: "2026-12-01T12:00:00Z",
                    updatedAt: "2026-12-01T12:00:00Z", messages: earlier + [
                        ResearchMessage(id: "q", role: "user", question: "Saved offline question", createdAt: "2026-12-01T12:00:00Z"),
                        ResearchMessage(id: "a", role: "assistant", answer: ResearchAnswer(answerText: "Saved offline answer"),
                                        createdAt: "2026-12-01T12:00:00Z")
                    ])
                try cache.store([chat.summary], accountID: account.appUserID, projectID: "all-research", scope: "research-history")
                try ResearchConversationCacheLifecycle.store(chat, cache: cache, accountID: account.appUserID, conversationID: chat.id)
            }
            if ProcessInfo.processInfo.arguments.contains("--native-new-account-plan-fixture") {
                library.offerNewAccountPlanChoice(accountID: account.appUserID)
            }
            if ProcessInfo.processInfo.arguments.contains("--native-notebook-cold-offline-fixture") {
                let viewer = ProcessInfo.processInfo.arguments.contains("--native-notebook-cold-viewer")
                let cached = NotebookCardListResponse(schemaVersion: 1, projectID: "native-notebook-fixture", cards: [], access: NotebookAccess(role: viewer ? "viewer" : "owner", readOnly: viewer))
                try ProjectHubOfflineCache(directoryURL: testDirectory.appendingPathComponent("research-cache", isDirectory: true))
                    .store(cached, accountID: account.appUserID, projectID: "native-notebook-fixture", scope: "native-notebook-list")
            }
            if NativeNotebookRefreshFixtureDiagnostics.enabled {
                NativeNotebookRefreshFixtureDiagnostics.defaults.removePersistentDomain(forName: "com.randycodex.permitext.notebook-refresh-fixture")
                var reference = NotebookBlock.reference(kind: "notebookCard", id: "native-reference-target", label: "Linked sample note")
                reference.content?.insert(.text("Text before the reference. "), at: 0)
                reference.content?.append(.text(" Text after the reference."))
                let card = NotebookCard(id: "native-reference-card", version: 1, createdAt: "2026-09-15T12:00:00Z", updatedAt: "2026-09-15T12:00:00Z", projectIDs: ["native-notebook-fixture"], title: "Original reference note", document: NotebookDocument(document: [.paragraph("Original editing context stays here."), reference, .reference(kind: "notebookCard", id: "native-reference-missing", label: "Unavailable sample note")]))
                let cache = ProjectHubOfflineCache(directoryURL: testDirectory.appendingPathComponent("research-cache", isDirectory: true))
                try cache.store(card, accountID: account.appUserID, projectID: "native-notebook-fixture", scope: "native-notebook-card:native-reference-card")
                if ProcessInfo.processInfo.arguments.contains("--native-notebook-refresh-pending-draft") {
                    let content = NativeNotebookEditableContent(title: "Pending original mutation", document: card.document, evidenceLinks: [])
                    let attempt = NativeNotebookSaveAttempt(clientMutationID: "native-refresh-original-mutation", cardID: card.id, expectedVersion: 1, content: content)
                    let draft = NativeNotebookDraft(cardID: card.id, version: 1, title: content.title, document: content.document, evidenceLinks: [], clientMutationID: attempt.clientMutationID, pendingSave: attempt, baseContent: NativeNotebookEditableContent(title: card.title, document: card.document, evidenceLinks: []))
                    try cache.store(draft, accountID: account.appUserID, projectID: "native-notebook-fixture", scope: "native-notebook-draft:native-reference-card")
                } else if ProcessInfo.processInfo.arguments.contains("--native-notebook-refresh-unsaved-draft") {
                    let base = NativeNotebookEditableContent(title: card.title, document: card.document, evidenceLinks: [])
                    let draft = NativeNotebookDraft(cardID: card.id, version: card.version, title: "Local reference draft",
                        document: card.document, evidenceLinks: [], clientMutationID: "native-refresh-local-draft", baseContent: base)
                    try cache.store(draft, accountID: account.appUserID, projectID: "native-notebook-fixture", scope: "native-notebook-draft:native-reference-card")
                }
            }
            if ProcessInfo.processInfo.arguments.contains("--native-notebook-conflict-fixture") {
                let draft = NativeNotebookDraft(cardID: "native-conflict-card", version: 1, title: "Local unsynchronized analysis",
                    document: NotebookDocument(document: [.paragraph("My local draft is still preserved.")]), evidenceLinks: [],
                    clientMutationID: "native-conflict-draft-revision")
                try ProjectHubOfflineCache(directoryURL: testDirectory.appendingPathComponent("research-cache", isDirectory: true))
                    .store(draft, accountID: account.appUserID, projectID: "native-notebook-fixture", scope: "native-notebook-draft:native-conflict-card")
            }
            return PreparedHarness(
                configuration: Self(
                    defaults: defaults,
                    cacheDirectoryURL: testDirectory.appendingPathComponent(
                        "research-cache",
                        isDirectory: true
                    ),
                    seedsReaderSelection: ProcessInfo.processInfo.arguments.contains(
                        seededSelectionLaunchArgument
                    ),
                    notebookProjectID: notebookProjectID
                ),
                library: library
            )
        } catch {
            // Never fall through to ordinary app storage or networking if the
            // acceptance fixture cannot establish its isolated container.
            fatalError("Unable to prepare isolated Phase 3 Research storage: \(error.localizedDescription)")
        }
    }
}

// Only the existing isolated Phase3 DEBUG configuration can reach this harness.
// Saving captures callback values in memory; it never creates a real project.
private struct NativeProjectPartialLookupHarness: View {
    @State private var savedSummary: String?

    var body: some View {
        if let savedSummary {
            Text(savedSummary)
                .accessibilityIdentifier("native-partial-lookup-saved-summary")
                .padding()
        } else {
            FolderEditorSheet(existing: nil, defaultFolderType: .project, onSave: { name, address, description, facts, _, _ in
                savedSummary = "Saved synthetic project: \(name). Address: \(address). Description: \(description). Facts: \(facts.count). Stories: \(facts.first?.value ?? "missing")."
            }, onDelete: {})
        }
    }
}

private struct Phase3EntitledResearchHarness: View {
    let configuration: Phase3EntitledResearchConfiguration

    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorScheme) private var colorScheme
    @State private var chapter: CodeChapter?
    @State private var initialSection: CodeSectionSummary?
    @State private var failureMessage: String?
    @State private var isReady = false

    var body: some View {
        Group {
            if ProcessInfo.processInfo.arguments.contains("--native-project-navigation-fixture") {
                PermitextTabNavigation(researchCacheDirectoryURL: configuration.cacheDirectoryURL,
                                      filterDefaults: configuration.defaults)
            } else {
                PermitextMainTabs(
                    saved: BookmarksView(filterDefaults: configuration.defaults),
                    notes: EmptyView(),
                    primary: Group {
                        if ProcessInfo.processInfo.arguments.contains("--main-header-alignment-fixture") {
                            BrowseView(browserContext: .primary)
                        } else {
                            readerTab
                        }
                    }.environment(\.isBrowserTabActive, library.selectedTab == .browse),
                    secondary: Group {
                        if ProcessInfo.processInfo.arguments.contains("--main-header-alignment-fixture") {
                            BrowseView(browserContext: .secondary)
                        } else {
                            ContentUnavailableView("Second Reader", systemImage: "text.line.last.and.arrowtriangle.forward")
                        }
                    },
                    research: ResearchView(cacheDirectoryURL: configuration.cacheDirectoryURL)
                )
            }
        }
        .scrollIndicators(.hidden)
        .modifier(GlobalSearchPresentation())
        .background {
            if ProcessInfo.processInfo.arguments.contains("--native-reader-evidence-context-fixture") {
                NativeDefinitionVisibleGlyphProbe(phrase: "extinguishing device, equipment or system.", term: "equipment")
                    .frame(width: 1, height: 1)
            }
        }
        .overlay(alignment: .topTrailing) {
            if ProcessInfo.processInfo.arguments.contains("--research-server-failure-fixture") {
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    let diagnostics = UserDefaults(suiteName: "permitext.research.server-failure-fixture")
                    Color.clear.frame(width: 1, height: 1)
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("research-server-failure-diagnostics")
                        .accessibilityValue("requests:\(diagnostics?.integer(forKey: "requests") ?? 0):\(diagnostics?.string(forKey: "requestID") ?? "none")")
                        .allowsHitTesting(false)
                }
            }
            if isReady {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Phase 3 entitled Research fixture ready")
                    .accessibilityIdentifier("phase3-research-fixture-ready")
                    .allowsHitTesting(false)
            }
            if ProcessInfo.processInfo.arguments.contains("--native-reader-link-accessibility-fixture") {
                Color.clear.frame(width: 1, height: 1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("reader-differentiate-without-color")
                    .accessibilityValue("\(differentiateWithoutColor ? "on" : "off"):\(colorScheme == .dark ? "dark" : "light")")
                    .allowsHitTesting(false)
            }
        }
        .task { await prepareReaderAndProjects() }
    }

    @ViewBuilder
    private var readerTab: some View {
        if let chapter, let initialSection {
            NavigationStack {
                ChapterHTMLReaderView(
                    chapter: chapter,
                    initialSection: initialSection
                )

            }
        } else if let failureMessage {
            ContentUnavailableView(
                "Phase 3 fixture failed",
                systemImage: "exclamationmark.triangle.fill",
                description: Text(failureMessage)
            )
            .accessibilityIdentifier("phase3-research-fixture-failure")
        } else {
            ProgressView("Preparing entitled Research fixture…")
                .accessibilityIdentifier("phase3-research-fixture-loading")
        }
    }

    @MainActor
    private func prepareReaderAndProjects() async {
        isReady = false
        failureMessage = nil
        library.selectedTab = .browse

        guard await waitForInitialContent() else {
            failureMessage = "The bundled code library did not finish loading."
            return
        }
        guard let constructionVersion = library.availableVersions.first(where: {
            $0.authoredHTMLBundlePath?.hasSuffix("2022-construction-codes") == true
        }) else {
            failureMessage = "The 2022 Construction Codes bundle is unavailable."
            return
        }
        if library.selectedVersionFileName != constructionVersion.fileName {
            library.updateSelectedVersion(fileName: constructionVersion.fileName)
            guard await waitForInitialContent(selectedVersionFileName: constructionVersion.fileName) else {
                failureMessage = "The Construction Codes bundle did not finish loading."
                return
            }
        }
        guard let buildingCode = library.codeSections.first(where: {
            $0.name.caseInsensitiveCompare("BUILDING CODE") == .orderedSame
        }) else {
            failureMessage = "The Building Code is unavailable."
            return
        }
        library.updateSelectedCodeSection(id: buildingCode.id)
        guard let chapterOne = library.chapters(for: buildingCode.id).first(where: {
            $0.chapterNumber == "1"
        }),
        let section1011 = library.sections(for: chapterOne).first(where: {
            $0.sectionNumber == "101.1"
        }) else {
            failureMessage = "Building Code Section 101.1 is unavailable."
            return
        }

        let overviewFixture = ProcessInfo.processInfo.arguments.contains("--native-project-overview-fixture")
        let zoningSummaryFixture = ProcessInfo.processInfo.arguments.contains("--native-project-zoning-summary-fixture")
        let zoningSummaryFacts = zoningSummaryFixture ? [
            ("block", "Block", "958"),
            ("tax-lots", "Tax Lot(s)", "12, 14"),
            ("community-district", "Community District", "Brooklyn 6"),
            ("zoning-map", "Zoning Map", "16d"),
            ("mih-area-options", "MIH Area / Applicable Option(s)", "Option 1"),
            ("appendix-i-transit-zone", "Appendix I Transit Zone", "Outer Transit Zone"),
            ("environmental-designations", "Environmental E-Designations", "No mapped intersection found")
        ] : []
        let overviewFacts: [ProjectStructuredFact] = overviewFixture ? ([
            ("tax-lot-area", "Tax Lot Area", "5,000 sq ft"),
            ("occupancy", "Occupancy", "R-2 — 8 permanent dwelling units (assumed)"),
            ("construction-type", "Construction Type", "Type III-B (assumed) — masonry exterior walls and wood floor joists"),
            ("building-area", "Building Area", "9,600 gross sq ft above grade"),
            ("building-height", "Building Height", "46 ft to main roof"),
            ("zoning-districts", "Zoning District(s)", "R7-2, R7A"),
            ("zoning-lot-area", "Zoning Lot Area", "6000"),
            ("commercial-overlays", "Commercial Overlay(s)", " "),
            ("special-purpose-districts", "Special Purpose District(s)", "Not provided"),
            ("pending-zoning-map-amendments", "Pending Zoning Map Amendments", "No mapped intersection found"),
            ("work-type", "Work type", "Alteration"),
            ("location", "Location", "New York City"),
            ("edition", "Code edition", "2022")
        ] + zoningSummaryFacts).map { key, label, value in
            ProjectStructuredFact(id: key, key: key, label: label, value: value,
                                  status: key == "tax-lot-area" ? "stated" : "confirmed",
                                  source: key == "environmental-designations" ? "nyc-planning" : "Synthetic fixture",
                                  sourceText: "", updatedAt: nil)
        } : []
        guard let acceptanceProject = library.createFolder(
            name: "Acceptance Project",
            address: overviewFixture ? "100 Acceptance Court, Brooklyn, NY 11215" : "1 Centre Street",
            description: overviewFixture
                ? "Interior renovation to the residence, with updates to the entry and ground-floor layout."
                : "Phase 3 entitled Research acceptance",
            structuredFacts: overviewFacts,
            colorHex: CodeFolder.presetColorHexes[0],
            folderType: .project
        ),
        library.createFolder(
            name: "Correction Project",
            address: "2 Centre Street",
            description: "Alternate Project context",
            structuredFacts: zoningSummaryFixture ? overviewFacts.filter { $0.key == "tax-lot-area" } : [],
            colorHex: CodeFolder.presetColorHexes[1],
            folderType: .project
        ) != nil else {
            failureMessage = "The isolated Projects could not be created."
            return
        }
        if overviewFixture {
            _ = library.saveSection(sectionID: section1011.id, toFolderIDs: [acceptanceProject.id])
        }
        if ProcessInfo.processInfo.arguments.contains("--native-reader-bookmark-alignment-fixture") {
            library.selectReaderSaveDestination(.project(acceptanceProject.clientID))
            let numbers = Set(["101.1", "101.2", "101.3"])
            for section in library.sections(for: chapterOne) where numbers.contains(section.sectionNumber) {
                _ = library.saveSection(sectionID: section.id, toFolderIDs: [acceptanceProject.id])
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--native-reader-evidence-context-fixture") {
            library.selectReaderSaveDestination(.project(acceptanceProject.clientID))
            guard let energy = library.sections(for: chapterOne).first(where: { $0.sectionNumber == "101.4.6" }),
                  library.saveSection(sectionID: energy.id, toFolderIDs: [acceptanceProject.id]) else {
                failureMessage = "The Evidence positioning fixture could not save Building Code Section 101.4.6."
                return
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--native-reader-evidence-excerpt-fixture") {
            library.selectReaderSaveDestination(.project(acceptanceProject.clientID))
            let request = ResearchSelectionRequest(sectionID: String(section1011.id),
                selectedText: "All section numbers in this code shall be deemed to be preceded by the designation \"BC\".")
            guard library.saveReaderSelectionToEvidence([request]) else {
                failureMessage = "The Evidence excerpt fixture could not save the selected text."
                return
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--native-reader-evidence-compact-header-fixture") {
            guard let chapter = library.chapters(for: chapterOne.codeSectionID).first(where: { $0.chapterNumber == "7" }),
                  let definitions = library.sections(for: chapter).first(where: { $0.sectionNumber == "702.1" }),
                  library.saveSection(sectionID: definitions.id, toFolderIDs: [acceptanceProject.id]) else {
                failureMessage = "The Evidence header fixture could not save Building Code Section 702.1."
                return
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--native-project-evidence-toolbar-fixture") {
            guard let scope = library.sections(for: chapterOne).first(where: { $0.sectionNumber == "101.2" }),
                  library.saveSection(sectionID: scope.id, toFolderIDs: [acceptanceProject.id]) else {
                failureMessage = "The Evidence sorting fixture could not save Building Code Section 101.2."
                return
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--saved-project-pages-fixture") {
            for number in 3...12 {
                _ = library.createFolder(
                    name: "Project \(number)", address: "\(number) Centre Street",
                    description: "Saved paging acceptance", colorHex: CodeFolder.presetColorHexes[0],
                    folderType: .project
                )
            }
            _ = library.createFolder(
                name: "Code references", address: "", description: "Saved reference navigation",
                colorHex: CodeFolder.presetColorHexes[1], folderType: .reference
            )
        }
        if ProcessInfo.processInfo.arguments.contains("--compact-search-history-fixture") {
            for query in ["fire separation", "stairs", "concrete", "accessibility", "parking", "egress"] {
                library.recordRecentSearch(query)
            }
            library.pinSearch("egress")
            for number in ["101.1", "101.4.5", "1106.1", "1006.4"] {
                if let section = library.sectionSummary(sectionNumber: number, codeSectionID: buildingCode.id),
                   let chapter = library.chapters(for: buildingCode.id).first(where: { $0.chapterNumber == section.chapterNumber }) {
                    library.recordRecentlyViewed(RecentlyViewedEntry(
                        sectionID: section.id, sectionNumber: section.sectionNumber,
                        title: section.title, chapterTitle: chapter.title,
                        codeSectionID: buildingCode.id, codeSectionName: "Building Code", viewedAt: Date()))
                }
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--history-layout-fixture") {
            // Seed the same project-scoped history that the test opens.
            library.openProjectWorkspace(acceptanceProject.id)
            defer { library.closeProjectWorkspace() }
            for (index, section) in library.sections(for: chapterOne).prefix(24).enumerated() {
                library.recordRecentlyViewed(RecentlyViewedEntry(
                    sectionID: section.id, sectionNumber: section.sectionNumber,
                    title: section.title, chapterTitle: chapterOne.title,
                    codeSectionID: buildingCode.id, codeSectionName: "Building Code",
                    previewText: String(repeating: "Preview text for this recently opened code provision. ", count: index % 3 + 1),
                    viewedAt: Date()
                ))
            }
            if let projectID = library.backendProjectID(for: acceptanceProject.id) {
                for _ in 0..<18 {
                    _ = try? await library.createResearchConversation(selections: [], projectID: projectID)
                }
            }
        }
        library.noteProjectOpened(acceptanceProject.id)
        chapter = chapterOne
        initialSection = section1011
        isReady = true
        if configuration.seedsReaderSelection,
           let detail = library.loadSectionDetail(sectionID: section1011.id) {
            library.sendToResearch(
                ResearchSelectionRequest(
                    sectionID: String(section1011.id),
                    selectedText: detail.officialText
                )
            )
        }
    }

    @MainActor
    private func waitForInitialContent(
        selectedVersionFileName: String? = nil
    ) async -> Bool {
        for _ in 0..<300 {
            if library.isInitialContentLoaded,
               (selectedVersionFileName == nil ||
                library.selectedVersionFileName == selectedVersionFileName) {
                return true
            }
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return false }
        }
        return false
    }
}

// DEBUG fixture only: EBC authored subsections share a multi-page text view.
// Measure the real source glyphs instead of mistaking that containing view's
// accessibility visibility for visibility of the requested sentence.
private struct NativeDefinitionVisibleGlyphProbe: UIViewRepresentable {
    let phrase: String
    var term: String = "height"
    func makeUIView(context: Context) -> UIView {
        let probe = UIView()
        probe.isAccessibilityElement = true
        probe.accessibilityIdentifier = "definition-visible-glyph"
        probe.accessibilityValue = "waiting"
        Task { @MainActor [weak probe] in
            let pattern = phrase.split(whereSeparator: \.isWhitespace)
                .map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+")
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
            for sample in 0..<1200 {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let probe else { return }
                guard let window = probe.window else { continue }
                @MainActor func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
                probe.accessibilityValue = "waiting"
                for textView in descendants(window).compactMap({ $0 as? UITextView }) {
                    let text = (textView.text ?? "") as NSString
                    guard let match = regex.firstMatch(in: text as String, range: NSRange(location: 0, length: text.length)) else { continue }
                    let word = text.range(of: term, options: [.caseInsensitive, .backwards], range: match.range)
                    guard word.location != NSNotFound,
                          let start = textView.position(from: textView.beginningOfDocument, offset: word.location),
                          let end = textView.position(from: start, offset: word.length),
                          let range = textView.textRange(from: start, to: end) else { continue }
                    let rect = textView.convert(textView.firstRect(for: range), to: window)
                    guard rect.width > 0, rect.minY > window.safeAreaInsets.top + 70,
                          rect.maxY < window.bounds.height - window.safeAreaInsets.bottom - 110 else { continue }
                    let linked = textView.attributedText.attribute(.link, at: word.location, effectiveRange: nil) != nil
                    let font = textView.attributedText.attribute(.font, at: word.location, effectiveRange: nil) as? UIFont
                    probe.accessibilityLabel = "category=\(window.traitCollection.preferredContentSizeCategory.rawValue);font=\(font?.pointSize ?? 0)"
                    probe.accessibilityValue = "ready:\(rect.midX):\(rect.midY):\(linked):\(sample)"
                }
            }
            probe?.accessibilityValue = "expired"
        }
        return probe
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

private struct NativeDefinitionScopeAlignmentProbe: UIViewRepresentable {
    let phrase: String
    func makeUIView(context: Context) -> UIView {
        let probe = UIView()
        probe.isAccessibilityElement = true
        probe.accessibilityIdentifier = "definition-scope-alignment"
        probe.accessibilityValue = "waiting"
        Task { @MainActor [weak probe] in
            let pattern = phrase.split(whereSeparator: \.isWhitespace)
                .map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+")
            guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
            var stableSamples = 0
            for _ in 0..<150 {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let probe else { return }
                guard let window = probe.window else { continue }
                @MainActor func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
                guard let textView = descendants(window).compactMap({ $0 as? UITextView }).first(where: {
                    expression.firstMatch(in: $0.text ?? "", range: NSRange(location: 0, length: ($0.text as NSString?)?.length ?? 0)) != nil
                }), let text = textView.text,
                   let match = expression.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else { continue }
                let manager = textView.layoutManager
                manager.ensureLayout(for: textView.textContainer)
                let glyphs = manager.glyphRange(forCharacterRange: match.range, actualCharacterRange: nil)
                var rect = manager.boundingRect(forGlyphRange: glyphs, in: textView.textContainer)
                rect.origin.x += textView.textContainerInset.left
                rect.origin.y += textView.textContainerInset.top
                guard rect.minY.isFinite, rect.height > 0 else { continue }
                var ancestor = textView.superview
                var scrollView: UIScrollView?
                while let view = ancestor {
                    if let scroll = view as? UIScrollView, scroll.isScrollEnabled, scroll.bounds.height > 300 {
                        scrollView = scroll
                        break
                    }
                    ancestor = view.superview
                }
                guard let scroll = scrollView else { continue }
                let target = textView.convert(rect, to: scroll)
                let desired = min(max(-scroll.adjustedContentInset.top, target.minY - 140),
                                  max(-scroll.adjustedContentInset.top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom))
                if abs(scroll.contentOffset.y - desired) > 2 {
                    stableSamples = 0
                    scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: desired), animated: false)
                } else {
                    let visible = textView.convert(rect, to: window)
                    if visible.minY >= window.safeAreaInsets.top + 70 && visible.maxY <= window.bounds.height - window.safeAreaInsets.bottom - 100 {
                        stableSamples += 1
                        if stableSamples >= 3 {
                            probe.accessibilityValue = "ready"
                            return
                        }
                    }
                }
            }
            probe?.accessibilityValue = "target-not-visible"
        }
        return probe
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

private struct NativeReaderPhysicalStressConfiguration {
    enum Target: Equatable {
        case bookmarkStress
        case crossCodeLink
        case plumbingChapter
        case legacy2014BuildingChapter7
        case legacy2014SeismicDefinitionInsideScope
        case legacy2014SeismicDefinitionOutsideScope
        case legacy1968BuildingChapter1
        case housingMaintenanceScopedDefinition
        case title26BuyoutDefinition
        case title26AffordableHousingDefinition
        case historicalGradeScope
        case existingBuildingHeightScope
    }

    struct PreparedHarness {
        let configuration: NativeReaderPhysicalStressConfiguration
        let library: CodeLibraryViewModel
    }

    static let launchArgument = "--native-reader-physical-stress"
    static let crossCodeLinkLaunchArgument = "--native-reader-cross-code-link-test"
    static let plumbingChapterLaunchArgument = "--native-reader-universal-plumbing-test"
    static let legacy2014BuildingChapter7LaunchArgument = "--native-reader-2014-building-chapter-7"
    static let legacy1968BuildingChapter1LaunchArgument = "--native-reader-1968-building-chapter-1"
    static let gradeScopeLaunchArgument = "--native-reader-grade-scope"
    static let heightScopeLaunchArgument = "--native-reader-height-scope"
    static let affordableHousingDefinitionLaunchArgument = "--native-reader-title26-affordable-housing"
    static let buyoutDefinitionLaunchArgument = "--native-reader-title26-buyout"
    static let housingScopedDefinitionLaunchArgument = "--native-reader-housing-scoped-definition"
    static let seismicInsideScopeLaunchArgument = "--native-reader-seismic-inside-scope"
    static let seismicOutsideScopeLaunchArgument = "--native-reader-seismic-outside-scope"
    private static let defaultsSuiteName = "com.randycodex.permitext.native-reader-physical-stress"
    private static let temporaryDirectoryName = "permitext-native-reader-physical-stress"

    let defaults: UserDefaults
    let target: Target

    @MainActor
    static func prepareIfRequested() -> PreparedHarness? {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains(launchArgument)
                || arguments.contains(crossCodeLinkLaunchArgument)
                || arguments.contains(plumbingChapterLaunchArgument)
                || arguments.contains(legacy2014BuildingChapter7LaunchArgument)
                || arguments.contains(legacy1968BuildingChapter1LaunchArgument)
                || arguments.contains(affordableHousingDefinitionLaunchArgument)
                || arguments.contains(buyoutDefinitionLaunchArgument)
                || arguments.contains(housingScopedDefinitionLaunchArgument)
                || arguments.contains(seismicInsideScopeLaunchArgument)
                || arguments.contains(seismicOutsideScopeLaunchArgument)
                || arguments.contains(gradeScopeLaunchArgument)
                || arguments.contains(heightScopeLaunchArgument)
        else {
            return nil
        }

        let target: Target
        if arguments.contains(affordableHousingDefinitionLaunchArgument) {
            target = .title26AffordableHousingDefinition
        } else if arguments.contains(buyoutDefinitionLaunchArgument) {
            target = .title26BuyoutDefinition
        } else if arguments.contains(gradeScopeLaunchArgument) {
            target = .historicalGradeScope
        } else if arguments.contains(heightScopeLaunchArgument) {
            target = .existingBuildingHeightScope
        } else if arguments.contains(seismicInsideScopeLaunchArgument) {
            target = .legacy2014SeismicDefinitionInsideScope
        } else if arguments.contains(seismicOutsideScopeLaunchArgument) {
            target = .legacy2014SeismicDefinitionOutsideScope
        } else if arguments.contains(housingScopedDefinitionLaunchArgument) {
            target = .housingMaintenanceScopedDefinition
        } else if arguments.contains(legacy1968BuildingChapter1LaunchArgument) {
            target = .legacy1968BuildingChapter1
        } else if arguments.contains(legacy2014BuildingChapter7LaunchArgument) {
            target = .legacy2014BuildingChapter7
        } else if arguments.contains(plumbingChapterLaunchArgument) {
            target = .plumbingChapter
        } else if arguments.contains(crossCodeLinkLaunchArgument) {
            target = .crossCodeLink
        } else {
            target = .bookmarkStress
        }

        guard let defaults = UserDefaults(suiteName: defaultsSuiteName) else {
            fatalError("Unable to create the isolated physical-stress defaults suite.")
        }
        defaults.removePersistentDomain(forName: defaultsSuiteName)

        let fileManager = FileManager.default
        let testDirectory = fileManager.temporaryDirectory
            .appendingPathComponent(temporaryDirectoryName, isDirectory: true)
        do {
            if fileManager.fileExists(atPath: testDirectory.path) {
                try fileManager.removeItem(at: testDirectory)
            }
            try fileManager.createDirectory(
                at: testDirectory,
                withIntermediateDirectories: true
            )
            let repository = try UserDataStore(
                databaseURL: testDirectory.appendingPathComponent("user_data.sqlite")
            )
            let library = CodeLibraryViewModel(
                userContentRepository: repository,
                continuityStore: ContinuityStore(defaults: defaults),
                readerThemeStore: ReaderThemeStore(defaults: defaults),
                syncBackend: NoOpUserContentSyncBackend(),
                loadsPersistedAccount: false
            )
            return PreparedHarness(
                configuration: Self(defaults: defaults, target: target),
                library: library
            )
        } catch {
            // Failing closed is important here: falling back to the ordinary
            // repository would let a stress test mutate the user's real data.
            fatalError("Unable to prepare isolated physical-stress storage: \(error.localizedDescription)")
        }
    }

}

private struct NativeReaderPhysicalStressHarness: View {
    let configuration: NativeReaderPhysicalStressConfiguration

    @EnvironmentObject private var library: CodeLibraryViewModel
    @State private var chapter: CodeChapter?
    @State private var initialSection: CodeSectionSummary?
    @State private var failureMessage: String?

    var body: some View {
        TabView(selection: $library.selectedTab) {
            readerTab
                .environment(\.isBrowserTabActive, library.selectedTab == .browse)
                .tabItem {
                    Image(systemName: "text.line.first.and.arrowtriangle.forward")
                }
                .accessibilityLabel("First reader")
                .tag(AppTab.browse)

            BookmarksView(filterDefaults: configuration.defaults)
                .tabItem {
                    Image(systemName: library.selectedTab == .bookmarks ? "folder.fill" : "folder")
                }
                .accessibilityLabel("Saved")
                .tag(AppTab.bookmarks)
        }
        .scrollIndicators(.hidden)
        .task {
            await prepareReaderTarget()
        }
    }

    @ViewBuilder
    private var readerTab: some View {
        if let chapter, let initialSection {
            if ProcessInfo.processInfo.arguments.contains("--native-reader-browse-opening") {
                BrowseView(browserContext: .primary)
            } else {
                NavigationStack {
                    ChapterHTMLReaderView(
                        chapter: chapter,
                        initialSection: initialSection
                    )
                    .background {
                        if configuration.target == .title26AffordableHousingDefinition {
                            NativeDefinitionVisibleGlyphProbe(phrase: "report on each lottery for affordable housing units", term: "affordable housing units")
                                .frame(width: 1, height: 1)
                        }
                        if configuration.target == .title26BuyoutDefinition {
                            NativeDefinitionVisibleGlyphProbe(phrase: "Within 90 days after the execution of a buyout agreement", term: "buyout agreement")
                                .frame(width: 1, height: 1)
                        }
                        if configuration.target == .housingMaintenanceScopedDefinition && ProcessInfo.processInfo.arguments.contains("--native-reader-housing-family") {
                            NativeDefinitionVisibleGlyphProbe(phrase: "b.No rooming unit shall be occupied by a family", term: "family")
                                .frame(width: 1, height: 1)
                        }
                        if configuration.target == .housingMaintenanceScopedDefinition && ProcessInfo.processInfo.arguments.contains("--native-reader-housing-harassment") {
                            NativeDefinitionVisibleGlyphProbe(phrase: "from engaging in harassment", term: "harassment")
                                .frame(width: 1, height: 1)
                        }
                        if configuration.target == .housingMaintenanceScopedDefinition && ProcessInfo.processInfo.arguments.contains("--native-reader-large-text-check") {
                            NativeDefinitionVisibleGlyphProbe(phrase: "b.The owner of a class A multiple dwelling", term: "class A")
                                .frame(width: 1, height: 1)
                        }
                        if configuration.target == .existingBuildingHeightScope && ProcessInfo.processInfo.arguments.contains("--native-reader-visible-height-probe") {
                            NativeDefinitionVisibleGlyphProbe(phrase: "75 feet (22 860 mm) in height")
                                .frame(width: 1, height: 1)
                        }
                        if configuration.target == .existingBuildingHeightScope && !ProcessInfo.processInfo.arguments.contains("--native-reader-disable-scope-alignment") {
                            NativeDefinitionScopeAlignmentProbe(phrase: ProcessInfo.processInfo.arguments.contains("--native-reader-scope-positive")
                                ? "75 feet (22 860 mm) in height" : "height above the floor")
                                .frame(width: 1, height: 1)
                        }
                    }
                }
            }
        } else if let failureMessage {
            ContentUnavailableView(
                "Physical stress harness failed",
                systemImage: "exclamationmark.triangle.fill",
                description: Text(failureMessage)
            )
            .accessibilityIdentifier("physical-stress-failure")
            .accessibilityValue(failureMessage)
        } else {
            ProgressView("Preparing isolated native Reader…")
                .accessibilityIdentifier("physical-stress-loading")
        }
    }

    @MainActor
    private func prepareReaderTarget() async {
        failureMessage = nil
        chapter = nil
        initialSection = nil
        library.selectedTab = .browse

        guard await waitForInitialContent() else {
            failureMessage = "The bundled code library did not finish loading."
            return
        }

        let constructionCodeBundleSuffix = (configuration.target == .legacy2014BuildingChapter7 || configuration.target == .legacy2014SeismicDefinitionInsideScope || configuration.target == .legacy2014SeismicDefinitionOutsideScope)
            ? "2014-construction-codes"
            : (configuration.target == .title26AffordableHousingDefinition || configuration.target == .title26BuyoutDefinition || configuration.target == .legacy1968BuildingChapter1 || configuration.target == .housingMaintenanceScopedDefinition || configuration.target == .historicalGradeScope)
                ? "2026-enacted-administrative-code" : configuration.target == .existingBuildingHeightScope ? "2026-existing-building-code" : "2022-construction-codes"
        guard let constructionVersion = library.availableVersions.first(where: {
            $0.authoredHTMLBundlePath?.hasSuffix(constructionCodeBundleSuffix) == true
        }) else {
            failureMessage = "The \(constructionCodeBundleSuffix) bundle is unavailable."
            return
        }

        if library.selectedVersionFileName != constructionVersion.fileName {
            library.updateSelectedVersion(fileName: constructionVersion.fileName)
            guard await waitForInitialContent(
                selectedVersionFileName: constructionVersion.fileName
            ) else {
                failureMessage = "The \(constructionCodeBundleSuffix) bundle did not finish loading."
                return
            }
        }

        let codeSectionName: String
        let chapterNumber: String
        let initialSectionNumber: String?
        switch configuration.target {
        case .bookmarkStress:
            codeSectionName = "BUILDING CODE"
            chapterNumber = "1"
            initialSectionNumber = nil
        case .crossCodeLink:
            codeSectionName = "FUEL GAS CODE"
            chapterNumber = "1"
            initialSectionNumber = "102.2.1"
        case .plumbingChapter:
            codeSectionName = "PLUMBING CODE"
            let opensFootnote = ProcessInfo.processInfo.arguments.contains("--native-reader-plumbing-footnote")
            chapterNumber = opensFootnote ? "4" : "1"
            initialSectionNumber = opensFootnote ? "403.1" : nil
        case .legacy2014BuildingChapter7:
            codeSectionName = "BUILDING CODE"
            chapterNumber = "7"
            initialSectionNumber = nil
        case .legacy2014SeismicDefinitionInsideScope:
            codeSectionName = "BUILDING CODE"
            chapterNumber = "16"
            initialSectionNumber = "1613.5.3"
        case .legacy2014SeismicDefinitionOutsideScope:
            codeSectionName = "BUILDING CODE"
            chapterNumber = "30"
            initialSectionNumber = "3004.4"
        case .historicalGradeScope:
            codeSectionName = "1968 BUILDING CODE"
            chapterNumber = "10"
            initialSectionNumber = ProcessInfo.processInfo.arguments.contains("--native-reader-scope-positive") ? "27-623" : "27-599"
        case .existingBuildingHeightScope:
            codeSectionName = "EXISTING BUILDING CODE"
            let positive = ProcessInfo.processInfo.arguments.contains("--native-reader-scope-positive")
            chapterNumber = positive ? "D3" : "15"
            // The authored chapter summaries expose top-level section numbers;
            // subsection prose is contained in those actual source sections.
            initialSectionNumber = positive ? "D306" : "1506"
        case .title26AffordableHousingDefinition:
            codeSectionName = "ADMINISTRATIVE CODE TITLE 26"
            chapterNumber = "26"
            initialSectionNumber = "26-2602"
        case .title26BuyoutDefinition:
            codeSectionName = "ADMINISTRATIVE CODE TITLE 26"
            chapterNumber = "24"
            initialSectionNumber = "26-2403"
        case .housingMaintenanceScopedDefinition:
            codeSectionName = "HOUSING MAINTENANCE CODE"
            let harassment = ProcessInfo.processInfo.arguments.contains("--native-reader-housing-harassment")
            let family = ProcessInfo.processInfo.arguments.contains("--native-reader-housing-family")
            chapterNumber = family ? "3" : harassment ? "5" : "2"
            initialSectionNumber = family ? "27-2076" : harassment ? "27-2120" : ProcessInfo.processInfo.arguments.contains("--native-reader-housing-class-a") ? "27-2033.1" : ProcessInfo.processInfo.arguments.contains("--native-reader-housing-article14") ? "27-2056.3" : "27-2045"
        case .legacy1968BuildingChapter1:
            codeSectionName = "1968 BUILDING CODE"
            chapterNumber = ProcessInfo.processInfo.arguments.contains("--native-reader-definitions-chapter") ? "2" : "1"
            initialSectionNumber = nil
        }

        guard let codeSection = library.codeSections.first(where: {
            $0.name.caseInsensitiveCompare(codeSectionName) == .orderedSame
        }) else {
            failureMessage = "The \(codeSectionName.localizedCapitalized) section is unavailable."
            return
        }
        library.updateSelectedCodeSection(id: codeSection.id)

        guard let selectedChapter = library.chapters(for: codeSection.id).first(where: {
            $0.chapterNumber == chapterNumber && (configuration.target != .title26BuyoutDefinition || $0.id == 30_000_042) && (configuration.target != .title26AffordableHousingDefinition || $0.id == 30_000_044)
        }) else {
            failureMessage = "\(codeSectionName.localizedCapitalized) Chapter \(chapterNumber) is unavailable."
            return
        }
        let selectedInitialSection: CodeSectionSummary?
        if let initialSectionNumber {
            selectedInitialSection = library.sections(for: selectedChapter).first(where: {
                $0.sectionNumber == initialSectionNumber
            })
        } else {
            selectedInitialSection = await library.firstSectionAsync(for: selectedChapter)
        }
        guard let selectedInitialSection else {
            failureMessage = "\(codeSectionName.localizedCapitalized) Chapter \(chapterNumber) has no readable section matching \(initialSectionNumber ?? "first section")."
            return
        }

        chapter = selectedChapter
        initialSection = selectedInitialSection
    }

    @MainActor
    private func waitForInitialContent(
        selectedVersionFileName: String? = nil
    ) async -> Bool {
        for _ in 0..<300 {
            if library.isInitialContentLoaded,
               (selectedVersionFileName == nil ||
                library.selectedVersionFileName == selectedVersionFileName) {
                return true
            }
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return false }
        }
        return false
    }
}
#endif

struct PermitextClerkAuthenticationPresentation: ViewModifier {
    @ObservedObject var library: CodeLibraryViewModel
    let isOwner: () -> Bool
    @Environment(\.permitextClerk) private var clerk

    fileprivate static let authenticationTheme = ClerkTheme(
        colors: .init(
            primary: Color(uiColor: .label),
            background: Color(uiColor: .systemBackground),
            input: Color(uiColor: .secondarySystemBackground),
            foreground: Color(uiColor: .label),
            mutedForeground: Color(uiColor: .secondaryLabel),
            primaryForeground: Color(uiColor: .systemBackground),
            inputForeground: Color(uiColor: .label),
            ring: Color(uiColor: .label),
            secondaryButtonBackground: Color(uiColor: .secondarySystemBackground),
            border: Color(uiColor: .label)
        ),
        design: .init(borderRadius: 24)
    )

    func body(content: Content) -> some View {
        content.sheet(
            isPresented: Binding(
                get: { isOwner() && library.isClerkAuthenticationPresented },
                set: { if isOwner() { library.isClerkAuthenticationPresented = $0 } }
            ),
            onDismiss: {
                guard isOwner() else { return }
                Task {
                    await library.handleClerkAuthenticationFinished(clerk: clerk)
                }
            }
        ) {
            Group {
                if let clerk {
                    if library.isResumingClerkAuthenticationCallback {
                        AuthView()
                            .environment(clerk)
                    } else {
                        PermitextAuthenticationView(clerk: clerk, createsAccount: library.clerkCreatesAccount)
                            .environmentObject(library)
                    }
                } else {
                    NavigationStack {
                        ContentUnavailableView(
                            "Account access unavailable",
                            systemImage: "person.crop.circle.badge.exclamationmark",
                            description: Text("Try again later. You can still browse codes.")
                        )
                        .navigationTitle(library.clerkCreatesAccount ? "Create account" : "Sign in")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Close") { library.isClerkAuthenticationPresented = false }
                            }
                        }
                    }
                }
            }
            .environment(\.clerkTheme, Self.authenticationTheme)
        }
    }
}

/// The visible Reader owns its account sheets so a gated save never dismisses Search.
struct PermitextAccountFlowPresentation: ViewModifier {
    @ObservedObject var library: CodeLibraryViewModel
    let ownerID: UUID?
    @Environment(\.permitextClerk) private var clerk

    private var isOwner: Bool { library.accountPresentationOwnerID == ownerID }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(
                get: { isOwner && library.projectSaveRequest != nil },
                set: { if !$0 && isOwner { library.cancelProjectSelection() } }
            )) {
                ReaderProjectSelectionSheet().environmentObject(library)
            }
            .onChange(of: library.signedInAccount?.appUserID) { _, _ in library.cancelProjectSelection() }
            .alert(
                "Upgrade to Pro",
                isPresented: Binding(
                    get: { isOwner && library.entitlementPrompt != nil },
                    set: { if !$0 && isOwner { library.dismissEntitlementPrompt() } }
                ),
                presenting: library.entitlementPrompt
            ) { _ in
                if library.currentPlan != .pro && !library.isStoreKitBusy {
                    Button(library.upgradeCallToActionTitle) {
                        library.dismissEntitlementPrompt()
                        Task {
                            await library.requestProSubscriptionStore(clerk: clerk)
                        }
                    }
                }
                if library.signedInAccount == nil {
                    Button("Already have Pro? Sign in") {
                        library.dismissEntitlementPrompt()
                        library.requestClerkAuthentication()
                    }
                }
                Button("Not Now", role: .cancel) { library.cancelPendingProAction() }
            } message: { requirement in
                Text(requirement.message)
            }
            .modifier(PermitextClerkAuthenticationPresentation(library: library) {
                isOwner && library.clerkAuthenticationPresentationOwnerID == nil
            })
            .sheet(
                isPresented: Binding(
                    get: { isOwner && library.isProSubscriptionStorePresented },
                    set: { isPresented in
                        guard isOwner else { return }
                        if !isPresented {
                            library.dismissProSubscriptionStore()
                        }
                    }
                ),
                onDismiss: { library.resumeProjectAfterUpgrade() }
            ) {
                ProSubscriptionStoreView()
                    .environmentObject(library)
            }
    }
}

enum PermitextFirstUseGate {
    static let debugLaunchArgument = "--phase5-first-use-fixture"

    static func isDebugPresentationForced(
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> Bool {
#if DEBUG
        arguments.contains(debugLaunchArgument)
#else
        false
#endif
    }

    // Browsing is a choice for this launch only. Reader continuity is independent.
    static func canPresent(
        wasOffered: Bool,
        pendingDeepLinkedSectionID: Int64?,
        pendingInvitationToken: String?,
        pendingResearchSelectionCount: Int
    ) -> Bool {
        wasOffered && pendingDeepLinkedSectionID == nil &&
            pendingInvitationToken == nil && pendingResearchSelectionCount == 0
    }
}

private struct PermitextRootNavigation: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.permitextClerk) private var clerk
    let offersFirstUseExperience: Bool

    private var presentsWelcome: Bool {
        library.signedInAccount == nil &&
            !library.enteredAppThisLaunch &&
            PermitextFirstUseGate.canPresent(
                wasOffered: offersFirstUseExperience,
                pendingDeepLinkedSectionID: library.pendingDeepLinkedSectionID,
                pendingInvitationToken: library.pendingOrganizationInvitationToken,
                pendingResearchSelectionCount: library.pendingResearchSelections.count
            )
    }

    var body: some View {
        let signedOut = library.signedInAccount == nil && library.showsSignedOutWelcome
        Group {
            if signedOut {
                PermitextWelcomeView(
                    signedOut: true,
                    accountMessage: library.accountAuthenticationMessage,
                    isAccountBusy: library.isAccountBusy,
                    onBrowse: {
                        library.enteredAppThisLaunch = true
                        library.dismissSignedOutWelcome()
                        library.selectedTab = .browse
                    },
                    onAuthenticate: { createsAccount in
                        library.requestClerkAuthentication(createAccount: createsAccount)
                    }
                )
            } else if presentsWelcome || library.sessionExpired || library.showsPostDeletionWelcome {
                PermitextAuthenticationView(clerk: clerk, onBrowse: {
                    library.showsPostDeletionWelcome = false
                    library.sessionExpired = false
                    library.enteredAppThisLaunch = true
                    library.selectedTab = .browse
                })
                .onAppear { library.isFirstUseAuthenticationPresented = true }
                .onDisappear { library.isFirstUseAuthenticationPresented = false }
            } else if library.hasPendingPlanChoice {
                NewAccountPlanChoiceView()
            } else {
                PermitextTabNavigation()
            }
        }
        .onAppear { library.recordStartupRootAppeared() }
        .onChange(of: library.signedInAccount?.appUserID, initial: true) { _, userID in
            guard userID != nil else { return }
            library.dismissSignedOutWelcome()
            library.enteredAppThisLaunch = true
#if DEBUG
            UserDefaults.standard.removeObject(forKey: "permitext.debug.pendingFreshSignIn")
#endif
        }
    }
}

private struct OnboardingPolicyLinks: View {
    var body: some View {
        Text("[Terms of Use](https://per.codes/terms) and [Privacy Policy](https://per.codes/privacy)")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .tint(.primary)
            .multilineTextAlignment(.center)
            .modifier(AccountLinksInApp())
    }
}

private struct NewAccountPlanChoiceView: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.permitextClerk) private var clerk

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("per codes").font(.headline)
                    Spacer(minLength: 24)
                    Text("Choose your plan").font(.largeTitle.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Read and search for free. Pro adds Projects, Notes, Assistant, and more.")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 24)
                    if let message = library.storeKitOperationMessage, !library.isProSubscriptionStorePresented {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                    if library.defersEntitlementPresentation {
                        NativeEntitlementStatusView(showsProgress: false)
                    }
                    Button {
                        Task { await library.requestProSubscriptionStore(clerk: clerk, showsErrorAlert: false) }
                    } label: {
                        Text("Choose Pro")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(Color(uiColor: .systemBackground))
                            .background(Color.primary, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .disabled(library.isAccountBusy || library.isStoreKitBusy || library.defersEntitlementPresentation)
                    .accessibilityIdentifier("new-account-choose-pro")
                    Button { library.finishNewAccountPlanChoice() } label: {
                        Text("Continue Free")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .disabled(library.isStoreKitBusy)
                    .accessibilityIdentifier("new-account-continue-free")
                }
                .buttonStyle(.plain)
                .padding(24)
                .frame(maxWidth: 440, minHeight: geometry.size.height)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .onChange(of: library.currentPlan, initial: true) { _, plan in
            if plan == .pro { library.finishNewAccountPlanChoice() }
        }
    }
}

private struct PermitextTabNavigation: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var projectTileNamespace
    @State private var showsCodeLibrary = false
    @State private var projectHomePath = NavigationPath()
    @State private var presentsLibraryAccount = false
    var researchCacheDirectoryURL: URL? = nil
    var filterDefaults: UserDefaults = .standard

    private struct ProjectDestination: Identifiable {
        let id: Int64
    }

    private var projectDestination: Binding<ProjectDestination?> {
        Binding(
            get: {
                guard let id = library.openProjectID, library.folder(id: id) != nil else { return nil }
                return ProjectDestination(id: id)
            },
            set: { destination in
                if let destination { library.openProjectWorkspace(destination.id) }
                else { library.closeProjectWorkspace() }
            }
        )
    }

    var body: some View {
        Group {
            if library.signedInAccount == nil && !library.completingAccountDeletion {
                workspaceTabs(project: nil, isGuest: true)
                    .modifier(GlobalSearchPresentation())
            } else {
                projectsHome
            }
        }
        .scrollIndicators(.hidden)
        .onChange(of: library.privateSessionID) { _, _ in
            showsCodeLibrary = false
            projectHomePath = NavigationPath()
        }
        .onChange(of: library.openProjectID) { _, _ in projectHomePath = NavigationPath() }
        .onChange(of: library.selectedTab) { _, tab in
            let isGuest = library.signedInAccount == nil
            guard (tab == .research && (showsCodeLibrary || isGuest)) || (tab == .bookmarks && isGuest) else { return }
            library.selectedTab = library.selectedReaderContext == .secondary ? .browseSecondary : .browse
            presentsLibraryAccount = true
        }
        .permitextAccountSheet(isPresented: $presentsLibraryAccount) {
            if library.signedInAccount == nil {
                SettingsView()
                    .environmentObject(library)
            } else {
                PermitextAccountEntryView(initialSection: .plan)
                    .environmentObject(library)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .permitextSavedWorkDidChange)) { notification in
            guard (notification.object as? CodeLibraryViewModel) !== library else { return }
            library.reconcileExternalSavedWorkChange(scheduleAccountSync: true)
        }
    }

    private var projectsHome: some View {
        BookmarksView(
                filterDefaults: filterDefaults,
                onOpenProject: { library.openProjectWorkspace($0) },
                onOpenLibrary: {
                    library.closeProjectWorkspace()
                    library.selectedTab = .browse
                    showsCodeLibrary = true
                },
                projectTransitionNamespace: projectTileNamespace
            )
            .fullScreenCover(item: projectDestination) { destination in
                if let project = library.folder(id: destination.id) {
                    workspaceTabs(project: project)
                        .id("\(library.privateSessionID):\(project.clientID)")
                        .modifier(GlobalSearchPresentation())
                        .cardZoomDestination(id: project.id, in: projectTileNamespace, reduceMotion: reduceMotion)
                        .interactiveDismissDisabled()
                }
            }
            .fullScreenCover(isPresented: $showsCodeLibrary) {
                workspaceTabs(project: nil)
                    .modifier(GlobalSearchPresentation())
                    .interactiveDismissDisabled()
            }
    }

    private func workspaceTabs(project: CodeFolder?, isGuest: Bool = false) -> some View {
        let openAccount: (() -> Void)? = isGuest ? { presentsLibraryAccount = true } : nil
        return VStack(spacing: 0) {
            if project == nil && !isGuest {
                workspaceHeader(project: nil)
            }
            PermitextMainTabs(
                saved: Group {
                    if let project {
                        NavigationStack(path: $projectHomePath) {
                            ProjectView(folderID: project.id, dashboardHorizontalInset: CodeScreenMetrics.bottomControlHorizontalPadding,
                                        navigationPath: $projectHomePath)
                                .toolbar(.visible, for: .navigationBar)
                                .toolbar {
                                    ToolbarItem(placement: .topBarLeading) { closeProjectButton }
                                }
                        }
                        .safeAreaInset(edge: .bottom, spacing: 0) { SavedRemovalUndoBar() }
                    }
                },
                notes: Group {
                    if let project {
                        ReaderCardPresentation {
                            NavigationStack { ProjectNotesDestination(project: project) }
                        }
                    }
                },
                primary: BrowseView(browserContext: .primary, openAccount: openAccount)
                    .environment(\.isBrowserTabActive, library.selectedTab == .browse)
                    .safeAreaInset(edge: .bottom, spacing: 0) { SavedRemovalUndoBar() },
                secondary: IndependentReaderHost(browserContext: .secondary, openAccount: openAccount),
                research: ResearchView(projectFolderID: project?.id, cacheDirectoryURL: researchCacheDirectoryURL)
                    .safeAreaInset(edge: .bottom, spacing: 0) { SavedRemovalUndoBar() },
                projectScoped: project != nil,
                isCodeLibrary: project == nil,
                waitsForSecondaryReader: true,
                projectNavigation: project.map {
                    ProjectFolderNavigation(path: $projectHomePath,
                                            selectedIconColor: PlatformColor(hex: $0.colorHex),
                                            close: { library.closeProjectWorkspace() })
                }
            )
        }
    }

    private func workspaceHeader(project: CodeFolder?) -> some View {
        HStack(spacing: 12) {
            closeProjectButton
            Spacer(minLength: 0)
            Text(project?.name ?? "Code Library")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .accessibilityIdentifier("project-workspace-name")
        }
        .codeTabAlignedHorizontalPadding()
        .background(.regularMaterial)
    }

    private var closeProjectButton: some View {
        Button {
            showsCodeLibrary = false
            library.closeProjectWorkspace()
        } label: {
            Label("Projects", systemImage: "chevron.left")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("project-close")
    }
}

private struct SavedRemovalUndoBar: View {
    @EnvironmentObject private var library: CodeLibraryViewModel

    var body: some View {
        if !library.removedSavedPassages.isEmpty {
            HStack(spacing: 12) {
                Text(library.savedRemovalUndoFailed
                     ? "Could not restore all passages. Try Undo again."
                     : "Removed from Saved. Undo restores previous project links too.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Undo") { library.undoSavedPassageRemovals() }
                    .frame(minWidth: 44, minHeight: 44)
                Button { library.dismissSavedRemovalUndo() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Dismiss Undo")
            }
            .padding(.horizontal)
            .background(.regularMaterial)
        }
    }
}

private struct PermitextWelcomeView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let signedOut: Bool
    let accountMessage: String?
    let isAccountBusy: Bool
    let onBrowse: () -> Void
    let onAuthenticate: (Bool) -> Void

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Text("per codes")
                        .font(.headline)
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: 12) {
                        Text(signedOut ? "You’re signed out" : "Find the section you need.")
                            .font(.largeTitle.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        if !signedOut {
                            Text("Browse chapters, search, and follow references as you read.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    VStack(spacing: 8) {
                        if let accountMessage {
                            HStack(spacing: 8) {
                                if isAccountBusy { ProgressView() }
                                Text(accountMessage)
                            }
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Button {
                            if signedOut { onAuthenticate(false) }
                            else { onBrowse() }
                        } label: {
                            Text(signedOut ? "Sign in" : "Browse codes")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .foregroundStyle(Color(uiColor: .systemBackground))
                                .background(Color.primary, in: RoundedRectangle(cornerRadius: 16))
                        }
                        .accessibilityIdentifier(signedOut ? "signed-out-sign-in" : "first-use-browse")
                        let layout = dynamicTypeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(spacing: 4))
                            : AnyLayout(HStackLayout(spacing: 20))
                        layout { accountActions }
                    }
                    .buttonStyle(.plain)
                    .disabled(isAccountBusy)
                }
                .padding(24)
                .frame(maxWidth: 440, minHeight: geometry.size.height)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .accessibilityIdentifier(signedOut ? "signed-out-welcome" : "first-use-welcome")
    }

    @ViewBuilder private var accountActions: some View {
        Button {
            if signedOut { onBrowse() }
            else { onAuthenticate(false) }
        } label: {
            Text(signedOut ? "Browse codes" : "Sign in")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        Button { onAuthenticate(true) } label: {
            Text("Create account")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }
}

struct FirstUseResearchExample: Sendable {
    let section: CodeSectionSummary
    let officialText: String
    let codePrefix: String
    let codeVersion: String?

    static func bundledBuildingCodeTitle(
        in versions: [BundledCodeVersion]
    ) -> FirstUseResearchExample? {
        guard let constructionVersion = versions.first(where: {
            UserContentSyncCodeVersion.server($0.codeVersion) ==
                UserContentSyncCodeVersion.canonicalNYC2022
        }),
        let authoredCodeID = constructionVersion.authoredCodeID,
        let jurisdictionID = constructionVersion.jurisdictionID,
        let store = try? AuthoredCodeStore(
            jsonURL: constructionVersion.fileURL,
            codeID: authoredCodeID,
            jurisdictionID: jurisdictionID
        ),
        let buildingCode = store.codeSections().first(where: {
            $0.name.caseInsensitiveCompare("BUILDING CODE") == .orderedSame
        }),
        let section = try? store.sectionSummary(
            sectionNumber: "101.1",
            codeSectionID: buildingCode.id
        ),
        let detail = store.sectionDetail(sectionID: section.id)
        else { return nil }

        return FirstUseResearchExample(
            section: section,
            officialText: detail.officialText,
            codePrefix: "BC",
            codeVersion: constructionVersion.codeVersion
        )
    }

    var citationLabel: String {
        "\(codePrefix) § \(section.sectionNumber) · \(section.displayTitle)"
    }

    var answerExcerpt: String {
        let normalized = officialText
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.count > 220 else { return normalized }
        let end = normalized.index(normalized.startIndex, offsetBy: 220)
        return String(normalized[..<end]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}

/// Gives the second permanent Reader its own content loader, search work,
/// selected version, and navigation model. Saved work still uses the shared
/// on-device repository and is reconciled through `permitextSavedWorkDidChange`.
/// The model can warm while the first Reader is on screen.
private struct IndependentReaderHost: View {
    let browserContext: BrowserContextID
    let openAccount: (() -> Void)?

    @EnvironmentObject private var sharedLibrary: CodeLibraryViewModel
    @State private var readerLibrary: CodeLibraryViewModel?

    var body: some View {
        Group {
            if let readerLibrary {
                IndependentReaderContent(
                    browserContext: browserContext,
                    readerLibrary: readerLibrary,
                    sharedLibrary: sharedLibrary,
                    openAccount: openAccount
                )
            } else {
                Color.clear
                    .task {
                        let model = sharedLibrary.makeIndependentReader(context: browserContext)
                        #if DEBUG
                        if ProcessInfo.processInfo.arguments.contains("--native-secondary-reader-loading-fixture") {
                            model.debugBeforeContentPublication = { _ in try? await Task.sleep(for: .seconds(7)) }
                        }
                        #endif
                        model.prepareIndependentReader(from: sharedLibrary, context: browserContext)
                        readerLibrary = model
                    }
            }
        }
    }

}

private struct SecondaryReaderReadyKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

private struct IndependentReaderContent: View {
    let browserContext: BrowserContextID
    @ObservedObject var readerLibrary: CodeLibraryViewModel
    @ObservedObject var sharedLibrary: CodeLibraryViewModel
    let openAccount: (() -> Void)?
    var body: some View {
        Group {
            if readerLibrary.isInitialContentLoaded {
                BrowseView(browserContext: browserContext, openAccount: openAccount)
                    .environment(\.isBrowserTabActive, sharedLibrary.selectedTab == .browseSecondary)
            } else {
                Color.clear
            }
        }
        .preference(key: SecondaryReaderReadyKey.self, value: readerLibrary.isInitialContentLoaded)
        .safeAreaInset(edge: .bottom, spacing: 0) { SavedRemovalUndoBar() }
        .environmentObject(readerLibrary)
        .onReceive(NotificationCenter.default.publisher(for: .permitextSavedWorkDidChange)) { notification in
            guard (notification.object as? CodeLibraryViewModel) !== readerLibrary else { return }
            readerLibrary.reconcileExternalSavedWorkChange(scheduleAccountSync: false)
        }
        .onChange(of: sharedLibrary.currentPlan) { _, _ in
            readerLibrary.synchronizeIndependentReaderSession(from: sharedLibrary)
        }
        .onChange(of: sharedLibrary.currentCapabilityContract) { _, _ in
            readerLibrary.synchronizeIndependentReaderSession(from: sharedLibrary)
        }
        .onChange(of: sharedLibrary.readerTheme) { _, _ in
            readerLibrary.synchronizeIndependentReaderSession(from: sharedLibrary)
        }
        .onChange(of: sharedLibrary.signedInAccount?.appUserID) { _, _ in
            readerLibrary.synchronizeIndependentReaderSession(from: sharedLibrary)
        }
        .onChange(of: sharedLibrary.activeProjectID) { _, _ in
            readerLibrary.synchronizeIndependentReaderSession(from: sharedLibrary)
        }
        .onChange(of: sharedLibrary.activeCodeSourceRevision) { _, _ in
            readerLibrary.synchronizeIndependentReaderSession(from: sharedLibrary)
        }
        .onChange(of: readerLibrary.pendingResearchSelections) { _, selections in
            guard !selections.isEmpty else { return }
            for selection in selections {
                sharedLibrary.sendToResearch(selection)
            }
            readerLibrary.acknowledgePendingResearchSelections(selections)
        }
        .onChange(of: readerLibrary.selectedTab) { _, selectedTab in
            switch selectedTab {
            case .browse, .browseSecondary:
                break
            case .search, .bookmarks, .notes, .research:
                sharedLibrary.selectedTab = selectedTab
                readerLibrary.selectedTab = .browseSecondary
            }
        }
    }
}

private struct ProjectEntranceKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var stagingProjectEntrance: Bool {
        get { self[ProjectEntranceKey.self] }
        set { self[ProjectEntranceKey.self] = newValue }
    }
}

private struct LaunchBeta: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text("Beta")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(scheme == .dark
                ? Color(white: 0.67)
                : Color(white: 0.33))
            .fixedSize()
    }
}

/// Start with the same symbol and size as UILaunchScreen, then reveal the wordmark.
private struct LaunchWordmark: View {
    static let revealMilliseconds = 1500.0
    let time: Double
    @Environment(\.colorScheme) private var scheme

    private func ease(_ start: Double, _ end: Double) -> Double {
        let x = min(1, max(0, (time - start) / (end - start)))
        return x * x * (3 - 2 * x)
    }

    var body: some View {
        GeometryReader { proxy in
            let unit = min(0.15, proxy.size.width / 3000)
            let gap = 1 - ease(480, 1180)
            ZStack {
                Image("LaunchSection")
                    .fixedSize()
                    .scaleEffect(1 - 0.8 * ease(300, 840))
                    .opacity(1 - ease(480, 820))

                ZStack {
                    ForEach(0..<8, id: \.self) { index in
                        // Make space for the symbol between “Per” and “Codes”.
                        let delay = Double(min(abs(index - 2), abs(index - 3))) * 80
                        Image("LaunchGlyph\(index)")
                            .resizable()
                            .offset(x: (index < 3 ? -10 : 70) * gap)
                            .opacity(ease(430 + delay, 930 + delay))
                    }
                }
                .frame(width: 2172 * unit, height: 724 * unit)
                // The pointed lettering spans y ≈ 202...610 on the 724-unit canvas.
                .offset(y: -44 * unit)
                .foregroundStyle(scheme == .dark ? Color.white : Color.black)
                .scaleEffect(0.84 + 0.16 * ease(500, 1300))
                .overlay {
                    // Align Beta with the upper edge, just beyond the final s.
                    LaunchBeta()
                        .offset(x: 977 * unit + 21, y: -204 * unit + 5)
                        .opacity(ease(1200, Self.revealMilliseconds))
                }
            }
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Per Codes Beta")
    }
}

private struct LaunchRoot: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    let externalDestination: Bool
    @State private var started: Date?
    @State private var expanded = false
    @State private var exiting = false
    @State private var finished = false
    @State private var introComplete = false

    private func elapsedMilliseconds(at date: Date) -> Double {
        guard !expanded else { return LaunchWordmark.revealMilliseconds }
        guard let started else { return 0 }
        return max(0, date.timeIntervalSince(started) * 1000)
    }

    var body: some View {
        let ready = library.isInitialContentLoaded
        let skipIntro = reduceMotion || externalDestination || scenePhase == .background
        let canDismiss = ready && (introComplete || skipIntro)
        ZStack {
            if ready {
                PermitextRootNavigation(offersFirstUseExperience: !externalDestination)
                    .environment(\.stagingProjectEntrance, !exiting && !finished && !reduceMotion)
                    .opacity(exiting || finished ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: exiting)
                    .allowsHitTesting(exiting || finished)
                    .accessibilityHidden(!exiting && !finished)
            }
            if !finished || !ready {
                ZStack {
                    if finished || reduceMotion {
                        LaunchWordmark(time: LaunchWordmark.revealMilliseconds)
                    } else {
                        TimelineView(.animation(paused: expanded || started == nil)) { frame in
                            LaunchWordmark(time: elapsedMilliseconds(at: frame.date))
                        }
                            .scaleEffect(exiting ? 0.05 : 1)
                            .opacity(exiting ? 0 : 1)
                            .animation(.easeInOut(duration: 0.36), value: exiting)
                    }
                    if !ready && (introComplete || finished) {
                        ProgressView(value: library.initialLoadProgress)
                            .accessibilityLabel(Text(library.statusMessage ?? "Loading code library"))
                            .frame(width: 150).offset(y: 84)
                    }
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(exiting && ready)
            }
        }
        .background {
            if finished && ready {
                Color(uiColor: .systemBackground).ignoresSafeArea()
            } else {
                Color("LaunchBackground").ignoresSafeArea()
            }
        }
        // Keep the launch image still through activation. Once started, transient
        // inactive periods must not restart the reveal.
        .task(id: scenePhase == .active || started != nil) {
            guard scenePhase == .active, !finished, started == nil, !skipIntro else { return }
            // Let the full-screen layout settle before the existing 300 ms hold.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, !finished else { return }
            started = Date()
            try? await Task.sleep(for: .milliseconds(LaunchWordmark.revealMilliseconds))
            guard !Task.isCancelled, !finished else { return }
            expanded = true
            // Hold the complete wordmark even when the library is already ready.
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled && !finished { introComplete = true }
        }
        .task(id: canDismiss) {
            guard canDismiss, !finished else { return }
            if !skipIntro {
                exiting = true
                try? await Task.sleep(for: .milliseconds(390))
                guard !Task.isCancelled else { return }
            }
            finished = true
        }
        .onChange(of: finished && ready) { _, visible in
            if visible { library.recordStartupSplashDismissed() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { finished = true }
        }
    }
}

#if DEBUG
#Preview("App Shell") {
    TabView {
        BrowseView()
            .tabItem {
                Image(systemName: "text.line.first.and.arrowtriangle.forward")
            }
        BrowseView(browserContext: .secondary)
            .tabItem {
                Image(systemName: "text.line.last.and.arrowtriangle.forward")
            }
        SearchView()
            .tabItem {
                Image(systemName: "magnifyingglass")
            }
        BookmarksView()
            .tabItem {
                Image(systemName: "bookmark")
            }
        ResearchView()
            .tabItem {
                Image("Astroid")
            }
    }
    .environmentObject(CodeLibraryViewModel.preview())
}
#endif


/// Native bottom navigation presents one Reader destination. The original context
/// IDs and independent models remain intact so the experiment is reversible.
private struct PermitextMainTabs<Saved: View, Notes: View, Primary: View, Secondary: View, Research: View>: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.openPermitextSearch) private var openSearch
    @ScaledMetric(relativeTo: .caption) private var scaledReadingSwitcherHeight = CodeScreenMetrics.sectionSelectorHeight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tabMotion = WorkspaceTabMotion()
    @State private var hasOpenedSecondary = false
    @State private var isSecondaryReaderReady = false
    @State private var requestedReaderContext: BrowserContextID?
    @State private var summaries: [BrowserContextID: ReaderSessionSummary] = [:]
    @State private var chapterFindOwners: [BrowserContextID: UUID] = [:]
    @State private var rememberedSources = BrowserContextID.rememberedSources()
    let saved: Saved
    let notes: Notes
    let primary: Primary
    let secondary: Secondary
    let research: Research
    var projectScoped = false
    var isCodeLibrary = false
    var waitsForSecondaryReader = false
    var projectNavigation: ProjectFolderNavigation? = nil

    private var secondaryIsReady: Bool { !waitsForSecondaryReader || isSecondaryReaderReady }

    private var visibleReaderContext: BrowserContextID {
        secondaryIsReady ? library.selectedReaderContext : .primary
    }

    private var highlightedReaderContext: BrowserContextID {
        requestedReaderContext ?? library.selectedReaderContext
    }

    private var showsReadingSwitcher: Bool { chapterFindOwners[visibleReaderContext] == nil }
    private var readingSwitcherHeight: CGFloat {
        max(CodeScreenMetrics.sectionSelectorHeight, scaledReadingSwitcherHeight)
    }

    private var readyRequestedReaderContext: BrowserContextID? {
        if requestedReaderContext == .secondary && !secondaryIsReady { return nil }
        return requestedReaderContext
    }

    private var selection: Binding<String> {
        Binding(
            get: { library.selectedTab == .browseSecondary ? AppTab.browse.rawValue : library.selectedTab.rawValue },
            set: { value in
                library.endVisits()
                if value == AppTab.browse.rawValue {
                    library.selectedTab = library.selectedReaderContext == .secondary ? .browseSecondary : .browse
                } else if let tab = AppTab(rawValue: value) {
                    library.selectedTab = tab
                }
            }
        )
    }

    private var tabBackgroundVisibility: Visibility {
        if #available(iOS 26.0, *), UIDevice.current.userInterfaceIdiom == .phone { return .automatic }
        return .hidden
    }

    var body: some View {
        Group {
            if #available(iOS 18.0, *) {
                nativeTabs
            } else {
                TabView(selection: selection) {
                    if !isCodeLibrary {
                        projectContent.background(WorkspaceTabProbe(motion: tabMotion))
                            .tabItem { Label(projectScoped ? "Project" : "Saved", systemImage: "folder") }.tag(AppTab.bookmarks.rawValue)
                    }
                    if projectScoped {
                        notes.background(WorkspaceTabProbe(motion: tabMotion)).tabItem { Label("Notes", systemImage: "list.bullet.clipboard.fill") }
                            .tag(AppTab.notes.rawValue)
                    }
                    readerContent.background(WorkspaceTabProbe(motion: tabMotion)).tabItem { Label("Reader", systemImage: "book") }.tag(AppTab.browse.rawValue)
                    if !isCodeLibrary {
                        research.background(WorkspaceTabProbe(motion: tabMotion)).tabItem { Label("Assistant", systemImage: "sparkle") }.tag(AppTab.research.rawValue)
                    }
                    SearchView().background(WorkspaceTabProbe(motion: tabMotion)).tabItem { Image(systemName: "magnifyingglass").accessibilityLabel("Search").accessibilityIdentifier("main-tab-search") }.tag(AppTab.search.rawValue)
                }

            }
        }
        .tint(Color.primary)
        .toolbarBackground(tabBackgroundVisibility, for: .tabBar)
        .environment(\.floatingNavigationClearance, 0)
        .confirmationDialog("Ask Assistant", isPresented: Binding(
            get: { !library.researchDestinationChoice.isEmpty },
            set: { if !$0 { library.researchDestinationChoice = [] } }
        ), titleVisibility: .visible, presenting: library.researchDestinationChoice) { selections in
            Button("Current conversation") { library.attachSelections(selections) }
            Button("New conversation") {
                library.activeResearchConversationID = nil
                library.attachSelections(selections)
            }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear {
            activateSelectedReading()
        }
        .onChange(of: selection.wrappedValue) { old, new in
            guard !reduceMotion else { return }
            tabMotion.push(from: old, to: new, layout: readerLayoutDirection)
        }
        .onChange(of: library.selectedReaderContext) { _, _ in activateSelectedReading() }
        .onChange(of: library.selectedTab) { _, tab in
            if tab != .browse && tab != .browseSecondary { requestedReaderContext = nil }
        }
        .task(id: library.selectedTab == .browse) {
            guard waitsForSecondaryReader, library.selectedTab == .browse, !hasOpenedSecondary else { return }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--native-secondary-reader-loading-fixture") { return }
            #endif
            do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
            guard library.selectedTab == .browse, !hasOpenedSecondary else { return }
            hasOpenedSecondary = true
        }
        .task(id: readyRequestedReaderContext) {
            guard let context = readyRequestedReaderContext else { return }
            // Commit the touch feedback before updating both navigation stacks.
            do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
            guard readyRequestedReaderContext == context,
                  library.selectedTab == .browse || library.selectedTab == .browseSecondary else { return }
            library.endVisits()
            library.selectedTab = context == .primary ? .browse : .browseSecondary
            requestedReaderContext = nil
        }
    }

    private func activateSelectedReading() {
        if library.selectedReaderContext == .secondary { hasOpenedSecondary = true }
    }

    private var projectContent: some View {
        ReaderCardPresentation(projectNavigation: projectNavigation) { saved }
    }

    private var readerContent: some View {
        ReaderCardPresentation { readers }
    }

    @Environment(\.layoutDirection) private var readerLayoutDirection

    private var readers: some View {
        let showingSecond = hasOpenedSecondary && visibleReaderContext == .secondary
        let direction: CGFloat = readerLayoutDirection == .rightToLeft ? -1 : 1
        let motion: Animation? = reduceMotion ? nil : .easeInOut(duration: WorkspacePageOffset.duration)
        return ZStack(alignment: .bottom) {
            ZStack {
                primary
                    .environment(\.readerChapterFindOwner, chapterFindOwner(for: .primary))
                    .accessibilityElement(children: .contain)
                    .allowsHitTesting(!showingSecond)
                    .accessibilityHidden(showingSecond)
                if hasOpenedSecondary {
                    secondary
                        .environment(\.readerChapterFindOwner, chapterFindOwner(for: .secondary))
                        .accessibilityElement(children: .contain)
                        .allowsHitTesting(showingSecond)
                        .accessibilityHidden(!showingSecond)
                        .modifier(WorkspacePageOffset(animatableData: direction))
                        .transition(reduceMotion || !showingSecond ? .identity : .push(from: .trailing))
                }
            }
            // Both stacks stay mounted after insertion. Push them together so
            // neither reader loses its navigation path or scroll position.
            .animation(motion) { pages in
                pages.modifier(WorkspacePageOffset(animatableData: showingSecond ? -direction : 0))
            }
            .environment(\.readerControlsClearance, (showsReadingSwitcher ? readingSwitcherHeight : CodeScreenMetrics.bottomControlHeight) +
                CodeScreenMetrics.readerControlsTopPadding + CodeScreenMetrics.bottomControlTabBarGap)
            .onPreferenceChange(SecondaryReaderReadyKey.self) { ready in
                isSecondaryReaderReady = ready
            }
            .onPreferenceChange(ReaderSessionSummaryKey.self) { updated in
                summaries = updated
                for (context, summary) in updated {
                    guard let version = summary.versionFileName else { continue }
                    let source = RememberedReaderSource(source: summary.source,
                        versionFileName: version, codeSectionID: summary.codeSectionID)
                    guard rememberedSources[context] != source else { continue }
                    if BrowserContextID.persistSource(source, for: context) {
                        rememberedSources[context] = source
                    }
                }
            }
            if showsReadingSwitcher {
                readingSwitcher
            }
        }
    }

    private func chapterFindOwner(for context: BrowserContextID) -> Binding<UUID?> {
        Binding(get: { chapterFindOwners[context] }, set: { chapterFindOwners[context] = $0 })
    }

    private var readingSwitcher: some View {
        HStack(spacing: 0) {
            ForEach(BrowserContextID.allCases) { context in
                let selected = highlightedReaderContext == context
                let preparing = context == .secondary && !secondaryIsReady &&
                    (requestedReaderContext == .secondary || library.selectedReaderContext == .secondary)
                let hint = if preparing {
                    ""
                } else if context == visibleReaderContext, requestedReaderContext != nil {
                    "Cancel switching Readers"
                } else {
                    selected ? "Return to Chapters, then choose a code on the next tap" : "Switch to this Reader"
                }
                let summary = summaries[context]
                let remembered = rememberedSources[context].flatMap { source in
                    library.availableVersions.contains(where: { $0.fileName == source.versionFileName }) ? source : nil
                }
                let source = summary?.source ?? remembered?.source ?? (context == .primary ? "Reader 1" : "Reader 2")
                Button {
                    if requestedReaderContext != nil && context == visibleReaderContext {
                        requestedReaderContext = nil
                    } else if library.selectedReaderContext == context, !preparing {
                        NativeReaderHandoff.shared.reselect(context)
                    } else {
                        requestedReaderContext = context
                        if context == .secondary { hasOpenedSecondary = true }
                    }
                } label: {
                    let other: BrowserContextID = context == .primary ? .secondary : .primary
                    let duplicate = source == summaries[other]?.source
                    readingSwitcherLabel(duplicate ? "\(context == .primary ? "1" : "2") · \(source)" : source)
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity)
                        .frame(height: readingSwitcherHeight)
                        .overlay(alignment: .trailing) {
                            if preparing {
                                ProgressView()
                                    .controlSize(.mini)
                                    .padding(.trailing, 8)
                                    .accessibilityHidden(true)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(summaries[.primary]?.source == summaries[.secondary]?.source && summaries[context] != nil
                    ? "Reader \(context == .primary ? "1" : "2") · \(source)" : source))
                .accessibilityIdentifier("reader-session-\(context.rawValue)")
                .accessibilityValue(preparing ? "Preparing" : "")
                .accessibilityHint(hint)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .codeGlassSegmentedTrack(leadingSelected: highlightedReaderContext == .primary)
        .padding(.top, CodeScreenMetrics.readerControlsTopPadding)
        .codePlacementAboveTabBar()
    }

    private func readingSwitcherLabel(_ source: String) -> some View {
        let separator = source.range(of: " · ", options: .backwards)
        let name = separator.map { String(source[..<$0.lowerBound]) } ?? source
        let editionSuffix = separator.map { String(source[$0.lowerBound...]) }
        return ViewThatFits(in: .horizontal) {
            Text(source)
                .fixedSize(horizontal: true, vertical: false)
            HStack(spacing: 0) {
                Text(ReaderCodePickerIdentity.abbreviation(for: name))
                    .minimumScaleFactor(0.75)
                if let editionSuffix {
                    Text(editionSuffix)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .font(.caption.weight(.semibold))
        .lineLimit(1)
    }

    @available(iOS 18.0, *)
    private var nativeTabs: some View {
        TabView(selection: selection) {
            if !isCodeLibrary {
                Tab(value: AppTab.bookmarks.rawValue) {
                    if projectScoped {
                        projectContent.background(WorkspaceTabProbe(motion: tabMotion))
                    } else {
                        projectContent.codeFloatingTabNavigationViewport().background(WorkspaceTabProbe(motion: tabMotion))
                    }
                } label: {
                    Image(systemName: "folder")
                        .accessibilityLabel(projectScoped ? "Project" : "Saved")
                        .accessibilityIdentifier("main-tab-saved")
                }
            }
            if projectScoped {
                Tab(value: AppTab.notes.rawValue) {
                    notes.codeFloatingTabNavigationViewport().background(WorkspaceTabProbe(motion: tabMotion))
                } label: {
                    Image(systemName: "list.bullet.clipboard.fill")
                        .accessibilityLabel("Notes")
                        .accessibilityIdentifier("main-tab-notes")
                }
            }
            Tab(value: AppTab.browse.rawValue) {
                readerContent.codeFloatingTabNavigationViewport().background(WorkspaceTabProbe(motion: tabMotion))
            } label: {
                Image(systemName: "book")
                    .accessibilityLabel("Reader")
                    .accessibilityIdentifier("main-tab-reader")
            }
            if !isCodeLibrary {
                Tab(value: AppTab.research.rawValue) {
                    research.codeFloatingTabNavigationViewport().background(WorkspaceTabProbe(motion: tabMotion))
                } label: {
                    Image(systemName: "sparkle")
                        .accessibilityLabel("Assistant")
                        .accessibilityIdentifier("main-tab-research")
                }
            }
            Tab(value: AppTab.search.rawValue) {
                SearchView().codeFloatingTabNavigationViewport().background(WorkspaceTabProbe(motion: tabMotion))
            } label: {
                Image(systemName: "magnifyingglass").accessibilityLabel("Search").accessibilityIdentifier("main-tab-search")
            }
        }
    }
}

struct WorkspacePageOffset: GeometryEffect {
    static let duration = 0.30
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: size.width * animatableData, y: 0))
    }
}

// Native TabView owns the navigation stacks. Animate their shared container
// without replacing the tab controller delegate or moving the glass bar.
@MainActor
private final class WorkspaceTabMotion {
    weak var controller: UITabBarController?
    private weak var departingPage: UIView?

    func push(from old: String, to new: String, layout: LayoutDirection) {
        let order = [AppTab.bookmarks, .notes, .browse, .research, .search].map(\.rawValue)
        guard let start = order.firstIndex(of: old), let end = order.firstIndex(of: new),
              start != end, let controller, controller.viewIfLoaded?.window != nil,
              var container = controller.selectedViewController?.viewIfLoaded else { return }

        while let parent = container.superview, parent !== controller.view,
              !controller.tabBar.isDescendant(of: parent) {
            container = parent
        }
        // Keep the last rendered frame beside the live destination until the
        // push completes. TabView can detach the old child during selection.
        guard let host = container.superview, !controller.tabBar.isDescendant(of: container),
              let outgoing = container.snapshotView(afterScreenUpdates: false) else { return }
        departingPage?.removeFromSuperview()
        departingPage = outgoing
        outgoing.isUserInteractionEnabled = false
        outgoing.accessibilityElementsHidden = true
        outgoing.frame = container.frame
        host.insertSubview(outgoing, aboveSubview: container)
        let forward = (end > start) != (layout == .rightToLeft)
        let distance = container.bounds.width * (forward ? 1 : -1)
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.duration = WorkspacePageOffset.duration
        slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { outgoing.removeFromSuperview() }
        slide.fromValue = distance
        slide.toValue = 0
        container.layer.add(slide, forKey: "workspaceTabPush")
        slide.fromValue = 0
        slide.toValue = -distance
        slide.fillMode = .forwards
        slide.isRemovedOnCompletion = false
        outgoing.layer.add(slide, forKey: "workspaceTabExit")
        CATransaction.commit()
    }
}

private struct WorkspaceTabProbe: UIViewControllerRepresentable {
    let motion: WorkspaceTabMotion

    func makeUIViewController(context: Context) -> Probe {
        let probe = Probe()
        probe.motion = motion
        probe.view.isUserInteractionEnabled = false
        return probe
    }

    func updateUIViewController(_ probe: Probe, context: Context) {
        probe.motion = motion
        if let tabs = probe.tabBarController { motion.controller = tabs }
    }

    final class Probe: UIViewController {
        weak var motion: WorkspaceTabMotion?

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            if let tabBarController { motion?.controller = tabBarController }
        }
    }
}
