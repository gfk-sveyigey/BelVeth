"""Two-action shop-to-board experiment; fixed synthetic values, no combat model."""
import argparse,json,random
from pathlib import Path
from collections import Counter
from .trait_tradeoff import scenario,flags,apply,Action
from .micro_arena import Offer
from dataclasses import replace

def setup(seed):
    group,s,t,w=scenario(seed);r=random.Random(seed+410)
    target=next(iter(t[1]-set(s.board)));other=next(h for h in s.bench if h!=target)
    cost=1+(seed//5)%4;offers=[Offer(target,cost),Offer(other,1)];r.shuffle(offers)
    return group,replace(s,gold=4,bench=(None,),shop=tuple(offers)),t,w

def options(s,t,w,n):
    def ident(h):return '-' if h is None else ''.join(str(int(h in trait)) for trait in t)
    ctx=(n,w,s.gold,sorted(map(ident,s.board)),sorted(map(ident,s.bench)),sorted((ident(o.hero),o.cost) for o in s.shop if o))
    yield Action('wait',s.version),str((ctx,'wait'))
    if None in s.bench:
        for i,o in enumerate(s.shop):
            if o and o.cost<=s.gold:yield Action('buy',s.version,i),str((ctx,'buy',ident(o.hero),o.cost))
    for i,h in enumerate(s.bench):
        if h:
            for j,d in enumerate(s.board):yield Action('swap',s.version,i,j),str((ctx,'swap',ident(h),ident(d)))

def transition(s,a,t,w):
    end,receipt=apply(s,a);delta=sum((b-c)*v for b,c,v in zip(flags(end,t),flags(s,t),w));return end,10*(delta+end.gold-s.gold)-int(receipt=='swapped')

def optimum(s,t,w,n):
    values=[]
    for a,_ in options(s,t,w,n):
        end,reward=transition(s,a,t,w);values.append(reward+(optimum(end,t,w,n-1) if n>1 and a.kind!='wait' else 0))
    return max(values)

def rollout(q,seed,rng=None,greedy=False):
    group,s,t,w=setup(seed);score=0;history=[]
    for n in [2,1]:
        opts=list(options(s,t,w,n));a,k=(rng.choice(opts) if rng and rng.random()<.55 else max(opts,key=lambda pair:transition(s,pair[0],t,w)[1] if greedy else q.get(pair[1],0)))
        end,r=transition(s,a,t,w);score+=r;history.append(a.kind);done=n==1 or a.kind=='wait'
        if rng:
            target=r+(0 if done else max(q.get(key,0) for _,key in options(end,t,w,n-1)));q[k]=q.get(k,0)+.18*(target-q.get(k,0))
        s=end
        if done:break
    return score,history

def main(out):
    out.mkdir(parents=True,exist_ok=True);q={};rng=random.Random(912)
    for seed in range(18000):rollout(q,seed,rng)
    metrics={}
    for name in ['myopic','candidate']:
        ok=Counter();paths=Counter();regret=0
        for seed in range(5100000,5101000):
            g,s,t,w=setup(seed);best=optimum(s,t,w,2);score,path=rollout(q,seed,greedy=name=='myopic');ok[g]+=score==best;regret+=best-score;paths['+'.join(path)]+=1
        metrics[name]=dict(optimal=sum(ok.values()),total=1000,groups=ok,paths=paths,regret_tenths=regret)
    for key,val in [('metrics',metrics),('checkpoint',q)]: (out/(key+'.json')).write_text(json.dumps(val,sort_keys=True,indent=1)+'\n')
    (out/'report.md').write_text('Synthetic two-action evaluation\n\n'+'\n'.join(f"- {k}: {v['optimal']}/1000" for k,v in metrics.items())+'\n')
if __name__=='__main__':
    cli=argparse.ArgumentParser();cli.add_argument('--out',type=Path,default=Path('out'));main(cli.parse_args().out)
