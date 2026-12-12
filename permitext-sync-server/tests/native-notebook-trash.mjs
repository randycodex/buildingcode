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
assert.match(settings,/id\.hasPrefix\("notebook:"\)/);
assert.match(settings,/ForEach\(noteEntries\)[\s\S]+updateContentTrash\(action: "restore", id: entry.id\)/);
assert.match(library,/if id\?\.hasPrefix\("notebook:"\) == true, result\.restoredCount == 1 \{\s+notebookReconnectRevision &\+= 1[\s\S]*?return\s+\}\s+await pullRemoteUserContentIfPossible/);
assert.match(notes,/onChange\(of: library\.notebookReconnectRevision\)[\s\S]*?loadCards\(forceNetwork: true\)/);
if (process.platform === 'darwin') {
  const dir = await mkdtemp(join(tmpdir(),'pc-trash-'));
  try {
    const start = notes.indexOf('private func notebookTrashIsSafe(');
    const policy = notes.slice(start,notes.indexOf('\n}',start)+2);
    const file = join(dir,'main.swift');
    await writeFile(file,`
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
