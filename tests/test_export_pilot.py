import unittest
from scripts.export_pilot import extract


class Export(unittest.TestCase):
    def setUp(self):
        self.s = dict(video_id="fixture", match_id="g", player="p", patch="v",
                      permission_evidence="unit test", clean_frame_checks_ms=[1, 2, 3])
        self.e = dict(before_ms=1, after_ms=2, observed_action="buy", logical_target=0,
                      before=dict(shop=[{"cost": 3}]+[None]*4, gold=5, free_bench=True),
                      after_evidence="unit test observation")
        self.c = dict(status="reviewed", match_id="g", perspective_player="p",
                      events=[self.e], reviewer_disagreements=[])

    def test_features_from_before(self):
        self.assertEqual(extract(self.s,self.c,"train"), [("train","g",5,3,1,1)])

    def test_unknown_not_negative(self):
        self.e["unknown_reason"] = "cut"
        self.assertEqual(extract(self.s,self.c,"train"), [])

    def test_no_permission(self):
        self.s["permission_evidence"] = None
        with self.assertRaises(ValueError):
            extract(self.s,self.c,"train")
