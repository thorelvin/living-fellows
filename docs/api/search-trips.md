<!-- SPDX-License-Identifier: MIT -->

# Search expedition add-ons

Register a supply category with `lf.supplies.define` while Lua loads and declare `api = "1.2"` in `API.addon`. Players can pick the category under **Search for supplies → Supplies to find**. They use the normal expedition planner to choose a crew, a target and a quantity. [Repair Supplies Search example](../../addons/examples/repair-supplies-search)

## Add a planner option

This registration comes from the complete example, whose add-on ID is `example.repair-search`. `lf` is the handle returned by `API.addon`.

```lua
assert(lf.supplies.define {
    name = "repair_supplies",
    label = "Repair supplies",
    items = { "Base.NailsBox", "Base.Woodglue", "Base.Twine" },
})
```

The registration queues the category. Living Fellows qualifies the category name as `example.repair-search:repair_supplies`. Exact script item types are case-sensitive. You can also use `tag:Name` for a base tag or `tag:namespace:name` for a qualified tag. Tag matching is case-insensitive. A matching room fragment in `roomContains` raises the priority of containers in that room.

`maxQuantity` caps the planner's requested item count between 1 and 16 and defaults to 8. `storage` chooses a stock camp storage category and defaults to `general`. This selection applies to the Search delivery. Ordinary camp sorting keeps its existing item classifications. [Supply definition and limits](reference.md#supplydefinition)

## Follow departure and return

Listen for `trip.departed` and `trip.returned`. Both payloads carry the trip ID, companion IDs, `kind = "search"` and the qualified `category` for the add-on Search. `trip.returned` includes the outcome. A stock trip omits `category`. Save the ID rather than a display label when tracking a particular supply category. [Trip event payloads](reference.md#tripdeparted)

```lua
local category = "example.repair-search:repair_supplies"
assert(lf.events.on("trip.returned", function(event)
    if event.category == category then
        print("[Repair Supplies Search] returned " .. event.trip .. " (" .. event.outcome .. ")")
    end
end))
```

The ordinary Search time limit, recall, cargo delivery and debrief apply. The planner can use the saved repeat plan while the category is available.

## Reload and remove the add-on

Loading without the add-on removes its planner category. If a crew was already out, Living Fellows stops that Search, brings the crew home and delivers any supplies they already collected through normal recovery. The returning event keeps the original `category`, so add-ons that stay enabled can identify the trip. Re-enable the category to plan a fresh Search.

Run `scripts/Test-Addon.ps1 -AddonRoot <path-to-addon>` with the installed game. The kit checks planner text, exact item types and the Search route through its return and removal round trip. [Add-on setup and validation](README.md)
