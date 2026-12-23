"""Reproduce the 2014 critical repairs from the pinned checkout and DOB PDFs.
Default mode compares bytes. --apply writes only baseline or already-correct files.
"""
import argparse,html,json,re,subprocess
from collections import Counter
from pathlib import Path
import fitz
from phase3_2014_baseline import edition as E,baseline,load
from editorial_baseline import ROOT,digest,require

P=E/'prepared'
REV='951d7b607ed72dab4b85b71c47926091876e0c91'
PIN='14594c2288d223738a515cd26e4b2682d940f0f1329b8eea0be746aed861a454'

def frozen(path):
    data=subprocess.check_output(['git','show',REV+':'+path.relative_to(ROOT).as_posix()],cwd=ROOT)
    require(digest(data)==load(baseline)['files'][path.relative_to(E).as_posix()],str(path))
    return data

def encode(obj,compact=False):
    options={'separators':(',',':')} if compact else {'indent':2}
    return (json.dumps(obj,ensure_ascii=False,**options)+'\n').encode()

def markup(block):
    if block.get('html'):return block['html'].strip()
    cap=html.escape(block['caption'])
    return f'<figure><img src="../assets/{block["imageID"]}" alt="{cap}"><figcaption>{cap}</figcaption></figure>'

def tokens(a):
    s='BC '+a['sectionNumber']+' '+a['title']+' '+a['officialText']
    return set(re.findall(r'[a-z0-9]+(?:[.-][a-z0-9]+)*',s.lower()))

def build(files):
    require(digest(baseline.read_bytes())==PIN,'baseline integrity')
    def original(p):return json.loads(frozen(p))
    manifest=original(P/'manifest.json')
    aliases=original(P/'images.json')
    bundle=original(E/'bundle.json')
    index=original(P/'searchIndex.json')
    mapping=original(P/'section-map.json')
    sources={r['chapterNumber']:r for r in original(E/'source-manifest.json')['chapterPDFs']
             if r['codePrefix']=='BC' and r['chapterNumber'] in ('7','10')}
    docs={}
    chapters={}
    for n,path in files.items():
        data=path.read_bytes()
        require(digest(data)==sources[n]['sourceSHA256'],'unexpected DOB PDF '+n)
        docs[n]=fitz.open(stream=data,filetype='pdf')
        chapters[n]=frozen(E/f'chapters/bc-{n}.html').decode()
    result={}
    def clip(page,box,name,caption):
        p=docs['7'][page-1]
        key=f'2014-bc-7-p{page:04}-{name}.png'
        data=p.get_pixmap(matrix=fitz.Matrix(3,3),clip=box,alpha=False).tobytes('png')
        result[E/'assets'/key]=data
        for alias in [key,Path(key).stem]:
            require(alias not in aliases['items'],alias)
            aliases['items'][alias]='assets/'+key
        meta=dict(sourceURL=sources['7']['sourceURL'],sourceSHA256=sources['7']['sourceSHA256'],
                  pdfPage=page,bbox=list(box),cropMethod='official-page-region')
        return dict(id=key+'-block',kind='image',imageID=key,caption=caption,plainText='',
                    reviewRequired=True,researchClaimEligible=False,officialPDFProvenance=meta)

    def update(t,change):
        path=P/'sections'/f"{mapping['BC '+t]}.json"
        a=original(path)
        require(a['sectionNumber']==t and a['codePrefix']=='BC',t)
        c=a['chapterNumber']
        def fragment():return ''.join(map(markup,a['blocks']))
        old=fragment()
        count=len(a['blocks'])
        prior=tokens(a)
        change(a)
        a['previewText']=a['officialText'][:500]
        require(a['blocks'][0]['plainText']==a['officialText'],t)
        new=fragment()
        require(chapters[c].count(old)==1 and old!=new,t)
        chapters[c]=chapters[c].replace(old,new)
        for ch in manifest['chapters']:
            if ch['chapterID']==a['chapterID']:ch['blockCount']+=len(a['blocks'])-count
        current=tokens(a)
        for token in prior^current:
            ids=set(index['tokens'].get(token,[]))
            if token in prior:ids.remove(a['sectionID'])
            else:ids.add(a['sectionID'])
            if ids:index['tokens'][token]=sorted(ids)
            else:del index['tokens'][token]
        result[path]=encode(a,True)

    def attach(a,images):
        a['blocks']=a['blocks'][:1]+images
        meta=a['historicalConstructionCode']
        a['researchClaimEligible']=meta['researchClaimEligible']=False
        for image in images:
            info=image['officialPDFProvenance']
            n=info['pdfPage']
            if not any(r['pdfPage']==n for r in meta['sourcePages']):
                meta['sourcePages'].append(dict(sourcePDF=sources['7']['fileName'],
                    sourceURL=info['sourceURL'],sourceSHA256=info['sourceSHA256'],pdfPage=n,
                    printedPageLabel=None,contentBBox=info['bbox'],
                    parserAgreement=sources['7']['pageExtraction'][n-1]['parserAgreement']))

    # Whole formula and variable key. Never retype ambiguous math.
    for t,num,page,box in [
        ('721.2.1.1.4',3,65,(222,49,391,190)),
        ('721.5.1.2',12,85,(90,79,243,197)),
        ('721.5.1.4',14,86,(90,49,343,384))]:
        block=clip(page,box,f'equation-7-{num}',f'Equation 7-{num}')
        update(t,lambda a:attach(a,[block]))
    roof=clip(73,(176,48,438,425),'roof-complete','FIGURE 721.2.2.3(2)')
    def replace_roof(a):
        require(a['blocks'][-1]['imageID']=='2014-bc-7-p0073-figure-01.png','roof')
        a['blocks'][-1]=roof
    update('721.2.2.3',replace_roof)

    def set_text(a,value,tagged):
        a['officialText']=value
        a['blocks'][0].update(plainText=value,html=tagged)

    def foam(a):
        s=docs['7'][65].get_text().split('721.2.1.2.2 Foam plastic insulation.')[1].split('721.2.1.3 ')[0]
        s=' '.join(s.split())
        require(s.endswith('therefore Rn 0.59 = 2.5.') and s.count('Rn')==2,'foam limits')
        tagged=html.escape(s).replace('Rn 0.59','Rn<sup>0.59</sup>').replace('Rn','R<sub>n</sub>')
        set_text(a,s.replace('Rn 0.59','Rn^0.59'),'<p>'+tagged+'</p>')
    update('721.2.1.2.2',foam)

    def trim(a,end,removed,pages):
        s=a['officialText']
        require(s.count(end+removed)==1,a['sectionNumber'])
        text=s.split(end+removed)[0]+end
        tag=a['blocks'][0]['html']
        require(tag.count(end)==1,end)
        set_text(a,text,tag.split(end)[0]+end+'</p>')
        meta=a['historicalConstructionCode']
        meta['sourcePages']=[x for x in meta['sourcePages'] if x['pdfPage'] in pages]
        return s[len(text):]

    def deduplicate(a,end,removed,keep,parent,ids):
        tail=trim(a,end,removed,keep)
        blocks=original(P/'sections'/f"{mapping['BC '+parent]}.json")['blocks']
        copies=[b for b in blocks if b.get('tableID') in ids]
        require(len(copies)==len(ids),'structured copies')
        nums=lambda s:Counter(re.findall(r'\d+(?:\.\d+)?',s))
        require(not nums(tail)-nums(' '.join(b['plainText'] for b in copies)),'missing numeric content')
    update('721.2.1.4.2',lambda a:deduplicate(a,'on the nonfire-exposed side.','\n\nTABLE',[67],
                    '721.2.1.4',['nyc-2014-table-bc-7-721-2-1-4-1']))
    update('721.5.2.2',lambda a:deduplicate(a,'Section 703.2.',' x 84',[87],
                    '721.5.1',['nyc-2014-table-bc-7-721-5-1-4','nyc-2014-table-bc-7-721-5-1-5']))

    def travel(a):
        trim(a,'in the center of the stairway.','\n\n903.',[36,37])
        b=a['blocks'][1]
        table,=[x for x in bundle['tables'] if x['id']==b['tableID']]
        s=docs['10'][36].get_text()
        missing=s[s.index('Sections 408.6.1'):s.index('b. Buildings equipped')].strip().splitlines()
        missing=[x.strip() for x in missing if x.strip()]
        require(len(missing)==10 and missing[-1].startswith('Section 3104.9'),'travel note')
        notes=table['footnotes']
        require(notes[4].startswith('Section 407.4') and notes[5].startswith('b.'),'footnote order')
        anchor='<p class="code-table-footnote">'+notes[5]+'</p>'
        require(b['html'].count(anchor)==1 and b['plainText'].count(notes[5])==1,'table note anchor')
        b['html']=b['html'].replace(anchor,''.join('<p class="code-table-footnote">'+html.escape(x)+'</p>' for x in missing)+anchor)
        b['plainText']=b['plainText'].replace(notes[5],'\n'.join(missing+[notes[5]]))
        notes[5:5]=missing
    update('1016.1',travel)

    # Keep 720.1 as table owner. Include the last rows and notes before each
    # new caption, including the split pages 49 and 56.
    plates=[]
    for num,start,end,top,bottom in [(1,46,49,116,320),(2,49,56,320,198),(3,56,63,198,371)]:
        for page in range(start,end+1):
            box=(32,top if page==start else 40,580,bottom if page==end else 749)
            plates.append(clip(page,box,f'table-720-1-{num}',f'TABLE 720.1({num})'))
    update('720.1',lambda a:attach(a,plates))
    def tendon(a):
        trim(a,'fully effective.',' Perlite',[45,46])
        a['blocks']=a['blocks'][:1]
    update('720.1.5',tendon)
    # These partial grids were bound only to 720.1 and 720.1.5. They cannot
    # represent complete tables. Retain their frozen source in REV.
    replaced={b['tableID'] for t in ['720.1','720.1.5']
              for b in original(P/'sections'/f"{mapping['BC '+t]}.json")['blocks'] if b['kind']=='table'}
    require(replaced=={'nyc-2014-table-bc-7-p'+label for label in
                       ('0049-02','0053-01','0055-01','0056-01','0062-01')},'unexpected table IDs')
    bundle['tables']=[r for r in bundle['tables'] if r['id'] not in replaced]
    bundle['historicalConstructionCodeContract']['structuredTableCount']=len(bundle['tables'])
    source=original(E/'source-manifest.json')
    source['validationSummary']['structuredTableCount']=len(bundle['tables'])
    result[E/'source-manifest.json']=encode(source)
    result[E/'bundle.json']=encode(bundle)
    result[P/'manifest.json']=encode(manifest)
    result[P/'images.json']=encode(aliases)
    index['tokens']=dict(sorted(index['tokens'].items()))
    result[P/'searchIndex.json']=encode(index)
    for c,data in chapters.items():result[E/f'chapters/bc-{c}.html']=data.encode()
    return result

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('chapter7',type=Path)
    parser.add_argument('chapter10',type=Path)
    parser.add_argument('--apply',action='store_true')
    args=parser.parse_args()
    results=build({'7':args.chapter7,'10':args.chapter10})
    pins=load(baseline)['files']
    for path,data in results.items():
        original=pins.get(path.relative_to(E).as_posix())
        actual=digest(path.read_bytes()) if path.exists() else None
        if not args.apply and actual!=digest(data):
            from launch_library import check_previous
            check_previous(path,data)
            continue
        require(actual==digest(data) or (args.apply and actual==original),str(path))
    if args.apply:
        for path,data in results.items():
            if not path.exists() or path.read_bytes()!=data:path.write_bytes(data)
    print('Verified repair outputs',len(results))

