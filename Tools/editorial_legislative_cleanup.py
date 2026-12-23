"""Apply only adjudicated Phase 2 references, starting from the verified Phase 1 projection."""
import csv
import json
import re
import sys
from collections import defaultdict

from editorial_baseline import PACK, REVIEW, BASELINE, digest, require
from editorial_phase_one import EDITION, load, originals, reconstruct, replace_once, strip_ranges
from editorial_phase_two import isolate
from editorial_chapter_review import HEADING, visible, parse_chapter, norm, verify_ranges
from editorial_cleanup import PREFIX, SPAN, sequence


def revise(get, phase1, texts, web, *, technical=False):
    decisions = load(REVIEW/('technical-legislation.json' if technical else 'editorial-legislation.json'))
    frozen = load(BASELINE)['web']
    edits, drafts, out, parsed = defaultdict(list), defaultdict(list), {}, {}
    approved = {k for k,r in decisions.items() if r['decision']=='verified'}
    require(not approved.intersection(web), 'Duplicate approval')
    if technical:
        from editorial_technical_review import probe
        with (REVIEW/'technical-review.tsv').open() as f:
            reviewed = {r['Record']: r for r in csv.DictReader(f,delimiter='\t')
                        if r['Review outcome']=='Isolated pending legislation'}
        require(approved==set(reviewed) and len(approved)==24, 'Technical scope')
        with (REVIEW/'technical-legislation.tsv').open() as f:
            references = list(csv.DictReader(f,delimiter='\t'))
        require(len(references)==37 and
                {(r['Record'], r['Reference'], r['Enactment']) for r in references} ==
                {(k,l,v['source']) for k,d in decisions.items() for l,v in d['sources'].items()},
                'Legislation register mismatch')
    else:
        require(len(approved)==83 and decisions.keys()-approved=={'10','10171'}, 'Approval mismatch')

    def original(p):
        return phase1[p] if p in phase1 else get(p)

    postings = PACK/'searchIndex.json'
    index = json.loads(original(postings))
    for k in sorted(approved):
        r = decisions[k]
        native = texts[k]
        require(digest(native.encode())==r['nativeSHA'],k)
        prepared = PACK/'sections'/(k+'.json')
        raw = original(prepared) if prepared.exists() else None
        plain = json.loads(raw)['blocks'][0]['plainText'] if raw else norm(native)
        if digest(plain.encode())!=frozen[k]:
            plain = plain[:plain.index(PREFIX)]+plain[plain.index(PREFIX):].split(' Section ')[0]
        require(digest(plain.encode())==frozen[k]==r['webSHA'],k)
        primary = EDITION/r['path']
        paths = [primary]
        if r['code']=='BC':
            paths.append(EDITION/'chapters'/primary.name)
        for p in paths:
            if p not in parsed:
                parsed[p] = parse_chapter(original(p).decode())
            text, headings = parsed[p]
            require(len(headings[r['title']])==1,k)
            start,end = headings[r['title']][0]
            fragment = text[start:end]
            m = HEADING.match(text,end)
            following = visible(m[1]) if m else ''
            if technical:
                proof, note, left = probe(fragment)
                reason = 'technical note'
                require(visible(left)==norm(plain.partition(PREFIX)[0]) and norm(native)==norm(plain),k)
                if p==primary:
                    require(digest(fragment.encode())==reviewed[k]['Primary section SHA256'],k)
                    primary_proof = proof
                else:
                    require(proof==primary_proof,k)
            else:
                reason, proof = isolate(fragment,plain,native,following)
            require(proof and proof[0]==r['drawer'] and proof[1]==r['laws']
                    and set(r['sources'])==set(proof[1]),k+' '+reason)
            note = SPAN+fragment.split(SPAN)[1].split('</div>')[0]+'</div>'
            edits[p].append((start+fragment.index(SPAN),note))
            if p==primary:
                element = note
                reference = PREFIX+sequence(['L.L. '+law for law in proof[1]],' ')+(' .' if technical or proof[-1] else '')
        def without(s, position):
            require(s.count(reference)==1 and s.index(reference)==position,k)
            left,right=s.split(reference)
            require(left.strip() and (not technical or not right),k)
            # The native resolver joins paragraph blocks with two newlines.
            # Retain the previous block's own whitespace, never the note's.
            if left.endswith('\n\n ') and right.startswith((' \n\n Section ', '\n\n Section ')):
                return left[:-3]+right.lstrip(' ')
            return left.rstrip()+right
        texts[k] = without(native,r['searchStart'])
        web[k] = without(plain,r['webStart'])
        if raw:
            obj = json.loads(raw)
            block = obj['blocks'][0]
            old = block['html']
            if technical:
                require(probe(old)[0]==primary_proof and old.count(element)==1,k)
            require(old.lower().count(element.lower())==1,k)
            i=old.lower().index(element.lower())
            cleaned=old[:i]+old[i+len(element):]
            require(old[i:i+len(element)].lower()==element.lower(),k)
            block.update(html=cleaned,plainText=web[k])
            out[prepared]=replace_once(replace_once(raw,old,cleaned),plain,web[k])
            require(json.loads(out[prepared])==obj,k)
        draft=PACK/'chapters'/f"{r['chapter']}.json"
        body=json.loads(original(draft))['rawDraftText']
        require(body.count(r['title'])==1,k)
        i=body.index(r['title'])
        j=body.index(PREFIX,i)
        line=body[j:].split('\n')[0]
        require('\n#' not in body[i:j] and line.strip()==reference.replace(' ,',',').replace(' .','.'),k)
        drafts[draft].append((j,line))
        def tokens(s):
            return set(re.findall(r'[\w.-]{2,}',s.lower()))
        for term in tokens(reference)-tokens(texts[k]+' '+r['title']):
            values=index['tokens'].get(term,[])
            if int(k) in values:
                values.remove(int(k))
                if not values:
                    del index['tokens'][term]
    for p,ranges in edits.items():
        text=parsed[p][0]
        verify_ranges(text,[dict(start=i,length=len(v),removed=digest(v.encode())) for i,v in ranges], empty_label_span=True)
        out[p]=strip_ranges(text,ranges).encode()
    for p,ranges in drafts.items():
        obj=json.loads(original(p))
        before=obj['rawDraftText']
        after=strip_ranges(before,ranges)
        obj['rawDraftText']=after
        out[p]=replace_once(original(p),before,after)
        require(json.loads(out[p])==obj,str(p))
    out[postings]=json.dumps(index,ensure_ascii=False,separators=(',',':')).encode()+(b'\n' if original(postings).endswith(b'\n') else b'')
    print('Technical review:' if technical else 'Phase 2:',len(approved),'verified records,',len(edits),'HTML files,',len(drafts),'drafts')
    return out


if __name__=='__main__':
    proc,get=originals()
    try:
        phase1,texts,web=reconstruct(get)
        phase1.update(revise(get,phase1,texts,web))
        outputs=revise(get,phase1,texts,web,technical=True)
        if sys.argv[1:]==['--apply']:
            for path in outputs:
                require(path.read_bytes()==(phase1[path] if path in phase1 else get(path)),str(path))
            for path,content in outputs.items():
                path.write_bytes(content)
        else:
            for path,content in outputs.items():
                require(path.read_bytes()==content,str(path))
    finally:
        proc.stdin.close()
        proc.wait()
