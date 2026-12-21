# SPDX-License-Identifier: MIT
"""Check authored dialogue and menu text dumped by stock Kahlua."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from pathlib import Path
import re
import sys
from typing import Iterable


LINE_BYTES = 189
LABEL_BYTES = 48
LABELS = frozenset({"folk-menu", "folk-name", "jobs-label", "downtime-label", "supply-label"})
BLANK_SPACES = frozenset({0x20, 0xA0, 0x1680, *range(0x2000, 0x200B), 0x202F, 0x205F, 0x3000})
WARN_WORD_COUNT = 18
FAIL_WORDS = frozenset({
    "tile", "tiles", "moodle", "moodles", "xp", "npc", "npcs", "respawn", "respawns",
    "mod", "mods", "modded", "modding", "modder", "modders",
})
WARN_WORDS = frozenset({"game", "games", "player", "players", "save", "saves", "reload", "reloads"})
SWEARS = frozenset({
    "arse", "ass", "asses", "bastard", "bastards", "bitch", "bitches", "bullshit",
    "cunt", "dammit", "damn", "damned", "dumbass", "fuck", "fucked",
    "fucker", "fucking", "goddamn", "hell", "motherfucker", "piss", "shit", "shitty",
})
WORD = re.compile(r"[A-Za-z]+")
# Match the exclamation while accepting a literal reference in a sermon.
CHRIST_INTERJECTION = re.compile(
    r"(?:^|[.!?]\s+)(?:jesus\s+)?christ(?: almighty)?\s*[,!]"
    r"|\bfor christ's sake\b", re.IGNORECASE | re.ASCII,
)
# Explicit anachronisms. Whole names and phrases avoid substring matches
# inside older words. Extend this list with reviewed terms.
ERA_TERM = re.compile(
    r"\b(?:amazon\.com|blogs?|bluetooth|chatgpt|discord server|doomscrolling|"
    r"dvds?|facebook|google|hashtags?|hits different|instagram|ipods?|"
    r"netflix|podcasts?|qr codes?|roomba|selfies?|smartphones?|social media|"
    r"streaming services?|tiktok|usb|wi[ -]?fi|youtube)\b",
    re.IGNORECASE | re.ASCII,
)
WIRE_ESCAPE = re.compile(r"\\\\|\\u([0-9a-f]{4})", re.IGNORECASE | re.ASCII)
BEGIN = "VOICE_TEXT_BEGIN\t"
END = "VOICE_TEXT_END"


@dataclass(frozen=True)
class VoiceLine:
    corpus: str
    topic: str
    voice: str
    index: int
    raw: str
    clean: str | None = None

    def label(self, clean: bool = False) -> str:
        suffix = ".clean" if clean else ""
        return f"{self.corpus}/{self.topic}/{self.voice}[{self.index}]{suffix}"


@dataclass(frozen=True)
class Finding:
    severity: str
    rule: str
    label: str
    detail: str

    def __str__(self) -> str:
        return f"{self.severity} {self.rule} {self.label}: {self.detail}"


def decode(value: str) -> str:
    def substitute(match: re.Match[str]) -> str:
        mark = match.group(1)
        return chr(int(mark, 16)) if mark is not None else "\\"

    # Kahlua uses UTF-16 and transports a supplementary character as two escapes.
    units = WIRE_ESCAPE.sub(substitute, value)
    return units.encode("utf-16-le", "surrogatepass").decode("utf-16-le", "surrogatepass")


def read_dump(path: Path) -> list[VoiceLine]:
    rows: list[VoiceLine] = []
    expected: int | None = None
    ended = False
    identities = set()
    with path.open(encoding="utf-8-sig") as lines:
        for number, line in enumerate(lines, 1):
            line = line.rstrip("\n")
            if line.startswith(BEGIN):
                if expected is not None:
                    raise ValueError(f"line {number}: duplicate {BEGIN.strip()} marker")
                expected = int(line.removeprefix(BEGIN))
            elif line == END:
                if expected is None or ended:
                    raise ValueError(f"line {number}: unexpected {END} marker")
                ended = True
            elif expected is not None and not ended:
                fields = line.split("\t")
                if len(fields) != 7:
                    raise ValueError(f"line {number}: malformed voice dump row")
                corpus, topic, voice, index, raw, has_clean, clean = fields
                if not all((corpus, topic, voice)) or has_clean not in {"0", "1"} or (has_clean == "0" and clean):
                    raise ValueError(f"line {number}: malformed voice dump fields")
                identity = (corpus, topic, voice, int(index))
                if identity[-1] < 1 or identity in identities:
                    raise ValueError(f"line {number}: invalid or duplicate voice line index")
                identities.add(identity)
                rows.append(VoiceLine(*identity, decode(raw), decode(clean) if has_clean == "1" else None))
    if expected is None or expected < 0 or not ended or len(rows) != expected:
        raise ValueError(f"incomplete voice dump, expected {expected} rows and found {len(rows)}")
    return rows


def check_text(lines: Iterable[VoiceLine]) -> list[Finding]:
    findings: list[Finding] = []

    def add(severity: str, rule: str, detail: str) -> None:
        findings.append(Finding(severity, rule, label, detail))

    for row in lines:
        variants = ((False, row.raw),) if row.clean is None else ((False, row.raw), (True, row.clean))
        for clean, variant in variants:
            label = row.label(clean)
            tokens = set(WORD.findall(variant.lower()))
            swears = tokens & SWEARS
            if CHRIST_INTERJECTION.search(variant):
                swears.add("christ")
            text_kind = "label" if row.voice in LABELS else "line"
            maximum = LABEL_BYTES if row.voice in LABELS else LINE_BYTES
            codes = tuple(map(ord, variant))
            if all(code in BLANK_SPACES for code in codes):
                add("ERROR", "empty_line", f"{text_kind} is empty")
            if any(code < 32 or 127 <= code <= 159 or code in {0x2028, 0x2029}
                    or 0xD800 <= code <= 0xDFFF for code in codes):
                add("ERROR", "non_printable", f"{text_kind} must contain only printable text")
            elif (size := len(variant.encode("utf-8"))) > maximum:
                add("ERROR", "byte_cap", f"{size} bytes exceeds {maximum}")
            if swears and clean:
                add("ERROR", "swear_in_twin", ", ".join(sorted(swears)))
            if swears and not clean and not row.clean:
                add("ERROR", "missing_clean_twin", ", ".join(sorted(swears)))
            if forbidden := tokens & FAIL_WORDS:
                add("ERROR", "game_term", ", ".join(sorted(forbidden)))
            if warnings := tokens & WARN_WORDS:
                add("WARN", "game_term", ", ".join(sorted(warnings)))
            era = ERA_TERM.search(variant)
            if era:
                add("ERROR", "post_july_1993", era.group())
            word_count = len(variant.split())
            if word_count > WARN_WORD_COUNT:
                add("WARN", "word_count", f"{word_count} words exceeds {WARN_WORD_COUNT}")
    return findings


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dump", type=Path, help="log containing a complete VOICE_TEXT block")
    parser.add_argument("--require-dialogue", action="store_true", help="require the built-in dialogue corpus")
    args = parser.parse_args()
    try:
        rows = read_dump(args.dump)
        if args.require_dialogue and not any(row.corpus == "dialogue" for row in rows):
            raise ValueError("built-in dialogue corpus is absent")
        findings = check_text(rows)
    except (OSError, ValueError) as exc:
        print(f"VOICE_TEXT_FAIL {exc}", file=sys.stderr)
        return 1

    for finding in findings:
        print(finding)
    errors = sum(finding.severity == "ERROR" for finding in findings)
    twins = sum(row.clean is not None for row in rows)
    state = "FAIL" if errors else "PASS"
    print(f"VOICE_TEXT_{state} lines={len(rows)} twins={twins} "
          f"topics={len({(row.corpus, row.topic) for row in rows})} "
          f"errors={errors} warnings={len(findings) - errors}")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
