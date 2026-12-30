import unittest,json
from scripts import m2_video_learning as m

class VideoSplit(unittest.TestCase):
    def test_no_holdout_fit(self):
        with self.assertRaises(ValueError):
            m.fit([{'part':'p2'}])
    def test_action_windows(self):
        rows=json.loads(m.DATA.read_text())
        for part in ('p1','p2'):
            events=[r for r in rows if r['part']==part and r['action']]
            self.assertEqual(len(events),10)
            for r in events:
                self.assertGreater(r['evidence_end_ms'],r['pts_ms'])
