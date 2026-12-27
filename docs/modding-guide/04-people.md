# People in a story

A **companion** has joined the player's party. Read their current state with `lf.companions.get(id)`. The result is a snapshot, a copy of what Living Fellows knew at that moment. Read it again when the story needs a current answer.

## A visitor or a resident

Use `lf.people.spawn` for a stranger your add-on requests while the game is running. Give the request a stable key such as `courier`. An accepted request has an ID. Use `spawnStatus` to check that request and `people.find` to find the person later by key. A person who died or left is part of the story's history. Plan an ending for that case.

**Strange Folk** are encounters defined before the save loads. Living Fellows handles when they appear, how their menu choices work and whether they can join. Use a placed Folk definition if the person belongs at a particular home. Check `lf.folk.get(name)` to tell a waiting encounter from one that already ended.

Start with one person and decide how the player can leave the meeting. Then decide whether the person can join. Use [Bringing people into Living Fellows](../api/people.md), [Strange Folk](../api/strange-folk.md) and [Placed Folk](../api/placed-people.md) for the three sets of options.

## Bring in a visitor

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.wade", name = "A Roadside Visitor", version = "1.0", api = "1.4",
}
if not lf then return print("[Visitor] " .. tostring(reason)) end

local saved = assert(lf.save.data({ requested = false }))
assert(lf.events.on("game.ready", function()
    local id, fate = lf.people.find("wade")
    if id or fate then
        print("[Visitor] " .. tostring(id or fate))
        return
    end
    if saved.requested then return end
    local player = getSpecificPlayer(0)
    if not player then return end

    local request, why = lf.people.spawn {
        key = "wade", how = "walk_in", recruited = false, stayGameHours = 48,
        at = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = player:getZ() },
        identity = { gender = "male", forename = "Wade", surname = "Ellis" },
    }
    if not request then return print("[Visitor] " .. why) end
    saved.requested = true
end))
assert(lf.events.on("spawn.finished", function(event)
    if event.key == "wade" then print("[Visitor] " .. tostring(event.id or event.reason)) end
end))
```

Change Wade's name and how long he stays first. In a safe area Wade walks in near you, and the console shows his ID when he arrives. After reload the file looks him up by key and keeps his history if he has left or died.
