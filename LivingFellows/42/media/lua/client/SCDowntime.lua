-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local CoreLifecycle = SC.Lifecycle or {}
if not SC.Custody and type(require) == "function" then require "SCCustody" end
local Custody = SC.Custody
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end
if not SC.Background and type(require) == "function" then pcall(require, "SCBackground") end
if not SC.NativeCareActions and type(require) == "function" then pcall(require, "SCNativeCareActions") end
if not SC.BandageWash and type(require) == "function" then pcall(require, "SCBandageWash") end
if type(require) == "function" then require "SCHygieneClothing" end

if not SC.DowntimeActivities and type(require) == "function" then require "SCDowntimeActivities" end
if not SC.DowntimeStudy and type(require) == "function" then require "SCDowntimeStudy" end
if not SC.DowntimeRespect and type(require) == "function" then require "SCDowntimeRespect" end

SC.Downtime = SC.Downtime or {}
local Downtime = SC.Downtime
local Activities = SC.DowntimeActivities
local Study, Respect = SC.DowntimeStudy, SC.DowntimeRespect
local states = setmetatable({}, { __mode = "k" })
local reservations = setmetatable({}, { __mode = "k" })
local lastSquadRadioCheckAt = -math.huge
local LEADER_CHECK_IN_PAIR_COOLDOWN_MS = 1800000
local LEADER_CHECK_IN_OPEN = {
    common = {
        "How you holding up, %1?", "Thought I would come see how you are doing, %1.",
        "You all right over here, %1?", "Need a hand with anything, %1?",
        "Taking a minute to check on everyone. How are you, %1?",
        "You have been quiet, %1. Everything okay?",
    },
    caring = { "I wanted to make sure you were doing all right, %1." },
    practical = { "Checking in, %1. Anything you need from the camp?" },
}
local LEADER_CHECK_IN_REPLY = {
    common = {
        "Holding up. Thanks for asking, %1.", "Tired, but I am all right.",
        "I could use a rest when this is done.", "Better now that someone asked.",
        "I have what I need. You take care of yourself too.",
        "One thing at a time. I can manage that.",
    },
    caring = { "It helps knowing someone is looking out for us." },
    practical = { "Supplies are fine. I will speak up if that changes." },
}
local RecipeReading, SkillReading = {}, {}

local function U()
    return SC.GameplayUtil
end

local function gameHours()
    if type(getGameTime) ~= "function" then return nil end
    local ok, gameTime = pcall(getGameTime)
    if not ok or gameTime == nil then return nil end
    local hours, read = U().call(gameTime, "getWorldAgeHours")
    hours = read and tonumber(hours) or nil
    return hours and hours == hours and hours >= 0 and hours or nil
end

local function restHours(actor, kind, fatigue, current)
    local minute = math.floor((gameHours() or current / 60000) * 60)
    local seed = tostring(U().idOf(actor) or actor) .. ":" .. tostring(minute)
        .. ":" .. tostring(kind)
    local roll = math.abs(tonumber(U().stableHash(seed)) or 0) % 1000 / 1000
    if Activities.posture(kind) == "furniture" then return (25 + math.floor(roll * 61)) / 60 end
    -- An ordinary bed without sleep traits averages six game hours. The
    -- player's bed-quality and trait adjustments are applied on entry.
    return 5 + roll * 2
end

local function bedSleepEligible(actor, state, fatigue)
    local utility = U()
    fatigue = tonumber(fatigue) or utility.characterStatValue(actor, "FATIGUE", 0)
    if fatigue <= (utility.config("sleepFatigueThreshold")) then
        return false, "not_tired_enough"
    end
    local hour = gameHours()
    local lastWake = state and tonumber(state.lastBedWakeHour) or nil
    if not lastWake and state and type(state.lastFact) == "table"
        and Activities.posture(state.lastFact.activity) == "bed" then
        lastWake = tonumber(state.lastFact.wokeGameHour)
    end
    if not lastWake and SC.Commands and type(SC.Commands.peek) == "function" then
        local ok, commands = pcall(SC.Commands.peek, actor)
        local last = ok and type(commands) == "table"
            and commands.lastDowntime or nil
        if type(last) == "table" and Activities.posture(last.activity) == "bed" then
            lastWake = tonumber(last.wokeGameHour)
        end
    end
    -- A sleep the camp alarm cut short may be finished as soon as it is over.
    if hour and lastWake and hour - lastWake <= 1
        and not (state and state.alarmInterruptedSleep == true) then
        return false, "sleep_too_soon"
    end
    local stats = select(1, utility.call(actor, "getStats"))
    for _, method in ipairs({ "getNumVisibleZombies", "getNumChasingZombies",
            "getNumVeryCloseZombies" }) do
        local count = select(1, utility.call(stats, method))
        if (tonumber(count) or 0) > 0 then
            return false, "zombies_prevent_sleep"
        end
    end
    local pillEffect = select(1, utility.call(actor,
        "getSleepingTabletEffect"))
    local pills = tonumber(pillEffect) or 0
    if pills < 2000 then
        if utility.moodleLevel(actor, "PAIN", 0) >= 2 and fatigue <= 0.85 then
            return false, "pain_prevents_sleep"
        end
        if utility.moodleLevel(actor, "PANIC", 0) >= 1 then
            return false, "panic_prevents_sleep"
        end
    end
    return true
end

local function sleepTrait(actor, name)
    local trait
    if CharacterTrait then
        local ok, value = pcall(function() return CharacterTrait[name] end)
        if ok then trait = value end
    end
    return trait ~= nil and select(1, U().call(actor, "hasTrait", trait)) == true
end

local function adjustedBedHours(actor, bedType, hours)
    local quality = tostring(bedType or "averageBed")
    if quality:find("goodBed", 1, true) then hours = hours - 1 end
    if quality:find("badBed", 1, true) then hours = hours + 1 end
    if quality:find("floor", 1, true) then hours = hours * 0.7 end
    if sleepTrait(actor, "INSOMNIAC") then hours = hours * 0.5 end
    if sleepTrait(actor, "NEEDS_LESS_SLEEP") then hours = hours * 0.75 end
    if sleepTrait(actor, "NEEDS_MORE_SLEEP") then hours = hours * 1.18 end
    return math.max(3, math.min(16, hours))
end

local function wakeFromBed(actor, activity)
    if activity and activity.sleepStarted == true then
        if activity.sleepBedPose == true then
            U().call(actor, "setVariable", "OnBedAnim", "Awake")
            activity.sleepBedPose = nil
        end
        U().call(actor, "setAsleep", false)
        activity.sleepStarted = false
    end
end

local function supervisor()
    return type(SC.ActionSupervisor) == "table" and SC.ActionSupervisor or nil
end

local function debugTrace(actor, event, activity, reason)
    local utility = U()
    if not utility or utility.config("debugSpawnEnabled") ~= true then return end
    print("[LivingFellows][downtime] actor=" .. tostring(utility.idOf(actor))
        .. " event=" .. tostring(event)
        .. " kind=" .. tostring(activity and activity.kind or "none")
        .. " reason=" .. tostring(reason or "none"))
end

local function stateFor(actor)
    local state = states[actor]
    if not state then
        state = { safeSince = nil, active = nil, idleStopped = false, nextEvaluationAt = 0 }
        states[actor] = state
    end
    return state
end

local function commandState(actor)
    if SC.Commands and type(SC.Commands.peek) == "function" then
        local ok, value = pcall(SC.Commands.peek, actor)
        if ok and type(value) == "table" then
            if SC.Expedition
                and type(SC.Expedition.routeWaypointActiveFor) == "function"
                and SC.Expedition.routeWaypointActiveFor(actor) then
                local travelling = {}
                for key, entry in pairs(value) do travelling[key] = entry end
                travelling.order = "move_to"
                return travelling
            end
            return value
        end
    end
    return { order = "stay", commandSerial = 0, recruited = false }
end

local function reservationHeldByOther(value, actor, now)
    local existing = value and reservations[value] or nil
    if not existing or existing.actor == actor then return false end
    if existing.expires > now then return true end
    -- A long sit, read, or repair can exceed the lease. The active owner still
    -- holds its resources until completion or cancellation releases them.
    local owner = existing.actor
    local state = owner and states[owner] or nil
    local activity = state and state.active or nil
    if not activity or U().isDead(owner) then return false end
    if activity.object == value or activity.item == value
        or activity.watchSquare == value
        or activity.material == value then return true end
    for _, scrap in ipairs(activity.scraps or {}) do
        if scrap == value then return true end
    end
    for _, segment in ipairs(activity.bedSegments or {}) do
        if segment == value then return true end
    end
    return false
end

function Downtime.bedReserved(piece, actor)
    return reservationHeldByOther(piece, actor, U().nowMs())
end

local function reserve(value, actor, now)
    if not value then return true end
    if reservationHeldByOther(value, actor, now) then return false end
    reservations[value] = {
        actor = actor,
        expires = now + (U().config("downtimeReservationMs")),
    }
    return true
end

local function release(value, actor)
    local existing = value and reservations[value]
    if existing and existing.actor == actor then reservations[value] = nil end
end

-- An unfinished camp book belongs in the reader's pack between quiet pauses,
-- including a journey. A finished copy goes back to its shelf when the reader
-- is in reach; otherwise ordinary literature logistics shelves it later.
local function returnBorrowedReadingItem(actor, activity)
    if not activity or activity.borrowedReading ~= true or not activity.item then return true end
    local utility = U()
    local loan = select(1, utility.call(activity.item, "getModData"))
    loan = type(loan) == "table" and loan.SC_BookLoan or nil
    if type(loan) == "table" and loan.finished ~= true then
        if not activity.recipeReading then return true end
        -- Recipe magazines have no partial page progress to retain.
        -- An interrupted copy can go straight back to the shelf too.
        loan.finished = true
    end
    local source = activity.borrowedFrom
    local inventory = utility.inventory(actor)
    if source and utility.inventoryContains(source, activity.item) then
        activity.borrowedReading = false
        if type(loan) == "table" then
            local modData = select(1, utility.call(activity.item, "getModData"))
            if type(modData) == "table" then modData.SC_BookLoan = nil end
        end
        return true
    end
    if not source or not inventory or not utility.inventoryContains(inventory, activity.item) then
        debugTrace(actor, "borrow_return_blocked", activity, "borrowed_book_unavailable")
        return false
    end
    local atSource = activity.borrowedOwner ~= nil
        and utility.directInteractionAccess(actor, activity.borrowedOwner)
    if atSource ~= true then
        -- Cancellation may happen after danger or a new order has pulled the
        -- reader away.  Keeping the exact book on the actor is lossless;
        -- teleporting it through a wall back into its shelf is not.
        debugTrace(actor, "borrow_return_blocked", activity,
            "borrowed_book_source_not_in_reach")
        return false
    end
    local returned, reason = utility.transferItemVerified(inventory, source, activity.item)
    if returned == true then
        activity.borrowedReading = false
        local modData = select(1, utility.call(activity.item, "getModData"))
        if type(modData) == "table" then modData.SC_BookLoan = nil end
        return true
    end
    debugTrace(actor, "borrow_return_blocked", activity, reason or "borrowed_book_return_failed")
    return false
end

local function nativeBedPoseObserved(actor, activity)
    local utility = U()
    if utility.call(actor, "isOnBed") == true then return true end
    return utility.call(actor, "isSittingOnFurniture") == true
        and utility.call(actor, "getSitOnFurnitureObject") == activity.object
end

local function rememberBedExit(actor, activity, reason)
    if not activity or Activities.activityPosture(activity) ~= "bed"
        or activity.bedExitRecorded == true then return end
    local native = SC.NativeActions
    if not native or type(native.rememberBedExit) ~= "function" then return end
    local started = type(native.bedEntryStarted) == "function" and native.bedEntryStarted(actor)
    if not (activity.furnitureEntered or activity.bedPoseObserved or activity.sleepStarted or started
        or activity.actionAccepted and nativeBedPoseObserved(actor, activity)) then return end

    local utility = U()
    local x, y, z = utility.position(utility.squareOf(activity.object) or activity.square)
    local location = x and string.format("%d,%d,%d", math.floor(x), math.floor(y), math.floor(z or 0)) or "unknown"
    local sprite = utility.call(activity.object, "getSprite")
    local bed = utility.call(sprite, "getName") or "unknown"
    local phase = activity.sleepStarted and "asleep" or activity.furnitureEntered and "awake" or "entering"
    local report = string.format("[LivingFellows][bed_exit] actor=%s bed=%s at=%s phase=%s reason=%s",
        tostring(utility.idOf(actor) or "unknown"), tostring(bed), location, phase,
        (tostring(reason or "downtime_cancelled"):gsub("[%s]+", "_")))
    local detail = activity.bedExitDetail
    if type(detail) == "string" and detail ~= "" then
        report = report .. " detail=" .. (detail:sub(1, 180):gsub("[%c%s]+", "_"))
    end
    native.rememberBedExit(actor, report)
    activity.bedExitRecorded = true
end

-- Native actions may observe a lost bed pose or start urgent get-up before
-- the downtime supervisor reaches its cancellation callback.
function Downtime.noteNativeBedExit(actor, reason)
    local state = states[actor]
    rememberBedExit(actor, state and state.active, reason)
end

local function releaseActivity(actor, activity, reason)
    if not activity then return end
    local definition = activity.definition
    if definition == nil then definition = Activities.bindActivity(activity).definition end
    local effects = definition and definition.releaseEffects
    if effects and effects.beforeReservations then effects.beforeReservations(actor, activity, reason) end
    local restPosture = definition and definition.restPosture
    -- Getting up from a seat may earn a stretch (SCGestures), once per sit.
    if restPosture
        and activity.preserveSeating ~= true
        and activity.actionAccepted == true and not activity.stoodUpNoted
        and SC.Gestures and type(SC.Gestures.noteStoodUp) == "function" then
        activity.stoodUpNoted = true
        pcall(SC.Gestures.noteStoodUp, actor, U().nowMs())
    end
    if restPosture and activity.preserveSeating ~= true
        and SC.NativeActions and type(SC.NativeActions.leaveSeating) == "function" then
        pcall(SC.NativeActions.leaveSeating, actor)
    end
    returnBorrowedReadingItem(actor, activity)
    release(activity.object, actor)
    release(activity.craftSurface, actor)
    release(activity.watchSquare, actor)
    release(activity.item, actor)
    release(activity.material, actor)
    if activity.scraps then
        for _, item in ipairs(activity.scraps) do release(item, actor) end
    end
    for _, item in ipairs(activity.nativeInputs or {}) do release(item, actor) end
    for _, segment in ipairs(activity.bedSegments or {}) do release(segment, actor) end
end

-- Threats that combat has just judged out of reach (a zombie behind the base
-- fence) do not stop idle life; anything close, attacking, human or
-- surrounding does (SCCombat.onlyUnreachableThreats).
local function dangerPresent(snapshot, actor, now)
    if type(snapshot) ~= "table" then return false end
    local state = actor and states[actor]
    local activity = state and state.active
    if Activities.activityPosture(activity) == "bed" and activity.sleepStarted == true then
        -- Eyes shut. A sleeper wakes to being attacked, to a zombie it can
        -- hear right beside it, or to one thumping on a door or window
        -- nearby; the camp alarm wakes it with a shout (SCBaseAlert).
        if (snapshot.immediateCount or 0) > 0 then return true end
        for _, heard in ipairs(type(snapshot.heardThreats) == "table"
            and snapshot.heardThreats or {}) do
            if heard.distanceBand == "very_close"
                or (heard.distanceBand == "near" and (tonumber(heard.activity) or 0) >= 3) then
                return true
            end
        end
        return false
    end
    if (snapshot.immediateCount or 0) > 0
        or (snapshot.player and snapshot.player.danger or 0) > 0 then
        return true
    end
    if (snapshot.threatCount or 0) == 0 then return false end
    local combat = SC.Combat
    if actor == nil or type(combat) ~= "table"
        or type(combat.onlyUnreachableThreats) ~= "function" then
        return true
    end
    local ok, unreachable = pcall(combat.onlyUnreachableThreats, actor, snapshot, now)
    return not (ok and unreachable == true)
end

local function objectOpen(object)
    local value, ok = U().call(object, "IsOpen")
    if ok then return value == true end
    value, ok = U().call(object, "isOpen")
    return ok and value == true
end

local function windowCurtain(window)
    -- IsoWindow exposes HasCurtains in Build 42. A missing lookup used to
    -- treat every covered window as clear and let the watch begin through it.
    return select(1, U().call(window, "HasCurtains"))
end

local function isCurtain(object)
    local utility = U()
    if utility.instanceOf(object, "IsoCurtain") then return true end
    local objectType, typeOk = utility.call(object, "getType")
    local name, nameOk = utility.call(object, "getName")
    local textValue = string.lower(
        (typeOk and tostring(objectType) or "") .. " " .. (nameOk and tostring(name) or "")
    )
    return string.find(textValue, "curtain", 1, true) ~= nil
end

local function worldHour()
    if type(getGameTime) ~= "function" then return 12 end
    local ok, gameTime = pcall(getGameTime)
    if not ok or not gameTime then return 12 end
    local hour, hourOk = U().call(gameTime, "getHour")
    if hourOk and type(hour) == "number" then return hour end
    return 12
end

local orderAllowsIdle

local function roomsShareBuilding(actorRoom, candidateRoom)
    if actorRoom == candidateRoom then return true end
    local actorBuilding, actorBuildingOk = U().call(actorRoom, "getBuilding")
    local candidateBuilding, candidateBuildingOk = U().call(candidateRoom, "getBuilding")
    return actorBuildingOk and candidateBuildingOk and actorBuilding ~= nil
        and actorBuilding == candidateBuilding
end

local function sameBuilding(actorSquare, candidateSquare)
    local actorRoom, actorRoomOk = U().call(actorSquare, "getRoom")
    local candidateRoom, candidateRoomOk = U().call(candidateSquare, "getRoom")
    if not actorRoomOk or not candidateRoomOk or actorRoom == nil or candidateRoom == nil then
        return false
    end
    return roomsShareBuilding(actorRoom, candidateRoom)
end

local function campFloorRoute(source, destination)
    return SC.BaseLife and type(SC.BaseLife.allowsFloorTransit) == "function"
        and SC.BaseLife.allowsFloorTransit(source, destination,
            { workCampOnly = true }) == true
end

local function campWorkContext(source, destination)
    if not source or not destination then return false end
    if U().sameFloor(source, destination) then
        return sameBuilding(U().squareOf(source), U().squareOf(destination))
    end
    return campFloorRoute(source, destination)
end

local function onCampStairs(actor)
    local nav = SC.Navigation and type(SC.Navigation.peek) == "function"
        and SC.Navigation.peek(actor) or nil
    local lease = nav and nav.nativeLease or nil
    if not lease or lease.affordance ~= "multi_level"
        or lease.workCampOnly ~= true then return false end
    return (SC.Navigation._betweenFloorHeights
            and SC.Navigation._betweenFloorHeights(actor))
        or (SC.BaseLife and type(SC.BaseLife.admitsStairTransit) == "function"
            and SC.BaseLife.admitsStairTransit(U().squareOf(actor), lease))
        or (SC.Navigation.isCampStairLanding
            and SC.Navigation.isCampStairLanding(actor))
end

local function campWorkActorPresent(actor)
    return SC.BaseLife and type(SC.BaseLife.isInside) == "function"
        and (SC.BaseLife.isInside(actor) == true or onCampStairs(actor))
end

local function curtainCooling(state, object, now)
    local expiry = state.curtainRetryAt and state.curtainRetryAt[object]
    return expiry ~= nil and now < expiry
end

local function coolCurtain(state, object, now, failed)
    if not object then return end
    state.curtainRetryAt = state.curtainRetryAt or setmetatable({}, { __mode = "k" })
    local cooldown = U().config("curtainCooldownMs")
    state.curtainRetryAt[object] = now + (failed and math.max(120000, cooldown) or cooldown)
end

local function nearbyCurtain(actor, desiredOpen, state, now)
    local utility = U()
    local x, y, z = utility.position(actor)
    if not x then return nil end
    local actorSquare = utility.squareOf(actor)
    local radius = math.max(1, math.min(8,
        math.floor(utility.config("curtainSearchRadius"))))
    local squareBudget = math.max(9, math.min(289,
        math.floor(utility.config("curtainSearchSquareBudget"))))
    local objectBudget = math.max(48, math.min(256,
        math.floor(utility.config("curtainSearchObjectBudget"))))
    local inspected = 0
    local squaresInspected = 0
    for distance = 0, radius do
        for dx = -distance, distance do
            for dy = -distance, distance do
                if math.max(math.abs(dx), math.abs(dy)) == distance then
                    squaresInspected = squaresInspected + 1
                    if squaresInspected > squareBudget then return nil end
                    local square = utility.gridSquare(x + dx, y + dy, z)
                    local found
                    if sameBuilding(actorSquare, square) then
                        utility.squareObjects(square, function(object)
                            inspected = inspected + 1
                            if inspected > objectBudget then return false end
                            if isCurtain(object) and objectOpen(object) ~= desiredOpen
                                and not curtainCooling(state, object, now) then
                                found = object
                                return false
                            end
                        end, math.max(0, objectBudget - inspected))
                    end
                    if found then return found, square end
                    if inspected >= objectBudget then return nil end
                end
            end
        end
    end
    return nil
end

local function clearCurtainTask(actor, state)
    local task = state and state.curtainTask or nil
    if not task then return false end
    release(task.object, actor)
    state.curtainTask = nil
    return true
end

local function processCurtainTask(actor, state, commands, snapshot, now)
    local task = state.curtainTask
    if not task then return false, false, "no_curtain_task" end
    if dangerPresent(snapshot, actor, now) or (commands.commandSerial or 0) ~= task.commandSerial then
        clearCurtainTask(actor, state)
        return true, false, "curtain_task_cancelled"
    end
    if now >= (task.expiresAt or 0) then
        coolCurtain(state, task.object, now, true)
        clearCurtainTask(actor, state)
        return true, false, "curtain_approach_timeout"
    end
    local square = U().squareOf(task.object)
    if not square or not isCurtain(task.object) then
        clearCurtainTask(actor, state)
        return true, false, "curtain_target_changed"
    end
    if objectOpen(task.object) == task.desiredOpen then
        clearCurtainTask(actor, state)
        return true, true, task.desiredOpen and "curtain_already_open" or "curtain_already_closed"
    end
    if not reserve(task.object, actor, now) then
        clearCurtainTask(actor, state)
        return true, false, "curtain_reserved"
    end
    local access, targets = U().directInteractionAccess(actor, task.object)
    if not access then
        if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
            clearCurtainTask(actor, state)
            return true, false, "navigation_unavailable"
        end
        -- A curtain's own square can be the only usable indoor side of its
        -- window. Other candidates must pass Navigation's direct-access edge
        -- check, so the actor never stops across a wall from the curtain.
        if U().isSquareFree(square) and sameBuilding(U().squareOf(actor), square) then
            targets[#targets + 1] = square
        end
        if #targets == 0 then
            coolCurtain(state, task.object, now, true)
            clearCurtainTask(actor, state)
            return true, false, "curtain_no_access_square"
        end
        local mode = commands.combatDoctrine == "stealth" and "sneak" or "walk"
        local accepted, reason = SC.Navigation.requestAny(actor, targets, mode, {
            action = "approach_interaction",
            object = task.object,
            environmentalTask = "curtain",
            requireSameSquare = true,
            nativeNearest = true,
        })
        if not accepted or reason == "arrived" then
            coolCurtain(state, task.object, now, true)
            clearCurtainTask(actor, state)
            return true, false, reason == "arrived" and "curtain_access_mismatch"
                or reason or "curtain_approach_rejected"
        end
        return true, true, "approaching_curtain"
    end
    if not SC.Navigation or type(SC.Navigation.interact) ~= "function" then
        clearCurtainTask(actor, state)
        return true, false, "navigation_unavailable"
    end
    local accepted, reason = SC.Navigation.interact(actor, task.object,
        task.desiredOpen and "open_curtain" or "close_curtain")
    coolCurtain(state, task.object, now, not accepted)
    clearCurtainTask(actor, state)
    if not accepted then return true, false, reason or "curtain_interaction_rejected" end
    return true, true, task.desiredOpen and "curtain_opened" or "curtain_closed"
end

-- Bounded environmental behavior: search only the current building, cap both
-- visited squares and objects, reserve the chosen curtain, then use ordinary
-- Navigation so the NPC must physically approach it before toggling it.
function Downtime.considerCurtain(actor, snapshot, current, player)
    local utility = U()
    if not utility.isValidActor(actor) then return false, false, "invalid_actor" end
    local now = current or utility.nowMs()
    local commands = commandState(actor)
    local state = stateFor(actor)
    if state.curtainTask then
        return processCurtainTask(actor, state, commands, snapshot, now)
    end
    if dangerPresent(snapshot, actor, now) or not orderAllowsIdle(commands, actor, player) then
        return false, false, "curtain_unsafe_or_busy"
    end
    local interval = utility.config("curtainDecisionIntervalMs")
    if not utility.isDue(actor, "downtime_curtain", interval, now) then
        return false, false, "curtain_deferred"
    end
    local actorSquare = utility.squareOf(actor)
    local room, roomOk = utility.call(actorSquare, "getRoom")
    local indoors = roomOk and room ~= nil
    if not indoors then return false, false, "curtain_not_indoors" end
    local hour = worldHour()
    local night = hour >= 20 or hour < 6
    local desiredOpen
    local stealth = commands.combatDoctrine == "stealth" or commands.moveMode == "sneak"
        or commands.holdFire == true
    local phase = math.floor(now / math.max(1, interval))
    local baseSeed = utility.stableHash(utility.idOf(actor) .. ":curtain")
    local mixedSeed = (baseSeed + (phase % 2147483647) * 1103515245) % 2147483647
    local roll = math.floor(mixedSeed / 65536) % 10
    if night then
        desiredOpen = false
    elseif stealth then
        -- A stealth companion sometimes spends safe downtime improving
        -- concealment, but never reverses it by opening a curtain.
        if roll <= 3 then desiredOpen = false end
    elseif roll == 0 then
        desiredOpen = false
    elseif roll == 1 then
        desiredOpen = true
    end
    if desiredOpen == nil then return false, false, "curtain_not_useful" end
    local curtain, curtainSquare = nearbyCurtain(actor, desiredOpen, state, now)
    if not curtain then return false, false, "no_curtain_change" end
    if not reserve(curtain, actor, now) then
        return true, false, "curtain_reserved"
    end
    state.curtainTask = {
        object = curtain,
        square = curtainSquare,
        desiredOpen = desiredOpen,
        commandSerial = commands.commandSerial or 0,
        startedAt = now,
        expiresAt = now + (utility.config("curtainTaskTimeoutMs")),
    }
    return processCurtainTask(actor, state, commands, snapshot, now)
end

local function travellingPassenger(actor, player)
    if not actor or not player then return false end
    local utility = U()
    local vehicle = select(1, utility.call(actor, "getVehicle"))
    if vehicle == nil or vehicle ~= select(1, utility.call(player, "getVehicle")) then
        return false
    end
    if select(1, utility.call(vehicle, "isDriver", actor)) == true
        or select(1, utility.call(vehicle, "getDriver")) == actor then return false end
    return true
end

-- A borrowed inventory or medical hold is a separate token. The saved order
-- returned by Commands.peek can still be Stay or Guard while that token is held.
local function heldForPlayer(commands, actor)
    if commands.temporaryStay then return true end
    if not actor then return false end
    if SC.Commands and SC.Commands.isTemporaryStay and SC.Commands.isTemporaryStay(actor) then return true end
    local visit = SC.MedicalUI and SC.MedicalUI.current and SC.MedicalUI.current()
    return visit ~= nil and visit.actor == actor
end

orderAllowsIdle = function(commands, actor, player, snapshot)
    if not commands.recruited or heldForPlayer(commands, actor) then return false end
    if commands.order == "stay" or commands.order == "guard" then return true end
    if commands.order == "base_duty" then
        -- An outdoor work zone is a place to perform its job, not a new camp
        -- lounge. If the return route stalls, keep retrying it rather than
        -- accepting lower-priority sitting outside the marked area.
        return SC.BaseLife and type(SC.BaseLife.isInside) == "function"
            and SC.BaseLife.isInside(actor) == true
    end
    if commands.order == "follow" and player then
        if travellingPassenger(actor, player) then return true end
        if select(1, U().call(player, "isMoving")) == true then return false end
        local indoors = type(snapshot) == "table" and snapshot.indoors == true
        if not indoors then
            local square = U().squareOf(actor)
            local room, roomOk = U().call(square, "getRoom")
            indoors = roomOk and room ~= nil
        end
        if not indoors then
            local active = states[actor] and states[actor].active
            local habit = SC.Habits and SC.Habits.handles(active) and active.fight
            if not habit and not (SC.Habits and SC.Habits.canPauseInField(actor, snapshot, U().nowMs())) then
                return false
            end
        end
        local distance = U().distance(actor, player)
        return distance <= math.max(3, (commands.followDistance or 3) + 1.5)
    end
    return false
end

local function followPauseReady(actor, player, commands, state, current)
    if commands.order ~= "follow" or travellingPassenger(actor, player) then
        state.followLeader, state.followStillSince, state.followMovingAt = nil, nil, nil
        state.followPauseReason = nil
        return true
    end
    if not player then state.followPauseReason = "leader_missing" return false end
    local x, y, z = U().position(player)
    if x == nil or y == nil then state.followPauseReason = "leader_position_missing" return false end
    local changed = state.followLeader ~= player
    local shifted = not changed and state.followLeaderX ~= nil
        and ((x-state.followLeaderX)^2 + (y-state.followLeaderY)^2 > 0.04
            or math.floor(z or 0) ~= math.floor(state.followLeaderZ or 0))
    local moving = select(1, U().call(player, "isMoving")) == true or shifted
    if changed or moving then
        state.followLeader = player
        state.followLeaderX, state.followLeaderY, state.followLeaderZ = x, y, z
        state.followStillSince = current
    end
    if moving then state.followMovingAt = current end
    if moving or state.followMovingAt == current then
        state.followPauseReason = "leader_moving"
        return false
    end
    state.followStillSince = state.followStillSince or current
    if not state.active and current-state.followStillSince
        < (U().config("followSitDelayMs")) then
        state.followPauseReason = "leader_pause_too_short"
        return false
    end
    state.followPauseReason = "leader_settled"
    return true
end

-- Also polled by Decision when no downtime token remains: a completed Read
-- can still be seated, and a formation hold need not request a new path.
function Downtime.resumeFollow(actor, player, snapshot, current)
    local state = actor and states[actor]
    if not state then return false end
    local commands = commandState(actor)
    if commands.order ~= "follow" or travellingPassenger(actor, player) then return false end
    local service = SC.ActionSupervisor
    local token = service and type(service.current) == "function" and service.current(actor)
    if token and token.owner ~= "downtime" then return false end
    if state.exitingRest then return Downtime.cancel(actor, "standing_from_rest") end
    local ready = followPauseReady(actor, player, commands, state, current or U().nowMs())
    if not ready and state.followPauseReason == "leader_moving"
        and (state.active or state.curtainTask or state.passiveFollowSeat) then
        return Downtime.cancel(actor, "leader_moving")
    end
    return false
end

local function isLiterature(item)
    local utility = U()
    local category, categoryOk = utility.call(item, "getCategory")
    if categoryOk and tostring(category) == "Literature" then return true end
    local itemType = string.lower(utility.itemType(item))
    return string.find(itemType, "book", 1, true) ~= nil
        or string.find(itemType, "magazine", 1, true) ~= nil
end

local function readingProgress(actor, item)
    local utility = U()
    local pageValue = select(1, utility.call(item, "getNumberOfPages"))
    local pages = tonumber(pageValue) or 0
    if pages <= 0 then return 0, 0 end
    local fullType = utility.itemType(item)
    local nativeValue = select(1, utility.call(actor, "getAlreadyReadPages", fullType))
    local native = tonumber(nativeValue) or 0
    local data = select(1, utility.call(actor, "getModData"))
    local saved = type(data) == "table" and type(data.SC_ReadingPages) == "table"
        and tonumber(data.SC_ReadingPages[fullType]) or 0
    return math.min(pages, math.max(0, native, saved)), pages
end

-- Match the player's literature menu: Illiterate survivors may look at
-- pictures, while a skill book is useful only for the reader's current level.
-- Recheck this at completion because traits or skill levels can change during
-- an animation; unreadable pages must never enter the saved reading ledger.
local function readingEligible(actor, item)
    if not isLiterature(item) or SC.Custody and SC.Custody.noteProtected(item) then return false, nil end
    local utility = U()
    if type(CharacterTrait) == "table" and CharacterTrait.ILLITERATE ~= nil then
        local illiterate, known = utility.call(actor, "hasTrait", CharacterTrait.ILLITERATE)
        if known and illiterate == true then
            local tags = ItemTag
            local pictureBook = tags and tags.PICTUREBOOK or "PICTUREBOOK"
            local picture = tags and tags.PICTURE or "PICTURE"
            if not utility.itemHasTag(item, pictureBook)
                and not utility.itemHasTag(item, picture) then
                return false, nil
            end
        end
    end
    local skill = select(1, utility.call(item, "getSkillTrained"))
    local trained = type(SkillBook) == "table" and SkillBook[skill] or nil
    if trained then
        local lowerValue = select(1, utility.call(item, "getLvlSkillTrained"))
        local upperValue = select(1, utility.call(item, "getMaxLevelTrained"))
        local levelValue = select(1, utility.call(actor, "getPerkLevel", trained.perk))
        local lower, upper, level = tonumber(lowerValue), tonumber(upperValue),
            tonumber(levelValue)
        if not lower or not upper or not level or lower > level + 1
            or upper < level + 1 then return false, trained end
    end
    return true, trained
end

local function readingLightAvailable(actor)
    if SC.Lighting and SC.Lighting.canRead then return SC.Lighting.canRead(actor) end
    return select(1, U().call(actor, "tooDarkToRead")) ~= true
end

local function literatureUseful(actor, item)
    if not readingEligible(actor, item) then return false end
    local read, pages = readingProgress(actor, item)
    return pages > 0 and read < pages
end

local function noteBookPages(actor, activity, before, after, total)
    activity.fact.pagesBefore, activity.fact.pagesAfter = before, after
    activity.fact.pagesTotal = total
    activity.fact.finishedBook = after >= total
    local data = select(1, U().call(activity.item, "getModData"))
    local loan = type(data) == "table" and data.SC_BookLoan or nil
    if type(loan) == "table" and loan.actorId == U().idOf(actor) and activity.fact.finishedBook then
        loan.finished = true
    end
end

-- Non-skill paged literature from older content retains its quiet chapter.
-- Skill books only get pages and XP multipliers from the stock timed action.
local function finishOtherLiterature(actor, activity)
    local utility, item = U(), activity.item
    local inventory = utility.inventory(actor)
    if item == nil or inventory == nil or not utility.inventoryContains(inventory, item) then
        return false
    end
    local eligible, trained = readingEligible(actor, item)
    if not eligible or trained then return false end
    local before, pages = readingProgress(actor, item)
    if pages <= 0 or before >= pages then return false end
    local after = math.min(pages, before + math.max(1, math.floor(pages / 20)))
    local fullType = utility.itemType(item)
    local data = select(1, utility.call(actor, "getModData"))
    if type(data) ~= "table" then return false end
    data.SC_ReadingPages = type(data.SC_ReadingPages) == "table" and data.SC_ReadingPages or {}
    data.SC_ReadingPages[fullType] = after
    utility.call(actor, "setAlreadyReadPages", fullType, after)
    utility.call(item, "setAlreadyReadPages", after)
    noteBookPages(actor, activity, before, after, pages)
    if activity.fact.finishedBook then utility.call(actor, "ReadLiterature", item) end
    return true
end

function RecipeReading.useful(actor, item, budget)
    if not budget or budget.remaining <= 0 or not isLiterature(item)
        or SC.Custody and SC.Custody.noteProtected(item) then return false end
    budget.remaining = budget.remaining - 1
    if not readingEligible(actor, item) then return false end
    local native = SC.TrapCraftWork
    local names = native.recipeLiterature(actor, item)
    if names and budget.preferTraps then
        for _, name in ipairs(names) do
            if native.isTrapRecipe(name) then return true, true end
        end
    end
    return names ~= nil
end

local function readActivity(actor, items, recipeBudget)
    if not readingLightAvailable(actor) then return nil end
    local utility = U()
    local recipe, loaned, ordinary
    local offset = recipeBudget and recipeBudget.offset or 0
    for index = 1, #items do
        local item = items[(index - 1 + offset) % #items + 1]
        local learnsRecipe, trapRecipe = RecipeReading.useful(actor, item, recipeBudget)
        if learnsRecipe or literatureUseful(actor, item) then
            local activity = {
                kind = "read",
                score = 34,
                item = item,
                recipeReading = learnsRecipe or nil,
                trapRecipeReading = trapRecipe or nil,
                fact = { activity = "read", itemType = utility.itemType(item) },
            }
            local data = select(1, utility.call(item, "getModData"))
            local loan = type(data) == "table" and data.SC_BookLoan or nil
            if learnsRecipe then
                activity.score = 53
                activity.fact.borrowedFromCamp = type(loan) == "table"
                    and loan.actorId == utility.idOf(actor) or nil
                if trapRecipe or not recipeBudget.preferTraps then return activity end
                recipe = recipe or activity
            elseif type(loan) == "table" and loan.actorId == utility.idOf(actor) then
                activity.fact.borrowedFromCamp = true
                activity.score = 38
                loaned = loaned or activity
            else
                ordinary = ordinary or activity
            end
        end
    end
    return recipe or loaned or ordinary
end

function Downtime.canReadOnTrip(actor, player)
    local utility = U()
    if not travellingPassenger(actor, player) then return false end
    return readActivity(actor, utility.inventoryItems(utility.inventory(actor), 100)) ~= nil
end

function Downtime.hasBookToDiscuss(actor)
    if not actor then return false end
    local utility = U()
    for _, item in ipairs(utility.inventoryItems(utility.inventory(actor), 100)) do
        if readingEligible(actor, item) then return true end
    end
    return false
end

function RecipeReading.shelfItems(container, storage, limit, budget)
    local utility = U()
    if not budget or budget.remaining <= 0 then return utility.inventoryItems(container, limit) end
    local list, readable = utility.call(container, "getItems")
    local count = readable and utility.listSize(list) or 0
    if count == 0 then return utility.inventoryItems(container, limit) end
    local cursor = (budget.shelfCursors[storage] or budget.shelfStart or 0) % count
    local result, positions = {}, {}
    local function add(item, index)
        result[#result + 1], positions[#positions + 1] = item, (index + 1) % count
    end
    limit = math.min(count, limit)
    local span = math.min(limit, count - cursor)
    utility.each(list, span, add, cursor)
    if span < limit then utility.each(list, limit - span, add, 0) end
    return result, positions
end

-- A resident should use the books the camp actually owns, not stand beside a
-- marked bookshelf because its personal inventory happens to be empty. The
-- scan is base-only, close-range and globally bounded per decision. Reserves
-- and personal/work-cargo ownership are honoured before offering the exact
-- book as a downtime resource.
local function campReadingActivity(actor, recipeBudget, recipesOnly)
    if not readingLightAvailable(actor) then return nil end
    local utility = U()
    local base = SC.BaseLife
    if not base or type(base.isInside) ~= "function"
        or type(base.storageRows) ~= "function"
        or type(base.resolveContainer) ~= "function"
        or base.isInside(actor) ~= true then return nil end
    local radius = utility.config("campReadingStorageRadius")
    local storageLimit = math.max(1,
        math.floor(utility.config("campReadingStorageBudget")))
    local remaining = math.max(1,
        math.floor(utility.config("campReadingItemBudget")))
    if recipesOnly then
        storageLimit, remaining = math.min(storageLimit, 2), math.min(remaining, 24)
    end
    -- Dedicated library storage is searched first, so a camp with many marked
    -- containers cannot exhaust this bounded scan before reaching its shelf.
    local storages, seen = {}, {}
    local function append(rows)
        local count = #(rows or {})
        local offset = recipeBudget and recipeBudget.storageOffset or 0
        for index = 1, count do
            local storage = rows[(index - 1 + offset) % count + 1]
            local key = storage.id or storage
            if not seen[key] then
                seen[key] = true
                storages[#storages + 1] = storage
            end
        end
    end
    append(base.storageRows("literature", true))
    append(base.storageRows(nil, true))
    local inspected, recipe, ordinary = 0, nil, nil
    for _, storage in ipairs(storages) do
        inspected = inspected + 1
        if inspected > storageLimit or remaining <= 0 then break end
        if recipesOnly and recipeBudget.remaining <= 0 then break end
        local container, object = base.resolveContainer(storage)
        local crossFloor = object and not utility.sameFloor(actor, object)
        if container and object
            and (not crossFloor or campFloorRoute(actor, object))
            and utility.distance(actor, object)
                <= (crossFloor and math.max(radius, 16) or radius) then
            local items, positions = RecipeReading.shelfItems(container, storage, remaining, recipeBudget)
            remaining = remaining - #items
            local counts = {}
            for _, item in ipairs(items) do
                local itemType = utility.itemType(item)
                counts[itemType] = (counts[itemType] or 0) + 1
            end
            for index, item in ipairs(items) do
                if positions and recipeBudget.remaining > 0 then
                    recipeBudget.shelfCursors[storage] = positions[index]
                end
                local itemType = utility.itemType(item)
                local perType = type(storage.reserves) == "table"
                    and tonumber(storage.reserves[itemType]) or nil
                local reserveCount = math.max(0, math.floor(perType
                    or tonumber(storage.reserve) or 0))
                local protected = SC.PersonalItems
                    and type(SC.PersonalItems.isProtected) == "function"
                    and SC.PersonalItems.isProtected(item, actor, "camp_reading_borrow")
                if counts[itemType] > reserveCount and not protected then
                    local learnsRecipe, trapRecipe = RecipeReading.useful(actor, item, recipeBudget)
                    if learnsRecipe or not recipesOnly and not ordinary
                        and literatureUseful(actor, item) then
                        local activity = {
                            kind = "read",
                            score = learnsRecipe and 51 or 32,
                            item = item,
                            recipeReading = learnsRecipe or nil,
                            trapRecipeReading = trapRecipe or nil,
                            object = object,
                            square = utility.squareOf(object),
                            borrowedFrom = container,
                            borrowedOwner = object,
                            borrowedStorageId = storage.id,
                            originSquare = utility.squareOf(actor),
                            crossFloor = crossFloor,
                            fact = { activity = "read", itemType = itemType,
                                borrowedFromCamp = true },
                        }
                        if not recipeBudget or trapRecipe
                            or learnsRecipe and not recipeBudget.preferTraps then return activity end
                        if learnsRecipe then recipe = recipe or activity else ordinary = activity end
                    end
                    if recipeBudget and recipeBudget.remaining <= 0
                        and (recipe or ordinary or recipesOnly) then return recipe or ordinary end
                end
            end
        end
    end
    return recipe or ordinary
end

function RecipeReading.budget(actor)
    local native, base = SC.TrapCraftWork, SC.BaseLife
    if not SC.NativeActions or not native or type(native.recipeLiterature) ~= "function"
        or not base or type(base.isInside) ~= "function" or base.isInside(actor) ~= true then return nil end
    local hours = gameHours()
    if not hours then return nil end
    local state = stateFor(actor)
    if not state.nextRecipeReadingHour then
        local seed = tostring(U().idOf(actor) or actor) .. ":recipe_reading"
        state.nextRecipeReadingHour = hours
            + math.abs(tonumber(U().stableHash(seed)) or 0) % 360 / 60
    end
    if hours < state.nextRecipeReadingHour then return nil end
    if not readingLightAvailable(actor) then
        -- Retry after the light changes without spending today's bounded scan.
        state.nextRecipeReadingHour = hours + 0.25
        return nil
    end
    state.nextRecipeReadingHour = hours + 24
    state.recipeShelfCursors = state.recipeShelfCursors or setmetatable({}, { __mode = "k" })
    -- This state is not saved, and a companion can respawn during a session.
    -- Rotate by world day so a reload continues through the shelves and their
    -- titles (eight per day) instead of starting again at the top.
    local day = math.floor(hours / 24)
    local resident = type(base.resident) == "function" and base.resident(U().idOf(actor)) or nil
    return { remaining = 3, offset = day * 5, storageOffset = day, shelfStart = day * 8,
        shelfCursors = state.recipeShelfCursors,
        preferTraps = resident and resident.role == "trapper"
            and type(native.isTrapRecipe) == "function" }
end

local function availableReadActivity(actor, carriedItems, allowRecipes)
    local budget = allowRecipes and RecipeReading.budget(actor)
    local carried = readActivity(actor, carriedItems, budget)
    if not budget or carried and (carried.trapRecipeReading
        or carried.recipeReading and not budget.preferTraps) then
        return carried or campReadingActivity(actor)
    end
    budget.remaining = budget.remaining + 5
    local shelf = campReadingActivity(actor, budget, carried ~= nil)
    if carried and carried.recipeReading and not (shelf and shelf.trapRecipeReading) then
        return carried
    end
    return shelf or carried
end

local function repairActivity(actor, items)
    return SC.NativeCareActions and SC.NativeCareActions.repairCandidate(actor, items)
end

local function dirtyBandageActivity(actor, assessment)
    if not SC.Medical or type(SC.Medical.assess) ~= "function" then return nil end
    assessment = assessment or (SC.Medical.assessCached or SC.Medical.assess)(actor)
    -- Change a soiled dressing, or dress a wound that stopped bleeding undressed.
    if assessment and ((tonumber(assessment.dirtyBandages) or 0) > 0
        or (tonumber(assessment.openWounds) or 0) > 0 or assessment.needsMaintenance == true
        or assessment.needsProcedure == true) then
        local availableCare = SC.Medical.quietCareAvailable or SC.Medical.canReplaceDirtyBandage
        if type(availableCare) == "function" then
            local available = availableCare(actor, assessment)
            if available ~= true then return nil end
        end
        return {
            kind = "replace_bandage",
            score = 75,
            fact = { activity = "replace_bandage" },
        }
    end
    return nil
end

local function craftActivity(actor, items)
    return SC.NativeCareActions and SC.NativeCareActions.craftCandidate(actor, items)
end

local function washSourceValid(object)
    return SC.BandageWash and SC.BandageWash.worldSourceValid(object) == true
end

-- A water source a companion could not reach (a sink with no free square in
-- front of it, a blocked kitchen) is skipped for a while instead of being
-- picked again every downtime pulse.
-- Distance alone says nothing about reach: the square on the far side of a
-- wall is closer to a sink than the square in front of it. Every wash start
-- and every wash commit goes through the topology-aware interaction rule, so
-- proximity can never stand in for being able to touch the water.
local function washSourceInReach(actor, activity)
    local utility = U()
    local definition = Activities.current(activity)
    if definition and definition.showerInterior then
        local square=utility.squareOf(activity.object)
        local x,y=utility.position(actor)
        local sx,sy=utility.position(square)
        return square~=nil and utility.isSquareFree(square) and utility.sameSquare(actor,square)
            and x~=nil and sx~=nil and math.abs(x-sx-0.5)<0.35 and math.abs(y-sy-0.5)<0.35,
            "entering_shower"
    end
    local target = activity.object or activity.square
    if target == nil then return false, "wash_source_missing" end
    local reachable, _, reason = utility.directInteractionAccess(actor, target)
    if reachable == true then return true end
    return false, reason or "wash_source_not_in_reach"
end

local function washSourceCooling(state, object, current)
    local failed = type(state) == "table" and state.failedWashSources or nil
    local untilAt = failed and object ~= nil and failed[object] or nil
    return untilAt ~= nil and (tonumber(current) or U().nowMs()) < untilAt
end

local function coolWashSource(state, object, current)
    if type(state) ~= "table" or object == nil then return end
    state.failedWashSources = state.failedWashSources or setmetatable({}, { __mode = "k" })
    state.failedWashSources[object] = (tonumber(current) or U().nowMs())
        + (U().config("downtimeWashFailureCooldownMs"))
end

-- A sink, tub or well blocks its own square, so a wash trip walks to a free
-- square beside it with direct access instead of to the source itself (which
-- navigation rejected as an invalid destination).
local function approachWashSource(actor, activity)
    local navigation = SC.Navigation
    local definition = Activities.current(activity)
    if definition and definition.showerInterior then
        local square=U().squareOf(activity.object)
        if not square or not U().isSquareFree(square) then return false,"shower_interior_blocked" end
        if SC.NativeActions and SC.NativeActions.peekPacing and SC.NativeActions.peekPacing(actor) then
            return true,"settling_after_action"
        end
        if not navigation or not navigation.request then return false,"navigation_unavailable" end
        return navigation.request(actor,square,"walk",{
            action="move_to_water_source",targetSquare=square,
            supervisorToken=activity.supervisorToken,arrivalDistance=0.15,
            desiredDistance=0,requireSameSquare=true,continuousApproach=true,
            workCampOnly=activity.crossFloor==true,
        })
    end
    if not navigation or type(navigation.interactionTargets) ~= "function"
        or type(navigation.requestAny) ~= "function" then
        return false, "navigation_unavailable"
    end
    local targets = navigation.interactionTargets(actor, activity.object or activity.square, {
        requireDirectAccess = true,
    })
    if type(targets) ~= "table" or #targets == 0 then return false, "no_interaction_targets" end
    local accepted, status = navigation.requestAny(actor, targets, "walk", {
        action = "move_to_water_source",
        object = activity.object,
        supervisorToken = activity.supervisorToken,
        arrivalDistance = 0.6,
        workCampOnly = activity.crossFloor == true,
    })
    return accepted == true, status
end

local function nearbyWashSource(actor, skip, validator, radiusOverride, skipSameFloor)
    local utility = U()
    validator = validator or washSourceValid
    local x, y, z = utility.position(actor)
    if not x then return nil, nil end
    local radius = math.max(1, math.min(8,
        math.floor(radiusOverride or utility.config("downtimeWashRadius"))))
    for distance = 0, skipSameFloor and -1 or radius do
        for dx = -distance, distance do
            for dy = -distance, distance do
                if math.max(math.abs(dx), math.abs(dy)) == distance then
                    local square = utility.gridSquare(x + dx, y + dy, z)
                    local found
                    utility.squareObjects(square, function(object)
                        if validator(object) and not (skip and skip(object)) then
                            found = object
                            return false
                        end
                    end, 48)
                    if found then return found, square end
                end
            end
        end
    end
    local base = SC.BaseLife
    if base and type(base.active) == "function"
        and type(base.isInside) == "function"
        and base.isInside(actor) == true then
        local active = base.active()
        for _, zone in ipairs(active and active.zones or {}) do
            if zone.kind == "area" and zone.z ~= math.floor(z) then
                for cy = math.max(zone.y1, math.floor(y) - radius),
                        math.min(zone.y2, math.floor(y) + radius) do
                    for cx = math.max(zone.x1, math.floor(x) - radius),
                            math.min(zone.x2, math.floor(x) + radius) do
                        local square = utility.gridSquare(cx, cy, zone.z)
                        if square and base.isInside(square) then
                            local found
                            utility.squareObjects(square, function(object)
                                if validator(object)
                                    and not (skip and skip(object))
                                    and campFloorRoute(actor, square) then
                                    found = object
                                    return false
                                end
                            end, 48)
                            if found then return found, square end
                        end
                    end
                end
            end
        end
    end
    return nil, nil
end

-- The closest sink in map tiles may be behind an office wall. Survey all
-- usable standing tiles with one bounded multi-goal route search, then keep
-- the result briefly. The search yields with Navigation's normal frame slice;
-- optional washing never spends a whole decision frame surveying the room.
local function reachableWashSource(actor, state, skip)
    local utility, navigation = U(), SC.Navigation
    if type(state) ~= "table" or not navigation
        or type(navigation.beginPathSearch) ~= "function"
        or type(navigation.resumePathSearch) ~= "function"
        or type(navigation.interactionTargets) ~= "function" then
        local source, square = nearbyWashSource(actor, skip)
        return source, square, source and "found" or "absent"
    end
    local origin = utility.squareOf(actor)
    local x, y, z = utility.position(origin)
    if x == nil then return nil, nil, "unavailable" end
    local originKey, now = utility.squareKey(origin), utility.nowMs()
    local survey = state.washSourceSurvey
    if survey and (survey.originKey ~= originKey
        or now >= (survey.expiresAt or 0)
        or survey.source and (not washSourceValid(survey.source)
            or skip and skip(survey.source))) then
        survey, state.washSourceSurvey = nil, nil
    end
    if survey and survey.complete then return survey.source, survey.square, survey.source and "found" or "absent" end
    if not survey then
        -- A source already within direct reach needs no map survey. This also
        -- keeps routine washing responsive when the companion is at the sink.
        for dx = -1, 1 do
            for dy = -1, 1 do
                local square = utility.gridSquare(x + dx, y + dy, z)
                local found
                utility.squareObjects(square, function(object)
                    if washSourceValid(object) and not (skip and skip(object))
                        and utility.directInteractionAccess(actor, object) == true then
                        found = object
                        return false
                    end
                end, 48)
                if found then return found, square, "found" end
            end
        end
        local radius = math.max(1, math.min(8,
            math.floor(utility.config("downtimeWashRadius"))))
        survey = {
            originKey = originKey, radius = radius,
            scanIndex = 0, goals = {}, owners = {}, sourcesSeen = 0,
            expiresAt = now + 60000,
        }
        state.washSourceSurvey = survey
    end
    if survey.scanIndex ~= nil then
        local width = survey.radius * 2 + 1
        local total = width * width
        local limit = math.min(total, survey.scanIndex + 12)
        while survey.scanIndex < limit do
            local index = survey.scanIndex
            survey.scanIndex = index + 1
            local dx = math.floor(index / width) - survey.radius
            local dy = index % width - survey.radius
            local sourceSquare = utility.gridSquare(x + dx, y + dy, z)
            utility.squareObjects(sourceSquare, function(object)
                if washSourceValid(object) and not (skip and skip(object)) then
                    survey.sourcesSeen = survey.sourcesSeen + 1
                    local targets = navigation.interactionTargets(actor, object, {
                        requireDirectAccess = true,
                    })
                    for _, target in ipairs(targets) do
                        local key = utility.squareKey(target)
                        if key and not survey.owners[key] then
                            survey.goals[#survey.goals + 1] = target
                            survey.owners[key] = {
                                object = object, square = sourceSquare,
                            }
                        end
                    end
                end
            end, 48)
        end
        if survey.scanIndex < total then return nil, nil, "pending" end
        survey.scanIndex = nil
        if survey.sourcesSeen == 0 then
            -- The ordinary picker also knows how to find a sink on a marked
            -- upper floor. Keep that route available when none is on this one.
            local source, square = nearbyWashSource(actor, skip, nil, nil, true)
            survey.complete, survey.source, survey.square = true, source, square
            survey.expiresAt = now + (source and 15000 or 5000)
            return source, square, source and "found" or "absent"
        end
        if #survey.goals == 0 then
            survey.complete, survey.expiresAt = true, now + 5000
            return nil, nil, "absent"
        end
        survey.expiresAt = now + 90000
        survey.job = navigation.beginPathSearch(origin, survey.goals[1], nil, {
            actor = actor, goalSquares = survey.goals, nodeBudget = 600,
            alternatives = false,
        })
        survey.goals = nil
    end
    local status, path = navigation.resumePathSearch(survey.job, 48)
    if status == "pending" then return nil, nil, "pending" end
    local endpoint = type(path) == "table" and path[#path] or nil
    local winner = endpoint and survey.owners[utility.squareKey(endpoint)] or nil
    survey.complete, survey.job = true, nil
    survey.source = winner and winner.object or nil
    survey.square = winner and winner.square or nil
    survey.expiresAt = now + (winner and 15000 or 5000)
    if survey.source and (not washSourceValid(survey.source)
        or skip and skip(survey.source)) then
        survey.source, survey.square = nil, nil
    end
    return survey.source, survey.square, survey.source and "found" or "absent"
end

local function bodyDirt(actor)
    local visual, visualOk = U().call(actor, "getHumanVisual")
    if not visualOk or not visual then return 0 end
    local score = 0
    local ok = pcall(function()
        for index = 0, BloodBodyPartType.MAX:index() - 1 do
            local part = BloodBodyPartType.FromIndex(index)
            score = score + math.max(0, tonumber(visual:getBlood(part)) or 0)
                + math.max(0, tonumber(visual:getDirt(part)) or 0)
        end
    end)
    return ok and score or 0
end

local function showerSourceValid(object)
    if not washSourceValid(object) then return false end
    local amount = select(1, U().call(object, "getFluidAmount"))
    if (tonumber(amount) or 0) < 10 then return false end
    local sprite = select(1, U().call(object, "getSprite"))
    local properties = select(1, U().call(sprite, "getProperties"))
    local name = select(1, U().call(properties, "get", "CustomName"))
    local lowered = type(name) == "string" and string.lower(name) or ""
    local square=U().squareOf(object)
    return string.find(lowered, "shower", 1, true) ~= nil
        and square~=nil and U().isSquareFree(square)
end

local function showerRecord(actor)
    local registry = SC.Registry
    local record = registry and type(registry.byId) == "function"
        and registry.byId(U().idOf(actor)) or nil
    if not record then return nil end
    record.state = record.state or {}
    record.state.downtime = record.state.downtime or {}
    return record.state.downtime
end

local function showerActivity(actor, state, current)
    if not SC.BaseLife or SC.BaseLife.isInside(actor) ~= true then return nil end
    local hour = gameHours()
    local record = showerRecord(actor)
    if not hour or not record or hour - (record.lastShowerHour or -math.huge) < 18 then
        return nil
    end
    local parts = BloodBodyPartType and BloodBodyPartType.MAX
        and BloodBodyPartType.MAX:index() or 0
    if parts <= 0 or bodyDirt(actor) / parts < 0.35 then return nil end
    if current < (state.nextShowerSearchAt or 0) then return nil end
    local source, square = nearbyWashSource(actor, function(object)
        return washSourceCooling(state, object, current)
    end, showerSourceValid, 8)
    if not source then
        state.nextShowerSearchAt = current + 30000
        return nil
    end
    return {
        kind = "shower", score = 86, object = source, square = square,
        crossFloor = not U().sameFloor(actor, square),
        fact = { activity = "shower" },
    }
end

local function showerStartSpeech(actor)
    if not SC.Dialogue or type(SC.Dialogue.say) ~= "function" then return end
    local seed = tostring(U().idOf(actor) or actor) .. ":shower:"
        .. tostring(math.floor(gameHours() or 0))
    local topic = math.abs(tonumber(U().stableHash(seed)) or 0) % 5 == 0
        and "hygiene.shower_sing" or "hygiene.shower_start"
    pcall(SC.Dialogue.say, actor, topic)
end

local function showerClothingStep(actor, activity, restoring, immediate)
    local wardrobe=SC.HygieneClothing
    if not wardrobe then return false,"native_clothing_unavailable" end
    local ready,why
    if restoring then ready,why=wardrobe.restore(actor,activity,immediate==true)
    else ready,why=wardrobe.undress(actor,activity,{
        owns=function() return states[actor] and states[actor].active==activity end,
        valid=function() return (commandState(actor).commandSerial or 0)==activity.commandSerial
            and U().sameSquare(actor,activity.square) end,
    }) end
    local receipt=activity.hygieneWardrobe
    activity.showerClothes=receipt and receipt.rows or nil
    activity.showerPhase=receipt and (receipt.phase=="removed" and "washing" or receipt.phase)
        or (restoring and "dressed" or nil)
    return ready,why
end

local function restoreShowerClothes(actor, activity, immediate)
    return showerClothingStep(actor, activity, true, immediate)
end

local function undressForShower(actor, activity)
    return showerClothingStep(actor, activity, false, false)
end

local function itemDirt(item)
    local blood, bloodOk = U().call(item, "getBloodLevel")
    local dirt, dirtOk = U().call(item, "getDirtiness")
    if not bloodOk and not dirtOk then return 0 end
    return math.max(0, tonumber(blood) or 0) + math.max(0, tonumber(dirt) or 0)
end

local function washSemiSafe(actor, snapshot)
    local runtime = U().actorState(actor) or {}
    snapshot = snapshot or stateFor(actor).washSnapshot
        or runtime.senses and runtime.senses.current or runtime.snapshot
    if SC.Senses and type(SC.Senses.cached) == "function" then snapshot = SC.Senses.cached(actor) or snapshot end
    return type(snapshot) == "table" and SC.Medical and SC.Medical.canTreatNow
        and SC.Medical.canTreatNow(actor, snapshot) == true
end

local function hasCleanDressing(actor, entries, ignore)
    local wash = SC.BandageWash
    for _, row in ipairs(entries or {}) do
        if not (ignore and ignore[row.item]) and wash.isClean(row.item)
            and wash.isInputAllowed(actor, row.item, nil, entries) then return true end
    end
    return false
end

local function washActivity(actor, items, state, current, snapshot)
    local bodyScore = bodyDirt(actor)
    local bestItem, bestItemScore
    local wash, batch = SC.BandageWash, {}
    local entries = wash and wash.inventoryEntries(actor)
    for _, row in ipairs(entries or {}) do
        if #batch < wash.BATCH_LIMIT and wash.cleanType(row.item)
            and wash.isInputAllowed(actor, row.item, nil, entries) then batch[#batch + 1] = row.item end
    end
    for _, item in ipairs(items) do
        local protected = wash and wash.cleanType(item) ~= nil
            and not wash.isInputAllowed(actor, item, nil, entries)
        local score = not protected and itemDirt(item) or 0
        if score > 0.01 and (not bestItemScore or score > bestItemScore) then
            bestItem, bestItemScore = item, score
        end
    end
    if bodyScore <= 0.01 and not bestItem and #batch == 0 then return nil end
    local source, square, surveyStatus = reachableWashSource(actor, state, function(object)
        return washSourceCooling(state, object, current)
    end)
    local clean = entries and hasCleanDressing(actor, entries)
    local plan
    if not source and #batch > 0 and surveyStatus == "absent" and not clean and washSemiSafe(actor, snapshot) then
        plan = wash.carriedWaterPlan(actor, entries)
    end
    if #batch > 0 and (source or plan) then
        local activity = wash.makeActivity(actor, batch[1], {object=source,square=square,waterPlan=plan})
        if activity then
            activity.score, activity.washBatch, activity.washBatchIndex = clean and 74 or 85, batch, 1
            activity.washOutputs, activity.crossFloor = {}, source and not U().sameFloor(actor, square) or false
            return activity
        end
    end
    if not source then return nil end
    local crossFloor = not U().sameFloor(actor, square)
    if bodyScore > 0.01 and bodyScore * 100 >= (bestItemScore or 0) then
        return {
            kind = "wash_self", score = 48 + math.min(25, bodyScore * 5),
            object = source, square = square,
            crossFloor = crossFloor,
            fact = { activity = "wash_self" },
        }
    end
    return {
        kind = "wash_equipment", score = 40 + math.min(28, (bestItemScore or 0) * 0.2),
        object = source, square = square, item = bestItem,
        crossFloor = crossFloor,
        fact = { activity = "wash_equipment", itemType = U().itemType(bestItem) },
    }
end

local function seatingPositionCount(object)
    if type(SeatingManager) ~= "table" or type(SeatingManager.getInstance) ~= "function" then
        return 0
    end
    local ok, manager = pcall(SeatingManager.getInstance)
    if not ok or manager == nil then return 0 end
    local count, countOk = U().call(manager, "getTilePositionCount", object)
    return countOk and math.max(0, tonumber(count) or 0) or 0
end

local function restFurnitureText(value)
    return value ~= nil and string.lower(tostring(value)) or ""
end

local function hasFurnitureWord(text, word)
    for token in string.gmatch(text, "%a+") do
        if token == word or token == word .. "s" then return true end
    end
    return false
end

local function isNamedBed(value)
    local text = restFurnitureText(value)
    return hasFurnitureWord(text, "bed") or hasFurnitureWord(text, "cot")
        or hasFurnitureWord(text, "stretcher") or hasFurnitureWord(text, "bunk")
        or hasFurnitureWord(text, "mattress")
        or string.find(text, "sleeping bag", 1, true) ~= nil
end

local function furnitureKind(object)
    local utility = U()
    local sprite, spriteOk = utility.call(object, "getSprite")
    local grid
    if spriteOk and sprite then grid = select(1, utility.call(sprite, "getSpriteGrid")) end
    -- Ungridded tiles need a native seating entry. A gridded bed can
    -- still qualify through its bed metadata with zero seating positions.
    local positions
    if grid == nil then
        positions = seatingPositionCount(object)
        if positions <= 0 then return nil end
    end
    local name, nameOk = utility.call(object, "getName")
    local namedBed = isNamedBed(nameOk and name or nil)
    if spriteOk and sprite then
        local spriteName, spriteNameOk = utility.call(sprite, "getName")
        local loweredSprite = spriteNameOk and restFurnitureText(spriteName) or ""
        local properties, propertiesOk = utility.call(sprite, "getProperties")
        if propertiesOk and properties then
            local customName, customNameOk = utility.call(properties, "get", "CustomName")
            local groupName, groupNameOk = utility.call(properties, "get", "GroupName")
            -- Build 42 also gives bed-like properties to chairs and couches.
            -- Use explicit object/tile semantics to identify a physical bed;
            -- otherwise SeatingManager is the authoritative seating catalogue.
            local bedType = select(1, utility.call(properties, "get", "BedType"))
            namedBed = namedBed or isNamedBed(customNameOk and customName or nil)
                or isNamedBed(groupNameOk and groupName or nil)
                or string.find(loweredSprite, "furniture_bedding", 1, true) ~= nil
            -- A native mattress can have zero seating positions. Check its
            -- grid and BedType before falling back to the seating catalogue.
            if namedBed and bedType ~= nil
                and grid ~= nil then
                return "rest_bed"
            end
        end
    end
    -- Native seating positions distinguish real seats from decorative tiles.
    if (positions or seatingPositionCount(object)) <= 0 then return nil end
    return namedBed and "rest_bed" or "sit"
end

function Downtime.sleepPriority(object, knownKind)
    if SC.BedGeometry and type(SC.BedGeometry.sleepPriority) == "function" then
        local rank = SC.BedGeometry.sleepPriority(object)
        if rank ~= nil then return rank end
    end
    if knownKind == nil then knownKind = furnitureKind(object) end
    return Activities.posture(knownKind) == "bed" and 1 or nil
end

local function sameFurnitureContext(actorRoom, candidateSquare)
    local candidateRoom, candidateRoomOk = U().call(candidateSquare, "getRoom")
    if not candidateRoomOk then return false end
    if actorRoom == nil or candidateRoom == nil then return actorRoom == candidateRoom end
    return roomsShareBuilding(actorRoom, candidateRoom)
end

local function furnitureCooling(state, object, current)
    local failed = type(state) == "table" and state.failedFurniture or nil
    local untilAt = failed and object ~= nil and failed[object] or nil
    return untilAt ~= nil and (tonumber(current) or U().nowMs()) < untilAt
end

local function coolFurniture(state, object, current)
    if type(state) ~= "table" or object == nil then return end
    state.failedFurniture = state.failedFurniture or setmetatable({}, { __mode = "k" })
    state.failedFurniture[object] = (tonumber(current) or U().nowMs())
        + (U().config("downtimeFurnitureFailureCooldownMs"))
end

local function seatingStatus(actor)
    if SC.NativeActions and type(SC.NativeActions.seatingStatus) == "function" then
        local ok, value = pcall(SC.NativeActions.seatingStatus, actor)
        if ok and value ~= nil then return tostring(value) end
    end
    local sitting, sittingOk = U().call(actor, "isSittingOnFurniture")
    if sittingOk and sitting == true then return "furniture" end
    local onBed, bedOk = U().call(actor, "isOnBed")
    if bedOk and onBed == true then return "bed" end
    local ground, groundOk = U().call(actor, "isSitOnGround")
    if groundOk and ground == true then return "ground" end
    return "standing"
end

-- The native furniture occupied flag clears as soon as somebody stands, even
-- while their body is still in the chair's use space. Check both the seat tile
-- and its actual interaction targets before choosing or approaching it.
local function freeFurnitureAccess(actor, object)
    local utility = U()
    if utility.movingBlocker(utility.squareOf(object), actor) then
        return false, {}, "seat_spot_busy"
    end
    if SC.BedGeometry and SC.BedGeometry.sleepPriority
        and SC.BedGeometry.sleepPriority(object) == 3
        and type(SC.BedGeometry.occupant) == "function"
        and SC.BedGeometry.occupant(object, actor) then return false, {}, "seat_spot_busy" end
    if Activities.posture(furnitureKind(object)) == "bed" and SC.BedGeometry then
        local sprite = select(1, utility.call(object, "getSprite"))
        local grid = select(1, utility.call(sprite, "getSpriteGrid"))
        if grid then
            if select(1, utility.call(actor, "isOnBed")) == true
                and select(1, utility.call(actor, "getSitOnFurnitureObject")) == object then
                return true, {}, "arrived"
            end
            if type(SC.BedGeometry.occupant) == "function"
                and SC.BedGeometry.occupant(object, actor) then
                return false, {}, "seat_spot_busy"
            end
            -- Choose and approach the same safe mattress entry that the native
            -- bed action will use. Generic chair access can select a different
            -- bed half or leave a blocked bed winning every candidate scan.
            local normalized, entry = SC.BedGeometry.entry(object, actor)
            if not normalized or not entry then return false, {}, "no_interaction_targets" end
            local square = utility.gridSquare(math.floor(entry.x),math.floor(entry.y),entry.z)
            if not square then return false, {}, "no_interaction_targets" end
            return utility.sameSquare(actor,square), {square}, "bed_entry"
        end
    end
    local arrived, targets, reason = utility.directInteractionAccess(actor, object)
    local free = {}
    for _, square in ipairs(targets or {}) do
        if not utility.movingBlocker(square, actor) then
            free[#free + 1] = square
        end
    end
    if arrived and not utility.movingBlocker(utility.squareOf(actor), actor) then
        return true, free, "arrived"
    end
    if #free == 0 and #(targets or {}) > 0 then
        return false, free, "seat_spot_busy"
    end
    return false, free, reason
end

local function isChair(object)
    -- A bed (rank 1 or 2) is no chair. A sofa is.
    return furnitureKind(object) ~= nil and (Downtime.sleepPriority(object) or 3) >= 3
end

-- Is there a chair on this tile? Not the seat in a bathroom.
function Downtime.hasChair(square)
    local room = select(1, U().call(square, "getRoom"))
    local name = room and select(1, U().call(room, "getName"))
    if name and string.find(string.lower(tostring(name)), "bath", 1, true) then return false end
    local found = false
    U().squareObjects(square, function(object)
        if isChair(object) then
            found = true
            return false
        end
    end, 32)
    return found
end

-- A chair on this tile that is free now, and the tile to sit down from.
function Downtime.freeChair(actor, square, taken)
    local utility = U()
    local chair, from
    utility.squareObjects(square, function(object)
        if taken and taken[object] or not isChair(object)
            or reservationHeldByOther(object, actor, utility.nowMs())
            or select(1, utility.call(object, "isFurnitureOccupied", actor)) == true then return end
        local arrived, targets = freeFurnitureAccess(actor, object)
        if arrived or #targets > 0 then
            chair, from = object, arrived and utility.squareOf(actor) or targets[1]
            return false
        end
    end, 32)
    return chair, from
end

function Downtime._noteSleepBackup(actor, state, current, object, square, rank)
    if not rank or rank < 2 or not state.sleepSelectionBackups
        or state.sleepSelectionBackups[rank]
        or reservationHeldByOther(object, actor, current)
        or furnitureCooling(state, object, current)
        or select(1, U().call(object, "isFurnitureOccupied", actor)) == true then return end
    local reached, targets = freeFurnitureAccess(actor, object)
    if not reached and #targets == 0 then return end
    state.sleepSelectionBackups[rank] = {
        kind = "rest_bed", score = 78, object = object, square = square,
        originSquare = U().squareOf(actor), crossFloor = not U().sameFloor(actor, square),
        fact = { activity = "rest_bed" },
    }
end

local function linkedFloorFurniture(actor, state, current, seatOnly, tired,
        radius, fallback, tier)
    local utility, base = U(), SC.BaseLife
    if not base or type(base.active) ~= "function"
        or type(base.isInside) ~= "function"
        or base.isInside(actor) ~= true then return fallback end
    local active = base.active()
    local ax, ay, az = utility.position(actor)
    if not active or not ax then return fallback end
    local bedOnly = Activities.posture(seatOnly) == "bed"
    local seen, checked = {}, 0
    for _, zone in ipairs(active.zones or {}) do
        if zone.kind == "area" and zone.z ~= math.floor(az) then
            for y = math.max(zone.y1, math.floor(ay) - radius),
                    math.min(zone.y2, math.floor(ay) + radius) do
                for x = math.max(zone.x1, math.floor(ax) - radius),
                        math.min(zone.x2, math.floor(ax) + radius) do
                    local key = x .. ":" .. y .. ":" .. zone.z
                    if not seen[key] then
                        seen[key], checked = true, checked + 1
                        local square = utility.gridSquare(x, y, zone.z)
                        if square and base.isInside(square) then
                            local selected, kind
                            utility.squareObjects(square, function(object)
                                local value = furnitureKind(object)
                                local rank = tired and Downtime.sleepPriority(object, value or false)
                                if tired and seatOnly ~= true and rank and rank > 1
                                    and campFloorRoute(actor, square) then
                                    Downtime._noteSleepBackup(actor, state, current, object, square, rank)
                                end
                                if tired and seatOnly ~= true and rank == 3 and tier == 3 then value = "rest_bed" end
                                local posture = value and Activities.posture(value)
                                local bed = posture == "bed"
                                if value and (not bed or (rank or 1) == tier)
                                    and (seatOnly ~= true or posture == "furniture")
                                    and (not bedOnly or bed)
                                    and (not bed or tired)
                                    and not reservationHeldByOther(object, actor, current)
                                    and not furnitureCooling(state, object, current)
                                    and select(1, utility.call(object, "isFurnitureOccupied", actor)) ~= true
                                    and campFloorRoute(actor, square) then
                                    local reached, targets = freeFurnitureAccess(
                                        actor, object)
                                    if reached or #targets > 0 then
                                        selected, kind = object, value
                                        return false
                                    end
                                end
                            end, 32)
                            if selected then
                                local bed = Activities.posture(kind) == "bed"
                                local activity = {
                                    kind = kind,
                                    score = bed and 78 or 12,
                                    object = selected, square = square,
                                    originSquare = utility.squareOf(actor),
                                    crossFloor = true,
                                    fact = { activity = kind },
                                }
                                if bed then return activity end
                                fallback = fallback or activity
                            end
                        end
                    end
                    if checked >= 320 then return fallback end
                end
            end
        end
    end
    return fallback
end

-- A marked Rest room is the first place a tired resident looks for a bed.
-- Scan its loaded floor tiles directly: the ordinary nearby search can miss
-- a bedroom on the far side of camp even though it is in the active base.
local function campBedActivity(actor, state, current, zoneKind, tier)
    local utility, base = U(), SC.BaseLife
    if not base or type(base.active) ~= "function"
        or type(base.isInside) ~= "function"
        or base.isInside(actor) ~= true then return nil end
    local active = base.active()
    local ax, ay, az = utility.position(actor)
    if not active or not ax then return nil end
    local zones = {}
    for _, zone in ipairs(active.zones or {}) do
        if zone.kind == zoneKind then
            local cx = math.max(zone.x1, math.min(zone.x2, math.floor(ax)))
            local cy = math.max(zone.y1, math.min(zone.y2, math.floor(ay)))
            zones[#zones + 1] = { zone = zone, cx = cx, cy = cy,
                distance = (cx - ax) ^ 2 + (cy - ay) ^ 2
                    + (zone.z - az) ^ 2 * 64 }
        end
    end
    table.sort(zones, function(a, b) return a.distance < b.distance end)
    if #zones == 0 then return nil end
    local scans = type(state) == "table" and state.campBedScans or nil
    local scan = scans and scans[zoneKind] or nil
    if tier > 1 then
        local backup = scan and scan.base == active and scan.backups and scan.backups[tier]
        if not backup or scan.pending then return nil end
        local object, square = backup.object, utility.squareOf(backup.object)
        if square ~= backup.square or base.isInside(square) ~= true
            or select(1, utility.call(object, "getObjectIndex")) == -1
            or (not utility.sameFloor(actor, square) and not campFloorRoute(actor, square))
            or reservationHeldByOther(object, actor, current)
            or furnitureCooling(state, object, current)
            or select(1, utility.call(object, "isFurnitureOccupied", actor)) == true then return nil end
        local reached, targets = freeFurnitureAccess(actor, object)
        if not reached and #targets == 0 then return nil end
        local chosen = utility.copyShallow(backup)
        chosen.originSquare, chosen.crossFloor = utility.squareOf(actor), not utility.sameFloor(actor, square)
        return chosen
    end
    if scan and not scan.pending and scan.retryAt and current >= scan.retryAt then
        scan.backups = {}
    end
    if not scan or scan.base ~= active
        or (not scan.pending and (scan.x ~= math.floor(ax)
            or scan.y ~= math.floor(ay) or scan.z ~= math.floor(az)))
        or scan.zoneCount ~= #zones then
        -- A finished survey's backoff outlives the tile it was run from, or a
        -- worker walking through a camp with no free bed never stops surveying.
        local retryAt = scan and scan.base == active
            and scan.zoneCount == #zones and scan.retryAt or nil
        scan = { base = active, x = math.floor(ax), y = math.floor(ay),
            z = math.floor(az), zoneCount = #zones, zoneIndex = 1,
            ring = 0, offset = 0, zones = zones, retryAt = retryAt,
            backups = retryAt and current < retryAt and scan and scan.backups or {} }
        if type(state) == "table" then
            state.campBedScans = state.campBedScans or {}
            state.campBedScans[zoneKind] = scan
        end
    end
    -- A worker may still be finishing an owned job. Keep the survey's original
    -- ring centres/order while it is pending, including across stairs. Each
    -- candidate still checks floor access from the actor's current position.
    if scan.pending then zones = scan.zones end
    if current < (scan.retryAt or 0) then return nil end
    local checked = 0
    local function inspect(zone, x, y)
        if x < zone.x1 or x > zone.x2 or y < zone.y1 or y > zone.y2 then
            return nil
        end
        checked = checked + 1
        local square = utility.gridSquare(x, y, zone.z)
        if not square or base.isInside(square) ~= true
            or (zone.z ~= math.floor(az)
                and not campFloorRoute(actor, square)) then return nil end
        local selected
        utility.squareObjects(square, function(object)
            local value = furnitureKind(object)
            local rank = Downtime.sleepPriority(object, value or false)
            if (value and Activities.posture(value) == "bed" or rank == 3)
                and not reservationHeldByOther(object, actor, current)
                and not furnitureCooling(state, object, current)
                and select(1, utility.call(object, "isFurnitureOccupied", actor)) ~= true then
                local reached, targets = freeFurnitureAccess(actor, object)
                if reached or #targets > 0 then
                    if (rank or 1) > 1 then
                        scan.backups = scan.backups or {}
                        scan.backups[rank] = scan.backups[rank] or {
                            kind = "rest_bed", score = 78, object = object, square = square,
                            fact = { activity = "rest_bed" },
                        }
                    else
                        selected = object
                        return false
                    end
                end
            end
        end, 32)
        if not selected then return nil end
        return { kind = "rest_bed", score = 78,
            object = selected, square = square,
            originSquare = utility.squareOf(actor),
            crossFloor = zone.z ~= math.floor(az),
            fact = { activity = "rest_bed" } }
    end
    for index = scan.zoneIndex, #zones do
        local entry = zones[index]
        local zone, cx, cy = entry.zone, entry.cx, entry.cy
        local outer = math.max(cx - zone.x1, zone.x2 - cx,
            cy - zone.y1, zone.y2 - cy)
        for ring = index == scan.zoneIndex and scan.ring or 0, outer do
            -- Clip each ring edge before visiting tiles. Enumerating a whole
            -- square ring around a long, narrow room otherwise does hundreds
            -- of thousands of out-of-zone iterations before the tile budget
            -- can yield, even though only 320 real tiles were inspected.
            local x1, x2 = math.max(zone.x1, cx - ring),
                math.min(zone.x2, cx + ring)
            local y1, y2 = math.max(zone.y1, cy - ring + 1),
                math.min(zone.y2, cy + ring - 1)
            local width, height = x2 - x1 + 1, math.max(0, y2 - y1 + 1)
            local top = cy - ring >= zone.y1 and width or 0
            local bottom = ring > 0 and cy + ring <= zone.y2 and width or 0
            local left = ring > 0 and cx - ring >= zone.x1 and height or 0
            local right = ring > 0 and cx + ring <= zone.x2 and height or 0
            local count = top + bottom + left + right
            for offset = index == scan.zoneIndex and ring == scan.ring
                    and scan.offset or 0, count - 1 do
                local x, y
                if offset < top then
                    x, y = x1 + offset, cy - ring
                elseif offset < top + bottom then
                    x, y = x1 + offset - top, cy + ring
                elseif offset < top + bottom + left then
                    x, y = cx - ring, y1 + offset - top - bottom
                else
                    x, y = cx + ring, y1 + offset - top - bottom - left
                end
                local found = inspect(zone, x, y)
                if found then
                    scan.pending = nil
                    scan.zoneIndex, scan.ring, scan.offset, scan.retryAt =
                        index, ring, offset, nil
                    return found
                end
                if checked >= 320 then
                    scan.pending = true
                    scan.zoneIndex, scan.ring, scan.offset = index, ring, offset + 1
                    return nil, "searching"
                end
            end
        end
    end
    scan.zoneIndex, scan.ring, scan.offset, scan.retryAt =
        1, 0, 0, current + 5000
    scan.pending = nil
    return nil
end

local function seatActivityAtTier(actor, state, current, seatOnly, tier)
    local utility = U()
    local bedOnly = Activities.posture(seatOnly) == "bed"
    if seatingStatus(actor) ~= "standing" and not bedOnly then return nil end
    if type(state) == "table" and (tonumber(current) or utility.nowMs())
        < (tonumber(state.furnitureBackoffUntil) or 0) then return nil end
    local x, y, z = utility.position(actor)
    if not x then return nil end
    local actorSquare = utility.squareOf(actor)
    local fatigue = utility.clamp(tonumber(
        utility.characterStatValue(actor, "FATIGUE", 0)) or 0, 0, 1)
    local tired = seatOnly ~= true
        and bedSleepEligible(actor, state, fatigue) == true
    -- Primary discovery already recorded nearby and camp backup receipts.
    -- Revalidate those choices; do not rescan the house for each sleep tier.
    if tier > 1 then
        if not tired then return nil end
        local marked, status = campBedActivity(actor, state, current, "rest", tier)
        if marked or status == "searching" then return marked, status end
        local nearby = state.sleepSelectionBackups and state.sleepSelectionBackups[tier]
        if nearby then return nearby end
        return campBedActivity(actor, state, current, "area", tier)
    end
    if tired and seatOnly ~= true then
        local markedBed, markedStatus = campBedActivity(actor, state,
            current, "rest", tier)
        if markedBed then return markedBed end
        if markedStatus == "searching" then return nil, "searching" end
    end
    local radius = math.max(1, math.min(12,
        math.floor(utility.config("downtimeFurnitureRadius"))))
    local budget = math.max(16,
        math.floor(utility.config("downtimeFurnitureSquareBudget")))
    local actorRoom, actorRoomOk = utility.call(actorSquare, "getRoom")
    local scanned = 0
    local chairFallback
    for distance = 0, radius do
        for dx = -distance, distance do
            for dy = -distance, distance do
                if math.max(math.abs(dx), math.abs(dy)) == distance then
                    local square = utility.gridSquare(x + dx, y + dy, z)
                    scanned = scanned + 1
                    local found, kind
                    if actorRoomOk and sameFurnitureContext(actorRoom, square) then
                        utility.squareObjects(square, function(object)
                            local value = furnitureKind(object)
                            local rank = tired and Downtime.sleepPriority(object, value or false)
                            if tired and seatOnly ~= true and rank and rank > 1 then
                                Downtime._noteSleepBackup(actor, state, current, object, square, rank)
                            end
                            if tired and seatOnly ~= true and rank == 3 and tier == 3 then value = "rest_bed" end
                            local posture = value and Activities.posture(value)
                            local bed = posture == "bed"
                            if value and (not bed or (rank or 1) == tier)
                                and (seatOnly ~= true or posture == "furniture")
                                and (not bedOnly or bed)
                                and (not bed or tired)
                                and not reservationHeldByOther(object, actor, current)
                                and not furnitureCooling(state, object, current) then
                                local occupied, occupiedOk = utility.call(object, "isFurnitureOccupied", actor)
                                if occupiedOk and occupied == true then return true end
                                local reached, targets = freeFurnitureAccess(actor, object)
                                if not reached and #targets == 0 then return true end
                                found, kind = object, value
                                return false
                            end
                        end, 32)
                    end
                    if found then
                        local bed = Activities.posture(kind) == "bed"
                        local score = bed and 13 or 12
                        if tired then
                            score = (bed and 78 or 40)
                                + math.floor(fatigue * 10)
                        end
                        local candidate = {
                            kind = kind,
                            score = score,
                            object = found,
                            square = square,
                            fact = { activity = kind },
                        }
                        if bed or seatOnly == true or not tired then
                            return candidate
                        end
                        chairFallback = chairFallback or candidate
                    end
                    if scanned >= budget then
                        local linked = linkedFloorFurniture(actor, state, current,
                            seatOnly, tired, radius, chairFallback, tier)
                        if linked and Activities.activityPosture(linked) == "bed" then return linked end
                        if tired and seatOnly ~= true then
                            local campBed, status = campBedActivity(actor, state,
                                current, "area", tier)
                            if campBed then return campBed end
                            if status == "searching" then return linked, status end
                        end
                        return linked
                    end
                end
            end
        end
    end
    local linked = linkedFloorFurniture(actor, state, current,
        seatOnly, tired, radius, chairFallback, tier)
    if linked and Activities.activityPosture(linked) == "bed" then return linked end
    if tired and seatOnly ~= true then
        local campBed, status = campBedActivity(actor, state, current, "area", tier)
        if campBed then return campBed end
        if status == "searching" then return linked, status end
    end
    return linked
end

local function seatActivity(actor, state, current, seatOnly)
    state.sleepSelectionBackups = {}
    local candidate, status = seatActivityAtTier(actor, state, current, seatOnly, 1)
    if status == "searching" or candidate and Activities.activityPosture(candidate) == "bed"
        or seatOnly == true then return candidate, status end
    local fatigue = U().characterStatValue(actor, "FATIGUE", 0)
    if not bedSleepEligible(actor, state, fatigue) then return candidate, status end
    for tier = 2, 3 do
        local backup, why = seatActivityAtTier(actor, state, current, seatOnly, tier)
        if why == "searching" then return nil, why end
        if backup and Activities.activityPosture(backup) == "bed" then return backup end
    end
    return candidate, status
end

local function floorRestActivity(actor, furnitureAvailable, following)
    local utility = U()
    if furnitureAvailable or seatingStatus(actor) ~= "standing" then return nil end
    local fatigue = utility.clamp(tonumber(
        utility.characterStatValue(actor, "FATIGUE", 0)) or 0, 0, 1)
    local threshold = utility.config("needsFatigueThreshold")
    if following then
        if utility.characterStatValue(actor, "ENDURANCE", 1) >= 0.65 then return nil end
    elseif fatigue < threshold then return nil end
    return {
        kind = "rest_floor",
        score = 36 + math.floor(fatigue * 12),
        durationMs = utility.config("downtimeFloorRestMs"),
        fact = { activity = "rest_floor", fatigue = fatigue },
    }
end

-- Furniture can accept a nearby use position before the route's exact tile is
-- reached. Retire that route before entry, including an older route left after
-- entry cleared `approaching`. Its exact token and object must still match.
function Downtime._retireFurnitureApproach(actor, activity, reason)
    local navigation = SC.Navigation
    if not activity or activity.object == nil or activity.supervisorToken == nil
        or not navigation or type(navigation.peek) ~= "function"
        or type(navigation.cancel) ~= "function" then return true end
    local route = navigation.peek(actor)
    local request = route and route.lastApproachRequest
    local intent = request and request.intent
    local token = activity.supervisorToken
    -- A bed's first leg can be the walk to its bedroom light switch, under the
    -- same owner. A rest cancelled on that leg retires it as well.
    local action, object = "move_to_seat", activity.object
    if route and route.goalAction == "move_to_light_switch"
        and activity.lightSwitch ~= nil then
        action, object = "move_to_light_switch", activity.lightSwitch
    end
    if not route or route.goalAction ~= action
        or type(intent) ~= "table" or intent.action ~= action
        or intent.object ~= object or intent.supervisorToken ~= token
        or (route.actionTokenSerial ~= nil and route.actionTokenSerial ~= token.serial)
        or (route.nativeLease and route.nativeLease.supervisorToken ~= token) then
        return true, "seat_route_not_owned"
    end
    local okay, cancelled, why = pcall(navigation.cancel, actor,
        reason or "furniture_access_reached")
    if not okay or cancelled ~= true then
        return false, why or "seat_approach_cancel_failed"
    end
    return true, "seat_approach_retired"
end

local function approachFurniture(actor, activity)
    if Activities.activityPosture(activity) == "bed" and activity.lightChecked ~= true then
        local bedSquare = U().squareOf(activity.object)
        local bedroom = bedSquare and select(1, U().call(bedSquare, "getRoom"))
        if bedroom then
            if activity.lightSwitch == nil then
                local bx, by, bz = U().position(bedSquare)
                local nearest, nearestDistance
                for dx = -5, 5 do
                    for dy = -5, 5 do
                        local square = U().gridSquare(bx + dx, by + dy, bz)
                        if square and select(1, U().call(square, "getRoom")) == bedroom then
                            U().squareObjects(square, function(object)
                                if U().instanceOf(object, "IsoLightSwitch")
                                    and select(1, U().call(object, "isActivated")) == true
                                    and select(1, U().call(object, "canSwitchLight")) ~= false then
                                    local distance = U().distance(actor, square)
                                    if distance and (nearestDistance == nil
                                        or distance < nearestDistance) then
                                        nearest, nearestDistance = object, distance
                                    end
                                end
                                return true
                            end, 32)
                        end
                    end
                end
                activity.lightSwitch = nearest
            end
            -- A switch the resident cannot reach must not keep it from the bed
            -- (seen live: the only tile in front of one was on a double bed,
            -- so the route kept recovering until the whole rest gave up and
            -- the resident tried the same bed again later). After a few
            -- seconds it leaves the light on and goes to bed.
            if activity.lightSwitch then
                local current = U().nowMs()
                activity.lightSince = activity.lightSince or current
                if current - activity.lightSince
                    > (U().config("downtimeLightSwitchMs")) then
                    if SC.Navigation and type(SC.Navigation.cancel) == "function" then
                        SC.Navigation.cancel(actor, "light_switch_unreachable")
                    end
                    activity.lightChecked, activity.lightSwitch = true, nil
                end
            end
            if activity.lightSwitch then
                local light = activity.lightSwitch
                if select(1, U().call(light, "isActivated")) == true then
                    local arrived, targets = U().directInteractionAccess(actor, light)
                    if arrived then
                        U().call(actor, "faceThisObject", light)
                        U().call(light, "toggle")
                        activity.lightChecked = true
                        activity.lightSwitch = nil
                    elseif #targets > 0 and SC.Navigation
                        and type(SC.Navigation.requestAny) == "function" then
                        local accepted, status = SC.Navigation.requestAny(actor, targets,
                            "walk", { action = "move_to_light_switch",
                                object = light, targetSquare = U().squareOf(light),
                                requireSameSquare = true, continuousApproach = true,
                                workCampOnly = activity.crossFloor == true,
                                supervisorToken = activity.supervisorToken })
                        if accepted then return true, "approaching_light_switch" end
                        activity.lightChecked = true
                        activity.lightSwitch = nil
                    else
                        activity.lightChecked = true
                        activity.lightSwitch = nil
                    end
                else
                    activity.lightChecked = true
                    activity.lightSwitch = nil
                end
            else
                activity.lightChecked = true
            end
        else
            activity.lightChecked = true
        end
    end
    local arrived, targets, accessReason = freeFurnitureAccess(actor, activity.object)
    if arrived == true then
        activity.busySince = nil
        local retired, why = Downtime._retireFurnitureApproach(actor, activity)
        if retired ~= true then return false, why end
        return true, "arrived"
    end
    if accessReason == "seat_spot_busy" then
        local current = U().nowMs()
        activity.busySince = activity.busySince or current
        if SC.Navigation and type(SC.Navigation.cancel) == "function" then
            SC.Navigation.cancel(actor, "seat_spot_busy")
        end
        if current - activity.busySince > 8000 then return false, "seat_spot_busy" end
        return true, "seat_spot_busy"
    end
    activity.busySince = nil
    if accessReason == "no_interaction_targets" then return false, accessReason end
    if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return false, "navigation_unavailable"
    end
    local accepted, status = SC.Navigation.requestAny(actor, targets, "walk", {
        action = "move_to_seat", targetSquare = activity.square,
        object = activity.object, arrivalDistance = 0.35,
        requireSameSquare = true, continuousApproach = true,
        workCampOnly = activity.crossFloor == true,
        supervisorToken = activity.supervisorToken,
    })
    if accepted and status == "arrived" then
        local retired, why = Downtime._retireFurnitureApproach(actor, activity)
        if retired ~= true then return false, why end
    end
    return accepted, status
end

Study.setBodyContext(sameBuilding, Respect.MARKER)
Downtime.outfitGroup = Study.outfitGroup

local function carriedItems(actor)
    if SC.Logistics and type(SC.Logistics.audit) == "function" then
        local ok, audit = pcall(SC.Logistics.audit, actor)
        if ok and type(audit) == "table" and type(audit.items) == "table" then
            local items = {}
            for _, record in ipairs(audit.items) do items[#items + 1] = record.item end
            return items
        end
    end
    local utility = U()
    return utility.inventoryItems(utility.inventory(actor), 100)
end

-- A quiet lookout needs a clear indoor standing square. A kitchen counter in
-- front of the window rules out watching there; the native window traversal
-- remains available to emergency escape movement.
-- Windows sit on the north or west edge of their square; inspect both sides
-- instead of assuming that the window object's square is the indoor side.
local function windowWatchActivity(actor)
    local utility = U()
    local ax, ay, az = utility.position(actor)
    local actorSquare = utility.squareOf(actor)
    if ax == nil or actorSquare == nil
        or select(1, utility.call(actorSquare, "getRoom")) == nil then return nil end
    local best, bestDistance
    local inspected = 0
    for dx = -3, 3 do
        for dy = -3, 3 do
            local square = utility.gridSquare(ax + dx, ay + dy, az)
            if square ~= nil then
                utility.squareObjects(square, function(object)
                    inspected = inspected + 1
                    if inspected > 180 then return false end
                    if not utility.instanceOf(object, "IsoWindow") then return true end
                    local north, northOk = utility.call(object, "getNorth")
                    if not northOk then return true end
                    local sx, sy, sz = utility.position(square)
                    if sx == nil then return true end
                    local opposite = utility.gridSquare(sx + (north and 0 or -1),
                        sy + (north and -1 or 0), sz)
                    local candidate, outside
                    if sameBuilding(actorSquare, square) then
                        candidate, outside = square, opposite
                    elseif sameBuilding(actorSquare, opposite) then
                        candidate, outside = opposite, square
                    end
                    if candidate == nil or outside == nil
                        or select(1, utility.call(outside, "getRoom")) ~= nil then
                        return true
                    end
                    if not SC.Navigation
                        or type(SC.Navigation.standingSquareClear) ~= "function"
                        or not SC.Navigation.standingSquareClear(actor, candidate)
                        or reservationHeldByOther(candidate, actor, utility.nowMs()) then
                        return true
                    end
                    local distance = utility.distance(actor, candidate)
                    if distance == nil or distance > 5
                        or bestDistance ~= nil and distance >= bestDistance then return true end
                    local ox, oy = utility.position(outside)
                    if ox == nil then return true end
                    bestDistance = distance
                    best = {
                        kind = "window_watch", score = 19,
                        object = object, square = candidate,
                        watchSquare = candidate,
                        watchTarget = { x = ox + 0.5, y = oy + 0.5, z = sz },
                        durationMs = 6500,
                        fact = { activity = "window_watch" },
                    }
                    return true
                end, 32)
            end
            if inspected > 180 then return best end
        end
    end
    return best
end

local function gearCheckActivity(actor)
    local utility = U()
    local primary = select(1, utility.call(actor, "getPrimaryHandItem"))
    local secondary = select(1, utility.call(actor, "getSecondaryHandItem"))
    local item = primary or secondary
    if item == nil or not utility.inventoryContains(utility.inventory(actor), item) then
        return nil
    end
    return {
        kind = "gear_check", score = 20, item = item, durationMs = 2400,
        fact = { activity = "gear_check", itemType = utility.itemType(item) },
    }
end

local function workingWalkieTalkie(actor, expected, requiredChannel)
    local utility = U()
    local inventory = utility.inventory(actor)
    if not inventory then return nil end
    local function numberValue(value)
        return type(value) == "number" and value or tonumber(value)
    end
    local function usable(item)
        if not item or not utility.inventoryContains(inventory, item) then return nil end
        local device = select(1, utility.call(item, "getDeviceData"))
        if not device or select(1, utility.call(device, "getIsPortable")) ~= true
            or select(1, utility.call(device, "getIsTwoWay")) ~= true
            or select(1, utility.call(device, "getIsTurnedOn")) ~= true
            or select(1, utility.call(device, "getHasBattery")) ~= true
            or select(1, utility.call(device, "getMicIsMuted")) == true
            or select(1, utility.call(device, "isNoTransmit")) == true
            or (numberValue(select(1, utility.call(device, "getTransmitRange"))) or 0) <= 0
            or (numberValue(select(1, utility.call(device, "getPower"))) or 0) <= 0 then
            return nil
        end
        local channel = numberValue(select(1, utility.call(device, "getChannel")))
        if not channel or channel <= 0
            or requiredChannel and channel ~= requiredChannel then return nil end
        return device, channel
    end
    if expected then return usable(expected) end
    local primary = select(1, utility.call(actor, "getPrimaryHandItem"))
    local secondary = select(1, utility.call(actor, "getSecondaryHandItem"))
    local heldDevice, heldChannel = usable(primary)
    if heldDevice then return primary, heldDevice, heldChannel end
    heldDevice, heldChannel = usable(secondary)
    if heldDevice then return secondary, heldDevice, heldChannel end
    -- Only loose carried items qualify. A radio packed inside a bag should
    -- not appear in the companion's hands for this short ambient action.
    for _, item in ipairs(utility.inventoryItems(inventory, 80)) do
        local device, channel = usable(item)
        if device then return item, device, channel end
    end
    return nil
end

local function radioCheckActivity(actor)
    local teamChannel = SC.Expedition
        and SC.Expedition.TEAM_RADIO_CHANNEL or 90000
    local item, device, channel = workingWalkieTalkie(actor, nil, teamChannel)
    if not item then return nil end
    return {
        kind = "radio_check", score = 18, item = item, device = device,
        channel = channel, durationMs = 2500,
        fact = { activity = "radio_check", channel = channel },
    }
end

local function broadcastRadioCheck(actor, activity)
    local dialogue = SC.Dialogue
    if not dialogue or type(dialogue.choose) ~= "function"
        or type(getZomboidRadio) ~= "function" then return false end
    local line = dialogue.choose(actor, "downtime.radio_check", nil, nil, {
        recentLimit = 8,
    })
    if type(line) ~= "string" or line == "" then return false end
    local ok, radio = pcall(getZomboidRadio)
    if not ok or radio == nil then return false end
    local utility = U()
    local x, y = utility.position(actor)
    if x == nil or y == nil then return false end
    local range = select(1, utility.call(activity.device, "getTransmitRange"))
    if type(range) ~= "number" or range <= 0 then return false end
    local message = string.sub(utility.nameOf(actor), 1, 80) .. ": " .. line
    local sequence = tostring(math.floor(utility.nowMs()))
        .. ":" .. tostring(utility.stableHash(tostring(actor) .. ":" .. line))
    local _, sent = utility.call(radio, "SendTransmission",
        math.floor(x), math.floor(y), activity.channel, message,
        "LF-RADIO-CHECK", sequence, 0.65, 0.85, 1.0,
        math.floor(range), false)
    if not sent then return false end
    utility.say(actor, line)
    return true
end

local function tidyCampValid(actor, activity)
    local base = SC.BaseLife
    if not base or type(base.storage) ~= "function"
        or type(base.resolveContainer) ~= "function"
        or type(base.isInside) ~= "function"
        or not campWorkActorPresent(actor) then return false end
    local storage = base.storage(activity.storageId)
    if storage == nil or storage ~= activity.storage then return false end
    local container, owner = base.resolveContainer(storage)
    return container ~= nil and container == activity.container
        and owner == activity.object and U().squareOf(owner) ~= nil
end

local function tidyCampActivity(actor)
    local base, utility = SC.BaseLife, U()
    if not base or type(base.isInside) ~= "function"
        or base.isInside(actor) ~= true
        or type(base.storageRows) ~= "function" then return nil end
    local actorSquare = utility.squareOf(actor)
    if actorSquare == nil then return nil end
    local best, bestDistance
    for _, storage in ipairs(base.storageRows() or {}) do
        local container, object = base.resolveContainer(storage)
        local square = utility.squareOf(object)
        if container and square and campWorkContext(actorSquare, square)
            and #utility.inventoryItems(container, 1) > 0 then
            local distance = utility.distance(actor, square)
            if distance and distance <= 8
                and (bestDistance == nil or distance < bestDistance) then
                bestDistance = distance
                best = {
                    kind = "tidy_camp", score = 16, object = object,
                    container = container, storage = storage,
                    storageId = storage.id, square = square,
                    originSquare = actorSquare,
                    crossFloor = not utility.sameFloor(actorSquare, square),
                    durationMs = 4200,
                    fact = { activity = "tidy_camp", storageId = storage.id },
                }
            end
        end
    end
    return best
end

local function cleaningLiquidAmount(item)
    if SC.CleaningSupplies then
        local info = SC.CleaningSupplies.inspect(item)
        return info and info.usable and info.amount or nil
    end
    local fluid = select(1, U().call(item, "getFluidContainer"))
    if not fluid then return nil end
    local bleach = Fluid and Fluid.Bleach
    local cleaning = Fluid and Fluid.CleaningLiquid
    if (not bleach or select(1, U().call(fluid, "contains", bleach)) ~= true)
        and (not cleaning or select(1, U().call(fluid, "contains", cleaning)) ~= true) then
        return nil
    end
    local amount = select(1, U().call(fluid, "getAmount"))
    return type(amount) == "number" and amount or tonumber(amount)
end

local function cleanerRemaining(item)
    local fluid = select(1, U().call(item, "getFluidContainer"))
    local amount = fluid and select(1, U().call(fluid, "getAmount")) or nil
    return type(amount) == "number" and amount or tonumber(amount)
end

local function cleaningSupplies(actor, remainingBudget)
    if SC.CleaningSupplies then
        return SC.CleaningSupplies.carried(actor, remainingBudget)
    end
    local utility = U()
    local tag = ItemTag and ItemTag.CLEAN_STAINS
    local minimum = ZomboidGlobals and ZomboidGlobals.CleanBloodBleachAmount
    if tag == nil or type(minimum) ~= "number" or minimum <= 0 then return nil end
    local tool, cleaner
    for _, item in ipairs(utility.inventoryItemsDeep(utility.inventory(actor), 180, 12)) do
        if not tool and select(1, utility.call(item, "hasTag", tag)) == true
            and select(1, utility.call(item, "isBroken")) ~= true then
            tool = item
        end
        if not cleaner then
            local amount = cleaningLiquidAmount(item)
            if amount and amount >= minimum then cleaner = item end
        end
        if tool and cleaner then return tool, cleaner end
    end
    return nil
end

local function carriedCleaningItem(actor, expected)
    if expected == nil then return false end
    for _, item in ipairs(U().inventoryItemsDeep(U().inventory(actor), 180, 12)) do
        if item == expected then return true end
    end
    return false
end

local function cleanBaseValid(actor, activity)
    local base, utility = SC.BaseLife, U()
    local tag = ItemTag and ItemTag.CLEAN_STAINS
    if not base or type(base.isInside) ~= "function"
        or tag == nil
        or not campWorkActorPresent(actor)
        or base.isInside(activity.square) ~= true
        or utility.gridSquare(activity.square:getX(), activity.square:getY(),
            activity.square:getZ()) ~= activity.square
        or not (campWorkContext(activity.originSquare or actor,
                activity.square)
            or utility.sameFloor(activity.originSquare or actor,
                activity.square)
                and base.isInside(activity.originSquare or actor) == true)
        or select(1, utility.call(activity.square, "haveStains")) ~= true
        or not carriedCleaningItem(actor, activity.item)
        or not carriedCleaningItem(actor, activity.material)
        or select(1, utility.call(activity.item, "hasTag", tag)) ~= true
        or select(1, utility.call(activity.item, "isBroken")) == true then
        return false
    end
    local amount = cleaningLiquidAmount(activity.material)
    local minimum = ZomboidGlobals and ZomboidGlobals.CleanBloodBleachAmount
    return amount ~= nil and type(minimum) == "number" and amount >= minimum
end

local function cleanBaseActivity(actor, state, requestedSquare)
    local base, utility = SC.BaseLife, U()
    if not base or type(base.isInside) ~= "function"
        or base.isInside(actor) ~= true then return nil end
    local actorSquare = utility.squareOf(actor)
    if not actorSquare then return nil end
    local tool, cleaner, suppliesChecked
    local x, y, z = utility.position(actorSquare)
    if x == nil then return nil end
    local best, bestDistance
    local function consider(square)
        if not square or base.isInside(square) ~= true
            or state and state.cleanRetryAt and state.cleanRetryAt[square]
                and U().nowMs() < state.cleanRetryAt[square]
            or not (campWorkContext(actorSquare, square)
                or utility.sameFloor(actorSquare, square)
                    and base.isInside(actorSquare) == true)
            or select(1, utility.call(square, "haveStains")) ~= true then return end
        if not suppliesChecked then
            tool, cleaner = cleaningSupplies(actor)
            suppliesChecked = true
        end
        if not tool then return end
        local distance = utility.distance(actor, square)
        if distance and (bestDistance == nil or distance < bestDistance) then
            bestDistance = distance
            local wall = select(1, utility.call(square, "haveBloodWall")) == true
                or select(1, utility.call(square, "haveGrimeWall")) == true
            best = {
                kind = "clean_base", score = 24, square = square,
                object = square, item = tool, material = cleaner,
                originSquare = actorSquare,
                crossFloor = not utility.sameFloor(actorSquare, square),
                surface = wall and "wall" or "floor",
                fact = { activity = "clean_base",
                    surface = wall and "wall" or "floor" },
            }
        end
    end
    if requestedSquare then
        consider(requestedSquare)
        return best
    end
    for dx = -3, 3 do
        for dy = -3, 3 do
            consider(utility.gridSquare(x + dx, y + dy, z))
        end
    end
    -- Large and multi-floor camps get a rotating, bounded sweep. Nearby
    -- stains are always checked first; distant loaded rooms are discovered
    -- over later downtime evaluations without a one-frame full-zone scan.
    local active = type(base.active) == "function" and base.active() or nil
    local zones = active and active.zones or nil
    if type(zones) == "table" and #zones > 0 then
        local cursor = state and state.cleanScanCursor or nil
        if type(cursor) ~= "table" then cursor = { zoneIndex = 1 } end
        local checked, skipped = 0, 0
        while checked < 32 and skipped <= #zones do
            local zone = zones[cursor.zoneIndex]
            if zone == nil then
                cursor.zoneIndex, cursor.x, cursor.y = 1, nil, nil
                zone = zones[1]
            end
            if zone and zone.kind == "area" then
                cursor.x = cursor.x or zone.x1
                cursor.y = cursor.y or zone.y1
                consider(utility.gridSquare(cursor.x, cursor.y, zone.z))
                checked = checked + 1
                cursor.x = cursor.x + 1
                if cursor.x > zone.x2 then
                    cursor.x, cursor.y = zone.x1, cursor.y + 1
                end
                if cursor.y > zone.y2 then
                    cursor.zoneIndex, cursor.x, cursor.y =
                        cursor.zoneIndex + 1, nil, nil
                end
            else
                cursor.zoneIndex, cursor.x, cursor.y =
                    cursor.zoneIndex + 1, nil, nil
                skipped = skipped + 1
            end
        end
        if state then state.cleanScanCursor = cursor end
    end
    return best
end

function Downtime.canCleanAt(actor, square, suppliesStaged, remainingBudget)
    if not U().isValidActor(actor) or not square then
        return false, "cleaning_target_unavailable" end
    if not SC.BaseLife or SC.BaseLife.isInside(square) ~= true then
        return false, "cleaning_outside_camp" end
    if select(1, U().call(square, "haveStains")) ~= true then
        return false, "cleaning_stain_gone" end
    if not campWorkActorPresent(actor) then
        return false, "cleaning_worker_away" end
    if suppliesStaged ~= true and not cleaningSupplies(actor, remainingBudget) then
        return false, "cleaning_supplies_missing" end
    local actorSquare = U().squareOf(actor)
    if not actorSquare or not (campWorkContext(actorSquare, square)
        or U().sameFloor(actorSquare, square)
            and SC.BaseLife.isInside(actorSquare) == true) then
        return false, "cleaning_route_unavailable" end
    if suppliesStaged ~= true and not cleanBaseActivity(actor, nil, square) then
        return false, "cleaning_route_unavailable" end
    return true
end

local function weatherRecoveryActivity(actor)
    local utility = U()
    local square = utility.squareOf(actor)
    if square == nil or select(1, utility.call(square, "getRoom")) == nil then
        return nil
    end
    local wetness = utility.characterStatValue(actor, "WETNESS", 0)
    wetness = type(wetness) == "number" and wetness or tonumber(wetness) or 0
    local body = select(1, utility.call(actor, "getBodyDamage"))
    local cold = select(1, utility.call(body, "getColdDamageStage"))
    cold = type(cold) == "number" and cold or tonumber(cold) or 0
    if wetness < 25 and cold <= 0 then return nil end
    local towel
    if wetness > 0 then
        for _, item in ipairs(utility.inventoryItems(utility.inventory(actor), 80)) do
            local itemType = utility.itemType(item)
            if itemType == "Base.BathTowel" or itemType == "Base.DishCloth" then
                local uses = select(1, utility.call(item, "getCurrentUsesFloat"))
                uses = type(uses) == "number" and uses or tonumber(uses) or 0
                if uses > 0 then towel = item break end
            end
        end
    end
    return {
        kind = "weather_recovery", score = (wetness >= 50 or cold > 0) and 27 or 17,
        square = square, item = towel, durationMs = 8500,
        fact = { activity = "weather_recovery", wetnessBefore = wetness,
            coldBefore = cold },
    }
end

local function finishWeatherRecovery(actor, activity)
    return activity.item == nil or activity.nativeCompleted == true and activity.nativeSettled == true
end

-- A carried book or a diary page ready to write: something to do without
-- getting up. Camp shelf books are excluded, since fetching one means standing.
local function seatedTaskReady(actor, now)
    if readActivity(actor, carriedItems(actor)) ~= nil then return true end
    if SC.Diary and type(SC.Diary.writeActivity) == "function" then
        local ok, writing = pcall(SC.Diary.writeActivity, actor, now)
        return ok and type(writing) == "table"
    end
    return false
end

local function ambientCooling(state, kind, current)
    local lastAt = state and state.ambientLastAt
        and tonumber(state.ambientLastAt[kind]) or nil
    local lastFact = state and state.lastFact or nil
    if lastAt == nil and type(lastFact) == "table" then
        if lastFact.activity == kind then
            lastAt = tonumber(lastFact.completedAt)
        elseif lastFact.kind == kind and Activities.isAddonId(kind) then
            lastAt = tonumber(lastFact.at)
        end
    end
    return lastAt ~= nil and current - lastAt < (Activities.coolingIntervals[kind] or 180000)
end

local function leaderCheckInTargetValid(actor, target, id)
    local utility, baseLife = U(), SC.BaseLife
    if not SC.BaseWatch or type(SC.BaseWatch.isLeader) ~= "function"
        or SC.BaseWatch.isLeader(actor) ~= true
        or not baseLife or not SC.Registry or not target or target == actor
        or not utility.isValidActor(target) or utility.isDead(target) then return false end
    local base = baseLife.active and baseLife.active()
    local resident = baseLife.resident and baseLife.resident(id)
    if not base or not resident or resident.baseId ~= base.id
        or resident.duty ~= true or not campWorkActorPresent(actor)
        or baseLife.isInside(target) ~= true
        or baseLife.isOutdoorSquare(target) ~= false then return false end
    if SC.Registry.isActive and SC.Registry.isActive(target, id) ~= true then
        return false
    end
    local record = type(SC.Registry.byId) == "function"
        and SC.Registry.byId(id) or nil
    local runtime = record and record.runtime or nil
    local snapshot = runtime and (runtime.senses and runtime.senses.current
        or runtime.snapshot) or nil
    if dangerPresent(snapshot, target, utility.nowMs()) then return false end
    if not utility.sameFloor(actor, target)
        and not campFloorRoute(actor, target)
        and not onCampStairs(actor) then return false end
    local commands = commandState(target)
    if commands.recruited ~= true or commands.order ~= "base_duty" then return false end
    local token = supervisor()
    token = token and type(token.current) == "function" and token.current(target) or nil
    if token and token.owner ~= "downtime" then return false end
    local targetActivity = token and Activities.forRequest(token.action)
    if targetActivity and targetActivity.protectsCheckIn then return false end
    local moving, known = utility.call(target, "isMoving")
    if known and moving == true then return false end
    return utility.distance(actor, target) <= 24
end

local function leaderCheckInActivity(actor, commands, state, current, coolingKey)
    if commands.order ~= "base_duty" or ambientCooling(state, coolingKey, current)
        or current < (tonumber(state.leaderCheckInRetryAt) or 0)
        or not SC.Registry or type(SC.Registry.snapshot) ~= "function" then
        return nil
    end
    local best, bestScore
    for _, record in ipairs(SC.Registry.snapshot()) do
        local target, id = record.actor, record.id
        if leaderCheckInTargetValid(actor, target, id)
            and current - ((state.leaderCheckInPairs or {})[id] or -math.huge)
                >= LEADER_CHECK_IN_PAIR_COOLDOWN_MS then
            local score = math.abs(U().stableHash(tostring(U().idOf(actor))
                .. ":" .. tostring(id) .. ":" .. tostring(math.floor(current / 60000)))) % 100
            if id == state.lastLeaderCheckInId then score = score - 100 end
            if not best or score > bestScore then
                best, bestScore = { kind = "leader_check_in", score = 52,
                    target = target, targetId = id, durationMs = 10000,
                    originSquare = U().squareOf(actor),
                    crossFloor = not U().sameFloor(actor, target),
                    deadlines = { approaching = 45000, waiting = 12000 },
                    fact = { activity = "leader_check_in", targetId = id } }, score
            end
        end
    end
    return best
end

local function approachLeaderCheckIn(actor, activity)
    local utility, target = U(), activity.target
    if not leaderCheckInTargetValid(actor, target, activity.targetId) then
        return false, "check_in_partner_unavailable"
    end
    if utility.sameFloor(actor, target) and utility.distance(actor, target) <= 2.7
        and utility.canSee(actor, target) then return true, "arrived" end
    if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return false, "navigation_unavailable"
    end
    local x, y, z = utility.position(target)
    if x == nil then return false, "check_in_partner_unavailable" end
    local squares, room = {}, select(1, utility.call(utility.squareOf(target), "getRoom"))
    for _, offset in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
            { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }) do
        local square = utility.gridSquare(math.floor(x) + offset[1],
            math.floor(y) + offset[2], z)
        local occupied = false
        if square then
            utility.squareMovingObjects(square, function(object)
                if object ~= actor then occupied = true return false end
            end, 8)
        end
        if square and utility.isSquareFree(square) and SC.BaseLife.isInside(square)
            and not occupied
            and (room == nil or select(1, utility.call(square, "getRoom")) == room) then
            squares[#squares + 1] = square
        end
    end
    return SC.Navigation.requestAny(actor, squares, "walk", {
        action = "move_to_base_check_in", targetSquare = utility.squareOf(target),
        arrivalDistance = 0.7, continuousApproach = true,
        workCampOnly = activity.crossFloor == true,
        supervisorToken = activity.supervisorToken,
    })
end

local function speakLeaderCheckIn(actor, activity, current)
    local utility = U()
    if not leaderCheckInTargetValid(actor, activity.target, activity.targetId)
        or not utility.sameFloor(actor, activity.target)
        or utility.distance(actor, activity.target) > 3
        or not utility.canSee(actor, activity.target) then
        return false, "check_in_partner_moved"
    end
    if not SC.Dialogue or type(SC.Dialogue.say) ~= "function" then
        return false, "dialogue_unavailable"
    end
    local name = tostring(utility.nameOf(activity.target) or "friend")
    name = string.match(name, "^(%S+)") or "friend"
    local spoken = SC.Dialogue.say(actor, "downtime.leader_check_in.open",
        LEADER_CHECK_IN_OPEN, { name })
    if spoken ~= true then return false, "check_in_speech_rejected" end
    activity.approaching = nil
    activity.startedAt = current
    activity.replyAt = current + 2800
    activity.actionAccepted = true
    return true, "leader_check_in"
end

local CandidateOffers = {}

function CandidateOffers.bed(actor, commands, state, current, desiredKind)
    local bed, status = seatActivity(actor, state, current, desiredKind)
    return bed and { SC.DowntimeActivities.bindActivity(bed) } or {}, status
end

function CandidateOffers.leader(actor, commands, state, current, _, _, _, _, _, policy)
    return leaderCheckInActivity(actor, commands, state, current, policy.row.coolingKey)
end

function CandidateOffers.requestedLeader(actor, commands, state, current, desiredKind)
    local request = Activities.forRequest(desiredKind)
    local visit = leaderCheckInActivity(actor, commands, state, current, request.coolingKey)
    return visit and { SC.DowntimeActivities.bindActivity(visit) } or {}
end

function CandidateOffers.requestedHabit(actor, commands, state, current, desiredKind, readOnly)
    local activity = SC.Habits and SC.Habits.candidate(actor, commands,
        state.washSnapshot, current, desiredKind, readOnly)
    return activity and activity.kind == desiredKind
        and { SC.DowntimeActivities.bindActivity(activity) } or {}
end

function CandidateOffers.habit(actor, commands, state, current)
    return SC.Habits.candidate(actor, commands, state.washSnapshot, current)
end

function CandidateOffers.bandage(actor, _, state, current, desiredKind, requestedSquare, assessment)
    return dirtyBandageActivity(actor, assessment)
end

function CandidateOffers.wash(actor, _, state, current, desiredKind, requestedSquare, assessment, readOnly, items)
    return washActivity(actor, items, state, current)
end

function CandidateOffers.showerActivity(actor, _, state, current)
    return showerActivity(actor, state, current)
end

function CandidateOffers.repairActivity(actor, _, state, current, desiredKind, requestedSquare, assessment, readOnly, items)
    return repairActivity(actor, items)
end

function CandidateOffers.tailoring(actor, commands, state, current)
    SC.Tailoring.repayDeferred(actor, state, current)
    return SC.Tailoring.candidate(actor, commands, state, current)
end

function CandidateOffers.reading(actor, _, state, current, desiredKind, requestedSquare, assessment, readOnly, items)
    -- A carried book can follow seating. A shelf loan needs its own approach.
    if Activities.chairOffer[desiredKind] then return readActivity(actor, items) end
    return availableReadActivity(actor, items, not readOnly)
end

function CandidateOffers.craft(actor, _, state, current, desiredKind, requestedSquare, assessment, readOnly, items)
    return craftActivity(actor, items)
end

function CandidateOffers.probe(policy, actor, state, current, desiredKind, requestedSquare, readOnly, repairing, utility)
    local cadence = policy.row.probe
    return desiredKind ~= nil or utility.isDue(actor, cadence.key, cadence.intervalMs, current)
end

function CandidateOffers.computerGate(policy, actor, state, current, desiredKind, requestedSquare, readOnly, repairing, utility)
    return SC.ComputerUse
        and CandidateOffers.probe(policy, actor, state, current, desiredKind, requestedSquare, readOnly, repairing, utility)
end

function CandidateOffers.computer(actor, _, state, current)
    return SC.ComputerUse.candidate(actor, state, current, {
        seatingStatus = seatingStatus, reserved = reservationHeldByOther,
    })
end

function CandidateOffers.radioCheckGate(policy, actor, state, current)
    return current - lastSquadRadioCheckAt >= 300000
        and not ambientCooling(state, policy.row.coolingKey, current)
end

function CandidateOffers.cleanGate(policy, actor, state, current, desiredKind, requestedSquare, readOnly, repairing, utility)
    return ((desiredKind ~= nil and requestedSquare ~= nil)
            or not ambientCooling(state, policy.row.coolingKey, current))
        and CandidateOffers.probe(policy, actor, state, current, desiredKind, requestedSquare, readOnly, repairing, utility)
end

function CandidateOffers.clean(actor, _, state, current, desiredKind, requestedSquare)
    return cleanBaseActivity(actor, state, requestedSquare)
end

function CandidateOffers.mediaGate(policy, actor, state, current, desiredKind, requestedSquare, readOnly, repairing, utility)
    local module = SC[policy.row.module]
    return module and type(module.candidate) == "function"
        and (desiredKind ~= nil
            or current < (tonumber(state[policy.pending]) or 0)
            or SC.PowerNight and SC.PowerNight.surveyDue(actor, policy.hint, current)
            or CandidateOffers.probe(policy, actor, state, current, desiredKind, requestedSquare, readOnly, repairing, utility))
end

function CandidateOffers.tv(actor, _, state, current, desiredKind, requestedSquare, assessment, readOnly, items, policy)
    local television = SC.TVWatching.candidate(actor, state, current, {
        seatingStatus = seatingStatus, furnitureKind = furnitureKind,
        reserved = reservationHeldByOther, cooling = furnitureCooling,
        freeAccess = freeFurnitureAccess,
    }, desiredKind)
    if television and (television.kind == policy.row.id or television.powerNight) then
        if current < (tonumber(state[policy.pending]) or 0) then
            television.score = math.max(television.score, 45)
        end
        return television, television
    end
    return nil, television
end

function CandidateOffers.radio(actor, _, state, current, desiredKind, requestedSquare, assessment, readOnly, items, policy)
    local radio = SC.RadioListening.candidate(actor, state, current, {
        seatingStatus = seatingStatus, furnitureKind = furnitureKind,
        reserved = reservationHeldByOther, cooling = furnitureCooling,
        freeAccess = freeFurnitureAccess,
        allowSetup = not ambientCooling(state, policy.setupCooling, current),
    }, desiredKind)
    if radio and (not Activities.chairOffer[radio.kind] or radio.powerNight) then
        if radio.kind == policy.row.id and current < (tonumber(state[policy.pending]) or 0) then
            radio.score = math.max(radio.score, 46)
        end
        return radio, radio
    end
    return nil, radio
end

function CandidateOffers.study(actor, commands, state, current)
    return Study.activity(actor, commands, state or {}, current)
end

function CandidateOffers.respects(actor, commands, state, current)
    return Respect.activity(actor, commands, state or {}, current)
end

function CandidateOffers.workoutGate()
    return SC.Gestures and type(SC.Gestures.workoutActivity) == "function"
end

function CandidateOffers.workoutActivity(actor, commands, state, current)
    local ok, activity = pcall(SC.Gestures.workoutActivity, actor, commands, state or {}, current)
    if ok and type(activity) == "table" then return activity end
end

function CandidateOffers.diaryGate()
    return SC.Diary and type(SC.Diary.writeActivity) == "function"
end

function CandidateOffers.diary(actor, commands, state, current)
    local ok, activity = pcall(SC.Diary.writeActivity, actor, current)
    if ok and type(activity) == "table" then return activity end
end

function CandidateOffers.habitGate(policy, actor, state, current, desiredKind, requestedSquare, readOnly)
    return not readOnly and SC.Habits
end

function CandidateOffers.tailoringGate(policy, actor, state, current, desiredKind, requestedSquare, readOnly)
    return not readOnly and SC.Tailoring
end

function CandidateOffers.repairGate(policy, actor, state, current, desiredKind, requestedSquare, readOnly, repairing)
    return repairing
end

CandidateOffers.gear = gearCheckActivity
CandidateOffers.radioCheck = radioCheckActivity
CandidateOffers.tidy = tidyCampActivity
CandidateOffers.weather = weatherRecoveryActivity
CandidateOffers.window = windowWatchActivity

Activities.bindCandidateProviders(CandidateOffers)

function CandidateOffers.items(actor, state, current, desiredKind)
    -- Cooldown is checked before inventory discovery and before any provider runs.
    local repair = Activities.inventoryWithCooldown
    local repairing = (desiredKind == nil or repair.requests[desiredKind])
        and not ambientCooling(state, repair.row.coolingKey, current)
    return (desiredKind == nil or repairing or Activities.inventoryRequests[desiredKind])
        and carriedItems(actor), repairing
end

function CandidateOffers.collect(actor, commands, state, current, desiredKind, requestedSquare, assessment, readOnly, utility)
    local items, repairing = CandidateOffers.items(actor, state, current, desiredKind)
    local filtered = {}
    local television, radio
    for _, provider in ipairs(CandidateOffers) do
        local policy = provider.policy
        if (desiredKind == nil or policy.requests[desiredKind])
            and (not policy.cool or not ambientCooling(state, policy.row.coolingKey, current))
            and (not provider.gate or provider.gate(policy, actor, state, current, desiredKind,
                requestedSquare, readOnly, repairing, utility)) then
            local activity, hint = provider.produce(actor, commands, state, current, desiredKind,
                requestedSquare, assessment, readOnly, items, policy)
            if activity then filtered[#filtered + 1] = activity end
            if policy.hint == "tv" then
                television = hint
            elseif policy.hint == "radio" then
                radio = hint
            end
        end
    end
    return filtered, television, radio
end

function CandidateOffers.seatedTask(filtered)
    local selected, bestScore
    for _, candidate in ipairs(filtered) do
        if Activities.seatedTasks[candidate.kind] then
            local score = tonumber(candidate.score) or 0
            if selected == nil or score > bestScore then
                selected, bestScore = candidate, score
            end
        end
    end
    return selected, bestScore
end

function CandidateOffers.mergeSeats(filtered, actor, commands, state, current, desiredKind, television, radio)
    local ambient = desiredKind == nil
    local furniture
    if ambient or Activities.chairOffer[desiredKind] then
        local furnitureStatus
        furniture, furnitureStatus = seatActivity(actor, state, current)
        local seatedTask, seatedTaskScore = CandidateOffers.seatedTask(filtered)
        local rest = furniture and Activities.bedOffer[furniture.kind] and furniture
            or radio and Activities.chairOffer[radio.kind] and radio
            or television and Activities.chairOffer[television.kind] and television or furniture
        if seatedTask ~= nil and seatedTask.borrowedFrom == nil
            and seatingStatus(actor) == "standing"
            and (rest == nil or not Activities.bedOffer[rest.kind]) then
            -- Take the seat first so the next pass can read or write there.
            -- Only a pending bed survey may have skipped the chair scan.
            local readingSeat = furniture and Activities.chairOffer[furniture.kind] and furniture
                or furnitureStatus == "searching" and seatActivity(actor, state, current, true)
            if readingSeat then
                readingSeat.score = math.max(tonumber(readingSeat.score) or 0, (seatedTaskScore or 0) + 1)
                readingSeat.fact.seatingFor = seatedTask.kind
                rest = readingSeat
            end
        end
        if rest and not rest.powerNight then filtered[#filtered + 1] = rest end
    end
    if ambient or Activities.floorOffer[desiredKind] then
        local floorRest = floorRestActivity(actor, furniture ~= nil, commands.order == "follow")
        if floorRest then filtered[#filtered + 1] = floorRest end
    end
end

function CandidateOffers.rank(filtered, actor, commands, state, current, desiredKind, utility)
    if desiredKind ~= nil then
        for index = #filtered, 1, -1 do
            if filtered[index].kind ~= desiredKind then table.remove(filtered, index) end
        end
    end
    for _, candidate in ipairs(filtered) do
        SC.DowntimeActivities.bindActivity(candidate)
        if SC.Personality and type(SC.Personality.adjustDowntime) == "function" then
            candidate.score = candidate.score
                + SC.Personality.adjustDowntime(commands.personalityProfile, candidate)
        end
        if SC.Objectives and type(SC.Objectives.activityBonus) == "function" then
            candidate.score = candidate.score
                + SC.Objectives.activityBonus(commands.objectives, candidate)
        end
    end
    local lastFact = state and state.lastFact or nil
    if type(lastFact) == "table" and tonumber(lastFact.completedAt) then
        local age = current - tonumber(lastFact.completedAt)
        if age >= 0 and age < utility.config("ambientRepeatCooldownMs")
            and Activities.repeatOfferCooldown[lastFact.activity] then
            for index = #filtered, 1, -1 do
                if filtered[index].kind == lastFact.activity then table.remove(filtered, index) end
            end
        end
    end
    if commands.order == "follow" and current < (state.followSitCooldownUntil or 0)
        and utility.characterStatValue(actor, "ENDURANCE", 1) >= 0.65 then
        for index = #filtered, 1, -1 do
            local candidate = filtered[index]
            if Activities.followOfferCooldown[candidate.kind] and not (candidate.fact and candidate.fact.seatingFor) then
                table.remove(filtered, index)
            end
        end
    end
    utility.sortByScoreDescending(filtered)
end

local AddonActivity = {}

-- The levels of downtime.define's priority (user, 2026-12-26).
-- low: above idle sitting (12 to 13), below LF's small camp tasks. normal:
-- also without the field. high: above TV and ordinary reading (up to 38),
-- below everything a resident needs: washing gear (from 40), resting on the
-- floor when tired (from 42), a wash (48), bandages (75) and bed (78).
AddonActivity.SCORES = { low = 14, normal = 24, high = 39 }

-- A follower out of breath sits down at 36 and up, so high waits for them.
function AddonActivity.scoreFor(template, actor, commands)
    local level = template.priority or "normal"
    if level == "high" and commands.order == "follow"
        and U().characterStatValue(actor, "ENDURANCE", 1) < 0.65 then level = "normal" end
    return AddonActivity.SCORES[level]
end

function AddonActivity.allowSquare(actor, square)
    local camp, watch = SC.BaseLife, SC.BaseWatch
    if not camp.withinWorkReach(square) then return false end
    local indoor = camp.outdoorNightRestricted()
        or watch and watch.isLeader and watch.isLeader(actor)
    return not indoor or camp.isOutdoorSquare(square) == false
end

function AddonActivity.seatMatches(actor, activity)
    local seating = seatingStatus(actor)
    if activity.addon.place == "floor" then return seating == "ground" end
    return seating == "furniture"
        and select(1, U().call(actor, "getSitOnFurnitureObject")) == activity.object
end

function AddonActivity.offer(template, actor, commands, state, current, desiredKind, readOnly)
    local utility, camp = U(), SC.BaseLife
    if readOnly or desiredKind or not camp or not camp.isInside(actor)
        or select(1, utility.call(actor, "getVehicle")) ~= nil
        or not AddonActivity.allowSquare(actor, actor) then return nil end
    local seating = seatingStatus(actor)
    local place = template.place
    if seating ~= "standing" and not (place == "seat" and seating == "furniture")
        and not (place == "floor" and seating == "ground") then return nil end
    local id = utility.idOf(actor)
    if not id then return nil end
    local selected = template.candidate(id)
    if (place == "point" and type(selected) ~= "table")
        or (place ~= "point" and selected ~= true) then return nil end

    local offer
    if place == "seat" then
        if seating == "furniture" then
            local object = select(1, utility.call(actor, "getSitOnFurnitureObject"))
            if object then
                offer = { kind = furnitureKind(object), object = object, square = utility.squareOf(object) }
            end
        else
            offer = seatActivity(actor, state, current, true)
        end
        if not offer or not offer.kind or not offer.square
            or not AddonActivity.allowSquare(actor, offer.square) then return nil end
        offer.nativeSeatAction = offer.kind
    elseif place == "point" then
        if not AddonActivity.allowSquare(actor, selected) then return nil end
        offer = { addonPoint = selected }
    else
        offer = {}
    end

    offer.kind, offer.durationMs = template.kind, template.durationMs
    offer.score = AddonActivity.scoreFor(template, actor, commands)
    offer.addon, offer.addonCompanion = template, id
    offer.addonAlreadySeated = seating ~= "standing"
    offer.deadlines = { selected = 0, approaching = 60000, animating = 0, waiting = 0 }
    local labelKey = SC.StableValue.addonTextKey(template.label)
    offer.fact = {
        activity = template.kind, kind = template.kind, labelKey = labelKey,
        label = type(template.label) == "string" and template.label or nil,
    }
    return offer
end

function Downtime.defineAddon(template)
    return Activities.addAddon(template, function(actor, commands, state, current, desiredKind, _, _, readOnly)
        return AddonActivity.offer(template, actor, commands, state, current, desiredKind, readOnly)
    end)
end

function AddonActivity.report(activity, outcome)
    if activity.addon and not activity.addonOutcome then
        activity.addonOutcome = outcome
        if activity.addon.finish then activity.addon.finish(activity.addonCompanion, outcome) end
    end
end

function AddonActivity.cancelOutcome(reason)
    if reason == "protected_pose_moved" or type(reason) == "string"
        and reason:find("phase_timeout:", 1, true) == 1 then return "failed" end
    return "cancelled"
end

local function candidates(actor, commands, state, current, desiredKind, requestedSquare, assessment, readOnly)
    local utility = U()
    commands = type(commands) == "table" and commands or {}
    -- A requested bed, check-in or habit bypasses the ambient providers.
    local early = Activities.earlyCandidate[desiredKind]
    if early then
        return CandidateOffers[early](actor, commands, state, current, desiredKind, readOnly)
    end
    local filtered, television, radio = CandidateOffers.collect(actor, commands, state, current,
        desiredKind, requestedSquare, assessment, readOnly, utility)
    CandidateOffers.mergeSeats(filtered, actor, commands, state, current, desiredKind, television, radio)
    CandidateOffers.rank(filtered, actor, commands, state, current, desiredKind, utility)
    return filtered
end

-- Read-only capability probe used by the base scheduler. It prevents the
-- operations queue from inventing repair/craft jobs that no resident can
-- currently perform with their real carried tools and materials.
function Downtime.canPerform(actor, desiredKind, requestedSquare)
    if not U().isValidActor(actor) or type(desiredKind) ~= "string" then
        return false, "invalid_downtime_probe"
    end
    local rows, status = candidates(actor, commandState(actor), stateFor(actor),
        U().nowMs(), desiredKind, requestedSquare, nil, true)
    return #rows > 0, rows[1] and rows[1].kind
        or status == "searching" and "bed_searching" or "no_matching_activity"
end

local function reserveActivity(actor, activity, now)
    local held = {}
    local function take(value)
        if not value then return true end
        if not reserve(value, actor, now) then return false end
        held[#held + 1] = value
        return true
    end
    -- A switched-on receiver is shared room ambience: several seated
    -- companions may listen without claiming the radio from one another.
    local definition = Activities.current(activity)
    if (not (definition and definition.sharedDevice) and not take(activity.object))
        or not take(activity.craftSurface)
        or not take(activity.watchSquare)
        or not take(activity.item) or not take(activity.material) then
        for _, value in ipairs(held) do release(value, actor) end
        return false
    end
    -- Every tile of a bed leads to the same mattress, whichever one was found.
    if definition and definition.posture == "bed" and SC.BedGeometry
        and type(SC.BedGeometry.segments) == "function" then
        activity.bedSegments = {}
        for _, segment in ipairs(SC.BedGeometry.segments(activity.object)) do
            if segment ~= activity.object then
                if not take(segment) then
                    for _, value in ipairs(held) do release(value, actor) end
                    activity.bedSegments = nil
                    return false
                end
                activity.bedSegments[#activity.bedSegments + 1] = segment
            end
        end
    end
    if activity.scraps then
        for _, item in ipairs(activity.scraps) do
            if not take(item) then
                for _, value in ipairs(held) do release(value, actor) end
                return false
            end
        end
    end
    for _, item in ipairs(activity.nativeInputs or {}) do
        if not take(item) then
            for _, value in ipairs(held) do release(value, actor) end
            return false
        end
    end
    return true
end

local function activityTargetKey(activity)
    local utility = U()
    local target = activity.object or activity.item or activity.material or activity.target
        or activity.scraps and activity.scraps[1]
    if target == nil then return tostring(activity.kind) end
    local x, y, z = utility.position(target)
    if x ~= nil then
        return tostring(activity.kind) .. ":" .. tostring(math.floor(x)) .. ":"
            .. tostring(math.floor(y)) .. ":" .. tostring(math.floor(z or 0))
    end
    return tostring(activity.kind) .. ":" .. tostring(utility.itemType(target))
end

local Lifecycle = {}

function Lifecycle.releaseComputer(actor, activity)
    if SC.ComputerUse then SC.ComputerUse.release(actor, activity) end
end

function Lifecycle.releaseBed(actor, activity, reason)
    rememberBedExit(actor, activity, reason)
    if activity.sleepStarted == true then
        local state = stateFor(actor)
        state.lastBedWakeHour = gameHours()
    end
    wakeFromBed(actor, activity)
end

function Lifecycle.saveShowerOutfit(actor, activity)
    return SC.HygieneClothing and SC.HygieneClothing.outfitForSave(actor, activity) or nil
end

function Lifecycle.cancelWorkout(actor, activity, _, reason)
    if SC.NativeWorkout then
        local stopped, why = SC.NativeWorkout.cancel(actor, activity, reason)
        if not stopped then return false, why end
    end
    return true
end

function Lifecycle.cancelHabit(actor, activity, _, reason)
    if SC.Habits and SC.Habits.handles(activity) then
        local stopped, why = SC.Habits.cancel(actor, activity, reason)
        if stopped ~= true then return false, why end
    end
    return true
end

function Lifecycle.releaseMending(actor, activity, state, reason)
    local returned, why = SC.Tailoring.release(actor, activity, reason)
    if returned ~= true then return false, why end
    state.patchProbeAt = U().nowMs() + 15000
    return true
end

function Lifecycle.restoreShower(actor, activity, _, reason)
    local restored, why = restoreShowerClothes(actor, activity, true)
    if restored ~= true then
        activity.cancelRequestedReason = reason or "shower_restore_pending"
        return false, why or "shower_clothing_restore_pending"
    end
    return true
end

function Lifecycle.releaseWindow(actor, activity)
    if activity.watchCrouched == true then
        U().call(actor, "setSneaking", activity.wasSneaking == true)
        activity.watchCrouched = nil
    end
    return true
end

function Lifecycle.releaseCleaning(actor, activity, _, reason)
    if SC.NativeActions and type(SC.NativeActions.cancelWork) == "function" then
        local called, released, pending = SC.Call.checked("downtime", "release-work-action",
            SC.NativeActions.cancelWork, actor, reason or "downtime_cancelled")
        if not called or released ~= true then
            -- Keep the exact claims while the stock action settles, but only
            -- for a bounded time: a refusal that never clears releases them.
            local now = U().nowMs()
            local since = activity.cleanCancelPendingSince or now
            local effects = activity.definition and activity.definition.releaseEffects
            if now - since < (effects and effects.pendingLimitMs or 0) then
                activity.cleanCancelPendingSince = since
                activity.cancelRequestedReason = reason or "downtime_cancelled"
                activity.cleanCancelPending = true
                return false, pending or "native_cleaning_release_pending"
            end
            debugTrace(actor, "clean_cancel_expired", activity, pending or "native_cleaning_release_pending")
            activity.cleanCancelPending = nil
        end
    end
    return true
end

function Lifecycle.retireFurniture(actor, activity, reason)
    return Downtime._retireFurnitureApproach(actor, activity, reason or "downtime_cancelled")
end

function Lifecycle.abandonDiary(actor, activity)
    -- An interrupted entry leaves no page behind.
    if SC.Diary and type(SC.Diary.abandonWrite) == "function" then
        pcall(SC.Diary.abandonWrite, actor, activity.diary)
    end
end

function Lifecycle.releaseNativeCare(actor, activity, reason)
    if activity.nativeStarted and SC.NativeActions
        and SC.NativeActions.ownsDowntimeAction(actor, activity) then
        local okay, stopped, why = pcall(SC.NativeActions.cancelWork, actor, reason or "downtime_cancelled")
        if not okay or stopped ~= true then return false, why or "native_care_release_pending" end
    end
    return true
end

function Lifecycle.releaseApproach(actor, activity, reason, effects)
    if SC.NativeActions and type(SC.NativeActions.cancelVisual) == "function"
        and activity.startedAt and not (effects and effects.skipVisual) then
        SC.Call.checked("downtime", "release-visual-action",
            SC.NativeActions.cancelVisual, actor, reason or "downtime_cancelled")
    end
    if effects and effects.route then
        local retired, why = effects.route(actor, activity, reason)
        if retired ~= true then return false, why end
    elseif activity.approaching and SC.Navigation and type(SC.Navigation.cancel) == "function" then
        SC.Call.checkedUnless("downtime", "release-path", false,
            SC.Navigation.cancel, actor, reason or "downtime_cancelled")
    end
    return true
end

function Lifecycle.releaseAddon(actor, activity, _, reason)
    local runId = activity.addonRunId
    if not runId then return true end
    local steps, native = SC.WorkSteps, SC.NativeActions
    local forced = reason == "death roster cleanup" or reason == "actor_unload"
        or reason == "explicit actor removal"
    if not forced and activity.addon.place ~= "point" and activity.actionAccepted then
        local released, why = steps.detach(actor, runId, reason, true)
        if released ~= true then return false, why end
        local service = supervisor()
        if service and activity.supervisorToken and activity.supervisorToken.protectedPose then
            service.markVisualVerified(activity.supervisorToken)
        end
        local standing, reasonStanding = native.leaveSeating(actor)
        if standing ~= true then
            activity.cancelRequestedReason = reason
            return false, reasonStanding or "addon_downtime_standing"
        end
    end
    return steps.detach(actor, runId, reason)
end

Activities.bindEffectHooks("releaseEffects", Lifecycle)

local function releaseDowntimeResources(actor, state, activity, reason, outcome)
    activity = activity or state and state.active
    if not activity then return true, reason or "no_activity" end
    local definition = activity.definition
    if definition == nil then definition = Activities.bindActivity(activity).definition end
    local effects = definition and definition.releaseEffects
    if effects and effects.owner then
        local stopped, why = effects.owner(actor, activity, state, reason)
        if stopped ~= true then return false, why end
    end
    local stopped, why = Lifecycle.releaseNativeCare(actor, activity, reason)
    if stopped ~= true then return false, why end
    if effects and effects.resources then
        local released, resourceReason = effects.resources(actor, activity, state, reason)
        if released ~= true then return false, resourceReason end
    end
    local retired, routeReason = Lifecycle.releaseApproach(actor, activity, reason, effects)
    if retired ~= true then return false, routeReason end
    releaseActivity(actor, activity, reason)
    if effects and effects.after then effects.after(actor, activity) end
    if state and state.active == activity then state.active = nil end
    if CoreLifecycle.activityEvents then
        CoreLifecycle.activityEvents.endActivity(actor, activity, outcome
            or (activity.activityFailurePending and "failed" or AddonActivity.cancelOutcome(reason)))
    end
    if activity.addon then AddonActivity.report(activity, outcome or "cancelled") end
    return true, reason or "cancelled"
end

function Lifecycle.retryLeader(_, state)
    state.leaderCheckInRetryAt = U().nowMs() + 120000
end

function Lifecycle.retryComputer(_, state)
    state.computerRetryAt = U().nowMs() + 120000
end

function Lifecycle.retryCleaning(activity, state)
    if activity.square then
        state.cleanRetryAt = state.cleanRetryAt
            or setmetatable({}, { __mode = "k" })
        state.cleanRetryAt[activity.square] = U().nowMs() + 120000
    end
end

function Lifecycle.coolSeat(activity, state, reason)
    -- A blocked route belongs to this seat. Other seat failures may affect
    -- every nearby chair, so keep the broader backoff for those failures.
    coolFurniture(state, activity.object, U().nowMs())
    local routeBlocked = reason == "seat_spot_busy"
        or type(reason) == "string"
        and (string.find(reason, "path_blocked:", 1, true) == 1
            or reason == "no_interaction_targets")
    if not routeBlocked then
        state.furnitureBackoffUntil = U().nowMs()
            + (U().config("downtimeFurnitureFailureCooldownMs"))
    end
end

Activities.bindHooks("fail", Lifecycle)

local function failActivity(actor, state, reason, detail, unstarted)
    local activity = unstarted or state and state.active
    if not activity then return false, reason or "no_activity" end
    debugTrace(actor, "finish_blocked", activity, reason)
    local definition = activity.definition
    if definition == nil then definition = Activities.bindActivity(activity).definition end
    if definition and definition.fail then definition.fail(activity, state, reason) end
    if unstarted then
        -- Early care refusals own reservations but have no native work to undo.
        releaseActivity(actor, activity, reason)
    else
        if activity.addon then activity.addonFailure = reason or "addon_downtime_failed" end
        local released, releaseReason = releaseDowntimeResources(actor, state, activity, reason, "failed")
        if released ~= true then
            if CoreLifecycle.activityEvents then activity.activityFailurePending = true end
            return true, releaseReason or "native_care_release_pending"
        end
    end
    state.nextEvaluationAt = U().nowMs() + (U().config("downtimeIntervalMs"))
    local service = supervisor()
    if service and activity.supervisorToken
        and service.isCurrent(activity.supervisorToken) then
        service.fail(activity.supervisorToken, reason or "downtime_failed", detail)
    end
    return false, reason or "downtime_failed"
end

local function beginSupervisedActivity(actor, state, activity)
    local service = supervisor()
    if not service then return true end
    local definition = Activities.current(activity)
    local posture = definition and definition.posture
    local token, reason = service.begin(actor, {
        owner = "downtime", action = tostring(activity.kind),
        targetKey = activityTargetKey(activity),
        targetLabel = activity.item and U().itemName(activity.item)
            or activity.addon and activity.addon.label or activity.kind,
        priority = service.Priority.DOWNTIME,
        interruptible = true, requiresVisual = false,
        passengerPose = definition and definition.passengerPose or false,
        -- Vanilla furniture rest can shift the actor about 0.3 tile after it
        -- reports a seated pose. Keep the generic 0.25-tile invariant for
        -- other work, but allow that final cushion alignment here.
        poseMaximumDisplacement = (posture == "furniture" or posture == "bed") and 0.5 or nil,
        deadlines = activity.deadlines,
        allowedMovementPhases = activity.addon and { approaching = true, animating = true } or nil,
        allowedActions = {
            [activity.nativeSeatAction or activity.kind] = true,
            move_to_seat = true, move_to_water_source = true, move_to_corpse = true,
            move_to_base_storage = true, move_to_window = true,
            loot_container = definition and definition.mending
                or SC.Habits and SC.Habits.handles(activity) or nil,
            move_to_light_switch = true, face_alert = true,
            move_to_clean_stain = true, move_to_tv = true,
            move_to_radio = true,
            move_to_computer = true,
            move_to_base_check_in = true,
            sit_ground = true, stand_ground = true,
            -- A seated companion may yawn or stretch without getting up.
            ext_gesture = true,
        },
        onCancel = function(_, cancelReason)
            return releaseDowntimeResources(actor, state, activity,
                cancelReason or "downtime_cancelled", activity.addon and AddonActivity.cancelOutcome(cancelReason))
        end,
        metadata = { commandSerial = activity.commandSerial or 0, addonDowntime = activity.addon and true or nil },
    })
    if not token then
        if service.containsDeferredStatus and service.containsDeferredStatus(reason) then
            -- Urgent survival work was dispatched for this actor during begin(); the
    -- companion is committed to it this cycle.  That is the urgent succeeding,
    -- not this action failing, so report a deferral the decision layer can
    -- recognise instead of a refusal that would cool the target down.
            return false, "deferred:" .. tostring(reason)
        end
        return false, reason or "downtime_owner_rejected"
    end
    activity.supervisorToken = token
    if SC.BodyLanguage then SC.BodyLanguage.begun(actor, activity) end
    local resources = {}
    if activity.object and not (definition and definition.sharedDevice) then
        resources[#resources + 1] = activity.object
    end
    if activity.item then resources[#resources + 1] = activity.item end
    if activity.material then resources[#resources + 1] = activity.material end
    for _, value in ipairs(activity.scraps or {}) do resources[#resources + 1] = value end
    if definition and definition.mending then
        for _, entry in ipairs(activity.entries) do resources[#resources + 1] = entry.item end
    end
    for _, value in ipairs(resources) do
        if value then
            local reserved, reserveReason = service.reserve(token, value, "downtime_resource")
            if reserved ~= true then
                service.fail(token, reserveReason or "reservation_lost")
                activity.supervisorToken = nil
                return false, reserveReason or "reservation_lost"
            end
        end
    end
    return true
end

local function startSupervisedVisual(actor, activity, detail)
    if not SC.NativeActions or type(SC.NativeActions.visualStatus) ~= "function" then
        return true
    end
    local service = supervisor()
    if not service or not activity.supervisorToken then return true end
    return service.expectVisual(activity.supervisorToken, detail)
end

local function transitionActivity(activity, phase, detail)
    local service = supervisor()
    if not service or not activity.supervisorToken then return true, phase end
    return service.transition(activity.supervisorToken, phase, detail)
end

local function startNativeCare(actor, state, activity, current)
    local nativeCare = SC.NativeCareActions
    if not SC.NativeActions or not nativeCare or not nativeCare.startDowntimeAction then
        return false, "native_care_unavailable", state.active ~= activity and activity or nil
    end
    state.active = activity
    local definition = Activities.current(activity)
    local accepted, reason = nativeCare.startDowntimeAction(actor, activity, function()
        if states[actor] ~= state or state.active ~= activity
            or (commandState(actor).commandSerial or 0) ~= activity.commandSerial then return false end
        if definition and definition.mending and not SC.Tailoring.eligible(actor, commandState(actor)) then return false end
        if activity.object and (not washSourceValid(activity.object)
            or not washSourceInReach(actor, activity)) then return false end
        if activity.craftSurface and (not reservations[activity.craftSurface]
            or reservations[activity.craftSurface].actor ~= actor) then return false end
        for _, item in ipairs(activity.nativeInputs or {}) do
            if not reservations[item] or reservations[item].actor ~= actor then return false end
        end
        if definition and definition.washDressing and activity.waterItem then
            local entries = SC.BandageWash.inventoryEntries(actor)
            if not entries or not washSemiSafe(actor)
                or hasCleanDressing(actor, entries, activity.washOutputs) then return false end
        end
        return true
    end)
    if accepted ~= true then return false, reason end
    activity.startedAt, activity.actionAccepted, activity.approaching = current, true, nil
    local transitioned, why = transitionActivity(activity, "animating", { action = activity.kind, native = true })
    if transitioned ~= true then return false, why or "native_care_phase_rejected" end
    return true, activity.kind
end

local function startCareActivity(actor, state, activity, current)
    local definition = Activities.current(activity)
    if definition and definition.showerInterior then
        if not showerSourceValid(activity.object) then
            return false, "shower_source_unavailable", state.active ~= activity and activity or nil
        end
        state.active, activity.startedAt, activity.actionAccepted = activity, current, true
        local ready, why = undressForShower(actor, activity)
        if ready == false then return false, why end
        if ready == nil then
            local transitioned, reason = transitionActivity(activity, "animating", {action="shower",native=true})
            return transitioned == true, reason or why
        end
        if not activity.showerSpeech then showerStartSpeech(actor); activity.showerSpeech = true end
    end
    return startNativeCare(actor, state, activity, current)
end

function RecipeReading.start(actor, activity, now)
    local native, utility = SC.TrapCraftWork, U()
    if not SC.NativeActions or not native or type(native.startRecipeReading) ~= "function" then
        return false, "recipe_reading_unavailable"
    end
    local state, item = stateFor(actor), activity.item
    local jobId = "downtime_recipe:" .. tostring(now)
    local accepted, reason, nativeTicks = native.startRecipeReading(actor, {
        jobId = jobId,
        activity = activity,
        item = item,
        validate = function()
            return states[actor] == state and state.active == activity
                and readingLightAvailable(actor)
                and (commandState(actor).commandSerial or 0) == activity.commandSerial
                and reservations[item] and reservations[item].actor == actor
                and (not activity.borrowedOwner
                    or utility.directInteractionAccess(actor, activity.borrowedOwner) == true)
        end,
        observe = function(learned)
            activity.nativeCompleted = true
            activity.fact.finishedBook, activity.fact.learnedRecipes = true, learned
            if SC.TrapCraftWork then SC.TrapCraftWork.noteRecipeLearned(actor, learned) end
            local data = select(1, utility.call(item, "getModData"))
            local loan = type(data) == "table" and data.SC_BookLoan or nil
            if type(loan) == "table" and loan.actorId == utility.idOf(actor) then
                loan.finished = true
            end
            return true
        end,
    })
    if accepted ~= true then return false, reason end
    if nativeTicks and nativeTicks > 0 and nativeTicks < math.huge then
        -- Give the stock action room for long sandbox days and slow readers.
        activity.deadlines.animating = math.max(activity.deadlines.animating, nativeTicks * 100)
    end
    activity.nativeStarted, activity.nativeStartedAt = true, now
    activity.recipeReadingJobId = jobId
    activity.startedAt, activity.actionAccepted, activity.approaching = now, true, nil
    local transitioned, why = transitionActivity(activity, "animating", { action = "read", native = true })
    if transitioned ~= true then return false, why or "recipe_reading_phase_rejected" end
    return true, "read"
end

function SkillReading.passenger(actor)
    local utility = U()
    local vehicle, readVehicle = utility.call(actor, "getVehicle")
    if not readVehicle then return false end
    if not vehicle then return true end
    local seat, readSeat = utility.call(vehicle, "getSeat", actor)
    local driving, readDriving = utility.call(vehicle, "isDriver", actor)
    if not readSeat or type(seat) ~= "number" or seat < 0 or seat ~= math.floor(seat)
        or not readDriving or driving ~= false then return false end
    return true, vehicle, seat
end

function SkillReading.observe(actor, activity, item, phase)
    local utility = U()
    if item ~= activity.item then return false, "skill_reading_book_changed" end
    if not utility.inventoryContains(utility.inventory(actor), item) then
        return phase == "interrupted", "skill_reading_book_changed"
    end
    local fullType = activity.fact.itemType
    local pages, readable = utility.call(actor, "getAlreadyReadPages", fullType)
    local total = activity.fact.pagesTotal
    if not readable or type(pages) ~= "number" or pages < 0 or pages > total
        or pages ~= math.floor(pages) or phase == "completed" and pages ~= total then
        return false, "skill_reading_progress_unverified"
    end
    local data = select(1, utility.call(actor, "getModData"))
    if type(data) ~= "table" then return false, "skill_reading_ledger_unavailable" end
    local before = activity.fact.pagesBefore
    local after = math.max(activity.fact.pagesAfter, pages)
    if after > 0 then
        data.SC_ReadingPages = type(data.SC_ReadingPages) == "table" and data.SC_ReadingPages or {}
        data.SC_ReadingPages[fullType] = after
    end
    if after ~= activity.fact.pagesAfter or phase == "completed" then
        noteBookPages(actor, activity, before, after, total)
    end
    if phase == "completed" then activity.nativeCompleted = true end
    return true
end

function SkillReading.start(actor, activity, now)
    local native, utility = SC.NativeCareActions, U()
    if not SC.NativeActions or not native or type(native.startSkillBookReading) ~= "function" then
        return false, "skill_reading_unavailable"
    end
    local item, state = activity.item, stateFor(actor)
    local eligible, trained = readingEligible(actor, item)
    local allowed, vehicle, seat = SkillReading.passenger(actor)
    if not eligible or not trained or not allowed then return false, "skill_reading_not_useful" end
    local fullType = utility.itemType(item)
    local before, total = readingProgress(actor, item)
    local data = select(1, utility.call(actor, "getModData"))
    local current, readable = utility.call(actor, "getAlreadyReadPages", fullType)
    if not readable or type(current) ~= "number" or type(data) ~= "table"
        or before >= total or before ~= math.floor(before) or total ~= math.floor(total)
        or total > 1000000 then return false, "skill_reading_progress_unverified" end
    if current ~= before then
        local _, written = utility.call(actor, "setAlreadyReadPages", fullType, before)
        local observed, known = utility.call(actor, "getAlreadyReadPages", fullType)
        if not written or not known or observed ~= before then
            return false, "skill_reading_progress_unverified"
        end
    end

    local jobId = "downtime_skill_book:" .. tostring(now)
    activity.fact.itemType = fullType
    noteBookPages(actor, activity, before, before, total)
    local accepted, reason = native.startSkillBookReading(actor, {
        jobId = jobId,
        activity = activity,
        item = item,
        validate = function()
            if states[actor] ~= state or state.active ~= activity
                or (commandState(actor).commandSerial or 0) ~= activity.commandSerial
                or not reservations[item] or reservations[item].actor ~= actor then
                return false, "skill_reading_intent_changed"
            end
            local validSeat, currentVehicle, currentSeat = SkillReading.passenger(actor)
            if not validSeat or currentVehicle ~= vehicle or currentSeat ~= seat then
                return false, "passenger_read_interrupted"
            end
            if activity.borrowedOwner
                and utility.directInteractionAccess(actor, activity.borrowedOwner) ~= true then
                return false, "skill_reading_shelf_out_of_reach"
            end
            if not readingLightAvailable(actor) then return false, "skill_reading_too_dark" end
            if not readingEligible(actor, item) then return false, "skill_reading_level_changed" end
            return true
        end,
        observe = function(reader, book, phase)
            if reader ~= actor then return false, "skill_reading_reader_changed" end
            return SkillReading.observe(actor, activity, book, phase)
        end,
    })
    if accepted ~= true then return false, reason end
    activity.nativeStarted, activity.nativeStartedAt = true, now
    activity.skillReadingJobId = jobId
    activity.startedAt, activity.actionAccepted, activity.approaching = now, true, nil
    local transitioned, why = transitionActivity(activity, "animating", { action = "read", native = true })
    if transitioned ~= true then return false, why or "skill_reading_phase_rejected" end
    return true, "read"
end

local function approachBorrowedReadingSource(actor, activity)
    local utility = U()
    if not activity.borrowedOwner or not activity.borrowedFrom
        or not utility.inventoryContains(activity.borrowedFrom, activity.item) then
        return false, "borrowed_book_unavailable"
    end
    local atSource, targets, accessReason = utility.directInteractionAccess(
        actor, activity.borrowedOwner)
    if atSource == true then return true, "arrived" end
    if accessReason == "no_interaction_targets" then return false, accessReason end
    if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return false, "navigation_unavailable"
    end
    local accepted, status = SC.Navigation.requestAny(actor, targets, "walk", {
        action = "move_to_base_storage",
        targetSquare = utility.squareOf(activity.borrowedOwner),
        object = activity.borrowedOwner,
        container = activity.borrowedFrom,
        item = activity.item,
        arrivalDistance = 0.35,
        requireSameSquare = true,
        continuousApproach = true,
        workCampOnly = activity.crossFloor == true,
        supervisorToken = activity.supervisorToken,
    })
    return accepted == true, status
end

-- Selection happens across the room and checkout happens a walk later, so the
-- policy that authorised the choice is re-read at the moment the item actually
-- changes hands. The player can un-register the shelf, raise the reserve,
-- protect the book or remove the other copies during that walk; the selected
-- copy then becomes the reserved last copy and must stay on the shelf.
local function borrowedCheckoutAuthorized(actor, activity)
    if activity.borrowedStorageId == nil then return true end
    local utility = U()
    local base = SC.BaseLife
    if not base or type(base.storage) ~= "function"
        or type(base.resolveContainer) ~= "function"
        or type(base.availableCountExact) ~= "function" then
        return false, "base_storage_unavailable"
    end
    local storage = base.storage(activity.borrowedStorageId)
    if type(storage) ~= "table" then return false, "borrowed_book_storage_changed" end
    if not base.withdrawable(storage) then return false, "borrowed_book_withdrawals_disabled" end
    local container = base.resolveContainer(storage)
    if container == nil or container ~= activity.borrowedFrom then
        return false, "borrowed_book_storage_changed"
    end
    if not utility.inventoryContains(container, activity.item) then
        return false, "borrowed_book_unavailable"
    end
    if base.availableCountExact(storage, utility.itemType(activity.item)) < 1 then
        return false, "borrowed_book_reserved"
    end
    if SC.PersonalItems and type(SC.PersonalItems.isProtected) == "function"
        and SC.PersonalItems.isProtected(activity.item, actor, "camp_reading_borrow") then
        return false, "borrowed_book_protected"
    end
    return true
end

local function startBorrowedReading(actor, activity, now)
    local utility = U()
    local atSource = utility.directInteractionAccess(actor, activity.borrowedOwner)
    if atSource ~= true then return false, "borrowed_book_source_not_in_reach" end
    local authorized, authorizedReason = borrowedCheckoutAuthorized(actor, activity)
    if authorized ~= true then return false, authorizedReason or "borrowed_book_unavailable" end
    local inventory = utility.inventory(actor)
    local transferred, transferReason = utility.transferItemVerified(
        activity.borrowedFrom, inventory, activity.item)
    if transferred ~= true then
        return false, transferReason or "borrowed_book_transfer_failed"
    end
    activity.borrowedReading = true
    local itemData = select(1, utility.call(activity.item, "getModData"))
    if type(itemData) == "table" then
        itemData.SC_BookLoan = {
            actorId = utility.idOf(actor), storageId = activity.borrowedStorageId,
            finished = false,
        }
    end
    if activity.recipeReading or activity.skillReading then
        local reader = activity.recipeReading and RecipeReading or SkillReading
        local started, reason = reader.start(actor, activity, now)
        if started ~= true then
            if not activity.nativeStarted and type(itemData) == "table" and type(itemData.SC_BookLoan) == "table" then
                itemData.SC_BookLoan.finished = true
            end
            return false, reason
        end
    else
        local expected, expectedReason = startSupervisedVisual(actor, activity, {
            action = activity.kind,
        })
        if expected ~= true then return false, expectedReason or "visual_registration_failed" end
        if not utility.move(actor, "walk", {
            action = activity.kind,
            item = activity.item,
            object = activity.borrowedOwner,
            downtime = true,
            durationMs = activity.durationMs or Study.duration(activity.kind),
            supervisorToken = activity.supervisorToken,
        }) then
            return false, "animation_rejected"
        end
        activity.approaching = nil
        activity.actionAccepted = true
        activity.startedAt = now
        transitionActivity(activity, "animating", { action = activity.kind })
    end
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        local title = select(1, utility.call(activity.item, "getDisplayName"))
        pcall(SC.Dialogue.say, actor, "reading.choose", nil,
            { tostring(title or utility.itemType(activity.item)) })
        stateFor(actor).lastBookSpeakAt = now
    end
    return true, activity.kind
end

local function watchWindowValid(actor, activity)
    local utility = U()
    if utility.squareOf(activity.object) == nil
        or not sameBuilding(utility.squareOf(actor), activity.square) then return false end
    if not SC.Navigation or type(SC.Navigation.standingSquareClear) ~= "function"
        or not SC.Navigation.standingSquareClear(actor, activity.square) then return false end
    return true
end

local function approachWatchWindow(actor, activity)
    if not watchWindowValid(actor, activity) then return false, "window_watch_unavailable" end
    if U().movingBlocker(activity.square, actor) then
        local current = U().nowMs()
        activity.busySince = activity.busySince or current
        if SC.Navigation and type(SC.Navigation.cancel) == "function" then
            SC.Navigation.cancel(actor, "window_spot_busy")
        end
        if current - activity.busySince > 8000 then return false, "window_spot_busy" end
        return true, "window_spot_busy"
    end
    activity.busySince = nil
    if U().sameSquare(actor, activity.square) then return true, "arrived" end
    if not SC.Navigation or type(SC.Navigation.request) ~= "function" then
        return false, "navigation_unavailable"
    end
    return SC.Navigation.request(actor, activity.square, "walk", {
        action = "move_to_window", targetSquare = activity.square,
        object = activity.object, requireSameSquare = true,
        continuousApproach = true, supervisorToken = activity.supervisorToken,
    })
end

local function startWindowWatch(actor, activity, now)
    if not watchWindowValid(actor, activity)
        or not U().sameSquare(actor, activity.square)
        or U().movingBlocker(activity.square, actor) then
        return false, "window_watch_unavailable"
    end
    local curtain = windowCurtain(activity.object)
    if curtain ~= nil and not objectOpen(curtain) then
        if not SC.Navigation or type(SC.Navigation.interact) ~= "function" then
            return false, "curtain_interaction_unavailable"
        end
        local opened, reason = SC.Navigation.interact(actor, curtain, "open_curtain")
        if not opened and (reason == "curtain_cooldown" or reason == "reserved") then
            activity.curtainWaitSince = activity.curtainWaitSince or now
            if now - activity.curtainWaitSince > 10000 then
                return false, "curtain_open_timeout"
            end
            activity.approaching = true
            transitionActivity(activity, "approaching", { status = "waiting_for_curtain" })
            return true, "waiting_for_curtain"
        end
        if not opened or not objectOpen(curtain) then
            return false, reason or "curtain_open_failed"
        end
    end
    activity.curtainWaitSince = nil
    if activity.wasSneaking == nil then
        activity.wasSneaking = select(1, U().call(actor, "isSneaking")) == true
    end
    if not U().move(actor, "walk", {
        action = "face_alert", targetPosition = activity.watchTarget,
        weaponReady = false, downtime = true,
        supervisorToken = activity.supervisorToken,
    }) then return false, "window_watch_facing_rejected" end
    if activity.watchCrouched == nil then
        local x, y = U().position(activity.square)
        -- A few lookout positions call for a low silhouette; this is chosen
        -- once for the whole pause so the posture cannot flicker every tick.
        local crouch = x and y and (math.abs(math.floor(x * 17 + y * 31
            + now / 60000)) % 3 == 0)
        if crouch or activity.wasSneaking then
            local _, set = U().call(actor, "setSneaking", true)
            if set then activity.watchCrouched = true end
        end
    end
    activity.approaching = nil
    activity.actionAccepted = true
    activity.startedAt = now
    if SC.Oddballs and type(SC.Oddballs.groupForActor) == "function"
        and SC.OddballSpiffo and type(SC.OddballSpiffo.windowDuty) == "function" then
        local group = SC.Oddballs.groupForActor(actor)
        if group and group.oddball
            and group.oddball.id == "window_spiffo_kevin" then
            pcall(SC.OddballSpiffo.windowDuty, actor, activity.square)
        end
    end
    transitionActivity(activity, "settling", { action = activity.kind })
    return true, activity.kind
end

local function approachTidyCamp(actor, activity)
    if not tidyCampValid(actor, activity) then return false, "tidy_storage_unavailable" end
    local atStorage, targets, reason = U().directInteractionAccess(actor, activity.object)
    if atStorage == true then return true, "arrived" end
    if reason == "no_interaction_targets" then return false, reason end
    if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return false, "navigation_unavailable"
    end
    return SC.Navigation.requestAny(actor, targets, "walk", {
        action = "move_to_base_storage", targetSquare = activity.square,
        object = activity.object, container = activity.container,
        arrivalDistance = 0.35, requireSameSquare = true,
        continuousApproach = true, supervisorToken = activity.supervisorToken,
        workCampOnly = activity.crossFloor == true,
    })
end

local function startTidyCamp(actor, activity, now)
    if not tidyCampValid(actor, activity)
        or U().directInteractionAccess(actor, activity.object) ~= true then
        return false, "tidy_storage_unavailable"
    end
    local expected, reason = startSupervisedVisual(actor, activity, {
        action = activity.kind,
    })
    if expected ~= true then return false, reason or "visual_registration_failed" end
    if not U().move(actor, "walk", {
        action = activity.kind, object = activity.object,
        downtime = true, durationMs = activity.durationMs,
        supervisorToken = activity.supervisorToken,
    }) then return false, "animation_rejected" end
    activity.approaching = nil
    activity.actionAccepted = true
    activity.startedAt = now
    transitionActivity(activity, "animating", { action = activity.kind })
    return true, activity.kind
end

local function approachCleanBase(actor, activity)
    if not cleanBaseValid(actor, activity) then return false, "clean_stain_unavailable" end
    local atStain, targets, reason = U().directInteractionAccess(actor, activity.square)
    if atStain == true then return true, "arrived" end
    if reason == "no_interaction_targets" then return false, reason end
    if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return false, "navigation_unavailable"
    end
    return SC.Navigation.requestAny(actor, targets, "walk", {
        action = "move_to_clean_stain", targetSquare = activity.square,
        arrivalDistance = 0.35, requireSameSquare = true,
        continuousApproach = true, supervisorToken = activity.supervisorToken,
        workCampOnly = activity.crossFloor == true,
    })
end

local function startCleanBase(actor, activity, now)
    if not cleanBaseValid(actor, activity)
        or U().directInteractionAccess(actor, activity.square) ~= true then
        return false, "clean_stain_unavailable"
    end
    local cleaning = SC.CleaningSupplies
    if not SC.NativeActions or not cleaning or type(cleaning.startCleanBlood) ~= "function" then
        return false, "native_cleaning_unavailable"
    end
    if SC.Navigation and type(SC.Navigation.cancel) == "function" then
        SC.Call.checkedUnless("downtime", "cleaning-interaction-path", false,
            SC.Navigation.cancel, actor, "cleaning_interaction")
    end
    local amount = cleaningLiquidAmount(activity.material)
    local started, reason = cleaning.startCleanBlood(actor,
        activity.square, activity.item, activity.material)
    if started ~= true then return false, reason or "native_cleaning_rejected" end
    activity.cleanerBefore = amount
    activity.approaching = nil
    activity.actionAccepted = true
    activity.startedAt = now
    transitionActivity(activity, "animating", { action = activity.kind })
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        pcall(SC.Dialogue.say, actor, "downtime.clean_start", nil,
            { surface = activity.surface })
    end
    return true, activity.kind
end

local function bedSleepPosture(actor, activity)
    local utility = U()
    local posture = utility.call(actor, "isOnBed") == true and "bed"
        or utility.call(actor, "isSittingOnFurniture") == true and "furniture" or nil
    if not posture or activity.sleepPosture and posture ~= activity.sleepPosture then return nil end
    local object = utility.call(actor, "getSitOnFurnitureObject")
    if not object then return nil end
    -- Native entry may select another segment of the reserved mattress.
    if object == activity.object then return posture, object end
    for _, segment in ipairs(activity.bedSegments or {}) do
        if segment == object then return posture, object end
    end
    return nil
end

local function startBedSleep(actor, activity)
    local utility = U()
    local posture, bed = bedSleepPosture(actor, activity)
    if not posture then return false, "native_bed_pose_unverified" end
    activity.sleepFatigueStart = utility.clamp(tonumber(
        utility.characterStatValue(actor, "FATIGUE", 0)) or 0, 0, 1)
    utility.call(actor, "setBed", bed)
    local bedType
    if ISWorldObjectContextMenu
        and type(ISWorldObjectContextMenu.getBedQuality) == "function" then
        local ok, value = pcall(ISWorldObjectContextMenu.getBedQuality,
            actor, bed)
        if ok then bedType = value end
    end
    bedType = bedType or select(1, utility.call(bed, "getBedType"))
        or "averageBed"
    utility.call(actor, "setBedType", bedType)
    activity.gameDurationHours = adjustedBedHours(actor, bedType,
        tonumber(activity.gameDurationHours) or 6)
    local time
    if type(getGameTime) == "function" then
        local ok, value = pcall(getGameTime)
        if ok then time = value end
    end
    local timeOfDay = time and select(1, utility.call(time, "getTimeOfDay")) or nil
    if tonumber(timeOfDay) then
        utility.call(actor, "setForceWakeUpTime",
            (tonumber(timeOfDay) + activity.gameDurationHours) % 24)
    end
    utility.call(actor, "setAsleepTime", 0)
    local _, set = utility.call(actor, "setAsleep", true)
    if not set or utility.call(actor, "isAsleep") ~= true then
        utility.call(actor, "setAsleep", false)
        return false, "native_sleep_rejected"
    end
    activity.sleepStarted = true
    activity.sleepPosture = posture
    if posture == "bed" then
        -- Use the game's AwakeToAsleep transition and Bob_Asleep loop. Cots
        -- using furniture seating retain that supported pose instead.
        local _, selected = utility.call(actor, "setVariable", "OnBedAnim", "Asleep")
        activity.sleepBedPose = selected == true
    end
    activity.startedGameHour = gameHours()
    return true
end

local function sleepElapsedHours(activity, current)
    local hour = gameHours()
    if hour ~= nil and activity.startedGameHour ~= nil then
        return math.max(0, hour - activity.startedGameHour)
    end
    return math.max(0, current - (activity.startedAt or current))
        / math.max(1, tonumber(activity.durationMs) or 1200000)
        * math.max(0.1, tonumber(activity.gameDurationHours) or 6)
end

local function recoverBedSleep(actor, activity, elapsed)
    if SC.NativeActions and SC.NativeActions.alignSleepingBedModel then
        SC.NativeActions.alignSleepingBedModel(actor)
    end
    local duration = math.max(0.1, tonumber(activity.gameDurationHours) or 6)
    local fraction = math.min(1, elapsed / duration)
    local target = math.max(0.08, (activity.sleepFatigueStart or 0.5)
        * (1 - 0.9 * fraction))
    local stats = select(1, U().call(actor, "getStats"))
    local statOk, fatigueStat = pcall(function()
        return CharacterStat and CharacterStat.FATIGUE or nil
    end)
    if not statOk then fatigueStat = nil end
    local currentFatigue = U().characterStatValue(actor, "FATIGUE", target)
    if stats and fatigueStat and currentFatigue > target then
        U().call(stats, "set", fatigueStat, target)
    end
end

function Downtime.startMending(actor, state, activity, commands, now)
    if not reserveActivity(actor, activity, now) then return failActivity(actor, state, "reserved") end
    local ready, reason = SC.Tailoring.withdraw(actor, activity, commands)
    if ready == false then return failActivity(actor, state, reason) end
    if ready ~= true then
        activity.approaching = true
        transitionActivity(activity, "approaching", { action = activity.kind })
        return true, "getting_mending_supplies"
    end
    local started, why = startNativeCare(actor, state, activity, now)
    if not started then return failActivity(actor, state, why) end
    return true, "patch"
end

local beginActivity
do
    local Begin = {}

    function Begin.prepareCare(actor, activity, duration, approach)
        if not SC.NativeCareActions or not SC.NativeCareActions.handles(activity.kind, activity) then return true end
        local prepared, reason = SC.NativeCareActions.prepare(actor, activity)
        if not prepared then return false, reason end
        activity.deadlines = { animating = duration or 180000, approaching = approach }
        return true
    end

    function Begin.prepareShower(actor, activity)
        local square = U().squareOf(activity.object)
        if not square or not U().isSquareFree(square) then return false, "shower_interior_blocked" end
        activity.square = square
        return Begin.prepareCare(actor, activity, 360000)
    end

    function Begin.preparePatch(actor, activity)
        return Begin.prepareCare(actor, activity, 180000, 45000)
    end

    function Begin.prepareReplacement(actor)
        if not SC.Medical or type(SC.Medical.replaceDirtyBandage) ~= "function" then
            return false, "medical_unavailable"
        end
        return SC.Medical.replaceDirtyBandage(actor)
    end

    function Begin.prepareRead(actor, activity)
        if not activity.recipeReading then
            local _, trained = readingEligible(actor, activity.item)
            activity.skillReading = trained ~= nil
        end
        return true
    end

    function Begin.timeRest(actor, activity, commands, now, duration, canFollowPause)
        if duration then
            local fatigue = U().clamp(tonumber(
                U().characterStatValue(actor, "FATIGUE", 0)) or 0, 0, 1)
            activity.gameDurationHours = restHours(actor, activity.kind, fatigue, now)
            activity.durationMs = duration
        end
        if canFollowPause and commands.order == "follow" then
            activity.followPause = true
            activity.recoveryRest = U().characterStatValue(actor, "ENDURANCE", 1) < 0.65
            activity.gameDurationHours = nil
            activity.durationMs = activity.fact and activity.fact.seatingFor and 1500
                or activity.recoveryRest and (U().config("followSitRecoveryMaximumMs"))
                or (U().config("followSitDurationMs"))
        end
        activity.deadlines = activity.deadlines or {}
        activity.deadlines.animating = U().config("bedEntryTimeoutMs")
        -- The world clock and ordinary danger/order cancellations own game-time rest.
        activity.deadlines.waiting = activity.gameDurationHours and 0 or math.max(
            (tonumber(activity.durationMs) or 0) + (activity.followPause and 15000 or 0), 30000)
    end

    function Begin.timeSit(actor, activity, commands, now)
        Begin.timeRest(actor, activity, commands, now, 120000, true)
    end

    function Begin.timeBed(actor, activity, commands, now)
        Begin.timeRest(actor, activity, commands, now, 1200000, false)
    end

    function Begin.timeFloor(actor, activity, commands, now)
        Begin.timeRest(actor, activity, commands, now, false, true)
    end

    function Begin.timeRead(actor, activity, _, now)
        -- Roll once per chapter. ZombRand excludes the upper endpoint.
        activity.durationMs = math.max(60000, math.min(180000,
            type(ZombRand) == "function" and ZombRand(60000, 180001)
                or 60000 + math.abs(U().stableHash(tostring(U().idOf(actor))
                    .. ":read:" .. tostring(now))) % 120001))
        activity.deadlines = activity.deadlines or {}
        activity.deadlines.animating = activity.durationMs * 2 + 5000
    end

    function Begin.timeMedia(_, activity)
        activity.deadlines = { waiting = (tonumber(activity.durationMs) or 90000) + 10000 }
    end

    function Begin.animate(actor, state, activity, now, furniture, body)
        if Activities.visualActivities[activity.kind] then
            local expected, expectedReason = startSupervisedVisual(actor, activity, {
                action = activity.kind,
            })
            if expected ~= true then
                state.active = activity
                return failActivity(actor, state, expectedReason or "visual_registration_failed")
            end
        end
        if not U().move(actor, "walk", {
            action = activity.kind,
            item = activity.item,
            material = activity.material,
            object = activity.object,
            exercise = activity.exercise,
            struggle = activity.struggle,
            downtime = true,
            durationMs = activity.durationMs or Study.duration(activity.kind),
            supervisorToken = activity.supervisorToken,
        }) then
            state.active = activity
            return failActivity(actor, state, "animation_rejected")
        end
        if Activities.restPostures[activity.kind] then
            activity.entryStartedAt = now
            activity.startedAt = nil
        else
            activity.startedAt = now
        end
        activity.actionAccepted = true
        if body then Study.speakNext(actor, activity, now) end
        -- Keep the final alignment legal until the native furniture pose is entered.
        transitionActivity(activity, furniture and "approaching"
            or Activities.visualActivities[activity.kind]
            and SC.NativeActions and type(SC.NativeActions.visualStatus) == "function"
            and "animating" or "settling", { action = activity.kind })
    end

    function Begin.startNativeReader(actor, state, activity, now)
        state.active = activity
        local reader = activity.recipeReading and RecipeReading or SkillReading
        local started, reason = reader.start(actor, activity, now)
        if not started then return failActivity(actor, state, reason) end
    end

    function Begin.startShared(actor, state, activity, _, now)
        if activity.recipeReading or activity.skillReading then
            return Begin.startNativeReader(actor, state, activity, now)
        end
        return Begin.animate(actor, state, activity, now)
    end

    function Begin.startFloor(actor, state, activity, _, now)
        if not U().move(actor, "walk", {
            action = "sit_ground",
            downtime = true,
            supervisorToken = activity.supervisorToken,
        }) then
            state.active = activity
            return failActivity(actor, state, "ground_rest_rejected")
        end
        activity.actionAccepted = true
        activity.entryStartedAt = now
        activity.startedAt = nil
        transitionActivity(activity, "approaching", {
            action = activity.kind, finalAlignment = true,
        })
    end

    function Begin.startFurniture(actor, state, activity, _, now)
        if activity.recipeReading or activity.skillReading then
            return Begin.startNativeReader(actor, state, activity, now)
        end
        if not activity.square then return Begin.animate(actor, state, activity, now, true) end
        if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
            state.active = activity
            return failActivity(actor, state, "navigation_unavailable")
        end
        local accepted, status = approachFurniture(actor, activity)
        if not accepted then
            state.active = activity
            return failActivity(actor, state, status or "route_failed")
        end
        if status == "arrived" then
            if not U().move(actor, "walk", {
                action = activity.nativeSeatAction or activity.kind,
                object = activity.object,
                downtime = true,
                supervisorToken = activity.supervisorToken,
            }) then
                state.active = activity
                return failActivity(actor, state, "animation_rejected")
            end
            activity.approaching = nil
            activity.actionAccepted = true
            activity.entryStartedAt = now
            activity.startedAt = nil
            transitionActivity(activity, "approaching", {
                action = activity.kind, finalAlignment = true,
            })
        else
            activity.approaching = true
            transitionActivity(activity, "approaching", { status = status })
        end
    end

    function Begin.startAddon(actor, state, activity, commands, now)
        state.active = activity
        local token, steps = activity.supervisorToken, SC.WorkSteps
        if not token or not steps then return failActivity(actor, state, "addon_downtime_owner_unavailable") end
        local runId = "activity:" .. tostring(token.serial)
        local adopted, reason = steps.adopt(actor, runId, token)
        if adopted ~= true then return failActivity(actor, state, reason or "addon_downtime_owner_rejected") end
        activity.addonRunId = runId
        if activity.addonAlreadySeated then
            activity.actionAccepted, activity.entryStartedAt = true, now
            local entered, why = transitionActivity(activity, "approaching")
            if entered ~= true then return failActivity(actor, state, why) end
        elseif activity.addon.place == "seat" then
            return Begin.startFurniture(actor, state, activity, commands, now)
        elseif activity.addon.place == "floor" then
            return Begin.startFloor(actor, state, activity, commands, now)
        end
    end

    function Begin.startHabit(actor, state, activity, commands, now)
        if not SC.Habits or not SC.Habits.handles(activity) then
            return Begin.startShared(actor, state, activity, commands, now)
        end
        state.active = activity
        activity.entryStartedAt = now
        local started, reason = SC.Habits.poll(actor, activity, commands, state.washSnapshot, now)
        if started == false then return failActivity(actor, state, reason) end
        transitionActivity(activity, activity.approaching and "approaching" or "animating",
            { action = activity.kind })
    end

    function Begin.startLeaderCheckIn(actor, state, activity, _, now)
        state.active = activity
        local accepted, status = approachLeaderCheckIn(actor, activity)
        if not accepted then return failActivity(actor, state, status or "check_in_route_failed") end
        if status == "arrived" then
            local spoken, reason = speakLeaderCheckIn(actor, activity, now)
            if not spoken then return failActivity(actor, state, reason) end
            transitionActivity(activity, "waiting", { action = activity.kind })
        else
            activity.approaching = true
            transitionActivity(activity, "approaching", { status = status })
        end
    end

    function Begin.startMedia(actor, state, activity, now, owner, action, setup, routeFailure)
        state.active = activity
        local accepted, status = owner.approach(actor, activity)
        if not accepted then return failActivity(actor, state, status or routeFailure) end
        if status == "arrived" then
            local started, reason
            if setup then
                started, reason = owner.setup(actor, activity)
            else
                started, reason = owner.start(actor, activity, now)
            end
            if not started then return failActivity(actor, state, reason) end
            transitionActivity(activity, "waiting", { action = action })
        else
            activity.approaching = true
            transitionActivity(activity, "approaching", { status = status })
        end
    end

    function Begin.startTV(actor, state, activity, _, now)
        return Begin.startMedia(actor, state, activity, now, SC.TVWatching,
            "tv_watch", false, "route_failed")
    end

    function Begin.startRadioSetup(actor, state, activity, _, now)
        return Begin.startMedia(actor, state, activity, now, SC.RadioListening,
            "radio_setup", true, "radio_route_failed")
    end

    function Begin.startRadioListen(actor, state, activity, _, now)
        state.active = activity
        local started, reason = SC.RadioListening.start(actor, activity, now)
        if not started then return failActivity(actor, state, reason) end
        transitionActivity(activity, "waiting", { action = "radio_listen" })
    end

    function Begin.startComputer(actor, state, activity, _, now)
        state.active = activity
        local claimed, reason = SC.ComputerUse.claim(actor, activity)
        if not claimed then return failActivity(actor, state, reason) end
        local accepted, status = SC.ComputerUse.approach(actor, activity)
        if not accepted then return failActivity(actor, state, status) end
        if status == "arrived" then
            local started, why = SC.ComputerUse.start(actor, activity, now)
            if not started then return failActivity(actor, state, why) end
        else
            activity.approaching = true
            transitionActivity(activity, "approaching", { status = status })
        end
    end

    function Begin.startAtTarget(actor, state, activity, now, approach, start, waitForCurtain)
        state.active = activity
        local accepted, status = approach(actor, activity)
        if not accepted then return failActivity(actor, state, status or "route_failed") end
        if status == "arrived" then
            local started, reason = start(actor, activity, now)
            if not started then return failActivity(actor, state, reason) end
            if waitForCurtain and reason == "waiting_for_curtain" then return true, reason end
        else
            activity.approaching = true
            transitionActivity(activity, "approaching", { status = status })
        end
    end

    function Begin.startWindow(actor, state, activity, _, now)
        return Begin.startAtTarget(actor, state, activity, now, approachWatchWindow, startWindowWatch, true)
    end

    function Begin.startTidy(actor, state, activity, _, now)
        return Begin.startAtTarget(actor, state, activity, now, approachTidyCamp, startTidyCamp, false)
    end

    function Begin.startClean(actor, state, activity, _, now)
        return Begin.startAtTarget(actor, state, activity, now, approachCleanBase, startCleanBase, false)
    end

    function Begin.startRead(actor, state, activity, commands, now)
        if activity.borrowedFrom == nil then return Begin.startShared(actor, state, activity, commands, now) end
        state.active = activity
        local accepted, status = approachBorrowedReadingSource(actor, activity)
        if not accepted then return failActivity(actor, state, status or "route_failed") end
        activity.approaching = true
        transitionActivity(activity, "approaching", { status = status })
        if status == "arrived" then
            local started, reason = startBorrowedReading(actor, activity, now)
            if not started and reason == "borrowed_book_source_not_in_reach" then
                -- A fresh route check can lose an occupied use tile. Keep the loan uncommitted.
                return true, "approaching_reading_storage"
            end
            if not started then return failActivity(actor, state, reason) end
        end
    end

    function Begin.startCareOrVisual(actor, state, activity, now, wash)
        if SC.NativeCareActions and SC.NativeCareActions.handles(activity.kind, activity) then
            local started, reason, unstarted = startCareActivity(actor, state, activity, now)
            if not started then return failActivity(actor, state, reason, nil, wash and unstarted or nil) end
        else
            return Begin.animate(actor, state, activity, now)
        end
    end

    function Begin.startCare(actor, state, activity, _, now)
        if activity.recipeReading or activity.skillReading then
            return Begin.startNativeReader(actor, state, activity, now)
        end
        return Begin.startCareOrVisual(actor, state, activity, now, false)
    end

    function Begin.startWash(actor, state, activity, _, now)
        if activity.recipeReading or activity.skillReading then
            return Begin.startNativeReader(actor, state, activity, now)
        end
        if not activity.square or washSourceInReach(actor, activity) then
            return Begin.startCareOrVisual(actor, state, activity, now, true)
        end
        if not SC.Navigation or (type(SC.Navigation.request) ~= "function"
            and type(SC.Navigation.requestAny) ~= "function") then
            state.active = activity
            return failActivity(actor, state, "navigation_unavailable")
        end
        local accepted, status = approachWashSource(actor, activity)
        if not accepted then
            coolWashSource(state, activity.object, now)
            state.active = activity
            return failActivity(actor, state, status or "route_failed")
        end
        if status == "arrived" then activity.atSource = true end
        activity.approaching = true
        transitionActivity(activity, "approaching", { status = status })
    end

    function Begin.startBody(actor, state, activity, now)
        if activity.recipeReading or activity.skillReading then
            return Begin.startNativeReader(actor, state, activity, now)
        end
        if not activity.square or not (U().distance(actor, activity.square) > Study.REACH) then
            return Begin.animate(actor, state, activity, now, false, true)
        end
        if not SC.Navigation or type(SC.Navigation.request) ~= "function" then
            state.active = activity
            return failActivity(actor, state, "navigation_unavailable")
        end
        local accepted, status = SC.Navigation.request(actor, activity.square, "walk", {
            action = "move_to_corpse",
            targetSquare = activity.square,
            object = activity.object,
            supervisorToken = activity.supervisorToken,
        })
        if not accepted then
            state.active = activity
            return failActivity(actor, state, status or "route_failed")
        end
        activity.approaching = true
        transitionActivity(activity, "approaching", { status = status })
    end

    function Begin.startStudy(actor, state, activity, commands, now)
        Study.prepare(actor, activity, commands, state, now)
        return Begin.startBody(actor, state, activity, now)
    end

    function Begin.startRespect(actor, state, activity, commands, now)
        Respect.prepare(actor, activity, commands, state, now)
        return Begin.startBody(actor, state, activity, now)
    end

    function Begin.startPatch(actor, state, activity, commands, now)
        if activity.recipeReading or activity.skillReading then
            return Begin.startNativeReader(actor, state, activity, now)
        end
        state.active, activity.entryStartedAt = activity, now
        return Downtime.startMending(actor, state, activity, commands, now)
    end

    function Begin.startWorkout(actor, state, activity, _, now)
        if activity.recipeReading or activity.skillReading then
            return Begin.startNativeReader(actor, state, activity, now)
        end
        state.active = activity
        if not SC.NativeWorkout then return failActivity(actor, state, "workout_unavailable") end
        local started, reason = SC.NativeWorkout.start(actor, activity)
        if not started then return failActivity(actor, state, reason) end
        activity.actionAccepted, activity.startedAt, activity.startedGameHour = true, now, gameHours()
        local advanced, why = transitionActivity(activity, "animating", { action = "workout", native = true })
        if not advanced then return failActivity(actor, state, why) end
    end

    Activities.bindHooks("prepare", Begin)
    Activities.bindHooks("timing", Begin)
    Activities.bindHooks("begin", Begin)

    beginActivity = function(actor, state, activity, commands, now)
        if activity.definition == nil then Activities.bindActivity(activity) end
        local definition = activity.definition
        local prepare = definition and definition.prepare
        if prepare then
            if definition.prepareOnly then return prepare(actor, activity) end
            local ready, reason = prepare(actor, activity)
            if not ready then return false, reason end
        end
        if not reserveActivity(actor, activity, now) then return false, "reserved" end
        local timing = definition and definition.timing
        if definition and definition.restPosture then
            timing(actor, activity, commands, now)
        elseif activity.recipeReading then
            activity.deadlines = { animating = 180000 }
        elseif timing then
            timing(actor, activity, commands, now)
        end
        activity.commandSerial = commands.commandSerial or 0
        local owned, ownerReason = beginSupervisedActivity(actor, state, activity)
        if owned ~= true then
            releaseActivity(actor, activity)
            return false, ownerReason or "downtime_owner_rejected"
        end
        local begin = definition and definition.begin or Begin.startShared
        local result, reason = begin(actor, state, activity, commands, now)
        if result ~= nil then
            if CoreLifecycle.activityEvents and result == true and state.active == activity
                and not activity.activityFailurePending then
                CoreLifecycle.activityEvents.beginActivity(actor, activity.kind, activity)
            end
            return result, reason
        end
        state.active = activity
        if CoreLifecycle.activityEvents then
            CoreLifecycle.activityEvents.beginActivity(actor, activity.kind, activity)
        end
        if activity.followPause and not activity.recoveryRest
            and not (activity.fact and activity.fact.seatingFor) then
            state.followSitCooldownUntil = now + (U().config("followSitCooldownMs"))
        end
        state.idleStopped = false
        debugTrace(actor, "start", activity, activity.approaching and "approaching" or "action_started")
        return true, activity.kind
    end
end

-- Native completion is an observed result; quiet chores never apply their
-- effects a second time when the downtime supervisor commits its report.
local function nativeCareFinished(activity)
    return activity.nativeCompleted == true and activity.nativeSettled == true
end
local function completeWashSelf(actor, activity) return nativeCareFinished(activity) end

local function completeShower(actor, activity)
    if not nativeCareFinished(activity) then return false end
    if activity.showerClothes then return false end
    local record = showerRecord(actor)
    if record then record.lastShowerHour = gameHours() end
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        pcall(SC.Dialogue.say, actor, "hygiene.shower_done")
    end
    return true
end
local function completeWashEquipment(actor, activity) return nativeCareFinished(activity) end
local function completeWashBandage(actor, activity) return nativeCareFinished(activity) end
local function completeRepair(actor, activity) return nativeCareFinished(activity) end
local function completeCraft(actor, activity)
    return nativeCareFinished(activity) and activity.nativeOutput ~= nil
end

local Completion = {
    nativeCare = completeRepair,
    craft = completeCraft,
    shower = completeShower,
    restoreWindowCrouch = Lifecycle.releaseWindow,
}

function Completion.accepted(_, activity)
    return activity.actionAccepted == true
end

function Completion.read(actor, activity)
    if activity.recipeReading or activity.skillReading then
        return nativeCareFinished(activity)
    end
    return activity.actionAccepted == true and finishOtherLiterature(actor, activity)
end

function Completion.computer(actor, activity)
    return SC.ComputerUse and SC.ComputerUse.finish(actor, activity) == true
end

function Completion.television(actor, activity)
    return activity.actionAccepted == true
        and SC.TVWatching and SC.TVWatching.valid(actor, activity, true)
end

function Completion.radioSetup(actor, activity)
    return activity.actionAccepted == true and SC.RadioListening
        and (SC.RadioListening.audible(activity.object)
            or SC.RadioListening.valid(actor, activity, true))
end

function Completion.radioListen(actor, activity)
    return activity.actionAccepted == true and SC.RadioListening
        and SC.RadioListening.valid(actor, activity, true)
end

function Completion.window(actor, activity)
    local curtain = windowCurtain(activity.object)
    return activity.actionAccepted == true
        and watchWindowValid(actor, activity)
        and U().sameSquare(actor, activity.square)
        and (curtain == nil or objectOpen(curtain))
end

function Completion.gearCheck(actor, activity)
    local primary = select(1, U().call(actor, "getPrimaryHandItem"))
    local secondary = select(1, U().call(actor, "getSecondaryHandItem"))
    return activity.actionAccepted == true
        and (primary == activity.item or secondary == activity.item)
end

function Completion.radioCheck(actor, activity)
    local device, channel = workingWalkieTalkie(actor, activity.item)
    return activity.actionAccepted == true
        and device == activity.device and channel == activity.channel
end

function Completion.tidy(actor, activity)
    return activity.actionAccepted == true
        and tidyCampValid(actor, activity)
        and U().directInteractionAccess(actor, activity.object) == true
end

function Completion.clean(_, activity)
    local amount = cleanerRemaining(activity.material)
    return activity.nativeCompleted == true
        and amount ~= nil and amount < (activity.cleanerBefore or 0)
        and select(1, U().call(activity.square, "haveStains")) == false
end

function Completion.weather(actor, activity)
    local square = U().squareOf(actor)
    return activity.actionAccepted == true
        and U().sameSquare(actor, activity.square)
        and square ~= nil
        and select(1, U().call(square, "getRoom")) ~= nil
        and finishWeatherRecovery(actor, activity)
end

function Completion.leaderCheckIn(_, activity)
    return activity.actionAccepted == true and activity.replied == true
end

function Completion.workout(_, activity)
    return activity.nativeCompleted == true
end

function Completion.writeDiary(actor, activity)
    -- The page is committed only now, after the verified writing pose
    -- completed, and only if the author and exact book still qualify.
    return activity.actionAccepted == true and SC.Diary ~= nil
        and type(SC.Diary.commitWrite) == "function"
        and SC.Diary.commitWrite(actor, activity.diary) == true
end

function Completion.seatForTask(actor, _, _, now)
    return seatedTaskReady(actor, now)
end

-- A verified sit can become a passive posture before a seated task begins.
function Completion.keepChairSeat(_, activity, state, now, effects)
    local seatingFor = activity.fact and activity.fact.seatingFor
    if activity.furnitureEntered == true and not activity.exitRestRequired
        and (not activity.followPause or seatingFor) then
        activity.preserveSeating = true
        local pendingField = effects.seatPendingField[seatingFor]
        if pendingField then state[pendingField] = now + 15000 end
    end
end

function Completion.keepRestSeat(actor, activity, _, now)
    -- A rested companion can read or write here instead of getting up first.
    if not activity.exitRestRequired and activity.furnitureEntered == true
        and seatedTaskReady(actor, now) then
        activity.preserveSeating = true
    end
end

function Completion.finishMending(actor, activity, state, now)
    SC.Tailoring.release(actor, activity, "mending_completed")
    SC.Tailoring.afterSittingPiece(state, now)
end

function Completion.finishStudy(actor, activity, _, now)
    Study.finish(actor, activity, now)
end

function Completion.finishRespect(actor, activity, _, now)
    Respect.finish(actor, activity, now)
end

function Completion.respectMemento(activity)
    return activity.object ~= nil and Respect.memento(activity.object) or nil
end

function Completion.recordWake(_, _, _, _, fact)
    fact.wokeGameHour = gameHours()
end

function Completion.recordWeather(actor, _, _, _, fact)
    fact.wetnessAfter = U().characterStatValue(actor, "WETNESS", 0)
end

function Completion.recordRadioCheck(actor, activity, _, now, fact)
    fact.transmitted = broadcastRadioCheck(actor, activity)
    if fact.transmitted then lastSquadRadioCheckAt = now end
end

function Completion.recordRadioListening(actor, activity, _, _, fact)
    if SC.RadioListening then
        fact.heardBroadcast = activity.lastBroadcastAt ~= nil
        activity.preserveSeating = true
        SC.RadioListening.finish(actor, activity)
    end
end

function Completion.recordRepair(_, activity, state, now, fact)
    if fact.repairImproved == false then
        -- A real failed repair is a completed attempt. Wait before trying again.
        state.ambientLastAt = state.ambientLastAt or {}
        state.ambientLastAt[activity.definition.coolingKey] = now
    end
end

function Completion.speakReadingMilestone(actor, activity, state, now, fact)
    if not SC.Dialogue or type(SC.Dialogue.say) ~= "function" then return end
    local before, after, total = tonumber(fact.pagesBefore) or 0,
        tonumber(fact.pagesAfter) or 0, tonumber(fact.pagesTotal) or 0
    local milestone = total > 0 and math.floor(after * 4 / total)
        > math.floor(before * 4 / total)
    if fact.finishedBook == true or (milestone
        and now - (state.lastBookSpeakAt or -math.huge) >= 25000) then
        local title = select(1, U().call(activity.item, "getDisplayName"))
        local topic = fact.finishedBook and "reading.finished"
            or math.floor(after * 4 / total) % 2 == 0
                and "reading.philosophy" or "reading.progress"
        pcall(SC.Dialogue.say, actor, topic, nil,
            { tostring(title or U().itemType(activity.item)) })
        state.lastBookSpeakAt = now
    end
end

function Completion.recordLeaderCheckIn(_, activity, state, now)
    state.lastLeaderCheckInId = activity.targetId
    state.leaderCheckInPairs = state.leaderCheckInPairs or {}
    state.leaderCheckInPairs[activity.targetId] = now
end

function Completion.sayCleaningDone(actor, activity)
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        pcall(SC.Dialogue.say, actor, "downtime.clean_done", nil,
            { surface = activity.surface })
    end
end

function Completion.record(actor, state, activity, now, definition, effects)
    if effects and effects.beforeDiary then effects.beforeDiary(actor, activity, state, now) end
    if SC.Diary and type(SC.Diary.noteDowntime) == "function" then
        local memento = effects and effects.diaryMemento and effects.diaryMemento(activity) or nil
        pcall(SC.Diary.noteDowntime, actor, activity, { memento = memento })
    end
    local fact = U().copyShallow(activity.fact)
    if effects and effects.beforeFactTime then effects.beforeFactTime(actor, activity, state, now, fact) end
    fact.completedAt = now
    if activity.addon then fact.at = now end
    if effects and effects.afterFactTime then effects.afterFactTime(actor, activity, state, now, fact) end
    state.lastFact = fact
    if effects and effects.afterFact then effects.afterFact(actor, activity, state, now, fact) end
    local coolingKey = definition and definition.coolingKey
    if coolingKey and not (effects and effects.customCooldown) then
        state.ambientLastAt = state.ambientLastAt or {}
        state.ambientLastAt[coolingKey] = now
    end
    if SC.Commands and type(SC.Commands.noteDowntime) == "function" then
        pcall(SC.Commands.noteDowntime, actor, fact)
    end
    if effects and effects.result then
        effects.result(actor, activity)
    elseif SC.NativeActions and type(SC.NativeActions.noteResult) == "function" then
        SC.NativeActions.noteResult(actor, "downtime_" .. tostring(activity.kind),
            "completed", { kind = "long", skip = activity.preserveSeating == true })
    end
end

function Completion.release(actor, state, activity, now)
    releaseActivity(actor, activity, "sleep_completed")
    state.active = nil
    if activity.followPause and not activity.recoveryRest
        and not (activity.fact and activity.fact.seatingFor) then
        state.followSitCooldownUntil = now + (U().config("followSitCooldownMs"))
    end
    state.nextEvaluationAt = now + (U().config("downtimeIntervalMs"))
    local service = supervisor()
    local completed
    if service and activity.supervisorToken and service.isCurrent(activity.supervisorToken) then
        completed = service.complete(activity.supervisorToken, "completed", {
            activity = activity.kind, verified = true,
        })
    end
    if CoreLifecycle.activityEvents then
        local succeeded = completed == true or (not activity.addon and activity.supervisorToken == nil)
        CoreLifecycle.activityEvents.endActivity(actor, activity, succeeded and "completed" or "failed")
    end
    if activity.addon then AddonActivity.report(activity, completed and "completed" or "failed") end
    debugTrace(actor, "finish", activity, "completed")
end

Activities.bindHooks("complete", Completion)
Activities.bindEffectHooks("completionEffects", Completion)

local function finishActivity(actor, state, now)
    local activity = state.active
    if not activity then return false, "none" end
    local definition = activity.definition
    if definition == nil then definition = Activities.bindActivity(activity).definition end
    local effects = definition and definition.completionEffects
    if (activity.followPause or activity.addon) and activity.furnitureEntered then
        if activity.exitRestRequired == nil then
            activity.exitRestRequired = not (activity.fact and activity.fact.seatingFor
                or effects and effects.beforeFollowExit and effects.beforeFollowExit(actor, activity, state, now))
        end
        if activity.exitRestRequired and SC.NativeActions
            and type(SC.NativeActions.leaveSeating) == "function" then
            if not activity.exitingSeating then
                local service = supervisor()
                if service and activity.supervisorToken and service.isCurrent(activity.supervisorToken) then
                    local verified, why = service.markVisualVerified(activity.supervisorToken,
                        {action=activity.kind, seatedRestFinished=true})
                    if not verified then return failActivity(actor, state, why or "rest_pose_verification_failed") end
                end
            end
            activity.exitingSeating = true
            local okay, standing, reason = pcall(SC.NativeActions.leaveSeating, actor)
            if not okay then return failActivity(actor, state, "rest_exit_failed", standing) end
            if standing ~= true then return true, reason or "standing_from_rest" end
        end
    end
    if activity.addon then
        local released, why = SC.WorkSteps.detach(actor, activity.addonRunId, "addon_downtime_completed")
        if released ~= true then return true, why end
    end
    local committing, commitReason = transitionActivity(activity, "committing", {
        action = activity.kind,
    })
    if committing ~= true then return failActivity(actor, state,
        commitReason or "commit_rejected") end
    local complete = definition and definition.complete
    if complete and not complete(actor, activity) then
        return failActivity(actor, state, definition.completeFailure or "downtime_commit_failed")
    end
    local verifying, verifyReason = transitionActivity(activity, "verifying", {
        action = activity.kind,
    })
    if verifying ~= true then return failActivity(actor, state,
        verifyReason or "verification_failed") end
    if effects and effects.keepSeat then effects.keepSeat(actor, activity, state, now, effects) end
    if activity.preserveSeating == true and commandState(actor).order == "follow" then
        state.passiveFollowSeat = true
    elseif definition and definition.restPosture then
        state.passiveFollowSeat = nil
    end
    Completion.record(actor, state, activity, now, definition, effects)
    if effects and effects.afterResult then effects.afterResult(actor, activity) end
    Completion.release(actor, state, activity, now)
    return true, "completed"
end

function SkillReading.update(actor, state, current)
    local activity, native = state.active, SC.NativeActions
    local chapterReason = "skill_reading_chapter_complete"
    local owns = native and native.ownsDowntimeAction(actor, activity)
    if not owns then
        if native and activity.nativeCompleted and not native.workKind(actor) then
            activity.nativeSettled = true
            return finishActivity(actor, state, current)
        end
        return failActivity(actor, state, "skill_reading_ownership_lost")
    end
    if native.isWorkActive(actor) then
        if current - activity.startedAt >= activity.durationMs then
            activity.skillChapterClosing = true
            local stopped, reason, terminalReason = native.cancelWork(actor, chapterReason)
            if stopped ~= true then return true, reason or "skill_reading_release_pending" end
            activity.nativeSettled = true
            if terminalReason and terminalReason ~= chapterReason then
                return failActivity(actor, state, terminalReason)
            end
            activity.nativeCompleted = true
            return finishActivity(actor, state, current)
        end
        if not reserveActivity(actor, activity, current) then
            return failActivity(actor, state, "skill_reading_reservation_lost")
        end
        local service = supervisor()
        if service and activity.supervisorToken then
            service.progress(activity.supervisorToken, "read:" .. tostring(activity.fact.pagesAfter),
                { pages = activity.fact.pagesAfter })
        end
        return true, "read"
    end
    local status, reason = native.workActionStatus(actor, activity.skillReadingJobId)
    local released, why = native.finishWork(actor)
    if released ~= true then return true, why or "skill_reading_release_pending" end
    activity.nativeSettled = true
    if activity.skillChapterClosing and reason == chapterReason then
        activity.nativeCompleted = true
    elseif status ~= "completed" or activity.nativeCompleted ~= true then
        return failActivity(actor, state, reason or "skill_reading_interrupted")
    end
    return finishActivity(actor, state, current)
end

-- A visit contains at most eight separate native transformations. Each item
-- settles back into its actual original bag before the next one is prepared.
local function settledCareActivity(actor, state, current)
    local activity = state.active
    if activity.definition == nil then Activities.bindActivity(activity) end
    local hook = activity.definition and activity.definition.settleNativeCare
    if hook then
        local result, reason = hook(activity)
        if result ~= nil then return result, reason end
    end
    return finishActivity(actor, state, current)
end

local function continueWashBatch(actor, state, current)
    local activity, native, wash = state.active, SC.NativeActions, SC.BandageWash
    if not washSemiSafe(actor) or showerActivity(actor, state, current) then
        activity.washBatchWaiting = nil
        return finishActivity(actor, state, current)
    end
    if native.pacingStatus and native.pacingStatus(actor, current) then
        reserveActivity(actor, activity, current)
        local service = supervisor()
        if service and activity.supervisorToken then
            service.progress(activity.supervisorToken, "wash_pause:" .. tostring(current), {operation="wash_bandage"})
        end
        return true, "wash_bandage"
    end
    local entries = wash.inventoryEntries(actor)
    local plan
    if activity.waterItem then
        local source, _, status = reachableWashSource(actor, state)
        if not entries or source or status ~= "absent"
            or hasCleanDressing(actor, entries, activity.washOutputs) then
            activity.washBatchWaiting = nil
            return finishActivity(actor, state, current)
        end
        plan = wash.carriedWaterPlan(actor, entries)
    end
    local nextItem = activity.washBatch[activity.washBatchIndex + 1]
    local nextPiece = wash.makeActivity(actor, nextItem, {
        object = activity.object, square = activity.square, waterPlan = plan,
    })
    if not nextPiece or activity.waterItem and not plan
        or activity.object and not washSourceInReach(actor, activity) then
        activity.washBatchWaiting = nil
        return finishActivity(actor, state, current)
    end
    local prepared = SC.NativeCareActions.prepare(actor, nextPiece)
    if not prepared then
        activity.washBatchWaiting = nil
        return finishActivity(actor, state, current)
    end
    for _, item in ipairs(activity.nativeInputs or {}) do release(item, actor) end
    for _, key in ipairs({"nativeStarted", "nativeStartedAt", "nativeAttempted", "nativeCompleted",
        "nativeSettled", "nativeFailure", "nativeOutput", "nativeRecipeSucceeded", "rootBefore",
        "washWaterBefore", "resultVerification", "washResultRecorded", "washBatchWaiting"}) do activity[key] = nil end
    activity.item, activity.itemContainer, activity.cleanType = nextPiece.item, nextPiece.itemContainer, nextPiece.cleanType
    activity.washInputEntry = nextPiece.washInputEntry
    activity.nativeInputs, activity.waterItem, activity.washWaterPlan = nextPiece.nativeInputs, nextPiece.waterItem, nextPiece.washWaterPlan
    activity.washBatchIndex = activity.washBatchIndex + 1
    activity.fact.itemType = U().itemType(activity.item)
    if not reserveActivity(actor, activity, current) then return failActivity(actor, state, "reserved") end
    local service = supervisor()
    if service and activity.supervisorToken then
        for _, item in ipairs(activity.nativeInputs) do
            local accepted, reason = service.reserve(activity.supervisorToken, item, "downtime_resource")
            if accepted ~= true then return failActivity(actor, state, reason or "reserved") end
        end
    end
    local started, reason = startNativeCare(actor, state, activity, current)
    if not started then return failActivity(actor, state, reason) end
    return true, "wash_bandage"
end

function Downtime.cancel(actor, reason)
    local state = actor and states[actor]
    if not state then return false end
    -- A medical check or inventory hold can skip every downtime pulse.
    -- Never count the time spent under that hold as voluntary idle time.
    if reason == "inventory_opened" then state.safeSince = nil end
    local changed = clearCurtainTask(actor, state)
    if state.active then
        local activity = state.active
        activity.cancelRequestedReason = reason or "downtime_cancelled"
        local service = supervisor()
        if service and activity.supervisorToken and service.isCurrent(activity.supervisorToken) then
            local cancelled, cancelReason = service.cancel(actor,
                reason or "downtime_cancelled", nil, false)
            if cancelled ~= true then
                debugTrace(actor, "cancel_blocked", activity,
                    tostring(reason or "downtime_cancelled") .. ":" .. tostring(cancelReason))
                return false, cancelReason or "downtime_cancel_rejected"
            end
        else
            local released, why = releaseDowntimeResources(actor, state, activity,
                reason or "downtime_cancelled")
            if released ~= true then return false, why end
        end
        debugTrace(actor, "cancel", activity, reason)
        changed = true
    end
    if (state.exitingRest or seatingStatus(actor) ~= "standing") and SC.NativeActions
        and type(SC.NativeActions.leaveSeating) == "function" then
        local ok, stood = pcall(SC.NativeActions.leaveSeating, actor)
        state.exitingRest = not (ok and stood == true) or nil
        changed = changed or ok and stood == true
    end
    if not changed then return false end
    state.passiveFollowSeat = state.exitingRest and true or nil
    state.safeSince = nil
    state.idleStopped = false
    U().stop(actor)
    return true, reason or "cancelled"
end

-- The camp alarm wakes a sleeper in bed (SCBaseAlert). It gets up through
-- the ordinary cancel, so the bed, the pose and the asleep flag are released
-- exactly as for any other wake.
function Downtime.wakeForAlarm(actor)
    local state = actor and states[actor]
    local activity = state and state.active
    if Activities.activityPosture(activity) ~= "bed" then return false end
    local cancelled = Downtime.cancel(actor, "woken_by_alarm")
    if cancelled ~= true then return false end
    state.alarmInterruptedSleep = true
    return true
end

-- The alarm is over; a resident it woke may go back to bed straight away.
function Downtime.alarmOver(actor)
    local state = actor and states[actor]
    if state then state.alarmInterruptedSleep = true end
    return state ~= nil
end

function Downtime._dangerForTests(snapshot, actor, now)
    return dangerPresent(snapshot, actor, now)
end

function Downtime._sleepStateForTests(actor, activity)
    stateFor(actor).active = Activities.bindActivity(activity)
end

function Downtime.parkingExitCamp(actor, commands)
    commands = commands or commandState(actor)
    local baseLife = SC.BaseLife
    local base = commands.recruited and commands.order == "base_duty"
        and baseLife and baseLife.active and baseLife.isOutdoorSquare
        and baseLife.isOutdoorSquare(actor) == true and baseLife.active()
    if not base then return nil end
    local state = states[actor]
    local departure = state and state.parkingDeparture
    local pending = departure and departure.baseId == base.id
        and departure.commandSerial == commands.commandSerial
    if pending or baseLife.isInside(actor, "parking") == true then return base end
end

-- Parking can overlap the marked camp area. Keep the shelter leg until the
-- resident reaches cover, including the walk between the lot and the door.
local function leaveCampParking(actor, commands, state)
    local base, work = Downtime.parkingExitCamp(actor, commands), SC.BaseWork
    if not base or not work or not work.approachCampShelter then
        state.parkingDeparture = nil
        return nil
    end
    local departure = state.parkingDeparture
    if departure and (departure.baseId ~= base.id
        or departure.commandSerial ~= commands.commandSerial) then
        state.parkingDeparture, departure = nil, nil
    end
    if not departure then
        departure = { baseId = base.id, commandSerial = commands.commandSerial }
        state.parkingDeparture = departure
        if U().diagnostic then U().diagnostic("camp-parking", actor, "action=heading_for_shelter") end
    end
    if state.active or state.passiveFollowSeat then
        local released, reason = Downtime.cancel(actor, "leaving_camp_parking")
        if not released or state.exitingRest then return true, reason or "standing_from_rest" end
    end
    state.safeSince = nil
    state.idleStopped = false
    local _, reason = work.approachCampShelter(actor, departure, true)
    if reason == "camp_rally_reached" then
        state.parkingDeparture = nil
        return nil
    end
    return true, reason or "leaving_camp_parking"
end

local ActivityUpdate = {}

function ActivityUpdate.pollHabit(actor, state, commands, snapshot, current)
    if not SC.Habits or not SC.Habits.handles(state.active) then return nil end
    local activity = state.active
    local completed, reason = SC.Habits.poll(actor, activity, commands, snapshot, current)
    if completed == true then return finishActivity(actor, state, current) end
    if completed == false then return failActivity(actor, state, reason) end
    if activity.nativeHabitStarted and not activity.habitAnimating then
        transitionActivity(activity, "animating", { action = activity.kind })
        activity.habitAnimating = true
    end
    return true, activity.kind
end

function ActivityUpdate.pollShowerClothes(actor, state, commands, snapshot, current)
    local activity = state.active
    if activity.showerPhase ~= "undressing" and activity.showerPhase ~= "dressing" then return nil end
    local restoring = activity.showerPhase == "dressing"
    local ready, why = showerClothingStep(actor, activity, restoring, false)
    if ready == false then return failActivity(actor, state, why) end
    if ready == nil then
        reserveActivity(actor, activity, current)
        local service = supervisor()
        if service and activity.supervisorToken then
            service.progress(activity.supervisorToken, "shower_clothing:"..tostring(current), {action="shower"})
        end
        return true, why
    end
    if restoring then return finishActivity(actor, state, current) end
    local started, reason = startCareActivity(actor, state, activity, current)
    if not started then return failActivity(actor, state, reason) end
    return true, "shower"
end

function ActivityUpdate.pollMendingSupplies(actor, state, commands, snapshot, current)
    if state.active.nativeStarted then return nil end
    return Downtime.startMending(actor, state, state.active, commands, current)
end

function ActivityUpdate.settleShower(activity)
    if not activity.showerClothes then return nil end
    activity.showerPhase, activity.showerClothingIndex = "dressing", 1
    return true, "getting_dressed"
end

function ActivityUpdate.settleDressingWash(activity)
    if not activity.washBatch then return nil end
    if not activity.washResultRecorded then
        activity.washResultRecorded = true
        activity.washOutputs[activity.nativeOutput] = true
        activity.fact.washedCount = (activity.fact.washedCount or 0) + 1
    end
    if activity.washBatchIndex < #activity.washBatch then
        activity.washBatchWaiting = true
        return true, "wash_bandage"
    end
end

function ActivityUpdate.pollNativeCare(actor, state, current)
    local activity, native = state.active, SC.NativeActions
    if not native or not native.ownsDowntimeAction(actor, activity) then
        -- The status facade may already have returned the staged items
        -- after its five-second result window. A verified effect is
        -- still complete; never mistake that cleanup for lost work.
        if native and activity.nativeCompleted == true and native.workKind(actor) == nil then
            activity.nativeSettled = true
            return settledCareActivity(actor, state, current)
        end
        return failActivity(actor, state, "native_care_ownership_lost")
    end
    local timeout = activity.recipeReading and activity.deadlines.animating or 180000
    if current - (activity.nativeStartedAt or current) > timeout then
        return failActivity(actor, state, "native_care_timeout")
    end
    if native.isWorkActive(actor) then
        if not reserveActivity(actor, activity, current) then
            return failActivity(actor, state, "native_care_reservation_lost")
        end
        local service = supervisor()
        if service and activity.supervisorToken then
            service.progress(activity.supervisorToken, "native_care:" .. tostring(current), { action = activity.kind })
        end
        return true, activity.kind
    end
    if activity.recipeReading and not activity.nativeCompleted then
        local _, reason = native.workActionStatus(actor, activity.recipeReadingJobId)
        activity.nativeFailure = reason
    end
    local released, reason = native.finishWork(actor)
    if released ~= true then return true, reason or "native_care_release_pending" end
    activity.nativeSettled = true
    if activity.nativeCompleted ~= true then return failActivity(actor, state, activity.nativeFailure or "native_care_incomplete") end
    return settledCareActivity(actor, state, current)
end

function ActivityUpdate.pollLeaderVisit(actor, state, commands, snapshot, current, utility)
    local visit = state.active
    if visit.approaching then
        local accepted, status = approachLeaderCheckIn(actor, visit)
        if not accepted then return failActivity(actor, state,
            status or "check_in_route_failed") end
        transitionActivity(visit, "approaching", { status = status })
        if status ~= "arrived" then return true, "approaching_companion" end
        local spoken, reason = speakLeaderCheckIn(actor, visit, current)
        if not spoken then return failActivity(actor, state, reason) end
        transitionActivity(visit, "waiting", { action = visit.kind })
        return true, "leader_check_in"
    end
    if not leaderCheckInTargetValid(actor, visit.target, visit.targetId)
        or not utility.sameFloor(actor, visit.target)
        or utility.distance(actor, visit.target) > 3 then
        return failActivity(actor, state, "check_in_partner_moved")
    end
    if current < (visit.replyAt or current) then
        return true, "leader_check_in_waiting"
    end
    local name = tostring(utility.nameOf(actor) or "friend")
    name = string.match(name, "^(%S+)") or "friend"
    visit.replied = SC.Dialogue and SC.Dialogue.say(visit.target,
        "downtime.leader_check_in.reply", LEADER_CHECK_IN_REPLY,
        { name }) == true
    if not visit.replied then return failActivity(actor, state,
        "check_in_reply_rejected") end
    return finishActivity(actor, state, current)
end

function ActivityUpdate.pollComputer(actor, state, commands, snapshot, current, utility)
    local computer = state.active
    if not SC.ComputerUse or not SC.ComputerUse.valid(actor, computer,
        computer.approaching ~= true) then
        return failActivity(actor, state, "computer_unavailable")
    end
    if computer.approaching then
        local accepted, status = SC.ComputerUse.approach(actor, computer)
        if not accepted then return failActivity(actor, state, status) end
        if status ~= "arrived" then return true, "approaching_computer" end
        local started, reason = SC.ComputerUse.start(actor, computer, current)
        if not started then return failActivity(actor, state, reason) end
    end
end

function ActivityUpdate.pollTelevision(actor, state, commands, snapshot, current, utility)
    local watching = state.active
    if watching.powerNight and SC.PowerNight and not SC.PowerNight.mayJoin(actor) then
        return finishActivity(actor,state,current)
    end
    if not SC.TVWatching
        or not SC.TVWatching.valid(actor, watching, false) then
        return failActivity(actor, state, "tv_turned_off")
    end
    if watching.approaching then
        local accepted, status = SC.TVWatching.approach(actor, watching)
        if not accepted then return failActivity(actor, state,
            status or "route_failed") end
        if status ~= "arrived" then
            transitionActivity(watching, "approaching", { status = status })
            return true, "approaching_tv"
        end
        local started, reason = SC.TVWatching.start(actor, watching, current)
        if not started then return failActivity(actor, state, reason) end
        transitionActivity(watching, "waiting", { action = "tv_watch" })
    end
    if not SC.TVWatching.valid(actor, watching, true) then
        return failActivity(actor, state, "tv_view_lost")
    end
    if current - watching.startedAt >= watching.durationMs then
        return finishActivity(actor, state, current)
    end
    return true, "watching_tv"
end

function ActivityUpdate.pollRadioSetup(actor, state, commands, snapshot, current, utility)
    local tuning = state.active
    if tuning.approaching then
        if not SC.RadioListening.valid(actor, tuning, false) then
            return failActivity(actor, state, "radio_unavailable")
        end
        local accepted, status = SC.RadioListening.approach(actor, tuning)
        if not accepted then return failActivity(actor, state,
            status or "radio_route_failed") end
        if status ~= "arrived" then
            transitionActivity(tuning, "approaching", { status = status })
            return true, "approaching_radio"
        end
        local ready, reason = SC.RadioListening.setup(actor, tuning)
        if not ready then return failActivity(actor, state, reason) end
        transitionActivity(tuning, "waiting", { action = "radio_setup" })
    end
    return finishActivity(actor, state, current)
end

function ActivityUpdate.pollRadioListen(actor, state, commands, snapshot, current, utility)
    local listening = state.active
    if listening.powerNight and SC.PowerNight and not SC.PowerNight.mayJoin(actor) then
        return finishActivity(actor,state,current)
    end
    if not SC.RadioListening.valid(actor, listening, true) then
        return failActivity(actor, state, "radio_listening_lost")
    end
    if current - listening.startedAt >= listening.durationMs then
        return finishActivity(actor, state, current)
    end
    return true, "listening_radio"
end

function ActivityUpdate.poll(actor, state, commands, snapshot, current, utility)
    local activity = state.active
    if (commands.commandSerial or 0) ~= activity.commandSerial then
        Downtime.cancel(actor, "new_order")
        return false, "cancelled_for_order"
    end
    if activity.definition == nil then Activities.bindActivity(activity) end
    local definition = activity.definition
    local early = definition and definition.pollEarly
    if early then
        local result, reason = early(actor, state, commands, snapshot, current)
        if result ~= nil then return result, reason end
    end
    if state.active.washBatchWaiting then return continueWashBatch(actor, state, current) end
    local prepare = definition and definition.pollBeforeNative
    if prepare then
        local result, reason = prepare(actor, state, commands, snapshot, current)
        if result ~= nil then return result, reason end
    end
    if state.active.skillReading and state.active.nativeStarted then
        return SkillReading.update(actor, state, current)
    end
    if state.active.nativeStarted then return ActivityUpdate.pollNativeCare(actor, state, current) end
    local hook = definition and definition.poll
    if hook then
        local result, reason = hook(actor, state, commands, snapshot, current, utility)
        if result ~= nil then return result, reason end
    end
    return ActivityUpdate.approachAndEnter(actor, state, current, utility)
end

function ActivityUpdate.approachRead(actor, state, current)
    if state.active.borrowedFrom == nil or state.active.borrowedReading == true then return nil end
    local accepted, status = approachBorrowedReadingSource(actor, state.active)
    if not accepted then return failActivity(actor, state, status or "route_failed") end
    transitionActivity(state.active, "approaching", { status = status })
    if status ~= "arrived" then return true, "approaching_reading_storage" end
    local started, startReason = startBorrowedReading(actor, state.active, current)
    if not started and startReason == "borrowed_book_source_not_in_reach" then
        transitionActivity(state.active, "approaching", { status = startReason })
        return true, "approaching_reading_storage"
    end
    if not started then return failActivity(actor, state, startReason) end
    return true, state.active.kind
end

function ActivityUpdate.approachWindow(actor, state, current)
    if not state.active.approaching then return nil end
    local accepted, status = approachWatchWindow(actor, state.active)
    if not accepted then return failActivity(actor, state, status or "route_failed") end
    transitionActivity(state.active, "approaching", { status = status })
    if status ~= "arrived" then return true, "approaching_window" end
    local started, reason = startWindowWatch(actor, state.active, current)
    if not started then return failActivity(actor, state, reason) end
    return true, reason or "window_watch"
end

function ActivityUpdate.approachTidy(actor, state, current)
    if not state.active.approaching then return nil end
    local accepted, status = approachTidyCamp(actor, state.active)
    if not accepted then return failActivity(actor, state, status or "route_failed") end
    transitionActivity(state.active, "approaching", { status = status })
    if status ~= "arrived" then return true, "approaching_camp_storage" end
    local started, reason = startTidyCamp(actor, state.active, current)
    if not started then return failActivity(actor, state, reason) end
    return true, "tidy_camp"
end

function ActivityUpdate.approachWorkout(actor, state, current)
    local workout = state.active
    local status, reason = SC.NativeWorkout.status(actor, workout)
    if status == "active" then return true, "workout" end
    if status ~= "done" then return failActivity(actor, state, reason) end
    workout.nativeCompleted = true
    return finishActivity(actor, state, current)
end

function ActivityUpdate.approachClean(actor, state, current)
    local cleaning = state.active
    if cleaning.approaching then
        local accepted, status = approachCleanBase(actor, cleaning)
        if not accepted then return failActivity(actor, state, status or "route_failed") end
        transitionActivity(cleaning, "approaching", { status = status })
        if status ~= "arrived" then return true, "approaching_clean_stain" end
        local started, reason = startCleanBase(actor, cleaning, current)
        if not started then return failActivity(actor, state, reason) end
        return true, "clean_base"
    end
    if current - (cleaning.startedAt or current) > 45000 then
        return failActivity(actor, state, "native_cleaning_timeout")
    end
    if SC.NativeActions and type(SC.NativeActions.isWorkActive) == "function"
        and SC.NativeActions.isWorkActive(actor) == true then
        local service = supervisor()
        if service and cleaning.supervisorToken then
            service.progress(cleaning.supervisorToken,
                "native_clean:" .. tostring(cleaning.startedAt), { action = "clean_base" })
        end
        return true, "clean_base"
    end
    local finished, reason
    if SC.NativeActions and type(SC.NativeActions.finishWork) == "function" then
        finished, reason = SC.NativeActions.finishWork(actor)
    end
    if finished ~= true then
        return failActivity(actor, state, reason or "native_cleaning_finish_failed")
    end
    cleaning.nativeCompleted = true
    return finishActivity(actor, state, current)
end

function ActivityUpdate.approachWash(actor, state, current)
    if not state.active.approaching then return nil end
    if state.active.atSource ~= true and not washSourceInReach(actor, state.active) then
        local accepted, status = approachWashSource(actor, state.active)
        if not accepted then
            coolWashSource(state, state.active.object, current)
            return failActivity(actor, state, status or "route_failed")
        end
        if status ~= "arrived" then
            transitionActivity(state.active, "approaching", { status = status })
            return true, "approaching_wash_source"
        end
        -- A free standing square beside the source is close enough.
        state.active.atSource = true
    end
    if not state.active.approaching then return nil end
    state.active.approaching = nil
    local started, reason = startCareActivity(actor, state, state.active, current)
    if not started then return failActivity(actor, state, reason) end
    return true, state.active.kind
end

function ActivityUpdate.approachBody(actor, state, current, utility, goneReason)
    if not Study.stillThere(state.active) then return failActivity(actor, state, goneReason) end
    if not state.active.approaching then
        Study.speakNext(actor, state.active, current)
        return nil
    end
    if utility.distance(actor, state.active.square) > Study.REACH then
        if not SC.Navigation or type(SC.Navigation.request) ~= "function" then
            return failActivity(actor, state, "navigation_unavailable")
        end
        local accepted, status = SC.Navigation.request(actor, state.active.square, "walk", {
            action = "move_to_corpse",
            targetSquare = state.active.square,
            object = state.active.object,
            supervisorToken = state.active.supervisorToken,
        })
        if not accepted then return failActivity(actor, state, status or "route_failed") end
        transitionActivity(state.active, "approaching", { status = status })
        return true, "approaching_corpse"
    end
    local kind = state.active.kind
    local expected, expectedReason = startSupervisedVisual(actor, state.active, { action = kind })
    if expected ~= true then
        return failActivity(actor, state, expectedReason or "visual_registration_failed")
    end
    if not utility.move(actor, "walk", {
        action = kind,
        object = state.active.object,
        downtime = true,
        durationMs = Study.duration(kind),
        supervisorToken = state.active.supervisorToken,
    }) then
        return failActivity(actor, state, "animation_rejected")
    end
    state.active.approaching = nil
    state.active.actionAccepted = true
    state.active.startedAt = current
    transitionActivity(state.active, "animating", { action = kind })
    Study.speakNext(actor, state.active, current)
    return true, kind
end

function ActivityUpdate.approachStudy(actor, state, current, utility)
    return ActivityUpdate.approachBody(actor, state, current, utility, "study_body_gone")
end

function ActivityUpdate.approachRespect(actor, state, current, utility)
    return ActivityUpdate.approachBody(actor, state, current, utility, "respects_body_gone")
end

function ActivityUpdate.bedEntryStatus(actor, activity)
    if not SC.NativeActions or type(SC.NativeActions.bedStatus) ~= "function" then return "none" end
    local entryState, poseStartedAt, detail = SC.NativeActions.bedStatus(actor)
    if entryState == "failed" then activity.bedExitDetail = detail end
    if entryState == "entering" and not activity.bedPoseObserved then
        activity.bedPoseObserved = nativeBedPoseObserved(actor, activity)
    end
    return entryState, poseStartedAt
end

function ActivityUpdate.floorEntryStatus(actor, _, utility)
    if SC.NativeActions and type(SC.NativeActions.groundStatus) == "function" then
        local entryState = SC.NativeActions.groundStatus(actor)
        return entryState
    end
    local seated, seatedOk = utility.call(actor, "isSitOnGround")
    return seatedOk and seated == true and "entered" or "entering"
end

function ActivityUpdate.bedEntered(actor, state)
    local eligible, sleepReason = bedSleepEligible(actor, state)
    if not eligible then return failActivity(actor, state, sleepReason) end
    local sleeping, reason = startBedSleep(actor, state.active)
    if not sleeping then return failActivity(actor, state, reason) end
    state.alarmInterruptedSleep = nil
    return true, "sleeping_on_bed"
end

ActivityUpdate.bedEntry = { rejectGround = true, progress = "getting_on_bed", failurePrefix = "bed" }
ActivityUpdate.chairEntry = { progress = "taking_seat", failurePrefix = "furniture" }
ActivityUpdate.floorEntry = { progress = "sitting_on_floor", failurePrefix = "floor" }

function ActivityUpdate.advanceRestEntry(actor, state, current, utility, entryState, poseStartedAt, entry)
    -- Native approach and the final clip have separate entry windows.
    if tonumber(poseStartedAt)
        and tonumber(poseStartedAt) > (tonumber(state.active.entryStartedAt) or 0) then
        state.active.entryStartedAt = tonumber(poseStartedAt)
    end
    if entryState == "entered" then
        if entry.rejectGround and seatingStatus(actor) == "ground" then
            return failActivity(actor, state, "bed_entry_fell_back_to_floor")
        end
        state.active.furnitureEntered = true
        state.active.startedAt = current
        state.active.startedGameHour = gameHours()
        local animated, animatedReason = transitionActivity(
            state.active, "animating", { action = state.active.kind, entered = true })
        if animated ~= true then
            return failActivity(actor, state, animatedReason or "furniture_pose_transition_failed")
        end
        local transitioned, transitionReason = transitionActivity(
            state.active, "waiting", { action = state.active.kind, entered = true })
        if transitioned ~= true then
            return failActivity(actor, state, transitionReason or "furniture_entry_transition_failed")
        end
        return "entered"
    end
    local elapsed = current - (tonumber(state.active.entryStartedAt) or current)
    if entryState ~= "entering" or elapsed >= (utility.config("bedEntryTimeoutMs")) then
        return failActivity(actor, state, entry.failurePrefix
            .. (entryState == "entering" and "_entry_timeout" or "_entry_failed"))
    end
    return true, entry.progress
end

function ActivityUpdate.approachFurnitureEntry(actor, state, current, utility)
    if state.active.square and state.active.approaching then
        local accepted, status = approachFurniture(actor, state.active)
        if not accepted then return failActivity(actor, state, status or "route_failed") end
        transitionActivity(state.active, "approaching", { status = status })
        if status ~= "arrived" then return true, "approaching_seat" end
    end
    if state.active.approaching then
        if not utility.move(actor, "walk", {
            action = state.active.nativeSeatAction or state.active.kind,
            object = state.active.object,
            downtime = true,
            supervisorToken = state.active.supervisorToken,
        }) then
            return failActivity(actor, state, "animation_rejected")
        end
        state.active.approaching = nil
        state.active.actionAccepted = true
        state.active.entryStartedAt = current
        state.active.startedAt = nil
        transitionActivity(state.active, "approaching", {
            action = state.active.kind, finalAlignment = true,
        })
        return true, state.active.kind
    end
end

function ActivityUpdate.approachSit(actor, state, current, utility)
    local handled, reason = ActivityUpdate.approachFurnitureEntry(actor, state, current, utility)
    if handled ~= nil then return handled, reason end
    if state.active.actionAccepted ~= true or state.active.furnitureEntered == true then return nil end
    local entryState, poseStartedAt = "none", nil
    if SC.NativeActions and type(SC.NativeActions.furnitureStatus) == "function" then
        entryState, poseStartedAt = SC.NativeActions.furnitureStatus(actor)
    end
    handled, reason = ActivityUpdate.advanceRestEntry(actor, state, current, utility,
        entryState, poseStartedAt, ActivityUpdate.chairEntry)
    if handled ~= "entered" then return handled, reason end
    if state.active.powerNight and state.active.fact and state.active.fact.seatingFor then
        return finishActivity(actor, state, current)
    end
    return true, "sitting_on_furniture"
end

function ActivityUpdate.approachBed(actor, state, current, utility)
    local handled, reason = ActivityUpdate.approachFurnitureEntry(actor, state, current, utility)
    if handled ~= nil then return handled, reason end
    if state.active.actionAccepted ~= true or state.active.furnitureEntered == true then return nil end
    local entryState, poseStartedAt = ActivityUpdate.bedEntryStatus(actor, state.active)
    handled, reason = ActivityUpdate.advanceRestEntry(actor, state, current, utility,
        entryState, poseStartedAt, ActivityUpdate.bedEntry)
    if handled ~= "entered" then return handled, reason end
    return ActivityUpdate.bedEntered(actor, state)
end

function ActivityUpdate.approachFloor(actor, state, current, utility)
    if state.active.actionAccepted ~= true or state.active.furnitureEntered == true then return nil end
    local entryState = ActivityUpdate.floorEntryStatus(actor, state.active, utility)
    local handled, reason = ActivityUpdate.advanceRestEntry(actor, state, current, utility,
        entryState, nil, ActivityUpdate.floorEntry)
    if handled ~= "entered" then return handled, reason end
    return true, "resting_on_floor"
end

function ActivityUpdate.pollAddon(actor, state, _, _, current)
    local activity, utility, native = state.active, U(), SC.NativeActions
    if activity.addonFailure then return failActivity(actor, state, activity.addonFailure) end
    if activity.cancelRequestedReason then
        local stopped, why = Downtime.cancel(actor, activity.cancelRequestedReason)
        return stopped ~= true, why or "addon_downtime_cancelling"
    end
    if activity.addonBodyDone then return finishActivity(actor, state, current) end
    if not native then return failActivity(actor, state, "native_actions_unavailable") end
    local place = activity.addon.place
    if place ~= "point" then
        if not activity.furnitureEntered then
            if place == "seat" then
                local handled, why = ActivityUpdate.approachFurnitureEntry(actor, state, current, utility)
                if handled ~= nil then return handled, why end
            end
            local entryState, startedAt, entry
            if place == "seat" then
                entry = ActivityUpdate.chairEntry
                if activity.addonAlreadySeated then entryState = "entered"
                else entryState, startedAt = native.furnitureStatus(actor) end
            else
                entry = ActivityUpdate.floorEntry
                entryState = ActivityUpdate.floorEntryStatus(actor, activity, utility)
            end
            if entryState == "entered" then
                if not AddonActivity.seatMatches(actor, activity) then
                    return failActivity(actor, state, "addon_downtime_posture_mismatch")
                end
                if place == "seat" then
                    local phase, owner, action = native.activityStatus(actor)
                    -- The chair can already show a seated pose while the stock
                    -- entry action still owns the native timed-action queue.
                    if phase == "active" and owner == "downtime" and action == activity.nativeSeatAction then
                        entryState = "entering"
                    end
                end
            end
            local result, why = ActivityUpdate.advanceRestEntry(actor, state, current, utility, entryState, startedAt, entry)
            if result ~= "entered" then return result, why end
        elseif not AddonActivity.seatMatches(actor, activity) then
            return failActivity(actor, state, "addon_downtime_posture_lost")
        end
    end
    local outcome, reason = SC.WorkSteps.runAdopted(actor, activity.addonRunId, activity.addonPoint,
        activity.addon.pose, activity.durationMs, place)
    if outcome == "running" then return true, reason or activity.kind end
    if outcome ~= "completed" then return failActivity(actor, state, reason or "addon_downtime_failed") end
    activity.actionAccepted, activity.addonBodyDone = true, true
    return finishActivity(actor, state, current)
end

Activities.bindHooks("approach", ActivityUpdate)

function ActivityUpdate.approachAndEnter(actor, state, current, utility)
    local definition = state.active.definition
    local approach = definition and definition.approach
    if approach then
        local handled, reason = approach(actor, state, current, utility)
        if handled ~= nil then return handled, reason end
    end
    return ActivityUpdate.complete(actor, state, current, utility)
end

function ActivityUpdate.completeVisual(actor, state, current)
    local visualState = SC.NativeActions.visualStatus(actor, state.active.kind)
    if visualState == "active" then
        local service = supervisor()
        if service and state.active.supervisorToken then
            service.progress(state.active.supervisorToken,
                "visual:" .. tostring(state.active.startedAt), {
                    action = state.active.kind,
                })
        end
        return true, state.active.kind
    end
    if visualState == "completed" then
        if type(SC.NativeActions.clearVisual) == "function" then
            SC.NativeActions.clearVisual(actor)
        end
        state.active.visualCompleted = true
        local service = supervisor()
        if service and state.active.supervisorToken then
            local verified, verifyReason = service.markVisualVerified(
                state.active.supervisorToken, { action = state.active.kind })
            if verified ~= true then return failActivity(actor, state,
                verifyReason or "animation_verification_failed") end
        end
        return finishActivity(actor, state, current)
    end
    return failActivity(actor, state,
        "animation_" .. tostring(visualState))
end

function ActivityUpdate.waitBedRest(actor, state, current, utility)
    local activity = state.active
    if not activity.sleepStarted or not bedSleepPosture(actor, activity) then
        return failActivity(actor, state, "native_bed_pose_lost")
    end
    local elapsed = sleepElapsedHours(activity, current)
    local finished = elapsed >= (activity.gameDurationHours or 6)
    if utility.call(actor, "isAsleep") == true then
        recoverBedSleep(actor, activity, elapsed)
    elseif not finished then
        return failActivity(actor, state, "native_sleep_ended")
    end
    if finished then
        activity.fact.sleepHours = elapsed
        return finishActivity(actor, state, current)
    end
    return true, "sleeping_on_bed"
end

function ActivityUpdate.waitChairRest(actor, state, current, utility, duration)
    if state.active.recoveryRest
        and utility.characterStatValue(actor, "ENDURANCE", 1) >= 0.90 then
        return finishActivity(actor, state, current)
    end
    local hour = gameHours()
    local elapsed = state.active.gameDurationHours and hour and state.active.startedGameHour
        and hour - state.active.startedGameHour or nil
    if (elapsed and elapsed >= (state.active.gameDurationHours or 0.5))
        or (not elapsed and current - state.active.startedAt >= duration) then
        return finishActivity(actor, state, current)
    end
    return true, "sitting_on_furniture"
end

function ActivityUpdate.waitFloorRest(actor, state, current, utility)
    local activity = state.active
    if (activity.recoveryEndurance or activity.recoveryRest)
        and utility.characterStatValue(actor, "ENDURANCE", 1) >= (activity.recoveryEndurance or 0.90) then
        return finishActivity(actor, state, current)
    end
end

function ActivityUpdate.complete(actor, state, current, utility)
    local duration = state.active.durationMs or Study.duration(state.active.kind)
    -- Work speed shapes chores; an activity with its own length keeps it.
    if not state.active.durationMs and SC.Autonomy
        and type(SC.Autonomy.workDuration) == "function" then
        local ok, adjusted = pcall(SC.Autonomy.workDuration, actor, duration)
        if ok and tonumber(adjusted) then duration = tonumber(adjusted) end
    end
    local activity = state.active
    if activity.definition == nil then Activities.bindActivity(activity) end
    local definition = activity.definition
    if activity.startedAt and definition and definition.visual
        and SC.NativeActions and type(SC.NativeActions.visualStatus) == "function" then
        return ActivityUpdate.completeVisual(actor, state, current)
    end
    if activity.startedAt then
        local wait = definition and definition.waitComplete
        if wait then
            local result, reason = wait(actor, state, current, utility, duration)
            if result ~= nil then return result, reason end
        end
        if current - state.active.startedAt >= duration then return finishActivity(actor, state, current) end
    end
    return true, state.active.kind
end

Activities.bindHooks("pollEarly", ActivityUpdate)
Activities.bindHooks("pollBeforeNative", ActivityUpdate)
Activities.bindHooks("poll", ActivityUpdate)
Activities.bindHooks("settleNativeCare", ActivityUpdate)
Activities.bindHooks("waitComplete", ActivityUpdate)

function Downtime.update(actor, player, runtime, desiredKind, requestedSquare, recoveryEndurance, assessment)
    local utility = U()
    if not utility or not utility.isValidActor(actor) then return false, "invalid_actor" end
    local rootRuntime = utility.actorState(actor, runtime)
    local snapshot = rootRuntime.senses and rootRuntime.senses.current or rootRuntime.snapshot
    local commands = commandState(actor)
    local state = stateFor(actor)
    state.washSnapshot = snapshot
    if desiredKind == nil and Downtime.canReadOnTrip(actor, player) then
        desiredKind = "read"
    end
    if state.lastFact == nil and type(commands.lastDowntime) == "table" then
        state.lastFact = utility.copyShallow(commands.lastDowntime)
    end
    local current = utility.nowMs()
    local request = desiredKind and Activities.forRequest(desiredKind) or nil
    local cancelling = state.active
    if cancelling and cancelling.definition == nil then Activities.bindActivity(cancelling) end
    if cancelling and cancelling.cancelRequestedReason then
        local policy = cancelling.definition
        local pending = policy and policy.showerInterior and "shower_clothing_restore_pending"
            or cancelling.cleanCancelPending and "native_cleaning_release_pending"
        if pending then
            local cancelled, why = Downtime.cancel(actor, cancelling.cancelRequestedReason)
            return cancelled ~= true, why or pending
        end
    end
    if state.exitingRest then
        local standing = Downtime.cancel(actor, "standing_from_rest")
        if not standing then return true, "standing_from_rest" end
    end
    local recoveryRequested = request ~= nil and request.floorRecovery and recoveryEndurance ~= nil
    local recovering = commands.recruited
        and (recoveryRequested or state.active and state.active.recoveryEndurance ~= nil)
        and not heldForPlayer(commands, actor)
    local unsafe = dangerPresent(snapshot, actor, current)
        or not recovering and not orderAllowsIdle(commands, actor, player, snapshot)
    local medicalState = SC.Medical and type(SC.Medical.peek) == "function"
        and SC.Medical.peek(actor) or nil
    if unsafe then
        state.safeSince = nil
        if state.active or state.curtainTask or state.passiveFollowSeat then
            Downtime.cancel(actor, "danger_or_order")
        end
        if medicalState and medicalState.dirtyOnly
            and type(SC.Medical.cancel) == "function" then
            SC.Medical.cancel(actor, "danger_or_order")
        end
        return false, "unsafe_or_busy"
    end

    if SC.NativeWorkout then SC.NativeWorkout.returnLoan(actor) end

    -- Downtime may propose a dirty-bandage change, but Medical owns and
    -- advances the entire transaction once accepted.
    if medicalState and medicalState.dirtyOnly
        and type(SC.Medical.replaceDirtyBandage) == "function" then
        return SC.Medical.replaceDirtyBandage(actor)
    end
    local currentActivity = state.active and state.active.definition
    local leisure = currentActivity and currentActivity.parkingDeparture
        or state.active == nil and (desiredKind == nil or request and request.parkingDeparture)
    if not recovering and leisure then
        local departing, reason = leaveCampParking(actor, commands, state)
        if departing then return departing, reason end
    end

    local followReady = recovering or followPauseReady(actor, player, commands, state, current)
    local fieldBreak = request ~= nil and request.fieldBreak and commands.order == "follow"
    if not followReady and fieldBreak and state.followPauseReason == "leader_pause_too_short"
        and SC.Habits and SC.Habits.canPauseInField(actor, snapshot, current) then
        followReady = true
    end
    if not followReady then
        state.safeSince = state.safeSince or current
        if state.followPauseReason == "leader_moving" then
            state.safeSince = nil
            if state.active or state.curtainTask or state.passiveFollowSeat then
                Downtime.cancel(actor, "leader_moving")
            end
        end
        return false, state.followPauseReason
    end

    -- Ordinary chair/reading leases can outlive the point of exhaustion, and
    -- a completed sit deliberately keeps its passive posture. Find a real bed
    -- before releasing either, then use the normal get-up/rollback path.
    local fatigue=utility.characterStatValue(actor,"FATIGUE",0)
    local active=state.active
    local seekSleep=active and Activities.sleepInterruptible[active.kind]
        and ((request and request.posture == "bed") or fatigue >= (utility.config("needsFatigueEmergency")))
        or not active and seatingStatus(actor)~="standing"
            and fatigue > (utility.config("sleepFatigueThreshold"))
    if seekSleep and select(1,utility.call(actor,"getVehicle"))==nil
        and current >= (state.nextSleepEvaluationAt or 0) then
        state.nextSleepEvaluationAt=current+5000
        local eligible,reason=bedSleepEligible(actor,state,fatigue)
        state.sleepReason=reason
        if eligible then
            local bed,status=seatActivity(actor,state,current,Activities.bedRequest)
            state.sleepReason=bed and "bed_available" or status or "no_available_bed"
            if bed and Downtime.cancel(actor,"bed_sleep_needed") then
                state.nextEvaluationAt=current
                return true,"standing_for_sleep"
            end
        end
    end

    if not state.active and desiredKind == nil then
        local curtainAttempted, curtainAccepted, curtainReason = Downtime.considerCurtain(
            actor, snapshot, current, player)
        if curtainAttempted then
            if not curtainAccepted then return false, curtainReason end
            return true, curtainReason
        end
    end

    if not state.safeSince then state.safeSince = current end
    if state.active then return ActivityUpdate.poll(actor, state, commands, snapshot, current, utility) end

    local settlingForHabit = fieldBreak
        or commands.order == "stay" and request ~= nil and request.waitOnRequest
    if current - state.safeSince < (utility.config("downtimeSafeMs")) then
        if not state.idleStopped then utility.stop(actor) state.idleStopped = true end
        return recoveryRequested or settlingForHabit, "settling"
    end
    if current < state.nextEvaluationAt then return recoveryRequested or settlingForHabit, "cooldown" end
    state.nextEvaluationAt = current + (utility.config("downtimeIntervalMs"))
    if recoveryRequested then
        -- Native standing recovery can stop entirely under a heavy load.
        -- Sit here instead of asking an exhausted carrier to walk to furniture.
        if seatingStatus(actor) ~= "standing" then return true, "resting_in_place" end
        return beginActivity(actor, state, {
            kind = "rest_floor", durationMs = 120000, recoveryEndurance = recoveryEndurance,
            exitRestRequired = true, fact = { activity = "rest_floor" },
        }, commands, current)
    end
    local choices, searchStatus = candidates(actor, commands, state, current,
        desiredKind, requestedSquare, assessment)
    if searchStatus == "searching" then
        if not state.idleStopped then utility.stop(actor) state.idleStopped = true end
        state.nextEvaluationAt = current
        return true, "bed_searching"
    end
    for _, activity in ipairs(choices) do
        local ok, reason = beginActivity(actor, state, activity, commands, current)
        if ok then return true, reason end
    end
    if not state.idleStopped then utility.stop(actor) state.idleStopped = true end
    return false, "stable_idle"
end

-- Read-only support data: never create command state or an idle controller.
function Downtime.status(actor)
    local state = actor and states[actor]
    local active = state and state.active
    local now = U().nowMs()
    local started = active and (active.startedAt or active.entryStartedAt)
    local hour = active and active.startedGameHour and gameHours()
    return {
        kind = active and active.kind or state and state.passiveFollowSeat and "passive_seat" or "none",
        phase = (state and state.exitingRest or active and active.exitingSeating) and "getting_up"
            or active and active.supervisorToken and active.supervisorToken.phase or "idle",
        elapsedMs = started and math.max(0, now-started) or 0,
        durationMs = active and active.durationMs,
        elapsedGameHours = hour and math.max(0, hour-active.startedGameHour) or nil,
        durationGameHours = active and active.gameDurationHours,
        clock = active and (active.gameDurationHours and "game" or "real") or "none",
        fatigue = U().characterStatValue(actor, "FATIGUE", nil),
        sleepReason = state and state.sleepReason,
        endurance = U().characterStatValue(actor, "ENDURANCE", nil),
        followPause = state and state.followPauseReason,
        sitCooldownMs = state and math.max(0, (state.followSitCooldownUntil or 0)-now) or 0,
    }
end

function Downtime.peek(actor)
    return actor and states[actor] or nil
end

function Downtime.prepareForSave(actor)
    -- Capture actual items and native fluid/consumable quantities without
    -- interrupting work. Temporarily removed shower equipment is represented
    -- by showerOutfitForSave, not by mutating the live actor during a snapshot.
    return true
end

function Downtime.showerOutfitForSave(actor)
    local activity = states[actor] and states[actor].active
    if not activity then return nil end
    local definition = Activities.current(activity)
    local effects = definition and definition.releaseEffects
    return effects and effects.outfitForSave and effects.outfitForSave(actor, activity) or nil
end

function Downtime._readingForTests()
    return readActivity, campReadingActivity, returnBorrowedReadingItem,
        finishOtherLiterature, availableReadActivity
end

function Downtime._furnitureForTests()
    return furnitureKind, seatActivity, approachFurniture, beginActivity,
        coolFurniture, furnitureCooling, floorRestActivity, seatingStatus,
        failActivity, reserve, release, stateFor, orderAllowsIdle,
        reserveActivity, freeFurnitureAccess, releaseActivity
end

function Downtime._sleepForTests()
    return bedSleepEligible, restHours, adjustedBedHours, candidates
end

function Lifecycle.claimChairCamp()
    return true
end

function Lifecycle.claimHabitCamp(activity)
    return SC.Habits and SC.Habits.handles(activity)
end

function Lifecycle.yieldForDelivery(actor, commands, snapshot, assessment)
    if commands.recruited and commands.temporaryStay ~= true
        and ((snapshot and snapshot.threatCount)
            or #(snapshot and snapshot.threats or {})) == 0
        and (tonumber(assessment and assessment.bleedingCount) or 0) == 0
        and SC.Expedition
        and type(SC.Expedition.integrationFor) == "function"
        and SC.Expedition.integrationFor(actor)
        and type(SC.Downtime.cancel) == "function" then
        local safe, cancelled = U().safeSubsystem("downtime", actor,
            SC.Downtime.cancel, actor, "expedition_delivery_ready")
        -- A pending cleanup continues polling before routine selection resumes.
        return safe and cancelled == true
    end
    return false
end

function Lifecycle.campJob(actor, activity, policy, current)
    local job = SC.BaseLife and type(SC.BaseLife.jobFor) == "function"
        and SC.BaseLife.jobFor(U().idOf(actor)) or nil
    if not job and not (policy and policy.sameCleanJob)
        and SC.BaseLife and SC.BaseLife.priorityWorkFor and SC.AnimalWork
        and U().isDue(actor, "ambient_animal_priority", 1000, current) then
        local priority = SC.BaseLife.priorityWorkFor(U().idOf(actor))
        if SC.AnimalWork.doorJob(priority) or SC.AnimalWork.urgentMilkJob(priority) then
            job = select(1, SC.BaseLife.claimJob(U().idOf(actor), function(candidate)
                return candidate == priority
            end))
        end
    end
    if not job and policy and policy.claimCamp and policy.claimCamp(activity)
        and SC.BaseWork and type(SC.BaseWork.claimDuringAmbientPause) == "function"
        and U().isDue(actor, "ambient_sit_base_job", 1000, current) then
        job = SC.BaseWork.claimDuringAmbientPause(actor)
    end
    return job
end

function Lifecycle.pollCampJob(actor, player, state, job, policy, current, rootRuntime)
    if not job or (job.type == "clean" and policy and policy.sameCleanJob)
        or not SC.BaseWork or type(SC.BaseWork.update) ~= "function"
        or type(SC.Downtime.cancel) ~= "function" then return false end
    local safe, cancelled = U().safeSubsystem("downtime", actor,
        SC.Downtime.cancel, actor, "base_job_assigned")
    -- The current owner must keep polling if its borrowed resources could
    -- not be released.
    if not safe or cancelled ~= true then return false end
    local workSafe, _, workReason = U().safeSubsystem(
        "base-work", actor, SC.BaseWork.update, actor, player, rootRuntime or {})
    state.current, state.currentKey = "base_work", "base_work"
    state.intent = workSafe and (workReason or "owned_work_polled") or "owned_work_poll_failed"
    state.lastHandledAt = current
    return true
end

function Lifecycle.seatedReply(positioning)
    return positioning.replyWhileSeated
end

function Lifecycle.chairReply(positioning, activity)
    if activity.furnitureEntered == true then return positioning.replyWhileSeated end
end

function Lifecycle.tvReply(positioning, activity)
    if activity.actionAccepted == true and not activity.approaching then
        return positioning.replyWhileWatchingTV or positioning.replyWhileSeated
    end
end

function Lifecycle.reply(actor, activity, policy, snapshot)
    local positioning = SC.Positioning
    if positioning and policy and policy.conversation and activity.startedAt then
        local reply = policy.conversation(positioning, activity)
        if type(reply) == "function" and positioning.activeConversation(actor) then
            U().safeSubsystem("conversation", actor, reply, actor, snapshot, activity.seated == true)
        end
    end
end

Activities.bindEffectHooks("hold", Lifecycle)

function Downtime.holdOwned(actor, player, commands, state, current, rootRuntime, snapshot, assessment)
    local quiet = type(SC.Downtime.peek) == "function"
        and SC.Downtime.peek(actor) or nil
    local activity = quiet and quiet.active
    local definition = activity and activity.definition
    if activity and definition == nil then definition = Activities.bindActivity(activity).definition end
    local policy = definition and definition.hold
    if policy and policy.yieldForDelivery
        and Lifecycle.yieldForDelivery(actor, commands, snapshot, assessment) then return false end
    -- Assigned work preempts ambient downtime once the current owner releases.
    if commands.order == "base_duty" and activity
        and not (policy and policy.keepCampLease) and activity.recoveryEndurance == nil then
        local job = Lifecycle.campJob(actor, activity, policy, current)
        if Lifecycle.pollCampJob(actor, player, state, job, policy, current, rootRuntime) then
            return true, state.intent
        end
    end
    Lifecycle.reply(actor, activity, policy, snapshot)
    -- Poll the controller until approaches, actions and their proofs settle.
    local safe, _, downtimeReason = U().safeSubsystem(
        "downtime", actor, SC.Downtime.update, actor, player, rootRuntime or {})
    state.current, state.currentKey = "downtime", "downtime"
    state.intent = safe and (downtimeReason or "owned_downtime_polled")
        or "owned_downtime_poll_failed"
    state.lastHandledAt = current
    return true, state.intent
end

function Downtime.reset(actor)
    if actor then
        Downtime.cancel(actor, "reset")
        if not states[actor] or not states[actor].active then states[actor] = nil end
        return states[actor] == nil, states[actor] and "downtime_cleanup_pending" or "reset"
    else
        local actors = {}
        for value in pairs(states) do actors[#actors + 1] = value end
        for _, value in ipairs(actors) do Downtime.cancel(value, "reset_all") end
        local pending = false
        for _, value in ipairs(actors) do
            if not states[value] or not states[value].active then states[value] = nil end
            if states[value] then pending = true end
        end
        if not pending then reservations = setmetatable({}, { __mode = "k" }) end
        Study.lastPartyAt = -math.huge
        Respect.lastPartyAt = -math.huge
        lastSquadRadioCheckAt = -math.huge
        if SC.TVWatching and type(SC.TVWatching.reset) == "function" then
            SC.TVWatching.reset()
        end
        if SC.ComputerUse and type(SC.ComputerUse.reset) == "function" then
            SC.ComputerUse.reset()
        end
        return not pending, pending and "downtime_cleanup_pending" or "reset"
    end
end

-- Test seam: the harness checks eligibility, curiosity and outfit groups.
-- Test seam: wash source choice, approach, failure memory, the reach rule
-- every start and commit shares, and the two commits themselves.
function Downtime._washForTests()
    return nearbyWashSource, approachWashSource, coolWashSource, washSourceCooling,
        washSourceInReach, completeWashSelf, completeWashEquipment,
        completeWashBandage, washActivity, reachableWashSource,
        beginActivity, settledCareActivity, continueWashBatch
end

function Downtime._showerForTests()
    return showerActivity, undressForShower, restoreShowerClothes,
        completeShower
end

function Downtime._studyForTests()
    return Study
end

Study.register()
Respect.register()

if SC.GameplayUtil and SC.GameplayUtil.addSleepProbe then
    SC.GameplayUtil.addSleepProbe("downtime", function(actor)
        -- Native wake-up and game-clock rest can settle on different ticks.
        -- Reading on a bed and the approach/get-up phases remain able to speak.
        local downtime = SC.Downtime
        local state = downtime and type(downtime.peek) == "function" and downtime.peek(actor) or nil
        local active = state and state.active
        return Activities.activityPosture(active) == "bed" and active.sleepStarted == true
    end, 10)
end

if Custody and not Custody.registered("book-loan", "SCDowntime") then
    Custody.claim {
        name = "book-loan", owner = "SCDowntime", marks = { "SC_BookLoan" },
        check = function(item, _, ctx)
            local category = select(1, U().call(item, "getCategory"))
            local fullType = U().itemType(item)
            if tostring(category) == "Literature" or string.find(string.lower(fullType), "book", 1, true) then
                local data = select(1, U().call(item, "getModData"))
                local loan = type(data) == "table" and data.SC_BookLoan or nil
                if type(loan) == "table" and loan.finished ~= true
                    and loan.actorId == U().idOf(ctx.actor) then return true end
            end
        end,
    }
end

SC.provideRole("bedExitNotice", "Downtime")
return Downtime
