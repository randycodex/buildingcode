"""Make a local review package only after a successful verification."""
from publish import *
import zipfile
A=Path(sys.argv[1]).resolve()
W=A/'work'
dest=Path(sys.argv[2])
base=baseline()
inputs={}
def add(root,key):
    path=root/key
    require(path.is_file() and not path.is_symlink(),str(key))
    inputs[str(key)]=path
for path in (W/LIB).rglob('*'):
    if not path.is_file() or path.name=='.DS_Store':continue
    key=path.relative_to(W)
    if sha(path.read_bytes())!=base.get(str(key)): add(W,key)
require(len(inputs)==46,'unexpected file count')
for name in ('corpus-inventory','eligibility-manifest'):
    add(W,Path('NYC CC APP/docs/native-reader')/(name+'.json'))
srv=Path('permitext-sync-server')
for key in ['generated/reader-search/32000013.json.gz','public/code-revision.json','report-evidence.mjs']:
    add(W,srv/key)
for directory in ('generated/search-catalogs','public/downloaded-library'):
    for path in (W/srv/directory).iterdir():
        if path.is_file():add(W,path.relative_to(W))
for file in ['boundaries.tsv','notes.tsv','README.md']:
    inputs['review/'+file]=D/file
for file in ['final.log','native.log','web.log']:
    inputs['review/'+file]=A/file
dest.mkdir(parents=True,exist_ok=True)
output=dest/'ASHRAE-public-candidate.zip'
digests={}
with zipfile.ZipFile(output,'x',compression=zipfile.ZIP_DEFLATED,compresslevel=4) as z:
    for key,path in sorted(inputs.items()):
        data=path.read_bytes()
        digests[key]=sha(data)
        z.writestr(key,data)
    z.writestr('review/SHA256.json',json.dumps(digests,indent=1))
with zipfile.ZipFile(output) as z:
    for key,digest in digests.items():require(sha(z.read(key))==digest,key)
print(len(digests),output.stat().st_size,sha(output.read_bytes()))
