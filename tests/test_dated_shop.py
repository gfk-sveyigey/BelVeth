import unittest
from scripts.shop_video_extension import load
class Dates(unittest.TestCase):
    def test_day_and_game(self):
        rows=load('data/roster/dec29-30-shop.json')
        for day,cid in [('29',44881741974),('30',44911627764)]:
            group=[r for r in rows if r['day']=='2026-12-'+day]
            self.assertEqual({r['cid'] for r in group},{cid})
            self.assertLess(max(r['pts_ms'] for r in group if r['part']==day+'a'),min(r['pts_ms'] for r in group if r['part']==day+'b'))
            for r in group:self.assertEqual(len(r['labels']['shop']),5)
