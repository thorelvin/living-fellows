-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local api, host, bus = SC.API, SC.ApiHost, SC.Lifecycle
local events = host.events
local installed, changes, current = nil, {}, 0
local tasks = {
    lowestStockPriority = function(lane)
        assert(lane == "background")
        return 2
    end,
}

function tasks.register(name, interval, priority, callback, options)
    assert(name == "api.events" and interval == 1 and options.lane == "background"
        and options.addon == true and priority == 1)
    changes[#changes + 1] = "register"
    installed = callback
    return true
end

function tasks.unregister(name)
    assert(name == "api.events")
    changes[#changes + 1] = "unregister"
    installed = nil
    return true
end

host.startRuntime(tasks, { preciseNowMs = function() return current end })
assert(#changes == 0, "the event queue has no scheduler task without listeners")

local handles = {}
for _, id in ipairs({ "writer.second", "writer.first", "writer.late" }) do
    handles[id] = assert(api.addon { id = id, name = id, version = "1.0.0", api = "1.0" })
end
local early = handles["writer.first"]
assert(early.events.on("game.ready", function() error("replaced before emission") end))
local accepted, reason = early.events.on("persistence-after-restore", function() end)
assert(not accepted and reason == "event_not_public")
accepted, reason = early.events.on("game.ready", {})
assert(not accepted and reason == "event_callback_invalid")
assert(not bus.has("game.ready"), "registration only collects until seal")
assert(#early.companions.list() == 0 and early.companions.get("sc-1") == nil)
assert(host.seal())
SC.State = { active = true }
assert(bus.has("game.ready"), "seal binds collected listeners")
local byId = {}
for _, record in ipairs(host.ordered()) do byId[record.id] = record end

local first, second, late = handles["writer.first"], handles["writer.second"], handles["writer.late"]
local order = {
    "companion.recruited", "companion.died", "companion.left", "order.changed",
    "trip.departed", "trip.returned", "game.ready",
}
local payloads = {
    { companion = "sc-1", at = 100 },
    { companion = "sc-1", at = 200 },
    { companion = "sc-1", reason = "retired", at = 300 },
    { companion = "sc-2", order = "stay", previous = "follow", serial = 5 },
    { trip = "1:2", kind = "wood", members = { "sc-2", "sc-3" } },
    { trip = "1:2", kind = "wood", members = { "sc-2", "sc-3" }, outcome = "returned" },
    {},
}
local observed = {}
for index, name in ipairs(order) do
    local slot, event = index, name
    first.events.on(event, function(data)
        assert(data ~= payloads[slot] and getmetatable(data) == nil)
        if data.members then
            assert(data.members ~= payloads[slot].members)
            data.members[1] = "mutated"
        end
        data.companion = "mutated"
        observed[#observed + 1] = event .. ":first"
    end)
    second.events.on(event, function(data)
        local expected = payloads[slot]
        assert(data.companion == expected.companion, "listener data must be isolated")
        if expected.members then assert(data.members[1] == "sc-2" and data.members[2] == "sc-3") end
        assert(data.at == expected.at and data.serial == expected.serial and data.outcome == expected.outcome)
        observed[#observed + 1] = event .. ":second"
    end)
    bus.notify(event, payloads[slot])
end
assert(#observed == 0, "public sends must not invoke an add-on inline")
assert(#changes == 1 and installed, "one background task serves every event")
local lateCount = 0
late.events.on("game.ready", function() lateCount = lateCount + 1 end)
installed(0, 3)
assert(#observed == 14, "each event arrives exactly once per enrolled listener")
for index, event in ipairs(order) do
    assert(observed[index * 2 - 1] == event .. ":first" and observed[index * 2] == event .. ":second",
        "event order and stable listener order must be preserved")
end
assert(lateCount == 0, "late listeners cannot receive earlier events")
bus.notify("game.ready", {})
installed(0, 3)
assert(lateCount == 1)

local escaped = false
late.events.on("companion.died", function() escaped = true end)
bus.notify("companion.died", { companion = { id = "sc-live" }, at = 10 })
installed(0, 3)
assert(not escaped, "live records cannot enter the event queue")

for _, event in ipairs(order) do
    assert(first.events.off(event))
    assert(second.events.off(event))
    assert(late.events.off(event))
    assert(not bus.has(event), "last listener must remove the lifecycle channel")
end
assert(installed == nil and changes[#changes] == "unregister", "last listener must remove the background task")

local serials = {}
first.events.on("order.changed", function(data) serials[#serials + 1] = data.serial end)
for serial = 1, 257 do
    bus.notify("order.changed", { companion = "sc-2", order = "follow", serial = serial })
end
assert(events.dropped() == 1, "queue overflow must count one discarded event")
installed(0, 3)
assert(#serials == 16, "delivery work is capped per frame")
for _ = 2, 16 do installed(0, 3) end
assert(#serials == 256 and serials[1] == 2 and serials[256] == 257,
    "queue overflow must drop the oldest rather than the newest event")

local deliveries, previous = 0, installed
first.events.on("order.changed", function()
    deliveries = deliveries + 1
    current = current + 3
end)
bus.notify("order.changed", { companion = "sc-2", order = "stay", serial = 258 })
bus.notify("order.changed", { companion = "sc-2", order = "stay", serial = 259 })
installed(0, 3)
assert(deliveries == 1, "event delivery yields when the scheduler budget is consumed")
installed = nil
events.startRuntime(tasks, function() return current end)
assert(installed == previous, "runtime restart must restore the event task")
installed(0, 3)
assert(deliveries == 2, "event queued across scheduler restart is delivered once")

-- An add-on that unsubscribes while its event is queued must not receive it,
-- while another add-on keeps the channel open and still does.
local keptTrips, droppedTrips = 0, 0
first.events.on("trip.departed", function() droppedTrips = droppedTrips + 1 end)
second.events.on("trip.departed", function() keptTrips = keptTrips + 1 end)
bus.notify("trip.departed", { trip = "1:3", kind = "wood", members = { "sc-2" } })
assert(first.events.off("trip.departed"))
installed(0, 3)
assert(droppedTrips == 0 and keptTrips == 1,
    "an add-on that unsubscribes before delivery must not receive the queued event")
assert(second.events.off("trip.departed") and not bus.has("trip.departed"))

for _ = 1, 5 do
    first.events.on("order.changed", function() error("fixture callback failure") end)
    bus.notify("order.changed", { companion = "sc-2", order = "stay", serial = 260 })
    installed(0, 3)
end
assert(host.disabledReason(byId["writer.first"], "events") and not bus.has("order.changed") and installed == nil,
    "a disabled event listener releases its native hook and scheduler task")

accepted, reason = first.events.on("order.changed", function() end)
assert(not accepted and reason == "addon_disabled")

print("API_EVENTS_PASS events=7 overflow=256 causal=true")
