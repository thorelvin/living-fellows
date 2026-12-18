# SPDX-License-Identifier: MIT
"""Ratchet down named downtime activity dependencies outside their owners."""

from __future__ import annotations

import argparse
from bisect import bisect_right
from collections import Counter, defaultdict
from dataclasses import dataclass
from hashlib import sha256
from pathlib import Path

from custody_registrations import nesting, tokenize
from test_config_contract import lua_string
from test_expedition_kinds import Reference, TripTypes as LuaBindings, selector

CLIENT = Path(__file__).resolve().parents[2] / "LivingFellows/42/media/lua/client"
EXCEPTIONS = Path(__file__).with_name("downtime_kind_exceptions.tsv")
CEILING = Path(__file__).with_name("downtime_kind_ceiling.tsv")
CEILING_SHA256 = "6a360b50e14cd71176fccc1f127c84e136bc92a3d324ce3bb1a497db1a450229"
REGISTRY = "SCDowntimeActivities.lua"
SHARED = "SCDowntime.lua"
FORMS = ("kind", "selector", "lookup", "identity")
HEADER = ("file", "function", *FORMS, "reason")
LOOKUP_EDGES = {(REGISTRY, "Activities.bindActivity"), (REGISTRY, "Activities.current"),
                (REGISTRY, "Activities.of")}
# Keep the original allowance when a function moves to its owning module.
ORIGINS = {("SCDowntimeStudy.lua", "Study.duration"): (SHARED, "Study.duration")}
# These calls select activity policy rather than carrying action names as data.
KIND_ARGUMENTS = {
    "ambientCooling": 1,
    "Study.duration": 0,
    "seatActivity": 3,
    "seatActivityAtTier": 3,
    "Downtime.canPerform": 1,
    "Downtime.update": 3,
}


@dataclass(frozen=True)
class Registry:
    kinds: frozenset[str]
    owners: dict[str, set[str]]
    hook_symbols: dict[str, set[str]]
    opening: int
    closing: int


def activity_registry(source):
    raw = list(tokenize(source))
    words = [token.text for token in raw]
    pairs = nesting(raw)
    anchors = [i + 4 for i in range(len(words))
               if words[i:i + 5] == ["Activities", ".", "rows", "=", "{"]]
    if len(anchors) != 1:
        raise ValueError(f"{REGISTRY} must declare one Activities.rows table")
    opening = anchors[0]
    closing = pairs[opening]
    kinds = set()
    owners, hook_symbols = defaultdict(set), defaultdict(set)
    row = opening + 1
    while row < closing:
        if words[row] != "{":
            raise ValueError(f"{REGISTRY} activity rows must be ordered records")
        end = pairs[row]
        fields = {}
        index = row + 1
        while index < end:
            if words[index + 1] == "=":
                field = words[index]
                value = lua_string(raw[index + 2])
                if field in {"id", "module", "nativeCareModule"}:
                    fields.setdefault(field, value)
                elif value is not None:
                    hook_symbols[field].add(value)
            index = pairs.get(index, index) + 1
        kind = fields.get("id")
        if not kind or kind in kinds:
            raise ValueError(f"{REGISTRY} has a missing or duplicate activity ID")
        kinds.add(kind)
        for field in ("module", "nativeCareModule"):
            if module := fields.get(field):
                name = module if module.startswith("SC") else "SC" + module
                owners[name + ".lua"].add(kind)
        row = end + 1
        if words[row] in {",", ";"}:
            row += 1
    if not kinds:
        raise ValueError(f"{REGISTRY} has no activities")
    return Registry(frozenset(kinds), dict(owners), dict(hook_symbols), opening, closing)


class DowntimeKinds(LuaBindings):
    """Reuse source-token positions and lexical alias bindings from the trip check."""

    def __init__(self, source, filename, registry):
        super().__init__(source, filename)
        self.registry = registry
        self.keys = []
        self.declared_hooks = defaultdict(set)
        for index in range(len(self.words) - 7):
            if (self.words[index:index + 4] == ["Activities", ".", "bindHooks", "("]
                    and self.words[index + 5] == "," and self.raw[index + 6].kind == "name"
                    and self.words[index + 7] == ")"):
                field = lua_string(self.raw[index + 4])
                self.declared_hooks[self.words[index + 6]].update(registry.hook_symbols.get(field, ()))

    def bind_values(self, names):
        without_initializers = self.peek() != "="
        super().bind_values(names)
        if without_initializers:
            for name in names:
                self.values[self.binding(name)] = "unassigned"

    def statement(self):
        if self.peek(1) == "=" and (binding := self.binding(self.peek())) is not None:
            name = self.name()
            self.expect("=")
            start = self.index
            self.expression(name)
            value = self.static_value(start, self.index)
            previous = self.values.get(binding)
            if previous == "unassigned" and value is not None:
                self.values[binding] = value
            elif previous != value:
                self.values.pop(binding, None)
            if self.accept(","):
                self.expressions()
        else:
            super().statement()

    def constructor(self):
        opening = self.index
        provider = None
        if opening >= 3 and self.words[opening - 3] == "local" and self.words[opening - 1] == "=":
            provider = self.words[opening - 2]
        self.expect("{")
        while self.peek() != "}":
            name = None
            if self.accept("["):
                self.expression()
                self.expect("]")
                self.expect("=")
            elif self.peek(1) == "=":
                index = self.index
                name = self.name()
                if name in self.registry.kinds and name not in self.declared_hooks.get(provider, ()):
                    self.keys.append((index, Reference(name, "selector")))
                self.expect("=")
            self.expression(name)
            if not (self.accept(",") or self.accept(";")):
                break
        self.expect("}")

    def unwrapped(self, start, stop):
        while self.words[start:start + 1] == ["("] and self.ends.get(start) == stop - 1:
            start, stop = start + 1, stop - 1
        return start, stop

    def registry_receiver(self, start, fields):
        return bool(fields and (fields[-1] == "DowntimeActivities"
                               or self.filename == REGISTRY and fields == ["Activities"]
                               or len(fields) == 1 and self.references.get(start) == "registry"))

    def call_at(self, start):
        fields, marker = self.path(start)
        if self.words[marker:marker + 1] == [":"]:
            fields = [*fields, self.words[marker + 1]]
            marker += 2
        if self.words[marker:marker + 1] == ["("]:
            return fields, self.ends[marker] + 1, tuple(self.arguments_at(marker))
        if marker < len(self.raw) and self.raw[marker].kind in {"string", "long"}:
            return fields, marker + 1, ((marker, marker + 1),)
        return fields, marker, None

    def registry_method(self, start, fields):
        if len(fields) > 1 and self.registry_receiver(start, fields[:-1]):
            return fields[-1] if fields[-1] in {"byId", "of"} else None
        method = self.references.get(start)
        if len(fields) == 1 and method in {"byId", "of"}:
            return method
        return None

    def known_argument(self, arguments, number):
        if number >= len(arguments):
            return None
        ref = self.static_value(*arguments[number])
        return ref.kind if isinstance(ref, Reference) and ref.form == "literal" else None

    def classified_kind(self, arguments):
        if not arguments:
            return None
        start, stop = self.unwrapped(*arguments[0])
        if self.words[start:start + 1] == ["{"] and self.ends.get(start) == stop - 1:
            index = start + 1
            while index < stop - 1:
                if self.words[index:index + 2] == ["kind", "="]:
                    return self.known_argument(((index + 2, index + 3),), 0)
                index = self.ends.get(index, index) + 1
        return None

    def static_value(self, start, stop):
        start, stop = self.unwrapped(start, stop)
        if stop == start + 1:
            literal = lua_string(self.raw[start])
            if literal in self.registry.kinds:
                return Reference(literal, "literal")
            return self.references.get(start)
        fields, following, arguments = self.call_at(start)
        if arguments is None:
            if following == stop and self.registry_receiver(start, fields):
                return "registry"
            method = self.registry_method(start, fields)
            if following == stop and method:
                return method
            ref = self.references.get(start)
        elif method := self.registry_method(start, fields):
            kind = self.known_argument(arguments, 0) if method == "byId" else self.classified_kind(arguments)
            ref = Reference(kind, "row") if kind else None
            field, end = selector(self.raw, self.words, following)
            if field == "id" and stop == end and ref:
                return Reference(kind, "literal")
        else:
            ref = None
        if isinstance(ref, Reference) and ref.form == "row" and following == stop:
            if arguments is None and len(fields) == 2 and fields[-1] == "id":
                return Reference(ref.kind, "literal")
            if arguments is not None or len(fields) == 1:
                return ref
        return None

    def comparisons_with_names(self):
        for left_start, left_stop, right_start, right_stop in self.comparisons:
            for start, stop in ((left_start, left_stop), (right_start, right_stop)):
                index, _ = self.unwrapped(start, stop)
                ref = self.static_value(start, stop)
                if isinstance(ref, Reference):
                    if ref.form == "literal":
                        yield index, Reference(ref.kind, "kind")
                    elif ref.form == "row":
                        yield index, Reference(ref.kind, "identity")

    def selectors_at(self, index):
        if self.words[index] == "[":
            if self.ends[index] > index + 1:
                ref = self.static_value(index + 1, self.ends[index])
                if isinstance(ref, Reference) and ref.form == "literal":
                    yield index, Reference(ref.kind, "selector")
        elif self.words[index] == "." and self.words[index + 1] in self.registry.kinds:
            name = self.words[index + 1]
            # This owner reads a journal item's serialized payload. Its .read
            # method name is independent of the reading activity.
            if (self.filename == "SCDiary.lua" and index >= 3
                    and self.words[index - 3:index + 2] == ["DiaryItem", "(", ")", ".", "read"]):
                return
            # An explicitly bound implementation declaration is not a selection.
            # References to that same name in executable code are still checked.
            if (index >= 2 and self.words[index - 2] == "function"
                    and name in self.declared_hooks.get(self.words[index - 1], ())):
                return
            yield index + 1, Reference(name, "selector")

    def calls_and_rows_at(self, index):
        if index > 0 and self.words[index - 1] in {".", ":", "function"}:
            return
        fields, _, arguments = self.call_at(index)
        ref = self.references.get(index)
        if isinstance(ref, Reference) and ref.form == "row":
            yield index, Reference(ref.kind, "identity")
        if arguments is None:
            return
        method = self.registry_method(index, fields)
        if method and (self.filename, self.owners[index]) not in LOOKUP_EDGES:
            kind = self.known_argument(arguments, 0) if method == "byId" else self.classified_kind(arguments)
            yield index, Reference(kind or "*", "lookup")
        number = KIND_ARGUMENTS.get(".".join(fields))
        if number is not None and (kind := self.known_argument(arguments, number)):
            yield index, Reference(kind, "selector")

    def scans(self):
        for index, ref in self.comparisons_with_names():
            yield index, ref
        yield from self.keys
        for index, token in enumerate(self.raw):
            yield from self.selectors_at(index)
            if token.kind == "name":
                yield from self.calls_and_rows_at(index)

    def in_registry_table(self, index):
        return self.filename == REGISTRY and self.registry.opening <= index <= self.registry.closing


def counts(client):
    source_by_file = {REGISTRY: (client / REGISTRY).read_text(encoding="utf-8-sig")}
    registry = activity_registry(source_by_file[REGISTRY])
    for filename in (SHARED, *sorted(registry.owners)):
        path = client / filename
        if filename == SHARED or path.is_file():
            source_by_file[filename] = path.read_text(encoding="utf-8-sig")
    found = defaultdict(list)
    for filename, source in source_by_file.items():
        scan = DowntimeKinds(source, filename, registry)
        scan.parse()
        if len(scan.owners) != len(scan.raw) + 1:
            raise ValueError(f"token ownership does not match {filename}")
        newlines = [index for index, char in enumerate(source) if char == "\n"]
        own = registry.owners.get(filename, ())
        for index, ref in sorted(set(scan.scans()), key=lambda item: (item[0], item[1].form, item[1].kind)):
            if scan.in_registry_table(index) or ref.kind in own:
                continue
            location = filename, scan.owners[index]
            origin = ORIGINS.get(location, location)
            key = (*origin, ref.form)
            found[key].append((filename, bisect_right(newlines, scan.raw[index].start) + 1, ref.kind))
    return found


def read_exceptions(path):
    header, *rows = path.read_text(encoding="utf-8-sig").splitlines()
    if tuple(header.split("\t")) != HEADER:
        raise ValueError(f"{path.name}: unexpected exception header")
    permitted, reasons = Counter(), {}
    for row in rows:
        file, function, *values, reason = row.split("\t")
        if (len(values) != len(FORMS) or not all(value.isdecimal() for value in values)
                or not any(map(int, values)) or not reason.strip() or (file, function) in reasons):
            raise ValueError(f"{path.name}: invalid exception {row!r}")
        reasons[file, function] = reason
        for form, value in zip(FORMS, values):
            if int(value):
                permitted[file, function, form] = int(value)
    return permitted, reasons


def render(actual, reasons=None):
    reasons = reasons or {}
    rows = ["\t".join(HEADER)]
    for file, function in sorted({(file, function) for file, function, _ in actual}):
        values = [str(actual[file, function, form]) for form in FORMS]
        reason = reasons.get((file, function), "Document existing activity selection.")
        rows.append("\t".join((file, function, *values, reason)))
    return "\n".join(rows) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--client", type=Path, default=CLIENT)
    parser.add_argument("--exceptions", type=Path, default=EXCEPTIONS)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--report", action="store_true", help="Print the detected per-function inventory")
    mode.add_argument("--reduce", action="store_true", help="Record decreases in the current inventory")
    args = parser.parse_args()
    try:
        found = counts(args.client)
        actual = Counter({key: len(locations) for key, locations in found.items()})
        if args.report:
            print(render(actual), end="")
            return 0
        # Hash logical lines so a Windows checkout's newline conversion is harmless.
        ceiling_text = CEILING.read_text(encoding="utf-8")
        if sha256(ceiling_text.encode("utf-8")).hexdigest() != CEILING_SHA256:
            raise ValueError("the pinned downtime exception ceiling was modified")
        ceiling, _ = read_exceptions(CEILING)
        permitted, reasons = read_exceptions(args.exceptions)
        if permitted:
            print("DOWNTIME_KINDS_RATCHET_FAIL strict mode requires an empty exception inventory")
            return 1
        for file, function, form in sorted(permitted - ceiling):
            print(f"DOWNTIME_KINDS_RATCHET_FAIL new or increased exception {file}:{function} {form}")
        for file, function, form in sorted(actual - permitted):
            key = file, function, form
            locations = ",".join(f"{path}:{line}({kind})" for path, line, kind in found[key])
            print(f"DOWNTIME_KINDS_RATCHET_FAIL {locations} {function} {form} "
                  f"{permitted[key]} -> {actual[key]}")
        if permitted - ceiling or actual - permitted:
            return 1
        if args.reduce:
            args.exceptions.write_text(render(actual, reasons), encoding="utf-8", newline="\n")
        elif actual != permitted:
            print("DOWNTIME_KINDS_RATCHET_FAIL stale exceptions. Run test_downtime_kinds.py --reduce.")
            return 1
    except (OSError, ValueError, IndexError) as error:
        print(f"DOWNTIME_KINDS_RATCHET_FAIL {error}")
        return 1
    totals = {form: sum(value for key, value in actual.items() if key[2] == form) for form in FORMS}
    fields = " ".join(f"{form}={count}" for form, count in totals.items())
    functions = len({key[:2] for key in actual})
    print(f"DOWNTIME_KINDS_RATCHET_PASS exceptions={actual.total()} functions={functions} {fields}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
