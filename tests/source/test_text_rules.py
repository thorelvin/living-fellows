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
    ("A café on the corner.", None, set()),
    ("中" * 63, None, set()),
    ("中" * 64, None, {("ERROR", "byte_cap")}),
    (decode(r"\ud800"), None, {("ERROR", "non_printable")}),
    ("Tall\u2028grass.", None, {("ERROR", "non_printable")}),
    ("Saw it on YouTube last week.", None, {("ERROR", "post_july_1993")}),
    ("x" * 190, None, {("ERROR", "byte_cap")}),
    (" ".join(["word"] * 19), None, {("WARN", "word_count")}),
]


LABEL_CASES = [
    ("folk-menu", "Café repairs", set()),
    ("folk-menu", "É" * 24, set()),
    ("folk-menu", "É" * 25, {("ERROR", "byte_cap")}),
    ("folk-menu", decode(r"\ud83d\udd27"), set()),
    ("folk-menu", decode(r"\ud800"), {("ERROR", "non_printable")}),
    ("folk-menu", "Check the moodle", {("ERROR", "game_term")}),
    ("folk-name", "Élodie", set()),
    ("folk-name", "NPC", {("ERROR", "game_term")}),
    ("folk-name", "É" * 25, {("ERROR", "byte_cap")}),
    ("jobs-label", "Walk the perimeter", set()),
    ("jobs-label", "Check the NPC", {("ERROR", "game_term")}),
    ("jobs-label", "x" * 49, {("ERROR", "byte_cap")}),
    ("downtime-label", "Whittling", set()),
    ("downtime-label", "Check the moodle", {("ERROR", "game_term")}),
    ("downtime-label", "Café repairs", set()),
    ("scenario-outfit", "é" * 60, set()),
    ("scenario-outfit", "é" * 61, {("ERROR", "byte_cap")}),
    ("supply-label", "Repair supplies", set()),
    ("supply-label", "修理材料", set()),
    ("supply-label", "修" * 16, set()),
    ("supply-label", "修" * 17, {("ERROR", "byte_cap")}),
    ("jobs-label", "\u00a0 \u3000", {("ERROR", "empty_line")}),
    ("jobs-label", "é" * 25, {("ERROR", "byte_cap")}),
    ("note-title", "x" * 81, {("ERROR", "byte_cap")}),
    ("note-text", "Sam,\n\n" + " ".join(["word"] * 19), set()),
    ("note-text", "Damn this rain.", set()),
    ("note-text", "x" * 3001, {("ERROR", "byte_cap")}),
    ("note-text", "Tall\tgrass.", {("ERROR", "non_printable")}),
    ("note-title", "Two\nlines", {("ERROR", "non_printable")}),
    ("quest-text", "Two\nlines", {("ERROR", "non_printable")}),
]


def main() -> int:
    failures = []
    for raw, clean, expected in CASES:
        actual = findings(raw, clean)
        if actual != expected:
            failures.append(f"{raw[:40]!r} clean={clean!r}: expected {sorted(expected)}, got {sorted(actual)}")
    for kind, label, expected in LABEL_CASES:
        row = VoiceLine("addon", "label", kind, 1, label)
        actual = {(finding.severity, finding.rule) for finding in check_text([row])}
        if actual != expected:
            failures.append(f"{kind} {label!a}: expected {sorted(expected)}, got {sorted(actual)}")
    for failure in failures:
        print(f"TEXT_RULES_FAIL {failure}", file=sys.stderr)
    if failures:
        return 1
    print(f"TEXT_RULES_PASS cases={len(CASES) + len(LABEL_CASES)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
