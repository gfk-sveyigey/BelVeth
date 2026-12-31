import json
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from PIL import Image, ImageDraw
from scripts.scan_identity_storyboards import scan


class PanelSweepTest(unittest.TestCase):
    def test_sheet_boundary_and_dark_frame(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            p = root/'29-01.json'
            p.write_text(json.dumps({'data':dict(img_x_size=480,img_y_size=270,
                         img_x_len=2,img_y_len=1,index=[0,5,12])}))
            for i in range(2):
                im = Image.new('RGB',(960,270))
                ImageDraw.Draw(im).rectangle((421,95,479,100),fill=(20,200,50))
                im.save(root/f'29-01-{i}.jpg')
            result = scan(p,root)
            self.assertEqual(result['inspected_tiles'],3)
            self.assertEqual(result['panel_candidates'],[dict(tile=0,seek_s=0),dict(tile=2,seek_s=12)])
