"""Independent single-frame S19 HUD route using the v1 pixel-anchor bank."""
from hashlib import sha256
from statistics import mean

from PIL import Image

SIZE = (1280, 720)
ROUND = (484, 0, 787, 22)
BOTTOM = (176, 582, 315, 611)
SCENE = (323, 150, 957, 521)
FIELDS = {
    "gold": (634, 589, 659, 607),
    "level": (182, 588, 211, 606),
    "xp": (251, 587, 301, 605),
}


def descriptor(image, box, size):
    return image.crop(box).resize(size, Image.Resampling.BOX).tobytes()


def near(sample, refs, limit):
    return any(mean((x - y) ** 2 for x, y in zip(sample, ref, strict=True)) <= limit**2
               for ref in refs)


def inspect_health_anchor(image):
    """Localize the expanded HP plate independently of avatar rim color."""
    import numpy as np

    pixels = np.asarray(image.crop((1177, 102, 1272, 556)), dtype=np.int16)
    r, g, b = pixels.transpose(2, 0, 1)
    gold = (r >= 110) & (g >= 80) & (r > 1.25 * b) & (g > 1.15 * b) & (r < 1.65 * g)
    dark = pixels.max(axis=2) < 65
    candidates = []
    for center in range(122, 539):
        y = center - 102
        arms = [
            sum(gold[y + sign * dy - 2:y + sign * dy + 3, x - 1:x + 2].any()
                for dy, x in ((2, 6), (5, 8), (8, 11), (10, 14)))
            for sign in (-1, 1)
        ]
        ink = gold[y - 11:y + 11, :16].sum()
        background = dark[y - 8:y + 9, 13:42].mean()
        if min(arms) >= 3 and 24 <= ink <= 100 and background >= 0.64:
            candidates.append((center, sum(arms) + background, ink))
    if not candidates:
        return None, "hp_badge_unresolved"
    # Neighboring matches describe the same plate. Widely separated matches
    # cannot establish a unique highlighted player.
    centers = [center for center, _, _ in candidates]
    if max(centers) - min(centers) > 12:
        return None, "hp_badge_ambiguous"
    y, _, _ = max(candidates, key=lambda row: (row[1], row[2]))
    return (1190, y - 12, 1219, y + 13), None


def health_roi(image):
    return inspect_health_anchor(image)[0]


def field(status="unknown", *, box=None, value=None, reason=None, method=None):
    return dict(status=status, value=value, evidence_box=box, reason=reason, method=method)


def hp_owner(image, box, context):
    """Bind the plate only to reviewed evidence for this decoded frame and row."""
    if box is None or context is None:
        return field(reason="highlighted_player_unverified")
    if context.get("rgb_sha256") != sha256(image.tobytes()).hexdigest():
        return field(reason="owner_frame_mismatch")
    row_y = context.get("highlighted_row_y")
    player = context.get("highlighted_player")
    if type(row_y) is not int or abs(row_y - (box[1] + 12)) > 10:
        return field(reason="owner_row_mismatch")
    if not isinstance(player, str) or not player.strip():
        return field(reason="highlighted_player_unverified")
    return field("known", box=box, value=player, method="reviewed_highlighted_sidebar_row")


def observe_hud(image, bank, ocr, *, owner_context=None):
    """Return HUD observations and visibility with frame-native evidence boxes.

    HP is the highlighted sidebar row. Player identity and HUD owner are external.
    """
    names = (*FIELDS, "hp")
    if image.size != SIZE:
        return "unknown", {key: field(reason="unverified_layout") for key in names}
    image = image.convert("RGB")
    scene = descriptor(image, SCENE, (8, 6))
    matches = {(row["game"], row["phase"]) for row in bank["scenes"]
               if near(scene, [row["descriptor"]], 10)}
    shared = False
    if len(matches) == 1:
        game, phase = next(iter(matches))
        if game in {"loading", "placement", "out_of_game"}:
            return "not_applicable", {key: field("not_applicable", reason="scene") for key in names}

        shared = phase == "carousel"

    round_visible = near(descriptor(image, ROUND, (18, 3)), bank["round"], 20)
    bottom_visible = not shared and round_visible and near(descriptor(image, BOTTOM, (20, 6)), bank["hud"], 24)
    boxes = dict(FIELDS) if bottom_visible else {}
    hp_box, hp_reason = (inspect_health_anchor(image) if round_visible else
                         (None, "hp_round_anchor_unresolved"))
    if hp_box:
        boxes["hp"] = hp_box
    values = {key: field(reason="anchor_unresolved") for key in names}
    values["hp"] = field(reason=hp_reason)
    if boxes and ocr is None:
        for key, box in boxes.items():
            values[key] = field(box=box, reason="ocr_not_loaded")
    elif boxes:
        readings = ocr.inspect([(image.crop(box), key) for key, box in boxes.items()])
        for (key, box), reading in zip(boxes.items(), readings, strict=True):
            value = reading["value"]
            values[key] = field("known" if value is not None else "unknown",
                                box=box, value=value, method="pp-ocrv5-mobile",
                                reason=None if value is not None else "ocr_rejected")
    values["hp"]["owner"] = hp_owner(image, hp_box, owner_context)
    return "visible" if bottom_visible else "unknown", values
