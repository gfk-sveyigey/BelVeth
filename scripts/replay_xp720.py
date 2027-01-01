"""Exact native HUD observations and ordered XP debit evidence for S19 19.2."""
from scripts import replay_hud720 as hud
from scripts.m2_video_learning import dist
from scripts.m2_visual_features import vector
from scripts.replay_advice import classify


# These are the verified thresholds on either side of the supported crossing.
XP_THRESHOLDS = {6: 36, 7: 60}
XP_BOX = (263, 590, 295, 602)
ROUND_BOX = (507, 1, 541, 20)
VIEW_BOXES = ((153, 440, 245, 551), (289, 11, 450, 53))
MAX_PAIR_MS = 750


def extract(image):
    if image.size != hud.SIZE:
        raise ValueError("expected a native 1280×720 frame")
    return {
        "level": [hud.glyphs(image, hud.DIGIT_BOXES["level"], t) for t in (122, 130, 140)],
        "gold": [hud.glyphs(image, hud.DIGIT_BOXES["gold"], t) for t in (122, 126, 130, 134, 140)],
        "xp": [hud.glyphs(image, XP_BOX, t) for t in (122, 130, 134, 138, 140, 142)],
        "round": vector(image, ROUND_BOX, (12, 7)),
        "view": [vector(image, box, (16, 12)) for box in VIEW_BOXES],
    }


def read_consensus(samples, bank):
    reads = [hud.decode(bank["digit"], glyphs) for glyphs in samples]
    values = {read for read in reads if read is not None}
    if len(values) == 1 and sum(value is not None for value in reads) >= 2:
        return values.pop()
    return None


def read(features, bank, *, hud_visible):
    """Read one frame only. Competing readings and transitional XP stay unknown."""
    if hud_visible is not True:
        return {"level": None, "gold": None, "xp": None}
    level = hud.number(read_consensus(features["level"], bank), 11) or None
    gold = hud.number(read_consensus(features["gold"], bank), 250)
    text = read_consensus(features["xp"], bank)
    xp = None
    if text and text.count("/") == 1:
        current, target = (hud.number(part, 120) for part in text.split("/"))
        if (current is not None and target is not None and 0 <= current < target
                and XP_THRESHOLDS.get(level, target) == target):
            xp = [current, target]
    return {"level": level, "gold": gold, "xp": xp if level else None}


def observe(image, bank, *, source, part, view_id, pts_ms):
    """Capture a self-contained snapshot. View identity is supplied by the caller."""
    visual = extract(image)
    layout = hud.extract(image)
    visible = classify(bank["hud"], layout["hud"], hud.LIMITS["hud"]) == "open"
    shop_open = classify(bank["shop"], layout["shop"], hud.LIMITS["shop"]) == "open"
    price = hud.number(hud.decode(bank["digit"], layout["digits"]["xp_price"]), 9)
    return dict(source=source, part=part, view_id=view_id, pts_ms=pts_ms, visual=visual,
                xp_price=price if shop_open and layout["xp_enabled"] else None,
                **read(visual, bank, hud_visible=visible))


def same_view(before, after):
    """Compare the round indicator and two static board regions."""
    return (len(before["view"]) == len(after["view"]) == len(VIEW_BOXES)
            and dist(before["round"], after["round"]) <= 0.004
            and all(dist(a, b) <= 0.006 for a, b in zip(before["view"], after["view"])))


def debit(before, after):
    """Check just the HUD debit. The caller still owns shop and bench evidence.

    Each snapshot includes source, part, view_id, pts_ms, visual (extract output),
    gold, level, xp and, for the before frame, xp_price.
    """
    for field in ("source", "part", "view_id"):
        if before.get(field) is None or before[field] != after.get(field):
            return "unverified", ["pair_context"]
    if (type(before.get("pts_ms")) is not int or type(after.get("pts_ms")) is not int
            or not 0 < after["pts_ms"] - before["pts_ms"] <= MAX_PAIR_MS
            or before.get("visual") is None or after.get("visual") is None
            or not same_view(before["visual"], after["visual"])):
        return "unverified", ["pair_context"]
    if type(before.get("xp_price")) is not int or before["xp_price"] != 4:
        return "unverified", ["xp_price"]
    for snapshot in (before, after):
        xp = snapshot.get("xp")
        if (type(snapshot.get("gold")) is not int or snapshot["gold"] < 0
                or type(snapshot.get("level")) is not int or not 1 <= snapshot["level"] < 10
                or not isinstance(xp, (list, tuple)) or len(xp) != 2
                or any(type(n) is not int for n in xp) or not 0 <= xp[0] < xp[1]
                or XP_THRESHOLDS.get(snapshot["level"], xp[1]) != xp[1]):
            return "unverified", ["gold_level_xp"]

    old_xp, old_target = before["xp"]
    new_xp, new_target = after["xp"]
    levels_up = old_xp + 4 >= old_target
    expected_level = before["level"] + levels_up
    expected_xp = old_xp + 4 - (old_target if levels_up else 0)
    expected_target = XP_THRESHOLDS.get(expected_level) if levels_up else old_target
    if expected_target is None:
        return "unverified", ["level_threshold"]
    failures = []
    if before["gold"] - after["gold"] != 4:
        failures.append("gold_delta")
    if after["level"] != expected_level:
        failures.append("level_delta")
    if new_xp != expected_xp or new_target != expected_target:
        failures.append("xp_delta")
    return ("mismatch", failures) if failures else ("confirmed", [])
