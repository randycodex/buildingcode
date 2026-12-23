"""Build an internal evidence snapshot. Never edit product data or prior decisions."""
import base64, csv, hashlib, io, json, re, sys
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
REVIEW = HERE.parent
ROOT = HERE.parents[3]
LIB = ROOT/'NYC CC APP/permitext/Resources/CodeContent/authored/new-york-city'
SERVER = ROOT/'permitext-sync-server'
WEB = SERVER/'public/downloaded-library'
TARGET = HERE/'register.tsv'
sys.path.insert(0, str(ROOT/'Tools'))
from launch_library import comparison
def sha(data):
    return hashlib.sha256(data).hexdigest()

def read(path):
    return json.loads(path.read_bytes())

def prior(file):
    with (REVIEW/file).open() as f:
        return list(csv.DictReader(f, delimiter='\t'))

def check(ok, why):
    if not ok:
        raise ValueError(why)

def edition(year):
    return next(LIB.glob(year+'-*'))

H, C, S = map(edition, ('2014','2022','2025'))
Z = LIB/'2026-zoning-resolution'
A = LIB/'2026-enacted-administrative-code'
B = LIB/'2026-existing-building-code'
h,z,a,s,b = [read(p/'source-manifest.json') for p in (H,Z,A,S,B)]
sources = {H:h['sourcePageURL'], C:'https://www.nyc.gov/site/buildings/codes/2022-construction-codes.page',
           A:a['overviewURL'], S:s['energySourceURL'], Z:z['sourceHomepageURL'], B:b['sourceURL']}
groups = {H:'DOB14', C:'AL-DOB', A:'AL-XML', S:'ENERGY', Z:'DCP', B:'EBC'}
records = []
channels = 'free_web paid_tools ios offline pdf_docx sharing marketing research'.split()
def assessment(kind, decision, route, category):
    if decision=='BOUNDARY':
        return 'Permission unless independent basis', 'Identify exact owner and obtain grant before adding protected expression.'
    if decision=='GAP':
        return 'No copy established', 'Verify reference and original source before any new reproduction.'
    if decision=='TRACE':
        return 'Check acquisition terms', 'Review original terms and identify retained third-party elements.'
    if kind=='mention':
        return 'No request for name alone', 'Reassess only if copying software or branding.'
    if kind=='stylesheet':
        return 'Internal provenance check', 'Check authorship of CSS. Do not infer publisher ownership from filename.'
    if category=='Retained note':
        return 'Authorship unresolved', 'Separate legislative wording from editorial additions and ask publisher about retained note.'
    if decision=='VERIFY':
        if route in ('ASHRAE','ICC','ELECTRIC'):
            return 'Confirm adoption boundary', 'Compare against enacted NYC provisions. Isolate private additions and review source terms.'
        return 'No request for verified law alone', 'Confirm enacted scope and acquisition terms. Check embedded or publisher-added material separately.'
    if category in ('Formula','Legislative symbol'):
        return 'In-context review first', 'Assess functional content and exact enactment separately from graphic treatment.'
    if category in ('Standards','Technical table'):
        return 'Trace private standards', 'Ask DOB for underlying sources and grants. Trace ASME or ASTM as applicable. Verify modifications.'
    if route=='DCP' or category in ('Cartography','Sheet sequence'):
        return 'Trace exhibit and layers', 'Verify adoption, base map credits, layer owners and rights to redistribute the rendered sheet.'
    if category=='Signs and symbols':
        return 'Check artwork and marks', 'Identify logo and illustration owners. Separate in-code use from promotion.'
    if route=='FDNY':
        return 'Agency confirmation', 'Confirm attachment and artwork authorship with FDNY before independent reproduction.'
    if category in ('unverified-table','DOB repair crop'):
        return 'In-context review first', 'Match adopted content. Review PDF rendering and any embedded third-party art separately.'
    return 'Confirm artwork rights', 'Identify artist and license chain. Seek permission for protected uses without another basis.'

def add(kind, key, pkg, label, decision, route=None, fingerprint='', src='', evidence='',
        details='', exception='', uses='', origin='', source_hash='', law='', category=''):
    state = dict(HOLD='Hold', VERIFY='Review', BOUNDARY='Do not add', GAP='No asset identified',
                 TRACE='Input only')[decision]
    route=route or groups[pkg]
    auth, action=assessment(kind,decision,route,category)
    row = dict(authorization=auth, next_action=action, priority={'HOLD':1,'VERIFY':2,'TRACE':1,'GAP':2,'BOUNDARY':1}[decision],
               decision=decision, route=route, kind=kind, package=pkg.name,
               item=key, category=category, label=label, exception=exception,
               **{k:state for k in channels}, sha256=fingerprint, source=src or sources[pkg],
               source_sha256=source_hash, acquisition_lead=origin, legislative_lead=law,
               html_occurrences=uses, details=details, evidence=evidence,
               permission_document='', reviewer='', decision_date='', conditions='')
    records.append(row)

# Source consultations are separate from objects carried by the current build.
for r in h['secondaryHTMLReferences']:
    add('source',r['sourceURL'],H,r['role'],'TRACE','ICC',src=r['sourceURL'],
        source_hash=r['sourceSHA256'],evidence='source-manifest.json / secondaryHTMLReferences',
        details=f"Import history only. {r['verifiedSectionHTMLCount']} HTML sections and {r['verifiedStructuredTableCount']} tables verified at import. Check terms and retained structure.")
add('source','Admin/XML.zip',A,'Bulk download terms and publisher additions','TRACE',
    src=a['archiveURL'],source_hash=a['archiveSHA256'],evidence='source-manifest.json')
for r in s['files']:
    route = {'electrical.pdf':'ELECTRIC','2025nyc_ashrae.pdf':'ASHRAE'}.get(r['fileName'],'ENERGY')
    add('source',r['fileName'],S,'Check adopted scope versus privately authored additions','TRACE',
        route,src=r['sourceURL'],source_hash=r['sha256'],evidence='source-manifest.json / files')

for key,pkg,route in [('NFPA 70 private text and figures',S,'ELECTRIC'),
                      ('ASHRAE private standard beyond NYC enactment',S,'ASHRAE'),
                      ('ICC unadopted model text, commentary and proprietary page design',H,'ICC'),
                      ('Publisher commentary and proprietary compilation beyond enacted content',A,'AL-XML'),
                      ('Third-party map layers and standalone artwork beyond adopted exhibits',Z,'DCP')]:
    add('boundary',key,pkg,key,'BOUNDARY',route,details='Scope limit only. Require license or documented independent basis before reuse.')
for key,pkg,route in [('Figure R301.1',S,'ENERGY'),('Figure C301.1',S,'ENERGY'),
                      ('Figure C405.2.4.2(1)',S,'ENERGY'),('Figure A1-1',B,'EBC'),('Equation 3-1',B,'EBC')]:
    add('reference',key,pkg,key,'GAP',route,details='No separate visual identified. Check official page and rights before importing. Text may exist.')

exceptions = prior('internal-exceptions.tsv')
ex = {x['subject']:x for x in exceptions if x['subject']!='web plain text'}
seen_ex = set()
phase = {r['asset']:r for r in prior('visual-phase-two/final-assessment.tsv')}
pdf = {r['fileName']:r for r in h['chapterPDFs']}
historic = {r['asset']:r for r in read(H/'discrepancy-manifest.json')['records'] if 'asset' in r}
new = {}
for section in (41001925,41001939,41001957,41002007,41002013):
    for block in read(H/'prepared/sections'/f'{section}.json')['blocks']:
        if 'officialPDFProvenance' in block and block['imageID'] not in historic:
            new[block['imageID']] = block['officialPDFProvenance']
zones = {r['fileName']:r for r in z['assets']+z['retainedHistoricalAssets']}
retained = {r['fileName'] for r in z['retainedHistoricalAssets']}
inventory = read(ROOT/'NYC CC APP/docs/native-reader/corpus-inventory.json')['chapters']
locations = defaultdict(list)
labels = defaultdict(set)
html = {p.relative_to(LIB).as_posix():p for p in LIB.rglob('*.html')}
seen = set()
for c in inventory:
    path = c['relativePath']
    pkg = LIB/path.split('/')[0]
    seen.add(path)
    check(sha(html[path].read_bytes())==c['sourceSHA256'],path)
    route = groups[pkg]
    if path in ('2014-construction-codes/chapters/bc-7.html','2014-construction-codes/chapters/bc-10.html'):
        route='ICC'
    if pkg==S:
        n=int(Path(path).stem)
        route='ASHRAE' if n==32000013 else 'ELECTRIC' if n>32000013 else 'ENERGY'
    src = s['electricalSourceURL'] if route=='ELECTRIC' else sources[pkg]
    add('chapter',path,pkg,'Reader HTML','VERIFY',route,c['sourceSHA256'],src,'native-reader/corpus-inventory.json')
    for i,t in enumerate(c['tables'],1):
        add('table',f'{path}#table-{i}',pkg,f"{t['rowCount']} rows, {t['cellCount']} cells",
            'VERIFY',route,t['structureSHA256'],src,'native-reader/corpus-inventory.json',
            details=f"Structure hash only. Source order {t['sourceOrder']}. Image rights tracked separately.")
    for i,m in enumerate(c['images'],1):
        ref=f'{path}#img-{i}'
        name=m.get('source','')
        label=m.get('caption') or m.get('accessibilityText','')
        if name.startswith('data:'):
            raw=base64.b64decode(''.join(name.split(',',1)[1].split()),validate=True)
            check(pkg==Z and m['assetExists'],ref)
            add('inline',ref,pkg,label,'HOLD','DCP',sha(raw),uses=1,category='Embedded zoning graphic',
                evidence='native-reader/corpus-inventory.json',details='Travels inside HTML. Verify exhibit and underlying layers.')
        elif not m['assetExists']:
            add('unresolved',ref,pkg,label or name,'GAP',origin=name,details='No resolved target. Do not infer identity from sequence.')
        else:
            key=m['resolvedAssetPath']
            locations[key].append(ref)
            if label:
                labels[key].add(label)
for key in sorted(html.keys()-seen):
    check('/references/' in key,key)
    url='https://www.nysenate.gov/legislation/laws/PBS/2' if 'nys-' in key else read(html[key].with_suffix('.provenance.json'))['sourceURL']
    add('reference HTML',key,B,'Companion statutory extract','VERIFY','STATUTE',sha(html[key].read_bytes()),url)

manifest=read(WEB/'manifest.json')
web=read(SERVER/'generated/code-asset-manifest.json')
check(web['assetRevision']==manifest['assetRevision'],'web revision')
images=set()
for p in sorted(LIB.glob('*/assets/*')):
    if not p.is_file() or p.name=='.DS_Store':
        continue
    pkg=p.parents[1]
    key=p.relative_to(LIB).as_posix()
    digest=sha(p.read_bytes())
    if p.suffix.lower()=='.css':
        add('stylesheet',key,pkg,'Stylesheet. Verify authorship before bundling.','VERIFY','STYLE',digest)
        continue
    images.add(key)
    check(web['assets'][p.name]['sha256']==digest and web['assets'][p.name]['rootId']==pkg.name,key)
    x=ex.get(key)
    if x:
        check(x['sha256']==digest,key)
        seen_ex.add(x['id'])
    fields=dict(uses=len(locations[key]),fingerprint=digest,exception=x['id'] if x else '')
    note=' | '.join(locations[key]) or 'No resolved chapter use. Still in web manifest.'
    if x:
        note=x['reason']+' | '+note
    if pkg==C:
        r=phase[key]
        check(r['sha256']==digest and all(r[k]=='Hold' for k in 'web ios offline exports sharing marketing research'.split()),key)
        fields.update(src=r['official'],source_hash=r['source_sha256'],origin=r['source_record'],
                      category=r['category'],law=r['law_context'],evidence='visual-phase-two/final-assessment.tsv')
        note=r['scope']+' | '+r['local_origin']+' | '+r['rights_assessment']+' | '+note
    elif pkg==H:
        if p.name in new:
            r=new[p.name]
            fields.update(category='DOB repair crop',evidence='phase-three-2014/critical-delta.json')
        else:
            rec=historic[p.name]
            r=dict(pdf[rec['sourcePDF']],pdfPage=rec['pdfPage'])
            check(r['sourceSHA256']==rec['sourceSHA256'],key)
            fields.update(category=rec['kind'],evidence='discrepancy-manifest.json')
        fields.update(src=r['sourceURL']+'#page='+str(r['pdfPage']),source_hash=r['sourceSHA256'])
    elif pkg==Z:
        r=zones[p.name]
        check(digest==r['contentHash'],key)
        fields.update(src=r['sourceURL'],category='Historical zoning' if p.name in retained else 'Zoning graphic',
                      evidence='source-manifest.json')
    else:
        check(pkg==A and p.name.startswith('fire-code-'),key)
        fields.update(route='FDNY',category='Fire figure',src='https://www.nyc.gov/assets/fdny/downloads/pdf/about/chapter-5-2022.pdf',
                      evidence='README.md / Evidence for counsel',law='LL 47/2022. Check legislative attachment and creator.')
    add('image',key,pkg,' | '.join(sorted(labels[key])) or p.name,'HOLD',details=note,**fields)
check(set(locations)<=images and len(images)==len(web['assets'])==1381,'standalone coverage')
check(set(phase)=={p for p in images if p.startswith(C.name+'/')} and len(phase)==389,'phase two')
check(len(historic)==285 and len(new)==24 and len(zones)==680,'source coverage')

# Bind text to the active web manifest, preserving every record ID in its chapter group.
editorial = {r['Record']:r for r in prior('editorial-reconciled-register.tsv')}
by_chapter=defaultdict(list)
ids=set()
ed_seen=set()
for part in manifest['parts']:
    if part['kind']!='documents':
        continue
    raw=(WEB/Path(part['path']).name).read_bytes()
    check(sha(raw)==part['sha256'],part['path'])
    for d in json.loads(raw):
        uid=str(d['id'])
        check(uid not in ids,uid)
        ids.add(uid)
        pkg=LIB/Path(d['codeVersion'].split('#')[0]).parent.name
        prefix=d['codePrefix']
        chapter=d.get('chapterID','vocabulary')
        by_chapter[pkg,prefix,str(chapter)].append((uid,d))
        body=d.get('plainText') or ''
        if uid in editorial:
            r=editorial[uid]
            prior_sha=r['Current web SHA256']
            current_sha=sha(body.encode())
            if prior_sha!=current_sha:
                check(comparison()['webText'].get(uid)==[prior_sha,current_sha],uid)
                notice=comparison()['sections'][uid][0]
                check(body.startswith(notice+'\n\n') and sha(body[len(notice)+2:].encode())==prior_sha,uid)
            ed_seen.add(uid)
            hold=r['Outcome']=='Hold'
            if hold:
                seen_ex.add(uid)
            add('editorial',uid,pkg,prefix+' '+r['Section'],'HOLD' if hold else 'VERIFY',
                fingerprint=current_sha,evidence='editorial-reconciled-register.tsv / '+r['Evidence']+
                (' / launch-library/comparison.json' if prior_sha!=current_sha else ''),
                details=r['Outcome'],exception=uid if hold else '',category='Retained note' if hold else 'Reviewed text')
        if re.search(r'editor.s note',body,re.I):
            check(uid in seen_ex,uid)
        if re.search(r'©|all rights reserved|copyright|(?:reprinted|reproduced) (?:with|by) permission',body,re.I):
            check(uid in ('31004258','33000000') and 'COMcheck©' in body,uid)
            add('mention',uid,pkg,'COMcheck name only','VERIFY',fingerprint=sha(body.encode()),details='Name in enacted text. No software copy identified here.')
for (pkg,prefix,chapter),items in sorted(by_chapter.items()):
    route=groups[pkg]
    if prefix=='EC':
        route='ELECTRIC'
    if chapter=='32000013':
        route='ASHRAE'
    if pkg==H and prefix=='BC' and any(str(d.get('chapterNumber')) in ('7','10') for _,d in items):
        route='ICC'
    data=json.dumps(sorted(items),sort_keys=True,separators=(',',':')).encode()
    add('web group',prefix+'/'+chapter,pkg,f'{len(items)} records','VERIFY',route,sha(data),
        src=s['electricalSourceURL'] if prefix=='EC' else sources[pkg],
        details='Record IDs '+', '.join(uid for uid,_ in sorted(items)),evidence='downloaded-library/manifest.json')
check(len(ids)==32667 and ed_seen==editorial.keys() and len(ed_seen)==1130,'document coverage')
check(seen_ex=={x['id'] for x in exceptions} and len(seen_ex)==21,'exception coverage')
check(len({(r['kind'],r['package'],r['item']) for r in records})==len(records),'duplicate key')
counts=Counter(r['kind'] for r in records)
for kind,n in [('inline',22),('unresolved',4),('stylesheet',2),('chapter',574),('table',1452),('reference HTML',2)]:
    check(counts[kind]==n,kind)
check(sum(map(len,locations.values()))+counts['inline']+counts['unresolved']==1433,'occurrences')
buf=io.StringIO()
writer=csv.DictWriter(buf,fieldnames=list(records[0]),delimiter='\t',lineterminator='\n')
writer.writeheader()
for row in sorted(records,key=lambda r:(r['priority'],r['decision'],r['route'],r['kind'],r['package'],r['item'])):
    clean={k:re.sub(r'[\t\r\n]+',' ',str(v)).strip() for k,v in row.items()}
    writer.writerow({k:("'"+v if v.startswith(('=','+','-','@')) else v) for k,v in clean.items()})
result=buf.getvalue().encode()
if sys.argv[1:]:
    raise SystemExit('Read-only verification requires no arguments.')
check(TARGET.read_bytes()==result,'Snapshot differs. Review source or decision changes. Never overwrite approvals.')
print(len(records),counts,Counter(r['decision']for r in records),sha(result))

