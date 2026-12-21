-- SPDX-License-Identifier: MIT

local api = require "LivingFellowsAPI"
if not api then return end

local lf, reason = api.addon {
    id = "example.lynn-repair",
    name = "Lynn's Repair Shop",
    version = "1.0.0",
    api = "1.2",
}
if not lf then
    print("[Lynn's Repair Shop] " .. tostring(reason))
    return
end

assert(lf.folk.define {
    name = "lynn",
    identity = {
        forename = "Lynn",
        surname = "Mercer",
        gender = "female",
        personality = "practical",
    },
    appearance = { outfit = "Hobbyist" },
    where = { roomContains = { "garage" } },
    moves = "pace",
    kit = { "Base.Needle", "Base.Thread" },
    lines = {
        greet = { "Mind the door. I fixed the hinge, but the wood around it's going soft." },
        shop = { "Used to mend seats for folks headed up to Louisville. Now I mend whatever's still worth keeping." },
        trade = { "Those'll hold my door another week. Needle and thread are yours." },
    },
    menu = {
        {
            name = "ask_shop",
            label = "Ask about the shop",
            run = function() return { say = "shop" } end,
        },
        {
            name = "trade",
            label = "Swap a box of nails",
            available = function(story) return story.stage ~= "traded" end,
            run = function(story)
                if story.stage == "traded" then return end
                return {
                    say = "trade",
                    stage = "traded",
                    ask = { "Base.NailsBox" },
                    give = { "Base.Needle", "Base.Thread" },
                }
            end,
        },
    },
    canRecruit = function(story) return story.stage == "traded" end,
})

local folkId = "example.lynn-repair:lynn"
assert(lf.events.on("folk.met", function(event)
    if event.folk == folkId then
        print("[Lynn's Repair Shop] met " .. event.folk)
    end
end))
assert(lf.events.on("folk.recruited", function(event)
    if event.folk == folkId then
        print("[Lynn's Repair Shop] recruited " .. event.companion)
    end
end))
