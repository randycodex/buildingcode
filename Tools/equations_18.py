"""BC 1811.6.3.2.2, DOB Chapter 18 pp. 32–33 and LL 126 pp. 1410–1411."""
from editorial_baseline import PACK, digest, require
import json

NAME='building-code-equation-18-4.png'
IMAGE=PACK.parent/'assets'/NAME
SHA='0160f1339a2e4601d6d916500ce46fe0c3fa00217e9db04f42f9ceae112a5c62'
OLD=['b3a4a0966e83fc925864848611e3762ac4d4e840.jpg','building-code-1811-6-3-2-2-18-image-4.jpg']
HTML=[PACK.parent/f/'18.html' for f in ('chapters','code-sections/building-code/chapters')]

def correction(read,graphic):
    require(digest(graphic)==SHA,'DOB equation graphic')
    out={IMAGE:graphic}
    for path,old in zip(HTML,OLD):
        s=read(path).decode()
        require(s.count(' = 0.21')==1 and s.count(old)==2,str(path))
        i=s.index(old)
        require(s.index(' = 0.21')<s.index('(Equation 18-3)')<i<s.index('(Equation 18-4)')<s.rindex(old)<s.index('(Equation 18-5)'),str(path))
        tag=old+'" width="493.466666666667" height="72.4"'
        require(s.startswith(tag,i),old)
        s=s.replace(' = 0.21',' = 0.021').replace(tag,NAME+'" width="493.466666666667" height="69.432"',1)
        out[path]=s.encode()
    p=PACK/'chapters/18.json'
    s=read(p)
    require(s.count(b'0.21 (Equation 18-3)')==1,'chapter draft')
    out[p]=s.replace(b'0.21 (Equation 18-3)',b'0.021 (Equation 18-3)')
    p=PACK/'images.json'
    obj=json.loads(read(p))
    for key in (NAME,IMAGE.stem):
        require(key not in obj['items'],key)
        obj['items'][key]='assets/'+NAME
    out[p]=json.dumps(obj,ensure_ascii=False,indent=2,separators=(',', ' : ')).replace('/','\\/').encode()
    p=PACK/'searchIndex.json'
    obj=json.loads(read(p))
    tokens=obj['tokens']
    tokens['0.21'].remove(4118)
    if not tokens['0.21']:del tokens['0.21']
    ids=tokens.setdefault('0.021',[])
    require(4118 not in ids,'posting')
    ids.append(4118)
    ids.sort()
    out[p]=(json.dumps(obj,ensure_ascii=False,separators=(',',':'))+'\n').encode()
    return out

# Title 28 also publishes the same BC section as a text-only extract.
ADMIN=PACK.parent.parent/'2026-enacted-administrative-code'
ADMIN_HTML=ADMIN/'chapters/30000088.html'
DETAIL=ADMIN/'prepared/sections/31003722.json'
INDEX=ADMIN/'prepared/searchIndex.json'
FORMULA="A_sh = 0.3 s h_c (f′_c / f_yh) (A_g / A_ch − 1.0) (0.5 + 1.4 P / (f′_c A_g))"

def admin_text(s):
    require(s.count('r s = 0.21 (Equation 18-3)')==s.count('(Equation 18-4)')==1,'Title 28')
    return s.replace('r s = 0.21 (Equation 18-3)','ρ_s = 0.021 (Equation 18-3)').replace('(Equation 18-4)',FORMULA+' (Equation 18-4)')

def admin_correction(read):
    import re
    def encode(obj):
        return (json.dumps(obj,ensure_ascii=False,separators=(',',':'))+'\n').encode()
    obj=json.loads(read(DETAIL))
    block,=obj['blocks']
    old=obj['officialText']
    require(block['plainText']==old and block['html'] in read(ADMIN_HTML).decode(),'Title 28 source')
    block['html']=admin_text(block['html'])
    obj['officialText']=block['plainText']=admin_text(old)
    obj['enactedTextSource']['equationCorrections']={
        '18-3, 18-4':['https://home4.nyc.gov/assets/buildings/codes-pdf/cons_codes_2022/2022BC_Chapter18_SoilsFoundationsWBwm.pdf#page=32',
                      'https://home4.nyc.gov/assets/buildings/local_laws/int_no_2261-A-2021.pdf#page=1410']}
    index=json.loads(read(INDEX))
    tokens=index['tokens']
    def terms(s):
        return set(re.findall(r'[a-z0-9]+(?:[.-][a-z0-9]+)*',s.lower()))
    before,after=terms(old),terms(obj['officialText'])
    for term in before-after:
        tokens[term].remove(31003722)
        if not tokens[term]:del tokens[term]
    for term in after-before:
        tokens[term]=sorted(set(tokens.get(term,[]))|{31003722})
    index['tokens']=dict(sorted(tokens.items()))
    return {DETAIL:encode(obj),INDEX:encode(index),ADMIN_HTML:admin_text(read(ADMIN_HTML).decode()).encode()}
