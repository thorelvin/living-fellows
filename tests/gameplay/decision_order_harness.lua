-- SPDX-License-Identifier: MIT
-- Preserve stock ordering and the actual winner when several paths can act.
local SC = LivingFellows
local D, Call = SC.Decision, SC.Call
local fixture = assert(SC_TEST_DECISION_LOOP_FIXTURE)
local probes = assert(SC_TEST_CAPTURED_LOCALS.SCDecision)
local rows = { "section\tindex-or-case\tkind-or-order\tdetails" }
local trace

local function value(item)
    if item == nil then return "-" end
    assert(type(item) == "string" or type(item) == "number" or type(item) == "boolean")
    return tostring(item):gsub("[\r\n\t]", " ")
end

local function joined(values)
    return values and table.concat(values, ",") or "-"
end

local function line(section, first, second, ...)
    local detail = {}
    for index = 1, select("#", ...) do detail[index] = value(select(index, ...)) end
    rows[#rows + 1] = table.concat({ section, value(first), value(second),
        table.concat(detail, " | ") }, "\t")
end

local ids = {}
local drag = {}
for id in pairs(probes.DECISION_KINDS) do ids[#ids + 1] = id end
table.sort(ids)
assert(#ids == 35, "stock decision kind count changed")
for index, id in ipairs(ids) do
    local row = probes.DECISION_KINDS[id]
    local run, interval = assert(row.run), row.interval or {}
    drag[id] = row.keepsDrag == true
    line("kind", index, id, row.tier, drag[id], interval.default, interval.configKey,
        interval.emergency and interval.emergency.default,
        interval.emergency and interval.emergency.configKey,
        row.leave and row.leave.slot)
    row.run = function(...)
        if trace then trace.calls[#trace.calls + 1] = "run:" .. id end
        return run(...)
    end
    if row.leave then
        local leave = row.leave.run
        row.leave.run = function(...)
            if trace then trace.calls[#trace.calls + 1] = "leave:" .. id end
            return leave(...)
        end
    end
end

local offers = probes.CANDIDATE_OFFERS
for index, offer in ipairs(offers) do
    line("offer", index, offer.name, joined(offer.reads), joined(offer.sets))
    local run = offer.run
    offer.run = function(context, entry)
        if trace then trace.offers[#trace.offers + 1] = entry.name end
        return run(context, entry)
    end
end

local steps = probes.decisionPreamble.steps
for index, step in ipairs(steps) do
    line("preamble", index, step.name, step.kind, step.protect, joined(step.writes), step.ownerWrites)
    local run = step.run
    step.run = function(context, entry)
        if trace then trace.steps[#trace.steps + 1] = entry.name end
        local stop, handled, reason = run(context, entry)
        if trace and stop then trace.hold = entry.name end
        return stop, handled, reason
    end
end

for index, owner in ipairs(probes.DECISION_OWNERS) do
    line("owned", index, owner.owner, owner.current, owner.currentKey, owner.label,
        type(owner.poll) == "function", type(owner.hold) == "function")
end
for index, cleanup in ipairs(probes.DECISION_CLEANUPS) do
    line("cleanup", index, cleanup.slot or cleanup.name, cleanup.policy, cleanup.label, cleanup.fallback)
end

local function candidateList(rows)
    local actual = {}
    for _, row in ipairs(rows or {}) do actual[#actual + 1] = row.kind .. ":" .. tostring(row.score) end
    return table.concat(actual, ",")
end

local function interesting(name)
    for _, prefix in ipairs({
        "Production.releaseDrag", "Expedition.update", "Logistics.yieldToWork",
        "FieldWork.cancel", "NativeActions.cancelWork", "Needs.cancel", "Medical.cancel",
        "Driving.", "PickupService.", "VehicleHotwire.", "Vehicle.isStationary",
        "ActionSupervisor.current", "NativeActions.activityStatus", "GameplayUtil.move",
    }) do
        if name:sub(1, #prefix) == prefix then return true end
    end
    return false
end

local function recordCall(c, name, callback)
    c:spy(name, function(...)
        if trace then trace.calls[#trace.calls + 1] = name end
        return callback(...)
    end)
end

local function returns(tuple, first)
    local output = {}
    first = first or 1
    for index = first, tuple.n do output[#output + 1] = value(tuple[index]) end
    return tostring(tuple.n - first + 1) .. ":" .. table.concat(output, ",")
end

local function extensions(c)
    recordCall(c, "Production.releaseDrag", function() return true, "fixture_drag_released" end)
    recordCall(c, "Expedition.updateDeparturePreparation", function() return true, "fixture_departure_delegate" end)
    recordCall(c, "Expedition.updateWood", function() return true, "fixture_wood_delegate" end)
    recordCall(c, "Expedition.updateFishingPreparation", function() return true, "fixture_fishing_preparation_delegate" end)
    recordCall(c, "Expedition.updateTrapLine", function() return true, "fixture_trap_line_delegate" end)
    recordCall(c, "Expedition.updateFuel", function() return true, "fixture_fuel_delegate" end)
    recordCall(c, "Expedition.updateForage", function() return true, "fixture_forage_delegate" end)
    -- These callbacks also record in fixture.calls. The raw owner/trigger trace
    -- above is separate and keeps call order before and after the selected run.
    c:set("Fishing.update", true, "fixture_fishing_delegate")
end

local function beat(name, prepare, before)
    local c = before or fixture()
    if prepare then prepare(c) end
    trace = { offers = {}, steps = {}, calls = {} }
    local tuple = c:beat(name)
    local observation = trace
    trace = nil
    local significant = {}
    for _, name in ipairs(c.calls) do
        if interesting(name) then significant[#significant + 1] = name end
    end
    line("beat", name, observation.hold or "delegate", returns(tuple, 2),
        c.state.current, c.state.currentKey, c.state.intent, c.state.lastHandledAt,
        joined(observation.steps), joined(observation.offers), joined(observation.calls),
        joined(significant))
    return c
end

local function request(c, name)
    c:set("Expedition." .. name, { mode = "field", targetId = name })
end

local function tie(name, left, right, prepare)
    local c = fixture()
    extensions(c)
    prepare(c)
    trace = { offers = {}, steps = {}, calls = {} }
    local candidates = D._evaluateForTests(c.actor, c.player, c.snapshot, c.commands,
        c.assessment, c.needs, c.state, c.current)
    local scores = {}
    for _, row in ipairs(candidates) do scores[row.kind] = row.score end
    assert(scores[left] and scores[left] == scores[right], "expected a real scoring tie for " .. name)
    local chosen = assert(D._selectWithHysteresisForTests(c.state, candidates, c.current))
    local tuple = Call.pack(D._delegateForTests(chosen, c.actor, c.player, c.runtime,
        c.commands, c.snapshot, c.state, c.assessment))
    line("tie", name, chosen.kind, scores[left], left, right, candidateList(c.offers),
        candidateList(c.candidates), joined(trace.offers), joined(trace.calls), returns(tuple))
    trace = nil
end

tie("wood-and-departure", "departure_preparation", "wood", function(c)
    request(c, "woodRequestFor")
    request(c, "departurePreparationFor")
end)
tie("fishing-and-wood-preparation", "fishing_preparation", "wood_preparation", function(c)
    request(c, "woodPreparationFor")
    request(c, "fishingPreparationFor")
end)
tie("fishing-and-trap-line-with-fuel", "expedition_trap_line", "fishing", function(c)
    request(c, "fishingRequestFor")
    request(c, "trapLineRequestFor")
    request(c, "fuelRequestFor")
    request(c, "departurePreparationFor")
end)
tie("base-work-and-forage", "base_work", "expedition_forage", function(c)
    c.commands.order = "base_duty"
    c:set("Production.settlementFor", true)
    request(c, "forageRequestFor")
end)

beat("ordinary-follow", extensions)
beat("climb-before-pickup", function(c)
    c.actor.climb = true
    c:set("PickupService.step", true, "fixture_pickup")
end)
beat("driving-before-pickup-and-hotwire", function(c)
    c:set("Driving.isDriving", true)
    c:set("PickupService.step", true, "fixture_pickup")
    c:set("VehicleHotwire.active", true)
end)
beat("pickup-before-hotwire", function(c)
    c:set("PickupService.step", true, "fixture_pickup")
    c:set("VehicleHotwire.active", true)
end)

local manual = beat("owned-control-before-vehicle-exit", function(c)
    c.actor.vehicle = { getSqlId = function() return 12 end }
    c:set("ActionSupervisor.current", { owner = "player_control", action = "guide", phase = "active" })
end)
manual.current = manual.current + 100
beat("vehicle-exit-after-control-releases", function(c)
    c:set("ActionSupervisor.current")
end, manual)

beat("pacing-yields-to-vehicle-exit", function(c)
    c.actor.vehicle = { getSqlId = function() return 12 end }
    c:set("NativeActions.pacingStatus", true, {
        commandSerial = 1, interruptForFollow = false, stopped = true,
    })
end)
beat("pacing-owns-the-beat-outside-vehicle", function(c)
    c:set("NativeActions.pacingStatus", true, {
        commandSerial = 1, interruptForFollow = false, stopped = true,
    })
end)
beat("departure-before-car-boarding", function(c)
    c:set("ExpeditionCar.boardingOrderFor", {})
    c:set("Expedition.departurePreparationFor", { id = "loadout" })
    c:set("Expedition.updateDeparturePreparation", true, "packing")
    c:set("BaseWork.cancel", false, "pending_work")
end)

for _, outcome in ipairs({ "accepted", "refused" }) do
    beat("field-leave-" .. outcome .. "-before-work", function(c)
        c:contact(true)
        c.state.current, c.state.currentKey = "field_work", "field_work"
        c.state.workAction = { kind = "cut" }
        recordCall(c, "FieldWork.interrupt", function()
            trace.calls[#trace.calls + 1] = "FieldWork.interrupt:" .. outcome
            return outcome == "accepted", "fixture_field_leave"
        end)
    end)
end

SC_TEST_DECISION_LOOP_RESTORE()
for index, row in ipairs(rows) do rows[index] = row:gsub("[ \t]+$", "") end
SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "O0_DECISION_ORDER_PASS rows=" .. tostring(#rows)
    .. " kinds=" .. #ids .. " offers=" .. #offers .. " preamble=" .. #steps
