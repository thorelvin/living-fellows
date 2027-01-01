-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end

SC.NavTraffic = SC.NavTraffic or {}
local Traffic = SC.NavTraffic

local chokeReservations = {}
local chokeWaiters = setmetatable({}, { __mode = "k" })
local groupPassages = {}
local ladders = {}
local ladderOwners = setmetatable({}, { __mode = "k" })
local nextLadderSweepAt = 0
local actorPassages = setmetatable({}, { __mode = "k" })
local trafficSequence = 0
local nextChokeSweepAt = 0
local stepReservations = {}
local nextStepSweepAt = 0
local yieldSessions = setmetatable({}, { __mode = "k" })
local yieldRecipients = setmetatable({}, { __mode = "k" })

local function U()
    return SC.GameplayUtil
end

local function call(context, name, ...)
    local callback = type(context) == "table" and context[name] or nil
    if type(callback) ~= "function" then return nil end
    return callback(...)
end

local function record(context, actor, kind, fields)
    call(context, "record", actor, kind, fields)
end

local function groupPassageKey(edge, cohort)
    if type(edge) ~= "table" or not edge.key or not cohort then return nil end
    local side = edge.kind == "ladder" and U().squareKey(edge.fromSquare) or nil
    return tostring(cohort) .. "|" .. tostring(edge.key) .. (side and ("|" .. side) or "")
end

local function passageTimeout(count, kind)
    count = math.max(1, tonumber(count) or 1)
    if kind == "ladder" then return math.min(105000, 6000 + count * 6000) end
    return math.min(16000, 4000 + count * 1500)
end

local function passageActor(value)
    return type(value) == "table" and value.actor or value
end

local function passageCrossed(passage, actor, context)
    if not passage or not actor then return false end
    if passage.crossed[actor] == true then return true end
    if passage.kind == "door" then
        local progress = call(context, "doorGeometry", passage, actor)
        return progress ~= nil and progress >= (U().config("doorClearanceDistance"))
    end
    if passage.kind == "ladder" and Traffic.ladderDirection(actor) ~= nil then return false end
    if passage.kind == "stairs" or passage.kind == "ladder" then
        return call(context, "sameSquare", U().squareOf(actor), passage.toSquare) == true
            or (call(context, "differentFloor", actor, passage.fromSquare) == true
                and call(context, "differentFloor", actor, passage.toSquare) ~= true)
    end
    return call(context, "sameSquare", U().squareOf(actor), passage.toSquare) == true
end

local function refreshGroupPassage(passage, now, context)
    if not passage then return nil end
    local write, changed = 1, false
    for index = 1, #(passage.participants or {}) do
        local actor = passage.participants[index]
        if U().isValidActor(actor) and not U().isDead(actor) and U().squareOf(actor) then
            if passageCrossed(passage, actor, context) then
                if passage.crossed[actor] ~= true then changed = true end
                passage.crossed[actor] = true
            end
            passage.participants[write] = actor
            write = write + 1
        else
            passage.crossed[actor] = true
            changed = true
        end
    end
    for index = #passage.participants, write, -1 do passage.participants[index] = nil end
    local complete = true
    for _, actor in ipairs(passage.participants) do
        if passage.crossed[actor] ~= true then complete = false break end
    end
    if changed then
        passage.lastProgressAt = now
        passage.expires = now + passageTimeout(#passage.participants, passage.kind)
    end
    passage.complete = complete
    if complete then passage.completedAt = passage.completedAt or now end
    return passage
end

local function sweepGroupPassages(now, context)
    for key, passage in pairs(groupPassages) do
        refreshGroupPassage(passage, now, context)
        if (passage.complete and now - (passage.completedAt or now) > 1000)
            or now >= (passage.expires or 0) then
            groupPassages[key] = nil
        end
    end
end

local groupPassageKinds = {
    door = true, window = true, window_frame = true, fence = true,
    stairs = true, slope = true, ladder = true,
}

function Traffic.observeGroupPassage(leader, edge, cohort, roster, current, context)
    if type(edge) ~= "table" or groupPassageKinds[edge.kind] ~= true then
        return nil
    end
    local now = tonumber(current) or U().nowMs()
    local key = groupPassageKey(edge, cohort)
    if not key then return nil end
    local passage = groupPassages[key]
    if not passage then
        local participants, seen = {}, setmetatable({}, { __mode = "k" })
        local roles = setmetatable({}, { __mode = "k" })
        for _, value in ipairs(type(roster) == "table" and roster or {}) do
            local actor = passageActor(value)
            if actor and actor ~= leader and not seen[actor] and U().isValidActor(actor)
                and U().sameFloor(actor, edge.fromSquare)
                and U().distance(actor, edge.fromSquare) <= 12 then
                participants[#participants + 1] = actor
                roles[actor] = type(value) == "table" and value.cqbRole or nil
                seen[actor] = true
            end
        end
        passage = {
            key = key, cohort = cohort, kind = edge.kind, object = edge.object,
            fromSquare = edge.fromSquare, toSquare = edge.toSquare,
            owner = leader, participants = participants,
            crossed = setmetatable({}, { __mode = "k" }),
            roles = roles,
            yieldUntil = setmetatable({}, { __mode = "k" }),
            startedAt = now, lastProgressAt = now,
            expires = now + passageTimeout(#participants, edge.kind),
        }
        groupPassages[key] = passage
    end
    return refreshGroupPassage(passage, now, context)
end

local LADDER_LEASE_MS = 1500
local LADDER_QUEUE_TTL_MS = 2200
local LADDER_WAIT_OFFSETS = {
    { 2, 0 }, { 2, -1 }, { 2, 1 }, { 1, -2 }, { 1, 2 },
    { 0, -2 }, { 0, 2 }, { -1, -2 }, { -1, 2 },
    { -2, -1 }, { -2, 1 }, { -2, 0 },
    { 3, 0 }, { 3, -1 }, { 3, 1 }, { 0, -3 }, { 0, 3 }, { -3, 0 },
    { 4, 0 }, { 0, -4 }, { 0, 4 }, { -4, 0 },
}

function Traffic.ladderDirection(actor)
    if not actor then return nil end
    if U().call(actor, "isClimbingLadder") == true then return "up" end
    if U().call(actor, "isClimbingDownLadder") == true then return "down" end
end

local function ladderOccupies(link, actor)
    if not Traffic.ladderDirection(actor) then return false end
    local x, y, z = U().position(actor)
    local _, _, low = U().position(link.bottom)
    local _, _, high = U().position(link.top)
    if x == nil or low == nil or high == nil or z < low - 0.12 or z > high + 0.12 then return false end
    local square = U().squareOf(actor)
    return U().sameSquare(square, link.bottom) or U().sameSquare(square, link.top)
        or (x - (link.x + 0.5)) ^ 2 + (y - (link.y + 0.5)) ^ 2 <= 1.15 ^ 2
end

function Traffic.ladderCleared(link, actor)
    if Traffic.ladderDirection(actor) then return false end
    local square = U().squareOf(actor)
    local x, y, z = U().position(actor)
    local tx, ty, floor = U().position(square)
    -- The square reference can change before the actor has stepped across
    -- the edge. Keep the shaft owned until both readings agree.
    return x ~= nil and y ~= nil and z ~= nil and floor ~= nil
        and math.floor(x) == tx and math.floor(y) == ty and math.abs(z - floor) <= 0.1
        and U().call(square, "TreatAsSolidFloor") == true
        and not U().sameSquare(square, link.bottom) and not U().sameSquare(square, link.top)
end

local function freeLadder(slot)
    if slot and slot.owner then
        local actor = slot.owner.actor
        if ladderOwners[actor] == slot then ladderOwners[actor] = nil end
        slot.owner = nil
    end
end

local function reconcileLadder(slot, now)
    local owner = slot and slot.owner
    if not owner then return end
    local actor = owner.actor
    if U().isDead(actor) then freeLadder(slot) return end
    if ladderOccupies(slot.link, actor) then
        owner.committed = true
        return
    end
    if owner.committed then
        -- Once dispatched, time cannot clear a climber or a grounded actor
        -- still on the landing. An unloaded actor has no physical square.
        if U().squareOf(actor) == nil or Traffic.ladderCleared(slot.link, actor) then freeLadder(slot) end
    elseif now >= owner.expires then
        freeLadder(slot)
    end
end

local function ladderSlot(link, now)
    if type(link) ~= "table" or type(link.key) ~= "string" or not link.bottom or not link.top
        or type(link.x) ~= "number" or type(link.y) ~= "number" then return nil end
    if now >= nextLadderSweepAt then
        nextLadderSweepAt = now + 2000
        for key, slot in pairs(ladders) do
            reconcileLadder(slot, now)
            local waiting = false
            for actor, waiter in pairs(slot.waiters) do
                if waiter.expires <= now or not U().isValidActor(actor) then
                    slot.waiters[actor] = nil
                else waiting = true end
            end
            if not slot.owner and not waiting then ladders[key] = nil end
        end
    end
    local slot = ladders[link.key]
    if not slot then
        slot = { link = link, waiters = setmetatable({}, { __mode = "k" }) }
        ladders[link.key] = slot
    end
    reconcileLadder(slot, now)
    -- Prefer the latest exact square references from the topology read.
    slot.link = link
    return slot
end

local function setLadderOwner(slot, actor, entry, exit, now, committed)
    local other = ladderOwners[actor]
    if other and other ~= slot then
        reconcileLadder(other, now)
        if other.owner and other.owner.committed then return false end
        freeLadder(other)
    end
    slot.owner = { actor = actor, entry = entry, exit = exit,
        expires = now + LADDER_LEASE_MS, committed = committed == true }
    slot.waiters[actor] = nil
    ladderOwners[actor] = slot
    return true
end

function Traffic.observeLadder(link, actor, entry, exit, current)
    local now = tonumber(current) or U().nowMs()
    local slot = ladderSlot(link, now)
    if not slot or not ladderOccupies(link, actor) then return false end
    if slot.owner and slot.owner.actor == actor then
        slot.owner.committed = true
        return true
    end
    if slot.owner and slot.owner.committed then return false end
    freeLadder(slot)
    return setLadderOwner(slot, actor, entry, exit, now, true)
end

local function ladderEntry(link, actor, intent)
    local down = intent and intent.ladderDown
    if down == nil then down = U().sameFloor(actor, link.top) end
    return down and link.top or link.bottom, down and link.bottom or link.top
end

local function ladderWaitSquare(slot, actor, entry, now, index)
    local utility = U()
    local x, y, z = utility.position(entry)
    local link = slot.link
    if x == nil then return nil end
    -- Queue outwards from the standing end, away from the suspended shaft.
    -- Rotating the same bounded candidate ring preserves roster order.
    local dx, dy = link.dx or 0, link.dy or -1
    if utility.sameSquare(entry, link.bottom) then dx, dy = -dx, -dy end
    local navigation = SC.Navigation
    local openRoute = navigation and navigation._fastOpenRouteForRequest
    local source = utility.squareOf(actor)
    local options = { actor = actor, ignoreLivingCrowds = true, maximumSteps = 8 }
    local fallback, connected
    for offset = 0, #LADDER_WAIT_OFFSETS - 1 do
        local delta = LADDER_WAIT_OFFSETS[(offset + math.max(1, index or 1) - 1) % #LADDER_WAIT_OFFSETS + 1]
        local tx, ty = x + delta[1] * dx - delta[2] * dy,
            y + delta[1] * dy + delta[2] * dx
        local square = utility.gridSquare(tx, ty, z)
        if square and utility.call(square, "TreatAsSolidFloor") == true
            and utility.isSquareFree(square)
            and (not utility.movingBlocker or not utility.movingBlocker(square, actor)) then
            local key = utility.squareKey(square)
            local reserved = false
            for other, waiter in pairs(slot.waiters) do
                if other ~= actor and waiter.waitKey == key and waiter.expires > now then
                    reserved = true
                    break
                end
            end
            if not reserved then
                if not openRoute or not source then return square, key end
                fallback = fallback or square
                -- Keep the queue on the entry side of a wall or fence when
                -- possible. An occupied ladder does not invalidate the route
                -- to it, since waiters stop at their own standing squares.
                if openRoute(square, entry, options) then
                    if openRoute(source, square, options) then return square, key end
                    connected = connected or square
                end
            end
        end
    end
    local square = connected or fallback
    return square, square and utility.squareKey(square)
end

function Traffic.ladderWaitingSquare(link, actor, entry, current, index)
    local now = tonumber(current) or U().nowMs()
    local slot = ladderSlot(link, now)
    if not slot or not entry then return nil end
    local waiter = slot.waiters[actor]
    if not waiter then
        trafficSequence = trafficSequence + 1
        waiter = { sequence = trafficSequence }
        slot.waiters[actor] = waiter
    end
    waiter.expires = now + LADDER_QUEUE_TTL_MS
    -- A player being followed has not finished crossing yet. A staging
    -- position is not eligible for the actual climb lease.
    local utility = U()
    local square = waiter.square
    if square and utility.sameSquare(entry, waiter.waitEntry)
        and utility.call(square, "TreatAsSolidFloor") == true and utility.isSquareFree(square)
        and (not utility.movingBlocker or not utility.movingBlocker(square, actor)) then
        return square
    end
    local key
    local topology = SC.Topology
    if topology and topology.withReadBatch then
        square, key = topology.withReadBatch(ladderWaitSquare, slot, actor, entry, now, index)
    else
        square, key = ladderWaitSquare(slot, actor, entry, now, index)
    end
    waiter.square, waiter.waitKey, waiter.waitEntry = square, key, entry
    return square
end

function Traffic.reserveLadder(link, actor, intent, current)
    local now = tonumber(current) or U().nowMs()
    local slot = ladderSlot(link, now)
    if not slot or not actor then return false, "ladder_unavailable" end
    local entry, exit = ladderEntry(link, actor, intent)
    local primary = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
    local direction = primary and primary ~= actor and Traffic.ladderDirection(primary) or nil
    if direction then
        local down = direction == "down"
        Traffic.observeLadder(link, primary,
            down and link.top or link.bottom, down and link.bottom or link.top, now)
    end
    local owner = slot.owner
    if owner and owner.actor == actor then
        owner.expires = now + LADDER_LEASE_MS
        return true
    end
    local rank, roster = math.huge, intent and intent.groupParticipants or nil
    for index, value in ipairs(roster or {}) do
        if passageActor(value) == actor then rank = index break end
    end
    local waiting = slot.waiters[actor]
    if not waiting then
        trafficSequence = trafficSequence + 1
        waiting = { sequence = trafficSequence }
        slot.waiters[actor] = waiting
    end
    waiting.expires, waiting.requested, waiting.rank = now + LADDER_QUEUE_TTL_MS, true, rank
    waiting.cohort, waiting.entry = intent and intent.cohortKey or nil, entry
    local first, ready = waiting, { waiting }
    for other, waiter in pairs(slot.waiters) do
        if other ~= actor and waiter.requested and waiter.expires > now
            and U().isValidActor(other) and U().distance(other, waiter.entry) <= 5 then
            ready[#ready + 1] = waiter
            if waiter.sequence < first.sequence then first = waiter end
        end
    end
    local cohort = first.cohort
    if cohort then
        for _, waiter in ipairs(ready) do
            if waiter.cohort == cohort and waiter.entry == first.entry
                and (waiter.rank < first.rank or waiter.rank == first.rank and waiter.sequence < first.sequence)
                then first = waiter end
        end
    end
    if not owner and first == waiting and setLadderOwner(slot, actor, entry, exit, now, false) then
        return true
    end
    local square = Traffic.ladderWaitingSquare(link, actor, entry, now, rank < math.huge and rank or 1)
    return false, "ladder_waiting", square
end

function Traffic.markLadderStarted(link, actor, entry, exit)
    local slot = link and ladders[link.key]
    local owner = slot and slot.owner
    if not owner or owner.actor ~= actor then return false end
    owner.entry, owner.exit = entry, exit
    owner.committed = true
    return true
end

function Traffic.releaseLadder(link, actor, confirmedPreEntry)
    local slot = link and ladders[link.key]
    if not slot then return true end
    slot.waiters[actor] = nil
    local owner = slot.owner
    if not owner or owner.actor ~= actor then return true end
    if ladderOccupies(slot.link, actor) or owner.committed and confirmedPreEntry ~= true
        and not Traffic.ladderCleared(slot.link, actor) then return false end
    freeLadder(slot)
    return true
end

function Traffic.pulseLadder(actor, current)
    local slot = actor and ladderOwners[actor]
    if not slot then return false end
    reconcileLadder(slot, tonumber(current) or U().nowMs())
    return slot.owner ~= nil and slot.owner.actor == actor
end

local passageRoleOrder = {
    point = 1, assault = 2, ranged_support = 3, rear_guard = 4,
}

local function passageHead(passage, now)
    local approachRadius = U().config("navigationPassageApproachRadius")
    local leaseMs = U().config("navigationPassageHeadLeaseMs")
    local stallMs = U().config("navigationPassageStallMs")
    local progressDistance = U().config("navigationGoalProgressDistance")
    local head = passage.head
    if head and passage.crossed[head] ~= true and U().isValidActor(head) then
        local nearby, distance = U().arrived(head, passage.fromSquare, {
            targetKind = "square", distance = approachRadius,
        })
        if distance + progressDistance < (passage.headDistance or math.huge) then
            passage.headDistance, passage.headProgressAt = distance, now
        end
        local stalled = now - (passage.headProgressAt or passage.headSince or now) > stallMs
        local expired = now - (passage.headSince or now) > leaseMs
        if nearby and not stalled and not expired then return head end
        passage.yieldUntil[head] = now
            + (U().config("navigationPassageYieldMs"))
    end

    local candidates = {}
    for index, member in ipairs(passage.participants or {}) do
        if passage.crossed[member] ~= true and U().isValidActor(member) then
            local nearby, distance = U().arrived(member, passage.fromSquare, {
                targetKind = "square", distance = approachRadius,
            })
            if nearby and now >= (tonumber(passage.yieldUntil[member]) or 0) then
                candidates[#candidates + 1] = {
                    actor = member, index = index, distance = distance,
                    rank = passageRoleOrder[passage.roles[member]] or 9,
                }
            end
        end
    end
    if #candidates == 0 then
        for index, member in ipairs(passage.participants or {}) do
            if passage.crossed[member] ~= true and U().isValidActor(member) then
                local nearby, distance = U().arrived(member, passage.fromSquare, {
                    targetKind = "square", distance = approachRadius,
                })
                if nearby then
                    candidates[#candidates + 1] = {
                        actor = member, index = index, distance = distance,
                        rank = passageRoleOrder[passage.roles[member]] or 9,
                    }
                end
            end
        end
    end
    table.sort(candidates, function(left, right)
        if left.rank ~= right.rank then return left.rank < right.rank end
        return left.index < right.index
    end)
    local selected = candidates[1]
    passage.head = selected and selected.actor or nil
    passage.headSince = selected and now or nil
    passage.headProgressAt = selected and now or nil
    passage.headDistance = selected and selected.distance or nil
    return passage.head
end

function Traffic.groupPassageActive(edge, cohort, current, context)
    if type(edge) ~= "table" or not edge.key or not cohort then return false end
    local now = tonumber(current) or U().nowMs()
    sweepGroupPassages(now, context)
    local key = groupPassageKey(edge, cohort)
    local passage = key and groupPassages[key] or nil
    if not passage then return false, key end
    refreshGroupPassage(passage, now, context)
    return passage.complete ~= true and now < (passage.expires or 0), key
end

function Traffic.activePassageKey(key, current, context)
    local passage = key and groupPassages[key] or nil
    if not passage then return false end
    local now = tonumber(current) or U().nowMs()
    refreshGroupPassage(passage, now, context)
    return passage.complete ~= true and now < (passage.expires or 0)
end

function Traffic.ensureGroupPassage(actor, state, sourceSquare, nextSquare, kind,
        intent, now, context)
    if kind == "open" and (call(context, "squareHasStairs", sourceSquare) == true
        or call(context, "squareHasStairs", nextSquare) == true
        or call(context, "differentFloor", sourceSquare, nextSquare) == true) then
        kind = "stairs"
    end
    if kind == "open" and (call(context, "squareHasSlope", sourceSquare) == true
        or call(context, "squareHasSlope", nextSquare) == true) then
        kind = "slope"
    end
    if groupPassageKinds[kind] ~= true then return true end
    local cohort = intent and intent.cohortKey
    if not cohort then return true end
    sweepGroupPassages(now, context)
    local edge = call(context, "edgeAffordance", sourceSquare, nextSquare)
    if not edge then return true end
    local key = groupPassageKey(edge, cohort)
    local passage = groupPassages[key]
    if not passage then
        passage = Traffic.observeGroupPassage(nil, edge, cohort,
            intent.groupParticipants, now, context)
    end
    if not passage then return true end
    local present = false
    for _, member in ipairs(passage.participants) do
        if member == actor then present = true break end
    end
    if not present then passage.participants[#passage.participants + 1] = actor end
    passage.roles = passage.roles or setmetatable({}, { __mode = "k" })
    passage.yieldUntil = passage.yieldUntil or setmetatable({}, { __mode = "k" })
    if intent and intent.cqbRole then passage.roles[actor] = intent.cqbRole end
    refreshGroupPassage(passage, now, context)
    state.currentPassageKey = key
    actorPassages[actor] = key
    if passage.crossed[actor] == true then return true end
    local head = passageHead(passage, now)
    if head ~= actor and intent and intent.urgent == true then
        local occupied = false
        for _, member in ipairs(passage.participants) do
            if member ~= actor and call(context, "occupiesDoorway", member, passage) == true then
                occupied = true
                break
            end
        end
        if not occupied then
            for index, member in ipairs(passage.participants) do
                if member == actor then table.remove(passage.participants, index) break end
            end
            table.insert(passage.participants, 1, actor)
            head = actor
            passage.head = actor
            passage.headSince, passage.headProgressAt = now, now
            passage.headDistance = select(2, U().arrived(actor, passage.fromSquare, {
                targetKind = "square", distance = 0,
            }))
        end
    end
    if head ~= actor then
        if state.passageQueueOwner ~= head then
            record(context, actor, "passage_queued", {
                status = "waiting_for:" .. tostring(U().idOf(head)), nextSquare = nextSquare,
            })
        end
        state.passageQueueOwner = head
        return false, head
    end
    if state.passageQueueOwner ~= nil then
        record(context, actor, "passage_acquired", {
            status = passage.kind, nextSquare = nextSquare,
        })
    end
    state.passageQueueOwner = nil
    return true
end

function Traffic.markActorPassage(actor, state, now, context)
    local key = state and (state.currentPassageKey or actorPassages[actor])
        or actorPassages[actor]
    local passage = key and groupPassages[key] or nil
    if not passage then return end
    if passageCrossed(passage, actor, context) then
        passage.crossed[actor] = true
        passage.lastProgressAt = now
        passage.expires = now + passageTimeout(#passage.participants, passage.kind)
        refreshGroupPassage(passage, now, context)
        if passage.complete then
            if state then state.currentPassageKey = nil end
            actorPassages[actor] = nil
        end
    end
end

function Traffic.actorPassageKey(actor, state)
    return state and state.currentPassageKey or actor and actorPassages[actor] or nil
end

function Traffic.priority(intent)
    if type(intent) ~= "table" then return 10 end
    if intent.urgent == true then return 100 end
    if tonumber(intent.movementPriority) then return tonumber(intent.movementPriority) end
    local action = tostring(intent.action or "")
    if string.find(action, "retreat", 1, true) or string.find(action, "rescue", 1, true)
        or string.find(action, "combat", 1, true) then return 80 end
    if string.find(action, "medical", 1, true) then return 70 end
    if string.find(action, "conversation", 1, true) then return 30 end
    if string.find(action, "follow", 1, true) or action == "regroup" then return 20 end
    return 40
end

local function commandSerial(actor)
    local value, known = U().call(actor, "getModData")
    if not known or type(value) ~= "table" then return nil end
    return tonumber(value.SC_CommandSerial) or 0
end

local function endYield(session, reason)
    if not session then return end
    session.ended, session.endReason = true, reason
    if yieldSessions[session.requester] == session then yieldSessions[session.requester] = nil end
    if yieldRecipients[session.blocker] == session then yieldRecipients[session.blocker] = nil end
    local state = session.blockerState
    if state then
        if state.crowdMove and state.crowdMove.yieldSession == session then
            state.crowdMove = nil
            local request = state.lastApproachRequest
            if request and request.crowdYieldSession == session then
                -- The requester may end this session before the recipient's
                -- next turn. Retain proof of the exact physical move to revoke.
                state.endedCrowdYield = { session = session, request = request }
            end
        end
        if state.forcedYieldFor == session.requester then state.forcedYieldFor = nil end
    end
end

function Traffic.cancelYield(actor, reason)
    endYield(yieldSessions[actor], reason or "cancelled")
    endYield(yieldRecipients[actor], reason or "cancelled")
end

function Traffic.pollYield(actor, now, snapshot)
    local session = yieldSessions[actor] or yieldRecipients[actor]
    if not session then return nil end
    local utility = U()
    snapshot = type(snapshot) == "table" and snapshot or {}
    local reason
    if now >= session.expiresAt then reason = "expired"
    elseif not utility.isValidActor(session.requester) or utility.isDead(session.requester)
        or not utility.isValidActor(session.blocker) or utility.isDead(session.blocker)
        or not utility.sameFloor(session.requester, session.blocker) then reason = "actor_unavailable"
    elseif commandSerial(session.requester) ~= session.requesterSerial
        or commandSerial(session.blocker) ~= session.blockerSerial
        or session.requesterState.routeTargetSignature ~= session.targetSignature then reason = "owner_changed"
    elseif (tonumber(snapshot.immediateCount) or 0) > 0
        or (tonumber(snapshot.pressure) or 0) >= 1.5 or snapshot.humanThreat ~= nil then reason = "danger"
    else
        local rx, ry = utility.position(session.requester)
        local dx, dy = session.toX - session.fromX, session.toY - session.fromY
        local length = math.sqrt(dx * dx + dy * dy)
        local passed = rx and length > 0.001
            and ((rx - session.fromX) * dx + (ry - session.fromY) * dy) / length >= length + 0.25
        local arrived = utility.sameSquare(session.requester, session.contested)
        if session.clearanceReached and (passed or arrived)
            and utility.distanceSq(session.requester, session.blocker) >= 1 then reason = "passed"
        elseif not session.clearanceReached and now - session.startedAt >= 3500 then
            -- Busy, asleep or wedged in: they have not taken one step since they
            -- were asked. Stop waiting, so the requester can look for another way.
            local bx, by = utility.position(session.blocker)
            if bx and session.blockerX and not session.blockerMoved then
                local mx, my = bx - session.blockerX, by - session.blockerY
                session.blockerMoved = mx * mx + my * my >= 0.04
                if not session.blockerMoved then reason = "ignored" end
            end
        end
    end
    if reason then endYield(session, reason) return nil, reason end
    return session
end

function Traffic.waitingForYield(actor, now)
    local session = yieldSessions[actor]
    return session ~= nil and now < session.expiresAt
end

-- True once for each request to step aside, when the way first opens.
function Traffic.resumeAfterYield(actor, now)
    local session = yieldSessions[actor]
    if not session or session.resumed or now >= session.expiresAt then return false end
    session.resumed = true
    return true
end

function Traffic.beginYield(requester, blocker, requesterState, blockerState, clearance,
        contested, intent, now, corridor)
    local snapshot = type(intent) == "table" and type(intent.snapshot) == "table" and intent.snapshot or {}
    if (tonumber(snapshot.immediateCount) or 0) > 0
        or (tonumber(snapshot.pressure) or 0) >= 1.5 or snapshot.humanThreat ~= nil then
        return nil, false
    end
    local existing = Traffic.pollYield(requester, now, intent and intent.snapshot)
    if existing then return existing, false end
    local occupied = Traffic.pollYield(blocker, now, intent and intent.snapshot)
    if occupied then return nil, false end
    local utility = U()
    local fromX, fromY = utility.position(requester)
    local toX, toY = utility.position(contested)
    if fromX == nil or toX == nil or clearance == nil then return nil, false end
    local blockerX, blockerY = utility.position(blocker)
    local session = {
        requester = requester, blocker = blocker, requesterState = requesterState,
        blockerState = blockerState, clearance = clearance, contested = contested,
        requesterSerial = commandSerial(requester), blockerSerial = commandSerial(blocker),
        targetSignature = requesterState.routeTargetSignature,
        fromX = fromX, fromY = fromY, toX = toX + 0.5, toY = toY + 0.5,
        blockerX = blockerX, blockerY = blockerY,
        startedAt = now, expiresAt = now + (corridor and 12000 or 6000),
        blockerToken = blockerState.lastApproachRequest and blockerState.lastApproachRequest.intent
            and blockerState.lastApproachRequest.intent.supervisorToken,
    }
    yieldSessions[requester], yieldRecipients[blocker] = session, session
    blockerState.forcedYieldFor = requester
    blockerState.crowdMove = {
        square = clearance, requestedBy = requester, requestedAt = now,
        expiresAt = session.expiresAt, reason = corridor and "corridor" or "choke",
        yieldSession = session,
    }
    return session, true
end

function Traffic.releaseChoke(state, actor, context)
    local released = state and type(state.chokeReservationKeys) == "table"
        and #state.chokeReservationKeys > 0
    for _, key in ipairs(state and state.chokeReservationKeys or {}) do
        local entry = chokeReservations[key]
        if entry and entry.actor == actor then chokeReservations[key] = nil end
    end
    chokeWaiters[actor] = nil
    if state then
        state.chokeReservationKeys = nil
        state.chokeQueueOwner = nil
        state.chokeQueueSince = nil
    end
    if released then
        record(context, actor, "choke_released", { status = "corridor_clear" })
    end
end

function Traffic.ownsChoke(state, actor, now)
    for _, key in ipairs(state.chokeReservationKeys) do
        local entry = chokeReservations[key]
        if not entry or entry.actor ~= actor or entry.expires <= now then return false end
    end
    return true
end

-- The one who holds a passage has to come out of it before a waiter can use
-- it, whatever their errands are. Without this a waiter standing at the exit
-- kept right of way by ID, and both stood still until the reservation ran out.
function Traffic.passageOwner(actor, state, blocker, blockerState, now)
    local function holds(one, oneState)
        return oneState and type(oneState.chokeReservationKeys) == "table"
            and #oneState.chokeReservationKeys > 0 and Traffic.ownsChoke(oneState, one, now)
    end
    if blockerState and blockerState.chokeQueueOwner == actor and holds(actor, state) then return actor end
    if state and state.chokeQueueOwner == blocker and holds(blocker, blockerState) then return blocker end
end

function Traffic.extendChoke(state, actor, untilAt)
    for _, key in ipairs(state and state.chokeReservationKeys or {}) do
        local entry = chokeReservations[key]
        if entry and entry.actor == actor then
            entry.expires = math.max(tonumber(entry.expires) or 0, tonumber(untilAt) or 0)
        end
    end
end

local function chokeEdgeKey(first, second, context)
    local firstKey = call(context, "squareKey", first)
    local secondKey = call(context, "squareKey", second)
    if not firstKey or not secondKey then return nil end
    if firstKey > secondKey then firstKey, secondKey = secondKey, firstKey end
    return "edge:" .. firstKey .. "<>" .. secondKey
end

local function waiterOverlaps(keys, waiter)
    if type(waiter) ~= "table" or type(waiter.keys) ~= "table" then return false end
    local wanted = {}
    for _, key in ipairs(keys or {}) do wanted[key] = true end
    for _, key in ipairs(waiter.keys) do if wanted[key] then return true end end
    return false
end

local function waiterBefore(first, second)
    if second == nil then return true end
    if first.priority ~= second.priority then return first.priority > second.priority end
    if first.ticket ~= second.ticket then return first.ticket < second.ticket end
    return tostring(first.id) < tostring(second.id)
end

local function bestChokeWaiter(keys, now)
    local best
    for candidate, waiter in pairs(chokeWaiters) do
        if not waiter or waiter.expires <= now then
            chokeWaiters[candidate] = nil
        elseif waiterOverlaps(keys, waiter) and waiterBefore(waiter, best) then
            best = waiter
        end
    end
    return best
end

function Traffic.reserveChoke(sourceSquare, nextSquare, afterSquare, actor, state,
        intent, now, context)
    if now >= nextChokeSweepAt then
        for key, entry in pairs(chokeReservations) do
            if not entry or entry.expires <= now then chokeReservations[key] = nil end
        end
        nextChokeSweepAt = now + 5000
    end
    local keys, seen = {}, {}
    local function add(key)
        if key and not seen[key] then seen[key] = true keys[#keys + 1] = key end
    end
    add(chokeEdgeKey(sourceSquare, nextSquare, context))
    local nextKey = call(context, "squareKey", nextSquare)
    add(nextKey and "square:" .. tostring(nextKey) or nil)
    if (U().config("navigationChokeCorridorNodes")) >= 3 then
        add(chokeEdgeKey(nextSquare, afterSquare, context))
        local afterKey = call(context, "squareKey", afterSquare)
        add(afterKey and "square:" .. tostring(afterKey) or nil)
    end
    if #keys == 0 then return false end
    local owner
    for _, key in ipairs(keys) do
        local existing = chokeReservations[key]
        if existing and existing.actor ~= actor and existing.expires > now then
            owner = existing.actor
            break
        end
    end
    local waiting = chokeWaiters[actor]
    if owner then
        if not waiting then
            trafficSequence = trafficSequence + 1
            waiting = {
                actor = actor, id = tostring(U().idOf(actor)), ticket = trafficSequence,
                since = now,
            }
        end
        waiting.keys = keys
        waiting.priority = Traffic.priority(intent)
        waiting.expires = now + (U().config("navigationTrafficWaiterMs"))
        chokeWaiters[actor] = waiting
        if state.chokeQueueOwner ~= owner then
            record(context, actor, "choke_queued", {
                status = "waiting_for:" .. tostring(U().idOf(owner)),
                nextSquare = nextSquare,
            })
        end
        state.chokeQueueOwner = owner
        state.chokeQueueSince = state.chokeQueueSince or now
        return false, owner
    end
    local retained = type(state.chokeReservationKeys) == "table"
        and #state.chokeReservationKeys == #keys
    if retained then
        local currentKeys = {}
        for _, key in ipairs(state.chokeReservationKeys) do currentKeys[key] = true end
        for _, key in ipairs(keys) do
            local entry = chokeReservations[key]
            if not currentKeys[key] or not entry or entry.actor ~= actor then
                retained = false
                break
            end
        end
    end
    if retained then
        local expiry = now + (U().config("navigationChokeReservationMs"))
        for _, key in ipairs(keys) do chokeReservations[key].expires = expiry end
        chokeWaiters[actor] = nil
        state.chokeQueueOwner, state.chokeQueueSince = nil, nil
        return true
    end
    local best = bestChokeWaiter(keys, now)
    if best and best.actor ~= actor then
        state.chokeQueueOwner = best.actor
        state.chokeQueueSince = state.chokeQueueSince or now
        return false, best.actor
    end
    Traffic.releaseChoke(state, actor, context)
    local expiry = now + (U().config("navigationChokeReservationMs"))
    local priority = Traffic.priority(intent)
    local id = tostring(U().idOf(actor))
    for _, key in ipairs(keys) do
        chokeReservations[key] = {
            actor = actor, id = id, priority = priority, expires = expiry,
        }
    end
    state.chokeReservationKeys = keys
    state.chokeQueueOwner = nil
    state.chokeQueueSince = nil
    record(context, actor, "choke_acquired", {
        status = "keys:" .. tostring(#keys), nextSquare = nextSquare,
    })
    return true
end

function Traffic.releaseStep(state, actor)
    local key = state and state.stepReservationKey or nil
    local reservation = key and stepReservations[key] or nil
    if reservation and reservation.actor == actor then stepReservations[key] = nil end
    if state then state.stepReservationKey = nil end
end

function Traffic.reserveStep(square, actor, state, intent, now, context)
    if now >= nextStepSweepAt then
        for key, entry in pairs(stepReservations) do
            if not entry or entry.expires <= now then stepReservations[key] = nil end
        end
        nextStepSweepAt = now + 3000
    end
    local key = call(context, "squareKey", square)
    if not key then return false end
    local priority = Traffic.priority(intent)
    local id = tostring(U().idOf(actor))
    local existing = stepReservations[key]
    if existing and existing.actor ~= actor and existing.expires > now then
        if state.stepQueueOwner ~= existing.actor then
            record(context, actor, "step_queued", {
                status = "waiting_for:" .. tostring(existing.id), nextSquare = square,
            })
        end
        state.stepQueueOwner = existing.actor
        state.stepQueueSince = state.stepQueueSince or now
        return false, existing.actor
    end
    Traffic.releaseStep(state, actor)
    stepReservations[key] = {
        actor = actor,
        id = id,
        priority = priority,
        expires = now + (U().config("navigationStepReservationMs")),
    }
    state.stepReservationKey = key
    state.stepQueueOwner = nil
    state.stepQueueSince = nil
    return true
end

function Traffic.cancel(actor, state, context)
    Traffic.cancelYield(actor, "navigation_cancelled")
    local passageKey = actor and actorPassages[actor] or nil
    local passage = passageKey and groupPassages[passageKey] or nil
    if passage and actor then passage.crossed[actor] = true end
    if actor then actorPassages[actor] = nil end
    Traffic.releaseStep(state, actor)
    Traffic.releaseChoke(state, actor, context)
end

function Traffic.releaseActor(actor)
    if actor == nil then return false end
    local ladder = ladderOwners[actor]
    if ladder then freeLadder(ladder) end
    Traffic.cancelYield(actor, "actor_removed")
    chokeWaiters[actor] = nil
    actorPassages[actor] = nil
    for key, entry in pairs(chokeReservations) do
        if entry and entry.actor == actor then chokeReservations[key] = nil end
    end
    for key, entry in pairs(stepReservations) do
        if entry and entry.actor == actor then stepReservations[key] = nil end
    end
    for key, passage in pairs(groupPassages) do
        if passage.owner == actor then
            groupPassages[key] = nil
        else
            local write = 1
            for index = 1, #(passage.participants or {}) do
                local participant = passage.participants[index]
                if participant ~= actor then
                    passage.participants[write] = participant
                    write = write + 1
                end
            end
            for index = #(passage.participants or {}), write, -1 do
                passage.participants[index] = nil
            end
            if passage.crossed then passage.crossed[actor] = nil end
            if passage.roles then passage.roles[actor] = nil end
            if passage.yieldUntil then passage.yieldUntil[actor] = nil end
            if passage.head == actor then
                passage.head, passage.headDistance, passage.headSince,
                    passage.headProgressAt = nil, nil, nil, nil
            end
        end
    end
    return true
end

function Traffic.reset()
    for _, session in pairs(yieldSessions) do endYield(session, "reset") end
    yieldSessions = setmetatable({}, { __mode = "k" })
    yieldRecipients = setmetatable({}, { __mode = "k" })
    chokeReservations = {}
    chokeWaiters = setmetatable({}, { __mode = "k" })
    groupPassages = {}
    ladders = {}
    ladderOwners = setmetatable({}, { __mode = "k" })
    nextLadderSweepAt = 0
    actorPassages = setmetatable({}, { __mode = "k" })
    trafficSequence = 0
    nextChokeSweepAt = 0
    stepReservations = {}
    nextStepSweepAt = 0
end

return Traffic
