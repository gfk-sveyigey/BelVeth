"""One-step bandit: only the selected action's settled reward updates its value."""
import argparse
import json
import random
from itertools import permutations, product
from pathlib import Path

from .equipment_assignment import ROLES, RECIPES, PREFERENCE, choose
from .equipment_task import Loadout, Unit, Equip, resolve

ORDERS = tuple(permutations(ROLES))


def board(parts, order, full):
    units = tuple(Unit(str(i), ('old',) * (3 if blocked else 0)) for i, blocked in enumerate(full))
    return Loadout(parts, units), dict(zip((u.uid for u in units), order))


def key(item, roles, unit):
    return 'wait' if unit is None else f'{item}:{roles[unit.uid]}:{len(unit.items) >= 3}'


def feedback(state, roles, unit):
    if unit is None:
        return 0
    end, receipt = resolve(state, Equip(state.version, 0, 1, unit.uid), RECIPES)
    if receipt != 'equipped':
        return -1
    actual, = (u for u, old in zip(end.units, state.units) if u.items != old.items)
    return 3 - PREFERENCE[actual.items[-1]].index(roles[actual.uid])


def pick(q, state, roles, item):
    return max((None, *state.units), key=lambda u: q.get(key(item, roles, u), 0))


def train():
    rng = random.Random(610); q = {}; counts = {}
    for _ in range(2400):
        parts, item = rng.choice(list(RECIPES.items()))
        s, roles = board(parts, rng.choice(ORDERS[:2]), rng.choices((False, True), k=3))
        unit = rng.choice((None, *s.units)) if rng.random() < .4 else pick(q, s, roles, item)
        k = key(item, roles, unit); counts[k] = counts.get(k, 0) + 1
        old = q.get(k, 0); q[k] = old + (feedback(s, roles, unit) - old) / counts[k]
    return q


def evaluate(q):
    result = {}
    for policy in ('first_free', 'goal', 'candidate'):
        assignments = waits = regret = 0
        for parts, item in RECIPES.items():
            for order in ORDERS[2:]:
                for full in product((False, True), repeat=3):
                    s, roles = board(parts, order, full)
                    unit = pick(q, s, roles, item) if policy == 'candidate' else choose(s, roles, item, policy)
                    best = max(feedback(s, roles, u) for u in (None, *s.units))
                    score = feedback(s, roles, unit); regret += best - score
                    assignments += best > 0 and score == best
                    waits += unit is None and best == 0
        result[policy] = dict(total=64, optimal_assignments=assignments, correct_waits=waits, regret=regret)
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(); parser.add_argument('--out', type=Path, required=True)
    out = parser.parse_args().out; out.mkdir(parents=True, exist_ok=True)
    q = train(); metrics = evaluate(q)
    for name, payload in [('checkpoint', q), ('metrics', metrics)]:
        (out / (name + '.json')).write_text(json.dumps(payload, sort_keys=True, indent=2) + '\n')
    (out / 'report.md').write_text('Synthetic equipment assignment: 2400 interactions, four held-out role orders.\n\n' + '\n'.join(f'- {p}: {m["optimal_assignments"] + m["correct_waits"]}/64' for p, m in metrics.items()) + '\n')
