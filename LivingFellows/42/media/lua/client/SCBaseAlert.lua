-- SPDX-License-Identifier: MIT
-- The camp alarm. A resident who sees danger at the camp raises it, and the
-- word spreads only as far as a voice carries: walls and floors muffle a call,
-- a sleeper wakes only to a shout, and nobody learns of it by magic. Those who
-- answer gather beside the resident who saw the danger; the rest stand to.
-- One alert per camp, rebuilt from fresh sightings, with a deadline on every
-- wait. Senses, combat and navigation stay authoritative; this only decides
-- who knows, who goes and where.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.BaseAlert = SC.BaseAlert or {}
local Alert = SC.BaseAlert

local LEVELS = { contact = 1, stand_to = 2, fall_back = 3 }
local HUMAN_FALL_BACK_COUNT = 3
local HUMAN_OBSERVATION_MS = 400
local SCOUT_SIGHT_RADIUS = 45
local alert
local serial = 0
-- Per resident, kept across alerts: when it was last woken by one, how long
-- it stays groggy, and when it last spoke for the alarm.
local memory = {}
local Voice = {}

local function U() return SC.GameplayUtil end
local function cfg(key, fallback)
    local value = U().config(key)
    if value == nil then return fallback end
    return value
end
local function now() return U().nowMs() end
local function idOf(actor) return actor and U().idOf(actor) or nil end
local function memoryFor(id)
    local entry = memory[id]
    if not entry then
        entry = {}
        memory[id] = entry
    end
    return entry
end
local function position(value)
    local x, y, z = U().position(value)
    if x == nil or y == nil then return nil end
    return x, y, z or 0
end
local function floorOf(z) return math.floor(tonumber(z) or 0) end

-- Horizontal distance from a point to the camp's own floor rectangles. A
-- zombie on another floor is never "at the camp" for this purpose.
local function distanceToCamp(base, x, y, z)
    local best = math.huge
    local floor = floorOf(z)
    for _, zone in ipairs(base and base.zones or {}) do
        if zone.kind == "area" and floorOf(zone.z) == floor then
            local dx = x < zone.x1 and zone.x1 - x or x > zone.x2 + 1 and x - zone.x2 - 1 or 0
            local dy = y < zone.y1 and zone.y1 - y or y > zone.y2 + 1 and y - zone.y2 - 1 or 0
            local distance = math.sqrt(dx * dx + dy * dy)
            if distance < best then best = distance end
        end
    end
    return best
end
Alert._distanceToCampForTests = distanceToCamp

-- What this resident's own eyes report, graded. Only visible, live contacts
-- reach snapshot.threats, so hearing alone never raises the alarm.
local function assess(base, snapshot, humans)
    local threats = type(snapshot) == "table" and snapshot.threats or nil
    threats = type(threats) == "table" and threats or {}
    local humanCount = humans and humans.count or 0
    local margin = tonumber(cfg("baseAlertContactMargin", 8)) or 8
    local count, inside, breach = 0, 0, false
    local nearest, nearestDistance
    for index = 1, math.min(#threats, 32) do
        local threat = threats[index]
        local tx, ty, tz = tonumber(threat and threat.x), tonumber(threat and threat.y),
            tonumber(threat and threat.z) or 0
        if tx and ty then
            local distance = distanceToCamp(base, tx, ty, tz)
            if distance <= margin then
                count = count + 1
                if distance <= 0 then inside = inside + 1 end
                if threat.breaching == true then breach = true end
                if not nearestDistance or distance < nearestDistance then
                    nearest, nearestDistance = threat, distance
                end
            end
        end
    end
    if count == 0 and humanCount == 0 then return nil end
    local level = "contact"
    if humanCount >= HUMAN_FALL_BACK_COUNT
        or count >= (tonumber(cfg("baseAlertFallBackCount", 8)) or 8) then
        level = "fall_back"
    elseif humanCount > 0 or count >= (tonumber(cfg("baseAlertStandToCount", 3)) or 3)
        or inside > 0 or breach
        or (tonumber(snapshot and snapshot.immediateCount) or 0) > 0 then
        level = "stand_to"
    end
    local kind = "walker"
    if humanCount > 0 then
        kind = count > 0 and "mixed" or "human"
        if not nearest or humanCount >= HUMAN_FALL_BACK_COUNT
            or humans.distance < nearestDistance then nearest = humans.nearest end
    end
    return level, {
        x = tonumber(nearest.x), y = tonumber(nearest.y), z = tonumber(nearest.z) or 0,
        count = count + humanCount, inside = inside, breach = breach,
        kind = kind, humanCount = humanCount, walkerCount = count,
    }
end
Alert._assessForTests = assess

local function sleeping(actor)
    local state = SC.Downtime and type(SC.Downtime.peek) == "function"
        and SC.Downtime.peek(actor) or nil
    local active = type(state) == "table" and state.active or nil
    if type(active) == "table" and active.kind == "rest_bed"
        and active.sleepStarted == true then return true end
    return select(1, U().call(actor, "isAsleep")) == true
end

local function hasTrait(actor, name)
    if not CharacterTrait then return false end
    local ok, trait = pcall(function() return CharacterTrait[name] end)
    return ok and trait ~= nil and select(1, U().call(actor, "hasTrait", trait)) == true
end

local function hearing(actor)
    if hasTrait(actor, "DEAF") then return 0 end
    if hasTrait(actor, "HARD_OF_HEARING") then return 0.5 end
    if hasTrait(actor, "KEEN_HEARING") then return 1.5 end
    return 1
end

local function buildingOf(actor)
    local square = U().squareOf(actor)
    if not square then return false end
    return select(1, U().call(square, "getBuilding")) or false
end

-- Each wall between two people halves how far a voice carries, as does each
-- floor between them and being asleep. A deaf resident hears nothing.
local function audible(source, listener, radius, asleep)
    local sx, sy, sz = position(source)
    local lx, ly, lz = position(listener)
    if not sx or not lx then return false end
    local reach = radius * hearing(listener)
    if reach <= 0 then return false end
    local floors = math.abs(floorOf(sz) - floorOf(lz))
    reach = reach * (0.5 ^ floors)
    local sourceBuilding, listenerBuilding = buildingOf(source), buildingOf(listener)
    if sourceBuilding ~= listenerBuilding then
        reach = reach * 0.5
        if sourceBuilding and listenerBuilding then reach = reach * 0.5 end
    end
    if asleep then reach = reach * (tonumber(cfg("baseAlertSleepHearing", 0.5)) or 0.5) end
    local dx, dy = sx - lx, sy - ly
    return dx * dx + dy * dy <= reach * reach
end
Alert._audibleForTests = audible

-- Where, as the caller sees it: "on the north side", "on the southwest
-- side", or "right here" when it is on top of them.
local function direction(fromX, fromY, toX, toY)
    if not (fromX and fromY and toX and toY) then return "right here" end
    local dx, dy = toX - fromX, toY - fromY
    local horizontal = math.abs(dx) >= 1.5 and (dx > 0 and "east" or "west") or nil
    local vertical = math.abs(dy) >= 1.5 and (dy > 0 and "south" or "north") or nil
    local side = horizontal and vertical and vertical .. horizontal or horizontal or vertical
    return side and ("on the " .. side .. " side") or "right here"
end
Alert._directionForTests = direction

local function countWord(count)
    count = tonumber(count) or 1
    if count <= 1 then return "one" end
    if count == 2 then return "two" end
    if count <= 4 then return "three or four" end
    if count <= 7 then return "a handful" end
    return "a whole crowd"
end

local function residents()
    local result = {}
    if not SC.BaseLife or type(SC.BaseLife.dutyResidentIds) ~= "function" then return result end
    for _, id in ipairs(SC.BaseLife.dutyResidentIds()) do
        local actor = U().resolveActor(id)
        if actor and U().isValidActor(actor) and not U().isDead(actor) then
            result[#result + 1] = { id = id, actor = actor }
        end
        if #result >= 16 then break end
    end
    return result
end

local function recordIsPresent(record)
    return record and record.actor
        and not (type(record.runtime) == "table" and record.runtime.inactive == true)
end

local function registrySnapshot()
    local registry = SC.Registry
    return registry and type(registry.snapshot) == "function" and registry.snapshot() or {}
end

local function visualRange(observer, target, radius)
    if observer == target or not U().isValidActor(observer) or not U().isValidActor(target)
        or not U().canSee then return false end
    local ox, oy, oz = position(observer)
    local tx, ty, tz = position(target)
    return ox ~= nil and tx ~= nil and floorOf(oz) == floorOf(tz)
        and (ox - tx)^2 + (oy - ty)^2 <= radius^2 and U().canSee(observer, target) == true
end

local function isRecruited(record)
    return recordIsPresent(record) and record.recruited == true and record.factionId == nil
end

local function humanContacts(base, observer, player, snapshot, current)
    -- Decision already checked human contacts. Most camp ticks have none.
    local first = type(snapshot) == "table" and snapshot.humanThreat or nil
    local factions = SC.Factions
    local id = idOf(observer)
    if not id or type(first) ~= "table" or first.visible ~= true or not first.actor
        or not factions or not factions.isHostileBetween then return nil end
    local entry = memoryFor(id)
    local cached = entry.humanSight
    if cached and cached.baseId == base.id and cached.first == first.actor
        and current >= cached.at and current - cached.at < HUMAN_OBSERVATION_MS then
        return cached.result
    end
    local margin = tonumber(cfg("baseAlertContactMargin", 8)) or 8
    local sight = tonumber(cfg("banditFactionAwarenessRadius", 24)) or 24
    local seen, count, nearest, bestDistance = {}, 0, nil, math.huge
    local function consider(actor)
        if not actor or actor == observer or actor == player or seen[actor] then return end
        seen[actor] = true
        local x, y, z = position(actor)
        if not x then return end
        local distance = distanceToCamp(base, x, y, z)
        if distance <= margin and not (U().isZombie and U().isZombie(actor))
            and factions.isHostileBetween(observer, actor, player) == true
            and visualRange(observer, actor, sight) then
            count = count + 1
            if distance < bestDistance then
                nearest, bestDistance = { x = x, y = y, z = z }, distance
            end
        end
    end
    consider(first.actor)
    for _, record in ipairs(registrySnapshot()) do
        if count >= HUMAN_FALL_BACK_COUNT then break end
        if recordIsPresent(record) then consider(record.actor) end
    end
    local result = count > 0 and { count = count, nearest = nearest, distance = bestDistance } or nil
    entry.humanSight = { at = current, baseId = base.id, first = first.actor, result = result }
    return result
end

local function readyCompanion(actor)
    return U().isValidActor(actor) and not sleeping(actor)
        and not (SC.Medical and SC.Medical.isDowned and SC.Medical.isDowned(actor))
end

function Alert.raidDefendersVisible(base, observer, player, limit)
    if not base or not U().isValidActor(observer) then return 0 end
    limit = math.max(1, math.min(16, math.floor(tonumber(limit) or 2)))
    local margin = tonumber(cfg("baseAlertContactMargin", 8)) or 8
    local radius = tonumber(cfg("banditFactionAwarenessRadius", 24)) or 24
    local seen, count = {}, 0
    local function consider(actor)
        if not actor or seen[actor] or not readyCompanion(actor) then return end
        seen[actor] = true
        local x, y, z = position(actor)
        if x and distanceToCamp(base, x, y, z) <= margin and visualRange(observer, actor, radius) then
            count = count + 1
        end
    end
    consider(player)
    for _, record in ipairs(registrySnapshot()) do
        if count >= limit then break end
        if isRecruited(record) then consider(record.actor) end
    end
    return count
end

-- An alarm call itself always gets out (force); acknowledgements and the
-- like wait four seconds between lines from the same resident.
local function speak(actor, topic, arguments, fallback, force)
    local id = idOf(actor)
    if not actor or not id then return false end
    local entry = memoryFor(id)
    local current = now()
    if force ~= true and current - (entry.spokeAt or -math.huge) < 4000 then return false end
    local spoken = false
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        spoken = SC.Dialogue.say(actor, topic, nil, arguments,
            { fallback = fallback }) == true
    elseif fallback then
        spoken = U().say(actor, fallback) == true
    end
    if spoken then entry.spokeAt = current end
    return spoken
end

function Alert.warnScout(base, scout, player)
    if not base or not U().isValidActor(scout) then return false end
    local x, y = position(scout)
    if not x then return false end
    local listenerAsleep = player and sleeping(player)
    local playerSaw = not listenerAsleep and visualRange(player, scout, SCOUT_SIGHT_RADIUS)
    local hear = tonumber(cfg("baseAlertShoutRadius", 20)) or 20
    local px, py = position(player)
    local best, bestScore
    for _, record in ipairs(registrySnapshot()) do
        if isRecruited(record) then
            local actor = record.actor
            if actor ~= player and actor ~= scout and readyCompanion(actor) then
                local ownSight = visualRange(actor, scout, SCOUT_SIGHT_RADIUS)
                local withinEarshot = player and audible(actor, player, hear, listenerAsleep)
                if ownSight or playerSaw and withinEarshot then
                    local ax, ay = position(actor)
                    local distance = px and (ax - px)^2 + (ay - py)^2 or 0
                    local score = distance + (ownSight and 0 or hear^2)
                    if not bestScore or score < bestScore then
                        best, bestScore = actor, score
                    end
                end
            end
        end
    end
    if not best then return false end
    local cx, cy = position(base.core or best)
    local side = direction(cx, cy, x, y)
    return speak(best, "camp_alert.scout", { side },
        "Someone's watching the camp " .. side .. ".", true)
end

function Alert.sayRaid(actor, player, kind)
    if kind ~= "start" and kind ~= "retreat" then return false end
    if not readyCompanion(actor) or not player
        or not audible(actor, player, tonumber(cfg("baseAlertShoutRadius", 20)) or 20, sleeping(player)) then
        return false
    end
    return speak(actor, "faction.bandit.raid_" .. kind, nil,
        kind == "start" and "Keep low. Here we go." or "Time to go. Back the way we came.", true)
end

function Voice.world()
    if SC.Dialogue and type(SC.Dialogue.worldState) == "function" then return SC.Dialogue.worldState() end
end
function Voice.available(topic, fallback)
    return SC.Dialogue and SC.Dialogue.has and SC.Dialogue.has(topic) and topic or fallback
end
function Voice.callTopic(level)
    if alert.threat.kind == "human" or alert.threat.kind == "mixed" then
        return "camp_alert." .. alert.threat.kind .. "." .. level
    end
    local regular = "camp_alert." .. level
    if level == "fall_back" then return regular end
    local hour, _, rain, fog, age = Voice.world()
    local last = Alert.lastCleared
    if last and last.reason == "clear" and last.baseId == alert.baseId
        and type(age) == "number" and type(last.hour) == "number"
        and age >= last.hour and age - last.hour <= 1 then
        return Voice.available("camp_alert.again", regular)
    end
    if type(hour) == "number" and (hour >= 21 or hour < 5) then
        return Voice.available("camp_alert.night." .. level, regular)
    end
    if level == "contact" and ((tonumber(fog) or 0) >= 0.5 or (tonumber(rain) or 0) >= 0.7) then
        return Voice.available("camp_alert.blind", regular)
    end
    return regular
end
function Voice.wounds(actor)
    if not SC.Medical or type(SC.Medical.assessCached) ~= "function" then return nil end
    local ok, value = pcall(SC.Medical.assessCached, actor, nil, 1000)
    if not ok or type(value) ~= "table" then return nil end
    return { actor = actor, wounds = tonumber(value.woundCount) or 0,
        bites = tonumber(value.bites) or 0, bleeding = tonumber(value.bleedingCount) or 0 }
end
function Voice.hurt(patient, entries, current)
    if current - (alert.hurtCalledAt or -math.huge) < 4000 then return false end
    local px, py, pz = position(patient)
    if not px then return false end
    local topic = Voice.available("camp_alert.hurt", "camp_alert." .. alert.level)
    for _, entry in ipairs(entries) do
        -- Seeing the wound is enough to call for help. An ordinary alarm
        -- fallback still needs a witness who actually heard that alarm.
        if entry.actor ~= patient and (topic == "camp_alert.hurt"
            or entry.id == alert.spotterId or alert.told[entry.id])
            and not sleeping(entry.actor) then
            local x, y, z = position(entry.actor)
            if x and floorOf(z) == floorOf(pz) and (x-px)^2+(y-py)^2 <= 100
                and U().canSee and U().canSee(entry.actor, patient) == true then
                local arguments = topic == "camp_alert.hurt" and { U().nameOf(patient) }
                    or { direction(x, y, alert.threat.x, alert.threat.y), countWord(alert.threat.count) }
                if speak(entry.actor, topic, arguments, "Someone's hurt! Cover them!") then
                    alert.hurtCalledAt = current
                    return true
                end
            end
        end
    end
    return false
end
function Voice.hasFought(actor)
    local combat = SC.Combat
    local state = actor and combat and type(combat.peek) == "function" and combat.peek(actor) or nil
    local at = type(state) == "table" and tonumber(state.lastAcceptedOffenseAt) or nil
    return at ~= nil and at >= alert.startedAt
end
function Voice.watch(current, baseline)
    if not alert then return end
    -- Accepted offense survives a finished swing and kill-credit cleanup.
    -- The pure combat read never advances an action or counts loadout work.
    if not alert.fought then
        if Voice.hasFought(U().resolveActor(alert.spotterId)) then alert.fought = true end
        for id in pairs(alert.told) do
            if Voice.hasFought(U().resolveActor(id)) then alert.fought = true break end
        end
    end
    if not baseline and current < (alert.voiceCheckAt or 0) then return end
    alert.voiceCheckAt = current + 1000
    alert.wounds, alert.hurtTold = alert.wounds or {}, alert.hurtTold or {}
    local entries = residents()
    for _, entry in ipairs(entries) do
        local mark = Voice.wounds(entry.actor)
        local previous = alert.wounds[entry.id]
        if mark then
            if previous and previous.actor == entry.actor and not alert.hurtTold[entry.id]
                and (mark.wounds > previous.wounds or mark.bites > previous.bites or mark.bleeding > previous.bleeding) then
                alert.hurtPending = alert.hurtPending or {}
                alert.hurtPending[entry.id] = true
            end
            alert.wounds[entry.id] = mark
            if alert.hurtPending and mark.wounds <= 0 and mark.bites <= 0 and mark.bleeding <= 0 then alert.hurtPending[entry.id] = nil end
            if alert.hurtPending and alert.hurtPending[entry.id] and not alert.hurtTold[entry.id]
                and Voice.hurt(entry.actor, entries, current) then
                alert.hurtTold[entry.id], alert.hurtPending[entry.id] = true, nil
            end
        end
    end
end

local function capable(actor)
    if SC.Medical and type(SC.Medical.isDowned) == "function"
        and SC.Medical.isDowned(actor) == true then return false end
    local panic = U().moodleLevel and U().moodleLevel(actor, "PANIC", 0) or 0
    return (tonumber(panic) or 0) < 3
end

-- Who answers is the camp's own defence policy. Contact sends the resident on
-- watch and one backup; a stand-to sends whoever the policy names; anyone
-- else told stands to where they are. A fall-back moves everybody.
local function assignRoles(entries, spotterId, level, current)
    local base = SC.BaseLife.active()
    local policy = base and base.settings and base.settings.defense or "rotation"
    local function onWatch(id)
        return type(SC.BaseLife.guardStatus) == "function"
            and select(1, SC.BaseLife.guardStatus(id, current)) == true
    end
    local function isGuard(id)
        local resident = type(SC.BaseLife.resident) == "function"
            and SC.BaseLife.resident(id) or nil
        return type(resident) == "table" and resident.role == "guard"
    end
    local backups = level == "contact"
        and (tonumber(cfg("baseAlertContactBackups", 1)) or 1)
        or (tonumber(cfg("baseAlertRotationResponders", 2)) or 2)
    for _, entry in ipairs(entries) do
        local role
        if level == "fall_back" then
            role = "fall_back"
        elseif not capable(entry.actor) then
            role = "stand_to"
        elseif onWatch(entry.id) or (level ~= "contact" and policy == "role_based"
            and isGuard(entry.id)) or (level ~= "contact" and policy == "all_hands") then
            role = "respond"
        elseif backups > 0 and (level == "contact" or policy == "rotation") then
            role = "respond"
            backups = backups - 1
        else
            role = level == "contact" and "none" or "stand_to"
        end
        alert.told[entry.id].role = role
    end
    -- A stand-to never leaves the caller on its own: when the policy names
    -- nobody else (under role-based defence the only guard may be the one
    -- who saw them, seen live), the nearest resident able to fight comes.
    if level == "stand_to" then
        for _, entry in ipairs(entries) do
            if alert.told[entry.id].role == "respond" then return end
        end
        for _, entry in ipairs(entries) do
            if alert.told[entry.id].role == "stand_to" and capable(entry.actor) then
                alert.told[entry.id].role = "respond"
                return
            end
        end
    end
end

-- Woken residents are groggy for a few seconds, the same few for the same
-- person, and may go back to bed once the alert is over.
local function markWoken(id, current)
    local remembered = memoryFor(id)
    remembered.wokenAt = current
    local spread = math.max(0, tonumber(cfg("baseAlertGrogSpreadMs", 3000)) or 3000)
    local hash = math.abs(tonumber(U().stableHash(tostring(id) .. ":grog")) or 0)
    remembered.grogUntil = current + (tonumber(cfg("baseAlertGrogMinMs", 3000)) or 3000)
        + (spread > 0 and hash % spread or 0)
    remembered.wokeFor = alert.id
    alert.woken[id] = true
end

local function wake(entry, current)
    local id = entry.id
    local remembered = memoryFor(id)
    if alert.level ~= "fall_back" and remembered.wokenAt
        and current - remembered.wokenAt
            < (tonumber(cfg("baseAlertWakeCooldownMs", 600000)) or 600000) then
        return false
    end
    if not SC.Downtime or type(SC.Downtime.wakeForAlarm) ~= "function" then return false end
    if SC.Downtime.wakeForAlarm(entry.actor) ~= true then return false end
    markWoken(id, current)
    return true
end

-- One call, heard only within reach. At a stand-to or fall-back, an awake
-- resident who heard the shout passes it on once; sleepers within reach of a
-- shout are woken. A quiet contact call wakes nobody.
local function spread(current)
    local spotter = U().resolveActor(alert.spotterId)
    if not spotter then return end
    local loud = LEVELS[alert.level] >= LEVELS.stand_to
    local radius = loud and (tonumber(cfg("baseAlertShoutRadius", 20)) or 20)
        or (tonumber(cfg("baseAlertCallRadius", 10)) or 10)
    local entries = residents()
    local sources = { { actor = spotter, hop = 0 } }
    local hops = loud and (tonumber(cfg("baseAlertRelayHops", 1)) or 1) or 0
    local relayed, newlyTold = 0, {}
    local index = 1
    while index <= #sources do
        local source = sources[index]
        index = index + 1
        for _, entry in ipairs(entries) do
            if entry.id ~= alert.spotterId and not alert.told[entry.id] then
                local asleep = sleeping(entry.actor)
                if audible(source.actor, entry.actor, radius, asleep) then
                    local woke = false
                    if asleep and loud then woke = wake(entry, current) end
                    if not asleep or woke then
                        alert.told[entry.id] = { at = current, hop = source.hop,
                            woken = woke }
                        newlyTold[#newlyTold + 1] = entry
                        if not asleep and source.hop < hops and relayed < 2 then
                            relayed = relayed + 1
                            sources[#sources + 1] = { actor = entry.actor,
                                hop = source.hop + 1, relay = true }
                        end
                    end
                end
            end
        end
        if source.relay then
            local tx, ty = alert.threat.x, alert.threat.y
            local x, y = position(source.actor)
            speak(source.actor, "camp_alert.relay",
                { direction(x, y, tx, ty) },
                "Up! They're at the camp!")
        end
    end
    local roleEntries = {}
    for _, entry in ipairs(entries) do
        if alert.told[entry.id] and entry.id ~= alert.spotterId then
            roleEntries[#roleEntries + 1] = entry
        end
    end
    -- Nearest first, so the backups are the ones closest to the spotter.
    local sx, sy = position(spotter)
    table.sort(roleEntries, function(a, b)
        local ax, ay = position(a.actor)
        local bx, by = position(b.actor)
        local da = ax and sx and (ax - sx) ^ 2 + (ay - sy) ^ 2 or math.huge
        local db = bx and sx and (bx - sx) ^ 2 + (by - sy) ^ 2 or math.huge
        if da ~= db then return da < db end
        return tostring(a.id) < tostring(b.id)
    end)
    assignRoles(roleEntries, alert.spotterId, alert.level, current)
    if alert.level == "contact" then
        local backed = false
        for _, told in pairs(alert.told) do
            if told.role == "respond" then backed = true end
        end
        alert.needsBackup = not backed
    end
    return newlyTold
end

local function call(spotter, current)
    local sx, sy, sz = position(spotter)
    local threat = alert.threat
    local people = threat.kind == "human"
    local mixed = threat.kind == "mixed"
    local count = people and threat.humanCount >= HUMAN_FALL_BACK_COUNT and "at least three"
        or countWord(threat.count)
    local words = { direction(sx, sy, threat.x, threat.y), count }
    local fallbacks = {
        contact = "Walker at the fence.",
        stand_to = "Everybody up! They're at the camp!",
        fall_back = "Too many! Fall back!",
    }
    local fallback = fallbacks[alert.level]
    if people or mixed then
        fallback = (mixed and "People and walkers " or "People coming in ") .. words[1]
            .. (alert.level == "fall_back" and "! Fall back!" or "! Stand to!")
        alert.calledPeople = true
    end
    alert.calledAt = current
    speak(spotter, Voice.callTopic(alert.level), words, fallback, true)
    -- A call is a real noise. The quiet word at a contact barely carries; a
    -- shout reaches the dead as surely as the living.
    if sx and type(addSound) == "function" then
        local loud = LEVELS[alert.level] >= LEVELS.stand_to
        local radius = loud and (tonumber(cfg("baseAlertShoutSoundRadius", 20)) or 20)
            or (tonumber(cfg("baseAlertQuietSoundRadius", 5)) or 5)
        pcall(addSound, spotter, math.floor(sx), math.floor(sy), math.floor(sz), radius, loud and 20 or 5)
    end
    spread(current)
    Voice.watch(current, true)
end

local function clear(current, reason)
    local finished = alert
    alert = nil
    if not finished then return end
    local spotter = U().resolveActor(finished.spotterId)
    if reason=="clear" and finished.fought and spotter and SC.LifeEvents and SC.LifeEvents.observed then
        local witnesses={}
        for id in pairs(finished.told or {}) do
            local actor=U().resolveActor(id)
            if actor and id~=finished.spotterId and U().sameFloor(actor,spotter)
                and U().distance(actor,spotter)<=10 and U().canSee(actor,spotter) and #witnesses<16 then witnesses[#witnesses+1]=id end
        end
        table.sort(witnesses)
        SC.LifeEvents.observed("alarm_fought_off",spotter,{participants={finished.spotterId},witnesses=witnesses,
            outcome="all_clear",count=finished.count})
    end
    local told = 0
    for _ in pairs(finished.told) do told = told + 1 end
    if reason == "clear" and spotter and told > 0 and not sleeping(spotter) then
        local topic = finished.fought and "camp_alert.clear.fought" or "camp_alert.clear.passed"
        speak(spotter, Voice.available(topic, "camp_alert.clear"), nil, "All clear.")
    end
    for id in pairs(finished.woken) do
        if SC.Downtime and type(SC.Downtime.alarmOver) == "function" then
            local actor = U().resolveActor(id)
            if actor then SC.Downtime.alarmOver(actor) end
        end
    end
    local _, _, _, _, age = Voice.world()
    Alert.lastCleared = { id = finished.id, at = current, reason = reason,
        level = finished.level, baseId = finished.baseId, hour = reason == "clear" and age or nil }
end

function Alert.pulse(current)
    current = current or now()
    if not alert then return end
    local base = SC.BaseLife and SC.BaseLife.active() or nil
    if not base or base.id ~= alert.baseId then return clear(current, "camp_changed") end
    Voice.watch(current)
    local quiet = alert.level == "contact"
        and (tonumber(cfg("baseAlertClearContactMs", 30000)) or 30000)
        or (tonumber(cfg("baseAlertClearMs", 60000)) or 60000)
    if current - alert.lastSeenAt >= quiet then return clear(current, "clear") end
    if current - alert.startedAt >= (tonumber(cfg("baseAlertMaxMs", 600000)) or 600000) then
        return clear(current, "timeout")
    end
end

local function spotterUsable(id)
    local actor = id and U().resolveActor(id) or nil
    return actor ~= nil and U().isValidActor(actor) and not U().isDead(actor)
        and not sleeping(actor)
end

-- A resident's own sighting raises a new alert, keeps one alive, or escalates
-- it. Whoever sees the escalation calls it, and becomes the one to rally to.
local function raise(actor, level, threat, current)
    local base = SC.BaseLife.active()
    local id = idOf(actor)
    local last = Alert.lastCleared
    -- An alert that ran out of time without clearing (a walker pacing behind
    -- the fence) is not raised again at once for the same or a lesser call.
    if not alert and last and last.reason == "timeout"
        and current - last.at < (tonumber(cfg("baseAlertTimeoutCooldownMs", 300000)) or 300000)
        and LEVELS[level] <= (LEVELS[last.level] or 0) then
        return false
    end
    if not alert then
        serial = serial + 1
        alert = { id = serial, baseId = base.id, level = level, spotterId = id,
            threat = threat, startedAt = current, lastSeenAt = current,
            told = {}, woken = {}, responders = {} }
        call(actor, current)
        return true
    end
    alert.lastSeenAt = current
    if LEVELS[level] > LEVELS[alert.level] then
        alert.level, alert.spotterId, alert.threat = level, id, threat
        -- The new call is heard afresh: spread re-tells and re-assigns.
        alert.told = {}
        call(actor, current)
        return true
    end
    if (threat.humanCount or 0) > 0 and not alert.calledPeople then
        alert.spotterId, alert.threat = id, threat
        call(actor, current)
        return true
    end
    if id == alert.spotterId then
        alert.threat = threat
    elseif not spotterUsable(alert.spotterId) then
        alert.spotterId, alert.threat = id, threat
    end
    return false
end

function Alert.observe(actor, player, snapshot, commands, current)
    current = current or now()
    if cfg("baseAlertEnabled", true) == false then return false end
    Alert.pulse(current)
    if type(commands) ~= "table" or commands.recruited ~= true
        or commands.order ~= "base_duty" then return false end
    local base = SC.BaseLife and SC.BaseLife.active() or nil
    if not base or not U().isValidActor(actor) or U().isDead(actor) then return false end
    -- Eyes shut: a sleeper learns of danger from a shout.
    if sleeping(actor) then return false end
    local level, threat = assess(base, snapshot, humanContacts(base, actor, player, snapshot, current))
    if not level then return false end
    return raise(actor, level, threat, current)
end

-- A lone spotter at a contact wakes one sleeper by hand rather than shout:
-- the nearest within reach, preferring one the alarm has not woken lately.
local function nearestSleeper(spotter, current)
    local sx, sy = position(spotter)
    if not sx then return nil end
    local radius = tonumber(cfg("baseAlertShakeRadius", 30)) or 30
    local cooldown = tonumber(cfg("baseAlertWakeCooldownMs", 600000)) or 600000
    local best, bestScore
    for _, entry in ipairs(residents()) do
        if entry.id ~= alert.spotterId and sleeping(entry.actor)
            and capable(entry.actor) then
            local x, y = position(entry.actor)
            local distanceSq = x and (x - sx) ^ 2 + (y - sy) ^ 2 or math.huge
            if distanceSq <= radius * radius then
                local remembered = memory[entry.id]
                local rested = not (remembered and remembered.wokenAt
                    and current - remembered.wokenAt < cooldown)
                local score = distanceSq + (rested and 0 or 1000000)
                if not bestScore or score < bestScore then best, bestScore = entry, score end
            end
        end
    end
    return best
end

local function aroundSquare(x, y, z, includeSelf)
    local result = {}
    if not x then return result end
    for dy = -1, 1 do
        for dx = -1, 1 do
            if includeSelf or dx ~= 0 or dy ~= 0 then
                local square = U().gridSquare(math.floor(x) + dx, math.floor(y) + dy, floorOf(z))
                if square and U().isSquareFree(square) then result[#result + 1] = square end
            end
        end
    end
    return result
end

local function slots(spotter)
    local sx, sy, sz = position(spotter)
    if not sx then return {} end
    local tx, ty = alert.threat.x or sx, alert.threat.y or sy
    local vx, vy = sx - tx, sy - ty
    local length = math.sqrt(vx * vx + vy * vy)
    if length < 0.1 then vx, vy, length = 0, 1, 1 end
    vx, vy = vx / length, vy / length
    local px, py = -vy, vx
    local back = tonumber(cfg("baseAlertSlotDistance", 2.5)) or 2.5
    local offsets = { { back, 0 }, { back, 1.5 }, { back, -1.5 },
        { back + 1.5, 0.75 }, { back + 1.5, -0.75 }, { 1, 2 }, { 1, -2 } }
    local inside, any, seen = {}, {}, {}
    for _, offset in ipairs(offsets) do
        local x = math.floor(sx + vx * offset[1] + px * offset[2])
        local y = math.floor(sy + vy * offset[1] + py * offset[2])
        local key = x .. ":" .. y
        if not seen[key] then
            seen[key] = true
            local square = U().gridSquare(x, y, floorOf(sz))
            if square and U().isSquareFree(square) then
                any[#any + 1] = square
                if SC.BaseLife.isInside(square) == true then inside[#inside + 1] = square end
            end
        end
    end
    return #inside > 0 and inside or any
end
Alert._slotsForTests = function(spotter) return slots(spotter) end

local function scoreFor(role, level)
    if role == "fall_back" then return 96 end
    if role == "respond" then return level == "contact" and 70 or 88 end
    return 64
end

-- What the alarm asks of this resident now, or nil. Decision scores it as an
-- ordinary candidate, so immediate danger, critical care and the resident's
-- own combat still come first.
function Alert.directiveFor(actor, current)
    current = current or now()
    Alert.pulse(current)
    if not alert then return nil end
    local id = idOf(actor)
    if not id then return nil end
    local remembered = memory[id]
    if remembered and remembered.wokeFor == alert.id
        and current < (remembered.grogUntil or 0) then
        return { mode = "waking", score = 90, alertId = alert.id, level = alert.level }
    end
    if id == alert.spotterId then
        if alert.level == "fall_back" then
            return { mode = "fall_back", score = 96, alertId = alert.id,
                level = alert.level, threat = alert.threat, run = true }
        end
        if alert.level == "contact" and alert.needsBackup then
            local shake = alert.shake
            if not shake and current - (alert.calledAt or current)
                >= (tonumber(cfg("baseAlertShakeDelayMs", 4000)) or 4000) then
                local spotter = U().resolveActor(id)
                local target = spotter and nearestSleeper(spotter, current) or nil
                local sx, sy, sz = position(spotter)
                shake = target and { targetId = target.id, since = current,
                    deadline = current + (tonumber(cfg("baseAlertShakeDeadlineMs", 30000)) or 30000),
                    origin = { x = sx, y = sy, z = sz } } or { done = true }
                alert.shake = shake
            end
            if shake and not shake.done then
                return { mode = "shake", score = 66, alertId = alert.id, level = alert.level,
                    threat = alert.threat, targetId = shake.targetId }
            end
        end
        if alert.level == "contact" and alert.shake and alert.shake.returning then
            return { mode = "return", score = 66, alertId = alert.id, level = alert.level,
                threat = alert.threat, origin = alert.shake.origin }
        end
        -- Eyes on it while the others come, then back to work: the alert
        -- itself stays up until the camp has been quiet for a while.
        if current - (alert.calledAt or current)
            >= (tonumber(cfg("baseAlertWatchMs", 45000)) or 45000) then return nil end
        return { mode = "watch", score = 66, alertId = alert.id,
            level = alert.level, threat = alert.threat }
    end
    local told = alert.told[id]
    if not told or told.role == nil or told.role == "none" then return nil end
    if told.role == "stand_to" and current - told.at
        >= (tonumber(cfg("baseAlertStandToMs", 120000)) or 120000) then return nil end
    local directive = { mode = told.role, score = scoreFor(told.role, alert.level),
        alertId = alert.id, level = alert.level, threat = alert.threat,
        spotterId = alert.spotterId, run = LEVELS[alert.level] >= LEVELS.stand_to }
    if told.role == "respond" then
        local responder = alert.responders[id]
        if not responder then
            responder = { since = current, deadline = current
                + (tonumber(cfg("baseAlertRespondDeadlineMs", 60000)) or 60000) }
            alert.responders[id] = responder
        end
        if responder.arrived or current >= responder.deadline then
            responder.holdUntil = responder.holdUntil
                or current + (tonumber(cfg("baseAlertHoldMs", 60000)) or 60000)
            if current >= responder.holdUntil then return nil end
            directive.mode = "hold"
        end
    end
    return directive
end

SC.DecisionCandidateOffers = SC.DecisionCandidateOffers or {}
-- Publish the resident's alarm to the camp-work offer before offering a response.
function SC.DecisionCandidateOffers.BaseAlert(context, _, scoreField)
    if not context.campDuty then return end
    local actor, snapshot, current, immediate = context.actor, context.snapshot, context.current, context.immediate
    -- The camp alarm (SCBaseAlert) comes before chores. A resident
    -- with zombies close to itself leaves this to its own combat.
    local alarm = immediate == 0
        and (tonumber(snapshot.closeThreatCount) or 0) == 0
        and SC.BaseAlert and type(SC.BaseAlert.directiveFor) == "function"
        and SC.BaseAlert.directiveFor(actor, current) or nil
    context.baseAlarm = alarm
    if alarm then return "base_alert", alarm[scoreField.base_alert], alarm end
end

-- True while the alarm should take this resident away from what it is doing.
function Alert.preempts(actor, current)
    local directive = Alert.directiveFor(actor, current)
    return directive ~= nil and (directive.mode == "respond"
        or directive.mode == "fall_back" or directive.mode == "stand_to"
        or directive.mode == "watch" or directive.mode == "shake"
        or directive.mode == "return")
end

-- The spotter's alarm call replaces the generic "Zombie!" warning.
function Alert.voiced(actor, current)
    return alert ~= nil and idOf(actor) == alert.spotterId
        and (current or now()) - (alert.calledAt or -math.huge) < 30000
end

local function face(actor, threat)
    if type(threat) ~= "table" or not threat.x then return false end
    return U().move(actor, "walk", {
        action = "face_alert",
        targetPosition = { x = threat.x, y = threat.y, z = threat.z or 0 },
        stableFacing = true,
        sharedAlert = true,
    }) == true
end

function Alert.act(actor, player, directive, snapshot)
    if type(directive) ~= "table" or not alert or directive.alertId ~= alert.id then
        return false, "base_alert_stale"
    end
    local current = now()
    local id = idOf(actor)
    if directive.mode == "waking" then
        U().stop(actor)
        local remembered = memoryFor(id)
        if remembered.wokenSpokeFor ~= alert.id then
            remembered.wokenSpokeFor = alert.id
            speak(actor, "camp_alert.woken", nil, "I'm up.")
        end
        return true, "base_alert_waking"
    end
    if directive.mode == "shake" then
        local shake = alert.shake
        local function giveUp(reason)
            shake.done, shake.returning = true, true
            shake.returnDeadline = current
                + (tonumber(cfg("baseAlertShakeDeadlineMs", 30000)) or 30000)
            alert.calledAt = current
            return true, reason
        end
        local target = U().resolveActor(directive.targetId)
        if not target or not sleeping(target) then return giveUp("base_alert_shake_target_awake") end
        if not capable(target) then return giveUp("base_alert_shake_target_unfit") end
        if current >= shake.deadline then return giveUp("base_alert_shake_timeout") end
        local ax, ay, az = position(actor)
        local tx, ty, tz = position(target)
        local targetSquare = U().squareOf(target)
        local targets = targetSquare and SC.Navigation
            and type(SC.Navigation.interactionTargets) == "function"
            and SC.Navigation.interactionTargets(actor, targetSquare,
                { requireDirectAccess = true }) or {}
        local contact = false
        for _, candidate in ipairs(targets) do
            if U().sameSquare(actor, candidate) then contact = true break end
        end
        -- A quiet hand-wake needs a usable bedside, including when the caller
        -- is already close. Distance alone also admits the far side of a wall.
        if contact and ax and tx and floorOf(az) == floorOf(tz)
            and (ax - tx) ^ 2 + (ay - ty) ^ 2 <= 1.6 * 1.6 then
            if SC.Downtime and type(SC.Downtime.wakeForAlarm) == "function"
                and SC.Downtime.wakeForAlarm(target) == true then
                markWoken(directive.targetId, current)
                alert.told[directive.targetId] = { at = current, hop = 0, woken = true,
                    role = "respond", shaken = true }
                alert.needsBackup = false
                speak(actor, "camp_alert.shake", nil, "Up. Quiet. One's at the fence.", true)
                return giveUp("base_alert_shook_awake")
            end
            return giveUp("base_alert_shake_failed")
        end
        if #targets == 0 then return giveUp("base_alert_shake_no_square") end
        local moving, reason = SC.Navigation.requestAny(actor, targets, "walk", {
            action = "move_to_alert_wake", arrivalDistance = 0.45,
            requireSameSquare = true, targetSquare = targetSquare, snapshot = snapshot,
        })
        if moving ~= true then return giveUp(reason or "base_alert_shake_route_failed") end
        return true, reason or "base_alert_going_to_wake"
    end
    if directive.mode == "return" then
        local shake = alert.shake
        local origin = directive.origin or {}
        local ax, ay, az = position(actor)
        local home = ax ~= nil and origin.x ~= nil and floorOf(az) == floorOf(origin.z)
            and (ax - origin.x) ^ 2 + (ay - origin.y) ^ 2 <= 2 * 2
        if home or current >= (shake.returnDeadline or 0) then
            shake.returning = false
            alert.calledAt = current
            face(actor, directive.threat)
            return true, "base_alert_back_on_watch"
        end
        local targets = aroundSquare(origin.x, origin.y, origin.z, true)
        local moving, reason = false, "base_alert_post_unreachable"
        if #targets > 0 then
            moving, reason = SC.Navigation.requestAny(actor, targets, "walk", {
                action = "move_to_alert_post", arrivalDistance = 1.0, snapshot = snapshot,
            })
        end
        if moving ~= true then
            shake.returning = false
            face(actor, directive.threat)
            return true, reason or "base_alert_return_failed"
        end
        return true, reason or "base_alert_returning"
    end
    if directive.mode == "watch" or directive.mode == "hold" or directive.mode == "stand_to" then
        if face(actor, directive.threat) then return true, "base_alert_" .. directive.mode end
        U().stop(actor)
        return true, "base_alert_" .. directive.mode
    end
    if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return false, "navigation_unavailable"
    end
    local targets, action
    if directive.mode == "fall_back" then
        local point = SC.BaseLife.zoneCenter("rally") or (SC.BaseLife.active() or {}).core
        targets, action = {}, "move_to_alert_fallback"
        local px, py, pz = point and tonumber(point.x), point and tonumber(point.y),
            point and tonumber(point.z) or 0
        if px and py then
            for dy = -1, 1 do
                for dx = -1, 1 do
                    local square = U().gridSquare(math.floor(px) + dx, math.floor(py) + dy,
                        floorOf(pz))
                    if square and U().isSquareFree(square) then targets[#targets + 1] = square end
                end
            end
        end
    else
        local spotter = U().resolveActor(alert.spotterId)
        if not spotter then return false, "base_alert_spotter_missing" end
        local ax, ay, az = position(actor)
        local sx, sy, sz = position(spotter)
        local threat = directive.threat or {}
        -- A resident already nearer the zombies than the one who called does
        -- not walk away from them to stand by the caller (seen live: one four
        -- tiles from a walker left it for a spotter eight tiles off). It
        -- holds, facing them, while the caller and the others come.
        local nearer = ax and sx and threat.x and floorOf(az) == floorOf(sz)
            and (ax - threat.x) ^ 2 + (ay - threat.y) ^ 2
                < (sx - threat.x) ^ 2 + (sy - threat.y) ^ 2
        if ax and sx and floorOf(az) == floorOf(sz) and (nearer
            or (ax - sx) ^ 2 + (ay - sy) ^ 2
                <= (tonumber(cfg("baseAlertArrivalRadius", 3.5)) or 3.5) ^ 2) then
            local responder = alert.responders[id]
            if responder then responder.arrived = true end
            face(actor, directive.threat)
            return true, nearer and "base_alert_holding_forward" or "base_alert_arrived"
        end
        targets, action = slots(spotter), "move_to_alert_rally"
        local responder = alert.responders[id]
        if responder and not responder.acknowledged then
            responder.acknowledged = true
            local acknowledged = 0
            for _, other in pairs(alert.responders) do
                if other.spoke then acknowledged = acknowledged + 1 end
            end
            if acknowledged < 2 and speak(actor, "camp_alert.coming", nil, "Coming!") then
                responder.spoke = true
            end
        end
    end
    -- No square to stand on, or no route to it: hold here facing the threat.
    -- Each directive has its own deadline, so this never waits for ever.
    if #targets == 0 then
        face(actor, directive.threat)
        return true, "base_alert_no_rally_square"
    end
    local moving, reason = SC.Navigation.requestAny(actor, targets,
        directive.run and "run" or "walk", {
            action = action,
            -- Escaping a crowd may cut through hazards; answering a call
            -- keeps the ordinary route that steers clear of them.
            urgent = directive.mode == "fall_back",
            arrivalDistance = 1.0,
            snapshot = snapshot,
        })
    if moving == true and reason == "arrived" then
        local responder = alert.responders[id]
        if responder then responder.arrived = true end
        face(actor, directive.threat)
        return true, "base_alert_arrived"
    end
    if moving ~= true then
        face(actor, directive.threat)
        return true, reason or "base_alert_route_failed"
    end
    return true, reason or "base_alert_moving"
end

-- For the Base tab: the level, how many and on which side of the camp, who
-- saw them and how many are answering.
function Alert.summary(current)
    current = current or now()
    Alert.pulse(current)
    if not alert then return nil end
    local responding = 0
    for _, told in pairs(alert.told) do
        if told.role == "respond" or told.role == "fall_back" then responding = responding + 1 end
    end
    local base = SC.BaseLife and SC.BaseLife.active() or nil
    local core = base and base.core or nil
    return {
        level = alert.level,
        kind = alert.threat.kind,
        humanCount = alert.threat.humanCount,
        walkerCount = alert.threat.walkerCount,
        count = alert.threat.kind == "human" and alert.threat.humanCount >= HUMAN_FALL_BACK_COUNT
            and "at least three" or countWord(alert.threat.count),
        side = core and direction(tonumber(core.x), tonumber(core.y),
            alert.threat.x, alert.threat.y) or "right here",
        spotterId = alert.spotterId,
        responding = responding,
    }
end

-- One translated line for the Base tab, or nil when the camp is quiet.
function Alert.statusLine(textFn, nameOf, current)
    local summary = Alert.summary(current)
    if not summary or type(textFn) ~= "function" then return nil end
    local name = type(nameOf) == "function" and nameOf(summary.spotterId) or nil
    local kind = summary.kind == "human" and "human_" or summary.kind == "mixed" and "mixed_" or ""
    return textFn("UI_SC_Base_CampAlarm_" .. kind .. summary.level, summary.count, summary.side,
        name or "a resident", tostring(summary.responding))
end

function Alert.peek()
    return alert
end

function Alert.reset()
    alert, memory, serial = nil, {}, 0
    Alert.lastCleared = nil
end

return Alert
