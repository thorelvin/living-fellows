-- SPDX-License-Identifier: MIT
-- Public event delivery over the real downtime and dirty-bandage controllers.
local SC = LivingFellows
local F, D, M = SC.TestFixture, SC.Downtime, SC.Medical
local U, Host = SC.GameplayUtil, SC.ApiHost
local probes = { D._furnitureForTests() }
local begin, fail, stateOf = probes[4], probes[9], probes[12]
local received, rows, checks, scheduled = {}, {}, 0
local runtime = { snapshot = { valid = true, indoors = true, threatCount = 0, immediateCount = 0 } }

local function check(value, description)
    checks = checks + 1
    assert(value, "activity events " .. tostring(checks) .. ": " .. description)
end

local function drain()
    assert(scheduled, "event queue did not request a deferred drain")(F.clock, 100)
    assert(scheduled, "subscribed activity events lost the delivery task")
end

local function pair(actor, kind, outcome)
    check(#received == 0, "callbacks must be deferred past controller settlement")
    drain()
    local first, last = received[1], received[2]
    check(#received == 2 and first.name == "started" and last.name == "finished",
        "one start precedes one finish for " .. actor.id)
    check(first.data.companion == actor.id and last.data.companion == actor.id
        and first.data.kind == kind and last.data.kind == kind
        and first.data.outcome == nil and first.data.at == nil and last.data.at == nil
        and last.data.outcome == outcome and D.peek(actor).active == nil,
        "public fields and final settlement for " .. actor.id)
    rows[#rows + 1] = table.concat({ actor.id, kind, "started", "finished", outcome }, "\t")
    received = {}
end

local room = {}
local centre = F.cell:getGridSquare(2, 3, 0)
centre.room, centre.outside = room, false
SC.State.active = true
assert(SC.BaseLife.create(centre, "Activity events fixture"))

local function prepare(actor)
    F.registry[actor.id] = { id = actor.id, actor = actor, recruited = true }
    local commands = SC.Commands.peek(actor)
    commands.order, commands.commandSerial, commands.recruited = "base_duty", 4, true
    U.actorState(actor).snapshot = runtime.snapshot
    return actor
end

local function worker(id)
    local actor = prepare(F.actor(id, 2, 3))
    assert(SC.BaseLife.assign(id, "generalist", true))
    return actor
end

local baseMove = U.move
U.move = function(actor, mode, intent)
    if intent.action == "sit_ground" then
        if actor.rejectEntry then return false, "fixture_entry_refused" end
        actor.seat = "entering"
        return true
    end
    if intent.action == "api_work_hands" then
        if actor.rejectPose then return false, "fixture_pose_refused" end
        actor.visual = { action = intent.action }
        return true
    end
    return baseMove(actor, mode, intent)
end

SC_TEST_NATIVE_STARTERS.replace({
    groundStatus = function(actor) return actor.seat == "ground" and "entered" or actor.seat or "none" end,
    seatingStatus = function(actor) return actor.seat == "ground" and "ground" or "standing" end,
    leaveSeating = function(actor)
        if actor.blockGetUp then return false, "fixture_get_up_pending" end
        actor.seat = nil
        return true
    end,
    visualToken = function(actor, action)
        local token = actor.visual
        return token and (not action or token.action == action) and token or nil
    end,
    visualStatus = function(actor) return actor.visual and "active" or "none" end,
    clearVisual = function(actor) actor.visual = nil end,
    visualStarted = function(actor, token) return actor.visual == token end,
    visualCompleted = function() return false end,
    cancelVisualOwned = function(actor, token)
        if actor.visual == token then actor.visual = nil end
        return true
    end,
})
SC.NativeMedicalActions = {
    firstAidStatus = function(helper, token) return helper.aid == token and "active" or "none" end,
    cancelFirstAid = function(helper, token)
        if helper.blockMedicalCancel then return false, "fixture_medical_cancel_pending" end
        assert(helper.aid == token)
        helper.aid = nil
        return true
    end,
}
SC_TEST_NATIVE_STARTERS.startFirstAid = function(helper, _, _, kind)
    assert(kind == "remove_bandage")
    helper.aid = {}
    return true, "fixture_native_first_aid", helper.aid
end

local function startStock(actor)
    return begin(actor, stateOf(actor), { kind = "rest_floor", durationMs = 80,
        fact = { activity = "rest_floor" } }, SC.Commands.peek(actor), F.clock)
end

Host.startRuntime({
    lowestStockPriority = function() return 8 end,
    register = function(name, _, _, callback)
        assert(name == "api.events")
        scheduled = callback
        return true
    end,
    unregister = function(name) assert(name == "api.events")
        scheduled = nil
        return true end,
})

local unobserved = worker("sc-unobserved")
check(SC.Lifecycle.activityEvents == nil and startStock(unobserved), "stock works without an activity adapter")
check(D.cancel(unobserved, "command") and not scheduled and #received == 0,
    "unobserved stock work schedules no event task")
rows[#rows + 1] = "sc-unobserved\tno-events"

local author = assert(SC.API.addon({ id = "activity.fixture", name = "Activity fixture", version = "1", api = "1.1" }))
for _, name in ipairs({ "started", "finished" }) do
    local captured = name
    assert(author.events.on("activity." .. name, function(data)
        received[#received + 1] = { name = captured, data = data }
    end))
end
assert(author.downtime.define({
    name = "whittle", label = "keeping busy", family = "habits", place = "floor", pose = "work_hands",
    durationMs = 80, cooldownMs = 2000, candidate = function(id) return id:find("sc-addon-", 1, true) == 1 end,
}))
Host.views.bindCamp(SC.BaseLife.campSnapshot)
Host.bindDowntime(D)
assert(Host.seal())
SC.CampJobs.seal()
SC.DowntimeActivities.seal()

local refused = worker("sc-refused")
refused.rejectEntry = true
check(not startStock(refused), "native refusal did not start stock work")
drain()
check(#received == 0, "native refusal before real start emits nothing")
rows[#rows + 1] = "sc-refused\tno-events"

local finished = worker("sc-stock-completed")
check(startStock(finished) and scheduled and #received == 0, "stock starts on native admission and defers its event")
finished.seat = "ground"
check(D.update(finished, F.player, runtime), "native ground entry settles")
F.clock = F.clock + 81
check(D.update(finished, F.player, runtime), "stock ground activity commits")
pair(finished, "resting", "completed")

local cancelled = worker("sc-stock-cancelled")
assert(startStock(cancelled))
assert(D.cancel(cancelled, "command"))
assert(not D.cancel(cancelled, "command"))
pair(cancelled, "resting", "cancelled")

local interrupted = worker("sc-stock-failed")
assert(startStock(interrupted))
fail(interrupted, stateOf(interrupted), "fixture_native_pose_interrupted")
pair(interrupted, "resting", "failed")

local addon = worker("sc-addon-refused-pose")
check(D.update(addon, F.player, runtime) and D.peek(addon).active.kind == "activity.fixture:whittle",
    "registered add-on owns stock floor entry")
addon.seat, addon.rejectPose, addon.blockGetUp = "ground", true, true
D.update(addon, F.player, runtime)
check(D.peek(addon).active ~= nil and #received == 0, "failed work remains owned until native get-up succeeds")
addon.blockGetUp = false
D.update(addon, F.player, runtime)
pair(addon, "activity.fixture:whittle", "failed")

local seated = worker("sc-addon-completed")
assert(D.update(seated, F.player, runtime))
seated.seat = "ground"
assert(D.update(seated, F.player, runtime))
check(seated.visual ~= nil, "native add-on visual started")
seated.blockGetUp = true
F.clock = F.clock + 81
D.update(seated, F.player, runtime)
check(not seated.visual and D.peek(seated).active and #received == 0,
    "completed add-on work waits for fully standing before settlement")
seated.blockGetUp = false
D.update(seated, F.player, runtime)
pair(seated, "activity.fixture:whittle", "completed")

local procedure = SC.TestMedicalProcedures
local function dirtyPatient(id)
    local wound = procedure.part({ isBandaged = true, dirty = true, isScratched = true,
        bandageType = "Base.Bandage", bandageLife = 0, scratchTime = 10 })
    local patient = prepare(F.actor(id, 2, 3, {
        body = F.bodyDamage(100, { wound }), inventory = F.inventory({ procedure.item("Base.Bandage") }),
    }))
    assert(M.assess(patient).dirtyBandages == 1)
    return patient
end

local function startReplacement(patient)
    local activity = { kind = "replace_bandage", fact = { activity = "replace_bandage" } }
    return begin(patient, stateOf(patient), activity, SC.Commands.peek(patient), F.clock)
end

local patient = dirtyPatient("sc-medical-cancel")
local accepted, reason = startReplacement(patient)
check(accepted
    and M.peek(patient) and patient.aid and not D.peek(patient).active,
    "prepare-only request starts the medical owner without a second downtime owner: " .. tostring(reason))
patient.blockMedicalCancel = true
check(not M.cancel(patient, "command") and M.peek(patient) and patient.aid and #received == 0,
    "blocked native bandage cancellation cannot settle the activity")
patient.blockMedicalCancel = false
check(M.cancel(patient, "command") and not M.peek(patient) and not patient.aid,
    "medical releases the exact delegated activity after native cleanup")
pair(patient, "personal_care", "cancelled")

local timedOut = dirtyPatient("sc-medical-timeout")
assert(startReplacement(timedOut))
assert(M.cancel(timedOut, "phase_timeout:animating"))
pair(timedOut, "personal_care", "failed")

local legacy = dirtyPatient("sc-medical-completed")
SC.NativeActions.clearVisual = nil
check(startReplacement(legacy) and not M.peek(legacy), "legacy replacement commits in a single controller call")
pair(legacy, "personal_care", "completed")

SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "API_ACTIVITY_EVENTS_PASS checks=" .. checks .. " rows=" .. #rows
