# SPDX-License-Identifier: MIT
"""Keep outer expedition phases declared and their writes behind the setter."""

from __future__ import annotations

import argparse
from pathlib import Path

from custody_registrations import nesting, tokenize
from test_config_contract import lua_string
from test_expedition_kinds import CLIENT, FAMILY, selector
from test_kahlua_headroom import KEYWORDS, LuaScopes


PHASE_MODULE = "SCExpeditionPhases.lua"
SCOUT_RECEIVERS = {"scout", "itinerary"}
# These fields belong to independent state machines.
OTHER_WRITERS = {
    "SCExpedition.lua": {"itinerary.road", "line", "report", "scout.trapLine"},
    "SCExpeditionCar.lua": {"trapLine"},
    "SCExpeditionIntegration.lua": {"record.trapLine"},
    "SCExpeditionKinds.lua": {"report"},  # Phase copied to the radio progress snapshot.
    "SCExpeditionTrapLine.lua": {"line"},
    "SCExpeditionWood.lua": {"state"},
    "SCFishing.lua": {"state"},
    "SCPersistence.lua": {"job"},
    "SCHomeTrip.lua": {"proof"},
}


def member_path(tokens):
    words = [token.text for token in tokens]
    if not tokens or tokens[0].kind != "name":
        return None
    names = [words[0]]
    index = 1
    while index < len(words):
        name, end = selector(tokens, words, index)
        if name is None:
            return None
        names.append(name)
        index = end
    return ".".join(names)


def phase_receiver(target):
    words = [token.text for token in target]
    if words[-2:] == [".", "phase"]:
        return member_path(target[:-2]) or "<expression>"
    if len(target) > 3 and words[-3] == "[" and words[-1] == "]" and lua_string(target[-2]) == "phase":
        return member_path(target[:-3]) or "<expression>"
    return None


class PhaseAssignments(LuaScopes):
    """Read full Lua assignment destinations, including parallel and bracket writes."""

    def __init__(self, source, tokens):
        super().__init__(source)
        if len(tokens) + 1 != len(self.tokens):
            raise ValueError("phase assignment tokenizer disagrees with Lua scopes")
        self.source_tokens = tokens
        self.writes = []

    def assignment_target(self):
        start = self.index
        self.prefix()
        return start, self.index

    def statement(self):
        if self.peek() in KEYWORDS or self.peek() == ";":
            return super().statement()
        targets = [self.assignment_target()]
        while self.accept(","):
            targets.append(self.assignment_target())
        if len(targets) == 1 and self.peek() != "=":
            return
        self.expect("=")
        for start, stop in targets:
            receiver = phase_receiver(self.source_tokens[start:stop])
            if receiver is not None:
                self.writes.append((self.current.identity, self.tokens[start][1], receiver))
        self.expressions()


def declared_phase_ids(source):
    tokens = list(tokenize(source))
    words = [token.text for token in tokens]
    ends = nesting(tokens)
    start = next(
        (index + 4 for index in range(len(words)) if words[index:index + 5] == ["Phases", ".", "rows", "=", "{"]),
        None,
    )
    if start is None:
        raise ValueError("missing Phases.rows table")
    ids = set()
    index = start + 1
    while index < ends[start]:
        if words[index] in {",", ";"}:
            index += 1
            continue
        if words[index:index + 3] != ["{", "id", "="]:
            raise ValueError("expected a phase row beginning with an id")
        phase = lua_string(tokens[index + 3])
        if not phase or phase in ids:
            raise ValueError(f"missing or duplicate declared phase {phase!r}")
        ids.add(phase)
        index = ends[index] + 1
    if not ids:
        raise ValueError("empty Phases.rows table")
    return ids


def scout_phase_end(tokens, words, start):
    previous, current = None, words[start]
    end = start + 1
    while True:
        member, following = selector(tokens, words, end)
        if member is None:
            break
        previous, current, end = current, member, following
    if previous in SCOUT_RECEIVERS and current == "phase":
        return end
    return None


def phase_literals(tokens, ends):
    words = [token.text for token in tokens]
    for index, word in enumerate(words):
        if tokens[index].kind == "name" and (index == 0 or words[index - 1] not in {".", ":"}):
            end = scout_phase_end(tokens, words, index)
            if end is not None:
                start = index
                while start > 0 and ends.get(start - 1) == end and words[start - 1] == "(":
                    start, end = start - 1, end + 1
                if end + 1 < len(words) and words[end] in {"==", "~="}:
                    yield tokens[end + 1]
                if start >= 2 and words[start - 1] in {"==", "~="}:
                    yield tokens[start - 2]
        if word not in {"Phases", "ExpeditionPhases"} or words[index + 1:index + 2] != ["."]:
            continue
        if words[index + 2:index + 4] not in (["set", "("], ["restore", "("]):
            continue
        close = ends[index + 3]
        argument = index + 4
        while argument < close and words[argument] != ",":
            argument = ends.get(argument, argument) + 1
        # The second argument may be a conditional expression.
        for index in range(argument + 1, close):
            if words[index - 1] not in {"==", "~="} and words[index + 1] not in {"==", "~="}:
                yield tokens[index]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--client", type=Path, default=CLIENT)
    args = parser.parse_args()
    files = (*FAMILY, "SCExpeditionKinds.lua", "SCExpeditionTrapLine.lua", PHASE_MODULE)
    try:
        phase_ids = declared_phase_ids((args.client / PHASE_MODULE).read_text(encoding="utf-8-sig"))
        errors = []
        writers = 0
        for filename in files:
            source = (args.client / filename).read_text(encoding="utf-8-sig")
            tokens = list(tokenize(source))
            program = PhaseAssignments(source, tokens)
            program.parse()
            for owner, line, receiver in program.writes:
                if filename == PHASE_MODULE and owner == "assign" and receiver == "scout":
                    writers += 1
                elif receiver not in OTHER_WRITERS.get(filename, ()):
                    errors.append(f"{filename}:{line} {owner} wrote {receiver}.phase outside the setter")
            for token in phase_literals(tokens, nesting(tokens)):
                literal = lua_string(token)
                if literal is not None and literal not in phase_ids:
                    line = source.count("\n", 0, token.start) + 1
                    errors.append(f"{filename}:{line} refers to undeclared expedition phase {literal!r}")
        if writers != 1:
            errors.append(f"expected one outer phase writer in {PHASE_MODULE}, found {writers}")
    except (OSError, ValueError) as error:
        errors = [str(error)]
    if errors:
        for error in errors:
            print(f"EXPEDITION_PHASES_RATCHET_FAIL {error}")
        return 1
    print(f"EXPEDITION_PHASES_RATCHET_PASS phases={len(phase_ids)} files={len(files)} direct_writes=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
