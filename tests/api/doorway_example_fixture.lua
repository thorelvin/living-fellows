-- SPDX-License-Identifier: MIT
local fixture = { definitions = {}, events = {}, squares = {}, clock = 1000 }
SC_TEST_DOORWAY = fixture
local handle = { orders = {}, behaviors = {}, timedActions = {}, events = {}, companions = {} }
for _, surface in ipairs({ "orders", "behaviors", "timedActions" }) do
    handle[surface].define = function(definition)
        assert(fixture.definitions[surface] == nil)
        fixture.definitions[surface] = definition
        return true
    end
end
handle.events.on = function(event, handler)
    fixture.events[event] = handler
    return true
end
handle.companions.get = function(id)
    if id ~= "watcher" then return nil end
    local actor = fixture.actor
    return { x = actor.x, y = actor.y, z = actor.z, alive = true, onTrip = false, inVehicle = false }
end
local api = {
    supports = function(version) return version == "1.3" end,
    addon = function(spec) fixture.spec = spec; return handle end,
}
function require(module)
    if module == "LivingFellowsAPI" then return api end
    return true
end
function getTimestampMs() return fixture.clock end
local function index(x, y, z) return x .. ":" .. y .. ":" .. z end
local cell = {}
function cell:getGridSquare(x, y, z) return fixture.squares[index(x, y, z)] end
function getCell() return cell end
function fixture.square(x, y, z)
    local square = { x = x, y = y, z = z, doors = {}, blocked = {} }
    function square:isFree(includeBodies) return not self.wall and (not includeBodies or not self.occupied) end
    function square:TreatAsSolidFloor() return not self.noFloor end
    function square:getDoorTo(other) return self.doors[other] end
    function square:isBlockedTo(other) return self.blocked[other] == true end
    fixture.squares[index(x, y, z)] = square
    return square
end
IsoDirections = { N = {}, W = {}, S = {}, E = {} }