-- SPDX-License-Identifier: MIT
-- Single-player expedition travel, physical work, delivery and persistence.
require "SCViewSession"
require "SCExpeditionTargets"
require "SCExpeditionNotes"
require "SCForceEntry"
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.SaveSections and type(require) == "function" then require "SCSaveSections" end
SC.Expedition = SC.Expedition or SC.ExpeditionPrototype or {}
SC.ExpeditionPrototype = SC.Expedition
local Expedition = SC.Expedition

local mission
local lastOutcome
local lastDebrief
local pendingDeliveries = {}
local reusableSlotSqlId
local holdColdHandoffForTest = false
local TEST_RADIO_CHANNEL = 90000
local TEST_RADIO_PRESET = "Living Fellows Team"
Expedition.TEAM_RADIO_CHANNEL = TEST_RADIO_CHANNEL
local SEARCH_HOURS = 0.75
local startReturnFromSite
local retryInboundRoute
local SUPPLY_CATEGORIES = {
    useful = true, fish = true, trap_line = true, forage = true,
    food = true, water = true, medicine = true, ammunition = true,
    weapon = true, tools = true, construction = true, crafting = true,
    farming = true, clothing = true, container = true, literature = true,
}
local MISSION_DOCTRINES = {
    stealth = true, close_defense = true, weapons_free = true,
}
local FISHING_PREPARATION_REASONS = {
    fishing_preparing_rod = true, fishing_preparing_bait = true,
    fishing_rod_missing = true, fishing_bait_missing = true,
}
local function copyFishingPreparation(value)
    return value and { reason = value.reason } or nil
end

local function cancelFishingPreparation()
    if Expedition.cancelForceEntry then Expedition.cancelForceEntry(nil, "force_open_cancelled") end
    if SC.Fishing and type(SC.Fishing.cancelPreparation) == "function"
        and mission then
        for _, record in ipairs(mission.roster) do
            if record.actor then SC.Fishing.cancelPreparation(record.actor) end
        end
    end
end

local function announceDeparture(active)
    local actor, scout = active.leader.actor, active.scout
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        pcall(SC.Dialogue.say, actor, scout and scout.kind == "home"
            and "home.departure" or "expedition.departure")
    end
    if scout and SC.GameplayUtil
        and type(SC.GameplayUtil.diagnostic) == "function" then
        SC.GameplayUtil.diagnostic("expedition", actor,
            "action=depart kind=" .. tostring(scout.kind)
                .. " travel=" .. tostring(scout.travelMode)
                .. " target=" .. tostring(scout.destination.x)
                .. "," .. tostring(scout.destination.y)
                .. " members=" .. tostring(#active.roster))
    end
end

local function validTile(value)
    return type(value) == "number" and value == value
        and value >= 0 and value <= 30000
        and value == math.floor(value)
end

local function validPoint(point)
    return type(point) == "table" and validTile(point.x)
        and validTile(point.y) and type(point.z) == "number"
        and point.z == math.floor(point.z)
        and point.z >= -16 and point.z <= 16
end

Expedition._validPointForTests = validPoint

local function copyPoint(point)
    return { x = point.x, y = point.y, z = point.z }
end

function Expedition._copyTrapLine(value)
    if type(value) ~= "table" or type(value.id) ~= "string" or #value.id < 1 or #value.id > 128
        or not validPoint(value.anchor) or value.anchor.z ~= 0
        or (value.mode ~= "set" and value.mode ~= "check")
        or (value.phase ~= "preparing" and value.phase ~= "outbound" and value.phase ~= "working"
            and value.phase ~= "returning" and value.phase ~= "delivered")
        or type(value.sites) ~= "table" or #value.sites > 4
        or (value.mode == "check" and #value.sites == 0) then return nil end
    local result = { id = value.id, mode = value.mode, phase = value.phase,
        anchor = copyPoint(value.anchor), sites = {} }
    local seen = {}
    for index, site in ipairs(value.sites) do
        if not validPoint(site) or site.z ~= 0 or math.abs(site.x - value.anchor.x) > 12
            or math.abs(site.y - value.anchor.y) > 12 then return nil end
        local key = tostring(site.x) .. ":" .. tostring(site.y)
        if seen[key] then return nil end
        seen[key] = true
        local row = copyPoint(site)
        for _, field in ipairs({ "kind", "trapType", "id" }) do
            if site[field] ~= nil then
                if type(site[field]) ~= "string" or #site[field] > 128 then return nil end
                row[field] = site[field]
            end
        end
        result.sites[index] = row
    end
    if value.pendingReturn ~= nil then
        if type(value.pendingReturn) ~= "string" or #value.pendingReturn > 64 then return nil end
        result.pendingReturn = value.pendingReturn
    end
    if value.processing ~= nil then
        if not validPoint(value.processing) or value.processing.z ~= 0 then return nil end
        result.processing = copyPoint(value.processing)
    end
    return result
end

function Expedition._stopTrapLineWork(active, reason)
    local leader = active and active.leader
    if not active or not active.scout or not active.scout.trapLine
        or not leader or not leader.actor then return true end
    if not SC.TrapLineWork then return false, "trap_line_unavailable" end
    return SC.TrapLineWork.cancel(leader.actor, reason)
end

function Expedition._copyReturnCamp(value, baseId)
    local core = type(value) == "table" and value.core
    if not validPoint(core) or type(baseId) ~= "string" or baseId == "" or value.id ~= baseId
        or not validTile(value.x1) or not validTile(value.y1)
        or not validTile(value.x2) or not validTile(value.y2)
        or core.x < value.x1 or core.x > value.x2 or core.y < value.y1 or core.y > value.y2 then
        return nil
    end
    return { id = baseId, core = copyPoint(core), x1 = value.x1, y1 = value.y1,
        x2 = value.x2, y2 = value.y2 }
end

function Expedition._captureReturnCamp(base)
    if not base or not validPoint(base.core) or not SC.BaseLife.isInside then return nil end
    local inside, area = SC.BaseLife.isInside(base.core)
    if not inside or not area then return nil end
    return Expedition._copyReturnCamp({ id = base.id, core = base.core,
        x1 = area.x1, y1 = area.y1, x2 = area.x2, y2 = area.y2 }, base.id)
end

local function activeExpeditionCamp()
    local base = SC.BaseLife and type(SC.BaseLife.active) == "function" and SC.BaseLife.active()
    return type(base) == "table" and base or nil
end

function Expedition.hasCamp()
    return activeExpeditionCamp() ~= nil
end

function Expedition.plannedReturnCamp()
    return Expedition._captureReturnCamp(activeExpeditionCamp())
end

local function departureCamp()
    if mission ~= nil then return nil, "expedition_already_active" end
    local camp = activeExpeditionCamp()
    if camp == nil then return nil, "expedition_camp_required" end
    return camp
end

local function copyRoadAvoidance(value)
    if value == nil then return nil end
    return { x = value.x, y = value.y, radius = value.radius }
end

local PAUSE_MODES = { awaiting_orders = true, holding = true,
    seeking_shelter = true, sheltered = true }
local function validWorldCoordinate(value)
    return type(value) == "number" and value == value
        and value >= 0 and value <= 30000
end
local function validWorldPosition(point)
    return type(point) == "table" and validWorldCoordinate(point.x)
        and validWorldCoordinate(point.y) and type(point.z) == "number"
        and point.z == math.floor(point.z)
        and point.z >= -16 and point.z <= 16
end
local function validAvoidance(value)
    return type(value) == "table" and validWorldCoordinate(value.x)
        and validWorldCoordinate(value.y) and type(value.radius) == "number"
        and value.radius == value.radius
        and value.radius >= 1 and value.radius <= 24
end
local function validPause(value)
    return type(value) == "table" and PAUSE_MODES[value.mode] == true
        and (value.reason == "horde_no_safe_detour"
            or value.reason == "return_horde_blocked")
        and validAvoidance(value.hazard)
        and type(value.reported) == "boolean"
        and (value.playerHold == nil or type(value.playerHold) == "boolean")
        and (value.shelterReported == nil
            or type(value.shelterReported) == "boolean")
        and (value.shelterTarget == nil or validPoint(value.shelterTarget))
        and (value.shelterReported ~= true
            or value.shelterTarget ~= nil)
end
local function copyPause(value)
    if value == nil then return nil end
    return { mode = value.mode, reason = value.reason,
        hazard = copyRoadAvoidance(value.hazard),
        reported = value.reported,
        playerHold = value.playerHold,
        shelterReported = value.shelterReported,
        shelterTarget = value.shelterTarget
            and copyPoint(value.shelterTarget) or nil }
end

local function scoutWorldHour()
    if type(getGameTime) ~= "function" then return nil end
    local ok, gameTime = pcall(getGameTime)
    if not ok or gameTime == nil then return nil end
    local hour, called = SC.GameplayUtil.call(gameTime, "getWorldAgeHours")
    hour = tonumber(hour)
    if called and hour and hour == hour and hour >= 0
        and hour < 100000000 then return hour end
    return nil
end

local function validWorldHour(value)
    return type(value) == "number" and value == value
        and value >= 0 and value < 100000000
end

local function validSite(value)
    if type(value) ~= "table" or type(value.id) ~= "string"
        or #value.id > 64 or type(value.label) ~= "string"
        or #value.label < 1 or #value.label > 64
        or (value.knowledge ~= "player_seen_interior"
            and value.knowledge ~= "map_metadata_unconfirmed")
        or (value.street ~= nil and (type(value.street) ~= "string"
            or #value.street > 128)) then return false end
    local x, y, x2, y2 = string.match(value.id,
        "^(%d+):(%d+):(%d+):(%d+)$")
    x, y, x2, y2 = tonumber(x), tonumber(y), tonumber(x2), tonumber(y2)
    return validTile(x) and validTile(y) and validTile(x2)
        and validTile(y2) and x2 > x and y2 > y
end

local function copySite(value)
    if value == nil then return nil end
    return { id = value.id, label = value.label,
        knowledge = value.knowledge, street = value.street }
end

local function validRequest(value)
    return type(value) == "table"
        and SUPPLY_CATEGORIES[value.category] == true
        and (value.category == "forage" and SC.ForageExpedition
            and SC.ForageExpedition.focus(value.focus) ~= nil
            and value.quantity == SC.ForageExpedition.MAX_CARGO
            or value.category ~= "forage" and value.focus == nil and type(value.quantity) == "number"
            and value.quantity >= 1 and value.quantity <= 8
            and value.quantity == math.floor(value.quantity))
end

local function copyRequest(value)
    if value == nil then return nil end
    return { category = value.category, quantity = value.quantity, focus = value.focus }
end

local function validReceipt(value)
    return type(value) == "table"
        and type(value.id) == "string" and #value.id > 0 and #value.id <= 160
        and type(value.itemType) == "string"
        and #value.itemType > 0 and #value.itemType <= 160
        and type(value.memberId) == "string"
        and #value.memberId > 0 and #value.memberId <= 128
        and (value.sourceObjectIndex == nil
            or (type(value.sourceObjectIndex) == "number"
                and value.sourceObjectIndex >= 0
                and value.sourceObjectIndex <= 65535
                and value.sourceObjectIndex
                    == math.floor(value.sourceObjectIndex)))
        and (value.source == nil or validPoint(value.source))
end

local function copyReceipt(value)
    return { id = value.id, itemType = value.itemType,
        memberId = value.memberId,
        source = value.source and copyPoint(value.source) or nil,
        sourceObjectIndex = value.sourceObjectIndex }
end

local function validReceipts(values, maximum)
    if type(values) ~= "table" or #values > (maximum or 16) then return false end
    local seen = {}
    for _, value in ipairs(values) do
        if not validReceipt(value) or seen[value.id] then return false end
        seen[value.id] = true
    end
    return true
end

local function copyReceipts(values)
    local result = {}
    for index, value in ipairs(values or {}) do
        result[index] = copyReceipt(value)
    end
    return result
end

local function validSearch(value)
    return type(value) == "table" and validRequest(value.request)
        and validReceipts(value.acquisitions,
            value.request.category == "forage" and value.request.quantity or nil)
        and type(value.radius) == "number"
        and value.radius >= 2 and value.radius <= 8
        and value.radius == math.floor(value.radius)
        and (value.startedHour == nil or (type(value.startedHour) == "number"
            and value.startedHour >= 0 and value.startedHour < 100000000))
        and (value.deadlineHour == nil or (type(value.deadlineHour) == "number"
            and value.deadlineHour >= 0 and value.deadlineHour < 100000000))
        and (value.startedHour == nil or value.deadlineHour ~= nil)
        and (value.deadlineHour == nil or value.startedHour ~= nil)
        and (value.endReason == nil or (type(value.endReason) == "string"
            and #value.endReason <= 64))
end

-- Search can turn home before reaching the site. Admit only return reasons
-- that can genuinely occur without a started Search clock.
local function unstartedSearchReturn(itinerary)
    if itinerary.phase ~= "inbound" and itinerary.phase ~= "awaiting_player" then
        return false
    end
    local reason = itinerary.search and itinerary.search.endReason
    if reason == "site_entry_blocked" then
        for _ in pairs(itinerary.search.acquisitions) do return false end
        return validSite(itinerary.site)
    end
    return (reason == "return_time_reached" and itinerary.turnHomeAtHour ~= nil)
        or (reason == "arrival_reserve_reached" and itinerary.arriveByHour ~= nil)
        or reason == "radio_return" or reason == "called_off_nearby" or reason == "legacy_car_return"
        or reason == "squad_wounded"
        or reason == "horde_no_safe_detour" or reason == "site_unreachable"
        or reason == "road_path_unreachable"
        or reason == "straight_path_unreachable"
        or itinerary.trapLine ~= nil and (reason == "trap_line_preparation_failed" or reason == "trap_line_camp_changed")
        or reason == "scout_leg_limit"
        or itinerary.forage ~= nil and (reason == "forage_dark" or reason == "forage_heavy_rain")
end

function Expedition._copyFishingBycatch(value)
    if type(value) ~= "table" or type(value.pulled) ~= "number"
        or not (value.pulled >= 0 and value.pulled < math.huge
            and value.pulled == math.floor(value.pulled))
        or type(value.kept) ~= "number"
        or not (value.kept >= 0 and value.kept <= math.min(2, value.pulled)
            and value.kept == math.floor(value.kept))
        or type(value.weight) ~= "number"
        or not (value.weight >= 0 and value.weight <= 0.500001) then return nil end
    return { pulled = value.pulled, kept = value.kept, weight = value.weight }
end

local function copySearch(value)
    if value == nil then return nil end
    return {
        request = copyRequest(value.request),
        acquisitions = copyReceipts(value.acquisitions),
        radius = value.radius,
        startedHour = value.startedHour,
        deadlineHour = value.deadlineHour,
        endReason = value.endReason,
        fishingBycatch = value.request and value.request.category == "fish"
            and Expedition._copyFishingBycatch(value.fishingBycatch) or nil,
    }
end

local function validWoodRequest(value)
    if type(value) ~= "table" then return false end
    if value.mode == "full" then return value.quantity == nil end
    return value.mode == "count" and type(value.quantity) == "number"
        and value.quantity == math.floor(value.quantity)
        and value.quantity >= 1 and value.quantity <= 256
end

local function copyWoodRequest(value)
    return value and { mode = value.mode, quantity = value.quantity } or nil
end

local function validWood(value)
    if type(value) ~= "table" or (value.version ~= 1 and value.version ~= 2) or not validWoodRequest(value.request)
        or type(value.sites) ~= "table" or #value.sites < 1 or #value.sites > (value.version==2 and 64 or 3)
        or type(value.siteIndex) ~= "number" or value.siteIndex ~= math.floor(value.siteIndex)
        or value.siteIndex < 1 or value.siteIndex > #value.sites
        or not validReceipts(value.acquisitions, 256)
        or (value.preparation ~= nil and type(value.preparation) ~= "boolean")
        or (value.preparationReason ~= nil and (type(value.preparationReason) ~= "string"
            or #value.preparationReason > 96))
        or (value.startedHour ~= nil and not validWorldHour(value.startedHour))
        or (value.endReason ~= nil and (type(value.endReason) ~= "string" or #value.endReason > 64))
        or not SC.ExpeditionForests or not SC.ExpeditionWood then return false end
    for _, site in ipairs(value.sites) do
        if not SC.ExpeditionForests.validSite(site) then return false end
        if (site.type=="LoggingArea") ~= (value.version==2) then return false end
    end
    if value.version==2 and (not SC.ExpeditionTargets
        or not SC.ExpeditionTargets.woodAreaMatches(value.areaBounds,value.sites)
        or value.roadGoal~=nil and (not validPoint(value.roadGoal)
            or value.roadGoal.x<value.areaBounds.x1 or value.roadGoal.x>value.areaBounds.x2
            or value.roadGoal.y<value.areaBounds.y1 or value.roadGoal.y>value.areaBounds.y2)) then return false end
    for _, receipt in ipairs(value.acquisitions) do
        if receipt.itemType ~= "Base.Log" then return false end
    end
    local ok, valid = pcall(SC.ExpeditionWood.valid, value)
    if not ok or valid~=true then return false end
    if value.version==2 then
        local b=value.sites[value.siteIndex].bounds
        for _,worker in pairs(value.workers or {}) do
            local p=worker.point
            if p and (p.x<b.x1 or p.x>b.x2 or p.y<b.y1 or p.y>b.y2 or p.z~=0) then return false end
            if worker.work and worker.work.point and (not p or worker.work.point.x~=p.x
                or worker.work.point.y~=p.y or worker.work.point.z~=p.z) then return false end
        end
    end
    return true
end

local function copyWood(value)
    return value and SC.ExpeditionWood and SC.ExpeditionWood.copy(value) or nil
end

local function validObservation(value)
    return type(value) == "table"
        and (value.status == "complete" or value.status == "partial"
            or value.status == "unavailable")
        and validPoint(value.at)
        and type(value.worldHour) == "number"
        and value.worldHour == value.worldHour
        and value.worldHour >= 0 and value.worldHour < 100000000
        and type(value.scannedSquares) == "number"
        and value.scannedSquares >= 0 and value.scannedSquares <= 10000
        and value.scannedSquares == math.floor(value.scannedSquares)
        and type(value.visibleSquares) == "number"
        and value.visibleSquares >= 0 and value.visibleSquares <= 9
        and value.visibleSquares == math.floor(value.visibleSquares)
        and (value.status == "unavailable"
            or value.visibleSquares >= 1)
        and (value.visibleThreats == nil
            or (type(value.visibleThreats) == "number"
                and value.visibleThreats >= 0 and value.visibleThreats <= 128
                and value.visibleThreats == math.floor(value.visibleThreats)))
end

local function copyObservation(value)
    if value == nil then return nil end
    return {
        status = value.status, at = copyPoint(value.at),
        worldHour = value.worldHour,
        scannedSquares = value.scannedSquares,
        visibleSquares = value.visibleSquares,
        visibleThreats = value.visibleThreats,
    }
end

local function validCarFailure(value)
    return value == nil or type(value) == "table" and type(value.reason) == "string"
        and #value.reason > 0 and #value.reason <= 128
        and (value.at == nil or validWorldPosition(value.at))
        and (value.obstacle == nil or type(value.obstacle) == "string" and #value.obstacle <= 64)
end

local function copyCarFailure(value)
    return value and { reason = value.reason, at = value.at and copyPoint(value.at),
        obstacle = value.obstacle } or nil
end

function Expedition.copyRepeatPlan(value, tripId)
    if type(value) ~= "table" or value.version ~= 1 or type(value.tripId) ~= "string"
        or #value.tripId == 0 or #value.tripId > 128 or tripId and value.tripId ~= tripId
        or (value.group ~= "alpha" and value.group ~= "bravo" and value.group ~= "charlie")
        or type(value.crew) ~= "table" or #value.crew < 1 or #value.crew > 4
        or value.leaderId ~= value.crew[1] or not MISSION_DOCTRINES[value.doctrine]
        or type(value.hours) ~= "number" or value.hours ~= value.hours or value.hours < 0.25 or value.hours > 24
        or type(value.restock) ~= "boolean"
        or (value.travelMode ~= "road" and value.travelMode ~= "straight" and value.travelMode ~= "drive") then
        return nil
    end
    local crew, seen = {}, {}
    for index, id in pairs(value.crew) do
        if type(index) ~= "number" or index ~= math.floor(index) or index < 1 or index > #value.crew
            or not SC.Registry.isValidId(id) or seen[id] then return nil end
        crew[index], seen[id] = id, true
    end
    for index = 1, #value.crew do if not crew[index] then return nil end end
    local kind, request = value.kind, value.request
    if kind == "search" or kind == "fish" or kind == "forage" then
        if not validRequest(request) or (request.category == "fish") ~= (kind == "fish")
            or (request.category == "forage") ~= (kind == "forage") then return nil end
        request = copyRequest(request)
    elseif kind == "wood" then
        if not validWoodRequest(request) then return nil end
        request = copyWoodRequest(request)
    elseif kind == "fuel" then
        if type(request) ~= "table" or value.travelMode ~= "drive" or not SC.ExpeditionFuel then return nil end
        request = SC.ExpeditionFuel.normalizeRequest(request)
        if not request then return nil end
    elseif kind ~= "scout" or request ~= nil then
        return nil
    end
    local target, placeId, label
    if value.intent == "map" then
        target = SC.ExpeditionTargets and SC.ExpeditionTargets.copy(value.target)
        if not target or target.kind ~= kind then return nil end
    elseif value.intent == "place" then
        placeId = value.placeId
        if kind == "wood" or kind == "fuel" or kind == "forage" or type(placeId) ~= "string"
            or #placeId == 0 or #placeId > 64 then return nil end
        label = type(value.label) == "string" and value.label:sub(1, 80) or nil
    elseif value.intent ~= "automatic" or (kind ~= "wood" and kind ~= "fuel" and kind ~= "forage") then
        return nil
    end
    local zone, sqlId = value.parkingZoneId, value.vehicleSqlId
    if value.travelMode == "drive" then
        if type(zone) ~= "string" or #zone == 0 or #zone > 128
            or type(sqlId) ~= "number" or sqlId < 0 or sqlId > 2147483647
            or sqlId ~= math.floor(sqlId) then return nil end
    else
        zone, sqlId = nil, nil
    end
    return { version = 1, tripId = value.tripId, kind = kind, group = value.group, crew = crew,
        leaderId = value.leaderId, intent = value.intent, target = target, placeId = placeId, label = label,
        travelMode = value.travelMode, parkingZoneId = zone, vehicleSqlId = sqlId, request = request,
        hours = value.hours, restock = value.restock, doctrine = value.doctrine }
end

function Expedition._acceptRepeatPlan(active, plan)
    local selection = plan and plan.repeatSelection
    local scout = active.scout
    if type(selection) ~= "table" or not scout or scout.kind == "home" then return nil end
    local crew = {}
    for _, member in ipairs(active.roster) do crew[#crew + 1] = member.id end
    local request = scout.search and scout.search.request or scout.wood and scout.wood.request
        or scout.fuel and scout.fuel.request
    local kind = scout.forage and "forage" or scout.search and scout.search.request.category == "fish" and "fish" or scout.kind
    local car = scout.vehicle
    return Expedition.copyRepeatPlan({
        version = 1, tripId = active.radioSession, kind = kind, group = selection.group,
        crew = crew, leaderId = active.leader.id, travelMode = scout.travelMode,
        intent = scout.mapTarget and "map" or (scout.wood or scout.fuel or scout.forage) and "automatic" or "place",
        target = scout.mapTarget, placeId = scout.site and scout.site.id or selection.placeId,
        label = scout.site and scout.site.label or selection.label,
        request = request, hours = plan.turnHomeAfterHours, doctrine = active.doctrine,
        parkingZoneId = car and car.parkingZoneId, vehicleSqlId = car and car.sqlId,
        restock = active.restockBaseDuty,
    })
end

function Expedition._copyDebriefFields(value)
    if value == nil then return nil end
    if value.kind == "fuel" then return SC.ExpeditionFuel and SC.ExpeditionFuel.copyDebrief(value) end
    if value.kind == "home" then return SC.HomeTrip and SC.HomeTrip.copyDebrief(value) end
    if value.kind == "search" or value.kind == "wood" then
        local returned = {}
        for index, id in ipairs(value.returnedIds or {}) do returned[index] = id end
        return {
            kind = value.kind, destination = copyPoint(value.destination),
            returnPoint = copyPoint(value.returnPoint),
            request = value.kind == "wood" and copyWoodRequest(value.request) or copyRequest(value.request),
            acquisitions = copyReceipts(value.acquisitions),
            returnedIds = returned, endReason = value.endReason,
            inventoryComplete = value.inventoryComplete,
            trapLine = Expedition._copyTrapLine(value.trapLine),
            forage = value.forage and SC.ForageExpedition.copy(value.forage) or nil,
            fishingBycatch = value.kind == "search" and value.request
                and value.request.category == "fish"
                and Expedition._copyFishingBycatch(value.fishingBycatch) or nil,
            integration = SC.ExpeditionIntegration
                and SC.ExpeditionIntegration.copy(value.integration) or nil,
            site = copySite(value.site),
            abandonedCarAt = value.abandonedCarAt
                and copyPoint(value.abandonedCarAt) or nil,
            carFailure = copyCarFailure(value.carFailure),
        }
    end
    return {
        kind = "scout", destination = copyPoint(value.destination),
        returnPoint = copyPoint(value.returnPoint),
        observation = copyObservation(value.observation),
        endReason = value.endReason,
        site = copySite(value.site),
        abandonedCarAt = value.abandonedCarAt
            and copyPoint(value.abandonedCarAt) or nil,
        carFailure = copyCarFailure(value.carFailure),
        integration = SC.ExpeditionIntegration
            and SC.ExpeditionIntegration.copy(value.integration) or nil,
    }
end

local function copyDebrief(value, omitNotesReceipt)
    local copy = Expedition._copyDebriefFields(value)
    if copy and copy.kind ~= "home" then
        copy.repeatPlan = Expedition.copyRepeatPlan(value.repeatPlan)
        local camp = value.returnCamp
        copy.returnCamp = type(camp) == "table" and Expedition._copyReturnCamp(camp, camp.id) or nil
        if omitNotesReceipt then
            copy.notesTripId = value.notesTripId
        else
            copy.notesReceipt = SC.ExpeditionNotes and SC.ExpeditionNotes.copyReceipt(value.notesReceipt)
            copy.notesTripId = copy.notesReceipt and copy.notesReceipt.tripId or nil
        end
    end
    return copy
end

local function missingTrapLineDebrief(value)
    return type(value) == "table" and value.kind == "search"
        and type(value.request) == "table" and value.request.category == "trap_line"
        and value.trapLine == nil
end

function Expedition._restoreDebrief(value)
    local debrief = copyDebrief(value)
    if debrief and debrief.notesReceipt and SC.ExpeditionNotes then
        SC.ExpeditionNotes.publishReceipt(debrief.notesReceipt)
    end
    -- The map receipt and the expedition's delivery records survive an incomplete legacy debrief.
    if missingTrapLineDebrief(debrief) then return nil end
    return debrief
end

local function validDebrief(value, allowMissingTrapLine)
    if not allowMissingTrapLine and missingTrapLineDebrief(value) then return false end
    if type(value) == "table" and value.returnCamp ~= nil then
        local camp = value.returnCamp
        if type(camp) ~= "table" or not Expedition._copyReturnCamp(camp, camp.id) then return false end
    end
    if type(value)=="table" and value.kind=="fuel" then return SC.ExpeditionFuel and SC.ExpeditionFuel.copyDebrief(value)~=nil end
    if type(value) == "table" and value.kind == "home" then
        return SC.HomeTrip and SC.HomeTrip.validDebrief(value) or false
    end
    if type(value) == "table" and not validCarFailure(value.carFailure) then return false end
    if type(value) == "table" and (value.kind == "search" or value.kind == "wood") then
        if not validPoint(value.destination)
            or not validPoint(value.returnPoint)
            or (value.kind == "wood" and not validWoodRequest(value.request)
                or value.kind ~= "wood" and not validRequest(value.request))
            or not validReceipts(value.acquisitions, value.kind == "wood" and 256
                or value.request.category == "forage" and value.request.quantity or 16)
            or (value.forage ~= nil) ~= (value.request.category == "forage")
            or (value.forage and (not SC.ForageExpedition.copy(value.forage)
                or (value.forage.focus or "anything") ~= (value.request.focus or "anything")))
            or type(value.returnedIds) ~= "table"
            or #value.returnedIds > #value.acquisitions
            or type(value.endReason) ~= "string"
            or #value.endReason > 64
            or type(value.inventoryComplete) ~= "boolean"
            or (value.trapLine ~= nil and not Expedition._copyTrapLine(value.trapLine))
            or (value.integration ~= nil and (not SC.ExpeditionIntegration
                or not SC.ExpeditionIntegration.valid(value.integration))) then
            return false end
        if value.site ~= nil and not validSite(value.site) then return false end
        if value.abandonedCarAt ~= nil
            and not validWorldPosition(value.abandonedCarAt) then return false end
        local acquired, returned = {}, {}
        for _, receipt in ipairs(value.acquisitions) do
            acquired[receipt.id] = true
        end
        for _, id in ipairs(value.returnedIds) do
            if type(id) ~= "string" or not acquired[id] or returned[id] then
                return false
            end
            returned[id] = true
        end
        return true
    end
    return type(value) == "table" and value.kind == "scout"
        and validPoint(value.destination)
        and validPoint(value.returnPoint)
        and (value.observation == nil or validObservation(value.observation))
        and (value.endReason == nil or (type(value.endReason) == "string"
            and #value.endReason <= 64))
        and (value.site == nil or validSite(value.site))
        and (value.abandonedCarAt == nil
            or validWorldPosition(value.abandonedCarAt))
        and (value.integration == nil or SC.ExpeditionIntegration
            and SC.ExpeditionIntegration.valid(value.integration) and value.integration.kind == "scout")
end

local DELIVERY_LIMIT = 32
local function validDeliveryList(rows)
    if rows == nil then return true end
    if type(rows) ~= "table" or #rows > DELIVERY_LIMIT then return false end
    if #rows == 0 then return true end
    if not SC.ExpeditionIntegration then return false end
    local seen = {}
    for _, row in ipairs(rows) do
        if not SC.ExpeditionIntegration.valid(row)
            or seen[row.tripId] then return false end
        seen[row.tripId] = true
    end
    return true
end

local function copyDeliveryList(rows)
    local result = {}
    for index, row in ipairs(rows or {}) do
        result[index] = SC.ExpeditionIntegration.copy(row)
    end
    return result
end

local function pruneCompletedDeliveries()
    local integration = SC.ExpeditionIntegration
    if not integration or type(integration.settle) ~= "function" then return end
    for index = #pendingDeliveries, 1, -1 do
        local record = pendingDeliveries[index]
        if integration.settle(record) == true then
            if lastDebrief and lastDebrief.integration
                and lastDebrief.integration.tripId == record.tripId then
                lastDebrief.integration = SC.ExpeditionIntegration.copy(record)
                lastDebrief.returnedIds = {}
                for _, row in ipairs(record.items) do
                    if row.returned then
                        lastDebrief.returnedIds[#lastDebrief.returnedIds + 1]
                            = row.id
                    end
                end
            end
            table.remove(pendingDeliveries, index)
        end
    end
end

-- Older ordinary delivery records can yield their bounded history slot.
-- Owned work cargo and borrowed tools keep their recovery record until settled.
local function replaceableDelivery(record)
    return record.kind ~= "wood" and record.kind ~= "home" and record.kind ~= "fuel"
        and record.kind ~= "trap_line" and not record.campHandoff
end

local function availableDeliverySlot(preserve)
    if #pendingDeliveries < DELIVERY_LIMIT then return true end
    if not preserve then
        for index, pending in ipairs(pendingDeliveries) do
            if replaceableDelivery(pending) then return true, index end
        end
    end
    return false
end

local function deliveryCanQueue(record, preserve)
    pruneCompletedDeliveries()
    for index, pending in ipairs(pendingDeliveries) do
        if pending.tripId == record.tripId then return true, index, true end
    end
    return availableDeliverySlot(preserve)
end

local function queueDelivery(record, preserve)
    local available, index, exists = deliveryCanQueue(record, preserve)
    if not available then return false, "return_delivery_queue_full" end
    if exists then return true end
    if index then table.remove(pendingDeliveries, index) end
    pendingDeliveries[#pendingDeliveries + 1] = record
    return true
end

function Expedition.retryDelivery(tripId, receiptId)
    local integration = SC.ExpeditionIntegration
    if type(tripId) ~= "string" or not integration or type(integration.retry) ~= "function" then
        return false, "delivery_unavailable"
    end
    if mission and mission.integration and mission.integration.tripId == tripId then
        return integration.retry(mission.integration, receiptId)
    end
    for _, record in ipairs(pendingDeliveries) do
        if record.tripId == tripId then return integration.retry(record, receiptId) end
    end
    return false, "delivery_not_found"
end

local function validProgressReport(value)
    if type(value)=="table" and value.kind=="fuel" then return SC.ExpeditionFuel and SC.ExpeditionFuel.validReport(value) end
    if type(value) == "table" and value.kind == "forage" then
        return SC.ForageExpedition and validWorldHour(value.at) and type(value.phase) == "string"
            and #value.phase <= 32 and type(value.collected) == "number"
            and value.collected >= 0 and value.collected <= SC.ForageExpedition.MAX_CARGO
            and value.collected == math.floor(value.collected)
            and type(value.discarded) == "number" and value.discarded >= 0
            and value.discarded <= 100000 and value.discarded == math.floor(value.discarded)
    end
    if type(value) == "table" and value.kind == "trap_line" then
        return validWorldHour(value.at) and (value.mode == "set" or value.mode == "check")
            and (value.phase == "preparing" or value.phase == "outbound" or value.phase == "working"
                or value.phase == "returning" or value.phase == "delivered")
            and type(value.sites) == "number" and value.sites >= 0 and value.sites <= 4
            and value.sites == math.floor(value.sites)
    end
    return value == nil or type(value) == "table"
        and validWorldHour(value.at)
        and type(value.collected) == "number"
        and value.collected >= 0 and value.collected <= (value.kind == "wood" and 256 or 16)
        and value.collected == math.floor(value.collected)
        and type(value.requested) == "number"
        and value.requested >= (value.kind == "scout" and 0 or 1) and value.requested <= (value.kind == "wood" and 256 or 8)
        and value.requested == math.floor(value.requested)
        and type(value.phase) == "string" and #value.phase <= 32
        and (value.kind == nil or value.kind == "wood" or value.kind == "scout")
        and (value.mode == nil or value.mode == "count" or value.mode == "full")
        and (value.carried == nil or type(value.carried) == "number" and value.carried >= 0
            and value.carried <= 256 and value.carried == math.floor(value.carried))
        and (value.stored == nil or type(value.stored) == "number" and value.stored >= 0
            and value.stored <= 256 and value.stored == math.floor(value.stored))
end

local function copyProgressReport(value)
    if value == nil then return nil end
    if value.kind=="fuel" then
        if not SC.ExpeditionFuel.validReport(value) then return nil end
        return {kind="fuel",at=value.at,phase=value.phase,requested=value.requested,collected=value.collected,
            carFuelAdded=value.carFuelAdded,generatorFuelUsed=value.generatorFuelUsed,carriedLitres=value.carriedLitres,
            storedLitres=value.storedLitres,filled=value.filled,cans=value.cans,reason=value.reason,source="radio"}
    end
    if value.kind == "forage" then
        return { kind = "forage", at = value.at, phase = value.phase, collected = value.collected,
            discarded = value.discarded, source = "radio" }
    end
    if value.kind == "trap_line" then
        return { kind = "trap_line", at = value.at, mode = value.mode,
            phase = value.phase, sites = value.sites, source = "radio" }
    end
    return { at = value.at, collected = value.collected,
        requested = value.requested, phase = value.phase,
        kind = value.kind, mode = value.mode, carried = value.carried, stored = value.stored }
end

local function distanceToPoint(actor, point)
    local x, y, z = SC.GameplayUtil.position(actor)
    if x == nil or y == nil or z == nil
        or math.floor(z) ~= point.z then return math.huge end
    return math.sqrt((x - point.x)^2 + (y - point.y)^2)
end

function Expedition._departureDistance(actor, destination, travelMode)
    if travelMode ~= "straight" then return distanceToPoint(actor, destination) end
    local x, y = SC.GameplayUtil.position(actor)
    if x == nil or y == nil then return math.huge end
    return math.sqrt((x - destination.x)^2 + (y - destination.y)^2)
end

-- Legs are accepted local waypoints, not failed path searches. A short
-- straight-line trip can take a much longer road/connector route. Give each
-- direction its own finite allowance, estimated from that actual itinerary;
-- replans and successful short legs must never renew it automatically.
local MIN_TRAVEL_LEGS, MAX_TRAVEL_LEGS = 64, 4096
local function travelBudgetPhase(scout)
    return (scout.phase == "inbound" or scout.phase == "awaiting_player"
        or scout.trapLine and scout.trapLine.phase == "returning"
        or type(scout.vehicle) == "table" and scout.vehicle.leg == "home")
        and "inbound" or "outbound"
end

local function validTravelBudget(value, phase)
    return type(value) == "table" and value.version == 1
        and value.phase == phase and type(value.limit) == "number"
        and value.limit >= MIN_TRAVEL_LEGS and value.limit <= MAX_TRAVEL_LEGS
        and value.limit == math.floor(value.limit)
end

local function copyTravelBudget(value)
    if value == nil then return nil end
    return { version = 1, phase = value.phase, limit = value.limit }
end

local function remainingTravelDistance(scout, actor)
    local x, y, z = SC.GameplayUtil.position(actor)
    if x == nil or y == nil or z == nil then return MAX_TRAVEL_LEGS end
    local distance = 0
    local function append(point)
        distance = distance + math.sqrt((point.x - x)^2 + (point.y - y)^2)
            + math.abs((point.z or z) - z) * 4
        x, y, z = point.x, point.y, point.z or z
    end
    local route = scout.roadRoute
    if route ~= nil then
        for index = route.index or 1, #route.points do
            append(route.points[index])
        end
    elseif travelBudgetPhase(scout) == "inbound" then
        for index = scout.returnIndex or #scout.trail, 1, -1 do
            append(scout.trail[index])
        end
    end
    append(travelBudgetPhase(scout) == "inbound"
        and scout.returnPoint or scout.destination)
    return distance
end

local function ensureTravelBudget(scout, actor)
    local phase = travelBudgetPhase(scout)
    if validTravelBudget(scout.travelBudget, phase) then return false end
    scout.travelBudget = { version = 1, phase = phase,
        limit = math.max(MIN_TRAVEL_LEGS, math.min(MAX_TRAVEL_LEGS,
            math.ceil(remainingTravelDistance(scout, actor) * 2) + 32)) }
    -- Legacy saves used a single cumulative counter for the whole round trip.
    -- This one-time migration is persisted so subsequent reloads preserve the
    -- remaining allowance, including a genuinely exhausted one.
    scout.legs = 0
    return true
end

local function settledOnFloor(actor, floor)
    local _, _, z = SC.GameplayUtil.position(actor)
    return z ~= nil and math.abs(z - floor) <= 0.05
end

local function validSlotSqlId(value)
    return type(value) == "number" and value >= 2
        and value <= 2147483647 and value == math.floor(value)
end

local function radioTextReceived(guid, codes, _x, _y, _z, message, device)
    local report = mission and mission.pendingReport
    if report and not report.received
        and tostring(guid) == report.guid
        and tostring(codes) == report.codes
        and tostring(message) == report.text
        and device == report.receiver
        and mission.leader.actor == report.leader
        and getSpecificPlayer(1) == report.leader
        and SCSplitScreenProbe ~= nil
        and SCSplitScreenProbe.isLeaderRadioTextContextActive() == true then
        report.received = true
        return
    end
    local pending = mission and mission.pendingRadio
    if pending == nil or pending.received == true
        or tostring(guid) ~= pending.guid
        or tostring(codes) ~= pending.codes
        or tostring(message) ~= pending.text
        or device ~= pending.receiver
        or mission.leader.actor ~= pending.leader
        or getSpecificPlayer(1) ~= pending.leader
        or SCSplitScreenProbe == nil
        or SCSplitScreenProbe.isLeaderRadioTextContextActive() ~= true then
        return
    end
    pending.received = true
end

local function alive(record)
    if record == nil or record.actor == nil
        or not SC.Registry.isActive(record.actor, record.id) then return false end
    local ok, dead = pcall(function() return record.actor:isDead() end)
    return ok and dead == false
end

local function squadNeedsWithdrawal(roster)
    for _, record in ipairs(roster or {}) do
        if alive(record) then
            local assessment
            if SC.Medical and type(SC.Medical.assessCached) == "function" then
                local ok, value = pcall(SC.Medical.assessCached,
                    record.actor, nil, 250)
                if ok and type(value) == "table" then assessment = value end
            end
            local health = tonumber(assessment and assessment.health)
            if health == nil
                and type(SC.GameplayUtil.nativeHealth) == "function" then
                health = tonumber(SC.GameplayUtil.nativeHealth(record.actor))
            end
            local bleeding = tonumber(assessment and assessment.bleedingCount) or 0
            if health ~= nil and (health <= 30
                or (health <= 55 and bleeding > 0)) then
                return true, record, health
            end
        end
    end
    return false
end
Expedition._squadNeedsWithdrawalForTests = squadNeedsWithdrawal

local function currentEquippedRadio(actor, expectedItem)
    return SC.RadioEndpoints and SC.RadioEndpoints.carried(actor, expectedItem)
end

local function operationalRadio(actor, transmitting, expectedItem)
    local radio = currentEquippedRadio(actor, expectedItem)
    local data = radio and radio:getDeviceData()
    if data == nil or not data:getIsTwoWay()
        or not data:getIsTurnedOn() or not data:getHasBattery()
        or data:getPower() <= 0 or data:getTransmitRange() <= 0
        or (transmitting and (data:getMicIsMuted()
            or data:isNoTransmit())) then return nil end
    return radio, data
end

local function acknowledgeRadio(player, endpoint, text, codes, expectedReceiver, expectedSource)
    if not endpoint and not expectedReceiver then return true end
    local active=mission
    local leader=active and active.leader and active.leader.actor
    local source,data=operationalRadio(leader,true,expectedSource)
    if not source then return false end
    local receiver,receiverData
    if endpoint then
        if not SC.RadioEndpoints.validate(player,endpoint) then return false end
        receiver,receiverData=endpoint.receiver,endpoint.data
    else
        receiver,receiverData=operationalRadio(player,false,expectedReceiver)
    end
    local channel=data:getChannel()
    if not receiver or not receiverData or channel~=receiverData:getChannel() then return false end
    local pending={leader=leader,receiver=receiver,guid="LF-EXP-"..active.radioSession,codes=codes,text=text}
    active.pendingReport=pending
    local sent=pcall(SCSplitScreenProbe.sendTestRadioWithLeaderText,
        math.floor(leader:getX()),math.floor(leader:getY()),channel,text,pending.guid,codes,
        0.95,0.7,0.35,data:getTransmitRange(),false)
    if active.pendingReport == pending then active.pendingReport=nil end
    if not sent or pending.received~=true or mission~=active
        or not alive(active.leader) or active.leader.actor~=leader
        or getSpecificPlayer(1)~=leader then return false end
    if endpoint then return SC.RadioEndpoints.validate(player,endpoint)==true end
    local currentSource,currentData=operationalRadio(leader,true,source)
    local currentReceiver,currentReceiverData=operationalRadio(player,false,receiver)
    return currentSource==source and currentData==data and data:getChannel()==channel
        and currentReceiver==receiver and currentReceiverData==receiverData and receiverData:getChannel()==channel
end

local function transmitSquadNotice(message, prefix)
    local player = type(getSpecificPlayer) == "function"
        and getSpecificPlayer(0) or nil
    if not mission or not player or not alive(mission.leader)
        or getSpecificPlayer(1) ~= mission.leader.actor then
        return nil, "radio_view_unavailable"
    end
    if not mission.radioTextHooked then return nil, "radio_hook_unavailable" end
    if mission.pendingRadio or mission.pendingReport then return nil, "radio_busy" end
    local leader = mission.leader.actor
    local source, sourceData = operationalRadio(leader, true)
    if source == nil then return nil, "radio_source_unavailable" end
    local receiver, receiverData = operationalRadio(player, false)
    if SC.RadioEndpoints then
        local station, stationData = SC.RadioEndpoints.activeReceiver(player)
        if station then receiver, receiverData = station, stationData end
    end
    if receiver == nil then return nil, "radio_receiver_unavailable" end
    if sourceData:getChannel() ~= receiverData:getChannel() then return nil, "radio_channel_mismatch" end
    mission.radioSequence = mission.radioSequence + 1
    local pending = { leader = leader, receiver = receiver,
        guid = "LF-EXP-" .. mission.radioSession,
        codes = prefix .. tostring(mission.radioSequence), text = message }
    mission.pendingReport = pending
    local sent = pcall(SCSplitScreenProbe.sendTestRadioWithLeaderText,
        math.floor(leader:getX()), math.floor(leader:getY()),
        sourceData:getChannel(), message, pending.guid, pending.codes,
        0.95, 0.7, 0.35, sourceData:getTransmitRange(), false)
    mission.pendingReport = nil
    if not sent then return nil, "radio_dispatch_failed" end
    if pending.received ~= true then return nil, "radio_no_receipt" end
    return player, "received"
end

local function showSquadNotice(player, message)
    SC.GameplayUtil.call(player, "setHaloNote", message)
    if SC.UI and type(SC.UI.refresh) == "function" then SC.UI.refresh() end
end

function Expedition.reportBoardingHold(active, boarding)
    if mission ~= active or not boarding then return false end
    local message = (mission.leader.name or "Squad leader")
        .. ": Holding at the car. Zombies near " .. tostring(boarding.name or "the crew")
        .. ". " .. tostring(boarding.seated) .. "/" .. tostring(boarding.total)
        .. " aboard. We'll try again when it's safe."
    local player = transmitSquadNotice(message, "BOARD-HOLD-")
    if not player then return false end
    showSquadNotice(player, message)
    return true
end

local function transmitBlockRequest(shelterUpdate)
    local pause = mission and mission.scout and mission.scout.pause
    if pause == nil or not alive(mission.leader)
        or (shelterUpdate and (pause.shelterReported == true
            or pause.mode ~= "sheltered" or pause.shelterTarget == nil))
        or (not shelterUpdate and pause.reported == true) then return false end
    local leader = mission.leader.actor
    local name = mission.leader.name or "Squad leader"
    local message
    if shelterUpdate then
        message = name .. ": Sheltered inside a house at "
            .. tostring(pause.shelterTarget.x) .. ", "
            .. tostring(pause.shelterTarget.y)
            .. ". Holding here for pickup."
    elseif pause.reason == "return_route_stuck" then
        message = name .. ": Can't find a way home from near "
            .. tostring(math.floor(leader:getX())) .. ", "
            .. tostring(math.floor(leader:getY()))
            .. ". Need orders: return, push on, or hold position."
    else
        message = name .. ": Horde blocks our route near "
            .. tostring(math.floor(leader:getX())) .. ", "
            .. tostring(math.floor(leader:getY()))
            .. ". Need backup or orders: return, push on, or hold position."
    end
    local player, result = transmitSquadNotice(message, shelterUpdate and "SHELTER-" or "HELP-")
    if type(SC.GameplayUtil.diagnostic) == "function" then
        SC.GameplayUtil.diagnostic("expedition-return-radio", leader,
            "action=" .. (shelterUpdate and "shelter" or "blocked")
                .. " result=" .. result)
    end
    if not player then return false end
    if shelterUpdate then pause.shelterReported = true else pause.reported = true end
    showSquadNotice(player, message)
    return true
end

-- Private playtest kit. These are real inventory items and native DeviceData;
-- the kit does not grant command authority or make radios a departure gate.
local function installTestWalkie(actor)
    local inventory = actor and actor:getInventory()
    if inventory == nil then error("radio holder has no inventory") end
    local radio = inventory:AddItem("Base.WalkieTalkie2")
    if radio == nil or not SC.GameplayUtil.instanceOf(radio, "Radio") then
        error("native walkie-talkie could not be spawned")
    end
    local data = radio:getDeviceData()
    if data == nil or not data:getIsPortable() or not data:getIsTwoWay() then
        error("spawned radio lacks native two-way portable capability")
    end
    if data:getHasBattery() and data:getPower() <= 0 then
        data:getBattery(inventory)
    end
    if not data:getHasBattery() then
        local battery = inventory:AddItem("Base.Battery")
        if battery == nil then error("native battery could not be spawned") end
        data:addBattery(battery)
    end
    local presets = data:getDevicePresets()
    if presets == nil then error("radio has no native preset store") end
    if presets:getPresets():size() < presets:getMaxPresets() then
        presets:addPreset(TEST_RADIO_PRESET, TEST_RADIO_CHANNEL)
    else
        presets:setPreset(0, TEST_RADIO_PRESET, TEST_RADIO_CHANNEL)
    end
    data:setChannel(TEST_RADIO_CHANNEL)
    data:setDeviceVolume(0.8)
    data:setIsTurnedOn(true)
    actor:setSecondaryHandItem(radio)
    local presetFound = false
    local entries = presets:getPresets()
    for index = 0, entries:size() - 1 do
        local entry = entries:get(index)
        if entry:getName() == TEST_RADIO_PRESET
            and entry:getFrequency() == TEST_RADIO_CHANNEL then
            presetFound = true break
        end
    end
    if not presetFound or not data:getHasBattery() or data:getPower() <= 0
        or not data:getIsTurnedOn() or data:getChannel() ~= TEST_RADIO_CHANNEL
        or actor:getSecondaryHandItem() ~= radio then
        error("native radio failed battery, power, channel, preset or hand check")
    end
    return radio
end

function Expedition.provisionTestRadios(player, records)
    if player == nil or type(records) ~= "table" or #records < 1 then
        error("playtest radio kit requires a player and team")
    end
    local radios = { team = {} }
    radios.player = installTestWalkie(player)
    for index, record in ipairs(records) do
        radios.team[index] = installTestWalkie(record.actor)
    end
    return radios
end

-- Only the pending obligation crosses saves. Inventory owners, assessments
-- and retry clocks belong to the current native actors and are rebuilt.
function Expedition._copyDeparturePreparation(value, roster)
    if value == nil then return nil end
    if type(value) ~= "table" or value.version ~= 1
        or type(value.members) ~= "table" or #value.members < 1 or #value.members > 4
        or (value.returnReason ~= nil and (type(value.returnReason) ~= "string" or #value.returnReason > 96))
        or (value.originCampId ~= nil and (type(value.originCampId) ~= "string"
            or #value.originCampId < 1 or #value.originCampId > 128)) then return nil end
    local known, seen, result = {}, {}, { version = 1, originCampId = value.originCampId,
        returnReason = value.returnReason, members = {} }
    for _, member in ipairs(roster or {}) do known[type(member) == "table" and member.id or member] = true end
    if #value.members ~= #(roster or {}) then return nil end
    for _, row in ipairs(value.members) do
        if type(row) ~= "table" or type(row.id) ~= "string" or not known[row.id] or seen[row.id]
            or (row.campStaging ~= nil and type(row.campStaging) ~= "boolean")
            or row.campStaging and value.originCampId == nil then return nil end
        seen[row.id] = true
        result.members[#result.members + 1] = { id = row.id, campStaging = row.campStaging == true }
    end
    return result
end

function Expedition._syncDeparturePreparation(active)
    local scout = active and active.scout
    local preparation = scout and scout.departurePreparation
    if not preparation then return end
    local gearPending = scout.fishingPreparation ~= nil or scout.wood and scout.wood.preparation == true
        or scout.fuel and scout.fuel.preparation == true
        or scout.trapLine and scout.trapLine.phase == "preparing"
    for _, row in ipairs(preparation.members) do
        row.gearPending = gearPending == true
        if gearPending then row.stage = "gear"
        elseif not row.ready and row.stage ~= "blocked" then row.stage = "packing" end
    end
end

function Expedition._installDeparturePreparation(active, preparation)
    if not preparation then return end
    active.scout.departurePreparation = preparation
    for index, row in ipairs(preparation.members) do
        row.key, row.ready, row.stage = active.radioSession .. ":departure:" .. index, false, "packing"
    end
    Expedition._syncDeparturePreparation(active)
end

function Expedition._beginDeparturePreparation(active)
    local scout = active and active.scout
    if not scout or (scout.kind ~= "wood" and scout.kind ~= "search" and scout.kind ~= "scout" and scout.kind ~= "fuel")
        or not SC.Logistics or type(SC.Logistics.prepareLoadout) ~= "function" then return end
    local base = SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active()
    local origin = base and SC.BaseLife.isInside and SC.BaseLife.isInside(active.leader.actor) and base.id or nil
    local preparation = { version = 1, originCampId = origin, members = {} }
    for _, member in ipairs(active.roster) do
        preparation.members[#preparation.members + 1] = { id = member.id,
            campStaging = origin ~= nil and SC.BaseLife.isInside(member.actor) == true }
    end
    Expedition._installDeparturePreparation(active, preparation)
end

-- A stable member row is also the Decision handoff identity during gear work.
-- This query reads only mission state; the actor update owns every inspection.
function Expedition.departurePreparationFor(actor)
    local preparation = mission and mission.scout and mission.scout.departurePreparation
    if not preparation or not actor or mission.restoring or mission.terminal
        or mission.suspended or not mission.members[actor] then return nil end
    for _, member in ipairs(mission.roster) do
        if member.actor == actor and alive(member) then
            for _, row in ipairs(preparation.members) do if row.id == member.id then return row end end
        end
    end
    return nil
end

function Expedition._finishDeparturePreparation(active, waiting)
    local scout = active and active.scout
    local preparation = scout and scout.departurePreparation
    if not preparation or scout.fishingPreparation or scout.wood and scout.wood.preparation
        or scout.fuel and scout.fuel.preparation
        or scout.trapLine and scout.trapLine.phase == "preparing" then return false end
    local total = 0
    for _, member in ipairs(active.roster) do
        if alive(member) then
            local ready = false
            for _, row in ipairs(preparation.members) do if row.id == member.id then ready = row.ready == true break end end
            if not ready then return false end
            total = total + 1
        elseif member.actor == nil and (not active.survivors or active.survivors[member.id]) then return false end
    end
    if total == 0 or not alive(active.leader) then return false end
    if scout.fuel and not scout.fuel.prepared then
        scout.fuel.preparation=true
        scout.fuel.stage="finding_cans"
        Expedition._syncDeparturePreparation(active)
        return false
    end
    local cargoReady, issue = scout.kind == "scout", "departure_cargo_capacity"
    if scout.fuel then
        cargoReady,issue=scout.fuel.prepared==true,"fuel_preparation_pending"
    elseif scout.wood and SC.ExpeditionWood and SC.ExpeditionWood.departureReady then
        local allowed = {}
        for _, row in ipairs(preparation.members) do allowed[row.id] = row.allowHeldBag ~= false end
        cargoReady, issue = SC.ExpeditionWood.departureReady(active.roster, scout.wood,
            scout.vehicle and scout.vehicle.state ~= "abandoned" and scout.vehicle or nil,
            { allowHeldById = allowed })
    else
        for _, row in ipairs(preparation.members) do
            if row.ready and type(row.assessment) == "table" and row.assessment.cargoReady == true then cargoReady = true break end
        end
        if not cargoReady and scout.vehicle and scout.vehicle.state ~= "abandoned"
            and SC.Vehicle and SC.Vehicle.loadedBySqlId and SC.Vehicle.cargoPart then
            local car = SC.Vehicle.loadedBySqlId(scout.vehicle.sqlId)
            local trunk
            if car then
                local ignored
                ignored, trunk = SC.Vehicle.cargoPart(car)
            end
            local free, read = SC.GameplayUtil.call(trunk, "getFreeCapacity", active.leader.actor)
            if read and type(free) == "number" and free >= 1 then
                for _, row in ipairs(preparation.members) do
                    if row.ready and type(row.assessment) == "table"
                        and (tonumber(row.assessment.rootFree) or 0) >= 1 then cargoReady = true break end
                end
            end
        end
    end
    if not cargoReady then
        if scout.wood and issue == "wood_axe_missing" then
            scout.wood.preparation, scout.wood.preparationReason = true, "wood_preparing_axes"
            for _, row in ipairs(preparation.members) do row.ready, row.retryRequested = false, true end
            Expedition._syncDeparturePreparation(active)
            return false
        end
        if waiting then
            waiting.ready, waiting.stage, waiting.reason = false, "blocked", issue
            waiting.retryAt = SC.GameplayUtil.nowMs() + 180000
        end
        return false
    end
    local hour = scoutWorldHour()
    if scout.departureHour ~= nil then
        if hour == nil then return false end
    end
    preparation.finishing = true
    local released = Expedition._cancelDeparturePreparation(active, "departure_ready")
    if released ~= true then return false end
    if scout.departureHour ~= nil then
        if scout.turnHomeAtHour then scout.turnHomeAtHour = hour + scout.turnHomeAtHour - scout.departureHour end
        scout.departureHour = hour
    end
    scout.roadRoute, scout.travelBudget = nil, nil
    scout.trail = { { x = math.floor(active.leader.actor:getX()),
        y = math.floor(active.leader.actor:getY()), z = math.floor(active.leader.actor:getZ()) } }
    announceDeparture(active)
    return true
end

function Expedition._settleDeparturePreparation(actor, row, runtime)
    local service = SC.Logistics
    if not service or not service.busy or not service.busy(actor) then return true end
    if type(service.settlePreparation) ~= "function" then return false, "departure_preparation_settling" end
    local handled, reason, settled = service.settlePreparation(actor, row.key, runtime)
    return settled == true, reason, handled
end

function Expedition.updateDeparturePreparation(actor, runtime)
    local row = Expedition.departurePreparationFor(actor)
    if not row then return false, "departure_preparation_inactive", false end
    Expedition._syncDeparturePreparation(mission)
    if row.gearPending or mission.scout.departurePreparation.returnReason
        or mission.scout.departurePreparation.finishing then
        local settled, reason = Expedition._settleDeparturePreparation(actor, row, runtime)
        if not settled then return true, reason or "departure_preparation_settling", false end
    end
    if mission.scout.departurePreparation.finishing and not mission.scout.departurePreparation.returnReason then
        local finished = Expedition._finishDeparturePreparation(mission, row)
        if not finished and SC.Actor and SC.Actor.stop then SC.Actor.stop(actor) end
        return true, finished and "departure_ready" or "departure_preparation_settling", finished
    end
    if row.gearPending or mission.scout.departurePreparation.returnReason then
        if SC.Actor and SC.Actor.stop then SC.Actor.stop(actor) end
        return true, row.gearPending and "departure_waiting_for_tools" or "departure_preparation_settling", false
    end
    local service, now = SC.Logistics, SC.GameplayUtil.nowMs()
    if not service or type(service.prepareLoadout) ~= "function" then
        row.stage, row.reason = "blocked", "departure_preparation_unavailable"
        return true, row.reason, false
    end
    if row.retryRequested or row.retryAt and now >= row.retryAt then
        local settled, settleReason = Expedition._settleDeparturePreparation(actor, row, runtime)
        if not settled then return true, settleReason or "departure_preparation_settling", false end
        local reset, reason = true, nil
        if type(service.resetPreparation) == "function" then reset, reason = service.resetPreparation(actor, row.key, "departure_retry") end
        if reset ~= true then return true, reason or row.reason, false end
        row.retryRequested, row.retryAt, row.assessment, row.reason = nil, nil, nil, nil
        row.stage = "packing"
    elseif row.retryAt then
        if SC.Actor and SC.Actor.stop then SC.Actor.stop(actor) end
        return true, row.reason or "departure_preparation_blocked", false
    end
    local scout, preparation = mission.scout, mission.scout.departurePreparation
    if scout.search and scout.search.request.category == "fish" and mission.leader.actor == actor
        and SC.Fishing and SC.Fishing.checkGear and not SC.Fishing.checkGear(actor) then
        local _, missing = SC.Fishing.checkGear(actor)
        scout.fishingPreparation = { reason = missing == "fishing_bait_missing"
            and "fishing_preparing_bait" or "fishing_preparing_rod" }
        for _, member in ipairs(preparation.members) do member.ready, member.retryRequested = false, true end
        Expedition._syncDeparturePreparation(mission)
        return true, "departure_waiting_for_tools", false
    end
    local base = SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active()
    local camp = row.campStaging and base and base.id == preparation.originCampId
        and SC.BaseLife.isInside and SC.BaseLife.isInside(actor) == true or false
    local cargoWeight = scout.kind == "wood" and 9 or scout.kind == "scout" and 0 or 1
    if scout.fuel then cargoWeight = SC.ExpeditionFuel.departureCargoWeight() end
    -- Setup's exact traps and bait are already carried. A check reserves
    -- additional room for the catch even after its bait and tools are packed.
    if scout.trapLine and scout.trapLine.mode == "set" then cargoWeight = 0 end
    local keepItems, allowHeldBag = {}, true
    if scout.wood and SC.ExpeditionWood and SC.ExpeditionWood.departureGear then
        keepItems, allowHeldBag = SC.ExpeditionWood.departureGear(actor, scout.wood)
    end
    row.allowHeldBag = allowHeldBag
    local requirements = { key = row.key, kind = scout.kind, expedition = true,
        originCampId = preparation.originCampId, allowCampStaging = camp, atCamp = camp,
        cargo = { weight = cargoWeight, itemType = scout.kind == "wood" and "Base.Log" or nil },
        keepItems = keepItems, allowHeldBag = allowHeldBag, allowBagUpgrade = true, haulRequired = false }
    local handled, reason, ready, assessment = service.prepareLoadout(actor, requirements, runtime)
    row.reason, row.assessment, row.ready = reason, assessment, ready == true
    row.stage = ready and "ready" or type(assessment) == "table" and assessment.stage or "packing"
    if ready ~= true and handled ~= true then row.stage, row.retryAt = "blocked", now + 180000 end
    if ready then Expedition._finishDeparturePreparation(mission, row) end
    if mission.scout.departurePreparation and SC.Actor and SC.Actor.stop
        and (row.ready or row.stage == "blocked") then SC.Actor.stop(actor) end
    return handled == true or ready == true, row.reason or reason, row.ready == true
end

function Expedition.retryDeparturePreparation(tripId)
    local preparation = mission and mission.scout and mission.scout.departurePreparation
    if not preparation or preparation.returnReason or mission.radioSession ~= tripId
        or mission.restoring or mission.terminal then
        return false, "departure_preparation_stale"
    end
    if mission.scout.fuel and mission.scout.fuel.preparation then SC.ExpeditionFuel.retryPreparation(mission) end
    for _, row in ipairs(preparation.members) do
        if not row.ready and row.stage == "blocked" then row.retryRequested = true end
    end
    return true, "departure_retry_queued"
end

function Expedition._cancelDeparturePreparation(active, reason, retain)
    local preparation = active and active.scout and active.scout.departurePreparation
    if not preparation then return true end
    for _, member in ipairs(active.roster) do
        for _, row in ipairs(preparation.members) do
            if row.id == member.id and member.actor and SC.Logistics and SC.Logistics.resetPreparation then
                local stopped, why = SC.Logistics.resetPreparation(member.actor, row.key, reason)
                if stopped ~= true then return false, why end
            end
        end
    end
    if not retain then active.scout.departurePreparation = nil end
    return true
end

function Expedition._departurePreparationSummary(active)
    local preparation = active and active.scout and active.scout.departurePreparation
    if not preparation then return nil end
    local result = { tripId = active.radioSession, ready = 0, total = 0, members = {} }
    for _, member in ipairs(active.roster) do
        if alive(member) then
            for _, row in ipairs(preparation.members) do
                if row.id == member.id then
                    result.total = result.total + 1
                    if row.ready then result.ready = result.ready + 1 end
                    result.members[#result.members + 1] = { id = row.id, name = member.name or row.id,
                        stage = row.stage, reason = row.reason, ready = row.ready == true,
                        retrying = row.retryAt ~= nil, assessment = row.assessment }
                end
            end
        end
    end
    return result
end

function Expedition.start(records, plan)
    local camp, startReason = departureCamp()
    if not camp then return false, startReason end
    if SC.ViewSession and SC.ViewSession.blockedFor
        and SC.ViewSession.blockedFor("expedition") then return false,"pickup_uses_companion_view" end
    if plan ~= nil and type(plan) ~= "table" then return false, "invalid_scout_plan" end
    pruneCompletedDeliveries()
    if plan and (plan.trapLine or plan.forage) and #pendingDeliveries >= DELIVERY_LIMIT then
        return false, "return_delivery_queue_full"
    end
    if plan and plan.kind == "home" then
        local ready, reason
        if SC.HomeTrip then ready, reason = SC.HomeTrip.validateStart(records, plan) end
        if ready ~= true then return false, reason or "home_service_unavailable" end
        if not availableDeliverySlot(false) then return false, "home_delivery_queue_full" end
    end
    if SC.BaseWatch and SC.BaseWatch.current and SC.BaseWatch.current() then
        return false, "base_watch_uses_companion_view"
    end
    if SCSplitScreenProbe == nil then return false, "local_view_unavailable" end
    if type(records) ~= "table" or #records < 1 or #records > 4 then
        return false, "expedition_requires_one_to_four_companions"
    end
    local seen, roster = {}, {}
    for _, record in ipairs(records) do
        if SC.BaseLife and SC.BaseLife.restriction and SC.BaseLife.restriction(record.id) then
            return false, "infection_restriction"
        end
        if not alive(record) or seen[record.actor] then
            return false, "expedition_member_unavailable"
        end
        seen[record.actor] = true
        -- Registry death cleanup clears record.actor. The active mission must
        -- retain the original native actor identity for later handoffs.
        local name = SC.GameplayUtil.nameOf(record.actor)
        if type(name) ~= "string" or name == "" then name = record.id end
        roster[#roster + 1] = { id = record.id, actor = record.actor,
            name = string.sub(name, 1, 80) }
    end
    local scout
    if plan ~= nil then
        local travelMode = type(plan) == "table"
            and (plan.travelMode or "straight") or "straight"
        if travelMode ~= "road" and travelMode ~= "straight"
            and travelMode ~= "drive" then
            return false, "invalid_travel_mode"
        end
        if type(plan) == "table" and plan.doctrine ~= nil
            and not MISSION_DOCTRINES[plan.doctrine] then
            return false, "invalid_expedition_doctrine"
        end
        -- This is the latest time to turn home, not a promised arrival time.
        local returnHours = type(plan) == "table"
            and plan.turnHomeAfterHours or nil
        if returnHours ~= nil and (type(returnHours) ~= "number"
            or returnHours ~= returnHours or returnHours < 0.25
            or returnHours > 24) then
            return false, "invalid_return_time"
        end
        local arriveByHour = type(plan) == "table"
            and plan.arriveByHour or nil
        if arriveByHour ~= nil and not validWorldHour(arriveByHour) then
            return false, "invalid_return_time"
        end
        local departureHour = (returnHours or arriveByHour)
            and scoutWorldHour() or nil
        if (returnHours or arriveByHour) and departureHour == nil then
            return false, "expedition_clock_unavailable"
        end
        if returnHours and not validWorldHour(departureHour + returnHours) then
            return false, "invalid_return_time"
        end
        if arriveByHour and (arriveByHour <= departureHour
            or arriveByHour > departureHour + 24) then
            return false, "invalid_return_time"
        end
        local searchPlan = type(plan) == "table" and plan.kind == "search"
        local foragePlan = searchPlan and type(plan.request) == "table" and plan.request.category == "forage"
        if foragePlan then
            local work = SC.ForageExpedition
            local forage = work and work.copy(plan.forage)
            if not forage or not SC.Forage or not SC.Forage.available() then return false, "forage_unavailable" end
            local launch = work.launchReason(roster[1].actor)
            if launch then return false, launch end
            local focus = work.focus(plan.request.focus)
            if focus ~= forage.focus or plan.site or plan.mapTarget or plan.trapLine
                or not validPoint(plan.destination) or not SC.GameplayUtil.sameSquare(plan.destination, forage.site.anchor)
                or not SC.ExpeditionForests.forageOutsideCamp(camp, plan.destination.x, plan.destination.y) then
                return false, "invalid_forage_plan"
            end
            plan.request = { category = "forage", quantity = work.MAX_CARGO, focus = focus }
            plan.forage = forage
        elseif plan.forage then return false, "invalid_forage_plan" end
        local woodPlan = type(plan) == "table" and plan.kind == "wood"
        local fuelPlan = type(plan) == "table" and plan.kind == "fuel"
        -- Home validation lives in its own module to keep this file below
        -- Kahlua's file-scope local limit.
        local player = type(getSpecificPlayer) == "function"
            and getSpecificPlayer(0) or nil
        local returnPoint = player and {
            x = math.floor(player:getX()), y = math.floor(player:getY()),
            z = math.floor(player:getZ()),
        } or nil
        local homeBase = camp
        local returnCamp = plan.kind ~= "home" and Expedition._captureReturnCamp(homeBase) or nil
        if returnCamp then
            returnPoint = copyPoint(returnCamp.core)
            if travelMode ~= "straight" and validPoint(plan.destination) then returnPoint.z = plan.destination.z end
        elseif not (searchPlan or woodPlan or fuelPlan or plan.kind == "home" or plan.restockBaseDuty == true) then
            homeBase = nil
        elseif homeBase and validPoint(homeBase.core)
            and homeBase.core.z == plan.destination.z then
            returnPoint = copyPoint(homeBase.core)
        end
        local carPlan, carReason
        if travelMode == "drive" then
            if not SC.ExpeditionCar then return false, "driving_unavailable" end
            if plan.kind == "home" then
                carPlan, carReason = SC.ExpeditionCar.prepareField(records,
                    plan.fieldVehicle or SC.Vehicle.loadedBySqlId(plan.vehicleSqlId),homeBase,
                    {reviewedPlan=plan.fieldCarPlan})
                if carPlan and not SC.HomeTrip.sameStop(plan.home.carStop,carPlan.homeStop) then return false,"home_review_changed" end
            else
                carPlan, carReason = SC.ExpeditionCar.preflight(records,
                    plan.parkingZoneId, plan.vehicleSqlId,
                    woodPlan and plan.wood and plan.wood.roadGoal or plan.destination)
            end
            if not carPlan then return false, carReason end
            if foragePlan and not SC.ForageExpedition.inRange(carPlan.exit, plan.destination) then
                return false, "forage_too_far_from_road"
            end
            if plan.trapLine and not Expedition._trapLineStopFits(plan.destination, carPlan.exit) then
                return false, "trap_line_too_far_from_road"
            end
            if woodPlan and plan.wood and plan.wood.version==2
                and not SC.ExpeditionTargets.woodAreaReachable(plan.wood.areaBounds,carPlan.exit) then
                return false,"wood_area_car_reach"
            end
            if plan.kind ~= "home" then
                local doors = SC.Vehicle.boardingSquares(roster[1].actor,
                    carPlan.vehicle, 0, true)
                local assembly = doors and doors[1]
                local ax, ay, az = SC.GameplayUtil.position(assembly)
                if not ax or not ay or not az then return false, "parking_assembly_unavailable" end
                returnPoint = { x = math.floor(ax), y = math.floor(ay), z = math.floor(az) }
            end
        end
        local fishingPlan = searchPlan and type(plan.request) == "table"
            and plan.request.category == "fish"
        local mapTarget
        if plan.mapTarget ~= nil then
            if not SC.ExpeditionTargets then return false, "map_target_invalid" end
            local reason
            mapTarget, reason = SC.ExpeditionTargets.validate(plan.mapTarget,
                SC.ExpeditionTargets.context(roster[1].actor, travelMode))
            local kind = woodPlan and "wood" or fishingPlan and "fish" or plan.kind
            if not mapTarget or mapTarget.kind ~= kind then return false, reason or "map_target_invalid" end
            if woodPlan then
                if not SC.ExpeditionTargets.matchesMission(mapTarget, {kind="wood",wood=plan.wood}) then
                    return false, "map_target_changed"
                end
            elseif fishingPlan then
                if plan.destination.x ~= mapTarget.anchor.x or plan.destination.y ~= mapTarget.anchor.y then
                    return false, "map_target_changed"
                end
            elseif fuelPlan then
                local fuel = plan.fuel
                local sites = type(fuel) == "table" and fuel.sites
                local firstSite = type(sites) == "table" and sites[1]
                if type(firstSite) ~= "table" then return false, "invalid_scout_plan" end
                if firstSite.id ~= mapTarget.id then return false, "map_target_changed" end
            elseif not plan.site or plan.site.id ~= mapTarget.id then return false, "map_target_changed" end
        end
        local destinationRadius = mapTarget and SC.ExpeditionTargets.limit(travelMode)
            or fuelPlan and 5000
            or plan.kind == "home" and (travelMode == "drive" and 5000 or 1000)
            or (woodPlan or plan.trapLine ~= nil or foragePlan) and 1000
            or SC.Config.get(fishingPlan and "expeditionFishingRadius" or "expeditionDestinationRadius")
        if type(plan) ~= "table"
            or (plan.kind ~= "scout" and plan.kind ~= "home" and not searchPlan and not woodPlan and not fuelPlan)
            or (woodPlan and not validWood(plan.wood))
            or (fuelPlan and (travelMode~="drive" or not SC.ExpeditionFuel.valid(plan.fuel)))
            or (plan.trapLine ~= nil and (not Expedition._copyTrapLine(plan.trapLine)
                or plan.trapLine.phase ~= "preparing" or type(plan.request) ~= "table" or plan.request.quantity ~= 4
                or (travelMode ~= "straight" and travelMode ~= "drive") or not returnCamp or plan.site or plan.mapTarget
                or not SC.TrapLineWork or not SC.ExpeditionForests
                or not SC.ExpeditionForests.trapLineOutsideCamp(homeBase, plan.trapLine.anchor.x, plan.trapLine.anchor.y)
                or not validPoint(plan.destination) or plan.destination.x ~= plan.trapLine.anchor.x
                or plan.destination.y ~= plan.trapLine.anchor.y or plan.destination.z ~= 0))
            or ((plan.trapLine ~= nil) ~= (searchPlan and type(plan.request) == "table"
                and plan.request.category == "trap_line" or false))
            or not validPoint(plan.destination)
            or not validPoint(returnPoint)
            or (travelMode ~= "straight" and plan.destination.z ~= returnPoint.z)
            or (travelMode == "drive" and math.sqrt(
                (carPlan.departure.x - plan.destination.x)^2
                + (carPlan.departure.y - plan.destination.y)^2)
                or Expedition._departureDistance(roster[1].actor, plan.destination, travelMode))
                < (plan.kind == "home" and 0 or (searchPlan or woodPlan) and 8 or 20)
            or (not mapTarget and (travelMode == "drive" and math.sqrt(
                (carPlan.departure.x - plan.destination.x)^2
                + (carPlan.departure.y - plan.destination.y)^2)
                or Expedition._departureDistance(roster[1].actor, plan.destination, travelMode))
                > destinationRadius)
            or (plan.site ~= nil and not validSite(plan.site))
            or (searchPlan and (not validRequest(plan.request)
                or (plan.radius ~= nil and (type(plan.radius) ~= "number"
                    or plan.radius < 2 or plan.radius > 8
                    or plan.radius ~= math.floor(plan.radius))))) then
            return false, searchPlan and "invalid_search_plan"
                or "invalid_scout_plan"
        end
        -- A marked return preserves every unsettled delivery. Check the same
        -- capacity before departure so the squad can complete its handover.
        if plan.kind ~= "home" and (returnCamp or searchPlan or woodPlan or fuelPlan)
            and not availableDeliverySlot(returnCamp ~= nil or fuelPlan) then
            return false, woodPlan and "wood_delivery_queue_full"
                or fuelPlan and "fuel_delivery_queue_full" or "return_delivery_queue_full"
        end
        local extended = distanceToPoint(roster[1].actor,
            plan.destination) > 120
        local roadRoute
        if travelMode == "road" then
            if SC.ExpeditionRoute == nil then
                return false, "road_routing_unavailable"
            end
            local routeReason
            roadRoute = plan.kind == "home" and plan.roadRoute or nil
            if roadRoute == nil then
                roadRoute, routeReason = SC.ExpeditionRoute.plan(
                    roster[1].actor, plan.destination)
            end
            if roadRoute == nil then return false, routeReason end
            local entryReady, entryReason = SC.ExpeditionRoute.verifyEntry(
                roadRoute, roster[1].actor)
            if not entryReady then return false, entryReason end
        end
        if plan.kind == "home" then
            local routeDistance = carPlan and carPlan.distance or SC.HomeTrip.routeDistance(roadRoute, roster[1].actor, plan.destination)
            if type(routeDistance)~="number" or routeDistance > (carPlan and 5000 or 1000) then return false, "home_too_far" end
        end
        scout = {
            kind = plan.kind,
            phase = plan.kind == "home" and "inbound"
                or travelMode == "drive" and "walking_to_car" or "outbound",
            travelMode = travelMode, extended = extended,
            destination = copyPoint(plan.destination),
            site = copySite(plan.site),
            mapTarget = mapTarget and SC.ExpeditionTargets.copy(mapTarget) or nil,
            returnPoint = returnPoint, legs = 0,
            turnHomeAtHour = returnHours and departureHour + returnHours or nil,
            arriveByHour = arriveByHour,
            departureHour = departureHour,
            trail = { {
                x = math.floor(roster[1].actor:getX()),
                y = math.floor(roster[1].actor:getY()),
                z = math.floor(roster[1].actor:getZ()),
            } },
            search = searchPlan and {
                request = copyRequest(plan.request), acquisitions = {},
                radius = plan.radius or 5,
            } or nil,
            wood = woodPlan and copyWood(plan.wood) or nil,
            trapLine = plan.trapLine and Expedition._copyTrapLine(plan.trapLine) or nil,
            forage = foragePlan and plan.forage or nil,
            fuel = fuelPlan and SC.ExpeditionFuel.copy(plan.fuel) or nil,
            homeBaseId = homeBase and homeBase.id or nil,
            returnCamp = returnCamp,
            home = plan.kind == "home" and SC.HomeTrip.copyState(plan.home) or nil,
            fishingPreparation = fishingPlan and SC.Fishing
                and not SC.Fishing.checkGear(roster[1].actor)
                and { reason = "fishing_preparing_rod" } or nil,
            roadRoute = roadRoute,
            road = roadRoute and SC.ExpeditionRoute.descriptor(
                roadRoute, plan.kind == "home" and "inbound" or "outbound") or nil,
            vehicle = carPlan and plan.kind ~= "home" and {
                state = "walking_to_car", leg = "outbound",
                sqlId = carPlan.sqlId, script = carPlan.script,
                seats = carPlan.seats,
                parkingZoneId = carPlan.zone.id,
                parking = {
                    x1 = carPlan.zone.x1, y1 = carPlan.zone.y1,
                    x2 = carPlan.zone.x2, y2 = carPlan.zone.y2, z = 0,
                },
                departure = carPlan.departure,
                homeRoadEntry = copyPoint(carPlan.entry),
                homeRoadEntrySource = "bay",
                departureHeading = carPlan.heading,
                home = copyPoint(returnPoint),
                siteStop = carPlan.exit,
                departureFuel = carPlan.fuel,
            } or nil,
        }
        if carPlan and plan.kind == "home" then
            scout.vehicle = SC.ExpeditionCar.fieldDescriptor(carPlan,plan.home.camp)
            if not scout.vehicle then return false,"home_invalid_plan" end
            scout.phase = scout.vehicle.state
        end
        if roadRoute ~= nil then
            scout.extended = extended
                or remainingTravelDistance(scout, roster[1].actor) > 120
        end
        if scout.fishingPreparation then
            local _, missing = SC.Fishing.checkGear(roster[1].actor)
            if missing == "fishing_bait_missing" then
                scout.fishingPreparation.reason = "fishing_preparing_bait"
            end
        end
        ensureTravelBudget(scout, roster[1].actor)
    end
    if SC.ExpeditionRoute and SC.ExpeditionRoute.prepareLaunchView then
        local ready, reason = SC.ExpeditionRoute.prepareLaunchView(roster[1].actor, reusableSlotSqlId)
        if not ready then return false, reason end
    end
    local ok, promoted = SC.ViewSession.claim("expedition",
        roster[1].actor, reusableSlotSqlId)
    if not ok then
        return false, tostring(promoted)
    end
    lastOutcome = nil
    -- Keep the previous debrief visible while a subsequent trip is underway.
    -- Departure is local. Neither the player nor any team member needs a radio.
    -- The scoped test link below is the only remote order entry point so far.
    mission = {
        roster = roster, leader = roster[1], members = seen,
        doctrine = plan and plan.doctrine or nil,
        slotSqlId = SC.ViewSession.slotSqlId() or reusableSlotSqlId,
        radioSequence = 0,
        scout = scout,
        homeBaseId = scout and scout.homeBaseId or nil,
        restockBaseDuty = type(plan) == "table"
            and plan.restockBaseDuty == true or false,
        returnCamp = scout and scout.returnCamp or nil,
        commandSerials = {},
        radioSession = tostring(type(getTimestampMs) == "function"
                and getTimestampMs() or 0)
            .. ":" .. tostring(type(ZombRand) == "function"
                and ZombRand(2147483647) or 0),
    }
    mission.repeatPlan = Expedition._acceptRepeatPlan(mission, plan)
    for _, member in ipairs(roster) do
        local state = SC.Commands and SC.Commands.peek(member.actor)
        mission.commandSerials[member.id] =
            tonumber(state and state.commandSerial) or 0
    end
    Expedition._beginDeparturePreparation(mission)
    if scout and scout.fuel then scout.fuel.tripId=mission.radioSession end
    if Events and Events.OnDeviceText then
        Events.OnDeviceText.Add(radioTextReceived)
        mission.radioTextHooked = true
    end
    if not scout or (not scout.departurePreparation and not scout.fishingPreparation
        and not scout.trapLine and not (scout.wood and scout.wood.preparation)) then
        announceDeparture(mission)
    end
    if SC.Guidance then SC.Guidance.report(plan.kind=="home" and "send_home_used" or "expedition_used") end
    return true, mission
end

function Expedition.startHome(records, plan)
    if type(plan) ~= "table" or plan.kind ~= "home" then return false, "home_invalid_plan" end
    return Expedition.start(records, plan)
end

function Expedition.previewFuelCollection(records,options)
    return SC.ExpeditionFuel.preview(records,options)
end
function Expedition.startFuelCollection(records,options)
    local camp, startReason = departureCamp()
    if not camp then return false, startReason end
    options=options or {}
    pruneCompletedDeliveries()
    if #pendingDeliveries>=DELIVERY_LIMIT then return false,"fuel_delivery_queue_full" end
    local fuel,why=SC.ExpeditionFuel.plan(records,options)
    if not fuel then return false,why end
    return Expedition.start(records,{kind="fuel",fuel=fuel,destination=fuel.sites[1].anchor,
        turnHomeAfterHours=options.turnHomeAfterHours or 4,doctrine=options.doctrine,travelMode="drive",
        parkingZoneId=options.parkingZoneId,vehicleSqlId=options.vehicleSqlId,
        restockBaseDuty=options.restockBaseDuty==true,mapTarget=options.mapTarget,repeatSelection=options.repeatSelection})
end
function Expedition.fuelRequestFor(actor)
    return SC.ExpeditionFuel and SC.ExpeditionFuel.requestFor(mission,actor)
end
function Expedition.updateFuel(actor,snapshot)
    local context=Expedition.fuelRequestFor(actor)
    if not context then return false,"fuel_work_unavailable" end
    local handled,why,done=SC.ExpeditionFuel.update(actor,context,snapshot)
    context.fuel.blocker=why
    if context.fuel.prepared and mission.scout.departurePreparation then
        Expedition._finishDeparturePreparation(mission)
    end
    return handled,why,done
end
function Expedition.fuelMarkerLive(marker)
    if SC.ExpeditionFuel.markerLive(mission,marker) then return true end
    for _,record in ipairs(pendingDeliveries) do
        if record.kind=="fuel" and marker and marker.tripId==record.tripId then
            return SC.ExpeditionFuel.markerLive({scout={fuel=record.fuelWork}},marker)
        end
    end
    return false
end

function Expedition.homeDeliveryAvailable()
    if #pendingDeliveries < DELIVERY_LIMIT then return true end
    for _, pending in ipairs(pendingDeliveries) do
        if replaceableDelivery(pending) then return true end
    end
    return false
end

-- UI ownership query only: no settlement, inventory scan, or readiness check.
-- A dormant member still owns its home handover until both tasks are done.
function Expedition.pendingHomeMember(id)
    if type(id) ~= "string" or id == "" then return false end
    for index, record in ipairs(pendingDeliveries) do
        if index > DELIVERY_LIMIT then break end
        if record.kind == "home" then
            for memberIndex, member in ipairs(record.members or {}) do
                if memberIndex > 4 then break end
                if member.id == id and (member.cleanupDone ~= true or member.dutyDone ~= true) then return true end
            end
        end
    end
    return false
end

-- Persistence identity scope only. A player's new order ends UI duty ownership,
-- but cannot change the native IDs of cargo whose exact Home receipts remain.
-- Read only the bounded ledger; never settle records or inspect inventories.
function Expedition.pendingHomeInventory(id)
    if type(id) ~= "string" or id == "" then return false end
    for index, record in ipairs(pendingDeliveries) do
        if index > DELIVERY_LIMIT then break end
        if record.kind == "home" then
            for memberIndex, member in ipairs(record.members or {}) do
                if memberIndex > 4 then break end
                if member.id == id then
                    if member.cleanupDone ~= true or member.dutyDone ~= true then return true end
                    for itemIndex, item in ipairs(record.items or {}) do
                        if itemIndex > 256 then break end
                        if item.stored ~= true and item.released ~= true then return true end
                    end
                    break
                end
            end
        end
    end
    return false
end

-- Fuel receipts compare both the LF token and the native item ID. Preserve
-- those IDs while a can/donor can be in a crew inventory, including delivery
-- paused by a new player order. This is a bounded ledger query, not a scan.
function Expedition.pendingFuelInventory(id)
    if type(id) ~= "string" or id == "" then return false end
    if mission and mission.scout and mission.scout.fuel then
        for _, member in ipairs(mission.roster or {}) do
            if member.id == id then return true end
        end
    end
    for index, record in ipairs(pendingDeliveries) do
        if index > DELIVERY_LIMIT then break end
        if record.kind == "fuel" and SC.ExpeditionFuel.deliveryPending(record) then
            for memberIndex, member in ipairs(record.members or {}) do
                if memberIndex > 4 then break end
                if member.id == id then return true end
            end
        end
    end
    return false
end

-- Draft reads have no gameplay effects. Requery at commit time so a stale
-- building ID or a change from All nearby to Known only cannot bypass the
-- selected knowledge policy. The map approach is a direction for local legs;
-- the leader checks loaded exterior access when it reaches the building.
function Expedition.placeCandidates(leaderId, page)
    local record = type(leaderId) == "string" and SC.Registry
        and SC.Registry.byId(leaderId) or nil
    if leaderId ~= nil and (record == nil or record.actor == nil) then
        return nil, "leader_unavailable"
    end
    local player = record and record.actor or type(getSpecificPlayer) == "function"
        and getSpecificPlayer(0) or nil
    local x, y
    if player then x, y = SC.GameplayUtil.position(player) end
    if x == nil or y == nil then return nil, "local_player_unavailable" end
    local places = SC.ExpeditionPlaces
    if places == nil or type(places.targetableNearby) ~= "function" then
        return nil, "place_lookup_unavailable"
    end
    page = tonumber(page) or 1
    if page < 1 or page > 128 or page ~= math.floor(page) then
        return nil, "invalid_place_page"
    end
    return places.targetableNearby(math.floor(x), math.floor(y),
        SC.Config and SC.Config.get("expeditionDestinationRadius"),
        32, (page - 1) * 32)
end

function Expedition.fishingBankCandidates(leaderId, page, refresh)
    local record = type(leaderId) == "string" and SC.Registry
        and SC.Registry.byId(leaderId) or nil
    if leaderId ~= nil and (record == nil or record.actor == nil) then
        return nil, "leader_unavailable"
    end
    local actor = record and record.actor or type(getSpecificPlayer) == "function"
        and getSpecificPlayer(0) or nil
    if not actor then return nil, "local_player_unavailable" end
    if not SC.Fishing or type(SC.Fishing.bankCandidates) ~= "function" then
        return nil, "fishing_bank_lookup_unavailable"
    end
    page = tonumber(page) or 1
    if page < 1 or page > 128 or page ~= math.floor(page) then
        return nil, "invalid_place_page"
    end
    return SC.Fishing.bankCandidates(actor,
        SC.Config and SC.Config.get("expeditionFishingRadius"),
        32, (page - 1) * 32, refresh == true)
end

function Expedition.trapLineCandidates(leaderId, refresh)
    local record = type(leaderId) == "string" and SC.Registry and SC.Registry.byId(leaderId)
    local base = SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active()
    if not record or not alive(record) then return nil, "leader_unavailable" end
    if not base or not SC.BaseLife.isInside(record.actor) then return nil, "trap_line_camp_unavailable" end
    if not SC.ExpeditionForests then return nil, "forest_map_unavailable" end
    local result, reason = SC.ExpeditionForests.preview(record.actor, "straight", {
        trapCamp = base, radius = 1000, limit = 3, cacheKey = base.id, refresh = refresh == true,
    })
    return result and result.candidates or nil, reason
end

function Expedition._resolveTrapLine(records, mode, targetId)
    if not SC.TrapLineWork or not SC.ExpeditionIntegration or not SC.BaseLife or not SC.BaseLife.trapLine then
        return nil, "trap_line_unavailable"
    end
    local leader = type(records) == "table" and records[1]
    local base = SC.BaseLife.active()
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0)
    if not base or not leader or not alive(leader) or not player or not SC.BaseLife.isInside(leader.actor)
        or not SC.BaseLife.isInside(player) then return nil, "trap_line_camp_unavailable" end
    local line = SC.BaseLife.trapLine()
    local chosen
    if mode == "set" then
        if line and #line.sites > 0 then return nil, "trap_line_already_set" end
        local choices, reason = Expedition.trapLineCandidates(leader.id)
        if not choices then return nil, reason end
        for _, site in ipairs(choices) do
            if site.id == targetId then chosen = site break end
        end
        if not chosen then return nil, "trap_line_forest_required" end
        line = { id = base.id .. ":trapline:" .. chosen.anchor.x .. ":" .. chosen.anchor.y,
            anchor = chosen.anchor, sites = {} }
    elseif mode == "check" then
        if not line or #line.sites == 0 then return nil, "trap_line_missing" end
    else
        return nil, "invalid_trap_line_mode"
    end
    if not SC.ExpeditionForests.trapLineOutsideCamp(base, line.anchor.x, line.anchor.y) then
        return nil, "trap_line_too_close"
    end
    return line, nil, chosen
end

function Expedition._trapLineStopFits(anchor, stop)
    return validPoint(anchor) and type(stop) == "table" and stop.z == 0
        and validWorldCoordinate(stop.x) and validWorldCoordinate(stop.y)
        and (stop.x - anchor.x)^2 + (stop.y - anchor.y)^2 <= 64^2
end

function Expedition.startTrapLine(records, mode, targetId, options)
    local camp, startReason = departureCamp()
    if not camp then return false, startReason end
    local line, reason = Expedition._resolveTrapLine(records, mode, targetId)
    if not line then return false, reason end
    pruneCompletedDeliveries()
    for _, delivery in ipairs(pendingDeliveries) do
        if delivery.kind == "trap_line" and delivery.baseId == camp.id
            and delivery.trapLine.phase ~= "delivered" then return false, "trap_line_delivery_pending" end
    end
    local gridSquare = SC.GameplayUtil.gridSquare
    if mode == "check" then
        for _, site in ipairs(line.sites) do
            if gridSquare(site.x, site.y, site.z) then return false, "trap_line_area_loaded" end
        end
    else
        for x = line.anchor.x - 8, line.anchor.x + 8 do
            for y = line.anchor.y - 8, line.anchor.y + 8 do
                if gridSquare(x, y, 0) then return false, "trap_line_area_loaded" end
            end
        end
    end
    options = type(options) == "table" and options or {}
    local travelMode = options.travelMode or "straight"
    if travelMode ~= "drive" and travelMode ~= "straight" then return false, "invalid_trap_line_travel" end
    line.mode, line.phase = mode, "preparing"
    return Expedition.start(records, { kind = "search", travelMode = travelMode, radius = 8,
        destination = line.anchor, request = { category = "trap_line", quantity = 4 }, trapLine = line,
        parkingZoneId = options.parkingZoneId, vehicleSqlId = options.vehicleSqlId,
        turnHomeAfterHours = options.turnHomeAfterHours or 4,
        doctrine = options.doctrine or "stealth", restockBaseDuty = options.restockBaseDuty == true })
end

function Expedition.startAtFishingBank(records, bankId, options)
    local camp, startReason = departureCamp()
    if not camp then return false, startReason end
    if type(records) ~= "table" or #records < 1
        or type(records[1]) ~= "table" or records[1].actor == nil then
        return false, "expedition_member_unavailable"
    end
    if not SC.Fishing or type(SC.Fishing.bankById) ~= "function" then
        return false, "fishing_bank_lookup_unavailable"
    end
    options = type(options) == "table" and options or {}
    local selected, reason
    if options.mapTarget then
        local target
        target, reason = SC.ExpeditionTargets.validate(options.mapTarget,
            SC.ExpeditionTargets.context(records[1].actor, options.travelMode or "road"))
        if not target or target.kind ~= "fish" or target.id ~= bankId then return false, reason or "map_target_changed" end
        selected = target.place
    else
        selected, reason = Expedition.resolvePlace(records[1], bankId, "fish")
    end
    if not selected then return false, reason end
    if not validRequest(options.request)
        or options.request.category ~= "fish" then
        return false, "invalid_search_plan"
    end
    if type(SC.Fishing.checkGear) ~= "function"
        or type(SC.Fishing.prepareGear) ~= "function" then
        return false, "fishing_gear_unavailable"
    end
    return Expedition.start(records, {
        kind = "search", destination = copyPoint(selected.anchor),
        request = options.request,
        turnHomeAfterHours = options.turnHomeAfterHours,
        arriveByHour = options.arriveByHour,
        doctrine = options.doctrine,
        travelMode = options.travelMode,
        parkingZoneId = options.parkingZoneId,
        vehicleSqlId = options.vehicleSqlId,
        restockBaseDuty = options.restockBaseDuty == true,
        mapTarget = options.mapTarget,
        repeatSelection = options.repeatSelection,
    })
end

local function woodDiscoveryKey(records, options)
    local parts = { tostring(options.parkingZoneId or "auto"), tostring(options.vehicleSqlId or "auto") }
    for _, record in ipairs(records) do parts[#parts + 1] = tostring(record.id) end
    local cars = {}
    if options.vehicleSqlId and SC.Vehicle and type(SC.Vehicle.loadedBySqlId) == "function" then
        cars[1] = { sqlId = options.vehicleSqlId, vehicle = SC.Vehicle.loadedBySqlId(options.vehicleSqlId) }
    elseif SC.ExpeditionCar and type(SC.ExpeditionCar.parkedCars) == "function" then
        cars = SC.ExpeditionCar.parkedCars(options.parkingZoneId)
    end
    local positions = {}
    for _, car in ipairs(cars) do
        local x, y = SC.GameplayUtil.position(car.vehicle)
        positions[#positions + 1] = tostring(car.sqlId) .. "@" .. tostring(x) .. "," .. tostring(y)
    end
    table.sort(positions)
    for _, value in ipairs(positions) do parts[#parts + 1] = value end
    return table.concat(parts, "|")
end

-- One bounded route attempt per explicit planning step. Cached plans are never
-- trusted at launch: start() repeats native preflight against the chosen goal.
Expedition._woodAreaPlans=setmetatable({}, {__mode="k"})
function Expedition.previewWoodAreaStop(records,target,options)
    if not records or not records[1] or not records[1].actor then return nil,"expedition_member_unavailable" end
    if not SC.ExpeditionTargets.valid(target) or target.version~=2 then return nil,"map_target_invalid" end
    options=options or {}
    local actor=records[1].actor
    local key=SC.ExpeditionTargets.fingerprint(target)..woodDiscoveryKey(records,options)
    local now=SC.GameplayUtil.nowMs()
    local state=Expedition._woodAreaPlans[actor]
    if not state or state.key~=key or now-state.at>10000 then
        local b,a=target.workBounds,target.anchor
        state={key=key,at=now,index=1,seen={},goals={a,
            {x=b.x1,y=b.y1,z=0},{x=b.x2,y=b.y1,z=0},{x=b.x1,y=b.y2,z=0},{x=b.x2,y=b.y2,z=0},
            {x=a.x,y=b.y1,z=0},{x=a.x,y=b.y2,z=0},{x=b.x1,y=a.y,z=0},{x=b.x2,y=a.y,z=0}}}
        Expedition._woodAreaPlans[actor]=state
    end
    if state.done then return state.trip,state.reason,state.lastStop end
    local goal=state.goals[state.index]
    local trip,why=SC.ExpeditionCar.preflight(records,options.parkingZoneId,options.vehicleSqlId,goal)
    if not trip and why=="DATA_NOT_READY" then return nil,"wood_area_route_pending" end
    state.index=state.index+1
    if trip then
        local stop=trip.exit
        state.lastStop=stop
        local id=stop and (stop.x..":"..stop.y)
        if id and not state.seen[id] then
            state.seen[id]=true
            if SC.ExpeditionTargets.woodAreaReachable(target.workBounds,stop) then
                trip.woodRoadGoal=copyPoint(goal)
                state.trip,state.done=trip,true
                return trip
            end
        end
        why="wood_area_car_reach"
    end
    if why and why~="wood_area_car_reach" and not why:match("^[A-Z_]+$") then
        state.done,state.reason=true,why
    elseif state.index>#state.goals then state.done,state.reason=true,why or "wood_area_car_reach" end
    return nil,state.reason or "wood_area_route_pending",state.lastStop
end

local function selectWoodSite(records, options)
    if type(records) ~= "table" or not records[1] or not records[1].actor then
        return nil, "expedition_member_unavailable"
    end
    if not SC.ExpeditionForests then return nil, "forest_lookup_unavailable" end
    local mode = options.travelMode or "road"
    if mode == "drive" and not SC.ExpeditionCar then return nil, "driving_unavailable" end
    local cacheKey = mode == "drive" and woodDiscoveryKey(records, options) or nil
    local found, reason
    if options.mapTarget then
        local target
        target, reason = SC.ExpeditionTargets.validate(options.mapTarget,
            SC.ExpeditionTargets.context(records[1].actor, mode))
        if not target or target.kind ~= "wood" then return nil, reason or "map_target_changed" end
        if target.version==2 then
            local trip,why
            if mode=="drive" then
                trip,why=Expedition.previewWoodAreaStop(records,target,options)
                if not trip then return nil,why end
                target.sites=SC.ExpeditionTargets.woodAreaSites(target.workBounds,trip.exit)
            end
            for _,site in ipairs(target.sites) do
                site.distance=math.ceil(SC.ExpeditionTargets.distance(site.anchor,
                    SC.ExpeditionTargets.context(records[1].actor,mode)))
            end
            return target.sites[1],nil,target.sites,1,trip
        end
        found = { candidates = target.sites }
    else
        found, reason = SC.ExpeditionForests.preview(records[1].actor, mode,
            { radius = 1000, cacheKey = cacheKey })
    end
    if not found then return nil, reason end
    local failure, rejected
    for index, site in ipairs(found.candidates) do
        local route, why
        if mode == "drive" then
            if SC.ExpeditionCar then
                route, why = SC.ExpeditionCar.preflight(records,
                    options.parkingZoneId, options.vehicleSqlId, site.anchor)
            end
        elseif mode == "road" then
            if SC.ExpeditionRoute then
                route, why = SC.ExpeditionRoute.plan(records[1].actor, site.anchor)
            end
            if route then
                local ready, entryReason = SC.ExpeditionRoute.verifyEntry(route, records[1].actor)
                if not ready then route, why = nil, entryReason end
            end
        elseif mode == "straight" then route = true end
        if route and mode == "drive" then
            local stop = route.exit
            local nearby = {}
            if stop and (site.anchor.x - stop.x)^2 + (site.anchor.y - stop.y)^2 <= 64^2 then
                nearby[1] = site
                local localBank, localReason
                if options.mapTarget then
                    localBank = { candidates = found.candidates }
                else
                    localBank, localReason = SC.ExpeditionForests.nearCar(records[1].actor,
                        stop, site, cacheKey .. "@" .. site.id)
                end
                if not localBank and localReason == "forest_scan_pending" then return nil, localReason end
                if not localBank and localReason ~= "no_suitable_forest" then return nil, localReason end
                for _, alternative in ipairs(localBank and localBank.candidates or {}) do
                    if alternative.id ~= site.id and (alternative.anchor.x - stop.x)^2
                        + (alternative.anchor.y - stop.y)^2 <= 64^2 then
                        nearby[#nearby + 1] = alternative
                    end
                end
                return site, nil, nearby, 1, route
            end
            route, why = nil, "wood_forest_too_far_from_road"
        elseif route then return site, nil, found.candidates, index, route end
        failure = why or "forest_route_unavailable"
        if failure == "DATA_NOT_READY" then return nil, failure end
        if mode == "drive" then
            -- Vehicle/crew faults need a repaired car, not another forest.
            -- Native route statuses and distant road stops are site failures.
            if failure ~= "wood_forest_too_far_from_road" and not failure:match("^[A-Z_]+$") then
                return nil, failure
            end
            if not options.mapTarget then
                local continued = SC.ExpeditionForests.reject(records[1].actor, mode, site.id, cacheKey)
                if not continued then return nil, "no_reachable_forest" end
                rejected = true
            end
        end
    end
    if rejected then return nil, "forest_scan_pending" end
    return nil, failure or "no_reachable_forest"
end

function Expedition.startWoodCollection(records, options)
    local camp, startReason = departureCamp()
    if not camp then return false, startReason end
    options = type(options) == "table" and options or {}
    local worker = SC.ExpeditionWood
    if not worker or type(worker.normalizeRequest) ~= "function" then
        return false, "wood_collection_unavailable"
    end
    local request, reason = worker.normalizeRequest(options.request or { mode = "count", quantity = 12 })
    if not request then return false, reason or "invalid_wood_request" end
    pruneCompletedDeliveries()
    if #pendingDeliveries >= DELIVERY_LIMIT
        and not availableDeliverySlot(Expedition._captureReturnCamp(camp) ~= nil) then
        return false, "wood_delivery_queue_full"
    end
    local integration = SC.ExpeditionIntegration
    if not integration or type(integration.woodDestinationAvailable) ~= "function" then
        return false, "wood_delivery_unavailable"
    end
    local ready, storageReason = integration.woodDestinationAvailable(records and records[1] and records[1].actor)
    if ready ~= true then return false, storageReason or "wood_storage_missing" end
    local site, why, sites, index, trip = selectWoodSite(records, options)
    if not site then return false, why end
    local area=options.mapTarget and options.mapTarget.version==2
    local wood = { version = area and 2 or 1, request = request, sites = sites, siteIndex = index,
        areaBounds=area and options.mapTarget.workBounds or nil,
        roadGoal=area and type(trip)=="table" and trip.woodRoadGoal or nil,
        acquisitions = {}, preparation = true, preparationReason = "wood_preparing_axes",
        workers = {}, loans = {} }
    local started, value = Expedition.start(records, {
        kind = "wood", destination = copyPoint(site.anchor), wood = wood,
        turnHomeAfterHours = options.turnHomeAfterHours or (not options.arriveByHour and 4 or nil),
        arriveByHour = options.arriveByHour,
        doctrine = options.doctrine, travelMode = options.travelMode or "road",
        parkingZoneId = options.parkingZoneId, vehicleSqlId = options.vehicleSqlId,
        restockBaseDuty = options.restockBaseDuty == true,
        mapTarget = options.mapTarget,
        repeatSelection = options.repeatSelection,
    })
    if started and mission and mission.scout and mission.scout.wood then
        mission.scout.wood.tripId = mission.radioSession
    end
    return started, value
end

local function activeWoodCar(itinerary)
    local car = itinerary and itinerary.vehicle
    return car and car.state ~= "abandoned" and car or nil
end

function Expedition.woodRequestFor(actor)
    local itinerary = mission and mission.scout
    local wood = itinerary and itinerary.wood
    if actor == nil or not wood or not mission.members[actor] or mission.terminal
        or mission.technicalIssue then return nil end
    if wood.pendingReturnReason or wood.pendingCarReturnReason
        or itinerary.departurePreparation and itinerary.departurePreparation.returnReason then return nil end
    if wood.preparation and actor ~= mission.leader.actor then return nil end
    if not wood.preparation and itinerary.phase ~= "wood_working" then return nil end
    local car = activeWoodCar(itinerary)
    return { missionId = mission.radioSession, wood = wood, roster = mission.roster,
        destination = itinerary.destination, bounds = wood.sites[wood.siteIndex].bounds,
        areaBounds=wood.version==2 and wood.areaBounds or nil,
        radius = 8, carId = car and car.sqlId, carStop = car and car.sitePoint,
        leaderId = mission.leader.id,
        phase = wood.preparation and "preparing" or "working" }
end

function Expedition.woodPreparationFor(actor)
    local context = Expedition.woodRequestFor(actor)
    return context and context.wood.preparation and context or nil
end

function Expedition._updateWoodWork(actor, snapshot)
    local context = Expedition.woodRequestFor(actor)
    if not context or not SC.ExpeditionWood then return false, "wood_work_unavailable" end
    context.snapshot = snapshot
    if context.wood.preparation then
        local handled, reason, ready = SC.ExpeditionWood.prepare(context.roster, context.wood,
            activeWoodCar(mission.scout), mission.leader.id,
            { gearOnly = mission.scout.departurePreparation ~= nil })
        context.wood.preparationReason = reason
        if ready == true then
            local hour = scoutWorldHour()
            if not SC.ExpeditionWood.outsideWorkAllowed() then
                context.wood.preparationReason = "wood_waiting_for_daylight"
                return true, "wood_waiting_for_daylight"
            end
            context.wood.preparation = nil
            context.wood.preparationReason = nil
            local scout = mission.scout
            if not scout.departurePreparation then
                if hour and scout.departureHour and scout.turnHomeAtHour then
                    scout.turnHomeAtHour = hour + scout.turnHomeAtHour - scout.departureHour
                end
                scout.departureHour = hour or scout.departureHour
                scout.roadRoute, scout.travelBudget = nil, nil
                scout.trail = { { x = math.floor(mission.leader.actor:getX()),
                    y = math.floor(mission.leader.actor:getY()), z = math.floor(mission.leader.actor:getZ()) } }
            end
            Expedition._syncDeparturePreparation(mission)
            if not scout.departurePreparation then announceDeparture(mission) end
        end
        return handled == true or ready ~= true, reason or "wood_preparing_axes"
    end
    context.approachSource = Expedition.approachWoodSource
    context.mapItinerary = mission.scout
    return SC.ExpeditionWood.update(actor, context)
end

-- Work speech reads each result after the fact; it never changes one.
function Expedition.updateWood(actor, snapshot)
    local handled, reason, done = Expedition._updateWoodWork(actor, snapshot)
    if SC.WorkVoice and type(SC.WorkVoice.woodResult) == "function" then
        pcall(SC.WorkVoice.woodResult, actor, reason)
    end
    return handled, reason, done
end

function Expedition.fishingGearStatus(records)
    if type(records) ~= "table" or not SC.Fishing
        or type(SC.Fishing.checkGear) ~= "function" then
        return false, "fishing_gear_unavailable"
    end
    local leader = records[1]
    if not leader or not leader.actor then
        return false, "leader_unavailable"
    end
    local ready, reason = SC.Fishing.checkGear(leader.actor)
    if not ready then
        return false, reason, leader.name or leader.id or "?"
    end
    return true
end

-- Preparation uses the ordinary decision/action owner. The itinerary pulse
-- holds every travel mode until physical, verified storage pickups finish.
function Expedition.fishingPreparationFor(actor)
    if mission and not mission.restoring and not mission.terminal
        and mission.leader.actor == actor and alive(mission.leader)
        and mission.scout then
        local preparation = mission.scout.departurePreparation
        if not preparation or not preparation.returnReason then return mission.scout.fishingPreparation end
    end
    return nil
end

function Expedition.updateFishingPreparation(actor)
    local preparation = Expedition.fishingPreparationFor(actor)
    if not preparation then return false, "fishing_preparation_inactive" end
    local scout, now = mission.scout, SC.GameplayUtil.nowMs()
    local worldHour = scoutWorldHour()
    if scout.arriveByHour and worldHour and worldHour >= scout.arriveByHour then
        if scout.vehicle and SC.ExpeditionCar then
            local recalled, why = SC.ExpeditionCar.requestReturn(
                mission, now, "arrival_reserve_reached")
            if not recalled then return true, preparation.reason end
            cancelFishingPreparation()
            scout.fishingPreparation = nil
        else
            startReturnFromSite(scout, "arrival_reserve_reached")
        end
        return true, "arrival_reserve_reached"
    end
    if now < (preparation.retryAt or 0) then
        return true, preparation.reason
    end
    local active = SC.Fishing.prepareGear(actor)
    if SC.Fishing.checkGear(actor) then
        if not scout.departurePreparation and scout.departureHour ~= nil then
            if worldHour == nil then return true, preparation.reason end
            if scout.turnHomeAtHour ~= nil then
                scout.turnHomeAtHour = worldHour
                    + (scout.turnHomeAtHour - scout.departureHour)
            end
            scout.departureHour = worldHour
        end
        cancelFishingPreparation()
        scout.fishingPreparation = nil
        -- The leader may have walked to another shelf while gathering gear.
        -- Rebuild road entry and travel allowance from its actual position.
        if not scout.departurePreparation then
            scout.roadRoute, scout.travelBudget = nil, nil
            scout.trail = { { x = math.floor(actor:getX()),
                y = math.floor(actor:getY()), z = math.floor(actor:getZ()) } }
        end
        Expedition._syncDeparturePreparation(mission)
        if not scout.departurePreparation then announceDeparture(mission) end
        return true, "fishing_gear_ready"
    end
    local _, missing = SC.Fishing.checkGear(actor)
    preparation.reason = active and (missing == "fishing_bait_missing"
        and "fishing_preparing_bait" or "fishing_preparing_rod")
        or (missing == "fishing_bait_missing"
            and "fishing_bait_missing" or "fishing_rod_missing")
    preparation.retryAt = not active and now + 30000 or nil
    if SC.WorkVoice and type(SC.WorkVoice.fishingPrepResult) == "function" then
        pcall(SC.WorkVoice.fishingPrepResult, actor, preparation.reason)
    end
    return true, preparation.reason
end

function Expedition.startAtPlace(records, placeId, kind, options)
    local camp, startReason = departureCamp()
    if not camp then return false, startReason end
    if type(placeId) ~= "string" or #placeId < 1 or #placeId > 64
        or (kind ~= "scout" and kind ~= "search") then
        return false, "invalid_place_plan"
    end
    if type(records) ~= "table" or #records < 1
        or type(records[1]) ~= "table" or records[1].actor == nil then
        return false, "expedition_member_unavailable"
    end
    local lookup = SC.ExpeditionPlaces
    if lookup == nil or type(lookup.targetableById) ~= "function" then
        return false, "place_lookup_unavailable"
    end
    local x, y = SC.GameplayUtil.position(records[1].actor)
    if x == nil or y == nil then return false, "leader_unavailable" end
    options = type(options) == "table" and options or {}
    local selected, reason
    if options.mapTarget then
        local target
        target, reason = SC.ExpeditionTargets.validate(options.mapTarget,
            SC.ExpeditionTargets.context(records[1].actor, options.travelMode or "road"))
        if not target or target.kind ~= kind or target.id ~= placeId then return false, reason or "map_target_changed" end
        selected = target.place
    else
        selected, reason = Expedition.resolvePlace(records[1], placeId, kind)
    end
    if selected == nil then return false, reason or "place_no_longer_selectable" end
    if type(lookup.plannedApproach) ~= "function"
        or (type(lookup.pollLoadedSiteApproach) ~= "function"
            and type(lookup.loadedSiteApproach) ~= "function") then
        return false, "place_approach_unavailable"
    end
    local approach, approachReason = lookup.plannedApproach(
        selected, records[1].actor)
    if approach == nil then
        return false, approachReason or "place_approach_unavailable"
    end
    options = type(options) == "table" and options or {}
    return Expedition.start(records, {
        kind = kind,
        destination = { x = approach.x, y = approach.y, z = approach.z },
        site = selected,
        request = options.request, radius = options.radius,
        turnHomeAfterHours = options.turnHomeAfterHours,
        arriveByHour = options.arriveByHour,
        doctrine = options.doctrine,
        travelMode = options.travelMode,
        parkingZoneId = options.parkingZoneId,
        vehicleSqlId = options.vehicleSqlId,
        restockBaseDuty = options.restockBaseDuty == true,
        mapTarget = options.mapTarget,
        repeatSelection = options.repeatSelection,
    })
end

function Expedition.resolvePlace(leader, id, kind)
    if not leader or not leader.actor then return nil, "leader_unavailable" end
    if kind == "fish" then
        return SC.Fishing.bankById(leader.actor, id,
            SC.Config and SC.Config.get("expeditionFishingRadius"))
    end
    local x, y = SC.GameplayUtil.position(leader.actor)
    if not x or not y then return nil, "leader_unavailable" end
    return SC.ExpeditionPlaces.targetableById(math.floor(x), math.floor(y),
        SC.Config and SC.Config.get("expeditionDestinationRadius"), id)
end

function Expedition.repeatReadiness(records, kind, preview)
    local rows = {}
    local function add(reason, record)
        rows[#rows + 1] = { reason = reason, name = record and (record.name or record.id) }
    end
    local carId = preview and preview.carSqlId
    if kind == "fish" then
        local ready, reason = Expedition.fishingGearStatus(records)
        if not ready then add(reason, records[1]) end
    elseif kind == "wood" then
        local ready, reason = SC.ExpeditionWood.departureReady(records, { loans = {} },
            carId and { sqlId = carId })
        if not ready then add(reason) end
    elseif kind == "fuel" then
        local ready, reason = SC.ExpeditionFuel.carriedGearStatus(records, carId)
        if not ready then add(reason) end
    end
    if kind == "scout" then return rows end
    local cargoWeight = kind == "fuel" and SC.ExpeditionFuel.departureCargoWeight()
        or kind == "wood" and 9 or 1
    if SC.Logistics and SC.Logistics.expeditionCargoStatus then
        for _, record in ipairs(records) do
            local allowHeldBag = kind ~= "wood"
            local ready = SC.Logistics.expeditionCargoStatus(record.actor, cargoWeight, allowHeldBag)
            if ready ~= true then add(ready == false and "pack_space_needed" or "pack_space_unknown", record) end
        end
    end
    return rows
end

local function previewToPoint(leader, approach, travelMode)
    local distance = distanceToPoint(leader.actor, approach)
    if travelMode ~= "road" then
        return { mode = "local", distance = math.floor(distance + 0.5) }
    end
    if SC.ExpeditionRoute == nil then
        return nil, "road_routing_unavailable"
    end
    local route, routeReason = SC.ExpeditionRoute.plan(
        leader.actor, approach)
    if route == nil then return nil, routeReason end
    local streets, seen = {}, {}
    for _, point in ipairs(route.points) do
        if point.street ~= "" and not seen[point.street] then
            seen[point.street] = true
            streets[#streets + 1] = point.street
        end
    end
    -- Off-road stretches at either end are walked in loaded local legs.
    local x, y = SC.GameplayUtil.position(leader.actor)
    local entry, exit = route.points[1], route.points[#route.points]
    local function tiles(fromX, fromY, point)
        return math.floor(math.sqrt((fromX - point.x)^2
            + (fromY - point.y)^2) + 0.5)
    end
    return { mode = "road", distance = math.floor(
        route.roadLength + 0.5), streets = streets,
        provisional = route.inferredJunctions > 0,
        elapsedMs = route.elapsedMs,
        offRoadStart = x ~= nil and y ~= nil and tiles(x, y, entry) or 0,
        offRoadEnd = tiles(exit.x, exit.y, approach) }
end

function Expedition.previewMapTarget(records, target, options)
    options = options or {}
    local fresh, reason = SC.ExpeditionTargets.validate(target,
        SC.ExpeditionTargets.context(records and records[1] and records[1].actor, options.travelMode or "road"))
    if not fresh then return nil, reason end
    if fresh.kind == "wood" or fresh.kind == "fuel" then
        local copy = {}
        for k,v in pairs(options) do copy[k]=v end
        copy.mapTarget = fresh
        if fresh.kind == "fuel" then return Expedition.previewFuelCollection(records, copy) end
        return Expedition.previewWoodCollection(records, copy)
    end
    if options.travelMode == "drive" then
        return Expedition.previewDrive(records, fresh.place, fresh.kind == "fish",
            options.parkingZoneId, options.vehicleSqlId, fresh)
    end
    local approach, why
    if fresh.kind == "fish" then approach = fresh.anchor
    else approach, why = SC.ExpeditionPlaces.plannedApproach(fresh.place, records[1].actor) end
    if not approach then return nil, why or "place_approach_unavailable" end
    return previewToPoint(records[1], approach, options.travelMode or "road")
end

function Expedition.previewAtPlace(leader, place, travelMode)
    if leader == nil or leader.actor == nil or type(place) ~= "table" then
        return nil, "leader_unavailable"
    end
    local approach, reason = SC.ExpeditionPlaces.plannedApproach(
        place, leader.actor)
    if approach == nil then return nil, reason end
    return previewToPoint(leader, approach, travelMode)
end

function Expedition.previewAtFishingBank(leader, bank, travelMode)
    if leader == nil or leader.actor == nil or type(bank) ~= "table" then
        return nil, "leader_unavailable"
    end
    local selected, reason = SC.Fishing.bankById(leader.actor, bank.id,
        SC.Config and SC.Config.get("expeditionFishingRadius"))
    if not selected then return nil, reason end
    return previewToPoint(leader, selected.anchor, travelMode)
end

function Expedition.previewDrive(records, place, fishing, parkingZoneId, vehicleSqlId, mapTarget)
    if type(records) ~= "table" or not records[1]
        or not records[1].actor or type(place) ~= "table" then
        return nil, "leader_unavailable"
    end
    local approach, reason
    if fishing then
        local selected
        if mapTarget then
            local target
            target, reason = SC.ExpeditionTargets.validate(mapTarget,
                SC.ExpeditionTargets.context(records[1].actor, "drive"))
            selected = target and target.place
        else
            selected, reason = SC.Fishing.bankById(records[1].actor,
                place.id, SC.Config and SC.Config.get("expeditionFishingRadius"))
        end
        approach = selected and selected.anchor or nil
    else
        approach, reason = SC.ExpeditionPlaces.plannedApproach(
            place, records[1].actor)
    end
    if not approach then return nil, reason end
    local trip, why = SC.ExpeditionCar.preflight(records,
        parkingZoneId, vehicleSqlId, approach)
    if not trip then return nil, why end
    local streets, seen = {}, {}
    for _, point in ipairs(trip.route.points) do
        if point.street ~= "" and not seen[point.street] then
            seen[point.street] = true
            streets[#streets + 1] = point.street
        end
    end
    return { mode = "road", distance = math.floor(
        trip.route.roadLength + 0.5), streets = streets,
        carSqlId = trip.sqlId,
        carName = SC.ExpeditionCar.displayName(trip.vehicle),
        provisional = trip.route.inferredJunctions > 0,
        offRoadStart = math.floor(trip.access + 0.5),
        offRoadEnd = math.floor(math.sqrt((trip.exit.x - approach.x)^2
            + (trip.exit.y - approach.y)^2) + 0.5),
        fuel = string.format("%.1f", trip.fuel),
        fuelRequired = string.format("%.1f", trip.fuelRequired) }
end

function Expedition.previewWoodCollection(records, options)
    options = type(options) == "table" and options or {}
    local site, reason, _, _, trip = selectWoodSite(records, options)
    if not site then return nil, reason end
    local mode = options.travelMode or "road"
    local preview, why
    if mode == "drive" then
        local streets, seen = {}, {}
        for _, point in ipairs(trip.route and trip.route.points or {}) do
            if type(point.street) == "string" and point.street ~= "" and not seen[point.street] then
                seen[point.street], streets[#streets + 1] = true, point.street
            end
        end
        preview = { mode = "road", distance = math.floor((trip.route and trip.route.roadLength or site.distance) + 0.5),
            streets = streets, carSqlId = trip.sqlId,
            carName = SC.ExpeditionCar.displayName(trip.vehicle),
            provisional = true, fuel = string.format("%.1f", trip.fuel or 0),
            fuelRequired = string.format("%.1f", trip.fuelRequired or 0),
            offRoadStart = math.floor((trip.access or 0) + 0.5),
            offRoadEnd = math.floor(math.sqrt((trip.exit.x - site.anchor.x)^2
                + (trip.exit.y - site.anchor.y)^2) + 0.5) }
    else
        preview, why = previewToPoint(records[1], site.anchor, mode)
    end
    if not preview then return nil, why end
    preview.site, preview.provisional = SC.ExpeditionForests.copySite(site), true
    preview.workStop=type(trip)=="table" and trip.exit or nil
    return preview
end

function Expedition.previewForage(records, options)
    options = type(options) == "table" and options or {}
    local camp, reason = departureCamp()
    if not camp then return nil, reason end
    local leader = type(records) == "table" and records[1]
    if not leader or not leader.actor then return nil, "expedition_member_unavailable" end
    if not SC.ForageExpedition or not SC.Forage or not SC.Forage.available() or not SC.ExpeditionForests then
        return nil, "forage_unavailable"
    end
    -- Refuse before the forest scan: a night or late start only walks the
    -- crew out to turn straight back at dusk.
    local launch = SC.ForageExpedition.launchReason(leader.actor)
    if launch then return nil, launch end
    local focus = SC.ForageExpedition.focus(options.focus)
    if not focus then return nil, "invalid_forage_plan" end
    local mode = options.travelMode or "straight"
    if mode == "drive" and not SC.ExpeditionCar then return nil, "driving_unavailable" end
    local key = mode == "drive" and woodDiscoveryKey(records, options) or camp.id
    local found
    found, reason = SC.ExpeditionForests.preview(leader.actor, mode, {
        forageCamp = camp, radius = 1000, limit = 1, cacheKey = key, refresh = options.refresh == true,
    })
    if not found then return nil, reason end
    local site = found.candidates[1]
    local preview, trip, failure
    if mode == "drive" then
        trip, failure = SC.ExpeditionCar.preflight(records, options.parkingZoneId, options.vehicleSqlId, site.anchor)
        if trip and not SC.ForageExpedition.inRange(trip.exit, site.anchor) then
            trip, failure = nil, "forage_too_far_from_road"
        end
        if trip then
            preview = { mode = "road", distance = math.floor((trip.route and trip.route.roadLength or site.distance) + 0.5),
                streets = {}, carSqlId = trip.sqlId, carName = SC.ExpeditionCar.displayName(trip.vehicle),
                fuel = string.format("%.1f", trip.fuel or 0), fuelRequired = string.format("%.1f", trip.fuelRequired or 0),
                offRoadStart = math.floor((trip.access or 0) + 0.5),
                offRoadEnd = math.floor(math.sqrt((trip.exit.x - site.anchor.x)^2 + (trip.exit.y - site.anchor.y)^2) + 0.5),
                workStop = trip.exit }
        end
    else
        preview, failure = previewToPoint(leader, site.anchor, mode)
    end
    if not preview then
        local siteFailure = failure == "forage_too_far_from_road"
            or mode == "drive" and type(failure) == "string" and failure:match("^[A-Z_]+$") and failure ~= "DATA_NOT_READY"
            or mode == "road" and (failure == "road_route_unavailable" or failure == "route_entry_unreachable")
        if siteFailure and SC.ExpeditionForests.reject(leader.actor, "forage_" .. mode, site.id, key) then
            return nil, "forest_scan_pending"
        end
        return nil, failure or "no_reachable_forest"
    end
    preview.site, preview.focus, preview.provisional = site, focus, true
    return preview
end

function Expedition.startForage(records, options)
    options = type(options) == "table" and options or {}
    local preview, reason = Expedition.previewForage(records, options)
    if not preview then return false, reason end
    if options.expectedSiteId and preview.site.id ~= options.expectedSiteId then return false, "forage_site_changed" end
    return Expedition.start(records, {
        kind = "search", destination = preview.site.anchor,
        request = { category = "forage", quantity = SC.ForageExpedition.MAX_CARGO, focus = preview.focus },
        forage = { site = preview.site, focus = preview.focus },
        travelMode = options.travelMode or "straight", doctrine = options.doctrine,
        turnHomeAfterHours = options.turnHomeAfterHours or (not options.arriveByHour and 4 or nil),
        arriveByHour = options.arriveByHour, restockBaseDuty = options.restockBaseDuty == true,
        parkingZoneId = options.parkingZoneId, vehicleSqlId = options.vehicleSqlId,
        repeatSelection = options.repeatSelection,
    })
end

function Expedition.previewTrapLine(records, mode, targetId, options)
    local line, reason, site = Expedition._resolveTrapLine(records, mode, targetId)
    if not line then return nil, reason end
    options = type(options) == "table" and options or {}
    if options.travelMode ~= "drive" then
        return { mode = "straight", distance = math.ceil(distanceToPoint(records[1].actor, line.anchor)), site = site }
    end
    if not SC.ExpeditionCar then return nil, "driving_unavailable" end
    local trip, failure = SC.ExpeditionCar.preflight(records, options.parkingZoneId, options.vehicleSqlId, line.anchor)
    if not trip then return nil, failure end
    if not Expedition._trapLineStopFits(line.anchor, trip.exit) then return nil, "trap_line_too_far_from_road" end
    local streets, seen = {}, {}
    for _, point in ipairs(trip.route and trip.route.points or {}) do
        if type(point.street) == "string" and point.street ~= "" and not seen[point.street] then
            seen[point.street], streets[#streets + 1] = true, point.street
        end
    end
    return { mode = "road", distance = math.floor((trip.route and trip.route.roadLength or 0) + 0.5),
        streets = streets, carSqlId = trip.sqlId, carName = SC.ExpeditionCar.displayName(trip.vehicle),
        fuel = string.format("%.1f", trip.fuel or 0), fuelRequired = string.format("%.1f", trip.fuelRequired or 0),
        offRoadStart = math.floor((trip.access or 0) + 0.5),
        offRoadEnd = math.ceil(math.sqrt((trip.exit.x - line.anchor.x)^2 + (trip.exit.y - line.anchor.y)^2)),
        workStop = copyPoint(trip.exit), site = site, provisional = true }
end

-- Persist only stable companion IDs and command serials. Native actors,
-- chunk maps, UI, and in-flight radio callbacks cannot cross a save boundary.
function Expedition.export()
    pruneCompletedDeliveries()
    if mission == nil or mission.terminal then
        local idleSlotId = SC.ViewSession.slotSqlId() or reusableSlotSqlId
        if validSlotSqlId(idleSlotId) then
            local wood = lastDebrief and lastDebrief.kind == "wood"
            for _, record in ipairs(pendingDeliveries) do if record.kind == "wood" then wood = true break end end
            return { schema = wood and 7 or 2, state = "idle",
                slotSqlId = idleSlotId,
                debrief = copyDebrief(lastDebrief),
                deliveries = copyDeliveryList(pendingDeliveries) }
        end
        return nil
    end
    -- Driving recalls can change direction inside ExpeditionCar instead of
    -- startReturnFromSite. Save the new leg, never an outbound allowance in a
    -- homeward car descriptor that restores through the walking validator.
    local scout = mission.scout
    local savedBudget = scout and scout.travelBudget
    local savedLegs = scout and scout.legs
    if scout and scout.travelBudget
        and scout.travelBudget.phase ~= travelBudgetPhase(scout) then
        savedBudget, savedLegs = nil, 0
    end
    local roster, rosterNames, survivors = {}, {}, {}
    for _, record in ipairs(mission.roster) do
        roster[#roster + 1] = record.id
        rosterNames[record.id] = record.name or record.id
        if (mission.restoring and mission.survivors[record.id])
            or (not mission.restoring and alive(record)) then
            survivors[#survivors + 1] = record.id
        end
    end
    local leaderId = mission.leader and mission.leader.id
    local leaderAlive = false
    for _, id in ipairs(survivors) do
        if id == leaderId then leaderAlive = true break end
    end
    if not leaderAlive then leaderId = survivors[1] or leaderId end
    local sqlOk, sqlValue = false, nil
    if SCSplitScreenProbe ~= nil then
        sqlOk, sqlValue = pcall(function()
            return SCSplitScreenProbe.leaderSqlId()
        end)
    end
    local liveSqlId = sqlOk and tonumber(sqlValue) or nil
    local slotSqlId = type(liveSqlId) == "number" and liveSqlId >= 2
        and liveSqlId or SC.ViewSession.slotSqlId() or mission.slotSqlId
    if not validSlotSqlId(slotSqlId) then slotSqlId = nil end
    local scoutTrail
    if mission.scout ~= nil then
        scoutTrail = {}
        for index, point in ipairs(mission.scout.trail) do
            scoutTrail[index] = copyPoint(point)
        end
    end
    local saved = {
        schema = mission.scout and (mission.scout.wood and 7 or mission.scout.vehicle and 6
            or ((mission.scout.extended
                or mission.scout.road ~= nil) and 5
            or mission.scout.kind == "search" and 4 or 3))
            or 1,
        roster = roster, rosterNames = rosterNames, survivors = survivors,
        leaderId = leaderId, radioSession = mission.radioSession,
        doctrine = mission.doctrine,
        radioSequence = mission.radioSequence,
        homeBaseId = mission.homeBaseId,
        restockBaseDuty = mission.restockBaseDuty,
        returnCamp = Expedition._copyReturnCamp(mission.returnCamp, mission.homeBaseId),
        repeatPlan = Expedition.copyRepeatPlan(mission.repeatPlan, mission.radioSession),
        commandSerials = mission.commandSerials,
        integration = mission.integration and SC.ExpeditionIntegration
            and SC.ExpeditionIntegration.copy(mission.integration) or nil,
        deliveries = copyDeliveryList(pendingDeliveries),
        progressReport = copyProgressReport(mission.lastProgressReport),
        debrief = copyDebrief(lastDebrief),
        slotSqlId = slotSqlId,
        scout = mission.scout and {
            kind = mission.scout.kind,
            travelMode = mission.scout.travelMode,
            phase = mission.scout.phase,
            destination = copyPoint(mission.scout.destination),
            returnPoint = copyPoint(mission.scout.returnPoint),
            legs = savedLegs,
            travelBudget = copyTravelBudget(savedBudget),
            trail = scoutTrail,
            returnIndex = mission.scout.returnIndex,
            observation = copyObservation(mission.scout.observation),
            mapObservations = SC.ExpeditionNotes
                and SC.ExpeditionNotes.copyObservations(mission.scout.mapObservations),
            search = copySearch(mission.scout.search),
            wood = copyWood(mission.scout.wood),
            trapLine = Expedition._copyTrapLine(mission.scout.trapLine),
            forage = mission.scout.forage and SC.ForageExpedition.copy(mission.scout.forage) or nil,
            site = copySite(mission.scout.site),
            forceEntry = SC.ForceEntry.copyTrip(mission.scout.forceEntry),
            turnHomeAtHour = mission.scout.turnHomeAtHour,
            arriveByHour = mission.scout.arriveByHour,
            departureHour = mission.scout.departureHour,
            fishingPreparation = copyFishingPreparation(
                mission.scout.fishingPreparation),
            departurePreparation = Expedition._copyDeparturePreparation(
                mission.scout.departurePreparation, mission.roster),
            endReason = mission.scout.endReason,
            returnRequested = mission.scout.returnRequested == true or nil,
            road = mission.scout.road and {
                version = 1, phase = mission.scout.road.phase,
                fingerprint = mission.scout.road.fingerprint,
                goal = copyPoint(mission.scout.road.goal),
                avoidance = copyRoadAvoidance(
                    mission.scout.road.avoidance),
            } or nil,
            trailReturn = mission.scout.trailReturn == true or nil,
            hordeDetours = mission.scout.hordeDetours,
            -- Reload rebuilds a technical hold. A player's explicit Hold
            -- remains authoritative even while the native team is rebinding.
            returnRouteHold = (mission.scout.returnRouteHold == true
                or mission.scout.pause and mission.scout.pause.reason == "return_route_stuck"
                    and mission.scout.pause.playerHold == true) and true or nil,
            pause = mission.scout.pause
                and mission.scout.pause.reason ~= "return_route_stuck"
                and copyPause(mission.scout.pause) or nil,
            pushUntilHour = mission.scout.pushUntilHour,
            vehicle = mission.scout.vehicle and SC.ExpeditionCar
                and SC.ExpeditionCar.exportDescriptor(mission.scout.vehicle,
                    mission.roster, mission.roster[1].id) or nil,
        } or nil,
    }
    if mission.scout and mission.scout.mapTarget then
        saved.baseSchema, saved.schema = saved.schema, 8
        saved.scout.mapTarget = SC.ExpeditionTargets.copy(mission.scout.mapTarget)
    end
    if mission.scout and mission.scout.kind == "home" then
        saved.schema = 9
        saved.scout.home = SC.HomeTrip.copyState(mission.scout.home)
    end
    if mission.scout and mission.scout.fuel then
        saved.schema,saved.baseSchema=10,nil
        saved.scout.fuel=SC.ExpeditionFuel.copy(mission.scout.fuel)
    end
    return saved
end

local function phaseAfterCarRestore(savedPhase, vehicle)
    return vehicle and vehicle.state == "interrupted_by_load"
        and "interrupted_by_load" or savedPhase
end

function Expedition.restore(saved)
    if mission ~= nil then return false, "expedition is already active" end
    if type(saved)=="table" and saved.schema==10 then
        local scout=saved.scout
        if type(saved.roster)~="table" or #saved.roster<1 or #saved.roster>4
            or type(scout)~="table" or scout.kind~="fuel" or not SC.ExpeditionFuel.valid(scout.fuel)
            or scout.fuel.tripId~=saved.radioSession or not scout.vehicle
            or (scout.travelMode~="drive" and (scout.travelMode~="straight"
                or type(scout.vehicle)~="table" or scout.vehicle.state~="abandoned")) then
            return false,"saved fuel itinerary is invalid"
        end
        local ids={}
        for _,id in ipairs(saved.roster or {}) do ids[id]=true end
        local vehicle=SC.ExpeditionCar.copyDescriptor(scout.vehicle,saved.roster,saved.roster[1])
        if not vehicle then return false,"saved fuel car is invalid" end
        if scout.phase~="fuel_working" and scout.phase~="outbound" and scout.phase~="inbound"
            and scout.phase~="awaiting_player" and (scout.travelMode=="straight"
                or (scout.phase~=vehicle.state
                    and not SC.ExpeditionCar.savedTransitionPhaseMatches(vehicle,scout.phase))) then
            return false,"saved fuel phase is invalid"
        end
        if scout.phase=="fuel_working" and not scout.fuel.startedHour then return false,"saved fuel work start is invalid" end
        if scout.fuel.workerId and not ids[scout.fuel.workerId] then return false,"saved fuel worker outside roster" end
        if scout.fuel.donor and not ids[scout.fuel.donor.memberId] then return false,"saved fuel donor outside roster" end
        for _,row in ipairs(scout.fuel.acquisitions) do if not ids[row.memberId] then return false,"saved fuel cargo outside roster" end end
        if scout.mapTarget and (not SC.ExpeditionTargets.valid(scout.mapTarget)
            or not SC.ExpeditionTargets.matchesMission(scout.mapTarget,scout)) then return false,"saved fuel target invalid" end
        local shared={}
        for k,v in pairs(saved) do shared[k]=v end
        shared.schema,shared.baseSchema=6,nil
        shared.scout={}
        for k,v in pairs(scout) do shared.scout[k]=v end
        shared.scout.kind,shared.scout.fuel,shared.scout.mapTarget="search",nil,nil
        shared.scout.site=nil
        if scout.phase=="fuel_working" then shared.scout.phase="searching" end
        local begun=scout.fuel.startedHour
        shared.scout.search={request={category="tools",quantity=1},acquisitions={},radius=5,
            startedHour=begun,deadlineHour=begun and begun+24 or nil,
            endReason=(scout.phase=="inbound" or scout.phase=="awaiting_player") and "radio_return" or nil}
        local restored,why=Expedition.restore(shared)
        if not restored then return false,why end
        mission.scout.kind,mission.scout.search="fuel",nil
        mission.scout.fuel=SC.ExpeditionFuel.copy(scout.fuel)
        mission.scout.phase = phaseAfterCarRestore(scout.phase, mission.scout.vehicle)
        mission.scout.mapTarget=scout.mapTarget and SC.ExpeditionTargets.copy(scout.mapTarget) or nil
        Expedition._syncDeparturePreparation(mission)
        return true
    end
    if type(saved) == "table" and saved.schema == 9 then
        local legacy, reason
        if SC.HomeTrip then legacy, reason = SC.HomeTrip.savedLegacy(saved) end
        if not legacy then return false, reason or "saved home itinerary is invalid" end
        local restored, issue = Expedition.restore(legacy)
        if restored then
            mission.scout.kind, mission.scout.home = "home", SC.HomeTrip.copyState(saved.scout.home)
            mission.returnCamp = nil
            if mission.scout.vehicle and mission.scout.vehicle.state=="abandoned" then mission.scout.travelMode="straight" end
        end
        return restored, issue
    end
    if type(saved) == "table" and saved.schema == 8 then
        if type(saved.scout) ~= "table" then return false, "saved map itinerary is invalid" end
        local target = saved.scout and saved.scout.mapTarget
        if not SC.ExpeditionTargets or not SC.ExpeditionTargets.matchesMission(target, saved.scout)
            or (saved.baseSchema ~= 3 and saved.baseSchema ~= 4 and saved.baseSchema ~= 5
                and saved.baseSchema ~= 6 and saved.baseSchema ~= 7) then
            return false, "saved map target is invalid"
        end
        local legacy = {}
        for k,v in pairs(saved) do legacy[k]=v end
        legacy.schema, legacy.baseSchema = saved.baseSchema, nil
        legacy.scout = {}
        for k,v in pairs(saved.scout) do legacy.scout[k]=v end
        legacy.scout.mapTarget = nil
        local restored, reason = Expedition.restore(legacy)
        if restored and mission and mission.scout then
            mission.scout.mapTarget = SC.ExpeditionTargets.copy(target)
        end
        return restored, reason
    end
    if type(saved) == "table" and saved.schema == 7 and saved.state == "idle" then
        local shared = {}
        for key, value in pairs(saved) do shared[key] = value end
        shared.schema = 2
        return Expedition.restore(shared)
    end
    if type(saved) == "table" and saved.schema == 7 then
        local scout = saved.scout
        if type(scout) ~= "table" or scout.kind ~= "wood" or scout.search ~= nil
            or not validWood(scout.wood) or not validPoint(scout.destination)
            or scout.wood.tripId ~= saved.radioSession
            or (scout.phase == "wood_working" and not scout.wood.startedHour)
            or scout.site ~= nil or scout.observation ~= nil
            or (scout.wood.preparation and scout.phase ~= "outbound"
                and scout.phase ~= "walking_to_car" and scout.phase ~= "boarding_out") then
            return false, "saved wood itinerary is invalid"
        end
        local known = {}
        for _, id in ipairs(type(saved.roster) == "table" and saved.roster or {}) do known[id] = true end
        if scout.wood.cutterId ~= nil and not known[scout.wood.cutterId] then
            return false, "saved wood cutter is outside the roster"
        end
        for id in pairs(scout.wood.workers or {}) do
            if not known[id] then return false, "saved wood worker is outside the roster" end
        end
        for id in pairs(scout.wood.loans or {}) do
            if not known[id] then return false, "saved wood tool loan is outside the roster" end
        end
        for _, receipt in ipairs(scout.wood.acquisitions) do
            if not known[receipt.memberId] then return false, "saved wood cargo is outside the roster" end
        end
        -- Reuse the established roster/travel/car validator. The temporary
        -- search descriptor exists only during validation, never as live work.
        local shared = {}
        for key, value in pairs(saved) do shared[key] = value end
        shared.schema = scout.vehicle ~= nil and 6 or 5
        shared.scout = {}
        for key, value in pairs(scout) do shared.scout[key] = value end
        shared.scout.kind, shared.scout.wood = "search", nil
        if scout.phase == "wood_working" then shared.scout.phase = "searching" end
        local begun = scout.wood.startedHour
        shared.scout.search = { request = { category = "construction", quantity = 1 },
            acquisitions = {}, radius = 5, startedHour = begun,
            deadlineHour = begun and begun + 24 or nil,
            endReason = (scout.phase == "inbound" or scout.phase == "awaiting_player")
                and (begun and "quantity_met" or "radio_return") or nil }
        local restored, reason = Expedition.restore(shared)
        if not restored then return false, reason end
        mission.scout.kind, mission.scout.search = "wood", nil
        mission.scout.wood = copyWood(scout.wood)
        if scout.wood.preparation and mission.scout.vehicle
            and scout.vehicle.state == "walking_to_car" then
            mission.scout.vehicle.state = "walking_to_car"
        end
        mission.scout.phase = phaseAfterCarRestore(scout.phase, mission.scout.vehicle)
        Expedition._syncDeparturePreparation(mission)
        return true
    end
    if type(saved) == "table" and saved.schema == 6 then
        if type(saved.scout) ~= "table" then
            return false, "saved scout itinerary is invalid"
        end
        -- Run the proven walking descriptor validator over the shared
        -- mission/loot fields, then restore the car subrecord separately.
        -- A damaged car record must not erase a valid search mission.
        local walking = {}
        for key, value in pairs(saved) do walking[key] = value end
        walking.schema = 5
        walking.scout = {}
        for key, value in pairs(saved.scout) do walking.scout[key] = value end
        local savedPhase = saved.scout.phase
        local carSaved = saved.scout.vehicle
        local homeLeg = type(carSaved) == "table" and carSaved.leg == "home"
            or type(walking.scout.trapLine) == "table" and walking.scout.trapLine.phase == "returning"
        -- Earlier schema-6 car recalls omitted the Search return reason.
        -- The saved home leg proves that a never-started Search was recalled;
        -- preserve that fact without inventing completed Search work.
        if homeLeg and walking.scout.kind == "search"
            and type(walking.scout.search) == "table"
            and walking.scout.search.startedHour == nil
            and walking.scout.search.endReason == nil then
            local migrated = {}
            for key, value in pairs(walking.scout.search) do
                migrated[key] = value
            end
            walking.scout.search = migrated
            walking.scout.search.endReason = "legacy_car_return"
        end
        if type(walking.scout.trapLine) == "table" and walking.scout.trapLine.phase == "returning" then
            walking.scout.phase = savedPhase == "awaiting_player" and "awaiting_player" or "inbound"
        elseif savedPhase ~= "outbound" and savedPhase ~= "entering_site"
            and savedPhase ~= "observing"
            and savedPhase ~= "searching" and savedPhase ~= "inbound"
            and savedPhase ~= "awaiting_player" then
            walking.scout.phase = homeLeg and "inbound" or "outbound"
        end
        walking.scout.travelMode = "straight"
        walking.scout.road = nil
        walking.scout.trailReturn = nil
        walking.scout.vehicle = nil
        local restored, reason = Expedition.restore(walking)
        if not restored then return false, reason end
        local car, carReason = SC.ExpeditionCar.restoreDescriptor(
            carSaved, mission.roster, saved.roster[1])
        if car and mission.scout.trapLine and (car.field
            or not Expedition._trapLineStopFits(mission.scout.trapLine.anchor, car.siteStop)) then
            car, carReason = nil, "trap_line_too_far_from_road"
        end
        if car then
            if savedPhase == "returning_to_car" and car.leg == "home"
                and mission.scout.search and mission.scout.search.request.category == "fish" then
                car.state = "returning_to_car"
            end
            -- No seat or engine action has begun during gear preparation.
            if (mission.scout.fishingPreparation or mission.scout.departurePreparation
                or mission.scout.trapLine and mission.scout.trapLine.phase == "preparing") and type(carSaved) == "table"
                and carSaved.state == "walking_to_car" then
                car.state = "walking_to_car"
            end
            mission.scout.vehicle = car
            mission.scout.travelMode = car.state == "abandoned" and "straight" or "drive"
            mission.scout.phase = phaseAfterCarRestore(savedPhase, car)
        else
            mission.vehicleRestoreIssue = carReason
            mission.scout.vehicle = nil
            mission.scout.travelMode = "straight"
            mission.scout.roadRoute = nil
            mission.scout.road = nil
        end
        return true
    end
    if type(saved) == "table" and saved.schema == 2 then
        if saved.state ~= "idle" or not validSlotSqlId(saved.slotSqlId)
            or saved.roster ~= nil or saved.survivors ~= nil
            or saved.leaderId ~= nil
            or (saved.debrief ~= nil and not validDebrief(saved.debrief, true))
            or not validDeliveryList(saved.deliveries) then
            return false, "saved idle expedition slot is invalid"
        end
        reusableSlotSqlId = saved.slotSqlId
        if SC.ViewSession.slotSqlId() == nil then
            SC.ViewSession.rememberSlotSqlId(saved.slotSqlId)
        end
        lastDebrief = Expedition._restoreDebrief(saved.debrief)
        pendingDeliveries = copyDeliveryList(saved.deliveries)
        return true
    end
    if type(saved) ~= "table" or (saved.schema ~= 1
            and saved.schema ~= 3 and saved.schema ~= 4
            and saved.schema ~= 5)
        or type(saved.roster) ~= "table" or #saved.roster < 1
        or #saved.roster > 4 or type(saved.survivors) ~= "table"
        or type(saved.leaderId) ~= "string"
        or type(saved.radioSession) ~= "string"
        or #saved.radioSession < 1 or #saved.radioSession > 128
        or type(saved.radioSequence) ~= "number"
        or (saved.doctrine ~= nil
            and not MISSION_DOCTRINES[saved.doctrine])
        or saved.radioSequence < 0 or saved.radioSequence > 1000000
        or saved.radioSequence ~= math.floor(saved.radioSequence)
        or (saved.slotSqlId ~= nil
            and not validSlotSqlId(saved.slotSqlId))
        or (saved.homeBaseId ~= nil
            and (type(saved.homeBaseId) ~= "string"
                or #saved.homeBaseId < 1 or #saved.homeBaseId > 128))
        or (saved.restockBaseDuty ~= nil
            and type(saved.restockBaseDuty) ~= "boolean")
        or (saved.integration ~= nil and (not SC.ExpeditionIntegration
            or not SC.ExpeditionIntegration.valid(saved.integration)))
        or not validDeliveryList(saved.deliveries)
        or not validProgressReport(saved.progressReport)
        or (saved.debrief ~= nil and not validDebrief(saved.debrief, true)) then
        return false, "saved expedition descriptor is invalid"
    end
    local scout = saved.scout
    if saved.schema == 3 or saved.schema == 4 or saved.schema == 5 then
        if type(scout) ~= "table"
            or (scout.phase ~= "outbound" and scout.phase ~= "entering_site"
                and scout.phase ~= "observing"
                and scout.phase ~= "searching" and scout.phase ~= "inbound"
                and scout.phase ~= "awaiting_player")
            or (saved.schema == 3 and (scout.kind ~= nil
                and scout.kind ~= "scout" or scout.search ~= nil
                or scout.phase == "searching"))
            or (scout.fishingPreparation ~= nil and (
                type(scout.fishingPreparation) ~= "table"
                or not FISHING_PREPARATION_REASONS[
                    scout.fishingPreparation.reason]
                or scout.phase ~= "outbound" or scout.kind ~= "search"
                or type(scout.search) ~= "table"
                or type(scout.search.request) ~= "table"
                or scout.search.request.category ~= "fish"
                or scout.search.startedHour ~= nil
                or scout.search.endReason ~= nil))
            or (scout.trapLine ~= nil and (saved.schema < 4 or not Expedition._copyTrapLine(scout.trapLine)
                or scout.kind ~= "search" or scout.site or scout.vehicle or not validPoint(scout.destination)
                or scout.trapLine.anchor.x ~= scout.destination.x or scout.trapLine.anchor.y ~= scout.destination.y
                or scout.destination.z ~= 0
                or (scout.trapLine.phase == "preparing" or scout.trapLine.phase == "outbound") and scout.phase ~= "outbound"
                or scout.trapLine.phase == "working" and scout.phase ~= "searching"
                or scout.trapLine.phase == "returning" and scout.phase ~= "inbound" and scout.phase ~= "awaiting_player"
                or scout.trapLine.phase == "delivered" and scout.phase ~= "awaiting_player"))
            or (scout.forage and (not SC.ForageExpedition or not SC.ForageExpedition.copy(scout.forage)
                or scout.kind ~= "search" or scout.site or scout.mapTarget or not validPoint(scout.destination)
                or not SC.GameplayUtil.sameSquare(scout.destination, scout.forage.site.anchor)))
            or ((scout.forage ~= nil) ~= (type(scout.search) == "table" and type(scout.search.request) == "table"
                and scout.search.request.category == "forage" or false))
            or ((scout.trapLine ~= nil) ~= (type(scout.search) == "table" and type(scout.search.request) == "table"
                and scout.search.request.category == "trap_line" or false))
            or (scout.departurePreparation ~= nil and (
                not Expedition._copyDeparturePreparation(scout.departurePreparation, saved.roster)
                or scout.phase ~= "outbound" or (scout.kind ~= "search" and scout.kind ~= "scout")
                or scout.kind == "search" and (type(scout.search) ~= "table"
                    or scout.search.startedHour ~= nil or scout.search.endReason ~= nil)))
            or ((saved.schema == 4 or saved.schema == 5
                    and scout.kind == "search") and (scout.kind ~= "search"
                or scout.phase == "observing"
                or not validSearch(scout.search)
                or (scout.phase ~= "outbound"
                    and scout.phase ~= "entering_site"
                    and scout.search.startedHour == nil
                    and not unstartedSearchReturn(scout))
                or ((scout.phase == "inbound"
                        or scout.phase == "awaiting_player")
                    and scout.search.endReason == nil)
                or scout.observation ~= nil))
            or (saved.schema == 5 and (scout.kind ~= "scout"
                    and scout.kind ~= "search"
                or (scout.travelMode ~= "road"
                    and scout.travelMode ~= "straight")
                or (scout.travelMode == "road" and (
                    not SC.ExpeditionRoute
                    or not SC.ExpeditionRoute.validDescriptor(scout.road)))
                or (scout.travelMode == "straight" and scout.road ~= nil)
                or (scout.kind == "scout" and (scout.search ~= nil
                    or scout.phase == "searching"))
                or (scout.road ~= nil and (scout.phase == "inbound"
                    or scout.phase == "awaiting_player")
                    and scout.road.phase ~= "inbound")
                or (scout.road ~= nil and (scout.phase == "outbound"
                    or scout.phase == "entering_site"
                    or scout.phase == "observing"
                    or scout.phase == "searching")
                    and scout.road.phase ~= "outbound")))
            or (saved.schema ~= 5 and scout.road ~= nil)
            or (scout.trailReturn ~= nil and (scout.trailReturn ~= true
                or saved.schema ~= 5 or scout.travelMode ~= "road"
                or (scout.phase ~= "inbound"
                    and scout.phase ~= "awaiting_player")
                or scout.road == nil))
            or not validPoint(scout.destination)
            or not validPoint(scout.returnPoint)
            or (saved.schema == 5 and scout.road ~= nil and (
                scout.road.goal.x ~= (scout.road.phase == "inbound"
                    and scout.returnPoint.x or scout.destination.x)
                or scout.road.goal.y ~= (scout.road.phase == "inbound"
                    and scout.returnPoint.y or scout.destination.y)))
            or (scout.travelMode ~= "straight" and scout.destination.z ~= scout.returnPoint.z)
            or (scout.travelBudget ~= nil
                and not validTravelBudget(scout.travelBudget,
                    travelBudgetPhase(scout)))
            or type(scout.legs) ~= "number" or scout.legs < 0
            or scout.legs > (scout.travelBudget and scout.travelBudget.limit
                or saved.schema == 5 and 256 or 96)
                or scout.legs ~= math.floor(scout.legs)
            or type(scout.trail) ~= "table" or #scout.trail < 1
            or #scout.trail > (saved.schema == 5 and 128 or 64)
            or (scout.observation ~= nil
                and not validObservation(scout.observation))
            or (scout.site ~= nil and not validSite(scout.site))
            or (scout.turnHomeAtHour ~= nil
                and not validWorldHour(scout.turnHomeAtHour))
            or (scout.departureHour ~= nil
                and not validWorldHour(scout.departureHour))
            or (scout.turnHomeAtHour ~= nil
                and scout.departureHour ~= nil
                and (scout.turnHomeAtHour <= scout.departureHour
                    or scout.turnHomeAtHour > scout.departureHour + 24))
            or (scout.arriveByHour ~= nil
                and (not validWorldHour(scout.arriveByHour)
                    or not validWorldHour(scout.departureHour)
                    or scout.arriveByHour <= scout.departureHour
                    or scout.arriveByHour > scout.departureHour + 24))
            or (scout.arriveByHour == nil and scout.departureHour ~= nil
                and scout.turnHomeAtHour == nil)
            or (scout.endReason ~= nil
                and (type(scout.endReason) ~= "string"
                    or #scout.endReason > 64))
            or (scout.returnRequested ~= nil
                and scout.returnRequested ~= true)
            or (scout.hordeDetours ~= nil
                and (type(scout.hordeDetours) ~= "number"
                    or scout.hordeDetours < 0 or scout.hordeDetours > 3
                    or scout.hordeDetours ~= math.floor(scout.hordeDetours)))
            or (scout.pause ~= nil and (saved.schema ~= 5
                or (scout.phase ~= "outbound" and scout.phase ~= "inbound")
                or not validPause(scout.pause)))
            or (scout.returnRouteHold ~= nil and (scout.returnRouteHold ~= true
                or scout.phase ~= "inbound" or scout.pause ~= nil))
            or (scout.pushUntilHour ~= nil
                and not validWorldHour(scout.pushUntilHour))
            or (scout.returnIndex ~= nil
                and (type(scout.returnIndex) ~= "number"
                    or scout.returnIndex < 0
                    or scout.returnIndex > #scout.trail
                    or scout.returnIndex ~= math.floor(scout.returnIndex))) then
            return false, "saved scout itinerary is invalid"
        end
        local trail = {}
        for index, point in ipairs(scout.trail) do
            if not validPoint(point)
                or (scout.travelMode ~= "straight" and point.z ~= scout.returnPoint.z) then
                return false, "saved scout itinerary is invalid"
            end
            trail[index] = copyPoint(point)
        end
        scout = {
            kind = (saved.schema == 4 or saved.schema == 5
                and scout.kind == "search") and "search" or "scout",
            travelMode = saved.schema == 5 and scout.travelMode
                or scout.travelMode or "straight",
            extended = saved.schema == 5,
            phase = scout.phase, destination = copyPoint(scout.destination),
            returnPoint = copyPoint(scout.returnPoint), legs = scout.legs,
            travelBudget = copyTravelBudget(scout.travelBudget),
            trail = trail, returnIndex = scout.returnIndex,
            observation = copyObservation(scout.observation),
            mapObservations = SC.ExpeditionNotes and SC.ExpeditionNotes.copyObservations(scout.mapObservations),
            search = copySearch(scout.search),
            trapLine = Expedition._copyTrapLine(scout.trapLine),
            forage = scout.forage and SC.ForageExpedition.copy(scout.forage) or nil,
            site = copySite(scout.site),
            forceEntry = SC.ForceEntry.copyTrip(scout.forceEntry),
            turnHomeAtHour = scout.turnHomeAtHour,
            arriveByHour = scout.arriveByHour,
            departureHour = scout.departureHour,
            fishingPreparation = copyFishingPreparation(scout.fishingPreparation),
            departurePreparation = Expedition._copyDeparturePreparation(scout.departurePreparation, saved.roster),
            endReason = scout.endReason,
            returnRequested = scout.returnRequested == true,
            road = scout.road and {
                version = 1, phase = scout.road.phase,
                fingerprint = scout.road.fingerprint,
                goal = copyPoint(scout.road.goal),
                avoidance = copyRoadAvoidance(scout.road.avoidance),
            } or nil,
            trailReturn = scout.trailReturn == true,
            hordeDetours = scout.hordeDetours or 0,
            pause = copyPause(scout.pause),
            returnRouteHold = scout.returnRouteHold,
            pushUntilHour = scout.pushUntilHour,
        }
    elseif scout ~= nil then
        return false, "saved expedition descriptor is invalid"
    end
    local roster, known, survivors = {}, {}, {}
    for index, id in ipairs(saved.roster) do
        if type(id) ~= "string" or #id < 1 or #id > 128 or known[id] then
            return false, "saved expedition roster is invalid"
        end
        known[id] = true
        local name = type(saved.rosterNames) == "table"
            and saved.rosterNames[id] or nil
        if name ~= nil and (type(name) ~= "string" or #name < 1
            or #name > 80) then
            return false, "saved expedition roster names are invalid"
        end
        roster[index] = { id = id, name = name or id }
    end
    if saved.rosterNames ~= nil then
        if type(saved.rosterNames) ~= "table" then
            return false, "saved expedition roster names are invalid"
        end
        for id in pairs(saved.rosterNames) do
            if not known[id] then
                return false, "saved expedition roster names are invalid"
            end
        end
    end
    if not known[saved.leaderId] then
        return false, "saved expedition leader is not in roster"
    end
    for _, id in ipairs(saved.survivors) do
        if type(id) ~= "string" or not known[id] or survivors[id] then
            return false, "saved expedition survivors are invalid"
        end
        survivors[id] = true
    end
    if saved.commandSerials ~= nil then
        if type(saved.commandSerials) ~= "table" then
            return false, "saved expedition order snapshot is invalid"
        end
        for id, serial in pairs(saved.commandSerials) do
            if not known[id] or type(serial) ~= "number" or serial < 0
                or serial > 10000000 or serial ~= math.floor(serial) then
                return false, "saved expedition order snapshot is invalid"
            end
        end
    end
    mission = {
        roster = roster, leader = nil, members = {}, survivors = survivors,
        doctrine = saved.doctrine,
        radioSession = saved.radioSession,
        radioSequence = saved.radioSequence,
        slotSqlId = saved.slotSqlId,
        scout = scout,
        homeBaseId = saved.homeBaseId,
        restockBaseDuty = saved.restockBaseDuty == true,
        returnCamp = Expedition._restoreReturnCamp(saved, scout),
        repeatPlan = Expedition.copyRepeatPlan(saved.repeatPlan, saved.radioSession),
        commandSerials = saved.commandSerials or {},
        integration = saved.integration and SC.ExpeditionIntegration.copy(
            saved.integration) or nil,
        lastProgressReport = copyProgressReport(saved.progressReport),
        restoring = true,
        technicalIssue = { reason = "expedition_restart_waiting_for_native_team" },
    }
    reusableSlotSqlId = saved.slotSqlId
    pendingDeliveries = copyDeliveryList(saved.deliveries)
    lastDebrief = Expedition._restoreDebrief(saved.debrief)
    if saved.slotSqlId and SC.ViewSession.slotSqlId() == nil then
        SC.ViewSession.rememberSlotSqlId(saved.slotSqlId)
    end
    for _, record in ipairs(roster) do
        if record.id == saved.leaderId then mission.leader = record break end
    end
    if scout and scout.departurePreparation then
        Expedition._installDeparturePreparation(mission, scout.departurePreparation)
    end
    return true
end

function Expedition._restoreReturnCamp(saved, scout)
    if not scout then return nil end
    if saved.returnCamp ~= nil then
        return Expedition._copyReturnCamp(saved.returnCamp, saved.homeBaseId)
    end
    local camp = Expedition.plannedReturnCamp()
    if not camp or camp.id ~= saved.homeBaseId then return nil end
    local point = scout.returnPoint
    if SC.GameplayUtil.sameSquare(point, camp.core)
        or SC.BaseLife.isInside(point) or SC.BaseLife.isInside(point, "parking") then
        return camp
    end
end

function Expedition.current() return mission end
function Expedition.lastOutcome() return lastOutcome end
function Expedition.lastDebrief(omitNotesReceipt)
    if missingTrapLineDebrief(lastDebrief) then return nil end
    local copy = copyDebrief(lastDebrief, omitNotesReceipt)
    if copy and copy.integration then
        for _, record in ipairs(pendingDeliveries) do
            if record.tripId == copy.integration.tripId then
                copy.integration = SC.ExpeditionIntegration.copy(record)
                copy.returnedIds = {}
                for _, row in ipairs(record.items) do
                    if row.returned then
                        copy.returnedIds[#copy.returnedIds + 1] = row.id
                    end
                end
                break
            end
        end
    end
    return copy
end

local deliveryPruneAt = 0
function Expedition.pendingDeliveryReports()
    -- The planner polls this; settle at most every five seconds so a record
    -- that can no longer finish leaves the list without waiting for a save.
    local now = SC.GameplayUtil.nowMs()
    if now < deliveryPruneAt - 5000 or now >= deliveryPruneAt then
        deliveryPruneAt = now + 5000
        pruneCompletedDeliveries()
    end
    local reports = {}
    for _, record in ipairs(pendingDeliveries) do
        reports[#reports + 1] = {
            tripId = record.tripId,
            summary = SC.ExpeditionIntegration.summary(record),
        }
    end
    return reports
end

local function homecomingRecord()
    if mission == nil or mission.scout == nil
        or (mission.scout.search == nil and mission.scout.wood == nil and mission.scout.fuel == nil
            and not (mission.scout.kind == "scout" and mission.returnCamp))
        or mission.scout.phase ~= "awaiting_player"
        or (mission.scout.kind == "home" and mission.scout.home.recalling)
        or mission.integration ~= nil
        or not SC.ExpeditionIntegration then return end
    mission.integration = SC.ExpeditionIntegration.create(mission)
    if mission.integration then
        SC.ExpeditionIntegration.refresh(mission.integration)
    end
end

function Expedition.integrationFor(actor, includeRecovery)
    if not actor or not SC.ExpeditionIntegration then return nil end
    if mission and mission.members[actor] then
        local scout = mission.scout
        if mission.homeRelease or mission.returnCamp or scout and (scout.kind == "home" or scout.trapLine
            or scout.wood and scout.phase == "awaiting_player") then return nil end
        local record = mission.integration
        return record and SC.ExpeditionIntegration.wants(record, actor, includeRecovery)
            and record or nil
    end
    for _, record in ipairs(pendingDeliveries) do
        if SC.ExpeditionIntegration.wants(record, actor, includeRecovery) then return record end
    end
    return nil
end

function Expedition.updateIntegration(actor, player, runtime)
    local record = Expedition.integrationFor(actor, true)
    if not record then return false, "delivery_not_ready" end
    local handled, reason, extra = SC.ExpeditionIntegration.update(record, actor)
    if reason == "wood_delivery_rest" and SC.Downtime then
        return SC.Downtime.update(actor, player, runtime, "rest_floor", nil, extra)
    end
    if SC.WorkVoice and type(SC.WorkVoice.deliveryResult) == "function" then
        pcall(SC.WorkVoice.deliveryResult, actor, record, handled, reason)
    end
    return handled, reason, extra
end

function Expedition.cancelTrapLineDelivery(actor, reason)
    if not actor or not SC.TrapLineWork then return true end
    local id = SC.GameplayUtil.idOf(actor)
    for _, delivery in ipairs(pendingDeliveries) do
        if delivery.kind == "trap_line" and delivery.trapLineLeaderId == id
            and delivery.trapLine.phase ~= "delivered" then
            return SC.TrapLineWork.cancel(actor, reason)
        end
    end
    return true
end

function Expedition.trapLineMarkerLive(lineId)
    if type(lineId) ~= "string" or lineId == "" then return false end
    local persistence = SC.Persistence
    if persistence and persistence.restoreStatus and persistence.restoreStatus() ~= true then return true end
    local line = mission and mission.scout and mission.scout.trapLine
    if line and line.id == lineId and line.phase ~= "delivered" then return true end
    for _, delivery in ipairs(pendingDeliveries) do
        if delivery.kind == "trap_line" and delivery.trapLine.id == lineId
            and delivery.trapLine.phase ~= "delivered" then return true end
    end
    return false
end

function Expedition.receiptPending(item)
    if not item then return false end
    local data=SC.GameplayUtil.modData(item)
    if data and data.LF_ExpeditionFuel and Expedition.fuelMarkerLive(data.LF_ExpeditionFuel) then return true end
    if SC.TrapLineWork and SC.TrapLineWork.reserved and SC.TrapLineWork.reserved(item) then return true end
    local id = SC.GameplayUtil.itemStableId(item, false)
    if not id then return false end
    if mission and mission.scout and (mission.scout.search or mission.scout.wood) then
        for _, receipt in ipairs((mission.scout.search or mission.scout.wood).acquisitions) do
            if receipt.id == id then
                if not mission.integration then return true end
                for _, row in ipairs(mission.integration.items) do
                    if row.id == id then return row.stored ~= true and row.released ~= true end
                end
            end
        end
    end
    for _, record in ipairs(pendingDeliveries) do
        for _, row in ipairs(record.items) do
            if row.id == id then return row.stored ~= true and row.released ~= true end
        end
    end
    return false
end

-- Wood cargo and axe markers persist on native items, but the obligation
-- behind them lives in this mission or a queued delivery record. A marker
-- whose trip and loan are both gone protects nothing. Until the save has been
-- restored, every marker is treated as live.
function Expedition.woodMarkerLive(cargo, tool)
    local persistence = SC.Persistence
    if type(persistence) == "table" and type(persistence.restoreStatus) == "function"
        and persistence.restoreStatus() ~= true then return true end
    local function lends(wood)
        local loans = type(wood) == "table" and type(wood.loans) == "table" and wood.loans
        local loan = loans and loans[tool.memberId]
        return type(loan) == "table" and loan.itemId == tool.id
    end
    local function holds(record)
        for _, row in ipairs(record and record.items or {}) do
            if row.id == cargo.id then return not row.stored and not row.released end
        end
        return false
    end
    if mission then
        if cargo and cargo.tripId == mission.radioSession
            and (mission.integration == nil or holds(mission.integration)) then
            return true
        end
        if tool and (mission.scout and lends(mission.scout.wood)
            or mission.integration and lends(mission.integration.woodWork)) then return true end
    end
    for _, record in ipairs(pendingDeliveries) do
        if cargo and record.tripId == cargo.tripId and holds(record) then return true end
        if tool and lends(record.woodWork) then return true end
    end
    return false
end

-- Runtime calls this before disposing native actors. Keep the mission's stable
-- descriptor available to the save owner until world teardown commits.
function Expedition.prepareReset()
    if SC.TrapLineWork and SC.Registry then
        for _, delivery in ipairs(pendingDeliveries) do
            if delivery.kind == "trap_line" and delivery.trapLine.phase ~= "delivered" then
                local member = SC.Registry.byId(delivery.trapLineLeaderId)
                if member and member.actor then
                    local stopped, reason = SC.TrapLineWork.cancel(member.actor, "expedition_world_exit")
                    if stopped ~= true then return false, reason or "trap_line_action_settling" end
                end
            end
        end
    end
    if mission and mission.campRelease then
        local ready, reason = Expedition._settleCampRelease()
        if reason == "remote_arrival_all_dead" then return Expedition.pulse() end
        if not ready then return false, reason end
    end
    if mission and mission.scout and mission.scout.fuel then
        local okay,why=SC.ExpeditionFuel.stop(mission,"expedition_world_exit")
        if not okay then return false,why end
    end
    if mission == nil then return true end
    if mission.suspended then return true end
    cancelFishingPreparation()
    local forageStopped, forageReason = Expedition._stopForageWork(mission, "expedition_world_exit")
    if forageStopped ~= true then return false, forageReason or "forage_action_settling" end
    local trapStopped, trapReason = Expedition._stopTrapLineWork(mission, "expedition_world_exit")
    if trapStopped ~= true then return false, trapReason or "trap_line_action_settling" end
    local prepared, preparationReason = Expedition._cancelDeparturePreparation(mission, "expedition_world_exit", true)
    if prepared ~= true then return false, preparationReason or "departure_preparation_settling" end
    if mission.scout and mission.scout.wood and SC.ExpeditionWood then
        local stopped, reason = SC.ExpeditionWood.stop(mission.scout.wood, "expedition_world_exit")
        if stopped ~= true then return false, reason or "wood_work_settling" end
    end
    if mission.scout and mission.scout.vehicle and mission.leader
        and mission.leader.actor then
        local stopped, reason = SC.Driving.release(mission.leader.actor,
            "expedition_world_exit")
        if stopped ~= true then return false, reason or "drive_stop_pending" end
        local settled, settleReason = SC.Vehicle.prepareDriverKeyReset()
        if settled ~= true then
            return false, settleReason or "driver_key_recovery_pending"
        end
    end
    if SCSplitScreenProbe == nil then
        return false, "expedition_view_owner_unavailable"
    end
    local slot = getSpecificPlayer(1)
    if slot == nil and SCSplitScreenProbe ~= nil
        and ((mission.leader and mission.leader.actor
                and SCSplitScreenProbe.isLeader(mission.leader.actor) == true)
            or (mission.bootstrapActor ~= nil
                and SCSplitScreenProbe.isLeader(mission.bootstrapActor) == true)) then
        return false, "expedition_view_join_pending"
    end
    if slot ~= nil then
        if not mission.restoring and slot ~= mission.leader.actor then
            return false, "expedition_view_owner_mismatch"
        end
        if type(destroyPlayerData) ~= "function" then
            return false, "expedition_ui_teardown_unavailable"
        end
        if not mission.uiDetached then
            local uiOk, uiError = pcall(destroyPlayerData, slot)
            if not uiOk then return false, tostring(uiError) end
            mission.uiDetached = true
        end
        local released, value = pcall(SCSplitScreenProbe.releaseForWorldExit)
        if not released or value ~= true then
            return false, tostring(value)
        end
        if SC.ViewSession.owner() == "expedition" then
            SC.ViewSession.released("expedition",
                mission.slotSqlId or reusableSlotSqlId, true)
        end
    end
    if mission.scout and mission.scout.kind=="home" then SC.HomeTrip.cancelRadio(mission) end
    mission.pendingRadio = nil
    mission.radioAuthorization = nil
    if mission.radioTextHooked then
        Events.OnDeviceText.Remove(radioTextReceived)
        mission.radioTextHooked = false
    end
    if SC.ExpeditionCar and SC.ExpeditionCar.releaseCampSave then
        SC.ExpeditionCar.releaseCampSave(mission)
    end
    mission.suspended = true
    return true
end

function Expedition.reset()
    if mission ~= nil and not mission.suspended then
        return false, "expedition_view_still_owned"
    end
    mission = nil
    Expedition._woodAreaPlans=setmetatable({}, {__mode="k"})
    if SC.HomeTrip and SC.HomeTrip.reset then SC.HomeTrip.reset() end
    lastOutcome = nil
    lastDebrief = nil
    pendingDeliveries = {}
    if SC.ExpeditionIntegration and SC.ExpeditionIntegration.reset then
        SC.ExpeditionIntegration.reset()
    end
    reusableSlotSqlId = nil
    holdColdHandoffForTest = false
    if SC.ExpeditionForests then SC.ExpeditionForests.reset() end
    return true
end

-- Disposable crash probe: keep the cold loader in slot 1 long enough to save
-- its native row, then terminate the cloned client before the normal handoff.
function Expedition.holdColdHandoffForTest(hold)
    holdColdHandoffForTest = hold == true
end

-- Read-only boundary for a future native restart loader. Only the exact
-- surviving leader of a paused expedition may request its saved area; this
-- does not create a player, move an actor, or consume the pending snapshot.
function Expedition.restartBootstrapCandidate()
    if mission == nil or mission.restoring ~= true
        or mission.leader == nil or alive(mission.leader)
        or mission.survivors[mission.leader.id] ~= true
        or SC.Persistence == nil
        or type(SC.Persistence.pendingBootstrap) ~= "function" then
        return nil
    end
    local candidate = SC.Persistence.pendingBootstrap(mission.leader.id)
    if candidate ~= nil then candidate.slotSqlId = mission.slotSqlId end
    return candidate
end

function Expedition.isMember(actor)
    return mission ~= nil and mission.members[actor] == true
end

function Expedition.isFollower(actor)
    return Expedition.isMember(actor) and mission.leader.actor ~= actor
end

local missionRecordForActor

function Expedition.supportTargetFor(actor)
    local support = mission and mission.support
    if not support or not Expedition.isMember(actor)
        or SC.GameplayUtil.nowMs() >= support.untilAt then return nil end
    local member = missionRecordForActor(actor)
    if not member or support.responders[member.id] ~= true then return nil end
    local caller = support.actor
    if not caller or SC.GameplayUtil.isDead(caller)
        or not SC.GameplayUtil.sameFloor(actor, caller)
        or SC.GameplayUtil.distance(actor, caller) > 16 then return nil end
    local x, y, z = SC.GameplayUtil.position(caller)
    if x == nil then return nil end
    return { x = math.floor(x), y = math.floor(y), z = math.floor(z) }
end

function Expedition.supportActiveFor(actor)
    local support = mission and mission.support
    if not support or not Expedition.isMember(actor)
        or SC.GameplayUtil.nowMs() >= support.untilAt then return false end
    local record = missionRecordForActor(actor)
    return actor == support.actor or record and support.responders[record.id] == true or false
end

local function missionRecord(id)
    if mission == nil or type(id) ~= "string" then return nil end
    for _, record in ipairs(mission.roster) do
        if record.id == id then return record end
    end
    return nil
end

missionRecordForActor = function(actor)
    if mission == nil then return nil end
    for _, record in ipairs(mission.roster) do
        if record.actor == actor then return record end
    end
    return nil
end

function Expedition.isMemberId(id)
    return missionRecord(id) ~= nil
end

function Expedition.memberName(id)
    local record = missionRecord(id)
    return record and record.name or nil
end

function Expedition.playerCanObserve(actor, viewer)
    if not Expedition.isMember(actor) or viewer == nil
        or type(getSpecificPlayer) ~= "function"
        or getSpecificPlayer(0) ~= viewer then return false end
    local px, py, pz = SC.GameplayUtil.position(viewer)
    local x, y, z = SC.GameplayUtil.position(actor)
    if px == nil or x == nil or math.floor(pz or -1) ~= math.floor(z or -2)
        or (px - x)^2 + (py - y)^2 > 20 * 20 then return false end
    return SC.GameplayUtil.canSee(viewer, actor) == true
end

function Expedition.nearbyCancellation(player, actor)
    local scout = mission and mission.scout
    if not scout or scout.kind == "home" or mission.terminal or mission.restoring
        or mission.suspended or mission.technicalIssue or not Expedition.isMember(actor)
        or not alive(missionRecordForActor(actor)) then
        return nil, "expedition_cancel_unavailable"
    end
    local wood, fuel, packing = scout.wood, scout.fuel, scout.departurePreparation
    if travelBudgetPhase(scout) == "inbound" or scout.returnRequested
        or packing and packing.returnReason
        or scout.trapLine and scout.trapLine.pendingReturn
        or wood and (wood.pendingReturnReason or wood.pendingCarReturnReason)
        or fuel and fuel.cleanupRequested then
        return nil, "expedition_already_returning"
    end
    local util = SC.GameplayUtil
    if not Expedition.playerCanObserve(actor, player) or util.isDead(player)
        or util.distance(player, actor) > 2
        or util.directInteractionAccess(player, util.squareOf(actor)) ~= true then
        return nil, "expedition_out_of_reach"
    end
    return mission.radioSession
end

function Expedition._requestReturn(reason)
    local scout = mission.scout
    local car = scout.vehicle
    if car and car.state ~= "abandoned" then
        local accepted, why = SC.ExpeditionCar.requestReturn(mission, SC.GameplayUtil.nowMs(), reason)
        if accepted then
            cancelFishingPreparation()
            scout.fishingPreparation = nil
        end
        return accepted, why
    end
    return startReturnFromSite(scout, reason)
end

function Expedition.cancelNearby(player, actor, tripId)
    local currentId, issue = Expedition.nearbyCancellation(player, actor)
    if not currentId then return false, issue end
    if currentId ~= tripId then return false, "expedition_cancel_unavailable" end
    local accepted, why = Expedition._requestReturn("called_off_nearby")
    local scout = mission.scout
    local packing, wood = scout.departurePreparation, scout.wood
    if accepted or packing and packing.returnReason == "called_off_nearby"
        or scout.trapLine and scout.trapLine.pendingReturn == "called_off_nearby"
        or wood and (wood.pendingReturnReason == "called_off_nearby"
            or wood.pendingCarReturnReason == "called_off_nearby") then
        return true, "expedition_cancel_requested"
    end
    return false, why
end

-- Normal UI receives only known plans and locally visible member facts. A
-- hidden death or return phase is not a player observation.
function Expedition.describeForPlayer(viewer)
    if mission == nil then return nil end
    local leader = mission.leader and missionRecord(mission.leader.id)
    local itinerary = mission.scout
    local members = {}
    local leaderVisible, visibleMembers = false, 0
    for _, record in ipairs(mission.roster) do
        local visible = record.actor ~= nil
            and Expedition.playerCanObserve(record.actor, viewer) or false
        if visible then visibleMembers = visibleMembers + 1 end
        if leader and record.id == leader.id then leaderVisible = visible end
        members[#members + 1] = {
            id = record.id, name = record.name or record.id,
            visible = visible,
        }
    end
    local delivery = visibleMembers > 0 and mission.integration and SC.ExpeditionIntegration
        and SC.ExpeditionIntegration.summary(mission.integration) or nil
    local progress, woodProgress
    local resource = itinerary and not itinerary.trapLine and (itinerary.search or itinerary.wood)
    if resource then
        local observed = 0
        for _, receipt in ipairs(resource.acquisitions) do
            for _, row in ipairs(members) do
                if row.id == receipt.memberId and row.visible then
                    observed = observed + 1
                    break
                end
            end
        end
        if visibleMembers > 0 then
            progress = { collected = observed,
                requested = resource.request.quantity or 256,
                partial = visibleMembers < #members,
                source = "visible" }
        elseif mission.lastProgressReport then
            local report = mission.lastProgressReport
            progress = { collected = report.collected,
                requested = report.requested, phase = report.phase,
                at = report.at, source = "radio" }
        end
        if itinerary.wood and progress then
            local carried, stored = 0, 0
            if progress.source == "visible" then
                if delivery and delivery.carried ~= nil then
                    carried = delivery.carried
                else
                    local visibleIds = {}
                    for _, row in ipairs(members) do if row.visible then visibleIds[row.id] = true end end
                    carried = SC.ExpeditionWood.cargoCounts(resource, mission.roster, visibleIds).carried
                end
                stored = delivery and delivery.stored or 0
            else
                carried, stored = mission.lastProgressReport.carried, mission.lastProgressReport.stored
            end
            woodProgress = { collected = progress.collected,
                carried = carried, stored = stored, requested = progress.requested,
                mode = resource.request.mode, phase = leaderVisible and itinerary.phase or progress.phase,
                reason = leaderVisible and resource.endReason or nil,
                partial = progress.partial or itinerary.vehicle ~= nil and mission.integration == nil,
                source = progress.source, at = progress.at }
            progress = nil
        end
    end
    local handoff = itinerary and itinerary.phase == "awaiting_player" and mission.returnHandoff
    -- The primary player can see an active return in the expedition viewport.
    if handoff and not leaderVisible and (type(getSpecificPlayer) ~= "function"
        or viewer == nil or getSpecificPlayer(0) ~= viewer
        or getSpecificPlayer(1) ~= mission.leader.actor or SC.ViewSession.owner() ~= "expedition") then
        handoff = nil
    end
    local line = itinerary and itinerary.trapLine
    local trapVisible = line and (leaderVisible
        or leader and leader.actor and viewer ~= nil and type(getSpecificPlayer) == "function"
            and getSpecificPlayer(0) == viewer and getSpecificPlayer(1) == leader.actor
            and SC.ViewSession.owner() == "expedition")
    local boarding
    if visibleMembers > 0 and SC.ExpeditionCar and SC.ExpeditionCar.boardingSummary then
        local visible = {}
        for _, row in ipairs(members) do if row.visible then visible[row.id] = true end end
        boarding = SC.ExpeditionCar.boardingSummary(mission, visible)
        if boarding then boarding.partial = visibleMembers < #members end
    end
    return {
        leaderName = leader and leader.name or "?",
        leaderVisible = leaderVisible,
        visibleMembers = visibleMembers,
        observedPhase = leaderVisible and itinerary and itinerary.phase or nil,
        returnHandoff = handoff or nil,
        boarding = boarding,
        preparation = leaderVisible and itinerary
            and (itinerary.fishingPreparation and itinerary.fishingPreparation.reason
                or itinerary.wood and itinerary.wood.preparation and itinerary.wood.preparationReason) or nil,
        preparationMemberId = leaderVisible and itinerary
            and itinerary.fishingPreparation and leader.id or nil,
        departurePreparation = leaderVisible and Expedition._departurePreparationSummary(mission) or nil,
        kind = itinerary and (itinerary.forage and "forage" or itinerary.kind) or nil,
        trapLineStatus = trapVisible and {
            mode = line.mode, phase = line.phase, sites = #line.sites,
            reason = mission.trapLineStatus,
        } or line and mission.lastProgressReport and mission.lastProgressReport.kind == "trap_line"
            and copyProgressReport(mission.lastProgressReport) or nil,
        fuelProgress = leaderVisible and itinerary and itinerary.fuel and SC.ExpeditionFuel.progress(mission)
            or mission.lastProgressReport and mission.lastProgressReport.kind=="fuel" and copyProgressReport(mission.lastProgressReport) or nil,
        forageStatus = leaderVisible and itinerary and itinerary.forage and {
            focus = itinerary.forage.focus, discarded = itinerary.forage.discarded,
            site = itinerary.forage.site.label,
        } or mission.lastProgressReport and mission.lastProgressReport.kind == "forage"
            and copyProgressReport(mission.lastProgressReport) or nil,
        plannedSite = itinerary and (itinerary.forage and itinerary.forage.site.label or itinerary.trapLine and ("Trap line " .. itinerary.destination.x .. ", " .. itinerary.destination.y)
            or itinerary.mapTarget and itinerary.mapTarget.label or itinerary.site
            and itinerary.site.label or itinerary.search
            and itinerary.search.request.category == "fish"
            and ("Fishing bank " .. itinerary.destination.x .. ", "
                .. itinerary.destination.y) or itinerary.wood
                and itinerary.wood.sites[itinerary.wood.siteIndex].label or itinerary.fuel
                and itinerary.fuel.sites[itinerary.fuel.siteIndex].label) or nil,
        turnHomeAtHour = itinerary and itinerary.turnHomeAtHour or nil,
        vehicleState = itinerary and itinerary.vehicle
            and itinerary.vehicle.state or nil,
        vehicleIssue = itinerary and itinerary.vehicle
            and (itinerary.vehicle.blocker or itinerary.vehicle.lastFailure
                and itinerary.vehicle.lastFailure.reason) or mission.vehicleRestoreIssue,
        vehicleRecoveryRemainingSeconds = leaderVisible and itinerary and itinerary.vehicle
            and itinerary.vehicle.recovery
            and math.ceil(itinerary.vehicle.recovery.remainingMs / 1000) or nil,
        members = members,
        supplyProgress = progress,
        woodProgress = woodProgress,
        delivery = delivery,
        helpRequest = viewer ~= nil
            and type(getSpecificPlayer) == "function"
            and getSpecificPlayer(0) == viewer
            and itinerary and itinerary.pause
            and itinerary.pause.reported and {
                mode = itinerary.pause.mode == "sheltered"
                    and not itinerary.pause.shelterReported
                    and "seeking_shelter" or itinerary.pause.mode,
                reason = itinerary.pause.reason,
                shelter = itinerary.pause.shelterReported == true,
                x = itinerary.pause.shelterReported
                    and itinerary.pause.shelterTarget.x
                    or itinerary.pause.hazard.x,
                y = itinerary.pause.shelterReported
                    and itinerary.pause.shelterTarget.y
                    or itinerary.pause.hazard.y,
            } or nil,
    }
end

-- The selected combat style is a trip-local view. It never rewrites the
-- companion's saved doctrine and therefore needs no post-return command.
function Expedition.effectiveDoctrineFor(actor, saved)
    if not Expedition.isMember(actor) or mission.doctrine == nil
        or type(saved) ~= "table" then return saved end
    local effective = {}
    for key, value in pairs(saved) do effective[key] = value end
    effective.combatDoctrine = mission.doctrine
    effective.combatMode = mission.doctrine == "stealth" and "passive"
        or mission.doctrine == "weapons_free" and "aggressive"
        or "defensive"
    effective.expeditionTravelCombat = Expedition.roadCombatFor
        and Expedition.roadCombatFor(actor) or nil
    return effective
end

-- A temporary formation policy, not a saved Follow order. Travelling members
-- stay close even if their ordinary squad distance is eight tiles. Once the
-- leader is searching inside a building, give the team room around containers
-- and doorways. The next outbound/inbound leg automatically tightens it again.
function Expedition.followDistanceFor(actor)
    if not Expedition.isFollower(actor) then return nil end
    local itinerary = mission.scout
    if itinerary and itinerary.kind == "home" and itinerary.phase == "awaiting_player" then return 1 end
    if itinerary and itinerary.phase == "searching" then
        local square = mission.leader.actor:getCurrentSquare()
        if square and square:getRoom() ~= nil then return 5 end
    end
    return 2
end

-- Shared Positioning owns follower movement. The road route supplies only the
-- current street geometry so its open formation can stay within the road.
function Expedition.roadFormationFor(actor)
    if not Expedition.isFollower(actor) or mission.scout == nil then return nil end
    local scout = mission.scout
    if scout.phase ~= "outbound" and scout.phase ~= "inbound" then return nil end
    local route = scout.roadRoute
    if route == nil or SC.ExpeditionRoute == nil then return nil end
    local first = route.points[route.index - 1]
    local last = route.points[route.index]
    if (first and first.junction == true
        and distanceToPoint(mission.leader.actor,
            { x = first.x, y = first.y, z = 0 }) <= 6)
        or (last and last.junction == true
            and distanceToPoint(mission.leader.actor,
                { x = last.x, y = last.y, z = 0 }) <= 6) then
        return { column = true }
    end
    return SC.ExpeditionRoute.formationSegment
        and SC.ExpeditionRoute.formationSegment(
            route, mission.leader.actor) or nil
end

-- Aggressive combat remains defensive while the leader is travelling: it may
-- fight threats close to the squad, but should not chase one across a verge
-- and strand the entire mission away from the mapped road.
function Expedition.roadCombatFor(actor)
    if not Expedition.isMember(actor)
        or mission.scout == nil then return nil end
    local scout = mission.scout
    if (scout.phase ~= "outbound" and scout.phase ~= "inbound")
        or scout.travelMode ~= "road" then return nil end
    local route = scout.roadRoute
    -- A failed road plan can return along verified outbound trail legs. Keep
    -- the same close-defense leash there: losing the graph must not restore
    -- weapons-free pursuit away from the squad's return direction.
    local policy = { radius = 2.5 }
    if route then
        local first, last = route.points[route.index - 1],
            route.points[route.index]
        if first and last and (last.width or 0) >= 6 then
            policy.first, policy.last, policy.width = first, last, last.width
        end
    end
    return policy
end

function Expedition.radioCommandAuthorized(actor, command, payload, player)
    local auth = mission and mission.radioAuthorization
    return auth ~= nil and auth.actor == actor
        and auth.command == command and auth.payload == payload
        and auth.player == player and mission.leader.actor == actor
end

local function applyBlockDecision(payload)
    local scout = mission.scout
    local pause = scout and scout.pause
    if pause == nil then return false, "no_blocked_route_request" end
    local leader = mission.leader.actor
    if payload == "hold_position" then
        pause.playerHold = true
        if scout.phase == "inbound" and (pause.mode == "seeking_shelter"
            or pause.mode == "sheltered") then
            -- The homeward squad holds after reaching cover, rather than
            -- obeying a radio hold on the exposed blocked road.
            return true, pause.mode
        end
        if mission.routeWaypoint ~= nil then
            Expedition.clearRouteWaypoint(leader)
        end
        pause.mode = "holding"
        pause.shelterSurvey = nil
        return true, "holding_position"
    end
    if pause.reason == "return_route_stuck" then
        -- No hazard to route around: either answer means "try again".
        retryInboundRoute(scout, SC.GameplayUtil.nowMs(),
            "radio_" .. tostring(payload), true)
        return true, "returning"
    end
    if payload == "return" then
        if scout.phase == "outbound" then
            local hazard = copyRoadAvoidance(pause.hazard)
            scout.pause = nil
            scout.roadAvoidance = hazard
            startReturnFromSite(scout, "radio_return")
            return true, "returning"
        end
        if Expedition._isWalkingRoadPause(scout, pause) then
            return Expedition._resumeBlockedReturn(scout, pause, SC.GameplayUtil.nowMs())
        end
        local route, reason = SC.ExpeditionRoute.plan(
            leader, scout.returnPoint, true, pause.hazard)
        if route == nil then return false, reason or "no_safe_return" end
        local ready, entryReason = SC.ExpeditionRoute.verifyEntry(route, leader)
        if not ready then return false, entryReason or "no_safe_return" end
        if mission.routeWaypoint ~= nil then
            Expedition.clearRouteWaypoint(leader)
        end
        scout.pause = nil
        scout.roadRoute = route
        scout.trailReturn = nil
        scout.road = SC.ExpeditionRoute.descriptor(route, "inbound")
        scout.replans = 0
        scout.lastStalledTarget = nil
        return true, "returning"
    end
    if payload == "push_on" then
        if mission.routeWaypoint ~= nil then
            Expedition.clearRouteWaypoint(leader)
        end
        local worldHour = scoutWorldHour()
        if worldHour == nil then return false, "expedition_clock_unavailable" end
        scout.pause = nil
        scout.pushUntilHour = worldHour + 0.25
        scout.roadAvoidance = nil
        if scout.road then scout.road.avoidance = nil end
        if scout.roadRoute then scout.roadRoute.avoidance = nil end
        scout.lastStalledTarget = nil
        scout.firstPlanFailureAt = nil
        scout.replans = 0
        return true, "pushing_on"
    end
    return false, "unsupported_radio_order"
end

function Expedition.applyHomeRadioPush(request,player)
    if not mission or not mission.scout or mission.scout.kind~="home"
        or not Expedition.radioCommandAuthorized(mission.leader.actor,"home_radio",request,player) then
        return false,"home_radio_stale"
    end
    return applyBlockDecision("push_on")
end

local function radioSpeech(suffix, fallback, ...)
    local key = "UI_SC_Expedition_Radio" .. suffix
    local text = type(getText) == "function" and getText(key, ...) or nil
    return text and text ~= key and text or fallback
end

local function radioCaption(speaker, detail)
    local prefix = "RADIO " .. string.char(183) .. " "
    return radioSpeech("Caption", prefix .. speaker .. ': "' .. detail .. '"', speaker, detail)
end

local expeditionRadioRequests = {
    status = { "StatusRequest", "how's it looking out there?" },
    ["return"] = { "RecallRequest", "Bring everyone back to camp." },
    hold_position = { "HoldRequest", "Hold where you are." },
    push_on = { "TryRouteRequest", "Try another way through. Take it slow." },
    walk = { "WalkRequest", "You can walk. Keep your eyes open." },
    sneak = { "SneakRequest", "Keep low and move quiet." },
}
local homeRadioRequests = {
    status = { "HomeStatusRequest", "How far are you from camp?" },
    hold = expeditionRadioRequests.hold_position,
    come_back = { "HomeRecallRequest", "Turn around and come back to me." },
    push_on = { "HomeResumeRequest", "All right, keep heading home." },
}
local scoutRadioReports = {
    outbound = { "ScoutOutbound", "Still on our way. We haven't reached the site yet." },
    driving_out = { "ScoutDriving", "We're still driving. We haven't reached the site yet." },
    observing = { "ScoutObserving", "We're here. Taking a look around." },
    inbound = { "ScoutInbound", "We're on our way back to camp." },
    awaiting_player = { "ScoutWaiting", "We're holding here for you." },
}

-- Home queues outside rendering, but the command and its acknowledgement both
-- use the existing native OnDeviceText receipt. Portable return replies are
-- verified explicitly; a successful outbound send is never an acknowledgement.
function Expedition.exchangeHomeRadio(request)
    local active=mission
    if not active or not active.scout or active.scout.kind~="home" then return false,"home_radio_stale" end
    if active.pendingRadio or active.pendingReport then return false,"home_radio_busy" end
    local okay,proof=SC.HomeTrip.beginRadioRequest(active,request)
    if not okay then return false,proof end
    if not active.radioTextHooked or not alive(active.leader) then return false,"home_radio_unavailable" end
    active.radioSequence=active.radioSequence+1
    local sequence=active.radioSequence
    local pair=proof.pair
    local guid="LF-EXP-"..active.radioSession
    local line = homeRadioRequests[proof.verb]
    local text = radioSpeech(line[1], line[2])
    local pending={leader=proof.leader,receiver=pair.receiver,guid=guid,codes="HOME-CMD-"..sequence,text=text}
    if not SC.HomeTrip.ownRadioField(active,request,"pendingRadio",pending) then return false,"home_radio_stale" end
    local sent=pcall(SCSplitScreenProbe.sendTestRadioWithLeaderText,
        math.floor(proof.player:getX()),math.floor(proof.player:getY()),pair.channel,
        text,guid,pending.codes,.8,.9,1,pair.range,false)
    local valid,reason=SC.HomeTrip.radioRequestCurrent(active,request)
    if not sent or not pending.received or mission~=active or not valid then
        SC.HomeTrip.clearRadioField(active,request,"pendingRadio")
        return false,not valid and reason or "home_radio_no_ack"
    end
    local reply = radioSpeech("Copy", "Copy that. I hear you.")
    local acknowledgement={leader=proof.leader,receiver=pair.source,guid=guid,
        codes="HOME-ACK-"..sequence,text=reply}
    if not SC.HomeTrip.ownRadioField(active,request,"pendingReport",acknowledgement) then return false,"home_radio_stale" end
    local replied=pcall(SCSplitScreenProbe.sendTestRadioWithLeaderText,
        math.floor(proof.leader:getX()),math.floor(proof.leader:getY()),pair.channel,
        reply,guid,acknowledgement.codes,.95,.7,.35,pair.returnRange,false)
    SC.HomeTrip.clearRadioField(active,request,"pendingReport")
    valid,reason=SC.HomeTrip.radioRequestCurrent(active,request)
    if not replied or not acknowledgement.received or mission~=active or not valid then
        SC.HomeTrip.clearRadioField(active,request,"pendingRadio")
        return false,not valid and reason or "home_radio_no_ack"
    end
    local authorization={actor=proof.leader,command="home_radio",payload=request,player=proof.player}
    if not SC.HomeTrip.ownRadioField(active,request,"radioAuthorization",authorization) then return false,"home_radio_stale" end
    local called,accepted,issue=pcall(SC.HomeTrip.applyRadioRequest,active,request,proof.player)
    SC.HomeTrip.clearRadioField(active,request,"radioAuthorization")
    SC.HomeTrip.clearRadioField(active,request,"pendingRadio")
    if not called then return false,"home_radio_unavailable" end
    return accepted==true,issue
end

-- Private vertical slice: send one real native radio message, accept only its
-- exact receiver-side text event, then use the existing Commands owner.
function Expedition.sendRadioOrder(player, command, payload, endpoint, expectedItem, onReport)
    if mission == nil or mission.terminal then return false, "no_active_expedition" end
    local active = mission
    if mission.scout and mission.scout.kind == "home" then
        if endpoint~=nil then return false,"home_radio_unavailable" end
        local verb=command=="come_back" and "come_back" or command=="hold_position" and "hold"
            or command=="progress_report" and payload=="status" and "status"
            or command=="expedition_decision" and payload=="push_on" and "push_on"
        if not verb then return false,"home_radio_unavailable" end
        return SC.HomeTrip.requestRadio(player,verb,mission.radioSession,expectedItem)
    end
    if player == nil or getSpecificPlayer(0) ~= player then
        return false, "invalid_local_operator"
    end
    local returnNow = command == "return_now" and payload == "now"
    local blockDecision = command == "expedition_decision"
        and (payload == "return" or payload == "push_on"
            or payload == "hold_position")
    local progressRequest = command == "progress_report" and payload == "status"
    if not returnNow and not blockDecision and not progressRequest
        and (command ~= "set_move_mode"
        or (payload ~= "walk" and payload ~= "sneak")) then
        return false, "unsupported_radio_order"
    end
    if blockDecision and (mission.scout == nil
        or mission.scout.pause == nil
        or mission.scout.pause.reported ~= true) then
        return false, "no_blocked_route_request"
    end
    local scout = active.scout
    -- An owned vehicle can still need return work after reaching camp.
    if returnNow and (scout == nil or scout.phase == "inbound"
        or scout.phase == "awaiting_player"
            and (not scout.vehicle or scout.vehicle.state == "abandoned" or scout.trapLine)
        or scout.trapLine and scout.trapLine.pendingReturn) then
        return false, "expedition_already_returning"
    end
    if not mission.radioTextHooked then return false, "radio_receive_hook_unavailable" end
    if mission.pendingRadio or mission.pendingReport or mission.pendingStatusReply then return false, "radio_busy" end
    if not alive(mission.leader) or getSpecificPlayer(1) ~= mission.leader.actor then
        return false, "leader_unavailable"
    end
    local sender
    if endpoint ~= nil then
        local okay, why = SC.RadioEndpoints and SC.RadioEndpoints.validate(player, endpoint)
        if not okay then return false, why or "station_radio_unavailable" end
        sender = endpoint.item
    else sender = currentEquippedRadio(player, expectedItem) end
    if sender == nil then return false, "local_radio_not_equipped" end
    local data = endpoint and endpoint.data or sender:getDeviceData()
    if data == nil or not data:getIsTwoWay() or not data:getIsTurnedOn()
        or not data:getHasBattery() or data:getPower() <= 0
        or data:getMicIsMuted() or data:isNoTransmit()
        or data:getTransmitRange() <= 0 then
        return false, "local_radio_unavailable"
    end
    local receiver = currentEquippedRadio(mission.leader.actor)
    -- The receiver is used only to bind the actual native text event. Its
    -- operational state is deliberately not exposed as a local failure reason.
    if receiver == nil then return false, "radio_no_ack" end
    mission.radioSequence = mission.radioSequence + 1
    local sequence = mission.radioSequence
    local guid = "LF-EXP-" .. mission.radioSession
    local codes = "CMD-" .. tostring(sequence)
    -- GUID and codes identify the packet. The game displays only this spoken text.
    local line = expeditionRadioRequests[returnNow and "return" or payload]
    local name = mission.leader.name
    local speaker = type(name) == "string" and name:match("^%S+") or radioSpeech("CrewSpeaker", "Crew")
    local spoken = progressRequest and radioSpeech(line[1], speaker .. ", " .. line[2], speaker)
        or radioSpeech(line[1], line[2])
    local text = radioCaption(radioSpeech("PlayerSpeaker", "You"), spoken)
    local pending = {
        leader = mission.leader.actor, receiver = receiver,
        guid = guid, codes = codes, text = text,
    }
    mission.pendingRadio = pending
    local sourceX, sourceY = player:getX(), player:getY()
    if endpoint then sourceX, sourceY = SC.RadioEndpoints.origin(endpoint) end
    local channel = data:getChannel()
    local sent, failure = pcall(SCSplitScreenProbe.sendTestRadioWithLeaderText,
        math.floor(sourceX), math.floor(sourceY),
        channel, text, guid, codes,
        0.8, 0.9, 1.0, data:getTransmitRange(), false)
    if active.pendingRadio == pending then active.pendingRadio = nil end
    if not sent then return false, "radio_dispatch_failed:" .. tostring(failure) end
    if mission ~= active or pending.received ~= true or not alive(mission.leader)
        or mission.leader.actor ~= pending.leader
        or (not endpoint and currentEquippedRadio(player, sender) ~= sender) then
        return false, "radio_no_ack"
    end
    if progressRequest then
        local scout = active.scout
        if not scout then return false, "no_supply_request" end
        local pause = scout.pause
        local routeNote
        if pause and pause.reported then
            if pause.mode == "sheltered" then
                routeNote = radioSpeech("StatusSheltered", "We're inside now. Waiting for your call.")
            elseif pause.reason == "return_route_stuck" then
                routeNote = radioSpeech("StatusReturnBlocked", "We can't find a clear way back. What do you want us to do?")
            else
                routeNote = radioSpeech("StatusRouteBlocked", "The way ahead is blocked. What's the call?")
            end
        end
        local portableReceiver = not endpoint and expectedItem and sender or nil
        local function answer(report, detail)
            local function deliver()
                if mission ~= active or active.terminal or active.leader.actor ~= pending.leader
                    or not alive(active.leader) or getSpecificPlayer(1) ~= pending.leader
                    or (portableReceiver and (getSpecificPlayer(0) ~= player or sender:getDeviceData() ~= data
                        or data:getChannel() ~= channel))
                    or not acknowledgeRadio(player, endpoint, radioCaption(speaker, detail), "REPORT-" .. sequence,
                        portableReceiver, portableReceiver and receiver) then
                    return false, "radio_no_return_ack"
                end
                active.lastProgressReport = report
                return true, "progress_acknowledged", speaker .. ": " .. detail
            end
            if portableReceiver and type(onReport) == "function" then
                -- The call is already received. Let the reply follow on the gameplay pulse.
                active.pendingStatusReply = {
                    due = SC.GameplayUtil.nowMs() + 650,
                    finish = function() onReport(deliver()) end,
                }
                if type(SC.GameplayUtil.playUISound) == "function" then
                    SC.GameplayUtil.playUISound("LFTerminalClick")
                end
                return true, "radio_report_pending"
            end
            return deliver()
        end
        local line = mission.scout and mission.scout.trapLine
        if line then
            local report = { kind = "trap_line", at = scoutWorldHour() or 0,
                mode = line.mode, phase = line.phase, sites = #line.sites }
            local count = report.sites
            local detail = radioSpeech(count == 1 and "TrapProgressOne" or "TrapProgress",
                "We've marked " .. count .. (count == 1 and " trap site." or " trap sites."), count)
            local phaseKey = "UI_SC_Expedition_TrapLinePhase_" .. report.phase
            local phase = type(getText) == "function" and getText(phaseKey)
            if routeNote then detail = detail .. " " .. routeNote
            elseif phase and phase ~= phaseKey then detail = detail .. " " .. phase .. "." end
            return answer(report, detail)
        end
        if mission.scout and mission.scout.fuel then
            local report=SC.ExpeditionFuel.progress(mission)
            report.at,report.phase,report.source=scoutWorldHour() or 0,mission.scout.phase,"radio"
            report.requested=mission.scout.fuel.request.quantity or report.cans
            local detail = string.format("We put %.1f litres in the tank and filled %d of %d cans. %.1f litres with us, %.1f at camp. %s",
                report.carFuelAdded, report.filled, report.cans, report.carriedLitres, report.storedLitres,
                routeNote or SC.ExpeditionFuel.reason(report.reason) or "We're still working on it.")
            return answer(report, detail)
        end
        if scout.forage then
            local report = { kind = "forage", at = scoutWorldHour() or 0, phase = scout.phase,
                collected = #scout.search.acquisitions, discarded = scout.forage.discarded }
            local count = report.collected
            local detail = radioSpeech(count == 1 and "ForageProgressOne" or "ForageProgress",
                "We've picked up " .. count .. (count == 1 and " forage find." or " forage finds."), count)
            if report.discarded > 0 then
                local discarded = report.discarded
                detail = detail .. " " .. radioSpeech(
                    discarded == 1 and "ForageDiscardedOne" or "ForageDiscarded",
                    "We left " .. discarded .. (discarded == 1 and " poisoned find." or " poisoned finds."),
                    discarded)
            end
            if routeNote then detail = detail .. " " .. routeNote end
            return answer(report, detail)
        end
        local search = mission.scout and (mission.scout.search or mission.scout.wood)
        local scouting=not search and mission.scout and mission.scout.kind=="scout"
        if not search and not scouting then return false, "no_supply_request" end
        local counts = mission.scout.wood and SC.ExpeditionWood.cargoCounts(search,
            mission.roster, nil, mission.scout.vehicle and mission.scout.vehicle.sqlId) or nil
        local report = {
            at = scoutWorldHour() or 0,
            collected = search and #search.acquisitions or 0,
            requested = search and (search.request.quantity or 256) or 0,
            phase = mission.scout.phase,
            kind = mission.scout.wood and "wood" or scouting and "scout" or nil,
            mode = mission.scout.wood and search.request.mode or nil,
            carried = counts and ((counts.carried or 0) + (counts.loaded or 0)),
            stored = counts and 0,
        }
        local phase = report.phase
        if scouting then
            local travel = scout.vehicle and scout.vehicle.state
            local reportLine = scoutRadioReports[travel == "driving_out" and phase == "outbound" and travel or phase]
            local detail = routeNote
            local site = scout.site and scout.site.label
            if not detail and phase == "observing" and site and site ~= "" then
                detail = radioSpeech("ScoutAtSite", "We're at " .. site .. ". Taking a look around.", site)
            end
            detail = detail or reportLine and radioSpeech(reportLine[1], reportLine[2])
                or radioSpeech("ScoutProgress", "We're still out here.")
            return answer(report, detail)
        else
            local topic = report.kind == "wood" and "WoodProgress"
                or search.request.category == "fish" and "FishProgress" or "SupplyProgress"
            local formats = { WoodProgress = "We've cut %d of %d logs.", FishProgress = "We've caught %d of %d fish.",
                SupplyProgress = "We've found %d of %d requested supplies." }
            local detail = radioSpeech(topic, string.format(formats[topic], report.collected, report.requested),
                report.collected, report.requested)
            if report.carried then
                detail = detail .. " " .. radioSpeech("CargoProgress",
                    "We've got " .. report.carried .. " loaded or in hand.", report.carried)
            end
            local phaseKey = "UI_SC_Expedition_Phase_" .. phase
            local phaseText = type(getText) == "function" and getText(phaseKey)
            if routeNote then
                detail = detail .. " " .. routeNote
            elseif phase == "abandoned" then
                detail = detail .. " " .. radioSpeech("CarLeftBehind", "We had to leave the car behind.")
            elseif phaseText and phaseText ~= phaseKey then
                detail = detail .. " " .. radioSpeech("SupplyPhase", "We're " .. phaseText .. ".", phaseText)
            end
            return answer(report, detail)
        end
    end
    local acknowledgement = radioCaption(speaker, radioSpeech("Copy", "Copy that. I hear you."))
    if not acknowledgeRadio(player, endpoint, acknowledgement, "ACK-" .. sequence) then
        return false,"radio_no_return_ack"
    end
    if returnNow then
        local leader = mission.leader.actor
        if mission.routeWaypoint ~= nil then
            Expedition.clearRouteWaypoint(leader)
            local owner = SC.ActionSupervisor
                and type(SC.ActionSupervisor.current) == "function"
                and SC.ActionSupervisor.current(leader) or nil
            if owner == nil and SC.Navigation
                and type(SC.Navigation.cancel) == "function" then
                SC.Navigation.cancel(leader, "expedition_radio_return")
            end
        end
        local car = mission.scout and mission.scout.vehicle
        if car and car.state ~= "abandoned" then
            local requested, why = SC.ExpeditionCar.requestReturn(
                mission, SC.GameplayUtil.nowMs(), "radio_return")
            if not requested and not (mission.scout.trapLine and mission.scout.trapLine.pendingReturn) then
                return false, why
            end
            cancelFishingPreparation()
            mission.scout.fishingPreparation = nil
        else
            startReturnFromSite(mission.scout, "radio_return")
        end
        mission.lastRadioOrder = {
            sequence = sequence, command = command, payload = payload,
            leader = pending.leader,
        }
        return true, "returning"
    end
    if blockDecision then
        local accepted, reason = applyBlockDecision(payload)
        if accepted then
            mission.lastRadioOrder = {
                sequence = sequence, command = command, payload = payload,
                leader = pending.leader,
            }
        end
        return accepted, reason
    end
    mission.radioAuthorization = {
        actor = pending.leader, command = command,
        payload = payload, player = player,
    }
    local issued, accepted, reason = pcall(SC.Commands.issue,
        mission.leader.id, command, payload, player)
    mission.radioAuthorization = nil
    if not issued then return false, "radio_order_error:" .. tostring(accepted) end
    if accepted ~= true then return false, tostring(reason) end
    mission.lastRadioOrder = {
        sequence = sequence, command = command, payload = payload,
        leader = pending.leader,
    }
    return true, reason
end

-- Set the leader's next movement waypoint for the expedition route.
function Expedition.stageRouteWaypoint(actor, x, y, z)
    if mission == nil or mission.leader.actor ~= actor or not alive(mission.leader)
        or type(x) ~= "number" or type(y) ~= "number"
        or type(z) ~= "number" then return false, "invalid_test_waypoint" end
    -- Departure must finish any owned idle action before movement takes over.
    -- The old local order can otherwise keep a chair action alive after the
    -- expedition decision has chosen a waypoint.
    if SC.Downtime and type(SC.Downtime.peek) == "function"
        and type(SC.Downtime.cancel) == "function" then
        for _, record in ipairs(mission.roster) do
            local member = record.actor
            local state = member and SC.Downtime.peek(member)
            if state and (state.active or state.curtainTask) then
                local cancelled, reason = SC.Downtime.cancel(
                    member, "expedition_departure")
                if cancelled ~= true then
                    return false, "departure_downtime_busy:" .. tostring(reason)
                end
            end
        end
    end
    mission.routeWaypoint = {
        x = math.floor(x), y = math.floor(y), z = math.floor(z),
    }
    mission.routeWaypointArrived = false
    mission.routeWaypointArrival = nil
    mission.cohesionHold = nil
    return true
end

function Expedition.routeWaypointActiveFor(actor)
    return Expedition.isMember(actor) and mission.routeWaypoint ~= nil
end

function Expedition.routeWaypointFor(actor)
    if mission ~= nil and mission.leader.actor == actor then
        if mission.cohesionHold ~= nil or mission.technicalIssue ~= nil then
            return nil
        end
        local pause = mission.scout and mission.scout.pause
        if pause and pause.mode ~= "seeking_shelter" then return nil end
        return mission.routeWaypoint
    end
    return nil
end

function Expedition.scoutReturnWaypointFor(actor)
    local scout = mission and not mission.terminal and mission.scout
    if scout and scout.kind == "scout" and scout.phase == "inbound"
        and scout.pause == nil and not mission.routeWaypointArrived
        and (not scout.vehicle or scout.vehicle.state == "abandoned") then
        return Expedition.routeWaypointFor(actor)
    end
end

local function currentEntryPortal(scout)
    return scout.siteEntryPortals and scout.siteEntryPortals[scout.siteEntryPortalIndex or 1]
end

function Expedition._rejectSiteEntryPortal(scout, reason)
    local portal = currentEntryPortal(scout)
    if not portal then return end
    scout.siteEntryRejected = scout.siteEntryRejected or {}
    local prior = scout.siteEntryRejected[portal.key]
    local retry = not prior or prior.signature ~= portal.signature
    scout.siteEntryRejected[portal.key] = {
        signature = portal.signature,
        retryAt = retry and SC.GameplayUtil.nowMs() + 12000 or math.huge,
    }
    scout.siteEntryPortalIndex = (scout.siteEntryPortalIndex or 1) + 1
    scout.siteEntryPortalProgressAt, scout.siteEntryPortalDistance = nil, nil
    if type(SC.GameplayUtil.diagnostic) == "function" then
        SC.GameplayUtil.diagnostic("expedition-entry-portal", mission.leader.actor,
            "action=rejected key=" .. portal.key .. " reason=" .. tostring(reason))
    end
end

function Expedition.siteEntryTargetsFor(actor)
    if mission == nil or mission.terminal or mission.leader.actor ~= actor
        or mission.scout == nil or mission.scout.phase ~= "entering_site"
        or mission.cohesionHold ~= nil or mission.technicalIssue ~= nil then
        return nil
    end
    local scout = mission.scout
    local util = SC.GameplayUtil
    local portal = currentEntryPortal(scout)
    if portal then
        local outside, inside = SC.ExpeditionPlaces.siteEntryPortalSquares(actor, portal)
        if not outside then
            Expedition._rejectSiteEntryPortal(scout, "site_entry_threshold_changed")
            return nil
        end
        if util.sameSquare(actor, outside) then return {inside}, true, outside end
        return {outside}, true
    end
    -- Bare room tiles are not proof of an entrance. Only expose them to
    -- Navigation's existing last-resort door-bash search when equipped.
    if scout.siteEntrySurvey or not scout.siteEntryBashPermitted then return nil end
    local targets = {}
    for _, point in ipairs(scout.siteEntryCandidates) do
        local square = util.gridSquare(point.x, point.y, point.z)
        if square ~= nil then targets[#targets + 1] = square end
    end
    return #targets > 0 and targets or nil
end

function Expedition.hasEntryCrowbar()
    if not mission or not mission.scout or mission.scout.kind ~= "search"
        or mission.scout.phase ~= "entering_site" then return false end
    if mission.scout.forceEntry then return true end -- failed attempts never escalate to bashing
    if not SC.ForceEntry or not SC.ForceEntry.tool then return false end
    for _, member in ipairs(mission.roster) do
        if alive(member) and SC.ForceEntry.tool(member.actor) then return true end
    end
    return false
end

function Expedition.queueForceEntry(actor, object)
    local scout = mission and mission.scout
    if not scout or scout.phase ~= "entering_site" or scout.kind ~= "search"
        or mission.terminal or not Expedition.isMember(actor) then return false, "force_open_unavailable" end
    if scout.forceEntry and not scout.forceEntry.failed then return false, "force_open_busy" end
    if not SC.ForceEntry.tool(actor) then return false, "force_crowbar_missing" end
    local allowed, why = SC.ForceEntry.eligible(object, actor)
    if not allowed then return false, why end
    local descriptor = SC.BaseLife.describeObject(object, true)
    if not descriptor then return false, "force_open_target_changed" end
    scout.forceEntry = { operatorId = SC.GameplayUtil.idOf(actor), target = descriptor, state = {},
        startedAt = SC.GameplayUtil.nowMs() }
    if SC.Navigation then SC.Navigation.cancel(mission.leader.actor, "force_open_entry") end
    return true, "force_open_queued"
end

function Expedition.noteEntryBlocked(actor, reason, accepted)
    local scout = mission and mission.scout
    if not scout or scout.kind ~= "search" or scout.phase ~= "entering_site"
        or mission.leader.actor ~= actor or mission.terminal or scout.forceEntry then return end
    if currentEntryPortal(scout) then
        if accepted == false and (reason == "site_entry_threshold_changed"
                or reason == "no_reachable_interaction_target"
                or type(reason) == "string" and reason:find("^path_blocked")) then
            Expedition._rejectSiteEntryPortal(scout, reason)
        end
        return
    end
    if scout.siteEntrySurvey or scout._forceScanDone
        or SC.GameplayUtil.nowMs() < (scout.nextSiteEntryForceCheckAt or 0) then return end
    local nav = SC.Navigation and SC.Navigation.status and SC.Navigation.status(actor)
    if reason ~= "no_route" and reason ~= "locked_door" and reason ~= "path_blocked"
        and (not nav or nav.phase ~= "failed") then return end
    scout.nextSiteEntryForceCheckAt = SC.GameplayUtil.nowMs() + 500
    if not Expedition.hasEntryCrowbar() then return end
    scout._forceScan = scout._forceScan or { bounds = scout.site.bounds }
    local object, done = SC.ForceEntry.findSitePortal(actor, scout.site.id, mission.radioSession, scout._forceScan)
    if done then scout._forceScanDone = true end
    if not object then return end
    for _, member in ipairs(mission.roster) do
        if alive(member) and SC.ForceEntry.tool(member.actor)
            and SC.ForceEntry.eligible(object, member.actor) then
            return Expedition.queueForceEntry(member.actor, object)
        end
    end
end

function Expedition.forceEntryRequestFor(actor)
    local force = mission and mission.scout and mission.scout.forceEntry
    if not force or mission.terminal or mission.scout.phase ~= "entering_site" then return nil end
    if SC.GameplayUtil.idOf(actor) == force.operatorId or mission.leader.actor == actor then return force end
end

function Expedition.cancelForceEntry(actor, reason)
    local force = mission and mission.scout and mission.scout.forceEntry
    if not force or force.failed or actor and SC.GameplayUtil.idOf(actor) ~= force.operatorId then return true end
    for _, member in ipairs(mission.roster) do
        if member.id == force.operatorId and member.actor then
            local stopped, why = SC.ForceEntry.cancel(member.actor, reason)
            if stopped ~= true then return false, why end
        end
    end
    force.failed, force.reason = true, reason or "force_open_interrupted"
    return true
end

function Expedition.updateForceEntry(actor, snapshot)
    local force = Expedition.forceEntryRequestFor(actor)
    if not force then return false, "force_open_unavailable" end
    if force.failed or SC.GameplayUtil.idOf(actor) ~= force.operatorId then
        SC.GameplayUtil.stop(actor)
        return true, force.reason or "force_open_waiting"
    end
    local active = mission
    local handled, reason, done = SC.ForceEntry.step(actor, force.target, force.state, {
        snapshot = snapshot, borrow = false, missionId = active.radioSession,
        useId = "expedition:" .. tostring(active.radioSession) .. ":" .. tostring(SC.GameplayUtil.nowMs()),
        current = function() return mission == active and not active.terminal
            and active.scout.phase == "entering_site" and active.scout.forceEntry == force end,
    })
    if done then
        if reason == "force_open_succeeded" then
            active.scout.forceEntry = nil
            active.scout.siteEntryCandidates, active.scout.siteEntryPortals = nil, nil
            active.scout.siteEntrySurvey, active.scout.siteEntryRejected = nil, nil
            active.scout.nextSiteEntryScanAt, active.scout.siteEntryPortalsExhausted = nil, nil
            active.scout.siteEntryBashPermitted = nil
            active.scout.siteEntryPortalProgressAt, active.scout.siteEntryPortalDistance = nil, nil
            SC.Navigation.cancel(active.leader.actor, "force_open_succeeded")
        else
            force.failed, force.reason = true, reason
        end
        active.scout.siteEntryStartedAt = SC.GameplayUtil.nowMs()
    end
    return handled, reason
end

function Expedition.retryForceEntry(tripId)
    local force = mission and mission.scout and mission.scout.forceEntry
    if not force or not force.failed or mission.radioSession ~= tripId or mission.terminal
        or mission.scout.phase ~= "entering_site" then return false, "force_open_retry_stale" end
    local object = SC.BaseLife.resolveObject(force.target)
    for _, member in ipairs(mission.roster) do
        if alive(member) and SC.ForceEntry.tool(member.actor) then
            return Expedition.queueForceEntry(member.actor, object)
        end
    end
    return false, "force_crowbar_missing"
end

-- A tactical diversion can carry the leader past a standing waypoint.
-- Abandon that target explicitly before the route planner replans from the
-- actual square; never count it as an arrival.
function Expedition.clearRouteWaypoint(actor)
    if mission == nil or mission.leader.actor ~= actor then
        return false, "leader_unavailable"
    end
    mission.routeWaypoint = nil
    mission.routeWaypointArrived = false
    mission.routeWaypointArrival = nil
    mission.cohesionHold = nil
    if mission.scout then
        mission.scout.activeReturnLeg = nil
        mission.scout.stalledReturnReceipt = nil
    end
    return true
end

-- Private W05 probe: permit the existing Encounter owner to select and loot
-- real local containers while the leader holds the remote area.
function Expedition.stageTestSearch(actor, targetContainer, requestedCategory)
    if mission == nil or mission.terminal or mission.leader.actor ~= actor
        or not alive(mission.leader) then
        return false, "leader_unavailable"
    end
    mission.testSearch = true
    -- This native reference belongs only to the live test task. A later
    -- mission planner must resolve its durable target after reload.
    mission.testSearchTarget = targetContainer
    mission.testSearchCategory = requestedCategory
    return true
end

function Expedition.testSearchFor(actor)
    if mission == nil or mission.terminal or mission.technicalIssue ~= nil
        or not Expedition.isMember(actor) then return false end
    if Expedition.supportActiveFor(actor) then return false end
    -- The fixed-container probe is leader-only. A real Search belongs to the
    -- whole living squad, with Encounter reserving containers per actor.
    if mission.testSearch == true then return mission.leader.actor == actor end
    local member = missionRecordForActor(actor)
    if member == nil or not alive(member)
        or mission.survivors and mission.survivors[member.id] ~= true then
        return false
    end
    local itinerary = mission.scout
    local search = itinerary and itinerary.search
    if itinerary == nil or itinerary.phase ~= "searching" or search == nil
        or #search.acquisitions >= search.request.quantity then return false end
    if search.request.category == "fish" or itinerary.trapLine or itinerary.forage then return false end
    -- Give every squad member a first chance at the supplies when the request
    -- is large enough. If a member cannot find a usable container, the others
    -- resume after a short quiet interval rather than waiting until deadline.
    local clock = SC.GameplayUtil and SC.GameplayUtil.nowMs
    local current = type(clock) == "function" and clock() or 0
    local failures = search.workerFailures or {}
    if current < (failures[member.id] or 0) then return false end
    local counts, living, smallest = {}, 0, math.huge
    for _, record in ipairs(mission.roster) do
        if alive(record) and (mission.survivors == nil
                or mission.survivors[record.id] == true) then
            counts[record.id] = 0
            living = living + 1
        end
    end
    if search.request.quantity < living then
        -- A one-item request does not need the entire squad crowding a
        -- cupboard. Let only as many companions search as items remain, and
        -- hand the turn to another carrier after a blocked approach.
        local eligible = {}
        for _, record in ipairs(mission.roster) do
            if counts[record.id] ~= nil
                and current >= (failures[record.id] or 0) then
                eligible[#eligible + 1] = record
            end
        end
        table.sort(eligible, function(left, right)
            if counts[left.id] ~= counts[right.id] then
                return counts[left.id] < counts[right.id]
            end
            if left == mission.leader then return true end
            if right == mission.leader then return false end
            return tostring(left.id) < tostring(right.id)
        end)
        local slots = math.min(#eligible,
            search.request.quantity - #search.acquisitions)
        for index = 1, slots do
            if eligible[index].id == member.id then return true end
        end
        return false
    end
    for _, receipt in ipairs(search.acquisitions) do
        if counts[receipt.memberId] ~= nil then
            counts[receipt.memberId] = counts[receipt.memberId] + 1
        end
    end
    for id, count in pairs(counts) do
        if current >= (failures[id] or 0) then
            smallest = math.min(smallest, count)
        end
    end
    if counts[member.id] <= smallest then return true end
    if search.lastAcquisitionAt == nil then
        -- Receipt history persists; the short fairness timer starts anew after
        -- a save reload instead of blocking an eligible carrier forever.
        search.lastAcquisitionAt = current
    end
    return current - search.lastAcquisitionAt >= 60000
end

function Expedition.noteSearchWorkerFailure(actor, missionId, reason)
    if not mission or mission.terminal or mission.radioSession ~= missionId
        or reason ~= "approach_timeout"
            and reason ~= "no_interaction_targets"
            and reason ~= "nothing_needed" then return false end
    local member = missionRecordForActor(actor)
    local search = mission.scout and mission.scout.search
    if not member or not search or mission.scout.phase ~= "searching" then
        return false
    end
    search.workerFailures = search.workerFailures or {}
    search.workerFailures[member.id] = SC.GameplayUtil.nowMs() + 30000
    if SC.WorkVoice and type(SC.WorkVoice.searchResult) == "function" then
        pcall(SC.WorkVoice.searchResult, actor, reason)
    end
    return true
end

-- Fishing uses the existing search mission's return, radio and debrief flow,
-- but its source is open water rather than an interior container.
local FISHING_CATCH_RADIUS = 27

function Expedition.fishingRequestFor(actor)
    local itinerary = mission and mission.scout
    local search = itinerary and itinerary.search
    if not itinerary or itinerary.phase ~= "searching" or not search
        or search.request.category ~= "fish" or mission.terminal
        or itinerary.workSafetyHold and itinerary.workSafetyHold.blocked
        or mission.technicalIssue or not Expedition.isMember(actor)
        or #search.acquisitions >= search.request.quantity then return nil end
    local member = missionRecordForActor(actor)
    if not member or not alive(member)
        or mission.survivors and mission.survivors[member.id] ~= true then
        return nil
    end
    -- Only the leader needs gear at departure. Equipped teammates may join
    -- the fishing; unequipped teammates remain escorts instead of entering
    -- the missing-tool action on every decision tick.
    if member.id ~= mission.leader.id then
        mission.fishingGearEligible = mission.fishingGearEligible or {}
        local eligible = mission.fishingGearEligible[member.id]
        if eligible == nil then
            eligible = SC.Fishing and type(SC.Fishing.checkGear) == "function"
                and SC.Fishing.checkGear(actor) == true or false
            mission.fishingGearEligible[member.id] = eligible
        end
        if not eligible then return nil end
    end
    return { destination = copyPoint(itinerary.destination),
        catchRadius = FISHING_CATCH_RADIUS,
        remaining = search.request.quantity - #search.acquisitions }
end

function Expedition._fishingSearchAt(actor, source)
    local request = Expedition.fishingRequestFor(actor)
    if not request or type(source) ~= "table"
        or type(source.x) ~= "number" or type(source.y) ~= "number"
        or not validPoint({ x = math.floor(source.x), y = math.floor(source.y),
            z = source.z }) then return nil end
    local dx, dy = source.x - request.destination.x,
        source.y - request.destination.y
    if dx * dx + dy * dy > request.catchRadius * request.catchRadius then
        return nil
    end
    return mission.scout.search
end

function Expedition.noteFishingBycatch(actor, item, source, reserve)
    local search = Expedition._fishingSearchAt(actor, source)
    local util = SC.GameplayUtil
    if not search or not item or not util then return false end
    local totals = search.fishingBycatch or { pulled = 0, kept = 0, weight = 0 }
    search.fishingBycatch = totals
    local weight = util.itemWeight(item)
    local kept = false
    local logistics = SC.Logistics
    if totals.kept < 2 and totals.weight + weight <= 0.500001
        and type(reserve) == "number" and reserve > 0 and logistics
        and type(logistics.physicalLoadLimit) == "function" then
        local load, limit, inventory = logistics.physicalLoadLimit(actor)
        if load ~= nil and load + weight + reserve <= limit
            and util.containerHasRoom(inventory, actor, item) then
            util.addItem(inventory, item)
            kept = util.inventoryContains(inventory, item)
        end
    end
    totals.pulled = totals.pulled + 1
    if kept then
        totals.kept, totals.weight = totals.kept + 1, totals.weight + weight
    end
    return true, kept
end

-- Native work reports at settled evidence boundaries. Counters are kept as
-- absolute, per-stop snapshots so a saved trip can continue updating them.
function Expedition.noteMapVisit(itinerary, observation, gains, proofGroup, proofKey)
    local notes = SC.ExpeditionNotes
    if itinerary == nil or not notes or type(notes.record) ~= "function" then return false end
    local current = (gains or proofGroup) and notes.pending(itinerary, observation.task, observation.siteId)
    if proofGroup then
        local known = current and current.evidenceKeys and current.evidenceKeys[proofGroup] or {}
        if #known >= 64 then return false end
        for _, key in ipairs(known) do
            if key == proofKey then return false end
        end
        observation.evidenceKeys = { [proofGroup] = { proofKey } }
    end
    if gains then
        local facts = observation.facts or {}
        for name, amount in pairs(gains) do
            facts[name] = (current and tonumber(current.facts[name]) or 0) + amount
        end
        observation.facts = facts
    end
    return notes.record(itinerary, observation)
end

function Expedition.noteMapWood(itinerary, at, status, reason, gains)
    local wood = itinerary and itinerary.wood
    if not wood or not validPoint(at) then return false end
    local site = wood.sites[wood.siteIndex]
    if site and (status == "worked" or status == "partial") then
        local bounds = site.bounds
        if at.x < bounds.x1 or at.x > bounds.x2 or at.y < bounds.y1 or at.y > bounds.y2 then
            site = nil
            for _, candidate in ipairs(wood.sites) do
                bounds = candidate.bounds
                if at.x >= bounds.x1 and at.x <= bounds.x2 and at.y >= bounds.y1 and at.y <= bounds.y2 then
                    site = candidate
                    break
                end
            end
        end
    end
    if not site then return false end
    local bounds = wood.areaBounds or site.bounds
    return Expedition.noteMapVisit(itinerary, {
        task = "wood", siteId = site.id, at = at, status = status, label = site.label,
        facts = { reason = reason },
        revisit = { minX = bounds.x1, minY = bounds.y1, maxX = bounds.x2, maxY = bounds.y2,
            travelMode = itinerary.travelMode },
    }, gains)
end

function Expedition._mapPlaceRevisit(itinerary, placeId, at)
    if placeId then
        local x, y, x2, y2 = placeId:match("^(%d+):(%d+):(%d+):(%d+)$")
        if x then
            at = { x = math.floor((tonumber(x) + tonumber(x2)) / 2),
                y = math.floor((tonumber(y) + tonumber(y2)) / 2), z = 0 }
        end
    end
    return { placeId = placeId, x = at.x, y = at.y, z = at.z, travelMode = itinerary.travelMode }
end

function Expedition._noteMapScout(itinerary, observation)
    if not observation or not validPoint(observation.at) then return end
    local destination, site = itinerary.destination, itinerary.site
    local id = site and site.id
        or table.concat({ destination.x, destination.y, destination.z }, ":")
    Expedition.noteMapVisit(itinerary, {
        task = "scout", siteId = id, at = observation.at, worldHour = observation.worldHour,
        status = observation.status == "complete" and "observed" or "partial",
        label = site and site.label,
        facts = { visibleSquares = observation.visibleSquares,
            visibleThreats = observation.visibleThreats },
        revisit = Expedition._mapPlaceRevisit(itinerary, site and site.id, destination),
    })
end

function Expedition._noteMapFishing(bank, gains)
    if not mission or not validPoint(bank) then return false end
    local id = "bank:" .. bank.x .. ":" .. bank.y
    return Expedition.noteMapVisit(mission.scout, {
        task = "fish", siteId = id, at = bank, status = "worked",
        revisit = { siteId = id, travelMode = mission.scout.travelMode },
    }, gains)
end

function Expedition.noteMapFishingCast(actor, bank, source)
    if not Expedition._fishingSearchAt(actor, source) then return false end
    return Expedition._noteMapFishing(bank, { casts = 1, catches = 0 })
end

function Expedition.noteFishCaught(actor, item, source, bank)
    local search = Expedition._fishingSearchAt(actor, source)
    if not search or item == nil or SC.GameplayUtil == nil
        or item:getModData().fishing_FishSize == nil then return false end
    local inventory = actor:getInventory()
    if not SC.GameplayUtil.inventoryContains(inventory, item) then return false end
    local id = SC.GameplayUtil.itemStableId(item, true)
    if type(id) ~= "string" or #id == 0 or #id > 160 then return false end
    for _, receipt in ipairs(search.acquisitions) do
        if receipt.id == id then return false end
    end
    local member = missionRecordForActor(actor)
    search.acquisitions[#search.acquisitions + 1] = {
        id = id, itemType = item:getFullType(), memberId = member.id,
        source = { x = math.floor(source.x), y = math.floor(source.y),
            z = source.z },
    }
    if SC.GameplayUtil.nowMs then
        search.lastAcquisitionAt = SC.GameplayUtil.nowMs()
    end
    Expedition._noteMapFishing(bank, { catches = 1 })
    return true
end

function Expedition.noFishingWater(actor)
    if not mission or mission.leader.actor ~= actor
        or not Expedition.fishingRequestFor(actor) then return false end
    startReturnFromSite(mission.scout, "no_fishing_water")
    return true
end

function Expedition.fishingUnable(actor, reason)
    if not mission or mission.leader.actor ~= actor
        or not Expedition.fishingRequestFor(actor) then return false end
    if reason ~= "fishing_rod_missing" and reason ~= "fishing_bait_missing"
        and reason ~= "fishing_engine_unavailable"
        and reason ~= "fishing_engine_failed"
        and reason ~= "fishing_rod_unusable"
        and reason ~= "cast_failed"
        and reason ~= "bait_action_unavailable"
        and reason ~= "bait_action_timeout"
        and reason ~= "fish_receipt_failed" then return false end
    startReturnFromSite(mission.scout, reason)
    return true
end

function Expedition.testSearchTargetFor(actor)
    if Expedition.testSearchFor(actor) and mission.testSearch == true then
        return mission.testSearchTarget
    end
    return nil
end

function Expedition.testSearchCategoryFor(actor)
    if Expedition.testSearchFor(actor) then
        local itinerary = mission.scout
        if itinerary and itinerary.phase == "searching"
            and itinerary.search then
            return itinerary.search.request.category
        end
        return mission.testSearchCategory
    end
    return nil
end

function Expedition.testSearchMissionIdFor(actor)
    if Expedition.testSearchFor(actor) and mission.scout
        and mission.scout.phase == "searching"
        and mission.scout.search then
        return mission.radioSession
    end
    return nil
end

function Expedition.searchSiteFor(actor)
    if Expedition.testSearchFor(actor) and mission.scout
        and mission.scout.phase == "searching"
        and mission.scout.search then
        local destination = mission.scout.destination
        return { x = destination.x, y = destination.y, z = destination.z,
            buildingId = mission.scout.site and mission.scout.site.id or nil }
    end
    return nil
end

function Expedition.searchSiteRadiusFor(actor)
    if Expedition.searchSiteFor(actor) then
        return mission.scout.search.radius
    end
    return nil
end

-- Encounter calls this only after its exact native source debit and
-- destination membership check. The item token survives companion inventory
-- serialization; these receipts explain cargo without owning another item.
-- Admission and every row of a batch share the mission's live quota. Never
-- credit or physically take more stock than the remaining request permits.
function Expedition.searchLootRemaining(actor, session, category)
    if not mission or mission.terminal or mission.technicalIssue or not Expedition.isMember(actor)
        or session ~= mission.radioSession then return 0 end
    local itinerary = mission.scout
    local search = itinerary and itinerary.search
    if not search and mission.testSearch then return nil end
    if not search or itinerary.phase ~= "searching" or category ~= search.request.category then return 0 end
    return math.max(0, math.min(16, search.request.quantity) - #search.acquisitions)
end

-- A loaded container supplies its existing building directly. The bounds
-- form the same place ID as the map picker without enumerating any rooms.
function Expedition._mapSearchPlace(itinerary, at, owner)
    local site = itinerary.site
    if site then return site.id, site.label, Expedition._mapPlaceRevisit(itinerary, site.id, at) end
    local call = SC.GameplayUtil.call
    local square = owner and call(owner, "getSquare")
        or SC.GameplayUtil.gridSquare(at.x, at.y, at.z)
    local building = call(square, "getBuilding")
    local definition = call(building, "getDef")
    if definition then
        local x, y = call(definition, "getX"), call(definition, "getY")
        local x2, y2 = call(definition, "getX2"), call(definition, "getY2")
        if validWorldCoordinate(x) and validWorldCoordinate(y)
            and validWorldCoordinate(x2) and validWorldCoordinate(y2)
            and x2 > x and y2 > y then
            local id = table.concat({ x, y, x2, y2 }, ":")
            return id, nil, Expedition._mapPlaceRevisit(itinerary, id, at)
        end
    end
    return table.concat({ at.x, at.y, at.z }, ":"), nil,
        Expedition._mapPlaceRevisit(itinerary, nil, at)
end

function Expedition._mapSearchProofKey(owner, at)
    local call = SC.GameplayUtil.call
    local index = tonumber((call(owner, "getObjectIndex")))
    if index and index >= 0 and index == math.floor(index) then
        return table.concat({ at.x, at.y, at.z, index, 0 }, ":")
    end
    index = tonumber((call(owner, "getStaticMovingObjectIndex")))
    if not index or index < 0 or index ~= math.floor(index) then return nil end
    return table.concat({ at.x, at.y, at.z, "static", index }, ":")
end

function Expedition.noteMapSearchContainer(actor, missionId, owner)
    local itinerary = mission and mission.scout
    if not itinerary or itinerary.phase ~= "searching" or not itinerary.search
        or mission.radioSession ~= missionId or not Expedition.isMember(actor)
        or not SC.ExpeditionNotes then return false end
    local x, y, z = SC.GameplayUtil.position(SC.GameplayUtil.squareOf(owner))
    local at = { x = x, y = y, z = z }
    if not validPoint(at) then return false end
    if itinerary.site and (not SC.ExpeditionPlaces
        or not SC.ExpeditionPlaces.siteContainsPoint(itinerary.site.id, x, y, z)) then return false end
    -- The scan reads all compartments on this furniture object in one visit.
    local key = Expedition._mapSearchProofKey(owner, at)
    local id, label, revisit = Expedition._mapSearchPlace(itinerary, at, owner)
    return Expedition.noteMapVisit(itinerary, {
        task = "search", siteId = id, at = at, label = label, revisit = revisit,
        status = "partial", facts = { searchCategory = itinerary.search.request.category },
    }, { containersSearched = key and 1 or 0, itemsTaken = 0 }, key and "searched" or nil, key)
end

function Expedition.noteMapSearchComplete(actor, missionId, siteId, sources)
    local itinerary = mission and mission.scout
    local notes, util = SC.ExpeditionNotes, SC.GameplayUtil
    if not notes or type(sources) ~= "table" or not itinerary or itinerary.phase ~= "searching" or not itinerary.search
        or mission.radioSession ~= missionId or not Expedition.isMember(actor)
        or not itinerary.site or itinerary.site.id ~= siteId
        or not SC.ExpeditionPlaces.actorInsideSite(siteId, actor) then return false end
    local prior = notes.pending(itinerary, "search", siteId)
    if prior and prior.status == "searched" then return true end
    local proof = {}
    for _, key in ipairs(prior and prior.evidenceKeys and prior.evidenceKeys.searched or {}) do
        proof[key] = true
    end
    for owner in pairs(sources) do
        local x, y, z = util.position(util.squareOf(owner))
        local at = { x = x, y = y, z = z }
        local receipt = validPoint(at) and Expedition._mapSearchProofKey(owner, at)
        if not receipt or not proof[receipt] then return false end
    end
    local x, y, z = util.position(util.squareOf(actor))
    return Expedition.noteMapVisit(itinerary, {
        task = "search", siteId = siteId, at = { x = x, y = y, z = z },
        status = "searched", label = itinerary.site.label,
        revisit = Expedition._mapPlaceRevisit(itinerary, siteId, itinerary.destination),
        facts = { searchCategory = itinerary.search.request.category },
    }, { containersSearched = 0, itemsTaken = 0 })
end

function Expedition.noteVerifiedSearchLoot(actor, loot, owner)
    local itinerary = mission and mission.scout
    local search = itinerary and itinerary.search
    local member = mission and missionRecordForActor(actor)
    -- The item has already moved. Fairness gates new searches, not settlement
    -- of each verified debit in a batch the worker was already admitted to.
    if not search or itinerary.phase ~= "searching" or mission.terminal or mission.technicalIssue
        or not member or not alive(member) or mission.survivors and mission.survivors[member.id] ~= true
        or mission.testSearch == true and mission.leader.actor ~= actor
        or type(loot) ~= "table" or loot.verified ~= true
        or loot.missionId ~= mission.radioSession
        or loot.requestedCategory ~= search.request.category
        or type(loot.stableId) ~= "string" or #loot.stableId == 0
        or #loot.stableId > 160
        or type(loot.type) ~= "string" then return false end
    for _, receipt in ipairs(search.acquisitions) do
        if receipt.id == loot.stableId then return false end
    end
    if #search.acquisitions >= math.min(16, search.request.quantity) then return false end
    local source = {
        x = loot.sourceX, y = loot.sourceY, z = loot.sourceZ,
    }
    if itinerary.site ~= nil and (SC.ExpeditionPlaces == nil
        or type(SC.ExpeditionPlaces.siteContainsPoint) ~= "function"
        or not SC.ExpeditionPlaces.siteContainsPoint(itinerary.site.id,
            source.x, source.y, source.z)) then return false end
    local sourceObjectIndex = tonumber(loot.sourceObjectIndex)
    if sourceObjectIndex == nil or sourceObjectIndex < 0
        or sourceObjectIndex > 65535
        or sourceObjectIndex ~= math.floor(sourceObjectIndex) then
        sourceObjectIndex = nil
    end
    search.acquisitions[#search.acquisitions + 1] = {
        id = loot.stableId, itemType = loot.type,
        memberId = member.id,
        source = validPoint(source) and source or nil,
        sourceObjectIndex = sourceObjectIndex,
    }
    if SC.GameplayUtil and type(SC.GameplayUtil.nowMs) == "function" then
        search.lastAcquisitionAt = SC.GameplayUtil.nowMs()
    end
    if SC.ExpeditionNotes and validPoint(source) then
        local id, label, revisit = Expedition._mapSearchPlace(itinerary, source, owner)
        Expedition.noteMapVisit(itinerary, {
            task = "search", siteId = id, at = source, label = label, revisit = revisit,
            status = "partial", facts = { searchCategory = search.request.category },
        }, { itemsTaken = 1 })
    end
    return true
end

function Expedition.clearTestSearch(actor)
    if mission == nil or mission.leader.actor ~= actor then
        return false, "leader_unavailable"
    end
    mission.testSearch = false
    mission.testSearchTarget = nil
    mission.testSearchCategory = nil
    return true
end

function Expedition.noteRouteWaypointArrived(actor)
    if mission == nil or mission.leader.actor ~= actor
        or mission.routeWaypoint == nil then return false end
    mission.routeWaypointArrival = {
        x = actor:getX(), y = actor:getY(), z = actor:getZ(),
    }
    mission.routeWaypoint = nil
    mission.routeWaypointArrived = true
    mission.cohesionHold = nil
    if mission.scout ~= nil then
        mission.scout.legs = mission.scout.legs + 1
        mission.scout.lastStalledTarget = nil
        mission.scout.activeReturnLeg = nil
        mission.scout.stalledReturnReceipt = nil
        mission.scout.stalledReturnRecovery = nil
        mission.scout.replans = 0
        mission.scout.returnRecoveryCount = nil
        if mission.scout.phase == "outbound"
            and #mission.scout.trail < (mission.scout.extended and 128 or 64) then
            local point = {
                x = math.floor(actor:getX()), y = math.floor(actor:getY()),
                z = math.floor(actor:getZ()),
            }
            local previous = mission.scout.trail[#mission.scout.trail]
            if point.x ~= previous.x or point.y ~= previous.y then
                mission.scout.trail[#mission.scout.trail + 1] = point
            end
        end
    end
    return true
end

local function exteriorRoute(path, sourceRoom)
    local outside = sourceRoom == nil
    for _, node in ipairs(path) do
        local room = node:getRoom()
        if outside and room ~= nil then return false end
        -- A leader leaving a station may need to cross its hall from a
        -- restroom. Once outside, never cut through another building.
        if room == nil then outside = true end
    end
    return outside
end

function Expedition._walkingReturnLeg(scout, target, now)
    local key = target.x .. ":" .. target.y .. ":" .. target.z
        .. "/" .. tostring(scout.returnIndex)
        .. "/" .. tostring(scout.roadRoute and scout.roadRoute.index)
    local history = scout.walkingReturn
    if not history or history.key ~= key then
        history = { key = key, failed = {}, revision = 0 }
        scout.walkingReturn = history
    end
    for waypoint, failedAt in pairs(history.failed) do
        if now - failedAt >= 120000 then
            history.failed[waypoint] = nil
            history.revision = history.revision + 1
        end
    end
    return history
end

function Expedition._rememberReturnStall(history, actor, waypoint, now)
    local key = waypoint.x .. ":" .. waypoint.y .. ":" .. waypoint.z
    local count, oldest, oldestAt = 0, nil, math.huge
    for failed, failedAt in pairs(history.failed) do
        count = count + 1
        if failedAt < oldestAt then oldest, oldestAt = failed, failedAt end
    end
    if count >= 32 and history.failed[key] == nil then history.failed[oldest] = nil end
    history.failed[key] = now
    history.revision = history.revision + 1
    if SC.GameplayUtil.diagnostic then
        local nav = SC.Navigation and SC.Navigation.status and SC.Navigation.status(actor)
        local why = nav and (nav.terminalReason or nav.pathReason or nav.lastMovementReason)
        SC.GameplayUtil.diagnostic("expedition-return", actor,
            "action=waypoint_stalled waypoint=" .. key .. " leg=" .. history.key
                .. " reason=" .. tostring(why or "waypoint_timeout"))
    end
end

function Expedition._returnCamp()
    local baseLife = SC.BaseLife
    local base = mission.homeBaseId and baseLife and baseLife.active and baseLife.active()
    if base and base.id == mission.homeBaseId and baseLife.isInside then return base end
end

function Expedition._atReturnCamp(value)
    return SC.BaseLife.isInside(value) or SC.BaseLife.isInside(value, "parking")
end

local function finalInboundLeg(scout)
    if scout.phase ~= "inbound" then return false end
    if scout.roadRoute then return scout.roadRoute.index > #scout.roadRoute.points end
    return scout.returnIndex == nil or scout.returnIndex == 0
end

-- Plan just one loaded local leg at a time. The promoted leader streams the
-- next area while walking; an unloaded destination must never be handed to
-- the ordinary local pathfinder. Outdoor legs keep followers from entering a
-- locked building that only the leader could unlock from its inside face.
local function nextScoutLeg(actor, target, excluded, allowInteriorRoute,
        roadRoute, scout, walkingReturn, camp)
    local source = actor:getCurrentSquare()
    local world = type(getWorld) == "function" and getWorld() or nil
    local cell = world and world:getCell() or nil
    local x, y, z = SC.GameplayUtil.position(actor)
    if source == nil or cell == nil or x == nil or y == nil or z == nil
        or SC.Navigation == nil
        or type(SC.Navigation.beginPathSearch) ~= "function"
        or type(SC.Navigation.resumePathSearch) ~= "function" then
        return nil, "scout_area_unavailable"
    end
    -- Let Navigation own the final doorway and any necessary forced entry.
    -- The exterior leg planner deliberately rejects indoor squares.
    if scout.phase == "entering_site" then
        scout.legPlan = nil
        return copyPoint(target)
    end
    local dx, dy = target.x - x, target.y - y
    local distance = math.sqrt(dx * dx + dy * dy)
    local function failed(tx, ty, tz)
        return walkingReturn and walkingReturn.failed[tx .. ":" .. ty .. ":" .. tz] ~= nil
    end
    local function rejected(tx, ty, tz)
        return failed(tx, ty, tz) or excluded and excluded.x == tx and excluded.y == ty
    end
    -- The bounded waypoint planner is planar. A nearby loaded destination on
    -- another floor must go to Navigation's native stair route as one goal;
    -- reducing it to a stair tile makes the engine stop on the wrong landing.
    if math.floor(z) ~= target.z then
        local destination = cell:getGridSquare(target.x, target.y, target.z)
        if allowInteriorRoute and distance <= 18 and destination ~= nil
            and SC.GameplayUtil.isSquareFree(destination) then
            scout.legPlan = nil
            return copyPoint(target)
        end
        return nil, "scout_cross_floor_destination_unavailable"
    end
    if distance < 1 and (not walkingReturn or not rejected(target.x, target.y, target.z)
        and (not camp or Expedition._atReturnCamp(actor))) then return copyPoint(target) end
    local plan = scout.legPlan
    if plan ~= nil and (plan.source ~= source
        or plan.target.x ~= target.x or plan.target.y ~= target.y
        or plan.target.z ~= target.z
        or plan.excludedX ~= (excluded and excluded.x)
        or plan.excludedY ~= (excluded and excluded.y)
        or plan.walkingReturn ~= walkingReturn
        or plan.returnRevision ~= (walkingReturn and walkingReturn.revision)
        or plan.camp ~= camp
        or plan.allowInterior ~= allowInteriorRoute
        or (plan.roadRoute ~= roadRoute
            and not (plan.roadRoute ~= nil and roadRoute ~= nil
                and #plan.roadRoute.points == 0 and #roadRoute.points == 0
                and plan.roadRoute.avoidance ~= nil
                and roadRoute.avoidance ~= nil
                and plan.roadRoute.avoidance.x == roadRoute.avoidance.x
                and plan.roadRoute.avoidance.y == roadRoute.avoidance.y
                and plan.roadRoute.avoidance.radius
                    == roadRoute.avoidance.radius))) then
        plan = nil
    end
    if plan == nil then
        plan = { source = source, target = copyPoint(target),
            excludedX = excluded and excluded.x,
            excludedY = excluded and excluded.y,
            walkingReturn = walkingReturn,
            returnRevision = walkingReturn and walkingReturn.revision,
            camp = camp,
            allowInterior = allowInteriorRoute, roadRoute = roadRoute,
            sourceRoom = source:getRoom(), candidates = {}, index = 1 }
        local candidates = plan.candidates
        if allowInteriorRoute and distance <= 18
            and not rejected(target.x, target.y, target.z) then
            local destination = cell:getGridSquare(target.x, target.y, target.z)
            if destination ~= nil and SC.GameplayUtil.isSquareFree(destination)
                and (not camp or Expedition._atReturnCamp(destination)) then
                candidates[#candidates + 1] = {
                    square = destination, interior = true, budget = 2500,
                }
            end
        end
        if camp and distance <= 18 then
            local stands = {}
            for tx = target.x - 4, target.x + 4 do
                for ty = target.y - 4, target.y + 4 do
                    local gap = (tx + 0.5 - target.x)^2 + (ty + 0.5 - target.y)^2
                    if gap <= 16 and (tx ~= target.x or ty ~= target.y)
                        and not rejected(tx, ty, target.z) then
                        local square = cell:getGridSquare(tx, ty, target.z)
                        if square and SC.GameplayUtil.isSquareFree(square)
                            and Expedition._atReturnCamp(square) then
                            stands[#stands + 1] = { square = square, interior = true,
                                budget = 2500, gap = gap, x = tx, y = ty }
                        end
                    end
                end
            end
            table.sort(stands, function(a, b)
                if a.gap ~= b.gap then return a.gap < b.gap end
                if a.y ~= b.y then return a.y < b.y end
                return a.x < b.x
            end)
            for _, stand in ipairs(stands) do candidates[#candidates + 1] = stand end
        end
        if distance >= 1 then
            local forwardX, forwardY = dx / distance, dy / distance
            local sideX, sideY = -forwardY, forwardX
            for _, length in ipairs({ math.min(12, distance),
                    math.min(10, distance), math.min(8, distance),
                    math.min(5, distance), math.min(3, distance) }) do
                for _, lateral in ipairs({ 0, 3, -3, 6, -6, 10, -10,
                        14, -14, 18, -18 }) do
                    local tx = math.floor(x + forwardX * length + sideX * lateral)
                    local ty = math.floor(y + forwardY * length + sideY * lateral)
                    local projected = (tx - x) * forwardX + (ty - y) * forwardY
                    if projected > 1 and not rejected(tx, ty, target.z) then
                        local square = cell:getGridSquare(tx, ty, target.z)
                        if square ~= nil and square:getRoom() == nil
                            and SC.GameplayUtil.isSquareFree(square) then
                            candidates[#candidates + 1] = {
                                square = square, budget = 1800,
                                direct = math.sqrt((tx - x)^2 + (ty - y)^2),
                            }
                        end
                    end
                end
            end
        end
        scout.legPlan = plan
    end
    local candidate = plan.candidates[plan.index]
    if candidate == nil then
        scout.legPlan = nil
        return nil, "scout_no_exterior_path:" .. tostring(#plan.candidates)
    end
    if plan.job == nil then
        plan.job = SC.Navigation.beginPathSearch(source, candidate.square, nil,
            { actor = actor, nodeBudget = candidate.budget })
    end
    -- One resumable search slice per update. A blocked first candidate can
    -- otherwise turn the 55-candidate survey into a several-hundred-ms frame.
    local status, path, pathReason = SC.Navigation.resumePathSearch(plan.job, 96)
    if status == "pending" then return nil, "planning" end
    plan.job = nil
    plan.index = plan.index + 1
    if status == "complete" and pathReason == nil
        and path ~= nil and #path >= 2
        and (roadRoute == nil or SC.ExpeditionRoute.withinCorridor(
            roadRoute, path)) then
        local accepted = candidate.interior and #path <= 80
            or not candidate.interior and #path <= (plan.sourceRoom ~= nil
                and math.max(40, candidate.direct * 1.8 + 8)
                or candidate.direct * 1.8 + 8)
                and exteriorRoute(path, plan.sourceRoom)
        if accepted then
            if candidate.interior and candidate.gap == nil and roadRoute ~= nil
                and roadRoute.index <= 1 and #path <= 40 then
                scout.legPlan = nil
                return copyPoint(target)
            end
            local node = path[math.min(#path, candidate.interior and 5 or 8)]
            local nx, ny, nz = SC.GameplayUtil.position(node)
            if nx ~= nil and ny ~= nil and nz ~= nil
                and not failed(math.floor(nx), math.floor(ny), math.floor(nz))
                and (candidate.interior or excluded == nil
                    or excluded.x ~= math.floor(nx)
                    or excluded.y ~= math.floor(ny)) then
                scout.legPlan = nil
                return { x = math.floor(nx), y = math.floor(ny),
                    z = math.floor(nz) }
            end
        end
    end
    return nil, "planning"
end

Expedition._nextScoutLegForTests = nextScoutLeg

-- These fields are transient navigation state, also cleared by the wood
-- worker when its exact log reappears. Retain their names for that caller.
function Expedition._approachStreamedPoint(actor, target, state, action, arrivedReason)
    if not mission or not mission.scout or not Expedition.isMember(actor)
        or type(target) ~= "table" or type(state) ~= "table" then
        return false, "streamed_point_unavailable"
    end
    local source = state.logStreamSource
    if not source or source.x ~= target.x or source.y ~= target.y or source.z ~= target.z then
        state.logStreamSource, state.logStreamLeg, state.logStreamPlan = copyPoint(target), nil, nil
    end
    if not state.logStreamLeg then
        state.logStreamPlan = state.logStreamPlan or {}
        local leg, why = nextScoutLeg(actor, target, nil, true, nil, state.logStreamPlan)
        if not leg then return why == "planning", why end
        state.logStreamLeg = leg
    end
    local accepted, reason = SC.Navigation.request(actor, state.logStreamLeg, "walk",
        { action = action })
    if not accepted or reason == "arrived" then state.logStreamLeg = nil end
    return accepted, reason == "arrived" and arrivedReason or reason
end

-- A distant stump can leave the promoted leader's loaded grid during a cargo
-- shuttle. Reuse the bounded scout planner without changing the trip's route.
function Expedition.approachWoodSource(actor, target, state)
    if not mission or not mission.scout or not mission.scout.wood
        or (mission.scout.phase ~= "wood_working" and mission.scout.phase ~= "returning_to_car")
        or not Expedition.isMember(actor) or type(state) ~= "table" then
        return false, "wood_work_unavailable"
    end
    return Expedition._approachStreamedPoint(actor, target, state,
        "wood_collect_log", "wood_ground_reloading")
end

-- Returning to a parked car needs the same short loaded legs for every
-- expedition kind. The saved stop guides streaming; it never substitutes
-- for resolving and validating the actual vehicle before boarding.
function Expedition.approachReturnCar(actor, target, state)
    local scout = mission and mission.scout
    local vehicle = scout and scout.vehicle
    local roadRecovery = vehicle and vehicle.state == "held"
        and type(vehicle.recovery) == "table" and vehicle.recovery.kind == "road"
        and (vehicle.leg == "outbound" or vehicle.leg == "home")
    local returning = scout and scout.phase == "returning_to_car" and vehicle
        and vehicle.leg == "home"
    local useCarPosition = roadRecovery or type(state) == "table" and state.currentCarPosition
    local stop = vehicle and (useCarPosition and (vehicle.position or vehicle.sitePoint)
        or (vehicle.sitePoint or vehicle.position))
    if not scout or not vehicle or not (returning or roadRecovery) or not mission.leader
        or actor ~= mission.leader.actor or not Expedition.isMember(actor)
        or type(state) ~= "table" or type(target) ~= "table"
        or type(stop) ~= "table" then
        return false, "car_return_unavailable"
    end
    if type(stop.x) ~= "number" or type(stop.y) ~= "number" or stop.z ~= 0
        or stop.x ~= stop.x or stop.y ~= stop.y
        or stop.x < 0 or stop.y < 0 or stop.x > 30000 or stop.y > 30000
        or target.x ~= math.floor(stop.x) or target.y ~= math.floor(stop.y)
        or target.z ~= 0 then
        return false, "car_stop_changed"
    end
    if not SC.Vehicle or type(SC.Vehicle.isNativeSeated) ~= "function" then
        return false, "car_return_vehicle_unavailable"
    end
    local seated, current = SC.Vehicle.isNativeSeated(actor)
    if seated or current ~= nil then return false, "car_return_already_seated" end
    return Expedition._approachStreamedPoint(actor, target, state,
        "expedition_return_to_car", "car_ground_reloading")
end

local function scoutFollowersNearLeader()
    local leader = mission.leader.actor
    local lx, ly, lz = SC.GameplayUtil.position(leader)
    if lx == nil or ly == nil or lz == nil then return false end
    local scout = mission.scout
    local descent = scout and scout.descent
    local descending = scout and scout.phase == "inbound"
        and type(descent) == "table"
        -- Include the lower landing so the leader can clear the crossing
        -- while the tail is still descending behind them.
        and lz >= descent.lowerZ - 0.05
        and lz <= descent.lowerZ + 1.1
    for _, record in ipairs(mission.roster) do
        if record ~= mission.leader and alive(record) then
            local x, y, z = SC.GameplayUtil.position(record.actor)
            if x == nil or y == nil or z == nil
                or descending and math.abs(z - lz) > 1.1
                or not descending and math.floor(z) ~= math.floor(lz)
                or math.sqrt((x - lx)^2 + (y - ly)^2) >= 12 then
                return false
            end
        end
    end
    return true
end

local function scoutSiteSnapshot(actor, runtime, worldHour, now, siteId,
        target)
    if SC.Senses == nil or type(SC.Senses.cached) ~= "function" then
        return nil, "senses_unavailable"
    end
    local snapshot = SC.Senses.cached(actor, runtime)
    local actorSquare = actor:getCurrentSquare()
    local origin = snapshot and snapshot.origin
    local originSquare = origin and origin.square
    if snapshot == nil or snapshot.valid ~= true then
        return nil, "snapshot_unavailable"
    end
    if type(snapshot.time) ~= "number"
        or snapshot.time > now + 1000 or now - snapshot.time > 2000 then
        return nil, "snapshot_stale"
    end
    if actorSquare == nil or originSquare == nil
        or SC.GameplayUtil.squareKey(actorSquare)
            ~= SC.GameplayUtil.squareKey(originSquare) then
        return nil, "snapshot_origin_changed"
    end
    local world = type(getWorld) == "function" and getWorld() or nil
    local cell = world and world:getCell() or nil
    if cell == nil or type(SC.GameplayUtil.canSee) ~= "function" then
        return nil, "site_squares_unavailable"
    end
    local ax, ay, az = target and target.x or math.floor(actor:getX()),
        target and target.y or math.floor(actor:getY()),
        math.floor(actor:getZ())
    local visibleSquares, centerVisible = 0, false
    for _, dx in ipairs({ -4, 0, 4 }) do
        for _, dy in ipairs({ -4, 0, 4 }) do
            local square = cell:getGridSquare(ax + dx, ay + dy, az)
            if square ~= nil and (square == actorSquare
                or SC.GameplayUtil.canSee(actor, square) == true) then
                visibleSquares = visibleSquares + 1
                if dx == 0 and dy == 0 then centerVisible = true end
            end
        end
    end
    if visibleSquares == 0 or (siteId == nil
        and not centerVisible and visibleSquares < 3) then
        return nil, "site_not_visible"
    end
    if siteId ~= nil and (SC.ExpeditionPlaces == nil
        or type(SC.ExpeditionPlaces.visibleSiteSquare) ~= "function"
        or not SC.ExpeditionPlaces.visibleSiteSquare(siteId, actor)) then
        return nil, "selected_site_not_visible"
    end
    local native = snapshot.nativeDiscovery
    local complete = snapshot.scanComplete == true
        and snapshot.scanDiscoveryComplete == true
        and snapshot.scanVisualComplete == true
        and (type(native) ~= "table"
            or (native.complete == true and native.freshComplete == true))
    local seen = 0
    for _, threat in ipairs(snapshot.threats or {}) do
        if threat.visible == true and threat.obstructed ~= true then
            seen = seen + 1
        end
    end
    return {
        status = complete and "complete" or "partial",
        at = { x = math.floor(actor:getX()),
            y = math.floor(actor:getY()), z = math.floor(actor:getZ()) },
        worldHour = worldHour,
        scannedSquares = math.min(10000,
            math.max(0, math.floor(tonumber(snapshot.scannedSquares) or 0))),
        visibleSquares = visibleSquares,
        visibleThreats = math.min(128, seen),
    }
end

local function reachedTrailReturnIndex(actor, trail)
    local x, y, z = SC.GameplayUtil.position(actor)
    if x == nil or y == nil or z == nil then return #trail end
    local nearest, gapSq = #trail, math.huge
    for index, point in ipairs(trail) do
        local dx, dy = x - point.x, y - point.y
        local distanceSq = dx * dx + dy * dy
        if distanceSq < gapSq then nearest, gapSq = index, distanceSq end
    end
    local point = trail[nearest]
    local reached = point ~= nil and math.abs(z - point.z) <= 0.05
        and gapSq <= 4 * 4
    return math.max(0, nearest - (reached and 1 or 0))
end

Expedition._reachedTrailReturnIndexForTests = reachedTrailReturnIndex

local function useReachedTrailForReturn(itinerary, avoidance)
    -- Rank the reached trail in the horizontal plane, including while the
    -- leader is upstairs. Only a same-floor waypoint may be consumed.
    itinerary.returnIndex = reachedTrailReturnIndex(
        mission.leader.actor, itinerary.trail)
    -- A home trip has no outbound route to retrace. Keep the existing local
    -- avoidance fallback, aiming at home rather than its departure tile.
    if itinerary.kind == "home" then itinerary.returnIndex = 0 end
    itinerary.roadRoute = nil
    itinerary.trailReturn = true
    itinerary.replans = 0
    itinerary.firstPlanFailureAt = nil
    itinerary.lastStalledTarget = nil
    if itinerary.road then
        itinerary.road.phase = "inbound"
        itinerary.road.goal = copyPoint(itinerary.returnPoint)
        if avoidance then itinerary.road.avoidance = copyRoadAvoidance(avoidance) end
    end
end

-- Expedition planning uses the shared movement stair survey.
local outboundStairOptions = { extendedSurvey = true }
local function stairTransitionTarget(scout, actor, routeTarget, now)
    local previous = scout.descent
    local target, reason = SC.StairTransition.target(scout, actor,
        routeTarget, now, scout.phase == "outbound" and outboundStairOptions or nil)
    -- The leader can clear the lower landing while a follower is still on
    -- its last stair tread. Keep the verified exit for formation targeting
    -- after the leader's own descent plan is retired.
    if previous and scout.descent == nil
        and previous.toZ == previous.lowerZ and previous.exit
        and previous.landing then
        local _, _, z = SC.GameplayUtil.position(actor)
        if z ~= nil and math.abs(z - previous.lowerZ) <= 0.05 then
            local dx = previous.exit.x - previous.landing.x
            local dy = previous.exit.y - previous.landing.y
            local stepX = dx > 0 and 1 or dx < 0 and -1 or 0
            local stepY = dy > 0 and 1 or dy < 0 and -1 or 0
            local clearX = previous.exit.x + stepX
            local clearY = previous.exit.y + stepY
            local clearance = SC.GameplayUtil.gridSquare(
                clearX, clearY, previous.lowerZ)
            if clearance and not SC.GameplayUtil.isSquareFree(clearance) then
                clearance = nil
            end
            scout.followerDescent = {
                lowerZ = previous.lowerZ,
                exit = copyPoint(previous.exit),
                clearance = clearance and { x = clearX, y = clearY,
                    z = previous.lowerZ } or nil,
                expiresAt = now + 120000,
            }
        end
    end
    if scout.followerDescent
        and now >= scout.followerDescent.expiresAt then
        scout.followerDescent = nil
    end
    return target, reason
end

Expedition._stairTransitionTargetForTests = stairTransitionTarget

local REUNION_CHECK_INTERVAL_MS = 500

local function recoverableInboundReason(reason)
    return reason == "scout_stall_replan_limit"
        or reason == "scout_leg_limit"
        or reason == "scout_area_unavailable"
        or reason == "scout_cross_floor_destination_unavailable"
        or type(reason) == "string"
            and reason:find("^scout_no_exterior_path:") ~= nil
end

-- Native path ownership and companion crowding can leave a valid upstairs
-- return in a stale route state. A technical hold stopped pulseScout forever,
-- although restoring the very same save clears the route and the team walks
-- down normally. Release only navigation's route, rotate the stair candidate,
-- and let the squad settle briefly before another bounded attempt.
local RETURN_RECOVERY_LIMIT = 4
local function holdForReturnOrders(scout, reason)
    local leader = mission.leader.actor
    if scout.pause and scout.pause.reason == "return_route_stuck" then
        if mission.technicalIssue
            and recoverableInboundReason(mission.technicalIssue.reason) then
            mission.technicalIssue = nil
        end
        return
    end
    Expedition._clearRoadWaypoint(leader, "expedition_return_stuck")
    local state = scout.stalledReturnRecovery
    if state then
        state.attempt = nil
        state.nextAt = math.max(state.nextAt, SC.GameplayUtil.nowMs() + 4000)
    end
    local player = type(getSpecificPlayer) == "function"
        and getSpecificPlayer(0) or nil
    scout.pause = { mode = "awaiting_orders", reason = "return_route_stuck",
        hazard = { x = math.floor(leader:getX()),
            y = math.floor(leader:getY()), radius = 1 },
        reported = false,
        playerNear = player ~= nil and distanceToPoint(leader, {
            x = math.floor(player:getX()), y = math.floor(player:getY()),
            z = math.floor(player:getZ()) }) <= 10 }
    if mission.technicalIssue
        and recoverableInboundReason(mission.technicalIssue.reason) then
        mission.technicalIssue = nil
    end
    if type(SC.GameplayUtil.diagnostic) == "function" then
        SC.GameplayUtil.diagnostic("expedition-return", leader,
            "action=hold reason=" .. tostring(reason)
                .. " count=" .. tostring(scout.returnRecoveryCount))
    end
    transmitBlockRequest()
    scout.pause.nextReportAt = SC.GameplayUtil.nowMs() + 30000
end

-- Recovery is bounded. After RETURN_RECOVERY_LIMIT fresh routes without
-- reaching a waypoint, the squad holds and asks for orders over the radio.
-- A radio answer, the player arriving, or a reload starts a fresh budget.
retryInboundRoute = function(scout, now, reason, fresh)
    if fresh then
        if scout.pause and scout.pause.reason == "return_route_stuck" then
            scout.pause = nil
        end
        scout.returnRecoveryCount = 0
        scout.stalledReturnRecovery = nil
        scout.walkingReturn = nil
        scout.descentRejected = nil
        if scout.travelBudget and scout.legs >= scout.travelBudget.limit then
            scout.travelBudget = nil
            ensureTravelBudget(scout, mission.leader.actor)
        end
    elseif (scout.returnRecoveryCount or 0) >= RETURN_RECOVERY_LIMIT then
        holdForReturnOrders(scout, reason)
        return false
    end
    local leader = mission.leader.actor
    if mission.routeWaypoint ~= nil then
        Expedition.clearRouteWaypoint(leader)
    end
    local owner = SC.ActionSupervisor
        and type(SC.ActionSupervisor.current) == "function"
        and SC.ActionSupervisor.current(leader) or nil
    if owner == nil and SC.Navigation
        and type(SC.Navigation.cancel) == "function" then
        SC.Navigation.cancel(leader, "expedition_return_retry")
    end
    if scout.descent and scout.descent.key then
        scout.descentRejected = scout.descentRejected or {}
        scout.descentRejected[scout.descent.key] = true
    end
    scout.descent = nil
    scout.followerDescent = nil
    scout.descentScan = nil
    scout.descentRetryAt = nil
    scout.noStair = nil
    scout.legPlan = nil
    scout.lastStalledTarget = nil
    scout.replans = 0
    scout.firstPlanFailureAt = nil
    scout.lastPlanFailure = reason
    scout.lastPlanAt = nil
    scout.lastProgressAt = now
    scout.returnRecoveryCount = (scout.returnRecoveryCount or 0) + 1
    scout.returnRetryAt = now + 3000
    if mission.technicalIssue
        and recoverableInboundReason(mission.technicalIssue.reason) then
        mission.technicalIssue = nil
    end
    if type(SC.GameplayUtil.diagnostic) == "function" then
        SC.GameplayUtil.diagnostic("expedition-return", leader,
            "action=retry reason=" .. tostring(reason)
                .. " count=" .. tostring(scout.returnRecoveryCount))
    end
    return true
end

local function playerMetSearchSquad(player, leader)
    local util = SC.GameplayUtil
    if player == nil or leader == nil or util == nil then return false end
    local playerSquare = player:getCurrentSquare()
    local leaderSquare = leader:getCurrentSquare()
    if playerSquare == nil or leaderSquare == nil
        or not util.canSee(player, leaderSquare) then return false end
    local playerRoom = playerSquare:getRoom()
    if playerRoom ~= nil and playerRoom == leaderSquare:getRoom() then
        return true
    end
    return util.directInteractionAccess(player, leaderSquare) == true
end

startReturnFromSite = function(itinerary, reason)
    if itinerary.fuel then
        if not SC.ExpeditionFuel.requestReturn(mission,reason) then return false,"fuel_generator_cleanup_pending" end
        itinerary.fuel.preparation=nil
        local okay,why=SC.ExpeditionCar.requestReturn(mission,SC.GameplayUtil.nowMs(),reason)
        if okay or why == "expedition_already_returning" then
            itinerary.fuel.cleanupRequested = nil
            itinerary.fuel.stage = "returning"
        end
        return okay,why
    end
    if itinerary.forage then
        itinerary.forageReturn = reason
        local stopped, why = Expedition._stopForageWork(mission, "forage_returning")
        if stopped ~= true then return false, why or "forage_action_settling" end
        if itinerary.vehicle and itinerary.vehicle.state ~= "abandoned"
            and itinerary.vehicle.state ~= "home_wait" and itinerary.vehicle.leg ~= "home" then
            local accepted, reason = SC.ExpeditionCar.requestReturn(mission, SC.GameplayUtil.nowMs(), reason)
            if accepted then itinerary.forageReturn = nil end
            return accepted, reason
        end
        itinerary.forageReturn = nil
    end
    if itinerary.trapLine and itinerary.vehicle and itinerary.vehicle.state ~= "abandoned" then
        if itinerary.vehicle.leg == "home" or itinerary.vehicle.state == "home_wait" then
            itinerary.trapLine.pendingReturn = nil
            return true, "returning"
        end
        return SC.ExpeditionCar.requestReturn(mission, SC.GameplayUtil.nowMs(), reason)
    end
    local prepared, preparationReason = Expedition._cancelDeparturePreparation(mission, "expedition_return")
    if prepared ~= true then
        if itinerary.departurePreparation then itinerary.departurePreparation.returnReason = reason end
        return false, preparationReason or "departure_preparation_settling"
    end
    if itinerary.trapLine and itinerary.trapLine.phase ~= "delivered" then
        local line = itinerary.trapLine
        local stopped, stopReason = Expedition._stopTrapLineWork(mission, "trap_line_returning")
        if stopped ~= true then
            line.pendingReturn = reason
            return false, stopReason or "trap_line_action_settling"
        end
        line.pendingReturn, line.phase = nil, "returning"
    end
    if itinerary.wood then
        local wood = itinerary.wood
        local car = itinerary.vehicle
        if car and car.state ~= "abandoned" then
            if car.leg == "home" or car.state == "home_wait" then
                wood.pendingReturnReason = nil
                return true
            end
            -- Car owns direction changes, native driver release, boarding
            -- rollback and the home route. Never replace those states with
            -- an on-foot inbound descriptor while its engine is running.
            wood.pendingCarReturnReason = reason
            local accepted, why = SC.ExpeditionCar.requestReturn(mission,
                SC.GameplayUtil.nowMs(), reason)
            if accepted then wood.pendingReturnReason = nil end
            return accepted, why
        end
        wood.complete, wood.doneReason = true, wood.doneReason or reason
        local stopped, stopReason = SC.ExpeditionWood.stop(wood, reason)
        if stopped ~= true then
            wood.pendingReturnReason = reason
            wood.blocker = stopReason or "wood_work_settling"
            return false
        end
        wood.pendingReturnReason, wood.preparation, wood.preparationReason = nil, nil, nil
        wood.endReason = reason
    end
    if itinerary.fishingPreparation then
        cancelFishingPreparation()
        itinerary.fishingPreparation = nil
    end
    if itinerary.phase ~= "inbound" and itinerary.phase ~= "awaiting_player" then
        itinerary.travelBudget = nil
        itinerary.legs = 0
    end
    if itinerary.search and itinerary.search.request.category == "fish"
        and SC.Fishing then
        for _, member in ipairs(mission.roster) do
            if member.actor then SC.Fishing.cancel(member.actor,
                "expedition_fishing_finished") end
        end
    end
    if itinerary.pause ~= nil then
        if itinerary.pause.reason == "return_route_stuck" then
            if itinerary.pause.playerHold == true then return false, "holding_position" end
        else
            itinerary.roadAvoidance = copyRoadAvoidance(itinerary.pause.hazard)
        end
        itinerary.pause = nil
    end
    if mission.routeWaypoint ~= nil then
        local leader = mission.leader.actor
        Expedition.clearRouteWaypoint(leader)
        local owner = SC.ActionSupervisor
            and type(SC.ActionSupervisor.current) == "function"
            and SC.ActionSupervisor.current(leader) or nil
        if owner == nil and SC.Navigation
            and type(SC.Navigation.cancel) == "function" then
            SC.Navigation.cancel(leader, "expedition_turn_home")
        end
    end
    if itinerary.search ~= nil then
        if SC.GameplayUtil and type(SC.GameplayUtil.diagnostic) == "function" then
            SC.GameplayUtil.diagnostic("expedition-site-search", mission.leader.actor,
                "action=finished reason=" .. tostring(reason)
                    .. " category=" .. tostring(itinerary.search.request.category)
                    .. " collected=" .. tostring(#itinerary.search.acquisitions)
                    .. " requested=" .. tostring(itinerary.search.request.quantity))
        end
        itinerary.search.endReason = reason
        if SC.Encounter and type(SC.Encounter.cancelScavenge) == "function" then
            for _, member in ipairs(mission.roster) do
                if member.actor ~= nil then
                    SC.Encounter.cancelScavenge(member.actor,
                        "expedition_search_finished")
                end
            end
        end
    else
        itinerary.endReason = reason
    end
    itinerary.phase = "inbound"
    itinerary.siteApproachSurvey, itinerary.siteApproachPendingAt = nil, nil
    itinerary.walkingReturn = nil
    itinerary.replans = 0
    itinerary.firstPlanFailureAt = nil
    itinerary.lastPlanFailure = nil
    itinerary.lastStalledTarget = nil
    itinerary.lastPlanAt = nil
    itinerary.nextRoadRestartAt = nil
    itinerary.returnIndex = #itinerary.trail
    while itinerary.returnIndex >= 1
        and distanceToPoint(mission.leader.actor,
            itinerary.trail[itinerary.returnIndex]) <= 4
        and settledOnFloor(mission.leader.actor,
            itinerary.trail[itinerary.returnIndex].z) do
        itinerary.returnIndex = itinerary.returnIndex - 1
    end
    itinerary.observingSince = nil
    if itinerary.road ~= nil then
        local avoidance = itinerary.roadAvoidance
            or itinerary.road.avoidance
        -- The return intent is authoritative even when native route planning
        -- must wait or fails. A saved technical hold must never restore an
        -- outbound descriptor into an inbound mission.
        itinerary.road.phase = "inbound"
        itinerary.road.goal = copyPoint(itinerary.returnPoint)
        itinerary.road.avoidance = copyRoadAvoidance(avoidance)
        local route, routeReason = SC.ExpeditionRoute.plan(
            mission.leader.actor, itinerary.returnPoint, true,
            avoidance)
        if route == nil then
            useReachedTrailForReturn(itinerary, avoidance)
            itinerary.lastRoadFailure = routeReason or "road_return_unavailable"
        else
            local entryReady, entryReason = SC.ExpeditionRoute.verifyEntry(
                route, mission.leader.actor)
            if not entryReady then
                useReachedTrailForReturn(itinerary, avoidance)
                itinerary.lastRoadFailure = entryReason
                return true, "returning"
            end
            itinerary.roadRoute = route
            itinerary.trailReturn = nil
            itinerary.road = SC.ExpeditionRoute.descriptor(route, "inbound")
        end
    end
    return true, "returning"
end

local function blockForOrders(itinerary, avoidance, reason)
    local leader = mission.leader.actor
    if mission.routeWaypoint ~= nil then
        Expedition._clearRoadWaypoint(leader, "expedition_horde_blocked")
    end
    local inbound = itinerary.phase == "inbound"
    itinerary.roadAvoidance = copyRoadAvoidance(avoidance)
    if inbound then
        useReachedTrailForReturn(itinerary, avoidance)
    end
    itinerary.pause = { mode = inbound and "seeking_shelter"
        or "awaiting_orders", reason = reason,
        hazard = copyRoadAvoidance(avoidance), reported = false, playerHold = false }
    local delivered = transmitBlockRequest()
    itinerary.pause.nextReportAt = SC.GameplayUtil.nowMs() + 30000
    if type(SC.GameplayUtil.diagnostic) == "function" then
        SC.GameplayUtil.diagnostic("expedition-road", leader,
            "action=blocked phase=" .. itinerary.phase
                .. " reason=" .. reason
                .. " radio_receipt=" .. tostring(delivered)
                .. " hazard=" .. tostring(math.floor(avoidance.x))
                .. "," .. tostring(math.floor(avoidance.y)))
    end
    if not inbound and not delivered then
        -- Without a real radio receipt there is no remote decision to await.
        itinerary.pause = nil
        startReturnFromSite(itinerary, "horde_no_safe_detour")
        if itinerary.trailReturn == true then
            -- The same horde also blocks a planned road return. Do not walk
            -- the saved outbound trail blindly through the contact.
            itinerary.pause = { mode = "seeking_shelter",
                reason = "return_horde_blocked",
                hazard = copyRoadAvoidance(avoidance), reported = false, playerHold = false }
        end
    end
end

-- The trail consists of actually reached local waypoints. Use its measured
-- outbound pace and length to reserve a return window along the same ground.
-- Before four tiles of evidence, use a conservative fallback rather than
-- treating an unmeasured route as instantaneous. This remains an estimate:
-- combat, new obstacles and a lagging follower can still delay arrival.
local function estimatedReturnHours(itinerary, actor, worldHour)
    local trail = itinerary.trail
    local distance = 0
    for index = 2, #trail do
        local previous, point = trail[index - 1], trail[index]
        distance = distance + math.sqrt((point.x - previous.x)^2
            + (point.y - previous.y)^2)
    end
    local x, y = SC.GameplayUtil.position(actor)
    local last = trail[#trail]
    if x ~= nil and y ~= nil then
        distance = distance + math.sqrt((x - last.x)^2 + (y - last.y)^2)
    end
    local elapsed = math.max(0, worldHour - itinerary.departureHour)
    local hoursPerTile = distance >= 4 and elapsed >= 0.01
        and math.max(0.001, elapsed / distance) or 0.005
    return math.max(0.25, distance * hoursPerTile * 1.5 + 0.1)
end

local function squadRoadSnapshot(now)
    if SC.Senses == nil or type(SC.Senses.cached) ~= "function" then
        return nil
    end
    local threats, seenActors, anonymousCounts = {}, {}, {}
    local fresh = false
    for _, member in ipairs(mission.roster) do
        if alive(member) then
            local registered = SC.Registry.byId(member.id)
            local snapshot = SC.Senses.cached(member.actor,
                registered and registered.runtime)
            if snapshot and snapshot.valid == true
                and type(snapshot.reflexTime) == "number"
                and now - snapshot.reflexTime >= 0
                and now - snapshot.reflexTime <= 2000
                and type(snapshot.threats) == "table" then
                fresh = true
                local localCounts = {}
                for _, threat in ipairs(snapshot.threats) do
                    if threat.visible == true and threat.obstructed ~= true
                        and type(threat.x) == "number"
                        and type(threat.y) == "number"
                        and threat.x == threat.x and threat.y == threat.y
                        and threat.x >= 0 and threat.x <= 30000
                        and threat.y >= 0 and threat.y <= 30000 then
                        local actor = threat.actor
                        local include = actor == nil or not seenActors[actor]
                        if actor == nil then
                            -- Synthetic or incomplete records can lack an
                            -- actor identity. Keep the largest count at each
                            -- coordinate instead of multiplying it by viewers.
                            local key = tostring(threat.x) .. ":"
                                .. tostring(threat.y)
                            localCounts[key] = (localCounts[key] or 0) + 1
                            include = localCounts[key]
                                > (anonymousCounts[key] or 0)
                            if include then
                                anonymousCounts[key] = localCounts[key]
                            end
                        end
                        if include and #threats < 128 then
                            threats[#threats + 1] = threat
                            if actor ~= nil then seenActors[actor] = true end
                        end
                    end
                end
            end
        end
    end
    return fresh and { valid = true, reflexTime = now,
        threats = threats } or nil
end

function Expedition._isWalkingRoadPause(scout, pause)
    return scout.phase == "inbound" and scout.travelMode == "road"
        and scout.kind ~= "home" and pause.reason == "return_horde_blocked"
        and (scout.vehicle == nil or scout.vehicle.state == "abandoned")
end

-- A yielding combat route can retain the navigation goal even after combat
-- has ended. Repeated requests can also renew the search without any motion.
-- Sample real progress independently of those request and search clocks.
function Expedition._heldRetreatPlanning(actor, recovery, now)
    local navigation = SC.Navigation
    local status = navigation and navigation.status and navigation.status(actor)
    local route = navigation and navigation.peek and navigation.peek(actor)
    if not status or status.active ~= true or status.action ~= "combat_retreat"
        or not route or not route.pathSearch or route.nativeLease or route.pendingInteraction
        or route.pendingDoorBash or route.path ~= nil then
        recovery.retreatAnchor = nil
        return nil
    end
    local combat = SC.Combat and SC.Combat.peek and SC.Combat.peek(actor)
    local native = SC.NativeActions
    local moving, known
    if SC.GameplayUtil.call then moving, known = SC.GameplayUtil.call(actor, "isMoving") end
    local x, y, z = SC.GameplayUtil.position(actor)
    if combat and combat.active == true or not known or moving ~= false
        or x == nil or y == nil or z ~= 0 then
        recovery.retreatAnchor = nil
        return nil
    end
    local anchor = recovery.retreatAnchor
    if not anchor or (x - anchor.x)^2 + (y - anchor.y)^2 >= 0.04
        or route.motionAt and route.motionAt > anchor.at then
        recovery.retreatAnchor = { x = x, y = y, at = now }
        return nil
    end
    if now - anchor.at >= 4500 and native and native.activityStatus
        and native.activityStatus(actor) == "none" and native.combatReadiness
        and native.combatReadiness(actor, "attack") == true then
        return route
    end
end

-- The expedition waypoint and an exact ordered_move destination must both
-- match before we cancel Navigation. Other movement and portal owners yield
-- to their existing decision/action lifecycle.
function Expedition._canReplaceRoadWaypoint(actor, now, idleRetreat)
    local supervisor = SC.ActionSupervisor
    if supervisor and supervisor.current and supervisor.current(actor) then return false end
    local traversal = SC.NativeTraversalActions
    if traversal and traversal.activityStatus and traversal.activityStatus(actor, now) == "active" then
        return false
    end
    local decision = SC.Decision and SC.Decision.peek and SC.Decision.peek(actor)
    if decision and now - (decision.lastHandledAt or -math.huge) <= 2000
        and (decision.current == "medical" or decision.current == "needs"
            or decision.current == "retreat"
            or decision.current == "combat" and not idleRetreat) then return false end
    local navigation = SC.Navigation and SC.Navigation.status and SC.Navigation.status(actor)
    if not navigation or navigation.active ~= true then return true, false end
    local waypoint = mission.routeWaypoint
    local owned = waypoint ~= nil and navigation.action == "ordered_move"
        and navigation.target == (waypoint.x .. ":" .. waypoint.y .. ":" .. waypoint.z)
    if owned then return true, true end
    -- Navigation retains the goal after arrival or a terminal path failure.
    -- A completed request no longer owns movement, but need not be cancelled.
    local state = SC.Navigation.peek and SC.Navigation.peek(actor)
    if idleRetreat and state == idleRetreat and navigation.action == "combat_retreat" then
        return true, false
    end
    local arrived = state and state.arrivedAt ~= nil and SC.GameplayUtil.squareKey
        and SC.GameplayUtil.squareKey(actor:getCurrentSquare()) == navigation.target
    return navigation.phase == "failed" or arrived == true, false
end

function Expedition._clearRoadWaypoint(actor, reason)
    if mission.routeWaypoint == nil then return end
    local _, owned = Expedition._canReplaceRoadWaypoint(actor, SC.GameplayUtil.nowMs())
    Expedition.clearRouteWaypoint(actor)
    if owned and SC.Navigation.cancel then SC.Navigation.cancel(actor, reason) end
end

function Expedition._resumeBlockedReturn(scout, pause, now, candidate, snapshot, idleRetreat)
    local leader = mission.leader.actor
    if not Expedition._canReplaceRoadWaypoint(leader, now, idleRetreat) then
        return false, "return_movement_owned"
    end
    local route, reason = candidate, nil
    if not route then route, reason = SC.ExpeditionRoute.plan(leader, scout.returnPoint, true, pause.hazard) end
    if not route then return false, reason or "no_safe_return" end
    local entry, issue, path = SC.ExpeditionRoute.verifyReturnEntry(route, leader)
    if not entry then return false, issue end
    local threatLimit
    if snapshot then
        local living = 0
        for _, record in ipairs(mission.roster) do if alive(record) then living = living + 1 end end
        threatLimit = math.max(2, living - 2)
        local safe, observedIssue = SC.ExpeditionRoute.returnEntryObserved(
            leader, path, snapshot, now, threatLimit)
        if not safe then return false, observedIssue end
    end
    if candidate then
        local observed = pause.recovery.clearPath
        if #observed ~= #path then return false, "return_entry_changed" end
        for index, square in ipairs(path) do
            if observed[index] ~= square then return false, "return_entry_changed" end
        end
    end
    if idleRetreat then
        local destination = path[#path]
        local key, why = SC.ExpeditionRoute.stalledReturnPathKey(leader, destination, path, route)
        if not key then return false, why end
        local staged, stageReason = Expedition.stageRouteWaypoint(leader, entry.x, entry.y, entry.z)
        if not staged then return false, stageReason end
        local navigation = SC.Navigation
        if not navigation.cancel
            or navigation.cancel(leader, "expedition_idle_retreat_replaced") ~= true then
            Expedition.clearRouteWaypoint(leader)
            return false, "return_retreat_release_failed"
        end
        scout.stalledReturnReceipt = {
            actor = leader, source = path[1], destination = destination, path = path,
            corridor = route, threatLimit = threatLimit, expiresAt = now + 1500, hordePause = pause,
        }
        scout.waypointStagedAt = now
        scout.bestDistanceToWaypoint = distanceToPoint(leader, entry)
    else
        Expedition._clearRoadWaypoint(leader, "expedition_return_recovered")
    end
    route.recoveryEntry = entry
    scout.pause, scout.trailReturn, scout.walkingReturn = nil, nil, nil
    scout.roadRoute, scout.roadAvoidance = route, copyRoadAvoidance(route.avoidance)
    scout.road = SC.ExpeditionRoute.descriptor(route, "inbound")
    scout.replans, scout.lastProgressAt = 0, now
    scout.lastRoadRecoveryAt = now
    scout.lastStalledTarget, scout.firstPlanFailureAt, scout.lastPlanAt = nil, nil, nil
    scout.legPlan, scout.descent, scout.lastRoadFailure = nil, nil, nil
    if SC.GameplayUtil.diagnostic then
        SC.GameplayUtil.diagnostic("expedition-return-resume", leader,
            "action=resumed via=" .. (candidate and "observed_clear" or "hazard_detour")
                .. " entry=" .. entry.x .. ":" .. entry.y .. ":" .. entry.z
                .. " replaced_idle_retreat=" .. tostring(idleRetreat ~= nil))
    end
    return true, "returning"
end

function Expedition._pulseBlockedReturn(scout, pause, now)
    -- Older acknowledged holds have no way to distinguish Hold from an
    -- autonomous fallback. Keep those holds under the operator's authority.
    if pause.playerHold == true
        or (pause.playerHold == nil and pause.reported and pause.mode == "holding") then
        pause.recovery = nil
        return false
    end
    local leader = mission.leader.actor
    local state = pause.recovery
    if not state then
        local spread = 0
        for index = 1, #mission.leader.id do spread = spread + string.byte(mission.leader.id, index) end
        state = { nextAt = math.max(now + 3000 + (spread % 1000),
            (scout.lastRoadRecoveryAt or -math.huge) + 12000), failures = 0 }
        pause.recovery = state
    end
    if now < state.nextAt then return false end
    local idleRetreat = Expedition._heldRetreatPlanning(leader, state, now)
    if not Expedition._canReplaceRoadWaypoint(leader, now, idleRetreat) then
        state.clearRoute, state.clearPath, state.cursor, state.clearSince, state.clearAt = nil, nil, nil, nil, nil
        state.nextAt = now + 2000
        if SC.GameplayUtil.diagnostic then
            SC.GameplayUtil.diagnostic("expedition-return-recheck", leader,
                "action=deferred mode=" .. pause.mode .. " reason=return_movement_owned retry_ms=2000")
        end
        return false
    end
    local record = SC.Registry.byId(mission.leader.id)
    local senses = SC.Senses
    local snapshot = senses and senses.cached and senses.cached(leader, record and record.runtime)
    local issue
    if state.clearRoute and now >= state.clearDeadline then
        issue = "hazard_clearance_timeout"
    elseif state.clearRoute then
        local result, cursor, observedAt = SC.ExpeditionRoute.observeReturnClearance(
            leader, pause.hazard, state.clearPath, state.cursor, snapshot)
        state.cursor = cursor
        if result == "pending" or result == "clear" then
            if result == "clear" and state.clearSince == nil then
                state.clearSince, state.clearAt = now, observedAt
            elseif result == "clear" and now - state.clearSince >= 2500 and observedAt > state.clearAt then
                local resumed
                resumed, issue = Expedition._resumeBlockedReturn(scout, pause, now, state.clearRoute, snapshot, idleRetreat)
                if resumed then return true end
            end
            if issue == nil then
                state.nextAt = now + 25
                return false
            end
        end
        issue = issue or "hazard_clearance_unobserved"
    else
        local origin = SC.ExpeditionRoute.returnObservation(leader, snapshot, now)
        if origin then
            local resumed
            resumed, issue = Expedition._resumeBlockedReturn(scout, pause, now, nil, snapshot, idleRetreat)
            if resumed then return true end
        else
            issue = "return_entry_unobserved"
        end
        if origin and senses and senses.isCompleteObservation and senses.isCompleteObservation(snapshot, 1500)
            and distanceToPoint(leader, { x = pause.hazard.x, y = pause.hazard.y, z = 0 })
                + pause.hazard.radius + 2 <= snapshot.radius then
            local route = SC.ExpeditionRoute.plan(leader, scout.returnPoint, true)
            if route then
                local entry, _, path = SC.ExpeditionRoute.verifyReturnEntry(route, leader)
                if entry then
                    state.clearRoute, state.clearPath = route, path
                    state.nextAt = now + 25
                    state.clearDeadline = now + 6000
                end
            end
        end
        if state.clearRoute then return false end
    end
    state.clearRoute, state.clearPath, state.cursor, state.clearSince, state.clearAt = nil, nil, nil, nil, nil
    state.failures = math.min(state.failures + 1, 4)
    state.nextAt = now + math.min(30000, 4000 * 2 ^ (state.failures - 1))
    if SC.GameplayUtil.diagnostic then
        SC.GameplayUtil.diagnostic("expedition-return-recheck", leader,
            "action=deferred mode=" .. pause.mode .. " reason=" .. tostring(issue)
                .. " retry_ms=" .. tostring(state.nextAt - now))
    end
    return false
end

function Expedition._stalledReturnCandidates(scout, leader)
    local U = SC.GameplayUtil
    local rank = scout.returnIndex
    if rank == nil then rank = reachedTrailReturnIndex(leader, scout.trail) end
    local candidates, seen = {}, {}
    local failed = scout.walkingReturn and scout.walkingReturn.failed or {}
    for index = math.min(#scout.trail, (rank or 0) - 1), 1, -1 do
        local point = scout.trail[index]
        local distance = distanceToPoint(leader, point)
        if point.z == 0 and distance >= 3 and distance <= 12 then
            local key = point.x .. ":" .. point.y .. ":" .. point.z
            if not seen[key] and not failed[key] then
                seen[key] = true
                local square = U.gridSquare(point.x, point.y, point.z)
                if square and square:getRoom() == nil and U.isSquareFree(square) then
                    candidates[#candidates + 1] = { point = point, square = square, distance = distance,
                        trailIndex = index, key = key }
                end
            end
        end
    end
    table.sort(candidates, function(a, b)
        if a.distance == b.distance then return a.trailIndex < b.trailIndex end
        return a.distance < b.distance
    end)
    for index = #candidates, 5, -1 do candidates[index] = nil end
    return candidates
end

function Expedition._deferStalledReturn(state, now, reason)
    state.attempt = nil
    state.failures = math.min(state.failures + 1, 4)
    local delay = math.min(30000, 4000 * 2 ^ state.failures)
    state.nextAt = now + delay
    if SC.GameplayUtil.diagnostic then
        SC.GameplayUtil.diagnostic("expedition-return", mission.leader.actor,
            "action=stuck_recheck reason=" .. reason .. " retry_ms=" .. delay)
    end
    return false
end

function Expedition.stalledReturnReceiptFor(actor, destination)
    local scout = mission and mission.scout
    local receipt = scout and scout.stalledReturnReceipt
    if receipt and not mission.terminal and not mission.restoring and scout.phase == "inbound"
        and (receipt.shelterPause == nil and scout.pause == nil
            or scout.pause ~= nil and receipt.shelterPause == scout.pause and scout.pause.mode == "seeking_shelter")
        and mission.leader.actor == actor and receipt.actor == actor
        and (receipt.shelterPause or receipt.destination == destination) and mission.routeWaypoint ~= nil then
        local x, y, z = SC.GameplayUtil.position(destination)
        local target = mission.routeWaypoint
        if target.x == x and target.y == y and target.z == z then return receipt end
    end
end

function Expedition.rejectStalledReturnReceipt(actor, receipt, why)
    if Expedition.stalledReturnReceiptFor(actor, receipt.destination) ~= receipt then return end
    local scout = mission.scout
    local state = scout.stalledReturnRecovery
    local now = SC.GameplayUtil.nowMs()
    if receipt.shelterPause then
        Expedition._retryRecoveryShelter(scout, receipt.shelterPause, now, why or "shelter_route_unavailable")
        return
    end
    if receipt.hordePause then
        local pause = receipt.hordePause
        Expedition._clearRoadWaypoint(actor, "expedition_horde_entry_rejected")
        scout.pause = pause
        scout.roadAvoidance = copyRoadAvoidance(pause.hazard)
        useReachedTrailForReturn(scout, scout.roadAvoidance)
        local recovery = pause.recovery
        if recovery then
            recovery.clearRoute, recovery.clearPath, recovery.cursor = nil, nil, nil
            recovery.clearSince, recovery.clearAt, recovery.retreatAnchor = nil, nil, nil
            recovery.nextAt = now + 4000
        end
        if SC.GameplayUtil.diagnostic then
            SC.GameplayUtil.diagnostic("expedition-return-recheck", actor,
                "action=deferred mode=" .. pause.mode .. " reason=" .. tostring(why)
                    .. " retry_ms=4000")
        end
        return
    end
    if state then Expedition._deferStalledReturn(state, now, why or "receipt_rejected") end
    holdForReturnOrders(scout, why or "return_entry_rejected")
end

function Expedition._stageStalledReturn(scout, state, candidate, path, signature, threatLimit, now)
    local leader = mission.leader.actor
    local point = candidate.point
    local staged = Expedition.stageRouteWaypoint(leader, point.x, point.y, point.z)
    if staged ~= true then return false end
    state.paths[signature] = true
    state.attempt = nil
    scout.stalledReturnReceipt = {
        actor = leader, source = path[1], destination = candidate.square, path = path,
        corridor = candidate.corridor, threatLimit = threatLimit, expiresAt = now + 1500,
    }
    scout.pause = nil
    scout.roadRoute = candidate.road
    if candidate.road then
        candidate.road.recoveryEntry = copyPoint(point)
        scout.road = SC.ExpeditionRoute.descriptor(candidate.road, "inbound")
        scout.trailReturn = nil
    else
        scout.returnIndex = candidate.trailIndex
        scout.trailReturn = scout.travelMode == "road" and true or nil
    end
    scout.legPlan, scout.firstPlanFailureAt, scout.lastPlanFailure = nil, nil, nil
    scout.lastStalledTarget, scout.lastPlanAt, scout.returnRetryAt = nil, nil, nil
    scout.lastProgressAt, scout.waypointStagedAt = now, now
    scout.bestDistanceToWaypoint = distanceToPoint(leader, point)
    scout.replans = 0
    if SC.GameplayUtil.diagnostic then
        SC.GameplayUtil.diagnostic("expedition-return", leader,
            "action=stuck_resumed via=" .. (candidate.road and "road" or "breadcrumb")
                .. " entry=" .. candidate.key)
    end
    return true
end

function Expedition._pulseStalledReturn(scout, pause, now)
    if pause.playerHold == true or scout.phase ~= "inbound" or scout.kind == "home"
        or (scout.travelMode ~= "road" and scout.travelMode ~= "straight")
        or scout.vehicle and scout.vehicle.state ~= "abandoned"
        or scout.travelBudget and scout.legs >= scout.travelBudget.limit then return false end
    local leader, U = mission.leader.actor, SC.GameplayUtil
    local source = leader:getCurrentSquare()
    local _, _, z = U.position(source)
    if z ~= 0 then return false end
    local state = scout.stalledReturnRecovery
    if not state then
        state = { nextAt = now + 4000, failures = 0, paths = {} }
        scout.stalledReturnRecovery = state
    end
    if now < state.nextAt then return false end
    local route, nav = SC.ExpeditionRoute, SC.Navigation
    if not nav or not nav.beginPathSearch or not nav.resumePathSearch then return false end
    if not Expedition._canReplaceRoadWaypoint(leader, now) then
        return Expedition._deferStalledReturn(state, now, "return_movement_owned")
    end
    local record = SC.Registry.byId(mission.leader.id)
    local senses = SC.Senses
    local snapshot = senses and senses.cached and senses.cached(leader, record and record.runtime)
    if not route.returnObservation(leader, snapshot, now) then
        return Expedition._deferStalledReturn(state, now, "return_entry_unobserved")
    end
    local attempt = state.attempt
    if attempt and (attempt.source ~= source or now >= attempt.deadline) then
        return Expedition._deferStalledReturn(state, now, "return_entry_proof_expired")
    end
    local avoidance = scout.roadAvoidance or scout.road and scout.road.avoidance
    if not attempt then
        attempt = { source = source, candidates = Expedition._stalledReturnCandidates(scout, leader),
            index = 1, deadline = now + 12000 }
        state.attempt = attempt
    end
    local candidate = attempt.candidates[attempt.index]
    if not candidate and scout.travelMode == "road" and not attempt.triedRoad then
        attempt.triedRoad = true
        local fresh = route.plan(leader, scout.returnPoint, true, avoidance)
        if fresh then
            local point, _, _, square = route.loadedReturnEntry(fresh, leader)
            if point and square:getRoom() == nil then
                local key = point.x .. ":" .. point.y .. ":" .. point.z
                local failed = scout.walkingReturn and scout.walkingReturn.failed
                if not failed or not failed[key] then
                    candidate = { point = point, square = square, corridor = fresh, road = fresh, key = key }
                    attempt.candidates[attempt.index] = candidate
                end
            end
        end
    end
    if not candidate then
        return Expedition._deferStalledReturn(state, now, attempt.issue or "return_entry_no_alternative")
    end
    local perf = SC.Performance
    local frame = perf and perf.frameId and perf.frameId()
    if frame ~= nil and state.lastFrame == frame then return false end
    local quota, claim = 24, nil
    if perf and perf.claimUnits then quota, claim = perf.claimUnits("navigation", quota, false, true) end
    if quota <= 0 then return false end
    state.lastFrame = frame
    candidate.corridor = candidate.corridor or (avoidance and { avoidance = avoidance, points = {},
        index = 1, allowEscapeFromAvoidance = true })
    if not attempt.job then
        attempt.job = nav.beginPathSearch(source, candidate.square, snapshot, {
            actor = leader, action = "ordered_move", nodeBudget = 600, alternatives = false,
        })
    end
    local status, path, reason, _, _, used
    if attempt.job then status, path, reason, _, _, used = nav.resumePathSearch(attempt.job, quota) end
    if claim and perf.settleUnits then perf.settleUnits(claim, tonumber(used) or 0) end
    if status == "pending" then return false end
    attempt.job, attempt.index = nil, attempt.index + 1
    if status == "complete" then
        local signature, why = route.stalledReturnPathKey(leader, candidate.square, path, candidate.corridor)
        if signature and not state.paths[signature] then
            local living = 0
            for _, record in ipairs(mission.roster) do if alive(record) then living = living + 1 end end
            local threatLimit = math.max(2, living - 2)
            local safe, seenReason = route.returnEntryObserved(leader, path, snapshot, now, threatLimit)
            if safe and Expedition._stageStalledReturn(scout, state, candidate, path, signature, threatLimit, now) then
                return true
            end
            attempt.issue = seenReason or "return_entry_stage_rejected"
        else
            attempt.issue = why or "return_entry_already_attempted"
        end
    else
        attempt.issue = reason or "return_entry_unreachable"
    end
    return false
end

function Expedition._failRecoveryShelter(scout, pause, now, reason)
    local leader = mission.leader.actor
    local recovery = pause.shelterAttempt
    pause.shelterSurvey, pause.shelterRetries, pause.shelterRetryAt = nil, nil, nil
    Expedition._dropShelterProof(scout, pause)
    if not Expedition._isWalkingRoadPause(scout, pause) or not recovery then
        Expedition._clearRoadWaypoint(leader, "expedition_shelter_unreachable")
        pause.shelterTarget = nil
        pause.mode = "holding"
        return
    end
    local target = pause.shelterTarget
    if target then
        recovery.excluded[target.x .. ":" .. target.y .. ":" .. target.z] = true
    end
    if recovery.buildingId then recovery.excluded[recovery.buildingId] = true end
    Expedition._clearRoadWaypoint(leader, "expedition_shelter_unreachable")
    pause.shelterTarget = nil
    pause.mode = recovery.attempts < 2 and "seeking_shelter" or "holding"
    recovery.nextAt, recovery.bestDistance, recovery.lastProgressAt = now + 2000, nil, nil
    scout.replans, scout.legPlan, scout.lastStalledTarget, scout.firstPlanFailureAt = 0, nil, nil, nil
    if SC.GameplayUtil.diagnostic then
        SC.GameplayUtil.diagnostic("expedition-shelter-failed", leader,
            "action=" .. pause.mode .. " reason=" .. reason
                .. " attempts=" .. tostring(recovery.attempts))
    end
end

function Expedition._dropShelterProof(scout, pause)
    local proof = scout.stalledReturnReceipt
    if proof and proof.shelterPause == pause then scout.stalledReturnReceipt = nil end
end

-- A refused hand-off is not proof that the house is unreachable: the proof
-- can age during a fight, a shove can leave the leader off the route, or a
-- waypoint can be refused while a follower stands up. Survey again from where
-- the leader stands, after a short wait, at most this many times per house.
Expedition._shelterRetryLimit = 3
function Expedition._retryRecoveryShelter(scout, pause, now, reason)
    local retries = (tonumber(pause.shelterRetries) or 0) + 1
    if retries > Expedition._shelterRetryLimit then
        Expedition._failRecoveryShelter(scout, pause, now, reason)
        return false
    end
    local leader = mission.leader.actor
    local recovery = pause.shelterAttempt
    -- Staging counted this house as an attempt; staging it again counts again.
    if recovery and pause.shelterTarget then recovery.attempts = math.max(0, recovery.attempts - 1) end
    Expedition._clearRoadWaypoint(leader, "expedition_shelter_reverify")
    Expedition._dropShelterProof(scout, pause)
    pause.shelterTarget, pause.shelterSurvey = nil, nil
    pause.shelterRetries, pause.shelterRetryAt = retries, now + 1000
    if recovery then
        recovery.nextAt, recovery.bestDistance, recovery.lastProgressAt = now + 1000, nil, nil
    end
    if SC.GameplayUtil.diagnostic then
        SC.GameplayUtil.diagnostic("expedition-shelter-retry", leader,
            "reason=" .. tostring(reason) .. " retry=" .. retries)
    end
    return true
end

function Expedition._pollRecoveryShelter(pause, leader, excluded)
    local places = SC.ExpeditionPlaces
    if places and type(places.pollNearestLoadedShelter) == "function" then
        pause.shelterSurvey = pause.shelterSurvey or {}
        local shelter, reason, status = places.pollNearestLoadedShelter(
            leader, pause.hazard, excluded, pause.shelterSurvey)
        if status ~= "pending" then pause.shelterSurvey = nil end
        return shelter, reason, status
    end
    if places and type(places.nearestLoadedShelter) == "function" then
        return places.nearestLoadedShelter(leader, pause.hazard, excluded)
    end
    return nil, "shelter_unavailable"
end

function Expedition._stageRecoveryShelter(scout, pause, leader, shelter, now)
    local path = shelter.path
    if type(path) == "table" and #path >= 2 then
        if mission.routeWaypoint then Expedition._clearRoadWaypoint(leader, "expedition_shelter_verified") end
        if not Expedition.stageRouteWaypoint(leader, shelter.x, shelter.y, shelter.z) then return false end
        scout.stalledReturnReceipt = {
            actor = leader, source = path[1], destination = path[#path], path = path,
            shelterPause = pause, hazard = copyRoadAvoidance(pause.hazard), expiresAt = now + 1500,
            lastProgressAt = now, pathIndex = 1,
        }
        scout.legPlan, scout.firstPlanFailureAt, scout.lastPlanFailure = nil, nil, nil
        scout.lastProgressAt, scout.waypointStagedAt = now, now
        scout.bestDistanceToWaypoint = distanceToPoint(leader, shelter)
    end
    pause.shelterTarget = { x = shelter.x, y = shelter.y, z = shelter.z }
    scout.lastStalledTarget, scout.replans = nil, 0
    return true
end

function Expedition._seekRecoveryShelter(scout, pause, now)
    local leader = mission.leader.actor
    local recovery = pause.shelterAttempt
    if not recovery then
        recovery = { attempts = pause.shelterTarget and 1 or 0, excluded = {}, nextAt = now }
        pause.shelterAttempt = recovery
    end
    if now < recovery.nextAt then return pause.shelterTarget ~= nil end
    if not Expedition._canReplaceRoadWaypoint(leader, now) then return false end
    if not pause.shelterTarget then
        local shelter, reason, status = Expedition._pollRecoveryShelter(pause, leader, recovery.excluded)
        if status == "pending" then return false end
        if not shelter then
            -- No viable loaded cover is a valid place to hold. The road
            -- recheck remains active independently of the shelter search.
            recovery.attempts = 2
            Expedition._failRecoveryShelter(scout, pause, now, reason or "shelter_unavailable")
            return false
        end
        recovery.buildingId = shelter.buildingId
        if not Expedition._stageRecoveryShelter(scout, pause, leader, shelter, now) then
            Expedition._retryRecoveryShelter(scout, pause, now, "shelter_stage_failed")
            return false
        end
        recovery.attempts = recovery.attempts + 1
        if SC.GameplayUtil.diagnostic then
            SC.GameplayUtil.diagnostic("expedition-shelter-target", leader,
                "action=seek_shelter target=" .. shelter.x .. ":" .. shelter.y .. ":" .. shelter.z
                    .. " attempt=" .. tostring(recovery.attempts))
        end
    end
    recovery.nextAt = now + 250
    local proof = scout.stalledReturnReceipt
    if proof and proof.shelterPause == pause then return true end
    local distance = distanceToPoint(leader, pause.shelterTarget)
    if recovery.bestDistance == nil or recovery.bestDistance - distance >= 0.75 then
        recovery.bestDistance, recovery.lastProgressAt = distance, now
    elseif now - recovery.lastProgressAt >= 30000 then
        Expedition._failRecoveryShelter(scout, pause, now, "shelter_no_progress")
        return false
    end
    return true
end

local function zombiesBlockingWork(scout, work, now)
    local senses = SC.Senses
    if not senses or type(senses.cached) ~= "function" then return false end
    local fishing = work == "searching" and scout.search.request.category == "fish"
    local supplySearch = work == "searching" and not fishing and not scout.trapLine and not scout.forage
    for _, record in ipairs(mission.roster) do
        if alive(record) and (not fishing or record == mission.leader)
            and (work ~= "fuel_working" or record.id == scout.fuel.workerId) then
            local registered = SC.Registry.byId(record.id)
            local snapshot = senses.cached(record.actor, registered and registered.runtime)
            -- A fresh full scan has a time but gains a reflexTime only when
            -- the next immediate refresh runs. Either reading can block work.
            local observedAt = snapshot and (tonumber(snapshot.reflexTime) or tonumber(snapshot.time))
            local age = observedAt and now - observedAt
            if snapshot and snapshot.valid == true and age and age >= 0 and age <= 2000
                and (snapshot.threatCount or #(snapshot.threats or {})) > 0 then
                local canLoot = supplySearch and (snapshot.immediateCount or 0) == 0
                    and (snapshot.pressure or 0) < 1.5 and SC.Combat
                    and type(SC.Combat.onlyUnreachableThreats) == "function"
                    and SC.Combat.onlyUnreachableThreats(record.actor, snapshot, now)
                if not canLoot then return true end
            end
        end
    end
    return false
end

local function pollWorkSafety(scout, now)
    local preparing = scout.departurePreparation or scout.fishingPreparation
        or scout.wood and scout.wood.preparation or scout.fuel and scout.fuel.preparation
        or scout.trapLine and scout.trapLine.phase == "preparing"
    local work = preparing and "packing" or scout.phase
    if scout.pause or scout.fuel and scout.fuel.cleanupRequested
        or scout.departurePreparation and scout.departurePreparation.returnReason
        or not (preparing or work == "searching" or work == "wood_working" or work == "fuel_working") then
        scout.workSafetyHold, scout.workSafetyCheckAt = nil, nil
        return false
    end
    local hold = scout.workSafetyHold
    if hold and hold.work ~= work then
        scout.workSafetyHold, scout.workSafetyCheckAt, hold = nil, nil, nil
    end
    if now < (scout.workSafetyCheckAt or 0) then return hold and hold.blocked == true end
    scout.workSafetyCheckAt = now + 1000
    if not zombiesBlockingWork(scout, work, now) then
        if hold then
            hold.blocked = false
            if now - hold.lastBlockedAt >= 5000 then scout.workSafetyHold = nil end
        end
        return false
    end
    if not hold or now - hold.lastBlockedAt >= 5000 then
        hold = { work = work, reportAt = now + 120000 }
        scout.workSafetyHold = hold
    end
    hold.blocked, hold.lastBlockedAt = true, now
    if not hold.reported and now >= hold.reportAt then
        hold.reportAt = now + 30000
        local name = mission.leader.name or "Squad leader"
        local message = name .. ": Zombies nearby. Holding work until it's safe to resume."
        local player = transmitSquadNotice(message, "WORK-HOLD-")
        if player then
            hold.reported = true
            showSquadNotice(player, message)
        end
        if type(SC.GameplayUtil.diagnostic) == "function" then
            SC.GameplayUtil.diagnostic("expedition-work", mission.leader.actor,
                "action=safety_hold phase=" .. work .. " radio_receipt=" .. tostring(hold.reported == true))
        end
    end
    return true
end

function Expedition.trapLineRequestFor(actor)
    local scout = mission and mission.scout
    local line = scout and scout.trapLine
    if not line or not mission.leader or mission.leader.actor ~= actor or not alive(mission.leader)
        or mission.restoring or mission.terminal or mission.suspended or mission.technicalIssue
        or scout.pause or line.pendingReturn or not SC.TrapLineWork
        or scout.workSafetyHold and scout.workSafetyHold.blocked then return nil end
    if line.phase == "preparing" and (scout.phase == "outbound" or scout.phase == "walking_to_car") then
        if not scout.departurePreparation or not scout.departurePreparation.returnReason then return line end
    elseif line.phase == "working" and scout.phase == "searching" then
        if not Expedition.supportActiveFor(actor) and scoutFollowersNearLeader() then return line end
    end
end

function Expedition.updateTrapLine(actor, player, runtime)
    local line = Expedition.trapLineRequestFor(actor)
    if not line then return false, "trap_line_work_inactive" end
    local work, scout = SC.TrapLineWork, mission.scout
    local handled, reason, completed
    if line.phase == "preparing" then
        handled, reason, completed = work.prepare(actor, line, mission)
        if completed == true then
            line.phase = "outbound"
            Expedition._syncDeparturePreparation(mission)
            if not scout.departurePreparation then
                local worldHour = scoutWorldHour()
                if worldHour and scout.departureHour and scout.turnHomeAtHour then
                    scout.turnHomeAtHour = worldHour + scout.turnHomeAtHour - scout.departureHour
                end
                scout.departureHour, scout.travelBudget = worldHour or scout.departureHour, nil
                scout.trail = { { x = math.floor(actor:getX()), y = math.floor(actor:getY()),
                    z = math.floor(actor:getZ()) } }
                announceDeparture(mission)
            end
        end
    elseif line.phase == "working" then
        handled, reason, completed = work.update(actor, line, mission, player, runtime)
        if completed == true then
            startReturnFromSite(scout, reason or "trap_line_work_finished")
        end
    end
    mission.trapLineStatus = reason
    return true, reason or (handled and "trap_line_working" or "trap_line_waiting")
end

function Expedition.forageRequestFor(actor)
    local scout = mission and mission.scout
    if not scout or not scout.forage or scout.phase ~= "searching" or scout.pause
        or scout.returnRequested or scout.forageReturn or mission.restoring or mission.suspended
        or mission.terminal or mission.technicalIssue or not SC.ForageExpedition
        or scout.workSafetyHold and scout.workSafetyHold.blocked or Expedition.supportActiveFor(actor) then
        return nil
    end
    local member = missionRecordForActor(actor)
    if member and alive(member) and (not mission.survivors or mission.survivors[member.id]) then return scout end
end

local function appendDecisionCandidate(candidates, kind, detail)
    candidates = candidates or {}
    candidates[#candidates + 1] = { kind = kind, detail = detail }
    return candidates
end

function Expedition.decisionCandidates(context)
    local expedition = SC.Expedition
    local actor = context.actor
    local candidates
    local force = expedition.forceEntryRequestFor and expedition.forceEntryRequestFor(actor)
    if force then candidates = appendDecisionCandidate(candidates, "expedition_force_entry", force) end
    local fuel = type(expedition.fuelRequestFor) == "function" and expedition.fuelRequestFor(actor)
    if fuel then candidates = appendDecisionCandidate(candidates, "expedition_fuel", fuel) end
    local trapLine = expedition.trapLineRequestFor and expedition.trapLineRequestFor(actor)
    if trapLine then candidates = appendDecisionCandidate(candidates, "expedition_trap_line", trapLine) end
    local forage = expedition.forageRequestFor and expedition.forageRequestFor(actor)
    if forage then candidates = appendDecisionCandidate(candidates, "expedition_forage", forage) end
    local departure = type(expedition.departurePreparationFor) == "function"
        and expedition.departurePreparationFor(actor) or nil
    local woodPreparation = type(expedition.woodPreparationFor) == "function"
        and expedition.woodPreparationFor(actor) or nil
    local woodRequest = type(expedition.woodRequestFor) == "function"
        and expedition.woodRequestFor(actor) or nil
    if woodPreparation then
        candidates = appendDecisionCandidate(candidates, "wood_preparation", woodPreparation)
    elseif woodRequest then
        candidates = appendDecisionCandidate(candidates, "wood", woodRequest)
    end
    local preparation = type(expedition.fishingPreparationFor) == "function"
        and expedition.fishingPreparationFor(actor) or nil
    if preparation then
        candidates = appendDecisionCandidate(candidates, "fishing_preparation", preparation)
    elseif type(expedition.fishingRequestFor) == "function" then
        local request = expedition.fishingRequestFor(actor)
        if request then candidates = appendDecisionCandidate(candidates, "fishing", request) end
    end
    if departure and not woodPreparation and not preparation and not fuel and not trapLine and not forage then
        candidates = appendDecisionCandidate(candidates, "departure_preparation", departure)
    end
    return candidates
end

function Expedition._stopForageWork(active, reason)
    local scout = active and active.scout
    if not scout or not scout.forage then return true end
    for _, member in ipairs(active.roster) do
        if member.actor then
            local stopped, why = SC.ForageExpedition.stop(scout, member.actor, reason)
            if stopped ~= true then return false, why end
        end
    end
    return true
end

function Expedition._noteForage(scout, status, gains)
    local site = scout.forage.site
    Expedition.noteMapVisit(scout, {
        task = "forage", siteId = site.id, at = site.anchor, label = site.label,
        status = status, facts = { focus = scout.forage.focus },
    }, gains)
end

function Expedition._recordForage(actor, report, at)
    local scout = Expedition.forageRequestFor(actor)
    local member = scout and missionRecordForActor(actor)
    if not member then return false end
    local inventory = SC.GameplayUtil.inventory(actor)
    local kept = 0
    for _, item in ipairs(report.items) do
        if SC.GameplayUtil.inventoryContains(inventory, item) then
            local id = SC.GameplayUtil.itemStableId(item, false)
            scout.search.acquisitions[#scout.search.acquisitions + 1] = {
                id = id, itemType = SC.GameplayUtil.itemType(item), memberId = member.id, source = copyPoint(at),
            }
            kept = kept + 1
        end
    end
    scout.forage.discarded = scout.forage.discarded + report.discarded
    scout.search.lastAcquisitionAt = SC.GameplayUtil.nowMs()
    Expedition._noteForage(scout, "worked", { itemsTaken = kept, poisonDiscarded = report.discarded })
    SC.GameplayUtil.diagnostic("expedition-forage", actor,
        "action=picked trip=" .. mission.radioSession .. " kept=" .. kept .. " discarded=" .. report.discarded)
    return true
end

function Expedition.cancelForage(actor, reason)
    local scout = mission and mission.scout
    if not scout or not scout.forage then return true end
    return SC.ForageExpedition.stop(scout, actor, reason)
end

function Expedition.updateForage(actor, player)
    local scout = Expedition.forageRequestFor(actor)
    if not scout then return false, "forage_work_inactive" end
    return SC.ForageExpedition.update(actor, scout, mission.radioSession, player,
        Expedition.forageRequestFor, Expedition._recordForage)
end

local function beginSearchAtSite(scout, now)
    local worldHour = scoutWorldHour()
    if worldHour == nil then
        mission.technicalIssue = { reason = "search_clock_unavailable" }
        return false
    end
    scout.search.startedHour = worldHour
    local carriersNeeded = math.min(#mission.roster,
        scout.search.request.quantity)
    scout.search.deadlineHour = worldHour
        + ((scout.search.request.category == "fish" or scout.trapLine or scout.forage) and 2 or SEARCH_HOURS)
        + 0.25 * math.max(0, carriersNeeded - 1)
    if scout.search.request.category ~= "fish" and scout.site
        and SC.Encounter and type(SC.Encounter.siteDiscoverySeconds) == "function" then
        local seconds = SC.Encounter.siteDiscoverySeconds(mission.leader.actor,
            { x = scout.destination.x, y = scout.destination.y, z = scout.destination.z,
                buildingId = scout.site.id })
        local gameTime = type(getGameTime) == "function" and getGameTime()
        local minutes = gameTime and tonumber((SC.GameplayUtil.call(gameTime, "getMinutesPerDay"))) or 60
        if not minutes or minutes ~= minutes or minutes <= 0 then minutes = 60 end
        if type(seconds) == "number" and seconds == seconds and seconds > 0 then
            scout.search.deadlineHour = scout.search.deadlineHour + math.min(600, seconds) * 24 / (minutes * 60)
        end
    end
    if scout.turnHomeAtHour then
        scout.search.deadlineHour = math.min(scout.search.deadlineHour, scout.turnHomeAtHour)
    end
    scout.phase = "searching"
    if scout.forage then Expedition._noteForage(scout, "observed") end
    if scout.trapLine then scout.trapLine.phase = "working" end
    scout.siteEntryTarget = nil
    scout.siteEntryCandidates = nil
    scout.siteEntryStartedAt = nil
    scout.siteEntryPortals, scout.siteEntryPortalIndex, scout.siteEntryRejected = nil, nil, nil
    scout.siteEntrySurvey, scout.nextSiteEntryScanAt = nil, nil
    scout.siteEntryPortalsExhausted, scout.siteEntryBashPermitted = nil, nil
    scout.siteEntryPortalProgressAt, scout.siteEntryPortalDistance = nil, nil
    if mission.routeWaypoint ~= nil then
        Expedition.clearRouteWaypoint(mission.leader.actor)
    end
    if type(SC.GameplayUtil.diagnostic) == "function" then
        SC.GameplayUtil.diagnostic("expedition-site-search", mission.leader.actor,
            "action=first_search site=" .. tostring(scout.site and scout.site.id)
                .. " category=" .. tostring(scout.search.request.category)
                .. " requested=" .. tostring(scout.search.request.quantity))
    end
    return true
end

local function woodNight()
    return not SC.ExpeditionWood.outsideWorkAllowed()
end

function Expedition.campEntryFor(actor)
    return mission and mission.leader.actor == actor and mission.scout
        and mission.scout.campEntry == mission.routeWaypoint and mission.routeWaypoint ~= nil
end

function Expedition._atMarkedArrival(value, camp)
    local x, y, z = SC.GameplayUtil.position(value)
    return x ~= nil and z ~= nil and math.abs(z - camp.core.z) <= 0.2
        and x >= camp.x1 and x < camp.x2 + 1 and y >= camp.y1 and y < camp.y2 + 1
        and math.abs(x - camp.core.x) <= 12 and math.abs(y - camp.core.y) <= 12
end

function Expedition._sameReturnCamp(current, camp)
    return current and current.id == camp.id and SC.GameplayUtil.sameSquare(current.core, camp.core)
        and current.x1 == camp.x1 and current.y1 == camp.y1
        and current.x2 == camp.x2 and current.y2 == camp.y2
end

function Expedition._remoteCamp(camp)
    local core = camp.core
    return { id = camp.id, core = core, arrival = {
        x1 = math.max(camp.x1, core.x - 12), y1 = math.max(camp.y1, core.y - 12),
        x2 = math.min(camp.x2, core.x + 12), y2 = math.min(camp.y2, core.y + 12), z = core.z,
    } }
end

function Expedition._remoteCampUnchanged(camp)
    local current = Expedition.plannedReturnCamp()
    if not mission or not mission.returnCamp
        or not Expedition._sameReturnCamp(current, mission.returnCamp) then return false end
    local expected = Expedition._remoteCamp(current)
    local a, b = expected.arrival, camp.arrival
    return expected.id == camp.id and SC.GameplayUtil.sameSquare(expected.core, camp.core)
        and a.x1 == b.x1 and a.y1 == b.y1 and a.x2 == b.x2 and a.y2 == b.y2 and a.z == b.z
end

function Expedition._campRoster(camp, now)
    if not Expedition._sameReturnCamp(Expedition.plannedReturnCamp(), camp) then
        return nil, "return_marked_camp_changed"
    end
    local actors, outside, waiting = {}, false, false
    local senses = SC.Senses
    for _, record in ipairs(mission.roster) do
        if mission.survivors == nil or mission.survivors[record.id] then
            local actor = record.actor
            if not actor then return nil, "return_member_unresolved" end
            if not actor:isDead() then
                if not alive(record) then return nil, "return_member_unresolved" end
                local seated, vehicle = SC.Vehicle.isNativeSeated(actor)
                if seated or vehicle then return nil, "car_team_still_seated" end
                local registered = SC.Registry.byId(record.id)
                local snapshot = senses and senses.cached and senses.cached(actor, registered and registered.runtime)
                local at = snapshot and (tonumber(snapshot.reflexTime) or tonumber(snapshot.time))
                if not at or now < at or now - at > 2000 or snapshot.valid ~= true then
                    waiting = true
                elseif snapshot.humanThreat or (snapshot.immediateCount or 0) > 0
                    or (snapshot.threatCount or #(snapshot.threats or {})) > 0
                    and not (SC.Combat and SC.Combat.onlyUnreachableThreats
                        and SC.Combat.onlyUnreachableThreats(actor, snapshot, now)) then
                    return nil, "return_camp_unsafe"
                end
                if not Expedition._atMarkedArrival(actor, camp) then outside = true end
                actors[#actors + 1] = actor
            else
                local ready, corpse = pcall(actor.isCorpseReady, actor)
                if not ready or corpse ~= true then return nil, "member_corpse_pending" end
            end
        end
    end
    if waiting then return nil, "return_camp_safety_check" end
    if outside then return nil, "return_member_not_assembled" end
    return actors
end

function Expedition.campRallyTargetFor(actor)
    if not mission or not mission.returnCamp or mission.scout.phase ~= "awaiting_player"
        or mission.scout.pause or not mission.members[actor] then return nil, false end
    if not mission.campRally or Expedition._atMarkedArrival(actor, mission.returnCamp) then return nil, true end
    return mission.campRally.goals[actor], true
end

function Expedition._stageCampRally(camp, now)
    local rally = mission.campRally
    if rally and now < rally.retryAt then return end
    local U, core = SC.GameplayUtil, camp.core
    local candidates, taken, goals = {}, {}, {}
    local hasGoal = false
    for x = math.max(camp.x1, core.x - 8), math.min(camp.x2, core.x + 8) do
        for y = math.max(camp.y1, core.y - 8), math.min(camp.y2, core.y + 8) do
            local square = U.gridSquare(x, y, core.z)
            if square and U.isSquareFree(square) then
                candidates[#candidates + 1] = { point = { x = x, y = y, z = core.z },
                    square = square, room = U.call(square, "getRoom") }
            end
        end
    end
    for _, record in ipairs(mission.roster) do
        if alive(record) then
            local key = U.squareKey(U.squareOf(record.actor))
            if key then taken[key] = true end
        end
    end
    for _, record in ipairs(mission.roster) do
        if alive(record) and not Expedition._atMarkedArrival(record.actor, camp) then
            local previous = rally and rally.goals[record.actor]
            local x, y = U.position(record.actor)
            local sourceRoom = U.call(U.squareOf(record.actor), "getRoom")
            local chosen, chosenKey, best = nil, nil, math.huge
            for _, candidate in ipairs(candidates) do
                local point, square = candidate.point, candidate.square
                local key = U.squareKey(square)
                local score = (point.x - x)^2 + (point.y - y)^2
                    + (candidate.room == sourceRoom and 0 or 10000)
                if score < best and not taken[key] and not (previous and U.sameSquare(point, previous))
                    and not U.safehouseBlocker(square, record.actor) then
                    chosen, chosenKey, best = point, key, score
                end
            end
            if chosenKey then taken[chosenKey] = true end
            goals[record.actor] = chosen or previous
            if goals[record.actor] then hasGoal = true end
        end
    end
    -- Let the ordinary 30-second path search finish before choosing a new
    -- stand. Nearest stands on the same side of the walls come first.
    mission.campRally = { goals = goals, retryAt = now + (hasGoal and 40000 or 2000) }
end

local function pulseHomecoming(scout, now)
    if now < (scout.nextHomecomingCheckAt or 0) then return end
    scout.nextHomecomingCheckAt = now + REUNION_CHECK_INTERVAL_MS
    local camp = mission.returnCamp
    if camp then
        local finished, reason = Expedition.finishAtPlayer(getSpecificPlayer(0), camp)
        if not finished then
            mission.returnHandoff = reason == "return_member_not_assembled" and "return_camp_assembling" or reason
            if reason == "return_member_not_assembled" then
                local leader, core = mission.leader.actor, camp.core
                if mission.routeWaypoint then Expedition.clearRouteWaypoint(leader) end
                -- A valid parking area can belong to another part of camp.
                -- Walk streamed legs to the core before surveying local stands.
                if scout.vehicle and scout.vehicle.state == "home_wait"
                    and distanceToPoint(leader, { x = core.x, y = core.y, z = scout.returnPoint.z }) > 24 then
                    scout.phase, scout.travelMode = "inbound", "straight"
                    scout.returnPoint = { x = core.x, y = core.y, z = scout.returnPoint.z }
                    scout.roadRoute, scout.road, scout.returnIndex, scout.trailReturn = nil, nil, nil, nil
                    scout.travelBudget, scout.legs, scout.replans = nil, 0, 0
                    mission.campRally = nil
                    ensureTravelBudget(scout, leader)
                else
                    Expedition._stageCampRally(camp, now)
                end
            else
                mission.campRally = nil
            end
        end
        return
    end
    if not scout.wood then
        Expedition.finishAtPlayer(getSpecificPlayer(0))
        return
    end
    local leader = mission.leader.actor
    local base = mission.homeBaseId and SC.BaseLife and SC.BaseLife.active()
    if base and base.id == mission.homeBaseId
        and not SC.BaseLife.isInside(leader) and not SC.BaseLife.isInside(leader, "parking") then
        -- The saved car door/parking target can be outside the marked area.
        -- Walk to a loaded square in camp before asking the player to reunite.
        local core = base.core
        local square = validPoint(core) and SC.GameplayUtil.gridSquare
            and SC.GameplayUtil.gridSquare(core.x, core.y, core.z)
        if not square or not SC.BaseLife.isInside(square) then
            mission.returnHandoff = "return_camp_entry_unavailable"
            return
        end
        local waypoint = scout.campEntry
        if not Expedition.campEntryFor(leader) or waypoint.x ~= core.x
            or waypoint.y ~= core.y or waypoint.z ~= core.z then
            local staged, reason = Expedition.stageRouteWaypoint(leader, core.x, core.y, core.z)
            if staged ~= true then
                mission.returnHandoff = reason or "return_camp_entry_unavailable"
                return
            end
            scout.campEntry = mission.routeWaypoint
        end
        mission.returnHandoff = "return_to_camp_for_delivery"
        return
    end
    if mission.routeWaypoint then Expedition.clearRouteWaypoint(leader) end
    scout.campEntry = nil
    homecomingRecord()
    local finished, reason = Expedition.finishAtPlayer(getSpecificPlayer(0))
    if not finished then mission.returnHandoff = reason end
end

local function nextWoodSite(scout)
    local wood = scout.wood
    if wood.version==2 then
        if #(wood.pendingLogs or {})>0 then return false end
        wood.cellResults=wood.cellResults or {}
        local id=wood.sites[wood.siteIndex].id
        wood.cellResults[id]=wood.cellResults[id] or wood.doneReason or "checked"
    end
    local index = wood.siteIndex + 1
    while index <= #wood.sites do
        local site = wood.sites[index]
        -- Drive candidates were bounded to this parked work area at dispatch.
        -- Retain the check when restoring an older or externally edited save.
        local car = activeWoodCar(scout)
        local stop = car and car.siteStop
        if not stop or math.sqrt((site.anchor.x - stop.x)^2
                + (site.anchor.y - stop.y)^2) <= 64 then
            if not SC.ExpeditionWood.nextSite(wood) then return false end
            wood.siteIndex = index
            scout.destination = copyPoint(site.anchor)
            scout.phase, scout.roadRoute, scout.road = "outbound", nil, nil
            scout.lastPlanAt, scout.lastStalledTarget = nil, nil
            scout.woodCellProgressAt,scout.woodCellPosition=nil,nil
            if wood.version==2 then scout.travelBudget,scout.legs=nil,0 end
            scout.replans, scout.firstPlanFailureAt = 0, nil
            if mission.routeWaypoint then Expedition.clearRouteWaypoint(mission.leader.actor) end
            if scout.travelMode == "road" then
                local route = SC.ExpeditionRoute.plan(mission.leader.actor, scout.destination)
                if route and SC.ExpeditionRoute.verifyEntry(route, mission.leader.actor) then
                    scout.roadRoute = route
                    scout.road = SC.ExpeditionRoute.descriptor(route, "outbound")
                else
                    if wood.version==2 then wood.cellResults[site.id]="inaccessible" end
                    index = index + 1
                    wood.siteIndex = index - 1
                end
            end
            if scout.travelMode ~= "road" or scout.roadRoute then return true end
        else index = index + 1 end
    end
    return false
end

function Expedition._releaseSiteApproachSurvey(scout, now, exhausted)
    local pendingAt = scout.siteApproachPendingAt
    if pendingAt and exhausted then
        -- A survey that used all its slices without an answer is failure
        -- time. Otherwise a leader who never stands still never gives up.
        scout.siteApproachFailureAt = math.min(scout.siteApproachFailureAt or pendingAt, pendingAt)
    elseif pendingAt and scout.siteApproachFailureAt then
        -- Time spent checking a live route does not count as confirmed failure.
        scout.siteApproachFailureAt = scout.siteApproachFailureAt + math.max(0, now - pendingAt)
    end
    scout.siteApproachSurvey, scout.siteApproachPendingAt = nil, nil
end

function Expedition._pulseSiteApproach(scout, actor, now)
    local siteDistance = distanceToPoint(actor, scout.destination)
    if siteDistance > 18 then
        if scout.siteApproachSurvey then Expedition._releaseSiteApproachSurvey(scout, now) end
        return false
    end
    if scout.siteApproachSurvey or now >= (scout.nextSiteCheckAt or 0) then
        local places = SC.ExpeditionPlaces
        local approach, reason, status
        if places and type(places.pollLoadedSiteApproach) == "function" then
            scout.siteApproachSurvey = scout.siteApproachSurvey or {}
            approach, reason, status = places.pollLoadedSiteApproach(scout.site.id, actor, scout.siteApproachSurvey)
            if status == "pending" then
                scout.siteApproachPendingAt = scout.siteApproachPendingAt or now
                return siteDistance <= 4
            end
        elseif places and type(places.loadedSiteApproach) == "function" then
            approach, reason = places.loadedSiteApproach(scout.site.id, actor)
        else
            reason = "place_approach_unavailable"
        end
        Expedition._releaseSiteApproachSurvey(scout, now, reason == "approach_survey_exhausted")
        scout.nextSiteCheckAt = now + 3000
        if approach then
            scout.destination = { x = approach.x, y = approach.y, z = approach.z }
            if scout.roadRoute then
                scout.roadRoute.goal = copyPoint(scout.destination)
                scout.road.goal = copyPoint(scout.destination)
            end
            scout.siteApproachConfirmed = true
            scout.siteApproachFailureAt = nil
            scout.lastPlanFailure, scout.firstPlanFailureAt = nil, nil
            return false
        end
        scout.lastPlanFailure = reason or "approach_no_loaded_path"
        scout.siteApproachFailureAt = scout.siteApproachFailureAt or now
    end
    if siteDistance <= 4 then
        if scout.siteApproachFailureAt and now - scout.siteApproachFailureAt >= 30000 then
            startReturnFromSite(scout, "site_unreachable")
        end
        return true
    end
    return false
end

function Expedition._reconcileTrapLineCamp(scout, now)
    local camp, line = mission.returnCamp, scout.trapLine
    if not camp or not line then return false end
    local persistence = SC.Persistence
    if persistence and persistence.restoreStatus and persistence.restoreStatus() ~= true then return false end
    if now < (scout.nextTrapCampCheckAt or 0) then return scout.trapCampChanging == true end
    scout.nextTrapCampCheckAt = now + 1000
    local current = Expedition.plannedReturnCamp()
    scout.trapCampChanging = nil
    if Expedition._sameReturnCamp(current, camp) then return false end

    local base = SC.BaseLife.active()
    if not current and base and base.id == mission.homeBaseId then return false end
    scout.trapCampChanging = true
    local point
    if current and current.id == mission.homeBaseId then
        point = { x = current.core.x, y = current.core.y, z = scout.returnPoint.z }
        if travelBudgetPhase(scout) == "outbound" and not line.pendingReturn
            and SC.ExpeditionForests.trapLineOutsideCamp(base, line.anchor.x, line.anchor.y) then
            mission.returnCamp, scout.returnCamp, scout.returnPoint = current, current, point
            if scout.vehicle then scout.vehicle.home = copyPoint(point) end
            scout.trapCampChanging = nil
            return false
        end
    else
        -- The original camp was abandoned. Reunite with the actual primary
        -- player while keeping the old base ID on any exact return receipts.
        current = nil
        local player = getSpecificPlayer(0)
        point = player and { x = math.floor(player:getX()), y = math.floor(player:getY()),
            z = scout.returnPoint.z } or nil
        if not validPoint(point) then return true end
    end
    local ready
    if not current and scout.vehicle and scout.vehicle.state ~= "abandoned" then
        mission.returnCamp = nil
        ready = SC.ExpeditionCar.releaseTrapLineCarForReunion(mission)
        if not ready then mission.returnCamp = camp end
    else
        ready = startReturnFromSite(scout, line.pendingReturn or scout.search.endReason or "trap_line_camp_changed")
    end
    if not ready then return true end
    mission.returnCamp, scout.returnCamp, scout.returnPoint = current, current, point
    if current and scout.vehicle then scout.vehicle.home = copyPoint(point) end
    mission.returnHandoff, mission.campRally = nil, nil
    scout.returnRetryAt, scout.travelBudget, scout.trapCampChanging = nil, nil, nil
    scout.legs = 0
    if not current then mission.trapLineStatus = "trap_line_camp_changed" end
    return true
end

function Expedition._resumeForageReturn(scout, now)
    local accepted = startReturnFromSite(scout, scout.forageReturn)
    if not accepted and scout.vehicle and SC.ExpeditionCar then
        SC.ExpeditionCar.pulse(mission, now, scoutWorldHour())
    end
end

function Expedition._pulseForage(scout, worldHour)
    local crew = {}
    for _, member in ipairs(mission.roster) do if alive(member) then crew[#crew + 1] = member end end
    local reason = SC.ForageExpedition.weatherReason(mission.leader.actor)
        or (worldHour >= scout.search.deadlineHour and "search_deadline")
        or SC.ForageExpedition.completion(scout, crew)
    if reason == "forage_site_empty" and type(getSpecificPlayer) == "function" then
        SC.ForagerWork.speakFind(mission.leader.actor, getSpecificPlayer(0), { empty = true })
    end
    if reason then startReturnFromSite(scout, reason) end
end

local function pulseScout()
    local scout = mission and mission.scout
    if scout == nil or mission.restoring or not alive(mission.leader) then return end
    if scout.kind == "home" and SC.HomeTrip.pulse(mission) then return end
    local now = SC.GameplayUtil.nowMs()
    if Expedition._reconcileTrapLineCamp(scout, now) then return end
    if scout.trapLine and scout.trapLine.pendingReturn then
        local accepted = startReturnFromSite(scout, scout.trapLine.pendingReturn)
        local car = scout.vehicle
        if not accepted and car and (car.state == "held" or car.state == "interrupted_by_load"
            or car.state == "fallback_unloading" or car.state == "boarding_rollback") then
            SC.ExpeditionCar.pulse(mission, now)
        end
        return
    end
    if scout.returnRouteHold == true then
        local actor = mission.leader.actor
        scout.pause = { mode = "holding", reason = "return_route_stuck",
            hazard = { x = math.floor(actor:getX()), y = math.floor(actor:getY()), radius = 1 },
            reported = false, playerHold = true }
        scout.returnRouteHold = nil
    end
    local workBlocked = pollWorkSafety(scout, now)
    if scout.fuel and (scout.fuel.cleanupRequested or scout.fuel.preparation) then
        if scout.fuel.emergency and scout.fuel.cleanupDeadline and now>=scout.fuel.cleanupDeadline then
            SC.ExpeditionFuel.stop(mission,"fuel_emergency_retreat")
            scout.fuel.warning="Emergency retreat: station generator shutdown could not be confirmed."
            scout.fuel.cleaned=true
        end
        if scout.fuel.cleaned then startReturnFromSite(scout,scout.fuel.endReason or "fuel_finished") end
        return
    end
    if scout.wood and scout.wood.pendingCarReturnReason and SC.ExpeditionCar then
        local reason = scout.wood.pendingCarReturnReason
        local car = scout.vehicle
        if not car or car.state == "abandoned" then
            scout.wood.pendingCarReturnReason = nil
            startReturnFromSite(scout, reason)
        elseif car.leg == "home" or car.state == "home_wait" then
            scout.wood.pendingCarReturnReason, scout.wood.pendingReturnReason = nil, nil
        else
            local accepted = SC.ExpeditionCar.requestReturn(mission, now, reason)
            if not accepted and not scout.wood.preparation
                and (car.state == "held" or car.state == "interrupted_by_load"
                    or car.state == "fallback_unloading" or car.state == "boarding_rollback"
                    or car.state == "unloading_site") then
                SC.ExpeditionCar.pulse(mission, now, scoutWorldHour())
            end
        end
        return
    end
    if scout.departurePreparation then
        Expedition._syncDeparturePreparation(mission)
        if scout.departurePreparation.returnReason then
            if scout.departurePreparation.returnReason == "called_off_nearby" then
                Expedition._requestReturn(scout.departurePreparation.returnReason)
            else
                startReturnFromSite(scout, scout.departurePreparation.returnReason)
            end
            return
        end
        if scout.arriveByHour and scoutWorldHour() and scoutWorldHour() >= scout.arriveByHour then
            startReturnFromSite(scout, "arrival_reserve_reached")
            return
        end
        return
    end
    if scout.wood and scout.wood.pendingReturnReason then
        startReturnFromSite(scout, scout.wood.pendingReturnReason)
        return
    end
    if scout.forageReturn then return Expedition._resumeForageReturn(scout, now) end
    if scout.fishingPreparation or scout.wood and scout.wood.preparation
        or scout.trapLine and scout.trapLine.phase == "preparing" then return end
    if scout.fuel and scout.vehicle and scout.vehicle.state=="parked_at_site" and scout.phase=="outbound" then
        scout.fuel.startedHour=scout.fuel.startedHour or scoutWorldHour()
        scout.phase="fuel_working"
        if mission.routeWaypoint then Expedition.clearRouteWaypoint(mission.leader.actor) end
        return
    end
    if scout.wood and scout.phase ~= "inbound" and scout.phase ~= "awaiting_player"
        and not (scout.vehicle and scout.vehicle.leg == "home") then
        if woodNight() then startReturnFromSite(scout, "wood_night") return end
    end
    -- Tree work exposes cutters and haulers on foot. Travel retains the
    -- established road-horde and vehicle safety policy, including protection
    -- while seated; ordinary roadside contacts must not cancel a car trip.
    if scout.wood and scout.phase == "wood_working" then
        local snapshot = squadRoadSnapshot(now)
        for _, threat in ipairs(snapshot and snapshot.threats or {}) do
            for _, member in ipairs(mission.roster) do
                if alive(member) and distanceToPoint(member.actor,
                        { x = threat.x, y = threat.y, z = 0 }) <= 20 then
                    startReturnFromSite(scout, "wood_unsafe")
                    return
                end
            end
        end
    end
    if mission.technicalIssue
        and mission.technicalIssue.reason == "scout_leg_limit" then
        if scout.travelBudget == nil then
            -- A pre-fix inbound hold spent its return allowance outbound.
            -- Clear the old hold, then initialize once below after rebuilding
            -- any saved road geometry from the leader's current position.
            mission.technicalIssue = nil
        elseif scout.phase == "inbound" then
            holdForReturnOrders(scout, "scout_leg_limit")
            return
        else
            mission.technicalIssue = nil
            startReturnFromSite(scout, "scout_leg_limit")
            return
        end
    end
    if mission.technicalIssue then
        if scout.phase ~= "inbound"
            or not recoverableInboundReason(mission.technicalIssue.reason)
            or now < (scout.returnRetryAt or 0) then return end
        retryInboundRoute(scout, now, mission.technicalIssue.reason)
    end
    if now < (scout.returnRetryAt or 0) then return end
    if scout.vehicle and SC.ExpeditionCar
        and SC.ExpeditionCar.pulse(mission, now, scoutWorldHour()) then
        return
    end
    if (scout.wood or mission.returnCamp) and scout.phase == "awaiting_player" and scout.pause == nil then
        pulseHomecoming(scout, now)
        return
    end
    local pushActive = scout.pushUntilHour ~= nil
        and (scoutWorldHour() or math.huge) < scout.pushUntilHour
    if scout.pushUntilHour ~= nil and not pushActive then
        scout.pushUntilHour = nil
    end
    local pause = scout.pause
    if pause ~= nil then
        local player = type(getSpecificPlayer) == "function"
            and getSpecificPlayer(0) or nil
        local playerNear = player ~= nil
            and distanceToPoint(mission.leader.actor, {
                x = math.floor(player:getX()),
                y = math.floor(player:getY()),
                z = math.floor(player:getZ()),
            }) <= 10
        if scout.phase == "inbound" and playerNear
            and scoutFollowersNearLeader() then
            local met = Expedition.finishAtPlayer(player)
            if met then return end
        end
        if pause.reason == "return_route_stuck" then
            -- Each arrival grants one fresh attempt (the player may have
            -- opened a door or cleared the stairs), never a loop while they
            -- simply stand there.
            if playerNear and pause.playerNear ~= true and pause.playerHold ~= true then
                retryInboundRoute(scout, now, "player_arrived", true)
                return
            end
            pause.playerNear = playerNear
        end
        if not pause.reported and now >= (pause.nextReportAt or 0) then
            pause.nextReportAt = now + 30000
            transmitBlockRequest()
        end
        if pause.mode == "sheltered" and not pause.shelterReported
            and now >= (pause.nextShelterReportAt or 0) then
            pause.nextShelterReportAt = now + 30000
            transmitBlockRequest(true)
        end
        if pause.reason == "return_route_stuck" and Expedition._pulseStalledReturn(scout, pause, now) then
            return
        end
        local walkingBlock = Expedition._isWalkingRoadPause(scout, pause)
        if walkingBlock and Expedition._pulseBlockedReturn(scout, pause, now) then return end
        if walkingBlock and pause.mode == "seeking_shelter" then
            if not Expedition._seekRecoveryShelter(scout, pause, now) then return end
        elseif pause.mode == "seeking_shelter" then
            if pause.shelterTarget == nil then
                if now < (pause.shelterRetryAt or 0) then return end
                local shelter, _, status = Expedition._pollRecoveryShelter(pause, mission.leader.actor)
                if status == "pending" then return end
                if shelter == nil then
                    pause.mode = "holding"
                    if type(SC.GameplayUtil.diagnostic) == "function" then
                        SC.GameplayUtil.diagnostic("expedition-road",
                            mission.leader.actor,
                            "action=shelter_unavailable holding=true")
                    end
                    return
                end
                if not Expedition._stageRecoveryShelter(scout, pause, mission.leader.actor, shelter, now) then
                    Expedition._retryRecoveryShelter(scout, pause, now, "shelter_stage_failed")
                    return
                end
                if type(SC.GameplayUtil.diagnostic) == "function" then
                    SC.GameplayUtil.diagnostic("expedition-road",
                        mission.leader.actor,
                        "action=seek_shelter target=" .. tostring(shelter.x)
                            .. "," .. tostring(shelter.y))
                end
            end
        else
            return
        end
    end
    -- A delayed street-data refresh must not suspend the player's return
    -- deadline. Check it before any transient road-reconstruction retry.
    if pause == nil and now >= (scout.nextReturnCheckAt or -math.huge)
        and (scout.turnHomeAtHour ~= nil or scout.arriveByHour ~= nil)
        and (scout.phase == "outbound" or scout.phase == "entering_site"
            or scout.phase == "observing"
            or scout.phase == "searching" or scout.phase == "wood_working") then
        scout.nextReturnCheckAt = now + 1000
        local worldHour = scoutWorldHour()
        if worldHour == nil then
            mission.technicalIssue = { reason = "expedition_clock_unavailable" }
            return
        end
        local returnReason
        if scout.turnHomeAtHour ~= nil
            and worldHour >= scout.turnHomeAtHour then
            returnReason = "return_time_reached"
        elseif scout.arriveByHour ~= nil
            and worldHour + estimatedReturnHours(scout,
                mission.leader.actor, worldHour) >= scout.arriveByHour then
            returnReason = "arrival_reserve_reached"
        end
        if returnReason ~= nil then
            local leader = mission.leader.actor
            if mission.routeWaypoint ~= nil then
                Expedition.clearRouteWaypoint(leader)
                local owner = SC.ActionSupervisor
                    and type(SC.ActionSupervisor.current) == "function"
                    and SC.ActionSupervisor.current(leader) or nil
                if owner == nil and SC.Navigation
                    and type(SC.Navigation.cancel) == "function" then
                    SC.Navigation.cancel(leader, "expedition_return_time")
                end
            end
            startReturnFromSite(scout, returnReason)
            return
        end
    end
    if scout.road ~= nil and scout.roadRoute == nil
        and scout.trailReturn ~= true
        and (scout.phase == "outbound" or scout.phase == "inbound") then
        if now < (scout.nextRoadRestartAt or 0) then return end
        local goal = scout.phase == "inbound"
            and scout.returnPoint or scout.destination
        local route, routeReason = SC.ExpeditionRoute.plan(
            mission.leader.actor, goal, true,
            scout.road.avoidance)
        if route == nil and routeReason == "DATA_NOT_READY" then
            scout.nextRoadRestartAt = now + 1000
            scout.lastRoadFailure = routeReason
            return
        end
        scout.nextRoadRestartAt = nil
        if route == nil then
            if scout.phase == "inbound" then
                useReachedTrailForReturn(scout, scout.road.avoidance)
                scout.lastRoadFailure = routeReason or "road_restart_replan_failed"
            else
                mission.technicalIssue = {
                    reason = routeReason or "road_restart_replan_failed" }
            end
            return
        end
        local entryReady, entryReason = SC.ExpeditionRoute.verifyEntry(
            route, mission.leader.actor)
        if not entryReady then
            if scout.phase == "inbound" then
                useReachedTrailForReturn(scout, scout.road.avoidance)
                scout.lastRoadFailure = entryReason
            else
                mission.technicalIssue = { reason = entryReason }
            end
            return
        end
        scout.roadRoute = route
        scout.road = SC.ExpeditionRoute.descriptor(route, scout.phase)
        scout.lastRoadFailure = nil
    end
    local wounded, woundedRecord, woundedHealth =
        squadNeedsWithdrawal(mission.roster)
    if wounded and (scout.phase == "outbound"
            or scout.phase == "entering_site"
            or scout.phase == "observing"
            or scout.phase == "searching" or scout.phase == "wood_working") then
        -- The expedition is optional; a bleeding or critically weak member
        -- turns the whole party home. Preserve a visible roadside hazard so
        -- the return planner does not simply retrace through the fight.
        if scout.roadRoute ~= nil then
            local leader = mission.leader.actor
            local snapshot = squadRoadSnapshot(now)
            local living = 0
            for _, record in ipairs(mission.roster) do
                if alive(record) then living = living + 1 end
            end
            scout.roadAvoidance = SC.ExpeditionRoute.visibleHorde(
                scout.roadRoute, leader, snapshot, living, now,
                math.max(2, living - 2))
        end
        if type(SC.GameplayUtil.diagnostic) == "function" then
            SC.GameplayUtil.diagnostic("expedition-squad", mission.leader.actor,
                "action=withdraw member=" .. tostring(woundedRecord.id)
                    .. " health=" .. tostring(math.floor(woundedHealth)))
        end
        startReturnFromSite(scout, "squad_wounded")
        return
    end
    local hazardRoute = scout.roadRoute
    if hazardRoute == nil and scout.phase == "inbound"
        and scout.trailReturn == true and scout.returnIndex ~= nil
        and scout.returnIndex >= 1
        and scout.trail[scout.returnIndex] ~= nil then
        hazardRoute = { points = { scout.trail[scout.returnIndex] },
            index = 1 }
    end
    if pause == nil and not pushActive and hazardRoute ~= nil
        and (scout.phase == "outbound" or scout.phase == "inbound")
        and now >= (scout.nextHordeCheckAt or 0) then
        scout.nextHordeCheckAt = now + 1000
        local leader = mission.leader.actor
        local snapshot = squadRoadSnapshot(now)
        local living = 0
        for _, record in ipairs(mission.roster) do
            if alive(record) then living = living + 1 end
        end
        local avoidance = SC.ExpeditionRoute.visibleHorde(
            hazardRoute, leader, snapshot, living, now,
            wounded and math.max(2, living - 2) or nil)
        local previous = scout.road and scout.road.avoidance
        if avoidance ~= nil and previous ~= nil
            and math.sqrt((avoidance.x - previous.x)^2
                + (avoidance.y - previous.y)^2)
                    <= math.max(avoidance.radius, previous.radius) + 4 then
            avoidance = nil
        end
        if avoidance ~= nil then
            -- Stop the old travel intent before planning around observed
            -- zombies. Combat and other urgent owners remain authoritative.
            if mission.routeWaypoint ~= nil then
                Expedition._clearRoadWaypoint(leader, "expedition_horde_detour")
            end
            local destination = scout.phase == "inbound"
                and scout.returnPoint or scout.destination
            local alternative, routeReason
            if (scout.hordeDetours or 0) < 3 then
                alternative, routeReason = SC.ExpeditionRoute.plan(
                    leader, destination, true, avoidance)
                if alternative ~= nil then
                    local entryReady, entryReason =
                        SC.ExpeditionRoute.verifyEntry(alternative, leader)
                    if not entryReady then
                        alternative = nil
                        routeReason = entryReason
                    end
                end
            else
                routeReason = "horde_detour_limit"
            end
            if alternative ~= nil then
                scout.roadRoute = alternative
                scout.trailReturn = nil
                scout.road = SC.ExpeditionRoute.descriptor(
                    alternative, scout.phase)
                scout.hordeDetours = (scout.hordeDetours or 0) + 1
                scout.lastStalledTarget = nil
                scout.firstPlanFailureAt = nil
                scout.replans = 0
            else
                blockForOrders(scout, avoidance,
                    scout.phase == "inbound" and "return_horde_blocked"
                        or "horde_no_safe_detour")
                scout.lastRoadFailure = routeReason or "horde_no_safe_detour"
            end
            return
        end
    end
    if scout.phase == "fuel_working" then
        mission.cohesionHold=nil
        if now>=(scout.nextFuelSafetyAt or 0) then
            scout.nextFuelSafetyAt=now+1000
            local unsafe=SC.ExpeditionWood.safety(mission.leader.actor,{snapshot=squadRoadSnapshot(now)})
            if unsafe then SC.ExpeditionFuel.requestReturn(mission,unsafe:gsub("^wood_","fuel_"),unsafe~="wood_night") end
        end
        if scout.turnHomeAtHour and scoutWorldHour()>=scout.turnHomeAtHour then
            SC.ExpeditionFuel.requestReturn(mission,"fuel_return_timer")
        end
        return
    end
    if scout.phase == "wood_working" then
        mission.cohesionHold = nil
        local status = SC.ExpeditionWood.status(scout.wood)
        if status.done then
            if (status.reason == "wood_forest_empty" or status.reason == "wood_forest_unloaded")
                and nextWoodSite(scout) then return end
            startReturnFromSite(scout, status.reason or "wood_finished")
        end
        return
    end
    if mission.cohesionHold ~= nil and not wounded then return end
    -- Scouting needs a fresh view of the destination, not a foot on its exact
    -- tile. A fence, window, or occupied approach can leave a safe exterior
    -- vantage nearby. Search still requires its actual building access.
    if scout.phase == "outbound" and scout.kind == "scout"
        and distanceToPoint(mission.leader.actor, scout.destination) <= 10 then
        scout.nearObservationSince = scout.nearObservationSince or now
        if now - scout.nearObservationSince >= 5000
            and now >= (scout.nextObservationCheckAt or 0) then
            scout.nextObservationCheckAt = now + 1000
            local worldHour = scoutWorldHour()
            local registered = SC.Registry.byId(mission.leader.id)
            local runtime = registered and registered.runtime
            local snapshot = SC.Senses and SC.Senses.cached
                and SC.Senses.cached(mission.leader.actor, runtime)
            if worldHour ~= nil and snapshot ~= nil
                and (tonumber(snapshot.immediateCount) or 0) == 0 then
                local observation = scoutSiteSnapshot(
                    mission.leader.actor, runtime, worldHour, now,
                    scout.site and scout.site.id or nil,
                    scout.destination)
                if observation and observation.status == "complete" then
                    scout.observation = observation
                    Expedition._noteMapScout(scout, observation)
                    startReturnFromSite(scout, "observed")
                    return
                end
            end
        end
    else
        scout.nearObservationSince = nil
    end
    -- Check a physical reunion even while the return waypoint is active.
    -- Its movement owner otherwise returns early for several seconds. The
    -- pulse runs every tick; a reunion does not need sight and access tests
    -- more often than twice a second.
    local player = type(getSpecificPlayer) == "function"
        and getSpecificPlayer(0) or nil
    local reunionDue = scout.phase == "inbound" and player ~= nil
        and (scout.wood ~= nil or scout.search ~= nil and scout.site ~= nil and scout.site.id ~= nil)
        and now >= (scout.nextReunionCheckAt or -math.huge)
    if reunionDue then
        scout.nextReunionCheckAt = now + REUNION_CHECK_INTERVAL_MS
    end
    local woodHome = reunionDue and scout.wood ~= nil and mission.homeBaseId ~= nil
        and SC.BaseLife and SC.BaseLife.active()
        and SC.BaseLife.active().id == mission.homeBaseId
        and (SC.BaseLife.isInside(mission.leader.actor)
            or SC.BaseLife.isInside(mission.leader.actor, "parking"))
        and (not scout.vehicle or scout.vehicle.state == "home_wait" or scout.vehicle.state == "abandoned")
    local searchSite = reunionDue and scout.search ~= nil and scout.site ~= nil
        and SC.ExpeditionPlaces and type(SC.ExpeditionPlaces.siteContainsPoint) == "function"
        and SC.ExpeditionPlaces.siteContainsPoint(scout.site.id,
            math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ()))
    if reunionDue and (woodHome or searchSite) and scoutFollowersNearLeader()
        and distanceToPoint(mission.leader.actor, {
            x = math.floor(player:getX()), y = math.floor(player:getY()),
            z = math.floor(player:getZ()),
        }) <= 10
        and playerMetSearchSquad(player, mission.leader.actor) then
        if woodHome then
            scout.phase = "awaiting_player"
            if mission.routeWaypoint then Expedition.clearRouteWaypoint(mission.leader.actor) end
            pulseHomecoming(scout, now)
            return
        end
        local finished = Expedition.finishAtPlayer(player)
        if finished then return end
    end
    -- Accept a physically reached camp stand near the core on the final leg.
    -- An interior waypoint can otherwise delay an already assembled crew.
    do
        local leader = mission.leader.actor
        if pause == nil and finalInboundLeg(scout) and not scout.wood and scout.kind ~= "home"
            and (not scout.vehicle or scout.vehicle.state == "abandoned")
            and scout.returnPoint and settledOnFloor(leader, scout.returnPoint.z)
            and distanceToPoint(leader, scout.returnPoint) <= 10
            and Expedition._returnCamp() and Expedition._atReturnCamp(leader)
            and scoutFollowersNearLeader() then
            local traversal = SC.NativeTraversalActions
            local crossing = traversal and traversal.activityStatus
                and traversal.activityStatus(leader, now) == "active"
            if not crossing then
                Expedition.clearRouteWaypoint(leader)
                scout.phase = "awaiting_player"
                if SC.GameplayUtil.diagnostic then
                    SC.GameplayUtil.diagnostic("expedition-return", leader, "action=camp_entry")
                end
                if mission.returnCamp then pulseHomecoming(scout, now)
                elseif player then Expedition.finishAtPlayer(player) end
                return
            end
        end
    end
    if mission.routeWaypoint ~= nil then
        local leader = mission.leader.actor
        local ladder = SC.LadderNavigation and SC.LadderNavigation.status(leader)
        if ladder and ladder.phase ~= "approach" then
            scout.lastProgressAt = now
            return
        end
        local shelterProof = scout.stalledReturnReceipt
        if shelterProof and shelterProof.shelterPause == pause and pause ~= nil then
            local navigation = SC.Navigation and SC.Navigation.peek and SC.Navigation.peek(leader)
            if navigation and navigation.path == shelterProof.path
                and navigation.pathIndex > shelterProof.pathIndex then
                shelterProof.pathIndex, shelterProof.lastProgressAt = navigation.pathIndex, now
            elseif now - shelterProof.lastProgressAt >= 30000
                and Expedition._canReplaceRoadWaypoint(leader, now) then
                Expedition._failRecoveryShelter(scout, pause, now, "shelter_no_progress")
            end
            return
        end
        -- A genuine survival errand can own a different navigation goal before
        -- it reaches a timed action. Keep its retained search through mission
        -- stall checks, rather than restarting a drinking/medical route.
        local decision = SC.Decision and type(SC.Decision.peek) == "function"
            and SC.Decision.peek(leader) or nil
        local survivalRoute = decision and (decision.current == "needs"
            or decision.current == "medical" or decision.current == "retreat")
            and now - (decision.lastHandledAt or -math.huge) <= 2000
        local navigation = survivalRoute and SC.Navigation
            and type(SC.Navigation.status) == "function" and SC.Navigation.status(leader) or nil
        if navigation and navigation.active and navigation.action ~= "ordered_move" then
            scout.lastProgressAt, scout.waypointStagedAt = now, now
            return
        end
        -- The expedition waypoint is on the far floor. Watch the walk to
        -- the near end until the native climb takes over.
        local movementGoal = ladder and ladder.intent.ladderExpedition and ladder.entry
            or mission.routeWaypoint
        local remaining = distanceToPoint(leader, movementGoal)
        if (scout.bestDistanceToWaypoint or math.huge) - remaining >= 0.75 then
            scout.bestDistanceToWaypoint = remaining
            scout.lastProgressAt = now
            scout.replans = 0
            return
        end
        if now - (scout.lastProgressAt or now) < 8000
            and now - (scout.waypointStagedAt or now) < 30000 then
            return
        end
        -- Navigation holds the actor still while a bounded search yields.
        -- Restarting it at eight seconds discards its frontier before it can
        -- finish or fall back to a native path. Retain the existing absolute
        -- thirty-second waypoint ceiling even if a planner stops advancing.
        if now - (scout.waypointStagedAt or now) < 30000
            and SC.Navigation and type(SC.Navigation.status) == "function" then
            local navigation = SC.Navigation.status(leader)
            -- Recovery takes precedence over planning in status.phase. The
            -- retained search age, rather than that display phase, proves
            -- that Navigation still owns a bounded ordered-move search.
            if navigation and navigation.active == true
                and navigation.action == "ordered_move"
                and type(navigation.pathSearchAgeMs) == "number"
                and navigation.pathSearchAgeMs >= 0 and navigation.pathSearchAgeMs < 30000 then
                scout.lastProgressAt = now
                return
            end
        end
        -- Smashing, clearing and climbing a window can hold the leader on the
        -- approach square longer than the walking stall interval. Keep the
        -- current portal waypoint while native traversal owns the actor;
        -- replanning here chooses a second window before the first is used.
        local traversal = SC.NativeTraversalActions
        if traversal and type(traversal.activityStatus) == "function" then
            local phase, _, _, _, record = traversal.activityStatus(leader, now)
            if phase == "active" then
                scout.lastProgressAt = now
                return
            end
            if record and record.phase == "completed"
                and (record.finishedAt or 0)
                    > (scout.lastTraversalCompletionAt or 0) then
                scout.lastTraversalCompletionAt = record.finishedAt
                scout.lastProgressAt = now
                return
            end
        end
        local owner = SC.ActionSupervisor
            and type(SC.ActionSupervisor.current) == "function"
            and SC.ActionSupervisor.current(leader) or nil
        if owner ~= nil then return end
        if scout.activeReturnLeg and scout.phase == "inbound"
            and pause == nil and not survivalRoute then
            Expedition._rememberReturnStall(scout.activeReturnLeg, leader, mission.routeWaypoint, now)
        end
        if scout.roadRoute ~= nil
            and SC.ExpeditionRoute.skipLane(scout.roadRoute) then
            scout.lastStalledTarget = nil
            Expedition.clearRouteWaypoint(leader)
            if SC.Navigation and type(SC.Navigation.cancel) == "function" then
                SC.Navigation.cancel(leader, "road_lane_unreachable")
            end
            return
        end
        scout.replans = (scout.replans or 0) + 1
        if scout.replans > 5 then
            if pause ~= nil and pause.mode == "seeking_shelter" then
                Expedition._clearRoadWaypoint(leader, "expedition_shelter_stalled")
                Expedition._failRecoveryShelter(scout, pause, now, "shelter_waypoint_stalled")
            elseif scout.phase == "outbound" then
                Expedition.clearRouteWaypoint(leader)
                if scout.wood and scout.wood.version==2 then
                    scout.wood.doneReason="inaccessible"
                    if nextWoodSite(scout) then return end
                end
                if SC.Navigation and type(SC.Navigation.cancel) == "function" then
                    SC.Navigation.cancel(leader, "scout_road_stall_return")
                end
                scout.replans = 0
                startReturnFromSite(scout, scout.travelMode == "road"
                    and "road_path_unreachable"
                    or "straight_path_unreachable")
            elseif scout.phase == "entering_site" then
                scout.siteEntryIndex = (scout.siteEntryIndex or 1) + 1
                scout.siteEntryTarget = nil
                scout.replans = 0
                Expedition.clearRouteWaypoint(leader)
            else
                -- Repeated contact at one road segment may keep Combat in
                -- charge even though the leader cannot advance west. Try a
                -- different street around the visible contact before ending
                -- an inbound mission in a permanent technical hold.
                local rerouted = false
                local stallAvoidance = scout.road and scout.road.avoidance
                if scout.roadRoute ~= nil
                    and (scout.hordeDetours or 0) < 3 then
                    local snapshot = squadRoadSnapshot(now)
                    local living = 0
                    for _, record in ipairs(mission.roster) do
                        if alive(record) then living = living + 1 end
                    end
                    local avoidance = SC.ExpeditionRoute.visibleHorde(
                        scout.roadRoute, leader, snapshot, living, now, 0)
                    if pushActive then avoidance = nil end
                    if avoidance then
                        stallAvoidance = avoidance
                        local route = SC.ExpeditionRoute.plan(
                            leader, scout.returnPoint, true, avoidance)
                        local ready = route and SC.ExpeditionRoute.verifyEntry(
                            route, leader)
                        if ready then
                            Expedition.clearRouteWaypoint(leader)
                            if SC.Navigation
                                and type(SC.Navigation.cancel) == "function" then
                                SC.Navigation.cancel(leader,
                                    "scout_combat_stall_detour")
                            end
                            scout.roadRoute = route
                            scout.trailReturn = nil
                            scout.road = SC.ExpeditionRoute.descriptor(
                                route, "inbound")
                            scout.hordeDetours = (scout.hordeDetours or 0) + 1
                            scout.replans = 0
                            scout.lastProgressAt = now
                            rerouted = true
                        end
                    end
                end
                if not rerouted then
                    if stallAvoidance ~= nil then
                        blockForOrders(scout, stallAvoidance,
                            "return_horde_blocked")
                    elseif scout.roadRoute ~= nil then
                        Expedition.clearRouteWaypoint(leader)
                        if SC.Navigation and type(SC.Navigation.cancel) == "function" then
                            SC.Navigation.cancel(leader, "scout_trail_return")
                        end
                        useReachedTrailForReturn(scout, stallAvoidance)
                        scout.lastRoadFailure = "scout_stall_replan_limit"
                    else
                        retryInboundRoute(scout, now,
                            "scout_stall_replan_limit")
                    end
                end
            end
            return
        end
        scout.lastStalledTarget = copyPoint(mission.routeWaypoint)
        if pause and Expedition._isWalkingRoadPause(scout, pause) then
            Expedition._clearRoadWaypoint(leader, "expedition_shelter_stalled")
        else
            Expedition.clearRouteWaypoint(leader)
            if SC.Navigation and type(SC.Navigation.cancel) == "function" then
                SC.Navigation.cancel(leader, "scout_stalled")
            end
        end
    end
    if scout.phase == "outbound" and scout.site ~= nil
        and scout.siteApproachConfirmed ~= true
        and Expedition._pulseSiteApproach(scout, mission.leader.actor, now) then return end
    if scout.phase == "observing" then
        scout.observingSince = scout.observingSince or now
        local elapsed = now - scout.observingSince
        if elapsed < 5000 then return end
        if now < (scout.nextObservationCheckAt or 0) then return end
        scout.nextObservationCheckAt = now + 1000
        local worldHour = scoutWorldHour()
        if worldHour == nil then
            if elapsed >= 30000 then
                mission.technicalIssue = { reason = "scout_clock_unavailable" }
            end
            return
        end
        local registered = SC.Registry.byId(mission.leader.id)
        local observation, observationReason = scoutSiteSnapshot(
            mission.leader.actor, registered and registered.runtime,
            worldHour, now, scout.site and scout.site.id or nil,
            scout.destination)
        scout.observationReason = observationReason
        if observation == nil and elapsed < 30000 then return end
        scout.observation = observation or {
            status = "unavailable",
            at = { x = math.floor(mission.leader.actor:getX()),
                y = math.floor(mission.leader.actor:getY()),
                z = math.floor(mission.leader.actor:getZ()) },
            worldHour = worldHour, scannedSquares = 0,
            visibleSquares = 0,
        }
        if observation ~= nil and observation.status ~= "complete"
            and elapsed < 30000 then return end
        Expedition._noteMapScout(scout, observation)
        startReturnFromSite(scout, "observed")
        return
    end
    if scout.phase == "searching" then
        local search = scout.search
        if #search.acquisitions >= search.request.quantity then
            startReturnFromSite(scout, scout.forage and "forage_cargo_limit" or "quantity_met")
            return
        end
        local worldHour = scoutWorldHour()
        if worldHour == nil then
            mission.technicalIssue = { reason = "search_clock_unavailable" }
            return
        end
        local workHold = scout.workSafetyHold
        if workBlocked then
            -- Work waits for nearby zombies (forage pickers too), so the wait
            -- does not use up the working time.
            local blockedHours = math.max(0, worldHour - (workHold.lastSearchHour or worldHour))
            search.deadlineHour = math.min(search.deadlineHour + blockedHours,
                scout.turnHomeAtHour or math.huge)
            workHold.lastSearchHour = worldHour
            return
        elseif workHold then
            workHold.lastSearchHour = nil
        end
        if scout.forage then return Expedition._pulseForage(scout, worldHour) end
        if worldHour >= search.deadlineHour then
            startReturnFromSite(scout, "search_deadline")
            return
        end
        if mission.support and now < mission.support.untilAt then return end
        if not scoutFollowersNearLeader() then return end
        if (not scout.trapLine or scout.trapLine.mode == "check")
            and SC.Logistics and SC.Logistics.expeditionLoadFull
            and SC.Logistics.expeditionLoadFull(mission.leader.actor) then
            startReturnFromSite(scout, "capacity_full")
        end
        return
    end
    if scout.phase == "entering_site" then
        scout.siteEntryStartedAt = scout.siteEntryStartedAt or now
        if scout.forceEntry and not scout.forceEntry.failed then
            local force, worker = scout.forceEntry, nil
            for _, member in ipairs(mission.roster) do
                if member.id == force.operatorId and alive(member) then worker = member.actor end
            end
            if not worker or now - (force.startedAt or 0) > 90000 then
                Expedition.cancelForceEntry(nil, "force_open_interrupted")
            else scout.siteEntryStartedAt = now end
        end
        if now - scout.siteEntryStartedAt >= 60000 then
            if type(SC.GameplayUtil.diagnostic) == "function" then
                local leader = mission.leader.actor
                local x, y = SC.GameplayUtil.position(leader)
                local nav = SC.Navigation and SC.Navigation.status
                    and SC.Navigation.status(leader) or nil
                local hold = mission.cohesionHold
                local places = SC.ExpeditionPlaces
                local inside = {}
                for _, member in ipairs(mission.roster) do
                    if alive(member) then
                        local actor = member.actor
                        local at = actor and actor:getCurrentSquare()
                        local squareX = at and at:getX() or "nil"
                        local squareY = at and at:getY() or "nil"
                        local room = at and at:getRoom()
                        local yes = places and places.actorInsideSite
                            and places.actorInsideSite(scout.site.id, actor)
                        inside[#inside + 1] = tostring(member.id) .. "="
                            .. tostring(yes == true) .. "@"
                            .. tostring(squareX) .. "," .. tostring(squareY)
                            .. "/room=" .. tostring(room ~= nil)
                    end
                end
                SC.GameplayUtil.diagnostic("expedition-site-blocked",
                    leader, "action=entry_timeout site="
                        .. tostring(scout.site.id) .. " at=" .. tostring(x)
                        .. "," .. tostring(y) .. " nav="
                        .. tostring(nav and nav.phase) .. "/"
                        .. tostring(nav and nav.pathReason) .. " hold="
                        .. tostring(hold and hold.memberId) .. "/"
                        .. tostring(hold and hold.maxGap)
                        .. " entry_candidates="
                        .. tostring(#(scout.siteEntryCandidates or {}))
                        .. " roster=" .. table.concat(inside, ";"))
            end
            startReturnFromSite(scout, "site_entry_blocked")
            return
        end
        local places = SC.ExpeditionPlaces
        local leaderInside = places
            and type(places.actorInsideSite) == "function"
            and places.actorInsideSite(scout.site.id, mission.leader.actor)
        -- The leader has verified the building by crossing its threshold.
        -- Formation slots may leave escorts just outside a narrow doorway;
        -- requiring every escort to occupy an interior room deadlocks the
        -- search even when the entire squad is only a few tiles apart.
        if leaderInside and scoutFollowersNearLeader() then
            if SC.ExpeditionNotes then
                local x, y, z = SC.GameplayUtil.position(mission.leader.actor)
                Expedition.noteMapVisit(scout, {
                    task = "search", siteId = scout.site.id, at = { x = x, y = y, z = z },
                    status = "partial", label = scout.site.label,
                    facts = { searchCategory = scout.search.request.category },
                    revisit = Expedition._mapPlaceRevisit(scout, scout.site.id, scout.destination),
                }, { containersSearched = 0, itemsTaken = 0 })
            end
            beginSearchAtSite(scout, now)
            return
        end
        if leaderInside then
            if mission.routeWaypoint ~= nil then
                Expedition.clearRouteWaypoint(mission.leader.actor)
            end
            return
        end
        if scout.forceEntry then return end
        local leader = mission.leader.actor
        local portal = currentEntryPortal(scout)
        if portal then
            local distance = distanceToPoint(leader, portal.outside)
            if scout.siteEntryPortalDistance == nil and type(SC.GameplayUtil.diagnostic) == "function" then
                SC.GameplayUtil.diagnostic("expedition-entry-portal", leader,
                    "action=approach key=" .. portal.key)
            end
            if scout.siteEntryPortalDistance == nil
                or distance < scout.siteEntryPortalDistance - 0.35 then
                scout.siteEntryPortalDistance, scout.siteEntryPortalProgressAt = distance, now
            elseif now - scout.siteEntryPortalProgressAt >= 12000 then
                Expedition._rejectSiteEntryPortal(scout, "site_entry_no_progress")
            end
        else
            if now >= (scout.nextSiteEntryScanAt or 0)
                and places and type(places.loadedInteriorCandidates) == "function" then
                scout.siteEntrySurvey = scout.siteEntrySurvey
                    or { budget = 48, rejected = scout.siteEntryRejected }
                scout.siteEntrySurvey.now = now
                local candidates, _, portals, retryPending = places.loadedInteriorCandidates(
                    scout.site.id, leader, scout.siteEntrySurvey)
                if candidates then
                    scout.siteEntryCandidates = candidates
                    scout.siteEntryPortals, scout.siteEntryPortalIndex = portals, 1
                    scout.siteEntrySurvey, scout.nextSiteEntryScanAt = nil, now + 2500
                    scout.siteEntryPortalsExhausted = type(portals) == "table"
                        and #portals == 0 and not retryPending
                    local native = SC.NativeActions
                    scout.siteEntryBashPermitted = scout.siteEntryPortalsExhausted
                        and native and native.doorBashTool and native.doorBashTool(leader) ~= nil
                        and not Expedition.hasEntryCrowbar()
                end
            end
            if scout.siteEntryPortalsExhausted and not currentEntryPortal(scout) then
                Expedition.noteEntryBlocked(leader, "no_route")
            end
        end
        return
    end
    -- The leader must be able to cross the threshold first. A follower can
    -- briefly lag at an exterior fence or doorway; holding the leader there
    -- prevents the group from ever entering the building together.
    if scout.phase ~= "entering_site"
        and not scoutFollowersNearLeader() then return end
    if scout.phase == "awaiting_player" then
        homecomingRecord()
        local player = getSpecificPlayer(0)
        if player ~= nil then Expedition.finishAtPlayer(player) end
        return
    end
    return Expedition._routeScoutLeg(scout, pause, now)
end

function Expedition._routeScoutLeg(scout, pause, now)
    local target = pause and pause.mode == "seeking_shelter"
            and pause.shelterTarget
        or scout.phase == "outbound" and scout.destination
        or scout.returnIndex ~= nil and scout.returnIndex >= 1
            and scout.trail[scout.returnIndex] or scout.returnPoint
    if scout.roadRoute ~= nil and pause == nil
        and scout.phase ~= "entering_site" then
        local registered = SC.Registry.byId(mission.leader.id)
        local snapshot = SC.Senses and SC.Senses.cached
            and SC.Senses.cached(mission.leader.actor,
                registered and registered.runtime) or nil
        target = SC.ExpeditionRoute.target(scout.roadRoute,
            mission.leader.actor, snapshot) or target
        local crossing = SC.ExpeditionRoute.takeJunction(scout.roadRoute)
        if crossing ~= nil and now - (scout.lastJunctionCalloutAt or -math.huge)
                >= 30000 and SC.Dialogue
                and type(SC.Dialogue.say) == "function"
                and type(ZombRand) == "function" and ZombRand(100) < 40 then
            local candidates = {}
            for _, member in ipairs(mission.roster) do
                if alive(member) and distanceToPoint(member.actor,
                        crossing) <= 12 then
                    local lastSpoken = type(SC.Dialogue.lastSpokenAt)
                        == "function" and SC.Dialogue.lastSpokenAt(member.actor)
                        or -math.huge
                    if now - lastSpoken >= 10000 then
                        candidates[#candidates + 1] = member.actor
                    end
                end
            end
            if #candidates > 0 then
                local speaker = candidates[ZombRand(#candidates) + 1]
                local street = type(crossing.street) == "string"
                    and crossing.street:match("^%s*(.-)%s*$") or nil
                if street == "" then street = nil end
                local spoken = SC.Dialogue.say(speaker,
                    "expedition.road_intersection", nil,
                    { street or "the next road" })
                if spoken then scout.lastJunctionCalloutAt = now end
            end
        end
    end
    local routeTarget = target
    local ladderWaypoint, ladderPending
    local ladder = pause == nil and scout.roadRoute == nil
        and scout.travelMode == "straight" and SC.LadderNavigation
    local wantsFloorChange = ladder and not settledOnFloor(mission.leader.actor, target.z)
    if wantsFloorChange then
        ladderWaypoint = ladder.expeditionWaypoint(mission.leader.actor, routeTarget, scout, false, now)
    end
    -- Packing can finish upstairs. Use the same adjacent stair transitions
    -- as a return from a search or logging site, keeping the trip destination.
    if not ladderWaypoint and pause == nil and scout.roadRoute == nil
        and (scout.phase == "outbound" and scout.travelMode == "straight"
            and (scout.descent ~= nil or not settledOnFloor(mission.leader.actor, target.z))
            or scout.phase == "inbound" and (scout.search ~= nil or scout.wood ~= nil)) then
        local stairTarget, stairReason = stairTransitionTarget(scout, mission.leader.actor,
            routeTarget, now)
        if stairReason == "planning" then return end
        target = stairTarget
        local waypoint = mission.routeWaypoint
        if waypoint ~= nil and (waypoint.x ~= target.x
            or waypoint.y ~= target.y or waypoint.z ~= target.z) then
            Expedition.clearRouteWaypoint(mission.leader.actor)
            local owner = SC.ActionSupervisor
                and type(SC.ActionSupervisor.current) == "function"
                and SC.ActionSupervisor.current(
                    mission.leader.actor) or nil
            if owner == nil and SC.Navigation
                and type(SC.Navigation.cancel) == "function" then
                SC.Navigation.cancel(mission.leader.actor,
                    "expedition_stair_stage_changed")
            end
        end
    end
    if wantsFloorChange and not ladderWaypoint and target == routeTarget then
        ladderWaypoint, ladderPending = ladder.expeditionWaypoint(mission.leader.actor,
            routeTarget, scout, true, now)
        if ladderPending then return end
    end
    if ladderWaypoint then target = ladderWaypoint end
    local stairLeg = target ~= routeTarget
    local close = distanceToPoint(mission.leader.actor, target)
    if pause and pause.mode == "seeking_shelter" and close <= 2 then
        local square = mission.leader.actor:getCurrentSquare()
        local proof = scout.stalledReturnReceipt
        -- In an exact approach, Navigation clears the receipt on arrival once
        -- any door crossing has finished.
        if square and square:getRoom() ~= nil
            and (not proof or proof.shelterPause ~= pause) then
            pause.mode = "sheltered"
            Expedition._clearRoadWaypoint(mission.leader.actor, "expedition_shelter_reached")
            if SC.GameplayUtil.diagnostic then
                SC.GameplayUtil.diagnostic("expedition-shelter-reached", mission.leader.actor,
                    "action=sheltered target=" .. target.x .. ":" .. target.y .. ":" .. target.z)
            end
            return
        end
    end
    if scout.phase == "outbound" and not stairLeg and close <= 4
        and (scout.roadRoute == nil
            or scout.roadRoute.index > #scout.roadRoute.points) then
        if scout.fuel then
            scout.fuel.startedHour=scout.fuel.startedHour or scoutWorldHour()
            scout.phase="fuel_working"
            if mission.routeWaypoint then Expedition.clearRouteWaypoint(mission.leader.actor) end
        elseif scout.wood then
            local ready, reason = SC.ExpeditionForests.verify(
                scout.wood.sites[scout.wood.siteIndex], mission.leader.actor)
            if ready == nil then return end
            if SC.ExpeditionNotes and (ready == true or reason == "forest_no_mature_trees") then
                local x, y, z = SC.GameplayUtil.position(
                    SC.GameplayUtil.squareOf(mission.leader.actor))
                Expedition.noteMapWood(scout, { x = x, y = y, z = z },
                    ready and "observed" or "blocked", not ready and reason or nil,
                    { treesFelled = 0, logsCut = 0, logsTaken = 0 })
            end
            if ready ~= true then
                if scout.wood.version==2 then
                    scout.wood.cellResults=scout.wood.cellResults or {}
                    scout.wood.cellResults[scout.wood.sites[scout.wood.siteIndex].id]=reason
                end
                if not nextWoodSite(scout) then startReturnFromSite(scout, reason) end
                return
            end
            scout.wood.startedHour = scout.wood.startedHour or scoutWorldHour()
            scout.phase = "wood_working"
            if mission.routeWaypoint then Expedition.clearRouteWaypoint(mission.leader.actor) end
        elseif scout.search then
            if scout.site ~= nil then
                scout.phase = "entering_site"
                scout.siteEntryStartedAt = now
                scout.siteEntryCandidates = nil
                scout.siteEntryTarget = nil
                if mission.routeWaypoint ~= nil then
                    Expedition.clearRouteWaypoint(mission.leader.actor)
                end
                if type(SC.GameplayUtil.diagnostic) == "function" then
                    SC.GameplayUtil.diagnostic("expedition-site-arrival",
                        mission.leader.actor,
                        "action=arrived_exterior site=" .. tostring(scout.site.id))
                end
                return
            end
            if not beginSearchAtSite(scout, now) then return end
            if SC.Dialogue and type(SC.Dialogue.say) == "function"
                and type(ZombRand) == "function" and ZombRand(100) < 65 then
                local speakers = {}
                for _, member in ipairs(mission.roster) do
                    if alive(member) and distanceToPoint(member.actor,
                            scout.destination) <= 12 then
                        local lastSpoken = type(SC.Dialogue.lastSpokenAt)
                            == "function" and SC.Dialogue.lastSpokenAt(member.actor)
                            or -math.huge
                        if now - lastSpoken >= 10000 then
                            speakers[#speakers + 1] = member.actor
                        end
                    end
                end
                if #speakers > 0 then
                    SC.Dialogue.say(speakers[ZombRand(#speakers) + 1],
                        "expedition.search_arrival")
                end
            end
        else
            scout.phase = "observing"
            scout.observingSince = now
        end
        return
    end
    if pause == nil and scout.roadRoute == nil
        and scout.phase == "inbound" and scout.returnIndex ~= nil
        and scout.returnIndex >= 1
        and distanceToPoint(mission.leader.actor, routeTarget) <= 4
        and settledOnFloor(mission.leader.actor, routeTarget.z) then
        scout.returnIndex = scout.returnIndex - 1
        return
    end
    local finalReturn = pause == nil and finalInboundLeg(scout)
    local camp = finalReturn and not scout.wood and Expedition._returnCamp()
    if finalReturn
        and distanceToPoint(mission.leader.actor, routeTarget) <= 4
        and settledOnFloor(mission.leader.actor, routeTarget.z)
        and (not camp or Expedition._atReturnCamp(mission.leader.actor)
            or mission.returnCamp and routeTarget.z ~= mission.returnCamp.core.z) then
        scout.phase = "awaiting_player"
        if scout.wood or mission.returnCamp then
            pulseHomecoming(scout, now)
            return
        end
        local player = getSpecificPlayer(0)
        if player ~= nil then Expedition.finishAtPlayer(player) end
        return
    end
    ensureTravelBudget(scout, mission.leader.actor)
    if scout.legs >= scout.travelBudget.limit then
        if scout.phase == "outbound" or scout.phase == "entering_site" then
            startReturnFromSite(scout, "scout_leg_limit")
        else
            holdForReturnOrders(scout, "scout_leg_limit")
        end
        return
    end
    if scout.legPlan == nil
        and now - (scout.lastPlanAt or -math.huge) < 1500 then return end
    scout.lastPlanAt = now
    local leaderSquare = mission.leader.actor:getCurrentSquare()
    local leaderInRoom = leaderSquare ~= nil
        and leaderSquare:getRoom() ~= nil
    local walkingReturn
    if scout.phase == "inbound" and pause == nil and not stairLeg
        and (not scout.vehicle or scout.vehicle.state == "abandoned")
        and scout.kind ~= "home" then
        walkingReturn = Expedition._walkingReturnLeg(scout, routeTarget, now)
    end
    local leg, reason = ladderWaypoint, nil
    if not leg then
        leg, reason = nextScoutLeg(mission.leader.actor, target,
        scout.lastStalledTarget,
        stairLeg or pause ~= nil or SC.ExpeditionRoute.allowInteriorAccess(scout.roadRoute,
            scout.kind, scout.phase, leaderInRoom),
        scout.roadRoute or (scout.trailReturn and scout.road
            and scout.road.avoidance and { points = {}, index = 1,
                avoidance = scout.road.avoidance,
                allowEscapeFromAvoidance = true }) or nil, scout, walkingReturn,
        walkingReturn and camp or nil)
    end
    if reason == "planning" then return end
    if leg == nil then
        if scout.roadRoute ~= nil
            and SC.ExpeditionRoute.skipLane(scout.roadRoute) then
            scout.lastStalledTarget = nil
            scout.firstPlanFailureAt = nil
            scout.lastPlanFailure = nil
            return
        end
        scout.lastPlanFailure = reason
        if scout.firstPlanFailureAt == nil then scout.firstPlanFailureAt = now end
        if now - scout.firstPlanFailureAt >= 30000 then
            if pause ~= nil then
                Expedition._failRecoveryShelter(scout, pause, now, reason or "shelter_route_unavailable")
            elseif scout.phase == "outbound" then
                if scout.wood and scout.wood.version==2 then
                    scout.wood.doneReason="inaccessible"
                    if nextWoodSite(scout) then return end
                end
                startReturnFromSite(scout, scout.travelMode == "road"
                    and "road_path_unreachable"
                    or "straight_path_unreachable")
            elseif scout.roadRoute ~= nil then
                useReachedTrailForReturn(scout,
                    scout.road and scout.road.avoidance)
                scout.lastRoadFailure = reason
            else
                retryInboundRoute(scout, now, reason)
            end
        end
        return
    end
    scout.firstPlanFailureAt = nil
    scout.lastPlanFailure = nil
    local staged, stageReason = Expedition.stageRouteWaypoint(
        mission.leader.actor, leg.x, leg.y, leg.z)
    if staged ~= true then
        mission.technicalIssue = { reason = tostring(stageReason) }
    else
        scout.activeReturnLeg = walkingReturn
        scout.bestDistanceToWaypoint = distanceToPoint(
            mission.leader.actor, leg)
        scout.lastProgressAt = now
        scout.waypointStagedAt = now
    end
end

-- A moving expedition must keep its living tail inside the leader's loaded
-- footprint. Keep the current route waypoint while the team catches up.
-- Hysteresis gives delayed followers room to rejoin without toggling the
-- leader's route every decision beat. Survival decisions still run while held.
local function updateWaypointCohesion()
    if mission and mission.scout and (mission.scout.phase == "fuel_working" or mission.scout.fuel and mission.scout.fuel.preparation
        or mission.scout.phase == "wood_working"
        or mission.scout.wood and mission.scout.wood.preparation) then
        mission.cohesionHold = nil
        return
    end
    if mission == nil or mission.routeWaypoint == nil
        or not alive(mission.leader) then return end
    local leader = mission.leader.actor
    local lx, ly, lz = SC.GameplayUtil.position(leader)
    local scout = mission.scout
    local now = SC.GameplayUtil.nowMs()
    if scout then scout.followerProgress = scout.followerProgress or {} end
    local descent = scout and scout.descent
    local descending = scout and scout.phase == "inbound"
        and type(descent) == "table" and lz ~= nil
        and lz >= descent.lowerZ - 0.05
        and lz <= descent.lowerZ + 1.1
    local leaderSquare = leader:getCurrentSquare()
    local maxGap, laggard, missing = 0, nil, nil
    for _, record in ipairs(mission.roster) do
        local actor = record.actor
        local expected = mission.survivors == nil
            or mission.survivors[record.id] == true
        local dead = actor ~= nil and actor:isDead() == true
        if record ~= mission.leader and expected and not dead then
            if actor == nil or not SC.Registry.isActive(actor, record.id) then
                missing = record.id
            else
                local fx, fy, fz = SC.GameplayUtil.position(actor)
                if scout and fx ~= nil and fy ~= nil and fz ~= nil then
                    local watch = scout.followerProgress[record.id]
                    if watch == nil or (fx - watch.x)^2 + (fy - watch.y)^2
                            + (fz - watch.z)^2 >= 0.5^2 then
                        scout.followerProgress[record.id] = {
                            x = fx, y = fy, z = fz, movedAt = now,
                            retriedAt = watch and watch.retriedAt or nil,
                        }
                    end
                end
                if actor:getCurrentSquare() == nil or lx == nil or ly == nil
                    or fx == nil or fy == nil
                    or lz == nil or fz == nil
                    or descending and math.abs(fz - lz) > 1.1
                    or not descending and math.floor(fz) ~= math.floor(lz) then
                    missing = record.id
                else
                    local gap = math.sqrt((fx - lx)^2 + (fy - ly)^2)
                    if gap > maxGap then maxGap, laggard = gap, record.id end
                end
            end
        end
    end
    if leaderSquare == nil or lx == nil or ly == nil then
        missing = mission.leader.id
    end
    local held = mission.cohesionHold ~= nil
    local enteringSite = scout and scout.phase == "entering_site"
    -- A stopped scout can strand a pathing follower just outside the tighter
    -- generic release radius at a building corner. During the short entry leg,
    -- let the leader clear the doorway before waiting for the tail inside.
    local releaseGap = enteringSite and 35
        or mission.scout and 11 or 8
    local holdGap = enteringSite and 40 or 12
    if missing ~= nil or maxGap >= (held and releaseGap or holdGap) then
        mission.cohesionHold = {
            reason = missing and "member_square_missing" or "straggler",
            memberId = missing or laggard, maxGap = maxGap,
        }
        if not held and SC.Navigation and type(SC.Navigation.peek) == "function"
            and type(SC.Navigation.cancel) == "function" then
            local route = SC.Navigation.peek(leader)
            local owner = SC.ActionSupervisor
                and type(SC.ActionSupervisor.current) == "function"
                and SC.ActionSupervisor.current(leader) or nil
            if route and route.goalAction == "ordered_move" and owner == nil then
                SC.Navigation.cancel(leader, "expedition_regroup")
            end
        end
    elseif held then
        mission.cohesionHold = nil
    end
    if scout and (scout.phase == "inbound" and mission.cohesionHold ~= nil
            or enteringSite and maxGap >= 12) then
            for _, record in ipairs(mission.roster) do
                local actor = record.actor
                local watch = scout.followerProgress[record.id]
                if record ~= mission.leader and alive(record)
                    and actor and watch and actor:getCurrentSquare() ~= nil
                    and now - (watch.movedAt or now) >= 8000
                    and now - (watch.retriedAt or -math.huge) >= 8000 then
                    local fx, fy, fz = SC.GameplayUtil.position(actor)
                    local gap = fx and fy and lx and ly
                        and math.sqrt((fx - lx)^2 + (fy - ly)^2) or 0
                    local eligible = gap >= (enteringSite and 12 or releaseGap)
                        and fz ~= nil and math.abs(fz - math.floor(fz + 0.5)) <= 0.05
                    if eligible then watch.retriedAt = now end
                    local owner = eligible and SC.ActionSupervisor
                        and type(SC.ActionSupervisor.current) == "function"
                        and SC.ActionSupervisor.current(actor) or nil
                    local traversal = eligible and owner == nil and SC.NativeTraversalActions
                        and type(SC.NativeTraversalActions.activityStatus) == "function"
                        and select(1, SC.NativeTraversalActions.activityStatus(actor, now))
                        or nil
                    if eligible and owner == nil and traversal ~= "active"
                        and SC.Navigation and SC.Navigation.shouldRefreshExpeditionRegroup
                        and SC.Navigation.shouldRefreshExpeditionRegroup(actor, leader)
                        and SC.Positioning and SC.Positioning.formationTarget then
                        if SC.Positioning.releaseActor then SC.Positioning.releaseActor(actor) end
                        -- Refresh an orphaned approach or a grounded stair lease.
                        -- Navigation.request retires that lease without discarding
                        -- the follower's blocked edges or native recovery history.
                        local target, formation = SC.Positioning.formationTarget(
                            actor, leader, {
                                order = "regroup", followDistance = 2,
                                expeditionCohesionHold = true,
                                expeditionMoving = true,
                            }, nil)
                        if target then
                            SC.Navigation.request(actor, target, "walk", {
                                action = "regroup", player = leader, followRecovery = true,
                                formationMode = formation and formation.mode or nil,
                                preferVerifiedPath = true, movementPriority = 20,
                            })
                        end
                        watch.movedAt = now
                        if type(SC.GameplayUtil.diagnostic) == "function" then
                            SC.GameplayUtil.diagnostic(enteringSite
                                    and "expedition-site-entry"
                                    or "expedition-return", actor,
                                "action=straggler_retry gap=" .. tostring(gap))
                        end
                    end
                end
            end
        end
end

function Expedition.contextFor(actor, primary)
    if Expedition.isMember(actor) then
        if mission.restoring then return actor end
        if alive(mission.leader) then return mission.leader.actor end
    end
    return primary
end

function Expedition.notePlacementFailure(actor, reason)
    if not Expedition.isMember(actor) then return false end
    -- Never use the ordinary near-player follower recovery for a remote team.
    -- A missing square is a technical pause until native world ownership is
    -- restored; teleporting to the human would conceal the streaming failure.
    mission.technicalIssue = { actor = actor, reason = tostring(reason) }
    return true
end

function Expedition.notePlacementRestored(actor)
    if mission == nil or mission.technicalIssue == nil
        or mission.technicalIssue.actor ~= actor then return false end
    mission.technicalIssue = nil
    return true
end

local function searchDebrief(itinerary)
    local search = itinerary.search or itinerary.wood
    local wanted, carried = {}, {}
    for _, receipt in ipairs(search.acquisitions) do wanted[receipt.id] = true end
    local complete = SC.Logistics ~= nil
        and type(SC.Logistics.audit) == "function"
        and type(SC.GameplayUtil.itemStableId) == "function"
    local budget = type(SC.GameplayUtil.config) == "function"
        and SC.GameplayUtil.config(
            "logisticsInventoryItemBudget")
    if complete then
        for _, record in ipairs(mission.roster) do
            if alive(record) then
                local ok, audit = pcall(SC.Logistics.audit, record.actor)
                if not ok or type(audit) ~= "table"
                    or type(audit.items) ~= "table" then
                    complete = false
                else
                    if #audit.items >= budget then complete = false end
                    for _, entry in ipairs(audit.items) do
                        local id = SC.GameplayUtil.itemStableId(entry.item, false)
                        if wanted[id] then carried[id] = true end
                    end
                end
            end
        end
    end
    local returned = {}
    for _, receipt in ipairs(search.acquisitions) do
        if carried[receipt.id] then
            returned[#returned + 1] = receipt.id
        end
    end
    return {
        kind = itinerary.wood and "wood" or "search", destination = copyPoint(itinerary.destination),
        returnPoint = copyPoint(itinerary.returnPoint),
        site = copySite(itinerary.site),
        request = itinerary.wood and copyWoodRequest(search.request) or copyRequest(search.request),
        acquisitions = copyReceipts(search.acquisitions),
        trapLine = Expedition._copyTrapLine(itinerary.trapLine),
        forage = itinerary.forage and SC.ForageExpedition.copy(itinerary.forage) or nil,
        fishingBycatch = search.request.category == "fish"
            and Expedition._copyFishingBycatch(search.fishingBycatch) or nil,
        returnedIds = returned, inventoryComplete = complete,
        endReason = search.endReason or "returned_early",
        abandonedCarAt = itinerary.vehicle
            and itinerary.vehicle.abandonedAt
            and copyPoint(itinerary.vehicle.abandonedAt) or nil,
        carFailure = copyCarFailure(itinerary.vehicle and itinerary.vehicle.lastFailure),
    }
end

function Expedition._returnDebrief(camp)
    local pendingDebrief = mission.scout and (mission.scout.fuel and SC.ExpeditionFuel.debrief(mission)
        or (mission.scout.search or mission.scout.wood) and searchDebrief(mission.scout)) or nil
    if mission.scout and mission.scout.kind == "scout" then
        local scout = mission.scout
        pendingDebrief = {
            kind = "scout", destination = copyPoint(scout.destination),
            returnPoint = copyPoint(scout.returnPoint), observation = copyObservation(scout.observation),
            endReason = scout.endReason, site = copySite(scout.site),
            abandonedCarAt = scout.vehicle and scout.vehicle.abandonedAt and copyPoint(scout.vehicle.abandonedAt),
            carFailure = copyCarFailure(scout.vehicle and scout.vehicle.lastFailure),
        }
    end
    if pendingDebrief and mission.integration and (pendingDebrief.kind ~= "scout" or mission.integration.kind == "scout") then
        SC.ExpeditionIntegration.refresh(mission.integration)
        pendingDebrief.integration = SC.ExpeditionIntegration.copy(
            mission.integration)
        pendingDebrief.returnedIds = {}
        for _, row in ipairs(mission.integration.items) do
            if row.returned then
                pendingDebrief.returnedIds[#pendingDebrief.returnedIds + 1] = row.id
            end
        end
    end
    if pendingDebrief then
        pendingDebrief.repeatPlan = mission.repeatPlan
        pendingDebrief.returnCamp = camp
        -- The remote arrival checkpoint exports this finished report before
        -- native release. A cold reload can replay the same receipt once.
        if SC.ExpeditionNotes then
            pendingDebrief.notesReceipt = SC.ExpeditionNotes.makeReceipt(
                mission.radioSession, mission.scout, mission.leader and mission.leader.name)
            pendingDebrief.notesTripId = pendingDebrief.notesReceipt and pendingDebrief.notesReceipt.tripId
        end
        local car = mission.scout and mission.scout.vehicle
        if car and car.abandonedAt then pendingDebrief.abandonedCarAt = copyPoint(car.abandonedAt) end
    end
    return pendingDebrief
end

function Expedition._publishReturn(debrief, slotSqlId)
    if mission.radioTextHooked then Events.OnDeviceText.Remove(radioTextReceived) end
    mission.terminal = "returned"
    if mission.scout then lastDebrief = debrief end
    if debrief and debrief.notesReceipt and SC.ExpeditionNotes then
        SC.ExpeditionNotes.publishReceipt(debrief.notesReceipt)
    end
    if mission.integration then queueDelivery(mission.integration, mission.returnCamp ~= nil) end
    if mission.scout and mission.scout.kind == "home" then SC.HomeTrip.releaseCarSave(mission) end
    if SC.ExpeditionCar and SC.ExpeditionCar.releaseCampSave then
        SC.ExpeditionCar.releaseCampSave(mission)
    end
    mission, reusableSlotSqlId, lastOutcome = nil, slotSqlId, "returned"
    return true, lastOutcome
end

function Expedition._finishCampRemote(actors, camp, ticket)
    local release = mission.campRelease
    if release then
        actors, camp = release.actors, mission.returnCamp
    else
        mission.campDebrief = Expedition._returnDebrief(camp)
        if not mission.campDebrief then return false, "return_delivery_unavailable" end
    end
    local released, result = SC.HomeTrip.releaseCampRemote(mission, actors, Expedition._remoteCamp(camp), ticket)
    if not released then
        if not mission.campRelease then mission.campDebrief = nil end
        mission.returnHandoff = result or "return_camp_remote_save_wait"
        return false, mission.returnHandoff
    end
    return Expedition._publishReturn(mission.campDebrief, result)
end

function Expedition._settleCampRelease()
    local release = mission.campRelease
    if release.committed or SC.Persistence.remoteArrivalDurable(release.token) then
        return Expedition._finishCampRemote()
    end
    local cancelled, reason = SC.HomeTrip.cancelCampRemote(mission)
    if cancelled then mission.campDebrief = nil end
    return cancelled, reason
end

function Expedition._primaryCampCoverage(actors, camp)
    local contains = SCSplitScreenProbe and SCSplitScreenProbe.primaryAreaContains
    if type(contains) ~= "function" then return nil end
    local core = camp.core
    local called, loaded = pcall(contains, core.x, core.y, core.z)
    if not called then return nil end
    if loaded ~= true then return false end
    for _, actor in ipairs(actors) do
        local x, y, z = SC.GameplayUtil.position(actor)
        if not x or not y or not z then return nil end
        called, loaded = pcall(contains, math.floor(x), math.floor(y), math.floor(z + 0.5))
        if not called then return nil end
        if loaded ~= true then return false end
    end
    return true
end

function Expedition._stageCampOrders(actors)
    for _, actor in ipairs(actors) do
        local id = SC.Registry.idOf(actor)
        local serial = mission.commandSerials[id]
        -- Old saves may omit serials. Use the same live serial as a new receipt.
        if serial == nil then
            local command = SC.Commands.peek(actor)
            serial = command and command.commandSerial
        end
        local settled, reason = SC.Commands.stayAtExpeditionCamp(actor, serial)
        if not settled then return false, reason or "return_camp_order_pending" end
    end
    return true
end

-- Joined release keeps actors native. A marked camp outside the primary map
-- needs the durable detach-and-restore transaction instead.
function Expedition.finishAtPlayer(player, camp, checkpoint, remotePrepared)
    if mission and mission.scout and mission.scout.kind=="home" and mission.scout.home.radioHold then
        return false,"home_radio_holding"
    end
    if mission == nil or mission.terminal then return false, "no_active_expedition" end
    local active = mission
    if mission.scout and mission.scout.kind == "home"
        and not mission.scout.home.recalling then return false, "home_not_recalled" end
    if player == nil or getSpecificPlayer(0) ~= player
        or not alive(mission.leader)
        or getSpecificPlayer(1) ~= mission.leader.actor then
        return false, "return_view_unavailable"
    end
    if mission.pendingRadio ~= nil or mission.homeRadioRequest ~= nil or mission.technicalIssue ~= nil then
        return false, "return_busy_or_paused"
    end
    if not camp and mission.returnCamp then return false, "return_to_camp_for_delivery" end
    if camp and (camp ~= mission.returnCamp or mission.scout.phase ~= "awaiting_player"
        or mission.scout.pause) then
        return false, "return_route_not_finished"
    end
    local viewOwner = SC.ViewSession.owner()
    if viewOwner ~= "expedition" then
        -- The matching Lua owner installs the primary render follow-up after
        -- native release. Refuse before dismantling a view it cannot finish.
        if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            pcall(SC.Diagnostics.report, "view_restore", nil,
                "expedition return blocked before view teardown",
                "companion_view_owner_mismatch: owner=" .. tostring(viewOwner))
        end
        return false, "companion_view_owner_mismatch"
    end
    if not camp and not (mission.scout and mission.scout.kind == "home")
        and mission.homeBaseId and SC.BaseLife and SC.BaseLife.active()
        and SC.BaseLife.active().id == mission.homeBaseId
        and not SC.BaseLife.isInside(mission.leader.actor)
        and not SC.BaseLife.isInside(mission.leader.actor, "parking") then
        return false, "return_to_camp_for_delivery"
    end
    if mission.homeBaseId and mission.scout and (mission.scout.search or mission.scout.wood or mission.scout.fuel)
        and mission.scout.phase ~= "awaiting_player" then
        return false, "return_route_not_finished"
    end
    cancelFishingPreparation()
    if not camp then homecomingRecord() end
    if mission.scout and mission.scout.vehicle then
        local car = mission.scout.vehicle
        if car.state ~= "home_wait" and car.state ~= "abandoned" then
            return false, "car_return_unsettled"
        end
        if camp then
            local ready, reason = SC.ExpeditionCar.campReturnReady(car)
            if not ready then return false, reason end
        end
        local stopped, reason = SC.Driving.release(mission.leader.actor,
            "expedition_finish")
        if stopped ~= true then return false, reason or "drive_stop_pending" end
        for _, member in ipairs(mission.roster) do
            if alive(member) then
                local seated, vehicle = SC.Vehicle.isNativeSeated(member.actor)
                if seated or vehicle ~= nil then
                    return false, "car_team_still_seated"
                end
            end
        end
    end
    local campActors, campCheck, campPersist, campRelease, primaryOwnsCamp
    if camp then
        local reason
        campActors, reason = Expedition._campRoster(camp, SC.GameplayUtil.nowMs())
        if not campActors then return false, reason end
        campCheck = SCSplitScreenProbe and SCSplitScreenProbe.canReleaseJoinedLeaderAtCamp
        campPersist = SCSplitScreenProbe and SCSplitScreenProbe.persistCampLeaderSlotForReuse
        campRelease = SCSplitScreenProbe and SCSplitScreenProbe.releaseJoinedLeaderAtCamp
        if not campCheck or not campPersist or not campRelease then return false, "return_camp_bridge_unavailable" end
        primaryOwnsCamp = campCheck(campActors, camp.core.x, camp.core.y, camp.core.z) == true
        if not primaryOwnsCamp and Expedition._primaryCampCoverage(campActors, camp) ~= false then
            return false, "return_camp_primary_map_wait"
        end
        homecomingRecord()
        if not mission.integration or mission.integration.tripId ~= mission.radioSession
            or not SC.ExpeditionIntegration.valid(mission.integration) then
            return false, "return_delivery_unavailable"
        end
        mission.integration.campHandoff = true
    end
    if mission.integration and not deliveryCanQueue(mission.integration, mission.returnCamp ~= nil) then
        return false, "return_delivery_queue_full"
    end
    if camp and not primaryOwnsCamp then
        if not SC.HomeTrip or type(SC.HomeTrip.releaseCampRemote) ~= "function"
            or not SC.HomeTrip.remoteAvailable() then
            return false, "return_camp_remote_unavailable"
        end
        local ticket
        if mission.scout.vehicle then
            local saved, value = SC.ExpeditionCar.campSaveReady(mission)
            if not saved then return false, value or "return_car_save_unverified" end
            ticket = value
        end
        local staged, reason = Expedition._stageCampOrders(campActors)
        if not staged then return false, reason end
        local persist = SC.Persistence
        if not remotePrepared and type(persist.requestRemoteCampSave) == "function" then
            local previous = mission.remoteCampSaveJob
            if persist.isScheduledSavePending(previous) then
                return false, "return_camp_remote_save_wait"
            end
            if previous ~= nil then
                -- An interrupted draft can fall back to a fresh one-pass save.
                mission.remoteCampSaveJob = nil
            else
                local returning = mission
                local started, pending, job = persist.requestRemoteCampSave(player, function()
                    if mission ~= returning then return end
                    mission.remoteCampSaveJob = nil
                    local finished, issue = Expedition.finishAtPlayer(player, camp, nil, true)
                    if not finished then mission.returnHandoff = issue end
                end)
                mission.remoteCampSaveJob = job
                if started or pending == "already_pending" then
                    return false, "return_camp_remote_save_wait"
                end
            end
        end
        return Expedition._finishCampRemote(campActors, camp, ticket)
    end
    if camp and checkpoint == nil then
        local staged, reason = Expedition._stageCampOrders(campActors)
        if not staged then return false, reason end
        local persist = SC.Persistence
        if not persist.isScheduledSavePending(mission.campSaveJob) then
            local returning = mission
            local request = persist.requestCampReturnSave or persist.requestScheduledSave
            local started, _, job = request(player, function(document)
                if mission ~= returning then return end
                mission.campSaveJob = nil
                local finished, reason = Expedition.finishAtPlayer(player, camp, document)
                if not finished then mission.returnHandoff = reason end
            end)
            mission.campSaveJob = job
            if started then SC.ExpeditionIntegration.refresh(mission.integration) end
        end
        return false, "return_delivery_save_wait"
    end
    local px, py, pz = player:getX(), player:getY(), player:getZ()
    -- A member must have finished any stair transition, but the player may be
    -- standing on a staircase: either floor it connects counts as theirs.
    local lowestFloor, highestFloor = math.floor(pz + 0.05), math.ceil(pz - 0.05)
    local function assembledFloor(z)
        local level = math.floor(z + 0.5)
        return math.abs(z - level) <= 0.2
            and level >= lowestFloor and level <= highestFloor
    end
    local intactRoster = true
    local homecomingSpeaker
    local alternateSpeakers = {}
    local speakingDistance = SC.GameplayUtil
        and tonumber(SC.GameplayUtil.config
            and SC.GameplayUtil.config("ambientDialogueDistance")) or 10
    for _, record in ipairs(mission.roster) do
        if camp and alive(record) and (mission.survivors == nil or mission.survivors[record.id]) then
            local saved = checkpoint.companions[record.id]
            if not saved or saved.vehicle or not Expedition._atMarkedArrival(saved.position, camp) then
                return false, "return_delivery_save_wait"
            end
        end
        if not alive(record) or (mission.survivors ~= nil
            and mission.survivors[record.id] ~= true) then
            intactRoster = false
        elseif assembledFloor(record.actor:getZ())
            and ((record.actor:getX() - px) ^ 2
                + (record.actor:getY() - py) ^ 2) <= speakingDistance ^ 2 then
            if record == mission.leader then
                homecomingSpeaker = record.actor
            else
                alternateSpeakers[#alternateSpeakers + 1] = record.actor
            end
        end
        -- A casualty saved before restart has no restored actor. Its stable ID
        -- remains in the historical roster, but only saved survivors need to
        -- assemble at the player before the second view can be released.
        if not camp and (mission.survivors == nil or mission.survivors[record.id]) then
            if record.actor == nil then return false, "return_member_unresolved" end
            if not record.actor:isDead() then
                if mission.scout and mission.scout.kind == "home" and SC.HomeTrip.memberSeated(record.actor) then
                    return false, "home_member_seated"
                end
                if not alive(record) or math.abs(record.actor:getX() - px) > 12
                    or math.abs(record.actor:getY() - py) > 12
                    or not assembledFloor(record.actor:getZ()) then
                    return false, "return_member_not_assembled"
                end
            end
        end
    end
    if homecomingSpeaker == nil and #alternateSpeakers > 0 then
        local index = type(ZombRand) == "function"
            and ZombRand(#alternateSpeakers) + 1 or 1
        homecomingSpeaker = alternateSpeakers[index]
    end
    if SCSplitScreenProbe == nil
        or not camp and SCSplitScreenProbe.canReleaseJoinedLeader() ~= true
        or type(destroyPlayerData) ~= "function" then
        return false, "return_primary_area_unavailable"
    end
    local pendingDebrief = Expedition._returnDebrief(camp)
    local identityOk, slotSqlId
    if camp then
        identityOk, slotSqlId = pcall(campPersist, campActors, camp.core.x, camp.core.y, camp.core.z)
    else
        identityOk, slotSqlId = pcall(SCSplitScreenProbe.persistJoinedLeaderSlotForReuse)
    end
    if not identityOk or not validSlotSqlId(slotSqlId) then
        return false, "return_slot_identity_unavailable:" .. tostring(slotSqlId)
    end
    if mission.scout and mission.scout.kind=="home" then
        local ready,reason=SC.HomeTrip.recallReadyForRelease(mission)
        if not ready then return false,reason end
    end
    if camp then
        -- Keep the trip as the sole owner while its exact receipt is flushed.
        -- The idle delivery queue takes over only after native release.
        local flushed, written
        if SC.Persistence.refreshCampReturnCheckpoint(checkpoint, mission.radioSession, slotSqlId) then
            flushed, written = pcall(SCSplitScreenProbe.flushGlobalModDataForWorldExit)
        end
        if not flushed or written ~= true then
            mission.scout.nextHomecomingCheckAt = SC.GameplayUtil.nowMs() + 10000
            return false, "return_delivery_save_wait"
        end
        local reason
        campActors, reason = Expedition._campRoster(camp, SC.GameplayUtil.nowMs())
        if not campActors then return false, reason end
        if campCheck(campActors, camp.core.x, camp.core.y, camp.core.z) ~= true then
            return false, "return_camp_primary_map_wait"
        end
    end
    local uiOk, uiError = pcall(destroyPlayerData, mission.leader.actor)
    if not uiOk then
        mission.technicalIssue = { reason = "return_ui_teardown_failed" }
        return false, tostring(uiError)
    end
    if mission.scout and mission.scout.kind=="home" then
        local ready,reason=SC.HomeTrip.recallReadyForRelease(mission)
        if not ready then return false,reason end
    end
    local released, value
    if camp then
        released, value = pcall(campRelease, campActors, camp.core.x, camp.core.y, camp.core.z)
    else
        released, value = pcall(SCSplitScreenProbe.releaseJoinedLeader)
    end
    if not released or value ~= true then
        mission.technicalIssue = { reason = "return_view_release_failed" }
        return false, tostring(value)
    end
    local restored, restoreReason = SC.ViewSession.released("expedition", slotSqlId)
    if restored ~= true then
        -- Native teardown has committed: report the missing follow-up without
        -- repeating actor/UI/map removal or concealing it behind a finished trip.
        if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            pcall(SC.Diagnostics.report, "view_restore", nil,
                "expedition native release committed without Lua view follow-up", restoreReason)
        end
    end
    if homecomingSpeaker and SC.LifeEvents and SC.LifeEvents.observed then
        local ids,names={},{}
        for _,member in ipairs(mission.roster) do
            if #ids<16 then ids[#ids+1]=member.id names[#names+1]=member.name or member.id end
        end
        local receipt=mission.integration
        local broughtBack
        if receipt and type(receipt.items)=="table" then
            broughtBack=0
            for _,item in ipairs(receipt.items) do if item.returned==true or item.stored==true then broughtBack=broughtBack+1 end end
        end
        SC.LifeEvents.observed("expedition_homecoming",homecomingSpeaker,{
            participants=ids,participantNames=table.concat(names,", "),
            count=broughtBack,
            outcome=intactRoster and "crew_returned" or "returned_with_losses"})
    end
    if not (mission.scout and mission.scout.kind == "home")
        and intactRoster and homecomingSpeaker ~= nil
        and SC.Dialogue and type(SC.Dialogue.say) == "function" then
        pcall(SC.Dialogue.say, homecomingSpeaker, "expedition.homecoming")
    end
    if mission.scout and mission.scout.kind == "home" then
        pendingDebrief = SC.HomeTrip.debrief(mission,
            mission.scout.home.recallByRadio and "recalled_radio" or "recalled_nearby")
    end
    return Expedition._publishReturn(pendingDebrief, slotSqlId)
end

function Expedition.cancelHome(reason, player)
    if not mission or not mission.scout or mission.scout.kind ~= "home" then return false, "home_no_trip" end
    local allowed, issue = SC.HomeTrip.canRecall(player)
    if not allowed then return false, issue end
    return SC.HomeTrip.stageRecall(mission, player, reason)
end

function Expedition.finishHome()
    if not mission or not mission.scout or mission.scout.kind ~= "home" then return false, "home_no_trip" end
    local ready, actors = true, mission.homeRelease and mission.homeRelease.actors
    if not mission.homeRelease then
        ready, actors = SC.HomeTrip.arrivalReady(mission)
        if ready ~= true then return false, actors end
    end
    if mission.scout.home.recalling or mission.scout.home.radioHold or mission.pendingRadio or mission.homeRadioRequest then return false, "home_finish_busy" end
    if not (mission.homeRelease and mission.homeRelease.nativeReleased)
        and SC.ViewSession.owner() ~= "expedition" then return false, "companion_view_owner_mismatch" end
    -- Create the durable cleanup/restock obligation before unloading anyone.
    mission.integration = mission.integration or SC.ExpeditionIntegration.create(mission)
    if not mission.integration then return false, "home_handover_unavailable" end
    SC.HomeTrip.announceArrival(mission)
    local released, slotId = SC.HomeTrip.releaseRemote(mission, actors)
    if released ~= true then
        mission.scout.home.blocker = string.sub(tostring(slotId),1,96)
        mission.technicalIssue = mission.homeRelease and {reason = mission.scout.home.blocker} or nil
        return false, slotId
    end
    lastDebrief = SC.HomeTrip.debrief(mission, "home")
    if mission.integration then queueDelivery(mission.integration) end
    SC.HomeTrip.releaseCarSave(mission)
    if mission.radioTextHooked then Events.OnDeviceText.Remove(radioTextReceived) end
    mission.terminal = "home"
    mission = nil
    reusableSlotSqlId, lastOutcome = slotId, "home"
    return true, "home"
end

-- The persistence transaction must save the finished state before detaching
-- its first native actor. Build that document without ending the live mission;
-- the retained ticket still owns teardown/retry until native release commits.
function Expedition.exportRemoteArrival(integration)
    if not mission or not mission.scout or not SC.ExpeditionIntegration.valid(integration)
        or integration.tripId ~= mission.radioSession then
        return nil, "home_remote_descriptor_unavailable"
    end
    local camp = mission.campRelease
    if camp then
        if not mission.campDebrief or not mission.returnCamp or not integration.campHandoff
            or not deliveryCanQueue(integration, true) then return nil, "return_delivery_unavailable" end
    elseif mission.scout.kind ~= "home" or mission.scout.home.recalling or integration.kind ~= "home" then
        return nil, "home_remote_descriptor_unavailable"
    end
    local deliveries = copyDeliveryList(pendingDeliveries)
    for index = #deliveries, 1, -1 do
        if deliveries[index].tripId == integration.tripId then table.remove(deliveries, index) end
    end
    while #deliveries >= DELIVERY_LIMIT do
        local removable
        for index, pending in ipairs(deliveries) do
            if pending.kind ~= "wood" and pending.kind ~= "home" and pending.kind ~= "fuel"
                and not pending.campHandoff then removable = index break end
        end
        if not removable then return nil, "home_delivery_queue_full" end
        table.remove(deliveries, removable)
    end
    deliveries[#deliveries + 1] = SC.ExpeditionIntegration.copy(integration)
    local release = camp or mission.homeRelease
    local slotId = release and release.slotId or SC.ViewSession.slotSqlId() or mission.slotSqlId
    if not validSlotSqlId(slotId) then return nil, "home_slot_identity_unavailable" end
    local debrief = camp and copyDebrief(mission.campDebrief) or SC.HomeTrip.debrief(mission, "home")
    debrief.integration = SC.ExpeditionIntegration.copy(integration)
    return {schema = 2, state = "idle", slotSqlId = slotId,
        debrief = debrief, deliveries = deliveries}
end

function Expedition.dismissHomeDebrief()
    if lastDebrief and lastDebrief.kind == "home" then lastDebrief = nil end
end

local function updateSupportCall()
    local scout = mission and mission.scout
    if not scout or scout.phase ~= "searching" then
        if mission then mission.support = nil end
        return
    end
    local current = SC.GameplayUtil.nowMs()
    local support = mission.support
    if support and (current >= support.untilAt or not support.actor
        or SC.GameplayUtil.isDead(support.actor)) then
        mission.support = nil
        support = nil
    end
    if not SC.ZombieAttack or type(SC.ZombieAttack.underAttack) ~= "function" then return end
    for _, record in ipairs(mission.roster) do
        local actor = record.actor
        if alive(record) and not SC.GameplayUtil.call(actor, "getVehicle")
            and SC.ZombieAttack.underAttack(actor, current) == true then
            if support and support.actor == actor then
                support.untilAt = math.max(support.untilAt, current + 3000)
                return
            end
            mission.lastSupportCallAt = mission.lastSupportCallAt or {}
            if not support and current - (mission.lastSupportCallAt[record.id]
                or -math.huge) >= 20000 then
                -- Count responders here: Kahlua does not reliably publish next().
                local responders, responderCount = {}, 0
                for _, ally in ipairs(mission.roster) do
                    if ally ~= record and alive(ally)
                        and SC.GameplayUtil.sameFloor(ally.actor, actor)
                        and SC.GameplayUtil.distance(ally.actor, actor) <= 12
                        and not SC.GameplayUtil.call(ally.actor, "getVehicle") then
                        responders[ally.id] = true
                        responderCount = responderCount + 1
                    end
                end
                if responderCount > 0 then
                    mission.support = { actor = actor, responders = responders,
                        untilAt = current + 8000 }
                    mission.lastSupportCallAt[record.id] = current
                    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
                        SC.Dialogue.say(actor, "expedition.support_call")
                    end
                    return
                end
            end
        end
    end
end

function Expedition.pulse()
    if SC.HandoverRescue and SC.HandoverRescue.suspends('expedition') then return false,'handover_suspended' end
    if mission == nil then return false, "no_mission" end
    local reply = mission.pendingStatusReply
    if reply and SC.GameplayUtil.nowMs() >= reply.due then
        mission.pendingStatusReply = nil
        reply.finish()
    end
    local arrival = mission.campRelease or mission.homeRelease
    if arrival and arrival.deadViewReleased then
        local complete,reason = SC.Persistence.completeDeadRemoteArrival(
            arrival.token, arrival.actors, Expedition.export(), mission.campRelease and "camp" or nil)
        if not complete then return false,reason end
        mission,lastOutcome = nil,"all_dead"
        return true,lastOutcome
    end
    if mission.campRelease then
        local settled, reason = Expedition._settleCampRelease()
        if mission == nil or not settled and reason ~= "remote_arrival_all_dead" then
            return settled, reason
        end
    end
    if mission.terminal then return false, mission.terminal end
    -- A durable remote handover can have detached live actors already. Retry
    -- its native ticket before ordinary liveness/casualty handling.
    if mission.homeRelease then
        local release = mission.homeRelease
        local allDead = release.committed ~= true and type(release.actors) == "table" and #release.actors > 0
        for _,actor in ipairs(release.actors or {}) do
            if SC.GameplayUtil.isDead(actor) ~= true then allDead = false break end
        end
        if allDead then
            for _,record in ipairs(mission.roster) do if alive(record) then allDead = false break end end
        end
        if not allDead then return Expedition.finishHome() end
    end
    -- Build 42's slot-1 ISHotbar:update() makes a non-joypad bar visible,
    -- while ISHotbar:render() hides every slot above zero. That oscillates the
    -- numbered bar every frame in the companion view. This AI slot has no
    -- hotbar input; remove only its panel from the UI manager once created.
    if mission.leader ~= nil and mission.leader.actor ~= nil
        and getSpecificPlayer(1) == mission.leader.actor
        and type(getPlayerHotbar) == "function" then
        local ok, hotbar = pcall(getPlayerHotbar, 1)
        if ok and hotbar ~= nil and hotbar ~= mission.hiddenHotbar
            and type(hotbar.setVisible) == "function"
            and type(hotbar.removeFromUIManager) == "function" then
            hotbar:setVisible(false)
            hotbar:removeFromUIManager()
            mission.hiddenHotbar = hotbar
        end
    end
    if mission.restoring then
        -- The saved leader's pending snapshot names an authoritative tile. A
        -- hidden native co-op actor may load that tile; the ordinary persistence
        -- owner then restores every exact saved team member into the same world.
        -- Queue the loader once and keep the mission paused until it is replaced.
        if not mission.bootstrapQueued and not mission.bootstrapFailed
            and SCSplitScreenProbe ~= nil
            and getSpecificPlayer(1) == nil then
            local candidate = Expedition.restartBootstrapCandidate()
            if candidate ~= nil then
                local world = type(getWorld) == "function" and getWorld() or nil
                local cell = world and world:getCell()
                if cell ~= nil and cell:getGridSquare(candidate.x,
                    candidate.y, candidate.z) == nil then
                    -- A previous view can still be draining its lighting worker.
                    -- Retry without recording a permanent cold-loader failure.
                    if type(SCSplitScreenProbe.lightingTransitionPending) == "function" then
                        local inspected, pending = pcall(SCSplitScreenProbe.lightingTransitionPending)
                        if inspected and pending == true then
                            return false, "expedition_restart_lighting_pending"
                        end
                    end
                    local ok, loader = pcall(
                        SCSplitScreenProbe.startColdCompanionProbe,
                        candidate.x, candidate.y, candidate.z,
                        candidate.slotSqlId or -1)
                    if not ok or loader == nil then
                        mission.bootstrapFailed = true
                        mission.technicalIssue = {
                            reason = "expedition_restart_loader_failed",
                            detail = tostring(loader),
                        }
                        return false, "expedition_restart_loader_failed"
                    end
                    mission.bootstrapQueued = true
                    mission.bootstrapActor = loader
                    -- Disposable playtest diagnostics retain the disposed actor
                    -- so the live harness can verify world removal after handoff.
                    mission.lastBootstrapActor = loader
                    mission.technicalIssue = {
                        reason = "expedition_restart_loading_native_team",
                    }
                end
            end
        end
        local allReady = true
        for _, record in ipairs(mission.roster) do
            if mission.survivors[record.id] then
                local restored = SC.Registry.byId(record.id)
                record.actor = restored and restored.actor or nil
                if alive(record) then
                    mission.members[record.actor] = true
                else
                    allReady = false
                end
            end
        end
        if not allReady then
            return false, "expedition_restart_waiting_for_native_team"
        end
        local leader = mission.leader
        if not alive(leader) then
            for _, record in ipairs(mission.roster) do
                if alive(record) then leader = record break end
            end
        end
        if not alive(leader) then
            return false, "expedition_restart_has_no_living_leader"
        end
        if mission.restoreViewRetryAt
            and SC.GameplayUtil.nowMs() < mission.restoreViewRetryAt then
            return false, "expedition_restart_view_retry_pending"
        end
        local slot = getSpecificPlayer(1)
        if slot ~= nil then
            if slot ~= leader.actor then
                if SCSplitScreenProbe.isColdProbe(slot) ~= true
                    or (mission.bootstrapActor ~= nil
                        and slot ~= mission.bootstrapActor) then
                    return false, "expedition_restart_second_slot_occupied"
                end
                if holdColdHandoffForTest then
                    return false, "expedition_restart_handoff_held_for_test"
                end
                local ok, replaced = pcall(
                    SCSplitScreenProbe.replaceColdProbeWithRestoredLeader,
                    leader.actor, mission.slotSqlId or -1)
                if not ok or replaced ~= true then
                    mission.restoreViewRetryAt = SC.GameplayUtil.nowMs() + 1000
                    mission.technicalIssue = {
                        reason = "expedition_restart_handoff_failed",
                        detail = tostring(replaced),
                    }
                    return false, "expedition_restart_handoff_failed"
                end
            elseif SCSplitScreenProbe.isLeader(slot) ~= true then
                return false, "expedition_restart_second_slot_occupied"
            end
        else
            if mission.bootstrapQueued then
                return false, "expedition_restart_loader_pending"
            end
            local ok, promoted = SC.ViewSession.claim("expedition",
                leader.actor, mission.slotSqlId)
            if not ok then
                mission.restoreViewRetryAt = SC.GameplayUtil.nowMs() + 1000
                mission.technicalIssue = {
                    reason = "expedition_restart_view_unavailable",
                    detail = tostring(promoted),
                }
                return false, "expedition_restart_view_unavailable"
            end
        end
        mission.leader = leader
        local liveSqlId = SCSplitScreenProbe.leaderSqlId()
        if type(liveSqlId) == "number" and liveSqlId >= 2 then
            mission.slotSqlId = liveSqlId
        end
        local adopted, adoptReason = SC.ViewSession.adopt("expedition",
            leader.actor, mission.slotSqlId)
        if not adopted then
            mission.technicalIssue = { reason = "expedition_restart_view_owner_failed",
                detail = tostring(adoptReason) }
            return false, "expedition_restart_view_owner_failed"
        end
        mission.restoring = nil
        mission.bootstrapQueued = nil
        mission.bootstrapActor = nil
        mission.bootstrapFailed = nil
        mission.restoreViewRetryAt = nil
        mission.technicalIssue = nil
        if mission.vehicleRestoreIssue and mission.scout then
            local x, y, z = SC.GameplayUtil.position(leader.actor)
            if x and y and z then
                mission.scout.trail = { { x = math.floor(x),
                    y = math.floor(y), z = math.floor(z) } }
                mission.scout.returnIndex = nil
                mission.scout.trailReturn = nil
                mission.scout.roadRoute = nil
                mission.scout.road = nil
                mission.scout.lastStalledTarget = nil
                mission.scout.replans = 0
            end
        end
        if Events and Events.OnDeviceText then
            Events.OnDeviceText.Add(radioTextReceived)
            mission.radioTextHooked = true
        end
        return true, "expedition_resumed"
    end
    -- Keep each ready native corpse in the game's live chunk graph while the
    -- expedition's second view continues moving across map boundaries.
    for _, record in ipairs(mission.roster) do
        if record.actor ~= nil and record.actor:isDead() == true then
            local readyOk, corpseReady = pcall(record.actor.isCorpseReady,
                record.actor)
            if readyOk and corpseReady == true then
                local stagedOk, staged = pcall(
                    SCSplitScreenProbe.stageDeadCorpseChunk, record.actor)
                if not stagedOk or staged ~= true then
                    mission.technicalIssue = {
                        reason = "expedition_corpse_retention_failed",
                        detail = tostring(staged),
                    }
                    return false, tostring(staged)
                end
            end
        end
    end
    if alive(mission.leader) then
        updateSupportCall()
        updateWaypointCohesion()
        pulseScout()
        if mission == nil then return true, "returned" end
        -- Speech reads the itinerary after this pulse; it never changes it.
        if SC.WorkVoice and type(SC.WorkVoice.expeditionPulse) == "function" then
            pcall(SC.WorkVoice.expeditionPulse, mission, SC.GameplayUtil.nowMs())
        end
        return false, mission.cohesionHold and "expedition_regroup"
            or "leader_alive"
    end
    cancelFishingPreparation()
    local forageStopped, forageReason = Expedition._stopForageWork(mission, "expedition_leader_dead")
    if forageStopped ~= true then return false, forageReason or "forage_action_settling" end
    local trapStopped, trapReason = Expedition._stopTrapLineWork(mission, "expedition_leader_dead")
    if trapStopped ~= true then return false, trapReason or "trap_line_action_settling" end
    if mission.scout and mission.scout.wood then
        local stopped, reason = SC.ExpeditionWood.stop(mission.scout.wood, "expedition_leader_dead")
        if stopped ~= true then return false, reason or "wood_work_settling" end
    end
    if mission.scout and mission.scout.vehicle
        and mission.scout.vehicle.state ~= "abandoned" then
        local recovered, reason = SC.ExpeditionCar.recoverDeadDriver(mission)
        if recovered ~= true then
            return false, reason or "driver_dead_recovery"
        end
    end
    for _, record in ipairs(mission.roster) do
        if record ~= mission.leader and alive(record) then
            local ok, handed = pcall(SCSplitScreenProbe.handoff, record.actor)
            if ok and handed == record.actor then
                mission.leader = record
                mission.pendingRadio = nil
                mission.radioAuthorization = nil
                return true, record.id
            end
            return false, tostring(handed)
        end
    end
    -- Registry retirement can precede the native death transition. The
    -- second chunk map must stay loaded until every dead actor has a native
    -- corpse; unloading it earlier strands the pending bridge ownership.
    for _, record in ipairs(mission.roster) do
        if mission.survivors == nil or mission.survivors[record.id] then
            if record.actor == nil or record.actor:isDead() ~= true then
                return false, "member_pending_death"
            end
            local readyOk, corpseReady = pcall(record.actor.isCorpseReady,
                record.actor)
            if not readyOk or corpseReady ~= true then
                return false, "member_corpse_pending"
            end
        end
    end
    -- Build 42 clears static corpses while unloading the remote chunk map.
    -- Retain exact native chunk bytes before releasing the final view.
    for _, record in ipairs(mission.roster) do
        if mission.survivors == nil or mission.survivors[record.id] then
            local stagedOk, staged = pcall(
                SCSplitScreenProbe.stageDeadCorpseChunk, record.actor)
            if not stagedOk or staged ~= true then
                mission.technicalIssue = { reason = "all_dead_corpse_save_failed" }
                return false, tostring(staged)
            end
        end
    end
    local woodRecovery
    if mission.scout and mission.scout.wood then
        mission.scout.wood.endReason = "all_dead"
        woodRecovery = mission.integration or SC.ExpeditionIntegration.create(mission)
        if not woodRecovery then return false, "wood_recovery_record_unavailable" end
        SC.ExpeditionIntegration.refresh(woodRecovery)
    elseif mission.scout and mission.scout.fuel then
        local stopped,why=SC.ExpeditionFuel.stop(mission,"all_dead")
        if not stopped then return false,why end
        mission.scout.fuel.endReason="all_dead"
        if mission.scout.fuel.generator then mission.scout.fuel.generatorWarning="fuel_generator_left_for_manual_recovery" end
        woodRecovery=mission.integration or SC.ExpeditionIntegration.create(mission)
        if not woodRecovery then return false,"fuel_recovery_record_unavailable" end
        SC.ExpeditionIntegration.refresh(woodRecovery)
    end
    -- Stock split-screen teardown removes all slot-1 panels and their update
    -- callbacks. They otherwise keep dereferencing a cleared player slot.
    if type(destroyPlayerData) ~= "function" then
        return false, "player_ui_teardown_unavailable"
    end
    local slotSaved, releasedSlotSqlId = pcall(
        SCSplitScreenProbe.persistDeadLeaderSlotForReuse)
    if not slotSaved or not validSlotSqlId(releasedSlotSqlId) then
        mission.technicalIssue = { reason = "all_dead_slot_save_failed" }
        return false, tostring(releasedSlotSqlId)
    end
    local uiOk, uiError = pcall(destroyPlayerData, mission.leader.actor)
    if not uiOk then
        mission.technicalIssue = { reason = "all_dead_ui_teardown_failed" }
        return false, tostring(uiError)
    end
    local ok, released = pcall(SCSplitScreenProbe.releaseDeadLeader)
    if not ok or released ~= true then
        mission.technicalIssue = { reason = "all_dead_view_release_failed" }
        return false, tostring(released)
    end
    SC.ViewSession.released("expedition", releasedSlotSqlId)
    if mission.scout and mission.scout.kind == "home" then SC.HomeTrip.releaseCarSave(mission) end
    if SC.ExpeditionCar and SC.ExpeditionCar.releaseCampSave then
        SC.ExpeditionCar.releaseCampSave(mission)
    end
    if arrival then arrival.deadViewReleased = true end
    mission.terminal = "all_dead"
    if validSlotSqlId(releasedSlotSqlId) then
        reusableSlotSqlId = releasedSlotSqlId
    end
    mission.pendingRadio = nil
    mission.radioAuthorization = nil
    if mission.radioTextHooked then
        Events.OnDeviceText.Remove(radioTextReceived)
        mission.radioTextHooked = false
    end
    if woodRecovery then
        lastDebrief = mission.scout.fuel and SC.ExpeditionFuel.debrief(mission) or searchDebrief(mission.scout)
        lastDebrief.integration = SC.ExpeditionIntegration.copy(woodRecovery)
        queueDelivery(woodRecovery)
    end
    if arrival then
        local complete,reason = SC.Persistence.completeDeadRemoteArrival(
            arrival.token, arrival.actors, Expedition.export(), mission.campRelease and "camp" or nil)
        if not complete then return false,reason end
    end
    mission = nil
    lastOutcome = "all_dead"
    return true, lastOutcome
end

-- Older add-ons can still call the original waypoint methods on this table.
Expedition.stageTestWaypoint = Expedition.stageRouteWaypoint
Expedition.clearTestWaypoint = Expedition.clearRouteWaypoint
Expedition.noteTestWaypointArrived = Expedition.noteRouteWaypointArrived
Expedition.testWaypointFor = Expedition.routeWaypointFor
Expedition.testWaypointActiveFor = Expedition.routeWaypointActiveFor

if SC.SaveSections then SC.SaveSections.publish("Expedition", Expedition) end
