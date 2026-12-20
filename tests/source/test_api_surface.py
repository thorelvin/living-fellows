# SPDX-License-Identifier: MIT
"""Check the descriptor against the published modder API surface."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import sys

from custody_registrations import tokenize
from test_config_contract import lua_string
from test_job_types import LuaSource, registry_entries


PROJECT = Path(__file__).resolve().parents[2]
DESCRIPTOR = PROJECT / "LivingFellows/42/media/lua/client/SCApiDescriptor.lua"
GOLDEN = PROJECT / "tests/api/api_surface.golden.txt"
SHARED = PROJECT / "LivingFellows/42/media/lua/shared/LivingFellowsAPI.lua"
CATALOG_START = "-- BEGIN GENERATED API CATALOG"
CATALOG_END = "-- END GENERATED API CATALOG"
SECTIONS = ("properties", "functions", "records", "topics", "events", "snapshot", "deprecated")
VERSION = re.compile(r"[1-9]\d*\.(?:0|[1-9]\d*)")
EXTENSION_STAGES = ("b2", "b3", "b4", "u1", "u2", "u3")


class Literal:
    """Read the data-only Lua subset used by SCApiDescriptor."""

    def __init__(self, tokens, index):
        self.tokens = tokens
        self.index = index

    def peek(self, offset=0):
        return self.tokens[self.index + offset].text

    def take(self, required=None):
        token = self.tokens[self.index]
        if required is not None and token.text != required:
            raise ValueError(f"expected {required!r}, got {token.text!r}")
        self.index += 1
        return token

    def value(self):
        if self.peek() == "{":
            return self.table()
        if self.peek() in {"true", "false"}:
            return self.take().text == "true"
        token = self.take()
        if token.kind == "number":
            return int(token.text)
        result = lua_string(token)
        if result is None:
            raise ValueError(f"expected descriptor literal, got {token.text!r}")
        return result

    def table(self):
        self.take("{")
        keyed, sequence = {}, []
        while self.peek() != "}":
            if self.peek() == "[":
                self.take("[")
                key = lua_string(self.take())
                self.take("]")
            elif self.peek(1) == "=":
                key = self.take().text
            else:
                key = None
            if key is None:
                sequence.append(self.value())
            else:
                self.take("=")
                if key in keyed:
                    raise ValueError(f"duplicate descriptor key {key!r}")
                keyed[key] = self.value()
            if self.peek() != "}":
                self.take(",")
        self.take("}")
        if keyed and sequence:
            raise ValueError("descriptor table must use either fields or list entries")
        return keyed or sequence


def load_descriptor(path):
    tokens = list(tokenize(path.read_text(encoding="utf-8-sig")))
    anchors = [index + 3 for index in range(len(tokens) - 3)
               if [token.text for token in tokens[index:index + 4]] == ["local", "Descriptor", "=", "{"]]
    if len(anchors) != 1:
        raise ValueError("expected one literal SCApiDescriptor table")
    raw = Literal(tokens, anchors[0]).table()
    if set(raw) != set(SECTIONS):
        raise ValueError("descriptor sections disagree with the reference generator")
    result = {}
    for kind in SECTIONS:
        definitions = raw[kind] or {}
        if not isinstance(definitions, dict):
            raise ValueError(f"{kind}: expected named declarations")
        for name, entry in definitions.items():
            if not name or not isinstance(entry, dict):
                raise ValueError(f"{kind} {name}: expected a declaration")
            if not isinstance(entry.get("added"), str) or not VERSION.fullmatch(entry["added"]):
                raise ValueError(f"{kind} {name}: missing API version")
            payload = entry.get("payload")
            if payload is not None and (kind != "events" or not isinstance(payload, list)
                    or not all(isinstance(field, str) for field in payload)
                    or len(payload) != len(set(payload)) or not isinstance(entry.get("fields"), dict)
                    or set(payload) != set(entry["fields"])):
                raise ValueError(f"{kind} {name}: payload order must list every field once")
            optional = entry.get("optional")
            if optional is not None and (not isinstance(payload, list) or not isinstance(optional, list)
                    or not optional or not all(isinstance(field, str) and field in payload for field in optional)
                    or len(optional) != len(set(optional))):
                raise ValueError(f"{kind} {name}: optional fields must be a unique subset of the payload")
            result[kind, name] = entry
    for (kind, name), entry in result.items():
        if kind != "deprecated":
            continue
        replacement = entry.get("replacement")
        if (not isinstance(replacement, str) or ("functions", name) not in result
                or ("functions", replacement) not in result or replacement == name):
            raise ValueError(f"{name}: deprecation needs a replacement and the existing function")
    return result


def canonical_rows(records):
    return "".join(f"{kind}\t{name}\t{json.dumps(entry, ensure_ascii=False, sort_keys=True)}\n"
                   for (kind, name), entry in sorted(records.items()))


def runtime_catalog(declarations):
    def quote(text):
        # The shared lookup contains identifiers only, never display copy.
        if not re.fullmatch(r"[a-z][a-z0-9_.-]*", text):
            raise ValueError(f"invalid identifier in API catalog: {text!r}")
        return '"' + text + '"'

    lines = [CATALOG_START, "local publicCatalog = {", "    topics = {"]
    for (kind, name), entry in sorted(declarations.items()):
        if kind != "topics":
            continue
        voices = entry.get("voices")
        placeholders = entry.get("placeholders") or {}
        if not isinstance(voices, list) or not voices or len(set(voices)) != len(voices):
            raise ValueError(f"{name}: invalid or duplicate public voice key")
        if not isinstance(placeholders, dict) or any(
                not re.fullmatch(r"%(?:[1-9]|1[0-6])", marker) for marker in placeholders
        ):
            raise ValueError(f"{name}: invalid public voice placeholder")
        keys = ", ".join(f"[{quote(key)}] = true" for key in sorted(voices))
        slots = ", ".join(f"[{marker[1:]}] = true" for marker in sorted(placeholders, key=lambda key: int(key[1:])))
        lines.append(f"        [{quote(name)}] = {{ voices = {{ {keys} }}, placeholders = {{ {slots} }} }},")
    lines.append("    },")
    events = sorted(name for kind, name in declarations if kind == "events")
    ordered_events = {name: declarations["events", name]["payload"] for name in events
                      if "payload" in declarations["events", name]}
    if ordered_events:
        lifecycle = PROJECT / "LivingFellows/42/media/lua/shared/SCLifecycle.lua"
        source = LuaSource(lifecycle.read_text(encoding="utf-8-sig"))
        contracts = source.find(["Lifecycle", ".", "contracts", "=", "{"])
        if len(contracts) != 1:
            raise ValueError("expected one SCLifecycle contract table")
        runtime_events = Literal(source.tokens, contracts[0] + 4).table()
        for name, payload in ordered_events.items():
            event = runtime_events.get(name, {})
            if event.get("public") is not True or event.get("payload") != payload:
                raise ValueError(f"{name}: public payload order differs from SCLifecycle")
    if events:
        lines.append("    events = {")
        lines.extend(f"        [{quote(name)}] = true," for name in events)
        lines.append("    },")
    roles = declarations.get(("records", "CampRole"), {}).get("values")
    if roles is not None:
        if not isinstance(roles, list) or not roles or len(set(roles)) != len(roles):
            raise ValueError("invalid or duplicate camp affinity role")
        camp_jobs = PROJECT / "LivingFellows/42/media/lua/shared/SCCampJobs.lua"
        role_source = camp_jobs.read_text(encoding="utf-8").split("Jobs.roles = {", 1)[1].split("}", 1)[0]
        real_roles = set(re.findall(r"\b([a-z]+)\s*=\s*true", role_source))
        if real_roles != set(roles):
            raise ValueError("public camp affinity roles differ from the existing camp roles")
        lines.append("    campRoles = {")
        lines.extend(f"        [{quote(role)}] = true," for role in sorted(roles))
        lines.append("    },")
    poses = declarations.get(("records", "WorkPose"), {}).get("values")
    if poses is not None:
        steps = PROJECT / "LivingFellows/42/media/lua/client/SCWorkSteps.lua"
        native_map = steps.read_text(encoding="utf-8").split("local poseActions = {", 1)[1].split("}", 1)[0]
        real_poses = set(re.findall(r'(?m)^\s*(\w+)\s*=\s*"[^"]+"', native_map))
        if not isinstance(poses, list) or len(poses) != len(real_poses) or set(poses) != real_poses:
            raise ValueError("public work poses differ from the native pose map")
    families = declarations.get(("records", "DowntimeFamily"), {}).get("values")
    places = declarations.get(("records", "DowntimePlace"), {}).get("poses")
    if families is not None or places is not None:
        downtime = PROJECT / "LivingFellows/42/media/lua/client/SCDowntimeActivities.lua"
        known_families = set(re.findall(r'\bfamily\s*=\s*"([a-z_]+)"', downtime.read_text(encoding="utf-8")))
        if not isinstance(families, list) or len(families) != len(known_families) or set(families) != known_families:
            raise ValueError("public downtime families differ from the existing activity families")
        if not poses or not isinstance(places, dict) or not places:
            raise ValueError("downtime places require a verified work pose catalog")
        lines.append("    workPoses = {")
        lines.extend(f"        [{quote(pose)}] = true," for pose in sorted(poses))
        lines.append("    },")
        lines.append("    downtimeFamilies = {")
        lines.extend(f"        [{quote(family)}] = true," for family in sorted(families))
        lines.append("    },")
        lines.append("    downtimePlaces = {")
        for place, allowed in sorted(places.items()):
            if not isinstance(allowed, list) or len(allowed) != len(set(allowed)) or set(allowed) - set(poses):
                raise ValueError(f"{place}: invalid or duplicate downtime poses")
            keys = " ".join(f"[{quote(pose)}] = true," for pose in sorted(allowed))
            value = "{ " + keys + " }" if keys else "{}"
            lines.append(f"        [{quote(place)}] = {value},")
        lines.append("    },")
    job_kinds = declarations.get(("records", "JobKind"), {}).get("values")
    if job_kinds is not None:
        camp_jobs = PROJECT / "LivingFellows/42/media/lua/shared/SCCampJobs.lua"
        real_kinds = registry_entries(LuaSource(camp_jobs.read_text(encoding="utf-8-sig")))
        if not isinstance(job_kinds, list) or len(job_kinds) != len(real_kinds) or set(job_kinds) != set(real_kinds):
            raise ValueError("public job kinds differ from the built-in camp job save IDs")
        lines.append("    eventValues = {")
        for group, values in (
            ("jobKinds", job_kinds),
            ("activityIds", declarations["snapshot", "ActivityId"]["values"]),
            ("outcomes", declarations["records", "WorkOutcome"]["values"]),
        ):
            lines.append(f"        {group} = {{")
            lines.extend(f"            [{quote(value)}] = true," for value in sorted(values))
            lines.append("        },")
        lines.append("    },")
    lines.extend(("}", CATALOG_END))
    return "\n".join(lines)


def enforce_catalog(path, records, update):
    text = path.read_text(encoding="utf-8-sig")
    if text.count(CATALOG_START) != 1 or text.count(CATALOG_END) != 1:
        raise ValueError("expected one generated API catalog in LivingFellowsAPI.lua")
    opening = text.index(CATALOG_START)
    closing = text.index(CATALOG_END) + len(CATALOG_END)
    expected = runtime_catalog(records)
    if text[opening:closing] == expected:
        return
    if not update:
        raise ValueError("the shared API catalog differs from the API descriptor")
    path.write_text(text[:opening] + expected + text[closing:], encoding="utf-8", newline="\n")


def load_frozen(path):
    rows = {}
    for line in path.read_text(encoding="utf-8-sig").splitlines():
        kind, name, encoded = line.split("\t", 2)
        if (kind, name) in rows:
            raise ValueError(f"duplicate golden row {kind} {name}")
        rows[kind, name] = json.loads(encoded)
    return rows


def compatible(old, new):
    if new is None:
        return False
    for field, expected in old.items():
        actual = new.get(field)
        if actual == expected:
            continue
        if field == "fields" and isinstance(actual, dict):
            if expected == [] or isinstance(expected, dict) and all(
                    actual.get(key) == value for key, value in expected.items()):
                continue
        if field == "arguments" and isinstance(actual, list):
            added = actual[len(expected):]
            if actual[:len(expected)] == expected and all("?:" in entry for entry in added):
                continue
        return False
    return True


def same_major_update(before, after):
    if not isinstance(before, str) or not isinstance(after, str):
        return False
    if not VERSION.fullmatch(before) or not VERSION.fullmatch(after):
        return False
    old_major, old_minor = map(int, before.split("."))
    new_major, new_minor = map(int, after.split("."))
    return new_major == old_major and new_minor >= old_minor


def check_history(frozen, current):
    for (kind, name), entry in frozen.items():
        updated = current.get((kind, name))
        if (kind, name) == ("properties", "API.version") and updated is not None:
            if same_major_update(entry.get("value"), updated.get("value")):
                entry = dict(entry, value=updated["value"])
        if compatible(entry, updated):
            continue
        if ("deprecated", name) in current:
            raise ValueError(f"{kind} {name}: deprecated 1.x surface must keep its original contract")
        raise ValueError(f"{kind} {name}: published API surface changed without deprecation")


def extension_path(golden, stage):
    version = "1_2" if stage.startswith("u") else "1_1"
    return golden.with_name(f"api_surface_{version}_{stage}.golden.txt")


def published_surface(golden=GOLDEN):
    published = load_frozen(golden)
    if golden.resolve() != GOLDEN.resolve():
        return published
    missing = False
    for stage in EXTENSION_STAGES:
        path = extension_path(golden, stage)
        if not path.is_file():
            missing = True
            continue
        if missing:
            raise ValueError(f"{path.name}: an earlier API fragment is missing")
        delta = load_frozen(path)
        if not delta or canonical_rows(delta) != path.read_text(encoding="utf-8"):
            raise ValueError(f"{path.name}: expected a canonical additive fragment")
        extended = {**published, **delta}
        check_history(published, extended)
        if any(published.get(key) == entry for key, entry in delta.items()):
            raise ValueError(f"{path.name}: fragment repeats an unchanged declaration")
        published = extended
    return published


def markdown(records):
    lines = ["# Living Fellows add-on API reference", "",
             "Generated from SCApiDescriptor.lua.", ""]
    for section in SECTIONS:
        selected = [(name, entry) for (kind, name), entry in sorted(records.items()) if kind == section]
        if not selected:
            continue
        lines.extend((f"## {section.title()}", ""))
        for name, entry in selected:
            lines.extend((f"### `{name}`", "", f"Available since API {entry['added']}.", ""))
            for field, value in entry.items():
                if field == "added" or value == []:
                    continue
                lines.append(f"**{field.title()}**")
                lines.append("")
                if isinstance(value, dict):
                    for key, detail in sorted(value.items()):
                        if isinstance(detail, list):
                            detail = ", ".join(f"`{item}`" for item in detail) or "None"
                        lines.append(f"- `{key}` — {detail}")
                elif isinstance(value, list):
                    lines.extend(f"- `{detail}`" for detail in value)
                else:
                    lines.append(f"`{value}`")
                lines.append("")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--descriptor", type=Path, default=DESCRIPTOR)
    parser.add_argument("--golden", type=Path, default=GOLDEN)
    parser.add_argument("--catalog", type=Path, default=SHARED)
    parser.add_argument("--update", action="store_true", help="generate the shared catalog and requested artifact")
    parser.add_argument("--write-extension", choices=EXTENSION_STAGES,
                        help="create the next immutable minor API descriptor fragment")
    parser.add_argument("--reference", type=Path, help="generate the reference after validation")
    parser.add_argument("--check-reference", type=Path, help="verify the shipped reference is current")
    args = parser.parse_args()
    try:
        declarations = load_descriptor(args.descriptor)
        published = published_surface(args.golden) if args.golden.exists() else {}
        check_history(published, declarations)
        if args.write_extension:
            if not args.update or args.golden.resolve() != GOLDEN.resolve():
                raise ValueError("an API extension requires --update and the stock 1.0 golden")
            destination = extension_path(args.golden, args.write_extension)
            prior_stages = EXTENSION_STAGES[:EXTENSION_STAGES.index(args.write_extension)]
            if destination.exists() or any(not extension_path(args.golden, stage).is_file() for stage in prior_stages):
                raise ValueError("published fragments are immutable and must be added in release order")
            delta = {key: entry for key, entry in declarations.items() if published.get(key) != entry}
            if not delta:
                raise ValueError("API extension contains no new declarations")
            enforce_catalog(args.catalog, declarations, args.update)
            destination.write_text(canonical_rows(delta), encoding="utf-8", newline="\n")
        elif args.update and args.golden.resolve() != GOLDEN.resolve():
            enforce_catalog(args.catalog, declarations, args.update)
            args.golden.write_text(canonical_rows(declarations), encoding="utf-8", newline="\n")
        else:
            if published != declarations:
                raise ValueError("descriptor and published golden fragments disagree")
            enforce_catalog(args.catalog, declarations, args.update)
        if args.reference:
            args.reference.write_text(markdown(declarations), encoding="utf-8", newline="\n")
        if args.check_reference and args.check_reference.read_text(encoding="utf-8") != markdown(declarations):
            raise ValueError("the API reference differs from the descriptor")
        print(f"API_SURFACE_PASS declarations={len(declarations)}")
        return 0
    except (OSError, IndexError, TypeError, ValueError) as error:
        print(f"API_SURFACE_FAIL {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
