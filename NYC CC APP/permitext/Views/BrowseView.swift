import SwiftUI
import os.signpost
import UIKit

enum ReaderCodeMenuSectionTitle {
    static let construction2022 = "2022 Construction Codes"
    static let construction2014 = "2014 Construction Codes (Historical)"
    static let codes2025 = "2025 Codes"
    static let existingAndHistorical = "Existing and Historical Building Codes"
    static let fireAndHousing = "Fire and Housing"
    static let administrative = "Administrative Code"
    static let localLaws = "Local Laws"
    static let landUseAndZoning = "Land Use and Zoning"
}

enum ReaderCodePickerIdentity {
    static func normalizedName(_ value: String) -> String {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch name {
        case "administrative provisions", "general administrative provisions", "general administrative code":
            return "general administrative code"
        default:
            return name
        }
    }

    static func abbreviation(for value: String) -> String {
        let name = normalizedName(value)
        let profile = CodeSectionThemeProfile(codeSectionName: name)
        if profile != .building || name.contains("building code"),
           let prefix = CodeSectionThemeProfile.notebookReferenceProfiles.first(where: { $0.value == profile })?.key {
            return prefix.uppercased()
        }
        let words = name.split { !$0.isLetter && !$0.isNumber }
        return words.count > 1 ? String(words.compactMap(\.first)).uppercased() : String(value.prefix(4))
    }
}

struct BrowseView: View {
    var browserContext: BrowserContextID = .primary
    var openAccount: (() -> Void)? = nil

    @EnvironmentObject private var library: CodeLibraryViewModel
    @Environment(\.isBrowserTabActive) private var isBrowserTabActive
    @Environment(\.readerDefinitionCard) private var readerDefinitionCard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var chapterTileNamespace
    @State private var showsCodeSources = false
    @State private var showsReaderCodeLibrary = false
    @State private var showsPickerCodeSources = false
    @State private var browseHeading: ReaderBrowseHeading = .chapters
    @State private var openedChapter: ChapterOpening?
    @State private var handoffInitialSection: CodeSectionSummary?
    @ObservedObject private var readerHandoff = NativeReaderHandoff.shared
    @State private var preparedNativeOpening: NativeReaderPreparedOpening?
    @State private var preparingChapter: CodeChapter?
    @State private var preparationTask: Task<Void, Never>?
    @State private var preparationTimeoutTask: Task<Void, Never>?
    @State private var preparationGeneration = UUID()
    @State private var preparationSource: String?
    @State private var preparationError: String?
    @State private var failedChapter: CodeChapter?
    @State private var browseCodeSectionID: Int64?
    @State private var hasSeededBrowseSection = false
    @State private var pendingReaderCodeSectionName: String?
    private let tabBarClearance = CodeScreenMetrics.tabBarClearance

    private struct ReadingStop {
        let chapter: CodeChapter
        let section: CodeSectionSummary?
        let position: BrowserContextID.ChapterReadingPosition?
        let version: String
    }
    @State private var readingStops: [ReadingStop] = []
    @State private var restoringStop = false

    private struct ChapterOpening: Hashable {
        // Reopening a different passage in the same chapter needs a fresh destination.
        let id = UUID()
        let chapter: CodeChapter
        let opensAtChapterTop: Bool
        let opensFromTile: Bool
    }

    private var accentColor: Color {
        Color(uiColor: library.accentColor(for: activeCodeSectionID))
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.availableVersions.isEmpty && library.isInitialContentLoaded {
                    CodeEmptyStateCard(
                        title: "No Code Content",
                        systemImage: "books.vertical",
                        description: library.statusMessage ?? "Bundle authored content or generated code data to begin browsing.",
                        accent: accentColor
                    )
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if library.availableVersions.isEmpty {
                    // Content is still loading — show nothing rather than flashing
                    // an empty-state card for the ~20 ms the async load takes.
                    Color.clear
                } else {
                    browseContent
                }
            }
            .background(CodeAppBackdrop(accent: accentColor).ignoresSafeArea())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(library.availableVersions.isEmpty ? .hidden : .visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                CodeMainScreenToolbarTitle(title: browseHeading.rawValue, alignment: .center)
                if let openAccount {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: openAccount) {
                            ToolbarActionIcon(systemImage: "person.crop.circle")
                                .foregroundStyle(Color.appChrome)
                        }
                        .accessibilityLabel("Open Account")
                    }
                }
            }
            .navigationDestination(item: $openedChapter) { opening in
                let owner = library.codeSourceSettingsLibrary
                let returning = !readingStops.isEmpty || owner.previousVisit?.destination == (browserContext == .primary ? AppTab.browse : .browseSecondary)
                chapterDestination(opening)
                    .id(opening.id)
                    .navigationBarBackButtonHidden(returning)
                    .toolbar {
                        if !readingStops.isEmpty {
                            ToolbarItem(placement: .topBarLeading) {
                                Button { Task { await restoreReadingStop() } } label: {
                                    ToolbarActionIcon(systemImage: "chevron.left")
                                }
                                .disabled(restoringStop)
                                .accessibilityLabel("Back to previous chapter")
                            }
                        } else if returning {
                            ToolbarItem(placement: .topBarLeading) { WorkspaceBackButton(library: owner) }
                        }
                    }
                    .workspaceBackSwipe(owner, enabled: returning && isBrowserTabActive) {
                        if readingStops.isEmpty { return true }
                        await restoreReadingStop()
                        return false
                    }
                    .cardDetailTransition(sourceID: opening.opensFromTile ? opening.chapter.id : nil,
                                          in: chapterTileNamespace, reduceMotion: reduceMotion,
                                          isBackSwipeEnabled: isBrowserTabActive && !returning)
            }
        }
        .preference(key: ReaderSessionSummaryKey.self, value: [browserContext: ReaderSessionSummary(
            source: selectedCodeSectionName + " · " + selectedVersionName,
            versionFileName: hasSeededBrowseSection && library.isInitialContentLoaded ? library.selectedVersionFileName : nil,
            codeSectionID: activeCodeSectionID
        )])
        .onPreferenceChange(ReaderBrowseHeadingPreferenceKey.self) { boundaries in
            let heading = ReaderBrowseHeaderSelection.heading(at: boundaries)
            if heading != browseHeading { browseHeading = heading }
        }
        .sheet(isPresented: $showsCodeSources) {
            SettingsView(initialSection: .sources)
                .environmentObject(library.codeSourceSettingsLibrary)
        }
        .sheet(isPresented: $showsReaderCodeLibrary) {
            NavigationStack {
                List { readerCodeLibraryChoices }
                    .navigationTitle("Code Library")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showsReaderCodeLibrary = false }
                                .accessibilityIdentifier("reader-code-library-close")
                        }
                    }
            }
            .sheet(isPresented: $showsPickerCodeSources) {
                SettingsView(initialSection: .sources)
                    .environmentObject(library.codeSourceSettingsLibrary)
            }
        }
        .onAppear {
            seedBrowseSectionIfNeeded()
        }
        .task(id: "\(readerHandoff.requests[browserContext]?.id.uuidString ?? "none"):\(isBrowserTabActive)") {
            guard isBrowserTabActive else { return }
            if let request = readerHandoff.requests[browserContext] {
                await acceptReaderHandoff(request)
            } else {
                seedBrowseSectionIfNeeded()
            }
        }
        .task(id: chapterWarmupScope) {
            guard canResumeChapterWarmups else { return }
            // Let the return-to-cards transition settle. Changing category,
            // edition, tab, search state or navigation cancels this delay.
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard !Task.isCancelled, canResumeChapterWarmups else { return }
            library.prewarmCodeSectionForBrowsing(id: activeCodeSectionID)
        }
        .onChange(of: openedChapter) { _, chapter in
            if chapter == nil { preparedNativeOpening = nil; readingStops.removeAll() }
            if isBrowserTabActive { readerDefinitionCard?.dismiss() }
        }
        .onChange(of: readerHandoff.reselections[browserContext]) { _, request in
            guard request != nil, isBrowserTabActive else { return }
            cancelChapterPreparation()
            readerHandoff.cancel(in: browserContext)
            library.codeSourceSettingsLibrary.endVisits()
            if openedChapter != nil {
                withAnimation { openedChapter = nil }
            } else {
                showsReaderCodeLibrary = true
            }
        }
        .onChange(of: chapterPreparationScope) { _, scope in
            if let preparationSource, preparationSource != scope { cancelChapterPreparation() }
        }
        .onChange(of: isBrowserTabActive) { _, active in
            if !active { cancelChapterPreparation() }
        }
        .onDisappear { cancelChapterPreparation() }
        .onChange(of: library.activeCodeSourceRevision) { _, _ in
            cancelChapterPreparation()
            // Preserve the displayed source and any open Reader. Disabled sources
            // simply have no ordinary Browse tiles until explicitly re-enabled.
        }
        .onChange(of: library.codeSections) { _, _ in
            resolvePendingReaderCodeSelection()
        }
        .onChange(of: library.selectedVersionFileName) { _, _ in
            resolvePendingReaderCodeSelection()
            seedBrowseSectionIfNeeded()
        }
        .onChange(of: library.isInitialContentLoaded) { _, isLoaded in
            guard isLoaded else { return }
            resolvePendingReaderCodeSelection()
            seedBrowseSectionIfNeeded()
        }
    }

    private var selectedBrowseSourceIsDisabled: Bool {
        guard library.activeCodeSources != nil else { return false }
        if let selected = activeCodeSectionID {
            return !library.enabledBrowseCodeSections.contains(where: { $0.id == selected })
        }
        return !library.codeSections.isEmpty && library.enabledBrowseCodeSections.isEmpty
    }

    private var browseContent: some View {
        let sourceID = activeCodeSectionID
        let chapters = canBrowseSelectedSource ? library.browseChapters(for: sourceID) : []

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let preparationError {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(preparationError).font(.callout).foregroundStyle(.secondary)
                        if let failedChapter {
                            Button("Retry opening chapter") { prepareAndOpenChapter(failedChapter, fromTile: false) }
                        }
                    }
                    .padding(.horizontal, CodeScreenMetrics.screenHorizontalPadding)
                    .accessibilityIdentifier("reader-chapter-opening-error")
                }

                if chapters.isEmpty {
                    CodeEmptyStateCard(
                        title: library.activeCodeSources == nil ? "Code Sources Unavailable" : (selectedBrowseSourceIsDisabled ? "Code Source Turned Off" : "No Chapters"),
                        systemImage: "text.book.closed",
                        description: library.activeCodeSources == nil
                            ? "Your code source preferences could not be read. Review them in Settings."
                            : (selectedBrowseSourceIsDisabled
                                ? "Enable this source in Settings to browse its chapters. Your saved passages and open Readers are preserved."
                                : "The selected code section does not have any chapters yet."),
                        accent: accentColor
                    )
                    .padding(.horizontal, CodeScreenMetrics.screenHorizontalPadding)
                    if selectedBrowseSourceIsDisabled || library.activeCodeSources == nil {
                        Button("Manage code sources") { showsCodeSources = true }
                            .buttonStyle(.bordered)
                            .padding(.horizontal, CodeScreenMetrics.screenHorizontalPadding)
                            .accessibilityIdentifier("browse-manage-code-sources")
                    }
                } else {
                    let chapterItems = chapters.filter { !isAppendix($0) }
                    let appendices = visibleAppendixItems(from: chapters)
                    if !chapterItems.isEmpty { chapterGrid(chapterItems, kind: .chapter, order: 0) }
                    if !appendices.isEmpty { chapterGrid(appendices, kind: .appendix, order: 1) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .coordinateSpace(name: "browseScroll")
        .contentMargins(.top, ReaderBrowseHeaderSelection.cardTopInset, for: .scrollContent)
        .contentMargins(.bottom, tabBarClearance, for: .scrollContent)
        .scrollIndicators(.hidden)
        .codeNavigationTopScrollEdge()
        .accessibilityElement(children: .contain)
        .accessibilityHidden(!isBrowserTabActive)
        .accessibilityIdentifier("reader-chapter-browser-\(browserContext.rawValue)")
    }

    private func chapterGrid(_ chapters: [CodeChapter], kind: ChapterTileKind, order: Int) -> some View {
        let isAppendix = kind == .appendix
        let headingSpacing: CGFloat = 12
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return VStack(alignment: .leading, spacing: headingSpacing) {
            if isAppendix {
                ReaderAppendixSectionHeading(cardSpacing: headingSpacing)
            }
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(chapters) { chapter in
                    chapterOpeningButton(chapter, kind: kind)
                }
            }
            .background {
                headingBoundary(isAppendix ? .appendix : .chapters, order: order)
            }
        }
        .padding(.horizontal, CodeScreenMetrics.screenHorizontalPadding)
    }

    private var canResumeChapterWarmups: Bool {
        isBrowserTabActive && hasSeededBrowseSection && library.isInitialContentLoaded
            && canBrowseSelectedSource && !library.isSearchInProgress && openedChapter == nil && preparingChapter == nil
    }

    private var chapterWarmupScope: String {
        "\(chapterPreparationScope)|\(canResumeChapterWarmups)"
    }

    private var chapterPreparationScope: String {
        "\(library.selectedVersionFileName)|\(activeCodeSectionID.map(String.init) ?? "none")|\(library.signedInAccount?.appUserID ?? "guest")|\(library.activeCodeSourceRevision.uuidString)"
    }

    private func chapterOpeningButton(_ chapter: CodeChapter, kind: ChapterTileKind) -> some View {
        Button { prepareAndOpenChapter(chapter) } label: {
            ChapterTile(chapter: chapter, palette: tilePalette(for: chapter), kind: kind)
                .cardZoomSource(id: chapter.id, in: chapterTileNamespace, reduceMotion: reduceMotion)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Start at Beginning", systemImage: "arrow.counterclockwise") {
                clearChapterReadingPosition(for: chapter.id)
                prepareAndOpenChapter(chapter)
            }
        }
        .onAppear { library.prewarmChapterForBrowsing(chapter) }
    }

    private func cancelChapterPreparation() {
        guard preparationTask != nil || preparationTimeoutTask != nil || preparationError != nil else { return }
        preparationGeneration = UUID()
        preparationTask?.cancel()
        preparationTask = nil
        preparationTimeoutTask?.cancel()
        preparationTimeoutTask = nil
        preparingChapter = nil
        preparationSource = nil
        preparationError = nil
        failedChapter = nil
    }

    private func prepareAndOpenChapter(_ chapter: CodeChapter, fromTile: Bool = true) {
        guard library.isChapterEnabledForBrowsing(chapter) else { return }
        readerHandoff.cancel(in: browserContext)
        handoffInitialSection = nil
        cancelChapterPreparation()
        #if PERMITEXT_LOCAL_PERFORMANCE
        LocalPerformanceRecorder.record(.chapterOpenRequested)
        #endif
        os_signpost(.event, log: AppSignpost.reader, name: "chapterOpenRequested")
        let generation = preparationGeneration
        let source = chapterPreparationScope
        let hasSavedPosition = BrowserContextID.hasChapterPosition(for: chapter.id, context: browserContext)
        preparationSource = source
        preparingChapter = chapter
        preparationTimeoutTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard preparationGeneration == generation, preparingChapter?.id == chapter.id else { return }
            preparationTask?.cancel()
            preparationTask = nil
            preparationGeneration = UUID()
            preparingChapter = nil
            preparationError = "This chapter is taking longer to open. Your code selection is still here."
            failedChapter = chapter
        }
        preparationTask = Task { @MainActor in
            do {
                let opening = try await library.prepareChapterForOpening(chapter)
                guard !Task.isCancelled, preparationGeneration == generation,
                      chapterPreparationScope == source, isBrowserTabActive else { return }
                preparationTimeoutTask?.cancel()
                preparationTimeoutTask = nil
                preparationTask = nil
                preparingChapter = nil
                preparationSource = nil
                #if PERMITEXT_LOCAL_PERFORMANCE
                LocalPerformanceRecorder.record(.chapterDestinationPrepared)
                #endif
                os_signpost(.event, log: AppSignpost.reader, name: "chapterDestinationPrepared")
                preparedNativeOpening = opening
                CardDetailNavigation.open(fromTile: fromTile, reduceMotion: reduceMotion) {
                    openedChapter = ChapterOpening(chapter: chapter, opensAtChapterTop: !hasSavedPosition,
                                                   opensFromTile: fromTile)
                }
            } catch is CancellationError {
                return
            } catch {
                guard preparationGeneration == generation, chapterPreparationScope == source else { return }
                preparationTimeoutTask?.cancel()
                preparationTimeoutTask = nil
                preparationTask = nil
                preparingChapter = nil
                preparationSource = nil
                preparationError = error.localizedDescription
                failedChapter = chapter
            }
        }
    }

    @ViewBuilder
    private func chapterDestination(_ opening: ChapterOpening) -> some View {
        let chapter = opening.chapter
        let sectionID = rememberedSectionBinding(for: chapter.id)
        let nativeBlockID = rememberedNativeBlockBinding(for: chapter.id)
        let nativeViewport = BrowserContextID.chapterPositionBinding(for: chapter.id, context: browserContext, \.nativeViewport)
        let anchorID = rememberedAnchorBinding(for: chapter.id)
        let scrollOffset = rememberedScrollOffsetBinding(for: chapter.id)
        if let initialSection = handoffInitialSection ?? library.firstSection(for: chapter) {
            ChapterHTMLReaderView(
                chapter: chapter,
                initialSection: initialSection,
                opensAtChapterTop: opening.opensAtChapterTop,
                rememberedNativeSectionID: sectionID,
                rememberedNativeBlockID: nativeBlockID,
                rememberedNativeViewport: nativeViewport,
                rememberedAnchorID: anchorID,
                rememberedScrollOffset: scrollOffset,
                preparedNativeOpening: preparedNativeOpening
            )
        } else {
            ChapterLaunchView(
                chapter: chapter,
                opensAtChapterTop: opening.opensAtChapterTop,
                rememberedSectionID: sectionID,
                rememberedNativeBlockID: nativeBlockID,
                rememberedNativeViewport: nativeViewport,
                rememberedAnchorID: anchorID,
                rememberedScrollOffset: scrollOffset
            )
        }
    }

    private func clearChapterReadingPosition(for chapterID: Int64) {
        BrowserContextID.clearChapterPosition(for: chapterID, context: browserContext)
    }

    private func headingBoundary(_ heading: ReaderBrowseHeading, order: Int) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: ReaderBrowseHeadingPreferenceKey.self,
                value: [ReaderBrowseHeadingBoundary(
                    order: order,
                    heading: heading,
                    cardTop: proxy.frame(in: .named("browseScroll")).minY
                )]
            )
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var readerCodeLibraryChoices: some View {
        readerCodePickerSection(ReaderCodeMenuSectionTitle.construction2022,
            choices: constructionCodeSectionNames.map {
                ReaderCodePickerChoice(version: constructionCodeVersion, name: $0)
            })
        readerCodePickerSection(ReaderCodeMenuSectionTitle.construction2014,
            choices: constructionCodeSectionNames.map {
                ReaderCodePickerChoice(version: historicalConstructionCodeVersion, name: $0)
            })
        readerCodePickerSection(ReaderCodeMenuSectionTitle.codes2025, choices: [
            ReaderCodePickerChoice(version: specialtyCodeVersion, name: "2025 Energy Conservation Code"),
            ReaderCodePickerChoice(version: specialtyCodeVersion, name: "2025 Electrical Code — NYC Amendments")
        ])
        readerCodePickerSection(ReaderCodeMenuSectionTitle.existingAndHistorical, choices: [
            ReaderCodePickerChoice(version: existingBuildingCodeVersion, name: "Existing Building Code"),
            ReaderCodePickerChoice(version: enactedAdministrativeCodeVersion, name: "1968 Building Code")
        ])
        readerCodePickerSection(ReaderCodeMenuSectionTitle.fireAndHousing, choices: [
            ReaderCodePickerChoice(version: enactedAdministrativeCodeVersion, name: "Fire Code"),
            ReaderCodePickerChoice(version: enactedAdministrativeCodeVersion, name: "Housing Maintenance Code")
        ])
        readerCodePickerSection(ReaderCodeMenuSectionTitle.administrative,
            choices: enactedAdministrativeCodeSectionNames.map {
                ReaderCodePickerChoice(version: enactedAdministrativeCodeVersion, name: $0)
            })
        readerCodePickerSection(ReaderCodeMenuSectionTitle.localLaws, choices: [
            ReaderCodePickerChoice(version: enactedAdministrativeCodeVersion, name: "Construction-Related Local Laws")
        ])
        readerCodePickerSection(ReaderCodeMenuSectionTitle.landUseAndZoning, choices: [
            ReaderCodePickerChoice(version: zoningResolutionVersion, name: "Zoning Resolution")
        ])
        Section {
            Button("Manage code sources…", systemImage: "slider.horizontal.3") {
                if showsReaderCodeLibrary { showsPickerCodeSources = true }
                else { showsCodeSources = true }
            }
            .accessibilityIdentifier("reader-manage-code-sources")
        }
    }

    private var constructionCodeSectionNames: [String] {
        [
            "Building Code",
            "General Administrative Code",
            "Plumbing Code",
            "Mechanical Code",
            "Fuel Gas Code"
        ]
    }

    private struct ReaderCodePickerChoice {
        let version: BundledCodeVersion?
        let name: String
    }

    @ViewBuilder
    private func readerCodePickerSection(_ title: String, choices: [ReaderCodePickerChoice]) -> some View {
        let enabled = choices.filter {
            library.isBrowseSourceEnabled(version: $0.version, categoryName: $0.name)
        }
        if !enabled.isEmpty {
            Section(title) {
                ForEach(enabled, id: \.name) { choice in
                    readerCodePickerButton(version: choice.version, codeSectionName: choice.name)
                }
            }
        }
    }

    private var constructionCodeVersion: BundledCodeVersion? {
        library.availableVersions.first { version in
            UserContentSyncCodeVersion.server(version.codeVersion) ==
                UserContentSyncCodeVersion.canonicalNYC2022
        }
    }

    private var historicalConstructionCodeVersion: BundledCodeVersion? {
        library.availableVersions.first { version in
            UserContentSyncCodeVersion.server(version.codeVersion) ==
                UserContentSyncCodeVersion.canonicalNYC2014
        }
    }

    private var existingBuildingCodeVersion: BundledCodeVersion? {
        library.availableVersions.first { version in
            version.codeVersion.localizedCaseInsensitiveContains("existing building")
        }
    }

    private var specialtyCodeVersion: BundledCodeVersion? {
        library.availableVersions.first { version in
            version.codeVersion.localizedCaseInsensitiveContains("energy conservation and electrical")
        }
    }

    private var enactedAdministrativeCodeVersion: BundledCodeVersion? {
        library.availableVersions.first { version in
            version.codeVersion.localizedCaseInsensitiveContains("enacted administrative code")
        }
    }

    private var enactedAdministrativeCodeSectionNames: [String] {
        [
            "Administrative Code Title 24",
            "Administrative Code Title 25",
            "Administrative Code Title 26",
            "Administrative Code Title 28"
        ]
    }

    private var zoningResolutionVersion: BundledCodeVersion? {
        library.availableVersions.first { version in
            version.codeVersion.localizedCaseInsensitiveContains("zoning")
        }
    }

    private func isReaderCodeSelected(
        version: BundledCodeVersion?,
        codeSectionName: String
    ) -> Bool {
        guard version?.fileName == library.selectedVersionFileName else { return false }
        return normalizedReaderCodeName(selectedCodeSectionName) == normalizedReaderCodeName(codeSectionName)
    }

    @ViewBuilder
    private func readerCodePickerButton(
        version: BundledCodeVersion?,
        codeSectionName: String
    ) -> some View {
        if let version {
            Button {
                selectReaderCode(version: version, codeSectionName: codeSectionName)
            } label: {
                codeSectionPickerLabel(codeSectionName,
                    isSelected: isReaderCodeSelected(version: version, codeSectionName: codeSectionName))
            }
            .accessibilityIdentifier("reader-code-\(version.fileName)-\(codeSectionName)")
            .accessibilityHint("Open this code")
        }
    }

    private func selectReaderCode(
        version: BundledCodeVersion?,
        codeSectionName: String
    ) {
        guard let version, library.isBrowseSourceEnabled(version: version, categoryName: codeSectionName) else { return }
        showsReaderCodeLibrary = false
        readerHandoff.cancel(in: browserContext)
        pendingReaderCodeSectionName = codeSectionName
        BrowserContextID.persistVersionFileName(version.fileName, for: browserContext)
        if library.selectReaderPickerVersion(fileName: version.fileName) {
            resolvePendingReaderCodeSelection()
        }
    }

    private func resolvePendingReaderCodeSelection() {
        guard let pendingReaderCodeSectionName,
              BrowserContextID.storedVersionFileName(for: browserContext) == library.selectedVersionFileName else { return }
        let targetName = normalizedReaderCodeName(pendingReaderCodeSectionName)
        guard let codeSection = library.enabledBrowseCodeSections.first(where: {
            normalizedReaderCodeName(
                CodeLibraryViewModel.displayName(forCodeSectionName: $0.name)
            ) == targetName
        }) else { return }
        self.pendingReaderCodeSectionName = nil
        updateCodeSection(codeSection.id)
    }

    private func normalizedReaderCodeName(_ value: String) -> String {
        ReaderCodePickerIdentity.normalizedName(value)
    }

    private func codeSectionPickerLabel(_ title: String, isSelected: Bool) -> some View {
        HStack(spacing: 8) {
            Text(title)
            if isSelected {
                Image(systemName: "checkmark")
            }
        }
    }

    private func chapterRow(for chapter: CodeChapter) -> some View {
        HStack(alignment: .top, spacing: 18) {
            Text(chapter.displayLabel)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 156, alignment: .leading)

            Text(chapter.browseTitle)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 22)
        .contentShape(Rectangle())
    }

    private var selectedJurisdictionName: String {
        library.availableJurisdictions.first(where: { $0.id == library.selectedJurisdictionKey })?.name ?? "Browse"
    }

    private var selectedVersionName: String {
        guard let version = library.selectedVersion?.codeVersion else { return "Select Version" }
        if let year = version.range(of: #"\b(?:19|20)\d{2}\b"#, options: .regularExpression) {
            return String(version[year])
        }
        return NativeReaderEditionLabel.label(for: version)
    }

    private var activeCodeSectionID: Int64? {
        let stored = browseCodeSectionID ?? BrowserContextID.storedCodeSectionID(for: browserContext)
        if let stored, library.codeSections.contains(where: { $0.id == stored }) { return stored }

        let enabled = library.enabledBrowseCodeSections
        if browserContext == .secondary, !hasSeededBrowseSection {
            let primary = BrowserContextID.storedCodeSectionID(for: .primary) ?? library.selectedCodeSectionID
            if let alternate = enabled.first(where: { $0.id != primary }) { return alternate.id }
        }
        return enabled.first(where: { $0.id == library.selectedCodeSectionID })?.id ?? enabled.first?.id
    }

    private var canBrowseSelectedSource: Bool {
        activeCodeSectionID != nil || library.selectedVersion?.contentKind == .sqlite
    }

    private var selectedCodeSectionName: String {
        guard let activeCodeSectionID else { return "Reader" }
        return library.codeSectionName(id: activeCodeSectionID)
    }

    @MainActor
    private func restoreReadingStop() async {
        guard let stop = readingStops.last, !restoringStop,
              stop.version == library.selectedVersionFileName else { readingStops.removeAll(); return }
        restoringStop = true
        defer { restoringStop = false }
        let current = openedChapter?.id
        let prepared = try? await library.prepareChapterForOpening(stop.chapter)
        guard current == openedChapter?.id, !Task.isCancelled, isBrowserTabActive,
              stop.version == library.selectedVersionFileName else { return }
        _ = readingStops.popLast()
        BrowserContextID.restorePosition(stop.position, chapter: stop.chapter.id, context: browserContext)
        updateCodeSection(stop.chapter.codeSectionID)
        handoffInitialSection = stop.section
        preparedNativeOpening = prepared
        DetailOpeningMotion.open {
            openedChapter = ChapterOpening(chapter: stop.chapter, opensAtChapterTop: false, opensFromTile: false)
        }
    }

    @MainActor
    private func acceptReaderHandoff(_ request: NativeReaderHandoffRequest) async {
        guard request.permits(library.captureCodeSourceNavigationContext()),
              let source = request.route.sourceVersion else {
            readerHandoff.finish(request, in: browserContext)
            return
        }
        cancelChapterPreparation()
        pendingReaderCodeSectionName = nil
        // Keep the previous chapter mounted while the destination is prepared.
        preparationError = nil
        do {
            guard let version = library.availableVersions.first(where: {
                UserContentSyncCodeVersion.server($0.codeVersion) == UserContentSyncCodeVersion.server(source)
            }) else { throw PreparedSearchReaderDestination.PreparationError.unavailable }
            if version.contentKind == .authored {
                let access = await library.authoredSourceNavigationAccess(sectionID: request.route.sectionID,
                    canonicalEdition: source, categoryID: request.route.codeSectionID)
                guard case .allowed = access else { throw PreparedSearchReaderDestination.PreparationError.unavailable }
            }
            guard !Task.isCancelled, request.permits(library.captureCodeSourceNavigationContext()),
                  readerHandoff.requests[browserContext]?.id == request.id else { return }
            guard await library.prepareCodeVersionForEvidence(source),
                  let target = library.searchReaderTarget(sectionID: request.route.sectionID) else {
                throw PreparedSearchReaderDestination.PreparationError.unavailable
            }
            let opening = try await library.prepareChapterForOpening(target.chapter)
            guard !Task.isCancelled, request.permits(library.captureCodeSourceNavigationContext()),
                  readerHandoff.requests[browserContext]?.id == request.id else { return }
            if request.withinReader, let previous = openedChapter {
                readingStops.append(ReadingStop(chapter: previous.chapter, section: handoffInitialSection,
                    position: BrowserContextID.chapterPosition(previous.chapter.id, context: browserContext),
                    version: library.selectedVersionFileName))
            } else { readingStops.removeAll() }
            updateCodeSection(target.chapter.codeSectionID)
            BrowserContextID.persistVersionFileName(library.selectedVersionFileName, for: browserContext)
            clearChapterReadingPosition(for: target.chapter.id)
            rememberedSectionBinding(for: target.chapter.id).wrappedValue = target.section.id
            DetailOpeningMotion.open {
                handoffInitialSection = target.section
                preparedNativeOpening = opening
                openedChapter = ChapterOpening(chapter: target.chapter, opensAtChapterTop: false, opensFromTile: false)
            }
            readerHandoff.finish(request, in: browserContext)
        } catch {
            guard !Task.isCancelled, request.permits(library.captureCodeSourceNavigationContext()),
                  readerHandoff.requests[browserContext]?.id == request.id else { return }
            preparationError = "This passage could not be opened in this Reader. Your other Reader is unchanged."
            readerHandoff.finish(request, in: browserContext)
        }
    }

    private func updateCodeSection(_ id: Int64?) {
        guard id == nil || library.enabledBrowseCodeSections.contains(where: { $0.id == id }) else { return }
        browseCodeSectionID = id
        BrowserContextID.persistCodeSectionID(id, for: browserContext)
    }

    // Saving the viewport should leave the mounted chapter's layout alone.
    private func rememberedSectionBinding(for chapterID: Int64) -> Binding<Int64?> {
        BrowserContextID.chapterPositionBinding(for: chapterID, context: browserContext, \.sectionID)
    }

    private func rememberedAnchorBinding(for chapterID: Int64) -> Binding<String?> {
        BrowserContextID.chapterPositionBinding(for: chapterID, context: browserContext, \.anchorID)
    }

    private func rememberedNativeBlockBinding(for chapterID: Int64) -> Binding<String?> {
        BrowserContextID.chapterPositionBinding(for: chapterID, context: browserContext, \.nativeBlockID)
    }

    private func rememberedScrollOffsetBinding(for chapterID: Int64) -> Binding<Double?> {
        BrowserContextID.chapterPositionBinding(for: chapterID, context: browserContext, \.scrollOffset)
    }

    private func seedBrowseSectionIfNeeded() {
        guard !hasSeededBrowseSection, library.isInitialContentLoaded else { return }
        // A pending passage handoff owns the edition until its target is ready.
        guard readerHandoff.shouldRestoreVersion(in: browserContext) else { return }
        if let storedVersion = BrowserContextID.storedVersionFileName(for: browserContext),
           storedVersion != library.selectedVersionFileName,
           library.availableVersions.contains(where: { $0.fileName == storedVersion }) {
            library.updateSelectedVersion(fileName: storedVersion)
            return
        }
        browseCodeSectionID = activeCodeSectionID
        hasSeededBrowseSection = true
        BrowserContextID.persistVersionFileName(library.selectedVersionFileName, for: browserContext)
        BrowserContextID.persistCodeSectionID(browseCodeSectionID, for: browserContext)
    }

    private func isAppendix(_ chapter: CodeChapter) -> Bool {
        let label = chapter.displayLabel.uppercased()
        let title = chapter.title.uppercased()
        return label.hasPrefix("APPENDIX") || title.hasPrefix("APPENDIX")
    }

    private func visibleAppendixItems(from chapters: [CodeChapter]) -> [CodeChapter] {
        let appendices = chapters.filter { isAppendix($0) }
        let baseAppendixNumbers = Set(appendices.map(\.chapterNumber).map { $0.uppercased() }.filter { suffixedAppendixBase(for: $0) == nil })

        return appendices.filter { chapter in
            let number = chapter.chapterNumber.uppercased()
            guard let baseNumber = suffixedAppendixBase(for: number) else { return true }
            return !baseAppendixNumbers.contains(baseNumber)
        }
    }

    private func suffixedAppendixBase(for chapterNumber: String) -> String? {
        let leadingLetters = chapterNumber.prefix { $0.isLetter }
        let trailingCharacters = chapterNumber.dropFirst(leadingLetters.count)
        guard !leadingLetters.isEmpty,
              !trailingCharacters.isEmpty,
              trailingCharacters.allSatisfy({ $0.isNumber })
        else {
            return nil
        }
        return String(leadingLetters)
    }

    private var browseHairline: some View {
        Rectangle()
            .fill(Color(uiColor: .separator))
            .frame(height: 1)
            .frame(maxWidth: .infinity)
    }

    private func tilePalette(for chapter: CodeChapter) -> ChapterTilePalette {
        let codeSectionName = library.codeSections
            .first(where: { $0.id == chapter.codeSectionID })?
            .name ?? ""
        return ChapterTilePalette.resolve(codeSectionName)
    }
}

private struct ChapterLaunchView: View {
    let chapter: CodeChapter
    let opensAtChapterTop: Bool
    let rememberedSectionID: Binding<Int64?>
    let rememberedNativeBlockID: Binding<String?>
    let rememberedNativeViewport: Binding<NativeReaderViewportPosition?>
    let rememberedAnchorID: Binding<String?>
    let rememberedScrollOffset: Binding<Double?>

    @EnvironmentObject private var library: CodeLibraryViewModel
    @State private var initialSection: CodeSectionSummary?

    private var accentColor: Color {
        Color(uiColor: library.accentColor(for: chapter.codeSectionID))
    }

    var body: some View {
        Group {
            if let initialSection = initialSection ?? library.firstSection(for: chapter) {
                ChapterHTMLReaderView(
                    chapter: chapter,
                    initialSection: initialSection,
                    opensAtChapterTop: opensAtChapterTop,
                    rememberedNativeSectionID: rememberedSectionID,
                    rememberedNativeBlockID: rememberedNativeBlockID,
                    rememberedNativeViewport: rememberedNativeViewport,
                    rememberedAnchorID: rememberedAnchorID,
                    rememberedScrollOffset: rememberedScrollOffset
                )
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Opening \(chapter.displayLabel)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(CodeAppBackdrop(accent: accentColor).ignoresSafeArea())
                .task(id: chapter.id) {
                    if let cached = library.firstSection(for: chapter) {
                        initialSection = cached
                    } else {
                        initialSection = await library.firstSectionAsync(for: chapter)
                    }
                }
            }
        }
        .navigationTitle(chapter.displayLabel)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ChapterSectionsView: View {
    let chapter: CodeChapter
    @EnvironmentObject private var library: CodeLibraryViewModel
    @State private var expandedGroupIDs: Set<String> = []

    private var accentColor: Color {
        Color(uiColor: library.accentColor(for: chapter.codeSectionID))
    }

    var body: some View {
        let groups = library.sectionGroups(for: chapter)

        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                chapterHeader
                    .padding(.top, 22)
                    .padding(.bottom, 22)

                HStack(spacing: 12) {
                    actionButton(title: "Expand All") {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            expandedGroupIDs = Set(groups.map(\.id))
                        }
                    }
                    actionButton(title: "Collapse All") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            expandedGroupIDs.removeAll()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.bottom, 24)

                chapterListHairline

                ForEach(groups) { group in
                    sectionGroupRow(group)
                    chapterListHairline
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 140)
        }
        .background(CodeAppBackdrop.color.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if expandedGroupIDs.isEmpty {
                expandedGroupIDs = []
            }
        }
    }

    private var chapterHeader: some View {
        VStack(spacing: 6) {
            Text("\(chapter.displayLabel):")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.primary)
                .tracking(0.2)

            Text(chapter.browseTitle)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
        }
        .frame(maxWidth: .infinity)
    }

    private func actionButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(accentColor)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .overlay(
                    Capsule()
                        .stroke(Color(uiColor: .separator), lineWidth: 1)
                )
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func sectionGroupRow(_ group: CodeSectionGroup) -> some View {
        let isExpanded = expandedGroupIDs.contains(group.id)

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                toggleGroup(group.id)
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    Text(group.displayLabel(codeSectionName: library.codeSectionName(id: chapter.codeSectionID)).uppercased())
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(accentColor)
                        .tracking(0.9)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                chapterListHairline

                ForEach(group.sections, id: \.id) { section in
                    NavigationLink {
                        ChapterHTMLReaderView(
                            chapter: chapter,
                            initialSection: section
                        )
                    } label: {
                        sectionBubble(section: section)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func sectionBubble(section: CodeSectionSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(section.kind == .textBlock ? "TEXT BLOCK" : section.sectionNumber.uppercased())
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .tracking(0.7)
                    Text(section.displayTitle)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineSpacing(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: CodeScreenMetrics.cardCornerRadius, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: CodeScreenMetrics.cardCornerRadius, style: .continuous)
                .stroke(Color(uiColor: .separator), lineWidth: 1)
        )
    }

    private var chapterListHairline: some View {
        Rectangle()
            .fill(Color(uiColor: .separator))
            .frame(height: 0.5)
            .frame(maxWidth: .infinity)
    }

    private func toggleGroup(_ groupID: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            if expandedGroupIDs.contains(groupID) {
                expandedGroupIDs.remove(groupID)
            } else {
                expandedGroupIDs.insert(groupID)
            }
        }
    }
}

private enum ChapterTileKind {
    case chapter
    case appendix
}

enum ChapterTilePalette {
    case monochrome
    case administrative
    case building
    case plumbing
    case fuelGas
    case electrical
    case mechanical
    case energy
    case fire
    case existingBuilding
    case residential
    case zoning

    static func resolve(_ name: String) -> Self {
        let normalizedName = ReaderCodePickerIdentity.normalizedName(name).uppercased()

        switch normalizedName {
        case let name where name.contains("EXISTING"):
            return .existingBuilding
        case let name where name.contains("BUILDING"):
            return .building
        case let name where name.contains("PLUMBING"):
            return .plumbing
        case let name where name.contains("FUEL GAS"):
            return .fuelGas
        case let name where name.contains("ELECTRICAL"):
            return .electrical
        case let name where name.contains("MECHANICAL"):
            return .mechanical
        case let name where name.contains("GENERAL ADMIN"):
            return .administrative
        case let name where name.contains("ENERGY"):
            return .energy
        case let name where name.contains("FIRE"):
            return .fire
        case let name where name.contains("RESIDENTIAL"):
            return .residential
        case let name where name.contains("ZONING"):
            return .zoning
        default:
            return .building
        }
    }

    private static func dynamicColor(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(hex: dark)
                : UIColor(hex: light)
        })
    }

    var chapterFill: Color {
        switch self {
        case .monochrome: return Self.dynamicColor(light: 0xBCBDC1, dark: 0x3A3B3F)
        case .administrative: return Self.dynamicColor(light: 0xB8ADE5, dark: 0x362B62)
        case .building: return Self.dynamicColor(light: 0xF9BEA9, dark: 0x773C27)
        case .plumbing: return Self.dynamicColor(light: 0x86C9D9, dark: 0x044757)
        case .fuelGas: return Self.dynamicColor(light: 0xEBB1BE, dark: 0x692F3C)
        case .electrical: return Self.dynamicColor(light: 0xE5B38A, dark: 0x623108)
        case .mechanical: return Self.dynamicColor(light: 0x99C8A8, dark: 0x174626)
        case .energy: return Self.dynamicColor(light: 0xC4CEB7, dark: 0x424B35)
        case .fire: return Self.dynamicColor(light: 0xEFA9A1, dark: 0x6D271F)
        case .existingBuilding: return Self.dynamicColor(light: 0xCEBFB8, dark: 0x4C3D36)
        case .residential: return Self.dynamicColor(light: 0xDEC1AA, dark: 0x5C3F28)
        case .zoning: return Self.dynamicColor(light: 0xAED7D2, dark: 0x2C5550)
        }
    }

    var appendixFill: Color {
        switch self {
        case .monochrome: return Self.dynamicColor(light: 0xBCBDC1, dark: 0x3A3B3F)
        case .administrative: return Self.dynamicColor(light: 0xC3B4DD, dark: 0x41325B)
        case .building: return Self.dynamicColor(light: 0xA2C2DD, dark: 0x20405B)
        case .plumbing: return Self.dynamicColor(light: 0xEAC69C, dark: 0x684419)
        case .fuelGas: return Self.dynamicColor(light: 0x9CCED4, dark: 0x194B52)
        case .electrical: return Self.dynamicColor(light: 0xA9BCD9, dark: 0x273A57)
        case .mechanical: return Self.dynamicColor(light: 0xDDABC7, dark: 0x5B2945)
        case .energy: return Self.dynamicColor(light: 0xBAB5DD, dark: 0x38335B)
        case .fire: return Self.dynamicColor(light: 0xB4C5AD, dark: 0x32432B)
        case .existingBuilding: return Self.dynamicColor(light: 0xC1B4D5, dark: 0x3F3153)
        case .residential: return Self.dynamicColor(light: 0xA5BECF, dark: 0x233C4D)
        case .zoning: return Self.dynamicColor(light: 0xA5C8D4, dark: 0x234652)
        }
    }

    var chapterNumberColor: Color {
        switch self {
        case .monochrome: return Self.dynamicColor(light: 0x4D4D4D, dark: 0xE0E0E4)
        case .administrative: return Self.dynamicColor(light: 0x5628A4, dark: 0xC4A1FF)
        case .building: return Self.dynamicColor(light: 0x89410B, dark: 0xFFB067)
        case .plumbing: return Self.dynamicColor(light: 0x055467, dark: 0x67E8F9)
        case .fuelGas: return Self.dynamicColor(light: 0x981F1F, dark: 0xFF8C8C)
        case .electrical: return Self.dynamicColor(light: 0x352215, dark: 0xD8C0A4)
        case .mechanical: return Self.dynamicColor(light: 0x1D5730, dark: 0x6EDC8C)
        case .energy: return Self.dynamicColor(light: 0x263016, dark: 0xC7D5A1)
        case .fire: return Self.dynamicColor(light: 0x301816, dark: 0xDDB29E)
        case .existingBuilding: return Self.dynamicColor(light: 0x2B2A22, dark: 0xC9C8B6)
        case .residential: return Self.dynamicColor(light: 0x332217, dark: 0xD8C1AA)
        case .zoning: return Self.dynamicColor(light: 0x29615A, dark: 0x87CCC3)
        }
    }

    var chapterTitleColor: Color {
        switch self {
        case .monochrome: return Self.dynamicColor(light: 0x4D4D4D, dark: 0xF5F5F7)
        case .administrative: return Self.dynamicColor(light: 0x341A5A, dark: 0xF1E8FF)
        case .building: return Self.dynamicColor(light: 0x5C2E0A, dark: 0xFFE9D6)
        case .plumbing: return Self.dynamicColor(light: 0x123B46, dark: 0xE6FAFF)
        case .fuelGas: return Self.dynamicColor(light: 0x5A1515, dark: 0xFFE3E3)
        case .electrical: return Self.dynamicColor(light: 0x352215, dark: 0xD2A16A)
        case .mechanical: return Self.dynamicColor(light: 0x163524, dark: 0xE7F7EC)
        case .energy: return Self.dynamicColor(light: 0x263016, dark: 0xB9D06D)
        case .fire: return Self.dynamicColor(light: 0x301816, dark: 0xD99991)
        case .existingBuilding: return Self.dynamicColor(light: 0x2B2A22, dark: 0xBCB69E)
        case .residential: return Self.dynamicColor(light: 0x332217, dark: 0xD3AB81)
        case .zoning: return Self.dynamicColor(light: 0x17433F, dark: 0xE0F6F3)
        }
    }

    var appendixNumberColor: Color {
        switch self {
        case .monochrome: return Self.dynamicColor(light: 0x3B3B40, dark: 0xD8D8DD)
        case .administrative: return Self.dynamicColor(light: 0x534270, dark: 0xD3C3F1)
        case .building: return Self.dynamicColor(light: 0x17507E, dark: 0x8FCBFF)
        case .plumbing: return Self.dynamicColor(light: 0x85460B, dark: 0xFFB067)
        case .fuelGas: return Self.dynamicColor(light: 0x0B596F, dark: 0x67E8F9)
        case .electrical: return Self.dynamicColor(light: 0x1C2536, dark: 0xB8C3D9)
        case .mechanical: return Self.dynamicColor(light: 0x83245B, dark: 0xF579BA)
        case .energy: return Self.dynamicColor(light: 0x26243A, dark: 0xC3C1DB)
        case .fire: return Self.dynamicColor(light: 0x1F2F1A, dark: 0xBFD2B2)
        case .existingBuilding: return Self.dynamicColor(light: 0x2A2435, dark: 0xC9BED9)
        case .residential: return Self.dynamicColor(light: 0x1E2B37, dark: 0xBFD0DC)
        case .zoning: return Self.dynamicColor(light: 0x195862, dark: 0x8DD3DD)
        }
    }

    var appendixTitleColor: Color {
        switch self {
        case .monochrome: return Self.dynamicColor(light: 0x3B3B40, dark: 0xF0F0F3)
        case .administrative: return Self.dynamicColor(light: 0x34224E, dark: 0xF1E8FF)
        case .building: return Self.dynamicColor(light: 0x123A5A, dark: 0xE5F4FF)
        case .plumbing: return Self.dynamicColor(light: 0x5A3408, dark: 0xFFF0DC)
        case .fuelGas: return Self.dynamicColor(light: 0x0F3F46, dark: 0xDFFBFF)
        case .electrical: return Self.dynamicColor(light: 0x1C2536, dark: 0x90A8D6)
        case .mechanical: return Self.dynamicColor(light: 0x5A183F, dark: 0xFFE5F2)
        case .energy: return Self.dynamicColor(light: 0x26243A, dark: 0xA499D3)
        case .fire: return Self.dynamicColor(light: 0x1F2F1A, dark: 0x96C17E)
        case .existingBuilding: return Self.dynamicColor(light: 0x2A2435, dark: 0xA998CD)
        case .residential: return Self.dynamicColor(light: 0x1E2B37, dark: 0x89AEC8)
        case .zoning: return Self.dynamicColor(light: 0x173F4A, dark: 0xE3F6FA)
        }
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        let red   = CGFloat((hex >> 16) & 0xFF) / 255
        let green = CGFloat((hex >> 8) & 0xFF) / 255
        let blue  = CGFloat(hex & 0xFF) / 255
        self.init(red: red, green: green, blue: blue, alpha: 1)
    }
}

enum CardZoomCornerFill {
    case none
    case duringZoom
    case undimmed
}

enum CardDetailNavigation {
    static func supportsZoom(reduceMotion: Bool) -> Bool {
        if #available(iOS 18.0, *) { return !reduceMotion }
        return false
    }

    @MainActor
    static func open(fromTile: Bool = true, reduceMotion: Bool, _ navigate: () -> Void) {
        if fromTile && supportsZoom(reduceMotion: reduceMotion) { navigate() }
        else { DetailOpeningMotion.open(navigate) }
    }
}

extension View {
    @ViewBuilder
    func cardZoomSource<ID: Hashable>(id: ID, in namespace: Namespace.ID, reduceMotion: Bool) -> some View {
        if #available(iOS 18.0, *), !reduceMotion {
            self.matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    @ViewBuilder
    func cardZoomDestination<ID: Hashable>(id: ID, in namespace: Namespace.ID, reduceMotion: Bool,
                                          cornerFill: CardZoomCornerFill = .none) -> some View {
        if #available(iOS 18.0, *), !reduceMotion {
            self.background {
                if cornerFill != .none { CardZoomBackdrop(cornerFill: cornerFill) }
            }
            .navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
    }

    @ViewBuilder
    func cardDetailTransition<ID: Hashable>(sourceID: ID?, in namespace: Namespace.ID, reduceMotion: Bool,
                                            isBackSwipeEnabled: Bool = true,
                                            usesInteractiveSlideBack: Bool = false) -> some View {
        if let sourceID, CardDetailNavigation.supportsZoom(reduceMotion: reduceMotion) {
            cardZoomDestination(id: sourceID, in: namespace, reduceMotion: reduceMotion, cornerFill: .duringZoom)
                .background { DetailBackSwipe(isEnabled: isBackSwipeEnabled, usesSlideFade: usesInteractiveSlideBack) }
        } else {
            background { DetailNavigationOpening() }
                .background { DetailBackSwipe(isEnabled: isBackSwipeEnabled, usesSlideFade: true) }
        }
    }
}

private struct CardZoomBackdrop: UIViewControllerRepresentable {
    let cornerFill: CardZoomCornerFill

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.cornerFill = cornerFill
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.cornerFill = cornerFill
    }

    final class Controller: UIViewController {
        var cornerFill: CardZoomCornerFill = .duringZoom

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            guard let coordinator = transitionCoordinator, coordinator.isAnimated,
                  coordinator.viewController(forKey: .to) === parent,
                  let source = coordinator.viewController(forKey: .from),
                  navigationController?.viewControllers.dropLast().contains(where: { $0 === source }) == true
            else { return }

            let cornerFill = cornerFill
            var backdrop: UIView?
            coordinator.animate(alongsideTransition: { transition in
                let container = transition.containerView
                guard let destination = transition.view(forKey: .to), destination.superview === container else { return }

                if cornerFill == .undimmed {
                    self.removeZoomDimming(in: container, from: transition.view(forKey: .from), to: destination)
                    return
                }

                // The native zoom still clips the destination after it fills the screen.
                // Finish the compositor fade while the card grows so deferred chapter
                // layout cannot leave a partially dimmed backdrop around the corners.
                let fill = UIView(frame: container.bounds)
                fill.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                fill.isUserInteractionEnabled = false
                fill.backgroundColor = CodeAppBackdrop.platformColor
                container.insertSubview(fill, belowSubview: destination)
                backdrop = fill

                CATransaction.begin()
                CATransaction.setDisableActions(true)
                destination.layer.shadowOpacity = 0
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = transition.transitionDuration / 2
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                fill.layer.add(fade, forKey: "cardZoomBackdrop")
                CATransaction.commit()
            }, completion: { _ in
                backdrop?.removeFromSuperview()
            })
        }

        private func removeZoomDimming(in container: UIView, from source: UIView?, to destination: UIView) {
            guard let source, let sourceIndex = container.subviews.firstIndex(of: source),
                  let destinationIndex = container.subviews.firstIndex(of: destination),
                  sourceIndex < destinationIndex else { return }

            // The native zoom inserts a full-screen effect between the two screens.
            // Keep the moving card and its source visible over the original white surface.
            let transitionLayers = container.subviews[(sourceIndex + 1)..<destinationIndex]
            for case let effect as UIVisualEffectView in transitionLayers
                where effect.frame.contains(container.bounds) {
                effect.isHidden = true
            }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            destination.layer.shadowOpacity = 0
            CATransaction.commit()
        }
    }
}

func tileGradient(_ tint: Color) -> LinearGradient {
    LinearGradient(colors: [tint, tint.opacity(0.70)], startPoint: .bottom, endPoint: .top)
}

// The grid already shows the identifier. Keep authored headings intact in the Reader.
private extension CodeChapter {
    var browseTitle: String {
        let heading = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = Self.browsePrefix.firstMatch(in: heading, range: NSRange(heading.startIndex..., in: heading))
        let text = prefix.flatMap { Range($0.range, in: heading) }.map { String(heading[$0.upperBound...]) } ?? heading
        guard !text.isEmpty else { return heading }
        guard text == text.uppercased() else { return text }

        return text.split(separator: " ").enumerated().map { index, word in
            if index > 0, Self.minorWords.contains(word) { return word.lowercased() }
            switch word {
            case "NYC", "ASHRAE", "B+NYC": return String(word)
            case "RIGHT-OF-WAY": return "Right-of-Way"
            case "INDIRECT/SPECIAL": return "Indirect/special"
            default: return word.capitalized
            }
        }.joined(separator: " ")
    }

    private static let minorWords: Set<Substring> = ["AN", "AND", "FOR", "IN", "OF", "ON", "OR", "THE", "TO"]
    private static let browsePrefix = try! NSRegularExpression(
        pattern: #"^(?:(?:AC|BC|PC|MC|FGC)\s+|Article\s+[IVXLCDM]+,\s*)?(?:Chapter|Subchapter|Appendix)\s+[A-Z0-9.]+(?:\s*[:–—-]\s*|,\s*(?=Table\s))(?=\S)"#,
        options: .caseInsensitive
    )
}

private struct ChapterTile: View {
    let chapter: CodeChapter
    let palette: ChapterTilePalette
    let kind: ChapterTileKind
    @ScaledMetric(relativeTo: .title2) private var chapterNumberSize: CGFloat = 28
    @ScaledMetric(relativeTo: .subheadline) private var chapterTitleSize: CGFloat = 14
    private let cardPadding: CGFloat = 14
    private let numberTitleSpacing: CGFloat = 6
    private let minimumTitleLines = 4

    private var cardHeight: CGFloat {
        let numberLineHeight = UIFont.systemFont(ofSize: chapterNumberSize, weight: .bold).lineHeight
        let titleLineHeight = UIFont.systemFont(ofSize: chapterTitleSize, weight: .medium).lineHeight
        return cardPadding * 2 + ceil(numberLineHeight) + numberTitleSpacing
            + ceil(titleLineHeight) * CGFloat(minimumTitleLines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(chapter.chapterNumber)
                .font(.system(size: chapterNumberSize, weight: .bold))
                .foregroundStyle(tileNumberColor)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.bottom, numberTitleSpacing)
                .layoutPriority(1)

            Spacer(minLength: 0)

            Text(chapter.browseTitle)
                .font(.system(size: chapterTitleSize, weight: .medium))
                .foregroundStyle(tileTitleColor)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
        .padding(cardPadding)
        .frame(maxWidth: .infinity)
        .frame(minHeight: cardHeight)
        .codeTileSurface(fill: tileGradient(tileFill))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(chapter.displayLabel): \(chapter.browseTitle)"))
    }

    private var tileFill: Color {
        switch kind {
        case .chapter:
            return palette.chapterFill
        case .appendix:
            return palette.appendixFill
        }
    }

    private var tileNumberColor: Color {
        switch kind {
        case .chapter:
            return palette.chapterNumberColor
        case .appendix:
            return palette.appendixNumberColor
        }
    }

    private var tileTitleColor: Color {
        switch kind {
        case .chapter:
            return palette.chapterTitleColor
        case .appendix:
            return palette.appendixTitleColor
        }
    }
}

private struct IsEvidenceReaderCardKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isEvidenceReaderCard: Bool {
        get { self[IsEvidenceReaderCardKey.self] }
        set { self[IsEvidenceReaderCardKey.self] = newValue }
    }
}

enum EvidenceReaderCardSurface {
    static func hex(for colorScheme: ColorScheme) -> String {
        colorScheme == .dark ? "#000000" : "#ffffff"
    }

    static func color(for colorScheme: ColorScheme) -> UIColor {
        PlatformColor(hex: hex(for: colorScheme)) ?? .secondarySystemGroupedBackground
    }
}

struct CodeAppBackdrop: View {
    let accent: Color
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEvidenceReaderCard) private var isEvidenceReaderCard

    static let platformColor = UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor.systemGroupedBackground.resolvedColor(with: traits)
        }
        return .white
    }
    static let color = Color(uiColor: platformColor)

    var body: some View {
        if isEvidenceReaderCard {
            Color(uiColor: EvidenceReaderCardSurface.color(for: colorScheme))
        } else {
            Self.color
        }
    }
}

extension View {
    func codeTileSurface<Fill: ShapeStyle>(fill: Fill, usesGlass: Bool = true) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return background {
            shape.fill(fill)
                .overlay {
                    if #available(iOS 26.0, *), usesGlass {
                        Color.clear
                            .glassEffect(.clear, in: shape)
                            .clipShape(shape)
                            .opacity(0.16)
                    }
                }
                .allowsHitTesting(false)
        }
        .contentShape(shape)
    }

    /// A floating control surface that follows the system's Liquid Glass appearance.
    @ViewBuilder
    func codeLiquidGlassCapsule() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(in: Capsule())
        } else {
            background(.regularMaterial, in: Capsule())
        }
    }

    /// Growing text controls keep fixed corners instead of becoming an oval.
    @ViewBuilder
    func codeLiquidGlassRoundedRectangle(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    /// A circular action with the system material and native touch response.
    @ViewBuilder
    func codeLiquidGlassCircle() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: Circle())
        } else {
            background(.regularMaterial, in: Circle())
        }
    }
}

private struct ReaderControlsClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

private struct FloatingNavigationClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var readerControlsClearance: CGFloat {
        get { self[ReaderControlsClearanceKey.self] }
        set { self[ReaderControlsClearanceKey.self] = newValue }
    }

    var floatingNavigationClearance: CGFloat {
        get { self[FloatingNavigationClearanceKey.self] }
        set { self[FloatingNavigationClearanceKey.self] = newValue }
    }
}

enum CodeScreenMetrics {
    static let searchFieldHorizontalPadding: CGFloat = 14
    static let researchComposerCornerRadius: CGFloat = 24
    static let bottomSearchContentClearance: CGFloat = bottomControlHeight + (rowVerticalPadding * 2)
    static let projectEvidenceHeadingHeight: CGFloat = 36

    static let screenHorizontalPadding: CGFloat = 16
    /// Floating controls immediately above the system tab bar align to the
    /// tab bar's visible outer edge rather than the wider content grid.
    static let bottomControlHorizontalPadding: CGFloat = 21
    static var floatingTabNavigationInset: CGFloat {
        if #available(iOS 26.0, *), UIDevice.current.userInterfaceIdiom == .phone {
            return bottomControlHorizontalPadding - screenHorizontalPadding
        }
        return 0
    }
    static let sectionSelectorHeight: CGFloat = 32
    static let bottomControlHeight: CGFloat = 52
    static let bottomControlTabBarGap: CGFloat = 8
    static let readerControlsTopPadding: CGFloat = 6
    static let bottomSearchScrollClearance = bottomControlHeight + 24
    /// Detached circular actions beside the floating bottom navigation.
    static let detachedNavigationButtonSize: CGFloat = 60
    static let readerHorizontalPadding = bottomControlHorizontalPadding
    static let mainHeaderTopPadding: CGFloat = 8
    // On iPhone, the native navigation row starts at the top safe-area edge.
    static var fullScreenToolbarTopPadding: CGFloat {
        if #available(iOS 26.0, *), UIDevice.current.userInterfaceIdiom == .phone {
            return 0
        }
        return mainHeaderTopPadding
    }
    static let mainHeaderHeight: CGFloat = 44
    static let topTitlePadding: CGFloat = 18
    static let scrollMeasuredTitleTopPadding: CGFloat = 0
    static let tabBarClearance: CGFloat = 104
    static let searchTabBarClearance: CGFloat = 168
    /// Space between the screen title and the first content block (eyebrow, cards, etc.).
    static let contentSpacingBelowTitle: CGFloat = 16
    /// Space between an uppercase section eyebrow and the content below it.
    static let sectionSpacingBelowEyebrow: CGFloat = 8
    static let groupedSectionTopPadding: CGFloat = 22
    static let rowVerticalPadding: CGFloat = 12
    static let controlSpacing: CGFloat = 10
    static let savedChapterHeaderTopPadding: CGFloat = 12
    static let savedChapterHeaderBottomPadding: CGFloat = 6
    static let screenTitleFontSize: CGFloat = 16
    /// Cap-height band of screen titles such as “Saved” (between the red guide lines).
    static var screenTitleLineHeight: CGFloat {
        UIFont.systemFont(ofSize: screenTitleFontSize, weight: .bold).lineHeight
    }
    /// Trailing actions sized to sit inside the title word band, not the padding below it.
    static var screenHeaderActionSlotSize: CGFloat { screenTitleLineHeight }
    static let screenHeaderActionPointSize: CGFloat = 13
    static let toolbarButtonSize: CGFloat = 44
    static let toolbarIconPointSize: CGFloat = 17
    /// Trailing padding below a recents/projects tile block (matches Search jump-back-in).
    static let tileGridSectionBottomPadding: CGFloat = 2
    static let tileGridRowSpacing: CGFloat = 8
    static let tileGridPageSize = 4
    static let tileCornerRadius: CGFloat = 10
    static let cardCornerRadius: CGFloat = 14
    static let cardPadding: CGFloat = 16
    static let compactCardPadding: CGFloat = 9
    static let dividerOpacity: CGFloat = 1
    /// Saved project tile content height (width comes from the 2-column grid).
    static var savedProjectTileHeight: CGFloat {
        (UIFont.preferredFont(forTextStyle: .caption1).lineHeight * 3)
            + UIFont.preferredFont(forTextStyle: .caption2).lineHeight
            + (compactCardPadding * 2) + 5
    }

    static var jumpBackInPreviewBlockHeight: CGFloat {
        UIFont.preferredFont(forTextStyle: .caption2).lineHeight * 3 + 6
    }

    static var jumpBackInTileContentHeight: CGFloat {
        let caption2 = UIFont.preferredFont(forTextStyle: .caption2)
        let caption = UIFont.preferredFont(forTextStyle: .caption1)
        let codeName = UIFont.systemFont(ofSize: 10, weight: .medium)
        let lineSpacing: CGFloat = 4
        return caption2.lineHeight
            + caption.lineHeight
            + jumpBackInPreviewBlockHeight
            + codeName.lineHeight
            + (lineSpacing * 4)
            + 8
    }

    /// Row height for the shared 2-wide recents/projects tile grid (Search sets the reference).
    static var twoByTwoTileRowHeight: CGFloat {
        jumpBackInTileContentHeight + 16
    }

    static func tileGridRowCount(forItemCount itemCount: Int) -> Int {
        itemCount <= 2 ? 1 : 2
    }

    static func tileGridHeight(forItemCount itemCount: Int) -> CGFloat {
        let rowCount = tileGridRowCount(forItemCount: itemCount)
        let rowGap: CGFloat = rowCount == 2 ? tileGridRowSpacing : 0
        return (twoByTwoTileRowHeight * CGFloat(rowCount)) + rowGap
    }

    static let settingsPickerRowVerticalPadding: CGFloat = 12
    static let settingsPickerRowHorizontalPadding: CGFloat = 16

    /// Compact 2×2 project grid on Saved (tiles stay `savedProjectTileHeight`).
    static func savedProjectGridHeight(forItemCount itemCount: Int) -> CGFloat {
        let rowCount = tileGridRowCount(forItemCount: itemCount)
        let rowGap: CGFloat = rowCount == 2 ? tileGridRowSpacing : 0
        return (savedProjectTileHeight * CGFloat(rowCount)) + rowGap
    }

    /// Fixed pager height for a full Saved projects page (four slots in two rows).
    static var savedProjectFullPageGridHeight: CGFloat {
        savedProjectGridHeight(forItemCount: tileGridPageSize)
    }
}

enum CodeTypography {
    static let screenTitle = Font.system(size: CodeScreenMetrics.screenTitleFontSize, weight: .bold, design: .default)
    static let sectionLabel = Font.caption.weight(.semibold)
    static let cardTitle = Font.subheadline.weight(.semibold)
    static let cardMetadata = Font.caption
    static let mutedPreview = Font.footnote
    static let codeSectionNumber = Font.subheadline.weight(.semibold)
    static let codeSectionTitle = Font.title3.weight(.semibold)
}

struct CodeScreenSectionEyebrow: View {
    let text: String
    let accent: Color

    var body: some View {
        Text(text)
            .font(CodeTypography.sectionLabel)
            .foregroundStyle(accent)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CodeScreenTitle: View {
    let title: String
    let collapseProgress: CGFloat

    var body: some View {
        let titleBandHeight = CodeScreenMetrics.screenTitleLineHeight

        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(CodeTypography.screenTitle)
                .foregroundStyle(.primary)
                .frame(height: titleBandHeight, alignment: .leading)
                .scaleEffect(1 - (collapseProgress * 0.08), anchor: .leading)
                .opacity(1 - (collapseProgress * 0.22))

            Spacer()
                .frame(height: 8)
        }
    }
}

/// Screen title with optional trailing actions aligned to the title **word** band
/// (e.g. the top/bottom edges of “Saved”), with standard spacing below the band.
struct CodeScreenTitleRow<Trailing: View>: View {
    let title: String
    let collapseProgress: CGFloat
    let minimumHeight: CGFloat
    @ViewBuilder let trailing: () -> Trailing

    init(
        title: String,
        collapseProgress: CGFloat = 0,
        minimumHeight: CGFloat = 0,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.collapseProgress = collapseProgress
        self.minimumHeight = minimumHeight
        self.trailing = trailing
    }

    var body: some View {
        let titleBandHeight = CodeScreenMetrics.screenTitleLineHeight

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Text(title)
                    .accessibilityIdentifier("screen-title-\(title)")
                    .font(CodeTypography.screenTitle)
                    .foregroundStyle(.primary)
                    .frame(height: max(titleBandHeight, minimumHeight), alignment: .leading)
                    .scaleEffect(1 - (collapseProgress * 0.08), anchor: .leading)
                    .opacity(1 - (collapseProgress * 0.22))

                Spacer(minLength: 0)

                trailing()
                    .frame(height: max(titleBandHeight, minimumHeight), alignment: .center)
            }
            .frame(height: max(titleBandHeight, minimumHeight), alignment: .leading)

            Spacer()
                .frame(height: 8)
        }
    }
}

struct CodeSurface<Content: View>: View {
    let accent: Color
    let padding: CGFloat
    let showsBorder: Bool
    let content: Content

    init(
        accent: Color,
        padding: CGFloat = CodeScreenMetrics.cardPadding,
        showsBorder: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.accent = accent
        self.padding = padding
        self.showsBorder = showsBorder
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: CodeScreenMetrics.cardCornerRadius, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: CodeScreenMetrics.cardCornerRadius, style: .continuous)
                .strokeBorder(showsBorder ? Color(uiColor: .separator) : Color.clear, lineWidth: 1)
        )
    }
}

struct CodeHairline: View {
    var body: some View {
        Rectangle()
            .fill(Color(uiColor: .separator))
            .frame(height: 0.75)
            .frame(maxWidth: .infinity)
    }
}

/// Adaptive greys used for menus, tab-bar icons, navigation chrome, and any
/// glyph that is *not* tied to a code-section accent color. Designed so the
/// rendered color is never pure white or pure black in either appearance —
/// a soft near-label for selected/foreground chrome and an even softer near-
/// white for text/glyphs sitting on top of an accent fill.
extension UIColor {
    /// Soft adaptive grey for non-accent chrome (~88% of `.label`).
    /// Dark mode: warm near-white. Light mode: deep grey.
    static let appChrome = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(white: 0.88, alpha: 1)
            : UIColor(white: 0.18, alpha: 1)
    }

    /// Near-white for text/icons placed on top of an accent-filled background
    /// (e.g. selected chip capsules). Crisp contrast without going pure white.
    static let appChromeOnFill = UIColor(white: 0.96, alpha: 1)
}

extension Color {
    static var appChrome: Color { Color(uiColor: .appChrome) }
    static var appChromeOnFill: Color { Color(uiColor: .appChromeOnFill) }
}

struct CodeEyebrow: View {
    let text: String
    let accent: Color

    var body: some View {
        Text(text)
            .font(CodeTypography.sectionLabel)
            .foregroundStyle(accent)
            .textCase(.uppercase)
            .tracking(0.2)
    }
}

struct CodeMetaBadge: View {
    let text: String
    let accent: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(accent.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: CodeScreenMetrics.tileCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CodeScreenMetrics.tileCornerRadius, style: .continuous)
                    .strokeBorder(accent.opacity(0.28), lineWidth: 0.75)
            )
    }
}

struct CodeStatPill: View {
    let value: String
    let label: String
    let accent: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(uiColor: .tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: CodeScreenMetrics.tileCornerRadius, style: .continuous))
    }
}

struct CodeEmptyStateCard: View {
    let title: String
    let systemImage: String
    let description: String
    let accent: Color

    var body: some View {
        CodeSurface(accent: accent) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: systemImage)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                    Text(description)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

#if DEBUG
private struct BrowseViewPreviewContainer: View {
    @StateObject private var library = CodeLibraryViewModel.preview()

    var body: some View {
        BrowseView()
            .environmentObject(library)
            .preferredColorScheme(.light)
    }
}

private struct ChapterSectionsPreviewContainer: View {
    @StateObject private var library = CodeLibraryViewModel.preview()

    var body: some View {
        NavigationStack {
            if let chapter = library.chapters.first {
                ChapterSectionsView(chapter: chapter)
            } else {
                CodeEmptyStateCard(
                    title: "Loading Preview",
                    systemImage: "text.book.closed",
                    description: "The bundled code content is loading for the SwiftUI canvas.",
                    accent: Color(uiColor: library.accentColor())
                )
                .padding(20)
            }
        }
        .environmentObject(library)
        .preferredColorScheme(.light)
    }
}

#Preview("Browse") {
    BrowseViewPreviewContainer()
}

#Preview("Chapter Sections") {
    ChapterSectionsPreviewContainer()
}
#endif


struct CodeMainScreenToolbarTitle: ToolbarContent {
    let title: String
    var animatesChanges = false
    var alignment: Alignment = .bottom

    @ToolbarContentBuilder
    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            titleItem.sharedBackgroundVisibility(.hidden)
        } else {
            titleItem
        }
    }

    private var titleItem: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            CodeMainScreenTitleLabel(title: title, animatesChanges: animatesChanges, alignment: alignment)
        }
    }
}


struct CodeMainScreenTitleLabel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let animatesChanges: Bool
    var alignment: Alignment = .bottom

    var body: some View {
        ZStack(alignment: .leading) {
            Text(title)
                .font(CodeTypography.screenTitle)
                .foregroundStyle(.primary)
                .accessibilityIdentifier("screen-title-\(title)")
                .accessibilityAddTraits(.isHeader)
                .id(title)
                .transition(.asymmetric(
                    insertion: .move(edge: title == ReaderBrowseHeading.appendix.rawValue ? .bottom : .top).combined(with: .opacity),
                    removal: .move(edge: title == ReaderBrowseHeading.appendix.rawValue ? .bottom : .top).combined(with: .opacity)
                ))
        }
        .fixedSize(horizontal: true, vertical: false)
        .frame(height: CodeScreenMetrics.toolbarButtonSize, alignment: alignment)
        .clipped()
        .animation(animatesChanges && !reduceMotion ? .easeInOut(duration: 0.2) : nil, value: title)
    }
}


enum ReaderBrowseHeading: String {
    case chapters = "Chapters"
    case appendix = "Appendix"
}

private struct ReaderAppendixSectionHeading: View {
    let cardSpacing: CGFloat
    private var title: Text { Text(ReaderBrowseHeading.appendix.rawValue) }

    var body: some View {
        title.hidden()
            // Reserve the heading's space when the title scrolls behind the toolbar.
            .overlay {
                GeometryReader { proxy in
                    let cardTop = proxy.frame(in: .named("browseScroll")).maxY + cardSpacing
                    if !ReaderBrowseHeaderSelection.hasReachedCardTop(cardTop) {
                        title
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("reader-appendix-section-heading")
                    }
                }
            }
            .font(CodeTypography.screenTitle)
    }
}


struct ReaderBrowseHeadingBoundary: Equatable {
    let order: Int
    let heading: ReaderBrowseHeading
    let reachedCardTop: Bool

    init(order: Int, heading: ReaderBrowseHeading, cardTop: CGFloat) {
        self.order = order
        self.heading = heading
        self.reachedCardTop = ReaderBrowseHeaderSelection.hasReachedCardTop(cardTop)
    }
}

enum ReaderBrowseHeaderSelection {
    static let cardTopInset = CodeScreenMetrics.sectionSpacingBelowEyebrow

    static func hasReachedCardTop(_ cardTop: CGFloat) -> Bool {
        cardTop <= cardTopInset
    }

    static func heading(at boundaries: [ReaderBrowseHeadingBoundary]) -> ReaderBrowseHeading {
        let ordered = boundaries.sorted { $0.order < $1.order }
        return ordered.last(where: \.reachedCardTop)?.heading
            ?? ordered.first?.heading
            ?? .chapters
    }
}

private struct ReaderBrowseHeadingPreferenceKey: PreferenceKey {
    static var defaultValue: [ReaderBrowseHeadingBoundary] = []

    static func reduce(value: inout [ReaderBrowseHeadingBoundary], nextValue: () -> [ReaderBrowseHeadingBoundary]) {
        value.append(contentsOf: nextValue())
    }
}
