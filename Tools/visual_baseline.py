"""Read-only verification by default. --create writes only a new audit directory."""
import base64, csv, html, io, json, re, sys
from collections import Counter, defaultdict
from pathlib import Path
from PIL import Image
from editorial_baseline import LIB, ROOT, REVIEW, digest, register, require

from equations_18 import IMAGE, SHA
ORIGINAL = REVIEW/'visual-phase-one'
from appendix_refs import PRE, REPAIRS, approved
from phase3_2014_baseline import approved_delta, edition
from phase3_2014_repair import frozen
from launch_library import previous_digest
OUT = REPAIRS
INV = ROOT/'NYC CC APP/docs/native-reader/corpus-inventory.json'
TAG = re.compile(r'<h[1-6]\b[^>]*>.*?</h[1-6]>|</?table\b[^>]*>|<img\b(?:[^">]|"[^"]*")*>',re.I|re.S)
def clean(s):
    return ' '.join(html.unescape(re.sub('<[^>]*>', ' ', s)).split())

def table(data):
    buf=io.StringIO()
    w=csv.DictWriter(buf,fieldnames=list(data[0]),delimiter='\t',lineterminator='\n')
    w.writeheader()
    w.writerows(data)
    return buf.getvalue().encode()

def build():
    # Replay the historical comparison only after verifying the exact new
    # chapters, rendered clips, aliases and live native inventory.
    delta=approved_delta()
    additions={edition.name+'/assets/'+name for name in delta['webAssets']}
    inventory=json.loads(INV.read_bytes())['chapters']
    chapters={c['relativePath']:c['images'] for c in inventory}
    chapters.update(delta['beforeImages'])
    files={p.relative_to(LIB).as_posix():p for p in LIB.rglob('*.html')}
    for path in files.keys()-chapters.keys():
        require('/references/' in path,path)
        chapters[path]=[]
    require(files.keys()==chapters.keys(),'chapter inventory')
    assets={}
    aliases=[]
    links=[]
    refs=defaultdict(list)
    pins={}
    def add(key,data,source,page,scope,prior):
        with Image.open(io.BytesIO(data)) as im:
            im.load()
            assets[key]=dict(asset=key,sha256=digest(data),format=im.format,width=im.width,height=im.height,
                             bytes=len(data),scope=scope,source=source,page=page,prior=prior)
    rows=list(register('visual'))
    with (REVIEW/'visual-phase-two/sources.tsv').open() as f:
        dob,=[r['url'] for r in csv.DictReader(f,delimiter='\t') if r['key']=='BC18']
    rows.append((IMAGE.parent.parent.name,IMAGE.name,SHA,'DOB crop',dob,'33','Equation 18-4'))
    require({f'{pkg}/assets/{name}' for pkg,name,*_ in rows}|additions==
            {p.relative_to(LIB).as_posix() for p in LIB.glob('*/assets/*') if p.is_file() and p.name!='.DS_Store'},'asset coverage')
    for pkg,name,sha,prior,source,page,scope,*_ in rows:
        key=f'{pkg}/assets/{name}'
        data=(LIB/key).read_bytes()
        require(digest(data)==sha,key)
        pins[key]=sha
        if not name.lower().endswith('.css'):add(key,data,source,page,scope,prior)
    for f in sorted(LIB.glob('*/prepared/images.json')):
        pkg=f.parents[1].name
        data=frozen(f) if pkg==edition.name else f.read_bytes()
        pins[str(f.relative_to(LIB))]=digest(data)
        for alias,dest in sorted(json.loads(data)['items'].items()):
            key=pkg+'/'+dest
            aliases.append(dict(package=pkg,alias=alias,target=key,present=key in assets))
    from queens_sheets import CHAPTERS, transpose
    for path,f in sorted(files.items()):
        raw=f.read_bytes()
        if edition in f.parents and f.relative_to(edition).as_posix() in delta['files']:
            raw=frozen(f)
        # Verify the exact inverse against the pinned pre-move HTML before
        # comparing historical ordinals, nearby HTML and locations.
        if path in CHAPTERS:
            raw = transpose(f, raw, back=True)
            chapters[path][19:21] = reversed(chapters[path][19:21])
        pins[path]=digest(raw) if path in CHAPTERS or edition in f.parents else previous_digest(f)
        s=raw.decode()
        headings={}
        depth=n=0
        for match in TAG.finditer(s):
            t=match[0].lower()
            if t.startswith('<h'):
                level=int(t[2])
                headings={k:v for k,v in headings.items() if k<level}
                headings[level]=clean(match[0])
                continue
            if not t.startswith('<img'):
                depth=max(0,depth+(-1 if t.startswith('</') else 1))
                continue
            item=chapters[path][n]
            n+=1
            src=html.unescape(re.search(r"""\bsrc\s*=\s*["']([^"']*)""",match[0],re.I)[1])
            require(src==item.get('source',''),(path,n))
            key=item.get('resolvedAssetPath','')
            if src.startswith('data:'):
                b=base64.b64decode(''.join(src.split(',',1)[1].split()),validate=True)
                src='inline'
                key=path+'#img-'+str(n)
                add(key,b,'https://zr.planning.nyc.gov/','—','inline','no comparison')
            state=('embedded' if src=='inline' else 'direct' if Path(src).name==Path(key).name else 'alias') if key in assets else ('empty' if not src else 'unresolved')
            require((key in assets)==item['assetExists'],(path,n,key))
            hint=''
            if state=='unresolved' and path.startswith('2022-construction-codes/chapters/'):
                chapter=re.sub('K[123]$','K',f.stem)
                primary=chapters.get('2022-construction-codes/code-sections/building-code/chapters/'+chapter+'.html',[])
                if len(primary)==len(chapters[path]):hint=primary[n-1].get('resolvedAssetPath','')
            links.append(dict(chapter=path,ordinal=n,source=src,target=key,state=state,
                              heading=' / '.join(headings.values()),caption=item.get('caption',''),
                              alt=item.get('accessibilityText',''),inside_table=bool(depth),
                              nearby_text=clean(s[match.end():match.end()+550])[:155],
                              unverified_same_position=hint))
            if key in assets:refs[key].append(path+'#img-'+str(n))
        require(n==len(chapters[path]),path)
    counts=Counter(a['sha256'] for a in assets.values())
    rights=[]
    for k,a in sorted(assets.items()):
        a.update(same_hash=counts[a['sha256']],references=len(refs[k]),locations=' | '.join(refs[k]))
        rights.append(dict(asset=k,sha256=a['sha256'],status='pending',official_page='',adopting_instrument='',
                           attribution='',basis='',web='',ios='',offline='',exports='',sharing='',marketing='',
                           research='',reviewer='',date='',evidence=''))
    pins['@native-inventory']=delta['inventory']
    pins['@visual-register']=digest((REVIEW/'visual-review.tsv').read_bytes())
    print(len(assets),'images',len(counts),'hashes',Counter(l['state'] for l in links))
    print('No resolved HTML occurrence',Counter(k.split('/')[0] for k in assets if not refs[k]))
    print('Inside tables',sum(l['inside_table'] for l in links),'aliases',len(aliases),'missing alias targets',len(set(a['target'] for a in aliases if not a['present'])))
    return {'assets.tsv':table(list(assets.values())),'occurrences.tsv':table(links),'aliases.tsv':table(aliases),
            'sources.json':(json.dumps(pins,sort_keys=True,indent=2)+'\n').encode()},table(rights)

if __name__=='__main__':
    require(sys.argv[1:] in ([],['--create']),'usage: visual_baseline.py [--create]')
    outputs,rights=build()
    outputs['SHA256SUMS']=''.join(digest(data)+'  '+key+'\n' for key,data in outputs.items()).encode()
    sums=(ORIGINAL/'SHA256SUMS').read_bytes()
    require(digest(sums)=='b3bddb6e0516dad8441edc4ec2162fbe98b124da027e4619c663c4dde6a6d2dd','phase 1 checksums')
    for line in sums.decode().splitlines():
        sha,name=line.split('  ')
        require(digest((ORIGINAL/name).read_bytes())==sha,name)
    def records(data):
        return list(csv.DictReader(io.StringIO(data.decode()),delimiter='\t'))
    sums=(PRE/'SHA256SUMS').read_bytes()
    require(digest(sums)=='f59df5851d65a5ed21bb242775f055b5c50d6ebe022220bb1bd30127c21b4228','equation baseline')
    for line in sums.decode().splitlines():
        sha,name=line.split('  ')
        require(digest((PRE/name).read_bytes())==sha,name)
    before=records((PRE/'occurrences.tsv').read_bytes())
    after=records(outputs['occurrences.tsv'])
    expected=approved()
    require(len(before)==len(after),'occurrence count')
    changed=set()
    for a,b in zip(before,after):
        if a==b:continue
        key=(a['chapter'],int(a['ordinal']))
        r=expected[key]
        require(a['state']=='unresolved' and a['source']==r['broken'],str(key))
        a.update(target=r['candidate'],state='direct',source='../assets/'+Path(r['candidate']).name,
                 unverified_same_position='')
        require(a==b,str(key))
        changed.add(key)
    require(changed==set(expected),'changed references')
    def identities(data):
        return [{k:v for k,v in r.items() if k not in ('locations','references')} for r in records(data)]
    require(identities((PRE/'assets.tsv').read_bytes())==identities(outputs['assets.tsv']),'original image identity')
    require((PRE/'rights.tsv').read_bytes()==rights,'rights inventory')
    if sys.argv[1:]:
        OUT.mkdir()
        for key,data in outputs.items():(OUT/key).write_bytes(data)
        (OUT/'rights.tsv').write_bytes(rights)
    # The native inventory is in live sheet order. Pin its new digest and
    # verify that it is the only change to the historical source register.
    historical = json.loads((OUT/'sources.json').read_bytes())
    require(digest((OUT/'SHA256SUMS').read_bytes()) ==
            '348b36ec5741f3f1c7def84ffd1faaffe85200d2a27ef4def150dee072666b95', 'historical baseline')
    for line in (OUT/'SHA256SUMS').read_text().splitlines():
        sha, name = line.split('  ')
        require(digest((OUT/name).read_bytes()) == sha, name)
    delta=approved_delta()
    historical['@native-inventory'] = delta['inventory']
    require(json.loads(outputs['sources.json']) == historical, 'Queens inventory revision')
    for key in ('assets.tsv','occurrences.tsv','aliases.tsv'):
        require((OUT/key).read_bytes()==outputs[key],key)
    def keys(data):
        return [(r['asset'],r['sha256']) for r in csv.DictReader(io.StringIO(data.decode()),delimiter='\t')]
    require(sorted(keys(rights))==sorted(keys((OUT/'rights.tsv').read_bytes())),'rights keys')
    manifest=json.loads((ROOT/'permitext-sync-server/generated/code-asset-manifest.json').read_bytes())
    offline=json.loads((ROOT/'permitext-sync-server/public/downloaded-library/manifest.json').read_bytes())
    require(offline['assetRevision']==manifest['assetRevision'],'offline revision')
    distributed={e['rootId']+'/assets/'+name:e['sha256'] for name,e in manifest['assets'].items()}
    previous={k:v for k,v in keys(outputs['assets.tsv']) if '/assets/' in k}
    previous.update({edition.name+'/assets/'+name:e['sha256'] for name,e in delta['webAssets'].items()})
    require(distributed==previous,'web assets')
    print('Verified historical visuals plus',len(delta['webAssets']),'2014 additions',digest(outputs['SHA256SUMS']))
