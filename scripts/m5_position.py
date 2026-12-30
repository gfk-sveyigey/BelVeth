"""Optional two-role positioning sandbox. No opponent-lane observation is assumed."""
import json
from pathlib import Path
from .position_matchup import scenario, features, dot
from .position_task import Move, resolve


class PositionTable:
    def __init__(self, seed, seats, enabled=True):
        self.weights = json.loads(Path('reports/m4/position-matchup-v1/checkpoint.json').read_text())
        self.boards = [scenario(seed * seats + i)[0] for i in range(seats)]
        self.enabled = enabled

    def prepare(self, seat):
        board = self.boards[seat]
        src = divmod(board.cells.index('carry'), 7)
        tank = divmod(board.cells.index('tank'), 7)
        base = features(board, None)
        choices = [(0., board, 'stay')]
        if self.enabled:
            for target in (tank, (src[0], 6-src[1])):
                after, receipt = resolve(board, Move(board.version, 'carry', src, target))
                delta = tuple(a-b for a,b in zip(features(after, None), base)) + (1,)
                choices.append((dot(delta, self.weights), after, receipt))
        _, end, receipt = max(choices, key=lambda c: round(c[0],8))
        self.boards[seat] = end
        carry_back,tank_front,_ = features(end,None)
        # Synthetic absolute role-row score, not an estimated TFT damage modifier.
        bonus = 3*carry_back + 2*tank_front
        return bonus, dict(receipt=receipt, carry=end.cells.index('carry'), tank=end.cells.index('tank'),
                           version=end.version, bonus=bonus)
