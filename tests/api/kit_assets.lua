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
