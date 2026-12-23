"""Recreate the reconstruction and audit it against the frozen 54-table inventory."""
import csv, io, hashlib, json, re, sys, subprocess
from collections import Counter
from pathlib import Path
from extract import reconstruct, require, JOIN, DIGEST
from raster import check

HERE=Path(__file__).resolve().parent
LIB=HERE.parents[5]/'NYC CC APP/permitext/Resources/CodeContent/authored/new-york-city/2014-construction-codes'
def sha(raw):
    return hashlib.sha256(raw).hexdigest()

def audit(cells):
    covered=Counter()
    for row,col,h,w,_ in cells:
        require(row>=0 and col>=0 and min(h,w)>0,'invalid span')
        covered.update((r,c) for r in range(row,row+h) for c in range(col,col+w))
    rows=max(r for r,c in covered)+1
    cols=max(c for r,c in covered)+1
    require(len(covered)==rows*cols and max(covered.values())==1,'gap or overlap')
    return rows,cols

def compact(s):
    return re.sub(r'\s','',s)

def borders(g,directory):
    count=0
    for i,p in enumerate(g['panels']):
        rows,cols=audit(p['cells'])
        require((rows,cols)==(len(p['y'])-1,len(p['x'])-1),g['ref'])
        require(all(p[a]==sorted(set(p[a])) for a in ('x','y')),g['ref'])
        n,missing=check(directory/f"{g['chapter']}.pdf",p)
        expected={('h',0 if i else rows,c,c+1) for c in JOIN.get(g['ref'],[])}
        require({tuple(m[:4]) for m in missing}==expected and all(m[-1]==0 for m in missing),
                (g['ref'],missing))
        count+=n-len(missing)
    return count

def verify(directory,init):
    # Finish independent extraction before opening any comparison material.
    grids=list(reconstruct(directory))
    subprocess.run([sys.executable,'-B',str(HERE.parent/'review.py')],check=True)
    with (HERE.parent/'tables.tsv').open() as f:
        frozen={i['table']:i for i in csv.DictReader(f,delimiter='\t')}
    bundle=json.loads((LIB/'bundle.json').read_bytes())
    baseline={t['reference']:t for t in bundle['tables'] if t['id'] in frozen}
    require(len(grids)==len(frozen)==len(baseline)==54 and {g['ref'] for g in grids}==baseline.keys(),'coverage')
    summary=io.StringIO()
    log=csv.writer(summary,delimiter='\t',lineterminator='\n')
    log.writerow('reference chapter pages baseline_cells pdf_cells baseline_only_boxes pdf_only_boxes mismatched_text_same_box matched_edges status'.split())
    structures=[]
    counts=Counter()
    for g in grids:
        ref=g['ref']
        t=baseline[ref]
        evidence=frozen[t['id']]
        digest=sha(json.dumps(t,sort_keys=True).encode())
        require(digest==evidence['table_sha256'] and evidence['pdf_sha256']==DIGEST[g['chapter']],ref)
        pages=sorted({g['captionPage']}|{p['page'] for p in g['panels']})
        require(','.join(map(str,pages))==evidence['pages'],(ref,pages))
        rows,cols=audit(g['cells'])
        edges=borders(g,directory)
        before={(c['row'],c['column'],c['rowSpan'],c['columnSpan']):c['plainText'] for c in t['cells']}
        after={tuple(c[:4]):c[4] for c in g['cells']}
        require(len(before)==len(t['cells'])==int(evidence['cells']),ref)
        shared=before.keys() & after.keys()
        mismatches=[k for k in shared if compact(before[k])!=compact(after[k])]
        exact=all(' '.join(before[k].split())==' '.join(after[k].split()) for k in shared)
        if before.keys()!=after.keys() or (t['rowCount'],t['columnCount'])!=(rows,cols):
            status='hold-structure'
        elif mismatches:
            status='hold-text'
        elif not exact:
            status='spacing-review'
        else:
            status='match'
        counts[status]+=1
        counts['edges']+=edges
        counts['cells']+=len(after)
        log.writerow([ref,g['chapter'],evidence['pages'],len(before),len(after),len(before)-len(shared),
                      len(after)-len(shared),len(mismatches),edges,status])
        # No extracted value, HTML, OCR or baseline cell becomes published content.
        for block in [g,*g['panels']]:
            block['cells']=[c[:4] for c in block['cells']]
        structures.append(json.dumps(g,separators=(',',':')))
    for filename,content in [('structures.jsonl','\n'.join(structures)+'\n'),('comparison.tsv',summary.getvalue())]:
        path=HERE/filename
        if init:
            with path.open('xb') as f:
                f.write(content.encode())
        else:
            require(path.read_bytes()==content.encode(),filename)
    print(counts)

if __name__=='__main__':
    verify(Path(sys.argv[1]),sys.argv[2:]==['--initialize'])
