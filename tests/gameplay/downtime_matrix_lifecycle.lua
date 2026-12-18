-- SPDX-License-Identifier: MIT
-- Exercise the real downtime controller and action supervisor with the matrix world.
local M = assert(SC_DOWNTIME_MATRIX)
local SC, D, U = LivingFellows, LivingFellows.Downtime, LivingFellows.GameplayUtil
local L = assert(SC_TEST_CAPTURED_LOCALS.SCDowntime)
local S = assert(SC.ActionSupervisor)
local _, _, _, _, _, _, _, _, _, _, _, stateFor = D._furnitureForTests()

local phases = { "approaching", "animating", "waiting", "committing", "verifying", "settling" }
local postures = { sit = "furniture", rest_bed = "bed", rest_floor = "ground" }
local leaseFields = { "object", "item", "material", "craftSurface", "watchSquare" }
local mediaKinds = { tv_watch = true, radio_listen = true, radio_setup = true }
local cancellationReasons = {
    "danger_or_order", "new_order", "base_job_assigned",
    "alarm", "computer_player_priority", "standing_from_rest",
}

local function prepareVenue(actor, activity)
    local kind = activity.kind
    if kind == "window_watch" then
        local square = activity.square
        actor.x, actor.y, actor.z, actor.square = square.x + 0.5, square.y + 0.5, square.z, square
        return
    end
    if kind ~= "computer_use" and kind ~= "tidy_camp" then return end
    local U, base = SC.GameplayUtil, SC.BaseLife
    local square = U.squareOf(actor)
    local object = { id = kind, x = square.x, y = square.y, z = square.z, square = square }
    activity.object, activity.square = object, square
    if kind == "computer_use" then
        local terminal, active = SC.Terminal, base.active
        local camp = { id = "downtime_matrix_camp" }
        function base.active() return camp end
        SC.Terminal = { companionAvailable = function(value) return value == object end }
        return function() SC.Terminal, base.active = terminal, active end
    end
    local storage, container = { id = "matrix_storage" }, SC_READING_INVENTORY()
    local previousStorage, previousResolve = base.storage, base.resolveContainer
    activity.container, activity.storage, activity.storageId = container, storage, storage.id
    function base.storage(id) return id == storage.id and storage or nil end
    function base.resolveContainer(value)
        if value == storage then return container, object end
    end
    return function() base.storage, base.resolveContainer = previousStorage, previousResolve end
end

local function fixture(kind, options)
    local media = mediaKinds[kind]
    if media then options.world = "media" end
    local actor, record, runtime, state, activity = M.reset(kind, options)
    state = state or stateFor(actor)
    activity = activity or { kind = kind }
    activity.kind = kind
    if kind == "patch" then activity.entries = activity.entries or {} end
    activity.fact = activity.fact or { activity = kind }
    activity.square = activity.square or actor.square
    activity.commandSerial = actor.commands.commandSerial or 0
    if kind == "clean_base" then M.prepareCleaning(actor, activity) end
    if media and M.installMedia then
        local tuning = kind == "radio_setup" and options.phase == "approaching"
        local television, radio = M.installMedia(actor, { world = "media",
            seated = kind ~= "radio_setup", audible = not tuning })
        activity.object = kind == "tv_watch" and television or radio
        activity.seated = kind ~= "radio_setup"
        activity.square = kind == "radio_setup" and radio.square or SC.GameplayUtil.squareOf(actor)
        if tuning or kind == "tv_watch" and options.phase == "approaching" then activity.approaching = true end
    end
    if postures[kind] and options.purpose == "cancel" then actor.seatState = postures[kind] end
    local restoreWorkout
    if kind == "workout" and M.installWorkout then
        restoreWorkout = M.installWorkout(actor, state)
        activity.exercise = "pushups"
    end
    return {
        actor = actor, record = record, runtime = runtime, state = state,
        activity = activity, now = SC.GameplayUtil.nowMs(), restore = restoreWorkout,
        purpose = options.purpose, restoreVenue = prepareVenue(actor, activity),
    }
end

local function startLease(case, phase)
    local actor, state, activity = case.actor, case.state, case.activity
    assert(L.reserveActivity(actor, activity, case.now), activity.kind .. " should reserve its fixture")
    assert(L.beginSupervisedActivity(actor, state, activity), activity.kind .. " should own its fixture")
    local token = assert(activity.supervisorToken)
    if phase == "verifying" then assert(S.transition(token, "committing")) end
    assert(S.transition(token, phase))
    state.active = activity
    if activity.kind == "computer_use" then
        assert(SC.ComputerUse.claim(actor, activity), "the matrix desk should be claimable")
    end
    if activity.kind == "shower" and case.purpose ~= "finish" then
        local mode = phase == "approaching" and "undressing" or "removed"
        case.wardrobe = M.prepareShower(actor, activity, mode)
    end
    if activity.kind == "clean_base" and case.purpose ~= "finish" and case.purpose ~= "save" then
        if phase == "approaching" and (case.purpose == "lifecycle" or case.purpose == "hold") then
            activity.approaching = true
        else
            M.queueCleaning(actor, activity, phase == "committing" or phase == "verifying")
        end
    end
    if case.restore and phase ~= "approaching" and case.purpose ~= "finish" and case.purpose ~= "save" then
        local started, reason = SC.NativeWorkout.start(actor, activity)
        assert(started, "the stock workout fixture must queue an action: " .. tostring(reason))
    end
end

local function writeRow(case, section, key, value)
    M.row(section, key, value)
    if case.restore then case.restore() end
    if case.restoreVenue then case.restoreVenue() end
end

local function resourceState(case)
    local values, activity = {}, case.activity
    local observer = { id = "reservation_observer" }
    for _, field in ipairs(leaseFields) do
        local value = activity[field]
        if value ~= nil then
            local held = L.reservationHeldByOther(value, observer, case.now)
            values[field] = held and "reserved" or "free"
        end
    end
    return values
end

local function itemState(case, item)
    local actor = case.actor
    if item == nil then return nil end
    local U = SC.GameplayUtil
    local source = case.activity.borrowedFrom
    local data = U.call(item, "getModData")
    local uses = U.call(item, "getCurrentUses")
    local fluid = U.call(item, "getFluidContainer")
    local sourceOwned
    if source then sourceOwned = U.inventoryContains(source, item) end
    return {
        held = U.inventoryContains(U.inventory(actor), item),
        inSource = sourceOwned,
        bookLoan = type(data) == "table" and data.SC_BookLoan or nil,
        pages = U.call(item, "getAlreadyReadPages"),
        uses = uses,
        fluid = U.call(fluid, "getAmount"),
    }
end

local function supervisorTrace(actor)
    local events = {}
    for _, entry in ipairs(S.history(actor)) do
        events[#events + 1] = { event = entry.event, phase = entry.phase, reason = entry.reason }
    end
    return events
end

local function observations(case, result, reason, extras)
    local actor, state, activity = case.actor, case.state, case.activity
    local token = activity.supervisorToken
    local restored = activity.showerClothes == nil
    if case.wardrobe then restored = M.showerRestored(actor, case.wardrobe) end
    local point = {
        result = result == nil and "nil" or result, reason = reason,
        active = state.active and state.active.kind or false, phase = token and token.phase,
        leases = resourceState(case), item = itemState(case, activity.item),
        material = itemState(case, activity.material),
        lastFact = state.lastFact, lastDowntime = actor.commands.lastDowntime,
        startedAt = activity.startedAt, approaching = activity.approaching,
        cooldowns = state.ambientLastAt, nextEvaluation = state.nextEvaluationAt,
        furnitureBackoff = state.furnitureBackoffUntil,
        cleanRetry = state.cleanRetryAt and state.cleanRetryAt[activity.square],
        patchProbe = state.patchProbeAt, computerRetry = state.computerRetryAt,
        checkInRetry = state.leaderCheckInRetryAt, followSitCooldown = state.followSitCooldownUntil,
        showerPhase = activity.showerPhase, outfitRestored = restored,
        wardrobeOwned = activity.hygieneWardrobe ~= nil,
        nativeSeat = SC.NativeActions.seatingStatus(actor),
        sleeping = activity.sleepStarted, alarmInterrupted = state.alarmInterruptedSleep,
        cancelReason = activity.cancelRequestedReason, bedExit = activity.bedExitRecorded,
        supervision = supervisorTrace(actor),
        supervisorReservations = token and #token.reservations,
        consumed = activity.consumed,
        cleanQueued = actor.matrixCleanSquare and actor.matrixCleanWork ~= nil or nil,
        stained = actor.matrixCleanSquare and actor.matrixCleanSquare.matrixStain,
        nativeSettled = activity.nativeSettled,
        calls = actor.matrixCalls,
    }
    for key, value in pairs(extras or {}) do point[key] = value end
    return point
end

local function setSettlementProof(case, verified)
    local activity = case.activity
    activity.actionAccepted = verified
    activity.nativeCompleted = verified
    activity.nativeSettled = verified
    activity.replied = verified
    if activity.kind == "clean_base" and verified then
        M.queueCleaning(case.actor, activity, true)
        assert(SC.NativeActions.finishWork(case.actor))
    end
    if activity.kind == "craft_supply" then activity.nativeOutput = verified and "fixture_output" or nil end
    if activity.kind == "read" and activity.item and verified then
        local item, actor = activity.item, case.actor
        -- Exercise the last real non-skill chapter, which earns its speech and
        -- returns a finished loan to the reachable shelf.
        if item.getNumberOfPages and item.getAlreadyReadPages and actor.setAlreadyReadPages then
            local pages = item:getNumberOfPages()
            actor:setAlreadyReadPages(item:getFullType(), pages - 1)
            item:setAlreadyReadPages(pages - 1)
        end
    end
end

local function stagedPoll(case, phase)
    local activity, actor = case.activity, case.actor
    activity.durationMs = activity.durationMs or 3000
    local settling = phase == "committing" or phase == "verifying"
    if activity.startedAt == nil then
        activity.startedAt = case.now - (settling and activity.durationMs or 500)
    end
    if activity.actionAccepted == nil then activity.actionAccepted = true end
    if actor.visual == nil then
        -- Shape used by reading_session_fixture's simulated native result.
        actor.visual = { action = activity.kind, at = activity.startedAt, duration = activity.durationMs }
    end
    if postures[activity.kind] and phase ~= "approaching" and activity.furnitureEntered == nil then
        activity.furnitureEntered = true
    end
end

function M.lifecycle()
    for _, kind in ipairs(M.kinds) do
        for _, phase in ipairs(phases) do
            local case = fixture(kind, { purpose = "lifecycle", phase = phase })
            local actor, state = case.actor, case.state
            stagedPoll(case, phase)
            startLease(case, phase)
            local ok, reason = L.ActivityUpdate.poll(actor, state, actor.commands,
                case.runtime.snapshot, case.now, SC.GameplayUtil)
            writeRow(case, "lifecycle", kind .. "/" .. phase, observations(case, ok, reason))
        end
    end
    -- Crossing from a powered TV to an available bed is the path through the
    -- sleepInterruptible table, which is outside ActivityUpdate.poll.
    local case = fixture("tv_watch", { purpose = "sleep_interrupt", fatigue = 0.98 })
    case.activity.startedAt, case.activity.actionAccepted = case.now - 500, true
    startLease(case, "waiting")
    assert(case.activity.definition == nil, "restore seam starts with a raw activity")
    local ok, reason = D.update(case.actor, nil, case.runtime, "rest_bed")
    assert(case.activity.definition == SC.DowntimeActivities.of(case.activity),
        "update must adopt a raw active activity before handling sleep")
    writeRow(case, "lifecycle", "tv_watch/sleep_interrupt", observations(case, ok, reason))
end

function M.finish()
    for _, kind in ipairs(M.kinds) do
        for _, proof in ipairs({ "verified", "rejected" }) do
            local case = fixture(kind, { purpose = "finish", proof = proof })
            setSettlementProof(case, proof == "verified")
            startLease(case, "waiting")
            local ok, reason = L.finishActivity(case.actor, case.state, case.now)
            local observed = observations(case, ok, reason)
            if proof == "verified" and (kind == "computer_use" or kind == "tidy_camp" or kind == "window_watch") then
                assert(ok, kind .. " should finish with its exact target in reach: " .. tostring(reason))
            end
            if kind == "clean_base" and proof == "verified" then
                assert(ok and observed.stained == false and observed.material.fluid < case.activity.cleanerBefore,
                    "cleaning completion verifies the same stain and bleach receipt")
            end
            if kind == "read" and proof == "verified" then
                local finished = observed.lastDowntime and observed.lastDowntime.finishedBook
                local returned = observed.item and observed.item.inSource
                assert(ok and finished and returned, "finished reading must record its fact and return the exact loan: "
                    .. tostring(reason) .. ", fact=" .. tostring(finished) .. ", returned=" .. tostring(returned))
            end
            writeRow(case, "finish", kind .. "/" .. proof, observed)
        end
    end
end

local function cancelFor(case, trigger)
    local actor = case.actor
    if trigger == "alarm" then return D.wakeForAlarm(actor) end
    if trigger == "danger_or_order" then
        case.runtime.snapshot.immediateCount = 1
        return D.update(actor, nil, case.runtime)
    end
    if trigger == "new_order" then
        actor.commands.commandSerial = actor.commands.commandSerial + 1
        return L.ActivityUpdate.poll(actor, case.state, actor.commands,
            case.runtime.snapshot, case.now, SC.GameplayUtil)
    end
    if trigger == "standing_from_rest" then
        case.state.exitingRest = true
        return D.update(actor, nil, case.runtime, case.activity.kind)
    end
    return D.cancel(actor, trigger)
end

function M.cancelAndFail()
    for _, kind in ipairs(M.kinds) do
        for _, trigger in ipairs(cancellationReasons) do
            local case = fixture(kind, { purpose = "cancel", trigger = trigger })
            case.activity.actionAccepted = true
            case.activity.startedAt = case.now - 500
            if kind == "rest_bed" then case.activity.sleepStarted = true end
            if postures[kind] then case.activity.furnitureEntered = true end
            startLease(case, "waiting")
            local ok, reason = cancelFor(case, trigger)
            local observed = observations(case, ok, reason)
            if kind == "shower" and trigger == "new_order" then
                assert(observed.outfitRestored and not observed.wardrobeOwned,
                    "a new order restores the same garments to their original slots")
            end
            writeRow(case, "cancel", kind .. "/" .. trigger, observed)
        end
        local case = fixture(kind, { purpose = "fail" })
        startLease(case, "approaching")
        local ok, reason = L.failActivity(case.actor, case.state, "matrix_verification_failed")
        writeRow(case, "fail", kind .. "/verification", observations(case, ok, reason))
    end

    -- Finished loans have to attempt return even during a cancellation. An
    -- unfinished book deliberately stays with the reader, so it is a poor
    -- control for accidentally skipping resource release.
    local case = fixture("read", { purpose = "cancel_finished_loan" })
    local owned = assert(case.activity.item:getModData().SC_BookLoan)
    assert(case.activity.borrowedFrom and owned.finished, "fixture needs a finished book loan")
    startLease(case, "waiting")
    local ok, reason = D.cancel(case.actor, "danger_or_order")
    local observed = observations(case, ok, reason)
    writeRow(case, "cancel", "read/finished_loan", observed)

    local shower = fixture("shower", { purpose = "cancel_dressing_retry" })
    startLease(shower, "waiting")
    shower.actor.deferClothingRestore = true
    local accepted, why = D.cancel(shower.actor, "new_order")
    local blocked = observations(shower, accepted, why)
    assert(accepted == false and blocked.wardrobeOwned and not blocked.outfitRestored,
        "a refused clothing action must retain its wardrobe claim")
    writeRow(shower, "cancel", "shower/native_restore_refused", blocked)
    shower.actor.deferClothingRestore = false
    accepted, why = D.cancel(shower.actor, "new_order")
    local retried = observations(shower, accepted, why)
    assert(accepted and retried.outfitRestored and not retried.wardrobeOwned,
        "retry restores the exact outfit before releasing")
    writeRow(shower, "cancel", "shower/native_restore_retry", retried)

    -- Native refusal keeps both kinds of care under their current owner.
    for _, kind in ipairs({ "clean_base", "wash_equipment" }) do
        local pending = fixture(kind, { purpose = "cancel_native_refusal" })
        pending.activity.nativeStarted = kind == "wash_equipment"
        pending.activity.startedAt = pending.now - 500
        startLease(pending, "animating")
        local native = SC.NativeActions
        local cancelWork, ownsAction = native.cancelWork, native.ownsDowntimeAction
        local attempts = 0
        if kind == "clean_base" then
            pending.actor.deferCleanCancel = true
        else
            native.cancelWork = function()
                attempts = attempts + 1
                return false, "native work action remained queued after cancellation"
            end
            native.ownsDowntimeAction = function() return true end
        end
        local accepted, why = D.cancel(pending.actor, "danger_or_order")
        native.cancelWork, native.ownsDowntimeAction = cancelWork, ownsAction
        if kind == "clean_base" then
            for _, call in ipairs(pending.actor.matrixCalls) do
                if call.name == "clean_cancel" then attempts = attempts + 1 end
            end
        end
        assert(attempts == 1, "the selected controller must attempt native work cancellation")
        writeRow(pending, "cancel", kind .. "/native_release_refused",
            observations(pending, accepted, why, { nativeCancelAttempts = attempts }))
        if kind == "clean_base" then
            local actor, activity = pending.actor, pending.activity
            local token, work = activity.supervisorToken, actor.matrixCleanWork
            assert(accepted == false and why == "native work action remained queued after cancellation"
                and work and work.tool == activity.item and work.cleaner == activity.material
                and pending.state.active == activity and S.isCurrent(token),
                "refused cleaning cancellation must keep the exact action and supervisor")
            local leases = resourceState(pending)
            assert(leases.object == "reserved" and leases.item == "reserved" and leases.material == "reserved",
                "refused cleaning cancellation must retain the stain and both supplies")
            local busy = D.update(actor, nil, pending.runtime)
            assert(busy and actor.matrixCleanWork == work and pending.state.active == activity,
                "a regular update must wait for native cancellation")
            actor.deferCleanCancel = false
            local updated, released = D.update(actor, nil, pending.runtime)
            assert(updated == false and released == "danger_or_order"
                and actor.matrixCleanWork == nil and pending.state.active == nil and not S.isCurrent(token),
                "a regular update must release cleaning once native cancellation succeeds")
            local settled = resourceState(pending)
            assert(settled.object == "free" and settled.item == "free" and settled.material == "free"
                and U.inventoryContains(U.inventory(actor), activity.item)
                and U.inventoryContains(U.inventory(actor), activity.material),
                "cleaning releases reservations while retaining the exact carried supplies for Base Work")
        end
    end

    -- A refusal that never clears keeps the claims only for the row's limit.
    local limit = SC.DowntimeActivities.forRequest("clean_base").releaseEffects.pendingLimitMs
    assert(limit == 30000, "cleaning declares its native cancellation limit")
    local stuck = fixture("clean_base", { purpose = "cancel_native_refusal_expired" })
    stuck.activity.startedAt = stuck.now - 500
    startLease(stuck, "animating")
    stuck.actor.deferCleanCancel = true
    local nowMs, clock = U.nowMs, U.nowMs()
    U.nowMs = function() return clock end
    local token, work = stuck.activity.supervisorToken, stuck.actor.matrixCleanWork
    local refused = D.cancel(stuck.actor, "danger_or_order")
    clock = clock + limit - 1
    local waiting = D.update(stuck.actor, nil, stuck.runtime)
    local held = stuck.state.active == stuck.activity and S.isCurrent(token)
    clock = clock + 1
    local updated, released = D.update(stuck.actor, nil, stuck.runtime)
    U.nowMs = nowMs
    assert(refused == false and waiting and held,
        "cleaning stays owned while its native cancellation is inside the limit")
    assert(updated == false and released == "danger_or_order" and stuck.state.active == nil
        and not S.isCurrent(token) and stuck.actor.matrixCleanWork == work,
        "an expired refusal releases cleaning and leaves the stock action to the game")
    writeRow(stuck, "cancel", "clean_base/native_release_expired", observations(stuck, updated, released))
end

local function outfitForRow(actor)
    local result = D.showerOutfitForSave(actor)
    if not result then return nil end
    local function describe(item)
        if not item then return nil end
        return SC.GameplayUtil.call(item, "getFullType")
    end
    local out = { worn = {}, primary = describe(result.primary), secondary = describe(result.secondary) }
    for _, row in ipairs(result.worn or {}) do
        out.worn[#out.worn + 1] = { location = row.location, item = describe(row.item) }
    end
    return out
end

local function hold(case)
    local decision = {}
    local ok, reason = D.holdOwned(case.actor, nil, case.actor.commands, decision,
        case.now, case.runtime, case.runtime.snapshot, { bleedingCount = 0 })
    return observations(case, ok, reason, { decision = decision })
end

local function holdWithAssignedWork(case, jobType)
    local previousLife, previousWork = SC.BaseLife, SC.BaseWork
    SC.BaseLife = SC.GameplayUtil.copyShallow(previousLife or {})
    SC.BaseLife.jobFor = function() return { type = jobType } end
    SC.BaseWork = SC.GameplayUtil.copyShallow(previousWork or {})
    SC.BaseWork.update = function() return true, "assigned_work_advanced" end
    case.actor.commands.order = "base_duty"
    local result = hold(case)
    SC.BaseLife, SC.BaseWork = previousLife, previousWork
    return result
end

function M.holdAndSave()
    for _, kind in ipairs(M.kinds) do
        for _, phase in ipairs(phases) do
            local case = fixture(kind, { purpose = "hold", phase = phase })
            stagedPoll(case, phase)
            startLease(case, phase)
            writeRow(case, "hold", kind .. "/" .. phase, hold(case))
        end
        local worker = fixture(kind, { purpose = "hold_assigned_work" })
        stagedPoll(worker, "waiting")
        startLease(worker, "waiting")
        local jobType = kind == "clean_base" and "clean" or "sort"
        writeRow(worker, "hold", kind .. "/assigned_" .. jobType, holdWithAssignedWork(worker, jobType))

        local case = fixture(kind, { purpose = "save" })
        startLease(case, "waiting")
        local prepared, reason = D.prepareForSave(case.actor)
        local outfit = outfitForRow(case.actor)
        assert(prepared and case.state.active == case.activity, "save preparation should leave the lease intact")
        local observed = observations(case, prepared, reason, { outfit = outfit })
        if kind == "shower" then
            local saved = D.showerOutfitForSave(case.actor)
            assert(saved and #saved.worn == 2 and not observed.outfitRestored,
                "save captures two removed garments without redressing the actor")
            for _, row in ipairs(saved.worn) do
                assert(row.item == case.wardrobe[row.location], "the logical outfit retains the exact item")
            end
        end
        writeRow(case, "save", kind, observed)
    end
end
