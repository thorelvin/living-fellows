-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Phases = assert(SC.ExpeditionPhases)
local Kinds = assert(SC.ExpeditionKinds)
assert(SC_TEST, "Expedition phase tests require transition checks")

local expected = {
    "outbound", "entering_site", "observing", "searching", "wood_working", "fuel_working", "inbound",
    "awaiting_player", "walking_to_car", "boarding_out", "driving_out", "unloading_site", "returning_to_car",
    "boarding_home", "driving_home", "parking_home", "unloading_home", "boarding_rollback",
    "fallback_unloading", "interrupted_by_load",
}
local fields = { id = true, types = true, pulse = true, next = true, restoreAs = true }
local owners = {
    outbound = true, entering_site = true, observing = true, searching = true, wood_working = true,
    fuel_working = true, route_leg = true, awaiting_player = true, vehicle = true,
}
assert(#Phases.rows == #expected, "Unexpected expedition phase count")
local function reject(scout, nextPhase, message)
    local prior = scout.phase
    local accepted, reason = pcall(Phases.set, scout, nextPhase)
    assert(not accepted and tostring(reason):find(message, 1, true), "Expected " .. message)
    assert(scout.phase == prior, "Rejected transition changed the current phase")
end

local transitions = 0
for index, row in ipairs(Phases.rows) do
    assert(row.id == expected[index] and Phases.byId(row.id) == row, "Expedition phase order changed")
    for field in pairs(fields) do assert(row[field] ~= nil, row.id .. " is missing " .. field) end
    for field in pairs(row) do assert(fields[field], row.id .. " has undeclared field " .. field) end
    assert(owners[row.pulse], row.id .. " has an unknown pulse owner")
    local seen = {}
    for _, kind in ipairs(row.types) do
        assert(Kinds.byId(kind) and not seen[kind], row.id .. " has an invalid trip type " .. kind)
        seen[kind] = true
    end
    assert(#row.types > 0, row.id .. " has no trip types")
    local shouldNormalize = row.id == "wood_working" or row.id == "fuel_working"
    assert(row.restoreAs == (shouldNormalize and "searching" or false), row.id .. " has a changed restore alias")
    local scout = { phase = row.id }
    Phases.set(scout, row.id)
    assert(scout.phase == row.id, "Same-phase write must be allowed")
    seen = {}
    for _, destination in ipairs(row.next) do
        assert(Phases.byId(destination) and destination ~= row.id and not seen[destination],
            row.id .. " has an invalid transition " .. destination)
        seen[destination] = true
        Phases.set(scout, destination)
        assert(scout.phase == destination, row.id .. " did not move to " .. destination)
        Phases.restore(scout, row.id)
        transitions = transitions + 1
    end
    for _, candidate in ipairs(expected) do
        if candidate ~= row.id and not seen[candidate] then
            reject(scout, candidate, "Undeclared expedition phase transition")
        end
    end
end

local function verifyPath(typeId, path)
    local scout = { tripType = Kinds.byId(typeId) }
    for _, nextPhase in ipairs(path) do
        Phases.set(scout, nextPhase)
        assert(scout.phase == nextPhase)
    end
end

verifyPath("scout", { "outbound", "observing", "inbound", "awaiting_player" })
verifyPath("search", { "outbound", "entering_site", "searching", "inbound", "awaiting_player" })
verifyPath("wood", { "outbound", "wood_working", "outbound", "wood_working", "inbound", "awaiting_player" })
verifyPath("fuel", { "walking_to_car", "boarding_out", "driving_out", "unloading_site", "outbound",
    "fuel_working", "returning_to_car", "boarding_home", "driving_out", "unloading_site", "inbound",
    "returning_to_car", "boarding_home", "driving_home", "parking_home", "unloading_home", "awaiting_player" })
verifyPath("home", { "inbound", "walking_to_car", "boarding_home", "driving_home", "parking_home",
    "unloading_home", "inbound", "awaiting_player", "inbound" })
verifyPath("trap_line", { "walking_to_car", "boarding_rollback", "inbound", "awaiting_player" })
-- Losing the return camp abandons the parked car before recording return intent.
verifyPath("trap_line", { "outbound", "searching", "outbound", "inbound" })
-- A streamed-out car can retry boarding after the rollback state loses the car.
verifyPath("trap_line", { "walking_to_car", "boarding_rollback", "boarding_home", "driving_home" })

assert(Phases.byId("home_wait") == nil and Phases.byId("held") == nil
    and Phases.byId("parked_at_site") == nil and Phases.byId("abandoned") == nil,
    "Vehicle-only states leaked into expedition phases")
reject({ phase = "outbound" }, "wandering", "Undeclared expedition phase")
reject({}, "searching", "Undeclared expedition phase transition")
local restored = { phase = "searching" }
Phases.restore(restored, "fuel_working")
assert(restored.phase == "fuel_working", "Restore lost the original Fuel work phase")
Phases.restore(restored, "legacy_unknown_phase")
assert(restored.phase == "legacy_unknown_phase", "Restore changed the accepted raw legacy phase")
Phases.restore(restored, nil)
assert(restored.phase == nil, "Restore changed the accepted nil legacy value")

SC_TEST_REPORT = "EXPEDITION_PHASES_PASS phases=" .. #expected .. " transitions=" .. transitions
