"""Recheck frozen single-frame HP recognition and reviewed sidebar row ownership."""
import argparse
from collections import Counter
from contextlib import redirect_stdout
import json
from pathlib import Path
import sys
from time import perf_counter

from PIL import Image

from scripts.eval_vision_numeric_ocr import sha256
from scripts.vision_hud_ocr import observe_hud
from scripts.vision_numeric_ocr import MobileOCR


class HealthOnly:
    def __init__(self, reader):
        self.reader = reader

    def inspect(self, requests):
        readings = iter(self.reader.inspect([(crop, key) for crop, key in requests if key == "hp"]))
        return [next(readings) if key == "hp" else {"value": None} for _, key in requests]


def evaluate(args):
    bank = json.loads(args.bank.read_text(encoding="utf-8"))
    reader = HealthOnly(MobileOCR(args.model))
    runs = {}
    for previous in args.previous:
        rows = []
        counts = Counter()
        for row in json.loads(previous.read_text(encoding="utf-8"))["frames"]:
            if "hp" not in row["truth"] and "hp" not in row["absent"]:
                continue
            path = args.frames / row["file"]
            if row["match"].startswith("fresh-"):
                path = args.fresh / row["file"]
            if sha256(path) != row["sha256"]:
                raise ValueError(f"Frame digest differs: {path}")
            start = perf_counter()
            with Image.open(path) as image:
                output = observe_hud(image, bank, reader)[1]["hp"]
            elapsed = round((perf_counter() - start) * 1000, 3)
            truth = row["truth"].get("hp")
            value = output["value"]
            if truth is None:
                kind = "absent" if value is None else "false_positive"
            else:
                kind = "rejected" if value is None else "correct" if value == truth else "wrong"
            counts[kind] += 1
            rows.append(dict(file=row["file"], match=row["match"], scene=row["scene"],
                             truth=truth, previous=row["hud"]["hp"], actual=output,
                             result=kind, elapsed_ms=elapsed))
        runs[previous.stem] = dict(counts=counts, frames=rows)
    owners = []
    for row in json.loads(args.owners.read_text(encoding="utf-8")):
        root = args.fresh if row["source"] == "fresh" else args.frames
        with Image.open(root / row["file"]) as image:
            context = row["owner_context"]
            result = observe_hud(image, bank, reader, owner_context=context)[1]["hp"]
        owners.append(dict(id=row["id"], view=row["view"], truth=row["truth"],
                           board_owner=row["board_owner"], reviewed_owner=context["highlighted_player"],
                           actual=result))
    return dict(bank_sha256=sha256(args.bank), model_sha256=sha256(args.model / "inference.pdiparams"),
                code_sha256={module: sha256(Path(__file__).with_name(module)) for module in
                             ("vision_hud_ocr.py", "vision_numeric_ocr.py")},
                runs=runs, owners=owners)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("bank", "model", "frames", "fresh", "owners"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("previous", nargs="+", type=Path)
    with redirect_stdout(sys.stderr):
        result = evaluate(parser.parse_args())
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
