"""Same-clip notification-template probe; no chess-piece appearance classifier."""
import argparse
import json
import subprocess
from pathlib import Path
from PIL import Image
from .opponent_panel_probe import CENTERS, distance

# Reference frame (zero-based at 4 fps), row, local player alias, visible notification.
REFS=((2,0,'blue','level','8'),(2,7,'teal','star','约里克:2'),
      (15,1,'bronze','star','巴德:2'),(13,6,'pink','star','布隆:2'),(38,7,'teal','star','扎克:2'))


def read_frames(path):
    raw=subprocess.check_output(['ffmpeg','-loglevel','error','-i',str(path),'-vf','fps=4,crop=180:320:672:60','-f','rawvideo','-pix_fmt','rgb24','-'])
    size=180*320*3
    return [Image.frombytes('RGB',(180,320),raw[i:i+size]) for i in range(0,len(raw),size)]


def crops(im,row):
    y=CENTERS[row]
    return im.crop((50,y-7,88,y+10)), im.crop((156,y-7,170,y+8))


def episodes(hits):
    last={}; out=[]
    for frame,keys in enumerate(hits):
        for key in sorted(set(keys)):
            prior=last.get(key)
            if prior is None or frame-prior['last']>2:
                prior=dict(player=key[0],kind=key[1],detail=key[2],first=frame,last=frame,hits=0);out.append(prior)
            prior['last']=frame;prior['hits']+=1;last[key]=prior
    return [e for e in out if e['hits']>=2]


def templates(frames):
    return [(crops(frames[t],r),(uid,k,v)) for t,r,uid,k,v in REFS]


def probe(frames, bank=None):
    if bank is None:
        bank = templates(frames)
    hits=[]
    for im in frames:
        keys=[]
        for r in range(8):
            text,face=crops(im,r)
            score,key=min((distance(text,txt),key) for (txt,_),key in bank)
            avatar=next(ref for (_,ref),k in bank if k==key)
            if score<26 and distance(face,avatar)<38: keys.append(key)
        hits.append(keys)
    return dict(frames=len(frames),raw_hits=sum(map(len,hits)),events=episodes(hits))


if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('segment',type=Path);print(json.dumps(probe(read_frames(p.parse_args().segment)),indent=2,ensure_ascii=False))
