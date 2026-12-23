"""Review the frozen 202 holds. Never write to the corpus or create deletion ranges."""
from collections import Counter
import csv
import io
import re
import sys

from editorial_baseline import BASELINE, PACK, REVIEW, WEB, digest, require
from editorial_chapter_review import DRAWER, FOLDERS, HEADING, chapter, norm, visible
from editorial_cleanup import LABEL, LAW, LINK, MARKER, PREFIX, SPAN, SPECIAL, linked, sequence
from editorial_phase_one import EDITION, load
from editorial_second_review import parity

REPORT = REVIEW / 'editorial-phase-two.tsv'
EMPTY = '<span style="display: none;"></span>'


def heading_key(title):
    return re.sub(r'^section (bc|mc) ', 'section ', norm(title).lower()).replace(' .', '.')


def locate(path, doc, read_chapter=chapter):
    text, index = read_chapter(path)
    title = norm(doc['title'])
    matches = [(h,a,b) for h, positions in index.items() for a,b in positions
               if heading_key(h) == heading_key(title)]
    if len(matches) != 1:
        return None
    heading, start, end = matches[0]
    following = HEADING.match(text, end)
    return heading, text[start:end], visible(following[1]) if following else ''


def isolate(region, web, native, following):
    """Require independent agreement on a single, entirely editorial element."""
    if region.count(SPAN) != 1 or len(MARKER.findall(region)) != 1:
        return 'Check annotation boundaries', None
    left, _, tail = region.partition(SPAN)
    drawer = DRAWER.search(left)
    note, close, right = tail.partition('</div>')
    if not drawer or not close or visible(right):
        return 'Inspect adjacent markup', None
    hidden = note.startswith(EMPTY)
    canonical = note.removeprefix(EMPTY).rstrip().replace('<link ', '<Link ').replace('</link>', '</Link>')
    canonical = canonical.replace(LABEL+' </span>',LABEL+'</span> ')
    laws = LAW.findall(canonical)
    targets = re.findall(re.escape(LINK)+r'([0-9]+)',canonical)
    if not laws or len(laws)!=len(targets):
        return 'Check link count', None
    markup = sequence([linked(law, ref) for law, ref in zip(laws, targets)], '')
    expected = PREFIX.replace(LABEL,LABEL+'</span>') + markup
    dot = canonical.endswith('.')
    if canonical != expected + ('.' if dot else '&#160;'):
        return 'Check note syntax', None
    plain = PREFIX + sequence(['L.L. '+law for law in laws], ' ') + (' .' if dot else '')
    if SPECIAL.search(region):
        return 'Technical markup in section', None
    if not visible(left):
        return 'No independent body', None
    relation = []
    for content in (web, native):
        before, matched, after = content.partition(plain)
        if not matched or len(MARKER.findall(content)) != 1 or norm(before)!=visible(left):
            return 'Reconcile chapter and record text', None
        if after.strip() and (not following or norm(after)!=following):
            return 'Check text after citation', None
        relation.append(bool(after.strip()))
        require(before+plain+after==content, 'Text reconstruction')
    element = SPAN+note+close
    require(left+element+right==region and not SPECIAL.search(element), 'Unsafe boundary')
    if any(relation):
        detail = 'Following heading in '+('both records' if all(relation) else 'native search' if relation[1] else 'web')
    elif hidden:
        detail = 'Empty hidden label span'
    elif not dot:
        detail = 'Ends with nonbreaking space'
    elif not following:
        detail = 'Document closing tags outside note'
    else:
        detail = 'Separate terminal reference'
    return detail, (drawer[1],laws,targets,relation,hidden,dot)


def build():
    # The phase-two queue describes the state after Phase 1. Reconstruct it
    # from pinned source blobs even after the accepted second-pass edits.
    from editorial_phase_one import originals, reconstruct
    from editorial_chapter_review import parse_chapter
    from functools import lru_cache
    import json
    proc, get = originals()
    try:
        outputs, texts, _ = reconstruct(get)
        def prior_bytes(p):
            return outputs[p] if p in outputs else get(p)
        @lru_cache(None)
        def prior_chapter(p):
            return parse_chapter(prior_bytes(p).decode())
        return snapshot(texts, prior_chapter, lambda p:json.loads(prior_bytes(p)))
    finally:
        proc.stdin.close()
        proc.wait()
        proc.stdout.close()


def snapshot(texts, prior_chapter, prior_json):
    with (REVIEW/'editorial-remaining.tsv').open() as f:
        prior = list(csv.DictReader(f,delimiter='\t'))
    ids = {r['Record'] for r in prior}
    applied = set(load(REVIEW/'editorial-applied.json'))
    baseline = load(BASELINE)['web']
    from editorial_official import historical
    official=load(REVIEW/'official-fixes.json')
    from editorial_punctuation import approvals, historical_web, seven
    punctuation = {**approvals(), **seven(), **load(REVIEW/"final-technical.json")}
    require(len(ids)==len(prior)==202 and ids==set(baseline)-applied, 'Hold partition')
    docs = {}
    for part in load(WEB/'manifest.json')['parts']:
        if part['kind']!='documents':
            continue
        for d in load(WEB/part['path'].split('/')[-1]):
            key = str(d['id'])
            if key in ids and '2022-construction-codes/' in d.get('codeVersion',''):
                if key in ('8899','9657','9658'):
                    ch=74 if key=='8899' else 76
                    old,=[item for group in prior_json(PACK/f'chapters/{ch}.json')['groups']
                          for item in group['sections'] if str(item['id'])==key]
                    d.update(title=old['title'],sectionNumber=old['sectionNumber'])
                if key in ('3727','5280'):
                    num=17 if key=='3727' else 26
                    path=EDITION/f'code-sections/building-code/chapters/{num}.html'
                    d['plainText']=visible(locate(path,d,prior_chapter)[1])
                if key in official:
                    old=official[key]
                    d.update(title=old['title'],sectionNumber=old['section'],plainText=historical(key,texts[key],old))
                if key in punctuation:
                    d['plainText']=historical_web(key,texts[key],punctuation[key])
                if digest(d['plainText'].encode())!=baseline[key]:
                    # Only use a projection that exactly reproduces the baseline digest.
                    native = texts[key]
                    flat = norm(native)
                    candidates = [native, flat, flat.rsplit(' Section ',1)[0]]
                    # BC 2502.1 and FGC 605.3 each include two following
                    # section headings in the original native projection.
                    if key in ('5165','8647'):
                        candidates.append(flat.partition(' . Section ')[0]+' .')
                    d['plainText'] = next((x for x in candidates if digest(x.encode())==baseline[key]),'')
                require(key not in docs and digest(d['plainText'].encode())==baseline[key],key)
                docs[key]=d
    require(set(docs)==ids,'Incomplete web coverage')
    counts = Counter()
    draft_locations = set()
    out = io.StringIO()
    writer = csv.writer(out,delimiter='\t',lineterminator='\n')
    writer.writerow(['Code','Section','Record','Disposition','Evidence','Source chapter',
                     'Heading match','Search vs web','Technical tags','Note count','Prior finding','Next action'])
    for row in prior:
        key,code = row['Record'],row['Code']
        doc = docs[key]
        require((doc['sectionNumber'],doc['codePrefix'])==(row['Section'],code),key)
        native = texts[key]
        web = doc['plainText']
        require(parity(native,web)==row['Search vs web'], key)
        number = re.sub('^K[123]$','K',doc['sourceChapterNumber'])
        name = ('' if code=='BC' else 'Chapter ')+number+'.html'
        path = EDITION/'code-sections'/FOLDERS[code]/'chapters'/name
        match = locate(path,doc,prior_chapter)
        status,detail,heading,technical = 'Hold','Heading mismatch','unresolved','unknown'
        action = row['Next action']
        substantive = row['First pass']=='mixed or substantive annotation'
        if match:
            title,region,following = match
            heading = 'exact' if title==norm(doc['title']) else 'normalized'
            technical = ', '.join(sorted(set(SPECIAL.findall(region)))) or 'none'
            detail, evidence = isolate(region,web,native,following)
            if evidence and code=='BC':
                mirror = locate(EDITION/'chapters'/name,doc,prior_chapter)
                if not mirror or isolate(mirror[1],web,native,mirror[2])[1]!=evidence:
                    detail,evidence = 'Mirror disagreement',None
            prepared = PACK/'sections'/(key+'.json')
            if evidence and prepared.exists():
                blocks=prior_json(prepared)['blocks']
                fragment = (blocks[0].get('html') or '') if len(blocks)==1 else ''
                element = SPAN+region.split(SPAN)[1].split('</div>')[0]+'</div>'
                if (not fragment or SPECIAL.search(fragment) or fragment.lower().count(element.lower())!=1
                        or blocks[0]['plainText']!=web):
                    detail,evidence = 'Check prepared section separately',None
            if evidence and not substantive and heading=='exact' and row['Note count']=='1':
                raw = prior_json(PACK/'chapters'/(str(doc['chapterID'])+'.json'))['rawDraftText']
                i = raw.find(title)
                j = raw.find(PREFIX,i) if i>=0 else -1
                line = raw[j:].split('\n')[0].strip() if j>=0 else ''
                expected = PREFIX + sequence(['L.L. '+law for law in evidence[1]],'')
                if raw.count(title)!=1 or j<0 or line not in (expected,expected+'.'):
                    detail = 'Ambiguous chapter draft'
                    action = 'Trace title and complete law list in draft'
                elif '\n#' in raw[i:j]:
                    detail = 'Numbered clauses marked as headings'
                    action = 'Confirm clause nesting and preserve every subitem'
                else:
                    point = (doc['chapterID'],j)
                    require(point not in draft_locations, key)
                    draft_locations.add(point)
                    status = 'Isolated for later review'
                    action = 'Verify legislative relationship before any edit'
            elif heading!='exact' and not substantive:
                detail='Heading needs normalization to match'
        if substantive:
            status,detail = 'Substantive hold','Preserve entire record'
        elif row['Note count']!='1':
            status,detail = 'Multiple notes','Verify ownership of each reference separately'
        elif technical not in ('none','unknown') or row['First pass']=='protected markup':
            status,detail = 'Technical hold','Preserve complete technical block'
        elif key=='5606':
            status,detail = 'Structural hold','Removing the note would empty the record'
        if key in ('9969','5165','8647'):
            detail = 'Two following headings including a reserved heading'
            action = 'Preserve both headings and verify navigation targets'
        if key=='10041':
            detail = 'Split word in source heading'
            action = 'Compare the Restriction heading and preserve Article 423'
        if key=='2839':
            detail = 'Catalog heading has a leading hyphen'
            action = 'Determine whether the hyphen marks a nested item'
        if key in ('358','413'):
            detail = 'EVSE text differs at apostrophe'
            action = 'Compare punctuation separately from statutory wording'
        if status=='Technical hold':
            action = 'Keep all technical content and verify cell, image and footnote associations'
        if status=='Structural hold':
            action = 'Preserve the section placeholder and check child navigation'
        counts[status]+=1
        writer.writerow([code,row['Section'],key,status,detail,path.relative_to(EDITION),
                         heading,row['Search vs web'],technical,row['Note count'],row['Finding'],action])
    print(counts)
    return out.getvalue()


if __name__=='__main__':
    result=build()
    if sys.argv[1:]==['--record']:
        with REPORT.open('x') as f:
            f.write(result)
    else:
        require(not sys.argv[1:] and REPORT.read_bytes()==result.encode(),'Review mismatch')
