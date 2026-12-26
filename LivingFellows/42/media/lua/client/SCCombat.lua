-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.Custody then require "SCCustody" end
if not SC.CombatActionTypes then require "SCCombatActionTypes" end
local Custody = SC.Custody
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end
if not SC.InventoryIndex and type(require) == "function" then
    pcall(require, "SCInventoryIndex")
end
if not SC.ZombieFacts and type(require) == "function" then
    pcall(require, "SCZombieFacts")
end
if not SC.Topology and type(require) == "function" then
    pcall(require, "SCTopology")
end
if not SC.MeleeKiting and type(require) == "function" then
    pcall(require, "SCMeleeKiting")
end

SC.Combat = SC.Combat or {}
local Combat = SC.Combat
local states = setmetatable({}, { __mode = "k" })
local weaponEquips = setmetatable({}, { __mode = "k" })
local targetClaims = setmetatable({}, { __mode = "k" })
local actorClaims = setmetatable({}, { __mode = "k" })
local groundedLaneClaims = setmetatable({}, { __mode = "k" })
local groundedLaneLoggedAt = setmetatable({}, { __mode = "k" })
local targetHealthObservations = setmetatable({}, { __mode = "k" })
local retreatPlans = {}
local lastGroupCombatBarkAt = -math.huge
local weaponSkill

local function U()
    return SC.GameplayUtil
end

local function manualEquipCustody(_, data, ctx)
    if type(data) ~= "table" or data.SC_ManualEquipFor == nil then return false end
    local actor = ctx.actor
    local owner = tostring(data.SC_ManualEquipFor) == tostring(U().idOf(actor)) and actor
        or U().resolveActor and U().resolveActor(tostring(data.SC_ManualEquipFor))
    if not owner then return true end
    local ownerData = select(1, U().call(owner, "getModData"))
    return type(ownerData) ~= "table" or (tonumber(data.SC_ManualEquipSerial) or 0)
        == (tonumber(ownerData.SC_ManualWeaponSerial) or 0)
end

if not Custody.registered("manual-equip", "SCCombat") then
    Custody.claim {
        name = "manual-equip", owner = "SCCombat", marks = { "SC_ManualEquipFor", "SC_ManualEquipSerial" },
        check = manualEquipCustody,
    }
end

local function actionSupervisor()
    return type(SC.ActionSupervisor) == "table" and SC.ActionSupervisor or nil
end

local function weaponKey(item)
    return "weapon:" .. tostring(U().itemType(item) or "unknown") .. ":" .. tostring(item)
end

local function inventoryOwns(inventory, item)
    local utility = U()
    if not inventory or not item then return false end
    if utility.inventoryContains(inventory, item) then return true end
    local child, source = item, select(1, utility.call(item, "getContainer"))
    local seen = {}
    for _ = 1, 8 do
        if not source or seen[source]
            or utility.containerContainsIdentity(source, child) ~= true then return false end
        if source == inventory then return true end
        seen[source] = true
        local bag = select(1, utility.call(source, "getContainingItem"))
        if not bag then
            -- Older providers lack native bag-parent links. Keep their fallback bounded.
            for _, candidate in ipairs(utility.inventoryItemsDeep(inventory,
                utility.config("combatInventoryScanLimit"))) do
                if candidate == item then return true end
            end
            return false
        end
        child, source = bag, select(1, utility.call(bag, "getContainer"))
    end
    return false
end

local function hasWeaponInHands(actor, item)
    local primary, known = U().call(actor, "getPrimaryHandItem")
    if not known or primary ~= item then return false end
    local secondary = select(1, U().call(actor, "getSecondaryHandItem"))
    local twoHands = select(1, U().call(item, "isTwoHandWeapon")) == true
        or select(1, U().call(item, "isRequiresEquippedBothHands")) == true
    return not twoHands and secondary ~= item or twoHands and secondary == item
end

function Combat.weaponInReach(actor, snapshot, target)
    local utility = U()
    if select(1, utility.call(actor, "getVehicle")) then return false end
    local reach = utility.config("combatMeleeDistance")
    local reachSq, sampleSq = reach * reach, (reach + 2) * (reach + 2)
    local function close(threat)
        local other = threat and threat.actor
        return other and threat.safeBarrier ~= true and threat.obstructed ~= true
            and threat.visible ~= false and (threat.posture ~= "downed" or threat.gettingUp == true)
            and (tonumber(threat.distanceSq) or 0) <= sampleSq
            and utility.sameFloor(actor, other)
            and utility.distanceSq(actor, other) <= reachSq and not utility.isGoneTarget(other)
    end
    if close(target) then return true end
    if type(snapshot) ~= "table" then return false end
    if close(snapshot.nearestThreat) or close(snapshot.humanThreat) then return true end
    for _, threat in ipairs(snapshot.threats or {}) do
        if close(threat) then return true end
    end
    return false
end

function Combat.hasWeaponEquip(actor)
    return weaponEquips[actor] ~= nil
end

function Combat.releaseWeaponEquip(actor, record, reason)
    if weaponEquips[actor] ~= record then return true, "equip_released" end
    if record.action then
        local released, why = SC.NativeCombatActions.cancelWeaponEquip(actor, record.action, reason)
        if not released then return false, why end
    end
    weaponEquips[actor] = nil
    return true, reason
end

local function equipSnapshot(actor, runtime)
    local root = U().actorState(actor, runtime)
    return root.senses and root.senses.current or root.snapshot
end

function Combat.updateWeaponEquip(actor, runtime)
    local record = weaponEquips[actor]
    if not record then return false, "equip_released" end
    local service, native = actionSupervisor(), SC.NativeCombatActions
    record.runtime = runtime or record.runtime
    if service then
        service.update(actor)
        if weaponEquips[actor] ~= record then return false, "equip_released" end
    end
    local status, reason, receipt = native.weaponEquipStatus(actor, record.action)
    if status == "active" then
        if Combat.weaponInReach(actor, equipSnapshot(actor, record.runtime) or record.options.snapshot,
            record.options.threat) then
            local released, why
            if service then released, why = service.cancel(actor, "weapon_contact", nil, true)
            else released, why = Combat.releaseWeaponEquip(actor, record, "weapon_contact") end
            return released ~= true, why or "weapon_contact"
        end
        if service and record.token then
            local progress = select(1, U().call(record.action, "getJobDelta"))
            local step = type(progress) == "number" and progress >= 0 and progress <= 1
                and math.floor(progress * 10) or 0
            service.progress(record.token, "equip:" .. tostring(step), { progress = progress })
        end
        return true, "weapon_equip_started"
    end
    weaponEquips[actor] = nil
    local verified = status == "completed" and receipt and hasWeaponInHands(actor, record.item)
    if verified and service and record.token then
        verified, reason = service.transition(record.token, "verifying", { weapon = U().itemName(record.item) })
        if verified then
            verified, reason = service.complete(record.token, "weapon_equipped", {
                weapon = U().itemName(record.item), preference = record.options.preference, native = true,
            })
        end
    end
    if not verified then
        if service and record.token and service.isCurrent(record.token) then
            service.fail(record.token, reason or "equip_not_verified")
        end
        return false, reason or "equip_not_verified"
    end
    if SC.InventoryIndex then SC.InventoryIndex.touch(actor) end
    if states[actor] then states[actor].weaponCache = nil end
    if record.options.onEquipped then pcall(record.options.onEquipped, actor, record.item) end
    return false, "weapon_equipped"
end

function Combat.startWeaponEquip(actor, item, options)
    options = type(options) == "table" and options or {}
    local utility, native, service = U(), SC.NativeCombatActions, actionSupervisor()
    if not utility.isValidActor(actor) then return false, "invalid_actor" end
    if not item then return false, "equip_weapon_missing" end
    if not SC.NativeActions or not native or not native.startWeaponEquip then return false, "weapon_equip_native_unavailable" end
    local commands = SC.Commands and SC.Commands.peek and SC.Commands.peek(actor)
    local serial = commands and commands.commandSerial
    local existing = weaponEquips[actor]
    if existing then
        if existing.item == item and existing.options.preference == options.preference
            and existing.commandSerial == serial then
            return true, "weapon_equip_started"
        end
        if options.immediateCommand ~= true then return false, "weapon_equip_busy" end
        local cancelled, why
        if service then cancelled, why = service.cancel(actor, "weapon_equip_replaced", nil, true)
        else cancelled, why = Combat.releaseWeaponEquip(actor, existing, "weapon_equip_replaced") end
        if not cancelled then return false, why end
    end
    if hasWeaponInHands(actor, item) then return true, "weapon_already_equipped" end
    if not inventoryOwns(utility.inventory(actor), item) then return false, "equip_item_not_owned" end
    if Combat.weaponInReach(actor, equipSnapshot(actor) or options.snapshot, options.threat) then
        return false, "weapon_contact"
    end
    local record = { actor = actor, item = item, options = options, commandSerial = serial }
    if service then
        local token, reason = service.begin(actor, {
            owner = "combat-loadout", action = "equip_weapon", targetKey = weaponKey(item),
            targetLabel = utility.itemName(item),
            priority = options.immediateCommand == true and service.Priority.PLAYER
                or service.Priority.COMBAT_RESCUE,
            allowedActions = { equip_weapon = true }, passengerPose = true,
            metadata = { preference = options.preference, nextAction = options.nextAction },
            onCancel = function(_, why) return Combat.releaseWeaponEquip(actor, record, why) end,
        })
        if not token then
            if service.containsDeferredStatus and service.containsDeferredStatus(reason) then
                return false, "deferred:" .. tostring(reason)
            end
            return false, reason or "equip_owner_rejected"
        end
        record.token = token
        local reserved, why = service.reserve(token, item, "weapon")
        if not reserved then service.fail(token, why); return false, why end
    end
    if not utility.stop(actor) then
        if service and record.token then service.fail(record.token, "weapon_equip_stop_refused") end
        return false, "weapon_equip_stop_refused"
    end
    weaponEquips[actor] = record
    if service and record.token then
        local expected, why = service.expectVisual(record.token, { action = "equip_weapon" })
        if expected then expected, why = service.transition(record.token, "animating") end
        if not expected then
            weaponEquips[actor] = nil
            service.fail(record.token, why)
            return false, why
        end
    end
    local function valid()
        if weaponEquips[actor] ~= record or service and not service.isCurrent(record.token) then
            return false, "equip_owner_replaced"
        end
        local current = SC.Commands and SC.Commands.peek and SC.Commands.peek(actor)
        if (current and current.commandSerial) ~= serial then return false, "command_changed" end
        if Combat.weaponInReach(actor, equipSnapshot(actor, record.runtime) or options.snapshot, options.threat) then
            return false, "weapon_contact"
        end
        if options.valid and options.valid() ~= true then return false, "equip_context_changed" end
        return true
    end
    local accepted, reason, action = native.startWeaponEquip(actor, item, {
        token = record.token, valid = valid,
        commit = function(effect)
            local eligible, why = valid()
            if not eligible then return false, why end
            if not service then return effect() end
            local verified, why = service.markVisualVerified(record.token, { action = "equip_weapon" })
            if not verified then return false, why end
            local committing, why = service.transition(record.token, "committing")
            if not committing then return false, why end
            return service.commit(record.token, effect, { weapon = utility.itemName(item), native = true })
        end,
    })
    record.action = action
    if accepted then return true, "weapon_equip_started" end
    local released = Combat.releaseWeaponEquip(actor, record, reason)
    if service and record.token and service.isCurrent(record.token) then
        if released then service.fail(record.token, reason)
        else service.cancel(actor, reason or "equip_rejected", nil, true) end
    end
    return false, reason or "equip_rejected"
end

Combat.equipWeapon = Combat.startWeaponEquip

local function stateFor(actor)
    local state = states[actor]
    if not state then
        state = {
            active = false, target = nil, lastActionAt = 0,
            motionTracks = setmetatable({}, { __mode = "k" }),
        }
        states[actor] = state
    end
    return state
end

-- Keep rejected native combat pulses visible without flooding console.txt.
-- The ordinary diagnostics throttle is keyed by actor and message, while the
-- runtime fields let the support panel explain why a drawn weapon did not
-- produce a swing on the most recent combat tick.
function Combat.noteRejection(actor, state, runtime, action, reason, target, distance, weapon)
    reason = tostring(reason or "combat_action_rejected")
    state.lastRejectedAction = action
    state.lastRejectedReason = reason
    state.lastRejectedAt = U().nowMs()
    runtime.combatRejectedAction = action
    runtime.combatRejectedReason = reason
    runtime.combatRejectedDistance = tonumber(distance)
    runtime.combatRejectedWeapon = weapon and U().itemName(weapon.item) or nil
    --[[
    "weapon=none" alone cannot distinguish the two reasons a companion fights
    bare-handed, and a playtest report of companions not using weapons could
    not be resolved from the log because of it:

      carried=0            they never acquired a weapon -- a scavenging or
                           loadout question, not a combat one
      carried>0 usable=0   they have one but nothing passed weaponUsableNow:
                           broken (condition 0), or a firearm with no ammo
                           and no reload available

    Counting is bounded by the same inventory walk combat already performs.
    ]]
    local carried, usable = Combat.weaponAvailability(actor)
    U().diagnostic("combat", actor,
        "action=" .. tostring(action or "none")
            .. " reason=" .. reason
            .. " distance=" .. string.format("%.2f", tonumber(distance) or -1)
            .. " weapon=" .. tostring(runtime.combatRejectedWeapon or "none")
            .. " carried=" .. tostring(carried) .. " usable=" .. tostring(usable)
            .. " target=" .. tostring(target and U().objectLabel(target) or "none"))
end

local function clearRejection(state, runtime)
    state.lastRejectedAction = nil
    state.lastRejectedReason = nil
    state.lastRejectedAt = nil
    runtime.combatRejectedAction = nil
    runtime.combatRejectedReason = nil
    runtime.combatRejectedDistance = nil
    runtime.combatRejectedWeapon = nil
end

local function commandState(actor)
    if SC.TaxiService and type(SC.TaxiService.canDefend) == "function"
        and SC.TaxiService.canDefend(actor) == true then
        return { combatMode = "defensive", combatDoctrine = "weapons_free",
            holdFire = false, weaponPriority = "firearm" }
    end
    local commands = SC.Commands
    if type(commands) == "table" and type(commands.peek) == "function" then
        local ok, value = pcall(commands.peek, actor)
        if ok and type(value) == "table" then
            if SC.Expedition
                and type(SC.Expedition.effectiveDoctrineFor) == "function" then
                return SC.Expedition.effectiveDoctrineFor(actor, value)
            end
            return value
        end
    end
    return {
        combatMode = "defensive",
        combatDoctrine = "close_defense",
        holdFire = false,
        weaponPriority = "best",
    }
end

local barkCooldownKeys = {
    ["combat.engage"] = "combatBarkEngageCooldownMs",
    ["combat.retreat"] = "combatBarkRetreatCooldownMs",
    ["combat.struggle"] = "combatBarkStruggleCooldownMs",
    ["combat.kill"] = "combatBarkKillCooldownMs",
}

local function canonicalCombatTopic(topic)
    for baseTopic in pairs(barkCooldownKeys) do
        if topic == baseTopic or string.sub(topic, 1, #baseTopic + 1) == baseTopic .. "." then
            return baseTopic
        end
    end
    return topic
end

local function countedCombatTopic(prefix, snapshot)
    local count = type(snapshot) == "table" and (tonumber(snapshot.threatCount)
        or #(snapshot.threats or {})) or 1
    if SC.Dialogue and type(SC.Dialogue.threatTopic) == "function" then
        return SC.Dialogue.threatTopic(prefix, count)
    end
    return prefix
end

local function emitCombatVoiceSound(actor)
    -- A combat line is not cosmetic silence: nearby actors can hear it and the
    -- game receives the same modest world-sound event whether the line is the
    -- generic retreat bark or WP-A's more specific refusal explanation.
    local x, y, z = U().position(actor)
    if x and SC.Senses and type(SC.Senses.hear) == "function" then
        pcall(SC.Senses.hear, actor, x, y, z,
            U().config("combatBarkSoundRadius"), 10, "companion_combat_bark")
    end
    if x and type(addSound) == "function" then
        pcall(addSound, actor, x, y, z, U().config("combatBarkSoundRadius"), 10)
    end
end

local function commitCombatBark(actor, state, cooldownTopic, now)
    state.combatBarkAt = state.combatBarkAt or {}
    state.lastCombatBarkAt = now
    state.combatBarkAt[cooldownTopic] = now
    lastGroupCombatBarkAt = now
    emitCombatVoiceSound(actor)
end

local function emitCombatBark(actor, state, commands, topic, now, survivalCritical,
    speechOptions)
    if commands.combatDoctrine == "stealth" and survivalCritical ~= true then
        return false, "combat_bark_stealth_suppressed"
    end
    state.combatBarkAt = state.combatBarkAt or {}
    local cooldownTopic = canonicalCombatTopic(topic)
    local actorGap = survivalCritical == true
        and (U().config("combatBarkCriticalActorGapMs"))
        or (U().config("combatBarkActorGapMs"))
    if now - (tonumber(state.lastCombatBarkAt) or -math.huge) < actorGap then
        return false, "combat_bark_actor_cooldown"
    end
    if SC.Dialogue and type(SC.Dialogue.lastSpokenAt) == "function" then
        local spokenAt = SC.Dialogue.lastSpokenAt(actor)
        if now - spokenAt < actorGap then return false, "combat_bark_speech_cooldown" end
    end
    local groupGap = survivalCritical == true
        and (U().config("combatBarkCriticalGroupGapMs"))
        or (U().config("combatBarkGroupGapMs"))
    if now - lastGroupCombatBarkAt < groupGap then
        return false, "combat_bark_group_cooldown"
    end
    local cooldownKey = barkCooldownKeys[cooldownTopic]
    local cooldown = 15000
    if cooldownKey then cooldown = U().config(cooldownKey) end
    if now - (tonumber(state.combatBarkAt[cooldownTopic]) or -math.huge) < cooldown then
        return false, "combat_bark_topic_cooldown"
    end
    if not SC.Dialogue or type(SC.Dialogue.say) ~= "function" then
        return false, "combat_bark_dialogue_unavailable"
    end
    speechOptions = type(speechOptions) == "table" and speechOptions or {}
    local spoken = SC.Dialogue.say(actor, topic, nil, nil, {
        state = commands,
        recentLimit = U().config("combatBarkRecentLimit"),
        salt = tostring(now),
        includeRegisters = speechOptions.includeRegisters,
    })
    if spoken ~= true then return false, "combat_bark_rejected" end
    commitCombatBark(actor, state, cooldownTopic, now)
    return true, "combat_bark_spoken"
end

-- Drop this actor's engagement lease(s) when it abandons a target, so the longer
-- lease (review 4.4) does not keep deterring the rest of the squad from a target
-- its owner has left. Only the owner can release its own claim. releaseActorClaims
-- is keyed on ownership, not on engagementTarget, because a claim can be taken on a
-- committed action whose engagement bookkeeping did not run.
local function combatCohortKey(actor, player)
    local commands = commandState(actor)
    if commands.recruited == true then
        local expedition = SC.Expedition
        local away = expedition and type(expedition.isMember) == "function"
            and expedition.isMember(actor) == true or false
        return "party:" .. tostring(U().idOf(player or actor))
            .. ":" .. (away and "expedition" or "home")
    end
    if SC.Factions and type(SC.Factions.affiliation) == "function" then
        local ok, affiliation = pcall(SC.Factions.affiliation, actor)
        if ok and type(affiliation) == "table" and affiliation.factionId then
            return "faction:" .. tostring(affiliation.factionId)
        end
    end
    if player ~= nil then return "party:" .. tostring(U().idOf(player)) end
    return "actor:" .. tostring(U().idOf(actor))
end

local function releaseClaim(target, actor)
    local container = target and targetClaims[target] or nil
    if type(container) == "table" and type(container.cohorts) == "table" then
        for cohort, claim in pairs(container.cohorts) do
            local changed = false
            for _, role in ipairs({ "primary", "support" }) do
                if claim[role] and claim[role].actor == actor then
                    claim[role] = nil
                    changed = true
                end
            end
            if changed and claim.primary == nil and claim.support == nil then
                container.cohorts[cohort] = nil
            end
        end
    end
    local reverse = actorClaims[actor]
    if reverse and reverse.target == target then actorClaims[actor] = nil end
end

local function releaseActorClaims(actor)
    if actor == nil then return end
    local reverse = actorClaims[actor]
    if reverse then releaseClaim(reverse.target, actor) end
end

local function clearEngagement(state, actor)
    releaseActorClaims(actor)
    state.engagementTarget = nil
    state.engagementStartedAt = nil
    state.engagementActionCount = 0
    state.engagementAnnounced = false
    state.struggleAnnounced = false
    state.forwardRetreatTarget, state.forwardRetreatUntil = nil, nil
    state.cornerEscapeProbe, state.retreatGoalKey = nil, nil
    state.retreatBlockedKey, state.retreatBlockedUntil = nil, nil
end

local function prepareEngagement(state, actor, target, now)
    if state.engagementTarget == target then return end
    if state.engagementTarget ~= nil then releaseClaim(state.engagementTarget, actor) end
    state.engagementTarget = target
    state.engagementStartedAt = now
    state.engagementActionCount = 0
    state.engagementAnnounced = false
    state.struggleAnnounced = false
end

-- Combat has only ever written to the log when something went wrong, so a
-- companion that swung and a companion that never tried looked identical
-- afterwards -- which is exactly the question a death raises. These two say
-- what combat decided and what it had to decide with.
function Combat.reportEngagement(actor, outcome, candidates, nearest, weaponItem, detail)
    local utility = U()
    local band = ""
    if weaponItem ~= nil then
        local acceptMin, acceptMax = Combat.meleeRange(actor, weaponItem)
        if acceptMin ~= nil and acceptMax ~= nil then
            band = string.format(" band=%.2f-%.2f", acceptMin, acceptMax)
        end
    end
    utility.diagnostic("combat-engage", actor,
        "outcome=" .. tostring(outcome)
        .. " candidates=" .. tostring(tonumber(candidates) or 0)
        .. " nearest=" .. (tonumber(nearest) and string.format("%.2f", nearest) or "none")
        .. " weapon=" .. (weaponItem ~= nil and tostring(utility.itemType(weaponItem)) or "none")
        .. band
        .. (detail ~= nil and (" " .. tostring(detail)) or ""))
end

-- Nearest candidate by real distance, not by score: the point of the record is
-- to say how close the thing combat declined to hit actually was.
function Combat.nearestCandidateDistance(scored)
    local nearest
    for _, candidate in ipairs(type(scored) == "table" and scored or {}) do
        local squared = tonumber(type(candidate) == "table" and candidate.distanceSq) or nil
        if squared ~= nil and squared >= 0 and (nearest == nil or squared < nearest) then
            nearest = squared
        end
    end
    return nearest ~= nil and math.sqrt(nearest) or nil
end

local function recordOffensiveAction(actor, state, commands, target, now, announceEngage, snapshot)
    if target == nil then return end
    Combat.reportEngagement(actor, "attacking", 1, nil,
        type(state) == "table" and type(state.weaponCache) == "table"
            and state.weaponCache.item or nil,
        "actions=" .. tostring((tonumber(state.engagementActionCount) or 0) + 1))
    prepareEngagement(state, actor, target, now)
    state.engagementActionCount = (tonumber(state.engagementActionCount) or 0) + 1
    state.lastOffensiveTarget = target
    state.lastOffensiveAt = now
    -- Alarm observation must survive kill-credit and no-target cleanup.
    state.lastAcceptedOffenseAt = now
    local designation = type(commands) == "table" and commands.targetDesignation or nil
    if type(designation) == "table" and designation.mode == "focus"
        and designation.pushed == true and designation.actor == target
        and now < (tonumber(designation.untilAt) or 0)
        and state.pushResolvedSerial ~= designation.serial
        and (type(state.pushEpisode) ~= "table"
            or state.pushEpisode.serial ~= designation.serial) then
        state.pushEpisode = {
            serial = designation.serial,
            target = target,
            healthAt = U().nativeHealth(actor),
            expires = now + math.max(1000,
                U().config("combatPushOutcomeWindowMs")),
        }
    end

    if announceEngage == true and state.engagementAnnounced ~= true then
        state.engagementAnnounced = true
        emitCombatBark(actor, state, commands,
            countedCombatTopic("combat.engage", snapshot), now, false)
    end
    local actionMinimum = U().config("combatBarkStruggleActionCount")
    local timeMinimum = U().config("combatBarkStruggleDelayMs")
    if state.struggleAnnounced ~= true
        and state.engagementActionCount >= actionMinimum
        and now - (tonumber(state.engagementStartedAt) or now) >= timeMinimum then
        local spoken, barkReason = emitCombatBark(
            actor, state, commands, "combat.struggle", now, false)
        -- A temporary actor/group gate may clear during the same prolonged
        -- fight, so retry on a later accepted attack. Stealth suppression is
        -- policy, not timing, and should not be probed on every combat tick.
        if spoken == true or barkReason == "combat_bark_stealth_suppressed" then
            state.struggleAnnounced = true
        end
    end
end

local function finishPushEpisode(actor, state, commands, outcome, now)
    local episode = type(state) == "table" and state.pushEpisode or nil
    if type(episode) ~= "table" then return false end
    state.pushEpisode = nil
    state.pushResolvedSerial = episode.serial
    if outcome == "success" and SC.Relationship
        and type(SC.Relationship.noteEvent) == "function" then
        SC.Relationship.noteEvent(commands, "combat_push_succeeded", {
            at = now, bond = 3, morale = 2, stress = -3,
            counter = "combatPushSuccesses",
        })
    elseif outcome == "injury" and SC.Relationship
        and type(SC.Relationship.noteEvent) == "function" then
        SC.Relationship.noteEvent(commands, "combat_push_injury", {
            at = now, trust = -5, bond = -1, morale = -4, stress = 10,
            counter = "combatPushInjuries",
        })
    else
        return true
    end
    if SC.Commands and type(SC.Commands.persist) == "function" then
        pcall(SC.Commands.persist, actor)
    end
    return true
end

local function resolvePushInjuryOrExpiry(actor, state, commands, now, allowExpiry)
    local episode = type(state) == "table" and state.pushEpisode or nil
    if type(episode) ~= "table" then return false end
    local loss = (tonumber(episode.healthAt) or U().nativeHealth(actor))
        - U().nativeHealth(actor)
    if loss >= (U().config("combatPushInjuryHealthLoss")) then
        return finishPushEpisode(actor, state, commands, "injury", now)
    end
    if allowExpiry == true and now >= (tonumber(episode.expires) or 0) then
        return finishPushEpisode(actor, state, commands, "expired", now)
    end
    return false
end

local function enterRetreat(actor, state, commands, now, survivalCritical, snapshot)
    if state.retreating == true then return end
    state.retreating = true
    emitCombatBark(actor, state, commands,
        countedCombatTopic("combat.retreat", snapshot), now, survivalCritical)
end

local function noteForwardRetreat(state, target, now, accepted, reason)
    if accepted and target and target.actor and reason ~= "breakout_shove"
        and reason ~= "arrived" then
        state.forwardRetreatTarget = target.actor
        state.forwardRetreatUntil = now + (U().config("combatForwardRetreatFacingMs"))
    end
end

local function spacingFacesTarget(state, target, now)
    -- Repositioning after a forward escape keeps the forward walk blend for a
    -- short quiet interval. This changes only facing/gait: selection, vectors,
    -- collision and attacks are never delayed to complete a movement stride.
    return state.forwardRetreatTarget ~= target
        or now >= (state.forwardRetreatUntil or 0)
end

local function safeForAftermathRegister(state, snapshot, killedTarget, now)
    if type(state.overrun) == "table" and state.overrun.overrun == true then return false end
    if (tonumber(state.retreatUntil) or -math.huge) > now then return false end
    if type(snapshot) ~= "table" or type(snapshot.threats) ~= "table" then return false end
    for index = 1, math.min(#snapshot.threats, 32) do
        local threat = snapshot.threats[index]
        local candidate = type(threat) == "table" and threat.actor or nil
        if candidate ~= nil and candidate ~= killedTarget and not U().isGoneTarget(candidate) then
            return false
        end
    end
    local playerDanger = type(snapshot.player) == "table"
        and tonumber(snapshot.player.danger) or 0
    if playerDanger > 0 then return false end
    if #snapshot.threats == 0 and ((tonumber(snapshot.immediateCount) or 0) > 0
        or (tonumber(snapshot.pressure) or 0) > 0) then return false end
    return true
end

local function confirmRecentKill(actor, state, commands, now, snapshot)
    local target = state.lastOffensiveTarget
    if target == nil then return false, "no_recent_offense" end
    local attackedAt = tonumber(state.lastOffensiveAt) or -math.huge
    local creditWindow = U().config("combatBarkKillCreditMs")
    if not U().isGoneTarget(target) then
        if now - attackedAt > creditWindow then
            state.lastOffensiveTarget = nil
            state.lastOffensiveAt = nil
        end
        return false, "target_still_alive"
    end
    local credited = now - attackedAt <= creditWindow
    state.lastOffensiveTarget = nil
    state.lastOffensiveAt = nil
    if state.engagementTarget == target then clearEngagement(state, actor) end
    if credited and state.lastConfirmedKill ~= target then
        state.lastConfirmedKill = target
        if type(state.pushEpisode) == "table" and state.pushEpisode.target == target then
            finishPushEpisode(actor, state, commands, "success", now)
        end
        emitCombatBark(actor, state, commands, "combat.kill", now, false, {
            includeRegisters = safeForAftermathRegister(state, snapshot, target, now),
        })
        if SC.Tales and type(SC.Tales.noteKill) == "function" then
            pcall(SC.Tales.noteKill, actor, target, now)
        end
        return true, "recent_kill_confirmed"
    end
    return false, credited and "kill_already_confirmed" or "kill_credit_expired"
end

local function consumeCombatEvents(actor, state)
    if SC.NativeActions and type(SC.NativeActions.pollCombatEvents) == "function" then
        local _, eventReason, evidence = SC.NativeActions.pollCombatEvents(actor)
        if type(evidence) == "table" then
            state = state or stateFor(actor)
            state.lastCombatEvidence = evidence
            state.lastCombatEvidenceReason = eventReason
            state.lastCombatEvidenceAt = U().nowMs()
            if SC.StairCombat then SC.StairCombat.observe(actor, state, evidence, state.lastCombatEvidenceAt) end
            if evidence.anticipatorySwing == true then
                state.postSwingBackstepUntil = state.lastCombatEvidenceAt + 900
                state.attackAnchor = nil
            end
            if evidence.result == "no_effect" then
                state.noEffectCollisions = state.noEffectTarget == evidence.target
                    and (state.noEffectCollisions or 0) + 1 or 1
                state.noEffectTarget = evidence.target
            elseif evidence.result == "landed" then
                -- A successful first hit on B must not inherit failures from A.
                state.noEffectCollisions = 0
                state.noEffectTarget = evidence.target
                -- Preserve the pre-hit health before the next targeting pulse.
                -- Otherwise the first observation of a wounded zombie becomes
                -- its apparent maximum and nobody recognizes it as finishable.
                if evidence.target ~= nil then
                    local before = tonumber(evidence.healthBefore)
                    local after = tonumber(evidence.healthAfter)
                    if before and after and before > 0 and after >= 0 then
                        local observed = targetHealthObservations[evidence.target]
                            or { nextAt = -math.huge }
                        observed.maximum = math.max(
                            tonumber(observed.maximum) or before, before)
                        observed.health = after
                        observed.nextAt = -math.huge
                        targetHealthObservations[evidence.target] = observed
                    end
                end
            end
            if evidence.floorAttack == true and evidence.action == "attack_melee"
                and evidence.target ~= nil then
                state.floorWeaponFailures = state.floorWeaponFailures
                    or setmetatable({}, { __mode = "k" })
                if evidence.result == "landed" then
                    state.floorWeaponFailures[evidence.target] = nil
                elseif evidence.result == "no_effect" or evidence.result == "aborted" then
                    local prior = state.floorWeaponFailures[evidence.target]
                    local sameWeapon = type(prior) == "table"
                        and prior.weapon == evidence.weapon
                    state.floorWeaponFailures[evidence.target] = {
                        weapon = evidence.weapon,
                        count = sameWeapon and (tonumber(prior.count) or 0) + 1 or 1,
                        at = U().nowMs(),
                    }
                end
            end
        end
    end
    return state
end

-- Native collision evidence is independent of which decision wins next. Consume
-- it even when a swing lease or a vanished threat prevents Combat.update, then
-- confirm a kill after the single collision-owned effect has been committed.
function Combat.observe(actor, runtime)
    if not U() or not U().isValidActor(actor) then return false, "invalid_actor" end
    local state = consumeCombatEvents(actor, states[actor])
    if type(state) ~= "table" then return false, "no_combat_history" end
    local rootRuntime = type(runtime) == "table" and runtime
        or (type(U().peekActorState) == "function" and U().peekActorState(actor)) or nil
    local snapshot = type(rootRuntime) == "table" and type(rootRuntime.senses) == "table"
        and rootRuntime.senses.current or type(rootRuntime) == "table" and rootRuntime.snapshot or nil
    return confirmRecentKill(actor, state, commandState(actor), U().nowMs(), snapshot)
end

local function cohortClaim(target, cohort, now)
    local container = target and targetClaims[target] or nil
    local claim = type(container) == "table" and type(container.cohorts) == "table"
        and container.cohorts[cohort] or nil
    if type(claim) ~= "table" then return nil end
    for _, role in ipairs({ "primary", "support" }) do
        local value = claim[role]
        if value and ((tonumber(value.untilAt) or 0) <= now or U().isDead(value.actor)
            or U().isDead(target)) then
            local reverse = value.actor and actorClaims[value.actor] or nil
            if reverse and reverse.target == target and reverse.cohort == cohort then
                actorClaims[value.actor] = nil
            end
            claim[role] = nil
        end
    end
    if claim.primary == nil and claim.support ~= nil then
        claim.primary, claim.support = claim.support, nil
        local promoted = actorClaims[claim.primary.actor]
        if promoted and promoted.target == target and promoted.cohort == cohort then
            promoted.role = "primary"
        end
    end
    if claim.primary == nil and claim.support == nil then
        container.cohorts[cohort] = nil
        return nil
    end
    return claim
end

local function activeClaim(target, actor, now, cohort)
    local claim = cohortClaim(target, cohort or combatCohortKey(actor), now)
    if not claim then return nil end
    if claim.primary and claim.primary.actor ~= actor then return claim.primary end
    if claim.support and claim.support.actor ~= actor then return claim.support end
    return nil
end

-- Combat engagement lease (review 4.4). A brief claim (~450ms) expired between an
-- actor's combat decisions once a party grew, so companions oscillated targets:
-- the claim lapsed, a peer grabbed the same zombie, then the original owner
-- re-claimed it, and so on. The lease now spans the worst-case revisit latency
-- (~2s) and is refreshed on every offensive action against the target, so a
-- committed attacker holds its target while it is engaging and alive, and the
-- lease is released the moment the owner switches away, disengages, or dies.
-- Whoever else holds a live claim on this target for the same cohort. Used to
-- work out which side of the zombie is already taken.
function Combat.claimPartner(target, actor, now)
    if target == nil or actor == nil then return nil, nil end
    local mine = actorClaims[actor]
    if type(mine) ~= "table" or mine.target ~= target then return nil, nil end
    local claim = cohortClaim(target, mine.cohort, now or U().nowMs())
    if type(claim) ~= "table" then return nil, mine.role end
    for _, role in ipairs({ "primary", "support" }) do
        local holder = claim[role]
        if type(holder) == "table" and holder.actor ~= nil and holder.actor ~= actor then
            return holder.actor, mine.role
        end
    end
    return nil, mine.role
end

local function engagementPeers(target, actor, now, spacing)
    local mine = actorClaims[actor]
    if not mine or mine.target ~= target then return {}, nil end
    local claim = cohortClaim(target, mine.cohort, now or U().nowMs())
    local peers = {}
    local reach = math.max(1.6, (tonumber(spacing) or 0) + 0.9)
    for _, role in ipairs({ "primary", "support" }) do
        local holder = claim and claim[role]
        local peer = holder and holder.actor
        if peer and peer ~= actor and U().sameFloor(actor, peer)
            and U().distanceSq(peer, target) <= reach * reach then
            peers[#peers + 1] = peer
        end
    end
    return peers, mine.role
end

local function angleGap(left, right)
    local gap = math.abs(left - right) % (math.pi * 2)
    return gap > math.pi and math.pi * 2 - gap or gap
end

-- A doorway, a corner or a corridor offers exactly one place to stand and
-- swing. When the far side is not reachable there is no second position to take
-- -- and walking in anyway put two companions on the same tile, where they
-- shoulder each other and neither can act, with the zombie free to bite either.
-- The second attacker holds off instead and keeps its own line of retreat.
local function crowdedEngagementLane(actor, targetActor, spacing, now)
    local utility = U()
    if actor == nil or targetActor == nil then return false end
    local peers, role = engagementPeers(targetActor, actor, now, spacing)
    if #peers == 0 or role == "primary" then return false end
    -- Already standing apart from every committed attacker: the reserve has a
    -- usable third lane and should close in instead of waiting for a bite.
    local ax, ay = utility.position(actor)
    local tx, ty = utility.position(targetActor)
    if ax == nil or tx == nil then return false end
    -- A companion several tiles away is not crowding a swing yet. Let it
    -- close before deciding whether the final approach shares a blocked lane.
    local crowdRadius = math.max(1.7, (tonumber(spacing) or 0) + 0.6)
    if (ax - tx) ^ 2 + (ay - ty) ^ 2 > crowdRadius * crowdRadius then
        return false
    end
    local mine = math.atan2(ay - ty, ax - tx)
    local minimum = math.rad(math.max(15, math.min(180,
        utility.config("combatFlankSeparationDegrees"))))
    for _, peer in ipairs(peers) do
        local px, py = utility.position(peer)
        if px and angleGap(mine, math.atan2(py - ty, px - tx)) < minimum then
            return true
        end
    end
    return false
end

function Combat.shouldYieldEngagement(actor, targetActor, spacing, now, snapshot)
    local _, _, yield = Combat.engagementPlan(actor, targetActor, spacing, now, snapshot)
    return yield
end

-- Two companions sent at the same zombie both walked at its centre tile, so
-- they arrived in the same place, shouldered each other and staggered out of
-- their own swings -- neither landing a hit. Stand them on different sides
-- instead. The first to commit keeps the line it already had; a second attacker
-- takes the far side, and only if the ground to it is provably open, so nobody
-- crosses unproven space to flank.
function Combat.engagementAim(actor, targetActor, spacing, now, snapshot)
    local utility = U()
    if actor == nil or targetActor == nil then return nil end
    local ax, ay = utility.position(actor)
    local tx, ty, tz = utility.position(targetActor)
    if ax == nil or tx == nil then return nil end
    spacing = tonumber(spacing) or 0
    if spacing <= 0 then return nil end

    local peers, role = engagementPeers(targetActor, actor, now, spacing)
    -- The committed attacker does not move aside for the newcomers.
    if #peers == 0 or role == "primary" then return nil end
    local mine = math.atan2(ay - ty, ax - tx)
    local minimum = math.rad(math.max(15, math.min(180,
        utility.config("combatFlankSeparationDegrees"))))
    local bearings, separated = {}, true
    for _, peer in ipairs(peers) do
        local px, py = utility.position(peer)
        if px then
            local bearing = math.atan2(py - ty, px - tx)
            bearings[#bearings + 1] = bearing
            if angleGap(mine, bearing) < minimum then separated = false end
        end
    end
    if separated or #bearings == 0 then return nil end
    if SC.Navigation == nil or type(SC.Navigation.openSegment) ~= "function" then return nil end
    -- One holder prefers the opposite side. With two holders, try each open
    -- quadrant; no third companion is sent to the supporter's occupied flank.
    local candidates = {}
    if #bearings == 1 then
        local opposite = bearings[1] + math.pi
        local x = tx + math.cos(opposite) * spacing
        local y = ty + math.sin(opposite) * spacing
        if role == "support" and ((snapshot and SC.CombatSquad
            and SC.CombatSquad.safePosition(actor, targetActor, x, y, tz,
                snapshot, now)) or ((not snapshot or not SC.CombatSquad)
                    and SC.Navigation.openSegment(actor, x, y, tz))) then
            return x, y
        end
        candidates[1] = opposite
    end
    for step = 1, 8 do
        candidates[#candidates + 1] = mine + step * math.pi / 4
    end
    local bestX, bestY, bestDistance
    for _, bearing in ipairs(candidates) do
        local clear = true
        for _, occupied in ipairs(bearings) do
            if angleGap(bearing, occupied) < minimum then clear = false; break end
        end
        if clear then
            local x = tx + math.cos(bearing) * spacing
            local y = ty + math.sin(bearing) * spacing
            local safe = snapshot and SC.CombatSquad
                and SC.CombatSquad.safePosition(actor, targetActor, x, y, tz,
                    snapshot, now)
                or ((not snapshot or not SC.CombatSquad)
                    and SC.Navigation.openSegment(actor, x, y, tz))
            if safe then
                local distance = (x - ax) ^ 2 + (y - ay) ^ 2
                if bestDistance == nil or distance < bestDistance then
                    bestX, bestY, bestDistance = x, y, distance
                end
            end
        end
    end
    return bestX, bestY
end

-- Use one route-proof pass for both the yield decision and the movement.
-- Repeating it can exhaust the shared frame budget after proving a flank,
-- then send the fighter along its old centre vector into the lane holder.
function Combat.engagementPlan(actor, targetActor, spacing, now, snapshot)
    local x, y = Combat.engagementAim(actor, targetActor, spacing, now, snapshot)
    return x, y, x == nil and crowdedEngagementLane(actor, targetActor, spacing, now)
end

local claimTarget = (function()
    local function chooseRole(target, actor, cohort, claim, requestedRole, distance)
        local reverse = actorClaims[actor]
        local role = requestedRole or (reverse and reverse.target == target
            and reverse.cohort == cohort and reverse.role or nil)
        if role ~= "primary" and role ~= "support" then
            if claim.primary == nil or claim.primary.actor == actor then role = "primary"
            elseif claim.support == nil or claim.support.actor == actor then role = "support"
            else role = "reserve" end
        end
        if role == "primary" and claim.primary and claim.primary.actor ~= actor then
            local old = claim.primary
            local advantage = (tonumber(old.distance) or math.huge) - (tonumber(distance) or math.huge)
            local committed = old.phase == "attack" or old.phase == "committed"
                or old.phase == "aim" or old.phase == "aiming"
            if committed or advantage < (U().config("combatTargetPrimaryChallengeDistance")) then
                role = claim.support == nil and "support" or "reserve"
            else
                actorClaims[old.actor] = nil
            end
        end
        return role
    end

    local function assignSlot(claim, actor, role, now, phase, distance)
        -- A promoted support may still request its old slot. Clear its other
        -- slot before renewing so one actor never holds both.
        for _, other in ipairs({ "primary", "support" }) do
            if other ~= role and claim[other] ~= nil and claim[other].actor == actor then
                claim[other] = nil
            end
        end
        local previous = claim[role]
        if previous and previous.actor ~= actor then actorClaims[previous.actor] = nil end
        claim[role] = {
            actor = actor,
            untilAt = now + (U().config("combatEngagementLeaseMs")),
            phase = phase or "tracking",
            distance = distance,
        }
    end

    local function claimTarget(target, actor, now, cohort, requestedRole, phase, distance)
        if target == nil then return nil end
        cohort = cohort or (stateFor(actor).cohortKey) or combatCohortKey(actor)
        local container = targetClaims[target]
        if type(container) ~= "table" or type(container.cohorts) ~= "table" then
            container = { cohorts = {} }
            targetClaims[target] = container
        end
        local claim = cohortClaim(target, cohort, now)
        if not claim then
            claim = {}
            container.cohorts[cohort] = claim
        end

        local current = actorClaims[actor]
        if current and (current.target ~= target or current.cohort ~= cohort) then
            releaseClaim(current.target, actor)
        end
        local role = chooseRole(target, actor, cohort, claim, requestedRole, distance)
        if role ~= "reserve" then assignSlot(claim, actor, role, now, phase, distance) end
        actorClaims[actor] = { target = target, cohort = cohort, role = role }
        return role, claim
    end
    return claimTarget
end)()

Combat._claimTargetForTests = function(...) return claimTarget(...) end

local function boolCall(value, methodName, ...)
    local result, ok = U().call(value, methodName, ...)
    return ok and result == true
end

local function groundedTarget(target)
    local facts = SC.ZombieFacts and SC.ZombieFacts.get(target)
    if facts and facts.zombie then
        return facts.posture == "crawler" or facts.posture == "downed"
    end
    return boolCall(target, "isOnFloor") or boolCall(target, "isProne")
        or boolCall(target, "isCrawling")
end

-- A prone zombie's model can fail the character-to-character CanSee check
-- while its occupied square is plainly visible. A very near floor target may
-- use square LOS instead; the strike barrier and native floor hit still decide
-- whether an actual attack can connect.
local function canSeeCombatTarget(actor, target, targetSquare, distanceSq)
    local utility = U()
    if utility.canSee(actor, target) then return true end
    local reach = utility.config("combatStompPursuitDistance")
    return groundedTarget(target) and targetSquare ~= nil
        and (distanceSq or utility.distanceSq(actor, target)) <= reach * reach
        and utility.sameFloor(actor, target)
        and utility.canSee(actor, targetSquare)
end

Combat._canSeeCombatTargetForTests = canSeeCombatTarget

-- A native player swing owns locomotion until its animation exits. Re-running
-- spacing utility during that window made the companion submit approach and
-- backstep pulses that the actor correctly rejected as movement_locked. Apart
-- from noisy logs, the next accepted pulse could reverse the previous one and
-- create the observed approach/backstep loop. Treat the swing as a short action
-- lease, just as keyboard input is ignored while a normal player's attack plays.
local function attackInProgress(actor)
    if boolCall(actor, "isAttackStarted")
        or boolCall(actor, "isPerformingAttackAnimation")
        or boolCall(actor, "isPerformingShoveAnimation")
        or boolCall(actor, "isPerformingStompAnimation") then return true end
    local stateName, stateOk = U().call(actor, "getCompanionActionStateName")
    if not stateOk or stateName == nil then return false end
    local lower = string.lower(tostring(stateName))
    return string.find(lower, "melee", 1, true) ~= nil
        or string.find(lower, "attack", 1, true) ~= nil
        or string.find(lower, "shove", 1, true) ~= nil
        or string.find(lower, "stomp", 1, true) ~= nil
end

local function numberCall(value, methodName, fallback, ...)
    local result, ok = U().call(value, methodName, ...)
    if ok and type(result) == "number" and result == result
        and math.abs(result) < math.huge then return result end
    return fallback or 0
end

local function weaponRecord(item)
    local utility = U()
    if not item then return nil end
    -- A diarist's own pencil is technically a HandWeapon; it is never a weapon
    -- choice. hasModData() first: getModData() would allocate a table per item.
    local hasData, hasDataOk = utility.call(item, "hasModData")
    if (not hasDataOk or hasData == true) and SC.PersonalItems
        and type(SC.PersonalItems.personalRecord) == "function" then
        local personal = SC.PersonalItems.personalRecord(item)
        if personal and personal.kind == "writing_implement" then return nil end
    end
    local categoryValue = select(1, utility.call(item, "getCategory"))
    local isWeapon = utility.instanceOf(item, "HandWeapon")
        or utility.instanceOf(item, "zombie.inventory.types.HandWeapon")
        or (tostring(categoryValue or "") == "Weapon"
            and utility.hasMethod(item, "getMaxDamage"))
    if not isWeapon then return nil end
    local ranged = boolCall(item, "isRanged")
    local jammed = ranged and boolCall(item, "isJammed") or false
    local condition = numberCall(item, "getCondition", 0)
    local conditionMax = math.max(1, numberCall(item, "getConditionMax", 100))
    local conditionRatio = utility.clamp(condition / conditionMax, 0, 1)
    local ammo = numberCall(item, "getCurrentAmmoCount", -1)
    if ammo < 0 then ammo = ranged and 0 or 1 end
    local maxAmmo = numberCall(item, "getMaxAmmo", ranged and 1 or 1)
    local chambered = ranged and boolCall(item, "isRoundChambered") or false
    local needsRack = ranged and boolCall(item, "haveChamber") and not chambered and ammo > 0
    -- Build 42 stores the chamber separately from the magazine/tube count.
    ammo = math.max(ammo, chambered and 1 or 0)
    local damage = numberCall(item, "getMaxDamage", 1)
    local range = numberCall(item, "getMaxRange", ranged and 8 or 1.5)
    if damage <= 0 or range <= 0 then return nil end
    local minRange = math.max(0, numberCall(item, "getMinRange", 0))
    local swing = math.max(0.2, numberCall(item, "getSwingTime", 1))
    local baseSpeed = math.max(0.1, numberCall(item, "getBaseSpeed", 1))
    local weight = math.max(0.1, numberCall(item, "getActualWeight",
        numberCall(item, "getWeight", 1)))
    local enduranceMod = math.max(0.1, numberCall(item, "getEnduranceMod", 1))
    local sharpness = U().clamp(numberCall(item, "getSharpness", 1), 0, 1)
    local twoHanded = boolCall(item, "isTwoHandWeapon")
    -- Native endurance use follows weapon weight/enduranceMod. Swingtime is an
    -- animation speed, not a multiplier on each swing's stamina cost. The old
    -- product made an ordinary plank (weight 3, swingtime 4) critical at half
    -- endurance and forced a false overrun against a single zombie.
    local staminaCost = weight * enduranceMod * (twoHanded and 1.08 or 1)
    return {
        item = item,
        type = utility.itemType(item),
        ranged = ranged,
        jammed = jammed,
        condition = condition,
        conditionRatio = conditionRatio,
        ammo = ammo,
        chambered = chambered,
        needsRack = needsRack,
        maxAmmo = maxAmmo,
        damage = damage,
        range = range,
        minRange = minRange,
        swing = swing,
        baseSpeed = baseSpeed,
        weight = weight,
        enduranceMod = enduranceMod,
        sharpness = sharpness,
        twoHanded = twoHanded,
        diggingTool = utility.itemHasTag(item, "DIG_GRAVE") == true,
        staminaCost = staminaCost,
        score = damage * 12 * (0.35 + 0.65 * conditionRatio)
            + range * (ranged and 2 or 0.5) - swing * 2
            + conditionRatio * 15 + (ranged and 0 or sharpness * 5)
            - staminaCost * 1.5,
    }
end

-- A fit fighter can land one swing on the zombie in front before giving
-- ground: one hit is still a hit. Anything up to axe weight with a normal
-- swing qualifies; a sledgehammer or a slow shovel swing, or a worn or winded
-- fighter, does not.
function Combat.fastFitStrike(weapon, readiness)
    if type(weapon) ~= "table" or type(readiness) ~= "table" or weapon.ranged
        or weapon.equipped == false or (tonumber(weapon.condition) or 0) <= 0
        or (tonumber(weapon.conditionRatio) or 0) < 0.2 then return false end
    local utility = U()
    if (tonumber(weapon.weight) or math.huge)
            > (utility.config("combatFastWeaponMaxWeight"))
        or (tonumber(weapon.baseSpeed) or 0)
            < (utility.config("combatFastWeaponMinSpeed")) then return false end
    return (tonumber(readiness.health) or 0) >= 85
        and readiness.staminaCritical ~= true
        and (tonumber(readiness.endurance) or 0)
            > (tonumber(readiness.enduranceReserve) or 0.3) + 0.08
        and (tonumber(readiness.woundPressure) or 0) <= 0.5
        and (tonumber(readiness.pain) or 0) <= 1
end

-- The swing itself: the target stands in front inside this weapon's band and
-- is not mid-lunge, no other zombie this fighter must answer stands beside or
-- behind it within grab reach, nothing friendly is in the line, and there is
-- still somewhere to step back to. lead lets a closing zombie take the swing as it walks into reach.
function Combat.fastStrikeOpening(actor, player, snapshot, target, weapon, readiness, lead)
    snapshot = type(snapshot) == "table" and snapshot or {}
    if not target or not target.actor or not Combat.fastFitStrike(weapon, readiness)
        or target.visible ~= true or target.obstructed == true
        or target.attacking == true or target.bearing ~= "front"
        or #(snapshot.escapeSquares or {}) == 0 then return false end
    local utility = U()
    if utility.isGoneTarget(target.actor) or not utility.sameFloor(actor, target.actor) then
        return false
    end
    local minimum, maximum = Combat.meleeRange(actor, weapon.item)
    if not maximum then return false end
    local nativeMinimum = math.max(0.15, tonumber(weapon.minRange)
        or (minimum and minimum + (utility.config("combatMeleeInnerTolerance")))
        or 0.15)
    local ax, ay = utility.position(actor)
    local tx, ty = utility.position(target.actor)
    if ax == nil or tx == nil then return false end
    local fx, fy = tx - ax, ty - ay
    local distance = math.sqrt(fx * fx + fy * fy)
    if distance < nativeMinimum + 0.05
        or distance > maximum + math.max(0, math.min(0.32, tonumber(lead) or 0))
        or Combat.leavesReach(actor, target.actor, maximum, utility.nowMs()) then return false end
    local grab = utility.config("combatFastStrikeClearRadius")
    -- A short blade barely knocks back. As in solo kiting, it never swings
    -- while a second pursuer can arrive during the native recovery.
    local shortBand = maximum - nativeMinimum < 0.5
    for index = 1, math.min(#(snapshot.threats or {}), 32) do
        local threat = snapshot.threats[index]
        if threat.actor and threat.actor ~= target.actor and threat.obstructed ~= true
            and (threat.posture ~= "downed" or threat.gettingUp == true) then
            local zx, zy = utility.position(threat.actor)
            if zx then
                local dx, dy = zx - ax, zy - ay
                local gapSq = dx * dx + dy * dy
                if gapSq <= grab * grab and (gapSq <= 0.01
                    or dx * fx + dy * fy <= 0.5 * math.sqrt(gapSq) * distance) then
                    return false
                end
                if shortBand and gapSq <= 36 then
                    local speed = math.max(0.75, tonumber(threat.closingSpeed) or 0,
                        tonumber(target.closingSpeed) or 0)
                    if (math.sqrt(gapSq) - 0.8) / speed <= 1.2 then return false end
                end
            end
        end
    end
    player = player or (type(snapshot.player) == "table" and snapshot.player.actor or nil)
    return not Combat.friendlyFireBlocked(actor, target.actor, {
        player = player, snapshot = snapshot, kind = "melee",
    })
end

-- Return the same tolerant melee band used by the combat decision loop. Other
-- combat owners (notably hostile faction residents and the final native attack
-- gate) must not fall back to one generic distance: a cleaver, spear and axe do
-- not begin a valid player swing from the same range.
function Combat.meleeRange(actor, item)
    local weapon = weaponRecord(item)
    if not weapon or weapon.ranged then return nil, nil, weapon end
    local reachVal = select(1, U().call(item, "getMaxRange", actor))
    local reachMax = tonumber(reachVal) or tonumber(weapon.range) or 1.5
    local modVal = select(1, U().call(item, "getRangeMod", actor))
    local rangeMod = tonumber(modVal) or 1.0
    local effectiveMax = reachMax * (rangeMod > 0 and rangeMod or 1.0)
    local swingMin = math.max(0.15, (tonumber(weapon.minRange) or 0)
        - (U().config("combatMeleeInnerTolerance")))
    local swingMax = math.max(swingMin + 0.2,
        effectiveMax + (U().config("combatMeleeOuterTolerance")))
    return swingMin, swingMax, weapon
end

-- Reach tolerance is for accepting a hit, never a target position. Keep the
-- desired stance inside real outer reach, and defend before the zombie crosses
-- the native minimum. A bounded closing estimate adds reaction room without
-- making short knives unable to engage or chasing noisy velocity samples.
function Combat.meleeSpacing(actor, item, threat)
    local acceptMin, acceptMax, weapon = Combat.meleeRange(actor, item)
    if not weapon or weapon.ranged or acceptMax == nil then return nil end
    local nativeMin = math.max(0.15, tonumber(weapon.minRange) or 0)
    local outer = math.max(nativeMin + 0.12,
        acceptMax - (U().config("combatMeleeOuterTolerance")))
    local band = outer - nativeMin
    local desired = outer - U().clamp(band * 0.20, 0.04, 0.18)
    local closing = U().clamp(tonumber(threat and threat.closingSpeed) or 0, 0, 3)
    local anticipation = U().clamp((tonumber(weapon.swing) or 1) * 0.18, 0.12, 0.28)
    local reaction = 0.08 + closing * anticipation
        + (threat and threat.attacking == true and 0.08 or 0)
    local defend = math.min(desired - 0.04, nativeMin + reaction)
    return {
        minimum = acceptMin, maximum = acceptMax, nativeMinimum = nativeMin,
        desired = desired, defend = math.max(nativeMin, defend), closingSpeed = closing,
    }
end

local function holdCombatPosition(actor)
    if SC.NativeActions and type(SC.NativeActions.holdCombatPosition) == "function" then
        return SC.NativeActions.holdCombatPosition(actor)
    end
    -- Provider-only harnesses and integrations still have a stationary contract.
    U().call(actor, "setMoving", false)
    return true
end

local function nativeCombatReadiness(actor, action)
    if SC.NativeActions and type(SC.NativeActions.combatReadiness) == "function" then
        return SC.NativeActions.combatReadiness(actor, action)
    end
    return true, "combat_ready"
end

-- Decision must retain this native owner even after Senses removes the last
-- victim. Otherwise follow/stay can lower the weapon during the swing's tail
-- without ever calling Combat.update. Return nil when there is no combat lease,
-- false on a failed stop, and true only for a verified stationary native swing.
function Combat.holdNativeAttack(actor, runtime)
    if not actor then return nil, "no_native_attack" end
    local state = states[actor]
    if not attackInProgress(actor) then
        if state then
            state.nativeAttackOrphanSince = nil
            state.nativeAttackOrphanTarget = nil
            -- The stall watchdog is per attack episode. Leaving it set between
            -- episodes let a stale timestamp from an earlier fight expire the
            -- very first pass of a new one.
            state.stalledHoldSince = nil
            state.stalledHoldTarget = nil
            state.stalledHoldHealth = nil
            state.stalledHoldReceipt = nil
        end
        return nil, "no_native_attack"
    end
    state = state or stateFor(actor)
    if U().isDead(actor) or boolCall(actor, "isKnockedDown")
        or boolCall(actor, "isDeathDragDown") then return nil, "native_attack_interrupted" end
    local stateName = select(1, U().call(actor, "getCompanionActionStateName"))
    local lower = string.lower(tostring(stateName or ""))
    for _, interrupted in ipairs({ "hitreaction", "hit_reaction", "gethit", "getup",
        "knock", "grapple", "grab", "death", "dead" }) do
        if string.find(lower, interrupted, 1, true) then return nil, "native_attack_interrupted" end
    end
    if SC.Medical and type(SC.Medical.isDowned) == "function"
        and SC.Medical.isDowned(actor) then return nil, "native_attack_interrupted" end
    local rootRuntime = U().actorState(actor, runtime)
    local now = U().nowMs()
    local target = state.target
    if target == nil or U().isGoneTarget(target) then
        if state.nativeAttackOrphanSince == nil
            or state.nativeAttackOrphanTarget ~= target then
            state.nativeAttackOrphanSince = now
            state.nativeAttackOrphanTarget = target
        elseif now - state.nativeAttackOrphanSince
            >= (U().config("combatDeadTargetAttackLeaseMs")) then
            local released, releaseReason = false, "native_attack_release_unavailable"
            if SC.NativeActions and type(SC.NativeActions.releaseStaleAttack) == "function" then
                local ok, value, reason = pcall(SC.NativeActions.releaseStaleAttack, actor)
                released = ok and value == true
                releaseReason = ok and reason or tostring(value)
            else
                local _, cleared = U().call(actor, "clearHandToHandAttack")
                released = cleared == true
            end
            clearEngagement(state, actor)
            state.active, state.target, state.retreating = false, nil, false
            state.nativeAttackOrphanSince, state.nativeAttackOrphanTarget = nil, nil
            state.stalledHoldTarget, state.stalledHoldSince = nil, nil
            state.stalledHoldHealth, state.stalledHoldReceipt = nil, nil
            state.aimTarget, state.aimStartedAt, state.aimRequiredMs = nil, nil, nil
            state.lastOffensiveTarget, state.lastOffensiveAt = nil, nil
            rootRuntime.combatTarget, rootRuntime.combatAction = nil, nil
            rootRuntime.combatRole, rootRuntime.combatCohort = nil, nil
            U().call(actor, "setCompanionAimTarget", nil)
            U().diagnostic("combat", actor,
                "action=dead_target_attack_release native=" .. tostring(released)
                    .. " reason=" .. tostring(releaseReason))
            return nil, released and "dead_target_attack_released"
                or "dead_target_attack_lease_expired"
        end
    else
        state.nativeAttackOrphanSince = nil
        state.nativeAttackOrphanTarget = nil
        --[[
        CB-10. Recovery above is bounded only for a target that is gone. With a
        LIVING target the orphan timer was reset on every pass, so an owned
        native attack could hold forever: companions stood locked beside a
        zombie that never died, still treating it as a live threat, and nothing
        in the log recorded it.

        This is a progress watchdog, not a blanket timer. A native collision
        receipt proves the attack animation advanced; target health does not.
        A wounded zombie can continue losing health without another swing,
        leaving an actor frozen forever if that damage resets this timer.
        Only a genuinely stalled episode releases through the same verified
        path the dead-target branch uses, touching only this mod's own lease.

        Reactions, grapples, knockdowns and death already returned
        native_attack_interrupted above, so none of those can reach here.
        ]]
        -- Assign each multi-return before tonumber: select() in argument
        -- position also forwards U.call's ok flag as tonumber's BASE argument.
        local healthValue = select(1, U().call(target, "getHealth"))
        local health = tonumber(healthValue)
        local receiptValue = select(1, U().call(actor,
            "getCompanionAttackReceiptSerial"))
        local receipt = tonumber(receiptValue)
        if state.stalledHoldTarget ~= target then
            state.stalledHoldTarget = target
            state.stalledHoldSince = now
            state.stalledHoldHealth = health
            state.stalledHoldReceipt = receipt
        elseif receipt ~= nil and state.stalledHoldReceipt ~= nil
            and receipt > state.stalledHoldReceipt then
            -- A new completed native collision, including one with no effect.
            state.stalledHoldSince = now
            state.stalledHoldReceipt = receipt
            state.stalledHoldHealth = health
        elseif now - (state.stalledHoldSince or now)
            >= (U().config("combatStalledAttackLeaseMs")) then
            local released, releaseReason = false, "native_attack_release_unavailable"
            if SC.NativeActions and type(SC.NativeActions.releaseStaleAttack) == "function" then
                local ok, value, reason = pcall(SC.NativeActions.releaseStaleAttack, actor)
                released = ok and value == true
                releaseReason = ok and reason or tostring(value)
            end
            clearEngagement(state, actor)
            state.active, state.target, state.retreating = false, nil, false
            state.stalledHoldTarget, state.stalledHoldSince = nil, nil
            state.stalledHoldHealth, state.stalledHoldReceipt = nil, nil
            state.aimTarget, state.aimStartedAt, state.aimRequiredMs = nil, nil, nil
            rootRuntime.combatTarget, rootRuntime.combatAction = nil, nil
            rootRuntime.combatRole, rootRuntime.combatCohort = nil, nil
            U().call(actor, "setCompanionAimTarget", nil)
            -- Always logged: the absence of any record was why the first
            -- report of this could not be diagnosed at all.
            U().diagnostic("combat", actor,
                "action=stalled_attack_release native=" .. tostring(released)
                    .. " reason=" .. tostring(releaseReason)
                    .. " targetHealth=" .. tostring(health)
                    .. " receipt=" .. tostring(receipt)
                    .. " onFloor=" .. tostring(boolCall(target, "isOnFloor")))
            return nil, released and "stalled_attack_released"
                or "stalled_attack_lease_expired"
        end
    end
    if not holdCombatPosition(actor) then return false, "native_combat_stop_failed" end
    if state.target and not U().isGoneTarget(state.target) then
        -- The live claim is the authority. A support promoted to primary keeps
        -- a stale role here, and renewing with it is what let one actor end up
        -- in both slots; take back whatever the claim actually granted.
        local granted = claimTarget(state.target, actor, now, state.cohortKey,
            state.combatRole, "committed", math.sqrt(U().distanceSq(actor, state.target)))
        if granted ~= nil then state.combatRole = granted end
    end
    clearRejection(state, rootRuntime)
    state.active, state.retreating = true, false
    state.lastActionAt, state.lastAction = now, "attack_in_progress"
    rootRuntime.combatTarget, rootRuntime.combatAction = state.target, "attack_in_progress"
    return true, "attack_in_progress"
end

local function inventoryWeapons(actor, indexEntry)
    local utility = U()
    local result = {}
    local index = SC.InventoryIndex
    local entry = indexEntry or (index and index.get(actor))
    local inventory = utility.inventory(actor)
    local primary, primaryOk = utility.call(actor, "getPrimaryHandItem")
    if primaryOk and primary and inventoryOwns(inventory, primary) then
        local record = weaponRecord(primary)
        if record then record.equipped = true result[#result + 1] = record end
    end
    local items = entry and entry.weapons
        or utility.inventoryItemsDeep(inventory,
            utility.config("combatInventoryScanLimit"))
    for _, item in ipairs(items) do
        if item ~= primary and inventoryOwns(inventory, item) then
            local record = weaponRecord(item)
            if record then result[#result + 1] = record end
        end
    end
    return result, inventory, entry
end

-- Tolerate a module prefix difference (e.g. "Base.M9Clip" vs "M9Clip") when
-- comparing an inventory item's type against a weapon's magazine/ammo type.
local function ammoTypeMatches(candidateType, wantedType)
    if candidateType == nil or wantedType == nil then return false end
    if candidateType == wantedType then return true end
    -- A qualified type names one module. Matching only its short name could
    -- turn another mod's incompatible ammunition into a false reload promise.
    if tostring(wantedType):find(".", 1, true) then return false end
    local function short(value) return string.match(value, "%.([%w_]+)$") or value end
    return short(candidateType) == short(wantedType)
end

local function ammoShortType(itemType)
    if itemType == nil then return nil end
    local value = tostring(itemType)
    if value == "" then return nil end
    return string.match(value, "%.([%w_]+)$") or value
end

local function hasReloadAmmo(inventory, weapon, indexEntry)
    local utility = U()
    if not inventory or not weapon or not weapon.ranged or weapon.maxAmmo <= 0 then return false end
    local item = weapon.item
    -- Build 42 firearms reload from a magazine of the weapon's magazine type that
    -- still holds rounds, or from loose rounds of the weapon's ammo type (revolvers,
    -- shotguns, bolt-actions). Match ONLY by those exact types: an item whose name
    -- merely contains "ammo"/"bullets"/"shells" is not proof of compatibility and
    -- was driving reloads with the wrong calibre or an empty magazine (repeated
    -- failed reload decisions).
    local magType = select(1, utility.call(item, "getMagazineType"))
    magType = magType ~= nil and tostring(magType) or nil
    -- getAmmoType is an AmmoType object. Its tostring is a registry id
    -- (base:bullets_38); only getItemKey names the item (Base.Bullets38).
    local ammoObject = utility.call(item, "getAmmoType")
    local ammoType = utility.call(ammoObject, "getItemKey")
    ammoType = ammoType ~= nil and tostring(ammoType) or nil
    if (magType == nil or magType == "") and (ammoType == nil or ammoType == "") then
        return false
    end
    local hasMagazine = magType == nil or magType == "" or boolCall(item, "isContainsClip")
    local loose = false
    local function inspect(candidate)
        if candidate == item or not inventoryOwns(inventory, candidate) then return false end
        local candidateType = utility.itemType(candidate)
        if magType and magType ~= "" and ammoTypeMatches(candidateType, magType) then
            hasMagazine = true
            if numberCall(candidate, "getCurrentAmmoCount", 0) > 0 then return true end
        elseif ammoType and ammoType ~= "" and ammoTypeMatches(candidateType, ammoType) then
            loose = true
        end
        return loose and hasMagazine
    end
    local index = SC.InventoryIndex
    local entry = indexEntry or (index and index.forInventory(inventory))
    if entry and entry.inventory == inventory then
        local seen = {}
        for _, key in ipairs({ ammoShortType(magType) or false, ammoShortType(ammoType) or false }) do
            if key and not seen[key] then
                seen[key] = true
                for _, candidate in ipairs(entry.itemsByType[key] or {}) do
                    if inspect(candidate) then return true end
                    -- Magazines were scanned first; further rounds change nothing.
                    if loose then break end
                end
            end
        end
    else
        for _, candidate in ipairs(utility.inventoryItemsDeep(inventory,
            utility.config("combatInventoryScanLimit"))) do
            if inspect(candidate) then return true end
        end
    end
    return loose and hasMagazine
end

-- A preferred weapon is only a real option when the next combat pulse can do
-- something useful with it. Empty firearms without compatible ammunition used
-- to suppress carried melee weapons; broken weapons could win for the same
-- reason. A jammed firearm is recoverable only when it also has usable rounds
-- or actual compatible reload supplies.
local function weaponUsableNow(inventory, weapon, indexEntry)
    if not weapon or (tonumber(weapon.condition) or 0) <= 0 then return false end
    if not weapon.ranged then return true end
    return (tonumber(weapon.ammo) or 0) > 0
        or hasReloadAmmo(inventory, weapon, indexEntry)
end

-- Whether this fighter may close in on its target. Alone, only on an isolated
-- front: one zombie near, on one side. With a squad plan that covers every
-- zombie in reach (mode engage) and gives this fighter this zombie, up to its
-- own share may be near, with at most one in contact. Encirclement and a
-- target behind still rule it out.
function Combat.openFront(snapshot, target, readiness)
    if type(snapshot) ~= "table" or type(target) ~= "table" or type(readiness) ~= "table" then
        return false
    end
    if snapshot.encircled == true or target.bearing == "rear" then return false end
    local close = tonumber(readiness.close) or math.huge
    if close <= 1 and (tonumber(readiness.occupiedSectors) or math.huge) <= 1 then return true end
    local plan = snapshot.squadPlan
    return type(plan) == "table" and plan.mode == "engage" and plan.target ~= nil
        and plan.target == target.actor
        and (tonumber(readiness.immediate) or 0) <= 1
        and close <= (tonumber(plan.holds) or 1)
end

-- Stair rule 2 (horde plan S1): nobody steps onto a staircase to fight. The
-- live probe saw a defender leave its landing and fight on the slope, and a
-- zombie floored on the steps hovered over for half a minute. A move whose
-- next step lands on a stair tile is dropped while the fighter stands on
-- level ground, so the zombie comes to the landing or the foot instead. The
-- steps of a staircase belong to the floor below its landing, so a fighter
-- upstairs also checks one floor down.
function Combat.stepsOntoStairs(actor, moveX, moveY)
    local topology = SC.Topology
    if not topology or type(topology.squareHasStairs) ~= "function"
        or moveX == nil or moveY == nil then return false end
    local utility = U()
    local x, y, z = utility.position(actor)
    if x == nil then return false end
    if topology.squareHasStairs(utility.squareOf(actor)) then return false end
    local length = math.sqrt(moveX * moveX + moveY * moveY)
    if length <= 0.001 then return false end
    local level = math.floor(z or 0)
    for _, reach in ipairs({ 0.6, 1.1 }) do
        local nx = math.floor(x + moveX / length * reach)
        local ny = math.floor(y + moveY / length * reach)
        for _, floor in ipairs({ level, level - 1 }) do
            local square = utility.gridSquare(nx, ny, floor)
            if square and topology.squareHasStairs(square) then return true end
        end
    end
    return false
end

-- On a stair tile, or standing over the top step (its square one floor down
-- is a stair tile).
function Combat.atStairs(value)
    local topology = SC.Topology
    if not topology or type(topology.squareHasStairs) ~= "function" then return false end
    local utility = U()
    local x, y, z = utility.position(value)
    if x == nil then return false end
    if topology.squareHasStairs(utility.squareOf(value)) then return true end
    local below = utility.gridSquare(math.floor(x), math.floor(y), math.floor(z or 0) - 1)
    return below ~= nil and topology.squareHasStairs(below) == true
end

-- Stair rule 3 (horde plan S2). At the top of a staircase the engine can let
-- a defender and a zombie on the top step swing at each other with no effect
-- for as long as both stand there: 21 s in the live probe, both attacking,
-- nothing landing. After two no-effect collisions on a zombie at the stairs,
-- step back off the landing for a moment so it comes up onto level ground,
-- where hits land.
function Combat.stairStandoff(actor, state, target, now)
    if type(state) ~= "table" or target == nil then return false end
    now = tonumber(now) or U().nowMs()
    if state.stairStepBackFrom == target and now < (tonumber(state.stairStepBackUntil) or 0) then
        return true
    end
    if state.noEffectTarget ~= target or (tonumber(state.noEffectCollisions) or 0)
        < (U().config("combatStairStandoffCollisions")) then return false end
    if not Combat.atStairs(target) then return false end
    state.stairStepBackFrom = target
    state.stairStepBackUntil = now + (U().config("combatStairStepBackMs"))
    state.noEffectCollisions = 0
    return true
end

function Combat.forecastStairs(actor, player, snapshot)
    if not SC.CombatSquad or #(snapshot.stairIncoming or {}) == 0 then return end
    local state = stateFor(actor)
    state.squadPlan = SC.CombatSquad.forActor(actor, player, snapshot,
        combatCohortKey(actor, player), U().nowMs())
    snapshot.squadPlan = state.squadPlan
end

function Combat.primaryWeaponUsable(actor)
    local primary = select(1, U().call(actor, "getPrimaryHandItem"))
    local inventory = U().inventory(actor)
    return inventoryOwns(inventory, primary) and weaponUsableNow(inventory, weaponRecord(primary))
end

function Combat.weaponOperational(actor, item)
    return weaponUsableNow(U().inventory(actor), weaponRecord(item))
end

-- nil means the equipped firearm is ready; a boolean reports the native
-- maintenance dispatch. Human combat shares ordinary combat's exact ammo and
-- magazine checks rather than repeatedly clicking an empty gun.
function Combat.maintainFirearm(actor, item, target)
    local weapon = weaponRecord(item)
    if not weapon or not weapon.ranged then return nil, "not_a_firearm" end
    local inventory = U().inventory(actor)
    if not inventoryOwns(inventory, item) or not weaponUsableNow(inventory, weapon) then
        return false, "no_usable_firearm"
    end
    local action
    if weapon.jammed or weapon.needsRack then action = "unjam"
    elseif weapon.ammo <= 0 then action = "reload"
    else return nil, "firearm_ready" end
    local accepted, reason = U().move(actor, "walk", {
        action = action, weapon = item, target = target,
    })
    return accepted == true, reason or (accepted and action or action .. "_rejected")
end

function Combat.equipExactWeapon(actor, item)
    if not U().isValidActor(actor) then return false, "invalid_actor" end
    local previousPrimary = select(1, U().call(actor, "getPrimaryHandItem"))
    local weapon = weaponRecord(item)
    if not weapon or not weaponUsableNow(U().inventory(actor), weapon) then
        return false, "no_usable_weapon"
    end
    local function pin()
        local id = U().idOf(actor)
        Combat.clearManualWeapon(actor, previousPrimary)
        local data = select(1, U().call(item, "getModData"))
        local actorData = select(1, U().call(actor, "getModData"))
        if type(data) == "table" then
            data.SC_ManualEquipFor = id
            data.SC_ManualEquipSerial = type(actorData) == "table"
                and tonumber(actorData.SC_ManualWeaponSerial) or 0
        end
        if states[actor] then states[actor].weaponCache = nil end
        U().call(actor, "resetModelNextFrame")
    end
    local equipped, reason = Combat.startWeaponEquip(actor, item, {
        preference = "manual", immediateCommand = true, onEquipped = pin,
    })
    if equipped and reason ~= "weapon_equip_started" then pin() end
    return equipped, reason
end

function Combat.clearManualWeapon(actor, previousPrimary)
    local id = U().idOf(actor)
    local inventory = U().inventory(actor)
    -- Invalidate even an old pin outside the bounded scan, including after a
    -- reload. Legacy pins and actors start at generation zero.
    local actorData = select(1, U().call(actor, "getModData"))
    if type(actorData) == "table" then
        actorData.SC_ManualWeaponSerial = (tonumber(actorData.SC_ManualWeaponSerial) or 0) + 1
    end
    local items = U().inventoryItemsDeep(inventory, U().config("combatInventoryScanLimit"))
    items[#items + 1] = select(1, U().call(actor, "getPrimaryHandItem"))
    if previousPrimary then items[#items + 1] = previousPrimary end
    for _, item in ipairs(items) do
        local has, known = U().call(item, "hasModData")
        local data = (not known or has == true) and select(1, U().call(item, "getModData")) or nil
        if type(data) == "table" and data.SC_ManualEquipFor == id
            and inventoryOwns(inventory, item) then
            data.SC_ManualEquipFor, data.SC_ManualEquipSerial = nil, nil
        end
    end
    if states[actor] then states[actor].weaponCache = nil end
end

-- How many weapons the companion is carrying, and how many can be used or
-- prepared with carried supplies. The gap between the two is the difference between
-- "never picked one up" and "carrying a broken axe or an empty rifle".
function Combat.weaponAvailability(actor)
    local ok, carried, usable = pcall(function()
        local weapons, inventory, entry = inventoryWeapons(actor)
        local fit = 0
        for _, weapon in ipairs(weapons) do
            if weaponUsableNow(inventory, weapon, entry) then fit = fit + 1 end
        end
        return #weapons, fit
    end)
    if not ok then return -1, -1 end
    return carried, usable
end

local function chooseWeapon(actor, preference, distance, pressure, indexEntry)
    local weapons, inventory, entry = inventoryWeapons(actor, indexEntry)
    local close = distance < (U().config("combatFirearmMinDistance")) or pressure >= 2
    local meleeReady, firearmReady = false, false
    for _, weapon in ipairs(weapons) do
        weapon.usable = weaponUsableNow(inventory, weapon, entry)
        weapon.ready = weapon.usable and (not weapon.ranged
            or weapon.ammo > 0 and not weapon.jammed and not weapon.needsRack)
        if weapon.ready then
            if weapon.ranged then
                if distance >= weapon.minRange and distance <= weapon.range then firearmReady = true end
            else meleeReady = true end
        end
    end
    local manualId = U().idOf(actor)
    local actorData = select(1, U().call(actor, "getModData"))
    local manualSerial = type(actorData) == "table" and tonumber(actorData.SC_ManualWeaponSerial) or 0
    for _, weapon in ipairs(weapons) do
        local hasData, hasDataOk = U().call(weapon.item, "hasModData")
        local data = (not hasDataOk or hasData == true)
            and select(1, U().call(weapon.item, "getModData")) or nil
        if manualId ~= nil and type(data) == "table" and data.SC_ManualEquipFor == manualId
            and (tonumber(data.SC_ManualEquipSerial) or 0) == (manualSerial or 0)
            and weapon.usable then
            return weapon, inventory, entry
        end
    end
    -- Preparation must not displace a gun that can already fire in range, or a
    -- ready melee weapon when contact/crowd pressure makes preparation unsafe.
    -- Keep this a candidate rule so extreme modded damage cannot outweigh it.
    for _, weapon in ipairs(weapons) do
        weapon.selectable = weapon.usable and (not weapon.ranged or weapon.ready
            or not (firearmReady or close and meleeReady))
    end
    local preferredAvailable = false
    if preference == "melee" or preference == "quiet" or preference == "firearm" then
        for _, weapon in ipairs(weapons) do
            local matches = (preference == "firearm" and weapon.ranged)
                or ((preference == "melee" or preference == "quiet") and not weapon.ranged)
            if matches and weapon.selectable then
                preferredAvailable = true
                break
            end
        end
    end
    local best, bestScore
    local alternativeMelee = false
    for _, weapon in ipairs(weapons) do
        if not weapon.ranged and not weapon.diggingTool
            and weapon.selectable then
            alternativeMelee = true
            break
        end
    end
    local endurance = U().clamp(U().characterStatValue(actor, "ENDURANCE", 1), 0, 1)
    local fatigue = U().clamp(U().characterStatValue(actor, "FATIGUE", 0), 0, 1)
    for _, weapon in ipairs(weapons) do
        if weapon.selectable then
            local score = weapon.score
            local skill = weaponSkill(actor, weapon)
            score = score + U().clamp(skill, 0, 10) * 1.2
            if not weapon.ranged then
                score = score - weapon.staminaCost * ((1 - endurance) * 4 + fatigue * 2)
            end
            if weapon.equipped then score = score + 3 end
            if weapon.ranged and not weapon.ready then score = score - 15 end
            -- A grave spade is valuable work equipment. Carry it into a fight
            -- only when no other usable melee weapon is available; an explicit
            -- player equip above still takes precedence.
            if weapon.diggingTool and alternativeMelee then score = score - 10000 end
            local matchesPreference = (preference == "firearm" and weapon.ranged)
                or ((preference == "melee" or preference == "quiet") and not weapon.ranged)
            if preferredAvailable and not matchesPreference then score = score - 10000 end
            if weapon.ranged then
                if distance < (U().config("combatFirearmMinDistance")) then score = score - 32 end
                if pressure >= 3 then score = score - 18 end
                if preference == "firearm" then score = score + 24 end
                if preference == "melee" or preference == "quiet" then score = score - 28 end
            else
                if distance <= 2 then score = score + 20 end
                if pressure >= 2 then score = score + 10 end
                if preference == "melee" or preference == "quiet" then score = score + 24 end
                if preference == "firearm" then score = score - 12 end
            end
            if not bestScore or score > bestScore then best, bestScore = weapon, score end
        end
    end
    return best, inventory, entry
end

local function weaponDistanceBand(distance)
    local firearmMinimum = U().config("combatFirearmMinDistance")
    return distance <= 2 and 1 or (distance < firearmMinimum and 2 or 3)
end

local function responsiveWeapon(actor, state, preference, distance, pressure, snapshot, now, target)
    local primary = select(1, U().call(actor, "getPrimaryHandItem"))
    if primary and Combat.weaponInReach(actor, snapshot, target) then
        local held = weaponRecord(primary)
        local inventory = U().inventory(actor)
        if held and held.condition > 0 and inventoryOwns(inventory, primary)
            and (not held.ranged or held.ammo > 0 and not held.jammed and not held.needsRack) then
            held.equipped = true
            return held, inventory
        end
    end
    local index = SC.InventoryIndex
    local indexEntry = index and index.get(actor) or nil
    local snapshotTime = tonumber(snapshot and snapshot.reflexTime)
        or tonumber(snapshot and snapshot.time)
    if indexEntry == nil and snapshotTime == nil then
        return chooseWeapon(actor, preference, distance, pressure)
    end
    local distanceBand = weaponDistanceBand(distance)
    local pressureBand = pressure >= 3 and 3 or (pressure >= 2 and 2 or 1)
    local enduranceBand = math.floor(U().characterStatValue(actor, "ENDURANCE", 1) * 5)
    local fatigueBand = math.floor(U().characterStatValue(actor, "FATIGUE", 0) * 5)
    local cache = state.weaponCache
    if type(cache) == "table" and now < (cache.expires or 0)
        and ((indexEntry ~= nil and cache.indexEntry == indexEntry)
            or (indexEntry == nil and cache.indexEntry == nil
                and cache.snapshotTime == snapshotTime))
        and cache.preference == preference
        and cache.distanceBand == distanceBand and cache.pressureBand == pressureBand
        and cache.primary == primary
        and cache.enduranceBand == enduranceBand and cache.fatigueBand == fatigueBand then
        -- Check live native state below; unchanged inventory is not proof that
        -- a gun still holds rounds or that its condition has not changed.
    else cache = nil end
    if cache then
        state.weaponCacheHits = (state.weaponCacheHits or 0) + 1
        if cache.item == nil then return nil, cache.inventory end
        local current = weaponRecord(cache.item)
        if current and current.condition > 0 and current.ammo == cache.ammo
            and current.jammed == cache.jammed
            and current.needsRack == cache.needsRack and current.conditionRatio == cache.conditionRatio
            and inventoryOwns(cache.inventory, cache.item)
            and weaponUsableNow(cache.inventory, current, indexEntry) then
            current.equipped = primary == cache.item
            return current, cache.inventory
        end
    end
    state.weaponCacheMisses = (state.weaponCacheMisses or 0) + 1
    local weapon, inventory = chooseWeapon(actor, preference, distance,
        pressure, indexEntry)
    state.weaponCache = {
        indexEntry = indexEntry,
        snapshotTime = snapshotTime,
        preference = preference,
        distanceBand = distanceBand,
        pressureBand = pressureBand,
        primary = primary,
        item = weapon and weapon.item or nil,
        ammo = weapon and weapon.ammo or nil,
        jammed = weapon and weapon.jammed == true or false,
        needsRack = weapon and weapon.needsRack or false,
        conditionRatio = weapon and weapon.conditionRatio or nil,
        enduranceBand = enduranceBand, fatigueBand = fatigueBand,
        inventory = inventory,
        expires = now + (U().config("combatTacticalIntervalMs")),
    }
    return weapon, inventory
end

function Combat.preferredWeapon(actor, preference, distance, pressure)
    if not U().isValidActor(actor) then return nil end
    local weapon = chooseWeapon(actor, preference or "best", tonumber(distance) or 3, tonumber(pressure) or 0)
    return weapon and weapon.item or nil
end

function Combat.equipPreferred(actor, preference, options)
    if not U().isValidActor(actor) then return false, "invalid_actor" end
    local weapon = chooseWeapon(actor, preference or "best", 3, 0)
    if not weapon or not weapon.item or weapon.condition <= 0 then
        return false, "no_usable_weapon"
    end
    local weaponName = U().itemName(weapon.item)
    local accepted, reason = Combat.startWeaponEquip(actor, weapon.item, {
        preference = preference or "best",
        immediateCommand = type(options) ~= "table" or options.immediateCommand ~= false,
        onEquipped = type(options) == "table" and options.onEquipped or nil,
        snapshot = type(options) == "table" and options.snapshot or nil,
        threat = type(options) == "table" and options.threat or nil,
    })
    if not accepted then
        return false, reason or "equip_rejected", { weaponName = weaponName }
    end
    return true, reason or "weapon_equipped", { weaponName = weaponName }
end

local function threatBearing(actor, threat)
    local utility = U()
    local ax, ay = utility.position(actor)
    local tx, ty = utility.position(threat)
    if ax == nil or tx == nil then return "unknown", 0 end
    local dx, dy = tx - ax, ty - ay
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 0.001 then return "front", 1 end
    dx, dy = dx / length, dy / length
    local fx, fxOk = utility.call(actor, "getForwardDirectionX")
    local fy, fyOk = utility.call(actor, "getForwardDirectionY")
    if not fxOk or not fyOk or type(fx) ~= "number" or type(fy) ~= "number" then
        local vector, vectorOk = utility.call(actor, "getForwardDirection")
        if not vectorOk or vector == nil then return "unknown", 0 end
        fx, fxOk = utility.call(vector, "getX")
        fy, fyOk = utility.call(vector, "getY")
        if not fxOk or not fyOk or type(fx) ~= "number" or type(fy) ~= "number" then
            return "unknown", 0
        end
    end
    local forwardLength = math.sqrt(fx * fx + fy * fy)
    if forwardLength < 0.001 then return "unknown", 0 end
    local dot = dx * (fx / forwardLength) + dy * (fy / forwardLength)
    if dot <= -0.35 then return "rear", dot end
    if dot < 0.35 then return "flank", dot end
    return "front", dot
end

local TargetScoring = { priorityBonus = 12 }

function TargetScoring.acquire(state, actor, player, snapshot, utility)
    local context = state and state.targetScoringContext
    if state then state.targetScoringContext = nil end
    context = context or {}
    context.actor, context.player, context.snapshot, context.utility = actor, player, snapshot, utility
    return context
end

function TargetScoring.recycle(state, context)
    context.actor, context.player, context.snapshot, context.utility = nil, nil, nil, nil
    context.now, context.state, context.cohort, context.previousTarget = nil, nil, nil, nil
    context.pinnedAllies, context.designation = nil, nil
    context.liveSightRadius, context.actorX, context.actorY, context.actorZ = nil, nil, nil, nil
    context.woundFocusRadius, context.hasPriority = nil, nil
    if state then state.targetScoringContext = context end
end

function TargetScoring.distance(context, threat)
    local distance = threat.distance or math.sqrt(threat.distanceSq
        or context.utility.distanceSq(context.actor, threat.actor))
    return 45 / (0.75 + distance)
end

function TargetScoring.attacking(_, threat)
    if threat.attacking then return 32 end
end

function TargetScoring.sight(_, threat)
    return threat.visible and 10 or -8
end

function TargetScoring.obstruction(_, threat)
    if threat.obstructed then return 12 end
end

function TargetScoring.fence(_, threat)
    if threat.fenced then return 7 end
end

-- Keep the knockdown bonus local, regardless of what caused the opening.
function TargetScoring.grounded(context, threat)
    if not threat.fallen then return nil end
    local utility = context.utility
    local distance = threat.distance or math.sqrt(threat.distanceSq
        or utility.distanceSq(context.actor, threat.actor))
    if distance <= utility.config("combatStompPursuitDistance") then
        return utility.config("combatGroundedPriority"), true
    end
end

function TargetScoring.breach(context, threat)
    if threat.breaching then return context.utility.config("combatBreachPriority"), true end
end

function TargetScoring.rescue(context, threat)
    if threat.rescue then return context.utility.config("combatRescuePriority"), true end
end

function TargetScoring.bearing(context, threat)
    local bearing, facingDot = threatBearing(context.actor, threat.actor)
    local bearingScore = 0
    if bearing == "rear" then
        bearingScore = context.utility.config("combatRearThreatPriority")
    elseif bearing == "flank" then
        bearingScore = context.utility.config("combatFlankThreatPriority")
    end
    return bearingScore, bearing, facingDot
end

function TargetScoring.playerNear(context, threat)
    local player, utility = context.player, context.utility
    if player and utility.sameFloor(player, threat.actor)
        and utility.distanceSq(player, threat.actor) <= 5.75 then return 24 end
end

function TargetScoring.allyNear(context, threat)
    local snapshot, utility = context.snapshot, context.utility
    if snapshot and type(snapshot.allies) == "table" then
        for _, ally in ipairs(snapshot.allies) do
            if utility.sameFloor(ally.actor, threat.actor)
                and utility.distanceSq(ally.actor, threat.actor) <= 4 then return 15 end
        end
    end
end

-- Add only the applicable terms, in order, to preserve the original ties.
function TargetScoring.base(context, record)
    local score = TargetScoring.distance(context, record)
    local attacking = TargetScoring.attacking(context, record)
    if attacking then score = score + attacking end
    score = score + TargetScoring.sight(context, record)
    local obstruction = TargetScoring.obstruction(context, record)
    if obstruction then score = score - obstruction end
    local fence = TargetScoring.fence(context, record)
    if fence then score = score - fence end
    local grounded, applyGrounded = TargetScoring.grounded(context, record)
    if applyGrounded then score = score + grounded end
    local breach, applyBreach = TargetScoring.breach(context, record)
    if applyBreach then score = score + breach end
    local rescue, applyRescue = TargetScoring.rescue(context, record)
    if applyRescue then score = score + rescue end
    local bearingScore, bearing, facingDot = TargetScoring.bearing(context, record)
    score = score + bearingScore
    local playerNear = TargetScoring.playerNear(context, record)
    if playerNear then score = score + playerNear end
    local allyNear = TargetScoring.allyNear(context, record)
    if allyNear then score = score + allyNear end
    return score, bearing, facingDot, bearingScore
end

-- Team members share one short health sample per zombie. A damaged target is
-- easier to finish than six equally fresh ones, but this preference is local
-- and bounded so a rescue, attacker at contact, or overrun still wins. No
-- native health read occurs for distant sightings or on every combat pulse.
local function woundedTargetScore(zombie, distanceSq, now, maximumDistance)
    if zombie == nil or (tonumber(distanceSq) or math.huge)
        > (tonumber(maximumDistance) or 3.25) ^ 2 then
        return 0
    end
    local observed = targetHealthObservations[zombie]
    if observed == nil then
        observed = { nextAt = -math.huge }
        targetHealthObservations[zombie] = observed
    end
    if now >= observed.nextAt then
        local value = select(1, U().call(zombie, "getHealth"))
        local health = tonumber(value)
        if health ~= nil and health > 0 then
            observed.maximum = math.max(tonumber(observed.maximum) or health, health)
            observed.health = health
        end
        observed.nextAt = now + 600
    end
    local maximum, health = tonumber(observed.maximum), tonumber(observed.health)
    if maximum == nil or health == nil or maximum <= 0
        or health >= maximum - 0.05 then return 0 end
    return U().clamp((maximum - health) / maximum * 100, 0, 64)
end

Combat._woundedTargetScoreForTests = woundedTargetScore

local function sampleTargetMotion(state, actor, target, distance, now)
    state.motionTracks = state.motionTracks or setmetatable({}, { __mode = "k" })
    local utility = U()
    local ax, ay, az = utility.position(actor)
    local tx, ty, tz = utility.position(target)
    if ax == nil or tx == nil then return nil, nil end
    local track = state.motionTracks[target]
    local minimum = utility.config("combatMotionSampleMinimumMs")
    local maximum = utility.config("combatMotionSampleMaximumMs")
    local history = utility.config("combatMotionHistoryMs")
    local jump = utility.config("combatMotionJumpDistance")
    local closing, tti
    if track then
        local elapsed = now - (track.at or now)
        local actorJump = math.sqrt((ax - track.ax) ^ 2 + (ay - track.ay) ^ 2)
        local targetJump = math.sqrt((tx - track.tx) ^ 2 + (ty - track.ty) ^ 2)
        if elapsed >= minimum and elapsed <= maximum and elapsed <= history
            and actorJump <= jump and targetJump <= jump
            and math.floor(az or 0) == math.floor(track.az or 0)
            and math.floor(tz or 0) == math.floor(track.tz or 0) then
            closing = ((track.distance or distance) - distance) * 1000 / elapsed
            if closing > 0.01 then tti = distance / closing * 1000 end
        end
    end
    if not track or now - (track.at or 0) >= minimum then
        state.motionTracks[target] = {
            ax = ax, ay = ay, az = az, tx = tx, ty = ty, tz = tz,
            distance = distance, at = now,
        }
    end
    return closing, tti
end

-- Allies a zombie grab holds down right now. Their attackers are everyone's
-- first target: a pinned companion cannot fight back.
function Combat._pinnedAllies(actor, snapshot)
    local pinned = {}
    local attack = SC.ZombieAttack
    if type(snapshot) ~= "table" or type(snapshot.allies) ~= "table"
        or not attack or type(attack.isGrabbed) ~= "function" then
        return pinned
    end
    local now = U().nowMs()
    local underAttack = type(attack.underAttack) == "function" and attack.underAttack or nil
    for _, ally in ipairs(snapshot.allies) do
        local other = type(ally) == "table" and ally.actor or ally
        if other ~= nil and other ~= actor
            and (attack.isGrabbed(other) == true
                or (underAttack ~= nil and underAttack(other, now) == true)) then
            pinned[#pinned + 1] = other
        end
    end
    return pinned
end

function Combat._rescuing(actor, zombie, pinnedAllies)
    if type(pinnedAllies) ~= "table" or #pinnedAllies == 0 then return false end
    local utility = U()
    local radius = utility.config("combatRescueRadius")
    if utility.distanceSq(actor, zombie) > radius * radius then return false end
    local reach = utility.config("combatRescueReach")
    for _, ally in ipairs(pinnedAllies) do
        if utility.sameFloor(ally, zombie) and utility.distanceSq(ally, zombie) <= reach * reach then
            return true
        end
    end
    return false
end

function TargetScoring.prepare(context)
    local actor, snapshot, state = context.actor, context.snapshot, context.state
    local utility = context.utility
    context.pinnedAllies = Combat._pinnedAllies(actor, snapshot)
    local commands = commandState(actor)
    local designation = type(commands.targetDesignation) == "table"
        and commands.targetDesignation or nil
    if designation and (context.now >= (tonumber(designation.untilAt) or 0)
        or utility.isGoneTarget(designation.actor)) then
        commands.targetDesignation = nil
        designation = nil
    end
    context.designation = designation
    context.liveSightRadius = utility.config("combatLiveSightRadius")
    context.actorX, context.actorY, context.actorZ = utility.position(actor)
    local heldForFocus = type(state.weaponCache) == "table"
        and state.weaponCache.item
        or select(1, utility.call(actor, "getPrimaryHandItem"))
    local heldReach = heldForFocus
        and select(2, Combat.meleeRange(actor, heldForFocus)) or nil
    context.woundFocusRadius = math.min(2.35, math.max(1.55, (heldReach or 0.95) + 0.6))
end

function TargetScoring.filter(context, threat)
    local utility, actor, actorZ = context.utility, context.actor, context.actorZ
    local liveSightRadius = context.liveSightRadius
    -- Let close, attacking and breaching contacts reach live LOS even when
    -- the perception scan could not see them. That scan can be a pass old.
    local sightCandidate = (threat.visible ~= false and threat.obstructed ~= true)
        or threat.attacking == true or threat.breaching == true
        or (tonumber(threat.distanceSq) or math.huge) <= liveSightRadius * liveSightRadius
        or (threat.actor and (tonumber(threat.distanceSq) or math.huge)
                <= (utility.config("combatStompPursuitDistance")) ^ 2
            and groundedTarget(threat.actor))
    if not (sightCandidate and threat.actor) then return nil end
    local facts = SC.ZombieFacts and SC.ZombieFacts.get(threat.actor) or nil
    local nativeZombie = facts and facts.zombie == true
    local gone, sameFloor
    if nativeZombie then
        if facts.targetRule == "ignore" then return nil end
        gone = facts.gone
        sameFloor = actorZ ~= nil and facts.z ~= nil and math.floor(actorZ) == math.floor(facts.z)
    else
        gone = utility.isGoneTarget(threat.actor)
        sameFloor = utility.sameFloor(actor, threat.actor)
    end
    if not gone and sameFloor and not utility.isExternalHuman(threat.actor) then
        return true, facts, nativeZombie
    end
end

function TargetScoring.record(context, threat, facts, nativeZombie)
    local actor, utility, snapshot = context.actor, context.utility, context.snapshot
    local actorX, actorY, actorZ = context.actorX, context.actorY, context.actorZ
    local record = utility.copyShallow(threat)
    record.square = nativeZombie and facts.square or utility.squareOf(threat.actor)
    -- Timestamped perception supplies candidates only; spacing uses the
    -- live geometry. Untimestamped synthetic callers keep their distances.
    local currentDistanceSq
    if nativeZombie and actorX ~= nil and facts.x ~= nil then
        local dx, dy = actorX - facts.x, actorY - facts.y
        local dz = (actorZ or 0) - (facts.z or 0)
        currentDistanceSq = dx * dx + dy * dy + dz * dz * 9
    else
        currentDistanceSq = utility.distanceSq(actor, threat.actor)
    end
    record.distanceSq = tonumber(snapshot.time) ~= nil
        and currentDistanceSq or tonumber(threat.distanceSq) or currentDistanceSq
    record.distance = math.sqrt(record.distanceSq)
    local posture = nativeZombie and facts.posture or nil
    record.fallen = posture == "downed"
        or (posture == nil and (boolCall(threat.actor, "isOnFloor") or boolCall(threat.actor, "isProne")))
    record.grounded = record.fallen or posture == "crawler"
        or (posture == nil and boolCall(threat.actor, "isCrawling"))
    -- Keep the scan's landing priority only while the live contact is
    -- climbing or still on the floor.
    record.breaching = threat.breaching == true
        and ((nativeZombie and facts.climbing == true) or record.grounded)
    record.visible, record.obstructed = true, false
    record.rescue = Combat._rescuing(actor, threat.actor, context.pinnedAllies)
    return record
end

function TargetScoring.wound(context, record)
    local snapshot, radius = context.snapshot, context.woundFocusRadius
    local immediate = tonumber(snapshot.reachableImmediateCount)
        or tonumber(snapshot.closeImmediateCount) or 0
    if snapshot.encircled ~= true and immediate <= 2
        and (immediate == 0 or record.distanceSq <= radius * radius)
        and not (type(snapshot.squadPlan) == "table" and snapshot.squadPlan.mode == "disengage") then
        record.woundedScore = woundedTargetScore(record.actor, record.distanceSq, context.now)
        -- At the outer weapon edge, wounds are only a bounded tie-break.
        if immediate > 0 and record.distanceSq > 1.55 ^ 2 then
            record.woundedScore = math.min(20, record.woundedScore * 0.4)
        end
        return record.woundedScore
    end
end

function TargetScoring.designate(context, record, facts, nativeZombie)
    local designation, utility = context.designation, context.utility
    if not designation or designation.actor ~= record.actor then return nil end
    if designation.mode == "focus" then
        record.playerDesignation = "focus"
        record.designationScore = math.max(0, utility.config("combatDesignationScoreBonus"))
    elseif designation.mode == "avoid" then
        record.playerDesignation = "avoid"
        local attacking = record.attacking == true
        if nativeZombie and type(facts.attacking) == "boolean" then
            attacking = facts.attacking
        end
        local emergency = record.rescue == true or attacking
            or record.distanceSq <= (utility.config("combatStealthEmergencyRadius")) ^ 2
        record.designationOverridden = emergency
        record.designationScore = emergency and 0 or -math.max(0,
            utility.config("combatDesignationAvoidPenalty"))
    else
        return nil
    end
    return record.designationScore
end

function TargetScoring.motion(context, record, threat)
    local utility = context.utility
    local closing, tti = sampleTargetMotion(
        context.state, context.actor, record.actor, record.distance, context.now)
    local window = utility.config("combatTimeToImpactWindowMs")
    local impact
    if tti and tti <= window then
        local maximum = utility.config("combatTimeToImpactScore")
        impact = maximum * math.max(0, 1 - tti / window)
        record.impactScore = impact
    end
    -- Prefer observed perception figures on the returned record. The score
    -- still uses the local sample it computed above.
    if threat.closingSpeed ~= nil then
        closing = tonumber(threat.closingSpeed) or closing
        tti = tonumber(threat.timeToImpactMs) or tti
    end
    record.closingSpeed, record.timeToImpactMs = closing, tti
    return impact
end

function TargetScoring.squad(context, record)
    local snapshot = context.snapshot
    local squad = snapshot.squadPlan
    if type(squad) == "table" and squad.target == record.actor
        and (tonumber(snapshot.reachableImmediateCount) or 0) == 0 then return 24 end
end

function TargetScoring.incumbent(context, record)
    if record.actor == context.previousTarget then return 8 end
end

function TargetScoring.claim(context, record)
    local actor, cohort, now = context.actor, context.cohort, context.now
    local claim = cohortClaim(record.actor, cohort, now)
    local ownPrimary = claim and claim.primary and claim.primary.actor == actor
    local ownSupport = claim and claim.support and claim.support.actor == actor
    record.claimedByAlly = activeClaim(record.actor, actor, now, cohort) ~= nil
    record.cohortClaim = claim
    -- Prefer an unclaimed contact. Sharing a target is still allowed when
    -- it is the only threat available or someone needs immediate help.
    if claim and claim.primary and not ownPrimary and not ownSupport and record.rescue ~= true then
        if claim.support then return context.utility.config("combatTargetClaimPenalty"), true end
        return context.utility.config("combatTargetPrimaryClaimPenalty"), true
    end
end

function TargetScoring.scoreCandidate(context, record, threat, facts, nativeZombie)
    local score, bearing, facingDot, bearingScore = TargetScoring.base(context, record)
    local wounded = TargetScoring.wound(context, record)
    if wounded then score = score + wounded end
    local designated = TargetScoring.designate(context, record, facts, nativeZombie)
    if designated then score = score + designated end
    local impact = TargetScoring.motion(context, record, threat)
    if impact then score = score + impact end
    local squad = TargetScoring.squad(context, record)
    if squad then score = score + squad end
    local incumbent = TargetScoring.incumbent(context, record)
    if incumbent then score = score + incumbent end
    local claim, applyClaim = TargetScoring.claim(context, record)
    if applyClaim then score = score - claim end
    record.score, record.bearing, record.facingDot, record.bearingScore = score, bearing, facingDot, bearingScore
end

function TargetScoring.collect(context)
    local threats = context.snapshot.threats
    local limit = context.utility.config("perceptionThreatLimit")
    local filter, recordCandidate = TargetScoring.filter, TargetScoring.record
    local scoreCandidate = TargetScoring.scoreCandidate
    for index = 1, math.min(#threats, limit) do
        local threat = threats[index]
        local allowed, facts, nativeZombie = filter(context, threat)
        if allowed then
            local record = recordCandidate(context, threat, facts, nativeZombie)
            scoreCandidate(context, record, threat, facts, nativeZombie)
            if nativeZombie and facts.targetRule == "priority" then
                record.targetRule = "priority"
                record.score = record.score + TargetScoring.priorityBonus
                context.hasPriority = true
            end
            context[#context + 1] = record
        end
    end
end

function TargetScoring.markGrapplers(records, utility)
    for _, record in ipairs(records) do
        local facts = SC.ZombieFacts.get(record.actor)
        if facts.zombie and SC.TargetRules.grappleVictim(record.actor, facts, utility) then
            record.activeGrappler = true
        end
    end
end

function TargetScoring.higherScore(a, b)
    if a.activeGrappler ~= b.activeGrappler then return a.activeGrappler == true end
    if a.score == b.score then return (a.distanceSq or math.huge) < (b.distanceSq or math.huge) end
    return a.score > b.score
end

function TargetScoring.checkSight(actor, record, checked)
    if checked[record.actor] then return 0 end
    checked[record.actor] = true
    if canSeeCombatTarget(actor, record.actor, record.square, record.distanceSq) then
        record.liveLosValidated = true
    end
    return 1
end

-- Check the incumbent first, then validate the best few alternatives under
-- the same cap. Return visible records in score order rather than LOS order.
function TargetScoring.validate(context)
    local actor, previousTarget = context.actor, context.previousTarget
    local limit = math.max(1, math.floor(context.utility.config("combatLiveLosChecksPerPulse")))
    local checked, checkedCount, visible = setmetatable({}, { __mode = "k" }), 0, {}
    if previousTarget ~= nil then
        for _, record in ipairs(context) do
            if record.actor == previousTarget then
                local first = context[1]
                if record.targetRule == "priority" and first ~= record and first.activeGrappler then
                    checkedCount = TargetScoring.checkSight(actor, first, checked)
                end
                if checkedCount < limit then
                    checkedCount = checkedCount + TargetScoring.checkSight(actor, record, checked)
                end
                break
            end
        end
    end
    for _, record in ipairs(context) do
        if checkedCount >= limit then break end
        checkedCount = checkedCount + TargetScoring.checkSight(actor, record, checked)
    end
    -- The private candidate list also owns the scoring context. Clear its
    -- numeric entries during this existing output pass before recycling it.
    for index = 1, #context do
        local record = context[index]
        if record.liveLosValidated == true then visible[#visible + 1] = record end
        context[index] = nil
    end
    return visible
end

function Combat.scoreTargets(actor, player, snapshot, previousTarget)
    local utility = U()
    local now = utility.nowMs()
    local state = stateFor(actor)
    local cohort = state.cohortKey or combatCohortKey(actor, player)
    if type(snapshot) ~= "table" or type(snapshot.threats) ~= "table" then return {} end
    local context = TargetScoring.acquire(state, actor, player, snapshot, utility)
    context.now, context.state, context.cohort, context.previousTarget = now, state, cohort, previousTarget
    TargetScoring.prepare(context)
    TargetScoring.collect(context)
    if context.hasPriority then TargetScoring.markGrapplers(context, utility) end
    table.sort(context, TargetScoring.higherScore)
    local visible = TargetScoring.validate(context)
    TargetScoring.recycle(state, context)
    return visible
end

local function addNearbyGrounded(actor, player, snapshot, scored)
    local utility = U()
    local x, y, z = utility.position(actor)
    if not x then return end
    local state, context = states[actor], nil
    local targetRules = SC.TargetRules and SC.TargetRules.enabled
    local seen = setmetatable({}, { __mode = "k" })
    for _, threat in ipairs(scored) do seen[threat.actor] = true end
    for dx = -1, 1 do
        for dy = -1, 1 do
            local square = utility.gridSquare(x + dx, y + dy, z)
            utility.squareMovingObjects(square, function(value)
                if not seen[value] and utility.isZombie(value) and not utility.isDead(value)
                    and not utility.isCorpseProxy(value)
                    and utility.sameFloor(actor, value)
                    and (boolCall(value, "isOnFloor") or boolCall(value, "isProne")) then
                    local disposition = targetRules and SC.ZombieFacts.get(value).targetRule or nil
                    if disposition == "ignore" or not canSeeCombatTarget(actor, value, square,
                        utility.distanceSq(actor, value)) then return end
                    seen[value] = true
                    local record = {
                        actor = value,
                        square = square,
                        distanceSq = utility.distanceSq(actor, value),
                        visible = true,
                        obstructed = false,
                        attacking = false,
                        grounded = true,
                        fallen = true,
                    }
                    if not context then context = TargetScoring.acquire(state, actor, player, snapshot, utility) end
                    record.score, record.bearing, record.facingDot, record.bearingScore =
                        TargetScoring.base(context, record)
                    if disposition == "priority" then
                        record.targetRule = "priority"
                        record.score = record.score + TargetScoring.priorityBonus
                        context.hasPriority = true
                    end
                    scored[#scored + 1] = record
                end
            end, 10)
        end
    end
    if context and context.hasPriority then TargetScoring.markGrapplers(scored, utility) end
    table.sort(scored, TargetScoring.higherScore)
    if context then TargetScoring.recycle(state, context) end
end

-- A friend on the move can walk into a blow that was clear when it began: a
-- swing takes about 0.4 s to land, and a fellow running in to help covers most
-- of a metre in that time. Keep each friend's recent velocity and return where
-- it will be when the blow lands, or nil for one standing still.
Combat._friendMotion = setmetatable({}, { __mode = "k" })
function Combat._friendLead(friendly, x, y, now, leadMs)
    local utility = U()
    local motion = Combat._friendMotion
    local sample = motion[friendly]
    if sample == nil or now < sample.t or now - sample.t > 1000 then
        motion[friendly] = { x = x, y = y, t = now, vx = 0, vy = 0 }
        return nil
    end
    if now - sample.t >= 150 then
        local dt = (now - sample.t) / 1000
        sample.vx, sample.vy = (x - sample.x) / dt, (y - sample.y) / dt
        sample.x, sample.y, sample.t = x, y, now
    end
    local speed = math.sqrt(sample.vx * sample.vx + sample.vy * sample.vy)
    if speed < (utility.config("friendlyFireMeleeLeadMinSpeed")) then return nil end
    local lead = (leadMs or utility.config("friendlyFireMeleeLeadMs")) / 1000
    local travel = math.min(speed * lead, utility.config("friendlyFireMeleeLeadMax"))
    return x + sample.vx / speed * travel, y + sample.vy / speed * travel
end

-- The same lead for a person being fought: where it will be when a blow
-- swung now lands, or nil while it stands still (SCFactionBehavior judges
-- a swing at a person from there).
Combat.leadPosition = Combat._friendLead

-- A blow lands about 0.4 s after it starts. A body walking off (a zombie
-- going for someone else, a person running) is out of reach by then: live in
-- 0.27.473 eight swings in a row at an NPC lunging after the player landed on
-- nothing. True when the body will be beyond this reach at the blow, or
-- leadMs from now for one that lands sooner (a shove).
function Combat.leavesReach(actor, target, reach, now, leadMs)
    local utility = U()
    local ax, ay = utility.position(actor)
    local tx, ty = utility.position(target)
    if ax == nil or tx == nil or not tonumber(reach) then return false end
    local x, y = Combat._friendLead(target, tx, ty, now, leadMs)
    return x ~= nil and (x - ax) ^ 2 + (y - ay) ^ 2 > reach * reach
end

function Combat.friendlyFireBlocked(actor, target, context)
    local utility = U()
    if utility.config("friendlyFire") == true then return false end
    if not utility.sameFloor(actor, target) then return true end
    context = type(context) == "table" and context or {}
    local melee = context.kind == "melee"
    local corridor = melee and (utility.config("friendlyFireMeleeCorridor"))
        or (utility.config("friendlyFireCorridor"))
    local corridorSq = corridor * corridor
    local ax, ay = utility.position(actor)
    -- A side step asks the same question from the spot it would stand on.
    local origin = tonumber(context.originX) ~= nil and tonumber(context.originY) ~= nil
    if origin then ax, ay = tonumber(context.originX), tonumber(context.originY) end
    local tx, ty = utility.position(target)
    local dx, dy = ax and tx and tx - ax, ay and ty and ty - ay
    local length = dx and math.sqrt(dx * dx + dy * dy) or 0
    local primary = melee and select(1, utility.call(actor, "getPrimaryHandItem"))
    local angle = primary and select(1, utility.call(primary, "getMinAngle"))
    -- A shove is always a bare-handed blow in Build 42, whatever is held:
    -- a wider arc (MinAngle 0.5) and a shorter reach (1.1 m).
    local shove = melee and context.shove == true
    if shove then angle = utility.config("friendlyFireShoveMinAngle") end
    local frontArc = melee and type(angle) == "number" and angle >= 0 and length >= 0.3
    local beyond = melee and tonumber(context.beyondReach) or nil
    -- The native melee hit list holds only characters inside the weapon's
    -- cone (facing dot at least MinAngle) and within MaxRange x RangeMod,
    -- measured to the nearest bone. A standing swing drops every prone body;
    -- a floor attack (stomp or swing at a downed zombie) keeps only prone
    -- ones. Test exactly that, with slack for bones and facing, instead of a
    -- corridor along the line: the line ends at the zombie, so a friend in
    -- contact with it vetoed every swing from every side, and a crowd round
    -- a downed zombie held one another off it for the rest of the fight.
    local reach
    if frontArc and utility.config("friendlyFireMeleeEngineCone") ~= false then
        if shove then
            reach = utility.config("friendlyFireShoveRange")
        else
            local maxRange = tonumber((select(1, utility.call(primary, "getMaxRange", actor))))
            local rangeMod = tonumber((select(1, utility.call(primary, "getRangeMod", actor)))) or 1
            if maxRange and maxRange > 0 then reach = maxRange * (rangeMod > 0 and rangeMod or 1) end
        end
    end
    local coneLimit, reachLimit, bodyRadius, floorSwing
    if reach then
        coneLimit = math.acos(math.min(1, angle))
            + math.rad(utility.config("friendlyFireMeleeAngleSlack"))
        reachLimit = reach + (utility.config("friendlyFireMeleeReachSlack"))
        bodyRadius = utility.config("friendlyFireMeleeBodyRadius")
        floorSwing = context.floorAttack == true or boolCall(target, "isOnFloor")
    end
    local now = reach and utility.nowMs() or 0
    -- A body still turning to the target swings somewhere along the way:
    -- the blow covers the whole arc from where it looks now to the target.
    local sweep = reach and tonumber(context.sweepFromAngle) or nil
    local function wrapAngle(value) return (value + math.pi) % (2 * math.pi) - math.pi end
    local sweepDelta = sweep and wrapAngle(math.atan2(dy, dx) - sweep)
    local function inBlow(x, y)
        local fx, fy = x - ax, y - ay
        local gap = math.sqrt(fx * fx + fy * fy)
        if gap >= reachLimit then return false end
        if gap <= bodyRadius * 2 then return true end
        local cosine = (fx * dx + fy * dy) / (gap * length)
        local off = math.acos(math.max(-1, math.min(1, cosine)))
        if sweep then
            local rel = wrapAngle(math.atan2(fy, fx) - sweep)
            local inside = sweepDelta >= 0 and rel >= 0 and rel <= sweepDelta
                or sweepDelta < 0 and rel <= 0 and rel >= sweepDelta
            off = inside and 0 or math.min(off, math.abs(rel))
        end
        return off <= coneLimit + math.asin(math.min(1, bodyRadius / gap))
    end
    local function blocks(friendly)
        if not friendly or friendly == actor or friendly == target then return false end
        if not utility.sameFloor(actor, friendly) then return false end
        -- The native swing cannot reach a friend farther away than this.
        if beyond then
            if not origin then
                if utility.distanceSq(actor, friendly) >= beyond * beyond then return false end
            else
                local x, y = utility.position(friendly)
                if x == nil or (x - ax) ^ 2 + (y - ay) ^ 2 >= beyond * beyond then return false end
            end
        end
        if reach then
            local x, y = utility.position(friendly)
            if x == nil then return true end
            -- On the floor until the get-up animation ends. One already
            -- rising may stand, and one falling may land, before the swing
            -- does; either counts for both kinds of swing.
            local label = utility.objectLabel(select(1, utility.call(friendly, "getCurrentState")))
            local lying = boolCall(friendly, "isOnFloor")
            local changing = lying and string.find(label, "GetUp", 1, true) ~= nil
                or not lying and (boolCall(friendly, "isKnockedDown")
                    or string.find(label, "KnockedDown", 1, true) ~= nil
                    or string.find(label, "FallDown", 1, true) ~= nil)
            if not changing and lying ~= (floorSwing == true) then return false end
            if inBlow(x, y) then return true end
            local leadX, leadY = Combat._friendLead(friendly, x, y, now)
            return leadX ~= nil and inBlow(leadX, leadY)
        end
        if frontArc then
            local x, y = utility.position(friendly)
            -- The native melee cone faces forward. A separated rear guard
            -- cannot be struck by it; the clamped segment's start cap used to
            -- veto every swing merely because that guard stood behind us.
            if x and (x - ax)^2 + (y - ay)^2 >= 0.55^2
                and (x - ax) * dx + (y - ay) * dy < -0.1 * length then return false end
        end
        return utility.pointSegmentDistanceSq(friendly,
            origin and { x = ax, y = ay } or actor, target) <= corridorSq
    end
    local player = context.player
    if blocks(player) then return true, player end
    for _, friendly in ipairs(type(context.allies) == "table" and context.allies or {}) do
        if blocks(friendly) then return true, friendly end
    end
    if context.liveFirearm and SC.Registry and type(SC.Registry.snapshot) == "function" then
        for _, record in ipairs(SC.Registry.snapshot()) do
            local friendly = record.actor
            if blocks(friendly) and not (record.runtime and record.runtime.inactive)
                and not utility.isDead(friendly) and Combat.firearmCandidateProtected(actor, friendly) then
                return true, friendly
            end
        end
    end
    local snapshot = context.snapshot
    if snapshot then
        local protected = type(snapshot.protectedActors) == "table"
            and snapshot.protectedActors or snapshot.allies
        for _, row in ipairs(type(protected) == "table" and protected or {}) do
            local stillProtected = true
            if row.relationship ~= nil and SC.Factions
                and type(SC.Factions.isProtectedBetween) == "function" then
                local ok, value = pcall(SC.Factions.isProtectedBetween,
                    actor, row.actor, player)
                stillProtected = ok and value == true
            end
            if stillProtected and blocks(row.actor) then return true, row.actor end
        end
    end
    return false
end

-- Called inside the bridge-owned native firearm collision. The intended
-- target is useful for a last lane check, but it is not a native hit receipt.
function Combat.firearmCommitPolicy(actor, target)
    local native = SC.NativeActions
    local shot, authored
    if native and native.consumePurdyWindowShot then
        shot, authored = native.consumePurdyWindowShot(actor, target)
    end
    local commands = SC.Commands and SC.Commands.peekExisting and SC.Commands.peekExisting(actor)
    if commands and commands.holdFire == true then return "hold_fire" end
    local utility = U()
    if target == nil or utility.isGoneTarget(target) then return "attack_target_unavailable" end
    if authored then
        if Combat.firearmCandidateProtected(actor, target) then return "friendly_attack_target" end
        local purdy = SC.OddballPurdy
        if not shot or not purdy or not purdy.validateWindowCommit
            or not purdy.validateWindowCommit(actor, target, shot) then return "purdy_window_shot_invalid" end
        return "protect"
    end
    if utility.config("friendlyFire") == true then return "allow" end
    if Combat.firearmCandidateProtected(actor, target) then return "friendly_attack_target" end
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0)
    if Combat.friendlyFireBlocked(actor, target, { player = player, kind = "ranged", liveFirearm = true }) then
        return "friendly_in_attack_lane"
    end
    return "protect"
end

function Combat.firearmCandidateProtected(actor, candidate)
    local utility = U()
    -- Named/friendly external humans can share ordinary zombie native types.
    if utility.instanceOf(candidate, "IsoAnimal")
        or utility.instanceOf(candidate, "IsoZombie") and not utility.isExternalHuman(candidate) then return false end
    if SC.NativeActions and SC.NativeActions.isAuthorizedFinalFirearmTarget
        and SC.NativeActions.isAuthorizedFinalFirearmTarget(actor, candidate) then return false end
    if not SC.Factions or type(SC.Factions.firearmTargetProtected) ~= "function" then return true end
    return SC.Factions.firearmTargetProtected(actor, candidate)
end

local function lineBlockedByFriendly(actor, target, player, snapshot, kind, floorAttack, shove, allies)
    return Combat.friendlyFireBlocked(actor, target, {
        player = player, snapshot = snapshot, allies = allies, kind = kind or "ranged",
        floorAttack = floorAttack == true, shove = shove == true,
    })
end

-- When two companions converge on one fallen zombie, the ordinary melee lane
-- check correctly stops both attacks. Move the less suitable finisher out of
-- that lane; keep the veto in force until its actual position has cleared.
local function groundedLaneYield(actor, target, partner, snapshot, maximum)
    local utility = U()
    local ax, ay, az = utility.position(actor)
    local tx, ty = utility.position(target)
    local px, py = utility.position(partner)
    if ax == nil or tx == nil or px == nil or SC.Navigation == nil
        or type(SC.Navigation.openSegment) ~= "function" then return nil end
    local alongX, alongY = tx - px, ty - py
    local length = math.sqrt(alongX * alongX + alongY * alongY)
    if length < 0.05 then
        alongX, alongY = tx - ax, ty - ay
        length = math.sqrt(alongX * alongX + alongY * alongY)
    end
    if length < 0.05 then alongX, alongY, length = 1, 0, 1 end
    alongX, alongY = alongX / length, alongY / length
    local side = utility.stableHash(utility.idOf(actor)) % 2 == 0 and 1 or -1
    local awayX, awayY = ax - tx, ay - ty
    local awayLength = math.sqrt(awayX * awayX + awayY * awayY)
    if awayLength < 0.05 then awayX, awayY = -alongX, -alongY
    else awayX, awayY = awayX / awayLength, awayY / awayLength end
    local directions = {
        { -alongY * side, alongX * side },
        { alongY * side, -alongX * side },
        { awayX, awayY },
    }
    local corridor = (utility.config("friendlyFireMeleeCorridor")) + 0.2
    local friendly = type(snapshot) == "table"
        and (snapshot.protectedActors or snapshot.allies) or nil
    local radius = math.max(corridor + 0.12,
        math.min((tonumber(maximum) or 1.35) - 0.1, 1.25))
    local candidates = {
        { tx + directions[1][1] * radius, ty + directions[1][2] * radius },
        { tx + directions[2][1] * radius, ty + directions[2][2] * radius },
    }
    -- Short weapons and boots cannot share a safe strike arc at the same time.
    -- The fallback still opens the lane for the nearer companion's finisher.
    for _, step in ipairs({ 1.2, 1.8 }) do
        for _, direction in ipairs(directions) do
            candidates[#candidates + 1] = {
                ax + direction[1] * step, ay + direction[2] * step,
            }
        end
    end
    for _, candidate in ipairs(candidates) do
        local x, y = candidate[1], candidate[2]
        local point = { x = x, y = y, z = az }
        local clear = utility.pointSegmentDistanceSq(point, partner, target)
            > corridor * corridor
            and utility.distanceSq(point, partner) > 0.75 * 0.75
        if clear and type(friendly) == "table" then
            for _, row in ipairs(friendly) do
                local other = type(row) == "table" and row.actor or nil
                if other and other ~= actor and utility.sameFloor(actor, other)
                    and utility.distanceSq(point, other) <= 0.75 * 0.75 then
                    clear = false
                    break
                end
            end
        end
        if clear and SC.Navigation.openSegment(actor, x, y, az) then
            return x - ax, y - ay
        end
    end
    return nil
end

-- Where to stand to strike a zombie with no friend in the blow. Spots lie
-- on a ring round the zombie inside the weapon's reach, nearest arc first,
-- and each is judged by the same native hit-list test as the swing itself:
-- a friend in contact with the zombie is out of the cone only from about a
-- third of the way round it. A spot more than a quarter turn away is reached
-- through a waypoint a quarter turn along the ring, so the fighter walks
-- round the zombie, not through it. Returns the move and the spot.
function Combat.clearSwingSpot(actor, target, snapshot, now, options)
    local utility = U()
    options = type(options) == "table" and options or {}
    if not SC.CombatSquad or type(SC.CombatSquad.safePosition) ~= "function"
        or type(snapshot) ~= "table" then return nil end
    local ax, ay, az = utility.position(actor)
    local tx, ty = utility.position(target)
    if ax == nil or tx == nil then return nil end
    local radius = tonumber(options.radius)
    if radius == nil then
        local primary = select(1, utility.call(actor, "getPrimaryHandItem"))
        local maxRange = primary and tonumber((select(1, utility.call(primary, "getMaxRange", actor))))
        radius = maxRange and maxRange - 0.25 or 1.0
    end
    radius = utility.clamp(radius, 0.75, 1.2)
    local here = math.sqrt((ax - tx) ^ 2 + (ay - ty) ^ 2)
    local mine = math.atan2(ay - ty, ax - tx)
    local step = math.rad(utility.clamp(utility.config("combatSwingSpotStepDegrees"), 10, 90))
    local quarter = math.rad(utility.clamp(utility.config("combatSwingSpotMaxTurnDegrees"), 30, 120))
    -- The nearest clear arc wins, which is the side away from the friend;
    -- a side already being walked wins a tie, so the fighter does not dither.
    local first = tonumber(options.side) == -1 and -1 or 1
    local context = { kind = "melee", player = options.player, allies = options.allies,
        snapshot = snapshot, floorAttack = options.floorAttack == true }
    local relaxed = { engagedElsewhere = true }
    local count = math.floor(math.pi / step + 0.001)
    for index = 1, count do
        local arc = index * step
        for _, side in ipairs(arc >= math.pi - 0.001 and { first } or { first, -first }) do
            local bearing = mine + side * arc
            local sx, sy = tx + math.cos(bearing) * radius, ty + math.sin(bearing) * radius
            context.originX, context.originY = sx, sy
            if not Combat.friendlyFireBlocked(actor, target, context) then
                local gx, gy = sx, sy
                if arc > quarter + 0.001 then
                    local around = mine + side * quarter
                    local ring = utility.clamp(here, radius, radius + 0.5)
                    gx, gy = tx + math.cos(around) * ring, ty + math.sin(around) * ring
                end
                if SC.CombatSquad.safePosition(actor, target, gx, gy, az,
                    snapshot, now, relaxed) then
                    return gx - ax, gy - ay, sx, sy, side
                end
            end
        end
    end
    return nil
end

-- Walking straight at a zombie that is on a friend ends beside the friend,
-- with the friend in the blow, and the fighter then stands holding its swing.
-- When that straight approach would end blocked, aim it at a clear spot.
-- Returns the spot and the ring radius it lies on.
function Combat.approachSwingSpot(actor, player, snapshot, target, spacing, now, state)
    local utility = U()
    if target == nil or utility.config("combatSwingSpotApproach") == false then return nil end
    local facts = SC.ZombieFacts and SC.ZombieFacts.get(target) or nil
    local victim = type(facts) == "table" and facts.target or nil
    if victim == nil or victim == actor or facts.posture ~= "standing"
        or utility.isDead(victim) or not utility.sameFloor(victim, target) then return nil end
    local ax, ay = utility.position(actor)
    local tx, ty = utility.position(target)
    local vx, vy = utility.position(victim)
    if ax == nil or tx == nil or vx == nil then return nil end
    local here = math.sqrt((ax - tx) ^ 2 + (ay - ty) ^ 2)
    if here < 0.05 or here > (utility.config("combatSwingSpotApproachDistance")) then
        return nil
    end
    local radius = utility.clamp(tonumber(spacing) or 1.0, 0.75, 1.2)
    local blocked = Combat.friendlyFireBlocked(actor, target, {
        kind = "melee", player = player, snapshot = snapshot,
        originX = tx + (ax - tx) / here * radius, originY = ty + (ay - ty) / here * radius,
    })
    if not blocked then return nil end
    local prior = type(state) == "table" and state.swingSpot or nil
    local side = prior and prior.target == target and (prior.untilAt or 0) > now and prior.side or nil
    local dx, dy, _, _, chosen = Combat.clearSwingSpot(actor, target, snapshot, now, {
        player = player, side = side, radius = radius,
    })
    if dx == nil then return nil end
    if type(state) == "table" then
        state.swingSpot = { target = target, side = chosen,
            untilAt = now + (utility.config("combatSwingSpotHoldMs")) }
    end
    return ax + dx, ay + dy, radius
end

-- A blocked upright strike must lead to a side step, not an idle companion
-- watching the front fighter take every bite. The real lane veto still runs
-- after movement, so this only picks a place to try the next strike from.
local function uprightLaneYield(actor, target, blocker, snapshot, now, player, state)
    if not blocker then return nil end
    local spot = type(state) == "table" and state.swingSpot or nil
    local side = spot and spot.target == target and (spot.untilAt or 0) > now and spot.side or nil
    local dx, dy, _, _, chosen = Combat.clearSwingSpot(actor, target, snapshot, now, {
        player = player, side = side,
    })
    if dx ~= nil and type(state) == "table" then
        state.swingSpot = { target = target, side = chosen,
            untilAt = now + (U().config("combatSwingSpotHoldMs")) }
    end
    return dx, dy
end

Combat._uprightLaneYieldForTests = uprightLaneYield

-- A ring of fellows round one zombie holds every swing for a friend across
-- it, and nobody strikes: the last zombie of a fight could stand for most of
-- a minute with six fellows round it. A fellow held off it, with no clear
-- spot and two or more others close round it, steps back out of the ring for
-- a moment, unless the zombie is after it. The one being bitten gets room to
-- shove it down; the others come back once the ring has thinned. A zombie on
-- the player is left to the ordinary rules.
-- A fellow whose swing at the zombie on it is blocked by a friend shoves that
-- zombie instead, when the shove is clear: a shove is bare-handed, with a
-- 1.1 m reach against a crowbar's 1.65 m, so a friend fighting the same
-- zombie from its far side is out of it. Its arc is wider, so a friend beside
-- the fellow still holds it. Live, fellows that died
-- spent 42-47 percent of the time a zombie was on them holding a blocked
-- swing, and survivors 22-28 percent.
function Combat.blockedSwingShove(actor, target, distance, player, snapshot, blockedCheck)
    local utility = U()
    if type(target) ~= "table" or target.actor == nil
        or utility.config("combatBlockedSwingShove") == false then return false end
    if (tonumber(distance) or math.huge) > (utility.config("combatShoveDistance")) then
        return false
    end
    local facts = SC.ZombieFacts and SC.ZombieFacts.get(target.actor) or nil
    if type(facts) == "table" and facts.posture ~= nil and facts.posture ~= "standing" then
        return false
    end
    local onMe = type(facts) == "table" and facts.target == actor or target.attacking == true
    if not onMe then return false end
    return not (blockedCheck or lineBlockedByFriendly)(actor, target.actor, player, snapshot,
        "melee", false, true)
end

function Combat.makeRoom(actor, target, player, snapshot, now, state)
    local utility = U()
    if target == nil or type(snapshot) ~= "table" or type(state) ~= "table"
        or utility.config("combatMakeRoom") == false then return nil end
    local facts = SC.ZombieFacts and SC.ZombieFacts.get(target) or nil
    local victim = type(facts) == "table" and facts.target or nil
    if victim == actor or player ~= nil and victim == player
        or type(facts) == "table" and facts.posture ~= nil and facts.posture ~= "standing" then
        return nil
    end
    local ax, ay, az = utility.position(actor)
    local tx, ty = utility.position(target)
    if ax == nil or tx == nil then return nil end
    local crowd = utility.config("combatMakeRoomCrowdRadius")
    local others = 0
    for _, row in ipairs(type(snapshot.allies) == "table" and snapshot.allies or {}) do
        local other = type(row) == "table" and row.actor or nil
        if other ~= nil and other ~= actor and not utility.isDead(other)
            and utility.sameFloor(other, target) then
            local ox, oy = utility.position(other)
            if ox ~= nil and (ox - tx) ^ 2 + (oy - ty) ^ 2 <= crowd * crowd then
                others = others + 1
            end
        end
    end
    if others < (utility.config("combatMakeRoomMinOthers")) then return nil end
    local here = math.sqrt((ax - tx) ^ 2 + (ay - ty) ^ 2)
    local back = utility.config("combatMakeRoomDistance")
    if here < 0.05 or here >= back - 0.1 then return nil end
    local gx, gy = tx + (ax - tx) / here * back, ty + (ay - ty) / here * back
    if not (SC.CombatSquad and type(SC.CombatSquad.safePosition) == "function"
        and SC.CombatSquad.safePosition(actor, target, gx, gy, az, snapshot, now,
            { engagedElsewhere = true })) then
        return nil
    end
    state.makeRoom = { target = target,
        untilAt = now + (utility.config("combatMakeRoomHoldMs")) }
    return gx - ax, gy - ay
end

-- A swing held for a friend in the way is wasted while another zombie in
-- reach can be struck cleanly from where the fighter stands. Pick the best
-- scored of those: upright, seen this pulse, inside the weapon's band and
-- with no friend in the blow. A few lane checks at most per pulse.
function Combat.clearAlternativeTarget(actor, player, snapshot, scored, current, weapon)
    local utility = U()
    if utility.config("combatClearRetarget") == false or type(scored) ~= "table"
        or type(weapon) ~= "table" or weapon.ranged or weapon.item == nil then return nil end
    local swingMin, swingMax = Combat.meleeRange(actor, weapon.item)
    if swingMin == nil or swingMax == nil then return nil end
    local currentActor = type(current) == "table" and current.actor or nil
    local checked = 0
    for _, record in ipairs(scored) do
        local other = record.actor
        if other ~= nil and other ~= currentActor and record.liveLosValidated == true
            and record.obstructed ~= true and not groundedTarget(other)
            and not utility.isGoneTarget(other) and utility.sameFloor(actor, other) then
            local distance = math.sqrt(tonumber(record.distanceSq) or utility.distanceSq(actor, other))
            if distance >= swingMin + 0.05 and distance <= swingMax then
                if not lineBlockedByFriendly(actor, other, player, snapshot, "melee") then
                    return record, distance
                end
                checked = checked + 1
                if checked >= (utility.config("combatClearRetargetChecks")) then return nil end
            end
        end
    end
    return nil
end

local function activeGroundedLaneClaim(target, now)
    local claim = target and groundedLaneClaims[target] or nil
    if claim and ((claim.untilAt or 0) <= now or U().isDead(target)
        or U().isDead(claim.finisher) or U().isDead(claim.yielder)
        or not (boolCall(target, "isOnFloor") or boolCall(target, "isProne")
            or boolCall(target, "isCrawling"))) then
        groundedLaneClaims[target] = nil
        return nil
    end
    return claim
end

-- A distance advantage can change while the yielded companion is stepping
-- sideways. Keep one finisher for this short window so the pair does not swap
-- jobs each decision tick and walk back into the same blocked strike lane.
local function groundedLaneClaim(actor, target, partner, role, now)
    local prior = activeGroundedLaneClaim(target, now)
    if prior and (prior.finisher == actor and prior.yielder == partner
        or prior.finisher == partner and prior.yielder == actor) then
        return prior, false
    end
    local mine, theirs = U().distanceSq(actor, target), U().distanceSq(partner, target)
    local yielder
    if mine > theirs + 0.16 then yielder = actor
    elseif theirs > mine + 0.16 then yielder = partner
    else yielder = role == "primary" and partner or actor end
    local claim = {
        finisher = yielder == actor and partner or actor,
        yielder = yielder,
        untilAt = now + math.max(500,
            U().config("combatGroundedLaneYieldMs")),
    }
    groundedLaneClaims[target] = claim
    return claim, true
end

Combat._groundedLaneClaimForTests = groundedLaneClaim
Combat._groundedLaneYieldForTests = groundedLaneYield

SC.CombatActionTypes.bindGroundedLane(activeGroundedLaneClaim)
local function retainGroundedLaneAction(actor, target, chosen, now, row)
    row = row or SC.CombatActionTypes.of(chosen)
    local lane = row and row.findGroundedLane(target, now)
    if not lane or lane.yielder ~= actor then return chosen end
    local ax, ay, az = U().position(actor)
    local goalX, goalY = lane.goalX, lane.goalY
    if ax ~= nil and goalX ~= nil
        and (goalX - ax) ^ 2 + (goalY - ay) ^ 2 > 0.25 * 0.25
        and SC.Navigation and type(SC.Navigation.openSegment) == "function"
        and SC.Navigation.openSegment(actor, goalX, goalY, az) then
        return { kind = "kite", score = chosen.score,
            moveX = goalX - ax, moveY = goalY - ay, floorLaneYield = true }
    end
    return { kind = "hold_range", score = chosen.score,
        floorLaneYield = true }
end

Combat._retainGroundedLaneActionForTests = retainGroundedLaneAction

local function medicalPressure(actor)
    local medical = SC.Medical
    local assess = type(medical) == "table"
        and (medical.assessCached or medical.assess) or nil
    if type(assess) == "function" then
        local ok, assessment = pcall(assess, actor, nil, 100)
        if ok and type(assessment) == "table" then
            return assessment, assessment.bleedingCount * 0.8
                + math.max(0, 45 - assessment.health) / 15
                + assessment.woundCount * 0.15
        end
    end
    return { health = U().nativeHealth(actor), bleedingCount = 0, woundCount = 0 }, 0
end

local function healthySupportCount(actor, snapshot)
    local utility = U()
    if type(snapshot.squadPlan) == "table" then
        return tonumber(snapshot.squadPlan.supportCount) or 0
    end
    local count = 0
    local radius = utility.config("combatAllySupportRadius")
    local radiusSq = radius * radius
    for _, ally in ipairs(snapshot.allies or {}) do
        local stillAllied = true
        if ally.relationship ~= nil and SC.Factions
            and type(SC.Factions.areAlliesBetween) == "function" then
            local player = type(snapshot.player) == "table" and snapshot.player.actor or nil
            local ok, value = pcall(SC.Factions.areAlliesBetween,
                actor, ally.actor, player)
            stillAllied = ok and value == true
        end
        local downed = false
        if SC.Medical and type(SC.Medical.isDowned) == "function" then
            local ok, value = pcall(SC.Medical.isDowned, ally.actor)
            downed = ok and value == true
        end
        -- Base Watch and expedition leaders may be their own player anchor.
        -- That identity is never another pair of hands in a solo fight.
        if stillAllied and ally.actor and ally.actor ~= actor and not downed
            and utility.sameFloor(actor, ally.actor)
            and (tonumber(ally.distanceSq) or utility.distanceSq(actor, ally.actor)) <= radiusSq
            and (tonumber(ally.health) or utility.nativeHealth(ally.actor)) > 30 then count = count + 1 end
    end
    local player = type(snapshot.player) == "table" and snapshot.player or nil
    if player and player.available and player.actor and player.actor ~= actor
        and not utility.isDead(player.actor)
        and utility.sameFloor(actor, player.actor) and utility.distanceSq(actor, player.actor) <= radiusSq
        and (tonumber(player.health) or utility.nativeHealth(player.actor)) > 30 then count = count + 1 end
    return count
end

local function actorIsIndoor(actor)
    local square = U().squareOf(actor)
    local room, ok = U().call(square, "getRoom")
    return ok and room ~= nil
end

local meleePerks = {
    Axe = true, Blunt = true, LongBlade = true, LongBlunt = true,
    SmallBlade = true, SmallBlunt = true, Spear = true,
}
local nativeMeleePerks = {
    { "AXE", "Axe" }, { "BLUNT", "Blunt" },
    { "LONG_BLADE", "LongBlade" }, { "SMALL_BLADE", "SmallBlade" },
    { "SMALL_BLUNT", "SmallBlunt" }, { "SPEAR", "Spear" },
}

weaponSkill = function(actor, weapon)
    if not weapon then return 0, "Unarmed" end
    if weapon.ranged then return U().perkLevel(actor, "Aiming", 0), "Aiming" end
    local best, bestName, recognized = 0, "Melee", false
    -- Build 42.22 uses registered WeaponCategory objects, not getCategories().
    -- Ask the held item so instance overrides also count. A known level zero
    -- stays zero: "Sledgehammer" must never guess SmallBlunt from its name.
    if WeaponCategory ~= nil then
        for _, entry in ipairs(nativeMeleePerks) do
            local okay, category = pcall(function() return WeaponCategory[entry[1]] end)
            if okay and category ~= nil
                and select(1, U().call(weapon.item, "isOfWeaponCategory", category)) == true then
                local level = U().perkLevel(actor, entry[2], 0)
                if not recognized or level > best then best, bestName = level, entry[2] end
                recognized = true
            end
        end
    end
    if recognized then return best, bestName end
    local categories, ok = U().call(weapon.item, "getCategories")
    if ok and categories then
        U().each(categories, 12, function(category)
            local name = tostring(category)
            if meleePerks[name] then
                local level = U().perkLevel(actor, name, 0)
                if not recognized or level > best then best, bestName = level, name end
                recognized = true
            end
        end)
    end
    if recognized then return best, bestName end
    local itemType = string.lower(tostring(weapon.type or ""))
    local inferred = string.find(itemType, "axe", 1, true) and "Axe"
        or (string.find(itemType, "knife", 1, true)
            or string.find(itemType, "blade", 1, true)) and "SmallBlade"
        or (string.find(itemType, "hammer", 1, true)
            or string.find(itemType, "club", 1, true)) and "SmallBlunt"
        or (string.find(itemType, "bat", 1, true)
            or string.find(itemType, "crowbar", 1, true)) and "Blunt"
        or nil
    if inferred then return U().perkLevel(actor, inferred, 0), inferred end
    return 0, bestName
end

local function footingRisk(actor)
    local utility = U()
    local square = utility.squareOf(actor)
    if not square then return 8, { squareMissing = true } end
    local tree, treeOk = utility.call(square, "HasTree")
    local crowd, corpses = 0, 0
    utility.squareMovingObjects(square, function(value)
        if value ~= actor and not utility.isDead(value) then crowd = crowd + 1 end
    end, 12)
    utility.squareStaticMovingObjects(square, function(value)
        if utility.isDead(value) or utility.instanceOf(value, "IsoDeadBody") then
            corpses = corpses + 1
        end
    end, 12)
    local risk = (treeOk and tree == true) and 8 or 0
    risk = risk + math.max(0, crowd - 1) * 4 + math.min(corpses, 3) * 1.5
    return risk, { tree = treeOk and tree == true, crowd = crowd, corpses = corpses }
end

-- A compact, inspectable model of what a competent player considers before
-- committing to another exchange. Internal state controls how much danger the
-- companion can absorb; the local geometry and squad situation control how
-- quickly that capacity is spent.
function Combat.readiness(actor, snapshot, weapon, commands)
    local utility = U()
    snapshot = type(snapshot) == "table" and snapshot or {}
    commands = type(commands) == "table" and commands or commandState(actor)
    local assessment, woundPressure = medicalPressure(actor)
    local endurance = utility.clamp(
        utility.characterStatValue(actor, "ENDURANCE", 0.5), 0, 1)
    local panic = utility.clamp(utility.moodleLevel(actor, "PANIC", 0), 0, 4)
    local pain = utility.clamp(utility.moodleLevel(actor, "PAIN", 0), 0, 4)
    local tired = utility.clamp(utility.moodleLevel(actor, "TIRED", 0), 0, 4)
    local heavyLoad = utility.clamp(utility.moodleLevel(actor, "HEAVY_LOAD", 0), 0, 4)
    local relationshipStress = utility.clamp(tonumber(commands.stress) or 0, 0, 100)
    local nativeStress = utility.characterStatValue(
        actor, "STRESS", relationshipStress / 100)
    local stress = utility.clamp(math.max(relationshipStress, nativeStress * 100), 0, 100)
    local morale = utility.clamp(tonumber(commands.morale) or 55, 0, 100)
    local strength = utility.clamp(utility.perkLevel(actor, "Strength", 5), 0, 10)
    local fitness = utility.clamp(utility.perkLevel(actor, "Fitness", 5), 0, 10)
    local nimble = utility.clamp(utility.perkLevel(actor, "Nimble", 0), 0, 10)
    local skill, skillName = weaponSkill(actor, weapon)
    local support = healthySupportCount(actor, snapshot)
    local immediate = tonumber(snapshot.reachableImmediateCount)
        or tonumber(snapshot.closeImmediateCount)
        or tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})
    local close = tonumber(snapshot.reachableCloseCount)
        or tonumber(snapshot.closeThreatCount) or immediate
    local occupied = tonumber(snapshot.reachableThreatSectors)
        or tonumber(snapshot.occupiedThreatSectors) or 0
    local escapeSquares = snapshot.escapeSquares or {}
    local bestEscape = escapeSquares[1]
    local escapeDanger = bestEscape and (tonumber(bestEscape.danger) or 0) or 3
    local escapeClearance = bestEscape
        and math.sqrt(math.max(0, tonumber(bestEscape.nearestThreatSq) or 0)) or 0
    local localFootingRisk, footing = footingRisk(actor)
    local weaponCost = weapon and math.max(0.1, tonumber(weapon.staminaCost) or 1) or 0.8
    local heavyThreshold = utility.config("combatHeavyWeaponWeight")
    local reserve = (utility.config("combatMinimumEnduranceReserve"))
        + math.max(0, weaponCost - 1) * 0.035
        + math.max(0, 5 - fitness) * 0.018
        + math.max(0, immediate - 1) * 0.03
        + math.max(0, occupied - 1) * 0.035
        + (weapon and (tonumber(weapon.weight) or 0) >= heavyThreshold and 0.05 or 0)
        + (#escapeSquares == 0 and 0.1 or math.min(0.08, escapeDanger * 0.02))
    reserve = utility.clamp(reserve,
        utility.config("combatMinimumEnduranceReserve"),
        utility.config("combatMaximumEnduranceReserve"))
    local skillFitness = weapon and weapon.ranged and skill
        or skill * 0.45 + strength * 0.3 + nimble * 0.25
    local weaponQuality = weapon and utility.clamp(
        (tonumber(weapon.conditionRatio) or 0) * 0.7
            + (weapon.ranged and 0.3 or (tonumber(weapon.sharpness) or 0) * 0.3),
        0, 1) or 0
    local capacity = 1 + support * 1.25 + skillFitness * 0.08
        + fitness * 0.035 + weaponQuality * 0.45
    local internalRisk = (1 - endurance) * 24 + panic * 5 + stress * 0.1
        + pain * 4 + tired * 3 + heavyLoad * 4 + woundPressure * 5
        + math.max(0, 45 - morale) * 0.12
        -- Weapon cost already raises the endurance reserve. It magnifies
        -- actual fatigue; carrying a heavy tool is not exhaustion by itself.
        + math.max(0, weaponCost - 1.5) * 2.5 * (1 - endurance)
    local externalRisk = immediate * 12 + math.max(0, close - capacity) * 8
        + math.max(0, occupied - 1) * 12 + escapeDanger * 5
        + localFootingRisk
    if snapshot.encircled then externalRisk = externalRisk + 22 end
    if #escapeSquares == 0 then externalRisk = externalRisk + 10 end
    if actorIsIndoor(actor) and occupied >= 2 then externalRisk = externalRisk + 6 end
    local staminaCritical = endurance <= reserve
    if staminaCritical then
        internalRisk = internalRisk + (reserve - endurance) * 90 + 10
    end
    local confidence = utility.clamp(50 + skillFitness * 3 + support * 7
        + weaponQuality * 12 + (morale - 50) * 0.25
        - internalRisk * 0.7 - externalRisk * 0.45, 0, 100)
    return {
        health = assessment.health,
        woundPressure = woundPressure,
        endurance = endurance,
        enduranceReserve = reserve,
        staminaCritical = staminaCritical,
        panic = panic,
        pain = pain,
        tired = tired,
        heavyLoad = heavyLoad,
        stress = stress,
        morale = morale,
        strength = strength,
        fitness = fitness,
        nimble = nimble,
        combatSkill = skill,
        combatSkillName = skillName,
        weaponCost = weaponCost,
        weaponQuality = weaponQuality,
        support = support,
        immediate = immediate,
        close = close,
        occupiedSectors = occupied,
        escapeCount = #escapeSquares,
        escapeDanger = escapeDanger,
        escapeClearance = escapeClearance,
        indoors = actorIsIndoor(actor),
        footing = footing,
        internalRisk = internalRisk,
        externalRisk = externalRisk,
        capacity = capacity,
        confidence = confidence,
    }
end

-- A lone armed fighter may take one outer-edge swing while peeling a small
-- group, provided only one zombie can reach them now and the others have not
-- come around the flank. Use the equipped weapon's actual band; a pen cannot
-- make the same opening as a crowbar or shovel. This is a bounded geometry
-- check over the perception snapshot, not another world scan.
local Overrun = {}

function Overrun.hasGuardedOpening(snapshot, target, weapon, readiness, immediate, close, occupied)
    return not (not target or not target.actor or target.visible == false
        or target.obstructed == true or target.attacking == true
        or target.bearing ~= "front" or not weapon or weapon.ranged
        or weapon.equipped == false or (tonumber(weapon.condition) or 0) <= 0
        or immediate > 1 or close < 2 or close > 3 or occupied > 2
        or readiness.health < 90 or readiness.staminaCritical == true
        or snapshot.encircled == true or #(snapshot.escapeSquares or {}) == 0
        or snapshot.squadPlan and snapshot.squadPlan.mode == "disengage")
end

function Overrun.guardedKiteOpening(actor, snapshot, target, weapon, readiness, immediate, close, occupied)
    if not Overrun.hasGuardedOpening(snapshot, target, weapon, readiness, immediate, close, occupied) then
        return false
    end
    local _, maximum = Combat.meleeRange(actor, weapon.item)
    if not maximum or maximum - (tonumber(weapon.minRange) or 0.15) < 0.55 then
        return false
    end
    local utility = U()
    local ax, ay = utility.position(actor)
    local tx, ty = utility.position(target.actor)
    if ax == nil or tx == nil then return false end
    local fx, fy = tx - ax, ty - ay
    local distance = math.sqrt(fx * fx + fy * fy)
    if distance < (tonumber(weapon.minRange) or 0.15) + 0.08
        or distance > maximum + math.min(0.85, maximum * 0.7)
        or (distance > maximum and (tonumber(target.closingSpeed) or 0) < 0.65) then
        return false
    end
    for index = 1, math.min(#(snapshot.threats or {}), 32) do
        local threat = snapshot.threats[index]
        if threat.actor and threat.actor ~= target.actor
            and threat.visible ~= false and threat.obstructed ~= true then
            local zx, zy = utility.position(threat.actor)
            if zx ~= nil then
                local dx, dy = zx - ax, zy - ay
                local otherDistance = math.sqrt(dx * dx + dy * dy)
                if otherDistance <= maximum + 0.75
                    or otherDistance < maximum + 1.6
                        and (dx * fx + dy * fy)
                            < 0.45 * otherDistance * distance then
                    return false
                end
            end
        end
    end
    return true
end

Combat._guardedKiteOpeningForTests = Overrun.guardedKiteOpening

local function meleeKitingContext(memo, actor, snapshot, target, weapon, readiness)
    local kiting = SC.MeleeKiting
    if not kiting then return nil end
    if memo and type(kiting.contextForDecision) == "function" then
        return kiting.contextForDecision(memo, actor, snapshot, target, weapon, readiness)
    end
    return kiting.context(actor, snapshot, target, weapon, readiness)
end

function Overrun.coveredPosition(context)
    local actor, snapshot, weapon = context.actor, context.snapshot, context.weapon
    local readiness = context.readiness
    local immediate, close, occupied = context.immediate, context.close, context.occupied
    -- A covered entrance omits only the general indoor penalty within its
    -- two-contact capacity. Keep the contact, flank, injury and stamina terms.
    return context.indoors and weapon and not weapon.ranged and weapon.equipped ~= false
        and (tonumber(weapon.conditionRatio) or 1) >= 0.2
        and (tonumber(weapon.range) or 0) >= 1 and context.health >= 85
        and not readiness.staminaCritical
        and snapshot.squadPlan and (tonumber(snapshot.squadPlan.holds) or 1) >= 2
        and immediate <= 2 and close <= 2
        and occupied <= 2 and not snapshot.encircled
        and not (snapshot.squadPlan and snapshot.squadPlan.mode == "disengage")
        and SC.GuardPost and (SC.GuardPost.coveredStair(actor, context.guard, snapshot)
            or SC.GuardPost.coveredDoor ~= nil and SC.GuardPost.coveredDoor(actor, context.guard, snapshot))
end

function Overrun.prepare(actor, snapshot, weapon, commands, options)
    snapshot = type(snapshot) == "table" and snapshot or {}
    commands = type(commands) == "table" and commands or commandState(actor)
    options = type(options) == "table" and options or {}
    local readiness = Combat.readiness(actor, snapshot, weapon, commands)
    local health = readiness.health
    local reportedImmediate = tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})
    local close = tonumber(snapshot.reachableCloseCount)
        or tonumber(snapshot.closeThreatCount) or reportedImmediate
    local immediate = tonumber(snapshot.reachableImmediateCount)
        or tonumber(snapshot.closeImmediateCount) or math.min(reportedImmediate, close)
    local occupied = tonumber(snapshot.reachableThreatSectors)
        or tonumber(snapshot.occupiedThreatSectors) or 0
    local support, capacity = readiness.support, readiness.capacity
    local noEscape = #(snapshot.escapeSquares or {}) == 0
    local indoors = actorIsIndoor(actor)
    local guard = states[actor] and states[actor].guardPost
    local context = {
        actor = actor, snapshot = snapshot, weapon = weapon, commands = commands, options = options,
        readiness = readiness, health = health, immediate = immediate, close = close,
        occupied = occupied, support = support, capacity = capacity, noEscape = noEscape,
        indoors = indoors, guard = guard,
    }
    context.coveredStair = Overrun.coveredPosition(context)
    return context
end

function Overrun.directionalRisk(context)
    local snapshot, immediate, close, occupied = context.snapshot, context.immediate, context.close, context.occupied
    -- The separate immediate term already counts these zombies at 12 each.
    local directional = snapshot.reachableCloseCount ~= nil
        and (immediate * 1.8 + math.max(0, close - immediate) * 0.55
            + math.max(0, occupied - 1) * 0.6)
        or tonumber(snapshot.directionalPressure)
        or tonumber(snapshot.pressure) or 0
    return math.max(0, directional - immediate * 1.8) * 10, "directional_pressure"
end

function Overrun.immediateRisk(context)
    return context.immediate * 12, "immediate_count"
end

function Overrun.excessContactRisk(context)
    return math.max(0, context.close - context.capacity) * 8, "close_pressure"
end

function Overrun.occupiedSectorsRisk(context)
    return math.max(0, context.occupied - 1) * 12, "occupied_sectors"
end

function Overrun.internalRisk(context)
    return context.readiness.internalRisk, "internal_risk"
end

function Overrun.escapeDangerRisk(context)
    -- The model's default escape danger also belongs to the no-escape cause.
    return context.readiness.escapeDanger * 3, context.noEscape and "no_escape" or "escape_danger"
end

function Overrun.footingRisk(context)
    local footing = context.readiness.footing
    return footing and ((footing.tree and 6 or 0) + math.max(0, footing.crowd - 1) * 3) or 0, "footing"
end

function Overrun.encircledRisk(context)
    return context.snapshot.encircled and 22 or 0, "encircled"
end

function Overrun.noEscapeRisk(context)
    return context.noEscape and 8 or 0, "no_escape"
end

function Overrun.indoorsRisk(context)
    return context.indoors and not context.coveredStair and 8 or 0, "indoors"
end

function Overrun.woundRisk(context)
    local health = context.health
    return health < 45 and (45 - health) * 0.8 or 0, "health"
end

function Overrun.unarmedRisk(context)
    return not context.weapon and 8 or 0, "unarmed"
end

function Overrun.weaponConditionRisk(context)
    local weapon = context.weapon
    return weapon and (tonumber(weapon.conditionRatio) or 1) < 0.2 and 8 or 0, "weapon_condition"
end

function Overrun.emptyGunRisk(context)
    local weapon = context.weapon
    return weapon and weapon.ranged and (tonumber(weapon.conditionRatio) or 1) >= 0.2
        and (tonumber(weapon.ammo) or 0) <= 0 and 10 or 0, "ammo_dry"
end

-- The sum and the first-largest cause both use this order. Equal or negative
-- contributions do not replace a positive term that was already selected.
Overrun.riskTerms = {
    Overrun.directionalRisk,
    Overrun.immediateRisk,
    Overrun.excessContactRisk,
    Overrun.occupiedSectorsRisk,
    Overrun.internalRisk,
    Overrun.escapeDangerRisk,
    Overrun.footingRisk,
    Overrun.encircledRisk,
    Overrun.noEscapeRisk,
    Overrun.indoorsRisk,
    Overrun.woundRisk,
    Overrun.unarmedRisk,
    Overrun.weaponConditionRisk,
    Overrun.emptyGunRisk,
}

function Overrun.measureRisk(context)
    local risk, strongest, magnitude = nil, nil, 0
    local terms = Overrun.riskTerms
    for index = 1, #terms do
        local raw, cause = terms[index](context)
        local value = tonumber(raw) or 0
        risk = risk ~= nil and risk + value or value
        if value > magnitude then strongest, magnitude = cause, value end
    end
    context.risk = risk - context.support * 5
    context.riskCause = strongest or "risk_score"
end

function Overrun.modeThreshold(context)
    local commands = context.commands
    if commands.combatMode == "aggressive" then context.threshold = context.threshold + 8
    elseif commands.combatMode == "passive" then context.threshold = context.threshold - 6 end
end

function Overrun.personalityThreshold(context)
    local commands, snapshot, actor = context.commands, context.snapshot, context.actor
    if SC.Personality and type(SC.Personality.overrunThresholdDelta) == "function" then
        context.threshold = context.threshold + SC.Personality.overrunThresholdDelta(commands.personalityProfile, {
            escapeCount = #(snapshot.escapeSquares or {}),
            support = context.support,
            indoors = actorIsIndoor(actor),
        })
    end
end

function Overrun.relationshipThresholds(context)
    local commands, snapshot, options = context.commands, context.snapshot, context.options
    local relationshipDelta, pushDelta = 0, 0
    local socialContext = {
        playerRequested = options.playerRequested == true,
        pushed = options.pushed == true,
        escapeCount = #(snapshot.escapeSquares or {}),
        support = context.support,
        indoors = actorIsIndoor(context.actor),
    }
    if SC.Relationship and type(SC.Relationship.overrunThresholdDelta) == "function" then
        relationshipDelta = SC.Relationship.overrunThresholdDelta(commands, socialContext)
        context.threshold = context.threshold + relationshipDelta
    end
    if SC.Relationship and type(SC.Relationship.pushThresholdDelta) == "function" then
        pushDelta = SC.Relationship.pushThresholdDelta(commands, socialContext)
        context.threshold = context.threshold + pushDelta
    end
    context.socialContext = socialContext
    context.relationshipDelta, context.pushDelta = relationshipDelta, pushDelta
end

function Overrun.supportedThreshold(context)
    local immediate, close, occupied = context.immediate, context.close, context.occupied
    -- Allies at the outer weapon edge buy one exchange while escape stays open.
    if immediate == 0 and close >= 2 and close <= 4
        and occupied <= 2 and context.support >= 1 and not context.noEscape
        and context.snapshot.encircled ~= true and context.squadMode ~= "disengage"
        and context.health >= 85 and context.readiness.staminaCritical ~= true then
        context.threshold = context.threshold + 10
    end
end

function Overrun.guardedThreshold(context)
    if Overrun.guardedKiteOpening(context.actor, context.snapshot, context.options.target, context.weapon,
        context.readiness, context.immediate, context.close, context.occupied) then
        context.threshold = context.threshold + 16
    end
end

function Overrun.adjustThreshold(context)
    context.threshold = U().config("combatOverrunRisk")
    Overrun.modeThreshold(context)
    Overrun.personalityThreshold(context)
    Overrun.relationshipThresholds(context)

    local snapshot = context.snapshot
    context.squadMode = snapshot.squadPlan and snapshot.squadPlan.mode
    Overrun.supportedThreshold(context)
    Overrun.guardedThreshold(context)
end

function Overrun.resolve(context)
    local immediate, close, snapshot = context.immediate, context.close, context.snapshot
    local readiness, options = context.readiness, context.options
    local contact = immediate >= 1 or close >= 2
    local woundedWithdrawal = context.health <= 55 and contact
    local squadWithdrawal = context.squadMode == "disengage"
        and (close >= 1 or (tonumber(snapshot.incomingCount) or 0) >= 2)

    local localKite, localKiteReason
    if not context.guard then
        localKite, localKiteReason = meleeKitingContext(
            options.kitingMemo, context.actor, snapshot, options.target, context.weapon, readiness)
    end
    local overrun = woundedWithdrawal or immediate >= 3 or snapshot.encircled == true
        or squadWithdrawal or readiness.staminaCritical and contact
        or context.risk >= context.threshold
    if localKite then overrun = false end
    local cause
    if overrun then
        if woundedWithdrawal then cause = "health"
        elseif immediate >= 3 then cause = "immediate_count"
        elseif snapshot.encircled == true then cause = "encircled"
        elseif squadWithdrawal then cause = "squad_pressure"
        elseif readiness.staminaCritical and contact then cause = "stamina"
        else cause = context.riskCause end
    end
    context.overrun, context.cause = overrun, cause
    context.localKite, context.localKiteReason = localKite, localKiteReason
end

function Overrun.record(context)
    local readiness, socialContext = context.readiness, context.socialContext
    return {
        risk = context.risk,
        threshold = context.threshold,
        overrun = context.overrun,
        immediate = context.immediate,
        close = context.close,
        occupiedSectors = context.occupied,
        support = context.support,
        coveredStair = context.coveredStair == true,
        indoors = actorIsIndoor(context.actor),
        readiness = readiness,
        staminaCritical = readiness.staminaCritical,
        confidence = readiness.confidence,
        cause = context.cause,
        relationshipDelta = context.relationshipDelta,
        pushDelta = context.pushDelta,
        playerRequested = socialContext.playerRequested,
        pushed = socialContext.pushed,
        localKite = context.localKite,
        localKiteReason = context.localKiteReason,
    }
end

Overrun.steps = { Overrun.measureRisk, Overrun.adjustThreshold, Overrun.resolve, Overrun.record }

function Combat.assessOverrun(actor, snapshot, weapon, commands, options)
    local context = Overrun.prepare(actor, snapshot, weapon, commands, options)
    local steps = Overrun.steps
    for index = 1, #steps do
        local result = steps[index](context)
        if result ~= nil then return result end
    end
end

-- The fight in front of this actor plus what is credibly about to join it.
-- Held here rather than called directly so a missing model degrades to the old
-- broad value instead of throwing in the middle of a swing.
function Combat._engagementPressure(snapshot)
    local model = SC.CombatThreatModel
    if type(model) == "table" and type(model.engagementPressure) == "function" then
        return model.engagementPressure(snapshot)
    end
    return math.max(0, tonumber(type(snapshot) == "table" and snapshot.pressure) or 0)
end

local function retreatUtility(actor, snapshot, weapon, readiness)
    readiness = readiness or Combat.readiness(actor, snapshot, weapon, commandState(actor))
    local assessment = { health = readiness.health }
    -- The fight in front of this actor, plus what is credibly about to join it.
    -- Zombies that are merely visible are awareness, and awareness does not get
    -- multiplied by sixteen.
    local pressure = Combat._engagementPressure(snapshot)
    local value = pressure * 16 + readiness.woundPressure * 12
        + (1 - readiness.endurance) * 28 + readiness.panic * 4
        + readiness.stress * 0.08 + readiness.pain * 3
        + readiness.heavyLoad * 3 + readiness.escapeDanger * 4
    if snapshot.encircled then value = value + 35 end
    -- No route out and something already on us: less than proven encirclement,
    -- more than nothing. Previously this produced a full encircled verdict from
    -- an escape search that had merely not finished.
    if snapshot.escapeStatus == "blocked" and pressure > 0 then value = value + 20 end
    if assessment.health < 30 then value = value + 35 end
    if not weapon then value = value + 18
    elseif weapon.conditionRatio < 0.2 then value = value + 14
    elseif weapon.ranged and weapon.ammo <= 0 then value = value + 12
    elseif weapon.ranged and weapon.maxAmmo > 0 and weapon.ammo / weapon.maxAmmo <= 0.2 then value = value + 7 end
    if #(snapshot.escapeSquares or {}) == 0 then value = value + 10 end
    if readiness.staminaCritical then value = value + 34 end
    if readiness.occupiedSectors >= 2 then value = value + (readiness.occupiedSectors - 1) * 12 end
    if readiness.footing and readiness.footing.tree then value = value + 8 end
    local support = readiness.support * 4
    value = value - math.min(support, U().config("combatAllySupportMax"))
    return value
end

-- Start a weapon swing while a zombie is closing into reach. The native hit
-- occurs later in the animation; waiting until contact gives the zombie the
-- first grab. Only a visible frontal target gets this narrow extra start band.
local function pressureBehindSwing(actor, snapshot, target)
    local utility = U()
    local ax, ay = utility.position(actor)
    local tx, ty = utility.position(target.actor)
    if not ax or not tx then return true end
    local forwardX, forwardY = tx - ax, ty - ay
    local forwardLength = math.sqrt(forwardX * forwardX + forwardY * forwardY)
    if forwardLength < 0.001 then return true end
    for index = 1, math.min(#(snapshot.threats or {}), 32) do
        local threat = snapshot.threats[index]
        if threat.actor and threat.actor ~= target.actor
            and threat.visible ~= false and threat.obstructed ~= true then
            local zx, zy = utility.position(threat.actor)
            if zx then
                local dx, dy = zx - ax, zy - ay
                local distanceSq = dx * dx + dy * dy
                if distanceSq <= 25 and distanceSq > 0.01
                    and dx * forwardX + dy * forwardY
                        <= 0.25 * math.sqrt(distanceSq) * forwardLength then
                    return true
                end
            end
        end
    end
    return false
end

-- Two zombies can enter the same swing arc while the fighter backs away. Do
-- not treat every second contact as a flank: permit this only if both are still
-- beyond weapon reach, in a narrow forward cone, and an escape square exists.
-- This scan runs only for the two-immediate-contact case and is bounded by the
-- same perception candidate limit as the rest of combat.
local function frontalPairSwingSafe(actor, snapshot, target, maximum)
    if #(snapshot.escapeSquares or {}) == 0 then return false end
    local utility = U()
    local ax, ay = utility.position(actor)
    local tx, ty = utility.position(target.actor)
    if ax == nil or tx == nil then return false end
    local fx, fy = tx - ax, ty - ay
    local forwardLength = math.sqrt(fx * fx + fy * fy)
    if forwardLength < 0.01 then return false end
    local otherFront = 0
    -- The reach of a crowbar and a shovel differs, but an immediate zombie is
    -- urgent inside 2.25 tiles for either weapon. Include that whole envelope
    -- before deciding that this is only a pair.
    local dangerRadius = math.max(2.25, maximum + 0.8)
    for index = 1, math.min(#(snapshot.threats or {}), 32) do
        local threat = snapshot.threats[index]
        if threat.actor and threat.actor ~= target.actor
            and threat.visible ~= false and threat.obstructed ~= true then
            local zx, zy = utility.position(threat.actor)
            if zx ~= nil then
                local dx, dy = zx - ax, zy - ay
                local distanceSq = dx * dx + dy * dy
                if distanceSq <= dangerRadius * dangerRadius then
                    local distance = math.sqrt(distanceSq)
                    if threat.attacking == true or distance <= maximum + 0.08
                        or dx * fx + dy * fy
                            < 0.8 * distance * forwardLength then
                        return false
                    end
                    otherFront = otherFront + 1
                end
            end
        end
    end
    return otherFront == 1
end

function Combat.anticipatoryMeleeWindow(actor, player, snapshot, target, weapon,
        readiness, allowWaiting)
    if not target or not target.actor or not weapon or weapon.ranged
        or weapon.equipped == false
        or (tonumber(weapon.condition) or 0) <= 0
        or target.visible ~= true or target.obstructed == true
        or target.attacking == true or target.bearing ~= "front"
        or snapshot.encircled == true
        or snapshot.squadPlan and snapshot.squadPlan.mode == "disengage"
        or readiness.staminaCritical == true
        or (tonumber(readiness.health) or 0) < 75 then return nil end
    local immediate = tonumber(snapshot.reachableImmediateCount)
        or tonumber(snapshot.closeImmediateCount) or 0
    local sectors = tonumber(snapshot.reachableThreatSectors)
        or tonumber(snapshot.occupiedThreatSectors) or 0
    if immediate > 2 or sectors > 2
        or pressureBehindSwing(actor, snapshot, target) then return nil end
    local closing = tonumber(target.closingSpeed) or 0
    if closing < 0.65 then return nil end
    local minimum, maximum = Combat.meleeRange(actor, weapon.item)
    if not maximum then return nil end
    local nativeMinimum = math.max(0.15, tonumber(weapon.minRange)
        or (minimum and minimum + (U().config("combatMeleeInnerTolerance")))
        or 0.15)
    local usableBand = math.max(0, maximum - nativeMinimum)
    -- Short stabbing tools have almost no interval between native minimum and
    -- maximum reach. They can still counter one zombie, but trying to time a
    -- pair swing with that narrow band presents the fighter for a grab.
    if immediate == 2 and (sectors > 1
        or (tonumber(readiness.health) or 0) < 85
        or usableBand < 0.55
        or not frontalPairSwingSafe(actor, snapshot, target, maximum)) then
        return nil
    end
    local distance = math.sqrt(U().distanceSq(actor, target.actor))
    -- The collision happens partway through the native swing, after a closing
    -- walker has advanced. Start the animation while there is still space to
    -- finish it; the weapon's usable band keeps this small for short blades.
    local lead = math.min(U().clamp(closing * 0.52, 0.08, 0.55),
        math.max(0.08, usableBand * 0.65),
        math.max(0.08, maximum * 0.32))
    local waitBand = math.min(1.1, math.max(0.35, maximum * 0.7))
    if distance <= maximum + 0.05
        or distance > maximum + (allowWaiting and waitBand or lead)
        or not U().sameFloor(actor, target.actor)
        or lineBlockedByFriendly(actor, target.actor, player, snapshot, "melee") then
        return nil
    end
    if distance > maximum + lead then return nil, allowWaiting == true end
    return lead
end

local function shoveFollowUpSafe(actor, snapshot, target)
    if type(snapshot) ~= "table" or snapshot.encircled == true then return false end
    if SC.CombatSquad and not SC.CombatSquad.safeFinisher(actor, target, snapshot) then
        return false
    end
    local immediate = tonumber(snapshot.closeImmediateCount)
        or tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})
    if immediate > (U().config("combatStompMaxImmediate")) then return false end
    local dangerDistance = (U().config("combatShoveDistance")) + 0.45
    local dangerDistanceSq = dangerDistance * dangerDistance
    for _, threat in ipairs(snapshot.threats or {}) do
        if threat.actor and threat.actor ~= target and not U().isDead(threat.actor)
            and (tonumber(threat.distanceSq) or U().distanceSq(threat.actor, target))
                <= dangerDistanceSq then return false end
    end
    return true
end

local function equippedFinisherWeapon(actor)
    local primary = select(1, U().call(actor, "getPrimaryHandItem"))
    local weapon = weaponRecord(primary)
    if weapon then weapon.equipped = true end
    return weapon
end

local function finisherRandom()
    if type(ZombRandFloat) == "function" then
        local ok, value = pcall(ZombRandFloat, 0.0, 1.0)
        if ok and tonumber(value) then return U().clamp(tonumber(value), 0, 1) end
    end
    if type(ZombRand) == "function" then
        local ok, value = pcall(ZombRand, 10000)
        if ok and tonumber(value) then return U().clamp(tonumber(value) / 10000, 0, 1) end
    end
    return 0.5
end

local function finisherRolls(state)
    if type(state.finisherRolls) ~= "table" then
        state.finisherRolls = setmetatable({}, { __mode = "k" })
    end
    return state.finisherRolls
end

local function clearFinisherRoll(state, target)
    if type(state.finisherRolls) == "table" and target ~= nil then
        state.finisherRolls[target] = nil
    end
end

-- One bounded preference draw per grounded target. Re-scoring, approaching or
-- waiting for native recovery never fishes for a new roll, while retargeting a
-- different zombie receives its own believable choice.
-- An injected RNG/profile keeps decision tests deterministic without changing the
-- native attack RNG, animation speed, collision ownership, or damage model.
function Combat.groundedFinisher(actor, target, weapon, readiness, commands, options)
    options, readiness, commands = options or {}, readiness or {}, commands or {}
    local utility, state = U(), stateFor(actor)
    local native = SC.NativeActions
    local available = options.floorAttackAvailable
    if available == nil and native and type(native.floorAttackAvailable) == "function" then
        available = native.floorAttackAvailable(actor)
    end
    --[[
    Reported from a playtest: a shoved, fallen zombie lay gargling on the
    ground with two companions standing over it, neither finishing it and both
    still treating it as a live threat. Nothing was written to the log, so
    there was no way to tell which refusal below produced it.

    Refusing is often correct -- no floor input lease, exhausted, bad footwear
    -- but refusing *silently* and standing there forever is not diagnosable.
    Report it, throttled per actor so a held pose cannot flood the console.
    ]]
    local function refuse(reason)
        local last = state.finisherRefusedAt
        if last == nil or utility.nowMs() - last >= 4000
            or state.finisherRefusedReason ~= reason then
            state.finisherRefusedAt = utility.nowMs()
            state.finisherRefusedReason = reason
            utility.diagnostic("combat", actor,
                "action=grounded_finisher_refused reason=" .. tostring(reason)
                    .. " targetOnGround=" .. tostring(boolCall(target, "isOnFloor")
                        or boolCall(target, "isProne"))
                    .. " targetDead=" .. tostring(utility.isDead(target)))
        end
        return { kind = "hold_range", reason = reason }
    end

    if available == false then return refuse("floor_input_unavailable") end
    local endurance = utility.clamp(tonumber(readiness.endurance) or 0.5, 0, 1)
    if endurance <= 0.08 then return refuse("finisher_exhausted") end
    local now = utility.nowMs()
    local footwear = options.footwear
    if not footwear then
        if not state.finisherFootwear or now - (state.finisherFootwearAt or 0) >= 500 then
            state.finisherFootwear = native and type(native.stompFootwearProfile) == "function"
                and native.stompFootwearProfile(actor) or { factor = 1, type = "unknown" }
            state.finisherFootwearAt = now
        end
        footwear = state.finisherFootwear
    end
    local feetFactor = tonumber(footwear.factor) or 1
    local stompAllowed = footwear.footInjured ~= true and not boolCall(actor, "hasFootInjury")
        and not ((tonumber(readiness.pain) or 0) >= 3 and feetFactor < 0.9)
    local compatible = weapon and weapon.equipped == true and not weapon.ranged
    -- Weapon selection is cached for responsiveness, but condition can change on
    -- the immediately preceding hit. Read these two scalars live before deciding
    -- whether preserving or using the held weapon makes sense.
    local currentCondition = compatible and numberCall(weapon.item, "getCondition",
        tonumber(weapon.condition) or 0) or 0
    local maximumCondition = compatible and math.max(1, numberCall(weapon.item,
        "getConditionMax", tonumber(weapon.conditionMax) or 1)) or 1
    if compatible and currentCondition <= 0 then compatible = false end
    if compatible then
        local melee, meleeOk = utility.call(weapon.item, "isMelee")
        if meleeOk and melee == false then compatible = false end
    end
    -- A modded weapon can advertise itself as melee yet have no usable native
    -- floor clip. Two target-specific failed collision attempts temporarily
    -- retire that weapon for this victim, avoiding an endless harmless loop.
    local failure = type(state.floorWeaponFailures) == "table"
        and state.floorWeaponFailures[target] or nil
    if compatible and type(failure) == "table" then
        local sameWeapon = failure.weapon == weapon.item
        local fresh = now - (tonumber(failure.at) or 0)
            < (utility.config("combatFloorWeaponFailureResetMs"))
        if sameWeapon and fresh and (tonumber(failure.count) or 0)
            >= (utility.config("combatFloorWeaponFailureLimit")) then
            compatible = false
        elseif not sameWeapon or not fresh then
            state.floorWeaponFailures[target] = nil
        end
    end
    local ratio = compatible and utility.clamp(currentCondition / maximumCondition, 0, 1) or 0
    local burden = compatible and math.max(0, (tonumber(weapon.staminaCost) or 1) - 1.5) or 0
    local profile = commands.personalityProfile or {}
    local caution = utility.clamp(tonumber(profile.caution) or 50, 0, 100)
    local courage = utility.clamp(tonumber(profile.courage) or 50, 0, 100)
    local practicality = utility.clamp(tonumber(profile.practicality) or 50, 0, 100)
    -- A usable weapon is the ordinary choice, especially with sandals/bare feet
    -- or high panic. Good boots, courage, wear and heavy-weapon fatigue can make
    -- a stomp sensible; personality shifts remain small beside physical safety.
    local probability = 0.92 + (1 - feetFactor) * 0.65
        + (caution - courage) * 0.0008 + (tonumber(readiness.panic) or 0) * 0.02
        - math.max(0, 0.65 - ratio) * (0.6 + practicality * 0.003)
        - burden * (1 - endurance) * 0.11
    probability = utility.clamp(probability, 0.08, 0.98)
    if not compatible then probability = 0
    elseif not stompAllowed then probability = 1
    elseif ratio < 0.15 then probability = 0 end
    if not compatible and not stompAllowed then
        return { kind = "hold_range", reason = "no_safe_ground_finisher" }
    end
    local roll
    if type(options.rng) == "function" then
        roll = utility.clamp(tonumber(options.rng()) or 0.5, 0, 1)
    else
        local rolls = finisherRolls(state)
        if rolls[target] == nil then rolls[target] = finisherRandom() end
        roll = rolls[target]
    end
    local weaponStrike = compatible and (not stompAllowed or roll < probability)
    local stompMax = utility.config("combatStompDistance")
    local meleeMax = compatible and select(2, Combat.meleeRange(actor, weapon.item)) or nil
    local distance = math.sqrt(utility.distanceSq(actor, target))
    local maximum = weaponStrike and meleeMax or stompMax
    -- Prefer an already reachable weapon strike over walking into foot range.
    if not weaponStrike and distance > stompMax and compatible and distance <= meleeMax then
        weaponStrike, maximum = true, meleeMax
    elseif weaponStrike and distance > meleeMax and stompAllowed and distance <= stompMax then
        weaponStrike, maximum = false, stompMax
    end
    local kind = weaponStrike and "melee" or "stomp"
    local result = { kind = kind, attackKind = kind, floorAttack = weaponStrike == true,
        weaponProbability = probability, roll = roll, maximum = maximum,
        footwear = footwear.type, reason = "ground_finisher_preference" }
    if distance > maximum then
        result.kind = distance <= (utility.config("combatStompPursuitDistance"))
            and readiness.staminaCritical ~= true and "approach" or "hold_range"
        result.minimumDistance = maximum * 0.85
    end
    return result
end

-- person: the target is a person on a zombie body, chosen by the caller
-- (planBodyExchange's request; its allies are the caller's own group).
local function tryShoveFollowUp(actor, state, snapshot, now, commands, player, person)
    local followUp = state.shoveFollowUp
    if type(followUp) ~= "table" then return nil, nil end
    local target = followUp.target
    if not target or U().isGoneTarget(target) or not (person or U().isZombie(target))
        or not U().sameFloor(actor, target)
        or (SC.TargetRules and SC.TargetRules.enabled and SC.ZombieFacts.ignored(target))
        or not canSeeCombatTarget(actor, target, U().squareOf(target)) then
        state.shoveFollowUp = nil
        return nil, "shove_followup_invalid"
    end
    if now > (followUp.expires or 0) then
        state.shoveFollowUp = nil
        return nil, "shove_followup_expired"
    end
    local elapsed = now - (followUp.startedAt or now)
    local attacking = boolCall(actor, "isAttackStarted")
        or boolCall(actor, "isPerformingAttackAnimation")
    local recovered = nativeCombatReadiness(actor, "stomp")
    if elapsed < (U().config("combatShoveFollowupDelayMs")) or attacking or not recovered then
        if not holdCombatPosition(actor) then return nil, "native_combat_stop_failed" end
        return true, "waiting_for_shove_result"
    end
    local grounded = groundedTarget(target)
    if not grounded then
        state.shoveFollowUp = nil
        return nil, "shove_did_not_ground_target"
    end
    -- Stair rule 5: a zombie knocked down on the steps is not chased onto
    -- them. The live probe saw a defender leave its landing to finish one.
    if Combat.atStairs(target) and not Combat.atStairs(actor) then
        state.shoveFollowUp = nil
        return nil, "stomp_followup_on_stairs"
    end
    if not shoveFollowUpSafe(actor, snapshot, target) then
        state.shoveFollowUp = nil
        return nil, "stomp_followup_unsafe"
    end
    local weapon = equippedFinisherWeapon(actor)
    local readiness = Combat.readiness(actor, snapshot, weapon, commands)
    local finisher = Combat.groundedFinisher(actor, target, weapon, readiness, commands)
    local types = SC.CombatActionTypes
    local row = types.of(finisher)
    if row then
        local handled, accepted, reason = row.beforeFloorFollowUp(actor, state, holdCombatPosition)
        if handled then return accepted, reason end
    end
    local attackKind = finisher.attackKind
    local floor = types.floorFollowUp(attackKind)
    local action = floor.request
    if not nativeCombatReadiness(actor, action) then
        if not holdCombatPosition(actor) then return nil, "native_combat_stop_failed" end
        return true, "waiting_for_shove_result"
    end
    local maximum = finisher.maximum
    if U().distanceSq(actor, target) > maximum * maximum then
        if state.guardPost and not state.guardPost.withdrawn then
            if state.guardPost.post.kind == "stairs" then
                local ax, ay = U().position(actor)
                local tx, ty = U().position(target)
                local moved, why = SC.GuardPost.combatStep(actor, state.guardPost, snapshot, { actor = target },
                    { kind = "approach", moveX = tx - ax, moveY = ty - ay })
                if moved ~= nil then return moved, why end
            end
            state.shoveFollowUp = nil
            return nil, "guard_choke_finisher_hold"
        end
        -- A successful shove commonly leaves the zombie just beyond immediate
        -- stomp range. Keep the short-lived follow-up and close on its head rather
        -- than discarding the finisher at the exact moment it becomes available.
        local pursuit = U().config("combatStompPursuitDistance")
        if U().distanceSq(actor, target) > pursuit * pursuit then
            state.shoveFollowUp = nil
            return nil, "stomp_followup_out_of_range"
        end
        local ax, ay = U().position(actor)
        local tx, ty = U().position(target)
        if ax == nil or ay == nil or tx == nil or ty == nil then
            state.shoveFollowUp = nil
            return nil, "stomp_followup_position_unavailable"
        end
        local accepted = U().move(actor, "walk", {
            action = "combat_approach",
            dx = tx - ax,
            dy = ty - ay,
            target = target, facingTarget = target, keepFacing = true,
            weaponReady = true, stompFollowUp = true,
            combatMinimumDistance = maximum * 0.85,
        })
        if not accepted then return nil, "stomp_followup_approach_rejected" end
        return true, floor.approachReason
    end
    if lineBlockedByFriendly(actor, target, player, snapshot, "melee", true, false,
        person and person.allies or nil) then
        state.shoveFollowUp = nil
        return nil, "shove_followup_friendly_in_attack_lane"
    end
    local accepted, nativeReason = U().move(actor, "walk", {
        action = action, target = target, floorAttack = true,
        weapon = floor.useWeapon and weapon.item or nil,
        groundedAttack = floor.useWeapon, shoveFollowUp = true,
    })
    if not accepted and (nativeReason == "native_melee_recovery"
        or nativeReason == "native_recoil_recovery" or nativeReason == "native_attack_active"
        or nativeReason == "native_body_turning") then
        if not holdCombatPosition(actor) then return nil, "native_combat_stop_failed" end
        return true, "waiting_for_shove_result"
    end
    state.shoveFollowUp = nil
    if not accepted then return nil, tostring(attackKind) .. "_followup_rejected:" .. tostring(nativeReason) end
    clearFinisherRoll(state, target)
    return true, floor.hitReason
end

Combat._tryShoveFollowUpForTests = tryShoveFollowUp

local Offer = {}

function Offer.groundedStrikeBarrier(actor, target, allowWindowStrike)
    local topology = SC.Topology
    if not topology or type(topology.barrierBetween) ~= "function" then return nil end
    local fromSquare, toSquare = U().squareOf(actor), U().squareOf(target)
    if not fromSquare or not toSquare then return nil end
    local fx, fy, fz = U().position(fromSquare)
    local tx, ty, tz = U().position(toSquare)
    if fx == nil or tx == nil or math.floor(fz or 0) ~= math.floor(tz or 0)
        or math.abs(math.floor(fx) - math.floor(tx))
            + math.abs(math.floor(fy) - math.floor(ty)) ~= 1 then return nil end
    local object, kind = topology.barrierBetween(fromSquare, toSquare)
    if kind == "door" and object and type(topology.objectOpen) == "function"
        and topology.objectOpen(object) then return nil end
    if allowWindowStrike and kind == "window_frame" then return nil end
    if allowWindowStrike and kind == "window" and object
        and type(topology.objectBarricaded) == "function"
        and not topology.objectBarricaded(object) then return nil end
    if kind == "fence" or kind == "window" or kind == "window_frame"
        or kind == "door" or kind == "blocked" then return kind end
    return nil
end

-- Keep an unarmed follower's response stable across decisions and save/load.
-- Half try to fight by shoving and finishing grounded zombies; half break
-- contact, using a shove only when the zombie is already at body contact.
function Combat.unarmedResponse(actor)
    local utility = U()
    return utility.stableHash(tostring(utility.idOf(actor)) .. ":unarmed-response:v1") % 2 == 0
        and "withdraw" or "fight"
end

-- A broken last weapon still leaves a healthy fighter with a safe answer to
-- one isolated zombie. Use the existing perception snapshot; do not turn an
-- unarmed companion into a pursuer when a second threat can join the exchange.
local function isolatedUnarmedFight(actor, snapshot, target, readiness)
    if not target or not target.actor or target.visible == false
        or target.obstructed == true or readiness.health < 65
        or readiness.staminaCritical == true or snapshot.encircled == true
        or snapshot.squadPlan and snapshot.squadPlan.mode == "disengage"
        or (tonumber(snapshot.incomingCount) or 0) > 1
        or (tonumber(snapshot.reachableCloseCount)
            or tonumber(snapshot.closeThreatCount) or 0) > 1 then return false end
    local utility = U()
    for index = 1, math.min(#(snapshot.threats or {}), 32) do
        local other = snapshot.threats[index]
        if other.actor and other.actor ~= target.actor
            and other.visible ~= false and other.obstructed ~= true
            and not utility.isGoneTarget(other.actor)
            and (tonumber(other.distanceSq)
                or utility.distanceSq(actor, other.actor)) <= 36 then
            return false
        end
    end
    return utility.sameFloor(actor, target.actor)
end

function Offer.retreat(context)
    local actor, snapshot, target = context.actor, context.snapshot, context.target
    local weapon, commands, readiness = context.weapon, context.commands, context.readiness
    local pressure, actions = context.pressure, context.actions
    local retreat = retreatUtility(actor, snapshot, weapon, readiness)
    local soloUnarmed = weapon == nil
        and isolatedUnarmedFight(actor, snapshot, target, readiness)
    local unarmedWithdraw = weapon == nil and commands.recruited == true
        and commands.order == "follow" and not soloUnarmed
        and Combat.unarmedResponse(actor) == "withdraw"
    if unarmedWithdraw then
        retreat = math.max(retreat, groundedTarget(target.actor) and 100
            or 120 + pressure * 4)
    end
    local squadMode = snapshot.squadPlan and snapshot.squadPlan.mode
    if squadMode == "give_ground" then retreat = retreat + 12
    elseif squadMode == "disengage" then retreat = retreat + 65 end
    actions[#actions + 1] = { kind = "retreat", score = retreat }
    local grounded = groundedTarget(target.actor)
    context.soloUnarmed = soloUnarmed
    context.unarmedWithdraw = unarmedWithdraw
    context.squadMode = squadMode
    context.grounded = grounded
end

function Offer.unarmedContact(context)
    local utility, weapon, target = context.utility, context.weapon, context.target
    local grounded, distance, readiness = context.grounded, context.distance, context.readiness
    local unarmedWithdraw, soloUnarmed = context.unarmedWithdraw, context.soloUnarmed
    local isolatedFront, pressure, fatiguePenalty = context.isolatedFront, context.pressure, context.fatiguePenalty
    local actions = context.actions
    -- A carried melee weapon is the normal close-range answer. Offering the
    -- generic shove beside it made shove's higher base score beat axes/cleavers.
    -- Firearms may still shove at contact, and unarmed combat still relies on it.
    if not grounded and (not weapon or weapon.ranged)
        and distance <= (utility.config("combatShoveDistance"))
        and (not unarmedWithdraw or (distance <= 0.8 and target.attacking == true)) then
        actions[#actions + 1] = {
            kind = "shove",
            score = (unarmedWithdraw and 140 or soloUnarmed and 98 or 62)
                + pressure * 7 + readiness.strength * 1.3
                + readiness.nimble * 0.5 - fatiguePenalty * 0.35
                + (isolatedFront and 10 or -8),
        }
    end
end

function Offer.closedFloorBarrier(context)
    return Offer.groundedStrikeBarrier(context.actor, context.target.actor, false)
end

function Offer.weaponFloorBarrier(context)
    return Offer.groundedStrikeBarrier(context.actor, context.target.actor,
        context.commands.combatDoctrine == "weapons_free")
end

function Offer.noFloorBarrier()
    return nil
end

function Offer.floorFinisher(context)
    local actor, snapshot, target = context.actor, context.snapshot, context.target
    local weapon, readiness, commands = context.weapon, context.readiness, context.commands
    local grounded, isolatedFront = context.grounded, context.isolatedFront
    local pressure, fatiguePenalty, actions = context.pressure, context.fatiguePenalty, context.actions
    -- Aggregate immediate pressure also counts prone zombies. Use the bounded
    -- posture-aware check for a floor finisher, so two knocked-down walkers do
    -- not prevent the fighter finishing either before they stand back up.
    -- Which fight to have is settled before a person's exchange, so a walker
    -- near a downed person does not leave the fighter standing over it.
    local floorClear = context.person == true
    if grounded and not floorClear then
        if SC.CombatSquad and type(SC.CombatSquad.safeFinisher) == "function" then
            floorClear = SC.CombatSquad.safeFinisher(actor, target.actor, snapshot)
        else
            floorClear = readiness.immediate <= 1 and isolatedFront
        end
    end
    if grounded and floorClear then
        local finisher = Combat.groundedFinisher(actor, target.actor, weapon, readiness, commands)
        local types = SC.CombatActionTypes
        local row = types.of(finisher)
        local floorBarrier = row and row.floorBarrier or Offer.closedFloorBarrier
        local barrier = floorBarrier(context)
        if barrier then
            -- A fallen zombie beyond a fence or window is tempting but cannot
            -- receive a floor hit through that edge. Movement owns crossing it.
            finisher.kind = "approach"
            finisher.floorAttack = false
            finisher.requiresRoute = true
            finisher.vectorReason = "barrier:" .. barrier
            row = types.of(finisher)
        end
        -- Offer only the committed physical choice. Offering both and adding
        -- generic weapon utility afterwards silently defeated weighted variation.
        finisher.score = (row and row.floorOfferScore or 112)
            + readiness.strength * 0.6 - pressure * 2 - fatiguePenalty * 0.45
        actions[#actions + 1] = finisher
    end
end

function Offer.traceRanged(context)
    local actor, player, target = context.actor, context.player, context.target
    local snapshot, weapon, commands = context.snapshot, context.weapon, context.commands
    local inventory, utility, grounded = context.inventory, context.utility, context.grounded
    local distance = context.distance
    -- Companions have never once attempted a ranged attack in any playtest log,
    -- and the chain that could stop them is long: the weapon they selected, its
    -- ammunition, the doctrine, line of sight, the floor, a friendly in the
    -- line, and then the engine's own readiness. Report the first refusal so
    -- the next session names it instead of leaving it to inference.
    if weapon and weapon.ranged and not grounded
        and utility.config("combatRangedTrace") == true then
        local refusal
        if weapon.jammed or weapon.needsRack then refusal = "needs_racking"
        elseif weapon.ammo <= 0 then
            refusal = hasReloadAmmo(inventory, weapon) and "empty_will_reload" or "no_ammunition"
        elseif commands.holdFire then refusal = "hold_fire"
        elseif not target.visible then refusal = "target_not_visible"
        elseif not utility.sameFloor(actor, target.actor) then refusal = "different_floor"
        elseif target.obstructed then refusal = "target_obstructed"
        elseif lineBlockedByFriendly(actor, target.actor, player, snapshot) then
            refusal = "friendly_in_line"
        else refusal = "shoot_offered" end
        local readiness = select(2, utility.call(actor, "getCompanionRangedReadiness"))
        utility.diagnostic("combat-ranged", actor, string.format(
            "refusal=%s weapon=%s ammo=%s/%s range=%.1f distance=%.1f %s",
            refusal, tostring(weapon.type), tostring(weapon.ammo),
            tostring(weapon.maxAmmo), tonumber(weapon.range) or -1, distance,
            tostring(readiness or "readiness_unavailable")))
    end
end

function Offer.firearm(context)
    local actor, player, snapshot = context.actor, context.player, context.snapshot
    local target, weapon, inventory = context.target, context.weapon, context.inventory
    local utility, commands, readiness = context.utility, context.commands, context.readiness
    local distance, pressure, actions = context.distance, context.pressure, context.actions
    if weapon.jammed or weapon.needsRack then
        -- A jammed firearm must be racked clear before it can fire or
        -- reload; prioritise it above every other ranged action.
        actions[#actions + 1] = { kind = "unjam", score = 112 }
    elseif weapon.ammo <= 0 and hasReloadAmmo(inventory, weapon) then
        actions[#actions + 1] = { kind = "reload", score = distance > 3 and 62 or 24 }
    elseif weapon.ammo > 0 and not commands.holdFire and target.visible
        and utility.sameFloor(actor, target.actor)
        and not target.obstructed and not lineBlockedByFriendly(actor, target.actor, player, snapshot) then
        actions[#actions + 1] = {
            kind = "shoot",
            -- Range is a limit, not a reason to ignore a nearer shot.
            -- The former distance bonus made a gunner shoot past the
            -- zombies driving its retreat and keep kiting indefinitely.
            score = 54 + math.max(0, math.min(weapon.range, 12) - distance) * 2
                + readiness.combatSkill * 2.2 + readiness.weaponQuality * 8
                - pressure * 4 - readiness.panic * 5
                - readiness.stress * 0.08,
        }
    end
    if distance < (utility.config("combatFirearmMinDistance")) then
        actions[#actions + 1] = {
            kind = "backstep",
            score = 58 + pressure * 8 + readiness.nimble * 1.5
                + readiness.fitness - readiness.footing.crowd * 4,
        }
    end
end

function Offer.melee(context)
    local actor, player, snapshot = context.actor, context.player, context.snapshot
    local target, weapon, readiness = context.target, context.weapon, context.readiness
    local utility, distance, squadMode = context.utility, context.distance, context.squadMode
    local isolatedFront, pressure, fatiguePenalty = context.isolatedFront, context.pressure, context.fatiguePenalty
    local actions = context.actions
    -- Keep permissive hit acceptance separate from the preferred stance
    -- and early defensive threshold; a short cleaver still needs a
    -- usable swing band rather than a universal long-weapon distance.
    local spacing = Combat.meleeSpacing(actor, weapon.item, target)
    local swingMin = spacing and spacing.minimum or 0.15
    local swingMax = spacing and spacing.maximum or (utility.config("combatMeleeDistance"))
    local defend = spacing and spacing.defend or swingMin
    -- Sampled from beyond reach on, so the first beat in reach already knows
    -- which way the body is going. One mid-attack stands where it is.
    local leaving = distance <= swingMax + 1.5
        and Combat.leavesReach(actor, target.actor, swingMax, utility.nowMs())
        and distance <= swingMax and target.attacking ~= true
        and distance >= (spacing and spacing.nativeMinimum or swingMin) + 0.05
    context.leaving = leaving
    -- A zombie walks into the outer edge of reach by itself. A person may stand
    -- there, where every blow falls just short: close to the stance first.
    if context.person and not target.closingSpeed and spacing then
        swingMax = math.min(swingMax, spacing.desired)
    end
    local anticipatoryLead, anticipatoryWait
    if distance > swingMax and squadMode ~= "disengage" then
        anticipatoryLead, anticipatoryWait =
            Combat.anticipatoryMeleeWindow(actor, player, snapshot,
                target, weapon, readiness, true)
    end
    local shove = false
    if distance < defend and not leaving then
        -- Defend before contact crosses native minimum reach. A shove
        -- creates space when a zombie already attacks or is too close;
        -- otherwise a safe early backstep preserves the stance. It feeds
        -- the existing stomp follow-up even when a wall makes backstep
        -- impossible. Backstep remains an option when clearance exists.
        -- Inside the defensive band is not necessarily inside native
        -- minimum reach. Swing while the weapon can still hit; reserve
        -- the shove for a zombie that has crowded the weapon or is
        -- already landing an attack at contact distance.
        local weaponStillReaches = distance >=
            (spacing and spacing.nativeMinimum or swingMin) + 0.05
        local contactAttack = target.attacking == true
            and distance < (spacing and spacing.nativeMinimum or swingMin) + 0.1
        local closingFast = (tonumber(target.closingSpeed) or 0) >= 0.8
        if weaponStillReaches and not contactAttack and not closingFast
            and distance <= swingMax then
            actions[#actions + 1] = {
                kind = "melee",
                score = 108 + weapon.damage * 5 + readiness.combatSkill * 1.8
                    + readiness.weaponQuality * 8 - pressure * 3 - fatiguePenalty,
            }
        elseif distance <= (utility.config("combatShoveDistance")) then
            shove = true
        end
        actions[#actions + 1] = {
            kind = "backstep",
            score = (distance >= (spacing and spacing.nativeMinimum or swingMin)
                and target.attacking ~= true and 108 or 60)
                + pressure * 6 + readiness.nimble * 1.5
                + readiness.fitness - readiness.footing.crowd * 4,
        }
    elseif distance <= swingMax and not leaving then
        actions[#actions + 1] = {
            kind = "melee",
            score = 58 + weapon.damage * 5 + readiness.combatSkill * 1.8
                + readiness.strength * 0.6 + readiness.weaponQuality * 8
                - pressure * 3 - fatiguePenalty
                - math.max(0, readiness.weaponCost - 1.5) * 3 * (1 - readiness.endurance),
        }
    elseif leaving and Combat.shoveStops(actor, target.actor, distance) then
        shove = true
    elseif anticipatoryLead then
        actions[#actions + 1] = {
            kind = "melee", anticipatorySwing = true,
            anticipatoryLead = anticipatoryLead,
            closingSpeed = target.closingSpeed,
            score = 98 + weapon.damage * 5
                + readiness.combatSkill * 1.8
                + readiness.weaponQuality * 8
                - pressure * 2 - fatiguePenalty,
        }
    elseif anticipatoryWait then
        -- Let the closing zombie come to the weapon instead of
        -- walking into its grab. Keep facing it for the early swing.
        actions[#actions + 1] = {
            kind = "hold_range", closingWait = true,
            score = 92 + readiness.combatSkill * 1.2
                - pressure * 2 - fatiguePenalty,
        }
    elseif isolatedFront and readiness.staminaCritical ~= true then
        -- Beyond swing reach: advance to the outer swing edge under guard;
        -- the next tick resumes the swing/kite exchange from there.
        actions[#actions + 1] = {
            kind = "approach",
            -- From the stance neither a blow nor a shove reaches one walking
            -- off, however long it is followed: close in to the weapon's
            -- shortest reach.
            minimumDistance = spacing and (leaving and Combat.followDistance(spacing) or spacing.desired),
            score = 61 + weapon.damage * 3 + readiness.combatSkill * 1.2
                + readiness.nimble * 0.7 + readiness.confidence * 0.08
                - math.max(0, distance - swingMax - 1) * 2 - pressure * 3,
        }
    else
        actions[#actions + 1] = {
            kind = "kite",
            score = 42 + target.score * 0.2 + readiness.nimble * 1.4
                + readiness.fitness * 0.7 + math.min(10, readiness.escapeClearance)
                - readiness.footing.crowd * 4 - (readiness.footing.tree and 8 or 0),
        }
    end
    if shove then
        actions[#actions + 1] = {
            kind = "shove",
            score = 96 + pressure * 7 + readiness.strength - fatiguePenalty * 0.35,
        }
    end
end

function Offer.standing(context)
    local weapon, grounded, utility = context.weapon, context.grounded, context.utility
    local soloUnarmed, unarmedWithdraw = context.soloUnarmed, context.unarmedWithdraw
    local distance, readiness, pressure = context.distance, context.readiness, context.pressure
    local fatiguePenalty, actions = context.fatiguePenalty, context.actions
    if weapon and not grounded then
        if weapon.ranged then Offer.firearm(context) else Offer.melee(context) end
    elseif not weapon and not grounded and soloUnarmed
        and distance > (utility.config("combatShoveDistance"))
        and distance <= 6 then
        -- Close only to the outer shove band, then let the native shove and
        -- existing short stomp follow-up own the rest of the exchange.
        actions[#actions + 1] = {
            kind = "approach", minimumDistance = 1.15,
            score = 94 + readiness.nimble * 0.6 - pressure * 2
                - fatiguePenalty * 0.3,
        }
    elseif not weapon and not grounded and not unarmedWithdraw
        and not soloUnarmed then
        actions[#actions + 1] = {
            kind = distance <= 1.35 and "shove" or "escape",
            score = 58 + pressure * 8,
        }
    end
end

function Offer.drawSpace(context)
    local actor, target, weapon = context.actor, context.target, context.weapon
    local grounded, distance, utility = context.grounded, context.distance, context.utility
    local pressure, actions = context.pressure, context.actions
    if weapon and not weapon.equipped and not grounded
        and target.visible ~= false and target.obstructed ~= true
        and utility.sameFloor(actor, target.actor) then
        -- A backup weapon is already selected by responsiveWeapon, including
        -- after the held pen breaks. Make room before drawing it: the native
        -- equip command otherwise runs in the zombie's grab range. At body
        -- contact, shove first; beyond it, step back to the new weapon's band.
        local drawDistance = math.max(2.2,
            math.min(3.1, (tonumber(weapon.range) or 1.5) + 0.7))
        if distance <= (utility.config("combatShoveDistance")) then
            actions[#actions + 1] = {
                kind = "shove", drawSpacing = true,
                score = 154 + pressure * 2,
            }
        elseif distance < drawDistance then
            actions[#actions + 1] = {
                kind = "backstep", drawSpacing = true,
                score = 132 + pressure * 2,
            }
        end
    end
end

function Offer.localKiting(context)
    -- Solo footwork would swing at, or back away from, a body already leaving
    -- its reach; the ordinary offers walk after it.
    if context.leaving then return end
    local actor, snapshot, target = context.actor, context.snapshot, context.target
    local weapon, readiness, kitingMemo = context.weapon, context.readiness, context.kitingMemo
    local utility = context.utility
    local localKite = meleeKitingContext(kitingMemo, actor, snapshot, target, weapon, readiness)
    if localKite and not (states[actor] and states[actor].guardPost) then
        local planned = SC.MeleeKiting.action(actor, target, weapon, readiness,
            localKite, states[actor] or {}, utility.nowMs())
        if planned then context.actions = { planned } end
    end
end

function Offer.strikeBarriers(context)
    local actor, target, weapon = context.actor, context.target, context.weapon
    local utility, commands, pressure = context.utility, context.commands, context.pressure
    local actions = context.actions
    if SC.Topology and type(SC.Topology.strikeBarrier) == "function" then
        local barrier
        local types = SC.CombatActionTypes
        -- Visibility is not strike clearance. Remove each blocked physical
        -- action before scoring; a spear may pierce a transparent high fence,
        -- while a shove with that same weapon still cannot.
        for index = #actions, 1, -1 do
            local row = types.of(actions[index])
            if row and row.strike and row.lane == "melee" then
                local blocked, reason = SC.Topology.strikeBarrier(actor,
                    target.actor, row.id, weapon and weapon.item, {
                        allowClosedWindow = commands.combatDoctrine == "weapons_free",
                    })
                if blocked then
                    barrier = barrier or reason
                    table.remove(actions, index)
                end
            end
        end
        if barrier and utility.sameFloor(actor, target.actor) then
            actions[#actions + 1] = {
                kind = "approach", score = 55 - pressure * 2,
                requiresRoute = true,
                vectorReason = "barrier:" .. tostring(barrier),
            }
        end
    end
end

function Offer.recovery(context)
    local actor, target, weapon = context.actor, context.target, context.weapon
    local distance, grounded, pressure = context.distance, context.grounded, context.pressure
    local actions = context.actions
    local recoveryAction = weapon and (weapon.ranged and "attack_firearm" or "attack_melee") or "shove"
    local recovered, recoveryReason = nativeCombatReadiness(actor, recoveryAction)
    if not recovered then
        local types = SC.CombatActionTypes
        local recoiling = recoveryReason == "native_recoil_recovery"
        for index = #actions, 1, -1 do
            local row = types.of(actions[index])
            if row and row.suppressOnRecovery and (not recoiling or not row.allowDuringRecoil) then
                table.remove(actions, index)
            end
        end
        local spacing = weapon and not weapon.ranged and Combat.meleeSpacing(actor, weapon.item, target)
        if not grounded and distance < (spacing and spacing.desired or 1.35) then
            actions[#actions + 1] = {
                kind = "backstep", score = 105 + pressure * 4,
                recoveryReason = recoveryReason,
            }
        end
        actions[#actions + 1] = {
            kind = "hold_range", score = 56, recoveryReason = recoveryReason,
        }
    end
end

function Offer.routeBlockedVector(action, reason, square)
    if type(reason) ~= "string" or string.sub(reason, 1, 8) ~= "barrier:" then return false end
    -- Steering cannot climb. Keep the offer for the router that owns traversal.
    -- Route requests are a side effect and belong to execution.
    action.moveX, action.moveY = nil, nil
    action.requiresRoute = true
    action.barrierKind = string.sub(reason, 9)
    action.vectorReason = reason
    action.routeSquare = square
    return true
end

function Offer.rejectBlockedVector()
    return false
end

function Offer.steerFootwork(context)
    local actor, snapshot, target = context.actor, context.snapshot, context.target
    local actions = context.actions
    if SC.Navigation and type(SC.Navigation.combatVector) == "function" then
        local types = SC.CombatActionTypes
        for index = #actions, 1, -1 do
            local action = actions[index]
            local row = types.of(action)
            if row and row.footwork then
                local moveX, moveY, steered, vectorReason, routeSquare
                if action.requiresRoute then
                    vectorReason = action.vectorReason
                else
                    moveX, moveY, steered, vectorReason, routeSquare =
                        SC.Navigation.combatVector(actor, target.actor, action.kind, snapshot)
                end
                if moveX == nil or moveY == nil then
                    if not row.blockedVector(action, vectorReason, routeSquare) then
                        table.remove(actions, index)
                    end
                elseif Combat.stepsOntoStairs(actor, moveX, moveY) then
                    table.remove(actions, index)
                else
                    action.moveX, action.moveY = moveX, moveY
                    action.microSteered = steered == true
                    action.vectorReason = vectorReason
                end
            end
        end
    end
end

SC.CombatActionTypes.bindOfferPolicies(Offer)

local function actionUtilities(actor, player, snapshot, target, weapon, inventory, commands, ...)
    local readiness, kitingMemo = ...
    local utility = U()
    local distance = math.sqrt(target.distanceSq or utility.distanceSq(actor, target.actor))
    if target.safeBarrier == true
        and (commands.order == "follow" or commands.order == "regroup") then
        local canStrike = weapon and not weapon.ranged and weapon.item
            and SC.Topology and type(SC.Topology.strikeBarrier) == "function"
            and not SC.Topology.strikeBarrier(actor, target.actor,
                "melee", weapon.item)
        if not canStrike then return {}, distance end
    end
    local owner = states[actor]
    local context = owner and owner.offerContext
    if not context then
        context = {}
        if owner then owner.offerContext = context end
    end
    context.utility, context.distance = utility, distance
    context.actor, context.player, context.snapshot = actor, player, snapshot
    context.target, context.weapon, context.inventory = target, weapon, inventory
    context.commands, context.kitingMemo = commands, kitingMemo
    context.pressure = Combat._engagementPressure(snapshot)
    readiness = readiness or Combat.readiness(actor, snapshot, weapon, commands)
    context.readiness = readiness
    context.isolatedFront = Combat.openFront(snapshot, target, readiness)
    context.fatiguePenalty = (1 - readiness.endurance) * 24
    context.actions = {}

    -- These gates retain the original append, override and filtering order.
    Offer.retreat(context)
    Offer.unarmedContact(context)
    Offer.floorFinisher(context)
    Offer.traceRanged(context)
    Offer.standing(context)
    Offer.drawSpace(context)
    Offer.localKiting(context)
    Offer.strikeBarriers(context)
    Offer.recovery(context)
    Offer.steerFootwork(context)

    local actions = context.actions
    context.actor, context.player, context.snapshot = nil, nil, nil
    context.target, context.weapon, context.inventory = nil, nil, nil
    context.commands, context.kitingMemo, context.readiness, context.actions = nil, nil, nil, nil
    context.leaving = nil
    return utility.sortByScoreDescending(actions), distance
end

Combat._actionUtilitiesForTests = actionUtilities

local function tacticalAssessment(actor, state, snapshot, target, weapon, commands, now, kitingMemo)
    local snapshotTime = tonumber(snapshot and snapshot.reflexTime)
        or tonumber(snapshot and snapshot.time)
    local designation = type(commands.targetDesignation) == "table"
        and commands.targetDesignation or nil
    local designationActive = designation and designation.mode == "focus"
        and designation.actor == target.actor
        and now < (tonumber(designation.untilAt) or 0)
    local commandKey = table.concat({
        tostring(commands.combatMode), tostring(commands.combatDoctrine),
        tostring(commands.morale), tostring(commands.stress),
        tostring(commands.personalityProfile),
        tostring(designationActive and designation.serial or nil),
        tostring(designationActive and designation.pushed or false),
    }, "|")
    local cache = state.tacticalCache
    local weaponItem = weapon and weapon.item or nil
    if snapshotTime ~= nil and type(cache) == "table"
        and cache.snapshotTime == snapshotTime and cache.target == target.actor
        and cache.weaponItem == weaponItem and cache.commandKey == commandKey
        and now < (cache.expires or 0) then
        state.tacticalCacheHits = (state.tacticalCacheHits or 0) + 1
        return cache.overrun
    end
    state.tacticalCacheMisses = (state.tacticalCacheMisses or 0) + 1
    local overrun = Combat.assessOverrun(actor, snapshot, weapon, commands, {
        playerRequested = designationActive == true,
        pushed = designationActive == true and designation.pushed == true,
        target = target,
        kitingMemo = kitingMemo,
    })
    if snapshotTime ~= nil then
        state.tacticalCache = {
            snapshotTime = snapshotTime,
            target = target.actor,
            weaponItem = weaponItem,
            commandKey = commandKey,
            expires = now + (U().config("combatTacticalIntervalMs")),
            overrun = overrun,
        }
    else
        -- Synthetic callers commonly mutate their fixtures between calls without
        -- advancing a snapshot clock. Never let the production cache hide that.
        state.tacticalCache = nil
    end
    return overrun
end

local function stabilizeSpacingAction(state, chosen, target, now, row)
    row = row or SC.CombatActionTypes.of(chosen)
    if row and row.delaysSpacing(state, target, now) then
        -- A safety backstep may interrupt an approach immediately, but do not
        -- reverse it again on the next reflex pulse. Hold aim for one short player-
        -- sized input window while live geometry settles.
        return { kind = "hold_range", score = chosen.score }
    end
    return chosen
end

local function passiveMayFight(target, player, snapshot)
    local emergency = U().config("combatStealthEmergencyRadius")
    if target.attacking or (target.distanceSq or math.huge) <= emergency * emergency then return true end
    if player and U().distanceSq(player, target.actor) <= 4 and snapshot.player and snapshot.player.immediateThreats > 0 then return true end
    if type(snapshot.allies) == "table" then
        for _, ally in ipairs(snapshot.allies) do
            if U().distanceSq(ally.actor, target.actor) <= 2.25 then return true end
        end
    end
    return false
end

local function closeDefenseMayFight(actor, target, player, snapshot)
    local radius = U().config("combatCloseDefenseRadius")
    local radiusSq = radius * radius
    if target.attacking or (target.distanceSq or U().distanceSq(actor, target.actor)) <= radiusSq then
        return true
    end
    if player and U().sameFloor(player, target.actor)
        and U().distanceSq(player, target.actor) <= radiusSq then return true end
    for _, ally in ipairs(snapshot.allies or {}) do
        if ally.actor and U().sameFloor(ally.actor, target.actor)
            and U().distanceSq(ally.actor, target.actor) <= radiusSq then return true end
    end
    return false
end

function Combat.alertWeaponContact(actor, snapshot)
    local utility = U()
    local radius = utility.config("combatCloseDefenseRadius")
    for _, threat in ipairs(snapshot.threats or {}) do
        if threat.actor and threat.visible == true and threat.safeBarrier ~= true
            and threat.obstructed ~= true and threat.posture ~= "downed"
            and (tonumber(threat.distanceSq) or math.huge) <= radius * radius
            and (threat.targeting or threat.attacking or (tonumber(threat.closingSpeed) or 0) > 0)
            and utility.sameFloor(actor, threat.actor) then return true end
    end
    return false
end

local function outsideTravelRoad(target, policy)
    if type(policy) ~= "table" or type(policy.first) ~= "table"
        or type(policy.last) ~= "table" or not tonumber(policy.width) then
        return false
    end
    local x, y = U().position(target.actor)
    if x == nil or y == nil then return false end
    local first, last = policy.first, policy.last
    local dx, dy = last.x - first.x, last.y - first.y
    local lengthSq = dx * dx + dy * dy
    local t = lengthSq > 0 and math.max(0, math.min(1,
        ((x - first.x) * dx + (y - first.y) * dy) / lengthSq)) or 0
    local offset = math.sqrt((x - first.x - t * dx)^2
        + (y - first.y - t * dy)^2)
    return offset > policy.width * 0.5 + 1
end

local doctrineMayFight = (function()
    local function defaultDoctrine(commands)
        return commands.combatMode == "passive" and "stealth"
            or commands.combatMode == "aggressive" and "weapons_free"
            or commands.weaponPriority == "firearm" and "ranged_support"
            or "close_defense"
    end

    local function permitsTravelContact(actor, target, travel)
        local radius = tonumber(travel.radius) or 2.5
        local distanceSq = target.distanceSq or U().distanceSq(actor, target.actor)
        -- An adjacent rescue may cross the radius. The road still bounds pursuit.
        if distanceSq > radius * radius
            and not (target.rescue == true and distanceSq <= 9) then return false end
        return not (distanceSq > 9 and outsideTravelRoad(target, travel))
    end

    local function breachOpening(actor, target, doctrine)
        local reach = doctrine == "stealth"
            and (U().config("combatBreachStealthRadius"))
            or (U().config("combatBreachRadius"))
        return (target.distanceSq or U().distanceSq(actor, target.actor)) <= reach * reach
    end

    local function doctrineMayFight(actor, target, player, snapshot, commands)
        local doctrine = commands.combatDoctrine
        if doctrine == nil then doctrine = defaultDoctrine(commands) end
        local travel = type(commands.expeditionTravelCombat) == "table"
            and commands.expeditionTravelCombat or nil
        if travel and not permitsTravelContact(actor, target, travel) then return false end
        if target.rescue == true then return true end
        if target.breaching == true and breachOpening(actor, target, doctrine) then return true end
        if target.fallen == true and (target.distanceSq or U().distanceSq(actor, target.actor))
            <= (U().config("combatStompPursuitDistance")) ^ 2 then return true end
        if doctrine == "stealth" then return passiveMayFight(target, player, snapshot) end
        if doctrine == "close_defense" then
            return closeDefenseMayFight(actor, target, player, snapshot)
        end
        if doctrine == "ranged_support" then return target.visible == true and target.obstructed ~= true end
        local radius = U().config("combatWeaponsFreeRadius")
        if travel then radius = math.min(radius, tonumber(travel.radius) or 2.5) end
        return target.attacking == true
            or (target.distanceSq or U().distanceSq(actor, target.actor)) <= radius * radius
    end
    return doctrineMayFight
end)()

Combat._doctrineMayFightForTests = doctrineMayFight

local function urgentTargetChange(candidate, previous)
    if not previous then return true end
    if candidate.activeGrappler and previous.targetRule == "priority" then return true end
    if previous.activeGrappler and candidate.targetRule == "priority" then return false end
    if candidate.rescue == true and previous.rescue ~= true then return true end
    if candidate.playerDesignation == "focus" and previous.playerDesignation ~= "focus" then return true end
    local radius = U().config("combatShoveDistance")
    local distanceSq, previousSq = candidate.distanceSq or math.huge, previous.distanceSq or math.huge
    -- Several contacts in shove range are not several new emergencies. Only
    -- a higher danger tier interrupts the current viable engagement.
    if candidate.attacking == true and previous.attacking ~= true
        and distanceSq <= (U().config("perceptionAttackCommitRadius"))^2
        and previousSq > radius^2 then return true end
    if distanceSq <= radius^2 and previousSq > radius^2 then return true end
    return distanceSq <= (radius * 0.6)^2 and previousSq > (radius * 0.85)^2
end

local function stableTargetScore(record)
    -- Rear/flank awareness still ranks new contacts and feeds danger handling.
    -- Once engaged, our own turn must not make the other contact win merely
    -- because it just became the new rear. Compare the remaining live facts.
    return (tonumber(record.score) or 0) - (tonumber(record.bearingScore) or 0)
end

local function offensiveAction(action)
    local row = SC.CombatActionTypes.of(action)
    return row ~= nil and row.strike
end

function Combat.facingThreat(actor, snapshot)
    if type(snapshot) ~= "table" then return nil end
    local first = (snapshot.immediateAttackers or {})[1] or (snapshot.threats or {})[1]
    if SC.TargetRules and SC.TargetRules.enabled and first and SC.ZombieFacts.ignored(first.actor) then
        first = nil
        for _, threat in ipairs(snapshot.threats or {}) do
            if not SC.ZombieFacts.ignored(threat.actor) then
                first = threat
                break
            end
        end
    end
    local state = states[actor]
    local target = state and state.target
    if target == nil or U().isGoneTarget(target)
        or (SC.TargetRules and SC.TargetRules.enabled and SC.ZombieFacts.ignored(target)) then return first end
    for index, record in ipairs(snapshot.threats or {}) do
        if index > (U().config("perceptionThreatLimit")) then break end
        if record.actor == target and record.visible ~= false and record.obstructed ~= true
            and U().sameFloor(actor, target) then
            if type(first) == "table" and first.actor ~= nil and first.actor ~= target
                and urgentTargetChange(first, record) then return first end
            return record
        end
    end
    return first
end

local function selectDoctrineTarget(actor, scored, player, snapshot, commands, state, now)
    local best
    for _, target in ipairs(scored) do
        if doctrineMayFight(actor, target, player, snapshot, commands) then best = target break end
    end
    if not best then return nil end
    local previous
    if state.target then
        for _, candidate in ipairs(scored) do
            if candidate.actor == state.target
                and doctrineMayFight(actor, candidate, player, snapshot, commands) then
                previous = candidate
                break
            end
        end
    end
    local emergency = urgentTargetChange(best, previous)
    local margin = U().config("combatTargetScoreMargin")
    local committed = now < (state.targetCommitUntil or 0)
    if not committed then margin = margin * 0.5 end
    if previous and previous.actor ~= best.actor
        and not emergency and (committed
            or stableTargetScore(best) < stableTargetScore(previous) + margin) then
        return previous, state.targetCommitUntil
    end
    local commitUntil = state.targetCommitUntil
    if previous == nil or previous.actor ~= best.actor then
        local commitMs
        if best.playerDesignation == "focus" then
            commitMs = U().config("combatDesignationCommitMs")
        else
            local ranged = commands.combatDoctrine == "ranged_support"
            commitMs = ranged and (U().config("combatRangedCommitMs"))
                or (U().config("combatMeleeCommitMs"))
        end
        commitUntil = now + commitMs
    end
    -- Doctrine only proposes a contact. Refreshing the incumbent's lease here
    -- kept it committed forever when the viable-pair selector rejected the
    -- proposal on every pulse. The accepting lane commits its actual choice.
    return best, commitUntil
end

-- Score bounded target/action pairs instead of committing to a target before
-- discovering whether anything useful can be done to it. This prevents a prone
-- zombie with no safe stomp from suppressing a viable swing at a standing one.
Combat._selectDoctrineTargetForTests = selectDoctrineTarget

local PairSelection = {}

-- A gunner may move away from a different, closer zombie without abandoning
-- an unobstructed shot at its current target. Contact/rescue/player overrides
-- are checked by the caller before this ordinary firing preference applies.
function PairSelection.keepRangedFocus(actor, previous, best)
    local gun = previous and previous.weapon
    local types = SC.CombatActionTypes
    local previousType = types.byId(previous and previous.action.kind)
    if not gun or gun.ranged ~= true or gun.equipped ~= true
        or not best or not best.weapon or best.weapon.item ~= gun.item then return false end
    local bestType = types.byId(best.action.kind)
    if not bestType or not bestType.rangedFocus or not previousType or not previousType.rangedFocus
        or previous.target.playerDesignation == "avoid"
        or best.target.breaching == true and previous.target.breaching ~= true then return false end
    -- A knockdown can force a temporary different shot. Prefer a clearly more
    -- injured viable target when it stands again, rather than locking onto the
    -- fresh replacement and spreading a whole magazine across the group.
    if (tonumber(best.rangedFinish) or 0) > (tonumber(previous.rangedFinish) or 0) + 4 then
        return false
    end
    local reach = numberCall(gun.item, "getMaxRange", tonumber(gun.range) or 0, actor)
        * numberCall(gun.item, "getRangeMod", 1, actor)
    return previous.distance > (U().config("combatFirearmMinDistance"))
        and previous.distance <= reach
end

Combat._keepRangedFocusForTests = PairSelection.keepRangedFocus

function PairSelection.collectTargets(context)
    local actor, player, snapshot = context.actor, context.player, context.snapshot
    local scored, commands, state = context.scored, context.commands, context.state
    local targets, seen = {}, setmetatable({}, { __mode = "k" })
    local hardCap = math.max(1,
        math.floor(U().config("combatTargetActionHardCap")))
    local desired = math.min(hardCap, math.max(1,
        math.floor(U().config("combatTargetActionCandidates"))))
    for _, candidate in ipairs(scored or {}) do
        if #targets >= hardCap then break end
        if doctrineMayFight(actor, candidate, player, snapshot, commands) then
            targets[#targets + 1] = candidate
            seen[candidate.actor] = true
        end
    end
    local committedTarget = state.target
    if committedTarget and not seen[committedTarget] then
        for _, candidate in ipairs(scored or {}) do
            if candidate.actor == committedTarget
                and doctrineMayFight(actor, candidate, player, snapshot, commands) then
                if #targets >= hardCap then targets[#targets] = candidate
                else targets[#targets + 1] = candidate end
                seen[candidate.actor] = true
                break
            end
        end
    end

    context.targets, context.committedTarget, context.desired = targets, committedTarget, desired
end

-- Melee's short finish radius must not hide a wounded zombie inside a gun's
-- firing range. Only bounded viable firearm candidates sample this evidence.
function PairSelection.rangedFinish(target, distance, now, weapon, snapshot)
    if not groundedTarget(target.actor)
        and (tonumber(target.woundedScore) or 0) == 0
        and snapshot.encircled ~= true
        and (tonumber(snapshot.reachableImmediateCount)
            or tonumber(snapshot.closeImmediateCount) or 0) == 0 then
        return woundedTargetScore(target.actor, distance * distance, now, math.min(12, weapon.range)) * 0.375
    end
    return 0
end

function PairSelection.scoreOffers(context, performance, types)
    local actor, player, snapshot, state = context.actor, context.player, context.snapshot, context.state
    local commands, now, preference = context.commands, context.now, context.preference
    local preferredTarget, kitingMemo = context.preferredTarget, context.kitingMemo
    local targets, committedTarget, desired = context.targets, context.committedTarget, context.desired
    local weaponMs, readinessMs, actionsMs = 0, 0, 0
    local pairs, retreatPair = {}, nil
    local viableTargets, committedEvaluated = 0, committedTarget == nil
    -- Inventory choice depends on coarse tactical bands, not target identity.
    -- Reuse it within this pulse so widening the bounded candidate scan does not
    -- multiply inventory and body-state work.
    -- The context's three numeric slots hold this pulse's distance-band loadouts.
    local readinessByWeapon = {}
    local floorWeapon, floorInventory, floorLoadoutChecked
    for _, target in ipairs(targets) do
        local distance = math.sqrt(target.distanceSq or U().distanceSq(actor, target.actor))
        local weapon, inventory
        if groundedTarget(target.actor) then
            -- Finish with what is visibly in hand, not an inventory candidate
            -- that has not been equipped yet. Native player code selects its
            -- floor animation from that same primary HandWeapon. Read this once
            -- per pulse, without searching the inventory for every prone target.
            if not floorLoadoutChecked then
                floorWeapon = equippedFinisherWeapon(actor)
                floorInventory = select(1, U().call(actor, "getInventory"))
                floorLoadoutChecked = true
            end
            weapon, inventory = floorWeapon, floorInventory
        else
            local band = weaponDistanceBand(distance)
            local selection = context[band]
            if selection == nil then
                local phaseStarted = performance and performance.preciseNowMs()
                local selected, items = responsiveWeapon(actor, state, preference, distance,
                    Combat._engagementPressure(snapshot), snapshot, now, target)
                if phaseStarted then weaponMs = weaponMs
                    + performance.preciseNowMs() - phaseStarted end
                selection = { weapon = selected, inventory = items }
                context[band] = selection
            end
            weapon, inventory = selection.weapon, selection.inventory
        end
        local readinessKey = weapon and weapon.item or "unarmed"
        local readiness = readinessByWeapon[readinessKey]
        if readiness == nil then
            local phaseStarted = performance and performance.preciseNowMs()
            readiness = Combat.readiness(actor, snapshot, weapon, commands)
            if phaseStarted then readinessMs = readinessMs
                + performance.preciseNowMs() - phaseStarted end
            readinessByWeapon[readinessKey] = readiness
        end
        local phaseStarted = performance and performance.preciseNowMs()
        local actions = actionUtilities(actor, player, snapshot, target, weapon,
            inventory, commands, readiness, kitingMemo)
        if phaseStarted then actionsMs = actionsMs
            + performance.preciseNowMs() - phaseStarted end
        local useful = false
        local rangedFinish = 0
        if weapon and weapon.ranged and weapon.ammo > 0 then
            rangedFinish = PairSelection.rangedFinish(target, distance, now, weapon, snapshot)
        end
        for _, action in ipairs(actions) do
            local row = types.of(action)
            local bonus = row and row.doctrineBonus and row.doctrineBonus[commands.combatDoctrine]
            if bonus then action.score = action.score + bonus end
            local pair = {
                target = target, weapon = weapon, inventory = inventory,
                readiness = readiness, action = action, distance = distance,
                rangedFinish = rangedFinish + math.min(24,
                    (tonumber(target.woundedScore) or 0) * 0.375),
                score = (tonumber(action.score) or 0)
                    + (tonumber(target.score) or 0) * 0.35
                    + (tonumber(target.woundedScore) or 0) * 0.65
                    + rangedFinish * (row and row.rangedFinishWeight or 0),
            }
            if row and row.withdraw then
                if target == preferredTarget and (retreatPair == nil
                    or pair.score > retreatPair.score) then retreatPair = pair end
            else
                pairs[#pairs + 1] = pair
                useful = true
            end
        end
        if useful then viableTargets = viableTargets + 1 end
        if committedTarget and target.actor == committedTarget then committedEvaluated = true end
        if viableTargets >= desired and committedEvaluated then break end
    end
    if retreatPair then pairs[#pairs + 1] = retreatPair end
    context.pairs = pairs
    return weaponMs, readinessMs, actionsMs
end

function PairSelection.higherScore(a, b)
    if a.target.activeGrappler ~= b.target.activeGrappler then
        return a.target.activeGrappler == true
    end
    if a.score == b.score then
        return (a.target.distanceSq or math.huge) < (b.target.distanceSq or math.huge)
    end
    return a.score > b.score
end

function PairSelection.choose(context)
    local actor, state, now = context.actor, context.state, context.now
    local pairs = context.pairs
    table.sort(pairs, PairSelection.higherScore)
    local best = pairs[1]
    if best == nil then return nil end

    -- Target commitment applies only among viable pairs. It may stabilize a
    -- close contest, but it cannot preserve a target whose only action vanished.
    if state.target and best.target.actor ~= state.target then
        local previous
        for _, pair in ipairs(pairs) do
            if pair.target.actor == state.target then previous = pair break end
        end
        -- A commitment to the older target cannot turn verified local footwork
        -- against the nearest pursuer back into a full withdrawal.
        local emergency = urgentTargetChange(best.target, previous and previous.target)
            or previous and offensiveAction(best.action) and not offensiveAction(previous.action)
            or best.action.localKite == true and previous
                and previous.action.localKite ~= true
        local margin = U().config("combatTargetPairMargin")
        local committed = now < (state.targetCommitUntil or 0)
        if not committed then margin = margin * 0.5 end
        local bestStable = best.score - (tonumber(best.target.bearingScore) or 0) * 0.35
        local previousStable = previous and previous.score
            - (tonumber(previous.target.bearingScore) or 0) * 0.35 or nil
        if previous and not emergency and (PairSelection.keepRangedFocus(actor, previous, best)
            or committed or bestStable < previousStable + margin) then
            best = previous
        end
    end
    return best
end

function PairSelection.commit(context, best)
    local state, now, commands = context.state, context.now, context.commands
    if state.target ~= best.target.actor then
        local commitMs = best.target.playerDesignation == "focus"
            and (U().config("combatDesignationCommitMs"))
            or (commands.combatDoctrine == "ranged_support"
                and (U().config("combatRangedCommitMs"))
                or (U().config("combatMeleeCommitMs")))
        state.targetCommitUntil = now + commitMs
    end
end

function PairSelection.recycleContext(context)
    local state = context.state
    context.actor, context.player, context.snapshot, context.scored = nil, nil, nil, nil
    context.commands, context.state, context.now, context.preference = nil, nil, nil, nil
    context.preferredTarget, context.kitingMemo = nil, nil
    context.targets, context.committedTarget, context.desired, context.pairs = nil, nil, nil, nil
    context[1], context[2], context[3] = nil, nil, nil
    state.pairContext = context
end

local function selectViablePair(context)
    local performance, types = SC.Performance, SC.CombatActionTypes
    PairSelection.collectTargets(context)
    local weaponMs, readinessMs, actionsMs = PairSelection.scoreOffers(context, performance, types)
    local best = PairSelection.choose(context)
    if best then PairSelection.commit(context, best) end
    if performance then
        performance.record("combat.pair-weapon", nil, weaponMs)
        performance.record("combat.pair-readiness", nil, readinessMs)
        performance.record("combat.pair-actions", nil, actionsMs)
    end
    PairSelection.recycleContext(context)
    return best
end

function Combat._selectViablePairForTests(...)
    local actor, player, snapshot, scored, commands, state, now, preference, preferredTarget, kitingMemo = ...
    local context = state.pairContext or {}
    state.pairContext = nil
    context.actor, context.player, context.snapshot, context.scored = actor, player, snapshot, scored
    context.commands, context.state, context.now, context.preference = commands, state, now, preference
    context.preferredTarget, context.kitingMemo = preferredTarget, kitingMemo
    return selectViablePair(context)
end

local roleMayAttack = (function()
    local function primaryNeedsHelp(claim, target)
        local primary = claim and claim.primary and claim.primary.actor or nil
        local primaryState = primary and states[primary] or nil
        if primaryState and primaryState.noEffectTarget == target.actor
            and (tonumber(primaryState.noEffectCollisions) or 0)
            >= (U().config("combatNoEffectReapproachCount")) then return true end
        local actionState = primary and select(1, U().call(primary, "getCompanionActionStateName")) or nil
        local lower = string.lower(tostring(actionState or ""))
        return string.find(lower, "grapple", 1, true) ~= nil
            or string.find(lower, "grab", 1, true) ~= nil
    end

    local function roleMayAttack(actor, role, claim, chosen, target, snapshot, row)
        if role == "primary" or not chosen then return true end
        row = row or SC.CombatActionTypes.of(chosen)
        local distanceSq = target.distanceSq or U().distanceSq(actor, target.actor)
        local emergency = target.attacking == true
            or distanceSq <= (U().config("combatShoveDistance")) ^ 2
            or snapshot.encircled == true
            or (tonumber(snapshot.closeImmediateCount) or tonumber(snapshot.immediateCount) or 0) > 1
        -- Claims set approach order. The friendly-fire corridor and native
        -- hit geometry still decide whether the attack lane is clear.
        if role == "reserve" then return emergency or row ~= nil and row.strike end
        local access = row and row.claimAccess
        if access and (access.unrestricted or access[role]) then return true end
        if emergency then return true end
        return primaryNeedsHelp(claim, target)
    end
    return roleMayAttack
end)()

Combat._roleMayAttackForTests = roleMayAttack

local function clearAimPreparation(state)
    state.aimTarget = nil
    state.aimStartedAt = nil
    state.aimRequiredMs = nil
end

-- A firing stance and a reload window are different amounts of space. Stay
-- inside the real weapon's reach; short modded guns must not kite beyond it.
-- The scale is an internal calibration knob, not a second difficulty setting.
function Combat.rangedSpacing(actor, weapon, readiness)
    if not weapon or weapon.ranged ~= true then return nil end
    local utility = U()
    local configuredScale = utility.config("combatRangedSpacingScale")
    if configuredScale <= 0 then return nil end -- Isolated comparison control.
    local reach = numberCall(weapon.item, "getMaxRange", tonumber(weapon.range) or 8, actor)
    local rangeMod = numberCall(weapon.item, "getRangeMod", 1, actor)
    reach = math.max(1, reach * (rangeMod > 0 and rangeMod or 1))
    local skill = utility.clamp(tonumber(readiness and readiness.combatSkill)
        or utility.perkLevel(actor, "Aiming", 0), 0, 10)
    local scale = utility.clamp(configuredScale, 0.5, 1.3)
    local upper = math.max(0.8, math.min(9, reach - 0.75))
    local firing = math.min(upper, math.max(math.min(3, upper),
        (reach * 0.32 + skill * 0.18) * scale))
    local resume = math.min(reach - 0.25, firing + 1.5)
    local reload = math.max(firing, math.min(10,
        firing + 1.8 - skill * 0.1))
    return { firing = firing, resume = math.max(firing, resume),
        reload = reload, reloadResume = reload + 1.5, reach = reach }
end

local function rangedReposition(actor, snapshot, target, weapon, inventory,
        readiness, state, chosen)
    local utility = U()
    local band = Combat.rangedSpacing(actor, weapon, readiness)
    state.rangedBand = band
    if not band or not target or target.safeBarrier == true
        or target.visible == false or target.obstructed == true
        or not utility.sameFloor(actor, target.actor) then
        state.rangedReposition = nil
        return chosen
    end
    local service = weapon.ammo <= 0 or weapon.jammed or weapon.needsRack
    if weapon.ammo <= 0 and not hasReloadAmmo(inventory, weapon) then
        state.rangedReposition = nil
        return chosen
    end
    -- Do not cancel a reload/rack which already owns this exact gun. Native
    -- action timing remains authoritative; urgent contact defence still wins
    -- in the existing overrun lane before this positioning helper is reached.
    if type(ISTimedActionQueue) == "table"
        and type(ISTimedActionQueue.getTimedActionQueue) == "function" then
        local queue = ISTimedActionQueue.getTimedActionQueue(actor)
        local pending = queue and queue.queue or {}
        -- Include the queued gun action while native inventory transfers fetch
        -- its cartridges. Running during those transfers cancels the whole
        -- reload chain before a loose-round gun receives its first cartridge.
        for index = 0, math.min(#pending, 16) do
            local active = index == 0 and queue and queue.current or pending[#pending-index+1]
            local kind = active and active.Type
            if active and active.gun == weapon.item
                and (kind == "ISReloadWeaponAction" or kind == "ISRackFirearm"
                    or kind == "ISInsertMagazine" or kind == "ISEjectMagazine") then return chosen end
        end
    end
    -- Respect full withdrawal, contact defence and authored finisher decisions.
    local row = SC.CombatActionTypes.of(chosen) or false
    if not row or not row.rangedSpacing then
        state.rangedReposition = nil
        return chosen, row
    end
    local nearestActor = not groundedTarget(target.actor) and target.actor or nil
    local nearest = nearestActor and utility.distance(actor, nearestActor) or math.huge
    for index = 1, math.min(#(snapshot.threats or {}), 32) do
        local threat = snapshot.threats[index]
        local other = threat and threat.actor
        if other and threat.visible ~= false and threat.obstructed ~= true
            and threat.safeBarrier ~= true and not utility.isGoneTarget(other)
            and utility.sameFloor(actor, other) and not groundedTarget(other) then
            local distance = utility.distance(actor, other)
            if distance < nearest then nearest, nearestActor = distance, other end
        end
    end
    local minimum, resume = service and band.reload or band.firing,
        service and band.reloadResume or band.resume
    local previous = state.rangedReposition
    local continuing = previous and previous.weapon == weapon.item
        and previous.service == service and nearest < resume
    local now = utility.nowMs()
    local enoughSpace = continuing and nearest >= minimum + 0.25
        and now - (previous.startedAt or now)
            >= (utility.config("combatRangedRepositionMaxMs"))
    if nearest >= minimum and (not continuing or enoughSpace) then
        state.rangedReposition = nil
        return chosen, row
    end
    -- Never turn our back inside grab range. Existing shove/escape scoring owns
    -- that emergency; early spacing is intended to avoid arriving there.
    if nearest <= (utility.config("combatFirearmMinDistance")) then
        state.rangedReposition = nil
        return chosen, row
    end
    if not SC.Navigation or type(SC.Navigation.combatVector) ~= "function" then return chosen, row end
    local dx, dy, steered = SC.Navigation.combatVector(actor, nearestActor, "backstep", snapshot)
    if dx == nil or dy == nil or Combat.stepsOntoStairs(actor, dx, dy) then
        state.rangedReposition = nil
        return chosen, row
    end
    state.rangedReposition = { weapon = weapon.item, service = service,
        startedAt = continuing and previous.startedAt or now }
    clearAimPreparation(state)
    return { kind = "backstep", score = chosen.score,
        moveX = dx, moveY = dy, microSteered = steered == true,
        rangedReposition = true, rangedService = service, spacingThreat = nearestActor }
end

Combat._rangedRepositionForTests = function(...)
    return (rangedReposition(...))
end

-- Native reload/rack timing and ammunition remain authoritative while the
-- lower body walks away. This runs only in the decision's retained gun-service
-- lane; it never starts another attack or cancels the timed-action queue.
function Combat.updateRangedService(actor, snapshot)
    local utility = U()
    if not SC.NativeCombatActions or type(SC.NativeCombatActions.serviceKind) ~= "function" then
        return false, "gun_service_unavailable"
    end
    local kind, active = SC.NativeCombatActions.serviceKind(actor)
    if not kind or not active then return false, "gun_service_finished" end
    SC.NativeCombatActions.releaseCompletedInput(actor)
    local state = stateFor(actor)
    state.rangedReposition = nil
    local function hold(reason)
        state.rangedServiceMoving = nil
        holdCombatPosition(actor)
        return false, reason
    end
    if active.stopOnWalk ~= false or active.stopOnRun ~= true
        or state.retreating or state.guardPost or Combat.atStairs(actor) then
        return hold("gun_service_stationary")
    end
    local nearest, target = math.huge, nil
    for index = 1, math.min(#(snapshot.threats or {}), 32) do
        local threat = snapshot.threats[index]
        local other = threat and threat.actor
        if other and threat.visible ~= false and threat.obstructed ~= true
            and threat.safeBarrier ~= true and not utility.isGoneTarget(other)
            and utility.sameFloor(actor, other) and not groundedTarget(other) then
            local gap = utility.distance(actor, other)
            if gap < nearest then nearest, target = gap, other end
        end
    end
    local band = Combat.rangedSpacing(actor, { item = active.gun, ranged = true })
    if not band or not target or nearest >= band.reloadResume
        or nearest <= (utility.config("combatFirearmMinDistance")) then
        return hold("gun_service_has_space")
    end
    if not SC.Navigation or type(SC.Navigation.combatVector) ~= "function" then
        return hold("gun_service_no_steering")
    end
    local dx, dy, steered = SC.Navigation.combatVector(actor, target, "backstep", snapshot)
    if dx == nil or dy == nil or Combat.stepsOntoStairs(actor, dx, dy) then
        return hold("gun_service_step_blocked")
    end
    local moved, why = utility.move(actor, "walk", {
        action = "backstep", target = target, awayFrom = target,
        dx = dx, dy = dy, allowMovingTurn = true, microSteered = steered == true,
        firearmService = active, weapon = active.gun,
    })
    if moved then
        state.rangedServiceMoving = active
        clearAimPreparation(state)
    else
        hold("gun_service_walk_rejected")
    end
    return moved, why
end

local function prepareRangedShot(actor, state, snapshot, target, weapon, readiness,
        player, commands, now)
    if not weapon or weapon.ranged ~= true or weapon.equipped ~= true
        or weapon.ammo <= 0 or commands.holdFire == true
        or not target or target.visible ~= true or target.obstructed == true
        or readiness.immediate > 0
        or lineBlockedByFriendly(actor, target.actor, player, snapshot) then
        clearAimPreparation(state)
        return false, "aim_not_required"
    end
    local distance = math.sqrt(target.distanceSq or U().distanceSq(actor, target.actor))
    if distance < (U().config("combatFirearmMinDistance")) + 0.5 then
        clearAimPreparation(state)
        return false, "aim_not_safe"
    end
    if state.aimTarget ~= target.actor then
        state.aimTarget = target.actor
        state.aimStartedAt = now
        state.aimRequiredMs = U().clamp(
            (U().config("combatAimBaseMs"))
                - readiness.combatSkill * (U().config("combatAimSkillReductionMs"))
                + readiness.panic * (U().config("combatAimPanicPenaltyMs"))
                + readiness.stress * (U().config("combatAimStressPenaltyMs"))
                + math.max(0, distance - 5) * 18,
            U().config("combatAimMinimumMs"),
            U().config("combatAimMaximumMs"))
    end
    local elapsed = now - (tonumber(state.aimStartedAt) or now)
    if elapsed >= (tonumber(state.aimRequiredMs) or 0) then return false, "aim_settled" end
    local accepted = true
    if state.lastAction ~= "aiming" then
        accepted = U().move(actor, "walk", {
            action = "ready_weapon",
            facingTarget = target.actor,
            target = target.actor,
            deliberateAim = true,
            requiredMs = state.aimRequiredMs,
        })
    end
    if accepted ~= true then
        clearAimPreparation(state)
        return false, "aim_rejected"
    end
    return true, "aiming"
end

local Retreat = {}

function Retreat.tether(actor, player, snapshot, commands)
    local utility = U()
    commands = type(commands) == "table" and commands or commandState(actor)
    local order = commands and commands.order or nil
    if not commands or commands.recruited ~= true
        or (order ~= "follow" and order ~= "regroup" and order ~= "retreat") then
        return nil
    end
    local anchor = player or (type(snapshot) == "table"
        and type(snapshot.player) == "table" and snapshot.player.actor or nil)
    if not anchor or not utility.isValidActor(anchor) or not utility.sameFloor(actor, anchor) then
        return nil
    end
    local soft = utility.config("combatFollowRetreatSoftLeash")
    local hard = math.max(soft,
        utility.config("combatFollowRetreatHardLeash"))
    return {
        anchor = anchor,
        currentDistance = utility.distance(actor, anchor),
        soft = soft,
        hard = hard,
    }
end

function Retreat.candidateAllowed(tether, square)
    if not tether or not square then return square ~= nil end
    local distance = U().distance(square, tether.anchor)
    if distance <= tether.hard then return true, distance end
    -- Once already separated, permit a bounded chain only when every segment
    -- measurably closes on the group. This lets a stranded follower work back
    -- from beyond the leash without authorising another outward hop.
    return tether.currentDistance > tether.hard
        and distance < tether.currentDistance - 0.25, distance
end
Combat._retreatCandidateAllowedForTests = Retreat.candidateAllowed

function Retreat.sharedPlan(actor, state, now, az, utility)
    local cohort = state and state.cohortKey or combatCohortKey(actor, nil)
    local key = tostring(cohort) .. ":" .. tostring(math.floor(az or 0))
    local plan = retreatPlans[key]
    local duration = utility.config("combatSharedRetreatMs")
    if not plan or now >= (plan.expires or 0) then
        plan = {
            cohort = cohort, floor = math.floor(az or 0), createdAt = now,
            expires = now + duration,
            assignments = setmetatable({}, { __mode = "k" }), reserved = {},
        }
        retreatPlans[key] = plan
    end
    return plan, duration
end

function Retreat.keepSharedSquare(actor, plan, tether, utility)
    local existing = plan.assignments[actor]
    if existing and utility.isSquareFree(existing)
        and Retreat.candidateAllowed(tether, existing) then return existing end
    if existing then
        local existingKey = utility.squareKey(existing)
        if existingKey and plan.reserved[existingKey] == actor then
            plan.reserved[existingKey] = nil
        end
        plan.assignments[actor] = nil
    end
end

function Retreat.candidateScore(candidate, tether, cohesionDistance, utility, danger)
    local score = tonumber(candidate.score)
        or -(danger or tonumber(candidate.danger) or 0) * 20
            - (tonumber(candidate.corridorDanger) or 0)
                * (utility.config("combatRetreatCorridorDangerPenalty"))
    if tether and candidate.cohesionDistance == nil then
        score = score + (tether.currentDistance - (cohesionDistance or 0))
                * (utility.config("combatRetreatCohesionWeight"))
            - math.max(0, (cohesionDistance or 0) - tether.soft)
                * (utility.config("combatRetreatCohesionPenalty"))
    end
    return score
end

function Retreat.bestLocalSquare(actor, plan, candidates, tether, utility)
    local best, bestScore
    for _, candidate in ipairs(candidates) do
        local square = candidate.square
        local allowed, cohesionDistance = Retreat.candidateAllowed(tether, square)
        local key = square and utility.squareKey(square) or nil
        local owner = key and plan.reserved[key] or nil
        if allowed and square and (owner == nil or owner == actor) and utility.isSquareFree(square) then
            local score = Retreat.candidateScore(candidate, tether, cohesionDistance, utility)
            if best == nil or score > bestScore then best, bestScore = candidate, score end
        end
    end
    return best
end

function Retreat.beginDirection(plan, best, ax, ay, target, utility)
    if plan.directionX == nil and best and best.square then
        local tx, ty = utility.position(best.square)
        local length = tx and math.sqrt((tx - ax) ^ 2 + (ty - ay) ^ 2) or 0
        if length > 0.001 then
            plan.directionX, plan.directionY = (tx - ax) / length, (ty - ay) / length
            plan.source = target and target.actor or nil
            plan.danger = tonumber(best.danger) or 0
        end
    end
end

function Retreat.bestAlignedSquare(actor, plan, candidates, tether, utility, ax, ay)
    local aligned, alignedScore
    for _, candidate in ipairs(candidates) do
        local square = candidate.square
        local key = square and utility.squareKey(square) or nil
        local owner = key and plan.reserved[key] or nil
        local tx, ty = utility.position(square)
        local allowed, cohesionDistance = Retreat.candidateAllowed(tether, square)
        if allowed and square and tx and (owner == nil or owner == actor) and utility.isSquareFree(square) then
            local dx, dy = tx - ax, ty - ay
            local length = math.sqrt(dx * dx + dy * dy)
            local dot = length > 0.001 and plan.directionX
                and (dx / length) * plan.directionX + (dy / length) * plan.directionY or 1
            local danger = tonumber(candidate.danger) or 0
            local score = Retreat.candidateScore(candidate, tether, cohesionDistance, utility, danger) + dot * 6
            if dot >= (utility.config("combatSharedRetreatAlignment"))
                and (aligned == nil or score > alignedScore) then
                aligned, alignedScore = square, score
            end
        end
    end
    return aligned
end

function Retreat.reserveSharedSquare(actor, plan, chosen, duration, now, utility)
    if chosen then
        local key = utility.squareKey(chosen)
        local holder = key and plan.reserved[key] or nil
        -- Another companion can claim the destination during a native read.
        if holder ~= nil and holder ~= actor then return nil, plan, "retreat_square_reserved" end
        plan.assignments[actor] = chosen
        if key then plan.reserved[key] = actor end
        plan.expires = now + duration
    end
    return chosen, plan
end

local function sharedRetreatSquare(actor, state, snapshot, target, now, player, commands)
    local utility = U()
    local ax, ay, az = utility.position(actor)
    if ax == nil then return nil, nil end
    local tether = Retreat.tether(actor, player, snapshot, commands)
    local plan, duration = Retreat.sharedPlan(actor, state, now, az, utility)
    local existing = Retreat.keepSharedSquare(actor, plan, tether, utility)
    if existing then return existing, plan end

    local candidates = snapshot.escapeSquares or {}
    local best = Retreat.bestLocalSquare(actor, plan, candidates, tether, utility)
    Retreat.beginDirection(plan, best, ax, ay, target, utility)
    local aligned = Retreat.bestAlignedSquare(actor, plan, candidates, tether, utility, ax, ay)
    return Retreat.reserveSharedSquare(actor, plan, aligned or (best and best.square or nil), duration, now, utility)
end
Combat._sharedRetreatSquareForTests = sharedRetreatSquare

function Combat.sharedRetreatTarget(actor, player, snapshot, target)
    local state = stateFor(actor)
    state.cohortKey = state.cohortKey or combatCohortKey(actor, player)
    return sharedRetreatSquare(actor, state, snapshot or {}, target, U().nowMs(),
        player, commandState(actor))
end

local function breakoutLane(actor, player, snapshot)
    local utility = U()
    local origin = utility.squareOf(actor)
    local ax, ay, az = utility.position(origin)
    if not ax or not SC.Topology or not SC.Topology.classifyEdge then return nil end
    local best, bestDanger
    for _, threat in ipairs(snapshot.threats or {}) do
        local zombie = threat.actor
        local square = threat.square or utility.squareOf(zombie)
        local x, y, z = utility.position(square)
        local dx, dy = x and x - ax, y and y - ay
        if zombie and square and not utility.isGoneTarget(zombie)
            and not (SC.TargetRules and SC.TargetRules.enabled and SC.ZombieFacts.ignored(zombie))
            and z == az and math.abs(dx) + math.abs(dy) == 1
            and utility.distanceSq(actor, zombie) <= 2.25
            and not lineBlockedByFriendly(actor, zombie, player, snapshot, "melee", false, true) then
            local beyond = utility.gridSquare(x + dx, y + dy, z)
            local entry = SC.Topology.classifyEdge(actor, origin, square, {})
            local exit = beyond and SC.Topology.classifyEdge(actor, square, beyond, {})
            if entry and entry.traversable and entry.affordance == "open"
                and exit and exit.traversable and exit.affordance == "open" then
                local danger = 0
                for _, other in ipairs(snapshot.threats or {}) do
                    if other ~= threat and other.actor and not utility.isGoneTarget(other.actor) then
                        local distanceSq = utility.distanceSq(beyond, other.actor)
                        if distanceSq <= 1 then danger = danger + 5
                        elseif distanceSq <= 4 then danger = danger + 1 end
                    end
                end
                if danger < 5 and (not best or danger < bestDanger) then
                    best = { zombie = zombie, square = square, beyond = beyond }
                    bestDanger = danger
                end
            end
        end
    end
    return best
end

function Retreat.safeGround(context)
    local actor, target, snapshot = context.actor, context.target, context.snapshot
    local utility, currentState, survivalCritical = context.utility, context.state, context.survivalCritical
    -- Safe ground is the first place to fall back to. A member forced out of
    -- its seat gives the seat up instead of shuttling back into the crowd.
    local ground = currentState.guardPost
    if ground and ground.auto and SC.GuardPost then
        if SC.GuardPost.atPosition(actor, ground) then
            currentState.safeGroundAbandoned = ground.serial
        elseif currentState.safeGroundAbandoned ~= ground.serial
            and SC.Navigation and type(SC.Navigation.request) == "function" then
            local goal = utility.gridSquare(ground.position.x, ground.position.y, ground.position.z)
            local ok = goal and SC.Navigation.request(actor, goal, "jog", {
                action = "combat_retreat", snapshot = snapshot, awayFrom = target and target.actor,
                urgent = true, escapeSpeedOverride = true, survivalCritical = survivalCritical == true,
                arrivalDistance = 0.4, requireSameSquare = true,
            })
            if ok then return true, "safe_ground" end
        end
    end
end

function Retreat.ladder(context)
    local actor, player, snapshot = context.actor, context.player, context.snapshot
    local commands, currentState = context.commands, context.state
    context.tether = Retreat.tether(actor, player, snapshot, commands)
    -- A door guard never retreats through its own door into the queue.
    local doorPost = currentState.guardPost and currentState.guardPost.post
    if not (doorPost and doorPost.kind == "door" and SC.GuardPost) then doorPost = nil end
    context.doorPost = doorPost
    if not doorPost and SC.Decision and SC.Decision.requestLadderRetreat then
        local fled, reason = SC.Decision.requestLadderRetreat(actor, snapshot)
        if fled then return true, reason end
    end
end

function Retreat.chooseShared(context)
    context.shared, context.sharedPlan = sharedRetreatSquare(context.actor, context.state,
        context.snapshot, context.target, context.now, context.player, context.commands)
end

function Retreat.outsideDoor(context, square)
    local x, y = context.utility.position(square)
    local doorPost = context.doorPost
    return doorPost ~= nil and x ~= nil and SC.GuardPost.beyondDoor(doorPost, x + 0.5, y + 0.5)
end

function Retreat.routeAllowed(context, square)
    local key = square and context.utility.squareKey(square)
    local currentState = context.state
    if not key or Retreat.outsideDoor(context, square) or currentState.retreatBlockedKey == key
        and context.now < (currentState.retreatBlockedUntil or 0) then return false end
    local sharedPlan = context.sharedPlan
    local owner = sharedPlan and sharedPlan.reserved[key]
    return owner == nil or owner == context.actor
end

function Retreat.claimRoute(context, square)
    local utility, actor, sharedPlan = context.utility, context.actor, context.sharedPlan
    local key = utility.squareKey(square)
    context.state.retreatGoalKey = key
    if sharedPlan then
        local previous = sharedPlan.assignments[actor]
        local previousKey = previous and utility.squareKey(previous)
        if previousKey ~= key and sharedPlan.reserved[previousKey] == actor then
            sharedPlan.reserved[previousKey] = nil
        end
        sharedPlan.assignments[actor], sharedPlan.reserved[key] = square, actor
    end
end

function Retreat.chooseRemembered(context)
    if SC.Navigation and type(SC.Navigation.retreatTarget) == "function" then
        context.remembered, context.retreatPlan = SC.Navigation.retreatTarget(context.actor, context.snapshot)
    end
end

function Retreat.chooseEscape(context)
    local actor, utility, currentState = context.actor, context.utility, context.state
    local snapshot, tether, now = context.snapshot, context.tether, context.now
    local shared, sharedPlan = context.shared, context.sharedPlan
    local remembered, retreatPlan = context.remembered, context.retreatPlan
    local escape
    for _, candidate in ipairs(snapshot.escapeSquares or {}) do
        if Retreat.candidateAllowed(tether, candidate.square) and not Retreat.outsideDoor(context, candidate.square) then
            escape = candidate
            break
        end
    end
    if shared then
        local doorVeto = Retreat.outsideDoor(context, shared)
        local blockedKey = currentState.retreatBlockedKey
        if sharedPlan and (doorVeto or blockedKey and now < (currentState.retreatBlockedUntil or 0)) then
            local key = utility.squareKey(shared)
            if key and (doorVeto or key == blockedKey) and sharedPlan.reserved[key] == actor then
                sharedPlan.reserved[key] = nil
                if sharedPlan.assignments[actor] == shared then
                    sharedPlan.assignments[actor] = nil
                end
            end
        end
        if not doorVeto then
            escape = { square = shared, danger = sharedPlan and sharedPlan.danger or 0 }
        end
    end
    if remembered and retreatPlan and (tonumber(retreatPlan.danger) or 0) >= 5
        and escape and (tonumber(escape.danger) or 0) == 0 then remembered = nil end
    -- A combat retreat breaks contact locally; it must never send the companion
    -- sprinting to a distant remembered egress (its far map-entry route), which ran
    -- companions clean off the map when retreating. Cap the retreat distance and
    -- fall back to the nearby escape square when the remembered target is beyond it.
    if remembered then
        local retreatCap = utility.config("combatRetreatMaxDistance")
        if utility.distance(actor, remembered) > retreatCap
            or not Retreat.candidateAllowed(tether, remembered) then remembered = nil end
    end
    context.escape, context.remembered = escape, remembered
end

-- A near exit on open ground needs no route. Under a fight's load the
-- route search waits for budget while the crowd closes: a quarter of
-- retreats took over a second to start moving. Walk straight there when
-- the line is open and passes no zombie ahead.
function Retreat.direct(context, square)
    local actor, utility, snapshot = context.actor, context.utility, context.snapshot
    local target, survivalCritical = context.target, context.survivalCritical
    local limit = utility.config("combatDirectRetreatDistance")
    if limit <= 0 or square == nil or not SC.Navigation
        or type(SC.Navigation.openSegment) ~= "function" then return nil end
    local ax, ay, az = utility.position(actor)
    local gx, gy, gz = utility.position(square)
    if ax == nil or gx == nil or math.floor(gz or 0) ~= math.floor(az or 0) then return nil end
    gx, gy = gx + 0.5, gy + 0.5
    local dx, dy = gx - ax, gy - ay
    local spanSq = dx * dx + dy * dy
    if spanSq < 0.35 * 0.35 or spanSq > limit * limit then return nil end
    local clearance = utility.config("combatDirectRetreatClearance")
    for index, threat in ipairs(type(snapshot) == "table"
        and type(snapshot.threats) == "table" and snapshot.threats or {}) do
        if index > 16 then break end
        local other = type(threat) == "table" and threat.actor or nil
        local ox, oy
        if other ~= nil and not utility.isDead(other) then ox, oy = utility.position(other) end
        if ox ~= nil then
            -- A zombie behind or level with the start is what we are
            -- leaving; one along the way is not.
            local along = ((ox - ax) * dx + (oy - ay) * dy) / spanSq
            if along > 0.05 then
                along = math.min(1, along)
                local px, py = ax + dx * along - ox, ay + dy * along - oy
                if px * px + py * py < clearance * clearance then return nil end
            end
        end
    end
    if not SC.Navigation.openSegment(actor, gx, gy, az) then return nil end
    local accepted = utility.move(actor, "jog", {
        action = "combat_retreat", dx = dx, dy = dy, targetSquare = square,
        snapshot = snapshot, awayFrom = target and target.actor, urgent = true,
        escapeSpeedOverride = true, survivalCritical = survivalCritical == true,
    })
    if accepted then
        Retreat.claimRoute(context, square)
        return true, "direct_retreat"
    end
    return nil
end

-- A remembered square, the preferred exit and four distinct fallbacks can
-- use at most six slots. Reuse the context instead of allocating a route hash.
function Retreat.triedSquare(context, key)
    return key == context[1] or key == context[2] or key == context[3]
        or key == context[4] or key == context[5] or key == context[6]
end

function Retreat.trySquare(context, square, plan)
    local actor, utility, snapshot = context.actor, context.utility, context.snapshot
    local target, survivalCritical = context.target, context.survivalCritical
    local sharedPlan = context.sharedPlan
    local key = square and utility.squareKey(square)
    if not Retreat.routeAllowed(context, square) or key and Retreat.triedSquare(context, key) then return nil end
    if key then
        local count = context.triedCount + 1
        context.triedCount = count
        context[count] = key
    end
    local direct, directReason = Retreat.direct(context, square)
    if direct then return true, directReason end
    local ok, reason = SC.Navigation.request(actor, square, "jog", {
        action = "combat_retreat",
        snapshot = snapshot,
        awayFrom = target and target.actor,
        urgent = true,
        escapeSpeedOverride = true,
        survivalCritical = survivalCritical == true,
        retreatPlan = plan,
        sharedRetreat = sharedPlan,
    })
    if ok then
        Retreat.claimRoute(context, square)
        return true, reason
    end
    return false
end

function Retreat.routeSquares(context)
    if not SC.Navigation or type(SC.Navigation.request) ~= "function" then return end
    context.triedCount = 0
    local remembered, retreatPlan, escape = context.remembered, context.retreatPlan, context.escape
    local tether, snapshot = context.tether, context.snapshot
    local ok, reason = Retreat.trySquare(context, remembered, retreatPlan)
    if ok then return true, reason end
    ok, reason = Retreat.trySquare(context, escape and escape.square)
    if ok then return true, reason end
    -- A fence or vegetation edge may fail even after route preflight.
    -- Try other nearby exits on this same combat pulse instead of holding
    -- beside the zombie until the next decision interval.
    local attempts = 0
    for _, candidate in ipairs(snapshot.escapeSquares or {}) do
        if attempts >= 4 then break end
        if Retreat.candidateAllowed(tether, candidate.square) then
            ok, reason = Retreat.trySquare(context, candidate.square)
            if ok then return true, reason end
            if ok == false then attempts = attempts + 1 end
        end
    end
end

function Retreat.engineEscape(context)
    local actor, utility, snapshot = context.actor, context.utility, context.snapshot
    local target, survivalCritical, escape = context.target, context.survivalCritical, context.escape
    if escape and Retreat.routeAllowed(context, escape.square) then
        local accepted = utility.move(actor, "jog", {
            action = "combat_retreat",
            targetSquare = escape.square,
            enginePath = true,
            snapshot = snapshot,
            awayFrom = target and target.actor,
            urgent = true,
            escapeSpeedOverride = true,
            survivalCritical = survivalCritical == true,
        })
        if accepted then
            Retreat.claimRoute(context, escape.square)
            return true, "retreating"
        end
    end
end

function Retreat.tetherWalkback(context)
    local actor, utility, snapshot = context.actor, context.utility, context.snapshot
    local target, survivalCritical, tether = context.target, context.survivalCritical, context.tether
    if tether and tether.currentDistance >= tether.hard
        and SC.Navigation and type(SC.Navigation.request) == "function" then
        local anchorSquare = utility.squareOf(tether.anchor)
        if anchorSquare then
            local accepted, reason = SC.Navigation.request(actor, anchorSquare, "jog", {
                action = "combat_retreat",
                snapshot = snapshot,
                player = tether.anchor,
                movingTarget = true,
                urgent = true,
                escapeSpeedOverride = true,
                survivalCritical = survivalCritical == true,
                regroupTether = true,
                awayFrom = target and target.actor,
            })
            if accepted then return true, reason end
        end
    end
end

function Retreat.breakout(context)
    local actor, player, utility = context.actor, context.player, context.utility
    local snapshot, currentState, survivalCritical = context.snapshot, context.state, context.survivalCritical
    -- A critically wounded companion with no usable clear exit may have to
    -- shove one zombie aside and run through its tile. Use only an open two-edge
    -- lane; a barricade, fence, or second zombie is never a shortcut.
    if survivalCritical == true
        and (tonumber(medicalPressure(actor).health) or 100) <= 55 then
        local now = utility.nowMs()
        local lane = currentState.breakoutLane
        if lane and (now >= (lane.expires or 0)
            or utility.distance(actor, lane.beyond) <= 0.7) then
            lane = nil
            currentState.breakoutLane = nil
        end
        if not lane then
            lane = breakoutLane(actor, player, snapshot)
            if lane then
                lane.expires = now + 2400
                local shoved = utility.move(actor, "walk", {
                    action = "shove", target = lane.zombie,
                    retreatCounter = true, breakout = true,
                })
                if shoved then
                    currentState.breakoutLane = lane
                    return true, "breakout_shove"
                end
            end
        else
            local moved = utility.move(actor, "jog", {
                action = "corner_escape", targetSquare = lane.beyond,
                urgent = true, escapeSpeedOverride = true,
                survivalCritical = true, breakout = true,
            })
            if moved then return true, "breakout_run" end
        end
    else
        currentState.breakoutLane = nil
    end
end

function Retreat.corner(context)
    local actor, utility, snapshot = context.actor, context.utility, context.snapshot
    local target, survivalCritical = context.target, context.survivalCritical
    local threat = target and target.actor or nil
    if threat == nil then
        local immediate = snapshot and snapshot.immediateAttackers
            and snapshot.immediateAttackers[1] or nil
        local known = immediate or (snapshot and snapshot.threats and snapshot.threats[1])
        threat = type(known) == "table" and known.actor or known
    end
    if threat == nil then return false, "retreat_direction_unavailable" end
    local accepted = utility.move(actor, "jog", {
        action = "corner_escape",
        awayFrom = threat,
        lateral = true,
        collisionRecovery = true,
        urgent = true,
        escapeSpeedOverride = true,
        survivalCritical = survivalCritical == true,
    })
    return accepted == true, accepted and "corner_escape" or "retreat_rejected"
end

-- Direct movement and a route request are paired per eligible square. The
-- remembered destination therefore keeps its attempt before the shared exit.
Retreat.steps = {
    Retreat.safeGround,
    Retreat.ladder,
    Retreat.chooseShared,
    Retreat.chooseRemembered,
    Retreat.chooseEscape,
    Retreat.routeSquares,
    Retreat.engineEscape,
    Retreat.tetherWalkback,
    Retreat.breakout,
    Retreat.corner,
}

function Retreat.recycleExecution(state, context)
    context.actor, context.player, context.snapshot, context.target = nil, nil, nil, nil
    context.survivalCritical, context.state, context.commands, context.utility, context.now = nil, nil, nil, nil, nil
    context.tether, context.doorPost, context.shared, context.sharedPlan = nil, nil, nil, nil
    context.remembered, context.retreatPlan, context.escape, context.triedCount = nil, nil, nil, nil
    context[1], context[2], context[3], context[4], context[5], context[6] = nil, nil, nil, nil, nil, nil
    state.retreatExecutionContext = context
end

local function executeRetreat(actor, player, snapshot, target, survivalCritical, state, commands)
    local utility = U()
    local currentState = state or stateFor(actor)
    local now = utility.nowMs()
    local context = currentState.retreatExecutionContext or {}
    currentState.retreatExecutionContext = nil
    context.actor, context.player, context.snapshot, context.target = actor, player, snapshot, target
    context.survivalCritical, context.state, context.commands = survivalCritical, currentState, commands
    context.utility, context.now = utility, now
    local steps = Retreat.steps
    for index = 1, #steps do
        local accepted, reason = steps[index](context)
        if accepted ~= nil or reason ~= nil then
            Retreat.recycleExecution(currentState, context)
            return accepted, reason
        end
    end
    Retreat.recycleExecution(currentState, context)
end
Combat._executeRetreatForTests = executeRetreat

function Retreat.canCounter(target, state, now, utility)
    if utility.isGoneTarget(target.actor) then return false end
    local cooldown = utility.config("combatRetreatCounterCooldownMs")
    if now - (tonumber(state.lastRetreatCounterAt) or 0) < cooldown then return false end

    local enemy = target.actor
    local facts = SC.ZombieFacts and SC.ZombieFacts.get(enemy)
    local posture = facts and facts.zombie and facts.posture
    if posture == "downed" or not posture and utility.isZombie(enemy)
        and (boolCall(enemy, "isOnFloor") or boolCall(enemy, "isProne"))
        and not boolCall(enemy, "isCrawling") then
        return false
    end
    return true
end

function Retreat.fastCounter(context, utility)
    local actor, player, snapshot = context.actor, context.player, context.snapshot
    local target, weapon, commands = context.target, context.weapon, context.commands
    local overrun, state, now = context.overrun, context.state, context.now
    -- Fit and quick: land the swing on the zombie in front, then the next
    -- pulse steps back. Not when surrounded or with three already at arm's
    -- length.
    if snapshot.encircled ~= true
        and (tonumber(overrun.immediate) or math.huge)
            <= (utility.config("combatFastStrikeMaxImmediate"))
        and Combat.fastStrikeOpening(actor, player, snapshot, target, weapon, overrun.readiness)
        and utility.move(actor, "walk", {
            action = "attack_melee", weapon = weapon.item,
            target = target.actor, retreatCounter = true,
            combatDoctrine = commands.combatDoctrine,
        }) == true then
        state.lastRetreatCounterAt = now
        claimTarget(target.actor, actor, now)
        return true, "retreat_melee"
    end
end

function Retreat.counterWithinRisk(snapshot, overrun, utility)
    local immediate = tonumber(snapshot.closeImmediateCount)
        or tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})
    return not (snapshot.encircled == true
        or immediate > (utility.config("combatTacticalRetreatMaxImmediate"))
        or (tonumber(overrun.risk) or math.huge)
            > (utility.config("combatRetreatCoverFireMaxRisk")))
end

function Retreat.weaponCounter(context, utility, distance)
    local actor, player, snapshot = context.actor, context.player, context.snapshot
    local target, weapon, commands, overrun = context.target, context.weapon, context.commands, context.overrun
    local meleeMinimum, meleeMaximum
    if weapon and not weapon.ranged then
        meleeMinimum, meleeMaximum = Combat.meleeRange(actor, weapon.item)
    end
    local counterOuterEdge = meleeMaximum and math.max(
        (meleeMinimum or 0) + 0.12, meleeMaximum - 0.22) or math.huge
    local accepted, action
    local anticipatoryLead = weapon and weapon.equipped
        and Combat.anticipatoryMeleeWindow(actor, player, snapshot,
            target, weapon, overrun.readiness) or nil
    if anticipatoryLead then
        accepted = utility.move(actor, "walk", {
            action = "attack_melee", weapon = weapon.item,
            target = target.actor, retreatCounter = true,
            anticipatorySwing = true, anticipatoryLead = anticipatoryLead,
            closingSpeed = target.closingSpeed,
            combatDoctrine = commands.combatDoctrine,
        })
        action = "retreat_anticipatory_melee"
    elseif weapon and weapon.equipped and not weapon.ranged
        and (tonumber(weapon.condition) or 0) > 0
        and (tonumber(overrun.readiness.health) or 0) >= 75
        and (tonumber(snapshot.reachableCloseCount)
            or tonumber(snapshot.closeThreatCount) or 0) <= 1
        and #(snapshot.escapeSquares or {}) > 0
        and target.bearing == "front" and target.attacking ~= true
        and target.visible == true and target.obstructed ~= true
        and utility.sameFloor(actor, target.actor)
        and distance >= counterOuterEdge and distance <= (meleeMaximum or 0)
        and not Combat.leavesReach(actor, target.actor, meleeMaximum, utility.nowMs())
        and not pressureBehindSwing(actor, snapshot, target)
        and not lineBlockedByFriendly(actor, target.actor, player, snapshot, "melee") then
        accepted = utility.move(actor, "walk", {
            action = "attack_melee", weapon = weapon.item,
            target = target.actor, retreatCounter = true,
            combatDoctrine = commands.combatDoctrine,
        })
        action = "retreat_melee"
    end
    return accepted, action
end

function Retreat.contactCounter(context, utility, distance)
    local actor, player, snapshot = context.actor, context.player, context.snapshot
    local target, weapon, commands = context.target, context.weapon, context.commands
    local accepted, action
    if distance <= (utility.config("combatShoveDistance"))
        and utility.sameFloor(actor, target.actor)
        and not lineBlockedByFriendly(actor, target.actor, player, snapshot, "melee", false, true) then
        -- One controlled shove buys the next movement decision room to turn.
        accepted = utility.move(actor, "walk", {
            action = "shove", target = target.actor, retreatCounter = true,
        })
        action = "retreat_shove"
    elseif weapon and weapon.equipped and weapon.ranged and weapon.ammo > 0
        and commands.holdFire ~= true and commands.combatDoctrine ~= "stealth"
        and distance >= (utility.config("combatRetreatCoverFireMinDistance"))
        and distance <= math.max(1, tonumber(weapon.range) or 1)
        and target.visible == true and target.obstructed ~= true
        and utility.sameFloor(actor, target.actor)
        and not lineBlockedByFriendly(actor, target.actor, player, snapshot) then
        -- This is deliberate bounding fire, not simultaneous sliding and
        -- shooting: fire once, then the next decision resumes the escape path.
        accepted = utility.move(actor, "walk", {
            action = "attack_firearm", weapon = weapon.item, target = target.actor,
            friendlyFireChecked = true, lineOfSightChecked = true,
            retreatCounter = true, combatDoctrine = commands.combatDoctrine,
        })
        action = "retreat_cover_fire"
    end
    return accepted, action
end

local function executeRetreatCounter(context)
    local target, state, now = context.target, context.state, context.now
    if not target or not target.actor then return false end
    local utility = U()
    if not Retreat.canCounter(target, state, now, utility) then return false end
    local fast, reason = Retreat.fastCounter(context, utility)
    if fast then return true, reason end
    if not Retreat.counterWithinRisk(context.snapshot, context.overrun, utility) then return false end

    local actor = context.actor
    local distance = math.sqrt(target.distanceSq or utility.distanceSq(actor, target.actor))
    local accepted, action = Retreat.weaponCounter(context, utility, distance)
    -- A refused weapon request still owns this decision. The contact answers
    -- are only considered when no weapon request was made.
    if action == nil then accepted, action = Retreat.contactCounter(context, utility, distance) end
    if accepted ~= true then return false end
    state.lastRetreatCounterAt = now
    if action == "retreat_cover_fire" or action == "retreat_anticipatory_melee"
        or action == "retreat_melee" then
        claimTarget(target.actor, actor, now)
    end
    return true, action
end

Combat._executeRetreatCounterForTests = function(actor, player, snapshot, target, weapon, commands, ...)
    local overrun, state, now = ...
    return executeRetreatCounter({
        actor = actor, player = player, snapshot = snapshot, target = target, weapon = weapon,
        commands = commands, overrun = overrun, state = state, now = now,
    })
end

function Retreat.considerDefense(actor, player, snapshot, contact, reach, bestScore, utility)
    local candidate = contact and contact.actor
    if not candidate or contact.visible == false or contact.obstructed == true
        or utility.isGoneTarget(candidate) or not utility.sameFloor(actor, candidate)
        or (SC.TargetRules and SC.TargetRules.enabled and SC.ZombieFacts.ignored(candidate)) then return end
    local d2 = utility.distanceSq(actor, candidate)
    local floorAttack = groundedTarget(candidate)
    local score = d2 + (floorAttack and 4 or 0)
    if d2 <= reach * reach and (bestScore == nil or score < bestScore)
        and not lineBlockedByFriendly(actor, candidate, player, snapshot, "melee", floorAttack) then
        return contact, score, math.sqrt(d2)
    end
end

function Retreat.chooseDefense(actor, player, snapshot, target, reach, utility)
    local best, bestScore, distance = Retreat.considerDefense(actor, player, snapshot, target, reach, nil, utility)
    for index, contact in ipairs(snapshot.threats or {}) do
        if index > 32 then break end
        local candidate, score, gap = Retreat.considerDefense(actor, player, snapshot, contact, reach, bestScore, utility)
        if candidate then best, bestScore, distance = candidate, score, gap end
    end
    return best, distance
end

function Retreat.lastStandMelee(actor, target, weapon, distance, minimum, maximum, utility)
    if minimum and maximum and distance >= minimum and distance <= maximum then
        local floorAttack = groundedTarget(target.actor)
        return utility.move(actor, "walk", {
            action = "attack_melee", weapon = weapon.item, target = target.actor,
            floorAttack = floorAttack, groundedAttack = floorAttack,
            lastStand = true,
        })
    end
end

function Retreat.lastStandShove(actor, player, snapshot, target, distance, utility)
    if distance <= (utility.config("combatShoveDistance"))
        and not groundedTarget(target.actor)
        and not lineBlockedByFriendly(actor, target.actor, player, snapshot, "melee", false, true) then
        return utility.move(actor, "walk", {
            action = "shove", target = target.actor, lastStand = true,
        })
    end
end

-- A pending path is not proof of escape. Defend a pinned actor against the
-- nearest usable contact, even when target selection is holding another zombie.
local function executeLastStand(actor, player, snapshot, target, weapon)
    local utility = U()
    local minimum, maximum
    if weapon and weapon.equipped and not weapon.ranged
        and (tonumber(weapon.condition) or 0) > 0 then
        minimum, maximum = Combat.meleeRange(actor, weapon.item)
    end
    local reach = math.max(maximum or 0, utility.config("combatShoveDistance"))
    local defender, distance = Retreat.chooseDefense(actor, player, snapshot, target, reach, utility)
    if not defender then return false end
    if Retreat.lastStandMelee(actor, defender, weapon, distance, minimum, maximum, utility) then
        return true, "last_stand_melee", defender
    end
    if Retreat.lastStandShove(actor, player, snapshot, defender, distance, utility) then
        return true, "last_stand_shove", defender
    end
    return false
end
Combat._executeLastStandForTests = executeLastStand

-- A zombie biting a friend stays on that friend: targeting moves it to another
-- companion only when that one is 0.75 m closer than its current victim. So a
-- free fellow can walk up to it and strike without drawing it. Returns the
-- friend it is biting and its distances, or nil when it is not that busy.
function Combat.busyWithFriend(actor, zombie, player, facts)
    local utility = U()
    facts = facts or (SC.ZombieFacts and SC.ZombieFacts.get(zombie)) or nil
    if type(facts) ~= "table" or facts.zombie ~= true or facts.gone == true
        or facts.posture ~= "standing" then return nil end
    local victim = facts.target
    if victim == nil or victim == actor or utility.isDead(victim) then return nil end
    if victim ~= player and not (SC.Registry and SC.Registry.idOf(victim) ~= nil) then return nil end
    if not utility.sameFloor(zombie, victim) then return nil end
    local onVictim = utility.distance(zombie, victim)
    if onVictim > (utility.config("zombieGrabReach")) then return nil end
    local toActor = utility.distance(actor, zombie)
    if toActor < onVictim - (utility.config("zombieTargetSwitchAdvantage"))
        + (utility.config("combatRescueSwitchMargin")) then return nil end
    return victim, onVictim, toActor
end

Combat.rescueStrikePoint, Combat.friendRescue = (function()
    local function avoidsOtherBusyZombies(utility, zombie, busy, px, py, clear)
        for _, other in ipairs(busy) do
            if clear and other.actor ~= zombie then
                local ox, oy = utility.position(other.actor)
                local keep = other.onVictim - (utility.config("zombieTargetSwitchAdvantage"))
                    + (utility.config("combatRescueSwitchMargin"))
                if ox and (px - ox) ^ 2 + (py - oy) ^ 2 < keep * keep then clear = false end
            end
        end
        return clear
    end

    local function avoidsFreeZombies(utility, free, px, py, clear)
        local freeClear = utility.config("combatRescueFreeClearance")
        local looseClear = utility.config("combatRescueLooseClearance")
        for _, other in ipairs(free) do
            local ox, oy = utility.position(other.actor)
            local keep = other.prone and looseClear or freeClear
            if clear and ox and (px - ox) ^ 2 + (py - oy) ^ 2 < keep * keep then clear = false end
        end
        return clear
    end

    -- Start on the helper's side of the target and try the remaining angles
    -- in order. Near the edge of reach, distance keeps the victim out of the swing.
    local function rescueStrikePoint(actor, zombie, victim, maximum, minimum, busy, free)
        local utility = U()
        local ax, ay, az = utility.position(actor)
        local zx, zy = utility.position(zombie)
        local vx, vy = utility.position(victim)
        if ax == nil or zx == nil or vx == nil then return nil, nil, "no_position" end
        local reach = maximum - (utility.config("combatMeleeOuterTolerance"))
        local radius = math.max(minimum + 0.1, reach - 0.12)
        local clearance = reach + (utility.config("combatRescueVictimClearance"))
        local base = math.atan2(ay - zy, ax - zx)
        local why = "victim_in_reach"
        for _, step in ipairs({ 0, 1, -1, 2, -2, 3, -3, 4 }) do
            local angle = base + step * math.pi / 4
            local px, py = zx + math.cos(angle) * radius, zy + math.sin(angle) * radius
            local victimClear = (px - vx) ^ 2 + (py - vy) ^ 2 >= clearance * clearance
            local busyClear = avoidsOtherBusyZombies(utility, zombie, busy, px, py, victimClear)
            if victimClear and not busyClear and why == "victim_in_reach" then why = "other_busy_zombie" end
            local clear = avoidsFreeZombies(utility, free, px, py, busyClear)
            if busyClear and not clear then why = "free_zombie_near_point" end
            if clear and (step == 0 and (ax - px) ^ 2 + (ay - py) ^ 2 < 0.04
                or not SC.Navigation or type(SC.Navigation.openSegment) ~= "function"
                or SC.Navigation.openSegment(actor, px, py, az)) then
                return px, py
            end
            if clear then why = "blocked_path" end
        end
        return nil, nil, why
    end

    local function collectRescueContacts(utility, actor, player, threats, busy, free)
        local selfRadius = utility.config("combatRescueSelfClearance")
        local freeClear = utility.config("combatRescueFreeClearance")
        local looseRadius = utility.config("combatRescueLooseClearance")
        local advantage = utility.config("zombieTargetSwitchAdvantage")
        local radius = utility.config("combatRescueHelpRadius")
        for index, threat in ipairs(threats) do
            if index > 32 then break end
            local zombie = type(threat) == "table" and threat.actor or nil
            if zombie and not utility.isGoneTarget(zombie) and utility.sameFloor(actor, zombie)
                and not (SC.TargetRules and SC.TargetRules.enabled and SC.ZombieFacts.ignored(zombie)) then
                local facts = SC.ZombieFacts and SC.ZombieFacts.get(zombie) or nil
                local distance = utility.distance(actor, zombie)
                if type(facts) == "table" and facts.target == actor and distance <= selfRadius then
                    return "targeted"
                end
                local victim, onVictim = Combat.busyWithFriend(actor, zombie, player, facts)
                if victim then
                    if distance <= radius and threat.obstructed ~= true then
                        busy[#busy + 1] = { actor = zombie, victim = victim,
                            onVictim = onVictim, distance = distance }
                    end
                elseif not groundedTarget(zombie) then
                    if distance <= freeClear then return "free_zombie_close" end
                    local own = type(facts) == "table" and facts.target or nil
                    local prone = own == nil or utility.isDead(own)
                        or utility.distance(zombie, own) > distance + advantage
                    if prone and distance <= looseRadius then return "loose_zombie_near" end
                    free[#free + 1] = { actor = zombie, prone = prone }
                end
            end
        end
    end

    local function countOtherRescuers(utility, held, actor, now, hold)
        local helpers = 0
        if type(held) == "table" then
            for helper, at in pairs(held) do
                if helper ~= actor and now - (tonumber(at) or 0) <= hold
                    and not utility.isDead(helper) then helpers = helpers + 1 end
            end
        end
        return helpers
    end

    local function chooseRescue(utility, actor, busy, free, minimum, maximum, now)
        local pointWhy
        local claims = Combat._rescueClaims
        local hold = utility.config("combatRescueClaimMs")
        local cap = utility.config("combatRescueHelpersPerZombie")
        for _, candidate in ipairs(busy) do
            if countOtherRescuers(utility, claims[candidate.actor], actor, now, hold) < cap then
                local clear = maximum - (utility.config("combatMeleeOuterTolerance"))
                    + (utility.config("combatRescueVictimClearance"))
                local inReach = candidate.distance >= minimum and candidate.distance <= maximum
                    and utility.distance(actor, candidate.victim) >= clear
                local px, py, why
                if not inReach then
                    px, py, why = Combat.rescueStrikePoint(actor, candidate.actor,
                        candidate.victim, maximum, minimum, busy, free)
                    pointWhy = pointWhy or why
                end
                if inReach or px then
                    return { zombie = candidate.actor, victim = candidate.victim,
                        distance = candidate.distance, inReach = inReach,
                        x = px, y = py, maximum = maximum }
                end
            end
        end
        return nil, "no_strike_point:" .. tostring(pointWhy or "claimed")
    end

    local function rescueWeaponReady(snapshot, weapon)
        return not (type(snapshot) ~= "table" or type(snapshot.threats) ~= "table"
            or not weapon or weapon.ranged or weapon.equipped == false
            or (tonumber(weapon.condition) or 0) <= 0
            or (tonumber(weapon.conditionRatio) or 1) < 0.2)
    end

    local function friendRescue(actor, player, snapshot, weapon, readiness, now)
        local utility = U()
        if not rescueWeaponReady(snapshot, weapon) then return nil, "no_melee" end
        readiness = type(readiness) == "table" and readiness or {}
        if (tonumber(readiness.health) or 0) < (utility.config("combatRescueMinHealth"))
            or readiness.staminaCritical == true then return nil, "unfit" end
        local minimum, maximum = Combat.meleeRange(actor, weapon.item)
        if not minimum or not maximum then return nil, "no_reach" end
        local busy, free = {}, {}
        local refusal = collectRescueContacts(utility, actor, player, snapshot.threats, busy, free)
        if refusal then return nil, refusal end
        if #busy == 0 then return nil, "no_busy_zombie" end
        table.sort(busy, function(a, b) return a.distance < b.distance end)
        return chooseRescue(utility, actor, busy, free, minimum, maximum, now)
    end

    return rescueStrikePoint, friendRescue
end)()

Combat._rescueClaims = Combat._rescueClaims or setmetatable({}, { __mode = "k" })

function Combat.executeFriendRescue(actor, player, snapshot, weapon, rescue, commands, now)
    local utility = U()
    local held = Combat._rescueClaims[rescue.zombie]
    if type(held) ~= "table" then
        held = setmetatable({}, { __mode = "k" })
        Combat._rescueClaims[rescue.zombie] = held
    end
    held[actor] = now
    if attackInProgress(actor) then return true, "friend_rescue_swing" end
    if rescue.inReach then
        if Combat.friendlyFireBlocked(actor, rescue.zombie, {
            player = player, snapshot = snapshot, kind = "melee",
            beyondReach = rescue.maximum - (utility.config("combatMeleeOuterTolerance"))
                + (utility.config("combatRescueVictimClearance")),
        }) then return false, "friend_rescue_lane" end
        if not nativeCombatReadiness(actor, "attack_melee") then return true, "friend_rescue_recovering" end
        local accepted, refusal = utility.move(actor, "walk", {
            action = "attack_melee", weapon = weapon.item, target = rescue.zombie,
            friendRescue = true,
            combatDoctrine = commands and commands.combatDoctrine,
        })
        if accepted ~= true and refusal == "native_body_turning" then
            return true, "friend_rescue_turning"
        end
        return accepted == true, accepted and "friend_rescue_strike" or "friend_rescue_refused"
    end
    local ax, ay = utility.position(actor)
    local dx, dy = rescue.x - ax, rescue.y - ay
    local accepted = utility.move(actor,
        math.sqrt(dx * dx + dy * dy) > (utility.config("combatBreachRunDistance"))
            and "jog" or "walk", {
        action = "combat_approach", dx = dx, dy = dy, target = rescue.zombie,
        allowMovingTurn = true, friendRescue = true,
    })
    return accepted == true, accepted and "friend_rescue_approach" or "friend_rescue_refused"
end

-- Backpedal for a short pulse while the zombie approaches the outer swing
-- edge. A full-speed retreat here can keep the target out of reach forever;
-- an intermittent quarter-speed step preserves the player's facing and gives
-- the zombie time to close. Navigation proves the backward segment first.
local function closingBackpedal(actor, snapshot, target, weapon, state, now)
    if not target or not target.actor or not weapon
        or now - (state.lastClosingBackpedalAt or -100000) < 900
        or pressureBehindSwing(actor, snapshot, target)
        or not SC.Navigation or type(SC.Navigation.combatVector) ~= "function" then
        return false
    end
    local _, maximum = Combat.meleeRange(actor, weapon.item)
    local distance = math.sqrt(U().distanceSq(actor, target.actor))
    if not maximum or distance > maximum
        + math.min(0.85, math.max(0.35, maximum * 0.7)) then return false end
    local dx, dy, steered = SC.Navigation.combatVector(
        actor, target.actor, "backstep", snapshot)
    if dx == nil or dy == nil then return false end
    local guarded = spacingFacesTarget(state, target.actor, now)
    local moved = U().move(actor, "walk", {
        action = "backstep", target = target.actor, awayFrom = target.actor,
        dx = dx, dy = dy, keepFacing = guarded, weaponReady = guarded,
        allowMovingTurn = not guarded,
        movementDistanceScale = 0.25, microSteered = steered == true,
    })
    if moved then state.lastClosingBackpedalAt = now end
    return moved == true
end

local execute = (function()
    local Execute = {}
    local types = SC.CombatActionTypes

    local function strikePreflight(actor, player, snapshot, targetActor, state,
            lane, floorAttack, shove)
        local utility = U()
        if targetActor == nil or utility.isGoneTarget(targetActor) then
            if targetActor ~= nil and not utility.isDead(targetActor) then
                utility.diagnostic("combat", actor, "action=gone_target_dropped")
            end
            utility.stop(actor)
            utility.call(actor, "setCompanionAimTarget", nil)
            state.attackAnchor = nil
            state.stompAnchor = nil
            state.shoveFollowUp = nil
            return false, "combat_target_dead"
        end
        if lineBlockedByFriendly(actor, targetActor, player, snapshot, lane, floorAttack, shove) then
            utility.stop(actor)
            return false, "friendly_in_attack_lane"
        end
    end

    local function floorClearance(actor, targetActor, snapshot)
        if SC.CombatSquad and type(SC.CombatSquad.safeFinisher) == "function" then
            if SC.CombatSquad.safeFinisher(actor, targetActor, snapshot) then return true end
            U().stop(actor)
            return false
        end
    end

    local function validFloorTarget(targetActor, snapshot, postureChecked)
        local utility = U()
        return groundedTarget(targetActor) and not utility.isDead(targetActor)
            and (postureChecked or (tonumber(snapshot.closeImmediateCount)
                or tonumber(snapshot.immediateCount) or 0)
                <= (utility.config("combatStompMaxImmediate")))
    end

    local function drawWeapon(actor, snapshot, target, weapon, action)
        if not weapon or weapon.equipped or action.drawSpacing == true then return nil end
        local ready, reason = Combat.startWeaponEquip(actor, weapon.item, {
            nextAction = action.kind, threat = target, snapshot = snapshot,
        })
        if not ready then return false, reason or "equip_rejected" end
        return true, "equip"
    end

    local function clearForwardRetreat(state)
        state.forwardRetreatTarget, state.forwardRetreatUntil = nil, nil
    end

    local function anchorAttack(utility, state, targetActor)
        clearForwardRetreat(state)
        local tx, ty = utility.position(targetActor)
        state.attackAnchor = {
            target = targetActor, x = tx, y = ty,
            expires = utility.nowMs() + (utility.config("combatMeleeAnchorMs")),
        }
    end

    local function withdraw(actor, player, snapshot, target, state, commands, critical)
        local accepted, reason = executeRetreat(actor, player, snapshot, target,
            critical, state, commands)
        noteForwardRetreat(state, target, U().nowMs(), accepted, reason)
        return accepted, reason
    end

    function Execute.retreat(actor, player, snapshot, target, _weapon, _action, commands, state)
        return withdraw(actor, player, snapshot, target, state, commands, false)
    end

    function Execute.escape(actor, player, snapshot, target, _weapon, _action, commands, state)
        return withdraw(actor, player, snapshot, target, state, commands, true)
    end

    function Execute.unjam(actor, _player, _snapshot, target, weapon)
        local accepted, nativeReason = U().move(actor, "walk", {
            action = "unjam", weapon = weapon.item, target = target and target.actor,
        })
        return accepted, nativeReason
    end

    function Execute.reload(actor, _player, _snapshot, target, weapon)
        local accepted, nativeReason = U().move(actor, "walk", {
            action = "reload", weapon = weapon.item, target = target and target.actor,
        })
        return accepted, nativeReason
    end

    -- Strike executors bind their lane at load time. Their geometry and native
    -- result handling live here, while liveness and veto cleanup are shared.
    function Execute.shoot(row)
        local lane = row.lane
        return function(actor, player, snapshot, target, weapon, action, commands, state)
            local utility = U()
            local targetActor = target and target.actor
            local ready, why = strikePreflight(actor, player, snapshot, targetActor,
                state, lane, action.floorAttack == true, false)
            if ready ~= nil then return ready, why, true end
            local drawn, drawReason = drawWeapon(actor, snapshot, target, weapon, action)
            if drawn ~= nil then return drawn, drawReason, true end
            if not utility.sameFloor(actor, targetActor) then return false, "different_floor", true end
            local accepted, nativeReason = utility.move(actor, "walk", {
                action = "attack_firearm", weapon = weapon.item, target = targetActor,
                friendlyFireChecked = true, lineOfSightChecked = true,
                combatDoctrine = commands and commands.combatDoctrine,
            })
            if accepted then clearForwardRetreat(state) end
            return accepted, nativeReason
        end
    end

    function Execute.melee(row)
        local lane = row.lane
        return function(actor, player, snapshot, target, weapon, action, commands, state)
            local utility = U()
            local targetActor = target and target.actor
            local floorAttack = action.floorAttack == true
            local ready, why = strikePreflight(actor, player, snapshot, targetActor,
                state, lane, floorAttack, false)
            if ready ~= nil then return ready, why, true end
            local postureChecked = floorAttack
                and (action.person or floorClearance(actor, targetActor, snapshot))
            if floorAttack and postureChecked == false then return false, "finisher_unsafe", true end
            local drawn, drawReason = drawWeapon(actor, snapshot, target, weapon, action)
            if drawn ~= nil then return drawn, drawReason, true end
            if not utility.sameFloor(actor, targetActor) then return false, "different_floor", true end
            if floorAttack and not validFloorTarget(targetActor, snapshot, postureChecked) then
                return false, "ground_melee_target_invalid", true
            end
            local accepted, nativeReason = utility.move(actor, "walk", {
                action = "attack_melee", weapon = weapon.item, target = targetActor,
                floorAttack = floorAttack, groundedAttack = floorAttack,
                anticipatorySwing = action.anticipatorySwing == true,
                anticipatoryLead = action.anticipatoryLead,
                closingSpeed = action.closingSpeed,
                combatDoctrine = commands and commands.combatDoctrine,
            })
            if accepted then
                anchorAttack(utility, state, targetActor)
                if floorAttack then clearFinisherRoll(state, targetActor) end
            end
            return accepted, nativeReason, false,
                action.anticipatorySwing == true and "anticipatory_melee" or nil
        end
    end

    function Execute.shove(row)
        local lane = row.lane
        return function(actor, player, snapshot, target, _weapon, action, _commands, state)
            local utility = U()
            local targetActor = target and target.actor
            local ready, why = strikePreflight(actor, player, snapshot, targetActor,
                state, lane, action.floorAttack == true, true)
            if ready ~= nil then return ready, why, true end
            if not utility.sameFloor(actor, targetActor) then return false, "different_floor", true end
            local accepted, nativeReason = utility.move(actor, "walk", {
                action = "shove", target = targetActor,
            })
            if accepted then anchorAttack(utility, state, targetActor) end
            return accepted, nativeReason
        end
    end

    function Execute.stomp(row)
        local lane = row.lane
        return function(actor, player, snapshot, target, _weapon, action, _commands, state)
            local utility = U()
            local targetActor = target and target.actor
            local ready, why = strikePreflight(actor, player, snapshot, targetActor,
                state, lane, true, false)
            if ready ~= nil then return ready, why, true end
            local postureChecked = action.person or floorClearance(actor, targetActor, snapshot)
            if postureChecked == false then return false, "finisher_unsafe", true end
            if not utility.sameFloor(actor, targetActor) then return false, "different_floor", true end
            if not validFloorTarget(targetActor, snapshot, postureChecked) then
                state.stompAnchor = nil
                return false, "stomp_anchor_invalid", true
            end
            -- Build 42 owns floor-hit geometry and head/body selection.
            local accepted, nativeReason = utility.move(actor, "walk", {
                action = "stomp", target = targetActor, floorAttack = true,
            })
            if accepted then
                clearForwardRetreat(state)
                state.stompAnchor = state.stompAnchor or {
                    target = targetActor,
                    expires = utility.nowMs() + (utility.config("combatStompAnchorMs")),
                }
                clearFinisherRoll(state, targetActor)
            end
            return accepted, nativeReason
        end
    end

    local function routeApproach(actor, snapshot, targetActor, crossing, routeSquare, vectorReason)
        local routed, routeReason = SC.Navigation.request(actor, crossing, "walk", {
            action = "combat_approach", target = targetActor,
            facingTarget = targetActor, snapshot = snapshot, urgent = true,
            arrivalDistance = routeSquare and 0.2 or nil,
        })
        if routed then return true, "approach_routed:" .. tostring(vectorReason), true end
        return false, "approach_blocked:" .. tostring(routeReason or vectorReason), true
    end

    local function approachAim(actor, player, snapshot, target, desired, now, state)
        local aimX, aimY, swingRing = Combat.approachSwingSpot(actor, player,
            snapshot, target.actor, desired, now, state)
        if aimX ~= nil then return aimX, aimY, swingRing end
        local yield
        aimX, aimY, yield = Combat.engagementPlan(actor, target.actor, desired, now, snapshot)
        return aimX, aimY, swingRing, yield
    end

    function Execute.approach(actor, player, snapshot, target, weapon, action, _commands, state)
        local utility = U()
        local targetActor = target and target.actor
        if not utility.sameFloor(actor, targetActor) then return false, "different_floor", true end
        if action.requiresRoute == true then
            local crossing = action.routeSquare or utility.squareOf(targetActor)
            if crossing and SC.Navigation and type(SC.Navigation.request) == "function" then
                return routeApproach(actor, snapshot, targetActor, crossing, action.routeSquare, action.vectorReason)
            end
            return false, "approach_route_unavailable", true
        end
        local ax, ay = utility.position(actor)
        local tx, ty = utility.position(targetActor)
        if ax == nil or tx == nil then return false, "approach_position_unavailable", true end
        local moveX, moveY, steered = action.moveX, action.moveY, action.microSteered
        -- The engagement plan owns a flank even when scoring already found a vector.
        local spacing = weapon and Combat.meleeSpacing(actor, weapon.item, target) or nil
        local desired = spacing and spacing.desired or nil
        local aimX, aimY, swingRing, yield = approachAim(actor, player,
            snapshot, target, desired, utility.nowMs(), state)
        if target.rescue ~= true and yield then
            utility.diagnostic("combat-flank", actor, "action=yield reason=single_lane")
            return false, "approach_yielded:single_lane", true
        end
        if aimX ~= nil then
            moveX, moveY, steered = aimX - ax, aimY - ay, true
            utility.diagnostic("combat-flank", actor,
                "action=approach side=far spacing=" .. string.format("%.2f", desired or 0))
        end
        if moveX == nil and SC.Navigation and type(SC.Navigation.combatVector) == "function" then
            local vectorReason, routeSquare
            moveX, moveY, steered, vectorReason, routeSquare = SC.Navigation.combatVector(
                actor, targetActor, "approach", snapshot)
            -- The router owns fence and window traversal.
            if moveX == nil and type(vectorReason) == "string"
                and string.sub(vectorReason, 1, 8) == "barrier:" then
                local crossing = routeSquare or utility.squareOf(targetActor)
                if crossing ~= nil and SC.Navigation and type(SC.Navigation.request) == "function" then
                    return routeApproach(actor, snapshot, targetActor, crossing, routeSquare, vectorReason)
                end
            end
            if moveX == nil then return false, "approach_blocked:" .. tostring(vectorReason), true end
        elseif moveX == nil then
            moveX, moveY = tx - ax, ty - ay
        end
        -- Rush a breach or rescue before lowering to the guarded approach.
        local rushing = (target.breaching == true or target.rescue == true)
            and math.sqrt(target.distanceSq or utility.distanceSq(actor, targetActor))
                > (utility.config("combatBreachRunDistance"))
        local guarded = not rushing and spacingFacesTarget(state, targetActor, utility.nowMs())
        local accepted, nativeReason = utility.move(actor, rushing and "jog" or "walk", {
            action = "combat_approach",
            dx = moveX, dy = moveY, target = targetActor,
            facingTarget = guarded and targetActor or nil,
            keepFacing = guarded, weaponReady = guarded, tacticalStrafe = guarded,
            allowMovingTurn = not guarded,
            microSteered = steered == true,
            combatMinimumDistance = swingRing and math.max(0.65, swingRing - 0.25)
                or action.minimumDistance
                or (weapon and Combat.meleeSpacing(actor, weapon.item, target) or {}).desired,
        })
        return accepted, nativeReason
    end

    function Execute.backstep(actor, _player, snapshot, target, _weapon, action, _commands, state)
        local utility = U()
        local targetActor = target and target.actor
        -- Keep native firearm steadiness while backing away.
        local guarded = not action.kiteRun and (action.rangedReposition and not action.rangedService
            or not action.rangedReposition and spacingFacesTarget(state, targetActor, utility.nowMs()))
        local moveX, moveY, steered = action.moveX, action.moveY, action.microSteered
        if moveX == nil and SC.Navigation and type(SC.Navigation.combatVector) == "function" then
            local vectorReason
            moveX, moveY, steered, vectorReason = SC.Navigation.combatVector(actor, targetActor, "backstep", snapshot)
            if moveX == nil then return false, "backstep_blocked:" .. tostring(vectorReason), true end
        end
        local accepted, nativeReason = utility.move(actor, (action.kiteRun or action.rangedService) and "jog" or "walk", {
            action = "backstep", target = targetActor, awayFrom = action.spacingThreat or targetActor,
            dx = moveX, dy = moveY, keepFacing = guarded, weaponReady = guarded,
            allowMovingTurn = not guarded, microSteered = steered == true,
        })
        return accepted, nativeReason
    end

    function Execute.kite(actor, _player, snapshot, target, _weapon, action, _commands, state)
        local utility = U()
        local targetActor = target and target.actor
        local guarded = spacingFacesTarget(state, targetActor, utility.nowMs())
        local moveX, moveY, steered = action.moveX, action.moveY, action.microSteered
        if moveX == nil and SC.Navigation and type(SC.Navigation.combatVector) == "function" then
            local vectorReason
            moveX, moveY, steered, vectorReason = SC.Navigation.combatVector(actor, targetActor, "kite", snapshot)
            if moveX == nil then return false, "kite_blocked:" .. tostring(vectorReason), true end
        end
        local accepted, nativeReason = utility.move(actor, "walk", {
            action = "lateral_kite", target = targetActor, awayFrom = targetActor,
            lateral = true, dx = moveX, dy = moveY, keepFacing = guarded, weaponReady = guarded,
            allowMovingTurn = not guarded, microSteered = steered == true,
        })
        return accepted, nativeReason
    end

    function Execute.hold_range(actor, _player, snapshot, target, weapon, action, _commands, state)
        local utility = U()
        local targetActor = target and target.actor
        local accepted, nativeReason
        if not action.guardHold and action.closingWait == true and closingBackpedal(actor,
            snapshot, target, weapon, state, utility.nowMs()) then
            accepted, nativeReason = true, "anticipatory_backpedal"
        else
            accepted, nativeReason = utility.move(actor, "walk", {
                action = "ready_weapon", target = targetActor,
                facingTarget = targetActor, keepFacing = true,
                weaponReady = true, combatSpacingHold = true,
            })
        end
        if accepted and action.recoveryReason then return true, "combat_recovery_wait", true end
        return accepted, nativeReason, false,
            nativeReason == "anticipatory_backpedal" and nativeReason
            or action.closingWait == true and "anticipatory_wait" or nil
    end

    local function guardFootwork(actor, snapshot, target, action, row, guard)
        if guard.post and guard.post.kind == "door" then
            local stepped, reason = SC.GuardPost.realign(actor, guard, snapshot, target)
            if stepped ~= nil then return true, stepped, reason end
        end
        -- An auto seat has no hold radius until the companion reaches it.
        local seatPending = guard.auto and not SC.GuardPost.atPosition(actor, guard)
        if not seatPending and guard.post and guard.post.kind == "stairs" then
            local stepped, reason = SC.GuardPost.combatStep(actor, guard, snapshot, target, action, row.guardMove)
            if stepped ~= nil then return true, stepped, reason end
        end
        return false, nil, nil, not seatPending
    end

    local function nativeRejection(actor, action, nativeReason)
        if nativeReason == "native_melee_recovery" or nativeReason == "native_recoil_recovery"
            or nativeReason == "native_attack_active" then
            if not holdCombatPosition(actor) then return false, "native_combat_stop_failed" end
            return true, "combat_recovery_wait"
        end
        -- Keep aim while the engine turns the body, then retry the swing.
        if nativeReason == "native_body_turning" then
            if not holdCombatPosition(actor) then return false, "native_combat_stop_failed" end
            return true, "combat_turn_wait"
        end
        local prefix = action.kind .. "_rejected"
        return false, nativeReason and (prefix .. ":" .. tostring(nativeReason)) or prefix
    end

    local function executeAction(actor, player, snapshot, target, weapon, action, commands, state)
        state = state or stateFor(actor)
        local row = types.byId(action.kind)
        if row == nil then return false, "unknown_action" end
        if row.withdraw then return row.execute(actor, player, snapshot, target, weapon, action, commands, state) end
        if row.footwork and state.guardPost and not state.guardPost.withdrawn and not action.stairStepBack
            and not action.person then
            if not SC.GuardPost.atPosition(actor, state.guardPost)
                and (target and target.distanceSq or math.huge) > 2.5^2 then
                return SC.GuardPost.move(actor, state.guardPost, snapshot)
            end
            local handled, accepted, reason, hold = guardFootwork(actor, snapshot, target, action, row, state.guardPost)
            if handled then return accepted, reason end
            if hold then
                row = row.guardFallback
                action = { kind = row.id, score = action.score, guardHold = true }
            end
        end
        -- Strikes check the target and lane before drawing. Other actions can draw here.
        if row.drawFirst and not row.strike then
            local drawn, drawReason = drawWeapon(actor, snapshot, target, weapon, action)
            if drawn ~= nil then return drawn, drawReason end
        end
        -- A final result carries a preflight or routing reason unchanged.
        local accepted, nativeReason, final, alternate = row.execute(
            actor, player, snapshot, target, weapon, action, commands, state)
        if final then return accepted, nativeReason end
        if not accepted then return nativeRejection(actor, action, nativeReason) end
        return true, action.kiteRun == true and "kite_run" or alternate or row.acceptedReason
    end

    for _, row in types.entries() do
        if row.strike then
            local name = row.executeHook
            Execute[name] = Execute[name](row)
        end
    end
    types.bindExecutors(Execute)
    return executeAction
end)()

Combat._executeForTests = execute

local function vehicleCombat(actor, player, snapshot, target, weapon, inventory, commands)
    local utility = U()
    if not target or not target.actor or utility.isGoneTarget(target.actor) then
        utility.stop(actor)
        return false, "vehicle_target_dead"
    end
    local doctrine = commands.combatDoctrine or "close_defense"
    if doctrine ~= "ranged_support" and doctrine ~= "weapons_free" then
        utility.stop(actor)
        return true, "vehicle_holding_fire"
    end
    if not weapon or weapon.ranged ~= true then
        utility.stop(actor)
        return true, "vehicle_no_firearm"
    end
    if not weapon.equipped then
        local accepted, reason = Combat.startWeaponEquip(actor, weapon.item, {
            nextAction = "shoot", threat = target, snapshot = snapshot,
        })
        return accepted == true, accepted and "equip" or reason or "equip_rejected"
    end
    if weapon.jammed or weapon.needsRack then
        local accepted = utility.move(actor, "walk", {
            action = "unjam", weapon = weapon.item, target = target.actor,
        })
        return accepted == true, accepted and "unjam" or "unjam_rejected"
    end
    if weapon.ammo <= 0 then
        if not hasReloadAmmo(inventory, weapon) then
            utility.stop(actor)
            return true, "vehicle_out_of_ammo"
        end
        local accepted = utility.move(actor, "walk", {
            action = "reload", weapon = weapon.item, target = target.actor,
        })
        return accepted == true, accepted and "reload" or "reload_rejected"
    end
    local distance = math.sqrt(target.distanceSq or utility.distanceSq(actor, target.actor))
    if distance > math.max(1, tonumber(weapon.range) or 1)
        or target.visible ~= true or target.obstructed == true then
        utility.stop(actor)
        return true, "vehicle_target_out_of_arc"
    end
    if lineBlockedByFriendly(actor, target.actor, player, snapshot) then
        utility.stop(actor)
        return true, "vehicle_friendly_in_fire_lane"
    end
    if not SC.Vehicle or type(SC.Vehicle.claimPassengerShot) ~= "function" then
        return false, "vehicle_fire_adapter_unavailable"
    end
    local claimed, claimReason = SC.Vehicle.claimPassengerShot(actor, target.actor, doctrine)
    if not claimed then
        utility.stop(actor)
        return true, claimReason
    end
    claimTarget(target.actor, actor, utility.nowMs())
    local accepted = utility.move(actor, "walk", {
        action = "attack_firearm",
        weapon = weapon.item,
        target = target.actor,
        friendlyFireChecked = true,
        lineOfSightChecked = true,
        vehicleFireChecked = true,
        combatDoctrine = doctrine,
    })
    return accepted == true, accepted and "vehicle_shoot" or "vehicle_shoot_rejected"
end

-- A resting or downed contact can draw repeated shoves from a returning
-- scout. Let the scout leave it behind if the first walking step is clear.
function Combat.canContinueScoutReturn(actor, waypoint, snapshot, scored)
    if snapshot.encircled == true or snapshot.humanThreat ~= nil
        or (snapshot.player and (snapshot.player.immediateThreats or 0) > 0)
        or (snapshot.immediateCount or 0) > 1 then return false end
    local utility = U()
    local reach = utility.config("combatStompPursuitDistance")
    local contact
    for _, target in ipairs(scored) do
        if target.rescue or target.playerDesignation then return false end
        if target.distanceSq <= reach * reach then
            if contact or target.breaching or target.attacking then return false end
            contact = target.actor
        end
    end
    if contact == nil then return false end
    local facts = SC.ZombieFacts and SC.ZombieFacts.get(contact)
    if not facts or (facts.posture ~= "downed" and facts.posture ~= "sitting") or facts.attacking
        or facts.gettingUp or facts.climbing then return false end
    for _, threat in ipairs(snapshot.threats) do
        if threat.actor ~= contact and not utility.isGoneTarget(threat.actor)
            and utility.distanceSq(actor, threat.actor) <= reach * reach then return false end
    end
    local immediate = snapshot.immediateAttackers and snapshot.immediateAttackers[1]
    if immediate and immediate.actor ~= contact then return false end

    local x, y, z = utility.position(actor)
    if x == nil or math.floor(z) ~= waypoint.z or facts.x == nil or facts.y == nil
        or not utility.loadedSquare(waypoint) then return false end
    local dx, dy = waypoint.x + 0.5 - x, waypoint.y + 0.5 - y
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 0.65 or (x - facts.x) * dx + (y - facts.y) * dy < 0 then return false end
    local nextX, nextY = x + dx * 0.65 / length, y + dy * 0.65 / length
    local clear, checked = utility.call(actor, "isCompanionMovementClear", nextX, nextY, z)
    return checked and clear == true
end

local UpdateStages = {}

function UpdateStages.prepare(ctx)
    local actor, player, state, utility = ctx.actor, ctx.player, ctx.state, ctx.utility
    -- Consume the previous native collision before scoring. This both commits a
    -- pending stomp fallback and tells spacing recovery whether melee/shove
    -- actually affected the target.
    consumeCombatEvents(actor, state)
    local rootRuntime = utility.actorState(actor, ctx.runtime)
    local snapshot = rootRuntime.senses and rootRuntime.senses.current or rootRuntime.snapshot
    if type(snapshot) ~= "table" then snapshot = {} end
    snapshot.threats = snapshot.threats or {}
    snapshot.allies = snapshot.allies or {}
    snapshot.escapeSquares = snapshot.escapeSquares or {}
    local commands = commandState(actor)
    local now = utility.nowMs()
    state.cohortKey = combatCohortKey(actor, player)
    resolvePushInjuryOrExpiry(actor, state, commands, now, false)
    confirmRecentKill(actor, state, commands, now, snapshot)
    resolvePushInjuryOrExpiry(actor, state, commands, now, true)
    -- Acquire the swing lease before target selection/no-threat cleanup. Killing
    -- the target at impact does not end its recovery animation, and selecting a
    -- different zombie must not redirect the current swing or revive old input.
    local swingHeld, swingReason = Combat.holdNativeAttack(actor, rootRuntime)
    if swingHeld ~= nil then return swingHeld, swingReason end
    if Combat.hasWeaponEquip(actor) then
        local drawing, why = Combat.updateWeaponEquip(actor, rootRuntime)
        if drawing then return true, why end
    end
    local readCombat, discardCombatReads
    if SC.Topology and type(SC.Topology.newReadScope) == "function" and SC.Call then
        readCombat, discardCombatReads = SC.Topology.newReadScope()
    else
        readCombat = function(callback, ...) return callback(...) end
        discardCombatReads = function() end
    end
    ctx.rootRuntime, ctx.snapshot, ctx.commands, ctx.now = rootRuntime, snapshot, commands, now
    ctx.readCombat, ctx.discardCombatReads = readCombat, discardCombatReads
end

function UpdateStages.scoreTargets(ctx)
    local actor, player, state = ctx.actor, ctx.player, ctx.state
    local rootRuntime, snapshot, now = ctx.rootRuntime, ctx.snapshot, ctx.now
    local commands, readCombat = ctx.commands, ctx.readCombat
    state.squadPlan = SC.CombatSquad and readCombat(SC.CombatSquad.forActor,
        actor, player, snapshot, state.cohortKey, now) or nil
    snapshot.squadPlan = state.squadPlan
    state.guardPost = SC.GuardPost and SC.GuardPost.forActor(actor, rootRuntime, commands, now)
    -- A follower with a seat on the squad's safe ground holds it like a post.
    -- Forced off it once, it fights on without it for the rest of that fight.
    if not state.guardPost and SC.GuardPost and SC.GuardPost.autoForActor then
        local ground = SC.GuardPost.autoForActor(actor, state.squadPlan, commands)
        if ground and state.safeGroundAbandoned ~= ground.serial then state.guardPost = ground end
    end
    if state.guardPost and not state.guardPost.auto then SC.GuardPost.observe(actor, rootRuntime, state.squadPlan, now) end
    if state.guardPost then snapshot = SC.GuardPost.combatView(actor, player, state.guardPost, snapshot) end
    local performance = SC.Performance
    local phaseStarted = performance and performance.preciseNowMs()
    local scored = readCombat(Combat.scoreTargets, actor, player, snapshot, state.target)
    if phaseStarted then performance.record("combat.score-targets", nil,
        performance.preciseNowMs() - phaseStarted) end
    addNearbyGrounded(actor, player, snapshot, scored)
    ctx.snapshot, ctx.scored, ctx.performance = snapshot, scored, performance
end

function UpdateStages.resumeScoutReturn(ctx)
    local actor, state, rootRuntime = ctx.actor, ctx.state, ctx.rootRuntime
    local snapshot, scored, discardCombatReads = ctx.snapshot, ctx.scored, ctx.discardCombatReads
    local expedition = SC.Expedition
    local waypoint = expedition and expedition.scoutReturnWaypointFor
        and expedition.scoutReturnWaypointFor(actor)
    if waypoint and Combat.canContinueScoutReturn(actor, waypoint, snapshot, scored)
        and not (SC.Medical and SC.Medical.isDowned and SC.Medical.isDowned(actor)) then
        if state.active then discardCombatReads() end
        local released = not state.active or Combat.disengage(actor, rootRuntime, "scout_return")
        if released then return false, "scout_return_clear" end
    end
end

function UpdateStages.finishShoveFollowUp(ctx)
    local actor, player, state = ctx.actor, ctx.player, ctx.state
    local snapshot, now, commands = ctx.snapshot, ctx.now, ctx.commands
    local rootRuntime, discardCombatReads, performance = ctx.rootRuntime, ctx.discardCombatReads, ctx.performance
    local phaseStarted = performance and performance.preciseNowMs()
    if type(state.shoveFollowUp) == "table" then discardCombatReads() end
    local followUpHandled, followUpReason = tryShoveFollowUp(
        actor, state, snapshot, now, commands, player)
    if phaseStarted then performance.record("combat.shove-followup", nil,
        performance.preciseNowMs() - phaseStarted) end
    if followUpReason == "native_combat_stop_failed" then return false, followUpReason end
    if followUpHandled then
        state.active = true
        state.lastAction = followUpReason
        state.lastActionAt = now
        if followUpReason == "stomp_after_shove" or followUpReason == "melee_after_shove" then
            recordOffensiveAction(actor, state, commands, state.target, now, false, snapshot)
        end
        rootRuntime.combatTarget = state.shoveFollowUp and state.shoveFollowUp.target
            or state.target
        rootRuntime.combatAction = followUpReason
        return true, followUpReason
    end
end

function UpdateStages.stopWithoutThreat(ctx)
    local actor, state, utility = ctx.actor, ctx.state, ctx.utility
    local rootRuntime, snapshot, scored, now = ctx.rootRuntime, ctx.snapshot, ctx.scored, ctx.now
    if #scored == 0 then
        if SC.StairCombat then
            local held, why = SC.StairCombat.hold(actor, rootRuntime, snapshot, now)
            if held ~= nil then rootRuntime.combatAction = why; return held, why end
        end
        if state.active then utility.stop(actor) end
        state.active, state.target, state.lastAction = false, nil, nil
        state.retreating = false
        clearAimPreparation(state)
        utility.call(actor, "setCompanionAimTarget", nil)
        state.lastOffensiveTarget, state.lastOffensiveAt = nil, nil
        clearEngagement(state, actor)
        rootRuntime.combatTarget = nil
        rootRuntime.combatRole = nil
        rootRuntime.combatCohort = nil
        rootRuntime.combatOverrun = nil
        rootRuntime.combatOverrunCause = nil
        rootRuntime.combatReadiness = nil
        state.readiness = nil
        state.tacticalCache = nil
        state.weaponCache = nil
        state.squadPlan = nil
        state.combatRole, state.combatRoleTarget = nil, nil
        return false, "no_threat"
    end
    if SC.Medical and type(SC.Medical.isDowned) == "function" and SC.Medical.isDowned(actor) then
        utility.stop(actor)
        releaseActorClaims(actor)
        state.combatRole, state.combatRoleTarget = nil, nil
        state.retreating = false
        clearAimPreparation(state)
        return false, "downed"
    end
end

function UpdateStages.pickDoctrineTarget(ctx)
    local actor, player, state, utility = ctx.actor, ctx.player, ctx.state, ctx.utility
    local rootRuntime, snapshot, scored = ctx.rootRuntime, ctx.snapshot, ctx.scored
    local commands, now = ctx.commands, ctx.now
    local target, proposedCommitUntil = selectDoctrineTarget(
        actor, scored, player, snapshot, commands, state, now)
    if not target then
        -- Remembered briefly so Decision can keep a follower moving with its
        -- leader instead of re-selecting a combat pass that has nothing to do.
        state.noCredibleAt = now
        if state.active then utility.stop(actor) end
        state.active, state.target = false, nil
        state.retreating = false
        clearAimPreparation(state)
        utility.call(actor, "setCompanionAimTarget", nil)
        state.readiness, state.overrun = nil, nil
        state.tacticalCache = nil
        state.weaponCache = nil
        clearEngagement(state, actor)
        state.combatRole, state.combatRoleTarget = nil, nil
        rootRuntime.combatRole, rootRuntime.combatCohort = nil, nil
        Combat.reportEngagement(actor, "no_credible_target", #scored,
            Combat.nearestCandidateDistance(scored),
            type(state.weaponCache) == "table" and state.weaponCache.item or nil,
            "doctrine=" .. tostring(type(commands) == "table"
                and commands.combatDoctrine or "none")
            .. " holdFire=" .. tostring(type(commands) == "table"
                and commands.holdFire == true))
        return false, "no_credible_target"
    end
    state.noCredibleAt = nil
    local distance = math.sqrt(target.distanceSq or utility.distanceSq(actor, target.actor))
    -- Establish the initial lane or refresh the incumbent. Doctrine may propose
    -- another contact, but it must not release the existing lane until a viable
    -- pair commits that change. Provisional aim changes are likewise deferred.
    if state.target == nil or state.target == target.actor then
        local combatRole = claimTarget(
            target.actor, actor, now, state.cohortKey, nil, "approach", distance)
        state.combatRole, state.combatRoleTarget = combatRole, target.actor
        rootRuntime.combatRole = combatRole
    end
    rootRuntime.combatCohort = state.cohortKey
    ctx.target, ctx.proposedCommitUntil, ctx.distance = target, proposedCommitUntil, distance
end

function UpdateStages.handleVehicle(ctx)
    local actor, player, state, utility = ctx.actor, ctx.player, ctx.state, ctx.utility
    local rootRuntime, snapshot, target = ctx.rootRuntime, ctx.snapshot, ctx.target
    local commands, now, distance = ctx.commands, ctx.now, ctx.distance
    local performance, proposedCommitUntil = ctx.performance, ctx.proposedCommitUntil
    local vehicle, vehicleOk = utility.call(actor, "getVehicle")
    local seated = vehicleOk and vehicle ~= nil
    -- Doctrine determines which contacts may be engaged and how the companion
    -- positions. Weapon priority is a separate explicit loadout choice. The only
    -- situational override is a seated actor: melee cannot be executed from a
    -- vehicle, so Weapons Free may select a usable firearm there.
    local preference = commands.weaponPriority or "best"
    if seated and commands.combatDoctrine == "weapons_free" then
        preference = "firearm"
    end
    local phaseStarted = performance and performance.preciseNowMs()
    local weapon, inventory = responsiveWeapon(actor, state, preference, distance,
        Combat._engagementPressure(snapshot), snapshot, now, target)
    if phaseStarted then performance.record("combat.responsive-weapon", nil,
        performance.preciseNowMs() - phaseStarted) end
    if seated then
        clearAimPreparation(state)
        local ok, reason = vehicleCombat(
            actor, player, snapshot, target, weapon, inventory, commands)
        if ok then
            state.active = true
            state.target = target.actor
            state.targetCommitUntil = proposedCommitUntil
            state.targetScore = target.score
            state.lastActionAt = now
            state.lastAction = reason
            state.retreating = false
            if reason == "vehicle_shoot" then
                recordOffensiveAction(actor, state, commands, target.actor, now, true, snapshot)
            end
            rootRuntime.combatTarget = target.actor
            rootRuntime.combatAction = reason
        end
        return ok, reason
    end
    ctx.preference, ctx.weapon = preference, weapon
end

function UpdateStages.assessOverrun(ctx)
    local actor, player, state, rootRuntime = ctx.actor, ctx.player, ctx.state, ctx.rootRuntime
    local snapshot, target, weapon, now = ctx.snapshot, ctx.target, ctx.weapon, ctx.now
    local commands, readCombat = ctx.commands, ctx.readCombat
    local performance, discardCombatReads = ctx.performance, ctx.discardCombatReads
    local wasOverrun = type(state.overrun) == "table" and state.overrun.overrun == true
    local kitingMemo = {}
    local phaseStarted = performance and performance.preciseNowMs()
    local overrun = readCombat(tacticalAssessment, actor, state, snapshot, target, weapon, commands, now, kitingMemo)
    if phaseStarted then performance.record("combat.tactical-assessment", nil,
        performance.preciseNowMs() - phaseStarted) end
    rootRuntime.combatOverrun = overrun
    rootRuntime.combatOverrunCause = overrun.cause
    rootRuntime.combatReadiness = overrun.readiness
    state.readiness = overrun.readiness
    state.overrun = overrun
    if state.guardPost and state.guardPost.withdrawn then
        discardCombatReads()
        kitingMemo = nil
        if SC.GuardPost.release(actor, player, state.guardPost) then
            local accepted, why = executeRetreat(actor, player, snapshot, target, true, state, commandState(actor))
            rootRuntime.combatAction = "guard_choke_withdrawal"
            return accepted, why or "guard_choke_withdrawal", true
        end
    end
    ctx.wasOverrun, ctx.overrun, ctx.kitingMemo = wasOverrun, overrun, kitingMemo
end

function UpdateStages.rescueFriend(ctx)
    local actor, player, state, rootRuntime = ctx.actor, ctx.player, ctx.state, ctx.rootRuntime
    local snapshot, weapon, overrun = ctx.snapshot, ctx.weapon, ctx.overrun
    local commands, now = ctx.commands, ctx.now
    -- A friend in contact comes before falling back: zombies biting that
    -- friend are not after this fellow (Combat.friendRescue).
    if not state.guardPost and commands.holdFire ~= true
        and type(commands.expeditionTravelCombat) ~= "table" then
        local rescue = Combat.friendRescue(actor, player, snapshot, weapon, overrun.readiness, now)
        if rescue then
            local helped, helpAction = Combat.executeFriendRescue(actor, player, snapshot,
                weapon, rescue, commands, now)
            if helped then
                clearAimPreparation(state)
                state.retreatUntil, state.retreating = nil, false
                state.active, state.target = true, rescue.zombie
                state.lastAction, state.lastActionAt = helpAction, now
                rootRuntime.combatTarget = rescue.zombie
                rootRuntime.combatAction = helpAction
                if helpAction == "friend_rescue_strike" then
                    recordOffensiveAction(actor, state, commands, rescue.zombie, now, false, snapshot)
                end
                return true, helpAction
            end
        end
    end
end

function UpdateStages.reportOverrun(ctx)
    local actor, state, utility = ctx.actor, ctx.state, ctx.utility
    local commands, target, weapon, now = ctx.commands, ctx.target, ctx.weapon, ctx.now
    local overrun, wasOverrun = ctx.overrun, ctx.wasOverrun
    if overrun.overrun and not wasOverrun then
        utility.diagnostic("combat-overrun", actor, string.format(
            "cause=%s risk=%.1f threshold=%.1f health=%.1f immediate=%d close=%d exits=%d endurance=%.2f reserve=%.2f weapon=%s",
            tostring(overrun.cause), tonumber(overrun.risk) or -1,
            tonumber(overrun.threshold) or -1, tonumber(overrun.readiness.health) or -1,
            tonumber(overrun.immediate) or 0, tonumber(overrun.close) or 0,
            tonumber(overrun.readiness.escapeCount) or 0,
            tonumber(overrun.readiness.endurance) or -1,
            tonumber(overrun.readiness.enduranceReserve) or -1,
            tostring(weapon and weapon.type or "none")))
    end
    local instruction = type(commands.targetDesignation) == "table"
        and commands.targetDesignation or nil
    local playerRequested = instruction and instruction.mode == "focus"
        and instruction.actor == target.actor
        and now < (tonumber(instruction.untilAt) or 0)
    local newPlayerRequest = playerRequested
        and state.refusedDesignationSerial ~= instruction.serial
    if overrun.overrun and (not wasOverrun or newPlayerRequest) and SC.Banter
        and type(SC.Banter.overrunRefusal) == "function" then
        if newPlayerRequest then state.refusedDesignationSerial = instruction.serial end
        local called, spoken = pcall(SC.Banter.overrunRefusal,
            actor, commands, overrun, now, { reliable = playerRequested == true })
        if called and spoken == true then
            commitCombatBark(actor, state, "combat.retreat", now)
        end
    end
end

function UpdateStages.holdAtRetreatRange(ctx)
    local actor, player, utility, state = ctx.actor, ctx.player, ctx.utility, ctx.state
    local snapshot, target, weapon, now = ctx.snapshot, ctx.target, ctx.weapon, ctx.now
    local rootRuntime, overrun = ctx.rootRuntime, ctx.overrun
    local _, closingWait = Combat.anticipatoryMeleeWindow(actor, player,
        snapshot, target, weapon, overrun.readiness, true)
    if closingWait and not state.postSwingBackstepUntil
        and (tonumber(overrun.risk) or math.huge)
            <= (utility.config("combatRetreatCoverFireMaxRisk"))
        and #(snapshot.escapeSquares or {}) > 0 then
        if closingBackpedal(actor, snapshot, target, weapon, state, now) then
            state.active, state.target = true, target.actor
            state.lastAction, state.lastActionAt = "anticipatory_backpedal", now
            rootRuntime.combatTarget = target.actor
            rootRuntime.combatAction = "anticipatory_backpedal"
            return true, "anticipatory_backpedal"
        end
        local held = utility.move(actor, "walk", {
            action = "ready_weapon", target = target.actor,
            facingTarget = target.actor, keepFacing = true,
            weaponReady = true, combatSpacingHold = true,
        })
        if held then
            state.active, state.target = true, target.actor
            state.lastAction, state.lastActionAt = "anticipatory_wait", now
            rootRuntime.combatTarget = target.actor
            rootRuntime.combatAction = "anticipatory_wait"
            return true, "anticipatory_wait"
        end
    end
end

function UpdateStages.needsCornerDefense(ctx)
    local actor, state, snapshot = ctx.actor, ctx.state, ctx.snapshot
    local utility, now = ctx.utility, ctx.now
    local probe = state.cornerEscapeProbe
    local defendNow = not state.breakoutLane and #snapshot.escapeSquares == 0
    if probe then
        local x, y = utility.position(actor)
        local moved = x ~= nil and probe.x ~= nil
            and ((x - probe.x) ^ 2 + (y - probe.y) ^ 2) >= 0.09
        if moved then
            state.cornerEscapeProbe = nil
            defendNow = false
        elseif now - probe.at >= 650 then
            state.cornerEscapeProbe = nil
            state.retreatBlockedKey, state.retreatBlockedUntil = state.retreatGoalKey, now + 1200
            defendNow = true
        else defendNow = false end
    end
    return defendNow
end

function UpdateStages.tryLastStand(ctx, beforeEscape)
    local actor, player, snapshot, target = ctx.actor, ctx.player, ctx.snapshot, ctx.target
    local state, commands, now, weapon = ctx.state, ctx.commands, ctx.now, ctx.weapon
    local rootRuntime = ctx.rootRuntime
    local defended, action, defenseTarget = executeLastStand(actor, player, snapshot, target, weapon)
    if not defended then return end
    defenseTarget = defenseTarget or target
    if beforeEscape then enterRetreat(actor, state, commands, now, true, snapshot) end
    state.active, state.target = true, defenseTarget.actor
    state.lastAction, state.lastActionAt = action, now
    rootRuntime.combatTarget = defenseTarget.actor
    rootRuntime.combatAction = action
    recordOffensiveAction(actor, state, commands, defenseTarget.actor, now, false, snapshot)
    return true, action
end

function UpdateStages.counterWhileRetreating(ctx)
    local actor, state = ctx.actor, ctx.state
    local snapshot, target, now = ctx.snapshot, ctx.target, ctx.now
    local commands, rootRuntime = ctx.commands, ctx.rootRuntime
    local countered, counterAction
    if not state.breakoutLane then countered, counterAction = executeRetreatCounter(ctx) end
    if countered then
        state.forwardRetreatTarget, state.forwardRetreatUntil = nil, nil
        enterRetreat(actor, state, commands, now, true, snapshot)
        recordOffensiveAction(actor, state, commands, target.actor, now, false, snapshot)
        state.active = true
        state.target = target.actor
        state.lastAction = counterAction
        state.lastActionAt = now
        rootRuntime.combatTarget = target.actor
        rootRuntime.combatAction = counterAction
        return true, counterAction
    end
end

function UpdateStages.escapeOverrun(ctx)
    local actor, player, utility, state = ctx.actor, ctx.player, ctx.utility, ctx.state
    local snapshot, target, now = ctx.snapshot, ctx.target, ctx.now
    local commands, rootRuntime = ctx.commands, ctx.rootRuntime
    releaseActorClaims(actor)
    state.combatRole = nil
    rootRuntime.combatRole = nil
    local ok, reason = executeRetreat(actor, player, snapshot, target, true, state, commands)
    noteForwardRetreat(state, target, now, ok, reason)
    if ok and reason ~= "breakout_shove" then
        local x, y = utility.position(actor)
        state.cornerEscapeProbe = state.cornerEscapeProbe or { x = x, y = y, at = now }
    elseif ok then
        state.cornerEscapeProbe = nil
    end
    if ok then
        enterRetreat(actor, state, commands, now, true, snapshot)
        state.active = true
        state.target = target.actor
        state.lastAction = "overrun_retreat"
        state.lastActionAt = now
        rootRuntime.combatTarget = target.actor
        rootRuntime.combatAction = "retreat"
    end
    if not ok then
        local defended, action = UpdateStages.tryLastStand(ctx, false)
        if defended then return true, action end
    end
    return ok, ok and "overrun_retreat" or reason, true
end

function UpdateStages.handleRetreat(ctx)
    local state, utility, now, overrun = ctx.state, ctx.utility, ctx.now, ctx.overrun
    UpdateStages.reportOverrun(ctx)
    if overrun.overrun then state.retreatUntil = now + (utility.config("combatOverrunHoldMs")) end
    if overrun.localKite then state.retreatUntil = nil end
    local keepRetreating = now < (state.retreatUntil or 0)
        and overrun.risk >= (utility.config("combatOverrunRecoveryRisk"))
    if state.postSwingBackstepUntil and now >= state.postSwingBackstepUntil then
        state.postSwingBackstepUntil = nil
    end
    if not overrun.overrun and not keepRetreating then
        state.cornerEscapeProbe = nil
        return
    end
    clearAimPreparation(state)
    local held, reason = UpdateStages.holdAtRetreatRange(ctx)
    if held then return held, reason end
    -- With no observed exit and a contact already in range, make a checked
    -- native strike before trying a blind escape step into the crowd.
    if UpdateStages.needsCornerDefense(ctx) then
        local defended, action = UpdateStages.tryLastStand(ctx, true)
        if defended then return defended, action end
    end
    local countered, action = UpdateStages.counterWhileRetreating(ctx)
    if countered then return countered, action end
    return UpdateStages.escapeOverrun(ctx)
end

function UpdateStages.resetStairLanding(ctx)
    local actor, player, utility, state = ctx.actor, ctx.player, ctx.utility, ctx.state
    local rootRuntime, snapshot, now = ctx.rootRuntime, ctx.snapshot, ctx.now
    local target, weapon, commands = ctx.target, ctx.weapon, ctx.commands
    if SC.StairCombat then
        local goal = SC.StairCombat.resetGoal(actor, rootRuntime, snapshot, now)
        if goal and utility.distance(actor, goal) > 0.3 then
            local gx, gy = utility.position(goal)
            local ax, ay = utility.position(actor)
            local accepted, why = execute(actor, player, snapshot, target, weapon, {
                kind = "backstep", stairStepBack = true,
                moveX = gx - ax, moveY = gy - ay, microSteered = true,
            }, commands, state)
            rootRuntime.combatAction = "stair_landing_reset"
            return accepted, why, true
        end
    end
end

function UpdateStages.stepBackAfterSwing(ctx)
    local actor, player, utility, state = ctx.actor, ctx.player, ctx.utility, ctx.state
    local rootRuntime, snapshot, now = ctx.rootRuntime, ctx.snapshot, ctx.now
    local target, weapon, commands = ctx.target, ctx.weapon, ctx.commands
    if state.postSwingBackstepUntil then
        if now >= state.postSwingBackstepUntil or not target
            or (target.distanceSq or utility.distanceSq(actor, target.actor))
                >= 2.4 * 2.4 or groundedTarget(target.actor) then
            state.postSwingBackstepUntil = nil
        else
            local ready = nativeCombatReadiness(actor, "attack_melee")
            if ready then
                ctx.discardCombatReads()
                -- An attempted native step can change the evidence for a lane.
                ctx.kitingMemo = nil
                local withdrew = execute(actor, player, snapshot, target,
                    weapon, { kind = "backstep" }, commands, state)
                if withdrew then
                    state.active, state.target = true, target.actor
                    state.lastAction, state.lastActionAt = "post_swing_backstep", now
                    rootRuntime.combatTarget = target.actor
                    rootRuntime.combatAction = "post_swing_backstep"
                    return true, "post_swing_backstep"
                end
            end
        end
    end
end

function UpdateStages.chooseAction(ctx)
    local actor, player, utility, state = ctx.actor, ctx.player, ctx.utility, ctx.state
    local rootRuntime, snapshot, now = ctx.rootRuntime, ctx.snapshot, ctx.now
    local commands, scored, target = ctx.commands, ctx.scored, ctx.target
    local performance = ctx.performance
    local phaseStarted = performance and performance.preciseNowMs()
    -- Lease the pair evidence away from this actor while selection is active.
    local pairContext = state.pairContext or {}
    state.pairContext = nil
    pairContext.actor, pairContext.player, pairContext.snapshot, pairContext.scored = actor, player, snapshot, scored
    pairContext.commands, pairContext.state, pairContext.now = commands, state, now
    pairContext.preference, pairContext.preferredTarget, pairContext.kitingMemo = ctx.preference, target, ctx.kitingMemo
    local pair = ctx.readCombat(selectViablePair, pairContext)
    if phaseStarted then performance.record("combat.select-pair", nil,
        performance.preciseNowMs() - phaseStarted) end
    if not pair then
        local safeBarrierOnly = #scored > 0
            and (commands.order == "follow" or commands.order == "regroup")
        if safeBarrierOnly then
            for _, candidate in ipairs(scored) do
                if candidate.safeBarrier ~= true then
                    safeBarrierOnly = false
                    break
                end
            end
        end
        if state.active then utility.stop(actor) end
        state.active, state.target, state.lastAction = false, nil, nil
        state.retreating = false
        clearAimPreparation(state)
        utility.call(actor, "setCompanionAimTarget", nil)
        releaseActorClaims(actor)
        clearEngagement(state, actor)
        rootRuntime.combatTarget, rootRuntime.combatAction = nil, nil
        return false, safeBarrierOnly and "safe_barrier_target"
            or "no_viable_target_action"
    end
    local weapon, inventory = pair.weapon, pair.inventory
    target = pair.target
    local readiness = pair.readiness or ctx.overrun.readiness
    local chosen, chosenType = rangedReposition(actor, snapshot, target, weapon, inventory,
        readiness, state, pair.action)
    local distance = pair.distance or math.sqrt(
        target.distanceSq or utility.distanceSq(actor, target.actor))
    utility.call(actor, "setCompanionAimTarget", target.actor)
    local combatRole, cohortClaimRecord = claimTarget(
        target.actor, actor, now, state.cohortKey, nil, "approach", distance)
    state.combatRole = combatRole
    state.combatRoleTarget = target.actor
    rootRuntime.combatRole = combatRole
    rootRuntime.combatReadiness = readiness
    ctx.target, ctx.weapon, ctx.distance = target, weapon, distance
    ctx.readiness, ctx.chosen, ctx.chosenType = readiness, chosen, chosenType
    ctx.combatRole, ctx.cohortClaimRecord = combatRole, cohortClaimRecord
end

function UpdateStages.setChoice(ctx, chosen)
    if ctx.chosenType == nil or ctx.chosen ~= chosen then
        ctx.chosenType = SC.CombatActionTypes.of(chosen) or false
    end
    ctx.chosen = chosen
end

function UpdateStages.keepChoice(_, chosen)
    return chosen
end

function UpdateStages.keepAttackAnchor(ctx, chosen)
    local state, utility, target, now = ctx.state, ctx.utility, ctx.target, ctx.now
    local anchor = state.attackAnchor
    if anchor and anchor.target == target.actor and now < (anchor.expires or 0)
        and (state.noEffectTarget ~= target.actor
            or (tonumber(state.noEffectCollisions) or 0)
            < (utility.config("combatNoEffectReapproachCount"))) then
        local tx, ty = utility.position(target.actor)
        local moved = tx and anchor.x
            and math.sqrt((tx - anchor.x) ^ 2 + (ty - anchor.y) ^ 2)
            or math.huge
        if moved <= 0.75 then
            return { kind = "hold_range", score = chosen.score, attackAnchor = true }
        end
        state.attackAnchor = nil
    end
    return chosen
end

function UpdateStages.respectSpacingAndRole(ctx)
    local actor, state, now = ctx.actor, ctx.state, ctx.now
    local target, chosen, snapshot = ctx.target, ctx.chosen, ctx.snapshot
    if Combat.stairStandoff(actor, state, target.actor, now) then
        chosen = { kind = "backstep", score = chosen.score, stairStepBack = true }
    end
    UpdateStages.setChoice(ctx, chosen)
    UpdateStages.setChoice(ctx, stabilizeSpacingAction(state, chosen, target, now, ctx.chosenType))
    UpdateStages.setChoice(ctx, retainGroundedLaneAction(actor, target.actor, ctx.chosen, now, ctx.chosenType))
    local row = ctx.chosenType
    if row and state.attackAnchor then
        UpdateStages.setChoice(ctx, UpdateStages[row.anchorHook](ctx, ctx.chosen))
        row = ctx.chosenType
    end
    -- A reserve may take a third open lane. The approach executor still proves
    -- the route and yields if a committed attacker owns its current lane.
    if row and row.strike and not roleMayAttack(actor, ctx.combatRole, ctx.cohortClaimRecord,
            ctx.chosen, target, snapshot, row) then
        UpdateStages.setChoice(ctx, { kind = "hold_range", score = ctx.chosen.score, roleHold = true })
    end
end

function UpdateStages.yieldGroundedLane(ctx, chosen, partner, laneClaim)
    local actor, utility, target = ctx.actor, ctx.utility, ctx.target
    local snapshot, now = ctx.snapshot, ctx.now
    if laneClaim and laneClaim.yielder == actor then
        local ax, ay, az = utility.position(actor)
        local dx, dy
        if ax ~= nil and laneClaim.goalX ~= nil
            and (laneClaim.goalX - ax) ^ 2
                + (laneClaim.goalY - ay) ^ 2 > 0.25 * 0.25
            and SC.Navigation and type(SC.Navigation.openSegment) == "function"
            and SC.Navigation.openSegment(actor,
                laneClaim.goalX, laneClaim.goalY, az) then
            dx, dy = laneClaim.goalX - ax, laneClaim.goalY - ay
        else
            dx, dy = groundedLaneYield(actor, target.actor,
                partner, snapshot, chosen.maximum)
        end
        if dx ~= nil then
            laneClaim.goalX, laneClaim.goalY = ax + dx, ay + dy
            chosen = { kind = "kite", score = chosen.score,
                moveX = dx, moveY = dy, floorLaneYield = true }
        end
        local logged = groundedLaneLoggedAt[target.actor]
        if not logged or logged.yielder ~= actor
            or now - logged.at >= 5000 then
            groundedLaneLoggedAt[target.actor] = {
                yielder = actor, at = now,
            }
            utility.diagnostic("combat-flank", actor,
                "action=grounded_lane_yield path="
                    .. tostring(dx ~= nil))
        end
    end
    return chosen
end

function UpdateStages.leaveBlockedStrike(_, chosen)
    return chosen, false
end

function UpdateStages.redirectBlockedSwing(ctx, chosen, floorFinisher)
    if floorFinisher then return chosen, false end
    local actor, player, snapshot, target = ctx.actor, ctx.player, ctx.snapshot, ctx.target
    if Combat.blockedSwingShove(actor, target, ctx.distance, player, snapshot) then
        return { kind = "shove", score = chosen.score, blockedSwingShove = true }, true
    end
    if chosen.anticipatorySwing ~= true then
        local other, distance = Combat.clearAlternativeTarget(actor, player,
            snapshot, ctx.scored, target, ctx.weapon)
        if other ~= nil then
            local state = ctx.state
            ctx.target, ctx.distance = other, distance
            ctx.utility.call(actor, "setCompanionAimTarget", other.actor)
            ctx.combatRole = claimTarget(other.actor, actor, ctx.now, state.cohortKey,
                nil, "approach", distance)
            state.combatRole = ctx.combatRole
            state.combatRoleTarget = other.actor
            ctx.rootRuntime.combatRole = ctx.combatRole
            return { kind = "melee", score = chosen.score, clearRetarget = true }, true
        end
    end
    return chosen, false
end

function UpdateStages.clearFriendlyLane(ctx)
    local row = ctx.chosenType
    if not row or not row.strike then return end
    local actor, player, state = ctx.actor, ctx.player, ctx.state
    local snapshot, now = ctx.snapshot, ctx.now
    local chosen, target = ctx.chosen, ctx.target
    local clearance = row.strikeClearance
    local blocked, blocker = lineBlockedByFriendly(actor, target.actor, player, snapshot, row.lane,
        clearance.floor or chosen.floorAttack == true, clearance.shove)
    if not blocked then return end

    local floorFinisher = clearance.floor or (clearance.floorOffer and chosen.floorAttack == true)
    local grounded = floorFinisher and groundedTarget(target.actor)
    local partner = grounded and Combat.claimPartner(target.actor, actor, now) or nil
    local laneClaim
    if partner ~= nil and blocker == partner and ctx.utility.sameFloor(actor, partner) then
        laneClaim = groundedLaneClaim(actor, target.actor, partner, ctx.combatRole, now)
    end
    local yielded = UpdateStages.yieldGroundedLane(ctx, chosen, partner, laneClaim)
    local isYielding = yielded ~= chosen
    local switched
    chosen, switched = UpdateStages[row.clearLaneHook](ctx, yielded, floorFinisher)
    if not switched and not floorFinisher and clearance.uprightYield then
        local dx, dy = uprightLaneYield(actor, target.actor, blocker, snapshot, now, player, state)
        if dx ~= nil then
            chosen = { kind = "kite", score = chosen.score, moveX = dx, moveY = dy, uprightLaneYield = true }
            isYielding = true
        end
    end
    if not switched and not isYielding and not floorFinisher then
        local rx, ry = Combat.makeRoom(actor, target.actor, player, snapshot, now, state)
        if rx ~= nil then
            chosen = { kind = "kite", score = chosen.score, moveX = rx, moveY = ry, makeRoom = true }
            isYielding = true
        end
    end
    if not switched and not isYielding then
        chosen = { kind = "hold_range", score = chosen.score, friendlyFireHold = true }
    end
    UpdateStages.setChoice(ctx, chosen)
end
function UpdateStages.keepRoomHold(ctx, chosen)
    local room = ctx.state.makeRoom
    if type(room) == "table" and room.target == ctx.target.actor and (room.untilAt or 0) > ctx.now then
        return { kind = "hold_range", score = chosen.score, makeRoomHold = true }
    end
    return chosen
end

function UpdateStages.respectRoomHold(ctx)
    -- Having stepped out of a ring, do not walk straight back into it.
    local row = ctx.chosenType
    if row and ctx.state.makeRoom then
        UpdateStages.setChoice(ctx, UpdateStages[row.roomHook](ctx, ctx.chosen))
    end
end

function UpdateStages.clearAim(ctx)
    clearAimPreparation(ctx.state)
end

function UpdateStages.aimAtTarget(ctx)
    local actor, player, state, rootRuntime = ctx.actor, ctx.player, ctx.state, ctx.rootRuntime
    local snapshot, target, weapon, now = ctx.snapshot, ctx.target, ctx.weapon, ctx.now
    local aiming, aimReason = prepareRangedShot(actor, state, snapshot, target,
        weapon, ctx.readiness, player, ctx.commands, now)
    if not aiming then return end
    claimTarget(target.actor, actor, now, state.cohortKey, ctx.combatRole, "aiming", ctx.distance)
    state.active = true
    state.target = target.actor
    state.targetScore = target.score
    state.lastActionAt = now
    state.lastAction = aimReason
    state.retreating = false
    rootRuntime.combatTarget = target.actor
    rootRuntime.combatAction = aimReason
    return true, aimReason
end

function UpdateStages.prepareShot(ctx)
    local row = ctx.chosenType
    return UpdateStages[row and row.aimHook or "clearAim"](ctx)
end

function UpdateStages.finishRetreat(ctx)
    enterRetreat(ctx.actor, ctx.state, ctx.commands, ctx.now, false, ctx.snapshot)
end

function UpdateStages.finishEscape(ctx)
    enterRetreat(ctx.actor, ctx.state, ctx.commands, ctx.now, true, ctx.snapshot)
end

function UpdateStages.startShoveFollowUp(ctx)
    local state = ctx.state
    state.shoveFollowUp = {
        target = ctx.target.actor,
        startedAt = state.lastActionAt,
        expires = state.lastActionAt + (ctx.utility.config("combatShoveFollowupWindowMs")),
    }
    state.bodyShove = { target = ctx.target.actor, at = state.lastActionAt }
end

function UpdateStages.clearShoveFollowUp(ctx)
    ctx.state.shoveFollowUp = nil
end

function UpdateStages.finishAction(ctx, reason)
    local actor, state, rootRuntime = ctx.actor, ctx.state, ctx.rootRuntime
    local snapshot, target, now = ctx.snapshot, ctx.target, ctx.now
    local commands, chosen, combatRole, distance = ctx.commands, ctx.chosen, ctx.combatRole, ctx.distance
    local row = ctx.chosenType
    clearRejection(state, rootRuntime)
    if SC.MeleeKiting and reason ~= "combat_recovery_wait" then
        SC.MeleeKiting.accept(actor, target.actor, chosen, state, now, row)
    end
    if reason ~= "combat_recovery_wait" and row and row.strike then
        claimTarget(target.actor, actor, now, state.cohortKey, combatRole, "committed", distance)
        clearAimPreparation(state)
    end
    if row and row.withdraw then
        UpdateStages[row.withdrawalHook](ctx)
    else
        state.retreating = false
    end
    if SC.CombatActionTypes.offenseReasons[reason] then
        recordOffensiveAction(actor, state, commands, target.actor, now, true, snapshot)
    end
    state.active = true
    state.target = target.actor
    state.targetScore = target.score
    state.lastActionAt = now
    state.lastAction = reason
    if row and row.footwork then
        state.lastSpacingAction = chosen.kind
        state.lastSpacingTarget = target.actor
        state.lastSpacingAt = now
    end
    if row and row.followThrough and reason == row.acceptedReason then
        UpdateStages[row.followThrough](ctx)
    end
    rootRuntime.combatTarget = target.actor
    rootRuntime.combatAction = reason == "combat_recovery_wait" and reason or chosen.kind
    return true, reason
end

function UpdateStages.executeAction(ctx)
    local actor, player, state, rootRuntime = ctx.actor, ctx.player, ctx.state, ctx.rootRuntime
    local snapshot, target, weapon, commands = ctx.snapshot, ctx.target, ctx.weapon, ctx.commands
    local chosen, distance = ctx.chosen, ctx.distance
    if ctx.chosenType and ctx.chosenType.withdraw then
        releaseActorClaims(actor)
        state.combatRole = nil
        rootRuntime.combatRole = nil
    end
    local ok, reason = execute(actor, player, snapshot, target, weapon, chosen, commands, state)
    if not ok then
        Combat.noteRejection(actor, state, rootRuntime, chosen.kind, reason,
            target.actor, distance, weapon)
        return false, reason
    end
    return UpdateStages.finishAction(ctx, reason)
end

SC.CombatActionTypes.validateUpdateHooks(UpdateStages)

UpdateStages.order = {
    UpdateStages.prepare,
    UpdateStages.scoreTargets,
    UpdateStages.resumeScoutReturn,
    UpdateStages.finishShoveFollowUp,
    UpdateStages.stopWithoutThreat,
    UpdateStages.pickDoctrineTarget,
    UpdateStages.handleVehicle,
    UpdateStages.assessOverrun,
    UpdateStages.rescueFriend,
    UpdateStages.handleRetreat,
    UpdateStages.resetStairLanding,
    UpdateStages.stepBackAfterSwing,
    UpdateStages.chooseAction,
    UpdateStages.respectSpacingAndRole,
    UpdateStages.clearFriendlyLane,
    UpdateStages.respectRoomHold,
    UpdateStages.prepareShot,
    UpdateStages.executeAction,
}

-- A shove staggers a zombie body where it stands, and never moves it off:
-- the next move within this time is a blow or a step, not another shove.
function Combat.shovedLately(state, target, now)
    local shoved = state and state.bodyShove
    return shoved ~= nil and shoved.target == target and now - shoved.at < 2500
end

-- Whether to shove a body that is leaving this weapon's reach. Live in 0.27.474
-- three companions followed an NPC walking at 1.25 m/s for 27 s, 0.7-0.9 m
-- behind it, and no blow could reach it: one lands 0.4 s later, half a metre
-- too far. A shove lands sooner (measured 0.14-0.16 s, a swing 0.26-0.37 s)
-- and stops the body for the blow that follows.
function Combat.shoveStops(actor, target, distance)
    local utility = U()
    local reach, now = utility.config("friendlyFireShoveRange"), utility.nowMs()
    return distance <= reach and not Combat.shovedLately(states[actor], target, now)
        and not Combat.leavesReach(actor, target, reach, now, utility.config("friendlyFireShoveLeadMs"))
end

-- Where to stop when following a body that is leaving this weapon's reach:
-- well inside its minimum. A step goes no farther than this distance allows,
-- so one stopping just outside the minimum is a few centimetres long: live in
-- 0.27.474 that held companions to an NPC's own 1.5 m/s, 0.9 m behind it, for
-- 25 s, where they otherwise close in at 2.2 m/s. A blow or a shove comes
-- before they get that near.
function Combat.followDistance(spacing)
    return math.max(0.3, spacing.nativeMinimum - 0.25)
end

-- Whom this fighter is striking, for the lease on the swing in progress
-- (Combat.holdNativeAttack). Fights with people never said so, and the lease
-- took their opponent for dead: live in 0.27.473 it cut swings at a living
-- one 0.6 s in, up to three times a fight.
function Combat.noteStrike(actor, target)
    if actor == nil or target == nil then return end
    stateFor(actor).target = target
end

-- The melee exchange with a person on a zombie body (another mod's NPC,
-- Bandits, A-Life). The body moves, staggers, falls and is struck as a zombie's
-- does, so the offers, scores and executors are the zombie fight's own: stance
-- band, early swing at one coming on, wait, back step, shove, the strike once a
-- shove floors it, and the weapon-or-stomp finisher. The caller
-- (SCFactionBehavior) keeps who is hostile, pursuit, and who a blow must not
-- catch: it plans, checks the lane for plan.strike, then acts.
Combat.planBodyExchange, Combat.actBodyExchange = (function()
    local function targetRecord(actor, target, body, attacking, now)
        local utility = U()
        local ax, ay = utility.position(actor)
        local tx, ty = utility.position(target)
        if ax == nil or tx == nil then return nil end
        local distance = math.sqrt((ax - tx) ^ 2 + (ay - ty) ^ 2)
        -- Only the body's own movement counts as closing, as in Senses.
        Combat._friendLead(target, tx, ty, now)
        local motion = Combat._friendMotion[target]
        local closing = motion and distance > 0.05
            and (motion.vx * (ax - tx) + motion.vy * (ay - ty)) / distance or 0
        return {
            actor = target, distanceSq = distance * distance, visible = true, obstructed = false,
            attacking = body.attacking == true or attacking == true, posture = body.posture,
            closingSpeed = closing > 0.01 and closing or nil, score = 0,
            bearing = threatBearing(actor, target),
        }, distance
    end

    -- Back to the weapon's stance from inside its own minimum reach, where the
    -- game turns a swing into a shove (live in 0.27.473: 27 shoves at 0.61 m in
    -- 30 s and no blow). Nil with no room behind.
    local function stepOut(actor, target, spacing, snapshot, distance, now)
        local squad = SC.CombatSquad
        if not squad or type(squad.safePosition) ~= "function" or distance < 0.05 then return nil end
        local ax, ay, az = U().position(actor)
        local tx, ty = U().position(target)
        local goal = math.max(tonumber(spacing.desired) or 0, spacing.nativeMinimum + 0.15)
        local gx, gy = tx + (ax - tx) / distance * goal, ty + (ay - ty) / distance * goal
        if not squad.safePosition(actor, target, gx, gy, az, snapshot, now,
            { engagedElsewhere = true }) then return nil end
        return gx - ax, gy - ay
    end

    local function collect(context)
        local weapon = context.weapon
        Offer.unarmedContact(context)
        Offer.floorFinisher(context)
        if weapon and not weapon.ranged and not context.grounded then Offer.melee(context) end
        Offer.strikeBarriers(context)
        Offer.recovery(context)
        return U().sortByScoreDescending(context.actions)
    end

    -- The best offer that belongs to the exchange, or nil when the best answer
    -- is to walk: the caller owns pursuit.
    local function choose(context, state, now)
        local types = SC.CombatActionTypes
        for _, offer in ipairs(collect(context)) do
            local row = types.of(offer)
            local action = stabilizeSpacingAction(state, offer, context.target, now, row)
            if action ~= offer then row = types.of(action) end
            if not row.bodyExchange then return nil end
            if row.footwork then
                context.actions = { action }
                Offer.steerFootwork(context)
                action = context.actions[1]
            end
            if action then
                action.person = true
                return action, row
            end
        end
        return nil
    end

    local function followUp(request, target, state, snapshot, now, commands)
        local pending = state.shoveFollowUp
        if type(pending) ~= "table" then return nil end
        if pending.target ~= target then
            state.shoveFollowUp = nil
            return nil
        end
        local handled, reason = tryShoveFollowUp(request.actor, state, snapshot, now, commands,
            request.player, request)
        if reason == "native_combat_stop_failed" then return { done = true, accepted = false, reason = reason } end
        return handled and { done = true, accepted = true, reason = reason } or nil
    end

    -- request: actor, target, player, snapshot, allies (whom the fighter must
    -- not strike), weapon (the usable item in hand, or nil), attacking (its
    -- adapter says it is striking this fighter).
    local function plan(request)
        local actor, target, player = request.actor, request.target, request.player
        local body = SC.ZombieFacts and SC.ZombieFacts.personBody(target)
        if not body then return nil end
        local utility, state, now = U(), stateFor(actor), U().nowMs()
        local snapshot = type(request.snapshot) == "table" and request.snapshot or {}
        local commands = commandState(actor)
        local record, distance = targetRecord(actor, target, body, request.attacking, now)
        if not record then return nil end
        local pending = followUp(request, target, state, snapshot, now, commands)
        if pending then return pending end
        local grounded = body.posture == "downed" or body.posture == "crawler"
        local weapon = weaponRecord(request.weapon)
        if weapon then weapon.equipped = true end
        local melee = weapon and not weapon.ranged
        local reach = melee and select(2, Combat.meleeRange(actor, weapon.item))
            or utility.config("combatShoveDistance")
        -- 1.1 m is the farthest the wait for one coming on begins.
        if distance > reach + 1.1 then return nil end
        local readiness = Combat.readiness(actor, snapshot, weapon, commands)
        local context = {
            utility = utility, distance = distance, actor = actor, player = player,
            snapshot = snapshot, target = record, weapon = weapon, commands = commands,
            pressure = Combat._engagementPressure(snapshot), readiness = readiness,
            fatiguePenalty = (1 - readiness.endurance) * 24, isolatedFront = true,
            grounded = grounded, person = true, soloUnarmed = true, unarmedWithdraw = false,
            actions = {},
        }
        local action, row = choose(context, state, now)
        local result = { actor = actor, target = target, player = player, snapshot = snapshot,
            commands = commands, state = state, record = record, weapon = weapon,
            action = action, row = row, strike = row and row.strike == true, now = now }
        local spacing = melee and not grounded and Combat.meleeSpacing(actor, weapon.item, record)
        if spacing and distance < spacing.nativeMinimum + 0.05 then
            -- After a shove that left the body standing, step out before
            -- shoving again: the shove never moves it off.
            if not record.attacking or Combat.shovedLately(state, target, now) then
                result.stepX, result.stepY = stepOut(actor, target, spacing, snapshot, distance, now)
            end
        end
        if not action and not result.stepX then
            return nil, context.leaving and "hostile_leaving_reach" or nil
        end
        local clearance = result.strike and row.strikeClearance
        if clearance then
            result.floorAttack = clearance.floor or action.floorAttack == true
            result.shove = clearance.shove
        end
        return result
    end

    local function accepted(result, reason)
        local state, row, now = result.state, result.row, result.now
        if row.footwork then
            state.lastSpacingAction, state.lastSpacingTarget = result.action.kind, result.target
            state.lastSpacingAt = now
        end
        if not row.strike or reason == "combat_recovery_wait" or reason == "combat_turn_wait" then return end
        Combat.noteStrike(result.actor, result.target)
        if row.followThrough and reason == row.acceptedReason then
            state.lastActionAt = now
            UpdateStages[row.followThrough]({ state = state, target = result.record, utility = U() })
        end
    end

    local function act(result)
        if result.done then return result.accepted, result.reason end
        local actor, target = result.actor, result.target
        if result.stepX and U().move(actor, "walk", {
            action = "combat_approach", dx = result.stepX, dy = result.stepY,
            target = target, facingTarget = target, keepFacing = true,
            weaponReady = true, tacticalStrafe = true, factionCombat = true,
        }) == true then return true, "zombie_body_step_back" end
        if not result.action then return false, "body_step_back_refused" end
        local ok, reason = execute(actor, result.player, result.snapshot, result.record,
            result.weapon, result.action, result.commands, result.state)
        if ok then accepted(result, reason) end
        return ok, reason
    end

    return plan, act
end)()

function UpdateStages.recycleContext(state, ctx)
    ctx.actor, ctx.player, ctx.runtime, ctx.utility, ctx.state = nil, nil, nil, nil, nil
    ctx.rootRuntime, ctx.snapshot, ctx.commands, ctx.now = nil, nil, nil, nil
    ctx.readCombat, ctx.discardCombatReads, ctx.scored, ctx.performance = nil, nil, nil, nil
    ctx.target, ctx.proposedCommitUntil, ctx.distance = nil, nil, nil
    ctx.preference, ctx.weapon = nil, nil
    ctx.wasOverrun, ctx.overrun, ctx.kitingMemo = nil, nil, nil
    ctx.readiness, ctx.chosen, ctx.combatRole, ctx.cohortClaimRecord = nil, nil, nil, nil
    ctx.chosenType = nil
    state.updateContext = ctx
end

function Combat.update(actor, player, runtime)
    local utility = U()
    if not utility or not utility.isValidActor(actor) then return false, "invalid_actor" end
    local state = stateFor(actor)
    -- Lease an empty context from the actor. If a stage throws or re-enters
    -- Combat.update, its temporary evidence is isolated from the next pass.
    local ctx = state.updateContext or {}
    state.updateContext = nil
    ctx.actor, ctx.player, ctx.runtime, ctx.utility, ctx.state = actor, player, runtime, utility, state
    local stages = UpdateStages.order
    for index = 1, #stages do
        local ok, reason, finished = stages[index](ctx)
        -- Forward the native result even if it returned two nil values.
        if ok ~= nil or reason ~= nil or finished then
            UpdateStages.recycleContext(state, ctx)
            return ok, reason
        end
    end
    UpdateStages.recycleContext(state, ctx)
end

-- True while every threat in view is one this companion's last combat pass
-- judged it may not engage (a zombie behind the base fence, out of reach or
-- out of doctrine) and nothing is close, attacking, human or surrounding it.
-- Stationary work and idle life may carry on meanwhile; combat re-checks.
function Combat.onlyUnreachableThreats(actor, snapshot, now)
    if actor == nil or type(snapshot) ~= "table" then return false end
    if (tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})) > 0
        or (tonumber(snapshot.closeThreatCount) or 0) > 0 or snapshot.encircled == true
        or snapshot.humanThreat ~= nil
        or (type(snapshot.player) == "table"
            and (tonumber(snapshot.player.immediateThreats) or 0) > 0) then
        return false
    end
    local utility = SC.GameplayUtil
    local ok, record = pcall(Combat.peek, actor)
    local at = ok and type(record) == "table" and tonumber(record.noCredibleAt) or nil
    now = tonumber(now) or utility.nowMs()
    -- A decision round reads one timestamp before it services its companions, and
    -- the verdict below is stamped with the wall clock during that round, so it can
    -- be a few milliseconds newer than the caller's time. Without this allowance
    -- the check failed in the very round the verdict was made, and a companion with
    -- nothing else to do froze in an aiming hold instead of standing idle.
    local verdictRoundSkewMs = 1000
    return at ~= nil and now >= at - verdictRoundSkewMs
        and now - at < (utility.config("combatNoTargetToleranceMs"))
end

function Combat.peek(actor)
    return actor and states[actor] or nil
end

function Combat.reset(actor)
    if actor then
        return Combat.releaseActor(actor)
    else
        for owner in pairs(weaponEquips) do Combat.cancelWeaponDraw(owner, "runtime_reset") end
        if SC.InventoryIndex then SC.InventoryIndex.reset() end
        if SC.NativeActions and type(SC.NativeActions.resetCombatEvents) == "function" then
            SC.NativeActions.resetCombatEvents(nil)
        end
        states = setmetatable({}, { __mode = "k" })
        targetClaims = setmetatable({}, { __mode = "k" })
        actorClaims = setmetatable({}, { __mode = "k" })
        groundedLaneClaims = setmetatable({}, { __mode = "k" })
        groundedLaneLoggedAt = setmetatable({}, { __mode = "k" })
        targetHealthObservations = setmetatable({}, { __mode = "k" })
        retreatPlans = {}
        if SC.CombatSquad then SC.CombatSquad.reset() end
        lastGroupCombatBarkAt = -math.huge
    end
end

local function releaseGroundedClaims(actor)
    groundedLaneClaims[actor] = nil
    groundedLaneLoggedAt[actor] = nil
    for target, claim in pairs(groundedLaneClaims) do
        if claim.finisher == actor or claim.yielder == actor then
            groundedLaneClaims[target] = nil
            groundedLaneLoggedAt[target] = nil
        end
    end
end

function Combat.cancelWeaponDraw(actor, reason)
    local record = weaponEquips[actor]
    if not record then return true end
    local service = actionSupervisor()
    if service and record.token and service.isCurrent(record.token) then
        return service.cancel(actor, reason or "equip_cancelled", nil, true)
    end
    return Combat.releaseWeaponEquip(actor, record, reason)
end

-- Withdrawal ends only this actor's engagement. Unlike despawn, it must not
-- erase an opponent's target or interrupt a swing whose native hit is pending.
function Combat.disengage(actor, runtime, reason)
    if not actor then return false,"invalid_actor" end
    if attackInProgress(actor) then return false,"native_attack_in_progress" end
    local released, why = Combat.cancelWeaponDraw(actor, reason or "combat_withdrawal")
    if not released then return false, why end
    local state = states[actor]
    local utility = U()
    if not state and select(1,utility.call(actor,"getCompanionAimTarget")) == nil then
        return true,"not_engaged"
    end
    if not utility.stop(actor) then return false,"combat_withdrawal_stop_failed" end
    if SC.Navigation and type(SC.Navigation.cancel) == "function" then
        local okay = pcall(SC.Navigation.cancel,actor,reason or "combat_withdrawal")
        if not okay then return false,"combat_withdrawal_route_failed" end
    end
    utility.call(actor,"setCompanionAimTarget",nil)
    utility.call(actor,"setAimAtFloor",false)
    utility.call(actor,"setCompanionFloorTarget",nil)
    if state then clearEngagement(state,actor) else releaseActorClaims(actor) end
    releaseGroundedClaims(actor)
    if SC.CombatSquad then SC.CombatSquad.releaseActor(actor) end
    if SC.NativeActions and type(SC.NativeActions.resetCombatEvents) == "function" then
        SC.NativeActions.resetCombatEvents(actor)
    end
    states[actor] = nil
    local root = utility.actorState(actor,runtime)
    for _, key in ipairs({"combatTarget","combatAction","combatRole","combatCohort",
        "combatOverrun","combatOverrunCause","combatReadiness"}) do root[key] = nil end
    return true,reason or "combat_withdrawn"
end

function Combat.releaseActor(actor)
    if actor == nil then return false end
    Combat.cancelWeaponDraw(actor, "actor_released")
    if SC.CombatSquad then SC.CombatSquad.releaseActor(actor) end
    releaseGroundedClaims(actor)
    if SC.InventoryIndex then SC.InventoryIndex.release(actor) end
    local affected = {}
    for owner, state in pairs(states) do
        if owner == actor or state.target == actor or state.engagementTarget == actor
            or state.lastOffensiveTarget == actor or state.combatRoleTarget == actor
            or state.noEffectTarget == actor
            or (state.shoveFollowUp and state.shoveFollowUp.target == actor) then
            affected[#affected + 1] = owner
        end
    end
    local claims = targetClaims[actor]
    if claims and claims.cohorts then
        for _, claim in pairs(claims.cohorts) do
            for _, role in ipairs({ "primary", "support" }) do
                if claim[role] and claim[role].actor then
                    actorClaims[claim[role].actor] = nil
                end
            end
        end
    end
    targetClaims[actor] = nil
    releaseActorClaims(actor)
    for _, owner in ipairs(affected) do
        local state = states[owner]
        if state and state.active and owner ~= actor then U().stop(owner) end
        releaseActorClaims(owner)
        if SC.NativeActions and type(SC.NativeActions.resetCombatEvents) == "function" then
            SC.NativeActions.resetCombatEvents(owner)
        end
        states[owner] = nil
    end
    actorClaims[actor] = nil
    return true
end

SC.provideRole("combatIntent", "Combat")
SC.provideRole("meleeRules", "Combat")
return Combat
