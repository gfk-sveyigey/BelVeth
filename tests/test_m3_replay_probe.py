import unittest
from scripts import m3_replay_probe as r

class Replay(unittest.TestCase):
    def test_unknown_cells_not_free(self):
        s=r.state(dict(gold=3,shop=["_"],bench="1?0",phase="planning",visible=True),"01")
        self.assertEqual(s.bench.count(None),1)
        self.assertEqual(s.board.count(None),1)
    def test_unknown_slot_not_confirmed_absence(self):
        s=r.state(dict(gold=3,shop=["?"],bench="0",phase="planning",visible=True),"0")
        self.assertEqual(r.probe({},s,s,"A"),"unscorable")
