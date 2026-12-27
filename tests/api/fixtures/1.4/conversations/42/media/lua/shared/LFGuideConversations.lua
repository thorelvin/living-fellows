-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.conversations", name = "Back Road", version = "1.0", api = "1.4",
})

assert(lf.dialogue.define {
    name = "back_road",
    start = "greeting",
    topic = { label = "Ask about the back road", under = "get_to_know" },
    nodes = {
        greeting = {
            text = "The lane behind the shed is still open.",
            choices = {
                { label = "Which way?", next = "directions" },
                { label = "Thanks.", close = true },
            },
        },
        directions = {
            text = "Stay by the fence until you reach the road.",
            choices = { { label = "I will.", close = true } },
        },
    },
})

local progress = assert(lf.save.data({}))
assert(lf.events.on("game.ready", function(event)
    if event.firstLoad then progress.seen = true end
end))
