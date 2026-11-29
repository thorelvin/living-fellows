-- SPDX-License-Identifier: MIT
-- Exact stock gate and fence geometry on a small loaded grid.
local SC = LivingFellows
local Site = assert(SC.OddballFenceSite)
local tiles = {}
local checks = 0
local function check(ok, message)
    assert(ok, message)
    checks = checks + 1
end
local function at(x, y)
    return tiles[x .. ":" .. y]
end
local function edgeBetween(a, b)
    if a.x == b.x then
        return (a.y > b.y and a or b).north
    end
    return (a.x > b.x and a or b).west
end
for x = 9988, 10012 do
    for y = 9988, 10012 do
        local tile = { x = x, y = y, z = 0, objects = {} }
        function tile:isOutside() return true end
        function tile:TreatAsSolidFloor() return true end
        function tile:isBlockedTo(other)
            local object = edgeBetween(self, other)
            return object ~= nil and object.open ~= true
        end
        tiles[x .. ":" .. y] = tile
    end
end
SC.GameplayUtil = {
    position = function(object) return object.x, object.y, object.z end,
    gridSquare = function(x,y,z) return z == 0 and at(x, y) or nil end,
    call = function(object, name, ...)
        if object and type(object[name]) == "function" then return object[name](object, ...) end
    end,
    instanceOf = function(object, kind) return object.type == kind end,
    squareObjects = function(square, callback)
        if not square then return end
        for _, object in ipairs(square.objects) do
            if callback(object) == false then break end
        end
    end,
    edgeBlocked = function(a,b) return a:isBlockedTo(b) end,
    isClearActorSpawnSquare = function(tile) return tile and not tile.occupied end,
    canSee = function(_, target) return target.visible == true end,
}
local function object(x, y, sprite, north, west, gate)
    local tile = at(x, y)
    local entry = { type = gate and "IsoDoor" or "IsoObject", spriteName = sprite, open = false }
    function entry:getSprite() return { getName = function() return self.spriteName end } end
    function entry:isOpen() return self.open end
    tile.objects[#tile.objects + 1] = entry
    if north then tile.north = entry end
    if west then tile.west = entry end
    return entry
end

-- 4x6 pen. A single stock corner supplies both north and west edges.
object(10000, 10000, "fencing_01_60", true, true)
for x = 10001, 10003 do object(x, 10000, "fencing_01_56", true, false) end
for y = 10001, 10005 do object(10000, y, "fencing_01_58", false, true) end
for y = 10000, 10005 do object(10004, y, "fencing_01_58", false, true) end
local gates = {}
for index, sprite in ipairs({ 66, 67, 74, 75 }) do
    gates[index] = object(9999 + index, 10006, "fixtures_doors_fences_01_" .. sprite, true, false, true)
end
local pen = Site.find(at(10001, 10006), {}, true)
check(Site.validate(pen), "stock closed gate and 24-tile pen validated")
check(#pen.house.interior == 24 and #pen.fencedRescue.panels == 20,
    "full cardinal boundary preserved")
-- createOddballGroup retains a compact house, then createGroup applies the
-- same strict 256-value ceiling to the whole authored story.
local stable = SC.StableValue
local archivedSite = {
    kind = pen.kind, room = pen.room, anchor = pen.anchor, spawn = pen.spawn,
    house = { id = pen.house.id, anchor = pen.house.anchor, bounds = pen.house.bounds },
    fencedRescue = pen.fencedRescue,
}
local copy, why, values = stable.copyStrict({ id = "fenced_rescue_otto_bryant", stage = "unmet",
    site = archivedSite, spawned = true, recruitment = true, fenceSpawnCount = 3,
    fenceRescued = false, sceneSecured = true, departed = false, fenceCleanupDone = false },
    { maxDepth = 6, maxEntries = 256 })
check(copy and Site.validate(copy.site) and #copy.site.fencedRescue.panels == 20
    and Site.contains(copy.site, at(10001, 10005)),
    "the whole Rosewood-size story stays in the faction copy budget: " .. tostring(why))
check(not Site.contains(pen, at(10001, 10006)) and Site.contains(pen, at(10001, 10005)),
    "inside and outside gate squares remain distinct")
local layout = assert(Site.resolve(pen))
check(layout.gate == gates[2] and #layout.gates == 4 and #layout.panels == 18,
    "all exact native leaves and fence objects are selected once")
check(not layout.opening and not layout.blocked, "intact layout stays closed")
check(#layout.zombieSquares == 3 and layout.zombieSquares[1] == at(10001,10006)
    and layout.zombieSquares[2] == at(10002,10006)
    and layout.zombieSquares[3] == at(10000,10006), "three exterior squares face the exact gate")

gates[2].open = true
layout = assert(Site.resolve(pen))
check(layout.opening and layout.opening.inside == at(10001, 10005)
    and layout.opening.outside == at(10001, 10006), "live walkable gate opening releases")
check(Site.find(at(10001,10006), {}, true) == nil, "an open gate is not admitted as a new encounter")
gates[2].open = false

local fenceTile = at(10002, 10000)
local exact = fenceTile.north
exact.spriteName = "fencing_01_1"
layout = assert(Site.resolve(pen))
check(layout.blocked and not layout.opening, "unrelated replacement is not a breach")
exact.spriteName = "fencing_01_56"
fenceTile.objects, fenceTile.north = {}, nil
layout = assert(Site.resolve(pen))
check(layout.opening and layout.opening.outside == at(10002, 9999),
    "removing one native fence segment creates a real walk-through")
check(Site.find(at(10001,10006), {}, true) == nil, "a fenced yard with missing panel is ineligible")
fenceTile.objects, fenceTile.north = { exact }, exact

local missing = at(10002, 9999)
tiles["10002:9999"] = nil
local unloaded, reason = Site.resolve(pen)
check(not unloaded and reason == "fenced_rescue_unloaded", "unloaded exterior is never treated as a breach")
tiles["10002:9999"] = missing
at(10002, 10004).visible = true
check(Site.find(at(10001,10006), {}, false) == nil, "ambient scene cannot appear in view")
at(10002, 10004).visible = false

local old = pen.fencedRescue.zombieSpawns[3]
pen.fencedRescue.zombieSpawns[3] = pen.fencedRescue.zombieSpawns[2]
check(not Site.validate(pen), "saved clone cannot put two zombies on the same square")
pen.fencedRescue.zombieSpawns[3] = old

print("ODDBALL_FENCE_SITE_PASS checks=" .. checks .. " factionValues=" .. values)
