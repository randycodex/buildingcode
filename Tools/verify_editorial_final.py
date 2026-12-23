"""Compare each final review section and mirror to the pinned source and check every hold."""
from collections import Counter
import csv
from pathlib import Path
from editorial_technical_review import load, WEB, REVIEW, MARKER, PREFIX, PACK, EDITION, probe, locate, require, digest
from editorial_baseline import register, BASELINE
from editorial_phase_one import originals
from editorial_chapter_review import parse_chapter
import json
from functools import lru_cache
from PIL import Image
from launch_library import check_previous

def rows(path):
    with (REVIEW/path).open() as f:
        return list(csv.DictReader(f,delimiter='\t'))

def docs(manifest):
    result={}
    for p in load(manifest)['parts']:
        if p['kind']!='documents':continue
        data=(WEB/Path(p['path']).name).read_bytes()
        require(digest(data)==p['sha256'],'part')
        for d in json.loads(data):
            if '2022-construction-codes/' in d.get('codeVersion','') and str(d['id']).isdigit():
                require(str(d['id']) not in result,'duplicate')
                result[str(d['id'])]=d
    return result

def audit():
    current=docs(WEB/'manifest.json')
    final=load(REVIEW/'final-technical.json')
    assert len(current)==12896
    pending=rows('editorial-open-after-seven.tsv')
    assert len(pending)==63 and len({r['Record'] for r in pending})==63
    allids={r[1] for r in register('editorial')}
    baseline=load(BASELINE)['web']
    assert allids==set(baseline) and len(allids)==1130
    held={r['Record'] for r in pending}-final.keys()
    assert held=={r["Record"] for r in rows("editorial-open-final.tsv")}
    from editorial_official import markup,TITLES
    fixes=load(REVIEW/'official-fixes.json')
    assert set(fixes)<=held
    held-=fixes.keys()
    from editorial_reconcile import replay, apply_official, reconcile
    resolved={r['Record'] for r in rows('official-holds.tsv')}-{'8887','6719'}
    assert held==resolved|{'8887','6719'}
    held-=resolved
    assert held=={k for k in allids if digest(current[k]['plainText'].encode())==baseline[k]} and len(held)==2
    proc,get=originals()
    @lru_cache(None)
    def read(p):
        return parse_chapter(get(p).decode())
    idx=load(PACK/'searchTextIndex.json')['sections']
    oldidx=json.loads(get(PACK/'searchTextIndex.json'))['sections']
    b=(PACK/'searchText.utf8').read_bytes()
    old=get(PACK/'searchText.utf8')
    stats=Counter()
    try:
        files,texts,web=replay(get)
        files.update(apply_official(get,files,texts,web))
        changes=reconcile(get,files,texts,web)
        for path,data in changes.items():
            check_previous(path,data)
        from appendix_refs import approved, LIB
        repairs=approved()
        for row in pending:
            k=row['Record']
            d=current[k]
            p=EDITION/row['Source chapter']
            paths=[p]+([EDITION/'chapters'/p.name] if row['Code']=='BC' else [])
            for path in paths:
                if k in resolved:
                    assert path in changes and locate(path,d),k
                    stats['fragments']+=1
                    continue
                orig=locate(path,fixes.get(k,d),read)
                now=locate(path,d)
                assert orig and now and (orig[0]==now[0] or k in TITLES and d['title']==TITLES[k]),k
                if k in held:
                    assert orig[1]==now[1],(k,path)
                else:
                    if k in fixes:
                        expected=markup(k,orig[1],fixes[k])[0]
                    else:
                        proof,element,left=probe(orig[1])
                        expected=orig[1].replace(element,'',1)
                    for (chapter,_),r in repairs.items():
                        if LIB/chapter==path:
                            src='src="'+r['broken']+'"'
                            expected=expected.replace(src,'src="../assets/'+Path(r['candidate']).name+'"',1)
                    assert expected==now[1],(k,path)
                stats['fragments']+=1
            if k in held:
                i,n=idx[k]; j,m=oldidx[k]
                assert b[i:i+n]==old[j:j+m],k
                prep=PACK/'sections'/(k+'.json')
                if prep.exists():assert prep.read_bytes()==get(prep),k
                assert len(MARKER.findall(d['plainText']))==len(MARKER.findall(orig[1])),k
                stats['markers']+=len(MARKER.findall(d['plainText']))
                stats['routine']+=d['plainText'].count(PREFIX)
            else:
                assert not MARKER.search(d['plainText']),k
        for r in rows('technical-images.tsv'):
            p=EDITION/'assets'/Path(r['Primary reference']).name
            assert p.read_bytes()==get(p) and digest(p.read_bytes())==r['SHA256']
            with Image.open(p) as im:
                im.load()
                assert min(im.size)>0
            stats['decoded']+=1
        print(stats)
    finally:
        proc.stdin.close();proc.wait();proc.stdout.close()
if __name__=='__main__':
    if not __debug__:
        raise RuntimeError('Run with assertions enabled')
    audit()

