-- Persistent named visitor lifecycles. Live references and route cursors are
-- session-local; the save lane owns the schedule and exact native identities.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.Custody then require "SCCustody" end
local Custody = SC.Custody
local WorkChecks = SC.CustodyWorkChecks

if not Custody.registered("trader-key", "SCTraderVisits") then
    Custody.claim {
        name = "trader-key", owner = "SCTraderVisits", marks = { "LF_TraderKey" },
        check = WorkChecks.traderKeyMarked,
    }
end
if not SC.SaveSections and type(require) == "function" then require "SCSaveSections" end
SC.TraderVisits = SC.TraderVisits or {}
local Visits = SC.TraderVisits

local order = { "hester", "errol", "dovie" }
local known = { hester = true, errol = true, dovie = true, clovis = true }
local drivers = { hester = true, errol = true }
local phases = { planning = true, spawning = true, approaching = true,
    parking = true, trading = true, leaving = true, retry = true }
local rays = { {1,0}, {0,1}, {-1,0}, {0,-1}, {1,1}, {-1,1}, {-1,-1}, {1,-1} }
local state, live
local function fresh()
    return { version = 1, serial = 0, rotation = 1, wagonNumber = 0,
        profiles = {}, notices = {} }
end
state, live = fresh(), {}

local function U() return SC.GameplayUtil end
local function call(object, name, ...)
    return (U().call(object, name, ...))
end
local function number(value)
    return type(value) == "number" and value == value
        and value > -math.huge and value < math.huge
end
local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end
local function point(value)
    if not value then return nil end
    if type(value) == "table" and number(value.x) and number(value.y) then
        return { x = value.x, y = value.y, z = value.z or 0 }
    end
    local x, y, z = U().position(value)
    if number(x) and number(y) and number(z) then return { x = x, y = y, z = z } end
end
local function distance(a, b)
    if not a or not b or a.z ~= b.z then return math.huge end
    return (a.x - b.x)^2 + (a.y - b.y)^2
end
local function squareAt(location)
    if location then return U().gridSquare(math.floor(location.x),
        math.floor(location.y), location.z) end
end
local function offscreen(location)
    return location and location.z == 0 and SC.TaxiService
        and SC.TaxiService.outsideRoadsideViews(location.x, location.y) == true
end
local function validFloor(square)
    return square and U().isClearActorSpawnSquare(square) == true
        and call(square, "isOutside") == true
end
local function chance(n)
    return type(ZombRand) == "function" and ZombRand(n) or math.random(0,n-1)
end
local function clock()
    local game = type(getGameTime) == "function" and getGameTime() or nil
    local hour = call(game, "getWorldAgeHours")
    local daylight = call(game, "getTimeOfDay")
    return hour, number(daylight) and daylight >= 8 and daylight < 17
end
local function getPlayerActor()
    if type(getSpecificPlayer) == "function" then return getSpecificPlayer(0) end
    if type(getPlayer) == "function" then return getPlayer() end
end
local function profile(id)
    state.profiles[id] = state.profiles[id] or {}
    return state.profiles[id]
end
local function recordOf(actor)
    local id = actor and SC.Registry.idOf(actor)
    return id and SC.Registry.byId(id)
end
local function markActor(actor, traderId)
    local data = call(actor, "getModData")
    if type(data) ~= "table" then return false end
    data.LF_TraderId = traderId
    return data.LF_TraderId == traderId
end
local function vehicleMarker(car)
    local data = call(car, "getModData")
    return type(data) == "table" and data.LF_TraderVehicle or nil
end
local function exactCar(car, carData, traderId)
    if not car or not carData then return false end
    local marker = vehicleMarker(car)
    return type(marker) == "table" and marker.traderId == traderId
        and marker.token == carData.token and call(car,"getScriptName") == carData.script
        and tonumber(call(car,"getSqlId")) == carData.sqlId
end
local function resolveCar(visit)
    local owned = state.profiles[visit.traderId]
    owned = owned and owned.car
    if owned then
        local car = SC.Vehicle.loadedBySqlId(owned.sqlId)
        if exactCar(car, owned, visit.traderId) then return car, owned end
    end
    return nil, owned
end

function Visits.active() return state.active end
function Visits.actor(visit)
    visit = visit or state.active
    local record = visit and visit.actorId and SC.Registry.byId(visit.actorId)
    local actor = record and record.actor
    if actor and call(actor, "isDead") == false and Visits.isActor(actor) then return actor end
end
function Visits.isActor(actor)
    local data = actor and call(actor, "getModData")
    return type(data) == "table" and known[data.LF_TraderId] == true
end
function Visits.retainsActor(id)
    local visit = state.active
    if visit and id and visit.actorId == id then return true end
    return live.spawnTicket ~= nil and id and live.spawnTicket.id == id or false
end
-- Trade rollback may outlive a visit while an exact merchant is archived.
function Visits.retainsTradeOwner(id)
    if type(id) ~= "string" or id == "" or not SC.Registry.isValidId(id) then return false end
    local visit = state.active
    local traderId = visit and visit.actorId == id and visit.traderId or nil
    if not traderId then
        for key, owned in pairs(state.profiles) do
            if not owned.dead and owned.actorData and owned.actorData.id == id then
                traderId = key
                break
            end
        end
    end
    local owned = traderId and state.profiles[traderId]
    if not traderId or owned and owned.dead then return false end
    local record = SC.Registry.byId(id)
    local actor = record and record.actor
    if not actor then return true end
    local data = call(actor, "getModData")
    return type(data) == "table" and data.LF_TraderId == traderId
        and call(actor, "isDead") == false
end
function Visits.ownsVehicle(car)
    local marker = car and vehicleMarker(car)
    if type(marker) == "table" and known[marker.traderId] and type(marker.token) == "string" then
        return true
    end
    local sql = car and tonumber(call(car,"getSqlId"))
    local script = car and call(car,"getScriptName")
    if sql and sql > 0 then
        for _, owned in pairs(state.profiles) do
            if owned.car and owned.car.sqlId == sql and owned.car.script == script then return true end
        end
    end
    return false
end
function Visits.mayDrive(actor, car)
    if not Visits.ownsVehicle(car) then return true end
    local visit = state.active
    local owned = visit and state.profiles[visit.traderId]
    if visit and owned and not owned.dead and Visits.actor(visit) == actor
        and exactCar(car, owned.car, visit.traderId) then return true end
    return false, "trader_vehicle_reserved"
end
function Visits.isPrivateKey(item)
    local data = item and call(item, "getModData")
    return WorkChecks.traderKeyMarked(item, data)
end
local function exactKey(item, owned)
    local data = item and call(item, "getModData")
    return type(data) == "table" and data.LF_TraderKey == owned.token
        and tonumber(call(item,"getID")) == owned.keyItemId
        and tonumber(call(item,"getKeyId")) == owned.keyId
end
local function heldKey(actor, owned)
    local inv = call(actor, "getInventory")
    local items = inv and call(inv, "getItems")
    local count = items and tonumber(call(items,"size"))
    if not count then return nil end
    for index = 0, count - 1 do
        local item = call(items, "get", index)
        if exactKey(item, owned) then return item, inv end
    end
end
local function keyPocketed(actor, car, owned)
    local current, checked = U().call(car,"getCurrentKey")
    return checked and current == nil and call(car,"isKeysInIgnition") == false
        and owned and owned.keyIssued == true and heldKey(actor,owned) ~= nil
end
local function issueKey(actor, car, owned)
    if owned.keyIssued then return keyPocketed(actor, car, owned) end
    local inv = call(actor, "getInventory")
    local create = inv and call(car, "createVehicleKey")
    local data = create and call(create,"getModData")
    local itemId = create and tonumber(call(create,"getID"))
    local keyId = create and tonumber(call(create,"getKeyId"))
    if not itemId or not keyId or keyId ~= tonumber(call(car,"getKeyId"))
        or type(data) ~= "table" then return false end
    data.LF_TraderKey = owned.token
    -- Commit the identity before inventory insertion. A failed insertion holds
    -- this visit rather than minting a second physical key.
    owned.keyItemId, owned.keyId, owned.keyIssued = itemId, keyId, true
    local item = call(inv,"AddItem",create)
    -- Reserved-seat authority stays independent of the native key spawn flag.
    return item == create and keyPocketed(actor,car,owned)
end
local function engineOff(car)
    if SC.Vehicle.isStationary(car) ~= true then return false end
    if call(car,"isEngineRunning") ~= false or call(car,"isEngineStarted") == true then
        call(car,"shutOff")
    end
    return call(car,"isEngineRunning") == false and call(car,"isEngineStarted") ~= true
end
local function recoverPocketed(actor,car,owned)
    if keyPocketed(actor,car,owned) then return true end
    local stuck = call(car,"getCurrentKey")
    if not exactKey(stuck,owned) or not engineOff(car) then return false end
    if call(car,"getCharacter",0) == actor then
        call(car,"setKeysInIgnition",false)
    elseif call(actor,"getVehicle") == nil then
        SC.Vehicle.recoverDriverKeyAfterExit(actor,owned.sqlId)
    end
    return keyPocketed(actor,car,owned)
end
local function setDoors(car, locked, justSeat)
    local count = tonumber(call(car,"getMaxPassengers"))
    if not count or count < 1 or count > 16 then return false end
    local changed = 0
    for seat = 0, count - 1 do
        if justSeat == nil or seat == justSeat then
            local part = call(car,"getPassengerDoor",seat)
            local door = part and call(part,"getDoor")
            if door then
                call(door,"setOpen",false)
                call(door,"setLocked",locked)
                if call(door,"isLocked") ~= locked or call(door,"isOpen") ~= false then return false end
                call(car,"transmitPartDoor",part)
                changed = changed + 1
            end
        end
    end
    return changed > 0
end
local function driveDoor(car)
    if not Vector3f then return nil end
    local outside = call(car,"getPassengerPosition",0,"outside")
    local world = outside and call(car,"getPassengerPositionWorldPos",outside,Vector3f.new())
    local x,y = world and call(world,"x"), world and call(world,"y")
    if not number(x) or not number(y) then return nil end
    local best,gap
    for dy = -1, 1 do
        for dx = -1, 1 do
            local square = U().gridSquare(math.floor(x)+dx, math.floor(y)+dy, 0)
            if validFloor(square) then
                local dist = call(car,"getEnterSeatDistance",0,square:getX()+.5,square:getY()+.5)
                if number(dist) and dist >= 0 and dist <= 2.56 and (not gap or dist < gap) then
                    best,gap = square,dist
                end
            end
        end
    end
    return best
end
-- Native vehicle simulation can stall at the outer edge of loaded square
-- data. An active split-screen companion, including Base Watch, also streams.
function Visits.acceptRoadPoint(location)
    if not location or type(getSpecificPlayer) ~= "function" then return false end
    for index = 0,3 do
        local observer = point(getSpecificPlayer(index))
        if observer and (observer.x-location.x)^2+(observer.y-location.y)^2 <= 32*32 then
            return true
        end
    end
    return false
end
local function makeCar(visit, spec, site)
    if not Visits.acceptRoadPoint(site.spawn) or not Visits.acceptRoadPoint(site.pickup)
        or not SC.TaxiService.canMaterializeRoadsideVisit(site) then return nil end
    local square = squareAt(site.spawn)
    if not square then return nil end
    local success, car = pcall(addVehicleDebug,spec.vehicleScript,site.facing,nil,square)
    if not success or not car then return nil end
    local data = call(car,"getModData")
    local sql = tonumber(call(car,"getSqlId"))
    if type(data) ~= "table" or not sql or sql <= 0
        or call(car,"getScriptName") ~= spec.vehicleScript then return nil end
    local owned = { sqlId = sql, script = spec.vehicleScript, token = visit.id .. ":car" }
    data.LF_TraderVehicle = { traderId = visit.traderId, token = owned.token }
    profile(visit.traderId).car = owned
    local tank = call(car,"getPartById","GasTank")
    local capacity = tank and tonumber(call(tank,"getContainerCapacity"))
    if capacity and capacity > 0 then call(tank,"setContainerContentAmount",capacity*.8) end
    local battery = call(car,"getBattery")
    local cell = battery and call(battery,"getInventoryItem")
    if cell then call(cell,"setCurrentUsesFloat",1) end
    if number(spec.vehicleHue) then
        if visit.traderId == "hester" then call(car,"setColorHSV",spec.vehicleHue,.24,.79)
        else call(car,"setColorHSV",spec.vehicleHue,.46,.45) end
        call(car,"transmitColorHSV")
    end
    if not setDoors(car,true) or not capacity or not cell then return nil end
    return car, owned
end
local function census(visit, actor, player)
    local record = recordOf(actor)
    if not record or not record.runtime then return false,false end
    local snapshot = SC.Senses.snapshot(actor,player,record.runtime)
    if not snapshot then return false,false end
    local close = (snapshot.closeThreatCount or 0) > 0
        or (snapshot.immediateCount or 0) > 0 or snapshot.humanThreat ~= nil
    local nearest = snapshot.nearestThreat
    local unsafe = close or (nearest and distance(point(nearest.actor or nearest.zombie),
        point(actor)) <= 144) or false
    return SC.Senses.isCompleteObservation(snapshot) == true and not unsafe, unsafe
end
local function nearby(player, actor)
    if not player or not actor or call(player,"getVehicle") ~= nil
        or call(actor,"getVehicle") ~= nil then return false end
    return U().distance(player,actor) <= SC.TraderCatalog.tradeDistance
        and U().canSee(player,actor) == true
end
function Visits.tradeActor(player, actor)
    local visit = state.active
    if not visit or visit.phase ~= "trading" or Visits.actor(visit) ~= actor
        or not nearby(player,actor) then return nil, "trader_not_available" end
    local hour = clock()
    if not number(hour) or hour >= visit.openUntilHour then return nil, "trader_visit_ended" end
    local safe = census(visit,actor,player)
    if not safe then return nil, "trader_area_unsafe" end
    if drivers[visit.traderId] then
        local car, owned = resolveCar(visit)
        if not car or SC.Vehicle.isStationary(car) ~= true or not keyPocketed(actor,car,owned) then
            return nil, "trader_key_not_secure"
        end
    end
    return visit
end


local function closeTrade(visit)
    if SC.TraderTradeUI then SC.TraderTradeUI.closeFor(visit) end
end
local function archive(visit, hour)
    if not SC.TraderSocial then return end
    local pending = SC.TraderSocial.archive(visit,hour)
    if pending then
        state.notices[#state.notices+1] = pending
        if #state.notices > 4 then table.remove(state.notices,1) end
    end
end
local function clearActive(visit, hour, retry)
    closeTrade(visit)
    if retry and not visit.retried and visit.traderId ~= "clovis" then
        visit.phase, visit.retryDay, visit.retried = "retry", math.floor(hour/24)+1, true
        visit.actorData, visit.actorId, visit.manifest = nil, nil, nil
        visit.stop, visit.spawn, visit.openUntilHour = nil, nil, nil
        visit.retiring, visit.stockCleared, visit.wasSeated = nil, nil, nil
        visit.retireByFoot, visit.retryAfterLeave = nil, nil
        visit.departure, visit.departureFoot, visit.departureStarted = nil, nil, nil
        visit.departurePrevious, visit.departureBacktracked = nil, nil
        live = {}
        return
    end
    archive(visit,hour)
    if visit.traderId == "clovis" then state.clovisReadyAt = hour + 240
    else state.nextCampHour = hour + (7 + chance(8))*24 end
    state.active, live = nil, {}
end
local function startVisit(id, origin, hour, baseId, slot)
    state.serial = state.serial+1
    local visit = { id = "trader-"..state.serial, traderId = id,
        phase = "planning", startDay = math.floor(hour/24), origin = origin,
        baseId = baseId, rotation = slot, startedHour = hour,
        wagonNumber = state.wagonNumber + (id == "errol" and 1 or 0) }
    state.active, live = visit, {}
end
local function camping(base)
    if not base or not base.id then return nil end
    local core = point(base.core)
    if core and core.z == 0 then
        return { x = math.floor(core.x), y = math.floor(core.y), z = 0 }
    end
end
local function insideCamp(base, origin)
    if not base then return false end
    if SC.BaseLife.isInside and SC.BaseLife.isInside(origin) == true then return true end
    return distance(origin,camping(base)) < 3600
end
local function settleSchedule(base, origin, player, hour, daylight)
    local baseId = origin and base.id or nil
    if state.baseId ~= baseId then
        state.baseId = baseId
        state.nextCampHour = baseId and (hour + (7+chance(8))*24) or nil
    end
    if not daylight then return end
    if origin and state.nextCampHour and hour >= state.nextCampHour
        and squareAt(origin) then
        local slot = state.rotation
        for _ = 1, #order do
            local id = order[slot]
            local owned = state.profiles[id]
            local nextSlot = slot % #order + 1
            if not owned or not owned.dead then
                state.rotation = nextSlot
                startVisit(id,origin,hour,baseId,slot)
                return
            end
            slot = nextSlot
        end
        state.nextCampHour = hour + (7+chance(8))*24
    end
    local location = point(player)
    local day = math.floor(hour/24)
    if day < 21 or (state.clovisReadyAt or 0) > hour or state.clovisRollDay == day
        or (state.profiles.clovis and state.profiles.clovis.dead)
        or not location or location.z ~= 0 or insideCamp(base,location)
        or not SC.TaxiService.isRoadsideSquare(math.floor(location.x),math.floor(location.y)) then return end
    state.clovisRollDay = day
    if chance(100) < 20 then
        startVisit("clovis",{ x=math.floor(location.x), y=math.floor(location.y),z=0 },hour)
    end
end
local function footSquare(origin, first, last, requireOffscreen, requireRoad, avoid)
    if not origin then return nil end
    for radius = first,last,3 do
        for _, ray in ipairs(rays) do
            local location = { x=math.floor(origin.x)+ray[1]*radius,
                y=math.floor(origin.y)+ray[2]*radius,z=0 }
            if (not avoid or distance(location,avoid) > 225)
                and (not requireOffscreen or offscreen(location))
                and (not requireRoad or SC.TaxiService.isRoadsideSquare(location.x,location.y))
                and validFloor(squareAt(location)) then return location end
        end
    end
end
local function planFoot(visit)
    local road = visit.traderId == "clovis"
    -- The walker may take a non-road approach to camp. Click is always
    -- encountered on the existing road, at a checked exterior location.
    local stop = footSquare(visit.origin,road and 4 or 7,road and 16 or 19,false,road)
    local spawn = stop and footSquare(stop,24,60,true,road)
    if not stop or not spawn then return false end
    visit.stop, visit.spawn = stop,spawn
    visit.phase = "spawning"
    return true
end
local function planFallback(visit)
    local dovie = state.profiles.dovie
    if dovie and dovie.dead then return false end
    local intended = visit.traderId
    visit.traderId = "dovie"
    if planFoot(visit) then
        visit.wagonNumber = state.wagonNumber
        return true
    end
    visit.traderId = intended
    return false
end
local function plan(visit, hour)
    local owned = profile(visit.traderId)
    if owned.dead then clearActive(visit,hour,false) return end
    if not drivers[visit.traderId] then
        if not planFoot(visit) then clearActive(visit,hour,true) end
        return
    end
    local car, ownership = resolveCar(visit)
    if ownership and not car then
        -- An unresolved native vehicle stays protected. The walking service
        -- can still make this camp visit without issuing any duplicate keys.
        if not planFallback(visit) then clearActive(visit,hour,true) end
        return
    end
    local site, _, search = SC.TaxiService.planRoadsideVisit(visit.origin,car,
        live.search,Visits.acceptRoadPoint)
    live.search = search
    if not site and search then return end
    if not site then
        if not planFallback(visit) then clearActive(visit,hour,true) end
        return
    end
    if not car then car = makeCar(visit,SC.TraderCatalog.get(visit.traderId),site) end
    if not car then clearActive(visit,hour,true) return end
    visit.stop, visit.spawn = point(site.pickup),point(site.spawn)

    visit.phase = "spawning"
end
local function capture(visit,actor)
    local record = recordOf(actor)
    if not record then return nil, "trader_record_missing" end
    return SC.Persistence.captureRecord(record,nil,
        { preserveNativeIds=true,merchantId=visit.traderId })
end
local function getSpawnSite(visit)
    local saved = visit.actorData
    if drivers[visit.traderId] then
        local car = resolveCar(visit)
        if not car then return nil end
        if not saved and not offscreen(point(car)) then return nil end
        if not saved or visit.wasSeated then return driveDoor(car) end
    end
    if saved then
        local at = point(saved.position)
        local square = squareAt(at)
        if validFloor(square) then return square end
        local alternative = at and footSquare(at,1,4,false,false)
        return squareAt(alternative)
    end
    local square = squareAt(visit.spawn)
    if validFloor(square) and offscreen(visit.spawn) then return square end
end
local function spawn(visit)
    local actor = Visits.actor(visit)
    if actor then return actor end
    local spec = SC.TraderCatalog.get(visit.traderId)
    if not spec then return nil, "trader_catalog_missing" end
    local owned = profile(visit.traderId)
    local saved = visit.actorData or owned.actorData
    if live.spawnTicket then
        local result, why = SC.Actor.pollSpawn(live.spawnTicket)
        if not result and why == "spawn_pending" then return nil,why end
        live.spawnTicket = nil
        if not result then return nil,why end
        if saved then
            local ready, reason = SC.Persistence.finishRestoredActor(result,saved)
            if ready == false then return nil,reason end
        end
        actor = result
    else
        local square = getSpawnSite(visit)
        if not square then return nil,"spawn_site_unavailable" end
        if saved then
            local restored, reason, ticket = SC.Persistence.restoreAt(saved,square)
            if ticket then live.spawnTicket = ticket end
            if not restored then return nil,ticket and "spawn_pending" or reason end
            actor = restored
        else
            local ticket, reason = SC.Actor.beginSpawn(square,{ id=visit.actorId,
                recruited=false,
                identity={ forename=spec.forename, surname=spec.surname,
                    gender=spec.female and "female" or "male", visualSeed=53000+visit.wagonNumber,
                    outfit=spec.outfit },
                initialize = function(created) return markActor(created,visit.traderId) end })
            if not ticket then return nil,reason end
            live.spawnTicket = ticket
            return nil,"spawn_pending"
        end
    end
    if not markActor(actor,visit.traderId) then return nil,"trader_marker_missing" end
    visit.actorId = SC.Registry.idOf(actor)
    if not visit.actorId then return nil,"trader_registration_missing" end
    live.actor = actor
    if owned.pendingStock then
        if SC.Lifecycle.has("actor-transfer") and SC.Lifecycle.call("actor-transfer", actor, getPlayerActor()) ~= true then
            return actor,"deferred_trader_trade_recovery_pending"
        end
        local cleared,why = SC.TraderCatalog.clearStock(actor,owned.pendingStock)
        if not cleared then return actor,why or "deferred_trader_stock_cleanup_pending" end
        owned.pendingStock = nil
    end
    if not visit.manifest and visit.phase ~= "leaving" then
        visit.renewing = owned.equipped == true
        local installed, why = SC.TraderCatalog.install(actor,visit)
        visit.renewing = nil
        if not installed then return actor, why or "trader_stock_install_failed" end
        owned.equipped = true
        if visit.traderId == "errol" then state.wagonNumber = visit.wagonNumber end
    end
    visit.actorData = nil
    if drivers[visit.traderId] and visit.phase ~= "leaving" then
        local car, carData = resolveCar(visit)
        if not car then return actor,"trader_vehicle_unavailable" end
        if not (visit.wasSeated and carData.keyIssued) then
            local ready
            if carData.keyIssued then ready = recoverPocketed(actor,car,carData)
            else ready = issueKey(actor,car,carData) end
            if not ready then return actor,"trader_key_unavailable" end
        end
    end
    return actor
end
local function board(actor, car, carData)
    if call(car,"getCharacter",0) == actor and call(actor,"getVehicle") == car then
        return true
    end
    if not recoverPocketed(actor,car,carData) or not setDoors(car,false,0) then return false end
    local intent = SC.Vehicle.preflightDriver(actor,car)
    local ready = intent and SC.Driving.takeWheel(actor,car,{ preflight=intent })
    local locked = setDoors(car,true)
    return ready == true and locked and call(car,"getCharacter",0) == actor
end
local function parkAndPocket(actor,car,carData)
    if not engineOff(car) then return false end
    if call(actor,"getVehicle") == car then
        -- Follow the stock ignition action while the owner is in seat zero.
        -- The same item may still require native recovery after exit.
        recoverPocketed(actor,car,carData)
        if not setDoors(car,false,0) then return false end
        local exited = SC.Vehicle.exit(actor, car, 0, { traderId=carData.token })
        if exited ~= true then
            setDoors(car,true)
            return false
        end
    end
    -- Native exit can complete before a door accepts its lock operation.
    -- Keep parking until the whole vehicle is verified closed and locked.
    if call(actor,"getVehicle") ~= nil or not setDoors(car,true) then return false end
    return recoverPocketed(actor,car,carData)
end
local function walk(actor, target, current)
    if not target then return false end
    if distance(point(actor),target) <= 6.25 then return true end
    if (live.nextWalkAt or 0) > current then return false end
    local square = squareAt(target)
    if not validFloor(square) then return false end
    live.lastWalk,live.nextWalkAt = target,current+2400
    SC.Navigation.request(actor,square,"walk",{ action="trader_walk",arrivalDistance=2 })
    return false
end
local function drive(actor, goal, access)
    if not goal then return false,true,"trader_road_goal_missing" end
    if not live.driveLeg then
        local started,reason = SC.Driving.drive(actor,goal,{ speedKmh=20,cornerSpeedScale=2,
            roadAccessEntry=access, blockWaitMs=6000 })
        if started == true then live.driveLeg = goal end
        return false,started ~= true,reason
    end
    local job = SC.Driving.jobStatus(actor)
    local arrived = job and job.result == "arrived"
    if arrived or not job or job.result == "failed" or job.result == "interrupted"
        or job.owned == false then
        local released,reason = SC.Driving.release(actor,"trader_road_leg_finished")
        if released ~= true then return false,false,reason end
        live.driveLeg = nil
        local why = job and (job.routeFailureReason or job.reason)
        if why and job.detail then why = why .. "/" .. tostring(job.detail) end
        return arrived == true,arrived ~= true,why
    end
    return false,false
end
local function leave(visit,actor,player,hour,retry,reason)
    if visit.phase == "leaving" then return end
    closeTrade(visit)
    if visit.phase == "trading" and SC.TraderSocial and actor then
        SC.TraderSocial.bark(visit,actor,"withdrawal",player)
    end
    if actor then
        SC.Navigation.cancel(actor,"trader_departure")
        if live.driveLeg then SC.Driving.release(actor,"trader_approach_ended") end
    end
    live.driveLeg = nil
    visit.phase,visit.departureStarted,visit.retryAfterLeave = "leaving",hour,retry == true
    visit.reason = reason and tostring(reason):sub(1,180) or nil
    live.nextWalkAt,live.lastWalk = nil,nil
end
local function emptyCargoAndSeats(car)
    local seats,parts = tonumber(call(car,"getMaxPassengers")),tonumber(call(car,"getPartCount"))
    if not seats or seats < 1 or seats > 16 or not parts or parts < 1 or parts > 160 then
        return false
    end
    for seat = 0,seats-1 do
        local occupant, checked = U().call(car,"getCharacter",seat)
        if not checked or occupant then return false end
    end
    for index = 0,parts-1 do
        local part = call(car,"getPartByIndex",index)
        if not part then return false end
        local container, checked = U().call(part,"getItemContainer")
        if not checked then return false end
        if container then
            local items = call(container,"getItems")
            if not items or call(items,"size") ~= 0 then return false end
        end
    end
    return true
end
local function retireCar(visit,actor,player)
    if not drivers[visit.traderId] then return end
    local car,carData = resolveCar(visit)
    if not car or not offscreen(point(car)) or SC.Vehicle.isStationary(car) ~= true
        or not keyPocketed(actor,car,carData) or not emptyCargoAndSeats(car)
        or type(removeVehicle) ~= "function" then return end
    -- The old key is inert only after the stock call confirms this particular
    -- SQL vehicle has actually left the world. Until then we retain custody.
    local called, removed = pcall(removeVehicle,player,car)
    if not called or removed == false or call(car,"isRemovedFromWorld") ~= true
        or SC.Vehicle.loadedBySqlId(carData.sqlId) ~= nil then return end
    local key,inventory = heldKey(actor,carData)
    if key then call(inventory,"Remove",key) end
    profile(visit.traderId).car = nil
end
local function finishRetirement(visit,actor,hour)
    if actor and SC.Actor.remove(actor) ~= true then return false end
    profile(visit.traderId).actorData = visit.actorData
    clearActive(visit,hour,visit.retryAfterLeave)
    return true
end
local function retire(visit,actor,player,hour)
    if call(actor,"getVehicle") ~= nil or not offscreen(point(actor)) then return false end
    if SC.Lifecycle.has("actor-transfer") and SC.Lifecycle.call("actor-transfer", actor, player) ~= true then return false end
    if visit.manifest and not visit.stockCleared then
        if not SC.TraderCatalog.clearStock(actor,visit) then return false end
        visit.stockCleared = true
    end
    retireCar(visit,actor,player)
    local saved = capture(visit,actor)
    if not saved then return false end
    visit.actorData,visit.retiring = saved,true
    visit.wasSeated = false
    finishRetirement(visit,actor,hour)
    return true
end
local function walkOut(visit,actor,player,hour,current)
    if retire(visit,actor,player,hour) then return end
    if not visit.departureFoot or not offscreen(visit.departureFoot)
        or not validFloor(squareAt(visit.departureFoot)) then
        local original = visit.spawn
        visit.departureFoot = offscreen(original) and validFloor(squareAt(original)) and original
            or footSquare(point(actor),24,60,true,false,point(player))
    end
    if visit.departureFoot then walk(actor,visit.departureFoot,current) end
end
local function depart(visit,actor,player,hour,current)
    if not drivers[visit.traderId] then walkOut(visit,actor,player,hour,current) return end
    local car,carData = resolveCar(visit)
    if not car then
        local seated = call(actor,"getVehicle")
        if seated and call(seated,"isRemovedFromWorld") == true then
            SC.Vehicle.releaseUnloadedSeat(actor)
        end
        walkOut(visit,actor,player,hour,current)
        return
    end
    local position = point(car)
    local safe = census(visit,actor,player)
    if not visit.retireByFoot and call(actor,"getVehicle") == nil then
        if offscreen(position) then
            visit.retireByFoot = true
            walkOut(visit,actor,player,hour,current)
            return
        end
        local door = driveDoor(car)
        if not door or not recoverPocketed(actor,car,carData) then
            visit.retireByFoot = true
        elseif not board(actor,car,carData) then
            walk(actor,point(door),current)
            return
        end
    end
    if call(actor,"getVehicle") ~= car then walkOut(visit,actor,player,hour,current) return end
    if offscreen(position) and distance(position,visit.stop) >= 400 then
        SC.Driving.release(actor,"trader_departure_offscreen")
        if safe and parkAndPocket(actor,car,carData) then
            visit.retireByFoot = true
            retire(visit,actor,player,hour)
        end
        return
    end
    local goal = visit.departure
    if not goal or live.replanDeparture then
        if live.nextDepartureAt and current < live.nextDepartureAt then return end
        live.nextDepartureAt = current+4500
        local backtrack, access
        goal,backtrack,access = SC.TaxiService.departureGoal(car,{
            pickup=visit.spawn,dropoff=visit.stop,departureGoal=visit.departure,
            departurePreviousGoal=visit.departurePrevious,
            departureBacktracked=visit.departureBacktracked,
        })
        if not goal and not visit.departure then goal = visit.spawn end
        visit.departurePrevious,visit.departure = visit.departure,goal
        visit.departureBacktracked = visit.departureBacktracked or backtrack == true
        live.departureAccess,live.replanDeparture = access,nil
    end
    local reached,failed = drive(actor,goal,live.departureAccess)
    if reached or failed then
        live.departureLegs = (live.departureLegs or 0)+1
        live.replanDeparture = true
        if (live.departureLegs >= 3 or not goal) and safe
            and parkAndPocket(actor,car,carData) then
            visit.retireByFoot = true
        end
    end
end
local function arrive(visit,actor,player,hour,current)
    local car,carData
    if drivers[visit.traderId] then
        car,carData = resolveCar(visit)
        if not car then leave(visit,actor,player,hour,true) return end
    end
    if visit.phase == "approaching" then
        if car then
            if not board(actor,car,carData) then
                local door = driveDoor(car)
                if door then walk(actor,point(door),current) end
                return
            end
            local reached,failed,reason = drive(actor,visit.stop)
            if failed then leave(visit,actor,player,hour,true,reason or "arrival_drive_failed") return end
            if not reached then return end
        elseif not walk(actor,visit.stop,current) then return end
        visit.phase = "parking"
    end
    local safe, unsafe = census(visit,actor,player)
    if unsafe then leave(visit,actor,player,hour,true,"arrival_unsafe") return end
    if not safe or (car and not parkAndPocket(actor,car,carData)) then return end
    SC.Navigation.cancel(actor,"trader_open_for_business")
    visit.phase,visit.openUntilHour = "trading",hour+2
end
function Visits.onActorDeath(actor)
    if not Visits.isActor(actor) then return false end
    local id = SC.Registry.idOf(actor)
    local traderId = call(actor,"getModData").LF_TraderId
    local owned = profile(traderId)
    if owned.dead then return true end
    local visit = state.active
    if not visit or visit.traderId ~= traderId or (visit.actorId and visit.actorId ~= id) then return false end
    owned.dead,owned.actorData,owned.pendingStock = true,nil,nil
    if owned.car then
        local car = resolveCar(visit)
        if car then
            SC.Driving.release(actor,"trader_driver_dead")
            call(car,"shutOff")
            recoverPocketed(actor,car,owned.car)
            setDoors(car,true)
        end
        local key, inventory = heldKey(actor,owned.car)
        if key then call(inventory,"Remove",key) end
    end
    local hour = clock()
    clearActive(visit,number(hour) and hour or 0,false)
    return true
end
local function tickNotices(player, current, hour)
    if not SC.TraderSocial then return end
    for index = #state.notices,1,-1 do
        local notice = state.notices[index]
        SC.TraderSocial.tick(notice,nil,player,current,hour)
        if not SC.TraderSocial.pending(notice,hour) then table.remove(state.notices,index) end
    end
end
-- A cold reopen may load somewhere else while a previously active trader's
-- square or car stays unloaded. End the elapsed appointment without spawning
-- the actor at an unchecked square or throwing away a physical stock ledger.
local function archiveUnloadedVisit(visit,base,hour,daylight)
    if not visit.actorData or not visit.actorId or live.spawnTicket then return false end
    local record = SC.Registry.byId(visit.actorId)
    if record and record.actor then return false end
    local abandoned = visit.baseId and (not base or base.id ~= visit.baseId)
    local ended = visit.phase == "leaving"
        or visit.phase == "trading" and (not daylight or hour >= visit.openUntilHour)
    local approachExpired = (visit.phase == "spawning" or visit.phase == "approaching"
        or visit.phase == "parking") and (not daylight or hour - visit.startedHour > 2)
    if not abandoned and not ended and not approachExpired then return false end

    local owned = profile(visit.traderId)
    owned.actorData = visit.actorData
    if visit.manifest and not visit.stockCleared then
        owned.pendingStock = { id=visit.id, traderId=visit.traderId,
            startDay=visit.startDay, wagonNumber=visit.wagonNumber, manifest=copy(visit.manifest) }
    end
    local retry = not abandoned and (approachExpired or visit.retryAfterLeave)
    clearActive(visit,hour,retry)
    return true
end

function Visits.tick(current)
    if not SC.TraderCatalog or not SC.TaxiService or not SC.BaseLife then return end
    current = number(current) and current or U().nowMs()
    if (live.nextTick or 0) > current then return end
    live.nextTick = current+325
    local hour,daylight = clock()
    if not number(hour) then return end
    local player = getPlayerActor()
    if not player or call(player,"isDead") ~= false then return end
    tickNotices(player,current,hour)
    local base = SC.BaseLife.active()
    local origin = camping(base)
    local visit = state.active
    if not visit then settleSchedule(base,origin,player,hour,daylight) return end
    if visit.phase == "retry" then
        if not origin or visit.baseId ~= base.id then clearActive(visit,hour,false)
        elseif daylight and math.floor(hour/24) >= visit.retryDay then
            visit.phase,visit.startedHour,visit.startDay = "planning",hour,math.floor(hour/24)
            visit.origin,visit.reason = origin,nil
        end
        return
    end
    if visit.phase == "planning" then
        if not daylight then clearActive(visit,hour,true) else plan(visit,hour) end
        return
    end
    if visit.actorId then
        local record = SC.Registry.byId(visit.actorId)
        if record and record.actor and call(record.actor,"isDead") == true then
            Visits.onActorDeath(record.actor)
            return
        end
    end
    if visit.retiring and visit.actorData then
        local record = SC.Registry.byId(visit.actorId)
        finishRetirement(visit,record and record.actor,hour)
        return
    end
    if archiveUnloadedVisit(visit,base,hour,daylight) then return end
    local actor, problem = spawn(visit)
    if not actor then
        if problem ~= "spawn_pending" and hour - visit.startedHour > 2
            and not visit.actorData then clearActive(visit,hour,true) end
        return
    end
    if problem then leave(visit,actor,player,hour,true,problem) end
    if SC.ZombieAttack and SC.ZombieAttack.isGrabbed(actor) then
        leave(visit,actor,player,hour,true,"trader_grabbed")
        return
    end
    if visit.phase == "spawning" then visit.phase = "approaching" end
    if visit.phase == "approaching" or visit.phase == "parking" then
        if not daylight or hour - visit.startedHour > 2
            or (visit.baseId and (not base or base.id ~= visit.baseId)) then
            local reason = not daylight and "arrival_after_dark"
                or hour - visit.startedHour > 2 and "arrival_timeout" or "camp_changed"
            leave(visit,actor,player,hour,true,reason)
        else arrive(visit,actor,player,hour,current) end
    elseif visit.phase == "trading" then
        local _,unsafe = census(visit,actor,player)
        if unsafe or not daylight or hour >= visit.openUntilHour
            or (visit.baseId and (not base or base.id ~= visit.baseId)) then
            leave(visit,actor,player,hour,unsafe,unsafe and "trading_unsafe" or "trading_closed")
        elseif SC.TraderSocial then
            SC.TraderSocial.tick(visit,actor,player,current,hour)
        end
    elseif visit.phase == "leaving" then
        depart(visit,actor,player,hour,current)
    end
end


local function whole(value, minimum, maximum)
    return number(value) and value >= minimum and value <= maximum and value == math.floor(value)
end
local function optionalTime(value)
    return value == nil or number(value) and value >= 0
end
local function coordinate(value)
    return type(value) == "table" and number(value.x) and number(value.y)
        and math.abs(value.x) < 100000 and math.abs(value.y) < 100000
        and value.z == 0
end
local function serialId(id)
    return type(id) == "string" and string.match(id,"^trader%-%d+$") ~= nil
end
local function validSocial(social, archived)
    if social == nil then return not archived end
    if type(social) ~= "table" then return false end
    if social.witnessId ~= nil and not SC.Registry.isValidId(social.witnessId) then return false end
    if not optionalTime(social.noticeExpiresAt) then return false end
    return not archived or social.witnessId ~= nil and social.noticeExpiresAt ~= nil
end
function Visits.validate(saved)
    if type(saved) ~= "table" or saved.version ~= 1
        or not whole(saved.serial,0,10000000) or not whole(saved.rotation,1,#order)
        or not whole(saved.wagonNumber,0,saved.serial)
        or type(saved.profiles) ~= "table" or type(saved.notices) ~= "table"
        or #saved.notices > 4 or not optionalTime(saved.nextCampHour)
        or not optionalTime(saved.clovisReadyAt) or not optionalTime(saved.clovisRollDay)
        or (saved.baseId ~= nil and type(saved.baseId) ~= "string") then
        return false,"invalid trader schedule"
    end
    local ids, sqlIds, normalized, activeRecord = {},{},{},nil
    for id,owned in pairs(saved.profiles) do
        if not known[id] or type(owned) ~= "table"
            or (owned.dead ~= nil and type(owned.dead) ~= "boolean") then
            return false,"invalid trader profile"
        end
        if owned.actorData then
            local clean,why = SC.Persistence.validateMerchantRecord(owned.actorData,id)
            if not clean then return false,why end
            if ids[clean.id] then return false,"duplicate trader actor" end
            ids[clean.id] = id
            normalized[id] = clean
        end
        local pending = owned.pendingStock
        if pending and (owned.dead or not owned.actorData or type(pending) ~= "table"
            or pending.traderId ~= id or not serialId(pending.id)
            or not whole(pending.startDay,0,10000000)
            or not whole(pending.wagonNumber,0,saved.wagonNumber+1)
            or not SC.TraderCatalog.validateManifest(pending)) then
            return false,"invalid deferred trader stock"
        end
        local car = owned.car
        if car then
            local spec = SC.TraderCatalog.get(id)
            if not drivers[id] or type(car) ~= "table"
                or not whole(car.sqlId,1,2147483647) or sqlIds[car.sqlId]
                or car.script ~= spec.vehicleScript
                or type(car.token) ~= "string" or not string.match(car.token,"^trader%-%d+:car$")
                or (car.keyIssued ~= nil and car.keyIssued ~= true)
                or (car.keyIssued and (not number(car.keyId) or not number(car.keyItemId))) then
                return false,"invalid trader vehicle identity"
            end
            sqlIds[car.sqlId] = id
        end
    end
    for index, notice in pairs(saved.notices) do
        if not whole(index,1,#saved.notices) or type(notice) ~= "table"
            or not serialId(notice.id) or not known[notice.traderId] or notice.phase ~= "departed"
            or not validSocial(notice.social,true) then return false,"invalid trader notice" end
    end
    local visit = saved.active
    if visit then
        if type(visit) ~= "table" or not serialId(visit.id) or not known[visit.traderId]
            or not phases[visit.phase] or not coordinate(visit.origin)
            or not whole(visit.startDay,0,10000000) or not optionalTime(visit.startedHour)
            or visit.startedHour == nil or not whole(visit.wagonNumber,0,saved.wagonNumber+1)
            or not optionalTime(visit.openUntilHour) or not optionalTime(visit.departureStarted)
            or (visit.phase == "trading" and visit.openUntilHour == nil)
            or (visit.phase == "retry" and not whole(visit.retryDay,0,10000000))
            or (visit.spawn ~= nil and not coordinate(visit.spawn))
            or (visit.stop ~= nil and not coordinate(visit.stop))
            or (visit.departure ~= nil and not coordinate(visit.departure))
            or (visit.departurePrevious ~= nil and not coordinate(visit.departurePrevious))
            or (visit.departureFoot ~= nil and not coordinate(visit.departureFoot))
            or (visit.actorId and not SC.Registry.isValidId(visit.actorId))
            or not validSocial(visit.social,false)
            or (visit.manifest and not SC.TraderCatalog.validateManifest(visit)) then
            return false,"invalid active trader visit"
        end
        local owned = saved.profiles[visit.traderId]
        if owned and owned.dead then return false,"dead trader scheduled" end
        if owned and owned.pendingStock and visit.manifest then
            return false,"overlapping trader stock"
        end
        if visit.actorData then
            local clean,why = SC.Persistence.validateMerchantRecord(visit.actorData,visit.traderId)
            if not clean then return false,why end
            if clean.id ~= visit.actorId or (ids[clean.id] and ids[clean.id] ~= visit.traderId) then
                return false,"trader snapshot identity mismatch"
            end
            activeRecord = clean
        elseif visit.actorId then
            return false,"active trader snapshot missing"
        end
    end
    return true,nil,normalized,activeRecord
end

function Visits.export()
    local saved = copy(state)
    local active = saved.active
    if active and active.actorId then
        local actor = Visits.actor(state.active)
        if actor and not active.retiring then
            local captured,why = capture(state.active,actor)
            if not captured then error(why or "active trader capture failed") end
            active.actorData = captured
            active.wasSeated = call(actor,"getVehicle") ~= nil
        elseif not active.actorData then
            error("active trader is temporarily unavailable")
        end
    end
    return saved
end

-- Proof excludes frequently changing physical state and cached actor payloads.
-- The save lane can retry a real stock, schedule, or ownership change.
local function proof(value, output)
    local kind = type(value)
    if kind == "table" then
        local keys = {}
        for key in pairs(value) do
            if key ~= "actorData" and key ~= "speechAt" and key ~= "nextAt" then keys[#keys+1] = key end
        end
        table.sort(keys,function(a,b) return tostring(a) < tostring(b) end)
        output[#output+1] = "{"
        for _,key in ipairs(keys) do
            proof(key,output)
            proof(value[key],output)
        end
        output[#output+1] = "}"
    elseif value ~= nil then
        local text = tostring(value)
        output[#output+1] = string.sub(kind,1,1)..#text..":"..text
    end
end
function Visits.saveProof()
    local output = {}
    proof(state,output)
    return table.concat(output)
end
function Visits.reset()
    if live.spawnTicket then SC.Actor.cancelSpawn(live.spawnTicket) end
    state,live = fresh(),{}
    if SC.TraderSocial and SC.TraderSocial.reset then SC.TraderSocial.reset() end
end
function Visits.restore(saved)
    if saved == nil then Visits.reset() return true end
    local valid,why,normalized,activeRecord = Visits.validate(saved)
    if not valid then return false,why end
    Visits.reset()
    state = copy(saved)
    for id,record in pairs(normalized) do state.profiles[id].actorData = record end
    if activeRecord then state.active.actorData = activeRecord end
    return true
end

if SC.SaveSections then SC.SaveSections.publish("TraderVisits", Visits) end

SC.provideRole("vehicleReservations", "TraderVisits")
