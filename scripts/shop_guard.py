"""Calibrate open-set abstention by holding out whole games within P1/P2."""
import argparse,json
from collections import Counter
from pathlib import Path
if __package__:
    from . import m3_replay_probe as replay
else:
    import m3_replay_probe as replay
v=replay.vision

def rank(bank,x):
    scores={}
    for y,h in bank:
        scores[h]=min(scores.get(h,float("inf")),v.dist(y,x))
    top=sorted((d,h) for h,d in scores.items())
    return top[0][1],top[0][0],top[0][0]/max(top[1][0],1e-12)

def decide(match,cap,ratio):
    h,d,r=match
    return h if h=="_" or d<=cap and r<=ratio else "?"

def calibrate(rows, references=()):
    if {r['part'] for r in rows}!={'p1','p2'}:raise ValueError("calibration games")
    val=[]
    for hold in ['p1','p2']:
        bank=[(x,h) for r in rows if r['part']!=hold for x,h in zip(r['features']['shop'],r['labels']['shop'] or []) if h!='?']+list(references)
        for r in rows:
            if r['part']==hold:
                for x,h in zip(r['features']['shop'],r['labels']['shop'] or []):
                    if h not in ('_','?'):val.append((rank(bank,x),h))
    def loss(params):
        pred=[(decide(m,*params),h) for m,h in val]
        return sum(0 if p==h else 1 if p=='?' else 4 for p,h in pred)
    return min(((c,r) for c in [.0005,.001,.002,.004,.008,.016,1] for r in [.3,.5,.7,.85,1]),key=loss)

def main(out, high_resolution=False, with_refs=False):
    load=lambda p:json.loads(Path(p).read_text())
    train=load('data/m2/observations-v1.json')
    hi=load('data/m2/shop8.json') if high_resolution else {}
    def upgrade(r):
        if high_resolution and r['labels']['shop'] is not None:
            r['features']['shop']=hi[f"{r['part']}:{r['pts_ms']}"]
    for r in train:upgrade(r)
    refs=[]
    if with_refs:
        assert high_resolution
        names={u["id"]:u["name"] for u in load("data/roster/s19.json")["units"]}
        refs=[(crop["8x6"],names[u["id"]]) for u in load("data/roster/shop-art-references.json") for crop in u["features"].values()]
    cap,ratio=calibrate(train,refs)
    m=load('reports/m2/multigame/checkpoint.json');q=load('reports/m3/wait-revision/checkpoint.json')
    bank=v.fit_visual(train)['shop'] if high_resolution else m['vision']['shop']
    bank=bank+refs
    by_hero={}
    actions=Counter();before=Counter();fields=Counter();queue=Counter()
    for row in load('data/m2/p3-audit.json')+load('data/m2/p3-events.json'):
        f=row['features'];p=v.predict_visual(m['vision'],f)
        upgrade(row)
        if high_resolution and row['labels']['shop'] is None:continue # out-of-scope hidden shop; no labelled probes here
        if p['visible']:p['shop']=[v.nearest(bank,x) for x in f['shop']]
        old=p.copy()
        if p['visible']:p['shop']=[decide(rank(bank,x),cap,ratio) for x in f['shop']]
        for truth,b,a in zip(row['labels']['shop'] or [],old['shop'] or ['?']*5,p['shop'] or ['?']*5):
            if truth in ('?','_'):continue
            z=by_hero.setdefault(truth,[0,0,0]);z[0]+=a==truth;z[1]+=1;z[2]+=a=='?'
            fields['total']+=1;fields['correct_before']+=b==truth;fields['correct_after']+=a==truth
            fields['abstained']+=a=='?'
            if a!=truth:queue[truth]+=1
        if not row.get('grid'):continue
        grid=''.join(v.nearest(m['gridbank'],x) for x in row['grid_features'])
        truth=replay.state(row['labels'],row['grid'])
        for goal in replay.GOALS:
            for s,c in [(old,before),(p,actions)]:
                c[replay.probe(q,truth,replay.state(s,grid),goal)]+=1
    out.mkdir(parents=True,exist_ok=True)
    for name,obj in [('checkpoint',dict(distance=cap,ratio=ratio)),('metrics',dict(before=before,guarded=actions,occupied=fields,training_priorities=queue,**({'by_hero':by_hero} if with_refs else {})))]:
        (out/(name+'.json')).write_text(json.dumps(obj,ensure_ascii=False,indent=2)+'\n')
    (out/'report.md').write_text(f"Frozen P3 regression (not fresh evaluation): {dict(actions)}\n")
if __name__=="__main__":
    cli=argparse.ArgumentParser();cli.add_argument('--out',type=Path,default=Path('out'));cli.add_argument('--shop8',action='store_true');cli.add_argument('--refs',action='store_true');args=cli.parse_args();main(args.out,args.shop8,args.refs)
