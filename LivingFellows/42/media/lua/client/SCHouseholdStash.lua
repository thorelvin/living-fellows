-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Stash = {}
SC.HouseholdStash = Stash

local HOLDER = "LF_HouseholdStash"
local STOCK = "LF_HouseholdStock"
local MAX_STOCK = 18 -- 6 + 4 times the maximum of three residents
local allocation = {
    Generous = { "Base.TinnedBeans", "Base.WaterBottle", "Base.CannedCorn", "Base.TinnedSoup" },
    Militarized = { "Base.Bullets9mm", "Base.ShotgunShells", "Base.Bullets38", "Base.TinnedBeans" },
    Resourceful = { "Base.NailsBox", "Base.Hammer", "Base.Screwdriver", "Base.Rope", "Base.Twine" },
    Desperate = { "Base.CannedSardines", "Base.RippedSheets", "Base.WaterBottle", "Base.Nails" },
    ordinary = { "Base.TinnedBeans", "Base.WaterBottle", "Base.RippedSheets", "Base.Twine" },
}
local function U() return SC.GameplayUtil end

local function integer(value, minimum, maximum)
    return SC.StableValue.isFinite(value) and value == math.floor(value)
        and value >= minimum and value <= maximum
end

function Stash.validate(group)
    local stash = group.stash
    local locator = type(stash) == "table" and stash.locator
    if group.archetype ~= "barricaded_household" or type(locator) ~= "table" then return false end
    local home = group.house.bounds
    return type(home) == "table" and SC.StableValue.isFinite(home.x1) and SC.StableValue.isFinite(home.x2)
        and SC.StableValue.isFinite(home.y1) and SC.StableValue.isFinite(home.y2)
        and integer(locator.x, home.x1, home.x2) and integer(locator.y, home.y1, home.y2)
        and integer(locator.z, 0, 2) and integer(locator.objectIndex, 0, 63)
        and type(locator.containerType) == "string" and #locator.containerType <= 64
        and stash.identity == group.id .. ":household-stash"
        and integer(stash.lastRestockDay, -1, 10000000)
end

-- A resident's share of the planks for boarding up can be sixteen, 48 kg, and
-- the game wears down anybody who carries that much. They keep a couple on
-- them; the rest stays in the house as member.boards until a window needs it.
Stash.CARRIED_BOARDS = 2
local PLANK, MAX_BOARDS = "Base.Plank", 1000

function Stash.balanceBoards(group, member, actor, wanted)
    if type(group) ~= "table" or type(member) ~= "table" or group.archetype ~= "barricaded_household"
        or group.oddball ~= nil then return false end
    -- What an add-on gave its person is that person's own.
    local setup = group.addon and SC.AddonGroups and SC.AddonGroups.memberSetup(group, member)
    if setup and (setup.kit ~= nil or setup.weapon ~= nil) then return false end
    local inventory = U().inventory(actor)
    if inventory == nil then return false end
    wanted = math.max(Stash.CARRIED_BOARDS, tonumber(wanted) or 0)
    local stored = integer(member.boards, 0, MAX_BOARDS) and member.boards or 0
    local held, loose = 0, {}
    for _, item in ipairs(U().inventoryItems(inventory, 400)) do
        if U().call(item, "getFullType") == PLANK then
            held = held + 1
            if U().call(item, "isEquipped") ~= true then loose[#loose + 1] = item end
        end
    end
    while held > wanted and #loose > 0 and stored < MAX_BOARDS do
        local item = table.remove(loose)
        U().call(inventory, "Remove", item)
        if U().inventoryContains(inventory, item) then break end
        held, stored = held - 1, stored + 1
    end
    while held < wanted and stored > 0 do
        if not U().call(inventory, "AddItem", PLANK) then break end
        held, stored = held + 1, stored - 1
    end
    member.boards = stored > 0 and stored or nil
    return true
end

function Stash.identity(group)
    return group and group.stash and group.stash.identity or nil
end

local function holderData(parent, create)
    if not create and U().call(parent, "hasModData") ~= true then return nil end
    return U().modData(parent)
end

function Stash.container(group)
    local stash = group and group.stash
    if not stash then return nil, "household_stash_unavailable" end
    local point = stash.locator
    local square = U().gridSquare(point.x, point.y, point.z)
    if not square then return nil, "household_stash_unloaded" end
    local found
    U().squareObjects(square, function(parent)
        local data = not found and holderData(parent, false)
        if data and data[HOLDER] == stash.identity then
            local container = U().call(parent, "getContainer")
            if container and string.lower(tostring(U().call(container, "getType") or ""))
                == point.containerType then found = container end
        end
    end, 64)
    if not found then return nil, "household_stash_missing" end
    return found
end

-- replacing is the record of a stash whose furniture is gone. The new
-- container takes its place and restocking carries on from the same day.
function Stash.choose(group, locator, replacing)
    if (group.stash and group.stash ~= replacing) or not locator or locator.objectIndex >= 64 then
        return false
    end
    local point = U().gridSquare(locator.x, locator.y, locator.z)
    if not point then return false end
    local marker = group.id .. ":household-stash"
    local matched
    U().squareObjects(point, function(parent, index)
        if index ~= locator.objectIndex then return end
        local container = U().call(parent, "getContainer")
        if not container or string.lower(tostring(U().call(container, "getType") or ""))
            ~= locator.containerType then return end
        local data = holderData(parent, true)
        if not data or (data[HOLDER] ~= nil and data[HOLDER] ~= marker) then return end
        data[HOLDER], matched = marker, true
    end, 64)
    if not matched then return false end
    group.stash = { identity = marker, locator = locator,
        lastRestockDay = replacing and replacing.lastRestockDay
            or math.max(-1, (tonumber(group.createdDay) or 0) - 1) }
    return true
end

function Stash.restock(group, day, player)
    local stash = group.stash
    if not stash or day <= stash.lastRestockDay then return false, "household_stock_current" end
    local container, reason = Stash.container(group)
    if not container then return false, reason end
    local count = SC.Factions.presentCount(group)
    if count == 0 then return false, "household_stock_no_residents" end
    local capacity = math.min(MAX_STOCK, 6 + 4 * count)
    local primary = group.life and group.life.personality and group.life.personality.primary
    local types = allocation[primary] or allocation.ordinary
    local rate = (primary == "Generous" or primary == "Resourceful") and 3 or 2
    if group.extortion and group.extortion.active == true then rate = rate - 1 end
    local allotment = math.min(capacity, (day - stash.lastRestockDay) * rate)
    local marker = stash.identity .. ":"
    local items, already = U().inventoryItems(container, capacity), {}
    for _, item in ipairs(items) do
        local data = holderData(item, false)
        local tag = data and data[STOCK]
        if type(tag) == "string" and tag:sub(1, #marker) == marker then already[tag] = true end
    end
    local size, added = #items, 0
    local offset = U().stableHash(group.id) % #types
    local firstDay = math.max(stash.lastRestockDay + 1, day - math.floor((capacity - 1) / rate))
    for slot = 1, allotment do
        if size >= capacity then break end
        local stockDay, stockSlot = firstDay + math.floor((slot - 1) / rate), (slot - 1) % rate + 1
        local tag = marker .. tostring(stockDay) .. ":" .. tostring(stockSlot)
        if not already[tag] then
            local itemType = types[(offset + stockDay + stockSlot) % #types + 1]
            local item = type(instanceItem) == "function" and instanceItem(itemType)
            local data = item and U().modData(item)
            if not data or not U().containerHasRoom(container, player, item) then break end
            data[STOCK] = tag
            if not U().addItem(container, item) or not U().containerContainsIdentity(container, item) then
                return false, "household_stock_add_failed"
            end
            if SC.Factions.noteRestockedItem then SC.Factions.noteRestockedItem(group.id, container, item) end
            size, added = size + 1, added + 1
        end
    end
    stash.lastRestockDay = day
    if added > 0 then U().refreshContainerVisuals(container) end
    return true, "household_stock_updated", added
end
