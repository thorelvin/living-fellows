<!-- SPDX-License-Identifier: MIT -->

# Encounters and trades

Use `lf.people.spawn` with `recruited = false` after `game.ready` to bring a stranger. Read the outcome with `lf.people.spawnStatus(request)` or `spawn.finished`. Keep the person's key to find them on reload. The companion trade below uses a receipt to make the transfer safe to repeat.

```lua
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.encounters", name = "Bandage Swap", version = "1.0", api = "1.0",
})

local state = assert(lf.save.data({ traded = false }))
assert(lf.interactions.define {
    name = "swap_bandage",
    label = "Swap a bandage for a comb",
    available = function(id)
        local person = lf.people.get(id)
        return not state.traded and person and person.recruited
    end,
    run = function(id)
        local receipt = lf.inventory.exchange(id, {
            receipt = "first_swap", toPerson = { "Base.Bandage" }, toPlayer = { "Base.Comb" },
        })
        if receipt then state.traded = true end
        return receipt ~= nil
    end,
})
```

See [Timing and recovery](timing.md) for callback order, saved encounters and exchange retries.

An escort temporarily lets one of your strangers follow. Supply a destination circle and an optional time limit. Talk and first aid stay available. The escort saves with the person. On arrival your add-on can ask for a line or conversation after release.

A standoff uses one to four of your own strangers. Supply a toll or exact item counts. Living Fellows warns the player and opens a demand. Give the player space to pay, refuse, flee or fight. Make the threat and the stakes clear before anyone attacks. `lf.people.leave` asks an available stranger to walk off and retire once unseen.

Only loose items in the main inventory are exchanged. Equipped items, favourites and a bag or kit with something in it stay with their owner. Pens, forks and most tools are weapons in Project Zomboid, and an unarmed companion will hold one. If your story needs such an item back, give the person a better `weapon` when you spawn them.

Check receipt status after a failed exchange. `pending` means Living Fellows is recovering items. Reusing a committed receipt with the same request returns that receipt without moving items. Use `lf.companions.adjust(id, { trust = 2, bond = 1 })` for a measured relationship change after an encounter. Each value has a daily budget. Read the current values from the companion snapshot.

[The Courier](../../addons/examples/the-courier) brings in a stranger, tracks his arrival and uses a saved receipt for an exact-item trade.

[Complete kit fixture](../../tests/api/fixtures/guide/encounters/42/media/lua/shared/LFGuideEncounters.lua) · [API reference](reference.md)
