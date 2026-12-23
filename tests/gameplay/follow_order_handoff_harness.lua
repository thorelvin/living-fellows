-- SPDX-License-Identifier: MIT
-- Real Commands + BaseWork cancellation: Follow variants must use the same
-- resident/job/navigation handoff before their options or convoy take effect.
local SC, checks = LivingFellows, 0
local C, W = SC.Commands, SC.BaseWork
local actors, records, residents, jobs, routes = {}, {}, {}, {}, {}
local base = { id = "follow-camp", core = { x = 0, y = 0, z = 0 }, zones = {}, jobs = {},
    settings = { routines = false } }
local current, activated, convoyReleased, invalidated, dutyReleased = 10000, 0, 0, 0, 0
local refused, snapshotsAtCancel = nil, {}
local function check(value, message)
    checks = checks + 1
    assert(value, "follow order handoff check " .. checks .. ": " .. message)
end
local function shallow(value)
    local result = {}
    for key, item in pairs(value or {}) do result[key] = item end
    return result
end
local function square(x, y, z) return { x = x, y = y, z = z or 0 } end
SC.GameplayUtil = {
    nowMs = function() return current end,
    config = SC.Config.get,
    idOf = function(value) return value.id end,
    isDead = function() return false end,
    isValidActor = function(value) return value ~= nil end,
    modData = function(value) return value:getModData() end,
    position = function(value) return value.x, value.y, value.z or 0 end,
    gridSquare = square,
    squareOf = function(value) return square(value.x, value.y, value.z) end,
    loadedSquare = function(value) return value end,
    characterStatValue = function() return 0 end,
    distance = function(a, b) return math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2) end,
    resolveActor = function(id) return records[id] and records[id].actor, records[id] end,
    registryLiving = function() return actors end,
    copyShallow = shallow,
    call = function(value, method, ...)
        if value and type(value[method]) == "function" then return value[method](value, ...), true end
        return nil, false
    end,
    safeSubsystem = function(_, _, callback, ...)
        local okay, first, second, third = pcall(callback, ...)
        return okay, first, second, third
    end,
}
SC.Registry = { byId = function(id) return records[id] end }
SC.BaseLife = {
    active = function() return base end,
    resident = function(id) return residents[id] end,
    snapshotResident = function(id) return { present = residents[id] ~= nil, value = shallow(residents[id]) } end,
    restoreResident = function(id, value) residents[id] = value.present and shallow(value.value) or nil return true end,
    setDuty = function(id, enabled)
        local resident, job = residents[id], jobs[id]
        resident.duty = enabled == true
        if not enabled then
            dutyReleased = dutyReleased + 1
            jobs[id] = nil
            -- A restored job can still own borrowed stock before BaseWork's
            -- first update. In this case the resident release owns settlement.
            if job and job.type == "stack_logs" then
                return true, resident, "base_cargo_retained"
            end
        end
        return true, resident
    end,
    jobFor = function(id) return jobs[id] end,
    job = function(id)
        for _, job in pairs(jobs) do if job.id == id then return job end end
    end,
    touchJob = function(_, id, state) jobs[id].state = state return true end,
    releaseJob = function(_, id) jobs[id] = nil return true end,
    zoneCenter = function(kind) return kind == "guard" and square(10, 0, 0) or nil end,
    isInside = function() return true end,
    guardStatus = function() return true end,
    outdoorNightRestricted = function() return false end,
    restriction = function() return nil end,
    claimJob = function(id) return jobs[id] end,
}
SC.Navigation = {
    standingSquareClear = function() return true end,
    peek = function(actor) return routes[actor] end,
    request = function(actor, target, _, intent)
        routes[actor] = { goalSquare = target, goalAction = intent.action }
        return true, "path_searching"
    end,
    cancel = function(actor) routes[actor] = nil return true end,
}
SC.FloorSort = { cancelActor = function(actor)
    local state = C.peek(actor)
    snapshotsAtCancel[#snapshotsAtCancel + 1] = { mode = state.moveMode, car = state.followCarSqlId,
        scavenge = state.scavenge, ride = state.rideWithPlayer, order = state.order }
    return actor ~= refused, actor == refused and "exact_stock_return_pending" or nil
end }
SC.Convoy = {
    preflight = function(_, vehicle) return vehicle and vehicle.sqlId or nil, "car_unavailable" end,
    activate = function(actor)
        local state = C.peek(actor)
        check(state.order == "follow" and residents[actor.id].duty == false
            and jobs[actor.id] == nil and routes[actor] == nil,
            "convoy activates only after real base work, duty and old route release")
        check(actor.data.SC_FollowCarSqlId == state.followCarSqlId
            and actor.data.SC_RideWithPlayer == true,
            "convoy activation observes committed follow-car options")
        activated = activated + 1
    end,
    release = function() convoyReleased = convoyReleased + 1 end,
}
SC.Vehicle = { invalidateManifests = function() invalidated = invalidated + 1 end }
SC.Downtime = { cancel = function() return true end }
local serial = 0
local function onDuty(role, withOldCar)
    serial, current = serial + 1, current + 10000
    local actor = { id = "follow-" .. role .. ":" .. serial, x = 12, y = 0, z = 0,
        data = { SC_Recruited = true, SC_Order = "base_duty", SC_MoveMode = "walk",
            SC_MoveModeVersion = 2, SC_Scavenge = false, SC_RideWithPlayer = false,
            SC_AnchorX = 0, SC_AnchorY = 0, SC_AnchorZ = 0, SC_CommandSerial = 10,
            SC_Group = "Alpha", SC_FollowCarSqlId = withOldCar and 123 or nil } }
    function actor:getModData() return self.proxy or self.data end
    actors[#actors + 1] = actor
    records[actor.id] = { actor = actor, id = actor.id, recruited = true, state = {} }
    residents[actor.id] = { baseId = base.id, role = role, duty = true }
    check(C.peek(actor).order == "base_duty", "fixture starts on actual base duty")
    return actor
end
local function guard(withOldCar)
    local actor = onDuty("guard", withOldCar)
    check(W.update(actor, nil, {}) == true and routes[actor]
        and routes[actor].goalAction == "base_guard_patrol", "fixture owns real pending guard patrol")
    jobs[actor.id] = { id = "job:" .. serial, reservedBy = actor.id, state = "reserved" }
    return actor
end
local car = { sqlId = 456 }

for _, warmed in ipairs({ true, false }) do
    local actor = onDuty("generalist")
    local job = { id = "job:" .. serial, type = "stack_logs", reservedBy = actor.id,
        assignedId = actor.id, state = "active", target = { x = actor.x, y = actor.y, z = actor.z } }
    jobs[actor.id] = job
    local yard, cancelled = SC.LogYard, 0
    SC.LogYard = {
        update = function(worker, state, activeJob)
            check(worker == actor and state.jobId == job.id and activeJob == job,
                "BaseWork owns the active stacking receipt")
            return true, "destination_full"
        end,
        cancel = function(worker, activeJob, reason)
            check(worker == actor and activeJob == job, "only the active worker's stack is released")
            cancelled = cancelled + 1
            if reason ~= "left_base_duty" then return false, "destination_full" end
            activeJob.assignedId = nil
            return true, "base_cargo_retained"
        end,
    }
    if warmed then
        local handled, reason = W.update(actor, nil, {})
        check(handled and reason == "destination_full", "warm worker is blocked on its stack")
    end
    local accepted, reason = C.issue(actor.id, "follow", nil, nil)
    local path = warmed and "warm work handoff" or "restored job handoff"
    check(accepted and not C.pendingBaseOrder(actor) and C.peek(actor).order == "follow"
        and actor.data.SC_Order == "follow" and residents[actor.id].duty == false
        and jobs[actor.id] == nil and cancelled == (warmed and 1 or 0),
        path .. " applies Follow immediately and releases base duty and the job")
    check(reason == "base_order_cargo_retained", path .. " reports the retained supplies")
    check(C.peek(actor).commandSerial == 11 and actor.data.SC_CommandSerial == 11,
        path .. " records exactly one player command")
    SC.LogYard = yard
end

for _, variant in ipairs({ "cautious_follow", "assign_follow_car", "follow" }) do
    local actor = guard(true)
    local countBefore = activated
    local accepted, reason = C.issue(actor.id, variant, { vehicle = car }, nil)
    local state = C.peek(actor)
    check(accepted and state.order == "follow" and residents[actor.id].duty == false,
        variant .. " releases base duty through ordinary Follow transition: " .. tostring(reason))
    check(jobs[actor.id] == nil and routes[actor] == nil,
        variant .. " releases the old reserved job and pending guard route")
    check(state.commandSerial == 11 and actor.data.SC_CommandSerial == 11,
        variant .. " records exactly one player command, including old convoy cleanup")
    check(state.anchor == nil and actor.data.SC_AnchorX == nil,
        variant .. " clears the guard anchor in runtime and stable storage")
    local persisted = records[actor.id].state.order
    if variant == "cautious_follow" then
        check(state.moveMode == "sneak" and state.moveModeVersion == 2 and state.scavenge == true
            and actor.data.SC_MoveMode == "sneak" and actor.data.SC_Scavenge == true
            and persisted.movementMode == "sneak" and persisted.scavenge == true,
            "cautious Follow persists its complete policy in the accepted command")
        check(state.followCarSqlId == nil and actor.data.SC_FollowCarSqlId == nil,
            "cautious Follow clears the previous convoy target")
    elseif variant == "assign_follow_car" then
        check(state.followCarSqlId == 456 and state.rideWithPlayer == true
            and persisted.followCarSqlId == 456 and persisted.rideWithPlayer == true,
            "car Follow persists its selected car and boarding policy")
    else
        check(state.moveMode == "walk" and state.scavenge == false,
            "ordinary Follow keeps its prior movement and scavenging policies")
    end
    check(activated == countBefore + (variant == "assign_follow_car" and 1 or 0),
        "only accepted car Follow activates a convoy")
end

do
    local actor = guard(false)
    local countBefore, releaseBefore = activated, dutyReleased
    local accepted, reason = C.issue(actor.id, "assign_follow_car", {}, nil)
    check(not accepted and reason == "car_unavailable" and activated == countBefore
        and dutyReleased == releaseBefore and C.peek(actor).order == "base_duty"
        and residents[actor.id].duty and jobs[actor.id] and routes[actor],
        "rejected vehicle preflight cannot disturb the old base guard owner")
end

for _, variant in ipairs({ "follow", "cautious_follow", "assign_follow_car" }) do
    local actor = guard(true)
    refused = actor
    local countBefore, releaseBefore, invalidateBefore = activated, convoyReleased, invalidated
    local accepted, reason = C.issue(actor.id, variant, { vehicle = car }, nil)
    local state = C.peek(actor)
    check(accepted and reason == "base_order_pending" and C.pendingBaseOrder(actor)
        and state.order == "base_duty" and residents[actor.id].duty == true,
        variant .. " queues a bounded hand-back without prematurely releasing duty")
    check(state.moveMode == "walk" and state.scavenge == false
        and state.rideWithPlayer == false and state.followCarSqlId == 123
        and state.commandSerial == 10 and state.anchor.x == 0,
        variant .. " retains all original command options and serial on refusal")
    check(actor.data.SC_Order == "base_duty" and actor.data.SC_MoveMode == "walk"
        and actor.data.SC_Scavenge == false and actor.data.SC_RideWithPlayer == false
        and actor.data.SC_FollowCarSqlId == 123 and actor.data.SC_CommandSerial == 10,
        variant .. " refusal leaves stable options untouched")
    local atCancel = snapshotsAtCancel[#snapshotsAtCancel]
    check(atCancel.mode == "walk" and atCancel.car == 123 and atCancel.ride == false
        and atCancel.scavenge == false and atCancel.order == "base_duty",
        "old work cancellation sees original options before variant updates")
    check(jobs[actor.id] ~= nil and routes[actor] ~= nil and activated == countBefore
        and convoyReleased == releaseBefore and invalidated == invalidateBefore,
        variant .. " refusal neither releases ownership nor activates/invalidate convoy")
    refused = nil
    current = current + 500
    check(C.updatePendingOrder(actor, nil, current) == true
        and not C.pendingBaseOrder(actor) and C.peek(actor).order == "follow"
        and residents[actor.id].duty == false and jobs[actor.id] == nil,
        variant .. " applies automatically once the exact work owner releases")
    check(C.peek(actor).commandSerial == 11,
        "the deferred transition records one command, not an order on every retry")
end

-- An add-on order refused because duty cannot stop yet drops its queued retry.
do
    local actor = guard(false)
    refused = actor
    check(C.issue(actor.id, "follow", nil, nil) and C.pendingBaseOrder(actor), "the add-on's order queued")
    C.dropPendingOrder(actor, "stay")
    check(C.pendingBaseOrder(actor), "dropping another command keeps the queued order")
    C.dropPendingOrder(actor, "follow")
    refused = nil
    current = current + 500
    check(not C.pendingBaseOrder(actor) and C.updatePendingOrder(actor, nil, current) == false
        and C.peek(actor).order == "base_duty" and residents[actor.id].duty == true,
        "a dropped order never lands later, even once duty could stop")
end

do
    local actor = guard(false)
    refused = actor
    check(C.issue(actor.id, "follow", nil, nil) and C.pendingBaseOrder(actor), "blocked order queues")
    local pending, command, blocker = C.pendingBaseOrder(actor)
    check(pending and command == "follow" and blocker == "exact_stock_return_pending",
        "a support snapshot can distinguish the pending order from its hand-back blocker")
    local route = routes[actor]
    check(W.update(actor, nil, {}) == true and routes[actor] == route,
        "hand-back does not start another base job or guard route")
    current = current + 21000
    local okay, why = C.updatePendingOrder(actor, nil, current)
    check(not okay and why == "exact_stock_return_pending" and not C.pendingBaseOrder(actor)
        and C.peek(actor).order == "base_duty" and jobs[actor.id] ~= nil,
        "a hand-back still blocked at the deadline keeps its receipt and reports the real reason")
    refused = nil
    check(C.issue(actor.id, "follow", nil, nil) and C.peek(actor).order == "follow",
        "manual retry remains available after timeout")
end

do
    local actor = guard(false)
    local watch = SC.BaseWatch
    SC.BaseWatch = { isLeaderId = function(id) return id == actor.id end }
    local okay, why = C.issue(actor.id, "follow", nil, nil)
    check(not okay and why == "base_watch_leader_on_duty" and not C.pendingBaseOrder(actor)
        and jobs[actor.id] ~= nil and residents[actor.id].duty,
        "watch ownership is an immediate refusal and cancels no work")
    SC.BaseWatch = watch
end

do
    local actor = guard(false)
    refused = actor
    check(C.issue(actor.id, "follow", nil, nil), "first Follow waits for hand-back")
    current = current + 19000
    check(C.issue(actor.id, "follow", nil, nil), "repeated Follow keeps the same request")
    current = current + 1001
    check(not C.updatePendingOrder(actor, nil, current) and not C.pendingBaseOrder(actor),
        "repeated clicks cannot silently renew the original twenty-second window")
    check(C.issue(actor.id, "follow", nil, nil) and C.pendingBaseOrder(actor),
        "manual retry starts a fresh bounded request after timeout")
    C.reset(actor)
    refused = nil
    check(not C.pendingBaseOrder(actor) and not C.updatePendingOrder(actor, nil, current + 500)
        and C.peek(actor).order == "base_duty" and residents[actor.id].duty,
        "reset or reload cannot replay a transient queued command")
end

do
    local actor = guard(false)
    refused = actor
    check(C.issue(actor.id, "follow", nil, nil), "Follow can queue before a newer order")
    refused = nil
    check(C.issue(actor.id, "stay", nil, nil) and not C.pendingBaseOrder(actor),
        "an accepted newer order immediately removes queued Follow")
    C.updatePendingOrder(actor, nil, current + 21000)
    check(C.peek(actor).order == "base_duty" and C.peek(actor).commandSerial == 11,
        "expired Follow cannot override Stay's existing join-base behaviour")
end

do
    local actor = guard(false)
    refused = actor
    check(C.issue(actor.id, "follow", nil, nil) and C.pendingBaseOrder(actor),
        "Follow queues while the camp hand-back is blocked")
    local accepts, cancelled = false, false
    SC.VehicleHotwire = {
        request = function() return accepts, accepts and "hotwire_ordered" or "hotwire_skill_required" end,
        cancel = function() cancelled = true end,
    }
    local okay, why = C.issue(actor.id, "hotwire_vehicle", { vehicle = car }, nil)
    check(not okay and why == "hotwire_skill_required" and C.pendingBaseOrder(actor),
        "refused hotwire keeps the earlier Follow request")
    accepts = true
    okay, why = C.issue(actor.id, "hotwire_vehicle", { vehicle = car }, nil)
    refused = nil
    check(okay and why == "hotwire_ordered" and not C.pendingBaseOrder(actor),
        "accepted hotwire supersedes the queued Follow")
    check(not C.updatePendingOrder(actor, nil, current + 500)
        and not cancelled and C.peek(actor).order == "base_duty"
        and residents[actor.id].duty and jobs[actor.id] ~= nil,
        "older Follow cannot cancel hotwire when the camp hand-back becomes available")
    SC.VehicleHotwire = nil
end

-- Neither special variant is groupable today. Preserve that boundary and
-- verify ordinary group Follow still stages every command before release.
local first, second = guard(false), guard(false)
C.peek(first).group, C.peek(second).group = "Staging", "Staging"
local savedGuidance,guidedOrders=SC.Guidance,0
SC.Guidance={report=function(event) if event=="ordered" then guidedOrders=guidedOrders+1 end end}
local releasedBefore = dutyReleased
second.proxy = setmetatable({}, { __index = second.data,
    __newindex = function() error("injected stable write failure") end })
local accepted, reason = C.issue(first.id, "follow", { scope = "group", group = "Staging" }, nil)
second.proxy = nil
check(not accepted and reason == "group_rollback:persistence_failed"
    and C.peek(first).order == "base_duty" and C.peek(second).order == "base_duty"
    and dutyReleased == releasedBefore and residents[first.id].duty and residents[second.id].duty
    and routes[first] and routes[second] and guidedOrders==0,
    "failed group persistence releases no real duty, job, guard route or guidance milestone")
check(C.issue(first.id, "follow", { scope = "group", group = "Staging" }, nil)
    and C.peek(first).order == "follow" and C.peek(second).order == "follow"
    and residents[first.id].duty == false and residents[second.id].duty == false
    and routes[first] == nil and routes[second] == nil and guidedOrders==1,
    "ordinary group Follow commits all commands, releases both old base owners and counts one accepted order")
local countBefore = activated
check(C.issue(first.id, "cautious_follow", { scope = "group", group = "Staging" }, nil) == false
    and C.issue(first.id, "assign_follow_car", { scope = "group", group = "Staging", vehicle = car }, nil) == false
    and activated == countBefore, "special variants preserve existing non-groupable staging boundary")
SC.Guidance=savedGuidance

-- Collect refusal cases before failing so one reverted-source run can show
-- which assertions depend on reporting rather than merely restoring.
local rollbackFailures = {}
local function rollbackCheck(value, message)
    checks = checks + 1
    if not value then rollbackFailures[#rollbackFailures + 1] = message end
end

local function rollbackPair(group)
    local first, second = onDuty("generalist"), onDuty("generalist")
    if first.id > second.id then first, second = second, first end
    C.peek(first).group, C.peek(second).group = group, group
    return first, second, { scope = "group", group = group }
end

for _, scenario in ipairs({
    { phase = "resident", failure = "throw", cause = "resident_assignment_failed" },
    { phase = "resident", failure = "false", cause = "resident_assignment_failed" },
    { phase = "resident", failure = "nil", cause = "resident_assignment_failed" },
    { phase = "cancel", failure = "false", cause = "base_work_cancel_failed" },
    { phase = "persistence", failure = "missing", cause = "persistence_failed" },
}) do
    local name = scenario.phase .. "/" .. scenario.failure
    local first, second, payload = rollbackPair(name)
    local restore, duty, cancel = SC.BaseLife.restoreResident, SC.BaseLife.setDuty, W.cancel
    local restored = {}
    SC.BaseLife.restoreResident = function(id, snapshot)
        restored[#restored + 1] = id
        if id == first.id then
            if scenario.failure == "throw" then error("injected restore exception") end
            if scenario.failure == "nil" then return nil end
            return false, "injected"
        end
        return restore(id, snapshot)
    end
    if scenario.phase == "resident" then
        SC.BaseLife.setDuty = function(id, enabled)
            if id == second.id then return false, "injected resident refusal" end
            return duty(id, enabled)
        end
    elseif scenario.phase == "cancel" then
        W.cancel = function(actor, why)
            if actor == second then return false, "injected cancellation refusal" end
            return cancel(actor, why)
        end
    else
        second.proxy = setmetatable({}, { __index = second.data, __newindex = function()
            SC.BaseLife.restoreResident = nil
            error("injected persistence failure")
        end })
    end

    local okay, reason, results = C.issue(first.id, "follow", payload, nil)
    second.proxy = nil
    SC.BaseLife.restoreResident, SC.BaseLife.setDuty, W.cancel = restore, duty, cancel
    local a, b = (results or {})[1] or {}, (results or {})[2] or {}
    rollbackCheck(not okay and reason == "group_rollback_incomplete:" .. scenario.cause,
        name .. " reports the incomplete rollback")
    rollbackCheck(a.id == first.id and a.rollbackIncomplete == true
        and type(a.rollbackReason) == "string"
        and string.find(a.rollbackReason, ({
            throw = "injected restore exception",
            ["false"] = "injected",
            ["nil"] = "resident_restore_failed",
            missing = "resident_restore_unavailable",
        })[scenario.failure], 1, true),
        name .. " reports the first member's restoration failure")
    check(b.id == second.id and b.ok == false and b.reason ~= nil
        and (scenario.phase == "persistence" or string.find(b.reason, "injected", 1, true)),
        name .. " preserves the failed command member and reason")
    check(C.peek(first).order == "base_duty" and C.peek(second).order == "base_duty"
        and first.data.SC_Order == "base_duty" and second.data.SC_Order == "base_duty"
        and first.data.SC_CommandSerial == 10 and second.data.SC_CommandSerial == 10,
        name .. " restores both in-memory and stable orders")
    if scenario.failure ~= "missing" then
        -- This continuation assertion passes even on the original source.
        check(#restored == 2 and restored[1] == first.id and restored[2] == second.id
            and residents[second.id].duty == true,
            name .. " still restores the later member")
        rollbackCheck(not b.rollbackIncomplete, name .. " does not flag a successful restore")
    else
        rollbackCheck(b.rollbackIncomplete == true and b.rollbackReason == "resident_restore_unavailable",
            name .. " reports both unavailable restores")
    end
end

for _, command in ipairs({ "follow", "stay" }) do
    local first, second, payload = rollbackPair("MissingRestore" .. command)
    local releasedBefore, restore, assignment = dutyReleased, SC.BaseLife.restoreResident,
        SC.BaseLife.applyResidentAssignment
    local assignments = 0
    SC.BaseLife.applyResidentAssignment = function()
        assignments = assignments + 1
        return false, "injected unexpected assignment"
    end
    SC.BaseLife.restoreResident = nil
    local okay, reason = C.issue(first.id, command, payload, nil)
    SC.BaseLife.restoreResident, SC.BaseLife.applyResidentAssignment = restore, assignment
    rollbackCheck(not okay and reason == "group_prevalidation:resident_restore_unavailable"
        and assignments == 0 and dutyReleased == releasedBefore
        and first.data.SC_CommandSerial == 10 and second.data.SC_CommandSerial == 10
        and residents[first.id].duty and residents[second.id].duty,
        command .. " needs a resident restorer before making changes")
end

for _, role in ipairs({ "chef", "generalist" }) do
    for _, failure in ipairs({ "throw", "false" }) do
        local actor = onDuty(role)
        local restore, duty, cancel = SC.BaseLife.restoreResident, SC.BaseLife.setDuty, W.cancel
        local cause = role == "chef" and "injected_work_cancel" or "injected_duty_release"
        SC.BaseLife.restoreResident = function()
            if failure == "throw" then error("injected single restore exception") end
            return false, "injected single restore refusal"
        end
        if role == "chef" then
            W.cancel = function() return false, cause end
        else
            SC.BaseLife.setDuty = function(id, enabled)
                duty(id, enabled)
                return false, cause
            end
        end
        local called, okay, why = pcall(C.issue, actor.id, "follow", nil, nil)
        SC.BaseLife.restoreResident, SC.BaseLife.setDuty, W.cancel = restore, duty, cancel
        rollbackCheck(called and not okay and why == "base_duty_rollback_incomplete:" .. cause
            and not C.pendingBaseOrder(actor),
            role .. "/" .. failure .. " reports without throwing or queuing another order")
        check(C.peek(actor).order == "base_duty" and actor.data.SC_Order == "base_duty",
            role .. "/" .. failure .. " restores the stable command")
    end
end

do
    local actor = onDuty("chef")
    local restore, cancel = SC.BaseLife.restoreResident, W.cancel
    W.cancel = function() return false, "injected_cancel" end
    check(C.issue(actor.id, "follow", nil, nil) and C.pendingBaseOrder(actor),
        "a complete rollback retains the normal hand-back retry")
    SC.BaseLife.restoreResident = function() return false, "injected restore" end
    local okay, reason = C.updatePendingOrder(actor, nil, current + 501)
    SC.BaseLife.restoreResident, W.cancel = restore, cancel
    rollbackCheck(not okay and reason == "base_duty_rollback_incomplete:injected_cancel"
        and not C.pendingBaseOrder(actor), "a queued order stops after an incomplete rollback")
end

for _, code in ipairs({ "group_rollback_incomplete", "base_duty_rollback_incomplete" }) do
    local feedback = SC.ActionFeedback.reason(code .. ":injected")
    rollbackCheck(feedback.known and feedback.kind == code and feedback.nextStep == "Check the camp roster.",
        code .. " has player-facing roster advice")
end
assert(#rollbackFailures == 0, table.concat(rollbackFailures, "\n"))

-- The real trial return replaces Commands' state table. Convoy cleanup must
-- persist that new faction state, never the handler's old recruited snapshot.
do
    local actor = guard(false)
    check(C.issue(actor.id, "follow", nil, nil), "trial fixture leaves its old guard duty")
    local oldState = C.peek(actor)
    oldState.followCarSqlId = 123
    check(C.persist(actor), "trial fixture persists a selected convoy before return")
    local beforeSerial, beforeRelease = oldState.commandSerial, convoyReleased
    SC.FactionRecruitment = {
        originForActor = function(id)
            if id == actor.id then return { status = "trial", factionId = "household:1" } end
        end,
        returnNow = function(id)
            return C.returnFactionTrial(actor, { factionId = id, factionRole = "guard" })
        end,
    }
    local accepted, reason = C.issue(actor.id, "dismiss", nil, nil)
    local state, saved = C.peek(actor), records[actor.id].state
    check(accepted and reason == "returned_to_household" and state ~= oldState
        and state.recruited == false and state.factionId == "household:1"
        and state.factionRole == "guard" and state.order == "faction_duty",
        "dismiss executes the real detached faction-trial return")
    check(actor.data.SC_Recruited == false and actor.data.SC_FactionId == state.factionId
        and actor.data.SC_FactionRole == state.factionRole and actor.data.SC_Order == "faction_duty"
        and saved.order.current == "faction_duty" and records[actor.id].recruited == false,
        "convoy cleanup cannot overwrite accepted faction membership with the old trial state")
    check(state.commandSerial == beforeSerial + 1
        and actor.data.SC_CommandSerial == state.commandSerial
        and state.followCarSqlId == nil and actor.data.SC_FollowCarSqlId == nil
        and saved.order.followCarSqlId == nil and convoyReleased == beforeRelease + 1,
        "trial return preserves its one new serial while clearing the previous convoy")
end
do
    local actor = onDuty("generalist")
    check(C.issue(actor.id, "follow", nil, nil), "camp arrival fixture has an old Follow")
    local acceptedAtLaunch = C.peek(actor).commandSerial
    check(C.stayAtExpeditionCamp(actor, acceptedAtLaunch), "camp arrival stages a real Stay")
    local order = C.peek(actor)
    check(order.order == "stay" and order.anchor.x == actor.x and actor.data.SC_Order == "stay"
        and actor.data.SC_AnchorX == actor.x and order.commandSerial == acceptedAtLaunch
        and actor.data.SC_CommandSerial == acceptedAtLaunch,
        "camp Stay persists its actual anchor without changing delivery authorization")
    check(C.issue(actor.id, "follow", nil, nil), "a real Follow works after camp handoff")
    local handled, reason = C.stayAtExpeditionCamp(actor, acceptedAtLaunch)
    check(handled and reason == "new_player_order" and order.order == "follow"
        and order.commandSerial == acceptedAtLaunch + 1,
        "the same camp receipt cannot overwrite a newer Follow")
end

SC_TEST_REPORT = "FOLLOW_ORDER_HANDOFF_PASS checks=" .. checks
