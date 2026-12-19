-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
if not API then return end

local lf, reason = API.addon {
    id = "lf-example.event-logger",
    name = "Living Fellows Event Logger",
    version = "1.0.0",
    api = "1.0",
}
if not lf then
    print("[LF Event Logger] " .. tostring(reason))
    return
end

local counts, changed = {}, 0
local tracked, limit = 0, 512

local function note(event)
    local previous = counts[event.companion]
    if not previous then
        if tracked >= limit then return end
        tracked = tracked + 1
    end
    counts[event.companion] = (previous or 0) + 1
    changed = changed + 1
end

assert(lf.events.on("companion.recruited", note))
assert(lf.events.on("order.changed", note))
assert(lf.events.on("companion.died", note))
assert(lf.events.on("game.ready", function()
    local companions = lf.companions.list()
    local first = companions[1] and lf.companions.get(companions[1])
    print("[LF Event Logger] ready with " .. #companions .. " companions"
        .. (first and ("; first is " .. first.name) or ""))
end))

assert(lf.tasks.every {
    name = "report",
    intervalMs = 60000,
    lane = "background",
    run = function()
        if changed == 0 then return end
        print("[LF Event Logger] " .. changed .. " events across " .. tracked .. " tracked companions")
        changed = 0
    end,
})

assert(lf.save.section {
    depth = 1,
    entries = 513,
    capture = function() return counts end,
    restore = function(data)
        counts, tracked, changed = data or {}, 0, 0
        for _ in pairs(counts) do tracked = tracked + 1 end
    end,
})
