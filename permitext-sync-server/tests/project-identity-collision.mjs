import assert from 'node:assert/strict';
import { projectAliases, sameProject, passageInProject, defaultSyncCodeVersion } from '../public/sync-identity.js';
import { applySharedWorkspaceLayout } from '../public/workspace-layout-sync.js';
import { expandPullMutationsWithDependencies as expand } from '../app.mjs';

const scope = { userID: 'fixture', codeVersion: defaultSyncCodeVersion };
const project = clientID => ({...scope, id: 'fixture:project:' + scope.codeVersion + ':' + clientID,
  clientID, localFolderID: 2, name: 'Identical name'});
const a = project('a'), b = project('b');
const link = { ...scope, id:'link', folderClientID:'b', localFolderID:2, sectionID:1026 };
assert.equal(sameProject(a, b), false);
assert.equal(sameProject(a, {...a, localFolderID:9}), true);
assert.equal(sameProject(a, {id:a.id}), true);
assert.equal(passageInProject(link, a), false);
assert.equal(passageInProject(link, b), true);
assert.equal(passageInProject({...link, folderClientID:b.id}, b), true);
assert.equal(passageInProject({...link, folderClientID:null}, a), false);
assert.equal(projectAliases(a).includes('2'), false);
const local = {notebookColumns:[{id:'keep'}]};
assert.equal(applySharedWorkspaceLayout(local, {projectID:2,layout:{}}, a), local);
for (const parents of [[a,b],[b,a]]) {
  const all = parents.map(project => ({project}));
  const pull = record => expand([{projectSection:record}], all).filter(m=>m.project).map(m=>m.project.clientID);
  assert.deepEqual(pull(link), ['b']);
  assert.deepEqual(pull({...link,codeVersion:'other-edition'}), ['b']);
  assert.deepEqual(pull({...link,folderClientID:'missing',deletedAt:'2026-01-01'}), []);
  assert.deepEqual(pull({...link,folderClientID:null}), []);
  assert.deepEqual(pull({...link,userID:'different'}), []);
}

import { readFile } from 'node:fs/promises';
import { syncCodeVersion, syncMutationRecordID, passageProjectKey } from '../public/sync-identity.js';
import { planProjectEvidenceRemovals } from '../project-evidence-removal.mjs';
const source = await readFile(new URL('../public/app.js', import.meta.url), 'utf8');
const body = name => {
  const start = source.indexOf('function ' + name + '(');
  assert.notEqual(start, -1);
  return source.slice(start, source.indexOf('\n}', start) + 2);
};
const note = {...scope, id:'same', sectionID:1026, blockID:'a'};
const other = {...note, codeVersion:'other-edition'};
const state = { localAnnotations:[note, other], localSavedItems:[note, other],
  localProjectSections:[link, {...link, folderClientID:'a'}] };
const discard = Function('state','syncCodeVersion','syncMutationRecordID','passageProjectKey',
  'mutationKindAndRecord','normalizeAnnotationBlockID',
  body('savedEvidenceKey') + '\n' + body('discardLocalMutationOverlay') + '\nreturn discardLocalMutationOverlay;')(
    state, syncCodeVersion, syncMutationRecordID, passageProjectKey,
    mutation => ({kind:Object.keys(mutation)[0], record:Object.values(mutation)[0]}), value => value || '');
discard({annotation:note});
discard({savedItem:note});
discard({projectSection:link});
assert.deepEqual(state.localAnnotations, [other]);
assert.deepEqual(state.localSavedItems, [other]);
assert.deepEqual(state.localProjectSections.map(x=>x.folderClientID), ['a']);
const now = new Date().toISOString();
const action = {...link, folderClientID:'2', deletedAt:now, evidenceActionAt:now, evidenceRemovalID:'remove'};
const existing = [{project:project('2')}, {projectSection:{...link, folderClientID:null, updatedAt:now}}];
assert.deepEqual(planProjectEvidenceRemovals(scope.userID, existing, [{projectSection:action}]).mutations, []);
