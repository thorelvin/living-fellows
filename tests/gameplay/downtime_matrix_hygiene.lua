-- SPDX-License-Identifier: MIT
-- Drive the same clothing commit boundary as native_clothing_harness.lua.
local SC, M = LivingFellows, SC_DOWNTIME_MATRIX
local U, N = SC.GameplayUtil, SC.NativeActions
local Visual = SC.NativeVisualActions or {}
SC.NativeVisualActions = Visual
local _, undress = SC.Downtime._showerForTests()
local visualStatus, visualToken = N.visualStatus, N.visualToken
local garments = {
    { "Shirt", "Base.Shirt_FormalWhite" },
    { "Pants", "Base.Trousers_Denim" },
}

if not U.containerContainsIdentity then
    U.containerContainsIdentity = U.inventoryContains
end

local function note(actor, name, detail)
    local calls = actor.matrixCalls
    calls[#calls + 1] = { name = name, detail = detail }
end

function SC_TEST_NATIVE_STARTERS.startClothing(actor, item, remove, valid, location)
    if not valid() then return false, "fixture_clothing_refused" end
    actor.matrixWardrobeAction = { item = item, remove = remove, valid = valid, location = location }
    note(actor, "clothing_queued", item:getFullType())
    return true
end

function N.visualToken(actor, action)
    if action == "wear_clothing" then return actor.matrixWardrobeAction end
    return visualToken and visualToken(actor, action)
end

function N.visualStatus(actor, action)
    if action == "wear_clothing" and actor.matrixWardrobeAction then
        return actor.matrixWardrobeAction.completed and "completed" or "active"
    end
    return visualStatus(actor, action)
end

function Visual.commitClothingVisual(actor, token, item, remove)
    if token ~= actor.matrixWardrobeAction or token.item ~= item or not token.completed
        or token.remove ~= remove or not token.valid() then return false end
    local location = token.location or item.location
    actor.worn[location] = not remove and item or nil
    note(actor, remove and "clothing_removed" or "clothing_worn", item:getFullType())
    return true
end

function N.cancelVisualOwned(actor, token, reason)
    if token ~= actor.matrixWardrobeAction then return false, "fixture_clothing_owner_changed" end
    actor.matrixWardrobeAction = nil
    note(actor, "clothing_released", reason)
    return true
end

function Visual.restoreClothingNow(actor, item, location, owns)
    if actor.deferClothingRestore or not owns() then return false end
    actor.worn[location] = item
    note(actor, "clothing_restored", item:getFullType())
    return true
end

local function stockGarments(actor)
    local expected = {}
    function actor:isEquippedClothing(item)
        return item ~= nil and self.worn[item.location] == item
    end
    function actor:getWornItems()
        local rows = {}
        for _, garment in ipairs(garments) do
            local location = garment[1]
            local item = self.worn[location]
            if item then
                rows[#rows + 1] = {
                    getLocation = function() return location end,
                    getItem = function() return item end,
                }
            end
        end
        function rows:size() return #self end
        function rows:get(index) return self[index + 1] end
        return rows
    end
    for _, garment in ipairs(garments) do
        local item = { location = garment[1], fullType = garment[2], container = actor.inventory }
        function item:getFullType() return self.fullType end
        function item:getDisplayName() return self.fullType end
        function item:getCategory() return "Clothing" end
        function item:getContainer() return self.container end
        function item:getOutermostContainer() return self.container end
        function item:isBroken() return false end
        actor.inventory.items[#actor.inventory.items + 1] = item
        actor.worn[item.location] = item
        expected[item.location] = item
    end
    return expected
end

function M.prepareShower(actor, activity, mode)
    local expected = stockGarments(actor)
    for _ = 1, #garments + 1 do
        local ready, reason = undress(actor, activity)
        assert(ready ~= false, tostring(reason))
        if ready then return expected end
        local action = assert(N.visualToken(actor, "wear_clothing"))
        if mode == "undressing" then return expected end
        action.completed = true
    end
    error("the matrix's native clothing queue did not finish")
end

function M.showerRestored(actor, expected)
    for location, item in pairs(expected) do
        if actor.worn[location] ~= item then return false end
    end
    return true
end
