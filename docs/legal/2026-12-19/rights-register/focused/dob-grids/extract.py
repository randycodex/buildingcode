"""Rebuild from NYC DOB PDFs only. Requires PyMuPDF 1.26.5."""
import hashlib, json, re, sys
from pathlib import Path
import fitz

DIGEST = {7:'f943f5ff2ed95d15528e81e030066857b49c09f76bcac1718f81e616a3fcfd62',
          10:'cdac0477eb744ed215557e18d6ef6980625231dca533abd90a1f419b5aa5e3cb'}
# Page continuations, keyed by printed table number. Column labels split at page edges.
JOIN = {'705.8':[0], '721.2.1.4(1)':[0], '721.5.1(4)':[],
        '721.5.1(5)':[0,6], '721.5.1(6)':[0,6], '1004.1.1':[]}

def require(ok, why):
    if not ok:
        raise ValueError(why)

def panel(t, page):
    cells = []
    xs, ys = [sorted(set(v for c in t.cells for v in c[k::2])) for k in [0,1]]
    values = t.extract()
    for x,y,u,v in t.cells:
        r,c = ys.index(y),xs.index(x)
        cells.append([r,c,ys.index(v)-r,xs.index(u)-c,values[r][c] or ''])
    return dict(page=page, x=[round(x,3) for x in xs],y=[round(y,3) for y in ys],cells=sorted(cells))

def expand(ref, cells):
    # Only split aligned lists. Indented group names have no independent numeric value.
    specs = {'715.4':{1:4,2:2,3:2,4:3}, '721.2.1.2(2)':{1:4},
             '721.2.1.4(2)':{1:6,2:2,4:3,5:3,6:3},
             '1004.1.1':{3:2,5:5,9:4,11:3,16:3,18:2,20:3,22:6,24:2}}
    # These titles are above the first aligned value in the official PDF.
    titles = {'715.4':{2:2,3:1}, '1004.1.1':{r:1 for r in specs['1004.1.1']},
              '721.2.1.4(2)':{r:1 for r in specs['721.2.1.4(2)']}}.get(ref,{})
    out = []
    sizes = specs.get(ref,{})
    for r,c,h,w,value in cells:
        start = r+sum(n-1+(i in titles) for i,n in sizes.items() if i<r)
        n = sizes.get(r,1)
        if r in titles:
            label=''
            if c==0:
                lines=value.split('\n')
                label='\n'.join(lines[:titles[r]])
                value='\n'.join(lines[titles[r]:])
            out.append([start,c,1,w,label])
            start+=1
        if n==1:
            out.append([start,c,h,w,value])
        elif ref=='715.4' and c==0 and r in (1,4):
            out.append([start,c,n,w,value])
        else:
            parts = value.rsplit('\n',n-1)
            require(len(parts)==n,(ref,r,c,value))
            out.extend([start+i,c,1,w,s] for i,s in enumerate(parts))
    return sorted(out)

def logical(ref, panels):
    cells = []
    offset = 0
    for index,p in enumerate(panels):
        for r,c,h,w,value in p['cells']:
            if index and r==0 and c in JOIN[ref]:
                prev = next(z for z in cells if z[1]==c and z[0]+z[2]==offset)
                require(prev[3]==w,ref)
                prev[2]+=h
                prev[4]=(prev[4]+'\n'+value).strip()
            else:
                if ref=='721.2.1.4(1)' and not index and c==1:
                    w=4 # top heading spans all four aggregate columns on next page
                cells.append([r+offset,c,h,w,value])
        offset+=len(p['y'])-1
    return expand(ref,cells)

def reconstruct(directory):
    for ch,digest in DIGEST.items():
        data=(directory/f'{ch}.pdf').read_bytes()
        require(hashlib.sha256(data).hexdigest()==digest,'Unexpected NYC PDF')
        doc=fitz.open(stream=data,filetype='pdf')
        queue=[]
        for num,p in enumerate(doc,1):
            names=re.findall(r'(?m)^\s*TABLE\s+([\d.()]+)',p.get_text())
            if ch==10 and num==39:
                require('1018.1.1' in p.get_text(),'Heading 1018.1.1')
                names.insert(0,'1018.1.1')
            queue.extend((n,num,[]) for n in names if not n.startswith('720.1('))
            if not queue:
                continue
            for t in p.find_tables().tables:
                ref,caption,panels=queue[0]
                piece=panel(t,num)
                # PyMuPDF snaps two thin vertical rules toward nearby strokes.
                # Recover the long vector at the actual printed divider.
                if ref in ('721.2.3(3)','721.4.1(6)'):
                    strokes=[d['rect'] for d in p.get_drawings()]
                    x=piece['x'][3]
                    centers={(r.x0+r.x1)/2 for r in strokes if r.width<0.5 and r.height>6
                             and abs(r.x0-x)<2 and piece['y'][0]<r.y0<piece['y'][-1]}
                    require(len(centers)==1,centers)
                    piece['x'][3]=round(centers.pop(),3)
                panels.append(piece)
                if ref in JOIN and len(panels)==1:
                    continue
                yield dict(chapter=ch,ref=ref,captionPage=caption,panels=panels,cells=logical(ref,panels))
                queue.pop(0)
        require(not queue,queue)

if __name__=='__main__':
    for record in reconstruct(Path(sys.argv[1])):
        print(json.dumps(record,ensure_ascii=False,separators=(',',':')))
