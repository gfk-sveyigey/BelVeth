import json
from pathlib import Path
import unittest

from scripts.micro_arena import Action, Offer, State, baseline, step


class SharedContract(unittest.TestCase):
    fixture = json.loads((Path(__file__).parent / "fixtures/purchase-contract.json").read_text())

    def state(self, c):
        return State(c["gold"], (Offer("target", c["cost"]),None,None,None,None), (None,), (None,), 1,
                     version=c["version"])

    def test_fixed_frame_without_decision_or_executor(self):
        from scripts.m1_observe import observe
        rules=json.loads((Path(__file__).resolve().parents[1]/"data/m1/rules-v1.json").read_text())
        self.assertEqual(self.fixture["contract"],rules["id"])
        for c in self.fixture["cases"]:
            with self.subTest(c["name"]):
                self.assertEqual(observe(c["frame"],rules),self.state(c))

    def test_decision_without_executor(self):
        for c in self.fixture["cases"]:
            with self.subTest(c["name"]):
                a = baseline(self.state(c), self.fixture["goal"])
                self.assertEqual((a.kind, a.version), (c["expected_action"], c["version"]))

    def test_executor_without_policy(self):
        for c in self.fixture["cases"]:
            with self.subTest(c["name"]):
                a = Action(c.get("submitted_action", c["expected_action"]), c["action_version"], 0)
                after, receipt = step(self.state(c), a)
                self.assertEqual((receipt,after.gold,list(after.bench)),
                                 (c["receipt"],c["after_gold"],c["after_bench"]))

                if receipt == "unknown_gold":
                    self.assertEqual(after, self.state(c))
