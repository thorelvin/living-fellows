-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Kinds = assert(SC.ExpeditionKinds)
local expected = {
    { "scout", false }, { "search", false }, { "fishing", "Fishing" },
    { "forage", "ForageExpedition" }, { "trap_line", "ExpeditionTrapLine" }, { "wood", "ExpeditionWood" },
    { "fuel", "ExpeditionFuel" }, { "home", "HomeTrip" },
}
assert(#Kinds.rows == #expected, "every expedition trip type needs a definition")
local planner, maps, reports, deliveries = {}, {}, {}, {}
local floorCargo = { search = true, fishing = true, forage = true, home = true }
local priorities = { arrival = {}, radio = {}, loss = {}, recovery = {} }
local function checkRank(group, rank, id)
    assert(type(rank) == "number" and not priorities[group][rank], id .. " has an invalid " .. group .. " rank")
    priorities[group][rank] = id
end
local function checkFunctions(policy, names, id)
    for _, name in ipairs(names) do
        local hook = policy[name]
        assert(hook == nil or hook == false or type(hook) == "function", id .. " has an invalid " .. name .. " hook")
    end
end
for index, row in ipairs(Kinds.rows) do
    assert(row.id == expected[index][1], "trip type order or identity changed")
    assert(Kinds.byId(row.id) == row, row.id .. " has no identity lookup")
    for field in pairs(Kinds.contract) do
        assert(row[field] ~= nil, row.id .. " is missing contract field " .. field)
    end
    for field in pairs(row) do
        assert(Kinds.contract[field], row.id .. " has undeclared field " .. field)
    end
    assert(row.module == expected[index][2], row.id .. " changed feature owner")
    assert(row.integration.floorCargo == (floorCargo[row.id] == true), row.id .. " changed floor cargo policy")
    assert(not row.module or type(SC[row.module]) == "table", row.id .. " feature owner did not load")
    if row.report then
        assert(type(row.report.valid) == "function" and type(row.report.copy) == "function",
            row.id .. " has incomplete progress report hooks")
        for key in pairs(row.report) do
            assert(key == "valid" or key == "copy", row.id .. " has an undeclared report hook")
        end
    else
        assert(row.id == "home", row.id .. " needs progress report hooks")
    end
    assert(row.cancelPending == false or type(row.cancelPending) == "function")
    assert(row.plannedSite == false or type(row.plannedSite) == "function")
    assert(type(row.launch.minimumDistance) == "number")
    if row.save then
        assert(type(row.save.schema) == "number" and type(row.save.restore) == "function")
        assert(row.save.workPhase == false or SC.ExpeditionPhases.byId(row.save.workPhase).restoreAs)
        assert(row.save.export == false or type(row.save.export) == "function")
    end
    assert(row.validatePlan == false or type(row.validatePlan) == "function")
    assert(type(row.debrief.workBlock) == "string" or row.debrief.workBlock == false)
    assert(type(row.debrief.valid) == "function" and type(row.debrief.copy) == "function"
        and type(row.debrief.finish) == "function")
    if row.repeatPlan then
        assert(type(row.repeatPlan.block) == "string" or row.repeatPlan.block == false)
        assert(type(row.repeatPlan.automatic) == "boolean")
        assert(type(row.repeatPlan.copy) == "function" and type(row.repeatPlan.accept) == "function")
    else
        assert(row.id == "home", row.id .. " needs repeat-plan hooks")
    end
    for _, hook in ipairs({ "beforeClock", "trapReturn", "fuelCleanup", "woodCarReturn",
        "woodReturn", "forageReturn", "fuelParked", "woodSafety" }) do
        assert(row.pulse[hook] == false or type(row.pulse[hook]) == "function",
            row.id .. " has an incomplete pulse hook " .. hook)
    end
    if row.pulse.outer then
        local outer = row.pulse.outer
        checkFunctions(outer, { "release", "leaderLoss", "recover", "debrief" }, row.id)
        if outer.leaderLoss then checkRank("loss", outer.leaderLossOrder, row.id) end
        if outer.recover then checkRank("recovery", outer.recoverOrder, row.id) end
    end
    checkFunctions(row.radio, { "send", "report", "recallAtArrival", "pendingReturn", "cargoCounts", "describeScout" }, row.id)
    if row.radio.report then checkRank("radio", row.radio.reportRank, row.id) end
    if row.route then
        checkFunctions(row.route, { "arrive", "retrySite" }, row.id)
        assert(row.route.arrive or row.route.directReturn == true, row.id .. " needs a route entry")
        if row.route.arrive then checkRank("arrival", row.route.order, row.id) end
    end
    if row.view then
        checkFunctions(row.view, { "legacyPreparation", "preparation", "status", "formatProgress" }, row.id)
        assert(not row.view.status or type(row.view.statusField) == "string")
        assert(not row.view.formatProgress or type(row.view.progressField) == "string")
    end
    if row.workSafety then
        checkFunctions(row.workSafety, { "searchCrew", "crew", "suspended" }, row.id)
        assert(not row.workSafety.phase or SC.ExpeditionPhases.byId(row.workSafety.phase))
    end
    if row.departure then
        assert(row.departure.begin == true and type(row.departure.cargoWeight) == "function")
        for _, hook in ipairs({ "pending", "update", "finish", "cargoOverride", "keepItems",
            "prepareCargo", "reopen", "retry" }) do
            assert(row.departure[hook] == false or type(row.departure[hook]) == "function",
                row.id .. " has an incomplete departure hook " .. hook)
        end
        for _, field in ipairs({ "pendingOrder", "finishOrder", "cargoOrder" }) do
            assert(row.departure[field] == false or type(row.departure[field]) == "number")
        end
    else
        assert(row.id == "home", row.id .. " needs departure hooks")
    end
    if row.site then
        for _, hook in ipairs({ "beforeReturn", "settleReturn", "cancelPreparation", "cancelWork", "recordEnd", "started" }) do
            assert(row.site[hook] == false or type(row.site[hook]) == "function",
                row.id .. " has an incomplete site hook " .. hook)
        end
        for _, field in ipairs({ "beforeReturn", "settleReturn" }) do
            local order = row.site[field .. "Order"]
            assert((row.site[field] and type(order) == "number") or (not row.site[field] and order == false),
                row.id .. " has an invalid site return order")
        end
    end
    for _, hook in ipairs({ "create", "cargo", "validate", "updateBeforeReady",
        "updateReady", "updateNoItem", "updateItem" }) do
        assert(row.integration[hook] == false or type(row.integration[hook]) == "function",
            row.id .. " has an incomplete delivery hook " .. hook)
    end
    if row.deliveryKind then
        assert(not deliveries[row.deliveryKind] and Kinds.byDelivery(row.deliveryKind) == row)
        deliveries[row.deliveryKind] = true
    end
    if row.mapTarget then
        assert(not maps[row.mapTarget] and Kinds.byMap(row.mapTarget) == row)
        maps[row.mapTarget] = true
    end
    if row.reportKind then
        assert(not reports[row.reportKind] and Kinds.byReport(row.reportKind) == row)
        reports[row.reportKind] = true
    end
    for _, key in ipairs(row.plannerKinds or {}) do
        assert(not planner[key] and Kinds.byPlanner(key) == row)
        planner[key] = true
    end
end
assert(Kinds.byDelivery(nil) == nil and Kinds.byDelivery("unknown") == nil)
assert(Kinds.byId("trap_line").repeatPlan == Kinds.byId("search").repeatPlan)
assert(Kinds.byId("fuel").integration.create and Kinds.byId("wood").integration.updateItem)
assert(Kinds.byPlanner("trap_set") == Kinds.byPlanner("trap_check"))
assert(Kinds.byReport(nil) == Kinds.byId("search"), "legacy unnamed progress uses Search hooks")
assert(Kinds.byMap("forage") == nil and Kinds.byPlanner("home") == nil
    and Kinds.byReport("home") == nil, "trip lookup must respect its discriminator namespace")

local function validHour(value)
    return type(value) == "number" and value == value and value >= 0 and value < 100000000
end

local function validate(report)
    return Kinds.validProgressReport(report, validHour)
end

assert(validate(nil) and not validate(4))
local report = { at = 12, collected = 16, requested = 8, phase = "outbound", mode = "count" }
assert(validate(report) and not Kinds.copyProgressReport(report).source)
report.collected = 17
assert(not validate(report) and not Kinds.validProgressReport(report, validHour, 17),
    "a bare count cannot extend a saved radio report without a validated pack search")
report.collected = 16
report.kind = "scout"
report.requested = 0
assert(validate(report))
report.kind = "wood"
report.collected, report.requested = 256, 256
assert(validate(report))
report.kind = "legacy_unknown"
assert(not validate(report) and Kinds.copyProgressReport(report).kind == "legacy_unknown",
    "legacy copy retains unknown fields without validating that report")
report = { kind = "trap_line", at = 12, mode = "set", phase = "working", sites = 4 }
assert(validate(report) and Kinds.copyProgressReport(report).source == "radio")
report.sites = 5
assert(not validate(report) and Kinds.copyProgressReport(report).sites == 5,
    "legacy trap copy remains distinct from validation")
report = { kind = "forage", at = 12, phase = "searching", collected = 64, discarded = 5 }
assert(validate(report) and Kinds.copyProgressReport(report).discarded == 5)
report.collected = 65
assert(not validate(report))
report = { kind = "fuel", at = 12, phase = "fuel_working", collected = 1, requested = 2,
    carFuelAdded = 1.5, generatorFuelUsed = 0, carriedLitres = 1, storedLitres = 0, filled = 1, cans = 2 }
assert(validate(report) and Kinds.copyProgressReport(report).carFuelAdded == 1.5)
report.filled = 3
assert(not validate(report) and Kinds.copyProgressReport(report) == nil,
    "Fuel validates before copying")

SC_TEST_REPORT = "EXPEDITION_KINDS_CONTRACT_PASS rows=" .. #Kinds.rows
