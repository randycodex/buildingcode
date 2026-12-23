"""Replay the five punctuation cases and seven subsequent hierarchy cases."""
import csv
import html
import sys

from editorial_baseline import BASELINE, REVIEW, digest, require
from editorial_chapter_review import norm
from editorial_cleanup import PREFIX
from editorial_phase_one import load, originals
from editorial_structural_cleanup import previous, structural


def approvals():
    records = load(REVIEW/'punctuation-legislation.json')
    with (REVIEW/'text-hierarchy-review.tsv').open() as f:
        selected = {r['Record']:r for r in csv.DictReader(f,delimiter='\t')
                    if r['Outcome']=='Isolated pending legislative verification'}
    require(set(records)==set(selected)=={'178','4981','7825','7826','10795'},'Unexpected record set')
    for key, r in records.items():
        row = selected[key]
        note, = r['notes']
        law, = note['references']
        require((r['section'],r['code'],law,note['drawer'])==
                (row['Section'],row['Code'],row['References'],row['Drawer']),key)
        require(len(r['webEnDashOffsets'])==int(key!='7826'),key)
    return records


def seven():
    records=load(REVIEW/'seven-legislation.json')
    with (REVIEW/'text-hierarchy-review.tsv').open() as f:
        held={r['Record']:r for r in csv.DictReader(f,delimiter='\t') if r['Outcome']=='Hold'}
    require(records.keys()==held.keys() and len(records)==7,'Seven-record scope')
    for key,r in records.items():
        row=held[key]
        note,=r['notes']
        require((r['code'],r['section'],note['drawer'],list(note['references']))==
                (row['Code'],row['Section'],row['Drawer'],row['References'].split(', ')),key)
    return records


def historical_web(key, native, record):
    """Reconstruct the original web representation solely for digest comparison."""
    if 'webEnDashOffsets' not in record:
        chars=list(html.unescape(norm(native)))
        for dash,indices in record.get('dashOffsets',{}).items():
            for i in indices:
                require(dash in '–—' and chars[i]=='-',key)
                chars[i]=dash
        plain=''.join(chars)
        require(digest(plain.encode())==record['webSHA']==load(BASELINE)['web'][key],key)
        return plain
    value = list(norm(native))
    for i in record['webEnDashOffsets']:
        require(value[i]=='-',key+' unexpected search punctuation')
        value[i]='–'
    plain=''.join(value)
    require(digest(plain.encode())==record['webSHA']==load(BASELINE)['web'][key],key)
    return plain


def revise_punctuation(get,files,texts,web,*,hierarchy=False):
    records=seven() if hierarchy else approvals()
    before={k:texts[k] for k in records}
    source={k:historical_web(k,before[k],r) for k,r in records.items()}
    output=structural(get,files,texts,web,extra=records,web_snapshot=source)
    for k in records:
        for old,new in ((before[k],texts[k]),(source[k],web[k])):
            body,marker,tail=old.partition(PREFIX)
            require(marker and new.startswith(body.rstrip()), k+' body changed')
            heading=tail.partition(' .')[2].strip()
            require(not heading or new.endswith(heading),k+' heading changed')
    return output


if __name__=='__main__':
    proc,get=originals()
    try:
        files,texts,web=previous(get)
        files.update(structural(get,files,texts,web))
        out=revise_punctuation(get,files,texts,web)
        if sys.argv[1:]!=['--apply']:
            files.update(out)
            out=revise_punctuation(get,files,texts,web,hierarchy=True)
        if sys.argv[1:] in (['--apply'],['--apply-seven']):
            for p in out:
                require(p.read_bytes()==(files[p] if p in files else get(p)),str(p))
            for p,value in out.items():
                p.write_bytes(value)
        else:
            require(not sys.argv[1:],'Unknown arguments')
            for p,value in out.items():
                require(p.read_bytes()==value,str(p))
    finally:
        proc.stdin.close()
        proc.wait()
        proc.stdout.close()
