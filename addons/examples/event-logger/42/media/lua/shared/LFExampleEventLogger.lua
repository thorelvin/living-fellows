-- SPDX-License-Identifier: MIT
-- Counts what happens to each companion and prints a short report once a
-- minute. Start here to see events, a small task and saving in one file.
-- Living Fellows may be missing or turned off. Then require returns nothing,
-- and this file stops quietly instead of causing an error.
local API = require "LivingFellowsAPI"
if not API then return end

-- Sign in once. Change the id to one of your own and never change it again:
-- your saved data is stored under it. "api" is the version you wrote for.
local lf, reason = API.addon {
    id = "lf-example.event-logger",
    name = "Living Fellows Event Logger",
    version = "1.0.0",
    api = "1.0",
}
-- A refusal comes with a reason. Print it, or you will search for a long time.
if not lf then
    print("[LF Event Logger] " .. tostring(reason))
    return
end

-- Keep companion IDs, never the game's person objects. An ID still means the
-- same person after a load. The limit keeps the save small in a long game.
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

-- Listeners are registered while the file loads. Later is too late: the list
-- closes before the world opens. assert shows a refusal in the console.
assert(lf.events.on("companion.recruited", note))
assert(lf.events.on("order.changed", note))
assert(lf.events.on("companion.died", note))
-- The world and your saved data are ready here. Asking for people any earlier
-- finds nobody.
assert(lf.events.on("game.ready", function()
    local companions = lf.companions.list()
    local first = companions[1] and lf.companions.get(companions[1])
    print("[LF Event Logger] ready with " .. #companions .. " companions"
        .. (first and ("; first is " .. first.name) or ""))
end))

-- A task for things nobody is waiting for. Keep it short: every task shares
-- the game's time. intervalMs is real time, here one minute.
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

-- One section per add-on. capture returns what to save, restore gets it back.
-- "entries" is the most you will ever save, with room for the table itself.
assert(lf.save.section {
    depth = 1,
    entries = 513,
    capture = function() return counts end,
    restore = function(data)
        -- data is nil in a new world or an older save, so start empty.
        counts, tracked, changed = data or {}, 0, 0
        for _ in pairs(counts) do tracked = tracked + 1 end
    end,
})
