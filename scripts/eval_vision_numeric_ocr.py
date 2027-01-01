"""Compare native 720p numeric crops against the existing single-frame template baseline."""
import argparse
from collections import Counter, defaultdict
from contextlib import redirect_stdout
from hashlib import file_digest
from importlib.metadata import version
import json
import os
from pathlib import Path
from statistics import median
import sys
from time import perf_counter

from PIL import Image

import scripts
from scripts.vision_numeric_ocr import MobileOCR


def latency(samples):
    ordered = sorted(samples)
    return {
        "n": len(ordered),
        "p50_ms": round(median(ordered), 3),
        "p95_ms": round(ordered[(95 * len(ordered) + 99) // 100 - 1], 3),
    }


def examples(labels, hud):
    for name, box in (
        ("gold", hud.DIGIT_BOXES["gold"]),
        ("xp", (251, 587, 301, 605)),
        ("xp_price", hud.DIGIT_BOXES["xp_price"]),
    ):
        truth = labels.get(name)
        if truth is not None:
            if name == "xp":
                truth = dict(zip(("current", "threshold"), truth, strict=True))
            yield name, None, box, truth
    for slot, (x, cost) in enumerate(zip(hud.FEE_X, labels.get("shop_costs") or [None] * 5,
                                          strict=True), start=1):
        if cost is not None:
            yield "cost", slot, (x - 4, 697, x + 8, 715), cost


def result_kind(value, truth):
    if value is None:
        return "rejected"
    return "correct" if value == truth else "wrong"


def sha256(path):
    with path.open("rb") as stream:
        return file_digest(stream, "sha256").hexdigest()


def benchmark(args):
    # The existing template banks are resolved relative to their own checkout.
    scripts.__path__.append(str(args.baseline_root / "scripts"))
    os.chdir(args.baseline_root)
    from scripts import replay_hud720 as hud
    from scripts import replay_hud720_context as context

    started = perf_counter()
    baseline_model = context.inputs()
    baseline_load_ms = (perf_counter() - started) * 1000
    started = perf_counter()
    ocr = MobileOCR(args.model_dir)
    ocr_load_ms = (perf_counter() - started) * 1000
    counts = defaultdict(Counter)
    timings = defaultdict(list)
    frames = []
    missing = []
    for manifest_path in args.manifests:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        for event in manifest["events"]:
            path = args.frame_dir / event["file"]
            if not path.is_file():
                missing.append(event["file"])
                continue
            specs = list(examples(event["labels"], hud))
            if not specs:
                continue
            started = perf_counter()
            with Image.open(path) as decoded:
                if decoded.size != hud.SIZE:
                    raise ValueError(f"{path}: expected native 1280×720")
                image = decoded.convert("RGB")
            timings["image_decode"].append((perf_counter() - started) * 1000)
            started = perf_counter()
            fields = context.frame_prediction(context.extract(image), *baseline_model)
            timings["baseline_frame"].append((perf_counter() - started) * 1000)

            started = perf_counter()
            readings = ocr.inspect([(image.crop(box), field) for field, _, box, _ in specs])
            timings["ocr_labeled_rois_frame"].append((perf_counter() - started) * 1000)
            frame = dict(match=manifest["match"], file=event["file"],
                         pts_ms=event["pts_ms"], sha256=sha256(path), fields=[])
            for (field, slot, box, truth), reading in zip(specs, readings, strict=True):
                if field == "cost":
                    baseline = (fields.get("shop_costs") or [None] * 5)[slot - 1]
                else:
                    baseline = fields[field]
                    if field == "xp" and baseline is not None:
                        baseline = dict(zip(("current", "threshold"), baseline, strict=True))
                frame["fields"].append(dict(field=field, slot=slot, box=box, truth=truth,
                                            baseline=baseline, ocr=reading))
                for method, value in (("baseline", baseline), ("ocr", reading["value"])):
                    kind = result_kind(value, truth)
                    counts[("all", field, method)][kind] += 1
                    counts[(manifest["match"], field, method)][kind] += 1
            frames.append(frame)
    if not frames:
        raise ValueError("no labeled original frames found")
    scores = {}
    for (match, field, method), count in sorted(counts.items()):
        scores.setdefault(match, {}).setdefault(field, {})[method] = dict(
            denominator=sum(count.values()), **{k: count[k] for k in ("correct", "wrong", "rejected")}
        )
    return dict(
        versions={package: version(package) for package in ("paddleocr", "paddlepaddle", "paddlex", "pillow")},
        model_sha256={path.name: sha256(path) for path in sorted(args.model_dir.glob("inference.*"))
                      if path.is_file()},
        manifests={path.name: sha256(path) for path in args.manifests},
        cpu_threads=2, min_score=ocr.min_score, scores=scores, frames=frames, missing=missing,
        timing_ms=dict(baseline_load=round(baseline_load_ms, 3), ocr_load=round(ocr_load_ms, 3),
                       **{key: dict(first_ms=round(samples[0], 3), warm=latency(samples[1:]))
                          for key, samples in timings.items() if len(samples) > 1}),
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline-root", type=Path, required=True)
    parser.add_argument("--model-dir", type=Path, required=True)
    parser.add_argument("--frame-dir", type=Path, required=True)
    parser.add_argument("manifests", nargs="+", type=Path)
    args = parser.parse_args()
    for key in ("baseline_root", "model_dir", "frame_dir"):
        setattr(args, key, getattr(args, key).resolve())
    args.manifests = [path.resolve() for path in args.manifests]
    with redirect_stdout(sys.stderr):
        result = benchmark(args)
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
