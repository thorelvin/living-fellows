-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
if not API or not API.supports("1.3") then return end
local lf = API.addon { id = "example.field-serum", name = "Field Serum", version = "1.0.0", api = "1.3" }
if not lf then return end

local serumType = "LFExampleFieldSerum.FieldSerum"
local scheduled, retryAfter, scheduledCount = {}, {}, 0
local maxScheduled, retryMs, graceHours = 16, 10000, 0.25
local treatment = assert(lf.voice.define("treatment", { common = {
    "Your legs'll feel like wet sand for a spell. Sit where I can see you.",
} }))

local function worldHour()
    local clock = getGameTime()
    return clock and clock:getWorldAgeHours()
end

local function serum()
    local player = getSpecificPlayer(0)
    if not player or player:isDead() then return end
    local inventory = player:getInventory()
    local item = inventory and inventory:getFirstTypeRecurse(serumType)
    local container = item and item:getContainer()
    if container and container:isInCharacterInventory(player) and container:contains(item) then
        return item, container, inventory, player
    end
end

local function eligible(id)
    if scheduled[id] or scheduledCount >= maxScheduled then return false end
    local person = lf.people.get(id)
    return person ~= nil and person.recruited == true and person.alive == true
        and not person.onTrip and not person.inVehicle and person.health ~= "fine"
end

local function returnDose(item, origin, inventory, player)
    if not origin:contains(item) then origin:AddItem(item) end
    if origin:contains(item) then return end
    if origin ~= inventory and not inventory:contains(item) then inventory:AddItem(item) end
    if inventory:contains(item) then return end
    local square = player:getSquare()
    if square and square:AddWorldInventoryItem(item, 0.5, 0.5, 0) then return end
    print("[Field Serum] The exact dose could not be returned.")
end

local function give(id)
    if not eligible(id) then return false end
    local item, container, inventory, player = serum()
    local hour = worldHour()
    if not item or not hour then return false end
    container:Remove(item)
    if container:contains(item) then return false end

    local called, measured = pcall(lf.companions.adjust, id, { health = 25, needs = { fatigue = 0.2 } })
    if not called or type(measured) ~= "table" then
        returnDose(item, container, inventory, player)
        return false
    end
    if ZombRand(20) == 0 then
        scheduled[id] = hour + 1
        scheduledCount = scheduledCount + 1
    end
    lf.voice.say(id, treatment)
    return true
end

assert(lf.interactions.define {
    name = "give_serum", label = "Give the serum",
    available = function(id) return serum() ~= nil and eligible(id) end,
    run = give,
})

local function forget(id)
    if scheduled[id] == nil then return end
    scheduled[id], retryAfter[id] = nil, nil
    scheduledCount = scheduledCount - 1
end

assert(lf.events.on("companion.left", function(event) forget(event.companion) end))
assert(lf.events.on("companion.died", function(event) forget(event.companion) end))

local function checkDoses()
    if scheduledCount == 0 then return end
    local hour = worldHour()
    if not hour then return end
    local now = getTimestampMs()
    for id, due in pairs(scheduled) do
        if hour > due + graceHours then
            forget(id)
        elseif hour >= due and now >= (retryAfter[id] or 0) then
            retryAfter[id] = now + retryMs
            local person = lf.people.get(id)
            if person and (not person.alive or not person.recruited) then
                forget(id)
            elseif person and not person.inVehicle and not person.onTrip then
                local accepted, reason = lf.companions.zombify(id)
                if accepted or (reason ~= "zombify_unavailable" and reason ~= "companion_unavailable"
                        and reason ~= "companion_not_found") then
                    forget(id)
                end
            end
        end
    end
end

assert(lf.tasks.every { name = "check_doses", intervalMs = 1000, lane = "background", run = checkDoses })
assert(lf.save.section {
    depth = 1, entries = maxScheduled + 1,
    capture = function() return scheduled end,
    restore = function(saved)
        scheduled, retryAfter, scheduledCount = {}, {}, 0
        if type(saved) ~= "table" then return end
        for id, due in pairs(saved) do
            if scheduledCount >= maxScheduled then break end
            if type(id) == "string" and #id <= 96 and id:match("^sc%-")
                and type(due) == "number" and due >= 0 and due < math.huge then
                scheduled[id] = due
                scheduledCount = scheduledCount + 1
            end
        end
    end,
})
