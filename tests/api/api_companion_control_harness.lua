-- SPDX-License-Identifier: MIT
-- API 1.4 steps Q4a and Q4b through the public facade, before 1.4 is
-- published: lf.companions.moveTo / moveStatus / stopMove with routes and the
-- owner-only move.reached and move.finished events, lf.companions.order for
-- LF's built-in orders, and lf.companions.emote.
-- SCCommands is a fake here: it only counts commands and serials. The real
-- arrival record and pending-order drop are checked by their own groups.

local SC = LivingFellows
local API, Host, Control = SC.API, SC.ApiHost, SC.CompanionControl
local checks = 0
-- The group loads every module up front; registration's requires are no-ops.
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "api companion control check " .. tostring(checks) .. ": " .. message)
end

local clock = 100000
SC.GameplayUtil.nowMs = function() return clock end
local player = { id = "player" }
function getSpecificPlayer() return player end

local function actor(id, x, y)
    local value = { id = id, x = x, y = y, z = 0 }
    function value:isMoving() return self.moving == true end
    return value
end
local mate, other, folk = actor("sc-cc-mate", 0, 0), actor("sc-cc-other", 2, 0), actor("sc-cc-folk", 4, 0)
local bandit, trader, taxi = actor("sc-cc-bandit", 6, 0), actor("sc-cc-trader", 8, 0), actor("sc-cc-taxi", 9, 0)
local records = {}
for _, value in ipairs({ mate, other, folk, bandit, trader, taxi }) do
    records[value.id] = { id = value.id, actor = value, recruited = value ~= folk and value ~= bandit
        and value ~= trader and value ~= taxi, runtime = {} }
end
records[bandit.id].factionId = "raiders"
SC.Registry.byId = function(id) return records[id] end
SC.Registry.isActive = function(value, id)
    local record = records[id]
    return record ~= nil and record.actor == value and not value.unloaded
end
SC.GameplayUtil.isDead = function(value) return value ~= nil and value.dead == true end
local squares = {}
SC.GameplayUtil.gridSquare = function(x, y, z)
    if squares[x .. ":" .. y] == "unloaded" then return nil end
    return { x = x, y = y, z = z }
end
SC.GameplayUtil.isSquareFree = function(square) return squares[square.x .. ":" .. square.y] == nil end
SC.GameplayUtil.distance = function(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end
local emotes = {}
SC.GameplayUtil.move = function(subject, mode, intent)
    emotes[#emotes + 1] = { subject = subject, mode = mode, action = intent.action, emote = intent.emote }
    return subject.refuseEmote ~= true, "fixture"
end

local inVehicle, onTrip, restoring = {}, {}, {}
SC.Vehicle = { contains = function(id) return inVehicle[id] == true end }
SC.Expedition = { isMemberId = function(id) return onTrip[id] == true end }
SC.Persistence = { pendingRestoreStatus = function(id) return restoring[id] end }
SC.TraderVisits = { isActor = function(value) return value == trader end }
SC.TaxiService = { isDriver = function(value) return value == taxi end }
local threats, owners, activity = {}, {}, {}
local runtimes = {}
SC.Senses = { cached = function(value, runtime)
    runtimes[#runtimes + 1] = runtime
    return { threatCount = threats[value] or 0 }
end }
SC.ActionSupervisor = { peekOwner = function(value) return owners[value] end }
local pausing = {}
SC.NativeActions = {
    activityStatus = function(value) return activity[value] or "none" end,
    pacingStatus = function(value) return pausing[value] == true end,
}
local arrived, held, routes, routeReads = {}, {}, {}, 0
SC.Decision = { arrivedMoveSerial = function(value) return arrived[value], held[value] end }
SC.Navigation = { status = function(value)
    routeReads = routeReads + 1
    return routes[value] or { active = true, phase = "moving" }
end }

-- A fake command service: each accepted command bumps the serial.
local states = {
    [mate] = { order = "follow", commandSerial = 5, recruited = true },
    [other] = { order = "follow", commandSerial = 1, recruited = true },
}
local issued, refusal, throws, pendingNext = {}, nil, false, false
SC.Commands = {
    peek = function(value) return states[value] end,
    peekExisting = function(value) return states[value] end,
    issue = function(id, command, payload, who)
        issued[#issued + 1] = { id = id, command = command, payload = payload, player = who }
        if throws then error("fixture command failure") end
        if refusal then return false, refusal end
        local state = states[records[id].actor]
        if pendingNext then
            pendingNext, state.pending = false, command
            return true, "base_order_pending"
        end
        state.order, state.commandSerial, state.target = command, state.commandSerial + 1, payload
        return true, command
    end,
    dropPendingOrder = function(value, command)
        if states[value].pending == command then states[value].pending = nil end
    end,
}
local function last() return issued[#issued] end

-- Add-ons: two on 1.4, one on 1.3.
local one = assert(API.addon({ id = "cc.one", name = "Control one", version = "1", api = "1.4" }))
local two = assert(API.addon({ id = "cc.two", name = "Control two", version = "1", api = "1.4" }))
local three = assert(API.addon({ id = "cc.three", name = "Control three", version = "1", api = "1.4" }))
local old = assert(API.addon({ id = "cc.old", name = "Control old", version = "1", api = "1.3" }))
check(type(one.companions.moveTo) == "function" and type(one.companions.moveStatus) == "function"
    and type(one.companions.stopMove) == "function"
    and type(one.companions.order) == "function" and type(one.companions.emote) == "function",
    "a 1.4 add-on has moveTo, moveStatus, order and emote")
check(old.companions.moveTo == nil and old.companions.stopMove == nil and old.companions.order == nil
    and old.companions.emote == nil
    and type(old.companions.get) == "function", "a 1.3 add-on keeps only the 1.3 companion calls")
local heardOne, heardTwo = {}, {}
check(one.events.on("move.finished", function(data) heardOne[#heardOne + 1] = data end)
    and two.events.on("move.finished", function(data) heardTwo[#heardTwo + 1] = data end),
    "a 1.4 add-on can listen to move.finished")
local oldListens, oldReason = old.events.on("move.finished", function() error("1.3 heard 1.4") end)
check(not oldListens and oldReason == "event_not_public", "a 1.3 add-on cannot listen to it")
local reachedOne, reachedTwo = {}, {}
check(one.events.on("move.reached", function(data) reachedOne[#reachedOne + 1] = data end)
    and two.events.on("move.reached", function(data) reachedTwo[#reachedTwo + 1] = data end),
    "a 1.4 add-on can listen to move.reached")
local oldReached, oldReachedWhy = old.events.on("move.reached", function() error("1.3 heard 1.4") end)
check(not oldReached and oldReachedWhy == "event_not_public", "a 1.3 add-on cannot listen to move.reached")

SC.State = SC.State or {}
SC.State.active = false
check(Host.seal(), "the add-ons seal")
SC.State.active = true
local delivered
Host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) delivered = callback; return true end,
    unregister = function() delivered = nil; return true end,
}, { preciseNowMs = function() return 0 end })
local function drain()
    for _ = 1, 20 do
        if not delivered then return end
        local _, _, more = delivered(nil, 1000)
        if not more then return end
    end
end
local function recordOf(id)
    for _, candidate in ipairs(Host.ordered()) do
        if candidate.id == id then return candidate end
    end
end

-- Orders.
local before = #issued
for _, name in ipairs({ "wander", "move_to", "base_duty", "retreat", "", 5 }) do
    check(select(2, one.companions.order(mate.id, name)) == "order_invalid", "order " .. tostring(name) .. " is not built in")
end
check(#issued == before, "an invalid order issues nothing")
check(select(2, one.companions.order("sc-cc-nobody", "stay")) == "companion_not_found"
    and select(2, one.companions.order(folk.id, "stay")) == "companion_not_found"
    and select(2, one.companions.order("nobody", "stay")) == "companion_not_found",
    "an unknown or unrecruited person cannot be ordered")
local function unavailableEverywhere(set, label)
    set(true)
    local refused = select(2, one.companions.order(mate.id, "stay")) == "companion_unavailable"
        and select(2, one.companions.moveTo(mate.id, { x = 3, y = 0, z = 0 })) == "companion_unavailable"
        and select(2, one.companions.emote(mate.id, "wavehi")) == "companion_unavailable"
    set(false)
    check(refused and #issued == before and #emotes == 0, label .. " makes the companion unavailable")
end
unavailableEverywhere(function(on) mate.dead = on or nil end, "death")
unavailableEverywhere(function(on) mate.unloaded = on or nil end, "unloading")
unavailableEverywhere(function(on) inVehicle[mate.id] = on or nil end, "a vehicle seat")
unavailableEverywhere(function(on) onTrip[mate.id] = on or nil end, "a trip")
unavailableEverywhere(function(on) restoring[mate.id] = on and "pending" or nil end, "a pending restore")
local accepted, why = one.companions.order(mate.id, "stay")
check(accepted == true and why == nil and last().command == "stay" and last().player == player
    and last().payload == nil and states[mate].order == "stay" and states[mate].commandSerial == 6,
    "a built-in order goes through LF's command entry for the local player")
for _, name in ipairs({ "follow", "guard", "regroup" }) do
    check(one.companions.order(mate.id, name) == true and states[mate].order == name, name .. " is a built-in order")
end
refusal = "expedition_leader_radio_required"
check(select(2, one.companions.order(mate.id, "stay")) == "order_refused" and states[mate].order == "regroup",
    "LF's own command refusal is order_refused and leaves the order")
refusal, throws = nil, true
check(select(2, one.companions.order(mate.id, "stay")) == "order_refused", "a command error is order_refused")
throws, pendingNext = false, true
check(select(2, one.companions.order(mate.id, "stay")) == "order_refused" and states[mate].pending == nil
    and states[mate].order == "regroup", "a camp worker who cannot stop yet refuses and keeps no queued order")
check(one.companions.order(mate.id, "follow") == true, "back to follow")

-- Emotes.
local approved = { "wavehi", "wavebye", "clap", "thumbsup", "thumbsdown", "thankyou", "insult", "stop",
    "surrender", "followme", "comehere", "yes", "no", "shrug", "undecided", "ceasefire", "signalok",
    "moveout", "freeze", "followbehind", "signalfire", "comefront", "salute" }
local allKnown = true
for _, name in ipairs(approved) do allKnown = allKnown and SC.Relationship.isEmote(name) end
check(#approved == 23 and allKnown, "the 23 approved stock emote names are accepted")
for _, name in ipairs({ "salutecasual", "dance", "", 3 }) do
    check(select(2, one.companions.emote(mate.id, name)) == "emote_invalid", "emote " .. tostring(name) .. " is unknown")
end
check(#emotes == 0, "an unknown emote plays nothing")
check(one.companions.emote(mate.id, "wavehi") == true and emotes[1].subject == mate
    and emotes[1].action == "hand_signal" and emotes[1].emote == "wavehi", "a companion waves through the hand-signal path")
check(one.companions.emote(folk.id, "shrug") == true and emotes[2].subject == folk, "a stranger can emote")
check(runtimes[#runtimes] == records[folk.id].runtime, "the danger check reads that person's own perception")
for _, value in ipairs({ bandit, trader, taxi }) do
    check(select(2, one.companions.emote(value.id, "wavehi")) == "companion_unavailable", value.id .. " cannot emote")
end
threats[mate] = 1
check(select(2, one.companions.emote(mate.id, "wavehi")) == "danger_nearby", "no emote with danger near")
threats[mate] = nil
mate.moving = true
check(select(2, one.companions.emote(mate.id, "wavehi")) == "companion_busy", "no emote while walking")
mate.moving, owners[mate] = nil, { owner = "work" }
check(select(2, one.companions.emote(mate.id, "wavehi")) == "companion_busy", "no emote mid-action")
owners[mate], activity[mate] = nil, "active"
check(select(2, one.companions.emote(mate.id, "wavehi")) == "companion_busy", "no emote in a native activity")
activity[mate], pausing[mate] = nil, true
check(select(2, one.companions.emote(mate.id, "wavehi")) == "companion_busy",
    "the short pause after an action is busy, not a refusal")
pausing[mate] = nil
activity[mate], mate.refuseEmote = nil, true
check(select(2, one.companions.emote(mate.id, "wavehi")) == "emote_refused", "LF's action path can refuse")
mate.refuseEmote = nil
check(#emotes == 3, "refusals play nothing")

-- Move refusals leave the order and serial as they were.
local issuedAtMoves = #issued
local function unchanged(label)
    check(states[mate].order == "follow" and states[mate].commandSerial == 10 and Control.activeCount() == 0,
        label .. " leaves the order alone")
end
local function field(result, reason, path)
    return result[1] == nil and result[2] == reason and result[3] == path
end
local cases = {
    { 5, "target" }, { { x = 1, y = 1 }, "target.z" }, { { x = 1, y = 1, z = 0, w = 1 }, "target" },
    { { x = 1.5, y = 1, z = 0 }, "target.x" }, { { x = 1, y = 0 / 0, z = 0 }, "target.y" },
    { { x = 1, y = 1, z = 32 }, "target.z" }, { setmetatable({ x = 1, y = 1, z = 0 }, {}), "target" },
}
for _, case in ipairs(cases) do
    check(field({ one.companions.moveTo(mate.id, case[1]) }, "move_invalid", case[2]), "a bad target names " .. case[2])
end
check(field({ one.companions.moveTo(mate.id, { x = 3, y = 0, z = 0 }, 7) }, "move_invalid", "onFinished"),
    "a non-function callback is refused before moving")
check(select(2, one.companions.moveTo(folk.id, { x = 3, y = 0, z = 0 })) == "companion_not_found",
    "a stranger cannot be moved")
unchanged("a bad request")
squares["3:0"] = "taken"
check(select(2, one.companions.moveTo(mate.id, { x = 3, y = 0, z = 0 })) == "destination_invalid", "a taken square")
squares["3:0"] = "unloaded"
check(select(2, one.companions.moveTo(mate.id, { x = 3, y = 0, z = 0 })) == "destination_invalid", "an unloaded square")
squares["3:0"] = nil
threats[mate] = 2
check(select(2, one.companions.moveTo(mate.id, { x = 3, y = 0, z = 0 })) == "danger_nearby", "danger refuses a move")
threats[mate] = nil
check(#issued == issuedAtMoves, "no refusal so far reached LF's command entry")
refusal = "invalid_destination"
check(select(2, one.companions.moveTo(mate.id, { x = 3, y = 0, z = 0 })) == "destination_invalid",
    "LF's destination check maps to destination_invalid")
refusal = "movement_rejected"
check(select(2, one.companions.moveTo(mate.id, { x = 3, y = 0, z = 0 })) == "move_refused",
    "LF's path refusal is move_refused")
refusal = "action_owned:encounter:scavenge:settling"
check(select(2, one.companions.moveTo(mate.id, { x = 3, y = 0, z = 0 })) == "companion_busy",
    "a companion another LF action holds is busy")
refusal, throws = nil, true
check(select(2, one.companions.moveTo(mate.id, { x = 3, y = 0, z = 0 })) == "move_refused", "a command error")
throws, pendingNext = false, true
check(select(2, one.companions.moveTo(mate.id, { x = 3, y = 0, z = 0 })) == "companion_busy"
    and states[mate].pending == nil, "a camp worker who cannot stop yet is busy and keeps no queued move")
for _, order in ipairs({ "check_room", "interact", "work", "retreat", "move_to", "cc.one.patrol" }) do
    states[mate].order = order
    check(select(2, one.companions.moveTo(mate.id, { x = 3, y = 0, z = 0 })) == "companion_busy",
        "a move does not replace " .. order)
end
states[mate].order = "follow"
unchanged("every refusal")
drain()
check(#heardOne == 0, "a refused move sends no final event")
for _, order in ipairs({ "stay", "guard", "regroup", "base_duty", "cautious_follow" }) do
    states[other].order = order
    local handle = one.companions.moveTo(other.id, { x = 2, y = 3, z = 0 })
    check(type(handle) == "string" and states[other].order == "move_to", "a move replaces " .. order)
    arrived[other] = states[other].commandSerial
    Control.pulse()
end
drain()
heardOne = {}

-- An accepted move, then arrival.
local calls, statusInCallback = {}, nil
local handle
handle = one.companions.moveTo(mate.id, { x = 3, y = 4, z = 0 }, function(result)
    calls[#calls + 1] = result
    statusInCallback = one.companions.moveStatus(handle)
end)
check(type(handle) == "string" and string.sub(handle, 1, 8) == "lf-move:" and last().command == "move_to"
    and last().payload.x == 3 and last().payload.y == 4 and last().payload.z == 0 and last().player == player,
    "an accepted move is a move_to command and returns a session handle")
check(one.companions.moveStatus(handle) == "pending" and #calls == 0, "the move is pending and no callback ran yet")
check(select(2, one.companions.moveTo(mate.id, { x = 5, y = 0, z = 0 })) == "companion_busy"
    and select(2, two.companions.moveTo(mate.id, { x = 5, y = 0, z = 0 })) == "companion_busy",
    "a companion has one active move")
check(select(2, two.companions.moveStatus(handle)) == "move_not_found"
    and select(2, one.companions.moveStatus("lf-move:0:1")) == "move_not_found"
    and select(2, one.companions.moveStatus(12)) == "move_not_found", "another add-on's or an unknown handle is not found")
clock = clock + 1000
Control.pulse()
check(one.companions.moveStatus(handle) == "pending" and #calls == 0, "nothing changed: still pending")
arrived[mate] = states[mate].commandSerial
clock = clock + 1000
Control.pulse()
local state, detail = one.companions.moveStatus(handle)
check(state == "arrived" and detail == nil and #calls == 1 and calls[1].outcome == "arrived"
    and calls[1].handle == handle and calls[1].id == mate.id and calls[1].reason == nil,
    "native arrival finishes the move once and calls back")
check(statusInCallback == "arrived", "the final state is stored before the callback runs")
drain()
check(#heardOne == 1 and heardOne[1].handle == handle and heardOne[1].outcome == "arrived"
    and heardOne[1].id == mate.id and heardOne[1] ~= calls[1], "the owner hears move.finished with its own copy")
calls[1].outcome = "changed"
check(one.companions.moveStatus(handle) == "arrived", "changing the callback copy changes nothing")
clock = clock + 1000
Control.pulse()
check(#calls == 1, "a finished move never calls back twice")

-- Immediate arrival still calls back later, never inside moveTo.
states[mate].order = "follow"
local immediate = one.companions.moveTo(mate.id, { x = 0, y = 1, z = 0 }, function(result)
    calls[#calls + 1] = result
end)
arrived[mate] = states[mate].commandSerial
check(#calls == 1 and one.companions.moveStatus(immediate) == "pending", "no callback before moveTo returns")
Control.pulse()
check(#calls == 2 and calls[2].outcome == "arrived", "the immediate arrival calls back on the next pulse")

-- A newer player order interrupts and is never touched.
states[mate].order = "follow"
local replaced = one.companions.moveTo(mate.id, { x = 6, y = 0, z = 0 }, function(result) calls[#calls + 1] = result end)
local moveSerial = states[mate].commandSerial
SC.Commands.issue(mate.id, "follow", nil, player)
local issuedBefore = #issued
Control.pulse()
state, detail = one.companions.moveStatus(replaced)
check(state == "interrupted" and detail == "order_changed" and #issued == issuedBefore
    and calls[3].outcome == "interrupted" and calls[3].reason == "order_changed",
    "a new order interrupts the move and LF leaves the new order alone")
arrived[mate] = moveSerial
Control.pulse()
check(one.companions.moveStatus(replaced) == "interrupted" and #calls == 3, "a late arrival cannot finish it again")

-- A player's own Move Here is a newer order too.
states[mate].order = "follow"
local overtaken = one.companions.moveTo(mate.id, { x = 6, y = 1, z = 0 })
SC.Commands.issue(mate.id, "move_to", { x = 1, y = 6, z = 0 }, player)
issuedBefore = #issued
Control.pulse()
check(select(2, one.companions.moveStatus(overtaken)) == "order_changed" and #issued == issuedBefore,
    "a player's newer move replaces the add-on's move without a stop")

-- Until the next pulse settles it, the old move still counts as active.
states[mate].order = "follow"
local settling = one.companions.moveTo(mate.id, { x = 6, y = 2, z = 0 })
SC.Commands.issue(mate.id, "follow", nil, player)
check(select(2, one.companions.moveTo(mate.id, { x = 6, y = 3, z = 0 })) == "companion_busy"
    and one.companions.moveStatus(settling) == "pending", "the old move stays active until the next pulse")
Control.pulse()
check(select(2, one.companions.moveStatus(settling)) == "order_changed", "then it reads interrupted")
states[mate].order = "follow"

-- Time limit: 30 s plus 1.5 s per meter, at most 5 minutes; then stop and stay.
local far = one.companions.moveTo(mate.id, { x = 6, y = 8, z = 0 })
local playMs = SC.GameplayUtil.playMs
clock = clock + 600000
SC.GameplayUtil.playMs = function() return clock - 600000 end
Control.pulse()
check(one.companions.moveStatus(far) == "pending", "ten minutes of pause take nothing from the time limit")
clock, SC.GameplayUtil.playMs = clock - 600000, playMs
clock = clock + 44999
Control.pulse()
check(one.companions.moveStatus(far) == "pending", "ten meters allow 45 seconds")
clock = clock + 1
Control.pulse()
state, detail = one.companions.moveStatus(far)
check(state == "failed" and detail == "move_timed_out" and last().command == "stay" and states[mate].order == "stay",
    "a timed-out move fails and the companion stays where it stands")
states[mate].order = "follow"
local distant = one.companions.moveTo(mate.id, { x = 1000, y = 0, z = 0 })
clock = clock + 299999
Control.pulse()
check(one.companions.moveStatus(distant) == "pending", "a long move still has its cap")
clock = clock + 1
Control.pulse()
check(one.companions.moveStatus(distant) == "failed", "the limit is at most 5 minutes")

-- No path: LF's navigation gave up on this target.
states[mate].order = "follow"
local blocked = one.companions.moveTo(mate.id, { x = 7, y = 7, z = 0 })
routes[mate] = { phase = "failed", target = "9:9:0" }
Control.pulse()
check(one.companions.moveStatus(blocked) == "pending", "a failed route to another square does not count")
routes[mate] = { phase = "failed", target = "7:7:0" }
Control.pulse()
state, detail = one.companions.moveStatus(blocked)
check(state == "failed" and detail == "no_path" and last().command == "stay", "no path fails and stops the companion")
routes[mate] = nil

-- A changed order wins over a timeout: no stop on someone else's order.
states[mate].order = "follow"
local late = one.companions.moveTo(mate.id, { x = 2, y = 2, z = 0 })
SC.Commands.issue(mate.id, "guard", nil, player)
issuedBefore = #issued
clock = clock + 400000
Control.pulse()
check(select(2, one.companions.moveStatus(late)) == "order_changed" and #issued == issuedBefore,
    "after a new order, a timeout never stops the companion")

-- Death and unloading.
states[mate].order = "follow"
local lost = one.companions.moveTo(mate.id, { x = 2, y = 2, z = 0 })
mate.dead = true
issuedBefore = #issued
Control.pulse()
check(select(2, one.companions.moveStatus(lost)) == "companion_lost" and #issued == issuedBefore,
    "a dead companion's move is lost")
mate.dead, states[mate].order = nil, "follow"
local gone = one.companions.moveTo(mate.id, { x = 2, y = 2, z = 0 })
mate.unloaded = true
Control.pulse()
check(select(2, one.companions.moveStatus(gone)) == "companion_lost", "an unloaded companion's move is lost")
mate.unloaded = nil

-- Only active moves are read: idle followers are never polled.
routeReads = 0
Control.pulse()
check(routeReads == 0, "no active move, no navigation reads")
states[mate].order = "follow"
local watched = one.companions.moveTo(mate.id, { x = 2, y = 2, z = 0 })
Control.pulse()
check(routeReads == 1, "one active move, one navigation read")

-- Event plus callback; an add-on without a listener still gets its callback.
drain()
heardOne, heardTwo = {}, {}
states[other].order = "follow"
local threeCalls = {}
local threeHandle = three.companions.moveTo(other.id, { x = 2, y = 5, z = 0 }, function(result)
    threeCalls[#threeCalls + 1] = result
end)
arrived[other] = states[other].commandSerial
arrived[mate] = states[mate].commandSerial
Control.pulse()
drain()
check(#threeCalls == 1 and threeCalls[1].handle == threeHandle, "a callback runs without any listener")
check(#heardOne == 1 and heardOne[1].handle == watched and #heardTwo == 0,
    "each add-on hears only its own moves")

-- A callback error counts against the add-on; the status stays readable.
states[mate].order = "follow"
local failing = one.companions.moveTo(mate.id, { x = 3, y = 3, z = 0 }, function() error("fixture callback") end)
arrived[mate] = states[mate].commandSerial
local recordOne = recordOf("cc.one")
local errorsBefore = recordOne.errors.companions or 0
Control.pulse()
check(one.companions.moveStatus(failing) == "arrived" and recordOne.errors.companions == errorsBefore + 1,
    "a failing callback is counted and the status stays readable")

-- Q4b routes ---------------------------------------------------------------
-- LF's arrival puts the companion on the point and switches it to Stay;
-- Decision reports both serials.
local function arrive(value)
    local target = states[value].target
    if target then value.x, value.y = target.x, target.y end
    arrived[value] = states[value].commandSerial
    SC.Commands.issue(value.id, "stay", nil, player)
    held[value] = states[value].commandSerial
end
local function at(x, y, extra)
    local point = { x = x, y = y, z = 0 }
    for key, value in pairs(extra or {}) do point[key] = value end
    return point
end
local function payloadAt(entry, x, y)
    return entry.command == "move_to" and entry.payload.x == x and entry.payload.y == y
        and entry.payload.wait == nil and entry.payload.emote == nil
end

-- Shape: 1 to 16 points, each x, y, z with an optional wait and emote.
local tooMany = {}
for index = 1, 17 do tooMany[index] = at(index, 30) end
local issuedAtRoutes = #issued
local routeCases = {
    { { points = {} }, "target.points" }, { { points = 5 }, "target.points" },
    { { points = tooMany }, "target.points" }, { { points = { at(1, 30), x = 1 } }, "target.points" },
    { { points = setmetatable({ at(1, 30) }, {}) }, "target.points" },
    { { points = { at(1, 30) }, loop = true }, "target.loop" },
    { { points = { at(1, 30), at(2, 30) }, loop = "yes" }, "target.loop" },
    { { points = { at(1, 30) }, speed = 1 }, "target" },
    { { x = 1, y = 30, z = 0, points = { at(1, 30) } }, "target" },
    { { x = 1, y = 30, z = 0, wait = 5 }, "target" },
    { { points = { at(1, 30, { wait = -1 }) } }, "target.points[1].wait" },
    { { points = { at(1, 30, { wait = 601 }) } }, "target.points[1].wait" },
    { { points = { at(1, 30, { wait = 0 / 0 }) } }, "target.points[1].wait" },
    { { points = { at(1, 30, { wait = "5" }) } }, "target.points[1].wait" },
    { { points = { at(1, 30), at(2, 30, { emote = "dance" }) } }, "target.points[2].emote" },
    { { points = { at(1, 30), at(2.5, 30) } }, "target.points[2].x" },
    { { points = { at(1, 30), { x = 2, y = 30 } } }, "target.points[2].z" },
    { { points = { at(1, 30), at(2, 30, { run = true }) } }, "target.points[2]" },
    { { points = { at(1, 30), 7 } }, "target.points[2]" },
}
for _, case in ipairs(routeCases) do
    states[mate].order = "follow"
    check(field({ one.companions.moveTo(mate.id, case[1]) }, "move_invalid", case[2]),
        "a bad route names " .. case[2])
end
check(#issued == issuedAtRoutes and Control.activeCount() == 0, "a bad route gives no order")

-- A later point the game has loaded must be free; an unloaded one waits its turn.
squares["3:31"] = "taken"
check(select(2, one.companions.moveTo(mate.id, { points = { at(1, 31), at(2, 31), at(3, 31) } }))
    == "destination_invalid" and #issued == issuedAtRoutes, "a taken later point refuses the route")
squares["3:31"] = nil
squares["3:32"] = "unloaded"
local far = one.companions.moveTo(mate.id, { points = { at(1, 32), at(3, 32) } })
check(far ~= nil and payloadAt(last(), 1, 32), "an unloaded later point is checked when its leg starts")
check(one.companions.stopMove(far) == true, "stopMove ends an active route")
squares["3:32"] = nil

-- A three-stop walk: straight on, a five-second stop with a wave, the end.
states[mate].order = "follow"
drain()
reachedOne, heardOne = {}, {}
local walked = {}
local emotesBefore = #emotes
local trip = one.companions.moveTo(mate.id, { points = { at(10, 40), at(12, 40, { wait = 5, emote = "wavehi" }),
    at(14, 40) } }, function(data) walked[#walked + 1] = data end)
check(trip ~= nil and payloadAt(last(), 10, 40), "a route starts with its first point")
local status, why, point, round = one.companions.moveStatus(trip)
check(status == "pending" and why == nil and point == 1 and round == 1, "the status names the first point")
arrive(mate)
Control.pulse()
drain()
check(#reachedOne == 1 and reachedOne[1].point == 1 and reachedOne[1].round == 1 and reachedOne[1].handle == trip
    and reachedOne[1].id == mate.id and payloadAt(last(), 12, 40), "a stop with no wait goes straight on")
check(select(3, one.companions.moveStatus(trip)) == 2, "the status names the point being walked to")
arrive(mate)
local issuedAtStop = #issued
Control.pulse()
drain()
check(#reachedOne == 2 and reachedOne[2].point == 2 and #emotes == emotesBefore + 1
    and emotes[#emotes].emote == "wavehi" and emotes[#emotes].subject == mate, "the stop's wave plays on arrival")
check(#issued == issuedAtStop and one.companions.moveStatus(trip) == "pending"
    and select(3, one.companions.moveStatus(trip)) == 2, "the companion holds at the stop")
clock = clock + 4000
Control.pulse()
check(#issued == issuedAtStop, "the stop holds for its full wait")
clock = clock + 1000
Control.pulse()
check(payloadAt(last(), 14, 40) and #emotes == emotesBefore + 1, "after the wait the next leg starts, once")
arrive(mate)
Control.pulse()
drain()
status, why, point, round = one.companions.moveStatus(trip)
check(status == "arrived" and why == nil and point == 3 and round == 1 and #walked == 1
    and walked[1].outcome == "arrived", "the last stop finishes the route once")
check(#reachedOne == 3 and reachedOne[3].point == 3 and #heardOne == 1 and heardOne[1].handle == trip,
    "the last stop is reached before the route finishes")
local reachedKeys = 0
for _ in pairs(reachedOne[1]) do reachedKeys = reachedKeys + 1 end
check(reachedKeys == 4, "move.reached carries id, handle, point and round only")
check(#reachedTwo == 0, "another add-on never hears these stops")

-- A plain move reaches its one point too.
states[mate].order = "follow"
drain()
reachedOne = {}
local single = one.companions.moveTo(mate.id, { x = 16, y = 40, z = 0 })
arrive(mate)
Control.pulse()
drain()
check(#reachedOne == 1 and reachedOne[1].handle == single and reachedOne[1].point == 1
    and one.companions.moveStatus(single) == "arrived", "a plain move reaches point 1, then arrives")

-- A final stop with no wait arrives even if a newer order came in that same second.
states[mate].order = "follow"
local raced = one.companions.moveTo(mate.id, { x = 18, y = 40, z = 0 })
arrive(mate)
SC.Commands.issue(mate.id, "follow", nil, player)
local issuedAtRace = #issued
Control.pulse()
check(one.companions.moveStatus(raced) == "arrived" and #issued == issuedAtRace and states[mate].order == "follow",
    "an arrival followed by a newer order in the same second still arrives")

-- The final stop's wait holds the finish; an emote that cannot play is skipped.
states[mate].order = "follow"
local skipped = one.companions.moveTo(mate.id, { points = { at(10, 41, { emote = "salute" }), at(12, 41) } })
owners[mate] = "fixture-owner"
emotesBefore = #emotes
arrive(mate)
issuedAtStop = #issued
Control.pulse()
check(#emotes == emotesBefore and #issued == issuedAtStop, "a busy companion holds for the emote")
clock = clock + 3000
Control.pulse()
check(#emotes == emotesBefore and payloadAt(last(), 12, 41), "an emote that cannot play in time is skipped")
owners[mate] = nil
check(one.companions.stopMove(skipped) == true and last().command == "stay",
    "stopMove while walking gives Stay")

local lingering = one.companions.moveTo((function() states[mate].order = "follow"; return mate.id end)(),
    { points = { at(10, 42), at(12, 42, { wait = 3 }) } })
arrive(mate); Control.pulse()
arrive(mate); Control.pulse()
check(one.companions.moveStatus(lingering) == "pending", "the final stop's wait holds the finish")
clock = clock + 3000
Control.pulse()
check(one.companions.moveStatus(lingering) == "arrived", "then the route arrives")

-- A player's order during a stop ends the route without a Stay.
states[mate].order = "follow"
local paused = {}
local waiting = one.companions.moveTo(mate.id, { points = { at(10, 43, { wait = 10 }), at(12, 43) } },
    function(data) paused[#paused + 1] = data end)
arrive(mate)
Control.pulse()
SC.Commands.issue(mate.id, "follow", nil, player)
local issuedAtPlayer = #issued
Control.pulse()
check(select(2, one.companions.moveStatus(waiting)) == "order_changed" and #issued == issuedAtPlayer
    and states[mate].order == "follow" and #paused == 1 and paused[1].reason == "order_changed",
    "a player's order during a stop ends the route and keeps the order")

-- In a scene nobody takes an add-on's walk, order or gesture (user, 2026-12-27).
states[mate].order = "follow"
local inScene, talking = true, false
SC.AddonScenes = { hasPerson = function(id) return inScene and id == mate.id end }
SC.Positioning = { activeConversation = function(value) return talking and value == mate and {} or nil end }
local issuedInScene, emotesInScene = #issued, #emotes
local refused, whyRefused = one.companions.moveTo(mate.id, at(12, 47))
check(refused == nil and whyRefused == "companion_busy", "no walk out of a scene")
refused, whyRefused = one.companions.order(mate.id, "guard")
check(refused == false and whyRefused == "companion_busy", "no add-on's order into a scene")
refused, whyRefused = one.companions.emote(mate.id, "salute")
check(refused == false and whyRefused == "companion_busy", "no add-on's gesture into a scene")
check(#issued == issuedInScene and #emotes == emotesInScene, "nothing reached them")
inScene = false
check(not Control.onErrand(mate), "someone who follows is free")
local staged = one.companions.moveTo(mate.id, { points = { at(10, 47, { wait = 10 }), at(12, 47) } })
check(Control.onErrand(mate), "someone on a route is on an errand")
arrive(mate)
Control.pulse()
check(states[mate].order == "stay" and Control.onErrand(mate), "also at its stops")
clock = clock + 10000
Control.pulse()
check(payloadAt(last(), 12, 47), "then the next leg starts")
talking = true
for _ = 1, 60 do clock = clock + 1000; Control.pulse() end
talking = false
Control.pulse()
check(one.companions.moveStatus(staged) == "pending", "a talk on the way takes nothing from the leg's time limit")
SC.Commands.issue(mate.id, "guard", nil, player)
Control.pulse()
check(select(2, one.companions.moveStatus(staged)) == "order_changed", "an order still ends it")
check(not Control.onErrand(mate), "and the errand is over")
for _, order in ipairs({ "move_to", "check_room", "interact" }) do
    states[mate].order = order
    check(Control.onErrand(mate), "the player's " .. order .. " is an errand")
end
SC.AddonScenes, SC.Positioning = nil, nil

-- Loops: round two starts at point 1 and stopMove ends the loop at once.
states[mate].order = "follow"
drain()
reachedOne, heardOne = {}, {}
local loopDone = {}
local loop = one.companions.moveTo(mate.id, { points = { at(20, 44), at(22, 44) }, loop = true },
    function(data) loopDone[#loopDone + 1] = data end)
arrive(mate); Control.pulse()
arrive(mate); Control.pulse()
check(payloadAt(last(), 20, 44) and select(3, one.companions.moveStatus(loop)) == 1
    and select(4, one.companions.moveStatus(loop)) == 2, "after the last point round two walks to point 1")
arrive(mate); Control.pulse()
drain()
check(#reachedOne == 3 and reachedOne[3].point == 1 and reachedOne[3].round == 2, "move.reached counts rounds")
check(one.companions.stopMove(loop) == true and #loopDone == 1 and loopDone[1].reason == "move_stopped",
    "stopMove runs the callback before it returns")
status, why, point, round = one.companions.moveStatus(loop)
check(status == "interrupted" and why == "move_stopped" and point == 2 and round == 2 and last().command == "stay",
    "the stopped loop reads interrupted / move_stopped and the companion stays")
drain()
check(#heardOne == 1 and heardOne[1].reason == "move_stopped", "move.finished reports the stop")
check(select(2, one.companions.stopMove(loop)) == "move_not_found"
    and select(2, one.companions.stopMove("lf-move:0:0")) == "move_not_found"
    and select(2, one.companions.stopMove(7)) == "move_not_found", "stopMove refuses a finished or unknown move")
states[mate].order = "follow"
local story, observed = { stage = "waiting" }, {}
local guideHandle, stop = LFDefinitionTimingExamples.startWalk(one, mate.id, { x = 20, y = 45, z = 0 },
    story, function(outcome, stage) observed = { outcome, stage, #heardOne } end)
check(guideHandle and story.stage == "walking" and not observed[1], "the timing guide starts without calling back")
check(stop() and observed[1] == "interrupted" and observed[2] == "waiting" and observed[3] == 1,
    "the timing guide commits its state and reads the ending before event delivery")
check(LFDefinitionTimingExamples.recover(one, mate.id, guideHandle) == "interrupted",
    "the timing guide recovers its status before receiving the event")
drain()
states[mate].order = "follow"
local theirs = one.companions.moveTo(mate.id, { x = 20, y = 45, z = 0 })
check(select(2, two.companions.stopMove(theirs)) == "move_not_found"
    and one.companions.moveStatus(theirs) == "pending", "stopMove never ends another add-on's move")
arrive(mate)
local holdingRoute = (function()
    Control.pulse()
    states[mate].order = "follow"
    return one.companions.moveTo(mate.id, { points = { at(20, 46, { wait = 30 }), at(22, 46) } })
end)()
arrive(mate)
Control.pulse()
local issuedAtHold = #issued
check(one.companions.stopMove(holdingRoute) == true and #issued == issuedAtHold,
    "stopMove during a stop leaves the Stay LF already gave")

-- A loop has no overall limit; each leg keeps its own.
states[mate].order = "follow"
local patrol = one.companions.moveTo(mate.id, { points = { at(30, 47), at(32, 47) }, loop = true })
-- Legs between these points are 2 m: 33 s each.
for _ = 1, 12 do
    clock = clock + 30000
    arrive(mate)
    Control.pulse()
end
check(one.companions.moveStatus(patrol) == "pending" and select(4, one.companions.moveStatus(patrol)) == 7,
    "a loop outlasts five minutes while every leg arrives in time")
clock = clock + 32999
Control.pulse()
check(one.companions.moveStatus(patrol) == "pending", "a leg has 30 s plus 1.5 s per meter")
clock = clock + 1
Control.pulse()
check(select(2, one.companions.moveStatus(patrol)) == "move_timed_out" and last().command == "stay",
    "a leg past its own limit fails the loop and the companion stays")

-- The next leg waits out danger and a camp worker, within its own limit.
states[mate].order = "follow"
local guarded = one.companions.moveTo(mate.id, { points = { at(40, 48), at(42, 48) } })
arrive(mate)
threats[mate] = 1
local issuedAtDanger = #issued
Control.pulse()
check(#issued == issuedAtDanger and one.companions.moveStatus(guarded) == "pending", "danger holds the next leg")
threats[mate] = nil
pendingNext = true
Control.pulse()
check(#issued == issuedAtDanger + 1 and states[mate].pending == nil and one.companions.moveStatus(guarded) == "pending",
    "a camp worker who cannot stop yet holds the next leg and keeps no retry")
Control.pulse()
check(payloadAt(last(), 42, 48), "the next leg starts once the worker can stop")
check(one.companions.stopMove(guarded) == true, "the guarded route stops")
states[mate].order = "follow"
local stuck = one.companions.moveTo(mate.id, { points = { at(40, 49), at(42, 49) } })
arrive(mate)
threats[mate] = 1
Control.pulse()
clock = clock + 30000 + 1500 * 2 - 1
Control.pulse()
check(one.companions.moveStatus(stuck) == "pending", "the held leg's clock starts when the stop ends")
clock = clock + 1
Control.pulse()
check(select(2, one.companions.moveStatus(stuck)) == "move_timed_out", "a leg that never starts times out")
threats[mate] = nil

-- A player's order while the next leg waits ends the route without a Stay.
states[mate].order = "follow"
local heldBack = one.companions.moveTo(mate.id, { points = { at(40, 52), at(42, 52) } })
arrive(mate)
threats[mate] = 1
Control.pulse()
SC.Commands.issue(mate.id, "guard", nil, player)
local issuedAtGuard = #issued
Control.pulse()
check(select(2, one.companions.moveStatus(heldBack)) == "order_changed" and #issued == issuedAtGuard
    and states[mate].order == "guard", "a player's order while the next leg waits ends the route")
threats[mate] = nil

-- An emote that plays late still runs before the next leg.
states[mate].order = "follow"
local late = one.companions.moveTo(mate.id, { points = { at(40, 53, { emote = "salute" }), at(42, 53) } })
owners[mate] = "fixture-owner"
arrive(mate)
local lateStart = #issued
Control.pulse()
clock = clock + 2000
owners[mate] = nil
emotesBefore = #emotes
Control.pulse()
clock = clock + 1000
Control.pulse()
check(#emotes == emotesBefore + 1 and #issued == lateStart, "a late emote holds the stop while it plays")
clock = clock + 1500
Control.pulse()
check(payloadAt(last(), 42, 53), "then the next leg starts")
check(one.companions.stopMove(late) == true, "the late-emote route stops")

-- A next point that became taken ends the route; an unloaded one waits.
states[mate].order = "follow"
local blocked = one.companions.moveTo(mate.id, { points = { at(50, 50), at(52, 50) } })
squares["52:50"] = "taken"
arrive(mate)
Control.pulse()
check(select(1, one.companions.moveStatus(blocked)) == "failed"
    and select(2, one.companions.moveStatus(blocked)) == "no_path", "a taken next point fails as no_path")
squares["52:50"] = nil
states[mate].order = "follow"
local unloaded = one.companions.moveTo(mate.id, { points = { at(50, 51), at(52, 51) } })
squares["52:51"] = "unloaded"
arrive(mate)
issuedAtHold = #issued
Control.pulse()
check(#issued == issuedAtHold and one.companions.moveStatus(unloaded) == "pending", "an unloaded next point waits")
squares["52:51"] = nil
Control.pulse()
check(payloadAt(last(), 52, 51), "then its leg starts once loaded")
check(one.companions.stopMove(unloaded) == true, "the unloaded route stops")
mate.x, mate.y = 0, 0
states[mate].order = "follow"
drain()
reachedOne, heardOne = {}, {}

do
    states[mate].order, states[other].order = "follow", "follow"
    local successor, stopped, finished
    local firstMove = assert(one.companions.moveTo(mate.id, at(2, 8), function()
        successor = one.companions.moveTo(mate.id, at(3, 8), function()
            finished = (finished or 0) + 1
        end)
        one.companions.order(mate.id, "stay")
        one.companions.stopMove(stopped)
    end))
    stopped = assert(one.companions.moveTo(other.id, at(4, 8)))
    arrive(mate)
    Control.pulse()
    check(one.companions.moveStatus(firstMove) == "arrived"
        and select(2, one.companions.moveStatus(stopped)) == "move_stopped",
        "finishing a route can synchronously stop a second route")
    check(successor and one.companions.moveStatus(successor) == "pending" and not finished,
        "a route created by a finish callback waits for the next service pulse")
    Control.pulse()
    check(select(2, one.companions.moveStatus(successor)) == "order_changed" and finished == 1,
        "the next pulse settles the successor's superseding order once")
end

-- History keeps the last 32 finished moves per add-on.
local first
for index = 1, 33 do
    states[other].order = "follow"
    local each = one.companions.moveTo(other.id, { x = 2, y = 10 + index, z = 0 })
    first = first or each
    arrived[other] = states[other].commandSerial
    Control.pulse()
end
check(select(2, one.companions.moveStatus(first)) == "move_not_found"
    and one.companions.moveStatus(handle) == nil, "the 33rd finished move drops the oldest")

-- The module itself drops a disabled owner's callback, whatever the API layer does.
states[mate].order = "follow"
local rawCalls = 0
local raw = Control.moveTo("cc.raw", mate.id, { x = 4, y = 6, z = 0 }, function() rawCalls = rawCalls + 1 end)
Control.dropOwner("cc.raw")
Control.pulse()
check(raw and rawCalls == 0 and select(2, Control.moveStatus("cc.raw", raw)) == "addon_disabled",
    "a dropped owner's callback never runs")

-- Disabled after a newer order: the add-on's move ends, the newer order stays.
states[mate].order = "follow"
local stale = three.companions.moveTo(mate.id, { x = 5, y = 5, z = 0 })
SC.Commands.issue(mate.id, "guard", nil, player)
Host.disable(recordOf("cc.three"), "companions", "test")
issuedBefore = #issued
Control.pulse()
check(select(2, Control.moveStatus("cc.three", stale)) == "addon_disabled" and #issued == issuedBefore
    and states[mate].order == "guard", "a disabled add-on never stops a newer order")

-- A disabled add-on: the callback is dropped, the move ends and the companion stays.
states[mate].order = "follow"
local disabledCalls = 0
local dropped = two.companions.moveTo(mate.id, { x = 4, y = 4, z = 0 }, function() disabledCalls = disabledCalls + 1 end)
Host.disable(recordOf("cc.two"), "companions", "test")
check(select(2, two.companions.moveStatus(dropped)) == "api_unavailable"
    and select(2, two.companions.moveTo(other.id, { x = 1, y = 1, z = 0 })) == "api_unavailable"
    and select(2, two.companions.order(other.id, "stay")) == "api_unavailable"
    and select(2, two.companions.stopMove(dropped)) == "api_unavailable"
    and select(2, two.companions.emote(other.id, "wavehi")) == "api_unavailable", "a disabled add-on is refused")
Control.pulse()
check(disabledCalls == 0 and Control.moveStatus("cc.two", dropped) == "interrupted"
    and select(2, Control.moveStatus("cc.two", dropped)) == "addon_disabled" and last().command == "stay",
    "its move ends as addon_disabled without a callback and the companion stays")

-- Moves are never saved, and teardown forgets every handle.
local saved, sections = false, SC.SaveSections.definitions()
for _, row in ipairs(sections) do
    saved = saved or row.ownerKey == "CompanionControl"
end
check(#sections > 0 and not saved and Control.export == nil and Control.restore == nil, "moves have no save section")
states[mate].order = "follow"
local open = one.companions.moveTo(mate.id, { x = 1, y = 2, z = 0 })
Control.reset()
clock = clock + 5000
check(select(2, one.companions.moveStatus(open)) == "move_not_found"
    and select(2, one.companions.moveStatus(failing)) == "move_not_found", "teardown forgets every handle")
states[mate].order = "follow"
local fresh = one.companions.moveTo(mate.id, { x = 1, y = 3, z = 0 })
local function prefixOf(value) return string.match(value, "^(lf%-move:%d+:)") end
check(prefixOf(fresh) ~= nil and prefixOf(open) ~= nil and prefixOf(fresh) ~= prefixOf(open),
    "a new session's handles cannot match an old session's")

SC_TEST_REPORT = "API_COMPANION_CONTROL_PASS checks=" .. tostring(checks)
