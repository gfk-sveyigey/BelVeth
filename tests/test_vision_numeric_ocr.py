import unittest

from scripts.vision_numeric_ocr import parse_numeric


class NumericParserTests(unittest.TestCase):
    def test_complete_reading_required(self):
        self.assertEqual(parse_numeric("gold", "72"), 72)
        self.assertEqual(parse_numeric("xp", "8 / 36"), {"current": 8, "threshold": 36})
        self.assertEqual(parse_numeric("cost", "2"), 2)
        self.assertEqual(parse_numeric("level", "7级"), 7)
        for field, value in (("gold", "7O"), ("xp", "36/8"), ("cost", "32"), ("level", "0")):
            with self.subTest(field=field, value=value):
                self.assertIsNone(parse_numeric(field, value))


if __name__ == "__main__":
    unittest.main()
