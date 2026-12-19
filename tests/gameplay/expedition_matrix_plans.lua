-- SPDX-License-Identifier: MIT
-- Capture planning and handover against the existing expedition controllers.
local M = assert(SC_TEST_EXPEDITION_MATRIX)
M.captures("SCExpedition.lua", "validDebrief")

local tripTypes = { "scout", "search", "fishing", "forage", "trap_line", "wood", "fuel", "home" }
local function point(x, y)
    return { x = x, y = y, z = 0 }
end
local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end
local function actor(id, x, y)
    -- Native actor and slot stand-ins follow the mission and Home trip fixtures.
    local value = { id = id, name = id, x = x, y = y, z = 0, inventory = {}, data = {} }
    function value:getX() return self.x end
    function value:getY() return self.y end
    function value:getZ() return self.z end
    function value:isDead() return self.dead == true end
    function value:getVehicle() return nil end
    function value:getCurrentSquare() return self end
    function value:getRoom() return nil end
    function value:getInventory() return self.inventory end
    function value:getModData() return self.data end
    return value
end
local function world(set)
    local SC = LivingFellows
    local f = { now = 1000, hour = 36, viewClaims = 0, actor = actor("sc-plans-leader", 101, 100),
        player = actor("player", 100, 100), sites = {}, notes = SC.ExpeditionNotes }
    f.records = { { id = f.actor.id, actor = f.actor, recruited = true, runtime = {} } }
    f.area = { kind = "area", x1 = 90, y1 = 90, x2 = 110, y2 = 110, z = 0 }
    f.camp = { id = "camp:matrix", core = point(100, 100), zones = { f.area,
        { kind = "sorting_floor", x1 = 95, y1 = 95, x2 = 95, y2 = 95, z = 0 } } }
    f.place = { id = "138:98:145:105", label = "Old grocery", knowledge = "map_metadata_unconfirmed",
        anchor = point(140, 100), street = "Oak Road" }
    f.bank = { id = "bank:140:100", label = "Fishing bank", anchor = point(140, 100) }
    f.forest = { id = "forest:300:100:Forest", label = "East woods", type = "Forest",
        anchor = point(300, 100), bounds = { x1 = 292, y1 = 92, x2 = 308, y2 = 108, z = 0 }, distance = 199 }
    f.fuel = { id = "138:98:145:105", label = "Gas station", anchor = point(140, 100),
        bounds = { x = 138, y = 98, x2 = 145, y2 = 105 } }
    f.bay = { id = "matrix-bay", kind = "parking", x1 = 100, y1 = 100, x2 = 105, y2 = 104, z = 0 }
    f.car = {}
    local function release() f.slot = nil return true end
    set(_G, "Events", nil)
    set(_G, "getSpecificPlayer", function(index) return index == 0 and f.player or index == 1 and f.slot or nil end)
    set(_G, "getGameTime", function() return { getWorldAgeHours = function() return f.hour end } end)
    set(_G, "getTimestampMs", function() return f.now end)
    set(_G, "ZombRand", function() return 0 end)
    set(_G, "destroyPlayerData", function() end)
    set(_G, "SCSplitScreenProbe", { isLeader = function(a) return f.slot == a end,
        leaderSqlId = function() return 2 end, releaseForWorldExit = release,
        remoteArrivalCapability = function() return true end,
        persistJoinedLeaderSlotForReuse = function() return 2 end,
        persistCampLeaderSlotForReuse = function() return 2 end,
        releaseJoinedLeader = release, releaseJoinedLeaderAtCamp = release,
        canReleaseJoinedLeader = function() return true end,
        canReleaseJoinedLeaderAtCamp = function() return true end,
        flushGlobalModDataForWorldExit = function() return true end })
    set(SC, "BaseLife", { active = function() if not f.noCamp then return f.camp end end,
        isInside = function(value, kind)
            if not value or kind == "parking" or (f.noMarkedReturn and value == f.camp.core) then return false end
            local x, y, z = SC.GameplayUtil.position(value)
            local here = x and z == 0 and x >= f.area.x1 and x <= f.area.x2 and y >= f.area.y1 and y <= f.area.y2
            return here == true, here and f.area or nil
        end,
        withinWorkReach = function() return true end,
        trapLine = function() return f.trapLine end,
        depositStorageRows = function() return {} end,
        storageRows = function() return {} end })
    set(SC, "Registry", { byId = function(id) return id == f.actor.id and f.records[1] or nil end,
        isValidId = function(id) return type(id) == "string" and #id > 0 and #id <= 128 end,
        isActive = function(value, id) return value == f.actor and id == f.actor.id end,
        idOf = function(value) return value.id end, byActor = function(value) return value == f.actor and f.records[1] or nil end })
    set(SC, "ViewSession", { blockedFor = function() return false end,
        claim = function(_, value)
            f.viewClaims = f.viewClaims + 1
            f.slot = value
            return true, value
        end,
        owner = function() return f.slot and "expedition" end, released = release,
        slotSqlId = function() return 2 end, rememberSlotSqlId = function() end })
    set(SC, "Persistence", { restoreStatus = function() return true end,
        commitRemoteArrival = function() return true end, abortRemoteArrival = function() return true end,
        completeRemoteArrival = function() return true end, refreshCampReturnCheckpoint = function() return true end })
    set(SC, "Commands", { peek = function() return { order = "follow", commandSerial = 1 } end,
        stayAtExpeditionCamp = function() return true end,
        resumeBaseDutyIfUnchanged = function() return true end })
    set(SC, "Senses", { cached = function() return { valid = true, time = f.now, threatCount = 0 } end })
    set(SC, "Vehicle", { isNativeSeated = function() return false end, loadedBySqlId = function() return nil end,
        boardingSquares = function() return { point(102, 101) } end, prepareDriverKeyReset = function() return true end })
    set(SC, "Driving", { release = function() return true end })
    set(SC, "NativeActions", { workKind = function() return nil end, cancelWork = function() return true end })
    set(SC, "BaseWatch", nil)
    set(SC, "Logistics", { roleMinimums = function() return {} end,
        update = function(value) value.data.LF_FieldReturnCleanup = nil return true, "load_balanced" end })
    set(SC, "Guidance", nil)
    set(SC, "Dialogue", { say = function() return true end })
    set(SC, "ExpeditionNotes", nil)
    local U = SC.GameplayUtil
    set(U, "nowMs", function() return f.now end)
    set(U, "nameOf", function(value) return value.name end)
    set(U, "idOf", function(value) return value.id end)
    set(U, "canSee", function() return true end)
    set(U, "isDead", function(value) return value.dead == true end)
    set(U, "gridSquare", function(x, y, z)
        if f.loadForest and x == f.forest.anchor.x and y == f.forest.anchor.y and z == 0 then return point(x, y) end
    end)
    set(U, "inventoryItems", function() return {} end)
    set(U, "inventoryItemsDeep", function() return {} end)
    set(SC, "Forage", { available = function() return true end })
    set(SC, "ForagerWork", { DAY_END = 20, fieldOpen = function() return true end,
        gameHour = function() return f.hour end })
    set(SC.ExpeditionForests, "preview", function()
        if f.noForest then return nil, "no_reachable_forest" end
        return { candidates = { f.forest } }
    end)
    set(SC.ExpeditionPlaces, "targetableById", function(_, _, _, id)
        if id == f.place.id then return f.place end
        return nil, "place_no_longer_selectable"
    end)
    set(SC.ExpeditionPlaces, "atPoint", function() return f.place end)
    set(SC.ExpeditionPlaces, "plannedApproach", function(place) return place.anchor end)
    set(SC.ExpeditionTargets, "known", function() return true end)
    set(SC.Fishing, "bankById", function(_, id)
        if id == f.bank.id then return f.bank end return nil, "fishing_bank_unavailable"
    end)
    set(SC.Fishing, "bankNearPoint", function() return f.bank end)
    set(SC.Fishing, "checkGear", function() return f.gear ~= false, "fishing_bait_missing" end)
    set(SC, "FuelStations", { candidates = function()
        if f.noFuelSite then return nil, "fuel_station_missing" end
        return { f.fuel }
    end, atPoint = function() return f.fuel end, reset = function() end })
    set(SC.ExpeditionCar, "preflight", function(_, _, _, destination)
        return { vehicle = f.car, zone = f.bay, departure = point(101, 100),
            entry = point(101, 100), exit = f.carStop or destination, sqlId = 42,
            seats = 2, script = "Base.CarNormal", heading = 1, fuel = 20, fuelRequired = 1 }
    end)
    set(SC.ExpeditionCar, "campReturnReady", function() return true end)
    set(SC.TrapLineWork, "deliver", function() return true, "trap_line_delivered", true end)
    local camp = SC.HomeTrip.captureCamp(f.camp)
    assert(camp)
    f.home = camp
    function f.reset()
        if SC.Expedition.current() then assert(SC.Expedition.prepareReset()) end
        assert(SC.Expedition.reset())
        f.actor.x, f.player.x, f.slot, f.loadForest, f.trapLine = 101, 100, nil, nil, nil
        f.carStop, f.gear, f.noCamp, f.hour = nil, nil, nil, 36
        f.noForest, f.noFuelSite, f.noMarkedReturn, f.viewClaims = nil, nil, nil, 0
    end
    return f
end

local function targets(f)
    return {
        scout = { version = 1, kind = "scout", id = f.place.id, label = f.place.label, anchor = copy(f.place.anchor) },
        search = { version = 1, kind = "search", id = f.place.id, label = f.place.label, anchor = copy(f.place.anchor) },
        fish = { version = 1, kind = "fish", id = f.bank.id, label = f.bank.label, anchor = copy(f.bank.anchor) },
        wood = { version = 1, kind = "wood", id = "wood:300:100", label = "Woodland", anchor = copy(f.forest.anchor),
            workBounds = { x1 = 268, y1 = 68, x2 = 332, y2 = 132, z = 0 } },
        fuel = { version = 1, kind = "fuel", id = f.fuel.id, label = f.fuel.label, anchor = copy(f.fuel.anchor) },
    }
end

local function planFor(f, kind)
    local SC = LivingFellows
    local plan = { kind = kind, travelMode = "straight", destination = point(140, 100),
        doctrine = "stealth", turnHomeAfterHours = 4,
        repeatSelection = { group = "alpha", placeId = f.place.id, label = f.place.label } }
    if kind == "scout" or kind == "search" then plan.site = copy(f.place) end
    if kind == "search" then plan.request = { category = "food", quantity = 2 } end
    if kind == "fishing" then plan.kind, plan.request = "search", { category = "fish", quantity = 2 } end
    if kind == "wood" then
        plan.wood = assert(SC.ExpeditionWood.createState({ mode = "count", quantity = 12 }))
        plan.wood.sites, plan.wood.siteIndex = { copy(f.forest) }, 1
        plan.destination = copy(f.forest.anchor)
    elseif kind == "fuel" then
        plan.fuel = assert(SC.ExpeditionFuel.create({ mode = "count", quantity = 2 }, { copy(f.fuel) }, false))
        plan.travelMode, plan.vehicleSqlId, plan.parkingZoneId = "drive", 42, f.bay.id
    elseif kind == "trap_line" or kind == "forage" then
        plan.kind, plan.destination = "search", copy(f.forest.anchor)
        if kind == "trap_line" then
            plan.request = { category = "trap_line", quantity = 4 }
            plan.trapLine = { id = "camp:matrix:trapline:300:100", anchor = copy(f.forest.anchor),
                sites = {}, mode = "set", phase = "preparing" }
        else
            plan.request = { category = "forage", quantity = SC.ForageExpedition.MAX_CARGO, focus = "food" }
            plan.forage = { site = copy(f.forest), focus = "food" }
        end
    elseif kind == "home" then
        f.actor.x = 140
        plan.destination, plan.home = copy(f.camp.core), { camp = copy(f.home) }
        plan.turnHomeAfterHours, plan.restockBaseDuty = nil, true
    end
    return plan
end

local function deliveryRows(f, replaceable, count, settled)
    local I = LivingFellows.ExpeditionIntegration
    local rows = {}
    for index = 1, count or 32 do
        rows[index] = { version = 1, tripId = "pending:" .. index, baseId = f.camp.id,
            campHandoff = not replaceable or nil, restock = true, requested = 1, items = {},
            members = { { id = f.actor.id, name = f.actor.name, commandSerial = 1,
                restockIndex = 1, dutyDone = index == settled, shortages = {} } } }
        assert(I.valid(rows[index]))
    end
    return rows
end

local function fillQueue(f, replaceable, count, settled)
    local E = LivingFellows.Expedition
    assert(E.restore({ schema = 2, state = "idle", slotSqlId = 2,
        deliveries = deliveryRows(f, replaceable, count, settled) }))
end

local function acceptedPlan(E)
    local active = E.current().scout
    local saved = E.export()
    assert(active.tripType and active.tripType == LivingFellows.ExpeditionKinds.of(active),
        "dispatch must keep the derived trip type")
    assert(saved.scout.tripType == nil, "the trip type cache must stay out of saves")
    return { schema = saved.schema, scout = saved.scout, repeatPlan = saved.repeatPlan,
        returnCamp = saved.returnCamp, deliveryCount = #saved.deliveries }
end

local function checkDeparture(event, active, kind, records)
    assert(event and active and event.trip == active.radioSession and event.kind == kind
        and getmetatable(event) == nil and getmetatable(event.members) == nil
        and #event.members == #records, kind .. " has no plain departure event for its committed trip")
    for index, record in ipairs(records) do
        assert(event.members[index] == record.id, kind .. " departure lost its member order")
    end
    event.members[1] = "mutated"
    assert(active.roster[1].id == records[1].id, kind .. " exposed the trip roster")
end

local function direct(f, kind, key, change)
    local E = LivingFellows.Expedition
    f.reset()
    local plan = planFor(f, kind)
    if change then change(plan) end
    local ok, value = E.start(f.records, plan)
    M.emit("starting", "direct/" .. kind .. "/" .. key, ok,
        ok and acceptedPlan(E) or value)
    return ok, value
end

local function frontDoor(f, kind, options, selection, mode)
    local E = LivingFellows.Expedition
    if kind == "scout" or kind == "search" then
        return E.startAtPlace(f.records, selection or f.place.id, kind, options)
    elseif kind == "fishing" then return E.startAtFishingBank(f.records, selection or f.bank.id, options)
    elseif kind == "forage" then return E.startForage(f.records, options)
    elseif kind == "trap_line" then return E.startTrapLine(f.records, mode or "set", selection or f.forest.id, options)
    elseif kind == "wood" then return E.startWoodCollection(f.records, options)
    elseif kind == "fuel" then return E.startFuelCollection(f.records, options) end
    return E.startHome(f.records, options)
end

local function optionsFor(f, kind)
    local SC = LivingFellows
    local options = planFor(f, kind)
    options.expectedSiteId = f.forest.id
    if kind == "forage" then options.focus = "food" end
    if kind == "wood" then options.request = SC.ExpeditionWood.normalizeRequest({ mode = "count", quantity = 12 }) end
    if kind == "fuel" then options.request = SC.ExpeditionFuel.normalizeRequest({ mode = "count", quantity = 2 }) end
    return options
end

local queueReasons = {
    scout = "return_delivery_queue_full",
    search = "return_delivery_queue_full",
    fishing = "return_delivery_queue_full",
    wood = "wood_delivery_queue_full",
    fuel = "fuel_delivery_queue_full",
}
local queueKinds = { "scout", "search", "fishing", "wood", "fuel" }

local function sameSavedValue(left, right)
    if left == right then return true end
    if type(left) ~= "table" or type(right) ~= "table" then return false end
    for key, value in pairs(left) do
        if not sameSavedValue(value, right[key]) then return false end
    end
    for key in pairs(right) do
        if left[key] == nil then return false end
    end
    return true
end

function M.queueCapacity()
    local E = LivingFellows.Expedition
    M.withOverrides(function(set)
        local f = world(set)
        local function assertRefusal(kind, replaceable, public)
            f.reset()
            fillQueue(f, replaceable)
            local before = E.export()
            local ok, why
            if public then
                ok, why = frontDoor(f, kind, optionsFor(f, kind))
            else
                ok, why = E.start(f.records, planFor(f, kind))
            end
            local path = (public and "public " or "direct ") .. kind
            assert(ok == false and why == queueReasons[kind], path .. " accepted or misreported a full delivery queue")
            assert(E.current() == nil and f.viewClaims == 0 and f.slot == nil, path .. " reserved the view")
            assert(sameSavedValue(before, E.export()), path .. " changed the pending deliveries")
        end
        for _, kind in ipairs(queueKinds) do
            assertRefusal(kind, false, false)
            assertRefusal(kind, false, true)
            assertRefusal(kind, true, false)
            assertRefusal(kind, true, true)
            f.reset()
            fillQueue(f, false, 31)
            local ok, value = frontDoor(f, kind, optionsFor(f, kind))
            assert(ok and f.viewClaims == 1 and #E.export().deliveries == 31,
                kind .. " could not use the last available delivery slot: " .. tostring(value))
        end
        f.reset()
        fillQueue(f, false, 32, 32)
        assert(E.start(f.records, planFor(f, "search")) and #E.export().deliveries == 31,
            "a settled receipt should free a slot before dispatch")
        f.reset()
        fillQueue(f, true)
        assert(frontDoor(f, "home", optionsFor(f, "home")), "Send Home still accepts a replaceable receipt")
        f.reset()
        fillQueue(f, true)
        f.noMarkedReturn = true
        assert(frontDoor(f, "search", optionsFor(f, "search")),
            "an ordinary rendezvous may replace an ordinary receipt")
        f.reset()
    end)
end

local function startRows(f)
    local SC, E = LivingFellows, LivingFellows.Expedition
    local map = targets(f)
    local count, departure, committed, woodTripAtCommit = 0
    SC.Lifecycle.on("trip.departed", "event-start-matrix", function(event)
        count, departure, committed = count + 1, event, E.current()
        local wood = committed and committed.scout and committed.scout.wood
        woodTripAtCommit = wood and wood.tripId
    end)
    local block = { forage = "forage", trap_line = "trapLine", wood = "wood", fuel = "fuel", home = "home" }
    for _, kind in ipairs(tripTypes) do
        local before = count
        local accepted, active = direct(f, kind, "valid")
        assert(accepted and count == before + 1 and committed == active,
            kind .. " direct start must publish exactly once after commit")
        checkDeparture(departure, active, kind, f.records)
        direct(f, kind, "full_queue", function() fillQueue(f) end)
        direct(f, kind, "wrong_map_kind", function(plan) plan.mapTarget = copy(kind == "scout" and map.search or map.scout) end)
        direct(f, kind, "invalid_travel_mode", function(plan) plan.travelMode = "flight" end)
        direct(f, kind, "wrong_category", function(plan) plan.request = { category = "wrong", quantity = 2 } end)
        direct(f, kind, "extra_search_request", function(plan) plan.request = { category = "food", quantity = 2 } end)
        if block[kind] then
            direct(f, kind, "missing_data", function(plan) plan[block[kind]] = nil end)
            direct(f, kind, "invalid_data", function(plan) plan[block[kind]] = { version = -1 } end)
        else
            direct(f, kind, "missing_data", function(plan) plan.request = nil end)
            direct(f, kind, "extra_wood_data", function(plan) plan.wood = { invalid = true } end)
        end
        if kind ~= "home" then
            direct(f, kind, "wrong_trip_block", function(plan) plan.home = { invalid = true } end)
        end
        local function launch(key, edit)
            f.reset()
            local options = optionsFor(f, kind)
            local selection, mode
            if edit then selection, mode = edit(options) end
            local before = count
            local ok, value = frontDoor(f, kind, options, selection, mode)
            assert(count == before + (ok and 1 or 0), kind .. "/" .. key .. " departure count is wrong")
            if ok then
                assert(committed == value, kind .. "/" .. key .. " published before committing")
                checkDeparture(departure, value, kind, f.records)
                if kind == "wood" then
                    assert(woodTripAtCommit == departure.trip,
                        "the wood front door stamps the trip before listeners run")
                end
            end
            M.emit("starting", "front/" .. kind .. "/" .. key, ok, ok and acceptedPlan(E) or value)
            return ok
        end
        assert(launch("valid"))
        launch("full_queue", function() fillQueue(f) end)
        launch("invalid_travel_mode", function(options) options.travelMode = "flight" end)
        launch("wrong_map_kind", function(options) options.mapTarget = copy(kind == "scout" and map.search or map.scout) end)
        launch("wrong_category", function(options) options.request = { category = "wrong", quantity = 2 } end)
        launch("missing_data", function(options)
            if kind == "home" then options.home = nil end
            if kind == "forage" then options.expectedSiteId = "other-site" end
            if kind == "wood" then f.noForest = true end
            if kind == "fuel" then f.noFuelSite = true end
            if kind == "trap_line" then return nil, "check" end
            return "missing"
        end)
        if kind == "trap_line" then
            assert(launch("check_valid", function()
                f.trapLine = { id = "camp:matrix:trapline:300:100", anchor = copy(f.forest.anchor),
                    sites = { { id = "trap:1", x = 300, y = 100, z = 0 } } }
                return nil, "check"
            end))
            launch("area_loaded", function() f.loadForest = true end)
        end
    end
    for _, edge in ipairs({ { "under_minimum", 0.249 }, { "minimum", 0.25 }, { "maximum", 24 }, { "over_maximum", 24.001 } }) do
        direct(f, "scout", "hours_" .. edge[1], function(plan) plan.turnHomeAfterHours = edge[2] end)
    end
    for _, edge in ipairs({ { "below", 1 }, { "minimum", 2 }, { "maximum", 8 }, { "above", 9 }, { "fraction", 5.5 } }) do
        direct(f, "search", "radius_" .. edge[1], function(plan) plan.radius = edge[2] end)
    end
    for _, kind in ipairs({ "scout", "search", "fishing", "forage", "trap_line", "wood", "fuel", "home" }) do
        direct(f, kind, "no_camp", function() f.noCamp = true end)
    end
    direct(f, "home", "replaceable_full_queue", function() fillQueue(f, true) end)
    for _, kind in ipairs(queueKinds) do
        f.reset()
        local accepted, launched = frontDoor(f, kind, optionsFor(f, kind))
        assert(accepted)
        if launched.scout.vehicle then launched.scout.vehicle.seats = { [f.actor.id] = 0 } end
        local saved = E.export()
        f.reset()
        -- Older builds could dispatch with every delivery slot already occupied.
        saved.deliveries = deliveryRows(f)
        local before = count
        local restored, issue = E.restore(saved)
        assert(restored, kind .. " full-queue save could not reload: " .. tostring(issue))
        assert(count == before, kind .. " restored an already-departed trip and published departure again")
        local active = E.current()
        active.restoring, active.technicalIssue = nil, nil
        active.leader.actor, active.members[f.actor], f.slot = f.actor, true, f.actor
        active.scout.phase = "awaiting_player"
        if active.scout.vehicle then active.scout.vehicle.state, active.scout.vehicle.leg = "home_wait", "home" end
        active.integration = SC.ExpeditionIntegration.create(active)
        local okay, reason = E.finishAtPlayer(f.player, active.returnCamp,
            { companions = { [f.actor.id] = { position = point(101, 100) } } })
        M.emit("starting", "return/" .. kind .. "/full_queue_after_launch", okay, reason)
    end
    local function checkMalformedFuelMap(fuel)
        f.reset()
        local plan = planFor(f, "fuel")
        plan.fuel, plan.mapTarget = fuel, copy(map.fuel)
        local called, accepted, reason = pcall(E.start, f.records, plan)
        assert(called and accepted == false and reason == "invalid_scout_plan",
            "malformed Fuel map plan must be refused as invalid_scout_plan")
        assert(E.current() == nil and f.slot == nil, "invalid Fuel map plan must not claim a view or start a trip")
        return called, accepted, reason
    end
    M.emit("starting", "direct/fuel/map_target_missing_data", checkMalformedFuelMap(nil))
    checkMalformedFuelMap(false)
    checkMalformedFuelMap({})
    checkMalformedFuelMap({ sites = false })
    checkMalformedFuelMap({ sites = {} })
    checkMalformedFuelMap({ sites = { false } })
    f.reset()
    local fuelMapPlan = planFor(f, "fuel")
    fuelMapPlan.mapTarget = copy(map.fuel)
    fuelMapPlan.fuel.sites[1].id = "different-station"
    local started, reason = E.start(f.records, fuelMapPlan)
    assert(started == false and reason == "map_target_changed", "changed Fuel map target must still be refused")
    assert(E.current() == nil and f.slot == nil, "changed Fuel map target must not start a trip")
    fuelMapPlan.fuel.sites[1].id = map.fuel.id
    assert(E.start(f.records, fuelMapPlan), "valid matching Fuel map plan must still start")
    direct(f, "forage", "focus_mismatch", function(plan) plan.request.focus = "medicinal" end)
    direct(f, "trap_line", "quantity_mismatch", function(plan) plan.request.quantity = 3 end)
    direct(f, "trap_line", "phase_mismatch", function(plan) plan.trapLine.phase = "working" end)
    direct(f, "fishing", "missing_bait", function() f.gear = false end)
    direct(f, "scout", "minimum_distance", function(plan) plan.destination.x = 121 end)
    direct(f, "search", "minimum_distance", function(plan) plan.destination.x = 109 end)
end

local function checkLegacyTrapLineDebrief(f, debrief)
    local SC = LivingFellows
    local E, I, notes = SC.Expedition, SC.ExpeditionIntegration, f.notes
    local pending = copy(debrief.integration)
    pending.tripId = "legacy:trap:pending"
    pending.trapLine.phase = "returning"
    pending.trapLine.sites[1] = { id = "legacy:trap:site", x = 300, y = 100, z = 0 }
    assert(I.valid(pending), "legacy Trap Line delivery fixture must be valid")
    local legacy = copy(debrief)
    legacy.trapLine, legacy.integration = nil, copy(pending)
    legacy.notesReceipt = { tripId = pending.tripId, leader = f.actor.name, observations = {
        { task = "trap_set", status = "worked", at = point(300, 100), siteId = "legacy:trap:site" } } }
    local idle = { schema = 2, state = "idle", slotSqlId = 2, deliveries = { copy(pending) }, debrief = legacy }
    local idleWithBadDestination = copy(idle)
    idleWithBadDestination.debrief.destination = nil
    local idleWithBadLine = copy(idle)
    idleWithBadLine.debrief.trapLine = { phase = "wrong" }

    local function checkRecoveredDelivery(saved)
        local report = E.lastDebrief()
        assert(report == nil and saved.debrief == nil, "incomplete legacy Trap Line debrief must be discarded")
        assert(#saved.deliveries == 1 and saved.deliveries[1].tripId == pending.tripId
            and saved.deliveries[1].trapLine.sites[1].id == "legacy:trap:site"
            and E.trapLineMarkerLive(pending.trapLine.id),
            "dropping an old debrief must preserve independent Trap Line cargo recovery")
    end

    M.withOverrides(function(set)
        local priorNotes = notes.export()
        set(SC, "ExpeditionNotes", notes)
        f.reset()
        assert(not E.restore(idleWithBadDestination), "legacy exception must not accept an invalid destination")
        assert(not E.restore(idleWithBadLine), "legacy exception must not accept an invalid present Trap Line block")
        local complete = copy(idle)
        complete.debrief = debrief
        assert(E.restore(complete))
        assert(E.lastDebrief() and E.lastDebrief().trapLine, "complete Trap Line debrief must remain visible")

        f.reset()
        assert(E.restore(idle), "idle save must load despite an incomplete legacy Trap Line debrief")
        local restoredIdle = assert(E.export())
        assert(restoredIdle.schema == 2 and restoredIdle.slotSqlId == idle.slotSqlId)
        checkRecoveredDelivery(restoredIdle)
        local note = notes.get("trap:legacy:trap:site")
        assert(note and note.tripId == pending.tripId, "legacy map receipt must still be published")

        f.reset()
        local started, active = E.start(f.records, planFor(f, "search"))
        assert(started)
        active.integration = assert(I.create(active))
        local activeSave = E.export()
        activeSave.debrief, activeSave.deliveries = legacy, { copy(pending) }
        f.reset()
        assert(E.restore(activeSave), "active save must load despite an incomplete legacy Trap Line debrief")
        local restoredActive = assert(E.export())
        assert(restoredActive.radioSession == activeSave.radioSession and restoredActive.scout.kind == "search"
            and restoredActive.integration and restoredActive.integration.tripId == activeSave.integration.tripId,
            "dropping an old debrief must preserve the current expedition and its integration")
        checkRecoveredDelivery(restoredActive)
        assert(notes.restore(priorNotes))
        f.reset()
    end)
end

local function finishRows(f, kind, mission)
    local SC, E = LivingFellows, LivingFellows.Expedition
    local validates = assert(SC_TEST_CAPTURED_LOCALS.SCExpedition.validDebrief)
    local scout = mission.scout
    local okay, reason = E.finishAtPlayer(f.player)
    M.emit("plans_and_links", "finish/" .. kind .. "/premature", okay, reason)
    f.actor.x = 101
    if scout.home then
        scout.home.recalling, scout.home.recallPoint = true, copy(f.camp.core)
        okay, reason = E.finishAtPlayer(f.player)
    else
        scout.phase = "awaiting_player"
        if scout.vehicle then scout.vehicle.state = "home_wait" end
        local saved = { companions = { [f.actor.id] = { position = point(101, 100) } } }
        okay, reason = E.finishAtPlayer(f.player, mission.returnCamp, saved)
    end
    local debrief = E.lastDebrief()
    M.emit("plans_and_links", "finish/" .. kind .. "/assembled", okay, reason, debrief)
    assert(okay, kind .. " finish: " .. tostring(reason))
    assert(debrief and validates(debrief), kind .. " invalid finished report")
    M.emit("plans_and_links", "debrief/" .. kind .. "/valid", validates(debrief))
    local invalid = copy(debrief)
    if kind == "home" then invalid.camp = nil else invalid.destination = nil end
    M.emit("plans_and_links", "debrief/" .. kind .. "/missing_context", validates(invalid))
    if kind == "trap_line" or kind == "forage" then
        local bad = copy(debrief)
        bad[kind == "trap_line" and "trapLine" or "forage"] = nil
        local accepted = validates(bad)
        M.emit("plans_and_links", "debrief/" .. kind .. "/missing_work_block", accepted)
        if kind == "trap_line" then
            assert(not accepted, "Trap Line debrief requires its work record")
            checkLegacyTrapLineDebrief(f, debrief)
        end
    end
end

local function linkRows(f)
    local SC, E, I, T = LivingFellows, LivingFellows.Expedition, LivingFellows.ExpeditionIntegration, LivingFellows.ExpeditionTargets
    local map = targets(f)
    local mapKinds = { "scout", "search", "fish", "wood", "fuel" }
    for _, kind in ipairs(tripTypes) do
        f.reset()
        local plan = planFor(f, kind)
        local okay, mission = E.start(f.records, plan)
        assert(okay, kind .. ": " .. tostring(mission))
        local scout = mission.scout
        M.emit("plans_and_links", "repeat/" .. kind .. "/accept", E._acceptRepeatPlan(mission, plan))
        local repeatPlan = { version = 1, tripId = "matrix-repeat", group = "alpha", crew = { f.actor.id }, leaderId = f.actor.id,
            kind = kind == "fishing" and "fish" or kind, intent = "place", placeId = f.place.id,
            travelMode = scout.travelMode, parkingZoneId = plan.parkingZoneId, vehicleSqlId = plan.vehicleSqlId,
            request = copy(plan.request or plan.wood and plan.wood.request or plan.fuel and plan.fuel.request),
            hours = 4, restock = false, doctrine = "stealth" }
        if kind == "wood" or kind == "fuel" or kind == "forage" then repeatPlan.intent = "automatic" end
        M.emit("plans_and_links", "repeat/" .. kind .. "/copy", E.copyRepeatPlan(repeatPlan, "matrix-repeat"))
        M.emit("plans_and_links", "repeat/" .. kind .. "/wrong_session", E.copyRepeatPlan(repeatPlan, "other-trip"))
        local wrongCategory = copy(repeatPlan)
        wrongCategory.request = { category = "wrong", quantity = 2 }
        M.emit("plans_and_links", "repeat/" .. kind .. "/wrong_category", E.copyRepeatPlan(wrongCategory))
        local wrongMap = copy(repeatPlan)
        wrongMap.intent, wrongMap.target = "map", copy(kind == "scout" and map.search or map.scout)
        M.emit("plans_and_links", "repeat/" .. kind .. "/wrong_map_kind", E.copyRepeatPlan(wrongMap))
        if kind == "trap_line" then
            local disguised = copy(repeatPlan)
            disguised.kind = "search"
            M.emit("plans_and_links", "repeat/trap_line/copy_as_search", E.copyRepeatPlan(disguised))
        end
        if kind == "fuel" then
            scout.fuel.selected, scout.fuel.workerId = true, f.actor.id
            scout.fuel.acquisitions[1] = { id = "matrix-fuel-can", nativeId = 72, itemType = "Base.PetrolCan",
                memberId = f.actor.id, startAmount = 0, amount = 2, capacity = 10 }
        end
        local matched = {}
        for _, mapKind in ipairs(mapKinds) do
            assert(T.valid(map[mapKind]), "bad fixture target " .. mapKind)
            matched[mapKind] = T.matchesMission(map[mapKind], scout)
        end
        M.emit("plans_and_links", "targets/" .. kind .. "/all_target_kinds", matched)
        local mismatched = copy(scout)
        mismatched.site = { id = "1:1:2:2" }
        M.emit("plans_and_links", "targets/" .. kind .. "/different_site", T.matchesMission(map.scout, mismatched),
            T.matchesMission(map.search, mismatched))
        if kind == "fishing" then
            mismatched.site = copy(f.place)
            M.emit("plans_and_links", "targets/fishing/generic_search_with_matching_site", T.matchesMission(map.search, mismatched))
        end
        if scout.trapLine then scout.trapLine.phase = "returning" end
        local record = I.create(mission)
        assert(record and I.valid(record), "invalid integration fixture " .. kind)
        mission.integration = record
        M.emit("plans_and_links", "integration/" .. kind .. "/create", record)
        M.emit("plans_and_links", "integration/" .. kind .. "/valid", I.valid(record))
        local invalid = copy(record)
        invalid.tripId = ""
        M.emit("plans_and_links", "integration/" .. kind .. "/missing_trip_id", I.valid(invalid))
        if kind == "search" then
            local unknown = copy(record)
            unknown.kind = "other"
            M.emit("plans_and_links", "integration/search/unknown_kind", I.valid(unknown))
        end
        f.actor.x = 101
        local updated, detail = I.update(record, f.actor)
        M.emit("plans_and_links", "integration/" .. kind .. "/update", updated, detail, record)
        finishRows(f, kind, mission)
    end
end

local function checkReentrantReturn(f)
    local SC, E = LivingFellows, LivingFellows.Expedition
    local armed, accepted, result, original, reset = true
    SC.Lifecycle.on("trip.departed", "event-reenter-matrix", function()
        if not armed then return end
        original = E.current()
        f.slot = nil  -- Native release has committed before publication.
        accepted, result = E._publishReturn(nil, 2)
        armed = false
    end)
    SC.Lifecycle.on("trip.returned", "event-reenter-matrix", function()
        if armed then reset = E.reset() end
    end)
    local started, trip = E.start(f.records, planFor(f, "scout"))
    assert(started and original and trip == original and E.current() == nil,
        "a reentrant listener ending a new trip cannot change the outer start result")
    assert(accepted and result == "returned" and reset,
        "a reentrant listener resetting a returned trip cannot change the outer completion result")
end

function M.plans()
    M.withOverrides(function(set)
        local f = world(set)
        startRows(f)
        linkRows(f)
        f.reset()
        checkReentrantReturn(f)
        f.reset()
    end)
    M.queueCapacity()
end
