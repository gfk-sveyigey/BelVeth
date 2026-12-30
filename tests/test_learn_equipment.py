import unittest
from scripts.learn_equipment import train, evaluate


class FeedbackLearningTests(unittest.TestCase):
    def test_held_out_orders(self):
        result = evaluate(train())
        self.assertEqual(result['candidate'], result['goal'])
        self.assertEqual(result['candidate']['optimal_assignments'], 56)
        self.assertEqual(result['candidate']['correct_waits'], 8)
        self.assertGreater(result['first_free']['regret'], 0)
        self.assertEqual(evaluate({})['candidate']['optimal_assignments'], 0)
