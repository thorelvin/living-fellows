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
    "baseJobRetryStepMs", "baseJobRetryMaxMs",
)
HISTORY_ATTEMPTS = {"first": 0, "sixth": 5, "seventh": 6}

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
    "chef_tool_missing:": "knife",
    "missing_supply:": "Base.ElectronicsScrap",
    "bodies_carry_items:": "3",
    "pyre_unsafe:": "area_unloaded",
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
        value = index + 3
        if value >= len(lua.tokens):
            continue
        reason = literal(lua, value)
        if reason is not None:
            yield reason
        # A terminal return can supply its own reason when the helper has none.
        elif (lua.words[value + 1:value + 2] == ["or"]
              and lua.words[value + 3:value + 5] == [",", "true"]):
            fallback = literal(lua, value + 2)
            if fallback is not None:
                yield fallback


def forwarded_blockers(lua, file):
    # Only these candidate selectors return (nil, reason, terminal). Elsewhere
    # the third result may instead mean that a survey is still in progress.
    if file in {"client/SCProduction.lua", "client/SCGatherWork.lua"}:
        for index in lua.find(["return", "nil", ","]):
            if lua.words[index + 4:index + 6] == [",", "true"]:
                yield literal(lua, index + 3)
    if file == "client/SCFloorSort.lua":
        # The pickup succeeds for a completed or absent visual. Its final
        # fallback is the only failure in this conditional return.
        for first, stop in function_ranges(lua, ["pickupVisual"]):
            for index in lua.find(["or"], first, stop):
                if lua.words[index + 2:index + 5] == [",", "status", "~="]:
                    yield literal(lua, index + 1)
    if file == "client/SCChefWork.lua":
        # Outdoor cooking forwards its third result as the terminal blocker.
        for first, stop in function_ranges(lua, ["prepareOutdoor"]):
            for index in lua.find(["return", "nil", ",", "false", ","], first, stop):
                pos = index + 5
                if lua.words[pos:pos + 4] == ["outcome", ".", "reason", "or"]:
                    pos += 4
                if lua.words[pos + 1:pos + 3] == [",", "true"]:
                    yield literal(lua, pos)
        for first, stop in function_ranges(lua, ["outdoorPlan"]):
            for index in lua.find(["return", "nil", ","], first, stop):
                pos = index + 3
                if lua.words[pos:pos + 2] == ["blocker", "or"]:
                    pos += 2
                # The three-result survey is still in progress.
                if lua.words[pos + 1:pos + 2] != [","]:
                    yield literal(lua, pos)
        for first, stop in function_ranges(lua, ["chooseRecipe"]):
            for index in lua.find(["..", "missingTool"], first, stop):
                prefix = literal(lua, index - 1)
                if prefix:
                    for assignment in lua.find(["missingTool", "="], first, stop):
                        yield prefix + field_literal(lua, (assignment + 2, assignment + 3))
    # Capacity rejection propagates from these two native starters to the
    # owner as a terminal blocker. Other native setup errors stay out.
    if file in {"client/SCFarmWork.lua", "client/SCVehicleUpkeep.lua"}:
        for index in lua.find(["return", "false", ","]):
            reason = literal(lua, index + 3)
            if reason and reason.endswith("_carry_capacity_low"):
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
        if any(lua.words[index] == "[" for index, _ in fields):
            # A single policy can mix named keys with ["grave-site_area_empty"].
            result = {}
            for key, (index, end) in zip(exact_table_keys(lua, fields), fields):
                if key in result:
                    raise ValueError(f"duplicate retry field {key}")
                value = index + (4 if lua.words[index] == "[" else 2)
                result[key] = retry_value(lua, ends, (value, end))
            return result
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
        "upkeep preparation", "animal override", "dressing review", "preservation review",
        "addon kind",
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
        if name == "addonKind":
            return "addon kind" in state
        if name == "dressingReview":
            return "dressing review" in state and kind == "wash_dressings"
        if name == "preservationReview":
            return "preservation review" in state and kind == "preserve"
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
        waiting = self.first_match("waiting", kind, reason, state)
        crowd = self.first_match("crowd", kind, reason, state)
        attempts = previous_attempts
        if waiting:
            delay = self.rule_delay(waiting, kind, reason)
        elif crowd:
            delay = self.rule_delay(crowd, kind, reason)
        else:
            step, cap = limits["baseJobRetryStepMs"], limits["baseJobRetryMaxMs"]
            attempts = min((cap + step - 1) // step, attempts + 1)
            delay = min(cap, step * attempts)
        return attempts, int(delay), False, True, True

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
        "assignedRole", "chefOnlyUnlessCleanup",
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
    if limits != {"baseJobRetryStepMs": 60000, "baseJobRetryMaxMs": 600000}:
        raise ValueError("camp retries must step by one minute and cap at ten minutes")
    for phase, delay in (("waiting", 60000), ("crowd", 2000)):
        rules = model.by_phase[phase]
        if not rules or any(rule.get("delayMs") != delay for rule in rules):
            raise ValueError(f"camp {phase} rules must use {delay} ms")
    required = set(product(model.canonical_kinds(), reasons, HISTORY_ATTEMPTS))
    present, duplicates = set(), set()
    differences, mismatch_count = [], 0
    labels = ("attempts", "delay", "parked", "automatic rule", "early claim", "due claim",
              "summary parked", "summary automatic", "remaining time", "retry accepted",
              "retry state", "early priority", "due priority", "haul scans", "blocker", "animal override")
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
        if len(recorded) != len(labels):
            raise ValueError(f"wrong field count in retry golden verdict for {key}")
        kind, reason, history = fields
        attempts, delay, parked, automatic, summary_auto = model.ordinary_verdict(
            kind, reason, HISTORY_ATTEMPTS[history], limits)
        # The fixture's assigned generalist can claim any job through its
        # explicit filter. The ordinary priority pass still checks the role.
        policy = model.policy(kind)
        priority = not policy.get("chefOnlyUnlessCleanup") and policy.get("assignedRole") in (None, "generalist")
        state = "running" if policy.get("orderFamily") else "pending"
        expected = (attempts, delay, parked, automatic, False, True, parked, summary_auto,
                    delay, True, state, False, priority, int(reason == "haul_scan_changed"), reason, None)
        delta = []
        for position, (label, value) in enumerate(zip(labels, expected)):
            rendered = "-" if value is None else str(value).lower() if isinstance(value, bool) else str(value)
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
    ))

    animals = load(ANIMAL_WORK)
    collect_retry_functions(inventory, animals, ANIMAL_WORK, ("A.retryDelay",))
    # These controllers delegate parts of the update to separate owners.
    owners.update(("AnimalWork", "AnimalShearing", "ManureWork", "FarmStorage", "BaseWork",
                   "MedicalVisits", "WorkTransport", "BaseFuel",
                   "PreserveJar", "PreserveRack", "ChefHeat"))
    for owner in sorted(owners):
        matches = [file for file in files if Path(file).stem == f"SC{owner}"]
        if len(matches) != 1:
            raise ValueError(f"expected one job owner module SC{owner}.lua")
        file = matches[0]
        lua = load(file)
        for reason in controller_false_returns(lua, file):
            inventory.add(reason, file)
        for reason in forwarded_blockers(lua, file):
            inventory.add(reason, file)
        for call in (["blockOrder", "(", "order", ","],
                     ["fail", "(", "actor", ",", "job", ","],
                     ["pauseAfterFailure", "(", "actor", ",", "job", ","]):
            for index in lua.find(call):
                first = index + len(call)
                # Include conditional values and fallbacks, excluding strings
                # used solely in a comparison (e.g. burial-body_area_empty).
                candidates = [first]
                if call[0] == "blockOrder":
                    for pos in range(first, len(lua.words)):
                        if lua.words[pos] in {")", ",", "("}:
                            break
                        if lua.words[pos] in {"and", "or"}:
                            candidates.append(pos + 1)
                for pos in candidates:
                    value = literal(lua, pos)
                    if value and not (pos != first and lua.words[pos + 1] == ".."):
                        inventory.add(value, file)
                        if value in PREFIX_EXAMPLES:
                            inventory.add(value + PREFIX_EXAMPLES[value], file)
    # These producer suffixes include a zone key or an action/result name.
    for reason in ("tree_area_empty", "tree_candidates_exhausted", "grave-site_area_empty",
                   "grave-site_candidates_exhausted", "burial-body_candidates_exhausted",
                   "production_order_paused", "production_order_cancelled"):
        inventory.add(reason, "client/SCProduction.lua")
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
