-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local W = { buildings = {}, squares = {}, things = {}, data = {}, time = 1000, player = { x = 60, y = 100, z = 0 } }
LFPlaceTest = W

function require(name)
    if name == "LivingFellowsAPI" then return SC.API end
    return true
end

local function nativeList(values)
    return { size = function() return #values end, get = function(_, i) return values[i + 1] end,
        add = function(_, value) values[#values + 1] = value end }
end

ArrayList = { new = function() return nativeList({}) end }
function getSpecificPlayer() return W.player end
function getGameTime() return { getWorldAgeHours = function() return 25 end } end
function ZombRand(n) return (W.random or function(count) return count - 1 end)(n) end
UIFont = { FromString = function(font) return font end }
function getTextManager()
    return { MeasureStringX = function(_, _, value) return #value * 10 end,
        getFontHeight = function() return 40 end }
end
function getText(value) return (value:gsub("<br>", "\n")) end

local function key(x, y, z) return x .. ":" .. y .. ":" .. z end
function W.square(x, y, z)
    local id = key(x, y, z)
    if not W.squares[id] then
        local square = { x = x, y = y, z = z, objects = {}, edges = {} }
        square.getObjects = function() return nativeList(square.objects) end
        square.getRoom = function() return square.roomObject end
        square.isOutside = function() return square.roomObject == nil end
        square.HasStairs = function() return square.stairs == true end
        square.HasStairTopWest = function() return square.stairTopWest == true end
        square.isBlockedTo = function(_, other)
            square.edgeChecks = (square.edgeChecks or 0) + 1
            local edge = square.edges[other]
            return edge == "wall" or type(edge) == "table" and edge.locked == true
        end
        square.getDoorTo = function(_, other)
            local edge = square.edges[other]
            if type(edge) == "table" and edge.kind == "door" then return edge end
        end
        square.getWindowTo = function(_, other)
            if square.edges[other] == "window" then return other end
        end
        square.TreatAsSolidFloor = function() return not square.noFloor end
        square.has = function() return square.burned == true end
        square.isCanSee = function() return square.visible == true end
        square.AddWorldInventoryItem = function(_, item)
            W.things[#W.things + 1] = { item = item, square = square }
            if W.interrupt and W.interrupt(square) then error("test native interruption") end
            return { item = item }
        end
        W.squares[id] = square
    end
    return W.squares[id]
end

function W.house(x, y, names, options)
    local info = options or {}
    local width, height = info.width or 5, info.height or 5
    local rooms = {}
    for index, name in ipairs(names) do
        local rx, ry, rw, rh, z = x + index - 1, y, info.roomWidth or 1, info.roomHeight or height, info.z or 0
        local rect = { getX = function() return rx end, getY = function() return ry end,
            getW = function() return rw end, getH = function() return rh end }
        rooms[index] = { getName = function() return name end, getZ = function() return z end,
            getRects = function() return nativeList({ rect }) end }
        for yy = ry, ry + rh - 1 do
            for xx = rx, rx + rw - 1 do
                local square = W.square(xx, yy, z)
                square.room, square.roomObject = name, rooms[index]
            end
        end
    end
    local def = {
        x = x, y = y, x2 = x + width, y2 = y + height, visited = info.visited, stash = info.stash,
        rejected = info.rejected, id = table.concat({ x, y, x + width, y + height }, ":"),
        getX = function() return x end, getY = function() return y end,
        getX2 = function() return x + width end, getY2 = function() return y + height end,
        getMinLevel = function() return info.min or info.z or 0 end,
        getMaxLevel = function() return info.max or info.z or 0 end,
        getRooms = function() return nativeList(rooms) end,
        isHasBeenVisited = function(self) return self.visited == true end,
    }
    W.buildings[#W.buildings + 1] = def
    return def
end

local meta = {
    getBuildingAt = function(_, x, y)
        for _, def in ipairs(W.buildings) do
            if x >= def.x and x <= def.x2 and y >= def.y and y <= def.y2 then return def end
        end
    end,
    getBuildingsIntersecting = function(_, x, y, width, height, list)
        if W.startCellOnly then
            width = math.min(width, 256 - x % 256)
            height = math.min(height, 256 - y % 256)
        end
        for _, def in ipairs(W.buildings) do
            if def.x <= x + width and def.y <= y + height and x <= def.x2 and y <= def.y2 then list:add(def) end
        end
    end,
}
function getWorld() return { getMetaGrid = function() return meta end } end
StashSystem = { isStashBuilding = function(def) return def.stash == true end }
IsoFlagType = { burntOut = "burnt" }
IsoDirections = { N = "N" }

local U = SC.GameplayUtil
U.gridSquare = function(x, y, z)
    W.squareChecks = (W.squareChecks or 0) + 1
    local square = W.square(x, y, z)
    if not W.unloaded and not square.unloaded then return square end
end
U.position = function(obj) return obj.x, obj.y, obj.z end
U.isDead = function() return false end
U.isClearActorSpawnSquare = function(square)
    if square.occupied then return false, "occupied" end
    return not (square.blocked or square.noFloor), square.blocked and "furniture_occupied" or nil
end
U.isSafeSpawnSquare = U.isClearActorSpawnSquare
U.canSee = function(_, square) return W.seeAll or square.visible == true end
U.nowMs = function() return W.time end
U.config = function(name)
    if name == "factionEnabled" then return true end
    if name == "factionWakeDistance" then return 100 end
    if name == "maxCompanions" then return 16 end
    return SC.Config.get(name)
end
U.containerHasRoom = function(container) return #container.items < container.capacity end

function W.cupboard(square, capacity)
    local container = { items = {}, capacity = capacity or 10 }
    container.AddItem = function(_, item)
        container.items[#container.items + 1] = item
        W.things[#W.things + 1] = { item = item, square = square, inside = true }
        return item
    end
    square.objects[#square.objects + 1] = { getContainer = function() return container end }
    return container
end

function instanceItem(kind)
    if kind == "Base.Invalid" then return end
    local item = { kind = kind, data = {} }
    item.getFullType = function() return kind end
    item.getModData = function() return item.data end
    item.getCategory = function() return "Literature" end
    item.canBeWrite = function() return false end
    item.getContainer = function() return nil end
    item.setName = function(_, name) item.name = name end
    item.setCustomName = function() end
    return item
end

function getScriptManager()
    return { FindItem = function(_, kind)
        if kind ~= "Base.Invalid" then return { getFullName = function() return kind end } end
    end }
end

RandomizedWorldBase = { createRandomDeadBody = function(square, dir, align, blood, crawler, outfit, female)
    W.bodyDirection = dir
    assert(align and blood == 0 and crawler == 0)
    assert(dir == nil, "the body constructor should choose the direction")
    if W.noZombies then return nil end
    local body = instanceItem("body")
    body.female, body.outfit = female == 100, outfit
    body.setReanimateTime = function(_, time) body.reanimate = time end
    body.getContainer = function() return body.inventory end
    body.inventory = { items = {} }
    W.things[#W.things + 1] = { item = body, square = square }
    return body
end }
function addBloodSplat(square, count) W.things[#W.things + 1] = { blood = count, square = square } end

SC.Factions = {
    authoredHouseBlocked = function(house, owner)
        if W.owned and W.owned[house.id] and W.owned[house.id] ~= owner then return "home_claimed" end
        return house.def.rejected
    end,
    quietHome = function() return true end,
    describeLocation = function()
        return { nearestStreet = { name = "Oak St" }, distance = 5, direction = "N" }
    end,
}
SC.Oddballs = { placedDefinitions = function() return W.folk or {} end, placedWaiting = function() return true end }

ModData = {
    get = function(name) return W.data[name] end,
    add = function(name, value)
        if W.rejectWrite and W.rejectWrite(value) then return false end
        W.data[name] = value
        return true
    end,
}

SC.State = SC.State or {}
function W.addon(id, api)
    return assert(SC.API.addon { id = id, name = id, version = "1", api = api or "1.0" })
end

function W.start()
    SC.ApiNotes.bindHost()
    SC.ApiHost.bindGroups(SC.AddonGroups.binder(SC.ApiPeople13.spawnRule))
    assert(SC.ApiHost.seal())
    SC.State.active = true
    local save = SC.ApiHost.save
    SC.PreparedPlaces.bindHost(save.field("preparedPlaces", SC.PreparedPlaces.limits), function(owner)
        return not (W.absent and W.absent[owner]) and SC.ApiHost.placeOwnerPresent(owner)
    end)
    SC.AddonGroups.bindManualHost(save.field("manualGroups", SC.AddonGroups.manualLimits))
    SC.Notes.start()
    SC.PreparedPlaces.start()
    SC.AddonGroups.startManual()
    SC.ApiHost.startRuntime({ lowestStockPriority = function() return 2 end,
        register = function(_, _, _, callback) W.deliver = callback return true end,
        unregister = function() W.deliver = nil return true end }, { preciseNowMs = function() return 0 end })
    SC.Lifecycle.notify("persistence-after-restore")
    save.reachReady()
end

function W.drain()
    for _ = 1, 20 do
        if not W.deliver then return end
        local _, _, more = W.deliver(nil, 1000)
        if not more then return end
    end
end

function W.pulse()
    W.time, W.squareChecks = W.time + 3000, 0
    SC.PreparedPlaces.pulse(W.time)
    assert(W.squareChecks <= 128, "prepared places exceeded the square budget")
    W.drain()
end

function W.reload()
    SC.PreparedPlaces.reset()
    SC.PlaceBuildings.reset()
    SC.AddonGroups.resetManual()
    SC.PlacedSites.reset()
    SC.PreparedPlaces.start()
    SC.AddonGroups.startManual()
end
