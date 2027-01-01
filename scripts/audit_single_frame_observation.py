"""Score the normal single-frame reading path against independent screenshot truth."""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path
from time import perf_counter

from PIL import Image

from scripts.single_frame_anchors import load_bank
from scripts.single_frame_observation import observe
from scripts.single_frame_models import YoloUnits
from scripts.vision_numeric_ocr import MobileOCR


def score(table, key, truth, actual):
    table[key]["labeled"] += 1
    table[key]["correct" if truth == actual else "rejected" if actual in (None, "unknown")
               else "wrong"] += 1


def audit(manifest, frame_dir, bank, *, ocr=None, detector=None):
    scores = defaultdict(Counter)
    rows = []
    for row in manifest["frames"]:
        started = perf_counter()
        path = frame_dir / row["file"]
        if hashlib.sha256(path.read_bytes()).hexdigest() != row["sha256"]:
            raise ValueError(f"image digest differs: {path}")
        source = manifest["sources"][row["source"]]
        with Image.open(path) as image:
            result = observe(image, bank, source=source["bvid"], part=source["part"],
                             pts_ms=row["pts_ms"], ocr=ocr, detector=detector)
        scene = row["scene"]
        for key, truth in (("game", scene["client"]), ("view", scene["view"]),
                           ("phase", scene["phase"])):
            if truth not in ("unknown", None):
                score(scores, key, truth, result["scene"][key]["value"])
        score(scores, "shop_visibility", row["shop"]["visibility"],
              result["regions"]["shop"]["visibility"])
        for label, actual in zip(row["shop"]["slots"], result["shop"], strict=True):
            state = actual["state"]["value"] or actual["state"]["status"]
            if label["state"] != "unknown":
                score(scores, "slot_state", "occupied" if label["state"] == "present"
                      else label["state"], state)
            if label["state"] == "present" and label.get("shown_name"):
                truth = label["shown_name"]
                guess = (actual["identity"]["value"] or {}).get("name")
                score(scores, "named_occupied_slots", truth, guess)
            elif label["state"] == "empty":
                score(scores, "empty_identity_trigger", False,
                      actual["identity"]["status"] == "known")
            elif label["state"] in {"hidden", "not_applicable"}:
                score(scores, "obscured_identity_trigger", False,
                      actual["identity"]["status"] == "known")
        rows.append(dict(id=row["id"], file=row["file"], result=result,
                         total_ms=round((perf_counter() - started) * 1000, 2)))
    return dict(scores=scores, frames=rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("frames", type=Path)
    parser.add_argument("--ocr-model", type=Path)
    parser.add_argument("--yolo-model", type=Path)
    args = parser.parse_args()
    from contextlib import redirect_stdout
    import sys

    with redirect_stdout(sys.stderr):
        start = perf_counter()
        ocr = MobileOCR(args.ocr_model) if args.ocr_model else None
        detector = YoloUnits(args.yolo_model) if args.yolo_model else None
        startup = round((perf_counter() - start) * 1000, 2)
        result = audit(json.loads(args.manifest.read_text(encoding="utf-8")), args.frames, load_bank(),
                       ocr=ocr, detector=detector)
    print(json.dumps(dict(startup_ms=startup, **result), ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
