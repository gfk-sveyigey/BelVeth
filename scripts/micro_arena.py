"""Deterministic local short-task fixture; not a full TFT simulator."""
from dataclasses import dataclass, replace


@dataclass(frozen=True)
class Offer:
    hero: str
    cost: int


@dataclass(frozen=True)
class State:
    gold: int | None  # None: unreadable, not a zero balance
    shop: tuple
    bench: tuple
    board: tuple
    capacity: int
    version: int = 0
    planning: bool = True


@dataclass(frozen=True)
class Action:
    kind: str
    version: int
    slot: int = -1
    dest: int = -1


def step(s, a):
    """Return next immutable state and receipt. Slots are logical indices."""
    if a.version != s.version:
        return s, "stale"
    if a.kind == "wait":
        return s, "waited"
    if not s.planning:
        return s, "outside_planning"
    if a.kind == "buy" and 0 <= a.slot < len(s.shop):
        if s.gold is None:
            return s, "unknown_gold"
        offer = s.shop[a.slot]
        if offer is not None and s.gold >= offer.cost and None in s.bench:
            bench, shop = list(s.bench), list(s.shop)
            bench[bench.index(None)], shop[a.slot] = offer.hero, None
            return replace(s, gold=s.gold-offer.cost, bench=tuple(bench),
                           shop=tuple(shop), version=s.version+1), "bought"
    if (a.kind == "deploy" and 0 <= a.slot < len(s.bench) and
            0 <= a.dest < len(s.board) and s.bench[a.slot] is not None and
            s.board[a.dest] is None and sum(h is not None for h in s.board) < s.capacity):
        bench, board = list(s.bench), list(s.board)
        board[a.dest], bench[a.slot] = bench[a.slot], None
        return replace(s, bench=tuple(bench), board=tuple(board), version=s.version+1), "deployed"
    return s, "illegal"


def baseline(s, goal):
    if (s.planning and goal not in s.board and None in s.board
            and sum(h is not None for h in s.board) < s.capacity):
        if goal in s.bench:
            return Action("deploy", s.version, s.bench.index(goal), s.board.index(None))
        if s.gold is not None and None in s.bench:
            for i, offer in enumerate(s.shop):
                if offer and offer.hero == goal and s.gold >= offer.cost:
                    return Action("buy", s.version, i)
    return Action("wait", s.version)
