import json
import unittest
from pathlib import Path


class PositionReplaySplitTest(unittest.TestCase):
    def test_whole_recordings_are_isolated(self):
        root = Path('data/position')
        split = json.loads((root/'split-v1.json').read_text())
        seen = set(); games = set()
        for role in ('train', 'holdout'):
            sources = set(); matches = set()
            for filename in split[role]:
                d = json.loads((root/filename).read_text())
                sources.add((d['source'], d['part'])); matches.add(d['match_id'])
                self.assertTrue(d['events'])
                for e in d['events']:
                    self.assertLess(e['before_ms'], e['after_ms'])
                    if e['action'] == 'bench_bench_swap':
                        self.assertEqual((e['from']['area'], e['to']['area']), ('bench', 'bench'))
                        self.assertNotEqual(e['from']['xy'], e['to']['xy'])
                        self.assertLess(e['before_ms'], e['during_ms'])
                        self.assertLess(e['during_ms'], e['after_ms'])
                        self.assertTrue(e['target_previously_occupied'])
                    if e['action'] in ('board_board_swap', 'grid_no_net_move'):
                        self.assertLess(e['before_ms'], e['during_ms'])
                        self.assertLess(e['during_ms'], e['after_ms'])
                        self.assertTrue(e['target_previously_occupied'])
                        self.assertEqual(e['from'] == e['to'], e['action'] == 'grid_no_net_move')
                    for key in ('from', 'to'):
                        self.assertTrue(all(0 <= x < limit for x,limit in zip(e[key]['xy'],d['image_size'],strict=True)))
            self.assertTrue(sources and matches)
            self.assertTrue(seen.isdisjoint(sources) and games.isdisjoint(matches))
            seen.update(sources); games.update(matches)
