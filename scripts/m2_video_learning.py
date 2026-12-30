"""Fixed split, supervised prototype visual baseline + leave-game-out behaviour cloning.
Exemplar fitting does not require pre-trained weights, a GPU or network access.
"""
import argparse,hashlib,json,math
from collections import Counter,defaultdict
from pathlib import Path

DATA=Path("data/m2/observations-v1.json")
def dist(a,b):
    if len(a)!=len(b) or not a:raise ValueError("shape")
    return sum((x-y)**2 for x,y in zip(a,b))/len(a)
def nearest(bank,vec):
    if not bank:return None
    return min(bank,key=lambda item:dist(item[0],vec))[1]
def fit_visual(train):
    bank=defaultdict(list)
    def add(name,x,y):
        if y is not None and y!="?":bank[name].append([x,y])
    for row in train:
        f=row["features"];l=row["labels"]
        for k in ["gold","visible","phase"]:
            if k in l:add(k,f[k],l[k])
        if l.get("gold") is not None:
            digits=str(l["gold"]);add("length",f["gold"],len(digits))
            vs=f["gold_chars"][0:1] if len(digits)==1 else f["gold_chars"][1:]
            for v,d in zip(vs,digits):add("digit",v,d)
        add("round",f["round"][int(l["round"].startswith("1-"))],l["round"])
        if l.get("shop") is not None:
            for x,y in zip(f["shop"],l["shop"]):add("shop",x,y)
        for k in ["bench","board"]:
            for x,y in zip(f[k],l.get(k,"")):add(k,x,y)
    return dict(bank)
def predict_visual(bank,f):
    p={k:nearest(bank[k],f[k]) for k in ["gold","visible","phase"]}
    length=nearest(bank["length"],f["gold"])
    vs=f["gold_chars"][0:1] if length==1 else f["gold_chars"][1:]
    p["gold"]=int("".join(nearest(bank["digit"],v) for v in vs))
    p["round"]=min((dist(v,x),y) for v in f["round"] for x,y in bank["round"])[1]
    p["shop"]=[nearest(bank["shop"],v) for v in f["shop"]] if p["visible"] else None
    for k in ["bench","board"]:p[k]="".join(nearest(bank[k],x) for x in f[k])
    return p
def action_kind(a):return a.split(":")[0]
def tokenise(st):
    shop=st.get("shop") or ["?"]*5
    return [min(1,(st["gold"] or 0)/5),float(st.get("phase")=="planning"),
            sum(a not in ("_","?") for a in shop)/5,
            (st.get("bench") or "").count("1")/9,(st.get("board") or "").count("1")/4]
def act(model,st):
    # Classify an action family, then rank visible cards by conditional demonstration counts.
    kind=nearest(model["actions"],tokenise(st))
    if kind!="buy":return kind
    shop=st.get("shop") or []
    opts=[i for i,x in enumerate(shop) if x not in ("_","?")]
    if not opts:return "hold"
    i=max(opts,key=lambda i:(model["units"].get(shop[i],0),model["slots"].get(str(i),0),-i))
    return "buy:"+str(i)
def rule(st):
    shop=st.get("shop") or []
    opts=[i for i,y in enumerate(shop) if y not in ("?","_")]
    if st.get("phase")=="planning" and (st.get("gold") or 0)>0 and opts:
        return "buy:"+str(opts[0])
    return "hold"
def fit(train):
    if not train or any(r["part"]!="p1" for r in train):raise ValueError("only the P1 game is eligible for fitting")
    ac=[];units=Counter();slots=Counter()
    for r in train:
        a=r.get("action")
        if a:
            ac.append([tokenise(r["labels"]),action_kind(a)])
            if a.startswith("buy:"):
                i=int(a.split(":")[1]);units[r["labels"]["shop"][i]]+=1;slots[str(i)]+=1
    return dict(vision=fit_visual(train),actions=ac,units=units,slots=slots)
def evaluate(model,held):
    fields=defaultdict(lambda:[0,0,0]);actions=[];frames=[]
    def mark(k,y,p):
        if y is None or y=="?":return
        score=fields[k];score[0]+=int(y==p);score[1]+=1;score[2]+=int(p is None or p=="?")
    for r in held:
        l=r["labels"];p=predict_visual(model["vision"],r["features"])
        for k in ("gold","round","visible","phase"):
            if k in l:mark(k,l[k],p[k])
        if l.get("shop") is not None:
            for y,v in zip(l["shop"],p["shop"] or ["?"]*5):
                mark("slot_occupied",y!="_",None if v=="?" else v!="_")
                mark("unit_at_slot",y,v)
        for k in ("board","bench"):
            for y,v in zip(l.get(k,""),p[k]):mark(k+"_occupancy",y,v)
        frames.append({"ms":r["pts_ms"],"prediction":p})
        if r["action"]:
            preds=[rule(l),act(model,l),act(model,p)]
            actions.append(dict(ms=r["pts_ms"],truth=r["action"],baseline=preds[0],oracle=preds[1],pipeline=preds[2]))
    scores={}
    for algo in ("baseline","oracle","pipeline"):
        by=defaultdict(lambda:[0,0]);exact=0
        for a in actions:
            k=action_kind(a["truth"]);by[k][1]+=1;by[k][0]+=int(action_kind(a[algo])==k)
            exact+=int(a[algo]==a["truth"])
        scores[algo]=dict(family=dict(by),family_plus_purchase_slot=[exact,len(actions)])
    return dict(fields=dict(fields),actions=actions,scores=scores,predicted_states=frames)
def main(out):
    data=json.loads(DATA.read_text());tr=[r for r in data if r["part"]=="p1"];te=[r for r in data if r["part"]=="p2"]
    extra=Path("data/m2/phase-train.json");tr.extend(json.loads(extra.read_text()));model=fit(tr);result=evaluate(model,te)
    target=Path(out);target.mkdir(parents=True,exist_ok=True)
    model["phase_data_sha256"]=hashlib.sha256(extra.read_bytes()).hexdigest()
    model["data_sha256"]=hashlib.sha256(DATA.read_bytes()).hexdigest()
    (target/"checkpoint.json").write_text(json.dumps(model,ensure_ascii=False))
    (target/"metrics.json").write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n")
    summary=f"M2 P1 fit {len(tr)} snapshots / {len(model['actions'])} decisions; P2 held out {len(te)} snapshots / {len(result['actions'])} decisions.\n\nFields (correct,total,unknown): {result['fields']}\n\nAction scores: {result['scores']}\n"
    print(summary);(target/"report.md").write_text(summary)
if __name__=="__main__":
    parser=argparse.ArgumentParser();parser.add_argument("--out",default="out");main(parser.parse_args().out)
