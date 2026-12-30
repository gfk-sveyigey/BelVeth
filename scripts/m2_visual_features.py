"""Fixed coordinates for the 852x480 pilot. Output aggregate measurements, not video."""
from PIL import Image, ImageFilter, ImageOps

BOARD=[(451,179),(505,179),(601,289),(542,289)]
BENCH=[(int(188+53*j),339) for j in range(9)]

def vector(im,box,grid):
    # Mean channel intensity in rectangular cells, normalize lighting locally.
    a=im.crop(box).convert("RGB").resize(grid,Image.Resampling.BOX)
    v=[t/255 for rgb in a.getdata() for t in rgb]
    return [round(t,3) for t in v]

def textvec(im,box):
    a=im.crop(box).convert("L")
    low,high=a.getextrema()
    a=a.point(lambda v: min(255,max(0,(v-low)*255/max(1,high-low))))
    # horizontal/vertical projections, not pixel templates
    return [round(v/255,3) for size in [(a.width,1),(1,a.height),(4,3)]
            for v in a.resize(size,Image.Resampling.BOX).getdata()]

def loc(im,x,y):
    crop=im.crop((x-24,y-32,x+24,y+20))
    line=max(sum(1 for r,g,b in list(crop.crop((0,k,48,k+1)).getdata())
                 if g>75 and g>1.18*r and g>1.24*b) for k in range(32))
    return [round(line/48,3)]+vector(im,(x-20,y-25,x+20,y+17),(2,2))

def phase_vec(im):
    # Embed the high-frequency shapes of the population watermark rather than arena colours.
    roi=im.crop((328,86,511,139)).convert("L").filter(ImageFilter.FIND_EDGES)
    roi=ImageOps.autocontrast(roi.crop((1,1,roi.width-1,roi.height-1)),cutoff=2)
    return [round(t/255,3) for t in roi.resize((20,7),Image.Resampling.BOX).getdata()]

def glyph(im, box):
    roi=ImageOps.autocontrast(im.crop(box).convert("L"))
    bbox=roi.point(lambda p:255 if p>=120 else 0).getbbox()
    if bbox:roi=roi.crop(bbox)
    roi=roi.resize((6,8),Image.Resampling.BILINEAR)
    return [round(x/255,3) for size in [(6,1),(1,8),(4,5)] for x in roi.resize(size,Image.Resampling.BOX).getdata()]

def measure(im):
    if im.size!=(852,480):raise ValueError("unsupported layout")
    return dict(gold=textvec(im,(421,395,435,404)),
        round=[textvec(im,(341,4,358,12)),textvec(im,(365,4,382,12))],
        gold_chars=[glyph(im,(x,395,z,404)) for x,z in [(424,431),(420,427),(427,434)]],
        phase=phase_vec(im),
        visible=vector(im,(114,413,210,474),(3,3)),
        shop=[vector(im,(219+90*j,415,292+90*j,458),(4,3)) for j in range(5)],
        bench=[loc(im,x,y) for x,y in BENCH],board=[loc(im,x,y) for x,y in BOARD])
