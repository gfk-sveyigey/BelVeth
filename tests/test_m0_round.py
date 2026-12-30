import json
import unittest
from pathlib import Path
from scripts.micro_arena import Action, Offer, State, step
from scripts.export_pilot import extract

ROOT = Path(__file__).resolve().parents[1]/"data/m0"
ROUND = json.loads((ROOT/"p1-round-1-4.json").read_text())
SOURCE = json.loads((ROOT/"source.json").read_text())


class ReviewedRound(unittest.TestCase):
    def test_purchase_and_unaffordable_followup(self):
        e = ROUND["events"][0]
        i = e["logical_target"]
        card = e["before"]["shop"][i]
        s = State(e["before"]["gold"], (Offer("other", 1), Offer(card["hero"], card["cost"])),
                  (None,), (None,), capacity=1)
        nxt, receipt = step(s, Action("buy", 0, i))
        self.assertEqual((receipt, nxt.gold, nxt.bench),
                         ("bought", e["after"]["gold"], ("卡蜜尔",)))
        # Counterfactual contract test, not an observed skip by the player.
        from dataclasses import replace
        free = replace(nxt, bench=(None,))
        self.assertEqual(step(free, Action("buy", free.version, 0)), (free, "illegal"))

    def test_evidence_within_reviewed_window(self):
        start, end = ROUND["coverage"]["window_ms"]
        self.assertEqual(SOURCE["match_id"], ROUND["match_id"])
        for event in ROUND["events"]:
            self.assertTrue(start <= event["before_ms"] < event["after_ms"] <= end)
        self.assertEqual(ROUND["events"][1]["after"]["deployed_count"], 3)

    def test_missing_patch_blocks_export_even_if_reviewed(self):
        with self.assertRaises(ValueError):
            extract(dict(SOURCE, patch=None, ruleset_verified=True), ROUND, "train")

    def test_reference_patch_does_not_release_quarantine(self):
        with self.assertRaisesRegex(ValueError, "ruleset"):
            extract(dict(SOURCE, ruleset_verified=False), ROUND, "train")

    def test_confirmed_source_exports_observed_purchase(self):
        rows = extract(SOURCE, ROUND, "train")
        self.assertEqual(rows, [("train", ROUND["match_id"], 2, 2, 1, 1)])
