"""Reconcile the last 13 records from the verified 39-record checkpoint."""
import json
import re
import sys
from editorial_official import replay, apply_official, NOTE, PROTECTED
from editorial_phase_one import EDITION, PACK, REVIEW, originals, load, replace_once, require, digest
from editorial_chapter_review import visible, norm
from editorial_cleanup import LABEL

NEW={'25655','25656'}
def encode(obj):
    if 'rawDraftText' in obj or 'generatedAt' in obj:
        return json.dumps(obj,ensure_ascii=False,indent=2,separators=(',', ' : ')).replace('/','\\/').encode()
    if obj.get('sectionID')==8899:
        return (json.dumps(obj,ensure_ascii=False,indent=4)+'\n').encode()
    return (json.dumps(obj,ensure_ascii=False,separators=(',',':'))+'\n').encode()

def postings(index,key,old,new):
    def terms(text):
        return set(re.findall(r'[\w.-]{2,}',text.lower()))
    for word in terms(old)-terms(new):
        if int(key) in index.get(word,[]):
            index[word].remove(int(key))
            if not index[word]:del index[word]
    for word in sorted(terms(new)-terms(old)):
        ids=index.setdefault(word,[])
        if int(key) not in ids:ids.append(int(key))
        ids.sort()


def once(s,a,b):
    require(s.count(a)==1,'expected one '+repr(a[:80]))
    return s.replace(a,b)

def table_references(s):
    for old,new in [('Chapters 5, 6 or 7 of TMS 402','Chapters 12 or 13, or Appendix A‡ of TMS 402'),
                    ('level 1 special inspection','level 2‡ special inspection'),
                    ('Level C Required Special Inspections','Level 3‡ Required Special Inspections')]:
        s=once(s,old,new)
    return s

def table_body(key,fragment):
    clean=NOTE.sub('',fragment)
    require(fragment.count(LABEL)==(2 if key=='3727' else 1),key+' table notes')
    if key=='3727':
        clean=table_references(clean)
        # Only the two DOB-marked inspection cells and the item marker.
        for phrase,index,old,new in [('b.','2','&#8212;','X‡'),('c.','1','X','—‡')]:
            word='Grade, type, and size of reinforcement' if phrase=='b.' else 'Placement of masonry units and construction'
            row,=[r for r in re.findall(r'<tr\b.*?</tr>',clean,re.S) if word in visible(r)]
            cells=list(re.finditer(r'<td\b.*?</td>',row,re.S))
            cell=cells[int(index)]
            require(len(cells)==6 and visible(cells[0][0]).startswith(phrase),key)
            newrow=row[:cell.start()]+once(cell[0],'>'+old+'<','>'+new+'<')+row[cell.end():]
            clean=once(clean,row,newrow)
        clean=once(clean,'>6.*&#160;', '>6.&#160;')
    else:
        require(clean.count('>4*</span>')==2,'foam labels')
        clean=clean.replace('>4*</span>','>d</span>')
        for spacing in ('16','24'):
            pattern=r'>'+spacing+r'</span><span [^>]*vertical-align: super;[^>]*>2</span>(?=<span [^>]*> o.c. furring)'
            clean,n=re.subn(pattern,'>'+spacing+'"</span>',clean)
            require(n==2,'inch marks')
    require(not re.search(r'\*|Editor.s note',clean),key)
    return clean

def tables(read,out,texts,web,index):
    from editorial_chapter_review import parse_chapter
    from editorial_phase_two import locate
    from editorial_baseline import BASELINE
    for k,num,title in [('3727',17,'1705.4.3 '),('5280',26,'2603.12.2 ')]:
        p=EDITION/f'code-sections/building-code/chapters/{num}.html'
        old=texts[k]
        for path in (p,EDITION/'chapters'/p.name):
            s=read(path).decode()
            heading,=[h for h in parse_chapter(s)[1] if h.startswith(title)]
            _,frag,_=locate(path,dict(title=heading),lambda _:parse_chapter(s))
            require(digest(visible(frag).encode())==load(BASELINE)['web'][k],k+' table baseline')
            clean=table_body(k,frag)
            out[path]=once(s,frag,clean).encode()
            web[k]=visible(clean)
        draft=PACK/f'chapters/{num}.json'
        data=json.loads(read(draft))
        prefix,sep,rest=data['rawDraftText'].partition(heading.replace('IV .','IV.'))
        require(sep,k+' draft heading')
        tail=rest.index('\n#')
        part=rest[:tail]
        require(part.count(LABEL)==frag.count(LABEL),k+' draft')
        part=''.join(l for l in part.splitlines(True) if LABEL not in l)
        if k=='3727':part=table_references(part)
        data['rawDraftText']=prefix+sep+part+rest[tail:]
        out[draft]=encode(data)
        new=old
        for el in NOTE.findall(frag):
            new=once(new,'\n\n '+visible(el),'')
        if k=='3727':
            new=table_references(new)
            new=once(new,'for bonded tendons.\n\n -\n\n -\n\n -\n\n Sec. 6.1.2','for bonded tendons.\n\n -\n\n X‡\n\n -\n\n Sec. 6.1.2')
            new=once(new,'mortar joints.\n\n X\n\n X','mortar joints.\n\n —‡\n\n X')
            new=once(new,'6.* Observe','6. Observe')
            new=new.replace('Chapter 35 . \n\n (Am.','Chapter 35 .\n\n (Am.')
        else:
            new=new.replace('Sheathing 4* (inches)','Sheathing d (inches)').replace('16 2 o.c. furring','16" o.c. furring').replace('24 2 o.c. furring','24" o.c. furring')
        texts[k]=new.rstrip()
        postings(index,k,old+' '+heading,new+' '+heading)


def figures(read,out,texts,web,index):
    from editorial_phase_two import locate
    from editorial_chapter_review import parse_chapter
    import csv
    k='7810'
    p=EDITION/'code-sections/building-code/chapters/M.html'
    with (REVIEW/'technical-images.tsv').open() as f:
        rows=[r for r in csv.DictReader(f,delimiter='\t') if r['Record']==k]
    require(len(rows)==2,k)
    manifest=PACK/'images.json'
    aliases=json.loads(read(manifest))
    mapping=aliases['items']
    title='M103.1 General.'
    for path in [p,EDITION/'chapters/M.html']:
        s=read(path).decode()
        _,frag,_=locate(path,dict(title=title),lambda _:parse_chapter(s))
        require(visible(frag)==texts[k],k)
        el,=NOTE.findall(frag)
        require(visible(el)=="Editor's note: For related unconsolidated provisions, see Appendix A at L.L. 2023/077 .",k)
        new=once(frag,el,'')
        if path!=p:
            from pathlib import Path
            for row in rows:
                name=Path(row['Primary reference']).name
                alias=Path(row['Mirror reference'])
                require(digest((EDITION/'assets'/name).read_bytes())==row['SHA256'],name)
                new=once(new,row['Mirror reference'],'../assets/'+name)
                require(mapping[alias.stem]==row['Manifest target'],name)
                for key in [alias.stem,alias.name,alias.stem+'.png',name,Path(name).stem]:
                    mapping[key]='assets/'+name
        out[path]=once(s,frag,new).encode()
    out[manifest]=json.dumps(aliases,ensure_ascii=False,indent=2,separators=(',', ' : ')).replace('/','\\/').encode()
    old=texts[k]
    web[k]=texts[k]=old.removesuffix(' '+visible(el))
    require(web[k]!=old,k)
    prepared=PACK/'sections/7810.json'
    obj=json.loads(read(prepared))
    block,=obj['blocks']
    block['html']=once(block['html'],el,'')
    block['plainText']=web[k]
    out[prepared]=encode(obj)
    draft=PACK/('chapters/'+str(obj['chapterID'])+'.json')
    obj=json.loads(read(draft))
    raw=obj['rawDraftText']
    i=raw.index(LABEL,raw.index(title))
    n=visible(el).replace(' .','.')
    require(raw.startswith(n,i),k)
    obj['rawDraftText']=raw[:i]+raw[i+len(n):]
    out[draft]=encode(obj)
    postings(index,k,old+' '+title,texts[k]+' '+title)


def amendments(read,out,texts,web,index):
    from editorial_baseline import BASELINE
    from editorial_chapter_review import parse_chapter
    from editorial_phase_two import locate
    records=load(REVIEW/'effective-dates.json')
    for k,r in records.items():
        old=texts[k]
        p=EDITION/r['path']
        title=r['title']
        info=r['notice']
        anchor='<a class="Web" target="_blank" rel="noopener noreferrer" href="'+r['url']+'">'+info+'</a>'
        for path in [p]+([EDITION/'chapters'/p.name] if r['code']=='BC' else []):
            s=read(path).decode()
            _,fragment,_=locate(path,r,lambda _:parse_chapter(s))
            prior=visible(fragment)
            if k=='2980':
                changed=once(fragment,'<div>A covered room,','<div class="EdNote">'+anchor+'</div><div>A covered room,')
                new=info+' \n '+old
            else:
                require(digest(prior.encode())==load(BASELINE)['web'][k],k+' publication')
                first,last=NOTE.findall(fragment)
                require(visible(first).startswith(LABEL+' this section has been amended') and
                        visible(last).startswith(LABEL+' For related unconsolidated provisions'),k)
                changed=once(once(fragment,first,'<div class="EdNote">'+anchor+'</div>'),last,'')
                new=once(old,visible(first),info)
                new=once(new,visible(last),'').rstrip()
            require(PROTECTED.findall(changed)==PROTECTED.findall(fragment),k)
            require(norm(new)==visible(changed),k+' amendment body')
            out[path]=once(s,fragment,changed).encode()
        web[k]=visible(changed)
        prepared=PACK/f'sections/{k}.json'
        if prepared.exists():
            obj=json.loads(read(prepared))
            block,=obj['blocks']
            block['html']=once(once(block['html'],first,'<div class="EdNote">'+anchor+'</div>'),last,'')
            block['plainText']=new
            out[prepared]=encode(obj)
        draft=PACK/f"chapters/{r['chapterID']}.json"
        obj=json.loads(read(draft))
        head,sep,tail=obj['rawDraftText'].partition(title)
        require(sep and title not in tail,k+' draft')
        if k=='2980':
            tail='\n\n'+info+tail
        else:
            for el,replacement in [(first,info),(last,'')]:
                line=visible(el).replace(' .','.')
                start=tail.index(line)
                tail=tail[:start]+replacement+tail[start+len(line):]
        obj['rawDraftText']=head+sep+tail
        out[draft]=encode(obj)
        postings(index,k,old+' '+title,new+' '+title)
        texts[k]=new

def reconcile(get,files,texts,web):
    out={}
    def read(p):
        if p in out:return out[p]
        if p in files:return files[p]
        return get(p)
    cat=PACK/'chapterCatalog.json'
    catalog=json.loads(read(cat))
    manifest=PACK/'manifest.json'
    inventory=json.loads(read(manifest))
    bundle=EDITION/'bundle.json'
    require(json.loads(read(bundle))['nextSectionID']==25655,'section allocator')
    out[bundle]=read(bundle).replace(b'"nextSectionID" : 25655',b'"nextSectionID" : 25657')
    require(json.loads(out[bundle])['nextSectionID']==25657,'allocator write')
    ip=PACK/'searchIndex.json'
    ix=json.loads(read(ip))
    index=ix['tokens']
    for ch,num,oldids,sequence in [
        (74,1,['25655','8899','8900'],['8899','8900','25655']),
        (76,3,['9657','25656','9658'],['25656','9657','9658'])]:
        path=EDITION/f'code-sections/general-administrative-provisions/chapters/Chapter {num}.html'
        draft=PACK/f'chapters/{ch}.json'
        obj=json.loads(read(draft))
        raw=obj['rawDraftText']
        source=read(path).decode()
        nums={'25655':'28-103.40','8899':'28-103.38','8900':'28-103.39',
              '9657':'28-312.7','25656':'28-312.6','9658':'28-312.8'}
        original={'25655':'28-103.38','8899':'28-103.38_2','8900':'28-103.39',
                  '9657':'28-312.6','25656':'28-312.6_2','9658':'28-312.7'}
        starts=[source.rindex('<div><span depth=',0,source.index('<h6><a name="JD_'+original[k]+'"')) for k in oldids]
        starts.append(source.index('<div><span depth=',starts[-1]+1))
        heads=[visible(source[a:b].split('<h6>')[1].split('</h6>')[0]) for a,b in zip(starts,starts[1:])]
        pos=[raw.index('#--- '+h) for h in heads]
        pos.append(raw.index('Article 104:' if ch==74 else 'Article 313:',pos[-1]))
        group,=[g for g in obj['groups'] if g['sections'] and any(str(i['id'])==oldids[1 if ch==74 else 0] for i in g['sections'])]
        chapter,=[j for j in catalog['chapters'] if j[0]==ch]
        sections=group['sections']
        compact,=[g[-1] for g in chapter[1] if any(str(i[0])==oldids[1 if ch==74 else 0] for i in g[-1])]
        current={str(v['id']):v for v in sections}
        blocks={};drafts={};meta={}
        for i,k in enumerate(oldids):
            chunk=source[starts[i]:starts[i+1]]
            line=raw[pos[i]:pos[i+1]]
            if k=='8900':
                blocks[k]=chunk;drafts[k]=line;meta[k]=current[k]
                continue
            number=nums[k];prior=original[k]
            oldnum=prior.split('_')[0]
            name=heads[i].removesuffix('*').replace(oldnum,number)
            def transform(s):
                if k=='9658':return s.replace(oldnum,number)
                s=s.replace(prior,number)
                if prior!=oldnum:s=s.replace('§ '+oldnum,'§ '+number).replace('&#167; '+oldnum,'&#167; '+number)
                return s
            elements=NOTE.findall(chunk)
            require(len(elements)=={'8899':1,'25655':1,'9657':2,'25656':2,'9658':0}[k],k)
            for el in elements:
                require(LABEL in visible(el) and not PROTECTED.search(el),k)
                chunk=chunk.replace(el,'',1)
            require(len([l for l in line.splitlines() if LABEL in l])==len(elements),k)
            line=''.join(l for l in line.splitlines(True) if LABEL not in l)
            chunk=transform(chunk).replace('.*</h6>','.</h6>')
            line=transform(line).replace('.*\n','.\n')
            require(visible(chunk.split('<h6>')[1].split('</h6>')[0])==name and line.startswith('#--- '+name),k)
            blocks[k]=chunk
            drafts[k]=line
            meta[k]=dict(id=int(k),kind='title',sectionNumber=number,title=name)
            p=PACK/f'sections/{k}.json'
            if k in NEW:
                body=chunk.split('</h6>')[1].rstrip()
                section=dict(schemaVersion=2,sectionID=int(k),chapterID=ch,chapterNumber=str(num),sectionNumber=number,title=name,sourceHTMLPath=str(path.relative_to(EDITION)))
                block=dict(kind='html',html=body,plainText=visible(body),id=k+'-html-1')
                section['blocks']=[block]
                old=''
            else:
                section=json.loads(read(p));block,=section['blocks']
                old=texts[k]+' '+current[k]['title']
                require(block['plainText']==texts[k] and block['html'] in source,k)
                block['html']=transform(NOTE.sub('',block['html']))
                if k!='9658':require(block['html'] in chunk,k)
                block['plainText']=visible(block['html'])
                if 'title' in section:section.update(title=name,sectionNumber=number)
            out[p]=encode(section)
            postings(index,k,old,block['plainText']+' '+name)
            texts[k]=block['plainText']
            if k not in NEW:web[k]=texts[k]
        obj['rawDraftText']=raw[:pos[0]]+''.join(drafts[k] for k in sequence)+raw[pos[-1]:]
        out[path]=(source[:starts[0]]+''.join(blocks[k] for k in sequence)+source[starts[-1]:]).encode()
        for items,ident,pack in [(sections,lambda j:str(j['id']),lambda j:j),
                                 (compact,lambda j:str(j[0]),lambda j:[j['id'],j['sectionNumber'],j['title'],j['kind']])]:
            keys=[ident(v) for v in items]
            first=keys.index(next(k for k in oldids if k not in NEW))
            require(keys[first:first+2]==[k for k in oldids if k not in NEW],'original order')
            items[first:first+2]=[pack(meta[k]) for k in sequence]
        row,=[j for j in inventory['chapters'] if j['chapterID']==ch]
        for field in ('sectionCount','blockCount','preparedSectionCount'):row[field]+=1
        out[draft]=encode(obj)
    tables(read,out,texts,web,index)
    figures(read,out,texts,web,index)
    amendments(read,out,texts,web,index)
    out[cat]=encode(catalog)
    out[manifest]=encode(inventory)
    out[ip]=json.dumps(ix,ensure_ascii=False,separators=(',',':')).encode()+(b'\n' if read(ip).endswith(b'\n') else b'')
    from equations_18 import correction, IMAGE
    out.update(correction(read,IMAGE.read_bytes()))
    from appendix_refs import repair
    out.update(repair(read))
    from queens_sheets import BEFORE, transpose
    out.update({p: transpose(p, read(p)) for p in BEFORE})
    texts['4118']=once(texts['4118'],'0.21 (Equation 18-3)','0.021 (Equation 18-3)')
    return out

if __name__=='__main__':
    proc,get=originals()
    try:
        files,texts,web=replay(get)
        files.update(apply_official(get,files,texts,web))
        out=reconcile(get,files,texts,web)
        require(sys.argv[1:] in ([],['--apply']),'arguments')
        for p,b in out.items():
            from equations_18 import IMAGE
            if p.stem in NEW or p==IMAGE:
                require(not p.exists() or p.read_bytes()==b,str(p))
            else:require(p.read_bytes() in (b,files[p] if p in files else get(p)),str(p))
        if sys.argv[1:]:
            for p,b in out.items():p.write_bytes(b)
        print(len(out),'verified outputs')
    finally:
        proc.stdin.close();proc.wait();proc.stdout.close()

