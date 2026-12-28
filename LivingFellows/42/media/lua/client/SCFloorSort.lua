-- SPDX-License-Identifier: MIT
-- Exact ground-item intake for marked camp sorting floors. The world item,
-- carrier inventory and destination are the only owners; no item is created.
if type(require) == "function" then
    require "SCCustody"
    require "SCCustodyWorkChecks"
    require "SCCampJobs"
    pcall(require, "SCBaseLife")
    pcall(require, "SCWorkTransport")
    pcall(require, "SCNativeList")
    pcall(require, "TimedActions/ISTransferAction")
end

LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.FloorSort = SC.FloorSort or {}
local Floor = SC.FloorSort
local Custody = SC.Custody
local Checks = SC.CustodyWorkChecks

local MARKER = "LF_FloorSortJob"
local TRIP_CATEGORY = "LF_TripFloorCategory"
local scans = {}
local visuals = setmetatable({}, { __mode = "k" })
local cargoSearches = {}
local tripOverflowClaims = setmetatable({}, { __mode = "k" })
-- Session clock for carrying an item back to its floor tile, by job id.
local returning = {}
local RETURN_MS = 30000

local function U() return SC.GameplayUtil end
local function now() return U().nowMs() end
local function campSaveHoldsSorting()
    local persistence = SC.Persistence
    return persistence and type(persistence.campReturnHoldsSorting) == "function"
        and persistence.campReturnHoldsSorting() == true
end

local function waitingForCampSave()
    if not campSaveHoldsSorting() then return false end
    if type(SC.Persistence.noteCampReturnSortingWait) == "function" then
        SC.Persistence.noteCampReturnSortingWait()
    end
    return true
end

local floorDepositOptions = { deferLogYardBundle = true, deferCommit = waitingForCampSave }

local function call(object, name, ...)
    local value, okay = U().call(object, name, ...)
    return okay and value or nil
end
local function itemId(item) return tonumber(call(item, "getID")) end
local function data(item) return call(item, "getModData") end

function Floor.noteTripDrop(item, category, pending)
    local fields = data(item)
    if fields then fields[TRIP_CATEGORY] = pending and { category = category } or category end
end

function Floor.settleTripDrop(item)
    local fields = data(item)
    local pending = fields and fields[TRIP_CATEGORY]
    if type(pending) == "table" then fields[TRIP_CATEGORY] = pending.category end
end
local function marker(item)
    local fields = data(item)
    return fields and fields[MARKER] or nil
end
local function mark(item, jobId)
    local fields = data(item)
    if not fields or fields[MARKER] ~= nil and fields[MARKER] ~= jobId then
        return false
    end
    fields[MARKER] = jobId
    return fields[MARKER] == jobId
end
local function clear(item, jobId)
    local fields = data(item)
    if not fields or fields[MARKER] ~= jobId then return false end
    fields[MARKER] = nil
    return fields[MARKER] == nil
end
local function zoneById(id, kind)
    local base = SC.BaseLife and SC.BaseLife.active()
    for _, zone in ipairs(base and base.zones or {}) do
        if zone.id == id and (kind == nil or zone.kind == kind) then return zone end
    end
    return nil
end
local function pointIn(zone, x, y, z)
    return zone and z == zone.z and x >= zone.x1 and x <= zone.x2
        and y >= zone.y1 and y <= zone.y2
end

function Floor.clearOverflowTile(square)
    if not square or SC.BaseLife.isInside(square) ~= true or not U().isSquareFree(square)
        or U().squareOccupyingObject(square) ~= nil or call(square, "HasStairs") == true then return false end
    local doorway = false
    U().squareObjects(square, function(object)
        if call(object, "isDoor") == true or U().instanceOf(object, "IsoDoor") then doorway = true return false end
    end, 64)
    return not doorway
end

function Floor.sortingTile(zoneId, x, y, z)
    local zone = zoneById(zoneId, "sorting_floor")
    if not pointIn(zone, x, y, z) then return nil end
    local square = U().gridSquare(x, y, z)
    if Floor.clearOverflowTile(square) then return square end
end

function Floor.canDropOverflow(actor, zoneId, square)
    local x, y, z = U().position(square)
    return square ~= nil and SC.BaseLife.isInside(actor) == true
        and Floor.sortingTile(zoneId, x, y, z) == square
        and U().directInteractionAccess(actor, square) == true
end

local transferFloorContainer

local function markedBelongingsFloor(zone)
    return zone ~= nil and (zone.kind == "trash_pile"
        or (zone.kind == "sorting_floor" and zone.lootOverflow ~= true))
end

local function pyreClearanceByFloor(base)
    local clearance = math.max(0, math.floor(U().config("productionPyreClearance")))
    local floors = {}
    for _, zone in ipairs(base and base.zones or {}) do
        if zone.kind == "pyre" then
            local areas = floors[zone.z] or {}
            areas[#areas + 1] = {
                x1 = zone.x1 - clearance, y1 = zone.y1 - clearance,
                x2 = zone.x2 + clearance, y2 = zone.y2 + clearance, z = zone.z,
            }
            floors[zone.z] = areas
        end
    end
    return floors
end

local function campDropTile(actor, square, item, pyreClearance)
    if not Floor.clearOverflowTile(square) or call(square, "haveFire") == true then return false end
    local x, y, z = U().position(square)
    for _, area in ipairs(pyreClearance[z] or {}) do
        if pointIn(area, x, y, z) then return false end
    end
    local solidFloor, checkedFloor = U().call(square, "TreatAsSolidFloor")
    if checkedFloor and solidFloor ~= true then return false end

    if not item then return true end
    local transfer = ISTransferAction
    if not transfer or type(transfer.floorHasRoomFor) ~= "function" or not ItemContainer then
        return true
    end
    if not transferFloorContainer then
        local created, container = pcall(function() return ItemContainer.new("floor", nil, nil) end)
        if not created or not container then return false end
        transferFloorContainer = container
    end
    local checked, fits = pcall(transfer.floorHasRoomFor, transfer,
        square, actor, item, transferFloorContainer)
    return checked and fits == true, checked and fits == false
end

local offsets = { { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }

-- Prove that every open approach to this tile has a local walk around it.
-- Existing overflow tiles cannot form part of that bypass.
local function safeTripOverflowTile(square, base)
    local navigation = SC.Navigation
    if not navigation or not navigation.doorThresholdSquare or navigation.doorThresholdSquare(square) then
        return false
    end
    local x, y, z = U().position(square)
    local function edgeOpen(from, to)
        return not U().edgeBlocked(from, to) and not U().edgeBlocked(to, from)
    end
    local function bypassSquare(tx, ty)
        if tx == x and ty == y or math.abs(tx - x) > 1 or math.abs(ty - y) > 1 then return nil end
        local tile = U().gridSquare(tx, ty, z)
        if not tile or not U().isSquareFree(tile) or U().squareOccupyingObject(tile)
            or call(tile, "HasStairs") == true then return nil end
        for _, zone in ipairs(base.zones) do
            if zone.lootOverflow and pointIn(zone, tx, ty, z) then return nil end
        end
        return tile
    end
    local neighbors = {}
    for _, offset in ipairs(offsets) do
        local tx, ty = x + offset[1], y + offset[2]
        if not U().gridSquare(tx, ty, z) then return false end
        local tile = bypassSquare(tx, ty)
        if tile and edgeOpen(square, tile) then neighbors[#neighbors + 1] = tile end
    end
    if #neighbors <= 1 then return #neighbors == 1 end
    local queue, seen = { neighbors[1] }, { [neighbors[1]] = true }
    local index = 1
    while index <= #queue do
        local current = queue[index]
        local cx, cy = U().position(current)
        for _, offset in ipairs(offsets) do
            local nextTile = bypassSquare(cx + offset[1], cy + offset[2])
            if nextTile and not seen[nextTile] and edgeOpen(current, nextTile) then
                seen[nextTile], queue[#queue + 1] = true, nextTile
            end
        end
        index = index + 1
    end
    for _, tile in ipairs(neighbors) do
        if not seen[tile] then return false end
    end
    return true
end

local function overflowClaimed(zoneId, owner)
    for state, claimedId in pairs(tripOverflowClaims) do
        if claimedId == zoneId and state ~= owner then return true end
    end
    return false
end

function Floor.releaseTripOverflow(state)
    tripOverflowClaims[state] = nil
end

-- firstFit only asks whether a usable tile exists and stops at the first
-- one. Only a delivery needs the nearest tile: existence checks run on every
-- seeking pulse and must not rescan every tile of every marked floor.
function Floor.corpseBelongingsDestination(actor, item, firstFit)
    if not actor then return nil, "corpse_belongings_floor_unavailable" end
    local logistics = SC.Logistics
    local trash = item and logistics and type(logistics.isTrash) == "function"
        and logistics.isTrash(item)
    local preferredKind = trash and "trash_pile" or "sorting_floor"
    local base = SC.BaseLife.active()
    local pyreClearance = pyreClearanceByFloor(base)
    local marked, best, bestPriority, bestDistance
    for _, zone in ipairs(base and base.zones or {}) do
        if markedBelongingsFloor(zone) then
            marked = true
            local priority = zone.kind == preferredKind and 1 or 2
            if not bestPriority or priority <= bestPriority then
                for y = zone.y1, zone.y2 do
                    for x = zone.x1, zone.x2 do
                        local square = U().gridSquare(x, y, zone.z)
                        local distance = U().distanceSq(actor, square)
                        if (not best or priority < bestPriority or distance < bestDistance)
                            and campDropTile(actor, square, item, pyreClearance) then
                            best, bestPriority, bestDistance = { zoneId = zone.id, square = square },
                                priority, distance
                            if firstFit then return best end
                        end
                    end
                end
            end
        end
    end
    if best then return best end
    return nil, marked and "corpse_belongings_floor_unavailable" or "corpse_belongings_floor_missing"
end

function Floor.canDropCorpseBelongings(actor, zoneId, square, item)
    if not actor or not item then return false end
    local zone = zoneById(zoneId)
    local x, y, z = U().position(square)
    return markedBelongingsFloor(zone) and x ~= nil and pointIn(zone, x, y, z)
        and U().gridSquare(x, y, z) == square
        and U().directInteractionAccess(actor, square) == true
        and campDropTile(actor, square, item, pyreClearanceByFloor(SC.BaseLife.active()))
end

local OVERFLOW_SURVEY_MS, OVERFLOW_TILE_SLICE = 90000, 32

local function sameOverflowTiles(old, present)
    for id, tile in pairs(old) do
        if present[id] ~= tile then return false end
    end
    for id in pairs(present) do
        if old[id] == nil then return false end
    end
    return true
end

local function finishOverflowSurvey(state)
    if state.overflowSurvey then
        state.overflowSurvey, state.navigationChoice = nil, nil
    end
    state.tripFloorTiles = nil
end

local function floorTiles(actor, state, base, origin, tripCargo)
    local saved = tripCargo and state.tripFloorTiles
    local zones = base.zones or {}
    local revision = tripCargo and SC.BaseLife.storageRevision and SC.BaseLife.storageRevision()
    if not saved or saved.base ~= base or saved.origin ~= origin
        or saved.zones ~= zones or saved.zoneCount ~= #zones or saved.revision ~= revision then
        saved = { base = base, origin = origin, zones = zones, zoneCount = #zones,
            revision = revision, zoneIndex = 1, startedAt = now(),
            marked = {}, trash = {}, overflow = {}, tiles = {}, overflowCount = 0, overflowFull = 0,
            clearance = tripCargo and pyreClearanceByFloor(base) }
        if tripCargo then state.tripFloorTiles = saved end
    end
    local budget = tripCargo and OVERFLOW_TILE_SLICE or math.huge
    while saved.zoneIndex <= #zones do
        local zone = zones[saved.zoneIndex]
        if zone.lootOverflow then
            if tripCargo then
                if budget == 0 then return nil end
                budget = budget - 1
                local tile = U().gridSquare(zone.x1, zone.y1, zone.z)
                local fits, full = campDropTile(actor, tile, state.item, saved.clearance)
                saved.overflowCount = saved.overflowCount + 1
                if full then saved.overflowFull = saved.overflowFull + 1 end
                if fits and safeTripOverflowTile(tile, base) then
                    saved.overflow[#saved.overflow + 1] = { id = zone.id, object = tile,
                        destination = { square = tile, zoneId = zone.id, kind = zone.kind } }
                end
            elseif not saved.primaryOverflow then
                saved.primaryOverflow = true
                local tile = U().gridSquare(zone.x1, zone.y1, zone.z)
                if Floor.clearOverflowTile(tile) then
                    saved.fallback = { id = zone.id, object = tile,
                        destination = { square = tile, zoneId = zone.id, kind = zone.kind } }
                    saved.tiles[zone.id] = tile
                end
            end
        elseif not (tripCargo and state.overflowOnly)
            and (zone.kind == "sorting_floor" or tripCargo == "trash_pile" and zone.kind == tripCargo) then
            local list = zone.kind == "trash_pile" and saved.trash or saved.marked
            local x, y = saved.x or zone.x1, saved.y or zone.y1
            while y <= zone.y2 and budget > 0 do
                local square = U().gridSquare(x, y, zone.z)
                if tripCargo then
                    if campDropTile(actor, square, state.item, saved.clearance)
                        and not (state.rejectedTiles and state.rejectedTiles[U().squareKey(square)]) then
                        local id = zone.id .. ":" .. x .. ":" .. y
                        list[#list + 1] = { id = id, object = square,
                            destination = { square = square, zoneId = zone.id, kind = zone.kind, marked = true } }
                        saved.tiles[id] = square
                    end
                else
                    local meters = U().distanceSq(actor, square)
                    if (not saved.distance or meters < saved.distance) and Floor.clearOverflowTile(square) then
                        saved.best, saved.distance = square, meters
                    end
                end
                x, budget = x + 1, budget - 1
                if x > zone.x2 then x, y = zone.x1, y + 1 end
            end
            if y <= zone.y2 then
                saved.x, saved.y = x, y
                return nil
            end
            local best = saved.best
            if best then
                local pick = { id = zone.id, object = best,
                    destination = { square = best, zoneId = zone.id, kind = zone.kind } }
                list[#list + 1] = pick
                saved.tiles[zone.id] = best
            end
        end
        saved.zoneIndex = saved.zoneIndex + 1
        saved.x, saved.y, saved.best, saved.distance = nil, nil, nil, nil
    end
    return saved
end

local function shelfFronts(actor, state, survey, clearance)
    local scan = survey.shelfFronts
    if not scan then
        scan = { index = 1, seen = {}, choices = {} }
        survey.shelfFronts = scan
    end
    local navigation = SC.Navigation
    if not navigation or not navigation.interactionTargets then return scan.choices end
    local storages = survey.base.storages or {}
    -- The interaction helper reads eight neighbors even with cardinal-only
    -- access. Charge all eight, including those it rejects.
    local last = math.min(#storages, scan.index + OVERFLOW_TILE_SLICE / 8 - 1)
    for index = scan.index, last do
        local storage = storages[index]
        local shelf = SC.BaseLife.resolveObject(storage)
        local shelfSquare = shelf and U().squareOf(shelf)
        if shelfSquare then
            local targets = navigation.interactionTargets(actor, shelf,
                { requireDirectAccess = true, cardinalOnly = true })
            for _, tile in ipairs(targets) do
                if tile ~= shelfSquare and not scan.seen[tile]
                    and campDropTile(actor, tile, state.item, clearance)
                    and SC.BaseLife.canPlaceLootOverflowFloor(tile, true)
                    and safeTripOverflowTile(tile, survey.base) then
                    scan.seen[tile] = true
                    local choice = { id = U().squareKey(tile), object = tile,
                        destination = { square = tile, kind = "sorting_floor" } }
                    if U().directInteractionAccess(actor, tile) == true then return { choice }, true end
                    scan.choices[#scan.choices + 1] = choice
                end
            end
        end
    end
    scan.index = last + 1
    if scan.index > #storages then return scan.choices end
end

function Floor.overflowDestination(actor, state, tripCargo)
    local base = SC.BaseLife.active()
    local origin = U().squareOf(actor)
    if not base or not origin or SC.BaseLife.isInside(actor) ~= true
        and not (tripCargo and SC.BaseLife.withinWorkReach(actor) == true) then
        finishOverflowSurvey(state)
        return nil
    end
    local candidates = floorTiles(actor, state, base, origin, tripCargo)
    if not candidates then
        if now() - state.tripFloorTiles.startedAt < OVERFLOW_SURVEY_MS then return nil, "storage_route_pending" end
        finishOverflowSurvey(state)
        return nil
    end
    local marked, trash, fallback, tiles = candidates.marked, candidates.trash, candidates.fallback, candidates.tiles
    local current = now()
    local survey = state.overflowSurvey
    local fallbackId = fallback and fallback.id or nil
    if not survey or survey.actor ~= actor or survey.base ~= base or survey.origin ~= origin
        or survey.item ~= state.item or survey.fallbackId ~= fallbackId
        or tripCargo and survey.candidates ~= candidates
        or not sameOverflowTiles(survey.tiles, tiles) then
        survey = { actor = actor, base = base, origin = origin, item = state.item,
            tiles = tiles, fallbackId = fallbackId, candidates = candidates, startedAt = current,
            phaseAt = current, phase = "trash" }
        state.overflowSurvey = survey
        state.navigationChoice = nil
    end

    local function selectFloor(choices, key, surveyedFronts)
        if not surveyedFronts then
            for _, row in ipairs(choices) do
                if U().directInteractionAccess(actor, row.object) == true then return row.destination end
            end
        end
        local navigation = SC.Navigation
        local limit = tripCargo and 20000 or OVERFLOW_SURVEY_MS
        local started = tripCargo and survey.phaseAt or survey.startedAt
        if current - started >= limit or #choices == 0
            or not navigation or not navigation.selectInteraction then return nil end
        -- The transaction uses the logistics state to adopt this route.
        local selected, reason, receipt = navigation.selectInteraction(actor, state,
            key, choices, { nodeBudget = 1600, retainRoute = true,
                workCampOnly = tripCargo ~= nil, workReach = tripCargo ~= nil })
        if selected then return selected.destination, nil, receipt end
        -- The shared survey expires after 15 seconds without expansion or
        -- geometry progress. A productive marked route keeps its frontier.
        if reason == "pending" then return nil, "storage_route_pending" end
    end

    if survey.phase == "trash" then
        local destination, why, receipt = selectFloor(trash, "trip_cargo_trash_floor")
        if destination then finishOverflowSurvey(state) return destination, nil, receipt end
        if why then return nil, why end
        survey.phase, survey.phaseAt, state.navigationChoice = "marked", current, nil
    end
    if survey.phase == "marked" then
        local destination, why, receipt = selectFloor(marked, "loot_overflow_sorting_floor")
        if destination then finishOverflowSurvey(state) return destination, nil, receipt end
        if why then return nil, why end
        survey.phase, survey.phaseAt, state.navigationChoice = "overflow", current, nil
    end
    if survey.phase == "overflow" and fallback then
        local destination, why, receipt = selectFloor({ fallback }, "loot_overflow_camp_floor")
        if destination then finishOverflowSurvey(state) return destination, nil, receipt end
        if why then return nil, why end
    end
    if tripCargo then
        if survey.phase == "overflow" then
            local choices, busy = {}, false
            for _, row in ipairs(candidates.overflow) do
                if overflowClaimed(row.id, state) then busy = true
                elseif campDropTile(actor, row.object, state.item, candidates.clearance) then
                    choices[#choices + 1] = row
                end
            end
            local destination, why, receipt = selectFloor(choices, "loot_overflow_camp_floor")
            if destination then
                tripOverflowClaims[state] = destination.zoneId
                finishOverflowSurvey(state)
                return destination, nil, receipt
            end
            if why then return nil, why end
            if busy then
                finishOverflowSurvey(state)
                return nil, "storage_route_pending"
            end
            if candidates.overflowCount >= SC.BaseLife.MAX_LOOT_OVERFLOW_TILES then
                finishOverflowSurvey(state)
                if candidates.overflowFull == candidates.overflowCount then return nil, "camp_overflow_full" end
                return nil
            end
            survey.phase, survey.phaseAt, state.navigationChoice = "shelf_fronts", current, nil
        end
        local choices, direct = shelfFronts(actor, state, survey, candidates.clearance)
        if not choices then return nil, "storage_route_pending" end
        local destination, why, receipt
        if direct then destination = choices[1].destination
        else destination, why, receipt = selectFloor(choices, "trip_cargo_shelf_front", true) end
        if why then return nil, why end
        finishOverflowSurvey(state)
        if destination then
            local tile = destination.square
            local zone = campDropTile(actor, tile, state.item, candidates.clearance)
                and safeTripOverflowTile(tile, base) and SC.BaseLife.ensureLootOverflowFloor(tile, true)
            if zone then
                destination.zoneId = zone.id
                tripOverflowClaims[state] = zone.id
                return destination, nil, receipt
            end
            return nil, "storage_route_pending"
        end
        return nil
    end
    finishOverflowSurvey(state)
    -- The first worker chooses a reachable nearby tile. The camp owns that
    -- single square afterward, even when other workers approach it.
    local x, y, z = U().position(U().squareOf(actor))
    if not x then return nil end
    local offsets = { {0, -1}, {-1, 0}, {0, 1}, {1, 0}, {0, 0} }
    for _, offset in ipairs(offsets) do
        local square = U().gridSquare(x + offset[1], y + offset[2], z)
        if Floor.clearOverflowTile(square) and U().directInteractionAccess(actor, square) == true then
            local zone = SC.BaseLife.ensureLootOverflowFloor(square)
            if zone and pointIn(zone, U().position(square)) then
                return { square = square, zoneId = zone.id }
            end
        end
    end
end

function Floor.canDropTripCargo(actor, destination, item)
    local square = destination.square
    local zone = zoneById(destination.zoneId, destination.kind)
    local x, y, z = U().position(square)
    return pointIn(zone, x, y, z) and U().gridSquare(x, y, z) == square
        and U().directInteractionAccess(actor, square) == true
        and (not zone.lootOverflow or safeTripOverflowTile(square, SC.BaseLife.active()))
        and campDropTile(actor, square, item, pyreClearanceByFloor(SC.BaseLife.active()))
        and (destination.kind ~= "trash_pile" or SC.Logistics.isTrash(item))
end
local function count(list)
    if type(list) == "table" then return #list end
    return tonumber(call(list, "size"))
end
local function entry(list, index)
    if type(list) == "table" then return list[index + 1] end
    if SC.NativeList then return select(1, SC.NativeList.get(list, index)) end
    return call(list, "get", index)
end
local function worldItems(square)
    return call(square, "getWorldObjects")
        or type(square) == "table" and square.worldItems or nil
end
local function worldItemAt(square, id, jobId)
    local list = worldItems(square)
    local length = count(list)
    if not length or length > 4096 then return nil, nil end
    for index = 0, length - 1 do
        local worldItem = entry(list, index)
        local item = call(worldItem, "getItem")
            or type(worldItem) == "table" and worldItem.item or nil
        if item and itemId(item) == id and marker(item) == jobId
            and U().worldItemPresent(square, worldItem) == true then
            return item, worldItem
        end
    end
    return nil, nil
end
local function eligible(item, actor)
    local nativeId = item and itemId(item)
    if not nativeId then return false end
    local fields = data(item)
    if fields and type(fields[TRIP_CATEGORY]) == "table" and SC.Expedition and SC.Expedition.receiptPending
        and SC.Expedition.receiptPending(item) then return false end
    local ownerJob = marker(item)
    if ownerJob then
        if not SC.BaseLife or type(SC.BaseLife.job) ~= "function" then return false end
        local job = SC.BaseLife.job(ownerJob)
        local claim = job and job.type == "sort_floor" and type(job.target) == "table"
            and job.target.floorCargo or nil
        if type(claim) == "table" and tonumber(claim.itemId) == nativeId then return false end
        local stack=job and job.target and job.target.floorStack
        for _,id in ipairs(stack and stack.ids or {}) do if id==nativeId then return false end end
        -- An intake job can outlive its claim and later carry another item.
        -- Its old marker does not reserve this item against a fresh pickup.
        if not clear(item, ownerJob) then return false end
    end
    if SC.WorkTransport and SC.WorkTransport.foreignProtected
        and SC.WorkTransport.foreignProtected(item, actor, nil, nil, "authored_note_sort") then return false end
    if SC.ExpeditionWood and SC.ExpeditionWood.reserved and SC.ExpeditionWood.reserved(item) then return false end
    if SC.BaseWork and SC.BaseWork.choreReserved
        and SC.BaseWork.choreReserved(item) then return false end
    return true
end

local function advance(scan, zone)
    scan.objectIndex = 0
    scan.x = scan.x + 1
    if scan.x > zone.x2 then scan.x, scan.y = zone.x1, scan.y + 1 end
    if scan.y > zone.y2 then
        scan.x, scan.y = zone.x1, zone.y1
        return true
    end
    return false
end

-- At most sixteen tiles and thirty-two world objects per call, including an
-- unreadable square. Each zone keeps its cursor between maintenance pulses.
local function nextItem(zone, actor)
    local scan = scans[zone.id]
    if not scan or scan.x < zone.x1 or scan.x > zone.x2
        or scan.y < zone.y1 or scan.y > zone.y2 then
        scan = { x = zone.x1, y = zone.y1, objectIndex = 0,
            blocked = {}, blockedOrder = {}, blockedReason = nil, sawBlocked = false,
            incomplete = false }
        scans[zone.id] = scan
    end
    local squares, objects = 0, 0
    local function passResult()
        local reason = scan.incomplete and "floor_source_unloaded"
            or scan.sawBlocked and scan.blockedReason or "floor_empty"
        scan.incomplete, scan.sawBlocked = false, false
        if reason == "floor_empty" then scan.blockedReason = nil end
        return nil, reason
    end
    while squares < 16 and objects < 32 do
        local square = U().gridSquare(scan.x, scan.y, zone.z)
        local list = square and worldItems(square) or nil
        local length = count(list)
        if not square or length == nil or length > 4096 then
            scan.incomplete = true
            squares = squares + 1
            if advance(scan, zone) then return passResult() end
        elseif scan.objectIndex >= length then
            squares = squares + 1
            if advance(scan, zone) then return passResult() end
        else
            local worldItem = entry(list, scan.objectIndex)
            scan.objectIndex = scan.objectIndex + 1
            objects = objects + 1
            local item = call(worldItem, "getItem")
                or type(worldItem) == "table" and worldItem.item or nil
            local nativeId = item and itemId(item)
            local cooldown = nativeId and scan.blocked[nativeId]
            if cooldown and cooldown <= now() then
                scan.blocked[nativeId] = nil
                for orderIndex = #scan.blockedOrder, 1, -1 do
                    if scan.blockedOrder[orderIndex] == nativeId then
                        table.remove(scan.blockedOrder, orderIndex)
                    end
                end
                local anyBlocked = false
                for _ in pairs(scan.blocked) do anyBlocked = true break end
                if not anyBlocked then scan.blockedReason = nil end
                cooldown = nil
            end
            if cooldown then scan.sawBlocked = true end
            if not cooldown and eligible(item, actor)
                and U().worldItemPresent(square, worldItem) == true then
                return { item = item, worldItem = worldItem, square = square, sourceIndex=scan.objectIndex-1 }
            end
        end
    end
    return nil, "floor_scan_pending"
end

local function deferItem(zone, item, reason)
    local scan = scans[zone.id]
    local nativeId = item and itemId(item)
    if not scan or not nativeId then return end
    if scan.blocked[nativeId] == nil then
        scan.blockedOrder[#scan.blockedOrder + 1] = nativeId
    end
    scan.blocked[nativeId] = now() + 30000
    while #scan.blockedOrder > 128 do
        local old = table.remove(scan.blockedOrder, 1)
        scan.blocked[old] = nil
    end
    scan.blockedReason = reason
    scan.sawBlocked = true
end

local function rewind(zone)
    local scan = scans[zone.id]
    if scan then
        scan.x, scan.y, scan.objectIndex = zone.x1, zone.y1, 0
    end
end

-- A worker that died or was dismissed for good can never deliver or return
-- what it carried (SCBaseFuel's rule: a companion not yet restored from the
-- save still counts as present).
local function workerGone(id)
    if id == nil then return true end
    return SC.BaseWork ~= nil and type(SC.BaseWork.workerUnregistered) == "function"
        and SC.BaseWork.workerUnregistered(id) == true
end

local function openJob(base, zoneId)
    for _, job in ipairs(base.jobs or {}) do
        if job.type == "sort_floor" and job.state ~= "completed"
            and job.state ~= "cancelled" and type(job.target) == "table"
            and job.target.zoneId == zoneId then return job end
    end
    return nil
end

function Floor.audit(base)
    if not base then return false, "base_missing" end
    -- No other resident may take a job assigned to a worker, so a claim left
    -- by one who died or was dismissed would stop its floor for good.
    for _, job in ipairs(base.jobs or {}) do
        if job.type == "sort_floor" and type(job.target) == "table"
            and job.target.floorCargo and workerGone(job.assignedId) then
            Floor.cancel(nil, job)
        end
    end
    -- Keep the original shared spot. Extra marks can go away once their
    -- loaded tiles are empty and no worker can still drop or return cargo.
    local primary = SC.BaseLife.lootOverflowFloor and SC.BaseLife.lootOverflowFloor()
    if primary then
        for index = #base.zones, 1, -1 do
            local zone = base.zones[index]
            if zone.lootOverflow and zone ~= primary and not overflowClaimed(zone.id) then
                local tile = U().gridSquare(zone.x1, zone.y1, zone.z)
                -- removeZone protects claimed sorting cargo and retires empty jobs.
                if count(worldItems(tile)) == 0 and SC.BaseLife.removeZone(zone.id) then
                    scans[zone.id] = nil
                end
            end
        end
    end
    local actor
    for _, id in ipairs(SC.BaseLife.dutyResidentIds()) do
        local record = SC.Registry and SC.Registry.byId and SC.Registry.byId(id)
        if record and record.actor then actor = record.actor break end
    end
    if not actor then return false, "floor_worker_missing" end
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "sorting_floor" and not openJob(base, zone.id) then
            local candidate, reason = nextItem(zone, actor)
            if candidate then
                -- Audit is only a probe. Let the worker examine this exact
                -- slot again rather than beginning after the sole item.
                local scan = scans[zone.id]
                scan.objectIndex = math.max(0, scan.objectIndex - 1)
                local x = math.floor((zone.x1 + zone.x2) / 2)
                local y = math.floor((zone.y1 + zone.y2) / 2)
                return SC.BaseLife.enqueueJob({ type = "sort_floor", priority = 2,
                    target = { zoneId = zone.id, x = x, y = y, z = zone.z } })
            end
            if reason == "floor_scan_pending" then return false, reason end
        end
    end
    return false, "no_floor_items"
end

local function trashDestination(actor, job)
    local target = job and job.target or nil
    local point = target and target.trashPoint or nil
    local zone = target and zoneById(target.trashZoneId, "trash_pile") or nil
    if zone and point and pointIn(zone, point.x, point.y, point.z) then
        local square = U().gridSquare(point.x, point.y, point.z)
        if square and U().isSquareFree(square) then
            return { zoneId = zone.id, square = square }
        end
    end
    local base = SC.BaseLife and SC.BaseLife.active()
    local best, bestDistance
    local marked = false
    for _, zone in ipairs(base and base.zones or {}) do
        if zone.kind == "trash_pile" then
            marked = true
            for y = zone.y1, zone.y2 do
                for x = zone.x1, zone.x2 do
                    local square = U().gridSquare(x, y, zone.z)
                    if square and U().isSquareFree(square) then
                        local distance = U().distanceSq(actor, square)
                        if not bestDistance or distance < bestDistance then
                            best, bestDistance = { zoneId = zone.id,
                                square = square }, distance
                        end
                    end
                end
            end
        end
    end
    return best, best and nil or marked and "floor_trash_pile_unavailable"
        or "floor_trash_pile_missing"
end

local function destination(actor, item, job)
    if SC.Logistics and SC.Logistics.isTrash(item) then
        if Custody.noteProtected(item) then return nil, "trash", "floor_storage_missing" end
        local pile, reason = trashDestination(actor, job)
        return pile and { kind = "trash", zoneId = pile.zoneId,
            square = pile.square } or nil, "trash", reason
    end
    if not SC.BaseWork or not SC.BaseWork.floorDestinations then
        return nil, nil, "floor_sorter_unavailable"
    end
    local fields = data(item)
    local tripCategory = fields and fields[TRIP_CATEGORY]
    if type(tripCategory) == "table" then tripCategory = tripCategory.category end
    local failed = job and job.target and job.target.failedFloorDestinations or nil
    local rows, category, reason = SC.BaseWork.floorDestinations(actor, item, tripCategory, failed)
    if #rows == 0 then return nil, category, reason end
    for _, row in ipairs(rows) do
        local storage = row.destination
        local key = storage and (storage.id or storage.zoneId and
            (storage.zoneId .. ":" .. tostring(storage.x) .. ":" .. tostring(storage.y)))
        if not failed or not failed[key] then
            return { kind = "storage", storage = storage,
                container = row.container, key = key }, category
        end
    end
    return nil, category, "floor_storage_unavailable"
end

local storageWait = {
    floor_storage_full = true, floor_storage_unavailable = true,
    floor_storage_missing = true, floor_source_unloaded = true,
    floor_trash_pile_missing = true, floor_trash_pile_unavailable = true,
}

-- Recheck a blocked intake without taking a worker off another job. The
-- floor cursor and item cooldowns keep the probe bounded across retries.
function Floor.retryReady(actor, job)
    local target = job and job.target
    if not actor or not target or target.floorCargo or job.state ~= "blocked"
        or not storageWait[job.blocker] then return true end
    local zone = zoneById(target.zoneId, "sorting_floor")
    if not zone then return true end
    local current = now()
    if (job.retryAt or 0) > current then return false end
    for _ = 1, 2 do
        local selected, scanReason = nextItem(zone, actor)
        if not selected then
            if scanReason == "floor_empty" then return true end
            if storageWait[scanReason] then job.blocker = scanReason end
            if scanReason == "floor_scan_pending" then
                job.retryAt = current + 1000 -- continue the same bounded pass
            else
                local waiting = SC.CampJobs.matchRetryRule("waiting", job, job.blocker)
                job.retryAt = current + (waiting and waiting.delayMs or 60000)
            end
            return false
        end
        local chosen, category, why = destination(actor, selected.item, job)
        if chosen then
            scans[zone.id].objectIndex = selected.sourceIndex
            return true
        end
        if storageWait[why] then job.blocker, target.floorCategory = why, category end
        deferItem(zone, selected.item, why)
    end
    job.retryAt = current + 1000
    return false
end

local function containerItems(container)
    local list = call(container, "getItems")
        or type(container) == "table" and container.items or nil
    return list, count(list)
end

local function ownedContainer(node, root)
    local checked = 0
    while node and node.parent do
        checked = checked + 1
        if checked > 32 or call(node.bag, "getItemContainer") ~= node.container
            or call(node.bag, "getContainer") ~= node.parent.container
            or U().inventoryContains(node.parent.container, node.bag) ~= true then
            return false
        end
        node = node.parent
    end
    return node ~= nil and node.container == root
end

-- The general AI inventory scanner reserves space for bags, so it may never
-- visit a crowded root's tail, and it stops after one bag level. Search this
-- saved exact identity with a cursor instead: at most 128 item/node visits per
-- update and 256 distinct containers, with a cycle guard and 32-level ancestry
-- bound. A found item's
-- ancestor bags remain part of its ownership proof while it is delivered.
local CARGO_PULSE_VISITS = 128
-- A miss read across several updates can race an item moving between bags,
-- so it is confirmed by one synchronous pass. 0.26.60 read up to 1024 entries
-- on every update; the cursor spends that only once, after a miss.
local CARGO_PROOF_VISITS = 1024

local function newCargoSearch(actor, root)
    return { actor = actor, root = root, queue = { { container = root, index = 0 } },
        seen = { [root] = true }, cursor = 1, pulses = 0, incomplete = false }
end

-- At most `budget` item/node visits. Returns the exact item and its container,
-- or nil, nil and whether the search has read everything it can.
local function stepCargoSearch(search, claim, jobId, budget)
    local root = search.root
    search.pulses = search.pulses + 1
    local work = 0
    local readNode, list, length, owned
    while search.cursor <= #search.queue and work < budget do
        local node = search.queue[search.cursor]
        if readNode ~= node then
            work = work + 1
            readNode = node
            list, length = containerItems(node.container)
            owned = ownedContainer(node, root)
        end
        if length == nil or not owned then
            search.incomplete = true
            search.cursor = search.cursor + 1
        elseif node.index >= length then
            search.cursor = search.cursor + 1
        elseif work >= budget then
            break
        else
            local item = entry(list, node.index)
            node.index, work = node.index + 1, work + 1
            if not item then search.incomplete = true end
            if item and itemId(item) == claim.itemId and marker(item) == jobId
                and call(item, "getContainer") == node.container
                and U().inventoryContains(node.container, item) == true then
                search.found = { item = item, node = node }
                return item, node.container
            end
            local nested = item and call(item, "getItemContainer") or nil
            if nested and not search.seen[nested] then
                if #search.queue < 256 then
                    search.seen[nested] = true
                    search.queue[#search.queue + 1] = {
                        container = nested, bag = item, parent = node, index = 0,
                    }
                else search.incomplete = true end
            end
        end
    end
    return nil, nil, search.cursor > #search.queue
end

-- Returns item, owner, complete, searching. `complete` on a miss means the
-- item is proven absent. `proving` runs only the synchronous pass, which never
-- reports `searching`: past its bound the answer is simply unproven.
local function carried(actor, claim, jobId, proving)
    local root = U().inventory(actor)
    if not root then return nil, nil, false end
    if proving then
        local proof = newCargoSearch(actor, root)
        local item, owner, done = stepCargoSearch(proof, claim, jobId, CARGO_PROOF_VISITS)
        if item then
            cargoSearches[jobId] = proof
            return item, owner, true
        end
        cargoSearches[jobId] = nil
        return nil, nil, done and not proof.incomplete, false
    end
    local search = cargoSearches[jobId]
    if not search or search.actor ~= actor or search.root ~= root then
        search = newCargoSearch(actor, root)
        cargoSearches[jobId] = search
    end
    local found = search.found
    if found then
        if itemId(found.item) == claim.itemId and marker(found.item) == jobId
            and call(found.item, "getContainer") == found.node.container
            and U().inventoryContains(found.node.container, found.item) == true
            and ownedContainer(found.node, root) then
            return found.item, found.node.container, true
        end
        cargoSearches[jobId] = nil
        return carried(actor, claim, jobId)
    end
    local item, owner, done = stepCargoSearch(search, claim, jobId, CARGO_PULSE_VISITS)
    if item then return item, owner, true end
    if not done then return nil, nil, false, true end
    cargoSearches[jobId] = nil
    if search.pulses == 1 then return nil, nil, not search.incomplete, false end
    return carried(actor, claim, jobId, true)
end

local function releaseClaim(job)
    local claim,stack=job.target.floorCargo,job.target.floorStack
    if stack and claim then
        for index=#stack.ids,1,-1 do if stack.ids[index]==claim.itemId then table.remove(stack.ids,index) end end
        if #stack.ids>0 then
            job.target.floorCargo={zoneId=claim.zoneId,itemId=stack.ids[1],x=claim.x,y=claim.y,z=claim.z}
            cargoSearches[job.id]=nil;returning[job.id]=nil
            return
        end
    end
    job.target.floorStack=nil
    job.target.floorCargo, job.target.trashZoneId,
        job.target.trashPoint = nil, nil, nil
    job.target.failedFloorDestinations, job.target.floorReturnReason = nil, nil
    job.assignedId = nil
    returning[job.id] = nil
    cargoSearches[job.id] = nil
end

local function releaseWorldClaim(job, item)
    if item and marker(item) == job.id then clear(item, job.id) end
    releaseClaim(job)
end

local function putDown(job, item, owner, square)
    if not square then return false, "floor_drop_square_missing" end
    local dropped, wrapper = U().dropItem(owner, square, item)
    if not dropped or U().worldItemPresent(square, wrapper) ~= true
        or U().inventoryContains(owner, item) ~= false then
        return false, dropped and "floor_return_unverified" or wrapper
    end
    if not clear(item, job.id) then return false, "floor_marker_clear_failed" end
    releaseClaim(job)
    return true, "floor_item_returned"
end

local function floorPickupAccess(actor, square)
    if U().sameSquare(actor, square) then return true end
    return U().directInteractionAccess(actor, square)
end

-- Returning cargo can use the original floor tile only if it is still in
-- reach. Otherwise leave it where the carrier stands.
local function setDown(actor, job, claim, item, owner)
    -- A read note may have been picked up before its shelf disappeared or
    -- sorting was cancelled. It stays with the carrier. Retire only our claim.
    if Custody.noteProtected(item) then
        if call(item, "getContainer") ~= owner or U().inventoryContains(owner, item) ~= true then
            return false, "floor_cargo_owner_unknown"
        end
        if not clear(item, job.id) then return false, "floor_marker_clear_failed" end
        releaseClaim(job)
        return true
    end
    local square = zoneById(claim.zoneId, "sorting_floor")
        and U().gridSquare(claim.x, claim.y, claim.z) or nil
    local reachable = square and floorPickupAccess(actor, square)
    return putDown(job, item, owner, reachable and square or U().squareOf(actor))
end

local function approachPickup(actor, square, worldItem)
    local atPickup, targets = floorPickupAccess(actor, square)
    if atPickup then return true, "arrived", true end
    if not SC.Navigation or not SC.Navigation.requestAny then
        return false, "navigation_unavailable"
    end
    targets = targets or {}
    -- Loose items can be reached from a clear neighboring tile like the
    -- player's Ground inventory. The item tile itself may contain furniture.
    if U().isSquareFree(square) and not U().squareOccupyingObject(square) then
        targets[#targets + 1] = square
    end
    if #targets == 0 then return false, "no_interaction_targets" end
    local moving, reason = SC.Navigation.requestAny(actor, targets, "walk", {
        action = "move_to_floor_item", targetSquare = square, object = worldItem,
        requireSameSquare = true, continuousApproach = true,
        workCampOnly = true, workReach = true,
    })
    local arrived = moving == true and reason == "arrived" and floorPickupAccess(actor, square)
    if arrived then return true, "arrived", true end
    if moving == true and reason == "arrived" then
        return false, "floor_pickup_access_changed", true
    end
    return false, reason or "floor_approach_failed", moving == true
end

local function approach(actor, square, action)
    if U().sameSquare(actor, square) and U().isSquareFree(square) then
        return true, "arrived"
    end
    if not SC.Navigation or not SC.Navigation.requestAny then
        return false, "navigation_unavailable"
    end
    local free = U().isSquareFree(square)
    local targets = free and { square }
        or SC.Navigation.interactionTargets(actor, square, { requireDirectAccess = true })
    if not targets or #targets == 0 then return false, "no_interaction_targets" end
    local moving, reason, reached = SC.Navigation.requestAny(actor, targets, "walk", {
        action = action, targetSquare = square,
        requireSameSquare = not free,
        arrivalDistance = free and 0.45 or nil,
        workCampOnly = true, workReach = true,
    })
    return moving == true and reason == "arrived"
        and (reached == nil or U().sameSquare(actor, reached)),
        moving == true and reason or reason or "floor_approach_failed", moving == true
end

-- An item with nowhere to go is carried back to its own floor tile and put
-- down there. A worker that cannot get there within half a minute, or whose
-- intake zone is gone, puts it down where it stands instead. The first reason
-- is kept for the job's blocker while the worker walks.
local function carryBack(actor, job, claim, item, owner, why)
    job.target.floorReturnReason = job.target.floorReturnReason or why
    local reason = job.target.floorReturnReason
    returning[job.id] = returning[job.id] or now()
    local square = zoneById(claim.zoneId, "sorting_floor")
        and U().gridSquare(claim.x, claim.y, claim.z) or nil
    if square and now() - returning[job.id] < RETURN_MS and not Custody.noteProtected(item) then
        local arrived, approachReason, moving = approach(actor, square, "return_to_sorting_floor")
        if not arrived and moving then return true, approachReason, false end
    end
    if waitingForCampSave() then return true, "base_storage_commit_wait", false end
    local okay, dropReason = setDown(actor, job, claim, item, owner)
    local zone = okay and zoneById(claim.zoneId, "sorting_floor") or nil
    if zone then rewind(zone) end
    return okay, okay and reason or dropReason, true
end

function Floor.pause(actor, job, reason)
    local visual = actor and visuals[actor] or nil
    local zone = job and type(job.target) == "table"
        and zoneById(job.target.zoneId, "sorting_floor") or nil
    if not visual or job and visual.jobId ~= job.id then
        if zone then rewind(zone) end
        return true
    end
    local native = SC.NativeActions
    local stopped, why = true, nil
    if native and visual.token and type(native.cancelVisualOwned) == "function" then
        stopped, why = native.cancelVisualOwned(actor, visual.token,
            reason or "floor_sort_paused")
    elseif native and type(native.visualToken) ~= "function"
        and type(native.cancelVisual) == "function" then
        -- Lightweight adapters have no ownership tokens. The live adapter
        -- always supplies one; never cancel another job's replacement there.
        stopped, why = native.cancelVisual(actor, reason or "floor_sort_paused")
    end
    if stopped == false then return false, why or "floor_pickup_cancel_pending" end
    visuals[actor] = nil
    if zone then rewind(zone) end
    return true
end

-- A saved assignment alone has no visual. Match the leased worker and
-- exact runtime pickup, including when its registry entry is dormant.
function Floor.pauseJob(job, workerId, reason)
    for actor, visual in pairs(visuals) do
        if visual.jobId == job.id and visual.workerId == workerId then
            return Floor.pause(actor, job, reason)
        end
    end
    return true
end

-- Decision must poll this controller before a generic visual hold consumes
-- the turn, including the native action's unclaimed completion result.
function Floor.pendingPickup(actor)
    local visual = actor and visuals[actor]
    if visual then return visual.jobId, visual.token end
end

local function pickupVisual(actor, job, selected)
    local item = selected.item
    local visual = visuals[actor]
    if visual and visual.item == item and visual.jobId == job.id then
        local native = SC.NativeActions
        if visual.token and native and type(native.visualToken) == "function"
            and native.visualToken(actor, "loot_container") ~= visual.token then
            local phase, owner, activity = "unknown", "unknown", "unknown"
            if type(native.activityStatus) == "function" then
                phase, owner, activity = native.activityStatus(actor)
            end
            visuals[actor] = nil
            -- The native record can expire before this job polls its result.
            -- Only an exact completed token is sufficient to pick up the item.
            if phase == "none" then
                if type(native.visualCompleted) == "function"
                    and native.visualCompleted(actor, visual.token, "loot_container") then
                    return true, "floor_pickup_ready"
                end
                if not selected.pickupRetried then
                    selected.pickupRetried = true
                    return false, "floor_pickup_animation", false
                end
            end
            print("[LivingFellows/floor-pickup] actor=" .. tostring(U().idOf(actor))
                .. " job=" .. tostring(job.id) .. " expected=loot_container phase="
                .. tostring(phase) .. " owner=" .. tostring(owner) .. " action="
                .. tostring(activity) .. " ageMs=" .. tostring(now() - visual.startedAt))
            return false, "floor_pickup_animation_replaced", true
        end
        local status = SC.NativeActions and SC.NativeActions.visualStatus
            and SC.NativeActions.visualStatus(actor, "loot_container") or nil
        local timeout = U().config("actionAnimationTimeoutMs")
        if status == "active" and now() - visual.startedAt < timeout then
            return false, "floor_pickup_animation", false
        end
        local stopped, stopReason = Floor.pause(actor, job,
            status == "completed" and "floor_pickup_completed" or "floor_pickup_failed")
        if stopped ~= true then return false, stopReason, false end
        return status == "completed" or status == nil,
            status == "completed" and "floor_pickup_ready"
                or status == nil and "floor_pickup_ready"
                or "floor_pickup_animation_failed", status ~= nil and status ~= "completed"
    end
    if visual then
        local stopped, why = Floor.pause(actor, nil, "floor_pickup_changed")
        if stopped ~= true then return false, why, false end
    end
    if SC.Navigation and SC.Navigation.cancel then
        SC.Navigation.cancel(actor, "floor_pickup")
    end
    if SC.NativeActions and SC.NativeActions.stopDirect then
        SC.NativeActions.stopDirect(actor)
    else U().stop(actor) end
    local accepted = U().move(actor, "walk", {
        action = "loot_container", item = item, worldItem = selected.worldItem,
        targetSquare = selected.square, lootPosition = "Low", floorSort = true,
    })
    if accepted ~= true then return false, "floor_pickup_animation_rejected", true end
    visuals[actor] = { item = item, jobId = job.id, workerId = U().idOf(actor), startedAt = now(),
        token = SC.NativeActions and type(SC.NativeActions.visualToken) == "function"
            and SC.NativeActions.visualToken(actor, "loot_container") or nil }
    return false, "floor_pickup_animation", false
end

function Floor.update(actor, baseState, job)
    local zone = type(job.target) == "table"
        and zoneById(job.target.zoneId, "sorting_floor") or nil
    if not zone then return false, "floor_zone_missing", true end
    local claim = job.target.floorCargo
    if claim then
        if job.assignedId and job.assignedId ~= U().idOf(actor) then
            return false, "floor_cargo_other_worker", true
        end
        local item, owner, complete, searching = carried(actor, claim, job.id)
        if not item then
            if searching then return true, "floor_cargo_search_pending", false end
            local square = U().gridSquare(claim.x, claim.y, claim.z)
            if not square then return false, "floor_source_unloaded", true end
            local worldItem, wrapper = worldItemAt(square, claim.itemId, job.id)
            if worldItem and wrapper then
                -- A reload before the verified pickup leaves the exact item
                -- on the floor. Release the claim and select it again.
                releaseWorldClaim(job, worldItem)
                rewind(zone)
                return true, "floor_item_still_on_ground"
            end
            if complete then
                -- Neither carried nor on its tile: the player took it or it
                -- was used up. Nothing is left to deliver, and a claim kept
                -- for it would hold the zone and its job forever.
                releaseClaim(job)
                rewind(zone)
                return true, "floor_cargo_absent"
            end
            return false, "floor_cargo_owner_unknown", true
        end
        local root = U().inventory(actor)
        if owner ~= root then
            if waitingForCampSave() then return true, "base_storage_commit_wait", false end
            local moved, reason = U().transferItemVerified(owner, root, item)
            if not moved then return false, reason or "floor_bag_transfer_failed", true end
            owner = root
        end
        local chosen, category, why = destination(actor, item, job)
        job.target.floorCategory = category
        if not chosen then
            return carryBack(actor, job, claim, item, owner, why)
        end
        if chosen.kind == "trash" then
            job.target.trashZoneId = chosen.zoneId
            local tx, ty, tz = U().position(chosen.square)
            job.target.trashPoint = { x = tx, y = ty, z = tz }
            local arrived, reason, moving = approach(actor, chosen.square, "move_to_trash_pile")
            if not arrived then return moving, reason, not moving end
            if waitingForCampSave() then return true, "base_storage_commit_wait", false end
            local dropped, wrapper = U().dropItem(owner, chosen.square, item)
            if not dropped or U().worldItemPresent(chosen.square, wrapper) ~= true
                or U().inventoryContains(owner, item) ~= false then
                return false, dropped and "floor_trash_drop_unverified" or wrapper, true
            end
            if not clear(item, job.id) then return false, "floor_marker_clear_failed", true end
            Floor.noteTripDrop(item, nil)
            releaseClaim(job)
            rewind(zone)
            return true, "floor_item_discarded"
        end
        job.target.trashZoneId, job.target.trashPoint = nil, nil
        local moved,reason
        if job.target.floorStack and baseState.floorStackDestination==chosen.key
            and SC.BaseWork.depositStackItem and not campSaveHoldsSorting() then
            moved,reason=SC.BaseWork.depositStackItem(actor,chosen.storage,chosen.container,item)
            if moved then reason="base_supply_returned" end
            if not moved and reason=="base_storage_out_of_reach" then
                baseState.floorStackDestination=nil
                moved,reason=SC.BaseWork.depositToStorage(actor,baseState,
                    chosen.storage,chosen.container,item,floorDepositOptions)
            end
        else
            moved,reason=SC.BaseWork.depositToStorage(actor,baseState,
                chosen.storage,chosen.container,item,floorDepositOptions)
        end
        if moved and reason == "base_supply_returned" then
            local present = chosen.storage.kind == "log_yard"
                and call(item, "getWorldItem") ~= nil
                or U().inventoryContains(chosen.container, item) == true
            if not present or U().inventoryContains(owner, item) ~= false then
                return false, "floor_deposit_unverified", true
            end
            if not clear(item, job.id) then return false, "floor_marker_clear_failed", true end
            Floor.noteTripDrop(item, nil)
            if job.target.floorStack then baseState.floorStackDestination=chosen.key end
            releaseClaim(job)
            rewind(zone)
            -- Bundling consumes the exact loose log. Finish its ownership
            -- receipt first, while that identity is still verifiable.
            if chosen.storage.kind == "log_yard" and SC.LogYard
                and type(SC.LogYard.bundleAt) == "function" then
                SC.LogYard.bundleAt(actor, chosen.container)
            end
            return true, "floor_item_stored"
        end
        if not moved then
            job.target.failedFloorDestinations =
                job.target.failedFloorDestinations or {}
            job.target.failedFloorDestinations[chosen.key] = true
            local alternate = destination(actor, item, job)
            if alternate then
                baseState.visualAt = nil
                return true, "floor_destination_changed"
            end
            return carryBack(actor, job, claim, item, owner,
                reason == "destination_full" and "floor_storage_full" or reason)
        end
        return moved == true, reason or "floor_deposit_pending", false
    end

    local selected = baseState.floorCandidate
    if not selected or not selected.item or not selected.worldItem
        or U().worldItemPresent(selected.square, selected.worldItem) ~= true then
        selected = nil
        baseState.floorCandidate = nil
    end
    local visual = visuals[actor]
    if visual and (not selected or visual.item ~= selected.item or visual.jobId ~= job.id) then
        local stopped, why = Floor.pause(actor, nil, "floor_pickup_changed")
        if stopped ~= true then return true, why, false end
        visual = nil
    end
    if not selected then
        local reason
        selected, reason = nextItem(zone, actor)
        if not selected then
            if reason == "floor_scan_pending" then return true, reason end
            if reason ~= "floor_empty" then return false, reason, true end
            return true, "floor_sort_complete", false, true
        end
        baseState.floorCandidate = selected
    end
    local chosen, category, why = destination(actor, selected.item, job)
    job.target.floorCategory = category
    if not chosen then
        if visual then
            local stopped, stopReason = Floor.pause(actor, job, "floor_storage_unavailable")
            if stopped ~= true then return true, stopReason, false end
        end
        baseState.floorCandidate = nil
        deferItem(zone, selected.item, why)
        return true, "floor_item_waiting_storage"
    end
    local root = U().inventory(actor)
    local hasRoom = SC.WorkTransport and SC.WorkTransport.hasRoom
        and SC.WorkTransport.hasRoom(root, actor, selected.item) == true
    if not hasRoom then
        if visual then
            local stopped, stopReason = Floor.pause(actor, job, "floor_worker_full")
            if stopped ~= true then return true, stopReason, false end
        end
        -- Set the item aside like one with no storage and go on to the next.
        -- Returning straight away let the scan pass it by, so the floor read
        -- as empty, the job completed and audit queued the same item again.
        baseState.floorCandidate = nil
        deferItem(zone, selected.item, "floor_worker_full")
        return true, "floor_item_too_heavy"
    end
    if visual then
        -- A shove or crowd yield can move the worker before the Loot action
        -- finishes. Settle our exact action before asking navigation to walk.
        if floorPickupAccess(actor, selected.square) ~= true then
            local stopped, why = Floor.pause(actor, job, "floor_pickup_out_of_reach")
            return true, stopped == true and "floor_pickup_reapproach" or why, false
        end
    else
        local arrived, reason, moving = approachPickup(actor, selected.square, selected.worldItem)
        if not arrived then return moving, reason, not moving end
    end
    if waitingForCampSave() then return true, "base_storage_commit_wait", false end
    local ready, visualReason, failed = pickupVisual(actor, job, selected)
    if not ready then return not failed, visualReason, failed end
    -- The verified ownership transfer itself has no proximity check.
    if floorPickupAccess(actor, selected.square) ~= true then
        return true, "floor_pickup_reapproach", false
    end
    local x, y, z = U().position(selected.square)
    if not pointIn(zone, x, y, z) or not itemId(selected.item)
        or Custody.noteProtected(selected.item, "authored_note_sort")
        or U().worldItemPresent(selected.square, selected.worldItem) ~= true then
        baseState.floorCandidate = nil
        return false, "floor_source_changed", true
    end
    local receipt = { zoneId = zone.id, itemId = itemId(selected.item),
        x = x, y = y, z = z }
    job.target.floorCargo = receipt
    job.assignedId = U().idOf(actor)
    if not mark(selected.item, job.id) then
        job.target.floorCargo, job.assignedId = nil, nil
        return false, "floor_item_claim_failed", true
    end
    local taken, takeReason = U().takeWorldItemVerified(selected.worldItem,
        root, selected.item)
    baseState.floorCandidate = nil
    if not taken then
        if U().worldItemPresent(selected.square, selected.worldItem) == true then
            releaseWorldClaim(job, selected.item)
            rewind(zone)
        end
        return false, takeReason or "floor_pickup_unverified", true
    end
    if U().inventoryContains(root, selected.item) ~= true then
        return false, "floor_pickup_unverified", true
    end
    local batch = SC.CampJobs.sortBatchOwner("compatible")
    if chosen.kind=="storage" and chosen.storage.kind~="log_yard"
        and batch and type(batch.roomForExtra) == "function" and U().itemType then
        -- Same tile and destination only. Claim each world object before its
        -- verified pickup; grouping never combines item data or creates items.
        local stack={ids={receipt.itemId}}
        local list=worldItems(selected.square)
        local snapshot={}
        local length=count(list) or 0
        for offset=0,math.min(length-1,47) do
            snapshot[#snapshot+1]=entry(list,((selected.sourceIndex or 0)+offset)%length)
        end
        for _,wrapper in ipairs(snapshot) do
            if #stack.ids>=20 then break end
            local candidate=call(wrapper,"getItem") or type(wrapper)=="table" and wrapper.item
            if candidate and eligible(candidate,actor) and batch.compatible(selected.item,candidate)
                and batch.roomForExtra(actor,candidate)
                and SC.WorkTransport.hasRoom(root,actor,candidate)==true
                and U().worldItemPresent(selected.square,wrapper)==true then
                local nextDestination=destination(actor,candidate,job)
                if nextDestination and nextDestination.key==chosen.key and mark(candidate,job.id) then
                    stack.ids[#stack.ids+1]=itemId(candidate);job.target.floorStack=stack
                    local okay=U().takeWorldItemVerified(wrapper,root,candidate)
                    if not okay then
                        if U().worldItemPresent(selected.square,wrapper)==true then
                            clear(candidate,job.id);table.remove(stack.ids)
                        end
                        break
                    end
                end
            end
        end
        if #stack.ids>1 then job.target.floorStack=stack end
    end
    return true, "floor_item_carried"
end

local updateOne=Floor.update
function Floor.update(actor,baseState,job)
    for _=1,20 do
        local handled,why,terminal,complete=updateOne(actor,baseState,job)
        if why~="floor_item_stored" or not job.target.floorStack or not job.target.floorCargo then
            if not job.target.floorStack then baseState.floorStackDestination=nil end
            return handled,why,terminal,complete
        end
    end
    return true,"floor_item_stored"
end

function Floor.cancel(actor, job)
    local stopped, why = Floor.pause(actor, job, "floor_sort_cancelled")
    if stopped ~= true then return false, why end
    if not job or type(job.target) ~= "table" or not job.target.floorCargo then
        return true
    end
    local claim = job.target.floorCargo
    local sourceZone = zoneById(claim.zoneId, "sorting_floor")
    local square = U().gridSquare(claim.x, claim.y, claim.z)
    if not actor then
        -- A dormant worker may still come back with the item. One gone for
        -- good took it with it, and refusing here would keep the job, its
        -- zone and the camp itself from ever being cancelled or removed.
        if not workerGone(job.assignedId) then return false, "floor_worker_unavailable" end
        releaseWorldClaim(job, square and worldItemAt(square, claim.itemId, job.id) or nil)
        if sourceZone then rewind(sourceZone) end
        return true, "floor_worker_gone"
    end
    -- Cancel is one call, so it reads the carrier in one bounded pass rather
    -- than leaving a cursor search half done.
    local item, owner, complete = carried(actor, claim, job.id, true)
    if item then
        local okay, reason = setDown(actor, job, claim, item, owner)
        if okay then
            visuals[actor] = nil
            if sourceZone then rewind(sourceZone) end
        end
        return okay, reason
    end
    local worldItem = square and worldItemAt(square, claim.itemId, job.id)
    if worldItem then
        releaseWorldClaim(job, worldItem)
        if sourceZone then rewind(sourceZone) end
        visuals[actor] = nil
        return true, "floor_item_still_on_ground"
    end
    if complete and square then
        releaseClaim(job)
        if sourceZone then rewind(sourceZone) end
        visuals[actor] = nil
        return true, "floor_cargo_absent"
    end
    -- An unloaded source tile may still hold it; that settles once it loads.
    if not square then return false, "floor_source_unloaded" end
    -- Not found in the readable part of an inventory past the proof bound, or
    -- behind an unreadable bag. Nothing in the game will settle that, and a
    -- refusal here keeps the worker on duty and the zone in use for good. If
    -- the item is there it stays where it is; its marker no longer protects it
    -- once the claim is gone.
    releaseClaim(job)
    if sourceZone then rewind(sourceZone) end
    visuals[actor] = nil
    return true, "floor_cargo_unaccounted"
end

local cancelOne=Floor.cancel
function Floor.cancel(actor,job)
    for _=1,20 do
        local okay,why=cancelOne(actor,job)
        if not okay or not job or not job.target or not job.target.floorStack then return okay,why end
    end
    return false,"floor_stack_return_pending"
end

function Floor.cancelActor(actor)
    local id = actor and U().idOf(actor)
    local base = SC.BaseLife and SC.BaseLife.active()
    for _, job in ipairs(base and base.jobs or {}) do
        if job.type == "sort_floor" and job.assignedId == id
            and type(job.target) == "table" and job.target.floorCargo then
            local okay, reason = Floor.cancel(actor, job)
            if not okay then return false, reason end
        end
    end
    return true
end

function Floor.zoneInUse(id)
    local base = SC.BaseLife and SC.BaseLife.active()
    for _, job in ipairs(base and base.jobs or {}) do
        if job.type == "sort_floor" and type(job.target) == "table"
            and job.target.floorCargo and not workerGone(job.assignedId)
            and (job.target.zoneId == id or job.target.trashZoneId == id) then
            return true
        end
    end
    return false
end

if not Custody.registered("floor-sort", "SCFloorSort") then
    Custody.claim {
        name = "floor-sort", owner = "SCFloorSort", marks = { "LF_FloorSortJob" },
        check = Checks.floorSortCargo, jobId = true,
        variants = { foreign = Checks.floorSortForeign },
    }
end

return Floor
