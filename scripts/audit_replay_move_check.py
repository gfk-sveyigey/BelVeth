"""Replay an existing recorded misclassification; do not feed labels to the check."""
import json
from pathlib import Path
from .replay_move_check import reconcile


def audit():
    read=lambda name:json.loads(Path(name).read_text())
    row=next(r for r in read('reports/m5/replay-move-v1/metrics.json')['train']['rows'] if r['match']=='honglian-30' and r['before_ms']==952200)
    pred,=row['predictions'];frames=read('data/position/visual-v1.json')['honglian30-round-3-6']; observations=sorted((int(t),0,v) for t,v in frames.items())
    return dict(match=row['match'],window=[row['before_ms'],row['after_ms']],prediction=pred,state_check=reconcile(pred,observations,row['after_ms'],0))

if __name__=='__main__':print(json.dumps(audit(),indent=2))
