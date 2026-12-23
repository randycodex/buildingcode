"""Reconstruct the exact phase-one edits from pinned Git blobs and verify local output."""
import csv
import json
import re
import subprocess
import sys
from collections import defaultdict
from functools import lru_cache

from editorial_baseline import BASE, BASELINE, LIB, PACK, REVIEW, ROOT, WEB, digest, require
from editorial_cleanup import PREFIX, LAW, SPECIAL, SPAN, DELTA, apply
from editorial_chapter_review import DRAWER, verify_ranges
from editorial_second_review import SECOND

EDITION = PACK.parent
CHAPTERS = REVIEW/'editorial-chapter-candidate.json'


def load(path):
    return json.loads(path.read_bytes())


def originals():
    stream = subprocess.Popen(['git','cat-file','--batch'], cwd=ROOT,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    @lru_cache(None)
    def get(p):
        stream.stdin.write(f'{BASE}:{p.relative_to(ROOT)}\n'.encode())
        stream.stdin.flush()
        header = stream.stdout.readline().split()
        require(header[1] == b'blob', str(p))
        data = stream.stdout.read(int(header[2]))
        require(stream.stdout.read(1) == b'\n', 'Git read failed')
        return data
    return stream, get


def replace_once(data, old, new):
    for escape in (False, True):
        def encode(s):
            string = json.dumps(s, ensure_ascii=False)[1:-1]
            return (string.replace('/', r'\/') if escape else string).encode()
        if data.count(encode(old)) == 1:
            return data.replace(encode(old), encode(new))
    raise ValueError('Could not match JSON string uniquely')


def strip_ranges(s, edits):
    for start, value in sorted(edits, reverse=True):
        require(s.startswith(value,start), 'Overlapping or mismatched edit')
        s = s[:start]+s[start+len(value):]
    return s


def reconstruct(get):
    meta = load(REVIEW/'editorial-applied.json')
    simple = {**load(DELTA), **load(SECOND)}
    third = load(CHAPTERS)['records']
    web = load(BASELINE)['web']
    with (REVIEW/'editorial-remaining.tsv').open() as f:
        holds = {r['Record'] for r in csv.DictReader(f, delimiter='\t')}
    require(len(meta)==928 and len(holds)==202 and set(meta)==set(web)-holds
            and set(meta)==simple.keys()|third.keys(), 'Candidate partition')
    index = json.loads(get(PACK/'searchTextIndex.json'))['sections']
    data = get(PACK/'searchText.utf8')
    texts = {k:data[a:a+n].decode() for k,(a,n) in index.items()}
    edits, drafts, output, web_after = defaultdict(list), defaultdict(list), {}, {}
    tokens = json.loads(get(PACK/'searchIndex.json'))['tokens']
    @lru_cache(None)
    def raw(path):
        return json.loads(get(path))['rawDraftText']
    @lru_cache(None)
    def markup(path):
        return get(path).decode()
    for key,(rel,ch,title,laws) in meta.items():
        text = texts[key]
        plain = text if key in simple else ' '.join(text.split())
        require(digest(plain.encode()) == web[key] and plain.count(PREFIX)==1, key)
        suffix = plain[plain.index(PREFIX):]
        require(text.endswith(suffix) and LAW.findall(suffix)==laws, key)
        body = plain[:-len(suffix)]
        web_after[key] = body
        texts[key] = text[:-len(suffix)]
        path = EDITION/rel
        if key in simple:
            r = simple[key]
            section = PACK/'sections'/f'{key}.json'
            original = get(section)
            obj = json.loads(original)
            block = obj['blocks'][0]
            old = block['html']
            newtext, newhtml = apply(dict(plainText=plain), obj, r)
            require(newtext==body and digest(newhtml.encode())==r['cleanHTML']
                    and digest(body.encode())==r['cleanText'], key)
            output[section] = replace_once(replace_once(original, old, newhtml), plain, body)
            block.update(html=newhtml, plainText=body)
            require(json.loads(output[section])==obj, key)
            start = r['htmlStart']
            note = old[start:start+r['htmlLength']]
            drawer = DRAWER.search(old[:start])
            for p in [path]+([EDITION/'chapters'/path.name] if '/building-code/' in rel else []):
                source = markup(p)
                marker = 'id="rid-'+drawer[1]+'"'
                require(source.count(marker)==1, key)
                pos = source.index(marker)
                a = source.index(SPAN,pos)
                require(a-pos<230 and source[a:a+len(note)].lower()==note.lower(), key)
                edits[p].append((a,source[a:a+len(note)]))
        else:
            r = third[key]
            require(digest(suffix.encode())==r['suffix'] and r['searchStart']==len(texts[key])
                    and r['webStart']==len(body) and rel in r['ranges'], key)
            for name,change in r['ranges'].items():
                p = EDITION/name
                a = change['start']
                note = markup(p)[a:a+change['length']]
                require(digest(note.encode())==change['removed'] and change['laws']==laws,key)
                edits[p].append((a,note))
        draft = PACK/'chapters'/f'{ch}.json'
        heading = 'Section BC 2613: Fiber-Reinforced Polymer' if key=='5341' else title
        source = raw(draft)
        require(source.count(heading)==1, key)
        j = source.index(PREFIX,source.index(heading))
        line = suffix.replace(' ,',',').replace(' .','.')
        require(source[j:].split('\n')[0]==line and source[j-2:j]=='\n\n', key)
        drafts[draft].append((j,line))
        # Remove postings only when the term no longer occurs in the body or headings.
        words = lambda s:set(re.findall(r'[\w.-]{2,}',s.lower()))
        for term in words(suffix)-words(body+' '+title):
            if term in tokens and int(key) in tokens[term]:
                tokens[term].remove(int(key))
                if not tokens[term]:
                    del tokens[term]
    for p, ranges in edits.items():
        source = markup(p)
        verify_ranges(source,[dict(start=a,length=len(v),removed=digest(v.encode())) for a,v in ranges])
        output[p] = strip_ranges(source,ranges).encode()
    for p, ranges in drafts.items():
        result = strip_ranges(raw(p), ranges)
        output[p] = replace_once(get(p),raw(p),result)
        obj = json.loads(get(p))
        obj['rawDraftText'] = result
        require(json.loads(output[p])==obj, str(p))
    obj = json.loads(get(PACK/'searchIndex.json'))
    obj['tokens'] = tokens
    output[PACK/'searchIndex.json'] = json.dumps(obj, ensure_ascii=False,separators=(',',':')).encode() + (b'\n' if get(PACK/'searchIndex.json').endswith(b'\n') else b'')
    print(len(meta),'records;',len(edits),'HTML files;',len(drafts),'drafts;',len(holds),'holds')
    return output,texts,web_after


if __name__ == '__main__':
    proc, get = originals()
    try:
        outputs, texts, expected = reconstruct(get)
        if sys.argv[1:]==['--apply']:
            for path in outputs:
                require(path.read_bytes()==get(path),str(path))
            for path,content in outputs.items():
                path.write_bytes(content)
        else:
            for path,content in outputs.items():
                require(path.read_bytes()==content,str(path))
    finally:
        proc.stdin.close()
        proc.wait()
