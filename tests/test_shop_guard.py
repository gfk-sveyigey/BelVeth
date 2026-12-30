import unittest
from scripts.shop_guard import decide,calibrate
class Guard(unittest.TestCase):
    def test_unknown_not_empty(self):
        self.assertEqual(decide(('A',.005,.9),.001,.7),'?')
    def test_audit_not_calibration(self):
        with self.assertRaises(ValueError):calibrate([{'part':'p3'}])
