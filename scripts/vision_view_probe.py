"""Identify viewport mode from current-frame controls and player-badge evidence."""

import base64
from functools import lru_cache
import io
import json
from pathlib import Path

from PIL import Image, ImageChops, ImageStat


# Native crops. The badge's left tip excludes the HP digits and portrait.
VIEW_CROPS = {
    'local_badge': ('shenchao-p1-bv720-1-440.png', (1182, 284, 1200, 305)),
    'browser_chrome': ('shenchao-p4-belveth-source-4-1866.jpg', (275, 17, 615, 35)),
    'embedded_hud': ('shenchao-p4-belveth-source-4-1866.jpg', (298, 402, 462, 420)),
    'zero_hp': ('bv720-6-505.png', (1198, 500, 1209, 517)),
    'return_frame': ('shenchao-p1-bv720-1-1600.png', (554, 626, 572, 678)),
}


def distance(left, right):
    return sum(ImageStat.Stat(ImageChops.difference(left, right)).mean) / 3


def local_badge(image, template):
    candidates = []
    for y in range(93, 539):
        box = (1182, y, 1200, y + 21)
        candidates.append((distance(image.crop(box), template), y))
    error, y = min(candidates)
    alternative = min(item[0] for item in candidates if abs(item[1] - y) > 25)
    box = (1182, y, 1270, y + 21)
    portrait = (1236, y + 1, 1258, y + 20)
    rgb = image.crop(portrait).split()
    pairs = ((rgb[0], rgb[1]), (rgb[1], rgb[2]), (rgb[2], rgb[0]))
    chroma = sum(ImageStat.Stat(ImageChops.difference(a, b)).mean[0] for a, b in pairs) / 3
    return {'xyxy': box, 'portrait_xyxy': portrait, 'distance': round(error, 2),
            'runner_up_distance': round(alternative, 2), 'chroma': round(chroma, 2),
            'matched': error <= 43 and alternative - error >= 7}


def red_formation(image):
    """Locate thin red health strips, each with an independent pixel row."""
    result = []
    for y in range(52, 290):
        row = image.crop((365, y, 900, y + 1))
        start = None
        for x, (red, green, blue) in enumerate(row.getdata()):
            if red > 100 and red > 2 * green and red > 2 * blue:
                if start is None:
                    start = x
            elif start is not None:
                if 16 <= x - start <= 57:
                    box = (365 + start, y, 365 + x, y + 1)
                    if all(abs(box[0] - old[0]) > 16 or abs(y - old[1]) > 5 for old in result):
                        result.append(box)
                start = None
    return result


def observe_view(image, scene, templates):
    pixels = image.convert('RGB')
    mode = 'unknown'
    owners = scene['owners'].copy()
    evidence = {}
    if image.size == (852, 480):
        for name, threshold in (('browser_chrome', 18), ('embedded_hud', 25)):
            box = VIEW_CROPS[name][1]
            error = distance(pixels.crop(box), templates[name])
            evidence[name] = {'xyxy': box, 'distance': round(error, 2),
                              'matched': error <= threshold}
        if all(item['matched'] for item in evidence.values()):
            mode = 'external_ob'
    if image.size != (1280, 720):
        return mode, owners, evidence

    badge = local_badge(pixels, templates['local_badge'])
    evidence['local_badge'] = badge
    box = VIEW_CROPS['return_frame'][1]
    error = distance(pixels.crop(box), templates['return_frame'])
    evidence['return_frame'] = {'xyxy': box, 'distance': round(error, 2), 'matched': error <= 22}
    anchors = scene['evidence']
    if not badge['matched'] or anchors['carousel_icon']['matched']:
        return mode, owners, evidence

    no_return = not anchors['return_control']['matched'] and not evidence['return_frame']['matched']
    if scene['visibility']['shop'] == 'visible' and no_return and badge['chroma'] >= 12:
        mode = 'own'
        owners.update(local_player='self', observed_player='self', economy='self', shop='self')
    elif (anchors['return_control']['matched'] and evidence['return_frame']['matched']
          and scene['visibility']['shop'] == 'hidden'):
        formation = red_formation(pixels)
        evidence['other_formation'] = {'boxes': formation, 'matched': len(formation) >= 2}
        if len(formation) >= 2:
            if badge['chroma'] >= 12:
                mode = 'scout'
            elif badge['chroma'] <= 6:
                y = badge['xyxy'][1]
                hp_box = (1198, y + 3, 1209, y + 20)
                error = distance(pixels.crop(hp_box), templates['zero_hp'])
                evidence['zero_hp'] = {'xyxy': hp_box, 'distance': round(error, 2),
                                       'matched': error <= 20}
                if evidence['zero_hp']['matched']:
                    mode = 'post_elimination'
            if mode != 'unknown':
                owners.update(local_player='self', observed_player='other', board='other')
    return mode, owners, evidence



@lru_cache(maxsize=1)
def load_templates():
    path = Path(__file__).resolve().parents[1] / "data/vision/s19-view-crops-v1.json"
    entries = json.loads(path.read_text(encoding="utf-8"))
    return {key: Image.open(io.BytesIO(base64.b64decode(entries[key]["png"]))).convert("RGB")
            for key in VIEW_CROPS}
