"""Eight seats; observation/action transition separated from approximate combat settlement."""
from dataclasses import dataclass,field
from pathlib import Path
import json,random

HIST=json.loads(Path('data/m5/calibration.json').read_text())['shop_visible_cost_counts']
TIERS={int(k):[int(t) for t,n in h.items() for _ in range(n)] for k,h in HIST.items()}

@dataclass
class Seat:
    gold:int=10
    hp:int=100
    xp:int=0
    line:int=0
    cards:list=field(default_factory=lambda:[0]*3)
    streak:int=0
    previous:int=-1
    scout:int=-1

    @property
    def level(self):return min(8,3+self.xp//12)


def income(gold,streak):return 5+min(5,gold//10)+int(abs(streak)>=3)+int(abs(streak)>=5)


def shop(rng,round_no):
    tiers=TIERS[min(5,1+round_no//5)]
    return tuple((rng.randrange(3),rng.choice(tiers)) for _ in range(5))


def act(s,action,offers,extra):
    if action=='xp' and s.gold>=4:s.gold-=4;s.xp+=4
    elif action=='roll' and s.gold>=2:s.gold-=2;offers=extra
    elif action=='pivot' and s.scout>=0:
        others=[i for i in range(3) if i!=s.scout];s.line=max(others,key=lambda i:s.cards[i]+sum(t for l,t in offers if l==i))
    if action!='save':
        c=max((t for l,t in offers if l==s.line and t<=s.gold),default=0)
        s.gold-=c;s.cards[s.line]+=c


def policy(s,r,w):
    reserve,panic,level_target,pivot=w
    if pivot and s.scout==s.line and max(s.cards)-s.cards[s.line]<=4 and r%3==0:return 'pivot'
    if s.hp<panic:return 'roll'
    if s.gold<reserve:return 'save'
    return 'xp' if s.level<level_target else 'buy'


def snapshot(s):
    return dict(gold=s.gold, hp=s.hp, xp=s.xp, line=s.line, cards=s.cards.copy(), streak=s.streak)


def game(seed,weights,opening,trace=None,position=None,prepare=None,prepare_seats=None, specialties=None):
    rng=random.Random(seed);ss=[Seat(gold=opening,line=rng.randrange(3)) for _ in weights];dead=[]
    for r in range(90):
        alive=[i for i in range(len(ss)) if ss[i].hp>0]
        if len(alive)<=1:break
        # All exogenous draws indexed by round/seat regardless of policy and elimination.
        draws=[(shop(rng,r),shop(rng,r),rng.random(),rng.random()) for _ in ss];order=sorted(alive,key=lambda i:draws[i][2]);pairs=[]
        while len(order)>=2:
            i=order.pop(); j=next((k for k in order if k!=ss[i].previous),order[0]);order.remove(j);pairs.append((i,j))
        stale=[s.line for s in ss]
        if specialties is not None:
            specialties.begin_round(r, alive)
        if trace is not None: rows={}
        for i in alive:
            s=ss[i]
            if trace is not None: rows[i]={"before":snapshot(s)}
            s.gold+=income(s.gold,s.streak);s.xp+=2
            if specialties is not None and specialties.controls(i):
                action = specialties.prepare(s, r, i, weights[i], *draws[i][:2])
                if trace is not None:
                    rows[i]["specialties"] = specialties.records[i]
            elif prepare is None or (prepare_seats is not None and i not in prepare_seats):
                action=policy(s,r,weights[i]);act(s,action,*draws[i][:2])
            else:
                action=prepare(s, r, i, weights[i], *draws[i][:2])
            if trace is not None: rows[i].update(action=action,prepared=snapshot(s))
        power=[s.level*3+min(s.cards[s.line],s.level*8)+draws[i][3]*9 for i,s in enumerate(ss)]
        if specialties is not None:
            for i in alive:
                base = power[i]
                power[i] += specialties.bonus(i)
                if trace is not None:
                    rows[i].update(base_power=base, settled_power=power[i])
        if position is not None:
            for i in alive:
                bonus, receipt = position.prepare(i)
                power[i] += bonus
                if trace is not None: rows[i]['position'] = receipt
        losses={};wins=set()
        for i,j in pairs:
            winner,loser=(i,j) if power[i]>power[j] else (j,i);wins.add(winner)
            losses[loser]=4+r//3+min(8,int(abs(power[i]-power[j])//4));ss[i].previous=j;ss[j].previous=i
            ss[i].scout=stale[j];ss[j].scout=stale[i]
        # Odd seat faces a copy; no damage to copied player.
        if order:
            i=order[0];j=next(k for k in alive if k!=i)
            if trace is not None: rows[i].update(opponent=j,mirror=True)
            if power[i]>=power[j]:wins.add(i)
            else:losses[i]=4+r//3
        for i in wins:ss[i].streak=max(0,ss[i].streak)+1;ss[i].gold+=1
        for i,d in losses.items():ss[i].hp-=d;ss[i].streak=min(0,ss[i].streak)-1
        if trace is not None:
            for i,j in pairs:
                rows[i].update(opponent=j,mirror=False);rows[j].update(opponent=i,mirror=False)
            for i in alive: rows[i].update(after=snapshot(ss[i]),damage=losses.get(i,0))
            trace({"round":r+1,"seats":rows})
        dead.extend(sorted((i for i in alive if ss[i].hp<=0),key=lambda i:(ss[i].hp,draws[i][2])))
    survivors=sorted((i for i in range(len(ss)) if ss[i].hp>0),key=lambda i:ss[i].hp)
    if len(survivors)!=1:raise RuntimeError('incomplete lobby')
    return list(reversed(dead+survivors))
