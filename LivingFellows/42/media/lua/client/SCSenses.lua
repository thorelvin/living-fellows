-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end
if not SC.Topology and type(require) == "function" then pcall(require, "SCTopology") end
if not SC.Performance and type(require) == "function" then pcall(require, "SCPerformance") end
if not SC.ThreatSet and type(require) == "function" then pcall(require, "SCThreatSet") end
if not SC.CombatThreatModel and type(require) == "function" then
    pcall(require, "SCCombatThreatModel")
end
if not SC.PerceptionScan and type(require) == "function" then pcall(require, "SCPerceptionScan") end
if not SC.ZombieFacts and type(require) == "function" then pcall(require, "SCZombieFacts") end
if not SC.StairCombat and type(require) == "function" then pcall(require, "SCStairCombat") end

SC.Senses = SC.Senses or {}
local Senses = SC.Senses
local sounds = {}
local noiseHooksResolved = false

local function util()
    return SC.GameplayUtil
end

local function durationNowMs()
    if SC.Performance and type(SC.Performance.preciseNowMs) == "function" then
        return SC.Performance.preciseNowMs()
    end
    return util().nowMs()
end

local function threatSets()
    return SC.ThreatSet
end

local function scans()
    return SC.PerceptionScan
end

local function truthyCall(value, methodName, ...)
    local U = util()
    local result, ok = U.call(value, methodName, ...)
    return ok and result == true
end

local function isActiveZombie(zombie)
    return SC.ZombieFacts.get(zombie).gone ~= true
end
Senses._isActiveZombieForTests = isActiveZombie

local function squareIsOutdoor(square)
    if not square then return false end
    local room, ok = util().call(square, "getRoom")
    return ok and room == nil
end

-- A zombie climbing through a window or over a fence or wall is helpless for a
-- moment, and one that tumbles in lands on the floor. Both are the best chance
-- to finish it before it stands, so they are flagged as breaching.
local breachSeenAt = setmetatable({}, { __mode = "k" })
local function breachingZombie(zombie, posture, climbing)
    local U = util()
    if climbing == nil then climbing = SC.ZombieFacts.get(zombie).climbing end
    local now = U.nowMs()
    if climbing then
        breachSeenAt[zombie] = now
        return true
    end
    local seen = breachSeenAt[zombie]
    if seen == nil then return false end
    if now - seen > (tonumber(U.config("combatBreachLandingMs")) or 6000) then
        breachSeenAt[zombie] = nil
        return false
    end
    -- Still down after the climb: it fell in and has not stood up yet.
    return posture == "downed" or posture == "crawler"
end

Senses._breachingZombieForTests = breachingZombie

local function protectedEdgeBetween(actor, zombie, reads)
    local topology = SC.Topology
    if not topology or type(topology.strikeBarrier) ~= "function" then return false end
    local actorSquare, zombieSquare = util().squareOf(actor), util().squareOf(zombie)
    if not actorSquare or not zombieSquare then return false end
    local ax, ay, az = util().position(actorSquare)
    local zx, zy, zz = util().position(zombieSquare)
    if ax == nil or zx == nil or az ~= zz then return false end
    if math.abs(ax - zx) + math.abs(ay - zy) == 1
        and type(topology.barrierBetween) == "function" then
        local object, kind = (reads and reads.between or topology.barrierBetween)(actorSquare, zombieSquare)
        if kind == "door" and object
            and (not topology.objectOpen(object)
                or topology.objectBarricaded(object)) then
            return true
        end
        if kind == "fence" then
            local tall, known = util().call(object, "isTallHoppable")
            if known and tall == true then return true end
            local low, lowKnown = util().call(actorSquare, "isHoppableTo", zombieSquare)
            if lowKnown and low == false then return true end
        end
    end
    local blocked, reason = (reads and reads.strike or topology.strikeBarrier)(actor, zombie, "shove")
    return blocked == true and (reason == "closed_door"
        or reason == "high_fence" or reason == "fence")
end

local function safelySeparated(actor, player, zombie, facts, breaching, reads)
    if reads and reads.topology ~= SC.Topology then reads = nil end
    if breaching or not protectedEdgeBetween(actor, zombie, reads) then return false end
    -- A zombie pursuing another companion may already be on that companion's
    -- side. Keep it actionable until the squad geometry can prove otherwise.
    if facts.target ~= nil and facts.target ~= actor and facts.target ~= player then
        return false
    end
    if player == nil then return true end
    local blocked = (reads and reads.strike or SC.Topology.strikeBarrier)(player, zombie, "shove")
    return blocked == true
end

local function threatRecord(actor, player, zombie, actorSquare, reads)
    local U = util()
    local facts = SC.ZombieFacts.get(zombie)
    local zombieSquare = facts.square
    local zombieX, zombieY, zombieZ = facts.x, facts.y, facts.z
    local actorX, actorY, actorZ = U.position(actor)
    local distanceSq = math.huge
    if actorX ~= nil and zombieX ~= nil then
        local dx, dy = actorX - zombieX, actorY - zombieY
        local dz = (actorZ or 0) - (zombieZ or 0)
        distanceSq = dx * dx + dy * dy + dz * dz * 9
    end
    local _, _, actorFloor = U.position(actorSquare)
    local visible = distanceSq <= (tonumber(U.config("perceptionRadius")) or 24) ^ 2
        and U.canSeeCharacter(actor, actorSquare, actorFloor,
            zombie, zombieSquare, facts.floor)
    -- isBlockedTo() only describes one adjacent edge and cannot establish LOS to
    -- a distant square. canSee() delegates actor sight to Build 42's character LOS,
    -- so an unconfirmed contact is obstructed by definition and must never enter
    -- the combat target list.
    local blocked = not visible
    local fenced = false
    if zombieSquare and distanceSq <= 12 then
        local hop, hopOk = U.call(actorSquare, "isHoppableTo", zombieSquare)
        fenced = hopOk and hop == true
    end
    local attacking = facts.attacking
    local targeting = facts.target ~= nil
        and (facts.target == actor or facts.target == player)
    local posture = facts.posture or "dead"
    -- A standing zombie on its way to somebody else, who is nearer to it than
    -- this companion by more than the targeting switch margin, will not turn
    -- on this companion: it is a fight to join, not a crowd to flee.
    local engagedElsewhere = false
    local other = facts.target
    if other ~= nil and other ~= actor and posture == "standing" and zombieX ~= nil
        and distanceSq < math.huge and not U.isDead(other) and U.sameFloor(zombie, other) then
        local ox, oy = U.position(other)
        if ox ~= nil then
            local onOther = math.sqrt((ox - zombieX) ^ 2 + (oy - zombieY) ^ 2)
            engagedElsewhere = math.sqrt(distanceSq) >= onOther
                - (U.config("zombieTargetSwitchAdvantage") or 0.75)
                + (U.config("combatEngagedElsewhereMargin") or 0.25)
        end
    end
    local breaching = breachingZombie(zombie, posture, facts.climbing)
    local safeBarrier = distanceSq <= 36
        and safelySeparated(actor, player, zombie, facts, breaching, reads)
    local playerDistanceSq = math.huge
    if player ~= nil and zombieX ~= nil then
        local px, py, pz = U.position(player)
        if px ~= nil then
            local dx, dy = px - zombieX, py - zombieY
            local dz = (pz or 0) - (zombieZ or 0)
            playerDistanceSq = dx * dx + dy * dy + dz * dz * 9
        end
    end
    local score = 35 / (1 + math.sqrt(distanceSq))
    if attacking then score = score + 24 end
    if targeting and not attacking then score = score + 6 end
    if visible then score = score + 8 end
    if blocked then score = score - 5 end
    if fenced then score = score - 4 end
    if breaching then score = score + 10 end
    if playerDistanceSq <= 6.25 then score = score + 14 end
    return {
        actor = zombie,
        square = zombieSquare,
        x = zombieX, y = zombieY, z = zombieZ,
        distanceSq = distanceSq,
        distance = math.sqrt(distanceSq),
        visible = visible,
        obstructed = blocked,
        fenced = fenced,
        safeBarrier = safeBarrier,
        breaching = breaching,
        targeting = targeting,
        engagedElsewhere = engagedElsewhere,
        attacking = attacking,
        gettingUp = facts.gettingUp == true,
        posture = posture,
        grounded = posture == "crawler" or posture == "downed",
        -- Transitional compatibility for older combat/debug consumers.
        prone = posture == "crawler" or posture == "downed",
        playerDistanceSq = playerDistanceSq,
        score = score,
    }
end
Senses._threatRecordForTests = threatRecord

local function immediateThreat(record, immediateRadiusSq)
    return threatSets().isImmediate(record, immediateRadiusSq,
        util().config("perceptionAttackCommitRadius") or 1.5)
end

local function zombieAudible(actor, zombie, record)
    local U = util()
    local distanceSq = tonumber(record and record.distanceSq) or U.distanceSq(actor, zombie)
    local attacking = record and record.attacking
    if attacking == nil then attacking = SC.ZombieFacts.get(zombie).attacking end
    local moving = truthyCall(zombie, "isMoving")
    local radius = attacking and (U.config("zombieHearingAttackingRadius") or 9)
        or moving and (U.config("zombieHearingMovingRadius") or 6)
        or (U.config("zombieHearingIdleRadius") or 2.25)
    return distanceSq <= radius * radius, attacking and 3 or moving and 2 or 1
end

local function heardDirection(dx, dy)
    local horizontal = math.abs(dx) >= 0.75 and (dx > 0 and "east" or "west") or nil
    local vertical = math.abs(dy) >= 0.75 and (dy > 0 and "south" or "north") or nil
    if horizontal and vertical then return vertical .. "_" .. horizontal end
    return horizontal or vertical or "nearby"
end

-- An auditory contact deliberately contains no zombie actor or exact square.
-- Hearing may inform dialogue and caution, but it must not become an omniscient
-- combat target or a path request to the other side of a wall.
local function heardThreatRecord(actor, zombie, record, current, activity)
    local ax, ay, az = util().position(actor)
    local zx, zy, zz = record.x, record.y, record.z
    local dx, dy = (zx or ax or 0) - (ax or 0), (zy or ay or 0) - (ay or 0)
    local distance = math.sqrt(math.max(0, tonumber(record.distanceSq) or 0))
    return {
        kind = "zombie",
        heardAt = current,
        direction = heardDirection(dx, dy),
        distanceBand = distance <= 2.5 and "very_close" or distance <= 6 and "near" or "distant",
        floor = math.floor(tonumber(zz or az) or 0),
        activity = activity,
        strength = activity * 10 / (1 + distance),
    }
end

local function pruneSounds(now)
    local U = util()
    local memory = U.config("soundMemoryMs") or 8000
    local write = 1
    for read = 1, #sounds do
        local sound = sounds[read]
        if sound and now - sound.time <= memory then
            sounds[write] = sound
            write = write + 1
        end
    end
    for index = #sounds, write, -1 do sounds[index] = nil end
end

-- Which spoken reaction a heard noise deserves, or nil for the ones a
-- companion makes itself. A whistle is an instruction and a companion alert is
-- one of ours; neither wants commentary.
local NOISE_TOPICS = {
    alarm = "noise.alarm",
    car_alarm = "noise.alarm",
    house_alarm = "noise.alarm",
    horn = "noise.horn",
    breaking = "noise.breaking",
    door_break = "noise.breaking",
    window_break = "noise.breaking",
    helicopter = "noise.helicopter",
    gunshot = "noise.loud",
    explosion = "noise.loud",
    world = "noise.loud",
}

function Senses.noiseTopic(kind)
    if type(kind) ~= "string" then return nil end
    return NOISE_TOPICS[kind]
end

-- Report a noise the world made rather than one of ours: a car alarm, a house
-- alarm, a horn, a door coming off its hinges. Anything that can observe those
-- calls this, and perception, reactions and speech all follow from the one
-- entry point instead of each growing its own detector.
function Senses.hearWorldNoise(kind, x, y, z, radius, volume)
    local U = util()
    if type(kind) ~= "string" or kind == "" then return false end
    if type(x) ~= "number" or type(y) ~= "number" then return false end
    return Senses.hear(nil, x, y, z,
        radius or U.config("worldNoiseRadius") or 30,
        volume or U.config("worldNoiseVolume") or 40, kind)
end

-- World noises the mod can be told about by the game. Build 42 does not
-- publish one event for "something loud happened", and the set of events a
-- given install actually has depends on its version and on other mods, so each
-- name is checked before it is used and the ones that exist are recorded.
-- Nothing here guesses: an event that is not there is simply not hooked, and
-- the startup line says which ones were found so the rest can be wired once we
-- know what a real install offers.
local NOISE_EVENT_KINDS = {
    OnVehicleHorn = "horn",
    OnVehicleAlarm = "car_alarm",
    OnBuildingAlarm = "house_alarm",
    OnAlarmSound = "house_alarm",
    OnHelicopter = "helicopter",
    OnHelicopterEvent = "helicopter",
    OnThumpableDestroyed = "breaking",
    OnDoorDestroyed = "breaking",
    OnWindowSmash = "breaking",
}

local noiseHandlers = {}

function Senses.worldNoiseHooksInstalled()
    for _ in pairs(noiseHandlers) do return true end
    -- An install with none of these events is correctly hooked to nothing.
    return noiseHooksResolved == true
end

-- Locate the noise near whatever the event handed us, falling back to the live
-- player so a nameless event still produces a bearing somebody can react to.
local function noiseOrigin(subject)
    local U = util()
    local x, y, z = U.position(subject)
    if x ~= nil then return x, y, z end
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
    return U.position(player)
end

function Senses.installWorldNoiseHooks()
    if type(Events) ~= "table" then
        noiseHooksResolved = true
        return true
    end
    local found = {}
    for name, kind in pairs(NOISE_EVENT_KINDS) do
        local event = Events[name]
        if type(event) == "table" and type(event.Add) == "function"
            and type(event.Remove) == "function" and noiseHandlers[name] == nil then
            local handler = function(subject)
                local x, y, z = noiseOrigin(subject)
                if x ~= nil then pcall(Senses.hearWorldNoise, kind, x, y, z) end
            end
            local added = pcall(event.Add, handler)
            if added then
                noiseHandlers[name] = handler
                found[#found + 1] = name
            end
        end
    end
    noiseHooksResolved = true
    table.sort(found)
    -- Which loud-event names this install actually publishes. Recorded on the
    -- module so it can be inspected, and logged best-effort: a diagnostic must
    -- never be the reason a startup contract fails to install.
    Senses.worldNoiseEvents = found
    pcall(function()
        util().diagnostic("senses", nil, "action=world_noise_hooks events="
            .. (#found > 0 and table.concat(found, ",") or "none"))
    end)
    return true
end

function Senses.removeWorldNoiseHooks()
    for name, handler in pairs(noiseHandlers) do
        local event = type(Events) == "table" and Events[name] or nil
        if type(event) == "table" and type(event.Remove) == "function" then
            pcall(event.Remove, handler)
        end
        noiseHandlers[name] = nil
    end
    noiseHooksResolved = false
    return true
end

-- Observed closing speed for every contact in this snapshot, written onto the
-- records the threat model reads. One history, kept per observer against the
-- observer's own clock, so a full scan and a reflex refresh agree.
--
-- Relative closing caused by the observer walking toward a standing crowd is
-- deliberately not evidence of pursuit: the sample is rejected unless the
-- contact itself moved.
local function sampleThreatMotion(actor, state, threats, now)
    local U = util()
    if type(threats) ~= "table" then return end
    local tracks = state.motionTracks
    if type(tracks) ~= "table" then
        tracks = setmetatable({}, { __mode = "k" })
        state.motionTracks = tracks
    end
    local minimum = U.config("perceptionMotionSampleMinimumMs") or 120
    local maximum = U.config("perceptionMotionSampleMaximumMs") or 1500
    local jump = U.config("perceptionMotionJumpDistance") or 4
    local ax, ay, az = U.position(actor)
    for _, threat in ipairs(threats) do
        local other = type(threat) == "table" and threat.actor or nil
        if other ~= nil and ax ~= nil then
            local tx, ty, tz = U.position(other)
            if tx ~= nil then
                local distance = math.sqrt((tx - ax) ^ 2 + (ty - ay) ^ 2)
                local track = tracks[other]
                if type(track) == "table" then
                    local elapsed = now - (tonumber(track.at) or now)
                    local moved = math.sqrt((tx - track.tx) ^ 2 + (ty - track.ty) ^ 2)
                    if elapsed >= minimum and elapsed <= maximum
                        and moved <= jump
                        and math.floor(tz or 0) == math.floor(track.tz or 0) then
                        -- Only the contact's own movement counts.
                        local closing = ((tonumber(track.distance) or distance) - distance)
                            * 1000 / elapsed
                        if closing > 0.01 and moved > 0.05 then
                            threat.closingSpeed = closing
                            threat.timeToImpactMs = distance / closing * 1000
                        else
                            threat.closingSpeed, threat.timeToImpactMs = nil, nil
                        end
                    end
                end
                if track == nil or now - (tonumber(track.at) or 0) >= minimum then
                    tracks[other] = { tx = tx, ty = ty, tz = tz,
                        distance = distance, at = now }
                end
            end
        end
    end
end
Senses._sampleThreatMotionForTests = sampleThreatMotion

function Senses.hear(source, x, y, z, radius, volume, kind)
    local U = util()
    if type(x) ~= "number" or type(y) ~= "number" then return false end
    local now = U.nowMs()
    pruneSounds(now)
    sounds[#sounds + 1] = {
        source = source,
        x = x,
        y = y,
        z = z or 0,
        radius = radius or 10,
        volume = volume or 1,
        kind = kind or "world",
        time = now,
    }
    local limit = U.config("soundLimit") or 16
    while #sounds > limit do table.remove(sounds, 1) end
    return true
end

local function relevantSounds(actor, runtimeSounds, now)
    local U = util()
    pruneSounds(now)
    local result = {}
    local limit = U.config("soundLimit") or 16
    local function consider(sound)
        if type(sound) ~= "table" or #result >= limit then return end
        local distanceSq = U.distanceSq(actor, sound)
        local radius = tonumber(sound.radius) or 10
        if distanceSq <= radius * radius then
            local copy = U.copyShallow(sound)
            copy.distanceSq = distanceSq
            copy.ageMs = now - (tonumber(sound.time) or now)
            result[#result + 1] = copy
        end
    end
    for _, sound in ipairs(sounds) do consider(sound) end
    if type(runtimeSounds) == "table" then
        local startIndex = math.max(1, #runtimeSounds - limit + 1)
        for index = startIndex, #runtimeSounds do consider(runtimeSounds[index]) end
    end
    table.sort(result, function(a, b)
        local av = (tonumber(a.volume) or 1) / (1 + a.distanceSq)
        local bv = (tonumber(b.volume) or 1) / (1 + b.distanceSq)
        return av > bv
    end)
    return result
end

local ALIFE_CONTACT_MS = 5000
local ALIFE_PROTECTED_LIMIT = 64

local function rememberALifeNpc(state, actor, candidate, now, radiusSq)
    local U = util()
    if not U.isExternalHuman(candidate) or U.isGoneTarget(candidate)
        or not U.sameFloor(actor, candidate)
        or U.distanceSq(actor, candidate) > radiusSq then return end
    state.alifeNpcs = state.alifeNpcs or setmetatable({}, { __mode = "k" })
    local previous = state.alifeNpcs[candidate]
    if previous == nil or now - previous > ALIFE_CONTACT_MS then
        state.alifeNpcsDirty = true
    end
    state.alifeNpcs[candidate] = now
end

local function collectRelationships(actor, player, alifeNpcs, now)
    local U = util()
    local allyCandidates, protectedCandidates, externalProtectedCandidates = {}, {}, {}
    local externalThreat
    local limit = U.config("perceptionAllyLimit") or 16
    -- Registry order is stable by id, not by relevance. Inspect the complete
    -- loaded roster before applying the small snapshot cap; otherwise a few
    -- unrelated NPCs can permanently hide a nearby party or faction member.
    local living = nil
    local livingFn = SC.Registry and (SC.Registry.livingFor or SC.Registry.living)
    if type(livingFn) == "function" then
        local token = SC.Runtime and type(SC.Runtime.frameSerial) == "function"
            and SC.Runtime.frameSerial() or nil
        local ok, value = pcall(livingFn, token)
        if not ok then ok, value = pcall(livingFn, SC.Registry) end
        if ok and type(value) == "table" then living = value end
    end
    living = living or U.registryLiving(limit * 2 + 1)
    local plainAlly
    for _, candidate in ipairs(living) do
        if candidate ~= actor and U.isValidActor(candidate) then
            if plainAlly == nil then
                local prepare = SC.Factions and SC.Factions.preparePartyAllyCheck
                local ok, check = false, nil
                if type(prepare) == "function" then ok, check = pcall(prepare, actor, player) end
                plainAlly = ok and type(check) == "function" and check or false
            end
            local ok, allied = false, false
            if plainAlly then ok, allied = pcall(plainAlly, candidate) end
            local relationship = "unknown"
            if ok and allied == true then
                relationship = "party_ally"
            elseif SC.Factions and type(SC.Factions.relationshipBetween) == "function" then
                -- The full relation can run foreign hooks or settle player conflict.
                -- Resolve the observer again before taking another shortcut.
                if plainAlly then plainAlly = nil end
                local read, value = pcall(SC.Factions.relationshipBetween, actor, candidate, player)
                if read and type(value) == "string" then relationship = value end
            end
            local row = {
                actor = candidate,
                id = U.idOf(candidate),
                square = U.squareOf(candidate),
                distanceSq = U.distanceSq(actor, candidate),
                health = U.nativeHealth(candidate),
                relationship = relationship,
            }
            if relationship == "party_ally" or relationship == "faction_ally" then
                allyCandidates[#allyCandidates + 1] = row
                protectedCandidates[#protectedCandidates + 1] = row
            elseif relationship == "neutral" then
                protectedCandidates[#protectedCandidates + 1] = row
            end
        end
    end
    -- A-Life NPCs are zombie-shaped objects outside LF's registry. Neutral
    -- contacts stay protected; a visible party-hostile contact enters the
    -- existing human combat lane without becoming an ordinary zombie.
    for candidate, seenAt in pairs(alifeNpcs or {}) do
        if type(seenAt) == "number" and type(now) == "number"
            and now - seenAt <= ALIFE_CONTACT_MS
            and U.isExternalHuman(candidate) and not U.isGoneTarget(candidate)
            and U.sameFloor(actor, candidate)
            and U.distanceSq(actor, candidate)
                <= (U.config("perceptionRadius") or 24) ^ 2 then
            local relationship = SC.Factions and type(SC.Factions.relationshipBetween) == "function"
                and SC.Factions.relationshipBetween(actor, candidate, player) or "neutral"
            local row = {
                actor = candidate,
                id = U.idOf(candidate),
                square = U.squareOf(candidate),
                distanceSq = U.distanceSq(actor, candidate),
                health = U.nativeHealth(candidate),
                relationship = relationship,
            }
            if relationship == "hostile" then
                if U.canSee(actor, candidate)
                    and (externalThreat == nil
                        or row.distanceSq < externalThreat.distanceSq) then
                    local x, y, z = U.position(candidate)
                    externalThreat = { actor = candidate, id = row.id,
                        x = x, y = y, z = z, square = row.square,
                        distance = math.sqrt(row.distanceSq),
                        distanceSq = row.distanceSq, visible = true,
                        external = U.isBanditsNpc(candidate) and "bandits2" or "project_alife" }
                end
            else
                externalProtectedCandidates[#externalProtectedCandidates + 1] = row
            end
        else
            alifeNpcs[candidate] = nil
        end
    end
    local function closestFirst(a, b)
        if a.distanceSq ~= b.distanceSq then return a.distanceSq < b.distanceSq end
        return tostring(a.id) < tostring(b.id)
    end
    table.sort(allyCandidates, closestFirst)
    table.sort(protectedCandidates, closestFirst)
    table.sort(externalProtectedCandidates, closestFirst)
    local allies, protected = {}, {}
    for index = 1, math.min(limit, #allyCandidates) do
        allies[index] = allyCandidates[index]
    end
    for index = 1, math.min(limit, #protectedCandidates) do
        protected[index] = protectedCandidates[index]
    end
    -- The small LF roster cap must not hide a neutral bystander farther down
    -- the firing lane. Keep external contacts bounded separately.
    for index = 1, math.min(ALIFE_PROTECTED_LIMIT, #externalProtectedCandidates) do
        protected[#protected + 1] = externalProtectedCandidates[index]
    end
    return allies, protected, externalThreat
end

Senses._collectRelationshipsForTests = collectRelationships

-- Stairs are never somewhere to retreat to: a fighter on the slope cannot
-- swing properly and a hit there sends whoever takes it down the steps
-- (live stair probe, horde plan S1). Bounded by the topology result size.
local function offStairs(raw)
    local topology = SC.Topology
    if type(raw) ~= "table" or not topology
        or type(topology.squareHasStairs) ~= "function" then return raw or {} end
    local kept = {}
    for _, node in ipairs(raw) do
        if not topology.squareHasStairs(node.square) then kept[#kept + 1] = node end
    end
    return kept
end

Senses._offStairsForTests = offStairs

local function collectEscapeSquares(actor, threats, state, current, immediateCount, player, humanThreat)
    local U = util()
    local actorSquare = U.squareOf(actor)
    if actorSquare == nil or type(SC.Topology) ~= "table"
        or type(SC.Topology.reachableEscapeSquares) ~= "function" then
        return {}, {}, { processed = 0, originKey = nil, signature = "unavailable" }
    end
    state = type(state) == "table" and state or {}
    current = tonumber(current) or U.nowMs()
    local cohesionAnchor, currentCohesionDistance
    if player and U.isValidActor(player) and U.sameFloor(actor, player)
        and type(SC.Commands) == "table" and type(SC.Commands.peek) == "function" then
        local ok, commands = pcall(SC.Commands.peek, actor)
        local order = ok and type(commands) == "table" and commands.order or nil
        if commands and commands.recruited == true
            and (order == "follow" or order == "regroup" or order == "retreat") then
            cohesionAnchor = player
            currentCohesionDistance = U.distance(actor, player)
        end
    end
    local originKey = U.squareKey(actorSquare)
    local cache = state.escapeTopology
    local human = type(humanThreat) == "table" and humanThreat.actor
        and not U.isGoneTarget(humanThreat.actor) and humanThreat or nil
    -- Peaceful followers do not need a fresh 64-node combat escape flood-fill.
    -- Actual threats still trigger the immediate four-edge probe before deeper
    -- work is allowed to yield.
    if #(threats or {}) == 0 and (tonumber(immediateCount) or 0) <= 0 and not human then
        -- A partial flood-fill is not a reusable topology snapshot. If calm
        -- cancels it, discard its partial result as well so a threat returning
        -- inside the cache TTL starts from verified immediate exits.
        if state.escapeSearch ~= nil or (cache and cache.complete ~= true) then
            state.escapeTopology = nil
        end
        state.escapeSearch = nil
        state.escapeImmediateCount = 0
        return {}, {}, { processed = 0, originKey = originKey, signature = "quiet_deferred",
            computedAt = current, deferred = true }
    end
    local ttl = tonumber(U.config("escapeTopologyCacheMs")) or 250
    local urgentInvalidation = (tonumber(immediateCount) or 0) > 0
        and (tonumber(state.escapeImmediateCount) or 0) <= 0
    local job = state.escapeSearch
    local expired = type(cache) ~= "table" or cache.complete ~= true
        or cache.originKey ~= originKey
        or current - (tonumber(cache.computedAt) or 0) >= ttl or urgentInvalidation
    if job or expired then
        -- Signature, retained-portal validation and new edge expansion share one
        -- read batch and one elapsed deadline. The four local signature edges
        -- are fixed urgent work; everything deeper is resumable.
        local started = durationNowMs()
        local deadline = started + (tonumber(U.config("escapeTopologySliceMs")) or 0.75)
        local meta
        SC.Topology.withReadBatch(function()
            local signature = type(SC.Topology.localSignature) == "function"
                and SC.Topology.localSignature(actor, actorSquare) or originKey
            local needsRefresh = type(cache) ~= "table" or cache.complete ~= true
                or cache.originKey ~= originKey or cache.signature ~= signature
                or current - (tonumber(cache.computedAt) or 0) >= ttl or urgentInvalidation
            if needsRefresh and (not job or job.originKey ~= originKey
                or job.signature ~= signature) then
                job = SC.Topology.newEscapeSearch(actor, actorSquare, {
                    radius = tonumber(U.config("escapeScanRadius")) or 5,
                    nodeBudget = tonumber(U.config("escapeScanNodeBudget")) or 64,
                    exitLimit = tonumber(U.config("perceptionExitLimit")) or 16,
                })
                job.signature = signature
                state.escapeSearch = job
            end
            if job then
                local raw, exits
                raw, exits, meta = SC.Topology.resumeEscapeSearch(job,
                    tonumber(U.config("escapeTopologyEdgesPerSlice")) or 24,
                    deadline, durationNowMs)
                cache = {
                    raw = raw, exits = exits, originKey = originKey,
                    signature = signature,
                    processed = meta and meta.processed or 0, computedAt = current,
                    verification = meta.invalidated ~= true and job or nil,
                    complete = meta.complete == true and meta.invalidated ~= true,
                }
                if meta.invalidated then cache.computedAt = current - ttl end
                state.escapeTopology = cache
                if meta.complete then state.escapeSearch = nil end
            end
        end)
        if meta and SC.Performance and type(SC.Performance.record) == "function" then
            SC.Performance.record("perception.escape", U.idOf(actor),
                durationNowMs() - started,
                meta.used or 0, false)
            if not meta.complete then
                SC.Performance.markYield("perception.escape", U.idOf(actor), meta.used)
            end
        end
    end
    state.escapeImmediateCount = tonumber(immediateCount) or 0

    -- Geometry is cached briefly; live danger is never cached. A moving threat
    -- therefore changes the preferred exit on every reflex pulse without paying
    -- for another flood-fill until the topology TTL or origin changes.
    local escapeScoreStarted = durationNowMs()
    local candidates = {}
    local threatPositions = {}
    local positioned = {}
    local function addThreatPosition(threat)
        if threat.actor and positioned[threat.actor] then return end
        local tx, ty, tz = tonumber(threat.x), tonumber(threat.y), tonumber(threat.z)
        if (threat == human and threat.visible == true) or tx == nil then
            tx, ty, tz = U.position(threat.actor)
        end
        if tx ~= nil then
            threatPositions[#threatPositions + 1] = { x = tx, y = ty, z = tz or 0 }
            if threat.actor then positioned[threat.actor] = true end
        end
    end
    for _, threat in ipairs(threats or {}) do addThreatPosition(threat) end
    -- Human positions affect escape safety without entering undead threat
    -- counts, bite assistance or zombie attack selection.
    if human then addThreatPosition(human) end
    local destinationRadius = tonumber(U.config("combatRetreatDestinationThreatRadius")) or 5
    local destinationRadiusSq = destinationRadius * destinationRadius
    local corridorRadius = tonumber(U.config("combatRetreatCorridorThreatRadius")) or 4.5
    local corridorRadiusSq = corridorRadius * corridorRadius
    local cohesionX, cohesionY, cohesionZ
    if cohesionAnchor then cohesionX, cohesionY, cohesionZ = U.position(cohesionAnchor) end
    for _, raw in ipairs(offStairs(cache.raw)) do
        local square = raw.square
        local sx, sy, sz = tonumber(raw.x), tonumber(raw.y), tonumber(raw.z)
        if sx == nil then sx, sy, sz = U.position(square) end
        local danger, corridorDanger, nearest = 0, 0, math.huge
        if sx ~= nil then
            local corridorNear = {}
            local corridorRemaining = #threatPositions
            local node, guard = raw, 0
            while type(node) == "table" and guard < 16
                and corridorRemaining > 0 do
                if (tonumber(node.distance) or 0) > 0 then
                    local nx, ny, nz = tonumber(node.x), tonumber(node.y),
                        tonumber(node.z)
                    if nx == nil then nx, ny, nz = U.position(node.square) end
                    if nx ~= nil then
                        for index, threat in ipairs(threatPositions) do
                            if corridorNear[index] ~= true then
                                local ndx, ndy = nx - threat.x, ny - threat.y
                                local ndz = (nz or 0) - threat.z
                                if ndx * ndx + ndy * ndy + ndz * ndz * 9
                                    <= corridorRadiusSq then
                                    corridorNear[index] = true
                                    corridorRemaining = corridorRemaining - 1
                                end
                            end
                        end
                    end
                end
                node, guard = node.parent, guard + 1
            end
            for index, threat in ipairs(threatPositions) do
                local dx, dy, dz = sx - threat.x, sy - threat.y, (sz or 0) - threat.z
                local threatDistanceSq = dx * dx + dy * dy + dz * dz * 9
                if threatDistanceSq < nearest then nearest = threatDistanceSq end
                if threatDistanceSq <= destinationRadiusSq then danger = danger + 1 end
                -- Any node inside the corridor radius is equivalent to the
                -- minimum-distance test, including the old 16-node limit.
                if corridorNear[index] == true then
                    corridorDanger = corridorDanger + 1
                end
            end
        end
        local cohesionDistance, cohesionScore, outsideCohesion = nil, 0, false
        if cohesionAnchor and sx ~= nil then
            if cohesionX ~= nil
                and math.floor(cohesionZ or 0) == math.floor(sz or 0) then
                cohesionDistance = math.sqrt((sx - cohesionX) ^ 2
                    + (sy - cohesionY) ^ 2)
                local soft = tonumber(U.config("combatFollowRetreatSoftLeash")) or 10
                local hard = math.max(soft,
                    tonumber(U.config("combatFollowRetreatHardLeash")) or 14)
                local delta = (tonumber(currentCohesionDistance) or cohesionDistance)
                    - cohesionDistance
                cohesionScore = delta
                        * (tonumber(U.config("combatRetreatCohesionWeight")) or 8)
                    - math.max(0, cohesionDistance - soft)
                        * (tonumber(U.config("combatRetreatCohesionPenalty")) or 12)
                outsideCohesion = cohesionDistance > hard
                    and cohesionDistance >= (tonumber(currentCohesionDistance) or 0) - 0.25
            end
        end
        if raw.outdoors == nil then raw.outdoors = squareIsOutdoor(square) end
        candidates[#candidates + 1] = {
            square = square,
            topologyNode = raw,
            distance = raw.distance,
            traversalCost = raw.traversalCost,
            requiresNative = raw.requiresNative == true,
            danger = danger,
            corridorDanger = corridorDanger,
            outdoors = raw.outdoors,
            nearestThreatSq = nearest,
            cohesionDistance = cohesionDistance,
            outsideCohesion = outsideCohesion,
            score = (tonumber(raw.distance) or 0) * 3
                + math.min(nearest, 100) * 0.15 - danger * 20
                - corridorDanger
                    * (tonumber(U.config("combatRetreatCorridorDangerPenalty")) or 18)
                + cohesionScore - (outsideCohesion and 1000 or 0)
                + (raw.outdoors and 12 or 0)
                - math.max(0, (tonumber(raw.traversalCost) or 0)
                    - (tonumber(raw.distance) or 0)) * 0.5,
        }
    end
    table.sort(candidates, function(a, b) return a.score > b.score end)
    if SC.Performance then SC.Performance.record("perception.escape.score", nil,
        durationNowMs() - escapeScoreStarted) end
    local limit = math.min(tonumber(U.config("perceptionExitLimit")) or 16,
        tonumber(U.config("escapeValidatedCandidateLimit")) or 1)
    local verified, attempts, rejected = {}, 0, false
    local escapeValidationStarted = durationNowMs()
    for _, candidate in ipairs(candidates) do
        if #verified >= limit or attempts >= limit then break end
        attempts = attempts + 1
        local valid = type(SC.Topology.validateEscapeNode) == "function"
            and SC.Topology.validateEscapeNode(actor, candidate.topologyNode, {})
        if valid == true then
            candidate.topologyNode = nil
            verified[#verified + 1] = candidate
        else
            rejected = true
        end
    end
    if rejected and #verified == 0 then
        cache.computedAt = current - ttl
        state.escapeTopology = cache
    end
    if SC.Performance then SC.Performance.record("perception.escape.validate", nil,
        durationNowMs() - escapeValidationStarted) end
    return verified, cache.exits or {}, {
        processed = cache.processed or 0,
        originKey = cache.originKey,
        signature = cache.signature,
        computedAt = cache.computedAt,
        candidateValidationAttempts = attempts,
    }
end

Senses._collectEscapeSquaresForTests = collectEscapeSquares

local function directionalThreats(actor, threats, immediate)
    local U = util()
    local ax, ay, az = U.position(actor)
    local sectors = { north = 0, east = 0, south = 0, west = 0 }
    local closeCount, closeImmediateCount = 0, 0
    local closeRadius = U.config("combatCloseThreatRadius") or 4.5
    local closeRadiusSq = closeRadius * closeRadius
    if not ax then return sectors, 0, 0, 0 end
    for _, threat in ipairs(threats) do
        if (threat.distanceSq or math.huge) <= closeRadiusSq and threat.actor
            and U.sameFloor(actor, threat.actor) then
            local tx, ty = U.position(threat.actor)
            if tx then
                local dx, dy = tx - ax, ty - ay
                local sector
                if math.abs(dx) >= math.abs(dy) then sector = dx >= 0 and "east" or "west"
                else sector = dy >= 0 and "south" or "north" end
                sectors[sector] = sectors[sector] + 1
                closeCount = closeCount + 1
            end
        end
    end
    local occupied = 0
    for _, count in pairs(sectors) do if count > 0 then occupied = occupied + 1 end end
    for _, threat in ipairs(immediate or {}) do
        if (threat.distanceSq or math.huge) <= closeRadiusSq then closeImmediateCount = closeImmediateCount + 1 end
    end
    return sectors, occupied, closeCount, closeImmediateCount
end

local function playerCondition(player, threats, actor)
    local U = util()
    if not player then return { available = false, danger = 0 } end
    local danger, immediate = 0, 0
    -- An expedition leader is its own anchor. Zombies near it are already its
    -- own close and immediate threats, not danger to someone it protects;
    -- counting them here lifted a stealth leader's combat above its next leg.
    if player ~= actor then
        for _, threat in ipairs(threats) do
            local distanceSq = U.distanceSq(player, threat.actor)
            if distanceSq <= 36 then danger = danger + (threat.attacking and 2 or 1) end
            if distanceSq <= 4 then immediate = immediate + 1 end
        end
    end
    return {
        available = U.isValidActor(player),
        actor = player,
        health = U.nativeHealth(player),
        danger = danger,
        immediateThreats = immediate,
        square = U.squareOf(player),
    }
end
Senses._playerConditionForTests = playerCondition

local function nextScanOffsets(state, radius, squareBudget)
    return scans().nextOffsets(state, radius, squareBudget)
end

Senses._nextScanOffsetsForTests = nextScanOffsets

local function newScanJob(state, actorSquare, originX, originY, originZ, radius, squareBudget)
    return scans().newJob(
        state, actorSquare, originX, originY, originZ, radius, squareBudget)
end

local function scanJobInvalid(job, originX, originY, originZ, radius, squareBudget)
    return scans().invalid(job, originX, originY, originZ, radius, squareBudget,
        util().config("perceptionScanRebaseDistance") or 2.0)
end

local function appendVisualCandidate(list, seen, actor, prior, discovered, urgent, priority)
    if actor == nil or seen[actor] then return end
    seen[actor] = true
    list[#list + 1] = {
        actor = actor,
        prior = prior,
        discovered = discovered == true,
        urgent = urgent == true,
        priority = priority == true,
    }
end

local function unpackVisualCandidate(value)
    if type(value) == "table" and value.visualCandidate == true then
        return value.actor, value.prior, value.discovered == true, value.urgent == true
    end
    if type(value) == "table" and value.actor ~= nil
        and (value.distanceSq ~= nil or value.visualValidatedAt ~= nil) then
        return value.actor, value, true, false
    end
    return value, nil, true, false
end

-- LOS checks are more expensive than candidate discovery. Keep a persistent
-- FIFO for deferred checks, reserve the current target and immediate contacts,
-- and append contacts checked this pulse behind the pending queue next pulse.
-- This makes a hard per-pulse budget fair instead of repeatedly validating the
-- same first N zombies in a crowded scene.
local function visualCandidateLists(state, currentSnapshot, discovered, combatTarget)
    local priority, ordinary = {}, {}
    local prioritySeen = setmetatable({}, { __mode = "k" })
    local ordinarySeen = setmetatable({}, { __mode = "k" })
    local priorByActor = setmetatable({}, { __mode = "k" })
    currentSnapshot = type(currentSnapshot) == "table" and currentSnapshot or {}

    local function remember(records)
        for _, record in ipairs(records or {}) do
            if record and record.actor then priorByActor[record.actor] = record end
        end
    end
    remember(currentSnapshot.threats)
    remember(currentSnapshot.stealthThreats)
    remember(currentSnapshot.immediateAttackers)

    -- The committed combat target is the one contact that must never wait for
    -- a crowded immediate list; Combat will independently prove LOS again
    -- before authorizing an action.
    if combatTarget ~= nil then
        appendVisualCandidate(priority, prioritySeen, combatTarget,
            priorByActor[combatTarget], false, false, true)
    end
    local deferredOrdinary = {}
    for _, entry in ipairs(state.visualValidationQueue or {}) do
        if entry.urgent == true
            or (entry.prior and immediateThreat(entry.prior,
                (util().config("immediateThreatRadius") or 2.25) ^ 2)) then
            appendVisualCandidate(priority, prioritySeen, entry.actor,
                priorByActor[entry.actor] or entry.prior,
                entry.discovered == true, true, true)
        else
            deferredOrdinary[#deferredOrdinary + 1] = entry
        end
    end
    -- Deferred urgent contacts lead the recycled immediate set. With more than
    -- the hard urgent cap this rotates the tail instead of starving contact 13.
    for _, record in ipairs(currentSnapshot.immediateAttackers or {}) do
        appendVisualCandidate(priority, prioritySeen, record.actor, record,
            false, true, true)
    end
    local nearest = currentSnapshot.nearestThreat
    if nearest and nearest.actor then
        appendVisualCandidate(priority, prioritySeen, nearest.actor, nearest,
            false, false, true)
    end

    local ordinaryDiscoveries = {}
    for _, value in ipairs(discovered or {}) do
        local actor, prior, wasDiscovered, urgent = unpackVisualCandidate(value)
        if urgent then
            appendVisualCandidate(priority, prioritySeen, actor,
                priorByActor[actor] or prior, wasDiscovered, true, true)
        else
            ordinaryDiscoveries[#ordinaryDiscoveries + 1] = {
                actor = actor, prior = prior, discovered = wasDiscovered,
            }
        end
    end

    local function appendOrdinary(actor, prior, wasDiscovered, urgent)
        if actor == nil or prioritySeen[actor] then return end
        local queueCap = math.max(16, math.min(128,
            math.floor(tonumber(util().config("perceptionVisualQueueHardCap")) or 64)))
        if #ordinary >= queueCap then return end
        appendVisualCandidate(ordinary, ordinarySeen, actor,
            priorByActor[actor] or prior, wasDiscovered, urgent, false)
    end
    -- Old deferred entries stay at the head. Contacts handled this pulse are
    -- re-appended from the current snapshot on the next one, behind this tail.
    for _, entry in ipairs(deferredOrdinary) do
        appendOrdinary(entry.actor, entry.prior,
            entry.discovered == true, entry.urgent == true)
    end
    for _, record in ipairs(currentSnapshot.stealthThreats or {}) do
        appendOrdinary(record.actor, record, false, false)
    end
    for _, record in ipairs(currentSnapshot.threats or {}) do
        appendOrdinary(record.actor, record, false, false)
    end
    for _, entry in ipairs(ordinaryDiscoveries) do
        appendOrdinary(entry.actor, entry.prior, entry.discovered, false)
    end
    return priority, ordinary
end

local function retainedVisualRecord(actor, prior, current, observerX, observerY, observerZ)
    local U = util()
    if type(prior) ~= "table" or prior.visible ~= true or prior.obstructed == true
        or not isActiveZombie(actor) then return nil end
    local validatedAt = tonumber(prior.visualValidatedAt)
    local retention = math.max(0,
        tonumber(U.config("perceptionVisualRetentionMs")) or 250)
    if validatedAt == nil or current - validatedAt > retention then return nil end
    local facts = SC.ZombieFacts.get(actor)
    local x, y, z = facts.x, facts.y, facts.z
    if x == nil or math.floor(z or 0) ~= math.floor(observerZ or 0) then return nil end
    local dx, dy = x - observerX, y - observerY
    local distanceSq = dx * dx + dy * dy
    local radius = tonumber(U.config("perceptionRadius")) or 24
    if distanceSq > radius * radius then return nil end
    local record = U.copyShallow(prior)
    record.x, record.y, record.z = x, y, z
    record.square = facts.square
    record.distanceSq, record.distance = distanceSq, math.sqrt(distanceSq)
    record.visualDeferred, record.recentlyVisible = true, true
    return record
end

local function validateVisualCandidates(actor, player, actorSquare, state, currentSnapshot,
        discovered, threatLimit, immediateRadiusSq, current, combatTarget)
    local U = util()
    local set = threatSets().new(threatLimit, immediateRadiusSq,
        U.config("perceptionAttackCommitRadius") or 1.5)
    local heard, checks, urgentChecks, deferred = nil, 0, 0, 0
    local limit = math.max(4,
        math.floor(tonumber(U.config("perceptionVisualChecksPerSlice")) or 16))
    local urgentCap = math.max(4,
        math.floor(tonumber(U.config("perceptionImmediateVisualHardCap")) or 12))
    local deadline = durationNowMs()
        + (tonumber(U.config("perceptionVisualSliceMs")) or 1.0)
    local priority, ordinary = visualCandidateLists(
        state, currentSnapshot, discovered, combatTarget)
    local topology = SC.Topology
    local reads
    if (#priority > 0 or #ordinary > 0) and topology
        and type(topology.newStrikeBarrierReadScope) == "function" then
        reads = topology.newStrikeBarrierReadScope()
    end
    local pending = {}
    local pendingCap = math.max(16, math.min(128,
        math.floor(tonumber(U.config("perceptionVisualQueueHardCap")) or 64)))
    local observerX, observerY, observerZ = U.position(actor)

    local function inspect(entry, forced)
        local zombie = entry.actor
        local urgent = entry.urgent == true
            or (entry.prior and immediateThreat(entry.prior, immediateRadiusSq))
        if (urgent and urgentChecks >= urgentCap)
            or (not forced and not urgent and (checks >= limit
                or (checks >= 4 and durationNowMs() >= deadline))) then
            if #pending < pendingCap then pending[#pending + 1] = entry end
            deferred = deferred + 1
            return
        end
        if not isActiveZombie(zombie) then return end
        checks = checks + 1
        if urgent then urgentChecks = urgentChecks + 1 end
        local record = threatRecord(actor, player, zombie, actorSquare, reads)
        record.visualValidatedAt = current
        if record.visible and not record.obstructed then
            threatSets().add(set, record, entry.discovered)
        else
            local audible, activity = zombieAudible(actor, zombie, record)
            if audible then
                local candidate = heardThreatRecord(actor, zombie, record, current, activity)
                if not heard or candidate.strength > heard.strength then heard = candidate end
            end
        end
    end

    for _, entry in ipairs(priority) do inspect(entry, true) end
    for _, entry in ipairs(ordinary) do inspect(entry, false) end
    state.visualValidationQueue = #pending > 0 and pending or nil

    -- Keep only very recently proven contacts while their fair-queue turn is
    -- pending. The current target and melee contacts never rely on this grace;
    -- they are force-checked above. This avoids crowd-size flicker without
    -- turning old sightings into wall-penetrating omniscience.
    if observerX ~= nil then
        local retentionLimit = math.max(0, math.min(threatLimit,
            math.floor(tonumber(U.config("perceptionVisualRetentionLimit")) or 16)))
        for index = 1, math.min(#pending, retentionLimit) do
            local entry = pending[index]
            local retained = retainedVisualRecord(entry.actor, entry.prior, current,
                observerX, observerY, observerZ)
            if retained then threatSets().add(set, retained, false) end
        end
    end
    local result = threatSets().finish(set)
    result.visualChecks, result.visualDeferred = checks, deferred
    return result.threats, result.immediate, result.fenced, result.stealth,
        result.grounded, heard, result
end

local function liveThreatLists(actor, player, actorSquare, job, threatLimit,
        immediateRadiusSq, current, state, combatTarget)
    return validateVisualCandidates(actor, player, actorSquare, state,
        state.current, job.stealthThreats, threatLimit, immediateRadiusSq,
        current, combatTarget)
end

local function eachMovingObjectRotated(state, square, maximum, callback)
    local U = util()
    local objects, available = U.call(square, "getMovingObjects")
    if not available or objects == nil or not SC.NativeList then return 0 end
    local count = SC.NativeList.size(objects)
    if count <= 0 then return 0 end
    state.reflexObjectCursors = state.reflexObjectCursors
        or setmetatable({}, { __mode = "k" })
    local start = math.floor(tonumber(state.reflexObjectCursors[square]) or 0) % count
    local used = math.min(count, math.max(0, math.floor(tonumber(maximum) or count)))
    for offset = 0, used - 1 do
        local value, found = SC.NativeList.get(objects, (start + offset) % count)
        if found then callback(value) end
    end
    state.reflexObjectCursors[square] = (start + used) % count
    return used
end

-- Safety-sensitive consumers must not reinterpret the scanner's internal
-- fields independently. A negative conclusion is valid only for the current,
-- fully discovered and fully LOS-validated observation.
function Senses.isCompleteObservation(snapshot, maximumAgeMs)
    if type(snapshot) ~= "table" or snapshot.valid ~= true then
        return false, "danger_check_unavailable"
    end
    if (tonumber(snapshot.threatCount) or 0) > 0 or #(snapshot.stairIncoming or {}) > 0 then
        return false, "danger_nearby"
    end
    if snapshot.scanComplete ~= true or snapshot.scanDiscoveryComplete ~= true
        or snapshot.scanVisualComplete ~= true then
        return false, "danger_check_pending"
    end
    local native = snapshot.nativeDiscovery
    if type(native) == "table"
        and (native.complete ~= true or native.freshComplete ~= true) then
        return false, "danger_check_pending"
    end
    local observedAt = tonumber(snapshot.time)
    local current = util().nowMs()
    maximumAgeMs = math.max(100, tonumber(maximumAgeMs)
        or tonumber(util().config("perceptionSafetyFreshMs")) or 1500)
    if observedAt == nil or observedAt > current + 1000
        or current - observedAt > maximumAgeMs then
        return false, "danger_check_stale"
    end
    return true
end

-- A complete native roster with no zombie in perception range on this floor,
-- a nearby-square scan that finished uncapped, nothing seen or heard recently
-- and nothing on the stairs leaves seconds before anything can reach melee
-- range: even a sprinter needs more than three to cover 24 tiles. The next
-- reflex then waits the quiet interval.
local function reflexInterval(U, state, snapshot, nearbyComplete, candidates, discovery)
    local quiet = nearbyComplete == true
        and type(discovery) == "table" and discovery.freshComplete == true
        and #(candidates or {}) == 0 and (tonumber(snapshot.threatCount) or 0) == 0
        and #(snapshot.stairIncoming or {}) == 0
        and state.lastKnownDanger == nil and state.lastHeardDanger == nil
    if quiet then return math.max(100, tonumber(U.config("perceptionReflexQuietIntervalMs")) or 400) end
    return math.max(25, tonumber(U.config("perceptionReflexIntervalMs")) or 100)
end
Senses._reflexIntervalForTests = reflexInterval

function Senses.snapshot(actor, player, runtime)
    local U = util()
    if not U or not U.isValidActor(actor) then
        return {
            valid = false,
            threats = {}, immediateAttackers = {}, fencedThreats = {}, groundedThreats = {},
            heardThreats = {}, heardThreatCount = 0,
            sounds = {}, exits = {}, escapeSquares = {}, allies = {},
            protectedActors = {},
            player = { available = false, danger = 0 },
        }
    end

    local rootRuntime = U.actorState(actor, runtime)
    rootRuntime.senses = rootRuntime.senses or {}
    local state = rootRuntime.senses
    local now = U.nowMs()
    local startedAt = durationNowMs()
    local actorSquare = U.squareOf(actor)
    local originX, originY, originZ = U.position(actorSquare)
    local radius = U.config("perceptionRadius") or 24
    local squareBudget = U.config("perceptionSquareBudget") or 240
    local threatLimit = U.config("perceptionThreatLimit") or 32
    local immediateRadiusSq = (U.config("immediateThreatRadius") or 2.25) ^ 2

    local nativeCandidates, nativeMeta = scans().nativeCandidates(actor, state, radius,
        U.config("perceptionNativeCandidatesPerSlice") or 64,
        durationNowMs() + (tonumber(U.config("perceptionNativeSliceMs")) or 0.75),
        durationNowMs)
    for _, candidate in ipairs(nativeCandidates or {}) do
        rememberALifeNpc(state, actor, candidate, now, radius * radius)
    end
    local job = state.scanJob
    local invalid, invalidReason, rebaseDistance = scanJobInvalid(
        job, originX, originY, originZ, radius, squareBudget)
    if nativeCandidates ~= nil then
        -- Native discovery needs no 240-square schedule allocation or rebasing;
        -- a moving observer keeps advancing the bounded native-list cursor.
        job = { offsets = {}, index = 1, scannedSquares = 0, outerSampled = 0,
            stealthThreats = {}, seen = {}, coverage = { native = true } }
    elseif invalid then
        if invalidReason == "movement" then
            state.scanRebaseCount = (state.scanRebaseCount or 0) + 1
            state.lastScanRebaseDistance = rebaseDistance
            state.lastScanRebaseAt = now
        end
        job = newScanJob(state, actorSquare, originX, originY, originZ, radius, squareBudget)
        state.scanJob = job
    end
    local requested = math.max(0, #job.offsets - job.index + 1)
    local granted = requested
    if nativeCandidates == nil and SC.Performance and type(SC.Performance.claimUnits) == "function" then
        granted = SC.Performance.claimUnits("perception", requested, false)
    end
    local processed = 0
    local function inspectSquare(square, band)
        if square then
            job.scannedSquares = job.scannedSquares + 1
            if band == "outer" then job.outerSampled = job.outerSampled + 1 end
            local sx, sy, sz = U.position(square)
            local cacheKey = sx and (tostring(sx) .. ":" .. tostring(sy) .. ":" .. tostring(sz)) or nil
            local movingObjects = cacheKey and SC.Performance
                and type(SC.Performance.cacheGet) == "function"
                and SC.Performance.cacheGet("perception-square", cacheKey, now) or nil
            if movingObjects == nil then
                movingObjects = {}
                U.squareMovingObjects(square, function(movingObject)
                    movingObjects[#movingObjects + 1] = movingObject
                end, 12)
                if cacheKey and SC.Performance and type(SC.Performance.cachePut) == "function" then
                    SC.Performance.cachePut("perception-square", cacheKey, movingObjects,
                        U.config("performanceCacheTtlMs") or 250, now)
                end
            end
            for _, movingObject in ipairs(movingObjects) do
                rememberALifeNpc(state, actor, movingObject, now, radius * radius)
                if #job.stealthThreats >= threatLimit then return false end
                if not job.seen[movingObject] and isActiveZombie(movingObject) then
                    job.seen[movingObject] = true
                    local record = threatRecord(actor, player, movingObject, actorSquare)
                    local audible = zombieAudible(actor, movingObject, record)
                    -- Keep only contacts the companion could actually perceive.
                    -- A silent zombie hidden in another room is reconsidered on a
                    -- later scan, but does not consume the current threat budget.
                    if (record.visible or audible) and #job.stealthThreats < threatLimit then
                        job.stealthThreats[#job.stealthThreats + 1] = record
                    end
                    if record.visible and not record.obstructed then
                        job.threats[#job.threats + 1] = record
                        if immediateThreat(record, immediateRadiusSq) then
                            job.immediate[#job.immediate + 1] = record
                        end
                        if record.fenced then job.fenced[#job.fenced + 1] = record end
                    end
                end
            end
        end
    end

    if nativeCandidates ~= nil then
        job.stealthThreats, job.seen = nativeCandidates,
            setmetatable({}, { __mode = "k" })
        processed = nativeMeta.processed or 0
        job.index = #job.offsets + 1
        state.nativeDiscovery = nativeMeta
    end
    while nativeCandidates == nil and processed < granted and job.index <= #job.offsets
        and #job.stealthThreats < threatLimit do
        local offset = job.offsets[job.index]
        job.index = job.index + 1
        processed = processed + 1
        inspectSquare(U.gridSquare(job.originX + offset.x, job.originY + offset.y,
            job.originZ + (offset.z or 0)), offset.band)
    end
    -- A saturated detail list ends this bounded job. Leaving its index parked
    -- would replay the same offsets forever and also freeze the coverage cursor.
    if #job.stealthThreats >= threatLimit then job.index = #job.offsets + 1 end

    local sliceComplete = job.index > #job.offsets or #job.stealthThreats >= threatLimit
    local threats, immediate, fenced, stealthThreats, groundedThreats, heard,
        threatMeta = liveThreatLists(
        actor, player, actorSquare, job, threatLimit, immediateRadiusSq, now,
        state, rootRuntime.combatTarget)
    local discoveryComplete = nativeMeta ~= nil
        and nativeMeta.complete == true and nativeMeta.freshComplete == true
        or nativeMeta == nil and sliceComplete
    local visualComplete = (tonumber(threatMeta.visualDeferred) or 0) == 0
        and state.visualValidationQueue == nil
    local complete = discoveryComplete and visualComplete
    local scanProgress
    if nativeMeta then
        local total = math.max(0, tonumber(nativeMeta.count) or 0)
        local pending = math.max(0, tonumber(nativeMeta.pending) or 0)
        scanProgress = total > 0 and math.max(0, math.min(1, 1 - pending / total))
            or (complete and 1 or 0)
    else
        scanProgress = #job.offsets > 0
            and math.min(1, (job.index - 1) / #job.offsets) or 1
    end

    local relationshipsFresh = state.alifeNpcsDirty == true or not state.allies
        or now - (state.alliesAt or 0) > 250
    local allies, protectedActors, externalThreat =
        state.allies, state.protectedActors, state.externalThreat
    if relationshipsFresh then
        allies, protectedActors, externalThreat = collectRelationships(actor, player,
            state.alifeNpcs, now)
        state.allies, state.protectedActors, state.externalThreat, state.alliesAt =
            allies, protectedActors, externalThreat, now
        state.alifeNpcsDirty = false
    end
    local escapeSquares, exits, escapeMeta = collectEscapeSquares(
        actor, threats, state, now, #immediate, player, externalThreat)
    local threatSectors, occupiedThreatSectors, closeThreatCount, closeImmediateCount =
        directionalThreats(actor, threats, immediate)
    local recentSounds = relevantSounds(actor, rootRuntime.sounds, now)
    local strongest = threats[1]
    if strongest then
        local tx, ty, tz = U.position(strongest.actor)
        -- Store the observed square, not the live actor. Otherwise a zombie that
        -- walks behind a wall drags its "last seen" marker along in real time.
        state.lastKnownDanger = {
            x = tx, y = ty, z = tz,
            square = strongest.square,
            score = strongest.score,
            seenAt = now,
            visible = true,
            obstructed = false,
        }
    elseif state.lastKnownDanger and now - state.lastKnownDanger.seenAt > (U.config("lastKnownThreatMs") or 5000) then
        state.lastKnownDanger = nil
    end
    if heard then
        state.lastHeardDanger = heard
    elseif state.lastHeardDanger
        and now - (tonumber(state.lastHeardDanger.heardAt) or 0)
            > (U.config("heardThreatMemoryMs") or 5000) then
        state.lastHeardDanger = nil
    end
    local heardThreats = {}
    if state.lastHeardDanger then
        local remembered = U.copyShallow(state.lastHeardDanger)
        remembered.ageMs = now - (tonumber(remembered.heardAt) or now)
        heardThreats[1] = remembered
    end

    local actorRoom, actorRoomOk = U.call(actorSquare, "getRoom")
    local snapshot = {
        valid = true,
        time = now,
        actor = actor,
        origin = { x = originX, y = originY, z = originZ, square = actorSquare },
        radius = radius,
        scannedSquares = job.scannedSquares,
        outerSampled = job.outerSampled,
        scanCoverage = job.coverage,
        scanComplete = complete,
        scanDiscoveryComplete = discoveryComplete,
        scanVisualComplete = visualComplete,
        scanProgress = scanProgress,
        scanRebaseCount = state.scanRebaseCount or 0,
        lastScanRebaseDistance = state.lastScanRebaseDistance,
        lastScanRebaseAt = state.lastScanRebaseAt,
        discoveryMode = nativeMeta and "native_cursor" or "grid_fallback",
        nativeDiscovery = nativeMeta,
        visualChecks = threatMeta.visualChecks or 0,
        visualDeferred = threatMeta.visualDeferred or 0,
        threats = threats,
        stairIncoming = SC.StairCombat and SC.StairCombat.incoming(actor, state, now) or {},
        stealthThreats = stealthThreats,
        groundedThreats = groundedThreats,
        immediateAttackers = immediate,
        fencedThreats = fenced,
        threatCount = #threats,
        threatOverflow = threatMeta.threatOverflow,
        immediateCount = #immediate,
        immediateOverflow = threatMeta.immediateOverflow,
        pressure = #immediate * 1.5 + math.max(0, #threats - #immediate) * 0.35,
        directionalPressure = closeImmediateCount * 1.8
            + math.max(0, closeThreatCount - closeImmediateCount) * 0.55
            + math.max(0, occupiedThreatSectors - 1) * 0.6,
        closeThreatCount = closeThreatCount,
        closeImmediateCount = closeImmediateCount,
        threatSectors = threatSectors,
        occupiedThreatSectors = occupiedThreatSectors,
        nearestThreat = threats[1],
        lastKnownDanger = state.lastKnownDanger,
        heardThreats = heardThreats,
        heardThreatCount = #heardThreats,
        lastHeardDanger = heardThreats[1],
        sounds = recentSounds,
        strongestSound = recentSounds[1],
        exits = exits,
        escapeSquares = escapeSquares,
        escapeOriginKey = escapeMeta.originKey,
        escapeTopologySignature = escapeMeta.signature,
        escapeComputedAt = escapeMeta.computedAt,
        escapeProcessedNodes = escapeMeta.processed,
        allies = allies or {},
        protectedActors = protectedActors or {},
        humanThreat = externalThreat,
        -- Follow downtime is permitted only after the actor has actually
        -- entered a room. This field was consumed by decisions but was not
        -- previously populated, so outdoor and indoor idle were indistinct.
        indoors = actorRoomOk and actorRoom ~= nil,
    }
    snapshot.player = playerCondition(player, threats, actor)
    -- One derivation for both writers: a full scan and a reflex refresh must
    -- not disagree about the same facts. This also sets encircled, which no
    -- longer follows from an empty escape list plus two zombies anywhere in
    -- sight -- a search that has not run is not proof of being surrounded.
    sampleThreatMotion(actor, state, threats, now)
    local observerX, observerY, observerZ = U.position(actor)
    SC.CombatThreatModel.apply(snapshot, {
        actorX = observerX, actorY = observerY, actorZ = observerZ,
        immediateCount = #immediate,
        closeThreatCount = closeThreatCount,
        closeImmediateCount = closeImmediateCount,
        occupiedThreatSectors = occupiedThreatSectors,
        visibleCount = #threats,
        threats = threats,
        escapeSquares = escapeSquares,
    })
    state.current = snapshot
    -- A full snapshot already performs the same bounded native discovery, LOS
    -- validation and escape refresh as the immediate pass. Satisfy this reflex
    -- interval here so Decision.update does not repeat all of that work in the
    -- same frame.
    state.nextReflexAt = now + math.max(25,
        tonumber(U.config("perceptionReflexIntervalMs")) or 100)
    state.allies, state.protectedActors = snapshot.allies, snapshot.protectedActors
    if complete then
        if nativeCandidates == nil then state.scanJob = nil end
        state.lastCompleteAt = now
    elseif SC.Performance and type(SC.Performance.markYield) == "function" then
        SC.Performance.markYield("perception", U.idOf(actor), processed)
    end
    if SC.Performance and type(SC.Performance.record) == "function" then
        SC.Performance.record("perception", U.idOf(actor),
            durationNowMs() - startedAt, processed, false)
    end
    return snapshot
end

-- The broad perception scan is deliberately sliced and cached, but a zombie can
-- enter melee range while that scan is still walking its outer frontier. This
-- bounded reflex pass revalidates known contacts and inspects only squares whose
-- bounds overlap the immediate radius. It never promotes an audible contact into
-- an actor target, preserving the wall/LOS contract.
function Senses.refreshImmediate(actor, player, snapshot, runtime)
    local U = util()
    if not U or not U.isValidActor(actor) or type(snapshot) ~= "table" then
        return snapshot
    end
    -- Negative counts are an explicit synthetic/no-candidate sentinel used by
    -- diagnostic callers; do not replace that contract with a world scan.
    if tonumber(snapshot.threatCount) and tonumber(snapshot.threatCount) < 0 then
        return snapshot
    end
    -- Untimestamped tables are caller-owned synthetic assessments. Production
    -- snapshots always carry a scan/reflex clock; preserving this distinction
    -- keeps tests, tools and scripted encounters deterministic.
    if tonumber(snapshot.time) == nil and tonumber(snapshot.reflexTime) == nil then
        return snapshot
    end
    local rootRuntime = U.actorState(actor, runtime)
    rootRuntime.senses = rootRuntime.senses or {}
    local state = rootRuntime.senses
    local now = U.nowMs()
    if now < (state.nextReflexAt or 0) and state.current then return state.current end
    if state.lastHeardDanger == nil and type(snapshot.lastHeardDanger) == "table" then
        state.lastHeardDanger = U.copyShallow(snapshot.lastHeardDanger)
    end
    if state.lastKnownDanger == nil and type(snapshot.lastKnownDanger) == "table" then
        state.lastKnownDanger = U.copyShallow(snapshot.lastKnownDanger)
    end
    state.nextReflexAt = now + math.max(25,
        tonumber(U.config("perceptionReflexIntervalMs")) or 100)
    local startedAt = durationNowMs()
    local function recordReflexPhase(name, phaseStarted)
        if SC.Performance and type(SC.Performance.record) == "function" then
            SC.Performance.record("perception.reflex." .. name, nil,
                durationNowMs() - phaseStarted)
        end
    end
    local actorSquare = U.squareOf(actor)
    local ax, ay, az = U.position(actor)
    if ax == nil or not actorSquare then return snapshot end
    local radius = math.max(0.5, tonumber(U.config("perceptionReflexRadius")) or 2.25)
    local radiusSq = radius * radius
    local immediateRadiusSq = (U.config("immediateThreatRadius") or 2.25) ^ 2
    local threatLimit = U.config("perceptionThreatLimit") or 32
    local phaseStarted = durationNowMs()
    local discovered, discoveryMeta = scans().nativeCandidates(actor, state,
        U.config("perceptionRadius") or 24, U.config("perceptionNativeCandidatesPerSlice") or 64,
        durationNowMs() + (tonumber(U.config("perceptionNativeSliceMs")) or 0.75),
        durationNowMs)
    recordReflexPhase("native-candidates", phaseStarted)
    if discoveryMeta then state.nativeDiscovery = discoveryMeta end
    local visualCandidates = {}
    local visualCandidateSeen = setmetatable({}, { __mode = "k" })
    local nearbyCandidateSeen = setmetatable({}, { __mode = "k" })
    local visualCandidateCap = math.max(16, math.min(96,
        math.floor(tonumber(U.config("perceptionReflexCandidateHardCap")) or 48)))
    local nearbyCandidateCap = math.max(8, math.min(48,
        math.floor(tonumber(U.config("perceptionReflexNearbyHardCap")) or 32)))
    local nearbyCandidates = 0
    for _, candidate in ipairs(discovered or {}) do
        if candidate and visualCandidateSeen[candidate] == nil
            and #visualCandidates < visualCandidateCap then
            visualCandidates[#visualCandidates + 1] = candidate
            visualCandidateSeen[candidate] = #visualCandidates
        end
    end

    phaseStarted = durationNowMs()
    local originX, originY = math.floor(ax), math.floor(ay)
    local reach = math.ceil(radius) + 1
    local squareOffsets = {}
    for dx = -reach, reach do
        for dy = -reach, reach do
            local sx, sy = originX + dx, originY + dy
            local nearestX = math.max(sx, math.min(ax, sx + 1))
            local nearestY = math.max(sy, math.min(ay, sy + 1))
            local boundsDx, boundsDy = nearestX - ax, nearestY - ay
            local boundsDistanceSq = boundsDx * boundsDx + boundsDy * boundsDy
            if boundsDistanceSq <= radiusSq then
                squareOffsets[#squareOffsets + 1] = {
                    x = sx, y = sy, distanceSq = boundsDistanceSq,
                }
            end
        end
    end
    table.sort(squareOffsets, function(left, right)
        if left.distanceSq == right.distanceSq then
            if left.x == right.x then return left.y < right.y end
            return left.x < right.x
        end
        return left.distanceSq < right.distanceSq
    end)
    local scanned, inspectedObjects = 0, 0
    local objectHardCap = math.max(32, math.min(256,
        math.floor(tonumber(U.config("perceptionReflexMovingObjectHardCap")) or 128)))
    local perSquareCap = math.max(8, math.min(96,
        math.floor(tonumber(U.config("perceptionReflexObjectsPerSquare")) or 48)))
    local squareCursor = math.max(1,
        math.floor(tonumber(state.reflexSquareCursor) or 1))
    if squareCursor > #squareOffsets then squareCursor = 1 end
    local visitedOffsets, nearbyCapped = 0, false
    while visitedOffsets < #squareOffsets and nearbyCandidates < nearbyCandidateCap
        and inspectedObjects < objectHardCap do
        local index = ((squareCursor + visitedOffsets - 1) % #squareOffsets) + 1
        local offset = squareOffsets[index]
        local square = U.gridSquare(offset.x, offset.y, az)
        visitedOffsets = visitedOffsets + 1
        if square then
            scanned = scanned + 1
            local allowance = math.min(perSquareCap, objectHardCap - inspectedObjects)
            local inspected = eachMovingObjectRotated(state, square, allowance, function(value)
                if nearbyCandidates >= nearbyCandidateCap
                    or nearbyCandidateSeen[value] ~= nil
                    or not isActiveZombie(value) then return end
                local vx, vy, vz = U.position(value)
                if vx ~= nil then
                    local dx, dy, dz = vx - ax, vy - ay, (vz or 0) - (az or 0)
                    if dx * dx + dy * dy + dz * dz * 9 <= radiusSq then
                        nearbyCandidateSeen[value] = true
                        nearbyCandidates = nearbyCandidates + 1
                        local urgent = {
                            visualCandidate = true,
                            actor = value,
                            discovered = true,
                            urgent = true,
                        }
                        local existing = visualCandidateSeen[value]
                        if existing ~= nil then
                            visualCandidates[existing] = urgent
                        elseif #visualCandidates < visualCandidateCap then
                            visualCandidates[#visualCandidates + 1] = urgent
                            visualCandidateSeen[value] = #visualCandidates
                        end
                    end
                end
            end)
            inspectedObjects = inspectedObjects + inspected
            if inspected >= allowance then nearbyCapped = true end
        end
    end
    if #squareOffsets > 0 then
        state.reflexSquareCursor = ((squareCursor + math.max(1, visitedOffsets) - 1)
            % #squareOffsets) + 1
    end
    recordReflexPhase("nearby-squares", phaseStarted)

    phaseStarted = durationNowMs()
    local threats, immediate, fenced, stealthThreats, groundedThreats, heard,
        threatMeta = validateVisualCandidates(actor, player, actorSquare, state,
            snapshot, visualCandidates, threatLimit, immediateRadiusSq, now,
            rootRuntime.combatTarget)
    recordReflexPhase("visual-candidates", phaseStarted)
    local visualChecks = threatMeta.visualChecks or 0
    local visualDeferred = threatMeta.visualDeferred or 0
    local added = threatMeta.added
    local visibleCount = threatMeta.visibleCount
    local immediateVisibleCount = threatMeta.immediateVisibleCount
    phaseStarted = durationNowMs()
    local escapeSquares, exits, escapeMeta = collectEscapeSquares(
        actor, threats, state, now, #immediate, player, snapshot.humanThreat)
    recordReflexPhase("escape", phaseStarted)
    phaseStarted = durationNowMs()
    local sectors, occupied, closeCount, closeImmediate =
        directionalThreats(actor, threats, immediate)
    local strongest = threats[1]
    if strongest then
        local tx, ty, tz = U.position(strongest.actor)
        state.lastKnownDanger = {
            x = tx, y = ty, z = tz, square = strongest.square,
            score = strongest.score, seenAt = now,
            visible = true, obstructed = false,
        }
    elseif state.lastKnownDanger
        and now - (tonumber(state.lastKnownDanger.seenAt) or 0)
            > (U.config("lastKnownThreatMs") or 5000) then
        state.lastKnownDanger = nil
    end
    if heard then
        state.lastHeardDanger = heard
    elseif state.lastHeardDanger
        and now - (tonumber(state.lastHeardDanger.heardAt) or 0)
            > (U.config("heardThreatMemoryMs") or 5000) then
        state.lastHeardDanger = nil
    end
    local heardThreats = {}
    if state.lastHeardDanger then
        local remembered = U.copyShallow(state.lastHeardDanger)
        remembered.ageMs = now - (tonumber(remembered.heardAt) or now)
        heardThreats[1] = remembered
    end

    snapshot.reflexTime = now
    snapshot.reflexScannedSquares = scanned
    snapshot.reflexAddedThreats = added
    snapshot.reflexVisualChecks = visualChecks
    snapshot.reflexVisualDeferred = visualDeferred
    snapshot.threats = threats
    snapshot.stairIncoming = SC.StairCombat and SC.StairCombat.incoming(actor, state, now) or {}
    snapshot.stealthThreats = stealthThreats
    snapshot.groundedThreats = groundedThreats
    snapshot.immediateAttackers = immediate
    snapshot.fencedThreats = fenced
    snapshot.threatCount = #threats
    snapshot.threatOverflow = threatMeta.threatOverflow
    snapshot.immediateCount = immediateVisibleCount
    snapshot.immediateOverflow = threatMeta.immediateOverflow
    snapshot.pressure = immediateVisibleCount * 1.5
        + math.max(0, math.min(threatLimit,
            visibleCount - immediateVisibleCount)) * 0.35
    snapshot.directionalPressure = closeImmediate * 1.8
        + math.max(0, closeCount - closeImmediate) * 0.55
        + math.max(0, occupied - 1) * 0.6
    snapshot.closeThreatCount = closeCount
    snapshot.closeImmediateCount = closeImmediate
    snapshot.threatSectors = sectors
    snapshot.occupiedThreatSectors = occupied
    snapshot.nearestThreat = threats[1]
    snapshot.escapeSquares = escapeSquares
    snapshot.exits = exits
    snapshot.escapeOriginKey = escapeMeta.originKey
    snapshot.escapeTopologySignature = escapeMeta.signature
    snapshot.escapeComputedAt = escapeMeta.computedAt
    snapshot.escapeProcessedNodes = escapeMeta.processed
    snapshot.lastKnownDanger = state.lastKnownDanger
    snapshot.heardThreats = heardThreats
    snapshot.heardThreatCount = #heardThreats
    snapshot.lastHeardDanger = heardThreats[1]
    snapshot.player = playerCondition(player, threats, actor)
    sampleThreatMotion(actor, state, threats, now)
    local observerX, observerY, observerZ = U.position(actor)
    SC.CombatThreatModel.apply(snapshot, {
        actorX = observerX, actorY = observerY, actorZ = observerZ,
        immediateCount = immediateVisibleCount,
        closeThreatCount = closeCount,
        closeImmediateCount = closeImmediate,
        occupiedThreatSectors = occupied,
        visibleCount = visibleCount,
        threats = threats,
        escapeSquares = snapshot.escapeSquares,
    })
    recordReflexPhase("derive", phaseStarted)
    state.nextReflexAt = now + reflexInterval(U, state, snapshot,
        not nearbyCapped and visitedOffsets == #squareOffsets, visualCandidates, discoveryMeta)
    state.current = snapshot
    state.reflexCount = (state.reflexCount or 0) + 1
    state.reflexAddedThreats = (state.reflexAddedThreats or 0) + added
    if SC.Performance and type(SC.Performance.record) == "function" then
        SC.Performance.record("perception.reflex", U.idOf(actor),
            durationNowMs() - startedAt, scanned, false)
    end
    return snapshot
end

function Senses.cached(actor, runtime)
    local U = util()
    if not U or not actor then return nil end
    local rootRuntime = type(runtime) == "table" and runtime or U.peekActorState(actor)
    return rootRuntime and rootRuntime.senses and rootRuntime.senses.current or nil
end

function Senses.reset(actor)
    local U = util()
    if actor then
        local runtime = U and U.peekActorState(actor)
        if runtime then runtime.senses = nil end
    else
        sounds = {}
        scans().reset()
        if SC.ZombieFacts then SC.ZombieFacts.reset() end
    end
end

return Senses
