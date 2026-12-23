"""Read-only review of the 50 protected sections. No production edit path."""
import csv
import io
import re
import sys
from collections import Counter
from pathlib import Path

from editorial_baseline import BASELINE, PACK, REVIEW, ROOT, WEB, digest, require
from editorial_phase_one import EDITION, load
from editorial_phase_two import EMPTY, locate, norm, visible
from editorial_chapter_review import DRAWER
from editorial_cleanup import LABEL, LAW, LINK, MARKER, PREFIX, SPAN, SPECIAL, linked, sequence
from editorial_second_review import parity

REPORT = REVIEW/'technical-review.tsv'
IMAGES = REVIEW/'technical-images.tsv'
IMG = re.compile(r'<img\b[^>]*?src="([^"]+)"', re.I)
TABLE = re.compile(r'<(/?)(table|thead|tbody|tfoot|tr|td|th|caption|figure|figcaption|sup|sub)\b[^>]*>',re.I)


def probe(region):
    """Test a full-element omission in memory. Keep all technical bytes in place."""
    require(region.count(SPAN)==1 and len(MARKER.findall(region))==1,'ambiguous label')
    left,_,tail=region.partition(SPAN)
    note,close,right=tail.partition('</div>')
    drawer=DRAWER.search(left)
    require(drawer and close and not visible(right) and not SPECIAL.search(right),'boundary')
    stack=[]
    for m in TABLE.finditer(left):
        tag=m[2].lower()
        if m[1]:
            require(stack and stack.pop()==tag,'unbalanced markup')
        else:
            stack.append(tag)
    require(not stack,'inside protected element')
    canonical=note.removeprefix(EMPTY).rstrip().replace('<link ','<Link ').replace('</link>','</Link>')
    canonical=canonical.replace(LABEL+' </span>',LABEL+'</span> ')
    laws=LAW.findall(canonical)
    targets=re.findall(re.escape(LINK)+r'([0-9]+)',canonical)
    require(laws and len(laws)==len(targets),'citation count')
    links=sequence([linked(l,t) for l,t in zip(laws,targets)],'')
    require(canonical==PREFIX.replace(LABEL,LABEL+'</span>')+links+'.','citation structure')
    element=SPAN+note+close
    require(not SPECIAL.search(element) and not TABLE.search(element),'technical content in note')
    trial=left+right
    require(trial[:len(left)]+element+trial[len(left):]==region,'round trip')
    require(TABLE.findall(region)==TABLE.findall(trial) and IMG.findall(region)==IMG.findall(trial),'markup changed')
    return (drawer[1],laws,targets),element,left


def inventory_images(key,primary,mirror,manifest,writer):
    paths=IMG.findall(primary)
    aliases=IMG.findall(mirror) if mirror else []
    if mirror:
        require(len(aliases)==len(paths),'image count mismatch')
    missing=False
    for i,name in enumerate(paths):
        file=EDITION/'assets'/Path(name).name
        sha=digest(file.read_bytes())
        alias=aliases[i] if aliases else ''
        mapped=manifest.get(Path(alias).stem,'') if alias else ''
        state='no mirror'
        if alias:
            local=EDITION/mapped
            legacy=ROOT/'NYC CC APP/NYCCCApp/Resources/CodeContent/authored/new-york-city'/EDITION.name/mapped
            if mapped and local.is_file():
                state='manifest target present'
            else:
                missing=True
                state='legacy target only' if legacy.is_file() else 'unresolved'
        writer.writerow([key,name,sha,alias,mapped,state])
    return missing


def build():
    # Replay the pre-edit review. Only the frozen digest can authorize
    # reconstruction of a missing historical text from the native snapshot.
    import json
    from functools import lru_cache
    from editorial_phase_one import originals, reconstruct
    from editorial_legislative_cleanup import revise
    from editorial_chapter_review import parse_chapter
    proc,get=originals()
    try:
        files,texts,web=reconstruct(get)
        files.update(revise(get,files,texts,web))
        def prior(path):
            return files[path] if path in files else get(path)
        @lru_cache(None)
        def prior_chapter(path):
            return parse_chapter(prior(path).decode())
        return snapshot(texts,prior_chapter,lambda path:json.loads(prior(path)))
    finally:
        proc.stdin.close()
        proc.wait()
        proc.stdout.close()


def snapshot(texts,prior_chapter,prior_json):
    with (REVIEW/'editorial-open.tsv').open() as f:
        rows=[r for r in csv.DictReader(f,delimiter='\t') if r['Disposition']=='Technical hold']
    ids={r['Record'] for r in rows}
    require(len(ids)==len(rows)==50,'scope changed')
    baseline=load(BASELINE)['web']
    from editorial_official import historical
    official=load(REVIEW/'official-fixes.json')
    from editorial_punctuation import historical_web
    final=load(REVIEW/'final-technical.json')
    docs={}
    for part in load(WEB/'manifest.json')['parts']:
        if part['kind']!='documents':
            continue
        for doc in load(WEB/Path(part['path']).name):
            key=str(doc['id'])
            if key in ids and '2022-construction-codes/' in doc.get('codeVersion',''):
                if key in official:
                    old=official[key]
                    doc.update(title=old['title'],sectionNumber=old['section'],plainText=historical(key,texts[key],old))
                if key in final:
                    doc['plainText']=historical_web(key,texts[key],final[key])
                if digest(doc['plainText'].encode())!=baseline[key]:
                    for candidate in (texts[key],norm(texts[key])):
                        if digest(candidate.encode())==baseline[key]:
                            doc['plainText']=candidate
                            break
                require(key not in docs and digest(doc['plainText'].encode())==baseline[key],key)
                docs[key]=doc
    require(set(docs)==ids,'web coverage')
    manifest=prior_json(PACK/'images.json')['items']
    report,images=io.StringIO(),io.StringIO()
    w,iw=[csv.writer(s,delimiter='\t',lineterminator='\n') for s in (report,images)]
    iw.writerow(['Record','Primary reference','SHA256','Mirror reference','Manifest target','Status'])
    w.writerow(['Code','Section','Record','Review outcome','Table tags','Cells','Image tags','Search vs web',
                'Chapter','Primary section SHA256','References for verification','Findings'])
    counts=Counter()
    for row in rows:
        key=row['Record']
        doc=docs[key]
        path=EDITION/row['Source chapter']
        title,region,following=locate(path,doc,prior_chapter)
        issues=[]
        if title!=norm(doc['title']):
            issues.append('heading differs')
        web=doc['plainText']
        native=texts[key]
        comparison=parity(native,web)
        if comparison not in ('exact','whitespace'):
            issues.append(comparison)
        mirror=''
        if row['Code']=='BC':
            mirror=locate(EDITION/'chapters'/path.name,doc,prior_chapter)[1]
        if inventory_images(key,region,mirror,manifest,iw):
            issues.append('missing mirror target in active package')
        if IMG.search(region):
            issues.append('check figure rendering')
        laws=LAW.findall(web.partition(PREFIX)[2])
        try:
            proof,element,left=probe(region)
            require(laws==proof[1],'citation mismatch')
            if mirror:
                require(probe(mirror)[0]==proof,'different mirror note')
            prepared=PACK/'sections'/(key+'.json')
            if prepared.exists():
                blocks=prior_json(prepared)['blocks']
                require(len(blocks)==1 and blocks[0].get('html'),'no prepared HTML')
                frag=blocks[0]['html']
                require(probe(frag)[0]==proof and blocks[0]['plainText']==web,'prepared block differs')
            expected=PREFIX+sequence(['L.L. '+l for l in laws],' ')+' .'
            for value in (web,native):
                body,hit,after=value.partition(expected)
                require(hit and norm(body)==visible(left),'body mismatch')
                require(not after.strip() or norm(after)==following,'unexpected trailing text')
            draft=prior_json(PACK/'chapters'/(str(doc['chapterID'])+'.json'))['rawDraftText']
            require(draft.count(title)==1,'draft heading')
            start=draft.index(title)
            end=draft.find(PREFIX,start)
            require(end>=0 and '\n#' not in draft[start:end],'nested draft heading')
            require(draft[end:].split('\n')[0].strip()==expected.replace(' ,',',').replace(' .','.'),'draft citation')
        except ValueError as exc:
            issues.append(str(exc))
        status='Hold' if issues else 'Isolated pending legislation'
        counts[status]+=1
        w.writerow([row['Code'],row['Section'],key,status,len(re.findall(r'<table\b',region,re.I)),
                    len(re.findall(r'<t[dh]\b',region,re.I)),len(IMG.findall(region)),comparison,
                    row['Source chapter'],digest(region.encode()),', '.join(laws),', '.join(issues)])
    print(counts)
    return {REPORT:report.getvalue(),IMAGES:images.getvalue()}


if __name__=='__main__':
    outputs=build()
    if sys.argv[1:]==['--record']:
        require(all(not p.exists() for p in outputs),'Existing report')
        for path,value in outputs.items():
            with path.open('x') as f:
                f.write(value)
    else:
        require(sys.argv[1:]==[],'Unknown option')
        for path,value in outputs.items():
            require(path.read_bytes()==value.encode(),str(path))
