"""One-choice synthetic augment learner. Only the chosen effect is settled in training."""
import argparse
import json
import random
from itertools import permutations, product
from pathlib import Path

from .augment_comparison import value
from .augment_task import Window, resolve

ORDERS = tuple(permutations(('grant', 'study', 'ward')))
CONTEXTS = tuple(product((0, 4), (0, 3), (1, 2), ('economy', 'level')))


def key(state, goal, slot):
    return f'{goal}:{state.gold}:{state.xp}:{state.allies}:{state.offers[slot]}'


def feedback(state, goal, slot):
    end, receipt = resolve(state, slot, state.version)
    assert receipt == 'selected'
    return value(end, goal) - value(state, goal)


def pick(q, state, goal):
    return max(range(len(state.offers)), key=lambda i: q.get(key(state, goal, i), 0))


def train():
    rng = random.Random(431); q = {}; visits = {}
    for _ in range(4800):
        gold, xp, allies, goal = rng.choice(CONTEXTS)
        state = Window(rng.choice(ORDERS[:2]), gold, xp, allies)
        slot = rng.randrange(3) if rng.random() < .4 else pick(q, state, goal)
        k = key(state, goal, slot); visits[k] = visits.get(k, 0) + 1
        old = q.get(k, 0); q[k] = old + (feedback(state, goal, slot) - old) / visits[k]
    return q


def evaluate(q):
    rows = {p: dict(cases=0, optimal=0, regret=0) for p in ('first', 'goal_only', 'candidate', 'oracle')}
    for order in ORDERS[2:]:
        for gold, xp, allies, goal in CONTEXTS:
            state = Window(order, gold, xp, allies)
            chosen = pick(q, state, goal)
            scores = [feedback(state, goal, i) for i in range(3)]
            best = max(scores)
            slots = (0, order.index('grant' if goal == 'economy' else 'study'), chosen, scores.index(best))
            for row, slot in zip(rows.values(), slots):
                row['cases'] += 1; row['optimal'] += scores[slot] == best; row['regret'] += best - scores[slot]
    return rows


if __name__ == '__main__':
    cli = argparse.ArgumentParser(); cli.add_argument('--out', type=Path, required=True)
    out = cli.parse_args().out; out.mkdir(parents=True, exist_ok=True)
    q = train(); metrics = evaluate(q)
    for name, data in [('checkpoint', q), ('metrics', metrics)]:
        (out / (name + '.json')).write_text(json.dumps(data, indent=2, sort_keys=True)+'\n')
    (out / 'report.md').write_text('Synthetic augment choices: 4800 interactions; four held-out orders.\n\n' + '\n'.join(f"- {p}: {r['optimal']}/{r['cases']}" for p,r in metrics.items())+'\n')
