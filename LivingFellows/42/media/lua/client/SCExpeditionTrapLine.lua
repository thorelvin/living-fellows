-- SPDX-License-Identifier: MIT
-- Trap line plans, field work and exact return receipts.
LivingFellows = LivingFellows or {}

local SC = LivingFellows
local TrapLine = {}
SC.ExpeditionTrapLine = TrapLine

function TrapLine.copy(value, validPoint, copyPoint)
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

function TrapLine.siteTravelReturn(active, itinerary, reason, context, nextStep)
    local line = itinerary.trapLine
    local car = itinerary.vehicle
    if not line or not car or car.state == "abandoned" then
        return nextStep(active, itinerary, reason, context)
    end
    if car.leg == "home" or car.state == "home_wait" then
        line.pendingReturn = nil
        return true, "returning"
    end
    return SC.ExpeditionCar.requestReturn(active, SC.GameplayUtil.nowMs(), reason)
end

function TrapLine.siteWorkReturn(active, itinerary, reason, context, nextStep)
    local line = itinerary.trapLine
    if line and line.phase ~= "delivered" then
        local stopped, stopReason = SC.Expedition._stopTrapLineWork(active, "trap_line_returning")
        if stopped ~= true then
            line.pendingReturn = reason
            return false, stopReason or "trap_line_action_settling"
        end
        line.pendingReturn, line.phase = nil, "returning"
    end
    return nextStep(active, itinerary, reason, context)
end

function TrapLine.siteStarted(scout)
    local line = scout.trapLine
    if line then line.phase = "working" end
end

function TrapLine.stopWork(active, reason)
    local leader = active and active.leader
    if not active or not active.scout or not active.scout.trapLine
        or not leader or not leader.actor then return true end
    if not SC.TrapLineWork then return false, "trap_line_unavailable" end
    return SC.TrapLineWork.cancel(leader.actor, reason)
end

function TrapLine.candidates(leaderId, refresh, alive)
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

function TrapLine.resolve(records, mode, targetId, alive, candidates)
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
        local choices, reason = candidates(leader.id)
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

function TrapLine.stopFits(anchor, stop, validPoint, validWorldCoordinate)
    return validPoint(anchor) and type(stop) == "table" and stop.z == 0
        and validWorldCoordinate(stop.x) and validWorldCoordinate(stop.y)
        and (stop.x - anchor.x)^2 + (stop.y - anchor.y)^2 <= 64^2
end

function TrapLine.validatePlan(plan, context)
    local line, travel = plan.trapLine, context.travelMode
    return TrapLine.copy(line, context.validPoint, context.copyPoint) ~= nil
        and line.phase == "preparing" and type(plan.request) == "table" and plan.request.quantity == 4
        and (travel == "straight" or travel == "drive") and context.returnCamp
        and not plan.site and not plan.mapTarget
        and SC.TrapLineWork and SC.ExpeditionForests
        and SC.ExpeditionForests.trapLineOutsideCamp(context.homeBase, line.anchor.x, line.anchor.y)
        and context.validPoint(plan.destination) and plan.destination.x == line.anchor.x
        and plan.destination.y == line.anchor.y and plan.destination.z == 0 or false
end

function TrapLine.start(records, mode, targetId, options,
    departureCamp, resolve, pruneCompletedDeliveries, pendingDeliveries, startExpedition)
    local camp, startReason = departureCamp()
    if not camp then return false, startReason end
    local line, reason = resolve(records, mode, targetId)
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
    return startExpedition(records, { kind = "search", travelMode = travelMode, radius = 8,
        destination = line.anchor, request = { category = "trap_line", quantity = 4 }, trapLine = line,
        parkingZoneId = options.parkingZoneId, vehicleSqlId = options.vehicleSqlId,
        turnHomeAfterHours = options.turnHomeAfterHours or 4,
        doctrine = options.doctrine or "stealth", restockBaseDuty = options.restockBaseDuty == true })
end

function TrapLine.preview(records, mode, targetId, options,
    resolve, distanceToPoint, stopFits, copyPoint)
    local line, reason, site = resolve(records, mode, targetId)
    if not line then return nil, reason end
    options = type(options) == "table" and options or {}
    if options.travelMode ~= "drive" then
        return { mode = "straight", distance = math.ceil(distanceToPoint(records[1].actor, line.anchor)), site = site }
    end
    if not SC.ExpeditionCar then return nil, "driving_unavailable" end
    local carPlan, failure = SC.ExpeditionCar.preflight(records, options.parkingZoneId, options.vehicleSqlId, line.anchor)
    if not carPlan then return nil, failure end
    if not stopFits(line.anchor, carPlan.exit) then return nil, "trap_line_too_far_from_road" end
    local streets, seen = {}, {}
    for _, point in ipairs(carPlan.route and carPlan.route.points or {}) do
        if type(point.street) == "string" and point.street ~= "" and not seen[point.street] then
            seen[point.street], streets[#streets + 1] = true, point.street
        end
    end
    return { mode = "road", distance = math.floor((carPlan.route and carPlan.route.roadLength or 0) + 0.5),
        streets = streets, carSqlId = carPlan.sqlId, carName = SC.ExpeditionCar.displayName(carPlan.vehicle),
        fuel = string.format("%.1f", carPlan.fuel or 0), fuelRequired = string.format("%.1f", carPlan.fuelRequired or 0),
        offRoadStart = math.floor((carPlan.access or 0) + 0.5),
        offRoadEnd = math.ceil(math.sqrt((carPlan.exit.x - line.anchor.x)^2 + (carPlan.exit.y - line.anchor.y)^2)),
        workStop = copyPoint(carPlan.exit), site = site, provisional = true }
end

function TrapLine.cancelDelivery(actor, reason, pendingDeliveries)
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

function TrapLine.markerLive(lineId, active, pendingDeliveries)
    if type(lineId) ~= "string" or lineId == "" then return false end
    local persistence = SC.Persistence
    if persistence and persistence.restoreStatus and persistence.restoreStatus() ~= true then return true end
    local line = active and active.scout and active.scout.trapLine
    if line and line.id == lineId and line.phase ~= "delivered" then return true end
    for _, delivery in ipairs(pendingDeliveries) do
        if delivery.kind == "trap_line" and delivery.trapLine.id == lineId
            and delivery.trapLine.phase ~= "delivered" then return true end
    end
    return false
end

function TrapLine.requestFor(actor, active, alive, supportActiveFor, scoutFollowersNearLeader)
    local scout = active and active.scout
    local line = scout and scout.trapLine
    if not line or not active.leader or active.leader.actor ~= actor or not alive(active.leader)
        or active.restoring or active.terminal or active.suspended or active.technicalIssue
        or scout.pause or line.pendingReturn or not SC.TrapLineWork
        or scout.workSafetyHold and scout.workSafetyHold.blocked then return nil end
    if line.phase == "preparing" and (scout.phase == "outbound" or scout.phase == "walking_to_car") then
        if not scout.departurePreparation or not scout.departurePreparation.returnReason then return line end
    elseif line.phase == "working" and scout.phase == "searching" then
        if not supportActiveFor(actor) and scoutFollowersNearLeader() then return line end
    end
end

function TrapLine.update(actor, player, runtime, active, requestFor,
    syncDeparturePreparation, scoutWorldHour, announceDeparture, startReturnFromSite)
    local line = requestFor(actor)
    if not line then return false, "trap_line_work_inactive" end
    local work, scout = SC.TrapLineWork, active.scout
    local handled, reason, completed
    if line.phase == "preparing" then
        handled, reason, completed = work.prepare(actor, line, active)
        if completed == true then
            line.phase = "outbound"
            syncDeparturePreparation(active)
            if not scout.departurePreparation then
                local worldHour = scoutWorldHour()
                if worldHour and scout.departureHour and scout.turnHomeAtHour then
                    scout.turnHomeAtHour = worldHour + scout.turnHomeAtHour - scout.departureHour
                end
                scout.departureHour, scout.travelBudget = worldHour or scout.departureHour, nil
                scout.trail = { { x = math.floor(actor:getX()), y = math.floor(actor:getY()),
                    z = math.floor(actor:getZ()) } }
                announceDeparture(active)
            end
        end
    elseif line.phase == "working" then
        handled, reason, completed = work.update(actor, line, active, player, runtime)
        if completed == true then
            startReturnFromSite(scout, reason or "trap_line_work_finished")
        end
    end
    active.trapLineStatus = reason
    return true, reason or (handled and "trap_line_working" or "trap_line_waiting")
end

function TrapLine.reconcileCamp(active, scout, now, plannedReturnCamp, sameReturnCamp,
    travelBudgetPhase, startReturnFromSite, validPoint, copyPoint)
    local camp, line = active.returnCamp, scout.trapLine
    if not camp or not line then return false end
    local persistence = SC.Persistence
    if persistence and persistence.restoreStatus and persistence.restoreStatus() ~= true then return false end
    if now < (scout.nextTrapCampCheckAt or 0) then return scout.trapCampChanging == true end
    scout.nextTrapCampCheckAt = now + 1000
    local current = plannedReturnCamp()
    scout.trapCampChanging = nil
    if sameReturnCamp(current, camp) then return false end

    local base = SC.BaseLife.active()
    if not current and base and base.id == active.homeBaseId then return false end
    scout.trapCampChanging = true
    local point
    if current and current.id == active.homeBaseId then
        point = { x = current.core.x, y = current.core.y, z = scout.returnPoint.z }
        if travelBudgetPhase(scout) == "outbound" and not line.pendingReturn
            and SC.ExpeditionForests.trapLineOutsideCamp(base, line.anchor.x, line.anchor.y) then
            active.returnCamp, scout.returnCamp, scout.returnPoint = current, current, point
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
        active.returnCamp = nil
        ready = SC.ExpeditionCar.releaseTrapLineCarForReunion(active)
        if not ready then active.returnCamp = camp end
    else
        ready = startReturnFromSite(scout, line.pendingReturn or scout.search.endReason or "trap_line_camp_changed")
    end
    if not ready then return true end
    active.returnCamp, scout.returnCamp, scout.returnPoint = current, current, point
    if current and scout.vehicle then scout.vehicle.home = copyPoint(point) end
    active.returnHandoff, active.campRally = nil, nil
    scout.returnRetryAt, scout.travelBudget, scout.trapCampChanging = nil, nil, nil
    scout.legs = 0
    if not current then active.trapLineStatus = "trap_line_camp_changed" end
    return true
end

function TrapLine.missingDebrief(value)
    local kinds = SC.ExpeditionKinds
    return kinds.fromPlan(value) == kinds.byId("trap_line") and value.trapLine == nil
end

return TrapLine
