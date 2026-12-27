-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.quests", name = "Check the Shed", version = "1.0", api = "1.4",
})

local progress = assert(lf.save.data({ noted = false }))
assert(lf.events.on("game.ready", function()
    if progress.noted then return end
    progress.noted = lf.quests.set("check_shed", {
        title = "Check the shed",
        text = "There might still be a lantern behind the door.",
        steps = { { text = "Look behind the shed door" } },
        canDrop = true,
    }) == true
end))
