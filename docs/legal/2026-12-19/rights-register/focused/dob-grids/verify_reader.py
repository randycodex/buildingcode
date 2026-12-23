"""Verify the iOS and web reader projections on macOS using the actual bundled tables."""
import ctypes, json, subprocess, re, html, sys
from pathlib import Path
from verify import LIB, HERE, require, sha
from rehearse import run

root=HERE.parents[5]
ios=root/'NYC CC APP/permitext'
web=root/'permitext-sync-server/public'
candidates=json.loads((HERE/'reader-candidates.json').read_bytes())
require(set(candidates)=={'715.5','721.2.3(3)','1028.6.2'},'scope')
tables=[t for t in json.loads((LIB/'bundle.json').read_bytes())['tables'] if t.get('htmlStructureReference')]
index=json.loads((LIB.parent/'native-reader-index.json').read_bytes())
decode=ctypes.CDLL('/usr/lib/libcompression.dylib').compression_decode_buffer
native=[]
chapters=[]
for entry in index['entries']:
    if entry['relativePath'] not in [f'2014-construction-codes/chapters/bc-{n}.html' for n in (7,10)]:
        continue
    chapters.append((LIB.parent/entry['relativePath']).read_text())
    data=(LIB.parent/entry['documentPath']).read_bytes()
    buf=ctypes.create_string_buffer(10**7)
    size=decode(buf,len(buf),data,len(data),None,0x801)
    require(sha(buf.raw[:size])==entry['documentSHA256'],'native data')
    native.extend(x['table'] for x in json.loads(buf.raw[:size])['blocks'] if x.get('table'))
require(len(native)==len(tables)==54,'native tables')
blocks=[]
expected=[]
mapping=json.loads((LIB/'prepared/section-map.json').read_bytes())
for t in tables:
    section=mapping['BC '+t['sectionNumber']]
    source=json.loads((LIB/f'prepared/sections/{section}.json').read_bytes())
    block=next(z for z in source['blocks'] if z.get('tableID')==t['id'])
    blocks.append(block)
    expected.append(candidates.get(t['reference'],{}).get('block',block))
expected_chapters=chapters.copy()
for old,new in zip(blocks,expected):
    require(sum(x.count(old['html']) for x in chapters)==1,old['id'])
    expected_chapters=[x.replace(old['html'],new['html']) for x in expected_chapters]

def execute(cmd,data):
    return json.loads(subprocess.check_output(cmd,input=json.dumps(data).encode()))

js="""
const fs=require('fs'), vm=require('vm');
const app=fs.readFileSync(process.argv[1],'utf8');
const ctx={rewritePublishedLocalLawLinks:s=>s,annotatedBlocksForSection:s=>s.blocks};
vm.runInNewContext(app.slice(app.indexOf('const readerSplitHTMLCache'),app.indexOf('\\nfunction splitAnnotatedCodeBlock',app.indexOf('const readerSplitHTMLCache'))),ctx);
const blocks=JSON.parse(fs.readFileSync(0,'utf8'));
const render=items=>ctx.readerAnnotatedBlocksForSection({blocks:items.map(b=>Object.freeze(b))});
const result=render(blocks);
if(JSON.stringify(result)!==JSON.stringify(render(result))) throw Error('repeat projection');
process.stdout.write(JSON.stringify(result));
"""
require(execute(['node','-e',js,str(web/'app.js')],blocks)==expected,'web blocks')
store=(ios/'Data/NativeReaderDocumentStore.swift').read_text()
view=(ios/'Views/ContentBlockView.swift').read_text()
def between(src,start,end):
    return src[src.index(start):src.index(end,src.index(start))]
swift='import Foundation\n'+between(store,'enum NativeReaderRuntimeTextStyle','enum NativeReaderRuntimeListSegmentKind')
swift+=between(store,'enum NativeReaderRuntimeTableRenderingClassification','struct NativeReaderRuntimeMedia')
swift+=between(view,'enum DOB2014ReaderTables','struct NativeReaderTableBlockView')
swift+="""
struct Cell: Decodable { let row, column: Int; let html: String }
struct Table: Decodable { let id: String; let cells: [Cell] }
struct Input: Decodable {
    let chapters: [String]
    let tables: [Table]
    let native: [NativeReaderRuntimeTable]
}
let data = try JSONDecoder().decode(Input.self, from: FileHandle.standardInput.readDataToEndOfFile())
let values = data.tables.map { t in t.cells.map { DOB2014ReaderTables.cellHTML($0.html, tableID:t.id, row:$0.row, column:$0.column) } }
let native = data.native.map { t in t.cells.map { cell in
    let runs = DOB2014ReaderTables.runs(cell, tableID:t.id)
    return runs == cell.runs ? nil : runs.map(\\.text).joined()
} }
let pages = data.chapters.map(DOB2014ReaderTables.html)
precondition(pages == pages.map(DOB2014ReaderTables.html))
FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: [pages,values,native] as [Any]))
"""
scratch=Path(sys.argv[1])
script=scratch/'verify-reader.swift'
with script.open('x') as f: f.write(swift)
try:
    pages,values,changed=execute(['swift',str(script)],dict(chapters=chapters,tables=tables,native=native))
finally:
    if script.exists() and script.read_text()==swift:
        script.unlink()
require(pages==expected_chapters,'iOS fallback')
edits=0
for t,v in zip(tables,values):
    wanted=candidates.get(t['reference'],{}).get('table',t)
    require(v==[c['html'] for c in wanted['cells']],t['id'])
for t,delta in zip(native,changed):
    target=next((i for i in candidates.values() if i['table']['caption']==t['caption']),None)
    for c,new in zip(t['cells'],delta):
        loc=[c['row'],c['column']]
        if not target or loc not in target['coordinates']:
            require(new is None,(t['caption'],loc))
            continue
        source=next(z['html'] for z in target['table']['cells'] if [z['row'],z['column']]==loc)
        text=html.unescape(re.sub('<[^>]+>','',source.replace('<br>','\n')))
        require(text==new,(t['caption'],loc,text,new))
        edits+=1
require(edits==14,edits)
print('Verified 54 native, structured, HTML and web tables. Exactly 14 projected cell changes.')
run()
