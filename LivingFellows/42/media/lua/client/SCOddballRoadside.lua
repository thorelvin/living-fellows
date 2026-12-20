-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Roadside = {}
SC.OddballRoadside = Roadside

local SCRIPT = "Base.CarNormal"
local MARKER = "SC_OddballRoadside"
local HIT_MARKER = "SC_RoadsideNativeImpact"
local jobs = setmetatable({}, { __mode = "k" })
local directions = { { 1, 0, "E" }, { -1, 0, "W" }, { 0, 1, "S" }, { 0, -1, "N" } }
local phases = { boarding = true, approaching = true, braking = true, passing = true,
    swerving = true, impact = true, aftermath = true, retiring = true, complete = true }
local aftermathPhases = { impact = true, standing = true, falling = true, burning = true, complete = true }

local function U() return SC.GameplayUtil end
local function call(object, method, ...)
    return U().call(object, method, ...)
end

local function native(api, method, ...)
    if not api or not api[method] then return nil end
    local callback = api[method]
    local ok, result = pcall(callback, ...)
    if ok then return result end
    if type(callback) == "function" and SC.Call and type(SC.Call.logEngineFailure) == "function" then
        SC.Call.logEngineFailure(method, result)
    end
end

local function integer(n, max)
    return type(n) == "number" and n >= 1 and n <= max and n % 1 == 0
end

local function point(object, center)
    local x, y, z = U().position(object)
    if x and y and z then return { x = x + (center or 0), y = y + (center or 0), z = z } end
end

local function tile(p)
    return U().gridSquare(math.floor(p.x), math.floor(p.y), p.z)
end

local function along(origin, dx, dy, forward, side)
    return { x = origin.x + forward * dx - side * dy,
        y = origin.y + forward * dy + side * dx, z = 0 }
end

local function distance(a, b)
    return math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2)
end

local function definitionFor(group)
    return SC.Oddballs.definition(group.oddball.id)
end

local function available(kind)
    if kind ~= "pass" and kind ~= "pole" and kind ~= "fire" then return false end
    if (type(isClient) == "function" and isClient())
        or (type(isServer) == "function" and isServer()) then return false end
    if not SC.Driving or SC.Driving.available() ~= true or not SC.Vehicle or not SC.ExpeditionCar
        or not SC.TaxiService or not SC.HomeTrip or not SCBridge or not SCBridge.driveRoadside
        or type(addVehicleDebug) ~= "function" then return false end
    if kind == "pass" then
        return SC.OddballEvacuationVehicle ~= nil and type(removeVehicle) == "function"
            and native(SCSplitScreenProbe, "homeVehicleSaveCapability") == true
    end
    return SC.OddballRoadsideAftermath ~= nil and SCBridge.roadsidePole ~= nil
        and (kind ~= "fire" or SC.OddballRoadsideAftermath.fireAllowed() == true)
end

local function roadAt(meta, p)
    -- Some stock town streets are paved road tiles in TownZone instead of
    -- having a Nav overlay. Recognize the same pavement as other oddballs.
    local floor = call(tile(p), "getFloor")
    local name = call(call(floor, "getSprite"), "getName")
    if type(name) == "string" and (name:find("blends_street", 1, true)
        or name:find("floors_exterior_street", 1, true) or name:find("street_", 1, true) == 1) then return true end
    local x, y = math.floor(p.x), math.floor(p.y)
    local zones = call(meta, "getZonesAt", x, y, 0)
    for index = 0, math.min(tonumber((call(zones, "size"))) or 0, 32) - 1 do
        local zone = call(zones, "get", index)
        if call(zone, "getType") == "Nav" and call(zone, "contains", x, y, 0) == true then return true end
    end
    return false
end

local function clearGround(square)
    return square ~= nil and call(square, "isOutside") == true and U().squareStaticBlocker(square) == nil
end

local function clearSegment(start, goal, allowedPole)
    local length = distance(start, goal)
    if length < 0.5 then return false end
    local dx, dy = (goal.x - start.x) / length, (goal.y - start.y) / length
    for forward = 0, math.floor(length - 0.5) do
        for side = -1, 1 do
            local p = along(start, dx, dy, forward, side)
            local square = tile(p)
            if (not allowedPole or square ~= allowedPole) and not clearGround(square) then return false end
        end
    end
    return true
end

local function spawnPatch(layout, meta)
    for forward = -3, 3 do
        for side = -1, 1 do
            local p = along(layout.start, layout.dx, layout.dy, forward, side)
            local square = tile(p)
            if not clearGround(square) or not roadAt(meta, p) then return false end
            local movers = call(square, "getMovingObjects")
            if call(movers, "size") ~= 0 then return false end
        end
    end
    return true
end

local function findPole(p, sprite)
    local found
    U().squareObjects(tile(p), function(object)
        local name = call(call(object, "getSprite"), "getName")
        if type(name) == "string" and name:match("^lighting_outdoor_01_")
            and (not sprite or name == sprite) and native(SCBridge, "roadsidePole", object) == true then
            found = object
            return false
        end
    end, 32)
    return found
end

-- The candidate is one road tile from the ordinary outdoor encounter sampler.
-- Project the player onto the same straight approach instead of placing a
-- vehicle near a player in another street or behind a building.
function Roadside.siteFor(square, player, allowSeen, definition)
    local start, observer = point(square, 0.5), point(player)
    local kind = definition and definition.roadsideOutcome
    if not start or not observer or start.z ~= 0 or observer.z ~= 0 or call(player, "getVehicle")
        or not available(kind) or not clearGround(square) then return nil end
    if not allowSeen and not SC.TaxiService.outsideViews(start.x, start.y) then return nil end
    local meta = call(type(getWorld) == "function" and getWorld() or nil, "getMetaGrid")
    if not roadAt(meta, start) then return nil end

    for _, direction in ipairs(directions) do
        local dx, dy = direction[1], direction[2]
        local longitudinal = (observer.x - start.x) * dx + (observer.y - start.y) * dy
        local lateral = (observer.y - start.y) * dx - (observer.x - start.x) * dy
        if longitudinal >= 16 and longitudinal <= 90 and math.abs(lateral) <= 6.5 then
            local brake = along(start, dx, dy, longitudinal - 6, 0)
            local pass = along(start, dx, dy, longitudinal + 8, 0)
            local layout = { start = start, dx = dx, dy = dy, facing = direction[3],
                brake = brake, pass = pass, allowSeen = allowSeen == true }
            local road = spawnPatch(layout, meta)
            for forward = 4, math.floor(longitudinal + 8), 3 do
                if not road then break end
                local p = along(start, dx, dy, forward, 0)
                road = clearGround(tile(p)) and roadAt(meta, p)
            end
            if road and kind ~= "pass" then
                local sign = lateral <= 0 and 1 or -1
                for _, side in ipairs({ sign, -sign }) do
                    for forward = math.floor(longitudinal) + 5, math.floor(longitudinal) + 13 do
                        if layout.pole then break end
                        for offset = 3, 7 do
                            local p = along(start, dx, dy, forward, side * offset)
                            local pole = findPole(p)
                            local swerve = along(start, dx, dy, forward - 7, side * 1.4)
                            if pole and roadAt(meta, swerve) and clearSegment(brake, swerve)
                                and clearSegment(swerve, p, tile(p)) then
                                p.sprite = call(call(pole, "getSprite"), "getName")
                                layout.pole, layout.swerve = p, swerve
                                break
                            end
                        end
                    end
                end
                road = layout.pole ~= nil
            end
            if road then
                for _, side in ipairs({ -3, 3 }) do
                    local spawn = point(tile(along(start, dx, dy, 0, side)))
                    if spawn and U().isClearActorSpawnSquare(tile(spawn)) then
                        local house = { id = "roadside:" .. tostring(spawn.x) .. ":" .. tostring(spawn.y),
                            anchor = spawn, interior = { spawn }, openings = {}, bounds = { x1 = spawn.x, y1 = spawn.y,
                                x2 = spawn.x + 1, y2 = spawn.y + 1, z = 0 } }
                        return { kind = "roadside", room = "outside", anchor = spawn, spawn = spawn,
                            house = house, roadside = layout }
                    end
                end
            end
        end
    end
end

local function exactCar(value)
    local car = value.sqlId and SC.Vehicle.loadedBySqlId(value.sqlId) or nil
    local data = call(car, "getModData")
    if type(data) == "table" and data[MARKER] == value.token
        and call(car, "getScriptName") == SCRIPT then return car, data end
end

local function tokenFor(group)
    return group.id .. ":roadside:" .. group.oddball.id
end

local function noOtherOccupants(car, actor)
    local count = call(car, "getMaxPassengers")
    if not integer(count, 16) then return false end
    for seat = 0, count - 1 do
        local occupant, read = call(car, "getCharacter", seat)
        if not read or occupant and (seat ~= 0 or occupant ~= actor) then return false end
    end
    return true
end

local function doors(car, lock)
    local count, found = call(car, "getPartCount"), 0
    if not integer(count, 160) then return false end
    for i = 0, count - 1 do
        local part = call(car, "getPartByIndex", i)
        local door = call(part, "getDoor")
        if door then
            found = found + 1
            if lock then
                if call(door, "isOpen") == true then call(door, "setOpen", false) end
                call(door, "setLocked", true)
            end
            if call(door, "isLocked") ~= true or call(door, "isOpen") ~= false then return false end
        end
    end
    return found > 0
end

local function prepareCar(car, newlyCreated)
    local tank = call(car, "getPartById", "GasTank")
    local battery = call(call(car, "getBattery"), "getInventoryItem")
    local capacity = tonumber((call(tank, "getContainerCapacity"))) or 0
    if capacity <= 0 or not battery then return false, "roadside_fuel_or_battery_unavailable" end
    call(tank, "setContainerContentAmount", capacity * 0.8)
    call(battery, "setCurrentUsesFloat", 1)
    if (tonumber((call(tank, "getContainerContentAmount"))) or 0) <= 0 then
        return false, "roadside_fuel_or_battery_unavailable"
    end
    if newlyCreated then
        local engine = call(car, "getPartById", "Engine")
        local condition = tonumber((call(engine, "getCondition")))
        local loudness, power = call(car, "getEngineLoudness"), call(car, "getEnginePower")
        if not condition or type(loudness) ~= "number" or type(power) ~= "number" then
            return false, "roadside_engine_unavailable"
        end
        -- Stock engines below 50 condition can stall while running. Quality
        -- 100 avoids the stock startup failure roll for worn engines.
        if condition < 50 then call(engine, "setCondition", 50) end
        if call(car, "getEngineQuality") ~= 100 then
            -- The native setter divides its loudness input by 2.7.
            local unscaledLoudness = math.floor((loudness + 0.5) * 2.7)
            call(car, "setEngineFeature", 100, unscaledLoudness, power)
        end
        if (tonumber((call(engine, "getCondition"))) or 0) < 50 or call(car, "getEngineQuality") ~= 100
            or call(car, "getEngineLoudness") ~= loudness or call(car, "getEnginePower") ~= power
            or call(car, "isEngineWorking") ~= true or call(car, "isOperational") ~= true
            or (tonumber((call(battery, "getCurrentUsesFloat"))) or 0) <= 0.1 then
            return false, "roadside_engine_unavailable"
        end
    end
    return true
end

Roadside.prepareEncounterCar = prepareCar

local function createCar(value, layout)
    if value.creationStarted then return nil end
    local meta = call(type(getWorld) == "function" and getWorld() or nil, "getMetaGrid")
    if not layout.allowSeen and not SC.TaxiService.outsideViews(layout.start.x, layout.start.y)
        or not spawnPatch(layout, meta) or layout.pole and not findPole(layout.pole, layout.pole.sprite) then return nil end
    value.creationStarted = true
    local okay, car = pcall(addVehicleDebug, SCRIPT, IsoDirections[layout.facing], nil, tile(layout.start))
    if not okay or not car then return nil end
    local data, sqlId = call(car, "getModData"), call(car, "getSqlId")
    if type(data) ~= "table" or data[MARKER] ~= nil or not integer(sqlId, 2147483647)
        or call(car, "getScriptName") ~= SCRIPT then return nil end
    data[MARKER], value.sqlId = value.token, sqlId
    return car, data
end

local function exactSeat(actor, car)
    if not actor then return false end
    local seated, vehicle, seat = SC.Vehicle.isNativeSeated(actor)
    return seated == true and vehicle == car and seat == 0
end

local function seatDriver(value, actor, car, newlyCreated)
    if not actor or not noOtherOccupants(car, actor) or not SC.Vehicle.isStationary(car) then
        return false, "roadside_boarding_car_unavailable"
    end
    if not value.prepared then
        local prepared, reason = prepareCar(car, newlyCreated)
        if not prepared then return false, reason end
        value.prepared = true
    end
    local hasIgnitionKey = SC.Vehicle.ignitionKey(car) ~= nil
    if not hasIgnitionKey and not SC.Driving.hasKey(actor, car) then
        local key = call(car, "createVehicleKey")
        local inventory = call(actor, "getInventory")
        if not key or not call(inventory, "AddItem", key) or not SC.Driving.hasKey(actor, car) then
            return false, "roadside_driver_key_unavailable"
        end
    end
    if not exactSeat(actor, car) then
        -- Native boarding starts at a verified approach square. Reuse the
        -- common fixed-seat approach instead of assuming our spawn is at the
        -- door, which also handles the car being shifted by a physics tick.
        local door = call(call(car, "getPassengerDoor", 0), "getDoor")
        if door and call(door, "isLocked") == true then call(door, "setLocked", false) end
        local record = SC.Registry.byId(value.actorId)
        local runtime = record and record.runtime
        local snapshot = runtime and (runtime.senses and runtime.senses.current or runtime.snapshot) or {}
        local _, reason = SC.ExpeditionCar.boardMember(actor, { car = car, sqlId = value.sqlId,
            seat = 0, gait = "walk" }, snapshot)
        if not exactSeat(actor, car) then return false, reason or "roadside_driver_approach" end
    end
    if not hasIgnitionKey then
        local inserted, reason = SC.Vehicle.leaveDriverKeyInIgnition(actor, car)
        if inserted ~= true then return false, reason or "roadside_ignition_key_unavailable" end
    end
    if not doors(car, true) then return false, "roadside_door_lock_unavailable" end
    return true
end

local function eachHuman(player, check)
    for i = 0, 3 do
        local observer = type(getSpecificPlayer) == "function" and getSpecificPlayer(i) or nil
        if observer and observer ~= player and call(observer, "isDead") ~= true and check(observer, point(observer)) then return true end
    end
    return player ~= nil and call(player, "isDead") ~= true and check(player, point(player)) == true
end

local function humanBlocks(player, from, goal)
    local length = distance(from, goal)
    if length < 0.01 then return false end
    local dx, dy = (goal.x - from.x) / length, (goal.y - from.y) / length
    return eachHuman(player, function(human, p)
        if not p or p.z ~= 0 or call(human, "getVehicle") then return false end
        local x, y = p.x - from.x, p.y - from.y
        local ahead = x * dx + y * dy
        return ahead >= -0.5 and ahead <= math.min(length + 2.5, 14)
            and math.abs(y * dx - x * dy) < 2.55
    end)
end

local function say(group, value, actor, player, now, beat)
    local line = definitionFor(group).roadsideLines[beat]
    if not line or value.spoken[beat] or not actor then return false end
    local at = point(actor)
    local nearby = at and eachHuman(player, function(_, p)
        return p and p.z == at.z and distance(at, p) <= 13
    end)
    local runtime = jobs[group]
    if not nearby or now < (runtime.nextLineAt or 0) then return false end
    if SC.Oddballs.say(actor, line, { id = group.oddball.id, beat = beat }) ~= true then return false end
    value.spoken[beat], runtime.nextLineAt = true, now + 1900
    return true
end

local function readyToDrive(actor)
    local status = SC.Driving.isDriving(actor) and SC.Driving.status(actor) or nil
    if status and status.roadside == true then return status end
    if not status and SC.Driving.start(actor) ~= true then return nil end
    if native(SCBridge, "driveRoadside", actor) ~= true then
        SC.Driving.stop(actor, "roadside_guards_unavailable")
        return nil
    end
    return SC.Driving.status(actor)
end

local function cruise(actor, car, player, at, goal, speed)
    local forward = Vector3f and call(car, "getForwardVector", Vector3f.new())
    local x, y = call(forward, "x"), call(forward, "z")
    if type(x) ~= "number" or type(y) ~= "number" or humanBlocks(player, at, goal) then
        SC.Driving.hold(actor)
        return false
    end
    local aim = math.atan2(goal.y - at.y, goal.x - at.x) - math.atan2(y, x)
    aim = (aim + math.pi) % (2 * math.pi) - math.pi
    if math.abs(aim) > 1.3 then SC.Driving.hold(actor) return false end
    return SC.Driving.cruise(actor, speed, math.max(-1, math.min(1, 1.3 * aim)), true) == true
end

local function beyond(at, target, layout, tolerance)
    return (at.x - target.x) * layout.dx + (at.y - target.y) * layout.dy >= -tolerance
end

local function retirementSafe(car, value, player)
    local at = point(car)
    local towing, towingRead = call(car, "getVehicleTowing")
    local towed, towedRead = call(car, "getVehicleTowedBy")
    return at and towingRead and towedRead and not towing and not towed
        and SC.Vehicle.serviceClaim(car) == nil
        and SC.TaxiService.outsideViews(at.x, at.y)
        and not eachHuman(player, function(_, p) return p and p.z == 0 and distance(at, p) < 12 end)
        and (not value.retirement or distance(at, value.retirement) <= 1)
end

local function finishPass(group, value, actor, player)
    local at = actor and point(actor)
    if at and not SC.TaxiService.outsideViews(at.x, at.y) then return false, "roadside_driver_visible" end
    if actor and SC.Actor.remove(actor) ~= true then return false, "roadside_driver_removal_pending" end
    local member = group.members and group.members[1]
    if member and member.actorId then
        local retired, reason = SC.Persistence.retirePendingFactionActor(member.actorId, group.id)
        if retired ~= true then return false, reason end
    end
    local removed, reason = SC.Factions.retireOddballMembers(group, "departed")
    if removed then value.phase = "complete" end
    return removed, reason
end

local function retire(group, value, car, data, actor, player)
    local runtime = jobs[group]
    if value.retirement then
        if not runtime.removalFlushed then
            if SC.OddballEvacuationVehicle.flush(player) ~= true then return false, "roadside_retire_save_pending" end
            runtime.removalFlushed = true
        end
        local database = native(SCSplitScreenProbe, "vehicleRetirementStatus", value.retirement)
        if database == "absent" and not car and not SC.Vehicle.loadedBySqlId(value.sqlId) then
            value.removed = true
            return finishPass(group, value, actor, player)
        end
        if database == "present" and car and runtime.removalCar ~= car and retirementSafe(car, value, player)
            and noOtherOccupants(car) and SC.Vehicle.isStationary(car)
            and call(car, "isEngineRunning") == false and call(car, "isEngineStarted") == false
            and data.SC_HomeVehicleSaveTag == value.retirement.tagUUID then
            local okay = pcall(removeVehicle, player, car)
            if okay then runtime.removalCar = car end
        end
        return false, "roadside_car_removal_pending"
    end
    if not car or not retirementSafe(car, value, player) or not noOtherOccupants(car, actor)
        or not SC.Vehicle.isStationary(car) then return false, "roadside_retirement_observed" end
    if actor and SC.Driving.stop(actor, "roadside_offscreen") ~= true then return false, "roadside_wheel_owned" end
    if actor and exactSeat(actor, car) then
        local exit = SC.Vehicle.reloadedCarSquare({ sqlId = value.sqlId, seat = 0 })
        local p = exit and point(exit, 0.5)
        if not p or not SC.TaxiService.outsideViews(p.x, p.y) or SC.Vehicle.exit(actor, car, 0) ~= true then
            return false, "roadside_exit_pending"
        end
    end
    local at = actor and point(actor)
    if at and not SC.TaxiService.outsideViews(at.x, at.y) then return false, "roadside_driver_visible" end
    if not noOtherOccupants(car) then return false, "roadside_car_occupied" end
    if call(car, "isEngineRunning") ~= false or call(car, "isEngineStarted") ~= false then
        call(car, "shutOff")
        return false, "roadside_engine_stopping"
    end
    if not runtime.saveTicket then
        local ticket = native(SCSplitScreenProbe, "requestHomeVehicleSave", car)
        if integer(ticket, 9007199254740991) then runtime.saveTicket = ticket end
        return false, "roadside_car_save_pending"
    end
    local saved = native(SCSplitScreenProbe, "pollHomeVehicleSave", runtime.saveTicket)
    if saved == "pending" then return false, "roadside_car_save_pending" end
    if saved == "ready" then
        local receipt = native(SCSplitScreenProbe, "homeVehicleSaveReceipt", runtime.saveTicket)
        value.retirement = SC.HomeTrip.copyCarReceipt(receipt, value.sqlId)
    end
    native(SCSplitScreenProbe, "cancelHomeVehicleSave", runtime.saveTicket)
    runtime.saveTicket = nil
    return false, "roadside_car_retirement_prepared"
end

function Roadside.onSpawn(group, actor)
    local story = group.oddball
    if not story.roadside then
        local id = U().idOf(actor)
        if not id then return false, "roadside_driver_identity_unavailable" end
        story.roadside = { actorId = id, token = tokenFor(group), phase = "boarding", spoken = {} }
    end
    jobs[group] = jobs[group] or {}
    return true
end

local function run(group, player, now)
    local story, runtime = group.oddball, jobs[group]
    local value, layout, kind = story.roadside, story.site.roadside, definitionFor(group).roadsideOutcome
    local record = SC.Registry.byId(value.actorId)
    local actor = record and record.actor or nil
    local car, data = exactCar(value)
    if value.phase == "retiring" then return retire(group, value, car, data, actor, player) end
    if value.phase == "complete" or not story.kitSeeded then return false, "roadside_inactive" end
    if not car and not value.creationStarted and actor and available(kind) then
        car, data = createCar(value, layout)
        runtime.preparingCar = car
    end
    if runtime.preparingCar ~= car then runtime.preparingCar = nil end
    if not car then return false, "roadside_car_unloaded" end
    if kind ~= "pass" and (value.phase == "aftermath" or data[HIT_MARKER] == value.token) then
        value.phase, value.impacted = "aftermath", true
        if actor then
            SC.Driving.stop(actor, "roadside_pole_contact")
            local needsSeat = value.aftermath == nil or value.aftermath == "impact" or value.aftermath == "burning"
            if needsSeat and not U().isDead(actor) and not exactSeat(actor, car) then
                local ready, reason = seatDriver(value, actor, car)
                if not ready then return false, reason or "roadside_wreck_driver_recovery" end
            end
        end
        local finished, reason = SC.OddballRoadsideAftermath.update(kind, value, actor, car, now,
            function(beat) return say(group, value, actor, player, now, beat) end)
        if finished == true or not actor and group.members[1].alive == false then
            value.phase = "complete"
            if group.members[1].alive == false then return SC.Factions.retireOddballMembers(group, "dead") end
        end
        return true, reason
    end
    if not actor or U().isDead(actor) then return false, "roadside_driver_unavailable" end
    if not noOtherOccupants(car, actor) then
        SC.Driving.stop(actor, "roadside_passenger_present")
        return false, "roadside_passenger_present"
    end
    if not exactSeat(actor, car) or value.phase == "boarding" then
        local ready, reason = seatDriver(value, actor, car, runtime.preparingCar == car)
        if value.prepared then runtime.preparingCar = nil end
        if not ready then return false, reason end
        if value.phase == "boarding" then value.phase = "approaching" end
    end
    local status = readyToDrive(actor)
    local at = point(car)
    if status and at and not runtime.initialLocksChecked then
        runtime.initialLocksChecked = doors(car, true)
    end
    if not status or not at or not doors(car, false) then
        SC.Driving.hold(actor)
        return false, "roadside_drive_unavailable"
    end

    if value.phase == "approaching" then
        if beyond(at, layout.brake, layout, 1.35) or humanBlocks(player, at, layout.pass) and distance(at, layout.brake) <= 8 then
            SC.Driving.hold(actor)
            value.phase = "braking"
            say(group, value, actor, player, now, "braking")
        else
            cruise(actor, car, player, at, layout.brake, 17)
        end
    elseif value.phase == "braking" then
        SC.Driving.hold(actor)
        say(group, value, actor, player, now, "braking")
        if not SC.Vehicle.isStationary(car) then return true, "roadside_braking" end
        value.braked = true
        runtime.stoppedAt = runtime.stoppedAt or now
        local goal = kind == "pass" and layout.pass or layout.swerve
        if humanBlocks(player, at, goal) then
            if now - runtime.stoppedAt >= 1600 then say(group, value, actor, player, now, "held") end
        elseif now - runtime.stoppedAt >= 1000 then
            value.phase = kind == "pass" and "passing" or "swerving"
        end
    elseif value.phase == "passing" then
        say(group, value, actor, player, now, "passing")
        if beyond(at, layout.pass, layout, 0) and retirementSafe(car, value, player) then
            SC.Driving.hold(actor)
            value.phase = "retiring"
        else
            local goal = beyond(at, layout.pass, layout, 3)
                and along(at, layout.dx, layout.dy, 10, 0) or layout.pass
            cruise(actor, car, player, at, goal, 13)
        end
    elseif value.phase == "swerving" or value.phase == "impact" then
        local pole = findPole(layout.pole, layout.pole.sprite)
        if status.roadsideImpact == "hit" then
            value.phase, value.impacted = "aftermath", true
        elseif not pole or kind == "fire" and not SC.OddballRoadsideAftermath.fireAllowed() then
            SC.Driving.hold(actor)
            return false, "roadside_pole_unavailable"
        elseif value.phase == "swerving" then
            if distance(at, layout.swerve) <= 1.5 or beyond(at, layout.swerve, layout, 0) then
                if humanBlocks(player, at, layout.pole) then SC.Driving.hold(actor)
                elseif native(SCBridge, "driveRoadsideImpact", actor, pole) == true then value.phase = "impact"
                else cruise(actor, car, player, at, layout.pole, 7) end
            else
                cruise(actor, car, player, at, layout.swerve, 11)
            end
        elseif status.roadsideImpact ~= "armed" and status.roadsideImpact ~= "blocked" then
            SC.Driving.hold(actor)
            value.phase = "swerving"
        elseif humanBlocks(player, at, layout.pole) then
            SC.Driving.hold(actor)
            value.phase = "swerving"
        end
    end
    return true, "roadside_" .. value.phase
end

function Roadside.pulse(group)
    local value = group.oddball.roadside
    if value then jobs[group] = jobs[group] or {} end
    return true
end

function Roadside.status(group)
    return jobs[group] and jobs[group].reason or nil
end

function Roadside.tick(now, player)
    if not player then return true end
    for group in pairs(jobs) do
        if group.lifecycle == "destroyed" then jobs[group] = nil
        elseif group.oddball.roadside.phase == "complete" then
            if group.members[1].alive == false then SC.Factions.retireOddballMembers(group, "dead") end
        else
            local _, reason = run(group, player, now)
            if jobs[group] then jobs[group].reason = reason end
        end
    end
    return true
end

function Roadside.intentFor()
    return { mode = "roadside_scene" }
end

function Roadside.update()
    return true, "roadside_scene"
end

function Roadside.avoidsZombieCombat() return true end

function Roadside.onRetire(group)
    local runtime = jobs[group]
    if runtime and runtime.saveTicket then native(SCSplitScreenProbe, "cancelHomeVehicleSave", runtime.saveTicket) end
    jobs[group] = nil
end

function Roadside.reset()
    for group in pairs(jobs) do Roadside.onRetire(group) end
    return true
end

local function validLayout(layout, kind, path, kit)
    if type(layout) ~= "table" or type(layout.allowSeen) ~= "boolean" then return kit.fail(path, "missing roadside layout") end
    local direction
    for _, candidate in ipairs(directions) do
        if candidate[3] == layout.facing then direction = candidate break end
    end
    if not direction or direction[1] ~= layout.dx or direction[2] ~= layout.dy then
        return kit.fail(path, "invalid roadside direction")
    end
    local fields = kind == "pass" and { "start", "brake", "pass" } or { "start", "brake", "pass", "swerve", "pole" }
    for _, field in ipairs(fields) do
        local valid, why = kit.position(layout[field], path .. "." .. field)
        if not valid then return false, why end
        if layout[field].z ~= 0 then return kit.fail(path, "roadside scene must be at ground level") end
    end
    if kind ~= "pass" and (type(layout.pole.sprite) ~= "string"
        or not layout.pole.sprite:match("^lighting_outdoor_01_%d+$") or distance(layout.swerve, layout.pole) > 12) then
        return kit.fail(path, "invalid streetlight target")
    end
    return true
end

Roadside.storyRules = {
    siteKind = "roadside",
    siteFields = { { field = "roadside", depth = 3, count = 48, required = true } },
    claims = { roadside = true },
    acceptSite = function(site, definition)
        local layout, kind = site.roadside, definition.roadsideOutcome
        if not layout or not available(kind) or not U().isClearActorSpawnSquare(tile(site.spawn))
            or not layout.allowSeen and not SC.TaxiService.outsideViews(layout.start.x, layout.start.y) then
            return false, "roadside_site_unavailable"
        end
        if kind ~= "pass" and (not layout.pole or not findPole(layout.pole, layout.pole.sprite)) then
            return false, "roadside_pole_unavailable"
        end
        return true
    end,
    ownsLifecycle = function(story) return story.roadside ~= nil end,
    recoverMember = function(group, record)
        local value = group.oddball.roadside
        local car = exactCar(value)
        if record.id ~= value.actorId or not car or value.removed or not SC.Vehicle.isStationary(car) then
            return false, "roadside_exact_car_loading"
        end
        local square = SC.Vehicle.reloadedCarSquare({ sqlId = value.sqlId, seat = 0 })
        return square ~= nil and SC.Actor.recover(record.actor, square) == true, "roadside_exact_car_recovery"
    end,
    keepsAfterDeath = function(story)
        return story.roadside ~= nil and story.roadside.phase == "aftermath"
    end,
    validate = function(story, path, kit)
        local definition = SC.Oddballs.definition(story.id)
        local kind = definition and definition.roadsideOutcome
        local valid, why = validLayout(story.site.roadside, kind, path .. ".site.roadside", kit)
        if not valid then return false, why end
        local value = story.roadside
        if value == nil then return true end
        local tokenSuffix = ":roadside:" .. story.id
        if type(value) ~= "table" or not SC.Registry.isValidId(value.actorId) or not phases[value.phase]
            or type(value.token) ~= "string" or #value.token > 192 or #value.token <= #tokenSuffix
            or value.token:sub(-#tokenSuffix) ~= tokenSuffix or type(value.spoken) ~= "table"
            or value.sqlId ~= nil and not integer(value.sqlId, 2147483647) then
            return kit.fail(path .. ".roadside", "invalid roadside encounter identity")
        end
        if value.phase ~= "boarding" and not value.sqlId
            or kind == "pass" and (value.phase == "swerving" or value.phase == "impact" or value.phase == "aftermath")
            or kind ~= "pass" and (value.phase == "passing" or value.phase == "retiring") then
            return kit.fail(path .. ".roadside.phase", "invalid roadside phase")
        end
        for beat, receipt in pairs(value.spoken) do
            if not definition.roadsideLines[beat] or receipt ~= true then return kit.fail(path, "invalid roadside dialogue receipt") end
        end
        for _, field in ipairs({ "creationStarted", "prepared", "braked", "impacted", "removed" }) do
            if value[field] ~= nil and type(value[field]) ~= "boolean" then return kit.fail(path, "invalid roadside receipt") end
        end
        if value.aftermath ~= nil and (not aftermathPhases[value.aftermath] or kind == "pass"
            or value.aftermath == "burning" and kind ~= "fire"
            or (value.aftermath == "standing" or value.aftermath == "falling") and kind ~= "pole"
            or not kit.finite(value.aftermathAt) or value.aftermathAt < 0) then
            return kit.fail(path, "invalid roadside aftermath")
        end
        if value.retirement and (kind ~= "pass" or not SC.HomeTrip.validCarReceipt(value.retirement, value.sqlId))
            or value.removed and not value.retirement then return kit.fail(path, "invalid roadside retirement receipt") end
        return true
    end,
}

return Roadside
