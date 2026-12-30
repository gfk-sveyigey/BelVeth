"""One-step swaps: synthetic two-trait priorities, no vision or combat estimates."""
import argparse,json,random
from pathlib import Path
from collections import Counter
from .trait_task import contributors,apply,recommend
from .micro_arena import State,Action

GROUPS=('protect','switch','equal','spare','shared')
def scenario(seed):
    r=random.Random(seed);a,b,c,d,x=r.sample('ABCDEFGHIJ',5);group=GROUPS[seed%5]
    board=[a,b];bench=[c,x];r.shuffle(bench)
    if group=='spare':board.append(d)
    r.shuffle(board)
    old={a,b};new={a,c}
    if group=='shared':old.add(c)
    weights={'protect':(4,1),'switch':(1,4),'equal':(2,2),'spare':(4,1),'shared':(4,1)}[group]
    return group,State(0,(),tuple(bench),tuple(board),len(board)),(old,new),weights

def flags(s,traits):return tuple(int(len(contributors(s.board,t))>=2) for t in traits)
def choices(s,traits,w):
    acts=[Action('wait',s.version)]+[Action('swap',s.version,i,j) for i in range(len(s.bench)) for j in range(len(s.board))]
    for a in acts:
        # Only membership and visible pre-action lineup; no reward or oracle labels.
        key=[*w,a.kind]
        if a.kind=='swap':
            for t in traits:
                key.extend([len(contributors(s.board,t)),s.bench[a.slot] in t,s.board[a.dest] in t])
        yield a,'|'.join(map(str,key))

def outcome(s,a,t,w):
    n,receipt=apply(s,a);f=flags(n,t)
    return sum(v*k for v,k in zip(f,w))-.1*(receipt=='swapped'),f

def main(out):
    out.mkdir(parents=True,exist_ok=True);q={};rng=random.Random(82)
    for seed in range(12000):
        _,s,t,w=scenario(seed);opts=list(choices(s,t,w));a,k=rng.choice(opts) if rng.random()<.5 else max(opts,key=lambda p:q.get(p[1],0))
        score,_=outcome(s,a,t,w);q[k]=q.get(k,0)+.2*(score-q.get(k,0))
    metrics={}
    for name in ('wait','single_trait_rule','candidate','two_trait_oracle'):
        ok=Counter();swaps=lost=0
        for seed in range(4000000,4001000):
            g,s,t,w=scenario(seed);opts=list(choices(s,t,w));results=[outcome(s,a,t,w) for a,_ in opts];best=max(v for v,_ in results)
            if name=='wait':a=opts[0][0]
            elif name=='single_trait_rule':a=recommend(s,t[1],2)
            elif name=='candidate':a=max(opts,key=lambda p:q.get(p[1],0))[0]
            else:a=opts[max(range(len(opts)),key=lambda i:results[i][0])][0]
            score,f=outcome(s,a,t,w);ok[g]+=score==best;swaps+=a.kind=='swap';lost+=not f[0]
        metrics[name]=dict(optimal=sum(ok.values()),total=1000,groups=ok,swaps=swaps,old_trait_lost=lost)
    for k,v in [('metrics',metrics),('checkpoint',q)]: (out/(k+'.json')).write_text(json.dumps(v,sort_keys=True,indent=1)+'\n')
    (out/'report.md').write_text('Synthetic one-step two-trait swaps\n\n'+'\n'.join(f"- {k}: {v['optimal']}/1000" for k,v in metrics.items())+'\n')
if __name__=='__main__':
    cli=argparse.ArgumentParser();cli.add_argument('--out',type=Path,default=Path('out'));main(cli.parse_args().out)
