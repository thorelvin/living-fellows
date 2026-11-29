-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Work = {}
SC.TrapCraftWork = Work

local RECEIPT = "LF_TrapSupply"
local recipes = {
    { "MakeWoodenBoxTrap", "Base.TrapCrate" },
    { "MakeCageTrap", "Base.TrapCage" },
    { "MakeTrapBox", "Base.TrapBox" },
    { "MakeSnareTrap", "Base.TrapSnare" },
    { "MakeStickTrap", "Base.TrapStick" },
}
local outputs = {}
for _, recipe in ipairs(recipes) do outputs[recipe[1]] = recipe[2] end
local visits = setmetatable({}, { __mode = "k" })
local nextPlan = setmetatable({}, { __mode = "k" })
local storageCursor = setmetatable({}, { __mode = "k" })

local function U() return SC.GameplayUtil end
local function Life() return SC.BaseLife end
local function read(object, method, ...) return (U().call(object, method, ...)) end
local function load(at) return U().gridSquare(at.x, at.y, at.z) end
local function inventory(actor) return U().inventory(actor) end

function Work.isRecipe(name) return outputs[name] ~= nil end

function Work.noteRecipeLearned(actor, names)
    for _, name in ipairs(names) do
        if Work.isRecipe(name) then nextPlan[actor] = nil; return end
    end
end

local function receipt(item)
    local data = U().modData(item)
    return data and data[RECEIPT], data
end

local function hold(item, base, job, source)
    local _, data = receipt(item)
    if not data then return false end
    data[RECEIPT] = { base = base.id, job = job.id, source = source }
    return true
end

local function carried(actor, base, job)
    for _, item in ipairs(U().inventoryItems(inventory(actor), 256)) do
        local row = receipt(item)
        if type(row) == "table" and row.base == base.id and (not job or row.job == job.id) then
            return item, row
        end
    end
end

local function usable(actor, item)
    if read(item, "isBroken") == true or read(item, "isFavorite") == true then return false end
    return not (SC.PersonalItems and SC.PersonalItems.isProtected
        and SC.PersonalItems.isProtected(item, actor, "base_build") == true)
end

local supplyCategories = { construction = true, crafting = true, tools = true, general = true, weapons = true }

local function stockSample(actor)
    local result = {}
    for _, item in ipairs(U().inventoryItems(inventory(actor), 128)) do
        result[#result + 1] = { item = item, type = U().itemType(item) }
    end
    local rows = {}
    for _, row in ipairs(Life().storageRows(nil, true)) do
        if supplyCategories[row.category] then rows[#rows + 1] = row end
    end
    if #rows == 0 then return result end
    local offset = (storageCursor[actor] or 0) % #rows
    for index = 0, math.min(7, #rows - 1) do
        local row = rows[(offset + index) % #rows + 1]
        local container = Life().resolveContainer(row)
        if container then
            for _, item in ipairs(SC.BaseWork.storageItemSlice(container, 32)) do
                result[#result + 1] = { item = item, type = U().itemType(item), row = row, container = container }
            end
        end
    end
    storageCursor[actor] = (offset + 8) % #rows
    return result
end

local function craftPlan(actor, base, job, recipe, stock)
    local ready, reason, native = SC.NativeActions.trapRecipeStatus(actor, recipe)
    if not ready then return nil, reason end
    local requirements = SC.BaseWork.craftRequirements(native)
    if not requirements or #requirements == 0 then return nil, "trap_craft_inputs_unavailable" end
    local groups, picked, reserved = {}, {}, {}
    for index, requirement in ipairs(requirements) do
        local matches = {}
        for _, fullType in ipairs(requirement.types) do matches[fullType] = true end
        local remaining, group = requirement.count, {}
        for _, entry in ipairs(stock) do
            local item, row = entry.item, entry.row
            if matches[entry.type] and not picked[item] and usable(actor, item) then
                local marker = receipt(item)
                local available = not marker or job and type(marker) == "table"
                    and marker.base == base.id and marker.job == job.id
                local countKey = row and row.id .. "/" .. entry.type
                if available and countKey and reserved[countKey] == nil then
                    reserved[countKey] = Life().storageReserve(row, entry.type) > 0
                        and Life().availableCountExact(row, entry.type) or math.huge
                end
                if available and (not countKey or reserved[countKey] > 0) then
                    local amount = requirement.uses and (tonumber(read(item, "getCurrentUses")) or 0) or 1
                    if amount > 0 then
                        group[#group + 1], picked[item] = entry, true
                        remaining = remaining - amount
                        if countKey then reserved[countKey] = reserved[countKey] - 1 end
                        if remaining <= 0 then break end
                    end
                end
            end
        end
        if remaining > 0 then return nil, "trap_craft_materials_missing" end
        groups[index] = group
    end
    return groups
end

local function storageOptions(loan)
    local source = loan.source and Life().storage(loan.source)
    if loan.source then
        if not source then return {} end
        if source.category ~= "tools" then return { source } end
    end
    local rows = source and { source } or {}
    for _, row in ipairs(Life().depositStorageRows("tools")) do
        if row ~= source then rows[#rows + 1] = row end
    end
    return rows
end

local function settle(actor, state, item, loan, immediate)
    local _, data = receipt(item)
    for _, row in ipairs(storageOptions(loan)) do
        local container = Life().resolveContainer(row)
        if container and Life().storageAcceptsDeposit(row, container) == true
            and U().containerHasRoom(container, actor, item) == true then
            local handled, why
            if immediate then
                handled, why = SC.BaseWork.restoreDepositToStorage(actor, row, container, item)
            else
                handled, why = SC.BaseWork.depositToStorage(actor, state, row, container, item)
                state.storageVisual = state.visualAt and SC.NativeActions.visualToken(actor, "loot_container") or nil
            end
            if handled and U().inventoryContains(container, item) then data[RECEIPT] = nil end
            return handled, why
        end
    end
    return false, "trap_craft_storage_unavailable"
end

local function workSquare(actor, base)
    local square = U().squareOf(actor)
    if square and Life().isInside(square) and (not Life().outdoorNightRestricted()
        or Life().isOutdoorSquare(square) == false) then return square end
    square = load(base.core)
    if square and (not Life().outdoorNightRestricted() or Life().isOutdoorSquare(square) == false) then
        return square
    end
end

local function needsTrap()
    local sites, set = #Life().trapSites(), SC.TrapperWork.summary().set
    -- With fewer than four surveyed sites, one spare lets the normal outdoor
    -- survey find the next site. Existing stock prevents further crafting.
    local needed = math.max(sites - set, sites < 4 and 1 or 0)
    if needed == 0 then return false end
    local ready = false
    for _, row in ipairs(Life().storageRows("tools", true)) do
        local container = Life().resolveContainer(row)
        if container then
            if Life().storageAcceptsDeposit(row, container) == true then ready = true end
            for _, recipe in ipairs(recipes) do
                needed = needed - Life().availableCountExact(row, recipe[2])
                if needed <= 0 then return false end
            end
        end
    end
    return ready
end

function Work.ensureAutomaticJob(actor, resident)
    local id, base = U().idOf(actor), Life().active()
    if not base or not resident or resident.role ~= "trapper" or resident.duty ~= true
        or Life().trapJobFor(id) or Life().trapSupplyJob() then return false end
    local now = U().nowMs()
    if now < (nextPlan[actor] or 0) then return false end
    nextPlan[actor] = now + 60000
    local square = workSquare(actor, base)
    if not square then return false end
    local x, y, z = U().position(square)
    local target = { x = x, y = y, z = z }
    local item = carried(actor, base)
    if item then
        target.settle = true
        return Life().enqueueJob({ type = "trap_supply", assignedId = id, target = target,
            recipeId = recipes[1][1], priority = 2 })
    end
    if not needsTrap() then return false end
    SC.NativeActions.refreshTrapRecipeUnlocks(actor)
    local stock = stockSample(actor)
    for _, recipe in ipairs(recipes) do
        local plan = craftPlan(actor, base, nil, recipe[1], stock)
        if plan then
            local accepted, job = Life().enqueueJob({ type = "trap_supply", assignedId = id,
                target = target, recipeId = recipe[1], priority = 2 })
            if accepted then visits[actor] = { job = job, groups = plan } end
            return accepted, job
        end
    end
    return false
end

local function validWorker(actor, base, job)
    local id = U().idOf(actor)
    local resident = Life().resident(id)
    return Life().active() == base and Life().job(job.id) == job and job.reservedBy == id
        and resident and resident.role == "trapper" and resident.duty == true
        and Life().restriction(id) == nil and Life().isInside(job.target)
end

function Work.update(actor, _, job)
    local base, target = Life().active(), job.target
    if not base or not validWorker(actor, base, job) then return false, "trap_craft_job_changed", true end
    local state = visits[actor]
    if not state or state.job ~= job then state = { job = job }; visits[actor] = state end
    local native = SC.NativeActions
    local status, reason = native.workActionStatus(actor, job.id)
    if status == "active" then return true, "trap_crafting" end
    if status == "different" then return true, "trap_craft_worker_busy" end
    if status == "completed" or status == "failed" then
        local done, why = native.finishWork(actor)
        if not done then return false, why end
        target.settle = true
    end
    if target.settle or target.started then
        -- On reload an accepted action may have spent the inputs. Settle any
        -- surviving exact cargo before considering a fresh production job.
        local item, row = carried(actor, base, target.started and job or nil)
        if item then
            local handled, why = settle(actor, state, item, row)
            return handled, why, not handled
        end
        visits[actor] = nil
        local outcome = target.crafted and "trap_craft_restocked" or target.outputDropped and "trap_craft_output_on_ground"
        return true, outcome or reason or "trap_craft_supplies_settled", nil, true
    end
    if not state.groups then
        state.groups, reason = craftPlan(actor, base, job, job.recipeId, stockSample(actor))
        if not state.groups then return false, reason, true end
    end
    local groups = {}
    for index, group in ipairs(state.groups) do
        groups[index] = {}
        for _, entry in ipairs(group) do
            local item = entry.item
            if not U().inventoryContains(inventory(actor), item) then
                if not entry.row then return false, "trap_craft_materials_changed", true end
                local taken, why = SC.BaseWork.withdrawFromStorage(actor, state, entry.row, entry.container, item, {
                    validate = function() return validWorker(actor, base, job) and usable(actor, item) end,
                })
                state.storageVisual = state.visualAt and native.visualToken(actor, "loot_container") or nil
                if taken and why == "base_supply_taken" and not hold(item, base, job, entry.row.id) then
                    return false, "trap_craft_receipt_unavailable", true
                end
                return taken, why, not taken
            end
            groups[index][#groups[index] + 1] = item
        end
    end
    local square = load(target)
    if not square then return false, "trap_craft_place_unavailable", true end
    if square ~= U().squareOf(actor) then
        local moved, why = SC.Navigation.requestAny(actor, { square }, "walk", {
            action = "approach_trap_workbench", workCampOnly = true, arrivalDistance = 0.45,
        })
        return moved, why, not moved
    end
    local accepted, why = native.startTrapCraft(actor, {
        jobId = job.id, recipe = job.recipeId, output = outputs[job.recipeId], inputs = groups,
        validate = function()
            if not validWorker(actor, base, job) or square ~= U().squareOf(actor)
                or Life().outdoorNightRestricted() and Life().isOutdoorSquare(square) ~= false then return false end
            for _, group in ipairs(groups) do
                for _, item in ipairs(group) do
                    if not usable(actor, item) then return false end
                end
            end
            return true
        end,
        observe = function(item)
            if not U().inventoryContains(inventory(actor), item) then
                -- If stock drops an overweight result the ordinary floor
                -- sorting job can move it into Tools without crafting again.
                local worldItem = read(item, "getWorldItem")
                if not worldItem then return false end
                target.outputDropped, target.settle = true, true
                return true
            end
            if not hold(item, base, job) then return false end
            target.crafted, target.settle = true, true
            return true
        end,
    })
    if accepted then target.started = true end
    return accepted, why, not accepted
end

function Work.cancel(actor, reason, job)
    local native, state = SC.NativeActions, visits[actor]
    if native.workKind(actor) == "trapping_craft" and native.workActionStatus(actor, job.id) ~= "different" then
        local cancelled, why = native.cancelWork(actor, reason)
        if not cancelled then return false, why end
    end
    if state and state.storageVisual then
        local cancelled, why = native.cancelVisualOwned(actor, state.storageVisual, reason)
        if not cancelled then return false, why end
    end
    local base = Life().active()
    if base then
        for _, item in ipairs(U().inventoryItems(inventory(actor), 256)) do
            local row = receipt(item)
            if type(row) == "table" and row.base == base.id and row.job == job.id then
                settle(actor, {}, item, row, true)
            end
        end
    end
    visits[actor] = nil
    return true
end

return Work
