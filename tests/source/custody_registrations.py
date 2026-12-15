# SPDX-License-Identifier: MIT
"""Source-only proof for canonical item custody declarations and retirement order."""

from __future__ import annotations

from collections import Counter, defaultdict
from dataclasses import dataclass
import re

from test_kahlua_headroom import TOKEN


MARK = re.compile(r"(?:LF|SC)_[A-Za-z0-9_]+")
CANONICAL = {
    "LF_BaseReturnOwner": "SCWorkTransport",
    "LF_PersonalItem": "SCBanditRaidLoot",
    "LF_ProductionToolLoan": "SCExpeditionWood",
    "LF_TradeRecoveryBuildId": "SCTrade",
    "LF_TradeRecoveryId": "SCTrade",
    "LF_TradeRecoveryState": "SCTrade",
    "LF_WorkReceiptBuildId": "SCWorkTransport",
    "LF_WorkReceiptId": "SCWorkTransport",
    "LF_WorkTransport": "SCExpeditionWood",
}
DEATH_ORDER = (
    "LF_LogYardBundle",
    "LF_RefuelJobId",
    "LF_UpkeepJobId",
    "LF_CarUnloadJob",
    "LF_CleanToolJobId",
    "LF_CleanLiquidJobId",
    "LF_CleanConcentrateJobId",
    "LF_CleanWaterJobId",
)
OWNER = re.compile(r"SC[A-Z][A-Za-z0-9]+")
NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
REGISTRY_FILE = "shared/SCCustody.lua"


@dataclass(frozen=True)
class Token:
    text: str
    start: int
    stop: int
    kind: str


@dataclass
class Claim:
    file: str
    line: int
    name: str
    owner: str
    marks: tuple[str, ...]
    declarations: tuple[Token, ...]
    clears: bool
    order: dict[str, int]

    @property
    def location(self):
        return f"{self.file}:{self.line}"


def tokenize(source):
    offset = 0
    while offset < len(source):
        match = TOKEN.match(source, offset)
        if match is None:
            raise ValueError(f"line {source.count(chr(10), 0, offset) + 1}: unexpected Lua token")
        kind = match.lastgroup
        stop = match.end()
        if kind == "long":
            close = "]" + match["equals"] + "]"
            close_at = source.find(close, stop)
            if close_at < 0:
                raise ValueError("unfinished Lua long string or comment")
            stop = close_at + len(close)
        if kind not in {"space", "comment"} and not match[0].startswith("--"):
            yield Token(source[offset:stop], offset, stop, kind)
        offset = stop


def nesting(tokens):
    stack, ends = [], {}
    balanced = {"(": ")", "[": "]", "{": "}"}
    for index, token in enumerate(tokens):
        text = token.text
        if text in balanced:
            stack.append(index)
        elif text in balanced.values():
            if not stack or balanced[tokens[stack[-1]].text] != text:
                raise ValueError("unbalanced Lua delimiters")
            ends[stack.pop()] = index
    if stack:
        raise ValueError("unbalanced Lua delimiters")
    return ends


def skip_function(tokens, index):
    # A Lua for/while body opens at its 'do'. Repeat closes at 'until'.
    blocks = ["end"]
    for index in range(index + 1, len(tokens)):
        word = tokens[index].text
        if word in {"function", "if", "do"}:
            blocks.append("end")
        elif word == "repeat":
            blocks.append("until")
        elif word in {"end", "until"}:
            if word != blocks.pop():
                raise ValueError("unbalanced claim callback block")
            if not blocks:
                return index + 1
    raise ValueError("unfinished claim callback")


def members(tokens, ends, opening):
    if tokens[opening].text != "{":
        raise ValueError("expected literal table")
    start, cursor, closing = opening + 1, opening + 1, ends[opening]
    while cursor < closing:
        word = tokens[cursor].text
        if word in {",", ";"}:
            if start == cursor:
                raise ValueError("empty literal table field")
            yield start, cursor
            start, cursor = cursor + 1, cursor + 1
        elif cursor in ends:
            cursor = ends[cursor] + 1
        elif word == "function":
            cursor = skip_function(tokens, cursor)
        else:
            cursor += 1
    if start < closing:
        yield start, closing


def named_fields(tokens, ends, opening):
    fields = {}
    for first, stop in members(tokens, ends, opening):
        key = tokens[first].text
        if not NAME.fullmatch(key) or stop < first + 3 or tokens[first + 1].text != "=":
            raise ValueError("claim spec requires named fields")
        if key in fields:
            raise ValueError(f"duplicate claim field {key}")
        fields[key] = (first + 2, stop)
    return fields


def literal_token(tokens, span, what):
    if span is None or span[1] != span[0] + 1:
        raise ValueError(f"{what} must be one literal")
    return tokens[span[0]]


def string_token(token):
    value = token.text[1:-1] if token.kind == "string" else ""
    if not value or "\\" in value:
        raise ValueError("expected an unescaped quoted claim string")
    return value


def positive_integer(token):
    if token.kind != "number" or not token.text.isdecimal() or int(token.text) <= 0:
        raise ValueError("retirement position must be a positive integer")
    return int(token.text)


def aliases_before(tokens, opening):
    # Resolve an earlier unambiguous declaration of literal string constants.
    # A multi-name declaration is useful for the existing wood cargo and axe keys.
    constants = defaultdict(list)
    for index in range(opening):
        if tokens[index].text != "local":
            continue
        cursor, names = index + 1, []
        while cursor < opening and NAME.fullmatch(tokens[cursor].text):
            names.append(tokens[cursor].text)
            cursor += 1
            if tokens[cursor].text != ",":
                break
            cursor += 1
        if not names or tokens[cursor].text != "=":
            continue
        cursor += 1
        values = []
        for value_index in range(len(names)):
            if tokens[cursor].kind != "string":
                break
            values.append(tokens[cursor])
            cursor += 1
            if value_index < len(names) - 1:
                if tokens[cursor].text != ",":
                    break
                cursor += 1
        if len(values) == len(names) and tokens[cursor].text not in {",", "..", "or", "and", "+", "-", "*", "/", "%", "^"}:
            for name, value in zip(names, values):
                constants[name].append(value)
    return {name: values[0] for name, values in constants.items() if len(values) == 1}


def mark_literal(token, aliases):
    bound = aliases.get(token.text, token)
    name = string_token(bound)
    if not MARK.fullmatch(name):
        raise ValueError(f"not a classified item marker literal: {name}")
    return name


def holder_order(tokens, ends, fields, marks, aliases, clears):
    span = fields.get("deathOrder")
    if not clears:
        if span is not None:
            raise ValueError("deathOrder requires clearOnHolderGone = true")
        return {}
    if span is None:
        raise ValueError("clearOnHolderGone requires deathOrder")
    start, stop = span
    if tokens[start].text != "{":
        number = positive_integer(literal_token(tokens, span, "deathOrder"))
        if len(marks) != 1:
            raise ValueError("grouped retirement claims require a per-mark deathOrder")
        return {marks[0]: number}
    if ends[start] != stop - 1:
        raise ValueError("deathOrder must be a literal map")
    result = {}
    for key, last in members(tokens, ends, start):
        if tokens[key].text == "[":
            bound = literal_token(tokens, (key + 1, ends[key]), "deathOrder key")
            mark = mark_literal(bound, aliases)
            eq = ends[key] + 1
        else:
            mark = tokens[key].text
            eq = key + 1
        if tokens[eq].text != "=" or mark not in marks or mark in result:
            raise ValueError(f"invalid or duplicate deathOrder key {mark}")
        result[mark] = positive_integer(literal_token(tokens, (eq + 1, last), "deathOrder position"))
    if set(result) != set(marks):
        raise ValueError("deathOrder keys must exactly match the declared marks")
    return result


def claim_at(file, source, tokens, ends, opening):
    fields = named_fields(tokens, ends, opening)
    name = string_token(literal_token(tokens, fields.get("name"), "claim name"))
    owner = string_token(literal_token(tokens, fields.get("owner"), "claim owner"))
    if not OWNER.fullmatch(owner) or "check" not in fields:
        raise ValueError("claim must name an SC owner and declare its check")
    span = fields.get("marks")
    if span is None or tokens[span[0]].text != "{" or ends[span[0]] != span[1] - 1:
        raise ValueError("claim marks must be a literal list")
    aliases = aliases_before(tokens, opening)
    marks, declarations = [], []
    for bounds in members(tokens, ends, span[0]):
        token = literal_token(tokens, bounds, "mark")
        marks.append(mark_literal(token, aliases))
        # A quoted name in this private list is a declaration, not a reader.
        # An alias binding may also back a real reader, so retain its source.
        if token.kind == "string":
            declarations.append(token)
    if len(set(marks)) != len(marks):
        raise ValueError("duplicate marker in one claim")
    flag = fields.get("clearOnHolderGone")
    clears = False
    if flag is not None:
        flag_token = literal_token(tokens, flag, "clearOnHolderGone")
        if flag_token.text not in {"true", "false"}:
            raise ValueError("clearOnHolderGone must be a literal boolean")
        clears = flag_token.text == "true"
    order = holder_order(tokens, ends, fields, marks, aliases, clears)
    return Claim(file, source.count("\n", 0, tokens[opening].start) + 1, name, owner,
                 tuple(marks), tuple(declarations), clears, order)


def resolve_spec(tokens, ends, call_open, target):
    if tokens[target].text == "{":
        return target
    # A local named literal can make the owner's reload guard and call short.
    name = tokens[target].text
    if not NAME.fullmatch(name) or ends[call_open] != target + 1:
        raise ValueError("claim must use a literal or one unambiguous local spec")
    starts = [
        index + 3 for index in range(call_open - 3)
        if tuple(token.text for token in tokens[index:index + 4]) == ("local", name, "=", "{")
    ]
    if len(starts) != 1:
        raise ValueError(f"claim spec {name!r} has no unique local literal")
    return starts[0]


def source_claims(file, source):
    if not re.search(r"\.\s*claim\b", source):
        return [], []
    tokens = list(tokenize(source))
    ends = nesting(tokens)
    claims, errors = [], []
    bindings = {"Custody", "custody"}
    for index in range(len(tokens) - 5):
        values = tuple(token.text for token in tokens[index:index + 6])
        if values[0] == "local" and values[2:] == ("=", "SC", ".", "Custody"):
            bindings.add(values[1])
    for index in range(len(tokens) - 3):
        a, b, c, d = (token.text for token in tokens[index:index + 4])
        if a in bindings and b == "." and c == "claim" and d in {"(", "{"}:
            if index and tokens[index - 1].text == "function":
                continue
            target = index + 3
        else:
            continue
        try:
            opening = resolve_spec(tokens, ends, target, target + 1) if tokens[target].text == "(" else target
            if tokens[target].text == "(" and tokens[target + 1].text == "{" and ends[opening] + 1 != ends[target]:
                raise ValueError("claim takes exactly one spec")
            claims.append(claim_at(file, source, tokens, ends, opening))
        except (IndexError, KeyError, ValueError) as error:
            at = source.count("\n", 0, tokens[index].start) + 1
            errors.append(f"{file}:{at}: {error}")
    return claims, errors


def expected_owner(name, data):
    owners = data.get("owner", "").split(" / ")
    owner = CANONICAL.get(name)
    if owner is None and len(owners) == 1 and OWNER.fullmatch(owners[0]):
        owner = owners[0]
    if owner is None:
        raise ValueError(f"{name}: name one canonical registration owner")
    return owner


def legacy_errors(marks, sources, claims):
    errors = []
    declarations = defaultdict(list)
    for claim in claims:
        declarations[claim.file].extend(claim.declarations)
    for name, row in marks.items():
        if not row.get("knownReadOnly"):
            continue
        readers = Counter(site["file"] for site in row.get("readers", ())
                          if isinstance(site, dict) and isinstance(site.get("file"), str))
        actual = Counter()
        for file, source in sources.items():
            raw = len(re.findall(r"\b" + re.escape(name) + r"\b", source))
            ignored = sum(string_token(token) == name for token in declarations[file])
            if raw > ignored:
                actual[file] = raw - ignored
        if actual != readers:
            errors.append(f"{name}: legacy reader census changed after accounting for declarations")
    return errors


def verify(marks, sources):
    wanted = {name: row for name, row in marks.items() if row["kind"] == "custody"}
    errors, claims = [], []
    for file, source in sources.items():
        if file == REGISTRY_FILE:
            continue
        registrations, issues = source_claims(file, source)
        claims.extend(registrations)
        errors.extend(issues)

    by_name, by_mark = defaultdict(list), defaultdict(list)
    for claim in claims:
        by_name[claim.name].append(claim.location)
        expected_file = f"client/{claim.owner}.lua"
        if claim.file != expected_file:
            errors.append(f"{claim.name}: claim in {claim.location}; expected {expected_file} for {claim.owner}")
        for mark in claim.marks:
            by_mark[mark].append(claim)
            if mark not in wanted:
                errors.append(f"{mark}: {claim.location} claims a non-custody mark")
            elif expected_owner(mark, wanted[mark]) != claim.owner:
                errors.append(f"{mark}: registered owner {claim.owner}; expected {expected_owner(mark, wanted[mark])}")
    for name, locations in by_name.items():
        if len(locations) > 1:
            errors.append(f"{name}: duplicate claim name at " + ", ".join(locations))
    for mark, owners in by_mark.items():
        if len(owners) > 1:
            errors.append(f"{mark}: duplicate mark registration at " + ", ".join(claim.location for claim in owners))

    missing = wanted.keys() - by_mark.keys()
    errors.extend(f"{mark}: missing registration" for mark in sorted(missing))
    order = {}
    for claim in claims:
        for mark in claim.marks:
            expected = wanted.get(mark, {}).get("clearOnHolderGone") is True
            if claim.clears != expected:
                errors.append(f"{mark}: clearOnHolderGone must be {str(expected).lower()}")
        order.update(claim.order)
    expected_order = tuple(mark for mark in DEATH_ORDER if mark in wanted)
    if set(expected_order) != {mark for mark, data in wanted.items() if data["clearOnHolderGone"]}:
        errors.append("retirement baseline and marker metadata differ")
    if len(set(order.values())) != len(order):
        errors.append("duplicate holder retirement position")
    if tuple(sorted(order, key=order.get)) != expected_order:
        errors.append("holder retirement order differs from the original BaseFuel list")

    errors.extend(legacy_errors(wanted, sources, claims))
    return errors, claims, missing
