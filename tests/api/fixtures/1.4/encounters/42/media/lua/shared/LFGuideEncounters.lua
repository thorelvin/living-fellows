-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.encounters", name = "Bandage Swap", version = "1.0", api = "1.4",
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

local progress = state
assert(lf.events.on("game.ready", function(event)
    if event.firstLoad then progress.seen = true end
end))
