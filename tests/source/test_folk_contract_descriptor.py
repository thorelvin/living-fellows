# SPDX-License-Identifier: MIT
"""Check that the declared Folk contract covers the frozen stock definitions and reaches."""

from __future__ import annotations

import argparse
from collections import defaultdict
from pathlib import Path

from custody_registrations import named_fields, nesting, tokenize
from test_folk_contract import AUTHORED_OWNER, STORY_RULES, observe

ROOT = Path(__file__).resolve().parents[2]
LUA = ROOT / "LivingFellows/42/media/lua"
GOLDEN = ROOT / "tests/gameplay/folk_contract.golden.txt"


def tables(path):
    tokens = list(tokenize(path.read_text(encoding="utf-8")))
    words = [token.text for token in tokens]
    ends = nesting(tokens)
    return {
        words[index + 1]: named_fields(tokens, ends, index + 3)
        for index, word in enumerate(words)
        if word == "local" and words[index + 2:index + 4] == ["=", "{"]
    }, tokens, ends


def exact(label, actual, expected):
    if actual != expected:
        missing = ", ".join(sorted(expected - actual))
        extra = ", ".join(sorted(actual - expected))
        raise ValueError(f"{label}: missing [{missing}]; extra [{extra}]")


def owner_entries(section, declarations, tokens, ends):
    return {
        owner + "." + member: tokens[value].text
        for owner, (start, _) in declarations[section].items()
        for member, (value, _) in named_fields(tokens, ends, start).items()
    }


def story_rules(owners, lua):
    # M0 records storyRules table exports. The individual policy entries
    # are declared inside those stock modules.
    fields = set()
    for owner in owners:
        path = lua / "client" / f"SC{owner}.lua"
        tokens = list(tokenize(path.read_text(encoding="utf-8")))
        words = [token.text for token in tokens]
        ends = nesting(tokens)
        for index, word in enumerate(words):
            if word == "." and words[index + 1:index + 4] == ["storyRules", "=", "{"]:
                fields.update(named_fields(tokens, ends, index + 3))
    return fields


def owner_exports(tokens, ends):
    start = next(index + 2 for index, token in enumerate(tokens)
                 if token.text == "exports" and tokens[index + 1].text == "=")
    return set(named_fields(tokens, ends, start))


def verify_live(path, lua):
    declarations, tokens, ends = tables(path)
    sections = {
        section: owner_entries(section, declarations, tokens, ends)
        for section in ("ownerCallbacks", "auxiliary")
    }
    callbacks = set(declarations["callbacks"])
    exports = owner_exports(tokens, ends)
    rules = declarations["storyRules"]
    rule_hooks = {name for name, (start, _) in rules.items()
                  if tokens[start].text == "hook"}
    rows = [row.split("|") for row in observe(lua, check_contract=True)]
    authors = {row[2] for row in rows if row[0] == "definition"}
    checked = 0
    missing = []
    for _, owner, member, caller, route in (row for row in rows if row[0] == "reach"):
        checked += 1
        if owner == AUTHORED_OWNER:
            allowed = member in callbacks or (route == "member" and member in exports)
        elif owner == STORY_RULES:
            allowed = member in (rules if route == "member" else rule_hooks)
        else:
            section = "ownerCallbacks" if owner in authors else "auxiliary"
            descriptor = sections[section].get(f"{owner}.{member}")
            allowed = descriptor is not None and (route != "call" or descriptor == "hook")
        if not allowed:
            missing.append(f"{caller}: {owner}.{member} used through {route}")
    if missing:
        raise ValueError("undeclared live Folk reaches:\n" + "\n".join(missing))
    print(f"FOLK_LIVE_CONTRACT_PASS reaches={checked}")


def verify(path, golden, lua):
    rows = [line.split("|") for line in golden.read_text(encoding="utf-8").splitlines()]
    authors = {row[2] for row in rows if row[0] == "definition"}
    expected_fields = {field for row in rows if row[0] == "definition"
                       for field in row[3].split(",")}
    expected_exports = {field for row in rows if row[0] == "definition"
                        for field in row[5].split(",") if field}
    expected_reaches = defaultdict(set)
    for row in rows:
        if row[0] == "reach":
            expected_reaches[row[1]].add(row[2])
    declarations, tokens, ends = tables(path)

    exact("definition fields", set(declarations["definition"]), expected_fields)
    exact("callback names", set(declarations["callbacks"]),
          expected_reaches["<definition owner>"] - expected_exports)
    # A concrete owner may call a callback name that also exists in the
    # generic path. Its applicable signature is still documented per owner.
    exact("definition-owner reaches", set(owner_entries("ownerCallbacks", declarations, tokens, ends)),
          {f"{owner}.{member}" for owner in authors
           for member in expected_reaches[owner]})
    auxiliary = {f"{owner}.{member}" for owner, members in expected_reaches.items()
                 if owner not in authors and owner != "<definition owner>" for member in members}
    exact("auxiliary reaches", set(owner_entries("auxiliary", declarations, tokens, ends)), auxiliary)
    # Matching the recorded structural name separately keeps it out of the
    # callable behaviour whitelist.
    exact("owner exports", owner_exports(tokens, ends), expected_exports)
    stock_rules = {row[2] for row in rows if row[0] == "definition" and row[5]}
    exact("story policy fields and hooks", set(declarations["storyRules"]), story_rules(stock_rules, lua))
    print(f"FOLK_DESCRIPTOR_SOURCE_PASS fields={len(expected_fields)} "
          f"callbacks={len(declarations['callbacks'])} auxiliary={len(auxiliary)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua", type=Path, default=LUA)
    parser.add_argument("--contract", type=Path, default=LUA / "client/SCOddballContract.lua")
    parser.add_argument("--golden", type=Path, default=GOLDEN)
    args = parser.parse_args()
    try:
        verify_live(args.contract, args.lua)
        verify(args.contract, args.golden, args.lua)
    except (OSError, KeyError, StopIteration, ValueError) as error:
        print(f"FOLK_DESCRIPTOR_SOURCE_FAIL {error}")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
