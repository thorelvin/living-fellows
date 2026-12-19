# SPDX-License-Identifier: MIT
"""Pin the ordered native dispatch routes and their allocation-free call path."""

from __future__ import annotations

import argparse
from pathlib import Path

from test_config_contract import lua_string
from test_kahlua_headroom import LUA_ROOT
from test_module_layers import LayerScan, named_fields, table_entries


ROUTE_IDS = (
    "sit_ground", "stand_ground", "equip", "combat", "evasive_move", "window", "fence",
    "sheet_rope", "ladder", "vehicle", "downed", "recover_from_downed", "sit", "rest_bed",
    "work", "hand_signal", "ext_gesture", "ready_weapon", "lower_weapon", "visual",
    "room_sweep", "face_alert", "rear_scan", "rear_guard_watch", "face_formation",
    "face_conversation", "conversation_pose", "copy_player_posture",
)
DECISIONS = {"if", "elseif", "for", "while", "repeat", "and", "or"}


def route_table(scan):
    matches = [(start, value) for start, stop, value, _ in scan.assignment_spans
               if scan.words[start:stop] == ["Dispatch", ".", "routes"]]
    if len(matches) != 1:
        raise ValueError("Dispatch.routes must be one file-scope literal")
    assignment, value = matches[0]
    if scan.depths[assignment] != 1 or scan.words[value] != "{":
        raise ValueError("Dispatch.routes must be one file-scope literal")
    return value


def action_entries(scan, value, stop):
    if scan.words[value] == "{":
        return named_fields(scan, value)
    name = scan.words[value]
    if stop != value + 1:
        raise ValueError(f"route action set {name!r} must be a literal or a named set")
    matches = [opening for opening, _ in scan.tables
               if scan.words[opening - 3:opening] == ["local", name, "="]]
    if len(matches) != 1:
        raise ValueError(f"route action set {name!r} has no single literal definition")
    return named_fields(scan, matches[0])


def check_function(scan, start, label, limit):
    if scan.words[start] != "function":
        raise ValueError(f"{label} must declare a function at load")
    body = scan.words[start + 1:scan.function_ends[start]]
    if "{" in body or "function" in body:
        raise ValueError(f"{label} allocates a table or closure per call")
    complexity = 1 + sum(word in DECISIONS for word in body)
    if complexity > limit:
        raise ValueError(f"{label} complexity {complexity} exceeds {limit}")
    return complexity


def check(source):
    scan = LayerScan(source.read_text(encoding="utf-8-sig"), source.name)
    scan.parse()
    ids, predicates, actions = [], [], {}
    object_routes = []
    peak = 0
    for start, stop in table_entries(scan, route_table(scan)):
        if scan.words[start] != "{" or scan.ends[start] != stop - 1:
            raise ValueError("every route row must be a literal")
        fields = named_fields(scan, start)
        id_start, id_stop = fields["id"]
        route = lua_string(scan.raw[id_start]) if id_stop == id_start + 1 else None
        if route is None:
            raise ValueError("every route needs a literal ID")
        if route in ids:
            raise ValueError(f"duplicate route ID {route}")
        ids.append(route)
        if "requiresObject" in fields:
            object_routes.append(route)
        if ("actions" in fields) == ("handles" in fields):
            raise ValueError(f"{route} must declare either an action set or a family predicate")
        if "handles" in fields:
            predicates.append(route)
            peak = max(peak, check_function(scan, fields["handles"][0], f"{route}.handles", 40))
        else:
            value, following = fields["actions"]
            for action in action_entries(scan, value, following):
                if action in actions:
                    raise ValueError(f"action {action} belongs to both {actions[action]} and {route}")
                actions[action] = route
        peak = max(peak, check_function(scan, fields["run"][0], f"{route}.run", 40))
    if tuple(ids) != ROUTE_IDS:
        raise ValueError(f"native route order changed: {ids}")
    if predicates != ["combat", "work"]:
        raise ValueError(f"native route predicates changed: {predicates}")
    first, second = (ids.index(route) for route in predicates)
    for route in object_routes:
        if not first < ids.index(route) < second:
            raise ValueError(f"{route}.requiresObject must be between combat and work")

    for loader in ("buildRouteIndex", "install"):
        method = ["Dispatch", ".", loader, "("]
        calls = [index for index in range(1, len(scan.words) - len(method) + 1)
                 if scan.words[index:index + len(method)] == method
                 and scan.words[index - 1] != "function"]
        if len(calls) != 1 or scan.depths[calls[0]] != 1:
            raise ValueError(f"Dispatch.{loader} must run once at load")

    dispatch = None
    for start, stop in scan.functions:
        name = "".join(scan.words[start:stop])
        if name == "actions.dispatch":
            dispatch = check_function(scan, start - 1, name, 30)
        elif name.startswith("Dispatch.") and name not in {"Dispatch.buildRouteIndex", "Dispatch.install"}:
            peak = max(peak, check_function(scan, start - 1, name, 40))
    if dispatch is None:
        raise ValueError("missing native dispatch entry point")
    print(f"NATIVE_DISPATCH_ROUTES_PASS routes={len(ids)} actions={len(actions)} "
          f"dispatch_complexity={dispatch} peak_step_complexity={peak}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, default=LUA_ROOT / "client/SCNativeActions.lua")
    args = parser.parse_args()
    try:
        check(args.source)
    except (OSError, ValueError, KeyError) as error:
        print(f"NATIVE_DISPATCH_ROUTES_FAIL {error}")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
