import unittest
from scripts.audit_replay_move_check import audit
from scripts.replay_move_check import reconcile


class ReplayCheckTest(unittest.TestCase):
    pred=dict(action='board_move_to_empty',source=dict(area='board',xy=[350,181]),target=dict(area='board',xy=[454,181]))
    p=dict(area='board',x=350,y=181)
    def check(self,rows):return reconcile(self.pred,rows,100,0)['endpoints'][0]['observed']
    def test_real_error(self):
        v=audit()['state_check'];self.assertTrue(v['contradiction']);self.assertEqual([p['observed'] for p in v['endpoints']],['occupied']*2)
        self.assertEqual(v['hero_identity'],'unknown')
    def test_obstruction_or_absence_is_not_empty(self):
        for rows in [[(100,0,[]),(200,0,[])],[(100,0,[self.p]),(200,0,[])],[(100,0,[self.p,self.p]),(200,0,[self.p])]]:self.assertEqual(self.check(rows),'unknown')
    def test_cut_time_context_and_bench(self):
        for t,seg in [(200,1),(100,0),(99,0),(500,0)]:self.assertEqual(self.check([(100,0,[self.p]),(t,seg,[self.p])]),'unknown')
        b=dict(self.p,area='bench');self.assertEqual(self.check([(100,0,[b]),(200,0,[b])]),'unknown')
