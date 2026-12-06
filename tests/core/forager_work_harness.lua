-- SPDX-License-Identifier: MIT
-- The camp Forager loop against fake camp, stock forage and native layers:
-- survey, spot choice, daylight and rain, the verified pick, speech near the
-- player, carrying home at 8 kg, put-away by shelf, and exact cancellation.
local SC = LivingFellows
local Forager = SC.ForagerWork
local Forage = SC.Forage
local checks = 0
local function check(ok, message)
    checks = checks + 1
    assert(ok, message)
end

local function list()
    local value = { values = {} }
    function value:add(item) self.values[#self.values + 1] = item end
    function value:size() return #self.values end
    function value:get(index) return self.values[index + 1] end
    return value
end
ArrayList = { new = list }
ZombRand = function(low) return low end
local weights = { ["Base.Dogbane"] = 0.1, ["Base.BerryBlack"] = 0.2, ["Base.Plantain"] = 0.1,
    ["Base.Stone2"] = 3 }
instanceItem = function(fullType) return { type = fullType, data = {}, poison = 0, weight = weights[fullType] or 0.5 } end
Perks = { PlantScavenging = "PlantScavenging" }

local hour, raining, intensity, endurance = 12, false, 0, 1
getGameTime = function() return { getTimeOfDay = function() return hour end } end
RainManager = { isRaining = function() return raining end }
getClimateManager = function() return { getPrecipitationIntensity = function() return intensity end } end

local zoneDefs = { Forest = { name = "Forest" } }
local itemDefs = {}
for fullType in pairs(weights) do itemDefs[fullType] = { type = fullType, minCount = 1, maxCount = 1, skill = 0 } end
local surveyed = 0
forageSystem = {
    itemDefs = itemDefs, zoneDefs = zoneDefs,
    getForageZoneAt = function(x, y)
        surveyed = surveyed + 1
        if x >= 40 and x <= 70 and y >= 0 and y <= 30 then return forageData.wood end
        return nil
    end,
    createForageIcons = function() return {} end,
    takeItem = function(zoneData) zoneData.itemsLeft = zoneData.itemsLeft - 1 end,
    isForageable = function() return true end,
    addOrDropItems = function(_, inventory, items)
        for index = 0, items:size() - 1 do inventory[#inventory + 1] = items:get(index) end
    end,
    doFatiguePenalty = function() end, doEndurancePenalty = function() end, giveXP = function() end,
}
forageClient = { updateIcon = function(zoneData, id, icon) forageData[zoneData.id].forageIcons[id] = icon end }
local function spot(id, x, y, itemType, catName)
    return { id = id, x = x, y = y, z = 0, itemType = itemType, catName = catName }
end
forageData = { wood = { id = "wood", name = "Forest", itemsLeft = 8, forageIcons = {} } }
local wood = forageData.wood
wood.forageIcons.a = spot("a", 44, 12, "Base.Dogbane", "WildPlants")
wood.forageIcons.b = spot("b", 47, 12, "Base.BerryBlack", "Berries")
wood.forageIcons.trash = spot("trash", 43, 12, "Base.Dogbane", "Trash")
wood.forageIcons.far = spot("far", 90, 12, "Base.Dogbane", "WildPlants")

local clock = 0
local tiles = {}
local function tile(x, y, z)
    if z ~= 0 or x < 0 or y < 0 or x > 120 or y > 60 then return nil end
    local key = x .. "," .. y
    tiles[key] = tiles[key] or { x = x, y = y, z = 0, outside = x >= 20 }
    return tiles[key]
end
local actor = { id = "sc-fern", items = {}, at = tile(30, 12, 0) }
local player = { id = "player", at = tile(31, 12, 0) }
local function contains(items, object)
    for index, value in ipairs(items) do if value == object then return index end end
end
SC.GameplayUtil = {
    idOf = function(who) return who.id end,
    nowMs = function() return clock end,
    config = function() return 30 end,
    modData = function(item) return item and item.data end,
    inventory = function(who) return who.items end,
    inventoryItems = function(items, limit)
        local result = {}
        for index = 1, math.min(#items, limit) do result[index] = items[index] end
        return result
    end,
    inventoryContains = function(items, item) return contains(items, item) ~= nil end,
    containerHasRoom = function(container) return #container < (container.capacity or 99) end,
    itemType = function(item) return item and item.type end,
    itemWeight = function(item) return item.weight end,
    itemPhrase = function(item) return "some " .. tostring(item.type) end,
    characterStatValue = function(_, name, fallback) return name == "ENDURANCE" and endurance or fallback end,
    squareOf = function(value) return value.at or value end,
    position = function(value) if value then return value.x, value.y, value.z end end,
    gridSquare = tile,
    squareStaticBlocker = function(square) return square.blocked and square or nil end,
    edgeBlocked = function() return false end,
    sameFloor = function() return true end,
    distance = function(a, b)
        local dx, dy = a.at.x - b.at.x, a.at.y - b.at.y
        return math.sqrt(dx * dx + dy * dy)
    end,
    call = function(object, method, value)
        if object == nil then return nil, false end
        if method == "isOutside" then return object.outside == true, true end
        if method == "HasStairs" then return false, true end
        if method == "getPerkLevel" then return 0, true end
        if method == "getPoisonPower" then return object.poison, true end
        if method == "getContainer" then return actor.items, true end
        if type(object) == "table" and type(object[method]) == "function" then return object[method](object, value), true end
        return nil, false
    end,
}

local resident = { role = "forager", duty = true }
local base = { id = "camp", zones = { { kind = "area", x1 = 20, y1 = 4, x2 = 36, y2 = 20, z = 0 } } }
local job
local shelves = {
    food = { id = "food", category = "food", items = {} },
    medical = { id = "medical", category = "medical", items = {} },
    crafting = { id = "crafting", category = "crafting", items = {} },
    general = { id = "general", category = "general", items = {} },
}
SC.BaseLife = {
    active = function() return base end,
    withinWorkReach = function(at) return at.x >= -10 and at.x <= 66 and at.y >= -26 and at.y <= 50 and at.z == 0 end,
    foragerJobFor = function(id) return job and job.assignedId == id and job or nil end,
    job = function(id) return job and job.id == id and job or nil end,
    enqueueJob = function(spec)
        if job then return false, "forage_job_already_queued" end
        job = spec
        job.id, job.state, job.reservedBy = "job:" .. tostring(clock), "reserved", spec.assignedId
        return true, job
    end,
    foodDepositRows = function() return { shelves.food } end,
    depositStorageRows = function(category) return shelves[category] and { shelves[category] } or {} end,
    resolveContainer = function(row) return row.items end,
    storageAcceptsDeposit = function() return true end,
}
local categories = { ["Base.Dogbane"] = "crafting", ["Base.BerryBlack"] = "fresh_food",
    ["Base.Plantain"] = "medical", ["Base.Stone2"] = "farming" }
local deposits = 0
SC.BaseWork = {
    classifyItem = function(item) return categories[item.type], true end,
    depositToStorage = function(who, _, row, container, item)
        deposits = deposits + 1
        table.remove(who.items, assert(contains(who.items, item)))
        container[#container + 1] = item
        return true, "base_supply_returned"
    end,
}
local navigation = { result = true }
SC.Navigation = { requestAny = function(_, candidates, mode, intent)
    navigation.last = { candidates = candidates, mode = mode, intent = intent }
    if navigation.result ~= true then return false, "no_path" end
    if navigation.arrive then
        actor.at = candidates[1]
        return true, "arrived", candidates[1]
    end
    return true, "moving"
end }
local work
SC.NativeActions = {
    workActionStatus = function(_, jobId)
        if not work then return "none" end
        if work.jobId ~= jobId then return "different" end
        if work.done == nil then return "active" end
        return work.done and "completed" or "failed", work.reason
    end,
    finishWork = function() work = nil; return true end,
    cancelWork = function() work = nil; return true end,
    startForaging = function(_, intent)
        if work then return false, "work_action_pending" end
        if not intent.validate() then return false, "foraging_intent_changed" end
        work = { jobId = intent.jobId, intent = intent }
        return true, "foraging_timed_action_started"
    end,
}
local spoken = {}
SC.Dialogue = { say = function(who, topic, _, arguments)
    spoken[#spoken + 1] = { actor = who, topic = topic, arguments = arguments }
    return true
end }

local function plan()
    clock = clock + 2600
    return Forager.ensureAutomaticJob(actor, resident)
end
local function complete()
    job.state = "completed"
    job = nil
end
-- A survey older than ten minutes is redone a few squares per pulse.
local function planReady()
    for _ = 1, 40 do
        local queued = plan()
        if queued or Forager.status(actor.id) ~= "forager_surveying" then return queued end
    end
end
-- Drive the verified pick: approach, start, then complete the native action.
local function pick()
    navigation.arrive = true
    check(Forager.update(actor, {}, job, player), "the forager walks to the spot and starts the pick")
    check(work and work.intent.square == tile(job.target.x, job.target.y, 0), "the pick faces the exact spot square")
    check(work.intent.validate(), "the queued pick still owns the spot")
    local okay, detail = work.intent.effect()
    work.done, work.reason = okay, detail
    local handled, reason, terminal, completed = Forager.update(actor, {}, job, player)
    check(handled and completed and not terminal, "a verified pick completes the visit: " .. tostring(reason))
    complete()
    return reason
end

-- Survey: bounded sampling, no job until the zones are known.
check(not plan() and Forager.status(actor.id) == "forager_surveying", "the first pulses survey forage ground")
check(surveyed <= 12, "one pulse samples at most 12 squares: " .. surveyed)
for _ = 1, 40 do
    if job then break end
    plan()
end
check(job and job.type == "forage" and job.target.spot == "a" and job.target.zone == "wood",
    "the nearest allowed spot is scheduled, never town trash: " .. tostring(job and job.target.spot))
check(Forage.claimedByOther("a", "sc-other", clock), "the scheduled spot is claimed for this forager")
check(Forager.status(actor.id) == "forager_foraging", "the panel reads Foraging nearby")
check(not plan(), "one forage job at a time")

-- Approach without arriving keeps walking; the spot's own square is offered.
navigation.arrive = false
local handled, reason = Forager.update(actor, {}, job, player)
check(handled and reason == "forager_approaching" and navigation.last.intent.action == "approach_forage"
    and navigation.last.intent.workReach == true, "the forager walks to the spot inside work reach")
check(navigation.last.candidates[1] == tile(44, 12, 0), "the spot's own square is the first place to stand")
check(not work, "no pick starts before the forager stands beside the spot")
check(pick() == "forager_found" and #actor.items == 1 and Forage.receipt(actor.items[1]).owner == actor.id,
    "the pick brings the find home with a receipt")
check(wood.forageIcons.a == nil and not Forage.claimedByOther("a", "sc-other", clock),
    "the taken spot is gone and its claim released")
check(#spoken == 1 and spoken[1].topic == "forage.found" and spoken[1].arguments[1] == "some Base.Dogbane",
    "a find within sight of the player gets one line")

-- The next spot is berries; a second line waits three minutes.
player.at = tile(46, 12, 0)
plan()
check(job and job.target.spot == "b", "the forager moves on to the next spot")
check(pick() == "forager_found" and #spoken == 1, "a second find within three minutes stays quiet")

-- A stale spot completes the visit without a pick; an unreachable one rests.
wood.forageIcons.c = spot("c", 50, 12, "Base.Plantain", "MedicinalPlants")
wood.forageIcons.d = spot("d", 52, 12, "Base.Dogbane", "WildPlants")
plan()
check(job and job.target.spot == "c", "a medicinal plant is the next spot")
wood.forageIcons.c = nil
local handled, reason, terminal, completed = Forager.update(actor, {}, job, player)
check(handled and completed and reason == "forager_spot_gone" and not work, "a spot the player took first ends the visit")
complete()
plan()
check(job and job.target.spot == "d", "the forager picks the next spot")
navigation.result = false
handled, reason, terminal, completed = Forager.update(actor, {}, job, player)
check(completed and reason == "forager_spot_unreachable", "an unreachable spot ends the visit")
complete()
navigation.result = true
check(Forage.nearest(actor, wood, { x = 52, y = 12 }, function() return true end, clock) ~= wood.forageIcons.d,
    "the unreachable spot rests")

-- An interrupted pick takes nothing and the spot rests.
wood.forageIcons.e = spot("e", 54, 12, "Base.Dogbane", "WildPlants")
plan()
check(job and job.target.spot == "e", "the forager tries another spot")
navigation.arrive = true
Forager.update(actor, {}, job, player)
work.done, work.reason = false, "foraging_intent_changed"
handled, reason, terminal, completed = Forager.update(actor, {}, job, player)
check(completed and reason == "foraging_intent_changed" and wood.forageIcons.e ~= nil,
    "an interrupted pick leaves the spot")
complete()

-- The queued pick loses its intent when the spot vanishes or night falls.
clock = clock + 700000
planReady()
check(job and job.target.spot == "e", "the rested spot comes back after ten minutes")
Forager.update(actor, {}, job, player)
local queued = work
hour = 22
check(not queued.intent.validate(), "night cancels a queued pick's intent")
hour = 12
local kept = wood.forageIcons.e
wood.forageIcons.e = nil
check(not queued.intent.validate(), "a vanished spot cancels a queued pick's intent")
wood.forageIcons.e = kept
check(Forager.cancel(actor, "danger", job) and work == nil, "danger cancels the exact pick")
check(not Forage.claimedByOther("e", "sc-other", clock), "cancellation releases the claim")
work = { jobId = "job:expedition" }
check(Forager.cancel(actor, "danger", { id = "job:other", target = {} }) and work.jobId == "job:expedition",
    "cancelling another job leaves a foreign native action alone")
work = nil
complete()

-- Dusk with finds in the bag: home first, an hour before the camp's 21:00
-- night rule. Berries go to the kitchen shelf, dogbane to Crafting, and
-- every stored find loses its receipt.
hour = 19.9
check(Forager.fieldOpen(actor) == true, "the forager is still out just before 20:00")
hour = 20
plan()
check(job and job.target.store and Forager.status(actor.id) == "forager_storing",
    "at dusk the forager carries the finds home")
local steps = 0
repeat
    handled, reason, terminal, completed = Forager.update(actor, {}, job, player)
    steps = steps + 1
until completed or steps > 10
check(completed and reason == "forager_finds_stored" and #actor.items == 0, "every find is put away")
check(#shelves.food.items == 1 and shelves.food.items[1].type == "Base.BerryBlack", "berries go to food storage")
check(#shelves.crafting.items == 1 and Forage.receipt(shelves.crafting.items[1]) == nil,
    "dogbane goes to Crafting storage without its receipt")
complete()

-- Daylight, rain and rest with an empty bag.
hour = 5
check(not plan() and not job and Forager.status(actor.id) == "forager_needs_daylight", "no foraging before dawn")
hour, raining, intensity = 12, true, 0.2
planReady()
check(job and not job.target.store, "a drizzle does not stop the forager")
complete()
intensity = 0.6
check(not plan() and not job and Forager.status(actor.id) == "forager_rain", "heavy rain stops new picks")
raining, endurance = false, 0.4
check(not plan() and not job and Forager.status(actor.id) == "forager_tired", "a worn-out forager rests")
endurance = 1

-- Heavy finds: 8 kg sends the forager home; a find whose shelf the camp
-- lacks goes to General storage, and full storage blocks for a retry.
wood.forageIcons.d, wood.forageIcons.e = nil, nil
for index = 1, 3 do wood.forageIcons["s" .. index] = spot("s" .. index, 56 + index, 12, "Base.Stone2", "Stones") end
player.at = tile(20, 40, 0)
local heard = #spoken
for _ = 1, 3 do
    plan()
    check(job and not job.target.store, "a light bag keeps the forager out")
    pick()
end
check(#spoken == heard, "no find is announced out of the player's sight")
wood.forageIcons.s4 = spot("s4", 61, 12, "Base.Dogbane", "WildPlants")
plan()
check(job and job.target.store, "8 kg of finds sends the forager home with spots still to pick")
handled = Forager.update(actor, {}, job, player)
check(handled and #shelves.general.items == 1, "a find with no shelf of its own goes to General storage")
shelves.general.items.capacity = 1
handled, reason, terminal = Forager.update(actor, {}, job, player)
check(not handled and reason == "forager_storage_full_or_unavailable" and terminal,
    "full storage blocks the put-away for a retry")
check(Forager.status(actor.id) == "forager_storage_full", "the panel says storage is full")
shelves.general.items.capacity = nil
complete()

-- Nothing left: trash and out-of-reach spots stay; the forager waits.
for id in pairs(wood.forageIcons) do if id ~= "far" and id ~= "trash" then wood.forageIcons[id] = nil end end
while #actor.items > 0 do table.remove(actor.items) end
check(not plan() and not job and Forager.status(actor.id) == "forager_nothing_left",
    "trash and out-of-reach spots leave nothing to forage")
wood.forageIcons.g = spot("g", 50, 14, "Base.Dogbane", "WildPlants")
check(not plan() and not job, "an empty patch is not searched again within a minute")
clock = clock + 60000
check(plan() and job and job.target.spot == "g", "regrowth is picked up after the wait")
complete()

check(not Forager.ensureAutomaticJob(actor, { role = "trapper", duty = true }), "only Foragers forage")
SC_TEST_REPORT = "FORAGER_WORK_PASS checks=" .. tostring(checks)
