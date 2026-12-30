"""Convert reviewed single-candidate decisions to the hosted trainer's CSV."""
import argparse
import csv
import json
from pathlib import Path

from scripts.check_source import missing


def extract(source, clip, split):
    if source.get("ruleset_verified") is False:
        raise ValueError("unverified replay ruleset: annotation only")
    if missing(source) or clip.get("status") != "reviewed":
        raise ValueError("source checklist incomplete or clip not reviewed")
    if (clip.get("match_id"), clip.get("perspective_player")) != (source["match_id"], source["player"]):
        raise ValueError("match or player mismatch")
    if split not in ("train", "validation") or clip.get("reviewer_disagreements") != []:
        raise ValueError("invalid split or unresolved review")
    rows = []
    for e in clip["events"]:
        if e.get("unknown_reason") or e.get("observed_action") not in ("buy", "confirmed_skip"):
            continue
        if not isinstance(e.get("after_evidence"), str) or not e["after_evidence"].strip():
            raise ValueError("missing outcome evidence")
        start, end = e["before_ms"], e["after_ms"]
        if not (type(start) is type(end) is int and 0 <= start < end):
            raise ValueError("invalid evidence timestamps")
        state = e["before"]
        slot = e["logical_target"]
        if type(slot) is not int or not 0 <= slot < 5 or len(state["shop"]) != 5:
            raise ValueError("invalid candidate slot")
        cost, gold, free = state["shop"][slot]["cost"], state["gold"], state["free_bench"]
        if not (type(cost) is int and cost > 0 and type(gold) is int and gold >= 0 and type(free) is bool):
            raise ValueError("missing pre-action inputs")
        rows.append((split, source["match_id"], gold, cost, int(free), int(e["observed_action"] == "buy")))
    return rows


def export(manifest, output):
    entries = json.loads(manifest.read_text())
    groups, seen, rows = {}, set(), []
    for item in entries:
        load = lambda key: json.loads((manifest.parent / item[key]).read_text())
        src, clip, split = load("source"), load("clip"), item["split"]
        for key in (("match", src["match_id"]), ("video", src["video_id"])):
            if groups.setdefault(key, split) != split:
                raise ValueError("match or source video crosses splits")
        for row, event in [(e.get("before_ms"), e.get("logical_target")) for e in clip["events"] if e.get("observed_action") in ("buy", "confirmed_skip")]:
            key = (src["match_id"], row, event)
            if key in seen:
                raise ValueError("duplicate candidate decision")
            seen.add(key)
        rows.extend(extract(src, clip, split))
    if not rows:
        raise ValueError("no confirmed decisions")
    with output.open("x", newline="") as f:
        w = csv.writer(f)
        w.writerow("split match gold cost free buy".split())
        w.writerows(rows)


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("manifest", type=Path)
    p.add_argument("output", type=Path)
    a = p.parse_args()
    export(a.manifest, a.output)
