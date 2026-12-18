-- SPDX-License-Identifier: MIT
-- Saved itineraries and player-facing expedition observations.
local M = assert(SC_TEST_EXPEDITION_MATRIX)
M.captures("SCExpedition.lua", "radioTextReceived")

local allTravel = { "straight", "road", "drive" }
local searchPhases = { "outbound", "searching", "inbound", "awaiting_player" }
local ordinarySearch = {
    "ammunition", "clothing", "construction", "container", "crafting", "farming",
    "food", "literature", "medicine", "tools", "useful", "water", "weapon",
}
M.stateKinds = {
    { kind = "scout", plan = "scout", travelModes = allTravel,
        phases = { "outbound", "entering_site", "observing", "inbound", "awaiting_player" } },
    { kind = "search", plan = "search", travelModes = allTravel, categories = ordinarySearch,
        phases = { "outbound", "entering_site", "searching", "inbound", "awaiting_player" } },
    { kind = "fishing", plan = "search", category = "fish", travelModes = allTravel, phases = searchPhases },
    { kind = "forage", plan = "search", category = "forage", travelModes = allTravel, phases = searchPhases },
    { kind = "trap_line", plan = "search", category = "trap_line", travelModes = { "straight", "drive" },
        phases = searchPhases },
    { kind = "wood", plan = "wood", travelModes = allTravel,
        phases = { "outbound", "wood_working", "inbound", "awaiting_player" } },
    { kind = "fuel", plan = "fuel", travelModes = { "drive" },
        phases = { "outbound", "fuel_working", "inbound", "awaiting_player" } },
    { kind = "home", plan = "home", travelModes = allTravel,
        phases = { "inbound", "awaiting_player" } },
}
local kindById = {}
for _, entry in ipairs(M.stateKinds) do kindById[entry.kind] = entry end

local vehiclePhases = {
    { phase = "walking_to_car", leg = "outbound" },
    { phase = "boarding_out", leg = "outbound" },
    { phase = "driving_out", leg = "outbound" },
    { phase = "unloading_site", leg = "outbound" },
    { phase = "returning_to_car", leg = "home" },
    { phase = "boarding_home", leg = "home" },
    { phase = "driving_home", leg = "home" },
    { phase = "parking_home", leg = "home" },
    { phase = "unloading_home", leg = "home" },
    { phase = "boarding_rollback", leg = "home" },
    { phase = "boarding_rollback", leg = "outbound", scoutPhase = "boarding_out" },
    { phase = "boarding_rollback", leg = "home", scoutPhase = "boarding_home" },
    { phase = "fallback_unloading", leg = "outbound" },
    { phase = "fallback_unloading", leg = "home" },
    { phase = "held", leg = "outbound", scoutPhase = "driving_out", resumeState = "driving_out" },
    { phase = "held", leg = "home", scoutPhase = "driving_home", resumeState = "driving_home" },
    { phase = "interrupted_by_load", leg = "outbound" },
    { phase = "interrupted_by_load", leg = "home" },
}

local trapPhaseFor = {
    outbound = "outbound", searching = "working",
    inbound = "returning", awaiting_player = "delivered",
}
local function homeward(phase)
    return phase == "inbound" or phase == "awaiting_player"
end

local function makeCase(kind, travel, phase, vehicle, leg, trap, trapMode, resumeState)
    local key = kind .. "/" .. travel .. "/" .. phase
    if vehicle then key = key .. "/" .. vehicle .. "-" .. leg end
    if trap then key = key .. "/" .. (trapMode or "set") .. "-" .. trap end
    return { key = key, kind = kind, travel = travel, phase = phase, vehicleState = vehicle,
        leg = leg, trapPhase = trap, trapMode = trapMode, resumeState = resumeState }
end

M.stateCases = {}
local function addCase(...)
    local cases = M.stateCases
    cases[#cases + 1] = makeCase(...)
end
for _, entry in ipairs(M.stateKinds) do
    for _, travel in ipairs(entry.travelModes) do
        for _, phase in ipairs(entry.phases) do
            local leg = (phase == "awaiting_player" or entry.kind == "home") and "home" or "outbound"
            local carState = travel == "drive" and (phase == "awaiting_player" and "home_wait"
                or phase == "inbound" and entry.kind == "home" and "home_wait" or "parked_at_site") or nil
            addCase(entry.kind, travel, phase, carState, leg,
                entry.kind == "trap_line" and trapPhaseFor[phase] or nil)
        end
        if travel == "drive" then
            for _, row in ipairs(vehiclePhases) do
                if entry.kind ~= "home" or row.leg == "home" then
                    local trap = entry.kind == "trap_line" and (row.leg == "home" and "returning"
                        or row.phase == "walking_to_car" and "preparing" or "outbound") or nil
                    addCase(entry.kind, travel, row.scoutPhase or row.phase, row.phase,
                        row.leg, trap, nil, row.resumeState)
                end
            end
            if entry.kind == "home" then
                addCase(entry.kind, travel, "walking_to_car", "walking_to_car", "home")
            else
                addCase(entry.kind, travel, "inbound", "home_wait", "home",
                    entry.kind == "trap_line" and "returning" or nil)
                if entry.kind == "fuel" then
                    addCase(entry.kind, travel, "returning_to_car", "returning_to_car", "outbound")
                end
                addCase(entry.kind, "straight", "outbound", "abandoned", "outbound",
                    entry.kind == "trap_line" and "outbound" or nil)
            end
            addCase(entry.kind, "straight", "inbound", "abandoned", "home",
                entry.kind == "trap_line" and "returning" or nil)
        end
    end
end

local function point(x, y)
    return { x = x, y = y, z = 0 }
end
local function bounds(x, y, span)
    return { x1 = x, y1 = y, x2 = x + span, y2 = y + span, z = 0 }
end
local function forest(target)
    return { id = "matrix-pines", label = "Pine stand", type = "Forest", anchor = target,
        bounds = bounds(target.x - 2, target.y - 2, 4), distance = 25 }
end
local function baseRoster()
    return { schema = 1, roster = { "beta", "gamma" }, rosterNames = {
        beta = "Beth Miller", gamma = "Gus Bell",
    }, survivors = { "beta", "gamma" }, leaderId = "beta", radioSession = "matrix-trip",
        radioSequence = 7, slotSqlId = 2 }
end
local function carDescriptor(case, destination, camp)
    local parking = bounds(100, 100, 4)
    local car = { state = case.vehicleState or "parked_at_site", leg = case.leg or "outbound",
        script = "Base.CarNormal", sqlId = 44, seats = { beta = 0, gamma = 1 },
        parkingZoneId = "matrix-parking", parking = parking, departure = point(102, 102),
        home = point(100, 100), siteStop = destination, departureFuel = 20, departureHeading = 90,
        resumeState = case.resumeState }
    if case.kind == "fuel" and case.vehicleState == "returning_to_car" and case.leg == "outbound" then
        car.fuelMultiSite = true
    end
    if case.kind == "home" then
        local stop = { kind = "parking", baseId = camp.id, zoneId = car.parkingZoneId,
            point = point(102, 102), roadEntry = point(105, 102), core = camp.core,
            boundaries = { camp.arrival }, parking = parking, label = "Home bay" }
        car.field, car.leg, car.homeStop = true, "home", stop
        car.siteStop, car.homeRoadEntry = car.departure, stop.roadEntry
        return car, stop
    end
    return car
end

function M.makeSaved(case)
    local SC = LivingFellows
    local trip = assert(kindById[case.kind], case.kind)
    local destination, home = point(124, 103), point(100, 100)
    local driving = case.vehicleState ~= nil or case.travel == "drive"
    local saved = baseRoster()
    saved.schema = driving and 6 or 5
    local scout = { kind = trip.plan, phase = case.phase, travelMode = case.travel,
        destination = destination, returnPoint = home, trail = { home, point(112, 101) },
        legs = 2, hordeDetours = 0 }
    saved.scout = scout
    if case.travel == "road" then
        local returning = homeward(case.phase)
        scout.road = { version = 1, phase = returning and "inbound" or "outbound",
            fingerprint = "matrix-road", goal = returning and home or destination }
    end
    if trip.plan == "search" then
        local quantity = case.kind == "forage" and SC.ForageExpedition.MAX_CARGO
            or case.kind == "trap_line" and 4 or 2
        scout.search = { request = { category = trip.category or "medicine", quantity = quantity },
            acquisitions = {}, radius = 5 }
        if case.phase == "searching" then scout.search.startedHour, scout.search.deadlineHour = 100, 101 end
        if homeward(case.phase) or case.leg == "home" then scout.search.endReason = "radio_return" end
    end
    if case.kind == "scout" and (case.phase == "entering_site" or case.phase == "observing")
        or case.kind == "search" and case.phase == "entering_site" then
        scout.site = { id = "122:101:127:107", label = "Farmhouse", knowledge = "player_seen_interior" }
    elseif case.kind == "forage" then
        scout.search.request.focus = "food"
        scout.forage = { site = forest(destination), focus = "food", discarded = 1 }
    elseif case.kind == "trap_line" then
        scout.trapLine = { id = "matrix-traps", mode = case.trapMode or "set",
            phase = case.trapPhase or trapPhaseFor[case.phase] or "outbound", anchor = destination,
            sites = { { x = 125, y = 104, z = 0, id = "matrix-cage", trapType = "TrapCage" } } }
    elseif case.kind == "wood" then
        saved.schema = 7
        scout.wood = assert(SC.ExpeditionWood.createState({ mode = "count", quantity = 3 }))
        scout.wood.sites, scout.wood.siteIndex, scout.wood.tripId = { forest(destination) }, 1, saved.radioSession
        if case.phase == "wood_working" then scout.wood.startedHour = 100 end
    elseif case.kind == "fuel" then
        saved.schema = 10
        scout.fuel = assert(SC.ExpeditionFuel.create({ mode = "count", quantity = 2 }, {
            { id = "122:101:127:107", label = "Filling station", anchor = destination,
                bounds = { x = 122, y = 101, x2 = 127, y2 = 107 } },
        }))
        scout.fuel.tripId = saved.radioSession
        if case.phase == "fuel_working" then scout.fuel.startedHour, scout.fuel.stage = 100, "pump_can" end
    end
    if case.kind == "home" then
        saved.schema, saved.homeBaseId, saved.restockBaseDuty = 9, "matrix-camp", true
        local camp = { id = saved.homeBaseId, core = home, arrival = bounds(98, 98, 8), fingerprint = "matrix-camp" }
        scout.home = { camp = camp }
        scout.destination = home
        if scout.road then scout.road.phase, scout.road.goal = "inbound", home end
        if driving then
            local car, stop = carDescriptor(case, home, camp)
            scout.vehicle = car
            scout.home.vehicleSqlId, scout.home.carName, scout.home.carStop, scout.home.cargo =
                car.sqlId, "Camp Sedan", stop, {}
        end
    elseif driving then
        scout.vehicle = carDescriptor(case, destination)
    end
    return saved
end

-- Stock English radio lines and phase labels used by the state replay.
local radioEnglish = {
    UI_SC_Expedition_Phase_abandoned = "car left behind",
    UI_SC_Expedition_Phase_awaiting_player = "waiting for you",
    UI_SC_Expedition_Phase_boarding_home = "getting into the car to come home",
    UI_SC_Expedition_Phase_boarding_out = "getting into the car",
    UI_SC_Expedition_Phase_boarding_rollback = "getting back out of the car",
    UI_SC_Expedition_Phase_driving_home = "driving back to base",
    UI_SC_Expedition_Phase_driving_out = "driving to the destination",
    UI_SC_Expedition_Phase_entering_site = "entering the search building",
    UI_SC_Expedition_Phase_fallback_unloading = "leaving the car to go on foot",
    UI_SC_Expedition_Phase_held = "stopped and waiting",
    UI_SC_Expedition_Phase_home_wait = "parked at camp",
    UI_SC_Expedition_Phase_inbound = "returning to base",
    UI_SC_Expedition_Phase_interrupted_by_load = "getting back into the car",
    UI_SC_Expedition_Phase_observing = "checking the destination",
    UI_SC_Expedition_Phase_outbound = "travelling to the destination",
    UI_SC_Expedition_Phase_parked_at_site = "parked at the destination",
    UI_SC_Expedition_Phase_parking_home = "parking at base",
    UI_SC_Expedition_Phase_returning_to_car = "walking back to the car",
    UI_SC_Expedition_Phase_searching = "searching for supplies",
    UI_SC_Expedition_Phase_unloading_home = "getting out of the car at base",
    UI_SC_Expedition_Phase_unloading_site = "getting out of the car at the destination",
    UI_SC_Expedition_Phase_walking_to_car = "walking to the car",
    UI_SC_Expedition_Phase_wood_working = "cutting and hauling logs",
    UI_SC_Expedition_RadioCaption = "RADIO " .. string.char(183) .. " %1: \"%2\"",
    UI_SC_Expedition_RadioCarLeftBehind = "We had to leave the car behind.",
    UI_SC_Expedition_RadioCargoProgress = "We've got %1 loaded or in hand.",
    UI_SC_Expedition_RadioCopy = "Copy that. I hear you.",
    UI_SC_Expedition_RadioCrewSpeaker = "Crew",
    UI_SC_Expedition_RadioFishProgress = "We've caught %1 of %2 fish.",
    UI_SC_Expedition_RadioForageDiscarded = "We left %1 poisoned finds.",
    UI_SC_Expedition_RadioForageDiscardedOne = "We left one poisoned find.",
    UI_SC_Expedition_RadioForageProgress = "We've picked up %1 forage finds.",
    UI_SC_Expedition_RadioForageProgressOne = "We've picked up one forage find.",
    UI_SC_Expedition_RadioHint = "The crew can leave without radios. You and the leader need working radios for remote orders.",
    UI_SC_Expedition_RadioHoldRequest = "Hold where you are.",
    UI_SC_Expedition_RadioHomeRecallRequest = "Turn around and come back to me.",
    UI_SC_Expedition_RadioHomeResumeRequest = "All right, keep heading home.",
    UI_SC_Expedition_RadioHomeStatusRequest = "How far are you from camp?",
    UI_SC_Expedition_RadioPlayerSpeaker = "You",
    UI_SC_Expedition_RadioProgress = "Last radio report at world hour %3: %1 of %2 requested supplies collected.",
    UI_SC_Expedition_RadioRecallRequest = "Bring everyone back to camp.",
    UI_SC_Expedition_RadioScoutAtSite = "We're at %1. Taking a look around.",
    UI_SC_Expedition_RadioScoutDriving = "We're still driving. We haven't reached the site yet.",
    UI_SC_Expedition_RadioScoutInbound = "We're on our way back to camp.",
    UI_SC_Expedition_RadioScoutObserving = "We're here. Taking a look around.",
    UI_SC_Expedition_RadioScoutOutbound = "Still on our way. We haven't reached the site yet.",
    UI_SC_Expedition_RadioScoutProgress = "We're still out here.",
    UI_SC_Expedition_RadioScoutWaiting = "We're holding here for you.",
    UI_SC_Expedition_RadioSneakRequest = "Keep low and move quiet.",
    UI_SC_Expedition_RadioStatusRequest = "%1, how's it looking out there?",
    UI_SC_Expedition_RadioStatusReturnBlocked = "We can't find a clear way back. What do you want us to do?",
    UI_SC_Expedition_RadioStatusRouteBlocked = "The way ahead is blocked. What's the call?",
    UI_SC_Expedition_RadioStatusSheltered = "We're inside now. Waiting for your call.",
    UI_SC_Expedition_RadioSupplyPhase = "We're %1.",
    UI_SC_Expedition_RadioSupplyProgress = "We've found %1 of %2 requested supplies.",
    UI_SC_Expedition_RadioTrapProgress = "We've marked %1 trap sites.",
    UI_SC_Expedition_RadioTrapProgressOne = "We've marked one trap site.",
    UI_SC_Expedition_RadioTryRouteRequest = "Try another way through. Take it slow.",
    UI_SC_Expedition_RadioWalkRequest = "You can walk. Keep your eyes open.",
    UI_SC_Expedition_RadioWoodProgress = "We've cut %1 of %2 logs.",
    UI_SC_Expedition_TrapLinePhase_delivered = "Finished unloading at camp",
    UI_SC_Expedition_TrapLinePhase_outbound = "On the way to the trap line",
    UI_SC_Expedition_TrapLinePhase_preparing = "Packing for the trap line",
    UI_SC_Expedition_TrapLinePhase_returning = "Returning to camp",
    UI_SC_Expedition_TrapLinePhase_working = "Working the trap line",
    UI_SC_HomeTrip_RadioAlreadyHolding = "The crew is already holding. Use Push on to resume.",
    UI_SC_HomeTrip_RadioBusy = "Waiting for the current radio call to finish.",
    UI_SC_HomeTrip_RadioCallRefused = "Call not sent: %1",
    UI_SC_HomeTrip_RadioCalling = "Calling %1. Waiting for a reply...",
    UI_SC_HomeTrip_RadioComeBack = "Radio: Come back",
    UI_SC_HomeTrip_RadioDriveRecallHint = "Come back stops the car safely, then returns the crew on foot. The car and trunk cargo stay behind.",
    UI_SC_HomeTrip_RadioDriveReturning = "The crew will return on foot after stopping safely. The car and trunk cargo stay behind.",
    UI_SC_HomeTrip_RadioHold = "Radio: Hold",
    UI_SC_HomeTrip_RadioHoldAck = "%1 is holding position.",
    UI_SC_HomeTrip_RadioHolding = "The crew is holding at the reported position.",
    UI_SC_HomeTrip_RadioHoldingSince = "Holding since %1.",
    UI_SC_HomeTrip_RadioNeeded = "You and the leader need equipped, powered two-way radios on the same channel.",
    UI_SC_HomeTrip_RadioNoAck = "No reply received. The order has not been confirmed.",
    UI_SC_HomeTrip_RadioNotStopped = "The crew is moving. Push on is available when they are holding or report a blocked route.",
    UI_SC_HomeTrip_RadioOrderReceived = "Order received.",
    UI_SC_HomeTrip_RadioPushAck = "%1 is moving again.",
    UI_SC_HomeTrip_RadioPushOn = "Radio: Push on",
    UI_SC_HomeTrip_RadioRecallAck = "%1 is coming back to your called position.",
    UI_SC_HomeTrip_RadioRecallStopping = "Wait for the car to stop and everyone to get out before holding.",
    UI_SC_HomeTrip_RadioReceived = "Report received.",
    UI_SC_HomeTrip_RadioReply = "Radio reply: %1",
    UI_SC_HomeTrip_RadioReport = "Radio %1: %2 Near %3.",
    UI_SC_HomeTrip_RadioReportDistance = "Radio %1: %2 Near %3, about %4 m from camp.",
    UI_SC_HomeTrip_RadioResumed = "The crew is moving again.",
    UI_SC_HomeTrip_RadioReturning = "The crew is coming back to your called position.",
    UI_SC_HomeTrip_RadioStale = "The trip changed. Check the current crew before calling again.",
    UI_SC_HomeTrip_RadioStatus = "Radio: Status",
    UI_SC_HomeTrip_RadioStatusAck = "%1 replied with a status report.",
    UI_SC_HomeTrip_RadioStatusReply = "Status report received.",
    UI_SC_HomeTrip_RadioStopping = "Stopping safely.",
    UI_SC_HomeTrip_RadioUnavailable = "No radio link. Check both equipped radios, their power, channel and range.",
}

local function localActor(id, x, y)
    local actor = { id = id, x = x, y = y, z = 0, inventory = { items = {} } }
    function actor:getX() return self.x end
    function actor:getY() return self.y end
    function actor:getZ() return self.z end
    function actor:getSquare() return self end
    function actor:getCurrentSquare() return self end
    function actor:isDead() return false end
    function actor:getVehicle() return nil end
    function actor:getInventory() return self.inventory end
    function actor:getPrimaryHandItem() return self.radio end
    function actor:getSecondaryHandItem() return nil end
    function actor:getClothingItem_Back() return nil end
    function actor:getEquipedRadio() return self.radio end
    return actor
end

local function giveHandset(actor)
    local data = {
        getIsTwoWay = function() return true end,
        getIsTurnedOn = function() return true end,
        getHasBattery = function() return true end,
        getPower = function() return 1 end,
        getMicIsMuted = function() return false end,
        isNoTransmit = function() return false end,
        getTransmitRange = function() return 100 end,
        getChannel = function() return 90000 end,
    }
    local item = { getDeviceData = function() return data end,
        getContainer = function() return actor.inventory end }
    actor.radio = item
    SC_TEST_INSTALL_RADIO_HANDSET(actor, item)
    return item, data
end

local function reset(env)
    local E = LivingFellows.Expedition
    local active = E.current()
    -- Dispose synthetic native ownership between cases. The restore path and
    -- each observed action still enter through the live controller.
    if active then active.suspended = true end
    assert(E.reset())
    env.slotSqlId, env.packets, env.halo, env.actions = nil, {}, nil, {}
end

function M.withStateEnvironment(callback)
    return M.withOverrides(function(set)
        local SC = LivingFellows
        local env = { player = localActor("player", 101, 99),
            leader = localActor("beta", 102, 99), follower = localActor("gamma", 104, 99),
            hour = 100, clock = 9000, access = true }
        local function call(object, name, ...)
            if type(object) == "table" and type(object[name]) == "function" then return object[name](object, ...), true end
            return nil, false
        end
        local function position(a)
            if a then return a.x, a.y, a.z end
        end
        local function distance(a, b)
            return math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2 + (a.z - b.z)^2)
        end
        env.player.setHaloNote = function(_, value) env.halo = value end
        env.records = {
            beta = { id = "beta", actor = env.leader, runtime = {} },
            gamma = { id = "gamma", actor = env.follower, runtime = {} },
        }
        set(SC, "GameplayUtil", {
            call = call, position = position, distance = distance,
            idOf = function(actor) return actor.id end,
            nameOf = function(actor) return actor.id end,
            isDead = function() return false end,
            nowMs = function() return env.clock end,
            squareOf = function(actor) return actor end,
            canSee = function(_, subject) return subject == env.leader end,
            directInteractionAccess = function() return env.access end,
            sameSquare = function(a, b) return distance(a, b) < 0.01 end,
            inventory = function(value) return value.inventory end,
            config = function(name) return SC.Config and SC.Config.get(name) end,
        })
        set(SC, "Registry", {
            isActive = function(actor, id) return env.records[id] and env.records[id].actor == actor end,
            byId = function(id) return env.records[id] end,
        })
        set(SC, "BaseLife", { active = function() return nil end })
        set(SC, "ViewSession", {
            slotSqlId = function() return env.slotSqlId end,
            rememberSlotSqlId = function(id) env.slotSqlId = id end,
            owner = function() return "expedition" end,
        })
        set(SC, "Vehicle", { isNativeSeated = function() return false end,
            loadedBySqlId = function() return nil end })
        set(SC, "Navigation", { cancel = function(_, reason)
            env.actions[#env.actions + 1] = reason
            return true
        end })
        set(SC, "Commands", { peek = function() return { order = "follow" } end })
        set(SC, "Driving", { release = function() return true end })
        set(SC, "Actor", { stop = function() return true end })
        set(SC, "TrapLineWork", { cancel = function() return true end })
        set(SC.LoggingWork, "inventoryEntries", function() return {} end)
        set(SC.ExpeditionRoute, "plan", function() return nil, "matrix_road_unloaded" end)
        set(_G, "getSpecificPlayer", function(index)
            return index == 0 and env.player or index == 1 and env.leader or nil
        end)
        set(_G, "getGameTime", function()
            return { getWorldAgeHours = function() return env.hour end }
        end)
        set(_G, "getText", function(key, ...)
            local pattern = radioEnglish[key]
            if not pattern then return key end
            local arguments = { ... }
            return (pattern:gsub("%%(%d+)", function(index)
                return tostring(arguments[tonumber(index)] or "")
            end))
        end)
        local sender, data = giveHandset(env.player)
        giveHandset(env.leader)
        env.endpoint = { item = sender, data = data, receiver = sender }
        set(SC.RadioEndpoints, "validate", function(player, endpoint)
            return player == env.player and endpoint == env.endpoint
        end)
        set(SC.RadioEndpoints, "origin", function() return env.player.x, env.player.y end)
        set(_G, "SCSplitScreenProbe", {
            leaderSqlId = function() return env.slotSqlId end,
            isLeaderRadioTextContextActive = function() return true end,
            sendTestRadioWithLeaderText = function(x, y, channel, text, guid, codes)
                local active = SC.Expedition.current()
                local receipt = active.pendingReport or active.pendingRadio
                env.packets[#env.packets + 1] = { codes = codes, text = text,
                    channel = channel, recipient = active.pendingReport and "player" or "leader" }
                if receipt then
                    M.locals.SCExpedition.radioTextReceived(guid, codes, x, y, 0, text, receipt.receiver)
                end
            end,
        })
        reset(env)
        local ok, reason = pcall(callback, env, set)
        reset(env)
        if not ok then error(reason, 0) end
    end)
end

function M.mountState(case, env)
    local E = LivingFellows.Expedition
    reset(env)
    local input, bare = M.makeSaved(case), baseRoster()
    bare.homeBaseId, bare.restockBaseDuty = input.homeBaseId, input.restockBaseDuty
    assert(E.restore(bare))
    local active = E.current()
    active.scout = input.scout
    active.scout.tripType = LivingFellows.ExpeditionKinds.of(active.scout)
    active.scout.extended = not case.vehicleState
    active.technicalIssue, active.restoring, active.radioTextHooked = nil, nil, true
    for _, record in ipairs(active.roster) do
        record.actor = env.records[record.id].actor
        active.members[record.actor] = true
    end
    return active
end

local function savedResult(env, saved)
    local E = LivingFellows.Expedition
    reset(env)
    local accepted, reason = E.restore(saved)
    local active = accepted and E.current()
    local exported = accepted and E.export() or nil
    if active and active.scout then
        assert(active.scout.tripType and active.scout.tripType == LivingFellows.ExpeditionKinds.of(active.scout),
            "restore must cache the final trip type after legacy validation")
        assert(exported.scout.tripType == nil, "the restored trip type cache must stay out of saves")
    end
    return accepted, reason, exported
end

local function scoutObservation(active)
    local scout = active.scout
    return { phase = scout.phase, mode = scout.travelMode, endReason = scout.endReason,
        searchReason = scout.search and scout.search.endReason,
        woodReason = scout.wood and (scout.wood.endReason or scout.wood.pendingCarReturnReason),
        fuelCleanup = scout.fuel and scout.fuel.cleanupRequested,
        trapPhase = scout.trapLine and scout.trapLine.phase,
        trapPendingReturn = scout.trapLine and scout.trapLine.pendingReturn,
        homeRecall = scout.home and scout.home.recalling,
        homeHold = scout.home and scout.home.radioHold,
        leg = scout.vehicle and scout.vehicle.leg, vehicleState = scout.vehicle and scout.vehicle.state,
        pauseMode = scout.pause and scout.pause.mode }
end

local radioCommands = {
    { verb = "return", command = "return_now", payload = "now", home = "come_back" },
    { verb = "report", command = "progress_report", payload = "status", home = "progress_report" },
    { verb = "hold", command = "expedition_decision", payload = "hold_position", home = "hold_position" },
}

local function observeRadio(env, case, spec, reported)
    local SC = LivingFellows
    local E = SC.Expedition
    local active = M.mountState(case, env)
    if reported then
        active.scout.pause = { mode = "awaiting_orders", reason = "horde_no_safe_detour",
            reported = true, hazard = { x = 120, y = 102, radius = 5 } }
    end
    local home = case.kind == "home"
    local command = home and spec.home or spec.command
    local endpoint
    if not home then endpoint = env.endpoint end
    local scout = active.scout
    local walkingRendezvous = not home and spec.verb == "return" and scout.phase == "awaiting_player"
        and (not scout.vehicle or scout.vehicle.state == "abandoned")
    local rendezvous, road, sequence = scout.returnPoint, scout.road, active.radioSequence
    local accepted, reason, message = E.sendRadioOrder(env.player, command, spec.payload, endpoint)
    if walkingRendezvous then
        assert(accepted == false and reason == "expedition_already_returning",
            "repeated Return must preserve the waiting walking expedition")
        assert(scout.phase == "awaiting_player" and scout.returnPoint == rendezvous and scout.road == road,
            "repeated Return must leave the rendezvous and route intact")
        assert(active.radioSequence == sequence and #env.packets == 0,
            "an already-returning refusal must not send radio packets")
    end
    if home and accepted then SC.HomeTrip.serviceRadio(active) end
    local rowKey = case.key .. "/" .. spec.verb .. (reported and "-reported" or "")
    local saved = E.export()
    M.emit("radio", rowKey, accepted, reason, message, env.packets, env.halo,
        active.homeRadioReply, scoutObservation(active), saved.progressReport,
        E.describeForPlayer(nil), active.scout.home and active.scout.home.radioReport)
end

local function assertAbandonedWalking(saved, replay, scenario)
    local restored = assert(replay and replay.scout, scenario .. ": abandoned itinerary did not restore")
    assert(restored.travelMode == "straight", scenario .. ": abandoned itinerary must resume on foot")
    assert(restored.phase == saved.scout.phase, scenario .. ": abandoned walking phase changed")
    local expected, actual = saved.scout.vehicle, restored.vehicle
    assert(actual and actual.state == "abandoned" and actual.sqlId == expected.sqlId
        and actual.leg == expected.leg, scenario .. ": abandoned car identity or leg changed")
end

local function baselineState(env, case, section)
    local E = LivingFellows.Expedition
    M.mountState(case, env)
    local saved = E.export()
    local visible, hidden = E.describeForPlayer(env.player), E.describeForPlayer(nil)
    local token, cancellationReason = E.nearbyCancellation(env.player, env.leader)
    env.access = false
    local blocked, blockedReason = E.nearbyCancellation(env.player, env.leader)
    env.access = true
    local restored, reason, replay = savedResult(env, saved)
    M.emit(section, case.key, saved, restored, reason, replay,
        visible, hidden, token, cancellationReason, blocked, blockedReason)
    if (case.kind == "wood" or case.kind == "fuel") and replay and replay.scout.vehicle
        and replay.scout.vehicle.state == "interrupted_by_load" then
        assert(replay.scout.phase == "interrupted_by_load", "expedition phase must follow interrupted vehicle recovery")
    end
    if (case.kind == "fuel" or case.kind == "home") and case.phase ~= case.vehicleState
        and (case.vehicleState == "held" or case.vehicleState == "boarding_rollback") then
        assert(restored and replay, "saved vehicle hold or rollback did not restore: " .. tostring(reason))
        local original, actual = saved.scout.vehicle, replay.scout.vehicle
        assert(replay.scout.phase == saved.scout.phase and actual
            and actual.state == original.state and actual.leg == original.leg
            and actual.resumeState == original.resumeState and actual.sqlId == original.sqlId,
            "saved vehicle hold or rollback changed its phase, leg or identity")
    end
    if case.vehicleState == "abandoned" then
        assertAbandonedWalking(saved, replay, case.key)
        -- Earlier builds could re-save an already abandoned car as driving.
        saved.scout.travelMode = "drive"
        local _, _, legacy = savedResult(env, saved)
        assertAbandonedWalking(saved, legacy, case.key .. "/legacy-drive")
    end
end

local function assertAbandonedFuelCustody(env)
    local SC = LivingFellows
    for _, phase in ipairs({ "inbound", "awaiting_player", "fuel_working" }) do
        local saved = M.makeSaved(makeCase("fuel", "straight", phase, "abandoned", "outbound"))
        saved.homeBaseId = "matrix-camp"
        local scout = saved.scout
        if homeward(phase) then
            scout.returnRequested = true
            scout.vehicle.returnRequested = true
        end
        local fuel = scout.fuel
        fuel.workerId, fuel.pumpLitres, fuel.carFuelAdded = "gamma", 3, 2
        local can = { id = "retained-can", nativeId = 741, itemType = "Base.PetrolCan",
            memberId = "gamma", sourceStorageId = "tools", startAmount = 1, amount = 4, capacity = 10 }
        fuel.acquisitions[1] = can

        local _, _, replay = savedResult(env, saved)
        assertAbandonedWalking(saved, replay, "abandoned fuel " .. phase)
        local active = SC.Expedition.current()
        local delivery = SC.ExpeditionFuel.delivery(active)
        assert(SC.ExpeditionFuel.validDelivery(delivery) and delivery.carId == scout.vehicle.sqlId,
            "abandoned fuel delivery must retain the car's saved identity")
        assert(#delivery.items == 1, "abandoned fuel delivery must keep the exact can count")
        for key, value in pairs(can) do
            assert(delivery.items[1][key] == value, "abandoned fuel can changed: " .. key)
        end
        assert(delivery.fuelWork.pumpLitres == fuel.pumpLitres
            and delivery.fuelWork.carFuelAdded == fuel.carFuelAdded, "abandoned fuel totals changed")
        assert(SC.ExpeditionFuel.markerLive(active, {
            tripId = saved.radioSession, id = can.id, nativeId = can.nativeId }),
            "abandoned fuel can lost its custody marker")
    end

    local invalid = M.makeSaved(makeCase("fuel", "straight", "outbound", "parked_at_site", "outbound"))
    local accepted, reason = savedResult(env, invalid)
    assert(not accepted and reason == "saved fuel itinerary is invalid",
        "a straight Fuel itinerary needs an abandoned car")
    invalid.scout.vehicle.state = "abandoned"
    invalid.scout.vehicle.departureFuel = -1
    accepted, reason = savedResult(env, invalid)
    assert(not accepted and reason == "saved fuel car is invalid",
        "a walking Fuel itinerary still validates the abandoned car")
    invalid.scout.vehicle.departureFuel = 20
    invalid.scout.phase = "abandoned"
    accepted, reason = savedResult(env, invalid)
    assert(not accepted and reason == "saved fuel phase is invalid",
        "the abandoned car state is not a walking phase")
end

local function assertSavedVehicleRecovery(env)
    local fuel = M.makeSaved(makeCase("fuel", "drive", "driving_out", "held", "outbound",
        nil, nil, "driving_out"))
    fuel.scout.vehicle.recovery = {
        kind = "road", remainingMs = 150000, attempts = 2, reason = "no_route" }
    local _, _, replay = savedResult(env, fuel)
    local car = assert(replay and replay.scout.vehicle, "held Fuel road recovery did not restore")
    assert(replay.scout.phase == "interrupted_by_load"
        and car.state == "interrupted_by_load" and car.recovery.kind == "road"
        and car.recovery.remainingMs == 150000 and car.recovery.attempts == 2,
        "held Fuel must preserve the road recovery and use native load interruption")

    local home = M.makeSaved(makeCase("home", "drive", "driving_home", "held", "home",
        nil, nil, "driving_home"))
    home.scout.home.radioHold, home.scout.home.radioVehicleHold = true, true
    home.scout.vehicle.radioResumeState = "driving_home"
    local _, _, homeReplay = savedResult(env, home)
    local homeCar = assert(homeReplay and homeReplay.scout.vehicle, "held Send Home radio recovery did not restore")
    assert(homeReplay.scout.home.radioHold and homeReplay.scout.home.radioVehicleHold
        and homeCar.state == "interrupted_by_load" and homeCar.radioResumeState == "interrupted_by_load",
        "held Send Home must preserve radio ownership and use native load interruption")

    fuel.scout.phase, fuel.scout.vehicle.resumeState = "driving_home", "driving_home"
    local accepted, reason = savedResult(env, fuel)
    assert(not accepted and reason == "saved fuel phase is invalid", "held Fuel on the wrong leg must be refused")

    fuel.scout.phase, fuel.scout.vehicle.state = "boarding_home", "boarding_rollback"
    accepted, reason = savedResult(env, fuel)
    assert(not accepted and reason == "saved fuel phase is invalid", "a rollback on the wrong leg must be refused")

    home.scout.vehicle.resumeState = "parking_home"
    accepted, reason = savedResult(env, home)
    assert(not accepted and reason == "saved home car is invalid", "Send Home hold must match its resume phase")
end

local function assertWoodPreparationRestore(env)
    local saved = M.makeSaved(makeCase("wood", "drive", "walking_to_car", "walking_to_car", "outbound"))
    saved.scout.wood.preparation = true
    saved.scout.wood.preparationReason = "wood_preparing_axes"
    local _, _, replay = savedResult(env, saved)
    local restored = assert(replay and replay.scout, "Wood gear preparation did not restore")
    assert(restored.wood.preparation and restored.wood.preparationReason == "wood_preparing_axes"
        and restored.phase == "walking_to_car" and restored.vehicle.state == "walking_to_car",
        "Wood must resume gear preparation before car recovery")
end

local function historicalSave(schema)
    if schema == 1 then return baseRoster() end
    if schema == 2 then return { schema = 2, state = "idle", slotSqlId = 17 } end
    local function one(kind, travel, phase, car, leg)
        return M.makeSaved(makeCase(kind, travel, phase, car, leg))
    end
    if schema == 3 then
        local saved = one("scout", "straight", "outbound")
        saved.schema, saved.scout.kind, saved.scout.travelMode = 3, nil, nil
        return saved
    end
    if schema == 4 then
        local saved = one("search", "straight", "searching")
        saved.schema, saved.scout.travelMode = 4, nil
        return saved
    end
    if schema == 5 then return one("scout", "road", "observing") end
    if schema == 6 then return one("search", "drive", "driving_out", "driving_out", "outbound") end
    if schema == 7 then return one("wood", "straight", "wood_working") end
    if schema == 8 then
        local saved = one("scout", "straight", "entering_site")
        saved.schema, saved.baseSchema = 8, saved.schema
        saved.scout.mapTarget = { version = 1, kind = "scout", id = saved.scout.site.id,
            label = "Map farmhouse", anchor = saved.scout.destination }
        return saved
    end
    if schema == 9 then return one("home", "straight", "inbound") end
    assert(schema == 10)
    return one("fuel", "drive", "fuel_working", "parked_at_site", "outbound")
end

local function outsiderCan()
    return { id = "matrix-can", nativeId = 17, memberId = "outsider", itemType = "Base.PetrolCan",
        startAmount = 0, amount = 0, capacity = 10, sourceStorageId = "tools" }
end

local invalidSaves = {
    { "descriptor", 1, "saved expedition descriptor is invalid", function(s) s.radioSequence = -1 end },
    { "roster", 1, "saved expedition roster is invalid", function(s) s.roster[2] = s.roster[1] end },
    { "roster_names", 1, "saved expedition roster names are invalid", function(s) s.rosterNames.beta = "" end },
    { "leader", 1, "saved expedition leader is not in roster", function(s) s.leaderId = "outsider" end },
    { "survivors", 1, "saved expedition survivors are invalid", function(s) s.survivors[1] = "outsider" end },
    { "orders", 1, "saved expedition order snapshot is invalid", function(s) s.commandSerials = { beta = -1 } end },
    { "idle", 2, "saved idle expedition slot is invalid", function(s) s.slotSqlId = 1 end },
    { "scout_itinerary", 3, "saved scout itinerary is invalid", function(s) s.scout.legs = -1 end },
    { "wood_itinerary", 7, "saved wood itinerary is invalid", function(s) s.scout.wood.tripId = "wrong-trip" end },
    { "wood_cutter", 7, "saved wood cutter is outside the roster", function(s) s.scout.wood.cutterId = "outsider" end },
    { "wood_worker", 7, "saved wood worker is outside the roster",
        function(s) s.scout.wood.workers.outsider = { phase = "seek", scan = 0 } end },
    { "wood_loan", 7, "saved wood tool loan is outside the roster",
        function(s) s.scout.wood.loans.outsider = { itemId = "axe", storageId = "tools" } end },
    { "wood_cargo", 7, "saved wood cargo is outside the roster", function(s)
        s.scout.wood.acquisitions[1] = { id = "outside-log", memberId = "outsider",
            itemType = "Base.Log", source = point(124, 103) }
    end },
    { "map_itinerary", 8, "saved map itinerary is invalid", function(s) s.scout = nil end },
    { "map_target", 8, "saved map target is invalid", function(s) s.scout.mapTarget.kind = "search" end },
    { "home_itinerary", 9, "saved home itinerary is invalid", function(s) s.scout.phase = "outbound" end },
    { "home_target", 9, "saved home target is invalid", function(s) s.homeBaseId = "wrong-camp" end },
    { "fuel_itinerary", 10, "saved fuel itinerary is invalid", function(s) s.scout.fuel.tripId = "wrong-trip" end },
    { "fuel_car", 10, "saved fuel car is invalid", function(s) s.scout.vehicle.departureFuel = -1 end },
    { "fuel_phase", 10, "saved fuel phase is invalid", function(s) s.scout.phase = "observing" end },
    { "fuel_work_start", 10, "saved fuel work start is invalid", function(s) s.scout.fuel.startedHour = nil end },
    { "fuel_worker", 10, "saved fuel worker outside roster", function(s) s.scout.fuel.workerId = "outsider" end },
    { "fuel_donor", 10, "saved fuel donor outside roster", function(s) s.scout.fuel.donor = outsiderCan() end },
    { "fuel_cargo", 10, "saved fuel cargo outside roster", function(s) s.scout.fuel.acquisitions[1] = outsiderCan() end },
    { "fuel_target", 10, "saved fuel target invalid", function(s) s.scout.mapTarget = { kind = "scout" } end },
}

local function observeHistory(env)
    local E = LivingFellows.Expedition
    local legacyForage = M.makeSaved(makeCase("forage", "straight", "outbound"))
    legacyForage.scout.forage = false
    assert(savedResult(env, legacyForage), "the legacy empty forage block still restores")
    assert(E.describeForPlayer(nil).kind == "search",
        "a legacy empty forage block still appears as Search")
    for schema = 1, 10 do
        local input = historicalSave(schema)
        local accepted, reason, output = savedResult(env, input)
        M.emit("historical", "schema-" .. schema, input, accepted, reason, output)
    end
    for _, row in ipairs(invalidSaves) do
        local input = historicalSave(row[2])
        row[4](input)
        local accepted, reason, output = savedResult(env, input)
        assert(not accepted and reason == row[3], row[1] .. ": " .. tostring(reason))
        M.emit("historical", "refuse-" .. row[1], accepted, reason, output)
    end
    local homeCar = M.makeSaved(makeCase("home", "drive", "driving_home", "driving_home", "home"))
    homeCar.scout.vehicle.leg = "outbound"
    local accepted, reason, output = savedResult(env, homeCar)
    assert(not accepted and reason == "saved home car is invalid", tostring(reason))
    M.emit("historical", "refuse-home_car", accepted, reason, output)
    local olderCar = historicalSave(6)
    olderCar.scout.vehicle.departureFuel = -1
    local migrated, migrationReason, migratedSave = savedResult(env, olderCar)
    M.emit("historical", "damaged-car-demotion", migrated, migrationReason, migratedSave,
        E.current() and E.current().vehicleRestoreIssue)
    assert(E.current())
    local already, why = E.restore(baseRoster())
    assert(not already and why == "expedition is already active")
    M.emit("historical", "refuse-already_active", already, why, E.export())
end

function M.state()
    M.withStateEnvironment(function(env)
        for _, entry in ipairs(M.stateKinds) do
            M.emit("types", entry.kind, entry.plan, entry.category or entry.categories,
                entry.travelModes, entry.phases)
        end
        for _, case in ipairs(M.stateCases) do
            local okay, issue = pcall(function()
                baselineState(env, case, "state")
                for _, spec in ipairs(radioCommands) do observeRadio(env, case, spec) end
            end)
            assert(okay, case.key .. ": " .. tostring(issue))
        end
        local abandoned = M.mountState(makeCase("scout", "straight", "awaiting_player", "abandoned", "home"), env)
        local returnPoint = abandoned.scout.returnPoint
        local recalled, reason = LivingFellows.Expedition.sendRadioOrder(env.player, "return_now", "now", env.endpoint)
        assert(not recalled and reason == "expedition_already_returning"
            and abandoned.scout.phase == "awaiting_player" and abandoned.scout.returnPoint == returnPoint
            and abandoned.scout.vehicle.state == "abandoned" and #env.packets == 0,
            "a squad waiting on foot with an abandoned car must keep its rendezvous")
        for _, entry in ipairs(M.stateKinds) do
            if entry.kind ~= "home" then
                local drive = entry.kind == "fuel"
                local case = makeCase(entry.kind, drive and "drive" or "straight", "outbound",
                    drive and "parked_at_site" or nil, "outbound",
                    entry.kind == "trap_line" and "outbound" or nil)
                observeRadio(env, case, radioCommands[3], true)
            end
        end
        local trapStages = {
            { "preparing", "outbound" }, { "outbound", "outbound" },
            { "working", "searching" }, { "returning", "inbound" }, { "delivered", "awaiting_player" },
        }
        for _, travel in ipairs({ "straight", "drive" }) do
            for _, mode in ipairs({ "set", "check" }) do
                for _, row in ipairs(trapStages) do
                    local car = travel == "drive" and (row[1] == "preparing" and "walking_to_car"
                        or row[1] == "delivered" and "home_wait" or "parked_at_site") or nil
                    local phase = car == "walking_to_car" and "walking_to_car" or row[2]
                    local case = makeCase("trap_line", travel, phase, car,
                        row[1] == "delivered" and "home" or "outbound", row[1], mode)
                    baselineState(env, case, "trap-phase")
                end
            end
        end
        for _, category in ipairs(ordinarySearch) do
            local input = M.makeSaved(makeCase("search", "straight", "outbound"))
            input.scout.search.request.category = category
            local accepted, reason, output = savedResult(env, input)
            assert(accepted, category .. ": " .. tostring(reason))
            M.emit("request-category", category, accepted, reason,
                output and output.scout.search.request)
        end
        local fresh = M.makeSaved(makeCase("search", "straight", "outbound"))
        fresh.scout.search.request.category = "fresh_food"
        local accepted, reason = savedResult(env, fresh)
        M.emit("request-category", "fresh_food", accepted, reason)
        observeHistory(env)
        assertAbandonedFuelCustody(env)
        assertSavedVehicleRecovery(env)
        assertWoodPreparationRestore(env)
    end)
end
