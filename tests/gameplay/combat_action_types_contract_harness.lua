-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Types = assert(SC.CombatActionTypes)
local expected = {
    approach = { footwork = true, drawFirst = true, guardMove = "combat_approach" },
    backstep = { footwork = true, guardMove = "backstep" },
    escape = { withdraw = true },
    hold_range = { drawFirst = true },
    kite = { footwork = true, guardMove = "lateral_kite" },
    melee = { strike = true, drawFirst = true, lane = "melee", offenseReason = "melee",
        alternateOffenseReason = "anticipatory_melee" },
    reload = { drawFirst = true },
    retreat = { withdraw = true },
    shoot = { strike = true, drawFirst = true, lane = "ranged", offenseReason = "shoot" },
    shove = { strike = true, lane = "melee", offenseReason = "shove" },
    stomp = { strike = true, lane = "melee", offenseReason = "stomp" },
    unjam = { drawFirst = true },
}
local fields = { "strike", "footwork", "withdraw", "drawFirst", "lane", "guardMove",
    "offenseReason", "alternateOffenseReason" }
local rangedFocus = { shoot = true, reload = true, unjam = true }
local rangedSpacing = { shoot = true, reload = true, unjam = true, backstep = true, hold_range = true }
local doctrineBonuses = {
    melee = { "weapons_free", 12 }, shoot = { "weapons_free", 12 }, retreat = { "stealth", 20 },
}
local floorRequests = { melee = "attack_melee", stomp = "stomp" }
local function checkTacticalPolicy(id, row)
    assert(row.rangedFocus == (rangedFocus[id] == true), id .. " has wrong ranged focus policy")
    assert(row.rangedSpacing == (rangedSpacing[id] == true), id .. " has wrong ranged spacing policy")
    assert(row.rangedFinishWeight == (id == "shoot" and 0.65 or 0), id .. " has wrong ranged finish weight")
    local bonus = doctrineBonuses[id]
    if bonus then
        local count = 0
        for doctrine, score in pairs(row.doctrineBonus) do
            assert(doctrine == bonus[1] and score == bonus[2], id .. " has wrong doctrine bonus")
            count = count + 1
        end
        assert(count == 1, id .. " has wrong doctrine bonus count")
    else
        assert(row.doctrineBonus == false, id .. " has an unexpected doctrine bonus")
    end
    local floor = row.floorFollowUp
    assert((floor and floor.request or nil) == floorRequests[id], id .. " has wrong floor follow-up")
    assert(type(row.findGroundedLane) == "function" and type(row.delaysSpacing) == "function"
        and type(row.acceptKiteWait) == "function" and type(row.beforeFloorFollowUp) == "function",
        id .. " has an unbound tactical policy")
end

local offense = {}
local count = 0
local bindings, executors = {}, {}
for id, row in Types.entries() do
    local properties = assert(expected[id], "undeclared combat action " .. id)
    assert(row.id == id and Types.byId(id) == row and Types.of({ kind = id }) == row,
        "incorrect action identity for " .. id)
    for field, purpose in pairs(Types.contract) do
        assert(type(purpose) == "string" and purpose ~= "", "missing purpose for " .. field)
        assert(row[field] ~= nil, id .. " is missing " .. field)
    end
    for field in pairs(row) do
        assert(Types.contract[field], id .. " has undeclared field " .. field)
    end
    for _, field in ipairs(fields) do
        assert(row[field] == (properties[field] or false), id .. " has wrong " .. field)
    end
    assert(row.acceptedReason == id, id .. " has wrong default reason")
    assert(row.executeHook == id and type(row.execute) == "function",
        id .. " has no bound executor")
    assert((row.guardFallback and row.guardFallback.id or false) == (properties.footwork and "hold_range" or false),
        id .. " has wrong guard fallback")
    assert(not executors[row.execute], id .. " shares a bound executor")
    executors[row.execute] = true
    checkTacticalPolicy(id, row)
    bindings[row.executeHook] = row.execute
    if properties.offenseReason then offense[properties.offenseReason] = true end
    if properties.alternateOffenseReason then offense[properties.alternateOffenseReason] = true end
    count = count + 1
end
for id in pairs(expected) do
    assert(Types.byId(id), "missing action " .. id)
end
for reason in pairs(offense) do
    assert(Types.offenseReasons[reason] == true, "missing offense reason " .. reason)
end
for reason in pairs(Types.offenseReasons) do
    assert(offense[reason], "unexpected offense reason " .. reason)
end
assert(Types.byId("unrecognized") == nil and Types.of(nil) == nil, "unknown action resolved")
local originalLaneLookup = Types.byId("approach").findGroundedLane
assert(not pcall(Types.bindGroundedLane), "missing grounded-lane lookup accepted")
assert(Types.byId("approach").findGroundedLane == originalLaneLookup,
    "invalid bind upset the grounded-lane lookup")
local oldMelee = bindings.melee
bindings.melee = nil
assert(not pcall(Types.bindExecutors, bindings), "missing executor accepted")
assert(Types.byId("melee").execute == oldMelee, "missing executor replaced a bound handler")
local floorScores = { approach = 66, hold_range = 56 }
local floorHooks = { hold_range = "noFloorBarrier", melee = "weaponFloorBarrier" }
local blockedHooks = {
    approach = "routeBlockedVector",
    backstep = "rejectBlockedVector",
    kite = "rejectBlockedVector",
}
local suppressed = { approach = true, melee = true, shoot = true, shove = true, stomp = true }
local recoilAllowed = { shove = true, stomp = true }
local offerBindings = {}
for id, row in Types.entries() do
    assert(row.floorOfferScore == (floorScores[id] or 112), id .. " has the wrong floor offer score")
    assert(row.floorBarrierHook == (floorHooks[id] or "closedFloorBarrier")
        and type(row.floorBarrier) == "function", id .. " has no valid floor barrier policy")
    assert(row.suppressOnRecovery == (suppressed[id] == true)
        and row.allowDuringRecoil == (recoilAllowed[id] == true), id .. " has the wrong recovery policy")
    local blockedHook = blockedHooks[id]
    assert(row.blockedVectorHook == (blockedHook or false), id .. " has the wrong blocked-vector policy")
    if blockedHook then
        assert(type(row.blockedVector) == "function", id .. " has no blocked-vector handler")
        offerBindings[blockedHook] = row.blockedVector
    else
        assert(row.blockedVector == false, id .. " unexpectedly has a blocked-vector handler")
    end
    offerBindings[row.floorBarrierHook] = row.floorBarrier
end
local savedRoutePolicy = offerBindings.routeBlockedVector
offerBindings.routeBlockedVector = nil
assert(not pcall(Types.bindOfferPolicies, offerBindings), "missing blocked-vector handler accepted")
assert(Types.byId("approach").blockedVector == savedRoutePolicy,
    "incomplete offer bindings replaced an active handler")

print("COMBAT_ACTION_TYPES_CONTRACT_PASS types=" .. count)
