# SPDX-License-Identifier: MIT
"""Check the Living Fellows Lua configuration catalog and its readers."""

from __future__ import annotations

from bisect import bisect_left
from collections import Counter
from dataclasses import dataclass
from pathlib import Path
import re

from custody_registrations import NAME, members, nesting, skip_function, tokenize
from test_kahlua_headroom import BINARY, KEYWORDS, LuaScopes, UNARY


ROOT = Path(__file__).resolve().parents[2]
LUA = Path("LivingFellows/42/media/lua")
CATALOG = LUA / "shared/SCConfig.lua"
# A public flat alias predates the section views.
FLAT_ALIASES = {"circuitBreakerFailures": "circuitBreakerErrors"}
# SCNativeActions reads effectiveMode .. "Distance".
RUNTIME_KEYS = ("walkDistance", "runDistance", "sneakDistance")
BACKING_FIELDS = {"_values", "_overrides", "_aliases", "_testOverrides"}
ESCAPE = re.compile(r"\\(\d{1,3}|.)", re.DOTALL)
ESCAPES = dict(zip("abfnrtv", "\a\b\f\n\r\t\v"))


def lua_string(token):
    if token.kind == "long":
        bracket = token.text.index("[", 1)
        content = token.text[bracket + 1:-(bracket + 1)]
        return content.removeprefix("\n")
    if token.kind != "string":
        return None

    def replace(match):
        escape = match[1]
        return chr(int(escape)) if escape.isdecimal() else ESCAPES.get(escape, escape)

    return ESCAPE.sub(replace, token.text[1:-1])


@dataclass(frozen=True)
class Literal:
    kind: str
    value: str | bool | float


@dataclass(frozen=True)
class Call:
    name: int
    stop: int
    args: tuple[tuple[int, int], ...]
    style: str


@dataclass(frozen=True)
class Issue:
    kind: str
    key: str
    path: str
    line: int
    detail: str

    def __str__(self):
        return f"{self.path}:{self.line}: {self.kind} for {self.key!r}: {self.detail}"


class LuaFile:
    def __init__(self, root, path):
        self.path = path.relative_to(root).as_posix()
        self.source = path.read_text(encoding="utf-8-sig")
        self.lines = [match.start() for match in re.finditer("\n", self.source)]
        self.tokens = list(tokenize(self.source))
        self.words = [token.text for token in self.tokens]
        self.ends = nesting(self.tokens)
        self.starts = {stop: start for start, stop in self.ends.items()}

    def line(self, index):
        return bisect_left(self.lines, self.tokens[index].start) + 1

    def issue(self, kind, key, span, detail):
        first, _ = span
        return Issue(kind, key, self.path, self.line(first), detail)

    def literal(self, span):
        first, stop = span
        while first < stop and self.words[first] == "(" and self.ends[first] == stop - 1:
            first, stop = first + 1, stop - 1
        if stop == first + 2 and self.words[first] == "-" and self.tokens[first + 1].kind == "number":
            return Literal("number", -self.literal((first + 1, stop)).value)
        if stop != first + 1:
            return None
        token = self.tokens[first]
        if token.kind == "number":
            number = int(token.text, 16) if token.text.lower().startswith("0x") else float(token.text)
            return Literal("number", number)
        if token.text in {"true", "false"}:
            return Literal("boolean", token.text == "true")
        text = lua_string(token)
        return Literal("string", text) if text is not None else None

    def string(self, span):
        literal = self.literal(span)
        return literal.value if literal is not None and literal.kind == "string" else None

    def table(self, name):
        openings = [
            index + 3
            for index, word in enumerate(self.words)
            if word == "local" and self.words[index + 1:index + 4] == [name, "=", "{"]
        ]
        if len(openings) != 1:
            raise ValueError(f"{self.path}: expected one literal {name} table")
        return openings[0]

    def fields(self, opening):
        for first, stop in members(self.tokens, self.ends, opening):
            if first + 2 >= stop or not NAME.fullmatch(self.words[first]) or self.words[first + 1] != "=":
                raise ValueError(f"{self.path}:{self.line(first)}: expected a named table field")
            yield self.words[first], first, stop

    def arguments(self, opening):
        stop = self.ends[opening]
        first = cursor = opening + 1
        while cursor < stop:
            if self.words[cursor] == ",":
                yield first, cursor
                first = cursor + 1
            if self.words[cursor] == "function":
                cursor = skip_function(self.tokens, cursor)
            else:
                cursor = self.ends.get(cursor, cursor) + 1
        if first < stop:
            yield first, stop

    def call(self, name, style):
        opening = name + 1
        if opening >= len(self.words):
            return None
        if self.words[opening] == "(":
            return Call(name, self.ends[opening] + 1, tuple(self.arguments(opening)), style)
        if self.tokens[opening].kind in {"string", "long"}:
            return Call(name, opening + 1, ((opening, opening + 1),), style)
        return None

    def config_owner(self, index, aliases):
        return index >= 0 and (self.words[index] == "Config" or self.words[index] in aliases)

    def field_style(self, index, aliases):
        if index < 2 or self.words[index - 1] != ".":
            return None
        if self.words[index] == "get" and self.config_owner(index - 2, aliases):
            return "get"
        if self.words[index] == "config" and self.words[index - 2] in {"U", "utility", "GameplayUtil", ")"}:
            return "utility"
        return None

    def config_aliases(self):
        local_values = [
            (self.words[index + 1], index + 3)
            for index, word in enumerate(self.words)
            if word == "local" and self.words[index + 2:index + 3] == ["="]
        ]
        tables = set()
        for name, start in local_values:
            fields, stop = member_chain(self, start)
            if is_config_table(fields, tables) and (
                stop == len(self.words)
                or self.words[stop] not in BINARY | {"(", "{", ","}
                and self.tokens[stop].kind not in {"string", "long"}
            ):
                tables.add(name)
        readers = {}
        for name, start in local_values:
            if self.words[start:start + 4] == ["U", "(", ")", "."]:
                field = start + 4
            elif self.words[start + 1:start + 2] == ["."]:
                field = start + (4 if self.words[start + 3:start + 4] == ["."] else 2)
            else:
                continue
            if field >= len(self.words):
                continue
            style = self.field_style(field, tables)
            following = self.words[field + 1:field + 2]
            if style and following not in (["("], ["{"], ["."]) and not (following and following[0] in BINARY) and (
                field + 1 == len(self.tokens) or self.tokens[field + 1].kind not in {"string", "long"}
            ):
                readers[name] = style
        return tables, readers

    def direct_reads(self, tables, readers):
        for index, word in enumerate(self.words):
            if word == "pcall" and self.words[index + 1:index + 2] == ["("]:
                call = self.call(index, "pcall")
                if call and len(call.args) >= 2:
                    first, stop = call.args[0]
                    style = self.field_style(stop - 1, tables) if first < stop else None
                    style = style or (readers.get(self.words[first]) if stop == first + 1 else None)
                    if style:
                        yield Call(index, call.stop, call.args[1:], style)
                continue
            style = self.field_style(index, tables)
            if style is None and (index == 0 or self.words[index - 1] not in {".", ":", "function"}):
                style = readers.get(word)
            if style:
                call = self.call(index, style)
                if call and call.args:
                    yield call

    def wrappers(self, direct):
        indices = [call.name for call in direct]
        for index, word in enumerate(self.words):
            if word != "local" or self.words[index + 1:index + 2] != ["function"]:
                continue
            name = index + 2
            params = name + 1
            first = bisect_left(indices, params + 1)
            if first == len(indices) or not NAME.fullmatch(self.words[params + 1]):
                continue
            parameter = self.words[params + 1]
            stop = skip_function(self.tokens, index + 1)
            last = bisect_left(indices, stop, first)
            if any(self.words[call.args[0][0]:call.args[0][1]] == [parameter] for call in direct[first:last]):
                # configLookup is the public U.config adapter itself.
                if self.path != (LUA / "client/SCGameplayUtil.lua").as_posix() or self.words[name] != "configLookup":
                    yield name

    def reads(self, direct, wrappers):
        yield from direct
        declarations = {self.words[index]: index for index in wrappers}
        for index, word in enumerate(self.words):
            if word in declarations and index > declarations[word] and self.words[index - 1] not in {".", ":", "function"}:
                call = self.call(index, "wrapper")
                if call and call.args:
                    yield call

    def read_start(self, index):
        while True:
            if self.words[index] in {")", "]"}:
                opening = self.starts[index]
                before = opening - 1
                if before >= 0 and NAME.fullmatch(self.words[before]) and self.words[before] not in KEYWORDS:
                    index = before
                    continue
                return opening
            if index >= 2 and self.words[index - 1] == ".":
                index -= 2
            else:
                return index

    def numeric_conversion(self, call):
        first, stop = self.read_start(call.name), call.stop
        while first > 0 and self.words[first - 1] == "(" and self.ends[first - 1] == stop:
            if first >= 2 and self.words[first - 2] == "tonumber":
                return first - 2, stop + 1
            first, stop = first - 1, stop + 1
        return None

    def fallback(self, call):
        if call.style == "wrapper" and len(call.args) >= 2:
            default = self.literal(call.args[1])
            if default is not None:
                yield default, call.stop

        first, stop = self.read_start(call.name), call.stop
        while stop < len(self.words) and self.words[stop] == ")":
            opening = self.starts[stop]
            if opening != first - 1:
                break
            before = opening - 1
            if before >= 0 and self.words[before] == "tonumber":
                first = before
            elif before >= 0 and (
                NAME.fullmatch(self.words[before]) and self.words[before] not in KEYWORDS
                or self.words[before] in {")", "]", "}"}
            ):
                break
            else:
                first = opening
            stop += 1

        # In 'condition and read() or alternative', the alternative also
        # handles a false condition and belongs to the surrounding expression.
        if first > 0 and self.words[first - 1] in (BINARY | UNARY) - {"or"}:
            return
        if self.words[stop:stop + 1] == ["or"] and stop + 1 < len(self.words):
            first = stop + 1
            end = self.ends[first] + 1 if self.words[first] == "(" else first + (2 if self.words[first] == "-" else 1)
            value = self.literal((first, end))
            if value is not None and (end == len(self.words) or self.words[end] not in {"+", "-", "*", "/", "%", "^", "..", "and"}):
                yield value, end

    def local_read(self, call):
        first, stop = self.read_start(call.name), call.stop
        if self.words[call.name] == "pcall":
            return None
        # Grouping parentheses are harmless if they surround the whole read.
        while first > 0 and self.words[first - 1] == "(" and self.ends[first - 1] == stop:
            first, stop = first - 1, stop + 1
        if first >= 3 and self.words[first - 3] == "local" and self.words[first - 1] == "=":
            return (first - 3, stop), self.words[first - 2]
        return None

    def key_tables(self, catalog):
        # The existing configuration tables use a list of two-member rows.
        # A known catalog key identifies the parent and its sibling rows.
        parents = []
        rows = {}
        for index, word in enumerate(self.words):
            if word == "}":
                parents.pop()
            if word != "{":
                continue
            stop = self.ends[index]
            if parents and stop - index in {4, 5, 6}:
                parts = tuple(members(self.tokens, self.ends, index))
                if len(parts) == 2:
                    key, default = self.string(parts[0]), self.literal(parts[1])
                    if key is not None and default is not None:
                        rows.setdefault(parents[-1], []).append((key, default, (index, stop + 1)))
            parents.append(index)
        for group in rows.values():
            if any(key in catalog for key, _, _ in group):
                yield from group


def read_catalog(lua, issues):
    values = {}
    spans = {}
    for key, first, stop in lua.fields(lua.table("valueData")):
        span = first, stop
        if key in values:
            issues.append(lua.issue("duplicate-key", key, span, "catalog key is declared twice"))
        value = lua.literal((first + 2, stop))
        if value is None:
            issues.append(lua.issue("catalog-literal", key, span, "expected a number, boolean or string literal"))
        values[key] = value
        spans[key] = span

    aliases = {}
    for section, first, stop in lua.fields(lua.table("aliases")):
        if section in aliases:
            issues.append(lua.issue("duplicate-section", section, (first, stop), "section is declared twice"))
        opening = first + 2
        if lua.words[opening] != "{" or lua.ends[opening] != stop - 1:
            raise ValueError(f"{lua.path}:{lua.line(first)}: expected a section alias table")
        keys = {}
        for key, begin, end in lua.fields(opening):
            flat = lua.string((begin + 2, end))
            if key in keys:
                issues.append(lua.issue("duplicate-alias", f"{section}.{key}", (begin, end), "alias is declared twice"))
            if flat not in values:
                issues.append(lua.issue("alias-target", f"{section}.{key}", (begin, end), "alias must name a catalog key"))
            keys[key] = flat
        aliases[section] = keys
    return values, aliases, spans


def key_options(lua, span):
    key = lua.string(span)
    if key is not None:
        return (key,)
    # The expedition selects one of two literal keys in an and/or expression.
    first, stop = span
    if stop - first >= 5 and lua.words[stop - 4] == "and" and lua.words[stop - 2] == "or":
        return tuple(
            key for index in (stop - 3, stop - 1)
            if (key := lua.string((index, index + 1))) is not None
        )
    return ()


class StatementBlocks(LuaScopes):
    """Collect direct statement spans in each Lua block."""

    def __init__(self, source):
        super().__init__(source)
        self.groups = []
        self.active = []
        self.writes = set()

    def statements(self):
        group = []
        self.groups.append(group)
        self.active.append(group)
        super().statements()
        self.active.pop()

    def declare(self, names):
        self.writes.update(names)
        super().declare(names)

    def expressions(self, names=()):
        self.writes.update(name for name in names if name is not None)
        super().expressions(names)

    def statement(self):
        start, containing = self.index, self.writes
        self.writes = set()
        super().statement()
        self.active[-1].append((start, self.index, self.writes))
        containing.update(self.writes)
        self.writes = containing


def nil_default(lua, first, stop):
    words = lua.words
    if stop - first < 9 or words[first] != "if" or words[stop - 1] != "end":
        return None
    condition = first + 1
    if words[condition] == "(":
        then = lua.ends[condition] + 1
        if then != condition + 5:
            return None
        condition += 1
    else:
        then = condition + 3
    if words[then] != "then":
        return None
    left, equality, right = words[condition:condition + 3]
    name, assignment = words[then + 1:then + 3]
    if equality != "==" or assignment != "=" or (left, right) not in {(name, "nil"), ("nil", name)}:
        return None
    end = stop - 1
    while words[end - 1] == ";":
        end -= 1
    value = lua.literal((then + 3, end))
    return (name, value) if value is not None else None


def check_nil_defaults(lua, local_reads, stats, issues):
    if not local_reads:
        return
    names = {name for name, _ in local_reads.values()} | {"nil", "("}
    if not any(
        word == "if" and following in names
        for word, following in zip(lua.words, lua.words[1:])
    ):
        return
    blocks = StatementBlocks(lua.source)
    blocks.parse()
    for group in blocks.groups:
        pending = {}
        for first, stop, writes in group:
            guard = nil_default(lua, first, stop)
            if guard is not None and guard[0] in pending:
                name, value = guard
                for key in pending[name]:
                    stats["defaults"] += 1
                    issues.append(lua.issue("inline-default", key, (first, stop),
                                            f"remove nil fallback value {value.value!r}"))
            # An intervening declaration or assignment can replace the read.
            for name in writes:
                pending.pop(name, None)
            if (first, stop) in local_reads:
                name, keys = local_reads[first, stop]
                pending[name] = keys


def check_reads(lua, values, aliases, stats, issues, production):
    tables, readers = lua.config_aliases()
    direct = list(lua.direct_reads(tables, readers))
    calls = direct
    wrappers = ()
    while True:
        discovered = tuple(lua.wrappers(calls))
        if discovered == wrappers:
            break
        wrappers = discovered
        # A helper can forward to another local wrapper as well as to the
        # public read functions. Resolve those chains before checking sites.
        calls = sorted(lua.reads(direct, wrappers), key=lambda call: call.name)

    stats["wrappers"] += len(wrappers)
    if production:
        for index in wrappers:
            issues.append(lua.issue("config-wrapper", lua.words[index], (index, index + 1),
                                    "read the flat key at the caller"))
        for name in readers:
            index = lua.words.index(name)
            issues.append(lua.issue("config-reader-alias", name, (index, index + 1),
                                    "use the canonical live read"))

    local_reads = {}
    for call in calls:
        keys = key_options(lua, call.args[0])
        if call.style == "get" and len(call.args) >= 2:
            section = lua.string(call.args[0])
            key = lua.string(call.args[1])
            stats["sections"] += 1
            if production:
                issues.append(lua.issue("internal-section-read", f"{section}.{key}",
                                        (call.name, call.stop), "read the flat key"))
            if section is None or key is None:
                continue
            flat = aliases.get(section, {}).get(key)
            if flat is None:
                issues.append(lua.issue("unknown-section-key", f"{section}.{key}",
                                        (call.name, call.stop), "alias does not resolve"))
                continue
            keys = (flat,)
        else:
            sections = tuple(key for key in keys if key in aliases and key not in values)
            if production:
                for section in sections:
                    issues.append(lua.issue("internal-section-read", section,
                                            (call.name, call.stop), "read the flat key"))
            keys = tuple(FLAT_ALIASES.get(key, key) for key in keys if key not in sections)

        fallbacks = tuple(lua.fallback(call))
        conversion = lua.numeric_conversion(call)
        local_read = lua.local_read(call) if keys and call.style in {"get", "utility"} else None
        if local_read is not None:
            span, name = local_read
            local_reads[span] = name, keys
        for key in keys:
            stats["reads"] += 1
            if key not in values:
                issues.append(lua.issue("missing-key", key, (call.name, call.stop),
                                        "config key does not exist"))
            elif conversion and values[key] is not None and values[key].kind == "number":
                stats["coercions"] += 1
                issues.append(lua.issue("numeric-conversion", key, conversion,
                                        "catalog value already has number type"))
            for value, stop in fallbacks:
                stats["defaults"] += 1
                issues.append(lua.issue("inline-default", key, (call.name, stop),
                                        f"remove inline value {value.value!r}"))

    check_nil_defaults(lua, local_reads, stats, issues)
    for key, value, span in lua.key_tables(values):
        stats["table_defaults"] += 1
        issues.append(lua.issue("key-table-default", key, span, f"remove inline value {value.value!r}"))
    return tables


def member_chain(lua, start):
    names = [lua.words[start]]
    stop = start + 1
    while stop < len(lua.words):
        marker = lua.words[stop]
        if marker == "." and stop + 1 < len(lua.words):
            names.append(lua.words[stop + 1])
            stop += 2
        elif marker == "[":
            closing = lua.ends[stop]
            names.append(lua.string((stop + 1, closing)))
            stop = closing + 1
        else:
            break
    return names, stop


def is_config_table(names, owners):
    return (
        len(names) == 2 and names[0] in {"SC", "LivingFellows"} and names[1] == "Config"
        or len(names) == 1 and names[0] in owners
    )


def check_storage(lua, owners, issues, production):
    backing_aliases = {}
    for index, word in enumerate(lua.words):
        if lua.tokens[index].kind != "name" or lua.words[index - 1:index] in (["."], [":"]):
            continue
        names, stop = member_chain(lua, index)
        if word in {"SC", "LivingFellows"} and names[1:2] == ["Config"] and len(names) > 2:
            field = names[2]
        elif word in owners and len(names) > 1:
            field = names[1]
        else:
            field = backing_aliases.get(word)

        raw_access = index >= 2 and lua.words[index - 2:index] == ["rawget", "("]
        if production and raw_access and is_config_table(names, owners):
            call = lua.call(index - 2, "rawget")
            if len(call.args) == 2 and lua.string(call.args[1]) == "defaults":
                field = "defaults"
        if production and field == "defaults":
            issues.append(lua.issue("config-defaults-read", field, (index, stop),
                                    "read the live config key inside production Lua"))
        if field not in BACKING_FIELDS:
            continue

        if index >= 3 and lua.words[index - 3] == "local" and lua.words[index - 1] == "=":
            backing_aliases[lua.words[index - 2]] = field
        assignment = stop < len(lua.words) and lua.words[stop] == "="
        raw_write = index >= 2 and lua.words[index - 2:index] == ["rawset", "("]
        if assignment or raw_write:
            issues.append(lua.issue("config-storage-write", field, (index, stop),
                                    "use the owning config API instead of writing to its backing table"))


def audit(root):
    issues = []
    production, tests = Counter(), Counter()
    catalog = LuaFile(root, root / CATALOG)
    values, aliases, spans = read_catalog(catalog, issues)
    referenced = {key for mapping in aliases.values() for key in mapping.values()}
    for key in RUNTIME_KEYS:
        if key not in values:
            issues.append(Issue("missing-runtime-key", key, catalog.path, 1, "native Distance lookup"))
        referenced.add(key)

    for tree, stats in ((LUA, production), (Path("tests"), tests)):
        for path in sorted((root / tree).rglob("*.lua")):
            if path == root / CATALOG:
                continue
            lua = LuaFile(root, path)
            stats["files"] += 1
            if tree == LUA:
                referenced.update(
                    lua_string(token) for token in lua.tokens if token.kind in {"string", "long"}
                )
            owners = check_reads(lua, values, aliases, stats, issues, tree == LUA)
            check_storage(lua, owners, issues, tree == LUA)

    # Strings elsewhere in SCConfig count as readers too. The
    # declarations themselves can't make a key look live.
    declarations = [
        (opening, catalog.ends[opening])
        for opening in (catalog.table("valueData"), catalog.table("aliases"))
    ]
    referenced.update(
        lua_string(token) for index, token in enumerate(catalog.tokens)
        if token.kind in {"string", "long"}
        and not any(first <= index <= stop for first, stop in declarations)
    )
    for key in sorted(values.keys() - referenced):
        span = spans[key]
        if values[key] is not None:
            issues.append(catalog.issue("unused-key", key, span, "no production string reference"))
    return issues, len(values), sum(map(len, aliases.values())), production, tests


def check(root):
    issues, keys, aliases, production, tests = audit(root)
    for issue in issues:
        print(issue)
    if issues:
        print(f"CONFIG_CONTRACT_FAIL violations={len(issues)}")
        return 1
    print(f"CONFIG_CONTRACT_PASS catalog={keys} aliases={aliases} strict=true")
    for domain, stats in (("production", production), ("tests", tests)):
        print(domain + " " + " ".join(f"{field}={stats[field]}" for field in
              ("files", "reads", "defaults", "table_defaults", "wrappers", "sections", "coercions")))
    return 0


if __name__ == "__main__":
    raise SystemExit(check(ROOT))
