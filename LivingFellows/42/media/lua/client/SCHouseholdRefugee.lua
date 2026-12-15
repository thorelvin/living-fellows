-- SPDX-License-Identifier: MIT

-- A household that came to the camp for shelter waits there until the player
-- asks someone to join. Nobody waits forever: three days after arriving, or
-- as soon as the player sends them away, a refugee says goodbye and walks
-- off, freeing their place under the companion limit. A refugee out of the
-- player's sight and more than 18 meters away, or whose area is no longer
-- loaded, is retired for good.

local SC = LivingFellows
if not SC.Lifecycle and type(require) == "function" then pcall(require, "SCLifecycle") end
local Refugee = {}
SC.HouseholdRefugee = Refugee

local STAY_HOURS = 72
local LEAVE_DISTANCE = 18
local memos = setmetatable({}, { __mode = "k" })

local function U() return SC.GameplayUtil end

function Refugee.currentHour()
    if type(getGameTime) ~= "function" then return nil end
    local hour, called = U().call(getGameTime(), "getWorldAgeHours")
    if called and type(hour) == "number" and hour >= 0 and hour < math.huge then return hour end
end

function Refugee.arrivalLeaveHour()
    local hour = Refugee.currentHour()
    return hour and hour + STAY_HOURS or nil
end

-- True for a refugee, by command state or registry record, whose time at
-- camp is up.
function Refugee.isLeaving(state)
    if type(state) ~= "table" or state.householdRefugee ~= true or state.recruited == true
        or type(state.refugeeLeaveHour) ~= "number" then return false end
    local hour = Refugee.currentHour()
    return hour ~= nil and hour >= state.refugeeLeaveHour
end

local function memoFor(actor)
    local memo = memos[actor]
    if not memo then
        memo = {}
        memos[actor] = memo
    end
    return memo
end

-- Retire the actor. Native cleanup may finish later; then the same owner
-- retries, as a released prisoner's departure does.
function Refugee.finishDeparture(record)
    local actor = record and record.actor
    if not actor or record.recruited == true or record.factionId ~= nil or record.householdRefugee ~= true
        or SC.Registry.byId(record.id) ~= record or not SC.Actor or not SC.Actor.remove then
        return false, "household_refugee_departure_stale"
    end
    record.runtime = record.runtime or {}
    local runtime = record.runtime
    if runtime.refugeeDepartureActor ~= actor then
        if runtime.inactive == true or not Refugee.isLeaving(record) then
            return false, "household_refugee_departure_stale"
        end
        local now = U().nowMs()
        if now < (runtime.refugeeDepartureRetryAt or 0) then return false, "household_refugee_departure_waiting" end
        runtime.refugeeDepartureRetryAt = now + 1000
        if SC.Persistence and SC.Persistence.captureRecord then
            local snapshot = SC.Persistence.captureRecord(record)
            if snapshot then runtime.lastStableSnapshot = snapshot end
        end
        runtime.refugeeDepartureActor = actor
    elseif runtime.inactive ~= true or runtime.removalPending ~= true then
        return false, "household_refugee_departure_stale"
    end
    local removed, reason = SC.Actor.remove(actor)
    if removed or runtime.inactive ~= true or runtime.removalPending ~= true then
        runtime.refugeeDepartureActor = nil
    end
    return removed, reason
end

function Refugee.update(actor, player, state)
    local memo = memoFor(actor)
    if state.refugeeLeaveHour == nil then
        -- A refugee from an older save has no leaving hour yet. They get
        -- three days from now.
        local now = U().nowMs()
        local hour = Refugee.arrivalLeaveHour()
        if hour and now >= (memo.stampRetryAt or 0) and SC.Commands and SC.Commands.setRefugeeLeaveHour then
            memo.stampRetryAt = now + 5000
            SC.Commands.setRefugeeLeaveHour(actor, hour)
        end
    end
    if not Refugee.isLeaving(state) then
        U().stop(actor)
        return true, "household_waiting_at_camp"
    end
    if not memo.farewell then
        memo.farewell = true
        if SC.Dialogue and type(SC.Dialogue.say) == "function" then
            SC.Dialogue.say(actor, "faction.household.refugee_leaving", nil, nil,
                { fallback = "Thank you for the roof. We'll manage from here." })
        else
            U().say(actor, "Thank you for the roof. We'll manage from here.")
        end
    end
    if player and U().distance(actor, player) > LEAVE_DISTANCE and not U().canSee(player, actor) then
        local record = SC.Registry.byId(U().idOf(actor))
        if record and record.actor == actor then return Refugee.finishDeparture(record) end
    end
    if not SC.BanditCaptivity or not SC.BanditCaptivity.walkAway then
        return false, "household_refugee_departure_unavailable"
    end
    return SC.BanditCaptivity.walkAway(actor, player, "household_refugee_leave")
end

if SC.Lifecycle then
    SC.Lifecycle.on("household-refugee-departure", "refugee", function(record)
        return Refugee.finishDeparture(record)
    end)
end

return Refugee
