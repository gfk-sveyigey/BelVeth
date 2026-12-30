"""Small CPU-only purchase classifier; all input values must precede the action."""
import argparse
import csv
import hashlib
import io
import json
import math
import random
from pathlib import Path


def run(mode, epochs, dataset, previous, out):
    if not 1 <= epochs <= 100:
        raise ValueError("epochs must be 1..100")
    if mode == "demo":
        r = random.Random(31)
        rows = []
        for i in range(600):
            gold, cost, free = r.randrange(10), r.randint(1, 5), r.randrange(2)
            rows.append(["train" if i < 480 else "validation", str(i//20),
                         gold, cost, free, int(gold >= cost and free)])
        digest = "synthetic-purchase-v1"
    else:
        p = Path(dataset)
        if p.stat().st_size > 5_000_000:
            raise ValueError("pilot CSV exceeds 5 MB")
        raw = p.read_bytes()
        digest = hashlib.sha256(raw).hexdigest()
        rows = list(csv.reader(io.StringIO(raw.decode("utf-8-sig"))))
        if not rows or rows.pop(0) != "split,match,gold,cost,free,buy".split(","):
            raise ValueError("incorrect CSV header")
    groups = {"train": [], "validation": []}
    splits = {}
    for split, match, gold, cost, free, buy in rows:
        g, c, f, y = map(int, (gold, cost, free, buy))
        if (not match or split not in groups or splits.setdefault(match, split) != split
                or g < 0 or c < 1 or f not in (0, 1) or y not in (0, 1)):
            raise ValueError("invalid row or match leakage")
        groups[split].append(([1., float(g >= c), float(f)], y))
    if any({y for _, y in v} != {0, 1} for v in groups.values()):
        raise ValueError("each split needs both labels")
    state = dict(format=1, mode=mode, data=digest, epoch=0, weights=[0., 0., 0.])
    if previous:
        old = json.loads(Path(previous).read_text())
        if any(old[k] != state[k] for k in ("format", "mode", "data")):
            raise ValueError("incompatible checkpoint or changed dataset")
        state = old
    w = state["weights"]
    for epoch in range(state["epoch"], state["epoch"] + epochs):
        batch = groups["train"].copy()
        random.Random(epoch).shuffle(batch)
        for x, y in batch:
            z = sum(a*b for a, b in zip(w, x))
            err = y - 1/(1+math.exp(-max(-40, min(40, z))))
            for j in range(3):
                w[j] += .04*err*x[j]
        state["epoch"] += 1
    val = groups["validation"]
    score = sum((sum(a*b for a, b in zip(w, x)) >= 0) == y for x, y in val)/len(val)
    dest = Path(out)
    dest.mkdir(parents=True, exist_ok=True)
    (dest/"checkpoint.json").write_text(json.dumps(state))
    report = f"Mode: {mode} | Epoch: {state['epoch']} | Validation rows: {len(val)} | Accuracy: {score:.1%}"
    (dest/"report.md").write_text(report+"\n")
    print(report)


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--mode", choices=["demo", "annotated"], required=True)
    p.add_argument("--epochs", type=int, default=3)
    p.add_argument("--dataset", default="data/pilot.csv")
    p.add_argument("--previous")
    p.add_argument("--out", default="out")
    run(**vars(p.parse_args()))
