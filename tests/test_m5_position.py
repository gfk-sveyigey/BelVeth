import unittest
from scripts.m5_position import PositionTable


class PositionTest(unittest.TestCase):
    def test_persistence_and_control(self):
        on,off=(PositionTable(20261230,8,e) for e in (True,False))
        self.assertEqual(on.boards,off.boards)
        changed=0
        for i in range(8):
            base,hold=off.prepare(i); self.assertEqual(hold['version'],0)
            bonus,move=on.prepare(i); self.assertGreaterEqual(bonus,base)
            changed+=bonus>base
            b,again=on.prepare(i); self.assertEqual(b,bonus)
            self.assertEqual(again['version'],move['version']); self.assertEqual(again['receipt'],'stay')
        self.assertGreater(changed,0)
