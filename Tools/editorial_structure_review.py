"""Read-only boundary checks on remaining single and paired publisher annotations."""
from collections import Counter
import csv
import html
import io
import re
import sys
from pathlib import Path

from editorial_baseline import BASELINE, PACK, REVIEW, WEB, digest, require
from editorial_chapter_review import DRAWER, HEADING, chapter, norm, visible
from editorial_cleanup import LABEL, LAW, LINK, MARKER, PREFIX, SPAN, SPECIAL, linked, sequence
from editorial_phase_one import EDITION, load
from editorial_phase_two import EMPTY

REPORT = REVIEW/'structural-review.tsv'
MAP = REVIEW/'structural-annotations.tsv'
CONTEXT = {'7663':('Section 6.11','Section 6.12'),
           '7690':('5.1.4 Antislide device','Part X Scope')}
FORMAT = {'178':'Residency dash', '358':'EVSE apostrophe','413':'EVSE apostrophe',
          '4981':'Product name dash','10795':'Duct category dash',
          '7825':'Appendix Q punctuation','7826':'Appendix Q punctuation',
          '11266':'Multiplication sign','12718':'Multiplication and summation signs'}


def match_heading(text, number):
    pattern = re.compile(r'^(?:§ )?'+re.escape(number)+r'\s')
    matches=[m for m in HEADING.finditer(text) if pattern.match(visible(m[1]))]
    require(len(matches)==1, 'Ambiguous section heading '+number)
    return matches[0]


def parse_note(fragment):
    """Identify only the dedicated editorial div immediately after its own drawer."""
    left,span,tail=fragment.partition(SPAN)
    drawer=DRAWER.search(left)
    note,close,right=tail.partition('</div>')
    require(drawer and span and close,'Missing editorial container')
    laws=LAW.findall(note)
    canonical=note.removeprefix(EMPTY).rstrip().replace('<link ','<Link ').replace('</link>','</Link>')
    canonical=canonical.replace(LABEL+' </span>',LABEL+'</span> ')
    targets=re.findall(re.escape(LINK)+r'([0-9]+)',canonical)
    links=sequence([linked(law,target) for law,target in zip(laws,targets)],'')
    expected=PREFIX.replace(LABEL,LABEL+'</span>')+links+'.'
    require(laws and len(laws)==len(targets) and canonical==expected,'Unexpected note or link')
    element=span+note+close
    require(not SPECIAL.search(element) and fragment==left+element+right,'Unsafe element')
    return drawer[1],laws,targets,element


def inspect_section(path, number, count, read=None):
    text=read(path).decode() if read else chapter(path)[0]
    m=match_heading(text,number)
    heading=norm(html.unescape(re.sub('<[^>]*>','',m[1])))
    following=list(HEADING.finditer(text,m.end()))
    stop=next((h.start() for h in following if not visible(h[1]).startswith(('Article ','Section '))),len(text))
    fragment=text[m.end():stop]
    require(not SPECIAL.search(fragment),'Unexpected technical markup '+number)
    require(fragment.count(SPAN)==count==len(MARKER.findall(fragment)),'Unexpected annotation count '+number)
    positions=[x.start() for x in re.finditer(re.escape(SPAN),fragment)]
    notes=[]
    trial=fragment
    for pos in reversed(positions):
        drawer,laws,targets,element=parse_note(fragment[fragment.rfind('<div id=',0,pos):])
        require(fragment.startswith(element,pos),'Wrong occurrence')
        notes.insert(0,(drawer,laws,targets,element))
        trial=trial[:pos]+trial[pos+len(element):]
    require([h[0] for h in HEADING.finditer(fragment)]==[h[0] for h in HEADING.finditer(trial)],'Heading changed')
    for pos,(_,_,_,element) in zip(positions,notes):
        trial=trial[:pos]+element+trial[pos:]
    require(trial==fragment,'Round trip failed')
    return heading,fragment,notes


def body_format(s):
    # Diagnostic only. No normalization is written back to any source.
    return norm(html.unescape(s)).translate(str.maketrans("–—’‘","--''"))


def build():
    # Replay the snapshot immediately before the structural cleanup.
    from editorial_structural_cleanup import previous, originals
    proc,get=originals()
    try:
        files,texts,_=previous(get)
        return snapshot(texts,lambda p:files[p] if p in files else get(p))
    finally:
        proc.stdin.close()
        proc.wait()
        proc.stdout.close()


def snapshot(texts,read):
    import json
    with (REVIEW/'editorial-open-after-technical.tsv').open() as f:
        rows=[r for r in csv.DictReader(f,delimiter='\t') if r['Disposition'] in ('Hold','Multiple notes')]
    require(Counter(r['Disposition'] for r in rows)=={'Hold':23,'Multiple notes':9},'Wrong scope')
    ids={r['Record'] for r in rows}
    baseline = load(BASELINE)['web']
    from editorial_punctuation import approvals, historical_web, seven
    punctuation = {**approvals(), **seven()}
    docs={}
    for part in load(WEB/'manifest.json')['parts']:
        if part['kind']!='documents':
            continue
        for doc in load(WEB/Path(part['path']).name):
            key=str(doc['id'])
            if key in ids and '2022-construction-codes/' in doc.get('codeVersion',''):
                if key in punctuation:
                    doc['plainText']=historical_web(key,texts[key],punctuation[key])
                if digest(doc['plainText'].encode())!=baseline[key]:
                    native=texts[key]
                    flat=norm(native)
                    doc['plainText']=next((s for s in (native,flat,flat.partition(' . Section ')[0]+' .')
                                           if digest(s.encode())==baseline[key]),'')
                require(key not in docs and digest(doc['plainText'].encode())==baseline[key],key)
                docs[key]=doc
    require(len(docs)==32,'Web coverage')
    report,mapping=io.StringIO(),io.StringIO()
    w,mw=[csv.writer(s,delimiter='\t',lineterminator='\n') for s in (report,mapping)]
    w.writerow(['Code','Section','Record','Outcome','Finding','Search vs web','Next headings','Note count','Source chapter'])
    mw.writerow(['Code','Section','Record','Occurrence','Source drawer','Position in chapter','Laws to check','Source note SHA256'])
    counts=Counter()
    for row in rows:
        key=row['Record']
        doc=docs[key]
        web=doc['plainText']
        native=texts[key]
        num=row['Section']
        count=int(row['Note count'])
        path=EDITION/row['Source chapter']
        heading,fragment,notes=inspect_section(path,num,count,read)
        require(num==doc['sectionNumber'] and row['Code']==doc['codePrefix'],key)
        if row['Code']=='BC':
            mirror=inspect_section(EDITION/'chapters'/path.name,num,count,read)
            require([x[:3] for x in notes]==[x[:3] for x in mirror[2]],key+' mirror')
        prepared=PACK/'sections'/(key+'.json')
        if prepared.exists():
            blocks=json.loads(read(prepared))['blocks']
            require(len(blocks)==1 and blocks[0]['plainText']==web,key+' prepared')
            markup=blocks[0]['html']
            require(visible(markup)==norm(web),key+' prepared text')
            for drawer,_,_,element in notes:
                anchor='id="rid-'+drawer+'"'
                require(markup.count(anchor)==1,key+' prepared drawer')
                pos=markup.index(SPAN,markup.index(anchor))
                require(markup[pos:pos+len(element)].lower()==element.lower(),key+' prepared note')
        raw=json.loads(read(PACK/'chapters'/(str(doc['chapterID'])+'.json')))['rawDraftText']
        require(raw.count(doc['title'])==1,key+' draft title')
        draft=raw[raw.index(doc['title']):]
        headings=[visible(h[1]) for h in HEADING.finditer(fragment)]
        require(len(set(x[0] for x in notes))==count,key+' repeated ID')
        for value in (native,web):
            require(value.count(PREFIX)==len(MARKER.findall(value))==count,key+' count')
            require(body_format(value.split(PREFIX)[0])==body_format(visible(fragment.split(SPAN)[0])),key+' body')
        for i,(drawer,laws,targets,element) in enumerate(notes):
            lawtext=sequence(['L.L. '+law for law in laws],' ')
            for value in (native,web):
                require(value.split(PREFIX)[i+1].startswith(lawtext+' .'),key+' citation')
            line=draft.split(PREFIX)[i+1].split('\n')[0]
            require(line.strip()==lawtext.replace(' ,',',')+'.',key+' draft citation')
            context=heading
            if key in CONTEXT:
                context=CONTEXT[key][i]
                require(context in web.split(PREFIX)[i],key+' context')
            elif i:
                context=headings[0]
                require(context in web.split(PREFIX)[i],key+' article')
            mw.writerow([row['Code'],num,key,i+1,drawer,context,', '.join(laws),digest(element.encode())])
        finding='Inline formatting separates final period' if key!='10041' else 'Inline span splits Restriction after R'
        status='Isolated pending legislative review'
        if count==2:
            status='Hold for separate citation checks'
            finding='Distinct Appendix K amendments' if key in CONTEXT else 'Second note follows next article heading'
        elif key in FORMAT:
            status='Hold for text reconciliation'
            finding=FORMAT[key]
        elif key=='2839':
            status='Hold for hierarchy check'
            finding='Catalog hyphen corresponds to seventh draft delimiter. Preserve nested level.'
        elif key in ('881','10050'):
            status='Hold for hierarchy check'
            finding=('Subitems 2.1 and 2.2 also have catalog IDs 882 and 883' if key=='881'
                     else 'Four subitems 2.1 through 2.4 marked as draft headings')
        elif len(headings)==2:
            finding='Two subsequent headings including reserved heading'
        elif heading!=doc['title']:
            raise ValueError(key+' unclassified heading')
        if count==1:
            for record in (native,web):
                tail=norm(record.partition(PREFIX+lawtext+' .')[2])
                require(not tail or tail==norm(' '.join(headings)),key+' trailing heading')
        counts[status]+=1
        w.writerow([row['Code'],num,key,status,finding,row['Search vs web'],' | '.join(headings),count,row['Source chapter']])
    print(counts)
    return {REPORT:report.getvalue(),MAP:mapping.getvalue()}


if __name__=='__main__':
    outputs=build()
    if sys.argv[1:]==['--record']:
        require(all(not p.exists() for p in outputs),'Existing review')
        for p,value in outputs.items():
            with p.open('x') as f:
                f.write(value)
    else:
        require(not sys.argv[1:],'Unknown option')
        for p,value in outputs.items():
            require(p.read_bytes()==value.encode(),str(p))
