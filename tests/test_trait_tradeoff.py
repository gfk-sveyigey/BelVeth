import unittest
from scripts.trait_tradeoff import scenario,choices,outcome
class Tradeoff(unittest.TestCase):
    def test_optimal_behavior(self):
        for seed in range(25):
            g,s,t,w=scenario(seed);options=list(choices(s,t,w));results=[outcome(s,a,t,w) for a,_ in options];mx=max(v for v,_ in results)
            for (a,_),(v,f) in zip(options,results):
                if v!=mx:continue
                self.assertEqual(a.kind,'wait' if g in ('protect','equal') else 'swap');self.assertEqual(f[0],int(g!='switch'))
