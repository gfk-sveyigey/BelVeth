import unittest
from scripts.sidebar_events import episodes


class EpisodeTests(unittest.TestCase):
    def test_parallel_players_and_dropout(self):
        a=('a','star','x:2'); b=('b','star','x:2')
        result=episodes([[a,a,b],[b], [a], [], [], [a],[a]])
        self.assertEqual([(e['player'],e['first'],e['last'],e['hits']) for e in result],
                         [('a',0,2,2),('b',0,1,2),('a',5,6,2)])

    def test_single_hit_ignored_and_detail_not_merged(self):
        a=('a','star','x:2'); b=('a','star','y:2')
        self.assertEqual([e['detail'] for e in episodes([[a],[a],[b],[b],[('b','level','8')]])], ['x:2','y:2'])
