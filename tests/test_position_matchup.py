import unittest
from scripts.position_matchup import Board, Scout, features, options, evaluate, train


class MatchupTests(unittest.TestCase):
    def test_threat_requires_current_scout(self):
        cells = [None]*28; cells[21]='carry'; cells[0]='tank'; b=Board(tuple(cells))
        self.assertEqual(features(b,Scout(0,5)),(1,1,1))
        self.assertEqual(features(b,Scout(0,4)),features(b,None))
        self.assertEqual(list(options(b,Scout(0,5)))[2],(0,0,-1,1))

    def test_same_board_comparison(self):
        r=evaluate(train()); self.assertEqual(r['candidate'], r['oracle'])
        self.assertEqual(r['candidate']['optimal'],1200)
        self.assertLess(r['rows']['fresh'],400)
        self.assertEqual(r['rows']['stale'],400)
        self.assertEqual(r['rows']['missing'],400)
