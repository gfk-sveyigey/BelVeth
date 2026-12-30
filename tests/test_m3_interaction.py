import unittest
from scripts import m3_interaction as m

class Interaction(unittest.TestCase):
    def test_rule_solves_each_group(self):
        for seed in range(80):
            _,ok,w,i=m.run({},seed,rule=True)
            self.assertEqual((ok,w,i),(True,0,0))
    def test_eval_does_not_update(self):
        q={}
        for seed in range(80):m.run(q,seed)
        self.assertEqual(q,{})
    def test_illegal_choices_not_filtered(self):
        _,g,s=m.scenario(7)
        self.assertFalse(s.planning)
        self.assertEqual({a.kind for a,_ in m.options(s,g)},{"wait","buy","deploy"})
