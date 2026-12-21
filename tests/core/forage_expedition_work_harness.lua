-- SPDX-License-Identifier: MIT
-- The forage expedition worker with every engine boundary stubbed: survey,
-- spot choice by focus, the shared stock pick, carrying limits, when a crew
-- is full or the site is empty, stopping, and loading finds into the car.
local SC = LivingFellows
local checks = 0
local function check(value, why)
    checks = checks + 1
    assert(value, "forage expedition " .. checks .. ": " .. why)
end

local now, hour, raining = 1000000, 10, false
local cells = {}
local function tile(x, y)
    local key = x .. ":" .. y
    cells[key] = cells[key] or { x = x, y = y, z = 0, isOutside = function() return true end }
    return cells[key]
end
for x = 440, 560 do for y = 440, 560 do tile(x, y) end end

local function newActor(id, x, y)
    local inventory = { items = {} }
    function inventory:getEffectiveCapacity() return 50 end
    function inventory:getCapacityWeight()
        local total = 0
        for _, value in ipairs(self.items) do total = total + (value.weight or 0) end
        return total
    end
    return { id = id, x = x, y = y, inventory = inventory, limit = 40 }
end
local picker, partner = newActor("picker", 500, 500), newActor("partner", 501, 500)

local zone = { id = "zone:1", name = "Forest", stock = 50, spots = {} }
local nextItem = 0
local function spot(id, x, y, category, itemType, items)
    local finds = {}
    for index = 1, items or 1 do
        nextItem = nextItem + 1
        finds[index] = { id = "find:" .. nextItem, type = itemType, weight = 0.1 }
    end
    local value = { id = id, x = x, y = y, catName = category, itemType = itemType, finds = finds }
    zone.spots[#zone.spots + 1] = value
    return value
end
local claims, failed, released, spoken = {}, {}, {}, 0
SC.Forage = {
    zoneAt = function() return zone end,
    stock = function(at) return at.stock end,
    topUp = function() return false end,
    nearest = function(actor, at, from, accept, _, budget)
        local best, bestDistance, examined = nil, nil, 0
        for _, candidate in ipairs(at.spots) do
            if examined >= budget then break end
            examined = examined + 1
            if not candidate.gone and accept(candidate) then
                local distance = math.sqrt((candidate.x - from.x)^2 + (candidate.y - from.y)^2)
                if not bestDistance or distance < bestDistance then best, bestDistance = candidate, distance end
            end
        end
        return best, bestDistance, examined
    end,
    claim = function(id, actorId)
        if claims[id] and claims[id] ~= actorId then return false end
        claims[id] = actorId
        return true
    end,
    release = function(id, actorId)
        if claims[id] == actorId then claims[id] = nil end
        released[#released + 1] = id
    end,
    markFailed = function(id) failed[id] = true end,
    spotPresent = function(_, value) return not value.gone end,
    take = function(actor, _, value, _, _, validateCargo)
        if validateCargo then
            local okay, why = validateCargo(value.finds)
            if not okay then return nil, why end
        end
        for _, find in ipairs(value.finds) do actor.inventory.items[#actor.inventory.items + 1] = find end
        value.gone = true
        return { items = value.finds }
    end,
}
SC.ForagerWork = {
    DAY_START = 6, DAY_END = 20,
    gameHour = function() return hour end,
    fieldOpen = function()
        if hour < 6 or hour >= 20 then return false, "forager_needs_daylight" end
        if raining then return false, "forager_rain" end
        return true
    end,
    besideSpot = function(actor, at) return math.abs(actor.x - at.x) <= 1 and math.abs(actor.y - at.y) <= 1 end,
    standSquares = function(at) return { tile(at.x + 1, at.y) } end,
    speakFind = function() spoken = spoken + 1 end,
}
SC.ExpeditionForests = { forageType = function(name) return name == "Forest" end }
local statuses, intents, cancelled, starts = {}, {}, 0, 0
SC_TEST_NATIVE_STARTERS.replace({
    workActionStatus = function(actor, jobId)
        local row = statuses[actor]
        if not row then return nil end
        if row.jobId ~= jobId then return "different" end
        return row.status, row.reason
    end,
    finishWork = function(actor) statuses[actor] = nil; return true end,
    cancelWork = function(actor) statuses[actor], cancelled = nil, cancelled + 1; return true end,
    startForaging = function(actor, intent)
        intents[actor], starts = intent, starts + 1
        statuses[actor] = { jobId = intent.jobId, status = "active" }
        return true
    end,
})
SC.Navigation = {
    requestAny = function(actor, stands, _, options)
        assert(options.action == "approach_forage_expedition", "forage approach is labelled")
        actor.x, actor.y = stands[1].x, stands[1].y
        return true, "walking"
    end,
    peek = function() return nil end,
    cancel = function() end,
}
SC.Logistics = {
    expeditionLoadFull = function(actor) return actor.loadFull == true end,
    physicalLoadLimit = function(actor)
        local load = 0
        for _, value in ipairs(actor.inventory.items) do load = load + (value.weight or 0) end
        return load, actor.limit
    end,
}
SC.PersonalItems = { walkActorInventory = function(actor, visit)
    for _, value in ipairs(actor.inventory.items) do visit(value) end
    return true, true
end }
local trunk, locked = { items = {} }, false
SC.VehicleUnload = { stashExact = function(actor, _, value)
    if locked then return false, "car_trunk_locked" end
    for index, held in ipairs(actor.inventory.items) do
        if held == value then
            table.remove(actor.inventory.items, index)
            trunk.items[#trunk.items + 1] = value
            return true, "car_item_stowed"
        end
    end
    return false, "car_trunk_item_changed"
end }
SC.GameplayUtil = {
    nowMs = function() return now end,
    idOf = function(actor) return actor and actor.id end,
    position = function(value) return value.x, value.y, value.z or 0 end,
    gridSquare = function(x, y) return cells[x .. ":" .. y] end,
    call = function(object, method, ...)
        if not object or type(object[method]) ~= "function" then return nil, false end
        return object[method](object, ...), true
    end,
    distance = function(a, b) return math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2) end,
    inventory = function(actor) return actor.inventory end,
    itemWeight = function(value) return value.weight end,
    itemStableId = function(value) return value.id end,
    diagnostic = function() end,
}

local Work = SC.ForageExpedition
local scout = { forage = { site = { anchor = { x = 500, y = 500, z = 0 } }, focus = "medicinal" },
    search = { acquisitions = {} } }
local crew = { { actor = picker }, { actor = partner } }
local function active() return scout end
local function record(actor, report)
    for _, find in ipairs(report.items) do
        scout.search.acquisitions[#scout.search.acquisitions + 1] =
            { id = find.id, itemType = find.type, memberId = actor.id }
    end
end
local function step(actor, wait)
    now = now + (wait or 2100)
    return Work.update(actor, scout, "trip:1", nil, active, record)
end
local function finishPick(actor)
    local intent = intents[actor]
    check(intent and intent.validate(), "the stock pick is still valid when it lands")
    local okay, why = intent.effect()
    statuses[actor].status, statuses[actor].reason = okay and "completed" or "failed", why
    return step(actor)
end
-- Plan, walk and start one pick; returns the reason the worker last gave.
local function pickNext(actor)
    local reason
    for _ = 1, 8 do
        local _, why = step(actor)
        reason = why
        if why == "forage_picking" and intents[actor] and statuses[actor] then return reason end
        if why == "forage_no_matching_spots" or why == "forage_bag_full" then return reason end
    end
    return reason
end

-- Launch: daylight with time to get there and back, and no heavy rain.
hour = 5
check(Work.launchReason(picker) == "forage_launch_dark", "no forage trips before dawn")
hour = 21
check(Work.launchReason(picker) == "forage_launch_dark", "no forage trips after dusk")
hour = 18.5
check(Work.launchReason(picker) == "forage_launch_late", "no forage trips that would arrive at dusk")
hour = 17.9
check(Work.launchReason(picker) == nil, "an afternoon trip still leaves")
hour, raining = 10, true
check(Work.launchReason(picker) == "forage_launch_rain", "no forage trips in heavy rain")
check(Work.weatherReason(picker) == "forage_heavy_rain", "heavy rain also ends a trip under way")
raining = false
check(Work.launchReason(picker) == nil, "a dry morning trip leaves")

-- Focus: the nearer berry bush is skipped by a medicinal trip.
local berries = spot("berries", 501, 501, "Berries", "Base.BerryGeneric1")
local plantain = spot("plantain", 505, 500, "MedicinalPlants", "Base.Plantain")
check(pickNext(picker) == "forage_picking" and claims[plantain.id] == "picker" and not claims[berries.id],
    "a medicinal trip walks past berries to the plantain")
check(select(2, finishPick(picker)) == "forage_picked" and #scout.search.acquisitions == 1
    and scout.search.acquisitions[1].memberId == "picker" and spoken == 1 and claims[plantain.id] == nil,
    "the exact find is recorded for its picker and the spot claim is released")

-- Dusk: no new pick starts.
hour = 20
local before = starts
local _, dusk = step(picker)
check(dusk == "forager_needs_daylight" and starts == before, "no pick starts at dusk")
hour = 10

-- The 64-find ledger: a two-find spot does not fit at 63, a single find does.
for index = 2, 63 do
    scout.search.acquisitions[index] = { id = "old:" .. index, itemType = "Base.Plantain", memberId = "partner" }
end
local pair = spot("pair", 503, 503, "MedicinalPlants", "Base.Comfrey", 2)
intents[picker] = nil
check(pickNext(picker) == "forage_picking" and claims[pair.id] == "picker", "the worker goes for the pair")
local _, refused = finishPick(picker)
check(refused == "forage_cargo_limit" and not pair.gone and #scout.search.acquisitions == 63
    and not failed[pair.id], "a pick that would pass 64 finds is refused and leaves the spot for others")
local single = spot("single", 506, 506, "MedicinalPlants", "Base.Plantain")
intents[picker] = nil
check(pickNext(picker) == "forage_picking" and claims[single.id] == "picker", "a single find still fits")
finishPick(picker)
check(#scout.search.acquisitions == 64 and single.gone, "the 64th find is taken")

-- With only refused spots left the worker is out of room, not out of forage.
intents[picker] = nil
local reason
for _ = 1, 6 do reason = select(2, step(picker)) end
check(reason == "forage_no_matching_spots" and Work.completion(scout, { { actor = picker } }) == "forage_team_full",
    "a crew that can only see spots it cannot carry reports it is out of room")

-- A worker that finds nothing at all calls the site empty, but not at once.
local barren = { forage = { site = scout.forage.site, focus = "materials" }, search = { acquisitions = {} } }
local function barrenStep()
    now = now + 2100
    return select(2, Work.update(partner, barren, "trip:2", nil, function() return barren end, record))
end
for _ = 1, 8 do if barrenStep() == "forage_no_matching_spots" then break end end
check(Work.completion(barren, { { actor = partner } }) == nil, "one empty look does not end the trip")
for _ = 1, 4 do barrenStep() end
check(Work.completion(barren, { { actor = partner } }) == "forage_site_empty",
    "after eight seconds without a matching spot the site is empty")
pair.gone = true
check(Work.completion(scout, crew) == nil, "a crew with a worker still busy is not done")

-- A full pack ends that worker's picking.
partner.loadFull = true
local _, packed = step(partner)
check(packed == "forage_bag_full" and Work.completion(scout, crew) == "forage_team_full",
    "two full workers end the trip for lack of room")
partner.loadFull = nil

-- Stopping mid-pick cancels the stock action and frees the spot.
local fresh = { forage = { site = scout.forage.site, focus = "medicinal" }, search = { acquisitions = {} } }
local herb = spot("herb", 499, 499, "MedicinalPlants", "Base.Plantain")
intents[partner] = nil
for _ = 1, 8 do
    now = now + 2100
    local _, why = Work.update(partner, fresh, "trip:3", nil, function() return fresh end, record)
    if why == "forage_picking" and statuses[partner] then break end
end
check(statuses[partner] and claims[herb.id] == "partner", "the partner is picking the herb")
check(Work.stop(fresh, partner, "forage_returning") and cancelled == 1 and claims[herb.id] == nil
    and not statuses[partner], "stopping cancels the stock pick and releases its spot")

-- Boarding home: only this worker's exact finds go into an open trunk.
local mine = picker.inventory.items[1]
picker.inventory.items[#picker.inventory.items + 1] = { id = "personal", type = "Base.Apple", weight = 0.2 }
locked = true
check(not Work.loadCar(picker, scout, {}) and #trunk.items == 0, "a locked trunk leaves every find with its carrier")
local other = { forage = { site = scout.forage.site, focus = "medicinal" }, search = scout.search }
locked = false
local stowed = 0
for _ = 1, 10 do
    local working = Work.loadCar(picker, other, {})
    if not working then break end
    stowed = #trunk.items
end
check(stowed == 2 and trunk.items[1] ~= nil and (trunk.items[1] == mine or trunk.items[2] == mine)
    and picker.inventory.items[1].id == "personal", "both recorded finds are stowed and the apple stays")
SC_TEST_REPORT = "FORAGE_EXPEDITION_WORK_PASS checks=" .. checks
print(SC_TEST_REPORT)
