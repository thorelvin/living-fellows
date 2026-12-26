-- SPDX-License-Identifier: MIT
-- The API, controller and supervisor are real. The fixture supplies two
-- furniture objects and controls native entry, visual playback and get-up.

local SC = LivingFellows
local API, Host, Life = SC.API, SC.ApiHost, SC.BaseLife
local D, Steps, S, U = SC.Downtime, SC.WorkSteps, SC.ActionSupervisor, SC.GameplayUtil
local F, Commands = SC.TestFixture, SC.Commands
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "add-on downtime check " .. checks .. ": " .. message)
end

local room = {}
local function square(x)
    local place = F.cell:getGridSquare(x, 3, 0)
    place.room, place.outside = room, false
    return place
end

local centre = square(2)
local function furniture(x, name)
    local place = square(x)
    local object = { square = place, name = name }
    function object:getName() return self.name end
    function object:getSquare() return self.square end
    function object:isFurnitureOccupied() return false end
    place.objects[#place.objects + 1] = object
    return object
end
local chair, bed = furniture(3, "Chair"), furniture(4, "Bed")
SeatingManager = { getInstance = function()
    return { getTilePositionCount = function(_, value)
        return (value == chair or value == bed) and 1 or 0
    end }
end }

SC.State.active = true
assert(Life.create(centre, "Downtime fixture"))
local enabled, offers, deliveries, scheduled = {}, {}, {}, {}
local name, kind, duration, cooldown = "whittle", "example.downtime:whittle", 2000, 60000
local labelKey, language, textAvailable = "UI_Test_Whittle", "EN", true
SCBridge = SCBridge or {}
SCBridge.addonEnglishText = function(key)
    if textAvailable and key == labelKey then return "Whittling" end
end
SCBridge.addonLocaleText = function(key)
    if textAvailable and language == "PTBR" and key == labelKey then return "Talhando madeira" end
end
SCBridge.addonTextLanguage = function() return language end
local labelInput = { translate = labelKey }
assert(Host.preview("1.4"))
local author = assert(API.addon({ id = "example.downtime", name = "Downtime fixture", version = "1", api = "1.0" }))
assert(author.downtime.define({
    name = name, label = labelInput, family = "habits", place = "seat", pose = "work_hands",
    durationMs = duration, cooldownMs = cooldown,
    candidate = function(id, camp)
        check(type(id) == "string" and camp.id == Life.active().id and camp.center.x == 2,
            "candidate receives the plain companion ID and a fresh camp snapshot")
        offers[id] = (offers[id] or 0) + 1
        camp.center.x = -1
        return enabled[id] == true
    end,
    finish = function(id, outcome)
        deliveries[#deliveries + 1] = { id = id, outcome = outcome }
    end,
}))
labelInput.translate = "UI_Test_ChangedAfterAdmission"
-- Three more by an API 1.4 add-on, one at each priority (0.27.477).
local wanted = {}
local levels = assert(API.addon({ id = "level.downtime", name = "Levels", version = "1", api = "1.4" }))
for _, priority in ipairs({ "low", "normal", "high" }) do
    assert(levels.downtime.define({
        name = priority, label = "Level " .. priority, family = "habits", place = "seat", pose = "work_hands",
        durationMs = duration, cooldownMs = 60000, priority = priority,
        candidate = function(id) return wanted[id] ~= nil and wanted[id][priority] == true end,
    }))
end
assert(levels.downtime.define({
    name = "ground", label = "Level ground", family = "habits", place = "floor", pose = "work_hands",
    durationMs = duration, cooldownMs = 60000, priority = "high",
    candidate = function(id) return wanted[id] ~= nil and wanted[id].ground == true end,
}))
Host.bindCampWork(SC.CampJobs, Life, Steps)
Host.bindDowntime(D)
assert(Host.seal())
SC.CampJobs.seal()
SC.DowntimeActivities.seal()
Host.startRuntime({
    lowestStockPriority = function() return 8 end,
    register = function(task, _, rank, callback, options)
        assert(task == "api.events" and rank == 7 and options.lane == "background" and options.addon)
        scheduled[task] = callback
        return true
    end,
    unregister = function(task) scheduled[task] = nil return true end,
})

local function deliver(subject, outcome, before)
    check(#deliveries == before, "finish is deferred until the event task")
    assert(scheduled["api.events"])(F.clock, 100)
    check(#deliveries == before + 1 and deliveries[#deliveries].id == subject.id
        and deliveries[#deliveries].outcome == outcome and scheduled["api.events"] == nil,
        "one exact " .. outcome .. " finish drains its event task")
end

local runtime = { snapshot = { indoors = true, threatCount = 0, immediateCount = 0 } }
local function worker(case)
    local item = F.item("Base.ChippedStone", "Item")
    local id = "sc-api-downtime-" .. case
    local subject = F.actor(id, 2, 3, { inventory = F.inventory({ item }) })
    subject.item = item
    function subject:getSitOnFurnitureObject() return self.enteredObject end
    F.registry[id] = { id = id, actor = subject, name = "Worker", recruited = true }
    assert(Life.assign(id, "generalist", true))
    local commands = Commands.peek(subject)
    commands.order, commands.commandSerial, commands.recruited = "base_duty", 7, true
    enabled[id] = true
    return subject
end

local oldAccess, oldMove = U.directInteractionAccess, U.move
U.movingBlocker = function() return nil end
U.directInteractionAccess = function(subject, object, ...)
    if object == chair then
        return subject.reachedChair == true, { chair.square }, "approaching_seat"
    elseif object == bed then
        return true, {}, "arrived"
    end
    return oldAccess(subject, object, ...)
end

SC.Navigation = {
    peek = function(subject) return subject.route end,
    requestAny = function(subject, targets, _, intent)
        local token = intent.supervisorToken
        assert(S.isCurrent(token) and S.movementPermission(subject, intent.action, intent))
        subject.route = { goalAction = intent.action, goalSquare = targets[1],
            actionTokenSerial = token.serial,
            lastApproachRequest = { intent = intent },
            nativeLease = { supervisorToken = token } }
        return true, "approaching_seat"
    end,
    cancel = function(subject)
        subject.route = nil
        return true
    end,
}

U.move = function(subject, mode, intent)
    if intent.action == "sit" or intent.action == "rest_bed" then
        assert(intent.object == chair or intent.object == bed)
        assert(S.isCurrent(intent.supervisorToken) and S.movementPermission(subject, intent.action, intent))
        subject.entryToken, subject.entryObject = intent.supervisorToken, intent.object
        subject.routeDuringEntry = subject.route
        return true
    end
    if intent.action == "api_work_hands" then
        if subject.seatEntryActive then return false, "native_action_busy" end
        local allowed, reason = S.movementPermission(subject, intent.action, intent)
        if not allowed then return false, reason end
        assert(S.isCurrent(intent.supervisorToken) and subject.seat == "furniture" and subject.enteredObject == chair,
            "the native chair pose requires the current token and entered chair")
        subject.visual = { action = intent.action, duration = intent.durationMs, token = intent.supervisorToken }
        return true
    end
    return oldMove(subject, mode, intent)
end

SC.NativeActions = {
    activityStatus = function(subject)
        if subject.seatEntryActive then return "active", "downtime", "sit" end
        return "none"
    end,
    seatingStatus = function(subject) return subject.seat or "standing" end,
    furnitureStatus = function(subject)
        return subject.seat == "furniture" and "entered" or "entering", F.clock
    end,
    leaveSeating = function(subject)
        if subject.blockGetUp then return false, "fixture_standing_pending" end
        subject.seat, subject.enteredObject = "standing", nil
        return true
    end,
    visualToken = function(subject, action)
        local visual = subject.visual
        return visual and (not action or visual.action == action) and visual or nil
    end,
    visualStatus = function(subject) return subject.visual and "active" or "none" end,
    visualStarted = function(subject, visual) return subject.visual == visual end,
    visualCompleted = function() return false end,
    cancelVisualOwned = function(subject, visual)
        if subject.visual == visual then subject.visual = nil end
        return true
    end,
}

local function start(subject, entryOverlaps)
    subject.reachedChair, subject.entryObject, subject.entryToken = false, nil, nil
    local handled, why = D.update(subject, F.player, runtime)
    local activity = D.peek(subject).active
    check(handled and activity and activity.kind == kind and activity.object == chair,
        "ambient selection chose the registered activity and exact chair (" .. tostring(why) .. ")")
    local token = activity.supervisorToken
    check(S.isCurrent(token) and token.owner == "downtime" and token.phase == "approaching"
        and Steps.ownsAdopted(subject, activity.addonRunId) and subject.route
        and subject.route.actionTokenSerial == token.serial and not subject.visual,
        "one enrolled downtime token owns the chair approach")
    subject.reachedChair = true
    F.clock = F.clock + 10
    D.update(subject, F.player, runtime)
    check(subject.entryToken == token and subject.entryObject == chair and not subject.routeDuringEntry
        and not subject.route and not subject.visual, "native chair entry begins after exact route release")
    F.clock = F.clock + 10
    D.update(subject, F.player, runtime)
    check(S.isCurrent(token) and not subject.visual, "chair entry must be verified before posing")
    subject.seat, subject.enteredObject = "furniture", chair
    if entryOverlaps then
        subject.seatEntryActive = true
        F.clock = F.clock + 10
        local held = D.update(subject, F.player, runtime)
        check(held and subject.enteredObject == chair and not subject.visual
            and D.peek(subject).active == activity and S.isCurrent(token)
            and Steps.ownsAdopted(subject, activity.addonRunId) and not scheduled["api.events"],
            "verified chair posture waits for the exact stock seat action to leave the queue")
        subject.seatEntryActive = false
    end
    F.clock = F.clock + 10
    D.update(subject, F.player, runtime)
    check(subject.visual and subject.visual.action == "api_work_hands" and subject.visual.duration == duration
        and subject.visual.token == token and S.isCurrent(token),
        "native whittling begins under the same owner after exact chair entry")
    return token
end

local finished = worker("finished")
local candidateWorked = D.canPerform(finished, kind)
check(not candidateWorked and offers[finished.id] == nil, "read-only probes never invoke a candidate")
local token = start(finished, true)
local summary = S.summary(finished)
check(summary.targetLabel == nil and summary.targetLabelKey == labelKey,
    "supervision keeps the admitted activity key, even when the caller edits its definition")
check(SC.AddonText.resolve({ translate = summary.targetLabelKey }, 48) == "Whittling",
    "the active key resolves to English before a locale change")
language = "PTBR"
check(S.isCurrent(token) and SC.AddonText.resolve({ translate = S.summary(finished).targetLabelKey }, 48)
    == "Talhando madeira", "the same active token can show a different locale without restarting the activity")
check(offers[finished.id] == 1, "ordinary ownership polls never reevaluate the selected candidate")
finished.blockGetUp = true
F.clock = F.clock + duration
D.update(finished, F.player, runtime)
check(not finished.visual and S.isCurrent(token) and Steps.ownsAdopted(finished)
    and D.peek(finished).active and #deliveries == 0,
    "a verified completed body waits for native get-up without relinquishing its owner")
finished.blockGetUp = false
D.update(finished, F.player, runtime)
check(token.phase == "completed" and D.peek(finished).active == nil and not Steps.ownsAdopted(finished)
    and finished.seat == "standing" and U.inventoryContains(finished:getInventory(), finished.item),
    "completion releases posture, runner and exact token while keeping the inventory")
deliver(finished, "completed", 0)
local saved = assert(Commands.export(finished))
check(saved.lastDowntime.activity == kind and saved.lastDowntime.labelKey == labelKey
    and saved.lastDowntime.label == nil,
    "completed activity history contains the source key without a localized text copy")
F.clock = F.clock + 1
D.update(finished, F.player, runtime)
check(offers[finished.id] == 1, "the completed actor's per-kind cooldown skips the guarded candidate")
if D.peek(finished).active then assert(D.cancel(finished, "fixture_clear_cooldown")) end
F.clock = F.clock + cooldown + 1
token = start(finished)
check(offers[finished.id] == 2, "the same actor can select the activity again after its cooldown")
assert(D.cancel(finished, "fixture_clear_repeat"))
deliver(finished, "cancelled", 1)

local arriving = worker("delivery")
token = start(arriving)
local previousExpedition = SC.Expedition
SC.Expedition = { integrationFor = function(subject) if subject == arriving then return {} end end }
arriving.blockGetUp = true
local decision = {}
local function deliveryHold()
    return D.holdOwned(arriving, F.player, Commands.peek(arriving), decision,
        F.clock, runtime, runtime.snapshot, { bleedingCount = 0 })
end
check(deliveryHold() and not arriving.visual and S.isCurrent(token) and Steps.ownsAdopted(arriving),
    "delivery waits when the exact native seat has not released")
arriving.blockGetUp = false
check(deliveryHold() == false and token.phase == "cancelled" and not Steps.ownsAdopted(arriving)
    and D.peek(arriving).active == nil, "delivery proceeds after confirmed chair and token release")
SC.Expedition = previousExpedition
deliver(arriving, "cancelled", 2)

local sleepy = worker("sleep")
token = start(sleepy)
sleepy.fatigue = 0.97
F.clock = F.clock + 5000
local standing, sleepReason = D.update(sleepy, F.player, runtime)
check(standing and sleepReason == "standing_for_sleep" and token.phase == "cancelled"
    and D.peek(sleepy).active == nil and not Steps.ownsAdopted(sleepy)
    and D.peek(sleepy).sleepReason == "bed_available", "an eligible nearby stock bed preempts the seated task")
deliver(sleepy, "cancelled", 3)

local ordered = worker("order")
token = start(ordered)
local accepted, reason = Commands.issue(ordered.id, "follow", nil, F.player)
check(accepted and Commands.peek(ordered).order == "follow" and token.phase == "cancelled"
    and D.peek(ordered).active == nil and not Steps.ownsAdopted(ordered), "a real Follow order cancels the exact body (" .. tostring(reason) .. ")")
deliver(ordered, "cancelled", 4)

-- Priorities. The activity without one ("whittle", an API 1.0 add-on) is at
-- normal's score; the choice among them is LF's own.
local function chosen(case, levelsWanted, whittles, prepare)
    local subject = worker("priority-" .. case)
    wanted[subject.id], enabled[subject.id] = levelsWanted, whittles
    if prepare then prepare(subject) end
    local handled, why = D.update(subject, F.player, runtime)
    if why == "leader_pause_too_short" then
        F.clock = F.clock + U.config("followSitDelayMs") + 1
        handled, why = D.update(subject, F.player, runtime)
    end
    local activity = D.peek(subject).active
    local result = activity and { kind = activity.kind, score = activity.score }
        or { kind = "none: " .. tostring(handled) .. " " .. tostring(why) }
    if activity then assert(D.cancel(subject, "fixture_priority")) end
    return result
end
local stockStat = U.characterStatValue
U.characterStatValue = function(actor, stat, fallback)
    if stat == "ENDURANCE" and actor.endurance then return actor.endurance end
    return stockStat(actor, stat, fallback)
end
local function describe(result) return result.kind .. " at " .. tostring(result.score) end
local pick = chosen("all", { low = true, normal = true, high = true }, true)
check(pick.kind == "level.downtime:high" and pick.score == 39, "high wins over the rest: " .. describe(pick))
pick = chosen("low-normal", { low = true, normal = true }, false)
check(pick.kind == "level.downtime:normal" and pick.score == 24, "normal wins over low: " .. describe(pick))
pick = chosen("low-default", { low = true }, true)
check(pick.kind == kind and pick.score == 24, "without priority: normal's score, over low: " .. describe(pick))
pick = chosen("low", { low = true }, false)
check(pick.kind == "level.downtime:low" and pick.score == 14, "low still beats idle sitting: " .. describe(pick))
pick = chosen("tired", { high = true }, false, function(subject) subject.fatigue = 0.75 end)
check(pick.kind ~= "level.downtime:high" and pick.kind:sub(1, 4) ~= "none", "a tired resident rests first: " .. describe(pick))
local function following(endurance)
    return function(subject)
        Commands.peek(subject).order = "follow"
        subject.endurance = endurance
    end
end
pick = chosen("follow", { high = true }, false, following(1))
check(pick.kind == "level.downtime:high" and pick.score == 39, "a rested follower takes a high one: " .. describe(pick))
-- With no free seat LF has a follower out of breath rest on the ground.
local freeSeat = chair.isFurnitureOccupied
chair.isFurnitureOccupied, bed.isFurnitureOccupied = function() return true end, function() return true end
pick = chosen("follow-ground", { ground = true }, false, following(1))
check(pick.kind == "level.downtime:ground" and pick.score == 39, "a rested follower takes a high one: " .. describe(pick))
pick = chosen("winded", { ground = true }, false, following(0.5))
check(pick.kind == "rest_floor", "a follower out of breath rests first: " .. describe(pick))
chair.isFurnitureOccupied, bed.isFurnitureOccupied = freeSeat, freeSeat
U.characterStatValue = stockStat

local restored = worker("restored")
saved.lastDowntime.activity, saved.lastDowntime.kind = "removed.pack:whittle", "removed.pack:whittle"
textAvailable = false
assert(Commands.restore(restored, saved))
local surviving = assert(Commands.export(restored)).lastDowntime
check(not SC.DowntimeActivities.forRequest(surviving.activity)
    and surviving.activity == "removed.pack:whittle" and surviving.kind == "removed.pack:whittle"
    and surviving.labelKey == labelKey and surviving.label == nil,
    "history keeps its key when the activity and catalog no longer exist")
local blocked = worker("localized-failure")
local attempt = assert(S.begin(blocked, { owner = "downtime", action = kind,
    targetLabel = { translate = labelKey }, targetKey = "fixture-failure" }))
S.fail(attempt, "fixture_failure")
local failure = S.summary(blocked).blocker
check(failure and failure.targetLabelKey == labelKey and failure.targetLabel == nil,
    "the existing blocker cache keeps the authored key without catalog access")

SC_TEST_REPORT = "API_DOWNTIME_RUNTIME_PASS checks=" .. checks
