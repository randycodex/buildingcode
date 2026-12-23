"""Reconcile NYC table deltas independently of the shipping reader and research stores."""
from pathlib import Path
import csv, json, html, re, sys, hashlib, copy
from collections import Counter
import fitz
from verify import LIB, HERE, require, sha, compact
from extract import DIGEST

SOURCE = {**DIGEST,141:'64835e76686e7bb5918a1d3c2f8648a6fbca8d7f1add1cf4d23b06b52c351a74'}
def open_pdf(folder,n):
    data=(folder/f'{n}.pdf').read_bytes()
    require(sha(data)==SOURCE[n],n)
    return fitz.open(stream=data,filetype='pdf')

def markup(s):
    mode=''
    for token in re.split('(<[^>]+>)',s):
        if token.startswith('<'):
            if token in ('<sup>','<sub>'):
                mode=token[1:4]
            elif token in ('</sup>','</sub>'):
                mode=''
            continue
        for ch in compact(html.unescape(token)):
            yield ch,mode

def box(g,k):
    row,col,h,w=k
    for p in g['panels']:
        height=len(p['y'])-1
        if g['ref']=='705.8' and k==(4,0,3,1):
            # First panel contains the full label. Its continuation is blank.
            rest=g['panels'][1]
            require([0,0,2,1] in rest['cells'],k)
            h=1
        if row<height:
            # Chapter 7 p. 66 splits the body only. Both spacing flags are in the header.
            require([row,col,h,w] in p['cells'],(g['ref'],k))
            return p['page'],fitz.Rect(p['x'][col],p['y'][row],p['x'][col+w],p['y'][row+h])
        row-=height
    raise ValueError(k)

def inspect(doc,g,k,cell):
    num,rect=box(g,k)
    spans=[s for block in doc[num-1].get_text('dict',clip=rect)['blocks']
           for line in block.get('lines',[]) for s in line['spans'] if s['text'].strip()]
    glyphs=[(ch,s['origin'][1],s['size']) for s in spans for ch in compact(s['text'])]
    parts=list(markup(cell['html']))
    raw=''.join(x[0] for x in glyphs)
    require(''.join(x[0] for x in parts)==compact(cell['plainText']),k)
    if raw!=compact(cell['plainText']):
        return 'order'
    for i,(_,mode) in enumerate(parts):
        if not mode:
            continue
        _,y,size=glyphs[i]
        anchor=min((j for j,(_,m) in enumerate(parts) if not m and parts[j][0]!=','),key=lambda j:(abs(i-j),abs(y-glyphs[j][1])))
        _,base,full=glyphs[anchor]
        if size>=full or (mode=='sup' and y>=base-0.5) or (mode=='sub' and y<base-0.3):
            return 'script'
    return 'ok'

def reconcile(folder):
    docs={n:open_pdf(folder,n) for n in SOURCE}
    law=docs[141]
    grids={g['ref']:g for g in map(json.loads,(HERE/'structures.jsonl').read_text().splitlines())}
    with (HERE/'comparison.tsv').open() as f:
        spacing={r['reference'] for r in csv.DictReader(f,delimiter='\t') if r['status']=='spacing-review'}
    with (HERE.parent/'tables.tsv').open() as f:
        pins={r['table']:r['table_sha256'] for r in csv.DictReader(f,delimiter='\t')}
    tables={t['reference']:t for t in json.loads((LIB/'bundle.json').read_bytes())['tables'] if t['id'] in pins}
    require(len(tables)==54 and len(spacing)==28,'coverage')
    def fingerprint(t):
        return sha(json.dumps(t,sort_keys=True).encode())
    for t in tables.values():
        require(fingerprint(t)==pins[t['id']],t['id'])
    def read(ref,k):
        g=grids[ref]
        num,rect=box(g,k)
        return compact(docs[g['chapter']][num-1].get_text(clip=rect))
    def ll(page,clip):
        return compact(law[page-1].get_text(clip=clip))
    # Check labels and neighboring values, including the merged W14 rows.
    require([read('715.5',(4,c,1,1)) for c in [1,2,3]]==['Firepartitions','1','¾'],'715.5')
    require(ll(462,(170,680,495,704))=='Firepartitions1¾','LL 462')
    require(read('721.5.1(7)',(2,4,2,1))=='1/2' and ll(557,(319,436,386,495))=='11/2','steel conflict')
    threshold=['Equaltoorgreaterthan25,000','0.060','0.075','0.044','0.048']
    require([read('1028.6.2',(6,c,1,1)) for c in range(5)]==threshold,'seats')
    require(ll(797,(60,300,548,320))==''.join(threshold),'LL 797')
    require(ll(559,(268,424,330,441))=='1½','LL 559')
    require(not compact(docs[7][9].get_text(clip=(43,73,202,106))),'open 705.8 continuation')
    require(next(c for c in tables['721.5.1(7)']['cells'] if (c['row'],c['column'])==(2,4))['html']=='1<sup>1</sup>/<sub>2</sub>','prior steel rating')

    resolved=[]
    # Directly mapped coordinates, including the joined first-column label on page 9.
    for ref in sorted(spacing):
        g=grids[ref]
        doc=docs[g['chapter']]
        pdf_cells={}
        for p in g['panels']:
            ts=doc[p['page']-1].find_tables().tables
            table=next(t for t in ts if abs(t.bbox[1]-p['y'][0])<1)
            pdf_cells[p['page']]=table.extract()
        for c in tables[ref]['cells']:
            k=tuple(c[name] for name in ('row','column','rowSpan','columnSpan'))
            r,col=k[:2]
            num=g['panels'][0]['page']
            if len(g['panels'])>1 and r>=len(g['panels'][0]['y'])-1:
                r-=len(g['panels'][0]['y'])-1
                num=g['panels'][1]['page']
            if ref=='721.2.1.2(2)' and r>0:
                text=pdf_cells[num][1][col].splitlines()[r-1]
            else:
                text=pdf_cells[num][r][col] or ''
            if ref=='721.2.1.4(1)' and k[:2]==(0,0):
                text+='\n'+pdf_cells[num+1][0][0]
            require(compact(text)==compact(c['plainText']),(ref,k,text))
            if ' '.join(text.split())==' '.join(c['plainText'].split()):
                continue
            result=inspect(doc,g,k,c)
            if result=='script':
                result={('721.2.3(3)',2,6):'fraction and note a, LL 526',
                        ('721.5.1(9)',10,3):'mixed number, LL 559',
                        **{('721.2.3(5)',a,b):'note c, LL 529-530' for a in (8,9) for b in (6,7)}}.get((ref,*k[:2]),'hold')
            require(result not in ('order','hold'),(ref,k))
            resolved.append([ref,num,*k[:2],result])
    require(len(resolved)==291 and len({r[0] for r in resolved})==28,'spacing')
    return tables,grids,docs,resolved

def candidates(tables,grids,docs):
    ids={'715.5':41001832,'1028.6.2':41009698,'721.2.3(3)':41001960}
    outputs={}
    for ref,section in ids.items():
        table=copy.deepcopy(tables[ref])
        original=next(v for v in json.loads((LIB/f'prepared/sections/{section}.json').read_bytes())['blocks'] if v.get('tableID')==table['id'])
        chapter=(LIB/f"chapters/bc-{grids[ref]['chapter']}.html").read_text()
        require(chapter.count(original['html'])==1,ref)
        block=copy.deepcopy(original)
        def plain():
            return '\n'.join(x for x in [table['caption'],*[c['plainText'] for c in table['cells']],*table['footnotes']] if x)
        require(plain()==block['plainText'],ref)
        rows=block['html'].split('<tr>')
        edits=[]
        if ref=='721.2.3(3)':
            page=docs[7][73]
            beam=next(t for t in page.find_tables().tables if abs(t.bbox[1]-grids[ref]['panels'][0]['y'][0])<1).extract()
        for c in table['cells']:
            r,col=c['row'],c['column']
            old=c['html']
            if ref=='715.5' and (r,col)==(4,2):
                require(old==c['plainText']=='','fire partitions')
                c['html']=c['plainText']='1'
            elif ref=='1028.6.2' and (r,col)==(6,0):
                require(old==c['plainText']=='Equal to or greater than','seats')
                c['html']=c['plainText']=old+' 25,000'
            elif ref=='721.2.3(3)' and r in (2,3) and col in range(1,7):
                first,rest=old.split('<br>')
                if col==1:
                    parts=rest.split(' ',1)
                elif r==3 and col==5:
                    parts=[rest[:-1],rest[-1:]]
                elif r==3 and col==6:
                    parts=rest.split(' ',1)
                else:
                    pos=rest.rindex('<sup>')
                    parts=[rest[:pos],rest[pos:]]
                lines=[first,*parts]
                require(len(lines)==3 and compact(''.join(lines))==compact(old.replace('<br>','')),old)
                num,rect=box(grids[ref],(r,col,1,1))
                # Read the three distinct physical text bands in the NYC beam grid.
                require(num==74,ref)
                pdf=beam[r][col].splitlines()
                require([''.join(x for x,_ in markup(v)) for v in lines]==list(map(compact,pdf)),(r,col,lines,pdf))
                c['html']='<br>'.join(lines)
            else:
                continue
            # Locate by row and ordinal, even when adjacent fractions are identical.
            idx=sum(1 for z in table['cells'] if z['row']==r and z['column']<col)
            hit=list(re.finditer(r'<td[^>]*>(.*?)</td>',rows[r+1],re.S))[idx]
            require(hit[1]==old,(ref,r,col))
            rows[r+1]=rows[r+1][:hit.start(1)]+c['html']+rows[r+1][hit.end(1):]
            edits.append([r,col])
        require(len(edits)==(12 if ref=='721.2.3(3)' else 1),ref)
        block['html']='<tr>'.join(rows)
        block['plainText']=plain()
        require(block['html']!=original['html'],ref)
        for prior,new in zip(tables[ref]['cells'],table['cells']):
            changed={key for key in new if prior[key]!=new[key]}
            allowed={'html'} if ref=='721.2.3(3)' else {'html','plainText'}
            require(changed==(allowed if [prior['row'],prior['column']] in edits else set()),ref)
        require(table['footnotes']==tables[ref]['footnotes'] and table['caption']==tables[ref]['caption'],ref)
        outputs[ref]=dict(sectionID=section,coordinates=edits,
            baselineBlockSHA256=sha(json.dumps(original,sort_keys=True).encode()),table=table,block=block)
    return outputs

if __name__=='__main__':
    tables,grids,docs,resolved=reconcile(Path(sys.argv[1]))
    staged=candidates(tables,grids,docs)
    results={'spacing-review.tsv':'chapter_table\tpage\trow\tcolumn\tcheck\n'+''.join('\t'.join(map(str,r))+'\n' for r in resolved),
             'reader-candidates.json':json.dumps(staged,ensure_ascii=False,indent=2)+'\n'}
    for name,data in results.items():
        path=HERE/name
        if sys.argv[2:]==['--initialize']:
            with path.open('xb') as f:
                f.write(data.encode())
        else:
            require(path.read_bytes()==data.encode(),name)
    print('Verified',len(resolved),'spacing cells.',Counter(x[-1] for x in resolved))
    print('Staged',[(ref,len(t['coordinates'])) for ref,t in staged.items()])
