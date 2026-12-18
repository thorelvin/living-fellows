-- SPDX-License-Identifier: MIT
-- Shared fishing visuals for camp duty, expeditions and authored encounters.
-- The game owns the ordinary fish simulation and Navigation owns approaches.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.ExpeditionKinds and type(require) == "function" then require "SCExpeditionKinds" end
SC.Fishing = SC.Fishing or {}
local Angling = SC.Fishing

local states = setmetatable({}, { __mode = "k" })
local scriptedResults = setmetatable({}, { __mode = "k" })
local preparations = setmetatable({}, { __mode = "k" })
local preparationBlocked = setmetatable({}, { __mode = "k" })
local engineRetryAt = setmetatable({}, { __mode = "k" })
local lastPartyFishingLineAt = -math.huge
local SEARCH_RADIUS = 24
local SCAN_BUDGET = 180
local CAST_SAMPLE_BUDGET = 16
local RANKED_CASTS = 8
local CAST_APPROACH_WAIT_MS = 2500
local DEBRIS_BEFORE_RESURVEY = 3
local CAST_DELAY = 1100
local PICKUP_DELAY = 2200
local SCRIPTED_HOOK_DELAY = 6000
local SCRIPTED_CAST_TIMEOUT = 4000
local ENGINE_RETRY_DELAY = 60000
local CAMP_CATCH_TAG = "SC_CampFishingCatch"
local NET_CATCH_TAG = "SC_CampFishingNetCatch"
local CAMP_DELIVERY_COUNT = 3
local CAMP_DELIVERY_LOAD_RATIO = 0.70
local BANK_GROUP_SIZE = 24
local BANK_DIRECTIONS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
-- One shoreline scan serves every page of the expedition picker.
local BANK_LIST_CACHE_MS = 30000
local MAX_BANK_RADIUS = 1000
local LOADED_BANK_SCAN_RADIUS = 200
local bankListCache

local function U() return SC.GameplayUtil end
local function now() return U().nowMs() end
local function water(square)
    return square and SC.Topology and SC.Topology.squareIsWater(square) == true
end

local function point(square)
    return { x = square:getX(), y = square:getY(), z = square:getZ() }
end

local function isBank(square)
    return square and square:getZ() == 0 and not water(square)
        and U().isSquareFree(square)
end

local function castAt(square, dx, dy)
    local x, y = square:getX(), square:getY()
    local first = U().loadedSquare({ x = x + dx, y = y + dy, z = 0 })
    local second = U().loadedSquare({ x = x + 2 * dx, y = y + 2 * dy, z = 0 })
    if not water(first) or not water(second) then return nil end
    local castX, castY = x + 2 * dx + 0.5, y + 2 * dy + 0.5
    if Fishing and Fishing.isNoFishZone
        and Fishing.isNoFishZone(castX, castY) then return nil end
    return { bank = point(square), water = { x = castX, y = castY, z = 0 },
        dx = dx, dy = dy }
end

local function usableBank(square)
    if not isBank(square) then return nil end
    for _, direction in ipairs(BANK_DIRECTIONS) do
        local site = castAt(square, direction[1], direction[2])
        if site then return site end
    end
    return nil
end

Angling.usableBank = usableBank

-- A loaded shore is confirmed by game squares. Mapped shores farther away
-- are labelled possible until a companion arrives and checks the real bank.
local function bankRow(site, originX, originY)
    local bank = site.bank
    local distance = math.floor(math.sqrt((bank.x - originX)^2
        + (bank.y - originY)^2) + 0.5)
    return { id = "bank:" .. bank.x .. ":" .. bank.y,
        anchor = bank, water = site.water, kind = "fishing_bank",
        label = "Fishing bank " .. bank.x .. ", " .. bank.y,
        distance = distance, distanceSq = (bank.x - originX)^2
            + (bank.y - originY)^2,
        knowledge = "loaded_water_confirmed" }
end

-- The minimap identifies the source map XML even where game squares are not
-- loaded. The bridge reads its water polygons for possible remote shores;
-- the arrival scan still has to find a real, free bank before anyone casts.
local function mapWorld()
    if SC.ExpeditionTargets and SC.ExpeditionTargets.mapData then
        return SC.ExpeditionTargets.mapData
    end
    local mini = type(getPlayerMiniMap) == "function"
        and getPlayerMiniMap(0) or nil
    local javaMap = mini and mini.inner and mini.inner.javaObject
    -- UIWorldMap.getWorldMap exists in Java but is not exposed to stock Lua.
    -- The narrow bridge returns it only after its feature data is loaded.
    if not javaMap or not SCBridge or not SCBridge.loadedWorldMap then
        return nil
    end
    return SCBridge.loadedWorldMap(javaMap)
end

local function mapBankRow(x, y, originX, originY)
    local dx, dy = x - originX, y - originY
    return { id = "bank:" .. x .. ":" .. y,
        anchor = { x = x, y = y, z = 0 }, kind = "fishing_bank",
        label = "Possible fishing shore " .. x .. ", " .. y,
        distance = math.floor(math.sqrt(dx * dx + dy * dy) + 0.5),
        distanceSq = dx * dx + dy * dy,
        knowledge = "map_water_unconfirmed" }
end

local function addMapBanks(world, ox, oy, radius, groups)
    if not SCBridge or type(SCBridge.mappedFishingBanks) ~= "function" then
        return false
    end
    local encoded = SCBridge.mappedFishingBanks(world, ox, oy, radius)
    if type(encoded) ~= "string" then return false end
    for sx, sy in string.gmatch(encoded, "(%d+):(%d+)") do
        local x, y = tonumber(sx), tonumber(sy)
        local row = mapBankRow(x, y, ox, oy)
        local key = math.floor(x / BANK_GROUP_SIZE)
            .. ":" .. math.floor(y / BANK_GROUP_SIZE)
        local old = groups[key]
        if not old or (old.knowledge ~= "loaded_water_confirmed"
            and row.distanceSq < old.distanceSq) then
            groups[key] = row
        end
    end
    return true
end

function Angling.bankById(actor, id, radius, selectedMap, confirmedOnly)
    local sx, sy
    if type(id) == "string" then
        sx, sy = id:match("^bank:(%d+):(%d+)$")
    end
    local x, y = tonumber(sx), tonumber(sy)
    local ox, oy
    if actor then ox, oy = U().position(actor) end
    radius = tonumber(radius)
    if not x or not y or not ox or not oy or not radius
        or radius < 1 or radius > (selectedMap and 5000 or MAX_BANK_RADIUS) or x > 30000 or y > 30000
        or (x - ox)^2 + (y - oy)^2 > radius * radius then
        return nil, "fishing_bank_out_of_range"
    end
    local loaded = U().loadedSquare({ x = x, y = y, z = 0 })
    if loaded then
        local site = usableBank(loaded)
        if not site then return nil, "fishing_bank_unavailable" end
        return bankRow(site, ox, oy)
    end
    if confirmedOnly then return nil, "fishing_bank_unavailable" end
    local ok, plausible = pcall(function()
        local world = selectedMap or mapWorld()
        return world and SCBridge.mappedFishingBankPlausible
            and SCBridge.mappedFishingBankPlausible(world, x, y)
    end)
    if ok and plausible then return mapBankRow(x, y, ox, oy) end
    return nil, "fishing_bank_unavailable"
end

-- A distant trip uses a small query around the click, not a larger global scan.
function Angling.bankNearPoint(actor, at, range, selectedMap, confirmedOnly)
    local world = selectedMap or mapWorld()
    local candidates, seen = {}, {}
    local mapRadius = confirmedOnly and math.min(tonumber(range) or 32, MAX_BANK_RADIUS) or 32
    local function add(x, y)
        if x < 0 or y < 0 or x > 30000 or y > 30000 then return end
        local id = "bank:" .. x .. ":" .. y
        if not seen[id] and #candidates < 512 then
            seen[id] = true
            local gap = (x-at.x)^2 + (y-at.y)^2
            if gap <= mapRadius^2 then candidates[#candidates+1] = {id=id,gap=gap} end
        end
    end
    add(at.x, at.y)
    if world and SCBridge and SCBridge.mappedFishingBanks then
        local encoded = SCBridge.mappedFishingBanks(world, at.x, at.y, mapRadius)
        if type(encoded) == "string" then
            for x,y in encoded:gmatch("(%d+):(%d+)") do add(tonumber(x),tonumber(y)) end
        end
    end
    for radius=1,32 do
        for _,direction in ipairs({{1,0},{-1,0},{0,1},{0,-1},{1,1},{1,-1},{-1,1},{-1,-1}}) do
            local x,y=at.x+direction[1]*radius,at.y+direction[2]*radius
            if U().loadedSquare({x=x,y=y,z=0}) then add(x,y) end
        end
    end
    table.sort(candidates,function(a,b) if a.gap~=b.gap then return a.gap<b.gap end return a.id<b.id end)
    for _,candidate in ipairs(candidates) do
        local bank = Angling.bankById(actor, candidate.id, range, world, confirmedOnly)
        if bank then return bank end
    end
    return nil,"fishing_bank_unavailable"
end

function Angling.bankCandidates(actor, radius, limit, offset, refresh)
    local ox, oy
    if actor then ox, oy = U().position(actor) end
    radius, limit, offset = tonumber(radius), tonumber(limit), tonumber(offset) or 0
    if not ox or not oy or not radius or radius < 1 or radius > MAX_BANK_RADIUS
        or radius ~= math.floor(radius) or not limit or limit < 1
        or limit > 32 or limit ~= math.floor(limit) or offset < 0
        or offset > 4096 or offset ~= math.floor(offset) then
        return nil, "invalid_fishing_bank_query"
    end
    ox, oy = math.floor(ox), math.floor(oy)
    -- Loaded squares are only useful near the active player stream. Scan at
    -- most 200 tiles here; mapped water supplies the distant candidates.
    -- Paging reuses one scan and the picker's Refresh rescans.
    local cached = bankListCache
    if refresh ~= true and cached and cached.x == ox and cached.y == oy
        and cached.radius == radius and now() - cached.at < BANK_LIST_CACHE_MS then
        local page = {}
        for index = offset + 1, math.min(#cached.rows, offset + limit) do
            page[#page + 1] = cached.rows[index]
        end
        return page, nil, #cached.rows
    end
    local cell = type(getCell) == "function" and getCell() or nil
    local function squareAt(x, y)
        if cell then return cell:getGridSquare(x, y, 0) end
        return U().loadedSquare({ x = x, y = y, z = 0 })
    end
    local groups, rows = {}, {}
    local loadedRadius = math.min(radius, LOADED_BANK_SCAN_RADIUS)
    for x = math.max(0, ox - loadedRadius), ox + loadedRadius do
        for y = math.max(0, oy - loadedRadius), oy + loadedRadius do
            if (x - ox)^2 + (y - oy)^2 <= radius * radius
                and water(squareAt(x, y)) then
                for _, direction in ipairs(BANK_DIRECTIONS) do
                    local bank = squareAt(x - direction[1],
                        y - direction[2])
                    local site = usableBank(bank)
                    if site then
                        local row = bankRow(site, ox, oy)
                        if row.distance >= 8 and row.distance <= radius then
                            local key = math.floor(site.bank.x / BANK_GROUP_SIZE)
                                .. ":" .. math.floor(site.bank.y / BANK_GROUP_SIZE)
                            local old = groups[key]
                            if not old or row.distanceSq < old.distanceSq then
                                groups[key] = row
                            end
                        end
                    end
                end
            end
        end
    end
    local mapError
    local ok, err = pcall(function()
        local world = mapWorld()
        if world and not addMapBanks(world, ox, oy, radius, groups) then
            mapError = SCBridge and SCBridge.getLastFailure
                and SCBridge.getLastFailure() or "mapped bank bridge unavailable"
        end
    end)
    if not ok then mapError = tostring(err) end
    if mapError and SC.Diagnostics and SC.Diagnostics.report then
        SC.Diagnostics.report("fishing-map", nil,
            "mapped shore lookup failed", mapError)
    end
    for _, row in pairs(groups) do rows[#rows + 1] = row end
    table.sort(rows, function(a, b)
        if a.distanceSq ~= b.distanceSq then return a.distanceSq < b.distanceSq end
        return a.id < b.id
    end)
    if #rows == 0 and mapError then
        return nil, "fishing_map_lookup_failed", 0
    end
    bankListCache = { x = ox, y = oy, radius = radius, at = now(), rows = rows }
    local result = {}
    for index = offset + 1, math.min(#rows, offset + limit) do
        result[#result + 1] = rows[index]
    end
    return result, nil, #rows
end

local function reserved(actor, site)
    for other, state in pairs(states) do
        if other ~= actor and state.site and state.phase ~= "failed"
            and (state.site.bank.x == site.bank.x and state.site.bank.y == site.bank.y
                or state.mode == "expedition" and state.site.water.x == site.water.x
                    and state.site.water.y == site.water.y) then return true end
    end
    return false
end

local function eligibleSite(site, rect)
    if not site or not rect.catchRadius then return site ~= nil end
    local dx = site.water.x - rect.catchX
    local dy = site.water.y - rect.catchY
    return dx * dx + dy * dy <= rect.catchRadius * rect.catchRadius
end

local function scanRects(actor, state, rects, accepts)
    local count = 0
    while state.scanRectIndex <= #rects and count < SCAN_BUDGET do
        local rect = rects[state.scanRectIndex]
        local width = rect.x2 - rect.x1 + 1
        local total = width * (rect.y2 - rect.y1 + 1)
        while state.scanIndex < total and count < SCAN_BUDGET do
            local index = state.scanIndex
            state.scanIndex = index + 1
            count = count + 1
            local x = rect.x1 + index % width
            local y = rect.y1 + math.floor(index / width)
            local square = U().loadedSquare({ x = x, y = y, z = 0 })
            local site = usableBank(square)
            if eligibleSite(site, rect) and not reserved(actor, site)
                and (not accepts or accepts(site, rect))
                and (not U().movingBlocker
                    or U().movingBlocker(square, actor) == nil) then
                local score = U().distanceSq(actor, site.bank)
                if not state.bestScore or score < state.bestScore then
                    state.bestCandidate, state.bestScore = site, score
                    if accepts then site.zoneId = rect.id end
                end
            end
        end
        if state.scanIndex >= total then
            state.scanRectIndex, state.scanIndex = state.scanRectIndex + 1, 0
        end
    end
    if state.scanRectIndex > #rects then
        if state.bestCandidate and reserved(actor, state.bestCandidate) then
            state.scanRectIndex, state.scanIndex = 1, 0
            state.bestCandidate, state.bestScore = nil, nil
            state.nextScanAt = now() + 5000
            return nil, "waiting_for_bank"
        end
        state.site = state.bestCandidate
        return state.site, state.site and "bank_found" or "no_fishing_water"
    end
    return nil, "scanning_water"
end

local function campRects()
    local base = SC.BaseLife and SC.BaseLife.active()
    if not base then return nil end
    local rects = {}
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "fishing" and zone.z == 0 then
            rects[#rects + 1] = zone
        end
    end
    return #rects > 0 and rects or nil
end

local function fishingLevel(actor)
    local level = Perks and Perks.Fishing
        and U().call(actor, "getPerkLevel", Perks.Fishing)
    return math.max(0, math.min(10, math.floor(tonumber(level) or 0)))
end

local function nextFishWeight(actor)
    local utils = Fishing and Fishing.Utils
    local level = fishingLevel(actor)
    local limit = utils and utils.skillSizeLimit and utils.skillSizeLimit[level]
    if type(limit) ~= "number" or limit <= 0 then return nil end
    local maximum = limit
    if level >= 8 then
        for _, species in ipairs(Fishing.fishes or {}) do
            if species.maxWeight and species.maxWeight <= limit then
                maximum = math.max(maximum, species.trophyWeight or 0)
            end
        end
    end
    -- Build 42 converts the species weight to inventory weight at landing.
    return 2.2 * maximum
end

local function castKey(site)
    return site.water.x .. ":" .. site.water.y
end

local function sampleCast(site, level)
    -- Match the stock abundance and fish/debris rolls without consuming RNG.
    local utils = Fishing and Fishing.Utils
    if not utils or not utils.getFishNumParams or not FishSchoolManager then return false end
    local ok, school, debris = pcall(function()
        local x, y = site.water.x, site.water.y
        return utils.getFishNumParams(x, y),
            FishSchoolManager.getInstance():getTrashAbundance(x, y)
    end)
    if not ok or type(school) ~= "table" or type(school.value) ~= "number"
        or type(school.coeff) ~= "number" or type(debris) ~= "number"
        or debris ~= debris or school.value ~= school.value
        or school.coeff ~= school.coeff then return false end
    if school.value <= 0 then return school.coeff * (0.1 + level / 20) / 4 end
    local low, high = level / 30, 0.5 + level / 20
    local clean = level >= 9 and 0.2 or level >= 7 and 0.6
        or level >= 5 and 0.8 or 1
    return school.coeff * math.max(0, math.min(1, (high - debris * clean) / (high - low)))
end

local function standAvailable(actor, square)
    return (not U().movingBlocker or U().movingBlocker(square, actor) == nil)
        and (not U().safehouseBlocker or not U().safehouseBlocker(square, actor))
end

local function expeditionStand(actor, site)
    local square = U().loadedSquare(site.bank)
    if isBank(square) and standAvailable(actor, square) and not reserved(actor, site)
        and castAt(square, site.dx, site.dy) then return square end
end

local function rankCast(survey, site)
    local ranked = survey.ranked
    for index, entry in ipairs(ranked) do
        if entry.bank.x == site.bank.x and entry.bank.y == site.bank.y then
            if entry.score >= site.score then return end
            table.remove(ranked, index)
            break
        end
    end
    ranked[#ranked + 1] = site
    table.sort(ranked, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        if a.distance ~= b.distance then return a.distance < b.distance end
        if a.bank.y ~= b.bank.y then return a.bank.y < b.bank.y end
        return a.bank.x < b.bank.x
    end)
    if #ranked > RANKED_CASTS then ranked[#ranked] = nil end
end

local function surveyExpeditionBank(actor, survey, rect)
    local width = rect.x2 - rect.x1 + 1
    local total = width * (rect.y2 - rect.y1 + 1)
    local sampled, scanned = 0, 0
    while survey.index < total and scanned < SCAN_BUDGET do
        local x = rect.x1 + survey.index % width
        local y = rect.y1 + math.floor(survey.index / width)
        local square = U().loadedSquare({ x = x, y = y, z = 0 })
        if isBank(square) then
            for index = survey.direction, #BANK_DIRECTIONS do
                local direction = BANK_DIRECTIONS[index]
                local site = castAt(square, direction[1], direction[2])
                if eligibleSite(site, rect) then
                    survey.hasWater = true
                    if standAvailable(actor, square) and not reserved(actor, site) then
                        local key = castKey(site)
                        if survey.samples[key] == nil then
                            if sampled >= CAST_SAMPLE_BUDGET then
                                survey.direction = index
                                return false
                            end
                            survey.samples[key] = sampleCast(site, survey.level)
                            sampled = sampled + 1
                        end
                        site.score = survey.samples[key]
                        site.distance = U().distanceSq(actor, site.bank)
                        if not survey.nearest or site.distance < survey.nearest.distance then
                            survey.nearest = site
                        end
                        if site.score ~= false then rankCast(survey, site) end
                    end
                end
            end
        end
        survey.index, survey.direction = survey.index + 1, 1
        scanned = scanned + 1
    end
    return survey.index >= total
end

local function testCastApproach(actor, survey, square, snapshot)
    local source = U().squareOf(actor)
    local sourceKey = U().squareKey(source)
    if sourceKey and sourceKey == U().squareKey(square) then return true end
    local nav = SC.Navigation
    if not source or not nav or not nav.beginPathSearch or not nav.resumePathSearch then
        return false
    end
    local current = now()
    survey.approachAt = survey.approachAt or current
    -- A difficult optional approach cannot keep the angler from a nearby cast.
    if current - survey.approachAt >= CAST_APPROACH_WAIT_MS then return false end
    if survey.sourceKey ~= sourceKey or not survey.job then
        survey.sourceKey = sourceKey
        survey.job = nav.beginPathSearch(source, square, snapshot, {
            actor = actor, nodeBudget = 1800,
        })
    end
    if not survey.job then return false end
    local status, path, reason = nav.resumePathSearch(survey.job, 96)
    if status == "pending" then return nil end
    survey.job = nil
    return status == "complete" and reason == nil and path ~= nil and #path >= 2
end

local function expeditionSite(actor, state, rect, snapshot)
    local survey = state.castSurvey
    if not survey then
        survey = { index = 0, direction = 1, level = fishingLevel(actor),
            ranked = {}, samples = {}, candidate = 1 }
        state.castSurvey = survey
    end
    if not survey.ready then
        if not surveyExpeditionBank(actor, survey, rect) then return nil, "scanning_water" end
        survey.ready = true
        if survey.nearest then
            local found = false
            for _, site in ipairs(survey.ranked) do
                if site.bank.x == survey.nearest.bank.x and site.bank.y == survey.nearest.bank.y then
                    found = true
                    break
                end
            end
            if not found then survey.ranked[#survey.ranked + 1] = survey.nearest end
        end
    end
    local previous = state.site
    if previous and (not eligibleSite(previous, rect) or not expeditionStand(actor, previous)) then
        previous = nil
    end
    local site = survey.ranked[survey.candidate]
    local previousScore = previous and survey.samples[castKey(previous)]
    if previous and (not site or not site.score or not previousScore
        or site.score <= previousScore) then
        site = previous
    elseif site then
        local square = expeditionStand(actor, site)
        local reachable = square and testCastApproach(actor, survey, square, snapshot)
        if reachable ~= true then
            if reachable == false or not square then
                survey.candidate, survey.job = survey.candidate + 1, nil
                survey.approachAt = nil
            end
            return nil, "scanning_water"
        end
    end
    state.site, state.castSurvey, state.resurvey = site, nil, nil
    if site then
        if site ~= previous and U().diagnostic then
            U().diagnostic("fishing-bank", actor, "bank=" .. site.bank.x .. "," .. site.bank.y
                .. " cast=" .. site.water.x .. "," .. site.water.y .. " score=" .. tostring(site.score))
        end
        return site, "bank_found"
    end
    if survey.hasWater then
        state.nextScanAt = now() + 5000
        return nil, "waiting_for_bank"
    end
    return nil, "no_fishing_water"
end

local function siteFor(actor, state, mode, request, snapshot, accepts)
    if state.site and not state.resurvey then return state.site, "bank_found" end
    if state.nextScanAt and now() < state.nextScanAt then
        return nil, "waiting_for_bank"
    end
    state.nextScanAt = nil
    local rects
    if mode == "camp" then
        rects = campRects()
        if not rects then return nil, "fishing_zone_missing" end
    else
        local destination = request and request.destination
        if not destination then return nil, "fishing_destination_missing" end
        local x, y = math.floor(destination.x), math.floor(destination.y)
        rects = { { x1 = math.max(0, x - SEARCH_RADIUS),
            y1 = math.max(0, y - SEARCH_RADIUS),
            x2 = x + SEARCH_RADIUS, y2 = y + SEARCH_RADIUS,
            catchX = destination.x, catchY = destination.y,
            catchRadius = tonumber(request.catchRadius) or 27 } }
    end
    local signatureParts = { mode }
    for _, rect in ipairs(rects) do
        signatureParts[#signatureParts + 1] = table.concat({ rect.x1, rect.y1,
            rect.x2, rect.y2, accepts and rect.id or "", rect.catchX or "", rect.catchY or "",
            rect.catchRadius or "" }, ":")
    end
    local signature = table.concat(signatureParts, "|")
    if state.scanSignature ~= signature then
        state.scanSignature, state.scanRectIndex, state.scanIndex = signature, 1, 0
        state.bestCandidate, state.bestScore = nil, nil
        state.castSurvey = nil
    end
    if mode == "expedition" then return expeditionSite(actor, state, rects[1], snapshot) end
    return scanRects(actor, state, rects, accepts)
end

function Angling.surveyNetBank(actor, survey, accepts)
    if survey.site and not accepts(survey.site) then
        survey.site, survey.scanSignature = nil, nil
    end
    return siteFor(actor, survey, "camp", nil, nil, accepts)
end

local function gear(actor, state)
    local rod, lure
    local equipped = actor:getPrimaryHandItem()
    local inventory = actor:getInventory()
    if state and state.rod and (equipped == state.rod
        or U().inventoryContains(inventory, state.rod)) then
        rod = state.rod
        if rod:getModData().fishing_Lure then return rod, nil end
    end
    if equipped and U().itemHasTag(equipped, "FISHING_ROD") then
        rod = equipped
        if equipped:getModData().fishing_Lure then return equipped, nil end
    end
    local audit = SC.Logistics and SC.Logistics.audit(actor)
    for _, entry in ipairs(audit and audit.items or {}) do
        local item = entry.item
        if item and U().itemHasTag(item, "FISHING_ROD") then
            if item:getModData().fishing_Lure then return item, nil end
            rod = rod or item
        elseif item and Fishing and Fishing.lure and Fishing.lure.All
            and Fishing.lure.All[U().itemType(item)] then
            lure = lure or item
        end
    end
    return rod, lure
end

function Angling.checkGear(actor)
    if not actor then return false, "fishing_rod_missing" end
    local rod, lure = gear(actor)
    if not rod then return false, "fishing_rod_missing" end
    if not rod:getModData().fishing_Lure and not lure then
        return false, "fishing_bait_missing"
    end
    return true
end

local function baitItem(item)
    return item ~= nil and Fishing and Fishing.lure and Fishing.lure.All
        and Fishing.lure.All[U().itemType(item)] and true or false
end

local function fishingLeader(actor)
    local expedition = SC.Expedition
    local mission = expedition and type(expedition.current) == "function"
        and expedition.current() or nil
    local scout = mission and mission.scout
    local search = scout and SC.ExpeditionKinds.workOf(scout, "search")
    return mission ~= nil and not mission.terminal and mission.leader ~= nil
        and mission.leader.actor == actor and search ~= nil
        and search.request ~= nil and search.request.category == "fish"
        and search.endReason == nil and scout.phase ~= "inbound"
        and scout.phase ~= "awaiting_player"
end

-- This must not call Logistics.audit: audit itself asks which work cargo is
-- protected. Reconstruct the exact carried pair after a restart or preemption.
local function carriedPreparationGear(actor)
    local rod, lure
    local primary = select(1, U().call(actor, "getPrimaryHandItem"))
    if primary and U().itemHasTag(primary, "FISHING_ROD") then
        rod = primary
        if primary:getModData().fishing_Lure then return rod end
    end
    for _, item in ipairs(U().inventoryItemsDeep(U().inventory(actor), 512, 24)) do
        if U().itemHasTag(item, "FISHING_ROD") then
            if item:getModData().fishing_Lure then return item end
            rod = rod or item
        elseif baitItem(item) then
            lure = lure or item
        end
    end
    return rod, lure
end

function Angling.gearReserved(actor, item)
    if not actor or not item then return false end
    local state = preparations[actor]
    if state and (state.rod == item or state.lure == item) then return true end
    if not fishingLeader(actor) or (not U().itemHasTag(item, "FISHING_ROD")
        and not baitItem(item)) then return false end
    local rod, lure = carriedPreparationGear(actor)
    return item == rod or item == lure
end

local function stopPreparation(actor, state)
    if not state then return end
    if state.visualToken and SC.NativeActions
        and type(SC.NativeActions.cancelVisualOwned) == "function" then
        SC.Call.checked("fishing", "cancel-preparation-visual",
            SC.NativeActions.cancelVisualOwned, actor, state.visualToken,
            "fishing_preparation_cancelled")
    end
    local navigation = SC.Navigation
    local current = navigation and type(navigation.peek) == "function"
        and navigation.peek(actor) or nil
    if current ~= nil and current == state.navigationState
        and current.goalAction == "move_to_base_storage"
        and current.approachRequestSerial == state.navigationSerial
        and type(navigation.cancel) == "function" then
        SC.Call.checkedUnless("fishing", "cancel-preparation-path", false,
            navigation.cancel, actor, "fishing_preparation_cancelled")
    end
    state.source, state.transaction, state.scan = nil, nil, nil
    state.navigationState, state.navigationSerial, state.visualToken = nil, nil, nil
end

function Angling.cancelPreparation(actor)
    stopPreparation(actor, preparations[actor])
    preparations[actor] = nil
    return true
end

local function permittedGearSource(actor, source)
    local base = SC.BaseLife
    local storage, container, item = source.storage, source.container, source.item
    if base.storage(storage.id) ~= storage or not base.withdrawable(storage)
        or base.resolveContainer(storage) ~= container
        or not U().inventoryContains(container, item) then return false end
    if SC.BaseWork.choreReserved and SC.BaseWork.choreReserved(item) then return false end
    if SC.WorkTransport and SC.WorkTransport.foreignProtected
        and SC.WorkTransport.foreignProtected(item, actor) then return false end
    if SC.PersonalItems and SC.PersonalItems.isProtected
        and SC.PersonalItems.isProtected(item, actor, "camp_supply") then return false end
    return base.availableCountExact(storage, U().itemType(item)) > 0
end

-- Scan finite slices and retain the cursor. A rod beyond the first eighty
-- entries remains discoverable, and an already baited rod wins over a bare one.
local function netSupplyMatches(actor, item, kind)
    local fullType = U().itemType(item)
    return (kind == "net_item" and fullType == "Base.FishingNet"
            or kind == "net_bait" and fullType == "Base.BaitFish"
                and select(1, U().call(item, "isRotten")) ~= true
                and (tonumber((U().call(item, "getHungChange"))) or 0) < 0)
        and select(1, U().call(item, "isFavorite")) ~= true
        and not (SC.ActionSupervisor and SC.ActionSupervisor.isReserved(item))
        and not (SC.PersonalItems and SC.PersonalItems.isProtected(item, actor, "camp_supply"))
end

local function preparationSource(actor, state, kind)
    local scan = state.scan
    if not scan or scan.kind ~= kind then
        scan = { kind = kind, rows = SC.BaseLife.storageRows(nil, true),
            row = 1, index = 0 }
        state.scan = scan
    end
    local examined, containers = 0, 0
    while scan.row <= #scan.rows and examined < 80 and containers < 8 do
        local storage = scan.rows[scan.row]
        local blocked = state.blocked and state.blocked[storage.id]
        if blocked and blocked.untilMs <= now() then
            state.blocked[storage.id], blocked = nil, nil
        end
        if blocked then scan.blocker = blocked.reason end
        local container = not blocked and SC.BaseLife.storage(storage.id) == storage
            and SC.BaseLife.withdrawable(storage)
            and SC.BaseLife.resolveContainer(storage) or nil
        local items = container and select(1, U().call(container, "getItems")) or nil
        local size = U().listSize(items)
        containers = containers + 1
        while scan.index < size and examined < 80 do
            local item = U().listGet(items, scan.index)
            scan.index, examined = scan.index + 1, examined + 1
            local matches = kind == "rod" and U().itemHasTag(item, "FISHING_ROD")
                or kind == "bait" and baitItem(item)
                or (kind == "net_item" or kind == "net_bait") and netSupplyMatches(actor, item, kind)
            if matches then
                local source = { storage = storage, container = container, item = item }
                if permittedGearSource(actor, source) then
                    if kind ~= "rod" or item:getModData().fishing_Lure then
                        state.scan = nil
                        return source, true
                    end
                    scan.fallback = scan.fallback or source
                end
            end
        end
        if scan.index >= size then scan.row, scan.index = scan.row + 1, 0 end
    end
    if scan.row <= #scan.rows then return nil, false end
    state.scan = nil
    if scan.fallback and permittedGearSource(actor, scan.fallback) then
        return scan.fallback, true
    end
    return nil, true, scan.blocker
end

function Angling.netSupply(actor, state, kind)
    if not state.scan or state.scan.kind ~= kind then
        for _, item in ipairs(U().inventoryItemsDeep(U().inventory(actor), 256, 12)) do
            if netSupplyMatches(actor, item, kind) then return { item = item }, true end
        end
    end
    return preparationSource(actor, state, kind)
end

local function blockPreparationSource(actor, state, source, reason)
    state.blocked = state.blocked or {}
    preparationBlocked[actor] = state.blocked
    state.blocked[source.storage.id] = {
        untilMs = now() + 60000, reason = reason or "fishing_gear_unreachable",
    }
end

-- Preparation borrows one real rod and, if needed, one real lure from marked
-- camp storage. The caller owns the mission wait/retry deadline, not this
-- transient navigation/animation transaction. Acquired gear stays on cancel.
function Angling.prepareGear(actor)
    if not actor then return false, "fishing_rod_missing" end
    local state = preparations[actor]
    if not state then
        state = { blocked = preparationBlocked[actor] }
        preparations[actor] = state
    end
    state.rod, state.lure = gear(actor)
    if state.rod and (state.rod:getModData().fishing_Lure or state.lure) then
        stopPreparation(actor, state)
        return true, "fishing_gear_ready"
    end
    local kind = state.rod and "bait" or "rod"
    if not SC.BaseLife or not SC.BaseWork
        or type(SC.BaseWork.withdrawFromStorage) ~= "function" then
        return false, "fishing_gear_unavailable"
    end
    local source = state.source
    if source and (state.kind ~= kind or not permittedGearSource(actor, source)) then
        stopPreparation(actor, state)
        source = nil
    end
    if not source then
        local complete, blocker
        source, complete, blocker = preparationSource(actor, state, kind)
        if not source then
            return not complete, complete and (blocker or "fishing_" .. kind .. "_missing")
                or ("fishing_preparing_" .. kind)
        end
        state.source, state.kind, state.transaction = source, kind, {}
    end
    local room, roomReason = U().containerHasRoom(U().inventory(actor), actor, source.item)
    if not room then
        blockPreparationSource(actor, state, source, roomReason or "fishing_gear_capacity")
        stopPreparation(actor, state)
        return false, roomReason or "fishing_gear_capacity"
    end
    local taken, reason = SC.BaseWork.withdrawFromStorage(actor, state.transaction,
        source.storage, source.container, source.item)
    local navigation = SC.Navigation
    local navState = navigation and type(navigation.peek) == "function"
        and navigation.peek(actor) or nil
    local request = navState and navState.lastApproachRequest
    state.navigationState = request and request.intent
        and request.intent.object == SC.BaseLife.resolveObject(source.storage)
        and navState or nil
    state.navigationSerial = state.navigationState
        and state.navigationState.approachRequestSerial or nil
    state.visualToken = state.transaction.visualAt ~= nil and SC.NativeActions
        and type(SC.NativeActions.visualToken) == "function"
        and SC.NativeActions.visualToken(actor, "loot_container") or nil
    if taken and reason == "base_supply_taken" then
        if not U().inventoryContains(U().inventory(actor), source.item)
            or U().inventoryContains(source.container, source.item) then
            blockPreparationSource(actor, state, source, "fishing_gear_transfer_unverified")
            stopPreparation(actor, state)
            return false, "fishing_gear_transfer_unverified"
        end
        if kind == "rod" then state.rod = source.item else state.lure = source.item end
        stopPreparation(actor, state)
        return true, "fishing_preparing_" .. kind
    end
    if not taken then
        blockPreparationSource(actor, state, source, reason)
        stopPreparation(actor, state)
        return false, reason or "fishing_gear_unreachable"
    end
    return true, "fishing_preparing_" .. kind
end

local function cancelBaitAction(actor, state)
    local action, queue = state.baitAction, state.baitQueue
    state.baitAction, state.baitQueue = nil, nil
    if not action or not queue then return end
    local queued = queue.current == action
    if not queued and type(queue.indexOf) == "function" then
        local ok, index = pcall(queue.indexOf, queue, action)
        queued = ok and index ~= -1
    end
    if not queued then return end
    if action.action then
        if type(actor.cancelCompanionPendingAction) == "function" then
            SC.Call.checkedUnless("fishing", "cancel-bait-pending-start", false,
                actor.cancelCompanionPendingAction, actor, action.action)
        end
        SC.Call.checked("fishing", "stop-bait-action", action.forceStop, action)
    elseif type(action.forceCancel) == "function" then
        SC.Call.checked("fishing", "cancel-bait-action", action.forceCancel, action)
    end
    if type(queue.removeFromQueue) == "function" then
        pcall(queue.removeFromQueue, queue, action)
    end
    if queue.current == action then queue.current = nil end
end

local function cleanFishing(actor, state, reason)
    cancelBaitAction(actor, state)
    if state.visualAt ~= nil and SC.NativeActions
        and type(SC.NativeActions.cancelVisual) == "function" then
        SC.Call.checked("fishing", "cancel-fishing-visual",
            SC.NativeActions.cancelVisual, actor, reason or "fishing_cancelled")
    end
    if state.delivering and SC.Navigation
        and type(SC.Navigation.cancel) == "function" then
        SC.Call.checkedUnless("fishing", "cancel-fishing-path", false,
            SC.Navigation.cancel, actor, reason or "fishing_cancelled")
    end
    if state.bobber then pcall(state.bobber.destroy, state.bobber) end
    if state.rodSim and state.rodSim.resetItemModel then
        pcall(state.rodSim.resetItemModel, state.rodSim)
    end
    pcall(function()
        actor:setFishingStage("None")
        actor:setVariable("FishingFinished", true)
        if state.rod and actor:getPrimaryHandItem() == state.rod then
            actor:setPrimaryHandItem(state.previousHand)
        end
    end)
    states[actor] = nil
end

function Angling.cancel(actor, reason)
    local nets = SC.FishingNets
    if nets and nets.active(actor) then
        local cancelled, why = nets.cancel(actor, reason)
        if not cancelled then return false, why end
    end
    local state = states[actor]
    if not state then return false end
    if state.scriptToken then
        scriptedResults[actor] = { token = state.scriptToken, phase = "cancelled",
            reason = reason, didHook = state.phase == "hooked" }
    end
    cleanFishing(actor, state, reason)
    return true, reason or "fishing_cancelled"
end

local function failFishing(actor, mode, reason, retry)
    if retry then
        engineRetryAt[actor] = now() + ENGINE_RETRY_DELAY
    end
    Angling.cancel(actor, reason)
    if mode == "expedition" and SC.Expedition
        and type(SC.Expedition.fishingUnable) == "function" then
        SC.Expedition.fishingUnable(actor, reason)
    end
    return false, reason
end

local function missingGearFailure(actor, mode, reason, player, snapshot)
    local failed, explanation = failFishing(actor, mode, reason)
    if not player or not SC.Dialogue
        or type(SC.Dialogue.missingToolKind) ~= "function"
        or type(SC.Dialogue.requestMissingTool) ~= "function" then
        return failed, explanation
    end
    local kind = SC.Dialogue.missingToolKind(reason)
    if kind then
        SC.Dialogue.requestMissingTool(actor, player, kind, snapshot, nil,
            function()
                local rod, lure = gear(actor)
                if kind == "rod" then return rod == nil end
                local data = rod and select(1, U().call(rod, "getModData"))
                return rod ~= nil and not (data and data.fishing_Lure)
                    and lure == nil
            end)
    end
    return failed, explanation
end

function Angling.active(actor)
    return states[actor] ~= nil or (SC.FishingNets and SC.FishingNets.active(actor)) == true
end
function Angling._stateForTests(actor) return states[actor] end

local function speak(actor, topic, chance, gap)
    if not SC.Dialogue or type(SC.Dialogue.say) ~= "function" then return false end
    local current = now()
    local last = type(SC.Dialogue.lastSpokenAt) == "function"
        and SC.Dialogue.lastSpokenAt(actor) or -math.huge
    if current - last < (gap or 10000) then return false end
    if current - lastPartyFishingLineAt < 6000 then return false end
    if type(ZombRand) == "function" and ZombRand(100) >= (chance or 100) then
        return false
    end
    local ok, spoken = pcall(SC.Dialogue.say, actor, topic, nil, nil,
        { recentLimit = 5, salt = tostring(current) })
    if ok and spoken == true then lastPartyFishingLineAt = current end
    return ok and spoken == true
end

local function handleBite(actor, state)
    local fish = state.bobber and state.bobber.fish
    if not fish or not fish.fishItem then return false end
    state.isTrash = fish.isTrash == true
    -- A hooked fish can still throw the line. Use the rod's native miss path
    -- so the lost-bite line corresponds to a real failed catch and lost bait.
    local level = select(1, U().call(actor, "getPerkLevel",
        Perks and Perks.Fishing))
    if type(level) ~= "number" then level = 0 end
    local missChance = math.max(4, 12 - level)
    if not state.isTrash and type(ZombRand) == "function"
        and ZombRand(100) < missChance then
        if state.rodSim then
            state.rodSim.bobber = state.bobber
            pcall(state.rodSim.missFish, state.rodSim)
            state.rodSim.bobber = nil
        end
        pcall(state.bobber.destroy, state.bobber)
        state.bobber, state.catch = nil, nil
        state.phase, state.phaseAt = "ready", now()
        pcall(actor.setVariable, actor, "FishingFinished", true)
        speak(actor, "fishing.lost", 100, 6000)
        return true
    end
    state.catch = fish.fishItem
    state.phase, state.phaseAt = "pickup", now()
    state.bobber.catchFishStarted = true
    pcall(actor.setFishingStage, actor,
        state.isTrash and "PickUpTrash" or "PickUp")
    if not state.isTrash then speak(actor, "fishing.bite", 45, 10000) end
    return true
end

Angling._handleBiteForTests = handleBite

local function faceWater(actor, site)
    if Fishing and Fishing.Utils and Fishing.Utils.FacePlayerToBobber then
        pcall(Fishing.Utils.FacePlayerToBobber, actor,
            site.water.x, site.water.y)
    end
end

local function newRodSimulation(actor)
    local ready, sim = pcall(Fishing.FishingRod.new, Fishing.FishingRod, actor, -1)
    if not ready or not sim then return nil end
    sim.getTension = function() return 0.18 end
    sim.getRodEndXY = function()
        return actor:getX() + 0.5, actor:getY() + 0.5
    end
    return sim
end

local function startCastAnimation(actor, requireAccepted)
    local reset = pcall(actor.setVariable, actor, "FishingFinished", false)
    local staged = pcall(actor.setFishingStage, actor, "Cast")
    local requested = pcall(actor.reportEvent, actor, "EventFishing")
    local accepted = reset and staged and requested
    if accepted or not requireAccepted then pcall(actor.playSound, actor, "CastFishingLine") end
    return accepted
end

local function makeBobber(actor, state)
    local target = state.site.water
    local okay, bobber = pcall(Fishing.Bobber.new, Fishing.Bobber,
        actor, state.rodSim, target.x, target.y)
    return okay and bobber or nil
end

local function suppressPlayerManager(actor, onlyOwned)
    local managers = Fishing and Fishing.ManagerInstances
    local index = actor.getPlayerNum and actor:getPlayerNum() or nil
    local manager = managers and index ~= nil and managers[index] or nil
    if manager and (not onlyOwned or manager.player == actor) then
        pcall(manager.destroy, manager)
        managers[index] = nil
    end
end

local function atScriptedBank(actor, bank)
    return U().sameSquare(actor, bank) and U().arrived(actor, bank,
        { targetKind = "square", distance = 0.6 })
end

local function verifiedScriptedSite(site)
    local bank = type(site) == "table" and site.bank or nil
    local target = type(site) == "table" and site.water or nil
    local bx, by = U().position(bank)
    local x, y = U().position(target)
    if bx == nil or x == nil then return nil end
    local dx, dy = (math.floor(x) - bx) / 2, (math.floor(y) - by) / 2
    if dx % 1 ~= 0 or dy % 1 ~= 0 or math.abs(dx) + math.abs(dy) ~= 1 then return nil end
    local square = U().loadedSquare(bank)
    local actual = isBank(square) and castAt(square, dx, dy) or nil
    if actual and U().sameSquare(actual.water, target) then return actual end
end

function Angling.scriptedCastStatus(actor, token)
    if type(token) ~= "string" then return nil, "fishing_script_token_unavailable" end
    local state = states[actor]
    if state and state.scriptToken == token then return state.phase, nil, state.phase == "hooked" end
    local result = scriptedResults[actor]
    if result and result.token == token then return result.phase, result.reason, result.didHook end
    return nil, "fishing_script_not_active"
end

function Angling.cancelScriptedCast(actor, token, reason)
    local state = states[actor]
    if type(token) ~= "string" or not state or state.scriptToken ~= token then
        return false, "fishing_script_not_active"
    end
    return Angling.cancel(actor, reason or "fishing_script_cancelled")
end

-- The caller owns its navigation, exact catch item and durable story receipt.
-- This lease only runs the native fishing pose, bobber and active-real clock.
function Angling.beginScriptedCast(actor, site, rod, token, onHook)
    if type(token) ~= "string" or token == "" then return false, "fishing_script_token_unavailable" end
    local phase, reason = Angling.scriptedCastStatus(actor, token)
    if phase == "cancelled" then return false, reason or "fishing_script_cancelled" end
    if phase then return true, phase end
    if states[actor] or preparations[actor] then return false, "fishing_script_busy" end
    if not U().isValidActor(actor)
        or not Fishing or not Fishing.FishingRod or not Fishing.Bobber
        or type(getGameTime) ~= "function" or not U().hasMethod(actor, "getCompanionActionStateName")
        or type(isClient) == "function" and isClient() then
        return false, "fishing_script_unavailable"
    end
    local approved = verifiedScriptedSite(site)
    if not approved or not atScriptedBank(actor, approved.bank) then
        return false, "fishing_script_bank_unavailable"
    end
    local inventory = U().inventory(actor)
    local rodData = U().modData(rod)
    if not inventory or not U().itemHasTag(rod, "FISHING_ROD")
        or not U().inventoryContains(inventory, rod) or not rodData or not rodData.fishing_Lure then
        return false, "fishing_script_rod_unavailable"
    end
    local previous = (U().call(actor, "getPrimaryHandItem"))
    local state = { mode = "scripted", phase = "casting", phaseMs = 0,
        scriptToken = token, site = approved, previousHand = previous, rod = rod, onHook = onHook }
    states[actor], scriptedResults[actor] = state, nil
    if previous ~= rod then U().call(actor, "setPrimaryHandItem", rod) end
    if U().call(actor, "getPrimaryHandItem") ~= rod then
        return false, select(2, Angling.cancel(actor, "fishing_script_equip_failed"))
    end
    suppressPlayerManager(actor, true)
    state.rodSim = newRodSimulation(actor)
    if not state.rodSim then
        return false, select(2, Angling.cancel(actor, "fishing_rod_unusable"))
    end
    faceWater(actor, approved)
    if not startCastAnimation(actor, true) then
        return false, select(2, Angling.cancel(actor, "fishing_script_animation_failed"))
    end
    return true, state.phase
end

local function scriptedStep(actor, state, elapsed)
    if not U().isValidActor(actor)
        or U().call(actor, "getPrimaryHandItem") ~= state.rod
        or not atScriptedBank(actor, state.site.bank) then
        Angling.cancel(actor, "fishing_script_interrupted")
        return
    end
    local waterSquare = U().loadedSquare(state.site.water)
    if not water(waterSquare) then
        Angling.cancel(actor, "fishing_script_water_unavailable")
        return
    end
    local animation = U().call(actor, "getCompanionActionStateName")
    state.phaseMs = state.phaseMs + elapsed
    if state.phase == "casting" then
        if state.phaseMs >= CAST_DELAY and animation == "fishing" then
            state.bobber = makeBobber(actor, state)
            if not state.bobber or state.bobber.sq ~= waterSquare then
                Angling.cancel(actor, "cast_failed")
                return
            end
            state.phase, state.phaseMs = "waiting", 0
            U().call(actor, "setFishingStage", "Idle")
        elseif state.phaseMs >= SCRIPTED_CAST_TIMEOUT then
            Angling.cancel(actor, "fishing_script_animation_failed")
        end
    elseif animation ~= "fishing" then
        Angling.cancel(actor, "fishing_script_interrupted")
    elseif state.phase == "waiting" and state.phaseMs >= SCRIPTED_HOOK_DELAY then
        local _, staged = U().call(actor, "setFishingStage", "PickUp")
        if not staged then
            Angling.cancel(actor, "fishing_script_animation_failed")
            return
        end
        state.phase, state.phaseMs = "hooked", 0
        state.bobber.catchFishStarted = true
        if type(state.onHook) == "function" then
            local okay, problem = pcall(state.onHook, actor, state.scriptToken)
            if not okay and SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
                SC.Diagnostics.report("fishing", U().idOf(actor), "scripted catch callback failed", tostring(problem))
            end
        end
        if states[actor] == state then U().call(actor, "playSound", "PickUpFish") end
    elseif state.phase == "hooked" and state.phaseMs >= PICKUP_DELAY then
        scriptedResults[actor] = { token = state.scriptToken, phase = "landed", didHook = true }
        cleanFishing(actor, state, "fishing_script_landed")
    end
end

local function activeRealMilliseconds()
    if type(isGamePaused) == "function" and isGamePaused() then return nil end
    local time = type(getGameTime) == "function" and getGameTime() or nil
    local delta = U().call(time, "getRealworldSecondsSinceLastUpdate")
    if type(delta) ~= "number" or delta ~= delta or delta <= 0 or delta == math.huge then return nil end
    return delta * 1000
end

-- Bobber:update is the actual Build 42 fish-school/weather/skill simulation.
-- Its tick cadence is deliberately independent of the 250 ms decision cadence.
function Angling.onTick()
    local elapsed
    for actor, state in pairs(states) do
        if state.scriptToken then
            if elapsed == nil then elapsed = activeRealMilliseconds() or false end
            if elapsed then scriptedStep(actor, state, elapsed) end
        elseif state.bobber and state.phase == "waiting" then
            local ok = pcall(state.bobber.update, state.bobber)
            if not ok then
                failFishing(actor, state.mode, "fishing_engine_failed", true)
            elseif state.bobber.fish and state.bobber.fish.fishItem then
                handleBite(actor, state)
            end
        end
    end
end

local function campCatches(actor, state, refresh)
    if refresh or state.campCatchItems == nil
        or now() >= (state.nextCatchScanAt or 0) then
        local items = {}
        local inventory = actor:getInventory()
        for _, item in ipairs(U().inventoryItemsDeep(inventory, 256, 12)) do
            local data = item and item:getModData()
            if data and data[CAMP_CATCH_TAG] == true then
                items[#items + 1] = item
            end
        end
        state.campCatchItems = items
        state.nextCatchScanAt = now() + 10000
    end
    return state.campCatchItems
end

local function foodDestination(actor, item)
    if not SC.BaseLife or type(SC.BaseLife.depositStorageRows) ~= "function" then
        return nil, nil, "fishing_food_storage_missing"
    end
    local rows = SC.BaseLife.foodDepositRows(item)
    local best, bestContainer, bestDistance
    for _, storage in ipairs(rows) do
        local container = SC.BaseLife.resolveContainer(storage)
        local object = SC.BaseLife.resolveObject(storage)
        if container and object then
            local accepts = SC.BaseLife.storageAcceptsDeposit(storage, container)
            local room
            if SC.WorkTransport and SC.WorkTransport.hasRoom then
                room = SC.WorkTransport.hasRoom(container, actor, item)
            else
                local allowed, called = U().call(container, "hasRoomFor", actor, item)
                room = called and allowed == true
            end
            if accepts == true and room == true then
                local distance = U().distanceSq(actor, object)
                if not bestDistance or distance < bestDistance then
                    best, bestContainer, bestDistance = storage, container, distance
                end
            end
        end
    end
    if not best then
        return nil, nil, #rows == 0 and "fishing_food_storage_missing"
            or "fishing_food_storage_unavailable"
    end
    return best, bestContainer
end

local function deliverCampCatches(actor, state, items)
    if #items == 0 then
        state.delivering, state.deliveryItem = nil, nil
        state.deliveryStorage, state.deliveryContainer = nil, nil
        state.phase = "finding"
        return nil
    end
    if not state.delivering then
        state.delivering = true
        if state.rodSim and state.rodSim.resetItemModel then
            pcall(state.rodSim.resetItemModel, state.rodSim)
        end
        pcall(function()
            actor:setFishingStage("None")
            actor:setVariable("FishingFinished", true)
            if state.rod and actor:getPrimaryHandItem() == state.rod then
                actor:setPrimaryHandItem(state.previousHand)
            end
        end)
    end
    local item = state.deliveryItem or items[1]
    local inventory = actor:getInventory()
    local source = item:getContainer()
    if source ~= inventory then
        if not source or not U().inventoryContains(source, item) then
            state.deliveryItem, state.deliveryStorage = nil, nil
            state.deliveryContainer, state.visualAt = nil, nil
            campCatches(actor, state, true)
            return true, "fishing_catch_changed"
        end
        local moved = U().transferItemVerified(source, inventory, item)
        if moved ~= true then return false, "fishing_catch_inaccessible" end
    elseif not U().inventoryContains(inventory, item) then
        state.deliveryItem, state.deliveryStorage = nil, nil
        state.deliveryContainer, state.visualAt = nil, nil
        campCatches(actor, state, true)
        return true, "fishing_catch_changed"
    end
    state.deliveryItem = item
    if not state.deliveryStorage then
        local storage, container, reason = foodDestination(actor, item)
        if not storage then return false, reason end
        state.deliveryStorage, state.deliveryContainer = storage, container
        -- Walking to the shelf takes several updates; a relabelled shelf is
        -- refused below and a fresh food destination is chosen.
        state.deliveryCategory = storage.category
    end
    if not SC.BaseWork or type(SC.BaseWork.depositToStorage) ~= "function" then
        return false, "fishing_storage_transfer_unavailable"
    end
    local handled, reason = SC.BaseWork.depositToStorage(actor, state,
        state.deliveryStorage, state.deliveryContainer, item,
        { storageCategory = state.deliveryCategory })
    if handled == true and reason == "base_supply_returned" then
        item:getModData()[CAMP_CATCH_TAG] = nil
        item:getModData()[NET_CATCH_TAG] = nil
        state.deliveryItem, state.deliveryStorage = nil, nil
        state.deliveryContainer, state.visualAt = nil, nil
        for index, pending in ipairs(items) do
            if pending == item then table.remove(items, index) break end
        end
        if #items == 0 then
            state.delivering = nil
            state.phase = "finding"
        end
        return true, "fishing_catch_stored"
    end
    if handled ~= true and (reason == "destination_full"
        or reason == "base_storage_unloaded"
        or reason == "base_storage_changed"
        or reason == "base_storage_deposits_disabled") then
        state.deliveryStorage, state.deliveryContainer = nil, nil
        state.visualAt = nil
    end
    return handled, reason
end

local function finishCatch(actor, state)
    local item = state.catch
    if not item then return false, "catch_missing" end
    local expedition = SC.Expedition
    local expeditionDebris = state.mode == "expedition" and state.isTrash
    if expeditionDebris then
        if expedition and expedition.noteFishingBycatch then
            expedition.noteFishingBycatch(actor, item, state.site.water, nextFishWeight(actor))
        end
        state.debrisStreak = (state.debrisStreak or 0) + 1
        if state.debrisStreak >= DEBRIS_BEFORE_RESURVEY then
            state.resurvey, state.debrisStreak = true, 0
        end
    else
        local inventory = actor:getInventory()
        local received = U().addItem(inventory, item)
        if received ~= item or not U().inventoryContains(inventory, item) then
            return false, "catch_inventory_failed"
        end
        state.debrisStreak = 0
    end
    if state.rodSim and state.rodSim.consumeLure then
        pcall(state.rodSim.consumeLure, state.rodSim, state.isTrash)
    end
    if type(addXp) == "function" and Perks and Perks.Fishing then
        local size = tonumber(item:getModData().fishing_FishSize)
        pcall(addXp, actor, Perks.Fishing, size and 2 * size or 1)
    end
    local modData = actor:getModData()
    modData["fishing_CatchDone_" .. item:getFullType()] = true
    modData.Fishing_IsFirstFishing = true
    local receiptAccepted = true
    local activeRequest = state.mode == "expedition" and not state.isTrash
        and expedition and expedition.fishingRequestFor
        and expedition.fishingRequestFor(actor)
    if activeRequest then
        receiptAccepted = expedition.noteFishCaught
            and expedition.noteFishCaught(actor, item, state.site.water, state.site.bank) == true
    end
    if state.bobber then pcall(state.bobber.destroy, state.bobber) end
    state.bobber, state.catch = nil, nil
    state.phase, state.phaseAt = "ready", now()
    pcall(actor.setVariable, actor, "FishingFinished", true)
    if not receiptAccepted then
        return failFishing(actor, state.mode, "fish_receipt_failed")
    end
    if state.mode == "camp" and not state.isTrash then
        local catches = campCatches(actor, state)
        item:getModData()[CAMP_CATCH_TAG] = true
        catches[#catches + 1] = item
    end
    if state.mode == "camp" and not state.isTrash and SC.NicknameLife
        and type(SC.NicknameLife.noteEvent) == "function" then
        local fishData = item:getModData()
        pcall(SC.NicknameLife.noteEvent, actor, "fish", {
            size = type(fishData) == "table" and tonumber(fishData.fishing_FishSize)
                or tonumber((U().call(item, "getActualWeight"))),
            item = item,
        })
    end
    speak(actor, state.isTrash and "fishing.trash" or "fishing.catch", 55, 8000)
    return true, "fish_caught"
end

function Angling.acceptNetCatch(actor, item)
    local data = item:getModData()
    data[CAMP_CATCH_TAG], data[NET_CATCH_TAG] = true, true
    local state = states[actor]
    if state and state.mode == "camp" then campCatches(actor, state, true) end
end

local function campWork(actor, state, snapshot)
    local nets = SC.FishingNets
    if nets and nets.active(actor) then return nets.update(actor, snapshot, true) end
    local catches = campCatches(actor, state)
    local count = #catches
    local activeCast = state.phase == "casting" or state.phase == "waiting"
        or state.phase == "pickup" or state.phase == "baiting"
    if count == 0 then
        state.delivering = nil
    elseif not activeCast or not nets then
        local needsDelivery = state.delivering or count >= CAMP_DELIVERY_COUNT
        for _, item in ipairs(catches) do
            if item:getModData()[NET_CATCH_TAG] then needsDelivery = true break end
        end
        if not needsDelivery then
            local _, _, loadRatio = U().inventoryLoad(actor)
            needsDelivery = loadRatio >= CAMP_DELIVERY_LOAD_RATIO
        end
        if needsDelivery then return deliverCampCatches(actor, state, catches) end
    end
    if nets and not activeCast then
        local handled, reason = nets.update(actor, snapshot, true, count > 0)
        if reason == "fishing_net_delivery_first" then return deliverCampCatches(actor, state, catches) end
        if handled then
            if state.rodSim or state.rod then cleanFishing(actor, state, "fishing_net_work") end
            return handled, reason
        end
    end
end

function Angling.update(actor, mode, request, player, snapshot)
    if mode ~= "camp" and mode ~= "expedition" then return false, "invalid_fishing_mode" end
    if type(isClient) == "function" and isClient() then
        return false, "fishing_singleplayer_only"
    end
    local retryAt = engineRetryAt[actor]
    local cooling = retryAt and now() < retryAt
    if cooling and (mode ~= "camp" or not SC.FishingNets) then
        return false, "fishing_engine_cooldown"
    end
    if retryAt and not cooling then engineRetryAt[actor] = nil end
    local state = states[actor]
    if state and state.scriptToken then return false, "fishing_script_busy" end
    if state and state.mode ~= mode then Angling.cancel(actor, "fishing_mode_changed") state = nil end
    if not state then
        state = { mode = mode, phase = "finding", scanIndex = 0 }
        states[actor] = state
    end
    if mode == "camp" then
        local handled, reason = campWork(actor, state, snapshot)
        if handled ~= nil then return handled, reason end
    end
    if cooling then return false, "fishing_engine_cooldown" end
    local rod, lure = gear(actor, state)
    if not rod then
        return missingGearFailure(actor, mode, "fishing_rod_missing", player,
            snapshot)
    end
    if rod:getModData().fishing_Lure == nil and not lure
        and state.phase ~= "baiting" then
        return missingGearFailure(actor, mode, "fishing_bait_missing", player,
            snapshot)
    end
    local site, siteReason = siteFor(actor, state, mode, request, snapshot)
    if not site then
        if siteReason == "no_fishing_water" then
            Angling.cancel(actor, siteReason)
            if mode == "expedition" and SC.Expedition
                and type(SC.Expedition.noFishingWater) == "function" then
                SC.Expedition.noFishingWater(actor)
            end
        end
        return siteReason == "scanning_water"
            or siteReason == "waiting_for_bank", siteReason
    end
    if state.bobber and not U().arrived(actor, site.bank,
        { targetKind = "square", distance = 1.5 }) then
        Angling.cancel(actor, "fishing_bank_left")
        return false, "fishing_bank_left"
    end
    local ax, ay = U().position(actor)
    if ax == nil or math.floor(ax) ~= site.bank.x
        or math.floor(ay) ~= site.bank.y
        or not U().arrived(actor, site.bank,
            { targetKind = "square", distance = 0.6 }) then
        if not SC.Navigation or type(SC.Navigation.request) ~= "function" then
            return false, "navigation_unavailable"
        end
        local square
        if mode == "expedition" then
            square = expeditionStand(actor, site)
            if not square then
                state.site = nil
                return true, "waiting_for_bank"
            end
        else
            square = U().loadedSquare(site.bank)
        end
        if not square then return false, "fishing_bank_unloaded" end
        return SC.Navigation.request(actor, square, "walk", {
            action = "move_to_fishing_spot", targetSquare = square,
            requireSameSquare = true, workReach = mode == "camp" })
    end
    local inventory = actor:getInventory()
    local source = rod:getContainer()
    if source and source ~= inventory then
        local moved = U().transferItemVerified(source, inventory, rod)
        if not moved then return false, "fishing_rod_inaccessible" end
    end
    if rod:getModData().fishing_Lure == nil then
        -- The vanilla action consumes bait and plays the change-bait animation.
        if state.phase ~= "baiting" then
            if not lure then
                return missingGearFailure(actor, mode, "fishing_bait_missing",
                    player, snapshot)
            end
            local lureSource = lure:getContainer()
            if lureSource and lureSource ~= inventory then
                local moved = U().transferItemVerified(lureSource, inventory, lure)
                if not moved then return false, "fishing_bait_inaccessible" end
            end
            if not AIAttachLureAction or not ISTimedActionQueue
                or type(ISTimedActionQueue.getTimedActionQueue) ~= "function" then
                return failFishing(actor, mode, "bait_action_unavailable", true)
            end
            local queue = ISTimedActionQueue.getTimedActionQueue(actor)
            if not queue or queue.current ~= nil
                or type(queue.queue) ~= "table" or #queue.queue ~= 0 then
                return false, "bait_action_busy"
            end
            local action = AIAttachLureAction:new(actor, rod, lure)
            state.phase, state.phaseAt = "baiting", now()
            state.baitAction, state.baitQueue = action, queue
            local added = pcall(ISTimedActionQueue.add, action)
            if not added then
                return failFishing(actor, mode, "bait_action_unavailable", true)
            end
        elseif now() - state.phaseAt > 15000 then
            return failFishing(actor, mode, "bait_action_timeout", true)
        end
        return true, "attaching_bait"
    end
    if state.phase == "baiting" then
        state.phase, state.baitAction, state.baitQueue = "ready", nil, nil
    end
    if actor:getPrimaryHandItem() ~= rod then
        state.previousHand = state.previousHand or actor:getPrimaryHandItem()
        actor:setPrimaryHandItem(rod)
        return true, "equipping_fishing_rod"
    end
    state.rod = rod
    -- Equipping a rod on the split-screen local player creates the input-driven
    -- vanilla manager. The AI owns this actor while its mission is active.
    suppressPlayerManager(actor)
    if not Fishing or not Fishing.FishingRod or not Fishing.Bobber then
        return failFishing(actor, mode, "fishing_engine_unavailable", true)
    end
    faceWater(actor, site)
    if state.phase == "pickup" then
        if now() - state.phaseAt < PICKUP_DELAY then return true, "landing_fish" end
        return finishCatch(actor, state)
    end
    if state.phase == "waiting" then return true, "waiting_for_fish" end
    if state.phase == "casting" then
        if now() - state.phaseAt < CAST_DELAY then return true, "casting" end
        local bobber = makeBobber(actor, state)
        if not bobber then
            return failFishing(actor, mode, "cast_failed", true)
        end
        state.bobber, state.phase = bobber, "waiting"
        local expedition = SC.Expedition
        if mode == "expedition" and expedition and expedition.noteMapFishingCast then
            expedition.noteMapFishingCast(actor, state.site.bank, state.site.water)
        end
        pcall(actor.setFishingStage, actor, "Idle")
        return true, "waiting_for_fish"
    end
    local sim = newRodSimulation(actor)
    if not sim then
        return failFishing(actor, mode, "fishing_rod_unusable", true)
    end
    state.rodSim = sim
    state.phase, state.phaseAt = "casting", now()
    startCastAnimation(actor)
    speak(actor, "fishing.cast", 25, 45000)
    return true, "casting"
end

function Angling.reset()
    if SC.FishingNets then SC.FishingNets.reset() end
    local actors = {}
    for actor in pairs(states) do actors[#actors + 1] = actor end
    for _, actor in ipairs(actors) do Angling.cancel(actor, "reset") end
    actors = {}
    for actor in pairs(preparations) do actors[#actors + 1] = actor end
    for _, actor in ipairs(actors) do Angling.cancelPreparation(actor) end
    preparationBlocked = setmetatable({}, { __mode = "k" })
    scriptedResults = setmetatable({}, { __mode = "k" })
    engineRetryAt = setmetatable({}, { __mode = "k" })
    lastPartyFishingLineAt = -math.huge
    bankListCache = nil
end

Angling._usableBankForTests = usableBank
Angling._siteForTests = siteFor
Angling._finishCatchForTests = finishCatch
Angling._setStateForTests = function(actor, state) states[actor] = state end
