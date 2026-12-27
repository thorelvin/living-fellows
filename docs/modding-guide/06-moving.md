# Walking together

Use `lf.companions.moveTo` to send a companion to a point. Pass a route when the story needs several stops, waits or a line on arrival. Start with one stop in a safe, reachable place and give the player room to change their mind.

Use `lf.people.escort` when the player should guide one of your add-on's strangers. Give the escort a destination and decide what the story will do if the player walks away. A route can have a stop conversation. An escort can have a conversation or line at its destination.

## Check the ending

An accepted walk or escort returns a handle, a value you use to check or stop that attempt. Wait for arrival before advancing the story. If you miss the event, read `moveStatus` or `escortStatus` with the handle.

Update your own stage before calling `stopMove` or `stopEscort`. The finish callback may run during the stop call.

## Try one walk

Call this helper after `game.ready` with a companion ID and a map point. Pass a table for `story` and a function for `report` such as `print`. On success you get the walk handle and a function you can call to stop it. On refusal the second return is the reason.

```lua
local function startWalk(lf, id, point, story, report)
    local handle, reason = lf.companions.moveTo(id, point, function(result)
        local outcome = lf.companions.moveStatus(result.handle)
        if story.stage == "walking" then
            story.stage = outcome == "arrived" and "met" or "waiting"
        end
        report(outcome, story.stage)
    end)
    if not handle then return nil, reason end
    story.stage = "walking"
    local function stop()
        story.stage = "waiting"
        return lf.companions.stopMove(handle)
    end
    return handle, stop
end
```

The example tracks one walk at a time. Keep separate story state for each concurrent walk. The [timing guide](../api/timing.md#return-callback-and-event) shows when the status, callback and event arrive.

[The Courier](../../addons/examples/the-courier) sends a companion to a meeting point. [The Turnoff](../../addons/examples/the-turnoff) shows an escorted stranger, a conversation and a Notebook entry. The [people guide](../api/people.md#companion-commands-and-interrupted-actions) covers interruptions.

## Guide a stranger to a meeting point

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.escort-nora", name = "Walk Nora Home", version = "1.0", api = "1.4",
}
if not lf then return print("[Escort] " .. tostring(reason)) end

local saved = assert(lf.save.data({ requested = false }))
local home = { x = 10620, y = 9800, z = 0 }
assert(lf.events.on("game.ready", function()
    if saved.requested then return end
    local player = getSpecificPlayer(0)
    if not player then return end
    local request, why = lf.people.spawn {
        key = "nora", how = "walk_in", recruited = false, stayGameHours = 48,
        at = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = player:getZ() },
        identity = { gender = "female", forename = "Nora", surname = "Finch" },
    }
    if not request then return print("[Escort] " .. why) end
    saved.requested = true
end))

local ok, why = lf.interactions.define {
    name = "walk_home", label = "Walk Nora home",
    available = function(id) return not saved.ending and id == lf.people.find("nora") end,
    run = function(id)
        if saved.escort and lf.people.escortStatus(saved.escort) == "pending" then return end
        local handle, refusal = lf.people.escort(id, { at = home, radius = 4, hours = 4 })
        if not handle then
            print("[Escort] " .. refusal)
            return
        end
        saved.escort = handle
    end,
}
if not ok then print("[Escort] " .. why) end

assert(lf.events.on("escort.finished", function(event)
    if event.handle ~= saved.escort then return end
    saved.ending = event.outcome
    local line = event.outcome == "arrived"
        and "Nora made it home." or "Nora didn't make it home."
    local shown, refusal = lf.player.think(line)
    if not shown then print("[Escort] " .. refusal) end
end))
```

Set the home coordinates to a reachable spot a short walk away. Nora walks in from nearby. With `walk_in`, the player's position is a meeting point. An `appear` request would need an empty square. Choose the escort from Nora's menu and lead her home, or leave her behind to see the other ending. If your story must recover a missed ending, also read the retained status while it is still available and plan for a missing handle after reload.
