-- SPDX-License-Identifier: MIT
-- A forage expedition through the production controller: launch refusals at
-- night, late in the day and in heavy rain; the dusk return; zombie holds
-- that pause the working clock; the empty-site report; and a cold restore.
-- The setup below mirrors expedition_search_deadline_harness.lua.
local SC = LivingFellows
local E, Encounter = SC.ExpeditionPrototype, SC.Encounter
local clock, elapsed, minutesPerDay, probes, contentReads = 0, 0, 60, 0, 0
local cells, slot, bounds = {}, nil, { 100, 100, 180, 180 }
local function key(x, y, z) return x .. ":" .. y .. ":" .. z end
local function square(x, y, z)
    local id = key(x, y, z)
    cells[id] = cells[id] or { x = x, y = y, z = z, objects = {}, getRoom = function() return {} end }
    return cells[id]
end
local function position(value)
    if not value then return nil end
    local at = value.square or value
    return at.x, at.y, at.z
end
local function distance(a, b)
    local ax, ay, az = position(a)
    local bx, by, bz = position(b)
    return math.sqrt((ax - bx)^2 + (ay - by)^2 + (az - bz)^2)
end
local function call(object, method, ...)
    if object and type(object[method]) == "function" then return object[method](object, ...), true end
    return nil, false
end
local actor = { id = "deadline-worker", square = square(90, 100, 0), inventory = {} }
local player = { square = square(80, 80, 0) }
for _, value in ipairs({ actor, player }) do
    value.getX = function(a) return a.square.x end
    value.getY = function(a) return a.square.y end
    value.getZ = function(a) return a.square.z end
    value.getCurrentSquare = function(a) return a.square end
    value.isDead = function() return false end
end
local commands, runtime = {}, { snapshot = { immediateCount = 0, pressure = 0 } }
SC.BaseLife = { active = function()
    return {}
end }
SC.GameplayUtil = {
    call = call, nowMs = function() return clock end, position = position,
    config = function(name)
        if name == "performanceScavengeSquaresPerFrame" then return 28 end
        if name == "scavengeSquareBudget" then return 100 end
        if name == "expeditionDestinationRadius" then return 256 end
        return nil
    end,
    nameOf = function() return "Store worker" end, idOf = function(a) return a.id end,
    isDead = function() return false end, actorState = function(_, state) return state or {} end,
    nativeHealth = function() return 100 end, characterStatValue = function() return 0 end,
    distance = distance, distanceSq = function(a, b) return distance(a, b)^2 end,
    sameFloor = function(a, b) return a.square.z == b.square.z end, canSee = function() return false end,
    gridSquare = function(x, y, z) probes = probes + 1 return cells[key(x, y, z)] end,
    squareOf = function(value) return value and (value.square or value) end,
    squareObjects = function(at, callback) for _, object in ipairs(at.objects) do callback(object) end end,
    squareStaticMovingObjects = function() end, hasMethod = function(object, name) return type(object[name]) == "function" end,
    instanceOf = function() return false end, itemHasTag = function() return false end,
    roomName = function() return "store" end, listSize = function(list) return #list end,
    stableHash = function(text)
        local hash = 0
        for index = 1, #text do hash = (hash * 31 + string.byte(text, index)) % 2147483647 end
        return hash
    end,
    each = function(list, budget, callback, start)
        for index = start or 0, math.min(#list - 1, (start or 0) + budget - 1) do callback(list[index + 1]) end
    end,
    modData = function(value) value.data = value.data or {} return value.data end,
    inventory = function(a) return a.inventory end,
    inventoryContains = function(list, item)
        -- Shelf containers expose their items like native ItemContainers.
        if type(list) == "table" and type(list.getItems) == "function" then list = list:getItems() end
        for _, value in ipairs(list) do if value == item then return true end end return false
    end,
    itemType = function(item) return item.type end, itemName = function(item) return item.type end,
    itemWeight = function(item) return item.weight or 0 end,
    sameSquare = function(a, b) return distance(a, b) < 0.01 end,
    stop = function() return true end, move = function() return true end,
    transferItemVerified = function() error("discovery must not transfer cargo") end,
}
SC.Registry = { isActive = function(a, id) return a == actor and id == actor.id end,
    byId = function(id) return id == actor.id and { id = id, actor = actor, runtime = runtime } end }
SC.Commands = { peek = function() return commands end }
SC.Performance = { claimUnits = function(_, requested) return math.min(28, requested) end }
SC.Logistics = { status = function() return { shouldUnload = false } end,
    audit = function() return { shouldUnload = false, weight = 0, capacity = 20, hardRatio = 0.9 } end,
    itemNeedScore = function(_, item) return item.score or 0, item.category end,
    canTake = function() return true end }
SC.PersonalItems = { isProtected = function() return false end }
SC.Navigation = { interactionTargets = function(_, owner) return { owner.square } end,
    requestAny = function() return true, "walking" end, cancel = function() return true end }
SC.Actor = { setMovement = function() return true end }
SC.NativeActions = { visualStatus = function() return "active" end, stopDirect = function() return true end }
SC.ViewSession = { claim = function(_, a) slot = a return true, a end, slotSqlId = function() return 2 end,
    released = function() slot = nil end, owner = function() return slot and "expedition" end,
    rememberSlotSqlId = function() end }
SCSplitScreenProbe = { isLeader = function(a) return slot == a end, leaderSqlId = function() return 2 end,
    releaseForWorldExit = function() slot = nil return true end }
SC.ExpeditionPlaces = {
    siteFloors = function() return { 0 } end,
    siteContainsPoint = function(_, x, y, z)
        return x >= bounds[1] and x <= bounds[3] and y >= bounds[2] and y <= bounds[4] and z == 0
    end,
    actorInsideSite = function(_, a)
        local x, y, z = position(a)
        return SC.ExpeditionPlaces.siteContainsPoint(nil, x, y, z)
    end,
}
function getSpecificPlayer(index) return index == 0 and player or index == 1 and slot or nil end
function getGameTime() return { getWorldAgeHours = function() return 100 + elapsed * 24 / (minutesPerDay * 60) end,
    getMinutesPerDay = function() return minutesPerDay end } end
function destroyPlayerData() end
Events = nil

local worldAge, hour, raining, spoken = 1000, 10, false, {}
function getGameTime() return { getWorldAgeHours = function() return worldAge end,
    getTimeOfDay = function() return hour end, getMinutesPerDay = function() return 60 end } end
local camp = { id = "base:forage-fixture", core = { x = 90, y = 100, z = 0 } }
local area = { x1 = 75, y1 = 75, x2 = 110, y2 = 110 }
local destination = { x = 400, y = 100, z = 0 }
SC.BaseLife = { active = function() return camp end,
    isInside = function(value)
        local x, y = position(value)
        return x >= area.x1 and x <= area.x2 and y >= area.y1 and y <= area.y2
    end,
    withinWorkReach = function() return true end,
}
local site = { id = "forest-forage", anchor = destination, label = "Pine stand" }
local function copySite(value)
    if type(value) ~= "table" or type(value.anchor) ~= "table" then return nil end
    return { id = value.id, label = value.label,
        anchor = { x = value.anchor.x, y = value.anchor.y, z = value.anchor.z } }
end
SC.Forage = { available = function() return true end }
SC.ForagerWork = {
    DAY_START = 6, DAY_END = 20,
    gameHour = function() return hour end,
    fieldOpen = function()
        if hour < 6 or hour >= 20 then return false, "forager_needs_daylight" end
        if raining then return false, "forager_rain" end
        return true
    end,
    speakFind = function(_, _, report) spoken[#spoken + 1] = report end,
}
SC.ExpeditionForests = {
    preview = function() return { candidates = { copySite(site) } } end,
    copySite = copySite,
    forageOutsideCamp = function(_, x, y) return x == destination.x and y == destination.y end,
    reject = function() return false end,
    reset = function() end,
}
SC.ForceEntry = { copyTrip = function() return nil end }
local threats = 0
SC.Senses = { cached = function()
    return { valid = true, time = clock, threatCount = threats, immediateCount = 0, pressure = threats }
end }
local crew = { { id = actor.id, actor = actor } }
local options = { focus = "medicinal" }

-- Launch refusals come before any forest scan or route preview.
local scans = 0
local preview = SC.ExpeditionForests.preview
SC.ExpeditionForests.preview = function(...) scans = scans + 1; return preview(...) end
local function refused(expected, why)
    local found, reason = E.previewForage(crew, options)
    assert(not found and reason == expected and scans == 0, why .. ": " .. tostring(reason))
    local started, startReason = E.startForage(crew, options)
    assert(not started and startReason == expected and not E.current(), why .. " (launch)")
end
hour = 4
refused("forage_launch_dark", "no forage trip before dawn")
hour = 22
refused("forage_launch_dark", "no forage trip at night")
hour = 18.25
refused("forage_launch_late", "no forage trip that would reach the woods at dusk")
hour, raining = 10, true
refused("forage_launch_rain", "no forage trip in heavy rain")
raining = false
local plan = { kind = "search", destination = destination, travelMode = "straight",
    request = { category = "forage", quantity = SC.ForageExpedition.MAX_CARGO, focus = "medicinal" },
    forage = { site = copySite(site), focus = "medicinal" }, turnHomeAfterHours = 4 }
hour = 21
local direct, directReason = E.start(crew, plan)
assert(not direct and directReason == "forage_launch_dark" and not E.current(),
    "a direct start with a forage plan is held to the same daylight rule")

local function startTrip()
    hour = 10
    local found = assert(E.previewForage(crew, options), "a morning preview finds the forest")
    assert(found.site.id == site.id and found.focus == "medicinal")
    local started, mission = E.startForage(crew, { focus = "medicinal", expectedSiteId = site.id })
    assert(started, "a morning forage trip leaves: " .. tostring(mission))
    actor.square = square(destination.x, destination.y, 0)
    for _ = 1, 6 do
        clock = clock + 1100
        E.pulse()
        if mission.scout.phase == "searching" then break end
        if mission.scout.departurePreparation then E.updateDeparturePreparation(actor, runtime) end
    end
    assert(mission.scout.phase == "searching", "the crew starts foraging on arrival: " .. tostring(mission.scout.phase))
    return mission
end
local function beatHours(hours)
    worldAge, clock = worldAge + hours, clock + 1100
    E.pulse()
end

-- Waiting out zombies does not use up working time; dusk still ends the trip.
SC.Logistics.prepareLoadout = function() return true, "loadout_ready", true, { cargoReady = true } end
local mission = startTrip()
local search = mission.scout.search
local deadline = search.deadlineHour
assert(E.forageRequestFor(actor) == mission.scout, "the leader forages while the area is clear")
threats = 1
beatHours(0.5)
assert(mission.scout.workSafetyHold and mission.scout.workSafetyHold.blocked and not E.forageRequestFor(actor),
    "nearby zombies hold the picking")
beatHours(0.5)
beatHours(0.5)
assert(mission.scout.phase == "searching" and math.abs(search.deadlineHour - (deadline + 1)) < 0.001,
    "an hour held by zombies is added back to the working time: " .. tostring(search.deadlineHour - deadline))
threats = 0
clock = clock + 6000
beatHours(0.1)
assert(E.forageRequestFor(actor) == mission.scout, "picking resumes once the area is clear")
hour = 20
beatHours(0.1)
assert(mission.scout.phase ~= "searching" and search.endReason == "forage_dark",
    "dusk sends the crew home: " .. tostring(search.endReason))
assert(E.prepareReset() and E.reset())

-- A crew that finds nothing left reports an empty site and heads home.
actor.square = square(90, 100, 0)
mission = startTrip()
local saved = assert(E.export())
assert(saved.scout.forage and saved.scout.forage.focus == "medicinal" and saved.scout.forage.site.id == site.id,
    "the forage plan is saved with the trip")
assert(E.prepareReset() and E.reset())
local restored, restoreReason = E.restore(saved)
assert(restored, tostring(restoreReason))
mission = E.current()
assert(mission.scout.forage.focus == "medicinal" and mission.scout.forage.site.id == site.id
    and mission.scout.phase == "searching", "a cold restore resumes the same forage trip")
SC.ViewSession.adopt = function() return true end
local completion = SC.ForageExpedition.completion
SC.ForageExpedition.completion = function() return "forage_site_empty" end
for _ = 1, 4 do
    beatHours(0.1)
    if mission.scout.phase ~= "searching" then break end
end
SC.ForageExpedition.completion = completion
assert(mission.scout.search.endReason == "forage_site_empty" and spoken[#spoken] and spoken[#spoken].empty,
    "an empty site is reported aloud and ends the trip: " .. tostring(mission.scout.search.endReason))
assert(E.prepareReset() and E.reset())
print("EXPEDITION_FORAGE_TRIP_PASS")
