"""Verify the initial Phase 3 findings with the two hash-pinned DOB PDFs.
Supply the Chapter 7 and Chapter 10 files, in that order. --capture creates new
internal reports only. The normal mode compares without writing.
"""
import argparse,csv,fitz,io,json,re
from collections import Counter
from phase3_2014_baseline import edition as E,folder as D,baseline,capture,load as j
from editorial_baseline import WEB,digest,require

args=argparse.ArgumentParser(description=__doc__)
args.add_argument('chapter7')
args.add_argument('chapter10')
args.add_argument('--capture',action='store_true')
opts=args.parse_args()
require(digest(baseline.read_bytes())=='14594c2288d223738a515cd26e4b2682d940f0f1329b8eea0be746aed861a454','baseline pin')
require(capture()==j(baseline),'corpus drift')
P=E/'prepared'
S={x['chapterNumber']:x for x in j(E/'source-manifest.json')['chapterPDFs'] if x['codePrefix']=='BC' and x['chapterNumber'] in ('7','10')}
M=j(P/'section-map.json')
R=j(E/'discrepancy-manifest.json')['records']
T=[r['sectionNumber'] for r in R if r['kind']=='secondary-semantic-html-text-mismatch']
require(len(T)==len(set(T))==88,'target records')
docs={}
from pathlib import Path
for c,file in [('7',opts.chapter7),('10',opts.chapter10)]:
    data=Path(file).read_bytes()
    require(digest(data)==S[c]['sourceSHA256'],c)
    docs[c]=fitz.open(stream=data,filetype='pdf')
    require(len(docs[c])==S[c]['pageCount'],c)

def section(t):return j(P/'sections'/f"{M['BC '+t]}.json")
def pages(a):return [r['pdfPage'] for r in a['historicalConstructionCode']['sourcePages']]
import unicodedata as ud
def norm(s):return re.sub(r'\s+','',ud.normalize('NFC',s.replace('\u00ad','')))
def raw(a):
 out=[]
 for meta in a['historicalConstructionCode']['sourcePages']:
  p=docs[a['chapterNumber']][meta['pdfPage']-1];box=fitz.Rect(meta['contentBBox'])
  out.append(p.get_text(clip=box+(-2,-4,2,4)))
 return '\n'.join(out)
def target(a):return a['sectionNumber']+' '+a['title']+' '+a['officialText']
def typ(a):
 l=norm(target(a));r=norm(raw(a))
 if l==r:return 'exact'
 if l in r:return 'inside'
 if norm(a['officialText']) in r:return 'body'
 return 'diff'
ids={str(M['BC '+t])for t in T}
web={}
for part in j(WEB/'manifest.json')['parts']:
 if part['kind']=='documents':
  for r in j(WEB/Path(part['path']).name):
   if str(r['id']) in ids:web[str(r['id'])]=r
blob=(P/'searchText.utf8').read_bytes()
idx=j(P/'searchTextIndex.json')['sections']
def surface(a):
 id=str(a['sectionID']);off,n=idx[id];b=a['officialText']
 w=web[id]['plainText'];s=blob[off:off+n].decode()
 return (b,w,s)

# Findings from checking the rendered pages, adjacent context and stored blocks.
priority={
'721.2.1.1.4':(65,'Equation 7-3 and definitions are raster content on the next page. Section ends before the expression.'),
'721.5.1.2':(85,'Equation 7-12 and variable key are images absent from the section.'),
'721.5.1.4':(86,'Equation 7-14 and its definitions are images absent from the section.'),
'721.2.1.2.2':(66,'Foam insulation paragraph interleaves lines and breaks the final power expression.'),
'721.2.2.3':(73,'Figure 721.2.2.3(2) crop covers lower panel (d) only. Upper panel (c) is outside crop.'),
'1016.1':(37,'Table footnote a loses ten lines after 407.4. Body starts mid-footnote b after the travel-distance prose. Review b and c duplication.'),
'720.1.5':(46,'Continuation rows from all three 720.1 tables flow into the tendon section as prose. See page register.'),
'721.2.1.4.2':(68,'Finish factors appear as linear text with interleaved column headings. Reconcile the grid before use.'),
'721.5.2.2':(91,'Nonconsecutive page assignments include flattened numeric table material on pp. 91 and 93. Verify parent and units.')}
context={
'703.6':'Following Section 704 heading is included in the preceding body.',
'717.5':'Final PLASTER belongs to the Section 718 heading.',
'715.4':'Check mixed fraction 1½ in footnote a. Plain text reads 11/2. Footnote also appears in the table.',
'715.5.4':'Body ends in TABLE. Validate caption and table boundary separately.',
'705.7':'Subscripts represented by underscores in text. Check graphics and SI conversion with the text block.',
'708.3':'Occupancy label contains an extra space after the hyphen. Preserve pending typography review.',
'721.5.1':'Separate figures and tables complicate the text comparison. Check caption order, fractions and table continuations.',
'721.6.3':'Check equation layout and the split numeric reference to the second figure. Captions and text span different pages.',
'721.2.1.2.1':'Review flattened powers and subscripts in Equation 7-4 and SI note attachment on p. 66.',
'705.8.4':'Check grouping and subscripts in 7-2 against the printed source. Do not normalize apparent source punctuation.'}
def source(c,n):
    return S[c]['sourceURL'].replace('www.nyc.gov','home4.nyc.gov')+'#page='+str(n)
def write(name,records):
    buf=io.StringIO()
    w=csv.DictWriter(buf,fieldnames=list(records[0]),delimiter='\t',lineterminator='\n')
    w.writeheader()
    w.writerows(records)
    path=D/name
    if opts.capture:
        with path.open('xb') as f:f.write(buf.getvalue().encode())
    require(buf.getvalue().encode()==path.read_bytes(),name)

texts=[]
for t in T:
    a=section(t)
    c=a['chapterNumber']
    b,w,s=surface(a)
    key=str(a['sectionID'])
    require(a['sectionNumber']==t and a['codePrefix']=='BC' and web[key]['sectionNumber']==t,t)
    require(b==s==a['blocks'][0]['plainText'] and w.startswith(b),t)
    require(a['historicalConstructionCode']['sourceSHA256']==S[c]['sourceSHA256'],t)
    require(a['blocks'][0]['html'] in (E/f'chapters/bc-{c}.html').read_text(),t)
    ref=raw(a)
    match=typ(a)
    n=pages(a)[0]
    if t in priority:
        n,reason=priority[t]
        status='P0 fidelity hold'
    elif t in context:
        reason=context[t]
        status='P1 context hold'
    elif 'Equation' in b:
        status='P1 notation hold'
        reason='Check indices, powers and grouping in the printed equation. Plain text does not preserve vertical position.'
    elif len(a['blocks'])>1:
        status='P1 associated media'
        reason='Section characters align. Separate media or table content requires independent verification.'
    elif target(a).split()!=ref.split():
        status='P2 spacing review'
        reason='Character sequence aligns. Check wrapping and hyphenation before any editorial change.'
    else:
        status='Text aligned'
        reason='Section number, title and body match after whitespace folding. Retain DOB fallback.'
    require(match=='exact' or t in context or t in priority,t)
    texts.append(dict(section=t,id=key,chapter=c,source_pages=','.join(map(str,pages(a))),review_page=source(c,n),
        source_sha256=S[c]['sourceSHA256'],body_sha256=digest(b.encode()),pdf_window_sha256=digest(ref.encode()),
        comparison=match,whitespace_fold_match=target(a).split()==ref.split(),web_suffix_length=len(w)-len(b),
        native_search_exact=b==s,research_flag=a['historicalConstructionCode']['researchClaimEligible'],
        status=status,reason=reason))
print(Counter(r['comparison']for r in texts),Counter(r['status'] for r in texts))

# Inspect all stored references to the deferred tables. The manifest page
# ranges miss the last fragment of table 1 and the end of table 2's notes.
chapter=(E/'chapters/bc-7.html').read_text()
ch10=(E/'chapters/bc-10.html').read_text()
blocks=[(t,b)for t in ('720.1','720.1.5') for b in section(t)['blocks'][1:]]
require(Counter((b['kind'],b['researchClaimEligible'])for t,b in blocks)=={('table',True):5,('image',False):4},'fragment flags')
require('shallin thebecalculation' in surface(section('721.2.1.2.2'))[0],'foam text changed')
require('For pedestrian walkways' in docs['10'][36].get_text() and 'for pedestrian walkways' not in ch10.lower(),'travel notes')
require('Reentrant parts' in docs['7'][48].get_text() and 'Reentrant parts' not in chapter,'720.1(1) notes')
require('35/” No. 16' in chapter,'page 55 fraction')
for n,eq in [(65,3),(85,12),(86,14)]:
    require(not re.search(r'Equation\s*7-'+str(eq)+r'\b',chapter),'recheck image equation')
    require(len(docs['7'][n-1].get_images())>=2,'check source panel')
def crops(n):
    return [r for r in R if r.get('asset') and r['sourcePDF']==S['7']['fileName'] and r['pdfPage']==n]
require(crops(73)[0]['bbox'][1]>200 and len(docs['7'][72].get_images())==2,'roof figure')
require(crops(52)[0]['bbox'][0]>100,'left column')
notes={
46:'Opening grid is a review PNG in 720.1. Check caption and footnote markers separately.',
47:'Continuation in 720.1.5 prose. Item 1-6.4 interrupts description text.',
48:'Rows 2 through 6 lose column binding in 720.1.5. Recheck all rating values against p.46 headers.',
49:'Table 1 ends here. Top crop stops before notes a and b. Table 2 starts below the notes as a structured fragment.',
50:'Table 2 continuation becomes prose in 720.1.5. Restore row and column associations before relying on numbers.',
51:'Stud wall groups 11–14 in prose. Mixed fractions and footnote markers must be checked in the grid.',
52:'PNG starts at x=120.02 pt. Item group 15 label to its left is outside the crop.',
53:'Six-column continuation in 720.1.5. First data row appears as header cells. No complete parent header.',
54:'Review PNG only. Preserve item numbers and footnote markers across page boundaries.',
55:'Structured fragment. Item 15-2.3 displaces a denominator in the stud dimension. Notes continue on p.56.',
56:'Opening notes continue table 2. Table 3 starts separately with a structured fragment in 720.1.',
57:'Continuation from 6-3.1 in 720.1.5 prose. Preserve separate restrained and unrestrained value groups.',
58:'Continuation in prose. Preserve row grouping for deck and ceiling construction.',
59:'Continuation in prose. Maintain empty cells and dash positions.',
60:'Continuation in prose. Keep floor types separate from ceiling descriptions.',
61:'Continuation in prose. Preserve item numbers, spans and thickness columns.',
62:'Structured continuation in 720.1.5 followed by notes. Check the SI line and note a across the page break.',
63:'Continuation of notes through q before BC 721. Keep notes attached to table 3.'}
grid=[]
for n,reason in notes.items():
    linked=[(t,b)for t,b in blocks if f'p{n:04}' in b['id']]
    grid.append(dict(page=n,url=source('7',n),agreement=S['7']['pageExtraction'][n-1]['parserAgreement'],
        prose_in_720_1_5=n in pages(section('720.1.5')),
        blocks=' | '.join(t+' '+b['id'] for t,b in linked) or 'none',
        eligible_blocks=sum(b['researchClaimEligible'] for t,b in linked),finding=reason))
issues=[]
for i,r in enumerate(R,1):
    if r['kind']=='low-parser-agreement':
        n=r['pdfPage']
        label='Page '+str(n)
        reason=notes[n]
        ns=[n]
    elif r['kind']=='secondary-semantic-table-not-promoted':
        label=r['tableReference']
        q=int(label[-2])
        ns=list(r['pdfPages'])
        if q<3:ns.append(ns[-1]+1)
        reason={1:'Include p.49 final rows and notes. Missing note text and linearized rows.',
                2:'Include p.56 notes. Reconcile clipped row label and displaced denominator. Do not certify isolated fragments.',
                3:'Join initial grid, continuation pages and all notes. Recheck multi-level duration columns.'}[q]
    else:continue
    issues.append(dict(manifest_row=i,kind=r['kind'],issue=label,pages=f'{ns[0]}–{ns[-1]}' if len(ns)>1 else str(ns[0]),
        source=source('7',ns[0]),decision='Hold for complete table reconciliation',finding=reason))
require(len(issues)==7 and len(grid)==18,'table scope')
write('text-88.tsv',texts)
write('extraction-7.tsv',issues)
write('table-pages.tsv',grid)

