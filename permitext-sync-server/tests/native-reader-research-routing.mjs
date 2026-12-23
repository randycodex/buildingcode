// Compile the production routing method to verify owner and conversation behavior.
import assert from 'node:assert/strict';
import { readFile, writeFile, mkdtemp, rm } from 'node:fs/promises';
import { execFileSync } from 'node:child_process';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
const source = await readFile(new URL('../../NYC CC APP/permitext/ViewModels/CodeLibraryViewModel.swift', import.meta.url), 'utf8');
const start = source.indexOf('    func sendToResearch(');
const prompt = source.indexOf('    func askAssistant(', start);
const ack = source.indexOf('    func acknowledgePendingResearchSelections(', prompt);
const end = source.indexOf('    private func performPrivateAccountRequest', start);
assert.ok(start >= 0 && end > ack && ack > prompt && prompt > start);
const selection = await readFile(new URL('../../NYC CC APP/permitext/Views/NativeChapterSelection.swift', import.meta.url), 'utf8');
const model = selection.slice(selection.indexOf('struct NativeChapterSelectionAddress:'),selection.indexOf('struct NativeChapterSelectionTarget:'));
assert.ok(model.includes('final class NativePassageMenuSelection'));
const models = await readFile(new URL('../../NYC CC APP/permitext/Models/ResearchNotebookModels.swift', import.meta.url), 'utf8');
const request = models.match(/^struct ResearchSelectionRequest:[\s\S]*?^}/m);
assert.ok(request);
const fixture = `
import Foundation
enum UserContentSyncCodeVersion { static func server(_ version: String) -> String { version } }
${request[0]}
extension ResearchSelectionRequest {
 init(text: String) { self.init(sectionID: "12339", selectedText: text) }
}
${model}
let address = NativeChapterSelectionAddress(block: 1)
func pos(_ n: Int) -> NativeChapterSelectionPosition { .init(address: address, offset: n) }
let word = NativeChapterSelectionRange(pos(4),pos(8))
let full = NativeChapterSelectionRange(pos(0),pos(16))
let target = NativePassageMenuSelection(range: word, content: .init(text: "word", citations: [.init(text: "word")]))
let originalAction = { (target.range, target.noteContent?.text, target.content?.citations.first?.selectedText) }
precondition(originalAction().1 == "word")
target.expand(to: full, content: .init(text:"One word or more", citations:[.init(text:"One word or more")]))
precondition(originalAction() == (full, "One word or more", "One word or more"))
target.expand(to: full, content: .init(text:"One word or more", citations:[.init(text:"word")]))
precondition(target.noteContent == nil, "Never insert an excerpt whose citations disagree with the highlighted text")
enum Tab { case reader, research, bookmarks }
final class Library {
 weak var sharedAccountLibrary: Library?
 var activeResearchConversationID: String?
 var selectedTab = Tab.reader
 var researchDestinationChoice: [ResearchSelectionRequest] = []
 func follow(_ tab: Tab, from title: String?) { selectedTab = tab }
 var pendingResearchSelections: [ResearchSelectionRequest] = []
 ${source.slice(start, prompt) + source.slice(ack, end)}
}
let owner = Library()
let first = ResearchSelectionRequest(text: "First paragraph")
let second = ResearchSelectionRequest(text: "Second paragraph")
let reference = ResearchSelectionRequest.sectionReference(id: 12339, codeVersion: "2022")
precondition(reference.directAttachment == reference)
var expected = first
expected.includeOfficialFigures = true
precondition(first.directAttachment == expected && first.includeOfficialFigures == nil)
for guarded in [
 ResearchSelectionRequest(sectionID: "1", selectedText: "text", selectionMode: "passage"),
 ResearchSelectionRequest(sectionID: "1", selectedText: "text", codeVersion: "2022"),
 ResearchSelectionRequest(sectionID: "1", selectedText: "text", savedItemID: "saved"),
 ResearchSelectionRequest(sectionID: "1", selectedText: "text", richSourceIDs: ["table"]),
 ResearchSelectionRequest(sectionID: "1", selectedText: "text", visualSourceIDs: ["map"]),
 ResearchSelectionRequest(sectionID: "1", selectedText: "text", visualReviewConfirmed: false),
 ResearchSelectionRequest(sectionID: "1", selectedText: "text", includeOfficialFigures: false)
] { precondition(guarded.directAttachment == nil) }
owner.sendToResearch(first)
precondition(owner.selectedTab == .research)
precondition(owner.pendingResearchSelections == [first])
owner.activeResearchConversationID = "open-conversation"
owner.acknowledgePendingResearchSelections([first])
owner.selectedTab = .reader
owner.sendToResearch(second)
precondition(owner.selectedTab == .reader)
precondition(owner.activeResearchConversationID == "open-conversation")
precondition(owner.pendingResearchSelections.isEmpty)
precondition(owner.researchDestinationChoice == [second])
owner.attachSelections(owner.researchDestinationChoice)
owner.researchDestinationChoice = []
owner.attachSelections([second])
precondition(owner.selectedTab == .research && owner.activeResearchConversationID == "open-conversation")
precondition(owner.pendingResearchSelections == [second])
owner.acknowledgePendingResearchSelections([second])
owner.selectedTab = .reader
let independent = Library()
independent.sharedAccountLibrary = owner
independent.sendToResearch(first)
precondition(owner.researchDestinationChoice == [first])
precondition(independent.pendingResearchSelections.isEmpty && owner.pendingResearchSelections.isEmpty)
precondition(owner.selectedTab == .reader && independent.selectedTab == .reader)
owner.activeResearchConversationID = nil
owner.attachSelections(owner.researchDestinationChoice)
owner.researchDestinationChoice = []
precondition(owner.selectedTab == .research && owner.pendingResearchSelections == [first])
owner.acknowledgePendingResearchSelections([first])
owner.selectedTab = .reader
independent.sendToResearch(second)
precondition(owner.selectedTab == .research)
precondition(owner.pendingResearchSelections == [second])
print("PASS: first passage opens Research; existing conversation retains Reader; secondary Readers route to owner; duplicate pending selections suppressed")
`;
const directory = await mkdtemp(join(tmpdir(), 'permitext-reader-research-'));
try {
 const file = join(directory, 'main.swift'), binary = join(directory, 'verify');
 await writeFile(file, fixture);
 execFileSync('xcrun', ['swiftc', file, '-o', binary], {stdio:'inherit'});
 execFileSync(binary, [], {stdio:'inherit'});
} finally { await rm(directory, {recursive:true, force:true}); }
