"""Predict own HP loss, not winner. Separate games before fitting all parameters."""
import argparse,json,statistics
from pathlib import Path


def features(row):
    pixels=row['board_rgb'];avg=sum(pixels)/len(pixels)
    return [1.,row['stage']/5,row['hp_at_start']/100]+[(v-avg)/255 for v in pixels]


def fit(rows):
    w=[0.]*len(features(rows[0])); mu=statistics.mean(r['hp_at_start']-r['hp_after'] for r in rows)
    w[0]=mu
    for _ in range(600):
        grad=[0.]*len(w)
        for r in rows:
            x=features(r);err=sum(a*b for a,b in zip(x,w))-(r['hp_at_start']-r['hp_after'])
            for j,v in enumerate(x):grad[j]+=err*v/len(rows)
        w=[v-.04*(g+(.6*v if j else 0)) for j,(v,g) in enumerate(zip(w,grad))]
    return w,mu


def evaluate(rows):
    groups=sorted({r['game'] for r in rows});metrics={};models={}
    for test in groups:
        tr=[r for r in rows if r['game']!=test];te=[r for r in rows if r['game']==test]
        w,mu=fit(tr); models[test]=dict(trained_on=sorted({r['game'] for r in tr}),weights=w)
        rec=[]
        for r in te:
            target=r['hp_at_start']-r['hp_after'];pred=max(0,min(r['hp_at_start'],sum(a*b for a,b in zip(features(r),w))))
            rec.append(dict(round=f"{r['stage']}-{r['round']}",actual=target,predicted=pred,baseline=mu))
        metrics[test]=dict(n=len(te),mae=statistics.mean(abs(x['actual']-x['predicted']) for x in rec),baseline_mae=statistics.mean(abs(x['actual']-mu) for x in rec),rows=rec)
    return models,metrics

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--out',type=Path,required=True);out=p.parse_args().out;out.mkdir(parents=True,exist_ok=True)
    models,m=evaluate(json.loads(Path('data/m5/replay-fights.json').read_text()))
    for name,data in [('metrics',m),('checkpoint',models)]: (out/(name+'.json')).write_text(json.dumps(data,sort_keys=True,indent=2)+'\n')
    (out/'report.md').write_text('Real replay own HP loss, separate streamer dates. No promotion.\n\n'+'\n'.join(f"- {g}: {v['n']} rounds; MAE {v['mae']:.2f}, baseline {v['baseline_mae']:.2f}" for g,v in m.items())+'\n')
