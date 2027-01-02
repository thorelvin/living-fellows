-- SPDX-License-Identifier: MIT
-- identity.holes tears a share of someone's clothes, the same every time.
local SC = LivingFellows
local checks = 0
local function check(value, message) checks = checks + 1 assert(value, "torn clothes check " .. checks .. ": " .. message) end
BloodBodyPartType = { MAX = { index = function() return 18 end }, FromIndex = function(index) return "part" .. index end }
local function dressed(identity)
    local actor = { torn = {}, dirty = 0, redrawn = 0 }
    function actor:addHole(part) self.torn[#self.torn + 1] = part return true end
    function actor:addDirt() self.dirty = self.dirty + 1 end
    function actor:addBlood() end
    function actor:resetModelNextFrame() self.redrawn = self.redrawn + 1 end
    SC.Actor._appearanceForTests(actor, identity, false)
    return actor
end
local one, two = dressed({ visualSeed = 3100251, holes = 0.5 }), dressed({ visualSeed = 3100251, holes = 0.5 })
check(#one.torn > 4 and #one.torn < 14 and one.redrawn == 1, "about half, and he is drawn again")
check(table.concat(one.torn, ",") == table.concat(two.torn, ","), "the same holes every time")
check(one.dirty == 0, "torn is not dirty")
check(#dressed({ visualSeed = 3100251 }).torn == 0 and #dressed({ visualSeed = 3100251, dirt = 1 }).torn == 0, "nobody else gets holes")
print("TORN_CLOTHES_PASS checks=" .. checks)
