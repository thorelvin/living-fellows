-- SPDX-License-Identifier: MIT

-- One of the Strange Folk with a small trade. Lynn waits in a garage, swaps a
-- needle and thread for nails, and can join you afterwards.
-- To make your own: change the id, the identity, the lines and the trade.
local api = require "LivingFellowsAPI"
if not api then return end

-- Sign in first. Print the reason, so a typing mistake is easy to find.
local lf, reason = api.addon {
    id = "example.lynn-repair",
    name = "Lynn's Repair Shop",
    version = "1.0.0",
    api = "1.0",
}
if not lf then
    print("[Lynn's Repair Shop] " .. tostring(reason))
    return
end

-- Living Fellows finds the place, brings Lynn there and saves her. You only
-- describe her. All of this is checked when the game loads.
assert(lf.folk.define {
    name = "lynn",
    identity = {
        forename = "Lynn",
        surname = "Mercer",
        gender = "female",
        personality = "practical",
    },
    appearance = { outfit = "Hobbyist" },
    -- Any room with "garage" in its name will do. "pace" lets her walk about in
    -- it. Use "post" for someone who should stand still.
    where = { roomContains = { "garage" } },
    moves = "pace",
    -- What she carries. The trade below hands over exactly these, so both lists
    -- must match.
    kit = { "Base.Needle", "Base.Thread" },
    -- Each name here is a cue. "greet" is used when you meet. The menu
    -- choices below use the others: say = "shop" picks a line from shop.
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
            -- The story table belongs to this person and is saved. Hide the choice once
            -- the trade is done.
            available = function(story) return story.stage ~= "traded" end,
            run = function(story)
                -- Check again. Something may have changed since the menu opened.
                if story.stage == "traded" then return end
                return {
                    say = "trade",
                    stage = "traded",
                    -- "ask" is what the player gives and "give" is what they get. Living Fellows
                    -- moves both, or neither.
                    ask = { "Base.NailsBox" },
                    give = { "Base.Needle", "Base.Thread" },
                }
            end,
        },
    },
    -- She only joins after the trade. The usual recruiting rules still apply.
    canRecruit = function(story) return story.stage == "traded" end,
})

-- Events use the full name: your add-on ID, a colon, then the name above.
local folkId = "example.lynn-repair:lynn"
-- These events come for every Folk in the game, so check that it is Lynn.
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
