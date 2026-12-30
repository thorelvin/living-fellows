-- SPDX-License-Identifier: MIT
-- Public rescue requests. Player consent belongs to the card, native movement
-- to Rescue. A disabled requester loses notifications, never the player's grip.
local SC = LivingFellows
local Host = SC.ApiHost
local Api = {}
SC.ApiRescue = Api

local names = { carry = "carry", help_walk = "assist", walk_with = "walkWith", set_down = "setDown" }
local reasons = {
    UI_SC_Rescue_Busy = "rescue_busy", UI_SC_Rescue_Wait = "rescue_busy",
    UI_SC_Rescue_FreeHands = "rescue_hands_full", UI_SC_Rescue_MoveCloser = "rescue_too_far",
    UI_SC_Rescue_Landing = "rescue_landing_required", UI_SC_Rescue_Destination = "rescue_target_invalid",
    UI_SC_Rescue_Rest = "rescue_tired", UI_SC_Rescue_Load = "rescue_overloaded",
    rescue_busy = "rescue_busy", rescue_target_invalid = "rescue_target_invalid",
    api_unavailable = "api_unavailable",
}

function Api.authorized(record)
    return Host.isActive(record) and not Host.disabledReason(record, "people")
end

local function valid(id)
    return type(id) == "string" and #id >= 4 and #id <= 80 and id:sub(1, 3) == "sc-"
end

local function report(record, id, action, state)
    if record and Api.authorized(record) and names[action] then
        SC.Lifecycle.publishRescueChanged(record.id, id, names[action], state)
    end
end

-- One lift may span several player-approved walks, including walks suggested
-- by a different author. Only the original requester hears about each action.
local lift, step
local function receipt(record, id, action)
    return { record = record, entry = SC.Registry.byId(id), id = id, action = action }
end

function Api.started(record, id, action)
    if action == "carry" or action == "help_walk" then
        lift, step = receipt(record, id, action), nil
    else
        step = receipt(record, id, action)
    end
    report(record, id, action, "started")
end

function Api.declined(record, id, action, reason)
    report(record, id, action, reason)
end

local function notify(r, session, state)
    if r and r.entry == session.entry and r.id == session.entry.id then
        report(r.record, r.id, r.action, state)
    end
end

local function progress(session, state)
    if state == "ready" then
        notify(lift, session, state)
    elseif state == "arrived" then
        local walk = step
        step = nil
        if walk and walk.action == "walk_with" then notify(walk, session, state) end
    else
        local original, last = lift, step
        lift, step = nil, nil
        if last then
            notify(last, session, last.action == "set_down" and state or "interrupted")
        end
        notify(original, session, state)
    end
end

local function clear(actor)
    if not actor then lift, step = nil, nil end
end

function Api.bind()
    clear()
    SC.RescueOffers.bind({ authorized = Api.authorized, declined = Api.declined, name = Host.addonName })
    SC.Rescue.bindOffers({
        authorized = Api.authorized, started = Api.started, declined = Api.declined,
        progress = progress, clear = clear,
    })
end

Host.onDisable("people", function(record)
    if lift and lift.record == record then lift = nil end
    if step and step.record == record then step = nil end
    SC.RescueOffers.cancel(record)
end)

local function snapshot(id)
    local entry, player = SC.Registry.byId(id), getSpecificPlayer(0)
    local actor = entry and entry.actor
    local rescue = SC.Rescue
    if not player or player:isDead() or not actor or actor == player
        or not SC.Registry.isActive(actor, id) or actor:isDead() or not rescue.fullRecruit(entry) then return end
    local state = rescue.status(actor, player)
    local carry = rescue.offerCandidate(actor, player, "carry") == true
    local assist = rescue.offerCandidate(actor, player, "help_walk") == true
    if not state and not carry and not assist then return end
    return { state = state or "available", canCarry = carry, canAssist = assist,
        canSetDown = rescue.offerCandidate(actor, player, "set_down") == true }
end

function Api.rescueStatus(record, id)
    if not Api.authorized(record) then return nil, "api_unavailable" end
    if valid(id) then
        local ok, data = pcall(snapshot, id)
        if ok and data then return data end
    end
    return nil, "rescue_unavailable"
end

function Api.offer(record, id, action, target)
    if not Api.authorized(record) then return false, "api_unavailable" end
    if not valid(id) then return false, "rescue_unavailable" end
    local accepted, reason = SC.RescueOffers.request(record, id, action, target)
    if accepted then return true end
    return false, reasons[reason] or "rescue_unavailable"
end

return Api
