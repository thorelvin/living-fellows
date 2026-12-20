# SPDX-License-Identifier: MIT
"""Check string-named method calls without requiring a local game install.

This is a name check, independent of receiver type and overload. Dynamic method
expressions are measured but left to the runtime.
"""

from __future__ import annotations

import argparse
from collections import defaultdict
from dataclasses import dataclass
from pathlib import Path
import re
import struct
import sys
from zipfile import BadZipFile, ZipFile

from custody_registrations import members, nesting, tokenize
from test_config_contract import lua_string
from test_kahlua_headroom import LuaScopes


PROJECT = Path(__file__).resolve().parents[2]
LUA_PATH = Path("LivingFellows/42/media/lua")
SOURCE_PATH = Path("tests/source")
NAMES_FILE = "engine_method_names.tsv"
EXCEPTIONS_FILE = "engine_call_exceptions.tsv"
NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\Z")
CORE = {
    "U.call", "U().call", "utility.call", "ControlUtil.call",
    "SC.ControlUtil.call", "SC.GameplayUtil.call",
    "Call.method", "Call.resolve", "Call.static", "Call.value",
    "SC.Call.method", "SC.Call.resolve", "SC.Call.static", "SC.Call.value",
}
NAME_HEADER = ("name", "source")
EXCEPTION_HEADER = ("file", "function", "name", "kind", "reason")
EXCEPTION_KINDS = {"dead_pending_g2", "fallback"}
# These verified G2 call sites can be retired but new exceptions are rejected.
EXCEPTION_CEILING = frozenset({
    ("client/SCChefHeat.lua", "Heat.supplyKind", "getTeachedRecipes", "dead_pending_g2"),
    ("client/SCExpeditionFuel.lua", "stopped", "isEngineStarting", "dead_pending_g2"),
    ("client/SCFactions.lua", "squareBurned", "isBurned", "dead_pending_g2"),
    ("client/SCFactions.lua", "squareBurned", "isBurntOut", "dead_pending_g2"),
    ("client/SCFarmStorage.lua", "F.isManure", "isDung", "dead_pending_g2"),
    ("client/SCFarmStorage.lua", "F.milkDestination", "isOutputLocked", "dead_pending_g2"),
    ("client/SCGameplayUtil.lua", "U.squareOccupyingObject/<anonymous>#1", "isMoveAble", "dead_pending_g2"),
    ("client/SCGuidance.lua", "G.inDanger", "isAttackAnim", "dead_pending_g2"),
    ("client/SCMedical.lua", "bandageSnapshot", "isAlcoholicBandage", "dead_pending_g2"),
    ("client/SCMedicalMaintenance.lua", "Care.uncover", "isAlcoholicBandage", "dead_pending_g2"),
    ("client/SCMedicalMaintenance.lua", "commit", "isAlcoholicBandage", "dead_pending_g2"),
    ("client/SCOddballSleeper.lua", "Sleeper.onSpawn", "setDrunkenness", "dead_pending_g2"),
    ("client/SCOddballTolliver.lua", "playerHasLight", "isLightSource", "dead_pending_g2"),
    ("client/SCTaxiFares.lua", "check#2", "isQuestItem", "dead_pending_g2"),
    ("client/SCTopology.lua", "spriteIsTree", "Is", "dead_pending_g2"),
    ("client/SCTopology.lua", "spriteIsTree", "Val", "dead_pending_g2"),
    ("client/SCTrade.lua", "itemCategory", "isWeapon", "dead_pending_g2"),
})


@dataclass(frozen=True)
class Argument:
    start: int
    end: int
    binding: tuple[str, int] | None


@dataclass(frozen=True)
class Call:
    offset: int
    line: int
    function: str
    path: str
    binding: tuple[str, int] | None
    args: tuple[Argument, ...]


@dataclass(frozen=True)
class Use:
    file: str
    function: str
    offset: int
    line: int
    helper: str
    name: str | None

    @property
    def key(self):
        return self.file, self.function, self.name


class LuaCalls(LuaScopes):
    """Reuse the Lua lexical parser for reliable call spans and local bindings."""

    def __init__(self, source):
        super().__init__(source)
        self.raw = list(tokenize(source))
        self.words = [token.text for token in self.raw]
        self.ends = nesting(self.raw)
        self.calls = []
        self.parameters = {}
        self.local_functions = set()
        self.iterated = {}
        self.methods = set()
        self.method_aliases = []

    def binding(self, name):
        for block in reversed(self.blocks):
            bound = block.get(name)
            if bound is not None:
                return bound[0].prototype, bound[1]
        return None

    def direct_binding(self, start, end):
        while self.words[start:start + 1] == ["("] and self.ends[start] == end - 1:
            start, end = start + 1, end - 1
        if end == start + 1 and self.raw[start].kind == "name":
            return self.binding(self.words[start])
        return None

    def function(self, name, method=False):
        start = self.index
        if name and (":" in name or "." in name):
            self.methods.add(name.replace(":", ".").rsplit(".", 1)[-1])
        local = None
        if name and NAME.fullmatch(name) and self.words[start - 2:start] == ["function", name]:
            local = self.binding(name)
        prototype_index = len(self.scopes)
        super().function(name, method)
        if local is not None:
            self.register_helper(local, start, prototype_index)

    def register_helper(self, binding, parameter_start, prototype_index):
        self.local_functions.add(binding)
        count = sum(
            token.kind == "name"
            for token in self.raw[parameter_start + 1:self.ends[parameter_start]]
        )
        prototype = self.scopes[prototype_index].prototype
        for index in range(count):
            self.parameters[(prototype, index + 1)] = (binding, index)

    def local_assignment(self):
        self.expect("local")
        names = self.names()
        helpers = []
        if self.accept("="):
            index = 0
            while True:
                name = names[index] if index < len(names) else None
                start, prototype = self.index, len(self.scopes)
                self.expression(name)
                if name and self.words[start] == "function" and self.words[self.index - 1] == "end":
                    helpers.append((name, start + 1, prototype))
                index += 1
                if not self.accept(","):
                    break
        self.declare(names)
        for name, start, prototype in helpers:
            self.register_helper(self.binding(name), start, prototype)

    def statement(self):
        if self.peek() == "local" and self.peek(1) != "function":
            return self.local_assignment()
        if not self.accept("for"):
            return super().statement()
        names = self.names()
        generic = not self.accept("=")
        if generic:
            self.expect("in")
        start = self.index
        self.expressions()
        iterator = self.words[start:self.index]
        # A helper can forward the entries of a name-list parameter.
        source = (
            self.binding(iterator[2])
            if generic and len(names) == 2 and len(iterator) == 4
            and iterator[0] in {"ipairs", "pairs"} and iterator[1::2] == ["(", ")"]
            else None
        )
        self.expect("do")
        self.blocks.append({})
        self.current.locals += 3
        self.declare(names)
        if source is not None:
            self.iterated[self.binding(names[1])] = source
        self.statements()
        self.blocks.pop()
        self.expect("end")

    def prefix(self):
        start = self.index
        path = None
        if self.accept("("):
            self.expression()
            self.expect(")")
        else:
            path = self.name()
            self.reference(path)
        while True:
            if self.accept("["):
                self.expression()
                self.expect("]")
                path = None
            elif self.accept("."):
                leaf = self.name()
                if path is not None:
                    path = f"{path}.{leaf}"
            elif self.accept(":"):
                self.name()
                self.arguments()
                path = None
            elif self.peek() in {"(", "{", "<string>"}:
                args = self.call_arguments()
                if path is not None:
                    bound = self.binding(path) if NAME.fullmatch(path) else None
                    self.calls.append(Call(
                        self.raw[start].start, self.tokens[start][1], self.current.identity, path, bound, args
                    ))
                path = "U()" if path == "U" and not args else None
            else:
                return path

    def call_arguments(self):
        if not self.accept("("):
            start = self.index
            self.arguments()
            return (Argument(start, self.index, None),)
        args = []
        while self.peek() != ")":
            start = self.index
            self.expression()
            args.append(Argument(start, self.index, self.direct_binding(start, self.index)))
            if not self.accept(","):
                break
        self.expect(")")
        return tuple(args)

    def constructor(self):
        self.expect("{")
        while self.peek() != "}":
            name = None
            if self.accept("["):
                start = self.index
                self.expression()
                if self.index == start + 1:
                    name = lua_string(self.raw[start])
                self.expect("]")
                self.expect("=")
            elif self.peek(1) == "=":
                name = self.name()
                self.expect("=")
            start = self.index
            self.expression(name)
            if name:
                self.table_method(name, start)
            if not (self.accept(",") or self.accept(";")):
                break
        self.expect("}")

    def table_method(self, name, start):
        if self.words[start] == "function":
            self.methods.add(name)
            return
        binding = self.direct_binding(start, self.index)
        if binding:
            self.method_aliases.append((name, binding))
        else:
            field = self.words[start:self.index]
            if len(field) >= 3 and field[1::2] == ["."] * (len(field) // 2):
                if all(NAME.fullmatch(part) for part in field[::2]):
                    self.method_aliases.append((name, field[-1]))

    def read_uses(self, file):
        positions = defaultdict(set)
        changed = True
        while changed:
            changed = False
            for call in self.calls:
                for index in method_positions(call, positions):
                    if index >= len(call.args):
                        continue
                    binding = call.args[index].binding
                    parameter = self.parameters.get(self.iterated.get(binding, binding))
                    if parameter is not None:
                        helper, offset = parameter
                        if offset not in positions[helper]:
                            positions[helper].add(offset)
                            changed = True
        for call in self.calls:
            for index in sorted(method_positions(call, positions)):
                if index < len(call.args):
                    arg = call.args[index]
                    for name in self.argument_names(arg.start, arg.end):
                        yield Use(file, call.function, call.offset, call.line, call.path, name)

    def argument_names(self, start, end):
        while self.words[start:start + 1] == ["("] and self.ends[start] == end - 1:
            start, end = start + 1, end - 1
        if self.words[start:start + 1] == ["{"] and self.ends[start] == end - 1:
            for first, stop in members(self.raw, self.ends, start):
                yield lua_string(self.raw[first]) if stop == first + 1 else None
        else:
            yield lua_string(self.raw[start]) if end == start + 1 else None


def method_positions(call, positions):
    return (1,) if call.path in CORE else positions.get(call.binding, ())


def lua_sources(root):
    paths = sorted(root.rglob("*.lua"))
    if not paths:
        raise ValueError(f"no Lua files under {root}")
    for path in paths:
        yield path.relative_to(root).as_posix(), path.read_text(encoding="utf-8-sig")


def project_lua(root):
    uses, methods, aliases = [], set(), []
    for file, source in lua_sources(root):
        try:
            parsed = LuaCalls(source)
            parsed.parse()
            uses.extend(parsed.read_uses(file))
            methods.update(parsed.methods)
            for name, target in parsed.method_aliases:
                if isinstance(target, str):
                    aliases.append((name, target))
                elif target in parsed.local_functions:
                    methods.add(name)
        except ValueError as error:
            raise ValueError(f"{file}: {error}") from None
    changed = True
    while changed:
        previous = len(methods)
        methods.update(name for name, target in aliases if target in methods)
        changed = len(methods) != previous
    return uses, methods


def vanilla_lua(root):
    methods = set()
    for file, source in lua_sources(root):
        try:
            tokens = list(tokenize(source))
            words = [token.text for token in tokens]
            for index, word in enumerate(words):
                if word in {".", ":"} and index + 3 < len(words):
                    if words[index + 2] == "(":
                        # Dotted or colon declaration with a simple identifier chain.
                        head = index - 1
                        while head >= 2 and words[head - 1] == ".":
                            head -= 2
                        if head >= 1 and words[head - 1] == "function":
                            methods.add(words[index + 1])
                    elif words[index + 2:index + 4] == ["=", "function"]:
                        methods.add(words[index + 1])
                elif words[index + 1:index + 3] == ["=", "function"] and index > 0:
                    if words[index - 1] in {"{", ",", ";"} and tokens[index].kind == "name":
                        methods.add(word)
        except ValueError as error:
            raise ValueError(f"{file}: {error}") from None
    return methods


JAVA_NON_CODE = re.compile(
    r"""//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'""", re.DOTALL
)
JAVA_PUBLIC_METHOD = re.compile(
    r"\bpublic\s+(?!(?:class|interface|enum|record)\s)"
    r"(?:(?:abstract|default|final|native|static|strictfp|synchronized)\s+)*"
    r"(?:<[^;{}]+>\s+)?"
    r"[\w$.]+(?:<[^;{}()]+>)?(?:\s*\[\s*\])*\s+"
    r"([A-Za-z_$][\w$]*)\s*\("
)


def bridge_methods(root):
    methods = set()
    paths = sorted(root.rglob("*.java"))
    if not paths:
        raise ValueError(f"no bridge source files under {root}")
    for path in paths:
        source = path.read_text(encoding="utf-8-sig")
        methods.update(JAVA_PUBLIC_METHOD.findall(JAVA_NON_CODE.sub(" ", source)))
    return methods


# Constant-pool tag sizes from the JVM class-file format. Long and double
# constants also consume a second slot. Only public method names are retained.
CLASS_TAG_LENGTHS = {
    3: 4, 4: 4, 5: 8, 6: 8, 7: 2, 8: 2, 9: 4, 10: 4, 11: 4,
    12: 4, 15: 3, 16: 2, 17: 4, 18: 4, 19: 2, 20: 2,
}


def class_public_methods(data):
    if data[:4] != bytes.fromhex("cafebabe"):
        raise ValueError("invalid Java class header")
    utf8 = {}
    constant_count = struct.unpack_from(">H", data, 8)[0]
    index, offset = 1, 10
    while index < constant_count:
        tag = data[offset]
        offset += 1
        if tag == 1:
            size = struct.unpack_from(">H", data, offset)[0]
            offset += 2
            utf8[index] = data[offset:offset + size].decode("utf-8", "replace")
        elif tag in CLASS_TAG_LENGTHS:
            size = CLASS_TAG_LENGTHS[tag]
        else:
            raise ValueError(f"invalid Java constant tag {tag}")
        offset += size
        index += 2 if tag in {5, 6} else 1
    interfaces = struct.unpack_from(">H", data, offset + 6)[0]
    offset += 8 + 2 * interfaces
    for fields in (True, False):
        count = struct.unpack_from(">H", data, offset)[0]
        offset += 2
        for _ in range(count):
            access, name, _, attributes = struct.unpack_from(">HHHH", data, offset)
            offset += 8
            if not fields and access & 1:
                yield utf8[name]
            for _ in range(attributes):
                size = struct.unpack_from(">I", data, offset + 2)[0]
                offset += 6 + size


def jar_names(path):
    names = set()
    with ZipFile(path) as jar:
        for info in jar.infolist():
            if info.filename.endswith(".class"):
                try:
                    names.update(class_public_methods(jar.read(info)))
                except (IndexError, KeyError, struct.error, ValueError) as error:
                    raise ValueError(f"cannot read {info.filename} from {path}: {error}") from None
    if not names:
        raise ValueError(f"no public methods in {path}")
    return names


def game_names(root, used):
    game_jar = jar_names(root / "projectzomboid.jar")
    java = game_jar & used
    lua = vanilla_lua(root / "media/lua") & (used - java)
    return {name: "jar" for name in java} | {name: "vanilla-lua" for name in lua}


def tsv_rows(path, header):
    rows = path.read_text(encoding="utf-8").splitlines()
    if not rows or tuple(rows[0].split("\t")) != header:
        raise ValueError(f"{path.name}: expected header {' '.join(header)}")
    for line, row in enumerate(rows[1:], 2):
        fields = tuple(row.split("\t"))
        if len(fields) != len(header) or any(not field or field != field.strip() for field in fields):
            raise ValueError(f"{path.name}:{line}: invalid fields")
        yield fields


def read_manifest(path):
    data = {}
    for name, source in tsv_rows(path, NAME_HEADER):
        if not NAME.fullmatch(name) or source not in {"jar", "vanilla-lua"} or name in data:
            raise ValueError(f"{path.name}: invalid or duplicate name row {name}")
        data[name] = source
    if list(data) != sorted(data):
        raise ValueError(f"{path.name}: names must be sorted")
    return data


def read_exceptions(path, ceiling):
    entries = {}
    for file, function, name, kind, _ in tsv_rows(path, EXCEPTION_HEADER):
        key = (file, function, name)
        if kind not in EXCEPTION_KINDS or key in entries:
            raise ValueError(f"{path.name}: invalid or duplicate row {file} {function} {name}")
        if (*key, kind) not in ceiling:
            raise ValueError(f"{path.name}: new exception is forbidden: {file} {function} {name} {kind}")
        entries[key] = kind
    return entries


def write_manifest(path, manifest):
    lines = ["\t".join(NAME_HEADER)]
    lines.extend(f"{name}\t{manifest[name]}" for name in sorted(manifest))
    path.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


def compare_manifest(recorded, observed):
    for name in sorted(recorded.keys() | observed.keys()):
        before, now = recorded.get(name), observed.get(name)
        if before != now:
            yield f"{NAMES_FILE}: stale {name}: recorded={before or '-'} current={now or '-'}"


def check(uses, manifest, internal, exceptions):
    used = set()
    for call in uses:
        if call.name is None or call.name in manifest or call.name in internal:
            continue
        if call.key in exceptions:
            if call.key in used:
                yield f"{EXCEPTIONS_FILE}: repeated exception use {call.file}:{call.line} {call.function} {call.name}"
            used.add(call.key)
            continue
        yield (
            f"{call.file}:{call.line}: {call.function}: unknown engine name "
            f"{call.name!r} through {call.helper}"
        )
    for file, function, name in sorted(exceptions.keys() - used):
        yield f"{EXCEPTIONS_FILE}: unused exception {file} {function} {name}"


def main(argv=None, ceiling=EXCEPTION_CEILING):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", type=Path, default=PROJECT)
    parser.add_argument("--game-root", type=Path)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--refresh", action="store_true", help="regenerate the used stock names")
    modes.add_argument("--verify", action="store_true", help="compare the manifest to stock names")
    parser.add_argument("--report", action="store_true", help="list method uses and their evidence")
    args = parser.parse_args(argv)
    if (args.refresh or args.verify) != (args.game_root is not None):
        parser.error("--game-root is required with --refresh or --verify")
    try:
        project = args.project_root
        uses, lf = project_lua(project / LUA_PATH)
        bridge = bridge_methods(project / "bridge/src/main")
        names_path = project / SOURCE_PATH / NAMES_FILE
        exceptions = read_exceptions(project / SOURCE_PATH / EXCEPTIONS_FILE, ceiling)
        used = {call.name for call in uses if call.name is not None}
        errors = []
        observed = game_names(args.game_root, used) if args.game_root else None
        if args.refresh:
            write_manifest(names_path, observed)
        manifest = read_manifest(names_path)
        if args.verify:
            errors.extend(compare_manifest(manifest, observed))
        errors.extend(f"{NAMES_FILE}: unused name {name}" for name in sorted(manifest.keys() - used))
        errors.extend(check(uses, manifest, lf | bridge, exceptions))
        if args.report:
            print("file\tfunction\tline\thelper\tname\tevidence")
            for call in sorted(uses, key=lambda row: (row.file, row.line, row.name or "")):
                name = call.name
                evidence = (manifest.get(name) or ("bridge" if name in bridge else None)
                            or ("lf-lua" if name in lf else None) or exceptions.get(call.key))
                evidence = evidence or ("dynamic" if name is None else "unknown")
                print(f"{call.file}\t{call.function}\t{call.line}\t{call.helper}\t{name or ''}\t{evidence}")
        literals = sum(call.name is not None for call in uses)
        literal_sites = {(call.file, call.offset) for call in uses if call.name is not None}
        dynamic_sites = {(call.file, call.offset) for call in uses if call.name is None}
        statistics = (
            f"names={len(used)} literal_uses={literals} literal_sites={len(literal_sites)} "
            f"dynamic_sites={len(dynamic_sites)} stock={len(manifest)} exceptions={len(exceptions)}"
        )
    except (OSError, BadZipFile, UnicodeError, ValueError) as error:
        print(f"ENGINE_CALL_NAMES_FAIL {error}", file=sys.stderr)
        return 1
    if errors:
        print(f"ENGINE_CALL_NAMES_FAIL {len(errors)} finding(s) {statistics}", file=sys.stderr)
        for error in errors:
            print(f"  {error}", file=sys.stderr)
        return 1
    print(f"ENGINE_CALL_NAMES_PASS {statistics}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
