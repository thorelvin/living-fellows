# SPDX-License-Identifier: MIT
"""Check that the declared Folk contract covers the frozen stock definitions and reaches."""

from __future__ import annotations

import argparse
from collections import defaultdict
from pathlib import Path

from custody_registrations import named_fields, nesting, tokenize

ROOT = Path(__file__).resolve().parents[2]
LUA = ROOT / "LivingFellows/42/media/lua/client"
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


def owner_members(section, declarations, tokens, ends):
    return {
        owner + "." + member
        for owner, (start, _) in declarations[section].items()
        for member in named_fields(tokens, ends, start)
    }


def story_rules(owners):
    # M0 records storyRules table exports. The individual policy entries
    # are declared inside those stock modules.
    fields = set()
    for owner in owners:
        path = LUA / f"SC{owner}.lua"
        tokens = list(tokenize(path.read_text(encoding="utf-8")))
        words = [token.text for token in tokens]
        ends = nesting(tokens)
        for index, word in enumerate(words):
            if word == "." and words[index + 1:index + 4] == ["storyRules", "=", "{"]:
                fields.update(named_fields(tokens, ends, index + 3))
    return fields


def verify(path, golden):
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
    exact("definition-owner reaches", owner_members("ownerCallbacks", declarations, tokens, ends),
          {f"{owner}.{member}" for owner in authors
           for member in expected_reaches[owner]})
    auxiliary = {f"{owner}.{member}" for owner, members in expected_reaches.items()
                 if owner not in authors and owner != "<definition owner>" for member in members}
    exact("auxiliary reaches", owner_members("auxiliary", declarations, tokens, ends), auxiliary)
    # Matching the recorded structural name separately keeps it out of the
    # callable behaviour whitelist.
    export_start = next(index + 2 for index, token in enumerate(tokens)
                        if token.text == "exports" and tokens[index + 1].text == "=")
    exact("owner exports", set(named_fields(tokens, ends, export_start)), expected_exports)
    stock_rules = {row[2] for row in rows if row[0] == "definition" and row[5]}
    exact("story policy fields and hooks", set(declarations["storyRules"]), story_rules(stock_rules))
    print(f"FOLK_DESCRIPTOR_SOURCE_PASS fields={len(expected_fields)} "
          f"callbacks={len(declarations['callbacks'])} auxiliary={len(auxiliary)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--contract", type=Path, default=LUA / "SCOddballContract.lua")
    parser.add_argument("--golden", type=Path, default=GOLDEN)
    args = parser.parse_args()
    try:
        verify(args.contract, args.golden)
    except (OSError, KeyError, StopIteration, ValueError) as error:
        print(f"FOLK_DESCRIPTOR_SOURCE_FAIL {error}")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
