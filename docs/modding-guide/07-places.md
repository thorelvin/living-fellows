# Places, clearing and protecting

Use `lf.places.describe` when your add-on needs words for a spot. The result's `text` can be absent outdoors when street details are unavailable. Use `lf.places.watch` to notice the player entering a circle or box on the chosen floor. If a watch starts with the player inside, it waits for them to leave and enter again. Recreate watches after reload. Record important visits in `onEnter`, which runs separately from the queued `place.entered` event.

For an exit, pass `onLeave` as the third argument or listen for `place.left`. You can also [watch companions or your story characters](../api/places.md#watch-an-entrance-or-exit). If a character dies or the area unloads, the watch stays silent.

## How long has the player been away?

Suppose someone at home worries after half an hour. Two trips of fifteen
minutes each add up to half an hour. Neither took that long on its own.

Use `lf.places.trackZone("home", area)` when the story starts and again on
`game.ready` after loading. Read `lf.places.zoneStatus("home")` before a
story decision. Wait for a result with `known` set to true.

- For half an hour in one trip, check `outsideHours >= 0.5`.
- For half an hour over several trips, check `totalOutsideHours >= 0.5`.
- When the player comes back, `lastOutsideHours` gives the length of the
  completed trip. The current absence is already zero.

Try [two trips from Kate's house](02-first-addon.md#two-clocks-for-home).
The [zone example](../api/places.md#time-away-from-home) shows the calls
and what survives a reload. Reuse the same name and bounds to keep the
hours. Use `lf.places.stopZone("home")` only when you want to forget them.
Each add-on has room for 16 named zones, including inactive ones.

## Make an arrival safer

Use `lf.places.clear` for a small arrival area. Clearing is best effort. Living Fellows leaves zombies the player can see or that are chasing. Read the result and make the story work if the player finds the place unsafe.

Use `lf.places.protect` to lock and strengthen eligible doors and windows in a loaded building. Protection can release as the player gets close. With room protection, doors to the room can stay locked until the player approaches them. Read `lf.places.protectStatus` and call `lf.places.release` when the story no longer needs the hold.

An active protection can survive reload. See the [place calls](../api/reference.md#lfplaceswatch) and the [timing table](../api/timing.md#actions-that-take-time).

## Mark the first visit to a place

If the visit shows a line to the player, follow the [writing rules](../api/style.md).

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.pump", name = "The Water Pump", version = "1.0", api = "1.0",
}
if not lf then return print("[Pump] " .. tostring(reason)) end

local saved = assert(lf.save.data({ visited = false }))
-- Change this to a place on your own map.
local area = { x = 10620, y = 9800, z = 0, radius = 5 }

local function watch()
    local handle, why
    -- Called when the player comes inside the area.
    handle, why = lf.places.watch(area, function()
        if saved.visited then return end
        saved.visited = true
        local shown, refusal = lf.player.think("There's the pump.")
        if not shown then print("[Pump] " .. refusal) end
        -- Said once, so the watch isn't needed any more.
        lf.places.unwatch(handle)
    end)
    if not handle then print("[Pump] " .. why) end
end

assert(lf.events.on("game.ready", function()
    if saved.visited then return end
    -- Ask for fewer zombies there first. It may fail, and the story goes on.
    local handle, why = lf.places.clear(area, function(result)
        if result.outcome ~= "cleared" then print("[Pump] " .. result.outcome) end
        watch()
    end)
    if not handle then
        print("[Pump] " .. why)
        watch()
    end
end))
```

Set the coordinates to a real spot near where you will load. The watch starts after clearing ends, or immediately if the clear request is refused. Wait outside the circle until the watch starts, then enter. The first recorded visit is saved even if the thought is refused.

## Set out a note in a house

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf = assert(API.addon {
    id = "yourname.kitchen-letter", name = "The Kitchen Letter", version = "1.0", api = "1.0",
})

assert(lf.notes.define {
    name = "letter",
    title = "For Jo",
    text = "Jo,\n\nI left before dawn. Try the bridge.\n\nLee",
})

local saved = assert(lf.save.data({ found = false }))
local function recordDiscovery()
    saved.found = true
end

-- Two ways to learn that it was found: this event, or the look after a load.
assert(lf.events.on("place.found", function(event)
    if event.name == "kitchen_letter" then recordDiscovery() end
end))

assert(lf.events.on("game.ready", function()
    local status = lf.places.prepareStatus("kitchen_letter")
    if status == "found" then recordDiscovery() end
    -- Already prepared, or on its way. Only a failure is tried again.
    if status and status ~= "failed" then return end

    -- Any house with a kitchen, not too close and not too far.
    local house, reason = lf.places.find {
        kind = "house", rooms = { "kitchen" }, minDistance = 30, maxDistance = 150,
    }
    if not house then return print("[Kitchen Letter] " .. reason) end
    local ok, refused = lf.places.prepare {
        name = "kitchen_letter", place = house.id, things = { { note = "letter", room = "kitchen" } },
    }
    if not ok then print("[Kitchen Letter] " .. refused) end
end))
```

Approach the chosen house and look into the kitchen. The saved flag also records the discovery if you reload after the event. An order with only blood can be found by seeing the blood square within six metres. If the game skips a body because zombies are disabled, the planned body square still counts for discovery.
