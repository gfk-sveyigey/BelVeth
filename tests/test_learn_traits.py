import unittest
from scripts.learn_traits import episode
class TraitLearning(unittest.TestCase):
    def test_rule_completes_templates(self):
        for seed in range(80):self.assertTrue(episode({},seed,rule=True)[1])
    def test_evaluation_frozen(self):
        q={};episode(q,12);self.assertEqual(q,{})
