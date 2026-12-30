"""Fit P5 game A exemplars, compare against frozen reference policy on game B."""
from pathlib import Path
import json,argparse
from collections import Counter
if __package__:
    from .shop_guard import rank,decide
else:
    from shop_guard import rank,decide
def load(p):return json.loads(Path(p).read_text())
def main(out,dated=False):
    roster={u['id']:u['name'] for u in load('data/roster/s19.json')['units']}
    bank=[(c['8x6'],roster[r['id']]) for r in load('data/roster/shop-art-references.json') for c in r['features'].values()]
    hi=load('data/m2/shop8.json')
    for r in load('data/m2/observations-v1.json'):
        if r['labels']['shop']:
            bank.extend((x,y) for x,y in zip(hi[f"{r['part']}:{r['pts_ms']}"],r['labels']['shop']) if y!='?')
    guard=load('reports/m3/shop-refs/checkpoint.json')
    rows=load('data/roster/p5-shop.json')
    additions=[(x,y) for r in rows if r['part']=='p5a' for x,y in zip(r['features']['shop'],r['labels']['shop']) if y!='?']
    old={u['name'] for u in load('data/roster/shop-coverage.json')['units'] if u['fit_slots']}
    if dated:
        bank+=additions
        old|={y for _,y in additions if y!='_'}
        rows=load('data/roster/dec29-30-shop.json')
        additions=[(x,y) for r in rows if r['part'] in ('29a','30a') for x,y in zip(r['features']['shop'],r['labels']['shop']) if y!='?']
    extra=sorted({y for _,y in additions}-old-{'_'})
    metrics={'added_names':extra,'old_coverage':len(old),'new_coverage':len(old)+len(extra)}
    for name,b in [('before',bank),('after',bank+additions)]:
        c=Counter()
        for r in rows:
            if r['part'] not in (('29b','30b') if dated else ('p5b',)):continue
            for x,y in zip(r['features']['shop'],r['labels']['shop']):
                if y=='?':continue
                pred=decide(rank(b,x),guard['distance'],guard['ratio'])
                if y=='_':c['empty']+=1;c['empty_correct']+=pred==y;continue
                c['occupied']+=1;c['correct']+=pred==y;c['abstained']+=pred=='?'
        metrics[name]=c
    out.mkdir(exist_ok=True,parents=True)
    for k,val in [('checkpoint',{'bank':bank+additions,'guard':guard}),('metrics',metrics)]:
        (out/(k+'.json')).write_text(json.dumps(val,ensure_ascii=False,indent=1)+'\n')
    (out/'report.md').write_text('Split-game shop audit\n\n'+json.dumps(metrics,ensure_ascii=False)+'\n')
if __name__=='__main__':
    cli=argparse.ArgumentParser();cli.add_argument('--out',type=Path,default=Path('out'));cli.add_argument('--dated',action='store_true');args=cli.parse_args();main(args.out,args.dated)
