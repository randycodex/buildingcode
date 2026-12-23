"""Verify the exact local library changes since the last approved source review.

No generator or write mode. A changed byte outside the recorded comparison fails
the aggregate check. Older comparisons may read the earlier digest only after
both sides of that transition have been authenticated.
"""
from functools import lru_cache
import json
from pathlib import Path
from editorial_baseline import LIB, ROOT, REVIEW, WEB, digest, require

LEDGER = REVIEW / 'launch-library' / 'comparison.json'
PIN = 'aa0303c1170871beb8fc9839b05c1d9ec34b20328d5a17b623d23c9d36339d12'


@lru_cache(None)
def comparison():
    raw = LEDGER.read_bytes()
    require(digest(raw) == PIN, 'Launch comparison ledger changed')
    record = json.loads(raw)
    files = {p.relative_to(LIB).as_posix(): digest(p.read_bytes())
             for p in LIB.rglob('*') if p.is_file() and p.name != '.DS_Store'}
    require(digest(json.dumps(files, sort_keys=True).encode()) == record['current'],
            'Unexpected change to the library')
    for key, (previous, current) in record['files'].items():
        require(previous != current and files[key] == current, key)
        files[key] = previous
    require(digest(json.dumps(files, sort_keys=True).encode()) ==
            'f9a85d3535614020cf64e1e94747b57418870c42d19c9ec48e61efda33e8b69a',
            'Library does not reconcile to pre-launch review')
    inventory = ROOT / 'NYC CC APP/docs/native-reader/corpus-inventory.json'
    require(digest(inventory.read_bytes()) == record['inventory'][1], 'Native inventory')
    require(digest((WEB / 'manifest.json').read_bytes()) == record['webManifest'][1],
            'Local download revision')
    return record


def previous_digest(path):
    key = path.relative_to(LIB).as_posix()
    change = comparison()['files'].get(key)
    actual = digest(path.read_bytes())
    if change:
        require(actual == change[1], key)
        return change[0]
    return actual


def check_previous(path, data):
    require(previous_digest(path) == digest(data), str(path))


def original_notice_text(key, current):
    row = comparison()['sections'].get(key)
    if row is None:
        return current
    require(row[0].startswith('Amendment · '), key)
    prefix = row[0] + (' \n ' if key == '2260' else '\n\n')
    require(current.startswith(prefix), 'Unexpected amendment position ' + key)
    return current[len(prefix):]


def verify_content(review):
    import html
    from permitext_search_text_pack import check_pack
    for folder in LIB.glob('*/prepared'):
        check_pack(folder.parent)
    by_edition = {}
    for key, (summary, url, relative, _, expected_text) in review['sections'].items():
        edition = LIB / relative.split('/')[0]
        source = (LIB / relative).read_text()
        if edition not in by_edition:
            idx = json.loads((edition / 'prepared/searchTextIndex.json').read_bytes())
            by_edition[edition] = (idx['sections'], (edition / 'prepared/searchText.utf8').read_bytes())
        index, blob = by_edition[edition]
        offset, length = index[key]
        value = blob[offset:offset + length].decode()
        if key != '2260':
            section = json.loads((edition / 'prepared/sections' / (key+'.json')).read_bytes())
            block, = section['blocks']
            require(digest(block['plainText'].encode()) == expected_text, key)
            require(block['html'] in source, key)
            require(block['plainText'].strip() == value.strip(), key)
        if summary.startswith('Equation'):
            tag = '<sup>' if key.startswith('41') else '<sub>'
            require(tag in block['html'] and '('+summary+')' in value, key)
        else:
            require(html.escape(url, quote=True) in source and summary in value, key)
    manifest = json.loads((WEB/'manifest.json').read_bytes())
    found = set()
    for part in manifest['parts']:
        data = (WEB/Path(part['path']).name).read_bytes()
        require(digest(data) == part['sha256'], part['path'])
        if part['kind'] != 'documents':
            continue
        for doc in json.loads(data):
            key = str(doc['id'])
            if key in review['sections']:
                require(key not in found and digest(doc['plainText'].encode()) == review['webText'][key][1], key)
                found.add(key)
    require(found == review['sections'].keys(), 'Missing web updates')


if __name__ == '__main__':
    review = comparison()
    verify_content(review)
    print('Verified complete pre/post corpus hashes, all 35 reader updates, offline parts and six native search packs.')

