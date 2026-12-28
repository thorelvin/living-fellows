-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "fixture.fields14", name = "Field Refusals", version = "1.0", api = "1.0",
})

lf.dialogue.define {
    name = "back_road",
    start = "greeting",
    topic = { label = "Ask about the back road", under = "get_to_know" },
    nodes = {
        greeting = {
            text = "The lane behind the shed is still open.",
            choices = {
                { label = "Which way?", next = "missing" },
                { label = "Thanks.", close = true },
            },
        },
        directions = {
            text = "Stay by the fence until you reach the road.",
            choices = { { label = "I will.", close = true } },
        },
    },
}

lf.folk.define {
    name = "lookout",
    identity = { forename = "Mara", surname = "Vale", gender = "female" },
    appearance = { outfit = "Farmer" },
    where = { at = { x = 8140, y = 11735, z = 0 }, radius = 31 },
    protect = "building",
    clear = 10,
    moves = "post",
    lines = { greet = { "I saw you from the porch." } },
}

-- The game's ID for carpentry is Woodwork. Carpentry is only its shown name.
lf.folk.define {
    name = "carpenter",
    identity = { forename = "Ada", surname = "Vale", gender = "female" },
    appearance = { outfit = "Farmer" },
    skills = { Carpentry = 2 },
    where = { roomContains = { "garage" } },
    moves = "post",
    lines = { greet = { "Mind the sawdust." } },
}

lf.groups.define {
    name = "roadside_household",
    kind = "household",
    label = "Roadside household",
    members = {
        {
            identity = { gender = "any" },
            appearance = { outfit = "Farmer" },
            kit = { "Base.Hammer", "Base.Plank", "Base.Nails" },
        },
    },
    firstDay = 2,
    lastDay = 12,
}

lf.npcs.define {
    name = "road_watch",
    modDataKey = "",
    hostileKey = "RoadWatch_AttacksParty",
}

lf.scenarios.define {
    name = "leave_together",
    label = "Leave together",
    description = "A neighbour joins you for the walk out.",
    people = {
        {
            key = "neighbour", how = "drive",
            identity = { gender = "female" },
            appearance = { outfit = "Farmer" },
            kit = { "Base.Bandage" },
        },
    },
}

assert(lf.events.on("game.ready", function()
    lf.quests.set("check_shed", {
        title = "Check the shed",
        text = "There might still be a lantern behind the door.",
        steps = { { text = "Look behind the shed door", done = 3 } },
        canDrop = true,
        quiet = true,
    })
end))
