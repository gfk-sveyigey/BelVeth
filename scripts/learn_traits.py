"""First exact-state trait learner; no image features or imitation labels."""
import argparse,json,random
from pathlib import Path
from collections import Counter
from .micro_arena import State,Offer,Action
from .trait_task import contributors,apply,recommend

GROUPS=('buy_swap','bench_swap','buy_deploy','duplicate','poor','combat','met','capacity')
def scenario(seed):
    r=random.Random(seed);group=GROUPS[seed%8]
    a,b,c,x=r.sample('ABCDEFGH',4);members=frozenset((a,b,c))
    board=[a,x];bench=[None,x];gold=r.randint(3,6);cap=2
    if group=='bench_swap':bench[1]=b
    if group=='buy_deploy':board[1]=None
    if group=='duplicate':board[1]=a;bench[1]=c
    if group=='poor':gold=0
    if group=='met':board[1]=b
    if group=='capacity':cap=1;board[1]=None
    shop=[Offer(a,1),Offer(c,2),Offer(b,1),Offer(x,1)]
    for seq in (shop,board,bench):r.shuffle(seq)
    return group,State(gold,tuple(shop),tuple(bench),tuple(board),cap,planning=group!='combat'),members

def options(s,m):
    cur=contributors(s.board,m);needed=m-cur
    ctx=(s.planning,len(cur),s.capacity,None in s.board,None in s.bench,any(h in needed for h in s.bench),any(o and o.hero in needed and o.cost<=s.gold for o in s.shop))
    def key(*v):return '|'.join(map(str,ctx+v))
    yield Action('wait',s.version),key('wait')
    for i,o in enumerate(s.shop):
        if o:yield Action('buy',s.version,i),key('buy',o.hero in needed,o.cost)
    for i,h in enumerate(s.bench):
        if h is None:continue
        for j,d in enumerate(s.board):
            k='deploy' if d is None else 'swap'
            yield Action(k,s.version,i,j),key(k,h in needed,d in cur and s.board.count(d)==1)

def episode(q,seed,rng=None,rule=False):
    group,s,m=scenario(seed);gold=s.gold;left=len(contributors(s.board,m));invalid=0
    for i in range(3):
        opts=list(options(s,m));a,k=(rng.choice(opts) if rng and rng.random()<.32 else max(opts,key=lambda p:q.get(p[1],0)))
        if rule:a=recommend(s,m,2)
        n,receipt=apply(s,a);count=len(contributors(n.board,m));won=count>=2;wait=a.kind=='wait'
        invalid+=receipt in ('illegal','outside_planning','stale');done=wait or won or i==2
        # Reward from actual state and receipt, not reference actions or scenario group.
        reward=(0 if wait else -0.3)-(s.gold-n.gold)+6*(count-left)-3*(n==s and not wait)
        if rng:
            future=0 if done else max(q.get(z,0) for _,z in options(n,m))
            q[k]=q.get(k,0)+.15*(reward+.92*future-q.get(k,0))
        if done:
            blocked=group in ('poor','combat','met','capacity')
            ok=(wait and i==0) if blocked else won and invalid==0
            return group,bool(ok),gold-n.gold,invalid
        s=n;left=count

def main(out):
    out.mkdir(exist_ok=True,parents=True);q={};rng=random.Random(74)
    for seed in range(24000):episode(q,seed,rng)
    stats={}
    for name,model in [('initial',{}),('candidate',q),('rule',{})]:
        by=Counter();spent=invalid=0
        for seed in range(3000000,3000800):
            g,ok,c,i=episode(model,seed,rule=name=='rule');by[g]+=ok;spent+=c;invalid+=i
        stats[name]=dict(success=sum(by.values()),total=800,group_success=by,spent=spent,invalid=invalid)
    for k,val in [('metrics',stats),('initial',{}),('checkpoint',q)]:
        (out/(k+'.json')).write_text(json.dumps(val,sort_keys=True,indent=1)+'\n')
    (out/'report.md').write_text('Synthetic trait task, 100 held seeds per group.\n\n'+'\n'.join(f"- {k}: {s['success']}/800, spent {s['spent']}" for k,s in stats.items())+'\n')
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--out',type=Path,default=Path('out'));main(p.parse_args().out)
