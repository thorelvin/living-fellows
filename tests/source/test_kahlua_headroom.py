# SPDX-License-Identifier: MIT
"""Measure Lua 5.1 lexical headroom without launching the game.

The stock Kahlua debug compiler is authoritative. The source estimates can be
checked against its per-prototype report from ReflectLuaCompiler.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass, field
import json
from pathlib import Path
import re
import sys


LUA_ROOT = Path(__file__).resolve().parents[2] / "LivingFellows/42/media/lua"
BASELINE = Path(__file__).with_name("kahlua_headroom_baseline.json")
LOCAL_BUDGET = 180
UPVALUE_BUDGET = 54
KEYWORDS = set(
    "and break do else elseif end false for function if in local nil not or repeat "
    "return then true until while".split()
)
TOKEN = re.compile(
    r"(?P<space>\s+)"
    r"|(?P<long>(?:--)?\[(?P<equals>=*)\[)"
    r"|(?P<comment>--[^\n]*)"
    r"""|(?P<string>"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')"""
    r"|(?P<number>0[xX][0-9A-Fa-f]+|(?:\d+(?:\.(?!\.)\d*)?|\.\d+)(?:[eE][+-]?\d+)?)"
    r"|(?P<name>[A-Za-z_][A-Za-z0-9_]*)"
    r"|(?P<symbol>\.\.\.|\.\.|==|~=|<=|>=|[-+*/%^#<>=(){}\[\];:,.])",
    re.DOTALL,
)
BLOCK_END = {"end", "else", "elseif", "until", "<eof>"}
UNARY = {"not", "-", "#"}
BINARY = set("and or + - * / % ^ .. < <= > >= == ~=".split())


@dataclass
class Scope:
    identity: str
    prototype: str
    line: int
    parent: Scope | None = None
    locals: int = 0
    upvalues: set[tuple[str, int]] = field(default_factory=set)
    children: int = 0
    names: dict[str, int] = field(default_factory=dict)


def tokenize(source):
    pos = 0
    line = 1
    while pos < len(source):
        token = TOKEN.match(source, pos)
        if token is None:
            raise ValueError(f"line {line}: unexpected character {source[pos]!r}")
        kind = token.lastgroup
        text = token[0]
        end = token.end()
        if kind == "long":
            close = "]" + token["equals"] + "]"
            close_at = source.find(close, end)
            if close_at < 0:
                raise ValueError(f"line {line}: unfinished long string or comment")
            end = close_at + len(close)
            if not text.startswith("--"):
                yield "<string>", line
        elif kind in {"string", "number"}:
            yield f"<{kind}>", line
        elif kind not in {"space", "comment"}:
            yield text, line
        line += source.count("\n", pos, end)
        pos = end
    yield "<eof>", line


class LuaScopes:
    """Walk statements and expressions far enough to resolve local bindings."""

    def __init__(self, source):
        self.tokens = list(tokenize(source))
        self.index = 0
        self.current = Scope("<file>", "root", 1)
        self.scopes = [self.current]
        self.blocks = [{}]

    def peek(self, offset=0):
        return self.tokens[min(self.index + offset, len(self.tokens) - 1)][0]

    def take(self):
        word, _ = self.tokens[self.index]
        self.index += 1
        return word

    def accept(self, word):
        if self.peek() != word:
            return False
        self.take()
        return True

    def expect(self, word):
        if not self.accept(word):
            self.error(f"expected {word!r}")

    def error(self, message):
        word, line = self.tokens[self.index]
        raise ValueError(f"line {line}: {message}, found {word!r}")

    def name(self):
        word = self.peek()
        if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", word) or word in KEYWORDS:
            self.error("expected a name")
        return self.take()

    def names(self):
        names = [self.name()]
        while self.accept(","):
            names.append(self.name())
        return names

    def declare(self, names):
        for name in names:
            self.current.locals += 1
            self.blocks[-1][name] = (self.current, self.current.locals)

    def reference(self, name):
        for block in reversed(self.blocks):
            binding = block.get(name)
            if binding is None:
                continue
            owner, number = binding
            scope = self.current
            while scope is not owner:
                scope.upvalues.add((owner.prototype, number))
                scope = scope.parent
            return

    def parse(self):
        self.statements()
        self.expect("<eof>")
        return self.scopes

    def statements(self):
        while self.peek() not in BLOCK_END:
            self.statement()

    def block(self, locals=()):
        self.blocks.append({})
        self.declare(locals)
        self.statements()
        self.blocks.pop()

    def statement(self):
        word = self.peek()
        if self.accept("local"):
            if self.accept("function"):
                name = self.name()
                self.declare((name,))
                self.function(name)
            else:
                names = self.names()
                if self.accept("="):
                    # Initializers see the outer binding, including inside closures.
                    self.expressions(names)
                self.declare(names)
        elif self.accept("function"):
            name = self.name()
            self.reference(name)
            while self.accept("."):
                name += "." + self.name()
            method = self.accept(":")
            if method:
                name += ":" + self.name()
            self.function(name, method)
        elif self.accept("if"):
            while True:
                self.expression()
                self.expect("then")
                self.block()
                if not self.accept("elseif"):
                    break
            if self.accept("else"):
                self.block()
            self.expect("end")
        elif self.accept("while"):
            self.expression()
            self.expect("do")
            self.block()
            self.expect("end")
        elif self.accept("for"):
            names = self.names()
            if not self.accept("="):
                self.expect("in")
            self.expressions()
            self.expect("do")
            # Both for forms declare three inaccessible control variables.
            self.current.locals += 3
            self.block(names)
            self.expect("end")
        elif self.accept("repeat"):
            self.blocks.append({})
            self.statements()
            self.expect("until")
            self.expression()
            self.blocks.pop()
        elif self.accept("do"):
            self.block()
            self.expect("end")
        elif self.accept("return"):
            if self.peek() not in BLOCK_END | {";"}:
                self.expressions()
        elif word in {"break", ";"}:
            self.take()
        else:
            names = [self.prefix()]
            while self.accept(","):
                names.append(self.prefix())
            if len(names) > 1 or self.peek() == "=":
                self.expect("=")
                self.expressions(names)

    def function(self, name, method=False):
        parent = self.current
        label = name or "<anonymous>"
        count = parent.names.get(label, 0) + 1
        parent.names[label] = count
        if name is None or count > 1:
            label += f"#{count}"
        identity = label if parent.parent is None else f"{parent.identity}/{label}"
        prototype = str(parent.children) if parent.parent is None else f"{parent.prototype}.{parent.children}"
        parent.children += 1
        self.current = Scope(identity, prototype, self.tokens[self.index][1], parent)
        self.scopes.append(self.current)
        self.expect("(")
        parameters = ["self"] if method else []
        if self.peek() not in {")", "..."}:
            parameters.append(self.name())
            while self.accept(",") and self.peek() != "...":
                parameters.append(self.name())
        self.accept("...")
        self.expect(")")
        self.block(parameters)
        self.expect("end")
        self.current = parent

    def expressions(self, names=()):
        index = 0
        while True:
            self.expression(names[index] if index < len(names) else None)
            if not self.accept(","):
                return
            index += 1

    def expression(self, name=None):
        # Precedence does not affect where a lexical binding is visible.
        self.operand(name)
        while self.peek() in BINARY:
            self.take()
            self.operand(name)

    def operand(self, name):
        while self.peek() in UNARY:
            self.take()
        if self.peek() in {"nil", "false", "true", "<string>", "<number>", "..."}:
            self.take()
        elif self.accept("function"):
            self.function(name)
        elif self.peek() == "{":
            self.constructor()
        else:
            self.prefix()

    def prefix(self):
        name = None
        if self.accept("("):
            self.expression()
            self.expect(")")
        else:
            name = self.name()
            self.reference(name)
        while True:
            if self.accept("["):
                self.expression()
                self.expect("]")
                name = None
            elif self.accept("."):
                member = self.name()
                name = f"{name}.{member}" if name else None
            elif self.accept(":"):
                self.name()
                self.arguments()
                name = None
            elif self.peek() in {"(", "{", "<string>"}:
                self.arguments()
                name = None
            else:
                return name

    def arguments(self):
        if self.accept("("):
            if self.peek() != ")":
                self.expressions()
            self.expect(")")
        elif self.peek() == "{":
            self.constructor()
        else:
            self.expect("<string>")

    def constructor(self):
        self.expect("{")
        while self.peek() != "}":
            name = None
            if self.accept("["):
                self.expression()
                self.expect("]")
                self.expect("=")
            elif self.peek(1) == "=":
                name = self.name()
                self.expect("=")
            self.expression(name)
            if not (self.accept(",") or self.accept(";")):
                break
        self.expect("}")


def scopes_under(root):
    sources = sorted(root.rglob("*.lua"))
    if not sources:
        raise ValueError(f"no Lua files under {root}")
    for source in sources:
        relative = source.relative_to(root).as_posix()
        try:
            for scope in LuaScopes(source.read_text(encoding="utf-8-sig")).parse():
                yield relative, scope
        except ValueError as error:
            raise ValueError(f"{relative}: {error}") from None


def print_headroom(scopes, origin):
    print(f"Kahlua headroom ({origin}): {len(scopes)} scopes; closest to the 200-local / 60-upvalue limits")
    worst = sorted(
        scopes,
        key=lambda row: (-max(row[1].locals / 200, len(row[1].upvalues) / 60), row[0], row[1].identity),
    )
    for source, scope in worst[:10]:
        print(f"  {scope.locals:3} locals {len(scope.upvalues):2} upvalues  {source}:{scope.line} {scope.identity}")


def check_budgets(scopes, baseline, complete_payload):
    errors = []
    seen = set()
    for source, scope in scopes:
        key = f"{source}::{scope.identity}"
        exceptions = baseline.get(key, {})
        metrics = {"locals": scope.locals, "upvalues": len(scope.upvalues)}
        for metric, limit in (("locals", LOCAL_BUDGET), ("upvalues", UPVALUE_BUDGET)):
            actual = metrics[metric]
            allowed = exceptions.get(metric, limit)
            if actual > allowed:
                errors.append(f"{key}: {metric} grew to {actual}; maximum is {allowed}")
            elif metric in exceptions and actual < allowed:
                errors.append(f"{key}: lower the recorded {metric} limit from {allowed} to {actual}"
                              + (" (remove the exception)" if actual <= limit else ""))
        if key in baseline:
            seen.add(key)
    scanned = {source for source, _ in scopes}
    for key in sorted(set(baseline) - seen):
        if complete_payload or key.split("::", 1)[0] in scanned:
            errors.append(f"{key}: remove the stale exception")
    return errors


def compiler_differences(scopes, root, report):
    expected = {(source, scope.prototype): (scope.locals, len(scope.upvalues)) for source, scope in scopes}
    actual = {}
    for line in report.read_text(encoding="utf-8-sig").splitlines():
        if line.startswith("KAHLUA_SCOPE\t"):
            _, file, prototype, locals, upvalues = line.split("\t")
            source = Path(file).resolve().relative_to(root).as_posix()
            key = (source, prototype)
            if key in actual:
                raise ValueError(f"duplicate compiler scope: {source} {prototype}")
            actual[key] = int(locals), int(upvalues)
    if not actual:
        raise ValueError("compiler report contains no KAHLUA_SCOPE records")
    errors = []
    for key in sorted(expected.keys() | actual.keys()):
        if expected.get(key) != actual.get(key):
            source, prototype = key
            errors.append(f"{source} [{prototype}]: source {expected.get(key)} != compiler {actual.get(key)}")
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua-root", type=Path, default=LUA_ROOT)
    parser.add_argument("--report", action="store_true", help="print every estimate as TSV and skip the gate")
    parser.add_argument("--compare-compiler", type=Path, help="compare estimates with stock debug compiler output")
    args = parser.parse_args()
    root = args.lua_root.resolve()
    try:
        scopes = list(scopes_under(root))
        if args.report:
            print("file\tfunction\tprototype\tlocals\tupvalues\tline")
            for source, scope in scopes:
                print(f"{source}\t{scope.identity}\t{scope.prototype}\t{scope.locals}\t{len(scope.upvalues)}\t{scope.line}")
            return 0
        print_headroom(scopes, "source estimate")
        if args.compare_compiler:
            errors = compiler_differences(scopes, root, args.compare_compiler)
            if not errors:
                print(f"KAHLUA_HEADROOM_COMPILER_MATCH scopes={len(scopes)}")
        else:
            baseline = json.loads(BASELINE.read_text(encoding="utf-8"))
            errors = check_budgets(scopes, baseline, complete_payload=root == LUA_ROOT)
    except (OSError, ValueError) as error:
        errors = [str(error)]
    if errors:
        print(f"KAHLUA_HEADROOM_FAIL {len(errors)} finding(s)", file=sys.stderr)
        for error in errors[:30]:
            print(f"  {error}", file=sys.stderr)
        return 1
    print("KAHLUA_HEADROOM_PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
