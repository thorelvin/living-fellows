-- SPDX-License-Identifier: MIT
-- Save this as 42/media/lua/shared/YourNameWalt.lua in your add-on.
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.walt", name = "Walt by the Window", version = "1.0", api = "1.0",
}
if not lf then return print("[Walt] " .. tostring(reason)) end

-- The stage is saved for you: unmet, asked, then friend.
local ok, why, field = lf.folk.define {
    name = "walt",
    identity = { forename = "Walt", surname = "Dempsey", gender = "male", personality = "cautious" },
    appearance = { outfit = "Generic01" },
    -- He can turn up in any bedroom. "post" means he stays where he is.
    where = { rooms = { "bedroom" } }, moves = "post",
    kit = { "Base.Pencil" },
    -- "greet" is said when you meet. The other names are yours.
    lines = {
        greet = { "Keep your voice down. The street carries." },
        why = { "My brother said he'd come by. That was nine days ago. You wouldn't have something to eat?" },
        thanks = { "Peaches. He always hated peaches. Here, take my pencil. I've nobody left to write to." },
    },
    -- A choice is shown while available answers true.
    menu = {
        {
            name = "why", label = "Ask who he's waiting for",
            available = function(story) return story.stage == "unmet" end,
            run = function() return { say = "why", stage = "asked" } end,
        },
        {
            name = "food", label = "Give him canned peaches",
            available = function(story) return story.stage == "asked" end,
            -- Nothing is said or saved unless both items really change hands.
            run = function()
                return { say = "thanks", stage = "friend",
                    ask = { "Base.CannedPeaches" }, give = { "Base.Pencil" } }
            end,
        },
    },
    -- He only considers joining you after that.
    canRecruit = function(story) return story.stage == "friend" end,
}
if not ok then print("[Walt] " .. why .. " " .. tostring(field)) end
