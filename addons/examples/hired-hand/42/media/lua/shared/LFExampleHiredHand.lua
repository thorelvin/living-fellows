-- SPDX-License-Identifier: MIT
-- Put up a notice and a carpenter walks in, works for three days and leaves. Pay
-- her in canned food and she stays another day. Shows how to bring a person in,
-- wait for them safely, and follow an agreement across saves.
local API = require "LivingFellowsAPI"
if not API or not API.supports("1.0") then return end

-- "key" is your own name for this person. With it you find the same Nora again
-- after any load, whatever ID she has.
local owner, key = "example.hired-hand", "nora_pike"
local lf, reason = API.addon { id = owner, name = "Hired Hand", version = "1.0.0", api = "1.0" }
if not lf then
    print("[LF Hired Hand] " .. tostring(reason))
    return
end

-- Three topics that only this story uses. Nobody says them by chance.
local arrival = assert(lf.voice.define("arrival", { common = {
    "I can give you three days. Show me what needs doing.",
} }))
local payment = assert(lf.voice.define("payment", { common = {
    "One can buys tomorrow. Keep the rest for the road.",
} }))
local departure = assert(lf.voice.define("departure", { common = {
    "That's the last of my three. Leave the step clear if you want me back.",
} }))

local noticeType = "LFExampleHiredHand.HiringNotice"
local cannedFood = { "Base.TinnedBeans", "Base.TinnedSoup", "Base.CannedCarrots2", "Base.CannedCorn", "Base.CannedPeas" }
-- All times are in game hours, so they follow the player's day length.
local waitHours, contractHours, extensionHours = 3, 72, 24
-- The whole agreement. It is empty, waiting (due), asked for (request) or
-- running (id and ends). Everything below reads or changes this.
local contract = {}

-- Saved numbers can be missing or broken. Never trust them blindly.
local function finite(value)
    return type(value) == "number" and value >= 0 and value < math.huge
end

local function gameHour()
    local clock = getGameTime()
    local hour = clock and clock:getWorldAgeHours()
    if finite(hour) then return hour end
end

local function player()
    local character = getSpecificPlayer(0)
    if character and not character:isDead() then return character end
end

-- Remove, then look again. Only a real removal counts as payment.
local function removeOne(item)
    local container = item and item:getContainer()
    if not container or not container:contains(item) then return false end
    container:Remove(item)
    return not container:contains(item)
end

local function near(character, location, radius)
    return character and location and location.x and location.y and location.z == character:getZ()
        and (location.x - character:getX())^2 + (location.y - character:getY())^2 <= radius^2
end

-- Is this really our Nora, alive and still with us? IDs alone aren't enough.
local function worker(id)
    if id == nil or id ~= lf.people.find(key) then return nil end
    local person = lf.people.get(id)
    if person and person.id == id and person.source == owner and person.key == key
        and person.alive and person.recruited then return person end
end

-- Used twice: to show the choice and again when it is clicked. The player may
-- have walked away or eaten the food between the two.
local function canPay(id)
    local now = gameHour()
    if id ~= contract.id or not now or not contract.ends or contract.ends <= now
        or contract.departing or not lf.isActive() then return nil end
    local character = player()
    if not near(character, worker(id), 6) then return nil end
    local inventory = character:getInventory()
    for _, kind in ipairs(cannedFood) do
        local item = inventory:getFirstTypeRecurse(kind)
        if item and item:getFullType() == kind then return item end
    end
end

-- The choice only shows for Nora, close by, while you carry a listed can.
assert(lf.interactions.define {
    name = "pay_another_day",
    label = "Pay another day",
    available = function(id) return canPay(id) ~= nil end,
    run = function(id)
        local item = canPay(id)
        -- Take the payment first, then give the extra day.
        if item and removeOne(item) then
            contract.ends = contract.ends + extensionHours
            lf.voice.say(id, payment)
        end
    end,
})

-- Three places can find out that she arrived. The first one starts the contract
-- and the others find it done.
local function completeArrival(id, now)
    if not contract.id and now then
        local person = worker(id)
        if person then
            contract = { id = id, ends = now + contractHours }
        end
    end
end

-- Spawning takes time. This event gives the answer. It can also be missed, for
-- example by a load in between, so update() below asks again.
assert(lf.events.on("spawn.finished", function(event)
    if event.source ~= owner or event.key ~= key or event.request ~= contract.request then return end
    if event.outcome == "spawned" then
        completeArrival(event.id, gameHour())
    end
end))

local function clearFor(id)
    if id == contract.id then contract = {} end
end

-- If she leaves or dies, the agreement is over and a new notice can go up.
assert(lf.events.on("companion.left", function(event) clearFor(event.companion) end))
assert(lf.events.on("companion.died", function(event) clearFor(event.companion) end))

-- Runs every ten seconds and moves the agreement one step at a time.
local function update()
    local now = gameHour()
    if not now or not lf.isActive() then return end
    local expected, fate = lf.people.find(key)
    if contract.id then
        -- find gives nothing but a fate when the person is gone for good.
        if not expected and fate then contract = {}; return end
        if contract.departing then return end
        if contract.ends <= now then
            local id = contract.id
            -- say can be refused when she is busy. Then it is tried on the next round.
            if not contract.farewell then contract.farewell = lf.voice.say(id, departure) == true end
            contract.departing = lf.companions.sendAway(id, "End of contract") == true
        elseif not contract.greeted and near(player(), worker(contract.id), 6) then
            contract.greeted = lf.voice.say(contract.id, arrival) == true
        end
        return
    end
    if expected and worker(expected) then
        completeArrival(expected, now)
        return
    end
    if contract.request then
        -- The safety net for a missed event: ask how the request went.
        local state, id = lf.people.spawnStatus(contract.request)
        if state == "spawned" then
            completeArrival(id, now)
        elseif state == "failed" and not expected then
            -- It failed for certain. Try again in an hour.
            contract.request, contract.due = nil, now + 1
        end
        return
    end
    -- Wait for the hour, and for a player near the place where the notice went up.
    if expected or not contract.due or now < contract.due or not near(player(), contract.at, 30) then return end
    -- "walk_in" lets her come on foot from out of sight.
    local request = lf.people.spawn {
        key = key,
        how = "walk_in",
        recruited = true,
        at = contract.at,
        identity = { gender = "female", forename = "Nora", surname = "Pike",
            background = "carpenter", personality = "practical" },
        weapon = { type = "Base.Hammer" },
    }
    -- Keep the request number. Without it a load could bring two Noras.
    if request then contract.request = request else contract.due = now + 1 end
end

-- One notice at a time.
local function canPost()
    return lf.isActive() and not contract.due and not contract.id and not contract.request and not lf.people.find(key)
end

local function post(item)
    local character, now = player(), gameHour()
    if not character or not now or not canPost() or item:getFullType() ~= noticeType
        or not character:getInventory():containsRecursive(item) or not removeOne(item) then return end
    contract = { due = now + waitHours, at = { x = character:getX(), y = character:getY(), z = character:getZ() } }
end

Events.OnFillInventoryObjectContextMenu.Add(function(playerIndex, context, items)
    -- Only the first local player can hire.
    if playerIndex ~= 0 or not canPost() then return end
    local character = player()
    if not character then return end
    local inventory = character:getInventory()
    for _, entry in ipairs(items) do
        local item = entry
        -- The game sends either an item or a stack of items. Handle both.
        if type(entry) == "table" and type(entry.items) == "table" then item = entry.items[1] end
        if item and item:getFullType() == noticeType and inventory:containsRecursive(item) then
            context:addOption("Post hiring notice", item, post)
            return
        end
    end
end)

assert(lf.tasks.every { name = "contract", intervalMs = 10000, lane = "background", run = update })

-- Plain values only. The position is a table inside the table, so depth is 2.
assert(lf.save.section {
    depth = 2,
    entries = 12,
    capture = function() return contract end,
    restore = function(data)
        contract = {}
        if type(data) ~= "table" then return end
        -- Rebuild the agreement field by field. Anything odd is left out.
        if type(data.id) == "string" and finite(data.ends) then
            contract = { id = data.id, ends = data.ends, greeted = data.greeted == true,
                farewell = data.farewell == true, departing = data.departing == true }
        elseif finite(data.due) and type(data.at) == "table" and finite(data.at.x) and finite(data.at.y)
            and finite(data.at.z) and data.at.z % 1 == 0 then
            contract = { due = data.due, at = { x = data.at.x, y = data.at.y, z = data.at.z } }
            if finite(data.request) and data.request >= 1 and data.request % 1 == 0 then contract.request = data.request end
        end
    end,
})
