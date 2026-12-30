import unittest
from scripts.population_probe import estimate

class PopulationReadTest(unittest.TestCase):
    def test_only_planning_unique_in_range(self):
        m={'bank':{'1':[[0]*140],'2':[[1]*140]},'limit':.2}
        self.assertEqual(estimate(m,[0]*140,True),1)
        for v,own in [([0]*140,False),([0]*139,True),([.5]*140,True),([3]*140,True)]:self.assertIsNone(estimate(m,v,own))
