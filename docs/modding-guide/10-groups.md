# Households and bandit camps

Use `lf.groups.define` at file load for one to four people who belong together. Set `kind` to `household` or `bandits`. Set `where.at` for a fixed home, or omit `where` to let Living Fellows pick a site through the normal spawn pool. Read the group and its member states with `lf.groups.get(name)`.

## Give a warning and a way out

Bandit camps use Living Fellows' encounter rules. For up to four of your own spawned strangers, use `lf.people.standoff` to make a demand for a toll or exact items. Give the player room to pay, withdraw or stand their ground.

Test the retreat as well as the fight. Decide what the story does if a person leaves, dies or joins the party. Preserve the group's history when the player returns to an empty home.

See [Households and bandit camps](../api/groups.md) and [Encounters and trades](../api/encounters.md).

## Give a resident a conversation

Give an unrecruited member of your own household `dialogue = "supplies"` and [define a conversation](05-talking.md) with that name in the same add-on. The member keeps the usual menu actions and gets an extra choice. Check the binding at `game.ready`. A member who becomes a companion uses the normal companion actions.

## Invite the player inside

Once your family has formed, you can [invite a visitor](../api/groups.md#invite-a-visitor) from an event, a letter or a conversation. For example, `lf.groups.invite("price_house", 2)` asks for two game hours. Tell the player they can enter only if it succeeds. The normal rules for theft and threats still apply.

## Let the story follow the family

With `api = "1.2"` your add-on hears what happens to its own group: `group.appeared`, `group.met`, `group.changed` and `group.gone`. When a family turns hostile, the event says why, such as `theft` or `trespass`. Use that to write two different scenes for a thief and for someone who only stayed too long. See [what each event and cause means](../api/groups.md#follow-what-happens-to-them).

## Put a household at a fixed home

Follow the [writing rules](../api/style.md) for the group's label, names and lines.

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.price-house", name = "The Price Household", version = "1.0", api = "1.0",
}
if not lf then return print("[House] " .. tostring(reason)) end

local draft = {
    name = "price_house",
    label = "Price household",
    kind = "household",
    -- Where they live. Change it to a place on your own map.
    where = { at = { x = 10620, y = 9800, z = 0 }, radius = 20 },
    members = {
        { identity = { forename = "June", surname = "Price", gender = "female" } },
        { identity = { forename = "Cal", surname = "Price", gender = "male" } },
    },
    -- The days between which they may first turn up.
    firstDay = 1, lastDay = 12,
}
-- Checks the draft and names the field that is wrong. Handy while you write.
local ok, why, path = lf.definitions.validate("groups", draft)
if not ok then return print("[House] " .. why .. " at " .. tostring(path)) end
local queued, problem = lf.groups.define(draft)
if not queued then return print("[House] " .. problem) end

assert(lf.events.on("game.ready", function()
    -- Look after the load: was the group accepted, and where does it stand?
    local row = lf.definitions.get("groups", draft.name)
    if not row or row.state ~= "ready" then
        print("[House] " .. tostring(row and (row.reason or row.state)))
        return
    end
    local group, refusal = lf.groups.get(draft.name)
    if not group then
        print("[House] " .. refusal)
        return
    end
    print("[House] " .. group.state)
    if group.state == "waiting" and group.waitingReason then
        print("[House] " .. group.waitingReason)
    end
end))
```

Set the coordinates inside a building. With households enabled, the group can first appear from world day 1 through day 12 if the building and spawn squares pass the site checks. The console prints the state at load, which can be `waiting` before the residents appear.

## Check a house before assigning it

For a draft with a fixed home, call `lf.groups.checkSite(draft)` from `game.ready` onward. To preview a house from `lf.places.find`, pass its ID as the second argument. This checks the selected building under manual placement rules and leaves the draft's original home alone. The group's radius controls activity around home. It does not expand the search for standing room.

A malformed draft or a missing home can return `nil`, followed by the reason and field path. Otherwise read `site.status`. A table alone tells you only that the check ran.

| Status | Meaning for June and Cal |
| --- | --- |
| `valid` | Two different positions are usable now. The day and the group's place in the schedule still matter. |
| `invalid` | A rule failed. Read `site.issues[1].code`, for example `home_claimed`. |
| `unknown` | The area is unloaded, the check was incomplete or too many positions are visible. Use the issue code to decide what to do. |

A successful search can stop as soon as it finds two places. Use `site.availableSquares` only when present. It counts usable positions out of sight. Check when the author settles on a building, since large buildings can take more than one frame's work. A preview never clears, protects or reserves a home. See [waiting reasons and next steps](../api/groups.md#why-is-the-group-still-waiting).

## Decide how they treat the player

A household warns strangers away. To change that, add `visitors = "welcome"` to the household's definition.

Use `"warn"`, `"welcome"`, `"ignore"` or `"attack"`. A friendly family still remembers it when the player aims at them or steals. See [what each choice does](../api/groups.md#choose-how-a-household-treats-visitors).

## Give a family a home at runtime

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf = assert(API.addon {
    id = "yourname.manual-family", name = "A Home for the Prices", version = "1.0", api = "1.0",
})

assert(lf.groups.define {
    -- "manual" means they wait until you give them a home.
    name = "family", kind = "household", spawn = "manual",
    members = { { identity = { forename = "June", surname = "Price", gender = "female" } } },
})

assert(lf.events.on("game.ready", function()
    local group = lf.groups.get("family")
    -- They have a home already, or had one. Leave it.
    if not group or group.state ~= "waiting" or group.home then return end
    -- Pick the house in this world, so that no fixed address is needed.
    local house, reason = lf.places.find {
        kind = "house", rooms = { "bedroom" }, minDistance = 30, maxDistance = 150,
    }
    if not house then return print("[Prices] " .. reason) end
    local ok, refused = lf.groups.place("family", house.id)
    if not ok then print("[Prices] " .. refused) end
end))
```

With households enabled, the family waits for you to approach its loaded home. The home is saved as soon as the call succeeds. If the story later needs to recover a home that has become blocked or has disappeared from the map, call `lf.groups.place` with the same group name and a different building ID while the group is still waiting.
