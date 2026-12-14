-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Raids = {}
SC.BanditRaids = Raids

local CAMP_RANGE = 100
local PLAYER_MARGIN = 30
local COOLDOWN_HOURS = 120
local RETRY_MS = 5000
local NIGHT_START_HOUR = 23
local NIGHT_HOURS = 5
local MAX_POSTPONEMENTS = 3
local START_LINE_MARGIN = 8
local attempts = setmetatable({}, { __mode = "k" })
local lookoutTicks = setmetatable({}, { __mode = "k" })
local function U() return SC.GameplayUtil end

local function clock()
    local game = type(getGameTime) == "function" and getGameTime()
    local hour = game and U().call(game, "getWorldAgeHours")
    local dayTime = game and U().call(game, "getTimeOfDay")
    return tonumber(hour), tonumber(dayTime)
end

local function bounded(value, min, max)
    return SC.StableValue.isFinite(value) and value >= min and value <= max
end

local function validBaseId(value)
    return type(value) == "string" and #value > 0 and #value <= 128
end

function Raids.validate(camp)
    local bandit = camp.bandit
    if type(bandit) ~= "table" then return false end
    local scout, raid, party = bandit.scout, bandit.raid, camp.nightParty
    if scout ~= nil then
        if type(scout) ~= "table" or not validBaseId(scout.baseId)
            or (scout.phase ~= "approach" and scout.phase ~= "observe")
            or not bounded(scout.startedHour, 0, 100000000)
            or not bounded(scout.remainingMs, 0, 90000)
            or (scout.warned ~= nil and type(scout.warned) ~= "boolean")
            or type(party) ~= "table" or party.kind ~= "scout" or party.baseId ~= scout.baseId
            or party.phase ~= (scout.phase == "approach" and "outbound" or "active") then return false end
    end
    if type(party) == "table" and party.phase ~= "returning" then
        if party.kind == "scout" and scout == nil then return false end
        if party.kind == "raid" and (type(raid) ~= "table"
            or (raid.phase ~= "staging" and raid.phase ~= "active")) then return false end
    end
    if raid == nil then return true end
    if type(raid) ~= "table"
        or (raid.lastRaidHour ~= nil and not bounded(raid.lastRaidHour, 0, 100000000))
        or (raid.retryScoutHour ~= nil and not bounded(raid.retryScoutHour, 0, 100000000)) then return false end
    if raid.phase == nil then
        return raid.baseId == nil and raid.nightHour == nil and raid.postponed == nil and raid.announcedStart == nil
    end
    if raid.phase == "staging" or raid.phase == "active" then
        if type(party) ~= "table" or party.kind ~= "raid" or party.baseId ~= raid.baseId
            or party.phase ~= (raid.phase == "staging" and "outbound" or "active") then return false end
    end
    return (raid.phase == "waiting" or raid.phase == "staging" or raid.phase == "active")
        and scout == nil and validBaseId(raid.baseId)
        and bounded(raid.nightHour, 0, 100000000)
        and bounded(raid.postponed, 0, MAX_POSTPONEMENTS)
        and raid.postponed == math.floor(raid.postponed)
        and (raid.announcedStart == nil or (raid.phase == "active" and raid.announcedStart == true))
        and (raid.phase ~= "active" or raid.lastRaidHour ~= nil)
end

function Raids.distanceToBase(player, base)
    local x, y = U().position(player)
    if not x or not y or not base then return math.huge end
    local nearest = math.huge
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "area" and zone.x1 and zone.x2 and zone.y1 and zone.y2 then
            local dx = math.max(zone.x1 - x, x - zone.x2, 0)
            local dy = math.max(zone.y1 - y, y - zone.y2, 0)
            nearest = math.min(nearest, dx * dx + dy * dy)
        end
    end
    if nearest < math.huge then return math.sqrt(nearest) end
    return U().distance(player, base.core)
end

local function nightTime(timeOfDay)
    return timeOfDay and (timeOfDay >= NIGHT_START_HOUR or timeOfDay < 4)
end

local function recentAlert()
    local alert = SC.BaseAlert and SC.BaseAlert.peek and SC.BaseAlert.peek()
    return alert and alert.level == "fall_back"
end

local function baseFor(camp)
    local base = SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active()
    if base and base.core and camp.house and camp.house.anchor
        and U().distanceSq(base.core, camp.house.anchor) <= CAMP_RANGE * CAMP_RANGE then return base end
end

local function substantial(camp)
    local count = 0
    for _, member in ipairs(camp.members) do
        if SC.Factions.memberIsPresent(member) and not member.surrendered and not member.banditLeaving then
            count = count + 1
        end
    end
    return count
end

local function raidStock(camp)
    local party = camp.nightParty
    return party and party.loot and tonumber(party.loot.count) or 0
end

function Raids.mayRaid(camp, base, player)
    local raid = camp and camp.bandit and camp.bandit.raid
    local party = camp and camp.nightParty
    if not raid or raid.phase ~= "active" or not party or party.kind ~= "raid"
        or party.phase ~= "active" or not base or raid.baseId ~= base.id or party.baseId ~= base.id
        or not SC.Factions.isActiveGroup(camp) then return false end
    local now, dayTime = clock()
    return now ~= nil and nightTime(dayTime) and now >= raid.nightHour
        and now < raid.nightHour + NIGHT_HOURS and Raids.distanceToBase(player, base) <= PLAYER_MARGIN
end

-- The start lines are spoken on the way in ("I can see the fence from here"),
-- so only a raider still well outside the camp may say one. Once they are at
-- the fence the moment has passed and the line is dropped.
local function sayRaid(camp, player, kind, base)
    if not SC.BaseAlert or not SC.BaseAlert.sayRaid then return false end
    local speaker, nearest
    for index = 1, #(camp.nightParty and camp.nightParty.members or {}) do
        local actor = SC.BanditRaidParty.actorAt(camp, index)
        local distance = actor and U().distanceSq(actor, player)
        if distance and kind == "start" and (not base or Raids.distanceToBase(actor, base) <= START_LINE_MARGIN) then
            distance = nil
        end
        if distance and (not nearest or distance < nearest) then speaker, nearest = actor, distance end
    end
    return speaker ~= nil and SC.BaseAlert.sayRaid(speaker, player, kind) == true
end

local function resetRaid(raid)
    raid.baseId, raid.nightHour, raid.phase, raid.postponed, raid.announcedStart = nil, nil, nil, nil, nil
end

local function endRaid(camp, player, now, phase, reason)
    local raid = camp.bandit.raid
    if phase == "active" then
        local stock = raidStock(camp)
        U().diagnostic("bandit-raid", nil,
            "camp=" .. camp.id .. " withdraw=" .. reason .. " loot=" .. tostring(stock))
        sayRaid(camp, player, "retreat")
        if stock > 0 and SC.BanditEncounter and SC.BanditEncounter.raidGrudge then
            SC.BanditEncounter.raidGrudge(camp, now)
        end
    end
    SC.BanditRaidParty.withdraw(camp)
    resetRaid(raid)
    raid.retryScoutHour = now + COOLDOWN_HOURS
    return true, "bandit_raid_ended"
end

local function noLongerSafe(camp, base, player)
    local party = camp.nightParty
    local alarm = SC.BaseAlert
    for index, row in ipairs(party.members) do
        local actor, member = SC.BanditRaidParty.actorAt(camp, index)
        -- A raider down or badly hurt turns the whole raid for home.
        if not member or not SC.Factions.memberIsPresent(member) or member.surrendered or member.banditLeaving
            or (actor and (U().isDead(actor) or U().call(actor, "isOnFloor") == true
                or SC.BanditRaidParty.badlyHurt and SC.BanditRaidParty.badlyHurt(actor))) then
            return true
        end
        if actor and alarm and alarm.raidDefendersVisible
            and alarm.raidDefendersVisible(base, actor, player, 2) >= 2 then return true end
    end
    return false
end

local function processRaid(camp, base, player, now, dayTime, current)
    local raid = camp.bandit.raid
    if not base or raid.baseId ~= base.id then
        return endRaid(camp, player, now, raid.phase, "base_changed")
    end
    local party = SC.BanditRaidParty
    if raid.phase == "active" then
        if not Raids.mayRaid(camp, base, player) then
            return endRaid(camp, player, now, "active", "raid_window_closed")
        end
        if noLongerSafe(camp, base, player) then
            return endRaid(camp, player, now, "active", "unsafe")
        end
        if SC.BanditRaidLoot and SC.BanditRaidLoot.finished(camp) then
            return endRaid(camp, player, now, "active", "loot_complete")
        end
        local status = party.update(camp, base, player)
        if status == "failed" or status == "returned" then
            return endRaid(camp, player, now, "active", status)
        end
        if not raid.announcedStart and sayRaid(camp, player, "start", base) then raid.announcedStart = true end
        return false, "bandit_raid_searching"
    end
    local blocked = Raids.distanceToBase(player, base) > PLAYER_MARGIN or recentAlert()
    local missed = now >= raid.nightHour + NIGHT_HOURS
        and math.floor((now - raid.nightHour - NIGHT_HOURS) / 24) + 1 or 0
    if raid.phase == "staging" and blocked then missed = math.max(missed, 1) end
    if missed > 0 then
        if raid.postponed + missed > MAX_POSTPONEMENTS then return endRaid(camp, player, now, raid.phase) end
        if raid.phase == "staging" then party.withdraw(camp) end
        raid.phase, raid.nightHour, raid.postponed = "waiting", raid.nightHour + 24 * missed, raid.postponed + missed
        return true, "bandit_raid_postponed"
    end
    if now < raid.nightHour or not nightTime(dayTime) then return false, "bandit_raid_waiting" end
    if blocked then return false, "bandit_raid_player_away_or_alarm" end
    if raid.phase == "staging" then
        local status = party.update(camp, base, player)
        if status == "arrived" and party.activate(camp) then
            raid.phase, raid.lastRaidHour = "active", now
            if sayRaid(camp, player, "start", base) then raid.announcedStart = true end
            return true, "bandit_raid_active"
        end
        if status == "failed" or status == "returned" then return endRaid(camp, player, now, raid.phase) end
        return false, "bandit_raid_staging"
    end
    if camp.nightParty or current < (attempts[camp] or 0) then return false, "bandit_raid_party_busy" end
    local count = math.min(substantial(camp), 3)
    if count < 2 then return endRaid(camp, player, now, raid.phase) end
    local accepted, reason = party.start(camp, base, player, "raid", count)
    if not accepted and count == 3 and reason == "night_party_actor_cap" then
        accepted, reason = party.start(camp, base, player, "raid", 2)
    end
    attempts[camp] = current + RETRY_MS
    if accepted then raid.phase = "staging" end
    return accepted, reason
end

local function processScout(camp, base, player, now, dayTime, current)
    local bandit, party = camp.bandit, SC.BanditRaidParty
    local scout = bandit.scout
    local function clear()
        party.withdraw(camp)
        bandit.scout = nil
    end
    if not base or base.id ~= scout.baseId or now - scout.startedHour > 4 then
        clear()
        bandit.raid.retryScoutHour = now + 12
        return false, "bandit_scout_ended"
    end
    local status = party.update(camp, base, player)
    if status == "failed" or status == "returned" then
        clear()
        bandit.raid.retryScoutHour = now + 12
        return false, "bandit_scout_unavailable"
    end
    if scout.phase == "approach" then
        if status ~= "arrived" or not party.activate(camp) then return false, "bandit_scout_approaching" end
        scout.phase = "observe"
        lookoutTicks[scout] = current
    end
    local actor = party.actorAt(camp, 1)
    local elapsed = math.max(0, math.min(5000, current - (lookoutTicks[scout] or current)))
    lookoutTicks[scout] = current
    if not actor or U().isDead(actor) or not party.isAtLookout(camp) then
        return false, "bandit_scout_waiting"
    end
    if not scout.warned and SC.BaseAlert and SC.BaseAlert.warnScout
        and SC.BaseAlert.warnScout(base, actor, player) then scout.warned = true end
    if type(getGameSpeed) == "function" and getGameSpeed() == 0 then elapsed = 0 end
    scout.remainingMs = math.max(0, scout.remainingMs - elapsed)
    if scout.remainingMs > 0 then return false, "bandit_scout_watching" end
    clear()
    local raid = bandit.raid
    local lateNight = U().stableHash(camp.id .. ":" .. tostring(math.floor(now / 24))) % 2
    raid.baseId, raid.phase, raid.postponed = base.id, "waiting", 0
    raid.nightHour = now + (NIGHT_START_HOUR - dayTime) % 24 + 24 * lateNight
    return true, "bandit_scout_finished"
end

function Raids.pulse(camp, player, current)
    local party = SC.BanditRaidParty
    if not party or not camp or not camp.bandit or not player then return false, "bandit_raid_unavailable" end
    if not SC.Factions.isActiveGroup(camp) then
        if camp.nightParty then
            party.withdraw(camp)
            party.update(camp, nil, player)
        end
        camp.bandit.scout = nil
        if camp.bandit.raid then resetRaid(camp.bandit.raid) end
        return false, "bandit_camp_inactive"
    end
    local now, dayTime = clock()
    if now == nil or dayTime == nil then return false, "bandit_raid_clock_missing" end
    current = current or U().nowMs()
    local bandit, base = camp.bandit, baseFor(camp)
    local raid = bandit.raid
    if camp.nightParty and camp.nightParty.phase == "returning" then party.update(camp, base, player) end
    if bandit.scout then return processScout(camp, base, player, now, dayTime, current) end
    if raid and raid.phase then return processRaid(camp, base, player, now, dayTime, current) end
    if not base or now < 240 or dayTime < 6 or dayTime >= 18 or camp.nightParty
        or (raid and (now < (raid.retryScoutHour or 0) or now < (raid.lastRaidHour or -120) + COOLDOWN_HOURS))
        or recentAlert()
        or current < (attempts[camp] or 0) or substantial(camp) < 2 then return false, "bandit_scout_not_due" end
    attempts[camp] = current + RETRY_MS
    local accepted, reason = party.start(camp, base, player, "scout", 1)
    if not accepted then return false, reason end
    bandit.raid = raid or {}
    bandit.scout = { baseId = base.id, phase = "approach", startedHour = now,
        remainingMs = 60000 + U().stableHash(camp.id .. ":watch:" .. tostring(math.floor(now))) % 30001 }
    return true, "bandit_scout_started"
end

return Raids
