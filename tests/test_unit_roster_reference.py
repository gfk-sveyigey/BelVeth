import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class UnitRosterReferenceTest(unittest.TestCase):
    def test_pinned_meshes_cover_roster_and_real_gaps_are_separate(self):
        load=lambda p: json.loads((ROOT/p).read_text())
        roster={u['id'] for u in load('data/roster/s19.json')['units']}
        ref=load('data/identity/models-19.2.json')
        self.assertIn('19.2.0-',ref['pin'])
        self.assertEqual({u['id'] for u in ref['units']},roster)
        self.assertEqual(len({u['sha256'] for u in ref['units']}), len(roster))
        for u in ref['units']: self.assertIn('/tft/19.2/',u['url'])
        truth={r['hero_id'] for r in load('data/identity/v1.json')['samples'] if r['area']=='board'}
        missing=load('reports/m2/identity-v1/missing-board-ids.json')
        self.assertEqual(set(missing),roster-truth)

    def test_audit_scores_have_a_row_for_each_replay_sample(self):
        rows=json.loads((ROOT/'data/identity/v1.json').read_text())['samples']
        audit=json.loads((ROOT/'reports/m2/unit-reference-v1/appearance-audit.json').read_text())
        self.assertEqual(len(audit['synthetic_per_id']),94)
        self.assertEqual(sum(audit['synthetic_per_id'].values()),audit['synthetic_top1'])
        self.assertEqual({r['sample_id']:r['hero_id'] for r in rows},{r['sample']:r['truth'] for r in audit['replay']})
        self.assertTrue(all(r['split']=='holdout' for r in audit['replay'] if r['sample'].startswith('p1-2') and int(r['sample'].split('-')[1])>=2600000))
