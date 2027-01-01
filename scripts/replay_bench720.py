"""Frame-local evidence for the ordinary own bench in native 1280×720 replays."""
from dataclasses import dataclass
import json
from pathlib import Path

from PIL import Image


SIZE = (1280, 720)
CENTERS = (271, 350, 430, 510, 590, 671, 751, 831, 911)
ANCHORS = ((198, 470, 230, 551), (952, 480, 978, 551))
UNKNOWN = ("unknown",) * 9


@dataclass(frozen=True)
class FrameScope:
    """Independent caller observations, bound to the frame being evaluated."""
    frame: tuple[str, int, int]  # source video ID, part, PTS ms
    view: str | None
    choice: str | None
    settled: bool | None
    obscured_slots: frozenset[int] = frozenset()  # one-based slots

    @property
    def eligible(self):
        return self.view == "own" and self.choice == "closed" and self.settled is True


@dataclass(frozen=True)
class Unit:
    roster_id: str | None
    stars: int | None


@dataclass(frozen=True)
class Census:
    """Same-frame reviewed evidence for own deployed units and occupied bench slots."""
    frame: tuple[str, int, int]
    board_complete: bool
    board: tuple[Unit, ...]
    bench: dict[int, Unit]


def descriptor(image, box, size):
    return tuple(pixel for rgb in image.crop(box).resize(size, Image.Resampling.BOX).getdata()
                 for pixel in rgb)


def tile_box(x):
    return (x - 33, 486, x + 33, 550)


def extract(image):
    if image.size != SIZE:
        raise ValueError("expected original 1280×720 replay pixels")
    rgb = image.convert("RGB")
    anchors = tuple(descriptor(rgb, box, (5, 8)) for box in ANCHORS)
    tiles = tuple(descriptor(rgb, tile_box(x), (16, 16)) for x in CENTERS)
    return anchors, tiles, health_bar_slots(rgb)


def health_bar_slots(image):
    """Assign a full green fill with a dark frame to one slot by its midpoint."""
    hits = set()
    pixels = image.load()
    for y in range(457, 507):
        start = None
        for x in range(232, 951):
            r, g, b = pixels[x, y]
            green = g > 95 and g > 1.55 * r and g > 1.35 * b
            if green and x < 950:
                if start is None:
                    start = x
                continue
            if start is not None and 36 <= x - start <= 46:
                mid = (start + x - 1) // 2
                slot = min(range(9), key=lambda i: abs(CENTERS[i] - mid))
                border = any(all(max(pixels[px, py]) < 85
                                 for px in (mid - 10, mid, mid + 10))
                             for py in range(y - 3, y + 4))
                if abs(CENTERS[slot] - mid) <= 24 and border:
                    hits.add((slot, mid // 5, y))
            start = None
    return {slot for slot, midpoint, y in hits
            if any((slot, midpoint + shift, y + 1) in hits for shift in (-1, 0, 1))}


def matches(sample, reference, average, peak):
    if len(sample) != len(reference) or not sample:
        return False
    errors = [abs(a - b) for a, b in zip(sample, reference)]
    return max(errors) <= peak and sum(errors) <= average * len(errors)


def classify(features, scope, bank):
    """Use positive evidence on each tile, with no carry-forward over animations."""
    if not scope.eligible:
        return UNKNOWN
    anchors, tiles, bars = features
    compatible = [reference for reference in bank["references"]
                  if all(matches(a, b, 10, 40) for a, b in zip(anchors, reference["anchors"]))]
    if not compatible:
        return UNKNOWN
    slots = []
    for index, tile in enumerate(tiles):
        empty = any(str(index + 1) in ref["empty"]
                    and matches(tile, ref["empty"][str(index + 1)], 5, 25)
                    for ref in compatible)
        occupied = index in bars
        if index + 1 in scope.obscured_slots or empty == occupied:
            slots.append("unknown")
        else:
            slots.append("empty" if empty else "occupied")
    return tuple(slots)


def purchase_fields(slots, scope, census, roster, targets):
    """Adapt visible facts to replay_purchase.evaluate; unknown counts stay absent."""
    if (not scope.eligible or len(slots) != 9
            or any(value not in {"empty", "occupied", "unknown"} for value in slots)):
        slots = UNKNOWN
    slots = tuple("unknown" if i in scope.obscured_slots else value
                  for i, value in enumerate(slots, 1))
    fields = {"bench_slots": slots, "owned_one_star_copies": {}}
    occupied = {i for i, value in enumerate(slots, 1) if value == "occupied"}
    if (census is None or census.frame != scope.frame or census.board_complete is not True
            or "unknown" in slots or set(census.bench) != occupied):
        return fields

    units = (*census.board, *census.bench.values())
    ids = {unit["id"] for unit in roster}
    if any(unit.roster_id not in ids for unit in units):
        return fields
    for name in targets:
        candidates = [unit["id"] for unit in roster if unit["name"] == name]
        if len(candidates) != 1:
            continue
        same = [unit for unit in units if unit.roster_id == candidates[0]]
        if all(type(unit.stars) is int and 1 <= unit.stars <= 4 for unit in same):
            fields["owned_one_star_copies"][name] = sum(unit.stars == 1 for unit in same)
    return fields


def load_bank():
    path = Path(__file__).resolve().parents[1] / "data/bench720/s19-dev-bank.json"
    return json.loads(path.read_text(encoding="utf-8"))


def observe(image, scope, bank, *, census=None, roster=(), targets=()):
    """Read current pixels and return only the fields owned by bench evidence."""
    slots = classify(extract(image), scope, bank)
    return purchase_fields(slots, scope, census, roster, targets)
