"""Build the isolated NYC 2025 public edition. Never write into the shared research input."""
import csv, hashlib, html, io, json, re, sys, tempfile
from collections import Counter
from pathlib import Path
import fitz

D=Path(__file__).resolve().parent
ROOT=D.parents[3]
LIB=Path('NYC CC APP/permitext/Resources/CodeContent/authored/new-york-city')
ED=LIB/'2025-specialty-codes'
CH=32000013
URL='https://www.nyc.gov/assets/buildings/codes-pdf/energy_code_2025/2025nyc_ashrae.pdf'
def require(cond,ctx):
    if not cond: raise ValueError(ctx)
def read(path):return json.loads(path.read_bytes())
def sha(b):return hashlib.sha256(b).hexdigest()
def compact(s):return re.sub(r'\s','',s)
def write(path,x,pretty=False):
    path.write_text(json.dumps(x,ensure_ascii=False,indent=2 if pretty else None,separators=None if pretty else (',',':'))+'\n')
def baseline():
    raw=(D/'baseline.json').read_bytes()
    require(sha(raw)=='ae8acd74cef01e1d914a31f631f4fdff27958a229ef2dfa32068e51893b91e9d','baseline')
    return json.loads(raw)
def source(A):
    for file,digest in [('law.pdf','075e4e532d8a12191bf9816b4df2cf020f0fc58fc3eb7ed761feea479b5b11b2'),
                        ('dob.pdf','615a632344d1e781d2d0f24713fdbdbb406ab83944d1ac034e843fa3528d65e1')]:
        require(sha((A/file).read_bytes())==digest,file)
    if not (A/'pl.json').exists():
        import pdfplumber
        with pdfplumber.open(A/'dob.pdf') as doc:
            lines=[]
            for page in doc.pages:
                lines.append([' '.join(s.split()) for s in page.extract_text().splitlines() if s.strip()])
                page.close()
        with (A/'pl.json').open('x') as f:json.dump(lines,f)
    require(sha((A/'pl.json').read_bytes())=='f9470251a152f3f2d46e04dbdecb7f991d806a9113a524a3c99b183f094e2d31','PDF layout changed')
    return read(A/'pl.json'),fitz.open(A/'dob.pdf'),fitz.open(A/'law.pdf')

# DOB page, zero-based printed line, persistent section suffix, section number, title.
# Preserve every old record at its actual content, never assign a false appendix
# anchor to a different subject. New IDs start beyond the electrical amendments.
PARTS=[
(2,0,362,'1','Purpose'),(2,5,363,'2','Scope'),(2,20,49,'3','Definitions, abbreviations, and acronyms'),
(35,0,50,'4','Administration and enforcement'),(41,0,51,'5','Building envelope'),
(63,0,52,'6','Heating, ventilating, and air conditioning'),(94,25,53,'6.7','Submittals and equipment requirements'),
(107,0,54,'6.8.1-5','Equipment tables from Table 6.8.1-5'),(130,0,364,'7','Service water heating'),
(132,0,55,'7.4-1','Table 7.4-1'),(133,0,56,'7.4-1-CONT','Table 7.4-1 continued and remaining Section 7 provisions'),
(137,0,57,'8','Power'),(141,0,58,'9','Lighting'),(171,0,59,'10','Other equipment'),
(183,0,60,'11','Additional efficiency requirements'),(188,8,61,'11.5.2.2.3','Cooling performance and remaining Section 11 provisions'),
(208,0,62,'12','Energy cost budget method'),(225,0,63,'13','Normative references'),
(231,0,365,'APPENDIX-A','Rated R-value and assembly determinations'),
(286,0,366,'APPENDIX-B','Retained for future use'),(288,0,367,'APPENDIX-C','Building envelope trade-off methodology'),
(296,0,368,'APPENDIX-D','Retained for future use'),(298,0,369,'APPENDIX-E','Informative references'),
(302,0,64,'APPENDIX-F','Federal minimum efficiency information'),(308,0,370,'APPENDIX-G','Performance rating method'),
(347,0,371,'APPENDIX-H','Verification and testing guidance'),(357,0,65,'APPENDIX-I','Other metrics with Appendix G'),
(361,0,372,'APPENDIX-J','Performance curves'),(369,0,373,'APPENDIX-K','Thermal bridge figures'),
(375,0,374,'APPENDIX-L','Mechanical system performance rating method'),
(397,0,66,'APPENDIX-M','Addenda descriptions'),(403,0,67,'ANNEX-1','ASHRAE Standard 169 extracts')]
SUPPLEMENT={286:287,296:297,298:301,302:307,347:356,369:374,397:402,403:409}
RX=re.compile(r'Informative Notes?:',re.I)
def recover(pages,doc):
    require(len(doc)==len(pages)==409,'page count')
    require([pages[1][j][:2] for j in (0,5,20)]==['1.','2.','3.'],'headings')
    for n,j,_,key,_ in PARTS:
        if key.startswith('APPENDIX') or key=='ANNEX-1':
            phrase=('ANNEX 1' if key=='ANNEX-1' else ('INFORMATIVE' if n in SUPPLEMENT else 'NORMATIVE')+' APPENDIX '+key[-1])
            require(phrase in ' '.join(pages[n-1]),phrase)
        elif key not in ('6.8.1-5','7.4-1','7.4-1-CONT'):
            require(pages[n-1][j].startswith(key),key)
    # Recover opening pages with inline subscripts, retaining the complete page 28.
    for n in range(2,29):
        lines=[' '.join(s.split()) for s in doc[n-1].get_text().splitlines() if s.strip()]
        require(Counter(compact(''.join(lines)))==Counter(compact(''.join(pages[n-1]))),n)
        pages[n-1]=lines
    require('linear thermal bridge:' in ' '.join(pages[27]),'page 28')
    require('3.1.1 Occupancy' in ' '.join(pages[1]),'opening')
    return [(n,j,s) for n,p in enumerate(pages,1) if n>=2 for j,s in enumerate(p)]

# Ordinal in the complete publication (six markers precede the legacy import).
# Counts include the marker and wrapped lines. An explicit range is required.
LENGTHS={
1:3,2:2,3:1,4:4,5:1,6:3,7:9,8:5,14:4,18:2,19:2,20:1,21:1,22:1,
23:5,24:2,25:1,26:3,27:3,28:2,29:3,30:3,31:1,32:2,33:2,34:2,35:2,36:3,37:2,38:2,39:2,
40:5,41:2,42:1,43:2,44:2,45:2,46:2,47:7,**dict.fromkeys(range(48,60),1),53:2,60:3,61:1,62:1,
75:2,76:1,77:2,78:2,79:16,80:41,81:3,82:3,83:4,84:3,85:3,86:5,87:2,88:4,89:4,90:5,
91:2,92:5,93:3,94:6,95:3,96:2,97:6,98:6,99:2,100:9,101:3,102:6,103:3,104:8,105:6,
106:7,107:2,108:1,109:6,110:11,111:6,112:7,113:2,114:3,**dict.fromkeys(range(115,119),1),
119:2,120:6,121:4,122:5,123:18,**dict.fromkeys(range(124,128),1)}
KEEP={9:129,10:130,11:130,12:131,13:131,15:132,16:132,17:132,
      **dict.fromkeys(range(63,68),147),**dict.fromkeys(range(68,75),150)}
def analyze(lines,law):
    indices=[k for k,(_,_,s) in enumerate(lines) if RX.search(s)]
    require(len(indices)==129 and set(LENGTHS)|set(KEEP)|{128,129}==set(range(1,130)),'note coverage')
    for i,k in enumerate(indices,1):
        n,j,s=lines[k]
        if i in KEEP:
            p=KEEP[i]
            lawtext=compact(law[p-1].get_text()).lower()
            label=compact(RX.split(s)[1]).lower()[:26]
            require(label in lawtext,(i,label,p))
            yield i,k,0,'retain LL47 p.'+str(p)
        elif i>=128:
            require(n>=403,n)
            yield i,k,0,'annex link'
        else:
            length=LENGTHS[i]
            require(not any(RX.search(t) for _,_,t in lines[k+1:k+length]),i)
            yield i,k,length,'link'

# Neither infer that an informative heading trumps a legislative match nor
# separate formula keys and a defined term from their referenced tables.
HOLDS={7:'formula notation',14:'parapet language also in LL47 p.33',
       61:'table footnote defining public art',105:'formula notation'}
RIGHT=['The fenestration area for','existing fenestration area','be distributed on','proportions as',
       'f. Vertical Fenestration','ings, existing buildings','lowing:','• Fenestration U-factors']
def link(page,label):
    return f'<a href="{URL}#page={page}">{html.escape(label)}</a>'
def decisions(lines,law):
    changes={};log=[]
    for i,k,length,status in analyze(lines,law):
        page,j,line=lines[k]
        if i in HOLDS:
            status='hold — '+HOLDS[i]
        elif length:
            fragment=lines[k:k+length]
            prefix=line[:RX.search(line).start()].removesuffix('(')
            require(not prefix or line.startswith(prefix+'('),i)
            require(fragment[-1][-1].endswith(('.',')','”')) or i==104,(i,fragment[-1]))
            for off,(n,_,text) in enumerate(fragment):
                require(k+off not in changes,i)
                if i==104:
                    # DOB 316: the right column continues mandatory G3.1 criteria.
                    cut=text.index(RIGHT[off])
                    changes[k+off]=text[cut:]
                else:
                    changes[k+off]=''
            changes[k]=prefix+link(page,f'Informative note · DOB page {page}')+(' '+changes[k] if i==104 else '')
        log.append([i,i-6 if i>6 else '-',page,j+1,status,sha(line.encode())])
    return changes,log

def build(A,out):
    require(out.resolve()!=ROOT and (out/ED).resolve()!=(ROOT/ED).resolve(),'isolated candidate required')
    base=baseline()
    for key,digest in base.items():
        if key.startswith(str(ED)+'/'):
            require(sha((ROOT/key).read_bytes())==digest,key)
    pages,doc,law=source(A)
    lines=recover(pages,doc)
    starts=[next(k for k,(n,j,_) in enumerate(lines) if n==page and j==line) for page,line,*_ in PARTS]+[len(lines)]
    require(starts==sorted(set(starts)) and starts[0]==0,'range coverage')
    changes,notes=decisions(lines,law)
    edition=out/ED
    P=edition/'prepared'
    Q=ROOT/ED/'prepared'
    chapter=read(Q/'chapters/32000013.json')
    template=chapter['groups'][0]
    cat=read(Q/'sectionCatalog.json')
    old=[x for x in cat['sections'] if x['chapterID']==CH]
    oldids={x['id'] for x in old}
    mappings=read(Q/'section-map.json')
    mappings={k:v for k,v in mappings.items() if v not in oldids}
    tokens=read(Q/'searchIndex.json')
    postings={k:set(v)-oldids for k,v in tokens['tokens'].items()}
    groups=[];htmlparts=[];entries=[];ranges=[];counts=Counter()
    for index,(page,start,num,key,title) in enumerate(PARTS):
        sid=33000000+num
        number='ASHRAE-'+key
        header='2025 NYC ASHRAE 90.1 — '+key.replace('APPENDIX-','Appendix ').replace('ANNEX-','Annex ')
        lo,hi=starts[index:index+2]
        last=lines[hi-1][0]
        ranges.append([sid,number,page,last,'source link' if page in SUPPLEMENT else 'retained'])
        paragraphs=[link(page,f'NYC Department of Buildings · PDF page {page}')]
        if page in SUPPLEMENT:
            require(last==SUPPLEMENT[page],key)
            paragraphs=[link(page,f'Open {title} · NYC DOB pages {page}–{last}')]
            counts['supplement']+=hi-lo
        else:
            text=[]
            for k in range(lo,hi):
                n,j,line=lines[k]
                if k in changes:
                    value=changes[k];counts['note']+=1
                elif line.isdigit() and n>28:
                    # The original import excluded isolated digits (often detached subscripts).
                    # Do not guess their position or turn them into freestanding values.
                    counts['baseline excluded numeric line']+=1
                    continue
                else:
                    value=html.escape(line)
                    counts['retained']+=1
                if value:text.append(value)
            paragraphs.append('<br>'.join(text))
            for pn in [8,275,370,405]:
                if page<=pn<=last:paragraphs.append(link(pn,f'Official DOB figures · page {pn}'))
        if page==369:paragraphs.append(link(370,'Official DOB figures · page 370'))
        if page==403:paragraphs.append(link(405,'Official DOB figures · page 405'))
        markup=''.join('<p>'+x+'</p>' for x in paragraphs)
        body=html.unescape(re.sub('<[^>]*>','',markup.replace('<br>','\n').replace('</p><p>','\n\n')))
        record=read(Q/f'sections/{sid if sid in oldids else 33000049}.json')
        record.update(sectionID=sid,sectionNumber=number,title=title,officialText=body,previewText=body[:500])
        record['blocks']=[dict(id=f'specialty-{sid}-block-001',kind='html',html=markup,plainText=body)]
        record['specialtyCodeSource']['extractionBoundary']=f'DOB PDF pp. {page}–{last}. Public reader edition with direct links to supplementary material.'
        write(P/f'sections/{sid}.json',record)
        summary=dict(template['sections'][0],id=sid,sectionNumber=number,title=title)
        groupid=f'specialty-{CH}-group-{num-48:03d}'
        groups.append(dict(template,id=groupid,headerLine=header,sections=[summary]))
        entries.append(dict(old[0],id=sid,sectionNumber=number,title=title,headerLine=header))
        mappings['ECC:ASHRAE:'+number]=sid
        for token in set(re.findall(r'[a-z0-9]+(?:[.-][a-z0-9]+)*',('ECC ASHRAE '+template['headingLine']+' '+number+' '+title+' '+body).lower())):
            postings.setdefault(token,set()).add(sid)
        htmlparts.append(f'<section id="section-{sid}"><h2>{header}</h2><h3>{number} {html.escape(title)}</h3>{markup}</section>')
    require(sum(counts.values())==len(lines),counts)
    ids={x['id'] for x in entries}
    require(oldids<=ids and len(ids)==len(PARTS) and not (ids & {x['id'] for x in cat['sections'] if x['chapterID']!=CH}),'IDs')
    (edition/'chapters/32000013.html').write_text('\n'.join(htmlparts)+'\n')
    chapter['groups']=groups
    write(P/'chapters/32000013.json',chapter)
    cat['sections'][49:68]=entries
    require(old[0]['id']==33000049 and len(cat['sections'])==375,'catalog')
    write(P/'sectionCatalog.json',cat,True)
    write(P/'section-map.json',mappings,True)
    compactcat=read(Q/'chapterCatalog.json')
    row=next(x for x in compactcat['chapters'] if x[0]==CH)
    row[1]=[[g['id'],g['headerLine'],g['headingLine'],None,None,[[e['id'],e['sectionNumber'],e['title'],'section']]] for g,e in zip(groups,entries)]
    write(P/'chapterCatalog.json',compactcat,True)
    tokens['tokens']={k:sorted(v) for k,v in sorted(postings.items()) if v}
    write(P/'searchIndex.json',tokens,True)
    manifest=read(Q/'manifest.json')
    next(x for x in manifest['chapters'] if x['chapterID']==CH).update(sectionCount=len(ids),preparedSectionCount=len(ids),blockCount=len(ids))
    write(P/'manifest.json',manifest,True)
    source_manifest=read(ROOT/ED/'source-manifest.json')
    next(x for x in source_manifest['files'] if x['fileName']=='2025nyc_ashrae.pdf')['sectionCount']=len(ids)
    write(edition/'source-manifest.json',source_manifest,True)
    b=read(ROOT/ED/'bundle.json')
    b['nextSectionID']=max(ids)+1
    write(edition/'bundle.json',b,True)
    for name,header,rows in [('notes','pdf_marker old_marker page line decision line_sha256',notes),('boundaries','id section first_page last_page action',ranges)]:
        buf=io.StringIO()
        writer=csv.writer(buf,delimiter='\t',lineterminator='\n')
        writer.writerow(header.split());writer.writerows(rows)
        path=D/(name+'.tsv')
        if path.exists():require(path.read_text()==buf.getvalue(),name)
        else:path.write_text(buf.getvalue())
    print(counts,Counter(x[4].split()[0] for x in notes))
    sys.path.insert(0,str(ROOT/'Tools'))
    import permitext_search_text_pack as pack
    with tempfile.TemporaryDirectory(dir=A) as tmp:
        binary=pack.compile_helper(tmp)
        for name,data in pack.make_pack(edition,pack.resolve_edition(edition,binary)).items():
            (P/name).write_bytes(data)
    print(pack.check_pack(edition))

if __name__=='__main__':
    a=Path(sys.argv[1]).resolve()
    build(a,a/'work')
