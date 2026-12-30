import unittest
from scripts.equipment_assignment import choose, evaluate, Loadout, Unit


class AssignmentTests(unittest.TestCase):
    def test_item_changes_holder_and_full_core_falls_back(self):
        state = Loadout(('A', 'B'), (Unit('x'), Unit('y', ('old',)*3), Unit('z')))
        roles = {'x': 'support', 'y': 'carry', 'z': 'guard'}
        self.assertEqual(choose(state, roles, 'damage', 'goal').uid, 'x')
        self.assertEqual(choose(state, roles, 'defense', 'goal').uid, 'z')

    def test_paired_outcomes(self):
        results = evaluate()
        self.assertEqual(results['goal'], {'cases': 96, 'correct_assignment': 84, 'correct_wait': 12})
        self.assertEqual(results['first']['rejected'], 48)
        self.assertEqual(results['first_free']['correct_wait'], 12)
