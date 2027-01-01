"""Player-side decisions. Rules supply legal options; observations certify their inputs."""
from dataclasses import dataclass
from enum import Enum
from typing import Mapping


class Origin(str, Enum):
    OBSERVED = "observed"
    SIMULATION = "simulation"
    INFERRED = "inferred"


@dataclass(frozen=True)
class IntRange:
    lower: int
    upper: int

    def __post_init__(self):
        if (type(self.lower) is not int or type(self.upper) is not int
                or self.lower > self.upper):
            raise ValueError("invalid integer range")


@dataclass(frozen=True)
class Evidence:
    value: object
    revision: int
    origin: Origin


@dataclass(frozen=True)
class State:
    match: str
    rules: str
    revision: int
    fields: Mapping[str, Evidence]

    def read(self, key):
        evidence = self.fields.get(key)
        if evidence is None or evidence.value is None:
            return None, "unknown"
        if evidence.revision != self.revision:
            return None, "stale"
        if evidence.origin is Origin.INFERRED:
            return None, "inferred"
        return evidence.value, None


# Required facts before an option may be issued. An advertised choice must also
# be certified by the rules provider for the current revision.
REQUIRES = {
    "buy": ("gold", "shop", "bench"),
    "sell": ("units", "bench"),
    "roll": ("gold", "shop"),
    "xp": ("gold", "xp", "level"),
    "lock": ("shop",),
    "pivot": ("units", "roster"),
    "equip": ("units", "inventory", "equipment"),
    "combine": ("units", "inventory", "equipment"),
    "augment": ("augment_choices",),
    "augment_reroll": ("augment_choices", "augment_rerolls"),
    "move": ("board",),
    "scout": ("opponents",),
    "resource": ("resource_choices",),
}


@dataclass(frozen=True)
class Option:
    kind: str
    target: str
    value: float
    cost: int = 0


@dataclass(frozen=True)
class Menu:
    match: str
    rules: str
    revision: int
    options: tuple[Option, ...]


@dataclass(frozen=True)
class Decision:
    match: str
    rules: str
    revision: int
    action: Option | None
    blocked: dict


def choose(state, menu, *, reserve=10, panic=45):
    blocked = {}
    if (menu.match, menu.rules, menu.revision) != (state.match, state.rules, state.revision):
        return Decision(state.match, state.rules, state.revision, None, {"menu": "mismatch"})

    phase, phase_issue = state.read("phase")
    if phase_issue or phase not in {"planning", "choice"}:
        return Decision(state.match, state.rules, state.revision, None,
                        {"phase": phase_issue or "locked"})

    hp, hp_issue = state.read("hp")
    gold, _ = state.read("gold")
    options = []
    for option in menu.options:
        key = (option.kind, option.target)
        if option.kind not in REQUIRES or option.cost < 0:
            blocked[key] = {"option": "unsupported"}
            continue
        choice = option.kind in {"augment", "augment_reroll", "resource"}
        if choice != (phase == "choice"):
            blocked[key] = {"phase": "wrong_window"}
            continue
        required = REQUIRES[option.kind] + (("gold",) if option.cost else ())
        missing = {field: issue for field in required if (issue := state.read(field)[1])}
        if missing:
            blocked[key] = missing
            continue
        if option.cost > 0 and option.cost > gold:
            blocked[key] = {"gold": "unaffordable"}
            continue
        if option.cost > 0 and gold - option.cost < reserve:
            if hp_issue is not None:
                blocked[key] = {"hp": hp_issue}
                continue
            bounds = hp if isinstance(hp, IntRange) else IntRange(hp, hp)
            if bounds.upper >= panic:
                if bounds.lower < panic:
                    blocked[key] = {"hp": "crosses_panic_threshold"}
                else:
                    blocked[key] = {"gold": "reserve"}
                continue
        options.append(option)
    best = max(options, key=lambda item: item.value, default=None)
    return Decision(state.match, state.rules, state.revision,
                    best if best and best.value > 0 else None, blocked)
