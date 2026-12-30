import json,unittest
from pathlib import Path
class Art(unittest.TestCase):
    def test_full_reference_set(self):
        read=lambda name:json.loads(Path('data/roster',name).read_text())
        refs=read('shop-art-references.json')
        self.assertCountEqual([u['id'] for u in refs],[u['id'] for u in read('s19.json')['units']])
        for u in refs:
            for crop in ('full','inner'):
                self.assertEqual(len(u['features'][crop]['8x6']),144)
                self.assertEqual(len(u['features'][crop]['4x3']),36)
