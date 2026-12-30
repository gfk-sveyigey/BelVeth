import unittest
from scripts.precombat_board import summarize

class WholeBoardTest(unittest.TestCase):
    def test_latest_positive_plus_repetition(self):
        seen='1'+'?'*27;missing='?'*28
        frames=[(seen,'0'*9),(missing,'0'*9),(seen,'0'*9)]
        self.assertEqual(summarize(frames,True,1,[0]),('1'+'0'*27,'?'+'0'*8))
        self.assertEqual(summarize(frames,True)[0],seen)
        self.assertEqual(summarize(frames[::-1],False),('?'*28,'?'*9))
        self.assertEqual(summarize(frames[:2],True,1)[0],missing)
    def test_count_conflict_and_bench_change(self):
        f=[('11'+'?'*26,x+'0'*8) for x in '01']
        self.assertEqual(summarize(f,True,1),('?'*28,'?'+'0'*8))
