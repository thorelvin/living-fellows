# SPDX-License-Identifier: MIT
"""Check module layers, role contracts and the pinned core dependency ceiling."""

from __future__ import annotations

import argparse
from collections import Counter, defaultdict
import csv
from dataclasses import dataclass
import hashlib
import io
import json
from pathlib import Path
import sys

from test_config_contract import lua_string
from test_expedition_kinds import TripTypes, selector
from test_kahlua_headroom import LUA_ROOT, LuaScopes


LAYERS = Path(__file__).with_name("module_layers.tsv")
CEILING = Path(__file__).with_name("module_layer_ceiling.tsv")
CEILING_SHA256 = "487663efec2f78b09da7ba7a5b771ea5b518a9ec44fdd5f2bd6b731db9ceb88f"
LAYER_HEADER = ("file", "layer", "reason")
CEILING_HEADER = ("file", "function", "target", "count")
REPORT_HEADER = ("file", "function", "target", "kind", "count", "lines", "members")
NATIVE_FAMILY = {
    "SCNativeActions.lua", "SCNativeMovementActions.lua", "SCNativeTraversalActions.lua",
    "SCNativeVisualActions.lua", "SCNativeCombatActions.lua", "SCNativeFireActions.lua",
    "SCNativeWorkActions.lua", "SCNativeFishingNets.lua",
}
NAMESPACE_KEYS = {"Identity", "Modules", "State", "RoleContracts", "role", "roleProviders", "provideRole"}
ROLE_METHODS = {"role", "roleProviders", "provideRole"}
ROLE_IMPLEMENTATION = {f"SC.{name}" for name in ROLE_METHODS}
NAMESPACE_NAMES = {"SC", "LivingFellows"}
API_SHARED = "shared/LivingFellowsAPI.lua"
API_COMPOSITION = {"client/SCBootstrap.lua", "client/SCPersistence.lua", "client/SCRuntime.lua"}
API_BIND_POINTS = {("client/SCBootstrap.lua", "onInitGlobalModData"),
                   ("client/SCRuntime.lua", "runtime.start")}
API_FEATURES = {"client/SCDialogue.lua", "client/SCCompanionView.lua", "shared/SCAddonText.lua"}
API_FEATURE_MEMBERS = {
    "client/SCBanter.lua": {"budgetAllows", "spendBudget"},
    "client/SCPeople.lua": {"spawn", "spawnStatus", "find", "isSpawnFailure", "recruitmentCandidate"},
    "client/SCPeopleSetup.lua": {"visualRule"},
    "client/SCPeopleStrangers.lua": {"bindStartupRecruitment", "bindCurrentRecruitment", "leave"},
    "client/SCAddonPlayer.lua": {"think", "hurt", "dropOwner"},
    "client/SCAddonFolk.lua": {"status", "setStage", "leave"},
    "client/SCAddonGroups.lua": {"status", "place", "checkSite", "invite", "setStanding"},
    "client/SCPlaceBuildings.lua": {"find"},
    "client/SCPreparedPlaces.lua": {"prepare", "status"},
    "client/SCAddonDebug.lua": {"bindRows"},
    "client/SCUIAddonList.lua": {"bindRows"},
    "client/SCExternalNpcs.lua": {"define", "status"},
    "client/SCScenarios.lua": {"define", "current", "getContent", "setContent"},
    "client/SCQuests.lua": {"available", "bindHost", "ownerChanged"},
    "client/SCNotes.lua": {"define", "bindHost", "reference", "createKey", "readAt"},
    "client/SCAddonBody.lua": {"setLimp"},
    "client/SCCompanionAdjust.lua": {"adjust"},
    "client/SCCompanionLife.lua": {"sendAway", "zombify"},
    "client/SCCompanionExchange.lua": {"list", "exchange", "status"},
    "client/SCCompanionControl.lua": {"moveTo", "moveStatus", "stopMove", "order", "emote", "dropOwner", "remember"},
    "client/SCPlaces.lua": {"watch", "unwatch", "inspect", "door", "stove", "describe", "dropOwner", "warmStreets",
                            "trackZone", "zoneStatus", "stopZone", "captureZones", "resetZones", "zonesSaved"},
    "client/SCPeopleEscort.lua": {"start", "stop", "status", "dropOwner", "isEscorted"},
    "client/SCAddonStandoff.lua": {"start", "stop", "status", "dropOwner"},
    "client/SCPlaceClearing.lua": {"start", "status", "dropOwner"},
    "client/SCPlaceProtection.lua": {"start", "release", "status", "dropOwner"},
    "client/SCAddonDialogue.lua": {"bind", "bindTopic", "open", "readiness", "dropOwner", "atStop", "say"},
    "client/SCAddonScenes.lua": {"start", "stop", "status", "dropOwner"},
    "client/SCInteractions.lua": {"register"},
    "client/SCContextMenu.lua": {"group", "action"},
    "client/SCCommands.lua": {"issue", "peekExisting"},
    "client/SCPatientCare.lua": {"read"},
    "client/SCRescue.lua": {"status", "offerCandidate", "bindOffers", "fullRecruit"},
    "client/SCRescueOffers.lua": {"bind", "request", "cancel"},
    "client/SCRuntime.lua": {"frameSerial"},
    "client/SCDecision.lua": {"define", "bindAddonOffers"},
}


@dataclass(frozen=True)
class Role:
    kind: str
    members: tuple[str, ...]
    order: tuple[str, ...]
    values: tuple[str, ...]


def table_entries(scan, opening):
    index = first = opening + 1
    close = scan.ends[opening]
    while index < close:
        if scan.words[index] in {",", ";"}:
            if first < index:
                yield first, index
            first = index + 1
        if scan.words[index] == "function":
            # Anonymous function bodies can contain commas and table fields.
            index = scan.function_ends[index]
        else:
            index = scan.ends.get(index, index) + 1
    if first < close:
        yield first, close


def named_fields(scan, opening):
    fields = {}
    for start, stop in table_entries(scan, opening):
        if scan.words[start + 1:start + 2] == ["="]:
            key, value = scan.words[start], start + 2
        elif scan.words[start:start + 1] == ["["] and scan.words[start + 2:start + 4] == ["]", "="]:
            key, value = lua_string(scan.raw[start + 1]), start + 4
        else:
            continue
        if key is not None:
            if key in fields:
                raise ValueError(f"duplicate key {key!r} at line {scan.line(start)}")
            fields[key] = value, stop
    return fields


class LayerScan(TripTypes):
    """Observe resolved lexical names, including aliases local to a Lua function."""

    def __init__(self, source, filename):
        super().__init__(source, filename)
        self.depths = []
        self.identities = {}
        self.exports = {}
        self.tables = []
        self.callable_bindings = set()
        self.function_ends = {}
        self.functions = []
        self.assignment_spans = []
        self.provider_loops = {}

    def take(self):
        self.depths.append(len(self.blocks))
        return super().take()

    def declare(self, names):
        super().declare(names)
        if loop := self.provider_loops.get(self.index):
            owner, role = loop
            self.values[self.binding(owner)] = "role-owner", role

    def record_provider_loop(self):
        # Match the second variable in for _, owner in ipairs(SC.roleProviders("role")).
        start = self.index
        if (self.words[start + 2:start + 3] != [","]
                or self.words[start + 4:start + 7] != ["in", "ipairs", "("]):
            return
        owner = self.words[start + 3]
        outer = start + 6
        argument = outer + 1
        if not self.namespace(argument):
            return
        method, opening = selector(self.raw, self.words, argument + 1)
        close = self.ends[outer]
        if (method != "roleProviders" or self.words[opening:opening + 1] != ["("]
                or self.ends[opening] + 1 != close or self.words[close + 1:close + 2] != ["do"]):
            return
        if role := self.argument_literal(opening, 0):
            self.provider_loops[close + 2] = owner, role

    def reference(self, name):
        super().reference(name)
        self.identities[self.index - 1] = self.binding(name)

    def line(self, index):
        return self.tokens[index][1]

    def namespace(self, start):
        return self.words[start] in NAMESPACE_NAMES or self.references.get(start) == ("namespace", "")

    def step_value(self, start, stop):
        fields, end, opening = self.call(start)
        if self.namespace(start):
            if (stop == start + 4 and self.words[start + 1] == "[" and self.words[start + 3] == "]"
                    and (owner := self.references.get(start + 2)) and owner[0] == "role-owner"):
                return "role", owner[1]
            if len(fields) == 1 and end == stop:
                return "namespace", ""
            if len(fields) == 2 and opening is None and end == stop:
                return "module", fields[1]
            if len(fields) == 2 and fields[1] == "role" and opening is not None and end == stop:
                if role := self.argument_literal(opening, 0):
                    return "role", role
        if fields == ["rawget"] and opening is not None and end == stop:
            args = list(self.arguments_at(opening))
            if len(args) == 2 and args[0][1] == args[0][0] + 1 and self.namespace(args[0][0]):
                if slot := self.argument_literal(opening, 1):
                    return "module", slot
        if len(fields) == 1 and opening is None and end == stop:
            return self.references.get(start)
        return None

    def static_value(self, start, stop):
        while self.words[start] == "(" and self.ends.get(start) == stop - 1:
            start, stop = start + 1, stop - 1
        value = self.step_value(start, stop)
        if value:
            return value
        # A guarded local alias still names the same module.
        parts = [start]
        index = start
        while index < stop:
            if self.words[index] in {"and", "or"}:
                parts.extend((index, index + 1))
            index = self.ends.get(index, index) + 1
        parts.append(stop)
        for first, following in reversed(list(zip(parts[::2], parts[1::2]))):
            if value := self.step_value(first, following):
                return value
            # `... or nil` retains the other arm's kind. A function call or
            # computed fallback does not prove that its result is a role table.
            if (first == start or self.words[first - 1] != "or" or following != first + 1
                    or self.words[first] not in {"nil", "false"}):
                break
        return None

    def statement(self):
        if self.peek() == "for":
            self.record_provider_loop()
        if self.peek() in {"local", "function"}:
            if self.peek() == "local" and self.peek(1) == "function":
                index = self.index + 2
                super().statement()
                self.callable_bindings.add(self.binding(self.words[index]))
                return
            return super().statement()
        if self.peek() in {"if", "while", "for", "repeat", "do", "return", "break", ";"}:
            return LuaScopes.statement(self)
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
        for (start, stop), (value, end) in zip(targets, values):
            self.assignment_spans.append((start, stop, value, end))
            fields, following = self.path(start)
            if following != stop:
                continue
            if len(fields) == 1 and (binding := self.binding(fields[0])) is not None:
                if tag := self.static_value(value, end):
                    self.values[binding] = tag
                if self.words[value] == "function":
                    self.callable_bindings.add(binding)
            if len(fields) == 2 and self.namespace(start) and end == value + 1:
                binding = self.identities.get(value)
                if binding is not None:
                    self.exports[binding] = fields[1]

    def bind_values(self, names):
        first = len(self.tables)
        start = self.index
        super().bind_values(names)
        if self.words[start:start + 2] == ["=", "function"] and names:
            self.callable_bindings.add(self.binding(names[0]))
        if self.words[start:start + 2] == ["=", "{"] and len(self.tables) > first and names:
            opening, _ = self.tables[first]
            self.tables[first] = opening, self.binding(names[0])

    def constructor(self):
        self.tables.append((self.index, None))
        super().constructor()

    def function(self, name, method=False):
        index = self.index
        super().function(name, method)
        # The parser arrives at the parameter '(' after reading the name.
        start = index - 1
        while self.words[start] != "function":
            start -= 1
        self.function_ends[start] = self.index
        if name and self.words[start + 1] != "(":
            self.functions.append((start + 1, index))

    def alias(self, index):
        value = self.references.get(index)
        if value:
            return value
        if slot := self.exports.get(self.identities.get(index)):
            return "module", slot
        return None

    def literal_argument(self, opening, position, method):
        value = self.argument_literal(opening, position)
        if value is None:
            raise ValueError(f"{self.filename}:{self.line(opening)} {method} needs a literal argument")
        return value

    def namespace_access(self, index):
        if self.namespace(index):
            slot, pos = selector(self.raw, self.words, index + 1)
            return slot, pos
        if self.words[index:index + 2] == ["rawget", "("]:
            args = list(self.arguments_at(index + 1))
            if len(args) == 2 and args[0][1] == args[0][0] + 1 and self.namespace(args[0][0]):
                return self.argument_literal(index + 1, 1), self.ends[index + 1] + 1
        return None, index

    def module_accesses(self):
        for index, token in enumerate(self.raw):
            if token.kind != "name" or index and self.words[index - 1] in {".", ":"}:
                continue
            owner = self.owners[index]
            if self.filename == "SCNamespace.lua" and owner in ROLE_IMPLEMENTATION:
                continue
            slot, end = self.namespace_access(index)
            internal = self.filename == "SCNamespace.lua" and owner == "<file>" and slot == "_roleRegistry"
            if slot and slot not in NAMESPACE_KEYS and not internal:
                yield owner, self.line(index), slot, selector(self.raw, self.words, end)[0], False
            if token.text != "require":
                continue
            argument = index + 1
            if self.words[argument:argument + 1] == ["("]:
                argument += 1
            elif self.words[argument:argument + 1] == [","] and self.words[max(0, index - 2):index] == ["pcall", "("]:
                argument += 1
            if argument < len(self.raw) and (module := lua_string(self.raw[argument])):
                name = Path(module.replace("\\", "/")).stem
                if name.startswith("SC") or name.casefold() == "livingfellowsapi":
                    yield owner, self.line(index), module, None, True

    def member_at(self, index):
        if self.words[index:index + 1] == [":"]:
            return self.words[index + 1]
        return selector(self.raw, self.words, index)[0]

    def alias_members(self):
        for index, reference in self.references.items():
            if not isinstance(reference, tuple) or reference[0] not in {"module", "role"}:
                continue
            member = self.member_at(index + 1)
            if member:
                yield self.owners[index], self.line(index), *reference, member

    def role_accesses(self):
        """Yield declaration and use sites with any directly selected member."""
        for index, token in enumerate(self.raw):
            if token.kind != "name" or index and self.words[index - 1] in {".", ":", "function"}:
                continue
            if not self.namespace(index):
                continue
            method, opening = selector(self.raw, self.words, index + 1)
            if method not in ROLE_METHODS or self.words[opening:opening + 1] != ["("]:
                continue
            owner = self.owners[index]
            if self.filename == "SCNamespace.lua" and owner in ROLE_IMPLEMENTATION:
                continue
            role = self.literal_argument(opening, 0, method)
            if method == "provideRole":
                provider = self.literal_argument(opening, 1, method)
                yield method, role, provider, self.line(index), owner, self.depths[index]
            else:
                member = self.member_at(self.ends[opening] + 1)
                yield method, role, member, self.line(index), owner, self.depths[index]

    def owned_namespace_fields(self, start, end, slot):
        fields, following = self.path(start)
        if following + 2 == end and self.words[following] == ":":
            fields.append(self.words[following + 1])
            following = end
        if following != end:
            return None
        if len(fields) == 3 and self.namespace(start) and fields[1] == slot:
            return fields[-1]
        if len(fields) == 2 and self.alias(start) == ("module", slot):
            return fields[-1]
        return None

    def provider_fields(self, slot):
        members = set()
        values = set()
        for start, stop in self.functions:
            if member := self.owned_namespace_fields(start, stop, slot):
                members.add(member)
        for start, stop, value, end in self.assignment_spans:
            if member := self.owned_namespace_fields(start, stop, slot):
                callable_value = (self.words[value] == "function"
                                  or end == value + 1 and self.identities.get(value) in self.callable_bindings)
                (members if callable_value else values).add(member)
            fields, following = self.path(start)
            if (following == stop and len(fields) == 2 and fields[1] == slot and self.namespace(start)
                    and self.words[value] == "{"):
                for member, (entry, _) in named_fields(self, value).items():
                    (members if self.words[entry] == "function" else values).add(member)
        for opening, binding in self.tables:
            if binding is None or self.exports.get(binding) != slot:
                continue
            for member, (entry, _) in named_fields(self, opening).items():
                (members if self.words[entry] == "function" else values).add(member)
        return members, values


def string_list(scan, field, label):
    start, stop = field
    if scan.words[start] != "{" or scan.ends[start] != stop - 1:
        raise ValueError(f"{label} must be a literal list")
    result = []
    for first, end in table_entries(scan, start):
        member = lua_string(scan.raw[first]) if end == first + 1 else None
        if not member or member in result:
            raise ValueError(f"{label} has an invalid or duplicate entry")
        result.append(member)
    if not result:
        raise ValueError(f"{label} is empty")
    return tuple(result)


def read_roles(scan):
    contracts = {}
    for first, stop, value, end in scan.assignment_spans:
        path, following = scan.path(first)
        if following != stop or len(path) < 2 or path[1] != "RoleContracts" or not scan.namespace(first):
            continue
        index = value
        while index < end and scan.words[index] != "{":
            index = scan.ends.get(index, index) + 1
        if index == end or scan.ends[index] != end - 1:
            raise ValueError("SC.RoleContracts must contain a literal table")
        entries = named_fields(scan, index) if len(path) == 2 else {path[2]: (index, end)}
        for name, (opening, close) in entries.items():
            if name in contracts:
                raise ValueError(f"duplicate role contract {name!r}")
            if scan.words[opening] != "{" or scan.ends[opening] != close - 1:
                raise ValueError(f"role {name!r} must have a literal table")
            fields = named_fields(scan, opening)
            value_at, following = fields.get("kind", (opening, opening))
            kind = lua_string(scan.raw[value_at]) if following == value_at + 1 else None
            if kind not in {"single", "list"} or "members" not in fields:
                raise ValueError(f"role {name!r} must declare its kind and members")
            members = string_list(scan, fields["members"], f"role {name!r} members")
            order = ()
            if kind == "list":
                if "order" not in fields:
                    raise ValueError(f"list role {name!r} must declare its provider order")
                order = string_list(scan, fields["order"], f"role {name!r} provider order")
            elif "order" in fields:
                raise ValueError(f"single role {name!r} cannot declare a provider order")
            values = ()
            if "values" in fields:
                if kind != "single":
                    raise ValueError(f"list role {name!r} cannot declare value properties")
                values = string_list(scan, fields["values"], f"role {name!r} values")
                if set(values).intersection(members):
                    raise ValueError(f"role {name!r} repeats a member in its values")
            contracts[name] = Role(kind, members, order, values)
    return contracts


def read_layers(path, files):
    with path.open(encoding="utf-8-sig", newline="") as stream:
        rows = csv.reader(stream, delimiter="\t")
        if tuple(next(rows, ())) != LAYER_HEADER:
            raise ValueError(f"{path.name}: expected {LAYER_HEADER}")
        layers = {}
        for filename, layer, reason in rows:
            if filename in layers or filename not in files or layer not in {"core", "composition", "feature", "api"} or not reason.strip():
                raise ValueError(f"{path.name}: invalid layer row for {filename!r}")
            layers[filename] = layer
    return layers


def load_sources(root, layer_table):
    files = {p.relative_to(root).as_posix(): p for p in sorted(root.rglob("*.lua"))}
    if not files:
        raise ValueError(f"no Lua source files under {root}")
    layers = read_layers(layer_table, files)
    paths = {}
    for filename, path in sorted(files.items(), key=lambda item: ("shared" not in item[1].parts, item[0])):
        if path.stem.startswith("SC"):
            paths.setdefault(path.stem, filename)
    if "client/SCNativeActions.lua" in files:
        paths["SCNativeWorkKit"] = "client/SCNativeActions.lua"
    if API_SHARED in files:
        for slot in ("LivingFellowsAPI", "SCAPI", "SCApiHost"):
            paths[slot] = API_SHARED
    return files, layers, paths


def layer_inventory(root, layer_table):
    files, layers, paths = load_sources(root, layer_table)
    observations = defaultdict(list)
    members = defaultdict(set)
    errors = []
    scans = {}

    def target_for(token, required):
        module = Path(token.replace("\\", "/")).stem if required else f"SC{token}"
        return paths.get(module)

    for filename, lua in files.items():
        code = lua.read_text(encoding="utf-8-sig")
        if (layers.get(filename) != "core"
                and not any(name in code for name in (*ROLE_METHODS, "RoleContracts"))):
            continue
        scan = LayerScan(code, lua.name)
        scan.parse()
        scans[filename] = scan
        if layers.get(filename) != "core":
            continue
        for owner, line, slot, member, required in scan.module_accesses():
            target = target_for(slot, required)
            if target is None:
                errors.append(f"{filename}:{line} {owner} names unresolved module {slot}")
                continue
            target_layer = layers.get(target, "feature")
            if target_layer == "core":
                continue
            key = filename, owner, target
            observations[key].append(line)
            if member:
                members[key].add(member)
        for owner, _, kind, slot, member in scan.alias_members():
            if kind == "module" and (target := target_for(slot, False)):
                key = filename, owner, target
                if key in observations:
                    members[key].add(member)
    errors.extend(api_layer_errors(files, layers, scans, target_for))
    return (files, layers, paths, scans, observations, members, errors)


def api_layer_errors(files, layers, scans, target_for):
    if API_SHARED not in files and "api" not in layers.values():
        return []
    # Reuse the lifecycle scanner so aliased listeners follow the same
    # literal-name rules as all existing senders.
    from test_lifecycle_inventory import LifecycleScan, declared_contracts

    public = {name for name, contract in declared_contracts(
        files["shared/SCLifecycle.lua"]).items() if contract[1]}
    errors = []
    for filename, lua in files.items():
        here = layers.get(filename, "feature")
        belongs = filename == API_SHARED or filename.startswith(("client/SCApi", "shared/SCApi"))
        if belongs != (here == "api"):
            errors.append(f"{filename}: API modules must use the api layer")
        code = lua.read_text(encoding="utf-8-sig")
        if here == "api" or "api" in code.casefold():
            scan = scans.get(filename)
            if scan is None:
                scan = LayerScan(code, lua.name)
                scan.parse()
                if here == "api":
                    scans[filename] = scan
            for owner, line, slot, member, required in scan.module_accesses():
                target = target_for("LivingFellowsAPI" if required and
                                    Path(slot.replace("\\", "/")).stem.casefold() == "livingfellowsapi"
                                    else slot, required)
                there = layers.get(target, "feature")
                location = f"{filename}:{line} {owner}"
                if here != "api" and there == "api":
                    allowed = (filename in API_COMPOSITION and owner == "<file>" if required
                               else (filename, owner) in API_BIND_POINTS)
                    # The Solo menu can read declarations before a world exists.
                    if not required and filename == "client/SCBootstrap.lua" and owner == "installStoryMenu":
                        allowed = slot == "ApiHost" and member == "previewScenarios"
                    if not required and filename == "client/SCSupport.lua" and owner == "support.summary":
                        allowed = (slot == "API" and member is None
                                   or slot == "ApiHost" and member in {None, "appendSupportSummary"})
                    if not allowed:
                        errors.append(f"{location}: only composition bind points may access the API ({slot})")
                elif here == "api" and there not in {"api", "core"} and target not in API_FEATURES:
                    allowed = API_FEATURE_MEMBERS.get(target)
                    if allowed is None or member is not None and member not in allowed:
                        errors.append(f"{location}: API names a feature outside its contract ({slot})")
            if here == "api":
                for owner, line, kind, slot, member in scan.alias_members():
                    allowed = API_FEATURE_MEMBERS.get(target_for(slot, False)) if kind == "module" else None
                    if allowed is not None and member not in allowed:
                        errors.append(f"{filename}:{line} {owner}: API names an unsupported {slot} member ({member})")
        if here != "api" and "Lifecycle" in code and any(event in code for event in public):
            lifecycle = LifecycleScan(code, filename)
            lifecycle.parse()
            for site in lifecycle.sites():
                if site.method == "on" and site.event in public:
                    errors.append(f"{filename}:{site.line}: only API modules may listen to public event {site.event}")
    return errors


def role_errors(files, layers, paths, scans):
    contracts = read_roles(scans[paths["SCNamespace"]])
    providers = defaultdict(list)
    consumers = set()
    errors = []
    for filename, scan in scans.items():
        for method, role_name, member, line, owner, depth in scan.role_accesses():
            location = f"{filename}:{line} {owner}"
            contract = contracts.get(role_name)
            if contract is None:
                errors.append(f"{location} {method} names undeclared role {role_name!r}")
                continue
            if method == "provideRole":
                providers[role_name].append(member)
                expected = paths.get(f"SC{member}")
                if filename != expected or depth != 1:
                    errors.append(f"{location} must register {role_name!r} at file scope in {expected or member}")
                continue
            consumers.add(filename)
            expected = "single" if method == "role" else "list"
            if contract.kind != expected:
                errors.append(f"{location} {method} needs a {expected} role for {role_name!r}")
            if layers.get(filename) in {"core", "api"} and member and member not in contract.members and member not in contract.values:
                errors.append(f"{location} uses undeclared member {role_name}.{member}")
        if layers.get(filename) in {"core", "api"}:
            for owner, line, kind, role_name, member in scan.alias_members():
                contract = contracts.get(role_name)
                if kind == "role" and contract and member not in contract.members and member not in contract.values:
                    errors.append(f"{filename}:{line} {owner} uses undeclared member {role_name}.{member}")
    for role_name, contract in contracts.items():
        actual = providers[role_name]
        if contract.kind == "single":
            if len(actual) != 1:
                errors.append(f"role {role_name!r} needs exactly one provider, found {len(actual)}")
        elif Counter(actual) != Counter(contract.order):
            errors.append(f"role {role_name!r} needs exactly one provider per ordered owner")
        for provider in sorted(set(actual)):
            owner_file = paths.get(f"SC{provider}")
            if owner_file is None:
                continue
            if owner_file not in scans:
                scan = LayerScan(files[owner_file].read_text(encoding="utf-8-sig"), files[owner_file].name)
                scan.parse()
            else:
                scan = scans[owner_file]
            declared_members, declared_values = scan.provider_fields(provider)
            missing = set(contract.members) - declared_members
            if missing:
                errors.append(f"{owner_file} provider {provider} lacks function members for {role_name!r}: "
                              + ", ".join(sorted(missing)))
            missing_values = set(contract.values) - declared_values
            if missing_values:
                errors.append(f"{owner_file} provider {provider} lacks value properties for {role_name!r}: "
                              + ", ".join(sorted(missing_values)))
    return contracts, consumers, errors


def render(header, rows):
    output = io.StringIO(newline="")
    writer = csv.writer(output, delimiter="\t", lineterminator="\n")
    writer.writerow(header)
    writer.writerows(rows)
    return output.getvalue()


def pinned_ceiling(path):
    # Git can convert line endings on Windows. Pin the committed LF payload.
    payload = path.read_bytes().replace(b"\r\n", b"\n")
    if hashlib.sha256(payload).hexdigest() != CEILING_SHA256:
        raise ValueError(f"{path.name}: SHA-256 differs from the pinned core dependency ceiling")
    rows = csv.reader(io.StringIO(payload.decode("utf-8")), delimiter="\t")
    if tuple(next(rows, ())) != CEILING_HEADER:
        raise ValueError(f"{path.name}: expected {CEILING_HEADER}")
    counts = Counter()
    for file, owner, target, count in rows:
        key = file, owner, target
        if key in counts or not count.isdecimal() or int(count) < 1:
            raise ValueError(f"{path.name}: invalid ceiling count for {file} {owner} {target}")
        counts[key] = int(count)
    return counts


def group_errors(groups, consumers):
    if consumers and not groups:
        return ["missing actual Lua group manifest for role consumers"]
    errors = []
    consumer_names = {name.casefold() for name in consumers}
    basenames = {Path(name).name for name in consumer_names}
    for group in groups:
        namespace = False
        resets = {name.casefold() for name in group.get("resets", ())}
        for item in group["files"]:
            path = item.replace("\\", "/").casefold()
            module = path.rsplit("/livingfellows/42/media/lua/", 1)[-1]
            name = Path(path).name
            if name in resets:
                namespace = False
            if name == "scnamespace.lua":
                namespace = True
            elif (module in consumer_names or module == name and name in basenames) and not namespace:
                errors.append(f"test group {group['id']} loads {name} before SCNamespace.lua")
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=LUA_ROOT)
    parser.add_argument("--layers", type=Path, default=LAYERS)
    parser.add_argument("--ceiling", type=Path, default=CEILING)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--report", action="store_true")
    modes.add_argument("--ceiling-report", action="store_true")
    manifests = parser.add_mutually_exclusive_group()
    manifests.add_argument("--groups-file", type=Path)
    manifests.add_argument("--groups-stdin", action="store_true")
    args = parser.parse_args()
    try:
        files, layers, paths, scans, observations, members, errors = layer_inventory(args.root, args.layers)
        actual = Counter({key: len(lines) for key, lines in observations.items()
                          if layers.get(key[2]) != "composition"})
        if errors:
            for error in sorted(set(errors)):
                print(f"MODULE_LAYERS_FAIL {error}")
            return 1
        if args.report:
            rows = []
            for key, lines in sorted(observations.items()):
                file, _, target = key
                kind = ("composition" if layers.get(target) == "composition" else
                        "native" if Path(file).name in NATIVE_FAMILY else "engine")
                rows.append((*key, kind, len(lines), ",".join(map(str, sorted(set(lines)))),
                             ",".join(sorted(members[key]))))
            print(render(REPORT_HEADER, rows), end="")
            return 0
        if args.ceiling_report:
            print(render(CEILING_HEADER, ((*key, actual[key]) for key in sorted(actual))), end="")
            return 0
        ceiling = pinned_ceiling(args.ceiling)
        if ceiling:
            errors.append("core dependency ceiling must be empty")
        for key, excess in sorted((actual - ceiling).items()):
            file, owner, target = key
            lines = ",".join(map(str, sorted(set(observations[key]))))
            errors.append(f"{file}:{lines} {owner} names {target} {actual[key]} time(s), exceeding ceiling by {excess}")
        for (file, owner, target), _ in sorted((ceiling - actual).items()):
            errors.append(f"{file} {owner} names {target}: lower its pinned ceiling to {actual[file, owner, target]}")
        contracts, consumers, roles = role_errors(files, layers, paths, scans)
        errors.extend(roles)
        if args.groups_file:
            groups = json.loads(args.groups_file.read_text(encoding="utf-8-sig"))
        elif args.groups_stdin:
            groups = json.loads(sys.stdin.buffer.read().decode("utf-8-sig"))
        else:
            groups = []
        providers = {filename for filename, scan in scans.items()
                     if any(access[0] == "provideRole" for access in scan.role_accesses())}
        errors.extend(group_errors(groups, consumers | providers))
        if errors:
            for error in sorted(set(errors)):
                print(f"MODULE_LAYERS_FAIL {error}")
            return 1
        native = sum(count for (file, _, _), count in actual.items() if Path(file).name in NATIVE_FAMILY)
        native_sites = sum(Path(file).name in NATIVE_FAMILY for file, _, _ in actual)
        print(f"MODULE_LAYERS_PASS core={sum(layer == 'core' for layer in layers.values())} "
              f"engine_sites={len(actual) - native_sites} engine_references={actual.total() - native} "
              f"native_sites={native_sites} native_references={native} "
              f"roles={len(contracts)} consumers={len(consumers)} groups={len(groups)} "
              f"api={sum(layer == 'api' for layer in layers.values())}")
        return 0
    except (OSError, ValueError, KeyError) as error:
        print(f"MODULE_LAYERS_FAIL {error}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
