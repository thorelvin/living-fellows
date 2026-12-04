-- SPDX-License-Identifier: MIT
-- The expedition owns travel. A forest visit operates on the exact stock
-- traps and supplies it can verify on loaded squares.
local SC = LivingFellows
local Work = {}
SC.TrapLineWork = Work

local SITE_LIMIT, RADIUS, SCAN_BUDGET = 4, 8, 24
local CHECK_CARGO_ROOM = 1
local forest = { Forest = true, DeepForest = true }
local offsets = { {-1, 0}, {0, -1}, {1, 0}, {0, 1} }
local stateByActor = setmetatable({}, { __mode = "k" })
local candidates = {}
for x = -RADIUS, RADIUS do
    for y = -RADIUS, RADIUS do
        candidates[#candidates + 1] = { x = x, y = y, distance = x*x + y*y }
    end
end
table.sort(candidates, function(a, b)
    if a.distance ~= b.distance then return a.distance < b.distance end
    if a.x ~= b.x then return a.x < b.x end
    return a.y < b.y
end)

local function U() return SC.GameplayUtil end
local function Life() return SC.BaseLife end
local function Stock() return SC.TrapperWork.field end
local function read(object, method, ...) return (U().call(object, method, ...)) end
local function tile(at) return U().gridSquare(at.x, at.y, at.z) end
local function siteKey(at) return U().squareKey(at) end
local function items(actor) return Stock().carriedItems(actor) end

local function owns(actor, line, mission, worker)
    return mission.leader and mission.leader.actor == actor and mission.leader.id == worker
        and mission.scout and mission.scout.trapLine == line and U().idOf(actor) == worker
end

local function stateFor(actor, line, mission)
    local state = stateByActor[actor]
    if not state or state.line ~= line or state.mission ~= mission then
        state = { line = line, mission = mission, worker = U().idOf(actor), fieldVisit = true,
            jobId = "trap-line:" .. tostring(mission.radioSession), visited = {}, scan = 1 }
        stateByActor[actor] = state
    end
    return state
end

local function activeHome(mission)
    local base = Life().active()
    return base and base.id == mission.homeBaseId
end

local function cargo(actor, line, kind)
    local result = {}
    for _, item in ipairs(items(actor)) do
        local receipt = Stock().itemCarry(line, item)
        if receipt and receipt.kind == kind then result[#result + 1] = item end
    end
    return result
end

function Work.reserved(item, data)
    data = data or U().modData(item)
    local receipt = data and data[Stock().carryMarker]
    local id = type(receipt) == "table" and receipt.base
    if type(id) ~= "string" or not id:find(":trapline:", 1, true) then return false end
    local expedition = SC.ExpeditionPrototype
    if not expedition or not expedition.trapLineMarkerLive then return true end
    return expedition.trapLineMarkerLive(id) ~= false
end

function Work.restoreSavedBait()
    local line = Life().trapLine()
    local restored = 0
    -- Build 42 saves trapBait, but normally derives bait when its IsoObject
    -- streams in. Remote lines can remain unloaded throughout this session.
    for _, site in ipairs(line and line.sites or {}) do
        local row = Stock().systemRow(STrapSystem, site)
        if row and type(site.trapType) == "string" and row.trapType == site.trapType
            and not row.destroyed and row.bait == nil
            and type(row.trapBait) == "string" and row.trapBait ~= "" and not tile(site) then
            row.bait = row.trapBait
            restored = restored + 1
        end
    end
    return restored
end

local function findSite(line, at)
    local key = siteKey(at)
    for _, site in ipairs(line.sites) do
        if siteKey(site) == key then return site end
    end
end

local function remember(line, at, kind)
    local site = findSite(line, at)
    if site and site.trapType == kind then return true end
    if not site and #line.sites >= SITE_LIMIT then return false end
    local inserted = site == nil
    local was = site and site.trapType
    if inserted then
        site = { x = at.x, y = at.y, z = at.z }
        line.sites[#line.sites + 1] = site
    end
    site.trapType = kind
    if Life().setTrapLine(line) == true then return true end
    site.trapType = was
    if inserted then line.sites[#line.sites] = nil end
    return false
end

local function knownKinds(line, traps)
    local result, seen = {}, {}
    local function include(kind)
        if kind and not seen[kind] and Stock().trapKind(kind) then
            seen[kind] = true
            result[#result + 1] = kind
        end
    end
    for _, trap in ipairs(traps) do include(U().itemType(trap)) end
    for _, site in ipairs(line.sites) do
        local native = Stock().systemRow(STrapSystem, site)
        include(native and native.trapType or site.trapType)
    end
    return result
end

local function missingTraps(line)
    if line.mode == "set" then return SITE_LIMIT - #line.sites end
    local missing = 0
    for _, site in ipairs(line.sites) do
        local native = Stock().systemRow(STrapSystem, site)
        if not native or native.destroyed then missing = missing + 1 end
    end
    return missing
end

local function selectBait(kinds, carried)
    local chosen, leastSupplied, oldest = nil, math.huge, -math.huge
    for _, kind in ipairs(kinds) do
        local bait = Stock().baitStock(kind, nil, forest)
        if bait then
            local supplied = 0
            for _, item in ipairs(carried) do
                if Stock().usableBait(item, kind, nil, forest) then supplied = supplied + 1 end
            end
            local age = (tonumber(read(bait.item, "getAge")) or 0)
                / math.max(1, tonumber(read(bait.item, "getOffAge")) or 1)
            if supplied < leastSupplied or supplied == leastSupplied and age > oldest then
                chosen, leastSupplied, oldest = { stock = bait, kind = kind }, supplied, age
            end
        end
    end
    return chosen
end

local function knifeCarried(actor)
    for _, item in ipairs(items(actor)) do
        if Stock().knife(item) then return item end
    end
end

local function roomFor(actor, item, reservedWeight)
    local weight, capacity = U().carryLoad(actor)
    local _, physical = U().inventoryLoad(actor)
    return capacity > 0 and physical > 0
        and weight + U().itemWeight(item) + reservedWeight <= math.min(capacity, physical) + 0.000001
end

local function takeKnife(actor, state, line, mission)
    local reserve = state.returning and 0 or CHECK_CARGO_ROOM
    local selected = Stock().stock("tools", function(item, row)
        return Stock().knife(item) and Life().availableCountExact(row, U().itemType(item)) > 0
            and roomFor(actor, item, reserve)
    end)
    if not selected then return false, "trap_line_knife_missing" end
    return Stock().take(actor, state, line, line.anchor, "knife", selected, function(item)
        return activeHome(mission) and owns(actor, line, mission, state.worker) and Stock().knife(item)
            and roomFor(actor, item, reserve)
    end)
end

function Work.prepare(actor, line, mission)
    local state = stateFor(actor, line, mission)
    if not activeHome(mission) or not owns(actor, line, mission, state.worker) then
        return false, "trap_line_camp_changed"
    end
    local traps, baits = cargo(actor, line, "trap"), cargo(actor, line, "bait")
    local missing = missingTraps(line)
    local reserve = line.mode == "check" and CHECK_CARGO_ROOM or 0
    local capacityBlocked = false
    if #traps < missing then
        local checked = {}
        local function eligible(item, row)
            local kind = U().itemType(item)
            if not Stock().trapKind(kind) or Life().availableCountExact(row, kind) < 1 then return false end
            local baitWeight
            for _, bait in ipairs(baits) do
                if Stock().usableBait(bait, kind, nil, forest) then baitWeight = 0; break end
            end
            if baitWeight == nil then
                if checked[kind] == nil then checked[kind] = Stock().baitStock(kind, nil, forest) or false end
                if not checked[kind] then return false end
                baitWeight = U().itemWeight(checked[kind].item)
            end
            local fits = roomFor(actor, item, reserve + baitWeight)
            capacityBlocked = capacityBlocked or not fits
            return fits
        end
        local selected = Stock().stock("tools", eligible)
        if selected then
            local moved, reason = Stock().take(actor, state, line, line.anchor, "trap", selected, function(item)
                return activeHome(mission) and owns(actor, line, mission, state.worker) and eligible(item, selected.row)
            end)
            return moved, reason
        end
    end
    if line.mode == "set" and #traps == 0 and #line.sites == 0 then
        return false, capacityBlocked and "departure_cargo_capacity" or "trap_line_supplies_missing"
    end
    local neededBaits = line.mode == "set" and #traps or #line.sites
    if #baits < neededBaits then
        local bait = selectBait(knownKinds(line, traps), baits)
        if bait and roomFor(actor, bait.stock.item, reserve) then
            local moved, reason = Stock().take(actor, state, line, line.anchor, "bait", bait.stock, function(item)
                return activeHome(mission) and owns(actor, line, mission, state.worker)
                    and Stock().usableBait(item, bait.kind, nil, forest) and Stock().enoughBait(U().itemType(item))
                    and roomFor(actor, item, reserve)
            end)
            return moved, reason
        end
    end
    if line.mode == "set" and #traps > 0 and #baits == 0 then return false, "trap_line_bait_missing" end
    if line.mode == "check" and not knifeCarried(actor) then
        local moved, reason = takeKnife(actor, state, line, mission)
        if reason ~= "trap_line_knife_missing" then return moved, reason end
    end
    return true, "trap_line_supplies_ready", true
end

local function safeField(_, at)
    return not Life().withinWorkReach(at)
end

local function canSet(line, at, loaded, knownZones)
    local zones = knownZones or loaded and TrapSystem.getTrapZones(loaded)
    return zones and (zones.Forest or zones.DeepForest)
        and not Stock().systemRow(STrapSystem, at) and Stock().clearSite(line, at, loaded, safeField)
end

local function validStand(nearby, at, returning)
    local inCamp = Life().withinWorkReach(at)
    return nearby and inCamp == returning and Stock().bareOutdoor(nearby)
        and not read(nearby, "getTree") and (not returning or not Life().atStorageAccess(at))
end

local function nearTrap(actor, at, exact, returning)
    local here = U().squareOf(actor)
    local target = tile(at)
    if not target then return false, "trap_line_waiting_for_square" end
    local choices = {}
    if exact then
        if not U().edgeBlocked(exact, target) then
            if here == exact then return true end
            choices[1] = exact
        end
    else
        for _, shift in ipairs(offsets) do
            local point = { x = at.x + shift[1], y = at.y + shift[2], z = at.z }
            local nearby = tile(point)
            if validStand(nearby, point, returning) and not U().edgeBlocked(nearby, target) then
                if nearby == here then return true end
                choices[#choices + 1] = nearby
            end
        end
    end
    if #choices == 0 then return false, "trap_line_approach_unavailable" end
    local _, reason = SC.Navigation.requestAny(actor, choices, "walk", {
        action = "expedition_trap_line", workCampOnly = returning or nil,
        workReach = returning or nil, requireSameSquare = true, arrivalDistance = 0.45,
    })
    return false, reason or "trap_line_approaching"
end

local function approachTrap(actor, at, stand, state)
    local ready, reason = nearTrap(actor, at, stand, state.returning == true)
    if ready then
        state.approachAt = nil
        return true
    end
    local now = U().nowMs()
    state.approachAt = state.approachAt or now
    if now - state.approachAt < 15000 then return false, reason end
    return false, "trap_line_approach_unavailable", true
end

local function noteTrap(state, at, gains, checked)
    local expedition = SC.ExpeditionPrototype
    if not state or state.returning or not expedition or not expedition.noteMapVisit then return end
    local line = state.line
    expedition.noteMapVisit(state.mission.scout, {
        task = line.mode == "set" and "trap_set" or "trap_check",
        siteId = line.id, at = at, status = "worked",
        revisit = { trapTargetId = line.id, anchorX = line.anchor.x, anchorY = line.anchor.y,
            travelMode = state.mission.scout.travelMode },
    }, gains, checked and "checked" or nil, checked and siteKey(at) or nil)
end

local function checkTrap(state, at)
    if state.line.mode == "check" then
        noteTrap(state, at, { trapsChecked = 1, trapsRebaited = 0, trapCatches = 0 }, true)
    end
end

local function enqueue(actor, line, at, operation, fields)
    local state = stateByActor[actor]
    local stand = fields.stand
    local returning = state.returning == true
    local ready, reason, done = approachTrap(actor, at, stand, state)
    if not ready then return not done, reason end
    if operation == "bait" or operation == "collect" then checkTrap(state, at) end
    if not Stock().setOwnerName(actor) then return false, "trapper_native_owner_unavailable" end
    local validate = fields.validate
    fields.validate = function()
        return stateByActor[actor] == state and owns(actor, line, state.mission, state.worker)
            and activeHome(state.mission) and Life().withinWorkReach(at) == returning
            and Stock().standingBeside(actor, at)
            and not U().edgeBlocked(U().squareOf(actor), tile(at))
            and (not stand or U().squareOf(actor) == stand)
            and read(actor, "getUsername") == Stock().ownerName(actor) and validate() == true
    end
    if operation == "drop" then fields.square = U().squareOf(actor) end
    fields.operation, fields.jobId, fields.stand, fields.job = operation, state.jobId, nil, nil
    local started, why = SC.NativeActions.startTrapping(actor, fields)
    if started then state.actionAt = siteKey(at) end
    return started, why
end

local function compatibleBait(baits, kind, zones)
    for _, item in ipairs(baits) do
        if Stock().usableBait(item, kind, nil, zones) then return item end
    end
end

local function compatibleTrap(traps, baits, zones)
    for _, item in ipairs(traps) do
        if compatibleBait(baits, U().itemType(item), zones) then return item end
    end
end

local function place(actor, line, at, loaded)
    if not canSet(line, at, loaded) then return true, "trap_line_site_obstructed", true end
    local trapItem = compatibleTrap(cargo(actor, line, "trap"), cargo(actor, line, "bait"),
        TrapSystem.getTrapZones(loaded))
    if not trapItem then return true, "trap_line_supplies_missing", true end
    local kind = U().itemType(trapItem)
    return enqueue(actor, line, at, "place", { item = trapItem, square = loaded,
        validate = function()
            return Stock().hasItem(actor, trapItem) and tile(at) == loaded and canSet(line, at, loaded)
        end,
        observe = function()
            local native, object = Stock().trapAt(line, at)
            local data = object and U().modData(object)
            if not data or native.player ~= Stock().ownerName(actor) or native.trapType ~= kind
                or Stock().hasItem(actor, trapItem) then return false end
            data[Stock().siteMarker] = line.id
            local recorded = remember(line, at, kind)
            if recorded then noteTrap(stateByActor[actor], at, { trapsPlaced = 1 }) end
            return recorded, "trap_line_receipt_unavailable"
        end,
    })
end

local function collect(actor, line, at, native, object, client, kind)
    local before
    return enqueue(actor, line, at, "collect", { trap = client,
        validate = function()
            before = Stock().inventorySet(actor)
            return Stock().sameOwnedTrap(line, at, native, object, client) and Stock().catchKind(native) == kind
                and (not Stock().butcheredCatch[kind] or knifeCarried(actor) ~= nil)
        end,
        observe = function()
            local recorded = not Stock().catchKind(native) and Stock().markNewInventory(actor, line, at, before, {
                ["Base.Animal"] = "animal", ["Base.CorpseAnimal"] = "corpse",
                ["Base.DeadSquirrel"] = "meat", ["Base.DeadBird"] = "meat",
            })
            if recorded then noteTrap(stateByActor[actor], at, { trapCatches = 1 }) end
            return recorded
        end,
    })
end

local function visit(actor, line, at, state)
    local loaded = tile(at)
    if not loaded then return true, "trap_line_waiting_for_square" end
    local animal = Stock().carried(actor, line, "animal", at)
    local corpse = Stock().carried(actor, line, "corpse", at)
    local body = Stock().groundBody(line, at)
    if animal or corpse or body then
        return Stock().processAnimal(actor, line, at, nil, state, animal, corpse, body, enqueue)
    end
    local native, object, owned = Stock().trapAt(line, at)
    if not native then return place(actor, line, at, loaded) end
    if not object then return true, "trap_line_trap_synchronizing" end
    if not owned then return true, "trap_line_site_occupied", true end
    if not remember(line, at, native.trapType) then return false, "trap_line_receipt_unavailable" end
    local caught = Stock().catchKind(native)
    local harvest = line.mode == "check" and Stock().supportedCatch[caught]
    local reason
    if not harvest and (native.bait or caught) then
        reason = "trap_line_site_checked"
    elseif harvest and Stock().butcheredCatch[caught] and not knifeCarried(actor) then
        reason = "trap_line_knife_missing"
    end
    local client, bait
    if not reason then
        client = Stock().systemRow(CTrapSystem, at)
        if not client or client:getIsoObject() ~= object then return true, "trap_line_trap_synchronizing" end
        if harvest then return collect(actor, line, at, native, object, client, caught) end
        bait = compatibleBait(cargo(actor, line, "bait"), native.trapType, TrapSystem.getTrapZones(loaded))
        if not bait then reason = "trap_line_bait_missing" end
    end
    if reason then
        if line.mode == "check" then
            local ready, approachReason, done = approachTrap(actor, at, nil, state)
            if not ready then return not done, approachReason, done end
            checkTrap(state, at)
        end
        return true, reason, true
    end
    return enqueue(actor, line, at, "bait", { item = bait, trap = client,
        validate = function()
            return Stock().sameOwnedTrap(line, at, native, object, client) and not native.bait
                and not Stock().catchKind(native) and Stock().hasItem(actor, bait)
                and Stock().usableBait(bait, native.trapType, loaded)
        end,
        observe = function()
            local recorded = native.bait == U().itemType(bait) and native.player == Stock().ownerName(actor)
            if recorded then noteTrap(stateByActor[actor], at, { trapsRebaited = 1 }) end
            return recorded
        end,
    })
end

local function scan(actor, line, state)
    local traps, baits = cargo(actor, line, "trap"), cargo(actor, line, "bait")
    for _ = 1, SCAN_BUDGET do
        local offset = candidates[state.scan]
        if not offset then return nil, true end
        state.scan = state.scan + 1
        local at = { x = line.anchor.x + offset.x, y = line.anchor.y + offset.y, z = 0 }
        local loaded = tile(at)
        if loaded and safeField(nil, at) and not state.visited[siteKey(at)] and not findSite(line, at) then
            local _, _, owned = Stock().trapAt(line, at)
            if owned then return at end
            if #traps > 0 and #baits > 0 and Stock().separated(line.sites, at) then
                local zones = TrapSystem.getTrapZones(loaded)
                if compatibleTrap(traps, baits, zones) and canSet(line, at, loaded, zones) then return at end
            end
        end
    end
end

local function pollAction(actor, state)
    local status, reason = SC.NativeActions.workActionStatus(actor, state.jobId)
    if status == "active" then return false, "trap_line_native_action", true end
    if status == "different" then return false, "trap_line_worker_busy" end
    if status == "completed" or status == "failed" then
        local finished, detail = SC.NativeActions.finishWork(actor)
        if not finished then return false, detail end
        if status == "failed" and state.actionAt and not state.returning then
            state.visited[state.actionAt] = true
            state.issue = reason or "trap_line_action_failed"
        end
        state.actionAt = nil
    end
    return true
end

function Work.update(actor, line, mission)
    local state = stateFor(actor, line, mission)
    if not owns(actor, line, mission, state.worker) or not activeHome(mission) then
        return false, "trap_line_camp_changed"
    end
    local ready, reason, handled = pollAction(actor, state)
    if not ready then return handled == true, reason end
    if not state.selected or state.visited[siteKey(state.selected)] then
        state.selected, state.approachAt, state.waitAt = nil, nil, nil
        for _, at in ipairs(line.sites) do
            if not state.visited[siteKey(at)] then state.selected = at; break end
        end
        if not state.selected and line.mode == "set" and #line.sites < SITE_LIMIT then
            if not tile(line.anchor) then return true, "trap_line_waiting_for_square" end
            local done
            state.selected, done = scan(actor, line, state)
            if not state.selected and not done then return true, "trap_line_surveying" end
        end
        if not state.selected then
            local completion = #line.sites == 0 and "trap_line_no_forest_square" or "trap_line_field_complete"
            return true, state.issue or completion, true
        end
    end
    local handled, why, done = visit(actor, line, state.selected, state)
    if why == "trap_line_waiting_for_square" or why == "trap_line_trap_synchronizing" then
        local now = U().nowMs()
        state.waitAt = state.waitAt or now
        if now - state.waitAt >= 5000 then done = true end
    else
        state.waitAt = nil
    end
    if done or not handled then
        state.visited[siteKey(state.selected)] = true
        if why ~= "trap_line_site_checked" then state.issue = why end
    end
    return true, why
end

local function homeProcessingSite()
    local base = Life().active()
    local x, y = U().position(base and base.core)
    if not x then return nil end
    for _, offset in ipairs(candidates) do
        local at = { x = math.floor(x) + offset.x, y = math.floor(y) + offset.y, z = 0 }
        if Life().withinWorkReach(at) and not Life().atStorageAccess(at) then
            for _, shift in ipairs(offsets) do
                local point = { x = at.x + shift[1], y = at.y + shift[2], z = 0 }
                if validStand(tile(point), point, true) then return at end
            end
        end
    end
end

local function deliveryCargo(actor, line)
    local carried, complete = Stock().carriedItems(actor, true)
    local result = { complete = complete }
    for _, item in ipairs(carried) do
        local receipt, readable = Stock().itemCarry(line, item)
        if not readable then result.complete = false end
        if receipt then
            if receipt.kind == "animal" then result.animal = result.animal or item
            elseif receipt.kind == "corpse" then result.corpse = result.corpse or item
            elseif not result.item then result.item, result.receipt = item, receipt end
        end
    end
    return result
end

local function processingBody(line)
    if not line.processing then return nil, true end
    if not tile(line.processing) then return nil, false end
    return Stock().groundBody(line, line.processing)
end

function Work.deliveryDisposition(actor, line)
    if not actor or type(line) ~= "table" then return "unknown" end
    local cargo = deliveryCargo(actor, line)
    if cargo.animal or cargo.corpse or cargo.item then return "pending" end
    local body, complete = processingBody(line)
    if body then return "pending" end
    return cargo.complete and complete and "empty" or "unknown"
end

function Work.deliver(actor, line, mission)
    local state = stateFor(actor, line, mission)
    if not owns(actor, line, mission, state.worker) or not activeHome(mission) then
        return false, "trap_line_camp_changed"
    end
    state.returning = true
    local ready, reason, handled = pollAction(actor, state)
    if not ready then return handled == true, reason end
    local cargo = deliveryCargo(actor, line)
    local animal, corpse = cargo.animal, cargo.corpse
    if not line.processing and (animal or corpse) then line.processing = homeProcessingSite() end
    local body, groundKnown = processingBody(line)
    if not groundKnown then return false, "trap_line_waiting_for_square" end
    if animal or corpse or body then
        if not line.processing then return false, "trap_line_animal_processing_site_missing" end
        if not knifeCarried(actor) then return takeKnife(actor, state, line, mission) end
        return Stock().processAnimal(actor, line, line.processing, nil, state, animal, corpse, body, enqueue)
    end
    line.processing = nil
    if cargo.item then return Stock().store(actor, state, cargo.item, cargo.receipt) end
    if not cargo.complete then return false, "trap_line_inventory_unverified" end
    stateByActor[actor] = nil
    return true, "trap_line_delivery_complete", true
end

function Work.cancel(actor, reason)
    local state = stateByActor[actor]
    if not state then return true end
    local native = SC.NativeActions
    local status = native.workActionStatus(actor, state.jobId)
    if status == "active" or status == "completed" or status == "failed" then
        local cancelled, detail = native.cancelWork(actor, reason)
        if not cancelled then return false, detail end
    end
    if state.storageVisual then
        local cancelled, detail = native.cancelVisualOwned(actor, state.storageVisual, reason)
        if not cancelled then return false, detail end
    end
    local navigation = SC.Navigation
    local motion = navigation and navigation.peek and navigation.peek(actor)
    if motion and motion.goalAction == "expedition_trap_line" then
        navigation.cancel(actor, reason or "trap_line_cancelled")
    end
    stateByActor[actor] = nil
    return true
end

return Work
