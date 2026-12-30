import unittest
from scripts.m5_arena import Seat,act,income,game
from scripts.train_m5 import OLD
from scripts.m5_calibrate import build

class M5Tests(unittest.TestCase):
    def test_ledger(self):
        s=Seat(gold=10);act(s,'xp',[(0,3)],[]);self.assertEqual((s.gold,s.xp,s.cards[0]),(3,4,3))
        act(s,'roll',[],[(0,2)]);self.assertEqual((s.gold,s.cards[0]),(1,3));self.assertEqual(income(51,-5),12)
    def test_lobby(self):
        a=game(25,[OLD]*8,15);self.assertEqual(sorted(a),list(range(8)));self.assertEqual(a,game(25,[OLD]*8,15))
    def test_calibration(self):
        self.assertEqual(sum(c['match'] for c in build()['held_out_purchase_checks']),4)
