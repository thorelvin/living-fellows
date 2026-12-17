# SPDX-License-Identifier: MIT
"""Require runtime observations for the decision delegates' literal outcomes."""

from __future__ import annotations

import argparse
from collections import defaultdict
from pathlib import Path
import re

from custody_registrations import nesting, skip_function
from test_job_types import LuaSource
from test_kahlua_headroom import BLOCK_END, LuaScopes

PROJECT = Path(__file__).resolve().parents[2]
SCENARIOS = PROJECT / "tests/gameplay"
SOURCE = PROJECT / "LivingFellows/42/media/lua/client/SCDecision.lua"
EXCEPTIONS = SCENARIOS / "decision_delegate_reason_exceptions.txt"

DRIVERS = {
    "doFollow": "follow",
    "enforceVehicleExitPolicy": "follow",
    "holdOwnedActivityOrPacing": "hold",
    "holdDecisionOwner": "hold",
    "doTactical": "tactical",
    "doWork": "work",
}
NAMESPACES = {"Follow": "follow", "OwnedActivity": "hold", "Tactical": "tactical", "Work": "work"}
REASON_ARGS = {
    "cancel": 1,
    "cancelPacing": 1,
    "cancelTransaction": 1,
    "failTransaction": 1,
    "interruptOwnedActivity": 1,
    "pause": 2,
    "cancelWork": 2,
    "finishWork": 3,
    "requestVehicleExit": (5, 6),
    "exitWhenStopped": (5, 6),
}
COMPARE = {"==", "~=", "<", "<=", ">", ">="}
OBSERVED_STRING = re.compile(r'"([^"\\]+)"')


def delegate_regions(lua, ends):
    for index, word in enumerate(lua.words):
        if word == "function" and lua.tokens[index + 1].kind == "name":
            name = lua.words[index + 1]
            family = NAMESPACES.get(name) if lua.words[index + 2] == "." else DRIVERS.get(name)
            if family:
                yield family, index, skip_function(lua.tokens, index)
        if word in {"DECISION_OWNERS", "NATIVE_WORK_POLLS"} and lua.words[index + 1:index + 3] == ["=", "{"]:
            yield "hold", index + 2, ends[index + 2] + 1


def argument_spans(lua, ends, opening):
    first, index = opening + 1, opening + 1
    while index < ends[opening]:
        word = lua.words[index]
        if word == ",":
            yield first, index
            first, index = index + 1, index + 1
        elif index in ends:
            index = ends[index] + 1
        elif word == "function":
            index = skip_function(lua.tokens, index)
        else:
            index += 1
    if first < ends[opening]:
        yield first, ends[opening]


def outcome_literals(lua, ends, first, limit):
    """Read literal alternatives, skipping option tables and call arguments."""
    index = first
    while index < limit:
        token = lua.tokens[index]
        previous, following = lua.words[index - 1], lua.words[index + 1]
        if token.kind == "string" and previous not in COMPARE and following not in COMPARE:
            yield token.text[1:-1], lua.location(index)
        elif index in ends:
            grouped = token.text == "(" and (
                index == first or previous in {",", "=", "(", "and", "or", "return"}
            )
            if grouped:
                yield from outcome_literals(lua, ends, index + 1, ends[index])
            index = ends[index]
        index += 1


def reason_spans(lua, ends, parser, first, stop):
    for index in range(first, stop):
        word = lua.words[index]
        if word == "return":
            parser.index = index + 1
            if parser.peek() not in BLOCK_END | {";"}:
                parser.expressions()
                yield index + 1, parser.index
        elif word in REASON_ARGS and lua.words[index + 1] == "(":
            positions = REASON_ARGS[word]
            if isinstance(positions, int):
                positions = (positions,)
            for number, span in enumerate(argument_spans(lua, ends, index + 1)):
                if number in positions:
                    yield span
        elif word in {"intent", "failedIntent", "why", "interruptReason", "cancelReason"}:
            if lua.words[index + 1] == "=":
                start = index + 2
            elif word == "intent" and lua.words[index + 1:index + 6] == [",", "state", ".", "lastHandledAt", "="]:
                start = index + 6
            else:
                continue
            parser.index = start
            parser.expression()
            yield start, parser.index
        elif word == "checkedUnless" and lua.words[index + 1] == "(":
            spans = list(argument_spans(lua, ends, index + 1))
            if any(lua.words[a:b][-2:] == [".", "cancel"] for a, b in spans):
                yield spans[-1]


def collected_reasons(source):
    lua = LuaSource(source)
    ends = nesting(lua.tokens)
    parser = LuaScopes(source)
    if len(parser.tokens) != len(lua.tokens) + 1:
        raise ValueError("delegate coverage requires aligned Lua token streams")
    found = defaultdict(dict)
    for family, first, stop in delegate_regions(lua, ends):
        for begin, end in reason_spans(lua, ends, parser, first, stop):
            for reason, line in outcome_literals(lua, ends, begin, end):
                found[family][reason] = line
    return found


def recorded_reasons(golden):
    actual = defaultdict(set)
    for line in golden.splitlines():
        if not line or line.startswith("#"):
            continue
        case, delimiter, body = line.partition(" | ")
        if not delimiter or "/" not in case:
            raise ValueError(f"invalid delegate row: {line[:80]}")
        family = case.split("/", 1)[0]
        if family == "exit":
            family = "follow"
        actual[family].update(OBSERVED_STRING.findall(body))
    return actual


def read_exceptions(path):
    removed = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line or line.startswith("#"):
            continue
        key, explanation = (value.strip() for value in line.split("|", 1))
        family, reason = key.split("/", 1)
        if not explanation or (family, reason) in removed:
            raise ValueError(f"invalid delegate reason exception: {line}")
        removed[family, reason] = explanation
    return removed


def verify(source, golden, exceptions):
    expected = collected_reasons(source)
    recorded = recorded_reasons(golden)
    missing, unused = [], exceptions.copy()
    for family, reasons in expected.items():
        for reason, line in sorted(reasons.items()):
            if (family, reason) in exceptions:
                unused.pop((family, reason), None)
                continue
            seen = recorded.get(family, set())
            if reason not in seen and not (reason.endswith(":") and any(s.startswith(reason) for s in seen)):
                missing.append(f"{family}: SCDecision.lua:{line}: {reason!r}")
        count = len(reasons) - sum(group == family for group, _ in exceptions)
        print(f"delegate {family}: {count} required reasons")
    if unused:
        missing.extend(f"unused delegate reason exception: {family}/{reason}" for family, reason in unused)
    if set(expected) != set(NAMESPACES.values()) or set(recorded) != set(expected):
        missing.append(f"delegate families differ: source={sorted(expected)}, golden={sorted(recorded)}")
    if missing:
        raise ValueError("missing delegate observations or invalid exceptions:\n" + "\n".join(missing))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--source", type=Path, default=SOURCE)
    ap.add_argument("--golden", type=Path, default=SCENARIOS / "decision_delegates.golden.txt")
    ap.add_argument("--exceptions", type=Path, default=EXCEPTIONS)
    args = ap.parse_args()
    try:
        verify(args.source.read_text(encoding="utf-8-sig"),
               args.golden.read_text(encoding="utf-8-sig"), read_exceptions(args.exceptions))
    except (OSError, ValueError) as error:
        print(f"DECISION_DELEGATE_REASONS_FAIL {error}")
        return 1
    print("DECISION_DELEGATE_REASONS_PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
