import SwiftUI
import UIKit

private struct ProjectCardDrag {
    let id: Int64
    let sessionID: UUID
    let projectIDs: [Int64]
    let frames: [Int64: CGRect]
    var targetID: Int64
    var translation: CGSize = .zero

    var frame: CGRect { frames[id] ?? .zero }
}

private struct ReferenceCardEditMenu: ViewModifier {
    let isReference: Bool
    let edit: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if isReference {
            content.contextMenu {
                Button(action: edit) { Label("Edit reference", systemImage: "pencil") }
            }
        } else {
            content
        }
    }
}

struct NativeEntitlementStatusView: View {
    @EnvironmentObject private var library: CodeLibraryViewModel
    var showsProgress = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if library.initialEntitlementPresentation == .checking {
                if showsProgress {
                    ProgressView("Checking your plan…")
                } else {
                    Text("Checking your plan…").font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("Your plan could not be checked").font(.headline)
                Text("Connect and try again. Your saved work is preserved.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Try again") { Task { await library.retryInitialEntitlementCheck() } }
                    .disabled(library.isAccountBusy)
                    .accessibilityIdentifier("native-entitlement-retry")
            }
        }
        .accessibilityIdentifier("native-entitlement-status")
    }
}

struct BookmarksView: View {
    @Environment(\.stagingProjectEntrance) private var stagingEntrance
    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var folderTileNamespace
    @State private var savedFilterCodeSectionIDs: Set<String>
    @State private var savedFilterFolderIDs: Set<Int64>
    @State private var folderEditorTarget: FolderEditorTarget?
    @State private var savedSortMode: BookmarkSortMode = .codeOrder
    @ScaledMetric(relativeTo: .headline) private var preferredProjectTileHeight: CGFloat = 140
    @State private var cachedFilteredBookmarks: [BookmarkedSection] = []
    @State private var cachedBookmarkCodeGroups: [BookmarkCodeGroup] = []
    @State private var cachedBookmarksByFolderID: [Int64: [BookmarkedSection]] = [:]
    @State private var pendingExport: BookmarkExportRequest?
    @State private var showingSettings = false
    @State private var showPlanRecovery = false
    @State private var showChanges = false
    @State private var showingNews = false
    @State private var openingPlan = false
    @State private var showingAccessSettings = false
    @State private var projectCardDrag: ProjectCardDrag?
    @State private var projectCardFrames: [Int64: CGRect] = [:]
    @State private var projectCardTapBlockedUntil: ContinuousClock.Instant?
    @State private var selectedProjectCardID: Int64?
    @GestureState private var isDraggingProjectCard = false
    @State private var syncFailure: UUID?
    @State private var projectScrollY: CGFloat = 0
    @GestureState(resetTransaction: Transaction(animation: .spring(duration: 0.34, bounce: 0.1)))
    private var pullDistance: CGFloat = 0
    #if DEBUG
    @State private var observedPullMotion = false
    #endif
    @State private var showingPullSpinner = false
    private static let projectGridSpace = "project-card-grid"

    private static let filterCodeSectionIDsDefaultsKey = "BookmarksView.sourceFilters.v2"
    private static let filterFolderIDsDefaultsKey = "BookmarksView.filterFolderIDs"
    private let filterDefaults: UserDefaults
    private let tabBarClearance: CGFloat = CodeScreenMetrics.tabBarClearance
    private let contentHorizontalInset: CGFloat = CodeScreenMetrics.screenHorizontalPadding
    private let onOpenProject: ((Int64) -> Void)?
    private let onOpenLibrary: (() -> Void)?
    private let projectTransitionNamespace: Namespace.ID?
    private let embedsNavigationStack: Bool
    private var screenTitle: String { onOpenProject == nil ? "Saved" : "Projects" }

    init(filterDefaults: UserDefaults = .standard, onOpenProject: ((Int64) -> Void)? = nil,
         onOpenLibrary: (() -> Void)? = nil, projectTransitionNamespace: Namespace.ID? = nil,
         embedsNavigationStack: Bool = true) {
        self.filterDefaults = filterDefaults
        self.onOpenProject = onOpenProject
        self.onOpenLibrary = onOpenLibrary
        self.projectTransitionNamespace = projectTransitionNamespace
        self.embedsNavigationStack = embedsNavigationStack
        _savedFilterCodeSectionIDs = State(initialValue: Set(filterDefaults.stringArray(forKey: Self.filterCodeSectionIDsDefaultsKey) ?? []))
        _savedFilterFolderIDs = State(
            initialValue: FilterIDsStorage.load(
                key: Self.filterFolderIDsDefaultsKey,
                defaults: filterDefaults
            )
        )
    }

    /// Sheet routing for the folder editor — `.new` for create, `.edit` to
    /// modify an existing project. The case carries the model so the sheet
    /// closure can disambiguate without a separate boolean.
    enum FolderEditorTarget: Identifiable {
        case new
        case edit(CodeFolder)

        var id: String {
            switch self {
            case .new: return "new"
            case .edit(let folder): return "edit-\(folder.id)"
            }
        }

        var folder: CodeFolder? {
            if case .edit(let f) = self { return f }
            return nil
        }
    }

    private var accentColor: Color {
        Color(uiColor: library.accentColor())
    }

    private var exportButton: some View {
        Menu {
            exportMenuContent
        } label: {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: CodeScreenMetrics.toolbarIconPointSize, weight: .semibold))
                .foregroundStyle(Color.appChrome)
                .frame(width: CodeScreenMetrics.toolbarButtonSize, height: CodeScreenMetrics.toolbarButtonSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(library.bookmarks.isEmpty)
        .opacity(library.bookmarks.isEmpty ? 0 : 1)
        .accessibilityHidden(library.bookmarks.isEmpty)
        .accessibilityLabel("Export saved sections as PDF")
    }

    private var sortButton: some View {
        Menu {
            ForEach(BookmarkSortMode.allCases) { mode in
                Button {
                    savedSortMode = mode
                } label: {
                    Label(mode.label, systemImage: mode.systemImage)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: CodeScreenMetrics.toolbarIconPointSize, weight: .semibold))
                .foregroundStyle(Color.appChrome)
                .frame(width: CodeScreenMetrics.toolbarButtonSize, height: CodeScreenMetrics.toolbarButtonSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sort saved sections")
    }

    private var accountButton: some View {
        Button {
            openingPlan = false
            showingSettings = true
        } label: {
            ToolbarActionIcon(systemImage: library.signedInAccount == nil ? "person.crop.circle" : "person.crop.circle.fill")
                .foregroundStyle(Color.appChrome)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open Account")
    }

    private var showsSavedInlineFilters: Bool {
        !availableFilterSections.isEmpty
    }

    private var hasSavedHeaderContentBelowTitle: Bool {
        showsSavedInlineFilters
    }

    private var showsProjectsSection: Bool {
        library.hasProjectAccess
    }

    var body: some View {
        if library.defersEntitlementPresentation {
            NativeEntitlementStatusView()
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topLeading) {
                    CodeScreenTitleRow(title: "Saved", minimumHeight: CodeScreenMetrics.mainHeaderHeight)
                        .padding(.horizontal, CodeScreenMetrics.screenHorizontalPadding)
                        .padding(.top, CodeScreenMetrics.mainHeaderTopPadding)
                }
                .background {
                    if onOpenProject != nil {
                        CodeAppBackdrop(accent: accentColor).ignoresSafeArea()
                    }
                }
        } else if !library.hasCapability(.savedWork), onOpenLibrary == nil {
            VStack(spacing: 14) {
                Image(systemName: "lock")
                    .font(.largeTitle)
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                Text("Saved work requires Pro").font(.title3.weight(.semibold))
                Text("Save sections and organize Projects with Pro. Any existing saved work is preserved.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button { showingAccessSettings = true } label: {
                    Text(library.signedInAccount == nil ? "Open Account" : "View Plans")
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, 20)
                        .frame(minHeight: 44)
                        .foregroundStyle(Color(uiColor: .systemBackground))
                        .background(Color.primary, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                CodeScreenTitleRow(title: "Saved", minimumHeight: CodeScreenMetrics.mainHeaderHeight)
                    .padding(.horizontal, CodeScreenMetrics.screenHorizontalPadding)
                    .padding(.top, CodeScreenMetrics.mainHeaderTopPadding)
            }
            .permitextAccountSheet(isPresented: $showingAccessSettings) {
                PermitextAccountEntryView(initialSection: library.signedInAccount == nil ? .account : .plan)
                    .environmentObject(library)
            }
        } else {
            Group {
                if embedsNavigationStack { NavigationStack { savedContent } }
                else { savedContent }
            }
            .modifier(BookmarkExportModifier(library: library, progressSheet: { exportProgressSheet }))
        }
    }

    private static let refreshThreshold: CGFloat = 86

    private var pullAnimation: Animation? {
        reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.1)
    }

    private var pullHeight: CGFloat {
        if showingPullSpinner { return 54 }
        // Rubber-band resistance increases as the user pulls farther.
        return 140 * pullDistance / (140 + pullDistance)
    }

    @MainActor
    private func refreshProjects() async {
        let started = ContinuousClock.now
        defer { withAnimation(pullAnimation) { showingPullSpinner = false } }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--simulate-project-refresh-failure") {
            syncFailure = UUID()
            return
        }
        #endif
        guard library.isNetworkAvailable else {
            syncFailure = UUID()
            return
        }
        syncFailure = nil
        await library.pullRemoteUserContentIfPossible(fullSnapshot: true)
        // Keep the spinner visible through the settling animation on fast connections.
        try? await Task.sleep(until: started + .milliseconds(350), clock: .continuous)
    }

    private func verticalPull(_ value: DragGesture.Value) -> CGFloat {
        guard projectScrollY >= -1, !isDraggingProjectCard, projectCardDrag == nil,
              !showingPullSpinner, library.signedInAccount != nil,
              projectCardTapBlockedUntil.map({ ContinuousClock.now >= $0 }) ?? true,
              value.translation.height > abs(value.translation.width) * 1.5 else { return 0 }
        return value.translation.height
    }

    private var projectPull: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($pullDistance) { value, distance, _ in
                distance = verticalPull(value)
            }
            .onEnded { value in
                guard verticalPull(value) >= Self.refreshThreshold else { return }
                projectCardTapBlockedUntil = .now + .milliseconds(300)
                withAnimation(pullAnimation) { showingPullSpinner = true }
                Task { await refreshProjects() }
            }
    }

    private var projectRefreshIndicator: some View {
        let progress = min(1, pullDistance / Self.refreshThreshold)
        return ZStack {
            if showingPullSpinner {
                ProgressView()
            } else {
                Circle().trim(from: 0, to: progress * 0.95)
                    .stroke(.secondary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: 18, height: 18)
                    .rotationEffect(.degrees(-90))
                    .opacity(progress)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: max(pullHeight, projectScrollY))
        .allowsHitTesting(false)
    }

    private var savedScrollView: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 16) {
                    if onOpenProject != nil {
                        workspaceNotices
                    }
                    savedScreenContent
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.horizontal, contentHorizontalInset)
                .padding(.top, CodeScreenMetrics.contentSpacingBelowTitle)
                .padding(.bottom, tabBarClearance)
                #if DEBUG
                .onGeometryChange(for: Bool.self) { proxy in
                    proxy.frame(in: .scrollView).minY > 30
                } action: { moved in
                    if moved && pullDistance > 0 && !showingPullSpinner { observedPullMotion = true }
                }
                #endif
                // Only supply travel the scroll view hasn't already provided.
                .offset(y: max(0, pullHeight - max(0, projectScrollY)))
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .scrollView).minY
            } action: { y in
                if onOpenProject != nil { projectScrollY = max(-2, y) }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .vertical)
        .simultaneousGesture(onOpenProject == nil ? nil : projectPull)
        .overlay(alignment: .top) {
            if onOpenProject != nil { projectRefreshIndicator }
        }
        .accessibilityIdentifier("projects-root")
        .onChange(of: library.userContentSyncCheckpoint) { _, checkpoint in
            guard onOpenProject != nil, let checkpoint else { return }
            if let error = checkpoint.lastErrorMessage {
                if error.lowercased() != "cancelled" { syncFailure = UUID() }
            } else {
                syncFailure = nil
            }
        }
        .overlay(alignment: .bottom) {
            if let failure = syncFailure {
                Text("Couldn’t sync. Pull down to retry.")
                    .font(.footnote)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, tabBarClearance)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("projects-sync-failure")
                    #if DEBUG
                    .accessibilityValue(observedPullMotion ? "Grid moved" : "Grid stationary")
                    #endif
                    .task(id: failure) {
                        do { try await Task.sleep(for: .seconds(4)) } catch { return }
                        if syncFailure == failure {
                            syncFailure = nil
                            #if DEBUG
                            observedPullMotion = false
                            #endif
                        }
                    }
            }
        }
    }

    private var savedContent: some View {
        savedScrollView
        .codePinnedTopBar {
            pinnedSavedHeader
                .padding(.horizontal, contentHorizontalInset)
                .padding(.top, CodeScreenMetrics.fullScreenToolbarTopPadding)
        }
        .onChange(of: library.presentNewProject, initial: true) { _, requested in
            guard requested, onOpenProject != nil, library.hasProjectAccess else { return }
            library.presentNewProject = false
            openNewProject()
        }
        .onChange(of: library.currentPlan, initial: true) { _, _ in
            if onOpenProject != nil { showPlanRecovery = library.shouldOfferPlanRecovery() }
        }
        .onChange(of: library.initialEntitlementPresentation) { _, state in
            if onOpenProject != nil, state == .resolved {
                showPlanRecovery = library.shouldOfferPlanRecovery()
            }
        }
        .onAppear {
            guard onOpenProject != nil else { return }
            showChanges = library.hasUnreadAppChanges(version: AppChanges.version)
        }
        .sheet(isPresented: $showingNews) { AppChanges() }
        .background(CodeAppBackdrop(accent: accentColor).ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $selectedProjectCardID) { folderID in
            ProjectView(folderID: folderID)
                .id(library.privateSessionID)
                .cardZoomDestination(id: folderID, in: folderTileNamespace,
                                     reduceMotion: reduceMotion, cornerFill: .duringZoom)
        }
        .onAppear {
            // Reader bookmark actions publish the updated bookmark list
            // synchronously. Rebuild from that state instead of reading
            // and grouping the entire Saved library again when switching
            // tabs.
            rebuildBookmarkCaches()
        }
        .onDisappear { projectCardDrag = nil; syncFailure = nil }
        .onChange(of: library.privateSessionID) { _, _ in
            showPlanRecovery = false
            syncFailure = nil
            projectCardDrag = nil
            projectCardTapBlockedUntil = nil
            selectedProjectCardID = nil
        }
        .onChange(of: savedFilterCodeSectionIDs) { _, newValue in
            filterDefaults.set(newValue.sorted(), forKey: Self.filterCodeSectionIDsDefaultsKey)
            rebuildBookmarkCaches()
        }
        .onChange(of: savedFilterFolderIDs) { _, newValue in
            FilterIDsStorage.persist(
                newValue,
                key: Self.filterFolderIDsDefaultsKey,
                defaults: filterDefaults
            )
            rebuildBookmarkCaches()
        }
        .onChange(of: savedSortMode) { _, _ in
            rebuildBookmarkCaches()
        }
        .onChange(of: library.bookmarks) { _, _ in
            rebuildBookmarkCaches()
        }
        .onChange(of: library.projectBookmarksByFolderID) { _, _ in
            rebuildBookmarkCaches()
        }
        .onChange(of: library.folderMembership) { _, _ in
            rebuildBookmarkCaches()
        }
        .onChange(of: library.codeSections) { _, _ in
            rebuildBookmarkCaches()
        }
        .onChange(of: library.folders) { _, newFolders in
            // If a folder was deleted while it was in the active filter
            // set, prune the now-orphaned ID so the filter pipeline
            // doesn't keep filtering against a missing folder.
            let liveIDs = Set(newFolders.map(\.id))
            let pruned = savedFilterFolderIDs.intersection(liveIDs)
            if pruned != savedFilterFolderIDs {
                savedFilterFolderIDs = pruned
            } else {
                rebuildBookmarkCaches()
            }
        }
        .sheet(item: $folderEditorTarget) { target in
            FolderEditorSheet(
                existing: target.folder,
                defaultFolderType: target.folder?.folderType ?? .project,
                onSave: { name, address, description, structuredFacts, colorHex, folderType in
                    if let existing = target.folder {
                        library.updateFolder(existing, name: name, address: address, description: description, structuredFacts: structuredFacts, colorHex: colorHex)
                    } else {
                        let created = library.createFolder(
                            name: name,
                            address: address,
                            description: description,
                            structuredFacts: structuredFacts,
                            colorHex: colorHex,
                            folderType: folderType
                        )
                        if let created {
                            if let onOpenProject { onOpenProject(created.id) }
                            else { library.noteProjectOpened(created.id) }
                        }
                    }
                },
                onDelete: {
                    if let existing = target.folder {
                        savedFilterFolderIDs.remove(existing.id)
                        library.deleteFolder(id: existing.id)
                    }
                }
            )
        }
        .sheet(item: $pendingExport) { request in
            BookmarkExportPreviewSheet(request: request) {
                pendingExport = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    library.startBookmarkExport(bookmarks: request.bookmarks, contextLabel: request.contextLabel)
                }
            }
        }
        .permitextAccountSheet(isPresented: $showingSettings) {
            SettingsView(initialSection: openingPlan ? .plan : .account)
                .environmentObject(library)
        }
    }

    @ViewBuilder
    private var workspaceNotices: some View {
        if showPlanRecovery && library.currentPlan == .free {
            VStack(spacing: 8) {
                dismissibleNotice("Your plan is now Free.") {
                    library.dismissPlanRecovery()
                    showPlanRecovery = false
                }
                Button("View plan or restore purchases") {
                    openingPlan = true
                    showingSettings = true
                }
            }
        }
        if showChanges {
            Button("What’s new in per codes") {
                library.markAppChangesRead(version: AppChanges.version)
                showChanges = false
                showingNews = true
            }.font(.subheadline).frame(minHeight: 44)
        }
    }

    private func dismissibleNotice(_ text: String, dismiss: @escaping () -> Void) -> some View {
        HStack {
            Text(text).font(.subheadline)
            Spacer()
            Button(action: dismiss) {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }.accessibilityLabel("Dismiss")
        }
    }

    private var newProjectLabel: String {
        library.hasProjectAccess ? "New project" : "New project · Pro"
    }

    private func openNewProject() {
        if library.hasProjectAccess { folderEditorTarget = .new }
        else { library.requestProjectAfterUpgrade(.create) }
    }

    private var savedHeaderActions: some View {
        HStack(spacing: 8) {
            Button(action: openNewProject) {
                Label(newProjectLabel, systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.appChrome)
                    .padding(.horizontal, 12)
                    .frame(minHeight: CodeScreenMetrics.toolbarButtonSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .codeLiquidGlassCapsule()

            accountButton
                .codeLiquidGlassCircle()
        }
    }

    @ViewBuilder
    private var savedScreenContent: some View {
        if showsProjectsSection && projectFolders.isEmpty {
            EmptyWorkspaceAction(title: "No projects yet", actionTitle: "Create your first project", action: openNewProject)
                .padding(.top, 70)
        } else if showsProjectsSection { folderGrid(projectFolders) }
        else if let onOpenLibrary, projectFolders.isEmpty {
            EmptyWorkspaceAction(title: "Read and search for free", actionTitle: "Browse codes", action: onOpenLibrary)
                .padding(.top, 70)
        }
        else if let onOpenLibrary, !projectFolders.isEmpty {
            Button(action: onOpenLibrary) {
                CodeSurface(accent: accentColor, showsBorder: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "book")
                            .font(.title2)
                        Text("Code Library").font(.title3.weight(.semibold))
                        Text("Read and search codes")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("projects-code-library")
        }
    }

    @ViewBuilder
    private var pinnedSavedHeader: some View {
        if onOpenProject != nil {
            ZStack {
                CodeMainScreenTitleLabel(title: screenTitle, animatesChanges: false, alignment: .center)
                    .modifier(ProjectArrival(staged: stagingEntrance, direction: .init(width: 0, height: -130)))

                HStack {
                    Button(action: openNewProject) {
                        ToolbarActionIcon(systemImage: "plus")
                            .foregroundStyle(Color.appChrome)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(newProjectLabel)
                    .codeLiquidGlassCircle()
                    .modifier(ProjectArrival(staged: stagingEntrance, direction: .init(width: -105, height: -100)))

                    Spacer(minLength: 0)

                    if let onOpenLibrary, !showsProjectsSection, projectFolders.isEmpty {
                        Button(action: onOpenLibrary) {
                            ToolbarActionIcon(systemImage: "book")
                                .foregroundStyle(Color.appChrome)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Open Code Library")
                        .accessibilityIdentifier("projects-open-code-library")
                        .codeLiquidGlassCircle()
                    }

                    accountButton
                        .codeLiquidGlassCircle()
                        .modifier(ProjectArrival(staged: stagingEntrance, direction: .init(width: 105, height: -100)))
                }
            }
            .frame(height: CodeScreenMetrics.mainHeaderHeight)
            .padding(.bottom, 8)
        } else {
            CodeScreenTitleRow(title: screenTitle, minimumHeight: CodeScreenMetrics.mainHeaderHeight) {
                savedHeaderActions
            }
        }
    }

private var savedBookmarkList: some View {
    VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(cachedBookmarkCodeGroups.enumerated()), id: \.element.id) { index, codeGroup in
            codeSectionHeader(
                codeGroup,
                isFirst: index == 0,
                followsSavedHeader: hasSavedHeaderContentBelowTitle,
                hasFiltersAbove: showsSavedInlineFilters
            )

            ForEach(codeGroup.chapterGroups) { group in
                chapterHeader(group)

                ForEach(group.items, id: \.rowID) { bookmark in
                    NavigationLink {
                        bookmarkDestination(for: bookmark)
                    } label: {
                        bookmarkRow(bookmark)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("projects-bookmark-\(bookmark.id)")

                    CodeHairline()
                }
            }
        }
    }
}

private var filteredSavedEmptyState: some View {
    VStack(alignment: .leading, spacing: 14) {
        CodeEmptyStateCard(
            title: "No Saved Sections Match",
            systemImage: "line.3.horizontal.decrease.circle",
            description: "Clear the active code filters to see your Project saves.",
            accent: accentColor
        )

        Button("Clear Filters") {
            savedFilterCodeSectionIDs.removeAll()
            savedFilterFolderIDs.removeAll()
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.plain)
        .foregroundStyle(accentColor)
    }
    .padding(.top, CodeScreenMetrics.contentSpacingBelowTitle)
}

    // MARK: - Export

    /// Modal shown while the builder runs. Progress bar + cancel.
    @ViewBuilder
    private var exportProgressSheet: some View {
        if case let .building(progress, sectionTitle) = library.exportState {
            VStack(spacing: 20) {
                ExportProgressLine(progress: progress)
                    .padding(.horizontal, 24)

                VStack(spacing: 4) {
                    Text("Building PDF")
                        .font(.headline)
                    Text(sectionTitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Button(role: .cancel) {
                    library.cancelBookmarkExport()
                } label: {
                    Text("Cancel")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            Capsule().fill(Color.secondary.opacity(0.15))
                        )
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 24)
            }
            .padding(.vertical, 32)
            .presentationDetents([.height(220)])
            .interactiveDismissDisabled()
        }
    }

    /// Action-sheet buttons for the Export toolbar. Offers up to three
    /// options: current filter (only if a filter is active and narrows
    /// the list), all saved sections, and per-folder exports for each
    /// existing project.
    @ViewBuilder
    private var exportMenuContent: some View {
        let filteredCount = cachedFilteredBookmarks.count
        let totalCount = projectSavedBookmarks.count
        let isFiltered = filteredCount > 0 && filteredCount < totalCount

        if isFiltered {
            Button("Export current filter (\(filteredCount))") {
                pendingExport = BookmarkExportRequest(
                    bookmarks: cachedFilteredBookmarks,
                    contextLabel: currentFilterContextLabel,
                    scopeLabel: "Current filter"
                )
            }
        }

        Button("Export all Project saves (\(totalCount))") {
            pendingExport = BookmarkExportRequest(
                bookmarks: projectSavedBookmarks,
                contextLabel: nil,
                scopeLabel: "All Project saves"
            )
        }

        // Per-folder shortcuts only show when the folder has content;
        // empty folders aren't useful as export targets.
        ForEach(projectFolders.filter { folderHasBookmarks($0) }) { folder in
            Button("Export “\(folder.name)”") {
                pendingExport = BookmarkExportRequest(
                    bookmarks: bookmarks(inFolder: folder),
                    contextLabel: folder.name,
                    scopeLabel: folder.name
                )
            }
        }
    }

    private func folderHasBookmarks(_ folder: CodeFolder) -> Bool {
        !(cachedBookmarksByFolderID[folder.id]?.isEmpty ?? true)
    }

    private func bookmarks(inFolder folder: CodeFolder) -> [BookmarkedSection] {
        cachedBookmarksByFolderID[folder.id] ?? []
    }

    /// Short label for the "Current filter" export so its PDF header shows
    /// something meaningful instead of a blank context. Combines whichever
    /// filter dimensions are active.
    private var currentFilterContextLabel: String? {
        var parts: [String] = []
        if !savedFilterCodeSectionIDs.isEmpty {
            let names = availableFilterSections
                .filter { savedFilterCodeSectionIDs.contains(sourceKey($0)) }
                .map(sourceLabel)
            if !names.isEmpty { parts.append(names.joined(separator: ", ")) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var projectFolders: [CodeFolder] {
        library.folders.filter { $0.folderType == .project && $0.deletedAt == nil }
    }

    private var referenceFolders: [CodeFolder] {
        library.folders.filter { $0.folderType == .reference }
    }

    private var referenceTilesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            CodeScreenSectionEyebrow(text: "References", accent: accentColor)
            folderGrid(referenceFolders)
        }
    }

    private func folderGrid(_ folders: [CodeFolder]) -> some View {
        let tileHeight = dynamicTypeSize.isAccessibilitySize ? nil : preferredProjectTileHeight
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
            count: dynamicTypeSize.isAccessibilitySize ? 1 : 2
        )
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(Array(projectDragOrder(folders).enumerated()), id: \.element.id) { index, folder in
                if folder.folderType == .project && library.hasProjectAccess {
                    projectTileSlot(folder, tileHeight: tileHeight)
                        .contentShape(.interaction, RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .opacity(projectCardDrag?.id == folder.id ? 0 : 1)
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .named(Self.projectGridSpace))
                        } action: { frame in
                            projectCardFrames[folder.id] = frame
                        }
                        .onDisappear { projectCardFrames.removeValue(forKey: folder.id) }
                        .simultaneousGesture(projectCardReorderGesture(folder, folders: folders))
                        .accessibilityHint("Open Project. Touch and hold, then drag to reorder.")
                        .accessibilityAction(named: "Move earlier") { moveProject(folder, offset: -1) }
                        .accessibilityAction(named: "Move later") { moveProject(folder, offset: 1) }
                        .modifier(ProjectArrival(staged: stagingEntrance, index: index, columns: columns.count))
                } else {
                    projectTileSlot(folder)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            if let drag = projectCardDrag, let folder = folders.first(where: { $0.id == drag.id }) {
                projectTile(folder, tileHeight: tileHeight)
                    .frame(width: drag.frame.width, height: drag.frame.height)
                    .scaleEffect(reduceMotion ? 1 : 1.05)
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 6)
                    .position(x: drag.frame.midX + drag.translation.width, y: drag.frame.midY + drag.translation.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .coordinateSpace(.named(Self.projectGridSpace))
        .onChange(of: isDraggingProjectCard) { _, dragging in
            if !dragging, projectCardDrag != nil {
                withAnimation(projectReorderAnimation) { clearProjectDrag() }
            }
        }
    }

    private var projectReorderAnimation: Animation? { reduceMotion ? nil : .smooth(duration: 0.24) }

    private func projectDragOrder(_ folders: [CodeFolder]) -> [CodeFolder] {
        guard let drag = projectCardDrag,
              let from = folders.firstIndex(where: { $0.id == drag.id }),
              let to = folders.firstIndex(where: { $0.id == drag.targetID }), from != to else { return folders }
        var ordered = folders
        let folder = ordered.remove(at: from)
        ordered.insert(folder, at: to)
        return ordered
    }

    private func projectCardReorderGesture(_ folder: CodeFolder, folders: [CodeFolder]) -> some Gesture {
        LongPressGesture(minimumDuration: 0.65, maximumDistance: 7)
            .sequenced(before: DragGesture(minimumDistance: 12, coordinateSpace: .named(Self.projectGridSpace)))
            .updating($isDraggingProjectCard) { value, active, _ in
                if case .second(true, _) = value { active = true }
            }
            .onChanged { value in
                guard case let .second(true, movement) = value else { return }
                if projectCardDrag == nil, projectCardFrames[folder.id] != nil {
                    projectCardDrag = ProjectCardDrag(id: folder.id, sessionID: library.privateSessionID,
                        projectIDs: folders.map(\.id), frames: projectCardFrames, targetID: folder.id)
                }
                guard var drag = projectCardDrag, drag.id == folder.id, let movement else { return }
                drag.translation = movement.translation
                let center = CGPoint(x: drag.frame.midX + movement.translation.width,
                                     y: drag.frame.midY + movement.translation.height)
                let targetID = drag.projectIDs.first { drag.frames[$0]?.insetBy(dx: 4, dy: 4).contains(center) == true }
                if let targetID, targetID != drag.targetID {
                    // Relayout the stationary cards while the lifted card stays under the finger.
                    projectCardDrag?.translation = drag.translation
                    drag.targetID = targetID
                    withAnimation(projectReorderAnimation) { projectCardDrag = drag }
                } else {
                    projectCardDrag = drag
                }
            }
            .onEnded { value in
                guard case .second(true, _) = value, let drag = projectCardDrag, drag.id == folder.id else { return }
                withAnimation(projectReorderAnimation) {
                    _ = library.moveProject(id: drag.id, to: drag.targetID, sessionID: drag.sessionID)
                    clearProjectDrag()
                }
            }
    }

    private func clearProjectDrag() {
        projectCardDrag = nil
        // The touch that released a lifted card can also arrive as a button action.
        projectCardTapBlockedUntil = .now + .milliseconds(300)
    }

    private func moveProject(_ folder: CodeFolder, offset: Int) {
        guard let index = projectFolders.firstIndex(where: { $0.id == folder.id }),
              projectFolders.indices.contains(index + offset) else { return }
        _ = library.moveProject(id: folder.id, to: projectFolders[index + offset].id, sessionID: library.privateSessionID)
    }

    @ViewBuilder
    private func projectTileSlot(_ folder: CodeFolder, tileHeight: CGFloat? = nil) -> some View {
        if library.hasProjectAccess {
            Group {
                if folder.folderType == .project {
                    Button {
                        guard projectCardDrag == nil,
                              projectCardTapBlockedUntil.map({ ContinuousClock.now >= $0 }) ?? true else { return }
                        if let onOpenProject { onOpenProject(folder.id) }
                        else { selectedProjectCardID = folder.id }
                    } label: {
                        if let namespace = onOpenProject == nil ? folderTileNamespace : projectTransitionNamespace {
                            projectTile(folder, tileHeight: tileHeight)
                                .cardZoomSource(id: folder.id, in: namespace, reduceMotion: reduceMotion)
                        } else {
                            projectTile(folder, tileHeight: tileHeight)
                        }
                    }
                } else {
                    NavigationLink {
                        ProjectView(folderID: folder.id)
                            .id(library.privateSessionID)
                    } label: {
                        projectTile(folder, tileHeight: tileHeight)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("saved-folder-\(folder.id)")
            .modifier(ReferenceCardEditMenu(isReference: folder.folderType == .reference,
                edit: { folderEditorTarget = .edit(folder) }))
        } else {
            Button { library.requestProjectAfterUpgrade(.open(folder.id)) } label: { projectTile(folder, tileHeight: tileHeight) }
                .buttonStyle(.plain)
        }
    }

    private func projectTile(_ folder: CodeFolder, tileHeight: CGFloat? = nil) -> some View {
        let isProject = folder.folderType == .project
        let ink = ProjectTextColors(hex: folder.colorHex)
        let fill = isProject ? AnyShapeStyle(projectTileGradient(for: folder.colorHex))
            : AnyShapeStyle(projectTileBackgroundColor(for: folder.colorHex))
        return VStack(alignment: .leading, spacing: tileHeight == nil ? 8 : 6) {
            if folder.folderType == .reference {
                HStack {
                    Text("\(library.bookmarkCount(inFolder: folder.id)) saved")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "books.vertical")
                        .font(.title3.weight(.medium))
                }
                Spacer(minLength: tileHeight == nil ? 12 : 0)
            }
            Text(folder.name)
                .font(.headline)
                .lineLimit(tileHeight == nil ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
            if folder.folderType == .project {
                Spacer(minLength: 12)
            }
            if !folder.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(folder.address)
                    .font(.caption)
                    .foregroundStyle(isProject ? ink.secondary : Color.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .multilineTextAlignment(.leading)
            }
        }
        .foregroundStyle(isProject ? ink.primary : Color.primary)
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: tileHeight ?? 140, maxHeight: tileHeight, alignment: .leading)
        .codeTileSurface(fill: fill, usesGlass: isProject)
        .accessibilityElement(children: .combine)
    }

    private func sourceKey(_ bookmark: BookmarkedSection) -> String {
        SavedEvidenceIdentity.source(version: bookmark.codeVersion, codeID: bookmark.codeSectionID, codeName: bookmark.codeSectionName)
    }

    private func sourceLabel(_ bookmark: BookmarkedSection) -> String {
        let name = bookmark.codeSectionName.isEmpty ? "Unknown code" : bookmark.codeSectionName
        if let year = name.range(of: #"^\d{4} "#, options: .regularExpression) {
            return "\(name[year.upperBound...]) · \(name[year].trimmingCharacters(in: .whitespaces))"
        }
        return "\(name) · \(NativeReaderEditionLabel.label(for: bookmark.codeVersion))"
    }

    private var projectSavedBookmarks: [BookmarkedSection] {
        let ids = Set(library.folders.filter { $0.folderType == .project && $0.deletedAt == nil }.map(\.id))
        let linked = Set(ids.flatMap { library.projectBookmarksByFolderID[$0] ?? [] }
            .map { SavedEvidenceIdentity.section(version: $0.codeVersion, sectionID: $0.id) })
        return library.bookmarks.filter { linked.contains(SavedEvidenceIdentity.section(version: $0.codeVersion, sectionID: $0.id)) }
    }

    private var availableFilterSections: [BookmarkedSection] {
        var seen = Set<String>()
        return projectSavedBookmarks
            .filter { seen.insert(sourceKey($0)).inserted }
            .sorted { sourceLabel($0).localizedStandardCompare(sourceLabel($1)) == .orderedAscending }
    }

    private func makeFilteredBookmarks() -> [BookmarkedSection] {
        projectSavedBookmarks.filter { bookmark in
            savedFilterCodeSectionIDs.isEmpty || savedFilterCodeSectionIDs.contains(sourceKey(bookmark))
        }
    }

    private var savedInlineFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button("All codes") { savedFilterCodeSectionIDs.removeAll() }
                    .buttonStyle(.bordered)
                ForEach(availableFilterSections, id: \.rowID) { bookmark in
                    Button {
                        let key = sourceKey(bookmark)
                        if savedFilterCodeSectionIDs.contains(key) { savedFilterCodeSectionIDs.remove(key) }
                        else { savedFilterCodeSectionIDs.insert(key) }
                    } label: {
                        Text(sourceLabel(bookmark))
                            .font(.caption)
                            .padding(.horizontal, 12).frame(minHeight: 44)
                            .background(savedFilterCodeSectionIDs.contains(sourceKey(bookmark)) ? Color.primary.opacity(0.18) : Color.clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(savedFilterCodeSectionIDs.contains(sourceKey(bookmark)) ? "Selected" : "Not selected")
                }
            }
        }
    }

    private func rebuildBookmarkCaches() {
        let filtered = makeFilteredBookmarks()
        cachedFilteredBookmarks = filtered
        cachedBookmarkCodeGroups = makeBookmarkCodeGroups(from: filtered)
        cachedBookmarksByFolderID = makeBookmarksByFolderID()
    }

    private func makeBookmarksByFolderID() -> [Int64: [BookmarkedSection]] {
        var grouped: [Int64: [BookmarkedSection]] = [:]
        for bookmark in library.bookmarks {
            for folderID in library.folderMembership[bookmark.id] ?? [] {
                grouped[folderID, default: []].append(bookmark)
            }
        }
        return grouped
    }

    private func makeBookmarkCodeGroups(from bookmarks: [BookmarkedSection]) -> [BookmarkCodeGroup] {
        let sortedBookmarks = BookmarkSorter.sorted(
            bookmarks,
            mode: savedSortMode,
            codeSectionName: { library.codeSectionName(id: $0) }
        )
        let order = Dictionary(uniqueKeysWithValues: sortedBookmarks.enumerated().map { ($0.element.rowID, $0.offset) })
        let groupedByCodeSection = Dictionary(grouping: sortedBookmarks) { bookmark in
            sourceKey(bookmark)
        }

        return groupedByCodeSection.map { codeKey, codeItems in
            let groupedByChapter = Dictionary(grouping: codeItems) { bookmark in
                BookmarkChapterGroupKey(chapterNumber: bookmark.chapterNumber)
            }
            let chapterGroups = groupedByChapter.map { chapterKey, chapterItems in
                BookmarkChapterGroup(
                    chapterNumber: chapterKey.chapterNumber,
                    chapterTitle: chapterItems.first?.chapterTitle ?? "",
                    items: chapterItems.sorted {
                        (order[$0.rowID] ?? 0) < (order[$1.rowID] ?? 0)
                    }
                )
            }
            .sorted {
                let lhsOrder = $0.items.first.map { order[$0.rowID] ?? 0 } ?? 0
                let rhsOrder = $1.items.first.map { order[$0.rowID] ?? 0 } ?? 0
                return lhsOrder < rhsOrder
            }

            return BookmarkCodeGroup(
                sourceID: codeKey,
                codeSectionID: codeItems.first?.codeSectionID,
                codeSectionName: codeItems.first.map(sourceLabel) ?? "Unknown code",
                chapterGroups: chapterGroups
            )
        }
        .sorted {
            let lhsOrder = $0.chapterGroups.first?.items.first.map { order[$0.rowID] ?? 0 } ?? 0
            let rhsOrder = $1.chapterGroups.first?.items.first.map { order[$0.rowID] ?? 0 } ?? 0
            return lhsOrder < rhsOrder
        }
    }

    private func codeSectionHeader(
        _ group: BookmarkCodeGroup,
        isFirst: Bool,
        followsSavedHeader: Bool,
        hasFiltersAbove: Bool
    ) -> some View {
        let groupAccent = Color(uiColor: CodeSectionThemeProfile(codeSectionName: group.codeSectionName).accentColor)
        let topPadding: CGFloat = {
            guard isFirst else { return 18 }
            if !followsSavedHeader { return CodeScreenMetrics.contentSpacingBelowTitle }
            if hasFiltersAbove { return CodeScreenMetrics.sectionSpacingBelowEyebrow }
            return CodeScreenMetrics.sectionSpacingBelowEyebrow
        }()

        return Text(group.codeSectionName)
            .font(.caption.weight(.semibold))
            .foregroundStyle(groupAccent)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, topPadding)
            .padding(.bottom, 10)
    }

    private func chapterHeader(_ group: BookmarkChapterGroup) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("Chapter \(group.chapterNumber)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .fixedSize(horizontal: true, vertical: false)

            Text(group.chapterTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary.opacity(0.9))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, CodeScreenMetrics.savedChapterHeaderTopPadding)
        .padding(.bottom, CodeScreenMetrics.savedChapterHeaderBottomPadding)
    }

    @ViewBuilder
    private func bookmarkDestination(for bookmark: BookmarkedSection) -> some View {
        // Bookmarks open the single-section detail directly so tapping a
        // bookmarked subsection goes straight to the saved passage
        // rather than landing inside the full chapter reader.
        ReaderView(
            sectionID: bookmark.id,
            codeVersion: bookmark.codeVersion,
            codeSectionID: bookmark.codeSectionID
        )
    }

    private func resolvedChapter(for bookmark: BookmarkedSection) -> CodeChapter? {
        if let chapter = library.chapters.first(where: {
            $0.chapterNumber.caseInsensitiveCompare(bookmark.chapterNumber) == .orderedSame
        }) {
            return chapter
        }

        return CodeChapter(
            id: bookmark.id,
            codeSectionID: nil,
            chapterNumber: bookmark.chapterNumber,
            title: bookmark.chapterTitle
        )
    }

    private func bookmarkRow(_ bookmark: BookmarkedSection) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(bookmark.sectionNumber)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text(bookmark.evidenceDisplayTitle)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)

                if !bookmark.nonRepeatingPreviewText.isEmpty {
                    Text(bookmark.nonRepeatingPreviewText)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(3)
                }

            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, CodeScreenMetrics.rowVerticalPadding)
    }

}

private struct BookmarkChapterGroupKey: Hashable {
    let chapterNumber: String
}

private struct BookmarkCodeGroup: Identifiable {
    let sourceID: String
    let codeSectionID: Int64?
    let codeSectionName: String
    let chapterGroups: [BookmarkChapterGroup]

    var id: String { sourceID }
}

private struct BookmarkChapterGroup: Identifiable {
    let chapterNumber: String
    let chapterTitle: String
    let items: [BookmarkedSection]

    var id: String { chapterNumber }
}

/// Hoists the three export-related modal modifiers out of BookmarksView's
/// body so SwiftUI's compile-time type checker doesn't choke on the long
/// modifier chain. Behaviorally identical to inlining the modifiers.
struct BookmarkExportModifier<Progress: View>: ViewModifier {
    @ObservedObject var library: CodeLibraryViewModel
    @ViewBuilder var progressSheet: () -> Progress

    private var isBuilding: Bool {
        if case .building = library.exportState { return true }
        return false
    }

    private var isReady: Bool {
        if case .ready = library.exportState { return true }
        return false
    }

    private var failureMessage: String? {
        if case .failed(let message) = library.exportState { return message }
        return nil
    }

    private var readyURL: URL? {
        if case .ready(let url, _) = library.exportState { return url }
        return nil
    }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(
                get: { isBuilding },
                set: { if !$0 { library.cancelBookmarkExport() } }
            )) {
                progressSheet()
            }
            .fullScreenCover(isPresented: Binding(
                get: { isReady },
                set: { if !$0 { library.clearBookmarkExportState() } }
            )) {
                if let url = readyURL {
                    ProjectReportPDFPreviewSheet(fileURL: url) {
                        library.clearBookmarkExportState()
                    }
                    .ignoresSafeArea()
                }
            }
            .alert(
                "Export failed",
                isPresented: Binding(
                    get: { failureMessage != nil },
                    set: { _ in library.clearBookmarkExportState() }
                ),
                presenting: failureMessage
            ) { _ in
                Button("OK", role: .cancel) { library.clearBookmarkExportState() }
            } message: { message in
                Text(message)
            }
    }
}

private struct BookmarkExportRequest: Identifiable {
    let id = UUID()
    let bookmarks: [BookmarkedSection]
    let contextLabel: String?
    let scopeLabel: String
}

private struct BookmarkExportPreviewSheet: View {
    let request: BookmarkExportRequest
    let onConfirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(request.scopeLabel)
                            .font(.title2.weight(.bold))
                        Text("\(request.bookmarks.count) \(request.bookmarks.count == 1 ? "section" : "sections") will be included in the PDF.")
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(request.bookmarks.prefix(12).enumerated()), id: \.element.rowID) { index, bookmark in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(bookmark.sectionNumber)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(bookmark.title)
                                    .font(.body.weight(.semibold))
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 10)
                            if index < min(request.bookmarks.count, 12) - 1 {
                                Divider()
                            }
                        }
                    }

                    if request.bookmarks.count > 12 {
                        Text("And \(request.bookmarks.count - 12) more sections")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }

                    Text("The export uses the canonical code text and clearly separates your private notes. Review the finished PDF before relying on or sharing it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .navigationTitle("Export Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Build PDF", action: onConfirm)
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

enum ProjectOverviewSection: String, CaseIterable, Hashable {
    case context, zoning, calculator, reports

    fileprivate var cardLabel: (title: String, systemImage: String) {
        switch self {
        case .context: ("Context", "text.alignleft")
        case .zoning: ("Zoning", "map")
        case .calculator: ("Calculator", "plus.forwardslash.minus")
        case .reports: ("Reports", "doc.richtext")
        }
    }
}

private enum FactPresentation {
    typealias Field = (key: String, label: String)

    // Matches projectFactPresentationGroups in the web Facts sheet.
    static let sections: [(title: String, fields: [Field])] = [
        ("Property", [
            ("address", "Address"),
            ("bbl", "BBL"),
            ("borough", "Borough"),
            ("block", "Block"),
            ("tax-lots", "Tax Lot(s)"),
            ("zip-code", "ZIP Code"),
            ("tax-lot-area", "Tax Lot Area"),
            ("land-use-code", "Land Use Code"),
            ("community-district", "Community District")
        ]),
        ("Building", [
            ("occupancy", "Occupancy"),
            ("construction-type", "Construction Type"),
            ("stories-above-grade", "Stories Above Grade"),
            ("levels-below-grade", "Levels Below Grade"),
            ("building-height", "Building Height"),
            ("sprinkler-protection", "Sprinkler Protection"),
            ("building-area", "Building Area"),
            ("building-count", "Number of Buildings"),
            ("residential-units", "Residential Units"),
            ("total-units", "Total Units"),
            ("year-built", "Year Built"),
            ("years-altered", "Year(s) Altered"),
            ("building-class", "Building Class")
        ]),
        ("Work & code basis", [
            ("project-status", "Project Status"),
            ("work-filing-type", "Work / Filing Type"),
            ("code-basis", "Code Basis")
        ]),
        ("Zoning", [
            ("zoning-lot-composition", "Zoning Lot Composition"),
            ("zoning-districts", "Zoning District(s)"),
            ("commercial-overlays", "Commercial Overlay(s)"),
            ("zoning-map", "Zoning Map"),
            ("zoning-lot-area", "Zoning Lot Area"),
            ("lot-width", "Lot Width"),
            ("lot-depth", "Lot Depth"),
            ("lot-type", "Lot Type"),
            ("street-frontages", "Street Frontage(s)"),
            ("transit-zone", "Transit Zone (Legacy Record)")
        ]),
        ("Special designations", [
            ("special-purpose-district", "Special Purpose District(s)"),
            ("special-purpose-subdistrict", "Special Purpose Subdistrict / Subarea"),
            ("mih-area-options", "MIH Area / Applicable Option(s)"),
            ("affordable-housing-zoning-status", "Affordable Housing Zoning Status"),
            ("greater-transit-zone", "Greater Transit Zone"),
            ("parking-geography", "Transit Zones Parking Geography"),
            ("appendix-i-transit-zone", "Appendix I Transit Zone"),
            ("zoning-for-accessibility", "Zoning for Accessibility"),
            ("limited-height-district", "Limited Height District"),
            ("landmark-status", "Landmark Designations"),
            ("historic-district", "Historic District"),
            ("flood-zone-effective-2007", "Flood Zone — Effective FIRM 2007"),
            ("flood-zone-preliminary-2015", "Flood Zone — Preliminary FIRM 2015"),
            ("environmental-designations", "Environmental E-Designations"),
            ("coastal-zone", "Coastal Zone"),
            ("waterfront-status", "Waterfront Status / Waterfront Access Plan"),
            ("lower-density-growth-management-area", "Lower Density Growth Management Area"),
            ("fresh-program-area", "FRESH Program Area"),
            ("appendix-j-designated-m-district", "Appendix J Designated M District"),
            ("adopted-zoning-map-amendments", "Adopted Zoning Map Amendments"),
            ("pending-zoning-map-amendments", "Pending Zoning Map Amendments")
        ]),
        ("Other facts", [])
    ]

    // The former transit field is only shown for Projects that already have it.
    static let standardFields = sections.flatMap { $0.fields }.filter { $0.key != "transit-zone" }
    private static let standardKeysByLabel = Dictionary(uniqueKeysWithValues: standardFields.map {
        ($0.label.lowercased(), $0.key)
    })
    private static let aliases = [
        "stories": "stories-above-grade",
        "sprinkler-status": "sprinkler-protection",
        "work-type": "work-filing-type",
        "special-purpose-districts": "special-purpose-district"
    ]
    private static let positions = Dictionary(uniqueKeysWithValues: sections.enumerated().flatMap { section, entry in
        entry.fields.enumerated().map { index, field in (field.key, (section, index)) }
    })
    private static let emptyValues: Set<String> = [
        "", "-", "–", "—", "unknown", "not provided", "not available", "no information", "no data", "n/a"
    ]

    static func presentationKey(for fact: ProjectStructuredFact) -> String {
        if fact.key.hasPrefix("manual-"),
           let key = standardKeysByLabel[fact.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] {
            return key
        }
        return aliases[fact.key] ?? fact.key
    }

    static func position(_ key: String?) -> (Int, Int) {
        key.flatMap { positions[$0] } ?? (sections.count - 1, 0)
    }

    static func ordered<Rows: Collection>(_ rows: Rows, by key: (Rows.Element) -> String?) -> [Rows.Element] {
        rows.sorted { position(key($0)) < position(key($1)) }
    }

    static func hasRecordedValue(_ fact: ProjectStructuredFact) -> Bool {
        fact.status.caseInsensitiveCompare("unknown") != .orderedSame &&
            recordedValue(fact.value) != nil
    }

    static func recordedValue(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return emptyValues.contains(trimmed.lowercased()) ? nil : trimmed
    }

    static func summaryValues(for folder: CodeFolder) -> [String: String] {
        let unmappedDesignations: Set<String> = ["none mapped", "no mapped intersection found"]
        var values: [String: String] = [:]
        for fact in folder.structuredFacts {
            guard hasRecordedValue(fact),
                  fact.status.caseInsensitiveCompare("rejected") != .orderedSame else { continue }
            let value = fact.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if fact.source == "nyc-planning", unmappedDesignations.contains(value.lowercased()) {
                continue
            }
            let key = presentationKey(for: fact)
            values[key] = values[key] ?? value
        }
        if let address = recordedValue(folder.address) {
            values["address"] = address
        }
        return values
    }

    static func defaultSummaryFields(values: [String: String]) -> [Field] {
        let lotArea: Field = values["zoning-lot-area"] != nil
            ? ("zoning-lot-area", "Zoning Lot Area") : ("tax-lot-area", "Tax Lot Area")
        let transitZone: Field = values["appendix-i-transit-zone"] == nil && values["parking-geography"] == nil
            ? ("transit-zone", "Transit Zone (Legacy)") : ("appendix-i-transit-zone", "Appendix I Transit Zone")
        return [
            ("address", "Address"),
            ("zoning-districts", "Zoning District(s)"),
            ("zoning-map", "Zoning Map"),
            ("block", "Block"),
            ("tax-lots", "Tax Lot(s)"),
            lotArea,
            ("community-district", "Community District"),
            ("special-purpose-district", "Special Purpose District(s)"),
            ("mih-area-options", "MIH Area / Options"),
            ("affordable-housing-zoning-status", "Affordable Housing Zoning Status"),
            transitZone,
            ("parking-geography", "Transit Zone for Parking"),
            ("environmental-designations", "E-Designation")
        ]
    }
}

private struct ProjectFactDraft: Identifiable {
    let id: String
    let key: String?
    var label: String
    var value: String
    let initialValue: String
    let original: ProjectStructuredFact?

    var pinKey: String { key ?? "manual-\(id)" }

    init(id: String, key: String? = nil, label: String, value: String, original: ProjectStructuredFact? = nil) {
        self.id = id
        self.key = key
        self.label = label
        self.value = value
        self.initialValue = value
        self.original = original
    }
}

private struct ProjectEvidenceRowButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        // The standard NavigationLink can activate on a horizontal drag in a
        // vertical ScrollView. Require a recognized tap for Evidence rows.
        configuration.label
            .onTapGesture { configuration.trigger() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { configuration.trigger() }
    }
}

private struct ProjectSectionScreen<Content: View>: View {
    let title: String
    let accentColor: Color
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, CodeScreenMetrics.screenHorizontalPadding)
                .padding(.top, CodeScreenMetrics.topTitlePadding)
                .padding(.bottom, CodeScreenMetrics.tabBarClearance)
        }
        .codeNavigationTopScrollEdge()
        .background(CodeAppBackdrop(accent: accentColor).ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .tint(Color.appChrome)
    }
}

struct ProjectNotesDestination: View {
    let project: CodeFolder

    @EnvironmentObject private var library: CodeLibraryViewModel
    @State private var researchReferences: [NativeNotebookReferenceCandidate] = []

    private var accentColor: Color {
        Color(uiColor: PlatformColor(hex: project.colorHex) ?? library.accentColor())
    }

    private var evidenceReferences: [NativeNotebookReferenceCandidate] {
        BookmarkSorter.sorted(
            library.bookmarks(inFolder: project.id),
            mode: .codeOrder,
            title: \.evidenceDisplayTitle,
            codeSectionName: { library.codeSectionName(id: $0) }
        ).map { bookmark in
            NativeNotebookReferenceCandidate(
                kind: "canonicalSection",
                referenceID: String(bookmark.id),
                label: "\(bookmark.codeSectionName) · \(NativeReaderEditionLabel.label(for: bookmark.codeVersion)) · § \(bookmark.sectionNumber) · \(bookmark.displayTitle)",
                detail: "Saved passage",
                sectionID: String(bookmark.id),
                codeVersion: bookmark.codeVersion
            )
        }
    }

    var body: some View {
        if let projectID = library.backendProjectID(for: project.id) {
            ProjectNotebookView(
                projectID: projectID,
                projectName: project.name,
                accentColor: accentColor,
                referenceCandidates: evidenceReferences + researchReferences,
                acceptsNoteHandoffs: true
            )
            .task(id: library.notebookReconnectRevision) { await loadResearchReferences() }
        } else {
            ProjectSectionScreen(title: "", accentColor: accentColor) {
                Text("Connect to sync this Project’s Notebook.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
            .scrollIndicators(.hidden, axes: .vertical)
            .toolbar(.visible, for: .navigationBar)
            .toolbar {
                CodeMainScreenToolbarTitle(title: "Notes", alignment: .center)
            }
        }
    }

    private func loadResearchReferences() async {
        guard let owner = library.privateRequestIdentity else { return }
        do {
            let snapshot = try await library.projectHubSnapshot(folderID: project.id)
            guard !Task.isCancelled, owner == library.privateRequestIdentity else { return }
            researchReferences = snapshot.researchAnswers.map { answer in
                NativeNotebookReferenceCandidate(
                    kind: "researchAnswer",
                    referenceID: answer.id,
                    label: answer.question,
                    detail: "per codes Assistant",
                    conversationID: answer.conversationID
                )
            }
        } catch {
            if !Task.isCancelled, owner == library.privateRequestIdentity,
               NativePrivateCachePolicy.requiresInvalidation(after: error) {
                researchReferences = []
            }
        }
    }
}

/// A single presentation is revealed once its own passage or recovery screen is laid out.
@MainActor @Observable final class EvidenceReaderOpening {
    let id = UUID()
    let started: LocalPerformanceRecorder.Milestone
    let settled: LocalPerformanceRecorder.Milestone
    let revealsPositioningPreview: Bool
    private(set) var isReady = false
    private(set) var hasStartedAnimation = false
    @ObservationIgnored var onReady: (() -> Void)?
    @ObservationIgnored var dismiss: (() -> Void)?

    init(started: LocalPerformanceRecorder.Milestone, settled: LocalPerformanceRecorder.Milestone,
         revealsPositioningPreview: Bool = false) {
        self.started = started
        self.settled = settled
        self.revealsPositioningPreview = revealsPositioningPreview
    }

    func contentReady() {
        guard !isReady else { return }
        isReady = true
        onReady?()
    }

    func animationStarted() { hasStartedAnimation = true }
}

private struct EvidenceReaderOpeningKey: EnvironmentKey {
    static let defaultValue: EvidenceReaderOpening? = nil
}

extension EnvironmentValues {
    var evidenceReaderOpening: EvidenceReaderOpening? {
        get { self[EvidenceReaderOpeningKey.self] }
        set { self[EvidenceReaderOpeningKey.self] = newValue }
    }
}

struct ProjectFolderNavigation {
    let path: Binding<NavigationPath>
    let selectedIconColor: UIColor?
    let close: () -> Void
}

struct ReaderCardPresentation<Content: View>: View {
    var projectNavigation: ProjectFolderNavigation? = nil
    @ViewBuilder let content: () -> Content
    @EnvironmentObject private var library: CodeLibraryViewModel
    @State private var definitionCard = ReaderDefinitionCardState()

    private var projectPathDepth: Int? { projectNavigation?.path.wrappedValue.count }

    var body: some View {
        content()
        .environment(\.readerDefinitionCard, definitionCard)
        .modifier(ReaderCardAccessibility(definitionCard: definitionCard))
        .background {
            if let projectNavigation {
                ProjectReaderTabReselectListener(definitionCard: definitionCard,
                                                 iconColor: projectNavigation.selectedIconColor) { isDefinitionPresented in
                    projectBackAction(for: projectNavigation, isDefinitionPresented: isDefinitionPresented)
                }
            }
        }
        .overlay {
            ReaderDefinitionCardOverlay(card: definitionCard)
        }
        .onChange(of: library.privateSessionID) { _, _ in definitionCard.dismiss() }
        .onChange(of: library.selectedReaderContext) { _, _ in
            if projectPathDepth == nil { definitionCard.dismiss() }
        }
        .onChange(of: library.activeProjectID) { _, _ in
            if projectPathDepth != nil { definitionCard.dismiss() }
        }
        .onChange(of: projectPathDepth) { _, _ in definitionCard.dismiss() }
    }

    private func projectBackAction(for navigation: ProjectFolderNavigation, isDefinitionPresented: Bool) -> () -> Void {
        // UIKit can pop the stack during a repeated tab tap. Use the
        // presentation and path from the screen that received the touch.
        let path = navigation.path.wrappedValue
        if isDefinitionPresented {
            return {
                navigation.path.wrappedValue = path
                definitionCard.dismiss()
            }
        }
        guard !path.isEmpty else { return navigation.close }
        var parent = path
        parent.removeLast()
        return { navigation.path.wrappedValue = parent }
    }
}

@MainActor @Observable final class ReaderDefinitionCardState {
    private(set) var entries: [ReaderDefinitionEntry] = []
    private(set) var presentationID = UUID()
    var isExpanded = false

    var isPresented: Bool { !entries.isEmpty }

    func open(_ entries: [ReaderDefinitionEntry]) {
        presentationID = UUID()
        isExpanded = false
        self.entries = entries
    }

    func dismiss() {
        guard isPresented else { return }
        entries = []
    }
}

private struct ReaderCardAccessibility: ViewModifier {
    let definitionCard: ReaderDefinitionCardState

    func body(content: Content) -> some View {
        content.accessibilityHidden(definitionCard.isPresented)
    }
}

private struct ProjectReaderTabReselectListener: View {
    let definitionCard: ReaderDefinitionCardState
    let iconColor: UIColor?
    let backAction: (Bool) -> () -> Void

    var body: some View {
        TabBarReselectListener(selectedIconColor: iconColor, onReselect: backAction(definitionCard.isPresented))
    }
}

struct ReaderDefinitionCardOverlay: View {
    let card: ReaderDefinitionCardState

    var body: some View {
        let entries = card.entries
        let presentationID = card.presentationID
        ReaderFloatingCardPresentation(isPresented: !entries.isEmpty,
                                       isExpanded: card.isExpanded, onDismiss: card.dismiss) {
            ReaderFloatingCard(identifier: "reader-definition-card",
                               handleIdentifier: "reader-definition-handle",
                               dismissLabel: "Dismiss definition", onDismiss: card.dismiss,
                               onExpand: { card.isExpanded = true }, handleHeight: 24) {
                ReaderDefinitionContent(entries: entries)
                    .padding(.top, 16)
            } surface: {
                Color.clear.codeLiquidGlassRoundedRectangle(cornerRadius: ReaderSheetSurface.cornerRadius)
            }
            .id(presentationID)
        }
    }
}

struct ReaderFloatingCardPresentation<Content: View>: View {
    let isPresented: Bool
    let isExpanded: Bool
    let onDismiss: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var animation: Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : DetailOpeningMotion.arrival
    }

    private var cardTransition: AnyTransition {
        reduceMotion ? .opacity : .offset(y: -18).combined(with: .opacity)
    }

    var body: some View {
        GeometryReader { geometry in
            let gap = CodeScreenMetrics.bottomControlTabBarGap
            let topPadding = CodeScreenMetrics.toolbarButtonSize + gap
            let height = max(0, geometry.size.height - topPadding - gap) * (isExpanded ? 1 : 0.52)
            ZStack(alignment: .top) {
                if isPresented {
                    ReaderCardBackdrop(onDismiss: onDismiss)
                        .transition(.opacity)
                }
                ReaderCardViewport {
                    if isPresented {
                        content()
                            .frame(maxHeight: height, alignment: .top)
                            .padding(.top, topPadding)
                            .transition(cardTransition)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(animation, value: isPresented)
            .animation(animation, value: isExpanded)
        }
        .allowsHitTesting(isPresented)
    }
}

private struct ReaderCardBackdrop: View {
    let onDismiss: () -> Void
    @Environment(\.tabNavigationHorizontalInset) private var horizontalInset

    var body: some View {
        // Keep outside taps dismissible without dimming the passage.
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(perform: onDismiss)
            .accessibilityHidden(true)
            .padding(.horizontal, -horizontalInset)
            .ignoresSafeArea(.container)
    }
}

private struct ReaderCardViewport<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: .top, content: content)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct ReaderFloatingCard<Content: View, Surface: View>: View {
    let identifier: String
    let handleIdentifier: String
    let dismissLabel: String
    let onDismiss: () -> Void
    var onExpand: (() -> Void)? = nil
    var handleHeight: CGFloat = 32
    @ViewBuilder let content: () -> Content
    @ViewBuilder let surface: () -> Surface

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isDraggingHandle = false
    @State private var dragOffset: CGFloat = 0
    @State private var dismissingFromDrag = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ReaderSheetSurface.cornerRadius, style: .continuous)

        VStack(spacing: 0) {
            content()
            Color.clear.frame(height: handleHeight)
                .accessibilityHidden(true)
        }
        .background { surface().allowsHitTesting(false) }
        .overlay(alignment: .bottom) {
            // The definition card can still expand or close using its handle.
            Capsule()
                .fill(.secondary)
                .frame(width: 44, height: 5)
                .frame(maxWidth: .infinity)
                .frame(height: handleHeight)
                .contentShape(Rectangle())
                .gesture(handleGesture)
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(dismissLabel)
                .accessibilityHint("Drag up or activate to close the card")
                .accessibilityIdentifier(handleIdentifier)
                .accessibilityAction(.default, onDismiss)
        }
        .clipShape(shape)
        .contentShape(shape)
        .offset(y: reduceMotion ? 0 : dragOffset)
        .onChange(of: isDraggingHandle) { _, isDragging in
            guard !isDragging, !dismissingFromDrag, dragOffset != 0 else { return }
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) { dragOffset = 0 }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
        .accessibilityAction(.escape, onDismiss)
    }

    private var handleGesture: some Gesture {
        // Give a drag and a tap one recognition path, including small drags
        // that should return the card to its original position.
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($isDraggingHandle) { _, isDragging, _ in
                isDragging = true
            }
            .onChanged { value in dragOffset = min(0, value.translation.height) }
            .onEnded { value in
                let distance = value.translation.height
                if distance < -64 || (distance < -24 && value.predictedEndTranslation.height < -120) {
                    // Leave the card at the drag's endpoint for the dismissal transition.
                    dismissingFromDrag = true
                    onDismiss()
                } else if distance > 64 || (distance > 24 && value.predictedEndTranslation.height > 120) {
                    onExpand?()
                }
            }
            .exclusively(before: TapGesture().onEnded { onDismiss() })
    }
}

extension BookmarkedSection {
    func chapterReader(in folderID: Int64, library: CodeLibraryViewModel) -> LinkedChapterReaderDestination {
        LinkedChapterReaderDestination(sectionID: id, codeVersion: codeVersion,
            codeSectionID: codeSectionID, passages: selectedExcerpts.map {
                NotebookEvidencePassage(exact: $0, prefix: "", suffix: "", start: nil, end: nil)
            }, evidenceFolderID: folderID, sharedLibrary: library)
    }
}

struct ProjectEditableSection<Content: View>: View {
    let title: String
    let accentColor: Color
    @ViewBuilder let content: (Binding<Bool>) -> Content
    @State private var isEditing = false

    var body: some View {
        content($isEditing)
            .background(CodeAppBackdrop(accent: accentColor).ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(isEditing)
            .tint(Color.appChrome)
    }
}

struct ProjectFactsView: View {
    @State private var fetchingProperty = false
    @State private var propertyStatus = ""
    @State private var pendingProperty: BackendProjectPropertyContext?
    @State private var originalProperty: CodeFolder?
    @State private var lookupSession: UUID?
    @State private var changeLot = false

    private func fetchProperty(_ original: CodeFolder, bbl: String?) async {
        guard !fetchingProperty, !isEditing else { return }
        let session = library.privateSessionID
        fetchingProperty = true
        propertyStatus = ""
        defer { fetchingProperty = false }
        do {
            let property: BackendProjectPropertyContext
            if let bbl { property = try await library.refreshProperty(address: original.address, bbl: bbl) }
            else { property = try await library.projectPropertyContext(address: original.address) }
            guard !Task.isCancelled, session == library.privateSessionID, folder == original, !isEditing else { return }
            guard !property.structuredFacts.isEmpty, !property.isPartialImport else {
                propertyStatus = "Incomplete property data. Saved facts were kept."
                return
            }
            lookupSession = session
            originalProperty = original
            pendingProperty = property
        } catch {
            if session == library.privateSessionID { propertyStatus = "Unable to verify the lot. Saved facts were kept." }
        }
    }

    private func propertyChanges(_ original: CodeFolder, _ property: BackendProjectPropertyContext) -> String {
        let imported = original.structuredFacts.filter { $0.source == "nyc-planning" && $0.status == "sourced" }
        let manual = Set(original.structuredFacts.filter { $0.source != "nyc-planning" || $0.status != "sourced" }.map(\.key))
        var lines = [property.normalizedAddress, "BBL " + property.bbl]
        for fact in property.structuredFacts where !manual.contains(fact.key) {
            let prior = imported.first { $0.key == fact.key }?.value
            if prior != fact.value { lines.append("\(fact.label)   \(prior ?? "—") → \(fact.value)") }
        }
        for fact in imported where !property.structuredFacts.contains(where: { $0.key == fact.key }) {
            lines.append("\(fact.label)   \(fact.value) → —")
        }
        lines.append("Manual values will be kept.")
        return lines.joined(separator: "\n")
    }

    private func applyProperty(_ property: BackendProjectPropertyContext) {
        guard let session = lookupSession, let original = originalProperty, folder == original, !isEditing else {
            propertyStatus = "Project changed. Look up the property again."
            return
        }
        let manual = original.structuredFacts.filter { $0.source != "nyc-planning" || $0.status != "sourced" }
        let facts = manual + property.structuredFacts.filter { incoming in !manual.contains { $0.key == incoming.key } }
        let saved = library.updateProjectFacts(folderID: folderID, facts: facts, expectedClientID: original.clientID,
                                               expectedFacts: original.structuredFacts, sessionID: session)
        propertyStatus = saved ? "Property data updated." : "Project changed. Review the latest facts."
    }

    @ViewBuilder private var propertyControls: some View {
        if let folder, !folder.address.isEmpty {
            let bbl = folder.structuredFacts.first { $0.key == "bbl" }?.value
            let date = folder.structuredFacts.filter { $0.source == "nyc-planning" }.compactMap { $0.updatedAt }.max()
            if let bbl {
                Text("BBL " + bbl + " · NYC Planning" + (date.map { " · " + $0.formatted(date: .abbreviated, time: .omitted) } ?? ""))
                    .font(.footnote)
                Text("Existing property. Review for proposed work.").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(bbl == nil ? "Look up address" : "Refresh property data") { Task { await fetchProperty(folder, bbl: bbl) } }
                if bbl != nil {
                    Spacer()
                    Menu { Button("Change matched lot") { changeLot = true } } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("Property options")
                }
                if fetchingProperty { ProgressView() }
            }.disabled(fetchingProperty)
            .confirmationDialog("Look up the project address again?", isPresented: $changeLot, titleVisibility: .visible) {
                Button("Look up address") { Task { await fetchProperty(folder, bbl: nil) } }
            }
            .alert("Review property data", isPresented: Binding(get: { pendingProperty != nil },
                set: { if !$0 { pendingProperty = nil } }), presenting: pendingProperty) { property in
                Button("Apply updates") { applyProperty(property) }
                Button("Cancel", role: .cancel) {}
            } message: { property in
                Text(propertyChanges(folder, property))
            }
            if !propertyStatus.isEmpty { Text(propertyStatus).font(.footnote) }
        }
    }
    let folderID: Int64
    @Binding var isEditing: Bool

    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editingFolder: CodeFolder?
    @State private var editingSessionID: UUID?
    @State private var factsDraft: [ProjectFactDraft] = []
    @State private var initialPins: Set<String> = []
    @State private var pinsDraft: Set<String> = []
    @State private var saveError: String?

    private var folder: CodeFolder? { library.folder(id: folderID) }
    private var editAnimation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.2) }

    private var modeAnimation: Animation? { reduceMotion ? nil : .smooth(duration: 0.34) }

    var initialFactID: String? = nil

    private var recordedFacts: [ProjectStructuredFact] {
        guard let folder else { return [] }
        var facts = folder.structuredFacts
        // Display the same project address as the dashboard and web editor.
        // Retain the imported lot match separately without rewriting its provenance.
        if !folder.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            facts.removeAll { FactPresentation.presentationKey(for: $0) == "address" }
            facts.append(ProjectStructuredFact(id: folder.structuredFacts.first(where: { $0.key == "address" })?.id ?? "project-fact:address", key: "address", label: "Address",
                value: folder.address, status: "stated", source: "", sourceText: "", updatedAt: nil))
        }
        return facts.filter(FactPresentation.hasRecordedValue)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if isEditing {
                        LazyVStack(alignment: .leading, spacing: 0) { factsEditor }
                            .transition(.opacity.combined(with: .offset(y: 8)))
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            propertyControls
                            savedFacts
                        }
                        .transition(.opacity.combined(with: .offset(y: -8)))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, CodeScreenMetrics.screenHorizontalPadding)
                .padding(.top, CodeScreenMetrics.topTitlePadding)
                .padding(.bottom, CodeScreenMetrics.tabBarClearance)
            }
            .task(id: initialFactID) {
                guard let initialFactID else { return }
                await Task.yield()
                proxy.scrollTo(initialFactID, anchor: .center)
            }
        }
        .scrollIndicators(.hidden)
        .codeSoftTopScrollEdges()
        .codeTransparentBottomScrollEdge()
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            if isEditing {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel", action: cancel)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save", action: save).fontWeight(.semibold)
                }
            } else {
                EditToolbarItem(label: "Edit zoning", identifier: "project-zoning-edit",
                                isDisabled: folder == nil, action: beginEditing)
            }
        }
        .onChange(of: library.privateSessionID) { _, _ in resetEditor() }
        .onChange(of: folder?.clientID) { _, _ in resetEditor() }
    }

    @ViewBuilder
    private var savedFacts: some View {
        let facts = recordedFacts
        if facts.isEmpty {
            Text("No facts yet.").font(.subheadline).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                let ordered = FactPresentation.ordered(facts, by: FactPresentation.presentationKey(for:))
                ForEach(Array(ordered.enumerated()), id: \.element.id) { index, fact in
                    let section = FactPresentation.position(FactPresentation.presentationKey(for: fact)).0
                    if index == 0 || FactPresentation.position(FactPresentation.presentationKey(for: ordered[index - 1])).0 != section {
                        factHeading(section)
                    }
                    ProjectStructuredFactRow(fact: fact)
                        .background(fact.id == initialFactID ? Color.accentColor.opacity(0.12) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                        .id(fact.id)
                    if fact.key == "address", let matched = folder?.structuredFacts.first(where: {
                        $0.key == "address" && $0.source == "nyc-planning" && $0.value != fact.value && FactPresentation.hasRecordedValue($0)
                    }) {
                        Text("Matched lot address · \(matched.value)")
                            .font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if index + 1 < ordered.count { Divider() }
                }
                ProjectStructuredFactsSources(facts: facts)
            }
        }
    }

    private func factHeading(_ section: Int) -> some View {
        Text(FactPresentation.sections[section].title)
            .font(.headline)
            .padding(.top, 12)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var factsEditor: some View {
        let ordered = FactPresentation.ordered($factsDraft, by: { $0.wrappedValue.key })
        ForEach(Array(ordered.enumerated()), id: \.element.wrappedValue.id) { index, binding in
            let draft = binding.wrappedValue
            let section = FactPresentation.position(draft.key).0
            if index == 0 || FactPresentation.position(ordered[index - 1].wrappedValue.key).0 != section {
                factHeading(section)
            }
            // An empty multiline field does not report the placeholder's baseline.
            ProjectFactRowLayout(verticalAlignment: draft.value.isEmpty ? .center : .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    pinButton(for: draft)
                    if draft.key == nil {
                        TextField("Fact name", text: binding.label, axis: .vertical)
                            .textFieldStyle(.plain)
                            .accessibilityIdentifier("project-fact-label-\(draft.id)")
                    } else {
                        Text(draft.label)
                    }
                }
            } value: { alignment in
                VStack(alignment: alignment, spacing: 4) {
                    TextField("Add value", text: binding.value,
                              prompt: Text("Add value").foregroundColor(.secondary), axis: .vertical)
                        .textFieldStyle(.plain)
                        .accessibilityLabel(draft.label.isEmpty ? "Fact value" : draft.label)
                        .accessibilityIdentifier("project-fact-value-\(draft.id)")
                    if !draft.value.isEmpty, draft.value == draft.initialValue, let original = draft.original {
                        ProjectStructuredFactStatus(status: original.status)
                    }
                }
            }
            .transition(.opacity)
            if index + 1 < ordered.count { Divider() }
        }
        addFactButton
        if let saveError {
            Text(saveError).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func pinButton(for draft: ProjectFactDraft) -> some View {
        let isPinned = pinsDraft.contains(draft.pinKey)
        return Button {
            if pinsDraft.remove(draft.pinKey) == nil {
                pinsDraft.insert(draft.pinKey)
            }
        } label: {
            Text(Image(systemName: isPinned ? "pin.fill" : "pin"))
                .font(.caption2.weight(.medium))
                .foregroundStyle(isPinned ? Color.primary : Color.secondary)
                .frame(width: 44, height: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(draft.key == nil && FactPresentation.recordedValue(draft.value) == nil)
        .accessibilityLabel("\(isPinned ? "Unpin" : "Pin") \(draft.label.isEmpty ? "fact" : draft.label)")
        .accessibilityAddTraits(isPinned ? .isSelected : [])
        .accessibilityIdentifier("project-fact-pin-\(draft.id)")
        .padding(.vertical, -8) // Let the tap area extend into the row's vertical padding.
    }

    private var addFactButton: some View {
        Button {
            withAnimation(editAnimation) {
                factsDraft.append(ProjectFactDraft(id: UUID().uuidString, label: "", value: ""))
            }
        } label: { Label("Add fact", systemImage: "plus") }
        .font(.subheadline)
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .accessibilityIdentifier("project-fact-add")
    }

    private func beginEditing() {
        guard let folder, library.requireProjectAccess() else { return }
        editingFolder = folder
        editingSessionID = library.privateSessionID
        saveError = nil
        initialPins = library.projectHeaderPins(for: folderID)
            ?? Set(FactPresentation.defaultSummaryFields(values: FactPresentation.summaryValues(for: folder)).map(\.key))
        pinsDraft = initialPins
        let existingKeys = Set(folder.structuredFacts.map(FactPresentation.presentationKey(for:)))
        factsDraft = folder.structuredFacts.map { fact in
            let value = fact.key == "address" && !folder.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? folder.address : (FactPresentation.hasRecordedValue(fact) ? fact.value : "")
            return ProjectFactDraft(id: fact.id, key: FactPresentation.presentationKey(for: fact), label: fact.label,
                                    value: value, original: fact)
        }
        factsDraft += FactPresentation.standardFields.filter { !existingKeys.contains($0.key) }.map { field in
            ProjectFactDraft(id: "project-fact:\(field.key)", key: field.key, label: field.label,
                             value: field.key == "address" ? folder.address : "")
        }
        withAnimation(modeAnimation) { isEditing = true }
    }

    private func save() {
        guard let original = editingFolder, let session = editingSessionID else { return }
        guard library.privateSessionID == session, folder?.clientID == original.clientID else {
            saveError = "This Project is no longer available in this account."
            return
        }
        var facts: [ProjectStructuredFact] = []
        for draft in factsDraft {
            let label = draft.label.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = draft.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if value == draft.initialValue.trimmingCharacters(in: .whitespacesAndNewlines) {
                if let fact = draft.original { facts.append(fact) }
                continue
            }
            if value.isEmpty && draft.key != "address" { continue }
            guard !label.isEmpty else {
                saveError = "Give each fact a name."
                return
            }
            facts.append(ProjectStructuredFact(id: draft.id, key: draft.original?.key ?? draft.pinKey,
                label: label, value: value, status: value.isEmpty ? "unknown" : "stated", source: "manual",
                sourceText: draft.original == nil ? "Entered on iPhone." : "Edited on iPhone.", updatedAt: Date()))
        }
        guard facts == original.structuredFacts || library.updateProjectFacts(folderID: folderID, facts: facts,
            expectedClientID: original.clientID, expectedFacts: original.structuredFacts, sessionID: session) else {
            saveError = library.statusMessage ?? "Your changes could not be saved. Try again."
            return
        }
        if pinsDraft != initialPins {
            var pins = pinsDraft
            for draft in factsDraft where draft.key == nil && pins.remove(draft.pinKey) != nil {
                if let fact = facts.first(where: { $0.id == draft.id }) {
                    pins.insert(FactPresentation.presentationKey(for: fact))
                }
            }
            library.setProjectHeaderPins(pins, for: folderID)
        }
        cancel()
    }

    private func cancel() {
        guard !reduceMotion else { return resetEditor() }
        // Keep text field bindings valid until the outgoing editor is gone.
        withAnimation(modeAnimation, completionCriteria: .removed) {
            isEditing = false
        } completion: {
            if !isEditing { resetEditor() }
        }
    }

    private func resetEditor() {
        isEditing = false
        editingFolder = nil
        editingSessionID = nil
        factsDraft = []
        initialPins = []
        pinsDraft = []
        saveError = nil
    }
}

// UIKit reports appearance after the enclosing project zoom. A tap during that
// zoom can be queued so the card starts its own transition on the settled screen.
private struct ProjectDashboardAppearance: UIViewControllerRepresentable {
    let onAppear: () -> Void

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.onAppear = onAppear
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onAppear = onAppear
    }

    final class Controller: UIViewController {
        var onAppear: (() -> Void)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.viewIfLoaded?.window != nil else { return }
                self.onAppear?()
            }
        }
    }
}

struct ProjectView: View {
    let folderID: Int64
    var dashboardHorizontalInset = CodeScreenMetrics.screenHorizontalPadding
    var navigationPath: Binding<NavigationPath>? = nil

    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var sectionTileNamespace
    @State private var openedSection: ProjectSectionRoute?
    @State private var pendingSection: ProjectSectionRoute?
    @State private var hasPresentedDashboard = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var sortMode: BookmarkSortMode = .codeOrder
    @State private var removedProjectSections: [ProjectEvidenceRemoval] = []
    @State private var removalSessionID: UUID?
    @State private var removalFolderID: Int64?
    @State private var undoFailed = false
    @State private var undoDeadline: ContinuousClock.Instant?
    @State private var isSelecting = false
    @State private var selectedBookmarkRowIDs: Set<String> = []
    @State private var folderEditorTarget: ProjectFolderEditorTarget?
    @State private var pendingExport: BookmarkExportRequest?
    @State private var latestCalculation: String?
    @State private var projectHubSnapshot: ProjectHubSnapshot?
    @State private var projectHubLoadTask: Task<Void, Never>?
    @State private var projectHubError: Error?
    @State private var isProjectHubVisible = false
    @State private var isProjectDescriptionExpanded = false
    @State private var lastProjectHubLoadAt: Date?
    @State private var projectReportPreviewURL: URL?
    @State private var previewManifestID: String?
    @State private var isProjectReportBuilding = false
    @State private var projectReportBuildError: String?
    @State private var collapsedEvidenceGroupIDs: Set<String> = []
    @State private var evidenceSearchQuery = ""
    @State private var isEvidenceSearchPresented = false

    private let contentHorizontalInset: CGFloat = CodeScreenMetrics.screenHorizontalPadding
    private let automaticProjectHubRefreshInterval: TimeInterval = 30
    private var isProjectHubLoading: Bool { projectHubLoadTask != nil }

    private enum DashboardLayout: Hashable {
        case expanded, compact, scrolling
    }

    private struct ProjectSectionRoute: Hashable {
        let section: ProjectOverviewSection
        let layout: DashboardLayout
    }

    private var folder: CodeFolder? {
        library.folder(id: folderID)
    }

    private var isProjectFolder: Bool {
        folder?.folderType == .project
    }

    private var projectBookmarks: [BookmarkedSection] {
        BookmarkSorter.sorted(
            library.bookmarks(inFolder: folderID),
            mode: sortMode,
            title: \.evidenceDisplayTitle,
            codeSectionName: { library.codeSectionName(id: $0) }
        )
    }

    private var visibleProjectBookmarks: [BookmarkedSection] {
        let query = evidenceSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return projectBookmarks.filter { bookmark in
            guard !query.isEmpty else { return true }
            return [
                bookmark.sectionNumber,
                bookmark.displayTitle,
                bookmark.previewText,
                bookmark.chapterTitle,
                bookmark.codeSectionName
            ].contains { $0.lowercased().contains(query) }
        }
    }

    private var accentColor: Color {
        Color(uiColor: PlatformColor(hex: folder?.colorHex ?? CodeFolder.defaultColorHex) ?? library.accentColor())
    }

    private var projectCodeQuestions: [ProjectCodeQuestionRecord] {
        ProjectCodeQuestionRecord.records(
            artifacts: projectHubSnapshot?.foundationArtifacts ?? [],
            researchAnswers: projectHubSnapshot?.researchAnswers ?? []
        )
    }

    var body: some View {
        Group {
            if isProjectFolder {
                projectDashboard
            } else {
                referenceDestination
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("project-folder-root")
        .task(id: "\(library.privateSessionID):\(folder?.clientID ?? "missing"):\(scenePhase == .active)") {
            guard scenePhase == .active else { return }
            await refreshCalculatorSummary()
        }
        .background(CodeAppBackdrop(accent: accentColor).ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: ProjectSectionRoute.self) { route in
            projectCardDestination(route)
        }
        .navigationDestination(item: $openedSection) { route in
            projectCardDestination(route)
        }
        .toolbar {
            if isProjectFolder {
                if #available(iOS 26.0, *) {
                    ProjectPrimaryToolbarItem(title: "Edit project", systemImage: "pencil",
                                              accessibilityID: "project-edit", action: editProject)
                } else {
                    EditToolbarItem(label: "Edit project", identifier: "project-edit", action: editProject)
                }
            }
        }
        .sheet(item: $folderEditorTarget) { target in
            FolderEditorSheet(
                existing: target.folder,
                defaultFolderType: target.folder?.folderType ?? .project,
                onSave: { name, address, description, structuredFacts, colorHex, _ in
                    if let existing = target.folder {
                        library.updateFolder(existing, name: name, address: address, description: description, structuredFacts: structuredFacts, colorHex: colorHex)
                    }
                },
                onDelete: {
                    if let existing = target.folder {
                        library.deleteFolder(id: existing.id)
                        dismiss()
                    }
                }
            )
        }

        .onChange(of: library.privateSessionID) { _, _ in
            latestCalculation = nil
            resetProjectHub()
        }
        .onChange(of: folderID) { _, _ in
            latestCalculation = nil
            resetProjectHub()
        }
        .refreshable {
            library.refreshBookmarks()
            async let calculator: Void = refreshCalculatorSummary()
            await loadProjectHub()
            await calculator
        }
        .onAppear {
            isProjectHubVisible = true
            // Reader and save-sheet mutations already publish bookmark and
            // Project rows optimistically. Avoid re-reading and rebuilding the
            // full Saved library simply because this destination appeared;
            // pull-to-refresh remains the explicit reconciliation path.
            if isProjectFolder {
                library.noteProjectOpened(folderID)
            }
        }
        .onDisappear {
            isProjectHubVisible = false
        }
        .task(id: "\(library.privateSessionID):\(folder?.clientID ?? "missing")") {
            // Returning from a card restarts this task, including interactive pops.
            await refreshProjectHubIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, isProjectHubVisible else { return }
            Task { await refreshProjectHubIfNeeded() }
        }
        .onChange(of: projectBookmarks) { _, _ in
            selectedBookmarkRowIDs = selectedBookmarkRowIDs.intersection(Set(projectBookmarks.map(\.rowID)))
        }
        .onChange(of: visibleProjectBookmarks) { _, visibleBookmarks in
            selectedBookmarkRowIDs = selectedBookmarkRowIDs.intersection(Set(visibleBookmarks.map(\.rowID)))
        }
        .onChange(of: folder?.id) { _, newFolderID in
            finishSelectingEvidence()
            if let newFolderID {
                if isProjectFolder {
                    library.noteProjectOpened(newFolderID)
                }
            } else {
                dismiss()
            }
        }
    }

    private var selectedBookmarks: [BookmarkedSection] {
        visibleProjectBookmarks.filter { selectedBookmarkRowIDs.contains($0.rowID) }
    }

    @ViewBuilder
    private var projectHubStatus: some View {
        if isProjectHubLoading && projectHubSnapshot == nil {
            HStack(spacing: 8) {
                ProgressView()
                    .accessibilityLabel("Loading Project")
            }
            .padding(.vertical, 8)
        }

        if projectHubSnapshot?.loadedFromCache == true ||
            projectHubError.map(NativePrivateCachePolicy.isConnectionFailure(after:)) == true {
            NoInternetRetry { Task { await loadProjectHub() } }
                .disabled(isProjectHubLoading)
        } else if let projectHubError {
            Text(projectHubError.localizedDescription)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.secondary.opacity(0.10))
                )
        }
    }

    @ViewBuilder
    private var projectCodeQuestionSummary: some View {
        projectHubSection(title: "Code Questions", systemImage: "questionmark.bubble") {
            CodeQuestionProjectHubList(
                records: projectCodeQuestions,
                accent: accentColor,
                onOpenReport: { manifestID in
                    buildProjectCodeMemoPDF(manifestID: manifestID)
                }
            )
        }
    }

    private func editProject() {
        if let folder { folderEditorTarget = .edit(folder) }
    }

    @ViewBuilder
    private var projectReportSummary: some View {
        let reports = projectHubSnapshot?.reports ?? []
        VStack(alignment: .leading, spacing: 8) {
            Text(reports.isEmpty ? "No saved versions. Create a report on the web." : "Saved versions · Create and edit reports on the web.")
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(reports) { report in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("REPORT V\(report.reportVersion)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(accentColor)
                        Spacer(minLength: 8)
                        Text(ListTimestamp.date(from: report.createdAt)?.formatted(date: .abbreviated, time: .shortened) ?? "")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(report.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("\(report.itemCount) \(report.itemCount == 1 ? "item" : "items") · \(report.author.displayName)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if let files = report.files, !files.isEmpty {
                        Text(
                            "Stored: " + Array(Set(
                                files.map { $0.format == "ios-pdf" ? "iOS PDF" : "Web PDF" }
                            ))
                                .sorted()
                                .joined(separator: " · ")
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    Button {
                        buildProjectReportPDF(report)
                    } label: {
                        Label(
                            isProjectReportBuilding ? "Opening PDF…" : "Open PDF",
                            systemImage: "doc.richtext"
                        )
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            Capsule(style: .continuous)
                                .fill(accentColor.opacity(0.14))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isProjectReportBuilding)
                    if let url = SavedProjectReportLink(projectID: report.projectID, manifestID: report.id).url {
                        Button("Copy link", systemImage: "link") {
                            UIPasteboard.general.url = url
                            UIAccessibility.post(notification: .announcement, argument: "Link copied for version \(report.reportVersion)")
                        }
                        .font(.footnote.weight(.semibold))
                        .accessibilityIdentifier("reports-copy-version-link")
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(accentColor.opacity(0.08))
                )
            }
            if let projectReportBuildError {
                Text(projectReportBuildError)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func projectHubSection<Content: View>(
        title: String,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
            content()
        }
        .padding(.top, 4)
    }

    private var permitextWebURL: URL? {
        guard let value = PermitextBackendConfiguration.load().apiBaseURLString else {
            return nil
        }
        return URL(string: value)
    }

    private func projectReviewStatus(_ value: String) -> String {
        value.replacingOccurrences(of: "-", with: " ").capitalized
    }

    private func buildProjectReportPDF(_ report: ProjectReportSummary) {
        guard !isProjectReportBuilding else { return }
        isProjectReportBuilding = true
        projectReportBuildError = nil
        Task {
            do {
                previewManifestID = report.id
                projectReportPreviewURL = try await library.projectReportPDF(manifestID: report.id, expectedProjectID: report.projectID)
                await loadProjectHub()
            } catch {
                projectReportBuildError = error.localizedDescription
            }
            isProjectReportBuilding = false
        }
    }

    private func buildProjectCodeMemoPDF(manifestID: String) {
        guard !isProjectReportBuilding else { return }
        isProjectReportBuilding = true
        projectReportBuildError = nil
        Task {
            do {
                previewManifestID = manifestID
                projectReportPreviewURL = try await library.projectReportPDF(manifestID: manifestID, expectedProjectID: library.backendProjectID(for: folderID))
                await loadProjectHub()
            } catch {
                projectReportBuildError = error.localizedDescription
            }
            isProjectReportBuilding = false
        }
    }

    @MainActor
    private func loadProjectHub() async {
        let identity = library.privateRequestIdentity
        guard identity != nil else { projectHubSnapshot = nil; return }
        guard isProjectFolder else {
            projectHubSnapshot = nil
            projectHubError = nil
            return
        }
        if let projectHubLoadTask {
            await projectHubLoadTask.value
            return
        }
        lastProjectHubLoadAt = Date()
        // Keep the in-flight load available to a section pushed from the overview.
        let task = Task {
            defer { if !Task.isCancelled { projectHubLoadTask = nil } }
            do {
                try Task.checkCancellation()
                let snapshot = try await library.projectHubSnapshot(folderID: folderID)
                guard identity == library.privateRequestIdentity, !Task.isCancelled else { return }
                projectHubSnapshot = snapshot
                projectHubError = nil
            } catch {
                guard identity == library.privateRequestIdentity, !Task.isCancelled else { return }
                if NativePrivateCachePolicy.requiresInvalidation(after: error) { projectHubSnapshot = nil }
                projectHubError = error
            }
        }
        projectHubLoadTask = task
        await task.value
    }

    private func resetProjectHub() {
        projectHubLoadTask?.cancel()
        projectHubLoadTask = nil
        isProjectDescriptionExpanded = false
        removedProjectSections = []
        projectReportPreviewURL = nil
        projectHubSnapshot = nil
        projectHubError = nil
        lastProjectHubLoadAt = nil
    }

    @MainActor
    private func refreshProjectHubIfNeeded() async {
        let now = Date()
        if projectHubSnapshot != nil, projectHubError == nil, let lastProjectHubLoadAt,
           now.timeIntervalSince(lastProjectHubLoadAt) < automaticProjectHubRefreshInterval {
            return
        }
        await loadProjectHub()
    }

    private var projectDashboard: some View {
        ViewThatFits(in: .vertical) {
            if !dynamicTypeSize.isAccessibilitySize {
                projectDashboardContent(layout: .expanded)
                projectDashboardContent(layout: .compact)
            }
            GeometryReader { viewport in
                ScrollView {
                    // Wrapped facts can select this layout while leaving room for the cards to grow.
                    projectDashboardContent(layout: .scrolling)
                        .frame(minHeight: viewport.size.height, alignment: .topLeading)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The floating tab bar can cover part of the proposed content area.
        .safeAreaPadding(.bottom, projectDashboardTabBarInset)
        .background {
            ProjectDashboardAppearance(onAppear: dashboardDidAppear)
        }
    }

    private var projectDashboardTabBarInset: CGFloat {
        if #available(iOS 26.0, *) { return 16 }
        return 0
    }

    private func projectDashboardContent(layout: DashboardLayout) -> some View {
        let compact = layout == .compact || (layout == .scrolling && !dynamicTypeSize.isAccessibilitySize)
        return VStack(alignment: .leading, spacing: compact ? 8 : CodeScreenMetrics.contentSpacingBelowTitle) {
            projectHeader
                .fixedSize(horizontal: false, vertical: true)
                .contextMenu {
                    if let resumeKey, let last = UserDefaults.standard.string(forKey: resumeKey),
                       let section = ProjectOverviewSection(rawValue: last) {
                        Button("Continue in \(section.cardLabel.title)", systemImage: "arrow.uturn.forward") {
                            selectSection(ProjectSectionRoute(section: section, layout: layout))
                        }
                    }
                }
            projectDeviceSyncIssue
            projectSectionCards(layout: layout, compact: compact)
        }
        .padding(.horizontal, dashboardHorizontalInset)
        .padding(.top, compact ? 6 : 12)
        .padding(.bottom, compact ? 4 : 12)
    }

    private var projectInk: ProjectTextColors {
        ProjectTextColors(hex: folder?.colorHex ?? CodeFolder.defaultColorHex)
    }

    private var projectHeader: some View {
        let summaryValues = isProjectFolder ? folder.map(FactPresentation.summaryValues(for:)) ?? [:] : [:]
        let defaultFields = FactPresentation.defaultSummaryFields(values: summaryValues)
        let pins = library.projectHeaderPins(for: folderID) ?? Set(defaultFields.map(\.key))
        return VStack(alignment: .leading, spacing: CodeScreenMetrics.sectionSpacingBelowEyebrow) {
            HStack(alignment: .top, spacing: 10) {
                if !isProjectFolder {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 12, height: 12)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(folder?.name ?? (isProjectFolder ? "Project" : "Reference"))
                        .accessibilityIdentifier("project-workspace-name")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if pins.contains("address"), let address = summaryValues["address"] {
                        Text(address)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("project-header-address")
                    }
                }
                Spacer(minLength: 0)
                if !isProjectFolder {
                    Button {
                        if let folder {
                            folderEditorTarget = .edit(folder)
                        }
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: CodeScreenMetrics.toolbarIconPointSize, weight: .semibold))
                            .foregroundStyle(Color.appChrome)
                            .frame(width: CodeScreenMetrics.toolbarButtonSize, height: CodeScreenMetrics.toolbarButtonSize)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit reference")
                }
            }

            if isProjectFolder {
                projectSummary(values: summaryValues, defaultFields: defaultFields, pins: pins)
            }

            if !isProjectFolder,
               let description = folder?.description.trimmingCharacters(in: .whitespacesAndNewlines),
               !description.isEmpty {
                DisclosureGroup("Reference context", isExpanded: $isProjectDescriptionExpanded) {
                    Text(description).font(.subheadline).foregroundStyle(.secondary)
                }
                .tint(.primary)
            }
        }
    }

    @ViewBuilder
    private func projectSummary(values: [String: String], defaultFields: [FactPresentation.Field],
                                pins: Set<String>) -> some View {
        let projectFields: [FactPresentation.Field] = (folder?.structuredFacts ?? []).map {
            (FactPresentation.presentationKey(for: $0), $0.label)
        }
        let fields = defaultFields + FactPresentation.standardFields + projectFields
        var remainingPins = pins.subtracting(["address"])
        let recordedFields = fields.compactMap { field -> (key: String, label: String, value: String)? in
            guard let value = values[field.key], remainingPins.remove(field.key) != nil else { return nil }
            return (key: field.key, label: field.label, value: value)
        }

        if !recordedFields.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .topLeading),
                                     count: dynamicTypeSize.isAccessibilitySize ? 1 : 2),
                      alignment: .leading, spacing: 8) {
                ForEach(recordedFields, id: \.key) { field in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(field.label)
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        Text(field.value)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(field.label)
                    .accessibilityValue(field.value)
                    .accessibilityIdentifier("project-summary-\(field.key)")
                }
            }
        }
    }

    private func projectSectionCards(layout: DashboardLayout, compact: Bool) -> some View {
        let rows: [[ProjectOverviewSection]] = dynamicTypeSize.isAccessibilitySize
            ? ProjectOverviewSection.allCases.map { [$0] }
            : [[.context, .zoning], [.calculator, .reports]]
        return VStack(spacing: compact ? 8 : 10) {
            ForEach(rows, id: \.self) { row in
                HStack(alignment: .top, spacing: 8) {
                    ForEach(row, id: \.self) { section in
                        projectSectionLink(ProjectSectionRoute(section: section, layout: layout), compact: compact)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .tint(Color.appChrome)
    }

    private func refreshCalculatorSummary() async {
        guard isProjectFolder, let folder else { return }
        let owner = library.privateRequestIdentity
        let projectID = library.backendProjectID(for: folderID)
        let key = projectID ?? folder.clientID
        let drafts = try? await ProjectCalculatorDraft.localDrafts(
            accountID: owner?.accountID ?? "local-occupant-load", projectID: key)
        guard !Task.isCancelled, library.privateRequestIdentity == owner else { return }
        let local = drafts?.first
        if let local { latestCalculation = local.title }
        guard owner != nil, let projectID else {
            latestCalculation = local?.title ?? (drafts == nil ? "Drafts unavailable" : "No drafts")
            return
        }
        do {
            let response = try await library.calculations(projectID: projectID)
            guard !Task.isCancelled, library.privateRequestIdentity == owner else { return }
            let synced = ProjectCalculatorDraft.latestSyncedDraft(response, projectID: projectID)
            let newest = [local, synced].compactMap { $0 }.max { $0.updatedAt < $1.updatedAt }
            latestCalculation = newest?.title ?? (drafts == nil ? "Drafts unavailable" : "No drafts")
        } catch {
            guard !Task.isCancelled, library.privateRequestIdentity == owner else { return }
            latestCalculation = local?.title ?? "Synced drafts unavailable"
        }
    }

    private func tileSummary(_ section: ProjectOverviewSection) -> String {
        switch section {
        case .context: return folder?.address.isEmpty == false ? folder?.address ?? "" : "No address"
        case .zoning:
            guard let lot = folder?.structuredFacts.first(where: { $0.key == "bbl" }) else { return "No matched lot" }
            return "BBL " + lot.value + (lot.updatedAt.map { " · " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "")
        case .calculator: return latestCalculation ?? "Loading drafts…"
        case .reports:
            guard let snapshot = projectHubSnapshot else { return isProjectHubLoading ? "Loading…" : "Version history" }
            return snapshot.reports.max(by: { $0.createdAt < $1.createdAt }).map { "V\($0.reportVersion) · \($0.title)" } ?? "No saved versions"
        }
    }

    private func projectSectionLink(_ route: ProjectSectionRoute, compact: Bool) -> some View {
        let label = route.section.cardLabel
        let minimumHeight: CGFloat = dynamicTypeSize.isAccessibilitySize ? 140 : (compact ? 64 : 104)
        let tile = VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: label.systemImage)
                .font(.body.weight(.medium))
                .accessibilityHidden(true)
                Text(label.title).font(.headline)
            }
            Text(tileSummary(route.section)).font(.caption).foregroundStyle(projectInk.secondary).lineLimit(compact ? 1 : 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(projectInk.primary)
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: minimumHeight,
               maxHeight: dynamicTypeSize.isAccessibilitySize ? nil : .infinity, alignment: .topLeading)
        .codeTileSurface(fill: projectTileGradient(for: folder?.colorHex ?? CodeFolder.defaultColorHex))
        // ViewThatFits measures multiple dashboards. Match the copy that received the tap.
        .cardZoomSource(id: route, in: sectionTileNamespace, reduceMotion: reduceMotion)
        return Button { selectSection(route) } label: { tile }
            .accessibilityLabel(label.title)
            .accessibilityValue(tileSummary(route.section))
            .accessibilityIdentifier("project-section-\(route.section.rawValue)")
    }

    private func selectSection(_ route: ProjectSectionRoute) {
        if !hasPresentedDashboard && CardDetailNavigation.supportsZoom(reduceMotion: reduceMotion) {
            pendingSection = route
        } else {
            openSection(route)
        }
    }

    private func dashboardDidAppear() {
        guard !hasPresentedDashboard else { return }
        hasPresentedDashboard = true
        if let route = pendingSection {
            pendingSection = nil
            openSection(route)
        }
    }

    private var resumeKey: String? {
        guard let owner = library.privateRequestIdentity, let folder else { return nil }
        return "last-project-section.\(owner.accountID).\(folder.clientID)"
    }

    private func openSection(_ route: ProjectSectionRoute) {
        if let resumeKey { UserDefaults.standard.set(route.section.rawValue, forKey: resumeKey) }
        if route.section == .reports { lastProjectHubLoadAt = nil }
        CardDetailNavigation.open(reduceMotion: reduceMotion) {
            if let navigationPath {
                navigationPath.wrappedValue.append(route)
            } else {
                openedSection = route
            }
        }
    }

    private func projectCardDestination(_ route: ProjectSectionRoute) -> some View {
        projectSectionDestination(route.section)
            .cardDetailTransition(sourceID: route, in: sectionTileNamespace, reduceMotion: reduceMotion,
                                  usesInteractiveSlideBack: true)
    }

    @ViewBuilder
    private func projectSectionDestination(_ section: ProjectOverviewSection) -> some View {
        switch section {
        case .context:
            ProjectEditableSection(title: "Context", accentColor: accentColor) { isEditing in
                ProjectContextView(folderID: folderID, isEditing: isEditing)
            }
        case .zoning:
            ProjectEditableSection(title: "Zoning", accentColor: accentColor) { isEditing in
                ProjectFactsView(folderID: folderID, isEditing: isEditing)
            }
        case .calculator:
            ProjectCalculatorView(folderID: folderID, accentColor: accentColor)
        case .reports:
            ProjectSectionScreen(title: "Reports", accentColor: accentColor) {
                projectHubStatus
                if projectHubSnapshot != nil || (!isProjectHubLoading && projectHubError == nil) {
                    projectReportSummary
                    if !projectCodeQuestions.isEmpty { projectCodeQuestionSummary }
                }
            }
            .fullScreenCover(
                isPresented: Binding(
                    get: { projectReportPreviewURL != nil },
                    set: { if !$0 { projectReportPreviewURL = nil } }
                )
            ) {
                if let projectReportPreviewURL {
                    ProjectReportPDFPreviewSheet(fileURL: projectReportPreviewURL, manifestID: previewManifestID) {
                        self.projectReportPreviewURL = nil
                    }
                }
            }
            .task { await loadProjectHub() }
            .refreshable { await loadProjectHub() }
        }
    }

    @ViewBuilder
    private var referenceDestination: some View {
        evidenceScreen
            .sheet(item: $pendingExport) { request in
                BookmarkExportPreviewSheet(request: request) {
                    pendingExport = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        library.startBookmarkExport(bookmarks: request.bookmarks, contextLabel: request.contextLabel)
                    }
                }
            }
            .modifier(BookmarkExportModifier(library: library, progressSheet: { exportProgressSheet }))
    }

    private var evidenceScreen: some View {
        ProjectSectionScreen(title: folder?.name ?? "Reference", accentColor: accentColor) {
            projectHeader
            if !projectBookmarks.isEmpty && visibleProjectBookmarks.isEmpty {
                ContentUnavailableView("No matching evidence", systemImage: "bookmark.slash",
                    description: Text("Change the search to see saved evidence."))
            } else if !visibleProjectBookmarks.isEmpty {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if sortMode == .recentlySaved || sortMode == .title {
                        ForEach(Array(visibleProjectBookmarks.enumerated()), id: \.element.rowID) { index, bookmark in
                            projectBookmarkRow(bookmark, number: index + 1, showsSource: true)
                            CodeHairline()
                        }
                    } else {
                        let groups = ProjectEvidenceOrganizer.codeGroups(
                            visibleProjectBookmarks,
                            alphabetizeCodeBooks: sortMode == .codeBook
                        )
                        let visibleItems = groups.filter { !collapsedEvidenceGroupIDs.contains($0.id) }.flatMap(\.items)
                        let numbers = Dictionary(visibleItems.enumerated().map { ($0.element.rowID, $0.offset + 1) },
                                                 uniquingKeysWith: { first, _ in first })
                        ForEach(groups) { group in
                            projectEvidenceGroup(group, numbers: numbers)
                        }
                    }
                }
            }
        }
        .searchable(text: $evidenceSearchQuery, isPresented: $isEvidenceSearchPresented,
                    prompt: "Search saved evidence")
        .navigationBarBackButtonHidden(isSelecting)
        .toolbar {
            if isSelecting {
                ListSelectionToolbar(
                    selectedCount: selectedBookmarks.count,
                    availableCount: visibleProjectBookmarks.count,
                    cancel: finishSelectingEvidence,
                    selectAll: { selectedBookmarkRowIDs = Set(visibleProjectBookmarks.map(\.rowID)) },
                    deselectAll: { selectedBookmarkRowIDs = [] }
                ) {
                    selectedEvidenceActions
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    evidenceActionsMenu
                }
            }
        }
        .safeAreaInset(edge: .bottom) { projectEvidenceUndo }
        .refreshable { library.refreshBookmarks() }
    }

    @ViewBuilder
    private var projectDeviceSyncIssue: some View {
        if let status = library.projectDeviceSyncIssue {
            Label(status, systemImage: "arrow.triangle.2.circlepath")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Device sync: \(status)")
                .accessibilityIdentifier("project-device-sync-status")
        }
    }

    @ViewBuilder
    private var projectEvidenceUndo: some View {
        if !removedProjectSections.isEmpty, let deadline = undoDeadline, ContinuousClock.now < deadline {
            HStack {
                if undoFailed {
                    Text("Could not restore all items. Try Undo again.")
                        .font(.subheadline)
                }
                Spacer()
                Button("Undo") {
                    guard ContinuousClock.now < deadline, removalSessionID == library.privateSessionID, removalFolderID == folderID else {
                        removedProjectSections = []
                        return
                    }
                    removedProjectSections = library.restoreProjectSections(removedProjectSections, toFolder: folderID)
                    undoFailed = !removedProjectSections.isEmpty
                }
                .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
            .task(id: deadline) {
                do { try await ContinuousClock().sleep(until: deadline) } catch { return }
                guard undoDeadline == deadline else { return }
                removedProjectSections = []
            }
        }
    }

    private var evidenceSortPicker: some View {
        Picker("Sort evidence", selection: $sortMode) {
            ForEach(BookmarkSortMode.allCases) { mode in
                Label(mode.label, systemImage: mode.systemImage).tag(mode)
            }
        }
        .pickerStyle(.inline)
    }

    private var evidenceActionsMenu: some View {
        let bookmarks = projectBookmarks
        return Menu {
            Menu("Sort", systemImage: "arrow.up.arrow.down") {
                evidenceSortPicker
            }
            .disabled(bookmarks.isEmpty)
            if !isProjectFolder {
                Button("Export project (\(bookmarks.count))", systemImage: "square.and.arrow.up") {
                    pendingExport = BookmarkExportRequest(
                        bookmarks: bookmarks,
                        contextLabel: folder?.name,
                        scopeLabel: folder?.name ?? "Project"
                    )
                }
                .disabled(bookmarks.isEmpty)
                Button("Select sections", systemImage: "checklist", action: startSelectingEvidence)
                    .disabled(visibleProjectBookmarks.isEmpty)
            }
        } label: {
            ToolbarActionIcon(systemImage: "line.3.horizontal.decrease")
                .foregroundStyle(Color.appChrome)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .accessibilityLabel("Evidence actions")
    }

    @ViewBuilder
    private func projectEvidenceGroup(_ group: ProjectEvidenceCodeGroup, numbers: [String: Int]) -> some View {
        let groupAccent = Color(uiColor: CodeSectionThemeProfile(codeSectionName: group.codeSectionName).accentColor)
        let isCollapsed = collapsedEvidenceGroupIDs.contains(group.id)
        let edition = NativeReaderEditionLabel.label(for: group.codeVersion)
        let year = edition.range(of: #"\b(?:19|20)\d{2}\b"#, options: .regularExpression).map { String(edition[$0]) }
        let title = year.flatMap { group.displayTitle.contains($0) ? nil : "\(group.displayTitle) · \($0)" } ?? group.displayTitle

        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isCollapsed {
                        collapsedEvidenceGroupIDs.remove(group.id)
                    } else {
                        collapsedEvidenceGroupIDs.insert(group.id)
                    }
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(title)
                        .font(CodeTypography.sectionLabel)
                        .foregroundStyle(groupAccent)
                        .textCase(.uppercase)
                        .tracking(0.2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 12)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(groupAccent)
                        .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")

            if !isCollapsed {
                ForEach(group.chapters) { chapter in
                    Text(chapter.displayTitle)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(groupAccent)
                        .textCase(.uppercase)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 24)
                        .padding(.bottom, 8)

                    ForEach(chapter.items, id: \.rowID) { bookmark in
                        projectBookmarkRow(bookmark, number: numbers[bookmark.rowID])
                        CodeHairline()
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.top, 28)
    }

    @ViewBuilder
    private var exportProgressSheet: some View {
        if case let .building(progress, sectionTitle) = library.exportState {
            VStack(spacing: 20) {
                ExportProgressLine(progress: progress)
                    .padding(.horizontal, 24)

                VStack(spacing: 4) {
                    Text("Building PDF")
                        .font(.headline)
                    Text(sectionTitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Button(role: .cancel) {
                    library.cancelBookmarkExport()
                } label: {
                    Text("Cancel")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 24)
            }
            .padding(.vertical, 32)
            .presentationDetents([.height(220)])
            .interactiveDismissDisabled()
        }
    }

    @ViewBuilder
    private var selectedEvidenceActions: some View {
        if !isProjectFolder {
            Button {
                pendingExport = BookmarkExportRequest(
                    bookmarks: selectedBookmarks,
                    contextLabel: folder?.name,
                    scopeLabel: "Selected in \(folder?.name ?? "Project")"
                )
            } label: {
                ToolbarActionIcon(systemImage: "square.and.arrow.up")
            }
            .accessibilityLabel("Export selected passages")
        }
        Button {
            removeProjectEvidence(selectedBookmarks)
            finishSelectingEvidence()
        } label: {
            ToolbarActionIcon(systemImage: "trash")
                .foregroundStyle(Color.appChrome)
        }
        .accessibilityLabel("Remove from project")
        .disabled(selectedBookmarks.isEmpty)
    }

    private func removeProjectEvidence(_ sections: [BookmarkedSection]) {
        if removalSessionID != library.privateSessionID || removalFolderID != folderID { removedProjectSections = [] }
        removalSessionID = library.privateSessionID
        removalFolderID = folderID
        let removed = library.removeSections(sections, fromFolder: folderID)
        guard !removed.isEmpty else { return }
        removedProjectSections = removed
        undoDeadline = .now.advanced(by: .seconds(10))
        undoFailed = false
    }

    private func startSelectingEvidence() {
        ListSelectionMotion.run(reduceMotion: reduceMotion) { isSelecting = true }
    }

    private func finishSelectingEvidence() {
        guard isSelecting else { return }
        ListSelectionMotion.run(reduceMotion: reduceMotion) {
            isSelecting = false
            selectedBookmarkRowIDs.removeAll()
        }
    }

    @ViewBuilder
    private func projectBookmarkRow(_ bookmark: BookmarkedSection, number: Int?, showsSource: Bool = false) -> some View {
        let isSelected = selectedBookmarkRowIDs.contains(bookmark.rowID)
        let label = projectBookmarkContent(bookmark, number: number, showsSource: showsSource).contentShape(Rectangle())
        Group {
            if isSelecting {
                Button { toggleSelection(bookmark.rowID) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        ListSelectionIndicator(isSelected: isSelected)
                        label
                    }
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            } else {
                NavigationLink {
                    ReaderView(sectionID: bookmark.id, codeVersion: bookmark.codeVersion, codeSectionID: bookmark.codeSectionID,
                        selectedExcerpts: bookmark.selectedExcerpts)
                } label: { label }
            }
        }
        .buttonStyle(ProjectEvidenceRowButtonStyle())
        .accessibilityIdentifier("project-bookmark-\(bookmark.rowID)")
        .padding(.vertical, CodeScreenMetrics.rowVerticalPadding)
    }

    private func projectBookmarkContent(_ bookmark: BookmarkedSection, number: Int?, showsSource: Bool) -> some View {
        let bookmarkAccent = bookmark.codeSectionName.isEmpty
            ? Color(uiColor: library.accentColor(for: bookmark.codeSectionID))
            : Color(uiColor: CodeSectionThemeProfile(codeSectionName: bookmark.codeSectionName).accentColor)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let number { Text("\(number).").monospacedDigit() }
                Text(bookmark.sectionNumber)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            Text(bookmark.evidenceDisplayTitle)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
            if showsSource {
                let codeName = bookmark.codeSectionName.isEmpty
                    ? library.codeSectionName(id: bookmark.codeSectionID)
                    : bookmark.codeSectionName
                let source = ProjectEvidenceOrganizer.displayTitle(codeVersion: bookmark.codeVersion, codeSectionName: codeName)
                let edition = NativeReaderEditionLabel.label(for: bookmark.codeVersion)
                Text(source.localizedCaseInsensitiveContains(edition) ? source : "\(source) · \(edition)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(bookmarkAccent)
            }
            let preview = bookmark.selectedExcerpts.last ?? bookmark.nonRepeatingPreviewText
            if bookmark.includesWholeSection {
                Text("Whole section and saved passages")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !preview.isEmpty {
                Text(preview)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggleSelection(_ rowID: String) {
        if selectedBookmarkRowIDs.contains(rowID) {
            selectedBookmarkRowIDs.remove(rowID)
        } else {
            selectedBookmarkRowIDs.insert(rowID)
        }
    }
}

private struct ExportProgressLine: View {
    let progress: Double

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(Color.appChrome)
                .frame(
                    width: max(0, proxy.size.width * min(max(progress, 0), 1)),
                    height: 5
                )
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Export progress")
        .accessibilityValue("\(Int((min(max(progress, 0), 1) * 100).rounded())) percent")
    }
}

private enum ProjectFolderEditorTarget: Identifiable {
    case edit(CodeFolder)

    var id: String {
        switch self {
        case .edit(let folder): return "edit-\(folder.id)"
        }
    }

    var folder: CodeFolder? {
        if case .edit(let folder) = self { return folder }
        return nil
    }
}

#if DEBUG
#Preview("Bookmarks") {
    BookmarksView()
        .environmentObject(CodeLibraryViewModel.preview())
        .preferredColorScheme(.light)
}

#Preview("Project") {
    ProjectView(folderID: 1)
        .environmentObject(CodeLibraryViewModel.preview())
        .preferredColorScheme(.light)
}
#endif

private struct ProjectTextColors {
    let hex: String

    var primary: Color { foreground(secondary: false) }
    var secondary: Color { foreground(secondary: true) }

    private func foreground(secondary: Bool) -> Color {
        let tint = PlatformColor(hex: hex) ?? .systemBlue
        return Color(uiColor: UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
            tint.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: nil)
            let rgb = SIMD3<Double>(Double(r), Double(g), Double(b))
            let ink = Self.components(rgb, dark: dark, secondary: secondary,
                                      increasedContrast: traits.accessibilityContrast == .high)
            return UIColor(red: ink.x, green: ink.y, blue: ink.z, alpha: 1)
        })
    }

    // The solid end of the gradient has the least contrast with tinted lettering.
    static func components(_ tint: SIMD3<Double>, dark: Bool, secondary: Bool,
                           increasedContrast: Bool) -> SIMD3<Double> {
        func luminance(_ rgb: SIMD3<Double>) -> Double {
            func linear(_ c: Double) -> Double {
                c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb.x) + 0.7152 * linear(rgb.y) + 0.0722 * linear(rgb.z)
        }
        let base = SIMD3<Double>(repeating: dark ? 1 : 0)
        let surface = SIMD3<Double>(repeating: dark ? 0 : 1)
        let background = luminance(tint * projectTintWeight + surface * (1 - projectTintWeight))
        let minimum = increasedContrast ? 7.0 : (secondary ? 4.8 : 6.0)
        var weight = secondary ? 0.55 : 0.28
        while weight > 0 {
            let color = base + (tint - base) * weight
            let text = luminance(color)
            if (max(text, background) + 0.05) / (min(text, background) + 0.05) >= minimum {
                return color
            }
            weight -= 0.04
        }
        return base
    }
}

private let projectTintWeight = 0.49

private func projectTileGradient(for hex: String) -> LinearGradient {
    tileGradient(projectTileBackgroundColor(for: hex, colorWeight: projectTintWeight))
}

private func projectTileBackgroundColor(for hex: String, colorWeight: CGFloat = 0.42) -> Color {
    let project = PlatformColor(hex: hex) ?? .systemBlue
    return Color(uiColor: UIColor { traits in
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        project.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let surface: CGFloat = traits.userInterfaceStyle == .dark ? 0 : 1
        return UIColor(
            red: red * colorWeight + surface * (1 - colorWeight),
            green: green * colorWeight + surface * (1 - colorWeight),
            blue: blue * colorWeight + surface * (1 - colorWeight),
            alpha: 1
        )
    })
}


private struct ProjectArrival: ViewModifier {
    let staged: Bool
    let direction: CGSize
    var delay: Double = 0

    init(staged: Bool, direction: CGSize) {
        self.staged = staged
        self.direction = direction
    }

    init(staged: Bool, index: Int, columns: Int) {
        self.staged = staged
        let row = index / columns
        direction = CGSize(width: index.isMultiple(of: 2) ? -320 : 320,
                           height: row == 0 ? -250 : (row == 1 ? -25 : 380))
        delay = min(Double(row), 3) * 0.032
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(staged ? 1.38 : 1)
            .offset(staged ? direction : .zero)
            .animation(.timingCurve(0.16, 0.78, 0.28, 1, duration: 0.48).delay(0.14 + delay), value: staged)
            .opacity(staged ? 0 : 1)
            .animation(.easeOut(duration: 0.13).delay(0.14 + delay), value: staged)
    }
}
