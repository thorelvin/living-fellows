# SPDX-License-Identifier: MIT
"""Pin each named companion candidate score and formula weight."""

import argparse
from collections import Counter
from pathlib import Path
import re

from test_kahlua_headroom import LUA_ROOT, tokenize


EXPECTED = {
    "alert_close": 66,
    "alert_distant": 45,
    "base_work_assigned": 77,
    "base_work_routine": 58,
    "base_work_settlement": 86,
    "combat_base": 72,
    "combat_close_defense_quiet": 28,
    "combat_critical_floor": 112,
    "combat_external_human_not_urgent": 28,
    "combat_human_out_of_sight": 84,
    "combat_human_visible": 106,
    "combat_per_attacker": 17,
    "combat_pressure_weight": 5,
    "combat_stealth_quiet": 30,
    "combat_targetless_follow_cap": 28,
    "combat_targetless_own_task_cap": 20,
    "combat_weapons_free_bonus": 14,
    "conversation": 94,
    "departure_preparation": 86,
    "downtime_fallback": 10,
    "downtime_follow_indoors": 52,
    "downtime_follow_smoke_break": 62,
    "downtime_hold_post": 30,
    "downtime_passenger_reading": 85,
    "downtime_stay_habit": 52,
    "downtime_stay_without_habit": 30,
    "encounter_quiet": 48,
    "encounter_with_threat": 84,
    "expedition_delivery": 94,
    "expedition_forage": 86,
    "expedition_force_entry": 88,
    "expedition_fuel": 87,
    "expedition_trap_line": 86,
    "field_work": 93,
    "fishing": 86,
    "fishing_preparation": 86,
    "follow_board_vehicle": 110,
    "follow_during_indoor_downtime": 22,
    "follow_during_passenger_reading": 22,
    "follow_during_smoke_break": 22,
    "follow_expedition_moving": 82,
    "follow_regroup": 82,
    "follow_routine": 48,
    "follow_seek_care": 90,
    "force_tool_return": 77,
    "logistics_camp_deposit": 74,
    "logistics_field_return_cargo": 94,
    "logistics_field_return_cleanup": 94,
    "logistics_gift_or_weapon": 82,
    "logistics_overloaded": 92,
    "logistics_routine": 74,
    "medical_receiving_care": 150,
    "medical_rescue_base": 64,
    "medical_self_base": 96,
    "medical_self_critical_bleed": 114,
    "medical_self_downed": 140,
    "medical_self_per_bleed": 8,
    "medical_wound_care": 60,
    "needs_active": 112,
    "needs_base": 62,
    "needs_pee_due": 68,
    "needs_pee_overdue": 86,
    "needs_pressure_weight": 42,
    "retreat_order": 122,
    "retreat_player_avoid": 125,
    "scavenge_follow_settled": 58,
    "scavenge_retained_search": 76,
    "scavenge_stay_or_guard": 40,
    "scavenge_survey": 32,
    "tactical_direct_order": 56,
    "tactical_hold_post": 56,
    "tactical_work_order": 62,
    "water_refill": 59,
    "wood": 86,
    "wood_preparation": 86,
}
TABLE = re.compile(r"^local PRIORITY\s*=\s*\{(.*?)^\}", re.MULTILINE | re.DOTALL)
ENTRY = re.compile(r"([a-z][a-z0-9_]*)\s*=\s*(\d+),")


def verify(source):
    tables = TABLE.findall(source)
    if len(tables) != 1:
        raise ValueError("SCDecision must declare one local PRIORITY table")

    declared = {}
    for line in tables[0].splitlines():
        entry = line.partition("--")[0].strip()
        if not entry:
            continue
        field = ENTRY.fullmatch(entry)
        if field is None:
            raise ValueError(f"invalid priority entry: {entry}")
        name, value = field.groups()
        if name in declared:
            raise ValueError(f"duplicate priority entry: {name}")
        declared[name] = int(value)

    tokens = [token for token, _ in tokenize(source)]
    references = Counter(
        name for owner, dot, name in zip(tokens, tokens[1:], tokens[2:])
        if owner == "PRIORITY" and dot == "."
    )
    problems = []
    for name in sorted(declared.keys() | EXPECTED.keys() | references.keys()):
        expected = EXPECTED.get(name)
        actual = declared.get(name)
        if actual != expected:
            problems.append(f"{name}: expected {expected}, found {actual}")
        if expected is not None and references[name] != 1:
            problems.append(f"{name}: expected one reference, found {references[name]}")
        if expected is None and actual is None:
            problems.append(f"{name}: referenced but has no priority entry")
    if problems:
        raise ValueError("\n".join(problems))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=LUA_ROOT / "client/SCDecision.lua")
    args = parser.parse_args()
    try:
        verify(args.source.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError) as error:
        print(f"DECISION_PRIORITIES_FAIL {error}")
        return 1
    print(f"DECISION_PRIORITIES_PASS priorities={len(EXPECTED)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

