import unittest

from PIL import Image

from scripts.single_frame_anchors import classify_slot, project
from scripts.single_frame_observation import derived_cost, observe, roster_identity
from scripts.vision_numeric_ocr import parse_numeric


class SingleFrameTests(unittest.TestCase):
    def test_unknown_layout_preserves_slots_and_explicit_owner_provenance(self):
        view = dict(view="scouting", local_player="self", observed_player="opponent",
                    owners={"board": "opponent"})
        result = observe(Image.new("RGB", (640, 480)), None, view_context=view)
        self.assertEqual(result["layout"]["reason"], "unsupported_image_dimensions")
        self.assertEqual(len(result["shop"]), 5)
        self.assertEqual(len(result["bench"]), 9)
        self.assertEqual(result["owners"]["board"]["value"], "opponent")
        self.assertIsNone(result["owners"]["shop"]["value"])
        self.assertEqual(project((0, 0, 1280, 720), (852, 480)), [0, 0, 852, 480])

    def test_empty_conflict_and_gold_ambiguity(self):
        edge, band = [20, 20, 20], [25, 37, 48]
        bank = dict(colors=[dict(cost=1, frame_edge=edge, name_band=band),
                            dict(cost=2, frame_edge=[100, 40, 20], name_band=[18, 65, 44]),
                            dict(cost=5, frame_edge=[155, 99, 12], name_band=[130, 85, 11])],
                    empty=[[10, 12, 16]])
        card = dict(frame_edge=edge, name_band=band, empty=[50, 40, 90])
        self.assertEqual(classify_slot(card, bank)[:2], ("occupied", None))
        self.assertEqual(classify_slot(dict(card, frame_edge=[100, 40, 20]), bank)[:2],
                         ("occupied", None))
        self.assertEqual(classify_slot(dict(card, name_band=[8, 8, 8], empty=[10, 12, 16]), bank)[:2],
                         ("empty", None))
        gold = dict(card, frame_edge=[155, 99, 12], name_band=[130, 85, 11])
        self.assertEqual(classify_slot(gold, bank)[:2], ("occupied", None))

    def test_gold_frame_cost_comes_only_from_verified_roster(self):
        verified = dict(rule_scope={
            "rules_id": "s19:19.2:standard:ordinary-purchase-v1", "patch": "19.2",
            "mode": "standard", "ordinary_slots": {"1": True}, "evidence": "fixture"})
        seven, five = roster_identity("娑娜"), roster_identity("泽丽")
        self.assertEqual(derived_cost(seven, verified, 1)["value"], 7)
        self.assertEqual(derived_cost(five, verified, 1)["value"], 5)
        self.assertEqual(derived_cost(seven, verified, 2)["status"], "unknown")
        self.assertEqual(derived_cost(seven, None, 1)["status"], "unknown")
        self.assertIsNone(roster_identity("阿卡丽"))

    def test_numeric_parser_preserves_zero_and_explicit_xp_threshold(self):
        self.assertEqual(parse_numeric("gold", "0"), 0)
        self.assertEqual(parse_numeric("xp", "2 / 60"), {"current": 2, "threshold": 60})
        self.assertIsNone(parse_numeric("xp", "61/60"))
