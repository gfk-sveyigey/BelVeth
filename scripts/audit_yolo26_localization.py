"""Compare YOLO26s smoke inference and the fixed-grid baseline on reviewed P1 frames."""
import argparse
from collections import Counter
from dataclasses import asdict
from hashlib import file_digest
from io import BytesIO
import json
import platform
from pathlib import Path
from statistics import median
import subprocess
from time import perf_counter

from PIL import Image

from .precombat_board import BENCH, CELLS, from_image
from .yolo26_localization import Layout, Slot, Yolo26Detector, locate_units


# Same P1 scene, labels and exclusions as audit_precombat_board.py.
STAMPS = (450446, 451046, 451646)
MASKS = ((375, 190, 446, 260), (327, 190, 398, 262), (327, 190, 398, 262))
TRUTH = {"board": "0000100" + "0000000" * 2 + "0000011", "bench": "?11100000"}


def read_frame(video: Path, stamp: int) -> Image.Image:
    png = subprocess.check_output([
        "ffmpeg", "-v", "error", "-threads", "1", "-ss", str((stamp - 410546) / 1000),
        "-i", str(video), "-frames:v", "1", "-threads", "1", "-f", "image2pipe",
        "-c:v", "png", "-"
    ])
    return Image.open(BytesIO(png)).convert("RGB")


def score(prediction: str, truth: str) -> dict:
    return dict(sorted(Counter(
        f"truth_{expected}_pred_{actual}"
        for actual, expected in zip(prediction, truth, strict=True) if expected != "?"
    ).items()))


def digest(path: Path) -> str:
    with path.open("rb") as stream:
        return file_digest(stream, "sha256").hexdigest()


def audit(video: Path, weights: Path) -> dict:
    import torch
    import ultralytics

    torch.set_num_threads(2)
    bank_path = Path("reports/m2/multigame/checkpoint.json")
    bank = json.loads(bank_path.read_text(encoding="utf-8"))["vision"]["bench"]
    slots = tuple(Slot("board", i, center, 21) for i, center in enumerate(CELLS))
    slots += tuple(Slot("bench", i, center, 21) for i, center in enumerate(BENCH))
    start = perf_counter()
    model = Yolo26Detector(weights)
    load_ms = (perf_counter() - start) * 1000
    frames = []
    warm_samples = []
    fixed_samples = []
    first_ms = None
    for stamp, mask in zip(STAMPS, MASKS, strict=True):
        start = perf_counter()
        image = read_frame(video, stamp)
        decode_ms = (perf_counter() - start) * 1000
        if image.size != (852, 480):
            raise ValueError("P1 fixture requires the reviewed 852x480 frames")
        layout = Layout(image.size, slots, (mask,))
        if first_ms is None:
            start = perf_counter()
            model.detect(image)
            first_ms = (perf_counter() - start) * 1000
        for _ in range(5):
            start = perf_counter()
            boxes = model.detect(image)
            warm_samples.append((perf_counter() - start) * 1000)
            start = perf_counter()
            fixed = dict(zip(TRUTH, from_image(image, bank, (mask,)), strict=True))
            fixed_samples.append((perf_counter() - start) * 1000)
        raw = []
        for box in boxes:
            slot = layout.locate(box.feet_proxy)
            raw.append(dict(asdict(box), feet_proxy=box.feet_proxy,
                            geometric_candidate=asdict(slot) if slot else None))
        frames.append(dict(pts_ms=stamp, decode_ms=decode_ms,
                           fixed_grid=fixed, fixed_grid_score={
                               area: score(fixed[area], expected) for area, expected in TRUTH.items()
                           }, generic_detections=raw, tft_units_status="unknown",
                           accepted_tft_candidates=len(locate_units(
                               boxes, image.size, layout, unit_class_ids=frozenset()
                           ))))
    timing = {}
    for name, samples in (("yolo", warm_samples), ("fixed", fixed_samples)):
        # Nearest-rank P95 is the maximum for these 15 observations.
        timing[name] = dict(samples_ms=samples, p50_ms=median(samples), p95_ms=max(samples))
    return dict(
        fixture="P1 own planning, three adjacent frames in one game",
        input_size=[852, 480], video_sha256=digest(video), weights_sha256=digest(weights),
        fixed_bank_sha256=digest(bank_path), truth=TRUTH,
        model_scope="generic COCO smoke only, no TFT unit class mapping",
        platform=platform.platform(), torch=torch.__version__, ultralytics=ultralytics.__version__,
        device="cpu", torch_threads=torch.get_num_threads(), imgsz=640, confidence=0.25,
        model_load_ms=load_ms, first_inference_ms=first_ms, warm=timing, frames=frames,
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--video", required=True, type=Path)
    parser.add_argument("--weights", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    report = audit(args.video, args.weights)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(report, indent=2) + "\n")
