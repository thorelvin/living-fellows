# Camp work, downtime and orders

Use `lf.jobs.define` at file load for work that belongs to a camp. Its planner receives a camp snapshot and can return a plan with steps. Living Fellows assigns a worker and runs those steps. Count a round in `finish` when the outcome is `completed`.

Use `lf.downtime.define` for a quiet activity. Living Fellows chooses among available activities, and rest or other needs can take priority.

## Add an order

`lf.companions.order` selects a built-in instruction for a companion. To add a menu order, call `lf.orders.define` at file load. Have its handler return an intent, a plain description of what the companion should try. Register the behavior that reads it with `lf.behaviors.define`. A behavior can offer a timed action registered with `lf.timedActions.define`.

A timed action is a job the game runs over time. Submit the native action once. Give credit or apply story effects after it finishes successfully. A cancelled action should leave the player free to try again.

[Perimeter Walk](../../addons/examples/perimeter-walk) shows a camp job and downtime. [Hold the Doorway](../../addons/examples/hold-the-doorway) shows a custom order and native action. The [work records](../api/reference.md#jobdefinition) list the fields you can use.

## Send a worker to one corner

Use the [writing rules for labels](../api/style.md#job-and-activity-labels) when naming a job or activity in the camp panel.

`intervalMs` controls how often the planner runs. Set `retryMs` to choose a fixed delay after a failed attempt. The example below waits two real minutes between attempts. Both intervals use milliseconds and must be at least 30,000 when supplied. Omit `retryMs` to use the camp schedule. A missing prerequisite gets a fresh check after one minute. An ordinary failure adds a minute to the wait. The third consecutive failure ends an add-on job.

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.corner", name = "Check the Corner", version = "1.0", api = "1.0",
}
if not lf then return print("[Corner] " .. tostring(reason)) end

-- affinity says who likes the job. The two times are in milliseconds.
local ok, why = lf.jobs.define {
    name = "corner", label = "Check the corner", affinity = { generalist = 5 },
    outdoor = true, limit = 1, intervalMs = 120000, retryMs = 120000,
    -- Return the steps, or nothing when there is nothing to do right now.
    plan = function(camp)
        if not camp.active or not camp.outdoorWorkAllowed then return end
        for _, area in ipairs(camp.areas) do
            if area.z == 0 then
                return { target = { camp = camp.id }, steps = {
                    { "move_to", x = area.x1 + 0.5, y = area.y1 + 0.5, z = area.z },
                } }
            end
        end
    end,
    finish = function(_, outcome)
        if outcome == "completed" then print("[Corner] Checked.") end
    end,
}
if not ok then print("[Corner] " .. why) end
```

The example picks the centre of the corner square at `x1, y1` in the first ground-floor camp area. With outdoor work allowed, an eligible worker can walk there and the console reports a finished check. Try it in an area with a clear corner inside work reach.

## A camp job that remembers

Someone walks to a corner of the camp and looks around, five rounds in all. The count is saved, so a load continues where they were. Only a finished round counts.

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.fence-check", name = "Fence Check", version = "1.0", api = "1.0",
}
if not lf then return print("[Fence] " .. tostring(reason)) end

local ROUNDS = 5
-- Saved with the world. The numbers here are only for a new world.
local saved = assert(lf.save.data({ done = 0 }))

local ok, why = lf.jobs.define {
    name = "fence", label = "Check the fence", affinity = { guard = 9, generalist = 3 },
    outdoor = true, limit = 1, intervalMs = 120000, retryMs = 120000,
    plan = function(camp)
        -- After the last round there is nothing left to plan.
        if saved.done >= ROUNDS or not camp.active or not camp.outdoorWorkAllowed then return end
        for _, area in ipairs(camp.areas) do
            if area.z == 0 then
                -- A different corner each round, so the saved number matters.
                local east = saved.done % 2 == 1
                return { target = { camp = camp.id }, steps = {
                    { "move_to", x = (east and area.x2 or area.x1) + 0.5, y = area.y1 + 0.5, z = area.z },
                    { "pose", "look_around", 3000 },
                } }
            end
        end
    end,
    finish = function(_, outcome)
        -- Called off or failed: the round wasn't walked, so it doesn't count.
        if outcome ~= "completed" then return end
        saved.done = saved.done + 1
        print("[Fence] Round " .. saved.done .. " of " .. ROUNDS .. ".")
    end,
}
if not ok then print("[Fence] " .. why) end
```

Change `ROUNDS` and the steps. To start over every day, save the day beside the count and set `done` to 0 when it changes.

## Offer a seat activity

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.whittle", name = "Camp Whittling", version = "1.0", api = "1.0",
}
if not lf then return print("[Whittling] " .. tostring(reason)) end

-- A pastime: eight seconds, in a seat, at most every fifteen minutes.
local ok, why = lf.downtime.define {
    name = "whittle",
    label = "Whittling",
    family = "habits",
    place = "seat",
    pose = "work_hands",
    durationMs = 8000,
    cooldownMs = 900000,
    -- Return true when it fits. Nothing means not now.
    candidate = function(_, camp)
        if camp.active then return true end
    end,
    finish = function(_, outcome)
        if outcome == "completed" then
            print("[Whittling] Finished.")
        end
    end,
}
if not ok then print("[Whittling] " .. why) end
```

Change the label and choose a pose that fits a seat. When camp is active and a companion has time and a seat, they may sit and work with their hands. The console reports completion when the activity finishes.
