"""Verify the pre-cleanup corpus, including original web downloads when available."""
import csv
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BASE = '4fb547b154b712aedc2696606e9511a95134a5ee'
LIB = ROOT / 'NYC CC APP/permitext/Resources/CodeContent/authored/new-york-city'
PACK = LIB / '2022-construction-codes/prepared'
WEB = ROOT / 'permitext-sync-server/public/downloaded-library'
REVIEW = ROOT / 'docs/legal/2026-12-19'
BASELINE = REVIEW / 'editorial-baseline.json'


def digest(data):
    return hashlib.sha256(data).hexdigest()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def git(*args):
    return subprocess.check_output(['git', *args], cwd=ROOT)


def original(path):
    return git('show', f'{BASE}:{path.relative_to(ROOT)}')


def inventory():
    path = LIB.relative_to(ROOT).as_posix()
    tree = git('rev-parse', BASE + ':' + path).decode().strip()
    rows = git('ls-tree', '-rz', tree).split(b'\0')[:-1]
    files = {}
    packages = {}
    for row in rows:
        info, name = row.split(b'\t', 1)
        rel = name.decode()
        file = LIB / rel
        require(not file.is_symlink(), f'Symlink: {rel}')
        data = file.read_bytes()
        blob = hashlib.sha1(b'blob %d\0' % len(data) + data).hexdigest()
        require(blob == info.decode().split()[2], f'Changed original: {rel}')
        files[rel] = digest(data)
        group = rel.split('/')[0]
        packages.setdefault(group, []).append([rel, files[rel]])
    extra = {p.relative_to(LIB).as_posix() for p in LIB.rglob('*')
             if p.is_file() and p.name != '.DS_Store'} - set(files)
    require(not extra, f'Unexpected corpus files: {sorted(extra)[:5]}')
    for package, name, expected, *_ in register('visual'):
        require(files[package + '/assets/' + name] == expected, name)
    return dict(commit=BASE, tree=tree, files=len(files),
                packages={k: dict(count=len(v), sha256=digest(json.dumps(v).encode()))
                          for k, v in packages.items()},
                registers={k: digest((REVIEW / (k + '-review.tsv')).read_bytes())
                           for k in ['editorial', 'visual']})


def register(kind):
    with (REVIEW / (kind + '-review.tsv')).open() as f:
        return list(csv.reader(f, delimiter='\t'))[1:]


def documents():
    manifest = json.loads((WEB / 'manifest.json').read_bytes())
    parts = {p['sha256']: p for p in manifest['parts'] if p['kind'] == 'documents'}
    docs = {}
    for sha in sorted({r[3] for r in register('editorial')}):
        part = parts[sha]
        data = (WEB / Path(part['path']).name).read_bytes()
        require(digest(data) == sha, f'Download mismatch: {sha}')
        for doc in json.loads(data):
            key = str(doc['id'])
            require(key not in docs, f'Duplicate {key}')
            docs[key] = (sha, doc)
    result = {}
    for code, key, section, sha, *_ in register('editorial'):
        source, doc = docs[key]
        require(key not in result and (source, doc['codePrefix'], doc['sectionNumber'])
                == (sha, code, section), f'Register mismatch: {key}')
        result[key] = doc
    return result


def compare(web=True):
    expected = json.loads(BASELINE.read_bytes())
    require(expected['library'] == inventory(), 'Original inventory mismatch')
    if web:
        docs = documents()
        require(expected['web'] == {k: digest(d['plainText'].encode()) for k, d in docs.items()},
                'Web record drift')
        return docs


if __name__ == '__main__':
    if sys.argv[1:] == ['--capture']:
        data = dict(library=inventory(),
                    web={k: digest(d['plainText'].encode()) for k, d in documents().items()})
        with BASELINE.open('x') as f:
            print(json.dumps(data, indent=2, sort_keys=True), file=f)
        print(data['library']['files'], 'original files,', len(data['web']), 'web records')
    else:
        require(sys.argv[1:] in ([], ['--source-only']), 'Unknown option')
        compare(web=len(sys.argv) == 1)
        print('Original baseline verified')
