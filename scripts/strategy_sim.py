"""Run the decision contract against the existing simplified eight-seat environment."""
import argparse
import json
from functools import partial
from statistics import mean
from pathlib import Path

from scripts.m5_arena import game
from scripts.match_strategy import Evidence, Menu, Option, Origin, State, choose


def prepare(seat, round_no, player, weights, offers, refreshed, *, repeat_buy=True, strict_reserve=True,
            prioritize_roll=False, enable_pivot=True, remaining=None):
    reserve, panic, target_level, allow_pivot = weights
    revision = round_no * 4
    match = str(player)
    rules = "m5-proxy-v1"
    actions = []
    for _ in range(3 if repeat_buy else 2):
        facts = dict(phase="planning", gold=seat.gold, hp=seat.hp, xp=seat.xp,
                     level=seat.level, shop=offers, bench=(), units=tuple(seat.cards),
                     roster=(0, 1, 2))
        state = State(match, rules, revision, {
            key: Evidence(value, revision, Origin.SIMULATION) for key, value in facts.items()
        })
        options = [
            Option("buy", str(slot), cost + (3 if seat.hp < panic else 0), cost)
            for slot, (line, cost) in enumerate(offers)
            if line == seat.line and cost <= seat.gold and (repeat_buy or "buy" not in actions)
        ]
        if not actions:
            if seat.gold >= 4 and seat.level < min(target_level, 8):
                options.append(Option("xp", "4", 5, 4))
            if seat.gold >= 2 and seat.hp < panic:
                options.append(Option("roll", "shop", 12 if prioritize_roll else 2, 2))
            if enable_pivot and allow_pivot and seat.scout == seat.line:
                for line in range(3):
                    if line != seat.line:
                        gain = seat.cards[line] - seat.cards[seat.line]
                        gain += sum(cost for offered, cost in offers if offered == line)
                        options.append(Option("pivot", str(line), gain))
        menu = Menu(match, rules, revision, tuple(options))
        floor = reserve if strict_reserve else (0 if seat.gold >= reserve else reserve)
        result = choose(state, menu, reserve=floor, panic=panic)
        action = result.action
        if action is None:
            break
        assert (result.match, result.rules, result.revision) == (match, rules, revision)
        assert action in menu.options
        seat.gold -= action.cost
        if action.kind == "buy":
            slot = int(action.target)
            seat.cards[seat.line] += action.cost
            offers = offers[:slot] + offers[slot + 1:]
        elif action.kind == "xp":
            seat.xp += 4
        elif action.kind == "roll":
            offers = refreshed
        elif action.kind == "pivot":
            seat.line = int(action.target)
        actions.append(action.kind)
        revision += 1
    if remaining is not None:
        remaining.extend(offers)
    return actions or ["wait"]


def evaluate(seeds):
    checkpoint = json.loads(Path("reports/m5/lobby-v1/checkpoint.json").read_text())
    weights = [checkpoint["candidate"], *checkpoint["opponents"][:7]]
    runs = []
    for seed in seeds:
        trace = []
        baseline = game(seed, weights, 10)
        candidate = game(seed, weights, 10, trace.append, prepare=prepare, prepare_seats={0})
        runs.append(dict(seed=seed, baseline_rank=baseline.index(0) + 1,
                         candidate_rank=candidate.index(0) + 1, rounds=len(trace),
                         actions=sorted({a for turn in trace if 0 in turn["seats"]
                                         for a in turn["seats"][0]["action"]})))
    return runs


def compare(seeds):
    """Each ablation changes seat zero only; all draws and opponent policies stay paired."""
    checkpoint = json.loads(Path("reports/m5/lobby-v1/checkpoint.json").read_text())
    weights = [checkpoint["candidate"], *checkpoint["opponents"][:7]]
    variants = {
        "baseline": None,
        "candidate": prepare,
        "one_buy": partial(prepare, repeat_buy=False),
        "threshold_reserve": partial(prepare, strict_reserve=False),
        "prioritize_panic_roll": partial(prepare, prioritize_roll=True),
        "no_pivot": partial(prepare, enable_pivot=False),
    }
    ranks = {name: [] for name in (*variants, "all_seats_candidate")}
    for seed in seeds:
        for name, variant in variants.items():
            final = game(seed, weights, 10, prepare=variant, prepare_seats={0})
            ranks[name].append(final.index(0) + 1)
        full_table = game(seed, weights, 10, prepare=prepare)
        ranks["all_seats_candidate"].append(full_table.index(0) + 1)
    return {
        name: dict(games=len(values), mean_rank=mean(values),
                   top_four=sum(rank <= 4 for rank in values),
                   wins_vs_baseline=sum(a < b for a, b in zip(values, ranks["baseline"])),
                   losses_vs_baseline=sum(a > b for a, b in zip(values, ranks["baseline"])))
        for name, values in ranks.items()
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--start", type=int, default=20270101)
    parser.add_argument("--count", type=int, default=10)
    parser.add_argument("--compare", action="store_true")
    args = parser.parse_args()
    run = compare if args.compare else evaluate
    print(json.dumps(run(range(args.start, args.start + args.count)), indent=2))
