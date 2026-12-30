"""Four independent CPU heads. No future-state or hero-name inputs."""
import gzip,json,random,argparse,math
from pathlib import Path
from collections import Counter,defaultdict
from .sidebar_events import episodes
from .sidebar_holdout import score
from .export_panel_backfill import WINDOWS,OWNERS


def vector(x):
    mean=sum(x)/len(x); scale=math.sqrt(sum((v-mean)**2 for v in x)) or 1
    return [(v-mean)/scale for v in x]+[1,mean/128]


def predict(weights,x):
    return max(weights,key=lambda k:sum(a*b for a,b in zip(weights[k],x)))


def fit(rows):
    rows=[(r[-2],vector(r[-1])) for r in rows]; rng=random.Random(614)
    w={k:[0.]*len(rows[0][1]) for k in sorted({k for k,_ in rows})}; pool=defaultdict(list)
    for k,x in rows:pool[k].append(x)
    for _ in range(1600):
        k=rng.choice(list(w)); x=rng.choice(pool[k]); other=predict(w,x)
        if k!=other:
            for j,v in enumerate(x): w[k][j]+=v;w[other][j]-=v
    return w


def run(data,out):
    rows=json.loads(gzip.decompress(data.read_bytes())); weights={};metrics={}; predictions={}
    for task in ('notice','owner','hp','panel'):
        tr=[r for r in rows if r[:2]==[task,'train']];te=[r for r in rows if r[:2]==[task,'test']];w=fit(tr);weights[task]=w; mat=defaultdict(Counter)
        for _,_,a,i,r,y,x in te:
            k=predict(w,vector(x));mat[y][k]+=1;predictions[task,a,i,r]=k
        metrics[task]=dict(train=len(tr),test=len(te),correct=sum(m[k] for k,m in mat.items()),confusion=mat)
    summary=Counter();clips={}
    for a in (1075,1225,1450,1545,1825):
        hits=[]
        for i in range(40):
            keys=[]
            for r in range(8):
                kind=predictions['notice',a,i,r];uid=predictions.get(('owner',a,i,r),'unknown')
                if kind!='none':keys.append((uid,kind,'unknown'))
            hits.append(keys)
        events=episodes(hits); truth=[(OWNERS[a].split()[r],k,b,e) for r,b,e,k in WINDOWS[a]]
        m=score(truth,events);clips[a]=dict(**m,events=events,truth=truth);summary.update(m)
    metrics['events']=dict(totals=summary,clips=clips);out.mkdir(parents=True,exist_ok=True)
    for k,v in [('checkpoint',weights),('metrics',metrics)]: (out/(k+'.json')).write_text(json.dumps(v,indent=1,sort_keys=True,ensure_ascii=False)+'\n')
    (out/'report.md').write_text('P1 same-match held-out clips; synthetic or real combat not evaluated.\n\n'+str(dict(summary))+'\n')

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--out',type=Path,required=True);args=p.parse_args();run(Path('data/panel/backfill.json.gz'),args.out)
