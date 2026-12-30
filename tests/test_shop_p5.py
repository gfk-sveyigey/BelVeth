import unittest
from scripts.shop_video_extension import load
class P5(unittest.TestCase):
    def test_groups_and_labels(self):
        rows=load('data/roster/p5-shop.json')
        names={r['name'] for r in load('data/roster/s19.json')['units']}|{'_','?'}
        self.assertEqual({r['part'] for r in rows},{'p5a','p5b'})
        self.assertLess(max(r['pts_ms'] for r in rows if r['part']=='p5a'),min(r['pts_ms'] for r in rows if r['part']=='p5b'))
        for r in rows:
            self.assertTrue(set(r['labels']['shop'])<=names)
            self.assertEqual([len(x) for x in r['features']['shop']],[144]*5)
