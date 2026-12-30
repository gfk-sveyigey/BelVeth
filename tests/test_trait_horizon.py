import unittest
from scripts.trait_horizon import setup,optimum,rollout
class Horizon(unittest.TestCase):
    def test_price_reverses_switch(self):
        for seed,expected in [(1,19),(11,0)]:
            _,s,t,w=setup(seed);self.assertEqual(optimum(s,t,w,2),expected);self.assertEqual(optimum(s,t,w,1),0)
    def test_myopic_refuses_initial_cost(self):
        self.assertEqual(rollout({},1,greedy=True),(0,['wait']))
