-- SPDX-License-Identifier: MIT
-- Tutorial chunks from docs/modding-guide, inside functions for the test runner.
local function loadStarter()
local API = require "LivingFellowsAPI"
if not API then return end

local lf, reason = API.addon {
    id = "yourname.companion-log",
    name = "Companion Log",
    version = "1.0.0",
    api = "1.4",
}
if not lf then
    print("[Companion Log] " .. tostring(reason))
    return
end

assert(lf.events.on("companion.recruited", function(event)
    local person = lf.companions.get(event.companion)
    if person then
        print("[Companion Log] recruited " .. person.name)
    end
end))
end

local function loadComplete()
local API = require "LivingFellowsAPI"
if not API then return end

local lf, reason = API.addon {
    id = "yourname.companion-log",
    name = "Companion Log",
    version = "1.1.0",
    api = "1.4",
}
if not lf then
    print("[Companion Log] " .. tostring(reason))
    return
end

local saved = assert(lf.save.data({ peak = 0 }))

local function recordParty()
    local size = #lf.companions.list()
    saved.peak = math.max(saved.peak, size)
    print("[Companion Log] party " .. size .. ", largest observed " .. saved.peak)
end

assert(lf.events.on("game.ready", recordParty))
assert(lf.events.on("companion.recruited", recordParty))
end

local SC = LivingFellows
local host, bus = SC.ApiHost, SC.Lifecycle
local storage, roster, messages = {}, {}, {}
local delivered

function require(name)
    if name == "LivingFellowsAPI" then return SC.API end
    return true
end

function print(text)
    if string.sub(text, 1, 15) == "[Companion Log]" then
        messages[#messages + 1] = text
    end
end

ModData = {
    get = function(key) return storage[key] end,
    add = function(key, value) storage[key] = value; return true end,
}
host.views = {
    readCompanion = function(id)
        for _, member in ipairs(roster) do
            if member == id then return { name = "Fixture" } end
        end
    end,
    list = function() return roster end,
    setPerformance = function() end,
}
local scheduler = {
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) delivered = callback; return true end,
    unregister = function() delivered = nil; return true end,
}
local clock = { preciseNowMs = function() return 0 end }

local function publish(name, payload)
    bus.notify(name, payload)
    for _ = 1, 20 do
        if not delivered then return end
        local _, _, more = delivered(nil, 1000)
        if not more then return end
    end
    error("events did not drain")
end

local function ready()
    bus.notify("persistence-after-restore")
    host.startRuntime(scheduler, clock)
    publish("game.ready", {})
end

local starter = SC_TEST_GROUP == "modding-guide-starter"
if starter then loadStarter() else loadComplete() end
assert(host.seal(), "tutorial registration seals")
SC.State = { active = true }
ready()

if starter then
    roster = { "sc-fixture" }
    publish("companion.recruited", { companion = "sc-fixture", at = 1 })
    assert(messages[1] == "[Companion Log] recruited Fixture", "starter logs a named recruit")
    roster = {}
    publish("companion.recruited", { companion = "sc-fixture", at = 2 })
    assert(#messages == 1, "a departed recruit does not produce another line")
else
    assert(messages[1] == "[Companion Log] party 0, largest observed 0", "fresh party starts at zero")
    roster = { "sc-one", "sc-two" }
    publish("companion.recruited", { companion = "sc-two", at = 1 })
    assert(messages[2] == "[Companion Log] party 2, largest observed 2", "recruitment records a new peak")
    bus.notify("persistence-after-save")
    local key = "yourname.companion-log"
    assert(storage.LF_AddonsV1.addons[key].data.peak == 2, "peak reaches the save document")
    roster = {}
    storage.LF_AddonsV1, storage.otherWorld = nil, storage.LF_AddonsV1
    ready()
    assert(messages[3] == "[Companion Log] party 0, largest observed 0", "a second save starts at zero")
    roster = { "sc-one" }
    storage.LF_AddonsV1 = storage.otherWorld
    ready()
    assert(messages[4] == "[Companion Log] party 1, largest observed 2", "reload restores the peak")
end

SC_TEST_REPORT = "MODDING_GUIDE_TUTORIAL_PASS " .. SC_TEST_GROUP
