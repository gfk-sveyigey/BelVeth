import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class IdentityManifestTest(unittest.TestCase):
    def test_source_split_and_crop_contract(self):
        m = json.loads((ROOT / 'data/identity/v1.json').read_text())
        roster = {u['id'] for u in json.loads((ROOT / 'data/roster/s19.json').read_text())['units']}
        groups = {}
        seen = set()
        for r in m['samples']:
            source = m['matches'][r.get('match_key',str(r['part']))]
            group = source['match_id']
            self.assertEqual(groups.setdefault(group, source['split']), source['split'])
            self.assertNotIn(r['sample_id'], seen)
            seen.add(r['sample_id'])
            self.assertTrue(r['hero_id'] is None or r['hero_id'] in roster)
            self.assertTrue(r['evidence'])
            w, h = r['frame_size']; x, y, xx, yy = r['crop_xyxy']
            self.assertTrue(0 <= x < xx < w * .8 and 0 <= y < yy < h * .8)
        self.assertEqual(set(groups.values()), {'train', 'holdout'})
        self.assertEqual({r['view'] for r in m['samples'] if r['hero_id'] and r['area'] == 'board'}, {'own', 'opponent_scout', 'opponent_combat'})
