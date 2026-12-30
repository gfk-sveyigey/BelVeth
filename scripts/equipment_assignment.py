"""Paired synthetic holder-choice benchmark; run: python3 -m scripts.equipment_assignment."""
from collections import Counter
from itertools import permutations, product
import json

from .equipment_task import Equip, Loadout, Unit, resolve

ROLES = ('carry', 'guard', 'support')
RECIPES = {('A', 'B'): 'damage', ('A', 'C'): 'defense'}
# Explicit task preferences, not patch-derived combat values.
PREFERENCE = {'damage': ('carry', 'support', 'guard'),
              'defense': ('guard', 'support', 'carry')}


def choose(state, roles, item, policy):
    if policy == 'first':
        return state.units[0]
    free = [u for u in state.units if len(u.items) < 3]
    if policy == 'first_free':
        return next(iter(free), None)
    if policy != 'goal':
        raise ValueError(policy)
    return min(free, key=lambda u: PREFERENCE[item].index(roles[u.uid]), default=None)


def evaluate():
    scores = {name: Counter() for name in ('first', 'first_free', 'goal')}
    for parts, item in RECIPES.items():
        for order in permutations(ROLES):
            for full in product((False, True), repeat=3):
                units = tuple(Unit(str(i), ('old',)*3 if blocked else ())
                              for i, blocked in enumerate(full))
                s = Loadout(parts, units)
                roles = dict(zip((u.uid for u in units), order))
                expected = next((role for role in PREFERENCE[item]
                                 if not full[order.index(role)]), None)
                for policy, counts in scores.items():
                    counts['cases'] += 1
                    holder = choose(s, roles, item, policy)
                    if holder is None:
                        counts['correct_wait'] += expected is None
                        continue
                    end, receipt = resolve(s, Equip(0, 0, 1, holder.uid), RECIPES)
                    if receipt != 'equipped':
                        counts['rejected'] += 1
                    else:
                        actual, = (roles[u.uid] for u in end.units if item in u.items)
                        counts['correct_assignment' if actual == expected else 'wrong_assignment'] += 1
    return scores


if __name__ == '__main__':
    print(json.dumps(evaluate(), indent=2, sort_keys=True))
