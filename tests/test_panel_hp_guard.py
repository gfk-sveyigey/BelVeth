import unittest
from PIL import Image
from scripts.panel_hp_guard import read_hp, observation


class HpGuardTests(unittest.TestCase):
    def test_separation_is_between_distinct_values(self):
        p=lambda v: Image.new('L',(12,7),v)
        bank=[(54,p(20)),(54,p(21)),(59,p(40))]
        self.assertEqual(read_hp(p(20),bank),54)
        self.assertIsNone(read_hp(p(30),bank))
        self.assertIsNone(read_hp(p(100),bank))

    def test_unknown_is_not_an_event(self):
        self.assertIsNone(observation('blue',123,None))
        self.assertIsNone(observation(None,123,54))
        self.assertEqual(observation('blue',123,0),('blue',123,0))
