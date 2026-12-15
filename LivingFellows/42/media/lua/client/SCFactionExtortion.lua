-- SPDX-License-Identifier: MIT

local SC = LivingFellows
if not SC.Custody then require "SCCustody" end
local Custody = SC.Custody
local WorkChecks = SC.CustodyWorkChecks
local Extortion = {}
SC.FactionExtortion = Extortion

local INTERVAL = 72
local CAMP_RANGE = 150
local WITNESS_RANGE = 60
local TRIBUTE_LIMIT = 2
local activeStages = { travelling = true, meeting = true, fighting = true }
local pressureKinds = { food = true, ammunition = true }
local outcomes = { abstract = true, paid = true, empty = true, resisted = true }
local retryAt = setmetatable({}, { __mode = "k" })
local function U() return SC.GameplayUtil end

local function hour()
    local clock = type(getGameTime) == "function" and getGameTime()
    return tonumber(clock and U().call(clock, "getWorldAgeHours")) or 0
end

local function finiteHour(value)
    return SC.StableValue.isFinite(value) and value >= 0 and value <= 100000000
end

function Extortion.validate(home)
    local state = home.extortion
    if home.archetype ~= "barricaded_household" or type(state) ~= "table"
        or state.active ~= true or type(state.campId) ~= "string"
        or #state.campId < 8 or #state.campId > 96 or state.campId == home.id
        or (state.stage ~= "waiting" and not activeStages[state.stage])
        or not finiteHour(state.nextDueHour) then return false end
    if state.stage == "waiting" then
        if state.deadlineHour ~= nil or state.representativeKey ~= nil or state.tribute ~= nil then return false end
    elseif not finiteHour(state.deadlineHour) then return false end
    if state.stage == "meeting" or state.stage == "fighting" then
        if type(state.representativeKey) ~= "string" or #state.representativeKey > 96 then return false end
        if state.stage == "meeting" then
            if type(state.tribute) ~= "number" or state.tribute ~= math.floor(state.tribute)
                or state.tribute < 0 or state.tribute >= TRIBUTE_LIMIT then return false end
        elseif state.tribute ~= nil then return false end
        local representative
        for _, member in ipairs(home.members or {}) do
            if member.key == state.representativeKey then representative = member break end
        end
        if not representative then return false end
    elseif state.representativeKey ~= nil or state.tribute ~= nil then return false end
    return (state.pressure == nil or pressureKinds[state.pressure] == true)
        and (state.lastOutcome == nil or outcomes[state.lastOutcome] == true)
        and (state.fearPending == nil or type(state.fearPending) == "boolean")
end

local function currentCamp(home, state)
    local camp = state and SC.Factions.group(state.campId)
    if not SC.Factions.isActiveGroup(camp) or camp.archetype ~= "bandit_camp" then return nil end
    if U().distanceSq(home.house.anchor, camp.house.anchor) <= CAMP_RANGE * CAMP_RANGE then return camp end
end

local function nearestCamp(home)
    local closest, bestDistance
    for _, camp in ipairs(SC.Factions.list(false)) do
        if camp.archetype == "bandit_camp" and SC.Factions.isActiveGroup(camp) then
            local distance = U().distanceSq(home.house.anchor, camp.house.anchor)
            if distance <= CAMP_RANGE * CAMP_RANGE and (not bestDistance or distance < bestDistance
                or (distance == bestDistance and camp.id < closest.id)) then
                closest, bestDistance = camp, distance
            end
        end
    end
    return closest
end

local function actorFor(home, member)
    if not SC.Factions.memberIsPresent(member) or member.hibernated or member.householdLeaving
        or member.surrendered or member.banditLeaving or not member.actorId then return nil end
    local record = SC.Registry.byId(member.actorId)
    local actor = record and record.actor
    if actor and not U().isDead(actor) and U().squareOf(actor)
        and (not SC.FactionLife or not SC.FactionLife.canTrade or SC.FactionLife.canTrade(home, actor)) then
        return actor
    end
end

local function availableResidents(home)
    local representative, first, count
    count = 0
    for _, member in ipairs(home.members) do
        if actorFor(home, member) then
            count = count + 1
            if member.role == "leader" then representative = member end
            first = first or member
        end
    end
    return representative or first, count
end

local function say(actor, group, topic, context)
    if actor and SC.FactionBehavior and SC.FactionBehavior.sayExtortion then
        return SC.FactionBehavior.sayExtortion(actor, group, topic, { itemLabel = context }) == true
    end
    return false
end

local function pressureFor(home, state)
    return U().stableHash(home.id .. ":" .. tostring(math.floor(state.nextDueHour))) % 2 == 0
        and "food" or "ammunition"
end

function Extortion.resourcePressure(home)
    local state = home.extortion
    if not state or not state.active or not state.pressure then return nil end
    if currentCamp(home, state) then return state.pressure end
end

local function finish(home, camp, player, state, now, outcome)
    if camp and state.stage ~= "waiting" then
        SC.FactionCollection.finish(home, camp, player, state)
    end
    local periods = math.max(1, math.floor((now - state.nextDueHour) / INTERVAL) + 1)
    state.nextDueHour = state.nextDueHour + periods * INTERVAL
    state.stage, state.deadlineHour = "waiting", nil
    state.representativeKey, state.tribute = nil, nil
    state.lastOutcome = outcome
    state.fearPending = outcome == "abstract" or nil
    retryAt[home] = nil
    return true, "extortion_" .. outcome
end

local function setPressure(home, state)
    state.pressure = pressureFor(home, state)
    -- Name what the bandits take, as the next audit does, unless a real
    -- shortage is worse. The counted levels are left alone.
    local resources = home.life and home.life.resources
    if resources and resources.level ~= "Low" and resources.level ~= "Critical" then
        resources.shortage = state.pressure
    end
end

local function deadline(state, now, stage, hours)
    state.stage, state.deadlineHour = stage, now + hours
end

local function canFight(home, count)
    local primary = home.life and home.life.personality and home.life.personality.primary
    return count >= 2 and (primary == "Militarized" or primary == "Paranoid")
end

local function collectorMember(camp, member)
    local collection = SC.FactionCollection
    return member ~= nil and collection and collection.includes(camp, member)
        and SC.Factions.memberIsPresent(member) and not member.banditLeaving and not member.surrendered
end

function Extortion.raidOpponent(group, member)
    if not group or not member or not SC.Factions.isActiveGroup(group) then return nil end
    if group.archetype == "barricaded_household" then
        local state = group.extortion
        if state and state.stage == "fighting" and SC.Factions.memberIsPresent(member)
            and not member.householdLeaving then return currentCamp(group, state) end
    elseif group.archetype == "bandit_camp" and collectorMember(group, member) then
        local party = group.extortionCollection
        local home = party and SC.Factions.group(party.homeId)
        local state = home and home.extortion
        if SC.Factions.isActiveGroup(home) and state and state.campId == group.id
            and state.stage == "fighting" then return home end
    end
end

function Extortion.activeRaid(left, right, leftMember, rightMember)
    return left ~= nil and right ~= nil
        and Extortion.raidOpponent(left, leftMember) == right
        and Extortion.raidOpponent(right, rightMember) == left
end

function Extortion.householdIntent(actor, home, member)
    local state = home and home.extortion
    if not state or (state.stage ~= "meeting" and state.stage ~= "fighting") or not member or member.key ~= state.representativeKey
        or actorFor(home, member) ~= actor then return nil end
    local camp = currentCamp(home, state)
    if not camp then return nil end
    return { kind = "faction", mode = "extortion_handover", priority = 64, factionId = home.id,
        memberKey = member.key, campId = camp.id }
end

function Extortion.updateHouseholdActor(actor, player, home, intent)
    local state = home.extortion
    local camp = state and (state.stage == "meeting" or state.stage == "fighting") and currentCamp(home, state)
    if not camp or camp.id ~= intent.campId or state.representativeKey ~= intent.memberKey then
        return false, "extortion_handover_stale"
    end
    local point = SC.FactionCollection.meetingPoint(home, camp)
    if not point then return false, "extortion_meeting_point_missing" end
    local square = U().loadedSquare(point)
    if not square or not SC.Navigation then return false, "extortion_door_unloaded" end
    local collector = SC.FactionCollection.actor(camp, 1)
    if U().sameFloor(actor, point) and U().distance(actor, point) <= 1.25
        and U().directInteractionAccess(actor, square) == true
        and (not collector or U().canSee(actor, collector) == true) then
        if collector then U().call(actor, "faceThisObject", collector) end
        return true, "extortion_at_door"
    end
    local navigation = SC.Navigation
    local nav = { action = "extortion_handover", targetSquare = square }
    local behavior = SC.FactionBehavior
    if behavior and behavior.navigationIntent then nav = behavior.navigationIntent(home, nav) end
    if collector and navigation.interactionTargets and navigation.requestAny then
        local available = {}
        for _, option in ipairs(navigation.interactionTargets(actor, collector,
            { requireDirectAccess = true, avoidDoorThreshold = true, maximum = 8 })) do
            if not U().movingBlocker or not U().movingBlocker(option, actor) then
                available[#available + 1] = option
            end
        end
        if #available > 0 then
            nav.targetSquare, nav.target = nil, collector
            nav.movingTarget, nav.arrivalDistance = true, 0.8
            return navigation.requestAny(actor, available, "walk", nav)
        end
    end
    return navigation.request(actor, square, "walk", nav)
end

local function readStockData(item)
    return U().call(item, "hasModData") == true and U().modData(item)
end

Custody.define("extortion-stock", {
    { read = readStockData, steps = {
        { check = function(item) return U().call(item, "isFavorite") == true end },
        { name = "quest-item", variant = "truthy", fallback = WorkChecks.questItemTruthy },
        { name = "quest-reward", variant = "truthy", fallback = WorkChecks.questRewardTruthy },
        { name = "legacy-personal-item", fallback = WorkChecks.legacyPersonalMarked },
        { name = "trade-recovery", variant = "truthy", fallback = WorkChecks.tradeRecoveryTruthy },
    } },
})

local function eligibleStock(item, preference)
    if Custody.check("extortion-stock", item) then return nil end
    local category = SC.Trade.itemCategory(item)
    if (category == preference or pressureKinds[category])
        and SC.Trade.usableTollSupply(item, category) and U().modData(item) ~= nil then
        return category
    end
end

Extortion._eligibleStock = eligibleStock

local function moveTribute(home, camp, state, leader, collector, collectorMember)
    local stash = SC.HouseholdStash and SC.HouseholdStash.container(home)
    if not stash then return false, "empty" end
    if not SC.Trade or not SC.Trade.itemCategory or not SC.BanditToll
        or not SC.BanditToll.acceptCollectionCargo then return false, "blocked" end
    if SC.Trade.hasPendingFaction and (SC.Trade.hasPendingFaction(home.id)
        or SC.Trade.hasPendingFaction(camp.id)) then return false, "blocked" end
    local fallback
    for _, item in ipairs(U().inventoryItems(stash, 40)) do
        local kind = eligibleStock(item, state.pressure)
        if kind == state.pressure then
            fallback = item
            break
        elseif kind and not fallback then fallback = item end
    end
    if not fallback then return false, "empty" end
    local key = type(collectorMember) == "table" and collectorMember.key or collectorMember
    local accepted = SC.BanditToll.acceptCollectionCargo(camp, key, stash, fallback)
    if not accepted then return false, "blocked" end
    say(leader, home, "extortion_paid", U().itemName(fallback))
    say(collector, camp, "bandit_collection_paid", U().itemName(fallback))
    return true
end

local function advance(home, camp, player, state, now)
    local collection = SC.FactionCollection
    local status, reason = collection.update(home, camp, player, state)
    if status == "failed" or status == "returned" or now >= state.deadlineHour then
        local outcome = state.stage == "fighting" and "resisted" or state.tribute
            and state.tribute > 0 and "paid" or reason == "collection_player_left" and "abstract" or "empty"
        return finish(home, camp, player, state, now, outcome)
    end
    if state.stage == "fighting" then return false, "extortion_fighting" end
    if status ~= "arrived" then return false, "extortion_travelling" end
    if state.stage == "travelling" then
        local representative, count = availableResidents(home)
        if not representative then return false, "extortion_household_unavailable" end
        local actor = actorFor(home, representative)
        local collector = collection.actor(camp, 1)
        if canFight(home, count) then
            deadline(state, now, "fighting", 2)
            state.representativeKey = representative.key
            say(actor, home, "extortion_refused", camp.name)
            return true, "extortion_resisted"
        end
        deadline(state, now, "meeting", 1)
        state.representativeKey, state.tribute = representative.key, 0
        say(actor, home, "extortion_due", state.pressure)
        say(collector, camp, "bandit_collection", state.pressure)
        return true, "extortion_meeting"
    end
    local representative = SC.Factions.member(home, state.representativeKey)
    local leader = actorFor(home, representative)
    local collector, member = collection.actor(camp, 1)
    if not leader or not collector or not U().sameFloor(leader, collector)
        or U().distance(leader, collector) > 2.35 or U().canSee(leader, collector) ~= true then
        return false, "extortion_waiting_at_door"
    end
    local transferred, reason = moveTribute(home, camp, state, leader, collector, member)
    if transferred then state.tribute = state.tribute + 1 end
    if state.tribute >= TRIBUTE_LIMIT or reason == "empty" then
        return finish(home, camp, player, state, now, state.tribute > 0 and "paid" or "empty")
    end
    return transferred, transferred and "extortion_tribute_carried" or "extortion_tribute_blocked"
end

function Extortion.pulse(home, player, current)
    local collection = SC.FactionCollection
    if not player or not collection or not SC.Factions.isActiveGroup(home)
        or home.archetype ~= "barricaded_household" then return false, "extortion_unavailable" end
    local now = hour()
    local state = home.extortion
    local camp = currentCamp(home, state)
    local distance = U().distanceSq(player, home.house.anchor)
    if state and not camp then
        local previous = SC.Factions.group(state.campId)
        if previous then collection.finish(home, previous, player, state) end
        home.extortion, retryAt[home] = nil, nil
        if home.life and home.life.resources then home.life.resources.lastAuditHour = nil end
        local member = distance <= 12 * 12 and availableResidents(home)
        if member then say(actorFor(home, member), home, "extortion_released", previous and previous.name) end
        state = nil
    end
    if not state then
        camp = nearestCamp(home)
        if not camp then return false, "extortion_no_camp" end
        state = { active = true, campId = camp.id, stage = "waiting", nextDueHour = now + INTERVAL }
        home.extortion = state
    end
    if state.stage ~= "waiting" then return advance(home, camp, player, state, now) end
    if state.fearPending and distance <= 12 * 12 then
        local member = availableResidents(home)
        -- Keep the warning until someone in earshot has actually said it.
        if member and say(actorFor(home, member), home, "extortion_afraid", camp.name) then
            state.fearPending = nil
        end
    end
    if now < state.nextDueHour then return false, "extortion_waiting" end
    if distance > WITNESS_RANGE * WITNESS_RANGE then
        setPressure(home, state)
        return finish(home, camp, player, state, now, "abstract")
    end
    local clock = current or U().nowMs()
    if clock < (retryAt[home] or 0) or not U().loadedSquare(home.house.anchor) then
        return false, "extortion_awaiting_loaded_house"
    end
    local started, reason = collection.start(home, camp, player, state)
    if not started then
        retryAt[home] = clock + 5000
        return false, reason
    end
    setPressure(home, state)
    deadline(state, now, "travelling", 4)
    return true, "extortion_collection_started"
end

return Extortion
