"""S19 source-pixel anchor and shop color probes."""
import json
from math import sqrt
from pathlib import Path
from statistics import median

from PIL import Image


REFERENCE_SIZE = (1280, 720)
HUD_BOX = (176, 582, 315, 611)
BUTTON_BOX = (183, 619, 193, 716)
ROUND_BOX = (484, 0, 787, 22)
SCENE_BOX = (323, 150, 957, 521)
CARD_X = (321, 456, 590, 725, 860)
HUD_FIELDS = {
    "gold": (634, 589, 659, 607), "level": (182, 588, 211, 606),
    "xp": (251, 587, 301, 605), "xp_price": (205, 642, 217, 658),
}


def project(box, size):
    return [round(value * size[i % 2] / REFERENCE_SIZE[i % 2]) for i, value in enumerate(box)]


def features(image, box, resolution):
    patch = image.crop(project(box, image.size))
    return list(patch.resize(resolution, Image.Resampling.BOX).tobytes())


def palette(image, box):
    crop = image.crop(project(box, image.size))
    return [round(median(channel.getdata())) for channel in crop.split()]


def distance(a, b):
    return sqrt(sum((x - y) ** 2 for x, y in zip(a, b, strict=True)) / len(a))


def near(sample, refs, maximum):
    return any(distance(sample, ref) <= maximum for ref in refs)


def card_boxes(index):
    x = CARD_X[index]
    return dict(frame_edge=(x, 638, x + 2, 687), name_band=(x + 80, 698, x + 98, 713),
                name_text=(x + 1, 695, x + 80, 716),
                empty=(x + 22, 672, x + 112, 718), card=(x - 1, 617, x + 129, 720))


def capture(image):
    cards = []
    for index in range(5):
        boxes = card_boxes(index)
        cards.append(dict(frame_edge=palette(image, boxes["frame_edge"]),
                          name_band=palette(image, boxes["name_band"]),
                          empty=features(image, boxes["empty"], (9, 4))))
    return dict(hud=features(image, HUD_BOX, (20, 6)),
                buttons=features(image, BUTTON_BOX, (3, 16)),
                round=features(image, ROUND_BOX, (18, 3)),
                scene=features(image, SCENE_BOX, (8, 6)), cards=cards)


def matching_fees(sample, refs, key, maximum):
    return {entry["cost"] for entry in refs if distance(sample, entry[key]) <= maximum}


def classify_slot(card, bank):
    band = matching_fees(card["name_band"], bank["colors"], "name_band", 15)
    edge = matching_fees(card["frame_edge"], bank["colors"], "frame_edge", 24)
    empty = near(card["empty"], bank["empty"], 9)
    # Name panel and card edge have distinct roles. Neutral edges may support
    # several prices; only agreement with a unique name-band candidate reads a fee.
    if empty and not band:
        state, price = "empty", None
    elif not empty and band:
        state = "occupied"
        price = None
    else:
        state, price = None, None
    return state, price, sorted(edge), sorted(band)


def load_bank():
    return json.loads((Path(__file__).resolve().parents[1] /
                       "data/vision/s19-color-anchors-v1.json").read_text(encoding="utf-8"))
