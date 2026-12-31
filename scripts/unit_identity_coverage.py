"""Per-ID evidence ledger: possessing a reference does not imply real accuracy."""
from pathlib import Path
import json


def coverage(root):
    read=lambda p:json.loads((root/p).read_text())
    m=read('data/identity/v1.json'); ref={r['id'] for r in read('data/identity/models-19.2.json')['units']}; audit=read('reports/m2/unit-reference-v1/appearance-audit.json'); rows=[]
    for u in read('data/roster/s19.json')['units']:
        k=u['id'];gold=[r for r in audit['replay'] if r['truth']==k];hold=[r for r in gold if r['area']=='board' and r['split']=='holdout'];rows.append(dict(id=k,name=u['name'],asset_present=k in ref,synthetic_top1_of_four=audit['synthetic_per_id'][k],own_board=sum(r['area']=='board' and r['view']=='own' for r in gold),opponent_board=sum(r['area']=='board' and r['view'] in ('opponent_scout','opponent_combat') for r in gold),bench=sum(r['area']=='bench' for r in gold),holdout_board_n=len(hold),holdout_board_top1=sum(r['rank']==1 for r in hold) if hold else None))
    assert len(m['samples'])==len(audit['replay'])
    return rows


if __name__=='__main__':print(json.dumps(coverage(Path(__file__).resolve().parents[1]),indent=2,ensure_ascii=False))
