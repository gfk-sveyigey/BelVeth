"""Synthetic M4 equipment contract. Recipes are injected, not live patch data."""
from dataclasses import dataclass, replace


@dataclass(frozen=True)
class Unit:
    uid: str
    items: tuple[str, ...] = ()


@dataclass(frozen=True)
class Loadout:
    parts: tuple[str, ...]
    units: tuple[Unit, ...]
    version: int = 0


@dataclass(frozen=True)
class Equip:
    version: int
    first: int
    second: int
    holder: str


def resolve(state, action, recipes, *, capacity=3):
    """Atomically craft and equip; rejection returns the identical input state."""
    if state.version != action.version:
        return state, 'stale'
    a, b = action.first, action.second
    if a == b or not all(0 <= i < len(state.parts) for i in (a, b)):
        return state, 'invalid_parts'
    recipe = tuple(sorted((state.parts[a], state.parts[b])))
    if recipe not in recipes:
        return state, 'no_recipe'
    holders = [i for i, unit in enumerate(state.units) if unit.uid == action.holder]
    if len(holders) != 1:
        return state, 'invalid_holder'
    i, = holders
    unit = state.units[i]
    if len(unit.items) >= capacity:
        return state, 'full'
    units = list(state.units)
    units[i] = replace(unit, items=unit.items + (recipes[recipe],))
    return Loadout(tuple(p for j, p in enumerate(state.parts) if j not in (a, b)),
                   tuple(units), state.version + 1), 'equipped'
