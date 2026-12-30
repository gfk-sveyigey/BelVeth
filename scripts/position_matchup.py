"""Synthetic positioning: role rows and a fresh scouted threat lane, not combat."""
import argparse
import json
import random
from dataclasses import dataclass
from pathlib import Path
from .position_task import Board, Move, resolve


@dataclass(frozen=True)
class Scout:
    lane: int
    seen_round: int


def scenario(seed):
    rng = random.Random(seed)
    col = rng.choice((0, 1, 2, 4, 5, 6)); row = rng.randrange(4)
    cells = [None]*28; cells[row*7+col] = 'carry'
    cells[(3-row)*7+rng.randrange(7)] = 'tank'
    scout = Scout(rng.choice((col, 6-col)), 5 if seed % 3 == 0 else 4) if seed % 3 != 2 else None
    return Board(tuple(cells)), scout


def features(board, scout, round_id=5):
    cr, cc = divmod(board.cells.index('carry'), 7)
    tr = board.cells.index('tank') // 7
    return (int(cr >= 2), int(tr < 2), int(scout is not None and scout.seen_round == round_id and scout.lane == cc))


def options(board, scout):
    src = divmod(board.cells.index('carry'), 7)
    targets = [None, divmod(board.cells.index('tank'), 7), (src[0], 6-src[1])]
    for dst in targets:
        end = board
        if dst is not None:
            end, receipt = resolve(board, Move(board.version, 'carry', src, dst))
            assert receipt in ('swapped', 'moved')
        yield tuple(b-a for a,b in zip(features(board, scout), features(end, scout))) + (int(dst is not None),)


def dot(x, w):
    return sum(a*b for a,b in zip(x,w))


def reward(x):
    return dot(x, (3, 2, -2, -.25))


def train():
    rng = random.Random(523); w = [0.]*4
    for seed in range(6000):
        x = rng.choice(list(options(*scenario(seed))))
        error = reward(x) - dot(x,w)
        w = [a + .08*error*b for a,b in zip(w,x)]
    return w


def evaluate(w):
    result = {}
    for seed in range(8000000,8001200):
        board, scout = scenario(seed); xs = list(options(board, scout)); scores = list(map(reward,xs))
        group = 'missing' if scout is None else ('fresh' if scout.seen_round == 5 else 'stale')
        for policy, i in [('stay',0), ('rows',max(range(3),key=lambda i:dot(xs[i],(3,2,0,-.25)))),
                          ('candidate',max(range(3),key=lambda i:round(dot(xs[i],w),8))),
                          ('oracle',scores.index(max(scores)))]:
            row = result.setdefault(policy,dict(total=0, optimal=0, regret=0, fresh=0, stale=0, missing=0))
            ok = scores[i] == max(scores); row['total']+=1; row['optimal']+=ok
            row[group]+=ok; row['regret']+=max(scores)-scores[i]
    return result


if __name__ == '__main__':
    cli = argparse.ArgumentParser(); cli.add_argument('--out', type=Path, required=True)
    out = cli.parse_args().out; out.mkdir(parents=True,exist_ok=True)
    w=train(); results=evaluate(w)
    for name,payload in [('metrics',results),('checkpoint',w)]:
        (out/(name+'.json')).write_text(json.dumps(payload,indent=2,sort_keys=True)+'\n')
    (out/'report.md').write_text('Synthetic positioning; 6000 sampled actions, 1200 evaluation seeds.\n\n'+'\n'.join(f"- {p}: {r['optimal']}/1200" for p,r in results.items())+'\n')
