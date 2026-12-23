import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFile,writeFile,mkdtemp} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
const web=await readFile(new URL('../public/app.js',import.meta.url),'utf8');
const native=await readFile(new URL('../../NYC CC APP/permitext/Views/ResearchView.swift',import.meta.url),'utf8');
const models=await readFile(new URL('../../NYC CC APP/permitext/Models/ResearchNotebookModels.swift',import.meta.url),'utf8');
function extract(name) { const start=web.indexOf(`function ${name}(`);const end=web.indexOf('\n}',start);assert.ok(start>=0&&end>start);return web.slice(start,end+2); }
const context=vm.createContext({Date,Intl,Map});
vm.runInContext(['researchHistoryDayIndex','researchConversationHistoryGroups','researchConversationTitle'].map(extract).join('\n'),context);
const date='2026-09-28T12:00:00Z';
const rows=[
 {id:'evidence',messageCount:0,sourceCount:1,title:'',createdAt:date},
 {id:'answered',messageCount:2,title:'Question',createdAt:date},
 {id:'custom-draft',messageCount:0,title:'Authored title',createdAt:date},
 {id:'negative',messageCount:-1,title:'Unknown count',createdAt:date},
 {id:'pending-draft',messageCount:0,title:'',createdAt:date},
 {id:'old-question',messageCount:1,title:'Older question',createdAt:'2020-01-01T00:00:00Z'}
];
const frozen=JSON.stringify(rows);
const grouped=context.researchConversationHistoryGroups(rows,new Date(date));
assert.equal(JSON.stringify(rows),frozen);
assert.deepEqual(Array.from(grouped.flatMap(group=>group.conversations),x=>x.id),['answered','negative','old-question','evidence','custom-draft','pending-draft']);
const drafts=grouped.at(-1);
assert.equal(drafts.id,'drafts');assert.equal(drafts.label,'Drafts');assert.equal(drafts.collapsible,false);assert.equal(drafts.defaultExpanded,true);
assert.equal(context.researchConversationTitle(rows[0]),'Draft with selected evidence');
assert.equal(context.researchConversationTitle(rows[2]),'Authored title');
assert.equal(context.researchConversationTitle(rows[4]),'Research draft');
const passageDraft={messageCount:0,titleSource:'passage',title:'Long copied passage text',sources:[{kind:'selection',codePrefix:'BC',sectionNumber:'1004.1',title:'Design occupant load',selectedText:'The full selected passage is retained.'}]};
assert.equal(context.researchConversationTitle(passageDraft),'BC § 1004.1 — Design occupant load');
assert.equal(context.researchConversationTitle({...passageDraft,titleSource:'manual',title:'My custom title'}),'My custom title');
assert.equal(passageDraft.sources[0].selectedText,'The full selected passage is retained.');
for (const count of [undefined,null,'0',false,NaN,Infinity,-1,0.5]) {
 const result=context.researchConversationHistoryGroups([{id:'unknown',messageCount:count,createdAt:date}],new Date(date));
 assert.ok(result.every(group=>group.id!=='drafts'),'missing/invalid/nonzero counts stay in date chronology');
}
const pinnedDraft={...rows[0],isPinned:true};
const pinnedGroups=context.researchConversationHistoryGroups([rows[1],pinnedDraft,rows[4]],new Date(date));
assert.deepEqual(Array.from(pinnedGroups,x=>x.label),['Pinned','7 days','Drafts']);
assert.deepEqual(Array.from(pinnedGroups[0].conversations,x=>x.id),['evidence']);
assert.equal(context.researchConversationHistoryGroups([],new Date(date)).length,0);
assert.equal(context.researchConversationHistoryGroups([rows[0]],new Date(date))[0].id,'drafts');
const render=web.slice(web.indexOf('  researchConversationHistoryGroups(visibleHistoryConversations()).forEach'),web.indexOf('\nfunction visualEvidenceDataURL'));
assert.match(render,/document.createElement\(historyGroup.collapsible === false \? "span" : "button"\)/);
assert.match(render,/if \(historyGroup.collapsible !== false\) \{[\s\S]*?wireProjectSectionMotion/);
assert.match(render,/groupBody.append\(row\)/);
assert.match(native,/if index == 0 \|\| group != groups\.label\(for: orderedSummaries\[index - 1\]\) \{\s+HistoryListGroupLabel\(title: group,/);
assert.match(native,/ForEach\(Array\(orderedSummaries.enumerated\(\)\)/);
assert.doesNotMatch(native,/"Empty draft"/);
const helper=native.slice(native.indexOf('enum ResearchHistoryPresentation {'),native.indexOf('enum ResearchComposerDraftCache {'));
const controls=await readFile(new URL('../../NYC CC APP/permitext/Views/ListControls.swift',import.meta.url),'utf8');
const timestamp=controls.slice(controls.indexOf('enum ListTimestamp {'),controls.indexOf('enum ListSelectionMotion {'));
const model=models.slice(models.indexOf('struct ResearchHistoryContentFacts:'),models.indexOf('struct ResearchConversation:'));
const dates=controls.slice(controls.indexOf('struct HistoryListDates {'),controls.indexOf('struct HistoryListGroupLabel: View {'));
const dir=await mkdtemp(join(tmpdir(),'permitext-history-grouping-'));
await writeFile(join(dir,'rows.json'),JSON.stringify(rows.map(row=>({...row,updatedAt:date,sourceCount:row.sourceCount||0,sourceSectionIDs:[],projectContextReviewRequired:false,sourceStatus:'current'}))));
await writeFile(join(dir,'main.swift'),`import Foundation\n${model}\n${timestamp}\n${dates}\n${helper}\n
let data=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
let input=try JSONDecoder().decode([ResearchConversationSummary].self,from:data)
let ordered=ResearchHistoryPresentation.ordered(input)
precondition(ordered.map(\\.id)==["answered","negative","old-question","evidence","custom-draft","pending-draft"])
precondition(Set(ordered.map(\\.id))==Set(input.map(\\.id)))
var pinned=input[0];pinned.isPinned=true
precondition(ResearchHistoryPresentation.ordered([input[1],pinned,input[4]]).map(\\.id)==["evidence","answered","pending-draft"])
let groups = ResearchHistoryPresentation.GroupLabels(now: ISO8601DateFormatter().date(from: "2026-09-28T12:00:00Z")!)
func localMonth(_ timestamp: String, format: String) -> String {
 let formatter = DateFormatter(); formatter.dateFormat = format
 return formatter.string(from: ISO8601DateFormatter().date(from: timestamp)!)
}
let older = localMonth("2020-01-01T00:00:00Z", format: "MMMM yyyy")
precondition(ordered.map(groups.label) == ["7 days","7 days",older,"Drafts","Drafts","Drafts"])
precondition(groups.label(for: pinned) == "Pinned")
func dated(_ stamp: String) -> ResearchConversationSummary {
 ResearchConversationSummary(id: stamp, title: "", createdAt: stamp, updatedAt: stamp, messageCount: 2)
}
for (stamp, label) in [("2026-09-21T12:00:00.000Z","7 days"), ("2026-09-21T11:59:59.999Z","30 days"),
                       ("2026-09-21T08:00:00.123456-04:00","7 days"),
                       ("2026-08-29T12:00:00Z","30 days"), ("2026-08-29T11:59:59Z",localMonth("2026-08-29T11:59:59Z", format: "MMMM")), ("bad","Earlier")] {
 precondition(groups.label(for: dated(stamp)) == label)
}
precondition(ResearchHistoryPresentation.ordered([]).isEmpty)
let newest = dated("2026-09-28T10:00:00Z")
var oldest = dated("2026-09-28T08:00:00Z")
oldest.isPinned = true
let middle = dated("2026-09-28T05:00:00-04:00")
let original = [oldest, newest, middle]
let pin = ResearchHistoryPresentation.applyingPins([newest.id:true], to:original)
precondition(pin.map(\\.id) == [newest.id, oldest.id, middle.id])
let unpin = ResearchHistoryPresentation.applyingPins([oldest.id:false], to:pin)
precondition(unpin.map(\\.id) == [newest.id, middle.id, oldest.id])
precondition(ResearchHistoryPresentation.applyingPins([:], to:original) == original)
precondition(ResearchHistoryPresentation.applyingPins([pinned.id:true, input[1].id:true], to:[pinned,input[1]]).map(\\.id) == ["answered","evidence"])
precondition(input[0].displayTitle=="Draft with selected evidence")
precondition(input[2].displayTitle=="Authored title")
precondition(input[4].displayTitle=="Assistant draft")
var legacyDraft=ResearchConversationSummary(id:"legacy",title:"New Research",createdAt:input[4].createdAt,updatedAt:input[4].updatedAt,titleSource:"default")
precondition(legacyDraft.displayTitle=="Assistant draft")
legacyDraft.titleSource="manual"
precondition(legacyDraft.displayTitle=="New Research")
// Native messageCount is a required Int in actual Codable synthesis. Omission
// and invalid types must not quietly become a zero-count draft.
var object=(try JSONSerialization.jsonObject(with:data) as! [[String:Any]])[0]
for invalid:Any in [NSNull(),"0",false,0.5] {
 object["messageCount"]=invalid
 precondition((try? JSONDecoder().decode(ResearchConversationSummary.self,from:JSONSerialization.data(withJSONObject:object)))==nil)
}
object.removeValue(forKey:"messageCount")
precondition((try? JSONDecoder().decode(ResearchConversationSummary.self,from:JSONSerialization.data(withJSONObject:object)))==nil)
print("PASS actual native stable partition/title parity; invalid or missing count never defaults to draft")
`);
execFileSync('xcrun',['swiftc',join(dir,'main.swift'),'-o',join(dir,'verify')],{stdio:'inherit'});
execFileSync(join(dir,'verify'),[join(dir,'rows.json')],{stdio:'inherit'});
console.log('PASS web actual grouping: final always-visible Drafts, unchanged records/titles, stable order, unknown counts stay chronological.');
