-- SPDX-License-Identifier: MIT
-- Run the production footprint cursor and itinerary clock together. The
-- fixture models a normal-speed day; no synchronous full-building scan.
local SC = LivingFellows
local E, Encounter = SC.Expedition, SC.Encounter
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
SC.Config._setForTests("performanceScavengeSquaresPerFrame", 28)
SC.Config._setForTests("scavengeSquareBudget", 100)
SC.Config._setForTests("expeditionDestinationRadius", 256)
SC.GameplayUtil = {
    call = call, nowMs = function() return clock end, position = position,
    config = SC.Config.get,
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
local function begin(dayLength, small, withShelf, returnHours, fillPacks)
    if E.current() then assert(E.prepareReset() and E.reset()) end
    Encounter.reset()
    cells, elapsed, contentReads = {}, 0, 0
    clock, minutesPerDay = clock + 10000, dayLength
    bounds = small and { 100, 100, 102, 102 } or { 100, 100, 180, 180 }
    actor.square, player.square = square(90, 100, 0), square(80, 80, 0)
    runtime.snapshot = { immediateCount = 0, pressure = 0 }
    local siteId = bounds[1] .. ":" .. bounds[2] .. ":" .. bounds[3] .. ":" .. bounds[4]
    local started, mission = E.start({ { id = actor.id, actor = actor } }, {
        kind = "search", destination = { x = 100, y = 100, z = 0 },
        request = { category = "useful", quantity = 1, fillPacks = fillPacks }, turnHomeAfterHours = returnHours or 4,
        site = { id = siteId, label = "Test store", knowledge = "player_seen_interior" } })
    assert(started, "real search controller starts: " .. tostring(mission))
    actor.square = square(100, 100, 0)
    mission.scout.phase, mission.scout.siteApproachConfirmed = "entering_site", true
    E.pulse()
    assert(mission.scout.phase == "searching", "physical arrival starts real search timer")
    commands = { recruited = true, order = "stay", scavenge = true,
        scavengeMissionId = mission.radioSession, scavengeRequestedCategory = "useful",
        scavengeSite = { x = 100, y = 100, z = 0, buildingId = siteId } }
    if withShelf then
        local owner = { square = square(100, 150, 0) }
        local container = { parent = owner }
        owner.getContainer = function() return container end
        container.getParent = function() return owner end
        -- Native containers return the same item objects on every read.
        local shelfItems = { { type = "Base.CannedFood", category = "food", score = 320 } }
        container.getItems = function() contentReads = contentReads + 1
            return shelfItems end
        owner.square.objects[1] = owner
    end
    return mission
end
local function beat()
    elapsed, clock, probes = elapsed + 1, clock + 1000, 0
    E.pulse()
    if E.testSearchFor(actor) then Encounter.tryScavenge(actor, nil, runtime) end
    assert(probes <= 28, "actual search never exceeds a frame's discovery budget")
end
for _, dayLength in ipairs({ 60, 120 }) do
    local mission = begin(dayLength, false, true)
    local deadline = mission.scout.search.deadlineHour
    for _ = 1, 150 do
        beat()
        if Encounter.peek(actor) and Encounter.peek(actor).task then break end
    end
    local state = Encounter.peek(actor)
    assert(elapsed >= 144 and state and state.task and mission.scout.phase == "searching",
        "late shelf at cursor 4051 is discovered before actual " .. dayLength .. "-minute-day deadline")
    assert(contentReads == 0 and mission.scout.search.deadlineHour == deadline,
        "one initial allowance neither reads remote contents nor extends itself on every pulse")
    actor.square = state.task.owner.square
    beat()
    beat()
    assert(contentReads > 0 and state.task.item and state.task.item.type == "Base.CannedFood",
        "physical arrival opens the late shelf while real controller still permits looting")
end
do
    local mission = begin(60, true, false)
    assert(mission.scout.search.deadlineHour <= 100.77, "small empty stores retain a short finite search")
    for _ = 1, 120 do beat() if mission.scout.phase ~= "searching" then break end end
    assert(mission.scout.phase ~= "searching" and mission.scout.search.endReason == "search_deadline",
        "empty stores eventually return instead of perpetually extending discovery")
    mission = begin(60, false, true, 0.25)
    for _ = 1, 40 do beat() if mission.scout.phase ~= "searching" then break end end
    assert(mission.scout.phase ~= "searching" and mission.scout.search.endReason == "return_time_reached",
        "overall player return deadline preempts the discovery allowance")
    mission = begin(60, false, true)
    runtime.snapshot.immediateCount, runtime.snapshot.pressure = 1, 10
    beat()
    assert(not Encounter.peek(actor) or not Encounter.peek(actor).task,
        "an immediate threat still prevents ordinary container search")
    assert(E.prepareReset() and E.reset() and not E.current(), "cancellation releases the mission during discovery")
end
do
    local mission = begin(60, true, false, 4, true)
    local search = mission.scout.search
    local function pick(category, id)
        return E.noteVerifiedSearchLoot(actor, { verified = true, missionId = mission.radioSession,
            requestedCategory = category, stableId = id, type = "Base.CannedFood",
            sourceX = 100, sourceY = 100, sourceZ = 0 })
    end
    assert(not pick("pack_useful", "early"), "packing cannot consume room before the request is met")
    assert(pick("useful", "requested"), "settle the requested item first")
    E.pulse()
    assert(mission.scout.phase == "searching", "fill packs keeps a satisfied search at the site")
    local eligible, _, category = E.searchOrderFor(actor)
    assert(eligible and category == "pack_useful", "the next normal order is to look for useful extras")
    assert(E.searchLootRemaining(actor, mission.radioSession, "useful") == 0,
        "a queued requested batch stops at the phase boundary")
    assert(pick(category, "extra") and not pick(category, "extra"), "extra cargo settles once")
    for index = 3, 18 do assert(pick(category, "extra-" .. index)) end
    SC.ForceEntry = { copyTrip = function() return nil end }
    SC.ViewSession.adopt = function() return true end
    local saved = assert(E.export())
    assert(saved.scout.search.request.fillPacks and #saved.scout.search.acquisitions == 18,
        "active save includes the option and recorded excess cargo")
    assert(E.prepareReset() and E.reset() and E.restore(saved))
    mission = E.current()
    search = mission.scout.search
    assert(search.request.fillPacks and #search.acquisitions == 18,
        "cold reload restores packing and exact extra cargo")
    local delivery = assert(SC.ExpeditionIntegration.create(mission))
    local savedDelivery = SC.ExpeditionIntegration.copy(delivery)
    assert(savedDelivery and #savedDelivery.items == 18 and savedDelivery.items[1].id == "requested"
        and savedDelivery.items[2].id == "extra",
        "camp delivery preserves the request and the extras")
    SC.Logistics.expeditionPackFull = function() return true end
    for _ = 1, 4 do beat() if search.endReason then break end end
    assert(search.endReason == "capacity_full", "the safe carry limit turns the crew home")
    SC.Logistics.expeditionPackFull = nil

    -- An acknowledged Status and the last completed Search can both be in
    -- the same save. The ordinary sixteen-item limit is too small for either.
    local work = saved.scout.search
    local debrief = {kind="search", request=work.request, acquisitions=work.acquisitions,
        destination=saved.scout.destination, returnPoint=saved.scout.returnPoint,
        endReason="capacity_full", inventoryComplete=true, returnedIds={}, integration=savedDelivery}
    for i,row in ipairs(work.acquisitions) do debrief.returnedIds[i]=row.id end
    local idle = {schema=2, state="idle", slotSqlId=2, debrief=debrief}
    local function restore(value)
        assert(E.prepareReset() and E.reset())
        return E.restore(value)
    end
    assert(restore(idle), "completed Fill Packs trip reloads with all 18 items")
    local copy = assert(E.export()).debrief
    assert(#copy.acquisitions==18 and #copy.integration.items==18 and #copy.returnedIds==18)
    for i,row in ipairs(work.acquisitions) do
        assert(copy.acquisitions[i].id==row.id and copy.returnedIds[i]==row.id
            and copy.integration.items[i].id==row.id,"reloaded pickup identity changed")
    end
    saved.debrief=copy
    assert(restore(saved), "an earlier large debrief does not block a new trip")
    local current=E.current()
    current.lastProgressReport=SC.ExpeditionKinds.radioProgress(current,nil,{
        worldHour=function() return 100 end, speech=function(_,line) return line end})
    local reported=assert(E.export())
    assert(reported.progressReport.collected==18 and restore(reported),
        "acknowledged Fill Packs status survives a save with 18 items")
    assert(E.current().lastProgressReport.collected==18 and #E.lastDebrief().acquisitions==18)
    reported.progressReport.collected=19
    assert(not restore(reported),"an oversized radio count needs matching acquisitions")
    reported.progressReport.collected,reported.progressReport.supplyCategory=18,"test.food:removed"
    assert(not restore(reported),"named supply reports keep the original limit")
    debrief.integration=nil
    debrief.request.fillPacks=nil
    assert(not restore(idle),"ordinary Search keeps its original debrief limit")
    debrief.request.fillPacks=true
    local category=debrief.request.category
    debrief.request.category="test.food:removed"
    assert(not restore(idle),"historical add-on receipts cannot claim the Fill Packs limit")
    debrief.request.category=category
    for i=19,256 do
        debrief.acquisitions[i]={id="extra-"..i,itemType="Base.CannedFood",memberId=actor.id}
    end
    assert(restore(idle) and #E.lastDebrief().acquisitions==256,"maximum Fill Packs trip survives")
    debrief.acquisitions[257]={id="extra-257",itemType="Base.CannedFood",memberId=actor.id}
    assert(not restore(idle),"Fill Packs debrief still rejects receipt 257")
    assert(E.reset())

    mission = begin(60, true, false, 4, true)
    search = mission.scout.search
    assert(pick("useful", "requested"))
    for _ = 1, 120 do beat() if mission.scout.phase ~= "searching" then break end end
    assert(search.endReason == "search_deadline", "packing observes the original search deadline")

    mission = begin(60, true, false)
    assert(pick("useful", "requested"))
    beat()
    assert(mission.scout.search.endReason == "quantity_met", "the omitted option still turns home at the quota")
end

do
    local mission = begin(60, true, false)
    local audit, full, checks = SC.Logistics.audit, false, 0
    SC.Logistics.audit = function() error("Search capacity pulse must not enumerate inventory") end
    SC.Logistics.expeditionLoadFull = function(carrier)
        assert(carrier == actor, "Search reads the active leader's load")
        checks = checks + 1
        return full
    end
    beat()
    assert(checks == 1 and mission.scout.phase == "searching", "room for supplies keeps the mission searching")
    full = true
    beat()
    assert(checks == 2 and mission.scout.search.endReason == "capacity_full",
        "the lightweight load check triggers the existing capacity return")
    SC.Logistics.audit, SC.Logistics.expeditionLoadFull = audit, nil
end
do
    local mission=begin(60,false,false)
    mission.scout.phase="inbound"
    assert(E.stageRouteWaypoint(actor,112,100,0),"stage a real return waypoint")
    local waypoint=mission.routeWaypoint
    mission.scout.lastProgressAt,mission.scout.waypointStagedAt=clock-12000,clock-12000
    mission.scout.bestDistanceToWaypoint=distance(actor,waypoint)
    local priorDecision,priorStatus,priorStairs,priorRoute=SC.Decision,SC.Navigation.status,SC.StairTransition,SC.ExpeditionRoute
    local care={current="needs",lastHandledAt=clock}
    SC.Decision={peek=function() return care end}
    SC.StairTransition={target=function(_,_,target) return target end}
    SC.ExpeditionRoute={allowInteriorAccess=function() return true end}
    SC.Navigation.status=function() return {active=true,action="drink_source",phase="planning"} end
    E.pulse()
    assert(mission.routeWaypoint==waypoint and mission.scout.lastProgressAt==clock,
        "a fresh survival route keeps its frontier through expedition stall checks")
    clock=clock+9000
    E.pulse()
    assert(mission.routeWaypoint~=waypoint,
        "a stale survival decision cannot indefinitely suppress ordinary route recovery")
    SC.Decision,SC.Navigation.status,SC.StairTransition,SC.ExpeditionRoute=priorDecision,priorStatus,priorStairs,priorRoute
    assert(E.prepareReset() and E.reset(),"return-route test releases exact mission ownership")
end

do
    local camp = { id = "base:trapper-fixture", core = { x = 90, y = 100, z = 0 } }
    local area = { kind = "area", x1 = 75, y1 = 75, x2 = 110, y2 = 110, z = 0 }
    local destination = { x = 360, y = 100, z = 0 }
    local savedLine, calls, anchorLoaded, siteLoaded, storageFull = nil, {}, false, false, true
    local trapCancelSettles = true
    local activeCamp = camp
    actor.square, player.square = square(90, 100, 0), square(80, 80, 0)
    commands.commandSerial = 0
    SC.Logistics.prepareLoadout = function(who, requirements)
        assert(who == actor)
        calls.cargoReserve = requirements.cargo.weight
        return true, "loadout_ready", true, { cargoReady = true }
    end
    SC.BaseLife = { active = function() return activeCamp end,
        isInside = function(value)
            local x, y = position(value)
            local inside = x >= area.x1 and x <= area.x2 and y >= area.y1 and y <= area.y2
            return inside, inside and area or nil
        end,
        withinWorkReach = function() return true end,
        trapLine = function() return savedLine end,
    }
    local ordinaryGrid = SC.GameplayUtil.gridSquare
    SC.GameplayUtil.gridSquare = function(x, y, z)
        if y >= destination.y - 8 and y <= destination.y + 8 and x >= destination.x - 8
            and x <= destination.x + 8 then
            if anchorLoaded and x == destination.x and y == destination.y then return square(x, y, z) end
            if siteLoaded and x == 361 and y == 102 then return square(x, y, z) end
        else
            return ordinaryGrid(x, y, z)
        end
    end
    SC.ExpeditionForests = {
        preview = function() return { candidates = { { id = "forest-fixture", anchor = destination } } } end,
        trapLineOutsideCamp = function(_, x, y) return x == destination.x and y == destination.y end,
        reset = function() end,
    }
    SC.ForceEntry = { copyTrip = function() return nil end }
    SC.TrapLineWork = {
        prepare = function(who, line, mission)
            assert(who == actor and mission.scout.trapLine == line and line.phase == "preparing")
            calls.prepare = true
            return true, "trap_line_supplies_ready", true
        end,
        update = function(who, line)
            assert(who == actor and line.phase == "working")
            line.sites[1] = { x = 361, y = 102, z = 0, trapType = "Base.TrapSnare" }
            savedLine = E._copyTrapLine(line)
            calls.field = true
            return true, "trap_line_set", true
        end,
        deliver = function(who, line, context)
            assert(who == actor and line.phase == "returning" and line.processing.x == 91
                and context.homeBaseId == camp.id and context.scout.trapLine == line)
            calls.delivery = true
            if storageFull then return false, "trapper_storage_full_or_unavailable" end
            return true, "trap_line_delivery_complete", true
        end,
        reserved = function(item) return E.trapLineMarkerLive(item.lineId) end,
        deliveryDisposition = function(who)
            assert(who == actor)
            return calls.disposition or "pending"
        end,
        cancel = function(who)
            assert(who == actor)
            calls.cancel = true
            if not trapCancelSettles then return false, "trap_line_native_settling" end
            return true
        end,
    }
    local crew = { { id = actor.id, actor = actor } }
    local ready, mission = E.startTrapLine(crew, "set", "forest-fixture", {})
    assert(ready, tostring(mission))
    assert(E.trapLineRequestFor(actor) and E.updateTrapLine(actor, player) and calls.prepare)
    assert(mission.scout.trapLine.phase == "outbound" and not E.trapLineRequestFor(actor))
    assert(E.updateDeparturePreparation(actor, runtime) and calls.cargoReserve == 0,
        "an already packed setup still uses ordinary load limits without extra catch space")
    assert(E.trapLineMarkerLive(mission.scout.trapLine.id)
        and E.receiptPending({ lineId = mission.scout.trapLine.id }), "supply stock is protected before departure")
    actor.square, anchorLoaded, siteLoaded = square(destination.x, destination.y, 0), true, true
    E.pulse()
    assert(mission.scout.phase == "searching" and mission.scout.trapLine.phase == "working"
        and not E.testSearchFor(actor), "trap lines travel as expeditions without scouring forest containers")
    SC.Logistics.expeditionLoadFull = function() return true end
    E.pulse()
    assert(mission.scout.phase == "searching", "the loaded Setup team can spend its traps instead of returning full")
    SC.Logistics.expeditionLoadFull = nil
    assert(E.updateTrapLine(actor, player) and calls.field and calls.cancel)
    assert(mission.scout.phase == "inbound" and mission.scout.trapLine.phase == "returning")
    local status = E.describeForPlayer(player)
    assert(status.trapLineStatus.sites == 1 and not status.supplyProgress,
        "an observed trap line reports placed sites without generic scavenging counts")
    mission.scout.trapLine.processing = { x = 91, y = 101, z = 0 }
    local saved = assert(E.export())
    assert(saved.scout.trapLine.sites[1].trapType == "Base.TrapSnare", "exact native line persists in the itinerary")
    saved.progressReport = { kind = "trap_line", at = 100, phase = "working", mode = "set", sites = 1 }
    assert(E.prepareReset() and E.reset())
    actor.square, player.square = square(90, 100, 0), square(85, 100, 0)
    local restored, restoreReason = E.restore(saved)
    assert(restored, tostring(restoreReason))
    assert(E.current().scout.trapLine.processing.x == 91 and E.current().scout.trapLine.phase == "returning",
        "cold return retains the exact native line and a marked home processing point")
    status = E.describeForPlayer(player)
    assert(status.trapLineStatus.source == "radio" and status.trapLineStatus.sites == 1
        and not status.supplyProgress, "a hidden restored leader shows only the last acknowledged trap-site count")
    SC.ViewSession.adopt = function() return true end
    E.pulse()
    E.current().scout.phase = "awaiting_player"
    SC.Vehicle = { isNativeSeated = function() return false end }
    SC.Senses = { cached = function() return { valid = true, time = clock, threatCount = 0 } end }
    SC.Persistence = { refreshCampReturnCheckpoint = function() return true end }
    SCSplitScreenProbe.canReleaseJoinedLeaderAtCamp = function() return true end
    SCSplitScreenProbe.persistCampLeaderSlotForReuse = function() return 2 end
    SCSplitScreenProbe.releaseJoinedLeaderAtCamp = function() return true end
    SCSplitScreenProbe.flushGlobalModDataForWorldExit = function() return true end
    local finished, finishReason = E.finishAtPlayer(player, E.current().returnCamp,
        { companions = { [actor.id] = { position = actor.square } } })
    assert(finished and not E.current() and slot == nil, tostring(finishReason))
    assert(E.trapLineMarkerLive(savedLine.id) and not E.trapLineRequestFor(actor),
        "ordinary unloading can continue after the expedition releases its view")
    local handled, deliveryReason = E.updateIntegration(actor, player, runtime)
    assert(not handled and calls.delivery and deliveryReason == "trapper_storage_full_or_unavailable", tostring(deliveryReason))
    local report = assert(E.pendingDeliveryReports()[1]).summary
    assert(report.trapLinePending and report.trapLineReason == deliveryReason)
    local blocked, blockedReason = E.startTrapLine(crew, "check", nil, {})
    assert(not blocked and blockedReason == "trap_line_delivery_pending")
    local pending = assert(E.export())
    assert(pending.state == "idle" and pending.deliveries[1].trapLine.processing.y == 101)
    assert(E.prepareReset() and E.reset())
    restored, restoreReason = E.restore(pending)
    assert(restored, tostring(restoreReason))
    assert(E.trapLineMarkerLive(savedLine.id) and E.integrationFor(actor),
        "cold restore keeps the exact deferred obligation and its marked cargo")
    commands.commandSerial, commands.order = 1, "stay"
    calls.disposition = "unknown"
    assert(#E.export().deliveries == 1 and not E.integrationFor(actor)
        and E.trapLineMarkerLive(savedLine.id),
        "a newer player order pauses delivery without releasing unresolved physical cargo")
    local paused = E.export().deliveries[1]
    assert(paused.trapLineReason == "trap_line_new_player_order" and E.retryDelivery(paused.tripId)
        and E.integrationFor(actor), "manual retry explicitly resumes unloading after a newer order")
    storageFull = false
    assert(E.updateIntegration(actor, player, runtime) and not E.trapLineMarkerLive(savedLine.id))
    assert(E.restore(pending))
    calls.disposition = "empty"
    assert(#E.export().deliveries == 0 and not E.trapLineMarkerLive(savedLine.id),
        "conclusive manual recovery frees the next line visit")
    local accepted, reason = E.startTrapLine(crew, "check", nil, {})
    assert(not accepted and reason == "trap_line_area_loaded", "a still-loaded native line cannot start the next visit")
    siteLoaded = false
    accepted, mission = E.startTrapLine(crew, "check", nil, {})
    assert(accepted and anchorLoaded and mission.scout.trapLine.mode == "check"
        and #mission.scout.trapLine.sites == 1, "an unrelated loaded anchor cannot block an unloaded saved trap site")
    assert(E.updateTrapLine(actor, player) and E.updateDeparturePreparation(actor, runtime)
        and calls.cargoReserve == 1, "checking a line preserves the ordinary additional catch space")
    player.square = square(89, 100, 0)
    SC.GameplayUtil.canSee = function() return true end
    SC.GameplayUtil.directInteractionAccess = function() return true end
    trapCancelSettles = false
    assert(E.cancelNearby(player, actor, mission.radioSession))
    assert(mission.scout.trapLine.pendingReturn == "called_off_nearby"
        and not E.nearbyCancellation(player, actor), "a settling native action accepts recall once")
    assert(E.export().scout.trapLine.pendingReturn == "called_off_nearby")
    trapCancelSettles = true
    E.pulse()
    assert(mission.scout.phase == "inbound" and mission.scout.search.endReason == "called_off_nearby")
    assert(E.prepareReset() and E.reset())
    local oldDeliveries = {}
    for index = 1, 32 do
        oldDeliveries[index] = { version = 1, tripId = "ordinary-trip-" .. index,
            baseId = camp.id, requested = 1, restock = true, items = {}, members = {
                { id = actor.id, name = "Store worker", commandSerial = commands.commandSerial,
                    restockIndex = 1, dutyDone = false, shortages = {} },
            } }
    end
    assert(E.restore({ schema = 2, state = "idle", slotSqlId = 2, deliveries = oldDeliveries }))
    assert(E.homeDeliveryAvailable(), "ordinary queue slots could still be reused by an unmarked return")
    accepted, reason = E.startTrapLine(crew, "check", nil, {})
    assert(not accepted and reason == "return_delivery_queue_full",
        "a marked camp trap trip must have an actual free return slot before dispatch")
    assert(E.prepareReset() and E.reset())

    accepted, mission = E.startTrapLine(crew, "check", nil, {})
    assert(accepted, tostring(mission))
    camp.core = { x = 91, y = 100, z = 0 }
    E.pulse()
    assert(mission.returnCamp.core.x == 91 and mission.scout.phase == "outbound",
        "a valid adjustment to the same camp updates the safe marked return")
    activeCamp = nil
    clock = clock + 1100
    E.pulse()
    assert(not mission.returnCamp and mission.scout.phase == "inbound"
        and mission.scout.returnPoint.x == player.square.x and mission.homeBaseId == camp.id
        and mission.scout.search.endReason == "trap_line_camp_changed",
        "abandoning camp routes the prepping team back to the physical player")
    local lostCamp = assert(E.export())
    assert(E.prepareReset() and E.reset())
    activeCamp = { id = "replacement-camp", core = camp.core }
    SCSplitScreenProbe.canReleaseJoinedLeader = function() return true end
    SCSplitScreenProbe.persistJoinedLeaderSlotForReuse = function() return 2 end
    SCSplitScreenProbe.releaseJoinedLeader = function() return true end
    restored, restoreReason = E.restore(lostCamp)
    assert(restored, tostring(restoreReason))
    assert(not E.current().returnCamp, "cold restore does not assign the old trip to a replacement camp")
    SC.StairTransition = { target = function(_, _, target) return target end }
    SC.ExpeditionRoute = { allowInteriorAccess = function() return true end }
    E.pulse()
    E.pulse()
    assert(not E.current() and E.lastDebrief().integration.baseId == camp.id
        and not E.integrationFor(actor), "physical reunion completes without transferring ownership to the replacement camp")
    local returned = E.export()
    assert(#returned.deliveries == 0 and E.lastDebrief().integration.trapLineReason == "camp_changed")
    assert(E.prepareReset() and E.reset())

    local car, roadStop = SC.ExpeditionCar, { x = 333, y = 100, z = 0 }
    local vehicle = { getSqlId = function() return 44 end }
    SC.Registry.idOf = SC.GameplayUtil.idOf
    SC.Vehicle.boardingSquares = function() return { square(90, 100, 0) } end
    SC.Vehicle.prepareDriverKeyReset = function() return true end
    SC.Driving = { release = function() return true end }
    car.preflight = function(records, zoneId, sqlId, goal)
        assert(records == crew and zoneId == "home-bay" and sqlId == 44 and goal.x == destination.x)
        return { zone = { id = zoneId, x1 = 88, y1 = 98, x2 = 94, y2 = 106, z = 0 }, sqlId = sqlId,
            vehicle = vehicle, script = "Base.CarNormal", departure = { x = 91, y = 99, z = 0 },
            seats = { [actor.id] = 0 }, heading = 1, fuel = 20, fuelRequired = 8, access = 2,
            entry = { x = 94, y = 99, z = 0 }, exit = roadStop,
            route = { roadLength = 254, points = { { street = "Forest Road" } } } }
    end
    car.displayName = function(exact) assert(exact == vehicle) return "CarNormal" end
    activeCamp, savedLine, anchorLoaded, siteLoaded = camp, nil, false, false
    local drive = { travelMode = "drive", parkingZoneId = "home-bay", vehicleSqlId = 44 }
    local tripPreview = E.previewTrapLine(crew, "set", "forest-fixture", drive)
    assert(tripPreview.carSqlId == 44 and tripPreview.workStop.x == 333 and tripPreview.offRoadEnd == 27,
        "driven setup shows the actual road stop and keeps the forest anchor separate")
    roadStop = { x = 290, y = 100, z = 0 }
    assert(select(2, E.previewTrapLine(crew, "set", "forest-fixture", drive)) == "trap_line_too_far_from_road")
    assert(select(2, E.startTrapLine(crew, "set", "forest-fixture", drive)) == "trap_line_too_far_from_road"
        and not E.current() and slot == nil, "dispatch repeats the physical road stop bound before taking a view")
    roadStop = { x = 333, y = 100, z = 0 }
    accepted, mission = E.startTrapLine(crew, "set", "forest-fixture", drive)
    assert(accepted, tostring(mission))
    assert(mission.scout.phase == "walking_to_car" and E.trapLineRequestFor(actor) and not car.boardingOrderFor(actor),
        "trap gear preparation starts on foot and blocks native boarding")
    local beforeBoarding = assert(E.export())
    assert(beforeBoarding.schema == 6 and beforeBoarding.scout.vehicle.sqlId == 44)
    assert(E.prepareReset() and E.reset() and E.restore(beforeBoarding))
    mission = E.current()
    assert(mission.scout.phase == "walking_to_car" and mission.scout.trapLine.phase == "preparing",
        "cold restoration keeps the exact car and avoids boarding before setup gear is packed")
    E.pulse()
    assert(E.updateTrapLine(actor, player) and E.updateDeparturePreparation(actor, runtime))
    local trip = mission.scout.vehicle
    trip.state, trip.sitePoint, mission.scout.phase = "parked_at_site", roadStop, "outbound"
    actor.square, anchorLoaded, siteLoaded = square(destination.x, destination.y, 0), true, true
    E.pulse()
    assert(trip.state == "parked_at_site" and mission.scout.trapLine.phase == "working"
        and mission.scout.destination.x == destination.x and E.updateTrapLine(actor, player))
    assert(trip.sqlId == 44 and trip.leg == "home" and trip.state == "returning_to_car"
        and mission.scout.trapLine.phase == "returning", "setup returns to the same physical car")
    local returning = assert(E.export())
    assert(E.prepareReset() and E.reset() and E.restore(returning))
    mission = E.current()
    assert(mission.scout.vehicle.sqlId == 44 and mission.scout.vehicle.leg == "home"
        and mission.scout.trapLine.phase == "returning", "cold car return preserves its exact native work phase")
    assert(E.prepareReset() and E.reset())
    actor.square, anchorLoaded, siteLoaded = square(90, 100, 0), false, false
    assert(E.previewTrapLine(crew, "check", nil, drive).workStop.x == 333)
    accepted, mission = E.startTrapLine(crew, "check", nil, drive)
    assert(accepted and mission.scout.destination.x == savedLine.anchor.x
        and mission.scout.trapLine.sites[1].x == savedLine.sites[1].x, "Check drives to the original exact sites")
    assert(E.prepareReset() and E.reset())
end
print("EXPEDITION_SEARCH_DEADLINE_PASS")
