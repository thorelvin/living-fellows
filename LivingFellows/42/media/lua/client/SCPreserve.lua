-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Lifecycle = SC.Lifecycle or {}
if SC.Preserve then return SC.Preserve end
pcall(require, "SCPreserveRack")
pcall(require, "SCPreserveJar")

local Preserve = {}
SC.Preserve = Preserve
local INPUT, RESERVE = "preservation_supplies", "preserved_reserve"
local MARK = "SC_PreservationJob"
local surveys = setmetatable({}, { __mode = "k" })
local running = setmetatable({}, { __mode = "k" })
local phases = {
    gather = true, load = true, starting = true, drying = true, ready = true,
    jarring = true, heat_load = true, heating = true, deliver = true, review = true,
}

local function util() return SC.GameplayUtil end
local function life() return SC.BaseLife end
local function call(value, method, ...)
    return (util().call(value, method, ...))
end
local function gameHours()
    return type(getGameTime) == "function" and tonumber(call(getGameTime(), "getWorldAgeHours")) or 0
end

local function markIndex(base, object)
    local reference = life().describeObject(object, false)
    if not reference or not reference.objectId then return nil end
    for index, row in ipairs(base and base.preserveRacks or {}) do
        if row.objectId == reference.objectId then return index end
    end
end

function Preserve.rackKind(object)
    return SC.PreserveRack and SC.PreserveRack.describe(object)
end

function Preserve.isRackMarked(object)
    return markIndex(life().active(), object) ~= nil
end

function Preserve.markRack(object)
    local base = life().active()
    if not base or not life().isInside(object) or not Preserve.rackKind(object) then
        return false, "preserve_rack_unavailable"
    end
    if markIndex(base, object) then return true end
    local ref = life().describeObject(object, true)
    if not ref or not ref.objectId then return false, "preserve_rack_unavailable" end
    base.preserveRacks = base.preserveRacks or {}
    if #base.preserveRacks >= (util().config("baseMaxMaintenanceTargets")) then
        return false, "preserve_rack_limit"
    end
    base.preserveRacks[#base.preserveRacks + 1] = ref
    return true
end

function Preserve.unmarkRack(object)
    local base = life().active()
    local index = markIndex(base, object)
    if not index then return false, "preserve_rack_unavailable" end
    table.remove(base.preserveRacks, index)
    return true
end

function Preserve.status()
    local base = life().active()
    local survey = base and surveys[base]
    return survey and survey.reason
end

local function resolveStation(job)
    local target = job.target
    return SC.CampJobs.resolveJobObject(job, target.station,
        target.method == "rack" and "preserve_rack_unloaded" or "preserve_oven_unloaded")
end

function Preserve.claimable(job)
    local target = job.target
    if not target or not phases[target.phase] then return false end
    if target.phase == "review" and not target.ovenOwned then
        local current = util().nowMs()
        if current < (job.retryAt or 0) then return false end
        local _, reason = resolveStation(job)
        if SC.CampJobs.matchRetryRule("targetGone", job, reason) then return true end
        -- A successor may settle a missing station, but the outstanding
        -- batch stays in review while the station can still be recovered.
        local check = SC.CampJobs.matchRetryRule("waiting", job, "camp_job_target_gone")
        job.retryAt = current + check.delayMs
        return false
    end
    return target.phase ~= "drying" or gameHours() >= (target.nextCheck or 0)
end

function Preserve.mustTendHeat(_, job)
    local target = job and job.target
    return job and job.type == "preserve" and target
        and (target.phase == "heating" or target.ovenOwned == true)
end

function Preserve.canLeaveDuty(actorId)
    local base = life().active()
    for _, job in ipairs(base and base.jobs or {}) do
        if Preserve.mustTendHeat(nil, job) and job.target.ovenOwned
            and (job.assignedId == actorId or job.reservedBy == actorId) then
            local object = life().resolveObject(job.target.station)
            local oven = object and SC.PreserveJar and SC.PreserveJar.ovenStatus(object)
            if oven and oven.active and oven.powered then return false, "chef_hot_cook_in_progress" end
        end
    end
    return true
end

function Preserve.ovenReserved(oven)
    local ref = life().describeObject(oven, false)
    if not ref or not ref.objectId then return false end
    local base = life().active()
    for _, job in ipairs(base and base.jobs or {}) do
        local target = job.type == "preserve" and job.target
        if target and target.method == "jar" and target.station.objectId == ref.objectId then
            return true
        end
    end
    return false
end

local function hasDeposit(category)
    return #life().depositStorageRows(category) > 0
end

function Preserve.notePlayerRackMutation(object)
    local base = life().active()
    if not base then return end
    local ref = life().describeObject(object, false)
    if not ref or not ref.objectId then return end
    for _, job in ipairs(base.jobs) do
        local target = job.type == "preserve" and job.target
        if target and target.method == "rack" and target.phase ~= "gather"
            and (target.phase ~= "deliver" or target.collectPending)
            and target.station.objectId == ref.objectId then
            target.disturbed = true
        end
    end
end

local function itemAge(item)
    return tonumber(call(item, "getAge")) or 0
end

local function validIngredient(item, actor)
    if not item or not util().modData(item) or call(item, "isRotten") == true
        or call(item, "isFrozen") == true or call(item, "isPoisonous") == true
        or (tonumber(call(item, "getPoisonPower")) or 0) > 0
        or call(item, "isBurnt") == true or call(item, "isFavorite") == true then return false end
    return not SC.WorkTransport or not SC.WorkTransport.foreignProtected(item, actor)
end

local function candidateGroup(item, kind)
    local rack, jar = SC.PreserveRack, SC.PreserveJar
    if rack and (rack.recipeFor("herb", kind) or rack.recipeFor("grain", kind)) then return kind end
    return jar and jar.inputGroup(item)
end

local function advanceSurvey(survey, actor)
    local storage = survey.sources[survey.index]
    if not storage then return true end
    local container = life().resolveContainer(storage)
    local items = container and call(container, "getItems")
    local size = util().listSize(items)
    if not survey.limits or survey.container ~= container then
        survey.limits, survey.container = {}, container
    end
    if items then
        util().each(items, 24, function(item)
            local kind = util().itemType(item)
            if not kind then return end
            local group = candidateGroup(item, kind)
            if group == nil or (survey.groupCount[group] or 0) >= 20
                or not validIngredient(item, actor) then return end
            local limit = survey.limits[kind]
            if limit == nil then
                limit = life().availableCountExact(storage, kind, false, container)
            end
            if limit > 0 then
                local index = #survey.candidates + 1
                survey.candidates[index] = { item = item, storageId = storage.id,
                    age = itemAge(item), order = index }
                survey.groupCount[group] = (survey.groupCount[group] or 0) + 1
                limit = limit - 1
            end
            survey.limits[kind] = limit
        end, survey.offset)
    end
    survey.offset = survey.offset + 24
    if survey.offset >= size then
        survey.index, survey.offset, survey.limits = survey.index + 1, 0, nil
    end
    return survey.sources[survey.index] == nil
end

local function stationTarget(station, method, selection, recipe, output, produce)
    local entries = {}
    for group, rows in ipairs(selection) do
        for _, row in ipairs(rows) do
            local id = util().itemStableId(row.item, true)
            if not id then return nil end
            entries[#entries + 1] = { id = id, storageId = row.storageId, group = group }
        end
    end
    return { method = method, phase = "gather", station = station,
        x = station.x, y = station.y, z = station.z, recipe = recipe, outputType = output,
        produceType = produce, entries = entries }
end

local function selectedRack(base, candidates, occupied, actor)
    local rack = SC.PreserveRack
    if not rack then return nil end
    local inventory = call(actor, "getInventory")
    local capacity = tonumber(call(inventory, "getEffectiveCapacity", actor))
    local weight = tonumber(call(inventory, "getCapacityWeight"))
    local room = capacity and weight and math.max(0, capacity - weight) or math.huge
    for _, ref in ipairs(base.preserveRacks or {}) do
        local object
        if not occupied[ref.objectId] then object = life().resolveObject(ref) end
        local inspection = object and rack.inspect(object, actor)
        if inspection and inspection.available and inspection.vacant and life().isInside(object)
            and hasDeposit(inspection.kind == "herb" and "food" or RESERVE) then
            local inputs, recipe, remaining = {}, nil, room
            for _, row in ipairs(candidates) do
                local entry = rack.recipeFor(inspection.kind, row.item)
                local load = entry and util().itemWeight(row.item)
                -- The stock grain output is a one-unit sheaf. Budget at
                -- least that much space for each input that we accept.
                if load and inspection.kind == "grain" then load = math.max(load, 1) end
                if entry and load and load <= remaining and (not recipe or entry.id == recipe.id) then
                    remaining = remaining - load
                    recipe = entry
                    inputs[#inputs + 1] = row
                    if #inputs == 20 then break end
                end
            end
            if recipe then
                return stationTarget(ref, "rack", { inputs }, recipe.id, recipe.output, recipe.input)
            end
        end
    end
end

local function selectedJar(base, survey, occupied, actor)
    local jar, chef = SC.PreserveJar, SC.ChefWork
    if not jar or not chef or not chef.preservationOvens then return nil, "preserve_oven_unavailable" end
    if not hasDeposit(RESERVE) then return nil, "preserve_destination_missing" end
    if survey.jarActor ~= actor then
        survey.jarActor = actor
        survey.jarPlan, survey.jarReason = jar.select(actor, survey.candidates)
    end
    local plan, reason = survey.jarPlan, survey.jarReason
    if not plan then return nil, reason end
    local ovens = chef.preservationOvens(base)
    if not ovens then return nil, nil, true end
    local best, nearest
    for _, oven in ipairs(ovens) do
        local status = jar.ovenStatus(oven)
        local ref = status and status.powered and not status.active and life().describeObject(oven, true)
        if ref and ref.objectId and not occupied[ref.objectId] then
            local at, targets = util().directInteractionAccess(actor, oven)
            local distance = util().distance(actor, oven)
            if (at or #targets > 0) and (not nearest or distance < nearest) then
                best, nearest = ref, distance
            end
        end
    end
    if not best then return nil, "preserve_oven_unavailable" end
    return stationTarget(best, "jar", plan.groups, "MakeJar", plan.outputType, plan.produceType)
end

function Preserve.ensureAutomaticJob(actor)
    local base = life().active()
    if not base then return end
    local survey, hours = surveys[base], gameHours()
    if not survey or hours >= survey.nextHour then
        local sources = {}
        for _, row in ipairs(life().storageRows(INPUT)) do
            if row.withdrawals ~= false then sources[#sources + 1] = row end
        end
        survey = { nextHour = hours + 1, sources = sources, index = 1, offset = 0,
            candidates = {}, groupCount = {}, lastMethod = survey and survey.lastMethod }
        surveys[base] = survey
    end
    if survey.done then return end
    if not advanceSurvey(survey, actor) then return end
    if #survey.candidates == 0 then
        survey.done = true
        if #survey.sources > 0 then survey.reason = "preserve_supplies_missing" end
        return
    end
    local occupied = {}
    for _, job in ipairs(base.jobs) do
        if job.type == "preserve" and job.target and job.target.station then
            occupied[job.target.station.objectId] = true
        end
    end
    if not survey.sorted then
        table.sort(survey.candidates, function(left, right)
            if left.age ~= right.age then return left.age > right.age end
            return left.order < right.order
        end)
        survey.sorted = true
    end
    local target, reason, surveying
    if survey.lastMethod == "jar" then target = selectedRack(base, survey.candidates, occupied, actor) end
    if not target then target, reason, surveying = selectedJar(base, survey, occupied, actor) end
    if not target and survey.lastMethod ~= "jar" then target = selectedRack(base, survey.candidates, occupied, actor) end
    if not target and surveying then return end
    survey.done, survey.candidates, survey.jarPlan, survey.jarActor = true, nil, nil, nil
    if target then
        -- An unassigned priority-one job yields to an assigned meal, and a
        -- second Chef can collect a batch once the rack has finished.
        local okay, result = life().enqueueJob({ type = "preserve", priority = 1, target = target })
        if okay then survey.lastMethod = target.method else survey.reason = result end
    else
        survey.reason = reason or "preserve_supplies_missing"
    end
end

local function itemById(items, id)
    for _, item in ipairs(items) do
        if util().itemStableId(item, false) == id then return item end
    end
end

local function inventoryItem(container, id)
    if not container then return nil end
    local result
    util().each(call(container, "getItems"), math.huge, function(item)
        if util().itemStableId(item, false) == id then result = item return false end
    end)
    return result
end

local function tagged(item, job)
    local data = item and util().modData(item)
    return data and data[MARK] == job.id
end

local function tag(item, job)
    local data = item and util().modData(item)
    local id = data and util().itemStableId(item, true)
    if not id or not SC.Custody.mark(item, MARK, job.id) then return nil end
    return id
end

local function clearTag(item, id)
    if id == nil then
        local data = util().modData(item)
        id = data and data[MARK]
    end
    SC.Custody.unmark(item, MARK, id)
end

local function at(actor, object, intent)
    local access, targets, reason = util().directInteractionAccess(actor, object)
    if access then return true end
    if reason == "no_interaction_targets" then return false, reason, true end
    local handled, why = SC.Navigation.requestAny(actor, targets, "walk", {
        action = intent, object = object, targetSquare = util().squareOf(object),
        arrivalDistance = 0.35, requireSameSquare = true, continuousApproach = true,
        workCampOnly = true,
    })
    return false, why or reason, not handled
end

local function send(actor, source, destination, item)
    if not util().canRemoveFromContainer(source, actor, item)
        or not util().containerHasRoom(destination, actor, item) then return false end
    return util().transferItemVerified(source, destination, item)
end

local function review(job, detail)
    job.target.phase = "review"
    if SC.Diagnostics then
        SC.Diagnostics.report("base-job", job.id, "preservation review", detail)
    end
    return false, "preserve_needs_review", true
end

local function shelf(entry)
    local row = life().storage(entry.storageId)
    if not row or row.category ~= INPUT then return nil end
    local container, object = life().resolveContainer(row)
    return row, container, object
end

local function gather(actor, inventory, job, object)
    local target = job.target
    if target.method == "jar" and target.verifiedOven ~= true then
        local status = SC.PreserveJar.ovenStatus(object)
        if not status or not status.powered then return false, "preserve_oven_unavailable", true end
        local reached, reason, terminal = at(actor, object, "preserve_oven")
        if not reached then return not terminal, reason, terminal end
        target.verifiedOven = true
    elseif target.method == "rack" and not Preserve.isRackMarked(object) then
        if job.assignedId then return review(job, "marked rack removed while holding supplies") end
        return true, "preserve_rack_unmarked", false, true
    end
    for _, entry in ipairs(target.entries) do
        local carried = inventoryItem(inventory, entry.id)
        if not carried then
            local row, source, sourceObject = shelf(entry)
            if not source then return false, "preserve_supplies_missing", true end
            local item = inventoryItem(source, entry.id)
            if not item or (not tagged(item, job) and not validIngredient(item, actor)) then
                if job.assignedId then return review(job, "selected ingredient moved or spoiled") end
                return true, "preserve_supplies_changed", false, true
            end
            if row.withdrawals == false
                or life().availableCountExact(row, util().itemType(item), false, source) < 1 then
                return false, "preserve_supplies_missing", true
            end
            local reached, reason, terminal = at(actor, sourceObject, "preserve_collect_supplies")
            if not reached then return not terminal, reason, terminal end
            if not tag(item, job) then return review(job, "ingredient identity could not be marked") end
            local moved, detail = send(actor, source, inventory, item)
            if detail == "transfer_rollback_failed" then
                job.assignedId = util().idOf(actor)
                return review(job, "ingredient transfer rollback failed")
            end
            if not moved then
                if util().inventoryContains(source, item) then clearTag(item, job.id) end
                return false, "preserve_transfer_blocked", true
            end
            job.assignedId = util().idOf(actor)
            return true, "preserve_collect_supplies"
        elseif not tagged(carried, job) then
            return review(job, "supplies held outside their receipt")
        end
    end
    target.phase = target.method == "jar" and "jarring" or "load"
    return true, "preserve_supplies_ready"
end

local function exactRackInputs(inspection, target)
    local expected = {}
    for _, entry in ipairs(target.entries) do expected[entry.id] = true end
    local ids, found = {}, {}
    for _, item in ipairs(inspection.inputs) do
        local id = util().itemStableId(item, false)
        local nativeId = call(item, "getID")
        if not id or not expected[id] or not nativeId or found[id] then return nil end
        ids[#ids + 1] = nativeId
        found[id] = true
    end
    return ids, found
end

local function rackUpdate(actor, inventory, state, job, object)
    local rack, target = SC.PreserveRack, job.target
    if target.disturbed == true then return review(job, "player changed the rack batch") end
    local inspection = rack.inspect(object, actor)
    if not inspection then return review(job, "rack identity changed") end
    local function owned() return life().job(job.id) == job and job.reservedBy == util().idOf(actor) end
    if state.rackOp then
        local done, reason = rack.poll(actor, state)
        if done == nil then return true, "preserve_rack_action" end
        local operation = state.rackOp
        state.rackOp = nil
        if not done then return review(job, reason) end
        if operation == "start" then
            target.phase, target.nextCheck = "drying", gameHours() + 0.25
            job.assignedId = nil
            life().releaseJob(job.id, util().idOf(actor), "preserve_drying")
            return true, "preserve_drying"
        end
        if target.phase == "ready" then job.assignedId = util().idOf(actor) end
        return true, "preserve_rack_action"
    end
    if target.phase == "starting" then
        -- The start request may have been saved before the engine applied it.
        -- Never submit the same request again after an ambiguous interruption.
        if not inspection.active and not inspection.startRequested and #inspection.outputs == 0 then
            return review(job, "native rack start could not be confirmed")
        end
        target.phase = "drying"
        job.assignedId = nil
    end
    if target.phase == "drying" then

        if inspection.active or inspection.startRequested then
            target.nextCheck = gameHours() + 0.25
            life().releaseJob(job.id, util().idOf(actor), "preserve_drying")
            return true, "preserve_drying"
        end
        if #inspection.outputs ~= #target.entries or #inspection.inputs ~= 0 then
            return review(job, "rack contents changed before collection")
        end
        local outputs = {}
        for _, item in ipairs(inspection.outputs) do
            if util().itemType(item) ~= target.outputType then
                return review(job, "different output occupied the rack")
            end
            local id = tag(item, job)
            if not id then return review(job, "drying output lacked a stable identity") end
            outputs[#outputs + 1] = id
        end
        target.phase, target.outputs = "ready", outputs
    end
    local reached, reason, terminal = at(actor, object, "preserve_rack")
    if not reached then return not terminal, reason, terminal end
    if target.phase == "load" then
        if not Preserve.isRackMarked(object) or inspection.active or #inspection.outputs > 0 then
            return review(job, "rack taken before batch start")
        end
        local ids, found = exactRackInputs(inspection, target)
        if not ids then return review(job, "different inputs occupied the rack") end
        if #ids < #target.entries then
            for _, entry in ipairs(target.entries) do
                if not found[entry.id] then
                    local item = inventoryItem(inventory, entry.id)
                    if not tagged(item, job) then return review(job, "rack ingredient moved") end
                    local queued, why = rack.beginAdd(actor, state, object, item, ids, owned)
                    if queued then state.rackOp = "add" end
                    return queued == true, why or "preserve_load", not queued
                end
            end
        end
        local queued, why = rack.beginStart(actor, state, object, target.recipe, ids, owned)
        if queued then state.rackOp, target.phase = "start", "starting" end
        return queued == true, why or "preserve_drying", not queued
    end
    if target.phase == "ready" then
        local carried = 0
        for _, id in ipairs(target.outputs) do
            local item = inventoryItem(inventory, id)
            if not item then
                item = itemById(inspection.outputs, id)
                if not tagged(item, job) then return review(job, "drying output moved") end
                if not util().containerHasRoom(inventory, actor, item) then
                    if carried > 0 then
                        target.phase, target.collectPending = "deliver", true
                        return true, "preserve_ready"
                    end
                    return false, "preserve_transfer_blocked", true
                end
                local queued, why = rack.beginRemove(actor, state, object, item, owned)
                if queued then
                    job.assignedId = util().idOf(actor)
                    state.rackOp = "remove"
                end
                return queued == true, why or "preserve_collect_output", not queued
            end
            carried = carried + 1
        end
        target.phase, target.collectPending = "deliver", nil
    end
    return true, "preserve_ready"
end

local function queueFor(actor)
    return ISTimedActionQueue and ISTimedActionQueue.getTimedActionQueue(actor)
end

local function queueNative(actor, state, action)
    local queue = queueFor(actor)
    if not queue or not action or not queue.queue or #queue.queue > 0 then return false end
    state.action, state.started = action, util().nowMs()
    local queued = pcall(ISTimedActionQueue.add, action)
    if not queued or queue.current ~= action or queue.queue[1] ~= action then
        state.action, state.started = nil, nil
        return false
    end
    return true
end

local function stopNative(actor, state)
    local action = state.action
    if not action then return true end
    local queue = queueFor(actor)
    for index, pending in ipairs(queue and queue.queue or {}) do
        if pending == action then
            if index == 1 and action.action then action:forceStop()
            else table.remove(queue.queue, index) end
            break
        end
    end
    state.action = nil
    return true
end

local function ovenResult(state, target, enabled, changed, failure)
    state.actionDone = true
    if changed then
        target.ovenOwned = enabled or nil
    elseif failure == "preserve_oven_already_set" then
        if not enabled then target.ovenOwned = nil end
    elseif failure == "preserve_oven_no_power" or failure == "preserve_oven_interrupted" then
        state.retryFailure = "preserve_oven_unavailable"
    else
        state.nativeFailure = failure or "oven action outcome unknown"
    end
end

local function jarUpdate(actor, inventory, state, job, object)
    local jar, target = SC.PreserveJar, job.target
    local status = jar.ovenStatus(object)
    if not status then return review(job, "preservation oven changed") end
    local heat = SC.ChefHeat
    if heat.ovenOccupied(object, job.id) then return false, "preserve_oven_unavailable", true end
    local function owned()
        return life().job(job.id) == job and job.reservedBy == util().idOf(actor)
            and life().resolveObject(target.station) == object
    end
    if state.nativeFailure then
        local reason = state.nativeFailure
        state.nativeFailure = nil
        return review(job, reason)
    end
    if state.retryFailure then
        local reason = state.retryFailure
        state.retryFailure = nil
        return false, reason, true
    end
    if state.action then
        if state.actionDone then
            state.action, state.actionDone = nil, nil
        elseif util().nowMs() - state.started > 90000 then
            return review(job, "native jar or oven action outcome unknown")
        else
            return true, "preserve_native_action"
        end
    end
    local reached, reason, terminal = at(actor, object, "preserve_oven")
    if not reached then return not terminal, reason, terminal end
    if target.phase == "jarring" then
        if target.craftQueued then return review(job, "native jar action could not be confirmed") end
        if not status.powered then return false, "preserve_oven_unavailable", true end
        local groups = { {}, {}, {}, {}, {}, {}, {} }
        for _, entry in ipairs(target.entries) do
            local item = inventoryItem(inventory, entry.id)
            if not tagged(item, job) then return review(job, "jar supplies moved") end
            table.insert(groups[entry.group], { item = item })
        end
        local action, why = jar.makeAction(actor, groups, target.outputType, function(item, failure, attempted)
            state.actionDone = true
            if life().job(job.id) ~= job then return end
            if attempted == false then
                target.craftQueued = nil
                local current = jar.ovenStatus(object)
                state.retryFailure = current and not current.powered and "preserve_oven_unavailable" or failure
                return
            end
            local id = item and tag(item, job)
            if id then target.outputs, target.phase = { id }, "heat_load"
            else state.nativeFailure = failure or "jar result could not be identified" end
        end, function()
            local current = jar.ovenStatus(object)
            return owned() and current and current.powered
        end)
        if not action then return false, why or "preserve_supplies_missing", true end
        if queueNative(actor, state, action) then target.craftQueued = true end
        return true, "preserve_jarring"
    end
    local id = target.outputs and target.outputs[1]
    local carried, heating = inventoryItem(inventory, id), inventoryItem(status.container, id)
    local item = carried or heating
    if not tagged(item, job) and not target.ovenOwned then return review(job, "sealed jar moved") end
    if target.phase == "heat_load" then
        if not status.powered then return false, "preserve_oven_unavailable", true end
        if not heating then
            local moved, detail = send(actor, inventory, status.container, item)
            if detail == "transfer_rollback_failed" then return review(job, "oven transfer rollback failed") end
            if not moved then return false, "preserve_transfer_blocked", true end
        end
        target.phase = "heating"
        return true, "preserve_heating"
    end
    if target.phase ~= "heating" and target.phase ~= "review" then return true, "preserve_ready" end
    local burned = item and call(item, "isBurnt") == true
    local unsafe = not item or call(item, "isRotten") == true or call(item, "isPoisonous") == true
        or (tonumber(call(item, "getPoisonPower")) or 0) > 0
    local cooked = jar.isCooked(item, target.outputType)
    if burned or cooked or unsafe or target.phase == "review" then
        local room, capacityReason = true, nil
        if heating then room, capacityReason = util().containerHasRoom(inventory, actor, item) end
        local transferred = not heating or room and send(actor, status.container, inventory, item)
        if target.ovenOwned and status.active then
            local action, why = heat.ownedToggle(actor, object, false, job, target.station,
                function(done, failure) ovenResult(state, target, false, done, failure) end,
                owned, jar.ovenStatus)
            if not action then return false, why, true end
            queueNative(actor, state, action)
            return true, "preserve_heating"
        end
        heat.proveOvenOff(object, job)
        target.ovenOwned = nil
        if not room then return false, capacityReason or "capacity_unavailable", true end
        if not transferred then return false, "preserve_transfer_blocked", true end
        if burned or unsafe or target.phase == "review" then
            return review(job, "jar unsafe or missing before collection")
        end
        target.phase = "deliver"
        return true, "preserve_ready"
    end
    if not status.powered then return false, "preserve_oven_unavailable", true end
    if carried then return review(job, "uncooked jar removed from oven") end
    if not status.active then
        local action, why = heat.ownedToggle(actor, object, true, job, target.station,
            function(done, failure) ovenResult(state, target, true, done, failure) end,
            owned, jar.ovenStatus)
        if not action then return false, why, true end
        queueNative(actor, state, action)
    end
    return true, "preserve_heating"
end

local function returnSupplies(actor, inventory, job)
    for _, entry in ipairs(job.target.entries) do
        local item = inventoryItem(inventory, entry.id)
        if item and tagged(item, job) then
            local row, destination, object = shelf(entry)
            if not destination or row.deposits == false
                or not util().containerHasRoom(destination, actor, item) then
                return false, "preserve_supplies_return_blocked", true
            end
            local reached, reason, terminal = at(actor, object, "preserve_return_supplies")
            if not reached then return not terminal, reason, terminal end
            local moved, detail = send(actor, inventory, destination, item)
            if detail == "transfer_rollback_failed" then return review(job, "supply return rollback failed") end
            if not moved then
                return false, "preserve_supplies_return_blocked", true
            end
            clearTag(item, job.id)
            return true, "preserve_return_supplies"
        end
    end
    return true, nil, false, true
end

local function deliver(actor, inventory, job)
    local target = job.target

    local category = target.method == "jar" or (SC.PreserveRack and SC.PreserveRack.recipeFor("grain", target.produceType))
    category = category and RESERVE or "food"
    local id = target.outputs and target.outputs[1]
    if not id then
        if target.method == "jar" then
            local handled, reason, terminal, done = returnSupplies(actor, inventory, job)
            if not done then return handled, reason, terminal end
        end
        return true, "preservation_delivered", false, true
    end
    local item = inventoryItem(inventory, id)
    if not item and target.method == "rack" and target.collectPending then
        target.phase, target.collectPending = "ready", nil
        return true, "preserve_collect_output"
    end
    if not tagged(item, job) or (target.method == "jar" and not SC.PreserveJar.isCooked(item, target.outputType)) then
        return review(job, "finished batch changed before delivery")
    end
    for _, row in ipairs(life().depositStorageRows(category)) do
        local destination, object = life().resolveContainer(row)
        if destination and util().containerHasRoom(destination, actor, item) then
            local reached, reason, terminal = at(actor, object, "preserve_delivery")
            if not reached then return not terminal, reason, terminal end
            if not life().storageAcceptsDeposit(row, destination, "preserve") then break end
            local moved, detail = send(actor, inventory, destination, item)
            if detail == "transfer_rollback_failed" then return review(job, "output transfer rollback failed") end
            if not moved then break end
            clearTag(item, job.id)
            table.remove(target.outputs, 1)
            return true, "preserve_delivered"
        end
    end
    return false, category == RESERVE and "preserve_reserve_full" or "preserve_pantry_full", true
end

function Preserve.update(actor, _, job)
    local target, inventory = job.target, call(actor, "getInventory")
    local state = running[actor]
    if not state or state.job ~= job then
        state = { job = job }
        running[actor] = state
    end
    if not target then return false, "preserve_needs_review", true end
    if not inventory or not phases[target.phase] then return review(job, "invalid job receipt") end
    if target.phase == "deliver" then return deliver(actor, inventory, job) end
    local object, reason = resolveStation(job)
    if target.phase == "review" and not target.ovenOwned and reason ~= "camp_job_target_gone" then
        return false, "preserve_needs_review", true
    end
    if not object then return false, reason, true end
    if target.phase == "gather" then return gather(actor, inventory, job, object) end
    if target.method == "rack" and SC.PreserveRack then return rackUpdate(actor, inventory, state, job, object) end
    if target.method == "jar" and SC.PreserveJar then return jarUpdate(actor, inventory, state, job, object) end
    return false, "preserve_work_unavailable", true
end

function Preserve.cancelActor(actor, reason)
    local state = running[actor]
    if not state then return true end
    if state.rackOp and SC.PreserveRack then
        local stopped, why = SC.PreserveRack.cancel(actor, state, reason)
        if stopped ~= true then return false, why end
    end
    stopNative(actor, state)
    running[actor] = nil
    return true
end

function Preserve.pauseJob(job, actorId, reason)
    local actor = actorId and util().resolveActor(actorId)
    if not actor or not running[actor] or running[actor].job ~= job then return true end
    return Preserve.cancelActor(actor, reason)
end

-- The player can cancel a batch at any stage. The camp then stops tracking it:
-- whatever the Chef carries, the rack holds or the oven holds stays where it
-- is, and its marks no longer hold it. The one exception is an oven this
-- batch switched on and that is still on, which the player can switch off.
function Preserve.cancelJob(job, actorId)
    local target = type(job.target) == "table" and job.target or {}
    if target.ovenOwned then
        local object, reason, complete = life().resolveObject(target.station)
        if not object and (reason ~= "object_identity_mismatch" or complete ~= true) then
            return false, "preserve_oven_unloaded"
        end
        local oven = object and SC.PreserveJar and SC.PreserveJar.ovenStatus(object)
        if oven and oven.active then return false, "preserve_oven_hot" end
    end
    return Preserve.pauseJob(job, actorId, "preserve_cancelled")
end

function Preserve.retireWorker(job, id)
    local target = job.target
    if job.assignedId == id then
        job.assignedId = nil
        if target.phase ~= "drying" and target.phase ~= "heating" then target.phase = "review" end
    end
    job.reservedBy, job.leaseUntil, job.state = nil, 0, "pending"
    job.retryAt, job.attempts = 0, 0
    if target.phase == "review" then
        job.state, job.blocker = "blocked", "preserve_needs_review"
    end
    if Lifecycle.jobEvents then Lifecycle.jobEvents.endJob(job, "cancelled") end
    return true
end

function Preserve.prepareActorRetirement(actor)
    local cancelled, reason = Preserve.cancelActor(actor, "preserve_worker_retired")
    if not cancelled then return false, reason end
    local inventory = call(actor, "getInventory")
    for _, item in ipairs(util().inventoryItemsDeep(inventory, math.huge, math.huge)) do
        local data = util().modData(item)
        if data and data[MARK] then clearTag(item) end
    end
    return true
end

if SC.Lifecycle then
    SC.Lifecycle.on("actor-retired-items", "preservation", function(actor)
        return Preserve.prepareActorRetirement(actor)
    end, { order = 21 })
end

local function liveMark(_, data)
    local owner = life()
    return not owner or owner.job(data[MARK]) ~= nil
        or owner.jobCustodyState and owner.jobCustodyState(data[MARK]) ~= false
end

local function held(item, data)
    return type(data) == "table" and type(data[MARK]) == "string" and liveMark(item, data)
end

if SC.Custody and not SC.Custody.registered("preservation", "SCPreserve") then
    SC.Custody.claim {
        name = "preservation", owner = "SCPreserve", marks = { MARK }, check = held, live = liveMark, jobId = true,
        clearOnHolderGone = false,
    }
end

if SC.CampJobs and SC.CampJobs.registerRolePlanner then
    SC.CampJobs.registerRolePlanner {
        name = "preserve", role = "chef", rank = 20, owner = "Preserve",
        method = "ensureAutomaticJob", after = "chef", actorOnly = true,
    }
end

return Preserve
