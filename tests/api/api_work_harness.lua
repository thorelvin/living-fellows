-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local byId, actors, beats, installed = {}, {}, 1000, {}
local commands = SC.Commands
local stopCount, starts, calls, checked = 0, 0, 0, 0
local decline, unavailable, malformed, inWorldFrame
local activeAction
local expectedPostX = 64
local drivingOwner, seatedDriver
local firstFailure
local function check(ok, description)
    checked = checked + 1
    if not ok then firstFailure = firstFailure or description end
    assert(firstFailure == nil, firstFailure)
end
local function copy(source)
    local result = {}
    for key, value in pairs(source) do result[key] = value end
    return result
end

SC.State.active = true
SC.GameplayUtil = {
    config = SC.Config.get, nowMs = function() return beats end,
    copyShallow = copy, isDead = function() return false end, isValidActor = function() return true end, stop = function() end,
    idOf = function(actor) return actor.id end,
    modData = function(actor) return actor.data end,
    position = function(point) return point.x, point.y, point.z end,
    squareOf = function() return nil end,
    call = function(actor, method, ...)
        if actor and type(actor[method]) == "function" then return actor[method](actor, ...), true end
        return nil, false
    end,
    resolveActor = function(id) local row = byId[id] return row and row.actor, row end,
    registryLiving = function() return actors end,
    safeSubsystem = function(_, _, fn, ...) return pcall(fn, ...) end,
}
local registry = SC.Registry
registry.byId = function(id) return byId[id] end
registry.isActive = function(actor, id) return byId[id] and byId[id].actor == actor end
SC.Driving = {
    stop = function() stopCount = stopCount + 1 return true end,
    ownsControl = function(actor) return actor == drivingOwner or SC.Driving.isDriver(actor) end,
    isDriver = function(actor) return actor == seatedDriver end,
}
SC.Runtime = { frameSerial = function() return inWorldFrame end }
local offer
SC.Decision = {
    define = function(id, config) installed[id] = config return true end,
    bindAddonOffers = function(fn) offer = fn end,
    cancelWork = function() return true end,
}
SC.AddonTimedActions = {
    isTracking = function() return false end,
    poll = function(actor, action)
        if activeAction and activeAction.actor == actor and activeAction.action == action then
            return activeAction.status
        end
        return "none"
    end,
    start = function(actor, id, callback)
        starts = starts + 1
        local queued = false
        local ok, why = callback({ queue = function(item)
            queued = item.character == actor
            return queued
        end }, actor)
        check(queued and ok ~= false, "the exact actor reached the scoped action: " .. tostring(why))
        activeAction = { actor = actor, action = id, status = "active" }
        return true, "active"
    end,
    cancel = function(actor)
        if activeAction and activeAction.actor == actor then activeAction = nil end
        return true
    end,
}

local function addon(id, api)
    return assert(SC.API.addon { id = id, api = api, name = "Fixture", version = "1.0" })
end
local older = addon("example.older", "1.2")
check(older.orders == nil and older.behaviors == nil and older.timedActions == nil,
    "API 1.2 handle does not gain work registrations")
local lf = addon("example.door", "1.3")
local function definition(name, menu)
    return { name = name, menu = menu, label = "Hold", groupable = true,
        available = function(id, context) return id ~= unavailable and context.menu == menu end,
        payload = function(id, context)
            if context.at then return { post = context.at, marker = name } end
            return { marker = name }
        end,
        apply = function(id, data, context)
            local applied, reason = commands.issue(id, "follow", nil, {})
            check(applied == false and reason == "addon_callback_busy", "intent callback cannot issue a recursive order")
            local grouped, groupReason = commands.issueGroup("Alpha", "follow", nil, {})
            check(grouped == false and groupReason == "addon_callback_busy", "intent callback cannot recursively issue a group order")
            if id == decline then return nil end
            if malformed then return setmetatable({}, {}) end
            if context.at then context.at.x = -100 end
            return { behavior = "example.door:guard", data = data }
        end }
end
local okay, reason, path = lf.orders.define(definition("bad", "any"))
check(not okay and reason == "order_invalid" and path == "menu", "malformed menu has exact field")
check(lf.orders.define(definition("hold", "ground")), "register ground order before its referenced decision")
check(lf.orders.define(definition("stand", "person")), "register person order")
okay, reason, path = lf.orders.define(definition("hold", "ground"))
check(not okay and reason == "order_taken" and path == "name", "duplicate has exact name path")
check(lf.timedActions.define { name = "hold", start = function(actor, kit, data)
    check(data.marker == "hold" and data.post.x == expectedPostX, "native data is detached and belongs to this intent")
    return kit.queueTrackedWork({ character = actor })
end }, "register timed action")
check(lf.behaviors.define { name = "guard", tier = "routine", intervalMs = 300,
    propose = function(_, context)
        calls = calls + 1
        if context.data then return { action = "example.door:hold", data = context.data } end
    end }, "register behavior")
check(SC.ApiHost.seal(), "host binds normally")
check(offer and installed["example.door:guard"], "registered kind enters the decision registry")
check(not lf.orders.define(definition("late", "person")), "late registration refused")

local function actor(id)
    local item = { id = id, x = 10, y = 10, z = 0, data = { SC_Recruited = true,
        SC_Order = "follow", SC_Group = "Alpha", SC_CommandSerial = 10, SC_MoveModeVersion = 2 } }
    function item:getModData() return self.data end
    byId[id] = { id = id, recruited = true, actor = item, state = { order = { current = "follow" } } }
    actors[#actors + 1] = item
    return item
end
local first, second = actor("sc-first"), actor("sc-second")
local target = { at = { x = 64, y = 65, z = 0 }, scope = "group", group = "Alpha" }
decline = second.id
okay, reason = commands.issue(first.id, "example.door:hold", target)
check(not okay and reason == "group_prevalidation:order_declined" and stopCount == 0,
    "second member refusal preserves both vehicle owners: " .. tostring(reason) .. " stops=" .. stopCount)
check(commands.peek(first).order == "follow" and first.data.SC_CommandSerial == 10
    and commands.peek(second).order == "follow" and second.data.SC_CommandSerial == 10,
    "the two prior orders and serials survive")
decline, unavailable = nil, first.id
okay, reason = commands.issue(first.id, "example.door:hold", { at = target.at })
check(not okay and reason == "order_unavailable" and stopCount == 0, "stale click eligibility is checked again")
unavailable, malformed = nil, true
okay, reason = commands.issue(first.id, "example.door:hold", { at = target.at })
check(not okay and reason == "order_intent_invalid" and stopCount == 0, "tainted result cannot preempt")
malformed = nil

drivingOwner = second
okay, reason = commands.issue(first.id, "example.door:hold", target)
check(not okay and reason == "group_prevalidation:driver_has_control" and stopCount == 0
    and first.data.SC_CommandSerial == 10 and second.data.SC_CommandSerial == 10,
    "a second member's existing driving lease refuses the group before any first-member stop")
drivingOwner, seatedDriver = nil, second
okay, reason = commands.issue(first.id, "example.door:hold", target)
check(not okay and reason == "group_prevalidation:driver_has_control" and stopCount == 0
    and first.data.SC_CommandSerial == 10 and second.data.SC_CommandSerial == 10,
    "a second member in the driver seat refuses the group without command mutation")
seatedDriver = nil

check(commands.issue(first.id, "example.door:hold", target), "commit accepted group order")
for _, member in ipairs({ first, second }) do
    local external = commands.export(member)
    local committed = byId[member.id].state.order
    check(committed.current == "example.door:hold" and committed.commandSerial == 11 and stopCount == 0,
        "a quiet add-on group commits reversible command state without native drive stops")
    check(external.addonIntent.data.post.x == 64 and committed.addonIntent.serial == 11,
        "save export and registry have the exact intent")
    external.addonIntent.data.post.x = -1
    check(committed.addonIntent.data.post.x == 64, "export is detached")
end
local old = byId[first.id].state.order.addonIntent
check(not SC.OrderRegistry.copyAddonIntent("example.door:hold", old, 10), "old serial cannot acquire intent")
check(registry.savedOrder("example.missing:post", true) ~= "example.missing:post", "missing order restores default")
check(registry.savedOrder("example.door:hold", true, nil, 11) ~= "example.door:hold",
    "a recognized order with no exact durable intent restores default")
for _, serial in ipairs({ 11.5, 10000001 }) do
    local malformedSerial = { order = old.order, behavior = old.behavior, data = old.data, serial = serial }
    check(registry.savedOrder(old.order, true, malformedSerial, serial) ~= old.order,
        "an intent cannot restore with a serial changed by normalization")
end
check(registry.savedOrder(old.order, true, old, 11) == old.order, "valid saved order preserves its exact intent")
local function restoreOrder(id, storedOrder)
    local companion = { id = id, __class = "IsoSurvivor", data = {} }
    function companion:getModData() return self.data end
    local restored = assert(registry.register(companion, {
        id = id, recruited = true, restored = true, state = { order = storedOrder },
    }))
    byId[id] = restored
    return companion, restored
end
local storedOrder = assert(SC.StableValue.copyStrict(byId[second.id].state.order, { maxDepth = 8, maxEntries = 128 }))
local coldActor, coldRecord = restoreOrder("sc-door-cold", storedOrder)
local coldCommands = commands.peek(coldActor)
check(coldRecord.state.order.addonIntent ~= nil and coldRecord.state.order.addonIntent ~= storedOrder.addonIntent
    and coldCommands.order == old.order and coldCommands.commandSerial == 11 and coldCommands.addonIntent ~= nil
    and coldCommands.addonIntent.data.post.x == 64,
    "cold registry and command state preserve the detached exact add-on payload")
storedOrder.addonIntent.data.post.x = -2
check(coldCommands.addonIntent.data.post.x == 64, "restored command payload does not alias the saved document")
local invalidOrder = { current = old.order, commandSerial = 11.5,
    addonIntent = { order = old.order, behavior = old.behavior, data = old.data, serial = 11.5 } }
local _, invalid = restoreOrder("sc-malformed-cold", invalidOrder)
check(invalid.state.order.current ~= old.order and invalid.state.order.commandSerial == 11
    and invalid.state.order.addonIntent == nil, "cold invalid serial falls back with no authored payload")

local context = { actor = first, commands = commands.peek(first), current = beats, recruitedOffers = true,
    candidates = { { kind = "combat", score = 22, safetyRank = 3 } }, threatCount = 0 }
local function add(ctx, id, score, emergency, detail)
    local key = detail.mode ~= nil and (id .. ":" .. detail.mode) or id
    ctx.candidates[#ctx.candidates + 1] = { kind = id, key = key, score = score, emergency = emergency, detail = detail }
end
offer(context, add)
check(calls == 0 and #context.candidates == 1, "tactical action preempts the authored offer before its callback")
context.candidates[1] = { kind = "conversation", score = 9, safetyRank = 2 }
offer(context, add)
check(calls == 0 and #context.candidates == 1, "Talk precedes authored work")
context.candidates = {}
offer(context, add)
check(calls == 1 and #context.candidates == 1, "order offers exactly the authored action")
local candidate = context.candidates[1]
local maneuvers = installed[candidate.kind]
check(not maneuvers.run(candidate, second, nil, nil, commands.peek(second)) and starts == 0,
    "equal serial and order cannot grant another actor's receipt")
local liveSerial = context.commands.commandSerial
context.commands.commandSerial = liveSerial + 1
check(not maneuvers.run(candidate, first, nil, nil, { order = context.commands.order, commandSerial = liveSerial })
    and starts == 0, "dispatch rechecks live order even with a valid detached receipt")
context.commands.commandSerial = liveSerial
check(maneuvers.run(candidate, first, nil, nil, context.commands), "delegates through native scope")
context.candidates = {}
offer(context, add)
check(calls == 1 and #context.candidates == 1 and starts == 1, "polls an in-progress native action without replay")
check(commands.issue(first.id, "example.door:hold", { at = { x = 66, y = 65, z = 0 } }),
    "same order can be reissued to a new post")
context.commands = commands.peek(first)
context.candidates = {}
offer(context, add)
local replacement = context.candidates[1]
check(replacement and replacement.kind == candidate.kind and replacement.key ~= candidate.key,
    "same-kind reissue has a distinct stable decision key")
check(not maneuvers.run(candidate, first, nil, nil, context.commands) and starts == 1,
    "the stale command cannot start through the new actor receipt")
local allowed = maneuvers.leave.run(replacement, false, first,
    { current = candidate.kind, currentKey = candidate.key })
check(allowed and not activeAction, "same-kind reissue releases the exact old action")
expectedPostX = 66
check(maneuvers.run(replacement, first, nil, nil, context.commands) and starts == 2,
    "new post queues only after releasing the previous action")
allowed = maneuvers.leave.run({ kind = "combat" }, false, first,
    { current = replacement.kind, currentKey = replacement.key })
check(allowed and not activeAction, "switching to combat releases the exact action")

check(commands.issue(first.id, "example.door:hold", { at = { x = 66, y = 65, z = 0 } }), "retirement setup")
beats = beats + 500
context.commands, context.current, context.candidates = commands.peek(first), beats, {}
offer(context, add)
local firstPending = assert(context.candidates[1])
local secondContext = { actor = second, commands = commands.peek(second), current = beats,
    recruitedOffers = true, candidates = {}, threatCount = 0 }
offer(secondContext, add)
local secondPending = assert(secondContext.candidates[1])
SC.ApiWork.reset(first)
check(not maneuvers.run(firstPending, first, nil, nil, context.commands) and starts == 2,
    "release invalidates the exact retired actor's unstarted receipt")
expectedPostX = 64
check(maneuvers.run(secondPending, second, nil, nil, secondContext.commands) and starts == 3,
    "one actor reset preserves another actor's intent")
activeAction.status = "uncertain"
local uncertainStarts = starts
local temporary = assert(commands.beginTemporaryStay(second, "inventory_opened"))
secondContext.commands = commands.effective(second)
check(secondContext.commands.order == "stay" and secondContext.commands.commandSerial == secondPending.detail.serial,
    "temporary inventory Stay retains the durable order serial")
beats = beats + 500
secondContext.current, secondContext.candidates = beats, {}
offer(secondContext, add)
check(#secondContext.candidates == 0, "effective Stay cannot replace the durable receipt")
check(commands.endTemporaryStay(second, temporary), "inventory Stay releases")
secondContext.commands = commands.effective(second)
offer(secondContext, add)
check(#secondContext.candidates == 0 and starts == uncertainStarts,
    "returning from temporary Stay cannot reoffer the uncertain native invocation")
SC.ApiWork.reset()
check(not maneuvers.run(secondPending, second, nil, nil, secondContext.commands),
    "world reset invalidates authored receipts from the former world")
SC_TEST_REPORT = "API_WORK_PASS checks=" .. tostring(checked)
