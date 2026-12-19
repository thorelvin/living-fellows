# SPDX-License-Identifier: MIT
"""Pin the existing lifecycle calls, including module aliases and protected calls."""

from __future__ import annotations

import argparse
import csv
from dataclasses import dataclass
from pathlib import Path
import sys

from test_module_layers import LayerScan, lua_string, selector
from test_kahlua_headroom import LUA_ROOT


INVENTORY = Path(__file__).with_name("lifecycle_inventory.tsv")
METHODS = {"on", "has", "call", "prepare", "notify"}
HEADER = ("event", "kind", "site", "role", "arguments")


@dataclass(frozen=True, order=True)
class Site:
    event: str
    method: str
    file: str
    line: int
    owner: str
    arguments: str

    def row(self):
        role = {"on": "listener", "has": "guard"}.get(self.method, "sender")
        return self.event, self.method, f"{self.file}:{self.line}", role, self.arguments or "-"


class LifecycleScan(LayerScan):
    def module_method(self, start):
        """Return a lifecycle method and the first token after it."""
        reference = self.alias(start)
        if reference and reference[0] == "lifecycle-method":
            return reference[1], start + 1
        slot, end = self.namespace_access(start)
        if slot != "Lifecycle":
            if reference != ("module", "Lifecycle"):
                return None, start
            end = start + 1
        method, end = selector(self.raw, self.words, end)
        return method if method in METHODS else None, end

    def step_value(self, start, stop):
        # During parsing, .alias can already see the lexical binding of locals
        # referenced by the just-parsed initializer.
        method, end = self.module_method(start)
        if method and end == stop:
            return "lifecycle-method", method
        return super().step_value(start, stop)

    def sites(self):
        for index, token in enumerate(self.raw):
            if token.kind != "name" or index and self.words[index - 1] in {".", ":", "function"}:
                continue
            method, end = self.module_method(index)
            if not method:
                continue
            if self.words[end:end + 1] == ["("]:
                opening, argument = end, 0
            elif (self.words[end:end + 1] == [","]
                  and self.words[max(0, index - 2):index] in [["pcall", "("], ["xpcall", "("]]):
                opening = index - 1
                argument = 2 if self.words[index - 2] == "xpcall" else 1
            else:
                continue
            event = self.argument_literal(opening, argument)
            if event is None:
                raise ValueError(f"{self.filename}:{self.line(index)} {method} requires a literal lifecycle name")
            args = list(self.arguments_at(opening))[argument + 1:]
            if method == "on":
                # Listening identity, not the body of the listener.
                identity = self.argument_literal(opening, argument + 1)
                if identity is None:
                    raise ValueError(f"{self.filename}:{self.line(index)} on requires a literal listener identity")
                arguments = identity
            else:
                arguments = ", ".join("".join(self.words[start:stop]) for start, stop in args)
            yield Site(event, method, self.filename, self.line(index), self.owners[index], arguments)


def find_sites(root):
    files = sorted(root.rglob("*.lua"))
    if not files:
        raise ValueError(f"no Lua source files under {root}")
    for path in files:
        source = path.read_text(encoding="utf-8-sig")
        if "Lifecycle" not in source:
            continue
        scan = LifecycleScan(source, path.relative_to(root).as_posix())
        scan.parse()
        yield from scan.sites()


def print_mismatch(expected, actual):
    from collections import Counter

    for prefix, rows in (("-", Counter(expected) - Counter(actual)),
                         ("+", Counter(actual) - Counter(expected))):
        for row, count in sorted(rows.items()):
            for _ in range(count):
                print(f"{prefix} {' | '.join(row)}", file=sys.stderr)
    raise ValueError("lifecycle inventory changed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua-root", type=Path, default=LUA_ROOT)
    parser.add_argument("--inventory", type=Path, default=INVENTORY)
    parser.add_argument("--inventory-report", type=Path)
    args = parser.parse_args()
    rows = [site.row() for site in sorted(find_sites(args.lua_root))]
    if args.inventory_report:
        with args.inventory_report.open("w", encoding="utf-8", newline="") as target:
            writer = csv.writer(target, delimiter="\t", lineterminator="\n")
            writer.writerow(HEADER)
            writer.writerows(rows)
    else:
        with args.inventory.open(encoding="utf-8", newline="") as baseline:
            expected = [tuple(row) for row in csv.reader(baseline, delimiter="\t")]
        if expected != [HEADER, *rows]:
            print_mismatch(expected, [HEADER, *rows])
    print(f"LIFECYCLE_INVENTORY_PASS events={len({row[0] for row in rows})} sites={len(rows)}")


if __name__ == "__main__":
    try:
        main()
    except ValueError as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
