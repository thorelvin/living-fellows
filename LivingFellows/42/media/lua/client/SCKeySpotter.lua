-- SPDX-License-Identifier: MIT

-- Companions point out car keys lying near them and name the car they fit.
-- One companion looks around per pulse and reads a bounded slice of squares,
-- so the cost stays the same whatever the size of the party. A key is named
-- once per save; keys at camp, keys the player already carries a copy of and
-- keys behind a wall are ignored.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end

SC.KeySpotter = SC.KeySpotter or {}
local Spotter = SC.KeySpotter

local RADIUS = 6            -- meters a companion looks around itself
local SLICE = 60            -- squares read per pulse
local HEAR_RANGE = 20       -- the player must be this close to the speaker
local NEAR_CAR = 6          -- a car this close is "this car"
local PARTY_GAP_MS = 20000  -- at most one key line from the party in this window
local RETRY_MS = 5000       -- wait after a line could not be spoken
local QUIET_MS = 15000      -- the speaker must have been quiet this long
local MEMORY = 64           -- key numbers remembered in the player's save
local SIDE = RADIUS * 2 + 1
local CAR_KEY = "Base.CarKey"
local DATA_KEY = "SC_SpottedCarKeys"

local sweep = nil
local cursor = 1
local nextLineAt = -math.huge

local function U() return SC.GameplayUtil end

local function call(object, method, ...)
    if object == nil then return nil end
    local value, ok = U().call(object, method, ...)
    if ok == false then return nil end
    return value
end

local function size(list)
    if list == nil then return 0 end
    if SC.NativeList then return SC.NativeList.size(list) end
    return type(list) == "table" and #list or 0
end

local function get(list, index)
    if SC.NativeList then return (SC.NativeList.get(list, index)) end
    return type(list) == "table" and list[index + 1] or nil
end

-- The decision loop keeps each companion's senses on its roster record's
-- runtime, so the lookup must name that runtime. No snapshot reads as danger.
local function noDanger(actor, runtime)
    local senses = SC.Senses
    local snapshot = senses and type(senses.cached) == "function"
        and type(runtime) == "table" and senses.cached(actor, runtime) or nil
    if type(snapshot) ~= "table" then return false end
    if (tonumber(snapshot.threatCount) or 0) > 0
        or (tonumber(snapshot.immediateCount) or 0) > 0
        or (tonumber(snapshot.pressure) or 0) > 0 then return false end
    local player = snapshot.player
    return type(player) ~= "table" or (tonumber(player.danger) or 0) <= 0
end

local function quiet(actor, current)
    local dialogue = SC.Dialogue
    if not dialogue or type(dialogue.lastSpokenAt) ~= "function" then return true end
    return current - (tonumber(dialogue.lastSpokenAt(actor)) or -math.huge) >= QUIET_MS
end

local function eligible(record, player, current)
    local actor = type(record) == "table" and record.actor or nil
    if actor == nil or record.recruited ~= true or not U().isValidActor(actor) then return nil end
    if call(actor, "getVehicle") ~= nil or call(actor, "isAsleep") == true
        or call(actor, "isDead") == true then return nil end
    if not U().sameFloor(actor, player) or U().distance(actor, player) > HEAR_RANGE then return nil end
    if not noDanger(actor, record.runtime) or not quiet(actor, current) then return nil end
    return actor
end

local function carKeyId(item)
    if call(item, "getFullType") ~= CAR_KEY then return nil end
    local id = tonumber(call(item, "getKeyId"))
    if id == nil or id == -1 or id ~= id then return nil end
    return id
end

-- A key ring found on the ground can hold the car key with a house key.
local function keyIds(item)
    local id = carKeyId(item)
    if id then return { id } end
    local kind = call(item, "getFullType")
    if type(kind) ~= "string" or not string.find(kind, "KeyRing", 1, true) then return nil end
    local items = call(call(item, "getInventory"), "getItems")
    local found = nil
    for index = 0, math.min(size(items), 16) - 1 do
        local inner = carKeyId(get(items, index))
        if inner then
            found = found or {}
            found[#found + 1] = inner
        end
    end
    return found
end

local function memory(player)
    local data = call(player, "getModData")
    if type(data) ~= "table" then return nil end
    if type(data[DATA_KEY]) ~= "table" then data[DATA_KEY] = {} end
    return data[DATA_KEY]
end

local function remembered(list, id)
    for _, value in ipairs(list) do
        if value == id then return true end
    end
    return false
end

local function remember(list, id)
    if remembered(list, id) then return end
    list[#list + 1] = id
    while #list > MEMORY do table.remove(list, 1) end
end

local function playerHolds(player, id)
    local inventory = call(player, "getInventory")
    if inventory == nil then return true end
    if call(inventory, "haveThisKeyId", id) ~= nil then return true end
    local deep = U().inventoryItemsDeep
    if type(deep) ~= "function" then return false end
    for _, item in ipairs(deep(inventory, 240, 12) or {}) do
        if carKeyId(item) == id then return true end
    end
    return false
end

local function atCamp(x, y, z)
    local base = SC.BaseLife
    return base and type(base.isInside) == "function"
        and base.isInside({ x = x, y = y, z = z }) == true or false
end

-- Both outdoors or in the same room; a key behind a wall was never seen.
local function sameRoom(first, second)
    return call(first, "getRoom") == call(second, "getRoom")
end

local function carFor(id)
    local service = SC.Vehicle
    if not service or type(service.loadedVehicles) ~= "function" then return nil end
    for _, vehicle in ipairs(service.loadedVehicles() or {}) do
        if tonumber(call(vehicle, "getKeyId")) == id then return vehicle end
    end
    return nil
end

local function carName(vehicle)
    local car = SC.ExpeditionCar
    if car and type(car.displayName) == "function" then
        local named, name = pcall(car.displayName, vehicle)
        if named and type(name) == "string" and name ~= "" then return name end
    end
    return "car"
end

-- Map north is -Y and east is +X. The diagonal band covers 22.5 degrees each side.
function Spotter.direction(dx, dy)
    local ax, ay = math.abs(dx), math.abs(dy)
    local northSouth = dy < 0 and "north" or "south"
    local eastWest = dx < 0 and "west" or "east"
    if ay > ax * 2.414 then return northSouth end
    if ax > ay * 2.414 then return eastWest end
    return northSouth .. eastWest
end

local function announce(actor, player, id, current)
    local vehicle = carFor(id)
    local topic, arguments = "spot.carkey.unknown", nil
    if vehicle ~= nil then
        local ax, ay = U().position(actor)
        local vx, vy = U().position(vehicle)
        if ax and vx then
            local dx, dy = vx - ax, vy - ay
            if dx * dx + dy * dy <= NEAR_CAR * NEAR_CAR then
                topic, arguments = "spot.carkey.near", { carName(vehicle) }
            else
                topic, arguments = "spot.carkey", { carName(vehicle), Spotter.direction(dx, dy) }
            end
        end
    end
    local dialogue = SC.Dialogue
    local spoken = dialogue and type(dialogue.say) == "function"
        and dialogue.say(actor, topic, nil, arguments) == true
    if not spoken then
        nextLineAt = current + RETRY_MS
        return false, "key_line_not_spoken"
    end
    remember(memory(player) or {}, id)
    nextLineAt = current + PARTY_GAP_MS
    return true, topic
end

local function startSweep(records, player, current)
    local count = #records
    for _ = 1, count do
        if cursor > count then cursor = 1 end
        local record = records[cursor]
        cursor = cursor + 1
        local actor = eligible(record, player, current)
        local x, y, z
        if actor then x, y, z = U().position(actor) end
        if x and y then
            return { record = record, actor = actor, index = 0,
                cx = math.floor(x), cy = math.floor(y), z = math.floor(tonumber(z) or 0) }
        end
    end
    return nil
end

function Spotter.pulse(player, records, current)
    current = tonumber(current) or U().nowMs()
    if current < nextLineAt then return false, "key_line_cooldown" end
    if not U().isValidActor(player) or call(player, "getVehicle") ~= nil then
        sweep = nil
        return false, "key_player_unavailable"
    end
    if sweep and eligible(sweep.record, player, current) ~= sweep.actor then sweep = nil end
    if sweep == nil then
        sweep = startSweep(type(records) == "table" and records or {}, player, current)
        if sweep == nil then return false, "key_no_companion" end
    end
    local actor = sweep.actor
    local standing = call(actor, "getCurrentSquare")
    local known = nil
    local read = 0
    while sweep.index < SIDE * SIDE and read < SLICE do
        local index = sweep.index
        sweep.index = index + 1
        local dx, dy = index % SIDE - RADIUS, math.floor(index / SIDE) - RADIUS
        if dx * dx + dy * dy <= RADIUS * RADIUS then
            read = read + 1
            local x, y = sweep.cx + dx, sweep.cy + dy
            local square = U().gridSquare(x, y, sweep.z)
            local objects = square and call(square, "getWorldObjects") or nil
            for slot = 0, math.min(size(objects), 32) - 1 do
                local ids = keyIds(call(get(objects, slot), "getItem"))
                for _, id in ipairs(ids or {}) do
                    known = known or memory(player) or {}
                    if not remembered(known, id) and sameRoom(square, standing)
                        and not atCamp(x, y, sweep.z) and not playerHolds(player, id) then
                        sweep = nil
                        return announce(actor, player, id, current)
                    end
                end
            end
        end
    end
    if sweep.index >= SIDE * SIDE then sweep = nil end
    return false, "key_none_found", read
end

function Spotter.reset()
    sweep, cursor, nextLineAt = nil, 1, -math.huge
    return true
end

return Spotter
