"""Only the validated 2022 mirrored appendix image paths and their native aliases."""
import csv
import json
import re
from pathlib import Path
from editorial_baseline import LIB, PACK, REVIEW, digest, require
from editorial_chapter_review import visible

PRE=REVIEW/'visual-equations-18'
REPAIRS=REVIEW/'visual-appendix-repairs'
MANIFEST=PACK/'images.json'
def rows(name,sha):
    p=REVIEW/'visual-phase-two'/name
    require(digest(p.read_bytes())==sha,name)
    with p.open() as f:
        return list(csv.DictReader(f,delimiter='\t'))

def approved():
    mirrors=rows('mirrors.tsv','e31847a4be2581900b3d4dcc63ff6568c653bf54f323bd459370893b688a8b18')
    comparisons={r['asset']:r for r in rows('comparison.tsv','54517f1b76d5a1640ff90fef1a0e00ca282abc7fac8d431cbdb843f1612ac993')}
    entries={}
    for row in mirrors:
        if row['assessment']!='visual correspondence':continue
        path=row['chapter']
        n=int(row['ordinal'])
        require(Path(path).stem!='R' or n in (4,5),'unapproved R')
        target=row['candidate']
        evidence=comparisons[target]
        require(evidence['assessment']==row['assessment'] and evidence['dob_page']==row['dob_page']
                and digest((LIB/target).read_bytes())==evidence['sha256'],target)
        entries[path,n]=row
    require(len(entries)==33 and len({r['candidate'] for r in entries.values()})==21,'reference count')
    return entries

def source(text,n):
    tag=list(re.finditer(r'<img\b[^>]*>',text))[n-1]
    attr=re.search(r'\bsrc="([^"]+)"',tag[0])
    context=(re.findall(r'recordId="([^"]+)"',text[:tag.start()],re.I)[-1:],
             visible(text[:tag.start()])[-150:],visible(text[tag.end():])[:150],
             tag[0].replace(attr[0],''))
    return attr[1],context

def repair(read):
    pins=json.loads((PRE/'sources.json').read_bytes())
    out={}
    data=json.loads(read(MANIFEST))
    items=data['items']
    require(digest(read(MANIFEST))==pins[MANIFEST.relative_to(LIB).as_posix()],'manifest baseline')
    for (path,n),r in approved().items():
        p=LIB/path
        primary=PACK.parent/'code-sections/building-code/chapters'/(p.stem[0]+'.html')
        for f in (p,primary):
            require(digest(read(f))==pins[f.relative_to(LIB).as_posix()],str(f))
        old,context=source(read(p).decode(),n)
        ref,other=source(read(primary).decode(),n)
        target=LIB/r['candidate']
        require(old==r['broken'] and context==other and context[0] and
                (primary.parent/ref).resolve()==target and not (p.parent/old).exists(),path)
        text=out.get(p,read(p)).decode()
        src='src="'+old+'"'
        require(text.count(src)==1,src)
        out[p]=text.replace(src,'src="../assets/'+target.name+'"').encode()
        name=Path(old)
        dest='assets/'+target.name
        for key in (name.stem,name.name,name.stem+'.png',target.stem,target.name):
            if key in items and items[key]!=dest:
                prior=items[key]
                require(Path(prior).name==name.stem+'.png' and not (PACK.parent/prior).exists()
                        and not (PACK.parent/'assets'/Path(prior).name).exists(),key)
            items[key]=dest
    out[MANIFEST]=json.dumps(data,ensure_ascii=False,indent=2,separators=(',', ' : ')).replace('/','\\/').encode()
    return out
