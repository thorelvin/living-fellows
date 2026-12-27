-- SPDX-License-Identifier: MIT
-- The game exposes Perks before any Lua file loads. Its lookup is an exact
-- match on the skill's ID, and any other name gives MAX.
local known = SC_ADDON_KIT_PERKS
Perks.MAX, Perks.None = Perks.MAX or {}, Perks.None or {}
local perks = {}
function Perks.FromString(name)
    if not known[name] then return Perks.MAX end
    perks[name] = perks[name] or { getId = function() return name end }
    return perks[name]
end
