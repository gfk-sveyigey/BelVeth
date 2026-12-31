"""Rank possible units below horizontal health bars. Output is unverified retrieval only."""
import argparse
import gzip
import json
from pathlib import Path
import numpy as np
from PIL import Image
from scripts.train_unit_appearance import model, top, SIZE, OUT, torch


def boxes(frame):
    # Coordinates in normalized 480x270 previews; exclude shop, benches and panels.
    a = np.asarray(frame)[37:174, 81:362].astype('int16')
    r,g,b = a.transpose(2,0,1)
    mask = ((g>96)&(g>r+42)&(g>b+36)) | ((r>88)&(r>g+49)&(r>b+43))
    edges = np.diff(np.pad(mask.astype('int8'), ((0,0),(1,1))),axis=1)
    starts=np.argwhere(edges==1); ends=np.argwhere(edges==-1)
    selected=[]
    for y,x,n in np.column_stack((starts,ends[:,1]-starts[:,1])):
        if not 11<=n<=25:continue
        cx=int(81+x+n//2); cy=int(37+y)
        if any(abs(cx-u)<9 and abs(cy-v)<6 for u,v in selected):continue
        selected.append((cx,cy))
    return [(x-10,y+2,x+11,y+28) for x,y in selected]


def run(cache, output):
    torch.set_num_threads(2)
    with np.load(OUT/'appearance-cpu.npz',allow_pickle=False) as z:
        ids=list(z['class_ids']);net=model(len(ids));net.load_state_dict({k:torch.from_numpy(z[k]) for k in net.state_dict()});net.eval()
    with gzip.open(output,'wt') as f:
        for p in sorted(cache.glob('*.json')):
            m=json.loads(p.read_text())['data'];w,h=m['img_x_size'],m['img_y_size'];nx,ny=m['img_x_len'],m['img_y_len']
            for j in range(0,len(m['index']),nx*ny):
                with Image.open(cache/f'{p.stem}-{j//(nx*ny)}.jpg') as im:
                    sheet=im.convert('RGB')
                batch=[]; rows=[]
                for k,t in enumerate(m['index'][j:j+nx*ny]):
                    x=k%nx*w;y=k//nx*h
                    frame=sheet.crop((x,y,x+w,y+h)).resize((480,270))
                    for box in boxes(frame):
                        batch.append(np.asarray(frame.crop(box).resize((SIZE,SIZE),Image.Resampling.BILINEAR)));rows.append([p.stem,j+k,t,box])
                if batch:
                    for row,ranks in zip(rows,top(net,np.stack(batch))):
                        f.write(json.dumps(row+[[ids[i] for i in ranks[:5]]],separators=(',',':'))+'\n')


if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('cache',type=Path);ap.add_argument('output',type=Path);args=ap.parse_args();run(args.cache,args.output)
