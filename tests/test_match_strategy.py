import unittest

from scripts.match_strategy import Evidence, Menu, Option, Origin, State, choose
from scripts.strategy_sim import evaluate


class MatchStrategyTests(unittest.TestCase):
    def state(self, **changes):
        fields = dict(phase="planning", gold=12, hp=30, shop=(("unit", 3),), bench=())
        evidence = {key: Evidence(value, 4, Origin.OBSERVED) for key, value in fields.items()}
        evidence.update(changes)
        return State("match", "rules", 4, evidence)

    def test_unknown_stale_and_inferred_values_cannot_authorize_buy(self):
        action = Option("buy", "0", 5, 3)
        menu = Menu("match", "rules", 4, (action,))
        for evidence, reason in [
            (Evidence(None, 4, Origin.OBSERVED), "unknown"),
            (Evidence(12, 3, Origin.OBSERVED), "stale"),
            (Evidence(12, 4, Origin.INFERRED), "inferred"),
        ]:
            with self.subTest(reason=reason):
                result = choose(self.state(gold=evidence), menu)
                self.assertIsNone(result.action)
                self.assertEqual(result.blocked[("buy", "0")]["gold"], reason)
        self.assertEqual(choose(self.state(), menu).action, action)
        mismatch = Menu("match", "other-rules", 4, (action,))
        self.assertIsNone(choose(self.state(), mismatch).action)

    def test_window_and_reserve(self):
        buy = Option("buy", "0", 5, 3)
        reward = Option("resource", "reward", 1)
        menu = Menu("match", "rules", 4, (buy, reward))
        healthy = self.state(hp=Evidence(80, 4, Origin.SIMULATION))
        self.assertIsNone(choose(healthy, menu).action)
        choice = self.state(phase=Evidence("choice", 4, Origin.OBSERVED),
                            resource_choices=Evidence(("reward",), 4, Origin.OBSERVED))
        self.assertEqual(choose(choice, menu).action, reward)

    def test_simulation_completes_and_exercises_operating_actions(self):
        result = evaluate([20270101])[0]
        self.assertGreater(result["rounds"], 0)
        self.assertEqual(set(result["actions"]), {"buy", "wait", "xp"})
