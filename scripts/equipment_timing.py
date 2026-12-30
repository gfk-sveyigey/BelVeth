"""Two rounds, one holder: learn craft timing without seeing the next drop."""
import argparse
import json
import random
from dataclasses import replace
from pathlib import Path
from itertools import product
from .equipment_task import Loadout, Unit, Equip, resolve

RECIPES = {('A', 'B'): 'basic', ('A', 'C'): 'special'}
CONTEXTS = tuple(product((1, 3), (1, 3)))  # C chance in quarters, opening tempo bonus


def settle(action, bonus, drop):
    state = Loadout(('A', 'B'), (Unit('holder'),))
    if action == 'hold':
        state = replace(state, parts=state.parts + (drop,), version=1)
    elif action != 'craft':
        raise ValueError(action)
    # Fixed second-round executor, not another learned decision.
    j = 2 if action == 'hold' and drop == 'C' else 1
    end, receipt = resolve(state, Equip(state.version, 0, j, 'holder'), RECIPES)
    assert receipt == 'equipped'
    value = {'basic': 2, 'special': 8}[end.units[0].items[0]]
    return value + (bonus if action == 'craft' else 0)


def train():
    rng = random.Random(573); means = {}; counts = {}
    for _ in range(20000):
        p, b = rng.choice(CONTEXTS); a = rng.choice(('hold', 'craft'))
        reward = settle(a, b, 'C' if rng.randrange(4) < p else 'D')
        k = f'{p}:{b}:{a}'; counts[k] = counts.get(k, 0) + 1
        means[k] = means.get(k, 0) + (reward - means.get(k, 0)) / counts[k]
    return means


def evaluate(q):
    rows = []; totals = dict(candidate=0, craft=0, hold=0, oracle=0)
    for p, b in CONTEXTS:
        action = max(('craft', 'hold'), key=lambda a: q[f'{p}:{b}:{a}'])
        # Exact distribution-weighted evaluation, not a hindsight oracle.
        values = {a: sum(settle(a, b, d)*n for d, n in [('C', p), ('D', 4-p)])/4
                  for a in ('craft', 'hold')}
        for name, v in dict(**values, candidate=values[action], oracle=max(values.values())).items():
            totals[name] += v / len(CONTEXTS)
        rows.append(dict(drop_chance=p/4, bonus=b, selected=action, values=values))
    return dict(contexts=rows, mean_score=totals)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(); parser.add_argument('--out', type=Path, required=True)
    out = parser.parse_args().out; out.mkdir(parents=True, exist_ok=True)
    q = train(); results = evaluate(q)
    for name, data in [('metrics', results), ('checkpoint', q)]:
        (out / (name + '.json')).write_text(json.dumps(data, indent=2, sort_keys=True)+'\n')
    (out/'report.md').write_text('Synthetic equipment timing: 20,000 sampled interactions.\n\n' + '\n'.join(f'- {k}: {v}' for k,v in results['mean_score'].items())+'\n')
