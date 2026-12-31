"""Index possible open identity panels throughout cached Bilibili preview sheets.

Inputs: DAY-PP.json (videoshot response) and DAY-PP-N.jpg (zero-based).
Timestamps are seek hints, not labels. Reopen the original video before labeling.
"""
import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image


def scan(metadata, cache):
    m = json.loads(metadata.read_text())['data']
    w, h = m['img_x_size'], m['img_y_size']
    nx, ny = m['img_x_len'], m['img_y_len']
    timestamps = m['index']
    hits = []
    for i, seconds in enumerate(timestamps):
        slot = i % (nx * ny)
        if slot == 0:
            path = cache / f'{metadata.stem}-{i // (nx * ny)}.jpg'
            with Image.open(path) as im:
                sheet = im.convert('RGB')
        x, y = slot % nx * w, slot // nx * h
        if x+w > sheet.width or y+h > sheet.height:
            raise ValueError(f'Truncated sheet: {path}, tile {slot}')
        box = (x+round(.877*w), y+round(.24*h), x+round(.995*w), y+round(.60*h))
        a = np.asarray(sheet.crop(box))
        green = (a[:,:,1] > 130) & (a[:,:,0] < 95) & (a[:,:,2] < 135)
        if np.any(green.mean(axis=1) > .70):
            hits.append(dict(tile=i, seek_s=seconds))
    return dict(part=metadata.stem, inspected_tiles=len(timestamps),
                last_seek_s=timestamps[-1], panel_candidates=hits)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('cache', type=Path)
    args = parser.parse_args()
    print(json.dumps([scan(p, args.cache) for p in sorted(args.cache.glob('*.json'))], indent=2))
