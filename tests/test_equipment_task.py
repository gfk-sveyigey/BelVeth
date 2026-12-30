import unittest
from itertools import permutations
from scripts.equipment_task import Equip, Loadout, Unit, resolve


class EquipmentTests(unittest.TestCase):
    recipes = {('A', 'A'): 'double', ('A', 'B'): 'mixed'}

    def test_inventory_order_and_holder(self):
        for parts in set(permutations('AAB')):
            for a, b in permutations(range(3), 2):
                for uid, other in [('u', 'v'), ('v', 'u')]:
                    start = Loadout(parts, (Unit('u', ('old',)), Unit('v', ('old',))))
                    action = Equip(0, a, b, uid)
                    end, receipt = resolve(start, action, self.recipes)
                    expected = 'double' if parts[a] == parts[b] else 'mixed'
                    self.assertEqual(receipt, 'equipped')
                    self.assertEqual(end, Loadout((parts[3-a-b],),
                                     tuple(Unit(x, ('old', expected) if x == uid else ('old',)) for x in ('u', 'v')), 1))
                    self.assertEqual(resolve(end, action, self.recipes), (end, 'stale'))

    def test_atomic_rejections(self):
        state = Loadout(('A', 'B', 'C'), (Unit('free'), Unit('full', ('x',)*3)))
        for a, b, holder, why in [(0, 0, 'free', 'invalid_parts'), (-1, 1, 'free', 'invalid_parts'),
                                  (0, 3, 'free', 'invalid_parts'), (0, 2, 'free', 'no_recipe'),
                                  (0, 1, 'none', 'invalid_holder'), (0, 1, 'full', 'full')]:
            end, receipt = resolve(state, Equip(0, a, b, holder), self.recipes)
            self.assertIs(end, state)
            self.assertEqual(receipt, why)
