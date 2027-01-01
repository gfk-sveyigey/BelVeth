import unittest

from scripts.yolo26_localization import Detection, Layout, Slot, locate_units


class LocalizationTest(unittest.TestCase):
    def test_layout_and_class_gates(self):
        box = Detection((10, 12, 30, 40), 0.8, 0, "unit")
        slot = Slot("bench", 0, (20, 40), 5)
        layout = Layout((100, 100), (slot,))
        classes = frozenset({0})
        self.assertEqual(box.feet_proxy, (20, 40))
        self.assertEqual(locate_units([box], (100, 100), layout, unit_class_ids=classes),
                         [(box, slot)])
        self.assertEqual(locate_units([box], (100, 100), layout, unit_class_ids=frozenset()),
                         [])
        self.assertEqual(locate_units([box], (200, 200), layout, unit_class_ids=classes),
                         [(box, None)])
        self.assertEqual(locate_units([box, box], (100, 100), layout, unit_class_ids=classes),
                         [(box, None), (box, None)])
        masked = Layout((100, 100), (slot,), ((10, 30, 30, 50),))
        self.assertEqual(locate_units([box], (100, 100), masked, unit_class_ids=classes),
                         [(box, None)])
