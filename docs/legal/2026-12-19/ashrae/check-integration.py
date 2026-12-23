"""Verify the installed reader tree against the reviewed delta and its original base."""
import hashlib, json, sys, zipfile, re, xml.etree.ElementTree as XML
from pathlib import Path
import fitz
D=Path(__file__).resolve().parent
root=D.parents[3]
A=Path(sys.argv[1])
app=Path(sys.argv[2])
archive=Path(sys.argv[3])
def sha(data):return hashlib.sha256(data).hexdigest()
def compact(s):return re.sub(r'\s','',s)
def require(ok,msg):
    if not ok:raise ValueError(msg)
require(sha(archive.read_bytes())=='234b5dea93b6fedd19aa2224185e5b1c11276d4c0df50a07c71068fe82fef8b8','archive')
require(sha((D/'baseline.json').read_bytes())=='ae8acd74cef01e1d914a31f631f4fdff27958a229ef2dfa32068e51893b91e9d','base')
base=json.loads((D/'baseline.json').read_bytes())
with zipfile.ZipFile(archive) as z:
    new={k:h for k,h in json.loads(z.read('review/SHA256.json')).items() if not k.startswith('review/')}
obsolete={k for k in base if '/downloaded-library/' in k and k not in new}
require(len(obsolete)==47,'offline supersessions')
records={}
native=0
for k,h in (base|new).items():
    if k in obsolete:
        require(not (root/k).exists(),k)
        continue
    require(sha((root/k).read_bytes())==h,k)
    if k in new and '/Resources/CodeContent/' in k:
        require(sha((app/k.split('/Resources/')[1]).read_bytes())==h,k)
        native+=1
        if '/sections/' in k:records[Path(k).stem]=json.loads((root/k).read_bytes())
require(native==46 and len(records)==32,'native coverage')
print('Baseline',len(base),'reviewed',len(new),'retired',len(obsolete),'built',native)
ids=list(records)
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
