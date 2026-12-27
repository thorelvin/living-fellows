# Refusals, interruptions and missed events

A call can be refused before anything starts. Check its first return, then record the reason and field path when the call supplies them. Treat a busy person or an unsafe square as a reason to wait for a new cue. Give up after a small number of tries or let the player choose another way.

## An accepted request can still stop

Keep the handle and check the outcome. A walk can stop when an order changes. A scene can stop when danger arrives. An interrupted scene reports its last beat, and `from` carries on after it. The player should also be able to leave it unfinished.

Before you stop an action, update your stage. A stop call can run your callback before it returns. If an old callback arrives after a new attempt starts, compare its handle with the one you are waiting for.

## Recover the fact you need

Event listeners run later and the queue can drop an old event. Ask what your story needs to know. Is the courier alive? Has the trade committed? Read `people.find` or the receipt status. Do the same check when the player next talks to the person or when the world loads.

Moves, scenes and watches are session work. Recreate them from saved progress when needed. An active escort or standoff can resume after reload without the callback you gave it. Read its current status before asking for another.

Use the [recovery table](../api/timing.md#recover-after-a-missed-event-or-reload) to find the matching read. If there is no read for an event, record the important decision at its source, such as in the conversation choice handler.

## Rebuild a note from a saved arrival

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.mabel", name = "Wait for Mabel", version = "1.0", api = "1.4",
}
if not lf then return print("[Mabel] " .. tostring(reason)) end

local saved = assert(lf.save.data({ stage = "waiting" }))

local function recover()
    local id, fate = lf.people.find("mabel")
    if not id and not fate and not saved.request then
        local player = getSpecificPlayer(0)
        if not player then return end
        local request, why = lf.people.spawn {
            key = "mabel", how = "walk_in", recruited = false, stayGameHours = 24,
            at = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = player:getZ() },
            identity = { gender = "female", forename = "Mabel", surname = "Dunn" },
        }
        if not request then return print("[Mabel] " .. why) end
        saved.request = request
    end

    local status, detail
    if saved.request then status, detail = lf.people.spawnStatus(saved.request) end
    if fate then
        saved.stage = "gone"
    elseif status == "spawned" or (id and lf.people.get(id)) then
        saved.stage = "here"
    elseif status == "failed" and detail ~= "spawn_not_found" then
        saved.stage = "gone"
    end

    local entry = lf.quests.get("mabel")
    if entry and entry.state ~= "open" then return end
    local text = {
        waiting = "Wait by the road.", here = "Mabel is here. Go meet her.",
        gone = "Mabel won't be coming.",
    }
    local ok, why = lf.quests.set("mabel", {
        title = "Wait for Mabel", text = text[saved.stage], canDrop = true,
    })
    if not ok then print("[Mabel] " .. why) end
end

assert(lf.events.on("game.ready", recover))
assert(lf.events.on("spawn.finished", function(event)
    if event.key == "mabel" then recover() end
end))
```

Change the visitor and what the Notebook says at each stage. If you miss the arrival notice, reload and the same note is rebuilt from the saved request and the person's current record. A note you dropped stays dropped.
