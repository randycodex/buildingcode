"""Read-only by default. Capture only when no baseline exists."""
import json,sys
from editorial_baseline import LIB, REVIEW, ROOT, WEB, digest, require
from launch_library import comparison, previous_digest

edition=LIB/'2014-construction-codes'
folder=REVIEW/'phase-three-2014'
baseline=folder/'baseline.json'

def load(p):
    return json.loads(p.read_bytes())

def approved_delta():
    path=folder/'critical-delta.json'
    require(digest(baseline.read_bytes())=='14594c2288d223738a515cd26e4b2682d940f0f1329b8eea0be746aed861a454','2014 baseline')
    require(digest(path.read_bytes())=='7ba9a192d6655206c4adc0c2f6b9cf8c100bfacc9c7afa257516d312500efe9c','2014 repair ledger')
    delta=load(path)
    for name,sha in delta['files'].items():
        require(previous_digest(edition/name)==sha,name)
    require(comparison()['inventory'][0]==delta['inventory'],'post-repair inventory')
    return delta

def verify_repairs():
    delta=approved_delta()
    state=capture(repaired=True)
    expected=load(baseline)
    launch=comparison()
    for field in ('files','webAssets','webDocuments','tables'):
        for k,v in delta[field].items():
            if v is None:del expected[field][k]
            else:expected[field][k]=v
        if field=='files':
            for path,(old,new) in launch['files'].items():
                if path.startswith(edition.name+'/'):
                    name=path.split('/',1)[1]
                    require(expected[field][name]==old,name)
                    expected[field][name]=new
        if field=='webDocuments':
            for key,(old,new) in launch['webDocuments'].items():
                if key in expected[field]:
                    require(expected[field][key]==old,key)
                    expected[field][key]=new
        require(expected[field]==state[field],field)
    for field in ('native','webParts'):
        require(digest(json.dumps(state[field],sort_keys=True).encode())==launch['native2014' if field=='native' else field],field)
    require(launch['webManifest']==[delta['webManifest'],state['webManifest']],'offline revision')
    require(state['searchCount']==expected['searchCount'],'search section count')
    return state

def capture(*,repaired=False):
    paths={str(p.relative_to(edition)):digest(p.read_bytes()) for p in sorted(edition.rglob('*'))
           if p.is_file() and p.name!='.DS_Store'}
    package=load(edition/'bundle.json')
    tables=package['tables']
    native=[x for x in load(LIB/'native-reader-index.json')['entries'] if x['relativePath'].startswith(edition.name+'/')]
    for x in native:
        for path,sha in [('relativePath','sourceSHA256'),('documentPath','compressedSHA256')]:
            require(paths[x[path].split('/',1)[1]]==x[sha],x[path])
    assets=load(ROOT/'permitext-sync-server/generated/code-asset-manifest.json')
    images={k:v for k,v in assets['assets'].items() if v['rootId']==edition.name}
    require({k:v['sha256'] for k,v in images.items()}=={k[7:]:v for k,v in paths.items() if k.startswith('assets/')},'web assets')
    manifest=load(WEB/'manifest.json')
    require(manifest['assetRevision']==assets['assetRevision'],'web revision')
    documents={}
    parts={}
    for part in manifest['parts']:
        name=part['path'].split('/')[-1]
        raw=(WEB/name).read_bytes()
        require(digest(raw)==part['sha256'],name)
        parts[name]=part['sha256']
        if part['kind']=='documents':
            for r in json.loads(raw):
                if edition.name+'/' in r.get('codeVersion',''):
                    key=str(r['id'])
                    require(key not in documents,key)
                    documents[key]=digest(json.dumps(r,sort_keys=True).encode())
    ids=set(load(edition/'prepared/searchTextIndex.json')['sections'])
    require(ids=={p.stem for p in (edition/'prepared/sections').glob('*.json')},'search coverage')
    shape=(9762,111,309,187) if repaired else (9762,111,285,192)
    require((len(ids),len(native),len(images),len(tables))==shape,'edition shape')
    require(ids<=documents.keys(),'web coverage')
    return dict(files=paths,webDocuments=documents,webParts=parts,native=native,webAssets=images,
                webManifest=digest((WEB/'manifest.json').read_bytes()),tables={r['id']:digest(json.dumps(r,sort_keys=True).encode()) for r in tables},
                searchCount=len(ids))

if __name__=='__main__':
    require(sys.argv[1:] in ([],['--capture']),'usage: phase3_2014_baseline.py [--capture]')
    if not sys.argv[1:] and (folder/'critical-delta.json').exists():
        state=verify_repairs()
        print('Verified original 2014 baseline plus critical repairs',len(state['files']),'files')
        sys.exit(0)
    state=capture()
    if sys.argv[1:]:
        folder.mkdir(exist_ok=True)
        with baseline.open('x') as f:json.dump(state,f,sort_keys=True,indent=1)
    require(load(baseline)==state,'2014 baseline differs')
    print({k:len(v) for k,v in state.items() if isinstance(v,(list,dict))},digest(baseline.read_bytes()))
