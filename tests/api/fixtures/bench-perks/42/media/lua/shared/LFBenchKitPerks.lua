-- SPDX-License-Identifier: MIT
-- The game exposes Perks before any Lua file loads; the kit's test VM has
-- only a small stand-in. Loaded ahead of the API test bench, this adds the
-- exact-ID lookup for the perks the bench names (Doctor, Woodwork).
if type(Perks) == "table" and type(Perks.FromString) ~= "function" then
    local known = { Woodwork = true, Doctor = true }
    Perks.MAX, Perks.None = Perks.MAX or {}, Perks.None or {}
    function Perks.FromString(name)
        if not known[name] then return Perks.MAX end
        return { getId = function() return name end }
    end
end
