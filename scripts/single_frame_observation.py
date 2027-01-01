"""Read one local image and emit a versioned, read-only frame observation."""
import argparse
from contextlib import redirect_stdout
import json
from pathlib import Path
import unicodedata
from functools import lru_cache
import sys
from time import perf_counter

from PIL import Image

from scripts import single_frame_anchors as anchors
from scripts import vision_scene_probe, vision_view_probe
from scripts.vision_hud_ocr import hp_owner, inspect_health_anchor


SCHEMA = "belveth.frame-observation/1"
LAYOUT_SIZES = {(1280, 720), (852, 480), (1920, 1080)}
SHOP_REGION = (181, 615, 993, 719)
BOARD_REGION = (198, 49, 978, 461)
BENCH_REGION = (198, 459, 978, 553)
HUD_FIELDS = anchors.HUD_FIELDS
project = anchors.project


def field(status="unknown", value=None, *, box=None, method=None, reason=None):
    return dict(status=status, value=value, evidence_box=box, method=method, reason=reason)


def known(value, box, method):
    return field("known", value, box=box, method=method)


def normalize_name(value):
    return "".join(char for char in unicodedata.normalize("NFKC", value)
                   if char.isalnum())


@lru_cache(maxsize=1)
def roster_names():
    data = Path(__file__).resolve().parents[1] / "data/roster/s19.json"
    roster = {}
    for unit in json.loads(data.read_text(encoding="utf-8"))["units"]:
        roster.setdefault(normalize_name(unit["name"]), []).append(unit)
    # The shown short name appears in the existing source labels.
    roster["烈娜塔"] = roster.get("烈娜塔戈拉斯克", [])
    return roster


def roster_identity(text):
    matches = roster_names().get(normalize_name(text), []) if text else []
    return matches[0] if len(matches) == 1 else None


def derived_cost(unit, context, slot):
    scope = (context or {}).get("rule_scope", {})
    if (scope.get("rules_id") != "s19:19.2:standard:ordinary-purchase-v1"
            or scope.get("patch") != "19.2" or scope.get("mode") != "standard"
            or scope.get("ordinary_slots", {}).get(str(slot)) is not True
            or not scope.get("evidence")):
        return field(reason="rule_scope_or_price_exception_unverified")
    result = known(unit["cost"], None, "versioned_roster_rule")
    result["origin"] = "rule_derived"
    return result


def observe(image, model, *, source=None, part=None, pts_ms=None, view_context=None,
            ocr=None, detector=None):
    started = perf_counter()
    image = image.convert("RGB")
    size = image.size
    candidate_layout = size in LAYOUT_SIZES
    ocr_state = "loaded" if ocr else "not_loaded"
    detector_state = detector.status if detector else "not_loaded"
    metadata = dict(source=source, part=part, pts_ms=pts_ms, size=list(size))
    scope = dict(game=field(), phase=field(), view=field(), overlays=field(),
                 local_player=field(), observed_player=field())
    owner = {key: field() for key in ("hud", "shop", "bench", "board")}
    areas = {key: dict(visibility="unknown", box=None) for key in owner}
    ocr_requests = []
    name_requests = []
    values = {key: field(reason="layout_unverified") for key in HUD_FIELDS}
    values["hp"] = field(reason="layout_unverified")
    shop = [dict(slot=i, state=field(reason="layout_unverified"), identity=field(), cost=field())
            for i in range(1, 6)]
    bench = [dict(slot=i, state=field(reason="layout_unverified")) for i in range(1, 10)]
    board = field(reason="layout_unverified")
    if view_context:
        for key in ("view", "local_player", "observed_player"):
            if key in view_context:
                scope[key] = known(view_context[key], None, "reviewed_frame_metadata")
        for key, value in view_context.get("owners", {}).items():
            if key in owner and value is not None:
                owner[key] = known(value, None, "reviewed_frame_metadata")
    layout = field(reason="unsupported_image_dimensions")
    if candidate_layout:
        observations = anchors.capture(image)
        round_visible = anchors.near(observations["round"], model["round"], 20)
        hud_visible = anchors.near(observations["hud"], model["hud"], 24)
        buttons_visible = anchors.near(observations["buttons"], model["buttons"], 23)
        cards = [anchors.classify_slot(card, model) for card in observations["cards"]]
        recognized = sum(state is not None for state, _, _, _ in cards)
        shop_visible = hud_visible and buttons_visible and recognized >= 2
        scene_matches = [entry for entry in model["scenes"]
                         if anchors.distance(observations["scene"], entry["descriptor"]) <= 10]
        scene_values = {(entry["game"], entry["phase"], tuple(entry["overlays"]))
                        for entry in scene_matches}
        layout = field(reason="anchors_unresolved")
        if round_visible and (hud_visible or shop_visible):
            layout = known("s19-anchored", project(anchors.ROUND_BOX, size), "independent_pixel_anchors")
            scope["game"] = known("in_game", project(anchors.ROUND_BOX, size), "round_and_bottom_anchors")
        if len(scene_values) == 1:
            game, phase, overlays = scene_values.pop()
            box = project(anchors.SCENE_BOX, size)
            if game not in (None, "unknown") and scope["game"]["status"] == "unknown":
                scope["game"] = known(game, box, "scene_reference")
            if phase not in (None, "unknown"):
                scope["phase"] = known(phase, box, "scene_reference")
            if overlays:
                scope["overlays"] = known(list(overlays), box, "scene_reference")
        scene_probe = vision_scene_probe.observe(image, vision_scene_probe.load_templates())
        mode, _, view_evidence = vision_view_probe.observe_view(
            image, scene_probe, vision_view_probe.load_templates())
        if mode != "unknown" and scope["view"]["status"] == "unknown":
            scope["view"] = known(mode, None, "native_view_anchors")
            scope["view"]["anchors"] = view_evidence
        if scene_probe["phase"] == "carousel":
            scope["phase"] = known("carousel", list(vision_scene_probe.CROPS["carousel_icon"]),
                                   "carousel_and_return_anchors")
            owner["board"] = known("public", None, "carousel_and_return_anchors")
        shared = scope["phase"]["value"] == "carousel"
        scene_outside = scope["game"]["value"] in {"loading", "placement", "out_of_game"}
        covered = (scope["overlays"]["value"] or [])
        shop_hidden = any(kind in covered for kind in ("unit_drag", "dragging", "item_choice"))
        hud_status = "not_applicable" if scene_outside or shared else "visible" if (
            hud_visible and round_visible) else "unknown"
        gate = scene_probe["visibility"]["shop"]
        shop_status = "not_applicable" if scene_outside or shared else "hidden" if (
            shop_hidden or gate == "hidden") else "visible" if (
            shop_visible and round_visible and (gate == "visible" or size != anchors.REFERENCE_SIZE)
        ) else "unknown"
        areas["hud"] = dict(visibility=hud_status, box=project(anchors.HUD_BOX, size))
        areas["shop"] = dict(visibility=shop_status, box=project(SHOP_REGION, size))
        for key, roi in (("board", BOARD_REGION), ("bench", BENCH_REGION)):
            vis = "not_applicable" if shared or scene_outside else "unknown"
            if vis == "unknown" and scope["phase"]["value"] in {"pve_prep", "pve_combat", "prep",
                                                                "planning", "combat"}:
                vis = "partial" if covered else "visible"
            areas[key] = dict(visibility=vis, box=project(roi, size))
        for key, roi in HUD_FIELDS.items():
            box = project(roi, size)
            if hud_status == "visible" and (key != "xp_price" or shop_status == "visible"):
                if ocr:
                    ocr_requests.append((key, box))
                else:
                    values[key] = field(box=box, reason="ocr_not_loaded")
            else:
                status = hud_status if hud_status in {"not_applicable", "hidden"} else "unknown"
                values[key] = field(status, box=box, reason="hud_visibility")
        hp_box, hp_reason = (inspect_health_anchor(image)
                             if round_visible and size == anchors.REFERENCE_SIZE else
                             (None, "hp_layout_or_round_unverified"))
        health_owner = hp_owner(image, hp_box, view_context)
        values["hp"] = field(box=hp_box, reason=hp_reason or "ocr_not_loaded")
        if hp_box and ocr:
            ocr_requests.append(("hp", hp_box))
        for index, row in enumerate(shop):
            boxes = anchors.card_boxes(index)
            box = project(boxes["card"], size)
            state, price, edge, band = cards[index]
            if shop_status != "visible" or state is None:
                status = shop_status if shop_status in {"not_applicable", "hidden"} else "unknown"
                for key in ("state", "identity", "cost"):
                    row[key] = field(status, box=box, reason="shop_visibility_or_slot_evidence")
                continue
            row["state"] = known(state, box, "card_color_or_empty_reference")
            if state == "empty":
                row.update(cost=field("not_applicable"), identity=field("not_applicable"))
            else:
                row["cost"] = field(reason="identity_or_rule_scope_unknown")
                row["appearance"] = {
                    name: dict(box=project(boxes[name], size), rgb=observations["cards"][index][name])
                    for name in ("frame_edge", "name_band")
                }
                if ocr:
                    name_requests.append((row, project(boxes["name_text"], size)))
                else:
                    row["identity"] = field(reason="ocr_not_loaded")
        if ocr_requests or name_requests:
            requests = [(image.crop(box), key) for key, box in ocr_requests]
            requests += [(image.crop(box), "shop_name") for _, box in name_requests]
            readings = ocr.inspect(requests)
            for (key, box), reading in zip(ocr_requests, readings[:len(ocr_requests)], strict=True):
                value = reading["value"]
                values[key] = (known(value, box, "pp-ocrv5-mobile") if value is not None else
                               field(box=box, method="pp-ocrv5-mobile", reason="ocr_rejected"))
                values[key]["confidence"] = reading["score"]
            for (row, box), reading in zip(name_requests, readings[len(ocr_requests):], strict=True):
                unit = roster_identity(reading["value"])
                row["identity"] = (known(dict(id=unit["id"], name=unit["name"]), box,
                                         "pp-ocrv5-mobile_exact_roster_name") if unit else
                                   field(box=box, method="pp-ocrv5-mobile",
                                         reason="ocr_or_unique_roster_identity_rejected"))
                row["identity"]["raw_text"] = reading["text"]
                row["identity"]["confidence"] = reading["score"]
                if unit:
                    row["cost"] = derived_cost(unit, view_context, row["slot"])
        values["hp"]["owner"] = health_owner
        for row in bench:
            row["state"] = field("not_applicable" if areas["bench"]["visibility"] == "not_applicable"
                                 else "unknown", reason="bench_slots_unverified")
        if detector and detector.status == "loaded" and areas["board"]["visibility"] == "visible":
            board = known(detector(image, areas), areas["board"]["box"], "yolo26s")
        else:
            board = field("not_applicable" if areas["board"]["visibility"] == "not_applicable"
                          else "unknown", reason=detector_state if detector_state != "loaded" else
                          "board_visibility")

    return dict(schema=SCHEMA, frame=metadata, layout=layout, scene=scope, owners=owner, regions=areas,
                hud=values, shop=shop, bench=bench, board=board,
                models=dict(ocr=ocr_state, detector=detector_state),
                elapsed_ms=round((perf_counter() - started) * 1000, 2))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("--source")
    parser.add_argument("--part", type=int)
    parser.add_argument("--pts-ms", type=int)
    parser.add_argument("--reviewed-context", type=Path,
                        help="optional same-frame viewer and owner metadata JSON")
    parser.add_argument("--ocr-model", type=Path)
    parser.add_argument("--yolo-model", type=Path)
    args = parser.parse_args()
    from scripts.single_frame_models import YoloUnits
    from scripts.vision_numeric_ocr import MobileOCR

    view = json.loads(args.reviewed_context.read_text(encoding="utf-8")) if args.reviewed_context else None
    if view and any(view.get(key) != getattr(args, key) or getattr(args, key) is None
                    for key in ("source", "part", "pts_ms")):
        parser.error("reviewed context must match source, part and pts_ms")
    with redirect_stdout(sys.stderr):
        ocr = MobileOCR(args.ocr_model) if args.ocr_model else None
        detector = YoloUnits(args.yolo_model) if args.yolo_model else None
        with Image.open(args.image) as image:
            output = observe(image, anchors.load_bank(), source=args.source, part=args.part,
                             pts_ms=args.pts_ms, view_context=view, ocr=ocr, detector=detector)
    print(json.dumps(output, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
