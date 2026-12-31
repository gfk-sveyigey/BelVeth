"""Replay the frozen variant audit from private native frames named PART-PTS_MS.png."""
import argparse
import json
from pathlib import Path

from PIL import Image

from scripts.match_variants import FrameSource, MatchVariants, collab_heading


def replay(manifest, frames):
    variants = MatchVariants()
    for row in manifest['windows']:
        previous_match = variants.match_id
        match_id = row['match_id']
        variants.start_match(match_id, manifest['patch'])
        reset = previous_match != match_id and previous_match is not None
        source = FrameSource(manifest['bvid'], row['cid'], row['part'], row['pts_ms'])
        with Image.open(frames / f'{source.part}-{source.pts_ms}.png') as frame:
            score = collab_heading(frame)
            without_identity = variants.observe_collab(match_id, source, frame)
            evidence = variants.observe_collab(match_id, source, frame, reviewed_unit_id=row['unit_id'])
        yield {
            'part': source.part,
            'pts_ms': source.pts_ms,
            'match_reset': reset,
            'previous_match_hidden': variants.membership(previous_match, 'DA_Karthus19') is None if reset else None,
            'heading_score': round(score, 6),
            'heading_visible': score >= 0.72,
            'without_identity': without_identity is not None,
            'accepted_unit': evidence.unit_id if evidence else None,
        }


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('manifest', type=Path)
    parser.add_argument('frames', type=Path)
    args = parser.parse_args()
    print(json.dumps(list(replay(json.loads(args.manifest.read_text()), args.frames)), indent=2))
