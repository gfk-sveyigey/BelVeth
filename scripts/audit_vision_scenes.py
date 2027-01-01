"""Run the standalone scene probe and write per-picture scored observations."""

import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path

from PIL import Image

from scripts.vision_scene_probe import ANCHORS, CROPS, observe
from scripts.vision_view_probe import VIEW_CROPS, observe_view

ROOT = Path(__file__).resolve().parents[1]


def read_split(split, dataset='scenes'):
    path = ROOT / 'data/vision' / f'{dataset}-{split}-v1.json'
    return json.loads(path.read_text(encoding="utf-8"))['frames']


def score(expected, actual):
    if expected == 'unknown':
        return 'unscored' if actual == 'unknown' else 'asserted_without_truth'
    if expected == actual:
        return 'correct'
    return 'rejected' if actual == 'unknown' else 'wrong'


def audit(frame_dir, dataset='scenes'):
    development = read_split('development', dataset)
    holdout = read_split('holdout', dataset)
    for key in ('id', 'file', 'sha256', 'match'):
        if {row[key] for row in development} & {row[key] for row in holdout}:
            raise ValueError(f'cross-split {key}')
    templates = {}
    view_templates = {}
    outputs = {}
    for split, frames in [('development', development), ('holdout', holdout)]:
        results = []
        for row in frames:
            path = frame_dir / row['file']
            if sha256(path.read_bytes()).hexdigest() != row['sha256']:
                raise ValueError(f'{row["id"]}: unexpected frame digest')
            with Image.open(path) as image:
                if list(image.size) != row['size']:
                    raise ValueError(f'{row["id"]}: unexpected dimensions')
                for evidence in row['evidence']:
                    left, top, right, bottom = evidence['xyxy']
                    if not (0 <= left < right <= image.width and 0 <= top < bottom <= image.height):
                        raise ValueError(f'{row["id"]}: bad label evidence box')
        if split == 'development':
            development_files = {row['file'] for row in frames}
            for key, (file_name, _) in ANCHORS.items():
                if file_name not in development_files:
                    raise ValueError(f'anchor not in development: {file_name}')
                with Image.open(frame_dir / file_name) as image:
                    templates[key] = image.convert('RGB').crop(CROPS[key])
            if dataset == 'views':
                for key, (file_name, box) in VIEW_CROPS.items():
                    if file_name not in development_files:
                        raise ValueError(f'view anchor not in development: {file_name}')
                    with Image.open(frame_dir / file_name) as image:
                        view_templates[key] = image.convert('RGB').crop(box)
        totals = {}
        view_counts = {}
        for row in frames:
            with Image.open(frame_dir / row['file']) as image:
                prediction = observe(image, templates)
                if view_templates:
                    mode, owners, evidence = observe_view(image, prediction, view_templates)
                    prediction.update(view=mode, owners=owners, view_evidence=evidence)
            fields = {}
            for key in ('phase', 'view', 'visibility', 'owners'):
                expected, actual = row[key], prediction[key]
                values = {key: expected} if isinstance(expected, str) else expected
                for field, truth in values.items():
                    observed = actual if isinstance(expected, str) else actual[field]
                    name = field if isinstance(expected, str) else f'{key}.{field}'
                    status = score(truth, observed)
                    totals.setdefault(name, Counter())[status] += 1
                    fields[name] = {'truth': truth, 'actual': observed, 'score': status}
            control = prediction['evidence'].get('shop_controls', {})
            results.append({'id': row['id'], 'fields': fields, 'anchors': prediction['evidence'],
                            'shop_single_anchor_would_open': control.get('matched', False)})
            if view_templates:
                results[-1]['view_evidence'] = prediction['view_evidence']
                truth = row['view']
                view_counts.setdefault(truth, Counter())[fields['view']['score']] += 1
        outputs[split] = {'totals': totals, 'frames': results}
        if view_templates:
            outputs[split]['view_by_truth'] = view_counts
    return outputs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--frames', type=Path, default=ROOT / 'data/private/vision')
    parser.add_argument('--dataset', choices=('scenes', 'views'), default='scenes')
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    args.output.write_text(json.dumps(audit(args.frames, args.dataset), indent=2) + '\n')


if __name__ == '__main__':
    main()
