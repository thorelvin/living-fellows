# SPDX-License-Identifier: MIT
"""Check the field lifetimes of pooled combat contexts."""

from pathlib import Path

from custody_registrations import nesting, tokenize
from test_config_contract import lua_string
from test_kahlua_headroom import KEYWORDS, LuaScopes


COMBAT = Path(__file__).resolve().parents[2] / "LivingFellows/42/media/lua/client/SCCombat.lua"
RECYCLERS = {
    "update": "UpdateStages.recycleContext",
    "offer": "actionUtilities",
    "score": "TargetScoring.recycle",
    "pair": "PairSelection.recycleContext",
    "retreat": "Retreat.recycleExecution",
}
NAMED_CONTEXTS = {
    "Offer.": "offer",
    "TargetScoring.": "score",
    "PairSelection.": "pair",
    "Retreat.": "retreat",
}
CONTEXT_ENTRYPOINTS = {
    ("ctx", "Combat.update"): "update",
    ("context", "actionUtilities"): "offer",
    ("context", "Combat.scoreTargets"): "score",
    ("context", "addNearbyGrounded"): "score",
    ("context", "Combat._selectViablePairForTests"): "pair",
    ("context", "selectViablePair"): "pair",
    ("pairContext", "UpdateStages.chooseAction"): "pair",
    ("context", "executeRetreat"): "retreat",
    # Counter helpers borrow the active UpdateStages context.
    ("context", "executeRetreatCounter"): "update",
    ("context", "Retreat.fastCounter"): "update",
    ("context", "Retreat.weaponCounter"): "update",
    ("context", "Retreat.contactCounter"): "update",
}
BOUNDED_SLOTS = {
    ("PairSelection.scoreOffers", "band"): range(1, 4),
    ("Retreat.trySquare", "count"): range(1, 7),
}
SCORE_ARRAY = ("candidate array",)
SCORE_DRAIN = ("for", "index", "=", "1", ",", "#", "context", "do")


def context_group(receiver, owner):
    entrypoint = CONTEXT_ENTRYPOINTS.get((receiver, owner))
    if entrypoint is not None:
        return entrypoint
    if receiver == "ctx" and owner.startswith("UpdateStages."):
        return "update"
    if receiver == "context":
        return next((group for prefix, group in NAMED_CONTEXTS.items() if owner.startswith(prefix)), None)
    return None


class ContextAssignments(LuaScopes):
    """Use Lua's assignment grammar so reads and nested member writes do not count."""

    def __init__(self, source):
        super().__init__(source)
        self.source_tokens = list(tokenize(source))
        if len(self.tokens) != len(self.source_tokens) + 1:
            raise ValueError("Combat context tokenizers disagree")
        self.fields = {}
        self.clears = {}
        self.initializes = {}
        self.possible_returns = set()
        self.drain_depth = None
        self.drain_cleared = False
        self.drain_interrupted = False

    def assignment_target(self):
        start = self.index
        name = self.prefix()
        return name, self.source_tokens[start:self.index], self.tokens[start][1]

    def statement(self):
        scope = self.current.identity
        word = self.peek()
        if word == "return" and (scope in RECYCLERS.values() and scope != "actionUtilities"
                                 or scope in {"Offer.retreat", "TargetScoring.validate"}
                                 or scope == "actionUtilities" and self.clears.get("offer")):
            self.possible_returns.add(scope)
        if scope == "TargetScoring.validate":
            if word in {"break", "return"} and self.drain_depth is not None:
                self.drain_interrupted = True
            if word == "for" and len(self.blocks) == 2 and scope not in self.possible_returns:
                prefix = self.source_tokens[self.index:self.index + len(SCORE_DRAIN)]
                if tuple(token.text for token in prefix) == SCORE_DRAIN:
                    return self.score_drain()
        if word == "function":
            # Lua's dotted and method declarations also assign a table member.
            start = self.index + 1
            end = start
            while self.tokens[end][0] not in {"(", "<eof>"}:
                end += 1
            if end > start:
                self.observe(self.source_tokens[start:end], False, self.tokens[start][1])
        if word in KEYWORDS or word == ";":
            return super().statement()

        targets = [self.assignment_target()]
        while self.accept(","):
            targets.append(self.assignment_target())
        if len(targets) == 1 and self.peek() != "=":
            return
        self.expect("=")
        expressions = []
        for index, (name, _, _) in enumerate(targets):
            start = self.index
            self.expression(name)
            expressions.append(start + 1 == self.index and self.tokens[start][0] == "nil")
            if not self.accept(","):
                break
        else:
            self.expressions()
        for index, (_, tokens, line) in enumerate(targets):
            self.observe(tokens, index < len(expressions) and expressions[index], line)

    def score_drain(self):
        # The scoring context also holds its candidate array. Validate clears
        # every numeric slot in the existing output loop before it is returned.
        self.drain_depth = len(self.blocks) + 1
        self.drain_cleared = False
        self.drain_interrupted = False
        super().statement()
        if self.drain_cleared and not self.drain_interrupted:
            self.clears.setdefault("score", {})[SCORE_ARRAY] = True
        self.drain_depth = None

    def bracket_fields(self, key, assigned_nil, line):
        scope = self.current.identity
        if len(key) == 1:
            field = lua_string(key[0])
            if field is not None:
                return (field,)
            if key[0].kind == "number" and key[0].text.isdecimal():
                return (int(key[0].text),)
            slots = BOUNDED_SLOTS.get((scope, key[0].text))
            if slots is not None:
                return slots
            if scope == "TargetScoring.validate" and key[0].text == "index":
                if assigned_nil and self.drain_depth == len(self.blocks):
                    self.drain_cleared = True
                    return ()
        if scope == "TargetScoring.collect" and tuple(token.text for token in key) == ("#", "context", "+", "1"):
            return (SCORE_ARRAY,)
        raise ValueError(f"{scope}:{line}: dynamic context assignment cannot be recycled")

    def observe(self, tokens, assigned_nil, line):
        if len(tokens) < 3:
            return
        scope = self.current.identity
        owner = scope.split("/", 1)[0]
        group = context_group(tokens[0].text, owner)
        if group is None:
            return
        resets = owner == RECYCLERS[group]
        words = [token.text for token in tokens]
        if len(tokens) == 3 and words[1] in {".", ":"}:
            fields = (words[2],)
        elif words[1] == "[" and nesting(tokens).get(1) == len(tokens) - 1:
            fields = self.bracket_fields(tokens[2:-1], assigned_nil, line)
        else:
            return

        direct = scope == owner and len(self.blocks) == 2
        for field in fields:
            if resets:
                if not assigned_nil or direct and owner not in self.possible_returns:
                    self.clears.setdefault(group, {})[field] = assigned_nil
            if not resets or group != "offer" and not assigned_nil:
                self.fields.setdefault(group, {}).setdefault(field, f"{scope}:{line}")
            if owner == "Offer.retreat" and direct and owner not in self.possible_returns:
                self.initializes.setdefault(group, set()).add(field)


def check(source):
    reads = ContextAssignments(source)
    reads.parse()
    for group in RECYCLERS:
        if not reads.fields.get(group) or not reads.clears.get(group):
            raise ValueError(f"missing {group} context writers or recycler")
        missing = {field: owner for field, owner in reads.fields[group].items()
                   if not reads.clears[group].get(field)
                   and field not in reads.initializes.get(group, ())}
        if missing:
            details = ", ".join(
                f"{field[0] if field == SCORE_ARRAY else field} ({missing[field]})"
                for field in sorted(missing, key=str)
            )
            raise ValueError(f"{group} context fields missing an unconditional reset: {details}")
    return {group: len(fields) for group, fields in reads.fields.items()}


if __name__ == "__main__":
    sizes = check(COMBAT.read_text(encoding="utf-8-sig"))
    counts = " ".join(f"{group}_fields={sizes[group]}" for group in RECYCLERS)
    print(f"COMBAT_CONTEXT_PASS {counts}")
