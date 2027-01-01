import unittest
from scripts.match_strategy import Evidence, IntRange, Menu, Option, Origin, State, choose
from scripts.replay_xp_progress import legal_options, progress_pixels, advise
from PIL import Image


class XpProgressTests(unittest.TestCase):
    def test_pixel_interval_is_conservative(self):
        image = Image.new("RGB", (1280, 720))
        for x in range(188, 240):
            for y in range(609, 612):
                image.putpixel((x, y), (0, 200, 240))
        result = progress_pixels(image)
        self.assertIsNotNone(result)
        bounds, scans = result
        self.assertEqual(scans, 3)
        self.assertLessEqual(bounds[0], bounds[1])
        self.assertGreater(bounds[0], 30)

    def test_interval_only_supports_xp_when_policy_is_stable(self):
        base = dict(phase="planning", choice="closed", shop_visible=True,
                    xp_enabled=True, xp_price=4, gold=17, hp=95, level=4)
        self.assertTrue(legal_options(dict(base, xp_progress=[34, 45])))
        self.assertFalse(legal_options(dict(base, xp_progress=[0, 100])))
        self.assertFalse(legal_options(dict(base, xp_progress=None)))

    def test_hp_range_crossing_panic_blocks_paid_action(self):
        state = State("m", "r", 1, {
            "phase": Evidence("planning", 1, Origin.OBSERVED),
            "gold": Evidence(13, 1, Origin.OBSERVED),
            "hp": Evidence(IntRange(30, 60), 1, Origin.OBSERVED),
            "xp": Evidence([0, 10], 1, Origin.OBSERVED),
            "level": Evidence(4, 1, Origin.OBSERVED),
        })
        option = Option("xp", "button", 1, 4)
        result = choose(state, Menu("m", "r", 1, (option,)), reserve=10, panic=45)
        self.assertIsNone(result.action)
        self.assertEqual(result.blocked[("xp", "button")]["hp"], "crosses_panic_threshold")


class HudReviewTests(unittest.TestCase):
    def test_dialog_recovery_requires_both_labels_in_both_frames(self):
        from scripts.replay_xp_progress import close_evidence

        text = [1, 0]
        other = [0, 1]
        full = {"button_shapes": [text, text]}
        partial = {"button_shapes": [text, other]}
        self.assertTrue(close_evidence(full, full, [[text, text]]))
        self.assertFalse(close_evidence(full, partial, [[text, text]]))
        self.assertFalse(close_evidence(partial, full, [[text, text]]))

    def test_buy_menu_requires_certified_rules_free_cells_and_no_merge(self):
        from scripts import replay_purchase

        rules, _ = replay_purchase.rule_data()
        facts = dict(phase="planning", choice="closed", shop_visible=True, gold=20,
                     purchase_rules=rules["id"], ordinary_own_shop=True,
                     shop_names=["纳尔"], shop_costs=[1],
                     owned_one_star_copies={"纳尔": 1},
                     bench_slots=["occupied"] + ["empty"] * 8)
        result = advise(facts, match="test", part=6, pts_ms=0)
        self.assertEqual(result["shadow_option"]["kind"], "buy")
        self.assertEqual(result["shadow_option"]["target"], "1")
        self.assertEqual(result["suggestion"], "wait")
        negatives = {
            "purchase_rules": "unknown-hotfix",
            "ordinary_own_shop": None,
            "phase": "combat",
            "choice": "open",
            "shop_visible": None,
            "shop_names": ["阿卡丽"],
            "shop_costs": [2],
            "gold": 0,
            "owned_one_star_copies": {"纳尔": 2},
            "bench_slots": ["occupied"] * 9,
        }
        for key, value in negatives.items():
            with self.subTest(key=key):
                self.assertFalse(replay_purchase.legal_options(dict(facts, **{key: value})))
        legendary = dict(facts, shop_names=["娑娜"], shop_costs=[7],
                         owned_one_star_copies={"娑娜": 0})
        self.assertEqual(replay_purchase.legal_options(legendary)[0].cost, 7)
        self.assertFalse(replay_purchase.legal_options(dict(legendary, shop_costs=[5])))
        for cells in (None, ["unknown"] + ["empty"] * 8):
            blocked = dict(facts, bench_slots=cells, bench_free=1, bench_occupied_min=1)
            self.assertFalse(replay_purchase.legal_options(blocked))

    def test_purchase_receipt_requires_all_three_deltas(self):
        from scripts import replay_purchase

        rules, _ = replay_purchase.rule_data()
        before = dict(match="test", part=6, round="2-1", level=4, xp=[2, 10], pts_ms=100,
                      phase="planning", choice="closed", shop_visible=True, gold=20,
                      purchase_rules=rules["id"], ordinary_own_shop=True,
                      shop_names=["纳尔", "_", "_", "_", "_"], shop_costs=[1],
                      owned_one_star_copies={"纳尔": 0}, bench_slots=["empty"] * 9)
        after = dict(before, pts_ms=300, gold=19, shop_names=["_"] * 5,
                     bench_slots=["occupied"] + ["empty"] * 8,
                     purchase_landing={"slot": 1, "name": "纳尔"})
        self.assertEqual(replay_purchase.receipt(before, after, 0), ("confirmed", []))
        self.assertEqual(replay_purchase.receipt(before, dict(after, gold=20), 0),
                         ("mismatch", ["gold_delta"]))
        self.assertEqual(replay_purchase.receipt(before, dict(after, purchase_landing=None), 0),
                         ("unverified", ["settled_gold_shop_bench_or_landing"]))

    def test_xp_receipt_carries_excess_and_rejects_round_income(self):
        from scripts.replay_xp_progress import receipt

        before = dict(match="test", part=6, round="2-1", level=4, xp=[8, 10], pts_ms=100,
                      xp_price=4, gold=20, shop_names=["_"] * 5, bench_slots=["empty"] * 9)
        after = dict(before, level=5, xp=[2, 20], gold=16, pts_ms=200)
        self.assertEqual(receipt(before, after), ("confirmed", []))
        self.assertEqual(receipt(before, dict(after, xp=[0, 20])), ("mismatch", ["xp_delta"]))
        self.assertEqual(receipt(before, dict(after, round="2-2")), ("unverified", ["pair_context"]))

    def test_read_only_replay_annotations_reconcile(self):
        from scripts.replay_advice import load
        from scripts import replay_purchase, replay_xp_progress

        for case in load("data/rules/s19-19.2-receipt-audit.json")["cases"]:
            with self.subTest(case=case["id"]):
                if case["kind"] == "buy":
                    status, _ = replay_purchase.receipt(case["before"], case["after"], case["slot"] - 1)
                else:
                    status, _ = replay_xp_progress.receipt(case["before"], case["after"])
                self.assertEqual(status, case["expected"])
