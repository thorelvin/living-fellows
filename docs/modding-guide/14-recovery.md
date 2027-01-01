# Refusals, interruptions and missed events

A call can be refused before anything starts. Check its first return, then record the reason and field path when the call supplies them. Treat a busy person or an unsafe square as a reason to wait for a new cue. Give up after a small number of tries or let the player choose another way.

## An accepted request can still stop

Keep the handle and check the outcome. A walk can stop when an order changes. A scene can stop when danger arrives. Resume a scene with `from = result.beat + 1`, or let the player leave it unfinished.

Before you stop an action, update your stage. A stop call can run your callback before it returns. If an old callback arrives after a new attempt starts, compare its handle with the one you are waiting for.

## Recover the fact you need

Event listeners run later and the queue can drop an old event. Ask what your story needs to know. Is the courier alive? Has the trade committed? Read `people.find` or the receipt status. Do the same check when the player next talks to the person or when the world loads.

Use the [table of actions that take time](../api/timing.md#actions-that-take-time) to see what survives reload and which call reads it. If there is no read for an event, record the important decision at its source, such as in the conversation choice handler.

## Rebuild a note from a saved arrival

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.mabel", name = "Wait for Mabel", version = "1.0", api = "1.0",
}
if not lf then return print("[Mabel] " .. tostring(reason)) end

local saved = assert(lf.save.data({ stage = "waiting" }))

-- Looks at what is true now and sets the stage from that. It can be called at
-- any time and as often as you like.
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

    -- Two failures mean "don't know" and don't count as an answer.
    local status, detail
    if saved.request then status, detail = lf.people.spawnStatus(saved.request) end
    if fate then
        saved.stage = "gone"
    elseif status == "spawned" or (id and lf.people.get(id)) then
        saved.stage = "here"
    elseif status == "failed" and detail ~= "spawn_not_found" and detail ~= "api_unavailable" then
        saved.stage = "gone"
    end

    -- Write the notebook last, from the stage.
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

-- The events don't change anything themselves. They only say: look again.
local function onMabel(event)
    if event.key == "mabel" then recover() end
end

assert(lf.events.on("game.ready", recover))
assert(lf.events.on("spawn.finished", onMabel))
assert(lf.events.on("person.left", onMabel))
assert(lf.events.on("person.died", onMabel))
```

The example rebuilds the Notebook entry at `game.ready` and when Mabel arrives, leaves or dies. It checks the saved fate before the original arrival result. If that request has aged out, it keeps the last saved stage unless the named record answers. It leaves a retained dropped entry alone.
