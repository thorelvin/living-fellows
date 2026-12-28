# SPDX-License-Identifier: MIT
"""Check registered Folk outfits and exact item types against the installed game."""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys
from xml.etree import ElementTree

from check_search_items import ITEM_TYPE, installed_scripts


FOLK_ID = re.compile(r"[a-z0-9.\-]{3,48}:[a-z0-9][a-z0-9_\-]{0,46}")
GENDERS = {"female": "m_FemaleOutfits", "male": "m_MaleOutfits"}
ITEM_USES = frozenset({"kit", "extra", "ask", "give", "note"})
SCRIPT_COMMENT = re.compile(r"/\*.*?\*/|//[^\n]*", re.S)
LITERATURE = re.compile(r"(?:^|,)\s*ItemType\s*=\s*base:literature\s*(?:,|$)")
WRITABLE = re.compile(r"(?:^|,)\s*CanBeWrite\s*=\s*true\s*(?:,|$)", re.I)


def requests(lines):
    outfits, items = set(), set()
    for line in lines:
        record, separator, payload = line.rstrip("\r\n").partition("\t")
        if record not in {"ADDON_FOLK_ITEM", "ADDON_FOLK_OUTFIT"}:
            continue
        fields = payload.split("\t")
        if not separator or len(fields) != 3 or not FOLK_ID.fullmatch(fields[0]) or not fields[2]:
            raise ValueError(f"malformed Folk asset record: {line.rstrip()!r}")
        folk, category, asset = fields
        if record == "ADDON_FOLK_OUTFIT" and category in GENDERS:
            outfits.add((folk, category, asset))
        elif record == "ADDON_FOLK_ITEM" and category in ITEM_USES and ITEM_TYPE.fullmatch(asset):
            items.add((folk, category, asset))
        else:
            raise ValueError(f"malformed Folk asset record: {line.rstrip()!r}")
    return outfits, items


def installed_outfits(game_root):
    path = game_root / "media" / "clothing" / "clothing.xml"
    catalog = ElementTree.parse(path).getroot()
    if catalog.tag != "outfitManager":
        raise ValueError(f"unexpected installed outfit catalog: {path}")
    return {gender: {name.text for name in catalog.findall(f"{element}/m_Name")}
            for gender, element in GENDERS.items()}


def check(game_root, outfits, items):
    if outfits:
        available = installed_outfits(game_root)
        for folk, gender, name in sorted(outfits):
            if name not in available[gender]:
                yield f"{folk}: unknown installed {gender} outfit {name}"
    if items:
        available = dict(installed_scripts(game_root))
        for folk, purpose, item in sorted(items):
            if item not in available:
                yield f"{folk}: unknown installed {purpose} item type {item}"
            elif purpose == "note":
                script = SCRIPT_COMMENT.sub("", available[item])
                if not LITERATURE.search(script) or WRITABLE.search(script):
                    yield f"{folk}: {item} must be nonwritable literature"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("game_root", type=Path)
    args = parser.parse_args()
    try:
        with args.log.open(encoding="utf-8-sig") as log:
            outfits, items = requests(log)
        failures = list(check(args.game_root, outfits, items))
    except (ElementTree.ParseError, OSError, ValueError) as error:
        failures = [str(error)]
    for failure in failures:
        print(f"ADDON_FOLK_ASSETS_FAIL {failure}", file=sys.stderr)
    if failures:
        return 1
    print(f"ADDON_FOLK_ASSETS_PASS outfits={len(outfits)} items={len(items)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
