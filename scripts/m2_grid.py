"""Fixed 852×480 own-arena geometry. Front to back; columns left to right."""
def describe(im):
    if im.size!=(852,480):raise ValueError("unsupported camera")
    features=[]
    for y,left,step in [(167,234,54),(199,256,56),(232,222,58),(268,247,59)]:
        for col in range(7):
            x=left+col*step
            # Champion health bars are narrow horizontal green segments. Do not
            # use source time, slot index, identity, or post-action images.
            lengths=[]
            for yy in range(y-6,y+8):
                run=best=0
                for xx in range(x-19,x+20):
                    r,g,b=im.getpixel((xx,yy))[:3]
                    run=run+1 if g>82 and g>1.35*r and g>1.3*b else 0
                    best=max(best,run)
                lengths.append(best)
            features.append(sorted(lengths,reverse=True)[:3])
    return features
