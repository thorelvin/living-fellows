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
# Reads of row properties that currently select exactly one activity. They are
# activity branches by another name, so they ratchet down on their own ceiling.
PROPERTY_EXCEPTIONS = Path(__file__).with_name("downtime_property_exceptions.tsv")
PROPERTY_CEILING = Path(__file__).with_name("downtime_property_ceiling.tsv")
PROPERTY_CEILING_SHA256 = "fbeb2bde42775f957b6d52a9908bbc980739ddce43c920d67e3bf9f2602c4d9c"
PROPERTY_HEADER = ("file", "function", "property", "reason")
REGISTRY = "SCDowntimeActivities.lua"
SHARED = "SCDowntime.lua"
FORMS = ("kind", "selector", "lookup", "identity")
HEADER = ("file", "function", *FORMS, "reason")
LOOKUP_EDGES = {(REGISTRY, "Activities.bindActivity"), (REGISTRY, "Activities.current"),
                (REGISTRY, "Activities.of")}
# Every registry query that takes an activity ID. byId and forRequest return the row.
REGISTRY_METHODS = {"byId", "of", "forRequest", "posture", "durationKey"}
ROW_METHODS = {"byId", "forRequest"}
NAME_LOOKUPS = {"forRequest", "posture", "durationKey"}
POSTURE_QUERIES = {"posture", "activityPosture"}
# Registry projections and the row property each one is built from. A projection
# with one member is a renamed activity check. Every projection the registry
# assigns must be listed here or in NON_PROJECTIONS, or the check fails.
PROJECTIONS = {
    "chairOffer": ("seat", "chair"), "bedOffer": ("seat", "bed"), "floorOffer": ("seat", "floor"),
    "bedRequest": ("posture", "bed"), "followOfferCooldown": ("followCooldown", True),
    "repeatOfferCooldown": ("repeatCooldown", True), "seatedTasks": ("seatedTask", True),
    "restPostures": ("restPosture", True), "visualActivities": ("visual", True),
    "sleepInterruptible": ("sleepInterruptible", True), "inventoryWithCooldown": ("inventoryCooldown", True),
}
NON_PROJECTIONS = {"contract", "rows", "candidateProviders", "inventoryRequests", "earlyCandidate",
                   "coolingIntervals"}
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
    # Boolean property -> its only activity, for properties true in exactly one row.
    single_flags: dict[str, str]
    # (property, string value) -> its only activity.
    single_values: dict[tuple[str, str], str]
    # Projection name -> its only activity, for one-member projections.
    single_projections: dict[str, str]


def activity_registry(source):
    raw = list(tokenize(source))
    words = [token.text for token in raw]
    pairs = nesting(raw)
    anchors = [i + len(declaration) - 1
               for declaration in (["Activities", ".", "rows", "=", "{"], ["local", "builtins", "=", "{"])
               for i in range(len(words) - len(declaration) + 1)
               if words[i:i + len(declaration)] == declaration
               and pairs[i + len(declaration) - 1] > i + len(declaration)]
    if len(anchors) != 1:
        raise ValueError(f"{REGISTRY} must declare one populated built-in activity table")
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
    flags, values = row_properties(raw, words, pairs, opening, closing)
    single_flags = {field: next(iter(rows)) for field, rows in flags.items() if len(rows) == 1}
    single_values = {key: next(iter(rows)) for key, rows in values.items()
                     if len(rows) == 1 and key[1] not in kinds}
    return Registry(frozenset(kinds), dict(owners), dict(hook_symbols), opening, closing,
                    single_flags, single_values, projections(words, closing, flags, values))


def row_properties(raw, words, pairs, opening, closing):
    """Collect every literal property inside each row, nested policy tables included."""
    flags, values = defaultdict(set), defaultdict(set)
    row = opening + 1
    while row < closing:
        end = pairs[row]
        kind = None
        for index in range(row + 1, end - 2):
            if words[index:index + 2] == ["id", "="] and words[index - 1] in {"{", ",", ";"}:
                kind = lua_string(raw[index + 2])
                break
        for index in range(row + 1, end - 2):
            if raw[index].kind != "name" or words[index + 1] != "=" or words[index - 1] not in {"{", ",", ";"}:
                continue
            field, value = words[index], raw[index + 2]
            if value.text == "true":
                flags[field].add(kind)
            elif (text := lua_string(value)) is not None and field != "id":
                values[field, text].add(kind)
        row = end + 1
        if words[row] in {",", ";"}:
            row += 1
    return flags, values


def projections(words, closing, flags, values):
    """Map every registry projection to its activity when it has exactly one member."""
    assigned = set()
    for index in range(closing, len(words) - 3):
        if words[index:index + 2] == ["Activities", "."] and words[index - 1] != "function":
            following = words[index + 3]
            if following in {"=", ","} or following == "[" and words[index - 1] != "=":
                assigned.add(words[index + 2])
    unknown = assigned - set(PROJECTIONS) - NON_PROJECTIONS
    if unknown:
        raise ValueError(f"{REGISTRY} assigns undeclared projections: {', '.join(sorted(unknown))}")
    single = {}
    for name, (field, value) in PROJECTIONS.items():
        rows = flags.get(field, set()) if value is True else values.get((field, value), set())
        if len(rows) == 1:
            single[name] = next(iter(rows))
    return single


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
            return fields[-1] if fields[-1] in REGISTRY_METHODS else None
        method = self.references.get(start)
        if len(fields) == 1 and method in REGISTRY_METHODS:
            return method
        return None

    def single_projection(self, start, fields):
        """A one-member projection read through the registry, e.g. Activities.chairOffer."""
        if len(fields) > 1 and fields[-1] in self.registry.single_projections:
            if self.registry_receiver(start, fields[:-1]):
                return self.registry.single_projections[fields[-1]]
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
            projected = self.single_projection(start, fields)
            if following == stop and projected:
                return Reference(projected, "property")
            ref = self.references.get(start)
        elif method := self.registry_method(start, fields):
            if method in ROW_METHODS:
                kind = self.known_argument(arguments, 0)
            elif method == "of":
                kind = self.classified_kind(arguments)
            else:
                kind = None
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
            sides = ((left_start, left_stop), (right_start, right_stop))
            for start, stop in sides:
                index, _ = self.unwrapped(start, stop)
                ref = self.static_value(start, stop)
                if isinstance(ref, Reference):
                    if ref.form == "literal":
                        yield index, Reference(ref.kind, "kind")
                    elif ref.form == "row":
                        yield index, Reference(ref.kind, "identity")
            for (start, stop), (other_start, other_stop) in (sides, sides[::-1]):
                index, end = self.unwrapped(start, stop)
                value = lua_string(self.raw[index]) if end == index + 1 else None
                field = value is not None and self.compared_property(other_start, other_stop)
                if field and (field, value) in self.registry.single_values:
                    yield index, Reference(self.registry.single_values[field, value], "property")

    def compared_property(self, start, stop):
        """The row property an operand reads: x.posture, a posture query, or a plain posture local."""
        start, stop = self.unwrapped(start, stop)
        fields, following, arguments = self.call_at(start)
        if following != stop:
            return None
        if arguments is None:
            return fields[-1] if self.raw[start].kind == "name" else None
        method = fields[-1]
        if method in POSTURE_QUERIES and (len(fields) == 1 or self.registry_receiver(start, fields[:-1])):
            return "posture"
        return None

    def properties_at(self, index):
        """Reads of a one-activity flag (x.showerInterior) or one-member projection."""
        if self.words[index] != "." or index + 1 >= len(self.raw) or self.raw[index + 1].kind != "name":
            return
        name = self.words[index + 1]
        if self.words[index + 2:index + 3] == ["="]:
            return  # a write, not a branch
        if name in self.registry.single_flags:
            yield index + 1, Reference(self.registry.single_flags[name], "property")
        elif name in self.registry.single_projections:
            start = index - 1
            while start >= 2 and self.words[start - 1] == ".":
                start -= 2
            fields, _ = self.path(start)
            if self.single_projection(start, fields[:fields.index(name) + 1] if name in fields else fields):
                yield index + 1, Reference(self.registry.single_projections[name], "property")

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
        elif isinstance(ref, Reference) and ref.form == "property":
            yield index, ref
        if arguments is None:
            return
        method = self.registry_method(index, fields)
        if method and (self.filename, self.owners[index]) not in LOOKUP_EDGES:
            if method in NAME_LOOKUPS:
                # A query by a variable ID is dispatch; a query by a named ID is a branch.
                if kind := self.known_argument(arguments, 0):
                    yield index, Reference(kind, "lookup")
            else:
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
            yield from self.properties_at(index)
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
    found, properties = defaultdict(list), defaultdict(list)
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
            line = (filename, bisect_right(newlines, scan.raw[index].start) + 1, ref.kind)
            if ref.form == "property":
                # The registry builds its projections from these properties.
                if filename != REGISTRY:
                    properties[(*origin, ref.form)].append(line)
                continue
            found[(*origin, ref.form)].append(line)
    return found, properties


def read_exceptions(path, header=HEADER, forms=FORMS):
    first, *rows = path.read_text(encoding="utf-8-sig").splitlines()
    if tuple(first.split("\t")) != header:
        raise ValueError(f"{path.name}: unexpected exception header")
    permitted, reasons = Counter(), {}
    for row in rows:
        file, function, *values, reason = row.split("\t")
        if (len(values) != len(forms) or not all(value.isdecimal() for value in values)
                or not any(map(int, values)) or not reason.strip() or (file, function) in reasons):
            raise ValueError(f"{path.name}: invalid exception {row!r}")
        reasons[file, function] = reason
        for form, value in zip(forms, values):
            if int(value):
                permitted[file, function, form] = int(value)
    return permitted, reasons


def render(actual, reasons=None, header=HEADER, forms=FORMS, found=None):
    reasons = reasons or {}
    rows = ["\t".join(header)]
    for file, function in sorted({(file, function) for file, function, _ in actual}):
        values = [str(actual[file, function, form]) for form in forms]
        reason = reasons.get((file, function))
        if reason is None and found is not None:
            names = sorted({kind for form in forms for _, _, kind in found.get((file, function, form), ())})
            reason = "Reads properties that select only " + ", ".join(names) + "."
        rows.append("\t".join((file, function, *values, reason or "Document existing activity selection.")))
    return "\n".join(rows) + "\n"


def check_properties(found, reduce):
    """The one-activity property reads may only go down from their pinned ceiling."""
    actual = Counter({key: len(lines) for key, lines in found.items()})
    ceiling_text = PROPERTY_CEILING.read_text(encoding="utf-8")
    if sha256(ceiling_text.encode("utf-8")).hexdigest() != PROPERTY_CEILING_SHA256:
        raise ValueError("the pinned downtime property ceiling was modified")
    forms = ("property",)
    ceiling, _ = read_exceptions(PROPERTY_CEILING, PROPERTY_HEADER, forms)
    permitted, reasons = read_exceptions(PROPERTY_EXCEPTIONS, PROPERTY_HEADER, forms)
    failed = False
    for file, function, form in sorted(permitted - ceiling):
        print(f"DOWNTIME_KINDS_RATCHET_FAIL new or increased property exception {file}:{function}")
        failed = True
    for key in sorted(actual - permitted):
        locations = ",".join(f"{path}:{line}({kind})" for path, line, kind in found[key])
        print(f"DOWNTIME_KINDS_RATCHET_FAIL {locations} {key[1]} property {permitted[key]} -> {actual[key]}")
        failed = True
    if failed:
        return None
    if reduce:
        PROPERTY_EXCEPTIONS.write_text(render(actual, reasons, PROPERTY_HEADER, forms), encoding="utf-8",
                                       newline="\n")
    elif actual != permitted:
        print("DOWNTIME_KINDS_RATCHET_FAIL stale property exceptions. Run test_downtime_kinds.py --reduce.")
        return None
    return actual.total()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--client", type=Path, default=CLIENT)
    parser.add_argument("--exceptions", type=Path, default=EXCEPTIONS)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--report", action="store_true", help="Print the detected per-function inventory")
    mode.add_argument("--reduce", action="store_true", help="Record decreases in the current inventory")
    args = parser.parse_args()
    try:
        found, properties = counts(args.client)
        actual = Counter({key: len(locations) for key, locations in found.items()})
        if args.report:
            print(render(actual), end="")
            print(render(Counter({key: len(lines) for key, lines in properties.items()}), None,
                         PROPERTY_HEADER, ("property",), properties), end="")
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
        property_total = check_properties(properties, args.reduce)
        if property_total is None:
            return 1
    except (OSError, ValueError, IndexError) as error:
        print(f"DOWNTIME_KINDS_RATCHET_FAIL {error}")
        return 1
    totals = {form: sum(value for key, value in actual.items() if key[2] == form) for form in FORMS}
    fields = " ".join(f"{form}={count}" for form, count in totals.items())
    functions = len({key[:2] for key in actual})
    print(f"DOWNTIME_KINDS_RATCHET_PASS exceptions={actual.total()} functions={functions} {fields} "
          f"property={property_total}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
