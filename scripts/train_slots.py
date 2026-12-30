"""Train an occupancy classifier on replay measurements; no generalization score."""
import argparse,csv,hashlib,json,math,random
from pathlib import Path

def run(epochs,previous=None,multi=False):
    p=Path("data/perception/p1-multi-train.csv" if multi else "data/perception/m0-slots.csv")
    rows=list(csv.DictReader(p.read_text().splitlines()))
    data=[([1,float(r["brightness"])/64,float(r["contrast"])/32],int(r["occupied"])) for r in rows]
    assert {y for _,y in data}=={0,1} and 1<=epochs<=100
    key=hashlib.sha256(p.read_bytes()).hexdigest()
    state=dict(model="shop-slot-logistic-v1",data=key,epoch=0,weights=[0.0]*3)
    if previous:
        old=json.loads(Path(previous).read_text())
        if (old.get("model"),old.get("data"))!=(state["model"],key):
            raise ValueError("incompatible checkpoint")
        state=old
    w=state["weights"]
    def prob(x):
        return 1/(1+math.exp(-sum(a*b for a,b in zip(w,x))))
    for _ in range(epochs):
        sample=data.copy();random.Random(state["epoch"]).shuffle(sample)
        for x,y in sample:
            error=y-prob(x)
            for i in range(len(w)):w[i]+=.08*error*x[i]
        state["epoch"]+=1
    correct=sum((prob(x)>=.5)==y for x,y in data)
    report=f"Replay occupancy pilot: epoch {state['epoch']}; training fit {correct}/{len(rows)} slots; 3 frames, 1 game; no held-out evaluation."
    Path("out").mkdir(exist_ok=True)
    Path("out/checkpoint.json").write_text(json.dumps(state))
    Path("out/report.md").write_text(report+"\n")
    if multi:
        from eval_slots import evaluate
        counts=evaluate("out/checkpoint.json","data/perception/p1-multi-test.csv",p)
        report=f"P1 temporal segment split, epoch {state['epoch']}; training {correct}/{len(rows)}; held-out confusion {counts}."
        Path("out/report.md").write_text(report+"\n")
    print(report)

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--epochs",type=int,required=True)
    parser.add_argument("--previous")
    parser.add_argument("--multi",action="store_true")
    run(**vars(parser.parse_args()))
