# Households and bandit camps

Use `lf.groups.define` at file load for one to four people who belong together. Set `kind` to `household` or `bandits`. Set `where.at` for a fixed home, or omit `where` to let Living Fellows pick a site through the normal spawn pool. Read the group and its member states with `lf.groups.get(name)`.

## Give a warning and a way out

Bandit camps use Living Fellows' encounter rules. For up to four of your own spawned strangers, use `lf.people.standoff` to make a demand for a toll or exact items. Give the player room to pay, withdraw or stand their ground.

Test the retreat as well as the fight. Decide what the story does if a person leaves, dies or joins the party. Preserve the group's history when the player returns to an empty home.

See [Households and bandit camps](../api/groups.md) and [Encounters and trades](../api/encounters.md).

## Put a household at a fixed home

Follow the [writing rules](../api/style.md) for the group's label, names and lines.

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

Set the coordinates inside a building. With households enabled, the group can first appear from world day 1 through day 12 if the building and spawn squares pass the site checks. The console prints the state at load, which can be `waiting` before the residents appear.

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
