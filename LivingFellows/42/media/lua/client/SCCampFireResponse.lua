-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows

local Response = {}
SC.CampFireResponse = Response

local MAX_RESPONDERS, MAX_REPORTS = 3, 96
local RESPONSE_MS, RETRY_MS, DEFER_MS = 120000, 10000, 3000
local FAR_REACH, NEAR_REACH = 10, 5
local campaign
local responders = setmetatable({}, { __mode = "k" })
local supplyClaims = setmetatable({}, { __mode = "k" })
local stocks = setmetatable({}, { __mode = "k" })
local escapes = setmetatable({}, { __mode = "k" })
local directions = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
local bagTypes = { Sandbag = true, Gravelbag = true, Dirtbag = true }
local voice = {
    spotted = { common = {
        "Fire at camp! Grab something to put it out.",
        "Flames by camp. Bring the extinguisher.",
        { "Damn it, smoke at camp! Bring water.", clean = "Smoke at camp! Bring water." },
    } },
    clear = { common = {
        "The fire is out. Keep an eye on those embers.",
        "It's out. Watch for smoke a while.",
        "Fire's down. Let that spot cool.",
    } },
    back_off = { common = {
        "We can't put it out safely. Keep back from the fire.",
        "We're pulling back. The fire's still going.",
        "Don't go through there. We couldn't reach the fire.",
    } },
}

local function U() return SC.GameplayUtil end
local function now() return U().activeNowMs() or U().nowMs() end
local function call(object, method, ...) return U().call(object, method, ...) end

local function ordersFor(actor)
    local commands = SC.Commands
    local read = commands and (commands.effective or commands.peek)
    return read and read(actor) or nil
end

local function restrictedDuty(actor)
    if SC.BaseWatch and SC.BaseWatch.isLeader and SC.BaseWatch.isLeader(actor) then return true end
    return SC.BaseLife and SC.BaseLife.restriction
        and SC.BaseLife.restriction(U().idOf(actor)) ~= nil or false
end

local function settings()
    local camp = SC.BaseLife and SC.BaseLife.active()
    if not camp then return nil end
    if not campaign or campaign.baseId ~= camp.id then
        campaign = { baseId = camp.id, reports = {}, byKey = {}, cursor = 1, count = 0 }
    end
    return campaign, camp
end

local function inReach(camp, x, y, z)
    for _, zone in ipairs(camp.zones or {}) do
        if zone.kind == "area" and z == zone.z then
            local dx = math.max(zone.x1 - x, x - zone.x2, 0)
            local dy = math.max(zone.y1 - y, y - zone.y2, 0)
            if dx * dx + dy * dy <= FAR_REACH * FAR_REACH then return true end
        end
    end
    return false
end

local function realFire(square)
    if not square or not IsoFlagType or IsoFlagType.burning == nil
        or call(square, "has", IsoFlagType.burning) ~= true then return nil end
    local fire = call(square, "getFire")
    if fire and call(fire, "isPermanent") == false and call(fire, "isCampfire") ~= true then return fire end
    return nil
end

local function intentional(square)
    if SC.Production and SC.Production.isIntentionalPyre
        and SC.Production.isIntentionalPyre(square) then return true end
    local system = type(SCampfireSystem) == "table" and SCampfireSystem.instance
    local campfire = system and call(system, "getLuaObjectOnSquare", square)
    if campfire and campfire.isLit == true then return true end
    local protected = false
    U().squareObjects(square, function(object)
        if U().instanceOf(object, "IsoBarbecue") and call(object, "isLit") == true
            or U().instanceOf(object, "IsoFire") and (call(object, "isPermanent") == true
                or call(object, "isCampfire") == true) then protected = true end
    end, 64)
    return protected
end

local function say(actor, topic, fallback, salt)
    if not actor or U().isDead(actor) then return end
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        SC.Dialogue.say(actor, "camp_fire." .. topic, voice[topic], nil, {
            fallback = fallback, salt = salt, recentLimit = 3,
        })
    else
        U().say(actor, fallback)
    end
end

local function addReport(active, key, x, y, z)
    local report = active.byKey[key]
    if report or #active.reports >= MAX_REPORTS then return report end
    report = { key = key, x = x, y = y, z = z, blocked = setmetatable({}, { __mode = "k" }) }
    active.reports[#active.reports + 1] = report
    active.byKey[key] = report
    return report
end

local function observe(square)
    if not square then return end
    local active, camp = settings()
    if not active then return end
    local x, y, z = U().position(square)
    if x ~= nil and inReach(camp, x, y, z) then
        return addReport(active, U().squareKey(square), x, y, z)
    end
end

function Response.observeFire(fire)
    -- The constructor event fires before the IsoFire is attached to its square.
    -- Queue a coordinate hint and prove the identity on a subsequent decision.
    observe(call(fire, "getSquare"))
end

function Response.observeLoadedSquare(square)
    -- Every loaded map square passes through here. Without a camp there is
    -- nothing to protect, so skip the native burning check entirely.
    if not (SC.BaseLife and SC.BaseLife.active()) then return end
    if realFire(square) then observe(square) end
end

local function resolve(report, camp)
    if not report or not inReach(camp, report.x, report.y, report.z) then return nil end
    local square = U().gridSquare(report.x, report.y, report.z)
    local fire = realFire(square)
    if not fire or intentional(square) then return nil end
    if report.fire ~= fire then
        report.fire, report.blocked, report.uncertain, report.deferredAt =
            fire, setmetatable({}, { __mode = "k" }), nil, nil
    end
    return square, fire
end

local function noteIncident(active, actor, report)
    if active.incident then return end
    active.incident = { speaker = actor, key = report.key, successes = 0 }
    say(actor, "spotted", "Fire at camp! Grab something to put it out.", report.key)
end

local function finishIncident(active, outcome)
    local incident = active.incident
    if not incident or incident.debrief then return end
    incident.debrief = true
    if outcome == "clear" then
        say(incident.speaker, "clear", "The fire is out. Keep an eye on those embers.", incident.key)
    else
        say(incident.speaker, "back_off", "We can't put it out safely. Keep back from the fire.", incident.key)
    end
end

-- Shares base-maintenance scheduling. Native new-fire and load events find
-- nearby fires promptly. Reconciliation handles an already-loaded camp after
-- a reload, a boundary edit or a fire that did not emit an event.
function Response.pulse(remainingBudget)
    local active, camp = settings()
    if not active then return end
    local time = now()
    local scans = 0
    while scans < 8 and #active.reports > 0
        and (not remainingBudget or remainingBudget() > 0) do
        if active.cursor > #active.reports then active.cursor = 1 end
        local report = active.reports[active.cursor]
        if not report.claimed and not resolve(report, camp) then
            active.byKey[report.key] = nil
            table.remove(active.reports, active.cursor)
        else
            active.cursor = active.cursor + 1
        end
        scans = scans + 1
        if scans >= #active.reports then break end
    end
    local audit = active.audit
    if not audit or audit.zones ~= camp.zones then
        audit = { zones = camp.zones, index = 1 }
        active.audit = audit
    end
    local inspected, zones = 0, 0
    while inspected < 12 and zones <= #(audit.zones or {})
        and (not remainingBudget or remainingBudget() > 0) do
        local zone = (audit.zones or {})[audit.index]
        if not zone then
            audit.index, audit.x, audit.y = 1, nil, nil
            break
        elseif zone.kind ~= "area" then
            audit.index = audit.index + 1
            zones = zones + 1
        else
            audit.x = audit.x or zone.x1 - FAR_REACH
            audit.y = audit.y or zone.y1 - FAR_REACH
            local square = U().gridSquare(audit.x, audit.y, zone.z)
            if realFire(square) then observe(square) end
            audit.x = audit.x + 1
            inspected = inspected + 1
            if audit.x > zone.x2 + FAR_REACH then
                audit.x, audit.y = zone.x1 - FAR_REACH, audit.y + 1
            end
            if audit.y > zone.y2 + FAR_REACH then
                audit.index, audit.x, audit.y = audit.index + 1, nil, nil
                zones = zones + 1
            end
        end
    end
    if #active.reports == 0 and active.count == 0 and active.incident then
        finishIncident(active, "clear")
        active.incident = nil
    elseif active.count == 0 and active.incident
        and time - (active.incident.lastAttempt or time) >= RETRY_MS then
        finishIncident(active, "blocked")
    end
end

local function supplyRank(item, actor)
    if not item or supplyClaims[item] and supplyClaims[item] ~= actor then return nil end
    if SC.ActionSupervisor and SC.ActionSupervisor.isReserved(item) then return nil end
    if SC.WorkTransport and SC.WorkTransport.foreignProtected(item, actor) then return nil end
    if SC.PersonalItems and SC.PersonalItems.isProtected(item, actor, "camp_fire") then return nil end
    if not FireFighting or not FireFighting.isExtinguisher then return nil end
    local ok, eligible = pcall(FireFighting.isExtinguisher, item)
    if not ok or eligible ~= true then return nil end
    local kind = call(item, "getType")
    if kind == "Extinguisher" then return 1 end
    if bagTypes[kind] then return 2 end
    local fluid = call(item, "getFluidContainer")
    local primary = fluid and call(fluid, "getPrimaryFluid")
    return (primary and call(primary, "getFluidTypeString") == "TaintedWater") and 3 or 4
end

local function ownSupply(actor)
    local inventory = U().inventory(actor)
    local selected, rank
    for _, item in ipairs(U().inventoryItemsDeep(inventory, 256, 12)) do
        local candidate = supplyRank(item, actor)
        if candidate and (not rank or candidate < rank) then
            selected, rank = item, candidate
            if rank == 1 then break end
        end
    end
    return selected
end

local function prepareStockSearch(actor)
    local current = stocks[actor]
    local time = now()
    if not current or time >= current.expires then
        current = { rows = SC.BaseLife.storageRows(nil, true), index = 1, offset = 0, expires = time + 15000 }
        stocks[actor] = current
    end
    return current
end

local function campSupply(actor)
    local search = prepareStockSearch(actor)
    local checked = 0
    while search.index <= #search.rows and checked < 24 do
        local storage = search.rows[search.index]
        local container = SC.BaseLife.resolveContainer(storage)
        local list = call(container, "getItems")
        local size = SC.NativeList and list and SC.NativeList.size(list) or 0
        if search.container ~= container then search.offset, search.container = 0, container end
        if search.offset >= size or not U().sameFloor(actor, storage) then
            search.index, search.offset = search.index + 1, 0
            checked = checked + 1
        else
            local item = SC.NativeList.get(list, search.offset)
            search.offset = search.offset + 1
            checked = checked + 1
            local rank = supplyRank(item, actor)
            local distance = rank and U().distanceSq(actor, storage)
            if rank and (not search.rank or rank < search.rank
                or rank == search.rank and distance < search.distance)
                and (not SC.BaseLife.availableCountExact
                    or (SC.BaseLife.availableCountExact(storage, U().itemType(item)) or 0) > 0) then
                search.best, search.rank, search.distance = {
                    item = item, storage = storage, container = container,
                }, rank, distance
            end
        end
    end
    if search.index <= #search.rows then return nil, "fire_supply_scanning" end
    local selected = search.best
    stocks[actor] = nil
    return selected
end

local function blockedSignature(actor)
    local version = SC.InventoryIndex and SC.InventoryIndex.version(actor) or 0
    local stock = SC.BaseLife.stockRevision and SC.BaseLife.stockRevision() or 0
    local structure = SC.BaseLife.storageRevision and SC.BaseLife.storageRevision() or 0
    local square = U().squareOf(actor)
    return tostring(version) .. ":" .. tostring(stock) .. ":" .. tostring(structure)
        .. ":" .. tostring(square and U().squareKey(square))
end

local function eligible(actor, commands, snapshot, assessment, needs)
    if not commands or not commands.recruited or commands.order ~= "base_duty"
        or commands.expeditionMember or commands.expeditionMoving or restrictedDuty(actor)
        or call(actor, "getVehicle") ~= nil or call(actor, "isAsleep") == true
        or call(actor, "isOnFire") == true
        or assessment and (assessment.critical or assessment.downed or (tonumber(assessment.bleedingCount) or 0) > 0)
        or needs and needs.emergency then return false end
    if not snapshot then return true end
    return (tonumber(snapshot.immediateCount) or 0) == 0 and not snapshot.humanThreat
        and (not SC.Combat or not SC.Combat.weaponInReach or not SC.Combat.weaponInReach(actor, snapshot))
end

local function busyWithMore(actor)
    local service = SC.ActionSupervisor
    local owner = service and service.current and service.current(actor)
    return owner ~= nil and (owner.priority >= service.Priority.NEEDS - 1
        or owner.phase == "committing" or owner.phase == "verifying")
end

-- A companion nearer the fire gets the first chance at it, but only if it
-- could take it now. Hurt, threatened or busier companions hold nobody back,
-- and the short grace period ends any wait these checks cannot foresee.
local function nearerResponder(actor, report)
    for _, candidate in ipairs(U().registryLiving(16)) do
        if candidate ~= actor and U().distanceSq(candidate, report) <= NEAR_REACH * NEAR_REACH
            and U().sameFloor(candidate, report) and not responders[candidate]
            and not report.blocked[candidate] and not busyWithMore(candidate) then
            local medical = SC.Medical and (SC.Medical.assessCached or SC.Medical.assess)
            local okay, assessment = false, nil
            if medical then okay, assessment = pcall(medical, candidate) end
            local snapshot = SC.Senses and SC.Senses.cached and SC.Senses.cached(candidate)
            if eligible(candidate, ordersFor(candidate), snapshot, okay and assessment or nil) then
                return candidate
            end
        end
    end
end

local function pickReport(active, camp, actor)
    local selected, best
    for _, report in ipairs(active.reports) do
        if not report.claimed and not report.uncertain
            and U().sameFloor(actor, report) then
            local distance = U().distanceSq(actor, report)
            local blocked = report.blocked[actor]
            if (not best or distance < best) and (not blocked or blocked.untilAt <= now()
                and blocked.signature ~= blockedSignature(actor)) then
                local square, fire = resolve(report, camp)
                if square then selected, best = { report = report, square = square, fire = fire }, distance end
            end
        end
    end
    if selected and best > NEAR_REACH * NEAR_REACH then
        local report, time = selected.report, now()
        if (not report.deferredAt or time - report.deferredAt < DEFER_MS)
            and nearerResponder(actor, report) then
            report.deferredAt = report.deferredAt or time
            return nil
        end
    end
    return selected
end

local function routeAllowed(actor, from, to)
    return SC.Navigation.campFireEdge(actor, from, to)
end

local function standSafe(actor, stand, target)
    if not stand then return false end
    local x, y, z = U().position(stand)
    if x == nil or U().gridSquare(x, y, z) ~= stand
        or not U().isSquareFree(stand) then return false end
    local hazards = SC.Topology.squareHazards(stand)
    if hazards.fire or hazards.explosiveTrap then return false end
    local occupied = U().movingBlocker(stand, actor)
    if occupied then return false end
    local hasExit = false
    for _, offset in ipairs(directions) do
        local nextSquare = U().gridSquare(x + offset[1], y + offset[2], z)
        if nextSquare and nextSquare ~= target then
            if SC.Topology.squareHazards(nextSquare).fire then return false end
            if not hasExit then hasExit = routeAllowed(actor, stand, nextSquare) end
        end
    end
    return hasExit
end

local function standsFor(actor, target)
    local x, y, z = U().position(target)
    if x == nil then return {} end
    local stands = {}
    for _, offset in ipairs(directions) do
        local square = U().gridSquare(x + offset[1], y + offset[2], z)
        if standSafe(actor, square, target) and U().canSee(square, target)
            and not U().edgeBlocked(square, target) then stands[#stands + 1] = square end
    end
    table.sort(stands, function(a, b) return U().distanceSq(actor, a) < U().distanceSq(actor, b) end)
    return stands
end

local function routeTo(actor, response, targets)
    local origin = U().squareOf(actor)
    if not origin or #targets == 0 then return false, "fire_no_safe_stand" end
    local route = response.route
    if not route then
        for _, target in ipairs(targets) do
            if U().sameSquare(origin, target) then return true, "fire_arrived", target end
        end
        route = { index = 1, targets = targets }
        response.route = route
    end
    if not route.path then
        local goal = route.targets[route.index]
        if not goal then return false, "fire_no_safe_route" end
        if U().sameSquare(origin, goal) then return true, "fire_arrived", goal end
        if not route.search then
            route.search = SC.Navigation.beginBoundedPathSearch(origin, goal, {
                actor = actor, nodeBudget = 300, allowHazards = false,
                squareAdmission = function(to, from) return routeAllowed(actor, from, to) end,
            })
        end
        local phase, path = SC.Navigation.resumeBoundedPathSearch(route.search, 16)
        if phase == "pending" then return true, "fire_route_planning" end
        route.search = nil
        if type(path) ~= "table" or #path < 2 then
            route.index = route.index + 1
            return true, "fire_route_planning"
        end
        route.path, route.step = path, 2
    end
    local nextSquare = route.path[route.step]
    if U().sameSquare(origin, nextSquare) then
        route.lastSafe = route.path[route.step - 1]
        route.step = route.step + 1
        nextSquare = route.path[route.step]
    end
    if route.lastSafe and SC.Topology.squareHazards(route.lastSafe).fire then
        return false, "fire_route_cut_off"
    end
    if not nextSquare then
        return true, "fire_arrived", route.path[#route.path]
    end
    if not U().sameSquare(origin, route.path[route.step - 1])
        or not routeAllowed(actor, origin, nextSquare) then
        return false, "fire_route_cut_off"
    end
    local handled, reason = SC.Navigation.campFireStep(actor, origin, nextSquare, response.token)
    return handled, handled and "fire_approaching" or (reason or "fire_route_blocked")
end

local function escapeStep(actor, response)
    local origin = U().squareOf(actor)
    if not origin then return false end
    local function tryStep(square)
        if not standSafe(actor, square, origin) then return false end
        local started = SC.Navigation.campFireStep(actor, origin, square)
        if not started then return false end
        escapes[actor] = { square = square, expires = now() + 2500, serial = response.serial }
        return true
    end
    local route = response.route
    if route and route.lastSafe and tryStep(route.lastSafe) then return true end
    local x, y, z = U().position(origin)
    if x == nil then return false end
    for _, offset in ipairs(directions) do
        local square = U().gridSquare(x + offset[1], y + offset[2], z)
        if square and U().distanceSq(square, response.target.square) > U().distanceSq(origin, response.target.square)
            and tryStep(square) then
            return true
        end
    end
    return false
end

local function release(actor, response, reason)
    if responders[actor] ~= response then return true end
    if response.handle then
        local released, why = SC.NativeActions.cancelCampFireAction(actor, response.handle, reason)
        if released ~= true then return false, why end
    end
    if response.supply.storage and response.transfer then
        local cancelled, why = SC.BaseWork.cancelHabitWithdrawal(actor, response.transfer, reason)
        if cancelled ~= true then return false, why end
    end
    if response.borrowed and response.supply.storage then
        local supply = response.supply
        if SC.BaseLife.storage(supply.storage.id) == supply.storage
            and SC.BaseLife.storageAcceptsDeposit(supply.storage, supply.container) == true then
            SC.BaseWork.restoreToStorage(actor, supply.storage, supply.container, supply.item)
        end
    end
    response.target.report.claimed = nil
    if supplyClaims[response.supply.item] == actor then supplyClaims[response.supply.item] = nil end
    responders[actor] = nil
    response.active.count = math.max(0, response.active.count - 1)
    U().stop(actor)
    return true
end

local function cancel(actor, response, reason, remember)
    if remember then
        response.target.report.blocked[actor] = {
            untilAt = now() + RETRY_MS, signature = blockedSignature(actor),
        }
    end
    local service = SC.ActionSupervisor
    if service.isCurrent(response.token) then return service.cancel(actor, reason, nil, true) end
    return release(actor, response, reason)
end

local function pollNative(actor, response, phase, reason, receipt)
    local service = SC.ActionSupervisor
    response.handle = nil
    if phase == "completed" and receipt and receipt.achieved and not receipt.uncertain then
        response.active.incident.successes = response.active.incident.successes + 1
        service.transition(response.token, "verifying", { amountUsed = receipt.amountUsed })
        release(actor, response, "fire_extinguished")
        service.complete(response.token, "fire_extinguished", { amountUsed = receipt.amountUsed })
        return true, "fire_extinguished"
    end
    if receipt and receipt.uncertain then response.target.report.uncertain = true end
    response.target.report.blocked[actor] = { untilAt = now() + RETRY_MS, signature = blockedSignature(actor) }
    release(actor, response, reason)
    service.fail(response.token, reason or "fire_suppression_failed")
    return false, reason
end

local function startNative(actor, response, stand)
    local service = SC.ActionSupervisor
    if not U().stop(actor) then return false, "fire_requires_stillness" end
    response.stand = stand
    local function valid()
        if responders[actor] ~= response or not service.isCurrent(response.token) then
            return false, "fire_owner_changed"
        end
        local active, camp = settings()
        local commands = ordersFor(actor)
        local snapshot = SC.Senses and SC.Senses.cached and SC.Senses.cached(actor)
        if active ~= response.active or not eligible(actor, commands, snapshot)
            or SC.ExpeditionPrototype and SC.ExpeditionPrototype.isMember
                and SC.ExpeditionPrototype.isMember(actor)
            or (tonumber(commands.commandSerial) or 0) ~= response.serial then return false, "fire_interrupted" end
        local square, fire = resolve(response.target.report, camp)
        if square ~= response.target.square or fire ~= response.target.fire then return false, "fire_changed" end
        if not U().sameSquare(actor, stand) or not standSafe(actor, stand, square)
            or U().edgeBlocked(stand, square) then return false, "fire_stand_unsafe" end
        return true
    end
    service.expectVisual(response.token, { action = "suppress_fire" })
    if not service.transition(response.token, "animating") then return false, "fire_animation_refused" end
    local accepted, reason, handle = SC.NativeActions.startCampFireAction(actor, {
        action = "suppress_fire", square = response.target.square, item = response.supply.item,
        token = response.token, valid = valid,
        commit = function(effect)
            local ready, why = valid()
            if not ready then return false, why end
            local assessment = SC.Medical and SC.Medical.assess and SC.Medical.assess(actor)
            if assessment and (assessment.critical or assessment.downed
                or (tonumber(assessment.bleedingCount) or 0) > 0) then return false, "fire_medical_priority" end
            if not service.markVisualVerified(response.token, { action = "suppress_fire" })
                or not service.transition(response.token, "committing") then return false, "fire_commit_refused" end
            return service.commit(response.token, effect)
        end,
    })
    response.handle = handle
    return accepted, accepted and "fire_extinguishing" or reason
end

local function updateResponse(actor, response, active, camp, commands, snapshot, assessment, needs)
    if response.handle then
        local phase, reason, receipt = SC.NativeActions.campFireActionStatus(actor, response.handle)
        if phase ~= "active" then return pollNative(actor, response, phase, reason, receipt) end
    end
    if restrictedDuty(actor) then
        if not cancel(actor, response, "fire_duty_restricted", false) then
            return true, "fire_cleanup_pending"
        end
        return false, "fire_duty_restricted"
    end
    if call(actor, "isOnFire") == true then
        local released = cancel(actor, response, "fire_responder_burning", true)
        if not released then return true, "fire_cleanup_pending" end
        return escapeStep(actor, response), "fire_withdrawing"
    end
    if active ~= response.active or not eligible(actor, commands, snapshot, assessment, needs)
        or (tonumber(commands.commandSerial) or 0) ~= response.serial then
        cancel(actor, response, "fire_interrupted", true)
        return false, "fire_interrupted"
    end
    local square, fire = resolve(response.target.report, camp)
    if square ~= response.target.square or fire ~= response.target.fire then
        cancel(actor, response, "fire_changed", false)
        return false, "fire_changed"
    end
    if now() - response.started >= RESPONSE_MS then
        cancel(actor, response, "fire_response_timeout", true)
        return false, "fire_response_timeout"
    end
    if response.handle then
        if not standSafe(actor, response.stand, square) then
            local released = cancel(actor, response, "fire_stand_unsafe", true)
            if not released then return true, "fire_cleanup_pending" end
            return escapeStep(actor, response), "fire_withdrawing"
        end
        return true, "fire_extinguishing"
    end
    local supply = response.supply
    if supply.storage and not response.borrowed then
        local object = SC.BaseLife.resolveObject(supply.storage)
        if not object or SC.BaseLife.resolveContainer(supply.storage) ~= supply.container then
            cancel(actor, response, "fire_storage_changed", true)
            return false, "fire_storage_changed"
        end
        local access, targets = U().directInteractionAccess(actor, object)
        if not access then
            local handled, reason = routeTo(actor, response, targets)
            if not handled then cancel(actor, response, reason, true) end
            return handled, handled and "fire_fetching_supply" or reason
        end
        local handled, reason = SC.BaseWork.withdrawFromStorage(actor, response.transfer,
            supply.storage, supply.container, supply.item, {
                noApproach = true, validate = function() return supplyClaims[supply.item] == actor end,
            })
        if handled and reason == "base_supply_taken" then
            response.borrowed, response.route = true, nil
            return true, "fire_fetching_supply"
        end
        if not handled then cancel(actor, response, reason, true) end
        return handled, handled and "fire_fetching_supply" or reason
    end
    if not response.route then response.stands = standsFor(actor, square) end
    local handled, reason, stand = routeTo(actor, response, response.stands)
    if not handled then
        local released = cancel(actor, response, reason, true)
        if not released then return true, "fire_cleanup_pending" end
        if reason == "fire_route_cut_off" then return escapeStep(actor, response), "fire_withdrawing" end
        return false, reason
    end
    if not stand then return true, reason end
    if standSafe(actor, stand, square) then handled, reason = startNative(actor, response, stand)
    else handled, reason = false, "fire_stand_unsafe" end
    if not handled then cancel(actor, response, reason, true) end
    return handled, reason
end

function Response.update(actor, commands, snapshot, assessment, needs, settleWork)
    local escape = escapes[actor]
    if escape then
        local origin = U().squareOf(actor)
        if now() < escape.expires and (tonumber(commands and commands.commandSerial) or 0) == escape.serial
            and not restrictedDuty(actor) and (tonumber(snapshot and snapshot.immediateCount) or 0) == 0
            and not U().sameSquare(origin, escape.square)
            and SC.Navigation.campFireStep(actor, origin, escape.square) then
            return true, "fire_withdrawing"
        end
        escapes[actor] = nil
        U().stop(actor)
    end
    local active, camp = settings()
    local response = responders[actor]
    if response then return updateResponse(actor, response, active, camp, commands, snapshot, assessment, needs) end
    if not active or active.count >= MAX_RESPONDERS or #active.reports == 0
        or not eligible(actor, commands, snapshot, assessment, needs) then return false end
    local service, natives = SC.ActionSupervisor, SC.NativeActions
    if not service or not natives or not natives.startCampFireAction or not SC.Topology then return false end
    local priority = service.Priority.NEEDS - 1
    if busyWithMore(actor) then return false end
    local candidate = pickReport(active, camp, actor)
    if not candidate then return false end
    noteIncident(active, actor, candidate.report)
    active.incident.lastAttempt = active.incident.lastAttempt or now()
    local supply = ownSupply(actor)
    local reason
    if supply then supply = { item = supply }
    else supply, reason = campSupply(actor) end
    if not supply then
        if not reason then
            candidate.report.blocked[actor] = {
                untilAt = now() + RETRY_MS, signature = blockedSignature(actor),
            }
        end
        return false
    end
    if settleWork and settleWork() ~= true then return false end
    response = {
        active = active, target = candidate, supply = supply, transfer = {},
        serial = tonumber(commands.commandSerial) or 0, started = now(),
    }
    local token = service.begin(actor, {
        owner = "camp_fire", action = "suppress_fire", priority = priority,
        targetKey = candidate.report.key, targetLabel = "Fire",
        allowedActions = { camp_fire_move = true, loot_container = true, open_door = true },
        ignoreRetry = true, deadlines = { approaching = RESPONSE_MS }, deadlineClock = now,
        onCancel = function(_, why) return release(actor, response, why) end,
    })
    if not token then return false end
    if service.reserve(token, supply.item, "extinguishing_supply") ~= true then
        service.fail(token, "fire_supply_reserved")
        return false
    end
    response.token = token
    responders[actor] = response
    candidate.report.claimed, supplyClaims[supply.item] = actor, actor
    active.count = active.count + 1
    active.incident.lastAttempt = now()
    if SC.Navigation.cancel then SC.Navigation.cancel(actor, "camp_fire_dispatch") end
    service.transition(token, "approaching")
    return updateResponse(actor, response, active, camp, commands, snapshot, assessment, needs)
end

function Response.releaseActor(actor, reason)
    local response = responders[actor]
    if campaign then
        for _, report in ipairs(campaign.reports) do report.blocked[actor] = nil end
    end
    stocks[actor], escapes[actor] = nil, nil
    if not response then return true end
    return cancel(actor, response, reason or "fire_actor_released", false)
end

function Response.reset()
    for actor in pairs(responders) do Response.releaseActor(actor, "fire_reset") end
    campaign = nil
    stocks = setmetatable({}, { __mode = "k" })
    escapes = setmetatable({}, { __mode = "k" })
end

return Response
