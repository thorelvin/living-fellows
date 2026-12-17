# SPDX-License-Identifier: MIT
"""Keep authored Folk IDs in the SCOddballs definitions table."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import json
from pathlib import Path

from custody_registrations import literal_token, members, named_fields, nesting, skip_function, tokenize
from test_config_contract import lua_string


ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "LivingFellows/42/media/lua/client/SCOddballs.lua"


@dataclass(frozen=True)
class Reference:
    folk_id: str
    form: str
    owner: str
    context: str
    line: int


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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=SOURCE)
    args = parser.parse_args()
    try:
        count, found = references(args.source.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError) as error:
        print(f"FOLK_REGISTRY_FAIL {error}")
        return 1
    if found:
        for reference in found:
            print(
                f"FOLK_REGISTRY_FAIL {args.source.name}:{reference.line}: "
                f"Folk ID {reference.folk_id!r} outside definitions "
                f"({reference.form}, {reference.owner}): {reference.context}"
            )
        return 1
    print(f"FOLK_REGISTRY_PASS definitions={count} references=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
