"""CPU-only episodic Q-learning using micro_arena receipts; no video or client."""
import argparse
import json
import random
from collections import Counter
from dataclasses import replace
from pathlib import Path

if __package__:
    from .micro_arena import Action, Offer, State, baseline, step
else:
    from micro_arena import Action, Offer, State, baseline, step

GROUPS = ("buy", "deploy", "poor", "unknown", "absent", "bench_full", "capacity", "combat")

def scenario(seed):
    rng = random.Random(seed)
    group = GROUPS[seed % len(GROUPS)]
    goal = rng.choice(("A","B","C","D"))
    other = goal.lower()
    cost = rng.randint(1,5)
    shop = [Offer(other,rng.randint(1,5)) for _ in range(5)]
    slot = rng.randrange(5)
    shop[slot] = Offer(goal,cost)
    bench = [None,other,None]
    board = [None,other,None,None]
    rng.shuffle(bench)
    rng.shuffle(board)
    s = State(cost+rng.randrange(5),tuple(shop),tuple(bench),tuple(board),rng.randint(2,4))
    if group=="deploy":
        bench[bench.index(None)] = goal
        s = replace(s,bench=tuple(bench))
    elif group=="poor": s=replace(s,gold=cost-1)
    elif group=="unknown": s=replace(s,gold=None)
    elif group=="absent":
        shop[slot]=None
        s=replace(s,shop=tuple(shop))
    elif group=="bench_full": s=replace(s,bench=(other,)*3)
    elif group=="capacity": s=replace(s,capacity=1)
    elif group=="combat": s=replace(s,planning=False)
    return group,goal,s

def options(s,g):
    # Symmetry sharing across shop and bench positions; no correctness masking.
    context=(int(s.planning),int(sum(x is not None for x in s.board)<s.capacity),
             int(None in s.bench),int(g in s.bench))
    offers=[o for o in s.shop if o and o.hero==g]
    available=int(any(s.gold is not None and s.gold>=o.cost for o in offers))
    def key(*fields):return ':'.join(map(str,(*context,available,*fields)))
    yield Action("wait",s.version),key("w")
    for i,o in enumerate(s.shop):
        yield Action("buy",s.version,i),key("b",int(bool(o and o.hero==g)),int(bool(o and s.gold is not None and s.gold>=o.cost)))
    for i,h in enumerate(s.bench):
        for j,v in enumerate(s.board):
            yield Action("deploy",s.version,i,j),key("d",int(h==g),int(v is None))

def choose(q,s,g,rng=None):
    opts=list(options(s,g))
    if rng and rng.random()<0.35:return rng.choice(opts)
    return max(opts,key=lambda ak:q.get(ak[1],0))

def run(q,seed,rng=None,rule=False,penalize_detour=False):
    group,g,s=scenario(seed)
    bad=illegal=0
    for i in range(3):
        a,k=choose(q,s,g,rng) if not rule else (baseline(s,g),None)
        n,receipt=step(s,a)
        won=g in n.board
        blocked=group not in ("buy","deploy")
        stop=won or a.kind=="wait" or i==2
        wrong=receipt=="bought" and s.shop[a.slot].hero!=g
        bad+=wrong
        invalid=receipt not in ("bought","deployed","waited")
        illegal+=invalid
        reward=8 if won else (2 if blocked and i==0 else -2) if receipt=="waited" else -3 if wrong or invalid else -1
        # This short task forbids moving unrelated units just to clear bench space.
        if penalize_detour and receipt=="deployed" and s.bench[a.slot]!=g:
            reward=-8
        if rng:
            future=0 if stop else max(q.get(z,0) for _,z in options(n,g))
            q[k]=q.get(k,0)+0.15*(reward+.9*future-q.get(k,0))
        if stop:
            return group, bool((won if not blocked else i==0 and receipt=="waited") and not bad and not illegal),bad,illegal
        s=n

def main(out):
    out.mkdir(exist_ok=True,parents=True)
    def save(name,data):(out/name).write_text(json.dumps(data,sort_keys=True,indent=1)+'\n')
    q={};save("initial.json",q)
    rng=random.Random(117)
    for seed in range(16000):run(q,seed,rng)
    save("checkpoint.json",q)
    stats={}
    for name,model in (("initial",{}),("candidate",q),("rule",{})):
        by={g:[0,0] for g in GROUPS};errors=Counter()
        for seed in range(1000000,1000800):
            g,ok,w,i=run(model,seed,rule=name=="rule")
            by[g][0]+=ok;by[g][1]+=1
            errors["wrong_buys"]+=w;errors["invalid_actions"]+=i
        stats[name]=dict(groups=by,success=sum(x[0] for x in by.values()),total=800,**errors)
    save("metrics.json",stats)
    (out/"report.md").write_text("Local synthetic short task; not video or gameplay.\n\n"+'\n'.join(f"- {k}: {s['success']}/800; wrong buys {s['wrong_buys']}; invalid actions {s['invalid_actions']}" for k,s in stats.items())+'\n')
if __name__=="__main__":
    cli=argparse.ArgumentParser();cli.add_argument("--out",type=Path,default=Path("out"));main(cli.parse_args().out)
