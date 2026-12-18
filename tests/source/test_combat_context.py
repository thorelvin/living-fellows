# SPDX-License-Identifier: MIT
"""Check the field lifetime of the pooled combat update and offer contexts."""

from pathlib import Path

from custody_registrations import nesting, tokenize
from test_config_contract import lua_string
from test_kahlua_headroom import KEYWORDS, LuaScopes


COMBAT = Path(__file__).resolve().parents[2] / "LivingFellows/42/media/lua/client/SCCombat.lua"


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

    def assignment_target(self):
        start = self.index
        name = self.prefix()
        return name, self.source_tokens[start:self.index], self.tokens[start][1]

    def statement(self):
        scope = self.current.identity
        word = self.peek()
        if word == "return" and (scope in {"Offer.retreat", "UpdateStages.recycleContext"}
                                 or scope == "actionUtilities" and self.clears.get("offer")):
            self.possible_returns.add(scope)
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

    def observe(self, tokens, assigned_nil, line):
        if len(tokens) < 3:
            return
        scope = self.current.identity
        owner = scope.split("/", 1)[0]
        receive = tokens[0].text
        if receive == "ctx" and (owner.startswith("UpdateStages.") or owner == "Combat.update"):
            group = "update"
            resets = owner == "UpdateStages.recycleContext"
        elif receive == "context" and (owner.startswith("Offer.") or owner == "actionUtilities"):
            group = "offer"
            resets = owner == "actionUtilities"
        else:
            return

        words = [token.text for token in tokens]
        if len(tokens) == 3 and words[1] in {".", ":"}:
            field = words[2]
        elif words[1] == "[" and nesting(tokens).get(1) == len(tokens) - 1:
            field = lua_string(tokens[2]) if len(tokens) == 4 else None
            if field is None:
                raise ValueError(f"{scope}:{line}: dynamic {receive} assignment cannot be recycled")
        else:
            return

        direct = scope == owner and len(self.blocks) == 2
        if resets:
            if not assigned_nil or direct and owner not in self.possible_returns:
                self.clears.setdefault(group, {})[field] = assigned_nil
        if not resets or owner == "UpdateStages.recycleContext" and not assigned_nil:
            self.fields.setdefault(group, {}).setdefault(field, f"{scope}:{line}")
        if owner == "Offer.retreat" and direct and owner not in self.possible_returns:
            self.initializes.setdefault(group, set()).add(field)


def check(source):
    reads = ContextAssignments(source)
    reads.parse()
    for group in ("update", "offer"):
        if not reads.fields.get(group) or not reads.clears.get(group):
            raise ValueError(f"missing {group} context writers or recycler")
        missing = {field: owner for field, owner in reads.fields[group].items()
                   if not reads.clears[group].get(field)
                   and field not in reads.initializes.get(group, ())}
        if missing:
            details = ", ".join(f"{field} ({owner})" for field, owner in sorted(missing.items()))
            raise ValueError(f"{group} context fields missing an unconditional reset: {details}")
    return {group: len(fields) for group, fields in reads.fields.items()}


if __name__ == "__main__":
    sizes = check(COMBAT.read_text(encoding="utf-8-sig"))
    print(f"COMBAT_CONTEXT_PASS update_fields={sizes['update']} offer_fields={sizes['offer']}")
