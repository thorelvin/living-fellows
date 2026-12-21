# SPDX-License-Identifier: MIT
"""Check that stock command handlers register and resolve at their pinned ranks."""

from __future__ import annotations

import argparse
from pathlib import Path
import sys

from test_config_contract import lua_string
from test_module_layers import LayerScan, table_entries


PROJECT = Path(__file__).resolve().parents[2]
COMMANDS = PROJECT / "LivingFellows/42/media/lua/client/SCCommands.lua"
GOLDEN = PROJECT / "tests/core/stock-order-contract.golden.txt"


def pinned_order(path):
    lines = path.read_text(encoding="utf-8-sig").splitlines()
    if not lines or lines[0] != "rank\tid\tgroup\tconversation":
        raise ValueError("stock order contract golden has the wrong header")
    ids = []
    for rank, line in enumerate(lines[1:], start=1):
        fields = line.split("\t")
        if len(fields) != 4 or fields[0] != str(rank) or not fields[1] or fields[1] in ids:
            raise ValueError(f"invalid pinned order at rank {rank}")
        ids.append(fields[1])
    if not ids:
        raise ValueError("stock order contract golden is empty")
    return ids


def check(path, expected):
    scan = LayerScan(path.read_text(encoding="utf-8-sig"), path.name)
    scan.parse()
    constructor = ["local", "orders", "=", "SC", ".", "OrderRegistry", ".", "new", "(", ")"]
    definitions = [index for index, word in enumerate(scan.words)
                   if word == "local" and scan.words[index:index + len(constructor)] == constructor]
    if len(definitions) != 1 or scan.depths[definitions[0]] != 1:
        raise ValueError("SCCommands must construct one file-scope stock order registry")

    registrations, seals, resolutions = [], [], []
    references = set()
    for index, word in enumerate(scan.words):
        if word != "orders" or index and scan.words[index - 1] in {".", ":"}:
            continue
        fields, _, opening = scan.call(index)
        if opening is None or len(fields) != 2:
            continue
        method = fields[1]
        if method not in {"register", "seal", "resolve"}:
            continue
        references.add(scan.identities.get(index))
        args = list(table_entries(scan, opening))
        if method == "resolve":
            if len(args) != 1 or scan.words[args[0][0]:args[0][1]] != ["command"]:
                raise ValueError(f"line {scan.line(index)} must resolve the current command")
            resolutions.append(scan.owners[index])
            continue
        if scan.depths[index] != 1:
            raise ValueError(f"line {scan.line(index)} must perform stock {method} at file scope")
        if method == "seal":
            if args:
                raise ValueError(f"line {scan.line(index)} must seal without arguments")
            seals.append(index)
            continue
        if len(args) != 2:
            raise ValueError(f"line {scan.line(index)} needs a stock ID and apply callback")
        first, stop = args[0]
        order = lua_string(scan.raw[first]) if stop == first + 1 else None
        start, stop = args[1]
        callable_value = scan.words[start] == "function" or (
            stop == start + 1 and scan.identities.get(start) in scan.callable_bindings
        )
        if order is None or not callable_value:
            raise ValueError(f"line {scan.line(index)} needs a literal order ID and declared apply callback")
        registrations.append((index, order))

    actual = [order for _, order in registrations]
    if actual != expected:
        rank = next((i for i, (left, right) in enumerate(zip(expected, actual), start=1)
                     if left != right), min(len(actual), len(expected)) + 1)
        wanted = expected[rank - 1] if rank <= len(expected) else "<end>"
        found = actual[rank - 1] if rank <= len(actual) else "<end>"
        raise ValueError(f"registration order differs at rank {rank}: expected {wanted}, found {found}")
    if len(seals) != 1 or seals[0] <= registrations[-1][0]:
        raise ValueError("stock order registry must seal once after all registrations")
    if set(resolutions) != {"issueOne", "issueMemberSetAtomic"} or len(resolutions) != 2:
        raise ValueError(f"single and atomic apply must both resolve through the registry: {resolutions}")
    if len(references) != 1 or None in references:
        raise ValueError("all stock order calls must use the same local registry")
    return len(actual)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--commands", type=Path, default=COMMANDS)
    parser.add_argument("--golden", type=Path, default=GOLDEN)
    args = parser.parse_args()
    try:
        count = check(args.commands, pinned_order(args.golden))
    except (OSError, ValueError) as error:
        print(f"STOCK_ORDER_REGISTRATION_FAIL {error}", file=sys.stderr)
        return 1
    print(f"STOCK_ORDER_REGISTRATION_PASS handlers={count} seal=true apply_paths=2")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
