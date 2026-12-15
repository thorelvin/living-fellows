-- SPDX-License-Identifier: MIT
LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Tailoring = {}
SC.Tailoring = Tailoring

local eligibleStorage = { crafting = true, clothing = true, tools = true, general = true }
local fabricTypes = { ["Base.RippedSheets"] = "cotton", ["Base.DenimStrips"] = "denim",
    ["Base.LeatherStrips"] = "leather" }
local fabrics = { "cotton", "denim", "leather" }
local partRanks = { Foot_L = 1, Foot_R = 1, Hand_L = 2, Hand_R = 2,
    UpperLeg_L = 3, UpperLeg_R = 3, LowerLeg_L = 3, LowerLeg_R = 3,
    Torso_Upper = 4, Torso_Lower = 4, Back = 4 }
local markerKey = "SC_TailoringLoan"
local function U() return SC.GameplayUtil end
local function value(object, method, ...) return (U().call(object, method, ...)) end
local function ownsToken(actor, item)
    local service = SC.ActionSupervisor
    local token = service and service.current(actor)
    if not token or token.owner ~= "downtime" or token.action ~= "patch" then return false end
    for _, reserved in ipairs(token.reservations or {}) do
        if reserved == item then return true end
    end
    return false
end

-- Whether the registered borrower carries the item (worn bags included), and
-- whether that is known. An unregistered borrower, dead or not restored yet,
-- neither holds the item nor makes the receipt stale.
local function borrowerHolds(item, receipt)
    local registry = SC.Registry
    local record = registry and registry.byId and registry.byId(receipt.actorId)
    local root = record and record.actor and U().inventory(record.actor)
    local outer = value(item, "getOutermostContainer")
    if not root or not outer then return false, false end
    return outer == root, true
end

-- A loan binds only while its borrower carries the item. On a shelf, a body
-- or in someone else's pack it is stale, and a stale receipt is dropped so it
-- can never lock the item.
local function loan(item)
    if value(item, "hasModData") == false then return nil end
    local data = U().modData(item)
    local receipt = data and data[markerKey]
    if type(receipt) ~= "table" or type(receipt.actorId) ~= "string"
        or type(receipt.baseId) ~= "string" or type(receipt.storageId) ~= "string" then return nil end
    local holds, known = borrowerHolds(item, receipt)
    if not holds then
        if known then data[markerKey] = nil end
        return nil
    end
    return receipt
end

function Tailoring.isLoanProtected(item, actor, purpose)
    local receipt = loan(item)
    return receipt ~= nil and (purpose ~= "tailoring" or receipt.actorId ~= U().idOf(actor)
        or not ownsToken(actor, item))
end

local function inputKind(item)
    local itemType = U().itemType(item)
    local kind = fabricTypes[itemType]
    if kind and value(item, "getFabricType") then return kind end
    local kit = SC.MedicKit
    if not kit then return nil end
    if (itemType == "Base.Needle" or U().itemHasTag(item, "SewingNeedle"))
        and kit.resourceMatches(item, "needle") then return "needle" end
    if (itemType == "Base.Thread" or U().itemHasTag(item, "Thread"))
        and value(item, "IsDrainable") == true and kit.resourceMatches(item, "thread") then return "thread" end
end

local function usableInput(actor, item, source)
    if not item or not source or value(item, "getContainer") ~= source
        or not U().containerContainsIdentity(source, item)
        or value(item, "isFavorite") == true
        or not SC.PersonalItems or SC.PersonalItems.isProtected(item, actor, "tailoring")
        or SC.MedicKit and SC.MedicKit.retained(actor, item, source)
        or SC.ActionSupervisor and SC.ActionSupervisor.isReserved(item) and not ownsToken(actor, item) then
        return false
    end
    return true
end

local function carried(actor, item)
    local root = U().inventory(actor)
    local source = value(item, "getContainer")
    if not root or not source then return nil end
    if source == root or value(item, "getOutermostContainer") == root then return source end
end

local function eligibleWork(actor, commands)
    return commands and commands.recruited
        and not commands.expeditionMember and not commands.expeditionMoving
        and not commands.temporaryStay and commands.order ~= "guard"
        and value(actor, "getVehicle") == nil and value(actor, "isAsleep") ~= true
        and value(actor, "isOnFire") ~= true
        and (not SC.BaseWatch or not SC.BaseWatch.isLeader or not SC.BaseWatch.isLeader(actor))
        and (not SC.BaseLife or not SC.BaseLife.restriction or not SC.BaseLife.restriction(U().idOf(actor)))
end
Tailoring.eligible = eligibleWork

local function hole(item, part)
    return tonumber(value(value(item, "getVisual"), "getHole", part))
end

local function validHole(actor, item, part)
    return item ~= nil and part ~= nil and value(actor, "isEquippedClothing", item) == true
        and carried(actor, item) ~= nil and value(item, "getFabricType") ~= nil
        and value(item, "getPatchType", part) == nil and (hole(item, part) or 0) > 0
end

local function firstHole(actor)
    local choice, bestRank = nil, math.huge
    local worn = value(actor, "getWornItems")
    for index = 0, math.min(31, U().listSize(worn) - 1) do
        local item = value(U().listGet(worn, index), "getItem")
        if item and U().instanceOf(item, "Clothing") and value(item, "getFabricType")
            and (tonumber(value(item, "getHolesNumber")) or 0) > 0 then
            local parts = value(item, "getCoveredParts")
            for position = 0, math.min(31, U().listSize(parts) - 1) do
                local part = U().listGet(parts, position)
                local rank = partRanks[tostring(part)] or 5
                if rank < bestRank and validHole(actor, item, part) then
                    choice, bestRank = { item = item, part = part }, rank
                    if rank == 1 then return choice end
                end
            end
        end
    end
    return choice
end

local function better(list, kind, candidate)
    local old = list[kind]
    if not old or candidate.distance < old.distance
        or candidate.distance == old.distance and candidate.id < old.id then list[kind] = candidate end
end

local function carriedInputs(actor, index)
    local result = {}
    for item in pairs(index and index.itemSet or {}) do
        local kind = inputKind(item)
        if kind and not loan(item) and usableInput(actor, item, carried(actor, item)) then
            better(result, kind, { item = item, kind = kind, distance = 0, id = value(item, "getID") or 0 })
        end
    end
    return result
end

local function markedInput(actor, entry)
    local base = SC.BaseLife
    local storage, item, container = entry.storage, entry.item, entry.container
    return base.storage(storage.id) == storage and eligibleStorage[storage.category]
        and base.withdrawable(storage) and base.resolveContainer(storage) == container
        and base.storageAcceptsDeposit(storage, container) == true
        and usableInput(actor, item, container) and inputKind(item) == entry.kind
        and U().canRemoveFromContainer(container, actor, item) == true
        and (base.storageReserve(storage, U().itemType(item)) <= 0
            or base.availableCountExact(storage, U().itemType(item)) > 0)
end

local function stockInputs(actor, state, base, active, now)
    local signature = base.storageRevision()
    local search = state.patchStock
    -- A big camp takes many calls to read. Keep the place across calls and
    -- moves; every pick is checked again before use. Start over only when
    -- storage is re-marked or the search has sat unused for five minutes.
    if not search or search.base ~= active or search.signature ~= signature
        or now - search.touchedAt > 300000 then
        search = { base = active, signature = signature,
            rows = base.storageRows(nil, true), row = 1, offset = 0, choices = {} }
        state.patchStock = search
    end
    search.touchedAt = now
    local steps = 0
    while search.row <= #search.rows and steps < 16 do
        local storage = search.rows[search.row]
        local distance = U().distanceSq(actor, storage)
        local container = eligibleStorage[storage.category] and base.resolveContainer(storage) or nil
        local list = value(container, "getItems")
        if search.container ~= container then search.offset, search.container = 0, container end
        if search.offset >= U().listSize(list) then
            search.row, search.offset = search.row + 1, 0
        else
            local item = U().listGet(list, search.offset)
            search.offset = search.offset + 1
            local kind = inputKind(item)
            if kind then
                local candidate = { item = item, kind = kind, distance = distance, id = value(item, "getID") or 0,
                    storage = storage, container = container }
                if markedInput(actor, candidate) then better(search.choices, kind, candidate) end
            end
        end
        steps = steps + 1
    end
    if search.row <= #search.rows then return nil end
    state.patchStock = nil
    return search.choices
end

local function chooseFabric(actor, target, supplies)
    local first
    for _, name in ipairs(fabrics) do
        local entry = supplies[name]
        if entry then
            if value(target.item, "canFullyRestore", actor, target.part, entry.item) == true then return entry end
            first = first or entry
        end
    end
    return first
end

function Tailoring.candidate(actor, commands, state, now)
    if not eligibleWork(actor, commands) or now < (state.patchProbeAt or 0) then return nil end
    local session = state.patchSession
    if session and now >= session.lastAt + 180000 then state.patchSession, session = nil, nil end
    if session and session.count >= 3 then return nil end
    local target = firstHole(actor)
    if not target then
        state.patchProbeAt = now + 10000
        return nil
    end
    local index = SC.InventoryIndex and SC.InventoryIndex.get(actor)
    local supplies = carriedInputs(actor, index)
    local fabric = chooseFabric(actor, target, supplies)
    local base = SC.BaseLife
    local camp = base and base.active()
    if camp and base.isInside(actor) and (not fabric or not supplies.needle or not supplies.thread
        or fabric.kind ~= "cotton" and value(target.item, "canFullyRestore", actor, target.part, fabric.item) ~= true
        or value(actor, "getPerkLevel", Perks.Tailoring) >= 8
            and value(target.item, "canFullyRestore", actor, target.part, fabric.item) ~= true) then
        local stock = stockInputs(actor, state, base, camp, now)
        if not stock then return nil end
        for kind, entry in pairs(stock) do
            if not supplies[kind] and markedInput(actor, entry) then supplies[kind] = entry end
        end
        fabric = chooseFabric(actor, target, supplies)
    end
    state.patchProbeAt = now + (fabric and supplies.thread and supplies.needle and 3000 or 15000)
    if not fabric or not supplies.thread or not supplies.needle then return nil end
    return { kind = "patch", score = 39, item = target.item, part = target.part,
        entries = { fabric, supplies.thread, supplies.needle },
        fabric = fabric.item, thread = supplies.thread.item, needle = supplies.needle.item,
        fact = { activity = "patch", itemType = U().itemType(target.item) } }
end

function Tailoring.afterSittingPiece(state, now)
    local session = state.patchSession or { count = 0 }
    session.count, session.lastAt = session.count + 1, now
    state.patchSession = session
end

local function returnLoan(actor, item)
    local receipt = loan(item)
    local source = carried(actor, item)
    if not receipt or receipt.actorId ~= U().idOf(actor) or not source then return false end
    local base = SC.BaseLife
    local active = base and base.active()
    local storage = active and receipt.baseId == active.id and base.storage(receipt.storageId)
    if not storage then
        -- The camp or the shelf it came from is gone. The borrower keeps it.
        U().modData(item)[markerKey] = nil
        return true
    end
    local container = base.resolveContainer(storage)
    if not container then return false end
    local moved = SC.BaseWork.restoreDepositToStorage(actor, storage, container, item, source)
    if moved == true then U().modData(item)[markerKey] = nil end
    return moved == true
end

function Tailoring.repayDeferred(actor, state, now)
    if now < (state.patchReturnAt or 0) or not SC.BaseLife or not SC.BaseLife.isInside(actor)
        or SC.ActionSupervisor and SC.ActionSupervisor.current(actor) then return end
    state.patchReturnAt = now + 15000
    local index = SC.InventoryIndex and SC.InventoryIndex.get(actor)
    for item in pairs(index and index.itemSet or {}) do
        if loan(item) and returnLoan(actor, item) then return end
    end
end

function Tailoring.withdraw(actor, activity, commands)
    if not eligibleWork(actor, commands) or not validHole(actor, activity.item, activity.part) then
        return false, "mending_target_changed"
    end
    local slot = activity.nextInput or 1
    local entry = activity.entries[slot]
    while entry and usableInput(actor, entry.item, carried(actor, entry.item)) do
        slot = slot + 1
        entry = activity.entries[slot]
    end
    activity.nextInput = slot
    if not entry then return true end
    local camp = SC.BaseLife.active()
    if not camp or not entry.storage or not markedInput(actor, entry) then return false, "mending_supply_changed" end
    local mark = U().modData(entry.item)
    local actorId = U().idOf(actor)
    if not mark or loan(entry.item) or not actorId then return false, "mending_supply_changed" end
    local transfer = activity.supplyTransfer or {}
    activity.supplyTransfer = transfer
    local accepted, reason = SC.BaseWork.withdrawFromStorage(actor, transfer, entry.storage,
        entry.container, entry.item, { validate = function()
            return SC.BaseLife.active() == camp and validHole(actor, activity.item, activity.part) and markedInput(actor, entry)
        end })
    if accepted ~= true then return false, reason end
    if reason == "base_supply_taken" then
        mark[markerKey] = { actorId = actorId, baseId = camp.id, storageId = entry.storage.id }
        activity.borrowed = activity.borrowed or {}
        activity.borrowed[#activity.borrowed + 1] = entry.item
        activity.supplyTransfer, activity.nextInput = nil, slot + 1
    end
    return nil, reason
end

function Tailoring.release(actor, activity, reason)
    if activity.supplyTransfer then
        local stopped, why = SC.BaseWork.cancelHabitWithdrawal(actor, activity.supplyTransfer, reason)
        if stopped ~= true then return false, why end
        activity.supplyTransfer = nil
    end
    for _, item in ipairs(activity.borrowed or {}) do returnLoan(actor, item) end
    activity.borrowed = nil
    return true
end

function Tailoring.valid(actor, activity)
    if not validHole(actor, activity.item, activity.part) then return false end
    for _, entry in ipairs(activity.entries or {}) do
        if inputKind(entry.item) ~= entry.kind or not usableInput(actor, entry.item, carried(actor, entry.item)) then
            return false
        end
    end
    return true
end

function Tailoring.before(actor, activity)
    if not Tailoring.valid(actor, activity) then return false end
    activity.threadBefore = tonumber(value(activity.thread, "getCurrentUses"))
    activity.fullRestore = value(activity.item, "canFullyRestore", actor, activity.part, activity.fabric) == true
    activity.needleCondition = tonumber(value(activity.needle, "getCondition"))
    activity.xpBefore = tonumber(value(value(actor, "getXp"), "getXP", Perks.Tailoring))
    return activity.threadBefore ~= nil and activity.threadBefore > 0 and activity.xpBefore ~= nil
end

function Tailoring.after(actor, activity)
    local hasThread = carried(actor, activity.thread) ~= nil
    local threadAfter = tonumber(value(activity.thread, "getCurrentUses"))
    local paid = activity.threadBefore == 1 and not hasThread
        or hasThread and threadAfter == activity.threadBefore - 1
    local patch = value(activity.item, "getPatchType", activity.part)
    local xp = tonumber(value(value(actor, "getXp"), "getXP", Perks.Tailoring))
    return value(actor, "isEquippedClothing", activity.item) == true and hole(activity.item, activity.part) == 0
        and (patch ~= nil) == (not activity.fullRestore) and carried(actor, activity.fabric) == nil
        and paid and carried(actor, activity.needle) ~= nil
        and tonumber(value(activity.needle, "getCondition")) == activity.needleCondition
        and xp ~= nil and xp > activity.xpBefore
end

local function checkTailoringLoan(item, data, ctx)
    if not (data and data.SC_TailoringLoan) then return end
    local tailoring = SC.Tailoring
    if not tailoring or type(tailoring.isLoanProtected) ~= "function" then return true, "item_owner_unavailable" end
    if tailoring.isLoanProtected(item, ctx.actor, ctx.operation) then return true end
end

if not SC.Custody and type(require) == "function" then require "SCCustody" end
local Custody = SC.Custody
if not Custody.registered("tailoring-loan", "SCTailoring") then
    Custody.claim {
        name = "tailoring-loan", owner = "SCTailoring",
        marks = { "SC_TailoringLoan" },
        check = checkTailoringLoan,
    }
end
