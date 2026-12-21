# SPDX-License-Identifier: MIT
"""Check the named native work kit and prevent feature starters on its old host."""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys

from test_config_contract import lua_string
from test_expedition_kinds import selector
from test_kahlua_headroom import LUA_ROOT
from test_module_layers import LayerScan, named_fields, table_entries


HOST = "NativeActions"
KIT = "NativeWorkKit"
OWNER = "client/SCNativeActions.lua"
METHODS = frozenset({
    "invoke",
    "prepareWorkInventory",
    "restoreWorkInventory",
    "queueTrackedWork",
    "limitWorkWaterFill",
})
# Fire and Fishing Nets already own these independent action families.
HOST_STARTERS = {"startCampFireAction", "startFishingNetAction"}
STARTER = re.compile(r"^start[A-Z]")


class WorkKitScan(LayerScan):
    """Resolve the kit and the generic host through lexical aliases."""

    def receiver(self, index):
        if self.words[index:index + 1] == ["("]:
            slot, end = self.receiver(index + 1)
            close = self.ends.get(index)
            if slot and end == close:
                return slot, close + 1
        if self.alias(index) in {("module", HOST), ("module", KIT)}:
            return self.alias(index)[1], index + 1
        if self.namespace(index):
            slot, end = selector(self.raw, self.words, index + 1)
            if slot in {HOST, KIT}:
                return slot, end
        if self.words[index:index + 2] == ["rawget", "("]:
            args = list(self.arguments_at(index + 1))
            if len(args) == 2 and args[0][1] == args[0][0] + 1 and self.namespace(args[0][0]):
                slot = self.argument_literal(index + 1, 1)
                if slot in {HOST, KIT}:
                    return slot, self.ends[index + 1] + 1
        return None, index

    def accesses(self):
        for index, word in enumerate(self.words):
            if index and self.words[index - 1] in {".", ":"}:
                continue
            slot, end = self.receiver(index)
            if slot:
                member, _ = selector(self.raw, self.words, end)
                suffix = self.words[end:end + 1]
                if suffix == [":"]:
                    yield index, slot, self.words[end + 1], "method"
                elif member:
                    yield index, slot, member, "field"
                elif suffix == ["["]:
                    yield index, slot, None, "dynamic"
            if word not in {"rawget", "rawset", "setmetatable"} or self.words[index + 1:index + 2] != ["("]:
                continue
            args = list(self.arguments_at(index + 1))
            if not args:
                continue
            first, following = args[0]
            slot, end = self.receiver(first)
            if slot and end == following:
                member = self.argument_literal(index + 1, 1) if word != "setmetatable" else None
                yield index, slot, member, word
            elif (word == "rawset" and following == first + 1 and self.namespace(first)
                    and self.argument_literal(index + 1, 1) == KIT):
                yield index, KIT, None, "rawset"

    def namespace_target(self, start, end):
        if self.namespace(start):
            slot, following = selector(self.raw, self.words, start + 1)
            if following == end:
                return slot
        return None

    def declared_method(self, start, end, value=None):
        slot, following = self.receiver(start)
        if slot != KIT:
            return None
        member, after = selector(self.raw, self.words, following)
        if member and after == end:
            return member
        if self.words[following:following + 1] == [":"] and following + 2 == end:
            return self.words[following + 1]
        if value is not None and self.words[following:following + 1] == ["["]:
            return "<dynamic>"
        return None

    def callable_expression(self, start, end):
        return self.words[start] == "function" or (
            end == start + 1 and self.identities.get(start) in self.callable_bindings
        )

    def literal_for(self, start, end):
        if self.words[start] == "{" and self.ends[start] == end - 1:
            return start
        if end == start + 1:
            binding = self.identities.get(start)
            matches = [index for index, owner in self.tables if binding is not None and owner == binding]
            if len(matches) == 1:
                return matches[0]
        return None

    def access_errors(self):
        for index, slot, member, form in self.accesses():
            location = f"{self.filename}:{self.line(index)}"
            if form == "setmetatable":
                yield f"{location} cannot attach a metatable to {slot}"
            elif form == "rawset" and slot == KIT:
                yield f"{location} cannot mutate {KIT} with rawset"
            elif member is None:
                yield f"{location} {slot} member must be a literal"
            elif slot == KIT:
                if member not in METHODS:
                    yield f"{location} {KIT}.{member} is outside the five-method kit"
                elif form == "method":
                    yield f"{location} {KIT}.{member} takes dot-call arguments"
            elif member in METHODS:
                yield f"{location} use {KIT}.{member} instead of {HOST}.{member}"
            elif STARTER.match(member) and member not in HOST_STARTERS:
                yield f"{location} {HOST}.{member} belongs to its feature owner"

    def declaration_errors(self, filename):
        declarations = []
        bindings = []
        for start, stop, value, end in self.assignment_spans:
            if self.namespace_target(start, stop) == KIT:
                declarations.append((start, self.literal_for(value, end)))
            if member := self.declared_method(start, stop, value):
                bindings.append((start, member, self.callable_expression(value, end)))
            if self.namespace_target(start, stop) == HOST:
                slot, following = self.receiver(value)
                if slot == KIT and following == end:
                    yield f"{filename}:{self.line(start)} cannot alias {HOST} to {KIT}"
                yield from self.host_literal_errors(value, end)
        for start, stop in self.functions:
            if member := self.declared_method(start, stop):
                bindings.append((start, member, True))

        for index, _ in declarations:
            if filename != OWNER or self.depths[index] != 1:
                yield f"{filename}:{self.line(index)} only {OWNER} may declare the work kit at file scope"

        for index, member, _ in bindings:
            if filename != OWNER or self.depths[index] != 1:
                yield f"{filename}:{self.line(index)} cannot write {KIT}.{member} outside its file-scope definition"

        if filename != OWNER:
            return
        if len(declarations) != 1 or declarations[0][1] is None:
            yield f"{filename} must declare {KIT} once as a literal table"
            return

        index, opening = declarations[0]
        fields = named_fields(self, opening)
        if len(fields) != sum(1 for _ in table_entries(self, opening)):
            yield f"{filename}:{self.line(index)} {KIT} fields must be named literals"
        for member, (start, end) in fields.items():
            bindings.append((start, member, self.callable_expression(start, end)))

        seen = set()
        for position, member, callable_value in bindings:
            place = f"{filename}:{self.line(position)}"
            if member in seen:
                yield f"{place} duplicate {KIT}.{member} binding"
            seen.add(member)
            if not callable_value:
                yield f"{place} {KIT}.{member} must bind a declared function"
        missing, extra = sorted(METHODS - seen), sorted(seen - METHODS)
        if missing or extra:
            yield f"{filename} {KIT} names differ: missing={missing}, extra={extra}"

    def host_literal_errors(self, value, end):
        # The host can be written as NativeActions or { ... }. Check each
        # top-level literal arm and support a separately declared local table.
        first = index = value
        while index <= end:
            if index == end or self.words[index] in {"and", "or"}:
                if (opening := self.literal_for(first, index)) is not None:
                    for member in named_fields(self, opening):
                        if member in METHODS or STARTER.match(member) and member not in HOST_STARTERS:
                            yield f"{self.filename}:{self.line(opening)} {HOST}.{member} is outside the generic host"
                first = index + 1
            index = self.ends.get(index, index) + 1


def check(sources):
    errors = []
    if OWNER not in sources:
        errors.append(f"missing kit owner {OWNER}")
    for filename, source in sources.items():
        if filename != OWNER and HOST not in source and KIT not in source:
            continue
        try:
            scan = WorkKitScan(source, filename)
            scan.parse()
            errors.extend(scan.declaration_errors(filename))
            errors.extend(scan.access_errors())
        except (KeyError, ValueError) as error:
            errors.append(f"{filename}: {error}")
    return sorted(set(errors))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua-root", type=Path, default=LUA_ROOT)
    args = parser.parse_args()
    try:
        sources = {path.relative_to(args.lua_root).as_posix(): path.read_text(encoding="utf-8-sig")
                   for path in sorted(args.lua_root.rglob("*.lua"))}
        errors = check(sources)
    except OSError as error:
        errors = [str(error)]
    if errors:
        print(f"NATIVE_WORK_KIT_FAIL findings={len(errors)}", file=sys.stderr)
        for error in errors[:30]:
            print(f"  {error}", file=sys.stderr)
        return 1
    print(f"NATIVE_WORK_KIT_PASS methods={len(METHODS)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
