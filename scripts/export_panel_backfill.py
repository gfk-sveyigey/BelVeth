"""Export small numerical descriptors only; leave private replay frames local."""
import argparse,json,gzip
from PIL import Image
from pathlib import Path
from .sidebar_events import CENTERS,read_frames
from .panel_rank_swap import LABELS,CAL,patches
from .opponent_panel_probe import frame

# Inclusive visible windows, row zero at top. No hero identity is a training target.
WINDOWS={1375:[(0,0,6,'level'),(7,0,10,'star'),(6,5,18,'star'),(1,9,22,'star'),(7,36,39,'star')],
 1075:[],1225:[(0,0,0,'star'),(6,0,3,'star'),(6,6,19,'star')],1450:[(5,0,5,'star'),(6,5,17,'star'),(6,28,39,'star')],
 1525:[(0,2,15,'star'),(5,2,16,'level'),(6,0,9,'star'),(7,29,39,'star')],1545:[(5,0,8,'star'),(0,18,31,'star')],
 1825:[(3,0,3,'level'),(4,1,14,'star'),(5,18,31,'star')]}
OWNERS={1375:'blue bronze white aqua self gold pink teal',1225:'blue bronze aqua white self gold pink teal',1450:'blue bronze white aqua self pink gold teal',1525:'blue bronze white self pink aqua gold teal',1545:'blue bronze white self pink aqua gold teal',1825:'bronze blue self white gold pink aqua teal'}

def desc(im,size):return list(im.resize(size,Image.Resampling.BOX).tobytes())

def export(clips,early):
    rows=[]
    def add(task,split,anchor,i,r,y,x):rows.append([task,split,anchor,i,r,y,x])
    for a,windows in WINDOWS.items():
        split='train' if a in (1375,1525) else 'test'
        for i,im in enumerate(read_frames(clips/f'{a}.mp4')):
            for r,c in enumerate(CENTERS):
                y=next((k for rr,b,e,k in windows if rr==r and b<=i<=e),'none')
                rect=im.crop((45,c-12,112,c+14)); x=desc(rect,(12,6))
                add('notice',split,a,i,r,y,x)
                if a in OWNERS and not(a==1525 and i==3):
                    add('owner',split,a,i,r,OWNERS[a].split()[r],desc(im.crop((156,c-7,170,c+8)),(5,5)))
    for a,labels in LABELS.items():
        for r,((_,hp),(_,text)) in enumerate(zip(labels,patches(clips,a))):
            add('hp','train' if a in CAL else 'test',a,1,r,str(hp or 'unknown'),desc(text,(12,7)))
    for a in (550,700,810,1300,2050,2125,2200,2275,625):
        im=Image.open(clips/f'{a}-2.png').convert('L')
        for r,y in enumerate((88,124)):
            add('hp','train' if a in (550,810,2125,625) else 'test',a,2,r,'unknown',desc(im.crop((810,y-3,822,y+4)),(12,7)))
    for t in range(2,68,5):
        im=frame(early,t); split='train' if t in (2,7,17,22,27,37,47,62) else 'test'
        add('panel',split,410,t,-1,'unknown' if t in (22,57,62) else 'board',desc(im,(8,24)))
    return rows

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('clips',type=Path);p.add_argument('early',type=Path);p.add_argument('out',type=Path);a=p.parse_args()
    a.out.write_bytes(gzip.compress(json.dumps(export(a.clips,a.early),separators=(',',':')).encode(),mtime=0))
