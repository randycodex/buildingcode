"""Build and verify a non-shipping, reversible editorial delta against the pinned baseline."""
import csv
from collections import Counter
import io
import json
import re
import sys

from editorial_baseline import PACK, REVIEW, compare, digest, require

LABEL = "Editor's note:"
INTRO = 'For related unconsolidated provisions, see Appendix A at '
PREFIX = LABEL + ' ' + INTRO
SPAN = ('<div class="EdNoteSm"><span style="font-weight: bold;font-style: normal;'
        'text-decoration:none;display: inline;">')
LINK = """<Link class="Jump" to="{{ pathname: '/codes/newyorkcity/latest/NYCadmin/0-0-0-"""
LAW = re.compile(r'L\.L\. ([0-9]{4}/[0-9]{3})')
MARKER = re.compile(r'editor.s note', re.I)
SPECIAL = re.compile(r'<(?:table|img|figure|svg|picture|canvas|object|math|sup|sub|video)\b|data:image|url\(', re.I)
DELTA = REVIEW / 'editorial-candidate.json'
QUEUE = REVIEW / 'editorial-holds.tsv'


def linked(law, target):
    return LINK + target + "', hash: '#JD_L.L." + law + """' }}">L.L. """ + law + '</Link>'


def sequence(values, space):
    if len(values) < 3:
        return ' and '.join(values)
    return (space + ', ').join(values[:-1]) + space + ', and ' + values[-1]


def classify(doc, search, section):
    text = doc['plainText']
    if any(not text.startswith(PREFIX, m.start()) for m in MARKER.finditer(text)):
        return 'mixed or substantive annotation'
    if len(MARKER.findall(text)) != 1:
        return 'multiple or missing annotations'
    main, _, refs = text.partition(PREFIX)
    laws = LAW.findall(refs)
    if not main.strip() or not laws or refs != sequence(['L.L. ' + law for law in laws], ' ') + ' .':
        return 'nonterminal or unexpected text'
    if section is None:
        return 'no standalone prepared section'
    if search != text:
        return 'search and web differ'
    blocks = section['blocks']
    if len(blocks) != 1 or blocks[0]['kind'] != 'html' or blocks[0]['plainText'] != text:
        return 'composite or differing section'
    html = blocks[0].get('html') or ''
    if SPECIAL.search(html):
        return 'protected markup'
    if html.count(SPAN) != 1 or len(MARKER.findall(html)) != 1:
        return 'unrecognized markup'
    left, _, tail = html.partition(SPAN)
    note, end, right = tail.partition('</div>')
    targets = re.findall(re.escape(LINK) + r'([0-9]+)', note)
    if len(targets) != len(laws) or not end:
        return 'citation count mismatch'
    links = sequence([linked(law, target) for law, target in zip(laws, targets)], '')
    if note != LABEL + '</span> ' + INTRO + links + '.' + note[len(note.rstrip()):]:
        return 'nonstandard note or link'
    if not re.fullmatch(r'(?:\s|</div>|<div class="clearfix"></div>)*', right):
        return 'trailing markup'
    # Store only exact deletion coordinates. Preserve the outer div and all
    # neighboring bytes. References remain unverified metadata outside the law.
    return {'laws': laws, 'plainStart': len(main), 'htmlStart': len(left),
            'htmlLength': len(SPAN + note + end), 'before': digest(html.encode())}


def apply(doc, section, change):
    block = section['blocks'][0]
    html = block['html']
    text = doc['plainText']
    start = change['htmlStart']
    stop = start + change['htmlLength']
    removed = html[start:stop]
    clean = html[:start] + html[stop:]
    body = text[:change['plainStart']]
    suffix = text[len(body):]
    require(digest(html.encode()) == change['before'] and block['plainText'] == text, 'Input drift')
    require(removed.startswith(SPAN) and removed.endswith('</div>') and
            not SPECIAL.search(removed) and suffix.startswith(PREFIX), 'Unsafe range')
    require(re.sub('<[^>]*>', '', removed).strip() == suffix.replace(' ,', ',').replace(' .', '.'),
            'HTML and plain annotation disagree')
    require(clean[:start] + removed + clean[start:] == html and body + suffix == text,
            'Round trip failed')
    return body, clean


def build():
    docs = compare()
    index = json.loads((PACK / 'searchTextIndex.json').read_bytes())['sections']
    data = (PACK / 'searchText.utf8').read_bytes()
    changes = {}
    holds = io.StringIO()
    writer = csv.writer(holds, delimiter='\t', lineterminator='\n')
    writer.writerow(['Code', 'Section', 'Record', 'Reason'])
    counts = Counter()
    for key, doc in docs.items():
        path = PACK / 'sections' / (key + '.json')
        section = json.loads(path.read_bytes()) if path.exists() else None
        if section:
            require(str(section['sectionID']) == key, key)
        offset, size = index[key]
        search = data[offset:offset + size].decode()
        result = classify(doc, search, section)
        if isinstance(result, str):
            writer.writerow([doc['codePrefix'], doc['sectionNumber'], key, result])
            counts[result] += 1
            continue
        body, clean = apply(doc, section, result)
        result['cleanHTML'] = digest(clean.encode())
        result['cleanText'] = digest(body.encode())
        changes[key] = result
    require(len(changes) + sum(counts.values()) == 1130 and changes, 'Incomplete coverage')
    print(len(changes), 'staged;', sum(counts.values()), 'held', dict(counts))
    return {DELTA: json.dumps(changes, indent=2, sort_keys=True) + '\n', QUEUE: holds.getvalue()}


if __name__ == '__main__':
    require(sys.argv[1:] in ([], ['--stage']), 'Unknown option')
    outputs = build()
    if '--stage' in sys.argv:
        require(all(not p.exists() for p in outputs), 'Existing candidates must be reviewed first')
        for path, value in outputs.items():
            with path.open('x') as f:
                f.write(value)
    else:
        for path, value in outputs.items():
            require(path.read_bytes() == value.encode(), f'Candidate mismatch: {path}')
