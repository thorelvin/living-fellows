-- SPDX-License-Identifier: MIT
-- Story binding compares actual slots before the kit's asset pass can
-- check the registered item types and outfits.
if type(getScriptManager) ~= "function" then
    local slots = assert(SC_ADDON_KIT_CLOTHING)
    SC_ADDON_KIT_CLOTHING = nil
    ItemType = ItemType or {}
    ItemType.WEAPON = ItemType.WEAPON or "WEAPON"
    local manager = {}
    function manager:FindItem(name)
        return {
            getFullName = function() return name end,
            getBodyLocation = function() return slots[name] end,
            getClothingItem = function() return name end,
            isItemType = function(_, category) return category == ItemType.WEAPON end,
            isRanged = function() return true end,
        }
    end
    function getScriptManager() return manager end
end

-- The script-asset pass checks the actual type and writability. The runner
-- supplies the detached item interface so the public note binding can run.
if type(instanceItem) ~= "function" then
    function instanceItem(kind)
        local data = {}
        return {
            getFullType = function() return kind end,
            getCategory = function() return "Literature" end,
            getContainer = function() return nil end,
            canBeWrite = function() return false end,
            getModData = function() return data end,
            setName = function(item, title) item.title = title end,
            setCustomName = function() end,
        }
    end
end
if type(getTextManager) ~= "function" then
    UIFont = UIFont or { FromString = function(name) return name end }
    function getTextManager()
        return {
            MeasureStringX = function(_, _, value) return #value * 15 end,
            getFontHeight = function() return 36 end,
        }
    end
end
