-- SPDX-License-Identifier: MIT
-- Companion Log from chapter 2, in a function so the test can supply the game services.
local function loadCompanionLog()
local API = require "LivingFellowsAPI"
-- No Living Fellows, or one without the API: stop quietly.
if not API then return end

-- Use your own ID and never change it later. Your saves belong to it.
local lf, reason = API.addon {
    id = "yourname.companion-log",
    name = "Companion Log",
    version = "1.0.0",
    api = "1.0",
}
if not lf then
    print("[Companion Log] " .. tostring(reason))
    return
end

-- Saved with the world. The values here are for the first time only.
local saved = assert(lf.save.data({ peak = 0 }))

-- Counts again each time instead of adding one, so it is safe to call twice.
local function recordParty()
    local size = #lf.companions.list()
    saved.peak = math.max(saved.peak, size)
    print("[Companion Log] party " .. size .. ", largest observed " .. saved.peak)
end

assert(lf.events.on("game.ready", recordParty))
assert(lf.events.on("companion.recruited", function(event)
    -- The person may already be gone when the event arrives.
    local person = lf.companions.get(event.companion)
    if not person then return end
    print("[Companion Log] recruited " .. person.name)
    recordParty()
end))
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

loadCompanionLog()
assert(host.seal(), "tutorial registration seals")
SC.State = { active = true }
ready()

assert(messages[1] == "[Companion Log] party 0, largest observed 0", "fresh party starts at zero")
roster = { "sc-one" }
publish("companion.recruited", { companion = "sc-one", at = 1 })
assert(messages[2] == "[Companion Log] recruited Fixture", "log names a recruit")
assert(messages[3] == "[Companion Log] party 1, largest observed 1", "first recruit counts")
roster = {}
publish("companion.recruited", { companion = "sc-one", at = 2 })
assert(#messages == 3, "a departed recruit does not produce another line")
roster = { "sc-one", "sc-two" }
publish("companion.recruited", { companion = "sc-two", at = 3 })
assert(messages[4] == "[Companion Log] recruited Fixture", "log names the next recruit")
assert(messages[5] == "[Companion Log] party 2, largest observed 2", "recruitment records a new peak")
bus.notify("persistence-after-save")
local key = "yourname.companion-log"
assert(storage.LF_AddonsV1.addons[key].data.peak == 2, "peak reaches the save document")
roster = {}
storage.LF_AddonsV1, storage.otherWorld = nil, storage.LF_AddonsV1
ready()
assert(messages[6] == "[Companion Log] party 0, largest observed 0", "a second save starts at zero")
storage.LF_AddonsV1 = storage.otherWorld
ready()
assert(messages[7] == "[Companion Log] party 0, largest observed 2", "a late roster cannot lower the saved peak")
roster = { "sc-one" }
ready()
assert(messages[8] == "[Companion Log] party 1, largest observed 2", "reload restores the peak")

SC_TEST_REPORT = "MODDING_GUIDE_TUTORIAL_PASS " .. SC_TEST_GROUP
