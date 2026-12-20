-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local api, host, bus = SC.API, SC.ApiHost, SC.Lifecycle
local delivery
local scheduler = {
    lowestStockPriority = function() return 2 end,
    register = function(name, _, _, callback)
        assert(name == "api.events")
        delivery = callback
    end,
    unregister = function(name)
        assert(name == "api.events")
        delivery = nil
    end,
}
host.startRuntime(scheduler, { preciseNowMs = function() return 0 end })
assert(not bus.jobEvents and not bus.activityEvents and not delivery)

local writer = assert(api.addon { id = "probe.writer", name = "Writer", version = "1.0.0", api = "1.1" })
local reader = assert(api.addon { id = "probe.z-reader", name = "Reader", version = "1.0.0", api = "1.0" })
local received, expected, observedAfterCommit = {}, {}, false
local names = { "job.started", "job.finished", "activity.started", "activity.finished" }
local committed = false
for _, name in ipairs(names) do
    local event = name
    assert(writer.events.on(event, function(payload)
        observedAfterCommit = committed
        payload.kind = "mutated"
    end))
    assert(reader.events.on(event, function(payload)
        received[#received + 1] = table.concat({
            event, payload.companion, payload.kind, payload.job or "-", payload.outcome or "-",
        }, "|")
        assert(payload.untrusted == nil and getmetatable(payload) == nil)
    end))
end
assert(not bus.jobEvents and not bus.activityEvents, "collection cannot observe work")
assert(host.seal())
SC.State = { active = true }
assert(bus.jobEvents and bus.activityEvents and delivery)
assert(SC.CompanionView.activityId("rest_bed") == "resting")
assert(SC.CompanionView.activityId("replace_bandage") == "personal_care")

local function expect(event, companion, kind, job, outcome)
    expected[#expected + 1] = table.concat({ event, companion, kind, job or "-", outcome or "-" }, "|")
end

local sort = { type = "sort", id = "job:17" }
bus.jobEvents.beginJob(sort, "sc-a")
bus.jobEvents.beginJob(sort, "sc-b")
expect("job.started", "sc-a", "sort", "job:17")
sort.id, sort.type = "job:changed", "invalid_kind"

local first, second = {}, {}
local actorIds = { [first] = "sc-a", [second] = "sc-b" }
SC.Registry = { idOf = function(actor) return actorIds[actor] end }
local stockToken = {}
bus.activityEvents.beginActivity(first, "rest_bed", stockToken)
bus.activityEvents.beginActivity(first, "rest_bed", stockToken)
expect("activity.started", "sc-a", "resting")
bus.activityEvents.endActivity(second, stockToken, "failed")
bus.activityEvents.endActivity(first, {}, "failed")
actorIds[first] = nil
bus.activityEvents.endActivity(first, stockToken, "completed")
expect("activity.finished", "sc-a", "resting", nil, "completed")
bus.activityEvents.endActivity(first, stockToken, "completed")

bus.jobEvents.endJob(sort, "cancelled")
expect("job.finished", "sc-a", "sort", "job:17", "cancelled")
bus.jobEvents.endJob(sort, "cancelled")

local patrol = { type = "probe.writer:walk", id = "job:19" }
bus.jobEvents.beginJob(patrol, "sc-a")
expect("job.started", "sc-a", "probe.writer:walk", "job:19")
bus.activityEvents.beginActivity(second, "probe.writer:whittle", 9)
expect("activity.started", "sc-b", "probe.writer:whittle")
bus.activityEvents.endActivity(second, 9, "failed")
expect("activity.finished", "sc-b", "probe.writer:whittle", nil, "failed")

local fetch = { type = "fetch", id = "job:18" }
bus.jobEvents.beginJob(fetch, "sc-b")
expect("job.started", "sc-b", "fetch", "job:18")
bus.jobEvents.endAllJobs()
expect("job.finished", "sc-a", "probe.writer:walk", "job:19", "cancelled")
expect("job.finished", "sc-b", "fetch", "job:18", "cancelled")
bus.jobEvents.endJob(fetch, "failed")

bus.publishJobStarted("sc-a", "not_stock_or_namespaced", "job:20")
bus.publishJobStarted("sc-a", "sort", "invalid job id")
bus.publishJobFinished("sc-a", "sort", "job:20", nil)
bus.publishActivityFinished("sc-b", "resting", "blocked")
bus.publishActivityStarted("sc-b", "rest_bed")
assert(#received == 0 and not observedAfterCommit, "work events must never call add-ons inline")
committed = true
delivery(0, 5)
delivery(0, 5)
assert(observedAfterCommit, "callbacks observe the committed state")
assert(table.concat(received, "\n") == table.concat(expected, "\n"),
    "payload shape, ordering, snapshot isolation and exact-owner pairing must hold: " .. table.concat(received, ","))

local abandoned = { type = "sort", id = "job:21" }
bus.jobEvents.beginJob(abandoned, "sc-a")
for _, name in ipairs(names) do
    assert(writer.events.off(name) and reader.events.off(name))
end
assert(not bus.jobEvents and not bus.activityEvents and not delivery)
local leaked = 0
assert(reader.events.on("job.finished", function() leaked = leaked + 1 end))
bus.jobEvents.endJob(abandoned, "cancelled")
local _, _, more = delivery(0, 5)
assert(not more and leaked == 0 and #received == #expected, "detaching discards old work observations")
SC_TEST_REPORT = "API_WORK_EVENT_QUEUE_PASS events=" .. #received
