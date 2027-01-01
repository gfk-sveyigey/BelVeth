"""Rank unit IDs for an already-localized crop. Not an identity confirmation."""
import argparse
import json
from pathlib import Path
import numpy as np
from PIL import Image, ImageOps

SIDE = 24


def bank(views, roster):
    colors, masks, ids = [], [], []
    for row in roster:
        for view in range(4):
            im = Image.open(views / f"{row['id']}-{view}.png").convert('RGBA')
            alpha = im.getchannel('A').point(lambda x: 255 if x >= 128 else 0)
            if sum(alpha.histogram()[128:]) < 200:
                raise ValueError(f"Insufficient rendered pixels: {row['id']} view {view}")
            im = im.crop(alpha.getbbox())
            # Normalize relative to target box, without a fixed background color.
            a = np.asarray(im.resize((SIDE, SIDE), Image.Resampling.BILINEAR))
            masks.append(a[:, :, 3] > 160); colors.append(a[:, :, :3]); ids.append(row['id'])
    return np.stack(colors), np.stack(masks), np.array(ids)


def rank(image, colors, masks, ids):
    scores = np.full(len(ids), np.inf)
    rgb = image.convert('RGB'); w, h = rgb.size
    # Small shifts accommodate imprecise unit rectangles; never read outside the crop.
    for margin in (0, .12, .22):
        for dx, dy in ((0,0),(-.06,0),(.06,0),(0,.06),(0,-.06)):
            l=max(0,round(w*(margin+dx))); t=max(0,round(h*(margin+dy)))
            r=min(w,round(w*(1-margin+dx))); b=min(h,round(h*(1-margin+dy)))
            a=np.asarray(rgb.crop((l,t,r,b)).resize((SIDE,SIDE),Image.Resampling.BILINEAR),dtype=np.float32)
            delta=a-colors
            # Compare chroma and brightness separately to reduce lighting mismatch.
            lum=delta.mean(axis=3); chroma=np.abs(delta-lum[:,:,:,None]).mean(axis=3)
            scores=np.minimum(scores,((chroma+.4*np.abs(lum))*masks).sum(axis=(1,2))/masks.sum(axis=(1,2)))
    result={}
    for i in np.argsort(scores): result.setdefault(str(ids[i]),round(float(scores[i]),3))
    return list(result.items())


if __name__ == '__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('bank',type=Path); p.add_argument('--build-from',type=Path);p.add_argument('--crop',type=Path)
    args=p.parse_args()
    if args.build_from:
        roster=json.loads((Path(__file__).resolve().parents[1]/'data/roster/s19.json').read_text(encoding="utf-8"))['units']
        c,m,ids=bank(args.build_from,roster); np.savez_compressed(args.bank,colors=c,masks=m,ids=ids)
    if args.crop:
        with np.load(args.bank,allow_pickle=False) as b: print(json.dumps(rank(Image.open(args.crop),**b)[:5]))
