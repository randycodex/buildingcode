"""Assemble a local candidate in a new guard scratch job, never in a live tree.

Run from the repository root with the reviewed 647-local-distribution.zip
and the empty directory returned by guard.py --scratch as arguments.
"""
from pathlib import Path
import hashlib
import json
import re
import shutil
import subprocess
import sys
import zipfile

BASELINE = '8975de327606f531374801662da1b1c2bdf6c139a0417ca1106168284c892985'
CITY = Path('NYC CC APP/permitext/Resources/CodeContent/authored/new-york-city')
SERVER = Path('permitext-sync-server')


def sha(data):
    return hashlib.sha256(data).hexdigest()


def require(ok, message):
    if not ok:
        raise ValueError(message)


def stage(archive, job):
    require(job.parent == Path.home()/'.local/share/project-storage/scratch'
            and re.fullmatch(r'job-[a-z0-9_]{8}', job.name)
            and not any(job.iterdir()), 'Expected an empty scratch job')
    require(sha(archive.read_bytes()) == BASELINE, 'Unrecognized distribution baseline')
    root = job / 'work'
    root.mkdir()
    with zipfile.ZipFile(archive) as bundle:
        delta = json.loads(bundle.read('review/library-delta.json'))
        checks = json.loads(bundle.read('review/checksums.json'))
        excluded = []
        for key, (before, after) in delta.items():
            path = Path(key)
            require(CITY in path.parents and sha(path.read_bytes()) == before, key)
            if after is None:
                excluded.append(path.name)
            else:
                require(checks[key] == after, key)
        require(len(excluded) == len(set(excluded)) == 44, 'Artwork exclusions changed')
        (job/'list').write_text('\n'.join(sorted(excluded))+'\n')

        # Clone app inputs only. Never copy excluded assets into the candidate.
        def copy(path):
            target = root/path
            target.parent.mkdir(parents=True, exist_ok=True)
            subprocess.run(['cp', '-cR', str(path), str(target)], check=True)

        app = Path('NYC CC APP')
        for name in ['permitextTests','permitextPhysicalStressUITests','NYC CC APP.xcodeproj','Icon','icon.icon']:
            copy(app/name)
        def copy_app(path):
            for child in path.iterdir():
                if child.name == '.DS_Store' or str(child) in delta:
                    continue
                if any(child in Path(k).parents for k in delta):
                    copy_app(child)
                else:
                    copy(child)
        copy_app(app/'permitext')
        for name in ['permitext_xcode.sh','permitext_search_text_pack.py','permitext_iphone_content.py']:
            copy(Path('Tools')/name)
        (root/'Tools/permitext_storage_guard.sh').symlink_to(Path('Tools/permitext_storage_guard.sh').resolve())

        # No credentials, account stores, prior deployment output or duplicate packs.
        for path in SERVER.iterdir():
            if path.suffix == '.mjs' or path.name in {
                'api','config','fonts','marketing-pages','email-templates','scripts','src','tests',
                'package.json','package-lock.json','vercel.json','specialty-research-baseline.json.gz'
            }:
                copy(path)
        for name in ["evaluation-schema.mjs", "evaluation-governance.mjs"]:
            copy(SERVER/"evals"/name)
        for sub in ['public','generated/reader-search']:
            for path in (SERVER/sub).iterdir():
                if path.name.startswith('downloaded-library ') or path.name in {'.DS_Store','downloaded-library'}:
                    continue
                if sub == 'generated/reader-search' and ' ' in path.name:
                    continue
                copy(path)
        (root/SERVER/'node_modules').symlink_to((SERVER/'node_modules').resolve())
        for key, digest in checks.items():
            data = bundle.read(key)
            require(sha(data) == digest, key)
            if key == "review/library-delta.json":
                continue
            path = Path(key)
            if key not in delta and not key.startswith(('permitext-sync-server/generated/',
                    'permitext-sync-server/public/downloaded-library/')) and path.name != 'code-revision.json':
                require(sha(path.read_bytes()) == digest, 'Recheck changed release code: '+key)
                continue
            target = root/path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
        require(all(not (root/key).exists() for key, (_, after) in delta.items() if after is None),
                'Excluded file in staged library')
        # The digest covers every approved file, including unchanged enacted law.
        content = (root/CITY).parents[1]
        files = {f.relative_to(content).as_posix(): sha(f.read_bytes())
                 for f in content.rglob('*') if f.is_file()}
        fingerprint = sha(json.dumps(files, sort_keys=True, separators=(',', ':')).encode())
        require(fingerprint == 'e44ba9d879f408e13074947f6e5d4c66373099de1de588448514f8c20702a0d2',
                'Library differs from the approved 647 baseline. Review before release.')
        print('Verified inputs:', len(delta), 'library paths,', len(checks), 'baseline checksums')


if __name__ == '__main__':
    stage(Path(sys.argv[1]), Path(sys.argv[2]).resolve())
