-- SPDX-License-Identifier: MIT

local SC = LivingFellows
SC.BanditEncounter = SC.BanditEncounter or {}

local Encounter = SC.BanditEncounter
local SCHEMA = 1
local CHALLENGE_MS = 3000
local DEMAND_MS = 20000
local LOST_SIGHT_MS = 6000
local TALK_RANGE = 8
local BACK_OFF_RANGE = 12
local ADVANCE_RANGE = 3
-- A player already running when first seen gets this long to stop.
local RUN_GRACE_MS = 2000
local DROP_CHECK_MS = 1000
local phases = {
    unaware = true, challenging = true, demanding = true,
    paid = true, attacking = true, grudge = true,
}
local runtime = setmetatable({}, { __mode = "k" })

local function U()
    return SC.GameplayUtil
end

local function finite(value)
    return type(value) == "number" and value == value and math.abs(value) < math.huge
end

local function worldHour()
    if type(getGameTime) == "function" then
        local ok, gameTime = pcall(getGameTime)
        if ok and gameTime then
            local value, called = U().call(gameTime, "getWorldAgeHours")
            if called and finite(value) then return value end
        end
    end
    return U().nowMs() / 3600000
end

local function clock(group)
    local state = runtime[group]
    if not state then
        local now = U().nowMs()
        state = { updatedAt = now, seenAt = now, approaches = setmetatable({}, { __mode = "k" }) }
        runtime[group] = state
    end
    return state
end

-- An add-on's standoff (SCAddonStandoff) is shaped like a camp:
-- members, bandit state and a home point. It has its own time to pay.
local function available(group)
    return type(group) == "table" and (group.archetype == "bandit_camp" or group.standoff == true)
        and group.lifecycle ~= "destroyed" and group.lifecycle ~= "dispersed"
        and type(group.bandit) == "table"
end

local function demandMs(group)
    return group.standoff == true and group.payMs or DEMAND_MS
end

local function reset(bandit)
    if bandit.demand and bandit.demand.refund then bandit.refund = bandit.demand.refund end
    local toll = SC.BanditToll
    if bandit.drop and toll and toll.forgetRuntime then toll.forgetRuntime(bandit.drop) end
    bandit.engagement = "unaware"
    bandit.challengeRemainingMs, bandit.demand = nil, nil
    bandit.paidUntilHour, bandit.grudgeUntilHour, bandit.lastContactHour = nil, nil, nil
    bandit.drop, bandit.collectionReleased = nil, nil
end

function Encounter.raidGrudge(group, hour)
    if not available(group) or not finite(hour) then return false end
    local bandit = group.bandit
    if bandit.demand or bandit.refund or (bandit.drop and not bandit.drop.settled) then return false end
    Encounter.normalize(group)
    reset(bandit)
    runtime[group] = nil
    bandit.engagement, bandit.grudgeUntilHour = "grudge", hour + 72
    return true
end

function Encounter.validate(group)
    local bandit = group and group.bandit
    if type(bandit) ~= "table" then return false, "bandit_state_missing" end
    if bandit.encounterSchema == nil then
        if bandit.engagement == "unaware" or bandit.engagement == "challenging"
            or bandit.engagement == "attacking" then return true end
        return false, "invalid_legacy_bandit_state"
    end
    if bandit.encounterSchema ~= SCHEMA or not phases[bandit.engagement]
        or not finite(bandit.demandSerial) or bandit.demandSerial < 0
        or bandit.demandSerial % 1 ~= 0 then return false, "invalid_bandit_encounter" end
    for _, key in ipairs({ "lastContactHour", "paidUntilHour", "grudgeUntilHour" }) do
        if bandit[key] ~= nil and not finite(bandit[key]) then return false, "invalid_" .. key end
    end
    if bandit.collectionReleased ~= nil and type(bandit.collectionReleased) ~= "boolean" then
        return false, "invalid_collection_release"
    end
    if bandit.engagement == "challenging" then
        if not finite(bandit.challengeRemainingMs) or bandit.challengeRemainingMs < 0
            or bandit.challengeRemainingMs > CHALLENGE_MS then return false, "invalid_challenge_clock" end
    elseif bandit.challengeRemainingMs ~= nil then
        return false, "stale_challenge_clock"
    end
    if bandit.engagement == "demanding" then
        local demand = bandit.demand
        if type(demand) ~= "table" or demand.serial ~= bandit.demandSerial or demand.serial < 1
            or not finite(demand.remainingMs) or demand.remainingMs < 0 or demand.remainingMs > demandMs(group)
            or type(demand.speakerKey) ~= "string" or demand.speakerKey == ""
            or type(demand.label) ~= "string" or demand.label == ""
            or type(demand.items) ~= "table" or #demand.items == 0 then return false, "invalid_bandit_demand" end
        if type(group.members) ~= "table" or (bandit.refund and demand.refund) then
            return false, "invalid_bandit_demand_holder"
        end
        local speakerFound = false
        for _, member in ipairs(group.members or {}) do
            if member.key == demand.speakerKey then speakerFound = true break end
        end
        if not speakerFound then return false, "bandit_demand_speaker_missing" end
    elseif bandit.demand ~= nil then
        return false, "stale_bandit_demand"
    end
    if (bandit.engagement == "paid") ~= (bandit.paidUntilHour ~= nil)
        or (bandit.engagement == "grudge") ~= (bandit.grudgeUntilHour ~= nil)
        or (bandit.engagement ~= "paid" and (bandit.drop ~= nil or bandit.collectionReleased ~= nil))
        or (bandit.collectionReleased == true and bandit.drop == nil) then
        return false, "stale_bandit_encounter_receipt"
    end
    return true
end

function Encounter.normalize(group)
    local bandit = group and group.bandit
    if type(bandit) ~= "table" then return end
    if bandit.encounterSchema ~= SCHEMA then
        local preserveAttack = bandit.engagement == "attacking"
        reset(bandit)
        if preserveAttack then
            bandit.engagement = "attacking"
            bandit.lastContactHour = finite(bandit.attackedHour) and bandit.attackedHour
                or finite(bandit.engagedHour) and bandit.engagedHour or worldHour()
        end
        bandit.encounterSchema, bandit.demandSerial = SCHEMA, 0
    end
end

function Encounter.debugSet(group, engagement)
    if not available(group) then return false, "bandit_camp_unavailable" end
    if engagement ~= "unaware" and engagement ~= "challenging" and engagement ~= "attacking" then
        return false, "invalid_bandit_engagement"
    end
    Encounter.normalize(group)
    local bandit = group.bandit
    reset(bandit)
    runtime[group] = nil
    bandit.engagement = engagement
    if engagement == "challenging" then
        bandit.challengeRemainingMs = CHALLENGE_MS
    elseif engagement == "attacking" then
        bandit.lastContactHour = worldHour()
    end
    return true, engagement
end

function Encounter.speaker(group, player, memberKey)
    if not group or not SC.Registry or type(SC.Registry.byId) ~= "function" then return nil end
    local closest, closestMember, closestDistance
    for _, member in ipairs(group.members or {}) do
        if (not memberKey or member.key == memberKey) and member.actorId
            and member.alive ~= false and not member.away and not member.departed
            and not member.surrendered and not member.banditLeaving then
            local record = SC.Registry.byId(member.actorId)
            local actor = record and record.actor
            if actor and U().isValidActor(actor) then
                if memberKey then return actor, member.key end
                local distance = player and U().distance(actor, player) or 0
                if member.role == "leader" and distance <= 24 then return actor, member.key end
                if not closest or distance < closestDistance then
                    closest, closestMember, closestDistance = actor, member.key, distance
                end
            end
        end
    end
    return closest, closestMember
end

local function say(group, actor, topic, fallback, arguments)
    if not actor then return end
    group.nextBarkAt = U().nowMs() + (U().config("factionBarkCooldownMs"))
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        SC.Dialogue.say(actor, "faction.bandit." .. topic, nil, arguments, { fallback = fallback })
    else
        local line = arguments and fallback:gsub("%%1", function() return arguments[1] end) or fallback
        U().say(actor, line)
    end
end

local function beginAttack(group, actor, topic, line)
    if group.bandit.engagement == "attacking" then return false end
    reset(group.bandit)
    group.bandit.engagement = "attacking"
    group.bandit.lastContactHour = worldHour()
    -- What turned it, for a standoff's ending: "refused" or anything else.
    clock(group).turn = topic or "attack"
    say(group, actor, topic or "attack", line or "All right. Now we do this the hard way.")
    return true
end

function Encounter.onHit(group, attacker, player, target)
    if not available(group) or not attacker then return false end
    Encounter.normalize(group)
    -- Only the bandit who was struck says it hurt. If it cannot speak, the
    -- leader calls the fight instead.
    local speaker, topic, line = Encounter.speaker(group, player), "attack", nil
    if target and U().isValidActor(target) then
        speaker, topic, line = target, "hurt", "That was your last warning."
    end
    local started = beginAttack(group, speaker, topic, line)
    group.bandit.lastContactHour = worldHour()
    return started
end

local function contactDistance(actor, player)
    if not actor or not player or not U().isValidActor(actor) or U().isDead(player)
        or not U().sameFloor(actor, player) then return nil end
    local distance = U().distance(actor, player)
    if distance <= (U().config("banditFactionAwarenessRadius"))
        and U().canSee(actor, player) then return distance end
end

-- Read contact without advancing the challenge or toll a second time.
function Encounter.hasContact(actor, player)
    return contactDistance(actor, player) ~= nil
end

local function escalates(actor, player, distance, scene)
    local now = U().nowMs()
    scene.challengedAt = scene.challengedAt or now
    local x, y = U().position(player)
    local previous = scene.approaches[actor]
    scene.approaches[actor] = { x = x, y = y, distance = distance }
    if distance <= TALK_RANGE and U().call(player, "isAiming") == true then
        local item = U().call(player, "getPrimaryHandItem") or U().call(player, "getSecondaryHandItem")
        if item and (U().instanceOf(item, "HandWeapon")
            or U().instanceOf(item, "zombie.inventory.types.HandWeapon")) then return true end
    end
    if (U().call(player, "isRunning") == true or U().call(player, "isSprinting") == true)
        and now - scene.challengedAt >= RUN_GRACE_MS then return true end
    return distance <= ADVANCE_RANGE and previous ~= nil and distance < previous.distance
        and x ~= nil and previous.x ~= nil
        and ((x - previous.x) ^ 2 + (y - previous.y) ^ 2) > 0.000001
end

local function finishPayment(group, actor, drop, empty)
    reset(group.bandit)
    group.bandit.engagement = "paid"
    group.bandit.paidUntilHour = worldHour() + 24
    group.bandit.drop = drop
    if empty then
        say(group, actor, "empty", "You got nothing worth the trouble. Keep moving.")
    else
        say(group, actor, "paid", "Leave it there. Back away slow.")
    end
end

local function demandToll(group, player, actor, key, scene)
    local toll = SC.BanditToll
    local offer = toll and toll.quote(group, player)
    if not offer then
        finishPayment(group, actor, nil, true)
        return
    end
    local bandit = group.bandit
    bandit.demandSerial = bandit.demandSerial + 1
    offer.serial, offer.remainingMs, offer.speakerKey = bandit.demandSerial, demandMs(group), key
    bandit.challengeRemainingMs, bandit.demand = nil, offer
    bandit.engagement = "demanding"
    scene.updatedAt = U().nowMs()
    say(group, actor, "demand", "Set down %1.", { offer.speech or offer.label })
end

local function updatePayment(group, player, actor, scene)
    local bandit = group.bandit
    local drop = bandit.drop
    if player and drop and drop.square and drop.settled ~= true then
        local distance = U().distance(player, drop.square)
        if not bandit.collectionReleased and distance >= BACK_OFF_RANGE then
            bandit.collectionReleased = true
        elseif bandit.collectionReleased and distance <= ADVANCE_RANGE
            and U().sameFloor(player, drop.square) then
            beginAttack(group, actor, "refused", "You came back for it. That's a refusal.")
            return
        end
        -- Picking the toll back up before the collector has it is a refusal
        -- too. An unreadable or unloaded floor proves nothing either way.
        local toll = SC.BanditToll
        local now = U().nowMs()
        if toll and type(toll.dropTakenBack) == "function" and now >= (scene.dropCheckAt or 0) then
            scene.dropCheckAt = now + DROP_CHECK_MS
            if toll.dropTakenBack(drop) == true then
                beginAttack(group, actor, "refused", "Put it back? Too late for that.")
                return
            end
        end
    end
    if worldHour() >= bandit.paidUntilHour then reset(bandit) end
end

function Encounter.lastPoint(group)
    local scene = runtime[group]
    if scene and U().nowMs() - scene.seenAt <= LOST_SIGHT_MS then return scene.lastPoint end
end

function Encounter.advance(group, actor, member, player, humanThreat, inPursuitRange)
    if not available(group) then return nil end
    Encounter.normalize(group)
    local bandit, scene = group.bandit, clock(group)
    local now = U().nowMs()
    local elapsed = math.max(0, now - scene.updatedAt)
    scene.updatedAt = now
    if bandit.refund and player and SC.BanditToll and SC.BanditToll.resumeRefund
        and now >= (scene.refundAt or 0) then
        scene.refundAt = now + 1000
        SC.BanditToll.resumeRefund(player, bandit)
    end
    local distance = contactDistance(actor, player)
    if distance then
        local x, y, z = U().position(player)
        scene.lastPoint, scene.seenAt = { x = x, y = y, z = z }, now
    end

    if bandit.engagement == "paid" then
        updatePayment(group, player, Encounter.speaker(group, player) or actor, scene)
    elseif bandit.engagement == "grudge" then
        if worldHour() >= bandit.grudgeUntilHour then
            reset(bandit)
        elseif humanThreat and humanThreat.visible and inPursuitRange then
            beginAttack(group, Encounter.speaker(group, player) or actor, "taunt", "I remember you.")
        end
    elseif bandit.engagement == "attacking" then
        local hour = worldHour()
        bandit.lastContactHour = bandit.lastContactHour or hour
        if humanThreat and humanThreat.visible and inPursuitRange then
            bandit.lastContactHour = hour
        elseif hour - bandit.lastContactHour >= 2 then
            reset(bandit)
            bandit.engagement, bandit.grudgeUntilHour = "grudge", hour + 72
        end
    end

    if bandit.engagement == "unaware" and distance then
        local speaker = Encounter.speaker(group, player) or actor
        bandit.engagement = "challenging"
        scene.challengedAt = now
        bandit.challengeRemainingMs = math.max(0, math.min(CHALLENGE_MS,
            U().config("banditFactionChallengeMs") or CHALLENGE_MS))
        if not group.standoff then SC.Factions.markDiscovered(group.id) end
        scene.approaches = setmetatable({}, { __mode = "k" })
        say(group, speaker, "challenge", "Hold it. I see you.")
        elapsed = 0
    end

    local phase = bandit.engagement
    if phase == "challenging" or phase == "demanding" then
        if distance and escalates(actor, player, distance, scene) then
            beginAttack(group, Encounter.speaker(group, player) or actor)
        elseif phase == "challenging" then
            bandit.challengeRemainingMs = math.max(0, bandit.challengeRemainingMs - elapsed)
            -- SCAddonStandoff counts active time out of sight for both phases.
            if not group.standoff and not distance and now - scene.seenAt > LOST_SIGHT_MS then
                reset(bandit)
            elseif bandit.challengeRemainingMs == 0 and distance and distance <= TALK_RANGE and member then
                local speaker = Encounter.speaker(group, player)
                if speaker == actor then demandToll(group, player, actor, member.key, scene) end
            end
        else
            bandit.demand.remainingMs = math.max(0, bandit.demand.remainingMs - elapsed)
            if bandit.demand.remainingMs == 0 then
                beginAttack(group, Encounter.speaker(group, player) or actor, "refused", "Time's up.")
            end
        end
    end
    return bandit.engagement, distance ~= nil
end

-- What turned the last attack: the beginAttack topic ("refused" for a
-- refusal, the time running out or a taken-back toll).
function Encounter.lastTurn(group)
    local state = runtime[group]
    return state and state.turn or nil
end

-- A standoff's own quiet change: stand down ("unaware") or stay hostile
-- ("attacking") without a line.
function Encounter.settle(group, engagement)
    if not available(group) or (engagement ~= "unaware" and engagement ~= "attacking") then return false end
    Encounter.normalize(group)
    reset(group.bandit)
    runtime[group] = nil
    group.bandit.engagement = engagement
    if engagement == "attacking" then group.bandit.lastContactHour = worldHour() end
    return true
end

-- A camp busy with walkers is not counting down a challenge or a toll.
function Encounter.pause(group)
    if not available(group) then return false end
    clock(group).updatedAt = U().nowMs()
    return true
end

function Encounter.tollOffer(group, player)
    if not available(group) or group.bandit.engagement ~= "demanding" then
        return nil, "bandit_no_demand"
    end
    local demand = group.bandit.demand
    local scene = clock(group)
    if not demand or demand.remainingMs <= math.max(0, U().nowMs() - scene.updatedAt) then
        return nil, "bandit_demand_expired"
    end
    local actor = Encounter.speaker(group, player, demand.speakerKey)
    local distance = contactDistance(actor, player)
    if not distance or distance > TALK_RANGE or not U().canSee(player, actor) then
        return nil, "bandit_too_far_to_pay"
    end
    return demand, actor
end

function Encounter.respond(group, player, action, serial)
    if action ~= "pay" and action ~= "refuse" then return false, "bandit_invalid_response" end
    local demand, actor = Encounter.tollOffer(group, player)
    if not demand then return false, actor end
    if demand.serial ~= serial then return false, "bandit_demand_changed" end
    if action == "refuse" then
        beginAttack(group, actor, "refused", "You had your chance.")
        return true, "bandit_toll_refused"
    end
    if escalates(actor, player, U().distance(actor, player), clock(group)) then
        beginAttack(group, actor)
        return false, "bandit_toll_refused"
    end
    if group.bandit.refund then return false, "bandit_toll_refund_pending" end
    local toll = SC.BanditToll
    if not toll then return false, "bandit_toll_unavailable" end
    local paid, receipt = toll.pay(group, player, demand)
    if not paid then return false, receipt end
    finishPayment(group, actor, receipt, false)
    return true, "bandit_toll_paid"
end

return Encounter
