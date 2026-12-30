"""Resolve frame observations without event labels, hero names or manually selected coordinates."""
from itertools import combinations
from math import hypot


def distance(a,b): return hypot(a['x']-b['x'],a['y']-b['y'])


def appearance(a,b,mode):
    def vec(p):
        v=p['rgb']
        if mode=='raw':return v
        if mode=='mean':return [sum(v[i::3])/12 for i in range(3)]
        return [v[k]-v[k//3*3+1] for k in range(len(v))]
    x,y=vec(a),vec(b)
    return sum(abs(i-j) for i,j in zip(x,y))/len(x)



def location(p): return {'area':p['area'],'xy':[p['x'],p['y']]}


def assign(costs,limit):
    """Minimum-cost one-to-one assignment; one spare rejection column per source."""
    n=len(costs); real=len(costs[0]); m=real+n
    table=[[v if v<limit else limit+1 for v in row]+[limit]*n for row in costs]
    u=[0.]*(n+1);v=[0.]*(m+1);p=[0]*(m+1);prev=[0]*(m+1)
    for i in range(1,n+1):
        p[0]=i;j=0;slack=[float('inf')]*(m+1);used=[False]*(m+1)
        while True:
            used[j]=True;k=p[j];step=float('inf');nxt=0
            for h in range(1,m+1):
                if used[h]:continue
                c=table[k-1][h-1]-u[k]-v[h]
                if c<slack[h]:slack[h]=c;prev[h]=j
                if slack[h]<step:step=slack[h];nxt=h
            for h in range(m+1):
                if used[h]:u[p[h]]+=step;v[h]-=step
                else:slack[h]-=step
            j=nxt
            if not p[j]:break
        while j:
            h=prev[j];p[j]=p[h];j=h
    result=[-1]*n
    for h in range(1,real+1):
        if p[h]:result[p[h]-1]=h-1
    return result


def compare(before,after,params,middle=None):
    """Unordered swap endpoints; no-op is not inferred from an unobserved drag."""
    if not before or not after:return []
    costs=[[appearance(a,b,params['feature'])+(params['move_cost'] if distance(a,b)>22 else 0)
            for b in after] for a in before]
    assignment=assign(costs,params['max_cost'])
    moves=[(a,after[j]) for a,j in zip(before,assignment) if j>=0 and distance(a,after[j])>22]
    results=[]; consumed=set()
    for (i,(a,b)),(j,(c,d)) in combinations(enumerate(moves),2):
        if i in consumed or j in consumed:continue
        if distance(a,d)<=22 and distance(c,b)<=22:
            kind='board_board_swap' if a['area']==b['area']=='board' else ('bench_bench_swap' if a['area']==b['area']=='bench' else 'bench_board_swap')
            results.append(dict(action=kind,source=location(a),target=location(b),direction='unordered'));consumed.update((i,j))
    for i,(a,b) in enumerate(moves):
        if i in consumed:continue
        occupied=any(distance(b,c)<=22 for c in before)
        kind=('unresolved_displacement' if occupied else a['area']+'_move_to_'+('empty' if a['area']==b['area'] else b['area']))
        results.append(dict(action=kind,source=location(a),target=location(b),direction='observed'))
    if not results and middle and len(before)==len(after) and all(any(distance(a,b)<16 for b in after) for a in before):
        votes=[]
        for m in middle:
            a=min(before,key=lambda p:distance(p,m));b=min(after,key=lambda p:distance(p,m))
            if max(distance(a,m),distance(b,m))<=16:
                votes.append((m['yellow']-max(a['yellow'],b['yellow']),m))
        if votes:
            votes.sort(key=lambda t:-t[0]);gain,m=votes[0]
            if gain>=35 and (len(votes)==1 or gain-votes[1][0]>=15):
                results.append(dict(action='grid_no_net_move',source=location(m),target=location(m),direction='observed'))
    return results
