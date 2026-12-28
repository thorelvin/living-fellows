# Places, clearing and protecting

Start with `lf.places.describe` when your add-on needs a name for a spot. Its `text` can be missing outdoors, far from any street, so have a name of your own ready. Use `lf.places.watch` to notice entry into a circle or a box. Register a new watch after reload and remove it when the story no longer needs it. Record entry in the watch's `onEnter` callback if it must count even when the event queue drops an event.

## Make an arrival safer

Use `lf.places.clear` for a small arrival area. Clearing is best effort. Living Fellows leaves zombies the player can see or that are chasing. Read the result and make the story work if the player finds the place unsafe.

Use `lf.places.protect` to lock and strengthen eligible doors and windows at a loaded house. Protection can end when the player gets close. Check `protectStatus` and call `release` when the story no longer needs the hold. Give the player a way forward if the request is refused.

An active protection can survive reload. See the [place calls](18-reference.md#lfplaceswatch) and the [timing table](../api/timing.md#what-survives-a-reload).

## Mark the first visit to a place

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.pump", name = "The Water Pump", version = "1.0", api = "1.4",
}
if not lf then return print("[Pump] " .. tostring(reason)) end

local saved = assert(lf.save.data({ visited = false }))
local area = { x = 10620, y = 9800, z = 0, radius = 5 }

local function watch()
    local handle, why
    handle, why = lf.places.watch(area, function()
        if saved.visited then return end
        saved.visited = true
        local shown, refusal = lf.player.think("There's the pump.")
        if not shown then print("[Pump] " .. refusal) end
        lf.places.unwatch(handle)
    end)
    if not handle then print("[Pump] " .. why) end
end

assert(lf.events.on("game.ready", function()
    if saved.visited then return end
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

Set the coordinates to a real spot near where you will load. The file tries to clear the area first, then watches for your arrival even if clearing fails. Enter the circle from outside to see the thought once for that world.

## Set out a note in a house

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf = assert(API.addon {
    id = "yourname.kitchen-letter", name = "The Kitchen Letter", version = "1.0", api = "1.4",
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

assert(lf.events.on("place.found", function(event)
    if event.name == "kitchen_letter" then recordDiscovery() end
end))

assert(lf.events.on("game.ready", function()
    local status = lf.places.prepareStatus("kitchen_letter")
    if status == "found" then recordDiscovery() end
    if status and status ~= "failed" then return end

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
