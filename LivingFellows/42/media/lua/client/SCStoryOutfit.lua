-- SPDX-License-Identifier: MIT
-- A single, optional change for the local player after a new story site
-- commits. Nothing here changes a character descriptor or clears an inventory.
local SC = LivingFellows
local Outfit = {}
SC.StoryOutfit = Outfit

-- Use ordinary clothing slots only. In particular, worn bags, wound
-- visuals, weapon attachments and equipment with contents are not outfits.
local slots = {
    shirt = true, shortsleeveshirt = true, tshirt = true, tanktop = true,
    pants = true, pants_skinny = true, shortpants = true, shortsshort = true,
    shoes = true, socks = true, skirt = true, longskirt = true,
    dress = true, longdress = true, jacket = true, sweater = true,
}

local function allowed(location)
    return location and slots[string.lower(tostring(location)):gsub("^base:", "")] == true
end

-- Bind against the installed scripts without creating any items.
function Outfit.invalidItem(clothes)
    local manager = getScriptManager()
    local seen = {}
    for i, kind in ipairs(clothes) do
        local script = manager and manager:FindItem(kind)
        local location = script and script:getBodyLocation()
        if not allowed(location) or script:getFullName() ~= kind or seen[location] then return i end
        seen[location] = true
    end
end

local function owned(root, item)
    return item:getContainer() == root and root:contains(item) == true
end

local function equipped(player, row)
    return player:getWornItem(row.location) == row.item or player:isEquippedClothing(row.item) == true
end

local function clashes(group, a, b)
    return a == b or group:isExclusive(a, b) ~= false or group:isExclusive(b, a) ~= false
end

-- Prepare the entire change without touching the player's inventory. Keep
-- already worn clothes and reuse matching loose garments. Never unpack a bag.
local function prepare(change, clothes)
    local player, root = change.player, change.root
    local worn = player:getWornItems()
    local group = worn:getBodyLocationGroup()
    if not group or worn:size() > 64 then return false end
    local byType = {}
    for index = 0, worn:size() - 1 do
        local slot = worn:get(index)
        local item = slot:getItem()
        change.previous[#change.previous + 1] = { location = slot:getLocation(), item = item }
        byType[item:getFullType()] = item
    end
    for _, kind in ipairs(clothes) do
        local item = byType[kind] or root:getFirstTypeRecurse(kind)
        local fresh = item == nil
        if fresh then
            item = instanceItem(kind)
            if not item or item:getContainer() then return false end
        elseif not owned(root, item) or player:getPrimaryHandItem() == item or player:getSecondaryHandItem() == item then
            return false
        end
        if item:getFullType() ~= kind or not item:IsClothing() then return false end
        local location = item:getBodyLocation()
        if not allowed(location) then return false end
        for _, planned in ipairs(change.plan) do
            if clashes(group, location, planned.location) then return false end
        end
        for _, old in ipairs(change.previous) do
            if item ~= old.item and clashes(group, location, old.location) then
                if not old.item:IsClothing() or not allowed(old.location) or not owned(root, old.item)
                    or player:getWornItem(old.location) ~= old.item
                    or player:getPrimaryHandItem() == old.item or player:getSecondaryHandItem() == old.item then
                    return false
                end
                old.replace = true
            end
        end
        change.plan[#change.plan + 1] = { location = location, item = item, fresh = fresh, keep = byType[kind] ~= nil }
    end
    return true
end

local function wear(change)
    local player, root = change.player, change.root
    for _, row in ipairs(change.plan) do
        if row.fresh then
            if root:AddItem(row.item) ~= row.item or not owned(root, row.item) then return false end
        end
    end
    for _, old in ipairs(change.previous) do
        if old.replace then
            player:removeWornItem(old.item, false)
            if equipped(player, old) or not owned(root, old.item) then return false end
        end
    end
    for _, row in ipairs(change.plan) do
        if not row.keep and player:setWornItem(row.location, row.item) == false then return false end
    end
    for _, row in ipairs(change.plan) do
        if not owned(root, row.item) or player:getWornItem(row.location) ~= row.item then return false end
    end
    for _, old in ipairs(change.previous) do
        if old.replace then
            if not owned(root, old.item) then return false end
        elseif not equipped(player, old) then return false end
    end
    return true
end

local function undoItem(change, row)
    if row.keep then return end
    local player, root = change.player, change.root
    if player:getWornItem(row.location) == row.item then player:removeWornItem(row.item, false) end
    if equipped(player, row) then return false end
    if row.fresh and owned(root, row.item) then root:Remove(row.item) end
    return root:contains(row.item) == (not row.fresh)
end

local function restore(player, old)
    if equipped(player, old) then return true end
    player:setWornItem(old.location, old.item)
    return equipped(player, old)
end

local function rollback(change)
    local restored = true
    for i = #change.plan, 1, -1 do
        local ok, removed = pcall(undoItem, change, change.plan[i])
        if not ok or not removed then restored = false end
    end
    for _, old in ipairs(change.previous) do
        local ok, back = pcall(restore, change.player, old)
        if not ok or not back then restored = false end
    end
    return restored
end

function Outfit.apply(player, clothes)
    if not player or getSpecificPlayer(0) ~= player or player:isDead() then return false end
    local change = { player = player, root = player:getInventory(), previous = {}, plan = {} }
    if not change.root or not prepare(change, clothes) then return false end
    local ok, accepted = pcall(wear, change)
    local changed = ok and accepted == true
    if not changed and not rollback(change) then return false, "rollback" end
    player:resetModelNextFrame()
    change.root:setDrawDirty(true)
    if type(triggerEvent) == "function" then pcall(triggerEvent, "OnClothingUpdated", player) end
    return changed
end
