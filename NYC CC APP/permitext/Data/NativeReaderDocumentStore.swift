import CryptoKit
import Foundation
import ImageIO
import os.signpost

enum NativeReaderRuntimeBlockKind: String, Decodable, Sendable {
    case heading
    case paragraph
    case orderedList
    case unorderedList
    case table
    case image
    case figure
    case caption
    case footnote
    case divider
    case sourceNote
    case editorNote
    case unsupportedHTML

    var isTextOnly: Bool {
        switch self {
        case .heading, .paragraph, .orderedList, .unorderedList, .caption, .footnote,
             .divider, .sourceNote, .editorNote:
            return true
        case .table, .image, .figure, .unsupportedHTML:
            return false
        }
    }
}

enum NativeReaderRuntimeTextStyle: String, Decodable, Sendable {
    case bold
    case italic
    case underline
    case strikethrough
    case superscript
    case `subscript`
    case code
    case small
}

struct NativeReaderRuntimeTextRun: Decodable, Equatable, Sendable {
    let text: String
    let styles: [NativeReaderRuntimeTextStyle]
    let linkTarget: String?
}

enum NativeReaderRuntimeListSegmentKind: String, Decodable, Sendable {
    case text
    case table
}

struct NativeReaderRuntimeListSegment: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let kind: NativeReaderRuntimeListSegmentKind
    let plainText: String
    let runs: [NativeReaderRuntimeTextRun]
    let table: NativeReaderRuntimeTable?
}

struct NativeReaderRuntimeListItem: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let depth: Int
    let ordinal: Int?
    let plainText: String
    let runs: [NativeReaderRuntimeTextRun]
    let segments: [NativeReaderRuntimeListSegment]
    let children: [NativeReaderRuntimeListItem]
}

enum NativeReaderRuntimeTableRenderingClassification: String, Decodable, Sendable {
    case nativeSimple
    case nativeComplex
    case isolatedHTML
}

struct NativeReaderRuntimeTableCell: Decodable, Equatable, Identifiable, Sendable {
    let row: Int
    let column: Int
    let rowSpan: Int
    let columnSpan: Int
    let isHeader: Bool
    let plainText: String
    let runs: [NativeReaderRuntimeTextRun]
    let anchorIDs: [String]
    let linkTargets: [String]
    let classNames: [String]
    let inlineStyle: String?
    let borderSignatures: [String]

    var id: String { "\(row)-\(column)" }
}

struct NativeReaderRuntimeTable: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let rowCount: Int
    let columnCount: Int
    let cells: [NativeReaderRuntimeTableCell]
    let caption: String?
    let footnotes: [String]
    let renderingClassification: NativeReaderRuntimeTableRenderingClassification
    let classificationReasons: [String]
    let structureSHA256: String
    let sourceHTML: String?
}

struct NativeReaderRuntimeMedia: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let element: String
    let source: String?
    let resolvedAssetPath: String?
    let assetExists: Bool
    let assetSHA256: String?
    let width: String?
    let height: String?
    let caption: String?
    let accessibilityText: String?
    let sourceHTML: String?

    var authoredAspectRatio: CGFloat? {
        guard let width,
              let height,
              let widthValue = Double(width),
              let heightValue = Double(height),
              widthValue > 0,
              heightValue > 0
        else {
            return nil
        }
        return CGFloat(widthValue / heightValue)
    }
}

struct NativeReaderRuntimeBlock: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let kind: NativeReaderRuntimeBlockKind
    let sourceOrder: Int
    let sectionID: String?
    let anchorIDs: [String]
    let plainText: String
    let runs: [NativeReaderRuntimeTextRun]
    let headingLevel: Int?
    let listItems: [NativeReaderRuntimeListItem]
    let table: NativeReaderRuntimeTable?
    let media: [NativeReaderRuntimeMedia]
    let caption: String?

    init(
        id: String,
        kind: NativeReaderRuntimeBlockKind,
        sourceOrder: Int,
        sectionID: String?,
        anchorIDs: [String],
        plainText: String,
        runs: [NativeReaderRuntimeTextRun],
        headingLevel: Int?,
        listItems: [NativeReaderRuntimeListItem],
        table: NativeReaderRuntimeTable? = nil,
        media: [NativeReaderRuntimeMedia] = [],
        caption: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.sourceOrder = sourceOrder
        self.sectionID = sectionID
        self.anchorIDs = anchorIDs
        self.plainText = plainText
        self.runs = runs
        self.headingLevel = headingLevel
        self.listItems = listItems
        self.table = table
        self.media = media
        self.caption = caption
    }
}

struct NativeReaderRuntimeAnchor: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let sourceOrder: Int
    let blockID: String?
    let sectionID: String?
}

struct NativeReaderRuntimeEligibility: Decodable, Equatable, Sendable {
    enum State: String, Decodable, Sendable {
        case native
        case nativeWithTableFallback
        case fullHTMLFallback
        case invalidContent
    }

    let state: State
    let reasons: [String]
}

enum NativeReaderRolloutTier: String, Decodable, CaseIterable, Sendable {
    case textOnly
    case media
    case nativeTable
    case isolatedTableFallback
}

enum NativeReaderRolloutStage: Int, CaseIterable, Sendable {
    case disabled
    case textOnly
    case media
    case nativeTable
    case isolatedTableFallback

    var featureFlagValue: String {
        switch self {
        case .disabled: "off"
        case .textOnly: "text-only"
        case .media: "media"
        case .nativeTable: "native-tables"
        case .isolatedTableFallback: "isolated-table-fallback"
        }
    }

    init?(featureFlagValue: String) {
        guard let stage = Self.allCases.first(where: {
            $0.featureFlagValue == featureFlagValue.lowercased()
        }) else { return nil }
        self = stage
    }

    func includes(_ tier: NativeReaderRolloutTier) -> Bool {
        switch tier {
        case .textOnly:
            return rawValue >= Self.textOnly.rawValue
        case .media:
            return rawValue >= Self.media.rawValue
        case .nativeTable:
            return rawValue >= Self.nativeTable.rawValue
        case .isolatedTableFallback:
            return rawValue >= Self.isolatedTableFallback.rawValue
        }
    }
}

enum NativeReaderRolloutPolicy {
    static let stageArgument = "--native-reader-rollout-stage"
    static let infoPlistKey = "PermitextNativeReaderRolloutStage"

    static var activeStage: NativeReaderRolloutStage {
        resolvedStage(
            arguments: ProcessInfo.processInfo.arguments,
            bundledValue: Bundle.main.object(forInfoDictionaryKey: infoPlistKey) as? String
        )
    }

    static func resolvedStage(
        arguments: [String],
        bundledValue: String? = nil
    ) -> NativeReaderRolloutStage {
        if let index = arguments.firstIndex(of: stageArgument) {
            guard arguments.indices.contains(index + 1),
                  let requestedStage = NativeReaderRolloutStage(
                      featureFlagValue: arguments[index + 1]
                  ) else {
                return .disabled
            }
            return requestedStage
        }
        if let bundledValue, !bundledValue.isEmpty {
            return NativeReaderRolloutStage(featureFlagValue: bundledValue) ?? .disabled
        }
#if DEBUG
        return .isolatedTableFallback
#else
        return .disabled
#endif
    }
}

struct NativeReaderRuntimeValidation: Decodable, Equatable, Sendable {
    let normalizedTextMatches: Bool
    let anchorSequenceMatches: Bool
    let linkTargetsMatch: Bool
    let tableStructuresMatch: Bool
    let imageInventoryMatches: Bool
    let unsupportedBlockCount: Int
    let messages: [String]

    var passesStructuralValidation: Bool {
        normalizedTextMatches
            && anchorSequenceMatches
            && linkTargetsMatch
            && tableStructuresMatch
            && imageInventoryMatches
    }
}

struct NativeReaderRuntimeChapterMetadata: Decodable, Equatable, Sendable {
    let codeVersion: String
    let codeSectionID: Int64?
    let codeSectionName: String?
    let chapterID: Int64?
    let chapterIdentifier: String
    let chapterNumber: String?
    let chapterTitle: String?
}

struct NativeReaderRuntimeDocument: Decodable, Equatable, Sendable {
    let schemaVersion: Int
    let parserSchemaVersion: String
    let documentID: String
    let packageID: String
    let codeFamily: String
    let metadata: NativeReaderRuntimeChapterMetadata
    let sourcePath: String
    let sourceSHA256: String
    let normalizedTextSHA256: String?
    let normalizedTextCharacterCount: Int
    let eligibility: NativeReaderRuntimeEligibility
    let blocks: [NativeReaderRuntimeBlock]
    let anchors: [NativeReaderRuntimeAnchor]
    let validation: NativeReaderRuntimeValidation

    var isValidatedTextOnly: Bool {
        isValidatedNativeContent
            && blocks.allSatisfy { $0.kind.isTextOnly }
    }

    var rolloutTier: NativeReaderRolloutTier {
        let tables = allTables
        if tables.contains(where: { $0.renderingClassification == .isolatedHTML }) {
            return .isolatedTableFallback
        }
        if !tables.isEmpty {
            return .nativeTable
        }
        if blocks.contains(where: { !$0.media.isEmpty }) {
            return .media
        }
        return .textOnly
    }

    var isValidatedNativeContent: Bool {
        supportsPhaseFiveEligibility
            && validation.passesStructuralValidation
            && validation.unsupportedBlockCount == 0
            && blocks.allSatisfy { block in
                switch block.kind {
                case .table:
                    return block.table != nil
                case .unsupportedHTML:
                    return false
                case .image, .figure:
                    return !block.media.isEmpty
                default:
                    return true
                }
            }
    }

    private var supportsPhaseFiveEligibility: Bool {
        switch eligibility.state {
        case .native:
            return eligibility.reasons.isEmpty
        case .nativeWithTableFallback:
            return !eligibility.reasons.isEmpty
                && eligibility.reasons.allSatisfy { $0.hasPrefix("isolatedHTMLTableCount: ") }
                && allTables.contains { $0.renderingClassification == .isolatedHTML }
        case .fullHTMLFallback, .invalidContent:
            return false
        }
    }


    var allTables: [NativeReaderRuntimeTable] {
        blocks.compactMap(\.table) + blocks.flatMap { block in
            block.listItems.flatMap(Self.embeddedTables)
        }
    }

    private static func embeddedTables(in item: NativeReaderRuntimeListItem) -> [NativeReaderRuntimeTable] {
        item.segments.compactMap(\.table) + item.children.flatMap(embeddedTables)
    }
}

extension NativeReaderRuntimeDocument {
    private enum CodingKeys: String, CodingKey {
        case schemaVersion, parserSchemaVersion, documentID, packageID, codeFamily, metadata,
             sourcePath, sourceSHA256, normalizedTextSHA256, normalizedTextCharacterCount,
             eligibility, blocks, anchors, validation
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        parserSchemaVersion = try container.decode(String.self, forKey: .parserSchemaVersion)
        documentID = try container.decode(String.self, forKey: .documentID)
        packageID = try container.decode(String.self, forKey: .packageID)
        codeFamily = try container.decode(String.self, forKey: .codeFamily)
        metadata = try container.decode(NativeReaderRuntimeChapterMetadata.self, forKey: .metadata)
        sourcePath = try container.decode(String.self, forKey: .sourcePath)
        sourceSHA256 = try container.decode(String.self, forKey: .sourceSHA256)
        normalizedTextSHA256 = try container.decodeIfPresent(String.self, forKey: .normalizedTextSHA256)
        normalizedTextCharacterCount = try container.decode(Int.self, forKey: .normalizedTextCharacterCount)
        eligibility = try container.decode(NativeReaderRuntimeEligibility.self, forKey: .eligibility)
        blocks = try container.decode(NativeReaderRuntimeBlocks.self, forKey: .blocks).values
        anchors = try container.decode([NativeReaderRuntimeAnchor].self, forKey: .anchors)
        validation = try container.decode(NativeReaderRuntimeValidation.self, forKey: .validation)
    }
}

private struct NativeReaderRuntimeBlocks: Decodable {
    let values: [NativeReaderRuntimeBlock]

    private enum CodingKeys: String, CodingKey {
        case otherBlocks, positions, ids, sourceOrders, sectionIDs, texts
    }

    init(from decoder: Decoder) throws {
        guard let columns = try? decoder.container(keyedBy: CodingKeys.self) else {
            let container = try decoder.singleValueContainer()
            values = try container.decode([NativeReaderRuntimeBlock].self)
            return
        }

        let otherBlocks = try columns.decode([NativeReaderRuntimeBlock].self, forKey: .otherBlocks)
        let positions = try columns.decode([Int].self, forKey: .positions)
        let ids = try columns.decode([String].self, forKey: .ids)
        let sourceOrders = try columns.decode([Int].self, forKey: .sourceOrders)
        let sectionIDs = try columns.decode([String?].self, forKey: .sectionIDs)
        let texts = try columns.decode([String].self, forKey: .texts)
        let totalCount = positions.count + otherBlocks.count
        guard positions.count == ids.count, positions.count == sourceOrders.count,
              positions.count == sectionIDs.count, positions.count == texts.count,
              (positions.first ?? 0) >= 0, (positions.last ?? -1) < totalCount,
              zip(positions, positions.dropFirst()).allSatisfy({ $0 < $1 }) else {
            throw DecodingError.dataCorruptedError(forKey: .positions, in: columns,
                                                   debugDescription: "Invalid packed paragraph layout")
        }

        // Positions are in the original block array, preserving even tied source orders.
        var blocks: [NativeReaderRuntimeBlock] = []
        blocks.reserveCapacity(totalCount)
        var paragraphIndex = 0
        var otherIndex = 0
        for position in 0..<totalCount {
            if paragraphIndex < positions.count, positions[paragraphIndex] == position {
                let text = texts[paragraphIndex]
                blocks.append(NativeReaderRuntimeBlock(
                    id: ids[paragraphIndex], kind: .paragraph, sourceOrder: sourceOrders[paragraphIndex],
                    sectionID: sectionIDs[paragraphIndex], anchorIDs: [], plainText: text,
                    runs: [NativeReaderRuntimeTextRun(text: text, styles: [], linkTarget: nil)],
                    headingLevel: nil, listItems: []
                ))
                paragraphIndex += 1
            } else {
                blocks.append(otherBlocks[otherIndex])
                otherIndex += 1
            }
        }
        values = blocks
    }
}

struct NativeReaderDocumentRoute: Hashable, Sendable {
    let relativeSourcePath: String
    let sourceURL: URL
    let documentURL: URL
    let sourceSHA256: String
    let documentID: String
    let documentSHA256: String
    let compressedSHA256: String
    let uncompressedByteCount: Int
    let compressedByteCount: Int

    var id: String { documentID }

    static let onlineASHRAEPath = "2025-specialty-codes/chapters/32000013.html"
    var isOnlineASHRAE: Bool { relativeSourcePath == Self.onlineASHRAEPath }

    var corpusRootURL: URL? {
        let components = relativeSourcePath.split(separator: "/")
        guard !components.isEmpty,
              !relativeSourcePath.hasPrefix("/"),
              !components.contains("..")
        else {
            return nil
        }
        var rootURL = sourceURL.standardizedFileURL
        for _ in components {
            rootURL.deleteLastPathComponent()
        }
        let rebuiltURL = components.reduce(rootURL) { partial, component in
            partial.appendingPathComponent(String(component), isDirectory: false)
        }
        guard rebuiltURL.standardizedFileURL == sourceURL.standardizedFileURL else {
            return nil
        }
        return rootURL.standardizedFileURL
    }
}

/// Immutable chapter-derived lookup data shared by cached and fresh Reader openings.
/// It contains enacted-content metadata only, never account or presentation state.
struct NativeReaderSectionMetadata: Equatable, Sendable {
    let definitionSectionIDs: Set<String>
    let sectionNumbersBySectionID: [String: String]

    static let empty = NativeReaderSectionMetadata(
        definitionSectionIDs: [], sectionNumbersBySectionID: [:]
    )

    static func prepare(document: NativeReaderRuntimeDocument) -> Self {
        var definitionSectionIDs: Set<String> = []
        var sectionNumbersBySectionID: [String: String] = [:]
        for block in document.blocks where block.kind == .heading {
            guard let sectionID = block.sectionID else { continue }
            if block.plainText.range(of: #"\bdefinitions[.:]?\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                definitionSectionIDs.insert(sectionID)
            }
            // Match the original Dictionary's first-value-wins behavior, including
            // its use of only this block's first anchor rather than document anchors.
            if sectionNumbersBySectionID[sectionID] == nil,
               let number = NativeReaderSectionNavigator.sectionNumber(
                   from: block.plainText, anchorID: block.anchorIDs.first
               ) {
                sectionNumbersBySectionID[sectionID] = number
            }
        }
        return Self(definitionSectionIDs: definitionSectionIDs,
                    sectionNumbersBySectionID: sectionNumbersBySectionID)
    }

    var estimatedMemoryCost: Int {
        // Conservative collection/entry allowance plus owned UTF-8 payloads;
        // included in the same bounded prepared-document cache admission budget.
        128 + definitionSectionIDs.reduce(0) { $0 + $1.utf8.count + 64 }
            + sectionNumbersBySectionID.reduce(0) { $0 + $1.key.utf8.count + $1.value.utf8.count + 96 }
    }
}

/// Maps each displayed row, including split provisions, to its original passage.
/// Built once during document preparation so scrolling only reads the mapping.
struct NativeReaderNavigationIndex: Equatable, Sendable {
    struct Location: Equatable, Sendable {
        let displayIndex: Int
        let sourceIndex: Int
        let sectionTargetIndex: Int?
        let anchorID: String?
    }

    private let locations: [String: Location]
    let estimatedMemoryCost: Int

    static let empty = Self(locations: [:], estimatedMemoryCost: 0)

    private init(locations: [String: Location], estimatedMemoryCost: Int) {
        self.locations = locations
        self.estimatedMemoryCost = estimatedMemoryCost
    }

    init(document: NativeReaderRuntimeDocument, displayBlocks: [NativeReaderDisplayBlock],
         sectionTargets: [NativeReaderSectionTarget]) {
        let sources = Dictionary(document.blocks.indices.map { (document.blocks[$0].id, $0) },
                                 uniquingKeysWith: { first, _ in first })
        let documentAnchors = Dictionary(document.anchors.map { ($0.blockID, $0.id) },
                                         uniquingKeysWith: { first, _ in first })
        let inSourceOrder = zip(document.blocks, document.blocks.dropFirst()).allSatisfy {
            $0.sourceOrder <= $1.sourceOrder
        }
        var locations: [String: Location] = [:]
        locations.reserveCapacity(displayBlocks.count)
        var memoryCost = 128
        var nextTarget = 0
        for (displayIndex, display) in displayBlocks.enumerated() {
            guard let sourceIndex = sources[display.sourceBlockID] else { continue }
            let source = document.blocks[sourceIndex]
            let owner: Int?
            if inSourceOrder {
                while nextTarget < sectionTargets.count,
                      sectionTargets[nextTarget].sourceOrder <= source.sourceOrder {
                    nextTarget += 1
                }
                owner = sectionTargets.isEmpty ? nil : max(0, nextTarget - 1)
            } else {
                // Preserve last qualifying target in document order for older packs.
                owner = sectionTargets.lastIndex { $0.sourceOrder <= source.sourceOrder } ?? sectionTargets.indices.first
            }
            let anchor = source.anchorIDs.first ?? source.sectionID ?? documentAnchors[source.id]
            locations[display.id] = Location(displayIndex: displayIndex, sourceIndex: sourceIndex,
                                             sectionTargetIndex: owner, anchorID: anchor)
            memoryCost += 112 + display.id.utf8.count + (anchor?.utf8.count ?? 0)
        }
        self.init(locations: locations, estimatedMemoryCost: memoryCost)
    }

    subscript(_ displayID: String) -> Location? { locations[displayID] }
}

struct NativeReaderPreparedDocument: Equatable, Sendable {
    let document: NativeReaderRuntimeDocument
    let displayBlocks: [NativeReaderDisplayBlock]
    let sectionTargets: [NativeReaderSectionTarget]
    let sectionMetadata: NativeReaderSectionMetadata
    let navigationIndex: NativeReaderNavigationIndex
    let estimatedMemoryCost: Int
}

/// One selected navigation owns its validated content independently of the
/// bounded opportunistic cache. It cannot be reused for another source route.
struct NativeReaderPreparedOpening: Sendable {
    let route: NativeReaderDocumentRoute
    private let prepared: NativeReaderPreparedDocument
    let initialBlockID: String?
    let searchResultTargetIndex: Int?

    init?(route: NativeReaderDocumentRoute, prepared: NativeReaderPreparedDocument, initialBlockID: String? = nil,
          searchResultTargetIndex: Int? = nil) {
        guard prepared.document.documentID == route.documentID,
              prepared.document.sourcePath == route.relativeSourcePath,
              prepared.document.sourceSHA256 == route.sourceSHA256,
              prepared.document.isValidatedNativeContent else { return nil }
        self.route = route
        self.prepared = prepared
        self.initialBlockID = initialBlockID.flatMap { prepared.navigationIndex[$0] == nil ? nil : $0 }
        self.searchResultTargetIndex = searchResultTargetIndex.flatMap { prepared.sectionTargets.indices.contains($0) ? $0 : nil }
    }

    func document(matching route: NativeReaderDocumentRoute) -> NativeReaderPreparedDocument? {
        self.route == route ? prepared : nil
    }
}

struct NativeReaderDocumentStoreMetrics: Equatable, Sendable {
    let requestCount: Int
    let cacheHitCount: Int
    let diskLoadCount: Int
    let cancellationCount: Int
    let evictionCount: Int
    let memoryWarningCount: Int
    let cachedDocumentCount: Int
    let cachedMemoryCost: Int
}

enum NativeReaderDocumentStoreError: LocalizedError, Equatable {
    case indexUnavailable
    case invalidIndex(String)
    case documentUnavailable(String)
    case byteCountMismatch(String)
    case hashMismatch(String)
    case decompressionFailed(String)
    case decodingFailed(String)
    case documentContractMismatch(String)
    case sourceMismatch(String)
    case unsupportedContent(String)
    case mediaValidationFailed(String)
    case tableValidationFailed(String)

    var errorDescription: String? {
        switch self {
        case .indexUnavailable:
            return "The bundled native-reader index is unavailable."
        case .invalidIndex(let reason):
            return "The bundled native-reader index is invalid: \(reason)."
        case .documentUnavailable(let path):
            return "The generated native document is unavailable: \(path)."
        case .byteCountMismatch(let path):
            return "The generated native document has an unexpected size: \(path)."
        case .hashMismatch(let path):
            return "The generated native document failed its integrity check: \(path)."
        case .decompressionFailed(let path):
            return "The generated native document could not be decompressed: \(path)."
        case .decodingFailed(let path):
            return "The generated native document could not be decoded: \(path)."
        case .documentContractMismatch(let reason):
            return "The generated native document failed its schema contract: \(reason)."
        case .sourceMismatch(let path):
            return "The authoritative HTML source failed its integrity check: \(path)."
        case .unsupportedContent(let path):
            return "The chapter is outside the validated native Reader phases: \(path)."
        case .mediaValidationFailed(let reason):
            return "The chapter's native media failed validation: \(reason)."
        case .tableValidationFailed(let reason):
            return "The chapter's native table failed validation: \(reason)."
        }
    }
}

final class NativeReaderDocumentStore: @unchecked Sendable {
    static let shared = NativeReaderDocumentStore()

    static let supportedIndexSchemaVersion = 2
    static let supportedDocumentSchemaVersion = 2
    static let supportedParserSchemaVersion = "native-reader-document-v3"

    #if DEBUG
    static let debugPilotSourcePaths: Set<String> = [
        "2022-construction-codes/code-sections/building-code/chapters/1.html",
        "2022-construction-codes/code-sections/building-code/chapters/30.html",
        "2022-construction-codes/code-sections/building-code/chapters/M.html",
        "2022-construction-codes/code-sections/building-code/chapters/R.html",
        "2022-construction-codes/code-sections/building-code/chapters/S.html",
        "2026-enacted-administrative-code/chapters/30000095.html",
        "2026-existing-building-code/chapters/1.html",
        "2026-zoning-resolution/chapters/APP-D-21241.html"
    ]
    #endif

    private struct Index: Decodable, Sendable {
        let schemaVersion: Int
        let documentSchemaVersion: Int
        let parserSchemaVersion: String
        let compression: String
        let entries: [IndexEntry]
    }

    private struct IndexEntry: Decodable, Sendable {
        let relativePath: String
        let sourceSHA256: String
        let documentID: String
        let documentPath: String
        let documentSHA256: String
        let compressedSHA256: String
        let uncompressedByteCount: Int
        let compressedByteCount: Int
        let rolloutTier: NativeReaderRolloutTier
        let eligibility: NativeReaderRuntimeEligibility
        let passesStructuralValidation: Bool
    }

    private struct PreparedCacheEntry {
        let preparedDocument: NativeReaderPreparedDocument
        var accessOrder: UInt64
        var speculative: Bool
    }

    private struct MutableMetrics {
        var requestCount = 0
        var cacheHitCount = 0
        var diskLoadCount = 0
        var cancellationCount = 0
        var evictionCount = 0
        var memoryWarningCount = 0
    }

    static let preparedDocumentCountLimit = 4
    static let preparedDocumentCostLimit = 48 * 1024 * 1024

    private let corpusRootURL: URL?
    private let indexTask: Task<Result<Index, NativeReaderDocumentStoreError>, Never>
    private let stateLock = NSLock()
    private var preparedDocuments: [String: PreparedCacheEntry] = [:]
    private var preparedDocumentMemoryCost = 0
    private var nextAccessOrder: UInt64 = 0
    private var mutableMetrics = MutableMetrics()
    private struct Preparation {
        let id: UUID
        let generation: UInt64
        let task: Task<NativeReaderPreparedDocument, Error>
        var consumers: Set<UUID>
        var hasDemandConsumer: Bool
    }
    private enum PreparationRequest {
        case cached(NativeReaderPreparedDocument)
        case pending(Preparation, UUID)
    }
    private var preparations: [String: Preparation] = [:]
    private var cacheGeneration: UInt64 = 0
    private var rolloutRoutes: [String: NativeReaderDocumentRoute] = [:]

    func cachedRolloutRoute(for chapterURL: URL, stage: NativeReaderRolloutStage = NativeReaderRolloutPolicy.activeStage) -> NativeReaderDocumentRoute? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return rolloutRoutes["\(stage.rawValue)|\(chapterURL.standardizedFileURL.path)"]
    }

    private func cacheRolloutRoute(_ route: NativeReaderDocumentRoute, for chapterURL: URL, stage: NativeReaderRolloutStage) {
        stateLock.lock()
        defer { stateLock.unlock() }
        rolloutRoutes["\(stage.rawValue)|\(chapterURL.standardizedFileURL.path)"] = route
    }

    convenience init(resourceURL: URL? = Bundle.main.resourceURL) {
        let corpusRootURL = resourceURL?
            .appendingPathComponent("CodeContent", isDirectory: true)
            .appendingPathComponent("authored", isDirectory: true)
            .appendingPathComponent("new-york-city", isDirectory: true)
        self.init(corpusRootURL: corpusRootURL)
    }

    init(corpusRootURL: URL?) {
        let standardizedRootURL = corpusRootURL?.standardizedFileURL
        self.corpusRootURL = standardizedRootURL
        indexTask = Task.detached(priority: .utility) {
            Self.loadIndex(corpusRootURL: standardizedRootURL)
        }
    }

    func debugRoute(for chapterURL: URL) async -> NativeReaderDocumentRoute? {
        #if DEBUG
        guard let corpusRootURL,
              let relativePath = Self.relativePath(for: chapterURL, below: corpusRootURL),
              Self.debugPilotSourcePaths.contains(relativePath)
        else {
            return nil
        }
        return await debugValidatedRoute(forRelativeSourcePath: relativePath)
        #else
        _ = chapterURL
        return nil
        #endif
    }

    func debugValidatedRoute(forRelativeSourcePath relativePath: String) async -> NativeReaderDocumentRoute? {
        #if DEBUG
        return await validatedRoute(
            forRelativeSourcePath: relativePath,
            rolloutStage: nil
        )
        #else
        _ = relativePath
        return nil
        #endif
    }

    func rolloutRoute(
        for chapterURL: URL,
        stage: NativeReaderRolloutStage = NativeReaderRolloutPolicy.activeStage
    ) async -> NativeReaderDocumentRoute? {
        guard stage != .disabled,
              let corpusRootURL,
              let relativePath = Self.relativePath(for: chapterURL, below: corpusRootURL)
        else { return nil }
        let route = await validatedRoute(
            forRelativeSourcePath: relativePath,
            rolloutStage: stage
        )
        if let route { cacheRolloutRoute(route, for: chapterURL, stage: stage) }
        return route
    }

    func debugValidatedSourcePaths() async -> [String] {
        #if DEBUG
        guard case .success(let index) = await indexTask.value else { return [] }
        return index.entries.compactMap { entry in
            guard Self.supportsValidatedEligibility(entry.eligibility),
                  entry.passesStructuralValidation
            else { return nil }
            return entry.relativePath
        }.sorted()
        #else
        return []
        #endif
    }

    func debugRolloutSourcePaths(for stage: NativeReaderRolloutStage) async -> [String] {
        #if DEBUG
        guard stage != .disabled,
              case .success(let index) = await indexTask.value else { return [] }
        return index.entries.compactMap { entry in
            guard Self.supportsValidatedEligibility(entry.eligibility),
                  entry.passesStructuralValidation,
                  stage.includes(entry.rolloutTier)
            else { return nil }
            return entry.relativePath
        }.sorted()
        #else
        _ = stage
        return []
        #endif
    }

    func debugRolloutTier(forRelativeSourcePath relativePath: String) async -> NativeReaderRolloutTier? {
        #if DEBUG
        guard case .success(let index) = await indexTask.value else { return nil }
        return index.entries.first(where: { $0.relativePath == relativePath })?.rolloutTier
        #else
        _ = relativePath
        return nil
        #endif
    }

    private func validatedRoute(
        forRelativeSourcePath relativePath: String,
        rolloutStage: NativeReaderRolloutStage?
    ) async -> NativeReaderDocumentRoute? {
        guard let corpusRootURL,
              !relativePath.hasPrefix("/"),
              !relativePath.split(separator: "/").contains(".."),
              case .success(let index) = await indexTask.value,
              let entry = index.entries.first(where: { $0.relativePath == relativePath }),
              Self.supportsValidatedEligibility(entry.eligibility),
              entry.passesStructuralValidation,
              rolloutStage.map({ $0.includes(entry.rolloutTier) }) ?? true,
              let documentURL = Self.resolvedDocumentURL(
                  relativePath: entry.documentPath,
                  corpusRootURL: corpusRootURL
              )
        else {
            return nil
        }

        return NativeReaderDocumentRoute(
            relativeSourcePath: relativePath,
            sourceURL: corpusRootURL.appendingPathComponent(relativePath).standardizedFileURL,
            documentURL: documentURL,
            sourceSHA256: entry.sourceSHA256,
            documentID: entry.documentID,
            documentSHA256: entry.documentSHA256,
            compressedSHA256: entry.compressedSHA256,
            uncompressedByteCount: entry.uncompressedByteCount,
            compressedByteCount: entry.compressedByteCount
        )
    }

    func loadDocument(for route: NativeReaderDocumentRoute) async throws -> NativeReaderRuntimeDocument {
        try await loadPreparedDocument(for: route).document
    }

    // A synchronous memory-only lookup lets an already prepared chapter render
    // on its first frame. Never performs disk work or substitutes another route.
    func preparedDocumentIfCached(for route: NativeReaderDocumentRoute) -> NativeReaderPreparedDocument? {
        cachedPreparedDocument(for: route.documentID)
    }

    func loadPreparedDocument(
        for route: NativeReaderDocumentRoute,
        speculative: Bool = false,
        onAcquired: (@Sendable () async -> Void)? = nil
    ) async throws -> NativeReaderPreparedDocument {
        try Task.checkCancellation()
        if speculative && route.isOnlineASHRAE { throw CancellationError() }
        switch beginPreparation(for: route, speculative: speculative) {
        case .cached(let prepared):
            await onAcquired?()
            try Task.checkCancellation()
            return prepared
        case .pending(let preparation, let consumer):
            defer { releasePreparation(route.documentID, id: preparation.id, consumer: consumer) }
            do {
                let prepared = try await withTaskCancellationHandler {
                    // Demand ownership is registered before retiring warmup
                    // consumers, so selected work survives their cancellation.
                    await onAcquired?()
                    try Task.checkCancellation()
                    return try await preparation.task.value
                } onCancel: {
                    self.releasePreparation(route.documentID, id: preparation.id, consumer: consumer)
                }
                try Task.checkCancellation()
                finishPreparation(prepared, documentID: route.documentID, id: preparation.id)
                return prepared
            } catch {
                if error is CancellationError || Task.isCancelled { recordCancellation() }
                throw error
            }
        }
    }

    // Cache lookup and joining/starting work are atomic: a warmup and a visible
    // Reader must not both decode the same cold chapter.
    private func beginPreparation(for route: NativeReaderDocumentRoute, speculative: Bool) -> PreparationRequest {
        stateLock.lock()
        defer { stateLock.unlock() }
        if let cached = cachedPreparedDocumentLocked(for: route.documentID, promote: !speculative) {
            return .cached(cached)
        }
        let consumer = UUID()
        if var existing = preparations[route.documentID] {
            existing.consumers.insert(consumer)
            existing.hasDemandConsumer = existing.hasDemandConsumer || !speculative
            preparations[route.documentID] = existing
            return .pending(existing, consumer)
        }
        // Awaiting this shared task lets a foreground consumer escalate its priority.
        let task = Task.detached(priority: speculative ? .utility : .userInitiated) {
            let signpostID = OSSignpostID(log: AppSignpost.reader)
            os_signpost(.begin, log: AppSignpost.reader, name: "nativeDocumentPrepare",
                        signpostID: signpostID, "%{public}@", route.relativeSourcePath)
            defer {
                os_signpost(.end, log: AppSignpost.reader, name: "nativeDocumentPrepare",
                            signpostID: signpostID)
            }
            let document = try await Self.loadDocument(for: route)
            try Task.checkCancellation()
            let displayBlocks = NativeReaderDisplayBlock.blocks(from: document.blocks)
            try Task.checkCancellation()
            let sectionTargets = NativeReaderSectionNavigator.targets(
                in: document,
                displayBlocks: displayBlocks
            )
            try Task.checkCancellation()
            let sectionMetadata = NativeReaderSectionMetadata.prepare(document: document)
            try Task.checkCancellation()
            let navigationIndex = NativeReaderNavigationIndex(document: document, displayBlocks: displayBlocks,
                                                              sectionTargets: sectionTargets)
            try Task.checkCancellation()
            let derivedCost = displayBlocks.reduce(0) { partial, block in
                partial
                    + block.id.utf8.count
                    + block.sourceBlockID.utf8.count
                    + block.block.plainText.utf8.count
                    + 128
            }
            return NativeReaderPreparedDocument(
                document: document,
                displayBlocks: displayBlocks,
                sectionTargets: sectionTargets,
                sectionMetadata: sectionMetadata,
                navigationIndex: navigationIndex,
                // Compact payloads omit the per-block storage and repeated
                // keys. Keep a lower bound for expanded in-memory block storage.
                estimatedMemoryCost: max(max(route.uncompressedByteCount,
                    document.blocks.count * 256) + derivedCost
                    + sectionMetadata.estimatedMemoryCost + navigationIndex.estimatedMemoryCost, 1)
            )
        }
        let preparation = Preparation(id: UUID(), generation: cacheGeneration,
                                      task: task, consumers: [consumer], hasDemandConsumer: !speculative)
        preparations[route.documentID] = preparation
        return .pending(preparation, consumer)
    }

    private func releasePreparation(_ documentID: String, id: UUID, consumer: UUID) {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard var preparation = preparations[documentID], preparation.id == id else { return }
        preparation.consumers.remove(consumer)
        if preparation.consumers.isEmpty {
            preparations.removeValue(forKey: documentID)
            preparation.task.cancel()
        } else {
            preparations[documentID] = preparation
        }
    }

    private func finishPreparation(_ prepared: NativeReaderPreparedDocument, documentID: String, id: UUID) {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard let preparation = preparations[documentID], preparation.id == id else { return }
        preparations.removeValue(forKey: documentID)
        mutableMetrics.diskLoadCount += 1
        // An in-flight load may serve its Reader after a memory warning, but
        // must not refill the cache that the warning just purged.
        if preparation.generation == cacheGeneration,
           prepared.document.sourcePath != NativeReaderDocumentRoute.onlineASHRAEPath {
            storePreparedDocumentLocked(prepared, for: documentID, speculative: !preparation.hasDemandConsumer)
        }
    }

    func handleMemoryWarning() {
        stateLock.lock()
        mutableMetrics.memoryWarningCount += 1
        cacheGeneration &+= 1
        preparedDocuments.removeAll(keepingCapacity: true)
        preparedDocumentMemoryCost = 0
        stateLock.unlock()
    }

    func metrics() -> NativeReaderDocumentStoreMetrics {
        stateLock.lock()
        defer { stateLock.unlock() }
        return NativeReaderDocumentStoreMetrics(
            requestCount: mutableMetrics.requestCount,
            cacheHitCount: mutableMetrics.cacheHitCount,
            diskLoadCount: mutableMetrics.diskLoadCount,
            cancellationCount: mutableMetrics.cancellationCount,
            evictionCount: mutableMetrics.evictionCount,
            memoryWarningCount: mutableMetrics.memoryWarningCount,
            cachedDocumentCount: preparedDocuments.count,
            cachedMemoryCost: preparedDocumentMemoryCost
        )
    }

    func resetPreparedDocumentsForTesting() {
        stateLock.lock()
        preparedDocuments.removeAll(keepingCapacity: false)
        preparedDocumentMemoryCost = 0
        nextAccessOrder = 0
        mutableMetrics = MutableMetrics()
        stateLock.unlock()
    }

    private static func loadIndex(corpusRootURL: URL?) -> Result<Index, NativeReaderDocumentStoreError> {
        guard let corpusRootURL else { return .failure(.indexUnavailable) }
        let indexURL = corpusRootURL.appendingPathComponent("native-reader-index.json", isDirectory: false)
        guard let data = try? Data(contentsOf: indexURL),
              let index = try? JSONDecoder().decode(Index.self, from: data)
        else {
            return .failure(.indexUnavailable)
        }
        guard index.schemaVersion == supportedIndexSchemaVersion else {
            return .failure(.invalidIndex("unsupported index schema \(index.schemaVersion)"))
        }
        guard index.documentSchemaVersion == supportedDocumentSchemaVersion else {
            return .failure(.invalidIndex("unsupported document schema \(index.documentSchemaVersion)"))
        }
        guard index.parserSchemaVersion == supportedParserSchemaVersion else {
            return .failure(.invalidIndex("unsupported parser schema \(index.parserSchemaVersion)"))
        }
        guard index.compression == "lzfse" else {
            return .failure(.invalidIndex("unsupported compression \(index.compression)"))
        }
        return .success(index)
    }

    private static func fetchOnlineDocument(_ route: NativeReaderDocumentRoute) async throws -> Data {
        guard let base = PermitextBackendConfiguration.load().apiBaseURLString,
              let server = URL(string: base), server.scheme == "https" else {
            throw URLError(.badURL)
        }
        let url = server.appendingPathComponent("code/native/ashrae").appendingPathComponent(route.compressedSHA256)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == url, http.mimeType == "application/octet-stream" else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private static func loadDocument(
        for route: NativeReaderDocumentRoute
    ) async throws -> NativeReaderRuntimeDocument {
        try Task.checkCancellation()
        let compressedData: Data
        if route.isOnlineASHRAE {
            compressedData = try await fetchOnlineDocument(route)
        } else {
            guard let data = try? Data(contentsOf: route.documentURL) else {
                throw NativeReaderDocumentStoreError.documentUnavailable(route.relativeSourcePath)
            }
            compressedData = data
        }
        guard compressedData.count == route.compressedByteCount else {
            throw NativeReaderDocumentStoreError.byteCountMismatch(route.relativeSourcePath)
        }
        guard sha256(compressedData) == route.compressedSHA256 else {
            throw NativeReaderDocumentStoreError.hashMismatch(route.relativeSourcePath)
        }
        try Task.checkCancellation()
        guard let documentData = try? (compressedData as NSData).decompressed(using: .lzfse) as Data else {
            throw NativeReaderDocumentStoreError.decompressionFailed(route.relativeSourcePath)
        }
        guard documentData.count == route.uncompressedByteCount else {
            throw NativeReaderDocumentStoreError.byteCountMismatch(route.relativeSourcePath)
        }
        guard sha256(documentData) == route.documentSHA256 else {
            throw NativeReaderDocumentStoreError.hashMismatch(route.relativeSourcePath)
        }
        try Task.checkCancellation()

        let document: NativeReaderRuntimeDocument
        do {
            document = try JSONDecoder().decode(NativeReaderRuntimeDocument.self, from: documentData)
        } catch {
            throw NativeReaderDocumentStoreError.decodingFailed(route.relativeSourcePath)
        }

        guard document.schemaVersion == supportedDocumentSchemaVersion,
              document.parserSchemaVersion == supportedParserSchemaVersion,
              document.documentID == route.documentID,
              document.sourcePath == route.relativeSourcePath,
              document.sourceSHA256 == route.sourceSHA256
        else {
            throw NativeReaderDocumentStoreError.documentContractMismatch(route.relativeSourcePath)
        }
        guard document.isValidatedNativeContent else {
            throw NativeReaderDocumentStoreError.unsupportedContent(route.relativeSourcePath)
        }
        // For the online chapter the server verifies the original HTML. The
        // signed index pins both that hash and the exact native bytes above.
        if !route.isOnlineASHRAE {
            guard let sourceData = try? Data(contentsOf: route.sourceURL),
                  sha256(sourceData) == route.sourceSHA256 else {
                throw NativeReaderDocumentStoreError.sourceMismatch(route.relativeSourcePath)
            }
        }
        try Task.checkCancellation()
        try validateTables(in: document, for: route)
        try Task.checkCancellation()
        try validateMedia(in: document, for: route)
        return document
    }

    private func cachedPreparedDocument(for documentID: String) -> NativeReaderPreparedDocument? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return cachedPreparedDocumentLocked(for: documentID)
    }

    private func cachedPreparedDocumentLocked(for documentID: String, promote: Bool = true) -> NativeReaderPreparedDocument? {
        mutableMetrics.requestCount += 1
        guard var entry = preparedDocuments[documentID] else { return nil }
        mutableMetrics.cacheHitCount += 1
        if promote {
            nextAccessOrder &+= 1
            entry.accessOrder = nextAccessOrder
            entry.speculative = false
            preparedDocuments[documentID] = entry
        }
        return entry.preparedDocument
    }

    private func storePreparedDocumentLocked(_ prepared: NativeReaderPreparedDocument, for documentID: String, speculative: Bool) {
        guard prepared.estimatedMemoryCost <= Self.preparedDocumentCostLimit else { return }
        // Warming is best effort: later shortlist entries must never displace
        // the current/recent chapters prepared earlier, or another Reader's data.
        if speculative {
            let previousCost = preparedDocuments[documentID]?.preparedDocument.estimatedMemoryCost ?? 0
            let resultingCount = preparedDocuments.count + (preparedDocuments[documentID] == nil ? 1 : 0)
            guard resultingCount <= Self.preparedDocumentCountLimit,
                  preparedDocumentMemoryCost - previousCost + prepared.estimatedMemoryCost <= Self.preparedDocumentCostLimit
            else { return }
        }

        if let previous = preparedDocuments.removeValue(forKey: documentID) {
            preparedDocumentMemoryCost -= previous.preparedDocument.estimatedMemoryCost
        }
        nextAccessOrder &+= 1
        preparedDocuments[documentID] = PreparedCacheEntry(
            preparedDocument: prepared,
            accessOrder: nextAccessOrder,
            speculative: speculative
        )
        preparedDocumentMemoryCost += prepared.estimatedMemoryCost

        while preparedDocuments.count > Self.preparedDocumentCountLimit
                || preparedDocumentMemoryCost > Self.preparedDocumentCostLimit {
            // Speculative documents yield before demand data. A shortlist warms
            // most useful first, so its latest admission is the first to yield.
            let speculativeVictim = preparedDocuments.filter { $0.value.speculative }
                .max(by: { $0.value.accessOrder < $1.value.accessOrder })
            let demandVictim = preparedDocuments.filter { !$0.value.speculative }
                .min(by: { $0.value.accessOrder < $1.value.accessOrder })
            guard let oldest = speculativeVictim ?? demandVictim else {
                break
            }
            preparedDocumentMemoryCost -= oldest.value.preparedDocument.estimatedMemoryCost
            preparedDocuments.removeValue(forKey: oldest.key)
            mutableMetrics.evictionCount += 1
        }
    }

    private func recordCancellation() {
        stateLock.lock()
        mutableMetrics.cancellationCount += 1
        stateLock.unlock()
    }

    private static func supportsValidatedEligibility(_ eligibility: NativeReaderRuntimeEligibility) -> Bool {
        switch eligibility.state {
        case .native:
            return eligibility.reasons.isEmpty
        case .nativeWithTableFallback:
            return !eligibility.reasons.isEmpty
                && eligibility.reasons.allSatisfy { $0.hasPrefix("isolatedHTMLTableCount: ") }
        case .fullHTMLFallback, .invalidContent:
            return false
        }
    }

    private static func validateTables(
        in document: NativeReaderRuntimeDocument,
        for route: NativeReaderDocumentRoute
    ) throws {
        let tables = document.allTables
        guard Set(tables.map(\.id)).count == tables.count else {
            throw NativeReaderDocumentStoreError.tableValidationFailed(
                "duplicate table IDs in \(route.relativeSourcePath)"
            )
        }

        for table in tables {
            try Task.checkCancellation()
            guard table.rowCount >= 0,
                  table.columnCount >= 0,
                  !table.structureSHA256.isEmpty,
                  Set(table.cells.map(\.id)).count == table.cells.count else {
                throw NativeReaderDocumentStoreError.tableValidationFailed(
                    "invalid table metadata for \(table.id)"
                )
            }

            var occupied: Set<String> = []
            for cell in table.cells {
                guard cell.row >= 0,
                      cell.column >= 0,
                      cell.rowSpan > 0,
                      cell.columnSpan > 0,
                      cell.row + cell.rowSpan <= table.rowCount,
                      cell.column + cell.columnSpan <= table.columnCount else {
                    throw NativeReaderDocumentStoreError.tableValidationFailed(
                        "out-of-range cell in \(table.id)"
                    )
                }
                for row in cell.row..<(cell.row + cell.rowSpan) {
                    for column in cell.column..<(cell.column + cell.columnSpan) {
                        guard occupied.insert("\(row)-\(column)").inserted else {
                            throw NativeReaderDocumentStoreError.tableValidationFailed(
                                "overlapping cells in \(table.id)"
                            )
                        }
                    }
                }
            }

            switch table.renderingClassification {
            case .nativeSimple:
                guard table.rowCount > 0,
                      table.columnCount > 0,
                      table.columnCount <= 6,
                      table.cells.count == table.rowCount * table.columnCount,
                      table.cells.allSatisfy({
                          $0.rowSpan == 1
                              && $0.columnSpan == 1
                              && $0.classNames.isEmpty
                              && $0.inlineStyle == nil
                              && $0.borderSignatures.isEmpty
                              && $0.linkTargets.isEmpty
                              && $0.runs.allSatisfy { $0.styles.isEmpty && $0.linkTarget == nil }
                      }),
                      table.classificationReasons.isEmpty,
                      table.sourceHTML == nil else {
                    throw NativeReaderDocumentStoreError.tableValidationFailed(
                        "unsupported native-simple structure in \(table.id)"
                    )
                }
            case .nativeComplex:
                let supportedReasons: Set<String> = [
                    "mergedCells", "multiRowHeader", "wideTable", "formattedCells", "linkedCells"
                ]
                guard table.rowCount > 0,
                      table.columnCount > 0,
                      table.columnCount <= 16,
                      !table.cells.isEmpty,
                      !table.classificationReasons.isEmpty,
                      Set(table.classificationReasons).isSubset(of: supportedReasons),
                      table.cells.allSatisfy({
                          $0.classNames.isEmpty
                              && $0.inlineStyle == nil
                              && $0.borderSignatures.isEmpty
                      }),
                      table.sourceHTML == nil else {
                    throw NativeReaderDocumentStoreError.tableValidationFailed(
                        "unsupported native-complex structure in \(table.id)"
                    )
                }
            case .isolatedHTML:
                guard !table.classificationReasons.isEmpty,
                      let sourceHTML = table.sourceHTML,
                      sourceHTML.range(of: "<table", options: .caseInsensitive) != nil else {
                    throw NativeReaderDocumentStoreError.tableValidationFailed(
                        "missing isolated HTML for \(table.id)"
                    )
                }
            }
        }

        if document.eligibility.state == .nativeWithTableFallback,
           !tables.contains(where: { $0.renderingClassification == .isolatedHTML }) {
            throw NativeReaderDocumentStoreError.tableValidationFailed(
                "eligibility requires an isolated table in \(route.relativeSourcePath)"
            )
        }
    }

    static func resolvedMediaURL(
        for media: NativeReaderRuntimeMedia,
        route: NativeReaderDocumentRoute
    ) -> URL? {
        guard media.assetExists else {
            return nil
        }
        if let source = media.source,
           source.lowercased().hasPrefix("data:image/"),
           let embeddedURL = URL(string: source) {
            return embeddedURL
        }
        guard let relativePath = media.resolvedAssetPath,
              let corpusRootURL = route.corpusRootURL
        else {
            return nil
        }
        return resolvedDocumentURL(relativePath: relativePath, corpusRootURL: corpusRootURL)
    }

    private static func validateMedia(
        in document: NativeReaderRuntimeDocument,
        for route: NativeReaderDocumentRoute
    ) throws {
        let media = document.blocks.flatMap(\.media)
        guard Set(media.map(\.id)).count == media.count else {
            throw NativeReaderDocumentStoreError.mediaValidationFailed("duplicate media IDs in \(route.relativeSourcePath)")
        }

        for item in media {
            try Task.checkCancellation()
            // Some authoritative source packages reference media that was not
            // delivered with the corpus. That known source defect is rendered
            // as an explicit native placeholder; it must not force otherwise
            // complete legal text back to the chapter-wide HTML reader.
            if !item.assetExists {
                guard item.assetSHA256 == nil else {
                    throw NativeReaderDocumentStoreError.mediaValidationFailed(
                        "unexpected integrity hash for unavailable media \(item.id) in \(route.relativeSourcePath)"
                    )
                }
                continue
            }
            guard let assetURL = resolvedMediaURL(for: item, route: route) else {
                throw NativeReaderDocumentStoreError.mediaValidationFailed(
                    "unresolved asset \(item.id) in \(route.relativeSourcePath)"
                )
            }
            guard let data = try? Data(contentsOf: assetURL, options: [.mappedIfSafe]) else {
                throw NativeReaderDocumentStoreError.mediaValidationFailed(
                    "unreadable asset \(assetURL.lastPathComponent)"
                )
            }
            if let expectedHash = item.assetSHA256 {
                guard sha256(data) == expectedHash else {
                    throw NativeReaderDocumentStoreError.mediaValidationFailed(
                        "integrity mismatch for \(assetURL.lastPathComponent)"
                    )
                }
            } else if assetURL.scheme?.lowercased() != "data" {
                throw NativeReaderDocumentStoreError.mediaValidationFailed(
                    "missing integrity hash for \(assetURL.lastPathComponent)"
                )
            }
            guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetCount(imageSource) > 0,
                  let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any],
                  let pixelWidth = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                  let pixelHeight = properties[kCGImagePropertyPixelHeight] as? NSNumber,
                  pixelWidth.intValue > 0,
                  pixelHeight.intValue > 0 else {
                throw NativeReaderDocumentStoreError.mediaValidationFailed(
                    "undecodable asset \(assetURL.lastPathComponent)"
                )
            }
        }
    }

    private static func relativePath(for url: URL, below rootURL: URL) -> String? {
        let rootPath = rootURL.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(rootPath + "/") else { return nil }
        return String(path.dropFirst(rootPath.count + 1))
    }

    private static func resolvedDocumentURL(relativePath: String, corpusRootURL: URL) -> URL? {
        guard !relativePath.hasPrefix("/"),
              !relativePath.split(separator: "/").contains("..")
        else {
            return nil
        }
        let resolvedURL = relativePath
            .split(separator: "/")
            .reduce(corpusRootURL) { partial, component in
                partial.appendingPathComponent(String(component), isDirectory: false)
            }
            .standardizedFileURL
        guard resolvedURL.path.hasPrefix(corpusRootURL.standardizedFileURL.path + "/") else { return nil }
        return resolvedURL
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
