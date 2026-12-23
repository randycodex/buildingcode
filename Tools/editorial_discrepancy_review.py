"""Audit only. Render evidence to stdout and never modify a source or index."""
import csv
import html
import io
import json
import re
from collections import Counter

from editorial_baseline import BASELINE, PACK, REVIEW, WEB, digest, require
from editorial_phase_one import EDITION, load
from editorial_chapter_review import visible, norm
from editorial_structure_review import inspect_section
from editorial_cleanup import LAW, PREFIX, SPAN, sequence

REASONS = {
    '10050':'Four numbered qualification clauses appear as headings in the draft. Preserve Article 425.',
    '881':'Items 2.1 and 2.2 also appear as catalog IDs 882 and 883. Preserve both projections.',
    '2839':'The seventh draft hyphen appears in the catalog title but not the source heading. Check the sibling 2840.',
    '358':'EV charging items 4.1 and 4.2 also have standalone catalog IDs 359 and 360.',
    '413':'Open lot items 4.1 and 4.2 do not have matching standalone entries. Do not reuse garage IDs.',
    '11266':'Native search retains a multiplication entity. Preserve unit notation and review the temperature difference separately.',
    '12718':'Eight draft coefficient rows, six standalone entries. Check the two repeated values and summation notation.'
}
PUNCT = str.maketrans({'–':'-', '’':"'", '‘':"'"})
ENTITIES = {'&#215;':'×','&#931;':'Σ'}


def differences(original, other):
    if original==other:
        return 'equal'
    for entity in ENTITIES:
        if entity in other:
            require(html.unescape(other)==original,'Unexplained entity difference')
            return ', '.join(f'{other.count(e)} {e} for {v}' for e,v in ENTITIES.items() if e in other)
    require(len(original)==len(other) and original.translate(PUNCT)==other.translate(PUNCT),
            'Unexplained character difference')
    changes=Counter((a,b) for a,b in zip(original,other) if a!=b)
    return ', '.join(f'{n} U+{ord(a):04X} to U+{ord(b):04X}' for (a,b),n in changes.items())


def compact(value):
    # Diagnostic only. Never use this comparison as a source replacement.
    return re.sub(r'\s+', '', re.sub(r'^#-+ ', '', html.unescape(value),flags=re.M)).translate(PUNCT)


def build():
    # Reconstruct the pre-cleanup snapshot for the historical diagnostic.
    from editorial_structural_cleanup import originals, previous, structural
    proc,get=originals()
    try:
        files,texts,web=previous(get)
        files.update(structural(get,files,texts,web))
        return snapshot(texts, lambda p:files[p] if p in files else get(p))
    finally:
        proc.stdin.close()
        proc.wait()
        proc.stdout.close()


def snapshot(texts,read):
    from editorial_punctuation import approvals, historical_web, seven
    records={**approvals(), **seven()}
    with (REVIEW/'editorial-open-after-structure.tsv').open() as f:
        rows=[r for r in csv.DictReader(f,delimiter='\t') if r['Disposition']=='Hold']
    require(len(rows)==len({r['Record'] for r in rows})==12,'Review scope')
    baseline=load(BASELINE)['web']
    docs={}
    for part in load(WEB/'manifest.json')['parts']:
        if part['kind']!='documents':
            continue
        data=(WEB/part['path'].split('/')[-1]).read_bytes()
        require(digest(data)==part['sha256'],'Web part hash')
        for doc in json.loads(data):
            if '2022-construction-codes/' in doc.get('codeVersion','') and str(doc['id']).isdigit():
                docs[str(doc['id'])]=doc
    out=io.StringIO()
    w=csv.writer(out,delimiter='\t',lineterminator='\n')
    w.writerow(['Code','Section','Record','Outcome','Source to web','Web to native search',
                'Draft subheadings','Drawer','References','Finding','Web body SHA256','Native body SHA256'])
    for row in rows:
        key=row['Record']
        doc=docs[key]
        native=texts[key]
        web=historical_web(key,native,records[key]) if key in records else doc['plainText']
        require(digest(web.encode())==baseline[key],key)
        path=EDITION/row['Source chapter']
        title,fragment,notes=inspect_section(path,row['Section'],1,read)
        drawer,laws,targets,element=notes[0]
        if row['Code']=='BC':
            mirror=inspect_section(EDITION/'chapters'/path.name,row['Section'],1,read)
            require(mirror[2][0][:3]==notes[0][:3],key+' mirror note')
            require(visible(mirror[1].split(SPAN)[0])==visible(fragment.split(SPAN)[0]),key+' mirror body')
        if title!=doc['title']:
            require(key=='2839' and doc['title']=='- '+title,key+' heading')
        note=PREFIX+sequence(['L.L. '+law for law in laws],' ')+' .'
        source=visible(fragment.partition(SPAN)[0])
        require(web.count(note)==native.count(note)==1,key+' note')
        webbody,webtail=web.split(note)
        nativebody,nativetail=native.split(note)
        require(norm(webtail)==norm(nativetail),key+' following heading')
        for body in (webbody,nativebody):
            require(body.strip() and compact(body)==compact(source),key+' source comparison')
        first=differences(source,norm(webbody))
        second=differences(norm(webbody),norm(nativebody))
        prepared=PACK/'sections'/(key+'.json')
        if prepared.exists():
            blocks=json.loads(read(prepared))['blocks']
            require(len(blocks)==1 and blocks[0]['plainText']==web and
                    blocks[0]['html'].count(element)==1,key+' prepared')
        raw=json.loads(read(PACK/'chapters'/(str(doc['chapterID'])+'.json')))['rawDraftText']
        require(raw.count(doc['title'])==1,key+' draft title')
        start=raw.index(doc['title'])+len(doc['title'])
        body,sep,after=raw[start:].partition(PREFIX)
        require(sep and compact(body)==compact(source),key+' draft')
        require(LAW.findall(after.split('\n')[0])==laws,key+' draft references')
        nested=re.findall(r'^#-+ (.*)$',body,re.M)
        if nested:
            require(key in REASONS,key+' unreviewed hierarchy')
        if key=='12718':
            require(len(nested)==8 and all(compact(x) in compact(webbody) for x in nested),key)
            child=[d for d in docs.values() if d['chapterID']==doc['chapterID'] and
                   re.match(r'^0\.\d+ = ',d['title'])]
            require(len(child)==6 and len({d['sectionNumber'] for d in child})==6,key+' child count')
        outcome='Hold' if key in REASONS else 'Isolated pending legislative verification'
        finding=REASONS.get(key,'Only punctuation differs after whitespace comparison. Preserve each representation.')
        w.writerow([row['Code'],row['Section'],key,outcome,first,second,len(nested),drawer,
                    ', '.join(laws),finding,digest(webbody.encode()),digest(nativebody.encode())])
    return out.getvalue()


if __name__=='__main__':
    print(build(),end='')
