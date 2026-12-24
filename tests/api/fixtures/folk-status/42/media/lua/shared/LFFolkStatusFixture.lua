-- SPDX-License-Identifier: MIT
-- API 1.4 Folk with a background, skills and a starting relationship, and
-- the Folk whose saved state lf.folk.get reads (folk_status_checks.lua).
local SC = LivingFellows
-- The game exposes Perks before any Lua file loads; the kit's test VM has
-- only a small stand-in, so the fixture adds the lookup for the two it names.
if type(Perks) == "table" and type(Perks.FromString) ~= "function" then
    local known = { Woodwork = true, Doctor = true }
    Perks.MAX, Perks.None = Perks.MAX or {}, Perks.None or {}
    function Perks.FromString(name)
        if not known[name] then return Perks.MAX end
        return { getId = function() return name end }
    end
end
local api = require "LivingFellowsAPI"
assert(SC.ApiHost.preview("1.4"), "the fixture needs the API 1.4 preview")
local addon = assert(api.addon {
    id = "fixture.folk-status", name = "Folk Status Fixture", version = "1.0.0", api = "1.4",
})
FolkStatusFixture = { handle = addon }

local function folk(name, extra)
    local definition = {
        name = name,
        identity = { forename = "Ada", surname = "Fixture", gender = "female" },
        appearance = { outfit = "Farmer" },
        where = { rooms = { "garage" } },
        moves = "post",
        canRecruit = function() return true end,
    }
    for key, value in pairs(extra or {}) do definition[key] = value end
    assert(addon.folk.define(definition))
end

folk("start", {
    identity = { forename = "Lowell", surname = "Embry", gender = "male", background = "carpenter" },
    skills = { Woodwork = 4, Doctor = 2 }, relationship = { trust = 30, bond = 12 },
})
for _, name in ipairs({ "ghost", "wanderer", "keeper", "mourned", "fallen", "loyal", "absent", "faded" }) do
    folk(name)
end
