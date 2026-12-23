import assert from 'node:assert/strict';
import { readFile, mkdtemp, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const models = await readFile(new URL('../../NYC CC APP/permitext/Models/ResearchNotebookModels.swift', import.meta.url), 'utf8');
const notebook = await readFile(new URL('../../NYC CC APP/permitext/Views/NotebookView.swift', import.meta.url), 'utf8');
const research = await readFile(new URL('../../NYC CC APP/permitext/Views/ResearchView.swift', import.meta.url), 'utf8');
const start = models.indexOf('enum ResearchNotebookHandoffPresentation {');
assert.ok(start >= 0);
const actual = models.slice(start, models.indexOf('\n}\n', start) + 3);
const route = notebook.match(/    private func presentNotebookOpening\([\s\S]*?\n    \}/)?.[0];
assert.ok(route);
const destination = notebook.slice(notebook.indexOf('.navigationDestination(isPresented: Binding('), notebook.indexOf(route));
assert.match(destination, /\.onChange\(of: listLoadKey, initial: true\)[\s\S]*presentNotebookOpening\(opening\)/);
const temporary = await mkdtemp(join(tmpdir(), 'permitext-notebook-handoff-'));
try {
  const source = join(temporary, 'main.swift');
  const executable = join(temporary, 'handoff');
  await writeFile(source, `import Foundation\n${actual}\n
enum Tab { case notes, research }
final class CodeLibraryViewModel {
    struct NotebookCardOpening: Equatable {
        let id = UUID()
        let projectID: String
        let cardID: String
    }
    var selectedTab = Tab.research
    var notebookCardOpening: NotebookCardOpening?
    func completeNotebookCardOpening(_ opening: NotebookCardOpening) {
        precondition(opening == notebookCardOpening)
        notebookCardOpening = nil
    }
}
struct Route { let cardID: String; let openingID: UUID }
final class Session {
    let library = CodeLibraryViewModel()
    let projectID = "project"
    var isCurrentOwner = true
    var editorRoute = Route(cardID: "previous", openingID: UUID())
    var refreshed = false
    func refreshLocalDrafts() { refreshed = true }
    func noteRoute(for cardID: String, openingID: UUID) -> Route {
        precondition(refreshed)
        return Route(cardID: cardID, openingID: openingID)
    }
    ${route}
    func open(_ request: CodeLibraryViewModel.NotebookCardOpening) { presentNotebookOpening(request) }
}
let session = Session()
let request = CodeLibraryViewModel.NotebookCardOpening(projectID: "project", cardID: "answer")
session.library.notebookCardOpening = request
session.open(request)
session.library.selectedTab = .notes
session.open(.init(projectID: "project", cardID: "superseded"))
session.isCurrentOwner = false
session.open(request)
precondition(session.editorRoute.cardID == "previous" && !session.refreshed)
session.isCurrentOwner = true
session.open(request)
precondition(session.editorRoute.cardID == "answer" && session.editorRoute.openingID == request.id)
precondition(session.library.notebookCardOpening == nil)
let questions = ["Short question", String(repeating: "a", count: 2000), String(repeating: "👩🏽‍💻", count: 500), String(repeating: "e\\u{301}", count: 700)]
for question in questions {
    let label = ResearchNotebookHandoffPresentation.boundedText(question, maximumUTF16Count: 2_000)
    precondition(label.utf16.count <= 2_000)
    precondition(!label.contains("\\u{FFFD}"))
    let title = ResearchNotebookHandoffPresentation.boundedText(question, maximumUTF16Count: 160)
    precondition(title.utf16.count <= 160)
    precondition(!title.contains("\\u{FFFD}"))
}
precondition(ResearchNotebookHandoffPresentation.boundedText("Short question", maximumUTF16Count: 500) == "Short question")
let exact = String(repeating: "x", count: 500)
precondition(ResearchNotebookHandoffPresentation.boundedText(exact, maximumUTF16Count: 500) == exact)
print("Native Notebook handoff labels preserve graphemes and meet backend UTF-16 limits.")
`);
  const compiled = spawnSync('xcrun', ['swiftc', source, '-o', executable], { encoding: 'utf8' });
  assert.equal(compiled.status, 0, compiled.stderr);
  const ran = spawnSync(executable, [], { encoding: 'utf8' });
  assert.equal(ran.status, 0, ran.stderr);
  process.stdout.write(ran.stdout);
} finally { await rm(temporary, { recursive: true, force: true }); }

const sheet = notebook.slice(notebook.indexOf('struct NotebookSourceHandoffSheet:'), notebook.indexOf('private struct NativeNotebookEditorRoute:'));
assert.match(sheet, /if answer == nil \{\s+Picker\("Project"/);
assert.match(sheet, /owner != nil && owner == library\.privateRequestIdentity/);
assert.match(sheet, /library\.activeBackendProjectID == projectID/);
assert.match(sheet, /guard isCurrentOwner, hasProject, !isSaving else \{ return \}/);
assert.match(sheet, /clientMutationID: mutationID/);
assert.match(sheet, /kind: "researchAnswer", id: handoff\.id,[\s\S]+conversationID: handoff\.conversationID/);
assert.match(sheet, /try NotebookAnswerFormat\.blocks\(from: handoff\.answerText, headingID: reference\.id\)/);
assert.match(sheet, /drafts\.contains[\s\S]*?blocksAnswerAppend\(to: existing\)[\s\S]*?return/);
assert.match(notebook, /func blocksAnswerAppend[\s\S]*?cardID == card\.id, hasUnsynchronizedChanges[\s\S]*?pendingSave != nil \|\| editableContent != \.savedCard\(card\)/);
assert.match(sheet, /label: ResearchNotebookHandoffPresentation\.boundedText\(handoff\.question,/);
assert.match(sheet, /return SourceCapture\(title: handoff\.question,/);
assert.match(sheet, /onSaved\(cardID\)\s+dismiss\(\)/);
assert.match(research, /onDismiss: finishNotebookHandoff/);
assert.match(research, /library\.openNotebookCardInNotes\(destination\.cardID, projectID: destination\.projectID/);
assert.match(notebook, /library\.activeResearchConversationID = conversation\.id\s+library\.notebookAnswerOpening = \.init\(conversation: conversation, answerID: reference\.referenceID\)\s+library\.researchHistoryIsPresented = false\s+library\.follow\(\.research\)/);
assert.match(notebook, /questions\[answerID\] = titles\[answerID\]/);
assert.match(research, /current\.questionsByAnswerID\[message\.id\]/);
assert.match(research, /conversationScrollTarget = \.answer\(opening\.answerID, openingID: opening\.id\)/);
assert.match(research, /answerText: answer\.structuredCopyText/);
console.log('Native Assistant handoff keeps the saved answer and conversation identity, opens the Notes tab and links directly back to Assistant.');
