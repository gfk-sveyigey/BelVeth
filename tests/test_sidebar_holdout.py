import unittest
from scripts.sidebar_holdout import score


class HoldoutTests(unittest.TestCase):
    def test_duplicate_wrong_owner_and_miss(self):
        a=dict(player='x',kind='star',first=2,last=3)
        self.assertEqual(score([('x','star',0,3),('x','star',8,9)], [a,a,dict(a,player='y')]),
                         dict(matched=1,missed=1,duplicate=1,false=1))
