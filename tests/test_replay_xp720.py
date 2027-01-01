import os
from pathlib import Path
import unittest
from unittest.mock import patch

from PIL import Image

from scripts import replay_xp720 as xp


class XpEvidenceTests(unittest.TestCase):
    def test_conflicting_glyph_reads_remain_unknown(self):
        with patch.object(xp.hud, "decode", side_effect=["34/36", "34/36", "24/36"]):
            self.assertIsNone(xp.read_consensus([[], [], []], {"digit": []}))

    def test_closed_hud_does_not_emit_fields(self):
        self.assertEqual(xp.read({}, {}, hud_visible=False),
                         {"level": None, "gold": None, "xp": None})

    def test_mixed_threshold_and_changed_view_are_rejected(self):
        visual = {"round": [0.1], "view": [[0.2], [0.3]]}
        before = dict(source="video", part=9, view_id="own", pts_ms=100,
                      visual=visual, level=6, xp=[34, 36], gold=49, xp_price=4)
        after = dict(before, pts_ms=500, level=7, xp=[2, 60], gold=45)
        self.assertEqual(xp.debit(before, after), ("confirmed", []))
        for changes, reason in [
            ({"view_id": "opponent"}, "pair_context"),
            ({"pts_ms": 851}, "pair_context"),
            ({"visual": dict(visual, view=[[0.9], [0.3]])}, "pair_context"),
            ({"visual": dict(visual, round=[0.9])}, "pair_context"),
            ({"xp": [2, 36]}, "gold_level_xp"),
        ]:
            with self.subTest(changes=changes):
                self.assertEqual(xp.debit(before, dict(after, **changes)),
                                 ("unverified", [reason]))


@unittest.skipUnless(os.getenv("BELVETH_XP_DEV_FRAMES"), "requires local P9 development frames")
class XpDevelopmentFramesTests(unittest.TestCase):
    def test_p9_sequences(self):
        directory = Path(os.environ["BELVETH_XP_DEV_FRAMES"])
        bank = xp.hud.load_bank()
        snapshots = {}
        expected = {
            232250: (6, 61, [22, 36]), 232600: (6, 57, [26, 36]),
            233250: (6, 49, [34, 36]), 233400: (7, 45, None),
            233500: (None, None, None), 233600: (None, None, None),
            233750: (7, 45, None), 233900: (7, 45, [2, 60]),
            234000: (7, 43, [2, 60]), 898750: (8, 51, [66, 68]),
            899250: (9, 62, [0, 68]),
        }
        for pts, truth in expected.items():
            with self.subTest(pts=pts):
                with Image.open(directory / f"{pts}.png") as image:
                    snapshot = xp.observe(image, bank, source="BV1xK2kzwE2a",
                                          part=9, view_id="own", pts_ms=pts)
                snapshots[pts] = snapshot
                self.assertEqual(tuple(snapshot[k] for k in ("level", "gold", "xp")), truth)
        for start, end, status in [
            (232250, 232600, ("confirmed", [])),
            (233250, 233900, ("confirmed", [])),
            (233250, 233400, ("unverified", ["gold_level_xp"])),
            (233250, 234000, ("mismatch", ["gold_delta"])),
            (898750, 899250, ("unverified", ["pair_context"])),
        ]:
            with self.subTest(start=start, end=end):
                self.assertEqual(xp.debit(snapshots[start], snapshots[end]), status)
