import hashlib,json,unittest
from pathlib import Path
from scripts.build_m1 import ROOT,build

class Catalog(unittest.TestCase):
    def setUp(self):
        self.c=json.loads((ROOT/"data/m1/catalog-v1.json").read_text())

    def test_rebuild(self):
        rows=build(self.c)
        content="".join(json.dumps(r,sort_keys=True)+"\n" for r in rows)
        self.assertEqual(hashlib.sha256(content.encode()).hexdigest(),
                         "b88c06e2a5cbeb78c7f33389bee5056a5d9ac90cd431e9cea96ebf7e7ba3cdde")
        self.assertEqual({r["split"] for r in rows},{"train"})
        self.c["assets"].reverse()
        self.c["assets"]+=self.c["assets"][:]
        self.assertEqual(rows,build(self.c))

    def test_corruption_and_quarantine(self):
        self.c["assets"][0]["eligible"]=True
        with self.assertRaises(ValueError): build(self.c)
        self.c["assets"][0]["eligible"]=False
        self.c["assets"][-1]["sha256"]="bad"
        with self.assertRaises(ValueError): build(self.c)

    def test_unmapped_video_rejected(self):
        self.c["videos"]["BV1xK2kzwE2a"]="new_unreviewed_match"
        with self.assertRaises(ValueError):build(self.c)
