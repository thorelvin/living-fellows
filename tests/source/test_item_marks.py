# SPDX-License-Identifier: MIT
"""Check the payload's LF_/SC_ mark inventory and the generated custody table."""

import argparse
from collections import Counter
import json
from pathlib import Path
import re
import sys

from custody_registrations import expected_owner, skip_function, tokenize
from custody_registrations import verify as verify_registrations


PROJECT = Path(__file__).resolve().parents[2]
LUA_ROOT = PROJECT / "LivingFellows" / "42" / "media" / "lua"
MARKS = Path(__file__).with_name("item_marks.json")
ARCHITECTURE = PROJECT / "ARCHITECTURE.md"
MARK = re.compile(r"\b(?:LF|SC)_[A-Za-z0-9_]+\b")
KINDS = {"custody", "item_info", "not_item"}
DEATH_LABELS = {"clear": "Clear", "settle": "Settle", "retain": "Retain"}
BEGIN = "<!-- BEGIN GENERATED ITEM CUSTODY -->"
END = "<!-- END GENERATED ITEM CUSTODY -->"
READ_ONLY = {"LF_ProductionToolLoan", "LF_WorkTransport"}



def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate inventory field {key}")
        result[key] = value
    return result


def payload(root):
    return {
        file.relative_to(root).as_posix(): file.read_text(encoding="utf-8-sig")
        for file in sorted(root.rglob("*.lua"))
    }


def text_field(row, field):
    return isinstance(row.get(field), str) and bool(row[field].strip())


def evidence_errors(name, group, source_sites, sources):
    errors = []
    if not isinstance(source_sites, list) or not source_sites:
        return [f"{name}: no recorded {group}"]
    for site in source_sites:
        if not isinstance(site, dict) or not all(
            text_field(site, key) for key in ("file", "function", "anchor")
        ):
            errors.append(f"{name}: incomplete {group} source site")
            continue
        path = site["file"]
        source = sources.get(path, "")
        if site["anchor"] not in source:
            errors.append(f"{name}: {group} anchor missing in {path} ({site['function']})")
        if group == "writer":
            # Indirect writers use a constant or marker map bound in the same
            # module or in the shared helper that receives the mapped key.
            binding = site.get("binding")
            if binding is not None:
                if not isinstance(binding, dict) or not all(
                    text_field(binding, key) for key in ("file", "anchor")
                ):
                    errors.append(f"{name}: invalid writer binding")
                elif name not in MARK.findall(binding["anchor"]) or binding["anchor"] not in sources.get(binding["file"], ""):
                    errors.append(f"{name}: writer binding missing in {binding['file']}")
            elif name not in MARK.findall(site["anchor"]):
                errors.append(f"{name}: writer anchor does not identify the mark")
            assigns_value = re.search(r"(?<![=~<>])=(?!=)\s*(?!nil\b)\S", site["anchor"])
            delegates_mark = binding is not None and "SC.BaseFuel.mark(" in site["anchor"]
            if not assigns_value and not delegates_mark:
                errors.append(f"{name}: writer anchor is not an assignment or a bound mark call")
        if group == "settlement" and not text_field(site, "outcome"):
            errors.append(f"{name}: settlement has no recorded outcome")
    return errors

def has_death_anchor(body, anchor):
    words = [token.text for token in tokenize(anchor)]
    return bool(words) and any(
        body[index:index + len(words)] == words for index in range(len(body))
        if body[index] == words[0]
    )


def death_function_body(tokens, name, anchor):
    words = re.findall(r"[A-Za-z_][A-Za-z0-9_]*|[.:]", name)
    if not words or "".join(words) != name:
        return None
    signature = ["function", *words, "("]
    width = len(signature)
    sites = [
        index for index, token in enumerate(tokens)
        if token.text == "function"
        and [value.text for value in tokens[index:index + width]] == signature
    ]
    bodies = [
        [token.text for token in tokens[start:skip_function(tokens, start)]]
        for start in sites
    ]
    if len(bodies) > 1 and isinstance(anchor, str):
        bodies = [body for body in bodies if has_death_anchor(body, anchor)]
    return bodies[0] if len(bodies) == 1 else None


def death_outcome_errors(name, row, sources, tokens_by_file):
    outcome = row.get("deathOutcome")
    if not isinstance(outcome, dict) or not text_field(outcome, "kind") or outcome["kind"] not in DEATH_LABELS:
        return [f"{name}: custody requires a clear, settle or retain death outcome"]
    kind = outcome["kind"]
    errors = []
    if (kind == "clear") != (row.get("clearOnHolderGone") is True):
        errors.append(f"{name}: death outcome disagrees with clearOnHolderGone")
    if not text_field(outcome, "trigger") or not text_field(outcome, "effect"):
        errors.append(f"{name}: death outcome requires a trigger and an effect")
    evidence = outcome.get("evidence")
    if not isinstance(evidence, list) or not evidence:
        return errors + [f"{name}: death outcome requires source evidence"]
    anchors, sites = set(), set()
    for site in evidence:
        if not isinstance(site, dict) or not all(text_field(site, key) for key in ("file", "function")):
            errors.append(f"{name}: incomplete death outcome evidence")
            continue
        file, function = site["file"], site["function"]
        identity = file, function
        if identity in sites:
            errors.append(f"{name}: duplicate death evidence site {file} ({function})")
            continue
        sites.add(identity)
        source = sources.get(file)
        if source is None:
            errors.append(f"{name}: death evidence file missing in payload ({file})")
            continue
        if file not in tokens_by_file:
            tokens_by_file[file] = list(tokenize(source))
        body = death_function_body(tokens_by_file[file], function, site.get("anchor"))
        if body is None:
            errors.append(f"{name}: death evidence function missing or ambiguous in {file} ({function})")
        if "anchor" in site:
            if body is None or not text_field(site, "anchor") or not has_death_anchor(body, site["anchor"]):
                errors.append(f"{name}: death evidence anchor missing within {file} ({function})")
            else:
                anchors.add(identity)
    if not anchors:
        errors.append(f"{name}: death outcome requires evidence inside a named function")
    if kind == "clear" and ("client/SCBaseFuel.lua", "Fuel.prepareActorRetirement") not in anchors:
        errors.append(f"{name}: direct clear must cite the BaseFuel retirement sweep")
    if kind == "settle" and not any(Path(file).stem == expected_owner(name, row) for file, _ in anchors):
        errors.append(f"{name}: death settlement must cite the canonical owner")
    return errors


def validate(marks, sources):
    tokens_by_file = {}
    observed = Counter()
    for source in sources.values():
        observed.update(MARK.findall(source))
    errors = [f"unclassified payload name {name}" for name in sorted(observed.keys() - marks.keys())]
    errors.extend(f"stale inventory name {name}" for name in sorted(marks.keys() - observed.keys()))
    for name, row in marks.items():
        if not isinstance(row, dict) or row.get("kind") not in KINDS:
            errors.append(f"{name}: invalid classification")
            continue
        if row.get("prefix", False) is not name.endswith("_"):
            errors.append(f"{name}: prefix classification does not match the source token")
        if row["kind"] != "custody":
            if "deathOutcome" in row:
                errors.append(f"{name}: only custody may declare a death outcome")
            if name in READ_ONLY:
                errors.append(f"{name}: read-only custody exception must be audited as custody")
            continue
        if not text_field(row, "owner") or not text_field(row, "views") or not text_field(row, "exceptions"):
            errors.append(f"{name}: custody must record its owner, views and exceptions")
        if type(row.get("clearOnHolderGone")) is not bool:
            errors.append(f"{name}: custody must state whether BaseFuel clears it")
        errors.extend(death_outcome_errors(name, row, sources, tokens_by_file))
        if name in READ_ONLY:
            if not text_field(row, "knownReadOnly"):
                errors.append(f"{name}: known read-only exception requires its source evidence")
            if row.get("writers") != [] or row.get("settles") != []:
                errors.append(f"{name}: read-only custody cannot list a writer or settlement")
            errors.extend(evidence_errors(name, "read", row.get("readers"), sources))
        else:
            if "knownReadOnly" in row:
                errors.append(f"{name}: only the recorded read-only exceptions can omit writers")
            errors.extend(evidence_errors(name, "writer", row.get("writers"), sources))
            errors.extend(evidence_errors(name, "settlement", row.get("settles"), sources))
    if not errors:
        registration_issues, _, _ = verify_registrations(marks, sources)
        errors.extend(registration_issues)
    return errors


def cell(value):
    return value.replace("|", r"\|").replace("\n", " ")


def render(marks):
    lines = [
        "| Mark | Owner | Writers | Settlement | Holder death | Views | Exceptions |",
        "| --- | --- | --- | --- | --- | --- | --- |",
    ]
    for name, row in sorted(marks.items()):
        if row["kind"] != "custody":
            continue
        writers = ", ".join(
            f"`{Path(site['file']).name}:{site['function']}`" for site in row["writers"]
        ) or "No payload writer"
        settles = " ".join(site["outcome"] for site in row["settles"]) or row.get("knownReadOnly", "")
        outcome = row["deathOutcome"]
        death = f"**{DEATH_LABELS[outcome['kind']]}** ({outcome['trigger']}). {outcome['effect']}"
        cells = (
            f"`{name}`", row["owner"], writers, settles, death, row["views"], row["exceptions"],
        )
        lines.append("| " + " | ".join(cell(value) for value in cells) + " |")
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua-root", type=Path, default=LUA_ROOT)
    parser.add_argument("--marks", type=Path, default=MARKS)
    parser.add_argument("--architecture", type=Path, default=ARCHITECTURE)
    parser.add_argument("--update-architecture", action="store_true")
    args = parser.parse_args()
    try:
        marks = json.loads(args.marks.read_text(encoding="utf-8-sig"), object_pairs_hook=unique_object)
        errors = validate(marks, payload(args.lua_root))
        if not errors:
            document = args.architecture.read_text(encoding="utf-8-sig")
            if document.count(BEGIN) != 1 or document.count(END) != 1:
                errors.append("architecture custody table markers missing or duplicated")
            else:
                before, remainder = document.split(BEGIN + "\n", 1)
                current, after = remainder.split(END, 1)
                generated = render(marks)
                if args.update_architecture:
                    with args.architecture.open("w", encoding="utf-8", newline="\n") as output:
                        output.write(before + BEGIN + "\n" + generated + END + after)
                elif current != generated:
                    errors.append("architecture custody table is stale; run test_item_marks.py --update-architecture")
    except (OSError, AttributeError, TypeError, ValueError) as error:
        errors = [str(error)]
    if errors:
        for error in errors:
            print(error, file=sys.stderr)
        print(f"ITEM_MARKS_FAIL findings={len(errors)}", file=sys.stderr)
        return 1
    kinds = Counter(row["kind"] for row in marks.values())
    print(
        f"ITEM_MARKS_PASS names={len(marks)} custody={kinds['custody']} "
        f"item_info={kinds['item_info']} not_item={kinds['not_item']} read_only={len(READ_ONLY)}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
