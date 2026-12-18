# SPDX-License-Identifier: MIT
"""Ratchet named combat action branches and offer constructors independently."""

from __future__ import annotations

import argparse
from bisect import bisect_right
from collections import Counter, defaultdict
from dataclasses import dataclass
from hashlib import sha256
from pathlib import Path

from custody_registrations import named_fields, nesting, tokenize
from test_config_contract import lua_string
from test_expedition_kinds import TripTypes

CLIENT = Path(__file__).resolve().parents[2] / "LivingFellows/42/media/lua/client"
REGISTRY = "SCCombatActionTypes.lua"
COMBAT_FILES = {
    "SCCombat.lua", "SCGuardPost.lua", "SCMeleeKiting.lua", "SCCombatSquad.lua",
    "SCStairCombat.lua", "SCCombatTrace.lua", "SCCombatThreatModel.lua",
}
KINDS = frozenset({
    "approach", "backstep", "escape", "hold_range", "kite", "melee",
    "reload", "retreat", "shoot", "shove", "stomp", "unjam",
})
HERE = Path(__file__).resolve().parent
CEILING = HERE / "combat_action_type_ceiling.tsv"
EXCEPTIONS = HERE / "combat_action_type_exceptions.tsv"
CONSTRUCTOR_CEILING = HERE / "combat_action_constructor_ceiling.tsv"
CONSTRUCTORS = HERE / "combat_action_constructors.tsv"
CEILING_SHA256 = "06a8e4c31b75e2c416c6e680ddc9f94d52032f9476e56417092c84d4544a4ba1"
CONSTRUCTOR_SHA256 = "331e760a282de2edd2e3ad4c3978fc235a46d99f6f2d25b3f820e8b33c0c88b1"
HEADER = "file\tfunction\tform\ttype\tsite\tcount\treason"
# Map projection to its source field and selecting literal. New public
# assignments after the rows declaration need a deliberate declaration here.
PROJECTIONS = {"offenseReasons": ("offenseReason", "alternateOffenseReason")}
PUBLIC_API = {
    "bindOfferPolicies", "validateUpdateHooks",
    "rows", "contract", "byId", "of", "entries", "bindExecutors",
    "bindGroundedLane", "floorFollowUp",
}
RESULT_ALIASES = {
    "anticipatory_melee": "melee",
    "anticipatory_wait": "hold_range",
    "anticipatory_backpedal": "hold_range",
    "kite_run": "backstep",
}
# Record exact ownership moves when C2–C5 relocate a legacy site before removing
# it. The source expression and its count are still capped by the original site.
ORIGINS: dict[tuple[str, str], tuple[str, str]] = {
    ("SCCombat.lua", f"Offer.{provider}"): ("SCCombat.lua", "actionUtilities")
    for provider in (
        "retreat", "unarmedContact", "floorFinisher", "firearm", "melee", "standing",
        "drawSpace", "strikeBarriers", "recovery", "steerFootwork",
    )
}

ORIGINS.update({
    ("SCCombat.lua", f"UpdateStages.{stage}"): ("SCCombat.lua", "Combat.update")
    for stage in (
        "handleVehicle", "resetStairLanding", "stepBackAfterSwing",
        "respectSpacingAndRole", "yieldGroundedLane", "clearFriendlyLane",
        "respectRoomHold", "prepareShot", "finishAction", "executeAction",
    )
})


ORIGINS.update({
    ("SCCombat.lua", f"UpdateStages.{stage}"): ("SCCombat.lua", "Combat.update")
    for stage in ("keepAttackAnchor", "redirectBlockedSwing", "keepRoomHold")
})

# This accepted site reads the physical lane family shared by melee, shove and stomp.
STRICT_APPROVED = {
    ("SCCombat.lua", "Combat.friendlyFireBlocked", "kind", "melee", 'context . kind == "melee"'): 1,
}


@dataclass(frozen=True)
class Ref:
    form: str
    value: str | bool | tuple[tuple[str, str | bool | None], ...] | None = None


@dataclass(frozen=True)
class Site:
    index: int
    form: str
    kind: str
    words: str


@dataclass(frozen=True)
class Registry:
    """The audited scalar domains of each field and public projection."""

    fields: frozenset[str]
    single_reads: dict[str, str]
    single_values: dict[tuple[str, object], str]
    projections: dict[str, str]
    opening: int
    closing: int


def scalar(token):
    text = lua_string(token)
    if text is not None:
        return text
    if token.text in {"true", "false"}:
        return token.text == "true"
    return None


def read_registry(source):
    raw = list(tokenize(source))
    words = [token.text for token in raw]
    ends = nesting(raw)
    anchors = [index + 3 for index in range(len(words))
               if words[index:index + 4] == ["local", "rows", "=", "{"]]
    if len(anchors) != 1:
        raise ValueError(f"{REGISTRY} must declare one local rows table")
    opening = anchors[0]
    fields = defaultdict(set)
    by_value = defaultdict(set)
    truthy = defaultdict(set)
    rows = set()
    for name, span in named_fields(raw, ends, opening).items():
        start, stop = span
        if words[start] != "{" or ends.get(start) != stop - 1:
            raise ValueError(f"{REGISTRY} row {name} must be a literal record")
        rows.add(name)
        for field, (first, end) in named_fields(raw, ends, start).items():
            fields[field].add(name)
            value = scalar(raw[first]) if end == first + 1 else None
            if value is not None:
                by_value[field, value].add(name)
            if words[first] not in {"false", "nil"}:
                truthy[field].add(name)
    if rows != KINDS:
        raise ValueError(f"{REGISTRY} has unexpected action IDs: {', '.join(sorted(rows ^ KINDS))}")
    reads = {field: next(iter(names)) for field, names in truthy.items() if len(names) == 1}
    values = {key: next(iter(names)) for key, names in by_value.items() if len(names) == 1}
    for field, names in truthy.items():
        if len(names) == len(rows) - 1 and (kind := values.get((field, False))):
            reads[field] = kind
    projections = {}
    for name, member_fields in PROJECTIONS.items():
        members = set().union(*(truthy[field] for field in member_fields))
        if len(members) == 1:
            projections[name] = next(iter(members))
    return Registry(frozenset(fields), reads, values, projections, opening, ends[opening])


class CombatTypes(TripTypes):
    """Resolve lexical Lua aliases and inspect the sites where they are used."""

    def __init__(self, source, filename, registry):
        super().__init__(source, filename)
        self.registry = registry
        self.prefixes = []
        self.assignments = set()
        self.constructors = []

    def unwrapped(self, start, stop):
        while self.words[start:start + 1] == ["("] and self.ends.get(start) == stop - 1:
            start, stop = start + 1, stop - 1
        return start, stop

    def prefix(self):
        start = self.index
        name = super().prefix()
        self.prefixes.append((start, self.index))
        return name

    def statement(self):
        if self.peek() == "function":
            start = self.index + 1
            _, stop = self.path(start)
            self.assignments.add((start, stop))
            super().statement()
            return
        if self.peek() in {"local", "if", "while", "for", "repeat", "do",
                           "return", "break", ";"}:
            super().statement()
            return
        targets = []
        names = []
        while True:
            start = self.index
            names.append(self.prefix())
            targets.append((start, self.index))
            if not self.accept(","):
                break
        if not self.accept("="):
            return
        self.assignments.update(targets)
        for start, stop in targets:
            if stop == start + 1:
                self.references.pop(start, None)
        for position, (start, stop) in enumerate(targets):
            first = self.index
            self.expression(names[position])
            if stop == start + 1 and (binding := self.binding(self.words[start])) is not None:
                if value := self.static_value(first, self.index):
                    self.values[binding] = value
            if not self.accept(","):
                return
        self.expressions()

    def constructor(self):
        self.expect("{")
        while self.peek() != "}":
            name = None
            if self.accept("["):
                first = self.index
                self.expression()
                key = self.static_value(first, self.index)
                name = key.value if key and key.form == "literal" else None
                self.expect("]")
                self.expect("=")
            elif self.peek(1) == "=":
                name = self.name()
                self.expect("=")
            first = self.index
            self.expression(name)
            if name == "kind":
                start, stop = self.unwrapped(first, self.index)
                value = lua_string(self.raw[start]) if stop == start + 1 else None
                if value in KINDS:
                    self.constructors.append(Site(first, "constructor", value, "kind = " + value))
            if not (self.accept(",") or self.accept(";")):
                break
        self.expect("}")

    def static_value(self, start, stop):
        return self.evaluate(start, stop)

    def starting_ref(self, start):
        token = self.raw[start]
        if (value := scalar(token)) is not None:
            return Ref("literal", value)
        if token.text == "require":
            return Ref("require")
        if self.filename == REGISTRY and token.text == "Types":
            return Ref("registry")
        if self.filename == REGISTRY and token.text in {"rows", "byId"}:
            return Ref("rows")
        if ref := self.references.get(start):
            return ref
        if self.filename in COMBAT_FILES:
            if token.text == "reason" or token.text.endswith("Reason"):
                return Ref("reason")
            if token.text == "kind":
                return Ref("kind")
        return None

    def member(self, ref, key, index, report, followed):
        form, value = (ref.form, ref.value) if ref else (None, None)
        name = key.value if key and key.form == "literal" else None
        if form == "action_map" and key:
            if key.form in {"kind", "reason"}:
                for member, _ in value:
                    report(index, "selector", member)
                return Ref("action_map_value", value)
            if name in dict(value):
                report(index, "selector", name)
                return Ref("literal", dict(value)[name])
        if form == "projection" and name in KINDS:
            report(index, "selector", name)
        if name == "CombatActionTypes":
            return Ref("registry")
        if form in {"registry", "rows"}:
            if name in KINDS:
                report(index, "named_row", name)
                return Ref("row", name)
            if form == "registry":
                if name in PROJECTIONS:
                    if kind := self.registry.projections.get(name):
                        report(index, "property", kind)
                    return Ref("projection", name)
                if name == "rows":
                    return Ref("rows")
                return Ref("method", name)
        if form == "row" and name == "id":
            return Ref("literal", value) if value else Ref("kind")
        # Catch direct access even after a row passes through a context table.
        # The contract owns these field names in the combat source family.
        if name in self.registry.fields and name != "id":
            if followed != "=" and (kind := self.registry.single_reads.get(name)):
                report(index, "property", kind)
            return Ref("field", name)
        if name == "kind":
            return Ref("kind")
        if name == "reason" or isinstance(name, str) and name.endswith("Reason"):
            return Ref("reason")
        return None

    def action_argument(self, start, stop):
        start, stop = self.unwrapped(start, stop)
        ref = self.evaluate(start, stop)
        if ref and ref.form == "literal" and ref.value in KINDS:
            return ref.value
        if self.words[start:start + 1] == ["{"] and self.ends.get(start) == stop - 1:
            for first, last in self.arguments_at(start):
                if self.words[first:first + 2] == ["kind", "="] and last > first + 2:
                    return self.action_argument(first + 2, last)
                if self.words[first] == "[" and (close := self.ends[first]) + 2 < last:
                    key = self.evaluate(first + 1, close)
                    if key == Ref("literal", "kind") and self.words[close + 1] == "=":
                        return self.action_argument(close + 2, last)
        return None

    def call_result(self, ref, method_start, arguments, report):
        if ref and ref.form == "require":
            for start, stop in arguments:
                if self.evaluate(start, stop) == Ref("literal", "SCCombatActionTypes"):
                    return Ref("registry")
        if ref and ref.form == "method":
            for start, stop in arguments:
                if kind := self.action_argument(start, stop):
                    report(method_start, "lookup", kind)
                    return Ref("row", kind)
            if ref.value in {"byId", "of"}:
                return Ref("row")
        return None

    def evaluate(self, start, stop, find=None):
        start, stop = self.unwrapped(start, stop)
        if start >= stop:
            return None
        def report(index, form, kind):
            if find is not None:
                find.add(Site(index, form, kind, self.spelling(start, stop)))

        index = start + 1
        if self.words[start] == "{" and self.ends.get(start) == stop - 1:
            # Only a findable literal table indexed by an action identity is a
            # legacy dispatch set. Unrelated state records use keyed reads.
            try:
                entries = named_fields(self.raw, self.ends, start)
            except ValueError:
                return None
            keys = set(entries) & KINDS
            values = []
            for name in sorted(keys):
                first, last = entries[name]
                values.append((name, scalar(self.raw[first]) if last == first + 1 else None))
            return Ref("action_map", tuple(values)) if values else None
        if self.words[start] == "(" and start in self.ends:
            index = self.ends[start] + 1
            ref = self.evaluate(start + 1, index - 1, find)
        else:
            ref = self.starting_ref(start)
        if ref and find is not None and (start, stop) not in self.assignments:
            if ref.form == "row" and ref.value:
                report(start, "named_row", ref.value)
            if ref.form == "projection" and (kind := self.registry.projections.get(ref.value)):
                report(start, "property", kind)
        while index < stop:
            word = self.words[index]
            if word in {".", ":"}:
                key = Ref("literal", self.words[index + 1])
                index += 2
                after = self.words[index] if index < len(self.words) else None
                ref = self.member(ref, key, index - 1, report, after)
            elif word == "[":
                close = self.ends[index]
                key = self.evaluate(index + 1, close)
                after = self.words[close + 1] if close + 1 < len(self.words) else None
                ref = self.member(ref, key, index, report, after)
                index = close + 1
            elif word == "(":
                ref = self.call_result(ref, index, self.arguments_at(index), report)
                index = self.ends[index] + 1
            elif self.raw[index].kind in {"string", "long"}:
                ref = self.call_result(ref, index, ((index, index + 1),), report)
                index += 1
            elif word == "{":
                following = self.ends[index] + 1
                ref = self.call_result(ref, index, ((index, following),), report)
                index = following
            else:
                return None
        return ref

    def spelling(self, start, stop):
        return " ".join(word.replace("\t", "\\t").replace("\r", "\\r").replace("\n", "\\n")
                        for word in self.words[start:stop])

    def comparison_sites(self):
        for left_start, left_stop, right_start, right_stop in self.comparisons:
            start, stop = left_start, right_stop
            left, right = (self.evaluate(left_start, left_stop),
                           self.evaluate(right_start, right_stop))
            spelling = self.spelling(start, stop)
            sides = ((left, right, left_start, left_stop), (right, left, right_start, right_stop))
            for typed, other, first, last in sides:
                if typed and typed.form == "row" and typed.value and (
                    other is None or other.form == "row"
                ):
                    yield Site(start, "identity", typed.value, spelling)
                if not other or other.form != "literal":
                    continue
                # A branch-local assignment can give kind a literal value on
                # one path. The comparison remains an action-kind branch.
                first, last = self.unwrapped(first, last)
                if self.filename in COMBAT_FILES and self.words[first:last] == ["kind"]:
                    typed = Ref("kind")
                if typed and typed.form in {"kind", "reason"}:
                    kind = other.value
                    if typed.form == "reason":
                        kind = RESULT_ALIASES.get(kind, kind)
                    if kind in KINDS:
                        yield Site(start, typed.form, kind, spelling)
                if typed and typed.form == "field":
                    kind = self.registry.single_values.get((typed.value, other.value))
                    if kind and self.registry.single_reads.get(typed.value) != kind:
                        yield Site(start, "property", kind, spelling)
                if typed and typed.form == "action_map_value":
                    kinds = [name for name, value in typed.value if value == other.value]
                    if len(kinds) == 1:
                        yield Site(start, "selector", kinds[0], spelling)

    def reject_unknown_projection(self, start, stop):
        if self.filename != REGISTRY:
            return
        root = self.evaluate(start, start + 1)
        if not root or root.form != "registry" or start + 1 == stop:
            return
        delimiter = self.words[start + 1]
        if delimiter in {".", ":"}:
            field, end = self.words[start + 2], start + 3
        elif delimiter == "[":
            close = self.ends[start + 1]
            key = self.evaluate(start + 2, close)
            field, end = key.value if key and key.form == "literal" else None, close + 1
        else:
            return
        if field not in PROJECTIONS.keys() | PUBLIC_API:
            raise ValueError(f"assigns undeclared projection {field or '<computed>'}")
        if field not in PROJECTIONS:
            return
        if end == stop and self.words[stop:stop + 3] == ["=", "{", "}"]:
            return
        if self.words[end:end + 1] == ["["] and self.ends[end] == stop - 1:
            path, following = self.path(end + 1)
            if following == stop - 1 and path[-1] in PROJECTIONS[field]:
                if self.words[stop:stop + 2] == ["=", "true"]:
                    return
        raise ValueError(f"projection {field} must be built from its declared row fields")

    def sites(self):
        found = set(self.constructors)
        found.update(self.comparison_sites())
        for start, stop in self.prefixes:
            self.evaluate(start, stop, found)
        for start, stop in sorted(self.assignments):
            self.reject_unknown_projection(start, stop)
        return found


def inventory(client):
    registry_path = client / REGISTRY
    registry = read_registry(registry_path.read_text(encoding="utf-8-sig"))
    sites = defaultdict(list)
    for path in sorted(client.parent.rglob("*.lua")):
        source = path.read_text(encoding="utf-8-sig")
        if path.name not in COMBAT_FILES and "CombatActionTypes" not in source:
            continue
        scan = CombatTypes(source, path.name, registry)
        try:
            scan.parse()
            newlines = [index for index, character in enumerate(source) if character == "\n"]
            for site in sorted(scan.sites(), key=lambda value: (value.index, value.form, value.kind)):
                if path.name == REGISTRY:
                    if registry.opening <= site.index <= registry.closing:
                        continue
                    if site.form == "property" and scan.owners[site.index] == "<file>":
                        # The registry itself must read the rows to build its
                        # declared projections. External dependencies still count.
                        continue
                owner = scan.owners[site.index]
                file, scope = ORIGINS.get((path.name, owner), (path.name, owner))
                key = file, scope, site.form, site.kind, site.words
                line = bisect_right(newlines, scan.raw[site.index].start) + 1
                sites[key].append(f"{path.name}:{line} {owner}")
        except (ValueError, IndexError) as error:
            raise ValueError(f"{path.name}: {error}") from error
    return sites


def read_ledger(path):
    header, *rows = path.read_text(encoding="utf-8").splitlines()
    if header != HEADER:
        raise ValueError(f"{path.name}: unexpected header")
    counts, reasons = Counter(), {}
    for row in rows:
        file, scope, form, kind, spelling, count, reason = row.split("\t")
        key = file, scope, form, kind, spelling
        if (key in counts or kind not in KINDS or not count.isdecimal()
                or int(count) <= 0 or not reason.strip()):
            raise ValueError(f"{path.name}: invalid entry {row!r}")
        counts[key], reasons[key] = int(count), reason
    return counts, reasons


def render(counts, reasons):
    lines = [HEADER]
    for key, count in sorted(counts.items()):
        form = key[2]
        reason = reasons.get(key, "Existing literal offer identity." if form == "constructor"
                             else "Existing combat action selection during C1–C5.")
        lines.append("\t".join((*key, str(count), reason)))
    return "\n".join(lines) + "\n"


def check_ledger(actual, sites, path, ceiling_path, digest, reduce):
    if sha256(ceiling_path.read_text(encoding="utf-8").encode("utf-8")).hexdigest() != digest:
        raise ValueError(f"the pinned {ceiling_path.name} was modified")
    ceiling, _ = read_ledger(ceiling_path)
    allowed, reasons = read_ledger(path)
    for key in sorted(allowed - ceiling):
        print(f"COMBAT_ACTION_TYPES_FAIL new or increased exception {' / '.join(key)}")
    for key in sorted(actual - allowed):
        locations = ", ".join(sites[key])
        print(f"COMBAT_ACTION_TYPES_FAIL {locations} {key[2]} {key[3]}: {key[4]}")
    if allowed - ceiling or actual - allowed:
        return False
    if reduce:
        path.write_text(render(actual, reasons), encoding="utf-8", newline="\n")
    elif actual != allowed:
        print(f"COMBAT_ACTION_TYPES_FAIL stale {path.name}. Run test_combat_action_types.py --reduce.")
        return False
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--client", type=Path, default=CLIENT)
    parser.add_argument("--exceptions", type=Path, default=EXCEPTIONS)
    parser.add_argument("--ceiling", type=Path, default=CEILING)
    parser.add_argument("--constructors", type=Path, default=CONSTRUCTORS)
    parser.add_argument("--constructor-ceiling", type=Path, default=CONSTRUCTOR_CEILING)
    parser.add_argument("--strict", action="store_true", help="Require a clean branch exception ledger")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--report", action="store_true", help="Print detected combat branches as TSV")
    mode.add_argument("--report-constructors", action="store_true", help="Print the independent offer inventory")
    mode.add_argument("--sites", action="store_true", help="Print exact source locations for detected sites")
    mode.add_argument("--reduce", action="store_true", help="Record decreases from the current ledgers")
    args = parser.parse_args()
    try:
        sites = inventory(args.client)
        branches = Counter({key: len(value) for key, value in sites.items() if key[2] != "constructor"})
        constructors = Counter({key: len(value) for key, value in sites.items() if key[2] == "constructor"})
        if args.report or args.report_constructors:
            print(render(constructors if args.report_constructors else branches, {}), end="")
            return 0
        if args.sites:
            for key, locations in sorted(sites.items()):
                print("\t".join((*key, ", ".join(locations))))
            return 0
        branches_ok = check_ledger(branches, sites, args.exceptions, args.ceiling, CEILING_SHA256, args.reduce)
        constructors_ok = check_ledger(constructors, sites, args.constructors, args.constructor_ceiling,
                                       CONSTRUCTOR_SHA256, args.reduce)
        if not branches_ok or not constructors_ok:
            return 1
        if unapproved := branches - Counter(STRICT_APPROVED):
            raise ValueError(f"strict mode found {unapproved.total()} unapproved combat action branches")
    except (OSError, ValueError, IndexError) as error:
        print(f"COMBAT_ACTION_TYPES_FAIL {error}")
        return 1
    print(f"COMBAT_ACTION_TYPES_PASS branches={branches.total()} constructors={constructors.total()}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
