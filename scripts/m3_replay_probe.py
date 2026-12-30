"""Frozen perception → policy purchase probes. Controlled capacity, not live TFT."""
import argparse, hashlib, json
from pathlib import Path
from collections import Counter
if __package__:
    from . import m2_video_learning as vision, m3_interaction as policy
else:
    import m2_video_learning as vision, m3_interaction as policy

# External task prompts fixed for all frames, not inferred from observed actions.
GOALS=("莉莉娅","凯南","佐伊","奥拉夫","纳尔","塔里克","内瑟斯")
def state(obs,grid):
    # All offers cost 1 in this isolated task, independent of identity. Occupied
    # pieces have no identifiable name: never offer to move an existing piece.
    def cells(bits):return tuple(None if b=="0" else "occupied_unknown" for b in bits)
    return policy.State(obs["gold"],tuple(None if h=="_" else policy.Offer(h,1)
        for h in (obs["shop"] or [])),cells(obs["bench"]),cells(grid),4,
        planning=obs["phase"]=="planning" and obs["visible"])

def probe(q,truth,pred,goal):
    a,_=policy.choose(q,pred,goal)
    ideal=policy.baseline(truth,goal)
    if a.kind=="deploy":return "unverified_deploy"
    if a.kind=="wait":
        if ideal.kind=="buy":return "missed_buy"
        if any(o and o.hero=="?" for o in truth.shop):return "unscorable"
        return "correct_wait"
    n,receipt=policy.step(truth,a)
    if receipt!="bought":return "invalid_buy"
    h=truth.shop[a.slot].hero
    if h=="?":return "unscorable"
    return "correct_buy" if h==goal else "wrong_buy"

def main(out):
    paths=[Path(x) for x in ("reports/m2/multigame/checkpoint.json","reports/m3/wait-revision/checkpoint.json","data/m2/p3-events.json")]
    m,q,rows=[json.loads(p.read_text()) for p in paths]
    counts={k:Counter() for k in ("oracle","pipeline")};detail=[]
    for r in rows:
        if r["grid"] is None:continue
        p=vision.predict_visual(m["vision"],r["features"])
        grid="".join(vision.nearest(m["gridbank"],v) for v in r["grid_features"])
        t=state(r["labels"],r["grid"]);s=state(p,grid)
        for goal in GOALS:
            record={"ms":r["pts_ms"],"goal":goal}
            for k,inp in [("oracle",t),("pipeline",s)]:
                result=probe(q,t,inp,goal);counts[k][result]+=1;record[k]=result
            detail.append(record)
    out.mkdir(parents=True,exist_ok=True)
    result=dict(inputs={str(p):hashlib.sha256(p.read_bytes()).hexdigest() for p in paths},counts=counts,probes=detail)
    (out/"metrics.json").write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n")
    (out/"report.md").write_text("Frozen replay purchase audit; controlled cost and capacity.\n\n"+json.dumps(counts,ensure_ascii=False)+"\n")
if __name__=="__main__":
    cli=argparse.ArgumentParser();cli.add_argument("--out",type=Path,default=Path("out"));main(cli.parse_args().out)
