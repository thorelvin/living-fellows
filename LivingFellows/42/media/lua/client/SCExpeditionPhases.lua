-- SPDX-License-Identifier: MIT
-- Outer expedition phases. Vehicle, route and Trap Line work have their own state.
LivingFellows = LivingFellows or {}

local Phases = {}
LivingFellows.ExpeditionPhases = Phases

local all = { "scout", "search", "fishing", "forage", "trap_line", "wood", "fuel", "home" }
local away = { "scout", "search", "fishing", "forage", "trap_line", "wood", "fuel" }
local searches = { "search", "fishing", "forage", "trap_line" }

Phases.rows = {
    { id = "outbound", types = away, pulse = "outbound", restoreAs = false,
        next = { "entering_site", "observing", "searching", "wood_working", "fuel_working",
            "inbound", "awaiting_player", "boarding_out", "boarding_home", "boarding_rollback",
            "returning_to_car", "fallback_unloading" } },
    { id = "entering_site", types = { "scout", "search" }, pulse = "entering_site", restoreAs = false,
        next = { "searching", "inbound", "returning_to_car", "fallback_unloading" } },
    { id = "observing", types = { "scout" }, pulse = "observing", restoreAs = false,
        next = { "inbound", "returning_to_car", "fallback_unloading" } },
    { id = "searching", types = searches, pulse = "searching", restoreAs = false,
        next = { "inbound", "outbound", "returning_to_car", "fallback_unloading" } },
    { id = "wood_working", types = { "wood" }, pulse = "wood_working", restoreAs = "searching",
        next = { "outbound", "inbound", "returning_to_car", "fallback_unloading" } },
    { id = "fuel_working", types = { "fuel" }, pulse = "fuel_working", restoreAs = "searching",
        next = { "inbound", "returning_to_car", "fallback_unloading" } },
    { id = "inbound", types = all, pulse = "route_leg", restoreAs = false,
        next = { "awaiting_player", "walking_to_car", "returning_to_car", "outbound",
            "boarding_home", "parking_home", "fallback_unloading" } },
    { id = "awaiting_player", types = all, pulse = "awaiting_player", restoreAs = false,
        next = { "inbound" } },

    { id = "walking_to_car", types = all, pulse = "vehicle", restoreAs = false,
        next = { "boarding_out", "boarding_home", "boarding_rollback", "inbound", "outbound",
            "awaiting_player", "fallback_unloading" } },
    { id = "boarding_out", types = away, pulse = "vehicle", restoreAs = false,
        next = { "driving_out", "boarding_home", "boarding_rollback",
            "inbound", "outbound", "fallback_unloading" } },
    { id = "driving_out", types = away, pulse = "vehicle", restoreAs = false,
        next = { "unloading_site", "boarding_out", "boarding_home",
            "inbound", "outbound", "fallback_unloading" } },
    { id = "unloading_site", types = away, pulse = "vehicle", restoreAs = false,
        next = { "outbound", "inbound", "boarding_out", "boarding_home", "fallback_unloading" } },
    { id = "returning_to_car", types = away, pulse = "vehicle", restoreAs = false,
        next = { "boarding_home", "boarding_out", "inbound", "outbound", "fallback_unloading" } },
    { id = "boarding_home", types = all, pulse = "vehicle", restoreAs = false,
        next = { "driving_home", "driving_out", "boarding_rollback",
            "inbound", "outbound", "fallback_unloading" } },
    { id = "driving_home", types = all, pulse = "vehicle", restoreAs = false,
        next = { "parking_home", "unloading_home", "boarding_home", "inbound", "fallback_unloading" } },
    { id = "parking_home", types = all, pulse = "vehicle", restoreAs = false,
        next = { "unloading_home", "driving_home", "boarding_home", "inbound", "fallback_unloading" } },
    { id = "unloading_home", types = all, pulse = "vehicle", restoreAs = false,
        next = { "awaiting_player", "inbound", "boarding_home", "fallback_unloading" } },
    { id = "boarding_rollback", types = all, pulse = "vehicle", restoreAs = false,
        next = { "inbound", "outbound", "boarding_out", "boarding_home", "fallback_unloading" } },
    { id = "fallback_unloading", types = all, pulse = "vehicle", restoreAs = false,
        next = { "inbound", "outbound", "boarding_out", "boarding_home" } },
    { id = "interrupted_by_load", types = all, pulse = "vehicle", restoreAs = false,
        next = { "boarding_out", "boarding_home", "returning_to_car",
            "inbound", "outbound", "fallback_unloading" } },
}

local byId = {}
local transitions = {}
for _, row in ipairs(Phases.rows) do
    byId[row.id] = row
    local allowed = {}
    for _, destination in ipairs(row.next) do allowed[destination] = true end
    transitions[row.id] = allowed
end

function Phases.byId(id)
    return byId[id]
end

local function assign(scout, id)
    scout.phase = id
end

local initial = { outbound = true, inbound = true, walking_to_car = true }
local function checkedSet(scout, id)
    if not byId[id] then error("Undeclared expedition phase: " .. tostring(id), 2) end
    local previous = scout.phase
    local allowed = previous == nil and initial or transitions[previous]
    if previous ~= id and (not allowed or not allowed[id]) then
        error("Undeclared expedition phase transition: " .. tostring(previous) .. " -> " .. id, 2)
    end
    assign(scout, id)
end

Phases.set = SC_TEST and checkedSet or assign

-- Save validators can stage a walking descriptor and reapply a saved car phase.
-- Keep that boundary's existing acceptance and remapping rules.
Phases.restore = assign

return Phases
