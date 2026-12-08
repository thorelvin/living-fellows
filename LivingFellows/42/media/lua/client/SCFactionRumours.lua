-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Rumours = {}
SC.FactionRumours = Rumours

local HOUSEHOLD_RANGE = 400
local WATER_RANGE = 120
local LOOKUP_RANGE = 62
local RETRY_MS = 60000
local LOOKUP_SLICE_MS = 300
local SIGHTING_RADIUS = 24
local MIN_HORDE = 8
local MAX_OBSERVATIONS = 24
local SIGHTING_HOURS = 48
local EMPTY_SEARCH_HOURS = 6
local results = setmetatable({}, { __mode = "k" })
local sources = { legacy = true, camp = true, household = true, house = true,
    water = true, sighting = true }

local function U() return SC.GameplayUtil end

local function worldHour()
    if type(getGameTime) == "function" then
        local time = getGameTime()
        if time then return time:getWorldAgeHours() end
    end
    return U().nowMs() / 3600000
end

local function houseAnchor(group)
    return group and group.house and group.house.anchor
end

local function isHousehold(group)
    local factions = SC.Factions
    return group and group.archetype == "barricaded_household" and not group.oddball
        and factions and factions.isActiveGroup(group) and houseAnchor(group) ~= nil
end

local function distanceSq(a, b)
    return (a.x - b.x)^2 + (a.y - b.y)^2
end

local function state(group)
    local row = results[group]
    if not row then
        row = {}
        results[group] = row
    end
    return row
end

local function hasReport(group, source)
    for _, row in ipairs(group.life.rumours) do
        if row.source == source and row.shared == true then return true end
    end
    return false
end

function Rumours.initialize(life)
    for _, row in ipairs(life.rumours) do
        if type(row) == "table" and row.source == nil then row.source = "legacy" end
    end
end

local function nearestHousehold(group)
    local factions = SC.Factions
    local anchor = houseAnchor(group)
    local best, bestDistance
    for _, other in ipairs(factions.list(false)) do
        if other ~= group and other.id ~= group.id and isHousehold(other)
            and other.standing ~= "Hostile" and other.lifecycle ~= "hostile" then
            local gap = distanceSq(anchor, houseAnchor(other))
            if gap > 0 and gap <= HOUSEHOLD_RANGE^2
                and (not best or gap < bestDistance or gap == bestDistance and other.id < best.id) then
                for _, member in ipairs(other.members or {}) do
                    if factions.memberIsPresent(member) then
                        best, bestDistance = other, gap
                        break
                    end
                end
            end
        end
    end
    return best
end

function Rumours.recentSighting(group, hour)
    local sighting = group.life and group.life.rumourSighting
    if sighting and hour >= sighting.hour and hour - sighting.hour < SIGHTING_HOURS then
        return sighting
    end
end

local function leadPositions(group, hour)
    local life = group.life
    local other = not hasReport(group, "household") and nearestHousehold(group) or nil
    local cache = life.rumourCache
    local cacheReady = cache and cache.preparation == "ready"
        and cache.progress and cache.progress.spawn and cache.progress.spawn.state == "spawned"
    return other,
        not hasReport(group, "house") and cacheReady and cache or nil,
        not hasReport(group, "water") and life.rumourWater or nil,
        not hasReport(group, "sighting") and Rumours.recentSighting(group, hour) or nil
end

function Rumours.pendingCount(group, hour)
    if not isHousehold(group) then return 0 end
    local household, cache, water, sighting = leadPositions(group, hour)
    return (household and 1 or 0) + (cache and 1 or 0)
        + (water and 1 or 0) + (sighting and 1 or 0)
end

local function hash(value)
    local number = 5381
    for index = 1, #value do number = (number * 33 + string.byte(value, index)) % 2147483647 end
    return number
end

local function report(group, source, sourceId, kind, label, origin, day)
    local id = group.id .. ":" .. source .. ":" .. sourceId
    local angle = (hash(id) % 6283) / 1000
    local offset = group.standing == "Trusted" and 9 or 19
    local x = math.floor(origin.x + math.cos(angle) * offset + 0.5)
    local y = math.floor(origin.y + math.sin(angle) * offset + 0.5)
    local uncertainty = math.ceil(math.sqrt(distanceSq({ x = x, y = y }, origin)))
    return {
        id = id, source = source, sourceId = sourceId, kind = kind, label = label,
        x = x, y = y, z = origin.z or 0, sourceX = origin.x, sourceY = origin.y,
        reportedDay = day, accuracy = uncertainty, uncertaintyRadius = uncertainty,
        precisionSource = "trust",
    }
end

function Rumours.next(group, player, hour)
    if not isHousehold(group) then return nil, "no_unshared_rumours" end
    local household, cache, water, sighting = leadPositions(group, hour)
    local day = math.floor(hour / 24)
    if household then
        return report(group, "household", household.id, "household",
            U().text("UI_SC_Faction_HouseholdRumour", "Household reported"),
            houseAnchor(household), day)
    end
    if cache then
        return report(group, "house", cache.houseId, "supply_cache",
            U().text("UI_SC_Faction_CacheRumour", "Stocked house reported"), cache.target, day)
    end
    if water then
        return report(group, "water", water.id, "water_source",
            U().text("UI_SC_Faction_WaterRumour", "Water reported"), water, water.day)
    end
    if sighting then
        local label = U().text("UI_SC_Faction_HordeRumour",
            "Horde sighted (" .. tostring(sighting.count) .. " seen)", sighting.count)
        local row = report(group, "sighting", tostring(sighting.hour), "horde", label,
            sighting, math.floor(sighting.hour / 24))
        row.observedCount = sighting.count
        return row
    end
    local plannedCache = group.life.rumourCache
    local receipt = plannedCache and plannedCache.progress.spawn
    local cacheDone = receipt and receipt.state ~= "pending"
    local row = state(group)
    local current = U().nowMs()
    -- Promise a lookup only while one can still turn something up. Water is
    -- looked for once a session; an empty house search rests for a few hours.
    local cacheOpen = not cacheDone and hour >= (row.cacheQuietUntilHour or -math.huge)
    local waterOpen = not group.life.rumourWater and not row.waterSearched
    if player and (cacheOpen or waterOpen) and current >= (row.retryAt or 0) then
        row.requested = true
        return nil, "rumour_search_pending"
    end
    return nil, "no_unshared_rumours"
end

function Rumours.remember(life, reportRow, maximum)
    local history = life.rumours
    if #history >= maximum then
        for index, row in ipairs(history) do
            if row.source == "camp" or row.source == "legacy" and row.shared ~= true then
                table.remove(history, index)
                break
            end
        end
    end
    if #history < maximum then history[#history + 1] = reportRow end
end

local function cacheClaims(group)
    local claimed = {}
    for _, other in ipairs(SC.Factions.list(false)) do
        local cache = other ~= group and other.life and other.life.rumourCache or nil
        if cache and cache.houseId then claimed[cache.houseId] = true end
    end
    return claimed
end

local function lookForWater(group, origin, hour)
    local fishing = SC.Fishing
    if not fishing or not fishing.bankNearPoint then return end
    local bank = fishing.bankNearPoint(origin, origin, WATER_RANGE, nil, true)
    local water = bank and bank.knowledge == "loaded_water_confirmed" and bank.water or nil
    if not water then return end
    group.life.rumourWater = { id = bank.id, x = math.floor(water.x),
        y = math.floor(water.y), z = water.z or 0, day = math.floor(hour / 24) }
end

function Rumours.pulseGroup(group, player, hour, current)
    if not player then return end
    local life = group.life
    local row = results[group]
    local cache = life.rumourCache
    -- A prepared cache follows the target's stream, including after a reload.
    local awaitingStock = cache and cache.preparation == "ready"
        and (not cache.progress.spawn or cache.progress.spawn.state == "pending")
    if not (row and row.requested) and not awaitingStock then return end
    if not isHousehold(group) then return end
    local anchor = houseAnchor(group)
    if row and current < (row.nextLookup or 0) then return end
    local x, y = U().position(player)
    if not x then return end
    local position = { x = x, y = y }
    local nearHousehold = distanceSq(position, anchor) <= LOOKUP_RANGE^2
    if not nearHousehold and not (awaitingStock
        and distanceSq(position, cache.target) <= LOOKUP_RANGE^2) then return end
    row = row or state(group)
    row.nextLookup = current + LOOKUP_SLICE_MS
    local contracts = SC.FactionContracts
    if not contracts or not contracts.prepareRumourCache then return end
    hour = hour or worldHour()
    if nearHousehold and row.requested and not row.waterSearched and not life.rumourWater then
        row.waterSearched = true
        lookForWater(group, anchor, hour)
    end
    if not cache then
        cache = { id = group.id .. ":rumour_cache", kind = "retrieve_item", preparation = "pending",
            progress = {}, questItem = { label = "supplies" } }
        life.rumourCache = cache
    end
    local ready, reason = contracts.prepareRumourCache(group, cache, player, cacheClaims(group))
    if ready or reason ~= "house_searching" and reason ~= "house_search_deferred"
        and reason ~= "quest_target_searching" then
        row.requested, row.retryAt = false, current + RETRY_MS
        if not ready then row.cacheQuietUntilHour = hour + EMPTY_SEARCH_HOURS end
    end
end

-- The combat perception snapshot already validated native character LOS. Read
-- one bounded, recent observation and never query or direct zombie navigation.
function Rumours.observe(group, actor, snapshot)
    if type(snapshot) ~= "table" or snapshot.valid ~= true or snapshot.actor ~= actor
        or type(snapshot.threats) ~= "table"
        or (tonumber(snapshot.threatCount) or 0) < MIN_HORDE or not group.life
        or not isHousehold(group) then return end
    local anchor, current = houseAnchor(group), U().nowMs()
    local origin = snapshot.origin
    if not origin or not snapshot.time or snapshot.time > current or current - snapshot.time > 1200
        or (origin.z or 0) ~= (anchor.z or 0)
        or distanceSq(origin, anchor) > SIGHTING_RADIUS^2 then return end
    local row = state(group)
    if current < (row.nextObservation or 0) then return end
    row.nextObservation = current + 2000
    local seen, count, totalX, totalY = {}, 0, 0, 0
    for index = 1, math.min(MAX_OBSERVATIONS, #snapshot.threats) do
        local threat = snapshot.threats[index]
        if threat.visible == true and threat.obstructed ~= true and threat.actor
            and not seen[threat.actor] and threat.x and threat.y
            and (threat.z or 0) == (anchor.z or 0)
            and distanceSq(threat, anchor) <= SIGHTING_RADIUS^2 then
            seen[threat.actor] = true
            count, totalX, totalY = count + 1, totalX + threat.x, totalY + threat.y
        end
    end
    if count < MIN_HORDE then return end
    group.life.rumourSighting = { x = math.floor(totalX / count),
        y = math.floor(totalY / count), z = anchor.z or 0, hour = worldHour(), count = count }
end

local function finite(number)
    return type(number) == "number" and number == number and math.abs(number) < math.huge
end

local function point(row)
    return type(row) == "table" and finite(row.x) and finite(row.y) and finite(row.z)
end

function Rumours.validate(life, groupId)
    for _, row in ipairs(life.rumours) do
        if type(row) ~= "table" or not sources[row.source] then return false end
        if row.source ~= "legacy" and (not point(row) or type(row.id) ~= "string"
            or type(row.label) ~= "string" or not finite(row.sourceX) or not finite(row.sourceY)
            or not finite(row.reportedDay) or not finite(row.uncertaintyRadius)) then return false end
    end
    local water, sighting, cache = life.rumourWater, life.rumourSighting, life.rumourCache
    if water ~= nil and (not point(water) or type(water.id) ~= "string"
        or not finite(water.day)) then return false end
    if sighting ~= nil and (not point(sighting) or not finite(sighting.hour)
        or not finite(sighting.count) or sighting.count % 1 ~= 0
        or sighting.count < MIN_HORDE or sighting.count > MAX_OBSERVATIONS) then return false end
    if cache ~= nil then
        local contracts = SC.FactionContracts
        if type(cache) ~= "table" or cache.id ~= groupId .. ":rumour_cache"
            or not contracts or not contracts.validateRumourCache
            or not contracts.validateRumourCache(cache) then return false end
    end
    return true
end

function Rumours.reset()
    results = setmetatable({}, { __mode = "k" })
end

return Rumours
