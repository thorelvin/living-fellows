# The Notebook and story starts

Use `lf.quests.set` when the player learns something worth writing in the Notebook. Record their next useful step. Replace the entry when that step changes, then use `finish` to record an ending. If the player drops an entry, read its state before deciding whether to show it again.

Keep the story stage in your save data. The Notebook tells the player what their character knows. A stage tells your code what to do when the player acts or the world reloads.

## Offer a choice at the start

Use `lf.scenarios.define` if the player should be able to choose your story at the start of a new world. Define what the choice promises, who arrives and what should happen if the arrival fails. Use `lf.scenarios.current()` to recover the saved choice. Track each planned arrival by its named person key.

Keep an in-world route to the story if players should be able to start it in an existing save. See [The Notebook](../api/quests.md), [Story starts](../api/story-starts.md) and [The Last Nurse](../../addons/examples/the-last-nurse).

## Update a note in three stages

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.shed-note", name = "Find the Shed", version = "1.0", api = "1.4",
}
if not lf then return print("[Shed] " .. tostring(reason)) end

local saved = assert(lf.save.data({ stage = 1 }))
local stops = {
    { x = 10620, y = 9800, z = 0, radius = 3 },
    { x = 10630, y = 9800, z = 0, radius = 3 },
}
local hints = { "Look for the fence.", "Follow the fence to the shed." }

local function update()
    local entry = lf.quests.get("shed")
    if entry and entry.state ~= "open" then return end
    local ok, why
    if saved.stage == 3 then
        ok, why = lf.quests.finish("shed", "done")
    else
        local point = stops[saved.stage]
        ok, why = lf.quests.set("shed", {
            title = "Find the shed", text = hints[saved.stage], canDrop = true,
            at = { x = point.x, y = point.y, z = point.z },
        })
    end
    if not ok then
        print("[Shed] " .. why)
        return
    end
    local stop = stops[saved.stage]
    if not stop then return end

    local handle
    handle, why = lf.places.watch(stop, function()
        local current = lf.quests.get("shed")
        lf.places.unwatch(handle)
        if not current or current.state ~= "open" then return end
        saved.stage = saved.stage + 1
        update()
    end)
    if not handle then print("[Shed] " .. why) end
end
assert(lf.events.on("game.ready", update))
```

Set the two stops far enough apart that their circles do not touch. The Notebook points to the fence, then the shed, and shows the note as done after the second visit. If you drop it, it stays dropped on reload.
