-- SPDX-License-Identifier: MIT

local SC = LivingFellows
SC.FishingNets = SC.FishingNets or {}
local Nets = SC.FishingNets

local OBJECT_TAG = "LF_FishingNetId"
local RETURN_TAG = "LF_FishingNetReturn"
local CAPACITY = 2
local SCAN_RETRY_MS = 15000
local WORK_TIMEOUT_MS = 45000
-- A pulled net goes to Tools or General storage. With no room there the
-- carrier keeps it rather than standing by the shelves for good.
local STORE_WAIT_MS = 30000
local STORE_LIMIT_MS = 180000
local searches = setmetatable({}, { __mode = "k" })
local returns = setmetatable({}, { __mode = "k" })
local retryAt = setmetatable({}, { __mode = "k" })
local pending
local activity = {
    place = "fishing_net_setting",
    bait = "fishing_net_baiting",
    check = "fishing_net_checking",
    remove = "fishing_net_recovering",
}

local function U() return SC.GameplayUtil end
local function life() return SC.BaseLife end
local function now() return U().nowMs() end
local function read(object, method, ...) return (U().call(object, method, ...)) end

local function ordersFor(actor)
    local query = SC.Commands and (SC.Commands.effective or SC.Commands.peek)
    return query and query(actor) or nil
end

local function permitted(actor, base, regular, snapshot)
    local id = U().idOf(actor)
    local resident = id and life().resident(id)
    if life().active() ~= base or not resident or resident.baseId ~= base.id or not resident.duty
        or regular and resident.role ~= "angler" or life().restriction(id)
        or life().outdoorNightRestricted() or SC.BaseWatch and SC.BaseWatch.isLeader(actor)
        or read(actor, "isAsleep") or read(actor, "isDead") or read(actor, "getVehicle") then return false end
    local orders = ordersFor(actor)
    if orders and (orders.order ~= "base_duty" or orders.expeditionMember or orders.expeditionMoving) then
        return false
    end
    local senses = SC.Senses and SC.Senses.cached and SC.Senses.cached(actor) or snapshot
    if (tonumber(senses and senses.immediateCount) or 0) > 0 then return false end
    return not (SC.BaseAlert and SC.BaseAlert.preempts and SC.BaseAlert.preempts(actor))
end

local function zoneFor(base, zoneId)
    for _, zone in ipairs(base.zones) do
        if zone.kind == "fishing" and zone.id == zoneId then return zone end
    end
end

local function safeStand(square, actor)
    if not square or SC.Topology.squareIsWater(square) or not U().isSquareFree(square)
        or not life().withinWorkReach(square) then return false end
    local hazards = SC.Topology.squareHazards(square)
    return not hazards.fire and not hazards.explosiveTrap
        and not U().movingBlocker(square, actor)
end

local function squares(row)
    return U().gridSquare(row.x, row.y, 0), U().gridSquare(row.bx, row.by, 0)
end

local function owned(row, square)
    local object, reason = SC.NativeFishingNets.find(square)
    local data = read(object, "getModData")
    if object and data and data[OBJECT_TAG] == row.id then return object end
    if reason or not square then return nil, reason or "fishing_net_water_unloaded" end
    return nil, "fishing_net_replaced"
end

-- A pulled net's carrier who died, left camp or went off duty can't finish
-- the return. The net stays with them; the camp stops counting it.
local function carrierGone(base, row)
    local id = row.returner
    local resident = life().resident(id)
    if not resident or resident.baseId ~= base.id or resident.duty ~= true then return true end
    local work = SC.BaseWork
    if work and work.workerUnregistered and work.workerUnregistered(id) then return true end
    local record = SC.Registry and SC.Registry.byId and SC.Registry.byId(id)
    return record ~= nil and record.actor ~= nil and U().isDead(record.actor) == true
end

local function needsRecovery(base, row, dutyAngler)
    return row.retiring == true or not zoneFor(base, row.zoneId) or not dutyAngler
end

function Nets.needsRecovery(actor)
    local base = life().active()
    if not base or not base.fishingNets or #base.fishingNets == 0 then return false end
    if pending and pending.actor == actor then return true end
    local dutyAngler = life().hasDutyAngler()
    local id = U().idOf(actor)
    for _, row in ipairs(base.fishingNets) do
        if row.returner then
            if row.returner == id then return true end
        elseif needsRecovery(base, row, dutyAngler) then return true end
    end
    return false
end

local function removeRow(base, row)
    for index, existing in ipairs(base.fishingNets) do
        if existing == row then table.remove(base.fishingNets, index); return end
    end
end

local function available(actor, base, location, zone)
    if not location then return false end
    local land = U().loadedSquare(location.bank)
    local water = U().loadedSquare(location.water)
    local object, why = SC.NativeFishingNets.find(water)
    if (zone or location.zoneId) == nil or not water or not SC.Topology.squareIsWater(water)
        or object or why or not safeStand(land, actor) or not U().canSee(land, water) then return false end
    local x, y = math.floor(location.water.x), math.floor(location.water.y)
    for _, row in ipairs(base.fishingNets) do
        if row.x == x and row.y == y then return false end
    end
    return true
end

local function due(age, base)
    if not age or age < 8 then return false end
    if age >= 12 or base.settings.workOutsideAtNight then return true end
    local hour = getGameTime():getTimeOfDay()
    local morning, evening = 7, 19
    if hour >= morning and hour < morning + 2 or hour >= evening - 1 then return true end
    local nextVisit = hour < morning and morning or evening
    return age + nextVisit - hour > 12
end

local function returnDestination(actor, item)
    for _, category in ipairs({ "tools", "general" }) do
        for _, storage in ipairs(life().storageRows(category)) do
            local container = life().resolveContainer(storage)
            if container and life().storageAcceptsDeposit(storage, container)
                and U().containerHasRoom(container, actor, item) then return storage, container end
        end
    end
end

local function keepNet(actor, base, row, state, item)
    if state.depositing then
        local stopped = SC.BaseWork.cancelHabitWithdrawal(actor, state, "fishing_net_kept")
        if stopped ~= true then return true, "fishing_net_storage_wait" end
    end
    local data = item and read(item, "getModData")
    if data then data[RETURN_TAG] = nil end
    removeRow(base, row)
    returns[actor] = nil
    return true, "fishing_net_kept"
end

local function deliverReturned(actor, base, row)
    local state = returns[actor]
    if not state or state.row ~= row then
        state = { row = row, since = now() }
        returns[actor] = state
    end
    local function waiting()
        state.waitingSince = state.waitingSince or now()
        if now() - state.waitingSince >= STORE_WAIT_MS then
            return keepNet(actor, base, row, state, state.item)
        end
        return true, "fishing_net_storage_wait"
    end
    local item = state.item
    if not item then
        for _, candidate in ipairs(U().inventoryItemsDeep(U().inventory(actor), 256, 12)) do
            local data = read(candidate, "getModData")
            if data and data[RETURN_TAG] == row.id then item = candidate; break end
        end
    end
    if not item then
        removeRow(base, row)
        returns[actor] = nil
        return nil
    end
    state.item = item
    if now() - state.since >= STORE_LIMIT_MS then return keepNet(actor, base, row, state, item) end
    local inventory = U().inventory(actor)
    local source = read(item, "getContainer")
    if source ~= inventory then
        if not source or read(source, "getOutermostContainer") ~= inventory
            or not U().inventoryContains(source, item) then
            returns[actor] = nil
            return true, "fishing_net_storage_wait"
        end
        if U().transferItemVerified(source, inventory, item) ~= true then return waiting() end
    end
    local storage, container = returnDestination(actor, item)
    if not storage then return waiting() end
    local handled, why = SC.BaseWork.depositToStorage(actor, state, storage, container, item,
        { storageCategory = storage.category })
    if handled and why == "base_supply_returned" then
        item:getModData()[RETURN_TAG] = nil
        removeRow(base, row)
        returns[actor] = nil
        return true, "fishing_net_stored"
    end
    if not handled then return waiting() end
    state.waitingSince, state.depositing = nil, true
    return true, why
end

local function release(plan, reason)
    local actor, supply = plan.actor, plan.supply
    if plan.handle then
        local cancelled, why = SC.NativeActions.cancelFishingNetAction(actor, plan.handle, reason)
        if not cancelled then return false, why end
    end
    if supply and supply.storage then
        local cancelled, why = SC.BaseWork.cancelHabitWithdrawal(actor, plan.transfer, reason)
        if not cancelled then return false, why end
        if plan.borrowed and read(supply.item, "getContainer") == U().inventory(actor)
            and life().storage(supply.storage.id) == supply.storage
            and life().storageAcceptsDeposit(supply.storage, supply.container) == true then
            SC.BaseWork.restoreToStorage(actor, supply.storage, supply.container, supply.item)
        end
    end
    if pending == plan then pending = nil end
    if plan.walking then SC.Navigation.cancel(actor, reason) end
    return true
end

function Nets.cancel(actor, reason)
    local plan = pending
    if plan and plan.actor == actor then
        if plan.token and SC.ActionSupervisor.isCurrent(plan.token) then
            return SC.ActionSupervisor.cancel(actor, reason or "fishing_net_cancelled", nil, true)
        end
        return release(plan, reason)
    end
    if returns[actor] then
        if not SC.BaseWork.cancelHabitWithdrawal(actor, returns[actor], reason) then return false end
        returns[actor] = nil
    end
    return true
end

function Nets.active(actor)
    return pending ~= nil and pending.actor == actor
end

local function abandonPlan(plan, reason)
    retryAt[plan.actor] = now() + SCAN_RETRY_MS
    local stopped, why = Nets.cancel(plan.actor, reason)
    return stopped ~= true, why
end

local function newPlan(base, actor, operation, row, supply)
    local orders = ordersFor(actor)
    return { base = base, actor = actor, operation = operation, row = row,
        supply = supply, transfer = {}, startedAt = now(), serial = orders and orders.commandSerial }
end

local function planValid(plan, stand, water, snapshot)
    local actor, base, row, regular = plan.actor, plan.base, plan.row, plan.operation ~= "remove"
    local orders = ordersFor(actor)
    if plan.serial ~= (orders and orders.commandSerial) or not permitted(actor, base, regular, snapshot)
        or not safeStand(stand, actor) or not water or not SC.Topology.squareIsWater(water)
        or not U().canSee(stand, water) then return false end
    if plan.operation == "place" then
        local object, reason = SC.NativeFishingNets.find(water)
        return #base.fishingNets < CAPACITY and zoneFor(base, row.zoneId) ~= nil
            and not object and not reason
    end
    local object = owned(row, water)
    if plan.operation == "remove" then
        return object ~= nil and needsRecovery(base, row, life().hasDutyAngler())
    end
    return object ~= nil and not needsRecovery(base, row, true)
end

local function settle(plan, effect)
    local base, row, actor = plan.base, plan.row, plan.actor
    if plan.operation == "place" then
        local data = read(effect.object, "getModData")
        if not data then return false end
        data[OBJECT_TAG] = row.id
        base.fishingNets[#base.fishingNets + 1] = row
    end
    for _, item in ipairs(effect.catches or {}) do
        SC.Fishing.acceptNetCatch(actor, item)
    end
    local recovered = effect.recovered or effect.broken
    if recovered then
        local data = recovered:getModData()
        data[RETURN_TAG] = row.id
        row.returner = U().idOf(actor)
    end
    return true
end

local function startNative(plan, stand, water, snapshot)
    local actor, row = plan.actor, plan.row
    local supervisor = SC.ActionSupervisor
    local token = supervisor.begin(actor, {
        owner = "fishing_net", action = activity[plan.operation],
        priority = supervisor.Priority.WORK, targetKey = U().squareKey(row),
        requiresVisual = false,
        onCancel = function(_, why) return release(plan, why) end,
    })
    if not token then return false end
    plan.token = token
    if supervisor.reserve(token, water, "native_fishing_net") ~= true
        or plan.supply and supervisor.reserve(token, plan.supply.item, "fishing_net_supply") ~= true then
        supervisor.fail(token, "fishing_net_reserved")
        return false
    end
    local accepted, reason, handle = SC.NativeActions.startFishingNetAction(actor, {
        operation = plan.operation, stand = stand, square = water, token = token,
        object = owned(row, water), item = plan.supply and plan.supply.item,
        valid = function()
            local current = squares(row)
            return current == water and planValid(plan, stand, water, snapshot)
        end,
        commit = function(effect)
            if not supervisor.transition(token, "committing") then return false end
            return supervisor.commit(token, effect)
        end,
        settle = function(effect) return settle(plan, effect) end,
    })
    plan.handle = handle
    if accepted then supervisor.transition(token, "animating"); return true, reason end
    return false, reason
end

local function updatePlan(plan, snapshot)
    local actor, supply, supervisor = plan.actor, plan.supply, SC.ActionSupervisor
    if plan.handle then
        local phase, why, effect = SC.NativeActions.fishingNetActionStatus(actor, plan.handle)
        if phase == "active" then
            local water, stand = squares(plan.row)
            if not planValid(plan, stand, water, snapshot) then
                return abandonPlan(plan, "fishing_net_context_changed")
            end
            return true, why or activity[plan.operation]
        end
        if phase == "completed" and effect then
            supervisor.transition(plan.token, "verifying")
            release(plan, why)
            supervisor.complete(plan.token, "fishing_net_verified")
            return true, effect.broken and "fishing_net_broke" or why
        end
        return abandonPlan(plan, why)
    end
    if now() - plan.startedAt > WORK_TIMEOUT_MS then return abandonPlan(plan, "fishing_net_timeout") end
    local water, stand = squares(plan.row)
    if not planValid(plan, stand, water, snapshot) then return abandonPlan(plan, "fishing_net_site_changed") end
    if supply and supply.storage and not plan.borrowed
        and read(supply.item, "getContainer") ~= U().inventory(actor) then
        local handled, why = SC.BaseWork.withdrawFromStorage(actor, plan.transfer,
            supply.storage, supply.container, supply.item)
        if not handled then return abandonPlan(plan, why) end
        if why == "base_supply_taken" then plan.borrowed = true end
        return true, "fishing_net_collecting_supplies"
    end
    if read(actor, "getCurrentSquare") ~= stand then
        local moving, why = SC.Navigation.request(actor, stand, "walk", {
            action = "move_to_fishing_net", targetSquare = stand, requireSameSquare = true, workReach = true,
        })
        if not moving then return abandonPlan(plan, why) end
        plan.walking = true
        return true, "fishing_net_approach"
    end
    if plan.walking then
        SC.Navigation.cancel(actor, "fishing_net_arrived")
        plan.walking = nil
    end
    local accepted, why = startNative(plan, stand, water, snapshot)
    if not accepted then return abandonPlan(plan, why) end
    return true, why
end

local function seek(actor)
    local search = searches[actor]
    if not search then
        search = { bait = {}, gear = {}, shore = {} }
        searches[actor] = search
    end
    return search
end

local function findBait(actor, search)
    if now() < (search.baitAt or 0) then return nil end
    local bait, finished = SC.Fishing.netSupply(actor, search.bait, "net_bait")
    if finished and not bait then search.baitAt = now() + SCAN_RETRY_MS end
    return bait
end

local function choose(actor, base, regular)
    local dutyAngler = life().hasDutyAngler()
    local check, checkAge, baitable
    for index = #base.fishingNets, 1, -1 do
        local row = base.fishingNets[index]
        if not row.returner then
            if needsRecovery(base, row, dutyAngler) then row.retiring = true end
            local water, stand = squares(row)
            local object, reason = owned(row, water)
            if object and safeStand(stand, actor) then
                if row.retiring then
                    return newPlan(base, actor, "remove", row)
                elseif regular then
                    local age = SC.NativeFishingNets.age(water)
                    if due(age, base) and (not checkAge or age > checkAge) then
                        check, checkAge = row, age
                    elseif age and age < 8 and not SC.NativeFishingNets.baitStrength(water) then
                        baitable = row
                    end
                end
            elseif not object and reason == "fishing_net_replaced" then
                table.remove(base.fishingNets, index)
            end
        elseif carrierGone(base, row) then
            table.remove(base.fishingNets, index)
        end
    end
    if not regular then return nil end
    local _, _, load = U().inventoryLoad(actor)
    if load and load >= 0.70 then return nil end
    if check then return newPlan(base, actor, "check", check) end
    local search = seek(actor)
    if baitable then
        local bait = findBait(actor, search)
        if bait then return newPlan(base, actor, "bait", baitable, bait) end
    end
    if #base.fishingNets >= CAPACITY or now() < (search.gearAt or 0) then return nil end
    if not base.settings.workOutsideAtNight and getGameTime():getTimeOfDay() >= 13 then return nil end
    local supply, searched = SC.Fishing.netSupply(actor, search.gear, "net_item")
    if not supply then
        if searched then search.gearAt = now() + SCAN_RETRY_MS end
        return nil
    end
    local site, why = SC.Fishing.surveyNetBank(actor, search.shore,
        function(location, zone) return available(actor, base, location, zone) end)
    if not site then
        if why == "no_fishing_water" or why == "fishing_zone_missing" then
            search.shore = {}
            search.gearAt = now() + SCAN_RETRY_MS
        end
        return nil
    end
    local point = { x = math.floor(site.water.x), y = math.floor(site.water.y), z = 0,
        bx = site.bank.x, by = site.bank.y, zoneId = site.zoneId }
    point.id = base.id .. ":net:" .. point.x .. ":" .. point.y .. ":" .. now()
    return newPlan(base, actor, "place", point, supply)
end

function Nets.update(actor, snapshot, regular, hasCatch)
    local base = life().active()
    if not base or not base.fishingNets or not SC.NativeActions
        or not SC.NativeActions.startFishingNetAction then return false end
    if pending then
        if pending.actor ~= actor then return false end
        return updatePlan(pending, snapshot)
    end
    local id = U().idOf(actor)
    for _, row in ipairs(base.fishingNets) do
        if row.returner and row.returner == id then return deliverReturned(actor, base, row) end
    end
    if not permitted(actor, base, regular, snapshot) or now() < (retryAt[actor] or 0) then return false end
    local plan = choose(actor, base, regular)
    if not plan then return false end
    if hasCatch then return false, "fishing_net_delivery_first" end
    pending = plan
    return updatePlan(plan, snapshot)
end

function Nets.abandon(base)
    if pending and pending.base == base then
        local stopped, why = Nets.cancel(pending.actor, "camp_abandoned")
        if not stopped then return false, why end
    end
    local count = 0
    for carrier, state in pairs(returns) do
        for _, row in ipairs(base.fishingNets or {}) do
            if state.row == row and Nets.cancel(carrier, "camp_abandoned") ~= true then
                return false, "fishing_net_cancel_pending"
            end
        end
    end
    for _, row in ipairs(base.fishingNets or {}) do
        local water = squares(row)
        local object, why = owned(row, water)
        if not row.returner and (object or why == "fishing_net_water_unloaded") then count = count + 1 end
    end
    base.fishingNetsLeftBehind = count
    return true
end

function Nets.reset(actor)
    if actor then
        Nets.cancel(actor, "fishing_net_reset")
        searches[actor], retryAt[actor], returns[actor] = nil, nil, nil
        return
    end
    if pending then Nets.cancel(pending.actor, "fishing_net_reset") end
    for carrier in pairs(returns) do Nets.cancel(carrier, "fishing_net_reset") end
    searches = setmetatable({}, { __mode = "k" })
    returns = setmetatable({}, { __mode = "k" })
    retryAt = setmetatable({}, { __mode = "k" })
end

return Nets
