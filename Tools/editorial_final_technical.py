"""Reproduce only the verified, separately bounded technical annotations."""
import csv
import json
import re
import sys
from editorial_baseline import REVIEW, PACK, require, digest
from editorial_phase_one import originals, load, EDITION
from editorial_punctuation import historical_web, revise_punctuation
from editorial_structural_cleanup import previous, structural
from editorial_technical_review import probe, locate, visible, norm
from editorial_chapter_review import parse_chapter
from editorial_cleanup import PREFIX


def revise_final(get,files,texts,web):
    records=load(REVIEW/'final-technical.json')
    with (REVIEW/'technical-review.tsv').open() as f:
        rows={r['Record']:r for r in csv.DictReader(f,delimiter='\t') if r['Review outcome']=='Hold'}
    require(len(records)==24 and set(rows)-{'3930','7810'}==records.keys(),'Final scope')
    def prior(path):
        return files[path] if path in files else get(path)
    def read(path):
        return parse_chapter(prior(path).decode())
    def compact(s):
        return re.sub(r'\s','',re.sub(r'^#-+ ','',s,flags=re.M))
    snapshot={}
    before=texts.copy()
    for k,r in records.items():
        row=rows[k]
        note,=r['notes']
        require((r['section'],r['code'],r['path'],list(note['references']))==
                (row['Section'],row['Code'],row['Chapter'],row['References for verification'].split(', ')),k)
        snapshot[k]=historical_web(k,texts[k],r)
        path=EDITION/r['path']
        for p in [path]+([EDITION/'chapters'/path.name] if r['code']=='BC' else []):
            title,region,following=locate(p,r,read)
            proof,element,left=probe(region)
            require(proof[0]==note['drawer'] and proof[1]==list(note['references']),k)
            require(visible(left).replace('‘',"'")==norm(snapshot[k].partition(PREFIX)[0]),k)
            if p==path:
                draft=json.loads(prior(PACK/'chapters'/f"{r['chapter']}.json"))['rawDraftText']
                body=draft.partition(r['draftTitle'])[2].partition(PREFIX)[0]
                # Draft omits table bodies. Only this diagnostic ignores them.
                require(compact(body)==compact(visible(re.sub(r'<table\b.*?</table>','',left,flags=re.I|re.S))),k)
    out=structural(get,files,texts,web,extra=records,web_snapshot=snapshot)
    for k in records:
        for old,new in [(before[k],texts[k]),(snapshot[k],web[k])]:
            body,note=old.split(PREFIX)
            suffix=note.split(' .',1)[1]
            require(new==body.rstrip()+suffix and body.strip(),k+' surrounding content')
    # The native resolver also indexes MC 1502 under the preceding 1501.3.
    # Prove the exact inherited suffix before removing only that same note.
    label=' Section MC 1502: Standards'
    suffix=' \n\n '+PREFIX+'L.L. 2023/077 .'
    overlap=before['11691']
    require(overlap.count(label)==1 and overlap.count(PREFIX)==1 and overlap.endswith(suffix),
            'Unexpected MC 1502 overlap')
    copy=norm(overlap.split(label)[1])
    require(copy==before['25653'].replace('–','-').replace('—','-'),'MC 1502 text mismatch')
    texts['11691']=overlap[:-len(suffix)]
    return out


if __name__=='__main__':
    proc,get=originals()
    try:
        files,texts,web=previous(get)
        files.update(structural(get,files,texts,web))
        for hierarchy in (False,True):
            files.update(revise_punctuation(get,files,texts,web,hierarchy=hierarchy))
        out=revise_final(get,files,texts,web)
        require(sys.argv[1:] in ([],['--apply']),'Arguments')
        for p in out:
            require(p.read_bytes()==(files[p] if p in files else get(p)),str(p))
        if sys.argv[1:]:
            for p,data in out.items():
                p.write_bytes(data)
    finally:
        proc.stdin.close()
        proc.wait()
        proc.stdout.close()
