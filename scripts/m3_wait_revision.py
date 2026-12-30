"""Compare the frozen v1 policy, a matched continuation, and the revised reward."""
import argparse,json,random
from pathlib import Path
if __package__:
    from . import m3_interaction as m
else:
    import m3_interaction as m

def main(out):
    out.mkdir(parents=True,exist_ok=True)
    old=json.loads(Path("reports/m3/interaction-v1/checkpoint.json").read_text())
    def save(name,x):(out/name).write_text(json.dumps(x,sort_keys=True,indent=1)+"\n")
    models={"previous":old}
    for name,revised in [("unchanged_reward",False),("candidate",True)]:
        q=old.copy()
        rng=random.Random(119)
        for seed in range(16000,32000):m.run(q,seed,rng,penalize_detour=revised)
        models[name]=q
    save("checkpoint.json",models["candidate"])
    stats={}
    for name,q in {**models,"rule":{}}.items():
        by={g:[0,0] for g in m.GROUPS}
        wrong=invalid=0
        for seed in range(2000000,2000800):
            g,ok,w,i=m.run(q,seed,rule=name=="rule")
            by[g][0]+=ok;by[g][1]+=1
            wrong+=w;invalid+=i
        stats[name]=dict(groups=by,success=sum(z[0] for z in by.values()),wrong_buys=wrong,invalid_actions=invalid,total=800)
    save("metrics.json",stats)
    (out/"report.md").write_text("M3 synthetic exact-state waiting regression\n\n"+'\n'.join(f"- {k}: {v['success']}/800; bench full {v['groups']['bench_full'][0]}/100" for k,v in stats.items())+'\n')
if __name__=="__main__":
    cli=argparse.ArgumentParser();cli.add_argument("--out",type=Path,default=Path("out"));main(cli.parse_args().out)
