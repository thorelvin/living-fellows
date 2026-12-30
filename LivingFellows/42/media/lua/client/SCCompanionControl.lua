-- SPDX-License-Identifier: MIT
-- Companions use move_to orders. Strangers and Folk walk through their own
-- behavior updates, without joining the player. Both share the route, stop
-- and event rules. Only a completed destination survives a reload.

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
local POINTS_MAX, WAIT_MAX_S = 16, 600
-- A stop's line: the same limit as a conversation's line.
local LINE_BYTES = 189
-- A stop with an emote holds long enough to play it, and the next leg waits
-- until a played emote has run.
local EMOTE_TRY_MS, EMOTE_HOLD_MS = 3000, 2500
local rules = {
    target = "must be a plain table: whole-number x, y and z, or points with an optional loop",
    coordinate = "must be a whole map coordinate",
    level = "must be a whole map level from -32 to 31",
    points = "must be a list of 1 to 16 points",
    loop = "must be true or false, and a loop needs at least two points",
    point = "must be a plain table with whole-number x, y and z, and an optional wait, emote, and say or dialogue",
    talk = "may have say or dialogue, not both",
    dialogue = "must name one of the add-on's conversations",
    wait = "must be a number of seconds from 0 to 600",
    emote = "must be one of the game's emote names",
}

local active, byActor, byHandle = {}, setmetatable({}, { __mode = "k" }), {}
local journals, peopleJournals, byPerson = {}, {}, {}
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
    if record == nil or record.recruited ~= true or SC.PeopleEscort and SC.PeopleEscort.isEscorted(record) then
        return nil, "companion_not_found"
    end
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

local function danger(actor, record, people)
    local senses = SC.Senses
    local snapshot = senses and senses.cached and senses.cached(actor, record.runtime)
    return type(snapshot) == "table" and ((tonumber(snapshot.threatCount) or 0) > 0
        or people and snapshot.humanThreat ~= nil)
end

function Control.busy(actor)
    if select(1, U().call(actor, "isMoving")) == true then return true end
    local supervisor, native = SC.ActionSupervisor, SC.NativeActions
    if supervisor and supervisor.peekOwner and supervisor.peekOwner(actor) ~= nil then return true end
    if not native then return false end
    if native.activityStatus and native.activityStatus(actor) ~= "none" then return true end
    -- The short pause between two actions refuses the next one, and is soon over.
    return native.pacingStatus ~= nil and native.pacingStatus(actor) == true
end

-- Orders that walk someone somewhere. Each turns into Stay when it is done.
local ERRANDS = { move_to = true, check_room = true, interact = true }

-- On the way for somebody: on an add-on's route, also at its stops, or
-- carrying out an order such as Move here. Nothing else may hold them then.
function Control.onErrand(actor)
    if byActor[actor] then return true end
    local state = SC.Commands.peekExisting(actor)
    return state ~= nil and ERRANDS[state.order] == true
end

-- Only the player's own orders end a scene. An add-on is told to wait.
local function inScene(id)
    return SC.AddonScenes ~= nil and SC.AddonScenes.hasPerson(id)
end

function Control.remember(owner, id, text)
    local actor, entry = companion(id)
    if not actor then return false, entry end
    local dialogue = SC.AddonDialogue
    if not dialogue.present(entry) then return false, "companion_unavailable" end
    local copied, _, rule = dialogue.copyLine(text)
    if not copied then return false, "memory_invalid", "text", rule end
    local line = dialogue.resolveLine(copied)
    if not line then return false, "memory_invalid", "text" end
    if not SC.Commands.rememberStory(actor, entry, owner, line) then return false, "companion_unavailable" end
    return true
end

function Control.order(id, name)
    if type(name) ~= "string" or not BUILT_IN_ORDERS[name] then return false, "order_invalid" end
    local actor, why = companion(id)
    if not actor then return false, why end
    local player, commands = localPlayer(), SC.Commands
    if not player or not commands then return false, "api_unavailable" end
    if inScene(id) then return false, "companion_busy" end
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
    if inScene(id) or Control.busy(actor) then return false, "companion_busy" end
    local called, accepted = pcall(relationship.playEmote, actor, name)
    if not called or accepted ~= true then return false, "emote_refused" end
    return true
end

local STOP_FIELDS = { wait = true, emote = true, say = true, dialogue = true }
-- A stop's line or conversation runs through SCApiDialogue.atStop, bound by
-- the bootstrap after the add-ons seal.
local stopTalk

function Control.bindStopTalk(run)
    stopTalk = run
end

-- A plain target is x, y and z only; a route point may add a wait, an emote,
-- and a line (say) or one of the add-on's conversations (dialogue).
local function checkPoint(point, path, stop, owner)
    local shape = stop and rules.point or rules.target
    if type(point) ~= "table" or getmetatable(point) ~= nil then return nil, path, shape end
    for key in pairs(point) do
        if key ~= "x" and key ~= "y" and key ~= "z" and not (stop and STOP_FIELDS[key]) then
            return nil, path, shape
        end
    end
    if not whole(point.x, -1000000, 1000000) then return nil, path .. ".x", rules.coordinate end
    if not whole(point.y, -1000000, 1000000) then return nil, path .. ".y", rules.coordinate end
    if not whole(point.z, -32, 31) then return nil, path .. ".z", rules.level end
    local wait, emote = point.wait, point.emote
    if wait ~= nil and (type(wait) ~= "number" or wait ~= wait or wait < 0 or wait > WAIT_MAX_S) then
        return nil, path .. ".wait", rules.wait
    end
    if emote ~= nil and not (SC.Relationship and SC.Relationship.isEmote(emote)) then
        return nil, path .. ".emote", rules.emote
    end
    local say, dialogue = point.say, point.dialogue
    if say ~= nil and dialogue ~= nil then return nil, path, rules.talk end
    if say ~= nil then
        local copied, _, rule = SC.AddonText.copy(say, LINE_BYTES)
        if copied == nil then return nil, path .. ".say", rule end
        say = copied
    end
    if dialogue ~= nil and not (SC.AddonDialogue and SC.AddonDialogue.has(owner, dialogue)) then
        return nil, path .. ".dialogue", rules.dialogue
    end
    return { x = point.x, y = point.y, z = point.z, wait = wait or 0, emote = emote, say = say, dialogue = dialogue }
end

-- Returns a copied route: points (1 to 16) and loop.
local function checkTarget(target, owner)
    if type(target) ~= "table" or getmetatable(target) ~= nil then return nil, "target", rules.target end
    if target.points == nil then
        local point, path, rule = checkPoint(target, "target", false)
        if not point then return nil, path, rule end
        return { points = { point }, loop = false }
    end
    for key in pairs(target) do
        if key ~= "points" and key ~= "loop" then return nil, "target", rules.target end
    end
    local list = target.points
    if type(list) ~= "table" or getmetatable(list) ~= nil then return nil, "target.points", rules.points end
    local count = #list
    if count < 1 or count > POINTS_MAX then return nil, "target.points", rules.points end
    for key in pairs(list) do
        if not whole(key, 1, count) then return nil, "target.points", rules.points end
    end
    if target.loop ~= nil and type(target.loop) ~= "boolean" then return nil, "target.loop", rules.loop end
    if target.loop == true and count < 2 then return nil, "target.loop", rules.loop end
    local points = {}
    for index = 1, count do
        local point, path, rule = checkPoint(list[index], "target.points[" .. tostring(index) .. "]", true, owner)
        if not point then return nil, path, rule end
        points[index] = point
    end
    return { points = points, loop = target.loop == true }
end

local function legLimit(actor, point)
    local meters = tonumber(U().distance(actor, point)) or 0
    return math.min(TIME_MAX_MS, TIME_BASE_MS + TIME_PER_METER_MS * meters)
end

function Control.movingPerson(id)
    return byPerson[id] ~= nil
end

-- The second result of source distinguishes a Folk character from a
-- household or camp member. A recruited former Folk belongs to the player.
local function ownPerson(owner, id)
    local registry, strangers = SC.Registry, SC.PeopleStrangers
    local record = registry and registry.isValidId(id) and registry.byId(id)
    if not record or not strangers then return nil, "person_not_found" end
    local source, folk = strangers.source(record)
    if source ~= owner then return nil, "person_not_found" end
    if SC.PeopleEscort and SC.PeopleEscort.isEscorted(record) then return nil, "person_busy" end
    if record.recruited then return nil, "person_not_found" end
    local group
    if folk then
        if strangers.folkOwner(folk) ~= owner then return nil, "person_not_found" end
        if not SC.AddonFolk or not SC.AddonFolk.movementSubject then return nil, "person_unavailable" end
        local reason
        group, reason = SC.AddonFolk.movementSubject(folk, id)
        if not group then return nil, reason == "folk_busy" and "person_busy" or "person_unavailable" end
        if group.standing == "Hostile" or group.lifecycle == "hostile" or group.permanentHostility then
            return nil, "person_unavailable"
        end
        if group.recruitment and group.recruitment.status == "candidate"
            or SC.FolkExchange and SC.FolkExchange.blocked(group) or SC.AddonFolk.busy(group) then
            return nil, "person_busy"
        end
    elseif not strangers.is(record) then
        return nil, "person_not_found"
    elseif not strangers.canMove(record) or SC.AddonStandoff and SC.AddonStandoff.holds(record) then
        return nil, "person_busy"
    end
    local actor = record.actor
    if not actor or not registry.isActive(actor, id) or U().isDead(actor) or not U().squareOf(actor)
        or unavailable(id) or SC.HomeTrip and SC.HomeTrip.isMemberId and SC.HomeTrip.isMemberId(id)
        or record.runtime and record.runtime.removalPending then
        return nil, "person_unavailable"
    end
    local known, vehicle = SC.Call.method(actor, "getVehicle")
    if known and vehicle then return nil, "person_unavailable" end
    if SC.Trade and SC.Trade.hasPendingActor and SC.Trade.hasPendingActor(id) then return nil, "person_busy" end
    return actor, record, group
end

local function talking(move)
    return SC.AddonDialogue and SC.AddonDialogue.inPlayerConversation(move.id, move.actor)
end

local function controlOrder(commands, id, actor, first, player)
    local called, accepted, reason = pcall(commands.issue, id, "move_to",
        { x = first.x, y = first.y, z = first.z }, player)
    if not called then return nil, "move_refused" end
    if accepted ~= true then
        if reason == "invalid_destination" then return nil, "destination_invalid" end
        if type(reason) == "string" and string.sub(reason, 1, 13) == "action_owned:" then
            return nil, "companion_busy"
        end
        return nil, "move_refused"
    end
    if reason == "base_order_pending" then
        commands.dropPendingOrder(actor, "move_to")
        return nil, "companion_busy"
    end
    local state = commands.peek(actor)
    if type(state) ~= "table" or state.order ~= "move_to" then return nil, "move_refused" end
    return state
end

function Control.moveTo(owner, id, target, onFinished, people)
    local route, path, rule = checkTarget(target, owner)
    if not route then return nil, "move_invalid", path, rule end
    if onFinished ~= nil and type(onFinished) ~= "function" then
        return nil, "move_invalid", "onFinished", "must be a function"
    end
    local actor, record, group
    if people then actor, record, group = ownPerson(owner, id)
    else actor, record = companion(id) end
    if not actor then return nil, record end
    local commands = SC.Commands
    local state = commands and commands.peek(actor)
    if type(state) ~= "table" then return nil, people and "person_unavailable" or "companion_unavailable" end
    if byActor[actor] or byPerson[id] or inScene(id) or #active >= ACTIVE_LIMIT
        or not people and not REPLACEABLE[state.order]
        or people and SC.ActionSupervisor and SC.ActionSupervisor.peekOwner(actor) ~= nil then
        return nil, people and "person_busy" or "companion_busy"
    end
    if danger(actor, record, people) then return nil, "danger_nearby" end
    -- The first point must be loaded and free. Later points the game has
    -- loaded must be free; the rest are checked when their leg starts.
    local utility = U()
    local square
    for index, point in ipairs(route.points) do
        local candidate = utility.gridSquare(point.x, point.y, point.z)
        if index == 1 then square = candidate end
        if (candidate or index == 1) and not (candidate and utility.isSquareFree(candidate)) then
            return nil, "destination_invalid"
        end
    end
    local player = localPlayer()
    if not player then return nil, "api_unavailable" end
    local first = route.points[1]
    if not people then
        local why
        state, why = controlOrder(commands, id, actor, first, player)
        if not state then return nil, why end
    elseif not group then
        SC.PeopleStrangers.beginAssignment(id)
    end
    local now = utility.playMs()
    if not prefix then prefix = "lf-move:" .. tostring(math.floor(utility.nowMs())) .. ":" end
    serial = serial + 1
    local handle = prefix .. tostring(serial)
    local move = {
        handle = handle, owner = owner, id = id, actor = actor, points = route.points, loop = route.loop,
        index = 1, round = 1, phase = "walking", serial = state.commandSerial,
        people = people == true, group = group, record = people and record or nil,
        key = utility.squareKey(square), deadline = now + legLimit(actor, first), judgedAt = now, onFinished = onFinished,
    }
    active[#active + 1] = move
    byActor[actor], byHandle[handle] = move, move
    if people then byPerson[id] = move end
    return handle
end

-- State, reason, then the point (walking to or holding at) and the round.
function Control.moveStatus(owner, handle, people)
    if type(handle) ~= "string" then return nil, "move_not_found" end
    local move = byHandle[handle]
    if move and move.owner == owner and move.people == (people == true) then
        return "pending", nil, move.index, move.round
    end
    local journal = (people and peopleJournals or journals)[owner]
    local row = journal and journal.rows[handle]
    if row then return row.state, row.reason, row.point, row.round end
    return nil, "move_not_found"
end

local function remember(move, outcome, reason)
    local history = move.people and peopleJournals or journals
    local journal = history[move.owner]
    if not journal then
        journal = { rows = {}, order = {} }
        history[move.owner] = journal
    end
    journal.rows[move.handle] = { state = outcome, reason = reason, point = move.index, round = move.round }
    journal.order[#journal.order + 1] = move.handle
    while #journal.order > HISTORY_PER_OWNER do
        journal.rows[table.remove(journal.order, 1)] = nil
    end
end

-- A native lease may have been replaced by defense or another task.
-- Cancel only the leg we actually requested.
local function stopPersonLeg(move)
    if not move.requested then return end
    move.requested = nil
    local nav = SC.Navigation
    local route = nav and nav.status and nav.status(move.actor)
    if route and route.action == "walk_to_square" and route.target == move.key and nav.cancel then
        nav.cancel(move.actor, "move_stopped")
    end
end

local function atPoint(actor, point)
    local x, y, z = U().position(actor)
    return x ~= nil and math.floor(x) == point.x and math.floor(y) == point.y
        and z ~= nil and math.abs(z - point.z) <= 0.05
end

-- Only the actor's ordinary encounter or Folk update drives navigation.
-- Combat, a conversation and a scene keep their existing priority.
function Control.updatePerson(actor, snapshot, group)
    local move = byActor[actor]
    if not move or not move.people or move.group ~= group or move.disabled then return nil end
    if snapshot and ((snapshot.threatCount or 0) > 0 or snapshot.humanThreat ~= nil) then return nil end
    local state = SC.Commands.peek(actor)
    if not state or state.commandSerial ~= move.serial or SC.Registry.byId(move.id) ~= move.record then return nil end
    if talking(move) then
        stopPersonLeg(move)
        return true, "person_holding"
    end
    local point = move.points[move.index]
    if move.phase == "starting" or atPoint(actor, point) then
        stopPersonLeg(move)
        U().stop(actor)
        return true, "person_holding"
    end
    local square = U().gridSquare(point.x, point.y, point.z)
    if not square then return true, "person_holding" end
    move.requested = true
    local okay, status = SC.Navigation.request(actor, square, "walk", {
        action = "walk_to_square", snapshot = snapshot, orderedFloor = point.z, requireSameSquare = true,
    })
    return okay == true, status or "person_holding"
end

-- Only the add-on's own move is stopped. A newer order has a newer serial.
local function stopIfOwned(move)
    if move.people then return stopPersonLeg(move) end
    local commands = SC.Commands
    local state = commands and commands.peek(move.actor)
    if type(state) ~= "table" or state.commandSerial ~= move.serial or state.order ~= "move_to" then return end
    pcall(commands.issue, move.id, "stay", nil, localPlayer())
end

-- Gives the move_to order for the current point. Returns the new serial and
-- square key, or nil and why: "blocked" ends the route, anything else waits.
local function issueLeg(move)
    local point, utility, commands = move.points[move.index], U(), SC.Commands
    local square = utility.gridSquare(point.x, point.y, point.z)
    if not square then return nil, "not_loaded" end
    if not utility.isSquareFree(square) then return nil, "blocked" end
    if move.people then return move.held, utility.squareKey(square) end
    local called, accepted, reason = pcall(commands.issue, move.id, "move_to",
        { x = point.x, y = point.y, z = point.z }, localPlayer())
    if not called then return nil, "error" end
    if accepted ~= true then return nil, reason == "invalid_destination" and "blocked" or "refused" end
    if reason == "base_order_pending" then
        commands.dropPendingOrder(move.actor, "move_to")
        return nil, "refused"
    end
    local state = commands.peek(move.actor)
    if type(state) ~= "table" or state.order ~= "move_to" then return nil, "refused" end
    return state.commandSerial, utility.squareKey(square)
end

-- Arrival at a stop: its line or conversation, tell the add-on, then hold
-- for the stop's wait. An opened conversation holds the route until it
-- closes; the wait starts then.
local function reach(move, now, held)
    local point = move.points[move.index]
    move.phase, move.held = "holding", held
    move.holdUntil, move.emotePending = now + point.wait * 1000, point.emote
    if point.emote then move.holdUntil = math.max(move.holdUntil, now + EMOTE_TRY_MS) end
    local talk, talkReason
    if point.say or point.dialogue then
        if stopTalk then
            talk, talkReason = stopTalk(move.owner, move.id, point.say, point.dialogue)
        else
            talk, talkReason = "skipped", "api_unavailable"
        end
    end
    if byHandle[move.handle] ~= move then return end
    move.talking = talk == "opened" or nil
    if SC.Lifecycle then
        SC.Lifecycle.publishMoveReached(move.owner, move.id, move.handle, move.index, move.round, talk, talkReason)
    end
end

local function walk(move, now, actor, state)
    local decision = not move.people and SC.Decision
    local arrived, held
    if decision and decision.arrivedMoveSerial then arrived, held = decision.arrivedMoveSerial(actor) end
    if move.people and atPoint(actor, move.points[move.index]) then
        stopPersonLeg(move)
        arrived = move.serial
    end
    if arrived == move.serial then
        reach(move, now, held or move.serial)
        return
    end
    if state.commandSerial ~= move.serial or not move.people and state.order ~= "move_to" then
        return "interrupted", "order_changed"
    end
    local navigation = SC.Navigation
    local route = navigation and navigation.status and navigation.status(actor)
    if type(route) == "table" and route.phase == "failed" and route.target == move.key
        and (not move.people or move.requested and route.action == "walk_to_square") then
        return "failed", "no_path", true
    end
    if now >= move.deadline then return "failed", "move_timed_out", true end
    return nil, nil, nil, true
end

-- Holding at a stop. A newer order ends the route; the final stop's end is
-- arrival even when the order changed after the wait was over.
local function hold(move, now, actor, record, state)
    local changed = state.commandSerial ~= move.held
    if move.talking then
        local point = move.points[move.index]
        if SC.AddonDialogue.isOpenWith(move.owner, move.id, point.dialogue) then
            if changed then return "interrupted", "order_changed" end
            return nil, nil, nil, true
        end
        -- Closed: the stop's own wait and emote start now.
        move.talking = nil
        move.holdUntil = now + point.wait * 1000
        if move.emotePending then move.holdUntil = math.max(move.holdUntil, now + EMOTE_TRY_MS) end
    end
    local emote = move.emotePending
    if emote and not changed and not danger(actor, record) and not Control.busy(actor) then
        local called, played = pcall(SC.Relationship.playEmote, actor, emote)
        if called and played == true then
            move.emotePending = nil
            move.holdUntil = math.max(move.holdUntil, now + EMOTE_HOLD_MS)
        end
    end
    if move.emotePending and now >= move.holdUntil then move.emotePending = nil end
    if move.emotePending or now < move.holdUntil then
        if changed then return "interrupted", "order_changed" end
        return nil, nil, nil, true
    end
    if move.index == #move.points and not move.loop then return "arrived" end
    if changed then return "interrupted", "order_changed" end
    if move.index == #move.points then move.index, move.round = 1, move.round + 1
    else move.index = move.index + 1 end
    move.phase, move.deadline = "starting", now + legLimit(actor, move.points[move.index])
end

-- The next leg waits out danger and a camp worker who cannot stop yet,
-- within its own time limit.
local function start(move, now, actor, record, state)
    if state.commandSerial ~= move.held then return "interrupted", "order_changed" end
    if now >= move.deadline then return "failed", "move_timed_out", true end
    if danger(actor, record) then return end
    local legSerial, keyOrWhy = issueLeg(move)
    if legSerial then
        move.phase, move.serial, move.key = "walking", legSerial, keyOrWhy
        return
    end
    if keyOrWhy == "blocked" then return "failed", "no_path", true end
end

local function judge(move, now)
    if move.disabled then return "interrupted", "addon_disabled", true end
    local registry, actor = SC.Registry, move.actor
    local record = registry.byId(move.id)
    if move.people then
        local current, entry, group = ownPerson(move.owner, move.id)
        if current ~= actor or entry ~= move.record or group ~= move.group then
            return "interrupted", "person_lost", true
        end
    elseif not record or record.actor ~= actor or not registry.isActive(actor, move.id) or U().isDead(actor) then
        return "interrupted", "companion_lost"
    end
    local state = SC.Commands.peek(actor)
    if type(state) ~= "table" then return "interrupted", move.people and "person_lost" or "companion_lost", true end
    local passed = now - move.judgedAt
    move.judgedAt = now
    -- A talk on the way stops the leg's clock.
    if move.people then
        if state.commandSerial ~= move.serial then return "interrupted", "order_changed", true end
        if talking(move) then
            stopPersonLeg(move)
            move.deadline = move.deadline + passed
            if move.holdUntil then move.holdUntil = move.holdUntil + passed end
            if move.returnBy then move.returnBy = move.returnBy + passed end
            return
        end
        if move.phase == "holding" and not atPoint(actor, move.points[move.index]) then
            -- Return from a fight before continuing. A blocked return is
            -- bounded just like a walk to the original point.
            move.returnBy = move.returnBy or now + legLimit(actor, move.points[move.index])
            if now >= move.returnBy then return "failed", "move_timed_out", true end
            return
        end
        move.returnBy = nil
        if danger(actor, record, true) then
            if move.phase ~= "holding" and now >= move.deadline then return "failed", "move_timed_out", true end
            return
        end
    elseif move.phase == "walking" and SC.Positioning and SC.Positioning.activeConversation(actor) then
        move.deadline = move.deadline + passed
    end
    -- A stop with no wait goes straight on to the next leg in the same pulse.
    for _ = 1, 3 do
        local outcome, reason, stop, waiting
        if move.phase == "walking" then outcome, reason, stop, waiting = walk(move, now, actor, state)
        elseif move.phase == "holding" then outcome, reason, stop, waiting = hold(move, now, actor, record, state)
        else return start(move, now, actor, record, state) end
        if byHandle[move.handle] ~= move or outcome or waiting then return outcome, reason, stop end
    end
end

local function finish(move, outcome, reason, stop)
    if byHandle[move.handle] ~= move then return false end
    for index, entry in ipairs(active) do
        if entry == move then table.remove(active, index); break end
    end
    if byActor[move.actor] == move then byActor[move.actor] = nil end
    byHandle[move.handle] = nil
    if move.people then
        byPerson[move.id] = nil
        if outcome == "arrived" then
            local point = move.points[move.index]
            local post = { x = point.x, y = point.y, z = point.z }
            if move.group then move.group.oddball.movePost = post
            else move.record.personPost = post end
        end
    end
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
    return true
end

-- Runs on the existing one-second services slice and reads only active moves.
function Control.pulse()
    if #active == 0 then return true end
    local now = U().playMs()
    -- Callbacks can stop entries in this batch or append moves for the next pulse.
    local batch = {}
    for index, move in ipairs(active) do batch[index] = move end
    for _, move in ipairs(batch) do
        if byHandle[move.handle] == move then
            local outcome, reason, stop = judge(move, now)
            if outcome and OUTCOMES[outcome] then finish(move, outcome, reason, stop) end
        end
    end
    return true
end

-- The patient's own Stay is already committed. Never issue a second
-- player order, even when the add-on stops on a leg with a pending callback.
function Control.interruptPatient(actor)
    local move = byActor[actor]
    if move and not move.people and SC.Rescue and SC.Rescue.blocksMovement(actor) then
        return finish(move, "interrupted", "order_changed", false)
    end
    return true
end

-- Ends the add-on's own active move at once: the status reads interrupted,
-- the companion stays if the move is still its order, and the callback runs
-- before this returns.
function Control.stopMove(owner, handle, people)
    local move = type(handle) == "string" and byHandle[handle] or nil
    if not move or move.owner ~= owner or move.people ~= (people == true) then return false, "move_not_found" end
    return finish(move, "interrupted", "move_stopped", true)
end

-- A disabled add-on's moves end on the next pulse; their callbacks never run.
function Control.dropOwner(owner, people)
    for _, move in ipairs(active) do
        if move.owner == owner and move.people == (people == true) then
            move.disabled, move.onFinished = true, nil
        end
    end
end

function Control.reset()
    active, byActor, byHandle = {}, setmetatable({}, { __mode = "k" }), {}
    journals, peopleJournals, byPerson, prefix = {}, {}, {}, nil
end

function Control.activeCount()
    return #active
end

return Control
