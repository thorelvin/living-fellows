# SPDX-License-Identifier: MIT
"""Verify that the compact O0 menu label fixture matches the shipped English UI keys."""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[2]
UI = PROJECT / "tests/ui"
KEY = re.compile(r"[A-Za-z][A-Za-z0-9_]*\Z")


def quote(text):
    encoded = []
    for byte in text.encode("utf-8"):
        if byte in (34, 92):
            encoded.append("\\" + chr(byte))
        elif 32 <= byte <= 126:
            encoded.append(chr(byte))
        else:
            encoded.append(f"\\{byte:03}")
    return '"' + "".join(encoded) + '"'


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("project", type=Path, nargs="?", default=PROJECT)
    parser.add_argument("--keys", type=Path, default=UI / "companion-menu-label-keys.txt")
    parser.add_argument("--fixture", type=Path, default=UI / "companion_menu_labels.lua")
    parser.add_argument("--emit", action="store_true", help="print the fixture to stdout")
    args = parser.parse_args(argv)
    catalog = args.project / "LivingFellows/42/media/lua/shared/Translate/EN/UI.json"
    labels = json.loads(catalog.read_text(encoding="utf-8-sig"))
    keys = args.keys.read_text(encoding="utf-8-sig").splitlines()
    if not keys or not all(KEY.fullmatch(key) for key in keys) or list(sorted(set(keys))) != keys:
        raise ValueError("the label key list must be sorted, unique and nonempty")
    missing = [key for key in keys if not isinstance(labels.get(key), str)]
    if missing:
        raise ValueError(f"English menu labels were removed: {', '.join(missing)}")
    actual = "O0_LABELS = {\n" + "".join(f"    [{quote(key)}] = {quote(labels[key])},\n" for key in keys) + "}\n"
    if args.emit:
        sys.stdout.write(actual)
    else:
        expected = args.fixture.read_text(encoding="utf-8-sig")
        if actual != expected:
            for key, after, before in zip(keys, actual.splitlines()[1:], expected.splitlines()[1:]):
                if after != before:
                    raise ValueError(f"{key}: expected {before.strip()} but candidate has {after.strip()}")
            raise ValueError("the expected label projection has extra or missing lines")
        print(f"O0_LABEL_PROJECTION_PASS keys={len(keys)}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError) as error:
        print(f"O0_LABEL_PROJECTION_FAIL {error}", file=sys.stderr)
        sys.exit(1)
