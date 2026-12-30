import unittest
from scripts.m5_arena import game


class MatchTest(unittest.TestCase):
    def test_full_replay(self):
        rounds=[]; w=[[10,0,8,0]]*8
        ranks=game(20261230,w,10,rounds.append)
        self.assertEqual(ranks,game(20261230,w,10))
        self.assertEqual(sorted(ranks),list(range(8)))
        alive=set(ranks)
        for r in rounds:
            seats=r['seats']; self.assertEqual(set(seats),alive)
            for i,v in seats.items():
                self.assertNotEqual(i,v['opponent']); self.assertIn(v['opponent'],seats)
                self.assertEqual(v['before']['hp']-v['damage'],v['after']['hp'])
                self.assertEqual(v['prepared']['gold']+int(not v['damage']),v['after']['gold'])
                if v['after']['hp']<=0: alive.remove(i)
        self.assertEqual(alive,{ranks[0]})
