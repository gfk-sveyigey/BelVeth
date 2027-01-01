import copy
import unittest

from PIL import Image

from scripts.replay_advice import load
from scripts.replay_hud720 import advise, extract, glyphs, menu_options


class NativeHudTests(unittest.TestCase):
    def test_reject_resized_or_montage_input(self):
        with self.assertRaisesRegex(ValueError, "native"):
            extract(Image.new("RGB", (852, 480)))
        with self.assertRaisesRegex(ValueError, "native"):
            extract(Image.new("RGB", (1280, 1440)))

    def test_crop_keeps_original_digit_boundaries(self):
        frame = Image.new("RGB", (1280, 720))
        for x in (184, 185, 191, 192):
            for y in range(591, 600):
                frame.putpixel((x, y), (230, 230, 230))
        self.assertEqual(len(glyphs(frame, (184, 589, 195, 605))), 2)
        self.assertEqual(glyphs(frame, (100, 100, 140, 140)), [])

    def test_menu_requires_every_visible_prerequisite_and_never_issues_action(self):
        fields = dict(phase="planning", choice="closed", shop_visible=True, xp_enabled=True,
                      xp_price=4, gold=17, hp=95, level=4, xp=[4, 10])
        self.assertEqual(menu_options(fields)[0].kind, "xp")
        result = advise(fields, match="m", part=7, pts_ms=1)
        self.assertEqual(result["suggestion"], "wait")
        self.assertEqual(result["shadow_option"]["kind"], "xp")
        for key in fields:
            with self.subTest(key=key):
                missing = copy.deepcopy(fields)
                missing[key] = None
                self.assertFalse(menu_options(missing))
        self.assertFalse(menu_options(dict(fields, phase="combat")))
        self.assertFalse(menu_options(dict(fields, xp_price=3)))

    def test_holdout_is_disjoint_from_development_video_parts(self):
        dev = load("data/strategy/hud720-dev.json")
        held = load("data/strategy/hud720-p7-holdout.json")
        self.assertTrue({row["part"] for row in dev}.isdisjoint(
            row["part"] for row in held["events"]))
