# Camp work, downtime and orders

Use a camp job for work that belongs to a camp. Its planner receives a camp snapshot and can return a plan with steps. Living Fellows assigns a worker and runs those steps. Start with a short walk within work reach. Check the completion outcome before counting a round.

Downtime fills a free moment with something like whittling. Living Fellows chooses among available activities, and rest or other needs can take priority.

## Add an order

`lf.companions.order` selects a built-in instruction for a companion. To add a menu order, call `lf.orders.define` at file load. Have its handler return an intent, a plain description of what the companion should try. A behavior reads the intent and can offer a timed action.

A timed action is a job the game runs over time. Submit the native action once. Give credit or apply story effects after it finishes successfully. A cancelled action should leave the player free to try again.

[Perimeter Walk](../../addons/examples/perimeter-walk) shows a camp job and downtime. [Hold the Doorway](../../addons/examples/hold-the-doorway) shows a custom order and native action. The [work records](18-reference.md#jobdefinition) list the fields you can use.

## Send a worker to one corner

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.corner", name = "Check the Corner", version = "1.0", api = "1.4",
}
if not lf then return print("[Corner] " .. tostring(reason)) end

local ok, why = lf.jobs.define {
    name = "corner", label = "Check the corner", affinity = { generalist = 5 },
    outdoor = true, limit = 1, intervalMs = 120000, retryMs = 120000,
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

Change the destination within a ground-floor camp area first. With outdoor work allowed, an eligible worker can walk to that corner and the console reports a finished check. A camp with no suitable area gets no plan.


## Offer a seat activity

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.whittle", name = "Camp Whittling", version = "1.0", api = "1.4",
}
if not lf then return print("[Whittling] " .. tostring(reason)) end

local ok, why = lf.downtime.define {
    name = "whittle",
    label = "Whittling",
    family = "habits",
    place = "seat",
    pose = "work_hands",
    durationMs = 8000,
    cooldownMs = 900000,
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
