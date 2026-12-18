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
local oldMelee = bindings.melee
bindings.melee = nil
assert(not pcall(Types.bindExecutors, bindings), "missing executor accepted")
assert(Types.byId("melee").execute == oldMelee, "missing executor replaced a bound handler")
print("COMBAT_ACTION_TYPES_CONTRACT_PASS types=" .. count)
