import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';

const source = readFileSync(new URL('../../NYC CC APP/permitext/Views/ChapterSearchSheet.swift', import.meta.url), 'utf8');
const model = source.slice(source.indexOf('struct ChapterExpansion'), source.indexOf('struct ChapterSectionPicker:'));
const row = source.slice(source.indexOf('struct ChapterSectionPickerRow:'));
execFileSync('swift', ['-'], { stdio: ['pipe', 'inherit', 'inherit'], input: `
import Foundation
${model}
${row}
let titles = ["601 General", "601.1 Scope", "602 Plenums", "602.2 Construction",
              "602.2.1 Materials", "602.2.1.1 Wiring", "602.2.1.1.1 Detail", "603 Ducts"]
var selected = ""
let rows = titles.map { title in
    let number = String(title.split(separator: " ")[0])
    return ChapterSectionPickerRow(id: number, number: number, title: title,
        depth: ChapterSectionPickerRow.depth(title: title, sectionNumber: number, fallback: 1),
        isCurrent: number == "602.2", action: { selected = number })
}
let outline = ChapterOutline(rows: rows)
var state = ChapterExpansion(chapterID: 1, expanded: ["601"])
state.expanded.formUnion(outline.current!.ancestors)
func ids(_ query: String = "") -> [String] {
    outline.visible(expanded: state.expanded, query: query).map { $0.id }
}
precondition(ids() == ["601", "601.1", "602", "602.2", "603"])
precondition(ids("wIrInG") == ["602.2.1.1"])
precondition(ids("602.2.1").count == 3 && ids("missing").isEmpty)
outline.visible(expanded: [], query: "detail").first!.row.action()
precondition(selected == "602.2.1.1.1")
state.expanded.remove("602")
precondition(ids() == ["601", "601.1", "602", "603"])
precondition(outline.entries[6].ancestors.count == 4)
print("PASS: current branch, retained expansion, collapse, deep search and jump")
` });
