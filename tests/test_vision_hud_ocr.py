import unittest

from PIL import Image

from scripts.vision_hud_ocr import BOTTOM, FIELDS, ROUND, descriptor, observe_hud


class StubRecognition:
    def inspect(self, requests):
        return [{"value": 0 if key == "gold" else None} for _, key in requests]


class HudTests(unittest.TestCase):
    def setUp(self):
        self.image = Image.new("RGB", (1280, 720))
        self.bank = dict(round=[descriptor(self.image, ROUND, (18, 3))],
                         hud=[descriptor(self.image, BOTTOM, (20, 6))], scenes=[])

    def test_zero_and_rejection_with_native_boxes(self):
        visibility, result = observe_hud(self.image, self.bank, StubRecognition())
        self.assertEqual(visibility, "visible")
        self.assertEqual(result["gold"]["status"], "known")
        self.assertEqual(result["gold"]["value"], 0)
        self.assertEqual(result["gold"]["evidence_box"], FIELDS["gold"])
        self.assertEqual(result["xp"]["reason"], "ocr_rejected")
        self.assertEqual(result["hp"]["reason"], "hp_badge_unresolved")

    def test_unsupported_size_and_missing_round_fail_closed(self):
        for frame, bank in ((Image.new("RGB", (852, 480)), self.bank),
                            (self.image, {**self.bank, "round": []})):
            visibility, result = observe_hud(frame, bank, StubRecognition())
            self.assertEqual(visibility, "unknown")
            self.assertTrue(all(row["value"] is None for row in result.values()))

class HealthOwnerTests(unittest.TestCase):
    def test_owner_requires_same_frame_and_highlighted_row(self):
        from hashlib import sha256
        from scripts.vision_hud_ocr import hp_owner

        image = Image.new("RGB", (1280, 720))
        box = (1190, 338, 1219, 363)
        context = dict(rgb_sha256=sha256(image.tobytes()).hexdigest(),
                       highlighted_row_y=350, highlighted_player="local",
                       observed_player="other")
        owner = hp_owner(image, box, context)
        self.assertEqual(owner["value"], "local")
        self.assertEqual(hp_owner(image, box, {**context, "highlighted_row_y": 404})["reason"],
                         "owner_row_mismatch")
        self.assertEqual(hp_owner(image, box, {**context, "rgb_sha256": "stale"})["reason"],
                         "owner_frame_mismatch")
        self.assertEqual(hp_owner(image, box, None)["status"], "unknown")


if __name__ == "__main__":
    unittest.main()
