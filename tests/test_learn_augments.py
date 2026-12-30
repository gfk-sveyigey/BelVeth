import unittest
from unittest.mock import patch
from scripts import learn_augments as a


class AugmentLearningTests(unittest.TestCase):
    def test_only_chosen_rewards_and_training_orders(self):
        with patch.object(a, 'feedback', wraps=a.feedback) as observed:
            q = a.train()
        self.assertEqual(observed.call_count, 4800)
        self.assertEqual({c.args[0].offers for c in observed.call_args_list}, set(a.ORDERS[:2]))
        self.assertEqual(len(q), 48)

    def test_held_out_orders(self):
        rows = a.evaluate(a.train())
        self.assertEqual(rows['candidate'], dict(cases=64, optimal=64, regret=0))
        self.assertEqual(rows['candidate'], rows['oracle'])
        self.assertGreater(rows['goal_only']['regret'], 0)
        self.assertEqual(a.evaluate({})['candidate'], rows['first'])
