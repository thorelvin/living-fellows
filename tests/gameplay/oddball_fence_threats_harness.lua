-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local T = SC.OddballFenceThreats
local MARK = "lfFencedRescueProtection"

SC.GameplayUtil = {
    call = function(object, name, ...)
        if not object or type(object[name]) ~= "function" then return nil, false end
        local ok, result = pcall(object[name], object, ...)
        return result, ok
    end,
    hasMethod = function(object, name) return type(object[name]) == "function" end,
    modData = function(object) return object.data end,
    position = function(square) return square.x, square.y, square.z end,
}
SC.NativeList = {
    get = function(list, index) return list[index + 1] end,
}

local function gate(health)
    return {
        health = health, locked = false, keyLocked = false, open = false, data = {},
        getHealth = function(self) return self.health end,
        setHealth = function(self, value) self.health = value end,
        isLocked = function(self) return self.locked end,
        isLockedByKey = function(self) return self.keyLocked end,
        setLockedByKey = function(self, value) self.locked, self.keyLocked = value, value end,
        setIsLocked = function(self, value) self.locked = value end,
        IsOpen = function(self) return self.open end,
    }
end

local a, b, c, d = gate(220), gate(281), gate(300), gate(400)
local panel = {
    damage = 74, data = {},
    getDamage = function(self) return self.damage end,
    Damage = function(self, amount) self.damage = self.damage - amount / 10 end,
}
local layout = { gate = a, gates = { a, b, c, d }, panels = { b, c, d, panel } }

c.open = true
local protected = T.protect(layout, "first")
assert(not protected and a.health == 220 and not a.data[MARK],
    "the encounter must not mark any other barrier when a gate leaf is already open")
c.open = false
local okay, reason = T.protect(layout, "first")
assert(okay, reason)
for _, leaf in ipairs(layout.gates) do
    assert(leaf.health > 10000 and leaf.locked and leaf.keyLocked and leaf.data[MARK],
        "every exact gate leaf must be reinforced and locked")
end
assert(panel.damage > 1000 and panel.data[MARK], "the exact metal panel must be reinforced")
a.health, panel.damage = 3500, 10
assert(T.protect(layout, "first"))
assert(a.health > 10000 and panel.damage > 1000,
    "the protector restores the reserve after elapsed native damage")
assert(not T.protect(layout, "second"))
assert(T.release(layout, "second") and a.health > 10000 and a.data[MARK].groupId == "first",
    "a foreign group must not claim or release another encounter's barriers")

-- A player opened one leaf and removed the main leaf. Do not restore the
-- removed object or re-lock a gate that the player got open.
b.open, b.locked, b.keyLocked = true, false, false
layout.gate, layout.gates, layout.panels = nil, { c, d }, { c, d, panel }
layout.opening, layout.cleanup = {}, { b }
assert(T.release(layout, "first"))
assert(a.health > 10000 and a.data[MARK], "removed gate must not be revisited")
assert(b.open and not b.locked and not b.keyLocked and b.health == 281 and not b.data[MARK],
    "cleanup preserves the player's open gate")
assert(c.health == 300 and not c.locked and not c.keyLocked and not c.data[MARK],
    "cleanup restores a surviving closed gate's exact original state")
assert(panel.damage == 74 and not panel.data[MARK], "cleanup restores the original panel condition")

local group = { id = "fixture-gate", oddball = {} }
local placement = {
    zombieSquares = {
        { x = 10, y = 10, z = 0 }, { x = 11, y = 10, z = 0 }, { x = 12, y = 10, z = 0 },
    },
}
local attempted, spawned, failSecond = {}, {}, true
addZombiesInOutfit = function(x, y, z, count)
    assert(count == 1 and y == 10 and z == 0, "native one-zombie spawn requested for an exact position")
    attempted[#attempted + 1] = x
    if x == 11 and failSecond then return {} end
    local zombie = { data = {} }
    spawned[#spawned + 1] = zombie
    return { zombie }
end

assert(not T.spawn(group, placement) and group.oddball.fenceSpawnCount == 1 and #spawned == 1,
    "a failed second spawn must keep the durable receipt for the first")
group = { id = group.id, oddball = { fenceSpawnCount = group.oddball.fenceSpawnCount } }
failSecond = false
assert(T.spawn(group, placement))
assert(table.concat(attempted, ",") == "10,11,11,12" and group.oddball.fenceSpawnCount == 3,
    "resuming the encounter must fill only empty slots")
for index, zombie in ipairs(spawned) do
    assert(zombie.data.lfFencedRescueGroupId == group.id and zombie.data.lfFencedRescueIndex == index,
        "exact native zombie receipts must identify all three placements")
end
assert(T.spawn(group, nil) and #attempted == 4,
    "once complete, a load must not repopulate a cleared encounter")
print("FENCE_THREATS_PASS")
