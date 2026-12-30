"""Minimal fixed-frame reader for the synthetic M1 contract (not game OCR)."""
from scripts.micro_arena import State, Offer


def observe(frame, rules):
    if frame["layout"] != rules["layout"]:
        raise ValueError("unrecognized layout")
    p = rules["gold_pixels"]
    cells = frame["gold_strip"]
    if not cells or any(v not in p.values() for v in cells):
        raise ValueError("invalid synthetic frame")
    gold = None if p["occluded"] in cells else cells.count(p["unit"])
    slots = tuple(Offer(**rules["offer"]) if on else None for on in frame["offer_mask"])
    if len(slots) != rules["shop_slots"]:
        raise ValueError("incorrect shop size")
    return State(gold, slots, (None,), (None,), 1, version=frame["version"])
