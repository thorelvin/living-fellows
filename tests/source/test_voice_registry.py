# SPDX-License-Identifier: MIT
"""Keep direct and aliased production dialogue writes on the owner registry."""

from __future__ import annotations

import argparse
from pathlib import Path

from custody_registrations import NAME, tokenize
from test_config_contract import lua_string


LUA_ROOT = Path(__file__).resolve().parents[2] / "LivingFellows/42/media/lua"


def chain(tokens, start):
    """Yield the names and source positions in a plain Lua member chain."""
    yield tokens[start].text, start
    index = start + 1
    while index + 1 < len(tokens):
        operator = tokens[index].text
        member = tokens[index + 1]
        if operator in {".", ":"} and NAME.fullmatch(member.text):
            yield member.text, index + 1
            index += 2
        elif operator == "[" and index + 2 < len(tokens) and tokens[index + 2].text == "]":
            value = lua_string(member)
            if value is None:
                return
            yield value, index + 1
            index += 3
        else:
            return


def violations(path):
    source = path.read_text(encoding="utf-8-sig")
    tokens = list(tokenize(source))
    heads = [i for i, token in enumerate(tokens) if NAME.fullmatch(token.text)
             and (i == 0 or tokens[i - 1].text not in {".", ":"})]
    aliases = {"Dialogue"}
    chains = {i: list(chain(tokens, i)) for i in heads}
    binds = []
    for index in heads:
        if index + 2 >= len(tokens) or tokens[index + 1].text != "=":
            continue
        right = index + 2
        while right < len(tokens) and tokens[right].text == "(":
            right += 1
        if right not in chains:
            continue
        binding = chains[right]
        last = binding[-1][1] + 1
        if last < len(tokens) and tokens[last].text in {"]", "("}:
            if tokens[last].text == "(" or last + 1 < len(tokens) and tokens[last + 1].text == "(":
                continue
        binds.append((tokens[index].text, binding))
    while True:
        discovered = {left for left, binding in binds if binding[-1][0] == "Dialogue"
                      or len(binding) == 1 and binding[0][0] in aliases}
        if discovered <= aliases:
            break
        aliases.update(discovered)

    approved = "if SC_TEST == true then\n    function Dialogue.register(topic, specification)"
    test_stub = source.find(approved) if path.name == "SCDialogue.lua" else -1
    seen = set()
    for index, accesses in chains.items():
        receiver = accesses[0][0] in aliases
        for name, member in accesses[1:]:
            if receiver and name == "register" and member not in seen:
                seen.add(member)
                position = tokens[member].start
                if test_stub <= position < test_stub + len(approved) and test_stub >= 0:
                    continue
                line = source.count("\n", 0, position) + 1
                yield f"{path}:{line}: production Dialogue.register access"
            receiver = name == "Dialogue"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua-root", default=LUA_ROOT, type=Path)
    root = parser.parse_args().lua_root
    files = sorted(root.rglob("*.lua"))
    if not files:
        parser.error(f"no Lua files at {root}")
    failures = [issue for path in files for issue in violations(path)]
    for issue in failures:
        print(issue)
    if failures:
        return 1
    print(f"Voice registry source check passed ({len(files)} Lua files)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
