-- SPDX-License-Identifier: MIT
-- The Last Broadcast: only in its own story, once a second, kept with the world.

local SC, B = LivingFellows, LivingFellows.Broadcast
local checks = 0
local function same(a, b, message) checks = checks + 1 assert(a == b, "watch check " .. checks .. ": " .. message .. ": " .. tostring(a) .. " / " .. tostring(b)) end

local world, age, tod, described = {}, 50, 2, 0
ModData = { exists = function(key) return world[key] ~= nil end, getOrCreate = function(key) world[key] = world[key] or {} return world[key] end }
function getGameTime() return { getWorldAgeHours = function() return age end, getTimeOfDay = function() return tod end } end
SC.GameplayUtil = {
    call = function(target, name, ...) local method = target and target[name] if method then return method(target, ...), true end return nil, false end,
    isDead = function(actor) return actor.dead == true end, position = function(actor) return actor.x, actor.y, 0 end,
}
SC.ExpeditionPlaces = { describeBuilding = function(def) described = described + 1 return { id = def.id, rooms = def.rooms, street = def.street } end }
local shop = { getDef = function() return { id = "1:2:3:4", rooms = { "pharmacystorage", "pharmacy" }, street = "4th St" } end }
local cut = false
local part = { bitten = function() return false end, scratched = function() return cut end, isCut = function() return false end, isDeepWounded = function() return false end, getFractureTime = function() return 0 end }
local me = { x = 1, y = 1, chasing = 0, inside = nil }
function me:getCurrentSquare() return { getBuilding = function() return me.inside end } end
function me:getStats() return { getNumChasingZombies = function() return me.chasing end } end
function me:getBodyDamage() return { getBodyParts = function() return { size = function() return 1 end, get = function() return part end } end } end
function me:isAsleep() return false end

-- An ordinary save: nothing happens and nothing is written.
same(B.pulse(me, 0), false, "no story") same(B.isActive(), false, "not active") same(world[B.KEY], nil, "no trace in other saves")
same(B.note("met", "Ann", me), false, "nobody noted") same(B.message(1), nil, "no message")

same(B.begin(), true, "begun") same(B.isActive(), true, "active")
local now = 0
local function pass(seconds) for _ = 1, seconds * 4 do now = now + 250 age = age + 0.0025 tod = tod + 0.0025 B.pulse(me, now) end end
pass(5) me.inside = shop pass(10) same(#world[B.KEY].memory.moments, 1, "saved with the world") same(described, 1, "a building is read once")
same(world[B.KEY].memory.moments[1].street, "Fourth Street", "street in words") same(world[B.KEY].memory.live, nil, "the running minute isn't saved")
me.chasing = 6 pass(3) me.inside = nil pass(3) me.chasing = 0 pass(15) cut = true pass(2)
-- Quit and load.
B.reset() same(B.isActive(), true, "the story goes on after a load") pass(3)
same(#B.memory().moments, 3, "nothing lost, nothing new") same(B.memory().moments[2].kind, "ran", "ran") same(B.memory().moments[3].kind, "hurt", "hurt")
same(B.note("met", "Ann Lee", me), true, "met") me.dead = true same(B.pulse(me, now + 9999), false, "the dead aren't watched")
local message = B.message(3) same(message.kind, "hurt", "hurt first") B.reset() message = B.message(3) same(message.kind, "met", "what was told is saved too")
-- The station itself is never told of.
B.reset() me.dead = false SC.BroadcastStudio = { player = { x = 880, y = 13045, z = 3 } }
local station = { x = 870, x2 = 900 } function station:getDef() return { id = "9:9:9:9", rooms = { "bar" }, street = "KY-79", getX = function() return station.x end, getX2 = function() return station.x2 end, getY = function() return 13030 end, getY2 = function() return 13060 end } end
local read = described local function told() local n = 0 for _, m in ipairs(B.memory().moments) do if m.place == "9:9:9:9" then n = n + 1 end end return n > 0 end
me.inside = station pass(30) same(told(), false, "going home to the station") same(described, read, "not even read")
me.inside = nil pass(3) station = { x = 881, x2 = 900, getDef = station.getDef } me.inside = station pass(30) same(told(), true, "the house next door counts") me.inside = nil
local kept = #B.memory().moments
-- Begin again changes nothing. A damaged table is no story.
same(B.begin(), true, "again") same(#B.memory().moments, kept, "kept") B.reset() world[B.KEY] = { active = true, memory = 7 } same(#B.memory().moments, 0, "damaged memory") B.reset() world[B.KEY] = { memory = {} } same(B.isActive(), false, "not begun")
print("BROADCAST_WATCH_PASS checks=" .. checks)
