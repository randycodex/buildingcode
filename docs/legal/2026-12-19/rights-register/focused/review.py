"""Internal review only. Default verifies snapshots. Channel checks exit 2 on hold."""
import argparse, csv, hashlib, io, json, subprocess, sys
from pathlib import Path
from collections import defaultdict, Counter

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[4]
LIB = ROOT / 'NYC CC APP/permitext/Resources/CodeContent/authored/new-york-city'
def rows(path):
    with path.open(encoding='utf8') as f:
        return list(csv.DictReader(f, delimiter='\t'))

def read(path):
    return json.loads(path.read_bytes())

def require(ok, message):
    if not ok:
        raise ValueError(message)

def compare(name, records):
    buf = io.StringIO()
    out = csv.DictWriter(buf, fieldnames=list(records[0]), delimiter='\t', lineterminator='\n')
    out.writeheader()
    out.writerows(records)
    path = HERE / name
    if args.initialize:
        with path.open('xb') as f:
            f.write(buf.getvalue().encode())
    else:
        require(path.read_bytes() == buf.getvalue().encode(), name + ' differs, review before release')

parser = argparse.ArgumentParser()
parser.add_argument('--initialize', action='store_true', help='Create missing evidence once, never overwrite')
parser.add_argument('--channel', choices=['native','offline','pdf','docx'])
parser.add_argument('--inventory', type=Path, help='Complete list of code image SHA-256 values, one per line')
args = parser.parse_args()
require(not args.inventory or args.channel, 'Specify a channel')
subprocess.run([sys.executable, '-B', str(HERE.parent/'verify.py')], check=True, stdout=subprocess.DEVNULL)
register = rows(HERE.parent/'register.tsv')
notes = {i['item']:i['label'] for i in register if i['decision']=='HOLD' and i['kind']=='editorial'}
require(notes == {'8887':'AC 28-103.32.1','6719':'BC 3314.20'}, 'Notes changed')
tables = []
for t in read(LIB/'2014-construction-codes/bundle.json')['tables']:
    if not t.get('htmlStructureReference'):
        continue
    p, h = t['officialPDFProvenance'], t['htmlStructureReference']
    require(t['verificationStatus']=='cell-by-cell-verified-against-official-pdf', t['id'])
    tables.append(dict(table=t['id'], cells=len(t['cells']), corrections=len(t.get('semanticCorrections',[])),
                       pages=','.join(map(str,p['pdfPages'])), official=p['sourceURL'], pdf_sha256=p['sourceSHA256'],
                       grid=h['url'], grid_sha256=h['sourceSHA256'],
                       table_sha256=hashlib.sha256(json.dumps(t,sort_keys=True).encode()).hexdigest()))
require(len(tables)==54 and sum(t['cells'] for t in tables)==3395, 'Check semantic import')
compare('tables.tsv',tables)
uses = defaultdict(list)
for c in read(ROOT/'NYC CC APP/docs/native-reader/corpus-inventory.json')['chapters']:
    for n, image in enumerate(c['images'],1):
        if image.get('resolvedAssetPath'):
            uses[image['resolvedAssetPath']].append(c['relativePath']+'#img-'+str(n))
visual = {i['asset']:i for i in rows(HERE.parent.parent/'visual-phase-two/final-assessment.tsv')}
graphics = []
for i in register:
    if i['kind'] not in ('inline','image'):
        continue
    key = i['item']
    refs = [key] if i['kind']=='inline' else uses[key]
    require(len(refs)==int(i['html_occurrences']), key)
    v = visual.get(key,{})
    lead = v.get('law_object_screen','')
    if not refs:
        role = 'Retained without HTML link'
    elif all('/APP-F-' in ref for ref in refs):
        role = 'Appendix F boundary context'
    elif i['category']=='Illustrations':
        role = 'Illustration candidate'
    elif i['category'] in ('Cartography','Sheet sequence'):
        role = 'Construction map or sheet'
    elif i['route']=='DCP':
        role = 'Other zoning exhibit'
    else:
        role = 'Code figure, symbol or table'
    require(i['decision']=='HOLD', 'Reassess channel decision for '+key)
    graphics.append(dict(item=key, sha256=i['sha256'], role=role, category=i['category'],
                         uses=' | '.join(refs), source=i['source'], law=i['legislative_lead'],
                         comparison=lead, exception=i['exception'], decision=i['decision']))
require(len(graphics)==1403, 'Check graphic coverage')
compare('graphics.tsv',graphics)
print(len(notes),'notes held,',len(tables),'semantic grids,',len(graphics),'graphic records')
print(Counter(g['role'] for g in graphics))
if args.channel:
    held = {g['sha256'] for g in graphics}
    if args.inventory:
        selected = set(args.inventory.read_text().splitlines())
        require(selected and selected <= held, 'Empty or unknown inventory, review manually')
    else:
        selected = held
    print(args.channel, 'HOLD:',len(selected & held),'distinct held image hashes in scope')
    sys.exit(2)
