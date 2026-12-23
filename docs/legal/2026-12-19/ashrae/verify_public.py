"""Offline evidence and delivery checks for the separate public candidate."""
import csv, ctypes, gzip, zipfile, xml.etree.ElementTree as XML
from publish import *

A=Path(sys.argv[1]).resolve()
W=A/'work'
O=W/ED
P=O/'prepared'
server=W/'permitext-sync-server'
web=server/'public/downloaded-library'
base=baseline()
for file,digest in base.items():
    require(sha((ROOT/file).read_bytes())==digest,file)
print('Original files unchanged:',len(base),flush=True)
pages,doc,law=source(A)
# Independently replay the old importer and match each old body before comparing coverage.
legacy=[line for p in pages for line in p if not line.isdigit()]
seen=set();bounds=[]
for i,line in enumerate(legacy):
    m=re.fullmatch(r'(\d{1,2})\.\s+([A-Z][A-Z ,/&()-]+)',line) or re.fullmatch(r'(APPENDIX\s+[A-Z])\s*[-—:]?\s*(.*)',line,re.I)
    if m and m[1].upper() not in seen:
        bounds.append(i);seen.add(m[1].upper())
require(len(bounds)==19,'previous boundaries')
for off,idx in enumerate(bounds):
    body=read(ROOT/ED/f'prepared/sections/{33000049+off}.json')['officialText'].splitlines()
    if body[0].startswith('Official DOB'):body=body[2:]
    require(body==legacy[idx+1:(bounds+[len(legacy)])[off+1]],off)
lines=recover(pages,doc)
changes,log=decisions(lines,law)
require(len(log)==129 and sum(row[4]=='link' for row in log)==103,'dispositions')
require(len([l for l in log if l[4].startswith('retain')])==20,'enacted notes')
require(len([l for l in log if l[4].startswith('hold')])==4,'held')
sections=read(P/'chapters/32000013.json')['groups']
ids=[g['sections'][0]['id'] for g in sections]
require(ids==[33000000+p[2] for p in PARTS],'section order')
require(len(set(ids))==32 and set(range(33000049,33000068))<=set(ids),'IDs')
chapter=(O/'chapters/32000013.html').read_text()
records={i:read(P/f'sections/{i}.json') for i in ids}
# Compare retained lines in sequence, not a bag of words. New link labels
# are not legal text. Preserve the right-hand column beside the note on p.316.
wanted=[]
for k,(n,j,line) in enumerate(lines):
    if any(lo<=n<=hi for lo,hi in SUPPLEMENT.items()):continue
    if n>28 and line.isdigit():continue
    if k not in changes:wanted.append(line)
    elif n==316:wanted.append(line[line.index(RIGHT[j-47]):])
    elif '(Informative Note:' in line and not line.startswith('(Informative Note:'):
        wanted.append(line.split('(Informative Note:')[0].strip())
def plain(s):
    return html.unescape(re.sub('<[^>]*>','',s.replace('<br>','\n').replace('</p><p>','\n\n')))
actual=[];links=[]
for sid,record in records.items():
    block=record['blocks'][0]
    h=block['html']
    require(h in chapter and plain(h)==record['officialText']==block['plainText'],sid)
    anchors=re.findall('href="([^"]+)"',h)
    require(anchors and all(re.fullmatch(re.escape(URL)+r'#page=\d+',url) and 2<=int(url.split('=')[-1])<=409 for url in anchors),sid)
    links+=anchors
    body=plain(re.sub('<a [^>]+>.*?</a>','',h))
    actual.extend(s.strip() for s in body.splitlines() if s.strip())
    if int(anchors[0].split('=')[-1]) in SUPPLEMENT:require(not body.strip(),sid)
require(wanted==actual,('body mismatch',len(wanted),len(actual),next(((i,x[:48],y[:48]) for i,(x,y) in enumerate(zip(wanted,actual)) if x!=y),None)))
require(len(links)==139 and len(RX.findall(chapter))==24,'scope')
require('Figures K-4(c) and K-4(d)' in chapter,'unlabelled legislative reference')
for key in ['1. PURPOSE','2. SCOPE','3.1.1 Occupancy','7.SERVICE WATER HEATING','Informative Table L5-4','Table L5-1','NYS NORMATIVE APPENDIX I']:
    require(key in chapter,key)
print('Ordered lines',len(actual),'DOB links',len(links),flush=True)
# Validate the public search pack and all downloaded parts.
sys.path.insert(0,str(ROOT/'Tools'))
from permitext_search_text_pack import check_pack
check_pack(O)
offsets=read(P/'searchTextIndex.json')['sections']
text=(P/'searchText.utf8').read_bytes()
for sid,record in records.items():
    offset,length=offsets[str(sid)]
    require(text[offset:offset+length].decode()==record['officialText'],sid)
manifest=read(web/'manifest.json')
require(set(p.name for p in web.iterdir())=={'manifest.json'}|{Path(p['path']).name for p in manifest['parts']},'orphan download files')
found=set();readers=0
for part in manifest['parts']:
    data=(web/Path(part['path']).name).read_bytes()
    require(sha(data)==part['sha256'] and len(data)==part['bytes'],part['path'])
    if part['kind']=='documents':
        for row in json.loads(data):
            if str(row.get('chapterID'))!=str(CH):continue
            i=int(row['id'])
            require(i not in found and row['plainText']==records[i]['officialText'],i)
            found.add(i)
    elif part['kind']=='reader-index' and str(part['chapterID'])==str(CH):
        readers+=1
        reader=json.loads(gzip.decompress(data))
        require([v['id'] for v in reader['sections']]==ids,'reader order')
        for v in reader['sections']:
            require(compact(''.join(b['text'] for b in v['blocks']))==compact(records[v['id']]['officialText']),v['id'])
require(found==set(ids) and readers==1,'offline coverage')
print('Checked offline parts',len(manifest['parts']),flush=True)
# Re-open both final formats. The PDF text layer can break URLs across lines.
total=0
for sid,record in records.items():
    with fitz.open(A/f'{sid}.pdf') as report:
        pdf=''.join(p.get_text() for p in report)
        total+=len(report)
    with zipfile.ZipFile(A/f'{sid}.docx') as word:
        docx=''.join(XML.fromstring(word.read('word/document.xml')).itertext())
    expected=(A/f'{sid}.txt').read_text()
    for url in re.findall('href="([^"]+)"',record['blocks'][0]['html']):
        for kind,output in [('pdf',pdf),('word',docx),('manifest',expected)]:
            require(url in compact(output),(sid,kind,url))
    for output in [pdf,docx,expected]:
        for banned in ['ANNEX 1 REFERENCE STANDARD REPRODUCTION','INFORMATIVE APPENDIX M ADDENDA DESCRIPTION','INFORMATIVE APPENDIX H ADDITIONAL GUIDANCE','Table Annex1-1: Table B-1','The intention of the scope is']:
            require(compact(banned) not in compact(output),(sid,banned))
print('Exports',len(ids),'DOCX and',len(ids),'PDFs, pages',total,flush=True)
if '--web-only' in sys.argv:sys.exit()
def native(folder):
    return {r['relativePath']:r for r in read(folder/LIB/'native-reader-index.json')['entries']}
original=native(ROOT)
staged=native(W)
path='2025-specialty-codes/chapters/32000013.html'
require(len(staged)==574 and staged.keys()==original.keys(),'native set')
for key,row in staged.items():
    require(sha((W/LIB/key).read_bytes())==row['sourceSHA256'],key)
    require(sha((W/LIB/row['documentPath']).read_bytes())==row['compressedSHA256'],key)
    if key!=path:require(row==original[key],key)
entry=staged[path]
require(entry['passesStructuralValidation'] and entry['eligibility']['state']=='native',entry)
packed=(W/LIB/entry['documentPath']).read_bytes()
decoded=ctypes.create_string_buffer(entry['uncompressedByteCount'])
size=ctypes.CDLL('/usr/lib/libcompression.dylib').compression_decode_buffer(decoded,len(decoded),packed,len(packed),None,0x801)
require(size==len(decoded) and sha(decoded.raw)==entry['documentSHA256'],'native payload')
native_doc=json.loads(decoded.raw)
require([x['target'] for x in native_doc['links']]==links,'native links')
for sid,record in records.items():
    text=''.join(b['plainText'] for b in native_doc['blocks'] if b['sectionID']==f'section-{sid}' and b['kind']=='paragraph')
    require(compact(text)==compact(record['officialText']),sid)
allowed={str(LIB/'native-reader-index.json'),str(LIB/entry['documentPath']),str(ED/'chapters/32000013.html'),
         str(ED/'source-manifest.json'),str(ED/'bundle.json'),str(ED/'prepared/chapters/32000013.json')}
allowed.update(str(ED/f'prepared/sections/{sid}.json') for sid in ids)
allowed.update(str(ED/'prepared'/name) for name in ['manifest.json','section-map.json','sectionCatalog.json','chapterCatalog.json',
                                                    'searchIndex.json','searchTextManifest.json','searchTextIndex.json','searchText.utf8'])
current={str(p.relative_to(W)):sha(p.read_bytes()) for p in (W/LIB).rglob('*') if p.is_file() and p.name!='.DS_Store'}
prior={k:v for k,v in base.items() if k.startswith(str(LIB)+'/')}
delta={key for key in current.keys()|prior.keys() if current.get(key)!=prior.get(key)}
require(delta<=allowed and prior.keys()<=current.keys(),('unexpected',list(delta-allowed)[:4]))
for name,field in [('sectionCatalog','sections'),('chapterCatalog','chapters'),('manifest','chapters')]:
    def other(folder):
        return [v for v in read(folder/ED/f'prepared/{name}.json')[field] if (v[0] if isinstance(v,list) else v['chapterID'])!=CH]
    require(other(W)==other(ROOT),name)
for name in ['bundle','source-manifest']:
    a=read(ROOT/ED/(name+'.json'));b=read(O/(name+'.json'))
    if name=='bundle':a['nextSectionID']=max(ids)+1
    else:next(v for v in a['files'] if v['fileName']=='2025nyc_ashrae.pdf')['sectionCount']=len(ids)
    require(a==b,name)
print('Native document, search and link verification passed. Changes confined to',len(delta),'library files.')
def other_documents(folder):
    d=folder/'permitext-sync-server/public/downloaded-library'
    result={}
    for p in read(d/'manifest.json')['parts']:
        if p['kind']!='documents': continue
        for v in read(d/Path(p['path']).name):
            if str(v['id']).startswith('vocabulary:') or str(v.get('chapterID'))==str(CH):continue
            result[(v.get('codeVersion'),v.get('codePrefix'),str(v.get('webSectionID') or v['id']))]=sha(json.dumps(v,sort_keys=True).encode())
    return result
others=other_documents(ROOT)
require(len(others)==32626 and others==other_documents(W),'non-ASHRAE offline content')
print(len(others),'other offline records identical')
