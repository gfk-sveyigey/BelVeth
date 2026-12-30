import unittest
from dataclasses import replace
from scripts.micro_arena import Action, Offer, State, baseline, step


class Arena(unittest.TestCase):
    s = State(4, (Offer("other", 1), Offer("target", 3)), (None,), (None,None), 1)

    def test_two_step_goal(self):
        s, r = step(self.s, baseline(self.s, "target"))
        self.assertEqual((r,s.gold,s.bench), ("bought",1,("target",)))
        s, r = step(s, baseline(s, "target"))
        self.assertEqual((r,s.board,s.bench), ("deployed",("target",None),(None,)))
        self.assertEqual(baseline(s,"target").kind,"wait")

    def test_replayed_purchase_does_not_charge(self):
        a = baseline(self.s,"target")
        s, _ = step(self.s,a)
        self.assertEqual(step(s,a),(s,"stale"))

    def test_blocked_buy(self):
        for s in [replace(self.s,gold=2), replace(self.s,bench=("other",)),
                  replace(self.s,planning=False)]:
            self.assertEqual(step(s,Action("buy",0,1))[0],s)
            self.assertEqual(baseline(s,"target").kind,"wait")

    def test_board_cap_independent_of_empty_hex(self):
        s = replace(self.s,board=("other",None),bench=("target",))
        self.assertEqual(step(s,Action("deploy",0,0,1)),(s,"illegal"))
        self.assertEqual(baseline(s,"target").kind,"wait")
