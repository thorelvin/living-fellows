-- SPDX-License-Identifier: MIT
local SC, checks = LivingFellows, 0
local lifecycle = assert(SC.Lifecycle)

local function check(ok, message)
    checks = checks + 1
    assert(ok, "lifecycle channel check " .. checks .. ": " .. message)
end

do
    local timestamp, reads, received = getTimestampMs, 0, {}
    getTimestampMs = function() reads = reads + 1 return 2345 end
    lifecycle.publishRecruitment("sc-listener-spy")
    check(reads == 0, "recruitment does not read payload data before checking for a listener")
    lifecycle.on("companion.recruited", "event-payload-spy", function(event)
        received[#received + 1] = event
    end)
    lifecycle.publishRecruitment("sc-listener-spy")
    lifecycle.publishRecruitment("sc-listener-spy")
    getTimestampMs = timestamp
    check(reads == 2 and #received == 2 and received[1] ~= received[2]
            and received[1].companion == "sc-listener-spy" and received[2].at == 2345,
        "each observed recruitment builds its own payload")
end

local actor = {}
local calls = {}
local function mark(value) calls[#calls + 1] = value end

check(not lifecycle.has("test-unregistered") and lifecycle.prepare("test-unregistered") == true
    and lifecycle.call("test-unregistered") == nil, "an unused channel admits and has no owner")

lifecycle.on("test-preflight", "last", function()
    mark("last")
    return true
end, { order = 30, veto = true })
lifecycle.on("test-preflight", "block", function(who, middle, detail)
    check(who == actor and middle == nil and detail == "request", "preflight arguments and nil preserved")
    mark("block")
    return false, "inventory_busy"
end, { order = 20, veto = true, prefix = "trade pending: " })
lifecycle.on("test-preflight", "first", function()
    mark("first")
    return true
end, { order = 10, veto = true })
lifecycle.on("test-preflight", "notice", function()
    mark("notice")
end, { order = 0 })

local accepted, reason = lifecycle.prepare("test-preflight", actor, nil, "request")
check(accepted == false and reason == "trade pending: inventory_busy",
    "veto and its diagnostic prefix preserved")
check(table.concat(calls, ",") == "first,block", "preflight runs in order and stops after a veto")

lifecycle.on("test-preflight", "block", function()
    mark("replacement")
    return true
end, { order = 20, veto = true })
calls = {}
check(lifecycle.prepare("test-preflight") == true and table.concat(calls, ",") == "first,replacement,last",
    "re-registering a name replaces its handler")

calls = {}
lifecycle.notify("test-preflight")
check(table.concat(calls, ",") == "notice", "notification runs only subscribers, not veto handlers")

lifecycle.on("test-throwing-preflight", "throw", function()
    error("preflight exploded", 0)
end, { veto = true, prefix = "work pending: " })
accepted, reason = lifecycle.prepare("test-throwing-preflight")
check(accepted == false and reason == "work pending: preflight exploded",
    "throwing preflight stops with the same application-level reason")

local savedPrint, savedClock = print, SC_TEST_CLOCK
local logs = {}
print = function(message) logs[#logs + 1] = message end
lifecycle.on("test-notification", "later", function(who)
    check(who == actor, "notification argument reaches later owners")
    mark("later")
end, { order = 20 })
lifecycle.on("test-notification", "broken", function()
    mark("broken")
    error("notification exploded", 0)
end, { order = 10 })
calls = {}
SC_TEST_CLOCK = 1000
lifecycle.notify("test-notification", actor)
SC_TEST_CLOCK = 60999
lifecycle.notify("test-notification", actor)
check(#logs == 1 and string.find(logs[1], "test-notification broken failed: notification exploded", 1, true),
    "a thrown subscriber logs once during its cooldown")
SC_TEST_CLOCK = 61000
lifecycle.notify("test-notification", actor)
check(#logs == 2 and table.concat(calls, ",") == "broken,later,broken,later,broken,later",
    "the next owner still runs and the log becomes eligible again")
print, SC_TEST_CLOCK = savedPrint, savedClock

local ticket = {}
lifecycle.on("test-direct", "owner", function(who)
    check(who == actor, "direct phase gets the original actor")
    return false, "native_cleanup_pending", ticket
end)
local removed, pending, receipt = lifecycle.call("test-direct", actor)
check(lifecycle.has("test-direct") and removed == false and pending == "native_cleanup_pending"
    and receipt == ticket, "direct phase preserves all returns from its owner")
lifecycle.on("test-direct", "owner", function()
    error("direct error", 0)
end)
local okay, failure = pcall(lifecycle.call, "test-direct")
check(not okay and failure == "direct error", "direct phase leaves exception disposition to its caller")

local oldRegistry, oldVehicle, oldPersistence = SC.Registry, SC.Vehicle, SC.Persistence
local present = { id = "present", runtime = { inactive = true } }
local settled = true
SC.Registry = { byId = function(id) return id == present.id and present or nil end }
SC.Vehicle = { contains = function(id) return id == "in-car" end }
SC.Persistence = {
    restoreStatus = function() return settled end,
    isPending = function(id) return id == "queued" end,
    pendingRestoreStatus = function(id) return id == "quarantined" and "quarantined" or nil end,
}
local gone, record = lifecycle.isGone("present")
check(gone == false and record == present, "registration retains a dormant actor and its record")
check(not lifecycle.isGone("in-car"), "vehicle storage still owns the companion identity")
check(not lifecycle.isGone("queued"), "a queued world restore still owns the identity")
check(not lifecycle.isGone("quarantined"), "quarantine still owns the identity outside the queue")
check(lifecycle.isGone("absent"), "a complete registry and restore allow confirmed permanent absence")
settled = false
check(not lifecycle.isGone("absent"), "an unsettled world restore cannot prove permanent absence")
SC.Registry.byId = function() error("registry temporarily unavailable", 0) end
check(not lifecycle.isGone("absent") and not lifecycle.isGone(nil),
    "registry read failures and invalid IDs cannot prove permanent absence")
SC.Registry, SC.Vehicle, SC.Persistence = oldRegistry, oldVehicle, oldPersistence

local chef = assert(SC.ChefWork)
local previousChefWork = chef.prepareActorRetirement
lifecycle.on("actor-retired-items", "test-fuel", function(who)
    check(who == actor, "retired items notification retains the actor")
    mark("fuel")
end, { order = 10 })
chef.prepareActorRetirement = function(who)
    check(who == actor, "the shipping Chef subscription resolves its current retirement method")
    mark("chef")
end
calls = {}
lifecycle.notify("actor-retired-items", actor)
check(table.concat(calls, ",") == "fuel,chef", "Chef retirement subscription runs after fuel cleanup")
chef.prepareActorRetirement = previousChefWork

SC_TEST_REPORT = "LIFECYCLE_CHANNEL_PASS checks=" .. checks
