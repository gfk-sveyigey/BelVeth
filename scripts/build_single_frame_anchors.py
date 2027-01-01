"""Rebuild the source-pixel anchor bank from visual development labels."""
import argparse
import hashlib
import json
from pathlib import Path

from PIL import Image

from scripts.single_frame_anchors import capture


def build(manifest, frames):
    if manifest["split"] != "development":
        raise ValueError("anchor construction requires development frames")
    bank = dict(hud=[], buttons=[], round=[], empty=[], colors=[], scenes=[])
    for row in manifest["frames"]:
        path = frames / row["file"]
        if hashlib.sha256(path.read_bytes()).hexdigest() != row["sha256"]:
            raise ValueError(f"frame digest differs: {path}")
        if row["frame_size"] != [1280, 720]:
            continue
        with Image.open(path) as source:
            samples = capture(source.convert("RGB"))
        scene = row["scene"]
        bank["scenes"].append(dict(frame=row["id"], descriptor=samples["scene"],
                                   game=scene["client"], phase=scene["phase"],
                                   overlays=[overlay["type"] for overlay in scene["overlays"]]))
        if scene["client"] == "in_game":
            bank["round"].append(samples["round"])
        if row["shop"]["visibility"] != "visible":
            continue
        bank["hud"].append(samples["hud"])
        bank["buttons"].append(samples["buttons"])
        for label, sample in zip(row["shop"]["slots"], samples["cards"], strict=True):
            if label["state"] == "empty":
                bank["empty"].append(sample["empty"])
            if label.get("shown_cost") is not None:
                bank["colors"].append(dict(cost=label["shown_cost"], frame=row["id"],
                                           slot=label["slot"], frame_edge=sample["frame_edge"],
                                           name_band=sample["name_band"]))
    return bank


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("frames", type=Path)
    args = parser.parse_args()
    result = build(json.loads(args.manifest.read_text(encoding="utf-8")), args.frames)
    print(json.dumps(result, ensure_ascii=False, separators=(",", ":")))
