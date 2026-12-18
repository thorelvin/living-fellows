# SPDX-License-Identifier: MIT
"""Keep shared expedition code on registered trip definitions.

A type owner can still read its own values. Ordinary search categories and
road descriptors are separate from trip types and stay outside this check.
"""

from __future__ import annotations

import argparse
from collections import defaultdict
from pathlib import Path

from custody_registrations import tokenize
from test_config_contract import lua_string
from test_kahlua_headroom import LuaScopes

CLIENT = Path(__file__).resolve().parents[2] / "LivingFellows/42/media/lua/client"
EXCEPTIONS = Path(__file__).with_name("expedition_kind_exceptions.tsv")
FAMILY = (
    "SCExpedition.lua", "SCUIExpeditions.lua", "SCExpeditionIntegration.lua",
    "SCExpeditionCar.lua", "SCExpeditionTargets.lua", "SCExpeditionMap.lua",
    "SCExpeditionRoute.lua", "SCExpeditionFuel.lua", "SCHomeTrip.lua", "SCRadioOrders.lua",
    "SCForageExpedition.lua", "SCFishing.lua", "SCPersistence.lua", "SCDecision.lua",
    "SCExpeditionWood.lua",
)
OWN_KIND = {
    "SCExpeditionFuel.lua": "fuel", "SCHomeTrip.lua": "home", "SCForageExpedition.lua": "forage",
    "SCFishing.lua": "fish", "SCExpeditionWood.lua": "wood", "SCExpeditionTrapLine.lua": "trap_line",
}
KINDS = {"home", "wood", "scout", "search", "fuel", "trap_line", "forage", "fish", "fishing", "trap_set", "trap_check"}
CATEGORIES = {"fish", "forage", "trap_line"}
BLOCKS = {"trapLine": "trap_line", "search": "search", "wood": "wood",
          "fuel": "fuel", "forage": "forage", "home": "home"}
BLOCK_OWNERS = {"itinerary", "scout", "plan", "trip", "line", "state"}
FORMS = ("kind", "block", "category")
HEADER = ("file", "function", *FORMS)
COMPARISONS = {"==", "~="}


class FunctionOwners(LuaScopes):
    """Reuse the lexical parser's stable function names, including callbacks."""

    def __init__(self, source):
        super().__init__(source)
        self.owners = []

    def take(self):
        self.owners.append(self.current.identity)
        return super().take()


def selector(tokens, words, start):
    if words[start:start + 1] == ["."] and tokens[start + 1].kind == "name":
        return words[start + 1], start + 2
    if words[start:start + 1] == ["["] and words[start + 2:start + 3] == ["]"]:
        return lua_string(tokens[start + 1]), start + 3
    return None, start


def before_comparison(tokens, words, stop):
    if stop < 0:
        return None
    if tokens[stop].kind == "name":
        if words[stop - 2:stop + 1] == ["tripType", ".", "id"]:
            return "tripType"
        return words[stop]
    if words[stop] == "]" and words[stop - 2:stop - 1] == ["["]:
        return lua_string(tokens[stop - 1])
    return None


def after_comparison(tokens, words, start):
    if start >= len(tokens) or tokens[start].kind != "name":
        return None
    field, end = words[start], start + 1
    member, end = selector(tokens, words, end)
    while member is not None:
        field = "tripType" if field == "tripType" and member == "id" else member
        member, end = selector(tokens, words, end)
    return field


def checks(tokens, words):
    for index, token in enumerate(tokens):
        if token.kind == "name" and token.text in BLOCK_OWNERS:
            field, end = selector(tokens, words, index + 1)
            if field in BLOCKS and words[end:end + 1] not in (["."], ["["], ["="]):
                yield index, "block", BLOCKS[field]
        if token.kind not in {"string", "long"} or (literal := lua_string(token)) not in KINDS:
            continue
        field = None
        if index and words[index - 1] in COMPARISONS:
            field = before_comparison(tokens, words, index - 2)
        elif index + 1 < len(tokens) and words[index + 1] in COMPARISONS:
            field = after_comparison(tokens, words, index + 2)
        if field is None:
            continue
        if field.endswith(("kind", "Kind")) or field == "tripType":
            yield index, "kind", "fish" if literal == "fishing" else literal
        elif field.endswith(("category", "Category")) and literal in CATEGORIES:
            yield index, "category", literal


def counts(client):
    found = defaultdict(list)
    optional = ("SCExpeditionTrapLine.lua",) if (client / "SCExpeditionTrapLine.lua").is_file() else ()
    for filename in (*FAMILY, *optional):
        source = (client / filename).read_text(encoding="utf-8-sig")
        tokens = list(tokenize(source))
        parser = FunctionOwners(source)
        parser.parse()
        if len(parser.owners) != len(tokens) + 1:
            raise ValueError(f"token ownership does not match {filename}")
        for index, form, kind in checks(tokens, [token.text for token in tokens]):
            if kind == OWN_KIND.get(filename) or (
                filename == "SCExpeditionTrapLine.lua" and kind in {"trap_set", "trap_check"}
            ):
                continue
            key = (filename, parser.owners[index], form)
            found[key].append(source.count("\n", 0, tokens[index].start) + 1)
    return found


def render(found):
    functions = sorted({(name, fn) for name, fn, _ in found})
    rows = ["\t".join(HEADER)]
    for name, fn in functions:
        rows.append("\t".join((name, fn, *(str(len(found.get((name, fn, form), ()))) for form in FORMS))))
    return "\n".join(rows) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--client", type=Path, default=CLIENT)
    parser.add_argument("--exceptions", type=Path, default=EXCEPTIONS)
    parser.add_argument("--report", action="store_true", help="Print all current counts as TSV")
    args = parser.parse_args()
    found = counts(args.client)
    if args.report:
        print(render(found), end="")
        return 0
    if args.exceptions.read_text(encoding="utf-8-sig").splitlines() != ["\t".join(HEADER)]:
        print("EXPEDITION_KINDS_RATCHET_FAIL exception list must be empty")
        return 1
    if found:
        for (name, fn, form), lines in sorted(found.items()):
            locations = ",".join(map(str, lines))
            print(f"EXPEDITION_KINDS_RATCHET_FAIL {name}:{locations} {fn} reads raw expedition {form}")
        return 1
    print("EXPEDITION_KINDS_RATCHET_PASS exceptions=0 functions=0 kind=0 block=0 category=0 strict=true")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
