# SPDX-License-Identifier: MIT
"""Check authored dialogue and menu text dumped by stock Kahlua."""

from __future__ import annotations

import argparse
import json
from dataclasses import dataclass
from pathlib import Path
import re
import sys
from typing import Iterable


LINE_BYTES = 189
LABEL_BYTES = 48
LABELS = frozenset({"folk-menu", "folk-name", "jobs-label", "downtime-label", "supply-label",
                    "orders-label", "interactions-label", "dialogue-topic", "group-label", "scenario-label"})
TEXT_LIMITS = {"scenario-description": 400, "scenario-outfit": 120, "quest-title": 64, "quest-text": 400,
               "quest-giver": 96, "quest-place": 96, "quest-step": 120, "note-title": 80, "note-text": 3000}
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
class CatalogRef:
    category: str
    key: str


@dataclass(frozen=True)
class VoiceLine:
    corpus: str
    topic: str
    voice: str
    index: int
    raw: str
    clean: str | None = None
    raw_ref: CatalogRef | None = None
    clean_ref: CatalogRef | None = None

    def label(self, clean: bool = False) -> str:
        suffix = ".clean" if clean else ""
        return f"{self.corpus}/{self.topic}/{self.voice}[{self.index}]{suffix}"

    def variants(self) -> Iterable[tuple[bool, str, CatalogRef | None]]:
        yield False, self.raw, self.raw_ref
        if self.clean is not None:
            yield True, self.clean, self.clean_ref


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
                if len(fields) not in {7, 11}:
                    raise ValueError(f"line {number}: malformed voice dump row")
                corpus, topic, voice, index, raw, has_clean, clean = fields[:7]
                if not all((corpus, topic, voice)) or has_clean not in {"0", "1"} or (has_clean == "0" and clean):
                    raise ValueError(f"line {number}: malformed voice dump fields")
                identity = (corpus, topic, voice, int(index))
                if identity[-1] < 1 or identity in identities:
                    raise ValueError(f"line {number}: invalid or duplicate voice line index")
                identities.add(identity)
                refs = [None, None]
                for variant, offset in enumerate(range(7, len(fields), 2)):
                    category, key = fields[offset:offset + 2]
                    if category or key:
                        if not re.fullmatch(r"[A-Za-z_]+", category) or not key or (variant == 1 and has_clean == "0"):
                            raise ValueError(f"line {number}: malformed translation reference")
                        refs[variant] = CatalogRef(category, decode(key))
                rows.append(VoiceLine(*identity, decode(raw), decode(clean) if has_clean == "1" else None, *refs))
    if expected is None or expected < 0 or not ended or len(rows) != expected:
        raise ValueError(f"incomplete voice dump, expected {expected} rows and found {len(rows)}")
    return rows


def check_shape(row: VoiceLine, value: str, label: str) -> list[Finding]:
    findings: list[Finding] = []
    text_kind = "label" if row.voice in LABELS else "line"
    maximum = LABEL_BYTES if row.voice in LABELS else TEXT_LIMITS.get(row.voice, LINE_BYTES)
    codes = tuple(map(ord, value))
    if all(code in BLANK_SPACES for code in codes):
        findings.append(Finding("ERROR", "empty_line", label, f"{text_kind} is empty"))
    # A written note is the one text with line breaks.
    if any((code < 32 and not (code == 10 and row.voice == "note-text")) or 127 <= code <= 159 or code in {0x2028, 0x2029}
            or 0xD800 <= code <= 0xDFFF for code in codes):
        findings.append(Finding("ERROR", "non_printable", label, f"{text_kind} must contain only printable text"))
    elif (size := len(value.encode("utf-8"))) > maximum:
        findings.append(Finding("ERROR", "byte_cap", label, f"{size} bytes exceeds {maximum}"))
    return findings


def check_text(lines: Iterable[VoiceLine], plain_text_language: str = "EN") -> list[Finding]:
    findings: list[Finding] = []

    def add(severity: str, rule: str, detail: str) -> None:
        findings.append(Finding(severity, rule, label, detail))

    english_words = re.split(r"[-_]", plain_text_language.upper(), maxsplit=1)[0] == "EN"
    for row in lines:
        for clean, value, reference in row.variants():
            label = row.label(clean)
            findings.extend(check_shape(row, value, label))
            if reference is None and not english_words and row.corpus != "dialogue":
                continue
            tokens = set(WORD.findall(value.lower()))
            swears = tokens & SWEARS
            if CHRIST_INTERJECTION.search(value):
                swears.add("christ")
            if swears and clean:
                add("ERROR", "swear_in_twin", ", ".join(sorted(swears)))
            # The API gives a note no second, clean version to ask for.
            if swears and not clean and not row.clean and not row.voice.startswith("note-"):
                add("ERROR", "missing_clean_twin", ", ".join(sorted(swears)))
            if forbidden := tokens & FAIL_WORDS:
                add("ERROR", "game_term", ", ".join(sorted(forbidden)))
            if warnings := tokens & WARN_WORDS:
                add("WARN", "game_term", ", ".join(sorted(warnings)))
            era = ERA_TERM.search(value)
            if era:
                add("ERROR", "post_july_1993", era.group())
            word_count = len(value.split())
            if word_count > WARN_WORD_COUNT and row.voice != "note-text":
                add("WARN", "word_count", f"{word_count} words exceeds {WARN_WORD_COUNT}")
    return findings


SLOTS = re.compile(r"%([0-9]+)")


def read_catalogs(root: Path, categories: set[str]) -> dict[str, dict[CatalogRef, object]]:
    locales: dict[str, dict[CatalogRef, object]] = {}
    for version in ("common", "42"):
        translation_directory = root / version / "media/lua/shared/Translate"
        if not translation_directory.is_dir():
            continue
        for directory in sorted(translation_directory.iterdir()):
            if not directory.is_dir():
                continue
            current = locales.setdefault(directory.name, {})
            for category in sorted(categories):
                file = directory / f"{category}.json"
                if not file.is_file():
                    continue
                try:
                    content = json.loads(file.read_text(encoding="utf-8"))
                except (OSError, ValueError) as error:
                    raise ValueError(f"{file.relative_to(root)}: {error}") from error
                if not isinstance(content, dict):
                    raise ValueError(f"{file.relative_to(root)}: expected a JSON object")
                for key, value in content.items():
                    if value != "":
                        current[CatalogRef(category, key)] = value
    return locales


def numbered_slots(value: str) -> set[str]:
    return {number.lstrip("0") or "0" for number in SLOTS.findall(value)}


def check_locales(rows: list[VoiceLine], root: Path) -> list[Finding]:
    references = {reference for row in rows for _, _, reference in row.variants() if reference is not None}
    if not references:
        return []
    locales = read_catalogs(root, {reference.category for reference in references})
    findings: list[Finding] = []
    for language, entries in sorted(locales.items()):
        if language == "EN":
            continue
        missing: dict[CatalogRef, str] = {}
        for row in rows:
            for clean, english, reference in row.variants():
                if reference is None:
                    continue
                label = f"{row.label(clean)} ({language})"
                if reference not in entries:
                    missing.setdefault(reference, label)
                    continue
                value = entries[reference]
                if not isinstance(value, str):
                    findings.append(Finding("ERROR", "translation_shape", label, f"{reference.key} must be text"))
                    continue
                findings.extend(check_shape(row, value, label))
                if numbered_slots(value) != numbered_slots(english):
                    findings.append(Finding(
                        "ERROR", "translation_placeholders", label,
                        f"{reference.key} must use the same numbered placeholders as English",
                    ))
            if row.raw_ref in entries and row.clean_ref is not None and row.clean_ref not in entries:
                findings.append(Finding(
                    "ERROR", "missing_translation_clean_twin", f"{row.label(True)} ({language})",
                    f"{row.raw_ref.key} needs {row.clean_ref.key} in the same language",
                ))
        for reference, label in sorted(missing.items(), key=lambda item: (item[0].category, item[0].key)):
            findings.append(Finding("WARN", "missing_translation", label, f"{reference.key} uses game fallback"))
    return findings


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dump", type=Path, help="log containing a complete VOICE_TEXT block")
    parser.add_argument("--require-dialogue", action="store_true", help="require the built-in dialogue corpus")
    parser.add_argument("--addon-root", type=Path, help="add-on root with common and 42 translation files")
    parser.add_argument("--plain-text-language", default="EN", type=str.upper,
                        help="language of unboxed strings, default EN")
    args = parser.parse_args()
    try:
        rows = read_dump(args.dump)
        if args.require_dialogue and not any(row.corpus == "dialogue" for row in rows):
            raise ValueError("built-in dialogue corpus is absent")
        findings = check_text(rows, args.plain_text_language)
        if args.addon_root is not None:
            findings.extend(check_locales(rows, args.addon_root))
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
