import unittest
from scripts.equipment_timing import settle, evaluate, train


class TimingTests(unittest.TestCase):
    def test_drop_only_matters_if_held(self):
        self.assertEqual([settle('craft', 3, d) for d in 'CD'], [5, 5])
        self.assertEqual([settle('hold', 3, d) for d in 'CD'], [8, 2])

    def test_exact_expected_value(self):
        metrics = evaluate(train())
        self.assertEqual([r['selected'] for r in metrics['contexts']], ['hold','craft','hold','hold'])
        self.assertEqual(metrics['mean_score'], dict(candidate=5.375, oracle=5.375, craft=4, hold=5))
