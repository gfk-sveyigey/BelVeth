"""Native 720p HUD evidence. Crops always use original pixel coordinates."""
from collections import defaultdict
from pathlib import Path

from PIL import Image, ImageFilter

from scripts.m2_visual_features import vector
from scripts.replay_advice import classify, load


SIZE = (1280, 720)
FEE_X = (441, 575, 711, 846, 984)
HUD_BOX = (176, 582, 315, 611)
BUTTON_BOX = (183, 619, 192, 714)
DIGIT_BOXES = dict(xp_price=(205, 642, 217, 658), level=(184, 589, 195, 605), xp=(267, 589, 296, 604),
                   gold=(634, 590, 659, 607))
LIMITS = dict(hud=(0.012, 0.8), shop=(0.012, 0.8), phase=(0.072, 0.88),
              choice=(0.024, 0.75), health_badge=(0.012, 0.74),
              digit=(0.13, 0.78))


def glyphs(image, box, threshold=140):
    crop = image.crop(box).convert("RGB")
    width, height = crop.size
    mask = Image.new("L", crop.size)
    mask.putdata([255 if min(rgb) >= threshold and max(rgb) - min(rgb) <= 76 else 0
                  for rgb in crop.getdata()])
    cols = [any(mask.getpixel((x, y)) for y in range(height)) for x in range(width)]
    starts = [x for x, ink in enumerate(cols) if ink and (x == 0 or not cols[x - 1])]
    ends = [x + 1 for x, ink in enumerate(cols) if ink and (x == width - 1 or not cols[x + 1])]
    results = []
    for left, right in zip(starts, ends):
        patch = mask.crop((left, 0, right, height))
        bbox = patch.getbbox()
        if bbox[3] - bbox[1] < 5:
            continue
        if right - left > 13:
            return []
        content = patch.crop(bbox).resize((8, 12), Image.Resampling.BOX)
        results.append([round(float(x) / 255, 3) for x in content.getdata()])
    return results


def edge(image, box):
    crop = image.crop(box).convert("L").filter(ImageFilter.FIND_EDGES)
    crop = crop.crop((1, 1, crop.width - 1, crop.height - 1))
    return [round(min(1, x / 100), 3)
            for x in crop.resize((24, 14), Image.Resampling.BOX).getdata()]


def extract(image):
    if image.size != SIZE:
        raise ValueError("expected a native 1280×720 frame")
    original = image.convert("RGB")
    return dict(
        hud=vector(original, HUD_BOX, (20, 6)),
        shop=vector(original, BUTTON_BOX, (3, 15)),
        phase=edge(original, (495, 146, 586, 217)),
        choice=vector(original, (276, 575, 1000, 694), (18, 9))
        + vector(original, (319, 184, 953, 521), (15, 8)),
        digits={key: glyphs(original, box) for key, box in DIGIT_BOXES.items()},
        xp_enabled=sum(b >= 85 and b > 1.25*g and g > 1.25*r
                       for r, g, b in original.crop((266, 626, 307, 658)).getdata()) >= 35,
        fees=[glyphs(original, (right - 4, 698, right + 6, 714)) for right in FEE_X],
        health=[dict(y=y, badge=vector(original, (1178, y-12, 1192, y+12), (5, 8)),
                     glyphs=glyphs(original, (1190, y-8, 1219, y+9)))
                for center in (132, 188, 242, 296, 350, 404, 458, 512)
                for y in range(center-6, center+7, 2)],
    )


def decode(bank, chars):
    if not chars or len(chars) > 5:
        return None
    values = [classify(bank, char, LIMITS["digit"]) for char in chars]
    return None if None in values else "".join(values)


def number(value, maximum):
    return int(value) if value and value.isascii() and value.isdecimal() and int(value) <= maximum else None


def predict(features, bank):
    def read(field):
        return classify(bank[field], features[field], LIMITS[field])

    hud = read("hud")
    shop = read("shop")
    choice = read("choice")
    phase = read("phase")
    # Modal choices take precedence over the board watermark. Never authorize
    # a planning action from the watermark alone when the shop is closed.
    if choice in {"carousel", "component_anvil", "augment"}:
        phase = "choice"
    elif choice != "closed" or (phase == "planning" and shop != "open"):
        phase = None
    results = dict(phase=phase, choice=choice, hp=None, level=None, xp=None, gold=None,
                   shop_costs=None, xp_price=None, xp_enabled=None,
                   shop_visible=shop == "open" if shop is not None else None)
    own = [patch for patch in features["health"] if classify(
        bank["health_badge"], patch["badge"], LIMITS["health_badge"]) == "own"]
    if own and own[-1]["y"] - own[0]["y"] <= 6:
        candidates = {number(decode(bank["digit"], item["glyphs"]), 150) for item in own}
        candidates.discard(None)
        if len(candidates) == 1:
            results["hp"] = candidates.pop()
    if results["hp"] == 0:
        results["phase"] = "eliminated"
    if hud == "open":
        fields = {name: decode(bank["digit"], glyphs) for name, glyphs in features["digits"].items()}
        level = number(fields["level"], 11)
        results["level"] = level if level and level >= 1 else None
        results["gold"] = number(fields["gold"], 250)
        xp = fields["xp"]
        if xp and xp.count("/") == 1:
            current, target = (number(item, 120) for item in xp.split("/"))
            if current is not None and target is not None and current <= target:
                results["xp"] = [current, target]
    if shop == "open":
        results["xp_enabled"] = features["xp_enabled"]
        results["xp_price"] = number(decode(bank["digit"], features["digits"]["xp_price"]), 9)
        values = [number(decode(bank["digit"], fee), 7) if len(fee) == 1 else None
                  for fee in features["fees"]]
        results["shop_costs"] = values if any(values) else None
    return results


def build(rows, directory):
    bank = defaultdict(list)
    skipped = []

    def add_chars(chars, text, location):
        if len(chars) != len(text):
            skipped.append([location, text, len(chars)])
            return
        bank["digit"].extend(zip(chars, text))

    for row in rows:
        image = Path(directory) / row["file"]
        with Image.open(image) as frame:
            features = extract(frame)
        labels = row["labels"]
        for key in ("hud", "shop", "phase", "choice"):
            if key in labels:
                bank[key].append([features[key], labels[key]])
        for key, chars in features["digits"].items():
            if key in labels:
                label = labels[key]
                text = "/".join(map(str, label)) if isinstance(label, list) else str(label)
                add_chars(chars, text, f'{row["file"]}:{key}')
        for slot, (chars, fee) in enumerate(zip(features["fees"], labels.get("shop_costs", []))):
            if fee is not None:
                add_chars(chars, str(fee), f'{row["file"]}:fee{slot+1}')
        y = labels.get("health_y")
        if y is not None:
            for patch in features["health"]:
                delta = abs(patch["y"] - y)
                if delta == 0:
                    bank["health_badge"].append([patch["badge"], "own"])
                    add_chars(patch["glyphs"], str(labels["hp"]), f'{row["file"]}:hp')
                elif delta in (24, 26, 28, 48, 52, 54, 56):
                    bank["health_badge"].append([patch["badge"], "other"])
    return dict(bank=bank, skipped=skipped)


def load_bank():
    return load("data/strategy/hud720-bank.json")["bank"]


def menu_options(fields):
    """One narrowly scoped shadow option. Shop and modal identities lack certification."""
    from scripts.match_strategy import Option

    if (fields.get("phase") != "planning" or fields.get("choice") != "closed"
            or fields.get("shop_visible") is not True or fields.get("xp_enabled") is not True
            or fields.get("xp_price") != 4):
        return ()
    gold, hp, level, xp = (fields.get(key) for key in ("gold", "hp", "level", "xp"))
    if (gold is None or gold < 4 or hp is None or not 0 < hp <= 150
            or level is None or not 1 <= level < 10 or xp is None or not 0 <= xp[0] < xp[1]):
        return ()
    return (Option("xp", "xp_button", 1, 4),)


def advise(fields, *, match, part, pts_ms):
    from dataclasses import asdict
    from scripts.match_strategy import Evidence, Menu, Origin, State, choose

    revision = part * 10**9 + pts_ms
    state = State(match, "19.2:native720-shadow", revision, {
        name: Evidence(value, revision, Origin.OBSERVED) for name, value in fields.items()
        if value is not None
    })
    options = menu_options(fields)
    trial = choose(state, Menu(state.match, state.rules, state.revision, options))
    if trial.action:
        reason = "shadow_xp_requires_independent_release"
    elif trial.blocked.get("phase") == "unknown":
        reason = "unknown_phase"
    elif "phase" in trial.blocked:
        reason = trial.blocked["phase"]
    elif options:
        reason = next(iter(trial.blocked.values()), {}).get("gold", "policy_wait")
    else:
        reason = "no_certified_options"
    return dict(match=match, part=part, pts_ms=pts_ms, fields=fields, suggestion="wait",
                reason=reason, shadow_option=asdict(trial.action) if trial.action else None)


def audit(manifest, directory, bank, predictor=None, advisor=advise, option_builder=menu_options):
    from collections import Counter

    counts = defaultdict(Counter)
    waits = Counter()
    actions = Counter()
    events = []
    for row in manifest["events"]:
        if predictor is None:
            with Image.open(directory / row["file"]) as frame:
                fields = predict(extract(frame), bank)
        else:
            fields = predictor(directory, row)
        result = advisor(fields, match=manifest["match"], part=row["part"], pts_ms=row["pts_ms"])
        labels = row["labels"]
        verified = any(option.kind == "xp" for option in option_builder(labels))
        proposed = (result["shadow_option"] or {}).get("kind") == "xp"
        actions["truth_legal_xp"] += verified
        actions["shadow_xp"] += proposed
        truth_option = advisor(labels, match=manifest["match"], part=row["part"],
                               pts_ms=row["pts_ms"])["shadow_option"]
        truth_policy = (truth_option or {}).get("kind") == "xp"
        actions["truth_policy_xp"] += truth_policy
        actions["missed_policy_xp"] += truth_policy and not proposed
        actions["policy_false_trigger"] += proposed and not truth_policy
        actions["missed_legal_xp"] += verified and not proposed
        actions["shadow_xp_confirmed"] += proposed and verified
        actions["shadow_xp_unverifiable"] += proposed and not verified
        actions["illegal_window_shadow"] += proposed and labels.get("phase") in {
            "combat", "choice", "eliminated"}
        actions["planning_blocked_by_phase"] += (labels.get("phase") == "planning"
                                                  and fields["phase"] != "planning")
        errors = []
        for field, guess in fields.items():
            target = labels.get(field)
            if field == "xp_progress" and labels.get("xp") and labels["xp"][1] > 0:
                target = 100 * labels["xp"][0] / labels["xp"][1]
            if field in {"shop_costs", "shop_names"}:
                pairs = zip(target or (None,) * 5, guess or (None,) * 5)
            else:
                pairs = [(target, guess)]
            for slot, (truth, actual) in enumerate(pairs, 1):
                stats = counts[field]
                stats["emitted"] += actual is not None
                if truth is None:
                    stats["unscored"] += actual is not None
                else:
                    stats["labeled"] += 1
                    if field == "bench_occupied_min" and actual is not None:
                        accepted = actual <= truth
                    elif field == "xp_progress" and actual is not None:
                        accepted = actual[0] <= truth <= actual[1]
                    else:
                        accepted = actual == truth
                    stats["correct"] += accepted
                    stats["wrong"] += actual is not None and not accepted
                    stats["rejected"] += actual is None
                    if actual is not None and not accepted:
                        errors.append(dict(field=field, slot=slot if field in {"shop_costs", "shop_names"} else None,
                                           truth=truth, predicted=actual))
        waits[result["reason"]] += 1
        events.append(dict(result, truth_legal_xp=verified, errors=errors))
    return dict(fields=counts, waits=waits, actions=actions, events=events)
