-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Activities = assert(SC.DowntimeActivities)

local expected = {
    { family = "rest", kinds = { "sit", "rest_bed", "rest_floor" } },
    { family = "washing", kinds = { "wash_self", "wash_equipment", "wash_bandage", "shower" } },
    { family = "media", kinds = { "tv_watch", "radio_listen", "radio_setup", "computer_use" } },
    { family = "reading_and_writing", kinds = { "read", "write_diary" } },
    { family = "the_dead", kinds = { "study_corpse", "pay_respects" } },
    { family = "chores", kinds = { "repair", "craft_supply", "patch", "clean_base", "tidy_camp",
        "gear_check", "radio_check" } },
    { family = "habits", kinds = { "smoke_break", "drink_break" } },
    { family = "other", kinds = { "leader_check_in", "window_watch", "weather_recovery", "workout",
        "replace_bandage" } },
}

local owners = {
    wash_self = "NativeCareActions", wash_equipment = "NativeCareActions",
    wash_bandage = "BandageWash", shower = "NativeCareActions",
    tv_watch = "TVWatching", radio_listen = "RadioListening", radio_setup = "RadioListening",
    computer_use = "ComputerUse", write_diary = "Diary",
    study_corpse = "DowntimeStudy", pay_respects = "DowntimeRespect", repair = "NativeCareActions",
    craft_supply = "NativeCareActions", patch = "Tailoring", smoke_break = "Habits",
    drink_break = "Habits", weather_recovery = "NativeCareActions", workout = "NativeWorkout",
    replace_bandage = "Medical",
}

local flags = {
    visual = {
        read = true, study_corpse = true, pay_respects = true, write_diary = true, gear_check = true,
        radio_check = true, tidy_camp = true, weather_recovery = true, computer_use = true,
    },
    restPosture = { sit = true, rest_bed = true, rest_floor = true },
    sleepInterruptible = { sit = true, rest_floor = true, read = true, write_diary = true,
        tv_watch = true, radio_listen = true, computer_use = true },
    seatedTask = { read = true, write_diary = true },
}
local projections = {
    visual = assert(Activities.visualActivities),
    restPosture = assert(Activities.restPostures),
    sleepInterruptible = assert(Activities.sleepInterruptible),
}
local cooling = {
    repair = true, computer_use = true, gear_check = true, radio_check = true, tidy_camp = true,
    clean_base = true, weather_recovery = true, window_watch = true, tv_watch = true,
    radio_listen = true, radio_setup = true, leader_check_in = true,
}
local coolingMs = {
    repair = 180000, computer_use = 600000, gear_check = 180000, radio_check = 600000,
    tidy_camp = 600000, clean_base = 45000, weather_recovery = 120000, window_watch = 180000,
    tv_watch = 240000, radio_listen = 360000, radio_setup = 120000, leader_check_in = 720000,
}
local providerOrder = {
    "leader_check_in", "smoke_break", "replace_bandage", "wash_self", "shower",
    "repair", "patch", "read", "craft_supply", "computer_use", "gear_check",
    "radio_check", "tidy_camp", "clean_base", "weather_recovery", "window_watch",
    "tv_watch", "radio_listen", "study_corpse", "pay_respects", "workout", "write_diary",
}
local earlyKinds = {
    rest_bed = "bed", leader_check_in = "requestedLeader",
    smoke_break = "requestedHabit", drink_break = "requestedHabit",
}
local candidateFields = {
    "order", "factory", "gate", "early", "alternatives", "ambientOnly",
    "items", "inventoryCooldown", "cool", "hint", "pending", "setupCooling",
    "seat", "repeatCooldown", "followCooldown",
}
local candidateFieldSet = {}
for _, field in ipairs(candidateFields) do candidateFieldSet[field] = true end

local probes = {
    computer_use = { "downtime_computer_probe", 15000 },
    tidy_camp = { "downtime_tidy_probe", 15000 },
    clean_base = { "downtime_clean_probe", 15000 },
    window_watch = { "downtime_window_probe", 12000 },
    tv_watch = { "downtime_tv_probe", 12000 },
    radio_listen = { "downtime_radio_listen_probe", 12000 },
    radio_setup = { "downtime_radio_listen_probe", 12000 },
}

local function checkProbe(row, expectedProbe)
    if not expectedProbe then
        assert(row.probe == false, row.id .. " has an unexpected cadence")
        return
    end
    assert(type(row.probe) == "table", row.id .. " is missing its cadence")
    assert(row.probe.key == expectedProbe[1] and row.probe.intervalMs == expectedProbe[2],
        row.id .. " changed cadence")
    for field in pairs(row.probe) do
        assert(field == "key" or field == "intervalMs", row.id .. " has an undeclared cadence field " .. field)
    end
end

for _, field in ipairs({ "id", "family", "module", "visual", "restPosture", "sleepInterruptible",
        "seatedTask", "coolingKey", "coolingMs", "probe", "candidate" }) do
    assert(type(Activities.contract[field]) == "string", "missing required contract field " .. field)
end

local effectHooks = {
    beforeFollowExit = true, keepSeat = true, beforeDiary = true, diaryMemento = true,
    beforeFactTime = true, afterFactTime = true, afterFact = true, result = true, afterResult = true,
}
local function checkLifecycle(row)
    for _, name in ipairs({ "prepare", "timing", "begin", "complete", "approach", "pollEarly",
        "pollBeforeNative", "poll", "settleNativeCare", "waitComplete", "fail" }) do
        local callback = row[name]
        assert(callback == false or type(callback) == "function", row.id .. " has an unbound " .. name)
    end
    assert(type(row.prepareOnly) == "boolean" and (not row.prepareOnly or row.prepare), row.id .. " has invalid preparation")
    assert(row.complete and type(row.completeFailure) == "string" or not row.complete and row.completeFailure == false,
        row.id .. " has an invalid completion failure reason")
    if row.completionEffects then
        assert(type(row.completionEffects) == "table", row.id .. " has malformed completion effects")
        for name, effect in pairs(row.completionEffects) do
            if name == "seatPendingField" then
                assert(type(effect) == "table", row.id .. " has malformed pending-seat effects")
            elseif name == "customCooldown" then
                assert(type(effect) == "boolean", row.id .. " has malformed cooldown handling")
            else
                assert(effectHooks[name] and type(effect) == "function", row.id .. " has an unbound completion effect " .. name)
            end
        end
    end
end

local index, seen = 0, {}
for _, group in ipairs(expected) do
    for _, id in ipairs(group.kinds) do
        index = index + 1
        local row = Activities.rows[index]
        assert(row and row.id == id and row.family == group.family, "changed order, ID or family for " .. id)
        assert(not seen[id], "duplicate activity " .. id)
        seen[id] = true
        assert(Activities.of({ kind = id }) == row, id .. " has no identity lookup")
        for field in pairs(Activities.contract) do
            assert(row[field] ~= nil, id .. " is missing contract field " .. field)
        end
        for field in pairs(row) do
            assert(Activities.contract[field], id .. " has an undeclared field " .. field)
        end
        assert(row.module == (owners[id] or false), id .. " changed feature owner")
        assert(not row.module or type(SC[row.module]) == "table", id .. " feature owner did not load")
        for field, membership in pairs(flags) do
            assert(row[field] == (membership[id] == true), id .. " changed " .. field)
        end
        assert(row.coolingKey == (cooling[id] and id or false), id .. " changed ambient cooling key")
        assert(row.coolingMs == (coolingMs[id] or false), id .. " changed ambient cooling")
        assert(Activities.coolingIntervals[id] == coolingMs[id], id .. " changed its cooldown projection")
        assert(Activities.earlyCandidate[id] == earlyKinds[id], id .. " changed explicit request handling")
        if row.candidate then
            assert(type(row.candidate) == "table", id .. " has an invalid candidate policy")
            for _, field in ipairs(candidateFields) do
                assert(row.candidate[field] ~= nil, id .. " is missing its candidate " .. field)
            end
            for field in pairs(row.candidate) do
                assert(candidateFieldSet[field], id .. " has an undeclared candidate field " .. field)
            end
        end
        checkProbe(row, probes[id])
        checkLifecycle(row)
        if row.nativeCareModule then
            assert(type(SC[row.nativeCareModule]) == "table", id .. " native care adapter did not load")
        end
        for _, effectTable in ipairs({ "releaseEffects", "hold" }) do
            local effects = row[effectTable]
            assert(effects == false or type(effects) == "table", id .. " has malformed " .. effectTable)
            for name, effect in pairs(effects or {}) do
                if effectTable == "releaseEffects" and name == "pendingLimitMs" then
                    -- The only numeric release policy bounds a refused native cancellation.
                    assert(id == "clean_base" and effect == 30000, id .. " changed its native cancellation limit")
                else
                    assert(type(effect) == "function" or type(effect) == "boolean", id .. " has an unbound " .. name)
                end
            end
        end
        if row.diaryObservation then
            local diary = row.diaryObservation
            assert(type(diary.scene) == "string" and type(diary.importance) == "number"
                and (diary.observe == false or type(diary.observe) == "string"), id .. " has a malformed diary observation")
        end
    end
end
assert(#Activities.rows == index, "every downtime activity needs an expected definition")
for field, projection in pairs(projections) do
    assert(type(projection) == "table", "missing " .. field .. " projection")
    for id in pairs(seen) do
        assert(projection[id] == flags[field][id], id .. " has a different projected " .. field)
    end
    for id, value in pairs(projection) do
        assert(seen[id] and value == true, "unexpected " .. field .. " projection for " .. tostring(id))
    end
end
assert(#Activities.candidateProviders == #providerOrder, "every ordered provider needs a stage")
for order, id in ipairs(providerOrder) do
    local provider = Activities.candidateProviders[order]
    assert(provider and provider.row.id == id and provider.row.candidate.order == order,
        "candidate provider order changed for " .. id)
    assert(type(provider.factory) == "string" and provider.factory ~= "", id .. " has no producer")
    assert(provider.gate == false or type(provider.gate) == "string", id .. " has an invalid gate")
end
assert(Activities.inventoryWithCooldown.row.id == "repair", "repair cooldown must precede inventory discovery")
assert(Activities.chairOffer.sit and Activities.bedOffer.rest_bed and Activities.floorOffer.rest_floor,
    "shared rest offers must distinguish chairs, beds and floor rest")
SC_TEST_REPORT = "DOWNTIME_ACTIVITIES_CONTRACT_PASS rows=" .. index .. " providers=" .. #providerOrder

-- Exercise the same registration entry after all real hooks have bound.
local initialCount = #Activities.rows
local function clone(row)
    local result = {}
    for name, value in pairs(row) do result[name] = type(value) == "table" and clone(value) or value end
    return result
end

local function fixture(id)
    local row = clone(Activities.rows[1])
    row.id = id
    return row
end

local missing = fixture("fixture_missing_prepare")
missing.prepareOnly = true
missing.prepare = nil
local accepted, reason, field = Activities.add(missing)
assert(not accepted and reason == "activity_field_invalid" and field == "prepare",
    "an activity with a missing required hook must be refused before publishing")
assert(#Activities.rows == initialCount and Activities.forRequest(missing.id) == nil)

local unavailable = fixture("fixture_bad_symbol")
unavailable.begin = "fixtureDoesNotExist"
accepted, reason, field = Activities.add(unavailable)
assert(not accepted and reason == "activity_hook_unavailable" and field == "begin",
    "an unknown hook on the real bound owner must be refused")
assert(Activities.of({ kind = unavailable.id }) == nil)

local custom = fixture("fixture_added_activity")
local enter = function() return "entered" end
local cleanup = function() return "released" end
local produce = function() return "offered" end
custom.begin = enter
custom.releaseEffects = { resources = cleanup }
custom.candidate.order = 30
custom.candidate.factory = produce
assert(Activities.add(custom))
local published = assert(Activities.forRequest(custom.id))
assert(published ~= custom and published.begin == enter and published.releaseEffects.resources == cleanup,
    "direct function hooks use the same published row as named hooks")
local stage = Activities.candidateProviders[#Activities.candidateProviders]
assert(stage.row == published and stage.factory == produce and stage.requests[custom.id],
    "a registered provider must join the ordered candidate list")
custom.releaseEffects.resources = error
custom.candidate.factory = error
assert(published.releaseEffects.resources() == "released" and stage.factory() == "offered",
    "later caller changes must not rewrite published hooks")
accepted, reason = Activities.add(custom)
assert(not accepted and reason == "activity_id_taken" and #Activities.rows == initialCount + 1)

local handlers = setmetatable({}, { __index = function(_, name)
    return function() return name end
end })
Activities.bindHooks("begin", handlers)
Activities.bindEffectHooks("releaseEffects", handlers)
local setters = setmetatable({}, { __index = handlers })
Activities.bindCandidateProviders(setters)
assert(published.begin == enter and published.releaseEffects.resources == cleanup
    and setters[#Activities.candidateProviders].produce == produce, "direct hooks survive a controller rebind")
assert(Activities.rows[1].begin() == "startFurniture"
    and Activities.rows[1].releaseEffects.route() == "retireFurniture", "named hooks rebind from original symbols")

assert(Activities.seal())
accepted, reason = Activities.add(fixture("fixture_too_late"))
assert(not accepted and reason == "activities_sealed"
    and Activities.forRequest("fixture_too_late") == nil, "the registry closes before restore")
SC_TEST_REPORT = SC_TEST_REPORT .. " registration=true"

local function verifyUnknownActivityReaders()
    local unknown = "missing-addon:evening-work"
    local historical = { activity = unknown, completedAt = 4000 }
    local request = { kind = unknown }
    assert(Activities.of(request) == nil and Activities.forRequest(unknown) == nil
        and Activities.current(historical) == nil, "saved unknown activities resolve to no row")
    assert(Activities.posture(unknown) == false and SC.Downtime.sleepPriority(nil, unknown) == nil,
        "the furniture reader does not infer a posture from unknown history")
    assert(Activities.durationKey(unknown) == "downtimeActivityMs"
        and SC.DowntimeStudy.duration(unknown) == SC.Config.get("downtimeActivityMs"),
        "the duration reader uses its ordinary fallback for an unknown kind")
    local noted, noteReason = SC.Diary.noteDowntime(nil, request)
    assert(not noted and noteReason == "not_diary_material", "unknown history triggers no diary observer")
    assert(not SC.Habits.handles(request), "unknown history does not claim a habit")
end
verifyUnknownActivityReaders()
SC_TEST_REPORT = SC_TEST_REPORT .. " orphan_readers=true"
