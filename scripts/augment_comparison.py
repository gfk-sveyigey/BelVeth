"""Compare choices on equal-weight synthetic goals, scoring settled changes."""
import json
from itertools import permutations, product
from .augment_task import Window, resolve


def value(s, goal):
    # Synthetic marginal values; stop rewarding gold/XP beyond the task target.
    return min(4, s.gold) * (3 if goal == 'economy' else 1) + min(3, s.xp) * (3 if goal == 'level' else 1) + s.shield


def evaluate():
    results = {p: dict(cases=0, optimal=0, regret=0) for p in ('first', 'goal_only', 'effects')}
    for offers in permutations(('grant', 'study', 'ward')):
        for gold, xp, allies, goal in product((0,4), (0,3), (1,2), ('economy','level')):
            s = Window(offers, gold, xp, allies)
            gains = [value(resolve(s,i,s.version)[0],goal)-value(s,goal) for i in range(3)]
            best = max(gains)
            choices = dict(first=0, goal_only=offers.index('grant' if goal == 'economy' else 'study'),
                           effects=gains.index(best))
            for policy, i in choices.items():
                row = results[policy]; row['cases'] += 1
                row['optimal'] += gains[i] == best; row['regret'] += best-gains[i]
    return results


if __name__ == '__main__':
    print(json.dumps(evaluate(), indent=2))
