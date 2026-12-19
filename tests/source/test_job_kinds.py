# SPDX-License-Identifier: MIT
"""Ratchet down comparisons and dynamic owner lookups in the camp job layer."""

from __future__ import annotations

import argparse
from bisect import bisect_right
from collections import Counter, defaultdict
from dataclasses import dataclass
from hashlib import sha256
from pathlib import Path
import re

from custody_registrations import named_fields, nesting
from test_config_contract import lua_string
from test_downtime_kinds import LuaBindings, read_exceptions, selector
from test_job_types import LuaSource, string_field

LUA_ROOT = Path(__file__).resolve().parents[2] / "LivingFellows/42/media/lua"
CEILING = Path(__file__).with_name("job_kind_ceiling.tsv")
EXCEPTIONS = Path(__file__).with_name("job_kind_exceptions.tsv")
CEILING_SHA256 = "012f288e6f76026a5193a4df6a21003b4225fd13992d5653df385fe733def0b5"

FORMS = ("kind", "route", "owner")
HEADER = ("file", "function", *FORMS, "reason")
REGISTRY = "shared/SCCampJobs.lua"
CONSUMERS = {REGISTRY, "client/SCBaseLife.lua", "client/SCBaseWork.lua"}
RESOLVER = (REGISTRY, "Jobs.resolveMethod")

JOB_NAME = re.compile(r"(?i)(?:job|[a-z_]\w*job)")
KIND_FIELDS = {"jobType", "jobKind"}
ROUTE_FIELDS = {
    "actorCancel", "cancelRoute", "cancelWork", "constructionKind", "retireRoute", "expiredWork", "update",
}
# These legacy helpers take the job kind under the bare parameter name "kind".
KIND_PARAMETERS = {"operations.sortTargetLimit", "retireOrderWorker"}
KEYWORD_HINT = re.compile(r"job|SC\s*\[|actorCancel|cancelRoute|cancelWork|constructionKind|retireRoute|expiredWork",
                          re.IGNORECASE)
OWNER_FIELDS = {"owner", "retryHookOwner"}


@dataclass(frozen=True)
class Site:
    line: int
    name: str


def definition_owners(source):
    lua = LuaSource(source)
    ends = nesting(lua.tokens)
    # J1 separates the initially empty registry from the authored declarations.
    tables = []
    for name in ("definitions", "builtins"):
        for start in lua.find(["local", name, "=", "{"]):
            fields = named_fields(lua.tokens, ends, start + 3)
            if fields:
                tables.append(fields)
    if len(tables) != 1:
        raise ValueError(f"{REGISTRY}: expected one populated built-in job catalog")

    owners, aliases = {}, {}
    for kind, (start, stop) in tables[0].items():
        if lua.words[start] != "{" or ends.get(start) != stop - 1:
            raise ValueError(f"{REGISTRY}: {kind} must be a literal job declaration")
        fields = named_fields(lua.tokens, ends, start)
        owner = string_field(lua, fields, "owner")
        alias = string_field(lua, fields, "aliasOf")
        if bool(owner) == bool(alias):
            raise ValueError(f"{REGISTRY}: {kind} must name one owner or alias")
        if owner:
            owners[kind] = owner if owner.startswith("SC") else "SC" + owner
        else:
            aliases[kind] = alias
    while aliases:
        resolved = {kind: owners[target] for kind, target in aliases.items() if target in owners}
        if not resolved:
            raise ValueError(f"{REGISTRY}: unresolved job aliases {', '.join(sorted(aliases))}")
        owners.update(resolved)
        for kind in resolved:
            del aliases[kind]
    return owners


class JobComparisons(LuaBindings):
    """Track job-kind literals and aliases using the same Lua parser as downtime."""

    def unwrapped(self, start, end):
        while self.words[start] == "(" and self.ends.get(start) == end - 1:
            start, end = start + 1, end - 1
        return start, end

    def statement(self):
        if not self.accept("for"):
            super().statement()
            return

        names = self.names()
        row = None
        if self.accept("in"):
            start = self.index
            self.expressions()
            fields, following, opening = self.call(start)
            if fields in (["pairs"], ["ipairs"]) and following == self.index:
                arguments = list(self.arguments_at(opening))
                if len(arguments) == 1 and self.static_value(*arguments[0]) == ("rows", "jobs"):
                    row = ("row", "job")
        else:
            self.expect("=")
            self.expressions()
        self.expect("do")
        self.current.locals += 3
        self.blocks.append({})
        self.declare(names)
        if row and len(names) > 1:
            self.values[self.binding(names[1])] = row
        self.statements()
        self.blocks.pop()
        self.expect("end")

    def static_value(self, start, end):
        start, end = self.unwrapped(start, end)
        reference = self.references.get(start)
        owner = self.owners[start]
        if start + 1 == end:
            literal = lua_string(self.raw[start])
            if literal is not None:
                return "literal", literal
            name = self.words[start]
            if reference is not None:
                return reference
            if name in KIND_FIELDS or name == "kind" and owner in KIND_PARAMETERS:
                return "kind", name
            if name in ROUTE_FIELDS - {"update"} or name == "route" and self.filename in CONSUMERS:
                return "route", name
            if JOB_NAME.fullmatch(name):
                return "row", "job"
            return reference

        # Common optional job and policy aliases use a guard or an empty fallback.
        if self.words[start + 1:start + 2] == ["and"]:
            return self.static_value(start + 2, end)
        fields, following, opening = self.call(start)
        if self.words[following:following + 1] == ["or"] and self.words[following + 1:end] == ["{", "}"]:
            return self.static_value(start, following)

        if opening is not None:
            if fields[-1] == "jobUpdate" and following == end:
                return "route", "jobUpdate"
            if fields[-2:] in (["CampJobs", "canonicalType"], ["Jobs", "canonicalType"]) and following == end:
                return "kind", "canonicalType"
            if fields[-1] == "normalizeJob" and following == end:
                return "row", "job"
            if fields[-2:] in (["BaseLife", "job"], ["BaseLife", "jobFor"]) and following == end:
                return "row", "job"
            if fields[-2:] in (["CampJobs", "definition"], ["Jobs", "definition"]) or fields == ["jobEntry"]:
                if following == end:
                    return "policy", "job definition"
                field, stop = selector(self.raw, self.words, following)
                if stop == end and field in ROUTE_FIELDS:
                    return "route", field
                if stop == end and field in OWNER_FIELDS:
                    return "owner", field
            return None

        if (following < end and self.words[following:following + 1] == ["["]
                and self.static_value(start, following) == ("rows", "jobs")):
            stop = self.ends[following] + 1
            if stop == end:
                return "row", "job"
            field, stop = selector(self.raw, self.words, stop)
            if stop == end and field == "type":
                return "kind", field
        if following == end:
            field = fields[-1]
            if len(fields) > 1 and field == "jobs":
                return "rows", field
            if field in KIND_FIELDS or field == "type" and (
                reference == ("row", "job") or any(JOB_NAME.fullmatch(name) for name in fields[:-1])
                or fields == ["spec", "type"] and owner == "BaseLife.enqueueJob"
            ):
                return "kind", field
            job_policy = reference == ("policy", "job definition") or self.filename in CONSUMERS
            if (field in ROUTE_FIELDS - {"update"} or field in {"handler", "update"}
                    and job_policy and fields[0] in {"entry", "policy"}):
                return "route", field
            if field in OWNER_FIELDS and job_policy:
                return "owner", field
        return None

    def named_comparisons(self):
        for a, b, c, d in self.comparisons:
            for start, stop, other_start, other_stop in ((a, b, c, d), (c, d, a, b)):
                literal = self.static_value(start, stop)
                target = self.static_value(other_start, other_stop)
                if literal and literal[0] == "literal" and target and target[0] in {"kind", "route"}:
                    yield self.unwrapped(start, stop)[0], target[0], literal[1]

    def owner_lookups(self):
        for index in range(len(self.raw) - 3):
            if self.words[index:index + 2] != ["SC", "["] or self.words[index - 1:index] == ["."]:
                continue
            stop = self.ends[index + 1]
            key = self.static_value(index + 2, stop)
            dynamic_member = (
                self.words[stop + 1:stop + 2] == ["["]
                and self.raw[stop + 2].kind not in {"string", "long"}
            )
            literal_owner = stop == index + 3 and self.raw[index + 2].kind in {"string", "long"}
            if dynamic_member or not literal_owner and (self.filename in CONSUMERS or key and key[0] == "owner"):
                if (self.filename, self.owners[index]) != RESOLVER:
                    name = "".join(self.words[index + 2:stop])
                    yield index, "owner", name


def inventory(root):
    owners = definition_owners((root / REGISTRY).read_text(encoding="utf-8-sig"))
    result = defaultdict(list)
    for path in sorted(root.rglob("*.lua")):
        filename = path.relative_to(root).as_posix()
        source = path.read_text(encoding="utf-8-sig")
        if filename not in CONSUMERS and not KEYWORD_HINT.search(source):
            continue
        scan = JobComparisons(source, filename)
        try:
            scan.parse()
        except ValueError as error:
            raise ValueError(f"{filename}: {error}") from None
        if len(scan.owners) != len(scan.raw) + 1:
            raise ValueError(f"{filename}: inconsistent Lua token positions")
        newlines = [index for index, char in enumerate(source) if char == "\n"]
        for index, form, name in sorted(set((*scan.named_comparisons(), *scan.owner_lookups()))):
            if form == "kind" and (name not in owners or path.stem == owners[name]):
                continue
            line = bisect_right(newlines, scan.raw[index].start) + 1
            result[filename, scan.owners[index], form].append(Site(line, name))
    return result, len(owners)


def render(actual, sites, reasons):
    rows = ["\t".join(HEADER)]
    for file, function in sorted({(file, function) for file, function, _ in actual}):
        values = [str(actual[file, function, form]) for form in FORMS]
        parts = []
        for form in FORMS:
            names = {site.name for site in sites.get((file, function, form), ())}
            if names:
                parts.append(f"{form}: {', '.join(sorted(names))}")
        reason = reasons.get((file, function)) or "Existing " + "; ".join(parts) + "."
        rows.append("\t".join((file, function, *values, reason)))
    return "\n".join(rows) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=LUA_ROOT)
    parser.add_argument("--exceptions", type=Path, default=EXCEPTIONS)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--report", action="store_true", help="Print the detected per-function inventory")
    mode.add_argument("--reduce", action="store_true", help="Record decreases in the current inventory")
    args = parser.parse_args()
    try:
        sites, kinds = inventory(args.root)
        actual = Counter({key: len(locations) for key, locations in sites.items()})
        if args.report:
            print(render(actual, sites, {}), end="")
            return 0

        # Hash logical lines so Windows Git newline conversion does not change the pin.
        ceiling_text = CEILING.read_text(encoding="utf-8")
        if sha256(ceiling_text.encode("utf-8")).hexdigest() != CEILING_SHA256:
            raise ValueError("the pinned job-kind ceiling was modified")
        ceiling, _ = read_exceptions(CEILING, HEADER, FORMS)
        permitted, reasons = read_exceptions(args.exceptions, HEADER, FORMS)
        for file, function, form in sorted(permitted - ceiling):
            print(f"JOB_KINDS_RATCHET_FAIL new or increased exception {file}:{function} {form}")
        for key in sorted(actual - permitted):
            file, function, form = key
            details = ", ".join(f"{file}:{site.line} ({site.name})" for site in sites[key])
            print(f"JOB_KINDS_RATCHET_FAIL {function} {form} {permitted[key]} -> {actual[key]}: {details}")
        if permitted - ceiling or actual - permitted:
            return 1
        if args.reduce:
            args.exceptions.write_text(render(actual, sites, reasons), encoding="utf-8", newline="\n")
        elif actual != permitted:
            raise ValueError("stale exceptions. Run test_job_kinds.py --reduce.")

        totals = " ".join(f"{form}={sum(count for key, count in actual.items() if key[2] == form)}"
                          for form in FORMS)
        print(f"JOB_KINDS_RATCHET_PASS definitions={kinds} exceptions={actual.total()} "
              f"functions={len({key[:2] for key in actual})} {totals}")
        return 0
    except (OSError, ValueError, IndexError) as error:
        print(f"JOB_KINDS_RATCHET_FAIL {error}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
