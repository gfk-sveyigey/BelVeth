import unittest
from scripts.check_source import missing


class SourceGate(unittest.TestCase):
    def setUp(self):
        self.r = dict(video_id="fixture", match_id="m", player="p", patch="v",
                      permission_evidence="test only", clean_frame_checks_ms=[0, 100, 200])

    def test_complete(self):
        self.assertEqual(missing(self.r), [])

    def test_permission_required(self):
        self.r["permission_evidence"] = " "
        self.assertIn("permission_evidence", missing(self.r))

    def test_repeated_frame_not_three_checks(self):
        self.r["clean_frame_checks_ms"] = [10]*3
        self.assertIn("clean_frame_checks_ms", missing(self.r))
