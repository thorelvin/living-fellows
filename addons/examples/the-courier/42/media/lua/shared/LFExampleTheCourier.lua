-- SPDX-License-Identifier: MIT
-- The Courier. One person and one small story from start to end: bring a
-- stranger in once, talk, keep a notebook entry, swap items exactly once,
-- and send a companion to a place.
local API = require "LivingFellowsAPI"
if not API or not API.supports("1.0") then return end

local lf, reason = API.addon {
    id = "example.courier",
    name = "The Courier",
    version = "1.0.0",
    api = "1.0",
}
if not lf then
    print("[The Courier] " .. tostring(reason))
    return
end

-- Your own name for him. It finds the same person after every load.
local JACK = "jack"

-- A letter that can lie on the ground or be carried. The text between [[ and
-- ]] may run over several lines.
assert(lf.notes.define {
    name = "brother",
    title = "Note for Jack",
    text = [[Jack,

I waited two days. Too many of them on the road south, so I'm going north. I'll keep to the river.

If you get this, come after me. Don't go home first.

Sam]],
})

-- Saved with the world. The stage says where the story is:
-- new, met, promised, ready, checking, found, done or lost.
local story = assert(lf.save.data { stage = "new" })

-- The notebook always shows what the saved story says, so it can be written
-- again after every change. Writing the same entry twice does nothing.
local function note()
    lf.quests.set("delivery", {
        title = "The delivery",
        text = "Jack Wexler was to meet his brother. Nobody showed up.",
        giver = "Jack Wexler",
        at = story.place,
        place = story.placeText,
        steps = {
            { text = "Find a bandage for Jack", done = story.bandaged == true },
            { text = "Check the meeting place", done = story.checked == true },
            { text = "Leave a note for his brother", done = story.stage == "done" },
        },
    })
end

-- He asks to come along only after the player promised to help.
local function canRecruit() return story.stage == "promised" end
assert(lf.people.setCanRecruit(JACK, canRecruit))

-- His death or departure ends the story. Living Fellows remembers both.
local function checkFate()
    local _, fate = lf.people.find(JACK)
    if not fate or story.stage == "done" or story.stage == "lost" then return end
    story.stage = "lost"
    if lf.quests.get("delivery") then lf.quests.finish("delivery", "failed") end
end
for _, event in ipairs({ "person.died", "person.left", "companion.died", "companion.left" }) do
    assert(lf.events.on(event, checkFate))
end

-- Ask for him once. The saved stage stops a second Jack, and only an arrival
-- that Living Fellows reports as failed is asked for again.
local function arrive()
    local player = getPlayer()
    if story.stage ~= "new" or not player then return end
    local request, why = lf.people.spawn {
        key = JACK,
        how = "walk_in",
        recruited = false,
        stayGameHours = 48,
        at = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = math.floor(player:getZ()) },
        identity = { forename = "Jack", surname = "Wexler", gender = "male" },
        health = 70,
        kit = { "Base.Pen" },
        -- A pen counts as a weapon here. Unarmed, he would hold it, and what
        -- someone holds can't be swapped.
        weapon = { type = "Base.KitchenKnife" },
        canRecruit = canRecruit,
    }
    if request then
        story.stage, story.request = "met", request
    else
        print("[The Courier] Jack can't come: " .. tostring(why))
    end
end
assert(lf.events.on("spawn.finished", function(event)
    if event.request == story.request and event.outcome == "failed" then story.stage = "new" end
end))

assert(lf.events.on("game.ready", function()
    checkFate()
    -- A walk lasts for the session. After a reload he can be sent again.
    if story.stage == "checking" then story.stage = "ready" end
    arrive()
end))

local function promise(id)
    local jack = lf.people.get(id)
    if not jack or not jack.x then return false end
    -- He waited here, so this is the meeting place.
    story.place = { x = math.floor(jack.x), y = math.floor(jack.y), z = math.floor(jack.z) }
    local described = lf.places.describe(story.place)
    story.placeText = described and described.text
    story.stage = "promised"
    note()
    return true
end

-- Trust and bond change by a limited amount each day. Try again another day
-- if today's share is used up.
local function thank(id)
    if story.owed and lf.companions.adjust(id, { trust = 5, bond = 3 }) then story.owed = nil end
end

-- The receipt makes the swap safe to repeat: the same receipt never moves
-- the items twice.
local function giveBandage(id)
    local receipt = lf.inventory.exchange(id, {
        receipt = "bandage",
        toPerson = { "Base.Bandage" },
        toPlayer = { "Base.Pen" },
    })
    if not receipt then return false end
    story.stage, story.bandaged, story.owed = "ready", true, true
    thank(id)
    note()
    return true
end

local function hasBandage()
    local player = getPlayer()
    return player ~= nil and player:getInventory():getItemCount("Base.Bandage") > 0
end

-- He walks to the place, looks around for a moment and stays there. Refused
-- while the place is too far away to be loaded, or while he is busy.
-- To change the errand, change the points and what happens on "arrived".
local function checkPlace(id)
    local place = story.place
    story.stage = "checking"
    local walk = lf.companions.moveTo(id, {
        points = { { x = place.x, y = place.y, z = place.z, wait = 4, emote = "shrug" } },
    }, function(result)
        if story.stage ~= "checking" then return end
        if result.outcome == "arrived" then
            if not story.brotherNotePlaced then
                local jack = lf.people.get(id)
                local square = jack and jack.x and getCell():getGridSquare(
                    math.floor(jack.x), math.floor(jack.y), math.floor(jack.z))
                local letter = square and lf.notes.create("brother")
                if letter then
                    story.brotherNotePlaced = true
                    square:AddWorldInventoryItem(letter, 0.5, 0.5, 0)
                end
            end
            story.stage, story.checked = "found", true
            note()
        else
            story.stage = "ready"
        end
    end)
    if not walk then
        story.stage = "ready"
        return false
    end
    return true
end

-- The end of the story. Finish the notebook entry after the last update.
local function writeNote()
    story.stage = "done"
    note()
    lf.quests.finish("delivery")
    return true
end

-- Makes a small test for one stage. Keeps the conversation below easy to read.
local function at(stage) return function() return story.stage == stage end end

-- The whole conversation. Each node is what Jack says and what can be answered.
-- "next" goes to another node and "close" ends it. A choice whose "available"
-- says no isn't shown, so the same start works for the whole story.
assert(lf.dialogue.define {
    name = "delivery",
    start = "talk",
    nodes = {
        talk = {
            text = "I was meant to meet my brother here. He's late. He's never late.",
            choices = {
                { label = "I'll help you look.", next = "promise", available = at("met"), run = promise },
                { label = "Here's a bandage. I'll take the pen.", next = "thanks", run = giveBandage,
                    available = function(id)
                        local jack = lf.people.get(id)
                        return story.stage == "promised" and jack ~= nil and jack.recruited == true and hasBandage()
                    end },
                { label = "Let's check the meeting place.", close = true, available = at("ready"), run = checkPlace },
                { label = "What did you find?", next = "letter", available = at("found") },
                { label = "Maybe later.", close = true },
            },
        },
        promise = {
            text = "Then ask me along and I'll come. I could use a bandage for this arm.",
            choices = { { label = "All right.", close = true } },
        },
        thanks = {
            text = "Keep the pen. I may need you to write something for me.",
            choices = {
                { label = "Let's check the meeting place.", close = true, run = checkPlace },
                { label = "Rest first.", close = true },
            },
        },
        letter = {
            text = "He left a note. He's heading north. Can you write 'I'm alive' on the back?",
            choices = { { label = "I'll write it. We'll leave it here.", close = true, run = writeNote } },
        },
    },
})

-- The choice in Jack's own menu that opens the conversation.
assert(lf.interactions.define {
    name = "delivery",
    label = "Ask Jack about the delivery",
    available = function(id)
        return id == lf.people.find(JACK) and story.stage ~= "checking" and story.stage ~= "done"
    end,
    run = function(id)
        thank(id)
        lf.dialogue.open(id, "delivery")
    end,
})
