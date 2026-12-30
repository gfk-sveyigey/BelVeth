import json,unittest
from pathlib import Path
from scripts.train_replay_damage import features,evaluate

class DamageTests(unittest.TestCase):
    def test_no_settlement_feature(self):
        rows=json.loads(Path('data/m5/replay-fights.json').read_text()); self.assertEqual(len(rows),16)
        for r in rows:
            self.assertLess(r['sample_indices'][0],r['sample_indices'][2]);self.assertGreaterEqual(r['hp_at_start'],r['hp_after'])
            self.assertEqual(features(r),features(dict(r,hp_after=0)))
        m,_=evaluate(rows);self.assertTrue(all(g not in v['trained_on'] for g,v in m.items()))
