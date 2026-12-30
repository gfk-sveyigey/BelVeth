"""Logical own-board positions, not screen pixels. Row zero is the front row."""
from dataclasses import dataclass, replace

ROWS, COLS = 4, 7
Cell = tuple[int, int]


@dataclass(frozen=True)
class Board:
    # Row-major unit instance IDs; None denotes a confirmed empty cell.
    cells: tuple[str | None, ...]
    version: int = 0
    planning: bool = True

    def __post_init__(self):
        ids = [uid for uid in self.cells if uid is not None]
        if len(self.cells) != ROWS * COLS or len(ids) != len(set(ids)):
            raise ValueError('invalid board shape or duplicate unit instance')


@dataclass(frozen=True)
class Move:
    version: int
    unit: str
    source: Cell
    target: Cell


def index(cell):
    row, col = cell
    return row * COLS + col if 0 <= row < ROWS and 0 <= col < COLS else None


def resolve(board, action):
    """Move to empty or swap with occupant. Reject without changing the board."""
    if action.version != board.version:
        return board, 'stale'
    if not board.planning:
        return board, 'locked'
    src, dst = index(action.source), index(action.target)
    if src is None or dst is None:
        return board, 'outside_board'
    if src == dst:
        return board, 'same_cell'
    if board.cells[src] is None or board.cells[src] != action.unit:
        return board, 'source_mismatch'
    cells = list(board.cells)
    cells[src], cells[dst] = cells[dst], cells[src]
    return replace(board, cells=tuple(cells), version=board.version+1), ('moved' if cells[src] is None else 'swapped')
