# The Notebook and story starts

Use `lf.quests.set` to write a Notebook entry when the player learns something worth remembering. Update the open entry under the same name as the next step changes. Call `lf.quests.finish(name, "done")` or use `"failed"` for a failed ending. `lf.quests.get(name)` returns `state = "dropped"` while a dropped entry is retained.

Keep the story stage in your save data. The Notebook tells the player what their character knows. A stage tells your code what to do when the player acts or the world reloads.

## Give the player time

Suppose a household can wait two game hours for a delivery. Register a `timer.finished` listener at file load. In the choice that accepts the job, call `lf.timers.start("delivery", 2)`. Save the new stage only if the call succeeds. If the player arrives in time, call `lf.timers.stop("delivery")` and record the delivery.

On reload, `lf.timers.get("delivery")` gives the hours left. Zero means the deadline passed and the finish is waiting. Starting it again would return `timer_name_taken`. A missing timer returns `nil, "timer_not_found"`.

In your listener, check `event.name` and the saved stage. The finish arrives once even if the add-on was absent at the deadline. Use `event.hoursLate` to decide how things changed in the meantime. The name is already free inside the callback.

## Offer a choice at the start

Register your story with `lf.scenarios.define` at file load. Follow the [writing rules](../api/style.md) for its label and description. In a supported new Solo game, the player can open **Story** beside the starting location. **Normal play** is the default. The preview shows how many people join and which settings the story turns off.

Living Fellows rechecks the story and the final companion limit when the world starts. In `game.ready`, read both results of `lf.scenarios.current()`. An ordinary story accepted from Solo setup keeps the usual starting location. The owner gets its local story name and `"chosen"`. If you supplied `run`, it ran before `game.ready`. **Normal play** gives `nil, "none"`.

If setup couldn't offer the choice or the story no longer fits, the game can pause to ask in the world. A new question requires an available story and a world within its first game hour with no Living Fellows save data. The state is then `waiting`. An ordinary story chosen here runs its opening when the player answers.

If the story needs a particular room, [add a required house](../api/story-starts.md#require-a-house). The player sees the place name before choosing. The game must load the house to check for enough space and a safe way out. In `game.ready` you'll still see `nil, "waiting"`. Use `how = "appear"` for these companions and keep their keys free. Living Fellows calls `run` once the player reaches the approved room and the answer is saved.

Each house story gets one try when the world is new. If the check fails or the player reloads during the trip, the game tries to take them back to their usual start. Once back, they can choose another available story or **On your own**.

Listen for `scenario.started` to learn when all the starting arrivals have settled, including any failures. Read each person's `key` and `outcome` in `event.people`. A saved answer wins on reload. The opening callback doesn't repeat.

To pause random Living Fellows households during the opening, add `content = { households = false }` to the definition. Your own family can still arrive if the player's Sandbox settings and the house allow it. Later, `lf.content.set("households", true)` hands that choice back to the player. Check the return value before continuing. Reading `lf.content.get("households")` can still give `false` if the player turned households off.

Only the chosen story's owner can change these settings. The world remembers later changes. Removing the story restores normal play until the story returns. See [the twelve settings and EMMA warning](../api/story-starts.md#pause-features-for-the-chosen-story) before disabling the terminal.

For a story that can begin in an existing save, give the player a way to start it in the world. [The Last Nurse](../../addons/examples/the-last-nurse) requests Sarah’s visit at `game.ready`. She walks in without adding a story to the starting-location screen. See [The Notebook](../api/quests.md) and [Story starts](../api/story-starts.md).

## Update a note in three stages

Follow the [writing rules](../api/style.md) for the title and hints the player will read.

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.shed-note", name = "Find the Shed", version = "1.0", api = "1.0",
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

Put the two stops on reachable squares far enough apart that their circles do not touch. Enter each circle from outside after its watch starts. The Notebook points to the fence, then the shed, then shows the entry as done. The example leaves a retained dropped entry alone on reload.
