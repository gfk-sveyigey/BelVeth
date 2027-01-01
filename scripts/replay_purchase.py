"""Ordinary, single-card purchase rules for offline review."""
from collections import defaultdict
from functools import lru_cache
import json
from pathlib import Path

from scripts.match_strategy import Option


@lru_cache(maxsize=1)
def rule_data():
    root = Path(__file__).resolve().parents[1]
    rules = json.loads((root / "data/rules/s19-19.2-purchase.json").read_text(encoding="utf-8"))
    roster = json.loads((root / rules["sources"]["roster"]["path"]).read_text(encoding="utf-8"))
    identities = defaultdict(list)
    for unit in roster["units"]:
        identities[unit["name"]].append(unit)
    return rules, identities


def evaluate(fields, slot):
    rules, identities = rule_data()
    names = fields.get("shop_names") or ()
    fees = fields.get("shop_costs") or ()
    bench = fields.get("bench_slots") or ()
    copies = fields.get("owned_one_star_copies") or {}
    gold = fields.get("gold")
    name = names[slot] if 0 <= slot < len(names) else None
    fee = fees[slot] if 0 <= slot < len(fees) else None
    units = identities.get(name, ())
    count = copies.get(name)
    bench_known = (len(bench) == rules["bench"]["slots"]
                   and all(cell in ("empty", "occupied") for cell in bench))
    checks = {
        "patch_or_hotfix_applicability": fields.get("purchase_rules") == rules["id"],
        "ordinary_own_shop": fields.get("ordinary_own_shop") is True,
        "planning": fields.get("phase") == rules["window"]["phase"],
        "choice_closed": fields.get("choice") == rules["window"]["choice"],
        "shop_visible": fields.get("shop_visible") is True,
        "shop_slot": 0 <= slot < rules["window"]["shop_slots"],
        "unique_identity": len(units) == 1,
        "direct_roster_fee": type(fee) is int and fee > 0 and len(units) == 1
        and units[0]["cost"] == fee,
        "gold": type(gold) is int and type(fee) is int and gold >= fee,
        "bench_occupancy": bench_known,
        "confirmed_free_bench_slot": not bench_known
        or bench.count("empty") >= rules["bench"]["minimum_free"],
        "owned_copies": type(count) is int and count >= 0,
        "no_automatic_merge": type(count) is not int
        or count <= rules["merge"]["max_owned_one_star_copies_before"],
    }
    missing = [fact for fact, confirmed in checks.items() if not confirmed]
    option = None if missing else Option("buy", str(slot + 1), 1, fee)
    return option, missing


def legal_options(fields):
    rules, _ = rule_data()
    return tuple(option for slot in range(rules["window"]["shop_slots"])
                 if (option := evaluate(fields, slot)[0]) is not None)


def receipt(before, after, slot):
    """Check annotated, settled snapshots from one isolated ordinary purchase."""
    # Historical observation is descriptive. It cannot certify a rule pack
    # or rule out exceptions for future candidates.
    rules, identities = rule_data()
    names = before.get("shop_names") or ()
    fees = before.get("shop_costs") or ()
    if not 0 <= slot < min(len(names), len(fees)):
        return "unverified", ["target_slot"]
    units = identities.get(names[slot], ())
    fee = fees[slot]
    if (len(units) != 1 or type(fee) is not int or fee <= 0 or fee != units[0]["cost"]
            or type(before.get("gold")) is not int):
        return "unverified", ["target_identity_fee_or_gold"]
    same_window = all(before.get(key) is not None and before[key] == after.get(key)
                      for key in ("match", "part", "round", "level", "xp"))
    first, last = before.get("pts_ms"), after.get("pts_ms")
    if not same_window or type(first) is not int or type(last) is not int or first >= last:
        return "unverified", ["pair_context"]

    old_shop, new_shop = before["shop_names"], after.get("shop_names") or ()
    old_bench = before.get("bench_slots") or ()
    new_bench = after.get("bench_slots") or ()
    landing = after.get("purchase_landing")
    gold = after.get("gold")
    if (type(gold) is not int or len(new_shop) != len(old_shop)
            or any(name in (None, "?") for name in (*old_shop, *new_shop))
            or len(old_shop) != rules["window"]["shop_slots"]
            or len(old_bench) != rules["bench"]["slots"] or len(new_bench) != len(old_bench)
            or any(cell not in ("empty", "occupied") for cell in old_bench)
            or any(cell not in ("empty", "occupied") for cell in new_bench)
            or landing is None):
        return "unverified", ["settled_gold_shop_bench_or_landing"]
    expected_shop = list(old_shop)
    expected_shop[slot] = "_"
    arrivals = [i + 1 for i, pair in enumerate(zip(old_bench, new_bench))
                if pair == ("empty", "occupied")]
    failures = []
    if before["gold"] - gold != fee:
        failures.append("gold_delta")
    if list(new_shop) != expected_shop:
        failures.append("shop_delta")
    if (len(arrivals) != 1 or len([1 for a, b in zip(old_bench, new_bench) if a != b]) != 1
            or landing != {"slot": arrivals[0], "name": old_shop[slot]}):
        failures.append("bench_delta")
    return ("mismatch", failures) if failures else ("confirmed", [])
