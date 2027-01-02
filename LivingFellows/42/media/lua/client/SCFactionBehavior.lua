-- SPDX-License-Identifier: MIT

local SC = LivingFellows
SC.FactionBehavior = SC.FactionBehavior or {}

local Behavior = SC.FactionBehavior
local actorStates = setmetatable({}, { __mode = "k" })
local groupRosters = setmetatable({}, { __mode = "k" })

local function U()
    return SC.GameplayUtil
end

local function worldHour()
    if type(getGameTime) == "function" then
        local ok, gameTime = pcall(getGameTime)
        if ok and gameTime ~= nil then
            local value, called = U().call(gameTime, "getWorldAgeHours")
            if called and tonumber(value) then return tonumber(value) end
        end
    end
    return U().nowMs() / 3600000
end

local function timeOfDay()
    if type(getGameTime) == "function" then
        local ok, gameTime = pcall(getGameTime)
        if ok and gameTime ~= nil then
            local value, called = U().call(gameTime, "getTimeOfDay")
            if called and tonumber(value) then return tonumber(value) end
        end
    end
    return worldHour() % 24
end

local function stateFor(actor)
    local state = actorStates[actor]
    if not state then
        state = { nextActionAt = 0, nextPatrolAt = 0, patrolIndex = 0,
            humanContact = nil, patrolPoints = nil }
        actorStates[actor] = state
    end
    return state
end

local function invoke(object, methodName, ...)
    local value, called, b, c = U().call(object, methodName, ...)
    return called, value, b, c
end

local function groupFor(actor)
    local affiliation = SC.Factions and SC.Factions.affiliation(actor) or nil
    return affiliation and affiliation.group or nil, affiliation
end

local function factionNavigationIntent(group, intent)
    local prepared = U().copyShallow(intent)
    if not group or not group.id then return prepared end
    prepared.cohortKey = "faction:" .. tostring(group.id)
    local current = U().nowMs()
    local cached = groupRosters[group]
    if not cached or current >= (cached.expires or 0) then
        cached = { participants = {}, expires = current + 250 }
        for _, member in ipairs(group.members or {}) do
            if member.alive ~= false and member.away == nil and member.departed ~= true
                and member.actorId then
                local record = SC.Registry and SC.Registry.byId(member.actorId) or nil
                if record and record.actor and U().isValidActor(record.actor) then
                    cached.participants[#cached.participants + 1] = {
                        actor = record.actor, id = member.actorId,
                    }
                end
            end
        end
        groupRosters[group] = cached
    end
    prepared.groupParticipants = cached.participants
    return prepared
end
Behavior.navigationIntent = factionNavigationIntent

local function memberForActor(group, actor)
    local id = U().idOf(actor)
    for _, member in ipairs(group and group.members or {}) do
        if member.actorId == id then return member end
    end
    return nil
end

local function playerInside(group, player)
    local bounds = group and group.house and group.house.bounds
    if type(bounds) ~= "table" then return false end
    local x, y, z = U().position(player)
    return x ~= nil and z ~= nil and z >= 0 and z <= 2
        and x >= bounds.x1 and x <= bounds.x2 and y >= bounds.y1 and y <= bounds.y2
end

local function territoryDistance(group, value)
    local bounds = group and group.house and group.house.bounds
    local x, y = U().position(value)
    if type(bounds) ~= "table" or x == nil then return math.huge end
    local dx = x < bounds.x1 and bounds.x1 - x or x > bounds.x2 and x - bounds.x2 or 0
    local dy = y < bounds.y1 and bounds.y1 - y or y > bounds.y2 and y - bounds.y2 or 0
    return math.sqrt(dx * dx + dy * dy)
end

-- A placed Folk chases as far as its home's radius; other Folk 20.
local function folkLeash(story)
    local oddballs = SC.Oddballs
    local home = oddballs and type(oddballs.placedHome) == "function" and oddballs.placedHome(story.id) or nil
    return home and home.radius or 20
end

-- A placed add-on group chases as far as its where.radius.
local function pursuitLeash(group)
    local addons = SC.AddonGroups
    return addons and group and group.addon and addons.leash(group)
        or group and (group.archetype == "bandit_camp" or group.standoff == true)
        and (U().config("banditFactionPursuitLeash"))
        or group and type(group.oddball) == "table" and folkLeash(group.oddball)
        or (U().config("factionPursuitLeash"))
end

local function speaker(group)
    local fallback
    for _, member in ipairs(group.members or {}) do
        if member.alive ~= false and member.away == nil and member.departed ~= true
            and member.actorId then
            local record = SC.Registry.byId(member.actorId)
            if record and record.actor then
                if member.role == "leader" then return record.actor end
                fallback = fallback or record.actor
            end
        end
    end
    return fallback
end

local function bark(group, topic, fallback, sourceActor)
    local current = U().nowMs()
    if current < (tonumber(group.nextBarkAt) or 0) then return false end
    local actor = sourceActor or speaker(group)
    if not actor then return false end
    group.nextBarkAt = current + (U().config("factionBarkCooldownMs"))
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        SC.Dialogue.say(actor, topic, nil, nil, { fallback = fallback })
    else
        U().say(actor, fallback)
    end
    return true
end

local function banditBarkNearPlayer(group, actor, player, topic, fallback)
    if not player or U().nowMs() < (tonumber(group.nextBarkAt) or 0) then return false end
    if U().distance(actor, player) > 8 or not U().sameFloor(actor, player) then return false end
    return bark(group, topic, fallback, actor)
end

local collectionSpeech = {
    extortion_afraid = { "faction.extortion.afraid", "They come back every few days. We keep something by the door." },
    extortion_due = { "faction.extortion.due", "They're coming for %1 again." },
    extortion_paid = { "faction.extortion.paid", "They took %1. Now we count what's left." },
    extortion_refused = { "faction.extortion.refused", "We're keeping what's in this house. Turn around." },
    extortion_released = { "faction.extortion.released", "They're finished coming to this door. I think I can sleep tonight." },
    bandit_collection = { "faction.bandit.collection", "We're here for %1. You know the arrangement." },
    bandit_collection_paid = { "faction.bandit.collection_paid", "We'll carry %1 from here. Keep the door shut." },
}

function Behavior.sayExtortion(actor, group, topic, context)
    local speech = collectionSpeech[topic]
    if not speech or type(group) ~= "table" then return false end
    actor = actor or speaker(group)
    if not actor or U().isDead(actor) then return false end
    context = type(context) == "table" and context or {}
    local player = context.player or (type(getSpecificPlayer) == "function" and getSpecificPlayer(0))
    if not player or not U().sameFloor(actor, player) or U().distance(actor, player) > 14 then
        return false
    end
    local label = context.itemLabel or context.resourceLabel or "supplies"
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        return SC.Dialogue.say(actor, speech[1], nil, { label },
            { fallback = speech[2] })
    end
    return U().say(actor, (string.gsub(speech[2], "%%1", function() return label end))) == true
end

-- When the player began to aim inside a home, and homes whose alarm is off.
local aimStarted, quietHomes = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
local AIM_AGAIN_MS = 5000

local function aimedBefore(group)
    for _, offense in ipairs(group.offenses or {}) do
        if offense.kind == "aim" and offense.forgiven ~= true then return true end
    end
    return false
end

-- Every resident asks, several times a second. The first aim is an offense at
-- once. After that the player gets time to lower the weapon, so one aim cannot
-- count once for each person in the room.
local function aimOffends(group, played)
    local since = aimStarted[group]
    if not since then
        aimStarted[group] = played
        return not aimedBefore(group)
    end
    if played - since < AIM_AGAIN_MS then return false end
    aimStarted[group] = played
    return true
end

-- Bare hands are no weapon, and the right mouse button also opens menus.
local function pointsWeapon(player)
    local aimingOk, aiming = invoke(player, "isAiming")
    if not aimingOk or aiming ~= true then return false end
    local handOk, held = invoke(player, "getPrimaryHandItem")
    return not handOk or held ~= nil and U().instanceOf(held, "HandWeapon") == true
end

local function updateTerritory(group, player)
    if not quietHomes[group] and group.house and group.house.anchor then
        quietHomes[group] = true
        SC.Factions.quietHome(group.house.anchor)
    end
    local distance = territoryDistance(group, player)
    local outer = U().config("factionWarningOuterRadius")
    local inner = U().config("factionWarningInnerRadius")
    local current = U().nowMs()
    local hasAccess = SC.FactionContracts
        and type(SC.FactionContracts.hasAccess) == "function"
        and SC.FactionContracts.hasAccess(group, player) == true
    -- An open house lets the player in, but it is no invitation: it grants no
    -- guest rights, and it ends when the household turns hostile.
    local manner = SC.AddonGroups and SC.AddonGroups.visitors and SC.AddonGroups.visitors(group)
    if (manner == "welcome" or manner == "ignore") and group.standing ~= "Hostile" then hasAccess = true end
    if distance <= outer then
        SC.Factions.markDiscovered(group.id)
        if not hasAccess and (not group.warningLevel or group.warningLevel < 1) then
            group.warningLevel = 1
            bark(group, "faction.warn.outer", "Stay away. This house is occupied.")
        end
    end
    if not hasAccess and distance <= inner and (group.warningLevel or 0) < 2 then
        group.warningLevel = 2
        group.nextBarkAt = 0
        bark(group, "faction.warn.inner", "Do not come any closer.")
    end
    if playerInside(group, player) then
        -- Resume only when a resident can evaluate this visit. Loading the
        -- world and waiting for its actors must not use up the warning.
        local played = U().playMs and U().playMs() or current
        if group.trespassElapsedMs ~= nil then
            group.trespassStartedAt = played - group.trespassElapsedMs
            group.trespassElapsedMs = nil
        end
        local aiming = pointsWeapon(player)
        if not aiming then aimStarted[group] = nil end
        if aiming and group.standing ~= "Hostile" then
            if aimOffends(group, played) then
                SC.Factions.noteOffense(group.id, "aim", 1)
                group.alertUntil = current + 60000
                group.nextBarkAt = 0
                bark(group, "faction.warn.weapon", "Lower your weapon!")
            end
        elseif hasAccess then
            group.trespassStartedAt, group.trespassRecorded = nil, nil
        else
            group.trespassStartedAt = group.trespassStartedAt or played
        end
        if not hasAccess and not aiming
            and (group.warningLevel or 0) >= 2 and not group.trespassRecorded
            and played - group.trespassStartedAt >= 5000 and group.standing == "Wary" then
            SC.Factions.noteOffense(group.id, "trespass", 1)
            group.trespassRecorded = true
            group.alertUntil = current + 60000
            group.nextBarkAt = 0
            bark(group, "faction.warn.leave", "Leave our house. Last warning.")
        elseif not hasAccess and group.trespassRecorded and group.standing == "Wary"
            and group.trespassStartedAt and played - group.trespassStartedAt >= 12000 then
            SC.Factions.forceStanding(group.id, "Hostile", "trespass")
            group.nextBarkAt = 0
            bark(group, "faction.hostile", "You were warned!")
        end
    else
        aimStarted[group] = nil
        group.trespassStartedAt, group.trespassElapsedMs = nil, nil
        if distance > outer + 8 then
            group.warningLevel = nil
            group.trespassRecorded = nil
        end
    end
end

local function resolveObject(target)
    if type(target) ~= "table" then return nil end
    local square = U().gridSquare(target.x, target.y, target.z or 0)
    if not square then return nil end
    local objects, ok = U().call(square, "getObjects")
    if not ok or objects == nil then return nil end
    local index = math.floor(tonumber(target.objectIndex) or -1)
    local count = SC.NativeList and SC.NativeList.size(objects) or 0
    local object
    if type(objects) == "table" then object = objects[index + 1]
    elseif index >= 0 and index < count then object = SC.NativeList.get(objects, index) end
    if object and not U().instanceOf(object, "IsoBarricade") then return object end
    -- Boards are an object of their own and move the window along in the list.
    local class = target.kind == "door" and "IsoDoor" or "IsoWindow"
    for step = 1, math.min(count, 64) do
        local other = SC.NativeList.get(objects, (math.max(index, 0) + step) % count)
        if U().instanceOf(other, class) then return other end
    end
    return nil
end

local function planksOn(object)
    local same, sameOk = U().call(object, "getBarricadeOnSameSquare")
    local opposite, oppositeOk = U().call(object, "getBarricadeOnOppositeSquare")
    local sameCount, sameCountOk = 0, false
    if sameOk and same then sameCount, sameCountOk = U().call(same, "getNumPlanks") end
    local oppositeCount, oppositeCountOk = 0, false
    if oppositeOk and opposite then oppositeCount, oppositeCountOk = U().call(opposite, "getNumPlanks") end
    return math.max(sameCountOk and tonumber(sameCount) or 0,
        oppositeCountOk and tonumber(oppositeCount) or 0)
end

local function allJobsComplete(group)
    for _, job in ipairs(group.jobs or {}) do
        if job.status ~= "completed" and job.status ~= "cancelled" then return false end
    end
    return true
end

local function sameTarget(left, right)
    return type(left) == "table" and type(right) == "table"
        and left.x == right.x and left.y == right.y
        and (left.z or 0) == (right.z or 0)
        and left.objectIndex == right.objectIndex
end

local function ensureEmergencyJobs(group, threatCount)
    local primary = group.house and group.house.primaryEntry
    if not primary then return end
    local canSealEntry = group.archetype ~= "bandit_camp"
    local current = U().nowMs()
    if (tonumber(threatCount) or 0) > 0 then
        group.sustainedThreatAt = group.sustainedThreatAt or current
        group.lastThreatAt = current
        group.lifecycle = group.standing == "Hostile" and "hostile" or "alert"
        group.alertUntil = current + 30000
        if canSealEntry and current - group.sustainedThreatAt >= 8000 then
            local exists = false
            for _, job in ipairs(group.jobs or {}) do
                if job.phase == "emergency_seal" and sameTarget(job.target, primary) then
                    exists = true
                    break
                end
            end
            if not exists then
                group.jobs[#group.jobs + 1] = {
                    id = group.house.id .. ":primary:emergency_seal",
                    kind = "barricade", phase = "emergency_seal", targetPlanks = 2,
                    target = U().copyShallow(primary), status = "open", attempts = 0,
                }
            end
        end
        return
    end
    if group.lastThreatAt and current - group.lastThreatAt > 30000 then
        group.sustainedThreatAt = nil
        if not canSealEntry then return end
        for _, seal in ipairs(group.jobs or {}) do
            if seal.phase == "emergency_seal" and seal.status == "completed" then
                local reopenExists = false
                for _, job in ipairs(group.jobs or {}) do
                    if job.phase == "emergency_reopen" and sameTarget(job.target, primary) then
                        reopenExists = true
                        break
                    end
                end
                if not reopenExists then
                    group.jobs[#group.jobs + 1] = {
                        id = group.house.id .. ":primary:emergency_reopen",
                        kind = "remove_barricade", phase = "emergency_reopen", targetPlanks = 0,
                        target = U().copyShallow(primary), status = "open", attempts = 0,
                    }
                    group.lifecycle = "fortifying"
                end
            end
        end
    end
end

-- Is there something to board up now for this resident? Asks, takes nothing.
local function jobWaiting(group, actorId)
    for _, job in ipairs(group.jobs or {}) do
        if job.status == "active" and job.assignedId == actorId or job.status == "open"
            or job.status == "blocked" and U().nowMs() >= (job.retryAt or 0) then return true end
    end
    return false
end

-- Every house has windows nobody can stand at: high in a stairway, in a locked
-- room, or on a tile that is not there. Those are dropped at once, not retried.
local function dropJob(job, state, reason)
    job.status, job.assignedId, job.lastFailure, state.jobWalk = "cancelled", nil, reason, nil
    return false, reason
end

-- The tile inside the house from which someone who lives there can reach this
-- window or door. false when nobody can, nil while that is being looked up.
local function standingTile(group, object)
    local life = SC.FactionLife
    local square = U().squareOf(object)
    if not life or not life.canReach then return square end
    local opposite = select(1, U().call(object, "getOppositeSquare"))
    local pending = false
    for _, member in ipairs(group.members or {}) do
        local record = member.alive ~= false and member.away == nil and member.departed ~= true
            and member.actorId and SC.Registry.byId(member.actorId)
        if record and record.actor then
            for _, side in ipairs({ square, opposite }) do
                local reachable = life.canReach(record.actor, group, side)
                if reachable then return side end
                pending = pending or reachable == nil
            end
        end
    end
    if pending then return nil end
    return false
end

local function nextJob(group, actorId)
    for _, job in ipairs(group.jobs or {}) do
        if job.status == "active" and job.assignedId == actorId then return job end
    end
    for _, job in ipairs(group.jobs or {}) do
        if job.status == "open"
            or (job.status == "blocked" and U().nowMs() >= (job.retryAt or 0)) then
            job.status, job.assignedId = "active", actorId
            job.startedAt = U().nowMs()
            return job
        end
    end
    return nil
end

local function finishTrackedWork(actor, state, job, object)
    if SC.NativeActions and type(SC.NativeActions.isWorkActive) == "function"
        and SC.NativeActions.isWorkActive(actor) then
        return true, "fortification_action_active"
    end
    local finished, reason = true, "no_tracked_work"
    if SC.NativeActions and type(SC.NativeActions.finishWork) == "function" then
        finished, reason = SC.NativeActions.finishWork(actor)
    end
    if not finished then return false, reason end
    local after = planksOn(object)
    local progressed = job.kind == "remove_barricade"
        and after < (state.workBefore or math.huge)
        or job.kind ~= "remove_barricade" and after > (state.workBefore or -1)
    if progressed then
        job.attempts = (job.attempts or 0) + 1
        local complete = job.kind == "remove_barricade" and after <= 0
            or job.kind ~= "remove_barricade" and after >= (tonumber(job.targetPlanks) or 1)
        if complete then
            job.status, job.assignedId, job.completedAt = "completed", nil, U().nowMs()
        else
            job.status, job.assignedId = "open", nil
        end
        state.workJob, state.workBefore = nil, nil
        return true, "fortification_progress"
    end
    job.status, job.assignedId = "blocked", nil
    job.retryAt = U().nowMs() + 10000
    job.lastFailure = "native_action_made_no_progress:" .. tostring(reason)
    state.workJob, state.workBefore = nil, nil
    return false, job.lastFailure
end

local function fortify(actor, group, state)
    local id = U().idOf(actor)
    local job = nextJob(group, id)
    if not job then
        if allJobsComplete(group) then group.lifecycle = "settled" end
        return false, "no_fortification_job"
    end
    local object = resolveObject(job.target)
    local place = job.target or {}
    if not object and group.archetype == "barricaded_household" and place.x
        and U().gridSquare(place.x, place.y, 0) ~= nil then
        -- The house is loaded, so the tile or its window does not exist (any more).
        return dropJob(job, state, "fortification_target_gone")
    end
    if not object then
        job.status, job.assignedId, job.retryAt = "blocked", nil, U().nowMs() + 15000
        job.lastFailure = "fortification_target_unloaded"
        return false, job.lastFailure
    end
    local currentPlanks = planksOn(object)
    if (job.kind == "remove_barricade" and currentPlanks <= 0)
        or (job.kind ~= "remove_barricade"
            and currentPlanks >= (tonumber(job.targetPlanks) or 1)) then
        job.status, job.assignedId, job.completedAt = "completed", nil, U().nowMs()
        return true, "fortification_already_complete"
    end
    if state.workJob == job.id then return finishTrackedWork(actor, state, job, object) end
    if U().distance(actor, object) > 1.45 then
        local square = U().squareOf(object)
        if not square or not SC.Navigation or type(SC.Navigation.request) ~= "function" then
            return false, "fortification_navigation_unavailable"
        end
        local household = group.archetype == "barricaded_household"
        if household then
            square = standingTile(group, object)
            if square == nil then return true, "fortification_looking_around" end
            if square == false then return dropJob(job, state, "fortification_out_of_reach") end
            local walk = state.jobWalk
            -- A meal or a night in between does not count as walking.
            if not walk or walk.id ~= job.id or U().nowMs() - walk.at > 5000 then
                walk = { id = job.id, since = U().nowMs(), at = 0 }
                state.jobWalk = walk
            end
            walk.at = U().nowMs()
            if walk.at - walk.since > 60000 then return dropJob(job, state, "fortification_walk_too_long") end
        end
        local walking, why = SC.Navigation.request(actor, square, "walk", factionNavigationIntent(group, {
            action = "faction_approach_barricade", targetSquare = square,
        }))
        if household and not walking and type(why) == "string"
            and (why:find("path_blocked:", 1, true) == 1 or why:find("recovery_exhausted:", 1, true) == 1) then
            return dropJob(job, state, "fortification_no_path")
        end
        return walking, why
    end
    local action = job.kind == "remove_barricade" and "remove_barricade" or "barricade"
    if action == "barricade" and SC.HouseholdStash then
        for _, member in ipairs(group.members or {}) do
            if member.actorId == id then
                SC.HouseholdStash.balanceBoards(group, member, actor, (tonumber(job.targetPlanks) or 1) - currentPlanks)
            end
        end
    end
    local started, reason = U().move(actor, "walk", {
        action = action, object = object, factionJobId = job.id,
    })
    if not started then
        job.status, job.assignedId, job.retryAt = "blocked", nil, U().nowMs() + 10000
        job.lastFailure = tostring(reason)
        if job.lastFailure:find("companion needs", 1, true) then
            -- No hammer, planks or nails: the next window needs them just as much.
            for _, other in ipairs(group.jobs or {}) do
                if other.status == "open" or other.status == "blocked" then
                    other.status, other.retryAt = "blocked", U().nowMs() + 300000
                end
            end
        end
        return false, reason
    end
    state.workJob, state.workBefore = job.id, currentPlanks
    return true, "fortification_started"
end

-- Authored residents can run the same native barricade/remove-barricade jobs
-- as households without entering the household territory or job scheduler.
function Behavior.fortifyOddball(actor, group)
    if not actor or type(group) ~= "table"
        or type(group.oddball) ~= "table" then
        return false, "oddball_fortification_unavailable"
    end
    return fortify(actor, group, stateFor(actor))
end

local function laneSnapshot(actor, snapshot)
    if snapshot == nil and SC.Registry and type(SC.Registry.byId) == "function" then
        local record = SC.Registry.byId(U().idOf(actor))
        snapshot = record and type(record.runtime) == "table" and record.runtime.snapshot or nil
    end
    return snapshot
end

-- Whom a fighter must not strike: its own group, or for anyone outside a
-- group the player and every companion.
local function laneAllies(actor, group, player)
    local allies = {}
    if group then
        for _, member in ipairs(group.members or {}) do
            if member.alive ~= false and member.away == nil and member.departed ~= true
                and member.actorId and member.actorId ~= U().idOf(actor) then
                local record = SC.Registry.byId(member.actorId)
                if record and record.actor then allies[#allies + 1] = record.actor end
            end
        end
    else
        if player and player ~= actor then allies[#allies + 1] = player end
        if SC.Registry and type(SC.Registry.snapshot) == "function" then
            for _, record in ipairs(SC.Registry.snapshot() or {}) do
                if record.recruited == true and record.actor ~= actor
                    and U().isValidActor(record.actor) then
                    allies[#allies + 1] = record.actor
                end
            end
        end
    end
    return allies
end

local function friendlyInLine(actor, target, group, player, kind, snapshot, raid)
    snapshot = laneSnapshot(actor, snapshot)
    local allies = laneAllies(actor, group, player)
    return SC.Combat and type(SC.Combat.friendlyFireBlocked) == "function"
        and SC.Combat.friendlyFireBlocked(actor, target, {
            player = player, allies = allies, snapshot = snapshot, kind = kind or "ranged",
            liveFirearm = raid == true and kind == "ranged",
        }) == true
end

local function approachHostile(actor, target, swingMax, group)
    local distance = U().distance(actor, target)
    -- Inside the short reaction envelope, use the same continuous, obstacle-
    -- probed step as ordinary companion combat. This closes the last fraction of
    -- a tile without asking A* to path onto the player's occupied square.
    if U().sameFloor(actor, target) and U().canSee(actor, target)
        and distance <= math.max(2.5, (tonumber(swingMax) or 1.0) + 1.25) then
        local ax, ay = U().position(actor)
        local tx, ty = U().position(target)
        if ax ~= nil and tx ~= nil then
            local dx, dy, steered
            if SC.Navigation and type(SC.Navigation.combatVector) == "function" then
                dx, dy, steered = SC.Navigation.combatVector(actor, target, "approach")
            else
                dx, dy = tx - ax, ty - ay
            end
            if dx ~= nil and dy ~= nil then
                return U().move(actor, "walk", {
                    action = "combat_approach",
                    dx = dx, dy = dy,
                    target = target, facingTarget = target, keepFacing = true,
                    weaponReady = true, tacticalStrafe = true,
                    microSteered = steered == true, factionCombat = true,
                })
            end
            -- A blocked micro-step is not a licence to dispatch the raw vector.
            -- Fall through to the attack-ring path below instead.
        end
    end

    -- For walls, doors and longer pursuit, route to one of the free attack-ring
    -- squares. Never route to the player's occupied tile: doing so made crowd
    -- avoidance fight the hostile approach and produced repeated forward/back
    -- steps at entrances.
    if SC.Navigation and type(SC.Navigation.interactionTargets) == "function"
        and type(SC.Navigation.requestAny) == "function" then
        local targets = SC.Navigation.interactionTargets(actor, target, { maximum = 8 })
        if #targets > 0 then
            return SC.Navigation.requestAny(actor, targets, "jog", factionNavigationIntent(group, {
                action = "faction_defend_territory", target = target,
                movingTarget = true, arrivalDistance = 0.85,
                factionCombat = true,
            }))
        end
    end
    return false, "hostile_path_unavailable"
end

local function humanAttack(actor, intent)
    local accepted, reason = U().move(actor, "walk", intent)
    if not accepted and (reason == "native_attack_active" or reason == "native_melee_recovery"
        or reason == "native_recoil_recovery" or reason == "native_body_turning") then
        -- Recovery, and a body still turning to the target, belong to the
        -- native attack, just as in ordinary combat.
        -- Returning failure invokes Decision's safety stop, which lowers the
        -- weapon and clears its aim before the next animation/hit can finish.
        local native = SC.NativeActions
        if native and type(native.holdCombatPosition) == "function" then
            if not native.holdCombatPosition(actor) then return false, "native_combat_stop_failed" end
        else
            local _, held = U().call(actor, "setMoving", false)
            if not held then return false, "native_combat_stop_failed" end
        end
        return true, "combat_recovery_wait"
    end
    if accepted and SC.Combat and type(SC.Combat.noteStrike) == "function" then
        SC.Combat.noteStrike(actor, intent.target)
    end
    return accepted, reason
end

-- A person this close is on the fighter, whoever they are fighting: live in
-- 0.27.472 a companion 0.5 m from a robber, with the player on the robber's
-- far side and two friends close by, had no clear spot and no room to step
-- back, and held its swing for 20 s.
local PRESSED_M = 0.8

-- Whether the person struck at is fighting this fighter: an LF person with
-- it as their human contact, or another mod's NPC its adapter reports
-- attacking it.
local function fightingMe(target, actor)
    local state = actorStates[target]
    if type(state) == "table" then
        local contact, raid = state.humanContact, state.raidContact
        if type(contact) == "table" and contact.actor == actor
            or type(raid) == "table" and raid.actor == actor then return true end
    end
    local adapter = U().isBanditsNpc(target) and SC.BanditsAdapter
        or U().isALifeNpc(target) and SC.ALifeAdapter
        or U().isAddonNpc(target) and SC.role("addonNpcRecognition") or nil
    return adapter ~= nil and type(adapter.isAttacking) == "function"
        and adapter.isAttacking(target, actor) == true
end

-- A Bandit or an A-Life NPC strikes through its own mod, so its body shows no
-- zombie attack; its adapter knows. An add-on's NPC is only known to be after
-- this fighter, which is not a blow: its body's own attack shows that.
local function strikingMe(target, actor)
    return not U().isAddonNpc(target) and fightingMe(target, actor)
end

-- A fighter boxed in against a person, with a friend behind it, cannot step
-- straight back (live in 0.27.472: two companions pressed side by side
-- against a robber, the player on its far side and a third companion behind
-- them, held their swings for 40 s). Step back as far at 45 and then 90
-- degrees either side; straight back first, with no ring needed, since a
-- blocked blow means a friend is already at the person.
local BACK_TURNS = { 0, 45, -45, 90, -90 }

local function backOff(actor, target, snapshot, now, state)
    local utility = U()
    local squad = SC.CombatSquad
    if not squad or type(squad.safePosition) ~= "function" then return nil end
    local ax, ay, az = utility.position(actor)
    local tx, ty = utility.position(target)
    if ax == nil or tx == nil then return nil end
    local here = math.sqrt((ax - tx) ^ 2 + (ay - ty) ^ 2)
    local back = utility.config("combatMakeRoomDistance")
    if here < 0.05 or here >= back - 0.1 then return nil end
    local bearing = math.atan2(ay - ty, ax - tx)
    for _, turn in ipairs(BACK_TURNS) do
        local angle = bearing + math.rad(turn)
        local gx, gy = tx + math.cos(angle) * back, ty + math.sin(angle) * back
        if squad.safePosition(actor, target, gx, gy, az, snapshot, now, { engagedElsewhere = true }) then
            state.makeRoom = { target = target, untilAt = now + (utility.config("combatMakeRoomHoldMs")) }
            return gx - ax, gy - ay
        end
    end
    return nil
end

-- Two fighters at one person, each in the other's blow, both stepped aside
-- or back, came back and blocked each other again (live in 0.27.473: two
-- companions round one NPC, the player 4 m off, took 23-26 s to land a
-- blow). Break the tie: of two fighters at the same person, the one with
-- the higher id holds its place for a moment while the other goes the
-- usual way, and swings once that one has left its blow. One wait per
-- pairing, renewed only after a pause.
local PAIR_WAIT_MS = 1500
local ENGAGED_MS = 1000

local function waitForPartner(actor, target, allies, player, snapshot, state)
    local combat = SC.Combat
    local utility = U()
    local blocked, friend = combat.friendlyFireBlocked(actor, target, {
        kind = "melee", player = player, allies = allies, snapshot = snapshot,
    })
    if blocked ~= true or friend == nil or friend == player then return false end
    local mine, theirs = utility.idOf(actor), utility.idOf(friend)
    if type(mine) ~= "string" or type(theirs) ~= "string" or mine <= theirs then return false end
    local now = utility.nowMs()
    local other = actorStates[friend]
    local engaged = type(other) == "table" and other.engaged or nil
    if type(engaged) ~= "table" or engaged.target ~= target
        or now - (tonumber(engaged.at) or 0) > ENGAGED_MS then return false end
    if combat.friendlyFireBlocked(friend, target, { kind = "melee", allies = { actor } }) ~= true then
        return false
    end
    local wait = state.pairWait
    if type(wait) ~= "table" or wait.target ~= target or wait.friend ~= friend
        or now >= wait.untilAt + PAIR_WAIT_MS * 2 then
        wait = { target = target, friend = friend, untilAt = now + PAIR_WAIT_MS }
        state.pairWait = wait
    end
    if now >= wait.untilAt then return false end
    utility.stop(actor)
    return true
end

-- A ring of fighters round one person held every blow for a friend in it,
-- and nobody struck: live in 0.27.471, five companions round one robber
-- landed nothing in 60 s. A blocked blow at a person now goes the way a
-- blocked blow at a zombie goes (SCCombat clearFriendlyLane): shove a person
-- who is on this fighter (fighting it, or pressed against it) when the
-- bare-handed shove is clear, else walk round to a spot with no friend in
-- the blow, else step back out of a ring of two or more, else step back to
-- any free side, else hold. The swing itself is judged again from wherever
-- the fighter ends up. Guns still hold, as with zombies.
local function blockedBlowAtPerson(actor, target, group, player, snapshot, state, distance)
    local combat = SC.Combat
    if not combat or type(combat.clearSwingSpot) ~= "function"
        or type(combat.makeRoom) ~= "function" then
        U().stop(actor)
        return true, "friendly_in_attack_lane"
    end
    snapshot = laneSnapshot(actor, snapshot)
    local allies = laneAllies(actor, group, player)
    if U().config("combatBlockedSwingShove") ~= false
        and distance <= (U().config("combatShoveDistance"))
        and (distance <= PRESSED_M or fightingMe(target, actor))
        and not combat.friendlyFireBlocked(actor, target, {
            kind = "melee", shove = true, player = player, allies = allies, snapshot = snapshot,
        }) then
        return humanAttack(actor, { action = "shove", target = target, factionCombat = true })
    end
    if waitForPartner(actor, target, allies, player, snapshot, state) then
        return true, "friendly_lane_pair_wait"
    end
    if type(snapshot) == "table" then
        local now = U().nowMs()
        local spot = state.swingSpot
        local side = type(spot) == "table" and spot.target == target
            and (spot.untilAt or 0) > now and spot.side or nil
        local dx, dy, _, _, chosen = combat.clearSwingSpot(actor, target, snapshot, now,
            { player = player, allies = allies, side = side })
        local step = "friendly_lane_side_step"
        if dx ~= nil then
            state.swingSpot = { target = target, side = chosen,
                untilAt = now + (U().config("combatSwingSpotHoldMs")) }
        else
            dx, dy = combat.makeRoom(actor, target, player, snapshot, now, state)
            step = "friendly_lane_make_room"
            if dx == nil then
                dx, dy = backOff(actor, target, snapshot, now, state)
                step = "friendly_lane_back_off"
            end
        end
        if dx ~= nil then
            local accepted = U().move(actor, "walk", {
                action = "combat_approach", dx = dx, dy = dy,
                target = target, facingTarget = target, keepFacing = true,
                weaponReady = true, tacticalStrafe = true, factionCombat = true,
            })
            if accepted then
                -- Remember where the step back ends: the room hold walks it
                -- to its end instead of stopping half way, still in the
                -- friend's blow (live in 0.27.473 a pair held at 1.0 m).
                if step ~= "friendly_lane_side_step" and type(state.makeRoom) == "table" then
                    local ax, ay = U().position(actor)
                    if ax ~= nil then state.makeRoom.x, state.makeRoom.y = ax + dx, ay + dy end
                end
                return true, step
            end
            if step ~= "friendly_lane_side_step" then state.makeRoom = nil end
        end
    end
    U().stop(actor)
    return true, "friendly_in_attack_lane"
end

-- Melee against a person on a zombie body: SCCombat's exchange, the same one
-- zombie fights use, with this fight's own lane rules between plan and act.
-- Returns true and the outcome, or false (and why) when the answer is to walk.
local function bodyMelee(fight, item)
    local actor, target, player = fight.actor, fight.target, fight.player
    local combat = SC.Combat
    local snapshot = laneSnapshot(actor, fight.snapshot)
    local allies = laneAllies(actor, fight.group, player)
    local plan, why = combat.planBodyExchange({
        actor = actor, target = target, player = player, snapshot = snapshot, allies = allies,
        weapon = item, attacking = strikingMe(target, actor),
    })
    if not plan then return false, why end
    -- Making room for a friend is finished before waiting or stepping again.
    local room = fight.state.makeRoom
    if not plan.done and not plan.strike and not plan.stepX and type(room) == "table"
        and room.target == target and (room.untilAt or 0) > U().nowMs() then return false end
    -- A step out of the weapon's minimum reach is for the swing after it, so
    -- it waits for that swing's lane.
    if (plan.strike or plan.stepX) and combat.friendlyFireBlocked(actor, target, {
        kind = "melee", player = player, snapshot = snapshot, allies = allies,
        floorAttack = plan.floorAttack == true, shove = plan.shove == true and not plan.stepX,
    }) then
        return true, blockedBlowAtPerson(actor, target, fight.group, player, snapshot,
            fight.state, fight.distance)
    end
    return true, combat.actBodyExchange(plan)
end

local function hostile(actor, target, group, state, player, snapshot, commands)
    if target == nil then return false, "hostile_target_unavailable" end
    local raidHome = commands and commands.raidHome
    -- A scout or raider defending itself is far from home by definition; the
    -- camp's leash would only turn it round under the blows.
    local selfDefense = type(commands) == "table" and commands.selfDefense == true
    local scoped = raidHome ~= nil or selfDefense
    local territory = raidHome or (not selfDefense and group) or nil
    if territory and territoryDistance(territory, target) > pursuitLeash(territory) then
        if raidHome then return false, "extortion_target_left" end
        local target = group.house and U().loadedSquare(group.house.anchor) or nil
        if target and SC.Navigation then
            return SC.Navigation.request(actor, target, "jog", factionNavigationIntent(group, {
                action = "faction_break_pursuit", targetSquare = target, seekOpenEscape = true,
            }))
        end
        return false, "hostile_target_outside_leash"
    end
    local primary, primaryOk = U().call(actor, "getPrimaryHandItem")
    local distance = U().distance(actor, target)
    local visible = U().sameFloor(actor, target) and U().canSee(actor, target)
    -- Whom this fighter is at, for a partner deciding which of two
    -- blocking each other holds; and the person's motion every beat, so
    -- a swing can be judged from where it will be when the blow lands.
    local now = U().nowMs()
    state.engaged = { target = target, at = now }
    local leadX, leadY
    if visible and SC.Combat and type(SC.Combat.leadPosition) == "function" then
        local tx, ty = U().position(target)
        if tx ~= nil then leadX, leadY = SC.Combat.leadPosition(target, tx, ty, now) end
    end
    local shoveDistance = U().config("combatShoveDistance")
    local fight = visible and SC.Combat and type(SC.Combat.planBodyExchange) == "function"
        and U().instanceOf(target, "IsoZombie") and { actor = actor, target = target, group = group,
            state = state, player = player, snapshot = snapshot, distance = distance } or nil
    if primary and select(1, U().call(primary, "isRanged")) == true
        and visible and distance <= shoveDistance then
        if fight then
            local settled, handled, why = bodyMelee(fight, primary)
            if settled then return handled, why end
            return approachHostile(actor, target, nil, group)
        end
        if friendlyInLine(actor, target, group, player, "melee", snapshot, scoped) then
            return blockedBlowAtPerson(actor, target, group, player, snapshot, state, distance)
        end
        return humanAttack(actor, { action = "shove", target = target, factionCombat = true })
    end
    local unusable = primary ~= nil and SC.Combat
        and type(SC.Combat.primaryWeaponUsable) == "function"
        and not SC.Combat.primaryWeaponUsable(actor)
    if (not primaryOk or primary == nil or unusable) and SC.Combat
        and (not visible or distance > shoveDistance)
        and type(SC.Combat.equipPreferred) == "function"
        and U().nowMs() >= (state.nextEquipAt or 0) then
        state.nextEquipAt = U().nowMs() + 2500
        local equipped, equipReason = SC.Combat.equipPreferred(actor, "best", {
            immediateCommand = false, snapshot = snapshot,
            threat = { actor = target, visible = visible },
        })
        if equipped then return true, equipReason or "equipping_for_faction_combat" end
        primary, primaryOk = U().call(actor, "getPrimaryHandItem")
    end
    if unusable then primary, primaryOk = nil, false end

    local ranged = false
    if primaryOk and primary then
        local rangedValue, rangedOk = U().call(primary, "isRanged")
        ranged = rangedOk and rangedValue == true
    end
    if ranged and type(commands) == "table" and commands.holdFire == true then
        if not visible or distance > (U().config("combatShoveDistance")) then
            -- Let Decision continue an explicit Move here order, or hold
            -- safely. A loaded gun must not turn Hold Fire into a melee
            -- attack intent that the native weapon then fires anyway.
            return false, "hold_fire"
        end
        primary, primaryOk, ranged = nil, false, false
    end
    if ranged and SC.Combat and type(SC.Combat.maintainFirearm) == "function" then
        local maintained, reason = SC.Combat.maintainFirearm(actor, primary, target)
        if maintained ~= nil then return maintained, reason end
    end
    local rangedLimit = group and (group.archetype == "bandit_camp" or group.standoff == true)
        and (U().config("banditFactionFirearmMaxRange")) or 12
    if ranged and visible and distance <= rangedLimit then
        if friendlyInLine(actor, target, group, player, "ranged", snapshot, scoped) then
            U().stop(actor)
            return true, "friendly_in_attack_lane"
        end
        return humanAttack(actor, {
            action = "attack_firearm", weapon = primary, target = target,
            factionCombat = true,
        })
    end

    local leaving
    if fight then
        local settled, handled, why = bodyMelee(fight, primaryOk and primary or nil)
        if settled then return handled, why end
        leaving = handled
    end

    local swingMin, swingMax
    if primaryOk and primary and SC.Combat
        and type(SC.Combat.meleeRange) == "function" then
        swingMin, swingMax = SC.Combat.meleeRange(actor, primary)
    end
    local reach = swingMax
    -- A person on the ground: a standing swing leaves every prone body out
    -- of its hit list (live in 0.27.473 a shove floored an NPC and two
    -- companions swung 44 times over it for 30 s, striking nothing). Swing
    -- at the floor anywhere within reach, as zombie fights do.
    local floorStrike = false
    if swingMax and visible then
        local prone = select(1, U().call(target, "isProne")) == true
            or select(1, U().call(target, "isOnFloor")) == true
            or select(1, U().call(target, "isCrawling")) == true
        local native = SC.NativeActions
        floorStrike = prone and not (native and type(native.floorAttackAvailable) == "function"
            and native.floorAttackAvailable(actor) == false)
    end
    -- The tolerant acceptance band is not a stance target. Waiting at its
    -- outer edge leaves a stationary human just beyond the native weapon
    -- reach, so every completed swing misses without another closing step.
    if swingMax and type(SC.Combat.meleeSpacing) == "function" then
        local spacing = SC.Combat.meleeSpacing(actor, primary)
        if spacing and tonumber(spacing.desired) then
            swingMax = math.min(swingMax, spacing.desired)
        end
    end
    if leaving then
        local following, why = approachHostile(actor, target, swingMax, group)
        return following, following and leaving or why
    end
    if swingMax and visible and not fight and (floorStrike and distance <= reach
        or distance >= swingMin and distance <= swingMax) then
        -- A person moving off is out of reach before the blow lands: live
        -- in 0.27.473 companions swung eight times at an NPC lunging after
        -- the player, 1.0-1.35 m off when each blow landed, and struck
        -- nothing in 30 s. Judge the swing from where the person will be
        -- and keep closing while that is out of reach.
        local ax, ay = U().position(actor)
        if not floorStrike and leadX ~= nil and ax ~= nil and (leadX - ax) ^ 2 + (leadY - ay) ^ 2 > reach * reach
            and approachHostile(actor, target, swingMax, group) then
            return true, "hostile_leaving_reach"
        end
        if friendlyInLine(actor, target, group, player, "melee", snapshot, scoped) then
            return blockedBlowAtPerson(actor, target, group, player, snapshot, state, distance)
        end
        return humanAttack(actor, {
            action = "attack_melee", weapon = primary, target = target, factionCombat = true,
            floorAttack = floorStrike or nil, groundedAttack = floorStrike or nil,
        })
    end
    if visible and not fight and distance <= shoveDistance and (not swingMin or distance < swingMin) then
        if friendlyInLine(actor, target, group, player, "melee", snapshot, scoped) then
            return blockedBlowAtPerson(actor, target, group, player, snapshot, state, distance)
        end
        return humanAttack(actor, {
            action = "shove", target = target, factionCombat = true,
        })
    end
    -- Having stepped out of a ring, do not walk straight back into it.
    local room = state.makeRoom
    if type(room) == "table" and room.target == target and (room.untilAt or 0) > U().nowMs() then
        local ax, ay = U().position(actor)
        if ax ~= nil and tonumber(room.x) and tonumber(room.y)
            and (room.x - ax) ^ 2 + (room.y - ay) ^ 2 > 0.25 * 0.25 then
            local stepping = U().move(actor, "walk", {
                action = "combat_approach", dx = room.x - ax, dy = room.y - ay,
                target = target, facingTarget = target, keepFacing = true,
                weaponReady = true, tacticalStrafe = true, factionCombat = true,
            })
            if stepping then return true, "friendly_lane_room_step" end
            room.x, room.y = nil, nil
        end
        U().stop(actor)
        return true, "friendly_lane_room_hold"
    end
    return approachHostile(actor, target, swingMax, group)
end

local function rememberHumanThreat(actor, player, state, filter)
    local current = U().nowMs()
    local memoryKey = filter and "raidContact" or "humanContact"
    local observed = SC.Factions and type(SC.Factions.hostileTargetFor) == "function"
        and SC.Factions.hostileTargetFor(actor, player, filter) or nil
    if observed and observed.actor then
        local x, y, z = U().position(observed.actor)
        state[memoryKey] = {
            actor = observed.actor, id = observed.id, x = x, y = y, z = z,
            seenAt = current,
        }
        observed.x, observed.y, observed.z, observed.seenAt = x, y, z, current
        observed.visible = true
        return observed
    end
    local memory = state[memoryKey]
    local memoryMs = U().config("banditFactionLastSeenMs")
    if type(memory) == "table" and current - (tonumber(memory.seenAt) or 0) <= memoryMs
        and memory.actor and not U().isDead(memory.actor)
        and (not filter or filter(memory.actor))
        and SC.Factions.isHostileBetween(actor, memory.actor, player) then
        return {
            actor = memory.actor, id = memory.id, x = memory.x, y = memory.y,
            z = memory.z, seenAt = memory.seenAt, visible = false,
        }
    end
    state[memoryKey] = nil
    return nil
end

local function raidSite(group, member)
    local extortion = SC.FactionExtortion
    local opponent = member and extortion and extortion.raidOpponent
        and extortion.raidOpponent(group, member) or nil
    if not opponent then return nil end
    return group.archetype == "bandit_camp" and opponent or group, opponent
end

local function raidTarget(group, member, opponent, raidHome, candidate)
    local targetGroup, affiliation = groupFor(candidate)
    return targetGroup == opponent
        and territoryDistance(raidHome, candidate) <= pursuitLeash(raidHome)
        and SC.FactionExtortion.activeRaid(group, opponent, member, affiliation.member) == true
end

local function raidThreat(actor, player, state, group, member, opponent, raidHome)
    if territoryDistance(raidHome, actor) > pursuitLeash(raidHome) then return nil end
    return rememberHumanThreat(actor, player, state, function(candidate)
        return raidTarget(group, member, opponent, raidHome, candidate)
    end)
end

local function collectorIntent(group, member)
    local collection = SC.FactionCollection
    if member and collection and collection.intentFor then
        return collection.intentFor(group, member)
    end
end

-- A scout or raider who has just been hit fights back where it stands, but
-- only against those who hit it and only while they are in sight. Badly hurt,
-- it keeps going home instead (at a run, see SCBanditRaidParty).
local function nightAttackers(actor, group, member)
    local night = SC.BanditRaidParty
    if not night or type(night.attackers) ~= "function" then return nil end
    local attackers = night.attackers(group, member)
    if not attackers or night.badlyHurt(actor) then return nil end
    return attackers
end

local function nightDefenseIntent(actor, player, state, group, member)
    local attackers = nightAttackers(actor, group, member)
    if not attackers then return nil end
    local threat = rememberHumanThreat(actor, player, state, function(candidate)
        return attackers[candidate] == true
    end)
    if not threat or threat.visible ~= true then return nil end
    return { priority = 110, kind = "faction", mode = "bandit_night_defend",
        factionId = group.id, memberKey = member.key, humanThreat = threat }
end

local function hostileSound(actor, player, snapshot)
    local sounds = type(snapshot) == "table" and snapshot.sounds or nil
    if type(sounds) ~= "table" or not SC.Factions
        or type(SC.Factions.isHostileBetween) ~= "function" then return nil end
    local current = U().nowMs()
    local memoryMs = U().config("banditFactionHeardMemoryMs")
    local newest
    for _, sound in ipairs(sounds) do
        local soundAt = tonumber(sound.time) or current - (tonumber(sound.ageMs) or 0)
        if sound.source and current - soundAt <= memoryMs
            and SC.Factions.isHostileBetween(actor, sound.source, player)
            and (not newest or soundAt > (tonumber(newest.time) or -math.huge)) then
            newest = sound
        end
    end
    return newest
end

local function moveToStaticPosition(actor, position, movementMode, action, group)
    if type(position) ~= "table" or position.x == nil then
        return false, "search_position_missing"
    end
    if U().distance(actor, position) <= 1.25 then
        U().stop(actor)
        return false, "search_position_reached"
    end
    local square = U().gridSquare(position.x, position.y, position.z or 0)
    if not square or not SC.Navigation or type(SC.Navigation.request) ~= "function" then
        return false, "search_position_unavailable"
    end
    return SC.Navigation.request(actor, square, movementMode or "walk", factionNavigationIntent(group, {
        action = action or "faction_search_last_seen", targetSquare = square,
        seekOpenEscape = true,
    }))
end

local function factionHumanCombat(actor, targetInfo, group, state, player, raidHome)
    if not targetInfo or not targetInfo.actor then return false, "human_target_missing" end
    if targetInfo.visible ~= true then
        local handled, reason = moveToStaticPosition(actor, targetInfo, "jog",
            "faction_search_last_seen", group)
        if reason == "search_position_reached" then
            state[raidHome and "raidContact" or "humanContact"] = nil
        end
        return handled, reason
    end
    return hostile(actor, targetInfo.actor, group, state, player, nil,
        raidHome and { raidHome = raidHome } or nil)
end

local function banditParley(actor, player, group, state)
    local encounter = SC.BanditEncounter
    local bandit = group.bandit
    local lastPoint = encounter.lastPoint(group)
    local nav = SC.Navigation
    if bandit.engagement == "challenging" and bandit.challengeRemainingMs == 0
        and lastPoint and encounter.speaker(group, player) == actor
        and (not U().sameFloor(actor, lastPoint) or U().distance(actor, lastPoint) > 8
            or not U().canSee(actor, player))
        and territoryDistance(group, lastPoint) <= pursuitLeash(group)
        and nav and type(nav.interactionTargets) == "function" and type(nav.requestAny) == "function" then
        local targets = nav.interactionTargets(actor, lastPoint, { maximum = 8 })
        if #targets > 0 then
            state.banditHolding = nil
            return nav.requestAny(actor, targets, "walk", factionNavigationIntent(group, {
                action = "bandit_toll_approach", arrivalDistance = 0.85, movingTarget = true,
            }))
        end
    end
    if not state.banditHolding then
        if nav and type(nav.cancel) == "function" then nav.cancel(actor, "bandit_parley") end
        state.banditHolding = true
    end
    if player and U().sameFloor(actor, player) and U().canSee(actor, player) then
        return U().move(actor, "walk", {
            action = "face_alert", target = player, facingTarget = player,
            stableFacing = true, weaponReady = true, humanAnimationOnly = true,
        })
    end
    U().stop(actor)
    return true, "bandit_waiting_for_contact"
end

local function captivityIntent(actor, group, member, player, threat)
    local captivity = SC.BanditCaptivity
    return captivity and member and captivity.intentFor(actor, group, member, player, threat)
end


local function livingPatrolMembers(group)
    local rows = {}
    for _, member in ipairs(group.members or {}) do
        if member.alive ~= false and member.away == nil and member.departed ~= true
            and member.actorId then rows[#rows + 1] = member end
    end
    return rows
end

local function selectPatrolMember(group)
    local members = livingPatrolMembers(group)
    if #members < 2 then return nil end
    for _, member in ipairs(members) do
        if member.role ~= "leader" then return member end
    end
    return members[2]
end

local function beginPatrolIfDue(group)
    group.bandit = group.bandit or {}
    local bandit = group.bandit
    local nowHour = worldHour()
    if bandit.patrolMemberKey then
        local assignedAlive = false
        for _, member in ipairs(livingPatrolMembers(group)) do
            if member.key == bandit.patrolMemberKey then assignedAlive = true break end
        end
        if not assignedAlive then
            bandit.patrolMemberKey = nil
            bandit.patrolStartedHour = nil
            bandit.patrolReturnHour = nil
            bandit.patrolPhase = nil
            bandit.nextPatrolHour = nowHour + 1
            return
        end
        if nowHour >= (tonumber(bandit.patrolReturnHour) or nowHour) then
            bandit.patrolPhase = "return"
        end
        return
    end
    local hour = timeOfDay()
    if hour < 7 or hour > 21 or nowHour < (tonumber(bandit.nextPatrolHour) or 0) then return end
    local member = selectPatrolMember(group)
    if not member then
        bandit.nextPatrolHour = nowHour + 1
        return
    end
    bandit.patrolSerial = (tonumber(bandit.patrolSerial) or 0) + 1
    bandit.patrolMemberKey = member.key
    bandit.patrolStartedHour = nowHour
    bandit.patrolReturnHour = nowHour + 0.5
    bandit.patrolPhase = "out"
end

local function patrolPoints(group, state)
    local serial = tonumber(group.bandit and group.bandit.patrolSerial) or 0
    if state.patrolPoints and state.patrolSerial == serial then return state.patrolPoints end
    local anchor = group.house and group.house.anchor
    local points = {}
    if anchor then
        local minRadius = U().config("banditFactionPatrolMinRadius")
        local maxRadius = math.max(minRadius,
            U().config("banditFactionPatrolMaxRadius"))
        -- A placed add-on camp patrols inside its where.radius.
        local leash = SC.AddonGroups and SC.AddonGroups.leash(group)
        if leash then minRadius, maxRadius = math.min(minRadius, leash), math.min(maxRadius, leash) end
        local span = math.max(1, math.floor(maxRadius - minRadius + 1))
        for index = 1, 3 do
            local seed = U().stableHash(group.id .. ":patrol:" .. tostring(serial)
                .. ":" .. tostring(index))
            local radius = minRadius + seed % span
            local angle = ((seed % 360) + (index - 1) * 120) * math.pi / 180
            for probe = 0, 11 do
                local probeAngle = angle + probe * math.pi / 6
                local point = {
                    x = math.floor(anchor.x + math.cos(probeAngle) * radius + 0.5),
                    y = math.floor(anchor.y + math.sin(probeAngle) * radius + 0.5),
                    z = anchor.z or 0,
                }
                local square = U().gridSquare(point.x, point.y, point.z)
                if square and U().isSquareFree(square) then
                    points[#points + 1] = point
                    break
                end
            end
        end
    end
    state.patrolPoints, state.patrolSerial, state.patrolIndex = points, serial, 1
    return points
end

local function finishPatrol(group, state)
    local bandit = group.bandit or {}
    bandit.patrolMemberKey = nil
    bandit.patrolStartedHour = nil
    bandit.patrolReturnHour = nil
    bandit.patrolPhase = nil
    bandit.nextPatrolHour = worldHour()
        + (U().config("banditFactionPatrolIntervalHours"))
    state.patrolPoints, state.patrolSerial, state.patrolIndex = nil, nil, 1
end

local function patrolRouteUnavailable(actor, target, action, moved, reason)
    if not moved and type(reason) == "string"
        and (reason == "search_position_unavailable" or reason == "search_position_missing"
            or reason:find("path_blocked:", 1, true) == 1
            or reason:find("recovery_exhausted:", 1, true) == 1) then
        return true
    end
    local status = SC.Navigation and SC.Navigation.status and SC.Navigation.status(actor)
    return status and status.action == action and status.target == U().squareKey(target)
        and (status.phase == "failed" or (status.phase == "recovering"
            and status.pathReason == "unreachable" and status.pathFailureClass ~= nil
            and status.nativeFallbackAllowed ~= true))
end

local function banditPatrol(actor, group, state, player)
    local bandit = group.bandit or {}
    local anchor = group.house and group.house.anchor
    if bandit.patrolPhase == "return" then
        if anchor and U().distance(actor, anchor) <= 3 then
            finishPatrol(group, state)
            return true, "bandit_patrol_complete"
        end
        local action = "bandit_patrol_return"
        local moved, reason = moveToStaticPosition(actor, anchor, "jog", action, group)
        if patrolRouteUnavailable(actor, anchor, action, moved, reason) then
            finishPatrol(group, state)
            state.banditGuardUntil = bandit.nextPatrolHour
            U().stop(actor)
            return true, "bandit_patrol_return_blocked"
        end
        return moved, reason
    end
    local points = patrolPoints(group, state)
    if #points == 0 then
        finishPatrol(group, state)
        return false, "bandit_patrol_route_unavailable"
    end
    local target = points[state.patrolIndex or 1]
    if target and U().distance(actor, target) <= 1.25 then
        state.patrolIndex = (state.patrolIndex or 1) + 1
        target = points[state.patrolIndex]
    end
    if not target then
        bandit.patrolPhase = "return"
        return true, "bandit_patrol_returning"
    end
    local action = "bandit_patrol"
    local moved, reason = moveToStaticPosition(actor, target, "walk", action, group)
    if patrolRouteUnavailable(actor, target, action, moved, reason) then
        -- Skip one optional point and let the next update request the next leg.
        state.patrolIndex = state.patrolIndex + 1
        return true, "bandit_patrol_waypoint_skipped"
    end
    if moved and state.patrolBarkSerial ~= state.patrolSerial
        and banditBarkNearPlayer(group, actor, player, "faction.bandit.patrol", "Taking a turn.") then
        state.patrolBarkSerial = state.patrolSerial
    end
    return moved, reason
end

function Behavior.humanThreatFor(actor, player)
    if actor == nil then return nil end
    local state = stateFor(actor)
    local group, affiliation = groupFor(actor)
    local member = group and ((affiliation and affiliation.member) or memberForActor(group, actor))
    local raidHome, opponent = raidSite(group, member)
    if raidHome then return raidThreat(actor, player, state, group, member, opponent, raidHome) end
    state.raidContact = nil
    local night = SC.BanditRaidParty
    if collectorIntent(group, member) or night and night.intentFor(group, member) then return nil end
    return rememberHumanThreat(actor, player, state)
end

local function entryGuardPosition(group)
    local primary = group.house and group.house.primaryEntry
    local interior = group.house and group.house.interior or {}
    if not primary then return group.house and group.house.anchor end
    local best, bestDistance
    for _, position in ipairs(interior) do
        local distance = math.abs(position.x - primary.x) + math.abs(position.y - primary.y)
        if distance >= 1 and (bestDistance == nil or distance < bestDistance) then
            best, bestDistance = position, distance
        end
    end
    return best or group.house.anchor
end

local function roleGuardsEntry(group, role)
    if role == "watch" then return true end
    if role ~= "leader" then return false end
    for _, member in ipairs(group.members or {}) do
        if member.alive ~= false and member.away == nil and member.departed ~= true
            and member.role == "watch" then return false end
    end
    return true
end

local function guard(actor, group, state, role)
    local anchor = roleGuardsEntry(group, role)
        and entryGuardPosition(group) or group.house and group.house.anchor
    if not anchor then return false, "territory_anchor_missing" end
    -- A post behind a locked door is no post: walk the rooms they can get to.
    local household = group.archetype == "barricaded_household" and SC.FactionLife
        and SC.FactionLife.canReach ~= nil
    local free = household and SC.FactionLife.canReach(actor, group, U().loadedSquare(anchor)) ~= true
    if not free and U().distance(actor, anchor) > (roleGuardsEntry(group, role) and 4 or 8) then
        if state.banditGuardUntil and worldHour() < state.banditGuardUntil then
            return true, "bandit_guarding_here"
        end
        local square = U().loadedSquare(anchor)
        if square and SC.Navigation then
            return SC.Navigation.request(actor, square, "walk", factionNavigationIntent(group, {
                action = "faction_return_home", targetSquare = square,
            }))
        end
    end
    if U().nowMs() >= (state.nextHousekeepingAt or 0) then
        state.nextHousekeepingAt = U().nowMs() + 4000
        state.openingIndex = ((state.openingIndex or 0) % math.max(1,
            #(group.house.openings or {}))) + 1
        local opening = (group.house.openings or {})[state.openingIndex]
        local object = opening and resolveObject(opening) or nil
        if object then
            if opening.kind == "door" then
                local open, openOk = U().call(object, "IsOpen")
                if openOk and open == true then
                    if U().distance(actor, object) <= 1.45 and SC.Navigation then
                        return SC.Navigation.interact(actor, object, "close_door")
                    end
                    local square = U().squareOf(object)
                    if square and SC.Navigation then
                        return SC.Navigation.request(actor, square, "walk", factionNavigationIntent(group, {
                            action = "faction_close_door", targetSquare = square,
                        }))
                    end
                end
            elseif opening.kind == "window" then
                local curtain, curtainOk = U().call(object, "getCurtain")
                if curtainOk and curtain then
                    local open, openOk = U().call(curtain, "IsOpen")
                    if openOk and open == true and U().distance(actor, object) <= 1.45
                        and SC.Navigation then
                        return SC.Navigation.interact(actor, curtain, "close_curtain")
                    end
                end
            end
        end
    end
    if U().nowMs() < (state.nextPatrolAt or 0) then
        -- Finish the walk to the last post before standing there.
        local goal = state.patrolGoal
        local x, y, z = U().position(goal)
        if x and U().distance(actor, { x = math.floor(x) + 0.5, y = math.floor(y) + 0.5, z = z or 0 }) > 0.45
            and U().isSquareFree(goal) and SC.Navigation then
            local walking, why = SC.Navigation.request(actor, goal, "walk", factionNavigationIntent(group, {
                action = "faction_guard_patrol", targetSquare = goal, arrivalDistance = 0.35,
            }))
            if walking and why ~= "arrived" then return walking, why end
        end
        state.patrolGoal = nil
        U().stop(actor)
        if goal and state.patrolFace then
            U().move(actor, "walk", { action = "face_alert", stableFacing = true, targetPosition = state.patrolFace })
        end
        state.patrolFace = nil
        return true, "guarding_household"
    end
    local interior = group.house and group.house.interior or {}
    state.nextPatrolAt = U().nowMs() + 18000 + ((state.patrolIndex or 0) % 4) * 1500
    state.patrolIndex = ((state.patrolIndex or 0) % math.max(1, #interior)) + 1
    -- A household walks through all of its house: the next tile in the list is
    -- only one step away, and it can lie behind a locked door.
    local round, face
    if household then round, face = SC.FactionLife.patrolSquare(actor, group) end
    local patrol = interior[state.patrolIndex] or anchor
    if free and not round then
        state.nextPatrolAt = 0
        return true, "guarding_household"
    end
    if round then
        local x, y, z = U().position(round)
        patrol = { x = math.floor(x), y = math.floor(y), z = z or 0 }
    end
    if not free and roleGuardsEntry(group, role) and U().distance(patrol, anchor) > 4 then patrol = anchor end
    local square = U().gridSquare(patrol.x, patrol.y, patrol.z or 0)
    if square and U().isSquareFree(square) and SC.Navigation then
        state.patrolGoal, state.patrolFace = household and square or nil, face
        return SC.Navigation.request(actor, square, "walk", factionNavigationIntent(group, {
            action = "faction_guard_patrol", targetSquare = square, arrivalDistance = household and 0.35 or nil,
        }))
    end
    return false, "guard_patrol_square_blocked"
end

function Behavior.intentFor(actor, player, snapshot)
    local group, affiliation = groupFor(actor)
    if not group then return nil end
    local threatCount = type(snapshot) == "table"
        and (tonumber(snapshot.threatCount) or #(snapshot.threats or {})) or 0
    if type(group.oddball) == "table" then
        local authored = SC.Oddballs and type(SC.Oddballs.intentFor) == "function"
            and SC.Oddballs.intentFor(actor, player, snapshot, group) or nil
        -- Lonnie must remain at the altar for the authored bride bite. The
        -- ordinary zombie-defense route resumes as soon as that ceremony ends.
        if type(authored) == "table" and authored.mode == "lonnie_ceremony"
            and group.oddball.id == "wedding_lonnie_tackett"
            and group.oddball.stage == "ceremony" then
            return authored
        end
        if type(authored) == "table" and authored.mode == "pyromaniac_stay"
            and group.oddball.id == "pyromaniac_earl_kessler" then
            return authored
        end
        if threatCount > 0 and not (SC.Oddballs
            and type(SC.Oddballs.avoidsZombieCombat) == "function"
            and SC.Oddballs.avoidsZombieCombat(actor, group)) then
            return { priority = 18, kind = "faction", mode = "zombie_defense",
                factionId = group.id }
        end
        if type(authored) == "table" then return authored end
        if (group.standing == "Hostile" or group.lifecycle == "hostile")
            and not (SC.Oddballs and type(SC.Oddballs.isMissingAddon) == "function"
                and SC.Oddballs.isMissingAddon(group)) then
            local humanThreat = rememberHumanThreat(actor, player, stateFor(actor))
            if humanThreat then
                return { priority = humanThreat.visible and 110 or 90,
                    kind = "faction", mode = "hostile", factionId = group.id,
                    humanThreat = humanThreat }
            end
        end
        return { priority = 28, kind = "faction", mode = "oddball_idle",
            factionId = group.id }
    end
    local bandit = group.archetype == "bandit_camp"
    local member = (affiliation and affiliation.member) or memberForActor(group, actor)
    if bandit and member and (member.surrendered or member.banditLeaving) then
        local custody = captivityIntent(actor, group, member, player, nil)
        if custody then return custody end
    end
    if group.lifecycle ~= "departed" then ensureEmergencyJobs(group, threatCount) end
    if threatCount > 0 then
        if not bandit and SC.FactionRumours then
            SC.FactionRumours.observe(group, actor, snapshot)
        end
        -- A camp fighting walkers holds its challenge and toll clocks, so the
        -- fight does not use up the player's time to decide.
        if bandit and SC.BanditEncounter and type(SC.BanditEncounter.pause) == "function" then
            SC.BanditEncounter.pause(group)
        end
        -- Leave zombie combat to the natural companion combat candidate.
        return { priority = 18, kind = "faction", mode = "zombie_defense",
            factionId = group.id }
    end
    local urgent = not bandit and SC.FactionLife and SC.FactionLife.urgentIntent
        and SC.FactionLife.urgentIntent(actor, group)
    if urgent then
        return { priority = urgent.priority, kind = "faction", mode = urgent.mode,
            factionId = group.id, life = urgent }
    end
    if group.lifecycle == "departed" then return nil end

    local state = stateFor(actor)
    local raidHome, opponent = raidSite(group, member)
    if raidHome then
        local threat = raidThreat(actor, player, state, group, member, opponent, raidHome)
        if threat then
            return { priority = threat.visible and 110 or 90, kind = "faction",
                mode = "extortion_raid_combat", factionId = group.id, humanThreat = threat }
        end
    else
        state.raidContact = nil
    end
    local night = SC.BanditRaidParty
    local nightIntent = bandit and night and night.intentFor(group, member)
    if nightIntent then
        return nightDefenseIntent(actor, player, state, group, member) or nightIntent
    end
    local collecting = bandit and collectorIntent(group, member)
    if collecting then
        collecting.kind, collecting.factionId = "faction", group.id
        return collecting
    end
    local extortion = SC.FactionExtortion
    local handover = not bandit and extortion and extortion.householdIntent
        and extortion.householdIntent(actor, group, member) or nil
    if handover then
        handover.kind, handover.factionId = "faction", group.id
        return handover
    elseif raidHome then
        return { priority = 61, kind = "faction", mode = "extortion_raid_hold", factionId = group.id }
    end
    if bandit then
        local humanThreat = rememberHumanThreat(actor, player, state)
        local encounter = SC.BanditEncounter
        local phase, playerVisible
        if encounter then
            local insideLeash = humanThreat and territoryDistance(group, humanThreat.actor) <= pursuitLeash(group)
            phase, playerVisible = encounter.advance(group, actor, member, player, humanThreat, insideLeash)
        end
        if phase == "attacking" or phase == "grudge" or not encounter then
            local custody = captivityIntent(actor, group, member, player, humanThreat)
            if custody then return custody end
            if humanThreat then
                if humanThreat.visible then SC.Factions.markDiscovered(group.id) end
                return {
                    priority = humanThreat.visible and 110 or 90, kind = "faction",
                    mode = humanThreat.visible and "bandit_human" or "bandit_search",
                    factionId = group.id, humanThreat = humanThreat,
                }
            end
        end
        if (phase == "paid" or phase == "unaware") and SC.BanditToll then
            local hauling = SC.BanditToll.intent(actor, group, player)
            if hauling then return hauling end
        end
        if phase == "challenging" or phase == "demanding"
            or ((phase == "paid" or phase == "unaware") and (playerVisible or humanThreat)) then
            return { priority = 110, kind = "faction", mode = "bandit_parley", factionId = group.id }
        end
        local sound = hostileSound(actor, player, snapshot)
        if sound then
            return { priority = 65, kind = "faction", mode = "bandit_investigate",
                factionId = group.id, sound = sound }
        end
        beginPatrolIfDue(group)
        if group.bandit and member and group.bandit.patrolMemberKey == member.key then
            return { priority = 42, kind = "faction", mode = "bandit_patrol",
                factionId = group.id }
        end
        return { priority = 28, kind = "faction", mode = "guard", factionId = group.id }
    end

    updateTerritory(group, player)
    if group.lifecycle == "hostile" or group.standing == "Hostile" then
        local canReconcile = group.permanentHostility ~= true
            and SC.Factions.canReconcile(group.id) == true
        local aiming, aimingOk = U().call(player, "isAiming")
        if canReconcile and not playerInside(group, player)
            and not (aimingOk and aiming == true) then
            bark(group, "faction.restitution", "Leave the restitution where we can see it.")
            return { priority = 70, kind = "faction", mode = "restitution_watch",
                factionId = group.id }
        end
        local humanThreat = rememberHumanThreat(actor, player, stateFor(actor))
        if humanThreat then
            return { priority = humanThreat.visible and 110 or 90, kind = "faction",
                mode = "hostile", factionId = group.id, humanThreat = humanThreat }
        end
        return { priority = 28, kind = "faction", mode = "guard", factionId = group.id }
    end
    local contractIntent = SC.FactionContracts
        and type(SC.FactionContracts.intentFor) == "function"
        and SC.FactionContracts.intentFor(actor, group, player, snapshot) or nil
    if contractIntent and (tonumber(contractIntent.priority) or 0) >= 60 then
        return { priority = contractIntent.priority, kind = "faction",
            mode = contractIntent.mode, factionId = group.id, contract = contractIntent }
    end
    local lifeIntent = SC.FactionLife and type(SC.FactionLife.intentFor) == "function"
        and SC.FactionLife.intentFor(actor, group, player, snapshot) or nil
    if lifeIntent and (tonumber(lifeIntent.priority) or 0) >= 60 then
        return { priority = lifeIntent.priority, kind = "faction", mode = lifeIntent.mode,
            factionId = group.id, life = lifeIntent }
    end
    -- Meals and sleep come first, and while nothing can be boarded up now the
    -- day goes on.
    local routine = lifeIntent and lifeIntent.routine
    local resting = routine and (routine.phase == "sleep" or routine.phase == "meal")
    if group.lifecycle == "fortifying" and allJobsComplete(group) then group.lifecycle = "settled" end
    if group.lifecycle == "fortifying" and not resting
        and (not lifeIntent or jobWaiting(group, U().idOf(actor))) then
        return { priority = 57, kind = "faction", mode = "fortify", factionId = group.id }
    end
    if lifeIntent then
        return { priority = lifeIntent.priority, kind = "faction", mode = lifeIntent.mode,
            factionId = group.id, life = lifeIntent }
    end
    return { priority = 28, kind = "faction", mode = "guard", factionId = group.id }
end

function Behavior.update(actor, player, runtime, intent)
    local group, affiliation = groupFor(actor)
    if not group then return false, "not_a_faction_member" end
    local state = stateFor(actor)
    local mode = type(intent) == "table" and intent.mode or nil
    if type(group.oddball) == "table" and mode == "zombie_defense" then
        if SC.Combat and type(SC.Combat.update) == "function" then
            return SC.Combat.update(actor, player, runtime)
        end
        return false, "combat_unavailable"
    end
    if type(group.oddball) == "table" and mode ~= "hostile" then
        if SC.Oddballs and type(SC.Oddballs.update) == "function" then
            return SC.Oddballs.update(actor, player, runtime, intent, group)
        end
        return false, "oddball_behavior_unavailable"
    end
    if mode ~= "bandit_parley" then state.banditHolding = nil end
    local member = (affiliation and affiliation.member) or memberForActor(group, actor)
    if mode == "extortion_raid_combat" then
        local home, opponent = raidSite(group, member)
        local threat = intent.humanThreat
        if home and threat and threat.actor and not U().isDead(threat.actor)
            and raidTarget(group, member, opponent, home, threat.actor)
            and territoryDistance(home, actor) <= pursuitLeash(home) then
            return factionHumanCombat(actor, threat, group, state, player, home)
        end
        state.raidContact = nil
        if SC.Navigation and SC.Navigation.cancel then SC.Navigation.cancel(actor, "extortion_fight_ended") end
        U().stop(actor)
        return true, "extortion_fight_ended"
    elseif mode == "extortion_raid_hold" then
        U().stop(actor)
        return true, "extortion_raid_holding"
    elseif mode == "bandit_night_party" then
        return SC.BanditRaidParty.updateActor(actor, player, group, intent, runtime)
    elseif mode == "bandit_night_defend" then
        local threat = intent.humanThreat
        local attackers = nightAttackers(actor, group, member)
        if threat and threat.actor and attackers and attackers[threat.actor]
            and not U().isDead(threat.actor) then
            return hostile(actor, threat.actor, group, state, player, nil, { selfDefense = true })
        end
        state.raidContact = nil
        if SC.Navigation and SC.Navigation.cancel then SC.Navigation.cancel(actor, "night_defense_ended") end
        U().stop(actor)
        return true, "night_defense_ended"
    elseif mode == "collection_approach" or mode == "collection_return" then
        return SC.FactionCollection.updateActor(actor, player, group, intent)
    elseif mode == "extortion_handover" then
        return SC.FactionExtortion.updateHouseholdActor(actor, player, group, intent)
    elseif mode == "bandit_parley" then
        return banditParley(actor, player, group, state)
    elseif mode == "bandit_collect_toll" or mode == "bandit_store_toll" then
        return SC.BanditToll.update(actor, group, player, intent)
    elseif mode == "bandit_flee" or mode == "bandit_surrender" or mode == "bandit_departing" then
        return SC.BanditCaptivity.update(actor, group, member, player, intent, function()
            return factionHumanCombat(actor, intent.humanThreat, group, state, player)
        end)
    elseif mode == "bandit_human" or mode == "bandit_search" then
        local phase = group.bandit and group.bandit.engagement
        if SC.BanditEncounter and phase ~= "attacking" and phase ~= "grudge" then
            return banditParley(actor, player, group, state)
        end
        return factionHumanCombat(actor, intent.humanThreat, group, state, player)

    elseif mode == "bandit_investigate" then
        local moved, reason = moveToStaticPosition(actor, intent and intent.sound, "walk",
            "bandit_investigate_sound", group)
        if moved then
            banditBarkNearPlayer(group, actor, player, "faction.bandit.investigate",
                "Heard something. Going to look.")
        end
        return moved, reason
    elseif mode == "bandit_patrol" then
        return banditPatrol(actor, group, state, player)
    elseif mode == "hostile" then
        local threat = intent and intent.humanThreat or rememberHumanThreat(actor, player, state)
        if not threat and player and group.archetype ~= "bandit_camp" then
            local x, y, z = U().position(player)
            threat = { actor = player, id = U().idOf(player), x = x, y = y, z = z,
                visible = U().sameFloor(actor, player) and U().canSee(actor, player) }
        end
        return factionHumanCombat(actor, threat, group, state, player)
    elseif mode == "restitution_watch" then
        return guard(actor, group, state, affiliation and affiliation.role)
    end
    if type(mode) == "string" and string.sub(mode, 1, 9) == "contract_"
        and SC.FactionContracts and type(SC.FactionContracts.updateActor) == "function" then
        return SC.FactionContracts.updateActor(
            actor, player, runtime, intent.contract or intent, group, affiliation)
    end
    if type(mode) == "string" and string.sub(mode, 1, 5) == "life_"
        and SC.FactionLife and type(SC.FactionLife.updateActor) == "function" then
        local handled, reason = SC.FactionLife.updateActor(
            actor, player, runtime, intent.life or intent, group, affiliation)
        if handled or reason ~= "delegate_guard" then return handled, reason end
    end
    if mode == "fortify" or group.lifecycle == "fortifying" and mode ~= "life_routine" then
        local handled, reason = fortify(actor, group, state)
        if handled or reason ~= "no_fortification_job" then return handled, reason end
    end
    return guard(actor, group, state, affiliation and affiliation.role)
end

function Behavior.updateHumanCombat(actor, player, runtime, threat, snapshot)
    if type(threat) ~= "table" or not threat.actor then
        return false, "human_threat_unavailable"
    end
    -- Preserve faction control when a generic human candidate survives
    -- parley, collection, surrender or a household change of duty.
    local ownGroup, ownAffiliation = groupFor(actor)
    local ownMember = ownGroup and ((ownAffiliation and ownAffiliation.member)
        or memberForActor(ownGroup, actor))
    local bandit = SC.BanditEncounter and ownGroup and ownGroup.archetype == "bandit_camp"
    if bandit or raidSite(ownGroup, ownMember) then
        local factionIntent = Behavior.intentFor(actor, player, snapshot)
        if factionIntent and factionIntent.mode ~= "zombie_defense" then
            return Behavior.update(actor, player, runtime, factionIntent)
        end
        U().stop(actor)
        return true, bandit and "bandit_defending_against_zombies" or "faction_defending_against_zombies"
    end

    local state = stateFor(actor)
    local commands = SC.Commands and type(SC.Commands.peek) == "function" and SC.Commands.peek(actor) or {}
    if U().isALifeNpc(threat.actor)
        and not U().isALifeHostileToParty(threat.actor, player, actor) then
        state.humanContact = nil
        return false, "alife_hostility_ended"
    end
    if not SC.Factions or not SC.Factions.isHostileBetween(actor, threat.actor, player) then
        state.humanContact = nil
        U().stop(actor)
        return false, "human_hostility_ended"
    end
    local externalAdapter = threat.external == "project_alife" and SC.ALifeAdapter
        or threat.external == "bandits2" and SC.BanditsAdapter
        or threat.external == "addon_npc" and SC.role("addonNpcRecognition")
    if externalAdapter then
        local doctrine = commands.combatDoctrine or (commands.holdFire and "stealth") or "close_defense"
        local health = U().nativeHealth(actor)
        if doctrine == "stealth" or (type(health) == "number" and health < 35) then
            local escape = SC.Combat and SC.Combat.sharedRetreatTarget(actor, player, snapshot, threat)
            if escape and SC.Navigation then
                return SC.Navigation.request(actor, escape, "jog", {
                    action = "human_threat_retreat", seekOpenEscape = true,
                })
            end
            -- A failed escape must not suppress contact defence every tick.
            -- Keep distant Stealth contacts passive, but let a cornered actor
            -- defend against a visible close threat or a confirmed attack.
            local defenceRange = U().config("combatShoveDistance")
            if SC.Combat and type(SC.Combat.meleeRange) == "function" then
                local weapon = select(1, U().call(actor, "getPrimaryHandItem"))
                local _, reach = SC.Combat.meleeRange(actor, weapon)
                if type(reach) == "number" then defenceRange = math.max(defenceRange, reach) end
            end
            local close = U().distance(actor, threat.actor) <= defenceRange
            if threat.visible ~= true or not close
                and not externalAdapter.isAttacking(threat.actor, actor) then
                U().stop(actor)
                return true, "human_retreat_position_unavailable"
            end
        end
        if doctrine == "close_defense" and U().distance(actor, threat.actor) > 6
            and not externalAdapter.isAttacking(threat.actor, actor)
            and not (commands.recruited and externalAdapter.isAttacking(threat.actor, player)) then
            return false, "human_outside_close_defense"
        end
    end
    local group = groupFor(actor)
    if commands.recruited then group = nil end
    if threat.visible ~= true then
        if group and territoryDistance(group, threat) > pursuitLeash(group) then
            state.humanContact = nil
            return moveToStaticPosition(actor, group.house and group.house.anchor, "jog",
                "faction_break_pursuit", group)
        end
        local handled, reason = moveToStaticPosition(actor, threat, "jog",
            "companion_search_hostile_last_seen", group)
        if reason == "search_position_reached" then state.humanContact = nil end
        return handled, reason
    end
    return hostile(actor, threat.actor, group, state, player, snapshot, commands)
end

-- Standoffs (SCAddonStandoff): an add-on's strangers use the camp's
-- parley, toll pickup and fight through a camp-shaped scene. Modes: parley,
-- approach (walk up to the player), toll (pickup intent), fight (a threat),
-- search (a last seen point) and home (back to where it began).
function Behavior.standoffStep(actor, player, scene, mode, detail)
    local state = stateFor(actor)
    if mode ~= "parley" then state.banditHolding = nil end
    if mode == "parley" then return banditParley(actor, player, scene, state) end
    if mode == "fight" then return factionHumanCombat(actor, detail, scene, state, player) end
    if mode == "toll" then return SC.BanditToll.update(actor, scene, player, detail) end
    if mode == "search" then
        return moveToStaticPosition(actor, detail, "jog", "faction_search_last_seen", scene)
    end
    if mode == "home" then
        return moveToStaticPosition(actor, scene.house.anchor, "walk", "faction_return_home", scene)
    end
    if mode == "approach" then
        local nav = SC.Navigation
        if player and nav and type(nav.interactionTargets) == "function" and type(nav.requestAny) == "function" then
            local targets = nav.interactionTargets(actor, player, { maximum = 8 })
            if #targets > 0 then
                return nav.requestAny(actor, targets, "walk", factionNavigationIntent(scene, {
                    action = "bandit_toll_approach", arrivalDistance = 0.85, movingTarget = true,
                }))
            end
        end
        U().stop(actor)
        return true, "standoff_no_way_to_player"
    end
    return false, "standoff_mode_unknown"
end

function Behavior.standoffThreat(actor, player)
    return rememberHumanThreat(actor, player, stateFor(actor))
end

function Behavior.reset(actor)
    if actor then return Behavior.releaseActor(actor)
    else
        actorStates = setmetatable({}, { __mode = "k" })
        groupRosters = setmetatable({}, { __mode = "k" })
    end
end


function Behavior.releaseActor(actor)
    if actor == nil then return false end
    actorStates[actor] = nil
    -- Each roster is a strong participant array; invalidate them all so a
    -- retired native actor cannot survive through a long-lived faction group.
    for group in pairs(groupRosters) do groupRosters[group] = nil end
    return true
end

return Behavior
