import unittest
from dataclasses import replace
from scripts.augment_task import Window, resolve
from scripts.augment_comparison import evaluate


class AugmentTests(unittest.TestCase):
    def test_exact_settlement(self):
        for allies in (1, 2):
            s = Window(('study','ward','grant'),7,4,allies,2,version=8)
            for slot, delta in enumerate(({'xp':7}, {'shield':2+6*(allies>=2)}, {'gold':11})):
                end, receipt = resolve(s,slot,8)
                self.assertEqual(receipt, 'selected')
                self.assertEqual(end,replace(s,offers=(),selected=s.offers[slot],version=9,**delta))
                self.assertEqual(resolve(end,slot,8),(end,'stale'))
                self.assertEqual(resolve(end,slot,9),(end,'closed'))

    def test_rejections(self):
        s = Window(('missing',))
        for slot, reason in ((-1,'invalid_slot'),(1,'invalid_slot'),(0,'unknown_effect')):
            self.assertEqual(resolve(s,slot,0),(s,reason))

    def test_comparison(self):
        r = evaluate()
        self.assertEqual(r['effects'],dict(cases=96,optimal=96,regret=0))
        self.assertGreater(r['goal_only']['regret'],0)
