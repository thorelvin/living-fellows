-- SPDX-License-Identifier: MIT
LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Types = {}
SC.CombatActionTypes = Types

Types.contract = {
    id = "Stable identifier stored on an offer.",
    strike = "Checks that the contact is alive and the strike lane is clear.",
    footwork = "Uses fixed-post movement if the companion is guarding a post.",
    withdraw = "Shares retreat ownership and movement.",
    drawFirst = "Can draw the selected weapon before dispatch.",
    lane = "Lane geometry family used for a strike.",
    guardMove = "Movement request used by the guard post.",
    guardFallback = "Bound hold type used when guard footwork stays at its post.",
    executeHook = "Name of the executor supplied by Combat.",
    execute = "Bound executor, or false before Combat loads.",
    acceptedReason = "Default accepted action reason.",
    offenseReason = "Ordinary accepted result that earns offense credit.",
    alternateOffenseReason = "Additional accepted result that earns offense credit.",
}

local rows = {
    approach = {
        id = "approach", strike = false, footwork = true, withdraw = false, drawFirst = true,
        lane = false, guardMove = "combat_approach", guardFallback = "hold_range", executeHook = "approach", execute = false,
        acceptedReason = "approach", offenseReason = false, alternateOffenseReason = false,
    },
    backstep = {
        id = "backstep", strike = false, footwork = true, withdraw = false, drawFirst = false,
        lane = false, guardMove = "backstep", guardFallback = "hold_range", executeHook = "backstep", execute = false,
        acceptedReason = "backstep", offenseReason = false, alternateOffenseReason = false,
    },
    escape = {
        id = "escape", strike = false, footwork = false, withdraw = true, drawFirst = false,
        lane = false, guardMove = false, guardFallback = false, executeHook = "escape", execute = false,
        acceptedReason = "escape", offenseReason = false, alternateOffenseReason = false,
    },
    hold_range = {
        id = "hold_range", strike = false, footwork = false, withdraw = false, drawFirst = true,
        lane = false, guardMove = false, guardFallback = false, executeHook = "hold_range", execute = false,
        acceptedReason = "hold_range", offenseReason = false, alternateOffenseReason = false,
    },
    kite = {
        id = "kite", strike = false, footwork = true, withdraw = false, drawFirst = false,
        lane = false, guardMove = "lateral_kite", guardFallback = "hold_range", executeHook = "kite", execute = false,
        acceptedReason = "kite", offenseReason = false, alternateOffenseReason = false,
    },
    melee = {
        id = "melee", strike = true, footwork = false, withdraw = false, drawFirst = true,
        lane = "melee", guardMove = false, guardFallback = false, executeHook = "melee", execute = false,
        acceptedReason = "melee", offenseReason = "melee", alternateOffenseReason = "anticipatory_melee",
    },
    reload = {
        id = "reload", strike = false, footwork = false, withdraw = false, drawFirst = true,
        lane = false, guardMove = false, guardFallback = false, executeHook = "reload", execute = false,
        acceptedReason = "reload", offenseReason = false, alternateOffenseReason = false,
    },
    retreat = {
        id = "retreat", strike = false, footwork = false, withdraw = true, drawFirst = false,
        lane = false, guardMove = false, guardFallback = false, executeHook = "retreat", execute = false,
        acceptedReason = "retreat", offenseReason = false, alternateOffenseReason = false,
    },
    shoot = {
        id = "shoot", strike = true, footwork = false, withdraw = false, drawFirst = true,
        lane = "ranged", guardMove = false, guardFallback = false, executeHook = "shoot", execute = false,
        acceptedReason = "shoot", offenseReason = "shoot", alternateOffenseReason = false,
    },
    shove = {
        id = "shove", strike = true, footwork = false, withdraw = false, drawFirst = false,
        lane = "melee", guardMove = false, guardFallback = false, executeHook = "shove", execute = false,
        acceptedReason = "shove", offenseReason = "shove", alternateOffenseReason = false,
    },
    stomp = {
        id = "stomp", strike = true, footwork = false, withdraw = false, drawFirst = false,
        lane = "melee", guardMove = false, guardFallback = false, executeHook = "stomp", execute = false,
        acceptedReason = "stomp", offenseReason = "stomp", alternateOffenseReason = false,
    },
    unjam = {
        id = "unjam", strike = false, footwork = false, withdraw = false, drawFirst = true,
        lane = false, guardMove = false, guardFallback = false, executeHook = "unjam", execute = false,
        acceptedReason = "unjam", offenseReason = false, alternateOffenseReason = false,
    },
}

Types.offenseReasons = {}
for _, row in pairs(rows) do
    if row.guardFallback then
        row.guardFallback = assert(rows[row.guardFallback], row.id .. " has no guard fallback")
    end
    if row.offenseReason then Types.offenseReasons[row.offenseReason] = true end
    if row.alternateOffenseReason then Types.offenseReasons[row.alternateOffenseReason] = true end
end

function Types.byId(id)
    return rows[id]
end

function Types.of(action)
    return action and rows[action.kind] or nil
end

function Types.entries()
    return pairs(rows)
end

function Types.bindExecutors(executors)
    for _, row in pairs(rows) do
        assert(type(executors[row.executeHook]) == "function",
            "Missing combat action executor " .. row.executeHook)
    end
    for _, row in pairs(rows) do
        row.execute = executors[row.executeHook]
    end
end

return Types
