"""Prepare the cleared-arena live probe and an optional counter-only package copy."""

import argparse
import re
import shutil
from pathlib import Path


def insert(text, anchor, extra):
    if text.count(anchor) != 1:
        raise ValueError(f"Expected one probe or topology insertion point for {anchor!r}")
    return text.replace(anchor, anchor + "\n" + extra)


def insert_hook(text, function_name, hook):
    pattern = rf"(?m)^(?:local )?function {re.escape(function_name)}[(].*[)]$"
    found = re.search(pattern, text)
    if found is None:
        raise ValueError(f"Missing counter seam {function_name!r}")
    return insert(text, found[0], hook)


def instrument_topology(package):
    """Observe actual classification calls and outer batches in the copied package."""
    topology = package / "42/media/lua/client/SCTopology.lua"
    lua = topology.read_text(encoding="utf-8")
    hooks = "LF_COMBAT_CPU_COUNTERS"
    lua = insert(lua, "    readBatch = batch", f"    if {hooks} then {hooks}.openedBatch(batch) end")
    lua = insert(
        lua, "    Topology.lastBatch = { classifications = batch.count, hits = batch.hits }",
        f"    if {hooks} then {hooks}.closedBatch(batch) end",
    )
    lua = insert(
        lua, "local function classifyEdge(actor, fromSquare, toSquare, options)",
        f"    if {hooks} then {hooks}.edge(actor, fromSquare, toSquare, options) end",
    )
    lua = insert(lua, "function Topology.barrierBetween(fromSquare, toSquare)",
                 f"    if {hooks} then {hooks}.barrier(fromSquare, toSquare) end")
    lua = insert_hook(lua, "Topology.strikeBarrier",
                 f"    if {hooks} then {hooks}.strike() end")
    topology.write_text(lua, encoding="utf-8")
    senses = package / "42/media/lua/client/SCSenses.lua"
    lua = senses.read_text(encoding="utf-8")
    lua = insert(lua, "        discovered, threatLimit, immediateRadiusSq, current, combatTarget)",
                 f"    if {hooks} then {hooks}.beginVisual() end")
    lua = insert_hook(lua, "protectedEdgeBetween",
                 f"    if {hooks} then {hooks}.protectedEdge() end")
    lua = insert(lua, "    result.visualChecks, result.visualDeferred = checks, deferred",
                 f"    if {hooks} then {hooks}.endVisual(checks, deferred) end")
    senses.write_text(lua, encoding="utf-8")


CENSUS = r'''
local function logFurnitureCensus()
    local actor = s.residents[1].actor
    local x, y, z = U.position(actor)
    local checked, loaded, total, floor, vegetation = 0, 0, 0, 0, 0
    local room = select(1, U.call(U.squareOf(actor), "getRoom"))
    local radius = math.floor(tonumber(U.config("downtimeFurnitureRadius")) or 8)
    local budget = math.floor(tonumber(U.config("downtimeFurnitureSquareBudget")) or 200)
    for distance = 0, radius do
        for dx = -distance, distance do
            for dy = -distance, distance do
                if math.max(math.abs(dx), math.abs(dy)) == distance then
                    checked = checked + 1
                    local square = U.gridSquare(x + dx, y + dy, z)
                    local squareRoom, checkedRoom = U.call(square, "getRoom")
                    if checkedRoom and room == squareRoom then
                        loaded = loaded + 1
                        local floorObject = select(1, U.call(square, "getFloor"))
                        U.squareObjects(square, function(object)
                            total = total + 1
                            local sprite = select(1, U.call(object, "getSprite"))
                            local name = select(1, U.call(sprite, "getName"))
                            if object == floorObject then
                                floor = floor + 1
                            elseif type(name) == "string" and string.find(name, "vegetation", 1, true) == 1 then
                                vegetation = vegetation + 1
                            end
                            return true
                        end, 32)
                    end
                    if checked >= budget then
                        note(string.format("furniture_census squares=%d same_room=%d objects=%d floor=%d vegetation=%d other=%d",
                            checked, loaded, total, floor, vegetation, total - floor - vegetation))
                        return
                    end
                end
            end
        end
    end
end
'''


def prepare_probe(path, release, counters, hold_reanimation):
    probe = path.read_text(encoding="utf-8")
    match = r'SC\.Identity\.release == "\d+\.\d+\.\d+"'
    probe, replaced = re.subn(match, f'SC.Identity.release == "{release}"', probe)
    if replaced != 1:
        raise ValueError("The probe must verify one Living Fellows release")
    probe = probe.replace("local function tick(now)", CENSUS + "\nlocal function tick(now)", 1)
    probe = probe.replace(
        "            beginWindow(s.plan)",
        "            if not s.plan.combat then logFurnitureCensus() end\n            beginWindow(s.plan)", 1,
    )
    if hold_reanimation:
        probe = insert(probe, "            configureFixture()", """
            local option = assert(getSandboxOptions():getOptionByName("ZombieLore.Reanimate"))
            local previous = option:getValue()
            option:setValue(5)
            assert(option:getValue() == 5, "native reanimation delay was refused")
            note("sandbox_reanimation previous=" .. previous .. " test_value=" .. option:getValue())
""".rstrip())
    if counters:
        # A companion can reanimate into an extra zombie late in the full wave.
        # Record independent shorter counter samples and keep full FPS runs separate.
        probe = probe.replace("local COMBAT_LIMIT_MS = 30000", "local COMBAT_LIMIT_MS = 15000", 1)
        probe = probe.replace("30_second_window_complete", "15_second_window_complete", 1)
        helper = Path(__file__).with_name("combat_cpu_counters.lua").read_text(encoding="utf-8")
        probe = helper + "\n\n" + probe
        hooks = "LF_COMBAT_CPU_COUNTERS"
        probe = insert(probe, "    wrapMetrics()", f"    {hooks}.install(SC)")
        probe = insert(probe, "            beginWindow(s.plan)",
                       f"            if s.plan.combat then {hooks}.start() end")
        probe = insert(probe, "    local engaged, attackers, injured = 0, 0, 0",
                       f"    local combatCounters, visualCounters = {hooks}.stop()")
        probe = insert(probe, '    write("wave-summary.txt", line)',
                       '    write("combat-counters.csv", combatCounters)\n    write("visual-counters.csv", visualCounters)')
    return probe


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--release", required=True)
    parser.add_argument("--package", type=Path, required=True)
    parser.add_argument("--probe", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--counters", action="store_true")
    parser.add_argument("--hold-reanimation", action="store_true",
                        help="Delay corpse reanimation beyond the timed wave in the cloned save")
    args = parser.parse_args()

    source = args.package.resolve(strict=True)
    output = args.output.resolve()
    if output.is_relative_to(source):
        parser.error("The output must stay outside the regular package")
    probe = prepare_probe(args.probe, args.release, args.counters, args.hold_reanimation)
    output.mkdir(parents=True, exist_ok=False)
    if args.counters:
        package = output / "package"
        shutil.copytree(source, package)
        instrument_topology(package)
    else:
        package = source
    (output / "probe.lua").write_text(probe, encoding="utf-8")
    print(package)


if __name__ == "__main__":
    main()