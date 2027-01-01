"""Conservative native HUD checks and short causal context for offline replay."""
from collections import defaultdict
from math import sqrt

from scripts import replay_hud720 as base
from scripts.m2_video_learning import dist
from scripts.m2_visual_features import vector
from scripts.replay_advice import classify


def centered(values):
    mean = sum(values) / len(values)
    scale = sqrt(sum((value - mean) ** 2 for value in values))
    return [(value - mean) / scale for value in values] if scale else [0] * len(values)


def similarity(a, b):
    return sum(x * y for x, y in zip(a, b))


def max_run(pixels, predicate):
    best = run = 0
    for pixel in pixels:
        run = run + 1 if predicate(*pixel) else 0
        best = max(best, run)
    return best


def fee_band(image, x):
    # Narrow background strip to the left of the coin and numeral, below art.
    return vector(image, (x-30, 699, x-21, 712), (1, 1))


def gold_stroke(r, g, b):
    return r > 105 and g > 75 and r > 1.25 * b and g > 1.12 * b


def health_shape(image, y):
    # Both arms of the gold chevron must bracket its leftmost point.
    squares = [(1182, y-2), (1186, y-7), (1186, y+4), (1190, y-11), (1190, y+8)]
    return sum(sum(gold_stroke(*image.getpixel((x+dx, py+dy)))
                   for dx in range(-1, 2) for dy in range(-2, 3)) >= 2
               for x, py in squares)


def color_runs(image, box, predicate, minimum):
    roi = image.crop(box)
    return sum(max_run(roi.crop((0, y, roi.width, y+1)).getdata(), predicate) >= minimum
               for y in range(roi.height))


def extract(image):
    evidence = base.extract(image)
    original = image.convert("RGB")
    evidence["shape"] = centered(evidence["phase"])
    evidence["headers"] = {
        "augment": centered(base.edge(original, (583, 116, 697, 152))),
        "component_anvil": centered(base.edge(original, (610, 552, 670, 576))),
    }
    evidence["round_mark"] = vector(original, (507, 1, 541, 20), (12, 7))
    evidence["fee_bands"] = [fee_band(original, x) for x in base.FEE_X]
    evidence["shop_art"] = [vector(original, (329+135*i, 623, 439+135*i, 687), (4, 3))
                            for i in range(5)]
    for patch in evidence["health"]:
        y = patch["y"]
        patch["shape"] = health_shape(original, y)
        if patch["shape"] >= 4:
            patch["variants"] = [base.glyphs(original, (1190, y-8, 1220, y+8), threshold)
                                 for threshold in (120, 158, 180)]
    evidence["xp_variants"] = [base.glyphs(original, (265, 590, 298, 604), threshold)
                               for threshold in (122, 153, 171)]
    evidence["hostile_bars"] = color_runs(
        original, (350, 83, 918, 280), lambda r, g, b: r > 90 and r > g*2 and r > b*1.8, 18)
    evidence["bench_bars"] = [
        color_runs(original, (x-30, 461, x+31, 493),
                   lambda r, g, b: g > 95 and g > r*1.55 and g > b*1.35, 27) >= 2
        for x in (271, 350, 430, 510, 590, 671, 751, 831, 911)
    ]
    return evidence


def build(rows, directory):
    from PIL import Image

    bank = defaultdict(list)
    for row in rows:
        with Image.open(directory / row["file"]) as image:
            features = extract(image)
        labels = row["labels"]
        if labels.get("phase") in {"planning", "combat"}:
            bank["shape"].append([features["shape"], labels["phase"]])
        if labels.get("choice") in features["headers"]:
            label = labels["choice"]
            bank["header"].append([features["headers"][label], label])
        for band, fee in zip(features["fee_bands"], labels.get("shop_costs", [])):
            if fee:
                bank["fee"].append([band, fee])
    return bank


def health_candidate(features, bank):
    groups = defaultdict(list)
    for patch in features["health"]:
        if patch["shape"] < 4:
            continue
        values = [base.number(base.decode(bank["digit"], variant), 150)
                  for variant in [patch["glyphs"], *patch.get("variants", [])]]
        groups[(patch["y"] - 104)//54].extend((patch["shape"], value) for value in values)
    viable = [items for items in groups.values() if max(score for score, _ in items) == 5]
    if len(viable) != 1:
        return None
    strong = [value for score, value in viable[0] if score >= 4 and value is not None]
    if not strong or len(set(strong)) != 1:
        return None
    return strong[0] if len(strong) >= 2 else None


def xp_candidate(features, bank):
    values = []
    for glyphs in features["xp_variants"]:
        text = base.decode(bank["digit"], glyphs)
        if text and text.count("/") == 1:
            xp = [base.number(value, 120) for value in text.split("/")]
            if None not in xp and xp[0] <= xp[1]:
                values.append(tuple(xp))
    return list(values[0]) if len(values) >= 2 and len(set(values)) == 1 else None


def frame_prediction(features, bank, context_bank, art, roster):
    p = base.predict(features, bank)
    correlations = {
        label: max((similarity(example, features["shape"])
                    for example, name in context_bank["shape"] if name == label), default=0)
        for label in ("planning", "combat")
    }
    watermark = correlations["planning"] >= 0.54 and (
        correlations["planning"] >= correlations["combat"] + 0.20) and features["hostile_bars"] < 4
    titles = [label for example, label in context_bank["header"]
              if similarity(example, features["headers"][label]) >= 0.78]
    if len(set(titles)) == 1:
        p["choice"] = titles[0]
    elif len(set(titles)) > 1:
        p["choice"] = None
    modal = p["choice"] in {"carousel", "component_anvil", "augment"}
    visual_hp = health_candidate(features, bank)
    if p["hp"] is None:
        p["hp"] = visual_hp
    elif visual_hp is not None and p["hp"] != visual_hp:
        p["hp"] = None
    if p["xp"] is None and p["shop_visible"]:
        p["xp"] = xp_candidate(features, bank)
    if p["hp"] == 0:
        p["phase"] = "eliminated"
    elif modal:
        p["phase"] = "choice"
    elif watermark:
        p["phase"] = "planning"
    elif (p["phase"] == "combat" and features["hostile_bars"] >= 7
          or features["hostile_bars"] >= 18 and correlations["planning"] < 0.30):
        p["phase"] = "combat"
    else:
        p["phase"] = None

    p["bench_occupied_min"] = None
    p["bench_free"] = None
    p["shop_names"] = None
    if p["shop_costs"]:
        fees = [digit if digit == classify(context_bank["fee"], band, (0.034, 0.85)) else None
                for digit, band in zip(p["shop_costs"], features["fee_bands"])]
        p["shop_costs"] = fees
        names = [classify(art, card, (0.004, 0.67)) if cost else None
                 for card, cost in zip(features["shop_art"], fees)]
        p["shop_names"] = [name if name and roster.get(name) == fee else None
                           for name, fee in zip(names, fees)]
    return p


def stable_prediction(timeline, bank, context_bank, art, roster):
    """History is supplied in chronological order, ending at the current frame."""
    now_ms, current = timeline[-1]
    p = frame_prediction(current, bank, context_bank, art, roster)
    # Planning can be recovered only with agreement from two nearby frames on
    # the same round HUD, with no hostile bars and a visible shop now.
    nearby = {
        ms: features for ms, features in timeline[:-1]
        if 0 < now_ms - ms <= 1100 and dist(features["round_mark"], current["round_mark"]) <= 0.004
    }
    prior = list(nearby.values())
    p["phase_from_history"] = False
    p["context_frames"] = len(prior)
    if (p["phase"] is None and p["choice"] == "closed" and p["shop_visible"]
            and len(prior) >= 2 and max(nearby) - min(nearby) >= 250
            and current["hostile_bars"] < 4
            and all(frame_prediction(features, bank, context_bank, art, roster)["phase"] == "planning"
                    for features in prior)):
        p["phase"] = "planning"
        p["phase_from_history"] = True
    if p["phase"] == "planning" and prior:
        occupied = [all(frame["bench_bars"][i] for frame in [*prior, current]) for i in range(9)]
        p["bench_occupied_min"] = sum(occupied) or None
        # Adjacent detection windows can overlap a shifted unit bar.
        # Occupancy observations cannot certify a full bench.
    return p


def inputs():
    from scripts.replay_advice import fit, load

    art_model, _, roster = fit()
    return (base.load_bank(), load("data/strategy/hud720-context-bank.json"),
            art_model["shop"], roster)


def from_files(directory, row, model):
    from PIL import Image

    timeline = []
    for frame in [*row.get("history", []), row]:
        with Image.open(directory / frame["file"]) as image:
            timeline.append((frame["pts_ms"], extract(image)))
    return stable_prediction(timeline, *model)
