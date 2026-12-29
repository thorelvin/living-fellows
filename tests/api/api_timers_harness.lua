-- SPDX-License-Identifier: MIT
-- Saved deadlines through the normal host, world save and event scheduler.
local SC = LivingFellows
local host, bus = SC.ApiHost, SC.Lifecycle
local checks = 0
local function check(value, label)
    assert(value, label)
    checks = checks + 1
end
local function refused(expected, code, value, reason)
    check(value == expected and reason == code, "expected " .. code .. ", got " .. tostring(reason))
end

function require() return true end
local storage, writes, fail = {}, 0, false
ModData = {
    get = function(key) return storage[key] end,
    add = function(key, value)
        writes = writes + 1
        if fail then return false end
        storage[key] = value
        return true
    end,
}
local hours, ticks, cost = 100, 0, 0
function getGameTime() return { getWorldAgeHours = function() return hours end } end
local clock = { preciseNowMs = function() ticks = ticks + cost; return ticks end }
local deliver
local tasks = {
    lowestStockPriority = function() return 2 end,
    register = function(name, _, priority, callback, options)
        assert(name == "api.events" and priority == 1 and options.lane == "background")
        deliver = callback
        return true
    end,
    unregister = function() deliver = nil end,
}
local function step(n)
    for _ = 1, n do deliver(nil, 100) end
end
local function queueOnly()
    cost = 1
    local _, _, more = deliver(nil, 1)
    cost = 0
    check(more, "due timer waits for delivery budget")
end
local function load()
    bus.notify("persistence-after-restore")
    host.startRuntime(tasks, clock)
    bus.notify("game.ready", {})
end
local function save() bus.notify("persistence-after-save") end
local function stored() return storage.LF_AddonsV1 end

local one = assert(SC.API.addon { id = "test.one", name = "One", version = "1", api = "1.0" })
local two = assert(SC.API.addon { id = "test.two", name = "Two", version = "1", api = "1.0" })
local first, second = one.timers, two.timers
local a, b, ready, capture, onFinish = {}, {}, 0
local function receive(data)
    a[#a + 1] = data
    if onFinish then onFinish(data) end
end
assert(one.events.on("timer.finished", receive))
assert(two.events.on("timer.finished", function(data) b[#b + 1] = data end))
assert(one.events.on("game.ready", function() ready = ready + 1 end))
assert(two.save.section { entries = 4, depth = 1, restore = function() return true end,
    capture = function()
        if capture then capture() end
        return { kept = 4 }
    end })
refused(false, "api_unavailable", first.start("bell", 1))
assert(host.seal())
SC.State = { active = true }
storage.LF_AddonsV1 = { schema = 1, addons = {}, future = { other = 9 } }
load()
step(1)
check(ready == 1 and writes == 0, "legacy world loads without writing empty timers")

for _, bad in ipairs({ "", "Bad", "other:timer", string.rep("a", 48), {}, false }) do
    refused(false, "timer_name_invalid", first.start(bad, 1))
    refused(false, "timer_name_invalid", first.stop(bad))
    refused(nil, "timer_name_invalid", first.get(bad))
end
for _, bad in ipairs({ -1, 0, 1 / 61, 8760.01, math.huge, 0 / 0, "1", false }) do
    refused(false, "timer_hours_invalid", first.start("bell", bad))
end
hours = nil
refused(false, "api_unavailable", first.start("bell", 1))
hours = 100
refused(false, "timer_not_found", first.stop("bell"))
refused(nil, "timer_not_found", first.get("bell"))
check(writes == 0, "refusals do not write")
check(first.start("bell", 1 / 60) and second.start("bell", 8760), "endpoints and independent names")
refused(false, "timer_name_taken", first.start("bell", 9))
check(first.get("bell") == 100 + 1 / 60 - 100 and second.get("bell") == 8760, "remaining world hours")
hours = 100 + 1 / 60 - 0.00001
step(5)
check(#a == 0 and #b == 0, "never finish early")
hours = 100 + 1 / 60
step(4)
check(#a == 1 and a[1].name == "bell" and a[1].hoursLate == 0 and a[1].owner == nil and #b == 0,
    "one owner receives exactly one on-time event")
refused(nil, "timer_not_found", first.get("bell"))
check(second.stop("bell"), "another owner can cancel its own timer")

hours = 101
for index = 1, 32 do assert(first.start("slot" .. index, 1)) end
refused(false, "timer_name_taken", first.start("slot1", 2))
refused(false, "timer_limit", first.start("extra", 2))
check(second.start("extra", 2) and second.stop("extra") and first.stop("slot1") and first.start("extra", 1),
    "limits are local and stopping releases a slot")
assert(two.events.off("timer.finished"))
hours = 102
step(1)
check(#a == 2 and a[2].name == "extra", "one due timer per update with deterministic ties")
step(33)
check(#a == 33 and #b == 0, "all due timers drain once")

-- Save twice with a missing owner, then restore it with no listener yet.
local gone = { missed = 100 }
stored().timers["gone.addon"] = gone
assert(one.events.off("timer.finished"))
assert(first.start("alarm", 0.5))
save()
hours = 106
load()
step(4)
save()
check(first.get("alarm") == 0 and #a == 33, "no listener keeps the due timer")
refused(false, "timer_name_taken", first.start("alarm", 1))
local countAtFinish
onFinish = function()
    countAtFinish = ready
    first.start("alarm", 2)
end
assert(one.events.on("timer.finished", receive))
load()
check(#a == 33, "restore never calls an add-on inline")
step(3)
onFinish = nil
check(#a == 34 and a[34].hoursLate == 3.5 and countAtFinish == 3, "late once after game.ready")
check(first.get("alarm") == 2, "consume before callback permits immediate reuse")
save()
load()
step(2)
check(#a == 34 and first.get("alarm") == 2, "a second load keeps only the new deadline")
check(stored().timers["gone.addon"] and stored().timers["gone.addon"].missed == 100 and stored().future.other == 9
    and stored().addons["test.two"].data.kept == 4, "unknown owner, fields and save section survive")

hours = 108
queueOnly()
save()
check(first.get("alarm") == 0 and #a == 34, "queued timer is still saved")
onFinish = function() countAtFinish = ready end
load()
step(3)
onFinish = nil
check(#a == 35 and a[35].name == "alarm" and a[35].hoursLate == 0 and countAtFinish == 5,
    "restore invalidates stale queue entries")
assert(first.start("cancel", 1))
hours = 109
queueOnly()
assert(first.stop("cancel"))
step(2)
check(#a == 35, "stop cancels an undelivered finish")
assert(first.start("later", 1))
hours = 110
queueOnly()
assert(one.events.off("timer.finished"))
step(1)
check(first.get("later") == 0 and #a == 35, "lost subscription leaves the deadline saved")
hours = 111
assert(one.events.on("timer.finished", receive))
queueOnly()
hours = 112
step(2)
check(#a == 36 and a[36].hoursLate == 2, "lateness uses actual delivery time")

assert(first.start("crowded", 1))
hours = 113
queueOnly()
local drops = host.events.dropped()
assert(one.events.on("note.read", function() end))
for _ = 1, 256 do bus.publishNoteRead("test.one", "hint", hours) end
step(20)
check(host.events.dropped() == drops + 1 and #a == 37 and a[37].name == "crowded",
    "ring overflow retries the saved timer once")

capture = function() first.start("inside", 1) end
save()
capture = nil
load()
step(2)
check(first.get("inside") == 1, "a timer started inside capture survives that save")
fail = true
refused(false, "api_unavailable", first.stop("inside"))
refused(false, "api_unavailable", first.start("missing", 1))
refused(nil, "timer_not_found", first.get("missing"))
hours = 114
local before = writes
step(6)
check(#a == 37 and writes == before + 1 and first.get("inside") == 0, "failed finish backs off without consuming")
fail = false
hours = 115
onFinish = function() error("intentional timer fixture failure") end
step(4)
onFinish = nil
load()
step(2)
check(#a == 38 and a[38].hoursLate == 1 and not first.get("inside"), "throwing listener consumes one delivery")

-- A damaged row is preserved independently of its neighbours. A different
-- world never inherits a previous world's deadlines or pending deliveries.
stored().timers["test.one"] = { broken = "tomorrow", alarm = 111 }
load()
step(2)
refused(false, "api_unavailable", first.start("other", 1))
assert(second.start("other", 3))
save()
check(stored().timers["test.one"].broken == "tomorrow" and stored().timers["test.one"].alarm == 111
    and second.get("other") == 3 and #a == 38, "damaged owner stays untouched")
storage.LF_AddonsV1 = nil
load()
hours = 120
step(3)
refused(nil, "timer_not_found", second.get("other"))
check(first.start("fresh", 1) and #a == 38 and #b == 0, "new world starts clean")
SC.State.active = false
hours = 124
step(4)
refused(nil, "api_unavailable", first.get("fresh"))
check(#a == 38 and stored().timers["test.one"].fresh == 121, "inactive host never consumes a timer")
SC.State.active = true
step(2)
check(#a == 39 and a[39].hoursLate == 3, "active host resumes the original deadline")

assert(two.events.on("timer.finished", function(data) b[#b + 1] = data end))
assert(first.start("shared", 2) and second.start("shared", 1))
hours = 125
step(4)
check(#b == 1 and b[1].name == "shared" and b[1].hoursLate == 0 and #a == 39 and first.get("shared") == 1,
    "a second owner receives only its own deadline")
refused(false, "timer_not_found", second.stop("shared"))
check(first.stop("shared"), "a foreign stop cannot cancel another owner's timer")

SC_TEST_REPORT = "API_TIMERS_PASS checks=" .. checks
