-- SPDX-License-Identifier: MIT
LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Types = {}
SC.CombatActionTypes = Types

Types.contract = {
    anchorHook = "Adjusts spacing before checking the strike lane.",
    roomHook = "Applies a recent room hold before drawing or executing.",
    aimHook = "Prepares the selected shot or clears stale aim.",
    clearLaneHook = "Responds to a friendly blocking the selected strike.",
    withdrawalHook = "Records the accepted withdrawal and its urgency.",
    followThrough = "Updates a shove follow-up after its matching accepted reason.",
    strikeClearance = "Physical checks for lane, floor posture, and yielding.",
    id = "Stable identifier stored on an offer.",
    strike = "Checks that the contact is alive and the strike lane is clear.",
    footwork = "Uses fixed-post movement if the companion is guarding a post.",
    withdraw = "Shares retreat ownership and movement.",
    drawFirst = "Can draw the selected weapon before dispatch.",
    lane = "Lane geometry family used for a strike.",
    guardMove = "Movement request used by the guard post.",
    guardFallback = "Bound hold type used when guard footwork stays at its post.",
    executeHook = "Name of the executor supplied by Combat.",
    execute = "Bound executor, or false before Combat loads.",
    floorOfferScore = "Base score of a selected ground finisher or its movement offer.",
    floorBarrierHook = "Name of the floor obstruction check supplied by Combat.",
    floorBarrier = "Bound floor obstruction check, or false before Combat loads.",
    suppressOnRecovery = "Removed from offers during native attack recovery.",
    allowDuringRecoil = "Can still be offered while a firearm state is recovering.",
    blockedVectorHook = "Name of the blocked footwork policy, or false.",
    blockedVector = "Bound blocked footwork policy, or false when inapplicable.",
    acceptedReason = "Default accepted action reason.",
    offenseReason = "Ordinary accepted result that earns offense credit.",
    alternateOffenseReason = "Additional accepted result that earns offense credit.",
    rangedFocus = "Keeps the same firearm target during a shot or weapon service.",
    rangedSpacing = "Allows firearm spacing to replace the offer.",
    doctrineBonus = "Score adjustments keyed by combat doctrine.",
    rangedFinishWeight = "Weight applied to the current ranged finisher score.",
    claimAccess = "Roles that can strike outside their ordinary claim.",
    bindGroundedLane = "Installs this type's grounded-lane claim lookup.",
    findGroundedLane = "Finds a live grounded-lane claim relevant to this offer.",
    delaysSpacing = "Checks for a recent opposing footwork step.",
    acceptKiteWait = "Updates the waiting gap for a chosen local kiting action.",
    beforeFloorFollowUp = "Settles an unavailable floor follow-up before its attack.",
    floorFollowUp = "Native intent and accepted reasons for a floor follow-up.",
    bodyExchange = "Offered in the melee exchange with a person on a zombie body.",
}

local weaponsFree = { weapons_free = 12 }
local stealthWithdrawal = { stealth = 20 }
local supportClaim = { support = true }
local rangedClaim = { unrestricted = true }
local armedFloor = {
    request = "attack_melee", useWeapon = true,
    approachReason = "approach_melee_after_shove", hitReason = "melee_after_shove",
}
local bareFloor = {
    request = "stomp", useWeapon = false,
    approachReason = "approach_stomp_after_shove", hitReason = "stomp_after_shove",
}

local function noGroundedLane()
    return nil
end

local function keepGroundedLaneBinding()
end

local function bindGroundedLaneLookup(row, findClaim)
    row.findGroundedLane = findClaim
end

local function noSpacingDelay()
    return false
end

local function delayAfter(previous)
    return function(state, target, now)
        local guard = SC.GameplayUtil.config("combatSpacingReversalGuardMs")
        return state.lastSpacingAction == previous and state.lastSpacingTarget == target.actor
            and now - (state.lastSpacingAt or -math.huge) < guard
    end
end

local function clearKiteWait(_actor, _target, _action, state)
    state.kiteWait = nil
end

local function trackKiteWait(actor, target, action, state, now)
    if not action.localKite or action.recoveryReason then
        clearKiteWait(actor, target, action, state)
        return
    end
    local gap = math.sqrt(SC.GameplayUtil.distanceSq(actor, target))
    local waiting = state.kiteWait
    if not waiting or waiting.target ~= target or gap < waiting.distance - 0.15 then
        state.kiteWait = { target = target, at = now, distance = gap }
    end
end

local function proceedWithFollowUp()
    return false
end

local function holdGroundedFollowUp(actor, state, stop)
    state.shoveFollowUp = nil
    if not stop(actor) then return true, nil, "native_combat_stop_failed" end
    return true, true, "ground_finisher_wait"
end

local rows = {
    approach = {
        id = "approach", bodyExchange = false, strike = false, footwork = true, withdraw = false, drawFirst = true,
        lane = false, guardMove = "combat_approach", guardFallback = "hold_range", executeHook = "approach", execute = false,
        floorOfferScore = 66, floorBarrierHook = "closedFloorBarrier", floorBarrier = false,
        suppressOnRecovery = true, allowDuringRecoil = false,
        blockedVectorHook = "routeBlockedVector", blockedVector = false,
        acceptedReason = "approach", offenseReason = false, alternateOffenseReason = false,
        rangedFocus = false, rangedSpacing = false, doctrineBonus = false,
        rangedFinishWeight = 0, claimAccess = false,
        bindGroundedLane = bindGroundedLaneLookup, findGroundedLane = noGroundedLane,
        delaysSpacing = delayAfter("backstep"),
        acceptKiteWait = clearKiteWait, beforeFloorFollowUp = proceedWithFollowUp, floorFollowUp = false,
        anchorHook = "keepAttackAnchor", roomHook = "keepRoomHold", aimHook = "clearAim",
        clearLaneHook = "leaveBlockedStrike", withdrawalHook = false, followThrough = false,
        strikeClearance = false,
    },
    backstep = {
        id = "backstep", bodyExchange = true, strike = false, footwork = true, withdraw = false, drawFirst = false,
        lane = false, guardMove = "backstep", guardFallback = "hold_range", executeHook = "backstep", execute = false,
        floorOfferScore = 112, floorBarrierHook = "closedFloorBarrier", floorBarrier = false,
        suppressOnRecovery = false, allowDuringRecoil = false,
        blockedVectorHook = "rejectBlockedVector", blockedVector = false,
        acceptedReason = "backstep", offenseReason = false, alternateOffenseReason = false,
        rangedFocus = false, rangedSpacing = true, doctrineBonus = false,
        rangedFinishWeight = 0, claimAccess = false,
        bindGroundedLane = keepGroundedLaneBinding, findGroundedLane = noGroundedLane,
        delaysSpacing = noSpacingDelay,
        acceptKiteWait = clearKiteWait, beforeFloorFollowUp = proceedWithFollowUp, floorFollowUp = false,
        anchorHook = "keepChoice", roomHook = "keepChoice", aimHook = "clearAim",
        clearLaneHook = "leaveBlockedStrike", withdrawalHook = false, followThrough = false,
        strikeClearance = false,
    },
    escape = {
        id = "escape", bodyExchange = false, strike = false, footwork = false, withdraw = true, drawFirst = false,
        lane = false, guardMove = false, guardFallback = false, executeHook = "escape", execute = false,
        floorOfferScore = 112, floorBarrierHook = "closedFloorBarrier", floorBarrier = false,
        suppressOnRecovery = false, allowDuringRecoil = false,
        blockedVectorHook = false, blockedVector = false,
        acceptedReason = "escape", offenseReason = false, alternateOffenseReason = false,
        rangedFocus = false, rangedSpacing = false, doctrineBonus = false,
        rangedFinishWeight = 0, claimAccess = false,
        bindGroundedLane = keepGroundedLaneBinding, findGroundedLane = noGroundedLane,
        delaysSpacing = noSpacingDelay,
        acceptKiteWait = clearKiteWait, beforeFloorFollowUp = proceedWithFollowUp, floorFollowUp = false,
        anchorHook = "keepChoice", roomHook = "keepChoice", aimHook = "clearAim",
        clearLaneHook = "leaveBlockedStrike", withdrawalHook = "finishEscape", followThrough = false,
        strikeClearance = false,
    },
    hold_range = {
        id = "hold_range", bodyExchange = true, strike = false, footwork = false, withdraw = false, drawFirst = true,
        lane = false, guardMove = false, guardFallback = false, executeHook = "hold_range", execute = false,
        floorOfferScore = 56, floorBarrierHook = "noFloorBarrier", floorBarrier = false,
        suppressOnRecovery = false, allowDuringRecoil = false,
        blockedVectorHook = false, blockedVector = false,
        acceptedReason = "hold_range", offenseReason = false, alternateOffenseReason = false,
        rangedFocus = false, rangedSpacing = true, doctrineBonus = false,
        rangedFinishWeight = 0, claimAccess = false,
        bindGroundedLane = keepGroundedLaneBinding, findGroundedLane = noGroundedLane,
        delaysSpacing = noSpacingDelay,
        acceptKiteWait = trackKiteWait, beforeFloorFollowUp = holdGroundedFollowUp, floorFollowUp = false,
        anchorHook = "keepChoice", roomHook = "keepChoice", aimHook = "clearAim",
        clearLaneHook = "leaveBlockedStrike", withdrawalHook = false, followThrough = false,
        strikeClearance = false,
    },
    kite = {
        id = "kite", bodyExchange = false, strike = false, footwork = true, withdraw = false, drawFirst = false,
        lane = false, guardMove = "lateral_kite", guardFallback = "hold_range", executeHook = "kite", execute = false,
        floorOfferScore = 112, floorBarrierHook = "closedFloorBarrier", floorBarrier = false,
        suppressOnRecovery = false, allowDuringRecoil = false,
        blockedVectorHook = "rejectBlockedVector", blockedVector = false,
        acceptedReason = "kite", offenseReason = false, alternateOffenseReason = false,
        rangedFocus = false, rangedSpacing = false, doctrineBonus = false,
        rangedFinishWeight = 0, claimAccess = false,
        bindGroundedLane = keepGroundedLaneBinding, findGroundedLane = noGroundedLane,
        delaysSpacing = noSpacingDelay,
        acceptKiteWait = clearKiteWait, beforeFloorFollowUp = proceedWithFollowUp, floorFollowUp = false,
        anchorHook = "keepChoice", roomHook = "keepChoice", aimHook = "clearAim",
        clearLaneHook = "leaveBlockedStrike", withdrawalHook = false, followThrough = false,
        strikeClearance = false,
    },
    melee = {
        id = "melee", bodyExchange = true, strike = true, footwork = false, withdraw = false, drawFirst = true,
        lane = "melee", guardMove = false, guardFallback = false, executeHook = "melee", execute = false,
        floorOfferScore = 112, floorBarrierHook = "weaponFloorBarrier", floorBarrier = false,
        suppressOnRecovery = true, allowDuringRecoil = false,
        blockedVectorHook = false, blockedVector = false,
        acceptedReason = "melee", offenseReason = "melee", alternateOffenseReason = "anticipatory_melee",
        rangedFocus = false, rangedSpacing = false, doctrineBonus = weaponsFree,
        rangedFinishWeight = 0, claimAccess = supportClaim,
        bindGroundedLane = keepGroundedLaneBinding, findGroundedLane = noGroundedLane,
        delaysSpacing = noSpacingDelay,
        acceptKiteWait = clearKiteWait, beforeFloorFollowUp = proceedWithFollowUp, floorFollowUp = armedFloor,
        anchorHook = "keepChoice", roomHook = "keepChoice", aimHook = "clearAim",
        clearLaneHook = "redirectBlockedSwing", withdrawalHook = false, followThrough = false,
        strikeClearance = { floor = false, floorOffer = true, shove = false, uprightYield = true },
    },
    reload = {
        id = "reload", bodyExchange = false, strike = false, footwork = false, withdraw = false, drawFirst = true,
        lane = false, guardMove = false, guardFallback = false, executeHook = "reload", execute = false,
        floorOfferScore = 112, floorBarrierHook = "closedFloorBarrier", floorBarrier = false,
        suppressOnRecovery = false, allowDuringRecoil = false,
        blockedVectorHook = false, blockedVector = false,
        acceptedReason = "reload", offenseReason = false, alternateOffenseReason = false,
        rangedFocus = true, rangedSpacing = true, doctrineBonus = false,
        rangedFinishWeight = 0, claimAccess = false,
        bindGroundedLane = keepGroundedLaneBinding, findGroundedLane = noGroundedLane,
        delaysSpacing = noSpacingDelay,
        acceptKiteWait = clearKiteWait, beforeFloorFollowUp = proceedWithFollowUp, floorFollowUp = false,
        anchorHook = "keepChoice", roomHook = "keepChoice", aimHook = "clearAim",
        clearLaneHook = "leaveBlockedStrike", withdrawalHook = false, followThrough = false,
        strikeClearance = false,
    },
    retreat = {
        id = "retreat", bodyExchange = false, strike = false, footwork = false, withdraw = true, drawFirst = false,
        lane = false, guardMove = false, guardFallback = false, executeHook = "retreat", execute = false,
        floorOfferScore = 112, floorBarrierHook = "closedFloorBarrier", floorBarrier = false,
        suppressOnRecovery = false, allowDuringRecoil = false,
        blockedVectorHook = false, blockedVector = false,
        acceptedReason = "retreat", offenseReason = false, alternateOffenseReason = false,
        rangedFocus = false, rangedSpacing = false, doctrineBonus = stealthWithdrawal,
        rangedFinishWeight = 0, claimAccess = false,
        bindGroundedLane = keepGroundedLaneBinding, findGroundedLane = noGroundedLane,
        delaysSpacing = noSpacingDelay,
        acceptKiteWait = clearKiteWait, beforeFloorFollowUp = proceedWithFollowUp, floorFollowUp = false,
        anchorHook = "keepChoice", roomHook = "keepChoice", aimHook = "clearAim",
        clearLaneHook = "leaveBlockedStrike", withdrawalHook = "finishRetreat", followThrough = false,
        strikeClearance = false,
    },
    shoot = {
        id = "shoot", bodyExchange = false, strike = true, footwork = false, withdraw = false, drawFirst = true,
        lane = "ranged", guardMove = false, guardFallback = false, executeHook = "shoot", execute = false,
        floorOfferScore = 112, floorBarrierHook = "closedFloorBarrier", floorBarrier = false,
        suppressOnRecovery = true, allowDuringRecoil = false,
        blockedVectorHook = false, blockedVector = false,
        acceptedReason = "shoot", offenseReason = "shoot", alternateOffenseReason = false,
        rangedFocus = true, rangedSpacing = true, doctrineBonus = weaponsFree,
        rangedFinishWeight = 0.65, claimAccess = rangedClaim,
        bindGroundedLane = keepGroundedLaneBinding, findGroundedLane = noGroundedLane,
        delaysSpacing = noSpacingDelay,
        acceptKiteWait = clearKiteWait, beforeFloorFollowUp = proceedWithFollowUp, floorFollowUp = false,
        anchorHook = "keepChoice", roomHook = "keepChoice", aimHook = "aimAtTarget",
        clearLaneHook = "leaveBlockedStrike", withdrawalHook = false, followThrough = false,
        strikeClearance = { floor = false, floorOffer = false, shove = false, uprightYield = false },
    },
    shove = {
        id = "shove", bodyExchange = true, strike = true, footwork = false, withdraw = false, drawFirst = false,
        lane = "melee", guardMove = false, guardFallback = false, executeHook = "shove", execute = false,
        floorOfferScore = 112, floorBarrierHook = "closedFloorBarrier", floorBarrier = false,
        suppressOnRecovery = true, allowDuringRecoil = true,
        blockedVectorHook = false, blockedVector = false,
        acceptedReason = "shove", offenseReason = "shove", alternateOffenseReason = false,
        rangedFocus = false, rangedSpacing = false, doctrineBonus = false,
        rangedFinishWeight = 0, claimAccess = supportClaim,
        bindGroundedLane = keepGroundedLaneBinding, findGroundedLane = noGroundedLane,
        delaysSpacing = noSpacingDelay,
        acceptKiteWait = clearKiteWait, beforeFloorFollowUp = proceedWithFollowUp, floorFollowUp = false,
        anchorHook = "keepChoice", roomHook = "keepChoice", aimHook = "clearAim",
        clearLaneHook = "leaveBlockedStrike", withdrawalHook = false, followThrough = "startShoveFollowUp",
        strikeClearance = { floor = false, floorOffer = false, shove = true, uprightYield = true },
    },
    stomp = {
        id = "stomp", bodyExchange = true, strike = true, footwork = false, withdraw = false, drawFirst = false,
        lane = "melee", guardMove = false, guardFallback = false, executeHook = "stomp", execute = false,
        floorOfferScore = 112, floorBarrierHook = "closedFloorBarrier", floorBarrier = false,
        suppressOnRecovery = true, allowDuringRecoil = true,
        blockedVectorHook = false, blockedVector = false,
        acceptedReason = "stomp", offenseReason = "stomp", alternateOffenseReason = false,
        rangedFocus = false, rangedSpacing = false, doctrineBonus = false,
        rangedFinishWeight = 0, claimAccess = supportClaim,
        bindGroundedLane = keepGroundedLaneBinding, findGroundedLane = noGroundedLane,
        delaysSpacing = noSpacingDelay,
        acceptKiteWait = clearKiteWait, beforeFloorFollowUp = proceedWithFollowUp, floorFollowUp = bareFloor,
        anchorHook = "keepChoice", roomHook = "keepChoice", aimHook = "clearAim",
        clearLaneHook = "leaveBlockedStrike", withdrawalHook = false, followThrough = "clearShoveFollowUp",
        strikeClearance = { floor = true, floorOffer = false, shove = false, uprightYield = true },
    },
    unjam = {
        id = "unjam", bodyExchange = false, strike = false, footwork = false, withdraw = false, drawFirst = true,
        lane = false, guardMove = false, guardFallback = false, executeHook = "unjam", execute = false,
        floorOfferScore = 112, floorBarrierHook = "closedFloorBarrier", floorBarrier = false,
        suppressOnRecovery = false, allowDuringRecoil = false,
        blockedVectorHook = false, blockedVector = false,
        acceptedReason = "unjam", offenseReason = false, alternateOffenseReason = false,
        rangedFocus = true, rangedSpacing = true, doctrineBonus = false,
        rangedFinishWeight = 0, claimAccess = false,
        bindGroundedLane = keepGroundedLaneBinding, findGroundedLane = noGroundedLane,
        delaysSpacing = noSpacingDelay,
        acceptKiteWait = clearKiteWait, beforeFloorFollowUp = proceedWithFollowUp, floorFollowUp = false,
        anchorHook = "keepChoice", roomHook = "keepChoice", aimHook = "clearAim",
        clearLaneHook = "leaveBlockedStrike", withdrawalHook = false, followThrough = false,
        strikeClearance = false,
    },
}

Types.offenseReasons = {}
for _, row in pairs(rows) do
    if row.guardFallback then
        row.guardFallback = assert(rows[row.guardFallback], row.id .. " has no guard fallback")
    end
    if row.offenseReason then Types.offenseReasons[row.offenseReason] = true end
    if row.alternateOffenseReason then Types.offenseReasons[row.alternateOffenseReason] = true end
end

function Types.byId(id)
    return rows[id]
end

function Types.of(action)
    return action and rows[action.kind] or nil
end

function Types.entries()
    return pairs(rows)
end

function Types.bindGroundedLane(findClaim)
    assert(type(findClaim) == "function", "Missing grounded-lane claim lookup")
    for _, row in pairs(rows) do row.bindGroundedLane(row, findClaim) end
end

function Types.floorFollowUp(id)
    local row = rows[id]
    return row and row.floorFollowUp or bareFloor
end

function Types.bindExecutors(executors)
    for _, row in pairs(rows) do
        assert(type(executors[row.executeHook]) == "function",
            "Missing combat action executor " .. row.executeHook)
    end
    for _, row in pairs(rows) do
        row.execute = executors[row.executeHook]
    end
end

function Types.bindOfferPolicies(offers)
    for _, row in pairs(rows) do
        assert(type(offers[row.floorBarrierHook]) == "function",
            "Missing combat floor barrier check " .. row.floorBarrierHook)
        assert(not row.blockedVectorHook or type(offers[row.blockedVectorHook]) == "function",
            "Missing combat blocked-vector handler " .. tostring(row.blockedVectorHook))
    end
    for _, row in pairs(rows) do
        row.floorBarrier = offers[row.floorBarrierHook]
        row.blockedVector = row.blockedVectorHook and offers[row.blockedVectorHook] or false
    end
end

function Types.validateUpdateHooks(hooks)
    local fields = { "anchorHook", "roomHook", "aimHook", "clearLaneHook", "withdrawalHook", "followThrough" }
    for _, row in pairs(rows) do
        for _, field in ipairs(fields) do
            local name = row[field]
            assert(name == false or type(hooks[name]) == "function",
                "Missing combat update hook " .. tostring(name) .. " for " .. row.id)
        end
    end
end

return Types
