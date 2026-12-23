"""Apply the December DOB review after the original 1,091 omissions."""
import html
import json
import re
import sys
from editorial_baseline import BASELINE, PACK, REVIEW, digest, require
from editorial_chapter_review import norm, visible, parse_chapter
from editorial_cleanup import LABEL, MARKER, SPECIAL
from editorial_phase_one import load, originals, EDITION, replace_once
from editorial_phase_two import locate

NOTE=re.compile(r'<div class="EdNote(?:Sm)?">.*?</div>',re.S)
PROTECTED=re.compile(r'<(?:table\b.*?</table\s*>|figure\b.*?</figure\s*>|svg\b.*?</svg\s*>|img\b[^>]*>)',re.I|re.S)
AMENDMENT='Section §28-302.2 was amended by Local Law 49 of 2025. This law has an effective date of October 1, 2026.'
TITLES={'1877':'908.10 Flammable gas.', '9731':'§ 28-320.3.3 Reserved.', '3930':'1803.3 Material classification.'}
CHANGES={
    '1877':[('operating at or above 15','operating at levels above 15')],
    '10':[('shall apply to matters','shall apply to all matters')],
    '3166':[('area limitations of Table 503','area limitations of Chapter 5‡')],
    '4151':[('see Table 1803.13.','see Table 1810.2.13.‡')],
    '6422':[('one-half square inch','1/2 square inch')],
    '9497':[
        ("building's exterior walls","building’s exterior walls"),
        ('but such examination shall be conducted at least once during each five-year report filing cycle, as defined by rule of the department','provided such periodic intervals are between 6 to 12 years'),
        ('in the fifth year','in the eighth year'),
        ('exterior wall and/or appurtenances','exterior wall or appurtenances')],
}

def historical(k,native,r):
    require(digest(native.encode())==r['native'],k+' native baseline')
    flat=norm(native)
    for v in (native,flat,html.unescape(flat),flat.rsplit(' Section ',1)[0]):
        if digest(v.encode())==r['web']==load(BASELINE)['web'][k]:
            return v
    raise ValueError(k+' original web')

def amend(k,s):
    for old,new in CHANGES.get(k,[]):
        require(s.count(old)==1,k+' '+old)
        s=s.replace(old,new)
    if k=='3166':
        s=s.replace('or40 feet','or 40 feet')
    return s

def markup(k,s,r):
    elements=NOTE.findall(s)
    notes=[visible(el) for el in elements]
    require([digest(n.encode()) for n in notes]==r['notes'] and s.count('*')==r['stars'],k+' note fingerprint')
    require(all(LABEL in n and not SPECIAL.search(el) for el,n in zip(elements,notes)),k)
    body=NOTE.sub('',s).replace('*','')
    if k=='9497':
        require(len(elements)==2,k)
        body=s.replace(elements[0],'').replace(elements[-1],'<div>'+AMENDMENT+'</div>')
    body=amend(k,body)
    require(PROTECTED.findall(s)==PROTECTED.findall(body) and not MARKER.search(body),k+' technical markup')
    return body,notes

def plain(k,s,notes,r):
    require(s.count('*')==r['stars'] and len(MARKER.findall(s))==len(notes),k+' plain markers')
    for i,n in enumerate(notes):
        a,found,b=s.partition(n)
        require(found,k+' plain note')
        if k=='9497' and i==1:
            s=a+AMENDMENT+b
        elif not a:
            s=b.lstrip()
        elif a.endswith('\n\n '):
            s=a[:-3]+b
        else:
            require(a.endswith(' '),k)
            s=a[:-1]+b
    s=s.replace(' * of the',' of the').replace('*','').rstrip()
    return amend(k,s)

def draft(k,s,r,notes):
    title={'113':'Section BC 202: Definitions','5606':'Section BC 3105: Awnings, Canopies and Sun Control Devices'}.get(k,r['title'])
    require(s.count(title)==1,k+' draft title')
    start=s.index(title)+len(title)
    cursor=start
    parts=[]
    for i,n in enumerate(notes):
        pos=s.index(LABEL,cursor)
        a=s.rfind('\n',cursor,pos)+1
        b=s.find('\n',pos)
        if b<0:b=len(s)
        require(a>=cursor and ''.join(s[a:b].split())==''.join(n.split()),k+' draft note')
        parts.append(s[cursor:a])
        if k=='9497' and i==1:parts.append(AMENDMENT)
        cursor=b
    require(s[start:cursor].count('*')==r['stars'],k+' draft stars')
    if k=='1877':
        stop=s.index('\n#',cursor)
        parts.append(s[cursor:stop])
        cursor=stop
    result=s[:start]+amend(k,''.join(parts).replace('*',''))+s[cursor:]
    if k=='3166':result=result.replace('or40 feet','or 40 feet') if result.count('or40 feet')==1 else result
    return result

def apply_official(get,files,texts,web):
    records=load(REVIEW/'official-fixes.json')
    out={}
    def read(p):
        return out[p] if p in out else files[p] if p in files else get(p)
    postings=PACK/'searchIndex.json'
    raw=read(postings)
    index=json.loads(raw)
    tokens=index['tokens']
    for k,r in records.items():
        require(k not in web,k)
        original=texts[k]
        old_web=historical(k,original,r)
        p=EDITION/r['path']
        for path in [p]+([EDITION/'chapters'/p.name] if r['code']=='BC' else []):
            s=read(path).decode()
            title,region,_=locate(path,r,lambda _:parse_chapter(s))
            body,notes=markup(k,region,r)
            require(s.count(region)==1,k+' unique region')
            s=s.replace(region,body)
            if k=='3930':
                require(s.count('<h6>1802.3 ')==1 and '<h6>1803.3 ' not in s,k)
                s=s.replace('<h6>1802.3 ','<h6>1803.3 ')
            if k in ('1877','9731'):
                old,new=('Flammable gas.*</span></h6>','Flammable gas.</span></h6>') if k=='1877' else ('28-320.3.3 [Reserved.]*</h6>','28-320.3.3 Reserved.</h6>')
                require(s.count(old)==1,k)
                s=s.replace(old,new)
            out[path]=s.encode()
        texts[k]=plain(k,original,notes,r)
        # The native resolver indexes the next heading and body twice here.
        if k in ('113','5606'):
            neighbor,label=('112','Section BC 202: Definitions') if k=='113' else ('5605','Section BC 3105: Awnings, Canopies and Sun Control Devices')
            require(texts[neighbor].count(label)==1 and texts[neighbor].count(LABEL)==len(notes),k)
            texts[neighbor]=plain(k,texts[neighbor],notes,r)
        if k=='10171':
            require(texts[k].endswith('  \n\n Article 506: Emission Profile of Buildings'),k)
            texts[k]=texts[k].replace('  \n\n Article 506:', ' \n\n Article 506:')
        if k in ('9731','5606'):
            require(texts[k]=='',k)
            texts[k]='Reserved.' if k=='9731' else r['title']
        web[k]=plain(k,old_web,notes,r)
        prepared=PACK/'sections'/(k+'.json')
        if prepared.exists():
            data=read(prepared)
            obj=json.loads(data)
            block,=obj['blocks']
            require(block['plainText']==old_web,k)
            updated,_=markup(k,block['html'],r)
            data=replace_once(data,block['html'],updated)
            data=replace_once(data,old_web,web[k])
            block.update(html=updated,plainText=web[k])
            require(json.loads(data)==obj,k)
            if k=='9731':data=replace_once(data,r['title'],TITLES[k])
            out[prepared]=data
        chapter=PACK/'chapters'/(str(r['chapter'])+'.json')
        data=read(chapter)
        obj=json.loads(data)
        old=obj['rawDraftText']
        new=draft(k,old,r,notes)
        if k in ('1877','9731'):
            new=new.replace(r['title'],TITLES[k])
        if k=='3930':
            require(new.count('1802.3 Material classification.')==1,k)
            new=new.replace('1802.3 Material classification.','1803.3 Material classification.')
        obj['rawDraftText']=new
        data=replace_once(data,old,new)
        if k=='3930':
            item,=[j for g in obj['groups'] for j in g['sections'] if j['id']==3930]
            item.update(title='1803.3 Material classification.',sectionNumber='1803.3')
            data=replace_once(data,r['title'],item['title'])
            # The draft now has the new number, leaving one metadata field.
            require(data.count(b'"1802.3"')==1,k)
            data=data.replace(b'"1802.3"',b'"1803.3"')
            catalog=PACK/'chapterCatalog.json'
            pair=b'[3930,"1802.3","1802.3 Material classification.","title"]'
            require(read(catalog).count(pair)==1,k)
            out[catalog]=read(catalog).replace(pair,pair.replace(b'1802.3',b'1803.3'))
        if k in ('1877','9731'):
            item,=[j for g in obj['groups'] for j in g['sections'] if j['id']==int(k)]
            item['title']=TITLES[k]
            data=replace_once(data,r['title'],TITLES[k])
            catalog=PACK/'chapterCatalog.json'
            out[catalog]=replace_once(read(catalog),r['title'],TITLES[k])
        require(json.loads(data)==obj,k+' metadata')
        out[chapter]=data
        def terms(s):
            return set(re.findall(r'[\w.-]{2,}',s.lower()))
        prev=terms(original+' '+r['title'])
        after=terms(texts[k]+' '+TITLES.get(k,r['title']))
        for term in prev-after:
            if int(k) in tokens.get(term,[]):
                tokens[term].remove(int(k))
                if not tokens[term]:del tokens[term]
        for term in sorted(after-prev):
            values=tokens.setdefault(term,[])
            if int(k) not in values:values.append(int(k))
            values.sort()
    out[postings]=json.dumps(index,ensure_ascii=False,separators=(',',':')).encode()+(b'\n' if raw.endswith(b'\n') else b'')
    return out

def replay(get):
    from editorial_structural_cleanup import previous,structural
    from editorial_punctuation import revise_punctuation
    from editorial_final_technical import revise_final
    files,texts,web=previous(get)
    files.update(structural(get,files,texts,web))
    for hierarchy in (False,True):
        files.update(revise_punctuation(get,files,texts,web,hierarchy=hierarchy))
    files.update(revise_final(get,files,texts,web))
    return files,texts,web

if __name__=='__main__':
    proc,get=originals()
    try:
        files,texts,web=replay(get)
        out=apply_official(get,files,texts,web)
        require(sys.argv[1:] in ([],['--apply']),'Arguments')
        for p,value in out.items():
            require(p.read_bytes() in (value,files[p] if p in files else get(p)),str(p))
        if sys.argv[1:]:
            for p,value in out.items():p.write_bytes(value)
        print('Confirmed records',len(web)-1091)
    finally:
        proc.stdin.close()
        proc.wait()
        proc.stdout.close()

