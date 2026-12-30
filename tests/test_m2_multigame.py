import unittest
from scripts import m2_multigame as m

class CrossGame(unittest.TestCase):
    def test_fit_rejects_p3(self):
        with self.assertRaises(ValueError):
            m.fit([{"part":p} for p in ("p1","p2","p3")],[])
    def test_eval_rejects_training(self):
        with self.assertRaises(ValueError):m.audit({},[{"part":"p1"}])
    def test_distinct_windows_and_spatial_labels(self):
        ev=m.load("p3-events.json")
        for i,r in enumerate(ev):
            self.assertLess(r["pts_ms"],r["evidence_end_ms"])
            if i:self.assertLessEqual(ev[i-1]["evidence_end_ms"],r["pts_ms"])
            if r["grid"]:
                self.assertEqual(len(r["grid"]),28)
                self.assertEqual(len(r["grid_features"]),28)
            self.assertNotIn("destination",r["features"])
