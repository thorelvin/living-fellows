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

-- game.ready is delivered however many events follow it, in its own place.
-- 700 of them take the queue's start all the way round the ring.
local started = {}
first.events.on("game.ready", function() started[#started + 1] = "first" end)
second.events.on("game.ready", function() started[#started + 1] = "second" end)
serials = {}
local priorReady = events.dropped()
bus.notify("order.changed", { companion = "sc-2", order = "follow", serial = 1 })
assert(not events.readyPending(), "unrelated orders do not hold a site check")
bus.notify("game.ready", {})
assert(events.readyPending(), "a queued game.ready holds the player at the ordinary start")
for serial = 2, 700 do
    bus.notify("order.changed", { companion = "sc-2", order = "follow", serial = serial })
end
assert(events.dropped() == priorReady + 445, "the queue still holds 256 entries")
installed(0, 3)
assert(table.concat(started, ",") == "first,second", "a full queue never drops game.ready")
for _ = 1, 20 do installed(0, 3) end
assert(#started == 2 and #serials == 255 and serials[1] == 446 and serials[255] == 700,
    "the oldest other events are dropped and the rest keep their order")
-- One listener has run when the queue fills: the other still gets its turn.
started, serials = {}, {}
local slow = current
first.events.on("game.ready", function()
    started[#started + 1] = "first"
    current = current + 3
end)
bus.notify("game.ready", {})
installed(0, 3)
assert(table.concat(started, ",") == "first", "the frame ends after one listener")
assert(events.readyPending(), "a second listener still needs the original position")
for serial = 1, 300 do
    bus.notify("order.changed", { companion = "sc-2", order = "follow", serial = serial })
end
current = slow
installed(0, 3)
assert(table.concat(started, ",") == "first,second", "a half-delivered game.ready is kept")
assert(not events.readyPending(), "release the player after game.ready despite remaining events")
for _ = 1, 20 do installed(0, 3) end
assert(#serials == 255 and serials[255] == 300)
assert(first.events.off("game.ready") and second.events.off("game.ready"))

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

local jobOwner, activityOwner = byId["writer.second"], byId["writer.late"]
local jobKind, activityKind = "writer.second:patrol", "writer.late:whittle"
local job = { id = "job:14", kind = jobKind, companion = "sc-2", target = { point = { x = 44 } } }
local function unexpectedFinish() error("unexpected finish callback") end

assert(not events.defer({ id = jobOwner.id, bound = true }, "jobs", jobKind, unexpectedFinish, job, "completed"))
assert(not events.defer(jobOwner, "events", jobKind, unexpectedFinish, job, "completed"))
assert(not events.defer(jobOwner, "jobs", "writer.second-other:patrol", unexpectedFinish, job, "completed"))
assert(not events.defer(jobOwner, "jobs", jobKind, unexpectedFinish, job, "blocked"))
assert(not events.defer(activityOwner, "downtime", activityKind, unexpectedFinish, { id = "sc-2" }, "completed"))
local cyclic = {}
cyclic.self = cyclic
local unsafe = { id = job.id, kind = job.kind, target = cyclic }
assert(not events.defer(jobOwner, "jobs", jobKind, unexpectedFinish, unsafe, "completed"))
unsafe.target = setmetatable({}, {})
assert(not events.defer(jobOwner, "jobs", jobKind, unexpectedFinish, unsafe, "completed"))
assert(installed == nil, "refused finish callbacks must not schedule delivery")

local finished = {}
local function note(value) finished[#finished + 1] = value end
events.startRuntime(nil)
SC.State.active = false
job.worker = jobOwner
assert(events.defer(jobOwner, "jobs", jobKind, function(data, outcome)
    assert(data ~= job and data.id == "job:14" and data.kind == jobKind and data.companion == "sc-2")
    assert(data.target.point.x == 44 and data.worker == nil, "capture only a plain, detached snapshot")
    data.target.point.x = 66
    note(outcome)
    assert(events.defer(activityOwner, "downtime", activityKind, function(companion, result)
        assert(companion == "sc-2")
        note(result)
    end, "sc-2", "cancelled"))
end, job, "completed"))
job.target.point.x = 99
assert(#finished == 0 and installed == nil, "enqueue must not call an add-on or require a scheduler")
events.startRuntime(tasks, function() return current end)
assert(installed, "private work wakes on runtime setup with no public listeners")
installed(0, 3)
assert(#finished == 0 and installed, "inactive runtime preserves private work")
installed = nil
events.startRuntime(tasks, function() return current end)
SC.State.active = true
installed(0, 3)
assert(#finished == 1 and finished[1] == "completed" and job.target.point.x == 99,
    "the original finish arrives once after restart and the reentrant finish waits a slice")
installed(0, 3)
assert(table.concat(finished, ",") == "completed,cancelled" and installed == nil,
    "a drained private-only queue unregisters")

finished = {}
second.events.on("order.changed", function(data) note(data.serial) end)
bus.notify("order.changed", { companion = "sc-2", order = "follow", serial = 261 })
assert(events.defer(jobOwner, "jobs", jobKind, function(data, outcome)
    assert(data.companion == nil and data.target == nil, "an unclaimed job has no companion")
    note(outcome)
end, { id = job.id, kind = jobKind }, "cancelled"))
bus.notify("order.changed", { companion = "sc-2", order = "follow", serial = 262 })
assert(#finished == 0, "mixed queues are asynchronous")
installed(0, 3)
assert(table.concat(finished, ",") == "261,cancelled,262", "public and private sends share causal order")
bus.notify("order.changed", { companion = "sc-2", order = "follow", serial = 263 })
assert(events.defer(activityOwner, "downtime", activityKind, function(_, outcome) note(outcome) end,
    "sc-2", "completed"))
assert(second.events.off("order.changed") and installed)
installed(0, 3)
assert(table.concat(finished, ",") == "261,cancelled,262,completed" and installed == nil,
    "detaching the last public listener preserves queued private work and retires the task after delivery")

finished = {}
second.events.on("order.changed", function(data) note(data.serial) end)
local priorDrops = events.dropped()
assert(events.defer(activityOwner, "downtime", activityKind, unexpectedFinish, "sc-2", "cancelled"))
for serial = 1, 256, 2 do
    bus.notify("order.changed", { companion = "sc-2", order = "follow", serial = serial })
    local even = serial + 1
    assert(events.defer(activityOwner, "downtime", activityKind, function() note(even) end, "sc-2", "completed"))
end
assert(events.dropped() == priorDrops + 1, "both kinds of work use the same 256-entry ring")
installed(0, 3)
assert(#finished == 16, "a frame shares sixteen deliveries across both kinds of work")
for _ = 2, 16 do installed(0, 3) end
assert(#finished == 256 and activityOwner.errors.downtime == nil)
for serial = 1, 256 do
    assert(finished[serial] == serial, "public and private delivery stays FIFO across ring overflow")
end
assert(second.events.off("order.changed"))

local attempts, publicAndDowntime = 0, 0
local function otherSurface() publicAndDowntime = publicAndDowntime + 1 end
late.events.on("game.ready", otherSurface)
for _ = 1, 6 do
    assert(events.defer(activityOwner, "jobs", "writer.late:patrol", function()
        attempts = attempts + 1
        error("fixture finish failure")
    end, { id = "job:15", kind = "writer.late:patrol" }, "failed"))
end
assert(events.defer(activityOwner, "downtime", activityKind, otherSurface, "sc-2", "completed"))
bus.notify("game.ready", {})
installed(0, 3)
assert(attempts == 5 and host.disabledReason(activityOwner, "jobs") == "callback_errors")
assert(publicAndDowntime == 2 and host.disabledReason(activityOwner, "events") == nil
    and host.disabledReason(activityOwner, "downtime") == nil, "finish errors disable only their own surface")
assert(not events.defer(activityOwner, "jobs", "writer.late:patrol", unexpectedFinish,
    { id = "job:15", kind = "writer.late:patrol" }, "failed"))
assert(late.events.off("game.ready") and installed == nil)

-- What happens to an add-on's own group (API 1.2) goes to that add-on alone.
local groupFacts, strangerFacts = {}, {}
for _, name in ipairs({ "group.appeared", "group.met", "group.changed", "group.gone" }) do
    assert(late.events.on(name, function(data)
        groupFacts[#groupFacts + 1] = table.concat({ name, data.name, data.kind, tostring(data.standing),
            tostring(data.previous), tostring(data.cause), tostring(data.outcome), tostring(data.private) }, " ")
    end) and second.events.on(name, function() strangerFacts[#strangerFacts + 1] = name end))
end
bus.notify("group.appeared", { name = "kin", kind = "household", standing = "wary", private = 1 }, { owner = "writer.late" })
bus.notify("group.met", { name = "kin", kind = "household", standing = "wary" }, { owner = "writer.late" })
bus.notify("group.changed",
    { name = "kin", kind = "household", standing = "hostile", previous = "wary", cause = "theft" }, { owner = "writer.late" })
bus.notify("group.changed", { name = "kin", kind = "household", standing = "wary", previous = "hostile" }, { owner = "writer.late" })
bus.notify("group.gone", { name = "kin", kind = "bandits", outcome = "destroyed" }, { owner = "writer.late" })
for _, bad in ipairs({ { name = "KIN!", kind = "household", standing = "wary" }, { name = "kin", kind = "circus", standing = "wary" },
    { name = "kin", kind = "household", standing = "angry" }, { name = "kin", kind = "household" } }) do
    bus.notify("group.met", bad, { owner = "writer.late" })
end
bus.notify("group.changed",
    { name = "kin", kind = "household", standing = "hostile", previous = "wary", cause = "weather" }, { owner = "writer.late" })
bus.notify("group.gone", { name = "kin", kind = "household", outcome = "waiting" }, { owner = "writer.late" })
installed(0, 3)
assert(table.concat(groupFacts, "|") == "group.appeared kin household wary nil nil nil nil"
    .. "|group.met kin household wary nil nil nil nil|group.changed kin household hostile wary theft nil nil"
    .. "|group.changed kin household wary hostile nil nil nil|group.gone kin bandits nil nil nil destroyed nil",
    "group events reach their owner: " .. table.concat(groupFacts, "|"))
assert(#strangerFacts == 0, "another add-on never hears about them")
for _, name in ipairs({ "group.appeared", "group.met", "group.changed", "group.gone" }) do
    assert(late.events.off(name) and second.events.off(name) and not bus.has(name))
end

print("API_EVENTS_PASS events=7 overflow=256 causal=true")
