# SPDX-License-Identifier: MIT
"""Check that Lua harness manifests follow the stock Living Fellows load order."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys

from custody_registrations import skip_function, tokenize

LUA_ROOT = Path("LivingFellows/42/media/lua")
PRIVATE_PREFIX = Path("build/private-playtest")
# The main menu starts shared then client. The single-player world loader
# adds server scripts before entering the world.
LOAD_PHASES = ("shared", "client", "server")


def literal_requires(path: Path):
    tokens = list(tokenize(path.read_text(encoding="utf-8-sig")))
    index = 0
    while index < len(tokens):
        current = tokens[index].text
        if current == "function":
            # Function bodies are not part of module startup.
            index = skip_function(tokens, index)
            continue
        if current == "require" and index + 1 < len(tokens):
            after = tokens[index + 1]
            before = [token.text for token in tokens[max(0, index - 2):index]]
            argument = None
            if after.text == "(" and index + 2 < len(tokens):
                argument = tokens[index + 2]
            elif after.text == "," and before == ["pcall", "("] and index + 2 < len(tokens):
                argument = tokens[index + 2]
            elif not before or before[-1] not in {".", ":"}:
                argument = after
            if argument is not None and argument.kind == "string":
                name = argument.text[1:-1].replace("\\", "/").lower()
                yield name if name.endswith(".lua") else name + ".lua"
        index += 1


def game_order(project: Path):
    lua = project / LUA_ROOT
    ranks = {}
    loading = set()
    searchable = {}

    def load(path):
        if path in ranks or path in loading:
            return
        loading.add(path)
        for module in literal_requires(path):
            if module in searchable:
                load(searchable[module])
        loading.remove(path)
        ranks[path] = len(ranks)

    for phase in LOAD_PHASES:
        base = lua / phase
        entries = sorted(base.rglob("*.lua"), key=lambda path: path.relative_to(base).as_posix().lower())
        for path in entries:
            key = path.relative_to(base).as_posix().lower()
            # LuaManager.require searches active directories in load order.
            searchable.setdefault(key, path)
        for path in entries:
            load(path)
    return {path.relative_to(project).as_posix().lower(): index for path, index in ranks.items()}


def canonical_path(project: Path, filename: str):
    path = Path(filename)
    if not path.is_relative_to(project):
        return None
    path = path.relative_to(project)
    if path.is_relative_to(PRIVATE_PREFIX):
        path = path.relative_to(PRIVATE_PREFIX)
    return path.as_posix().lower()


def mismatches(project: Path, groups, ranks):
    seen = set()
    result = {}
    for group in groups:
        label = group["id"]
        if label in seen:
            raise ValueError(f"duplicate group name: {label}")
        seen.add(label)
        phases, files, reloaded = [], [], set()
        replay_names = {name.lower() for name in group.get("replay", ())}
        loaded = set()
        reset_names = {name.lower() for name in group.get("resets", ())}
        resets_seen = set()
        for filename in group["files"]:
            name = Path(filename).name.lower()
            if name in reset_names:
                phases.append(files)
                files = []
                loaded.clear()
                resets_seen.add(name)
            path = canonical_path(project, filename)
            if path not in ranks:
                continue
            name = Path(path).name
            if path in loaded and name in replay_names:
                reloaded.add(name)
                continue
            loaded.add(path)
            files.append(path)
        if reloaded != replay_names:
            raise ValueError(f"{label} declares Lua replays that did not run: {sorted(replay_names - reloaded)}")
        if resets_seen != reset_names:
            raise ValueError(f"{label} declares absent namespace resets: {sorted(reset_names - resets_seen)}")
        phases.append(files)
        inversions = [
            (first, second)
            for files in phases
            for first, second in zip(files, files[1:])
            if ranks[first] > ranks[second]
        ]
        if inversions:
            result[label] = inversions
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    default_project = Path(__file__).resolve().parents[2]
    parser.add_argument("--project", type=Path, default=default_project)
    parser.add_argument("--debt", type=Path, default=Path(__file__).with_name("game_load_order_debt.json"))
    parser.add_argument("--order", type=Path)
    parser.add_argument("--update-order", action="store_true", help="Rebuild the module order list from the production Lua")
    parser.add_argument("--reduce", action="store_true", help="Remove fixed groups and lower their inversion counts")
    parser.add_argument("--report", action="store_true", help="Print ranked modules and the observed inversions")
    args = parser.parse_args()
    project = args.project.resolve()
    order_file = args.order or project / "tests/essential/GameLuaOrder.txt"
    ranks = game_order(project)
    if not ranks:
        print("No production Lua files found for the game load-order check.", file=sys.stderr)
        return 1
    order = "\n".join(ranks) + "\n"
    if args.update_order:
        order_file.write_text(order, encoding="utf-8")
        return 0
    if not args.report and order_file.read_text(encoding="utf-8-sig") != order:
        print("GameLuaOrder.txt is stale. Run python tests/source/test_game_load_order.py --update-order.", file=sys.stderr)
        return 1
    groups = json.loads(sys.stdin.buffer.read().decode("utf-8-sig"))
    if not groups:
        print("No Lua groups were exported for the game load-order check.", file=sys.stderr)
        return 1
    violations = mismatches(project, groups, ranks)
    observed = {label: len(sequence) for label, sequence in sorted(violations.items())}

    if args.report:
        print(json.dumps({"order": ranks, "debt": observed}, indent=2))
        return 0

    permitted = json.loads(args.debt.read_text(encoding="utf-8-sig"))
    regressions = [label for label, count in observed.items() if count > permitted.get(label, 0)]
    if regressions:
        for label in regressions:
            previous = permitted.get(label, 0)
            if previous:
                print(f"{label} gained order inversions ({previous} -> {observed[label]}).", file=sys.stderr)
            else:
                print(f"{label} is a new out-of-order group.", file=sys.stderr)
            for first, second in violations[label]:
                print(f"  {Path(second).name} belongs before {Path(first).name}", file=sys.stderr)
        return 1
    if args.reduce:
        args.debt.write_text(json.dumps(observed, indent=2) + "\n", encoding="utf-8")
    elif observed != permitted:
        print("Some load-order debt was removed. Record the decreases with --reduce.", file=sys.stderr)
        return 1
    print(f"GAME_TEST_LOAD_ORDER_PASS groups={len(groups)} modules={len(ranks)} out_of_order={len(observed)} "
          f"inversions={sum(observed.values())}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
