"""Score fixed, manually labelled P1 observations; hidden shop is not five empty slots."""
import csv,hashlib,json,sys
from pathlib import Path

def evaluate(checkpoint, observations, training_path="data/perception/m0-slots.csv"):
    state=json.loads(Path(checkpoint).read_text())
    if state["model"]!="shop-slot-logistic-v1" or state["data"]!=hashlib.sha256(Path(training_path).read_bytes()).hexdigest():
        raise ValueError("unexpected feature model or training dataset")
    weights=state["weights"]
    counts=dict(tp=0,tn=0,fp=0,fn=0)
    for row in csv.DictReader(Path(observations).read_text().splitlines()):
        pred=(weights[0]+weights[1]*float(row["brightness"])/64+weights[2]*float(row["contrast"])/32)>=0
        gold=bool(int(row["occupied"]))
        counts[("t" if pred==gold else "f")+("p" if pred else "n")]+=1
        if pred!=gold: print("error:",row["pts_ms"],row["slot"])
    return counts

if __name__=="__main__":
    print(evaluate(*sys.argv[1:]))
