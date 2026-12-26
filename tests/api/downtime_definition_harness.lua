-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local API, Host = SC.API, SC.ApiHost
local checks = 0
local function check(value, description)
    checks = checks + 1
    assert(value, description)
end

function require() return true end
check(Host.preview("1.4"), "the preview opens 1.4 before any add-on")
local author = assert(API.addon({ id = ".camp.habits", name = "Fixture", version = "1", api = "1.0" }))
local faulty = assert(API.addon({ id = "faulty.candidate", name = "Faulty Fixture", version = "1", api = "1.0" }))
local function definition(name, place, pose)
    return {
        name = name, label = "Fixture activity", family = "habits", place = place, pose = pose,
        durationMs = 90000, cooldownMs = 900000, candidate = function() return true end,
    }
end

local allowed = {
    bed = {},
    floor = { work_hands = true, search = true, read = true },
    point = { work_hands = true, search = true, read = true, kneel = true, look_around = true },
    seat = { work_hands = true, search = true, read = true },
}
for _, place in ipairs({ "bed", "floor", "point", "seat" }) do
    for _, pose in ipairs({ "work_hands", "search", "read", "kneel", "look_around" }) do
        local spec = definition(place .. "-" .. pose, place, pose)
        local accepted, why = author.downtime.define(spec)
        if allowed[place][pose] then
            check(accepted == true, "verified pairing accepted: " .. place .. "/" .. pose)
        else
            check(accepted == false and why == "pose_unavailable",
                "unsupported pairing refused: " .. place .. "/" .. pose)
        end
    end
end

local function rejects(field, value, expected)
    local spec = definition("invalid", "seat", "work_hands")
    spec[field] = value
    local accepted, reason = author.downtime.define(spec)
    check(accepted == false and reason == expected, "invalid definition field: " .. field)
end
rejects("name", "-first", "downtime_name_invalid")
rejects("name", string.rep("a", 48), "downtime_name_invalid")
rejects("label", string.rep("a", 49), "downtime_definition_invalid")
rejects("label", "two\nlines", "downtime_definition_invalid")
rejects("label", string.rep(string.char(233), 25), "downtime_definition_invalid")
rejects("family", "invented", "downtime_family_invalid")
rejects("place", "table", "downtime_definition_invalid")
rejects("pose", "stretch", "pose_not_found")
rejects("durationMs", 0, "downtime_definition_invalid")
rejects("durationMs", 1.5, "downtime_definition_invalid")
rejects("durationMs", math.huge, "downtime_definition_invalid")
rejects("durationMs", 1200001, "downtime_definition_invalid")
rejects("cooldownMs", -1, "downtime_definition_invalid")
rejects("candidate", nil, "downtime_definition_invalid")
rejects("finish", true, "downtime_definition_invalid")
rejects("unknownField", true, "downtime_definition_invalid")

-- priority is API 1.4 (0.27.477): three words, normal without the field.
rejects("priority", "high", "downtime_definition_invalid")
local newer = assert(API.addon({ id = "newer.habits", name = "Newer", version = "1", api = "1.4" }))
for _, priority in ipairs({ "low", "normal", "high" }) do
    local spec = definition("priority-" .. priority, "seat", "work_hands")
    spec.priority = priority
    check(newer.downtime.define(spec) == true, "priority accepted: " .. priority)
end
check(newer.downtime.define(definition("priority-none", "seat", "work_hands")) == true, "priority may be left out")
for _, priority in ipairs({ "urgent", "High", "", 39, 0, true, false, {} }) do
    local spec = definition("priority-bad", "seat", "work_hands")
    spec.priority = priority
    local accepted, reason, field = newer.downtime.define(spec)
    check(accepted == false and reason == "downtime_definition_invalid" and field == "priority",
        "priority refused: " .. tostring(priority))
end
local strange = definition("priority-extra", "seat", "work_hands")
strange.priority, strange.score = "low", 90
local accepted, _, field = newer.downtime.define(strange)
check(accepted == false and field == "score", "only the fields the API has")

local longest = definition("duration-boundary", "seat", "work_hands")
longest.durationMs = 1200000
check(author.downtime.define(longest) == true, "20-minute downtime duration is allowed")

local companionId, candidateCalls = "sc-api-downtime", 0
local returned, snapshots, finishes = true, {}, {}
local whittling = definition("seat-whittling", "seat", "work_hands")
whittling.label = "Fixture seat"
whittling.cooldownMs = 0
whittling.candidate = function(id, camp)
    candidateCalls = candidateCalls + 1
    check(id == companionId and camp.id == "base:19" and camp.center.x == 21,
        "candidate gets only a companion ID and a fresh camp snapshot")
    snapshots[#snapshots + 1] = camp
    camp.center.x = -1
    return returned
end
whittling.finish = function(id, outcome)
    finishes[#finishes + 1] = { id = id, outcome = outcome }
end
check(author.downtime.define(whittling) == true, "a valid definition accepts no cooldown")
local duplicate, duplicateReason = author.downtime.define(whittling)
check(duplicate == false and duplicateReason == "downtime_name_taken", "same add-on cannot replace a downtime ID")
whittling.label, whittling.durationMs, whittling.finish = "changed", 1, nil

local selectedPoint = { x = 21.5, y = 23, z = 1 }
local walking = definition("point-watch", "point", "look_around")
walking.candidate = function() return selectedPoint end
assert(author.downtime.define(walking))

local thrown = 0
local fault = definition("fault", "floor", "read")
fault.candidate = function()
    thrown = thrown + 1
    error("fixture candidate failure")
end
assert(faulty.downtime.define(fault))

local templates, installed, bindings = {}, nil, 0
Host.bindDowntime({
    defineAddon = function(template)
        check(templates[template.kind] == nil, "the trusted controller sees no duplicate")
        templates[template.kind] = template
        bindings = bindings + 1
        return true
    end,
})
local campAvailable = true
Host.views.bindCamp(function()
    if not campAvailable then return nil end
    return {
        id = "base:19", active = true, center = { x = 21, y = 23, z = 1 },
        areas = {}, residents = {}, outdoorWorkAllowed = true,
    }
end)
Host.startRuntime({
    lowestStockPriority = function() return 8 end,
    register = function(name, _, priority, callback, options)
        check(name == "api.events" and priority == 7 and options.addon,
            "a finish uses only the existing add-on event scheduler")
        installed = callback
        return true
    end,
    unregister = function(name)
        check(name == "api.events", "a drained finish unregisters its event task")
        installed = nil
        return true
    end,
})
check(bindings == 0 and installed == nil, "collection has no controller or scheduler side effects")
assert(Host.seal())
local accepted, reason = author.downtime.define(definition("late", "seat", "work_hands"))
check(accepted == false and reason == "api_sealed", "downtime registration closes at ordinary API seal")
check(candidateCalls == 0 and thrown == 0 and installed == nil,
    "binding neither runs candidates nor creates an independent scheduler")

check(templates[".camp.habits:invalid"] == nil, "refused definitions never reached the downtime controller")
check(templates[".camp.habits:duration-boundary"].durationMs == 1200000, "binding preserves the maximum duration")
local seat = assert(templates[".camp.habits:seat-whittling"])
check(seat.label == "Fixture seat" and seat.family == "habits" and seat.place == "seat" and seat.pose == "work_hands"
    and seat.durationMs == 90000 and seat.cooldownMs == 0 and type(seat.finish) == "function",
    "binding gives the exact copied spec and namespaced kind to the trusted controller")
local point = assert(templates[".camp.habits:point-watch"])
check(point.finish == nil, "a missing finish makes no deferred callback")
SC.State = { active = false }
check(seat.candidate(companionId) == false and candidateCalls == 0, "inactive handles do not evaluate")
SC.State.active = true
campAvailable = false
check(seat.candidate(companionId) == false and candidateCalls == 0, "no camp leaves the activity unoffered")
campAvailable = true
check(seat.candidate({ id = companionId }) == false and candidateCalls == 0, "live rows cannot reach a candidate")
check(seat.candidate(companionId) == true, "exact true offers a seat")
returned = { x = 21, y = 23, z = 1 }
check(seat.candidate(companionId) == false and snapshots[1] ~= snapshots[2],
    "a non-point candidate requires exact true and cannot reuse mutated facts")

local first = point.candidate(companionId)
check(first and first ~= selectedPoint and first.x == 21.5, "a precise plain point crosses the guard by copy")
first.x = 99
check(point.candidate(companionId).x == 21.5 and selectedPoint.x == 21.5,
    "changing a chosen point does not mutate the add-on's result")
for _, invalid in ipairs({ true, { x = 21, y = math.huge, z = 1 }, { x = 21, y = 23, z = 1, other = 4 },
    setmetatable({ x = 21, y = 23, z = 1 }, {}) }) do
    selectedPoint = invalid
    check(point.candidate(companionId) == false, "point candidates reject nonfinite or nonplain results")
end

local broken = assert(templates["faulty.candidate:fault"])
for _ = 1, 6 do
    check(broken.candidate(companionId) == false, "candidate errors cannot offer an activity")
end
local byId = {}
for _, record in ipairs(Host.ordered()) do byId[record.id] = record end
check(thrown == 5 and Host.disabledReason(byId["faulty.candidate"], "downtime") == "callback_errors"
    and Host.disabledReason(byId["faulty.candidate"], "events") == nil,
    "only five candidate errors run and only the downtime surface is disabled")
local summary = {}
Host.appendSupportSummary(summary)
local report = table.concat(summary, "\n")
check(string.find(report, "API work .camp.habits: 0 jobs, 14 activities, plan 0.000 ms/game minute", 1, true)
    and string.find(report, "bound, downtime disabled (callback_errors)", 1, true),
    "support reports bound activities and disabled downtime")

check(seat.finish(companionId, "completed") == true and installed and #finishes == 0,
    "the trusted finish is deferred through the private event queue")
check(seat.finish(companionId, "cancelled") == true and seat.finish(companionId, "failed") == true,
    "all three terminal outcomes queue")
check(seat.finish(companionId, "blocked") == false, "unsupported outcomes cannot escape the adapter")
installed(0, 5)
check(#finishes == 3 and finishes[1].id == companionId and finishes[1].outcome == "completed"
    and finishes[2].outcome == "cancelled" and finishes[3].outcome == "failed" and installed == nil,
    "background finishes preserve ID, outcome and causal order")

SC_TEST_REPORT = "API_DOWNTIME_DEFINITION_PASS checks=" .. checks
