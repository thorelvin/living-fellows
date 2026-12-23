# SPDX-License-Identifier: MIT
"""Pin the existing lifecycle calls, including module aliases and protected calls."""

from __future__ import annotations

import argparse
from collections import Counter, defaultdict
import csv
from dataclasses import dataclass
from pathlib import Path
import sys

from test_module_layers import LayerScan, lua_string, named_fields, selector, string_list
from test_kahlua_headroom import LUA_ROOT


INVENTORY = Path(__file__).with_name("lifecycle_inventory.tsv")
METHODS = {"on", "off", "has", "call", "prepare", "notify"}
HEADER = ("event", "kind", "site", "role", "arguments")


@dataclass(frozen=True, order=True)
class Site:
    event: str
    method: str
    file: str
    line: int
    owner: str
    arguments: str
    fields: tuple[tuple[str, ...], ...]

    def row(self):
        role = {"on": "listener", "off": "detach", "has": "guard"}.get(self.method, "sender")
        return self.event, self.method, f"{self.file}:{self.line}", role, self.arguments or "-"


class LifecycleScan(LayerScan):
    def module_method(self, start):
        """Return a lifecycle method and the first token after it."""
        reference = self.alias(start)
        if reference and reference[0] == "lifecycle-method":
            return reference[1], start + 1
        slot, end = self.namespace_access(start)
        if slot != "Lifecycle":
            if reference != ("module", "Lifecycle"):
                return None, start
            end = start + 1
        method, end = selector(self.raw, self.words, end)
        return method if method in METHODS else None, end

    def step_value(self, start, stop):
        # During parsing, .alias can already see the lexical binding of locals
        # referenced by the just-parsed initializer.
        method, end = self.module_method(start)
        if method and end == stop:
            return "lifecycle-method", method
        return super().step_value(start, stop)

    def sites(self):
        for index, token in enumerate(self.raw):
            if token.kind != "name" or index and self.words[index - 1] in {".", ":", "function"}:
                continue
            method, end = self.module_method(index)
            if not method:
                continue
            if self.words[end:end + 1] == ["("]:
                opening, argument = end, 0
            elif (self.words[end:end + 1] == [","]
                  and self.words[max(0, index - 2):index] in [["pcall", "("], ["xpcall", "("]]):
                opening = index - 1
                argument = 2 if self.words[index - 2] == "xpcall" else 1
            else:
                continue
            event = self.argument_literal(opening, argument)
            if event is None:
                raise ValueError(f"{self.filename}:{self.line(index)} {method} requires a literal lifecycle name")
            args = list(self.arguments_at(opening))[argument + 1:]
            if method in {"on", "off"}:
                # Listening identity, not the body of the listener.
                identity = self.argument_literal(opening, argument + 1)
                if identity is None:
                    raise ValueError(f"{self.filename}:{self.line(index)} {method} requires a literal listener identity")
                arguments = identity
            else:
                arguments = ", ".join("".join(self.words[start:stop]) for start, stop in args)
            fields = []
            for start, stop in args:
                if self.words[start] != "{" or self.ends[start] != stop - 1:
                    fields = []
                    break
                fields.append(tuple(named_fields(self, start)))
            yield Site(event, method, self.filename, self.line(index), self.owners[index], arguments, tuple(fields))


def find_sites(root, overlay=None):
    files = {path.relative_to(root): path for path in root.rglob("*.lua")}
    if overlay:
        files.update({path.relative_to(overlay): path for path in overlay.rglob("*.lua")})
    if not files:
        raise ValueError(f"no Lua source files under {root}")
    for relative, path in sorted(files.items()):
        source = path.read_text(encoding="utf-8-sig")
        if "Lifecycle" not in source:
            continue
        scan = LifecycleScan(source, relative.as_posix())
        scan.parse()
        yield from scan.sites()


def print_mismatch(expected, actual):
    for prefix, rows in (("-", Counter(expected) - Counter(actual)),
                         ("+", Counter(actual) - Counter(expected))):
        for row, count in sorted(rows.items()):
            for _ in range(count):
                print(f"{prefix} {' | '.join(row)}", file=sys.stderr)
    raise ValueError("lifecycle inventory changed")


def declared_contracts(path):
    scan = LifecycleScan(path.read_text(encoding="utf-8-sig"), "shared/SCLifecycle.lua")
    scan.parse()
    declarations = [index + 4 for index in range(len(scan.words))
                    if scan.words[index:index + 5] == ["Lifecycle", ".", "contracts", "=", "{"]]
    if len(declarations) != 1:
        raise ValueError("expected one Lifecycle.contracts table")
    contracts = {}
    for event, (start, stop) in named_fields(scan, declarations[0]).items():
        if scan.words[start] != "{" or scan.ends[start] != stop - 1:
            raise ValueError(f"{event}: expected an inline contract table")
        fields = named_fields(scan, start)
        kind = lua_string(scan.raw[fields["kind"][0]])
        public = scan.words[fields["public"][0]]
        if kind not in {"notify", "call", "prepare"} or public not in {"true", "false"}:
            raise ValueError(f"{event}: invalid kind or public flag")
        shape = "payload" if public == "true" else "args"
        expected_fields = {"kind", "public", "senders", shape}
        if public == "true" and "additions" in fields:
            expected_fields.add("additions")
        if public == "true" and "audience" in fields:
            expected_fields.add("audience")
        if set(fields) != expected_fields:
            raise ValueError(f"{event}: contract needs {shape} and senders")
        opening, _ = fields[shape]
        field_names = [] if scan.words[opening:opening + 2] == ["{", "}"] else string_list(
            scan, fields[shape], f"{event} {shape}")
        additions = string_list(scan, fields["additions"], f"{event} additions") if "additions" in fields else []
        if set(field_names).intersection(additions) or len(additions) != len(set(additions)):
            raise ValueError(f"{event}: additive fields must be distinct from its base fields")
        if "audience" in fields:
            # An owner-only event names its add-on in a second { owner } table,
            # which routes it and is never delivered.
            if lua_string(scan.raw[fields["audience"][0]]) != "owner" or additions:
                raise ValueError(f"{event}: audience must be \"owner\" and has no additive fields")
            additions = ["owner"]
        senders = string_list(scan, fields["senders"], f"{event} senders")
        contracts[event] = kind, public == "true", field_names, additions, senders
    return contracts


def verify_contracts(sites, contracts, expected):
    by_event = defaultdict(list)
    for site in sites:
        if site.event not in contracts:
            raise ValueError(f"{site.file}:{site.line} undeclared lifecycle event {site.event!r}")
        by_event[site.event].append(site)
    if contracts.keys() != by_event.keys():
        raise ValueError(f"unused lifecycle events: {sorted(contracts.keys() - by_event.keys())}")

    for event, (kind, public, shape, additions, senders) in contracts.items():
        calls = by_event[event]
        notifications = [site for site in calls if site.method in {"call", "notify", "prepare"}]
        for site in notifications:
            if site.method != kind:
                raise ValueError(f"{site.file}:{site.line} {event!r} is {kind}, not {site.method}")
        if kind == "call" and sum(site.method == "on" for site in calls) != 1:
            raise ValueError(f"{event!r} requires exactly one call listener")
        if public:
            if kind != "notify" or len(notifications) != 1:
                raise ValueError(f"{event!r} requires exactly one public notify sender")
            binds = [(site.method, site.file, site.arguments) for site in calls
                     if site.method in {"on", "off"}]
            expected_binds = [(method, "client/SCApiEvents.lua", "api") for method in ("off", "on")]
            if sorted(binds) != expected_binds:
                raise ValueError(f"{event!r} requires one API listener and matching detach")
            sender = notifications[0]
            expected_payload = (tuple(shape),)
            if additions:
                expected_payload += (tuple(additions),)
            if sender.fields != expected_payload:
                raise ValueError(f"{sender.file}:{sender.line} mismatched public payload for {event!r}")
            if not any(site.method == "has" and site.file == sender.file and site.owner == sender.owner
                       for site in calls):
                raise ValueError(f"{sender.file}:{sender.line} missing public listener check for {event!r}")
        owners = {f"{Path(site.file).stem}.{site.owner}" for site in notifications}
        if set(senders) != owners or len(senders) != len(owners):
            raise ValueError(f"{event!r} sender list differs: {sorted(owners)}")

    # The W0 locations are historical. Ignore line-number movement here, but
    # compare each internal call's role and exact ordered argument expressions.
    def internal_row(row):
        return (*row[:2], row[2].rsplit(":", 1)[0], *row[3:])

    def source_position(row):
        file, line = row[2].rsplit(":", 1)
        return file, int(line), row[0], row[1]

    original = [internal_row(row) for row in sorted(expected[1:], key=source_position)]
    save_seams = {"persistence-after-save": "notifySaved",
                  "persistence-after-restore": "notifyRestored"}
    for event, sender in save_seams.items():
        observed = sorted((site.method, site.file, site.owner, site.arguments) for site in by_event[event])
        expected_seam = [
            ("has", "client/SCPersistence.lua", sender, ""),
            ("notify", "client/SCPersistence.lua", sender, ""),
            ("on", "client/SCApiSave.lua", "bind", "api-save"),
        ]
        if observed != expected_seam:
            raise ValueError(f"{event!r} add-on save seam differs: {observed}")
    current_sites = [site.row() for site in sites if not contracts[site.event][1] and site.event not in save_seams]
    current = [internal_row(row) for row in sorted(current_sites, key=source_position)]
    if original != current:
        print_mismatch(original, current)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua-root", type=Path, default=LUA_ROOT)
    parser.add_argument("--overlay", type=Path)
    parser.add_argument("--inventory", type=Path, default=INVENTORY)
    parser.add_argument("--inventory-report", type=Path)
    args = parser.parse_args()
    sites = sorted(find_sites(args.lua_root, args.overlay))
    rows = [site.row() for site in sites]
    contract_path = (args.overlay or args.lua_root) / "shared/SCLifecycle.lua"
    if args.inventory_report:
        with args.inventory_report.open("w", encoding="utf-8", newline="") as target:
            writer = csv.writer(target, delimiter="\t", lineterminator="\n")
            writer.writerow(HEADER)
            writer.writerows(rows)
    else:
        with args.inventory.open(encoding="utf-8", newline="") as baseline:
            expected = [tuple(row) for row in csv.reader(baseline, delimiter="\t")]
        if contract_path.exists() and "Lifecycle.contracts" in contract_path.read_text(encoding="utf-8-sig"):
            verify_contracts(sites, declared_contracts(contract_path), expected)
        elif expected != [HEADER, *rows]:
            print_mismatch(expected, [HEADER, *rows])
    print(f"LIFECYCLE_INVENTORY_PASS events={len({row[0] for row in rows})} sites={len(rows)}")


if __name__ == "__main__":
    try:
        main()
    except ValueError as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
