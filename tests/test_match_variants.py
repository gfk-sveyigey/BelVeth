import unittest

from PIL import Image

from scripts.match_variants import FrameSource, HEADING, MatchVariants


class MatchVariantsTest(unittest.TestCase):
    def test_reviewed_evidence_and_match_reset(self):
        variants = MatchVariants()
        frame = Image.new('RGB', (1280, 720))
        frame.paste(Image.fromarray((HEADING * 255).astype('uint8')), (900, 131))
        source = FrameSource('BV-test', 1, 1, 1000)
        unit = 'DA_Kennen19'
        variants.start_match('A', '19.2')
        self.assertIsNone(variants.observe_collab('A', source, frame))
        self.assertIsNone(variants.observe_collab('A', source, frame, reviewed_unit_id='typo'))
        self.assertIsNone(variants.observe_collab(
            'A', source, Image.new('RGB', (1280, 720)), reviewed_unit_id=unit,
        ))
        evidence = variants.observe_collab('A', source, frame, reviewed_unit_id=unit)
        self.assertEqual(evidence.source, source)
        variants.start_match('A', '19.2')
        self.assertEqual(variants.membership('A', unit), evidence)
        variants.start_match('B', '19.2')
        self.assertIsNone(variants.membership('A', unit))
        self.assertIsNone(variants.membership('B', unit))
        self.assertIsNone(variants.observe_collab('A', source, frame, reviewed_unit_id=unit))
        variants.start_match('C', 'unknown')
        self.assertIsNone(variants.observe_collab('C', source, frame, reviewed_unit_id=unit))
