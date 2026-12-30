"""Audit observed shop labels against a pinned roster. Does not train on P3."""
import json
from collections import defaultdict,Counter
from pathlib import Path

def read(path):return json.loads(Path(path).read_text())

def audit(roster,train,audit_rows):
    names=defaultdict(list)
    for u in roster['units']:names[u['name']].append(u['id'])
    aliases={'烈娜塔':'烈娜塔·戈拉斯克'}
    counts=defaultdict(Counter);unresolved=defaultdict(Counter)
    for split,rows,allowed in [('fit',train,{'p1','p2'}),('audit',audit_rows,{'p3'})]:
        for r in rows:
            if r['part'] not in allowed:raise ValueError('split')
            for raw in r['labels'].get('shop') or []:
                if raw in ('_','?'):continue
                ids=names.get(aliases.get(raw,raw),[])
                if len(ids)!=1:unresolved[raw][split]+=1
                else:counts[ids[0]][split]+=1
    return {'units':[dict(**u,fit_slots=counts[u['id']]['fit'],audit_slots=counts[u['id']]['audit'],
                          shop_evidence='observed_in_video' if counts[u['id']] else 'not_verified',
                          acquisition_rule=None) for u in roster['units']],
            'unresolved':unresolved,'aliases':aliases}

if __name__=='__main__':
    d=Path('data/m2')
    result=audit(read('data/roster/s19.json'),read(d/'observations-v1.json'),
                 read(d/'p3-audit.json')+read(d/'p3-events.json'))
    Path('data/roster/shop-coverage.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
