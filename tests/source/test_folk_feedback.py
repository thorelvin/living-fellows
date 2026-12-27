# SPDX-License-Identifier: MIT
"""Require an explicit UI category for shipped Strange Folk choice refusals."""

from collections import defaultdict
import re

from custody_registrations import skip_function
from test_config_contract import LUA, ROOT, LuaFile
from test_kahlua_headroom import LuaScopes


def refusals(path, roots):
    lua = LuaFile(ROOT, path)
    parser = LuaScopes(lua.source)
    functions = {}
    for index, word in enumerate(lua.words):
        if word != "function":
            continue
        opening = index + 1
        while lua.words[opening] not in {"(", "=", ","}:
            opening += 1
        if lua.words[opening] == "(" and opening > index + 1 and lua.words[opening - 1] != "function":
            name = "".join(lua.words[index + 1:opening])
            if re.fullmatch(r"\w+(?:\.\w+)?", name):
                functions[name] = (lua.ends[opening] + 1, skip_function(lua.tokens, index) - 1)

    seen = set()
    pending = [name for name in functions if name in roots or ("*.action" in roots and name.endswith(".action"))]
    while pending:
        name = pending.pop()
        if name in seen:
            continue
        seen.add(name)
        start, stop = functions[name]
        for index in range(start, stop):
            word = lua.words[index]
            if index + 1 < stop and lua.words[index + 1] == "(":
                call = word
                if index > start + 1 and lua.words[index - 1] == ".":
                    call = lua.words[index - 2] + "." + word
                if call in functions:
                    pending.append(call)
            if word != "return" or lua.words[index + 1:index + 3] not in (["false", ","], ["nil", ","]):
                continue
            parser.index = index + 3
            parser.expression()
            seen_reason = lua.tokens[index + 3:parser.index]
            if lua.words[parser.index:parser.index + 3] == [",", "false", ","]:
                first = parser.index + 3
                parser.index = first
                parser.expression()
                seen_reason += lua.tokens[first:parser.index]
            for offset, token in enumerate(seen_reason):
                comparison = offset > 0 and seen_reason[offset - 1].text in {"==", "~="}
                if not comparison and token.kind == "string" and re.fullmatch(r"[\w-]+:?", token.text[1:-1]):
                    yield token.text[1:-1]


def refusal_sources():
    client = ROOT / LUA / "client"
    roots = {path: {"*.action"} for path in client.glob("SCOddball*.lua")}
    roots[client / "SCOddballs.lua"] = {"Oddballs.storyAction"}
    roots[client / "SCAddonFolk.lua"] = {"behavior.action"}
    roots[client / "SCFolkExchange.lua"] = {"Exchange.run"}
    roots[client / "SCFactionRecruitment.lua"] = {
        "Recruitment.ask", "Recruitment.startTrial", "Recruitment.decide", "Recruitment.returnNow",
    }
    roots[client / "SCTrade.lua"] = {"Trade.exchangeFolk"}
    roots[client / "SCFactions.lua"] = {
        "Factions.forceStanding", "Factions.adjustStanding",
        "Factions.detachMemberForRecruitment", "Factions.restoreMemberFromRecruitment",
    }
    roots[client / "SCGameplayUtil.lua"] = {"U.transferItemVerified"}
    roots[client / "SCOddballKit.lua"] = {"Kit.transferWornItem"}
    roots[client / "SCOddballExchange.lua"] = {"X.take"}
    roots[client / "SCCommands.lua"] = {"Commands.beginFactionTrial", "Commands.completeFactionTrial"}
    roots[client / "SCAddonDialogue.lua"] = {"Dialogue.open"}
    roots[ROOT / LUA / "shared" / "SCFolkDefinition.lua"] = {"Definition.choiceResult"}
    result = defaultdict(set)
    for path, entries in roots.items():
        for code in refusals(path, entries):
            result[code].add(path.stem)
    return result


if __name__ == "__main__":
    source = (ROOT / LUA / "client/SCUIFolkFeedback.lua").read_text(encoding="utf-8")
    categories = dict(re.findall(r'^    \["([^"]+)"\] = "(distance|items|unavailable)",$', source, re.M))
    unsorted = refusal_sources().keys() - categories.keys()
    assert not unsorted, f"Unsorted Strange Folk refusal codes: {sorted(unsorted)}"
