import gzip,json,unittest
from pathlib import Path
from scripts.train_panel_backfill import fit,predict,vector


class PanelTrainingTests(unittest.TestCase):
    def test_holdout(self):
        rows=json.loads(gzip.decompress(Path('data/panel/backfill.json.gz').read_bytes()))
        for task in ('owner','notice','hp'):
            anchors=lambda split:{r[2] for r in rows if r[:2]==[task,split]}
            self.assertFalse(anchors('train') & anchors('test'))
        self.assertEqual(len({tuple(r[:5]) for r in rows}),len(rows))

    def test_fit_uses_features(self):
        w=fit([['a',[0,250]],['b',[250,0]]]);self.assertEqual(predict(w,vector([254,0])),'b')
