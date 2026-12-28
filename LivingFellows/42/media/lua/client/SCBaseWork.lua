-- SPDX-License-Identifier: MIT

if type(require) == "function" then
    if not LivingFellows or not LivingFellows.CampJobs then require "SCCampJobs" end
    if not LivingFellows or not LivingFellows.Custody then require "SCCustody" end
    pcall(require, "SCBaseLife")
    pcall(require, "SCWorkTransport")
    pcall(require, "SCFloorSort")
    pcall(require, "SCBandageWashing")
    pcall(require, "SCMedicalVisits")
    pcall(require, "SCGatherWork")
    pcall(require, "SCFarmWork")
    pcall(require, "SCCleaningSupplies")
    pcall(require, "SCChefWork")
    pcall(require, "SCPreserve")
    pcall(require, "SCNativeList")
    pcall(require, "BuildingObjects/TimedActions/ISBuildAction")
    pcall(require, "TimedActions/ISTimedActionQueue")
end

-- Build 42 defines ISBuildIsoEntity in the vanilla server script set and
-- publishes the global into single-player before world actions run. A client
-- require cannot resolve that server-owned path and only produces a warning;
-- recipeInfo() below already fails closed until the global is available.

LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.BaseWork = SC.BaseWork or {}
local BaseWork = SC.BaseWork

local states = setmetatable({}, { __mode = "k" })
local storageItemCursors = setmetatable({}, { __mode = "k" })
local transferScans = setmetatable({}, { __mode = "k" })
local cleaningSourceCache = setmetatable({}, { __mode = "k" })
local cleaningLoanCache = setmetatable({}, { __mode = "k" })
local maintenanceCursor = 1
local auditPhase = 0
local cleaningScan
local nextRoutineJobAt = 0
local maintenanceAudit
local function maintenanceBudget(remainingBudget)
    return type(remainingBudget) ~= "function" or (tonumber(remainingBudget()) or 0) > 0
end
local buildRecipeAliases = {
    -- GetAllBuildableEntities() exposes EntityScript:getName(), not the
    -- UiConfig entityStyle IDs used by the crafting window.
    wall_frame = { "WoodenWallFrame" },
    wall = { "WoodenWallLvl1", "WoodenWallLvl2", "WoodenWallLvl3" },
    floor = { "WoodFloorLvl1", "WoodFloorLvl2", "WoodFloorLvl3" },
    door_frame = { "WoodDoorFrameLvl1", "WoodDoorFrameLvl2", "WoodDoorFrameLvl3" },
    door = { "WoodenDoorLvl1", "WoodenDoorLvl2", "WoodenDoorLvl3" },
    -- Burial markers use the same EntityScript names.
    grave_marker = { "WoodCross", "RuggedCross" },
}
local FALLEN_NAME = "LF_FallenName"
local FALLEN_DISPLAY_NAME = "LF_FallenDisplayName"
local FALLEN_MARKER = "LF_FallenMarker"

local function U()
    return SC.GameplayUtil
end

-- Marked storage and guard routes use the camp floor admission. Storage may
-- require a standing tile just outside the drawn boundary, within work reach.
local function workRoute(intent, allowReach)
    intent.workCampOnly = true
    intent.workReach = allowReach == true
    return intent
end

local function now()
    return U().nowMs()
end

local function invoke(object, name, ...)
    return U().call(object, name, ...)
end

local listSize = SC.NativeList.size
local listGet = SC.NativeList.get

local function stateFor(actor)
    local state = states[actor]
    if not state then
        state = { phase = "idle", nextRoutineAt = 0, patrolIndex = 0 }
        states[actor] = state
    end
    return state
end

local function reportBlockedTool(actor, player, state, runtime)
    if actor == player then return end
    local pending = state.pendingToolRequest
    if not pending or not SC.Dialogue
        or type(SC.Dialogue.requestMissingTool) ~= "function" then return end
    local job = SC.BaseLife and SC.BaseLife.job(pending.jobId) or nil
    if not job or job.state == "completed" or job.state == "cancelled"
        or now() - pending.createdAt > 600000 then
        state.pendingToolRequest = nil
        return
    end
    -- The worker may have found the tool on a retry. Only approach while the
    -- job is still blocked for the same shortage.
    if job.state ~= "blocked" or job.blocker ~= pending.reason then return end
    local snapshot = type(runtime) == "table"
        and (runtime.snapshot or (type(runtime.senses) == "table"
            and runtime.senses.current)) or nil
    SC.Dialogue.requestMissingTool(actor, player, pending.kind, snapshot, function()
        if state.pendingToolRequest == pending then state.pendingToolRequest = nil end
    end, function()
        return state.pendingToolRequest == pending
            and job.state == "blocked" and job.blocker == pending.reason
    end)
end

local function actorId(actor)
    return U().idOf(actor)
end

local function jobEntry(job)
    return job and SC.CampJobs.definition(job.type)
end

local function jobUpdate(job)
    local entry = jobEntry(job)
    return entry and entry.update and entry.update.kind
end

local function targetSquare(job)
    return type(job) == "table" and type(job.target) == "table"
        and U().loadedSquare(job.target) or nil
end

local function freeAdjacent(square, actor)
    local x, y, z = U().position(square)
    if x == nil then return nil end
    local best, bestDistance
    for _, offset in ipairs({
        { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 },
        { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 },
    }) do
        local candidate = U().gridSquare(x + offset[1], y + offset[2], z)
        if candidate and U().isSquareFree(candidate) then
            local distance = U().distance(actor, candidate)
            if bestDistance == nil or distance < bestDistance then
                best, bestDistance = candidate, distance
            end
        end
    end
    return best
end

local function resolveRecipeName(info)
    local script, ok = invoke(info, "getScript")
    if not ok or not script then return nil end
    local name, nameOk = invoke(script, "getName")
    if not nameOk or name == nil then return nil end
    -- Some script wrappers qualify the module (Base.WoodenWallLvl1).
    return tostring(name):match("[^%.]+$")
end

local recipeInfoCache = {}
function BaseWork.recipeInfo(recipeId)
    if recipeInfoCache[recipeId] then return recipeInfoCache[recipeId] end
    if type(ISBuildIsoEntity) ~= "table"
        or type(ISBuildIsoEntity.GetAllBuildableEntities) ~= "function" then return nil end
    local ok, infos = pcall(ISBuildIsoEntity.GetAllBuildableEntities)
    if not ok or infos == nil then return nil end
    for index = 1, #infos do
        local info = infos[index]
        if resolveRecipeName(info) == recipeId then
            recipeInfoCache[recipeId] = info
            return info
        end
    end
    return nil
end

function BaseWork.recipeForKind(kind)
    local candidates = buildRecipeAliases[kind]
    if not candidates then return nil end
    for _, recipeId in ipairs(candidates) do
        if BaseWork.recipeInfo(recipeId) then return recipeId end
    end
    return candidates[1]
end

local function faceIndex(face)
    if face == 2 then return 0 end -- north
    if face == 4 then return 2 end -- south
    return face -- west or east
end

function BaseWork.recipeFace(recipeId, requestedFace)
    local info = BaseWork.recipeInfo(recipeId)
    if not info then return nil, nil end
    requestedFace = math.max(1, math.min(4, math.floor(tonumber(requestedFace) or 1)))
    for offset = 0, 3 do
        local face = ((requestedFace + offset - 1) % 4) + 1
        local value = select(1, invoke(info, "getFace", faceIndex(face)))
        if value then return value, face end
    end
    return nil, nil
end

function BaseWork.recipeSprite(recipeId, requestedFace)
    local face, resolvedFace = BaseWork.recipeFace(recipeId, requestedFace)
    if not face then return nil, resolvedFace end
    local rawWidth = select(1, invoke(face, "getWidth"))
    local rawHeight = select(1, invoke(face, "getHeight"))
    local width = tonumber(rawWidth) or 1
    local height = tonumber(rawHeight) or 1
    for x = 0, width - 1 do
        for y = 0, height - 1 do
            local tile = select(1, invoke(face, "getTileInfo", x, y, 0))
            local sprite = tile and select(1, invoke(tile, "getSpriteName")) or nil
            if type(sprite) == "string" and sprite ~= "" then
                return sprite, resolvedFace
            end
        end
    end
    return nil, resolvedFace
end

local function buildProtected(actor, item)
    return SC.PersonalItems and type(SC.PersonalItems.isProtected) == "function"
        and SC.PersonalItems.isProtected(item, actor, "base_build") == true
end

-- What the worker really carries for this type, bags included, and where the
-- nested ones are. A hammer in a backpack is carried, not missing.
local function carriedSupplies(actor, itemType)
    local count, nested = 0, {}
    local inspect = function(item, depth)
        if U().itemType(item) == itemType and not buildProtected(actor, item) then
            count = count + 1
            if (depth or 0) > 0 then nested[#nested + 1] = item end
        end
    end
    if SC.PersonalItems and type(SC.PersonalItems.walkActorInventory) == "function" then
        SC.PersonalItems.walkActorInventory(actor, inspect)
    else
        for _, item in ipairs(U().inventoryItems(U().inventory(actor), 256)) do inspect(item, 0) end
    end
    return count, nested
end

local function inventoryCount(actor, itemType)
    return (carriedSupplies(actor, itemType))
end
BaseWork._carriedSuppliesForTests = carriedSupplies

-- The native build action reads the worker's main inventory, so a required
-- item sitting in a bag is moved to the root first, through the same verified
-- transfer used everywhere else.
local function stageCarriedSupply(actor, itemType, needed)
    local rootCount = 0
    for _, item in ipairs(U().inventoryItems(U().inventory(actor), 256)) do
        if U().itemType(item) == itemType and not buildProtected(actor, item) then
            rootCount = rootCount + 1
        end
    end
    if rootCount >= needed then return true, "supply_at_hand" end
    local _, nested = carriedSupplies(actor, itemType)
    for _, item in ipairs(nested) do
        if rootCount >= needed then break end
        local source = select(1, U().call(item, "getContainer"))
        if source ~= nil then
            local moved, reason
            if SC.WorkTransport and type(SC.WorkTransport.transferVerified) == "function" then
                moved, reason = SC.WorkTransport.transferVerified(source,
                    U().inventory(actor), item, actor)
            else
                moved, reason = U().transferItemVerified(source, U().inventory(actor), item)
            end
            if moved == true then rootCount = rootCount + 1
            elseif reason ~= nil then return false, reason end
        end
    end
    if rootCount >= needed then return true, "supply_staged" end
    return false, "carried_supply_unreachable"
end
BaseWork._stageCarriedSupplyForTests = stageCarriedSupply

local function possibleTypes(input)
    local result = {}
    local values, ok = invoke(input, "getPossibleInputItems")
    if not ok then return result end
    for index = 0, listSize(values) - 1 do
        local scriptItem = listGet(values, index)
        local fullType, fullOk = invoke(scriptItem, "getFullName")
        if fullOk and type(fullType) == "string" then result[#result + 1] = fullType end
    end
    return result
end

function BaseWork.craftRequirements(recipe)
    local inputs, inputsOk = invoke(recipe, "getInputs")
    if not inputsOk then return nil, "build_inputs_unavailable" end
    local result = {}
    for index = 0, listSize(inputs) - 1 do
        local input = listGet(inputs, index)
        local itemCount, countOk = invoke(input, "isItemCount")
        local required
        if countOk and itemCount == true then
            required = select(1, invoke(input, "getIntAmount"))
        else
            required = select(1, invoke(input, "getAmount"))
        end
        local keep = select(1, invoke(input, "isKeep")) == true
        local tool = select(1, invoke(input, "isTool")) == true
        local types = possibleTypes(input)
        if #types > 0 then
            result[#result + 1] = {
                types = types, count = math.max(1, math.ceil(tonumber(required) or 1)),
                keep = keep, tool = tool, uses = countOk and itemCount == false,
            }
        end
    end
    return result, recipe
end

local function recipeRequirements(info)
    local recipeInfo, recipeInfoOk = invoke(info, "getRecipe")
    local recipe, recipeOk
    if recipeInfoOk then recipe, recipeOk = invoke(recipeInfo, "getCraftRecipe") end
    if not recipeOk or not recipe then return nil, "build_recipe_unavailable" end
    return BaseWork.craftRequirements(recipe)
end

local function sourceCategories(requirement)
    if requirement.tool then return { "tools", "weapons", "construction", "general" } end
    return { "construction", "crafting", "general" }
end

-- Keep work scans bounded, but rotate their starting position so supplies
-- beyond the first budgeted items are eventually considered too.
local function storageItemSlice(container, maximum, offset)
    local items, readable = U().call(container, "getItems")
    if not readable then items = type(container) == "table" and container.items or nil end
    local size = U().listSize(items)
    if size == 0 then return {}, 0 end
    local budget = math.max(1, math.floor(U().config("campStorageItemBudget")))
    if maximum then budget = math.min(budget, math.max(1, maximum)) end
    local count = math.min(size, budget)
    local start = (offset or storageItemCursors[container] or 0) % size
    local result = {}
    for offset = 0, count - 1 do
        local item = U().listGet(items, (start + offset) % size)
        if item ~= nil then result[#result + 1] = item end
    end
    storageItemCursors[container] = (start + count) % size
    return result, start, size
end

local function sourceItemAvailable(storage, itemType)
    if SC.BaseLife.storageReserve(storage, itemType) == 0 then return true end
    return SC.BaseLife.availableCountExact(storage, itemType) > 0
end

local function findSource(actor, requirement)
    -- Craft inputs are alternatives (for example any usable hammer), so an
    -- absent first type must not reject a later type already carried.
    for _, itemType in ipairs(requirement.types) do
        local have = inventoryCount(actor, itemType)
        if have >= requirement.count then return false end
    end
    -- One container window must be tested against every alternative. Advancing
    -- its cursor once per type can alternate disjoint half-container windows
    -- forever when the budget is half the container size.
    local windows = {}
    for _, itemType in ipairs(requirement.types) do
        for _, category in ipairs(sourceCategories(requirement)) do
            for _, storage in ipairs(SC.BaseLife.storageRows(category, true)) do
                local container = SC.BaseLife.resolveContainer(storage)
                if container then
                    local items = windows[container]
                    if items == nil then
                        items = storageItemSlice(container)
                        windows[container] = items
                    end
                    for _, item in ipairs(items) do
                        if U().itemType(item) == itemType
                            and not BaseWork.choreReserved(item)
                            and sourceItemAvailable(storage, itemType)
                            and not (SC.PersonalItems and SC.PersonalItems.isProtected
                                and SC.PersonalItems.isProtected(item, actor, "base_build")) then
                            return storage, container, item, itemType
                        end
                    end
                end
            end
        end
    end
    return nil, nil, nil, requirement.types[1]
end
BaseWork._findSourceForTests = findSource

local function withdrawalAllowed(storage, expectedContainer, item)
    if type(storage) ~= "table" or type(storage.id) ~= "string" then
        return false, "base_storage_invalid"
    end
    if SC.BaseLife.storage(storage.id) ~= storage then
        return false, "base_storage_changed"
    end
    if not SC.BaseLife.withdrawable(storage) then
        return false, "base_storage_withdrawals_disabled"
    end
    local currentContainer = SC.BaseLife.resolveContainer(storage)
    if currentContainer == nil then return false, "base_storage_unloaded" end
    if currentContainer ~= expectedContainer then return false, "base_storage_changed" end
    if not U().inventoryContains(currentContainer, item) then
        return false, "base_supply_moved"
    end
    local itemType = U().itemType(item)
    if type(SC.BaseLife.storageReserve)=="function"
        and SC.BaseLife.storageReserve(storage,itemType)==0 then return true end
    local available = type(SC.BaseLife.availableCountExact) == "function"
        and SC.BaseLife.availableCountExact(storage, itemType)
        or SC.BaseLife.availableCount(storage, itemType)
    if available <= 0 then
        return false, "base_supply_reserved"
    end
    return true
end

local function storageVisualStatus(native, actor)
    if native and type(native.visualStatus) == "function" then
        local okay, status = pcall(native.visualStatus, actor, "loot_container")
        if okay then return status end
    end
end

local function cancelStorageVisual(actor, state, reason)
    local native, visual = SC.NativeActions, state.storageTransferVisual
    local stopped, why = true, nil
    if visual and visual.actor ~= actor then return false, "base_storage_animation_owner_changed" end
    if visual and visual.token and native and native.cancelVisualOwned then
        stopped, why = native.cancelVisualOwned(actor, visual.token, reason)
    elseif state.visualAt ~= nil and native and not native.visualToken
        and (native.cancelVisual or native.clearVisual) then
        local called
        called, stopped, why = pcall(native.cancelVisual or native.clearVisual, actor, reason)
        stopped = called and stopped ~= false
    end
    if stopped ~= true then return false, why or "base_storage_animation_cancel_failed" end
    state.visualAt, state.storageTransferVisual = nil, nil
    return true
end

local function storageTransferFailure(actor, state, reason)
    local visual = state.storageTransferVisual
    if visual then
        if visual.actor ~= actor then return false, "base_storage_animation_owner_changed" end
        local released, detail = cancelStorageVisual(actor, state, reason)
        if released ~= true then return true, detail end
    end
    return false, reason
end

local function storageRetrySafe(actor, native, visual)
    if native.activityStatus and native.activityStatus(actor) ~= "none" then return false end
    if native.pacingStatus and native.pacingStatus(actor) == true then return false end
    if SC.ActionSupervisor and SC.ActionSupervisor.peekOwner
        and SC.ActionSupervisor.peekOwner(actor) ~= nil then return false end
    local id = actorId(actor)
    local job = visual.job
    if job and (SC.BaseLife.job(visual.jobId) ~= job or job.reservedBy ~= id
        or (job.state ~= "reserved" and job.state ~= "active")) then return false end
    if SC.BaseAlert and SC.BaseAlert.preempts and SC.BaseAlert.preempts(actor, now()) then return false end
    local record = SC.Registry and SC.Registry.byId and SC.Registry.byId(id)
    local snapshot = SC.Senses and SC.Senses.cached and SC.Senses.cached(actor, record and record.runtime)
    return not snapshot or ((tonumber(snapshot.threatCount) or 0) == 0
        and (tonumber(snapshot.immediateCount) or 0) == 0
        and (tonumber(snapshot.closeThreatCount) or 0) == 0
        and (tonumber(snapshot.pressure) or 0) < 1 and not snapshot.humanThreat
        and (tonumber(snapshot.player and snapshot.player.danger) or 0) == 0)
end

-- The two transfer directions share the same native pose, so the pose must be
-- tied to the exact item, shelf and operation before either effect can commit.
-- nil means the caller still owns its transfer and should poll on its next beat.
local function storageVisualReady(actor, state, storage, object, source, destination, item, take)
    local native = SC.NativeActions
    local visual = state.storageTransferVisual
    local data = U().modData(actor)
    local commandSerial = data and data.SC_CommandSerial
    if visual and visual.actor ~= actor then return false, "base_storage_animation_owner_changed" end
    if visual and (state.visualAt == nil or visual.jobId ~= state.jobId
        or visual.commandSerial ~= commandSerial or visual.storage ~= storage or visual.object ~= object
        or visual.source ~= source or visual.destination ~= destination or visual.item ~= item
        or visual.take ~= take) then
        local reset = state.visualAt == nil
        local stopped, reason = cancelStorageVisual(actor, state, "base_storage_changed")
        if stopped ~= true then return nil, reason end
        if not reset then return false, "base_storage_changed" end
        visual = nil
    end
    local exact = native and type(native.visualToken) == "function"
        and type(native.visualCompleted) == "function"
        and type(native.cancelVisualOwned) == "function"
    local current = exact and native.visualToken(actor) or nil
    if visual and not (visual.retried and visual.token == nil) then
        if exact and current and current ~= visual.token then
            state.visualAt, state.storageTransferVisual = nil, nil
            return false, "base_storage_animation_replaced"
        end
        local status = storageVisualStatus(native, actor)
        if status == "active" then return nil, "base_storage_looting" end
        if (exact and native.visualCompleted(actor, visual.token, "loot_container"))
            or (not exact and (status == "completed" or status == nil)) then
            if current ~= nil or not exact then
                if native and native.clearVisual then native.clearVisual(actor) end
            end
            state.visualAt, state.storageTransferVisual = nil, nil
            return true
        end

        local token = visual.token
        local interrupted = exact and token and (token.scStopped == true or token.scCancelled == true
            or status == "stopped" or status == "interrupted")
        if exact and current then
            local stopped, why = native.cancelVisualOwned(actor, token, "base_storage_animation_interrupted")
            if stopped ~= true then return nil, why or "base_storage_animation_cancel_pending" end
        end
        local timeout = U().config("actionAnimationTimeoutMs")
        if interrupted and not visual.retried and token.scLootFacingFailed ~= true
            and now() - state.visualAt < timeout and storageRetrySafe(actor, native, visual) then
            visual.token, visual.retried = nil, true
            return nil, "base_storage_animation_retry"
        end
        state.visualAt, state.storageTransferVisual = nil, nil
        return false, "base_storage_animation_" .. tostring(status or "unverified")
    end

    local container = take and source or destination
    if visual then
        if not storageRetrySafe(actor, native, visual) then
            state.visualAt, state.storageTransferVisual = nil, nil
            return false, "base_storage_animation_interrupted"
        end
        if take then
            local allowed, reason = withdrawalAllowed(storage, container, item)
            if allowed ~= true then
                state.visualAt, state.storageTransferVisual = nil, nil
                return false, reason
            end
        end
    end
    if current ~= nil then return false, "base_storage_animation_replaced" end
    if SC.Navigation and type(SC.Navigation.cancel) == "function" then
        SC.Call.checkedUnless("base-work", "storage-interaction-path", false,
            SC.Navigation.cancel, actor, "base_storage_interaction")
    end
    if native and type(native.stopDirect) == "function" then SC.Call.checked("base-work", "storage-interaction-motion", native.stopDirect, actor)
    else U().stop(actor) end
    local accepted = U().move(actor, "walk", {
        action = "loot_container", container = container, item = item, baseStorage = true,
    })
    if accepted ~= true then
        state.visualAt, state.storageTransferVisual = nil, nil
        return false, "base_storage_action_rejected"
    end

    local token = exact and native.visualToken(actor, "loot_container") or nil
    local status = storageVisualStatus(native, actor)
    if status == "active" and (token or not exact) then
        local job = state.jobId and SC.BaseLife.job and SC.BaseLife.job(state.jobId)
        visual = visual or {
            actor = actor, jobId = state.jobId, job = job, commandSerial = commandSerial, storage = storage,
            object = object, source = source, destination = destination, item = item, take = take,
        }
        visual.token = token
        state.visualAt, state.storageTransferVisual = now(), visual
        return nil, "base_storage_looting"
    end
    state.visualAt, state.storageTransferVisual = nil, nil
    if (exact and token and native.visualCompleted(actor, token, "loot_container"))
        or (not exact and (status == "completed" or status == nil)) then
        if native and native.clearVisual and (token or status == "completed") then native.clearVisual(actor) end
        return true
    end
    return false, "base_storage_animation_" .. tostring(status or "unverified")
end
local function transferFromStorage(actor, state, storage, container, item, options)
    if type(storage) ~= "table" or SC.BaseLife.storage(storage.id) ~= storage then
        return storageTransferFailure(actor, state, "base_storage_changed")
    end
    if not SC.BaseLife.withdrawable(storage) then
        return storageTransferFailure(actor, state, "base_storage_withdrawals_disabled")
    end
    local object = SC.BaseLife.resolveObject(storage)
    if not object then return storageTransferFailure(actor, state, "base_storage_unloaded") end
    local atStorage, targets, accessReason = U().directInteractionAccess(actor, object)
    if atStorage ~= true then
        if options and options.noApproach then
            return storageTransferFailure(actor, state, accessReason or "base_storage_out_of_reach")
        end
        if accessReason == "no_interaction_targets" then return false, accessReason end
        if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
            return false, "navigation_unavailable"
        end
        -- Only (handled, reason): a third navigation value would be read as
        -- the terminal flag and block the job on every approach.
        local approached, approachReason = SC.Navigation.requestAny(actor, targets, "walk", workRoute({
            action = "move_to_base_storage", targetSquare = U().squareOf(object),
            object = object, arrivalDistance = 0.35, requireSameSquare = true,
            continuousApproach = true,
        }, true))
        return approached == true, approachReason
    end
    local inventory = U().inventory(actor)
    local ready, visualReason = storageVisualReady(actor, state, storage, object, container, inventory, item, true)
    if ready ~= true then return ready == nil, visualReason end
    -- Selection is advisory. Re-read the registered source, its withdrawal
    -- setting and its live reserve immediately before the authoritative move.
    local allowed, withdrawalReason = withdrawalAllowed(storage, container, item)
    if not allowed then return false, withdrawalReason end
    if type(options) == "table" and type(options.validate) == "function" then
        local called, valid = pcall(options.validate)
        if not called or valid ~= true then return false, "base_supply_reserved" end
    end
    local transferred, reason
    if SC.WorkTransport and type(SC.WorkTransport.transferVerified) == "function" then
        transferred, reason = SC.WorkTransport.transferVerified(
            container, U().inventory(actor), item, actor)
    else
        transferred, reason = U().transferItemVerified(container, U().inventory(actor), item)
    end
    return transferred == true, transferred and "base_supply_taken"
        or reason or "base_supply_transfer_failed"
end

-- A caller that keeps its chosen shelf across updates passes the category it
-- chose that shelf for. The player may relabel the shelf while the worker
-- walks or plays the loot pose; that is a changed destination, exactly like
-- an unmarked or deposit-disabled shelf, so the caller selects again.
local function depositStillAllowed(storage, container, options)
    local accepts, reason = SC.BaseLife.storageAcceptsDeposit(storage, container)
    if accepts ~= true then return false, reason end
    local expected = type(options) == "table" and options.storageCategory or nil
    if expected ~= nil and storage.category ~= expected then
        return false, "base_storage_changed"
    end
    return true
end

local function depositCommitDeferred(options)
    return type(options) == "table" and type(options.deferCommit) == "function"
        and options.deferCommit() == true
end

-- Move an exact supply to its selected marked container.
-- This mirrors withdrawal: the worker approaches the storage, visibly uses it,
-- revalidates the registration at commit time, and verifies the identity move.
local function transferToStorage(actor, state, storage, container, item, requireDeposits, options)
    if type(storage) == "table" and storage.kind == "log_yard" then
        local square = SC.LogYard and SC.LogYard.tile(storage.x, storage.y,
            storage.z, storage.zoneId) or nil
        if not square then return false, "log_yard_unloaded" end
        local inventory = U().inventory(actor)
        if not inventory or not U().inventoryContains(inventory, item) then
            return false, "borrowed_supply_missing"
        end
        if not U().sameSquare(actor, square) then
            if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
                return false, "navigation_unavailable"
            end
            local approached, reason = SC.Navigation.requestAny(actor, { square }, "walk",
                workRoute({ action = "move_to_log_yard", targetSquare = square,
                    arrivalDistance = 0.45, workReach = true }, true))
            return approached == true, reason
        end
        if depositCommitDeferred(options) then return true, "base_storage_commit_wait" end
        local dropped, reason = SC.LogYard.deposit(actor, item, storage)
        if dropped == true and SC.LogYard.bundleAt
            and not (type(options) == "table" and options.deferLogYardBundle == true) then
            SC.LogYard.bundleAt(actor, square)
        end
        return dropped == true, dropped and "base_supply_returned" or reason
    end
    if U().inventoryContains(container, item) then
        local visual = state.storageTransferVisual
        if visual and visual.actor == actor and visual.item == item and visual.destination == container then
            local released, reason = cancelStorageVisual(actor, state, "base_supply_already_stored")
            if released ~= true then return true, reason end
        end
        return true, "base_supply_returned"
    end
    if type(storage) ~= "table" then return storageTransferFailure(actor, state, "base_storage_invalid") end
    if requireDeposits == true then
        local accepts, depositReason = depositStillAllowed(storage, container, options)
        if accepts ~= true then return storageTransferFailure(actor, state, depositReason) end
    end
    local object = SC.BaseLife.resolveObject(storage)
    local currentContainer = SC.BaseLife.resolveContainer(storage)
    if not object or not currentContainer then return storageTransferFailure(actor, state, "base_storage_unloaded") end
    if currentContainer ~= container then return storageTransferFailure(actor, state, "base_storage_changed") end
    local inventory = U().inventory(actor)
    local exactSource = type(options) == "table" and options.source or nil
    local source = exactSource or inventory
    local function sourceStillCarried()
        if not inventory or not U().inventoryContains(source, item) then return false end
        if not exactSource then return true end
        local owner, read = U().call(item, "getContainer")
        return read and owner == source and (source == inventory or SC.PersonalItems
            and SC.PersonalItems.ownedBy and SC.PersonalItems.ownedBy(item, actor) == true)
    end
    if not sourceStillCarried() then
        return storageTransferFailure(actor, state, "borrowed_supply_missing")
    end
    if requireDeposits == true then
        local accepts, depositReason = depositStillAllowed(storage, container, options)
        if accepts ~= true then return storageTransferFailure(actor, state, depositReason) end
    end
    local atStorage, targets, accessReason = U().directInteractionAccess(actor, object)
    if atStorage ~= true then
        if accessReason == "no_interaction_targets" then return false, accessReason end
        if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
            return false, "navigation_unavailable"
        end
        local approached, approachReason = SC.Navigation.requestAny(actor, targets, "walk", workRoute({
            action = "move_to_base_storage", targetSquare = U().squareOf(object),
            object = object, arrivalDistance = 0.35, requireSameSquare = true,
            continuousApproach = true,
            movementPriority = type(options) == "table"
                and tonumber(options.movementPriority) or nil,
            homeCargoRoute = type(options) == "table" and options.homeCargoRoute == true,
        }, true))
        return approached == true, approachReason
    end
    -- A caller can briefly defer the effect while preserving approach and
    -- the exact native pose it still owns.
    if depositCommitDeferred(options) then return true, "base_storage_commit_wait" end
    local ready, visualReason = storageVisualReady(actor, state, storage, object, source, container, item, false)
    if ready ~= true then return ready == nil, visualReason end
    local room, roomReason = true, nil
    if SC.WorkTransport and type(SC.WorkTransport.hasRoom) == "function" then
        room, roomReason = SC.WorkTransport.hasRoom(container, actor, item)
    else
        local allowed, called = U().call(container, "hasRoomFor", actor, item)
        if called then room = allowed == true end
    end
    if room ~= true then return false, roomReason or "destination_full" end
    -- Policy can change while the worker is walking or playing the loot pose.
    -- Revalidate immediately before the identity transfer, not just selection.
    if requireDeposits == true then
        local accepts, depositReason = depositStillAllowed(storage, container, options)
        if accepts ~= true then return false, depositReason end
    end
    if exactSource and not sourceStillCarried() then return false, "borrowed_supply_missing" end
    local moved, reason
    if SC.WorkTransport and type(SC.WorkTransport.transferVerified) == "function" then
        moved, reason = SC.WorkTransport.transferVerified(source, container, item, actor)
    else
        moved, reason = U().transferItemVerified(source, container, item)
    end
    return moved == true, moved and "base_supply_returned"
        or reason or "base_supply_return_failed"
end

-- Cleaning reserves exact tools and fluid vessels. Keep receipts on the saved job and
-- a job marker on each item: inventory and container objects are recreated
-- across reloads, while the job ID survives. Personal receipts carry no source
-- storage and therefore never return the owner's equipment to a camp shelf.
local CLEAN_MARKERS = {
    tool = "LF_CleanToolJobId", liquid = "LF_CleanLiquidJobId",
    concentrate = "LF_CleanConcentrateJobId", water = "LF_CleanWaterJobId",
}

local function cleaningLiquidAmount(item)
    if SC.CleaningSupplies then
        local info = SC.CleaningSupplies.inspect(item)
        return info and info.usable and info.amount or nil
    end
    local fluid = select(1, U().call(item, "getFluidContainer"))
    local bleach = Fluid and Fluid.Bleach
    local cleaning = Fluid and Fluid.CleaningLiquid
    if not fluid or ((not bleach or select(1, U().call(fluid, "contains", bleach)) ~= true)
        and (not cleaning or select(1, U().call(fluid, "contains", cleaning)) ~= true)) then
        return nil
    end
    local amount = select(1, U().call(fluid, "getAmount"))
    return tonumber(amount)
end

local function cleaningItemUsable(item, kind, job)
    if kind == "tool" then
        return ItemTag and ItemTag.CLEAN_STAINS
            and select(1, U().call(item, "hasTag", ItemTag.CLEAN_STAINS)) == true
            and select(1, U().call(item, "isBroken")) ~= true or false
    end
    if SC.CleaningSupplies then
        local info = SC.CleaningSupplies.inspect(item)
        local prep = job and job.target and job.target.cleanPreparation
        if not info then return false end
        if kind == "concentrate" then return info.pureCleaner and info.amount > 0.0001 end
        if kind == "water" then return info.waterOnly end
        if prep and prep.mode == "prepare" and prep.stage ~= "ready" then
            return info.known and (info.empty or info.waterOnly
                or info.mixture and info.cleanerName == prep.cleanerName)
        end
        return info.usable == true
    end
    local minimum = ZomboidGlobals and ZomboidGlobals.CleanBloodBleachAmount
    local amount = cleaningLiquidAmount(item)
    return type(minimum) == "number" and minimum > 0
        and amount ~= nil and amount >= minimum
end

local function cleaningReceipt(job, kind)
    local target = type(job) == "table" and job.target or nil
    return type(target) == "table" and type(target.cleanLoans) == "table"
        and target.cleanLoans[kind] or nil
end

local function cleaningMarked(item, job, kind)
    local data = item and U().modData(item) or nil
    local receipt = cleaningReceipt(job, kind)
    return type(data) == "table" and type(receipt) == "table"
        and data[CLEAN_MARKERS[kind]] == job.id
        and tostring(receipt.itemId) == tostring(select(1, U().call(item, "getID")))
end

local function cleaningLoanItem(actor, job, kind)
    local receipt = cleaningReceipt(job, kind)
    if not receipt then return nil, nil, nil end
    local inventory = actor and U().inventory(actor) or nil
    local storage = SC.BaseLife.storage(receipt.sourceStorageId)
    local container = storage and SC.BaseLife.resolveContainer(storage) or nil
    local cached = cleaningLoanCache[job] and cleaningLoanCache[job][kind]
    if cached and cleaningMarked(cached, job, kind) then
        -- Native action validity is polled every frame. An exact retained
        -- identity needs membership checks, not another whole shelf survey.
        if inventory and U().inventoryContains(inventory, cached) then
            return cached, true, nil, storage, container
        end
        if container and U().inventoryContains(container, cached) then
            return cached, false, nil, storage, container
        end
    end
    local owned, found
    for _, item in ipairs(inventory and U().inventoryItemsDeep(inventory, 512, 24) or {}) do
        local data = U().modData(item)
        if type(data) == "table" and data[CLEAN_MARKERS[kind]] == job.id then
            if found then return nil, nil, "cleaning_loan_ambiguous" end
            found, owned = item, true
        end
    end
    if container then
        for _, item in ipairs(U().inventoryItems(container, 1024)) do
            local data = U().modData(item)
            if type(data) == "table" and data[CLEAN_MARKERS[kind]] == job.id then
                if found and found ~= item then
                    return nil, nil, "cleaning_loan_ambiguous" end
                found, owned = item, false
            end
        end
    end
    if found then
        if owned and inventory and not U().inventoryContains(inventory, found) then
            local nested = select(1, U().call(found, "getContainer"))
            if not nested or U().transferItemVerified(nested, inventory, found) ~= true then
                return nil, nil, "cleaning_loan_nested_unreachable"
            end
        end
        local id = select(1, U().call(found, "getID"))
        if id == nil then return nil, nil, "cleaning_loan_id_missing" end
        -- Restored companion inventory items can have new native IDs. A
        -- unique marked item on the assigned worker is the recovery proof.
        if tostring(id) ~= tostring(receipt.itemId) then
            if not owned or job.assignedId ~= U().idOf(actor) then
                return nil, nil, "cleaning_loan_id_changed" end
            receipt.itemId = id
        end
    end
    if found then
        cleaningLoanCache[job] = cleaningLoanCache[job] or {}
        cleaningLoanCache[job][kind] = found
    end
    return found, owned, nil, storage, container
end

local function carriedCleaningItem(actor, kind, job)
    local inventory = U().inventory(actor)
    for _, item in ipairs(U().inventoryItemsDeep(inventory, 180, 12)) do
        if cleaningItemUsable(item, kind)
            and (not BaseWork.choreReserved(item)
                or job and cleaningMarked(item, job, kind))
            and U().modData(item) ~= nil then
            return item
        end
    end
    return nil
end

local function findCleaningSource(actor, kind)
    local cached = cleaningSourceCache[actor]
    local remembered = cached and cached[kind]
    if remembered then
        local storage = SC.BaseLife.storage(remembered.storageId)
        local container = storage and SC.BaseLife.resolveContainer(storage)
        local item = remembered.item
        local itemType = item and U().itemType(item)
        if storage and SC.BaseLife.withdrawable(storage)
            and container and U().inventoryContains(container, item)
            and itemType and cleaningItemUsable(item, kind)
            and not BaseWork.choreReserved(item)
            and sourceItemAvailable(storage, itemType)
            and not (SC.WorkTransport and SC.WorkTransport.foreignProtected
                and SC.WorkTransport.foreignProtected(item, actor) == true)
            and not (SC.PersonalItems and SC.PersonalItems.isProtected
                and SC.PersonalItems.isProtected(item, actor, "base_clean")) then
            return storage, container, item
        end
        cached[kind] = nil
    end
    local seen = {}
    for _, category in ipairs({ "tools", "general", "crafting", false }) do
        for _, storage in ipairs(SC.BaseLife.storageRows(category or nil, true)) do
            if not seen[storage.id] then
                seen[storage.id] = true
                local container = SC.BaseLife.resolveContainer(storage)
                if container then
                    for _, item in ipairs(storageItemSlice(container)) do
                        local itemType = U().itemType(item)
                        if itemType and cleaningItemUsable(item, kind)
                            and not BaseWork.choreReserved(item)
                            and sourceItemAvailable(storage, itemType)
                            and not (SC.WorkTransport and SC.WorkTransport.foreignProtected
                                and SC.WorkTransport.foreignProtected(item, actor) == true)
                            and not (SC.PersonalItems and SC.PersonalItems.isProtected
                                and SC.PersonalItems.isProtected(item, actor, "base_clean")) then
                            cached = cached or {}
                            cached[kind] = { storageId = storage.id, item = item }
                            cleaningSourceCache[actor] = cached
                            return storage, container, item
                        end
                    end
                end
            end
        end
    end
    return nil
end

function BaseWork.cleaningSuppliesAvailable(actor, job, remainingBudget)
    if not actor then return false end
    if SC.CleaningSupplies then
        if job and job.target and (job.target.cleanLoans or job.target.cleanPreparation) then return true end
        local plan, reason = SC.CleaningSupplies.plan(actor, job, remainingBudget)
        -- A bounded survey is pending, not proof of missing supplies. The
        -- accepted cleaning job continues that same survey before acting.
        return plan ~= nil or reason == "cleaning_supplies_scanning", reason
    end
    for _, kind in ipairs({ "tool", "liquid" }) do
        local borrowed = job and cleaningReceipt(job, kind)
        local loanItem = borrowed and cleaningLoanItem(actor, job, kind) or nil
        if not loanItem and not carriedCleaningItem(actor, kind, job)
            and not findCleaningSource(actor, kind) then return false end
    end
    return true
end

SC.DecisionCandidateOffers = SC.DecisionCandidateOffers or {}
function SC.DecisionCandidateOffers.BaseWork(context, scores)
    if not context.campDuty then return end
    local actor, bleeding, selfMedicalNeed = context.actor, context.bleeding, context.selfMedicalNeed
    local threatCount, immediate, humanThreat = context.threatCount, context.immediate, context.humanThreat
    local campDeposit = context.campDeposit
    if not bleeding then
        -- Finish verified deposits and borrowed-tool returns before
        -- ordinary surplus sorting can reclaim this resident forever.
        local quietHere = not selfMedicalNeed and threatCount == 0 and immediate == 0
            and humanThreat == nil
        local settlement = quietHere
            and SC.Production and type(SC.Production.settlementFor) == "function"
            and SC.Production.settlementFor(actor) or nil
        -- These two only lift work above routine upkeep (logistics 74).
        -- A zombie that is close but not yet attacking scores 72 and an
        -- alarm 64-70, so neither may apply while either is about. At 77
        -- a resident with an assigned job still stops to dress a wound
        -- (rescue starts at 78).
        local priorityWork = quietHere and not context.baseAlarm
            and SC.BaseLife and SC.BaseLife.priorityWorkFor
            and SC.BaseLife.priorityWorkFor(U().idOf(actor))
        local cleaningSettlement = quietHere and not context.baseAlarm
            and SC.BaseWork and SC.BaseWork.cleaningSettlement
            and SC.BaseWork.cleaningSettlement(actor)
        -- Exact borrowed supplies must finish/return before optional
        -- loadout searches.
        -- Pending jobs can win before the next deposit. Once the
        -- resident reserved an item and started walking to its shelf,
        -- keep that trip unless work already needs settling or an
        -- animal needs immediate attention.
        local urgentAnimalWork = campDeposit and priorityWork and SC.AnimalWork
            and (SC.AnimalWork.doorJob(priorityWork)
                or SC.AnimalWork.urgentMilkJob and SC.AnimalWork.urgentMilkJob(priorityWork))
        if settlement or cleaningSettlement or urgentAnimalWork or not campDeposit then
            local work = scores.base_work
            return "base_work", (settlement or cleaningSettlement) and work.settlement
                or priorityWork and work.assigned or work.routine
        end
    end
end

function BaseWork.cleaningSettlement(actor)
    local state = actor and states[actor]
    local job = state and state.jobId and SC.BaseLife.job(state.jobId)
    if not job or jobUpdate(job) ~= "clean" or job.reservedBy ~= actorId(actor)
        or (job.state ~= "active" and job.state ~= "reserved") then return false end
    local loans = job.target and job.target.cleanLoans
    return type(loans) == "table" and (loans.tool ~= nil or loans.liquid ~= nil
        or loans.concentrate ~= nil or loans.water ~= nil)
end

local function clearCleaningLoan(job, kind, item)
    local receipt = cleaningReceipt(job, kind)
    if not receipt then return true end
    if item then
        local data = U().modData(item)
        if type(data) ~= "table" then return false end
        if data[CLEAN_MARKERS[kind]] == job.id then
            data[CLEAN_MARKERS[kind]] = nil
        end
    end
    job.target.cleanLoans[kind] = nil
    if cleaningLoanCache[job] then cleaningLoanCache[job][kind] = nil end
    if not job.target.cleanLoans.tool and not job.target.cleanLoans.liquid
        and not job.target.cleanLoans.concentrate and not job.target.cleanLoans.water then
        job.target.cleanLoans = nil
        job.target.cleanPreparation = nil
        if SC.CleaningSupplies and job.assignedId then
            local worker = U().resolveActor(job.assignedId)
            if worker then SC.CleaningSupplies.reset(worker) end
        end
        job.assignedId = nil
    end
    return true
end

local function returnCleaningLoans(actor, state, job, direct, onlyKinds)
    if SC.NativeActions and SC.NativeActions.workJobId
        and SC.NativeActions.workJobId(actor) == job.id then
        local kind = SC.NativeActions.workKind(actor)
        if type(kind) == "string" and string.find(kind, "cleaning_", 1, true) == 1 then
            local stopped, why = SC.NativeActions.cancelWork(actor, "cleaning_return")
            if stopped ~= true then return false, why end
        end
    end
    for _, kind in ipairs(onlyKinds or { "water", "concentrate", "tool", "liquid" }) do
        local receipt = cleaningReceipt(job, kind)
        if receipt then
            local item, carried, itemReason, storage, container =
                cleaningLoanItem(actor, job, kind)
            if itemReason then return false, itemReason end
            if item and carried then
                if not storage then
                    -- An unmarked source cannot receive the borrowed object.
                    -- Keep it with the worker, now as ordinary inventory.
                    if not clearCleaningLoan(job, kind, item) then
                        return false, "cleaning_marker_uncertain" end
                elseif not container then
                    return false, "base_storage_unloaded"
                else
                    -- Finishing native cleaning can begin its normal pause in
                    -- this very update, after Decision's pacing gate. Wait
                    -- before walking or looting; cancellation's direct rollback
                    -- must still be able to settle the exact borrowed item.
                    if not direct and SC.NativeActions and SC.NativeActions.pacingStatus
                        and SC.NativeActions.pacingStatus(actor) == true then
                        return nil, "cleaning_return_pending"
                    end
                    local returned, reason
                    if direct then
                        returned, reason = BaseWork.restoreToStorage(actor,
                            storage, container, item)
                    else
                        returned, reason = transferToStorage(actor, state,
                            storage, container, item)
                    end
                    if returned == true and reason ~= "base_supply_returned" then
                        return nil, reason
                    end
                    if returned ~= true then
                        if reason == "base_storage_action_rejected" then
                            return nil, "cleaning_storage_busy" end
                        return false, reason
                    end
                    if not U().inventoryContains(container, item) then
                        return false, "cleaning_return_unverified" end
                    if not clearCleaningLoan(job, kind, item) then
                        return false, "cleaning_marker_uncertain" end
                end
            elseif item and container and U().inventoryContains(container, item) then
                if not clearCleaningLoan(job, kind, item) then
                    return false, "cleaning_marker_uncertain" end
            elseif not storage then
                clearCleaningLoan(job, kind, item)
            elseif not container then
                return false, "base_storage_unloaded"
            else
                -- The player moved the item. Its marker goes stale when this
                -- receipt is cleared; never fabricate a replacement.
                clearCleaningLoan(job, kind, nil)
            end
        end
    end
    return true
end

local function stageCleaningItem(actor, state, job, kind)
    local receipt = cleaningReceipt(job, kind)
    if receipt then
        local item, carried, reason, storage, container =
            cleaningLoanItem(actor, job, kind)
        if reason then return false, reason, true end
        if item and carried and cleaningItemUsable(item, kind, job) then
            return true, "cleaning_supply_carried" end
        if item and carried then
            local returned, why = returnCleaningLoans(actor, state, job)
            return returned, why or "cleaning_supply_exhausted", returned == false
        end
        if not item then
            if storage and not container then return false, "base_storage_unloaded", true end
            clearCleaningLoan(job, kind, nil)
            return true, "cleaning_supply_reselecting"
        end
        if not storage or not container then
            return false, "base_storage_unloaded", true end
        local taken, why = transferFromStorage(actor, state, storage, container, item)
        if U().inventoryContains(U().inventory(actor), item) then
            return true, "cleaning_supply_carried" end
        -- A failed withdrawal is conclusive for this source. The caller
        -- settles any selected or already borrowed supplies before blocking.
        return taken == true, why, taken == false
    end
    if carriedCleaningItem(actor, kind, job) then
        return true, "cleaning_personal_supply" end
    local storage, container, item = findCleaningSource(actor, kind)
    if not item then return false, "cleaning_supplies_missing", true end
    local id = select(1, U().call(item, "getID"))
    local data = U().modData(item)
    if id == nil or type(data) ~= "table" then
        return false, "cleaning_supply_id_missing", true end
    local marker = CLEAN_MARKERS[kind]
    if data[marker] ~= nil and BaseWork.choreReserved(item) then
        return false, "cleaning_supply_reserved", true end
    job.target.cleanLoans = job.target.cleanLoans or {}
    job.target.cleanLoans[kind] = { sourceStorageId = storage.id, itemId = id }
    job.assignedId = U().idOf(actor)
    data[marker] = job.id
    return true, "cleaning_supply_selected"
end

-- A preparation reserves the exact objects before the first withdrawal.
-- Personal objects receive recovery markers too, but never a storage return.
local function selectCleaningPlan(actor, job, plan)
    local selected = { tool = plan.tool, liquid = plan.liquid,
        concentrate = plan.concentrate, water = plan.water and plan.water.item and plan.water or nil }
    for _, row in pairs(selected) do
        if not SC.CleaningSupplies.available(row, actor, job)
            or select(1, U().call(row.item, "getID")) == nil then
            return false, "cleaning_supply_changed"
        end
    end
    job.target.cleanPreparation = { mode = plan.mode, volume = plan.volume,
        cleanerName = plan.cleanerName, stage = plan.mode == "prepare" and "gathering" or "ready" }
    job.target.cleanLoans, job.assignedId = {}, actorId(actor)
    cleaningLoanCache[job] = {}
    for kind, row in pairs(selected) do
        local data = U().modData(row.item)
        if type(data) ~= "table" then return false, "cleaning_marker_uncertain" end
        job.target.cleanLoans[kind] = { sourceStorageId = row.storageId,
            itemId = select(1, U().call(row.item, "getID")), personal = row.personal == true }
        data[CLEAN_MARKERS[kind]] = job.id
        cleaningLoanCache[job][kind] = row.item
        if row.personal and not U().inventoryContains(U().inventory(actor), row.item) then
            if U().transferItemVerified(row.container, U().inventory(actor), row.item) ~= true then
                return false, "cleaning_loan_nested_unreachable"
            end
        end
    end
    if plan.water and plan.water.object then
        local object, square = plan.water.object, U().squareOf(plan.water.object)
        if not square then return false, "cleaning_water_source_changed" end
        job.target.cleanPreparation.waterSource = { x = square:getX(), y = square:getY(), z = square:getZ(),
            index = select(1, U().call(object, "getObjectIndex")),
            sprite = select(1, U().call(object, "getSpriteName")) }
    end
    return true
end

function BaseWork.cleaningPreparationItem(actor, job, kind)
    local item, carried, reason = cleaningLoanItem(actor, job, kind)
    if reason then return nil, reason end
    if not carried then return nil, "cleaning_loan_missing" end
    return item
end

local function cleaningWaterSource(prep)
    local point = prep.waterSource
    local square = point and U().gridSquare(point.x, point.y, point.z)
    local found
    if square then U().squareObjects(square, function(object)
        if select(1, U().call(object, "getObjectIndex")) == point.index
            and select(1, U().call(object, "getSpriteName")) == point.sprite
            and SC.CleaningSupplies.sourceUsable(object) then found = object return false end
        return true
    end, 48) end
    return found
end

function BaseWork.canMixCleaning(actor, jobId, source, bucket, fromWorld)
    local job = SC.BaseLife.job(jobId)
    local prep = job and job.target.cleanPreparation
    local registered = SC.Registry and SC.Registry.byId and SC.Registry.byId(actorId(actor))
    if not prep or U().isDead(actor) or not registered or registered.actor ~= actor
        or job.reservedBy ~= actorId(actor)
        or (job.state ~= "active" and job.state ~= "reserved")
        or not SC.BaseLife.withinWorkReach(actor)
        or BaseWork.cleaningPreparationItem(actor, job, "liquid") ~= bucket then return false end
    local bucketInfo = SC.CleaningSupplies.inspect(bucket)
    if not bucketInfo or not bucketInfo.known
        or bucketInfo.cleaner and bucketInfo.cleanerName ~= prep.cleanerName
        or bucketInfo.waterAmount > prep.volume * 0.95 + 0.0001
        or bucketInfo.cleanerAmount > prep.volume * 0.05 + 0.0001 then return false end
    if fromWorld then
        return prep.stage == "water" and cleaningWaterSource(prep) == source
            and SC.CleaningSupplies.canReceive(bucket,
                select(1, U().call(source, "isTaintedWater")) == true and "TaintedWater" or "Water")
            and U().directInteractionAccess(actor, source) == true
    end
    local kind = prep.stage == "water" and "water" or prep.stage == "concentrate" and "concentrate"
    if not kind or BaseWork.cleaningPreparationItem(actor, job, kind) ~= source then return false end
    local info, donor = SC.CleaningSupplies.inspect(bucket), SC.CleaningSupplies.inspect(source)
    if not info or not info.known or not donor then return false end
    if not SC.CleaningSupplies.canReceive(bucket, kind == "water"
        and (donor.TaintedWater > 0 and "TaintedWater" or "Water") or prep.cleanerName) then return false end
    return kind == "water" and donor.waterOnly
        or kind == "concentrate" and donor.pureCleaner and donor.cleanerName == prep.cleanerName
end

local function prepareCleaningMixture(actor, state, job)
    local C, prep = SC.CleaningSupplies, job.target.cleanPreparation
    if not C then return true end
    -- A batch nobody holds a receipt for describes nothing: its worker is gone
    -- or its selection never finished. Plan again instead of failing forever.
    if prep and not (cleaningReceipt(job, "tool") or cleaningReceipt(job, "liquid")
        or cleaningReceipt(job, "concentrate") or cleaningReceipt(job, "water")) then
        job.target.cleanPreparation, job.target.cleanLoans, prep = nil, nil, nil
    end
    if not prep then
        if job.target.cleanLoans then return true end -- Older saves finish their existing loans.
        local plan, why = C.plan(actor, job)
        if not plan then return nil, why, why ~= "cleaning_supplies_scanning" end
        local selected, selectionReason = selectCleaningPlan(actor, job, plan)
        if not selected then return nil, selectionReason, true end
        prep = job.target.cleanPreparation
    end
    if prep.mode == "undiluted" and not job.target.cleanFallbackReported then
        job.target.cleanFallbackReported = true
        if not prep.fallbackReported then
            U().say(actor, "I'll use the cleaner straight.")
        end
    end
    if prep.stage == "ready" then
        if prep.mode == "mixed" and not prep.noticePresented then
            prep.noticePresented = true
            return nil, "cleaning_using_mixture"
        end
        return true
    end
    if prep.stage == "gathering" then
        for _, kind in ipairs({ "tool", "liquid", "concentrate", "water" }) do
            if cleaningReceipt(job, kind) then
                local staged, why, terminal = stageCleaningItem(actor, state, job, kind)
                if not staged or why ~= "cleaning_supply_carried" then
                    return nil, why or "cleaning_preparing_mixture", terminal == true
                end
            end
        end
        prep.cleanerFirst, prep.stage = true, "concentrate"
    end
    if prep.stage == "return_donors" then
        local returned, why = returnCleaningLoans(actor, state, job, false, { "water", "concentrate" })
        if returned ~= true then return nil, why, returned == false end
        prep.stage = "ready"
        return true
    end
    local bucket, why = BaseWork.cleaningPreparationItem(actor, job, "liquid")
    if not bucket then return nil, why, true end
    local info = C.inspect(bucket)
    if not info or not info.known or info.cleaner and info.cleanerName ~= prep.cleanerName
        or info.waterAmount > prep.volume * 0.95 + 0.0001
        or info.cleanerAmount > prep.volume * 0.05 + 0.0001 then
        return nil, "cleaning_mixture_changed", true
    end
    if prep.nativePending then
        if SC.NativeActions.isWorkActive(actor) then return nil, "cleaning_preparing_mixture" end
        local finished, finishReason = SC.NativeActions.finishWork(actor)
        if finished ~= true then return nil, finishReason, true end
        -- Hand restoration can finish on a later update. Re-read the actual
        -- bucket after cleanup rather than reconciling a pre-cleanup snapshot.
        info = C.inspect(bucket)
        if not info or not info.known then return nil, "cleaning_mixture_transfer_unverified", true end
        if prep.transferProof and (prep.transferProof.uncertain or prep.transferProof.inFlight) then
            return nil, "cleaning_mixture_transfer_unverified", true
        end
        -- Native transfers can be partially committed when interrupted. The
        -- current components, not a replay flag, determine the remaining dose.
        local change = info.amount - (prep.beforeAmount or info.amount)
        if change < -0.0001 or change > (prep.requested or 0) + 0.001 then
            return nil, "cleaning_mixture_transfer_unverified", true
        end
        if prep.transferProof and prep.transferProof.observed == true
            and math.abs((tonumber(prep.transferProof.credit) or 0) - change) > 0.001 then
            return nil, "cleaning_mixture_transfer_unverified", true
        end
        if prep.donorBefore ~= nil then
            local donor = BaseWork.cleaningPreparationItem(actor, job,
                prep.stage == "water" and "water" or "concentrate")
            local donorInfo = C.inspect(donor)
            local proof = prep.transferProof
            -- AutoDrink can debit an ordinary water donor between native
            -- callbacks. Only a synchronous, paired pour receipt can separate
            -- that debit from the actual cleaning transfer. Legacy saves keep
            -- their stricter whole-action comparison.
            local paired = proof and proof.version == 1 and proof.observed == true
                and not proof.inFlight and not proof.uncertain
                and math.abs((tonumber(proof.credit) or 0) - change) <= 0.001
            if not donorInfo or not paired and math.abs(prep.donorBefore - donorInfo.amount - change) > 0.001 then
                U().diagnostic("cleaning", actor, "mixture debit mismatch job="..tostring(job.id)
                    .." stage="..tostring(prep.stage).." before="..tostring(prep.beforeAmount)
                    .." after="..tostring(info.amount).." donorBefore="..tostring(prep.donorBefore)
                    .." donorAfter="..tostring(donorInfo and donorInfo.amount))
                return nil, "cleaning_mixture_transfer_unverified", true
            end
        end
        prep.noProgress = change <= 0.0001 and (prep.noProgress or 0) + 1 or 0
        if prep.noProgress >= 3 then return nil, "cleaning_transfer_no_progress", true end
        prep.nativePending, prep.beforeAmount, prep.requested, prep.donorBefore = nil, nil, nil, nil
        prep.transferProof = nil
    end
    local needed = prep.stage == "water" and prep.volume * 0.95 - info.waterAmount
        or prep.volume * 0.05 - info.cleanerAmount
    if needed <= 0.0001 then
        if prep.cleanerFirst then
            prep.stage = prep.stage == "concentrate" and "water" or "return_donors"
        else prep.stage = prep.stage == "water" and "concentrate" or "return_donors" end
        return nil, "cleaning_preparing_mixture"
    end
    local source
    if prep.stage == "water" and prep.waterSource then
        source = cleaningWaterSource(prep)
        if not source then return nil, "cleaning_water_source_changed", true end
        local at, targets, accessReason = U().directInteractionAccess(actor, source)
        if at ~= true then
            if not targets or #targets == 0 then return nil, accessReason or "cleaning_water_unreachable", true end
            local x, y, z = U().position(actor)
            local travel = state.cleanWaterTravel
            if not travel or travel.source ~= source or travel.z ~= z
                or x and ((travel.x-x)^2 + (travel.y-y)^2) >= 0.0625 then
                travel = { source = source, x = x, y = y, z = z, progressAt = now() }
                state.cleanWaterTravel = travel
            end
            if now() - travel.progressAt >= 30000 then
                state.cleanWaterTravel = nil
                return nil, "cleaning_water_unreachable", true
            end
            local accepted, navigationReason = SC.Navigation.requestAny(actor, targets, "walk", workRoute({
                action = "move_to_cleaning_water", targetSquare = U().squareOf(source), object = source,
                arrivalDistance = 0.35, requireSameSquare = true }, true))
            return nil, accepted == true and (navigationReason or "cleaning_preparing_mixture")
                or "cleaning_water_unreachable", accepted ~= true
        end
        state.cleanWaterTravel = nil
    else
        source, why = BaseWork.cleaningPreparationItem(actor, job,
            prep.stage == "water" and "water" or "concentrate")
        if not source then return nil, why, true end
    end
    local donorInfo
    -- Only inventory donors have a finite source debit to reconcile. Fixed
    -- sources can be plumbed and keep their native available-water reading.
    if not (prep.stage == "water" and prep.waterSource) then donorInfo = C.inspect(source) else donorInfo = nil end
    local proof = { version = 1, credit = 0 }
    local accepted, actionReason = SC.CleaningSupplies.startCleaningFluidTransfer(
        actor, source, bucket, needed, job.id, prep.stage == "water" and prep.waterSource ~= nil, proof)
    if accepted ~= true then return nil, actionReason, true end
    prep.nativePending, prep.beforeAmount, prep.requested = true, info.amount, needed
    prep.donorBefore = donorInfo and donorInfo.amount or nil
    prep.transferProof = proof
    return nil, "cleaning_preparing_mixture"
end

local function prepareBuild(actor, state, job, info)
    if job.target.yardUnstack and SC.LogYard then
        local taken, reason, _, terminal = SC.LogYard.takeOne(actor, SC.LogYard.source(actor, nil, job), job)
        return taken, reason, terminal
    end
    local requirements, recipeOrReason = recipeRequirements(info)
    if not requirements then return false, recipeOrReason end
    for _, requirement in ipairs(requirements) do
        local storage, container, item, missingType = findSource(actor, requirement)
        if storage == nil then
            if missingType == "Base.Log" and SC.LogYard and SC.LogYard.source then
                local yard = SC.LogYard.source(actor)
                if yard then
                    local taken, reason, _, terminal = SC.LogYard.takeOne(actor, yard, job)
                    return taken, reason or "build_log_yard_unavailable", terminal
                end
            end
            return false, "missing_build_supply:" .. tostring(missingType)
        end
        if storage ~= false then
            return transferFromStorage(actor, state, storage, container, item)
        end
        -- Carried already: make sure it is somewhere the build action can use.
        for _, carriedType in ipairs(requirement.types) do
            if carriedSupplies(actor, carriedType) >= requirement.count then
                local staged, stagedReason = stageCarriedSupply(actor, carriedType, requirement.count)
                if not staged then return false, stagedReason or "carried_supply_unreachable" end
                break
            end
        end
    end
    state.requirementsReady = true
    return true, "build_supplies_ready"
end

local function actionActive(actor, action)
    if action == nil or type(ISTimedActionQueue) ~= "table" then return false end
    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    if type(queue) ~= "table" then return false end
    if queue.current == action then return true end
    for _, queued in ipairs(type(queue.queue) == "table" and queue.queue or {}) do
        if queued == action then return true end
    end
    return false
end

-- Remove exactly the build action owned by this job.  Clearing the whole
-- timed-action queue can destroy unrelated work from another mod, while merely
-- deleting the BaseLife row leaves Build 42 free to perform the accepted
-- construction later.
local function cancelBuildAction(actor, state, reason)
    local action = state and state.action or nil
    if action == nil then return true, "build_action_absent" end
    action.scCancelled, action.scCancelReason = true, reason or "build_cancelled"
    local queue = type(ISTimedActionQueue) == "table"
        and type(ISTimedActionQueue.getTimedActionQueue) == "function"
        and ISTimedActionQueue.getTimedActionQueue(actor) or nil
    if action.action ~= nil then
        invoke(actor, "cancelCompanionPendingAction", action.action)
    end
    if type(action.forceStop) == "function" then
        SC.Call.checked("base-work", "cancel-build-action", action.forceStop, action)
    end
    if type(queue) == "table" and type(queue.removeFromQueue) == "function" then
        pcall(queue.removeFromQueue, queue, action)
        if queue.current == action then
            queue.current = type(queue.queue) == "table" and queue.queue[1] or nil
        end
    end
    if state.entity and state.entity.buildPanelLogic
        and type(state.entity.buildPanelLogic.stopCraftAction) == "function" then
        SC.Call.checked("base-work", "cancel-craft-action",
            state.entity.buildPanelLogic.stopCraftAction, state.entity.buildPanelLogic)
    end
    if actionActive(actor, action) then return false, "build_action_cancel_failed" end
    state.action, state.entity, state.buildSpriteName = nil, nil, nil
    state.phase = "idle"
    return true, "build_action_cancelled"
end

local function squareObjectCount(square)
    local count = 0
    U().squareObjects(square, function() count = count + 1 end, 128)
    return count
end

local SCCompanionBuildAction = ISBuildAction:derive("SCCompanionBuildAction")

function SCCompanionBuildAction:stop()
    self.scStopped = true
    if type(ISBuildAction.stop) == "function" then ISBuildAction.stop(self) end
end

function SCCompanionBuildAction:perform()
    local job = self.scJobId and SC.BaseLife and SC.BaseLife.job
        and SC.BaseLife.job(self.scJobId) or nil
    if self.scCancelled == true or not job or job.reservedBy ~= self.scActorId
        or (job.state ~= "reserved" and job.state ~= "active") then
        self.scStopped = true
        local queue = type(ISTimedActionQueue) == "table"
            and type(ISTimedActionQueue.getTimedActionQueue) == "function"
            and ISTimedActionQueue.getTimedActionQueue(self.character) or nil
        if type(queue) == "table" and type(queue.removeFromQueue) == "function" then
            pcall(queue.removeFromQueue, queue, self)
            if queue.current == self then
                queue.current = type(queue.queue) == "table" and queue.queue[1] or nil
            end
        end
        return
    end
    -- Build 42's entity builder calls getSpecificPlayer(self.player) while
    -- assigning construction health.  Companions deliberately do not occupy a
    -- local-player slot, so bridge that lookup only for this synchronous create.
    local original = getSpecificPlayer
    local companion = self.character
    getSpecificPlayer = function(index)
        if companion and tonumber(index) == tonumber(companion:getPlayerNum()) then return companion end
        return original and original(index) or nil
    end
    local ok, reason = pcall(ISBuildAction.perform, self)
    getSpecificPlayer = original
    if not ok then error(reason) end
    -- A real completion receipt. Queue absence alone never proves a build.
    self.scCompleted = true
end

-- Did the requested construction actually appear? true, false, or nil when
-- the expected sprite cannot be read and the question stays open.
local function squareHasSprite(square, spriteName)
    if type(spriteName) ~= "string" or spriteName == "" then return nil end
    local found, readable = false, false
    U().squareObjects(square, function(object)
        local sprite = select(1, invoke(object, "getSprite"))
        local name = sprite and select(1, invoke(sprite, "getName")) or nil
        if type(name) == "string" then
            readable = true
            if name == spriteName then found = true end
        end
    end, 128)
    if found then return true end
    -- `readable and false or nil` would always be nil; be explicit.
    if readable then return false end
    return nil
end

local function fallenMarkerNames(job)
    if type(job) ~= "table" or jobUpdate(job) ~= "build"
        or (job.recipeId ~= "WoodCross" and job.recipeId ~= "RuggedCross")
        or type(job.fallenName) ~= "string" or job.fallenName == "" then
        return nil
    end
    local displayName = type(job.fallenDisplayName) == "string"
        and job.fallenDisplayName ~= "" and job.fallenDisplayName or job.fallenName
    return job.fallenName, displayName
end

-- Companion builds receive these fields before vanilla copies the cursor's
-- name and modData into the IsoThumpable. Player-completed queued crosses are
-- tagged when the world object is reconciled instead.
local function nameFallenMarker(job, square, spriteName)
    local name, displayName = fallenMarkerNames(job)
    if not name or type(spriteName) ~= "string" then return false end
    local marker
    U().squareObjects(square, function(object)
        local sprite = select(1, invoke(object, "getSprite"))
        if sprite and select(1, invoke(sprite, "getName")) == spriteName then
            marker = object
            return false
        end
    end, 128)
    if not marker then return false end
    local data = U().modData(marker)
    if type(data) ~= "table" then return false end
    data[FALLEN_NAME], data[FALLEN_DISPLAY_NAME], data[FALLEN_MARKER] =
        name, displayName, true
    invoke(marker, "setName", displayName)
    invoke(marker, "transmitModData")
    return true
end
BaseWork._nameFallenMarkerForTests = nameFallenMarker

-- A normal player build may finish a queued segment without going through the
-- companion action. Only world evidence advances it; an absent action cannot.
function BaseWork.reconcileBuildJob(job, actorId)
    if type(job) ~= "table" or jobUpdate(job) ~= "build" then return false, "not_build_job" end
    if actorId == nil and job.reservedBy ~= nil then return false, "worker_owns_job" end
    local square = targetSquare(job)
    if not square then return false, "build_target_unloaded" end
    local stages = type(job.stages) == "table" and job.stages or {}
    local lastRecipe = #stages > 0 and stages[#stages] or job.recipeId
    local finalSprite = BaseWork.recipeSprite(lastRecipe, job.face)
    if squareHasSprite(square, finalSprite) == true then
        nameFallenMarker(job, square, finalSprite)
        return SC.BaseLife.completeJob(job.id, actorId, "built")
    end
    local currentSprite = BaseWork.recipeSprite(job.recipeId, job.face)
    if squareHasSprite(square, currentSprite) == true then
        return SC.BaseLife.advanceBuildStage(job.id, actorId)
    end
    return false, "build_not_present"
end

-- Only an unloaded tile can come back by waiting. A loaded tile without the object
-- means the window or door is gone or was replaced, and retrying cannot change that.
local function barricadeTargetObject(job)
    local object, reason = SC.BaseLife.resolveObject(job.target)
    if object then return object end
    return nil, reason == "object_square_unloaded"
        and "barricade_target_unloaded" or "barricade_target_gone"
end

function BaseWork.reconcileBarricadeJob(job, actorId)
    if type(job) ~= "table" or jobUpdate(job) ~= "barricade"
        or type(job.target) ~= "table" then return false, "not_barricade_job" end
    if actorId == nil and job.reservedBy ~= nil then return false, "worker_owns_job" end
    local object, reason = barricadeTargetObject(job)
    if not object then return false, reason end
    -- A maintenance job names no side: the worker boards whichever it can reach.
    local side = job.target.barricadeSide
    for _, method in ipairs({ "getBarricadeOnSameSquare", "getBarricadeOnOppositeSquare" }) do
        if side == nil or (side == "opposite") == (method == "getBarricadeOnOppositeSquare") then
            local barricade = select(1, invoke(object, method))
            if barricade and select(1, invoke(barricade, "canAddPlank")) == false then
                return SC.BaseLife.completeJob(job.id, actorId, "barricaded")
            end
        end
    end
    return false, "barricade_not_full"
end

local externalBuildCursor = 1
function BaseWork.reconcileExternalBuilds()
    local base = SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active() or nil
    local jobs = base and base.jobs or nil
    if type(jobs) ~= "table" or #jobs == 0 then return 0 end
    local checked, changed = 0, 0
    while checked < math.min(4, #jobs) do
        if externalBuildCursor > #jobs then externalBuildCursor = 1 end
        local job = jobs[externalBuildCursor]
        checked = checked + 1
        local update = jobUpdate(job)
        if (update == "build" or update == "barricade")
            and job.reservedBy == nil then
            local okay
            if update == "build" then
                okay = BaseWork.reconcileBuildJob(job, nil)
            else
                okay = BaseWork.reconcileBarricadeJob(job, nil)
            end
            if okay == true then changed = changed + 1
            else externalBuildCursor = externalBuildCursor + 1 end
        else
            externalBuildCursor = externalBuildCursor + 1
        end
    end
    return changed
end

-- "complete", "missing" or "cancelled". A cancelled action, an unrelated
-- object appearing, or placement turning invalid are never a finished build.
local function buildOutcome(state, square)
    local completed = type(state.action) == "table" and state.action.scCompleted == true
    if not completed then return "cancelled" end
    local built = squareHasSprite(square, state.buildSpriteName)
    if built == true then return "complete" end
    if built == false then return "missing" end
    -- Sprite identity unreadable: fall back to the old evidence, but only
    -- together with a real completion receipt.
    if squareObjectCount(square) > (state.initialObjectCount or 0) then return "complete" end
    return "missing"
end
BaseWork._buildOutcomeForTests = buildOutcome

local function startBuildAction(actor, state, job, info, square)
    if not ArrayList or type(ArrayList.new) ~= "function" then
        return false, "build_container_list_unavailable"
    end
    local containers = ArrayList.new()
    containers:add(U().inventory(actor))
    local entity = ISBuildIsoEntity:new(actor, info, tonumber(job.face) or 1, containers)
    if not entity then return false, "build_entity_creation_failed" end
    local fallenName, fallenDisplayName = fallenMarkerNames(job)
    if fallenName then
        entity.name = fallenDisplayName
        entity.modData = type(entity.modData) == "table" and entity.modData or {}
        entity.modData[FALLEN_NAME] = fallenName
        entity.modData[FALLEN_DISPLAY_NAME] = fallenDisplayName
        entity.modData[FALLEN_MARKER] = true
    end
    entity.nSprite = tonumber(job.face) or 1
    -- The vanilla entity cursor uses getSprite() to set its facing, but its
    -- inherited method may return nil: rendering/building uses getFace().
    local sprite = entity:getSprite() or BaseWork.recipeSprite(job.recipeId, job.face)
    if entity:isValid(square) ~= true then return false, "build_target_invalid" end
    local recipeInfo = select(1, invoke(info, "getRecipe"))
    local recipe = recipeInfo and select(1, invoke(recipeInfo, "getCraftRecipe")) or nil
    local duration = recipe and select(1, invoke(recipe, "getTime")) or 200
    duration = math.max(1, tonumber(duration) or 200)
    local action = SCCompanionBuildAction:new(actor, entity,
        select(1, U().position(square)), select(2, U().position(square)),
        select(3, U().position(square)), entity.north, sprite, duration)
    if not action then return false, "build_action_creation_failed" end
    action.scJobId, action.scActorId, action.scEntity = job.id, actorId(actor), entity
    if entity.buildPanelLogic and type(action.setOnComplete) == "function" then
        action:setOnComplete(entity.onActionComplete, entity)
        action:setOnCancel(entity.onActionComplete, entity)
        entity.buildPanelLogic:startCraftAction(action)
    end
    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    if type(queue) ~= "table" or queue.current ~= nil
        or (type(queue.queue) == "table" and #queue.queue > 0) then
        if entity.buildPanelLogic then entity.buildPanelLogic:stopCraftAction() end
        return false, "actor_has_native_action"
    end
    local queued, reason = pcall(ISTimedActionQueue.add, action)
    if not queued or not actionActive(actor, action) then
        if entity.buildPanelLogic then entity.buildPanelLogic:stopCraftAction() end
        return false, queued and "build_action_not_retained" or tostring(reason)
    end
    state.action, state.entity = action, entity
    state.buildSpriteName = type(sprite) == "string" and sprite or nil
    state.initialObjectCount, state.startedAt = squareObjectCount(square), now()
    state.phase = "building"
    SC.BaseLife.touchJob(job.id, actorId(actor), "active")
    return true, "build_started"
end

function BaseWork.updateBuildJob(actor, state, job)
    local square = targetSquare(job)
    if not square then return false, "build_target_unloaded", true end
    if state.phase ~= "building" then
        local reconciled = BaseWork.reconcileBuildJob(job, actorId(actor))
        if reconciled == true then
            state.phase, state.action, state.entity = "idle", nil, nil
            state.buildSpriteName = nil
            return true, "build_already_present"
        end
    end
    local info = BaseWork.recipeInfo(job.recipeId)
    if not info then return false, "build_recipe_missing", true end
    if state.phase ~= "building" then
        local prepared, reason, terminal = prepareBuild(actor, state, job, info)
        if not prepared or reason ~= "build_supplies_ready" then return prepared, reason, terminal end
        local approaches = SC.Navigation and SC.Navigation.interactionTargets
            and SC.Navigation.interactionTargets(actor, square) or {}
        local adjacent = approaches[1] or freeAdjacent(square, actor)
        if not adjacent then return false, "build_approach_missing", true end
        if #approaches == 0 then approaches[1] = adjacent end
        if U().distance(actor, adjacent) > 0.8 then
            if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
                return false, "navigation_unavailable", true
            end
            local approached, approachReason = SC.Navigation.requestAny(actor, approaches, "walk", workRoute({
                action = "move_to_base_build", targetSquare = square,
                arrivalDistance = 0.8,
            }, true))
            return approached == true, approachReason
        end
        return startBuildAction(actor, state, job, info, square)
    end
    if actionActive(actor, state.action) then
        SC.BaseLife.touchJob(job.id, actorId(actor), "active")
        return true, "building"
    end
    local outcome = buildOutcome(state, square)
    if outcome == "complete" then
        nameFallenMarker(job, square, state.buildSpriteName)
        SC.BaseLife.advanceBuildStage(job.id, actorId(actor))
        state.phase, state.action, state.entity = "idle", nil, nil
        state.buildSpriteName = nil
        if SC.NativeActions and type(SC.NativeActions.noteResult) == "function" then
            SC.NativeActions.noteResult(actor, "base_build", "built", { kind = "long" })
        end
        return true, "build_complete"
    end
    state.phase, state.action, state.entity = "idle", nil, nil
    state.buildSpriteName = nil
    -- The job stays unfinished, so a later attempt can still build it.
    return false, outcome == "missing" and "build_result_missing" or "build_action_cancelled", true
end

-- The game's own shelf label (DisplayCategory) decides first. getCategory()
-- reports "Weapon" for every Build 42 hand weapon, which includes hammers,
-- axes, shovels and even planks, so it cannot tell a work tool or building
-- material from a pistol. Shells, magazines and pills have no telling word
-- in their type names either.
local DISPLAY_CATEGORIES = {
    ammo = "ammunition",
    firstaid = "medical", firstaidweapon = "medical", bandage = "medical",
    tool = "tools", toolweapon = "tools", gardeningweapon = "tools",
    cooking = "tools", cookingweapon = "tools", vehiclemaintenance = "tools",
    vehiclemaintenanceweapon = "tools", fishing = "tools", fishingweapon = "tools",
    lightsource = "tools", communications = "tools", trapping = "tools", security = "tools",
    weapon = "weapons", weaponcrafted = "weapons", sportsweapon = "weapons",
    weaponpart = "weapons", explosives = "weapons",
    literature = "literature", skillbook = "literature", cartography = "literature",
    bag = "clothing", container = "clothing", protectivegear = "clothing",
    electronics = "crafting", furniture = "crafting", household = "crafting", junk = "crafting",
    paint = "construction", memento = "valuables",
    food = "food",
}

-- Raw crafting stock is not all building material. Keep this narrow and use
-- native tags for filled concrete vessels and wire, rather than substrings
-- which also match unrelated equipment such as wireless headphones.
local CONSTRUCTION_ITEMS = {
    log=true, logstacks2=true, logstacks3=true, logstacks4=true, plank=true, largeplank=true,
    nails=true, nailsbox=true, nailscarton=true, doorknob=true, hinge=true,
    sheetmetal=true, smallsheetmetal=true, metalbar=true, metalpipe=true, leadpipe=true,
    ironbar=true, ironbarhalf=true, steelbar=true, steelbarhalf=true, steelrodhalf=true,
    wire=true, wirestack=true, barbedwire=true, barbedwirestack=true,
    sandbag=true, gravelbag=true, concretepowder=true, claybrick=true, lumber=true,
    stoneblock=true, claytile=true, clayshingle=true, plasterpowder=true, wallpaperpastepowder=true,
}
local NOT_FARM_STORAGE = {
    watercontainer=true, cooking=true, cookingweapon=true, memento=true,
    material=true, materialweapon=true, literature=true, skillbook=true, cartography=true,
    firstaid=true, firstaidweapon=true, bandage=true, ammo=true, weaponpart=true,
    clothing=true, protectivegear=true, bag=true, electronics=true, furniture=true,
    household=true, junk=true, vehiclemaintenance=true, vehiclemaintenanceweapon=true,
    lightsource=true, communications=true,
}

-- Hand tools are weapons too, so either shelf is a proper home for them.
local DUAL_USE_DISPLAY = { toolweapon = true, gardeningweapon = true, cookingweapon = true }

local function displayCategory(item)
    return string.lower(tostring(select(1, invoke(item, "getDisplayCategory")) or ""))
end

local function isHandTool(item)
    return DUAL_USE_DISPLAY[displayCategory(item)] == true
        or U().itemHasTag(item, "Hammer") or U().itemHasTag(item, "Saw")
        or U().itemHasTag(item, "Screwdriver")
end

-- Returns the category and whether it is certain. Only the final crafting
-- fallback is a guess.
local function classifyItem(item)
    if SC.FarmStorage and SC.FarmStorage.isManure(item) then return "manure",true end
    if SC.CleaningSupplies and (SC.CleaningSupplies.isTool(item)
        or SC.CleaningSupplies.containsCleaner(item)) then return "tools", true end
    if SC.MedicKit and SC.MedicKit.isKit(item) then return "medical", true end
    if SC.ExpeditionFuel and SC.ExpeditionFuel.canInfo(item) then return "tools", true end
    local itemType = string.lower(tostring(U().itemType(item) or ""))
    local shortType = itemType:match("%.([^%.]+)$") or itemType
    local display = displayCategory(item)
    local category = select(1, invoke(item, "getCategory"))
    category = string.lower(tostring(category or ""))
    -- Filled milk is food; an empty canteen is water equipment, even though
    -- milking can also borrow it. That work capability must not steal its shelf.
    local fluid = select(1, invoke(item, "getFluidContainer"))
    for _, name in ipairs({ "CowMilk", "SheepMilk" }) do
        if Fluid and Fluid[name] and fluid
            and (tonumber((select(1, invoke(fluid, "getAmount")))) or 0) > 0
            and select(1, invoke(fluid, "isPureFluid", Fluid[name])) == true then
            return "fresh_food", true
        end
    end
    local farmDisplay = not NOT_FARM_STORAGE[display]
        and (display ~= "reciperesource" or shortType:find("bagseed", 1, true) ~= nil)
    if display == "gardening" or display == "watercontainer" and (shortType == "wateredcan"
        or shortType == "feedingbottle" or shortType:find("wateringcan", 1, true) == 1) then
        return "farming", true
    end
    if SC.FarmWork and type(SC.FarmWork.isFarmingSupply) == "function"
        and farmDisplay
        and SC.FarmWork.isFarmingSupply(item) == true then return "farming", true end
    if SC.BaseLife.isValuableItem(item) then
        return "valuables", true
    end
    local isClothing, clothingKnown = invoke(item, "IsClothing")
    if category == "clothing" or display == "clothing"
        or (clothingKnown and isClothing == true) then
        return "clothing", true
    end
    if category == "literature" or category == "map" then return "literature", true end
    if display == "gardening" then return "farming", true end
    if SC.Medical and SC.Medical.dressingRank and SC.Medical.dressingRank(item, false) then
        return "medical", true
    end
    if display == "firstaid" or display == "firstaidweapon" or display == "bandage" then
        return "medical", true
    end
    if category == "food" then return SC.BaseLife.foodStorageCategory(item), true end
    if display == "watercontainer" or display == "water" then return "water", true end
    if SC.Needs and type(SC.Needs.isDrinkingContainer)=="function"
        and SC.Needs.isDrinkingContainer(item) then return "water",true end
    -- Typed ammunition cases remain by ammunition; a bag's name alone is not
    -- ammunition. First-aid kits and owned/marked items keep their own guards.
    if U().itemHasTag(item, "AmmoCase") or U().itemHasTag(item, "ReloadFastShells")
        or U().itemHasTag(item, "ReloadFastBullets") then
        return "ammunition", true
    end
    if display == "material" or display == "materialweapon" then
        if CONSTRUCTION_ITEMS[shortType] or U().itemHasTag(item, "Concrete")
            or U().itemHasTag(item, "Wire") or U().itemHasTag(item, "Log")
            or U().itemHasTag(item, "PlasterBucket") or U().itemHasTag(item, "Wallpaper")
            or U().itemHasTag(item, "WallpaperPaste") then
            return "construction", true
        end
        return "crafting", true
    end
    if display == "householdweapon" and (U().itemHasTag(item, "Write")
        or U().itemHasTag(item, "Scissors") or U().itemHasTag(item, "NoMaintenanceXp")
        or shortType:find("closedumbrella", 1, true) == 1) then return "tools", true end
    local shelf = DISPLAY_CATEGORIES[display]
    if shelf == "food" or category == "food" then
        return SC.BaseLife.foodStorageCategory(item), true
    end
    if shelf then return shelf, true end
    if category == "container" then return "clothing", true end
    if CONSTRUCTION_ITEMS[shortType] then return "construction", true end
    -- Compatibility hints are used only when the game/mod supplies no telling
    -- shelf metadata. In particular, BackgammonBoard and round furniture are
    -- never ammunition, and a propane bottle is not inferred to be water.
    local generic = display == "" or display == "item" or display == "normal"
        or display == "weapon"
    if not generic then
        if category == "weapon" then return "weapons", true end
        return "crafting", false
    end
    if U().itemHasTag(item, "WaterContainer") then return "water", true end
    if string.find(itemType, "bandage", 1, true) or string.find(itemType, "rippedsheet", 1, true)
        or string.find(itemType, "disinfect", 1, true) then return "medical", true end
    if shortType:find("ammo", 1, true) == 1 or shortType:find("bullets", 1, true)
        or shortType:find("shotgunshell", 1, true) == 1 then return "ammunition", true end
    -- Tools and building material before the weapon test: the engine counts
    -- both as hand weapons.
    if U().itemHasTag(item, "Hammer") or string.find(itemType, "saw", 1, true)
        or string.find(itemType, "screwdriver", 1, true) then return "tools", true end
    if itemType == "base.log" or string.find(itemType, "plank", 1, true)
        or string.find(itemType, "nails", 1, true)
        or string.find(itemType, "lumber", 1, true) then return "construction", true end
    if category == "weapon" then return "weapons", true end
    return "crafting", false
end

-- Expedition receipts use the same category decision as ordinary camp sorting.
function BaseWork.classifyItem(item)
    return classifyItem(item)
end

-- General and output storage are staging shelves: sorting empties them. A
-- specific shelf keeps an item unless it surely belongs somewhere else, so a
-- hammer in Tools, a shotgun shell in Ammunition or a pill in Medical stays.
local STAGING_CATEGORIES = { general = true, output = true }

local function sortCategory(item, category)
    if category == "food" or category == "fresh_food" then
        return SC.BaseLife.foodDepositCategory(item)
    end
    return category
end

local function belongsIn(item, category, wanted, certain)
    if STAGING_CATEGORIES[category] then return false end
    if not certain or wanted == category then return true end
    return (category == "tools" or category == "weapons") and isHandTool(item)
end

local function destinationHasRoom(container, actor, item)
    if SC.WorkTransport and type(SC.WorkTransport.hasRoom) == "function" then
        local ok, room, reason = pcall(SC.WorkTransport.hasRoom, container, actor, item)
        if ok then return room == true, reason end
    end
    if type(U().containerHasRoom) == "function" then
        return U().containerHasRoom(container, actor, item)
    end
    local room, roomOk = U().call(container, "hasRoomFor", actor, item)
    if roomOk and room == true then return true end
    return false, "capacity_unavailable"
end

-- Every registered destination that can actually take this exact item now.
-- A full store is not a destination; choosing one would strand the cargo.
local function storageDestinations(category, item, actor, sourceId, itemType)
    local rows = {}
    local marked, unknown, hasMatchingStorage = false, false, false
    if category == "construction" and SC.LogYard and (itemType or U().itemType(item)) == "Base.Log" then
        local yard = SC.LogYard.select and SC.LogYard.select(actor)
        if yard then rows[#rows + 1] = { destination = yard, container = yard.square }
        elseif SC.LogYard.hasZone and SC.LogYard.hasZone() then unknown, hasMatchingStorage = true, true end
    end
    for _, destination in ipairs(SC.BaseLife.depositStorageRows(category)) do
        if destination.id ~= sourceId then
            marked = true
            local container = SC.BaseLife.resolveContainer(destination)
            local room, reason
            if container then
                hasMatchingStorage = true
                room, reason = destinationHasRoom(container, actor, item)
            end
            if room then
                rows[#rows + 1] = { destination = destination, container = container }
            elseif reason ~= "destination_full" then
                unknown = true
            end
        end
    end
    return rows, unknown and "floor_storage_unavailable"
        or marked and "floor_storage_full" or "floor_storage_missing", hasMatchingStorage
end

local function destinationsFor(job, item, actor, sourceId)
    local category = type(job.target) == "table" and job.target.destinationCategory
        or classifyItem(item)
    return (storageDestinations(sortCategory(item, category), item, actor, sourceId))
end

-- Floor intake follows the ordinary camp sorter's exact category and capacity
-- rules. It never falls back to General when a dedicated marker is absent.
function BaseWork.floorDestinations(actor, item)
    -- A floor intake has no shelf on which to preserve undeliverable stock.
    local category = SC.BaseLife.isValuableItem(item)
        and "valuables" or classifyItem(item)
    if category == "food" or category == "fresh_food" then
        category = SC.BaseLife.foodDepositCategory(item)
    end
    local rows, reason = storageDestinations(category, item, actor)
    if #rows > 0 then return rows, category end
    return rows, category, reason
end

function BaseWork.destinationForCarItem(actor, item)
    local category = classifyItem(item)
    if category == "food" or category == "fresh_food" then
        category = SC.BaseLife.foodDepositCategory(item)
    end
    local kinds = category == "valuables" and #SC.BaseLife.depositStorageRows("valuables")>0 and { category }
        or { category, "general", "output" }
    for _, kind in ipairs(kinds) do
        if kind ~= "memorial" then
            for _, storage in ipairs(SC.BaseLife.depositStorageRows(kind)) do
                local container = SC.BaseLife.resolveContainer(storage)
                if container and destinationHasRoom(container, actor, item) then
                    return storage, container
                end
            end
        end
    end
    return nil, nil, "car_unload_storage_full_or_missing"
end

local function findTransfer(job, actor)
    local sourceCategory = (type(job.target) == "table" and job.target.sourceCategory)
        or "general"
    local requestedCategory = type(job.target) == "table" and job.target.destinationCategory
    local entry = jobEntry(job)
    local sorting = entry and entry.stockBatch and not SC.CampJobs.isSingleItemTransfer(job)
    if sorting then sourceCategory = nil end
    local scan = transferScans[job]
    if not scan or scan.actor ~= actor or scan.sourceCategory ~= sourceCategory then
        scan = { actor = actor, sourceCategory = sourceCategory, index = 1,
            nodes = {}, lastProgressAt = now() }
        transferScans[job] = scan
    end
    -- Registration lists are small. Preserve each surviving source's work,
    -- including the next source, rather than restarting the whole sweep.
    local nextNode = scan.nodes[scan.index]
    local previous, nodes = {}, {}
    for _, node in ipairs(scan.nodes) do previous[node.source.id or node.source] = node end
    local rows = SC.BaseLife.storageRows(sourceCategory, true)
    scan.remaining = 0
    for _, source in ipairs(rows) do
        local key = source.id or source
        local node = previous[key]
        if not node then
            node = { source = source, category = source.category,
                withdrawals = source.withdrawals, quantum = 8 }
            if scan.started then scan.changed, scan.lastChange = true, "source_added" end
        elseif node.source ~= source or node.category ~= source.category
            or node.withdrawals ~= source.withdrawals then
            -- An altered registration must be rechecked in the next sweep;
            -- it cannot keep restarting this sweep in front of other sources.
            node.done, scan.changed, scan.lastChange = true, true, "registration_changed"
        end
        node.source = source
        previous[key] = nil
        nodes[#nodes + 1] = node
        if not node.done then scan.remaining = scan.remaining + 1 end
    end
    for _ in pairs(previous) do scan.changed, scan.lastChange = true, "source_removed" break end
    scan.nodes, scan.started, scan.index = nodes, true, 1
    for index, node in ipairs(nodes) do if node == nextNode then scan.index = index break end end
    local inspected, opened = 0, 0
    local performance = SC.Performance
    local started = performance and performance.preciseNowMs and performance.preciseNowMs()
    local function done(...)
        if started and performance.record then
            performance.record("base.sort-select", nil, performance.preciseNowMs()-started)
            if performance.count then
                performance.count("sort.scan.items", inspected)
                performance.count("sort.scan.containers", opened)
            end
        end
        return ...
    end
    local function exhausted()
        -- The runtime already admitted this worker's fair turn. Decision
        -- evaluation may have spent the frame allowance before we get here;
        -- rejecting the first source in that case starves the retained scan.
        -- Admit one small window (or one unavailable/empty source), then yield
        -- to the same local deadline, item and container limits as usual.
        return inspected >= 64 or opened >= 2
            or opened > 0 and (started and performance.preciseNowMs()-started >= 0.75
                or performance and performance.remainingBudgetMs and performance.remainingBudgetMs() == 0)
    end
    local function pending()
        if now() - scan.lastProgressAt >= 30000 then
            local state, node = stateFor(actor), scan.nodes[scan.index]
            if now() >= (state.nextSortWarningAt or 0) then
                state.nextSortWarningAt = now() + 60000
                print("[LivingFellows/haul-scan] actor=" .. tostring(actorId(actor))
                    .. " job=" .. tostring(job.id) .. " source=" .. tostring(node and node.source.id)
                    .. " offset=" .. tostring(node and node.offset) .. " remaining="
                    .. tostring(node and node.remaining) .. " changed=" .. tostring(scan.changed == true)
                    .. " invalidation=" .. tostring(scan.lastChange or "none"))
            end
        end
        return done(nil, nil, nil, nil, nil, "haul_scan_pending")
    end
    while scan.remaining > 0 do
        if exhausted() then return pending() end
        local node = scan.nodes[scan.index]
        if node.done then
            scan.index = scan.index % #scan.nodes + 1
        else
            local source = node.source
            local container = SC.BaseLife.withdrawable(source) and SC.BaseLife.resolveContainer(source) or nil
            opened = opened + 1
            if node.container and node.container ~= container then
                node.done, scan.changed, scan.lastChange = true, true, "container_changed"
            elseif container then
                local items, scanStart, size = storageItemSlice(container,
                    math.min(node.quantum, node.remaining or 64, 64-inspected), node.offset)
                size = size or 0
                if node.size ~= nil and node.size ~= size then scan.changed, scan.lastChange = true, "item_count_changed" end
                node.container, node.size = container, size
                node.remaining = node.remaining or size
                local consumed = 0
                for _, item in ipairs(items) do
                    -- Retain the exact source cursor across slices. Other workers'
                    -- rotating scans cannot turn this partial pass into "empty".
                    if inspected >= 64 or inspected > 0 and started and performance.preciseNowMs()-started >= 0.75 then
                        node.offset = (scanStart+consumed) % math.max(1,size)
                        node.remaining, node.quantum = math.max(0,node.remaining-consumed), node.quantum-consumed
                        if consumed > 0 then scan.lastProgressAt = now() end
                        return pending()
                    end
                    inspected, consumed = inspected+1, consumed+1
                    local itemType = U().itemType(item)
                    if not BaseWork.choreReserved(item)
                        and not (SC.PersonalItems and SC.PersonalItems.isProtected
                        and SC.PersonalItems.isProtected(item, actor, sorting and "authored_note_sort" or "base_haul")) then
                        local wanted, certain
                        if sorting and not STAGING_CATEGORIES[source.category] then
                            wanted, certain = classifyItem(item)
                            wanted = sortCategory(item, wanted)
                        end
                        if not sorting or not belongsIn(item, source.category, wanted, certain) then
                            local category = requestedCategory and sortCategory(item, requestedCategory)
                                or wanted or sortCategory(item, classifyItem(item))
                            -- The same probe also records whether a shelf or yard was
                            -- present. A failed fit needs no second classification or lookup.
                            local rows, _, matched = storageDestinations(category, item, actor, source.id, itemType)
                            for index = #rows, 1, -1 do
                                if rows[index].container == container then table.remove(rows, index) end
                            end
                            if (#rows > 0 or matched) and sourceItemAvailable(source, itemType) then
                                if #rows > 0 then
                                    -- Leave the audit's selected window ready for execution.
                                    storageItemCursors[container] = scanStart
                                    transferScans[job] = nil
                                    return done(source, container, rows[1].destination, rows[1].container, item)
                                end
                                scan.matchingStoreFull = true
                            end
                        end
                    end
                end
                node.offset = (scanStart+#items) % math.max(1,size)
                node.remaining, node.quantum = math.max(0,node.remaining-#items), node.quantum-#items
                node.done = node.remaining == 0 or size == 0
                if #items > 0 then scan.lastProgressAt = now() end
            else
                node.done = true
            end
            if node.done then
                scan.remaining = scan.remaining - 1
                scan.lastProgressAt = now()
            end
            if node.done or node.quantum <= 0 then
                node.quantum = 8
                scan.index = scan.index % #scan.nodes + 1
            end
        end
    end
    transferScans[job] = nil
    return done(nil, nil, nil, nil, nil, scan.matchingStoreFull and "haul_destinations_full"
        or scan.changed and "haul_scan_changed" or "no_sortable_supply")
end

-- The stack controller reuses the same selector and exact-item policy as
-- single supply trips. Its extra members share a pose, never admission checks.
function BaseWork.sortTransfer(job,actor) return findTransfer(job,actor) end
function BaseWork.sortSourceItems(container) return storageItemSlice(container) end
function BaseWork.sortDestinations(job,actor,item,source)
    local result={}
    local sourceContainer=source and SC.BaseLife.resolveContainer(source)
    for _,row in ipairs(destinationsFor(job,item,actor,source and source.id)) do
        if row.container~=sourceContainer then result[#result+1]=row end
    end
    return result
end
function BaseWork.withdrawStackItem(actor,storage,container,item)
    local allowed,why=withdrawalAllowed(storage,container,item)
    if not allowed then return false,why end
    local object=SC.BaseLife.resolveObject(storage)
    if not object or U().directInteractionAccess(actor,object)~=true then return false,"base_storage_out_of_reach" end
    return SC.WorkTransport.transferVerified(container,U().inventory(actor),item,actor)
end
function BaseWork.depositStackItem(actor,storage,container,item)
    local allowed,why=SC.BaseLife.storageAcceptsDeposit(storage,container)
    if not allowed then return false,why end
    local object=SC.BaseLife.resolveObject(storage)
    if not object or U().directInteractionAccess(actor,object)~=true then return false,"base_storage_out_of_reach" end
    return SC.WorkTransport.transferVerified(U().inventory(actor),container,item,actor)
end

local function cargoContainer(actor, cargo)
    local root = U().inventory(actor)
    if U().inventoryContains(root, cargo.item) then return root, "owned" end
    if SC.PersonalItems and type(SC.PersonalItems.ownedBy) == "function" then
        local owned = SC.PersonalItems.ownedBy(cargo.item, actor)
        if owned == true then
            local container = select(1, U().call(cargo.item, "getContainer"))
            if container and U().inventoryContains(container, cargo.item) then
                return container, "owned"
            end
            return nil, "unknown"
        end
        if owned == nil then return nil, "unknown" end
    end
    return nil, "absent"
end

-- Shelf hauling keeps its exact receipt in the worker's runtime state. Other
-- inventory decisions must leave that item available until delivery or return.
function BaseWork.cargoReserved(actor, item)
    local state = actor and states[actor]
    local batch = SC.SortBatch
    if batch and type(batch.protected) == "function" then
        if batch.protected(item, actor) then return true end
    elseif SC.CustodyWorkChecks and SC.CustodyWorkChecks.sortBatch(item) then
        return true
    end
    return item ~= nil and state ~= nil and type(state.cargo) == "table"
        and state.cargo.item == item
end

-- Put carried cargo back where it came from, so a blocked job never leaves a
-- worker quietly holding base stock.
local function returnCargo(actor, cargo)
    if cargo and cargo.batch then
        local batch = SC.CampJobs.sortBatchOwner("returnCargo")
        if not batch then return false, "base_work_cancel_unavailable" end
        return batch.returnCargo(actor, cargo)
    end
    if type(cargo) ~= "table" or cargo.item == nil then return true end
    local sourceInventory, ownership = cargoContainer(actor, cargo)
    if ownership == "absent" then return true end
    if ownership ~= "owned" then return false, "haul_cargo_owner_unknown" end
    -- A marker removed while the worker was hauling must not cause a silent
    -- transfer into an old container pointer that the player reclaimed.
    local source = cargo.source
    if type(source) ~= "table" or SC.BaseLife.storage(source.id) ~= source then
        return false, "haul_source_marker_missing"
    end
    -- The marker resolves through its persistent object id, so whatever it
    -- resolves to now is still that storage. A chunk reload rebuilds the
    -- object's ItemContainer; comparing against the pointer captured at
    -- withdrawal refused that return for the rest of the session, and with it
    -- every BaseWork.cancel (leaving duty, dismissal, the night pause). Only an
    -- unloaded or containerless marker has to wait.
    local container = SC.BaseLife.resolveContainer(source)
    if container == nil then
        return false, "haul_source_storage_changed"
    end
    if not destinationHasRoom(container, actor, cargo.item) then
        return false, "destination_full"
    end
    local moved, reason
    if SC.WorkTransport and type(SC.WorkTransport.transferVerified) == "function" then
        moved, reason = SC.WorkTransport.transferVerified(
            sourceInventory, container, cargo.item, actor)
    else
        moved, reason = U().transferItemVerified(sourceInventory, container, cargo.item)
    end
    return moved == true, moved and "haul_cargo_returned"
        or reason or "haul_cargo_return_failed"
end

-- A marked source cannot be removed while a sorter holds its exact item.
-- Destination markers remain editable; the worker can choose another one or
-- return cargo to its still-registered source.
function BaseWork.storageInUse(storageId)
    local batch = SC.CampJobs.sortBatchOwner("storageInUse")
    if batch then
        local used, why = batch.storageInUse(storageId)
        if used then return true, why end
    else
        local base = SC.BaseLife.active()
        for index, job in ipairs(base and base.jobs or {}) do
            if index > 256 then break end
            local saved = SC.CampJobs.stockBatchReceipt(job)
            if saved and saved.sourceId == storageId and type(saved.ids) == "table" and #saved.ids > 0 then
                return true, "sort_cargo_uses_storage"
            end
        end
    end
    for actor, state in pairs(states) do
        local cargo = state.cargo
        if type(cargo) == "table" and cargo.sourceId == storageId
            and cargo.item ~= nil
            and not (cargo.batch and BaseWork.workerUnregistered(cargo.batch.owner)) then
            local _, ownership = cargoContainer(actor, cargo)
            if ownership ~= "absent" then return true, "sort_cargo_uses_storage" end
        end
    end
    return false
end

local function settleCargo(actor, state)
    if type(state.cargo) ~= "table" then return true end
    local called, returned, reason = pcall(returnCargo, actor, state.cargo)
    if not called or returned ~= true then
        return false, called and reason or "haul_cargo_return_failed"
    end
    state.cargo, state.transfer = nil, nil
    return true
end

function BaseWork.updateTransferJob(actor, state, job)
    local entry = jobEntry(job)
    local singleItem = SC.CampJobs.isSingleItemTransfer(job)
    local batch = SC.CampJobs.sortBatchOwner()
    local savedBatch = SC.CampJobs.stockBatchReceipt(job)
    local carriedBatch = state.cargo and state.cargo.batch
    if (savedBatch or carriedBatch) and not batch then return true, "base_work_cancel_unavailable" end
    if singleItem and state.cargo and state.cargo.jobId ~= job.id then
        -- A targeted transfer cannot take custody of stock from an older job.
        local settled, reason = settleCargo(actor, state)
        return settled, settled and "haul_cargo_returned" or reason, not settled
    end
    if batch and (carriedBatch or entry and entry.stockBatch and not state.cargo
        and (savedBatch or not singleItem and not state.transfer)) then
        return batch.update(actor, state, job)
    end
    -- Cargo from an earlier attempt is still owned by this worker: deliver
    -- that before withdrawing anything else.
    if state.transfer == nil and type(state.cargo) == "table" then
        local cargo = state.cargo
        local sourceInventory, ownership = cargoContainer(actor, cargo)
        if ownership == "unknown" then return false, "haul_cargo_owner_unknown", true end
        if ownership == "owned" and sourceInventory ~= U().inventory(actor) then
            local returned, reason = returnCargo(actor, cargo)
            if returned then state.cargo = nil end
            return false, returned and "haul_cargo_returned" or reason, true
        end
        if ownership == "owned" then
            local rows = destinationsFor(job, cargo.item, actor, cargo.sourceId)
            if #rows > 0 then
                state.transfer = {
                    source = cargo.source, sourceContainer = cargo.sourceContainer,
                    destination = rows[1].destination, destinationContainer = rows[1].container,
                    item = cargo.item, phase = "deposit",
                }
            else
                local returned, reason = returnCargo(actor, cargo)
                if returned then state.cargo = nil end
                return false, returned and "haul_destinations_full"
                    or reason or "haul_cargo_return_failed", true
            end
        else
            state.cargo = nil
        end
    end
    if state.transfer == nil then
        local source, sourceContainer, destination, destinationContainer, item,
            selectionReason = findTransfer(job, actor)
        if selectionReason == "haul_scan_pending" then return true, selectionReason end
        if not source then return false, selectionReason, true end
        state.transfer = {
            source = source, sourceContainer = sourceContainer, destination = destination,
            destinationContainer = destinationContainer, item = item, phase = "take",
        }
    end
    local transfer = state.transfer
    if transfer.phase == "take" then
        if not U().inventoryContains(U().inventory(actor), transfer.item) then
            local ok, reason = transferFromStorage(actor, state, transfer.source,
                transfer.sourceContainer, transfer.item)
            if not ok then
                if reason == "base_supply_reserved"
                    or reason == "base_storage_withdrawals_disabled"
                    or reason == "base_storage_changed"
                    or reason == "base_supply_moved" then
                    state.transfer = nil
                    return false, reason, true
                end
                return false, reason
            end
            if reason ~= "base_supply_taken" then return true, reason end
        end
        transfer.phase = "deposit"
        -- An exact receipt for what this worker now carries, kept until the
        -- item is delivered or verifiably returned.
        state.cargo = {
            item = transfer.item, source = transfer.source,
            sourceContainer = transfer.sourceContainer,
            sourceId = type(transfer.source) == "table" and transfer.source.id or nil,
            jobId = job.id,
        }
    end
    if not U().inventoryContains(U().inventory(actor), transfer.item) then
        local _, ownership = cargoContainer(actor, state.cargo)
        if ownership == "owned" then
            -- Another inventory action put the exact cargo into a carried bag.
            -- Return it through its verified owner instead of reporting it lost.
            local returned, reason = returnCargo(actor, state.cargo)
            if returned then state.cargo, state.transfer = nil, nil end
            return false, returned and "haul_cargo_returned" or reason, true
        end
        if ownership == "unknown" then return false, "haul_cargo_owner_unknown", true end
        state.cargo, state.transfer = nil, nil
        return false, "hauled_item_missing", true
    end
    -- Sorting uses the same approach, visible interaction, capacity check,
    -- marker revalidation and verified transfer as other camp deposits.
    local moved, moveReason = transferToStorage(actor, state, transfer.destination,
        transfer.destinationContainer, transfer.item, true)
    if moved and moveReason ~= "base_supply_returned" then return true, moveReason end
    if not moved then
        -- A refused deposit is not the end of the cargo. Try another store
        -- that has room, and only then put the item back where it came from.
        local rows = destinationsFor(job, transfer.item, actor,
            type(transfer.source) == "table" and transfer.source.id or nil)
        for _, row in ipairs(rows) do
            if row.container ~= transfer.destinationContainer then
                transfer.destination, transfer.destinationContainer = row.destination, row.container
                return true, "haul_destination_changed"
            end
        end
        local returned, returnReason = returnCargo(actor, state.cargo)
        if returned then
            state.cargo, state.transfer = nil, nil
            return false, moveReason == "destination_full"
                and "haul_destinations_full" or "haul_cargo_returned", true
        end
        -- The return failure now owns the recovery decision. For example, a
        -- destination marker may be disabled while the source fills too; the
        -- source's capacity blocker must keep this exact cargo retryable.
        return false, returnReason or moveReason or "base_deposit_failed", true
    end
    state.cargo = nil
    SC.BaseLife.completeJob(job.id, actorId(actor), "hauled")
    state.transfer, state.phase = nil, "idle"
    if SC.NativeActions and type(SC.NativeActions.noteResult) == "function" then
        SC.NativeActions.noteResult(actor, "base_transfer", "hauled")
    end
    return true, "base_transfer_complete"
end

function BaseWork.updateBarricadeJob(actor, _, job)
    local alreadyFull = BaseWork.reconcileBarricadeJob(job, actorId(actor))
    if alreadyFull == true then return true, "barricade_already_full" end
    if type(job.target) ~= "table" then return false, "barricade_target_gone", true end
    local object, targetReason = barricadeTargetObject(job)
    if not object then return false, targetReason, true end
    if not SC.Commands or type(SC.Commands.issue) ~= "function" then
        return false, "commands_unavailable", true
    end
    local ok, reason = SC.Commands.issue(actorId(actor), "barricade", {
        object = object, baseJobId = job.id,
        barricadeSide = job.target.barricadeSide,
    })
    return ok == true, reason, ok ~= true
end

function BaseWork.updateChoreJob(actor, state, job, player, runtime)
    local entry = jobEntry(job)
    if entry and entry.update and entry.update.kind == "medical" then
        if SC.CampJobs.isMedicalVisit(job) then
            if SC.CampJobs.waitsForOwner(job, "update", true) then
                return true, "base_work_cancel_unavailable", false
            end
            local handled, why, terminal, complete = SC.MedicalVisits.update(actor, state, job, runtime)
            if complete then
                SC.BaseLife.completeJob(job.id, actorId(actor), why)
                state.jobId = nil
            end
            return handled, why, terminal
        end
        local ok, reason = false, "medical_unavailable"
        if SC.Medical and type(SC.Medical.replaceDirtyBandage) == "function" then
            ok, reason = SC.Medical.replaceDirtyBandage(actor)
        end
        if ok and (reason == "bandaged" or reason == "stitches_removed" or reason == "splint_removed") then
            SC.BaseLife.completeJob(job.id, actorId(actor), reason)
        elseif not ok and reason == "no_treatable_wound" then
            -- Another care path may have changed the dressing since this job
            -- was queued. The work is resolved; retrying cannot improve it.
            SC.BaseLife.completeJob(job.id, actorId(actor), "already_treated")
            return true, "already_treated", false
        end
        local activeTreatment = SC.Medical and type(SC.Medical.peek) == "function"
            and SC.Medical.peek(actor) or nil
        local terminalFailure = ok ~= true and activeTreatment == nil
        return ok == true, reason or "medical_unavailable", terminalFailure
    end
    if state.choreKind ~= job.type then
        state.choreKind, state.choreStartedAt = job.type, now()
    end
    local before = SC.Commands and SC.Commands.export(actor) or nil
    local prior = before and before.lastDowntime
    local desired = SC.CampJobs.canonicalType(job.type)
    local handled, reason = false, "downtime_unavailable"
    if SC.Downtime and type(SC.Downtime.update) == "function" then
        handled, reason = SC.Downtime.update(actor, player, runtime, desired)
    end
    local after = SC.Commands and SC.Commands.export(actor) or nil
    local completed = after and after.lastDowntime
    local priorKind = type(prior) == "table" and prior.kind or prior
    local completedKind = type(completed) == "table" and completed.kind or completed
    local priorAt = type(prior) == "table" and prior.completedAt or nil
    local completedAt = type(completed) == "table" and completed.completedAt or nil
    if handled and completed ~= nil
        and (completedKind ~= priorKind or completedAt ~= priorAt) then
        SC.BaseLife.completeJob(job.id, actorId(actor), job.type)
        state.choreKind, state.choreStartedAt = nil, nil
    end
    local exhausted = handled ~= true and reason == "stable_idle"
        and now() - (state.choreStartedAt or now())
            > (U().config("downtimeSafeMs")) + 3000
    return handled == true, reason or "downtime_unavailable", exhausted
end

function BaseWork.updateCleaningJob(actor, state, job, player, runtime)
    local function abort(reason)
        local prep = job.target.cleanPreparation
        if not state.cleanFailureReason and prep and prep.stage == "water"
            and prep.waterSource and not prep.nativePending
            and (reason == "cleaning_water_unreachable" or reason == "cleaning_water_source_changed") then
            local rejected = job.target.cleanRejectedWater or {}
            if #rejected < 8 then
                rejected[#rejected + 1] = prep.waterSource
                job.target.cleanRejectedWater, state.cleanReplan = rejected, true
            end
        end
        state.cleanFailureReason = reason or "cleaning_unavailable"
        local returned, why = returnCleaningLoans(actor, state, job)
        if returned == true then
            local failure = state.cleanFailureReason
            state.cleanFailureReason = nil
            if state.cleanReplan then
                state.cleanReplan = nil
                return true, "cleaning_finding_supplies"
            end
            return false, failure, true
        end
        if returned == nil then return true, why or "cleaning_return_pending" end
        return false, why or state.cleanFailureReason, true
    end
    if state.cleanFailureReason then return abort(state.cleanFailureReason) end
    local target = type(job.target) == "table" and U().gridSquare(
        job.target.x, job.target.y, job.target.z) or nil
    local stained = target and select(1, U().call(target, "haveStains")) == true
    local nativeActive = SC.NativeActions
        and type(SC.NativeActions.isWorkActive) == "function"
        and SC.NativeActions.isWorkActive(actor) == true
    local quiet = SC.Downtime and SC.Downtime.peek and SC.Downtime.peek(actor) or nil
    if not stained and not nativeActive then
        if quiet and quiet.active and quiet.active.kind == "clean_base" then
            -- Native completion removes the stain before Downtime has settled
            -- its action owner and restored the worker's hands. Finish that
            -- transaction before returning tools or admitting the next tile.
            local finished, why = SC.Downtime.update(actor, player, runtime, "clean_base", target)
            local remaining = SC.Downtime.peek(actor)
            if remaining and remaining.active and remaining.active.kind == "clean_base" then
                return true, why or "cleaning_finishing"
            end
            if finished ~= true then return abort(why or "cleaning_finish_unverified") end
        end
        local returned, returnReason = returnCleaningLoans(actor, state, job)
        if returned ~= true then
            return returned == nil, returnReason or "cleaning_return_pending",
                returned == false
        end
        if not target then return abort("cleaning_target_unavailable") end
        SC.BaseLife.completeJob(job.id, actorId(actor),
            state.cleanStartedAt and "cleaned" or "already_clean")
        state.cleanStartedAt = nil
        return true, "cleaned", false, true
    end
    if not target then return abort("cleaning_target_unavailable") end
    if not SC.Downtime or type(SC.Downtime.update) ~= "function" then
        return abort("cleaning_unavailable")
    end
    if not (quiet and quiet.active and quiet.active.kind == "clean_base") then
        local prepared, prepReason, terminal = prepareCleaningMixture(actor, state, job)
        if not prepared then
            if terminal then return abort(prepReason) end
            return true, prepReason or "cleaning_preparing_mixture"
        end
        for _, kind in ipairs({ "tool", "liquid" }) do
            local staged, stageReason, terminal =
                stageCleaningItem(actor, state, job, kind)
            if not staged then
                if terminal == true then return abort(stageReason) end
                return staged == nil, stageReason or "cleaning_supply_pending",
                    false
            end
            if stageReason ~= "cleaning_supply_carried"
                and stageReason ~= "cleaning_personal_supply" then
                return true, stageReason
            end
        end
        local eligible, reason = SC.Downtime.canCleanAt(actor, target)
        if not eligible then return abort(reason or "cleaning_unavailable") end
    end
    state.cleanStartedAt = state.cleanStartedAt or now()
    local handled, reason = SC.Downtime.update(actor, player, runtime,
        "clean_base", target)
    stained = select(1, U().call(target, "haveStains")) == true
    if not stained and (not SC.NativeActions
        or type(SC.NativeActions.isWorkActive) ~= "function"
        or SC.NativeActions.isWorkActive(actor) ~= true) then
        -- Let the next pulse return the exact borrowed objects before the
        -- job disappears from the save and its markers become stale.
        return true, "cleaning_returning_supplies"
    end
    local timedOut = now() - state.cleanStartedAt > 90000
        and not (quiet and quiet.active and quiet.active.kind == "clean_base")
    if timedOut then return abort(reason or "cleaning_timeout") end
    -- The cleaning controller deliberately waits for a quiet, settled pose.
    -- Starting a delivery in that window moves the cleaner, resets the wait
    -- and leaves the next cleaning pulse to cancel the same delivery again.
    return handled == true or reason == "settling" or reason == "cooldown",
        reason or "cleaning_waiting", false
end

-- The square a companion was told to guard inside the base. Base duty from
-- the menu anchors on the base core, which is no post of its own.
local function guardPost(actor)
    local commands = SC.Commands and type(SC.Commands.peek) == "function"
        and SC.Commands.peek(actor) or nil
    local anchor = type(commands) == "table" and commands.order == "base_duty"
        and commands.anchor or nil
    local base = SC.BaseLife.active()
    if type(anchor) ~= "table" or tonumber(anchor.x) == nil or tonumber(anchor.y) == nil
        or not base then
        return nil
    end
    local core = type(base.core) == "table" and base.core or {}
    if math.floor(anchor.x) == math.floor(tonumber(core.x) or -1)
        and math.floor(anchor.y) == math.floor(tonumber(core.y) or -1)
        and math.floor(anchor.z or 0) == math.floor(tonumber(core.z) or 0) then
        return nil
    end
    if SC.BaseLife.isInside(anchor) ~= true then return nil end
    return { x = math.floor(anchor.x), y = math.floor(anchor.y), z = math.floor(anchor.z or 0) }
end

-- A job left for this resident by name (a bandage change, an assigned craft).
local function namedJobWaiting(actorId)
    local base = SC.BaseLife.active()
    for _, job in ipairs(base and base.jobs or {}) do
        if job.assignedId == actorId and (job.state == "pending"
            or (job.state == "blocked" and (tonumber(job.retryAt) or 0) <= now())) then
            return true
        end
    end
    return false
end

-- Decision checks this sparingly while a resident is on an ordinary seated
-- break. Keep the same duty/guard admission as the main work controller when
-- newly queued work can bring that resident back to its job.
function BaseWork.claimDuringAmbientPause(actor)
    if not SC.BaseLife or type(SC.BaseLife.resident) ~= "function"
        or type(SC.BaseLife.claimJob) ~= "function" then return nil end
    local id = actorId(actor)
    local resident = SC.BaseLife.resident(id)
    if not resident or resident.duty ~= true then return nil end
    local guarding = type(SC.BaseLife.guardStatus) == "function"
        and select(1, SC.BaseLife.guardStatus(id, now())) == true
        or type(SC.BaseLife.guardStatus) ~= "function" and resident.role == "guard"
    if guarding and resident.role == "guard" and not namedJobWaiting(id) then
        return nil
    end
    return SC.BaseLife.claimJob(id)
end

BaseWork._guardPostForTests = guardPost

local function clearGuardPatrol(actor, state, reason)
    state.guardPatrolTarget, state.guardPatrolKey = nil, nil
    local navigation = SC.Navigation
    local route = navigation and type(navigation.peek) == "function"
        and navigation.peek(actor) or nil
    -- A named job or quiet activity may already own a different route. Only
    -- release the patrol's own movement when its waypoint is retired.
    if route and route.goalAction == "base_guard_patrol"
        and type(navigation.cancel) == "function" then
        navigation.cancel(actor, reason or "guard_patrol_cancelled")
    end
end

local function guardPatrolKey(base, center)
    local x, y, z = U().position(center)
    local parts = { tostring(base), tostring(base and base.id),
        tostring(x), tostring(y), tostring(z) }
    -- A room-wide mark can change shape without moving its centre. The
    -- compact zone signature invalidates that old patrol as well.
    for _, zone in ipairs(base and base.zones or {}) do
        if zone.kind == "guard" or zone.kind == "rally" then
            parts[#parts + 1] = table.concat({ tostring(zone.id), zone.kind,
                tostring(zone.x1), tostring(zone.y1), tostring(zone.x2),
                tostring(zone.y2), tostring(zone.z) }, ":")
        end
    end
    return table.concat(parts, "|")
end

local function guardTargetClear(actor, target)
    return target and SC.BaseLife.isInside(target)
        and SC.Navigation and SC.Navigation.standingSquareClear
        and SC.Navigation.standingSquareClear(actor, target)
        and (not SC.BaseLife.outdoorNightRestricted()
            and not (SC.BaseWatch and SC.BaseWatch.isLeader(actor))
            or SC.BaseLife.isOutdoorSquare(target) == false)
end

local function guardRoutine(actor, state)
    local base = SC.BaseLife.active()
    local center = guardPost(actor)
        or SC.BaseLife.zoneCenter("guard") or SC.BaseLife.zoneCenter("rally")
    if not center or not base then
        clearGuardPatrol(actor, state, "guard_zone_missing")
        return false, "guard_zone_missing"
    end
    local key = guardPatrolKey(base, center)
    if state.guardPatrolKey ~= key then
        clearGuardPatrol(actor, state, "guard_area_changed")
        state.guardPatrolKey, state.nextRoutineAt, state.guardRetryAt = key, 0, nil
    end
    local point = state.guardPatrolTarget
    local target = point and U().gridSquare(point.x, point.y, point.z) or nil
    if point and not guardTargetClear(actor, target) then
        clearGuardPatrol(actor, state, "guard_spot_changed")
        state.guardPatrolKey, state.nextRoutineAt, state.guardRetryAt = key, 0, nil
        target = nil
    end
    if not target then
        local current = now()
        -- A failed route or an unloaded post backs off wherever the guard is.
        if current < (state.guardRetryAt or 0) then return false, "guard_holding" end
        -- The pause between waypoints is for a guard at its post. One pulled
        -- away by an alarm or a short job walks back first.
        if current < (state.nextRoutineAt or 0)
            and U().distance(actor, center) <= 3 then
            return false, "guard_holding"
        end
    end
    local offsets = { { 0, 0 }, { 2, 0 }, { 0, 2 }, { -2, 0 }, { 0, -2 } }
    if not target then
        for _ = 1, #offsets do
            state.patrolIndex = ((state.patrolIndex or 0) % #offsets) + 1
            local offset = offsets[state.patrolIndex]
            local candidate = U().gridSquare(center.x + offset[1],
                center.y + offset[2], center.z)
            if guardTargetClear(actor, candidate) then
                target = candidate
                local x, y, z = U().position(target)
                state.guardPatrolTarget = { x = x, y = y, z = z }
                break
            end
        end
    end
    if not target then
        state.guardRetryAt = now() + 5000
        return false, "guard_target_unloaded"
    end
    if not SC.Navigation or type(SC.Navigation.request) ~= "function" then
        return false, "navigation_unavailable"
    end
    local handled, reason = SC.Navigation.request(actor, target, "walk", workRoute({
        action = "base_guard_patrol", targetSquare = target,
    }))
    if handled and reason == "arrived" then
        clearGuardPatrol(actor, state, "guard_patrol_complete")
        state.guardPatrolKey, state.guardRetryAt = key, nil
        state.nextRoutineAt = now() + (U().config("baseGuardPatrolIntervalMs"))
    elseif handled ~= true then
        clearGuardPatrol(actor, state, "guard_patrol_failed")
        state.guardPatrolKey, state.guardRetryAt = key, now() + 5000
    end
    return handled, reason
end

BaseWork._guardRoutineForTests = guardRoutine

local NIGHT_SHELTER_SCAN_BUDGET = 128
local NIGHT_SHELTER_TARGET_LIMIT = 8

local function indoorCampShelter(square)
    return square and SC.BaseLife.isInside(square) == true
        and SC.BaseLife.isOutdoorSquare(square) == false
        and U().isSquareFree(square) == true
end

-- Large and multi-floor camps are surveyed over several updates. A failed
-- search never falls back to an outdoor rally/core square.
local function scanCampShelter(base, state, approaching)
    local scan = state.nightShelterScan
    if not scan or scan.baseId ~= base.id then
        local x, y
        if approaching then x, y = U().position(approaching) end
        scan = { baseId = base.id, zoneIndex = 1, approachX = x, approachY = y }
        state.nightShelterScan = scan
    end
    local targets, checked = {}, 0
    while checked < NIGHT_SHELTER_SCAN_BUDGET
        and #targets < NIGHT_SHELTER_TARGET_LIMIT do
        local zone = base.zones[scan.zoneIndex]
        if not zone then
            state.nightShelterScan = nil
            return targets, true
        end
        if zone.kind ~= "area" then
            scan.zoneIndex, scan.x, scan.y = scan.zoneIndex + 1, nil, nil
        else
            -- Start on the side nearest the apron when returning in daylight.
            local fromEast = scan.approachX and scan.approachX > (zone.x1 + zone.x2) / 2
            local fromSouth = scan.approachY and scan.approachY > (zone.y1 + zone.y2) / 2
            local firstX, lastX = fromEast and zone.x2 or zone.x1, fromEast and zone.x1 or zone.x2
            local firstY, lastY = fromSouth and zone.y2 or zone.y1, fromSouth and zone.y1 or zone.y2
            local x, y = scan.x or firstX, scan.y or firstY
            local square = U().gridSquare(x, y, zone.z)
            checked = checked + 1
            scan.x, scan.y = x + (fromEast and -1 or 1), y
            if x == lastX and y == lastY then
                scan.zoneIndex, scan.x, scan.y = scan.zoneIndex + 1, nil, nil
            elseif x == lastX then
                scan.x, scan.y = firstX, y + (fromSouth and -1 or 1)
            end
            if indoorCampShelter(square) then targets[#targets + 1] = square end
        end
    end
    return targets, false
end

function BaseWork.approachCampShelter(actor, state, leavingParking)
    local base = SC.BaseLife.active()
    if not base then return false, "base_missing" end
    if SC.BaseLife.isOutdoorSquare(actor) == false then
        return false, "already_inside_at_night"
    end
    if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return false, "navigation_unavailable"
    end
    local saved = state.nightShelterBaseId == base.id and state.nightShelterTargets or nil
    local cached = saved and (leavingParking and #saved > 0
        or now() < (state.nightShelterRefreshAt or 0)) and saved or nil
    local targets = {}
    if cached then
        for _, square in ipairs(cached) do
            if indoorCampShelter(square) then targets[#targets + 1] = square end
        end
    end
    if #targets == 0 and not (cached and #cached == 0) then
        local complete
        targets, complete = scanCampShelter(base, state, leavingParking and actor or nil)
        if #targets == 0 and not complete then
            return false, leavingParking and "camp_shelter_searching" or "night_shelter_searching"
        end
        state.nightShelterBaseId = base.id
        state.nightShelterTargets = targets
        state.nightShelterRefreshAt = now() + 10000
    end
    if #targets == 0 then
        if not leavingParking then return false, "night_shelter_unavailable" end
        local rally = U().loadedSquare(SC.BaseLife.zoneCenter("rally"))
        if not rally or not SC.BaseLife.isInside(rally)
            or SC.BaseLife.isInside(rally, "parking") or not U().isSquareFree(rally) then
            return false, "camp_shelter_unavailable"
        end
        if U().sameSquare(actor, rally) then return false, "camp_rally_reached" end
        targets[1] = rally
    end
    local intent = {
        action = "return_to_base",
        targetSquare = targets[1],
        requireSameSquare = leavingParking == true,
        nightShelter = not leavingParking,
    }
    if SC.BaseLife.withinWorkReach(actor) then intent = workRoute(intent, true) end
    local handled, reason = SC.Navigation.requestAny(actor, targets, "walk", intent)
    if leavingParking and handled ~= true then
        -- Resurvey after the route's alternatives fail. A slow search still
        -- owns its targets and must not be replaced on a fixed timer.
        state.nightShelterTargets = nil
    end
    return handled, reason
end

local function sleepBeforeNewJob(actor, player, runtime, job)
    local resting = SC.Downtime and type(SC.Downtime.peek) == "function"
        and SC.Downtime.peek(actor) or nil
    if resting and resting.active and resting.active.kind == "rest_bed"
        and type(SC.Downtime.update) == "function" then
        return SC.Downtime.update(actor, player, runtime, "rest_bed")
    end
    if job or not SC.Downtime or type(SC.Downtime.canPerform) ~= "function"
        or type(SC.Downtime.update) ~= "function"
        or U().characterStatValue(actor, "FATIGUE", 0)
            <= (U().config("sleepFatigueThreshold")) then
        return nil
    end
    local available, status = SC.Downtime.canPerform(actor, "rest_bed")
    if status == "bed_searching" then
        -- Moving on to another chore resets the scan's origin each tile and
        -- can keep a distant bed undiscovered forever. Let the bounded scan
        -- finish before claiming work; confirmed missing beds still fall back.
        U().stop(actor)
        return true, status
    end
    if available ~= true then return nil end
    local handled, reason = SC.Downtime.update(actor, player, runtime, "rest_bed")
    if handled == true or reason == "settling" or reason == "cooldown" then
        return handled == true, reason or "bed_sleep"
    end
    return nil
end

BaseWork._sleepBeforeNewJobForTests = sleepBeforeNewJob

local function foragePutAway(job)
    return job and jobUpdate(job) == "forage" and job.target.store == true
end

local function runWorkerPlanner(ctx, planner)
    local callback, owner = SC.CampJobs.resolveMethod(planner.owner, planner.method, true)
    if not owner and type(planner.method) ~= "function" and not planner.earlierAdmission then return end
    if (planner.methodCheck == "function" and type(callback) ~= "function")
        or (planner.methodCheck == "present" and not callback) then return end
    if planner.noRestriction and SC.BaseLife.restriction(ctx.id) ~= nil then return end
    if planner.notWatchLeader and SC.BaseWatch and SC.BaseWatch.isLeader(ctx.actor) then return end
    if planner.notOutdoorNight and SC.BaseLife.outdoorNightRestricted() then return end
    -- Re-resolve after the gates, as they can change camp duty or replace an owner.
    callback = SC.CampJobs.resolveMethod(planner.owner, planner.method, true)
    if planner.actorOnly then return true, callback(ctx.actor) end
    return true, callback(ctx.actor, ctx.resident)
end

-- Delegated callbacks previously returned directly from update. Keep their
-- full result tuple in the borrowed context, including trailing nil values.
local function workerStageResult(ctx, ...)
    local count = select("#", ...)
    ctx.resultCount = count
    for index = 1, count do ctx[index] = select(index, ...) end
    return true
end

local function releaseWorkerContext(ctx, ...)
    local ownerState = states[ctx.actor]
    for index = 1, ctx.resultCount or 0 do ctx[index] = nil end
    ctx.resultCount = nil
    ctx.actor, ctx.player, ctx.runtime, ctx.id = nil, nil, nil, nil
    ctx.state, ctx.job, ctx.resident, ctx.base = nil, nil, nil, nil
    ctx.nightRestricted, ctx.canPlanForage, ctx.activeGuard = nil, nil, nil
    -- Retirement, cancellation and reset may remove the worker state.
    if ownerState then
        ctx.next = ownerState.workerStageContext
        ownerState.workerStageContext = ctx
    end
    return ...
end

local workerStages = {
    { name = "pendingOrder", run = function(ctx)
        local actor = ctx.actor
        if SC.Commands and type(SC.Commands.pendingBaseOrder) == "function"
            and SC.Commands.pendingBaseOrder(actor) then
            return true, true, "base_order_pending"
        end
    end },
    { name = "campDuty", run = function(ctx)
        local actor, state = ctx.actor, ctx.state
        local resident = SC.BaseLife and SC.BaseLife.resident(ctx.id) or nil
        ctx.resident = resident
        if not resident or resident.duty ~= true then
            clearGuardPatrol(actor, state, "not_on_base_duty")
            local downtime = SC.Downtime
            if downtime and downtime.parkingExitCamp and downtime.parkingExitCamp(actor) then
                return workerStageResult(ctx, downtime.update(actor, ctx.player, ctx.runtime))
            end
            return true, false, "not_on_base_duty"
        end
        if not SC.BaseLife.active() then
            clearGuardPatrol(actor, state, "base_missing")
            return true, false, "base_missing"
        end
    end },
    { name = "restOwner", run = function(ctx)
        local actor, state = ctx.actor, ctx.state
        -- A sleeper owns the bed through the whole rest, even after fatigue falls
        -- below the threshold or the base scheduler offers another job.
        local activeRest = SC.Downtime and type(SC.Downtime.peek) == "function"
            and SC.Downtime.peek(actor) or nil
        if activeRest and activeRest.active
            and activeRest.active.kind == "rest_bed"
            and type(SC.Downtime.update) == "function" then
            clearGuardPatrol(actor, state, "guard_resting")
            return workerStageResult(ctx, SC.Downtime.update(actor, ctx.player, ctx.runtime, "rest_bed"))
        end
    end },
    { name = "heldJob", run = function(ctx)
        reportBlockedTool(ctx.actor, ctx.player, ctx.state, ctx.runtime)
        local job = SC.BaseLife.jobFor(ctx.id)
        ctx.job = job
        if ctx.state.floorHandoffJobId and (not job or ctx.state.floorHandoffJobId ~= job.id) then
            ctx.state.floorHandoffJobId = nil
        end
        if SC.CampJobs.waitsForOwner(job, "update", true) then
            return true, true, "base_work_cancel_unavailable"
        end
    end },
    { name = "infectionRestriction", run = function(ctx)
        local actor, id, state, job = ctx.actor, ctx.id, ctx.state, ctx.job
        if SC.BaseLife.restriction(id) ~= nil then
            clearGuardPatrol(actor, state, "infection_restriction")
            if job and not SC.BaseLife.workPermitted(id, job) then
                local cancelled, reason = BaseWork.cancel(actor, "infection_restriction")
                if cancelled ~= true then return true, false, reason end
                if job.reservedBy == id then SC.BaseLife.releaseJob(job.id, id, "infection_restriction") end
                ctx.state, ctx.job = stateFor(actor), nil
            end
            if SC.BaseLife.restriction(id) ~= "watch" then return true, false, "infection_restriction" end
        end
    end },
    { name = "idleDrag", run = function(ctx)
        local actor, state, job = ctx.actor, ctx.state, ctx.job
        if job then clearGuardPatrol(actor, state, "guard_job_assigned") end
        -- A corpse in tow belongs to a production haul. Without that job in hand
        -- (blocked, released or finished), the body goes down before rest,
        -- downtime or another chore can walk off with it.
        if jobUpdate(job) ~= "production" and SC.Production
            and type(SC.Production.releaseDrag) == "function" then
            SC.Production.releaseDrag(actor, "base_job_without_haul")
        end
    end },
    { name = "baseWatch", run = function(ctx)
        local actor, id, job = ctx.actor, ctx.id, ctx.job
        if SC.BaseWatch and SC.BaseWatch.isLeader(actor) then
            if job and SC.BaseLife.outdoorJob(job) then
                local cancelled, reason = BaseWork.cancel(actor, "base_watch_indoor_duty")
                if cancelled ~= true then return true, false, reason end
                if job.reservedBy == id then
                    SC.BaseLife.releaseJob(job.id, id, "base_watch_indoor_duty")
                end
                ctx.state, ctx.job = stateFor(actor), nil
            end
            if SC.Fishing and SC.Fishing.active(actor) then
                SC.Fishing.cancel(actor, "base_watch_indoor_duty")
            end
            if SC.BaseLife.isOutdoorSquare(actor) == true then
                return workerStageResult(ctx, BaseWork.approachCampShelter(actor, ctx.state))
            end
        end
    end },
    { name = "farmerDoor", run = function(ctx)
        if not ctx.job and ctx.resident.role == "farmer" and SC.AnimalWork then
            -- Claim door safety before optional downtime and the night return-
            -- inside branch. Ordinary scoring and restrictions remain authoritative.
            ctx.job = select(1, SC.BaseLife.claimJob(ctx.id, SC.AnimalWork.doorJob))
        end
    end },
    { name = "ownedHeat", run = function(ctx)
        local campForFire = not ctx.job and SC.BaseLife.active()
        if campForFire and (campForFire.chefOwnedHeat
            or campForFire.chefOwnedOvens and #campForFire.chefOwnedOvens > 0)
            and SC.ChefWork and SC.ChefWork.ensureFireCleanup and SC.BaseLife.restriction(ctx.id) == nil then
            SC.ChefWork.ensureFireCleanup(ctx.actor, ctx.resident)
            if SC.CampJobs.hasHeatCleanup(campForFire) then
                ctx.job = select(1, SC.BaseLife.claimJob(ctx.id, SC.CampJobs.heatCleanup))
            end
        end
    end },
    { name = "forageAdmission", run = function(ctx)
        local resident, job, id = ctx.resident, ctx.job, ctx.id
        local nightRestricted = SC.BaseLife.outdoorNightRestricted()
        ctx.nightRestricted = nightRestricted
        ctx.canPlanForage = resident.role == "forager" and SC.BaseLife.foragerAvailable(id)
            and SC.ForagerWork and type(SC.ForagerWork.ensureAutomaticJob) == "function"
        if resident.role == "forager" and (not job or jobUpdate(job) == "forage") then
            local visit = job or SC.BaseLife.foragerJobFor(id)
            if visit and (not SC.BaseLife.jobAllowsWorkReach(visit)
                or nightRestricted and not foragePutAway(visit)) then
                local stopped, why = SC.BaseLife.cancelJob(visit.id)
                if not stopped then return true, true, why or "forager_cancel_pending" end
                ctx.job = nil
            end
        end
    end },
    { name = "outdoorNight", run = function(ctx)
        local actor, id, resident, job = ctx.actor, ctx.id, ctx.resident, ctx.job
        if ctx.nightRestricted then
            if SC.Fishing and SC.Fishing.active(actor) then
                SC.Fishing.cancel(actor, "outdoor_night")
            end
            -- Put away existing finds before shelter, even after a clock jump
            -- past 20:00. This branch cannot start a new field visit.
            if not job and ctx.canPlanForage then
                SC.ForagerWork.ensureAutomaticJob(actor, resident, true)
                job = select(1, SC.BaseLife.claimJob(id, foragePutAway))
                ctx.job = job
            end
            if job and jobUpdate(job) ~= "farm" and SC.BaseLife.outdoorJob(job) then
                local cancelled, cancelReason = BaseWork.cancel(actor, "outdoor_night")
                if cancelled ~= true then return true, false, cancelReason end
                if job.reservedBy == id then
                    SC.BaseLife.releaseJob(job.id, id, "outdoor_night")
                end
                ctx.state, ctx.job = stateFor(actor), nil
                job = nil
            end
            local tendingHeat = jobUpdate(job) == "cook" and SC.ChefWork
                and type(SC.ChefWork.mustTendHeat) == "function"
                and SC.ChefWork.mustTendHeat(actor, job) == true
            tendingHeat = tendingHeat or (SC.Preserve and SC.Preserve.mustTendHeat(actor, job))
            if jobUpdate(job) ~= "farm" and not tendingHeat and not foragePutAway(job)
                and SC.BaseLife.isOutdoorSquare(actor) == true then
                return workerStageResult(ctx, BaseWork.approachCampShelter(actor, ctx.state))
            end
        end
    end },
    { name = "fishingNets", run = function(ctx)
        local actor, runtime = ctx.actor, ctx.runtime
        local nets = SC.FishingNets
        if not ctx.job and ctx.resident.role ~= "angler" and nets and nets.needsRecovery(actor)
            and SC.BaseLife.restriction(ctx.id) == nil then
            local sleeping, sleepReason = sleepBeforeNewJob(actor, ctx.player, runtime, nil)
            if sleeping ~= nil then
                nets.cancel(actor, "angler_resting")
                return true, sleeping, sleepReason
            end
            local handled, reason = nets.update(actor, type(runtime) == "table" and runtime.snapshot or nil, false)
            if handled then return true, handled, reason end
        end
    end },
    { name = "fishing", run = function(ctx)
        local actor, player, runtime = ctx.actor, ctx.player, ctx.runtime
        if not ctx.job and SC.BaseLife.restriction(ctx.id) == nil and ctx.resident.role == "angler" and SC.Fishing
            and type(SC.Fishing.update) == "function"
            and not SC.BaseLife.outdoorNightRestricted() then
            -- Fishing never runs out the way a job queue can, so a tired angler
            -- sleeps first like any worker before new work. With outdoor night
            -- work allowed it otherwise never went to bed.
            local sleeping, sleepReason = sleepBeforeNewJob(actor, player, runtime, nil)
            if sleeping ~= nil then
                if SC.Fishing.active(actor) then SC.Fishing.cancel(actor, "angler_resting") end
                return true, sleeping, sleepReason
            end
            local handled, reason = SC.Fishing.update(actor, "camp", nil, player,
                type(runtime) == "table" and (runtime.snapshot
                    or (type(runtime.senses) == "table" and runtime.senses.current))
                    or nil)
            if handled or (reason ~= "fishing_zone_missing"
                and reason ~= "fishing_rod_missing"
                and reason ~= "fishing_bait_missing"
                and reason ~= "fishing_engine_cooldown"
                and reason ~= "no_fishing_water") then
                return true, handled, reason
            end
        elseif SC.Fishing and SC.Fishing.active(actor) then
            SC.Fishing.cancel(actor, "camp_fishing_paused")
        end
    end },
    { name = "outsideCamp", run = function(ctx)
        local actor, job = ctx.actor, ctx.job
        if not SC.BaseLife.isInside(actor) then
            -- Only jobs admitted by BaseLife may continue in the bounded reach
            -- band; other workers return to the rally point first.
            local reachable = type(SC.BaseLife.withinWorkReach) == "function"
                and SC.BaseLife.withinWorkReach(actor) == true
            if reachable and not job then
                job = select(1, SC.BaseLife.claimJob(ctx.id))
                ctx.job = job
            end
            local workingOutside = reachable and ((job
                and type(SC.BaseLife.jobAllowsWorkReach) == "function"
                and SC.BaseLife.jobAllowsWorkReach(job) == true)
                or (not job and ctx.resident.role == "angler"
                    and SC.BaseLife.zoneCenter("fishing") ~= nil))
            local storageAccess = reachable and job
                and type(SC.BaseLife.atStorageAccess) == "function"
                and SC.BaseLife.atStorageAccess(actor) == true
            if not workingOutside and not storageAccess then
                local target = SC.BaseLife.zoneCenter("rally") or SC.BaseLife.active().core
                local square = U().loadedSquare(target)
                if not square then return true, false, "base_unloaded" end
                if not SC.Navigation or type(SC.Navigation.request) ~= "function" then
                    return true, false, "navigation_unavailable"
                end
                local intent = {
                    action = "return_to_base", targetSquare = square,
                }
                if reachable then intent = workRoute(intent, true) end
                return workerStageResult(ctx, SC.Navigation.request(actor, square, "walk", intent))
            end
        end
    end },
    { name = "exhaustedWorker", run = function(ctx)
        local actor, state, job, id = ctx.actor, ctx.state, ctx.job, ctx.id
        -- Finish a job already in hand, then let a tired resident sleep before
        -- claiming another one. Otherwise the endless base queue always wins over
        -- Downtime and beds are only used when there is no work at all.
        -- Some jobs keep their lease indefinitely. An exhausted worker may pause
        -- one only after a real, reachable bed has been found; cancel settles any
        -- carried cargo and loans before the job is released for later pickup.
        if job and U().characterStatValue(actor, "FATIGUE", 0)
                >= (U().config("needsFatigueEmergency"))
            and (state.restSearchPending or now() >= (state.nextSleepProbeAt or 0))
            and SC.Downtime and type(SC.Downtime.canPerform) == "function" then
            state.nextSleepProbeAt = now() + 5000
            local available, bedReason = SC.Downtime.canPerform(actor, "rest_bed")
            state.restSearchPending = bedReason == "bed_searching" or nil
            if state.restSearchPending then
                -- Moving toward the next chore resets the bounded bed search's
                -- origin. Let it finish here, keeping the job and its exact loans.
                if not (SC.NativeActions and SC.NativeActions.isWorkActive(actor)) then
                    if SC.Navigation then SC.Navigation.cancel(actor, "exhausted_bed_search") end
                    U().stop(actor)
                end
                return true, true, "bed_searching"
            end
            if available == true then
                local cancelled = BaseWork.cancel(actor, "exhausted_sleep")
                if cancelled == true then
                    if job.reservedBy == id then
                        SC.BaseLife.releaseJob(job.id, id, "exhausted_sleep")
                    end
                    ctx.state, ctx.job = stateFor(actor), nil
                end
            end
        end
    end },
    { name = "sleepBeforeClaim", run = function(ctx)
        local sleeping, sleepReason = sleepBeforeNewJob(ctx.actor, ctx.player, ctx.runtime, ctx.job)
        if sleeping ~= nil then
            clearGuardPatrol(ctx.actor, ctx.state, "guard_resting")
            return true, sleeping, sleepReason
        end
    end },
    { name = "guardShift", run = function(ctx)
        local activeGuard
        if type(SC.BaseLife.guardStatus) == "function" then
            activeGuard = select(1, SC.BaseLife.guardStatus(ctx.id, now())) == true
        else
            activeGuard = ctx.resident.role == "guard"
        end
        ctx.activeGuard = activeGuard
        if not activeGuard then clearGuardPatrol(ctx.actor, ctx.state, "guard_shift_ended") end
    end },
    { name = "quietActivity", run = function(ctx)
        local actor, state, job = ctx.actor, ctx.state, ctx.job
        -- A watched camp leader gets an occasional social pause between jobs.
        -- Keep the visit in Downtime so its navigation, supervisor ownership and
        -- danger cancellation follow the same rules as every quiet activity.
        local visitState = SC.Downtime and type(SC.Downtime.peek) == "function"
            and SC.Downtime.peek(actor) or nil
        local activeQuiet = visitState and visitState.active
        local activeVisit = activeQuiet and activeQuiet.kind == "leader_check_in"
        if job and activeQuiet
            and not (jobUpdate(job) == "clean" and activeQuiet.kind == "clean_base")
            and type(SC.Downtime.cancel) == "function" then
            SC.Downtime.cancel(actor, "base_job_assigned")
        elseif not job and activeQuiet
            and SC.Downtime and type(SC.Downtime.update) == "function" then
            clearGuardPatrol(actor, state, "guard_quiet_activity")
            -- Once a quiet action owns the actor, let it finish before the next
            -- queue claim. A fresh base job used to strand an active lookout.
            return workerStageResult(ctx, SC.Downtime.update(actor, ctx.player, ctx.runtime,
                activeQuiet.kind == "leader_check_in" and "leader_check_in" or nil))
        end
        local base = SC.BaseLife.active()
        ctx.base = base
        if not job and not ctx.activeGuard and base and base.settings
            and base.settings.routines ~= false
            and SC.BaseWatch and SC.BaseWatch.isLeader(actor)
            and SC.Downtime and type(SC.Downtime.canPerform) == "function"
            and type(SC.Downtime.update) == "function"
            and (activeVisit or SC.Downtime.canPerform(actor, "leader_check_in") == true) then
            local handled, reason = SC.Downtime.update(actor, ctx.player, ctx.runtime,
                "leader_check_in")
            if handled or reason == "settling" or reason == "cooldown" then
                return true, true, reason or "leader_check_in"
            end
        end
    end },
    { name = "rolePlanners", run = function(ctx)
        if ctx.job then return end
        local planners = SC.CampJobs.rolePlanners()
        -- A follower reads its named planner's outcome from this pass, so a
        -- planner ranked between the two cannot change whether it runs.
        local outcomes = ctx.plannerOutcomes
        if not outcomes then
            outcomes = {}
            ctx.plannerOutcomes = outcomes
        end
        for index = 1, #planners do outcomes[planners[index].name] = nil end
        for index = 1, #planners do
            local planner = planners[index]
            local eligible
            if planner.after then
                eligible = outcomes[planner.after] == "open"
            elseif planner.earlierAdmission then
                eligible = ctx.canPlanForage and not ctx.nightRestricted
            else
                -- A callback can change the current role before the next planner.
                eligible = planner.role == "*" or ctx.resident.role == planner.role
            end
            local invoked, planned
            if eligible then invoked, planned = runWorkerPlanner(ctx, planner) end
            outcomes[planner.name] = invoked and planned ~= true and "open" or "closed"
        end
    end },
    { name = "quietPause", run = function(ctx)
        local base, state = ctx.base, ctx.state
        if not ctx.job and not ctx.activeGuard and base and base.settings
            and base.settings.routines ~= false
            and SC.Downtime and type(SC.Downtime.canPerform) == "function"
            and type(SC.Downtime.update) == "function" then
            -- The queue can be permanently populated. Offer quiet activities
            -- between jobs at a sparse per-resident cadence, never mid-job.
            -- Every third pause favors a lookout so gear checks and seating do
            -- not permanently outscore it.
            if state.nextQuietAt == nil then
                local spread = 0
                for index = 1, #tostring(ctx.id) do
                    spread = (spread + string.byte(tostring(ctx.id), index)) % 120000
                end
                state.nextQuietAt = now() + 180000 + spread
            end
            if now() >= state.nextQuietAt then
                local lookout = (state.quietPasses or 0) % 3 == 0
                    and SC.Downtime.canPerform(ctx.actor, "window_watch") == true
                local handled, reason = SC.Downtime.update(ctx.actor, ctx.player,
                    ctx.runtime, lookout and "window_watch" or nil)
                if handled then
                    state.quietPasses = (state.quietPasses or 0) + 1
                    state.nextQuietAt = now() + 480000
                elseif reason ~= "settling" and reason ~= "cooldown" then
                    state.nextQuietAt = now() + 90000
                end
                if handled or reason == "settling" or reason == "cooldown" then
                    return true, true, reason or "base_downtime"
                end
            end
        end
    end },
    { name = "claim", run = function(ctx)
        -- A guard on shift keeps watch unless a job was left for them by name.
        if not ctx.job and (not (ctx.activeGuard and ctx.resident.role == "guard") or namedJobWaiting(ctx.id)) then
            ctx.job = select(1, SC.BaseLife.claimJob(ctx.id))
        end
    end },
    { name = "readyJob", run = function(ctx)
        local actor, state, job = ctx.actor, ctx.state, ctx.job
        if SC.CampJobs.waitsForOwner(job, "update", true) then
            return true, true, "base_work_cancel_unavailable"
        end
        if job then clearGuardPatrol(actor, state, "guard_job_assigned") end
        if not job then
            if ctx.activeGuard then
                local handled, reason = guardRoutine(actor, state)
                if handled or reason ~= "guard_zone_missing" then return true, handled, reason end
            end
            local base = SC.BaseLife.active()
            if base and base.settings and base.settings.routines ~= false
                and SC.Downtime and type(SC.Downtime.update) == "function" then
                local handled, reason = SC.Downtime.update(actor, ctx.player, ctx.runtime, nil)
                return true, handled == true, handled and reason or "base_downtime_idle"
            end
            return true, false, "no_base_job"
        end
    end },
    { name = "scavengeHandoff", run = function(ctx)
        -- Base duty can win while an opportunistic scavenger still owns its
        -- approach or loot pose. Release that owner's reservation/visual first;
        -- a pending handoff keeps this lease instead of counting a job failure.
        if SC.Encounter and type(SC.Encounter.cancelScavenge) == "function" then
            local released, why = SC.Encounter.cancelScavenge(ctx.actor, "base_job_assigned")
            if released ~= true then
                SC.BaseLife.touchJob(ctx.job.id, ctx.id)
                return true, true, why or "base_scavenge_handoff_pending"
            end
        end
    end },
    { name = "adoptJob", run = function(ctx)
        local actor, state, job = ctx.actor, ctx.state, ctx.job
        if state.jobId ~= job.id then
            local released, why = cancelStorageVisual(actor, state, "base_job_changed")
            if released ~= true then return true, true, why end
            local floors = SC.FloorSort
            local canPauseFloor = floors and type(floors.pause) == "function"
            if canPauseFloor or state.floorHandoffJobId == job.id then
                local paused, why
                if canPauseFloor then paused, why = floors.pause(actor, nil, "base_job_changed") end
                if paused ~= true then
                    -- Keep the reservation separate from the previous action until its pose releases.
                    if SC.BaseLife.touchJob(job.id, ctx.id) == true then
                        state.floorHandoffJobId = job.id
                        return true, true, "floor_job_handoff_pending"
                    end
                    state.floorHandoffJobId = nil
                    return true, true, why or "floor_visual_release_pending"
                end
            end
            state.floorHandoffJobId = nil
            state.jobId, state.phase, state.action, state.transfer = job.id, "idle", nil, nil
            state.visualAt, state.requirementsReady, state.cleanStartedAt = nil, nil, nil
            state.cleanFailureReason, state.cleanReplan, state.cleanWaterTravel, state.floorCandidate = nil, nil, nil, nil
            -- state.cargo deliberately survives: a worker still holding base
            -- stock must deliver or return it, whatever job comes next.
        end
    end },
}

function BaseWork.ownsWorkSteps(actor, jobId)
    local state = actor and states[actor]
    local steps = SC.WorkSteps
    if not state or state.jobId ~= jobId or not steps or not steps.owns(actor, jobId) then return false end
    local id = actorId(actor)
    local job = SC.BaseLife.job(jobId)
    if not job or job.reservedBy ~= id or (job.state ~= "reserved" and job.state ~= "active") then
        return false
    end
    local resident = SC.BaseLife.resident(id)
    return resident ~= nil and resident.duty == true
end

function BaseWork.update(actor, player, runtime)
    local id, state = actorId(actor), stateFor(actor)
    -- Borrow a context from the current worker state. Nested updates
    -- cannot overwrite a context that is still in use.
    local ctx = state.workerStageContext
    if ctx then
        state.workerStageContext = ctx.next or false
        ctx.next = nil
    else
        ctx = {}
    end
    ctx.actor, ctx.player, ctx.runtime, ctx.id, ctx.state = actor, player, runtime, id, state
    for index = 1, #workerStages do
        local run = workerStages[index].run
        local stopped, handled, reason = run(ctx)
        if stopped then
            if ctx.resultCount ~= nil then
                return releaseWorkerContext(ctx, SC.Call.unpack(ctx, 1, ctx.resultCount))
            end
            return releaseWorkerContext(ctx, handled, reason)
        end
    end
    local job = ctx.job
    state = ctx.state
    releaseWorkerContext(ctx)
    local entry = jobEntry(job)
    local policy = entry and entry.update or SC.CampJobs.choreUpdate
    local run = SC.CampJobs.resolveMethod(policy.owner or entry and entry.owner, policy.method)
    local handled, reason, terminal, completed
    if not run and policy.unavailable then
        handled, reason, terminal = false, policy.unavailable, true
    elseif policy.arg == "player" then
        handled, reason, terminal, completed = run(actor, state, job, player)
    elseif policy.arg == "runtime" then
        handled, reason, terminal, completed = run(actor, state, job, runtime)
    elseif policy.arg == "player_runtime" then
        handled, reason, terminal, completed = run(actor, state, job, player, runtime)
    else
        handled, reason, terminal, completed = run(actor, state, job)
    end
    if completed and policy.completes then
        -- Cleaning settles its own job before reporting completion.
        if not policy.selfSettles and (not policy.requireLiveJob or SC.BaseLife.job(job.id)) then
            SC.BaseLife.completeJob(job.id, id, reason)
        end
        state.jobId = nil
        if policy.onComplete then state[policy.onComplete] = nil end
        return true, reason
    end
    if not handled then
        local unhandled = entry and entry.terminalWhenUnhandled or policy.terminalWhenUnhandled
        if unhandled == "always" or (unhandled == "trapRetry" and SC.BaseLife.trapJobRetryMs(reason)) then
            terminal = true
        end
    end
    if terminal then
        local released, why = cancelStorageVisual(actor, state, "base_job_blocked")
        if released ~= true then
            SC.BaseLife.touchJob(job.id, id)
            return true, why
        end
        entry = jobEntry(job)
        local update = entry and entry.update and entry.update.kind
        local floorPause = update == "sort_floor" and SC.CampJobs.resolveMethod(entry.owner, "pause")
        if floorPause then
            local released, why = floorPause(actor, job, "floor_job_blocked")
            if released ~= true then
                SC.BaseLife.touchJob(job.id, id)
                return true, why or "floor_visual_release_pending"
            end
        end
        if entry and entry.unstartedCraft
            and not job.target.settle and not job.target.started then
            local cancelled, why = SC.BaseLife.cancelJob(job.id)
            if cancelled then state.jobId = nil end
            return true, why or reason
        end
        local blocked, blockReason = SC.BaseLife.blockJob(job.id, id, reason, SC.BaseLife.REQUESTED_RETRY)
        if not blocked and entry and entry.pauseOnBlock then
            if blockReason ~= "camp_job_changed_during_pause" then
                SC.BaseLife.touchJob(job.id, id)
            end
            return true, blockReason or "camp_job_pause_pending"
        end
        if (update == "field" or update == "forage") and not blocked then
            SC.BaseLife.touchJob(job.id, id)
            return true, blockReason or "trap_cancel_pending"
        end
        if SC.Dialogue and type(SC.Dialogue.missingToolKind) == "function"
            and type(SC.Dialogue.requestMissingTool) == "function" then
            local tool = SC.Dialogue.missingToolKind(reason)
            if tool then
                state.pendingToolRequest = {
                    jobId = job.id, reason = reason, kind = tool, createdAt = now(),
                }
                reportBlockedTool(actor, player, state, runtime)
            end
        end
        state.jobId, state.phase, state.action, state.transfer = nil, "idle", nil, nil
        state.floorCandidate = nil
        state.cleanFailureReason, state.cleanReplan = nil, nil
        -- A blocked job forgets its selection, never the cargo it still owns.
    elseif handled then
        if (reason == "car_item_stored" or reason == "floor_item_stored"
            or reason == "floor_item_discarded")
            and SC.BaseLife.noteJobStorageProgress then
            SC.BaseLife.noteJobStorageProgress(job.id, id)
        end
        SC.BaseLife.touchJob(job.id, id, job.state == "reserved" and "active" or job.state)
    end
    return handled == true, reason
end

local function targetHasOpenJob(base, target)
    for _, job in ipairs(base.jobs or {}) do
        if job.state ~= "completed" and job.state ~= "cancelled"
            and type(job.target) == "table" and job.target.maintenanceId == target.id then return true end
    end
    return false
end

local function openJob(base, kind, assignedId)
    for _, job in ipairs(base.jobs or {}) do
        if job.type == kind and job.state ~= "completed" and job.state ~= "cancelled"
            and (assignedId == nil or job.assignedId == assignedId) then return true end
    end
    return false
end

local function maintenanceResidents()
    if type(SC.BaseLife.dutyResidentIds) ~= "function" then
        return SC.BaseLife.summary().residentRows or {}
    end
    local rows = {}
    for _, id in ipairs(SC.BaseLife.dutyResidentIds()) do rows[#rows + 1] = { id = id, duty = true } end
    return rows
end

local function auditMedical(base, remainingBudget, scan)
    if SC.MedicalVisits then return SC.MedicalVisits.audit(base, remainingBudget, scan) end
    scan.rows = scan.rows or maintenanceResidents()
    scan.index = scan.index or 1
    while scan.index <= #scan.rows do
        if not maintenanceBudget(remainingBudget) then return false, "medical_audit_pending", true end
        local resident = scan.rows[scan.index]
        scan.index = scan.index + 1
        local id = resident.id
        if resident.duty == true and not openJob(base, "replace_bandage", id) then
            local record = SC.Registry and SC.Registry.byId and SC.Registry.byId(id) or nil
            local actor = type(record) == "table" and (record.actor or record) or nil
            local medical
            if actor and SC.Medical and type(SC.Medical.assess) == "function" then
                local ok, value = pcall(SC.Medical.assessCached or SC.Medical.assess, actor)
                if ok then medical = value end
            end
            if medical and ((medical.dirtyBandages or 0) > 0 or medical.needsMaintenance == true) then
                return SC.BaseLife.enqueueJob({
                    type = "replace_bandage", priority = 5, assignedId = id,
                })
            end
        end
    end
    return false, "no_medical_base_job"
end

local function auditSorting(base, remainingBudget, scan)
    if not scan.floorChecked and SC.FloorSort and type(SC.FloorSort.audit) == "function" then
        scan.floorChecked = true
        local queued, result = SC.FloorSort.audit(base)
        if queued then return queued, result end
    end
    local batch = SC.CampJobs.sortBatchOwner("waitingForOwner")
    for _, job in ipairs(base.jobs or {}) do
        local entry = jobEntry(job)
        if entry and entry.stockBatch and not SC.CampJobs.isSingleItemTransfer(job)
            and job.state ~= "completed" and job.state ~= "cancelled"
            and not SC.CampJobs.waitsForOwner(job, "update")
            and not (batch and batch.waitingForOwner(job)) then
            return false, "sorting_already_queued"
        end
    end
    if #SC.BaseLife.storageRows(nil, true) == 0 then
        return false, "sorting_source_missing"
    end
    if scan.hasDestination == nil then
        if not maintenanceBudget(remainingBudget) then return false, "sorting_audit_pending", true end
        scan.hasDestination = false
        for _, storage in ipairs(SC.BaseLife.depositStorageRows()) do
            if storage.category ~= "general" and SC.BaseLife.STORAGE_CATEGORIES[storage.category] then
                scan.hasDestination = true
                break
            end
        end
    end
    if not scan.hasDestination then return false, "sorted_storage_missing" end
    local actionable = false
    scan.rows = scan.rows or maintenanceResidents()
    scan.index = scan.index or 1
    while scan.index <= #scan.rows do
        if not maintenanceBudget(remainingBudget) then return false, "sorting_audit_pending", true end
        local resident = scan.rows[scan.index]
        if resident.duty == true
            and not SC.CampJobs.stockBatchInventoryPending(resident.id) then
            local record = SC.Registry and SC.Registry.byId
                and SC.Registry.byId(resident.id) or nil
            if record and record.actor then
                scan.transferJob = scan.transferJob or { type = "sort" }
                local source, _, _, _, _, reason = findTransfer(scan.transferJob, record.actor)
                if reason == "haul_scan_pending" then return false, "sorting_audit_pending", true end
                if reason == "haul_scan_changed" then
                    scan.transferJob = nil
                    return false, "sorting_audit_changed", false
                end
                scan.transferJob = nil
                if source ~= nil then actionable = true break end
                if reason == "haul_destinations_full" then scan.matchingStoreFull = true end
            end
        end
        scan.index = scan.index + 1
    end
    if not actionable and not scan.matchingStoreFull then
        return false, "no_sortable_supply"
    end
    return SC.BaseLife.enqueueJob({ type = "sort", priority = 2 })
end

local function auditRoutine(base, remainingBudget, scan)
    if now() < nextRoutineJobAt then return false, "routine_not_due" end
    scan.rows = scan.rows or maintenanceResidents()
    scan.desiredIndex, scan.index = scan.desiredIndex or 1, scan.index or 1
    while scan.desiredIndex <= 2 do
        local desired = ({ "craft_supply", "repair" })[scan.desiredIndex]
        if not openJob(base, desired)
            and (desired ~= "craft_supply" or #SC.BaseLife.depositStorageRows("output") > 0) then
            while scan.index <= #scan.rows do
                if not maintenanceBudget(remainingBudget) then return false, "routine_audit_pending", true end
                local resident = scan.rows[scan.index]
                scan.index = scan.index + 1
                if resident.duty == true then
                    local record = SC.Registry and SC.Registry.byId
                        and SC.Registry.byId(resident.id) or nil
                    local actor = record and record.actor or nil
                    if actor and SC.Downtime and type(SC.Downtime.canPerform) == "function"
                        and SC.Downtime.canPerform(actor, desired) == true then
                        nextRoutineJobAt = now() + 60000
                        return SC.BaseLife.enqueueJob({
                            type = desired, priority = 1, assignedId = resident.id,
                        })
                    end
                end
            end
        end
        scan.desiredIndex, scan.index = scan.desiredIndex + 1, 1
    end
    nextRoutineJobAt = now() + 60000
    return false, "no_actionable_routine"
end

local function auditCleaning(base, remainingBudget, scan)
    for _, job in ipairs(base.jobs or {}) do
        if jobUpdate(job) == "clean" and job.state ~= "completed"
            and job.state ~= "cancelled" then
            return false, "cleaning_order_active"
        end
    end
    local zones = {}
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "area" then zones[#zones + 1] = zone end
    end
    if #zones == 0 then return false, "cleaning_area_missing" end
    local cursor = cleaningScan
    if not cursor or cursor.baseId ~= base.id
        or cursor.zoneCount ~= #zones then
        cursor = { baseId = base.id, zoneCount = #zones, index = 1,
            x = zones[1].x1, y = zones[1].y1 }
        cleaningScan = cursor
    end
    scan.cleanRemaining = scan.cleanRemaining or 96
    while scan.cleanRemaining > 0 do
        if not maintenanceBudget(remainingBudget) then return false, "cleaning_audit_pending", true end
        scan.cleanRemaining = scan.cleanRemaining - 1
        local zone = zones[cursor.index]
        local square = U().gridSquare(cursor.x, cursor.y, zone.z)
        cursor.x = cursor.x + 1
        if cursor.x > zone.x2 then cursor.x, cursor.y = zone.x1, cursor.y + 1 end
        if cursor.y > zone.y2 then
            cursor.index = cursor.index % #zones + 1
            cursor.x, cursor.y = zones[cursor.index].x1,
                zones[cursor.index].y1
        end
        if square and select(1, U().call(square, "haveStains")) == true then
            local queued, job = SC.BaseLife.requestCleaning(square, remainingBudget)
            if queued then return true, job end
            if job == "cleaning_supplies_missing"
                or job == "cleaning_worker_missing" then
                return false, job
            end
        end
    end
    return false, "no_actionable_stain"
end

local function auditMaintenanceStep(player, remainingBudget, scan)
    local base = SC.BaseLife and SC.BaseLife.active() or nil
    if not base then return false, "base_missing" end
    -- Farming participates in the same bounded round-robin as every other
    -- maintenance family. A productive field must not starve bandages,
    -- sorting, routines, or barricade inspection indefinitely.
    if auditPhase == 1 then
        if SC.FarmWork and type(SC.FarmWork.audit) == "function" then
            return SC.FarmWork.audit(base, now())
        end
        return false, "farm_audit_unavailable"
    end
    if auditPhase == 2 then return auditMedical(base, remainingBudget, scan) end
    local settings = base.settings or {}
    if auditPhase == 12 then
        if settings.autoMaintenance == false then return false, "automatic_maintenance_disabled" end
        if SC.BandageWashing and SC.BandageWashing.audit then
            return SC.BandageWashing.audit(base, remainingBudget, scan)
        end
        return false, "dressing_wash_unavailable"
    end
    if auditPhase == 3 then
        if settings.autoMaintenance == false or settings.workload == "essential" then
            return false, "automatic_sorting_disabled"
        end
        return auditSorting(base, remainingBudget, scan)
    end
    if auditPhase == 4 then
        if settings.routines == false or settings.workload ~= "continuous" then
            return false, "continuous_routines_disabled"
        end
        return auditRoutine(base, remainingBudget, scan)
    end
    if auditPhase == 5 and settings.autoMaintenance ~= false then
        local queued, job, pending = auditCleaning(base, remainingBudget, scan)
        if pending then return false, job, true end
        if queued then return true, job end
    end
    if auditPhase == 6 then
        if type(SC.BaseLife.auditRoleProduction) == "function" then
            return SC.BaseLife.auditRoleProduction()
        end
        return false, "role_production_unavailable"
    end
    if auditPhase == 7 then
        if settings.unloadCarInventory ~= true then
            return false, "automatic_car_unloading_disabled"
        end
        if SC.VehicleUnload and type(SC.VehicleUnload.audit) == "function" then
            return SC.VehicleUnload.audit()
        end
        return false, "vehicle_unload_unavailable"
    end
    if auditPhase == 8 then
        if SC.VehicleRefuel and type(SC.VehicleRefuel.audit) == "function" then
            return SC.VehicleRefuel.audit()
        end
        return false, "vehicle_refuel_unavailable"
    end
    if auditPhase == 9 then
        if SC.GeneratorRefuel and type(SC.GeneratorRefuel.audit) == "function" then
            return SC.GeneratorRefuel.audit()
        end
        return false, "generator_refuel_unavailable"
    end
    if auditPhase == 11 then
        return SC.LogYard.audit(remainingBudget)
    end
    if auditPhase == 10 then
        if SC.VehicleUpkeep and type(SC.VehicleUpkeep.audit) == "function" then
            return SC.VehicleUpkeep.audit()
        end
        return false, "vehicle_upkeep_unavailable"
    end
    local maintainerId
    for _, id in ipairs(SC.BaseLife.dutyResidentIds()) do
        local resident = SC.BaseLife.resident(id)
        if resident and resident.role == "maintainer" then
            maintainerId = id
            break
        end
    end
    if settings.autoMaintenance == false and maintainerId == nil then
        return false, "automatic_maintenance_disabled"
    end
    if #base.maintenanceTargets == 0 then return false, "no_maintenance_targets" end
    if maintenanceCursor > #base.maintenanceTargets then maintenanceCursor = 1 end
    local target = base.maintenanceTargets[maintenanceCursor]
    maintenanceCursor = maintenanceCursor + 1
    if not target.enabled or targetHasOpenJob(base, target) then return false, "maintenance_not_due" end
    local object = SC.BaseLife.resolveObject(target)
    if not object then return false, "maintenance_target_unloaded" end
    if target.kind == "barricade" then
        local same = select(1, invoke(object, "getBarricadeOnSameSquare"))
        local opposite = select(1, invoke(object, "getBarricadeOnOppositeSquare"))
        local samePlanks = same and select(1, invoke(same, "getNumPlanks")) or 0
        local oppositePlanks = opposite and select(1, invoke(opposite, "getNumPlanks")) or 0
        local planks = math.max(tonumber(samePlanks) or 0, tonumber(oppositePlanks) or 0)
        if tonumber(planks) < 1 then
            return SC.BaseLife.enqueueJob({
                type = "barricade", priority = 4, assignedId = maintainerId,
                -- The job resolves its object by identity, as every other camp
                -- record does. Coordinates and an index alone never resolve.
                target = {
                    x = target.x, y = target.y, z = target.z,
                    objectIndex = target.objectIndex, maintenanceId = target.id,
                    objectId = target.objectId, objectSignature = target.objectSignature,
                    north = select(1, invoke(object, "getNorth")) == true,
                },
            })
        end
    end
    return false, "maintenance_not_due"
end

function BaseWork.auditMaintenance(player, remainingBudget)
    local base = SC.BaseLife and SC.BaseLife.active() or nil
    if not base then maintenanceAudit = nil return false, "base_missing" end
    local scan = maintenanceAudit
    if not scan or scan.base ~= base then
        scan = { base = base, stage = "family" }
        maintenanceAudit = scan
        auditPhase = (auditPhase % 12) + 1
        if SC.WorkTransport and type(SC.WorkTransport.recoverPending) == "function" then
            pcall(SC.WorkTransport.recoverPending, U().config("workRecoveryPerPulse"))
        end
    end
    -- Recovery precedes optional audits, but at most once per second during
    -- continuations. Re-arming one job yields this frame and preserves the
    -- family cursor, so recurrent blocked work cannot starve every family.
    if now() >= (scan.nextRecoveryAt or 0) then
        scan.nextRecoveryAt = now() + 1000
        if SC.BaseLife.auditResidentRoster then SC.BaseLife.auditResidentRoster() end
        if SC.BaseLife.auditJobRecovery then
            local recovered, reason = SC.BaseLife.auditJobRecovery()
            if recovered then return true, reason, true end
        end
    end
    if not maintenanceBudget(remainingBudget) then
        if SC.Performance and SC.Performance.count then SC.Performance.count("base_maintenance_yield") end
        return false, "base_maintenance_pending", true
    end
    if SC.MedicalVisits then SC.MedicalVisits.auditOpenJobs(base, remainingBudget) end
    if scan.stage == "family" then
        local queued, reason, pending = auditMaintenanceStep(player, remainingBudget, scan)
        if pending then
            if SC.Performance and SC.Performance.count then SC.Performance.count("base_maintenance_yield") end
            return queued, reason, true
        end
        scan.queued, scan.reason, scan.stage = queued, reason, "operations"
        if SC.Performance and SC.Performance.count then SC.Performance.count("base_maintenance_phase_" .. auditPhase) end
    end
    if type(SC.BaseLife.auditOperations) == "function" then
        local _, _, pending = SC.BaseLife.auditOperations(false,
            remainingBudget or function() return math.huge end, false)
        if pending then return scan.queued == true, "base_operations_pending", true end
    end
    maintenanceAudit = nil
    return scan.queued == true, scan.reason, false
end

local function staleHaulReference(reason)
    return reason == "haul_source_marker_missing" or reason == "haul_source_storage_changed"
        or reason == "haul_cargo_owner_unknown"
end

function BaseWork.isDutyDeparture(reason)
    -- Expedition membership changes the effective order without changing the
    -- stored base_duty order. Preparation settles camp work as a departure.
    return reason == "left_base_duty" or reason == "expedition_departure_preparation"
        or reason == "expedition_wood_preparation" or reason == "expedition_fishing_preparation"
end

local cancelParticipants = {
    { name = "medicalVisits", module = "MedicalVisits", fn = "cancelActor", tableOwner = true,
        guard = "function", argument = "raw", failure = "refuse", when = "always" },
    { name = "bandages", module = "BandageWashing", fn = "cancelActor",
        guard = "present", argument = "raw", failure = "refuse", when = "always" },
    { name = "unstack", module = "LogYard", fn = "cancelActorUnstack",
        guard = "present", argument = "actor", failure = "refuse", when = "always" },
    { name = "radio", module = "RadioWork", fn = "pause", tableOwner = true,
        guard = "function", acceptTruthy = true, failure = "refuse", when = "always" },
    {
        name = "transferScans", failure = "refuse", when = "always",
        internal = function(actor)
            for job, scan in pairs(transferScans) do
                if scan.actor == actor then transferScans[job] = nil end
            end
            -- An earlier participant may have settled or replaced this state.
            return true, nil, nil, states[actor]
        end,
    },
    {
        name = "sortBatch", failure = "refuse", when = "always",
        internal = function(actor, state, reason, departing)
            local batch = SC.CampJobs.sortBatchOwner("savedForActor")
            local batchJob
            if batch then batchJob = batch.savedForActor(actor)
            else batchJob = SC.CampJobs.savedStockBatchJob(actorId(actor)) end
            if not batchJob then return true end
            if not batch or type(batch.restoreState) ~= "function" or type(batch.returnCargo) ~= "function" then
                return false, "base_work_cancel_unavailable"
            end
            state = state or stateFor(actor)
            state.jobId = state.jobId or batchJob.id
            local restored, why = batch.restoreState(actor, state, batchJob)
            if not restored and departing and staleHaulReference(why) then
                local staleReason = why
                -- Walk the existing inventory in bounded slices. Never recreate absent cargo.
                restored, why = batch.restoreState(actor, state, batchJob, true)
                if restored then
                    restored, why = SC.WorkTransport.retainBaseCargo(actor, state.cargo, batchJob, staleReason)
                    if restored then
                        state.cargo, state.transfer = nil, nil
                        return true, nil, true, state
                    end
                end
            end
            if not restored then return false, why end
            return true, nil, nil, state
        end,
    },
    { name = "floorActor", module = "FloorSort", fn = "cancelActor", guard = "function",
        argument = "actor", fallback = "floor_sort_cancel_failed", failure = "refuse", when = "always" },
    {
        name = "unleasedStack", failure = "refuse", when = "departing",
        internal = function(actor, state, reason)
            if not SC.LogYard or type(SC.BaseLife.releaseUnleasedStackJobs) ~= "function" then return true end
            local released, why, cargoReason = SC.BaseLife.releaseUnleasedStackJobs(actorId(actor), reason)
            if released ~= true then return false, why end
            return true, nil, cargoReason == "base_cargo_retained"
        end,
    },
    -- Settle visuals and exact items while the worker still owns the lease.
    {
        name = "storageVisual", failure = "refuse", when = "withState",
        internal = function(actor, state, reason)
            return cancelStorageVisual(actor, state, reason or "base_work_cancelled")
        end,
    },
    {
        name = "floorJob", failure = "refuse", when = "withState",
        internal = function(actor, state)
            local job = state.jobId and SC.BaseLife.job(state.jobId) or nil
            if jobUpdate(job) == "sort_floor" then
                local okay = SC.FloorSort and SC.FloorSort.cancel(actor, job)
                if okay ~= true then return false, "floor_sort_cancel_failed" end
            end
            return true
        end,
    },
    {
        name = "cargo", failure = "refuse", when = "withState",
        internal = function(actor, state, reason, departing)
            local settled, why = settleCargo(actor, state)
            if settled ~= true and departing and staleHaulReference(why)
                and SC.WorkTransport and type(SC.WorkTransport.retainBaseCargo) == "function" then
                local job = state.jobId and SC.BaseLife.job(state.jobId) or nil
                settled, why = SC.WorkTransport.retainBaseCargo(actor, state.cargo, job, why)
                if settled then
                    state.cargo, state.transfer = nil, nil
                    return settled == true, why, true
                end
            end
            if settled ~= true then return false, why end
            return true
        end,
    },
    {
        name = "jobReceipts", failure = "refuse", when = "withState",
        internal = function(actor, state, reason)
            local job = state.jobId and SC.BaseLife.job(state.jobId) or nil
            if jobUpdate(job) == "clean" then
                local quiet = SC.Downtime and SC.Downtime.peek and SC.Downtime.peek(actor) or nil
                if quiet and quiet.active and quiet.active.kind == "clean_base" then
                    local stopped, why = SC.Downtime.cancel(actor, reason or "base_work_cancelled")
                    if stopped ~= true then return false, why or "cleaning_busy" end
                end
                local returned, why = returnCleaningLoans(actor, state, job, true)
                if returned ~= true then return false, why or "cleaning_return_pending" end
            end
            local fuelWork = job and SC.CampJobs.exactCargoOwner(job.type)
            if fuelWork and type(fuelWork.cancel) == "function" and type(job.target) == "table" then
                local returned, why = fuelWork.cancel(actor, job,
                    SC.CampJobs.definition(job.type).forwardReleaseReason and reason or nil)
                if returned ~= true then return false, why end
                return true, nil, why == "base_cargo_retained"
            end
            return true
        end,
    },
    { name = "workSteps", module = "WorkSteps", fn = "cancelActor", guard = "function",
        failure = "refuse", when = "always" },
    { name = "preserve", module = "Preserve", fn = "cancelActor", failure = "refuse", when = "always" },
    { name = "chef", module = "ChefWork", fn = "cancelActor", guard = "function",
        failure = "refuse", when = "always" },
    { name = "fishingNets", module = "FishingNets", fn = "cancel", acceptTruthy = true,
        failure = "refuse", when = "always" },
    { name = "fishing", module = "Fishing", fn = "cancel", guard = "function",
        failure = "ignore", when = "always" },
    { name = "gather", module = "GatherWork", fn = "cancelActor", guard = "function",
        logFailure = "cancel-gather-task", failure = "ignore", when = "always" },
    { name = "production", module = "Production", fn = "cancelActor", guard = "function",
        fallback = "production_cancel_failed", failure = "protected", when = "always" },
    { name = "farm", module = "FarmWork", fn = "cancelActor", guard = "function",
        fallback = "farm_cancel_failed", failure = "protected", when = "always" },
}

local function callCancelParticipant(participant, actor, reason, cancelReason)
    local callback, owner = SC.CampJobs.resolveMethod(participant.module, participant.fn, not participant.tableOwner)
    if not owner or (participant.tableOwner and type(owner) ~= "table") then return true, true end
    if (participant.guard == "function" and type(callback) ~= "function")
        or (participant.guard == "present" and not callback) then return true, true end
    local argument = cancelReason
    if participant.argument == "raw" then argument = reason end
    if participant.logFailure then
        return SC.Call.checked("base-work", participant.logFailure, callback, actor, argument)
    end
    if participant.failure == "protected" then return pcall(callback, actor, argument) end
    if participant.argument == "actor" then return true, callback(actor) end
    return true, callback(actor, argument)
end

function BaseWork.cancel(actor, reason)
    local id = actor and actorId(actor)
    local life = SC.BaseLife
    local current = actor and states[actor]
    local job = current and current.jobId and life and life.job(current.jobId)
    if (SC.CampJobs.waitsForOwner(job, "cancelActor")
            or jobUpdate(job) == "sort_floor" and SC.CampJobs.waitsForOwner(job, "cancel"))
        and (job.reservedBy == id or job.assignedId == id
            or job.reservedBy == nil and job.assignedId == nil) then
        return false, "base_work_cancel_unavailable"
    end
    if type(id) == "string" and SC.CampJobs.needsCancelCheck() and life and type(life.active) == "function" then
        local base = life.active()
        for _, pending in ipairs(base and base.jobs or {}) do
            if SC.CampJobs.waitsForOwner(pending, "cancelActor", false, base)
                and SC.CampJobs.involvesActor(pending, id) then
                return false, "base_work_cancel_unavailable"
            end
        end
    end
    local state, retainedCargo = nil, false
    local departing = BaseWork.isDutyDeparture(reason)
    local cancelReason = reason or "base_work_cancelled"
    for index = 1, #cancelParticipants do
        local participant = cancelParticipants[index]
        if participant.when == "always" or (participant.when == "departing" and departing)
            or (participant.when == "withState" and state) then
            local called, okay, why, retained, nextState = true
            if participant.internal then
                okay, why, retained, nextState = participant.internal(actor, state, reason, departing)
            else
                called, okay, why = callCancelParticipant(participant, actor, reason, cancelReason)
            end
            if participant.failure ~= "ignore" and (not called
                or (okay ~= true and not (participant.acceptTruthy and okay))) then
                if participant.failure == "protected" then return false, why or okay or participant.fallback end
                if participant.fallback then why = why or participant.fallback end
                return false, why
            end
            state = nextState or state
            retainedCargo = retainedCargo or retained == true
        end
    end
    if not state then return true, retainedCargo and "base_cargo_retained" or nil end
    if state.action then
        local cancelled, cancelReason = cancelBuildAction(actor, state,
            reason or "base_work_cancelled")
        if cancelled ~= true then return false, cancelReason end
    end
    if state.jobId then
        local job = SC.BaseLife.job(state.jobId)
        if job and job.reservedBy == id then
            local released, why = SC.BaseLife.releaseJob(state.jobId, id,
                reason or "base_work_cancelled")
            if released ~= true then return false, why or "base_duty_change_failed" end
        end
    end

    local handoff = state.floorHandoffJobId and SC.BaseLife.job(state.floorHandoffJobId) or nil
    if handoff and handoff.reservedBy == id then
        local released, why = SC.BaseLife.releaseJob(handoff.id, id, reason or "base_work_cancelled")
        if released ~= true then return false, why or "base_duty_change_failed" end
    end
    clearGuardPatrol(actor, state, reason or "base_work_cancelled")
    states[actor] = nil
    return true, retainedCargo and "base_cargo_retained" or nil
end

local function cancelFieldJob(job, jobId, ownerId, reason)
    local worker = ownerId or job.assignedId
    local actor = worker and U().resolveActor(worker) or nil
    if not actor then
        if SC.CampJobs.hasOutstandingWork(job) then return false, "base_job_owner_state_missing" end
        return true, "base_job_not_started"
    end
    local entry = jobEntry(job)
    local cancel = entry and SC.CampJobs.resolveMethod(entry.owner, "cancel")
    if not cancel then return true, "base_job_not_started" end
    local stopped, why = cancel(actor, reason or "trap_job_cancelled", job)
    if stopped ~= true then return false, why end
    local state = states[actor]
    if state and state.jobId == jobId then
        if SC.Navigation then SC.Navigation.cancel(actor, reason or "trap_job_cancelled") end
        state.jobId, state.visualAt, state.phase = nil, nil, "idle"
    end
    return true, why
end

local function releaseExpiredWorkerJob(job)
    if SC.BaseLife.releaseGoneWorkerJob(job) then return true, "expired_job_worker_gone" end
    return false, "expired_job_subsystem_owned"
end

local function settleExpiredCleaningLoans(job, ownerId)
    local loans = job.target.cleanLoans
    if type(loans) == "table" and (loans.tool or loans.liquid or loans.concentrate or loans.water) then
        if not BaseWork.workerUnregistered(ownerId) then return false, "expired_cleaning_loan_pending" end
        job.target.cleanLoans, job.target.cleanPreparation, job.assignedId = nil, nil, nil
    end
    return true
end

local function settleExpiredFuelReceipt(job, ownerId)
    if type(job.target) ~= "table" then return true end
    if job.target.stage == nil and not SC.CampJobs.hasExactCargoReceipt(job) then return true end
    -- Only the chore can release a receipt whose worker is gone for good.
    local work = SC.CampJobs.exactCargoOwner(job.type)
    if not BaseWork.workerUnregistered(ownerId) or not work
        or type(work.releaseAffinity) ~= "function"
        or work.releaseAffinity(nil, job) ~= true then
        return false, "expired_refuel_receipt_pending"
    end
    return true
end

-- BaseLife calls this before deleting a build row, so cancellation cannot
-- report success while the exact accepted native action is still executable.
function BaseWork.cancelJob(jobId, ownerId, reason)
    local visitJob = SC.BaseLife.job(jobId)
    if SC.CampJobs.waitsForOwner(visitJob, "cancel") then
        return false, "base_work_cancel_unavailable"
    end
    if visitJob and SC.CampJobs.definition(visitJob.type).exactCargo
        and type(visitJob.target) ~= "table" then return true, "base_job_not_started" end
    if visitJob and SC.CampJobs.definition(visitJob.type).cancelWork == "field" then
        return cancelFieldJob(visitJob, jobId, ownerId, reason)
    end
    if SC.CampJobs.isMedicalVisit(visitJob) then
        if not SC.MedicalVisits or type(SC.MedicalVisits.cancel) ~= "function" then
            return true, "base_job_not_started"
        end
        local entry = visitJob.target.medicalVisit or {}
        local helper = U().resolveActor(entry.owner or ownerId or visitJob.assignedId)
        local okay, why = SC.MedicalVisits.cancel(helper, visitJob, reason)
        if okay ~= true then return false, why end
        local state = helper and states[helper]
        if state and state.jobId == jobId then state.jobId, state.visualAt, state.phase = nil, nil, "idle" end
        return true, why
    end
    local washJob = SC.BaseLife.job(jobId)
    if washJob and SC.CampJobs.definition(washJob.type).cancelWork == "washBatch" then
        local batch = washJob.target and washJob.target.dressingBatch
        local worker = batch and batch.owner or ownerId or washJob.assignedId
        local actor = worker and U().resolveActor(worker)
        if not SC.BandageWashing or type(SC.BandageWashing.cancel) ~= "function" then
            return true, "base_job_not_started"
        end
        local stopped, why = SC.BandageWashing.cancel(actor, washJob, reason)
        if stopped ~= true then return false, why or "dressing_wash_uncertain" end
        local state = actor and states[actor]
        if state and state.jobId == jobId then
            if SC.Navigation and SC.Navigation.cancel then SC.Navigation.cancel(actor, reason or "base_job_cancelled") end
            local released, detail = cancelStorageVisual(actor, state, reason or "base_job_cancelled")
            if released ~= true then return false, detail end
            state.jobId, state.visualAt, state.phase = nil, nil, "idle"
        end
        return true, why
    end
    local radioJob = SC.BaseLife.job(jobId)
    if radioJob and SC.CampJobs.definition(radioJob.type).cancelWork == "radio" and SC.RadioWork then
        local actor = U().resolveActor(ownerId or radioJob.assignedId)
        if not actor then return true end
        if type(SC.RadioWork) ~= "table" or type(SC.RadioWork.pause) ~= "function" then
            return false, "radio_work_unavailable"
        end
        return SC.RadioWork.pause(actor, reason or "base_job_cancelled", jobId)
    end
    local unloadJob = SC.BaseLife and SC.BaseLife.job(jobId) or nil
    if unloadJob and unloadJob.target and unloadJob.target.yardUnstack and SC.LogYard then
        local receipt = unloadJob.target.yardUnstack
        local worker = U().resolveActor(receipt.ownerId)
        local stopped, why = SC.LogYard.cancelUnstack(worker, unloadJob)
        if stopped ~= true then return false, why end
    end
    local savedBatch = SC.CampJobs.stockBatchReceipt(unloadJob)
    if savedBatch then
        local batch = SC.CampJobs.sortBatchOwner("releaseGone")
        if not batch then return false, "base_work_cancel_unavailable" end
        if batch.releaseGone(unloadJob) then return true, "sort_worker_gone" end
        if type(batch.restoreState) ~= "function" or type(batch.returnCargo) ~= "function" then
            return false, "base_work_cancel_unavailable"
        end
        local worker = savedBatch.owner
        local actor=worker and U().resolveActor(worker)
        if not actor then return false,"haul_cargo_owner_unknown" end
        local state=stateFor(actor)
        if reason == "base_job_cancelled" and type(batch.waitingForOwner) == "function"
            and batch.waitingForOwner(unloadJob) then
            if type(batch.cancelUnknown) ~= "function" then return false, "base_work_cancel_unavailable" end
            local released, why = batch.cancelUnknown(actor, unloadJob)
            if released then
                if state.cargo and state.cargo.batch == savedBatch then
                    state.cargo, state.transfer = nil, nil
                end
                if state.jobId == jobId then state.jobId = nil end
            end
            return released, why
        end
        state.jobId=state.jobId or jobId
        local restored, why = batch.restoreState(actor, state, unloadJob)
        if not restored then return false,why end
        ownerId=worker
    end
    local cancelRoute = unloadJob and SC.CampJobs.definition(unloadJob.type).cancelWork
    if cancelRoute == "floor" then
        local worker = ownerId or unloadJob.assignedId
        local actor = worker and U().resolveActor(worker) or nil
        local state = actor and states[actor] or nil
        if not actor then
            for candidate, candidateState in pairs(states) do
                if candidateState.jobId == jobId then
                    actor, state = candidate, candidateState
                    break
                end
            end
        end
        if not SC.FloorSort or type(SC.FloorSort.cancel) ~= "function" then
            return true, "base_job_not_started"
        end
        if state and state.jobId == jobId then
            local released, why = cancelStorageVisual(actor, state, reason or "floor_sort_cancelled")
            if released ~= true then return false, why end
        end
        local cancelled, why = SC.FloorSort.cancel(actor, unloadJob)
        if cancelled ~= true then return false, why end
        if state and state.jobId == jobId then
            if SC.Navigation and type(SC.Navigation.cancel) == "function" then
                SC.Navigation.cancel(actor, reason or "floor_sort_cancelled")
            end
            if SC.NativeActions and type(SC.NativeActions.stopDirect) == "function" then
                SC.NativeActions.stopDirect(actor)
            else U().stop(actor) end
            state.jobId, state.floorCandidate, state.visualAt = nil, nil, nil
            state.phase = "idle"
        end
        return true, why or "floor_sort_cancelled"
    end
    if cancelRoute == "clean" then
        local workerId = ownerId or unloadJob.assignedId
        local actor = workerId and U().resolveActor(workerId) or nil
        if not actor and unloadJob.target and unloadJob.target.cleanLoans then
            if not BaseWork.workerUnregistered(workerId) then
                return false, "cleaning_worker_unavailable" end
            unloadJob.target.cleanLoans, unloadJob.assignedId = nil, nil
        end
        local quiet = actor and SC.Downtime and SC.Downtime.peek
            and SC.Downtime.peek(actor) or nil
        if quiet and quiet.active and quiet.active.kind == "clean_base" then
            local cancelled, why = SC.Downtime.cancel(actor,
                reason or "base_job_cancelled")
            if cancelled ~= true then return false, why or "cleaning_busy" end
        end
        local state = actor and states[actor] or nil
        if state and state.jobId == jobId then
            local released, why = cancelStorageVisual(actor, state, reason or "base_job_cancelled")
            if released ~= true then return false, why end
        end
        if actor then
            local returned, why = returnCleaningLoans(actor, state or {},
                unloadJob, true)
            if returned ~= true then return false, why or "cleaning_return_pending" end
        end
        if state and state.jobId == jobId then states[actor] = nil end
        return true, "cleaning_cancelled"
    end
    if unloadJob and SC.CampJobs.definition(unloadJob.type).exactCargo then
        local worker = ownerId or unloadJob.assignedId
        local owner = worker and U().resolveActor(worker) or nil
        local fuelWork = SC.CampJobs.exactCargoOwner(unloadJob.type)
        if fuelWork and type(fuelWork.cancel) == "function" then
            return fuelWork.cancel(owner, unloadJob)
        end
        return true, "base_job_not_started"
    end
    local actor = U().resolveActor(ownerId)
    local state = actor and states[actor] or nil
    if ownerId == nil then
        -- A terminal transfer keeps exact cargo after BaseLife releases its
        -- lease. Find that receipt even though reservedBy is now nil.
        for candidate, candidateState in pairs(states) do
            if type(candidateState.cargo) == "table"
                and candidateState.cargo.jobId == jobId then
                actor, state = candidate, candidateState
                break
            end
        end
    end
    if not state then
        return ownerId == nil, ownerId == nil and "base_job_not_started"
            or "base_job_owner_state_missing"
    end
    if state.jobId ~= jobId
        and not (type(state.cargo) == "table" and state.cargo.jobId == jobId) then
        return false, "base_job_owner_state_mismatch"
    end
    local settled, cargoReason = settleCargo(actor, state)
    if settled ~= true then return false, cargoReason end
    if state.jobId ~= jobId then
        -- A later transfer may have claimed this worker while it was still
        -- carrying the old job's item. Its selection can be rebuilt next tick.
        if state.jobId == nil then states[actor] = nil end
        return true, "base_job_cargo_returned"
    end
    local cancelled, cancelReason = cancelBuildAction(actor, state,
        reason or "base_job_cancelled")
    if cancelled ~= true then return false, cancelReason end
    local released, why = cancelStorageVisual(actor, state, reason or "base_job_cancelled")
    if released ~= true then return false, why end
    states[actor] = nil
    return true, "base_job_cancelled"
end

-- A missing runtime job record is only useful with independent native and
-- timed-action queue proof. Never clear or stop another activity here.
function BaseWork.abandonWorkerIdle(actor)
    local native = SC.NativeActions
    if not actor or not native or type(native.isWorkActive) ~= "function"
        or native.isWorkActive(actor) or native.workKind and native.workKind(actor) ~= nil
        or type(ISTimedActionQueue) ~= "table"
        or type(ISTimedActionQueue.queues) ~= "table" then return false end
    -- The stock getter creates a queue even for an idle actor. Inspect the
    -- current entry so a safety check does not add work to every game tick.
    local queue = ISTimedActionQueue.queues[actor]
    if queue and (type(queue) ~= "table" or queue.current ~= nil
        or type(queue.queue) ~= "table" or #queue.queue ~= 0) then return false end
    local actions, readable = U().call(actor, "getCharacterActions")
    if not readable or not actions then return false end
    if type(actions) == "table" then return #actions == 0 end
    local count, counted = U().call(actions, "size")
    return counted and count == 0
end

-- The worker holding a job's exact receipt, once abandon may settle it.
-- A worker out of reach is away, which is not the same as still working.
function BaseWork.abandonWorker(ownerId)
    local actor = ownerId and U().resolveActor(ownerId)
    if not actor then return nil, "base_abandon_worker_unavailable" end
    if not BaseWork.abandonWorkerIdle(actor) then return nil, "base_abandon_worker_busy" end
    return actor
end

function BaseWork.abandonBuild(job, ownerId)
    local actor, why = BaseWork.abandonWorker(ownerId)
    if not actor then return false, why end
    if states[actor] then return false, "base_abandon_worker_busy" end
    return true
end

local function readChoreData(item)
    return U().modData(item) or nil
end

local cleanMarkerNames, cleanMarkerKinds = {}, {}
-- Capture the existing marker order once. The marks and their kinds are private constants.
for kind, marker in pairs(CLEAN_MARKERS) do
    local index = #cleanMarkerNames + 1
    cleanMarkerNames[index] = marker
    cleanMarkerKinds[index] = kind
end

local function checkCleaningLoans(item, data)
    for index = 1, #cleanMarkerNames do
        local jobId = data[cleanMarkerNames[index]]
        if jobId then
            local life = SC.BaseLife
            if not life or type(life.job) ~= "function" then return true, "item_owner_unavailable" end
            local job = life.job(jobId)
            if job and cleaningMarked(item, job, cleanMarkerKinds[index]) then return true end
        end
    end
end

-- A refuel or upkeep marker reserves an item only while its job still names it.
local function checkFuelReservation(item, data)
    if data.LF_RefuelJobId == nil and data.LF_UpkeepJobId == nil then return end
    return not SC.BaseFuel or type(SC.BaseFuel.reserved) ~= "function"
        or SC.BaseFuel.reserved(item) == true
end

local Custody = SC.Custody
if not Custody.registered("cleaning-loans", "SCBaseWork") then
    Custody.claim {
        name = "cleaning-loans", owner = "SCBaseWork",
        marks = { "LF_CleanToolJobId", "LF_CleanLiquidJobId", "LF_CleanConcentrateJobId", "LF_CleanWaterJobId" },
        check = checkCleaningLoans, jobId = true, clearOnHolderGone = true,
        deathOrder = {
            LF_CleanToolJobId = 5, LF_CleanLiquidJobId = 6,
            LF_CleanConcentrateJobId = 7, LF_CleanWaterJobId = 8,
        },
    }
end

Custody.define("chore", {
    { steps = {
        { name = "bandage-wash", fallback = SC.CustodyWorkChecks.dressingReservation },
        { name = "sort-batch", fallback = SC.CustodyWorkChecks.sortBatch },
    } },
    { read = readChoreData, missing = false, steps = {
        "cleaning-loans",
        { name = "refuel-or-upkeep", fallback = checkFuelReservation },
    } },
})

function BaseWork.choreReserved(item, exceptWashJobId)
    return (Custody.check("chore", item, nil, nil, exceptWashJobId))
end

-- Compatibility entry point for camp callers that still use this name.
function BaseWork.workerUnregistered(id)
    local gone, record = SC.Lifecycle.isGone(id)
    return gone == true, record
end

-- An expired active lease is only reclaimable after the former worker has no
-- native action, transfer, cargo, or subsystem-owned recovery obligation.
-- The caller leaves unsafe rows with their old owner for explicit recovery.
function BaseWork.reconcileExpiredJob(job, ownerId)
    if type(job) ~= "table" or type(ownerId) ~= "string" then
        return false, "expired_job_owner_missing"
    end
    if SC.CampJobs.waitsForOwner(job) then
        return false, "base_work_cancel_unavailable"
    end
    local policy = SC.CampJobs.definition(job.type)
    if SC.CampJobs.isAddonKind and SC.CampJobs.isAddonKind(job.type) then
        return SC.CampJobs.runSettlement(SC.CampJobs.retireHook(policy), job, ownerId)
    end
    local target = type(job.target) == "table" and job.target or nil
    if policy.expiredWork == "field" then
        if BaseWork.workerUnregistered(ownerId) and not U().resolveActor(ownerId)
            and SC.BaseLife.releaseGoneWorkerJob(job) then
            return true, "expired_job_worker_gone"
        end
        return BaseWork.cancelJob(job.id, ownerId, "trap_job_lease_expired")
    end
    if SC.CampJobs.isMedicalVisit(job) then
        if SC.CampJobs.waitsForOwner(job, "reconcileExpiredJob") then
            return false, "base_work_cancel_unavailable"
        end
        local visits = SC.MedicalVisits
        if visits and type(visits.reconcileExpiredJob) == "function" then
            return visits.reconcileExpiredJob(job, ownerId)
        end
        return true, "base_job_not_started"
    end
    if policy.expiredWork == "dressings" and target and target.dressingBatch then
        local reconcile = SC.CampJobs.resolveMethod(policy.owner, "reconcileExpiredJob")
        if reconcile then return reconcile(job, ownerId) end
        return false, "dressing_wash_uncertain"
    end
    if policy.expiredWork == "floorCargo" and target and (target.floorCargo or target.floorStack)
        and BaseWork.workerUnregistered(ownerId) then
        local cancel = SC.CampJobs.resolveMethod(policy.owner, "cancel")
        if cancel then return cancel(nil, job) end
        return false, "floor_sort_cancel_unavailable"
    end
    if target and type(target.yardUnstack) == "table" then
        local actor = U().resolveActor(target.yardUnstack.ownerId)
        if actor and SC.NativeActions.isWorkActive(actor) then
            return false, "expired_log_unstack_native_active"
        end
        local settled, why = SC.LogYard.cancelUnstack(actor, job)
        if settled ~= true then return false, why end
    end
    local batch = SC.CampJobs.sortBatchOwner("releaseGone")
    if batch and batch.releaseGone(job) then return true, "expired_job_worker_gone" end
    policy = SC.CampJobs.definition(job.type)
    local route = policy.expiredWork
    if route == "production" then
        local reconcile = SC.CampJobs.resolveMethod(policy.owner, "reconcileExpiredJob")
        if reconcile then return reconcile(job, ownerId) end
        return false, "expired_job_subsystem_owned"
    elseif route == "chef" then
        local reconcile = SC.CampJobs.resolveMethod(policy.owner, "reconcileExpiredJob")
        if reconcile then return reconcile(job) end
        if SC.CampJobs.hasOutstandingWork(job) then return false, "base_work_cancel_unavailable" end
        return releaseExpiredWorkerJob(job)
    elseif route == "goneWorker" then
        return releaseExpiredWorkerJob(job)
    elseif route == "cleanLoans" then
        local settled, why = settleExpiredCleaningLoans(job, ownerId)
        if settled ~= true then return false, why end
    elseif route == "fuelReceipt" then
        local settled, why = settleExpiredFuelReceipt(job, ownerId)
        if settled ~= true then return false, why end
    end
    local actor = U().resolveActor(ownerId)
    if actor == nil then
        -- Nothing of a dead or removed worker remains to settle.
        if BaseWork.workerUnregistered(ownerId) then return true, "expired_job_worker_gone" end
        return false, "expired_job_actor_missing"
    end
    if SC.NativeActions and type(SC.NativeActions.isWorkActive) == "function"
        and SC.NativeActions.isWorkActive(actor) == true then
        return false, "expired_job_native_active"
    end
    if SC.Navigation and type(SC.Navigation.peek) == "function" then
        local navigation = SC.Navigation.peek(actor)
        if type(navigation) == "table" and navigation.goalSquare ~= nil then
            return false, "expired_job_navigation_active"
        end
    end
    local state = states[actor]
    if state and state.jobId == job.id then
        if state.action and actionActive(actor, state.action) then
            return false, "expired_job_action_active"
        end
        if state.transfer ~= nil or state.cargo ~= nil or state.visualAt ~= nil
            or state.phase == "building" then
            return false, "expired_job_recovery_pending"
        end
        state.jobId, state.requirementsReady = nil, nil
        state.phase = "idle"
    end
    return true, "expired_job_settled"
end

function BaseWork.reset(actor)
    if SC.FishingNets then SC.FishingNets.reset(actor) end
    if actor then
        local cancelled, reason = BaseWork.cancel(actor, "base_work_reset")
        if cancelled ~= true then return false, reason end
    else
        for value, _ in pairs(states) do
            local cancelled, reason = BaseWork.cancel(value, "base_work_reset")
            if cancelled ~= true then return false, reason end
        end
        states = setmetatable({}, { __mode = "k" })
    end
    if not actor and SC.BandageWashing and SC.BandageWashing.reset then SC.BandageWashing.reset() end
    if not actor and SC.MedicalVisits then SC.MedicalVisits.reset() end
    if SC.GatherWork and type(SC.GatherWork.reset) == "function" then
        SC.GatherWork.reset(actor)
    end
    if SC.Production and type(SC.Production.reset) == "function" then
        SC.Production.reset(actor)
    end
    if SC.FarmWork and type(SC.FarmWork.reset) == "function" then
        SC.FarmWork.reset(actor)
    end
    if SC.ChefWork and type(SC.ChefWork.reset) == "function" then
        SC.ChefWork.reset(actor)
    end
    if SC.WorkTransport and type(SC.WorkTransport.reset) == "function" then
        SC.WorkTransport.reset(actor)
    end
    maintenanceCursor, auditPhase, nextRoutineJobAt = 1, 0, 0
    cleaningScan = nil
    if SC.CleaningSupplies then SC.CleaningSupplies.reset(actor) end
    if actor then cleaningSourceCache[actor] = nil
    else
        storageItemCursors = setmetatable({}, { __mode = "k" })
        transferScans = setmetatable({}, { __mode = "k" })
        cleaningSourceCache = setmetatable({}, { __mode = "k" })
        cleaningLoanCache = setmetatable({}, { __mode = "k" })
    end
    return true
end

-- Production supply trips reuse the exact storage withdrawal transaction
-- (approach, loot pose, reserve re-check at commit, verified transfer).
function BaseWork.withdrawFromStorage(actor, state, storage, container, item, options)
    return transferFromStorage(actor, state, storage, container, item, options)
end

function BaseWork.cancelHabitWithdrawal(actor, state, reason)
    if not state then return true end
    return cancelStorageVisual(actor, state, reason or "habit_withdrawal_cancelled")
end

-- Another marked Tools shelf that is there, takes deposits and has room.
function BaseWork.otherToolShelf(actor, item, exceptId)
    for _, row in ipairs(SC.BaseLife.storageRows("tools")) do
        if row.id ~= exceptId then
            local destination = SC.BaseLife.resolveContainer(row)
            if destination and SC.BaseLife.resolveObject(row)
                and SC.BaseLife.storageAcceptsDeposit(row, destination) == true
                and U().containerHasRoom(destination, actor, item) == true then
                return row, destination
            end
        end
    end
end

-- Where a borrowed tool goes: the shelf it came from, or another Tools shelf
-- once that one was unmarked or its furniture is gone. One that is only
-- unloaded is waited for.
function BaseWork.loanShelf(actor, item, storageId)
    local row = SC.BaseLife.storage(storageId)
    if row then
        local container, _, missing, looked = SC.BaseLife.resolveContainer(row)
        if container then return row, container end
        if missing ~= "object_identity_mismatch" or looked ~= true then
            return nil, nil, "base_storage_unloaded"
        end
    end
    local other, target = BaseWork.otherToolShelf(actor, item, storageId)
    return other, target, not other and "base_storage_changed" or nil
end

-- Prefer a loan's source. A full Tools shelf may be repaid to another marked
-- Tools shelf; ordinary supply returns keep their original-source contract.
-- Selection never grants deposit permission to an overflow destination.
function BaseWork.returnDestination(actor, storage, container, item)
    if type(storage) ~= "table" or storage.category ~= "tools"
        or SC.BaseLife.storage(storage.id) ~= storage
        or SC.BaseLife.resolveContainer(storage) ~= container then
        return storage, container
    end
    if U().inventoryContains(container, item) then return storage, container end
    local alternatives = SC.BaseLife.storageRows("tools")
    -- Idempotent completion if the exact tool was already repaid to overflow.
    local owner = select(1, U().call(item, "getContainer"))
    for _, row in ipairs(alternatives) do
        if row.id ~= storage.id then
            local destination = SC.BaseLife.resolveContainer(row)
            if destination and owner == destination and U().inventoryContains(destination, item) then
                return row, destination
            end
        end
    end
    local room, reason = U().containerHasRoom(container, actor, item)
    local permitted, permissionReason = SC.BaseLife.storageAcceptsDeposit(storage, container)
    if permitted and (room == true or reason ~= "destination_full") then return storage, container end
    if not permitted and permissionReason ~= "base_storage_deposits_disabled" then return storage, container end
    local other, target = BaseWork.otherToolShelf(actor, item, storage.id)
    if other then return other, target end
    return nil, nil, not permitted and permissionReason or "destination_full"
end

function BaseWork.returnToStorage(actor, state, storage, container, item)
    local destination, target, selectionReason = BaseWork.returnDestination(actor, storage, container, item)
    if not destination then return false, selectionReason end
    local overflow = destination ~= storage
    local previous = state.toolReturnDestination
    if state.visualAt ~= nil and (not previous or previous.item ~= item or previous.container ~= target) then
        local released, reason = cancelStorageVisual(actor, state, "base_storage_changed")
        if released ~= true then return false, reason end
    end
    state.toolReturnDestination = { item = item, container = target }
    local handled, reason = transferToStorage(actor, state, destination, target, item,
        overflow or destination.category == "tools")
    if handled == true and reason == "base_supply_returned" then state.toolReturnDestination = nil end
    -- Receipt owners that verify the final container must follow a retarget
    -- rather than continuing to demand ownership by the now-full original.
    return handled, reason, destination, target
end

function BaseWork.depositToStorage(actor, state, storage, container, item, options)
    return transferToStorage(actor, state, storage, container, item, true, options)
end

-- Cancellation cannot start a new path, but it still returns a borrowed exact
-- item whenever the registered container remains loaded and can accept it.
function BaseWork.restoreToStorage(actor, storage, container, item)
    if not actor or not item then return false, "borrowed_supply_missing" end
    if U().inventoryContains(container, item) then return true, "base_supply_returned" end
    local current = storage and SC.BaseLife.resolveContainer(storage) or container
    if not current or current ~= container then return false, "base_storage_unloaded" end
    local inventory = U().inventory(actor)
    if not inventory or not U().inventoryContains(inventory, item) then
        return false, "borrowed_supply_missing"
    end
    if SC.WorkTransport and type(SC.WorkTransport.transferVerified) == "function" then
        local moved, reason = SC.WorkTransport.transferVerified(inventory, container, item, actor)
        return moved == true, moved and "base_supply_returned" or reason
    end
    return U().transferItemVerified(inventory, container, item)
end

function BaseWork.restoreDepositToStorage(actor, storage, container, item, source)
    if not actor or not item then return false, "farm_output_missing" end
    local accepts, reason = SC.BaseLife.storageAcceptsDeposit(storage, container)
    if accepts ~= true then return false, reason end
    local inventory = U().inventory(actor)
    if source and source ~= inventory then
        if not inventory or U().call(source, "getOutermostContainer") ~= inventory then
            return false, "farm_output_missing"
        end
        inventory = source
    end
    if not inventory or not U().inventoryContains(inventory, item) then
        return false, "farm_output_missing"
    end
    if SC.WorkTransport and type(SC.WorkTransport.hasRoom) == "function" then
        local room, roomReason = SC.WorkTransport.hasRoom(container, actor, item)
        if room ~= true then return false, roomReason or "destination_full" end
    end
    if SC.WorkTransport and type(SC.WorkTransport.transferVerified) == "function" then
        local moved, transferReason = SC.WorkTransport.transferVerified(
            inventory, container, item, actor)
        return moved == true, moved and "base_supply_returned" or transferReason
    end
    return U().transferItemVerified(inventory, container, item)
end

SC.provideRole("cleaningWork", "BaseWork")
return BaseWork
