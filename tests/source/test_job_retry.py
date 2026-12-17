# SPDX-License-Identifier: MIT
"""Inventory the literal reasons and pattern matches used by camp job retries."""

from __future__ import annotations

import argparse
from collections import defaultdict
import json
from pathlib import Path
import re
import sys

from custody_registrations import members, named_fields, nesting
from test_job_types import LuaSource, registry_entries, table_fields, unique_object


PROJECT = Path(__file__).resolve().parents[2]
LUA_ROOT = PROJECT / "LivingFellows/42/media/lua"
INVENTORY = Path(__file__).with_name("job_retry_reasons.json")
LUA_FIXTURE = PROJECT / "tests/gameplay/camp_job_retry_reasons.txt"
BASE_LIFE = "client/SCBaseLife.lua"
CAMP_JOBS = "shared/SCCampJobs.lua"
ANIMAL_WORK = "client/SCAnimalWork.lua"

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
    kinds = table_fields(lua, ["Jobs", ".", "UPDATE_KINDS"], "SCCampJobs UPDATE_KINDS")
    for first, _ in kinds.values():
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


def collect(root):
    files = {file.relative_to(root).as_posix(): file for file in sorted(root.rglob("*.lua"))}

    def load(file):
        return LuaSource(files[file].read_text(encoding="utf-8-sig"))

    inventory = ReasonInventory()
    owners = collect_policy(inventory, load(CAMP_JOBS))

    life = load(BASE_LIFE)
    ends = nesting(life.tokens)
    for table in ("AUTO_RETRY_BLOCKERS", "UPKEEP_SUPPLY_BLOCKERS"):
        for reason in exact_table_keys(life, members(life.tokens, ends, local_table(life, table))):
            inventory.add(reason, BASE_LIFE)
    for span in members(life.tokens, ends, local_table(life, "AUTO_RETRY_UNCERTAIN_MARKERS")):
        inventory.add_match("contains", field_literal(life, span), BASE_LIFE)
    collect_retry_functions(inventory, life, BASE_LIFE, (
        "BaseLife.navigationFailure", "BaseLife.jobAutoRetry", "BaseLife.jobParked",
        "BaseLife.blockJob", "transientJobDelay", "unavailableRadioJob",
        "operations.retryAutomatic", "operations.retryVerdict",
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
        for reason in false_returns(load(file)):
            inventory.add(reason, file)
    return inventory.render()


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
    parser.add_argument("--update-inventory", action="store_true")
    args = parser.parse_args()
    try:
        actual = collect(args.lua_root)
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
    except (AttributeError, KeyError, OSError, TypeError, ValueError) as error:
        errors = [str(error)]
    if errors:
        for error in errors:
            print(error, file=sys.stderr)
        print("CAMP_JOB_RETRY_INVENTORY_FAIL", file=sys.stderr)
        return 1
    count = sum(len(patterns) for patterns in actual["matchers"].values())
    print(f"CAMP_JOB_RETRY_INVENTORY_PASS reasons={len(actual['reasons'])} matchers={count}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
