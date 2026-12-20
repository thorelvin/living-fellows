# SPDX-License-Identifier: MIT
"""Require Strange Folk discovery to use the shared meeting function."""

from __future__ import annotations

import argparse
from pathlib import Path

from test_config_contract import lua_string
from test_engine_call_names import LUA_PATH, PROJECT, LuaCalls


ENTRY_POINT = ("SCOddballKit.lua", "SC.Oddballs.markMet")
DELEGATES = {"SC.Factions.markDiscovered", "LivingFellows.Factions.markDiscovered"}


class FolkMeetingCalls(LuaCalls):
    def __init__(self, path):
        super().__init__(path.read_text(encoding="utf-8-sig"))
        self.file = path.name
        self.problems = []

    def prefix(self):
        start = self.index
        name = super().prefix()
        end = self.index
        if end - start >= 3:
            dotted = self.words[end - 2:end] == [".", "discovered"]
            indexed = (self.words[end - 3] == "[" and self.words[end - 1] == "]"
                       and lua_string(self.raw[end - 2]) == "discovered")
            if dotted or indexed:
                return self.tokens[end - 1][1]
        return name

    def expressions(self, names=()):
        for name in names:
            if isinstance(name, int) and (self.file, self.current.identity) != ENTRY_POINT:
                self.problems.append((name, "assigns discovered outside Oddballs.markMet"))
        super().expressions(tuple(None if isinstance(name, int) else name for name in names))

    def check(self):
        self.parse()
        for call in self.calls:
            if call.path in DELEGATES and (self.file, call.function) != ENTRY_POINT:
                self.problems.append((call.line, "calls Factions.markDiscovered outside Oddballs.markMet"))
        return sorted(self.problems)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua", type=Path, default=PROJECT / LUA_PATH)
    args = parser.parse_args()
    client = args.lua / "client"
    files = sorted([*client.glob("SCOddball*.lua"), client / "SCTerminalLockRival.lua"])
    if not (client / ENTRY_POINT[0]).is_file():
        parser.error(f"missing Folk meeting entry point under {client}")
    failures = []
    for path in files:
        try:
            failures.extend(f"{path.name}:{line}: {reason}" for line, reason in FolkMeetingCalls(path).check())
        except ValueError as error:
            failures.append(f"{path.name}: {error}")
    if failures:
        print("\n".join(failures))
        return 1
    print(f"FOLK_MEETING_SOURCE_PASS files={len(files)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
