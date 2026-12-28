# Households and bandit camps

Use `lf.groups.define` at file load when several people belong together. A household has residents and a home. A bandit camp can be hostile. Choose the home, member identities and starting gear, then use `lf.groups.get` to inspect the record when the story resumes.

## Give a warning and a way out

The player needs a chance to understand the demand and leave. A warning lets them choose whether to pay, withdraw or stand their ground. Use the camp's supported encounter rules. For one of your own spawned strangers, `lf.people.standoff` offers a warning, a demand and a way to disengage.

Test the retreat as well as the fight. Decide what the story does if a person leaves, dies or joins the party. Preserve the group's history when the player returns to an empty home.

See [Households and bandit camps](../api/groups.md) and [Encounters and trades](../api/encounters.md).

## Put a household at a fixed home

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.price-house", name = "The Price Household", version = "1.0", api = "1.4",
}
if not lf then return print("[House] " .. tostring(reason)) end

local ok, why = lf.groups.define {
    name = "price_house",
    label = "Price household",
    kind = "household",
    where = { at = { x = 10620, y = 9800, z = 0 }, radius = 20 },
    members = {
        { identity = { forename = "June", surname = "Price", gender = "female" } },
        { identity = { forename = "Cal", surname = "Price", gender = "male" } },
    },
    firstDay = 1, lastDay = 12,
}
if not ok then
    print("[House] " .. why)
    return
end

assert(lf.events.on("game.ready", function()
    local group, refusal = lf.groups.get("price_house")
    if not group then
        print("[House] " .. refusal)
        return
    end
    print("[House] " .. group.state)
end))
```

Set the coordinates inside a building first, then change the two names. Visit during the stated days with households enabled. If the home passes the game's site checks, you can meet both residents there.

## Give a family a home at runtime

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf = assert(API.addon {
    id = "yourname.manual-family", name = "A Home for the Prices", version = "1.0", api = "1.4",
})

assert(lf.groups.define {
    name = "family", kind = "household", spawn = "manual",
    members = { { identity = { forename = "June", surname = "Price", gender = "female" } } },
})

assert(lf.events.on("game.ready", function()
    local group = lf.groups.get("family")
    if not group or group.state ~= "waiting" or group.home then return end
    local house, reason = lf.places.find {
        kind = "house", rooms = { "bedroom" }, minDistance = 30, maxDistance = 150,
    }
    if not house then return print("[Prices] " .. reason) end
    local ok, refused = lf.groups.place("family", house.id)
    if not ok then print("[Prices] " .. refused) end
end))
```

With households enabled, the family waits for you to approach its loaded home. The home is saved as soon as the call succeeds. If the story later needs to recover a home that has become blocked or has disappeared from the map, call `lf.groups.place` with the same group name and a different building ID while the group is still waiting.
