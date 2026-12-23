"""Third-pass chapter review. Only writes new non-shipping review files."""
from collections import Counter, defaultdict
import csv
from functools import lru_cache
import html
import io
import json
import re
import sys

from editorial_baseline import PACK, REVIEW, digest, documents, require
from editorial_cleanup import (LABEL, LAW, LINK, MARKER, PREFIX, SPAN, SPECIAL,
                               linked, sequence)
from editorial_second_review import REPORT, parity, review

ROOT = PACK.parent
FOLDERS = dict(AC='general-administrative-provisions', BC='building-code',
               MC='mechanical-code', PC='plumbing-code', FGC='fuel-gas-code')
OUTPUT = REVIEW / 'editorial-chapter-review.tsv'
DELTA = REVIEW / 'editorial-chapter-candidate.json'
HEADING = re.compile(r'<h6\b[^>]*>(.*?)</h6>', re.I | re.S)
END = '</div></div><div class="clearfix"></div><div class="clearfix"></div></div>'
DRAWER = re.compile(r'<div id="rid-(0-0-0-[0-9]+)" class="rbox Normal-Level">'
                    r'<annotationdrawer recordid="\1"></annotationdrawer>$', re.I)


def norm(text):
    return ' '.join(text.split())


def visible(fragment):
    return norm(html.unescape(re.sub('<[^>]*>', ' ', fragment)))


@lru_cache(None)
def chapter(path):
    text = path.read_bytes().decode()
    return parse_chapter(text)


def parse_chapter(text):
    headings = list(HEADING.finditer(text))
    index = defaultdict(list)
    for i, match in enumerate(headings):
        stop = headings[i+1].start() if i+1 < len(headings) else len(text)
        index[visible(match[1])].append((match.end(), stop))
    return text, index


def inspect(text, index, doc, search):
    matches = index.get(norm(doc['title']), [])
    if len(matches) != 1:
        return 'heading not unique or different', None
    begin, stop = matches[0]
    region = text[begin:stop]
    if SPECIAL.search(region):
        return 'protected technical markup', None
    if norm(search) != norm(doc['plainText']):
        return 'search and web differ', None
    if region.count(SPAN) != 1 or len(MARKER.findall(region)) != 1:
        return 'annotation count or label', None
    left, _, tail = region.partition(SPAN)
    drawer = DRAWER.search(left)
    if not drawer or tail.startswith('<span'):
        return 'hidden or unexpected markup', None
    before, _, refs = doc['plainText'].partition(PREFIX)
    if not before.strip() or visible(left) != norm(before):
        return 'chapter body differs', None
    laws = LAW.findall(refs)
    if not laws or refs != sequence(['L.L. '+law for law in laws], ' ') + ' .':
        return 'nonterminal reference', None
    suffix = PREFIX + refs
    if not search.endswith(suffix) or len(MARKER.findall(search)) != 1:
        return 'search suffix differs', None
    note, end, after = tail.partition(END)
    if not end or not after.startswith('\n<div><span depth='):
        return 'chapter or structural boundary', None
    canonical = note.rstrip().replace('<link ', '<Link ').replace('</link>', '</Link>')
    targets = re.findall(re.escape(LINK) + r'([0-9]+)', canonical)
    expected = PREFIX.replace(LABEL, LABEL+'</span>') + sequence(
        [linked(law, target) for law, target in zip(laws, targets)], '') + '.'
    if len(targets) != len(laws) or canonical != expected:
        return 'citation or markup mismatch', None
    start = begin + len(left)
    removed = SPAN + note + '</div>'
    require(text.startswith(removed, start), 'Boundary mismatch')
    return 'candidate', dict(record=drawer[1], laws=laws, targets=targets,
                             start=start, length=len(removed), removed=digest(removed.encode()))


def verify_ranges(text, ranges, *, empty_label_span=False):
    """Apply disjoint ranges in memory and reverse them using the original offsets."""
    clean = text
    ordered = sorted(ranges, key=lambda r: r['start'])
    bound = len(text)
    for change in reversed(ordered):
        start = change['start']
        end = start + change['length']
        require(0 <= start < end <= bound, 'Overlapping ranges')
        removed = text[start:end]
        prefixes = (SPAN + LABEL,)
        if empty_label_span:
            prefixes += (SPAN + '<span style="display: none;"></span>' + LABEL,)
        require(removed.startswith(prefixes) and removed.endswith('</div>')
                and not SPECIAL.search(removed) and digest(removed.encode()) == change['removed'],
                'Unexpected removal')
        clean = clean[:start] + clean[end:]
        bound = start
    restored = clean
    for change in ordered:
        start = change['start']
        restored = restored[:start] + text[start:start+change['length']] + restored[start:]
    require(restored == text, 'Reconstruction failed')
    return dict(original=digest(text.encode()), candidate=digest(clean.encode()))


def run():
    for path, data in review().items():
        require(path.read_bytes() == data.encode(), f'Previous review changed: {path}')
    docs = documents()
    with REPORT.open() as f:
        rows = [r for r in csv.DictReader(f, delimiter='\t')
                if r['First pass'] == 'no standalone prepared section' and r['Status'] == 'hold']
    require(len(rows) == len({r['Record'] for r in rows}) == 387, 'Queue drift')
    index = json.loads((PACK/'searchTextIndex.json').read_bytes())['sections']
    data = (PACK/'searchText.utf8').read_bytes()
    changes, files, reasons = {}, defaultdict(list), Counter()
    report = io.StringIO()
    writer = csv.writer(report, delimiter='\t', lineterminator='\n')
    writer.writerow(['Code','Section','Record','Disposition','Search vs web','Chapter','Mirror','Body start'])
    for row in rows:
        key, code = row['Record'], row['Code']
        doc = docs[key]
        offset, size = index[key]
        search = data[offset:offset+size].decode()
        filename = ('' if code == 'BC' else 'Chapter ') + doc['sourceChapterNumber'] + '.html'
        paths = [ROOT/'code-sections'/FOLDERS[code]/'chapters'/filename]
        if code == 'BC':
            paths.append(ROOT/'chapters'/filename)
        results = [inspect(*chapter(p), doc, search) for p in paths]
        reason, primary = results[0]
        if primary:
            for status, match in results[1:]:
                if not match or any(match[x] != primary[x] for x in ['record','laws','targets']):
                    reason = 'mirror disagreement'
        if reason == 'candidate':
            ranges = {}
            for path, (_, change) in zip(paths, results):
                rel = path.relative_to(ROOT).as_posix()
                ranges[rel] = change
                files[rel].append(change)
            suffix = doc['plainText'][doc['plainText'].index(PREFIX):]
            changes[key] = dict(ranges=ranges, webStart=len(doc['plainText'])-len(suffix),
                                searchStart=len(search)-len(suffix), suffix=digest(suffix.encode()))
        reasons[reason] += 1
        starts = chapter(paths[0])[1].get(norm(doc['title']), [])
        writer.writerow([code,row['Section'],key,reason,parity(search,doc['plainText']),
                         paths[0].relative_to(ROOT),paths[1].relative_to(ROOT) if len(paths)>1 else '',
                         starts[0][0] if len(starts)==1 else ''])
    hashes = {name:verify_ranges(chapter(ROOT/name)[0], ranges) for name,ranges in files.items()}
    print(reasons, len(hashes), 'verified candidate files')
    payload = dict(offsets='Unicode code points in original decoded files, no newline conversion',
                   chapters=hashes, records=changes)
    report.seek(0)
    decisions = {r['Record']:r['Disposition'] for r in csv.DictReader(report, delimiter='\t')}
    pending = io.StringIO()
    with REPORT.open() as f:
        prior = csv.DictReader(f, delimiter='\t')
        queue = csv.DictWriter(pending, fieldnames=prior.fieldnames, delimiter='\t', lineterminator='\n')
        queue.writeheader()
        for r in prior:
            reason = decisions.get(r['Record'])
            if r['Status'] != 'hold' or reason == 'candidate':
                continue
            if reason:
                r['Finding'] = reason
                r['Next action'] = {
                    'protected technical markup': 'Compare table, figure and footnote boundaries manually',
                    'search and web differ': 'Reconcile chapter, search and web representations',
                    'heading not unique or different': 'Verify heading and section ID against chapter',
                    'hidden or unexpected markup': 'Inspect hidden label content before extraction',
                    'chapter or structural boundary': 'Verify final section and closing document tags',
                    'chapter body differs': 'Check apostrophe and remaining text against chapter'
                }[reason]
            queue.writerow(r)
    return {REVIEW/'editorial-remaining.tsv':pending.getvalue(), OUTPUT:report.getvalue(), DELTA:json.dumps(payload, indent=2, sort_keys=True)+'\n'}


if __name__ == '__main__':
    require(sys.argv[1:] in ([], ['--stage']), 'Unknown option')
    outputs = run()
    if '--stage' in sys.argv:
        require(all(not path.exists() for path in outputs), 'Review already exists')
        for path, content in outputs.items():
            with path.open('x') as f:
                f.write(content)
    else:
        for path, content in outputs.items():
            require(path.read_bytes() == content.encode(), f'Mismatch: {path}')
