# SPDX-License-Identifier: MIT
"""Give the stock add-on runner the installed clothing slots for story binding."""

import argparse
from pathlib import Path
import re

from check_search_items import ITEM_TYPE, SCRIPT_TOKEN, installed_scripts


BODY_SLOT = re.compile(r"BodyLocation=([\w-]+(?::[\w-]+)?)", re.I | re.ASCII)


def locations(body):
    """Read only top-level properties, ignoring comments and quoted text."""
    field, depth = [], 0
    for token in SCRIPT_TOKEN.finditer(body + ","):
        part = token.group()
        if part.startswith(("/*", "//")):
            continue
        if part == "{":
            depth += 1
        elif part == "}":
            depth -= 1
            field.clear()
        elif depth == 0 and part == ",":
            if match := BODY_SLOT.fullmatch("".join(field)):
                yield match[1]
            field.clear()
        elif depth == 0:
            field.append(part)


def clothing_slots(items):
    slots = {}
    for kind, body in items:
        if "bodylocation" not in body.lower() or not ITEM_TYPE.fullmatch(kind):
            continue
        for slot in locations(body):
            if slots.setdefault(kind, slot) != slot:
                raise ValueError(f"Conflicting body locations for {kind}")
    if not slots:
        raise ValueError("No installed clothing locations found")
    return slots


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game_root", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    try:
        slots = clothing_slots(installed_scripts(args.game_root))
        with args.output.open("x", encoding="utf-8", newline="\n") as stream:
            for kind, slot in sorted(slots.items()):
                stream.write(f"{kind}\t{slot}\n")
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
