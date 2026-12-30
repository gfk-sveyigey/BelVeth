"""Use recorded sale prices (roster) and visible P1 shops; not official shop odds."""
import json
from collections import defaultdict,Counter
from pathlib import Path

def build():
    load=lambda p:json.loads(Path(p).read_text())
    costs=defaultdict(set)
    for u in load('data/roster/s19.json')['units']: costs[u['name']].add(u['cost'])
    hist=defaultdict(Counter);seen=set();check=[]
    for row in load('data/m2/observations-v1.json'):
        l=row['labels']; shop=l.get('shop'); stage=l.get('round'); part=row['part']
        if not shop or not stage:continue
        key=(part,stage,tuple(shop))
        if key in seen:continue
        seen.add(key)
        if part=='p1':
            for h in shop:
                if len(costs[h])==1:hist[stage.split('-')[0]][next(iter(costs[h]))]+=1
    events=load('data/m2/p3-events.json')
    for a,b in zip(events,events[1:]):
        if a['action'].startswith('buy:') and b['pts_ms']-a['pts_ms']<5000:
            hero=a['labels']['shop'][int(a['action'][4:])]; delta=a['labels']['gold']-b['labels']['gold']
            check.append(dict(hero=hero,delta=delta,roster=sorted(costs[hero]),match=costs[hero]=={delta}))
    return dict(shop_visible_cost_counts=hist,held_out_purchase_checks=check,patch='19.2 reference, exact replay build unknown',combat_verified=False)

if __name__=='__main__': print(json.dumps(build(),ensure_ascii=False,sort_keys=True,indent=2))
