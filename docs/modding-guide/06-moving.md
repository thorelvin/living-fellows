# Walking together

Use `lf.companions.moveTo` to send a companion to a point. Pass a route when the story needs several stops, waits or a line on arrival. Start with one stop in a safe, reachable place and give the player room to change their mind.

For your own unrecruited stranger or Strange Folk character, use [`lf.people.moveTo`](../api/people.md#send-a-story-character-to-a-new-spot). Someone you send to the garage will pause if you talk to them, then continue. They keep the last destination they reached after a reload. You can start an unfinished walk again.

Use `lf.people.escort` when the player should guide one of your add-on's strangers. Both must be on foot inside the destination circle for arrival. A route stop or escort destination can have a line or a conversation.

If a companion needs support, give the player a chance to [help them walk](11-stories.md#help-a-companion-with-a-broken-leg). Each short stretch starts with the player’s approval.

## Check the ending

An accepted walk or escort returns a handle, a value you use to check or stop that attempt. Wait for `arrived` before advancing the story. If you miss the event, read `lf.companions.moveStatus`, `lf.people.moveStatus` or `lf.people.escortStatus` with the handle. Short walks can still fail with `move_timed_out` if the companion cannot reach the point in time, for example in a crowded camp.

Update your own stage before calling `stopMove` or `stopEscort`. The finish callback may run during the stop call.

## Try one walk

Use the [single-walk helper](../api/timing.md#return-callback-and-event) after `game.ready`. Give it your add-on handle, a companion ID, a map point, a story table and a reporting function such as `print`. It returns the walk handle and a stop function, or `nil` and the refusal reason. Use a separate story table for each concurrent walk.

[The Courier](../../addons/examples/the-courier) sends a companion to a meeting point. [The Turnoff](../../addons/examples/the-turnoff) shows an escorted stranger, a conversation and a Notebook entry. The [people guide](../api/people.md#companion-commands-and-interrupted-actions) covers interruptions.

## Guide a stranger to a meeting point

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.escort-nora", name = "Walk Nora Home", version = "1.0", api = "1.0",
}
if not lf then return print("[Escort] " .. tostring(reason)) end

local saved = assert(lf.save.data({ requested = false }))
-- Change this to a place on your own map.
local home = { x = 10620, y = 9800, z = 0 }
assert(lf.events.on("game.ready", function()
    -- The walk may have ended while the game was closed. Ask how it went.
    if saved.escort and not saved.ending then
        local outcome = lf.people.escortStatus(saved.escort)
        if outcome and outcome ~= "pending" then saved.ending = outcome end
    end
    if saved.requested then return end
    local player = getSpecificPlayer(0)
    if not player then return end
    local request, why = lf.people.spawn {
        key = "nora", how = "walk_in", recruited = false, stayGameHours = 48,
        at = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = player:getZ() },
        identity = { gender = "female", forename = "Nora", surname = "Finch" },
    }
    if not request then return print("[Escort] " .. why) end
    -- Ask for her only once in this world.
    saved.requested = true
end))

local ok, why = lf.interactions.define {
    name = "walk_home", label = "Walk Nora home",
    -- Only on Nora, and only before the walk.
    available = function(id) return not saved.escort and id == lf.people.find("nora") end,
    run = function(id)
        if saved.escort then return end
        -- She follows you. Lead her there. radius is how close to home counts.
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
    -- Every walk sends this event. Act on your own, and only once.
    if event.handle ~= saved.escort or saved.ending then return end
    saved.ending = event.outcome
    local line = event.outcome == "arrived"
        and "Nora made it home." or "Nora didn't make it home."
    local shown, refusal = lf.player.think(line)
    if not shown then print("[Escort] " .. refusal) end
end))
```

Set the home coordinates to a reachable spot a short walk away. Nora walks in from nearby. With `walk_in`, the player's position is a meeting point. An `appear` request would need an empty square. Choose the escort from Nora's menu and lead her there, or walk away until she gives up. The example allows one accepted escort. Its event records the ending and tries to show a thought. On reload it recovers a retained ending silently. An active escort may still read `pending` while Nora loads.
