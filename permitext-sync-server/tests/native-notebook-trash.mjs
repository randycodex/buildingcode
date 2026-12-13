import assert from 'node:assert/strict';
import {readFile, writeFile, mkdtemp, rm} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {tmpdir} from 'node:os';
import {join} from 'node:path';

const [notes, settings, library] = await Promise.all(['NotebookView','SettingsView','../ViewModels/CodeLibraryViewModel'].map(name =>
  readFile(new URL('../../NYC CC APP/permitext/Views/'+name+'.swift',import.meta.url),'utf8')));
assert.equal(notes.match(/recoverable: true/g)?.length,2,'Both editor and multi-select must request recoverable deletion');
assert.doesNotMatch(notes,/recoverable: false|Delete Permanently/);
for (const method of ['deleteSelectedNotes','deleteCard']) {
  const start = notes.indexOf('private func '+method+'()');
  const path = notes.slice(start,notes.indexOf('\n    }',start));
  assert.match(path,/notebookTrashIsSafe[\s\S]+library\.deleteNotebookCard[\s\S]+expectedVersion:[\s\S]+recoverable: true/);
}
assert.match(settings,/"notebookCard": "Notes"/);
assert.match(settings,/entry.kinds.*contains/);
assert.doesNotMatch(settings,/clearProjects|Delete All Notes/);
assert.match(settings,/ForEach\(visibleEntries\)/);
assert.match(settings,/updateContentTrash\(action: "restore", id: entry.id, projectID: projectID\)/);
assert.match(library,/if id\?\.hasPrefix\("notebook:"\) == true, result\.restoredCount == 1 \{\s+notebookReconnectRevision &\+= 1[\s\S]*?return\s+\}\s+await pullRemoteUserContentIfPossible/);
assert.match(notes,/onChange\(of: library\.notebookReconnectRevision\)[\s\S]*?loadCards\(forceNetwork: true\)/);
if (process.platform === 'darwin') {
  const dir = await mkdtemp(join(tmpdir(),'pc-trash-'));
  try {
    const controls = await readFile(new URL('../../NYC CC APP/permitext/Views/ListControls.swift',import.meta.url),'utf8');
    const timestamp = controls.slice(controls.indexOf("enum ListTimestamp {"), controls.indexOf("enum ListSelectionMotion"));
    assert.ok(settings.includes("ListTimestamp.date(from: entry.expiresAt)"));
    assert.ok(!settings.includes("entry.expiresAt.prefix"));
    const models = await readFile(new URL('../../NYC CC APP/permitext/Models/CodeModels.swift',import.meta.url),'utf8');
    assert.match(models,/var projectTrashOnly: Bool\? = false/);
    const recovery = models.slice(models.indexOf("struct ContentTrashEntry:"), models.indexOf("struct ContentTrashRequest:"));
    const summary = library.slice(library.indexOf("struct RecoveryEvidence:"),library.indexOf("struct ProjectPresentationResult:"));
    const start = notes.indexOf('private func notebookTrashIsSafe(');
    const policy = notes.slice(start,notes.indexOf('\n}',start)+2);
    const file = join(dir,'main.swift');
    await writeFile(file,`
import Foundation
${timestamp}
var local = Calendar(identifier: .gregorian)
local.timeZone = TimeZone(identifier: "America/New_York")!
for raw in ["2027-01-12T02:47:00.000Z","2027-01-12T02:47:00Z"] {
    precondition(local.component(.day, from: ListTimestamp.date(from:raw)!) == 11)
}
${recovery}
struct CodeFolder { let id: Int64 }
${summary}
let first = RecoveryEvidence(passages:["one","two"],notes:["note"])
let second = RecoveryEvidence(passages:["two"],notes:["note"])
precondition(RecoveryEvidence.summary([CodeFolder(id:1),CodeFolder(id:2)],evidence:[1:first,2:second]) == "2 saved passages · 1 section note")
let decoder = JSONDecoder()
let preview = try decoder.decode(ContentTrashResponse.self,from: Data(#"{"entry":{"id":"a","title":"Office","count":1,"deletedAt":"x","expiresAt":"y","kinds":["annotation"],"items":[{"kind":"annotation","excerpt":"text"}]}}"#.utf8))
precondition(preview.entry?.items?.first?.excerpt == "text" && preview.entry?.kinds == ["annotation"])
let list = try decoder.decode(ContentTrashResponse.self,from:Data(#"{"entries":[],"restoredCount":1,"skippedCount":0}"#.utf8))
precondition(list.entry == nil && list.restoredCount == 1)
precondition((try? decoder.decode(ContentTrashResponse.self,from:Data("{}".utf8))) == nil)
struct NativeNotebookDraft { let cardID: String?; let hasUnsynchronizedChanges: Bool }
struct Entry { let value: NativeNotebookDraft }
struct ProjectHubOfflineCache {
  let values: [NativeNotebookDraft]
  func entries(_ type:NativeNotebookDraft.Type, accountID:String, projectID:String, scopePrefix:String) throws -> [Entry] {
    precondition(accountID == "a" && projectID == "p" && scopePrefix == "native-notebook-draft:")
    return values.map(Entry.init)
  }
}
${policy}
let cache = ProjectHubOfflineCache(values:[
  .init(cardID:"clean",hasUnsynchronizedChanges:false),
  .init(cardID:"dirty",hasUnsynchronizedChanges:true),
  .init(cardID:nil,hasUnsynchronizedChanges:true)])
func safe(_ ids:Set<String>) -> Bool {
  try! notebookTrashIsSafe(cache:cache,accountID:"a",projectID:"p",ids:ids)
}
precondition(safe(["clean","uncached"]))
precondition(!safe(["dirty"]))
precondition(!safe(["clean","dirty"]))
`);
    execFileSync('xcrun',['swift',file],{stdio:'inherit'});
  } finally {await rm(dir,{recursive:true,force:true});}
}
