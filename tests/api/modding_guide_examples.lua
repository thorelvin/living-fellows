-- SPDX-License-Identifier: MIT
-- The chapter files run one at a time in the guide scenario fixture.
local examples = {}

function examples.visitor()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.wade", name = "A Roadside Visitor", version = "1.0", api = "1.0",
}
if not lf then return print("[Visitor] " .. tostring(reason)) end

local saved = assert(lf.save.data({}))
assert(lf.events.on("game.ready", function()
    -- fate says how it ended if he is gone for good. Don't ask for a second Wade.
    local id, fate = lf.people.find("wade")
    if fate or (id and lf.people.get(id)) then
        print("[Visitor] " .. (fate or id))
        return
    end
    -- Already asked for. Look how it went instead of asking again.
    if saved.request then
        local status, detail = lf.people.spawnStatus(saved.request)
        print("[Visitor] " .. status .. (detail and " " .. detail or ""))
        return
    end
    local player = getSpecificPlayer(0)
    if not player then return end

    -- "wade" is your own name for him. recruited = false makes him a visitor.
    local request, why = lf.people.spawn {
        key = "wade", how = "walk_in", recruited = false, stayGameHours = 48,
        at = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = player:getZ() },
        identity = { gender = "male", forename = "Wade", surname = "Ellis" },
    }
    if not request then return print("[Visitor] " .. why) end
    -- Without this, a load at the wrong moment brings two of him.
    saved.request = request
end))
assert(lf.events.on("spawn.finished", function(event)
    if event.key == "wade" then print("[Visitor] " .. tostring(event.id or event.reason)) end
end))
end

function examples.story()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.ellen", name = "The Long Way Home", version = "1.0", api = "1.0",
}
if not lf then return print("[Ellen] " .. tostring(reason)) end

-- new, met, going, gone, staying or lost
local story = assert(lf.save.data({ stage = "new" }))
local ready = false

-- One page for each stage. The notebook always follows the saved stage.
local pages = {
    met = "Ellen is on her way to me. I should hear what she wants.",
    going = "I told Ellen to go and find her sister.",
    gone = "Ellen left to find her sister. I hope she makes it.",
    staying = "Ellen is staying. I can invite her to join me.",
    lost = "Ellen is gone. I won't hear from her again.",
}
local endings = { gone = "done", staying = "done", lost = "failed" }

local function writeNotebook()
    local entry = lf.quests.get("ellen")
    if not pages[story.stage] or (entry and entry.state ~= "open") then return end
    lf.quests.set("ellen", {
        title = "The long way home", text = pages[story.stage], giver = "Ellen Marsh",
    })
    if endings[story.stage] then lf.quests.finish("ellen", endings[story.stage]) end
end

-- She says yes only when she has decided to stay.
local function mayJoin() return story.stage == "staying" end
assert(lf.people.setCanRecruit("ellen", mayJoin))

-- Asks for her. update() sees when she is here.
local function askHerIn()
    local player = getSpecificPlayer(0)
    if not player then return end
    local request, why = lf.people.spawn {
        key = "ellen", how = "walk_in", recruited = false, stayGameHours = 48,
        at = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = math.floor(player:getZ()) },
        identity = { gender = "female", forename = "Ellen", surname = "Marsh" },
        canRecruit = mayJoin,
    }
    if not request then print("[Ellen] " .. why) end
end

-- Read what is true now, then move the story on. This is safe to repeat.
local function update()
    if not ready then return end
    local id, fate = lf.people.find("ellen")
    if story.stage == "new" then
        if fate or (id and lf.people.get(id)) then
            story.stage = "met"
        elseif not id then
            askHerIn()
        end
    end
    if fate and (story.stage == "met" or story.stage == "going") then
        story.stage = story.stage == "going" and fate == "left" and "gone" or "lost"
    elseif id and story.stage == "going" then
        lf.people.leave(id)
    end
    writeNotebook()
end
-- Every half minute, and also when something happens. A missed event is no
-- trouble, because the next round finds it.
assert(lf.tasks.every { name = "story", intervalMs = 30000, lane = "background", run = update })
for _, name in ipairs({ "dialogue.closed", "person.left", "person.died" }) do
    assert(lf.events.on(name, update))
end
assert(lf.events.on("spawn.finished", function(event)
    if event.outcome == "spawned" then update() end
end))
assert(lf.events.on("game.ready", function()
    ready = true
    update()
end))

-- Makes the function for a choice: remember it and write it down.
local function decide(stage)
    return function()
        story.stage = stage
        writeNotebook()
        return true
    end
end

assert(lf.dialogue.define {
    name = "sister", start = "ask",
    topic = {
        label = "Ask where she's going", under = "get_to_know",
        available = function(id) return story.stage == "met" and id == lf.people.find("ellen") end,
    },
    nodes = {
        ask = {
            text = "My sister's two towns over. Would you go, if it was you?",
            choices = {
                { label = "Go. She'll be waiting.", next = "going", run = decide("going") },
                { label = "It's too far. Stay here.", next = "staying", run = decide("staying") },
                { label = "Let me think about it.", close = true },
            },
        },
        going = {
            text = "Then I'd better start while it's light.",
            choices = { { label = "Take care, Ellen.", close = true } },
        },
        staying = {
            text = "All right. Ask me along and I'll come.",
            choices = { { label = "I will.", close = true } },
        },
    },
})
end

function examples.conversation()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.creek", name = "The Creek Road", version = "1.0", api = "1.0",
}
if not lf then return print("[Creek] " .. tostring(reason)) end

-- Saved, so the rest of your story can ask for it later.
local saved = assert(lf.save.data({ asked = false }))
local ok, why = lf.dialogue.define {
    name = "creek", start = "road",
    -- Puts the question in the ordinary talk menu.
    topic = { label = "Ask about the creek", under = "get_to_know" },
    nodes = {
        -- One node is one line from them and your answers to it.
        road = {
            text = "The creek washed out the road.",
            choices = {
                -- run happens on the click. Return true to go on to "next".
                { label = "Is there another way?", next = "bridge", run = function()
                    saved.asked = true
                    return true
                end },
                { label = "I'll stay here.", close = true },
            },
        },
        bridge = {
            text = "Try the footbridge by the mill.",
            choices = { { label = "Thanks.", close = true } },
        },
    },
}
if not ok then print("[Creek] " .. why) end
end

function examples.scene()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.gate", name = "The Open Gate", version = "1.0", api = "1.0",
}
if not lf then return print("[Gate] " .. tostring(reason)) end

-- nextBeat remembers which line comes next, in case the scene is cut short.
local saved = assert(lf.save.data({ nextBeat = 1, done = false }))
local beats = {
    { who = "first", say = "The back gate is open." },
    { who = "second", say = "I'll shut it before dark." },
}
-- A scene doesn't survive a load, so this isn't saved.
local running
assert(lf.events.on("game.ready", function() running = nil end))

local ok, why = lf.interactions.define {
    name = "gate", label = "Ask about the gate",
    available = function() return not saved.done and not running end,
    run = function(id)
        -- Find a second person for the talk.
        local other
        for _, candidate in ipairs(lf.companions.list()) do
            if candidate ~= id then
                other = candidate
                break
            end
        end
        if not other then
            print("[Gate] Bring two companions.")
            return
        end
        -- The names in "people" are the ones the lines use as "who".
        local handle, refusal = lf.people.playScene({
            people = { first = id, second = other }, beats = beats, from = saved.nextBeat,
        }, function(result)
            -- Called once at the end, whether they finished or not.
            running = nil
            saved.nextBeat = result.beat + 1
            saved.done = saved.nextBeat > #beats
            if result.reason then print("[Gate] " .. result.reason) end
        end)
        if not handle then
            print("[Gate] " .. refusal)
            return
        end
        running = handle
    end,
}
if not ok then print("[Gate] " .. why) end
end

function examples.escort()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.escort-nora", name = "Walk Nora Home", version = "1.0", api = "1.0",
}
if not lf then return print("[Escort] " .. tostring(reason)) end

local saved = assert(lf.save.data({ requested = false }))
-- Change this to a place on your own map.
local home = { x = 10620, y = 9800, z = 0 }
assert(lf.events.on("game.ready", function()
    -- The walk may have ended while the game was closed. Ask how it went.
    if saved.escort and not saved.ending then
        local outcome = lf.people.escortStatus(saved.escort)
        if outcome and outcome ~= "pending" then saved.ending = outcome end
    end
    if saved.requested then return end
    local player = getSpecificPlayer(0)
    if not player then return end
    local request, why = lf.people.spawn {
        key = "nora", how = "walk_in", recruited = false, stayGameHours = 48,
        at = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = player:getZ() },
        identity = { gender = "female", forename = "Nora", surname = "Finch" },
    }
    if not request then return print("[Escort] " .. why) end
    -- Ask for her only once in this world.
    saved.requested = true
end))

local ok, why = lf.interactions.define {
    name = "walk_home", label = "Walk Nora home",
    -- Only on Nora, and only before the walk.
    available = function(id) return not saved.escort and id == lf.people.find("nora") end,
    run = function(id)
        if saved.escort then return end
        -- She follows you. Lead her there. radius is how close to home counts.
        local handle, refusal = lf.people.escort(id, { at = home, radius = 4, hours = 4 })
        if not handle then
            print("[Escort] " .. refusal)
            return
        end
        saved.escort = handle
    end,
}
if not ok then print("[Escort] " .. why) end

assert(lf.events.on("escort.finished", function(event)
    -- Every walk sends this event. Act on your own, and only once.
    if event.handle ~= saved.escort or saved.ending then return end
    saved.ending = event.outcome
    local line = event.outcome == "arrived"
        and "Nora made it home." or "Nora didn't make it home."
    local shown, refusal = lf.player.think(line)
    if not shown then print("[Escort] " .. refusal) end
end))
end

function examples.place()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.pump", name = "The Water Pump", version = "1.0", api = "1.0",
}
if not lf then return print("[Pump] " .. tostring(reason)) end

local saved = assert(lf.save.data({ visited = false }))
-- Change this to a place on your own map.
local area = { x = 10620, y = 9800, z = 0, radius = 5 }

local function watch()
    local handle, why
    -- Called when the player comes inside the area.
    handle, why = lf.places.watch(area, function()
        if saved.visited then return end
        saved.visited = true
        local shown, refusal = lf.player.think("There's the pump.")
        if not shown then print("[Pump] " .. refusal) end
        -- Said once, so the watch isn't needed any more.
        lf.places.unwatch(handle)
    end)
    if not handle then print("[Pump] " .. why) end
end

assert(lf.events.on("game.ready", function()
    if saved.visited then return end
    -- Ask for fewer zombies there first. It may fail, and the story goes on.
    local handle, why = lf.places.clear(area, function(result)
        if result.outcome ~= "cleared" then print("[Pump] " .. result.outcome) end
        watch()
    end)
    if not handle then
        print("[Pump] " .. why)
        watch()
    end
end))
end

function examples.trade()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.bandage-trade", name = "A Bandage for a Pen", version = "1.0", api = "1.0",
}
if not lf then return print("[Trade] " .. tostring(reason)) end

-- The receipt names this one trade. Save the whole request and use the same one
-- every time. Then a second try can't move the items twice.
local saved = assert(lf.save.data({
    count = 0,
    request = { receipt = "bandage_for_pen", toPerson = { "Base.Bandage" }, toPlayer = { "Base.Pen" } },
}))

-- The only place that counts. It asks for the receipt, not for the click.
local function countTrade()
    if saved.count > 0 or lf.inventory.status(saved.request.receipt) ~= "committed" then return end
    saved.count = saved.count + 1
    print("[Trade] Count: " .. saved.count)
end

assert(lf.events.on("game.ready", countTrade))
assert(lf.events.on("inventory.transferred", countTrade))
local ok, why = lf.interactions.define {
    name = "swap", label = "Trade a bandage for a pen",
    available = function(id)
        return saved.count == 0 and (not saved.partner or saved.partner == id)
            and lf.companions.get(id) ~= nil
    end,
    run = function(id)
        countTrade()
        if saved.count > 0 then return end
        local receipt, refusal = lf.inventory.exchange(id, saved.request)
        -- This trade now belongs to this person.
        if receipt or refusal == "pending" then saved.partner = id end
        if not receipt then
            print("[Trade] " .. refusal)
            return
        end
    end,
}
if not ok then print("[Trade] " .. why) end
end

function examples.job()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.corner", name = "Check the Corner", version = "1.0", api = "1.0",
}
if not lf then return print("[Corner] " .. tostring(reason)) end

-- affinity says who likes the job. The two times are in milliseconds.
local ok, why = lf.jobs.define {
    name = "corner", label = "Check the corner", affinity = { generalist = 5 },
    outdoor = true, limit = 1, intervalMs = 120000, retryMs = 120000,
    -- Return the steps, or nothing when there is nothing to do right now.
    plan = function(camp)
        if not camp.active or not camp.outdoorWorkAllowed then return end
        for _, area in ipairs(camp.areas) do
            if area.z == 0 then
                return { target = { camp = camp.id }, steps = {
                    { "move_to", x = area.x1 + 0.5, y = area.y1 + 0.5, z = area.z },
                } }
            end
        end
    end,
    finish = function(_, outcome)
        if outcome == "completed" then print("[Corner] Checked.") end
    end,
}
if not ok then print("[Corner] " .. why) end
end

function examples.rounds()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.fence-check", name = "Fence Check", version = "1.0", api = "1.0",
}
if not lf then return print("[Fence] " .. tostring(reason)) end

local ROUNDS = 5
-- Saved with the world. The numbers here are only for a new world.
local saved = assert(lf.save.data({ done = 0 }))

local ok, why = lf.jobs.define {
    name = "fence", label = "Check the fence", affinity = { guard = 9, generalist = 3 },
    outdoor = true, limit = 1, intervalMs = 120000, retryMs = 120000,
    plan = function(camp)
        -- After the last round there is nothing left to plan.
        if saved.done >= ROUNDS or not camp.active or not camp.outdoorWorkAllowed then return end
        for _, area in ipairs(camp.areas) do
            if area.z == 0 then
                -- A different corner each round, so the saved number matters.
                local east = saved.done % 2 == 1
                return { target = { camp = camp.id }, steps = {
                    { "move_to", x = (east and area.x2 or area.x1) + 0.5, y = area.y1 + 0.5, z = area.z },
                    { "pose", "look_around", 3000 },
                } }
            end
        end
    end,
    finish = function(_, outcome)
        -- Called off or failed: the round wasn't walked, so it doesn't count.
        if outcome ~= "completed" then return end
        saved.done = saved.done + 1
        print("[Fence] Round " .. saved.done .. " of " .. ROUNDS .. ".")
    end,
}
if not ok then print("[Fence] " .. why) end
end

function examples.downtime()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.whittle", name = "Camp Whittling", version = "1.0", api = "1.0",
}
if not lf then return print("[Whittling] " .. tostring(reason)) end

-- A pastime: eight seconds, in a seat, at most every fifteen minutes.
local ok, why = lf.downtime.define {
    name = "whittle",
    label = "Whittling",
    family = "habits",
    place = "seat",
    pose = "work_hands",
    durationMs = 8000,
    cooldownMs = 900000,
    -- Return true when it fits. Nothing means not now.
    candidate = function(_, camp)
        if camp.active then return true end
    end,
    finish = function(_, outcome)
        if outcome == "completed" then
            print("[Whittling] Finished.")
        end
    end,
}
if not ok then print("[Whittling] " .. why) end
end

function examples.household()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.price-house", name = "The Price Household", version = "1.0", api = "1.0",
}
if not lf then return print("[House] " .. tostring(reason)) end

local draft = {
    name = "price_house",
    label = "Price household",
    kind = "household",
    -- Where they live. Change it to a place on your own map.
    where = { at = { x = 10620, y = 9800, z = 0 }, radius = 20 },
    members = {
        { identity = { forename = "June", surname = "Price", gender = "female" } },
        { identity = { forename = "Cal", surname = "Price", gender = "male" } },
    },
    -- The days between which they may first turn up.
    firstDay = 1, lastDay = 12,
}
-- Checks the draft and names the field that is wrong. Handy while you write.
local ok, why, path = lf.definitions.validate("groups", draft)
if not ok then return print("[House] " .. why .. " at " .. tostring(path)) end
local queued, problem = lf.groups.define(draft)
if not queued then return print("[House] " .. problem) end

assert(lf.events.on("game.ready", function()
    -- Look after the load: was the group accepted, and where does it stand?
    local row = lf.definitions.get("groups", draft.name)
    if not row or row.state ~= "ready" then
        print("[House] " .. tostring(row and (row.reason or row.state)))
        return
    end
    local group, refusal = lf.groups.get(draft.name)
    if not group then
        print("[House] " .. refusal)
        return
    end
    print("[House] " .. group.state)
    if group.state == "waiting" and group.waitingReason then
        print("[House] " .. group.waitingReason)
    end
end))
end

function examples.notebook()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.shed-note", name = "Find the Shed", version = "1.0", api = "1.0",
}
if not lf then return print("[Shed] " .. tostring(reason)) end

local saved = assert(lf.save.data({ stage = 1 }))
-- The places, in order. Change them to your own map. Each has one hint.
local stops = {
    { x = 10620, y = 9800, z = 0, radius = 3 },
    { x = 10630, y = 9800, z = 0, radius = 3 },
}
local hints = { "Look for the fence.", "Follow the fence to the shed." }

local function update()
    local entry = lf.quests.get("shed")
    -- Done, or dropped by the player. Leave it closed.
    if entry and entry.state ~= "open" then return end
    local ok, why
    if saved.stage == 3 then
        ok, why = lf.quests.finish("shed", "done")
    else
        local point = stops[saved.stage]
        ok, why = lf.quests.set("shed", {
            title = "Find the shed", text = hints[saved.stage], canDrop = true,
            at = { x = point.x, y = point.y, z = point.z },
        })
    end
    if not ok then
        print("[Shed] " .. why)
        return
    end
    local stop = stops[saved.stage]
    if not stop then return end

    local handle
    -- Watch only the next stop. Arriving there moves the quest on.
    handle, why = lf.places.watch(stop, function()
        local current = lf.quests.get("shed")
        lf.places.unwatch(handle)
        if not current or current.state ~= "open" then return end
        saved.stage = saved.stage + 1
        update()
    end)
    if not handle then print("[Shed] " .. why) end
end
assert(lf.events.on("game.ready", update))
end

function examples.mark()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.pen-watch", name = "Leave the Pen Alone", version = "1.0", api = "1.0",
}
if not lf then return print("[Pen] " .. tostring(reason)) end

-- Your own name for the mark, so no other mod uses the same.
local key = "YourName_PenWatch"
-- "ignore": companions leave zombies with this mark alone.
local ok, why = lf.targets.define { name = "pen", modDataKey = key, rule = "ignore" }
if not ok then
    print("[Pen] " .. why)
    return
end

local at = { x = 10620, y = 9800, z = 0 }
assert(lf.events.on("game.ready", function()
    -- Was the rule accepted? If not, the reason is printed.
    local definition = lf.definitions.get("targets", "pen")
    if not definition or definition.state ~= "ready" then
        print("[Pen] " .. tostring(definition and definition.reason))
        return
    end
    local cell = getCell()
    local square = cell and cell:getGridSquare(at.x, at.y, at.z)
    if not square then
        print("[Pen] The square isn't loaded.")
        return
    end

    local objects = square:getMovingObjects()
    for index = 0, math.min(objects:size(), 16) - 1 do
        local body = objects:get(index)
        if instanceof(body, "IsoZombie") and not body:isDead() then
            -- This puts the mark on. Set it to nil to take it off.
            body:getModData()[key] = true
            return
        end
    end
    print("[Pen] No living zombie on the square.")
end))
end

function examples.recovery()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.mabel", name = "Wait for Mabel", version = "1.0", api = "1.0",
}
if not lf then return print("[Mabel] " .. tostring(reason)) end

local saved = assert(lf.save.data({ stage = "waiting" }))

-- Looks at what is true now and sets the stage from that. It can be called at
-- any time and as often as you like.
local function recover()
    local id, fate = lf.people.find("mabel")
    if not id and not fate and not saved.request then
        local player = getSpecificPlayer(0)
        if not player then return end
        local request, why = lf.people.spawn {
            key = "mabel", how = "walk_in", recruited = false, stayGameHours = 24,
            at = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = player:getZ() },
            identity = { gender = "female", forename = "Mabel", surname = "Dunn" },
        }
        if not request then return print("[Mabel] " .. why) end
        saved.request = request
    end

    -- Two failures mean "don't know" and don't count as an answer.
    local status, detail
    if saved.request then status, detail = lf.people.spawnStatus(saved.request) end
    if fate then
        saved.stage = "gone"
    elseif status == "spawned" or (id and lf.people.get(id)) then
        saved.stage = "here"
    elseif status == "failed" and detail ~= "spawn_not_found" and detail ~= "api_unavailable" then
        saved.stage = "gone"
    end

    -- Write the notebook last, from the stage.
    local entry = lf.quests.get("mabel")
    if entry and entry.state ~= "open" then return end
    local text = {
        waiting = "Wait by the road.", here = "Mabel is here. Go meet her.",
        gone = "Mabel won't be coming.",
    }
    local ok, why = lf.quests.set("mabel", {
        title = "Wait for Mabel", text = text[saved.stage], canDrop = true,
    })
    if not ok then print("[Mabel] " .. why) end
end

-- The events don't change anything themselves. They only say: look again.
local function onMabel(event)
    if event.key == "mabel" then recover() end
end

assert(lf.events.on("game.ready", recover))
assert(lf.events.on("spawn.finished", onMabel))
assert(lf.events.on("person.left", onMabel))
assert(lf.events.on("person.died", onMabel))
end

function examples.note()
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.porch-letter", name = "The Porch Letter", version = "1.0", api = "1.0",
}
if not lf then return print("[Porch Letter] " .. tostring(reason)) end
local saved = assert(lf.save.data({ delivered = false }))
-- The text belongs to the add-on. The letter in the game only points to it.
local ok, why = lf.notes.define {
    name = "porch_letter",
    title = "Under the porch",
    text = "Jean,\n\nThe spare key is under the blue flowerpot.\n\nRuth",
    item = "Base.LetterHandwritten",
}
if not ok then return print("[Porch Letter] " .. tostring(why)) end

-- After a load the event is over, but readAt still knows.
local function rememberReading()
    local hour = lf.notes.readAt("porch_letter")
    if hour then saved.readHour = hour end
end

assert(lf.events.on("note.read", rememberReading))
assert(lf.events.on("game.ready", function()
    rememberReading()
    if saved.delivered then return end
    local player = getSpecificPlayer(0)
    local note = player and lf.notes.create("porch_letter")
    -- Mark it as delivered only when the letter really is in the bag.
    if note and player:getInventory():AddItem(note) then saved.delivered = true end
end))
end

function examples.prepare_place()
local API = require "LivingFellowsAPI"
if not API then return end
local lf = assert(API.addon {
    id = "yourname.kitchen-letter", name = "The Kitchen Letter", version = "1.0", api = "1.0",
})

assert(lf.notes.define {
    name = "letter",
    title = "For Jo",
    text = "Jo,\n\nI left before dawn. Try the bridge.\n\nLee",
})

local saved = assert(lf.save.data({ found = false }))
local function recordDiscovery()
    saved.found = true
end

-- Two ways to learn that it was found: this event, or the look after a load.
assert(lf.events.on("place.found", function(event)
    if event.name == "kitchen_letter" then recordDiscovery() end
end))

assert(lf.events.on("game.ready", function()
    local status = lf.places.prepareStatus("kitchen_letter")
    if status == "found" then recordDiscovery() end
    -- Already prepared, or on its way. Only a failure is tried again.
    if status and status ~= "failed" then return end

    -- Any house with a kitchen, not too close and not too far.
    local house, reason = lf.places.find {
        kind = "house", rooms = { "kitchen" }, minDistance = 30, maxDistance = 150,
    }
    if not house then return print("[Kitchen Letter] " .. reason) end
    local ok, refused = lf.places.prepare {
        name = "kitchen_letter", place = house.id, things = { { note = "letter", room = "kitchen" } },
    }
    if not ok then print("[Kitchen Letter] " .. refused) end
end))
end

function examples.manual_family()
local API = require "LivingFellowsAPI"
if not API then return end
local lf = assert(API.addon {
    id = "yourname.manual-family", name = "A Home for the Prices", version = "1.0", api = "1.0",
})

assert(lf.groups.define {
    -- "manual" means they wait until you give them a home.
    name = "family", kind = "household", spawn = "manual",
    members = { { identity = { forename = "June", surname = "Price", gender = "female" } } },
})

assert(lf.events.on("game.ready", function()
    local group = lf.groups.get("family")
    -- They have a home already, or had one. Leave it.
    if not group or group.state ~= "waiting" or group.home then return end
    -- Pick the house in this world, so that no fixed address is needed.
    local house, reason = lf.places.find {
        kind = "house", rooms = { "bedroom" }, minDistance = 30, maxDistance = 150,
    }
    if not house then return print("[Prices] " .. reason) end
    local ok, refused = lf.groups.place("family", house.id)
    if not ok then print("[Prices] " .. refused) end
end))
end

LFGuideExamples = examples
