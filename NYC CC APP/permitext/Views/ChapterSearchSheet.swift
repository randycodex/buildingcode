import SwiftUI

struct ChapterSearchSourceEntry: Identifiable, Hashable, Sendable {
    let sectionID: Int64
    let sectionNumber: String
    let title: String
    let anchorID: String?
    let displayText: String?

    var id: String {
        "\(sectionID):\(anchorID ?? sectionNumber)"
    }

    init(
        sectionID: Int64,
        sectionNumber: String,
        title: String,
        anchorID: String?,
        displayText: String? = nil
    ) {
        self.sectionID = sectionID
        self.sectionNumber = sectionNumber
        self.title = title
        self.anchorID = anchorID
        self.displayText = displayText
    }
}

struct ChapterSearchIndexedEntry: Identifiable, Hashable, Sendable {
    let sectionID: Int64
    let sectionNumber: String
    let title: String
    let anchorID: String?
    let displayText: String
    let searchText: String

    var id: String {
        "\(sectionID):\(anchorID ?? sectionNumber)"
    }
}

struct ChapterSearchResult: Identifiable, Hashable, Sendable {
    let sectionID: Int64
    let sectionNumber: String
    let title: String
    let anchorID: String?
    let snippet: String

    var id: String {
        "\(sectionID):\(anchorID ?? sectionNumber)"
    }
}

enum ChapterSearchIndex {
    static func sectionIDsNeedingDetails(in entries: [ChapterSearchSourceEntry]) -> [Int64] {
        Set(entries.lazy.filter { $0.displayText == nil }.map(\.sectionID)).sorted()
    }

    static func build(entries: [ChapterSearchSourceEntry], details: [ReaderSectionDetail]) -> [ChapterSearchIndexedEntry] {
        let detailByID = Dictionary(details.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var index: [ChapterSearchIndexedEntry] = []
        index.reserveCapacity(entries.count)
        for entry in entries {
            guard !Task.isCancelled else { return [] }
            let detail = detailByID[entry.sectionID]
            let text = entry.displayText ?? detail.map(searchableText(for:)) ?? ""
            let title = entry.displayText == nil ? detail?.title ?? entry.title : entry.title
            index.append(ChapterSearchIndexedEntry(
                sectionID: entry.sectionID, sectionNumber: entry.sectionNumber, title: title,
                anchorID: entry.anchorID, displayText: text,
                searchText: normalizedSearchText("\(entry.sectionNumber) \(title) \(text)")
            ))
        }
        return index
    }

    static func matches(_ query: String, in entries: [ChapterSearchIndexedEntry]) -> [ChapterSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = normalizedSearchText(trimmed).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return [] }

        var fuzzy = NativeReaderSearchIndex.FuzzyQuery(trimmed)
        func containsMatch(_ text: String) -> Bool {
            let range = (text as NSString).range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive])
            return (range.location != NSNotFound && range.length > 0) || !fuzzy.ranges(in: text).isEmpty
        }

        var matches: [(result: ChapterSearchResult, titleMatch: Bool)] = []
        for entry in entries {
            guard !Task.isCancelled else { return [] }
            guard tokens.allSatisfy({ entry.searchText.contains($0) }) || containsMatch(entry.searchText) else { continue }
            let result = ChapterSearchResult(sectionID: entry.sectionID, sectionNumber: entry.sectionNumber,
                title: entry.title, anchorID: entry.anchorID, snippet: snippet(in: entry.displayText, query: trimmed))
            matches.append((result, containsMatch(entry.title)))
        }
        guard !Task.isCancelled else { return [] }
        return matches.sorted { lhs, rhs in
            if lhs.titleMatch != rhs.titleMatch { return lhs.titleMatch }
            return lhs.result.sectionNumber.compare(rhs.result.sectionNumber, options: [.numeric, .caseInsensitive]) == .orderedAscending
        }.map { $0.result }
    }

    private static func searchableText(for detail: ReaderSectionDetail) -> String {
        var parts = [
            detail.title,
            detail.officialText
        ]

        for block in detail.contentBlocks {
            if let plainText = block.plainText {
                parts.append(plainText)
            }
            if let html = block.html {
                parts.append(plainText(fromHTML: html))
            }
            if let caption = block.caption {
                parts.append(caption)
            }
            if let tableID = block.tableID,
               let table = detail.tableBlocks.first(where: { $0.id == tableID }) {
                parts.append(searchableText(for: table))
            }
        }

        for table in detail.tableBlocks {
            parts.append(searchableText(for: table))
        }

        for figure in detail.figures + detail.customDiagrams {
            parts.append(figure.titleText)
        }

        return parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    private static func searchableText(for table: CodeTableBlock) -> String {
        var parts: [String] = []
        if let caption = table.caption {
            parts.append(caption)
        }
        parts.append(contentsOf: table.cells.map { cell in
            cell.plainText.isEmpty ? plainText(fromHTML: cell.html) : cell.plainText
        })
        parts.append(contentsOf: table.footnotes)
        return parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func plainText(fromHTML html: String) -> String {
        html
            .replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"</(p|div|li|tr|h[1-6])>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }

    private static func normalizedSearchText(_ text: String) -> String {
        text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func snippet(in text: String, query: String) -> String {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return "" }

        func range(of term: String) -> Range<String.Index>? {
            trimmedText.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        }
        guard let range = range(of: query) ?? query.split(whereSeparator: \.isWhitespace).lazy.compactMap({ range(of: String($0)) }).first else {
            return String(trimmedText.prefix { !$0.isNewline })
        }

        let nsText = trimmedText as NSString
        let match = NSRange(range, in: trimmedText)
        let start = max(0, match.location - 55)
        let end = min(nsText.length, NSMaxRange(match) + 85)
        let slice = nsText.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
        var value = nsText.substring(with: slice)
        if slice.location > 0 { value = "…" + value }
        if NSMaxRange(slice) < nsText.length { value += "…" }
        return value.replacingOccurrences(of: "\n", with: " ")
    }
}

struct ChapterSearchSheet: View {
    let title: String
    let entries: [ChapterSearchSourceEntry]
    @Binding var query: String
    let onSelect: (ChapterSearchSourceEntry) -> Void
    var isInline = false
    var usesReaderBottomBar = false
    var onClose: (() -> Void)? = nil
    @State private var activeResultID: String?
    @State private var showsMatchList = false
    @State private var selectedListResult: ChapterSearchResult?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: CodeLibraryViewModel
    @State private var indexedEntries: [ChapterSearchIndexedEntry] = []
    @State private var isLoading = true
    @State private var indexRevision = 0
    @State private var matchedResults: [ChapterSearchResult] = []
    @State private var appliedRequest: SearchRequest?
    @State private var submittedQuery: String?
    @FocusState private var isSearchFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct SearchRequest: Equatable {
        let query: String
        let indexRevision: Int
    }

    private var request: SearchRequest {
        SearchRequest(query: trimmedQuery, indexRevision: indexRevision)
    }

    private var results: [ChapterSearchResult] {
        appliedRequest == request && !isLoading ? matchedResults : []
    }

    private var isSearching: Bool {
        isLoading || (!trimmedQuery.isEmpty && appliedRequest != request)
    }

    var body: some View {
        Group {
            if isInline {
                ChapterFindControls(
                    query: $query, matchCount: results.count,
                    activeIndex: results.firstIndex(where: { $0.id == activeResultID }),
                    isSearching: isSearching,
                    onPrevious: { navigateResult(offset: -1) },
                    onNext: { navigateResult(offset: activeResultID == nil ? 0 : 1) },
                    onSubmit: {
                        if isSearching && !trimmedQuery.isEmpty { submittedQuery = trimmedQuery }
                        else { navigateResult(offset: 0) }
                    },
                    onClose: { query = ""; onClose?() },
                    usesReaderBottomBar: usesReaderBottomBar,
                    onShowMatches: { showsMatchList = true }
                )
            } else {
                VStack(spacing: 0) {
                    searchHeader
                    Divider()
                    searchContent
                }
                .background(Color(uiColor: .systemBackground))
                .onAppear { isSearchFocused = true }
            }
        }
        .task(id: entries) { await loadIndex() }
        .task(id: request) { [request] in await match(request) }
        .onChange(of: query) { _, _ in
            activeResultID = nil
            if submittedQuery != trimmedQuery { submittedQuery = nil }
        }
        .sheet(isPresented: $showsMatchList, onDismiss: {
            if let result = selectedListResult {
                selectedListResult = nil
                selectResult(result)
            }
        }) {
            let matches = results
            ChapterFindMatchesSheet(rows: matches.map { result in
                ChapterFindMatchRow(id: result.id, title: "\(result.sectionNumber) \(result.title)",
                                    snippet: result.snippet, detail: nil)
            }) { id in
                selectedListResult = matches.first { $0.id == id }
                showsMatchList = false
            }
        }
    }

    private func navigateResult(offset: Int) {
        let matches = results
        guard !matches.isEmpty else { return }
        let index = matches.firstIndex(where: { $0.id == activeResultID }) ?? 0
        selectResult(matches[(index + offset + matches.count) % matches.count])
    }

    private func selectResult(_ result: ChapterSearchResult) {
        activeResultID = result.id
        onSelect(ChapterSearchSourceEntry(sectionID: result.sectionID, sectionNumber: result.sectionNumber,
            title: result.title, anchorID: result.anchorID))
    }

    private var searchHeader: some View {
        HStack(spacing: 12) {
            CodeSearchBar(showsClearButton: !query.isEmpty, clearTitle: "Clear chapter search", clear: { query = "" }, isFocused: isSearchFocused) { _ in
                TextField("Search this chapter", text: $query)
                    .focused($isSearchFocused)
            }

            Button {
                dismiss()
            } label: {
                ToolbarActionIcon(systemImage: "xmark").codeLiquidGlassCircle()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close search")
        }
        .padding(.horizontal, CodeScreenMetrics.bottomControlHorizontalPadding)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private var searchContent: some View {
        if isSearching {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if trimmedQuery.isEmpty {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if results.isEmpty {
            ContentUnavailableView.search(text: trimmedQuery)
        } else {
            List(results) { result in
                Button {
                    onSelect(
                        ChapterSearchSourceEntry(
                            sectionID: result.sectionID,
                            sectionNumber: result.sectionNumber,
                            title: result.title,
                            anchorID: result.anchorID
                        )
                    )
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(highlightedSearchText(displayTitle(for: result)))
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)

                        Text(highlightedSearchText(result.snippet))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
        }
    }

    private func loadIndex() async {
        guard !Task.isCancelled else { return }
        isLoading = true
        appliedRequest = nil
        indexRevision += 1
        let entries = entries
        let sectionIDs = ChapterSearchIndex.sectionIDsNeedingDetails(in: entries)
        let details = sectionIDs.isEmpty ? [] : await library.loadSectionDetailsAsync(sectionIDs: sectionIDs)
        guard !Task.isCancelled else { return }
        let work = Task.detached(priority: .userInitiated) {
            ChapterSearchIndex.build(entries: entries, details: details)
        }
        let index = await withTaskCancellationHandler {
            await work.value
        } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return }
        indexedEntries = index
        isLoading = false
        indexRevision += 1
    }

    private func match(_ search: SearchRequest) async {
        guard !isLoading, !Task.isCancelled, request == search else { return }
        let entries = indexedEntries
        let matches: [ChapterSearchResult]
        if search.query.isEmpty {
            matches = []
        } else {
            let work = Task.detached(priority: .userInitiated) {
                ChapterSearchIndex.matches(search.query, in: entries)
            }
            matches = await withTaskCancellationHandler {
                await work.value
            } onCancel: { work.cancel() }
        }
        guard !Task.isCancelled, !isLoading, request == search else { return }
        matchedResults = matches
        appliedRequest = search
        if submittedQuery == search.query {
            submittedQuery = nil
            if let first = matches.first { selectResult(first) }
        }
    }

    private func displayTitle(for result: ChapterSearchResult) -> String {
        let sectionNumber = result.sectionNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = result.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sectionNumber.isEmpty else { return title }
        guard !title.isEmpty else { return sectionNumber }

        let normalizedTitle = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let normalizedSection = sectionNumber.lowercased()

        if normalizedTitle.hasPrefix(normalizedSection)
            || normalizedTitle.hasPrefix("section \(normalizedSection)")
            || normalizedTitle.hasPrefix("section bc \(normalizedSection)")
            || normalizedTitle.hasPrefix("section mc \(normalizedSection)")
            || normalizedTitle.hasPrefix("section pc \(normalizedSection)")
            || normalizedTitle.hasPrefix("section fc \(normalizedSection)") {
            return title
        }

        return "\(sectionNumber) \(title)"
    }

    private func highlightedSearchText(_ text: String) -> AttributedString {
        var attributed = AttributedString(text)
        let tokens = trimmedQuery
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { !$0.isEmpty }

        guard !tokens.isEmpty else { return attributed }

        for token in tokens {
            var searchRange = attributed.startIndex..<attributed.endIndex
            while let range = attributed[searchRange].range(of: token, options: [.caseInsensitive, .diacriticInsensitive]) {
                attributed[range].underlineStyle = .single
                attributed[range].foregroundColor = UIColor(Color.primary)
                searchRange = range.upperBound..<attributed.endIndex
            }
        }

        return attributed
    }
}

private struct ReaderChapterFindOwnerKey: EnvironmentKey {
    static let defaultValue: Binding<UUID?>? = nil
}

extension EnvironmentValues {
    var readerChapterFindOwner: Binding<UUID?>? {
        get { self[ReaderChapterFindOwnerKey.self] }
        set { self[ReaderChapterFindOwnerKey.self] = newValue }
    }
}

extension View {
    func chapterFindBar<Bar: View>(isPresented: Bool, @ViewBuilder bar: @escaping (Bool) -> Bar) -> some View {
        modifier(ChapterFindPlacement(isPresented: isPresented, bar: bar))
    }
}

private struct ChapterFindPlacement<Bar: View>: ViewModifier {
    @Environment(\.readerChapterFindOwner) private var readerOwner
    @State private var owner = UUID()
    let isPresented: Bool
    let bar: (Bool) -> Bar

    func body(content: Content) -> some View {
        if let readerOwner {
            content.overlay(alignment: .bottom) {
                if isPresented {
                    bar(true)
                        .padding(.top, CodeScreenMetrics.readerControlsTopPadding)
                        .codePlacementAboveTabBar()
                        .onAppear { readerOwner.wrappedValue = owner }
                        .onDisappear {
                            if readerOwner.wrappedValue == owner { readerOwner.wrappedValue = nil }
                        }
                }
            }
        } else {
            content.codePinnedTopBar {
                if isPresented { bar(false) }
            }
        }
    }
}

struct ChapterFindControls: View {
    @Binding var query: String
    let matchCount: Int
    let activeIndex: Int?
    let isSearching: Bool
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onSubmit: () -> Void
    let onClose: () -> Void
    var usesReaderBottomBar = false
    var onShowMatches: (() -> Void)? = nil
    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if usesReaderBottomBar {
                controls
                    .padding(.horizontal, 4)
                    .frame(minHeight: CodeScreenMetrics.bottomControlHeight)
                    .background { GlassInputBacking(shape: Capsule(), isFocused: isFocused) }
                    .codeLiquidGlassCapsule()
            } else {
                controls
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, CodeScreenMetrics.readerHorizontalPadding)
                    .padding(.vertical, 6)
                    .background(Color(uiColor: .systemBackground))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chapter-find-controls")
        .onAppear { isFocused = true }
    }

    private var controls: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize, !query.isEmpty {
                VStack(spacing: 0) {
                    HStack(spacing: 0) { queryField; closeButton }
                    HStack(spacing: 0) { Spacer(minLength: 0); matchControls; Spacer(minLength: 0) }
                }
            } else {
                HStack(spacing: 0) {
                    queryField
                    if !query.isEmpty { matchControls }
                    closeButton
                }
            }
        }
        .font(.subheadline)
    }

    private var queryField: some View {
        TextField("Find in chapter", text: $query)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .focused($isFocused)
            .accessibilityLabel("Find in this chapter")
            .onSubmit { isFocused = false; onSubmit() }
            .padding(.leading, 12)
            .frame(minWidth: 60, minHeight: 44)
    }

    private var closeButton: some View {
        findButton("Close chapter find", icon: "xmark", action: onClose)
    }

    private var matchLabel: String {
        if let activeIndex { return "\(activeIndex + 1) of \(matchCount)" }
        return matchCount == 1 ? "1 match" : "\(matchCount) matches"
    }

    private var matchControls: some View {
        HStack(spacing: 0) {
            if isSearching {
                ProgressView().controlSize(.small).padding(.horizontal, 4)
                    .accessibilityLabel("Searching this chapter")
            } else if let onShowMatches, matchCount > 0 {
                Button {
                    isFocused = false
                    onShowMatches()
                } label: {
                    Label(matchLabel, systemImage: "list.bullet")
                        .font(.caption.monospacedDigit())
                        .fixedSize()
                        .padding(.horizontal, 5)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show chapter matches")
                .accessibilityValue(matchLabel)
            } else {
                Text(matchLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .padding(.horizontal, 4)
            }
            findButton("Previous match", icon: "chevron.up", disabled: matchCount == 0 || isSearching, action: onPrevious)
            findButton("Next match", icon: "chevron.down", disabled: matchCount == 0 || isSearching, action: onNext)
        }
    }

    private func findButton(_ title: String, icon: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button { isFocused = false; action() } label: {
            ToolbarActionIcon(systemImage: icon)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(title)
    }
}

struct ChapterFindMatchRow: Identifiable {
    let id: String
    let title: String
    let snippet: String
    let detail: String?
}

struct ChapterListBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if colorScheme == .dark {
            content.presentationBackground(Color(white: 0.11))
        } else {
            content
        }
    }
}

struct ChapterFindMatchesSheet: View {
    let rows: [ChapterFindMatchRow]
    let onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .caption) private var numberWidth = 26.0

    var body: some View {
        NavigationStack {
            List(Array(rows.enumerated()), id: \.element.id) { index, row in
                Button { onSelect(row.id) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1).")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: numberWidth, alignment: .trailing)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(row.title).font(.subheadline.weight(.semibold))
                            if !row.snippet.isEmpty {
                                Text(row.snippet).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                            }
                            if let detail = row.detail {
                                Text(detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("chapter-find-match-\(index + 1)")
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle("Search Results")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityAction(.escape) { dismiss() }
        }
        .modifier(ChapterListBackground())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

struct ChapterReaderToolbarActions: ToolbarContent {
    let canOpenSections: Bool
    let onSections: () -> Void
    let onSearch: () -> Void
    @Environment(\.isEvidenceReaderCard) private var isEvidenceReaderCard

    var body: some ToolbarContent {
        if !isEvidenceReaderCard {
            toolbarButtons
        }
    }

    private var toolbarButtons: some ToolbarContent {
        IconToolbarGroup {
            Button(action: onSections) {
                ToolbarActionIcon(systemImage: "line.3.horizontal.decrease")
            }
            .disabled(!canOpenSections)
            .accessibilityLabel("Sections")
            .accessibilityHint("Open the list of sections in this chapter")
            .accessibilityIdentifier("chapter-sections-toolbar")

            Button(action: onSearch) {
                ToolbarActionIcon(systemImage: "text.page.badge.magnifyingglass")
            }
            .accessibilityLabel("Search this chapter")
        }
    }
}

struct ChapterExpansion {
    var chapterID: Int64?
    var expanded = Set<String>()
}

struct ChapterOutline {
    struct Entry: Identifiable {
        let row: ChapterSectionPickerRow
        let ancestors: [String]
        let hasChildren: Bool
        var id: String { row.id }
    }

    let entries: [Entry]
    let current: Entry?

    init(rows: [ChapterSectionPickerRow]) {
        var stack: [ChapterSectionPickerRow] = []
        var result: [Entry] = []
        for (index, row) in rows.enumerated() {
            while let parent = stack.last, parent.depth >= row.depth { stack.removeLast() }
            let hasChildren = index + 1 < rows.count && rows[index + 1].depth > row.depth
            result.append(Entry(row: row, ancestors: stack.map(\.id), hasChildren: hasChildren))
            stack.append(row)
        }
        entries = result
        current = result.first { $0.row.isCurrent }
    }

    func visible(expanded: Set<String>, query: String) -> [Entry] {
        entries.filter { entry in
            if query.isEmpty { return entry.ancestors.allSatisfy(expanded.contains) }
            return entry.row.title.localizedStandardContains(query)
                || entry.row.number?.localizedStandardContains(query) == true
        }
    }
}

struct ChapterSectionPicker: View {
    let chapter: CodeChapter
    let rows: [ChapterSectionPickerRow]
    let accent: Color
    @Binding var expansion: ChapterExpansion
    let onClose: () -> Void
    @State private var search = ""

    var body: some View {
        let header = rows.first.flatMap { row in
            row.depth == 0 && (row.title == chapter.title || row.title.lowercased().hasPrefix("chapter ") || row.title.lowercased().hasPrefix("appendix ")) ? row : nil
        }
        let outline = ChapterOutline(rows: header == nil ? rows : Array(rows.dropFirst()))
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = outline.visible(expanded: expansion.expanded, query: query)
        NavigationStack {
            VStack(spacing: 0) {
                let label = chapter.title.isEmpty ? chapter.displayLabel : "\(chapter.displayLabel) · \(chapter.title)"
                Button { header?.action() } label: {
                    Text(header?.title ?? label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(header?.isCurrent == true ? accent : Color.primary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .disabled(header == nil)
                .accessibilityAddTraits(.isHeader)
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Find a section", text: $search)
                        .autocorrectionDisabled()
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("Clear search")
                    }
                }
                .padding(10)
                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal)
                .padding(.vertical, 8)
                ScrollViewReader { proxy in
                    List(visible) { entry in
                        sectionRow(entry, searching: !query.isEmpty)
                            .id(entry.id)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                    .accessibilityIdentifier("chapter-sections-list")
                    .overlay {
                        if visible.isEmpty && !query.isEmpty { Text("No matching sections").foregroundStyle(.secondary) }
                    }
                    .task(id: query) {
                        if query.isEmpty {
                            if expansion.chapterID != chapter.id { expansion = ChapterExpansion(chapterID: chapter.id) }
                            expansion.expanded.formUnion(outline.current?.ancestors ?? [])
                        }
                        // Let the List register newly expanded descendants before scrolling.
                        try? await Task.sleep(for: .milliseconds(60))
                        guard !Task.isCancelled else { return }
                        if query.isEmpty, let current = outline.current {
                            proxy.scrollTo(current.id, anchor: .center)
                        } else if let first = visible.first {
                            proxy.scrollTo(first.id, anchor: .top)
                        }
                    }
                }
            }
            .navigationTitle("Sections")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onClose) { Image(systemName: "xmark") }
                        .accessibilityLabel("Close sections")
                }
            }
            .accessibilityAction(.escape, onClose)
        }
        .modifier(ChapterListBackground())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func sectionRow(_ entry: ChapterOutline.Entry, searching: Bool) -> some View {
        let expanded = expansion.expanded.contains(entry.id)
        let row = entry.row
        return HStack(spacing: 0) {
            if !searching && entry.hasChildren {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        if expanded { expansion.expanded.remove(entry.id) }
                        else { expansion.expanded.insert(entry.id) }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel((expanded ? "Collapse " : "Expand ") + row.title)
            }
            Button(action: row.action) {
                HStack {
                    Text(row.title)
                        .font(.subheadline.weight(row.isCurrent || row.depth <= 1 ? .semibold : .regular))
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    if row.isCurrent { Image(systemName: "checkmark").font(.caption.bold()) }
                }
                .foregroundStyle(row.isCurrent ? accent : Color.primary)
                .padding(.leading, searching ? 12 : (entry.hasChildren ? 0 : 44))
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityValue(row.isCurrent ? "Current section" : "")
        }
        .buttonStyle(.plain)
        .padding(.leading, searching ? 0 : CGFloat(min(entry.ancestors.count, 4)) * 12)
        .listRowInsets(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 16))
        .listRowBackground(row.isCurrent ? accent.opacity(0.12) : Color.clear)
    }
}

struct ReaderSheetSurface: View {
    static let cornerRadius: CGFloat = 34

    var body: some View {
        Color(uiColor: .secondarySystemGroupedBackground)
            .opacity(0.80)
            .codeLiquidGlassRoundedRectangle(cornerRadius: Self.cornerRadius)
    }
}

extension View {
    func readerSheetSurface() -> some View {
        presentationBackground { ReaderSheetSurface() }
            .presentationCornerRadius(ReaderSheetSurface.cornerRadius)
    }
}

struct ChapterSectionPickerRow: Identifiable {
    let id: String
    let number: String?
    let title: String
    let depth: Int
    let isCurrent: Bool
    let action: () -> Void

    nonisolated static func depth(title: String, sectionNumber: String?, fallback: Int) -> Int {
        let headingWord = title.split(whereSeparator: \.isWhitespace).first?.uppercased()
        if headingWord == "CHAPTER" || headingWord == "APPENDIX" { return 0 }

        // Some authored chapters use the same HTML heading level for the
        // chapter, section groups, provisions and subprovisions.
        let numberDepth = sectionNumber?.split { $0 == "." || $0 == "(" }.count ?? 0
        if numberDepth >= 2 { return numberDepth }
        switch headingWord {
        case "SECTION", "ARTICLE", "SUBCHAPTER", "SUBARTICLE", "PART", "EBC", "BC", "PC", "MC", "FGC":
            return 1
        default:
            return fallback
        }
    }
}
