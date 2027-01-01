"""Verify screenshot annotations against the local, private frame archive."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
from statistics import median

from PIL import Image


ROOT = Path(__file__).resolve().parents[1]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def contains(outer, inner):
    x1, y1, x2, y2 = outer
    a1, b1, a2, b2 = inner
    return x1 <= a1 <= a2 <= x2 and y1 <= b1 <= b2 <= y2


def verify_split(split, frame_dir):
    manifest = json.loads((ROOT / 'data' / 'vision' / f'{split}-v1.json').read_text(encoding="utf-8"))
    require(manifest['split'] == split, 'split mismatch')
    matches, frame_ids, hashes, detection_ids = set(), set(), set(), set()
    scored_units = 0
    for frame in manifest['frames']:
        frame_id = frame['id']
        require(frame_id not in frame_ids, f'{frame_id}: duplicate ID')
        frame_ids.add(frame_id)
        path = frame_dir / frame['file']
        digest = sha256(path.read_bytes()).hexdigest()
        require(digest == frame['sha256'], f'{frame_id}: image hash mismatch')
        require(digest not in hashes, f'{frame_id}: duplicate image')
        hashes.add(digest)
        with Image.open(path) as image:
            require(list(image.size) == frame['frame_size'], f'{frame_id}: image size mismatch')
            image.verify()
        with Image.open(path) as image:
            pixels = image.convert('RGB')
        source = manifest['sources'][frame['source']]
        require(source['split'] == split, f'{frame_id}: source split mismatch')
        matches.add(frame['match'])
        require((frame['pts_ms'] is None) != (frame['seek_ms'] is None),
                f'{frame_id}: expected either PTS or seek timestamp')
        image_box = [0, 0, *frame['frame_size']]

        def check_box(box):
            require(len(box) == 4 and all(isinstance(i, int) for i in box)
                    and contains(image_box, box) and box[0] < box[2] and box[1] < box[3],
                    f'{frame_id}: invalid box {box}')

        shop, board = frame['shop'], frame['board']
        for item in (*frame['scene']['evidence'], *frame['scene']['overlays'], *board['ignore']):
            check_box(item['xyxy'])
        for region in (shop['xyxy'], board['roi_xyxy']):
            if region is not None:
                check_box(region)

        require([slot['slot'] for slot in shop['slots']] == list(range(1, 6)),
                f'{frame_id}: expected ordered slots 1–5')
        for slot in shop['slots']:
            state = slot['state']
            require(state in {'present', 'empty', 'hidden', 'unknown', 'not_applicable'},
                    f'{frame_id}: invalid slot state {state}')
            name, cost, box = slot['shown_name'], slot['shown_cost'], slot['xyxy']
            if state in {'present', 'empty'}:
                require(shop['visibility'] == 'visible' and box is not None,
                        f'{frame_id}: slot lacks visible evidence')
                check_box(box)
                require(contains(shop['xyxy'], box), f'{frame_id}: slot outside shop')
            if state == 'present':
                require(isinstance(name, str) and name and type(cost) is int and cost >= 0,
                        f'{frame_id}: invalid card reading')
                price = slot['price_evidence']
                price_box = price['xyxy']
                check_box(price_box)
                require(contains(box, price_box) and price['method'] == 'manual_visible_price',
                        f'{frame_id}: invalid price truth evidence')
                for patch in slot['color_evidence'].values():
                    patch_box = patch['xyxy']
                    check_box(patch_box)
                    require(patch['status'] == 'visible' and contains(box, patch_box)
                            and patch_box[2] <= price_box[0],
                            f'{frame_id}: color patch overlaps price evidence or is unavailable')
                    rgb = [int(median(channel)) for channel in zip(*pixels.crop(patch_box).getdata())]
                    require(rgb == patch['rgb_median'], f'{frame_id}: color patch RGB mismatch')
            else:
                require(name is None and cost is None, f'{frame_id}: unexpected card reading')
                require(slot['price_evidence'] is None, f'{frame_id}: unexpected price evidence')
                expected_status = 'not_applicable' if state == 'empty' else state
                require(all(patch['status'] == expected_status and patch['xyxy'] is None
                            and patch['rgb_median'] is None and patch['family'] is None
                            for patch in slot['color_evidence'].values()),
                        f'{frame_id}: opacity or availability mismatch')

        for unit in board['units']:
            box = unit['xyxy']
            check_box(box)
            x, y = unit['foot_xy']
            require(box[0] <= x < box[2] and box[1] <= y < box[3],
                    f'{frame_id}: foot outside unit box')
            require(contains(board['roi_xyxy'], box), f'{frame_id}: unit outside board ROI')
        if board['complete']:
            require(board['visibility'] == 'visible' and not board['ignore'] and board['units'],
                    f'{frame_id}: incomplete evidence in full detection set')
            require(frame['match'] == source['match'], f'{frame_id}: unresolved detection match')
            detection_ids.add(frame_id)
            scored_units += len(board['units'])
    require(detection_ids == set(manifest['board_detection_frame_ids']),
            f'{split}: detection list differs from complete frames')
    print(f'{split}: {len(frame_ids)} verified images, {len(detection_ids)} full detection frames, '
          f'{scored_units} scored units')
    return matches, hashes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--frames', type=Path, default=ROOT / 'data/private/vision')
    args = parser.parse_args()
    development, holdout = (verify_split(split, args.frames) for split in ('development', 'holdout'))
    require(not development[0] & holdout[0], 'match split leakage')
    require(not development[1] & holdout[1], 'image split leakage')


if __name__ == '__main__':
    main()
