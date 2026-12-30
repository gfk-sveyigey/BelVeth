"""Synthetic one-choice augment window. No patch-specific or combat values."""
from dataclasses import dataclass, replace


@dataclass(frozen=True)
class Window:
    offers: tuple[str, ...]
    gold: int = 0
    xp: int = 0
    allies: int = 0
    shield: int = 0
    selected: str | None = None
    version: int = 0


def resolve(state, slot, version):
    if version != state.version:
        return state, 'stale'
    if state.selected is not None:
        return state, 'closed'
    if not 0 <= slot < len(state.offers):
        return state, 'invalid_slot'
    name = state.offers[slot]
    if name == 'grant':
        effect = {'gold': state.gold + 4}
    elif name == 'study':
        effect = {'xp': state.xp + 3}
    elif name == 'ward':
        effect = {'shield': state.shield + (6 if state.allies >= 2 else 0)}
    else:
        return state, 'unknown_effect'
    return replace(state, selected=name, offers=(), version=version+1, **effect), 'selected'
