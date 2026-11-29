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
local searches = setmetatable({}, { __mode = "k" })
local supplyCategories = { construction = true, crafting = true, tools = true, general = true, weapons = true }
local SCAN_SLICE, SLICES_PER_PASS = 32, 4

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
    data[RECEIPT] = { base = base.id, job = job.id,
        source = source and source.id, category = source and source.category }
    return true
end

function Work.reserved(marker)
    local base = Life().active()
    return base ~= nil and type(marker) == "table" and marker.base == base.id
end

local function carried(actor, base, job)
    local result = {}
    for _, item in ipairs(U().inventoryItemsDeep(inventory(actor), 256)) do
        local row = receipt(item)
        if type(row) == "table" and row.base == base.id and (not job or row.job == job.id) then
            result[#result + 1] = { item = item, loan = row }
        end
    end
    return result
end

local function usable(actor, item)
    if read(item, "isBroken") == true or read(item, "isFavorite") == true then return false end
    return not (SC.PersonalItems and SC.PersonalItems.isProtected
        and SC.PersonalItems.isProtected(item, actor, "trap_craft") == true)
end

local function beginSearch(actor, base, job)
    local search = { base = base, recipes = {}, limits = {}, uses = {}, stock = {}, byType = {},
        sources = { { container = inventory(actor) } }, index = 1, offset = 0 }
    for _, recipe in ipairs(recipes) do
        if not job or job.recipeId == recipe[1] then
            local ready, reason, native = SC.NativeActions.trapRecipeStatus(actor, recipe[1])
            search.reason = reason or search.reason
            local requirements = ready and SC.BaseWork.craftRequirements(native)
            if requirements and #requirements > 0 then
                search.recipes[#search.recipes + 1] = { name = recipe[1], requirements = requirements }
                for _, requirement in ipairs(requirements) do
                    for _, fullType in ipairs(requirement.types) do
                        search.limits[fullType] = math.max(search.limits[fullType] or 0, requirement.count)
                        search.uses[fullType] = search.uses[fullType] ~= false and requirement.uses == true
                    end
                end
            end
        end
    end
    if #search.recipes > 0 then
        for _, row in ipairs(Life().storageRows(nil, true)) do
            if supplyCategories[row.category] then search.sources[#search.sources + 1] = { row = row } end
        end
    end
    return search
end

local function craftPlan(actor, requirements, stock)
    local groups, picked, reserved = {}, {}, {}
    for index, requirement in ipairs(requirements) do
        local matches = {}
        for _, fullType in ipairs(requirement.types) do matches[fullType] = true end
        local remaining, group = requirement.count, {}
        for _, entry in ipairs(stock) do
            local item, row, fullType = entry.item, entry.row, entry.type
            if matches[fullType] and not picked[item] and U().inventoryContains(entry.container, item)
                and usable(actor, item) then
                local countKey = row and row.id .. "/" .. fullType
                if countKey and reserved[countKey] == nil then
                    reserved[countKey] = Life().storage(row.id) == row and Life().withdrawable(row)
                        and supplyCategories[row.category]
                        and Life().resolveContainer(row) == entry.container
                        and (Life().storageReserve(row, fullType) == 0 and math.huge
                            or Life().availableCountExact(row, fullType)) or 0
                end
                if not countKey or reserved[countKey] > 0 then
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
        if remaining > 0 then return nil end
        groups[index] = group
    end
    return groups
end

local function searchStock(actor, search, job)
    if #search.recipes == 0 then return nil, search.reason or "trap_craft_inputs_unavailable" end
    local utility = U()
    -- Keep candidates across slices so materials on distant shelves (or far
    -- apart in the same shelf) can still make up one exact recipe.
    for _ = 1, SLICES_PER_PASS do
        local source = search.sources[search.index]
        if not source then break end
        local row = source.row
        local container = row and Life().resolveContainer(row) or source.container
        local items = container and (read(container, "getItems") or type(container) == "table" and container.items)
        local size = utility.listSize(items)
        local availability = source.availability or {}
        source.availability = availability
        utility.each(items, SCAN_SLICE, function(item)
            local fullType = utility.itemType(item)
            local limit = search.limits[fullType]
            if not limit then return end
            local candidates = search.byType[fullType] or {}
            if #candidates >= limit or not usable(actor, item) then return end
            if search.uses[fullType] and (tonumber(read(item, "getCurrentUses")) or 0) <= 0 then return end
            if row then
                if availability[fullType] == nil then
                    availability[fullType] = Life().storageReserve(row, fullType) == 0
                        and math.huge or Life().availableCountExact(row, fullType)
                end
                if availability[fullType] <= 0 then return end
            else
                local marker = receipt(item)
                if marker and (not job or type(marker) ~= "table"
                    or marker.base ~= search.base.id or marker.job ~= job.id) then return end
            end
            for _, found in ipairs(candidates) do if found == item then return end end
            candidates[#candidates + 1], search.byType[fullType] = item, candidates
            search.stock[#search.stock + 1] = { item = item, row = row, container = container, type = fullType }
            if row then availability[fullType] = availability[fullType] - 1 end
        end, search.offset)
        search.offset = search.offset + SCAN_SLICE
        if search.offset >= size then search.index, search.offset = search.index + 1, 0 end
    end
    for _, recipe in ipairs(search.recipes) do
        local groups = craftPlan(actor, recipe.requirements, search.stock)
        if groups then return groups, recipe.name end
    end
    if search.sources[search.index] then return nil, "trap_craft_surveying", true end
    return nil, "trap_craft_materials_missing"
end

local function storageOptions(item, loan)
    local source = loan.source and Life().storage(loan.source)
    local classified = loan.source and SC.BaseWork.classifyItem(item) or "tools"
    local category = loan.category or (source and source.category) or classified
    local preferred = source and source.category == category and source
    local rows = preferred and { preferred } or {}
    if supplyCategories[category] then
        for _, row in ipairs(Life().depositStorageRows(category)) do
            if row ~= preferred then rows[#rows + 1] = row end
        end
    end
    if classified ~= category and supplyCategories[classified] then
        for _, row in ipairs(Life().depositStorageRows(classified)) do rows[#rows + 1] = row end
    end
    return rows
end

local function destination(actor, item, loan)
    for _, row in ipairs(storageOptions(item, loan)) do
        local container = Life().resolveContainer(row)
        if container and Life().storageAcceptsDeposit(row, container) == true
            and U().containerHasRoom(container, actor, item) == true then
            return row, container
        end
    end
end

local function settle(actor, state, item, row, container, immediate)
    local _, data = receipt(item)
    local source = read(item, "getContainer") or inventory(actor)
    local handled, why
    if immediate then
        handled, why = SC.BaseWork.restoreDepositToStorage(actor, row, container, item, source)
    else
        if state.storageVisual and (state.settleItem ~= item or state.settleTo ~= container) then
            local stopped, detail = SC.NativeActions.cancelVisualOwned(actor, state.storageVisual, "trap_craft_storage_changed")
            if not stopped then return false, detail end
            state.storageVisual, state.visualAt = nil, nil
        end
        state.settleItem, state.settleTo = item, container
        handled, why = SC.BaseWork.depositToStorage(actor, state, row, container, item,
            { storageCategory = row.category, source = source })
        state.storageVisual = state.visualAt and SC.NativeActions.visualToken(actor, "loot_container") or nil
    end
    if handled and U().inventoryContains(container, item) then data[RECEIPT] = nil end
    return handled, why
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
    local search = searches[actor]
    if not search or search.base ~= base then
        if #carried(actor, base) > 0 then
            target.settle = true
            return Life().enqueueJob({ type = "trap_supply", assignedId = id, target = target,
                recipeId = recipes[1][1], priority = 2 })
        end
        if not needsTrap() then return false end
        SC.NativeActions.refreshTrapRecipeUnlocks(actor)
        search = beginSearch(actor, base)
    end
    local plan, recipe, pending = searchStock(actor, search)
    searches[actor] = pending and search or nil
    if pending then nextPlan[actor] = now + 1500 end
    if plan and needsTrap() then
        local accepted, job = Life().enqueueJob({ type = "trap_supply", assignedId = id,
            target = target, recipeId = recipe, priority = 2 })
        if accepted then visits[actor] = { job = job, groups = plan } end
        return accepted, job
    end
    return false
end

local function validWorker(actor, base, job)
    local id = U().idOf(actor)
    local resident = Life().resident(id)
    return Life().active() == base and Life().job(job.id) == job and job.reservedBy == id
        and resident and resident.role == "trapper" and resident.duty == true
        and Life().restriction(id) == nil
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
        local cargo = carried(actor, base, target.started and job or nil)
        for _, entry in ipairs(cargo) do
            local row, container = destination(actor, entry.item, entry.loan)
            if row then
                local handled, why = settle(actor, state, entry.item, row, container)
                return handled, why, not handled
            end
        end
        if #cargo > 0 then return false, "trap_craft_storage_unavailable", true end
        visits[actor] = nil
        local outcome = target.crafted and "trap_craft_restocked" or target.outputDropped and "trap_craft_output_on_ground"
        return true, outcome or reason or "trap_craft_supplies_settled", nil, true
    end
    if not Life().isInside(target) then
        local replacement = workSquare(actor, base)
        if not replacement or not Life().isInside(replacement) then
            return false, "trap_craft_place_unavailable", true
        end
        target.x, target.y, target.z = U().position(replacement)
    end
    if not state.groups then
        state.search = state.search or beginSearch(actor, base, job)
        local pending
        state.groups, reason, pending = searchStock(actor, state.search, job)
        if pending then return true, reason end
        state.search = nil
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
                    validate = function()
                        return validWorker(actor, base, job) and supplyCategories[entry.row.category] == true
                            and usable(actor, item)
                    end,
                })
                state.storageVisual = state.visualAt and native.visualToken(actor, "loot_container") or nil
                if taken and why == "base_supply_taken" and not hold(item, base, job, entry.row) then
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
    if not needsTrap() then
        target.settle = true
        return true, "trap_craft_stock_replenished"
    end
    local accepted, why = native.startTrapCraft(actor, {
        jobId = job.id, recipe = job.recipeId, output = outputs[job.recipeId], inputs = groups,
        validate = function()
            if not validWorker(actor, base, job) or not Life().isInside(target) or square ~= U().squareOf(actor)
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
    if state and state.job == job and state.storageVisual then
        local cancelled, why = native.cancelVisualOwned(actor, state.storageVisual, reason)
        if not cancelled then return false, why end
    end
    local base = Life().active()
    if base then
        for _, entry in ipairs(carried(actor, base, job.target.started and job or nil)) do
            if entry.loan.job == job.id or job.target.settle and not job.target.started then
                local row, container = destination(actor, entry.item, entry.loan)
                if row then settle(actor, {}, entry.item, row, container, true) end
            end
        end
    end
    if state and state.job == job then visits[actor] = nil end
    return true
end

return Work
