# SPDX-License-Identifier: MIT
"""Guard expedition car states, field ownership, and the outside literal ceiling."""

from __future__ import annotations

import argparse
from collections import Counter, defaultdict
import hashlib
from pathlib import Path
import re

from test_config_contract import lua_string
from test_expedition_kinds import TripTypes
from test_kahlua_headroom import KEYWORDS, LUA_ROOT, LuaScopes


CAR_FILE = "SCExpeditionCar.lua"
CEILING = Path(__file__).with_name("expedition_car_literal_reads.txt")
CEILING_SHA256 = "98594a6b4c5940b2bb33236eaf08bfd9e67c5db915561681eb3c340ec0dd4d17"
HEADER = "file\tfunction\toperator\tstate\tcount"
STATE_METHODS = {"copyDescriptor", "restoreDescriptor", "exportDescriptor", "fieldDescriptor"}
SCOUT_NAMES = {"scout", "savedScout", "itinerary"}
STATE_FIELDS = {"state", "resumeState", "radioResumeState"}
CAR_RECEIVERS = {"trip", "car", "vehicle", "value", "result"}
TRIP_PARAMETERS = {
    ("SCExpedition.lua", "Restore.phaseAfterCar", "vehicle"),
    ("SCExpedition.lua", "Restore.installCar", "car"),
}


def field_list(scan, opening):
    """Return the outer fields in a Lua table, leaving nested expressions intact."""
    if scan.words[opening] != "{":
        raise ValueError("expected a literal table")
    first = opening + 1
    index = first
    stop = scan.ends[opening]
    while index < stop:
        if scan.words[index] in {",", ";"}:
            if first < index:
                yield first, index
            first = index + 1
        index = scan.ends.get(index, index) + 1
    if first < stop:
        yield first, stop


def named_fields(scan, opening):
    fields = {}
    for start, stop in field_list(scan, opening):
        words = scan.words[start:stop]
        if len(words) >= 3 and words[1] == "=":
            key, value = words[0], start + 2
        elif len(words) >= 5 and words[0] == "[" and words[2:4] == ["]", "="]:
            key, value = lua_string(scan.raw[start + 1]), start + 4
        else:
            continue
        if key is not None:
            fields[key] = value, stop
    return fields


def declared_table(scan, name):
    anchors = [
        index + 4 for index in range(len(scan.words))
        if scan.words[index:index + 5] == ["States", ".", name, "=", "{"]
    ]
    if len(anchors) != 1:
        raise ValueError(f"expected exactly one States.{name} table")
    return anchors[0]


def string_list(scan, opening, label):
    result = set()
    for start, stop in field_list(scan, opening):
        value = lua_string(scan.raw[start]) if stop == start + 1 else None
        if not value or value in result:
            raise ValueError(f"{label}: missing or duplicate string field {value!r}")
        result.add(value)
    return result


def state_contract(scan):
    rows = {}
    for start, stop in field_list(scan, declared_table(scan, "rows")):
        if scan.words[start] != "{" or scan.ends.get(start) != stop - 1:
            raise ValueError("States.rows entries must be literal tables")
        row = named_fields(scan, start)
        if "id" not in row or "next" not in row:
            raise ValueError("car state row must declare an id and next states")
        value, end = row["id"]
        state = lua_string(scan.raw[value]) if end == value + 1 else None
        if not state or state in rows:
            raise ValueError(f"missing or duplicate car state {state!r}")
        value, end = row["next"]
        if scan.ends.get(value) != end - 1:
            raise ValueError(f"States.rows {state}: next must be a literal list")
        rows[state] = string_list(scan, value, f"States.rows {state} next")
    if not rows:
        raise ValueError("States.rows is empty")
    for state, destinations in rows.items():
        if destinations - rows.keys():
            raise ValueError(f"undeclared next state for {state}: {', '.join(sorted(destinations - rows.keys()))}")
    saved = string_list(scan, declared_table(scan, "savedFields"), "saved trip fields")
    runtime = string_list(scan, declared_table(scan, "runtimeFields"), "runtime trip fields")
    if saved & runtime:
        raise ValueError(f"trip fields declared twice: {', '.join(sorted(saved & runtime))}")
    if "state" not in saved:
        raise ValueError("state must be a saved trip field")
    return rows, saved | runtime


class CarScan(TripTypes):
    """Use the same lexical scopes as the source/headroom checks to follow local aliases."""

    def __init__(self, source, filename):
        super().__init__(source, filename)
        self.writes = []
        self.tables = []

    def seed(self, name, owner):
        if name in SCOUT_NAMES:
            return "scout"
        if name == "trip" or (self.filename, owner, name) in TRIP_PARAMETERS:
            return "trip"
        if self.filename == CAR_FILE:
            if name in {"context", "ctx"} and (owner.startswith("Pulse.") or owner == "pulse"):
                return "context"
            if (name == "value" and owner in {"Car.copyDescriptor", "Car.exportDescriptor"}
                    or name == "result" and owner in {"Car.copyDescriptor", "Car.restoreDescriptor"}):
                return "trip"
            if name == "States":
                return "policy"
        return None

    def member_kind(self, fields, start):
        if not fields:
            return None
        owner = self.owners[start]
        kind = self.references.get(start) or self.seed(fields[0], owner)
        for index, member in enumerate(fields[1:], 1):
            previous = fields[index - 1]
            if member == "scout":
                kind = "scout"
            elif kind == "scout" and member == "vehicle" or kind == "context" and member == "trip":
                kind = "trip"
            elif member in STATE_FIELDS and (kind == "trip" or self.filename == CAR_FILE
                    and index == 1 and previous in CAR_RECEIVERS):
                kind = "state"
            elif member == "ExpeditionCar":
                kind = "carPolicy"
            elif member == "States" and (kind == "carPolicy" or previous in {"Car", "ExpeditionCar"}):
                kind = "policy"
            elif kind == "policy" and member == "set":
                kind = "setter"
            else:
                kind = None
        return kind

    def static_value(self, start, stop):
        if start >= stop:
            return None
        while self.words[start] == "(" and self.ends.get(start) == stop - 1:
            start, stop = start + 1, stop - 1
        if stop == start + 1 and (literal := lua_string(self.raw[start])) is not None:
            return ("literal", literal)
        fields, following = self.path(start)
        if self.raw[start].kind == "name" and following == stop:
            return self.member_kind(fields, start)
        # A guard or nil fallback carries the type of its value arm.
        index = start
        operands = []
        while index < stop:
            if self.words[index] in {"and", "or"}:
                operands.append((start, index))
                start = index + 1
            index = self.ends.get(index, index) + 1
        if operands:
            operands.append((start, stop))
            for first, end in reversed(operands):
                if value := self.static_value(first, end):
                    return value
            return None
        fields, following, opening = self.call(start)
        if opening is not None and following == stop:
            name = fields[-1]
            if (name == "activeWoodCar" or name in STATE_METHODS
                    and len(fields) > 1 and fields[-2] in {"Car", "ExpeditionCar"}):
                return "trip"
        return None

    def statement(self):
        if self.peek() in KEYWORDS or self.peek() == ";":
            return super().statement()
        targets = []
        while True:
            start = self.index
            self.prefix()
            targets.append((start, self.index))
            if not self.accept(","):
                break
        if len(targets) == 1 and self.peek() != "=":
            return
        self.expect("=")
        values = []
        while True:
            start = self.index
            self.expression()
            values.append((start, self.index))
            if not self.accept(","):
                break
        for position, (start, stop) in enumerate(targets):
            rhs = values[position] if position < len(values) else None
            if stop == start + 1:
                binding = self.binding(self.words[start])
                if binding is not None and rhs and (kind := self.static_value(*rhs)):
                    self.values[binding] = kind
                continue
            self.record_write(start, stop, rhs)

    def record_write(self, start, stop, rhs):
        fields, following = self.path(start)
        if following < stop and self.words[following] == "[":
            fields.append("<dynamic>")
        owners = [(self.member_kind(fields[:index], start), field)
                  for index, field in enumerate(fields[1:], 1)]
        receiver, field = next(((owner, key) for owner, key in reversed(owners)
                                if owner in {"trip", "context"}), (None, None))
        if (receiver is None and self.filename == CAR_FILE and len(fields) == 2
                and fields[0] in CAR_RECEIVERS and fields[1] == "state"):
            receiver, field = "trip", "state"
        if receiver in {"trip", "context"}:
            assigned_nil = rhs is not None and self.words[rhs[0]:rhs[1]] == ["nil"]
            self.writes.append((self.owners[start], self.tokens[start][1], receiver, field, assigned_nil))

    def constructor(self):
        self.tables.append((self.current.identity, self.index))
        super().constructor()

    def literal_comparisons(self):
        for first, pivot, second, stop in self.comparisons:
            left = self.static_value(first, pivot)
            right = self.static_value(second, stop)
            if right == "state":
                left, right = right, left
            if left == "state" and isinstance(right, tuple) and right[0] == "literal":
                yield (self.owners[pivot], self.tokens[pivot][1], self.words[pivot], right[1])

    def state_setters(self):
        for index, token in enumerate(self.raw):
            if token.kind != "name" or index and self.words[index - 1] in {".", ":", "function"}:
                continue
            fields, end = self.path(index)
            if self.words[end:end + 1] != ["("]:
                continue
            if self.member_kind(fields, index) != "setter":
                continue
            arguments = list(self.arguments_at(end))
            if len(arguments) >= 2:
                first, stop = arguments[1]
                literal = lua_string(self.raw[first]) if stop == first + 1 else None
                yield (self.owners[index], self.tokens[index][1], literal)

    def raw_writes(self):
        for index, word in enumerate(self.words):
            if word != "rawset" or self.words[index + 1:index + 2] != ["("]:
                continue
            arguments = list(self.arguments_at(index + 1))
            if len(arguments) != 3:
                continue
            receiver = self.static_value(*arguments[0])
            if receiver in {"trip", "context"}:
                start, stop = arguments[1]
                member = lua_string(self.raw[start]) if stop == start + 1 else None
                start, stop = arguments[2]
                assigned_nil = self.words[start:stop] == ["nil"]
                yield (self.owners[index], self.tokens[index][1], receiver, member or "<dynamic>", assigned_nil)


def render(counts):
    rows = [HEADER]
    rows.extend("\t".join((*key, str(counts[key]))) for key in sorted(counts))
    return "\n".join(rows) + "\n"


def read_ceiling(file):
    data = file.read_bytes()
    if hashlib.sha256(data).hexdigest() != CEILING_SHA256:
        raise ValueError(f"{file.name}: SHA-256 differs from the pinned literal-read ceiling")
    header, *rows = data.decode("utf-8").splitlines()
    if header != HEADER:
        raise ValueError(f"{file.name}: unrecognized literal-read ceiling header")
    counts = Counter()
    for row in rows:
        name, owner, operator, state, count = row.split("\t")
        key = (name, owner, operator, state)
        if key in counts or not count.isdecimal() or int(count) < 1:
            raise ValueError(f"{file.name}: invalid ceiling row {row!r}")
        counts[key] = int(count)
    return counts


def scan_project(root, declarations=True):
    raw_reads = defaultdict(list)
    errors = []
    context_fields, context_cleared = set(), set()
    canonical_writes = 0
    files = 0
    car_file = root / "client" / CAR_FILE
    car = CarScan(car_file.read_text(encoding="utf-8-sig"), CAR_FILE)
    states, trip_fields = state_contract(car) if declarations else ({}, set())
    for file in sorted(root.rglob("*.lua")):
        inside = file == car_file
        name = file.relative_to(root).as_posix()
        source = file.read_text(encoding="utf-8-sig")
        if not inside and ("state" not in source or not re.search(r"vehicle|car|trip", source, re.I)):
            continue
        scan = car if inside else CarScan(source, file.name)
        scan.parse()
        files += 1
        for owner, line, receiver, field, assigned_nil in (*scan.writes, *scan.raw_writes()):
            location = f"{name}:{line} {owner}"
            if receiver == "context":
                if field == "<dynamic>":
                    errors.append(f"{location} writes a dynamic pulse context field")
                if owner == "Pulse.recycle":
                    if assigned_nil:
                        context_cleared.add(field)
                    else:
                        errors.append(f"{location} must explicitly clear context field {field}")
                else:
                    context_fields.add(field)
                continue
            if field == "state" or field == "<dynamic>":
                if inside and owner == "assignState" and field == "state":
                    canonical_writes += 1
                else:
                    errors.append(f"{location} writes car trip {field} outside assignState")
            if not inside or not declarations:
                continue
            if field not in trip_fields:
                errors.append(f"{location} writes undeclared trip field {field}")
        for owner, line, literal in scan.state_setters():
            if not inside:
                errors.append(f"{name}:{line} {owner} sets car state outside {CAR_FILE}")
            if declarations and literal is not None and literal not in states:
                errors.append(f"{name}:{line} {owner} sets undeclared car state {literal!r}")
        for owner, line, operator, literal in scan.literal_comparisons():
            if declarations and literal not in states:
                errors.append(f"{name}:{line} {owner} compares undeclared car state {literal!r}")
            if not inside:
                raw_reads[(name, owner, operator, literal)].append(line)
        for owner, index in scan.tables:
            if scan.words[index + 1:index + 2] == ["}"]:
                continue
            fields = named_fields(scan, index)
            if {"state", "leg", "seats", "parkingZoneId"} <= fields.keys() and not inside:
                line = scan.tokens[index][1]
                errors.append(f"{name}:{line} {owner} builds a car trip outside {CAR_FILE}")
    if declarations and canonical_writes != 1:
        errors.append(f"expected exactly one canonical car-state write, found {canonical_writes}")
    if context_fields - context_cleared:
        errors.append("Pulse.recycle does not clear: " + ", ".join(sorted(context_fields - context_cleared)))
    return states, raw_reads, errors, files


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=LUA_ROOT)
    parser.add_argument("--ceiling", type=Path, default=CEILING)
    parser.add_argument("--report", action="store_true", help="Print the exact outside literal-read inventory")
    args = parser.parse_args()
    try:
        states, raw_reads, errors, files = scan_project(args.root)
        actual = Counter({key: len(lines) for key, lines in raw_reads.items()})
        if args.report:
            print(render(actual), end="")
        else:
            ceiling = read_ceiling(args.ceiling)
            for key, delta in sorted((actual - ceiling).items()):
                name, owner, operator, literal = key
                lines = ",".join(map(str, raw_reads[key]))
                errors.append(f"{name}:{lines} {owner} reads {operator} {literal!r} "
                              f"{actual[key]} time(s), exceeding ceiling by {delta}")
            for key in sorted(ceiling - actual):
                name, owner, operator, literal = key
                errors.append(f"{name} {owner} {operator} {literal!r}: lower its pinned ceiling to {actual[key]}")
        for error in errors:
            print(f"EXPEDITION_CAR_STATES_FAIL {error}")
        if errors:
            return 1
        if not args.report:
            print(f"EXPEDITION_CAR_STATES_PASS states={len(states)} files={files} literal_reads={actual.total()}")
        return 0
    except (OSError, ValueError) as error:
        print(f"EXPEDITION_CAR_STATES_FAIL {error}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
