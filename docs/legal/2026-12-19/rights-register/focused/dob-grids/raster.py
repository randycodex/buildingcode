"""Check detected physical borders against a separate Poppler rendering."""
import io, subprocess
from PIL import Image
from functools import lru_cache

@lru_cache(maxsize=2)
def render(path,page):
    args=['pdftoppm','-singlefile','-f',str(page),'-l',str(page),'-r','216','-png',str(path)]
    return Image.open(io.BytesIO(subprocess.check_output(args,stderr=subprocess.PIPE))).convert('L')

def check(path,p):
    img=render(path,p['page'])
    xs,ys=([round(3*v) for v in p[a]] for a in ['x','y'])
    edges=set()
    for r,c,h,w,_ in p['cells']:
        edges.update(('h',y,c,c+w) for y in [r,r+h])
        edges.update(('v',x,r,r+h) for x in [c,c+w])
    failures=[]
    for axis,k,a,b in sorted(edges):
        if axis=='h':
            segment=img.crop((xs[a]+2,ys[k]-5,xs[b]-2,ys[k]+6))
        else:
            segment=img.crop((xs[k]-5,ys[a]+2,xs[k]+6,ys[b]-2)).transpose(Image.Transpose.TRANSPOSE)
        pixels=segment.tobytes()
        fraction=sum(min(pixels[j::segment.width])<220 for j in range(segment.width))/segment.width
        if fraction<0.9:
            failures.append([axis,k,a,b,round(fraction,3)])
    return len(edges),failures
