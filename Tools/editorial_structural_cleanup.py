"""Reproduce verified structural edits by unique drawer, including pairs with identical labels."""
from collections import defaultdict
import csv
import json
import re
import sys

from editorial_baseline import BASELINE, PACK, REVIEW, digest, require
from editorial_phase_one import EDITION, load, originals, reconstruct, replace_once, strip_ranges
from editorial_legislative_cleanup import revise
from editorial_structure_review import parse_note, match_heading
from editorial_chapter_review import verify_ranges, norm, HEADING
from editorial_cleanup import PREFIX, SPAN, MARKER, sequence


def previous(get):
    files,texts,web=reconstruct(get)
    files.update(revise(get,files,texts,web))
    files.update(revise(get,files,texts,web,technical=True))
    return files,texts,web


def decisions():
    records=load(REVIEW/'structural-legislation.json')
    with (REVIEW/'structural-review.tsv').open() as f:
        selected={r['Record'] for r in csv.DictReader(f,delimiter='\t')
                  if r['Outcome'].startswith(('Isolated','Hold for separate'))}
    require(set(records)==selected and len(selected)==20,'Unexpected approval set')
    with (REVIEW/'structural-annotations.tsv').open() as f:
        frozen={r['Source drawer']:r for r in csv.DictReader(f,delimiter='\t') if r['Record'] in selected}
    with (REVIEW/'structural-legislation.tsv').open() as f:
        citations=list(csv.DictReader(f,delimiter='\t'))
    evidence={(r['Record'],r['Source ID'],r['Law'],r['Enactment']) for r in citations}
    checked=set()
    seen=set()
    for k,r in records.items():
        for i,n in enumerate(r['notes'],1):
            drawer=n['drawer']
            m=frozen[drawer]
            require(drawer not in seen and (k,str(i),n['context'],n['sha'])==
                    (m['Record'],m['Occurrence'],m['Position in chapter'],m['Source note SHA256']),k)
            seen.add(drawer)
            require(list(n['references'])==m['Laws to check'].split(', '),k)
            checked.update((k,drawer,l,url) for l,url in n['references'].items())
    require(len(seen)==29 and len(checked)==34 and checked==evidence,'Incomplete legislative coverage')
    return records


def html_ranges(text,notes,primary):
    ranges=[]
    for n in notes:
        anchor='<div id="rid-'+n['drawer']+'"'
        require(text.count(anchor)==1,anchor)
        pos=text.index(anchor)
        start=text.index(SPAN,pos)
        drawer,laws,targets,element=parse_note(text[pos:])
        require(drawer==n['drawer'] and laws==list(n['references']),anchor)
        if primary:
            require(digest(element.encode())==n['sha'],anchor)
        require(not ranges or start>ranges[-1][0],anchor)
        ranges.append((start,element))
    return ranges


def remove_plain(text,notes):
    require(len(MARKER.findall(text))==len(notes),'Annotation count')
    edits=[]
    for m,n in zip(re.finditer(re.escape(PREFIX),text),notes):
        value=PREFIX+sequence(['L.L. '+law for law in n['references']],' ')+' .'
        a=m.start()
        b=a+len(value)
        require(text[a:b]==value,'Citation mismatch')
        if text[:a].endswith('\n\n '):
            a-=3
            if text[b:].startswith(' '):
                b+=1
        elif a and text[a-1]==' ':
            a-=1
        edits.append((a,text[a:b]))
    require(len(edits)==len(notes),'Unmatched note')
    return strip_ranges(text,edits).rstrip()


def structural(get,files,texts,web,*,extra=None,web_snapshot=None):
    records=decisions() if extra is None else extra
    frozen=load(BASELINE)['web']
    require(not records.keys() & web.keys(),'Overlapping edits')
    def prior(p):
        return files[p] if p in files else get(p)
    output={}
    edits=defaultdict(list)
    drafts=defaultdict(list)
    postings=PACK/'searchIndex.json'
    load_index=json.loads(prior(postings))
    tokens=load_index['tokens']
    for k,r in records.items():
        notes=r['notes']
        path=EDITION/r['path']
        for p in [path]+([EDITION/'chapters'/path.name] if r['code']=='BC' else []):
            text=prior(p).decode()
            ranges=html_ranges(text,notes,p==path)
            if k in ('6863','25653'):
                from editorial_chapter_review import visible
                heading, = [h for h in HEADING.finditer(text) if visible(h[1])==r['draftTitle']]
            else:
                heading=match_heading(text,r['section'])
            require(heading.end()<=ranges[0][0],k)
            for i,(start,_) in enumerate(ranges):
                between=text[heading.end() if not i else ranges[i-1][0]:start]
                attached=[h for h in HEADING.finditer(between)]
                if i and r['code']=='AC':
                    from editorial_chapter_review import visible
                    require(len(attached)==1 and visible(attached[0][1])==notes[i]['context'],k)
                else:
                    require(not attached,k)
            edits[p].extend(ranges)
        prepared=PACK/'sections'/(k+'.json')
        native=texts[k]
        require(digest(native.encode())==r['nativeSHA'],k)
        texts[k]=remove_plain(native,notes)
        if k=='11909':
            data=prior(prepared)
            obj=json.loads(data)
            block,=obj['blocks']
            require(block['html'] is None and block['plainText']==native,k)
            block['plainText']=texts[k]
            output[prepared]=replace_once(data,native,texts[k])
            require(json.loads(output[prepared])==obj,k)
            plain=web_snapshot[k]
            web[k]=remove_plain(plain,notes)
        elif prepared.exists():
            data=prior(prepared)
            obj=json.loads(data)
            block=obj['blocks'][0]
            plain=block['plainText']
            old=block['html']
            new=strip_ranges(old,html_ranges(old,notes,False))
            web[k]=remove_plain(plain,notes)
            output[prepared]=replace_once(replace_once(data,old,new),plain,web[k])
            block.update(html=new,plainText=web[k])
            require(json.loads(output[prepared])==obj,k)
        else:
            require(len(notes)==1,k)
            plain=norm(native) if web_snapshot is None else web_snapshot[k]
            if digest(plain.encode())!=frozen[k]:
                pos=plain.index(PREFIX)
                plain=plain[:pos]+plain[pos:].split(' Section ')[0]
            web[k]=remove_plain(plain,notes)
        require(digest(plain.encode())==frozen[k]==r['webSHA'],k)
        draft=PACK/'chapters'/f"{r['chapter']}.json"
        body=json.loads(prior(draft))['rawDraftText']
        title=r.get('draftTitle',r['title'])
        require(body.count(title)==1,k)
        cursor=body.index(title)
        for i,n in enumerate(notes):
            j=body.index(PREFIX,cursor)
            line=body[j:].split('\n')[0]
            require(line==PREFIX+sequence(['L.L. '+law for law in n['references']],'')+'.',k)
            if i or k in ('7663','7690'):
                require(n['context'] in body[cursor:j],k+' draft context')
            drafts[draft].append((j,line))
            cursor=j+len(line)
        def words(s):
            return set(re.findall(r'[\w.-]{2,}',s.lower()))
        for term in words(native)-words(texts[k]+' '+r['title']):
            if int(k) in tokens.get(term,[]):
                tokens[term].remove(int(k))
                if not tokens[term]:
                    del tokens[term]
    for p,ranges in edits.items():
        s=prior(p).decode()
        verify_ranges(s,[dict(start=a,length=len(v),removed=digest(v.encode())) for a,v in ranges],empty_label_span=True)
        after=strip_ranges(s,ranges)
        require([h[0] for h in HEADING.finditer(s)]==[h[0] for h in HEADING.finditer(after)],str(p))
        output[p]=after.encode()
    for p,ranges in drafts.items():
        data=prior(p)
        obj=json.loads(data)
        original=obj['rawDraftText']
        revised=strip_ranges(original,ranges)
        obj['rawDraftText']=revised
        output[p]=replace_once(data,original,revised)
        require(json.loads(output[p])==obj,str(p))
    output[postings]=json.dumps(load_index,ensure_ascii=False,separators=(',',':')).encode()+(b'\n' if prior(postings).endswith(b'\n') else b'')
    print('Structural review:' if extra is None else ('Final technical review:' if '601' in records else 'Hierarchy review:' if '10050' in records else 'Punctuation review:'),len(records),'records,',sum(map(len,drafts.values())),'notes,',len(edits),'HTML files')
    return output


if __name__=='__main__':
    proc,get=originals()
    try:
        files,texts,web=previous(get)
        output=structural(get,files,texts,web)
        if sys.argv[1:]==['--apply']:
            for p in output:
                require(p.read_bytes()==(files[p] if p in files else get(p)),str(p))
            for p,b in output.items():
                p.write_bytes(b)
        else:
            for p,b in output.items():
                require(p.read_bytes()==b,str(p))
    finally:
        proc.stdin.close()
        proc.wait()
        proc.stdout.close()
