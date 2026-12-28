-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
if not API then return end

local lf, reason = API.addon {
    id = "yourname.companion-starter",
    name = "Companion Starter",
    version = "1.0.0",
    api = "1.0",
}
if not lf then
    print("[Companion Starter] " .. tostring(reason))
    return
end

local saved = assert(lf.save.data({ peak = 0 }))

local function recordParty()
    local size = #lf.companions.list()
    saved.peak = math.max(saved.peak, size)
    print("[Companion Starter] party " .. size .. ", largest observed " .. saved.peak)
end

assert(lf.events.on("game.ready", recordParty))
assert(lf.events.on("companion.recruited", function(event)
    local person = lf.companions.get(event.companion)
    if not person then return end
    print("[Companion Starter] recruited " .. person.name)
    recordParty()
end))
