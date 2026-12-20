# SPDX-License-Identifier: MIT
"""Ratchet down named trip-type dependencies outside their feature owners."""

from __future__ import annotations

import argparse
from bisect import bisect_right
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path

from custody_registrations import literal_token, members, named_fields, nesting, tokenize
from test_config_contract import lua_string
from test_kahlua_headroom import BINARY, LuaScopes, UNARY

CLIENT = Path(__file__).resolve().parents[2] / "LivingFellows/42/media/lua/client"
EXCEPTIONS = Path(__file__).with_name("expedition_kind_exceptions.tsv")
CEILING = Path(__file__).with_name("expedition_kind_ceiling.tsv")
TEMPLATE_CEILING = Path(__file__).with_name("expedition_template_ceiling.tsv")
REGISTRY = "SCExpeditionKinds.lua"
FAMILY = (
    "SCExpedition.lua", "SCUIExpeditions.lua", "SCExpeditionIntegration.lua",
    "SCExpeditionCar.lua", "SCExpeditionTargets.lua", "SCExpeditionMap.lua",
    "SCExpeditionRoute.lua", "SCExpeditionFuel.lua", "SCHomeTrip.lua", "SCRadioOrders.lua",
    "SCForageExpedition.lua", "SCFishing.lua", "SCPersistence.lua", "SCDecision.lua",
    "SCExpeditionWood.lua",
)
OWN_KIND = {
    "SCExpeditionFuel.lua": "fuel", "SCHomeTrip.lua": "home", "SCForageExpedition.lua": "forage",
    "SCFishing.lua": "fishing", "SCExpeditionWood.lua": "wood", "SCExpeditionTrapLine.lua": "trap_line",
}
ALIASES = {"fish": "fishing", "trap_set": "trap_line", "trap_check": "trap_line"}
KINDS = {"home", "wood", "scout", "search", "fuel", "trap_line", "forage", "fishing", *ALIASES}
CATEGORIES = {"fishing", "forage", "trap_line"}
BLOCKS = {"trapLine": "trap_line", "search": "search", "wood": "wood",
          "fuel": "fuel", "forage": "forage", "home": "home"}
# Receivers that hold a trip's work blocks: the scout and its plan, the active
# mission, integration and delivery records, departure contexts, and debriefs.
BLOCK_OWNERS = {"itinerary", "scout", "plan", "trip", "line", "state", "active", "mission",
                "record", "context", "ctx", "value", "delivery", "debrief"}
FORMS = ("kind", "block", "category", "row")
HEADER = ("file", "function", *FORMS, "reason")
COMPARISONS = {"==", "~="}
REGISTRY_LOOKUPS = {"byId", "byPlanner", "byMap", "byDelivery", "byReport"}
BLOCK_HELPERS = {"trapLineOf": "trap_line", "forageOf": "forage"}
ROW_FIELDS = {"id": "kind", "missionKind": "kind", "reportKind": "kind",
              "deliveryKind": "kind", "viewKind": "kind", "mapTarget": "kind",
              "block": "block", "category": "category"}
REGISTRY_EDGES = {"classify", "Kinds.of", "Kinds.forRequest", "Kinds.byReport"}
# Exact exceptions for namespaces with a similarly named property. The
# expedition access in SCDecision.commandsFor is still checked.
NON_TRIP_VEHICLE_FIELDS = {
    "SCExpeditionCar.lua": {"home", "fuel"},
    "SCExpeditionRoute.lua": {"home", "fuel"},
}
LOOKUP_EDGES = {("SCExpedition.lua", "Expedition.start"), ("SCExpedition.lua", "Expedition.restore"),
                ("SCExpedition.lua", "cacheRestoredTripType"), ("SCUIExpeditions.lua", "draftType")}


def canonical(literal):
    return ALIASES.get(literal, literal) if literal in KINDS else None


def selector(tokens, words, start):
    if words[start:start + 1] == ["."] and tokens[start + 1].kind == "name":
        return words[start + 1], start + 2
    if words[start:start + 1] == ["["] and words[start + 2:start + 3] == ["]"]:
        return lua_string(tokens[start + 1]), start + 3
    return None, start


@dataclass(frozen=True)
class Reference:
    kind: str
    form: str


class TripTypes(LuaScopes):
    """Gather operands and use the parser's real Lua locals for named type aliases."""

    def __init__(self, source, filename):
        super().__init__(source)
        self.filename = filename
        self.raw = list(tokenize(source))
        self.words = [token.text for token in self.raw]
        self.ends = nesting(self.raw)
        self.owners = []
        self.references = {}
        self.values = {}
        self.comparisons = []

    def take(self):
        self.owners.append(self.current.identity)
        return super().take()

    def binding(self, name):
        for block in reversed(self.blocks):
            if name in block:
                owner, slot = block[name]
                return owner.prototype, slot
        return None

    def reference(self, name):
        super().reference(name)
        self.references[self.index - 1] = self.values.get(self.binding(name))

    def path(self, start):
        fields, end = [self.words[start]], start + 1
        while True:
            field, following = selector(self.raw, self.words, end)
            if field is None:
                return fields, end
            fields.append(field)
            end = following

    def arguments_at(self, opening):
        close = self.ends[opening]
        first = index = opening + 1
        while index < close:
            if self.words[index] == ",":
                yield first, index
                first = index + 1
            index = self.ends.get(index, index) + 1
        if first < close:
            yield first, close

    def argument_literal(self, opening, argument):
        for index, (start, stop) in enumerate(self.arguments_at(opening)):
            if index == argument:
                return lua_string(self.raw[start]) if stop == start + 1 else None
        return None

    def constructor_literal(self, opening, argument, field):
        """The literal stored under field in a table constructor argument, e.g. { category = "x" }."""
        for index, (start, stop) in enumerate(self.arguments_at(opening)):
            if index != argument or self.words[start] != "{" or self.ends.get(start) != stop - 1:
                continue
            key = start + 1
            while key < stop - 1:
                if self.words[key:key + 2] == [field, "="] and key + 3 <= stop - 1:
                    following = self.words[key + 3:key + 4]
                    if following and following[0] in {",", ";", "}"}:
                        return lua_string(self.raw[key + 2])
                key = self.ends.get(key, key) + 1
        return None

    def call(self, start):
        fields, opening = self.path(start)
        if self.words[opening:opening + 1] != ["("]:
            return fields, opening, None
        return fields, self.ends[opening] + 1, opening

    def registry_receiver(self, start, fields):
        return fields and (fields[-1] == "ExpeditionKinds"
                           or (len(fields) == 1 and self.references.get(start) == "registry"))

    def named_reference(self, start):
        fields, end, opening = self.call(start)
        ref = self.references.get(start)
        if not isinstance(ref, Reference) or ref.form == "literal":
            ref = None
        if fields[0] == "byId" and len(fields) > 1 and self.filename == REGISTRY:
            # Shared consumers below the registry can still hard-code row choices.
            kind = canonical(fields[1])
            if kind:
                return Reference(kind, ROW_FIELDS.get(fields[2] if len(fields) > 2 else "", "row")), end
        if opening is not None:
            method = fields[-1]
            if method in REGISTRY_LOOKUPS and self.registry_receiver(start, fields[:-1]):
                kind = canonical(self.argument_literal(opening, 0))
                if kind:
                    ref = Reference(kind, "row")
            elif method == "of" and self.registry_receiver(start, fields[:-1]):
                # Kinds.of(value, "wood") and Kinds.of({ kind = "wood" }) name a row.
                kind = canonical(self.argument_literal(opening, 1)
                                 or self.constructor_literal(opening, 0, "kind"))
                if kind:
                    ref = Reference(kind, "row")
            elif method == "forRequest" and self.registry_receiver(start, fields[:-1]):
                category = self.constructor_literal(opening, 0, "category")
                if category in CATEGORIES:
                    ref = Reference(category, "row")
            elif method in BLOCK_HELPERS:
                ref = Reference(BLOCK_HELPERS[method], "block")
            elif method == "workOf":
                kind = canonical(self.argument_literal(opening, 1))
                if kind:
                    ref = Reference(kind, "block")
            if ref and ref.form == "row":
                field, following = selector(self.raw, self.words, end)
                if field in ROW_FIELDS:
                    ref, end = Reference(ref.kind, ROW_FIELDS[field]), following
        elif ref and ref.form == "row" and len(fields) > 1:
            ref = Reference(ref.kind, ROW_FIELDS.get(fields[1], "row"))
        return ref, end

    def static_value(self, start, end):
        if end == start + 1:
            literal = lua_string(self.raw[start])
            if canonical(literal):
                return Reference(canonical(literal), "literal")
            return self.references.get(start)
        fields, field_end = self.path(start)
        if field_end == end and self.registry_receiver(start, fields):
            return "registry"
        ref, following = self.named_reference(start)
        return ref if following == end else None

    def bind_values(self, names):
        refs = []
        if self.accept("="):
            for name in names:
                start = self.index
                self.expression(name)
                refs.append(self.static_value(start, self.index))
                if not self.accept(","):
                    break
            else:
                self.expressions()
        self.declare(names)
        for name, value in zip(names, refs):
            if value is not None:
                self.values[self.binding(name)] = value

    def statement(self):
        if self.peek() == "local" and self.peek(1) != "function":
            self.take()
            self.bind_values(self.names())
        elif self.peek(1) == "=" and (binding := self.binding(self.peek())) is not None:
            name = self.name()
            self.expect("=")
            start = self.index
            self.expression(name)
            value = self.static_value(start, self.index)
            # Keep a known typed dependency across conditional assignments.
            if value is not None:
                self.values[binding] = value
            if self.accept(","):
                self.expressions()
        else:
            super().statement()

    def expression(self, name=None):
        start = self.index
        self.operand(name)
        while self.peek() in BINARY:
            end = self.index
            operator = self.take()
            next_start = self.index
            self.operand(name)
            if operator in COMPARISONS:
                self.comparisons.append((start, end, next_start, self.index))
            start = next_start

    def operand_path(self, start, end):
        while self.words[start] in UNARY or self.ends.get(start) == end - 1 and self.words[start] == "(":
            if self.words[start] == "(":
                end -= 1
            start += 1
        fields, following = self.path(start)
        if following == end:
            return fields, start
        return [], start

    def kind_literals(self, filename):
        for comparison in self.comparisons:
            left, right = comparison[:2], comparison[2:]
            for (start, stop), other in ((left, right), (right, left)):
                _, index = self.operand_path(start, stop)
                token = self.raw[index]
                literal = canonical(lua_string(token))
                if literal is None:
                    ref = self.references.get(index)
                    if isinstance(ref, Reference) and ref.form == "literal":
                        literal = ref.kind
                if literal is None:
                    continue
                fields, _ = self.operand_path(*other)
                if not fields:
                    continue
                if filename == "SCDecision.lua" and fields == ["selected", "kind"]:
                    # The selected action's decision kind also represents ordinary camp fishing.
                    continue
                field = fields[-1]
                if field.endswith(("kind", "Kind")) or field == "tripType" or fields[-2:] == ["tripType", "id"]:
                    yield index, Reference(literal, "kind")
                elif field.endswith(("category", "Category")) and literal in CATEGORIES:
                    yield index, Reference(literal, "category")

    def direct_blocks(self, filename, start):
        receiver = self.words[start]
        if receiver not in BLOCK_OWNERS:
            return None
        field, _ = selector(self.raw, self.words, start + 1)
        if field is None and self.words[start + 1:start + 2] == ["["]:
            key = start + 2
            ref = self.references.get(key)
            if isinstance(ref, Reference) and ref.form == "literal" and self.words[key + 1:key + 2] == ["]"]:
                field = next((word for word, kind in BLOCKS.items() if ref.kind == kind), None)
        if field not in BLOCKS:
            return None
        if receiver in {"trip", "value"} and field in NON_TRIP_VEHICLE_FIELDS.get(filename, ()):
            # Vehicle trip.home and trip.fuel denote the stop and a fuel amount;
            # a vehicle descriptor's value.home is the parking anchor.
            return None
        return Reference(BLOCKS[field], "block")

    def scans(self, filename):
        table_end = -1
        if filename == REGISTRY:
            first = next(i for i in range(len(self.words))
                         if self.words[i:i + 5] == ["Kinds", ".", "rows", "=", "{"])
            table_end = self.ends[first + 4]
        for index, ref in self.kind_literals(filename):
            if index > table_end and self.owners[index] not in REGISTRY_EDGES:
                yield index, ref
        for index, token in enumerate(self.raw):
            if index <= table_end or self.owners[index] in REGISTRY_EDGES or token.kind != "name":
                continue
            if index > 0 and self.words[index - 1] in {".", ":"}:
                # The receiver can still be the scout in mission.scout.wood.
                if ref := self.direct_blocks(filename, index):
                    yield index, ref
                continue
            if ref := self.direct_blocks(filename, index):
                yield index, ref
            if index > 0 and self.words[index - 1] == "function":
                continue
            ref, _ = self.named_reference(index)
            if ref and (ref.form != "row" or (filename, self.owners[index]) not in LOOKUP_EDGES):
                yield index, ref


def counts(client):
    found = defaultdict(list)
    optional = ("SCExpeditionTrapLine.lua",) if (client / "SCExpeditionTrapLine.lua").is_file() else ()
    for filename in (*FAMILY, *optional, REGISTRY):
        source = (client / filename).read_text(encoding="utf-8-sig")
        scan = TripTypes(source, filename)
        scan.parse()
        if len(scan.owners) != len(scan.raw) + 1:
            raise ValueError(f"token ownership does not match {filename}")
        newlines = [index for index, char in enumerate(source) if char == "\n"]
        seen = set()
        for index, ref in scan.scans(filename):
            if ref.kind == OWN_KIND.get(filename) or (index, ref) in seen:
                continue
            seen.add((index, ref))
            key = (filename, scan.owners[index], ref.form)
            found[key].append(bisect_right(newlines, scan.raw[index].start) + 1)
    return found


def read_exceptions(path):
    header, *rows = path.read_text(encoding="utf-8-sig").splitlines()
    if tuple(header.split("\t")) != HEADER:
        raise ValueError(f"{path.name}: unexpected exception header")
    limits, reasons = Counter(), {}
    for row in rows:
        name, fn, *values, reason = row.split("\t")
        if (len(values) != len(FORMS) or not all(value.isdecimal() for value in values)
                or (name, fn) in reasons or not any(map(int, values)) or not reason.strip()):
            raise ValueError(f"{path.name}: invalid exception row {row!r}")
        reasons[name, fn] = reason
        for form, value in zip(FORMS, values):
            if int(value):
                limits[name, fn, form] = int(value)
    return limits, reasons


def render(actual, reasons=None):
    reasons = reasons or {}
    rows = ["\t".join(HEADER)]
    for name, fn in sorted({(name, fn) for name, fn, _ in actual}):
        values = (str(actual[name, fn, form]) for form in FORMS)
        reason = reasons.get((name, fn), "Existing shared trip-specific logic.")
        rows.append("\t".join((name, fn, *values, reason)))
    return "\n".join(rows) + "\n"


def template_override_counts(source):
    tokens = list(tokenize(source))
    words = [token.text for token in tokens]
    ends = nesting(tokens)
    row_openings = [index + 4 for index in range(len(words))
                    if words[index:index + 5] == ["Kinds", ".", "rows", "=", "{"]]
    if len(row_openings) != 1:
        raise ValueError("expected one Kinds.rows declaration")
    result = {}
    for first, stop in members(tokens, ends, row_openings[0]):
        if (words[first:first + 4] != ["Kinds", ".", "template", "("]
                or words[first + 5:first + 7] != [",", "{"]
                or ends.get(first + 3) != stop - 1 or ends.get(first + 6) != stop - 2):
            raise ValueError("each stock trip row needs Kinds.template and literal overrides")
        template = lua_string(tokens[first + 4])
        fields = named_fields(tokens, ends, first + 6)
        kind = lua_string(literal_token(tokens, fields.get("id"), "trip template row id"))
        if not template or not kind or kind in result:
            raise ValueError(f"invalid or duplicate trip template row {kind!r}")
        result[kind] = (template, len(fields))
    return result


def check_template_ceiling(source, path):
    header, *lines = path.read_text(encoding="utf-8-sig").splitlines()
    if header != "kind\ttemplate\tmax_overrides":
        raise ValueError(f"{path.name}: unexpected override ceiling header")
    ceiling = {}
    for line in lines:
        kind, template, limit = line.split("\t")
        if not kind or not template or not limit.isdecimal() or int(limit) < 1 or kind in ceiling:
            raise ValueError(f"{path.name}: invalid override ceiling row {line!r}")
        ceiling[kind] = (template, int(limit))
    observed = template_override_counts(source)
    if observed.keys() != ceiling.keys():
        raise ValueError("trip template rows differ from the override ceiling")
    for kind, (template, overrides) in observed.items():
        expected_template, limit = ceiling[kind]
        if template != expected_template or overrides > limit:
            raise ValueError(f"{kind}: {template} has {overrides} overrides, "
                             f"expected {expected_template} with at most {limit}")
    return observed



def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--client", type=Path, default=CLIENT)
    parser.add_argument("--exceptions", type=Path, default=EXCEPTIONS)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--report", action="store_true", help="Print the full current inventory")
    mode.add_argument("--reduce", action="store_true", help="Record decreases in the current inventory")
    args = parser.parse_args()
    try:
        templates = check_template_ceiling(
            (args.client / REGISTRY).read_text(encoding="utf-8-sig"), TEMPLATE_CEILING
        )
        found = counts(args.client)
        actual = Counter({location: len(lines) for location, lines in found.items()})
        if args.report:
            print(render(actual), end="")
            return 0
        ceiling, _ = read_exceptions(CEILING)
        permitted, reasons = read_exceptions(args.exceptions)
        for file, fn, form in sorted(permitted - ceiling):
            print(f"EXPEDITION_KINDS_RATCHET_FAIL new exception {file}:{fn} {form}")
        for file, fn, form in sorted(actual - permitted):
            key = file, fn, form
            locations = ",".join(map(str, found[key]))
            print(f"EXPEDITION_KINDS_RATCHET_FAIL {file}:{locations} {fn} {form} {permitted[key]} -> {actual[key]}")
        if permitted - ceiling or actual - permitted:
            return 1
        if args.reduce:
            args.exceptions.write_text(render(actual, reasons), encoding="utf-8", newline="\n")
        elif actual != permitted:
            print("EXPEDITION_KINDS_RATCHET_FAIL stale exceptions. Run test_expedition_kinds.py --reduce.")
            return 1
    except (OSError, ValueError) as exc:
        print(f"EXPEDITION_KINDS_RATCHET_FAIL {exc}")
        return 1
    counts_by_form = {form: sum(value for key, value in actual.items() if key[2] == form) for form in FORMS}
    fields = " ".join(f"{form}={total}" for form, total in counts_by_form.items())
    override_counts = ",".join(f"{kind}:{count}" for kind, (_, count) in templates.items())
    print(f"EXPEDITION_KINDS_RATCHET_PASS exceptions={actual.total()} functions={len(reasons)} {fields}")
    print(f"EXPEDITION_TEMPLATE_CEILING_PASS overrides={override_counts}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
