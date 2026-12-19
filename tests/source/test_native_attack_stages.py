# SPDX-License-Identifier: MIT
"""Pin the order and complexity of the native attack pipeline."""

import argparse
from pathlib import Path

from test_kahlua_headroom import LUA_ROOT
from test_module_layers import LayerScan
from test_native_dispatch_routes import DECISIONS


STAGES = (
    "target", "holdAndReady", "reach", "provider", "capability",
    "receipts", "vehicle", "aim", "swing",
)


def complexity(words, name, limit):
    result = 1 + sum(word in DECISIONS for word in words)
    if result > limit:
        raise ValueError(f"{name} complexity {result} exceeds {limit}")
    return result


def check(source):
    scan = LayerScan(source.read_text(encoding="utf-8-sig"), source.name)
    scan.parse()
    functions = {
        "".join(scan.words[start:stop]): scan.words[stop:scan.function_ends[start - 1]]
        for start, stop in scan.functions
        if "".join(scan.words[start:stop]) == "attack"
        or scan.words[start:start + 2] == ["attackStages", "."]
    }
    attack = functions.pop("attack")
    observed = tuple(attack[index + 2] for index in range(len(attack) - 3)
                     if attack[index:index + 2] == ["attackStages", "."]
                     and attack[index + 3] == "(")
    if observed != STAGES:
        raise ValueError(f"native attack stage order changed: {observed}")
    if any(f"attackStages.{stage}" not in functions for stage in STAGES):
        raise ValueError("missing native attack stage definition")
    outer = complexity(attack, "attack", 15)
    peak = max(complexity(words, name, 40) for name, words in functions.items())
    print(f"NATIVE_ATTACK_STAGES_PASS stages={len(observed)} attack_complexity={outer} peak_stage_complexity={peak}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, default=LUA_ROOT / "client/SCNativeActions.lua")
    args = parser.parse_args()
    try:
        check(args.source)
    except (OSError, ValueError, KeyError) as error:
        print(f"NATIVE_ATTACK_STAGES_FAIL {error}")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
