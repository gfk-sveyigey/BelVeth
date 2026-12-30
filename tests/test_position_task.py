import unittest
from dataclasses import replace
from itertools import permutations
from scripts.position_task import Board, Move, resolve


class PositionTests(unittest.TestCase):
    def test_every_ordered_pair_empty_and_occupied(self):
        for src, dst in permutations(range(28), 2):
            for occupant in (None, 'copy-2'):
                cells = ['other-' + str(i) for i in range(28)]
                cells[src], cells[dst] = 'copy-1', occupant
                board = Board(tuple(cells), version=4)
                action = Move(4, 'copy-1', divmod(src, 7), divmod(dst, 7))
                end, receipt = resolve(board, action)
                self.assertEqual(receipt, 'moved' if occupant is None else 'swapped')
                expected = cells.copy(); expected[src], expected[dst] = occupant, 'copy-1'
                self.assertEqual(end, Board(tuple(expected), version=5))
                self.assertEqual(board.cells, tuple(cells))
                self.assertEqual(resolve(end, action), (end, 'stale'))

    def test_rejections(self):
        board = Board(('u',) + (None,)*27)
        move = Move(0, 'u', (0, 0), (0, 1))
        for b, act, why in ((replace(board, planning=False), move, 'locked'),
                            (board, replace(move, target=(0, 0)), 'same_cell'),
                            (board, replace(move, source=(-1, 0)), 'outside_board'),
                            (board, replace(move, target=(0, 7)), 'outside_board'),
                            (board, replace(move, unit='v'), 'source_mismatch'),
                            (board, replace(move, source=(2, 0)), 'source_mismatch')):
            unchanged, receipt = resolve(b, act)
            self.assertIs(unchanged, b); self.assertEqual(receipt, why)

    def test_invalid_boards(self):
        for cells in ((None,)*27, ('u','u')+(None,)*26):
            with self.assertRaises(ValueError):
                Board(cells)
