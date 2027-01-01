from copy import deepcopy
import unittest

from scripts.replay_advice import advise, audit, fit, load


class ReplayAdviceTests(unittest.TestCase):
    def test_review_does_not_authorize_an_action(self):
        result = advise(dict(phase="planning", gold=2, shop_names=["_", "艾克"],
                             shop_cost_hints=[None, 3], shop_costs=None),
                        match="test", part=6, pts_ms=0)
        self.assertEqual(result["suggestion"], "wait")
        self.assertEqual(result["reason"], "no_certified_options")
        self.assertIsNone(result["decision"]["action"])
        self.assertEqual(result["review"][0]["slot"], 2)
        self.assertIn("price", result["review"][0]["checks"])

    def test_labels_affect_scores_only_and_cut_keeps_distinct_revisions(self):
        labels = load("data/strategy/p5-p6-holdout.json")
        cache = load("data/strategy/p5-p6-features.json")
        model = fit()
        result = audit(labels, None, model, cache)
        changed = deepcopy(labels)
        changed["events"][2]["labels"]["gold"] = 99
        changed["events"][2]["labels"]["phase"] = "eliminated"
        comparison = audit(changed, None, model, cache)
        for original, altered in zip(result["events"], comparison["events"]):
            self.assertEqual(original["fields"], altered["fields"])
            self.assertEqual(original["decision"], altered["decision"])
        self.assertNotEqual(result["fields"]["gold"], comparison["fields"]["gold"])
        revisions = [event["decision"]["revision"] for event in result["events"]]
        self.assertEqual(revisions, sorted(set(revisions)))
        self.assertTrue(all(event["suggestion"] == "wait" for event in result["events"]))
