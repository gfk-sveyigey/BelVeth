"""Separate experiment: fit P1+P2, audit P3 only. Never promote on this report."""
import argparse,json,hashlib
from pathlib import Path
from collections import Counter
if __package__:
    from . import m2_video_learning as v
else:
    import m2_video_learning as v

D=Path("data/m2")
def load(name):return json.loads((D/name).read_text())
def save(path,value):path.write_text(json.dumps(value,ensure_ascii=False,indent=1)+"\n")
def fit(rows,grids):
    if set(r["part"] for r in rows)!={"p1","p2"} or any(r["part"] not in {"p1","p2"} for r in grids):
        raise ValueError("multigame split violation")
    actions=[];units=Counter();slots=Counter()
    for r in rows:
        a=r.get("action");l=r["labels"]
        if not a:continue
        actions.append([v.tokenise(l),v.action_kind(a)])
        if a.startswith("buy:"):
            j=int(a[4:]);units[l["shop"][j]]+=1;slots[str(j)]+=1
    gridbank=[];targets=[]
    for r in grids:
        if len(r["grid"])!=28 or len(r["grid_features"])!=28:raise ValueError("grid shape")
        gridbank.extend(zip(r["grid_features"],r["grid"]))
        if r["destination"] is not None:targets.append([list(map(int,r["grid"])),r["destination"]])
    return dict(vision=v.fit_visual(rows),actions=actions,units=units,slots=slots,gridbank=gridbank,targets=targets)
def audit(model,rows):
    if not rows or any(r["part"]!="p3" for r in rows):raise ValueError("audit split violation")
    out=v.evaluate(model,rows);slots={k:[0,0,0] for k in ("occupied_identity","empty")};grid=Counter();attr=Counter();targets=[]
    windows={r["pts_ms"]:r for r in rows}
    for f in out["predicted_states"]:
        r=windows[f["ms"]];s=r["labels"].get("shop")
        if s:
            for truth,p in zip(s,f["prediction"]["shop"] or ["?"]*5):
                if truth=="?":continue
                z=slots["empty" if truth=="_" else "occupied_identity"];z[0]+=p==truth;z[1]+=1;z[2]+=p=="?"
        if "grid_features" not in r:continue
        pred="".join(v.nearest(model["gridbank"],x) for x in r["grid_features"])
        if r["grid"]:
            for y,p in zip(r["grid"],pred):grid[y+p]+=1
        if r.get("destination") is not None:
            # Conditional target only: no credit for predicting a square if deploy was not chosen.
            target=v.nearest(model["targets"],list(map(int,pred)))
            targets.append(dict(ms=f["ms"],truth=r["destination"],conditional_prediction=target))
    for a in out["actions"]:
        o=a["oracle"]==a["truth"];p=a["pipeline"]==a["truth"]
        attr[("both_correct" if p else "loss_with_perception") if o else ("pipeline_only_correct" if p else "wrong_even_with_labels")]+=1
    out.update(shop_breakdown=slots,grid_truth_prediction=dict(grid),paired_action_outcomes=dict(attr),deploy_destinations=targets)
    return out
def main(out):
    names=["observations-v1.json","phase-train.json","grid-train.json","p3-audit.json","p3-events.json"]
    tr,phase,grid,te,events=map(load,names)
    m=fit(tr+phase,grid);out.mkdir(exist_ok=True,parents=True)
    save(out/"checkpoint.json",m)
    result=audit(m,te+events);result["sources_sha256"]={n:hashlib.sha256((D/n).read_bytes()).hexdigest() for n in names}
    save(out/"metrics.json",result)
    summary=f"P1+P2: {len(m['actions'])} demonstrations. P3: {len(te)} anchors, {len(events)} event windows.\n\n"
    for k in ["fields","shop_breakdown","grid_truth_prediction","scores","paired_action_outcomes","deploy_destinations"]:
        summary+=f"- {k}: {result[k]}\n"
    (out/"report.md").write_text(summary);print(summary)
if __name__=="__main__":
    cli=argparse.ArgumentParser();cli.add_argument("--out",type=Path,default=Path("out"));main(cli.parse_args().out)
