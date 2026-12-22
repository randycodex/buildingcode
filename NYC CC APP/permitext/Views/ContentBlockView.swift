import os.signpost
import SwiftUI
import WebKit

private enum ContentBlockHTMLAssetResolver {
    static func resolveSharedAssetPaths(in html: String, baseURL: URL?) -> String {
        guard let baseURL else {
            return html.replacingOccurrences(
                of: #"(?i)(["'(=]\s*)(?:\.\./)+assets/"#,
                with: "$1assets/",
                options: .regularExpression
            )
        }

        let assetRoot = baseURL
            .appendingPathComponent("assets", isDirectory: true)
            .absoluteString

        return html
            .replacingOccurrences(
                of: #"(?i)(["'(=]\s*)(?:\.\./)+assets/"#,
                with: "$1\(assetRoot)",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"(?i)(["'(=]\s*)assets/"#,
                with: "$1\(assetRoot)",
                options: .regularExpression
            )
    }
}

struct ContentBlockListView: View {
    let detail: ReaderSectionDetail
    let fallbackText: NSAttributedString
    var onOpenImage: ((UIImage) -> Void)?
    var onContentTap: (() -> Void)? = nil
    var onSelectionChange: ((Bool) -> Void)? = nil
    var isSavedEvidencePreview = false
    var searchResultAccent: UIColor? = nil

    @EnvironmentObject private var library: CodeLibraryViewModel
    private var htmlStore: PublishedHTMLContentStore {
        ContentBlockHTMLStoreCache.shared.store(
            for: library.selectedVersion?.authoredHTMLBundlePath
        )
    }

    private var htmlBaseURL: URL? {
        htmlStore.readAccessURL()
    }

    var body: some View {
        if detail.contentBlocks.isEmpty {
            AttributedTextView(
                attributedText: tintSearchResult(fallbackText),
                onOpenImage: onOpenImage,
                onContentTap: onContentTap,
                onSelectionChange: onSelectionChange
            )
        } else {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(detail.contentBlocks) { block in
                    switch block.kind {
                    case .html:
                        if let caption = tableCaptionText(for: block) {
                            TableCaptionTextView(text: caption)
                        } else {
                            AttributedTextView(
                                attributedText: tintSearchResult(attributedText(for: block)),
                                onOpenImage: onOpenImage,
                                onContentTap: onContentTap,
                                onSelectionChange: onSelectionChange
                            )
                        }
                    case .table:
                        if let tableID = block.tableID,
                           let table = detail.tableBlocks.first(where: { $0.id == tableID }) {
                            TableBlockView(table: table, baseURL: htmlBaseURL)
                        } else if let html = block.html, !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            RawTableBlockView(htmlFragment: html, tableID: block.id, baseURL: htmlBaseURL)
                        } else {
                            MissingTableBlockView(tableID: block.tableID ?? "")
                        }
                    case .image:
                        if let imageURL = imageURL(for: block) {
                            ImageBlockView(
                                imageURL: imageURL,
                                caption: block.caption
                            )
                        } else {
                            ImageBlockPlaceholderView(imageID: block.imageID ?? "", caption: block.caption)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func tintSearchResult(_ source: NSAttributedString) -> NSAttributedString {
        guard let searchResultAccent else { return source }
        return NativeReaderSavedText.searchResult().applying(to: source, address: .init(block: 0), accent: searchResultAccent)
    }

    private func attributedText(for block: CodeContentBlock) -> NSAttributedString {
        let text = block.plainText ?? block.html ?? ""
        if let html = block.html, !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let rendered = library.renderHTMLTextBlock(html, fallbackText: text)
            // Some bundled passage fragments end with the next code section's
            // structural heading. It belongs in the chapter, outside the preview.
            if isSavedEvidencePreview,
               html.range(of: #"<h6\b[^>]*>\s*(?:<a\b[^>]*>\s*</a>\s*)?Section\s+"#,
                          options: [.regularExpression, .caseInsensitive]) != nil,
               let boundary = rendered.string.range(of: #"(?:^|\n)\s*Section\s+(?:[A-Z][A-Z0-9-]*\s+)?[A-Z]?\d+(?:[-.]\d+)*:[^\n]+\s*$"#,
                                                    options: [.regularExpression, .caseInsensitive]) {
                let range = rendered.string.startIndex..<boundary.lowerBound
                return rendered.attributedSubstring(from: NSRange(range, in: rendered.string))
            }
            return rendered
        }
        return library.renderPlainTextBlock(text)
    }

    private func tableCaptionText(for block: CodeContentBlock) -> String? {
        let text = (block.plainText ?? block.html ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.range(of: #"^Table\s+[A-Z]?\d+"#, options: [.regularExpression, .caseInsensitive]) != nil else {
            return nil
        }
        return text
    }

    private func imageURL(for block: CodeContentBlock) -> URL? {
        guard let imageID = block.imageID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !imageID.isEmpty,
              let readAccessURL = htmlStore.readAccessURL()
        else {
            return nil
        }

        if let manifestURL = PublishedHTMLContentStore.resolvedImageURL(imageID: imageID, readAccessURL: readAccessURL) {
            os_signpost(.event, log: AppSignpost.reader, name: "imageResolve", "%{public}s", "manifest")
            return manifestURL
        }

        os_signpost(.event, log: AppSignpost.reader, name: "imageResolve", "%{public}s", "probe")
        return ContentBlockImageURLCache.shared.resolvedURL(
            imageID: imageID,
            readAccessURL: readAccessURL,
            candidates: { resolvedImageCandidates(for: imageID, relativeTo: readAccessURL) }
        )
    }

    private func resolvedImageCandidates(for imageID: String, relativeTo readAccessURL: URL) -> [URL] {
        let normalizedImageID = imageID
            .replacingOccurrences(
                of: #"(?i)^(?:\.\./)+assets/"#,
                with: "",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"(?i)^assets/"#,
                with: "",
                options: .regularExpression
            )
        let directURL = readAccessURL.appendingPathComponent(imageID)
        let assetDirectoryURL = readAccessURL.appendingPathComponent("assets", isDirectory: true)
        let assetURL = assetDirectoryURL.appendingPathComponent(normalizedImageID)

        let baseName = URL(fileURLWithPath: normalizedImageID).deletingPathExtension().lastPathComponent
        let fallbackExtensions = ["png", "jpg", "jpeg", "gif", "webp"]
        let fallbackURLs = fallbackExtensions.flatMap { ext in
            [
                readAccessURL.appendingPathComponent("\(baseName).\(ext)"),
                assetDirectoryURL.appendingPathComponent("\(baseName).\(ext)")
            ]
        }

        return [directURL, assetURL] + fallbackURLs
    }
}

private struct MissingTableBlockView: View {
    let tableID: String

    var body: some View {
        CodeSurface(accent: Color.secondary, padding: 12) {
            HStack(spacing: 8) {
                Image(systemName: "tablecells")
                    .font(.headline)
                Text(tableID.isEmpty ? "Table" : tableID)
                    .font(.headline)
            }

            Text("Table data is missing from the imported source.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

func isNativeSimpleTable(_ table: CodeTableBlock) -> Bool {
    guard table.columnCount <= 6 else { return false }
    for cell in table.cells {
        if cell.rowSpan > 1 || cell.columnSpan > 1 { return false }
        if let background = cell.backgroundColorHex,
           background.caseInsensitiveCompare("#F3F4F6") != .orderedSame {
            return false
        }
        if cell.textColorHex != nil { return false }
        if cell.fontSize != nil { return false }
        if hasCustomTableBorders(cell.borders) { return false }
        if cell.html.range(
            of: #"<(?!/?(?:strong|br)\b)[^>]+>"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil {
            return false
        }
    }
    return true
}

private func hasCustomTableBorders(_ borders: CodeTableCellBorders) -> Bool {
    [borders.left, borders.right, borders.top, borders.bottom].contains { border in
        if border.isHidden {
            return true
        }
        let usesStandardWidth = border.width == nil || border.width == 1
        let usesStandardColor = border.colorHex == nil
            || border.colorHex?.caseInsensitiveCompare("#9CA3AF") == .orderedSame
        let usesStandardStyle = border.style == nil
            || border.style?.caseInsensitiveCompare("solid") == .orderedSame
        return !usesStandardWidth || !usesStandardColor || !usesStandardStyle
    }
}

private struct SimpleTableBlockView: View {
    let table: CodeTableBlock

    var body: some View {
        let cellsByPosition = Dictionary(uniqueKeysWithValues: table.cells.map { ("\($0.row)-\($0.column)", $0) })
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(0..<table.rowCount, id: \.self) { row in
                GridRow {
                    ForEach(0..<table.columnCount, id: \.self) { column in
                        let cell = cellsByPosition["\(row)-\(column)"]
                        Text(cell?.plainText ?? "")
                            .font(cell?.isBold == true ? .body.weight(.semibold) : .body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                cell?.backgroundColorHex == nil
                                    ? Color.clear
                                    : Color.secondary.opacity(0.08)
                            )
                            .overlay(alignment: .bottom) {
                                Color(uiColor: .separator).frame(height: 0.5)
                            }
                            .overlay(alignment: .trailing) {
                                Color(uiColor: .separator).frame(width: 0.5)
                            }
                    }
                }
            }
        }
    }
}

private struct TableBlockView: View {
    let table: CodeTableBlock
    let baseURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let caption = table.caption, !caption.isEmpty {
                Text(caption)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }

            Group {
                if isNativeSimpleTable(table) {
                    ScrollView(.horizontal) {
                        SimpleTableBlockView(table: table)
                            .frame(minWidth: CGFloat(max(table.columnCount, 1)) * 132)
                    }
                    .scrollIndicators(.visible)
                } else {
                    TableHTMLView(html: TableHTMLRenderer.html(for: table), tableID: table.id, baseURL: baseURL)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(Array(table.footnotes.enumerated()), id: \.offset) { _, footnote in
                Text(footnote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// NYC DOB 2014 Chapters 7 and 10, checked against LL 141/2013.
// Reader presentation only. Keep the signed-off source and saved research snapshots intact.
enum DOB2014ReaderTables {
    private static let partitions = "nyc-2014-table-bc-7-715-5"
    private static let seats = "nyc-2014-table-bc-10-1028-6-2"
    private static let beams = "nyc-2014-table-bc-7-721-2-3-3"
    private static let threshold = "Equal to or greater than"
    private static let fraction = "<sup>3</sup>/<sub>4</sub>"

    private static func beamHTML(_ html: String) -> String {
        html.replacingOccurrences(of: "5<br>7 ≥ 10", with: "5<br>7<br>≥ 10")
            .replacingOccurrences(of: fraction + fraction, with: fraction + "<br>" + fraction)
            .replacingOccurrences(of: "—<br>1" + fraction + "1", with: "—<br>1" + fraction + "<br>1")
            .replacingOccurrences(of: "—<br>3 1" + fraction, with: "—<br>3<br>1" + fraction)
    }

    static func cellHTML(_ value: String, tableID: String, row: Int, column: Int) -> String {
        switch (tableID, row, column) {
        case (partitions, 4, 2) where value.isEmpty: return "1"
        case (seats, 6, 0) where value == threshold: return threshold + " 25,000"
        case (beams, 2...3, 1...6): return beamHTML(value)
        default: return value
        }
    }

    static func html(_ source: String) -> String {
        guard source.contains("nyc-2014-table-bc-") else { return source }
        var result = source
        for id in [partitions, seats, beams] {
            guard let start = result.range(of: "<table data-table-id=\"\(id)\">"),
                  let end = result.range(of: "</table>", range: start.upperBound..<result.endIndex)
            else { continue }
            let range = start.upperBound..<end.lowerBound
            let body = String(result[range])
            let replacement: String
            switch id {
            case partitions:
                replacement = body.replacingOccurrences(of: "<td>Fire partitions</td><td></td>",
                                                       with: "<td>Fire partitions</td><td>1</td>")
            case seats:
                replacement = body.replacingOccurrences(of: "<td>\(threshold)</td>",
                                                       with: "<td>\(threshold) 25,000</td>")
            default: replacement = beamHTML(body)
            }
            result.replaceSubrange(range, with: replacement)
        }
        return result
    }

    static func runs(_ cell: NativeReaderRuntimeTableCell, tableID: String) -> [NativeReaderRuntimeTextRun] {
        func plain(_ text: String) -> NativeReaderRuntimeTextRun {
            NativeReaderRuntimeTextRun(text: text, styles: [], linkTarget: nil)
        }
        var runs = cell.runs
        // Native table IDs identify the exact chapter and table, including the edition.
        switch (tableID, cell.row, cell.column) {
        case ("005e9ba638bbb39f82f078abc745d89a8136918226d0717485f91f753febc01e", 4, 2)
            where cell.plainText.isEmpty:
            return [plain("1")]
        case ("2d1df41a127d7a232cfd11f4bdcb858a82969c7158b15a11e41f0f485f291190", 6, 0)
            where cell.plainText == threshold:
            return [plain(threshold + " 25,000")]
        case ("860475b246b7d8c614e442ab1e0828165a0e2a7a6a7d9ad217763a82b3cdf913", 2...3, 1...6):
            // Retain every styled numerator, denominator and note marker.
            let text = runs.map(\.text).joined()
            guard text.filter({ $0 == "\n" }).count == 1 else { break }
            if text == "5\n7 ≥ 10" {
                return [plain("5\n7\n≥ 10")]
            } else if text == "—\n3 13/4", runs.first?.text == "—\n3 1" {
                runs[0] = plain("—\n3\n1")
            } else if text == "—\n13/41", runs.last?.text == "1" {
                runs.insert(plain("\n"), at: runs.count - 1)
            } else if text.hasSuffix("3/43/4"), runs.suffix(3).map(\.text) == ["3", "/", "4"] {
                runs.insert(plain("\n"), at: runs.count - 3)
            }
        default: break
        }
        return runs
    }
}

extension NativeReaderRuntimeTable {
    // Use the structured cells only for complete, bounded text grids. Preserve
    // the source markup for diagrams, spans, links, complex styling and search.
    func canUseTextGrid(searchQuery: String) -> Bool {
        guard searchQuery.isEmpty, renderingClassification == .isolatedHTML,
              (1...6).contains(columnCount), (1...90).contains(rowCount),
              cells.count == rowCount * columnCount, cells.count <= 180,
              let html = sourceHTML, html.utf8.count < 300_000 else { return false }
        guard cells.allSatisfy({ cell in
            cell.rowSpan == 1 && cell.columnSpan == 1 && cell.linkTargets.isEmpty
                && cell.anchorIDs.isEmpty && cell.classNames.isEmpty
                && cell.runs.allSatisfy { $0.linkTarget == nil }
                && cell.runs.map(\.text).joined().filter { !$0.isWhitespace }
                    == cell.plainText.filter { !$0.isWhitespace }
        }) else { return false }
        return html.range(of: #"<(?!/?(?:table|thead|tbody|tr|th|td|colgroup|col|p|div|span|br|sup|sub|strong|em|b|i|u)\b)|background|line-through|dashed|dotted|display\s*:\s*none"#,
                          options: [.regularExpression, .caseInsensitive]) == nil
    }
}

struct NativeReaderTableBlockView: View {
    let table: NativeReaderRuntimeTable
    let baseURL: URL?
    let theme: ReaderTheme
    let accentColor: UIColor
    let onOpenLink: (URL) -> Void
    var searchQuery: String = ""
    var activeMatchIndex: Int? = nil

    var body: some View {
        switch table.renderingClassification {
        case .nativeSimple, .nativeComplex:
            nativeTable
        case .isolatedHTML:
            if table.canUseTextGrid(searchQuery: searchQuery) {
                nativeTable
            } else if let sourceHTML = table.sourceHTML {
                NativeReaderPreparedTableHTMLView(
                    sourceHTML: sourceHTML,
                    tableID: table.id,
                    baseURL: baseURL,
                    searchQuery: searchQuery,
                    activeMatchIndex: activeMatchIndex,
                    maximumViewportHeight: usesContainedVerticalViewport ? 520 : nil,
                    accessibilityLabel: table.caption ?? "Code table"
                )
            }
        }
    }

    private var usesContainedVerticalViewport: Bool {
        table.rowCount > 250 || table.cells.count > 2_500
    }

    private var nativeTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let caption = table.caption, !caption.isEmpty {
                Text(caption)
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            ScrollView(.horizontal) {
                NativeReaderSpanningTableLayout(
                    rowCount: table.rowCount,
                    columnCount: table.columnCount,
                    columnWidth: nativeColumnWidth
                ) {
                    ForEach(table.cells) { cell in
                        NativeReaderTableCellView(
                            tableID: table.id, cell: cell,
                            theme: theme,
                            accentColor: accentColor,
                            onOpenLink: onOpenLink
                        )
                        .layoutValue(key: NativeReaderTableRowKey.self, value: cell.row)
                        .layoutValue(key: NativeReaderTableColumnKey.self, value: cell.column)
                        .layoutValue(key: NativeReaderTableRowSpanKey.self, value: cell.rowSpan)
                        .layoutValue(key: NativeReaderTableColumnSpanKey.self, value: cell.columnSpan)
                    }
                }
            }
            .scrollIndicators(.visible)
            .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(Array(table.footnotes.enumerated()), id: \.offset) { _, footnote in
                Text(footnote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var nativeColumnWidth: CGFloat {
        switch table.columnCount {
        case 0...1: 336
        case 2: 176
        case 3: 156
        default: 144
        }
    }
}

private struct NativeReaderTableCellView: View {
    let tableID: String
    let cell: NativeReaderRuntimeTableCell
    let theme: ReaderTheme
    let accentColor: UIColor
    let onOpenLink: (URL) -> Void

    var body: some View {
        Text(AttributedString(attributedText))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                cell.isHeader
                    ? Color(uiColor: .secondarySystemGroupedBackground)
                    : Color(uiColor: .systemBackground)
            )
            .overlay {
                Rectangle()
                    .stroke(Color(uiColor: .separator), lineWidth: 0.5)
            }
            .textSelection(.enabled)
            .accessibilityAddTraits(cell.isHeader ? .isHeader : [])
            .environment(\.openURL, OpenURLAction { url in
                onOpenLink(url)
                return .handled
            })
    }

    private var attributedText: NSAttributedString {
        let corrected = DOB2014ReaderTables.runs(cell, tableID: tableID)
        var runs = corrected.isEmpty
            ? [NativeReaderRuntimeTextRun(text: cell.plainText, styles: [], linkTarget: nil)]
            : corrected
        if cell.isHeader {
            runs = runs.map { run in
                let styles = run.styles.contains(.bold) ? run.styles : [.bold] + run.styles
                return NativeReaderRuntimeTextRun(
                    text: run.text,
                    styles: styles,
                    linkTarget: run.linkTarget
                )
            }
        }
        return NativeReaderAttributedTextBuilder.attributedText(
            runs: runs,
            fallbackText: cell.plainText,
            theme: theme,
            role: .body,
            accentColor: accentColor
        )
    }
}

private struct NativeReaderTableRowKey: LayoutValueKey {
    static let defaultValue = 0
}

private struct NativeReaderTableColumnKey: LayoutValueKey {
    static let defaultValue = 0
}

private struct NativeReaderTableRowSpanKey: LayoutValueKey {
    static let defaultValue = 1
}

private struct NativeReaderTableColumnSpanKey: LayoutValueKey {
    static let defaultValue = 1
}

private struct NativeReaderSpanningTableLayout: Layout {
    let rowCount: Int
    let columnCount: Int
    let columnWidth: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let metrics = makeMetrics(subviews: subviews)
        return CGSize(
            width: CGFloat(max(columnCount, 1)) * columnWidth,
            height: metrics.rowHeights.reduce(0, +)
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let metrics = makeMetrics(subviews: subviews)
        let rowOrigins = cumulativeOrigins(for: metrics.rowHeights)
        for subview in subviews {
            let row = min(max(subview[NativeReaderTableRowKey.self], 0), max(rowCount - 1, 0))
            let column = min(max(subview[NativeReaderTableColumnKey.self], 0), max(columnCount - 1, 0))
            let rowSpan = min(max(subview[NativeReaderTableRowSpanKey.self], 1), max(rowCount - row, 1))
            let columnSpan = min(max(subview[NativeReaderTableColumnSpanKey.self], 1), max(columnCount - column, 1))
            let width = CGFloat(columnSpan) * columnWidth
            let height = metrics.rowHeights[row..<(row + rowSpan)].reduce(0, +)
            subview.place(
                at: CGPoint(
                    x: bounds.minX + CGFloat(column) * columnWidth,
                    y: bounds.minY + rowOrigins[row]
                ),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: height)
            )
        }
    }

    private func makeMetrics(subviews: Subviews) -> Metrics {
        guard rowCount > 0, columnCount > 0 else { return Metrics(rowHeights: []) }
        var rowHeights = Array(repeating: CGFloat(36), count: rowCount)
        let orderedSubviews = subviews.sorted {
            $0[NativeReaderTableRowSpanKey.self] < $1[NativeReaderTableRowSpanKey.self]
        }
        for subview in orderedSubviews {
            let row = min(max(subview[NativeReaderTableRowKey.self], 0), rowCount - 1)
            let column = min(max(subview[NativeReaderTableColumnKey.self], 0), columnCount - 1)
            let rowSpan = min(max(subview[NativeReaderTableRowSpanKey.self], 1), rowCount - row)
            let columnSpan = min(max(subview[NativeReaderTableColumnSpanKey.self], 1), columnCount - column)
            let width = CGFloat(columnSpan) * columnWidth
            let requiredHeight = subview.sizeThatFits(
                ProposedViewSize(width: width, height: nil)
            ).height
            let currentHeight = rowHeights[row..<(row + rowSpan)].reduce(0, +)
            if requiredHeight > currentHeight {
                let addition = (requiredHeight - currentHeight) / CGFloat(rowSpan)
                for index in row..<(row + rowSpan) {
                    rowHeights[index] += addition
                }
            }
        }
        return Metrics(rowHeights: rowHeights)
    }

    private func cumulativeOrigins(for sizes: [CGFloat]) -> [CGFloat] {
        var total: CGFloat = 0
        return sizes.map { size in
            defer { total += size }
            return total
        }
    }

    private struct Metrics {
        let rowHeights: [CGFloat]
    }
}

private struct NativeReaderPreparedTableHTMLView: View {
    let sourceHTML: String
    let tableID: String
    let baseURL: URL?
    let searchQuery: String
    let activeMatchIndex: Int?
    let maximumViewportHeight: CGFloat?
    let accessibilityLabel: String

    @State private var html: String?
    @State private var preparedHTMLID: String?

    var body: some View {
        // Keep one horizontal pan owner, the WebKit document viewport.
        Group {
            if let html {
                TableHTMLView(
                    html: html,
                    tableID: tableID,
                    baseURL: baseURL,
                    maximumHeight: maximumViewportHeight
                )
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Preparing table")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: 80, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel(accessibilityLabel)
        .task(id: preparationID) {
            guard preparedHTMLID != preparationID || html == nil else { return }
            html = nil
            let signpostID = OSSignpostID(log: AppSignpost.reader)
            os_signpost(
                .begin,
                log: AppSignpost.reader,
                name: "tableHTMLPrepare",
                signpostID: signpostID,
                "%{public}@",
                tableID
            )
            defer {
                os_signpost(
                    .end,
                    log: AppSignpost.reader,
                    name: "tableHTMLPrepare",
                    signpostID: signpostID
                )
            }
            let work = Task.detached(priority: .utility) {
                guard !Task.isCancelled else { throw CancellationError() }
                return TableHTMLRenderer.html(
                    forRawFragment: sourceHTML,
                    tableID: tableID,
                    searchQuery: searchQuery,
                    activeMatchIndex: activeMatchIndex
                )
            }
            do {
                let preparedHTML = try await withTaskCancellationHandler {
                    try await work.value
                } onCancel: {
                    work.cancel()
                }
                guard !Task.isCancelled else { return }
                html = preparedHTML
                preparedHTMLID = preparationID
            } catch is CancellationError {
                return
            } catch {
                return
            }
        }
    }

    private var preparationID: String {
        "\(tableID)|\(sourceHTML.hashValue)|\(searchQuery)|\(activeMatchIndex ?? -1)"
    }
}

private struct TableCaptionTextView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .lineSpacing(2)
            .padding(.top, 8)
            .padding(.bottom, 2)
            .textSelection(.enabled)
    }
}

private struct RawTableBlockView: View {
    let htmlFragment: String
    let tableID: String
    let baseURL: URL?

    var body: some View {
        TableHTMLView(
            html: TableHTMLRenderer.html(forRawFragment: htmlFragment, tableID: tableID),
            tableID: tableID,
            baseURL: baseURL
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ImageDisplayWidthPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct ImageBlockView: View {
    let imageURL: URL
    let caption: String?
    let accessibilityText: String?
    let preferredAspectRatio: CGFloat?
    let onLoadFailure: ((String) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var imageZoomNamespace
    @State private var loadedImage: UIImage?
    @State private var presentedImage: PresentedImage?
    @State private var displayWidth: CGFloat?
    @State private var failedToLoad = false
    @State private var loadAttempt = 0

    private struct PresentedImage: Identifiable {
        let id: URL
        let image: UIImage
    }

    init(
        imageURL: URL,
        caption: String?,
        accessibilityText: String? = nil,
        preferredAspectRatio: CGFloat? = nil,
        onLoadFailure: ((String) -> Void)? = nil
    ) {
        self.imageURL = imageURL
        self.caption = caption
        self.accessibilityText = accessibilityText
        self.preferredAspectRatio = preferredAspectRatio
        self.onLoadFailure = onLoadFailure
    }

    private var inlineLoadID: String {
        let bucket = displayWidth.map { ImageBlockCache.sizeBucket(forMaxPixelSize: $0 * UIScreen.main.scale * 2) } ?? 0
        return "\(imageURL.path)|\(bucket)|\(loadAttempt)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let loadedImage {
                    Button {
                        presentedImage = PresentedImage(id: imageURL, image: loadedImage)
                    } label: {
                        Image(uiImage: loadedImage)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: CodeScreenMetrics.cardCornerRadius, style: .continuous))
                            .cardZoomSource(id: imageURL, in: imageZoomNamespace, reduceMotion: reduceMotion)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(accessibilityLabel)
                    .accessibilityHint("Opens the image full screen")
                } else if failedToLoad {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.footnote.weight(.semibold))
                            Text("Image unavailable")
                                .font(.footnote.weight(.semibold))
                        }
                        .foregroundStyle(.secondary)

                        Text(imageURL.lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .textSelection(.enabled)

                        Button {
                            loadAttempt += 1
                        } label: {
                            Label("Retry", systemImage: "arrow.clockwise")
                                .font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
                    .padding(CodeScreenMetrics.cardPadding)
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: CodeScreenMetrics.cardCornerRadius, style: .continuous))
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Loading image")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .aspectRatio(placeholderAspectRatio, contentMode: .fit)
                    .frame(minHeight: 120)
                }
            }
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: ImageDisplayWidthPreferenceKey.self, value: proxy.size.width)
                }
            }

            if let caption, !caption.isEmpty {
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .fullScreenCover(item: $presentedImage) { media in
            ZoomableImageViewer(
                image: media.image,
                accessibilityText: accessibilityText ?? caption,
                assetURL: media.id
            )
            .cardZoomDestination(id: media.id, in: imageZoomNamespace, reduceMotion: reduceMotion)
        }
        .onPreferenceChange(ImageDisplayWidthPreferenceKey.self) { width in
            guard width > 0 else { return }
            displayWidth = width
        }
        .task(id: inlineLoadID) {
            failedToLoad = false
            loadedImage = nil
            let signpostID = OSSignpostID(log: AppSignpost.reader)
            os_signpost(
                .begin,
                log: AppSignpost.reader,
                name: "imageDecode",
                signpostID: signpostID,
                "%{public}@",
                imageURL.lastPathComponent
            )
            defer {
                os_signpost(
                    .end,
                    log: AppSignpost.reader,
                    name: "imageDecode",
                    signpostID: signpostID
                )
            }
            let bucket = displayWidth.map { ImageBlockCache.sizeBucket(forMaxPixelSize: $0 * UIScreen.main.scale * 2) }
            if let bucket, let cached = ImageBlockCache.shared.inlineImage(for: imageURL, sizeBucket: bucket) {
                loadedImage = cached
                return
            }

            let targetPixelSize = bucket ?? 2_048
            let work = Task.detached(priority: .utility) {
                guard !Task.isCancelled else { return nil as UIImage? }
                guard let data = try? Data(contentsOf: imageURL, options: [.mappedIfSafe]) else {
                    return nil as UIImage?
                }
                guard !Task.isCancelled else { return nil }
                return ImageBlockCache.downsampledImage(data: data, maxPixelSize: targetPixelSize)
            }
            let image = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard !Task.isCancelled else { return }

            guard let image,
                  image.size.width > 1 || image.size.height > 1
            else {
                failedToLoad = true
                onLoadFailure?("Unable to decode \(imageURL.lastPathComponent).")
                return
            }
            if let bucket {
                ImageBlockCache.shared.setInlineImage(image, for: imageURL, sizeBucket: bucket)
            }
            loadedImage = image
        }
    }

    private var accessibilityLabel: Text {
        Text(accessibilityText ?? caption ?? "Code image")
    }

    private var placeholderAspectRatio: CGFloat {
        min(max(preferredAspectRatio ?? (16 / 9), 0.35), 4)
    }
}

final class ImageBlockCache {
    static let shared = ImageBlockCache()

    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 64
        cache.totalCostLimit = 32 * 1024 * 1024
    }

    static func sizeBucket(forMaxPixelSize maxPixelSize: CGFloat) -> Int {
        let bucket = Int((maxPixelSize / 256).rounded()) * 256
        return max(256, bucket)
    }

    static func downsampledImage(data: Data, maxPixelSize: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize),
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cgImage)
    }

    func inlineImage(for url: URL, sizeBucket: Int) -> UIImage? {
        cache.object(forKey: inlineCacheKey(url: url, sizeBucket: sizeBucket))
    }

    func setInlineImage(_ image: UIImage, for url: URL, sizeBucket: Int) {
        cache.setObject(image, forKey: inlineCacheKey(url: url, sizeBucket: sizeBucket), cost: Self.memoryCost(of: image))
    }

    func fullImage(for url: URL) -> UIImage? {
        cache.object(forKey: fullCacheKey(url: url))
    }

    func setFullImage(_ image: UIImage, for url: URL) {
        cache.setObject(image, forKey: fullCacheKey(url: url), cost: Self.memoryCost(of: image))
    }

    func loadFullImage(from url: URL) async -> UIImage? {
        if let cached = fullImage(for: url) {
            return cached
        }

        let image = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else {
                return nil as UIImage?
            }
            return Self.downsampledImage(data: data, maxPixelSize: 4_096)
        }.value
        guard let image else { return nil }
        setFullImage(image, for: url)
        return image
    }

    func prefetchInlineImages(from urls: [URL], maxPixelSize: Int) async {
        let bucket = Self.sizeBucket(forMaxPixelSize: CGFloat(maxPixelSize))
        for url in urls {
            guard !Task.isCancelled else { return }
            if inlineImage(for: url, sizeBucket: bucket) != nil { continue }
            let work = Task.detached(priority: .utility) {
                guard !Task.isCancelled,
                      let data = try? Data(contentsOf: url, options: [.mappedIfSafe])
                else { return nil as UIImage? }
                guard !Task.isCancelled else { return nil }
                return Self.downsampledImage(data: data, maxPixelSize: bucket)
            }
            let image = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard !Task.isCancelled else { return }
            if let image {
                setInlineImage(image, for: url, sizeBucket: bucket)
            }
        }
    }

    func removeAll() {
        cache.removeAllObjects()
    }

    private func inlineCacheKey(url: URL, sizeBucket: Int) -> NSString {
        "\(url.path)|\(sizeBucket)" as NSString
    }

    private func fullCacheKey(url: URL) -> NSString {
        "\(url.path)|full" as NSString
    }

    private static func memoryCost(of image: UIImage) -> Int {
        if let cgImage = image.cgImage {
            return cgImage.bytesPerRow * cgImage.height
        }
        let pixels = max(1, Int(image.size.width * image.scale)) * max(1, Int(image.size.height * image.scale))
        return pixels * 4
    }
}

private final class ContentBlockImageURLCache {
    static let shared = ContentBlockImageURLCache()

    private let cache = NSCache<NSString, NSURL>()
    private let missingCache = NSCache<NSString, NSString>()

    private init() {
        cache.countLimit = 512
        missingCache.countLimit = 512
    }

    func resolvedURL(
        imageID: String,
        readAccessURL: URL,
        candidates: () -> [URL]
    ) -> URL? {
        let key = "\(readAccessURL.path)|\(imageID)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached as URL
        }
        if missingCache.object(forKey: key) != nil {
            return nil
        }

        for candidate in candidates() {
            if FileManager.default.fileExists(atPath: candidate.path) {
                cache.setObject(candidate as NSURL, forKey: key)
                return candidate
            }
        }

        missingCache.setObject(key, forKey: key)
        return nil
    }

    func removeAll() {
        cache.removeAllObjects()
        missingCache.removeAllObjects()
    }
}

private struct TableHTMLView: View {
    let html: String
    let tableID: String
    let baseURL: URL?
    let maximumHeight: CGFloat?
    @State private var height: CGFloat

    init(
        html: String,
        tableID: String,
        baseURL: URL? = nil,
        maximumHeight: CGFloat? = nil
    ) {
        self.html = html
        self.tableID = tableID
        self.baseURL = baseURL
        self.maximumHeight = maximumHeight
        let cachedHeight = TableHTMLHeightCache.height(for: tableID) ?? 120
        _height = State(initialValue: maximumHeight.map { min(cachedHeight, $0) } ?? cachedHeight)
    }

    var body: some View {
        // Start WebKit when the table appears; a hash-based stagger only adds
        // visible delay before the real document work can begin.
        GeometryReader { proxy in
            TableWebView(
                html: html,
                tableID: tableID,
                baseURL: baseURL,
                maximumHeight: maximumHeight,
                height: $height
            )
            .id(tableID)
            .frame(width: proxy.size.width, height: height)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }
}

private final class ReaderTableWebView: WKWebView {
    var attached: (() -> Void)?
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { attached?() }
    }
}

struct TableWebView: UIViewRepresentable {
    let html: String
    let tableID: String
    let baseURL: URL?
    let maximumHeight: CGFloat?
    @Binding var height: CGFloat

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        let webView = ReaderTableWebView(frame: .zero, configuration: configuration)
        let coordinator = context.coordinator
        webView.attached = { [weak coordinator, weak webView] in
            guard let webView else { return }
            coordinator?.resume(webView)
        }
        NotificationCenter.default.addObserver(coordinator, selector: #selector(Coordinator.foreground),
            name: UIApplication.didBecomeActiveNotification, object: nil)
        webView.navigationDelegate = context.coordinator
        webView.scrollView.isDirectionalLockEnabled = true
        webView.scrollView.showsHorizontalScrollIndicator = true
        webView.scrollView.isScrollEnabled = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.alwaysBounceHorizontal = false
        webView.scrollView.alwaysBounceVertical = false
        webView.scrollView.showsVerticalScrollIndicator = false
        webView.scrollView.backgroundColor = .clear
        webView.isOpaque = false
        webView.backgroundColor = .clear
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.tableID = tableID
        context.coordinator.readAccessURL = baseURL
        context.coordinator.heightChanged = { newHeight in
            let resolvedHeight = max(80, newHeight)
            TableHTMLHeightCache.setHeight(resolvedHeight, for: tableID)
            height = maximumHeight.map { min(resolvedHeight, $0) } ?? resolvedHeight
        }
        context.coordinator.display(html, in: webView)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        var heightChanged: ((CGFloat) -> Void)?
        var loadedHTML: String?
        var tableID: String?
        var readAccessURL: URL?

        private weak var view: WKWebView?
        private var navigation: WKNavigation?
        private var retries = 0
        private var needsLoad = false
        private var watchdog: Task<Void, Never>?
        private var retryButton: UIButton?
        private weak var loadingView: UIStackView?

        private func showLoading(in webView: WKWebView) {
            guard loadingView == nil else { return }
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            let label = UILabel()
            label.text = "Loading table…"
            label.font = .preferredFont(forTextStyle: .footnote)
            label.textColor = .secondaryLabel
            let row = UIStackView(arrangedSubviews: [spinner, label])
            row.spacing = 8
            row.alignment = .center
            row.isUserInteractionEnabled = false
            row.translatesAutoresizingMaskIntoConstraints = false
            webView.addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: webView.leadingAnchor, constant: 12),
                row.topAnchor.constraint(equalTo: webView.topAnchor, constant: 12),
                row.trailingAnchor.constraint(lessThanOrEqualTo: webView.trailingAnchor, constant: -12)
            ])
            loadingView = row
        }

        func display(_ html: String, in webView: WKWebView) {
            guard loadedHTML != html else { return }
            view = webView
            loadedHTML = html
            retries = 0
            load(webView)
        }

        private func load(_ webView: WKWebView) {
            guard let loadedHTML else { return }
            watchdog?.cancel()
            retryButton?.removeFromSuperview()
            retryButton = nil
            showLoading(in: webView)
            needsLoad = false
            navigation = webView.loadHTMLString(
                ContentBlockHTMLAssetResolver.resolveSharedAssetPaths(in: loadedHTML, baseURL: readAccessURL),
                baseURL: readAccessURL
            )
            watchdog = Task { @MainActor [weak self, weak webView] in
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                guard let self, let webView else { return }
                self.recover(webView)
            }
        }

        @objc func foreground() {
            if let view { resume(view) }
        }

        func resume(_ webView: WKWebView) {
            guard webView.window != nil, loadedHTML != nil, retryButton == nil else { return }
            if needsLoad { load(webView) }
            else if !webView.isLoading && watchdog == nil {
                measureHeight(in: webView, remainingPasses: 1)
            }
        }

        private func recover(_ webView: WKWebView) {
            guard loadedHTML != nil, retryButton == nil else { return }
            watchdog?.cancel()
            watchdog = nil
            navigation = nil
            webView.stopLoading()
            guard webView.window != nil, UIApplication.shared.applicationState == .active else {
                needsLoad = true
                return
            }
            if retries == 0 {
                retries += 1
                load(webView)
                return
            }
            var configuration = UIButton.Configuration.tinted()
            loadingView?.removeFromSuperview()
            configuration.title = "Reload table"
            configuration.image = UIImage(systemName: "arrow.clockwise")
            configuration.imagePadding = 6
            let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self, weak webView] _ in
                guard let self, let webView else { return }
                self.retries = 0
                self.load(webView)
            })
            button.translatesAutoresizingMaskIntoConstraints = false
            webView.addSubview(button)
            NSLayoutConstraint.activate([
                button.centerXAnchor.constraint(equalTo: webView.centerXAnchor),
                button.topAnchor.constraint(equalTo: webView.topAnchor, constant: 12)
            ])
            retryButton = button
        }

        func stop() {
            NotificationCenter.default.removeObserver(self)
            watchdog?.cancel()
            navigation = nil
            view = nil
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            recover(webView)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if let navigation, navigation === self.navigation { recover(webView) }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if let navigation, navigation === self.navigation { recover(webView) }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let navigation, navigation === self.navigation else { return }
            os_signpost(
                .event,
                log: AppSignpost.reader,
                name: "tableLoad",
                "%{public}@",
                tableID ?? "unknown"
            )
            measureHeight(in: webView, remainingPasses: 4)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard navigationAction.targetFrame?.isMainFrame != false else {
                decisionHandler(.allow)
                return
            }
            let allowed = BundledWebViewNavigationPolicy.allowsTopLevelNavigation(
                to: navigationAction.request.url,
                under: readAccessURL
            )
            decisionHandler(allowed ? .allow : .cancel)
        }

        private func measureHeight(in webView: WKWebView, remainingPasses: Int) {
            guard let navigation else { return }
            let script = """
            (() => {
              const table = document.querySelector('table');
              if (!table || !table.offsetHeight || !table.offsetWidth ||
                  !(table.innerText.trim() || table.querySelector('img,svg,canvas'))) return 0;
              return Math.max(document.body.scrollHeight, document.documentElement.scrollHeight);
            })()
            """
            webView.evaluateJavaScript(script) { [weak self, weak webView] result, _ in
                guard let self, let webView, navigation === self.navigation else { return }
                if let height = result as? Double, height > 0 {
                    self.watchdog?.cancel()
                    self.watchdog = nil
                    self.retries = 0
                    self.loadingView?.removeFromSuperview()
                    self.heightChanged?(CGFloat(height))
                } else if remainingPasses == 0 {
                    self.recover(webView)
                }
                guard remainingPasses > 0 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self, weak webView] in
                    guard let self, let webView, navigation === self.navigation else { return }
                    self.measureHeight(in: webView, remainingPasses: remainingPasses - 1)
                }
            }
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        uiView.navigationDelegate = nil
        uiView.stopLoading()
        coordinator.heightChanged = nil
        coordinator.loadedHTML = nil
        coordinator.tableID = nil
        coordinator.readAccessURL = nil
    }
}

private enum TableHTMLHeightCache {
    private static var heights: [String: CGFloat] = [:]
    private static var keys: [String] = []
    private static let limit = 256

    static func height(for id: String) -> CGFloat? {
        heights[id]
    }

    static func setHeight(_ height: CGFloat, for id: String) {
        heights[id] = height
        if let existingIndex = keys.firstIndex(of: id) {
            keys.remove(at: existingIndex)
        }
        keys.append(id)
        while keys.count > limit {
            let evicted = keys.removeFirst()
            heights.removeValue(forKey: evicted)
        }
    }

    static func removeAll() {
        heights.removeAll(keepingCapacity: false)
        keys.removeAll(keepingCapacity: false)
    }
}

private final class TableHTMLDocumentCache {
    static let shared = TableHTMLDocumentCache()

    private let cache = NSCache<NSString, NSString>()

    private init() {
        cache.countLimit = 96
        cache.totalCostLimit = 16 * 1024 * 1024
    }

    func document(for key: String, build: () -> String) -> String {
        let cacheKey = key as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached as String
        }
        let html = build()
        cache.setObject(html as NSString, forKey: cacheKey, cost: html.utf8.count)
        return html
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}

enum ContentBlockRuntimeCaches {
    static func handleMemoryWarning() {
        ImageBlockCache.shared.removeAll()
        ContentBlockImageURLCache.shared.removeAll()
        TableHTMLHeightCache.removeAll()
        TableHTMLDocumentCache.shared.removeAll()
    }
}

private enum TableHTMLRenderer {
    static func html(
        forRawFragment fragment: String,
        tableID: String,
        searchQuery: String = "",
        activeMatchIndex: Int? = nil
    ) -> String {
        let normalizedSearchQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let encodedSearchQuery = (try? JSONEncoder().encode(normalizedSearchQuery))
            .flatMap { String(data: $0, encoding: .utf8) }
            ?? "\"\""
        let activeIndex = activeMatchIndex ?? -1
        return TableHTMLDocumentCache.shared.document(
            for: "raw|\(tableID)|\(fragment.count)|\(normalizedSearchQuery)|\(activeIndex)"
        ) {
            let bodyHTML = DOB2014ReaderTables.html(fragment)
                .replacingOccurrences(of: "<ScrollTable", with: "<div class=\"scroll-table\"", options: .caseInsensitive)
                .replacingOccurrences(of: "</ScrollTable>", with: "</div>", options: .caseInsensitive)

            return """
        <!doctype html>
        <html>
        <head>
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <style>
            :root { color-scheme: light dark; }
            html, body {
              margin: 0;
              padding: 0;
              width: 100%;
              max-width: 100%;
              overflow-x: visible;
              background: transparent;
              color: #111111;
              font: -apple-system-body;
            }
            .table-wrap, .scroll-table, .xsl-table {
              overflow: visible;
              width: 100%;
            }
            .scroll-table:has(.xsl-table--body) > .xsl-table--header,
            tfoot:empty,
            tfoot.empty-footer {
              display: none;
            }
            table {
              border-collapse: collapse;
              table-layout: auto;
              width: max-content;
              min-width: 100%;
              font-size: 15px;
              line-height: 1.35;
              border: 1px solid #c7c7cc;
              background: rgba(242, 242, 247, 0.78);
            }
            caption {
              caption-side: top;
              padding: 0 0 8px;
              text-align: left;
              font-weight: 600;
            }
            th, td {
              padding: 7px 9px;
              vertical-align: top;
              min-width: 72px;
              overflow-wrap: normal;
              white-space: normal;
              border: 1px solid #c7c7cc;
            }
            th, td[style*="bold"], b, strong {
              font-weight: 700;
            }
            mark.native-reader-search-match {
              padding: 0;
              border-radius: 2px;
              background: rgba(255, 214, 10, 0.42);
              color: inherit;
            }
            mark.native-reader-search-match.active {
              outline: 2px solid #007aff;
              background: rgba(255, 214, 10, 0.72);
            }
            @media (prefers-color-scheme: dark) {
              body { color: #f2f2f7; }
              table {
                background: rgba(44, 44, 46, 0.72);
                border-color: #636366;
              }
              th, td { border-color: #636366; }
              /* Legacy zoning tables set black on nested text spans. */
              table :is([style*="color:black" i],
                        [style*="color: black" i],
                        [style*="color:#000" i],
                        [style*="color: #000" i]):not(a) {
                color: inherit !important;
              }
              [style*="background-color:white" i],
              [style*="background-color: white" i],
              [style*="background:white" i],
              [style*="background: white" i] {
                background-color: #1c1c1e !important;
              }
              [style*="background-color:#C0C0C0" i] {
                background-color: #3a3a3c !important;
              }
              [style*="background-color:#808080" i] {
                background-color: #2c2c2e !important;
              }
              [style*="background-color:#f8cbad" i],
              [style*="background-color:#f7caac" i],
              [style*="background-color:#fce4d6" i],
              [style*="background-color:#fbe4d5" i] {
                background-color: #3a281d !important;
              }
            }
          </style>
        </head>
        <body>
          <div class="table-wrap">\(bodyHTML)</div>
          <script>
            (() => {
              document.querySelectorAll('.scroll-table').forEach((scrollTable) => {
                if (scrollTable.querySelector('.xsl-table--body')) {
                  scrollTable.querySelectorAll(':scope > .xsl-table--header').forEach((header) => header.remove());
                }
              });
              document.querySelectorAll('tfoot').forEach((footer) => {
                if (!footer.textContent.trim()) {
                  footer.remove();
                }
              });
              document.querySelectorAll('tr').forEach((row) => {
                if (!row.textContent.trim() && row.closest('tfoot')) {
                  row.remove();
                }
              });
              const query = \(encodedSearchQuery);
              const activeMatchIndex = \(activeIndex);
              if (query) {
                const nodes = [];
                const walker = document.createTreeWalker(
                  document.querySelector('.table-wrap'),
                  NodeFilter.SHOW_TEXT,
                  {
                    acceptNode(node) {
                      const parent = node.parentElement;
                      if (!parent || ['SCRIPT', 'STYLE', 'MARK'].includes(parent.tagName)) {
                        return NodeFilter.FILTER_REJECT;
                      }
                      return node.nodeValue.toLocaleLowerCase().includes(query.toLocaleLowerCase())
                        ? NodeFilter.FILTER_ACCEPT
                        : NodeFilter.FILTER_REJECT;
                    }
                  }
                );
                while (walker.nextNode()) nodes.push(walker.currentNode);

                let matchNumber = 0;
                nodes.forEach((node) => {
                  const value = node.nodeValue;
                  const lowerValue = value.toLocaleLowerCase();
                  const lowerQuery = query.toLocaleLowerCase();
                  const replacement = document.createDocumentFragment();
                  let cursor = 0;
                  let index = lowerValue.indexOf(lowerQuery, cursor);
                  while (index >= 0) {
                    if (index > cursor) replacement.append(value.slice(cursor, index));
                    const mark = document.createElement('mark');
                    mark.className = 'native-reader-search-match';
                    if (matchNumber === activeMatchIndex) mark.classList.add('active');
                    mark.textContent = value.slice(index, index + query.length);
                    replacement.append(mark);
                    matchNumber += 1;
                    cursor = index + query.length;
                    index = lowerValue.indexOf(lowerQuery, cursor);
                  }
                  if (cursor < value.length) replacement.append(value.slice(cursor));
                  node.replaceWith(replacement);
                });

                const active = document.querySelector('mark.native-reader-search-match.active');
                if (active) {
                  const rect = active.getBoundingClientRect();
                  window.scrollTo(Math.max(0, window.scrollX + rect.left - window.innerWidth / 2), 0);
                }
              }
            })();
          </script>
        </body>
        </html>
        """
        }
    }

    static func html(for table: CodeTableBlock) -> String {
        TableHTMLDocumentCache.shared.document(
            for: "table|\(table.id)|\(table.rowCount)|\(table.columnCount)|\(table.cells.count)|\(table.hashValue)"
        ) {
            let colGroupHTML = colGroup(for: table)
            let rows = (0..<max(0, table.rowCount)).map { rowIndex in
                let rowStyle = rowStyle(for: table, rowIndex: rowIndex)
                let cells = table.cells
                    .filter { $0.row == rowIndex }
                    .sorted { $0.column < $1.column }
                    .map { cellHTML($0, tableID: table.id) }
                    .joined()
                if rowStyle.isEmpty {
                    return "<tr>\(cells)</tr>"
                }
                return "<tr style=\"\(rowStyle)\">\(cells)</tr>"
            }.joined()

            return """
        <!doctype html>
        <html>
        <head>
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <style>
            :root { color-scheme: light dark; }
            body {
              margin: 0;
              padding: 0;
              background: transparent;
              color: #111111;
              font: -apple-system-body;
            }
            .table-wrap {
              overflow: visible;
              width: 100%;
            }
            table {
              border-collapse: collapse;
              min-width: 100%;
              table-layout: auto;
              font-size: 15px;
              line-height: 1.35;
              border: 1px solid #7c7c7c;
            }
            td {
              padding: 7px 9px;
              vertical-align: top;
              min-width: 72px;
              overflow-wrap: anywhere;
              border: 1px solid #7c7c7c;
            }
            .nowrap { white-space: nowrap; }
            @media (prefers-color-scheme: dark) {
              body { color: #f2f2f7; }
              table, td { border-color: #8e8e93; }
            }
          </style>
        </head>
        <body><div class="table-wrap"><table>\(colGroupHTML)\(rows)</table></div></body>
        </html>
        """
        }
    }

    private static func cellHTML(_ cell: CodeTableCell, tableID: String) -> String {
        var attributes: [String] = []
        if cell.rowSpan > 1 {
            attributes.append("rowspan=\"\(cell.rowSpan)\"")
        }
        if cell.columnSpan > 1 {
            attributes.append("colspan=\"\(cell.columnSpan)\"")
        }
        let style = cellStyle(cell)
        if !style.isEmpty {
            attributes.append("style=\"\(style)\"")
        }
        let value = DOB2014ReaderTables.cellHTML(cell.html, tableID: tableID, row: cell.row, column: cell.column)
        return "<td \(attributes.joined(separator: " "))>\(value)</td>"
    }

    private static func cellStyle(_ cell: CodeTableCell) -> String {
        var styles: [String] = []
        if let horizontal = cell.horizontalAlignment {
            styles.append("text-align: \(horizontal);")
        }
        if let vertical = cell.verticalAlignment {
            styles.append("vertical-align: \(vertical);")
        }
        if let bg = cell.backgroundColorHex.map(cssColor) {
            styles.append("background-color: \(bg);")
        }
        if let fg = cell.textColorHex.map(cssColor) {
            styles.append("color: \(fg);")
        }
        if cell.isBold == true {
            styles.append("font-weight: 700;")
        }
        if cell.isItalic == true {
            styles.append("font-style: italic;")
        }
        if let fontSize = cell.fontSize, fontSize > 0 {
            styles.append("font-size: \(fontSize)px;")
        }
        if cell.isWrapped == false {
            // Excel defaults can be "no wrap". Keep it readable by allowing wrapping unless explicitly disabled.
        }
        if cell.isWrapped == false {
            styles.append("white-space: nowrap;")
        }
        styles.append(borderStyle("left", cell.borders.left))
        styles.append(borderStyle("right", cell.borders.right))
        styles.append(borderStyle("top", cell.borders.top))
        styles.append(borderStyle("bottom", cell.borders.bottom))
        return styles.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func borderStyle(_ side: String, _ border: CodeTableBorder) -> String {
        guard !border.isHidden else {
            return "border-\(side): 0;"
        }
        let width = border.width.map { "\($0)px" } ?? "1px"
        let style = border.style ?? "solid"
        let color = border.colorHex.map(cssColor) ?? "currentColor"
        return "border-\(side): \(width) \(style) \(color);"
    }

    private static func cssColor(_ hex: String) -> String {
        let trimmed = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if trimmed.count == 8 {
            return "#\(String(trimmed.suffix(6)))"
        }
        return "#\(trimmed)"
    }

    private static func colGroup(for table: CodeTableBlock) -> String {
        guard let widths = table.columnWidths, !widths.isEmpty else { return "" }
        let cols = widths.enumerated().map { _, width in
            guard let width, width > 0 else { return "<col />" }
            // Excel stores column widths in "character widths". Treat as a hint and scale to px.
            let px = max(24, width * 7.0)
            return "<col style=\"width: \(px)px\" />"
        }.joined()
        return "<colgroup>\(cols)</colgroup>"
    }

    private static func rowStyle(for table: CodeTableBlock, rowIndex: Int) -> String {
        guard let heights = table.rowHeights, rowIndex < heights.count else { return "" }
        guard let height = heights[rowIndex], height > 0 else { return "" }
        // Excel row heights are in points. Approx px ~= pt * 96 / 72 = pt * 1.333...
        let px = max(16, height * 1.3333333333)
        return "height: \(px)px;"
    }
}

private final class ContentBlockHTMLStoreCache {
    static let shared = ContentBlockHTMLStoreCache()

    private let lock = NSLock()
    private var stores: [String: PublishedHTMLContentStore] = [:]

    func store(for relativeRootPath: String?) -> PublishedHTMLContentStore {
        let key = relativeRootPath ?? ""
        lock.lock()
        defer { lock.unlock() }
        if let cached = stores[key] {
            return cached
        }
        let store = PublishedHTMLContentStore(relativeRootPath: relativeRootPath)
        stores[key] = store
        return store
    }
}

private struct ImageBlockPlaceholderView: View {
    let imageID: String
    let caption: String?

    var body: some View {
        CodeSurface(accent: Color.secondary, padding: 12) {
            HStack(spacing: 8) {
                Image(systemName: "photo")
                    .font(.headline)
                Text(imageID.isEmpty ? "Image" : imageID)
                    .font(.headline)
            }

            if let caption, !caption.isEmpty {
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
