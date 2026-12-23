-- SPDX-License-Identifier: MIT
-- API 1.4 step Q4a through the public facade, before 1.4 is published:
-- lf.companions.moveTo / moveStatus with the owner-only move.finished event,
-- lf.companions.order for LF's built-in orders, and lf.companions.emote.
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
SC.NativeActions = { activityStatus = function(value) return activity[value] or "none" end }
local arrived, routes, routeReads = {}, {}, 0
SC.Decision = { arrivedMoveSerial = function(value) return arrived[value] end }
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

-- Add-ons: two on the 1.4 preview, one on 1.3.
check(Host.preview("1.4"), "the preview hook opens 1.4 before any add-on")
local one = assert(API.addon({ id = "cc.one", name = "Control one", version = "1", api = "1.4" }))
local two = assert(API.addon({ id = "cc.two", name = "Control two", version = "1", api = "1.4" }))
local three = assert(API.addon({ id = "cc.three", name = "Control three", version = "1", api = "1.4" }))
local old = assert(API.addon({ id = "cc.old", name = "Control old", version = "1", api = "1.3" }))
check(type(one.companions.moveTo) == "function" and type(one.companions.moveStatus) == "function"
    and type(one.companions.order) == "function" and type(one.companions.emote) == "function",
    "a 1.4 add-on has moveTo, moveStatus, order and emote")
check(old.companions.moveTo == nil and old.companions.order == nil and old.companions.emote == nil
    and type(old.companions.get) == "function", "a 1.3 add-on keeps only the 1.3 companion calls")
local heardOne, heardTwo = {}, {}
check(one.events.on("move.finished", function(data) heardOne[#heardOne + 1] = data end)
    and two.events.on("move.finished", function(data) heardTwo[#heardTwo + 1] = data end),
    "a 1.4 add-on can listen to move.finished")
local oldListens, oldReason = old.events.on("move.finished", function() error("1.3 heard 1.4") end)
check(not oldListens and oldReason == "event_not_public", "a 1.3 add-on cannot listen to it")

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
    Control.pulse(clock)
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
Control.pulse(clock + 1000)
check(one.companions.moveStatus(handle) == "pending" and #calls == 0, "nothing changed: still pending")
arrived[mate] = states[mate].commandSerial
Control.pulse(clock + 2000)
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
Control.pulse(clock + 3000)
check(#calls == 1, "a finished move never calls back twice")

-- Immediate arrival still calls back later, never inside moveTo.
states[mate].order = "follow"
local immediate = one.companions.moveTo(mate.id, { x = 0, y = 1, z = 0 }, function(result)
    calls[#calls + 1] = result
end)
arrived[mate] = states[mate].commandSerial
check(#calls == 1 and one.companions.moveStatus(immediate) == "pending", "no callback before moveTo returns")
Control.pulse(clock)
check(#calls == 2 and calls[2].outcome == "arrived", "the immediate arrival calls back on the next pulse")

-- A newer player order interrupts and is never touched.
states[mate].order = "follow"
local replaced = one.companions.moveTo(mate.id, { x = 6, y = 0, z = 0 }, function(result) calls[#calls + 1] = result end)
local moveSerial = states[mate].commandSerial
SC.Commands.issue(mate.id, "follow", nil, player)
local issuedBefore = #issued
Control.pulse(clock)
state, detail = one.companions.moveStatus(replaced)
check(state == "interrupted" and detail == "order_changed" and #issued == issuedBefore
    and calls[3].outcome == "interrupted" and calls[3].reason == "order_changed",
    "a new order interrupts the move and LF leaves the new order alone")
arrived[mate] = moveSerial
Control.pulse(clock)
check(one.companions.moveStatus(replaced) == "interrupted" and #calls == 3, "a late arrival cannot finish it again")

-- A player's own Move Here is a newer order too.
states[mate].order = "follow"
local overtaken = one.companions.moveTo(mate.id, { x = 6, y = 1, z = 0 })
SC.Commands.issue(mate.id, "move_to", { x = 1, y = 6, z = 0 }, player)
issuedBefore = #issued
Control.pulse(clock)
check(select(2, one.companions.moveStatus(overtaken)) == "order_changed" and #issued == issuedBefore,
    "a player's newer move replaces the add-on's move without a stop")

-- Until the next pulse settles it, the old move still counts as active.
states[mate].order = "follow"
local settling = one.companions.moveTo(mate.id, { x = 6, y = 2, z = 0 })
SC.Commands.issue(mate.id, "follow", nil, player)
check(select(2, one.companions.moveTo(mate.id, { x = 6, y = 3, z = 0 })) == "companion_busy"
    and one.companions.moveStatus(settling) == "pending", "the old move stays active until the next pulse")
Control.pulse(clock)
check(select(2, one.companions.moveStatus(settling)) == "order_changed", "then it reads interrupted")
states[mate].order = "follow"

-- Time limit: 30 s plus 1.5 s per meter, at most 5 minutes; then stop and stay.
local far = one.companions.moveTo(mate.id, { x = 6, y = 8, z = 0 })
Control.pulse(clock + 44999)
check(one.companions.moveStatus(far) == "pending", "ten meters allow 45 seconds")
Control.pulse(clock + 45000)
state, detail = one.companions.moveStatus(far)
check(state == "failed" and detail == "move_timed_out" and last().command == "stay" and states[mate].order == "stay",
    "a timed-out move fails and the companion stays where it stands")
states[mate].order = "follow"
local distant = one.companions.moveTo(mate.id, { x = 1000, y = 0, z = 0 })
Control.pulse(clock + 299999)
check(one.companions.moveStatus(distant) == "pending", "a long move still has its cap")
Control.pulse(clock + 300000)
check(one.companions.moveStatus(distant) == "failed", "the limit is at most 5 minutes")

-- No path: LF's navigation gave up on this target.
states[mate].order = "follow"
local blocked = one.companions.moveTo(mate.id, { x = 7, y = 7, z = 0 })
routes[mate] = { phase = "failed", target = "9:9:0" }
Control.pulse(clock)
check(one.companions.moveStatus(blocked) == "pending", "a failed route to another square does not count")
routes[mate] = { phase = "failed", target = "7:7:0" }
Control.pulse(clock)
state, detail = one.companions.moveStatus(blocked)
check(state == "failed" and detail == "no_path" and last().command == "stay", "no path fails and stops the companion")
routes[mate] = nil

-- A changed order wins over a timeout: no stop on someone else's order.
states[mate].order = "follow"
local late = one.companions.moveTo(mate.id, { x = 2, y = 2, z = 0 })
SC.Commands.issue(mate.id, "guard", nil, player)
issuedBefore = #issued
Control.pulse(clock + 400000)
check(select(2, one.companions.moveStatus(late)) == "order_changed" and #issued == issuedBefore,
    "after a new order, a timeout never stops the companion")

-- Death and unloading.
states[mate].order = "follow"
local lost = one.companions.moveTo(mate.id, { x = 2, y = 2, z = 0 })
mate.dead = true
issuedBefore = #issued
Control.pulse(clock)
check(select(2, one.companions.moveStatus(lost)) == "companion_lost" and #issued == issuedBefore,
    "a dead companion's move is lost")
mate.dead, states[mate].order = nil, "follow"
local gone = one.companions.moveTo(mate.id, { x = 2, y = 2, z = 0 })
mate.unloaded = true
Control.pulse(clock)
check(select(2, one.companions.moveStatus(gone)) == "companion_lost", "an unloaded companion's move is lost")
mate.unloaded = nil

-- Only active moves are read: idle followers are never polled.
routeReads = 0
Control.pulse(clock)
check(routeReads == 0, "no active move, no navigation reads")
states[mate].order = "follow"
local watched = one.companions.moveTo(mate.id, { x = 2, y = 2, z = 0 })
Control.pulse(clock)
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
Control.pulse(clock)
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
Control.pulse(clock)
check(one.companions.moveStatus(failing) == "arrived" and recordOne.errors.companions == errorsBefore + 1,
    "a failing callback is counted and the status stays readable")

-- History keeps the last 32 finished moves per add-on.
local first
for index = 1, 33 do
    states[other].order = "follow"
    local each = one.companions.moveTo(other.id, { x = 2, y = 10 + index, z = 0 })
    first = first or each
    arrived[other] = states[other].commandSerial
    Control.pulse(clock)
end
check(select(2, one.companions.moveStatus(first)) == "move_not_found"
    and one.companions.moveStatus(handle) == nil, "the 33rd finished move drops the oldest")

-- The module itself drops a disabled owner's callback, whatever the API layer does.
states[mate].order = "follow"
local rawCalls = 0
local raw = Control.moveTo("cc.raw", mate.id, { x = 4, y = 6, z = 0 }, function() rawCalls = rawCalls + 1 end)
Control.dropOwner("cc.raw")
Control.pulse(clock)
check(raw and rawCalls == 0 and select(2, Control.moveStatus("cc.raw", raw)) == "addon_disabled",
    "a dropped owner's callback never runs")

-- Disabled after a newer order: the add-on's move ends, the newer order stays.
states[mate].order = "follow"
local stale = three.companions.moveTo(mate.id, { x = 5, y = 5, z = 0 })
SC.Commands.issue(mate.id, "guard", nil, player)
Host.disable(recordOf("cc.three"), "companions", "test")
issuedBefore = #issued
Control.pulse(clock)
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
    and select(2, two.companions.emote(other.id, "wavehi")) == "api_unavailable", "a disabled add-on is refused")
Control.pulse(clock)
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
