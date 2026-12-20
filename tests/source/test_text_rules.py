# SPDX-License-Identifier: MIT
"""Pin each authored-text rule that LF's corpus and the add-on kit share."""

from __future__ import annotations

from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "api"))

from text_rules import VoiceLine, check_text, decode  # noqa: E402


def findings(raw: str, clean: str | None = None) -> set[tuple[str, str]]:
    line = VoiceLine("addon", "topic", "common", 1, raw, clean)
    return {(finding.severity, finding.rule) for finding in check_text([line])}


CASES = [
    ("Keep the lane clear and walk.", None, set()),
    ("Stay inside 20 tiles of the truck.", None, {("ERROR", "game_term")}),
    ("That mod never loaded right.", None, {("ERROR", "game_term")}),
    ("Somebody modded this rifle.", None, {("ERROR", "game_term")}),
    ("The moodle says I'm tired.", None, {("ERROR", "game_term")}),
    ("Check the NPC by the door.", None, {("ERROR", "game_term")}),
    ("He'll respawn by morning.", None, {("ERROR", "game_term")}),
    ("Scoreboard still shows the last game.", None, {("WARN", "game_term")}),
    ("Reload and stay low.", None, {("WARN", "game_term")}),
    ("Damn, that was close.", None, {("ERROR", "missing_clean_twin")}),
    ("Damn, that was close.", "Wow, that was close.", set()),
    ("Damn, that was close.", "Damn, that was close.", {("ERROR", "swear_in_twin")}),
    ("A café on the corner.", None, {("ERROR", "non_ascii")}),
    ("Saw it on YouTube last week.", None, {("ERROR", "post_july_1993")}),
    ("x" * 190, None, {("ERROR", "byte_cap")}),
    (" ".join(["word"] * 19), None, {("WARN", "word_count")}),
]


LABEL_CASES = [
    ("Café repairs", set()),
    ("É" * 24, set()),
    ("É" * 25, {("ERROR", "byte_cap")}),
    (decode(r"\ud83d\udd27"), set()),
    (decode(r"\ud800"), {("ERROR", "non_printable")}),
    ("Check the moodle", {("ERROR", "game_term")}),
]


def main() -> int:
    failures = []
    for raw, clean, expected in CASES:
        actual = findings(raw, clean)
        if actual != expected:
            failures.append(f"{raw[:40]!r} clean={clean!r}: expected {sorted(expected)}, got {sorted(actual)}")
    for label, expected in LABEL_CASES:
        row = VoiceLine("addon", "menu", "folk-menu", 1, label)
        actual = {(finding.severity, finding.rule) for finding in check_text([row])}
        if actual != expected:
            failures.append(f"{label!a}: expected {sorted(expected)}, got {sorted(actual)}")
    for failure in failures:
        print(f"TEXT_RULES_FAIL {failure}", file=sys.stderr)
    if failures:
        return 1
    print(f"TEXT_RULES_PASS cases={len(CASES) + len(LABEL_CASES)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
