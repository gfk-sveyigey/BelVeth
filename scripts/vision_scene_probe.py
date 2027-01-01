"""Conservative single-frame anchors for the 1280×720 screenshot layout."""

import base64
from functools import lru_cache
import io
import json
from pathlib import Path

from PIL import Image, ImageChops, ImageStat


# Fixed native-pixel crops for the experimental layout, versioned with its audit.
CROPS = {
    'economy_left': (176, 579, 191, 617),
    'economy_right': (947, 583, 995, 616),
    'shop_controls': (179, 619, 314, 719),
    'carousel_icon': (632, 3, 649, 20),
    'return_control': (625, 640, 655, 670),
    'equipment_panel': (371, 617, 905, 640),
    'sell_panel': (218, 642, 360, 701),
}
ANCHORS = {
    'economy_left': ('shenchao-p1-bv720-1-440.png', 28),
    'economy_right': ('shenchao-p1-bv720-1-440.png', 28),
    'shop_controls': ('shenchao-p1-bv720-1-440.png', 37),
    'carousel_icon': ('shenchao-p1-bv720-1-1600.png', 17),
    'return_control': ('shenchao-p1-bv720-1-1600.png', 19),
    'equipment_panel': ('bv720-6-440.png', 25),
    'sell_panel': ('shenchao-p1-bv720-1-1380.png', 14),
}
VISIBILITY = ('top', 'economy', 'shop', 'board', 'bench', 'sidebar')
OWNERS = ('local_player', 'observed_player', 'economy', 'shop', 'board', 'bench', 'sidebar')


def observe(image, templates):
    result = {
        'phase': 'unknown',
        'view': 'unknown',
        'visibility': dict.fromkeys(VISIBILITY, 'unknown'),
        'owners': dict.fromkeys(OWNERS, 'unknown'),
        'evidence': {},
    }
    if image.size != (1280, 720):
        return result
    pixels = image.convert('RGB')
    evidence = {}
    for key, (_, limit) in ANCHORS.items():
        box = CROPS[key]
        diff = ImageChops.difference(pixels.crop(box), templates[key])
        distance = sum(ImageStat.Stat(diff).mean) / 3
        evidence[key] = {'xyxy': box, 'distance': round(distance, 2), 'matched': distance <= limit}
    result['evidence'] = evidence
    hits = {key for key, item in evidence.items() if item['matched']}
    economy = {'economy_left', 'economy_right'} <= hits
    regions = result['visibility']
    if economy:
        regions['economy'] = 'visible'
    if 'carousel_icon' in hits:
        regions['top'] = 'visible'
        if 'return_control' in hits and not economy:
            result['phase'] = 'carousel'
            result['owners']['board'] = 'public'
            regions.update(economy='hidden', shop='not_applicable',
                           board='not_applicable', bench='not_applicable')
        else:
            # The upcoming carousel icon can be active with the old arena still shown.
            regions['shop'] = 'unknown'
    elif economy and 'sell_panel' in hits:
        regions['shop'] = 'hidden'
    elif economy and 'shop_controls' in hits and 'return_control' not in hits:
        regions['shop'] = 'visible'
    elif 'equipment_panel' in hits and not economy:
        regions.update(economy='hidden', shop='hidden')
    elif 'return_control' in hits and not economy:
        regions.update(economy='hidden', shop='hidden')
    return result



@lru_cache(maxsize=1)
def load_templates():
    path = Path(__file__).resolve().parents[1] / "data/vision/s19-scene-crops-v1.json"
    entries = json.loads(path.read_text(encoding="utf-8"))
    return {key: Image.open(io.BytesIO(base64.b64decode(entries[key]["png"]))).convert("RGB")
            for key in ANCHORS}
