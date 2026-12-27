# SPDX-License-Identifier: MIT
"""Each stable representation of companion downtime accounts for every field."""

from custody_registrations import skip_function
from test_config_contract import LUA, ROOT, LuaFile


def downtime_fields(path, function):
    lua = LuaFile(ROOT, ROOT / LUA / path)
    start = next(index for index, word in enumerate(lua.words)
                 if word == "function" and lua.words[index + 1:index + 1 + len(function)] == function)
    stop = skip_function(lua.tokens, start)
    matches = [
        index + 2 for index in range(start, stop)
        if lua.words[index:index + 3] == ["downtime", "=", "{"]
        and lua.words[index - 1] in {"{", ","}
    ]
    assert len(matches) == 1, (path, matches)
    return {field for field, _, _ in lua.fields(matches[0])}


if __name__ == "__main__":
    sources = {
        "client/SCCommands.lua": ["writeStable", "("],
        "shared/SCRegistry.lua": ["defaultState", "("],
        "client/SCPersistence.lua": ["persistence", ".", "captureRecord", "("],
    }
    fields = {path: downtime_fields(path, function) for path, function in sources.items()}
    expected = set.union(*fields.values())
    for path, actual in fields.items():
        assert actual == expected, f"{path} omits downtime fields {sorted(expected - actual)}"
