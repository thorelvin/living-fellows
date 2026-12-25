-- SPDX-License-Identifier: MIT
-- The game's item scripts exist before any Lua file loads; the kit's test VM
-- has none. Loaded ahead of the API test bench, this adds the lookups for
-- the items the bench's household members carry (0.27.469).
if type(getScriptManager) ~= "function" then
    ItemType = ItemType or { WEAPON = "WEAPON" }
    local known = {
        ["Base.Hammer"] = { weapon = true }, ["Base.Plank"] = {}, ["Base.Nails"] = {},
        ["Base.Pistol"] = { weapon = true, ranged = true },
    }
    local manager = {}
    function manager:FindItem(name)
        local kind = known[name]
        if not kind then return nil end
        return {
            getFullName = function() return name end,
            getBodyLocation = function() return nil end,
            isItemType = function(_, category) return kind.weapon == true and category == ItemType.WEAPON end,
            isRanged = function() return kind.ranged == true end,
        }
    end
    function getScriptManager() return manager end
end
