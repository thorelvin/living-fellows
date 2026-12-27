# SPDX-License-Identifier: MIT
"""Inventory the literal reasons and pattern matches used by camp job retries."""

from __future__ import annotations

import argparse
from collections import defaultdict
from itertools import product
import json
from pathlib import Path
import re
import sys

from custody_registrations import members, named_fields, nesting, skip_function
from test_job_types import LuaSource, registry_entries, table_fields, unique_object


PROJECT = Path(__file__).resolve().parents[2]
LUA_ROOT = PROJECT / "LivingFellows/42/media/lua"
INVENTORY = Path(__file__).with_name("job_retry_reasons.json")
LUA_FIXTURE = PROJECT / "tests/gameplay/camp_job_retry_reasons.txt"
GOLDEN = PROJECT / "tests/gameplay/camp_job_retry.golden.txt"
BASE_LIFE = "client/SCBaseLife.lua"
CAMP_JOBS = "shared/SCCampJobs.lua"
ANIMAL_WORK = "client/SCAnimalWork.lua"
CONFIG = "shared/SCConfig.lua"
RETRY_LIMIT_KEYS = (
    "baseJobRetryMs", "baseJobRetryMaxMs", "baseJobParkAfterFailures", "baseJobBlockedRetryMs",
)
HISTORY_ATTEMPTS = {"first": 0, "sixth": 5, "after-park": 6}

# K0's native starter entry points keep their names as they move into feature
# files. Their setup/queue returns were outside the job-controller inventory.
NATIVE_STARTER_NAMES = {
    "startAnimal", "startCampCraft", "startCleanBlood", "startCleaningFluidTransfer",
    "startClothing", "startDowntimeAction", "startExpeditionFuel", "startFarm",
    "startFarmFluidDeposit", "startFarmManure", "startFirstAid", "startForaging",
    "startForceToolTransfer", "startGeneratorRefuel", "startGeneratorService",
    "startGlassRemovalVisual", "startHabitDrink", "startLogStack", "startLogUnstack",
    "startMedicKitTransfer", "startOwnedFirstAid", "startRecipeReading",
    "startSkillBookReading", "startSmoke", "startTireInflation", "startTrapCraft",
    "startTrapping", "startVehicleAreaApproach", "startVehicleRefuel",
    "startVehicleWash", "startVehicleWashFill", "startWeaponEquip",
}

# Native-only recipe checks and action setup extracted with the K2 starters.
# Both the source file and qualified Lua declaration identify these bodies.
NATIVE_STARTER_HELPERS = {
    "client/SCLogYard.lua": ("startLogCraft",),
    "client/SCTrapCraftWork.lua": (
        "Work.campRecipeStatus", "Work.refreshTrapRecipeUnlocks", "Work.trapRecipeStatus",
        "trapCraft.startCraft",
    ),
}


PREFIX_EXAMPLES = {
    "missing_build_supply:": "Base.Plank",
    "missing_tool:": "Base.Hammer",
    "missing_supply:": "Base.ElectronicsScrap",
    "path_blocked:": "door",
    "recovery_exhausted:": "door",
}
CONTAINS_EXAMPLES = {"route_unreachable": "work_route_unreachable"}


def literal(lua, index):
    token = lua.tokens[index]
    if token.kind != "string":
        return None
    value = token.text[1:-1]
    if "\\" in value:
        # Preserve literal quoting in the fixture. Other escaping would need a
        # deliberately chosen representation in the line-based golden.
        parts = re.split(r"""\\(['"\\])""", value)
        if any("\\" in part for part in parts[::2]):
            raise ValueError(f"unsupported escaped retry reason on line {lua.location(index)}")
        value = "".join(parts)
    return value


def field_literal(lua, span):
    first, stop = span
    if stop != first + 1 or (value := literal(lua, first)) is None:
        raise ValueError(f"expected literal retry field on line {lua.location(first)}")
    return value


def exact_table_keys(lua, entries):
    for first, stop in entries:
        words = lua.words
        if words[first + 1] == "=" and stop > first + 2:
            yield words[first]
        elif words[first] == "[" and words[first + 2:first + 4] == ["]", "="] and stop > first + 4:
            yield field_literal(lua, (first + 1, first + 2))
        else:
            raise ValueError(f"expected a retry reason key on line {lua.location(first)}")


def local_table(lua, name):
    sites = lua.find(["local", name, "=", "{"])
    if len(sites) != 1:
        raise ValueError(f"expected one {name} retry table")
    return sites[0] + 3


def policy_table(lua, span):
    first, stop = span
    if lua.words[first] == "{":
        return first
    if stop == first + 1 and lua.tokens[first].kind == "name":
        return local_table(lua, lua.words[first])
    raise ValueError(f"expected retry table declaration on line {lua.location(first)}")


def reason_operand(words, index):
    return words[index:index + 1] == ["reason"] or words[index:index + 3] == ["job", ".", "blocker"]


def compared_reasons(lua, first, stop):
    words = lua.words
    for index in range(first, stop):
        if lua.tokens[index].kind != "string":
            continue
        after, before = index + 1, index - 1
        if words[after:after + 1] in (["=="], ["~="]) and reason_operand(words, after + 1):
            yield literal(lua, index)
        elif words[before] in {"==", "~="} and (
            words[index - 2] == "reason" or words[index - 4:before] == ["job", ".", "blocker"]
        ):
            yield literal(lua, index)
        elif words[index - 2:index] == ["reason", "or"]:
            yield literal(lua, index)


def false_returns(lua, first=0, stop=None):
    for index in lua.find(["return", "false", ","], first, stop):
        if index + 3 < len(lua.tokens):
            reason = literal(lua, index + 3)
            if reason is not None:
                yield reason


def controller_false_returns(lua, file):
    helper_starts = {
        first
        for name in NATIVE_STARTER_HELPERS.get(file, ())
        for first, _ in lua.function(name)
    }
    cursor = 0
    words = lua.words
    for start in lua.find(["function"]):
        if start < cursor:
            continue
        name = start + 1
        if words[name] == "(":
            if words[start - 1:start] != ["="]:
                continue
            name = start - 2
        else:
            while words[name + 1] in {".", ":"}:
                name += 2
        if start in helper_starts or words[name] in NATIVE_STARTER_NAMES:
            yield from false_returns(lua, cursor, start)
            cursor = skip_function(lua.tokens, start)
    yield from false_returns(lua, cursor)


def function_ranges(lua, names):
    for name in names:
        functions = lua.function(name)
        if len(functions) != 1:
            raise ValueError(f"expected one {name} function")
        yield functions[0]


class ReasonInventory:
    def __init__(self):
        self.reasons = defaultdict(set)
        self.matchers = {"contains": defaultdict(set), "prefix": defaultdict(set)}

    def add(self, reason, file):
        if not reason:
            return
        if any(character in reason for character in ("\n", "\r", "|")) or "]]" in reason:
            raise ValueError(f"{file}: retry reason needs an escaped golden representation: {reason!r}")
        self.reasons[reason].add(file)

    def add_match(self, mode, pattern, file):
        self.matchers[mode][pattern].add(file)
        if mode == "prefix":
            self.add(pattern + PREFIX_EXAMPLES.get(pattern, "sample"), file)
        else:
            self.add(pattern, file)
            if pattern in CONTAINS_EXAMPLES:
                self.add(CONTAINS_EXAMPLES[pattern], file)

    def render(self):
        matches = {
            mode: {match: sorted(files) for match, files in sorted(patterns.items())}
            for mode, patterns in self.matchers.items()
        }
        return {
            "reasons": {reason: sorted(files) for reason, files in sorted(self.reasons.items())},
            "matchers": matches,
        }


def collect_policy(inventory, lua):
    ends = nesting(lua.tokens)
    policy = registry_entries(lua)
    used_retry_tables = set()
    for fields in policy.values():
        for name in ("earlyRetryByReason", "retryByReason", "longRetryReasons"):
            if name not in fields:
                continue
            opening = policy_table(lua, fields[name])
            if (name, opening) in used_retry_tables:
                continue
            used_retry_tables.add((name, opening))
            entries = members(lua.tokens, ends, opening)
            if name == "longRetryReasons":
                for first, _ in entries:
                    rule = named_fields(lua.tokens, ends, first)
                    if "exact" in rule:
                        inventory.add(field_literal(lua, rule["exact"]), CAMP_JOBS)
                    if "contains" in rule:
                        pattern = field_literal(lua, rule["contains"])
                        inventory.add_match("contains", pattern, CAMP_JOBS)
            else:
                for reason in exact_table_keys(lua, entries):
                    inventory.add(reason, CAMP_JOBS)
    for definition in policy.values():
        if "update" in definition:
            first, _ = definition["update"]
            fields = named_fields(lua.tokens, ends, first)
            if "unavailable" in fields:
                inventory.add(field_literal(lua, fields["unavailable"]), CAMP_JOBS)
    return {field_literal(lua, fields["owner"]) for fields in policy.values() if "owner" in fields}


def collect_retry_functions(inventory, lua, file, names):
    for first, stop in function_ranges(lua, names):
        for reason in compared_reasons(lua, first, stop):
            inventory.add(reason, file)
        for reason in false_returns(lua, first, stop):
            inventory.add(reason, file)
        for index in lua.find(["cleanText", "(", "reason", ","], first, stop):
            inventory.add(literal(lua, index + 4), file)
        for index in lua.find(["string", ".", "find", "(", "reason", ","], first, stop):
            pattern = literal(lua, index + 6)
            if pattern is not None:
                # These retry matchers use plain search from character one.
                suffix = lua.words[index + 7:index + 14]
                if suffix[:5] != [",", "1", ",", "true", ")"]:
                    raise ValueError(f"{file}:{lua.location(index)}: unsupported retry matcher")
                mode = "prefix" if suffix[5:] == ["==", "1"] else "contains"
                inventory.add_match(mode, pattern, file)


def retry_value(lua, ends, span):
    first, stop = span
    word = lua.words[first]
    if word == "{" and ends[first] == stop - 1:
        fields = list(members(lua.tokens, ends, first))
        if fields and all(lua.words[index + 1] == "=" for index, _ in fields):
            return {key: retry_value(lua, ends, value)
                    for key, value in named_fields(lua.tokens, ends, first).items()}
        if fields and all(lua.words[index] == "["
                          and lua.words[index + 2:index + 4] == ["]", "="]
                          for index, _ in fields):
            return {
                field_literal(lua, (index + 1, index + 2)): retry_value(lua, ends, (index + 4, end))
                for index, end in fields
            }
        return [retry_value(lua, ends, member) for member in fields]
    if stop != first + 1:
        raise ValueError(f"expected declarative retry value on line {lua.location(first)}")
    if (value := literal(lua, first)) is not None:
        return value
    if word in {"true", "false"}:
        return word == "true"
    if word.isdecimal():
        return int(word)
    constants = lua.find(["local", word, "="])
    if len(constants) == 1:
        start = constants[0] + 3
        if lua.words[start].isdecimal():
            return int(lua.words[start])
        if lua.words[start] == "{":
            return retry_value(lua, ends, (start, ends[start] + 1))
    raise ValueError(f"unexpected retry value {word!r} on line {lua.location(first)}")


def translated_retry_rules(lua, ends):
    sites = lua.find(["Jobs", ".", "RETRY_RULES", "=", "{"])
    if len(sites) != 1:
        raise ValueError("expected one Jobs.RETRY_RULES table")
    opening = sites[0] + 4
    rules = [retry_value(lua, ends, span)
             for span in members(lua.tokens, ends, opening)]
    seen = set()
    for rule in rules:
        name = rule["id"]
        phases = rule["phases"]
        if name in seen or not phases or len(set(phases)) != len(phases):
            raise ValueError(f"duplicate rule or non-unique retry phases for {name!r}")
        seen.add(name)
    return rules


class RuleWitnesses:
    """Find a first-match witness in each rule's reason, type and state domains."""

    states = (frozenset(), *(frozenset({name}) for name in (
        "upkeep preparation", "animal override", "batch waiting", "dressing review",
        "preservation review", "haul exhausted", "attempt limit", "navigation rearmed",
    )))

    def __init__(self, rules, policies, storage_reasons):
        self.rules = rules
        self.policies = policies
        self.storage_reasons = storage_reasons
        self.by_phase = defaultdict(list)
        for rule in rules:
            for phase in rule["phases"]:
                self.by_phase[phase].append(rule)

    def policy(self, kind):
        policy = self.policies.get(kind, {})
        return self.policies.get(policy.get("aliasOf"), policy)

    def canonical_kinds(self):
        return {kind for kind, policy in self.policies.items() if "aliasOf" not in policy}

    def long_rule(self, policy, reason):
        for item in policy.get("longRetryReasons", []):
            pattern = item.get("contains")
            if item.get("exact") == reason or (pattern and pattern in reason):
                return item
        return None

    def lookup(self, name, policy, reason, state):
        if name in {"earlyRetryByReason", "retryByReason"}:
            return reason in policy.get(name, {})
        if name == "defaultRetryMs":
            return name in policy
        if name == "retryHook":
            return name in policy and "retryHookOwner" in policy and "animal override" in state
        if name == "longRetryReasons":
            return self.long_rule(policy, reason) is not None
        raise ValueError(f"retry lookup {name!r} has no witness model")

    def guard(self, name, kind, policy, reason, state):
        if name == "upkeepPreparationReceipt":
            return "upkeep preparation" in state
        if name == "storageFullDelay":
            return self.storage_reasons.get(reason, False)
        if name in {"transientDelay", "hasTransientDelay"}:
            matched = self.first_match("transient", kind, reason, state)
            return matched is not None and matched.get("transient") is not False
        if name == "sortBatchWaiting":
            return "batch waiting" in state and policy.get("stockBatch") and reason == "haul_cargo_owner_unknown"
        if name == "dressingReview":
            return "dressing review" in state and kind == "wash_dressings"
        if name == "preservationReview":
            return "preservation review" in state and kind == "preserve"
        if name == "haulScanExhausted":
            return "haul exhausted" in state
        if name == "attemptsExhausted":
            return "attempt limit" in state
        if name in {"navigationFailure", "navigationRearmed"}:
            return (name == "navigationFailure" or "navigation rearmed" in state) and (
                self.first_match("navigation", None, reason, state) is not None
            )
        if name == "upkeepSupplyDelay":
            return self.first_match("upkeep", kind, reason, state) is not None
        if name == "longRetryBlocksAutomatic":
            matched = self.first_match("long", kind, reason, state)
            return (matched is not None and matched.get("lookup") == "longRetryReasons"
                    and self.long_rule(policy, reason).get("blocksAutoRetry", False))
        raise ValueError(f"retry state check {name!r} has no witness model")

    def matches(self, rule, kind, reason, state):
        policy = self.policy(kind)
        if "jobType" in rule and rule["jobType"] != kind:
            return False
        if "policy" in rule:
            field = policy.get(rule["policy"])
            if not field or ("policyValue" in rule and rule["policyValue"] != field):
                return False
        if "exact" in rule and not rule["exact"].get(reason):
            return False
        if "prefix" in rule and not reason.startswith(tuple(rule["prefix"])):
            return False
        if "contains" in rule and not any(needle in reason for needle in rule["contains"]):
            return False
        if "when" in rule and not self.guard(rule["when"], kind, policy, reason, state):
            return False
        return "lookup" not in rule or self.lookup(rule["lookup"], policy, reason, state)

    def first_match(self, phase, kind, reason, state):
        return next((row for row in self.by_phase[phase] if self.matches(row, kind, reason, state)), None)

    def rule_delay(self, rule, kind, reason):
        if rule is None:
            return None
        policy = self.policy(kind)
        lookup = rule.get("lookup")
        if lookup in {"earlyRetryByReason", "retryByReason"}:
            return policy[lookup][reason]
        if lookup == "defaultRetryMs":
            return policy[lookup]
        return rule.get("delayMs")

    def ordinary_verdict(self, kind, reason, previous_attempts, limits):
        # The ordinary fixture supplies an empty preparation target, no
        # outstanding review, an available radio and a preservation batch in
        # its load phase. Special receipt and recovery states have Lua rows.
        state = frozenset({"upkeep preparation"})
        transient = self.first_match("transient", kind, reason, state)
        transient_ms = self.rule_delay(transient, kind, reason)
        floor = 0
        if transient and transient.get("transient") is False:
            floor, transient_ms = transient_ms, None

        crowd = self.first_match("crowd", kind, reason, state)
        attempts = 0 if transient_ms is not None else previous_attempts + 1
        park_limit = limits["baseJobParkAfterFailures"]
        if crowd:
            attempts = previous_attempts
        elif self.first_match("forcePark", kind, reason, state):
            attempts = park_limit
        if attempts >= park_limit:
            state = state | {"attempt limit"}

        parked, automatic = False, False
        order_owned = self.first_match("order", kind, reason, state) is not None
        if not order_owned:
            parking = self.first_match("parked", kind, reason, state)
            parked = parking is not None and parking.get("park") == "now"
            auto_rule = self.first_match("automatic", kind, reason, state)
            if auto_rule:
                check = auto_rule.get("autoRetryCheck")
                if check is None:
                    automatic = auto_rule["autoRetry"]
                elif check in {"radioUpdateAvailable", "preserveCanRetry"}:
                    automatic = True
                else:
                    raise ValueError(f"retry automatic check {check!r} has no ordinary model")

        requested = self.first_match("requested", kind, reason, state)
        delay = max(1000, self.rule_delay(requested, kind, reason) or limits["baseJobRetryMs"])
        if crowd:
            # The ordinary rows start without any previous crowd blocks.
            delay = self.rule_delay(crowd, kind, reason)
        elif transient_ms is not None:
            delay = max(delay, transient_ms)
        elif parked and automatic:
            delay = max(delay, floor, limits["baseJobBlockedRetryMs"])
        else:
            cap = max(delay, limits["baseJobRetryMaxMs"])
            backoff = min(cap, delay * (2 ** min(attempts - 1, 16)))
            delay = max(floor, backoff)
        return attempts, int(delay), parked, automatic, None if order_owned else not parked or automatic

    def reason_domain(self, reasons):
        # Exact keys are present in the inventory. A fresh string at each
        # pattern boundary also witnesses the inputs for which no exact key
        # applies, including a combined prefix/substring condition.
        sample = " __retry_rule_witness__ "
        prefixes = {prefix for rule in self.rules for prefix in rule.get("prefix", [])}
        substrings = {needle for rule in self.rules for needle in rule.get("contains", [])}
        return sorted(set(reasons) | {"", sample}
                      | {prefix + sample for prefix in prefixes}
                      | {sample + needle + sample for needle in substrings}
                      | {prefix + sample + needle for prefix in prefixes for needle in substrings})

    def check_shadowing(self, reasons):
        samples = self.reason_domain(reasons)
        problems = []
        for rule in self.rules:
            winners = set()
            witnessed = False
            for phase in rule["phases"]:
                kinds = [None] if phase == "navigation" else list(self.policies)
                if "jobType" in rule:
                    kinds = [kind for kind in kinds if kind == rule["jobType"]]
                for kind, reason, state in product(kinds, rule.get("exact", samples), self.states):
                    if self.matches(rule, kind, reason, state):
                        winner = self.first_match(phase, kind, reason, state)
                        if winner is rule:
                            witnessed = True
                            break
                        winners.add(winner["id"])
                if witnessed:
                    break
            if not witnessed:
                if winners:
                    problems.append(f"fully shadowed retry rule {rule['id']!r} by {', '.join(sorted(winners))}")
                else:
                    problems.append(f"retry rule {rule['id']!r} has no matching witness")
        return problems


def retry_model(inventory, lua):
    ends = nesting(lua.tokens)
    rules = translated_retry_rules(lua, ends)
    opening = local_table(lua, "STORAGE_FULL_REASONS")
    storage = retry_value(lua, ends, (opening, ends[opening] + 1))
    for reason in storage:
        inventory.add(reason, CAMP_JOBS)
    for rule in rules:
        for reason in rule.get("exact", {}):
            inventory.add(reason, CAMP_JOBS)
        for mode in ("contains", "prefix"):
            for pattern in rule.get(mode, []):
                inventory.add_match(mode, pattern, CAMP_JOBS)

    model_fields = {
        "aliasOf", "orderFamily", "upkeepPreparation", "cancelWork", "stockBatch",
        "earlyRetryByReason", "retryByReason", "defaultRetryMs", "retryHook",
        "retryHookOwner", "longRetryReasons",
    }
    model_fields.update(rule["policy"] for rule in rules if "policy" in rule)
    policies = {}
    for kind, fields in registry_entries(lua).items():
        policies[kind] = {
            key: retry_value(lua, ends, span) for key, span in fields.items() if key in model_fields
        }
    return RuleWitnesses(rules, policies, storage)


def retry_limits(lua):
    defaults = table_fields(lua, ["local", "valueData"], "SCConfig valueData")
    ends = nesting(lua.tokens)
    return {key: retry_value(lua, ends, defaults[key]) for key in RETRY_LIMIT_KEYS}


def verify_golden_verdicts(path, model, reasons, limits):
    required = set(product(model.canonical_kinds(), reasons, HISTORY_ATTEMPTS))
    present, duplicates = set(), set()
    differences, mismatch_count = [], 0
    labels = ("attempts", "delay", "parked", "automatic rule",
              "summary parked", "summary automatic")
    positions = (0, 1, 2, 3, 6, 7)
    for line in path.read_text(encoding="utf-8").splitlines():
        key, separator, verdict = line.partition(" -> ")
        fields = tuple(key.split(" | "))
        if len(fields) != 3 or fields[2] not in HISTORY_ATTEMPTS:
            continue
        if not separator or not verdict:
            raise ValueError(f"retry golden has no verdict for {key}")
        if fields in present:
            duplicates.add(fields)
        present.add(fields)
        if fields not in required:
            continue
        recorded = verdict.split(" | ")
        if len(recorded) <= max(positions):
            raise ValueError(f"incomplete retry golden verdict for {key}")
        kind, reason, history = fields
        attempts, delay, parked, automatic, summary_auto = model.ordinary_verdict(
            kind, reason, HISTORY_ATTEMPTS[history], limits)
        expected = (attempts, delay, parked, automatic, parked, summary_auto)
        delta = []
        for label, position, value in zip(labels, positions, expected):
            rendered = "-" if value is None else str(value).lower()
            if recorded[position] != rendered:
                delta.append(f"{label} expected {rendered}, recorded {recorded[position]}")
        if delta:
            mismatch_count += 1
            if len(differences) < 10:
                differences.append(f"retry golden verdict mismatch for {key}: {'; '.join(delta)}")
    errors = differences
    if mismatch_count > len(differences):
        errors.append(f"{mismatch_count} ordinary retry golden verdicts differed in total")
    for label, rows in (("missing", required - present), ("stale", present - required),
                        ("duplicate", duplicates)):
        if rows:
            example = " | ".join(min(rows))
            errors.append(f"{len(rows)} {label} retry golden rows, including {example!r}")
    return errors


def collect(root):
    files = {file.relative_to(root).as_posix(): file for file in sorted(root.rglob("*.lua"))}

    def load(file):
        return LuaSource(files[file].read_text(encoding="utf-8-sig"))

    inventory = ReasonInventory()
    jobs = load(CAMP_JOBS)
    owners = collect_policy(inventory, jobs)
    model = retry_model(inventory, jobs)

    life = load(BASE_LIFE)
    collect_retry_functions(inventory, life, BASE_LIFE, (
        "BaseLife.navigationFailure", "BaseLife.jobAutoRetry", "BaseLife.jobParked",
        "BaseLife.blockJob", "transientJobDelay", "unavailableRadioJob",
        "operations.retryVerdict",
    ))

    animals = load(ANIMAL_WORK)
    collect_retry_functions(inventory, animals, ANIMAL_WORK, ("A.retryDelay",))
    # Farm work delegates its native animal actions to AnimalWork.
    owners.update(("AnimalWork", "BaseWork"))
    for owner in sorted(owners):
        matches = [file for file in files if Path(file).stem == f"SC{owner}"]
        if len(matches) != 1:
            raise ValueError(f"expected one job owner module SC{owner}.lua")
        file = matches[0]
        for reason in controller_false_returns(load(file), file):
            inventory.add(reason, file)
    return inventory.render(), model, retry_limits(load(CONFIG))


def fixture_text(reasons):
    return "\n".join([
        "-- SPDX-License-Identifier: MIT", "-- Generated by test_job_retry.py --update-inventory.",
        "SC_TEST_RETRY_REASONS = [[", *reasons, "]]", "",
    ])


def verify(expected, actual):
    errors = []
    for key in sorted(set(actual["reasons"]) - set(expected["reasons"])):
        errors.append(f"missing retry reason {key!r} from {', '.join(actual['reasons'][key])}")
    for key in sorted(set(expected["reasons"]) - set(actual["reasons"])):
        errors.append(f"stale retry reason {key!r}")
    for key in sorted(set(expected["reasons"]) & set(actual["reasons"])):
        if actual["reasons"][key] != expected["reasons"][key]:
            errors.append(f"source files changed for retry reason {key!r}")
    for mode in sorted(set(expected["matchers"]) | set(actual["matchers"])):
        before = expected["matchers"].get(mode, {})
        after = actual["matchers"].get(mode, {})
        for pattern in sorted(set(before) | set(after)):
            if before.get(pattern) != after.get(pattern):
                errors.append(f"changed retry {mode} matcher {pattern!r}")
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua-root", type=Path, default=LUA_ROOT)
    parser.add_argument("--inventory", type=Path, default=INVENTORY)
    parser.add_argument("--fixture", type=Path, default=LUA_FIXTURE)
    parser.add_argument("--golden", type=Path, default=GOLDEN)
    parser.add_argument("--update-inventory", action="store_true")
    args = parser.parse_args()
    try:
        actual, model, limits = collect(args.lua_root)
        fixture = fixture_text(actual["reasons"])
        if args.update_inventory:
            render = json.dumps(actual, indent=2, ensure_ascii=False) + "\n"
            args.inventory.write_text(render, encoding="utf-8", newline="\n")
            args.fixture.write_text(fixture, encoding="utf-8", newline="\n")
            errors = []
        else:
            expected = json.loads(args.inventory.read_text(encoding="utf-8"), object_pairs_hook=unique_object)
            errors = verify(expected, actual)
            if args.fixture.read_text(encoding="utf-8") != fixture:
                errors.append("retry reason fixture differs from the source inventory")
            errors.extend(model.check_shadowing(actual["reasons"]))
            errors.extend(verify_golden_verdicts(args.golden, model, actual["reasons"], limits))
    except (AttributeError, KeyError, OSError, TypeError, ValueError) as error:
        errors = [str(error)]
    if errors:
        for error in errors:
            print(error, file=sys.stderr)
        print("CAMP_JOB_RETRY_INVENTORY_FAIL", file=sys.stderr)
        return 1
    count = sum(len(patterns) for patterns in actual["matchers"].values())
    verdicts = 0 if args.update_inventory else len(model.canonical_kinds()) * len(actual["reasons"]) * len(HISTORY_ATTEMPTS)
    print(f"CAMP_JOB_RETRY_INVENTORY_PASS reasons={len(actual['reasons'])} matchers={count} "
          f"rules={len(model.rules)} verdicts={verdicts}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
