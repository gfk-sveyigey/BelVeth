"""Frame -> anonymous piece candidates. Coordinates refer to an 852x480 video, not game hex IDs."""
from PIL import Image


def observe(image, origin=(0, 0)):
    im=image.convert('RGB'); pix=im.load(); w,h=im.size; ox,oy=origin
    bars=[]; runs=[]
    for y in range(h):
        if not 110 <= y+oy <= 328: continue
        start=None
        for x in range(w+1):
            r,g,b=pix[x,y] if x<w else (0,0,0)
            green=g>70 and g>r*1.28 and g>b*1.29 and 145<=x+ox<=657
            if green and start is None: start=x
            if not green and start is not None:
                width=x-start; mid=(start+x)//2; start=None
                if not 14<=width<=43: continue
                if width<22 and y>=4 and min(sum(pix[mid+dx,k][1] for dx in (-5,0,5))/3 for k in range(y-4,y))>pix[mid,y][1]-46:continue
                runs.append((mid,y))
    for mid,y in runs:
        if not any(abs(mid-x)<7 and abs(y-z)==1 for x,z in runs):continue
        if any(abs(mid-x)<11 and abs(y-z)<6 for x,z in bars):continue
        bars.append((mid,y))
    pieces=[]
    for x,y in bars:
        if h-y<18:continue
        tile=im.crop((x-10,y+5,x+11,y+32)).resize((3,4),Image.Resampling.BOX)
        region=im.crop((x-27,y+23,x+28,y+54)); yellow=sum(1 for r,g,b in region.getdata() if r>175 and g>155 and min(r,g)-b>48)
        pieces.append(dict(x=x+ox,y=y+oy+24,area='bench' if y+oy>=300 else 'board',yellow=yellow,rgb=list(tile.tobytes())))
    return pieces
