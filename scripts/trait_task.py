"""Local trait-threshold fixture; supplied identities and simplified rules, no vision."""
from .micro_arena import Action, step
from dataclasses import replace


def contributors(board, members):
    return frozenset(h for h in board if h is not None and h in members)


def recommend(s, members, threshold):
    """One step toward the supplied threshold. Prefer bench before spending gold."""
    current=contributors(s.board,members)
    wait=Action('wait',s.version)
    if not s.planning or len(current)>=threshold or threshold>min(s.capacity,len(s.board),len(members)):
        return wait
    empty=next((j for j,h in enumerate(s.board) if h is None),None)
    deploy=empty is not None and sum(h is not None for h in s.board)<s.capacity
    dest=empty if deploy else next((j for j,h in enumerate(s.board) if h is not None and
        contributors(s.board[:j]+s.board[j+1:],members)==current),None)
    if dest is None:return wait
    for i,h in enumerate(s.bench):
        if h in members-current:return Action('deploy' if deploy else 'swap',s.version,i,dest)
    if s.gold is not None and None in s.bench:
        opts=[(o.cost,i) for i,o in enumerate(s.shop) if o and o.hero in members-current and o.cost<=s.gold]
        if opts:return Action('buy',s.version,min(opts)[1])
    return wait


def apply(s,a):
    if a.kind!='swap':return step(s,a)
    if a.version!=s.version:return s,'stale'
    if not s.planning:return s,'outside_planning'
    if not (0<=a.slot<len(s.bench) and 0<=a.dest<len(s.board)) or s.bench[a.slot] is None or s.board[a.dest] is None:return s,'illegal'
    bench,board=list(s.bench),list(s.board)
    bench[a.slot],board[a.dest]=board[a.dest],bench[a.slot]
    return replace(s,bench=tuple(bench),board=tuple(board),version=s.version+1),'swapped'
