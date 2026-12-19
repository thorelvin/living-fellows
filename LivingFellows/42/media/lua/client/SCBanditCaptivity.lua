-- SPDX-License-Identifier: MIT

local SC = LivingFellows
if not SC.Lifecycle and type(require) == "function" then pcall(require, "SCLifecycle") end
SC.BanditCaptivity = SC.BanditCaptivity or {}
local Captivity = SC.BanditCaptivity

local states = setmetatable({}, { __mode = "k" })
local recruitDelayHours = 12
local departureDelayHours = 48

local function U()
    return SC.GameplayUtil
end

local function worldHour()
    if type(getGameTime) ~= "function" then return nil end
    local time = getGameTime()
    local hour, called = U().call(time, "getWorldAgeHours")
    if called and type(hour) == "number" and hour >= 0 and hour < math.huge then return hour end
end

function Captivity.savedFacts(value)
    local hour = type(value) == "table" and value.takenHour
    if type(hour) ~= "number" or hour ~= hour or hour < 0 or hour == math.huge
        or (value.joined ~= nil and type(value.joined) ~= "boolean") then return nil end
    return { takenHour = hour, joined = value.joined == true or nil }
end

function Captivity.isPrisoner(formerBandit)
    return type(formerBandit) == "table" and formerBandit.joined ~= true
end

function Captivity.isExpired(formerBandit)
    local hour = worldHour()
    return hour and Captivity.isPrisoner(formerBandit)
        and hour >= formerBandit.takenHour + departureDelayHours
end

function Captivity.canRecruit(formerBandit)
    if not Captivity.isPrisoner(formerBandit) then return true end
    local hour = worldHour()
    if not hour or hour < formerBandit.takenHour + recruitDelayHours then
        return false, "bandit_prisoner_needs_time"
    end
    if hour >= formerBandit.takenHour + departureDelayHours then
        return false, "bandit_prisoner_leaving"
    end
    return true
end

local function stateFor(actor)
    local state = states[actor]
    if not state then
        state = {}
        states[actor] = state
    end
    return state
end

local function say(actor, topic, fallback)
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        SC.Dialogue.say(actor, topic, nil, nil, { fallback = fallback })
    else
        U().say(actor, fallback)
    end
end

local function partyNearby(actor, player, state)
    local now = U().nowMs()
    if state.countUntil and now < state.countUntil then return state.withinEight, state.withinTen end
    local withinEight, withinTen = 0, 0
    local function consider(candidate)
        if not candidate or candidate == actor or U().isDead(candidate)
            or not U().sameFloor(actor, candidate) then return end
        local distance = U().distance(actor, candidate)
        if distance <= 10 and U().canSee(actor, candidate) then
            withinTen = withinTen + 1
            if distance <= 8 then withinEight = withinEight + 1 end
        end
    end
    consider(player)
    local records = SC.Registry and SC.Registry.snapshot and SC.Registry.snapshot() or {}
    for _, record in ipairs(records) do
        if record.actor ~= player and record.recruited == true and record.factionId == nil
            and not (record.runtime and record.runtime.inactive) then consider(record.actor) end
    end
    state.countUntil = now + 250
    state.withinEight, state.withinTen = withinEight, withinTen
    return withinEight, withinTen
end

local function factionIntent(group, mode, threat)
    return {
        priority = 112, kind = "faction", factionId = group.id, mode = mode,
        humanThreat = threat,
    }
end

function Captivity.intentFor(actor, group, member, player, threat)
    if not group or group.archetype ~= "bandit_camp"
        or not SC.Factions.memberIsPresent(member) then return nil end
    if member.banditLeaving == true then return factionIntent(group, "bandit_departing") end
    if member.surrendered == true then return factionIntent(group, "bandit_surrender") end
    local state = stateFor(actor)
    local engagement = group.bandit and group.bandit.engagement
    if engagement ~= "attacking" and engagement ~= "grudge" then
        state.fleeing = nil
        return nil
    end
    if threat and threat.visible == true then
        local present = SC.Factions.presentCount(group)
        local health = U().nativeHealth(actor)
        local withinEight, withinTen = 0, 0
        if threat.distance and threat.distance <= 10 then
            withinEight, withinTen = partyNearby(actor, player, state)
        end
        if present == 1 and (health < 50 or withinEight >= 2) then
            return factionIntent(group, "bandit_surrender", threat)
        end
        if health < 35 or (present > 0 and withinTen >= 2 * present) then
            return factionIntent(group, "bandit_flee", threat)
        end
    end
    if state.fleeing then return factionIntent(group, "bandit_flee", threat) end
end

local function isWeapon(item)
    if not item then return false end
    if type(instanceof) == "function" and instanceof(item, "HandWeapon") then return true end
    return U().call(item, "getCategory") == "Weapon"
end

local function heldWeapons(actor)
    local primary, readPrimary = U().call(actor, "getPrimaryHandItem")
    local secondary, readSecondary = U().call(actor, "getSecondaryHandItem")
    return isWeapon(primary) and primary or nil, isWeapon(secondary) and secondary or nil,
        readPrimary and readSecondary
end

local function dropHeldWeapon(actor)
    local primary, secondary, available = heldWeapons(actor)
    if not available then return false, "bandit_hands_unavailable" end
    local item = primary or secondary
    if not item then return true end
    local square = U().squareOf(actor)
    local source = U().call(item, "getContainer") or U().inventory(actor)
    if not square or not source or not U().inventoryContains(source, item) then
        return false, "bandit_weapon_source_unavailable"
    end
    if primary == item then U().call(actor, "setPrimaryHandItem", nil) end
    if secondary == item then U().call(actor, "setSecondaryHandItem", nil) end
    local remainsPrimary, remainsSecondary = heldWeapons(actor)
    if remainsPrimary == item or remainsSecondary == item then
        if primary == item then U().call(actor, "setPrimaryHandItem", item) end
        if secondary == item then U().call(actor, "setSecondaryHandItem", item) end
        return false, "bandit_weapon_still_held"
    end
    local dropped, reason = U().dropItem(source, square, item)
    if not dropped then
        if U().inventoryContains(source, item) then
            if primary == item then U().call(actor, "setPrimaryHandItem", item) end
            if secondary == item then U().call(actor, "setSecondaryHandItem", item) end
        end
        return false, reason
    end
    if SC.Combat and type(SC.Combat.clearManualWeapon) == "function" then
        SC.Combat.clearManualWeapon(actor, item)
    end
    return true
end

local function clearSurrender(actor)
    if U().call(actor, "getVariableString", "emote") == "surrender" then
        U().call(actor, "setVariable", "EmotePlaying", false)
        U().call(actor, "clearVariable", "emote")
    end
end

local function surrender(actor, member)
    local state = stateFor(actor)
    if member.surrendered ~= true then
        member.surrendered = true
        state.fleeing, state.departureGoal = nil, nil
        if SC.Navigation and SC.Navigation.cancel then SC.Navigation.cancel(actor, "bandit_surrendered") end
        U().stop(actor)
    end
    local now = U().nowMs()
    if now < (state.surrenderRetryAt or 0) then return true, "bandit_surrendering" end
    state.surrenderRetryAt = now + 500
    local dropped, reason = dropHeldWeapon(actor)
    if not dropped then return true, reason end
    local primary, secondary = heldWeapons(actor)
    if primary or secondary then return true, "bandit_disarming" end
    if not state.surrenderSpoken then
        state.surrenderSpoken = true
        say(actor, "faction.bandit.surrender", "Easy. I give up.")
    end
    if U().call(actor, "getVariableString", "emote") == "surrender"
        and U().call(actor, "getVariableBoolean", "EmotePlaying") == true then
        return true, "bandit_surrendering"
    end
    return U().move(actor, "walk", { action = "hand_signal", emote = "surrender" })
end

local function routeBlocked(ok, reason)
    return not ok and type(reason) == "string" and (reason:find("path_blocked:", 1, true) == 1
        or reason:find("recovery_exhausted:", 1, true) == 1)
end

local function flee(actor, group, player, threat, fight)
    local state = stateFor(actor)
    if not state.fleeing then
        state.fleeing = true
        say(actor, "faction.bandit.flee", "I'm pulling back.")
    end
    local anchor = group.house and group.house.anchor
    if anchor and U().sameFloor(actor, anchor) and U().distance(actor, anchor) <= 3 then
        if fight and threat and threat.visible and threat.distance <= 3 then return fight() end
        U().stop(actor)
        return true, "bandit_holding_camp"
    end
    local square = anchor and U().gridSquare(anchor.x, anchor.y, anchor.z or 0)
    local nav = SC.Navigation
    if square and nav and nav.request then
        local request = { action = "bandit_flee", targetSquare = square, seekOpenEscape = true }
        if SC.FactionBehavior and SC.FactionBehavior.navigationIntent then
            request = SC.FactionBehavior.navigationIntent(group, request)
        end
        local ok, reason = nav.request(actor, square, "jog", request)
        if not routeBlocked(ok, reason) then return ok, reason end
    end
    if fight and threat and threat.visible and threat.distance <= 4 then return fight() end
    U().stop(actor)
    return true, "bandit_flee_route_blocked"
end

local function departureSquare(actor, player, rejected)
    local x, y, z = U().position(actor)
    local px, py = U().position(player)
    if not x or not px then return nil end
    local angle = 0
    if x ~= px or y ~= py then angle = math.atan2(y - py, x - px) end
    for _, turn in ipairs({ 0, -0.7, 0.7, -1.3, 1.3 }) do
        local stepX, stepY = math.cos(angle + turn), math.sin(angle + turn)
        local square = U().gridSquare(math.floor(x + 11 * stepX), math.floor(y + 11 * stepY), z or 0)
        if square and U().squareKey(square) ~= rejected and U().isSquareFree(square) then return square end
    end
end

local function walkAway(actor, player, action)
    local state = stateFor(actor)
    local nav = SC.Navigation
    if not player or not nav or not nav.request then return false, "bandit_departure_unavailable" end
    local square = state.departureGoal
    if square and U().distance(actor, square) <= 1.5 then
        square, state.departureGoal = nil, nil
    end
    local now = U().nowMs()
    if not square and now >= (state.departureRetryAt or 0) then
        state.departureRetryAt = now + 1000
        square = departureSquare(actor, player, state.departureRejected)
        state.departureGoal = square
    end
    if not square then return false, "bandit_departure_waiting" end
    local ok, reason = nav.request(actor, square, "walk", {
        action = action or "bandit_leave", targetSquare = square, seekOpenEscape = true,
    })
    if routeBlocked(ok, reason) then
        state.departureRejected = U().squareKey(square)
        state.departureGoal = nil
    end
    return ok, reason
end

-- Household refugees leave camp the same way.
Captivity.walkAway = walkAway

function Captivity.update(actor, group, member, player, intent, fight)
    if intent.mode == "bandit_surrender" then return surrender(actor, member) end
    if intent.mode == "bandit_flee" then return flee(actor, group, player, intent.humanThreat, fight) end
    if intent.mode == "bandit_departing" then return walkAway(actor, player) end
    return false, "unsupported_bandit_captivity_mode"
end

function Captivity.canResolve(player, group, member)
    if not player or not group or group.archetype ~= "bandit_camp"
        or not member or member.surrendered ~= true or member.banditLeaving == true
        or not SC.Factions.memberIsPresent(member) or SC.Factions.member(group, member.key) ~= member then
        return false, "bandit_surrender_unavailable"
    end
    local row = member.actorId and SC.Registry.byId(member.actorId)
    local actor = row and row.actor
    if not actor or row.factionId ~= group.id or row.recruited == true
        or not U().isValidActor(actor) then return false, "bandit_surrender_unavailable" end
    if not U().sameFloor(player, actor) or U().distance(player, actor) > 6
        or not U().canSee(player, actor) then return false, "bandit_surrender_out_of_reach" end
    local primary, secondary, available = heldWeapons(actor)
    if not available or primary or secondary then return false, "bandit_surrender_wait_disarm" end
    return true, actor
end

local function companionComment(player, topic, fallback)
    if not player or not SC.Registry or not SC.Registry.snapshot then return end
    local nearest, bestDistance
    for _, record in ipairs(SC.Registry.snapshot()) do
        local actor = record.actor
        if record.recruited == true and record.factionId == nil and actor ~= player
            and not (record.runtime and record.runtime.inactive)
            and U().isValidActor(actor) and U().sameFloor(player, actor) then
            local distance = U().distance(actor, player)
            if distance <= 12 and (not bestDistance or distance < bestDistance)
                and U().canSee(player, actor) then nearest, bestDistance = actor, distance end
        end
    end
    if nearest then say(nearest, topic, fallback) end
end

function Captivity.resolve(player, group, member, choice)
    local ready, actor = Captivity.canResolve(player, group, member)
    if not ready then return false, actor end
    if choice == "release" then
        member.banditLeaving, member.surrendered = true, nil
        clearSurrender(actor)
        companionComment(player, "faction.bandit.released", "Let's give them room to go.")
        return true, "bandit_released"
    elseif choice == "prisoner" then
        local hour = worldHour()
        if not hour then return false, "bandit_time_unavailable" end
        local accepted, detail = SC.Factions.takeBanditPrisoner(group.id, member.key, { takenHour = hour })
        if not accepted then return false, detail end
        clearSurrender(actor)
        companionComment(player, "faction.bandit.prisoner", "We'll see if they stick around.")
        return true, detail
    end
    return false, "invalid_bandit_surrender_choice"
end

function Captivity.onSurrenderedKilled(player, group, member)
    if group and member and member.surrendered == true then
        companionComment(player, "faction.bandit.prisoner_killed", "They'd already given up.")
    end
end

function Captivity.finishPrisonerDeparture(record)
    local actor = record and record.actor
    if not actor or record.recruited == true or record.factionId ~= nil
        or not Captivity.isPrisoner(record.formerBandit)
        or SC.Registry.byId(record.id) ~= record or not SC.Actor or not SC.Actor.remove then
        return false, "bandit_prisoner_departure_stale"
    end
    record.runtime = record.runtime or {}
    local runtime = record.runtime
    local pending = runtime.banditDepartureActor == actor
    if not pending then
        if runtime.inactive == true or not Captivity.isExpired(record.formerBandit) then
            return false, "bandit_prisoner_departure_stale"
        end
        local now = U().nowMs()
        if now < (runtime.banditDepartureRetryAt or 0) then return false, "bandit_departure_waiting" end
        runtime.banditDepartureRetryAt = now + 1000
        if SC.Persistence and SC.Persistence.captureRecord then
            local snapshot = SC.Persistence.captureRecord(record)
            if snapshot then runtime.lastStableSnapshot = snapshot end
        end
        runtime.banditDepartureActor = actor
    elseif runtime.inactive ~= true or runtime.removalPending ~= true then
        return false, "bandit_prisoner_departure_stale"
    end
    local removed, reason = SC.Actor.remove(actor)
    -- Retry only the ownership operation that actually entered native cleanup.
    -- A preflight rejection leaves the actor subject to ordinary visibility checks.
    if removed or runtime.inactive ~= true or runtime.removalPending ~= true then
        runtime.banditDepartureActor = nil
    end
    return removed, reason
end

function Captivity.updatePrisoner(actor, player, formerBandit)
    if not Captivity.isExpired(formerBandit) then
        U().stop(actor)
        return true, "bandit_prisoner_waiting"
    end
    if player and U().distance(actor, player) > 18 and not U().canSee(player, actor) then
        local id = U().idOf(actor)
        local record = id and SC.Registry.byId(id)
        if record and record.actor == actor then return Captivity.finishPrisonerDeparture(record) end
    end
    return walkAway(actor, player)
end

if SC.Lifecycle then
    SC.Lifecycle.on("bandit-prisoner-departure", "captivity", function(record)
        return Captivity.finishPrisonerDeparture(record)
    end)
end

SC.provideRole("detentionState", "BanditCaptivity")

return Captivity
