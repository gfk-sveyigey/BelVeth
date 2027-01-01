"""Export only reviewed unit rectangles from a private original or time-aligned clip."""
import argparse
import io
import json
from pathlib import Path
import subprocess

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]


def export(source, part, origin_ms, start_ms, end_ms, width, bvid=None):
    manifest = json.loads((ROOT / 'data/identity/v1.json').read_text(encoding="utf-8"))
    rows = [r for r in manifest['samples'] if r['part'] == part and
            manifest['matches'][r.get('match_key', str(part))].get('bvid', manifest['bvid']) == (bvid or manifest['bvid']) and
            r['frame_size'][0] == width and start_ms <= r['pts_ms'] <= end_ms]
    if not rows:
        raise ValueError('No matching manifest samples')
    for r in rows:
        offset = r['pts_ms'] - origin_ms
        if offset < 0:
            raise ValueError('Clip starts after sample')
        raw = subprocess.check_output(['ffmpeg', '-v', 'error', '-ss', f'{offset / 1000:.3f}',
            '-i', str(source), '-frames:v', '1', '-f', 'image2pipe', '-vcodec', 'png', '-'])
        im = Image.open(io.BytesIO(raw))
        if list(im.size) != r['frame_size']:
            raise ValueError('Wrong native resolution')
        split = manifest['matches'][r.get('match_key',str(part))]['split']
        dest = ROOT / 'data/private/identity-v1' / split
        dest.mkdir(parents=True, exist_ok=True)
        im.crop(r['crop_xyxy']).save(dest / (r['sample_id'] + '.png'))
    return len(rows)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('source', type=Path)
    p.add_argument('--bvid', help='Source BV; defaults to the original manifest BV')
    for name in ('part', 'origin_ms', 'start_ms', 'end_ms', 'width'):
        p.add_argument(name, type=int)
    print(export(**vars(p.parse_args())))
