-- SPDX-License-Identifier: MIT
-- The native VM is absent. The kit's asset pass verifies exact installed
-- item types and outfits using the declarations captured after binding.
if type(getScriptManager) ~= "function" then
    ItemType = ItemType or {}
    ItemType.WEAPON = ItemType.WEAPON or "WEAPON"
    local manager = {}
    function manager:FindItem(name)
        return {
            getFullName = function() return name end,
            getBodyLocation = function() return "kit-slot" end,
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
