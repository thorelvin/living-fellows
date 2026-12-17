-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Roadside = SC.OddballRoadside
local observer = { x = 35.5, y = 0.5, z = 0 }
local secondObserver = { x = 70, y = 0.5, z = 1 }
local lampSprite = { getName = function() return "lighting_outdoor_01_16" end }
local pole = { getSprite = function() return lampSprite end }
local context

local function method(value)
    return function() return value end
end

local function square(x, y)
    return { x = math.floor(x), y = math.floor(y), z = 0,
        isOutside = method(true), getMovingObjects = method({ size = method(0) }) }
end

local zone = { getType = method("Nav"), contains = method(true) }
function getWorld()
    return { getMetaGrid = method({ getZonesAt = method({ size = method(1), get = method(zone) }) }) }
end

function getSpecificPlayer(index)
    if index == 0 then return observer end
    if index == 1 and context.watching then return secondObserver end
end

SC.GameplayUtil = {
    call = function(object, name, ...)
        if object and object[name] then return object[name](object, ...), true end
        return nil, false
    end,
    position = function(object) if object then return object.x, object.y, object.z end end,
    gridSquare = square,
    squareStaticBlocker = function() end,
    squareObjects = function(tile, visit)
        if tile.x == 41 and tile.y == 3 and context.pole then visit(pole) end
    end,
    isClearActorSpawnSquare = method(true),
    isDead = method(false),
    idOf = function(actor) return actor.id end,
    say = function(actor, text)
        context.lines[text] = (context.lines[text] or 0) + 1
        return true
    end,
}

local function makeCar(at)
    local door = { locked = false, setLocked = function(self, value) self.locked = value end,
        isLocked = function(self) return self.locked end, isOpen = method(false) }
    local part = { getDoor = method(door) }
    local tank = { getContainerCapacity = method(25), setContainerContentAmount = function(self, n) self.fuel = n end,
        getContainerContentAmount = function(self) return self.fuel end }
    local engine = { condition = 0, getCondition = function(self) return self.condition end,
        setCondition = function(self, condition) self.condition = condition end }
    local battery = { charge = 0, getCurrentUsesFloat = function(self) return self.charge end,
        setCurrentUsesFloat = function(self, charge) self.charge = charge end }
    local car = { x = at.x + 0.5, y = at.y + 0.5, z = 0, data = {}, stopped = true, engine = true,
        quality = 25, loudness = 30, power = 275,
        getSqlId = method(1), getScriptName = method("Base.CarNormal"), getMaxPassengers = method(4),
        getModData = function(self) return self.data end,
        getCharacter = function(self, seat) if seat == 0 then return self.driver end end,
        getPartCount = method(1), getPartByIndex = method(part), getPassengerDoor = method(part),
        getVehicleTowing = function() end, getVehicleTowedBy = function() end,
        getPartById = function(_, id)
            if id == "GasTank" then return tank end
            if id == "Engine" then return engine end
        end,
        getBattery = method({ getInventoryItem = method(battery) }),
        getEngineQuality = function(self) return self.quality end,
        getEngineLoudness = function(self) return self.loudness end,
        getEnginePower = function(self) return self.power end,
        setEngineFeature = function(self, quality, loudness, power)
            self.quality, self.loudness, self.power = quality, math.floor(loudness / 2.7), power
        end,
        isEngineWorking = function() return engine.condition > 0 and (tank.fuel or 0) > 0 end,
        isOperational = method(true),
        createVehicleKey = function() return {} end,
        setCurrentKey = function(self, key) self.key = key end,
        setKeysInIgnition = function(self, flag) self.ignition = flag end,
        getForwardVector = method({ x = method(1), z = method(0) }),
        isEngineRunning = function(self) return self.engine end,
        isEngineStarted = function(self) return self.engine end,
        shutOff = function(self) self.engine = false end,
    }
    return car, door
end

IsoDirections = { E = "E" }
Vector3f = { new = method({}) }
function addVehicleDebug(_, _, _, at)
    context.car, context.door = makeCar(at)
    context.creations = context.creations + 1
    return context.car
end

function removeVehicle(_, car)
    assert(car == context.car)
    context.removals = context.removals + 1
    context.car, context.database = nil, "absent"
end

SC.Vehicle = {
    loadedBySqlId = function(sqlId) if sqlId == 1 then return context.car end end,
    isNativeSeated = function(actor) return actor.vehicle ~= nil, actor.vehicle, actor.vehicle and 0 end,
    isStationary = function(car) return car.stopped end,
    ignitionKey = function(car) return car.ignition and car.key end,
    leaveDriverKeyInIgnition = function(actor, car)
        car.ignition, car.key, actor.key = true, actor.key, nil
        return true
    end,
    serviceClaim = function() end,
    reloadedCarSquare = function() return square(context.car.x, context.car.y - 2) end,
    exit = function(actor, car)
        actor.vehicle, car.driver = nil, nil
        actor.x, actor.y = car.x, car.y - 2
        return true
    end,
}
SC.Driving = {
    available = method(true),
    hasKey = function(actor) return actor.key ~= nil end,
    isDriving = function() return context.driving end,
    status = function() return { roadside = context.guarded, roadsideImpact = context.impact } end,
    start = function() context.driving = true return true end,
    stop = function() context.driving = false return true end,
    hold = function() context.holds = context.holds + 1 return true end,
    cruise = function(_, speed, _, brakeForObstacles)
        assert(brakeForObstacles and context.driving and context.guarded)
        context.cruises = context.cruises + 1
        context.lastCruise = speed
        return true
    end,
}
SC.ExpeditionCar = { boardMember = function(actor, order)
    actor.vehicle, order.car.driver = order.car, actor
    return true
end }
SCBridge = {
    driveRoadside = function() context.guarded = true return true end,
    roadsidePole = function(object) return object == pole and context.pole end,
    driveRoadsideImpact = function(_, object)
        assert(object == pole and context.pole)
        if context.armRefused then return false end
        context.impact, context.arms = "armed", context.arms + 1
        return true
    end,
}
SCSplitScreenProbe = {
    homeVehicleSaveCapability = method(true),
    requestHomeVehicleSave = function(car)
        context.saves = context.saves + 1
        car.data.SC_HomeVehicleSaveTag = "verified"
        return 1
    end,
    pollHomeVehicleSave = method("ready"),
    homeVehicleSaveReceipt = function() return { x = context.car.x, y = context.car.y, tagUUID = "verified" } end,
    cancelHomeVehicleSave = method(true),
    vehicleRetirementStatus = function() return context.database end,
}
SC.HomeTrip = { copyCarReceipt = function(receipt, id) if id == 1 then return receipt end end }
SC.Registry = { byId = function(id) if context.actor and id == context.actor.id then return { actor = context.actor } end end }
SC.Oddballs = { say = SC.Oddballs and SC.Oddballs.say, definition = function() return context.definition end }
SC.OddballKit = { lineText = function(entry) return entry end }
SC.OddballRoadsideAftermath = { fireAllowed = function() return context.fireAllowed end }
SC.OddballEvacuationVehicle = { flush = method(true) }
SC.TaxiService = { outsideViews = function(x, y) return x > 60 and not context.watching end }
SC.Persistence = { retirePendingFactionActor = method(true) }
SC.Factions = { retireOddballMembers = function(group)
    group.lifecycle = "destroyed"
    Roadside.onRetire(group)
    return true
end }
SC.Actor = { remove = function() context.actor = nil return true end }

local function setup(kind)
    Roadside.reset()
    observer.x, observer.y = 35.5, 0.5
    context = { actor = { id = "driver", x = 0.5, y = -2.5, z = 0 }, lines = {}, pole = true,
        holds = 0, cruises = 0, creations = 0, arms = 0, saves = 0, removals = 0, database = "present",
        definition = { roadsideOutcome = kind, roadsideLines = { braking = "Brake", held = "Held" } } }
    context.actor.getInventory = method({ AddItem = function(_, key)
        context.actor.key = key
        return key
    end })
    local site = assert(Roadside.siteFor(square(0, 0), observer, true, context.definition))
    local group = { id = "roadside-" .. kind, lifecycle = "settled", members = { { alive = true, actorId = "driver" } },
        oddball = { id = kind, site = site, kitSeeded = true } }
    assert(Roadside.onSpawn(group, context.actor))
    assert(Roadside.tick(0, observer))
    assert(context.creations == 1 and context.door.locked and context.car.driver == context.actor)
    assert(group.oddball.roadside.prepared and context.car:getPartById("Engine"):getCondition() >= 50
        and context.car.quality == 100 and context.car.loudness == 30 and context.car.power == 275,
        "only the scene car's startup quality and minimum engine condition are initialized")
    return group.oddball.roadside, site.roadside, group
end

local value, layout = setup("pole")
context.car.x, context.actor.x = layout.brake.x, layout.brake.x
Roadside.tick(100, observer)
Roadside.tick(200, observer)
local before = context.cruises
Roadside.tick(2100, observer)
assert(value.phase == "braking" and value.braked and context.cruises == before and context.arms == 0,
    "a player in the lane holds the stopped driver")
assert(context.lines.Brake == 1 and context.lines.Held == 1, "blocked brake dialogue is each spoken once")

observer.y = -4.5
Roadside.tick(2200, observer)
assert(value.phase == "swerving", "clear player position authorizes the swerve")
context.car.x, context.car.y = layout.swerve.x, layout.swerve.y
context.pole = false
Roadside.tick(2300, observer)
assert(context.cruises == before and context.arms == 0 and not value.impacted, "a missing pole prevents powered contact")
context.pole, context.armRefused = true, true
Roadside.tick(2350, observer)
assert(value.phase == "swerving" and context.arms == 0 and context.lastCruise == 7,
    "a refused native approach retains the slow obstacle-guarded aligning fallback")
context.armRefused = false
local beforeImpactCruises = context.cruises
Roadside.tick(2400, observer)
Roadside.tick(2500, observer)
assert(value.phase == "impact" and context.arms == 1 and context.cruises == beforeImpactCruises,
    "the exact live pole authorizes only the native approach and no Lua cruise overrides it")

context.definition.roadsideOutcome = "fire"
assert(not Roadside.siteFor(square(0, 0), observer, true, context.definition), "fire-disabled worlds refuse Della")

local group
value, layout, group = setup("pass")
local engine = context.car:getPartById("Engine")
engine.condition, context.car.quality = 7, 25
context.actor.vehicle, context.car.driver = nil, nil
Roadside.tick(30, observer)
assert(context.car.driver == context.actor and engine.condition == 7 and context.car.quality == 25,
    "reboarding a prepared car does not restore engine condition or quality")
Roadside.reset()
Roadside.pulse(group)
value.prepared, value.phase = false, "boarding"
Roadside.tick(50, observer)
assert(value.prepared and engine.condition == 7 and context.car.quality == 25,
    "an older save with an unprepared car does not initialize its engine on restore")
context.car.x, context.actor.x = layout.brake.x, layout.brake.x
Roadside.tick(100, observer)
Roadside.tick(200, observer)
observer.y = -4.5
Roadside.tick(1300, observer)
assert(value.phase == "passing")
context.car.x, context.actor.x = 65, 65
context.watching = true
Roadside.tick(1400, observer)
assert(value.phase == "passing" and context.saves == 0 and context.removals == 0,
    "a second viewport protects the departing scene")
context.watching = false
Roadside.tick(1500, observer)
Roadside.tick(1600, observer)
Roadside.tick(1700, observer)
Roadside.tick(1800, observer)
assert(value.phase == "retiring" and context.saves == 1 and value.retirement and context.removals == 0,
    "departure waits for the saved native identity before removal")
Roadside.reset()
Roadside.pulse(group)
context.car.data.SC_OddballRoadside = "wrong-owner"
Roadside.tick(1900, observer)
assert(context.removals == 0, "an exact SQL id alone never authorizes removal")
context.car.data.SC_OddballRoadside = value.token
Roadside.tick(2000, observer)
assert(context.removals == 1 and not value.removed and context.actor, "car removal awaits database acknowledgement")
Roadside.tick(2100, observer)
assert(value.phase == "complete" and value.removed and group.lifecycle == "destroyed"
    and context.actor == nil and context.creations == 1, "the scene retires exactly once")

print("Roadside controller PASS: brakes, speech, missing pole, no fire, all viewports, exact retirement")
