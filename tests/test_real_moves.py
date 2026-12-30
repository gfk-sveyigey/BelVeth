import unittest
from PIL import Image
from scripts.replay_move import assign,compare
from scripts.replay_move_vision import observe
from scripts.scan_replay_moves import scan
from scripts.train_replay_move import aligned,correct


def unit(x,y,area,value,yellow=0):
    return dict(x=x,y=y,area=area,rgb=[value]*36,yellow=yellow)

class RealMoves(unittest.TestCase):
    p=dict(move_cost=2,max_cost=20,feature='raw')
    def test_coupled_assignment_and_abstention(self):
        self.assertEqual(assign([[1,2],[2,19]],20),[1,0]);self.assertEqual(assign([[20]],20),[-1])
        self.assertEqual(compare([],[],self.p),[])
    def test_occupied_empty_and_same(self):
        a=unit(250,180,'board',10);b=unit(306,180,'board',90)
        dest=dict(a,x=306);back=dict(b,x=250)
        self.assertEqual(compare([a,b],[dest,back],self.p)[0]['action'],'board_board_swap')
        self.assertEqual(compare([a],[dest],self.p)[0]['action'],'board_move_to_empty')
        self.assertEqual(compare([a],[a],self.p,[a]),[])
        self.assertEqual(compare([a],[a],self.p,[dict(a,yellow=75)])[0]['action'],'grid_no_net_move')
    def test_bench_and_full_roster(self):
        a=unit(230,342,'bench',10);b=unit(402,181,'board',90)
        self.assertEqual(compare([a,b],[dict(a,x=402,y=181,area='board'),dict(b,x=230,y=342,area='bench')],self.p)[0]['action'],'bench_board_swap')
        self.assertEqual(assign([[0 if i==j else 50 for j in range(17)] for i in range(17)],20),list(range(17)))
    def test_empty_scene_and_cut(self):
        a=Image.new('RGB',(852,480));b=Image.new('RGB',a.size,'white');self.assertEqual(observe(a),[])
        r=scan(enumerate([a]*5+[b]*5),self.p);self.assertEqual((r['scene_resets'],r['candidates']),(1,[]))
    def test_endpoint_contract(self):
        a=dict(area='board',xy=[300,200]);b=dict(area='board',xy=[410,200]);e={'from':a,'to':b,'action':'board_board_swap'}
        self.assertTrue(correct(dict(source=b,target=a,action=e['action'],direction='unordered'),e));self.assertFalse(aligned(a,dict(a,area='bench')))
