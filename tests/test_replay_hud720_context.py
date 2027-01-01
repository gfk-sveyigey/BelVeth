import unittest
from unittest.mock import patch

from scripts import replay_hud720_context as context
from scripts.replay_advice import load


class NativeContextTests(unittest.TestCase):
    def observation(self, phase=None, round_mark=0, hostile=0, modal=False):
        return dict(round_mark=[round_mark], hostile_bars=hostile, bench_bars=[True] + [False] * 8,
                    stub=dict(phase=phase, choice="augment" if modal else "closed",
                              shop_visible=not modal, bench_free=None, bench_occupied_min=None))

    @patch.object(context, "frame_prediction", side_effect=lambda frame, *_: frame["stub"].copy())
    def test_context_uses_only_distinct_recent_agreeing_frames_in_same_round(self, _):
        planning = self.observation("planning")
        current = self.observation()
        model = (None, None, None, None)
        result = context.stable_prediction([(0, planning), (500, planning), (1000, current)], *model)
        self.assertEqual(result["phase"], "planning")
        self.assertTrue(result["phase_from_history"])
        self.assertEqual(result["bench_occupied_min"], 1)
        self.assertIsNone(result["bench_free"])
        for first, second, last in [
            ((0, planning), (0, planning), (1000, current)),
            ((0, planning), (500, self.observation("combat")), (1000, current)),
            ((0, planning), (500, planning), (1000, self.observation(round_mark=1))),
            ((0, planning), (500, planning), (1000, self.observation(hostile=12))),
            ((0, planning), (500, planning), (1000, self.observation("choice", modal=True))),
            ((0, planning), (500, planning), (1700, current)),
        ]:
            with self.subTest(first=first[0], second=second[0], last=last[0]):
                result = context.stable_prediction([first, second, last], *model)
                self.assertFalse(result["phase_from_history"])

    def test_p8_holdout_excludes_development_parts_and_contains_both_choice_types(self):
        dev = load("data/strategy/hud720-dev.json")
        held = load("data/strategy/hud720-p8-holdout.json")
        self.assertTrue({row["part"] for row in dev}.isdisjoint({row["part"] for row in held["events"]}))
        choices = {event["labels"].get("choice") for event in held["events"]}
        self.assertTrue({"augment", "component_anvil"}.issubset(choices))
