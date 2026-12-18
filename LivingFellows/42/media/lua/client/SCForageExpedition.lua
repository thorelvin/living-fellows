-- SPDX-License-Identifier: MIT
-- An expedition works the same saved forage spots as the player and camp forager.
local SC = LivingFellows
local Work = { RADIUS = 40, MAX_CARGO = 64, LAUNCH_DAYLIGHT_HOURS = 2 }
SC.ForageExpedition = Work

local FOCUS = { anything = true, medicinal = true, food = true, materials = true }
local MEDICINAL = { MedicinalPlants = true, WildHerbs = true }
local FOOD = { Berries = true, Fruits = true, Vegetables = true, Mushrooms = true,
    Animals = true, Insects = true, Crops = true, JunkFood = true, DeadAnimals = true, Herbs = true }
local MATERIALS = { Firewood = true, Stones = true, ForestRarities = true, CraftingMaterials = true,
    Bones = true, Fibers = true, Materials = true, Seeds = true }
local SPOT_BUDGET, TOP_UP_BEAT_MS = 2000, 1000
local GROUND_OFFSETS = { { 0, 0 }, { 16, 0 }, { -16, 0 }, { 0, 16 }, { 0, -16 },
    { 20, 20 }, { 20, -20 }, { -20, 20 }, { -20, -20 },
    { 32, 0 }, { -32, 0 }, { 0, 32 }, { 0, -32 } }
local scans = setmetatable({}, { __mode = "k" })
local visits = setmetatable({}, { __mode = "k" })

local function U() return SC.GameplayUtil end

function Work.focus(value)
    if value == nil then return "anything" end
    return FOCUS[value] and value or nil
end

function Work.matchesFocus(focus, category, itemType)
    if focus == "anything" then return type(category) == "string" end
    if focus == "medicinal" then return MEDICINAL[category] == true end
    if focus == "food" then return FOOD[category] == true end
    -- Native stock files classify the twine fiber as WildPlants alongside
    -- unrelated crops and herbs. Admit that exact crafting input.
    return focus == "materials" and (MATERIALS[category] == true
        or category == "WildPlants" and itemType == "Base.Dogbane")
end

function Work.copy(value)
    if type(value) ~= "table" then return nil end
    local site = SC.ExpeditionForests and SC.ExpeditionForests.copySite(value.site, true)
    local focus = Work.focus(value.focus)
    local discarded = value.discarded or 0
    if not site or not focus or type(discarded) ~= "number" or discarded < 0
        or discarded > 100000 or discarded ~= math.floor(discarded) then return nil end
    return { site = site, focus = focus, discarded = discarded }
end

function Work.inRange(center, at)
    return center and at and at.z == 0 and center.z == 0
        and (at.x - center.x)^2 + (at.y - center.y)^2 <= Work.RADIUS^2
end

local function centerFor(scout)
    local car = scout.vehicle
    return car and car.state ~= "abandoned" and (car.sitePoint or car.siteStop) or scout.forage.site.anchor
end

function Work.weatherReason(actor)
    local _, reason = SC.ForagerWork.fieldOpen(actor)
    if reason == "forager_needs_daylight" then return "forage_dark" end
    if reason == "forager_rain" then return "forage_heavy_rain" end
end

-- A trip has to reach the woods and still work there in daylight. A walk of
-- up to a kilometre takes most of a game hour, so late starts are refused.
function Work.launchReason(actor)
    local _, reason = SC.ForagerWork.fieldOpen(actor)
    if reason == "forager_needs_daylight" then return "forage_launch_dark" end
    if reason == "forager_rain" then return "forage_launch_rain" end
    local hour = SC.ForagerWork.gameHour and SC.ForagerWork.gameHour()
    if hour and hour % 24 >= SC.ForagerWork.DAY_END - Work.LAUNCH_DAYLIGHT_HOURS then
        return "forage_launch_late"
    end
end

local function stateFor(actor, scout)
    local state = visits[actor]
    if not state or state.trip ~= scout.forage then
        state = { trip = scout.forage }
        visits[actor] = state
    end
    return state
end

local function groundFor(scout, center)
    local survey = scans[scout]
    if not survey then
        survey = { index = 0, zones = {}, seen = {} }
        scans[scout] = survey
    end
    -- Query only the pocket near the park/drop point and the chosen forest
    -- anchor. Calling the stock API creates saved zones as player search does.
    for _ = 1, 4 do
        local offset = GROUND_OFFSETS[survey.index]
        if survey.index > 0 and not offset then return survey.zones end
        local at = offset and { x = math.floor(center.x + offset[1]),
            y = math.floor(center.y + offset[2]), z = 0 } or scout.forage.site.anchor
        survey.index = survey.index + 1
        if Work.inRange(center, at) and U().gridSquare(at.x, at.y, 0) then
            local zone = SC.Forage.zoneAt(at.x, at.y)
            if zone and SC.ExpeditionForests.forageType(zone.name) and not survey.seen[zone.id] then
                survey.seen[zone.id] = true
                survey.zones[#survey.zones + 1] = zone
            end
        end
    end
end

local function clearVisit(actor, state, failed)
    if state.spot then
        if failed then SC.Forage.markFailed(state.spot.id, U().nowMs()) end
        SC.Forage.release(state.spot.id, U().idOf(actor))
    end
    state.spot, state.zone, state.jobId = nil, nil, nil
end

function Work.stop(scout, actor, reason)
    local state = visits[actor]
    if not state or state.trip ~= scout.forage then return true end
    if state.jobId then
        local status = SC.NativeActions.workActionStatus(actor, state.jobId)
        if status == "active" or status == "completed" or status == "failed" then
            local stopped, detail = SC.NativeActions.cancelWork(actor, reason)
            if stopped ~= true then return false, detail end
        end
    end
    local nav = SC.Navigation and SC.Navigation.peek and SC.Navigation.peek(actor)
    if nav and nav.goalAction == "approach_forage_expedition" then
        SC.Navigation.cancel(actor, reason)
    end
    clearVisit(actor, state)
    visits[actor] = nil
    return true
end

function Work.completion(scout, roster)
    local workers, full, exhausted = 0, 0, 0
    for _, member in ipairs(roster) do
        if member.actor then
            workers = workers + 1
            local state = visits[member.actor]
            if state and state.trip == scout.forage then
                if state.full or state.outOfRoom then full = full + 1 end
                if state.exhausted then exhausted = exhausted + 1 end
            end
        end
    end
    if workers > 0 and full == workers then return "forage_team_full" end
    if workers > 0 and full + exhausted >= workers then return "forage_site_empty" end
end

local function spotSquare(spot)
    local tile = U().gridSquare(spot.x, spot.y, 0)
    return tile and (U().call(tile, "isOutside")) == true and tile or nil
end

local function choose(actor, scout, state, center, now)
    local zones = groundFor(scout, center)
    if not zones then return "forage_surveying" end
    local x, y = U().position(actor)
    if not x then return "forage_surveying" end
    local focus, best, bestZone, bestDistance = scout.forage.focus
    local budget, survey = SPOT_BUDGET, scans[scout]
    local firstZone = state.nextZone or 1
    for offset = 0, #zones - 1 do
        local index = (firstZone + offset - 1) % #zones + 1
        local zone = zones[index]
        if SC.Forage.stock(zone) > 0 then
            if now >= (survey.nextTopUp or 0) and SC.Forage.topUp(zone, now) then
                survey.nextTopUp = now + TOP_UP_BEAT_MS
            end
            local spot, distance, examined = SC.Forage.nearest(actor, zone, { x = x, y = y }, function(candidate)
                return (not state.refused or not state.refused[candidate.id])
                    and Work.matchesFocus(focus, candidate.catName, candidate.itemType)
                    and Work.inRange(center, { x = candidate.x, y = candidate.y, z = 0 })
                    and spotSquare(candidate) ~= nil
            end, now, budget)
            if spot and (not bestDistance or distance < bestDistance) then
                best, bestZone, bestDistance = spot, zone, distance
            end
            budget = budget - (examined or 0)
            if budget <= 0 then state.nextZone = index % #zones + 1; break end
        end
    end
    if not best then
        state.emptySince = state.emptySince or now
        -- A friend could be using the only remaining spot. Allow that action
        -- (or a newly loaded square) to settle before calling the site empty.
        if now - state.emptySince >= 8000 then
            -- Spots refused for lack of room still hold stock: this member
            -- is out of carrying room, not out of forage.
            state.outOfRoom = (state.refusedCount or 0) > 0
            state.exhausted = not state.outOfRoom
        end
        return "forage_no_matching_spots"
    end
    if not SC.Forage.claim(best.id, U().idOf(actor), now) then return "forage_spot_claimed" end
    state.emptySince, state.exhausted, state.outOfRoom = nil, nil, nil
    state.spot, state.zone, state.startedAt = best, bestZone, now
    return "forage_spot_selected"
end

local function prepareCargo(actor, scout, items)
    if #items + #scout.search.acquisitions > Work.MAX_CARGO then return false, "forage_cargo_limit" end
    if #items == 0 then return true end
    local weight, physicalLimit = SC.Logistics.physicalLoadLimit(actor)
    local inventory = U().inventory(actor)
    local naturalLimit = tonumber((U().call(inventory, "getEffectiveCapacity", actor)))
    local naturalLoad = tonumber((U().call(inventory, "getCapacityWeight")))
    if not weight or not physicalLimit or not naturalLimit or not naturalLoad then
        return false, "forage_carry_capacity_unknown"
    end
    local load = 0
    for _, item in ipairs(items) do
        load = load + (tonumber(U().itemWeight(item)) or 0)
        if not U().itemStableId(item, true) then return false, "forage_item_identity_unavailable" end
    end
    if weight + load > physicalLimit or naturalLoad + load > naturalLimit then
        return false, "forage_bag_full"
    end
    return true
end

function Work.update(actor, scout, tripId, player, active, record)
    local state = stateFor(actor, scout)
    local now = U().nowMs()
    if state.jobId then
        local status, reason = SC.NativeActions.workActionStatus(actor, state.jobId)
        if status == "active" then return true, "forage_picking" end
        if status == "different" then return true, "forage_worker_busy" end
        if status == "completed" or status == "failed" then
            local done, why = SC.NativeActions.finishWork(actor)
            if done ~= true then return true, why end
        end
        if status == "completed" then
            SC.ForagerWork.speakFind(actor, player, state.report)
        end
        state.report = nil
        if state.refusedCurrent then
            state.refused = state.refused or {}
            if not state.refused[state.spot.id] then state.refusedCount = (state.refusedCount or 0) + 1 end
            state.refused[state.spot.id], state.refusedCurrent = true, nil
        end
        clearVisit(actor, state, status == "failed" and reason ~= "forage_bag_full"
            and reason ~= "forage_player_pickup_pending" and reason ~= "forage_cargo_limit")
        state.nextPlan = now + 1500
        return true, reason or "forage_picked"
    end
    local open, why = SC.ForagerWork.fieldOpen(actor)
    if not open then return true, why end
    if state.full or SC.Logistics.expeditionLoadFull(actor) then
        state.full = true
        return true, "forage_bag_full"
    end
    local center = centerFor(scout)
    local spot = state.spot
    if not spot then
        if now < (state.nextPlan or 0) then return true, "forage_waiting" end
        state.nextPlan = now + 2000
        return true, choose(actor, scout, state, center, now)
    end
    local tile = spotSquare(spot)
    if not tile or now - state.startedAt >= 90000
        or not SC.Forage.spotPresent(state.zone, spot)
        or not SC.Forage.claim(spot.id, U().idOf(actor), now) then
        clearVisit(actor, state, not tile or now - state.startedAt >= 90000)
        return true, "forage_spot_unavailable"
    end
    if not SC.ForagerWork.besideSpot(actor, tile) then
        local stands = {}
        for _, square in ipairs(SC.ForagerWork.standSquares(tile)) do
            local x, y, z = U().position(square)
            if x and Work.inRange(center, { x = x, y = y, z = z }) then stands[#stands + 1] = square end
        end
        local moving, reason = false
        if #stands > 0 then
            moving, reason = SC.Navigation.requestAny(actor, stands, "walk", {
                action = "approach_forage_expedition", arrivalDistance = 0.45,
            })
        end
        if moving ~= true then clearVisit(actor, state, true) end
        return true, reason or "forage_approaching"
    end
    local jobId = "forage:" .. tripId
    local zone = state.zone
    local started, detail = SC.NativeActions.startForaging(actor, {
        jobId = jobId, square = tile,
        validate = function()
            return active(actor) == scout and SC.Forage.spotPresent(zone, spot)
                and SC.ForagerWork.besideSpot(actor, tile) and SC.ForagerWork.fieldOpen(actor) == true
        end,
        effect = function()
            local walked = state.lastPick and U().distance(state.lastPick, { x = spot.x, y = spot.y, z = 0 }) or 1
            local report, failure = SC.Forage.take(actor, zone, spot, nil, walked, function(items)
                return prepareCargo(actor, scout, items)
            end)
            if not report then
                if failure == "forage_bag_full" or failure == "forage_cargo_limit" then state.refusedCurrent = true end
                return false, failure
            end
            state.report, state.lastPick = report, { x = spot.x, y = spot.y, z = 0 }
            record(actor, report, state.lastPick)
            return true
        end,
    })
    if started then state.jobId = jobId
    else clearVisit(actor, state, detail ~= "forage_player_pickup_pending") end
    return true, detail or "forage_picking"
end

-- Work in native actor inventory. During return boarding, a brief tranche
-- of verified transfers loads an accessible trunk. Locked, full or
-- unreachable trunks leave every find with its carrier.
function Work.loadCar(actor, scout, vehicle)
    local state = stateFor(actor, scout)
    if state.cargoLoaded then return false end
    local now = U().nowMs()
    if not state.cargoStarted then
        state.cargoStarted, state.cargo = now, {}
        local wanted, wantedCount = {}, 0
        local id = U().idOf(actor)
        for _, row in ipairs(scout.search.acquisitions) do
            if row.memberId == id then wanted[row.id] = true; wantedCount = wantedCount + 1 end
        end
        if wantedCount > 0 then
            SC.PersonalItems.walkActorInventory(actor, function(item)
                if wanted[U().itemStableId(item, false)] then state.cargo[#state.cargo + 1] = item end
            end, { budget = 256 })
        end
    end
    local item = state.cargo[#state.cargo]
    if not item or now - state.cargoStarted > 25000 or not SC.VehicleUnload then
        state.cargoLoaded = true
        return false
    end
    local working, reason = SC.VehicleUnload.stashExact(actor, vehicle, item)
    if reason == "car_item_stowed" then
        U().diagnostic("expedition-forage", actor, "action=stowed item=" .. U().itemStableId(item, false))
        table.remove(state.cargo)
    elseif not working then
        state.cargoLoaded = true
        return false
    end
    return true, reason
end

function Work.prepareLaunchPlan(plan, context)
    local forage = Work.copy(plan.forage)
    if not forage or not SC.Forage or not SC.Forage.available() then return false, "forage_unavailable" end
    local launch = Work.launchReason(context.leader)
    if launch then return false, launch end
    local focus = Work.focus(plan.request.focus)
    if focus ~= forage.focus or plan.site or plan.mapTarget or SC.ExpeditionKinds.trapLineOf(plan)
        or not context.validPoint(plan.destination) or not U().sameSquare(plan.destination, forage.site.anchor)
        or not SC.ExpeditionForests.forageOutsideCamp(context.homeBase, plan.destination.x, plan.destination.y) then
        return false, "invalid_forage_plan"
    end
    plan.request = { category = "forage", quantity = Work.MAX_CARGO, focus = focus }
    plan.forage = forage
    return true
end

return Work
