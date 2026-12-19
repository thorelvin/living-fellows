# SPDX-License-Identifier: MIT
"""Reject protected ownership cleanup whose result is discarded without logging."""

import argparse
from pathlib import Path
import re

from custody_registrations import tokenize as raw_tokens
from test_config_contract import lua_string
from test_kahlua_headroom import LUA_ROOT, LuaScopes


# Match registrations by lexical scope and callback, so line moves cannot hide
# another discarded result. These callbacks only affect presentation or speech.
ALLOWED = {
    ("client/SCNativeActions.lua", "actions.startAnimal/cleanup", "self.stopSound"):
        "stop a shearing sound",
    ("client/SCNativeActions.lua", "firstAid.clearPresentation", "record.clearPresentation"):
        "clear optional action presentation",
    ("client/SCNativeFireActions.lua", "cleanupPresentation", "action.stopSound"):
        "stop a fire-lighting sound",
    ("client/SCNavRequest.lua", "traverseEdge", 'SC.role("crowdYield").crowdYieldClear'):
        "clear crowd-yield dialogue bookkeeping",
    ("client/SCPositioning.lua", "Positioning.beginConversation", "state.conversation.onCancel"):
        "notify the previous conversation during replacement",
    ("client/SCPositioning.lua", "Positioning.activeConversation", "conversation.onCancel"):
        "notify a conversation after clearing its timed-out or unavailable partner state",
    ("client/SCPositioning.lua", "Positioning.cancelConversation", "conversation.onCancel"):
        "notify a conversation after removing it from the positioning state",
}
CLEANUP_WORDS = {"cancel", "stop", "release", "clear", "settle"}
NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
CAMEL_WORD = re.compile(r"[A-Z]+(?=[A-Z][a-z]|[\d_]|$)|[A-Z]?[a-z]+|\d+")


class CleanupCalls(LuaScopes):
    """Collect only call statements, where Lua discards all return values."""

    def __init__(self, source):
        super().__init__(source)
        self.raw = list(raw_tokens(source))
        self.calls = []

    def statement(self):
        start = self.index
        callback = self.callback() if self.peek() == "pcall" and self.peek(1) == "(" else None
        owner = self.current.identity
        super().statement()
        if callback is not None and self.index == self.call_end(start + 1):
            self.calls.append((owner, callback, self.tokens[start][1]))

    def callback(self):
        offset = 2
        parentheses = 0
        while self.peek(offset) == "(":
            parentheses += 1
            offset += 1
        parts = [self.peek(offset)]
        if not NAME.fullmatch(parts[0]):
            return None
        offset += 1
        while self.peek(offset) == "." and NAME.fullmatch(self.peek(offset + 1)):
            parts.append(self.peek(offset + 1))
            offset += 2
            if parts[0] in {"SC", "LivingFellows"} and parts[1:] == ["role"]:
                if (self.peek(offset), self.peek(offset + 1), self.peek(offset + 2)) == ("(", "<string>", ")"):
                    role = lua_string(self.raw[self.index + offset + 1])
                    if role and NAME.fullmatch(role):
                        parts[-1] = f'role("{role}")'
                        offset += 3
        for _ in range(parentheses):
            if self.peek(offset) != ")":
                return None
            offset += 1
        if self.peek(offset) not in {",", ")"}:
            return None
        leaf = parts[-1]
        words = {word.lower() for word in CAMEL_WORD.findall(leaf)}
        if leaf == "finishNeeds" or words & CLEANUP_WORDS:
            return ".".join(parts)
        return None

    def call_end(self, opening):
        depth = 0
        for index in range(opening, self.index):
            token = self.tokens[index][0]
            if token == "(":
                depth += 1
            elif token == ")":
                depth -= 1
                if depth == 0:
                    return index + 1
        return None


def collect(root):
    files = sorted(root.rglob("*.lua"))
    if not files:
        raise ValueError(f"no Lua files under {root}")
    for file in files:
        relative = file.relative_to(root).as_posix()
        text = file.read_text(encoding="utf-8-sig")
        if "pcall" not in text:
            continue
        try:
            parser = CleanupCalls(text)
            parser.parse()
        except ValueError as error:
            raise ValueError(f"{relative}: {error}") from None
        for owner, callback, line in parser.calls:
            yield (relative, owner, callback), line


def verify_statement_boundary():
    parser = CleanupCalls("""
local consumed = pcall(SC.Navigation.cancel, actor)
consumed = pcall(SC.Actor.stop, actor)
if pcall(native.releaseCorpse, actor) then
    pcall(SC.Navigation.cancel, actor)
end
print(pcall(native.clearVisual, actor))
pcall(native.releaseCorpse, actor)()
-- pcall(native.settleDrag, actor)
local text = "pcall(native.settleDrag, actor)"
local function body()
    pcall((native.finishNeeds), actor)
    pcall(SC.role('crowdYield').crowdYieldClear, actor)
    return pcall(native.settleDrag, actor)
end
""")
    parser.parse()
    identities = [call[:2] for call in parser.calls]
    if identities != [("<file>", "SC.Navigation.cancel"), ("body", "native.finishNeeds"),
                      ("body", 'SC.role("crowdYield").crowdYieldClear')]:
        raise ValueError(f"cleanup scanner statement boundary regression: {identities}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua-root", type=Path, default=LUA_ROOT)
    parser.add_argument("--report", action="store_true", help="list all discarded cleanup results")
    args = parser.parse_args()
    try:
        verify_statement_boundary()
        root = args.lua_root.resolve()
        calls = list(collect(root))
    except (OSError, ValueError) as error:
        print(f"CLEANUP_CHECKS_FAIL: {error}")
        return 1

    if args.report:
        for (source, owner, callback), line in sorted(calls):
            print(f"{source}:{line}\t{owner}\t{callback}")
        print(f"CLEANUP_CHECKS_REPORT calls={len(calls)}")
        return 0

    allowed = set()
    problems = []
    for key, line in sorted(calls):
        source, owner, callback = key
        if key in ALLOWED and key not in allowed:
            allowed.add(key)
        else:
            problems.append(f"{source}:{line} [{owner}] discards pcall results for {callback}")
    # The full payload must prune an allowance if its callback goes away.
    if root == LUA_ROOT:
        for source, owner, callback in sorted(ALLOWED.keys() - allowed):
            problems.append(f"{source} [{owner}] remove stale allowance for {callback}")

    if problems:
        for problem in problems:
            print(problem)
        print(f"CLEANUP_CHECKS_FAIL findings={len(problems)}")
        return 1
    print(f"CLEANUP_CHECKS_PASS presentation_callbacks={len(allowed)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
