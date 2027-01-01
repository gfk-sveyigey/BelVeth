"""Read bounded XP progress and certify only decisions stable across the evidence."""
from dataclasses import asdict
from math import ceil, floor

from scripts import replay_purchase
from scripts.match_strategy import Evidence, IntRange, Menu, Option, Origin, State, choose
from scripts.m2_video_learning import dist
from scripts.replay_hud720 import decode, number, edge
from scripts.replay_hud720_context import centered, extract, frame_prediction, similarity, stable_prediction


# The track starts at x188 and reaches x307 on the native 720p HUD.
TRACK_START = 188
TRACK_WIDTH = 120


def progress_pixels(image):
    crop = image.crop((183, 607, 312, 614)).convert("RGB")
    rows = list(crop.getdata())
    runs = []
    for y in (2, 3, 4):
        cyans = [i + 183 for i in range(crop.width)
                 if (lambda rgb: rgb[1] > 95 and rgb[2] > 120 and rgb[1] > 1.25 * rgb[0])(
                     rows[y * crop.width + i])]
        if cyans and TRACK_START <= cyans[0] <= TRACK_START + 5:
            length = cyans[-1] - TRACK_START + 1
            if len(cyans) >= length - 5:
                runs.append(length)
    if len(runs) < 2 or max(runs) - min(runs) > 6 or not 3 <= min(runs) <= max(runs) <= 110:
        return None
    # Margin includes measured endpoint anti-aliasing and conservative width tolerance.
    return ([max(0, floor(100 * (min(runs) - 5) / TRACK_WIDTH)),
             min(100, ceil(100 * (max(runs) + 5) / TRACK_WIDTH))], len(runs))


BUTTON_ROIS = ((190, 627, 267, 643), (191, 678, 230, 696))


def button_shapes(image):
    return [centered(edge(image, box)) for box in BUTTON_ROIS]


def close_evidence(current, prior, templates):
    """Two live text labels must agree now and in a prior same-round frame."""
    return all(any(similarity(shape, template[index]) >= 0.84 for template in templates)
               for frame in (current, prior)
               for index, shape in enumerate(frame["button_shapes"]))


def extract_frame(image):
    feature = extract(image)
    feature["xp_progress"] = progress_pixels(image)
    feature["button_shapes"] = button_shapes(image)
    return feature


def matching_health(current, prior, bank, hp):
    """Require the current glyphs and gold badge to match verified prior pixels."""
    if hp is None or hp <= 0:
        return False
    previous_badges = [patch for patch in prior["health"] if patch["shape"] >= 4
                       and number(decode(bank["digit"], patch["glyphs"]), 150) == hp]
    if not previous_badges or previous_badges[-1]["y"] - previous_badges[0]["y"] > 6:
        return False
    for old in previous_badges:
        for patch in current["health"]:
            if (patch["shape"] >= 4 and patch["y"] == old["y"] and patch["glyphs"]
                    and len(patch["glyphs"]) == len(old["glyphs"])
                    and dist(patch["badge"], old["badge"]) <= 0.003
                    and all(dist(a, b) <= 0.008 for a, b in zip(patch["glyphs"], old["glyphs"]))):
                return True
    return False


def evidence(timeline, model, templates=()):
    p = stable_prediction(timeline, *model)
    now, current = timeline[-1]
    recent = [prior for time, prior in timeline[:-1] if 0 < now - time <= 550
              and dist(prior["round_mark"], current["round_mark"]) <= 0.004]
    if (p["choice"] is None and p["phase"] == "planning" and p["shop_visible"]
            and p["xp_enabled"] and p["xp_price"] == 4
            and any(close_evidence(current, prior, templates) for prior in recent)):
        p["choice"] = "closed"
        p["choice_evidence"] = "dual_button_labels"
    current_progress = current["xp_progress"]
    if p["shop_visible"] and p["level"] is not None and current_progress is not None:
        bounds, scanlines = current_progress
        # All three aligned scanlines are positive current evidence. If one is
        # missing, require a compatible past view of the same round and HUD.
        compatible = False
        for time, prior in timeline[:-1]:
            if (0 < now - time <= 550 and prior["xp_progress"] is not None
                    and dist(prior["round_mark"], current["round_mark"]) <= 0.004
                    and dist(prior["hud"], current["hud"]) <= 0.006):
                old, _ = prior["xp_progress"]
                compatible |= max(old[0], bounds[0]) <= min(old[1], bounds[1])
        if scanlines == 3 or compatible:
            p["xp_progress"] = bounds
            p["xp_progress_evidence"] = "current_scanlines" if scanlines == 3 else "prior_confirmation"
    p.setdefault("xp_progress", None)
    if p["hp"] is None:
        candidates = set()
        for time, prior in timeline[:-1]:
            if (0 < now - time <= 550 and
                    dist(prior["round_mark"], current["round_mark"]) <= 0.004):
                hp = frame_prediction(prior, *model)["hp"]
                if matching_health(current, prior, model[0], hp):
                    candidates.add(hp)
        if len(candidates) == 1:
            p["hp"] = candidates.pop()
            p["hp_evidence"] = "current_glyph_matches_prior"
    return p


def legal_options(fields):
    if (fields.get("phase") != "planning" or fields.get("choice") != "closed"
            or fields.get("shop_visible") is not True or fields.get("xp_enabled") is not True
            or fields.get("xp_price") != 4):
        return ()
    gold, hp, level = (fields.get(key) for key in ("gold", "hp", "level"))
    if (gold is None or gold < 4 or hp == 0 or level is None or not 1 <= level < 10):
        return ()
    interval = fields.get("hp_interval")
    if interval is not None and not 0 < interval[0] <= interval[1]:
        return ()
    xp = fields.get("xp")
    progress = fields.get("xp_progress")
    if xp is not None:
        if not 0 <= xp[0] < xp[1]:
            return ()
        if progress is not None and not progress[0] <= 100 * xp[0] / xp[1] <= progress[1]:
            return ()
    elif progress is None or not 0 <= progress[0] <= progress[1] < 100:
        return ()
    return (Option("xp", "xp_button", 1, 4),)


def menu_options(fields):
    return legal_options(fields) + replay_purchase.legal_options(fields)


def advise(fields, *, match, part, pts_ms):
    revision = part * 10**9 + pts_ms
    rules = "19.2:native720-xp-evidence"
    observed = {key: Evidence(value, revision, Origin.OBSERVED)
                for key, value in fields.items() if value is not None}
    if fields.get("hp") is None and fields.get("hp_interval") is not None:
        observed["hp"] = Evidence(IntRange(*fields["hp_interval"]), revision, Origin.OBSERVED)
    if fields.get("xp") is None and fields.get("xp_progress") is not None:
        observed["xp"] = Evidence(IntRange(*fields["xp_progress"]), revision, Origin.OBSERVED)
    state = State(match, rules, revision, observed)
    purchases = replay_purchase.legal_options(fields)
    if purchases:
        observed["shop"] = Evidence(tuple(zip(fields["shop_names"], fields["shop_costs"])),
                                    revision, Origin.OBSERVED)
        observed["bench"] = Evidence(tuple(fields["bench_slots"]), revision, Origin.OBSERVED)
    options = legal_options(fields) + purchases
    result = choose(state, Menu(match, rules, state.revision, options))
    option = asdict(result.action) if result.action else None
    if result.action:
        reason = f"offline_{result.action.kind}_review"
    elif "phase" in result.blocked:
        reason = result.blocked["phase"]
        if reason == "unknown":
            reason = "unknown_phase"
    elif options:
        reason = next(iter(next(iter(result.blocked.values()), {}).values()), "policy_wait")
    else:
        reason = "no_certified_options"
    return dict(match=match, part=part, pts_ms=pts_ms, fields=fields, suggestion="wait",
                reason=reason, shadow_option=option, offline_recommendation=option,
                buy_review=[{"slot": slot + 1, "missing": replay_purchase.evaluate(fields, slot)[1]}
                            for slot, name in enumerate(fields.get("shop_names") or ())
                            if name and name != "_"])



def receipt(before, after):
    """Reconcile manually verified settled frames for one 4-gold / 4-XP debit."""
    for field in ("match", "part", "round"):
        if before.get(field) is None or before[field] != after.get(field):
            return "unverified", ["pair_context"]
    if (type(before.get("pts_ms")) is not int or type(after.get("pts_ms")) is not int
            or before["pts_ms"] >= after["pts_ms"] or before.get("xp_price") != 4):
        return "unverified", ["pair_context_or_price"]

    for snapshot in (before, after):
        xp = snapshot.get("xp")
        shop = snapshot.get("shop_names") or ()
        bench = snapshot.get("bench_slots") or ()
        if (type(snapshot.get("gold")) is not int or type(snapshot.get("level")) is not int
                or not isinstance(xp, (list, tuple)) or len(xp) != 2
                or any(type(value) is not int for value in xp) or not 0 <= xp[0] < xp[1]
                or len(shop) != 5 or any(name in (None, "?") for name in shop)
                or len(bench) != 9 or any(cell not in ("empty", "occupied") for cell in bench)):
            return "unverified", ["gold_level_xp_shop_or_bench"]

    old_xp, threshold = before["xp"]
    new_xp, new_threshold = after["xp"]
    expected_level = before["level"] + (old_xp + 4 >= threshold)
    expected_xp = old_xp + 4 - (threshold if expected_level != before["level"] else 0)
    failures = []
    if before["gold"] - after["gold"] != 4:
        failures.append("gold_delta")
    if list(before["shop_names"]) != list(after["shop_names"]):
        failures.append("shop_delta")
    if list(before["bench_slots"]) != list(after["bench_slots"]):
        failures.append("bench_delta")
    if after["level"] != expected_level:
        failures.append("level_delta")
    if new_xp != expected_xp or (expected_level == before["level"] and new_threshold != threshold):
        failures.append("xp_delta")
    return ("mismatch", failures) if failures else ("confirmed", [])
