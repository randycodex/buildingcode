"""Review the first-pass holds. Writes review artifacts only with --stage."""
from collections import Counter
import csv
import html
import io
import json
import re
import sys

from editorial_baseline import PACK, REVIEW, digest, documents, require
from editorial_cleanup import (DELTA, INTRO, LABEL, MARKER, PREFIX, QUEUE, SPAN,
                               SPECIAL, apply, build, classify)

SECOND = REVIEW / 'editorial-second-candidate.json'
REPORT = REVIEW / 'editorial-second-review.tsv'
SUBSTANTIVE = REVIEW / 'editorial-substantive.tsv'
VARIANT = SPAN + LABEL + ' </span>' + INTRO
STANDARD = SPAN + LABEL + '</span> ' + INTRO


def variant(doc, search, section):
    """Recognize one space inside the bold label, without altering the source."""
    if not section or len(section['blocks']) != 1:
        return None
    block = section['blocks'][0]
    original = block.get('html') or ''
    if original.count(VARIANT) != 1 or SPECIAL.search(original):
        return None
    shadow = original.replace(VARIANT, STANDARD)
    result = classify(doc, search, {'blocks': [dict(block, html=shadow)]})
    if isinstance(result, str):
        return None
    start = result['htmlStart']
    end = start + result['htmlLength']
    require(original.startswith(VARIANT, start) and original[end:] == shadow[end:], 'Offset drift')
    result['before'] = digest(original.encode())
    body, cleaned = apply(doc, section, result)
    require(cleaned == original[:start] + original[end:] and
            cleaned == shadow[:start] + shadow[end:] and
            body + doc['plainText'][result['plainStart']:] == search, 'Unexpected difference')
    result.update(cleanHTML=digest(cleaned.encode()), cleanText=digest(body.encode()))
    return result


def parity(a, b):
    # Diagnostic only. Normalized text is never used to approve a candidate.
    if a == b:
        return 'exact'
    a, b = (' '.join(x.split()) for x in (a, b))
    if a == b:
        return 'whitespace'
    a, b = (x.replace('—', '-').replace('–', '-') for x in (a, b))
    if a == b:
        return 'dash and spacing'
    if html.unescape(a) == html.unescape(b):
        return 'entities or typography'
    if a.startswith(b + ' Section '):
        return 'search has following section heading'
    if b.startswith(a + ' Section '):
        return 'web has following section heading'
    return 'manual comparison'


def review():
    for p, data in build().items():
        require(p.read_bytes() == data.encode(), f'First pass changed: {p}')
    docs = documents()
    with QUEUE.open() as f:
        holds = list(csv.reader(f, delimiter='\t'))[1:]
    with SUBSTANTIVE.open() as f:
        notes = {r['Record']: r for r in csv.DictReader(f, delimiter='\t')}
    expected = {k for _, _, k, reason in holds if reason.startswith('mixed')}
    require(set(notes) == expected and len(expected) == 34, 'Substantive review incomplete')
    first = set(json.loads(DELTA.read_bytes()))
    require(len(holds) == len({r[2] for r in holds}) == 525 and
            {r[2] for r in holds} == set(docs) - first, 'Incomplete partition')
    index = json.loads((PACK / 'searchTextIndex.json').read_bytes())['sections']
    data = (PACK / 'searchText.utf8').read_bytes()
    output = io.StringIO()
    writer = csv.writer(output, delimiter='\t', lineterminator='\n')
    writer.writerow(['Code','Section','Record','Status','First pass','Search vs web',
                     'Note count','Finding','Next action'])
    changes = {}
    counts = Counter()
    for code, number, key, reason in sorted(holds, key=lambda r: r[2] not in notes):
        doc = docs[key]
        text = doc['plainText']
        offset, size = index[key]
        search = data[offset:offset+size].decode()
        comparison = parity(search, text)
        path = PACK / 'sections' / (key + '.json')
        section = json.loads(path.read_bytes()) if path.exists() else None
        if key in notes:
            row = notes[key]
            require((row['Code'], row['Section']) == (code, number), key)
            finding, action = row['Finding'], row['Next action']
        elif reason == 'nonstandard note or link':
            candidate = variant(doc, search, section)
            if candidate:
                changes[key] = candidate
                finding, action = 'Label space inside span', 'Verify legislation before publication'
            elif key in ('8900', '9011'):
                finding, action = 'Hidden span inside label', 'Check hidden markup and rendering'
            else:
                finding, action = 'Document closing tags after note', 'Check full chapter boundary'
        elif reason == 'no standalone prepared section':
            finding, action = 'No isolated HTML block', 'Locate chapter source and verify section boundaries'
        elif reason == 'protected markup':
            finding = 'Protected ' + SPECIAL.search(section['blocks'][0]['html']).group().strip('<')
            action = 'Compare entire block and preserve all technical markup'
        elif reason == 'multiple or missing annotations':
            finding, action = 'Repeated annotations', 'Map each citation to its provision independently'
        elif reason == 'search and web differ':
            finding, action = 'Fixture table has different dash and spacing', 'Check table cells against official source'
        elif text.startswith(PREFIX):
            finding, action = 'Annotation only', 'Check parent and child provisions before any omission'
        elif re.search(r'\. (Article|Section) ', text.split(INTRO)[-1]):
            finding, action = 'Heading after reference', 'Identify next heading and preserve it in full'
        else:
            finding, action = 'Missing terminal punctuation', 'Verify source and end of annotation'
        status = 'candidate' if key in changes else 'hold'
        counts[status, comparison] += 1
        writer.writerow([code, number, key, status, reason, comparison,
                         len(MARKER.findall(text)), finding, action])
    require(not (changes.keys() & (first | expected)), 'Protected record in candidate')
    print(len(changes), 'additional candidates,', len(holds)-len(changes), 'held', counts)
    return {SECOND: json.dumps(changes, indent=2, sort_keys=True)+'\n', REPORT: output.getvalue()}


if __name__ == '__main__':
    require(sys.argv[1:] in ([], ['--stage']), 'Unknown option')
    outputs = review()
    if '--stage' in sys.argv:
        require(all(not p.exists() for p in outputs), 'Review already exists')
        for path, content in outputs.items():
            with path.open('x') as f:
                f.write(content)
    else:
        for path, content in outputs.items():
            require(path.read_bytes() == content.encode(), f'Review mismatch: {path}')
