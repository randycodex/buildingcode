"""Check original source bytes, staged edits, native structures and generated search outputs."""
import json
import sys
from editorial_baseline import BASE, BASELINE, PACK, LIB, ROOT, REVIEW, WEB, digest, git, require, register
from editorial_phase_one import originals, reconstruct, load
from permitext_search_text_pack import check_pack
from equations_18 import HTML, IMAGE, OLD
from phase3_2014_baseline import approved_delta, edition, verify_repairs
from launch_library import comparison, check_previous, original_notice_text


def compare_text(expected, actual, label):
    require(expected.keys() == actual.keys(), label+' record set')
    bad = [k for k in expected if expected[k] != actual[k]]
    if bad:
        for k in bad[:3]:
            a,b = expected[k],actual[k]
            n = min(len(a),len(b))
            i = next((j for j in range(n) if a[j]!=b[j]),n)
            print(k, len(a), len(b), repr(a[max(i-20,0):i+45]), repr(b[max(i-20,0):i+45]))
    require(not bad, f'{label}: {len(bad)} mismatches {bad[:10]}')
    print(label, len(expected), 'verified')


def native(get):
    file = ROOT/'NYC CC APP/docs/native-reader/corpus-inventory.json'
    before = json.loads(get(file))['chapters']
    after = load(file)['chapters']
    def objects(rows, kind):
        return {row['relativePath']:[{k:v for k,v in x.items() if k!='sourceOrder'}
                                     for x in row[kind]] for row in rows}
    for kind in ('tables','images'):
        old,new = objects(before,kind),objects(after,kind)
        delta=approved_delta()
        chapter,=delta['beforeImages']
        prior=old[chapter]
        if kind=='tables':
            require([t['cellCount'] for t in prior[7:12]]==[119,110,24,35,44],'720 partial grids')
            del prior[7:12]
        else:
            clean=lambda items:[{k:v for k,v in x.items() if k!='sourceOrder'} for x in items]
            require(prior==clean(delta['beforeImages'][chapter]),'original BC 7 images')
            additions=clean(delta['newImages'])
            old[chapter]=(prior[:1]+additions[:21]+prior[5:11]+additions[21:22]+
                          prior[12:19]+additions[22:]+prior[19:])
        for category,path,i,field,before_value,after_value in load(REVIEW/'reconciled-technical-deltas.json'):
            if category==kind:
                require(old[path][i][field]==before_value,path)
                old[path][i][field]=after_value
        if kind=='images':
            from queens_sheets import CHAPTERS
            for path in CHAPTERS:
                old[path][19:21] = reversed(old[path][19:21])
            for path,name in zip(HTML,OLD):
                record=old[path.relative_to(LIB).as_posix()][3]
                require(record['source'].endswith('/'+name) and record['height']=='72.4',name)
                record.update(source=record['source'].removesuffix(name)+IMAGE.name,
                              resolvedAssetPath=IMAGE.relative_to(LIB).as_posix(),height='69.432')
            from appendix_refs import approved
            for (chapter,ordinal),row in approved().items():
                record=old[chapter][ordinal-1]
                require(not record['assetExists'] and record['source']==row['broken'],chapter)
                record.update(assetExists=True,resolvedAssetPath=row['candidate'],
                              source='../assets/'+row['candidate'].split('/')[-1])
        require(old==new, f'{kind} mismatch: {[k for k in old if old[k]!=new.get(k)][:3]}')
        print(kind, sum(map(len,new.values())), 'verified')
    index = load(LIB/'native-reader-index.json')['entries']
    for entry in index:
        for name, sha in [('relativePath','sourceSHA256'), ('documentPath','compressedSHA256')]:
            require(digest((LIB/entry[name]).read_bytes())==entry[sha],entry[name])
    print('Native source and document hashes:',len(index))


def downloads(web, directory):
    expected = load(BASELINE)['web']
    actual = {}
    for part in load(directory/'manifest.json')['parts']:
        data = (directory/part['path'].split('/')[-1]).read_bytes()
        require(digest(data)==part['sha256'], part['path'])
        if part['kind']!='documents':
            continue
        for d in json.loads(data):
            if '2022-construction-codes/' not in d.get('codeVersion',''):
                continue
            key = str(d['id'])
            if key in expected:
                require(key not in actual,key)
                actual[key] = original_notice_text(key,d['plainText'])
    require(actual.keys()==expected.keys(),'Web record set')
    for k in actual.keys()-web.keys():
        require(digest(actual[k].encode())==expected[k], 'Changed hold '+k)
    compare_text(web,{k:actual[k] for k in web},'Web candidates')
    print('Web holds unchanged:',len(actual)-len(web))


def verify(get):
    outputs,texts,web = reconstruct(get)
    from editorial_legislative_cleanup import revise
    outputs.update(revise(get,outputs,texts,web))
    outputs.update(revise(get,outputs,texts,web,technical=True))
    from editorial_structural_cleanup import structural
    outputs.update(structural(get,outputs,texts,web))
    from editorial_punctuation import revise_punctuation
    outputs.update(revise_punctuation(get,outputs,texts,web))
    outputs.update(revise_punctuation(get,outputs,texts,web,hierarchy=True))
    from editorial_final_technical import revise_final
    outputs.update(revise_final(get,outputs,texts,web))
    from editorial_official import apply_official
    outputs.update(apply_official(get,outputs,texts,web))
    from editorial_reconcile import reconcile, NEW
    outputs.update(reconcile(get,outputs,texts,web))
    for path,content in outputs.items():
        check_previous(path,content)
    from equations_18 import ADMIN, admin_correction, admin_text
    admin_outputs=admin_correction(get)
    outputs.update(admin_outputs)
    for path,data in admin_outputs.items():
        check_previous(path,data)
    check_pack(ADMIN)
    admin_blob=ADMIN/'prepared/searchText.utf8'
    check_previous(admin_blob,admin_text(get(admin_blob).decode()).encode())
    baseline = load(BASELINE)['library']
    require(git('rev-parse',BASE+':'+LIB.relative_to(ROOT).as_posix()).decode().strip()==baseline['tree'],'Baseline tree')
    for kind,sha in baseline['registers'].items():
        require(digest((REVIEW/(kind+'-review.tsv')).read_bytes())==sha,kind)
    for package,name,sha,*_ in register('visual'):
        require(digest((LIB/package/'assets'/name).read_bytes())==sha,name)
    allowed = set(outputs) | {LIB/'native-reader-index.json', PACK/'searchText.utf8',
                              PACK/'searchTextIndex.json',PACK/'searchTextManifest.json'}
    verify_repairs()
    delta=approved_delta()
    allowed.update(edition/name for name in delta['files'])
    allowed.update(LIB/name for name in comparison()['files'])
    allowed.update(ADMIN/'prepared'/name for name in ('searchText.utf8','searchTextManifest.json','searchTextIndex.json'))
    old = json.loads(get(LIB/'native-reader-index.json'))['entries']
    allowed.update(LIB/e['documentPath'] for e in old if LIB/e['relativePath'] in outputs)
    for name in git('diff','--name-only','-z',BASE,'--',str(LIB)).split(b'\0'):
        if name:
            require(ROOT/name.decode() in allowed, 'Unexpected file '+name.decode())
    files = {p.relative_to(LIB).as_posix() for p in LIB.rglob('*') if p.is_file() and p.name!='.DS_Store'}
    added={edition.name+'/assets/'+name for name in delta['webAssets']}
    require(files==set(git('ls-tree','--name-only','-rz',baseline['tree']).decode().split('\0')[:-1]) | {(PACK/'sections'/f'{k}.json').relative_to(LIB).as_posix() for k in NEW} | {IMAGE.relative_to(LIB).as_posix()} | added,'File inventory')
    print(len(files),'corpus paths and asset hashes verified')
    native(get)
    check_pack(PACK.parent)
    blob = (PACK/'searchText.utf8').read_bytes()
    current = {k:blob[a:a+n].decode() for k,(a,n) in load(PACK/'searchTextIndex.json')['sections'].items()}
    # The native resolver includes the following section heading and amendment
    # line in 5340 as well as in 5341. Require this specific duplicated suffix.
    from editorial_cleanup import PREFIX
    alias = 'Section BC 2613: Fiber-Reinforced Polymer'
    marker = PREFIX + 'L.L. 2023/077 .'
    require(texts['5340'].endswith(marker) and alias in texts['5340'] and
            texts['5340'].split(alias)[-1].strip() == texts['5341'].strip() + ' \n\n ' + marker, 'Unexpected 2613 overlap')
    texts['5340'] = texts['5340'][:-len(marker)].rstrip()
    chapter_ids = load(REVIEW/'editorial-chapter-candidate.json')['records']
    for key in web:
        texts[key] = texts[key].rstrip()
        if key in chapter_ids:
            web[key] = web[key].rstrip()
    compare_text(texts,{k:original_notice_text(k,v) for k,v in current.items()},'Native search')
    if '--source-only' not in sys.argv:
        downloads(web,WEB)


if __name__ == '__main__':
    proc,get = originals()
    try:
        verify(get)
    finally:
        proc.stdin.close()
        proc.wait()
