import unittest
from dataclasses import replace
from scripts.micro_arena import State, Offer
from scripts.trait_task import contributors,recommend,apply

class TraitTask(unittest.TestCase):
    members=frozenset('ABC')
    s=State(2,(Offer('A',1),Offer('C',2),Offer('B',1)),(None,),('A','X'),2)
    def test_buy_cheapest_new_member_then_swap(self):
        s=self.s
        for expected in ('bought','swapped'):
            a=recommend(s,self.members,2);s,receipt=apply(s,a);self.assertEqual(receipt,expected)
        self.assertEqual((s.gold,s.bench,contributors(s.board,self.members)),(1,('X',),{'A','B'}))
        self.assertEqual(recommend(s,self.members,2).kind,'wait');self.assertEqual(apply(s,a),(s,'stale'))
    def test_bench_priority_duplicate_removal(self):
        s=replace(self.s,board=('A','A'),bench=('C',));a=recommend(s,self.members,2)
        self.assertEqual(a.kind,'swap');n,_=apply(s,a);self.assertEqual(contributors(n.board,self.members),{'A','C'});self.assertEqual(n.gold,s.gold)
    def test_empty_deployment(self):
        s=replace(self.s,board=('A',None),bench=('B',));self.assertEqual(recommend(s,self.members,2).kind,'deploy')
    def test_blockers(self):
        for s in (replace(self.s,gold=None),replace(self.s,gold=0),replace(self.s,planning=False),replace(self.s,capacity=1,board=('A',None)),replace(self.s,bench=('X',))):
            self.assertEqual(recommend(s,self.members,2).kind,'wait')
