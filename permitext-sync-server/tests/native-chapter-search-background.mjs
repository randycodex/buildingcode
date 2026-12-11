// Actual native chapter matching compared against the pre-change implementation.
import assert from 'node:assert/strict';
import {readFile, writeFile, mkdtemp, rm} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
const source = await readFile(new URL('../../NYC CC APP/permitext/Views/NativeChapterTextReaderView.swift',import.meta.url),'utf8');
const findControls = await readFile(new URL('../../NYC CC APP/permitext/Views/ChapterSearchSheet.swift',import.meta.url),'utf8');
const preparedIndex = await readFile(new URL('../../NYC CC APP/permitext/Views/NativeReaderChapterFindIndex.swift',import.meta.url),'utf8');
const baseline = await readFile(new URL('./fixtures/native-chapter-search-before-smooth.swift',import.meta.url),'utf8');
const current = source.slice(source.indexOf('enum NativeReaderSearchIndex {'),source.indexOf('\nenum NativeReaderReferenceKind:'));
const matchStart = source.indexOf('struct NativeReaderSearchMatch:');
const match = source.slice(matchStart,source.indexOf('\n}',matchStart)+2);
assert.ok(current.startsWith('enum '));
const updateStart = source.indexOf('    private func updateChapterSearch(');
assert.ok(updateStart >= 0);
const updateMethod = source.slice(updateStart, source.indexOf('\n    }', updateStart) + 6).replace('private func', 'func');
assert.match(source, /\.task\(id: "[^"\n]*route.id[^"\n]*searchQuery[^"\n]*isBrowserTabActive[^"\n]*"\) \{\s*await updateChapterSearch\(\)/, 'Visible Reader owns cancellable query work');
assert.match(source, /\.chapterFindBar\(isPresented: isSearchPresented\) \{ usesReaderBottomBar in\s*ChapterFindControls/, 'Find uses the chapter search placement');
assert.match(findControls, /if let readerOwner \{\s*content\.overlay\(alignment: \.bottom\)/, 'Find fills the bottom Reader controls area when hosted in the Reader tab');
assert.doesNotMatch(source, /NativeReaderSearchSheet|presentedInSearchSheet/, 'Find must not depend on a covered Reader task');
assert.doesNotMatch(source, /if !textLayout\.groups\.isEmpty && searchQuery/, 'Find must keep grouped paragraphs mounted');
const fixture = `import Foundation
struct NativeReaderRuntimeListItem: Sendable { var plainText: String; var children: [Self] = [] }
struct Cell: Sendable { var plainText: String }
struct Table: Sendable { var caption: String?; var cells: [Cell] = []; var footnotes: [String] = [] }
struct Media: Sendable { var accessibilityText: String?; var caption: String? }
struct NativeReaderRuntimeBlock: Sendable {
 enum Kind: Sendable {
  case paragraph, orderedList, unorderedList, table, image, figure
  var isTextOnly: Bool { self == .paragraph }
 }
 struct Run: Sendable { let text: String }
 var kind: Kind = .paragraph; var plainText: String = ""; var listItems: [NativeReaderRuntimeListItem] = []
 var table: Table?; var media: [Media] = []; var caption: String?
 var runs: [Run] = []
}
struct NativeReaderDisplayBlock: Sendable { var id: String; var sourceBlockID: String; var block: NativeReaderRuntimeBlock }
struct NativeReaderPreparedDocument: Sendable {
 struct Section: Sendable { let blockID: String; let sectionNumber: String? }
 struct Location: Sendable { let displayIndex: Int; let sectionTargetIndex: Int? }
 let displayBlocks: [NativeReaderDisplayBlock]
 let sectionTargets: [Section]
 let navigationIndex: [String: Location]
}
${match}
${baseline}
${current}
${preparedIndex}
@MainActor final class SearchLayout {
 var blocks: [NativeReaderDisplayBlock]
 init(_ blocks: [NativeReaderDisplayBlock]) { self.blocks = blocks }
 func findMatches(query: String) async -> [NativeReaderChapterFindHit] {
  let index = NativeReaderChapterFindIndex(.init(displayBlocks: blocks, sectionTargets: [], navigationIndex: [:]))
  return index.matches(query)
 }
}
@MainActor final class SearchHarness {
 struct Route { var id = "chapter-a" }
 var route = Route()
 var isBrowserTabActive = true
 var isSearchPresented = false
 var searchQuery = "concrete"
 var textLayout: SearchLayout
 var searchMatches: [NativeReaderChapterFindHit] = []
 var searchMatchesByBlock: [String: [NativeReaderSearchMatch]] = [:]
 var appliedSearchQuery: String?
 var appliedSearchRouteID: String?
 var isChapterSearchInProgress = false
 var activeSearchMatchID: String?
 init(_ blocks: [NativeReaderDisplayBlock]) { textLayout = SearchLayout(blocks) }
 ${updateMethod}
}
@main struct Main {
 @MainActor static func main() async {
  let texts = ["CONCRETE. Material definition.", "Concrete shall comply with this section.", "Concrete concrete CONCRETE", "Café entrances; CAFÉ accessible route.", "Egress 🚪 and façade: occupant load 100.1", "An accessible entrance needs sufficient clearance.", "🔎 prefix then CONCRETE.", "AIR-CONDITIONING. Equipment."]
  var blocks = texts.enumerated().map { NativeReaderDisplayBlock(id: "b\\($0.offset)", sourceBlockID: "s\\($0.offset)", block: .init(plainText: $0.element)) }
  blocks.append(.init(id: "list",sourceBlockID: "list",block: .init(kind: .orderedList,listItems: [.init(plainText: "Accessible route",children: [.init(plainText: "Concrete finish")])])))
  blocks.append(.init(id: "table",sourceBlockID: "table",block: .init(kind: .table,table: .init(caption: "Concrete table",cells: [.init(plainText: "Clearance 100.1")],footnotes: ["Accessible width"]))))
  blocks.append(.init(id: "image",sourceBlockID: "image",block: .init(kind: .image,media: [.init(accessibilityText: "Accessible diagram",caption: "Concrete assembly")])))
  blocks.append(.init(id: "b0",sourceBlockID: "duplicate",block: .init(plainText: "Concrete duplicate source ID behavior")))
  let queries = ["", " ", "concrete", "Concrete", "cafe", "façade", "🚪", "100.1", "accesible", "accessble entrnce", "clearance", "nonexistent", "air-conditioning", "concrete finish"]
  for query in queries {
   let expected = ReferenceNativeReaderSearchIndex.matches(query: query,in: blocks)
   let actual = NativeReaderSearchIndex.matches(query: query,in: blocks)
   precondition(actual == expected,"Exact order/range/snippet parity for \\(query)")
   let asyncResult = await NativeReaderSearchIndex.matchesAsync(query: query,in: blocks)
   precondition(asyncResult == expected,"Background result parity")
   let grouped = Dictionary(grouping: actual,by: \\.blockID)
   for block in blocks { precondition((grouped[block.id] ?? []) == actual.filter { $0.blockID == block.id }) }
  }
  let cancelled = Task {
   while !Task.isCancelled { await Task.yield() }
   return await NativeReaderSearchIndex.matchesAsync(query: "concrete",in: blocks)
  }
  cancelled.cancel()
  let cancelledResult = await cancelled.value
  precondition(cancelledResult.isEmpty,"Cancelled query must not publish matches")
  // Native Reader navigation now follows document order regardless of ranking.
  let expected = NativeReaderChapterFindIndex(.init(displayBlocks: blocks, sectionTargets: [], navigationIndex: [:])).matches("concrete")
  let sheet = SearchHarness(blocks)
  sheet.isSearchPresented = true
  await sheet.updateChapterSearch()
  precondition(sheet.searchMatches == expected && !sheet.isChapterSearchInProgress, "Visible Reader publishes chapter-scoped matches")
  precondition(sheet.activeSearchMatchID == nil, "Typing must not claim a passage was visited before navigation")
  sheet.textLayout.blocks = []
  sheet.isSearchPresented = false
  await sheet.updateChapterSearch()
  precondition(sheet.searchMatches == expected, "Closing controls must not rescan completed query")
  sheet.searchQuery = " "
  await sheet.updateChapterSearch()
  precondition(sheet.searchMatches.isEmpty && sheet.searchMatchesByBlock.isEmpty && sheet.activeSearchMatchID == nil && !sheet.isChapterSearchInProgress, "Empty query resets all display state")

  let rapid = SearchHarness(blocks)
  await rapid.updateChapterSearch()
  rapid.searchQuery = "cafe"
  let abandoned = Task { await rapid.updateChapterSearch() }
  while !rapid.isChapterSearchInProgress { await Task.yield() }
  rapid.searchQuery = "concrete"
  abandoned.cancel(); await abandoned.value
  await rapid.updateChapterSearch()
  precondition(rapid.searchMatches == expected, "A to B to A must restore A after B cleared the applied cache")

  for changesRoute in [true, false] {
   let h = SearchHarness(blocks)
   let obsolete = Task { await h.updateChapterSearch() }
   while !h.isChapterSearchInProgress { await Task.yield() }
   if changesRoute { h.route.id = "chapter-b" } else { h.isBrowserTabActive = false }
   await obsolete.value
   precondition(h.searchMatches.isEmpty && h.appliedSearchQuery == nil, "Obsolete route/inactive tab must not publish")
   if !changesRoute {
    await h.updateChapterSearch()
    precondition(!h.isChapterSearchInProgress, "Inactive tab releases progress")
    h.isBrowserTabActive = true
   }
   await h.updateChapterSearch()
   precondition(h.searchMatches == expected && h.appliedSearchRouteID == h.route.id && !h.isChapterSearchInProgress)
  }
  let provisions = ["101.1 Title.", "🪟 Keep the windows clear. See Table 101.3.", "Lot lines have setbacks.",
                    "101.2 Scope.", "The exact phrase windows lot lines occurs here.", "The words windows recur.",
                    "101.3 Intent.", "Another reference to lot lines only."].enumerated().map {
   NativeReaderDisplayBlock(id: "block-\\($0.offset)", sourceBlockID: "source-\\($0.offset)", block: .init(plainText: $0.element))
  }
  let headings = [0, 3, 6]
  let navigation = Dictionary(uniqueKeysWithValues: provisions.enumerated().map { item in
   (item.element.id, NativeReaderPreparedDocument.Location(displayIndex: item.offset,
     sectionTargetIndex: headings.lastIndex(where: { $0 <= item.offset })))
  })
  let index = NativeReaderChapterFindIndex(.init(displayBlocks: provisions,
    sectionTargets: headings.enumerated().map { .init(blockID: provisions[$0.element].id, sectionNumber: "101.\\($0.offset + 1)") },
    navigationIndex: navigation))
  let loose = index.matches("windows lot lines")
  precondition(loose.map(\\.kind) == [.keywords, .phrase], "Arrows travel in reading order and keyword hits stay in their provision")
  precondition(loose.first?.highlights.map(\\.blockID) == ["block-1","block-2","block-2"])
  precondition(loose.first?.anchor.range.location == "🪟 Keep the ".utf16.count)
  precondition(index.matches("§ 101.2").first?.kind == .sectionNumber)
  precondition(index.matches("BC 101.2").first?.anchor.blockID == "block-3")
  precondition(index.matches("Table 101.2").isEmpty, "A table query must not jump to an unrelated section with the same number")
  precondition(index.matches("Table 101.3").first?.anchor.blockID == "block-1", "A table reference can occur outside the identically numbered section")
  precondition(index.matches("Scope 101.2").first?.kind == .keywords, "Ordinary words before a number must participate in the search")
  precondition(index.matches("windows setbacks intent").isEmpty)
  print("PASS: legacy search parity, Find index offsets, keyword boundaries, section jumps, stale-query cancellation, and cached matching")
 }
}
`;
const dir = await mkdtemp(join(tmpdir(),'permitext-chapter-search-'));
try {
 await writeFile(join(dir,'verify.swift'),fixture);
 execFileSync('xcrun',['swiftc','-parse-as-library',join(dir,'verify.swift'),'-o',join(dir,'verify')],{stdio:'inherit'});
 execFileSync(join(dir,'verify'),[],{stdio:'inherit'});
} finally { await rm(dir,{recursive:true,force:true}); }
