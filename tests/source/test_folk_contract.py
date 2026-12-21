# SPDX-License-Identifier: MIT
"""Freeze the authored Folk definitions and the contract their owners implement."""

from __future__ import annotations

import argparse
import difflib
from pathlib import Path

from custody_registrations import literal_token, members, named_fields, nesting, tokenize
from test_config_contract import lua_string
from test_engine_call_names import LuaCalls, lua_sources
from test_folk_registry import definition_ids, named_functions


ROOT = Path(__file__).resolve().parents[2]
REGISTRY = "SCOddballs"
RADIO = "SCOddballDistressRadio"
AUTHORED_OWNER = "<definition owner>"
STORY_RULES = "<story rules>"
DEFINITION_RESOLVERS = {"moduleFor", "behaviorForDefinition"}


def definitions(tokens):
    ends = nesting(tokens)
    opening, _, _ = definition_ids(tokens, ends)
    for first, _ in members(tokens, ends, opening):
        fields = named_fields(tokens, ends, first)
        folk_id = lua_string(literal_token(tokens, fields.get("id"), "Folk definition ID"))
        owner = lua_string(literal_token(tokens, fields.get("module"), "Folk module"))
        if owner is None:
            raise ValueError(f"{folk_id}: expected a literal Folk module name")
        yield folk_id, owner, tuple(sorted(fields))


def namespace(words, index):
    if words[index:index + 2] in (["SC", "."], ["LivingFellows", "."]):
        return words[index + 2]
    return None


def return_aliases(words, modules):
    """Only a whole returned module table makes the local helper a receiver."""
    result = {}
    for index, word in enumerate(words):
        if word != "local" or words[index + 1:index + 2] != ["function"]:
            continue
        if words[index + 3:index + 6] != ["(", ")", "return"]:
            continue
        owner = namespace(words, index + 6)
        if owner in modules and words[index + 9:index + 10] == ["end"]:
            result[words[index + 2]] = owner
    return result


class FolkSource(LuaCalls):
    """Track member reads on known Folk receivers using Lua's local bindings."""

    def __init__(self, source, stem, modules, check_contract=False):
        super().__init__(source)
        self.stem = stem
        self.check_contract = check_contract
        self.modules = modules
        self.owner = stem[2:] if stem.startswith("SC") else None
        self.getters = return_aliases(self.words, modules)
        self.values = {}
        self.initializers = {}
        self.assignments = []
        self.receivers = {}
        self.reaches = set()

    def declare(self, names):
        super().declare(names)
        if (self.check_contract and self.stem == "SCFactions"
                and self.current.identity == "encounterSaveValid"
                and list(names) == ["rules", "story", "path"]):
            # The restore helper receives an already-resolved story policy.
            self.receivers[self.binding("rules")] = STORY_RULES

    def read_initializers(self, names):
        spans = []
        while True:
            start = self.index
            self.expression(names[len(spans)] if len(spans) < len(names) else None)
            spans.append((start, self.index))
            if not self.accept(","):
                return spans

    def save_initializers(self, names, spans):
        for index, name in enumerate(names):
            binding = self.binding(name)
            if binding is None:
                continue
            self.receivers.pop(binding, None)
            if index < len(spans):
                start, end = spans[index]
                self.initializers[(self.current.identity, name)] = (start, end)
                owner = self.expression_receiver(start, end)
            elif (self.stem == RADIO and index == 1 and spans
                  and self.words[spans[0][0]:spans[0][0] + 2] == ["registered", "("]):
                # registered(story) returns its registration and resolved Folk module.
                owner = AUTHORED_OWNER
            else:
                owner = None
            if owner is not None:
                self.receivers[binding] = owner

    def local_assignment(self):
        self.expect("local")
        names = self.names()
        spans = self.read_initializers(names) if self.accept("=") else []
        self.declare(names)
        self.save_initializers(names, spans)

    def expressions(self, names=()):
        spans = self.read_initializers(names)
        if names:
            self.assignments.extend(
                (self.current.identity, name, span) for name, span in zip(names, spans)
                if name and "." in name
            )
            self.save_initializers(names, spans)

    def expression_receiver(self, start, end):
        # A guarded lookup can put the receiver after a Boolean operand.
        owners = set()
        while start < end:
            if start in self.values:
                stop, owner = self.values[start]
                if owner is not None:
                    owners.add(owner)
                start = stop
            elif start in self.ends:
                start = self.ends[start] + 1
            else:
                start += 1
        if len(owners) == 1:
            return owners.pop()
        return None

    def note(self, owner, field, route):
        if owner is not None and owner != self.owner:
            self.reaches.add((owner, field, f"{self.stem}.{self.current.identity}", route))

    def member(self, owner, path, field):
        if field is not None:
            called = self.check_contract and self.peek() in {"(", "{", "<string>"}
            self.note(owner, field, "call" if called else "member")
        if path in {"SC", "LivingFellows"} and field in self.modules:
            return field
        if self.check_contract and owner not in (None, STORY_RULES) and field == "storyRules":
            return STORY_RULES
        return None

    def check_dynamic_member(self, owner, names, line):
        if not self.check_contract or owner is None:
            return
        literal_dispatchers = {
            (REGISTRY, "callModule", AUTHORED_OWNER): ["methodName"],
            (REGISTRY, "roomGuard", "OddballRoomGuard"): ["method"],
            ("SCFactions", "storyCallback", STORY_RULES): ["name"],
        }
        if literal_dispatchers.get((self.stem, self.current.identity, owner)) == names:
            return
        raise ValueError(f"line {line}: {self.current.identity} dynamically reads a Folk member")

    def prefix(self):
        start = self.index
        path, owner = None, None
        if self.accept("("):
            expr = self.index
            self.expression()
            owner = self.expression_receiver(expr, self.index)
            self.expect(")")
        else:
            path = self.name()
            self.reference(path)
            owner = self.receivers.get(self.binding(path))
        while True:
            if self.accept("["):
                expr = self.index
                self.expression()
                field = lua_string(self.raw[expr]) if self.index == expr + 1 else None
                lookup = self.words[expr:self.index]
                if field is None:
                    self.check_dynamic_member(owner, lookup, self.tokens[expr][1])
                self.expect("]")
                if (path == "SC" and self.stem == REGISTRY
                        and lookup in (["definition", ".", "module"], ["carDefinition", ".", "module"])):
                    owner = AUTHORED_OWNER
                else:
                    owner = self.member(owner, path, field)
                path = None
            elif self.accept("."):
                field = self.name()
                owner = self.member(owner, path, field)
                path = f"{path}.{field}" if path else None
            elif self.accept(":"):
                self.note(owner, self.name(), "call" if self.check_contract else "member")
                self.call_arguments()
                path, owner = None, None
            elif self.peek() in {"(", "{", "<string>"}:
                args = self.call_arguments()
                if self.stem == REGISTRY and path in {"callModule", "roomGuard"}:
                    self.record_dispatch(path, args, start)
                if self.check_contract and self.stem == "SCFactions":
                    if path in {"storyCallback", "storyHook"}:
                        self.record_dispatch(path, args, start)
                owner = self.getters.get(path)
                if self.stem == REGISTRY and path in DEFINITION_RESOLVERS:
                    owner = AUTHORED_OWNER
                if self.check_contract and (
                    path in {"SC.Oddballs.storyRules", "LivingFellows.Oddballs.storyRules"}
                    or self.stem == REGISTRY and path == "Oddballs.storyRules"
                ):
                    owner = STORY_RULES
                path = None
            else:
                self.values[start] = (self.index, owner)
                return path

    def record_dispatch(self, path, args, start):
        index = 0 if path == "roomGuard" else 1
        if len(args) <= index:
            self.error(f"{path} has no method argument")
        argument = args[index]
        name = lua_string(self.raw[argument.start]) if argument.end == argument.start + 1 else None
        if name is None:
            # The SCFactions dispatcher forwards the second parameter verbatim
            # to the lookup helper. Its own callers provide the checked names.
            if (self.stem == "SCFactions" and self.current.identity == "storyHook"
                    and path == "storyCallback" and argument.binding == self.binding("name")):
                return
            line = self.tokens[start][1]
            raise ValueError(f"line {line}: {path} requires a literal Folk hook")
        owners = {"callModule": AUTHORED_OWNER, "roomGuard": "OddballRoomGuard"}
        owner = owners.get(path, STORY_RULES)
        self.note(owner, name, path)


def owner_aliases(parsed, owner):
    names = {f"SC.{owner}", f"LivingFellows.{owner}"}
    words = parsed.words
    for index, word in enumerate(words):
        if word == "local" and words[index + 2:index + 6] == ["=", "SC", ".", owner]:
            names.add(words[index + 1])
        elif (namespace(words, index) == owner and words[index + 3:index + 4] == ["="]
              and parsed.raw[index + 4].kind == "name"
              and words[index + 5:index + 6] not in (["."], ["["], ["("])):
            names.add(words[index + 4])
    return names


def owner_exports(parsed, owner, movement):
    words, raw = parsed.words, parsed.raw
    aliases = owner_aliases(parsed, owner)
    functions = list(named_functions(raw))
    local_functions = {name for start, _, name in functions if words[start - 1] == "local"}
    callbacks, tables, method_aliases, modes = set(), set(), {}, set()
    for start, end, name in functions:
        prefix, _, field = name.replace(":", ".").rpartition(".")
        if prefix in aliases:
            callbacks.add(field)
            if field == "intentFor":
                modes.update(intent_modes(parsed, start, end, name))

    for index, word in enumerate(words):
        if word != "=" or index < 3 or words[index - 2] != ".":
            continue
        leaf = words[index - 1]
        receiver = ".".join(words[index - 5:index - 2:2]) if words[index - 4:index - 3] == ["."] else words[index - 3]
        if receiver not in aliases:
            continue
        right = words[index + 1]
        if right == "function" or right in local_functions:
            callbacks.add(leaf)
        elif right == "{" and leaf == "storyRules":
            tables.add(leaf)
        elif right in aliases and words[index + 2:index + 3] == ["."]:
            method_aliases[leaf] = words[index + 3]
    while True:
        resolved = {name for name, target in method_aliases.items() if target in callbacks}
        if resolved <= callbacks:
            break
        callbacks.update(resolved)
    if movement is not None:
        shared = movement_exports(parsed, aliases)
        callbacks.update(shared)
        if "intentFor" in shared:
            modes.update(shared_intent_modes(movement, shared["intentFor"]))
    if "intentFor" not in callbacks or not modes:
        raise ValueError(f"{owner}: no authored intentFor modes found")
    return callbacks, tables, modes


def movement_exports(parsed, aliases):
    """Resolve exported aliases from an explicit FolkMoves style factory."""
    modes = {}
    words = parsed.words
    factory = ["SC", ".", "FolkMoves", ".", "style", "("]
    for (scope, binding), (start, stop) in parsed.initializers.items():
        if (scope != "<file>" or words[start:start + len(factory)] != factory
                or parsed.ends.get(start + 5) != stop - 1):
            continue
        name = lua_string(parsed.raw[start + 6])
        if name is None or words[start + 7:start + 9] != [",", "{"]:
            raise ValueError("delegated Folk movement requires a literal style and mode")
        fields = named_fields(parsed.raw, parsed.ends, start + 8)
        mode = lua_string(literal_token(parsed.raw, fields.get("mode"), "Folk movement mode"))
        if mode is None:
            raise ValueError("delegated Folk movement has no literal mode")
        modes[binding] = mode
    exports = {}
    for scope, assignment, (start, stop) in parsed.assignments:
        receiver, _, method = assignment.rpartition(".")
        if scope != "<file>" or receiver not in aliases:
            continue
        value = words[start:stop]
        if len(value) == 3 and value[0] in modes and value[1:] == [".", method]:
            exports[method] = modes[value[0]]
    return exports


def shared_intent_modes(parsed, configured_mode):
    routines = {name: (start, end) for start, end, name in named_functions(parsed.raw)}
    start, end = routines["FolkMoves.style"]
    # Follow the factory's public intent function to its implementation and
    # substitute the literal mode supplied by the authored wrapper.
    forward = ["return", "intentFor", "(", "settings", ".", "mode", ","]
    if not any(parsed.words[index:index + len(forward)] == forward
               for index in range(start, end)):
        raise ValueError("FolkMoves style no longer forwards its configured intent mode")
    start, end = routines["intentFor"]
    return intent_modes(parsed, start, end, "intentFor", {"mode": configured_mode})


def intent_modes(parsed, start, end, function, bound_modes=None):
    modes = set()
    for index in range(start, end - 1):
        if parsed.words[index] != "return":
            continue
        next_word = parsed.words[index + 1]
        if next_word == "nil" or next_word in {"end", "else", "elseif", ";"}:
            continue
        if next_word != "{":
            raise ValueError(f"{function}: nonliteral intent result")
        fields = named_fields(parsed.raw, parsed.ends, index + 1)
        span = fields.get("mode")
        if span is None:
            raise ValueError(f"{function}: intent is missing its mode")
        first, stop = span
        if stop == first + 1 and parsed.raw[first].kind == "name":
            # Two stock owners use a local and/or selector before returning an intent.
            key = parsed.words[first]
            if bound_modes and key in bound_modes:
                modes.add(bound_modes[key])
                continue
            span = parsed.initializers.get((function, key))
            if span is None:
                raise ValueError(f"{function}: dynamic intent mode")
            first, stop = span
        modes.update(mode_values(parsed.raw[first:stop], function))
    return modes


def mode_values(tokens, function):
    # Alternatives appear after and/or. Strings used in comparisons are not modes.
    modes = set()
    for index, token in enumerate(tokens):
        value = lua_string(token)
        before = tokens[index - 1].text if index else None
        after = tokens[index + 1].text if index + 1 < len(tokens) else None
        if value is not None and before in {None, "and", "or"} and after in {None, "and", "or"}:
            modes.add(value)
    if not modes:
        raise ValueError(f"{function}: no literal values in intent mode selector")
    return modes


def observe(lua, check_contract=False):
    sources = list(lua_sources(lua))
    registry = next(source for file, source in sources if Path(file).stem == REGISTRY)
    defs = list(definitions(list(tokenize(registry))))
    owners = {owner for _, owner, _ in defs}
    modules = {
        Path(file).stem[2:] for file, _ in sources
        if Path(file).stem.startswith("SCOddball") and Path(file).stem != REGISTRY
    }
    shape, reaches = {}, set()
    movement = None
    for file, source in sources:
        if Path(file).stem == "SCFolkMoves":
            movement = FolkSource(source, "SCFolkMoves", modules)
            movement.parse()
            break
    for file, source in sources:
        if "Oddball" not in source:
            continue
        stem = Path(file).stem
        parsed = FolkSource(source, stem, modules, check_contract)
        try:
            parsed.parse()
            if stem[2:] in owners:
                shape[stem[2:]] = owner_exports(parsed, stem[2:], movement)
            reaches.update(parsed.reaches)
        except ValueError as error:
            raise ValueError(f"{file}: {error}") from None
    if owners - shape.keys():
        raise ValueError(f"Missing Folk owners: {', '.join(sorted(owners - shape.keys()))}")
    rows = []
    for folk_id, owner, fields in sorted(defs):
        callbacks, tables, modes = shape[owner]
        rows.append("|".join(("definition", folk_id, owner, ",".join(fields),
                              ",".join(sorted(callbacks)), ",".join(sorted(tables)), ",".join(sorted(modes)))))
    if not check_contract:
        # The frozen replay covers stock Folk. The live descriptor check
        # below it still validates the add-on-only callers.
        reaches = {row for row in reaches if not row[2].startswith("SCAddonFolk.")
                   and row[2] != "SCOddballs.Oddballs.pulseMissingAddon"
                   and row != ("OddballKit", "loadFirearm", "SCPeopleSetup.loadFirearm", "member")}
    rows += ["|".join(("reach", *row)) for row in sorted(reaches)]
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua", type=Path, default=ROOT / "LivingFellows/42/media/lua")
    parser.add_argument("--golden", type=Path, default=ROOT / "tests/gameplay/folk_contract.golden.txt")
    parser.add_argument("--record", type=Path, help="write observations to a selected new baseline")
    args = parser.parse_args()
    try:
        actual = observe(args.lua)
        if args.record:
            args.record.write_text("\n".join(actual) + "\n", encoding="utf-8", newline="\n")
        else:
            expected = args.golden.read_text(encoding="utf-8").splitlines()
            if actual != expected:
                diff = difflib.unified_diff(expected, actual, fromfile="frozen", tofile="observed", lineterm="")
                print("\n".join(diff))
                raise ValueError("Folk contract changed")
    except (OSError, ValueError) as error:
        print(f"FOLK_CONTRACT_FAIL {error}")
        return 1
    definitions_count = sum(row.startswith("definition|") for row in actual)
    print(f"FOLK_CONTRACT_PASS definitions={definitions_count} reaches={len(actual) - definitions_count}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
