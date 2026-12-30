"""Policy search with separate selection and paired test seeds, no online promotion."""
import argparse,json,random,statistics,math
from pathlib import Path
from .m5_arena import game

OLD=(16,45,6,1);BASES=[(0,25,8,0),(10,50,7,1),(25,60,6,0),(35,20,8,1),OLD]

def compare_run(seed,candidate,pool,opening):
    rng=random.Random(seed+713);slot=rng.randrange(8);players=rng.choices(pool,k=8);players[slot]=candidate
    return game(seed,players,opening).index(slot)+1


def interval(values):
    mean=statistics.mean(values);d=1.96*statistics.stdev(values)/math.sqrt(len(values));return [mean-d,mean+d]


def train(out):
    rng=random.Random(292); candidates=[OLD]+[(rng.choice([0,5,10,20,30]),rng.choice([0,20,40,60,80]),rng.choice([4,6,8]),rng.randrange(2)) for _ in range(23)]
    ranked=sorted(set(candidates),key=lambda w:statistics.mean(compare_run(s,w,BASES,(5,15,25)[s%3]) for s in range(40)))
    pool=BASES+ranked[:3]; best=min(ranked[:5],key=lambda w:statistics.mean(compare_run(s,w,pool,(5,15,25)[s%3]) for s in range(2000,2060)))
    rows=[]
    for s in range(60000,60450):
        opening=(5,15,25)[s%3];rows.append([s,opening,compare_run(s,OLD,pool,opening),compare_run(s,best,pool,opening)])
    dif=[b-a for _,_,a,b in rows];top=[int(b<=4)-int(a<=4) for _,_,a,b in rows]
    metrics=dict(n=len(rows),old_mean=statistics.mean(r[2] for r in rows),new_mean=statistics.mean(r[3] for r in rows),old_top4=statistics.mean(r[2]<=4 for r in rows),new_top4=statistics.mean(r[3]<=4 for r in rows),paired_rank_ci=interval(dif),paired_top4_ci=interval(top),groups={str(g):statistics.mean(b-a for _,o,a,b in rows if o==g) for g in (5,15,25)},promoted=False)
    out.mkdir(parents=True,exist_ok=True)
    for name,data in [('checkpoint',dict(candidate=best,rollback=OLD,opponents=pool)),('metrics',metrics),('paired',rows)]:
        (out/(name+'.json')).write_text(json.dumps(data,indent=1,sort_keys=True)+'\n')
    (out/'report.md').write_text('Eight-seat approximate arena; no promotion.\n\n'+str(metrics)+'\n')

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--out',type=Path,required=True);train(p.parse_args().out)
