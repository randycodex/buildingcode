#!/bin/bash
# From the repository root. Input paths are the two pinned NYC PDFs.
set -euo pipefail
D="$PWD/docs/legal/2026-12-19/ashrae"
L='NYC CC APP/permitext/Resources/CodeContent/authored/new-york-city'
A=$(/usr/bin/python3 -I "$HOME/.local/share/project-storage/guard.py" --scratch)
echo "Isolated workspace $A"
export TMPDIR="$A"
W="$A/work"
S="$W/permitext-sync-server"
cp "$1" "$A/dob.pdf"
cp "$2" "$A/law.pdf"
mkdir -p "$W/$(dirname "$L")" "$W/NYC CC APP/docs/native-reader" "$S"/{public,generated,evals}
cp -cR "$L" "$W/$L"
(
 cd permitext-sync-server
 cp -c *.mjs package.json "$S/"
 cp -cR scripts src config marketing-pages fonts "$S/"
 cp -c evals/*.mjs "$S/evals/"
 cp -cR generated/reader-search generated/code-asset-manifest.json "$S/generated/"
 ln -s "$PWD/node_modules" "$S/node_modules"
 cp -c public/*.js "$S/public/"
)
"$HOME/.cache/codex-runtimes/codex-primary-runtime/dependencies/python/bin/python3" -B - "$A" <<'PY'
import pdfplumber,json,sys
pages=[]
with pdfplumber.open(sys.argv[1]+'/dob.pdf') as pdf:
    for p in pdf.pages:
        pages.append([' '.join(s.split()) for s in p.extract_text().splitlines() if s.strip()])
        p.close()
with open(sys.argv[1]+'/pl.json','x') as out: json.dump(pages,out)
PY
python3 -B "$D/publish.py" "$A"
bin="$PWD/NYC CC APP/Tools/native-reader-inventory/.build/debug/native-reader-inventory"
(
 cd "$W"
 "$bin" --source-root "$W/$L" --manifest "$W/NYC CC APP/docs/native-reader/eligibility-manifest.json" --report "$W/NYC CC APP/docs/native-reader/corpus-inventory.json"
 cd "$S"
 node scripts/build-search-catalogs.mjs
 node scripts/generate-reader-search-index.mjs --chapter 32000013
 node scripts/build-downloaded-library.mjs
 node --input-type=module -e "import {buildPublicCodeRevision} from './scripts/build-public-code-revision.mjs'; await buildPublicCodeRevision('./public')"
 node "$D/check-web.mjs" "$A"
)
python3 -B "$D/verify_public.py" "$A"
