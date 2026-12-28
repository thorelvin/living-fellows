# SPDX-License-Identifier: MIT
"""Check exact item types observed in author Search registrations against installed scripts."""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys


MARKER = "ADDON_SEARCH_ITEM\t"
ITEM_TYPE = re.compile(r"[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+")
SCRIPT_TOKEN = re.compile(r'/\*.*?\*/|//[^\n]*|"(?:\\.|[^"\\])*"|[A-Za-z0-9_-]+|[^\s]', re.DOTALL)


def requested_types(log):
    for line in log.read_text(encoding="utf-8-sig").splitlines():
        if not line.startswith(MARKER):
            continue
        fields = line.removeprefix(MARKER).split("\t")
        if len(fields) != 2 or not all(fields) or not ITEM_TYPE.fullmatch(fields[1]):
            raise ValueError(f"malformed Search item record: {line!r}")
        yield fields[0], fields[1]


def declared_scripts(source):
    depth, module, before, last = 0, None, None, None
    item, start = None, None
    for token in SCRIPT_TOKEN.finditer(source):
        value = token.group()
        if value.startswith(("/*", "//")):
            continue
        if value == "{":
            if depth == 0:
                module = last if before == "module" else None
            elif depth == 1 and module and before == "item":
                item, start = f"{module}.{last}", token.end()
            depth += 1
        elif value == "}":
            if depth == 2 and item is not None:
                yield item, source[start:token.start()]
                item, start = None, None
            depth -= 1
        before, last = last, value


def installed_scripts(game_root):
    scripts = game_root / "media" / "scripts"
    if not scripts.is_dir():
        raise ValueError(f"installed game script folder is missing: {scripts}")
    for path in scripts.rglob("*.txt"):
        source = path.read_text(encoding="utf-8-sig", errors="surrogateescape")
        if re.search(r"\bitem\s", source):
            yield from declared_scripts(source)


def declared_items(source):
    for item, _ in declared_scripts(source):
        yield item


def installed_types(game_root):
    for item, _ in installed_scripts(game_root):
        yield item


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("game_root", type=Path)
    args = parser.parse_args()

    try:
        requests = sorted(set(requested_types(args.log)))
        available = set(installed_types(args.game_root)) if requests else set()
    except (OSError, ValueError) as error:
        print(f"ADDON_SEARCH_ITEMS_FAIL {error}", file=sys.stderr)
        return 1

    missing = [(kind, item) for kind, item in requests if item not in available]
    for kind, item in missing:
        print(f"ADDON_SEARCH_ITEMS_FAIL {kind}: unknown installed item type {item}", file=sys.stderr)
    if missing:
        return 1
    print(f"ADDON_SEARCH_ITEMS_PASS exact={len(requests)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
