-- SPDX-License-Identifier: MIT
-- Candidate order, capability and entry observations from the real controllers.
local SC, M = LivingFellows, SC_DOWNTIME_MATRIX
local D, U = SC.Downtime, SC.GameplayUtil
SC_TEST_NATIVE_STARTERS.startDowntimeAction = nil

local function point(square)
    if not square then return nil end
    local x, y, z = U.position(square)
    if x == nil then return nil end
    return { x, y, z }
end

local function target(value)
    if not value then return nil end
    return value.id or point(value)
end

local function itemType(item)
    if not item then return nil end
    return select(1, U.call(item, "getFullType")) or item.id
end

local function projectedCandidate(activity)
    return {
        kind = activity.kind, score = activity.score, fact = activity.fact,
        square = point(activity.square), object = target(activity.object),
        receiver = target(activity.receiver), item = itemType(activity.item),
        material = itemType(activity.material), exercise = activity.exercise,
        durationMs = activity.durationMs, gameDurationHours = activity.gameDurationHours,
        water = activity.water, borrowed = activity.borrowedFrom ~= nil,
        seated = activity.seated, recipeReading = activity.recipeReading,
    }
end

-- Wave-signal adapters mirror the TV and radio regression harnesses. Each test
-- gets its own receiver, room and tuning so a setup cannot affect the next row.
local function device(square, id, television, on)
    local object = {
        id = id, square = square, x = square.x, y = square.y, z = square.z,
        on = on, volume = on and 0.5 or 0, channel = 88000,
    }
    local data = {
        getIsTelevision = function() return television end,
        getIsBatteryPowered = function() return true end,
        getPower = function() return 1 end,
        getIsTurnedOn = function() return object.on end,
        setIsTurnedOn = function(_, value) object.on = value end,
        getDeviceVolume = function() return object.volume end,
        setDeviceVolume = function(_, value) object.volume = value end,
        getChannel = function() return object.channel end,
        setChannel = function(_, value) object.channel = value end,
        playSoundSend = function(_, sound) object.sound = sound end,
    }
    function object:getDeviceData() return data end
    square.objects[#square.objects + 1] = object
    return object
end

function M.installMedia(actor, options)
    if options.world ~= "media" then return nil, nil end
    local ax, ay, az = U.position(actor)
    local tvTile, radioTile = M.square(ax, ay - 1, az), M.square(ax + 1, ay, az)
    local television = device(tvTile, "television", true, true)
    local radio = device(radioTile, "receiver", false, options.audible ~= false)
    function actor:getSitOnFurnitureDirection() return "N" end
    function actor:isSittingOnFurniture() return options.seated == true end
    -- The home fixture's native seating adapter reads seatState.
    if options.seated then actor.seatState = "furniture" end
    return television, radio
end

-- Use the native-workout harness's bridge, queue and stock action boundary.
-- Only the engine side is simulated; eligibility and ownership stay in the mod.
function M.installWorkout(actor, state)
    local previous = {
        bridge = SCBridge, idle = IdleState, fitness = FitnessState,
        exercises = FitnessExercises, ui = ISFitnessUI,
        action = ISFitnessAction, queue = ISTimedActionQueue, gameTime = getGameTime,
        moodleLevel = U.moodleLevel, inventoryItemsDeep = U.inventoryItemsDeep,
        storageRows = SC.BaseLife.storageRows,
    }
    local idle, exercising = "idle", "fitness"
    local fitness = {
        init = function() end,
        getCurrentExe = function(self) return self.exercise end,
        setCurrentExercise = function(self, exercise) self.exercise = exercise end,
    }
    local queue = { queue = {} }
    function queue:onCompleted(action)
        assert(self.current == action)
        table.remove(self.queue, 1)
        self.current = self.queue[1]
    end
    getGameTime = function()
        local time = previous.gameTime()
        if time.getCalender == nil then
            time.getCalender = function() return { getTimeInMillis = U.nowMs } end
        end
        return time
    end
    U.moodleLevel = function(who, key, fallback)
        if who == actor then return who.moodles and who.moodles[key] or 0 end
        return previous.moodleLevel(who, key, fallback)
    end
    U.inventoryItemsDeep = previous.inventoryItemsDeep or U.inventoryItems
    SC.BaseLife.storageRows = previous.storageRows or function() return {} end
    actor.currentState = idle
    function actor:getFitness() return fitness end
    function actor:getCurrentState() return self.currentState end
    function actor:isLocalPlayer() return false end
    IdleState = { instance = function() return idle end }
    FitnessState = { instance = function() return exercising end }
    FitnessExercises = { exercisesType = {} }
    for _, name in ipairs({ "pushups", "situp", "squats", "burpees" }) do
        FitnessExercises.exercisesType[name] = { type = name }
    end
    ISFitnessUI = { enduranceLevelThreshold = 2 }
    SCBridge = U.copyShallow(previous.bridge)
    SCBridge.isCompanionFitnessReady = function() return true end
    SCBridge.trackCompanionFitness = function(who) return who == actor end
    SCBridge.fillBodyFacts = function(_, facts) facts.health = 100; return 0 end
    ISTimedActionQueue = {
        getTimedActionQueue = function() return queue end,
        add = function(action)
            queue.current, queue.queue[1] = action, action
            action:start()
        end,
    }
    ISFitnessAction = {}
    function ISFitnessAction:new(who, exercise)
        fitness:setCurrentExercise(exercise)
        return {
            repnb = 0,
            isValid = function() return true end,
            isStarted = function() return true end,
            start = function() who.currentState = exercising end,
            update = function(self)
                if U.nowMs() > self.endMS then self:forceStop() end
            end,
            animEvent = function(self, event)
                if event == "ActiveAnimLooped" then self.repnb = self.repnb + 1 end
            end,
            forceStop = function(self)
                self:stop()
                who.currentState = idle
            end,
            setOverrideHandModels = function() end,
        }
    end
    state.safeSince = U.nowMs() - U.config("workoutSafeMs")
    assert(SC.Gestures.requestIdleWorkout(actor, U.nowMs()), "idle workout fixture was not admitted")
    return function()
        SCBridge, IdleState, FitnessState = previous.bridge, previous.idle, previous.fitness
        FitnessExercises, ISFitnessUI = previous.exercises, previous.ui
        ISFitnessAction, ISTimedActionQueue = previous.action, previous.queue
        getGameTime, U.moodleLevel = previous.gameTime, previous.moodleLevel
        U.inventoryItemsDeep, SC.BaseLife.storageRows = previous.inventoryItemsDeep, previous.storageRows
    end, queue
end

local function installCarriedGear(actor, options)
    if not options.gear then return end
    local function carry(id, fullType)
        local item = { id = id, container = actor.inventory }
        function item:getFullType() return fullType end
        function item:getDisplayName() return id end
        function item:getContainer() return self.container end
        actor.inventory.items[#actor.inventory.items + 1] = item
        return item
    end
    actor.primary = carry("hammer", "Base.Hammer")
    local radio = carry("walkie", "Base.WalkieTalkie2")
    function radio:getDeviceData()
        return {
            getIsPortable = function() return true end,
            getIsTwoWay = function() return true end,
            getIsTurnedOn = function() return true end,
            getHasBattery = function() return true end,
            getTransmitRange = function() return 3000 end,
            getPower = function() return 0.75 end,
            getChannel = function() return options.channel or 90000 end,
        }
    end
end

local function installHabits(member, state, options)
    member.recruited, member.restored = true, true
    state.washSnapshot = {
        time = U.nowMs() - (options.habits == "stale" and 3000 or 0),
        threatCount = 0, immediateCount = 0, pressure = 0,
    }
    if options.habits ~= "uninitialized" then
        member.state.downtime = {
            smokingHabit = options.habits ~= "drink" and "social" or "none",
            drinkingHabit = options.habits == "drink" and "dependent" or "none",
        }
    end
    local hash = U.stableHash
    U.stableHash = function(value)
        if type(value) == "string" and value:match(":break:%d+$") then return 0 end
        return hash(value)
    end
    return function() U.stableHash = hash end
end

local function captureCandidates(actor, runtime, state, captures, desired, requested, readOnly)
    local due, television, trace = U.isDue, SC.TVWatching.candidate, {}
    U.isDue = function(value, slot, interval, current)
        trace[#trace + 1] = slot
        return due(value, slot, interval, current)
    end
    SC.TVWatching.candidate = function(...)
        trace[#trace + 1] = "television_candidate"
        return television(...)
    end
    local accepted, rows, status = pcall(captures.candidates, actor, actor.commands, state,
        U.nowMs(), desired, requested, runtime.assessment, readOnly)
    U.isDue, SC.TVWatching.candidate = due, television
    assert(accepted, rows)
    local projected = {}
    for index, activity in ipairs(rows) do
        assert(activity.definition == SC.DowntimeActivities.of(activity),
            "offered activity must carry the registered row")
        assert(not activity.fact or activity.fact.definition == nil, "facts must not carry the runtime row")
        projected[index] = projectedCandidate(activity)
    end
    return projected, status, trace
end

local function candidateRow(name, desired, options, readOnly, tweak)
    local actor, member, runtime, state, _, captures = M.reset(desired, options)
    M.installMedia(actor, options)
    installCarriedGear(actor, options)
    local restoreWorkout = options.workout and M.installWorkout(actor, state)
    local restoreHabits = options.habits and installHabits(member, state, options)
    if tweak then tweak(actor, state) end
    local requested = options.requested and U.squareOf(actor) or nil
    local rows, status, trace = captureCandidates(actor, runtime, state, captures, desired, requested, readOnly)
    if restoreWorkout then restoreWorkout() end
    if restoreHabits then restoreHabits() end
    M.row("candidates", table.concat({ name, desired or "ambient", readOnly and "readonly" or "active" }, "/"), {
        candidates = rows, reason = status, cadenceOrder = trace,
        habitProfile = options.habits and member.state.downtime or nil,
    })
end

local function capabilityRow(name, kind, options, squareRequested)
    local actor, member, _, state = M.reset(kind, options)
    M.installMedia(actor, options)
    installCarriedGear(actor, options)
    local restoreWorkout = options.workout and M.installWorkout(actor, state)
    local restoreHabits = options.habits and installHabits(member, state, options)
    local square = squareRequested and U.squareOf(actor) or nil
    local accepted, reason = D.canPerform(actor, kind, square)
    if restoreWorkout then restoreWorkout() end
    if restoreHabits then restoreHabits() end
    M.row("capability", name .. "/" .. kind .. (squareRequested and "/square" or "/any"), {
        accepted = accepted, reason = reason,
        habitProfile = options.habits and member.state.downtime or nil,
    })
end

local function checkReadOnlyHabitProfiles()
    local changed = {}
    for _, case in ipairs({
        { kind = "smoke_break", field = "smokingHabit", roll = 0, profile = "social" },
        { kind = "drink_break", field = "drinkingHabit", roll = 2, profile = "dependent" },
    }) do
        for _, shape in ipairs({ "existing", "missing", "legacy" }) do
            local actor, member, runtime, state, _, captures = M.reset(case.kind, { world = "home", now = 315000 })
            local restoreHabits = installHabits(member, state, { habits = "uninitialized" })
            local hash = U.stableHash
            U.stableHash = function(value)
                if value == member.id .. ":" .. case.field:gsub("Habit", "-habit") then return case.roll end
                return hash(value)
            end
            member.restored = false
            local original
            if shape == "existing" then original = { retained = "receipt" } end
            if shape == "legacy" then original = "legacy-value" end
            member.state.downtime = original
            for _, requested in ipairs({ false, U.squareOf(actor) }) do
                local accepted, reason = D.canPerform(actor, case.kind, requested or nil)
                assert(accepted == true and reason == case.kind, case.kind .. " lost eligible capability")
                if member.state.downtime ~= original
                    or shape == "existing" and (original[case.field] ~= nil or original.retained ~= "receipt") then
                    changed[#changed + 1] = case.kind .. "/" .. shape .. (requested and "/square" or "/any")
                end
            end
            local offered = captureCandidates(actor, runtime, state, captures, case.kind, nil, false)
            assert(offered[1] and offered[1].kind == case.kind
                and member.state.downtime[case.field] == case.profile, case.kind .. " lost normal profile initialization")
            if shape == "existing" then assert(original.retained == "receipt") end
            restoreHabits()
        end
    end
    assert(#changed == 0, "read-only habit enquiries wrote saved profiles: " .. table.concat(changed, ", "))
end

checkReadOnlyHabitProfiles()

local worlds = {
    { key = "empty", world = "empty", probeDue = false },
    { key = "home", world = "home", probeDue = true, now = 315000 },
    { key = "media", world = "media", probeDue = true, now = 315000 },
    { key = "media_seated", world = "media", seated = true, probeDue = true, now = 315000 },
    { key = "media_muted", world = "media", audible = false, probeDue = true, now = 315000 },
}

for _, options in ipairs(worlds) do
    candidateRow(options.key, nil, options, false)
    candidateRow(options.key, nil, options, true)
    for _, kind in ipairs(M.kinds) do
        candidateRow(options.key, kind, options, false)
        candidateRow(options.key, kind, options, true)
        capabilityRow(options.key, kind, options, false)
        capabilityRow(options.key, kind, options, true)
    end
end

local restCases = {
    { name = "inside_tired", kind = "rest_bed", world = "home", fatigue = 0.90 },
    { name = "outdoors_tired", kind = "rest_floor", world = "empty", fatigue = 0.90 },
    { name = "outdoors_winded", kind = "rest_floor", world = "empty", order = "follow", endurance = 0.55 },
}
for _, options in ipairs(restCases) do
    candidateRow(options.name, nil, options, false)
    candidateRow(options.name, options.kind, options, true)
    capabilityRow(options.name, options.kind, options, false)
    capabilityRow(options.name, options.kind, options, true)
end

local gear = { world = "home", now = 315000, probeDue = true, gear = true }
candidateRow("carried_gear", nil, gear, false)
for _, kind in ipairs({ "gear_check", "radio_check" }) do
    candidateRow("carried_gear", kind, gear, true)
    capabilityRow("carried_gear", kind, gear, false)
    capabilityRow("carried_gear", kind, gear, true)
end
candidateRow("wrong_radio_channel", "radio_check",
    { world = "home", now = 315000, gear = true, channel = 88000 }, true)

local workoutWorld = { world = "home", now = 315000, probeDue = true, workout = true }
candidateRow("workout_clear", nil, workoutWorld, false)
candidateRow("workout_clear", "workout", workoutWorld, true)
capabilityRow("workout_clear", "workout", workoutWorld, false)
capabilityRow("workout_clear", "workout", workoutWorld, true)

for _, mode in ipairs({
    { key = "follow", probeDue = true },
    { key = "cooldown", probeDue = true, followCooldown = true },
    { key = "low_endurance", probeDue = true, followCooldown = true, endurance = 0.55 },
    { key = "probe_wait", probeDue = false },
    { key = "recent_read", probeDue = true, recent = "read" },
    { key = "recent_sit", probeDue = true, recent = "sit" },
    { key = "expired_sit", probeDue = true, recent = "sit", expired = true },
}) do
    for _, desired in ipairs({ false, "sit", "read" }) do
        candidateRow("follow_" .. mode.key, desired or nil, {
            world = "home", order = "follow", now = 315000,
            probeDue = mode.probeDue, endurance = mode.endurance,
        }, false, function(_, state)
            if mode.followCooldown then state.followSitCooldownUntil = U.nowMs() + 1000 end
            if mode.recent then
                state.lastFact = { activity = mode.recent, completedAt = U.nowMs() - (mode.expired
                    and U.config("ambientRepeatCooldownMs") or 900) }
            end
        end)
    end
end

for _, mode in ipairs({ "smoke", "drink", "stale", "uninitialized" }) do
    local options = { world = "home", now = 315000, probeDue = true, habits = mode }
    local key = "habits_" .. mode
    candidateRow(key, nil, options, false)
    candidateRow(key, nil, options, true)
    for _, kind in ipairs({ "smoke_break", "drink_break" }) do
        candidateRow(key, kind, options, false)
        candidateRow(key, kind, options, true)
        capabilityRow(key, kind, options, false)
        capabilityRow(key, kind, options, true)
    end
end

local coolingKeys = {
    "repair", "computer_use", "gear_check", "radio_check", "tidy_camp",
    "clean_base", "weather_recovery", "window_watch", "tv_watch", "radio_listen",
    "radio_setup", "leader_check_in",
}
for _, kind in ipairs(coolingKeys) do
    local function cooling(_, state)
        state.ambientLastAt = { [kind] = U.nowMs() }
    end
    local options = { world = "media", now = 315000, probeDue = true, audible = kind ~= "radio_setup" }
    candidateRow("cooling_" .. kind, nil, options, false, cooling)
    options.requested = kind == "clean_base"
    candidateRow("cooling_" .. kind, kind, options, false, cooling)
    if kind == "radio_listen" then
        options.audible = false
        candidateRow("cooling_" .. kind, "radio_setup", options, false, cooling)
    end
end

-- A recently operated receiver can be off again. The setup cooldown applies
-- to direct capability and ambient offers, while listening keeps its own gate.
do
    local options = { world = "media", now = 315000, probeDue = true, audible = false }
    local actor, _, runtime, state, _, captures = M.reset("radio_setup", options)
    local _, receiver = M.installMedia(actor, options)
    state.ambientLastAt = { radio_setup = U.nowMs() - 119999 }
    assert(D.canPerform(actor, "radio_setup") == false, "radio setup offered before its two-minute cooldown expired")
    local rows = captureCandidates(actor, runtime, state, captures, nil, nil, false)
    for _, candidate in ipairs(rows) do
        assert(candidate.kind ~= "radio_setup", "ambient radio setup ignored its cooldown")
    end

    state.ambientLastAt.radio_setup = U.nowMs() - 120000
    assert(D.canPerform(actor, "radio_setup") == true, "radio setup should resume at its cooldown boundary")

    state.ambientLastAt.radio_setup = U.nowMs()
    receiver.on, receiver.volume = true, 0.35
    options.seated, actor.seatState = true, "furniture"
    assert(D.canPerform(actor, "radio_listen") == true, "setup cooldown also prevented listening")
    state.ambientLastAt.radio_listen = U.nowMs()
    assert(D.canPerform(actor, "radio_listen") == false, "listening lost its own cooldown")
    options.seated, actor.seatState = false, "standing"
    receiver.on = false
    state.ambientLastAt.radio_setup = nil
    assert(D.canPerform(actor, "radio_setup") == false, "the shared radio listening guard was bypassed")
end

local function reservationState(activity, captures)
    local result, witness = {}, {}
    for _, name in ipairs({ "object", "craftSurface", "watchSquare", "item", "material" }) do
        local value = activity[name]
        if value ~= nil then result[name] = captures.reservationHeldByOther(value, witness, U.nowMs()) end
    end
    return result
end

local function captureBegin(actor, state, activity, captures)
    local service, observations = SC.ActionSupervisor, {}
    local begin, transition = service.begin, service.transition
    service.begin = function(owner, spec)
        local token, reason = begin(owner, spec)
        observations[#observations + 1] = { action = spec.action, phase = "begin",
            accepted = token ~= nil, reason = reason }
        return token, reason
    end
    service.transition = function(token, phase, detail)
        local accepted, reason = transition(token, phase, detail)
        observations[#observations + 1] = { phase = phase, accepted = accepted, reason = reason,
            action = detail and detail.action, status = detail and detail.status }
        return accepted, reason
    end
    local called, accepted, reason = pcall(captures.beginActivity, actor, state, activity, actor.commands, U.nowMs())
    service.begin, service.transition = begin, transition
    assert(called, activity.kind .. " entry: " .. tostring(accepted))
    return accepted, reason, observations
end

local earlyRefusals = {
    ["shower/dry_source"] = "shower_source_unavailable",
    ["wash_equipment/normal"] = "native_care_unavailable",
    ["wash_self/native_unavailable"] = "native_care_unavailable",
}
local earlyRefusalReleased = {}

local function beginRow(kind, mode)
    local options = {
        world = mode.world or "home", now = 315000, probeDue = true,
        order = mode.order, begin = mode.begin, endurance = mode.endurance,
        seated = kind == "radio_listen", audible = kind ~= "radio_setup",
    }
    if kind == "tv_watch" or kind == "radio_listen" or kind == "radio_setup" then options.world = "media" end
    local actor, _, _, state, activity, captures = M.reset(kind, options)
    local television, radio = M.installMedia(actor, options)
    local restoreWorkout = kind == "workout" and M.installWorkout(actor, state)
    if restoreWorkout then activity.exercise = "pushups" end
    if television and kind == "tv_watch" then
        activity.object, activity.watchSquare = television,
            mode.begin == "route" and television.square or U.squareOf(actor)
        activity.square = activity.watchSquare
    elseif radio then
        activity.object, activity.square = radio, radio.square
    end
    if mode.seatingFor then activity.fact.seatingFor = mode.seatingFor end
    if mode.dryShower then activity.object.fluid = 0 end
    local startCare = SC_TEST_NATIVE_STARTERS.startDowntimeAction
    local careMode = mode.nativeCare
    if not careMode and (kind == "wash_self" or kind == "shower") then careMode = "available" end
    if careMode == "missing" then
        SC_TEST_NATIVE_STARTERS.startDowntimeAction = nil
    elseif careMode then
        SC_TEST_NATIVE_STARTERS.startDowntimeAction = function(_, _, validate)
            if validate() and careMode == "available" then return true, "fixture_native_care_accepted" end
            return false, "fixture_native_care_rejected"
        end
    end
    local started, reason, ownerPhases = captureBegin(actor, state, activity, captures)
    SC_TEST_NATIVE_STARTERS.startDowntimeAction = startCare
    if restoreWorkout then restoreWorkout() end
    local owner = SC.ActionSupervisor.current(actor)
    local reservations = reservationState(activity, captures)
    local key = kind .. "/" .. mode.key
    M.row("begin", key, {
        accepted = started, reason = reason, ownerPhases = ownerPhases,
        owner = owner and { action = owner.action, phase = owner.phase, domain = owner.owner },

        active = state.active and state.active.kind,
        originalActive = state.active == activity,
        durationMs = activity.durationMs, gameDurationHours = activity.gameDurationHours,
        deadlines = activity.deadlines, startedAt = activity.startedAt, entryStartedAt = activity.entryStartedAt,
        commandSerial = activity.commandSerial, approaching = activity.approaching,
        followPause = activity.followPause, recoveryRest = activity.recoveryRest,
        reservations = reservations,
    })
    local expected = earlyRefusals[key]
    if not expected then return end
    for _, held in pairs(reservations) do
        if held then return end
    end
    for _, input in ipairs(activity.nativeInputs or {}) do
        if captures.reservationHeldByOther(input, {}, U.nowMs()) then return end
    end
    local service = SC.ActionSupervisor
    local terminal = service.history(actor, 1)[1]
    earlyRefusalReleased[key] = started == false and reason == expected and state.active == nil
        and owner == nil and service.reservationCount(actor) == 0
        and terminal and terminal.phase == "failed" and terminal.reason == reason
end

local starts = {
    { key = "normal", begin = "normal" }, { key = "route", begin = "route" },
    { key = "refused", begin = "refused" },
}
for _, kind in ipairs(M.kinds) do
    for _, mode in ipairs(starts) do beginRow(kind, mode) end
end
beginRow("shower", { key = "dry_source", begin = "normal", dryShower = true, nativeCare = "available" })
beginRow("wash_self", { key = "native_unavailable", begin = "normal", nativeCare = "missing" })
local unresolved = {}
for key in pairs(earlyRefusals) do
    if not earlyRefusalReleased[key] then unresolved[#unresolved + 1] = key end
end
table.sort(unresolved)
assert(#unresolved == 0, "early care refusal kept a reservation or owner: " .. table.concat(unresolved, ", "))
beginRow("wash_self", { key = "native_available", begin = "normal", nativeCare = "available" })
beginRow("wash_self", { key = "native_rejected", begin = "normal", nativeCare = "rejected" })
for _, kind in ipairs({ "sit", "rest_floor" }) do
    beginRow(kind, { key = "follow", begin = "normal", order = "follow" })
    beginRow(kind, { key = "recovery", begin = "normal", order = "follow", endurance = 0.55 })
    beginRow(kind, { key = "seated_read", begin = "normal", order = "follow", seatingFor = "read" })
end
