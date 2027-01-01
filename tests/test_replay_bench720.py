from dataclasses import replace
import hashlib
import json
import os
from pathlib import Path
import unittest

from PIL import Image, ImageDraw

from scripts import replay_bench720 as bench


SCOPE = bench.FrameScope(("BV", 1, 1000), "own", "closed", True)
ROSTER = [{"id": "a", "name": "A"}, {"id": "b", "name": "B"},
          {"id": "c", "name": "duplicate"}, {"id": "d", "name": "duplicate"}]
TWO_OCCUPIED = ("occupied", "occupied") + ("empty",) * 7
AUDIT = Path(__file__).resolve().parents[1] / "data/bench720/s19-dev-audit.json"


class BenchTest(unittest.TestCase):
    def setUp(self):
        self.image = Image.new("RGB", bench.SIZE, (40, 80, 100))
        anchors, tiles, _ = bench.extract(self.image)
        self.bank = {"references": [{"anchors": anchors,
                                     "empty": {str(i): tiles[i - 1] for i in range(1, 10)}}]}

    def test_positive_empty_and_occupied_and_conflicting_evidence(self):
        draw = ImageDraw.Draw(self.image)
        x = bench.CENTERS[3]
        draw.rectangle((x - 21, 474, x + 21, 479), fill="black")
        draw.rectangle((x - 20, 476, x + 20, 478), fill=(18, 220, 18))
        facts = bench.observe(self.image, SCOPE, self.bank)["bench_slots"]
        self.assertEqual(facts[3], "unknown")  # the floor still matches an empty template
        draw.rectangle((x - 14, 491, x + 14, 533), fill="white")
        facts = bench.observe(self.image, SCOPE, self.bank)["bench_slots"]
        self.assertEqual(facts, ("empty",) * 3 + ("occupied",) + ("empty",) * 5)

    def test_overlay_unknown_view_and_unsettled_frame(self):
        draw = ImageDraw.Draw(self.image)
        draw.rectangle((315, 486, 383, 549), fill="gray")
        self.assertEqual(bench.observe(self.image, SCOPE, self.bank)["bench_slots"][1], "unknown")
        for scope in (replace(SCOPE, view="opponent_scout"), replace(SCOPE, view=None),
                      replace(SCOPE, settled=False), replace(SCOPE, choice="augment")):
            self.assertEqual(bench.observe(self.image, scope, self.bank)["bench_slots"],
                             bench.UNKNOWN)
        self.assertEqual(bench.observe(self.image, replace(SCOPE, obscured_slots={9}),
                                       self.bank)["bench_slots"][8], "unknown")
        with self.assertRaises(ValueError):
            bench.extract(Image.new("RGB", (852, 480)))

    def test_full_bench_and_shifted_bar_get_one_slot_each(self):
        draw = ImageDraw.Draw(self.image)
        for x in bench.CENTERS:
            mid = x + 16
            draw.rectangle((mid - 21, 474, mid + 21, 479), fill="black")
            draw.rectangle((mid - 20, 476, mid + 20, 478), fill=(18, 220, 18))
        features = bench.extract(self.image)
        all_occupied = {"references": [{"anchors": features[0], "empty": {}}]}
        self.assertEqual(bench.classify(features, SCOPE, all_occupied), ("occupied",) * 9)

    def test_census_combines_board_and_bench_without_expanding_upgraded_units(self):
        census = bench.Census(SCOPE.frame, True, (bench.Unit("a", 1),),
                              {1: bench.Unit("a", 1), 2: bench.Unit("a", 2)})
        facts = bench.purchase_fields(TWO_OCCUPIED, SCOPE, census, ROSTER,
                                      ["A", "B", "duplicate"])
        self.assertEqual(facts["owned_one_star_copies"], {"A": 2, "B": 0})
        updated = replace(census, board=(bench.Unit("a", None),))
        self.assertEqual(bench.purchase_fields(TWO_OCCUPIED, SCOPE, updated, ROSTER,
                                               ["A", "B"])["owned_one_star_copies"], {"B": 0})

    def test_census_refuses_stale_incomplete_and_unknown(self):
        census = bench.Census(SCOPE.frame, True, (), {1: bench.Unit("a", 1), 2: bench.Unit("b", 1)})
        for value in (None, replace(census, frame=("BV", 1, 999)),
                      replace(census, board_complete=False),
                      replace(census, bench={1: bench.Unit("a", 1)}),
                      replace(census, board=(bench.Unit(None, None),))):
            facts = bench.purchase_fields(TWO_OCCUPIED, SCOPE, value, ROSTER, ["A"])
            self.assertEqual(facts["owned_one_star_copies"], {})
        covered = replace(SCOPE, obscured_slots={9})
        self.assertEqual(bench.purchase_fields(TWO_OCCUPIED, covered, census, ROSTER, ["A"]),
                         {"bench_slots": TWO_OCCUPIED[:-1] + ("unknown",),
                          "owned_one_star_copies": {}})

    @unittest.skipUnless(os.environ.get("BELVETH_BENCH720_DEV"),
                         "authorized replay frames are local")
    def test_native_development_frames(self):
        folder = Path(os.environ["BELVETH_BENCH720_DEV"])
        bank = bench.load_bank()
        counts = {"e": 0, "o": 0}
        for row in json.loads(AUDIT.read_text()):
            frame = folder / row["file"]
            scope = bench.FrameScope((bank["source"], row["part"], row["pts_ms"]),
                                    row["view"], row["choice"], row["settled"],
                                    frozenset(row["obscured_slots"]))
            with self.subTest(frame=frame.name):
                self.assertEqual(hashlib.sha256(frame.read_bytes()).hexdigest(), row["sha256"])
                with Image.open(frame) as image:
                    fields = bench.observe(image, scope, bank)
                self.assertEqual(fields["owned_one_star_copies"], {})
                for actual, truth in zip(fields["bench_slots"], row["truth"]):
                    if actual != "unknown":
                        self.assertEqual(actual[0], truth)
                        counts[truth] += 1
        self.assertGreater(counts["e"], 0)
        self.assertGreater(counts["o"], 0)
