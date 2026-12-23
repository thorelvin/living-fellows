-- SPDX-License-Identifier: MIT
-- Add-on control of a companion through LF's own entry points: built-in
-- orders, stock emotes and supervised moves. A move is a normal move_to
-- command; this module only watches the accepted command until it arrives,
-- is replaced or gives up. Handles last one session and are never saved.

local SC = LivingFellows
local Control = {}
SC.CompanionControl = Control

local BUILT_IN_ORDERS = { follow = true, stay = true, guard = true, regroup = true }
-- A move replaces these as a player's Move Here does. Anything else is a
-- player's own task or another add-on's order.
local REPLACEABLE = {
    follow = true, cautious_follow = true, stay = true, guard = true, regroup = true, base_duty = true,
}
local OUTCOMES = { arrived = true, interrupted = true, failed = true }
local ACTIVE_LIMIT, HISTORY_PER_OWNER = 32, 32
local TIME_BASE_MS, TIME_PER_METER_MS, TIME_MAX_MS = 30000, 1500, 300000
local targetRules = {
    target = "must be a plain table with whole-number x, y and z",
    ["target.x"] = "must be a whole map coordinate",
    ["target.y"] = "must be a whole map coordinate",
    ["target.z"] = "must be a whole map level from -32 to 31",
}

local active, byActor, byHandle = {}, setmetatable({}, { __mode = "k" }), {}
local journals = {}
local prefix, serial = nil, 0

local function U() return SC.GameplayUtil end

local function whole(value, lower, upper)
    return type(value) == "number" and value == value and value >= lower and value <= upper and value % 1 == 0
end

local function localPlayer()
    if type(getSpecificPlayer) ~= "function" then return nil end
    local okay, player = pcall(getSpecificPlayer, 0)
    if okay then return player end
end

local function unavailable(id)
    return SC.Vehicle and SC.Vehicle.contains and SC.Vehicle.contains(id)
        or SC.Expedition and SC.Expedition.isMemberId and SC.Expedition.isMemberId(id)
        or SC.Persistence and SC.Persistence.pendingRestoreStatus and SC.Persistence.pendingRestoreStatus(id)
end

-- Recruited companions only: orders and moves.
local function companion(id)
    local registry = SC.Registry
    if not registry or not registry.isValidId(id) then return nil, "companion_not_found" end
    local record = registry.byId(id)
    if record == nil or record.recruited ~= true then return nil, "companion_not_found" end
    if unavailable(id) or record.factionId ~= nil then return nil, "companion_unavailable" end
    local actor = record.actor
    if actor == nil or not registry.isActive(actor, id) or U().isDead(actor) then
        return nil, "companion_unavailable"
    end
    return actor, record
end

-- Emotes also reach LF's strangers and Folk, never hostile bandits, traders
-- or taxi drivers.
local function person(id)
    local registry = SC.Registry
    if not registry or not registry.isValidId(id) then return nil, "companion_not_found" end
    local record = registry.byId(id)
    if record == nil then return nil, "companion_not_found" end
    local actor = record.actor
    if unavailable(id) or record.factionId ~= nil or actor == nil or not registry.isActive(actor, id)
        or U().isDead(actor)
        or SC.TraderVisits and SC.TraderVisits.isActor and SC.TraderVisits.isActor(actor)
        or SC.TaxiService and SC.TaxiService.isDriver and SC.TaxiService.isDriver(actor) == true then
        return nil, "companion_unavailable"
    end
    return actor, record
end

local function danger(actor, record)
    local senses = SC.Senses
    local snapshot = senses and senses.cached and senses.cached(actor, record.runtime)
    return type(snapshot) == "table" and (tonumber(snapshot.threatCount) or 0) > 0
end

local function busy(actor)
    if select(1, U().call(actor, "isMoving")) == true then return true end
    local supervisor, native = SC.ActionSupervisor, SC.NativeActions
    if supervisor and supervisor.peekOwner and supervisor.peekOwner(actor) ~= nil then return true end
    return native and native.activityStatus and native.activityStatus(actor) ~= "none" or false
end

function Control.order(id, name)
    if type(name) ~= "string" or not BUILT_IN_ORDERS[name] then return false, "order_invalid" end
    local actor, why = companion(id)
    if not actor then return false, why end
    local player, commands = localPlayer(), SC.Commands
    if not player or not commands then return false, "api_unavailable" end
    local called, accepted, reason = pcall(commands.issue, id, name, nil, player)
    if not called or accepted ~= true then return false, "order_refused" end
    if reason == "base_order_pending" then
        -- A camp worker who cannot stop yet refuses now; no order lands later.
        commands.dropPendingOrder(actor, name)
        return false, "order_refused"
    end
    return true
end

function Control.emote(id, name)
    local relationship = SC.Relationship
    if not relationship or not relationship.isEmote(name) then return false, "emote_invalid" end
    local actor, record = person(id)
    if not actor then return false, record end
    if danger(actor, record) then return false, "danger_nearby" end
    if busy(actor) then return false, "companion_busy" end
    local called, accepted = pcall(relationship.playEmote, actor, name)
    if not called or accepted ~= true then return false, "emote_refused" end
    return true
end

local function checkTarget(target)
    if type(target) ~= "table" or getmetatable(target) ~= nil then return nil, "target" end
    for key in pairs(target) do
        if key ~= "x" and key ~= "y" and key ~= "z" then return nil, "target" end
    end
    if not whole(target.x, -1000000, 1000000) then return nil, "target.x" end
    if not whole(target.y, -1000000, 1000000) then return nil, "target.y" end
    if not whole(target.z, -32, 31) then return nil, "target.z" end
    return { x = target.x, y = target.y, z = target.z }
end

function Control.moveTo(owner, id, target, onFinished)
    local point, path = checkTarget(target)
    if not point then return nil, "move_invalid", path, targetRules[path] end
    if onFinished ~= nil and type(onFinished) ~= "function" then
        return nil, "move_invalid", "onFinished", "must be a function"
    end
    local actor, record = companion(id)
    if not actor then return nil, record end
    local commands = SC.Commands
    local state = commands and commands.peek(actor)
    if type(state) ~= "table" then return nil, "companion_unavailable" end
    if byActor[actor] or #active >= ACTIVE_LIMIT or not REPLACEABLE[state.order] then
        return nil, "companion_busy"
    end
    if danger(actor, record) then return nil, "danger_nearby" end
    local utility = U()
    local square = utility.gridSquare(point.x, point.y, point.z)
    if not square or not utility.isSquareFree(square) then return nil, "destination_invalid" end
    local player = localPlayer()
    if not player then return nil, "api_unavailable" end
    local called, accepted, reason = pcall(commands.issue, id, "move_to", point, player)
    if not called then return nil, "move_refused" end
    if accepted ~= true then
        return nil, reason == "invalid_destination" and "destination_invalid" or "move_refused"
    end
    if reason == "base_order_pending" then
        commands.dropPendingOrder(actor, "move_to")
        return nil, "companion_busy"
    end
    state = commands.peek(actor)
    if type(state) ~= "table" or state.order ~= "move_to" then return nil, "move_refused" end
    local now = utility.nowMs()
    if not prefix then prefix = "lf-move:" .. tostring(math.floor(now)) .. ":" end
    serial = serial + 1
    local handle = prefix .. tostring(serial)
    local limit = TIME_BASE_MS + TIME_PER_METER_MS * (tonumber(utility.distance(actor, square)) or 0)
    local move = {
        handle = handle, owner = owner, id = id, actor = actor, serial = state.commandSerial,
        key = utility.squareKey(square), deadline = now + math.min(TIME_MAX_MS, limit),
        onFinished = onFinished,
    }
    active[#active + 1] = move
    byActor[actor], byHandle[handle] = move, move
    return handle
end

function Control.moveStatus(owner, handle)
    if type(handle) ~= "string" then return nil, "move_not_found" end
    local move = byHandle[handle]
    if move and move.owner == owner then return "pending" end
    local journal = journals[owner]
    local row = journal and journal.rows[handle]
    if row then return row.state, row.reason end
    return nil, "move_not_found"
end

local function remember(move, outcome, reason)
    local journal = journals[move.owner]
    if not journal then
        journal = { rows = {}, order = {} }
        journals[move.owner] = journal
    end
    journal.rows[move.handle] = { state = outcome, reason = reason }
    journal.order[#journal.order + 1] = move.handle
    while #journal.order > HISTORY_PER_OWNER do
        journal.rows[table.remove(journal.order, 1)] = nil
    end
end

-- Only the add-on's own move is stopped. A newer order has a newer serial.
local function stopIfOwned(move)
    local commands = SC.Commands
    local state = commands and commands.peek(move.actor)
    if type(state) ~= "table" or state.commandSerial ~= move.serial or state.order ~= "move_to" then return end
    pcall(commands.issue, move.id, "stay", nil, localPlayer())
end

local function judge(move, now)
    if move.disabled then return "interrupted", "addon_disabled", true end
    local registry, actor = SC.Registry, move.actor
    local record = registry.byId(move.id)
    if not record or record.actor ~= actor or not registry.isActive(actor, move.id) or U().isDead(actor) then
        return "interrupted", "companion_lost"
    end
    local state = SC.Commands.peek(actor)
    if type(state) ~= "table" then return "interrupted", "companion_lost" end
    local decision = SC.Decision
    if decision and decision.arrivedMoveSerial and decision.arrivedMoveSerial(actor) == move.serial then
        return "arrived"
    end
    if state.commandSerial ~= move.serial or state.order ~= "move_to" then
        return "interrupted", "order_changed"
    end
    local navigation = SC.Navigation
    local route = navigation and navigation.status and navigation.status(actor)
    if type(route) == "table" and route.phase == "failed" and route.target == move.key then
        return "failed", "no_path", true
    end
    if now >= move.deadline then return "failed", "move_timed_out", true end
end

local function finish(index, move, outcome, reason, stop)
    table.remove(active, index)
    if byActor[move.actor] == move then byActor[move.actor] = nil end
    byHandle[move.handle] = nil
    remember(move, outcome, reason)
    if stop then stopIfOwned(move) end
    if SC.Lifecycle then
        SC.Lifecycle.publishMoveFinished(move.owner, move.id, move.handle, outcome, reason)
    end
    local callback = move.onFinished
    move.onFinished = nil
    if callback then
        pcall(callback, { id = move.id, handle = move.handle, outcome = outcome, reason = reason })
    end
end

-- Runs on the existing one-second services slice and reads only active moves.
function Control.pulse(current)
    if #active == 0 then return true end
    local now = tonumber(current) or U().nowMs()
    local index = 1
    while index <= #active do
        local move = active[index]
        local outcome, reason, stop = judge(move, now)
        if outcome and OUTCOMES[outcome] then finish(index, move, outcome, reason, stop)
        else index = index + 1 end
    end
    return true
end

-- A disabled add-on's moves end on the next pulse; their callbacks never run.
function Control.dropOwner(owner)
    for _, move in ipairs(active) do
        if move.owner == owner then
            move.disabled, move.onFinished = true, nil
        end
    end
end

function Control.reset()
    active, byActor, byHandle = {}, setmetatable({}, { __mode = "k" }), {}
    journals, prefix, serial = {}, nil, 0
end

function Control.activeCount()
    return #active
end

return Control
