-- SPDX-License-Identifier: MIT

local SC = LivingFellows
if not SC.Custody then require "SCCustody" end
local Custody = SC.Custody
local WorkChecks = SC.CustodyWorkChecks
local Loot = {}
SC.BanditRaidLoot = Loot

if not Custody.registered("legacy-personal-item", "SCBanditRaidLoot") then
    Custody.claim {
        name = "legacy-personal-item", owner = "SCBanditRaidLoot", marks = { "LF_PersonalItem" },
        check = WorkChecks.legacyPersonalMarked,
    }
end

local ACTION = "bandit_raid_loot"
local MAX_ITEMS = 8
local MAX_MARKS = 32
local MAX_SHELF_ITEMS = 80
local SCAN_DELAY_MS = 350
local ROUTE_STALL_MS = 20000
local BASH_APPROACH_RANGE = 12
local DIRECT_APPROACH_RANGE = 18
local WAYPOINT_STALL_MS = 8000
local MAX_WAYPOINT_FAILURES = 3
local categories = { food = "food", medical = "medicine" }
local runtimeByParty = setmetatable({}, { __mode = "k" })

local function U() return SC.GameplayUtil end

local function validText(value, maximum)
    return type(value) == "string" and #value > 0 and #value <= maximum
end

function Loot.validate(loot, party)
    if loot == nil then return true end
    if type(loot) ~= "table" or type(loot.items) ~= "table"
        or loot.count ~= #loot.items or #loot.items > MAX_ITEMS
        or type(loot.done) ~= "boolean" or loot.count == MAX_ITEMS and not loot.done then
        return false
    end
    local seen, members = {}, {}
    for _, row in ipairs(party and party.members or {}) do members[row.key] = true end
    for index, row in pairs(loot.items) do
        if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > loot.count
            or type(row) ~= "table" or not validText(row.id, 180) or seen[row.id]
            or not validText(row.type, 180) or not validText(row.memberKey, 128)
            or party and not members[row.memberKey] or not validText(row.storageId, 128)
            or not categories[row.category] then return false end
        seen[row.id] = true
    end
    for index = 1, loot.count do if loot.items[index] == nil then return false end end
    return true
end

local function raidFor(camp)
    local party = camp and camp.nightParty
    return party and party.kind == "raid" and party or nil
end

function Loot.finished(camp)
    local raid = raidFor(camp)
    return raid ~= nil and raid.loot ~= nil and raid.loot.done == true
end

function Loot.cancel(actor)
    local navigation = SC.Navigation
    local status = navigation and navigation.status and navigation.status(actor)
    if status and status.action == ACTION and navigation.cancel then
        return navigation.cancel(actor, "bandit_raid_loot_cancelled")
    end
    return false
end

local function authority(actor, player, camp, memberKey)
    local raid, service = raidFor(camp), SC.BaseLife
    local base = service and service.active()
    local members = SC.BanditRaidParty
    local member = SC.Factions and SC.Factions.member(camp, memberKey)
    local row = member and members and members.row(camp, member)
    local record = member and member.actorId and SC.Registry.byId(member.actorId)
    if not raid or raid.phase ~= "active" or not base or base.id ~= raid.baseId
        or not row or row.returned or not members.activeRaider(camp, member)
        or not record or record.actor ~= actor or (record.runtime and record.runtime.inactive)
        or U().isDead(actor) or U().call(actor, "isOnFloor") == true
        or not SC.BanditRaids or not SC.BanditRaids.mayRaid(camp, base, player) then
        return nil
    end
    return raid, service
end

local function exactStorage(service, mark, category, objectId)
    if not mark or service.storage(mark.id) ~= mark or mark.category ~= category
        or not categories[category] or not objectId or mark.objectId ~= objectId
        or (service.isInside and not service.isInside(mark)) then return nil end
    return service.resolveContainer(mark)
end

local function stateFor(raid, memberKey)
    local shared = runtimeByParty[raid]
    if not shared then
        shared = { carriers = {}, claimed = {}, empty = {} }
        runtimeByParty[raid] = shared
    end
    local state = shared.carriers[memberKey]
    if not state then
        state = { blocked = {} }
        shared.carriers[memberKey] = state
    end
    return shared, state
end

local function releaseTarget(shared, state)
    if state.target then shared.claimed[state.target.mark.id] = nil end
    state.target = nil
end

local function chooseTarget(actor, memberKey, service, shared, state)
    local selected, nearest, busy, checked = nil, nil, false, 0
    for _, mark in ipairs(service.storageRows()) do
        if categories[mark.category] then
            checked = checked + 1
            if checked > MAX_MARKS then break end
            if not shared.empty[mark.id] and not state.blocked[mark.id] then
                if shared.claimed[mark.id] then
                    busy = true
                else
                    local distance = U().distance(actor, mark)
                    if not nearest or distance < nearest then
                        local source, object = exactStorage(service, mark, mark.category, mark.objectId)
                        if source and object then
                            nearest, selected = distance, { mark = mark, category = mark.category,
                                objectId = mark.objectId, source = source, object = object }
                        end
                    end
                end
            end
        end
    end
    if selected then
        shared.claimed[selected.mark.id], state.target = memberKey, selected
        state.exhausted = nil
    end
    return selected, busy
end

local function everyoneExhausted(raid, shared)
    for _, row in ipairs(raid.members) do
        local state = shared.carriers[row.key]
        if not row.returned and (not state or not state.exhausted) then return false end
    end
    return true
end

local function readLootData(item)
    return U().call(item, "hasModData") == true and U().modData(item) or nil
end

Custody.define("raid-loot", {
    { steps = {
        { check = function(item) return U().call(item, "isFavorite") == true end },
    } },
    { read = readLootData, steps = {
        { name = "quest-item", variant = "truthy", fallback = WorkChecks.questItemTruthy },
        { name = "quest-reward", variant = "truthy", fallback = WorkChecks.questRewardTruthy },
        { name = "legacy-personal-item" },
        { name = "trade-recovery", variant = "truthy", fallback = WorkChecks.tradeRecoveryTruthy },
        { check = function(item, _, ctx)
            if SC.PersonalItems and SC.PersonalItems.isProtected
                and SC.PersonalItems.isProtected(item, ctx.actor, "bandit_raid_loot") then return true end
        end },
        { check = function(item)
            local nested = U().call(item, "getInventory")
            return nested ~= nil and #U().inventoryItems(nested, 1) > 0
        end },
    } },
})

local function protected(item, actor)
    return (Custody.check("raid-loot", item, actor))
end

Loot._protected = protected

local function pickItem(actor, source, category)
    local trade, inventory = SC.Trade, U().inventory(actor)
    if not trade or not trade.itemCategory or not trade.usableTollSupply or not inventory then
        return nil, false
    end
    local found = false
    for _, item in ipairs(U().inventoryItems(source, MAX_SHELF_ITEMS)) do
        if trade.itemCategory(item) == categories[category] and not protected(item, actor)
            and trade.usableTollSupply(item, categories[category]) then
            found = true
            if U().canRemoveFromContainer(source, actor, item)
                and U().containerHasRoom(inventory, actor, item) then return item, true end
        end
    end
    return nil, found
end

local function routeFailure(actor, target, current, ok, reason, limit)
    if not ok and type(reason) == "string" and (reason == "search_position_unavailable"
        or reason:find("path_blocked:", 1, true) == 1
        or reason:find("recovery_exhausted:", 1, true) == 1) then return reason end
    local x, y, z = U().position(actor)
    if x and (not target.progress or z ~= target.progress.z
        or (x - target.progress.x)^2 + (y - target.progress.y)^2 >= 0.25) then
        target.progress, target.progressAt = { x = x, y = y, z = z }, current
    end
    local bash = SC.NativeActions and SC.NativeActions.workKind
        and SC.NativeActions.workKind(actor) == "bash_door"
    if bash then target.progressAt = current end
    if current - (target.progressAt or current) >= limit then return "route_stalled" end
end

local function approachWaypoint(actor, target, navigation)
    local party = SC.BanditRaidParty
    if not navigation.request or not party or not party.routePoint
        or not U().sameFloor(actor, target.mark) then return nil end
    if target.waypoint and U().sameSquare(actor, target.waypoint) then
        target.waypoint, target.rejected, target.failures = nil, nil, nil
    end
    if target.waypoint then return target.waypoint end
    if U().distance(actor, target.mark) <= DIRECT_APPROACH_RANGE
        or (target.failures or 0) >= MAX_WAYPOINT_FAILURES then return nil end
    target.waypoint = party.routePoint(actor, target.mark, function(square)
        return U().call(square, "isOutside") == true
            and not (target.rejected and target.rejected[U().squareKey(square)])
    end)
    return target.waypoint
end

function Loot.updateActor(actor, player, camp, intent)
    local memberKey = intent and intent.memberKey
    local raid, service = authority(actor, player, camp, memberKey)
    if not raid then Loot.cancel(actor) return false, "bandit_raid_loot_inactive" end
    raid.loot = raid.loot or { count = 0, items = {}, done = false }
    local ledger = raid.loot
    if ledger.done then Loot.cancel(actor) return true, "bandit_raid_loot_complete" end

    local shared, state = stateFor(raid, memberKey)
    local current = U().nowMs()
    if current < (state.nextAt or 0) then return true, "bandit_raid_loot_waiting" end
    local target = state.target
    if not target then
        local busy
        target, busy = chooseTarget(actor, memberKey, service, shared, state)
        if not target then
            Loot.cancel(actor)
            state.nextAt, state.exhausted = current + SCAN_DELAY_MS, not busy
            if everyoneExhausted(raid, shared) then
                ledger.done = true
                return true, "bandit_raid_loot_complete"
            end
            return true, "bandit_raid_loot_waiting"
        end
    end

    local source, object = exactStorage(service, target.mark, target.category, target.objectId)
    if source ~= target.source or object ~= target.object then
        Loot.cancel(actor)
        releaseTarget(shared, state)
        state.nextAt = current + SCAN_DELAY_MS
        return false, "bandit_raid_storage_changed"
    end
    local accessible, squares = U().directInteractionAccess(actor, object, { maximum = 6 })
    if not accessible then
        local navigation = SC.Navigation
        local failure = "no_interaction_targets"
        if #squares > 0 and navigation and navigation.requestAny then
            local waypoint = approachWaypoint(actor, target, navigation)
            local movement = { action = ACTION, requireSameSquare = true, arrivalDistance = 0.65,
                preferVerifiedPath = true, stationaryFastRoute = true, continuousApproach = true,
                snapshot = intent.snapshot,
                doorBashAsLastResort = not waypoint and U().sameFloor(actor, target.mark)
                    and U().distance(actor, target.mark) <= BASH_APPROACH_RANGE }
            if SC.FactionBehavior and SC.FactionBehavior.navigationIntent then
                movement = SC.FactionBehavior.navigationIntent(camp, movement)
            end
            if waypoint then
                -- Long searches to a cupboard can exhaust the local planner
                -- and send the vanilla fallback through an unrelated house.
                -- Move toward camp on short ordinary outdoor legs, then
                -- let the original approach prove contact with the cupboard.
                local ok, reason = navigation.request(actor, waypoint, "walk", movement)
                failure = routeFailure(actor, target, current, ok, reason, WAYPOINT_STALL_MS)
                if not failure then return ok, reason end
                Loot.cancel(actor)
                target.rejected = target.rejected or {}
                target.rejected[U().squareKey(waypoint)] = true
                target.failures = (target.failures or 0) + 1
                target.waypoint, target.progress, target.progressAt = nil, nil, nil
                U().diagnostic("bandit-raid-approach", actor, "mark=" .. target.mark.id
                    .. " waypoint=" .. U().squareKey(waypoint) .. " reason=" .. failure)
                return true, "bandit_raid_approach_retry"
            end
            local ok, reason = navigation.requestAny(actor, squares, "walk", movement)
            failure = routeFailure(actor, target, current, ok, reason, ROUTE_STALL_MS)
            if not failure then return ok, reason end
        end
        U().diagnostic("bandit-raid-loot", actor,
            "mark=" .. target.mark.id .. " reason=" .. failure)
        Loot.cancel(actor)
        state.blocked[target.mark.id] = true
        releaseTarget(shared, state)
        state.nextAt = current + SCAN_DELAY_MS
        return false, "bandit_raid_storage_inaccessible"
    end

    Loot.cancel(actor)
    local item, found = pickItem(actor, source, target.category)
    state.nextAt = current + SCAN_DELAY_MS
    if not item then
        if found then state.blocked[target.mark.id] = true
        else shared.empty[target.mark.id] = true end
        releaseTarget(shared, state)
        return false, "bandit_raid_storage_depleted"
    end

    -- Any scheduled move, container swap or withdrawal can invalidate the
    -- contact. Repeat authorization and native identity before the shared take.
    local active = authority(actor, player, camp, memberKey)
    if active ~= raid or (SC.BaseAlert and SC.BaseAlert.raidDefendersVisible
        and SC.BaseAlert.raidDefendersVisible(service.active(), actor, player, 2) >= 2) then
        releaseTarget(shared, state)
        return false, "bandit_raid_loot_inactive"
    end
    if exactStorage(service, target.mark, target.category, target.objectId) ~= source
        or U().containerContainsIdentity(source, item) ~= true then
        releaseTarget(shared, state)
        return false, "bandit_raid_storage_changed"
    end
    if not SC.BanditToll or not SC.BanditToll.acceptCollectionCargo then
        ledger.done = true
        return false, "bandit_raid_custody_unavailable"
    end
    local accepted, reason, receipt = SC.BanditToll.acceptCollectionCargo(camp, memberKey, source, item, true)
    if not accepted then
        if reason == "bandit_stash_has_pending_cargo" or reason == "transfer_ownership_unknown"
            or reason == "transfer_rollback_failed" or reason == "bandit_collection_ownership_unverified" then
            ledger.done = true
        else
            state.blocked[target.mark.id] = true
        end
        releaseTarget(shared, state)
        return false, reason
    end
    ledger.items[#ledger.items + 1] = { id = receipt.id, type = receipt.type,
        memberKey = memberKey, storageId = target.mark.id, category = target.category }
    ledger.count = #ledger.items
    if ledger.count >= MAX_ITEMS then ledger.done = true end
    return true, "bandit_raid_loot_taken"
end

function Loot.matchesCargo(raid, cargo)
    for _, item in ipairs(raid.loot and raid.loot.items or {}) do
        if item.id == cargo.id and item.type == cargo.type and item.memberKey == cargo.memberKey then
            return true
        end
    end
    return false
end

local function carryingRaidCargo(camp, raid, memberKey)
    local stash = camp.bandit and camp.bandit.stash
    for _, cargo in ipairs(stash and stash.cargo or {}) do
        if cargo.memberKey == memberKey and Loot.matchesCargo(raid, cargo) then return true end
    end
    return false
end

-- Whether this member still carries items taken in the current raid. Older
-- toll cargo does not count: the camp's ordinary haul stores that later.
function Loot.carrying(camp, memberKey)
    local raid = raidFor(camp)
    return raid ~= nil and type(memberKey) == "string" and carryingRaidCargo(camp, raid, memberKey)
end

function Loot.intake(actor, camp, player, memberKey)
    local raid = raidFor(camp)
    if not raid or raid.phase ~= "returning" then return false, "bandit_raid_intake_inactive" end
    Loot.cancel(actor)
    if not carryingRaidCargo(camp, raid, memberKey) then return true, "bandit_raid_intake_complete" end
    local toll = SC.BanditToll
    if not toll or not toll.storeRaidCargo then return false, "bandit_raid_intake_waiting" end
    local _, reason = toll.storeRaidCargo(actor, camp, raid, memberKey)
    if carryingRaidCargo(camp, raid, memberKey) then return false, reason end
    return true, "bandit_raid_intake_complete"
end

return Loot
