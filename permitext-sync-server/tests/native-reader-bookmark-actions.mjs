import assert from 'node:assert/strict';
import { readFile, writeFile, mkdtemp, rm } from 'node:fs/promises';
import { execFileSync } from 'node:child_process';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
const button = await readFile(new URL('../../NYC CC APP/permitext/Views/ChapterReaderView.swift', import.meta.url), 'utf8');
const text = await readFile(new URL('../../NYC CC APP/permitext/Views/NativeChapterTextReaderView.swift', import.meta.url), 'utf8');
const a = button.indexOf('        Button {', button.indexOf('struct ReaderCurrentSectionBookmarkButton:'));
const b = button.indexOf('        } label:', a);
const c = text.indexOf('enum NativeReaderSavedText:');
const d = text.indexOf('struct NativeReaderPassageText', c);
assert.ok(a > 0 && b > a && c > 0 && d > c);
const fixture = `import Foundation
extension NSAttributedString.Key {
 static let nativeReaderSavedForeground = Self("nativeReaderSavedForeground")
 static let foregroundColor = Self("foregroundColor")
 static let backgroundColor = Self("backgroundColor")
 static let link = Self("link")
}
struct ReaderPassageSaveTarget { let sectionID: Int64; let codeVersion: String; let sessionID: UUID }
struct Version { let codeVersion = "2022" }
final class Library {
 var selectedVersion: Version? = Version()
 let privateSessionID = UUID()
 var saved = false
 var fail = false
 var toggleCount = 0
 var hasDestination = true
 var selectionRequests = 0
 let readerSaveDestinationName = "Project"
 var readerSaveDestinationProject: String? = "project"
 func toggleReaderDestinationSave(sectionID: Int64) -> Bool {
  toggleCount += 1
  if !hasDestination { selectionRequests += 1; return false }
  if !fail { saved.toggle() }; return saved
 }
}
struct UINotificationFeedbackGenerator {
 enum Feedback { case success }
 func notificationOccurred(_ value: Feedback) {}
}
final class ButtonFixture {
 let library = Library()
 let sectionID: Int64? = 1
 var displayedIsBookmarked = false
 var message: String?
 func showBookmarkConfirmation(_ message: String) { self.message = message }
 func tap() {
 ${button.slice(a + '        Button {'.length, b)}
 }
}
let button = ButtonFixture()
button.tap()
precondition(button.library.saved && button.message == "Saved to Project")
button.tap()
precondition(!button.library.saved && button.message == "Removed from Project" && button.library.toggleCount == 2)
button.tap()
button.library.fail = true
button.tap()
precondition(button.library.saved && button.displayedIsBookmarked && button.message == "Saved to Project")
let blocked = ButtonFixture()
blocked.library.hasDestination = false
blocked.tap()
precondition(!blocked.library.saved && !blocked.displayedIsBookmarked && blocked.message == nil && blocked.library.selectionRequests == 1)
typealias UIColor = String
enum ReaderSavedEvidenceStyle { static let foreground: UIColor = "evidence-teal" }
struct NativeChapterSelectionAddress: Hashable { let block: Int }
${text.slice(c, d)}
let address = NativeChapterSelectionAddress(block: 1)
let source = NSMutableAttributedString(string: "normal linked highlighted", attributes: [.foregroundColor:"original"])
source.addAttribute(.link, value:"https://example.test", range:NSRange(location:7,length:6))
source.addAttribute(.backgroundColor, value:"search", range:NSRange(location:14,length:11))
let saved = NativeReaderSavedText.whole.applying(to: source, address: address, accent: "accent")
precondition(saved.string == source.string)
precondition(saved.attribute(.foregroundColor, at:0, effectiveRange:nil) as? String == "evidence-teal")
precondition(saved.attribute(.link, at:8, effectiveRange:nil) as? String == "https://example.test")
precondition(saved.attribute(.foregroundColor, at:16, effectiveRange:nil) as? String == "original")
precondition(source.attribute(.foregroundColor, at:0, effectiveRange:nil) as? String == "original")
precondition(NativeReaderSavedText.none.applying(to: source, address: address, accent: "accent").isEqual(to:source))
let resultStyle = NativeReaderSavedText.none.emphasizingSearchResult()
let result = resultStyle.applying(to: source, address: address, accent: "code-accent")
precondition(result.string == source.string && !resultStyle.contains(block: 1))
precondition(result.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? String == "code-accent")
precondition(result.attribute(.foregroundColor, at: 8, effectiveRange: nil) as? String == "original")
precondition(result.attribute(.foregroundColor, at: 16, effectiveRange: nil) as? String == "original")
precondition(result.attribute(.nativeReaderSavedForeground, at: 0, effectiveRange: nil) == nil)
let savedResult = NativeReaderSavedText.ranges([address: [NSRange(location: 7, length: 6)]])
 .emphasizingSearchResult()
let savedResultText = savedResult.applying(to: source, address: address, accent: "code-accent")
precondition(savedResult.contains(block: 1))
precondition(savedResultText.attribute(.nativeReaderSavedForeground, at: 8, effectiveRange: nil) as? String == "evidence-teal")

print("PASS: save/remove button toggles immediately, removal failures retain saved state; saved color preserves source cache, text, links and search highlights")
`;
const directory = await mkdtemp(join(tmpdir(), 'permitext-bookmark-actions-'));
try {
 const file = join(directory, 'main.swift'), binary = join(directory, 'verify');
 await writeFile(file, fixture);
 execFileSync('xcrun', ['swiftc', file, '-o', binary], {stdio:'inherit'});
 execFileSync(binary, [], {stdio:'inherit'});
} finally { await rm(directory, {recursive:true, force:true}); }
