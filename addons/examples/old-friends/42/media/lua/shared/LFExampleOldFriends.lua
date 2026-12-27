-- SPDX-License-Identifier: MIT
-- Old Friends. Three people with a home of their own on the Knox County map.
-- Each appears once per world, defends the home and stays dead if they die.
local API = require "LivingFellowsAPI"
if not API or not API.supports("1.4") then return end

local lf, reason = API.addon {
    id = "example.old-friends",
    name = "Old Friends",
    version = "1.0.0",
    api = "1.4",
}
if not lf then
    print("[Old Friends] " .. tostring(reason))
    return
end

-- A house with two porches at the south-east edge of Muldraugh. He joins
-- anyone who asks.
assert(lf.folk.define {
    name = "lowell",
    identity = {
        forename = "Lowell", surname = "Embry", gender = "male",
        personality = "practical", background = "carpenter",
    },
    skills = { Woodwork = 5, Axe = 3 },
    appearance = { outfit = "ConstructionWorker" },
    where = { at = { x = 11019, y = 9421, z = 0 }, radius = 20 },
    moves = "post",
    lines = { greet = { "Lowell Embry. I built half the porches on this road. Mind the second step." } },
    canRecruit = function() return true end,
})

-- The fire station in Rosewood. She joins after the player brings supplies.
local BANDAGES = 2
assert(lf.folk.define {
    name = "beverly",
    identity = {
        forename = "Beverly", surname = "Kirby", gender = "female",
        personality = "brave", background = "fireofficer",
    },
    appearance = { outfit = "Fireman" },
    where = { at = { x = 8140, y = 11735, z = 0 }, radius = 25 },
    moves = "post",
    lines = {
        greet = { "Kirby, Rosewood Fire. The crew's gone, but the door still locks." },
        thanks = { "That's the first good thing to come through that door in a while. All right. I'd ride with you." },
    },
    menu = {
        {
            name = "supplies",
            label = "Give Beverly two bandages",
            available = function(story)
                local player = getPlayer()
                return story.stage ~= "supplied" and player ~= nil
                    and player:getInventory():getItemCountRecurse("Base.Bandage") >= BANDAGES
            end,
            run = function()
                return { say = "thanks", stage = "supplied", ask = { "Base.Bandage", "Base.Bandage" } }
            end,
        },
    },
    canRecruit = function(story) return story.stage == "supplied" end,
})

-- A lone house at the west edge of West Point. He joins once the player has
-- met Lowell: one Folk's story can depend on another's.
assert(lf.folk.define {
    name = "roy",
    identity = { forename = "Roy", surname = "Mattingly", gender = "male", personality = "caring" },
    appearance = { outfit = "Retiree" },
    where = { at = { x = 11143, y = 6863, z = 0 }, radius = 20 },
    moves = "post",
    lines = { greet = { "Roy Mattingly. You haven't run into a carpenter named Lowell, have you? Down in Muldraugh?" } },
    canRecruit = function()
        local lowell = lf.folk.get("lowell")
        return lowell ~= nil and lowell.met == true
    end,
})
