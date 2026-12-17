# SPDX-License-Identifier: MIT
"""Keep authored Folk IDs in the SCOddballs definitions table."""

from __future__ import annotations

import argparse
from collections import Counter
from dataclasses import dataclass
import json
from pathlib import Path

from custody_registrations import literal_token, members, named_fields, nesting, skip_function, tokenize
from test_config_contract import lua_string


ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "LivingFellows/42/media/lua/client/SCOddballs.lua"
EXCEPTIONS = Path(__file__).with_name("folk_registry_exceptions.txt")


@dataclass(frozen=True)
class Reference:
    folk_id: str
    form: str
    owner: str
    context: str
    line: int

    @property
    def key(self):
        return self.folk_id, self.form, self.owner, self.context


def definition_ids(tokens, ends):
    words = [token.text for token in tokens]
    tables = [
        index + 3
        for index in range(len(tokens) - 3)
        if words[index:index + 4] == ["local", "definitions", "=", "{"]
    ]
    if len(tables) != 1:
        raise ValueError("expected one literal local definitions table")
    opening = tables[0]
    ids = set()
    for first, stop in members(tokens, ends, opening):
        if tokens[first].text != "{" or ends[first] != stop - 1:
            raise ValueError("expected a literal Folk definition")
        fields = named_fields(tokens, ends, first)
        token = literal_token(tokens, fields.get("id"), "Folk definition ID")
        folk_id = lua_string(token)
        if not folk_id or folk_id in ids:
            raise ValueError(f"expected a nonempty unique Folk ID, got {folk_id!r}")
        ids.add(folk_id)
    if not ids:
        raise ValueError("definitions has no Folk IDs")
    return opening, ends[opening], ids


def named_functions(tokens):
    for index, token in enumerate(tokens[:-1]):
        if token.text != "function" or tokens[index + 1].kind != "name":
            continue
        stop = index + 2
        while tokens[stop].text in {".", ":"} and tokens[stop + 1].kind == "name":
            stop += 2
        name = "".join(part.text for part in tokens[index + 1:stop])
        yield index, skip_function(tokens, index), name


def display_token(token):
    value = lua_string(token)
    return token.text if value is None else json.dumps(value, ensure_ascii=False)


def references(source):
    tokens = list(tokenize(source))
    opening, closing, ids = definition_ids(tokens, nesting(tokens))
    functions = list(named_functions(tokens))
    found = []
    for index, token in enumerate(tokens):
        if opening <= index <= closing:
            continue
        folk_id = token.text if token.kind == "name" else lua_string(token)
        if folk_id not in ids:
            continue
        owner = next((name for start, stop, name in reversed(functions) if start <= index < stop), "<file>")
        context = " ".join(display_token(part) for part in tokens[max(0, index - 4):index + 5])
        form = "identifier" if token.kind == "name" else "string"
        found.append(Reference(folk_id, form, owner, context, source.count("\n", 0, token.start) + 1))
    return len(ids), found


def read_exceptions(path):
    allowed = Counter()
    for number, line in enumerate(path.read_text(encoding="utf-8-sig").splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        entry = json.loads(line)
        if not isinstance(entry, list) or len(entry) != 4 or not all(isinstance(field, str) and field for field in entry):
            raise ValueError(f"{path.name}:{number}: expected a Folk ID, token form, owner and token context")
        allowed[tuple(entry)] += 1
    return allowed


def verify(source, found, allowed):
    remaining = allowed.copy()
    problems = []
    for reference in found:
        if remaining[reference.key]:
            remaining[reference.key] -= 1
        else:
            problems.append(
                f"{source.name}:{reference.line}: Folk ID {reference.folk_id!r} outside definitions "
                f"({reference.form}, {reference.owner}): {reference.context}"
            )
    for (folk_id, form, owner, context), count in sorted((+remaining).items()):
        problems.append(f"unused Folk ID exception {folk_id!r} ({form}, {owner}, {count}): {context}")
    if problems:
        raise ValueError("\n".join(problems))


def record_exceptions(path, found):
    # Bootstrap once from the integrated S1 source. Thereafter remove entries
    # when their references are removed, so newly introduced sites fail CI.
    with path.open("x", encoding="utf-8", newline="\n") as output:
        for key in sorted(reference.key for reference in found):
            output.write(json.dumps(key, ensure_ascii=False) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=SOURCE)
    parser.add_argument("--exceptions", type=Path, default=EXCEPTIONS)
    parser.add_argument("--record-exceptions", action="store_true", help="create a missing initial exception ledger")
    args = parser.parse_args()
    try:
        count, found = references(args.source.read_text(encoding="utf-8-sig"))
        if args.record_exceptions:
            record_exceptions(args.exceptions, found)
            print(f"FOLK_REGISTRY_EXCEPTIONS_RECORDED definitions={count} exceptions={len(found)}")
            return 0
        allowed = read_exceptions(args.exceptions)
        verify(args.source, found, allowed)
    except (OSError, ValueError) as error:
        print(f"FOLK_REGISTRY_FAIL {error}")
        return 1
    print(f"FOLK_REGISTRY_PASS definitions={count} references={len(found)} exceptions={sum(allowed.values())}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
