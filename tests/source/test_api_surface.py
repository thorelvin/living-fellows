# SPDX-License-Identifier: MIT
"""Check the descriptor against the published modder API surface."""

from __future__ import annotations

import argparse
import html
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from custody_registrations import tokenize
from test_config_contract import lua_string
from test_job_types import LuaSource, registry_entries
from api_source import check_api_source, check_author_versions
from api_limits import check_limits


PROJECT = Path(__file__).resolve().parents[2]
DESCRIPTOR = PROJECT / "LivingFellows/42/media/lua/client/SCApiDescriptor.lua"
GOLDEN = PROJECT / "tests/api/api_surface.golden.txt"
SHARED = PROJECT / "LivingFellows/42/media/lua/shared/LivingFellowsAPI.lua"
CATALOG_START = "-- BEGIN GENERATED API CATALOG"
CATALOG_END = "-- END GENERATED API CATALOG"
SECTIONS = ("properties", "functions", "records", "topics", "events", "snapshot", "deprecated")
PUBLIC_API = "1.2"
# Everything public so far, oldest first. An entry keeps the version that added it.
PUBLISHED_API = ("1.0", "1.1", "1.2")
VERSION = re.compile(r"[1-9]\d*\.(?:0|[1-9]\d*)")
REGISTRATION_EXCEPTIONS = {"API.addon", "lf.save.section", "lf.tasks.every", "lf.voice.extend"}
REFUSAL = re.compile(
    r"[a-z][a-z0-9]*(?:_[a-z0-9]+)*_"
    r"(?:invalid|taken|limit_reached|unavailable|not_found|not_public|unsupported|disabled|cooldown|sealed|unsafe|interrupted)"
)
# Outcomes a call can report alongside ordinary registration and validation refusals.
ACTION_REASONS = frozenset("""
building_too_large clear_busy companion_busy companion_too_far danger_nearby dialogue_busy
emote_refused escort_refused exchange_busy exchange_failed folk_busy group_already_created home_burned
home_claimed home_in_camp home_no_clear_square home_protected home_safehouse inventory_full
items_missing move_refused not_in_building note_not_ready nothing_to_protect order_refused
pending person_busy person_too_far place_claimed place_in_camp place_protected place_safehouse
place_unloaded player_nearby player_too_far player_too_hurt quest_finished receipt_conflict
rescue_busy rescue_hands_full rescue_landing_required rescue_overloaded rescue_tired rescue_too_far
room_has_no_door standoff_busy murder_not_forgiven addon_callback_failed dialogue_value_missing timer_limit scenario_not_chosen
""".split())
VOICE_KEY = re.compile(r"[a-z][a-z0-9_]*")
PERSONALITY_MOOD = "personalityMoods.brave.steady"
ANSWERS = (
    "Final when the call returns.",
    "Final when the call returns unless recovery is pending.",
    "Starts now. Reports on a later update.",
    "The finish callback runs before the call returns.",
    "Queued until the world starts.",
)
LIFETIMES = (
    "Session only.",
    "Saved with the world.",
    "Snapshot at the time of the call.",
    "Registered for the session.",
)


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
            if entry["added"] not in PUBLISHED_API or name == "API.version" and entry.get("value") != PUBLIC_API:
                raise ValueError(f"{kind} {name}: expected API {PUBLIC_API}")
            if any(key == "presentSince" or re.fullmatch(r"(fields|values|reasons|detail)\d+", key) for key in entry):
                raise ValueError(f"{kind} {name}: put all declarations on the public handle")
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


def voice_key(value):
    return isinstance(value, str) and (value == PERSONALITY_MOOD or VOICE_KEY.fullmatch(value) is not None)


def check_naming(declarations):
    def fields(record, section="records"):
        value = declarations.get((section, record), {}).get("fields")
        if not isinstance(value, dict):
            raise ValueError(f"{record}: missing public fields")
        return value

    def require_type(record, field, expected, *, data=None):
        value = (fields(record) if data is None else data).get(field)
        if not isinstance(value, str) or not re.match(
                rf"(?:optional )?{expected}(?:[,;]|$)", value):
            raise ValueError(f"{record}.{field}: use the shared {expected} type")

    for record in ("Name", "Label", "Text"):
        if ("records", record) not in declarations:
            raise ValueError(f"{record}: missing shared API type")

    definition_kinds = sorted({
        ("note" if name == "lf.notes.define" else name.split(".")[1]) for kind, name in declarations
        if kind == "functions" and (name.endswith(".define") or name == "lf.voice.extend")
    })
    if declarations.get(("records", "DefinitionKind"), {}).get("values") != definition_kinds:
        raise ValueError("DefinitionKind must enumerate every definition handle")

    # These keys are the exact, case-sensitive field names used in a draft.
    content_keys = declarations.get(("records", "ContentKey"), {}).get("values")
    if not isinstance(content_keys, list) or sorted(content_keys) != sorted(fields("StoryContent")):
        raise ValueError("ContentKey must enumerate every StoryContent field exactly once")

    for (kind, name), entry in declarations.items():
        values = entry.get("values")
        if values is not None and (not isinstance(values, list) or not values
                or any(not isinstance(value, str) or not value
                       or (name not in {"DefinitionKind", "ContentKey"} and value != value.lower()) for value in values)
                or len(set(values)) != len(values)):
            raise ValueError(f"{name}: enum values must be lowercase and unique")
        reasons = entry.get("reasons")
        if reasons is not None and (not isinstance(reasons, list)
                or any(not isinstance(reason, str) or not (REFUSAL.fullmatch(reason)
                        or reason in ACTION_REASONS)
                    for reason in reasons)
                or len(set(reasons)) != len(reasons)):
            raise ValueError(f"{name}: refusal reasons must use <thing>_<state>")
        if kind == "topics":
            voices = entry.get("voices")
            if not isinstance(voices, list) or not voices or any(not voice_key(voice) for voice in voices):
                raise ValueError(f"{name}: unknown or non-lowercase voice key")
        if kind != "functions":
            continue
        for field, phrases in (("when", ANSWERS), ("lifetime", LIFETIMES)):
            fact = entry.get(field)
            if not isinstance(fact, str) or not any(fact == phrase or fact.startswith(phrase + " ")
                                                    for phrase in phrases):
                raise ValueError(f"{name}: missing or unrecognized {field} fact")
        arguments, returns = entry.get("arguments", []), entry.get("returns", [])
        definition = next((field.rsplit(":", 1)[-1] for field in arguments
                           if field.startswith("definition:")), None)
        registration = definition is not None or name.endswith(".define")
        if registration and name not in REGISTRATION_EXCEPTIONS and not re.fullmatch(r"lf\.[a-z][A-Za-z0-9]*\.define", name):
            raise ValueError(f"{name}: registration must use define")
        if name.endswith(".define"):
            namespace = name.rsplit(".", 1)[0]
            handle = declarations.get(("properties", namespace), {}).get("type")
            if not handle or fields(handle).get("define") != "function":
                raise ValueError(f"{name}: the handle must declare define")
            if not definition and "name:Name" not in arguments:
                raise ValueError(f"{name}: registration name must use the shared Name type")
        if definition:
            definition_fields = fields(definition)
            require_type(definition, "name", "Label" if name == "API.addon" else "Name", data=definition_fields)
            if "label" in definition_fields or definition in {"JobDefinition", "DowntimeDefinition", "SupplyDefinition"}:
                require_type(definition, "label", "Label", data=definition_fields)

    identity = fields("PersonIdentity")
    identity_fields = {"forename", "surname", "gender", "personality"}
    if not identity_fields <= set(identity) <= identity_fields | {"background"}:
        raise ValueError("PersonIdentity: use forename, surname, gender, personality and optional background")
    for field in ("forename", "surname"):
        require_type("PersonIdentity", field, "Label", data=identity)
    require_type("PersonIdentity", "personality", "Personality", data=identity)

    appearance = set(fields("PersonAppearance"))
    if not {"outfit", "clothes"} <= appearance <= {"outfit", "clothes", "skin", "hair",
                                                   "hairColor", "beard", "bodyVisuals"}:
        raise ValueError("PersonAppearance: use the shared appearance field names")
    if set(fields("ClothingEntry")) != {"type", "tint", "texture", "baseTexture"}:
        raise ValueError("ClothingEntry: use type, tint, texture and baseTexture")

    for (kind, name), entry in declarations.items():
        if kind != "records" or not (name == "FolkDefinition" or name.endswith("SpawnRequest")):
            continue
        person = fields(name)
        if "kit" not in person or set(person) & {"voice", "items", "sex", "outfit", "clothes", "extras"}:
            raise ValueError(f"{name}: use the shared identity, appearance and kit fields")
        require_type(name, "identity", "PersonIdentity", data=person)
        require_type(name, "appearance", "PersonAppearance", data=person)

    choice = fields("FolkMenuChoice")
    if set(choice) != {"name", "label", "available", "run", "dialogue"}:
        raise ValueError("FolkMenuChoice: use name, label, available, run and dialogue")
    require_type("FolkMenuChoice", "name", "Name", data=choice)
    require_type("FolkMenuChoice", "label", "Label", data=choice)
    if declarations["records", "VoiceSpecification"].get("definitionName") != "Name":
        raise ValueError("VoiceSpecification.definitionName: use the shared Name type")


def canonical_rows(records):
    return "".join(f"{kind}\t{name}\t{json.dumps(entry, ensure_ascii=False, sort_keys=True)}\n"
                   for (kind, name), entry in sorted(records.items()))


def runtime_catalog(declarations):
    def quote(text, *, voice=False):
        # The shared lookup contains identifiers only, never display copy.
        valid = (voice_key(text) if voice else re.fullmatch(r"[a-z][a-z0-9_.-]*", text))
        if not valid:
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
        keys = ", ".join(f"[{quote(key, voice=True)}] = true" for key in sorted(voices))
        slots = ", ".join(f"[{marker[1:]}] = true" for marker in sorted(placeholders, key=lambda key: int(key[1:])))
        lines.append(f"        [{quote(name)}] = {{ voices = {{ {keys} }}, placeholders = {{ {slots} }} }},")
    lines.append("    },")
    events = sorted(name for kind, name in declarations if kind == "events")
    if events:
        lifecycle = PROJECT / "LivingFellows/42/media/lua/shared/SCLifecycle.lua"
        source = LuaSource(lifecycle.read_text(encoding="utf-8-sig"))
        contracts = source.find(["Lifecycle", ".", "contracts", "=", "{"])
        if len(contracts) != 1:
            raise ValueError("expected one SCLifecycle contract table")
        runtime_events = Literal(source.tokens, contracts[0] + 4).table()
        if {name for name, row in runtime_events.items() if row.get("public")} != set(events):
            raise ValueError("public event names differ from SCLifecycle")
        for name in events:
            event = runtime_events.get(name, {})
            descriptor = declarations["events", name]
            if event.get("public") is not True or ("payload" in descriptor
                    and event.get("payload") != descriptor["payload"]):
                raise ValueError(f"{name}: public payload order differs from SCLifecycle")
            if descriptor.get("audience") != event.get("audience"):
                raise ValueError(f"{name}: public event audience differs from SCLifecycle")
            if set(event.get("additions", [])) != set(descriptor.get("additions", {})):
                raise ValueError(f"{name}: additional payload fields differ from SCLifecycle")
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
        if field in {"payload", "optional"} and isinstance(actual, list) and isinstance(expected, list):
            if actual[:len(expected)] == expected:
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


def published_surface(golden=GOLDEN):
    return load_frozen(golden)


def markdown(records):
    lines = [
        "# Living Fellows add-on API reference", "",
        "Generated from SCApiDescriptor.lua.", "",
        "## How to read this reference", "",
        "A `?` marks an optional value. The Functions section lists every call, "
        "including those without a separate entry in their handle record.", "",
        "A refused action returns `nil` or `false`, followed by a reason and, "
        "when it points to an input, a `fieldPath` such as `members[1].kit[2]`. "
        "A read may return a bare `nil` when there is no result. "
        "Look for reasons in the call's returns and in any record it returns or reports.", "",
        "**Audience: owner** means only the add-on that owns the request or record "
        "can receive that event.", "",
        "See [Timing and recovery](timing.md) for call order and saved state.", "",
    ]
    for section in SECTIONS:
        selected = [(name, entry) for (kind, name), entry in sorted(records.items()) if kind == section]
        if not selected:
            continue
        lines.extend((f"## {section.title()}", ""))
        for name, entry in selected:
            lines.extend((f"### `{name}`", ""))
            if section == "functions" and not entry.get("arguments"):
                lines.extend(("**Arguments**", "", "None.", ""))
            for field, value in entry.items():
                if field == "added" or value == []:
                    continue
                heading = {
                    "when": "When it answers",
                    "lifetime": "How long it lasts",
                }.get(field, field.title())
                lines.append(f"**{heading}**")
                lines.append("")
                if isinstance(value, dict):
                    for key, detail in sorted(value.items()):
                        if isinstance(detail, list):
                            detail = ", ".join(f"`{item}`" for item in detail) or "None"
                        lines.append(f"- `{key}` — {detail}")
                elif isinstance(value, list):
                    lines.extend(f"- `{detail}`" for detail in value)
                elif field in {"when", "lifetime", "detail", "trigger"}:
                    lines.append(value)
                else:
                    lines.append(f"`{value}`")
                lines.append("")
            if section == "functions" and not entry.get("reasons"):
                lines.extend(("**Reasons**", "", "This call returns no reason.", ""))
    return "\n".join(lines)


PREVIEW_CALL = re.compile(r"\b(?:Host|ApiHost)\s*[.:]\s*preview\b|\[\s*[\"']preview[\"']\s*\]")


def check_preview_hook(project=PROJECT):
    """Host.preview opens the next API version for tests; no shipped file calls it."""
    payload = project / "LivingFellows"
    published = re.compile(rf"""(?:\bpreview|\[['"]preview['"]\])\s*\(\s*["']{re.escape(PUBLIC_API)}["']""")
    test_hook = re.compile(r"\b(?:Host|host|ApiHost|H)\s*[.:]\s*preview\b")
    hook_checks = project / "tests/api/api_save_data_harness.lua"
    for path in sorted((project / "tests").rglob("*.lua")):
        code = "\n".join(line.split("--", 1)[0] for line in path.read_text(encoding="utf-8").splitlines())
        if published.search(code) or path != hook_checks and test_hook.search(code):
            raise ValueError(f"{path.relative_to(project).as_posix()}: register for public API {PUBLIC_API}")
    for path in sorted(payload.rglob("*.lua")):
        text = path.read_text(encoding="utf-8")
        for line in text.splitlines():
            code = line.split("--", 1)[0].strip()
            if PREVIEW_CALL.search(code) and code != "function Host.preview(requested)":
                raise ValueError(f"{path.relative_to(project).as_posix()}: only test harnesses may call Host.preview")


def check_recovery_table(guide, declarations, project):
    actions = guide.split("## Actions that take time\n", 1)[1].split("\n## ", 1)[0]
    rows = [line for line in actions.splitlines() if line.startswith("|")][2:]
    fixture = (project / "tests/api/api_recovery_table_harness.lua").read_text(encoding="utf-8")
    cases = re.findall(r'^-- (\| `([^`]+)` \|.*)\ncase\("\2", function\(\)$', fixture, re.M)
    if rows != [row for row, _ in cases] or re.findall(r'^case\("([^"]+)"', fixture, re.M) != [name for _, name in cases]:
        raise ValueError("Timing action rows differ from the api-recovery-table cases")
    section = guide.split("## Recover after a missed event or reload", 1)[1].split("\n## ", 1)[0]
    named = set(re.findall(r"`([a-z]+\.[a-z]+)`", actions + section))
    events = {name for kind, name in declarations if kind == "events"}
    if missing := sorted(events - named):
        raise ValueError(f"Timing and recovery does not cover the events {missing}")
    calls = {f"lf.{name}" for name in re.findall(r"`([a-z]+\.[A-Za-z]+)\(", actions + section)}
    calls.update(f"lf.{name}" for _, name in cases)
    if unknown := sorted(name for name in calls if ("functions", name) not in declarations):
        raise ValueError(f"Timing and recovery names unknown calls {unknown}")


def check_timing_examples(declarations, project=PROJECT):
    guide = (project / "docs/api/timing.md").read_text(encoding="utf-8")
    fixture = (project / "tests/api/fixtures/definition-status/42/media/lua/shared"
               / "LFDefinitionTimingExamples.lua").read_text(encoding="utf-8")
    blocks = re.findall(r"```lua\n(.*?)\n```", guide, re.S)
    if len(blocks) != 3 or any(fixture.count(block) != 1 for block in blocks):
        raise ValueError("Timing and recovery examples differ from the tested fixture")
    check_recovery_table(guide, declarations, project)
    people = (project / "docs/api/people.md").read_text(encoding="utf-8")
    scene = people.split("## Play a scene", 1)[1].split("\n## ", 1)[0]
    block, = re.findall(r"```lua\n(.*?)\n```", scene, re.S)
    scene_fixture = (project / "tests/api/api_story_scene_example.lua").read_text(encoding="utf-8")
    if scene_fixture.count(block) != 1:
        raise ValueError("The people guide's scene example differs from the tested fixture")


def check_modding_guide_examples(project=PROJECT):
    guide = project / "docs/modding-guide"
    tutorial = (project / "tests/api/modding_guide_tutorial.lua").read_text(encoding="utf-8")
    block = re.search(r"local function loadCompanionLog\(\)\n(.*?)\nend\n\nlocal SC = LivingFellows", tutorial, re.S)
    if not block:
        raise ValueError("Expected one complete Companion Log tutorial")
    fixtures = "\n".join(
        (project / "tests/api" / name).read_text(encoding="utf-8")
        for name in (
            "modding_guide_recipes.lua",
            "fixtures/definition-status/42/media/lua/shared/LFDefinitionTimingExamples.lua",
            "fixtures/guide/stranger-talk/42/media/lua/shared/LFGuideStrangerTalk.lua",
        )
    )
    tested = (project / "tests/api/modding_guide_examples.lua").read_text(encoding="utf-8")
    standalone = re.findall(
        r"^function examples\.\w+\(\)\n(.*?)\nend\n+(?=function examples\.|LFGuideExamples)",
        tested, re.M | re.S,
    )
    fixtures += "\n" + block[1] + "\n" + "\n".join(standalone)
    count = 0
    published = []
    for chapter in sorted(guide.glob("[0-9][0-9]-*.md")):
        text = chapter.read_text(encoding="utf-8")
        blocks = re.findall(r"```lua\n(.*?)\n```", text, re.S)
        if chapter.name == "02-first-addon.md" and blocks != [block[1]]:
            raise ValueError("Chapter 2 must contain the entire tested Companion Log")
        if chapter.name == "13-saving.md" and (blocks or "](02-first-addon.md" not in text):
            raise ValueError("Chapter 13 must link to the first add-on instead of repeating it")
        for sample in blocks:
            if fixtures.count(sample) != 1:
                raise ValueError(f"{chapter.name}: Lua example differs from its tested fixture")
        count += len(blocks)
        published.extend(blocks)
    if count != 29 or len(standalone) != 17 or any(published.count(code) != 1 for code in standalone):
        raise ValueError("Expected 29 tested modding guide examples, including all 17 standalone files")


def check_home_walkthrough(project=PROJECT):
    guide = project / "docs/modding-guide"
    example = "../../addons/examples/til-death-us-do-part"
    script = example + "/42/media/lua/shared/LFHomeStory.lua"
    source = (guide / script).read_text(encoding="utf-8")
    tour = "02-first-addon.md#inside-til-death-us-do-part"
    for page in (guide / "01-introduction.md", project / "docs/api/README.md"):
        text = page.read_text(encoding="utf-8")
        first = re.search(r"\]\((\.\./\.\./addons/examples/[^)]+)\)", text)
        if not first or first[1] != example or tour not in text:
            raise ValueError(f"{page.name}: lead with Example 1 and link to its walkthrough")

    lesson = (guide / "02-first-addon.md").read_text(encoding="utf-8")
    before, _, walkthrough = lesson.partition("\n## Inside Til Death Us Do Part\n")
    steps = walkthrough.split("\n### ")[1:]
    if "```lua\n" not in before or not steps or any(f"]({script})" not in step for step in steps):
        raise ValueError("Follow Companion Log with a walkthrough linking each step to LFHomeStory.lua")
    for call in set(re.findall(r"`(lf\.\w+\.\w+)", walkthrough)):
        if call not in source:
            raise ValueError(f"Walkthrough refers to a call missing from Example 1: {call}")
    if "**Tap twice for Kate**" not in walkthrough or '"Tap twice for Kate"' not in source:
        raise ValueError("The west door walkthrough and the menu must offer the same signal")
    intro = (guide / "01-introduction.md").read_text(encoding="utf-8")
    for label in ("Bob Smith", "Kate Smith", "**Bald Spot**"):
        if label not in intro or label not in walkthrough:
            raise ValueError(f"Missing a character in Example 1: {label}")
    if ('lf.people.find("kate")' not in walkthrough
            or 'lf.people.find("kate")' not in source or 'key = "kate"' not in source):
        raise ValueError("The Home walkthrough must look up Kate with the story's own key")
    if ("Bobby Collins" not in walkthrough or "Bobby Collins" not in (project / "docs/api/README.md").read_text(encoding="utf-8")
            or 'lf.people.find("bobby")' not in walkthrough or 'lf.people.find("bobby")' not in source):
        raise ValueError("Identify Bobby Collins in Example 1 and look him up by his story key")
    for label in ("Keep my clothes", "Wear story outfit"):
        if f"**{label}**" not in intro:
            raise ValueError(f"Missing a Solo outfit choice in Example 1: {label}")
    for field in ("outsideHours", "totalOutsideHours", "lastOutsideHours"):
        if field not in walkthrough or "." + field not in source:
            raise ValueError(f"Missing Home time in Example 1 or the walkthrough: {field}")
    trips = re.findall(r"^\| [^|]+ \| (\d+) \| (\d+) \| (\d+) \|$", walkthrough, re.M)
    if trips != [("0", "12", "12"), ("18", "30", "12"), ("30", "42", "12"), ("0", "42", "30")]:
        raise ValueError("Home walkthrough must show current, total and completed minutes over both trips")


def check_modding_guide_index(declarations, project=PROJECT):
    index = (project / "docs/modding-guide/index.md").read_text(encoding="utf-8")
    headings = re.findall(r"^### (.+)$", index, re.M)
    if headings != [
        "People", "Talk", "Moving", "Places", "Items", "Camp work", "Stories", "Zombies", "Saving", "Errors",
    ]:
        raise ValueError("The modding guide index needs one table per topic")
    count = 0
    places = set()
    for heading in index.split("\n### ")[1:]:
        table = heading.splitlines()
        rows = table[4:]
        if table[2:4] != ["| I want to | API call | Chapter |", "| --- | --- | --- |"] or not rows:
            raise ValueError(f"{table[0]}: expected a call and chapter table")
        for row in filter(None, rows):
            match = re.fullmatch(r"\| [^|]+ \| \[`([^`]+)`\]\(\.\./api/reference\.md#([^()]+)\) \| [^|]+ \|", row)
            if not match:
                raise ValueError(f"Invalid modding guide index row: {row}")
            count += 1
            name, anchor = match.groups()
            if table[0] == "Places":
                places.add(name)
            entry = declarations.get(("functions", name))
            if not entry or anchor != re.sub(r"[^\w-]", "", name.lower()):
                raise ValueError(f"Modding guide index links to an unknown call or anchor: {name}")

    if count != 43:
        raise ValueError(f"Expected 43 modding guide index rows, found {count}")
    if not {"lf.places.trackZone", "lf.places.zoneStatus", "lf.places.stopZone"} <= places:
        raise ValueError("The guide index needs all three named zone calls")


def check_ai_guide(declarations, project=PROJECT):
    """An AI must find every call in one file, and never read a name we don't have."""
    functions = {name for section, name in declarations if section == "functions"}
    with tempfile.TemporaryDirectory() as folder:
        subprocess.run([sys.executable, str(project / "docs/modding-guide/build.py"), folder], check=True)
        text = (Path(folder) / "ai-guide.txt").read_text(encoding="utf-8")
        pages = {path.name: path.read_text(encoding="utf-8") for path in Path(folder).glob("*.html")}
    for name in functions:
        if f"\n{name}(" not in text:
            raise ValueError(f"The AI guide misses {name}")
    for section, name in declarations:
        if section == "events" and f"\n{name}:" not in text:
            raise ValueError(f"The AI guide misses the event {name}")
    # A camp job step is a small table. Its names alone left an AI guessing the rest.
    if '{ "move_to", x = x' not in text:
        raise ValueError("The AI guide must show how a WorkStep is written")
    # DeepSeek read 66 of the first version's 98 KB, and wrote without the events.
    if len(text.encode("utf-8")) > 64000 or not text.endswith("\nEND OF THE AI GUIDE\n"):
        raise ValueError(f"The AI guide must stay below 64 KB and end with its last line: {len(text.encode('utf-8'))}")
    for line in text.split("## Every call")[0].splitlines():
        if line.startswith("| "):
            line = line.split(" | ", 1)[1]
        for name in re.findall(r"\blf\.[a-z]\w*\.\w+", line):
            if name not in functions:
                raise ValueError(f"The AI guide uses a call that doesn't exist: {name}")
    # A reader that drops the tags must still see where a call ends.
    for name, page in pages.items():
        plain = html.unescape(re.sub(r"<[^>]+>", "", page))
        for call in re.findall(r"\blf\.[a-z]\w*\.\w+", plain):
            if call not in functions:
                raise ValueError(f"{name}: as plain text this reads as a call that doesn't exist: {call}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--descriptor", type=Path, default=DESCRIPTOR)
    parser.add_argument("--golden", type=Path, default=GOLDEN)
    parser.add_argument("--catalog", type=Path, default=SHARED)
    parser.add_argument("--update", action="store_true",
                        help="regenerate the shared catalog and snapshot without changing the published surface")
    parser.add_argument("--reference", type=Path, help="generate the reference after validation")
    parser.add_argument("--check-reference", type=Path, help="verify the shipped reference is current")
    args = parser.parse_args()
    try:
        declarations = load_descriptor(args.descriptor)
        check_naming(declarations)
        check_preview_hook()
        check_timing_examples(declarations)
        check_modding_guide_examples()
        check_home_walkthrough()
        check_modding_guide_index(declarations)
        check_ai_guide(declarations)
        check_limits(PROJECT)
        check_api_source(PROJECT, declarations)
        check_author_versions(PROJECT, PUBLISHED_API)
        if args.golden.exists() or not args.update:
            published = published_surface(args.golden)
            check_history(published, declarations)
            if not args.update and (
                    published != declarations or args.golden.read_text(encoding="utf-8") != canonical_rows(published)):
                raise ValueError("descriptor and published API snapshot disagree")
        enforce_catalog(args.catalog, declarations, args.update)
        if args.update:
            args.golden.write_text(canonical_rows(declarations), encoding="utf-8", newline="\n")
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
