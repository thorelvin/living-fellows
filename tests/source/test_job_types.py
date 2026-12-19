# SPDX-License-Identifier: MIT
"""Verify camp job declarations, dispatchers, creation sites, and their architecture table."""

from __future__ import annotations

import argparse
from collections import Counter
import json
from pathlib import Path
import re
import sys

from custody_registrations import members, named_fields, nesting, skip_function, tokenize


PROJECT = Path(__file__).resolve().parents[2]
LUA_ROOT = PROJECT / "LivingFellows/42/media/lua"
INVENTORY = Path(__file__).with_name("job_types.json")
ARCHITECTURE = PROJECT / "ARCHITECTURE.md"
BASE_LIFE = "client/SCBaseLife.lua"
JOB_VARIABLE = re.compile(r"(?:job|[a-zA-Z_]\w*Job)")
BEGIN = "<!-- BEGIN GENERATED CAMP JOB TYPES -->"
END = "<!-- END GENERATED CAMP JOB TYPES -->"

# Operations with per-type policy. All jobs also use the generic BaseLife
# state transitions, lease checks, scoring, and retry limits.
OPERATIONS = {
    "BaseLife.cancelJob", "BaseLife.releaseJob", "BaseLife.blockJob",
    "BaseLife.claimJob", "jobScore", "transientJobDelay",
    "BaseLife.jobAllowsWorkReach", "retireResidentJob",
    "BaseLife.releaseGoneWorkerJob", "BaseWork.update", "BaseWork.cancel",
    "BaseWork.cancelJob", "BaseWork.reconcileExpiredJob",
}


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate inventory field {key}")
        result[key] = value
    return result


class LuaSource:
    def __init__(self, source):
        self.source = source
        self.tokens = list(tokenize(source))
        self.words = [token.text for token in self.tokens]
        self.functions = {}

    def find(self, words, first=0, stop=None):
        stop = len(self.words) if stop is None else stop
        return [
            index for index in range(first, stop - len(words) + 1)
            if self.words[index] == words[0] and self.words[index:index + len(words)] == words
        ]

    def function(self, name):
        if name not in self.functions:
            starts = self.find(["function", *[token.text for token in tokenize(name)], "("])
            self.functions[name] = [(start, skip_function(self.tokens, start)) for start in starts]
        return self.functions[name]

    def location(self, index):
        return self.source.count("\n", 0, self.tokens[index].start) + 1


def type_name(token):
    return token.text[1:-1] if token.kind == "string" else None


def job_type_literals(lua):
    words = lua.words
    for index, variable in enumerate(words):
        if not JOB_VARIABLE.fullmatch(variable):
            continue
        field = words[index + 1:index + 5]
        if field[:2] == [".", "type"]:
            after = index + 3
        elif len(field) >= 3 and field[0] == "[" and field[1] in {'"type"', "'type'"} and field[2] == "]":
            after = index + 4
        else:
            continue
        if after + 1 < len(words) and words[after] in {"==", "~=", "="}:
            name = type_name(lua.tokens[after + 1])
            if name is not None:
                yield name, lua.location(index)
        if index > 1 and words[index - 1] in {"==", "~="}:
            name = type_name(lua.tokens[index - 2])
            if name is not None:
                yield name, lua.location(index)


def table_fields(lua, declaration, label):
    sites = lua.find([*declaration, "=", "{"])
    if len(sites) != 1:
        raise ValueError(f"expected one {label} table")
    return named_fields(lua.tokens, nesting(lua.tokens), sites[0] + len(declaration) + 1)


def registry_entries(lua):
    table = table_fields(lua, ["local", "builtins"], "SCCampJobs built-in definitions")
    ends = nesting(lua.tokens)
    return {name: named_fields(lua.tokens, ends, first)
            for name, (first, _) in table.items()}


def string_field(lua, fields, name):
    span = fields.get(name)
    if span is not None and span[1] == span[0] + 1:
        return type_name(lua.tokens[span[0]])
    return None


def defines_owner_method(lua, owner, method):
    exported = ["SC", ".", owner]
    assignments = lua.find([*exported, "="])
    if not assignments:
        return False
    # Owners either publish a local module or declare an alias of their export.
    targets = [exported]
    for index in assignments:
        first = index + len(exported) + 1
        if lua.tokens[first].kind == "name" and lua.words[first + 1:first + 2] != ["."]:
            targets.append([lua.words[first]])
    for index in lua.find(["=", *exported]):
        if index >= 2 and lua.words[index - 2] == "local":
            targets.append([lua.words[index - 1]])
    return any(
        lua.find(["function", *target, ".", method, "("])
        or lua.find([*target, ".", method, "=", "function", "("])
        for target in targets
    )


def validate_update_kinds(sources, registry):
    jobs = sources["shared/SCCampJobs.lua"]
    work = sources["client/SCBaseWork.lua"]
    kinds = table_fields(jobs, ["Jobs", ".", "UPDATE_KINDS"], "SCCampJobs UPDATE_KINDS")
    updaters = table_fields(work, ["local", "jobUpdaters"], "SCBaseWork jobUpdaters")
    ends = nesting(jobs.tokens)
    handlers = {}
    for kind, (first, stop) in sorted(kinds.items()):
        if jobs.words[first] != "{" or ends[first] + 1 != stop:
            yield f"{kind}: update kind must be a literal descriptor"
            continue
        fields = named_fields(jobs.tokens, ends, first)
        handler = string_field(jobs, fields, "handler")
        handlers[kind] = handler
        if handler != "owner" and handler not in updaters:
            yield f"{kind}: update kind has no valid handler"
        elif handler in updaters:
            first, stop = updaters[handler]
            name = work.words[first]
            if name != "function" and (
                stop != first + 1 or not work.find(["local", "function", name, "("], stop=first)
            ):
                yield f"{kind}: internal update handler {handler!r} has no function"
    if handlers.get("chore") != "chore":
        yield "chore: missing internal fallback handler"

    owners = {Path(file).stem: lua for file, lua in sources.items()}
    used = set()
    for job, fields in sorted(registry.items()):
        if "update" not in fields:
            continue
        kind = string_field(jobs, fields, "update")
        if kind not in kinds:
            yield f"{job}: unknown update kind {kind!r}"
        elif handlers.get(kind) == "owner":
            used.add(kind)
            owner = string_field(jobs, fields, "owner")
            module = owners.get(f"SC{owner}")
            if module is None or not defines_owner_method(module, owner, "update"):
                yield f"{job}: owner {owner!r} does not define update for {kind!r}"
    for kind, handler in sorted(handlers.items()):
        if handler == "owner" and kind not in used:
            yield f"{kind}: owner update kind has no job definition"


def cancel_participants(work):
    sites = work.find(["local", "cancelParticipants", "=", "{"])
    if len(sites) != 1:
        raise ValueError("expected one SCBaseWork cancelParticipants table")
    ends = nesting(work.tokens)
    names = {}
    for first, stop in members(work.tokens, ends, sites[0] + 3):
        if work.words[first] != "{" or ends[first] + 1 != stop:
            raise ValueError("cancel participant must be a literal descriptor")
        fields = named_fields(work.tokens, ends, first)
        name = string_field(work, fields, "name")
        if not name or name in names:
            raise ValueError(f"invalid or duplicate cancel participant name {name!r}")
        names[name] = fields
    return names


def named_callback_ranges(lua, span):
    first, stop = span
    if lua.words[first] == "function":
        return [(first, stop)]
    if stop == first + 1:
        return lua.function(lua.words[first])
    return []


def validate_cancel_routes(sources, registry):
    jobs = sources["shared/SCCampJobs.lua"]
    work = sources["client/SCBaseWork.lua"]
    owners = {Path(file).stem: lua for file, lua in sources.items()}
    participants = cancel_participants(work)
    actor_routes = {}
    exact_cargo = False

    def has_method(owner, method):
        module = owners.get(f"SC{owner}")
        return module is not None and defines_owner_method(module, owner, method)

    for name, fields in participants.items():
        if string_field(work, fields, "failure") not in {"refuse", "protected", "ignore"}:
            yield f"{name}: invalid cancel participant failure policy"
        if string_field(work, fields, "when") not in {"always", "departing", "withState"}:
            yield f"{name}: invalid cancel participant condition"
        module = string_field(work, fields, "module")
        method = string_field(work, fields, "fn")
        internal = fields.get("internal")
        if internal is not None:
            callbacks = named_callback_ranges(work, internal)
            if "module" in fields or "fn" in fields or len(callbacks) != 1:
                yield f"{name}: invalid internal cancel participant"
            elif name == "jobReceipts":
                exact_cargo = any(work.find(
                    ["SC", ".", "CampJobs", ".", "exactCargoOwner", "("], first, stop
                ) for first, stop in callbacks)
        elif not module or not method or not has_method(module, method):
            yield f"{name}: cancel participant has no callable owner method"
        elif (module, method) != ("LogYard", "cancelActorUnstack"):
            # The unstack hook is separate from LogYard's exact stack job.
            actor_routes.setdefault(module, set()).add(name)

    for kind, fields in sorted(registry.items()):
        if "aliasOf" in fields:
            continue  # BaseWork always uses the canonical definition.
        owner = string_field(jobs, fields, "owner")
        routes = set(actor_routes.get(owner, ()))
        exact = fields.get("exactCargo")
        if exact is not None and jobs.words[exact[0]:exact[1]] == ["true"]:
            if exact_cargo and has_method(owner, "cancel"):
                routes.add("exactCargo")
            else:
                yield f"{kind}: exact cargo actor cancellation has no owner callback"
        if string_field(jobs, fields, "cancelWork") == "field":
            release = fields.get("cancelOnLeaseExit")
            if (release is not None and jobs.words[release[0]:release[1]] == ["true"]
                    and has_method(owner, "cancel")):
                routes.add("field")
            else:
                yield f"{kind}: field actor cancellation must reach the owner on lease release"

        route = string_field(jobs, fields, "actorCancel")
        if route == "none":
            reason = string_field(jobs, fields, "actorCancelReason")
            if not reason or not reason.strip() or "\n" in reason or "\\n" in reason:
                yield f"{kind}: no actor cancellation requires a one-line reason"
            routes.add(route)
        elif route == "build":
            closing = work.function("BaseWork.cancel")
            if (owner == "BaseWork" and string_field(jobs, fields, "constructionKind") == "build"
                    and any(work.find(["cancelBuildAction", "("], first, stop) for first, stop in closing)):
                routes.add(route)
            else:
                yield f"{kind}: native build actor cancellation has no callback"
        elif route is not None:
            participant = participants.get(route)
            module = string_field(work, participant, "module") if participant else None
            if (participant is not None
                    and (route in actor_routes.get(owner, ())
                         or owner == "BaseWork" and "internal" in participant
                         or owner == "Medical" and module == "MedicalVisits")):
                routes.add(route)
            else:
                yield f"{kind}: invalid actor cancellation participant {route!r}"
        elif "actorCancel" in fields:
            yield f"{kind}: expected a literal actor cancellation route"
        if len(routes) != 1:
            declared = ", ".join(sorted(routes)) or "none declared"
            yield f"{kind}: owner {owner!r} needs one actor cancellation route; {declared}"


def unrouted_literals(sources):
    targets = {
        BASE_LIFE: (
            "BaseLife.cancelJob", "BaseLife.releaseJob", "BaseLife.blockJob",
            "BaseLife.claimJob", "jobScore", "transientJobDelay", "BaseLife.jobAllowsWorkReach",
            "retireResidentJob", "BaseLife.releaseGoneWorkerJob",
        ),
        "client/SCBaseWork.lua": (
            "BaseWork.update", "BaseWork.cancel", "BaseWork.cancelJob",
            "BaseWork.reconcileExpiredJob", "cancelFieldJob",
        ),
    }
    for file, functions in targets.items():
        lua = sources[file]
        for function in functions:
            matches = lua.function(function)
            if len(matches) != 1:
                yield f"{file}: expected one routing function {function}"
                continue
            first, stop = matches[0]
            last = lua.tokens[stop - 1]
            fragment = LuaSource(lua.source[lua.tokens[first].start:last.start + len(last.text)])
            for name, line in job_type_literals(fragment):
                yield f"{file}:{lua.location(first) + line - 1}: route {name} through SCCampJobs"


def enqueue_locations(file, lua):
    for index in lua.find([".", "enqueueJob", "("]):
        # The API declaration has a name before it and 'function' before that.
        if index < 2 or lua.words[index - 2] != "function":
            yield file, index + 1


def match_site(sources, site, errors, label):
    file = site["file"]
    name = site["function"]
    lua = sources.get(file)
    anchor = list(tokenize(site["anchor"]))
    if not lua or not anchor:
        errors.append(f"{label}: missing source or empty anchor at {file} ({name})")
        return anchor, []
    ranges = lua.function(name)
    matches = [
        index
        for first, stop in ranges
        for index in lua.find([token.text for token in anchor], first, stop)
    ]
    if len(matches) != 1:
        errors.append(f"{label}: expected one source anchor at {file} ({name}), found {len(matches)}")
    return anchor, matches


def verify_creator(name, path, sources, errors, claimed_calls, registry):
    label = f"{name}: creator"
    create, *bindings = path
    tokens, matches = match_site(sources, create, errors, label)
    words = [token.text for token in tokens]
    if words[:2] == ["enqueueJob", "("]:
        claimed_calls.update((create["file"], match) for match in matches)
    elif words != ["result", "[", "#", "result", "+", "1", "]", "=", "normalizeJob", "(", "spec", ")"]:
        errors.append(f"{label} does not enqueue or normalize a new job")
    direct_type = type_name(tokens[5]) if len(words) > 5 and words[:5] == ["enqueueJob", "(", "{", "type", "="] else None
    if direct_type is not None:
        if direct_type != name:
            errors.append(f"{label} enqueues {direct_type!r} instead of {name!r}")
        return
    bound_types = set()
    for site in bindings:
        binding, _ = match_site(sources, site, errors, f"{name}: creator binding")
        bound_types.update(type_name(token) for token in binding)
        field = site.get("registryField")
        if field and field in registry.get(name, {}):
            bound_types.add(name)
    if name not in bound_types:
        errors.append(f"{label} has no literal binding for {name}")


def validate(inventory, sources):
    errors = []
    calls = set()
    references = Counter()
    errors.extend(unrouted_literals(sources))
    registry = registry_entries(sources["shared/SCCampJobs.lua"])
    errors.extend(validate_update_kinds(sources, registry))
    errors.extend(validate_cancel_routes(sources, registry))
    schema = set(registry)
    for name in sorted(schema - set(inventory)):
        errors.append(f"{name}: SCCampJobs declaration is missing from inventory")
    for name in sorted(set(inventory) - schema):
        errors.append(f"{name}: inventory entry is absent from SCCampJobs")
    modules = {Path(path).stem for path in sources}
    for name, row in sorted(inventory.items()):
        label = f"{name}: inventory"
        owner = row["owner"]
        if not isinstance(owner, list) or not owner or any(module not in modules for module in owner):
            errors.append(f"{label} has no valid owner module")
        operations = row["operations"]
        if (not isinstance(operations, list) or not operations
                or len(operations) != len(set(operations)) or set(operations) - OPERATIONS):
            errors.append(f"{label} has invalid operations")
        creators = row.get("creators", [])
        legacy = row.get("legacy")
        alias_field = registry.get(name, {}).get("aliasOf")
        alias = None
        if alias_field is not None:
            alias = type_name(sources["shared/SCCampJobs.lua"].tokens[alias_field[0]])
            if alias not in schema or "aliasOf" in registry[alias]:
                errors.append(f"{label} must point directly to a canonical type")
        canonical = legacy.get("canonical") if legacy else None
        if alias != canonical:
            errors.append(f"{label} canonical type differs from SCCampJobs alias")
        if creators and legacy:
            errors.append(f"{label} declares both current and legacy creators")
        elif creators:
            for path in creators:
                verify_creator(name, path, sources, errors, calls, registry)
        elif legacy:
            if not isinstance(legacy.get("reason"), str) or not legacy["reason"].strip():
                errors.append(f"{label} has no legacy explanation")
            match_site(sources, legacy, errors, f"{name}: legacy evidence")
        else:
            errors.append(f"{name}: declared type has no creator or legacy evidence")

    for file, lua in sources.items():
        for name, line in job_type_literals(lua):
            references[name] += 1
            if name not in inventory:
                errors.append(f"{file}:{line}: undeclared job type literal {name!r}")
        for call in enqueue_locations(file, lua):
            if call not in calls:
                errors.append(f"{file}:{lua.location(call[1])}: unclassified enqueueJob call")
    return errors, references


def render(inventory):
    lines = [
        "| Type | Owner | Creation | Type-specific handling |",
        "| --- | --- | --- | --- |",
    ]
    for name, row in sorted(inventory.items()):
        owner = ", ".join(f"`{module}`" for module in row["owner"])
        if row.get("legacy"):
            creation = row["legacy"]["reason"]
        else:
            paths = dict.fromkeys(
                f"`{Path(path[0]['file']).stem}.{path[0]['function'].split('.')[-1]}`"
                for path in row["creators"]
            )
            creation = ", ".join(paths)
        operations = ", ".join(
            f"`{name.removeprefix('BaseLife.')}`" for name in row["operations"]
        )
        lines.append(f"| `{name}` | {owner} | {creation} | {operations} |")
    return "\n".join(lines) + "\n"


def check_architecture(path, inventory, update):
    document = path.read_text(encoding="utf-8-sig")
    if document.count(BEGIN + "\n") != 1 or document.count(END) != 1:
        raise ValueError("architecture camp job type table markers missing or duplicated")
    before, remainder = document.split(BEGIN + "\n", 1)
    current, after = remainder.split(END, 1)
    generated = render(inventory)
    if update:
        path.write_text(before + BEGIN + "\n" + generated + END + after, encoding="utf-8", newline="\n")
    elif current != generated:
        raise ValueError("architecture camp job type table is stale; run test_job_types.py --update-architecture")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua-root", type=Path, default=LUA_ROOT)
    parser.add_argument("--inventory", type=Path, default=INVENTORY)
    parser.add_argument("--architecture", type=Path, default=ARCHITECTURE)
    parser.add_argument("--update-architecture", action="store_true")
    args = parser.parse_args()
    try:
        inventory = json.loads(args.inventory.read_text(encoding="utf-8-sig"), object_pairs_hook=unique_object)
        sources = {
            file.relative_to(args.lua_root).as_posix(): LuaSource(file.read_text(encoding="utf-8-sig"))
            for file in sorted(args.lua_root.rglob("*.lua"))
        }
        errors, references = validate(inventory, sources)
        if not errors:
            check_architecture(args.architecture, inventory, args.update_architecture)
    except (AttributeError, KeyError, OSError, TypeError, ValueError) as error:
        errors = [str(error)]
    if errors:
        for error in errors:
            print(error, file=sys.stderr)
        print(f"CAMP_JOB_TYPES_FAIL findings={len(errors)}", file=sys.stderr)
        return 1
    legacy = sum("legacy" in row for row in inventory.values())
    print(f"CAMP_JOB_TYPES_PASS types={len(inventory)} legacy={legacy} literal_sites={sum(references.values())}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
