"""Guarded replay observations and auditable offline strategy advice."""
import argparse
from collections import Counter, defaultdict
from dataclasses import asdict
import io
import json
from pathlib import Path
import subprocess

from PIL import Image

from scripts.match_strategy import Evidence, Menu, Origin, State, choose
from scripts.m2_video_learning import dist, fit_visual
from scripts.m2_visual_features import measure


FIELDS = ("phase", "gold", "hp", "level", "xp", "shop_names", "shop_costs", "choice")
RULES = "19.2:partial-replay"


def load(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def ranking(exemplars, features):
    scores = {}
    for sample, label in exemplars:
        scores[label] = min(scores.get(label, 1.0), dist(sample, features))
    return sorted((distance, label) for label, distance in scores.items())


def classify(exemplars, vector, limits):
    ranked = ranking(exemplars, vector)
    if len(ranked) < 2:
        return None
    (distance, label), (second, _) = ranked[:2]
    cap, ratio = limits
    if distance > cap or second <= 0 or distance / second > ratio:
        return None
    return label


def fit():
    """Select rejection parameters using only the existing P1/P2 development fold."""
    rows = load("data/m2/observations-v1.json") + load("data/m2/phase-train.json")
    folds = [(fit_visual([r for r in rows if r["part"] != part]),
              [r for r in rows if r["part"] == part]) for part in ("p1", "p2")]
    limits = {}
    for field in ("visible", "phase", "gold", "shop"):
        examples = []
        for bank, validation in folds:
            for row in validation:
                label = row["labels"].get(field)
                if label is None or field not in bank:
                    continue
                feature = row["features"][field]
                items = zip(feature, label) if field == "shop" else [(feature, label)]
                examples.extend((ranking(bank[field], vector), truth)
                                for vector, truth in items if truth != "?")

        def loss(cap, ratio):
            result = 0
            for ranked, truth in examples:
                if len(ranked) < 2:
                    continue
                (best, label), (second, _) = ranked[:2]
                if best > cap or second <= 0 or best / second > ratio:
                    result += 1
                elif label != truth:
                    result += 5
            return result

        limits[field] = min(((cap, ratio)
                             for cap in (0, 0.0005, 0.001, 0.002, 0.004, 0.008, 0.016, 0.032)
                             for ratio in (0.3, 0.5, 0.7, 0.85, 0.95)),
                            key=lambda pair: (loss(*pair), pair))
    costs = defaultdict(set)
    for unit in load("data/roster/s19.json")["units"]:
        costs[unit["name"]].add(unit["cost"])
    costs["烈娜塔"] = costs["烈娜塔·戈拉斯克"]
    return fit_visual(rows), limits, {name: next(iter(values)) for name, values in costs.items()
                                     if len(values) == 1}


def evidence(features, model):
    bank, limits, roster_costs = model
    found = dict.fromkeys(FIELDS)
    visible = classify(bank["visible"], features["visible"], limits["visible"])
    if visible is not True:
        return found
    for field in ("phase", "gold"):
        found[field] = classify(bank[field], features[field], limits[field])
    names = [classify(bank["shop"], slot, limits["shop"]) for slot in features["shop"]]
    if any(name is not None for name in names):
        found["shop_names"] = ["烈娜塔·戈拉斯克" if name == "烈娜塔" else name for name in names]
        found["shop_cost_hints"] = [roster_costs.get(name) for name in names]
    return found


def advise(fields, *, match, part, pts_ms):
    # Part number avoids collisions when the same match crosses files.
    revision = part * 10**9 + pts_ms
    state = State(match, RULES, revision, {
        name: Evidence(value, revision, Origin.INFERRED if name == "shop_cost_hints" else Origin.OBSERVED)
        for name, value in fields.items()
        if value is not None
    })
    decision = choose(state, Menu(match, RULES, revision, ()))
    reason = decision.blocked.get("phase", "no_certified_options")
    if reason == "unknown":
        reason = "unknown_phase"
    missing = [key for key, value in fields.items() if value is None]
    review = []
    if reason == "no_certified_options":
        review = [
            {"slot": slot, "candidate": name, "checks": ["identity", "price", "bench_capacity"]}
            for slot, name in enumerate(fields.get("shop_names") or (), start=1)
            if name not in (None, "_")
        ]
    return dict(match=match, part=part, pts_ms=pts_ms, fields=fields, missing=missing,
                suggestion="wait", reason=reason, review=review, decision=asdict(decision))


def inspect(frame, model, **location):
    return advise(evidence(measure(frame.convert("RGB")), model), **location)


def audit(manifest, frame_dir, model, cache=None):
    results = []
    counts = {key: Counter(labeled=0, known=0, correct=0, wrong=0, abstained=0,
                           emitted=0, emitted_unscored=0) for key in (*FIELDS, "shop_cost_hints")}
    impacts = Counter()
    waits = Counter()
    for event in manifest["events"]:
        part, pts = event["part"], event["pts_ms"]
        if cache is None:
            with Image.open(frame_dir / event["file"]) as image:
                features = measure(image.convert("RGB"))
        else:
            features = cache[f"{part}:{pts}"]
        result = advise(evidence(features, model), match=manifest["match"], part=part, pts_ms=pts)
        actual_phase = event["labels"].get("phase")
        if actual_phase == "planning" and result["reason"] != "no_certified_options":
            impacts["planning_blocked_by_phase"] += 1
        if actual_phase in {"combat", "choice", "eliminated", "opening"} and result["reason"] == "no_certified_options":
            impacts["unsafe_window_classification"] += 1
        waits[result["reason"]] += 1
        errors = []
        for key, stats in counts.items():
            actual = event["labels"].get("shop_costs" if key == "shop_cost_hints" else key)
            predicted = result["fields"].get(key)
            pairs = zip(actual or [None] * 5, predicted or [None] * 5) if key in (
                "shop_names", "shop_costs", "shop_cost_hints") else [(actual, predicted)]
            for slot, (truth, guess) in enumerate(pairs, start=1):
                stats["emitted"] += guess is not None
                if truth is None:
                    stats["emitted_unscored"] += guess is not None
                    continue
                stats["labeled"] += 1
                stats["known"] += guess is not None
                stats["correct"] += guess == truth
                stats["wrong"] += guess is not None and guess != truth
                stats["abstained"] += guess is None
                if guess is not None and guess != truth:
                    errors.append(dict(field=key, slot=slot if key.startswith("shop_") else None,
                                       truth=truth, predicted=guess,
                                       effect="phase_blocks_planning" if key == "phase" and
                                       actual_phase == "planning" else "no_action_issued"))
        results.append(dict(result, errors=errors))
    return dict(fields=counts, waits=waits, impacts=impacts, action_suggestions=0, events=results)


def read_frame(path, ms, *, native=False):
    transform = [] if native else ["-vf", "scale=852:480"]
    image = subprocess.run(
        ["ffmpeg", "-v", "error", "-ss", str(ms / 1000), "-i", str(path),
         "-map", "0:v:0", "-frames:v", "1", *transform,
         "-f", "image2pipe", "-vcodec", "png", "-"],
        capture_output=True, check=True, timeout=30,
    )
    return Image.open(io.BytesIO(image.stdout))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    inputs = parser.add_mutually_exclusive_group(required=True)
    inputs.add_argument("--video", type=Path)
    inputs.add_argument("--frame", type=Path)
    inputs.add_argument("--audit", type=Path)
    parser.add_argument("--frame-dir", type=Path)
    parser.add_argument("--native720", action="store_true")
    parser.add_argument("--native-context", action="store_true")
    parser.add_argument("--native-xp-progress", action="store_true")
    parser.add_argument("--features", type=Path)
    parser.add_argument("--match", default="local-replay")
    parser.add_argument("--part", type=int, default=1)
    parser.add_argument("--ms", type=int, default=0)
    args = parser.parse_args()
    if args.native720 or args.native_context or args.native_xp_progress:
        from scripts import replay_hud720 as native
        from scripts import replay_hud720_context as context
        from scripts import replay_xp_progress as xp

        bank = native.load_bank()
        model = context.inputs() if args.native_context or args.native_xp_progress else None
        templates = load("data/strategy/hud720-xp-buttons.json") if args.native_xp_progress else ()
        advisor = xp.advise if args.native_xp_progress else native.advise
        extractor = xp.extract_frame if args.native_xp_progress else context.extract
        evidence = (lambda timeline: xp.evidence(timeline, model, templates)) if args.native_xp_progress else (
            lambda timeline: context.stable_prediction(timeline, *model))
        if args.audit:
            if args.frame_dir is None or args.features is not None:
                parser.error("native audit requires --frame-dir and original 1280×720 frames")
            def predict_row(directory, row):
                if not args.native_xp_progress:
                    return context.from_files(directory, row, model)
                timeline = []
                for entry in [*row.get("history", []), row]:
                    with Image.open(directory / entry["file"]) as frame:
                        timeline.append((entry["pts_ms"], extractor(frame)))
                return evidence(timeline)

            result = native.audit(load(args.audit), args.frame_dir, bank,
                                  predictor=predict_row if model is not None else None,
                                  advisor=advisor, option_builder=xp.menu_options
                                  if args.native_xp_progress else native.menu_options)
        else:
            if model is not None:
                if args.video:
                    points = [time for time in (args.ms-1000, args.ms-500, args.ms) if time >= 0]
                    timeline = []
                    for time in points:
                        with read_frame(args.video, time, native=True) as frame:
                            timeline.append((time, extractor(frame)))
                    fields = evidence(timeline)
                else:
                    with Image.open(args.frame) as frame:
                        fields = evidence([(args.ms, extractor(frame))])
            else:
                frame = read_frame(args.video, args.ms, native=True) if args.video else Image.open(args.frame)
                with frame:
                    fields = native.predict(native.extract(frame), bank)
            result = advisor(fields, match=args.match, part=args.part, pts_ms=args.ms)
        print(json.dumps(result, ensure_ascii=False, indent=2))
        raise SystemExit
    model = fit()
    if args.audit:
        if (args.frame_dir is None) == (args.features is None):
            parser.error("--audit requires exactly one of --frame-dir or --features")
        cache = load(args.features) if args.features else None
        result = audit(load(args.audit), args.frame_dir, model, cache)
    else:
        frame = read_frame(args.video, args.ms) if args.video else Image.open(args.frame)
        with frame:
            result = inspect(frame, model, match=args.match, part=args.part, pts_ms=args.ms)
    print(json.dumps(result, ensure_ascii=False, indent=2))
