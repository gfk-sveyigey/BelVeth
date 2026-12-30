"""Occupancy snapshots from a reviewed own-planning interval (fixed 852x480 geometry)."""
from math import dist
from scripts.m2_visual_features import BENCH,loc
from scripts.replay_move_vision import observe

ROWS=((167,234,54),(199,256,56),(232,222,58),(268,247,59))
CELLS=[(left+i*step,y+24) for y,left,step in ROWS for i in range(7)]


def occupied(image, excluded=()):
    if image.size!=(852,480):raise ValueError('unsupported camera')
    found=set()
    for p in observe(image):
        if p['area']!='board':continue
        xy=p['x'],p['y']
        if any(l<=xy[0]<=r and t<=xy[1]<=b for l,t,r,b in excluded):continue
        j=min(range(28),key=lambda i:dist(xy,CELLS[i]))
        if dist(xy,CELLS[j])<=21:found.add(j)
    return ''.join('1' if j in found else '?' for j in range(28))


def bench(bank,features):
    result=''
    for v in features:
        costs={key:min((sum((a-b)**2 for a,b in zip(x,v))/len(v) for x,label in bank if label==key),default=float('inf')) for key in '01'}
        key=min(costs,key=costs.get); other='1' if key=='0' else '0'
        result+=key if costs[key]<.008 and costs[key]<.65*costs[other] else '?'
    return result


def summarize(frames,own_planning,fielded=None,hidden_bench=()):
    """Caller verifies same round/view, count is independently read, never inferred from labels."""
    if not own_planning or len(frames)<2:return '?'*28,'?'*9
    def consensus(seq):return ''.join(a[0] if len(set(a))==1 else '?' for a in zip(*seq))
    board=''.join('1' if col[-1]=='1' and col.count('1')>=2 else '?' for col in zip(*(r[0] for r in frames))); seats=consensus([r[1] for r in frames])
    if fielded is not None and board.count('1')==fielded:board=board.replace('?','0')
    elif fielded is not None and board.count('1')>fielded:board='?'*28
    return board,''.join('?' if i in hidden_bench else v for i,v in enumerate(seats))


def from_image(im,bank,excluded=()):return occupied(im,excluded),bench(bank,[loc(im,*xy) for xy in BENCH])
