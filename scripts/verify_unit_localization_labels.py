"""Verify isolated original-pixel board/bench annotations and report data coverage."""
import argparse
from collections import Counter
from hashlib import file_digest
import json
from pathlib import Path

from PIL import Image


def require(condition, context):
    if not condition:
        raise ValueError(context)


def validate_region(region, size, context):
    width, height = size
    require(not region["complete"] or region["visibility"] == "visible", context)
    boxes = []
    if region.get("roi_xyxy"):
        boxes.append(region["roi_xyxy"])
    boxes.extend(record["xyxy"] for record in region.get("ignore", []))
    boxes.extend(unit["xyxy"] for unit in region["units"])
    for unit in region["units"]:
        evidence = unit.get("identity_evidence")
        if unit["identity_status"] == "known":
            require(evidence and evidence["kind"] == "panel_selection"
                    and evidence["shown_name"], f"missing same-frame evidence in {context}")
            boxes.extend((evidence["panel_xyxy"], evidence["selection_xyxy"]))
    for left, top, right, bottom in boxes:
        require(0 <= left < right <= width and 0 <= top < bottom <= height, context)
    for unit in region["units"]:
        left, top, right, bottom = unit["xyxy"]
        x, y = unit["foot_xy"]
        require(left <= x < right and top <= y < bottom, context)
        require(unit["identity_status"] in {"known", "unknown"}, context)
        require((unit["identity_status"] == "known") == bool(unit.get("champion_id")), context)
        if unit["identity_status"] == "known":
            evidence = unit["identity_evidence"]
            sx1, sy1, sx2, sy2 = evidence["selection_xyxy"]
            require(sx1 <= x < sx2 and sy1 <= y < sy2, f"selection misses foot in {context}")
            px1, py1, px2, py2 = evidence["panel_xyxy"]
            require(right <= px1 or px2 <= left or bottom <= py1 or py2 <= top,
                    f"panel overlaps target in {context}")


def verify(manifest, frames_root, *, use_cache_paths=False):
    split_by_match = {}
    ids, hashes = set(), set()
    coverage = {}
    for frame in manifest["frames"]:
        context = frame["id"]
        split, match, digest = frame["split"], frame["match"], frame["sha256"]
        require(split in {"development", "holdout"} and match, context)
        require(context not in ids and digest not in hashes, context)
        ids.add(context)
        hashes.add(digest)
        require(split_by_match.setdefault(match, split) == split, f"split leakage in {match}")
        path = frames_root / frame["cache_key" if use_cache_paths else "file"]
        require(path.resolve().is_relative_to(frames_root.resolve()), context)
        with path.open("rb") as stream:
            require(file_digest(stream, "sha256").hexdigest() == digest, f"digest mismatch {context}")
        with Image.open(path) as image:
            image.load()
            require(list(image.size) == frame["frame_size"], f"size mismatch {context}")
        for area in ("board", "bench"):
            region = frame[area]
            validate_region(region, frame["frame_size"], f"{context} {area}")
            counts = coverage.setdefault(split, {}).setdefault(area, Counter())
            units = region["units"]
            counts["complete_frames"] += int(region["complete"])
            counts["complete_units"] += len(units) if region["complete"] else 0
            counts["partial_units"] += len(units) if not region["complete"] else 0
            counts["known_identities"] += sum(unit["identity_status"] == "known" for unit in units)
            counts["unknown_identities"] += sum(unit["identity_status"] == "unknown" for unit in units)
            if area == "board":
                counts["complete_known_grid"] += sum(
                    unit.get("grid_status") == "known" for unit in units if region["complete"]
                )
                continue
            slots = region["slots"]
            require([slot["slot"] for slot in slots] == list(range(1, 10)), context)
            states = {slot["slot"]: slot["state"] for slot in slots}
            require(set(states.values()) <= {"occupied", "empty", "unknown"}, context)
            occupied = [unit["slot"] for unit in units]
            require(sorted(occupied) == [slot for slot, state in states.items() if state == "occupied"],
                    f"bench labels and unit boxes disagree in {context}")
            require(region["complete"] == ("unknown" not in states.values()), context)
            counts.update(f"slot_{state}" for state in states.values())
    matches = Counter(split_by_match.values())
    return {split: dict(matches=matches[split], **areas) for split, areas in coverage.items()}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path, default=Path("data/vision/unit-localization-v2.json"))
    parser.add_argument("--frames", required=True, type=Path)
    parser.add_argument("--use-cache-paths", action="store_true",
                        help="resolve the original private cache keys instead of canonical filenames")
    args = parser.parse_args()
    report = verify(json.loads(args.manifest.read_text(encoding="utf-8")), args.frames,
                    use_cache_paths=args.use_cache_paths)
    print(json.dumps(report, indent=2))
