"""Score the independent single-frame HUD route on reviewed local frames."""
import argparse
from collections import Counter, defaultdict
from contextlib import redirect_stdout
import json
from pathlib import Path
import sys
from time import perf_counter

from PIL import Image

from scripts.eval_vision_numeric_ocr import latency, sha256
from scripts.vision_hud_ocr import observe_hud
from scripts.vision_numeric_ocr import MobileOCR


def inputs(manifests, frames, scenes, scene_frames, scene_labels):
    for path in manifests:
        manifest = json.loads(path.read_text(encoding="utf-8"))
        for row in manifest["events"]:
            labels = row["labels"]
            scene = labels.get("choice")
            if scene in (None, "closed"):
                scene = labels.get("phase") or "phase_unlabeled"
            truth = {key: labels[key] for key in ("gold", "xp", "level", "hp")
                     if labels.get(key) is not None}
            if "xp" in truth:
                current, threshold = truth["xp"]
                truth["xp"] = dict(current=current, threshold=threshold)
            yield frames / row["file"], manifest["match"], scene, truth, ()
    if scenes:
        reviewed = json.loads(scene_labels.read_text(encoding="utf-8")) if scene_labels else {}
        for row in json.loads(scenes.read_text(encoding="utf-8"))["frames"]:
            scene = row["scene"]
            path = scene_frames / row["file"]
            if not path.is_file():
                path = scene_frames / row["file"].removeprefix("qitu-p1-")
            if sha256(path) != row["sha256"]:
                raise ValueError(f"Frame digest differs: {path}")
            group = "+".join([scene["phase"] or scene["client"],
                              *(overlay["type"] for overlay in scene["overlays"])])
            labels = reviewed[row["id"]] if scene_labels else {
                "absent": ("gold", "level", "xp", "hp") if scene["client"] == "loading" else ()
            }
            yield path, row["match"], group, labels.get("truth", {}), labels.get("absent", ())


def evaluate(args):
    bank = json.loads(args.bank.read_text(encoding="utf-8"))
    start = perf_counter()
    ocr = MobileOCR(args.model)
    load_ms = (perf_counter() - start) * 1000
    frames = []
    scores = defaultdict(Counter)
    timing = defaultdict(list)
    for path, match, scene, truth, absent in inputs(args.manifests, args.frames,
                                                     args.scenes, args.scene_frames, args.scene_labels):
        start = perf_counter()
        with Image.open(path) as image:
            visibility, values = observe_hud(image, bank, ocr)
        elapsed = (perf_counter() - start) * 1000
        timing[scene].append(elapsed)
        timing["all"].append(elapsed)
        for key, expected in truth.items():
            value = values[key]["value"]
            kind = "rejected" if value is None else "correct" if value == expected else "wrong"
            for group in ("all", scene, match):
                scores[group, key][kind] += 1
        for key in absent:
            for group in ("all", scene, match):
                scores[group, key]["false_positive" if values[key]["status"] == "known"
                                   else "true_negative"] += 1
        frames.append(dict(file=path.name, sha256=sha256(path), match=match, scene=scene,
                           elapsed_ms=round(elapsed, 3), visibility=visibility,
                           truth=truth, absent=absent, hud=values))
    summary = {}
    for (group, key), count in sorted(scores.items()):
        summary.setdefault(group, {})[key] = dict(
            denominator=sum(count[k] for k in ("correct", "wrong", "rejected")),
            negative_denominator=count["false_positive"] + count["true_negative"],
            **{k: count[k] for k in ("correct", "wrong", "rejected", "false_positive")},
        )
    return dict(anchor_sha256=sha256(args.bank),
                weights_sha256=sha256(args.model / "inference.pdiparams"),
                load_ms=round(load_ms, 3), first_frame_ms=frames[0]["elapsed_ms"],
                warm_ms={group: latency(values[1:] if group in ("all", frames[0]["scene"]) else values)
                         for group, values in timing.items()
                         if len(values) > int(group in ("all", frames[0]["scene"]))},
                scores=summary, frames=frames)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("bank", "frames", "model"):
        parser.add_argument(f"--{name}", required=True, type=Path)
    parser.add_argument("--scenes", type=Path)
    parser.add_argument("--scene-frames", type=Path)
    parser.add_argument("--scene-labels", type=Path)
    parser.add_argument("manifests", nargs="*", type=Path)
    args = parser.parse_args()
    if args.scenes and not args.scene_frames:
        parser.error("--scenes requires --scene-frames")
    if not (args.manifests or args.scenes):
        parser.error("provide at least one manifest")
    with redirect_stdout(sys.stderr):
        result = evaluate(args)
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
