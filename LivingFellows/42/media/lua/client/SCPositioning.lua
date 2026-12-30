-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end

SC.Positioning = SC.Positioning or {}
local Positioning = SC.Positioning

-- Local X is right/left of the leader; local Y is distance behind the
-- leader's travel direction. Stable identity ordering prevents companions
-- swapping sides from one decision pulse to the next.
local formationOffsets = {
    { -1, 1 }, { 1, 1 }, { -2, 0 }, { 2, 0 },
    { -2, 2 }, { 2, 2 }, { -1, 3 }, { 1, 3 },
}

-- The player remains the formation leader. These roles order the followers
-- behind them: a close fighter takes the first portal slot, firearm users stay
-- in the protected middle, and the rear guard crosses last. The assignment is
-- derived from doctrine, personality and the equipped weapon on the bounded
-- fireteam-roster pulse rather than by adding work to every frame.
local cqbRoleOrder = {
    point = 1,
    assault = 2,
    ranged_support = 3,
    rear_guard = 4,
}

local states = setmetatable({}, { __mode = "k" })
local leaderStates = setmetatable({}, { __mode = "k" })
local targetReservations = {}
local nextReservationSweepAt = 0
local emptyFireteam = {}
local emptyFireteamSlots = setmetatable({}, { __mode = "k" })

local function U()
    return SC.GameplayUtil
end

local function stateFor(actor)
    local state = states[actor]
    if state == nil then
        state = {}
        states[actor] = state
    end
    return state
end

local function clearCatchUp(state)
    if type(state) ~= "table" then return end
    state.catchUpActive = nil
    state.catchUpReason = nil
    state.catchUpStartedAt = nil
    state.catchUpLeaderId = nil
    state.catchUpCommandSerial = nil
    state.catchUpRetryAt = nil
end

local function normalized(x, y)
    x, y = tonumber(x), tonumber(y)
    if not x or not y then return nil, nil end
    local length = math.sqrt(x * x + y * y)
    if length < 0.001 then return nil, nil end
    return x / length, y / length
end

local function lineDistance(x, y, first, last)
    local dx, dy = last.x - first.x, last.y - first.y
    local lengthSq = dx * dx + dy * dy
    local t = lengthSq > 0 and math.max(0, math.min(1,
        ((x - first.x) * dx + (y - first.y) * dy) / lengthSq)) or 0
    return math.sqrt((x - first.x - dx * t)^2
        + (y - first.y - dy * t)^2)
end

local function leaderStateFor(leader)
    local state = leaderStates[leader]
    if state == nil then
        state = { trail = {}, revision = 0 }
        leaderStates[leader] = state
    end
    return state
end

local function commandState(other)
    if SC.Commands and type(SC.Commands.peek) == "function" then
        local ok, value = pcall(SC.Commands.peek, other)
        if ok and type(value) == "table" then return value end
    end
    return nil
end

local function cqbMetrics(entry)
    local utility = U()
    local commands = type(entry.commands) == "table" and entry.commands or {}
    local profile = type(commands.personalityProfile) == "table"
        and commands.personalityProfile or {}
    local background = type(commands.background) == "table" and commands.background
        or type(profile.background) == "table" and profile.background or {}
    local primary = select(1, utility.call(entry.actor, "getPrimaryHandItem"))
    local primaryRanged = primary ~= nil
        and select(1, utility.call(primary, "isRanged")) == true
    local armed = primary ~= nil and (utility.instanceOf(primary, "HandWeapon")
        or utility.instanceOf(primary, "zombie.inventory.types.HandWeapon")
        or utility.hasMethod(primary, "getMaxDamage"))
    local ranged = primaryRanged or commands.combatDoctrine == "ranged_support"
        or commands.weaponPriority == "firearm"
    local courage = tonumber(profile.courage) or 50
    local caution = tonumber(profile.caution) or 50
    local practicality = tonumber(profile.practicality) or 50
    local aptitude = string.lower(tostring(background.aptitude or profile.aptitude or ""))
    entry.rangedCapable = ranged == true
    entry.pointScore = courage * 0.65 + practicality * 0.15
        + (ranged and -45 or 35) + (armed and 12 or 0)
        + (commands.combatDoctrine == "close_defense" and 10 or 0)
        + (commands.combatDoctrine == "weapons_free" and 6 or 0)
    entry.rearScore = caution * 0.7 + practicality * 0.15
        + (aptitude == "keen_hearing" and 28 or 0)
        + (ranged and 5 or 0)
    return entry
end

local function betterRoleCandidate(candidate, best, field)
    if best == nil then return true end
    local candidateScore = tonumber(candidate[field]) or 0
    local bestScore = tonumber(best[field]) or 0
    if candidateScore ~= bestScore then return candidateScore > bestScore end
    return tostring(candidate.id) < tostring(best.id)
end

local function assignCqbRoles(followers)
    for _, entry in ipairs(followers) do
        cqbMetrics(entry)
        entry.cqbRole = nil
        entry.roleIndex = nil
    end
    if #followers == 0 then return followers end

    local point
    for _, entry in ipairs(followers) do
        if betterRoleCandidate(entry, point, "pointScore") then point = entry end
    end
    point.cqbRole = "point"

    if #followers >= 2 then
        -- With at least three followers, preserve a firearm specialist for the
        -- protected middle whenever a non-ranged rear candidate exists.
        local rear, hasNonRanged = nil, false
        if #followers >= 3 then
            for _, entry in ipairs(followers) do
                if entry ~= point and not entry.rangedCapable then hasNonRanged = true break end
            end
        end
        for _, entry in ipairs(followers) do
            if entry ~= point and (not hasNonRanged or not entry.rangedCapable)
                and betterRoleCandidate(entry, rear, "rearScore") then rear = entry end
        end
        if rear == nil then
            for _, entry in ipairs(followers) do
                if entry ~= point and betterRoleCandidate(entry, rear, "rearScore") then rear = entry end
            end
        end
        if rear then rear.cqbRole = "rear_guard" end
    end

    for _, entry in ipairs(followers) do
        if entry.cqbRole == nil then
            entry.cqbRole = entry.rangedCapable and "ranged_support" or "assault"
        end
    end
    table.sort(followers, function(first, second)
        local firstRank = cqbRoleOrder[first.cqbRole] or 9
        local secondRank = cqbRoleOrder[second.cqbRole] or 9
        if firstRank ~= secondRank then return firstRank < secondRank end
        return tostring(first.id) < tostring(second.id)
    end)
    local counts = {}
    for index, entry in ipairs(followers) do
        counts[entry.cqbRole] = (counts[entry.cqbRole] or 0) + 1
        entry.roleIndex = counts[entry.cqbRole]
        entry.columnIndex = index
        entry.fireteamSize = #followers
    end
    return followers
end

local function stableCqbRoles(leaderState, key, followers, current)
    -- Compute the desired doctrine layout, then commit it only after membership
    -- and equipment/doctrine-derived roles have stayed unchanged. The live
    -- layout keeps vacancies briefly so one disconnect/death pulse cannot make
    -- everyone swap sides at once.
    assignCqbRoles(followers)
    leaderState.roleAssignments = leaderState.roleAssignments or {}
    local stable = leaderState.roleAssignments[key]
    local ids = {}
    for _, entry in ipairs(followers) do ids[#ids + 1] = tostring(entry.id) end
    table.sort(ids)
    local signature = table.concat(ids, "|")
    local desired = {}
    for _, entry in ipairs(followers) do
        desired[#desired + 1] = tostring(entry.id) .. ":"
            .. tostring(entry.cqbRole) .. ":" .. tostring(entry.columnIndex)
    end
    table.sort(desired)
    local desiredSignature = table.concat(desired, "|")
    if not stable then
        stable = { assignments = {}, signature = signature,
            desiredSignature = desiredSignature }
        leaderState.roleAssignments[key] = stable
    elseif stable.signature == signature and stable.desiredSignature == desiredSignature then
        stable.pendingSignature, stable.pendingDesiredSignature, stable.pendingSince = nil, nil, nil
    elseif stable.pendingSignature ~= signature
        or stable.pendingDesiredSignature ~= desiredSignature then
        stable.pendingSignature, stable.pendingDesiredSignature, stable.pendingSince =
            signature, desiredSignature, current
    end

    local roleStableMs = U().config("formationRoleStableMs")
    local vacancyGraceMs = U().config("formationVacancyGraceMs")
    local mayReflow = stable.pendingSignature == signature
        and stable.pendingDesiredSignature == desiredSignature
        and current - (stable.pendingSince or current) >= roleStableMs
    local present, reservedSlots, reservedRoles = {}, {}, {}
    for _, entry in ipairs(followers) do present[entry.actor] = true end
    for actor, assignment in pairs(stable.assignments) do
        if present[actor] then
            assignment.lastSeen = current
        elseif current - (assignment.lastSeen or current) > vacancyGraceMs then
            stable.assignments[actor] = nil
        end
    end

    local hasAssignments = false
    for _ in pairs(stable.assignments) do hasAssignments = true break end
    if mayReflow or not hasAssignments then
        stable.assignments = {}
        for _, entry in ipairs(followers) do
            stable.assignments[entry.actor] = {
                role = entry.cqbRole, slot = entry.columnIndex, lastSeen = current,
            }
        end
        stable.signature = signature
        stable.desiredSignature = desiredSignature
        stable.pendingSignature, stable.pendingDesiredSignature, stable.pendingSince = nil, nil, nil
    else
        for _, assignment in pairs(stable.assignments) do
            reservedSlots[assignment.slot] = true
            reservedRoles[assignment.role] = true
        end
        for _, entry in ipairs(followers) do
            local assignment = stable.assignments[entry.actor]
            if not assignment then
                local slot = 1
                while reservedSlots[slot] do slot = slot + 1 end
                local role = entry.cqbRole
                if (role == "point" or role == "rear_guard") and reservedRoles[role] then
                    role = entry.rangedCapable and "ranged_support" or "assault"
                end
                assignment = { role = role, slot = slot, lastSeen = current }
                stable.assignments[entry.actor] = assignment
                reservedSlots[slot], reservedRoles[role] = true, true
            end
            entry.cqbRole, entry.columnIndex = assignment.role, assignment.slot
        end
    end

    table.sort(followers, function(left, right)
        local leftSlot = stable.assignments[left.actor]
        local rightSlot = stable.assignments[right.actor]
        leftSlot = leftSlot and leftSlot.slot or math.huge
        rightSlot = rightSlot and rightSlot.slot or math.huge
        if leftSlot ~= rightSlot then return leftSlot < rightSlot end
        return tostring(left.id) < tostring(right.id)
    end)
    local counts = {}
    for _, entry in ipairs(followers) do
        local assignment = stable.assignments[entry.actor]
        entry.cqbRole = assignment and assignment.role or entry.cqbRole
        entry.columnIndex = assignment and assignment.slot or entry.columnIndex
        counts[entry.cqbRole] = (counts[entry.cqbRole] or 0) + 1
        entry.roleIndex = counts[entry.cqbRole]
        entry.fireteamSize = #followers
    end
    return followers
end

local function cqbOpenOffset(entry, slot)
    if type(entry) ~= "table" then
        return formationOffsets[((slot - 1) % #formationOffsets) + 1]
    end
    if entry.cqbRole == "point" then return { -1, 1 } end
    if entry.cqbRole == "rear_guard" then return { 0, 3 } end
    if entry.cqbRole == "ranged_support" then
        local side = (entry.roleIndex or 1) % 2 == 1 and 1 or -1
        local rank = math.floor(((entry.roleIndex or 1) - 1) / 2)
        return { side * (1 + rank), 2 + rank }
    end
    if entry.cqbRole == "assault" then
        if (entry.roleIndex or 1) == 1 then return { 1, 1 } end
        local side = (entry.roleIndex or 1) % 2 == 0 and -1 or 1
        return { side * 2, 1 + math.floor((entry.roleIndex or 1) / 2) }
    end
    return formationOffsets[((slot - 1) % #formationOffsets) + 1]
end

-- One shared open-ground shape for player-led and expedition-led teams. The
-- combat roles keep stable side assignments; portals still use the trail.
local function travellingOffset(entry, slot, count, threatNearby)
    if count < 2 then return cqbOpenOffset(entry, slot) end
    local flank = threatNearby and 2.7 or 2.3
    if entry and entry.cqbRole == "point" then return { -flank, 0.8 } end
    if entry and entry.cqbRole == "assault" then return { flank, 0.8 } end
    if entry and entry.cqbRole == "rear_guard" then
        return count == 2 and { flank, 0.8 } or { 0, 3 }
    end
    if entry and entry.cqbRole == "ranged_support" then
        local side = (entry.roleIndex or 1) % 2 == 1 and 1 or -1
        return { side * 2, 2 }
    end
    return formationOffsets[((slot - 1) % #formationOffsets) + 1]
end

local function rosterGroupKey(group)
    return group == nil and "__ungrouped" or "group:" .. tostring(group)
end

local function followerRoster(leader, current, group)
    local utility = U()
    local leaderState = leaderStateFor(leader)
    local expedition = SC.Expedition
        and type(SC.Expedition.current) == "function"
        and SC.Expedition.current() or nil
    local activeMission = expedition and expedition.leader
        and expedition.leader.actor == leader
    local requestedKey = activeMission and "__expedition"
        or rosterGroupKey(group)
    if current >= (leaderState.fireteamsExpires or 0) then
        local fireteams = {}
        -- Partition the whole recruited roster once per leader pulse. Selecting
        -- Alpha, Bravo and an ungrouped follower in the same frame must not turn
        -- into three registry scans.
        local function add(other, commands)
            local key = activeMission and "__expedition"
                or rosterGroupKey(commands.group)
            local bucket = fireteams[key]
            if not bucket then
                bucket = {}
                fireteams[key] = bucket
            end
            bucket[#bucket + 1] = {
                actor = other, id = utility.idOf(other), commands = commands,
            }
        end
        if activeMission then
            -- The expedition Follow order is temporary. Build the fireteam
            -- from its live roster, including members whose saved order is
            -- Wander, without rewriting their player-team preferences.
            for _, record in ipairs(expedition.roster or {}) do
                local other = record.actor
                if other and other ~= leader and not utility.isDead(other) then
                    local commands = commandState(other)
                    if commands then add(other, commands) end
                end
            end
        else
            for _, other in ipairs(utility.registryLiving(false)) do
                local commands = commandState(other)
                if commands and commands.recruited
                    and (commands.order == "follow"
                        or commands.order == "regroup") then
                    add(other, commands)
                end
            end
        end
        for key, followers in pairs(fireteams) do
            table.sort(followers, function(a, b) return tostring(a.id) < tostring(b.id) end)
            stableCqbRoles(leaderState, key, followers, current)
            local slots = setmetatable({}, { __mode = "k" })
            for index, value in ipairs(followers) do
                -- The dense array index is the lookup key; columnIndex may retain
                -- a one-second vacancy by design.
                slots[value.actor] = index
            end
            fireteams[key] = { roster = followers, slots = slots }
        end
        leaderState.fireteams = fireteams
        leaderState.fireteamsExpires = current + 250
    end
    local cached = leaderState.fireteams and leaderState.fireteams[requestedKey] or nil
    if cached then return cached.roster, cached.slots end
    return emptyFireteam, emptyFireteamSlots
end

local function followerSlot(actor, leader, current)
    local commands = commandState(actor)
    local followers, slots = followerRoster(leader, current,
        commands and commands.group or nil)
    if slots[actor] then
        local entry = followers[slots[actor]]
        return entry.columnIndex or slots[actor], followers, entry, slots[actor]
    end
    return (U().stableHash(U().idOf(actor)) % #formationOffsets) + 1, followers, nil
end

local function travellingColumnIndex(actor, roster, leaderState, px, py,
        forwardX, forwardY, current, group)
    local key = rosterGroupKey(group)
    leaderState.lineOrders = leaderState.lineOrders or {}
    local order = leaderState.lineOrders[key]
    if order == nil or current >= (order.expires or 0)
        or order.count ~= #roster or order.ranks[actor] == nil then
        local followers = {}
        for _, entry in ipairs(roster) do
            local ax, ay = U().position(entry.actor)
            followers[#followers + 1] = {
                actor = entry.actor,
                id = tostring(entry.id),
                lag = ax and ((px - ax) * forwardX + (py - ay) * forwardY)
                    or math.huge,
            }
        end
        table.sort(followers, function(a, b)
            local aBand, bBand = math.floor(a.lag * 2), math.floor(b.lag * 2)
            if aBand ~= bBand then return aBand < bBand end
            return a.id < b.id
        end)
        order = { ranks = setmetatable({}, { __mode = "k" }),
            count = #roster, expires = current + 500 }
        for index, entry in ipairs(followers) do
            order.ranks[entry.actor] = index
        end
        leaderState.lineOrders[key] = order
    end
    return order.ranks[actor]
end

local function cohortKey(actor, leader)
    if SC.Factions and type(SC.Factions.affiliation) == "function" then
        local ok, affiliation = pcall(SC.Factions.affiliation, actor)
        if ok and type(affiliation) == "table" and affiliation.factionId then
            return "faction:" .. tostring(affiliation.factionId)
        end
    end
    return "party:" .. tostring(U().idOf(leader))
end

local function hardPortalEdge(edge)
    if type(edge) ~= "table" then return false end
    return edge.kind == "door" or edge.kind == "window"
        or edge.kind == "window_frame" or edge.kind == "fence"
        or edge.kind == "stairs" or edge.kind == "slope" or edge.kind == "ladder"
end

local LADDER_MEMORY_MS = 105000

local function ladderCrossing(leader, state, square, current)
    local traffic, topology = SC.NavTraffic, SC.Topology
    if not (traffic and traffic.ladderDirection and topology and topology.ladderLink) then return false end
    local direction = traffic.ladderDirection(leader)
    if direction then
        if not state.ladderWitness then
            local down = direction == "down"
            local from = state.leaderSquare or square
            local link = topology.ladderLink(from, leader)
            if not link and not U().sameSquare(from, square) then
                from = square
                link = topology.ladderLink(from, leader)
            end
            local entry = link and (down and link.top or link.bottom)
            local exit = link and (down and link.bottom or link.top)
            local edge
            if entry and U().sameSquare(from, entry) then
                edge = { kind = "ladder", key = link.key, fromSquare = entry,
                    toSquare = exit, ladder = link, down = down }
            end
            -- Even an unconfirmed stock ladder animation must stay out of the
            -- breadcrumb stair classifier. Only a proven landing adds an edge.
            state.ladderWitness = { edge = edge }
        end
        local edge = state.ladderWitness.edge
        if edge then traffic.observeLadder(edge.ladder, leader, edge.fromSquare, edge.toSquare, current) end
        return true
    end
    local witness = state.ladderWitness
    if not witness then return false end
    local _, _, z = U().position(leader)
    local _, _, floor = U().position(square)
    if z == nil or floor == nil or math.abs(z - floor) > 0.1
        or U().call(square, "TreatAsSolidFloor") ~= true then return true end
    state.ladderWitness = nil
    local edge = witness.edge
    if not edge or not U().sameSquare(square, edge.toSquare) then return false, nil, true end
    local currentLink = topology.ladderLink(square, leader)
    if not currentLink or currentLink.key ~= edge.key
        or currentLink.upObject ~= edge.ladder.upObject or currentLink.downObject ~= edge.ladder.downObject
        then return false, nil, true end
    edge.ladder = currentLink
    return false, edge
end

local function sampleLeader(leader, current, roster, cohort)
    local utility = U()
    local state = leaderStateFor(leader)
    local x, y = utility.position(leader)
    local square = utility.squareOf(leader)
    if not x or not square then return state end
    local _, _, z = utility.position(square)
    local vehicle = select(1, utility.call(leader, "getVehicle"))
    local climbing, ladderEdge, abandonedLadder = ladderCrossing(leader, state, square, current)
    if climbing then return state end

    if state.leaderX ~= nil then
        local elapsed = current - (state.leaderSampleAt or current)
        local deltaX, deltaY = x - state.leaderX, y - state.leaderY
        local jumpSq = deltaX * deltaX + deltaY * deltaY
        local discontinuity = abandonedLadder or not ladderEdge and (jumpSq > 36 or vehicle ~= state.vehicle)
        if discontinuity then
            state.trail = {}
            state.lineOrders = nil
            state.revision = (state.revision or 0) + 1
            state.totalDistance = 0
            state.latestPortal = nil
            state.latestPortalAt = nil
            state.latestLadder = nil
            state.latestLadderAt = nil
            state.portalPassageActive = false
            state.portalReflowUntil = nil
            state.velocityX, state.velocityY = 0, 0
        end
        local velocityX, velocityY
        if not discontinuity then velocityX, velocityY = normalized(deltaX, deltaY) end
        if velocityX ~= nil then
            state.headingX, state.headingY = velocityX, velocityY
            state.headingAt = current
            state.lastMovedAt = current
            if elapsed > 0 and elapsed <= 1000 then
                local sampleX, sampleY = deltaX / elapsed, deltaY / elapsed
                -- Smooth one noisy world-position sample without lagging far behind
                -- a genuine turn. Values are tiles/ms and are capped below when used.
                state.velocityX = state.velocityX == nil and sampleX
                    or state.velocityX * 0.35 + sampleX * 0.65
                state.velocityY = state.velocityY == nil and sampleY
                    or state.velocityY * 0.35 + sampleY * 0.65
            end
        elseif elapsed > 0 then
            state.velocityX = (state.velocityX or 0) * 0.35
            state.velocityY = (state.velocityY or 0) * 0.35
        end
    end
    local last = state.trail[#state.trail]
    if ladderEdge and (not last or not utility.sameSquare(last.square, ladderEdge.fromSquare)) then
        local entryX, entryY, entryZ = utility.position(ladderEdge.fromSquare)
        entryX, entryY = entryX + 0.5, entryY + 0.5
        local distance = last and math.sqrt((entryX - last.x)^2 + (entryY - last.y)^2) or 0
        state.totalDistance = (state.totalDistance or 0) + distance
        last = { x = entryX, y = entryY, z = entryZ, square = ladderEdge.fromSquare,
            at = current, distance = state.totalDistance }
        state.trail[#state.trail + 1] = last
    end
    local shouldSample = ladderEdge ~= nil or not last
    if last and not ladderEdge then
        local dx, dy = x - last.x, y - last.y
        shouldSample = current - (last.at or 0) >= 100
            and (dx * dx + dy * dy >= 0.35 * 0.35
                or math.floor(z or 0) ~= math.floor(last.z or 0))
    end
    if shouldSample and last and not ladderEdge then
        -- Erase a completed open-ground loop when the leader returns to a
        -- retained square. A follower can then take the safe chord instead of
        -- marching around the player's ten-metre circle. Never erase across a
        -- portal: the exact approach to a door/window/fence remains required.
        local currentKey = utility.squareKey(square)
        local prospectiveEdge = SC.Navigation
            and type(SC.Navigation.edgeAffordance) == "function"
            and SC.Navigation.edgeAffordance(last.square, square) or nil
        local loopLookback = math.max(12,
            math.floor(utility.config("navigationBreadcrumbLimit")))
        local first = math.max(1, #state.trail - loopLookback)
        for index = #state.trail - 1, first, -1 do
            local candidate = state.trail[index]
            if candidate and utility.squareKey(candidate.square) == currentKey then
                local crossesPortal = hardPortalEdge(prospectiveEdge)
                for scan = index + 1, #state.trail do
                    if hardPortalEdge(state.trail[scan] and state.trail[scan].edge) then
                        crossesPortal = true
                        break
                    end
                end
                if not crossesPortal then
                    for remove = #state.trail, index + 1, -1 do
                        table.remove(state.trail, remove)
                    end
                    candidate.x, candidate.y, candidate.z = x, y, z
                    candidate.square, candidate.at = square, current
                    state.totalDistance = tonumber(candidate.distance) or 0
                    state.revision = (state.revision or 0) + 1
                    shouldSample = false
                end
                break
            end
        end
    end
    if shouldSample then
        local distance = 0
        local edge = ladderEdge
        if last then
            local dx, dy = x - last.x, y - last.y
            distance = math.sqrt(dx * dx + dy * dy)
            if not edge and SC.Navigation and type(SC.Navigation.edgeAffordance) == "function" then
                edge = SC.Navigation.edgeAffordance(last.square, square)
            end
        end
        state.totalDistance = (state.totalDistance or 0) + distance
        local point = {
            x = x, y = y, z = z, square = square, at = current,
            distance = state.totalDistance, edge = edge,
        }
        state.trail[#state.trail + 1] = point
        local limit = math.max(12, utility.config("navigationBreadcrumbLimit"))
        while #state.trail > limit do table.remove(state.trail, 1) end
        state.revision = (state.revision or 0) + 1
        if hardPortalEdge(edge) then
            state.latestPortal = edge
            state.latestPortalAt = current
            if edge.kind == "ladder" then
                state.latestLadder, state.latestLadderAt = edge, current
            end
            if SC.Navigation and type(SC.Navigation.observeGroupPassage) == "function" then
                pcall(SC.Navigation.observeGroupPassage, leader, edge, cohort, roster, current)
            end
        end
    end
    state.leaderX, state.leaderY, state.leaderZ = x, y, z
    state.leaderSquare, state.leaderSampleAt, state.vehicle = square, current, vehicle

    -- Turning to aim while standing still must not make the whole formation
    -- orbit the player. Native facing is only adopted before a travel heading
    -- exists or after a long stationary interval.
    if state.headingX == nil or current - (state.headingAt or 0) > 2500 then
        local forwardX, forwardXOk = utility.call(leader, "getForwardDirectionX")
        local forwardY, forwardYOk = utility.call(leader, "getForwardDirectionY")
        if forwardXOk and forwardYOk then
            local normalizedX, normalizedY = normalized(forwardX, forwardY)
            if normalizedX ~= nil then
                state.headingX, state.headingY = normalizedX, normalizedY
                state.headingAt = current
            end
        end
    end
    return state
end
Positioning._sampleLeaderForTests = sampleLeader

local function leaderHeading(actor, leader, current)
    local commands = commandState(actor)
    local roster = followerRoster(leader, current, commands and commands.group or nil)
    local state = sampleLeader(leader, current, roster, cohortKey(actor, leader))
    return state.headingX or 0, state.headingY or -1,
        state.velocityX or 0, state.velocityY or 0
end

local function reservationKey(square)
    return U().squareKey(square)
end

local function sweepReservations(current)
    if current < nextReservationSweepAt then return end
    for key, reservation in pairs(targetReservations) do
        if not reservation or reservation.expires <= current then targetReservations[key] = nil end
    end
    nextReservationSweepAt = current + 3000
end

local function canReserve(actor, square, current, formationClear)
    local key = reservationKey(square)
    if not key then return false end
    local existing = targetReservations[key]
    if existing and existing.actor ~= actor and existing.expires > current then return false end
    -- A trail or column slot is a standing destination. Reject partial
    -- furniture and boxed corners before claiming it. Reuse the answer if
    -- fallback rings or hysteresis revisit this tile during the same update.
    if formationClear then
        local clear = formationClear[square]
        if clear == nil then
            local utility = U()
            clear = utility.squareOccupyingObject(square) == nil
                and not utility.isBoxedInByFurniture(square)
            if clear and formationClear.indoor then
                clear = not SC.Topology.squareHasStairs(square)
                    and not SC.Navigation.doorThresholdSquare(square)
            end
            formationClear[square] = clear
        end
        if not clear then return false end
    end
    targetReservations[key] = {
        actor = actor,
        expires = current + (U().config("positioningReservationMs")),
    }
    local state = stateFor(actor)
    if state.reservationKey and state.reservationKey ~= key then
        local previous = targetReservations[state.reservationKey]
        if previous and previous.actor == actor then targetReservations[state.reservationKey] = nil end
    end
    state.reservationKey = key
    return true
end

local function allyClear(actor, square, snapshot, minimum, indoorLanding)
    if not square then return false end
    local minimumSq = minimum * minimum
    if type(snapshot) == "table" then
        -- Compare the landing centre, not the tile corner, with live bodies.
        if indoorLanding then
            local x, y, z = U().targetPosition(square, "square")
            if not x then return false end
            square = { x = x, y = y, z = z }
        end
        for _, ally in ipairs(snapshot.allies or {}) do
            if ally.actor and ally.actor ~= actor and U().sameFloor(ally.actor, square)
                and U().distanceSq(ally.actor, square) < minimumSq then return false end
        end
        local player = snapshot.player
        if type(player) == "table" and player.actor and player.actor ~= actor
            and U().sameFloor(player.actor, square)
            and U().distanceSq(player.actor, square) < minimumSq then return false end
    end
    return true
end

local candidateDeltas = {
    { 0, 0 }, { -1, 0 }, { 1, 0 }, { 0, 1 }, { 0, -1 },
    { -1, 1 }, { 1, 1 }, { -1, -1 }, { 1, -1 },
    -- Three followers cannot always fit in the immediate 3x3 ring when
    -- personal-space checks keep them apart. Search the next ring before
    -- reporting no formation target and leaving the rear member behind.
    { -2, 0 }, { 2, 0 }, { 0, -2 }, { 0, 2 },
    { -2, -1 }, { -2, 1 }, { 2, -1 }, { 2, 1 },
    { -1, -2 }, { 1, -2 }, { -1, 2 }, { 1, 2 },
    { -2, -2 }, { 2, -2 }, { -2, 2 }, { 2, 2 },
}

local function availableTarget(actor, x, y, z, snapshot, minimum, predicate, freeCenter, formationClear)
    local utility = U()
    local current = utility.nowMs()
    sweepReservations(current)
    local hash
    local outerCount = #candidateDeltas - 9
    for index = 1, #candidateDeltas do
        local square
        if index == 1 and freeCenter ~= nil then
            -- The column check supplies the free square or false for a blocked center.
            square = freeCenter
        else
            local candidateIndex = index
            if index > 1 then
                -- Try the center before computing the original rotated ring order.
                hash = hash or utility.stableHash(utility.idOf(actor))
                if index <= 9 then
                    candidateIndex = 2 + ((hash % 8 + (index - 2)) % 8)
                else
                    candidateIndex = 10 + ((hash + (index - 10)) % outerCount)
                end
            end
            local delta = candidateDeltas[candidateIndex]
            local candidate = utility.gridSquare(x + delta[1], y + delta[2], z)
            if candidate and utility.isSquareFree(candidate) then square = candidate end
        end
        if square and allyClear(actor, square, snapshot, minimum, formationClear and formationClear.indoor)
            and (type(predicate) ~= "function" or predicate(square))
            and canReserve(actor, square, current, formationClear) then return square end
    end
    return nil
end

local function trailTarget(actor, leaderState, lagDistance, snapshot, minimum, current, formationClear, landing)
    local utility = U()
    local trail = leaderState.trail or {}
    local latest = trail[#trail]
    if not latest then return nil, nil end
    local selectedIndex = 1
    for index = #trail, 1, -1 do
        selectedIndex = index
        if (latest.distance or 0) - (trail[index].distance or 0) >= lagDistance then break end
    end
    -- Prefer the chosen breadcrumb itself. If another follower owns it, walk
    -- backwards along the exact leader trail instead of cutting a corner.
    sweepReservations(current)
    for index = selectedIndex, math.max(1, selectedIndex - 4), -1 do
        local point = trail[index]
        local square = point and point.square or nil
        if square and utility.isSquareFree(square)
            and allyClear(actor, square, snapshot, minimum, formationClear and formationClear.indoor)
            and (not landing or landing(square))
            and canReserve(actor, square, current, formationClear) then
            return square, point.edge, index
        end
    end
    local point = trail[selectedIndex]
    if not point or landing then return nil, nil end
    return availableTarget(actor, point.x, point.y, point.z, snapshot,
        minimum, nil, nil, formationClear), point.edge, nil
end

local function followTrackTo(leaderState, selectedIndex)
    local trail = type(leaderState) == "table" and leaderState.trail or nil
    if type(trail) ~= "table" or tonumber(selectedIndex) == nil then return nil end
    selectedIndex = math.max(1, math.min(#trail, math.floor(selectedIndex)))
    local limit = math.max(2,
        math.floor(U().config("formationTrackMaxSquares")))
    local first = math.max(1, selectedIndex - limit + 1)
    local result, previousKey = {}, nil
    for index = first, selectedIndex do
        local square = trail[index] and trail[index].square or nil
        local key = square and U().squareKey(square) or nil
        if square ~= nil and key ~= nil and key ~= previousKey then
            result[#result + 1] = square
            previousKey = key
        end
    end
    return #result > 0 and result or nil
end

-- Follow indoors leaves room to work. A short move by the leader need not
-- send the rest of the crew after a shifting point beside a cupboard.
local function indoorTarget(actor, leader, leaderRoom, leaderState, snapshot, minimum, desired,
        slot, current, column, clear)
    local utility = U()
    local here = utility.squareOf(actor)
    local room = utility.call(here, "getRoom")
    local crossing = column or room ~= leaderRoom
    -- At short follow distances the leader can stand between four centres.
    -- Leave at least half a tile diagonal beyond personal space for rounding.
    local limit = math.max(desired + 0.5, minimum + 0.75)
    clear.indoor = true
    local function spaced(square, waiting)
        local gap
        if square == here then
            gap = utility.distance(actor, leader)
        else
            local _, distance = utility.arrived(leader, square, { targetKind = "square" })
            gap = distance
        end
        return gap >= minimum and (waiting or gap <= limit)
            and not utility.movingBlocker(square, actor)
    end
    local function hold(waiting)
        return here and utility.isSquareFree(here) and spaced(here, waiting)
            and allyClear(actor, actor, snapshot, minimum)
            and canReserve(actor, here, current, clear)
    end
    if not crossing and hold(false) then return here, "indoor_hold" end
    local function landing(square)
        return utility.call(square, "getRoom") == leaderRoom and spaced(square, false)
    end
    -- Keep the doorway queue and the exact approach track. A doorway may
    -- be crossed on that track, but it is not a place to park the column.
    if crossing then
        local lag = desired == 1 and (0.65 + math.max(0, slot - 1) * 0.8)
            or (1.5 + math.max(0, slot - 1) * 1.1)
        local square, edge, index = trailTarget(actor, leaderState, lag, snapshot,
            minimum, current, clear, landing)
        if square then return square, "trail", edge, followTrackTo(leaderState, index) end
    end
    local x, y, z = utility.position(leader)
    local target = availableTarget(actor, x, y, z, snapshot, minimum, landing, nil, clear)
    if target then
        return target, crossing and "trail" or "indoor_space"
    end
    -- The room is full. Wait on this side, or move one clear cardinal step
    -- out of traffic. Never take a spare tile through a wall or another door.
    if hold(true) then return here, "indoor_hold" end
    local ax, ay, az = utility.position(here)
    if ax then
        for index = 2, 5 do
            local offset = candidateDeltas[index]
            local side = utility.gridSquare(ax + offset[1], ay + offset[2], az)
            if side and utility.call(side, "getRoom") == room and utility.isSquareFree(side)
                and spaced(side, true) and allyClear(actor, side, snapshot, minimum, true)
                and utility.call(here, "isBlockedTo", side) == false
                and utility.call(side, "isBlockedTo", here) == false
                and canReserve(actor, side, current, clear) then
                return side, "indoor_space"
            end
        end
    end
    return nil, "indoor_wait"
end

local function ladderFormation(actor, leader, commands, state, roster, slot, cohort, now)
    local utility = U()
    local edge = state.latestLadder
    local target, mode, portal
    if state.ladderWitness then
        edge = state.ladderWitness.edge
        local endpoint = edge and (utility.sameFloor(actor, edge.fromSquare) and edge.fromSquare
            or utility.sameFloor(actor, edge.toSquare) and edge.toSquare)
        target = endpoint and SC.NavTraffic.ladderWaitingSquare(edge.ladder, actor, endpoint, now, slot)
            or utility.squareOf(actor)
        mode = "ladder_wait"
    elseif edge and now - state.latestLadderAt <= LADDER_MEMORY_MS
        and utility.sameFloor(actor, edge.fromSquare)
        and utility.sameFloor(leader, edge.toSquare)
        and utility.distance(actor, edge.fromSquare) <= 24 then
        target, mode, portal = edge.toSquare, "ladder_crossing", edge
    end
    if not target then return nil end
    return target, {
        mode = mode, shape = "column", portal = portal,
        portalKey = portal and portal.key or nil, trailRevision = state.revision,
        columnIndex = slot, participants = roster, cohortKey = cohort,
        desiredDistance = tonumber(commands.followDistance) or 3,
    }
end

function Positioning.formationTarget(actor, leader, commands, snapshot, trace)
    if trace then trace:mark("follow.formation.leader_position") end
    local utility = U()
    local px, py, pz = utility.position(leader)
    if not px then return nil end
    local current = utility.nowMs()
    if trace then trace:mark("follow.formation.roster") end
    local slot, roster, fireteamMember, denseSlot = followerSlot(actor, leader, current)
    local cohort = cohortKey(actor, leader)
    if trace then trace:mark("follow.formation.leader_sample") end
    local leaderState = sampleLeader(leader, current, roster, cohort)
    if trace then trace:mark("follow.formation.ladder_target") end
    local ladderTarget, ladderFormationState = ladderFormation(
        actor, leader, commands, leaderState, roster, slot, cohort, current)
    if ladderTarget then return ladderTarget, ladderFormationState end
    if trace then trace:mark("follow.formation.travel_context") end
    local forwardX, forwardY = leaderState.headingX or 0, leaderState.headingY or -1
    local velocityX, velocityY = leaderState.velocityX or 0, leaderState.velocityY or 0
    local rightX, rightY = -forwardY, forwardX
    local moving, movingOk = utility.call(leader, "isMoving")
    -- A promoted local companion can report isMoving=false during a native
    -- route even while its sampled world position advances. Use that measured
    -- travel for expedition leaders; player-led groups retain native movement
    -- semantics and their existing target hysteresis.
    local expedition = SC.Expedition
        and type(SC.Expedition.current) == "function"
        and SC.Expedition.current() or nil
    local missionLeader = expedition and expedition.leader
        and expedition.leader.actor == leader
    local leaderSquare = (missionLeader or commands.order == "follow") and utility.squareOf(leader) or nil
    local leaderRoom = leaderSquare and leaderSquare.getRoom
        and leaderSquare:getRoom() or nil
    local keepLeaderRoom = missionLeader and commands.expeditionMoving == true
        and leaderSquare ~= nil
    local function sameLeaderRoom(square)
        return not keepLeaderRoom or square ~= nil
            and square.getRoom and square:getRoom() == leaderRoom
    end
    local travelling = #roster >= 2 and ((movingOk and moving == true)
        or missionLeader and current
            - (leaderState.lastMovedAt or -math.huge) <= 650)
    local threatNearby = false
    if (travelling or leaderRoom) and type(snapshot) == "table" then
        for _, threat in ipairs(snapshot.threats or {}) do
            if threat.visible == true and threat.obstructed ~= true
                and type(threat.x) == "number"
                and type(threat.y) == "number"
                and (threat.x - px)^2 + (threat.y - py)^2 <= 12 * 12 then
                threatNearby = true
                break
            end
        end
    end
    local desiredDistance = tonumber(commands.followDistance) or 3
    local fanOut = missionLeader or commands.followFanOut == true
        or SC.Commands and type(SC.Commands.teamFollowFanOut) == "function"
            and SC.Commands.teamFollowFanOut(leader) == true
    local lineTravel = not fanOut and commands.order ~= "regroup"
        and movingOk and moving == true
    if trace and lineTravel then trace:mark("follow.formation.column_order") end
    local lineIndex = lineTravel and travellingColumnIndex(actor, roster,
        leaderState, px, py, forwardX, forwardY, current, commands.group)
        or denseSlot or slot
    if trace then trace:mark("follow.formation.projection") end
    local localOffset = lineTravel
        and { 0, math.max(1.6, desiredDistance - 1.25)
                + math.max(0, lineIndex - 1) * 1.25 }
        or travelling
            and travellingOffset(fireteamMember, slot, #roster, threatNearby)
            or cqbOpenOffset(fireteamMember, slot)
    local scale = lineTravel and 1
        or commands.order == "regroup" and 0.75
        or travelling and math.max(0.9, math.min(1.3,
            desiredDistance / 3))
        or desiredDistance == 1 and 0.5
        or math.max(0.75, desiredDistance / 3)
    local predictionX, predictionY = 0, 0
    if movingOk and moving == true then
        local leadMs = math.max(0, utility.config("formationPredictionMs"))
        predictionX, predictionY = velocityX * leadMs, velocityY * leadMs
        local predictionLength = math.sqrt(predictionX * predictionX + predictionY * predictionY)
        local maximumLead = math.max(0,
            utility.config("formationPredictionMaxDistance"))
        if predictionLength > maximumLead and predictionLength > 0.001 then
            local scaleDown = maximumLead / predictionLength
            predictionX, predictionY = predictionX * scaleDown, predictionY * scaleDown
        end
        if lineTravel then
            -- A close column slot must not predict through the player's body.
            local forwardLead = predictionX * forwardX + predictionY * forwardY
            local allowed = math.max(0, localOffset[2]
                - (utility.config("formationSeparation")))
            if forwardLead > allowed and forwardLead > 0 then
                local factor = allowed / forwardLead
                predictionX, predictionY = predictionX * factor, predictionY * factor
            end
        end
    end
    local road = type(commands.expeditionRoad) == "table"
        and commands.expeditionRoad or nil
    local targetX, targetY
    if road and road.first and road.last and travelling then
        forwardX, forwardY = road.forwardX, road.forwardY
        rightX, rightY = -forwardY, forwardX
        local along = (px - road.first.x) * forwardX
            + (py - road.first.y) * forwardY
        local centerX = road.first.x + forwardX * along
        local centerY = road.first.y + forwardY * along
        local lateral = math.max(-road.width * 0.5 + 1,
            math.min(road.width * 0.5 - 1,
                localOffset[1] * scale))
        targetX = centerX + rightX * lateral
            - forwardX * localOffset[2] * scale + predictionX
        targetY = centerY + rightY * lateral
            - forwardY * localOffset[2] * scale + predictionY
    else
        targetX = px + predictionX
            + rightX * localOffset[1] * scale - forwardX * localOffset[2] * scale
        targetY = py + predictionY
            + rightY * localOffset[1] * scale - forwardY * localOffset[2] * scale
    end
    if trace then trace:mark("follow.formation.open_eligibility") end
    local minimum = utility.config("formationSeparation")
    local state = stateFor(actor)
    local distanceToLeader = utility.distance(actor, leader)
    local descent = missionLeader and expedition.scout
        and expedition.scout.phase == "inbound"
        and (expedition.scout.descent
            or expedition.scout.followerDescent) or nil
    if descent and descent.expiresAt and current >= descent.expiresAt then
        descent = nil
    end
    local _, _, followerZ = utility.position(actor)
    local stairRejoin = type(descent) == "table"
        and pz <= descent.lowerZ + 0.05
        and followerZ ~= nil and followerZ > descent.lowerZ + 0.05
    local indoor = leaderRoom and commands.order == "follow" and not commands.tacticalTarget
        and not commands.expeditionCohesionHold and not commands.expeditionCampRally
        and not road and not stairRejoin and utility.sameFloor(actor, leader)
        and not threatNearby and type(snapshot) == "table" and not snapshot.humanThreat and not snapshot.encircled
        and (tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})) == 0
        and (tonumber(snapshot.closeThreatCount) or 0) == 0
        and SC.Navigation and SC.Navigation.doorThresholdSquare
        and SC.Topology and SC.Topology.squareHasStairs
        and not utility.movementStateBlocker(actor)
    local clearOpenFormation = not indoor and (fanOut or lineTravel)
        and utility.sameFloor(actor, leader)
        and distanceToLeader <= (utility.config("formationOpenInterceptDistance"))
    local openProofReason = clearOpenFormation and "pending" or "distance_or_floor"
    if road and road.column == true then clearOpenFormation = false end
    -- The road geometry already establishes a common, wide corridor. Two
    -- members on the same straight segment may use flank slots even when the
    -- fast direct-to-leader check sees a car or shrub between them. Navigation
    -- still owns and validates the actual path to each chosen slot.
    local ax, ay = utility.position(actor)
    local sharedRoad = road and road.first and road.last
        and ax ~= nil and ay ~= nil
        and lineDistance(ax, ay, road.first, road.last)
            <= road.width * 0.5
        and lineDistance(px, py, road.first, road.last)
            <= road.width * 0.5
    if fanOut and sharedRoad and not (road and road.column == true)
        and utility.sameFloor(actor, leader)
        and distanceToLeader <= 14 then clearOpenFormation = true end
    if clearOpenFormation and (not sharedRoad or lineTravel) and SC.Navigation
        and type(SC.Navigation._fastOpenRouteForRequest) == "function" then
        -- Prove static open ground to the flank. A teammate crossing the line
        -- must not turn the whole group into a trail; Navigation still handles
        -- the live crowd while routing to the chosen slot. Portals, fences and
        -- pushable objects remain real blockers and keep the safe trail.
        if trace then trace:mark("follow.formation.open_route_proof") end
        local interceptSquare = utility.gridSquare(targetX, targetY, pz)
        local proofOptions = { actor = actor, ignoreLivingCrowds = true }
        local ok, route, reason = pcall(SC.Navigation._fastOpenRouteForRequest,
            utility.squareOf(actor), interceptSquare, proofOptions)
        if fanOut and (not ok or route == nil) then
            -- Static geometry can make the direct flank line miss a safe
            -- detour. Use the leader line as the fallback proof, then let
            -- Navigation choose the actual route to the flank slot.
            ok, route, reason = pcall(SC.Navigation._fastOpenRouteForRequest,
                utility.squareOf(actor), utility.squareOf(leader), proofOptions)
        end
        clearOpenFormation = ok and route ~= nil
        openProofReason = clearOpenFormation and "clear" or tostring(reason or "route_unavailable")
    elseif clearOpenFormation and (not sharedRoad or lineTravel) then
        if trace then trace:mark("follow.formation.open_visibility_proof") end
        clearOpenFormation = utility.canSee(actor, leader)
            or utility.canSee(actor, utility.squareOf(leader))
        openProofReason = clearOpenFormation and "visible" or "not_visible"
    end
    if trace then trace:mark("follow.formation.portal_state") end
    local portalHoldMs = utility.config("formationPortalHoldMs")
    local passageActive = false
    if leaderState.latestPortal and SC.Navigation
        and type(SC.Navigation.groupPassageActive) == "function" then
        local ok, active = pcall(SC.Navigation.groupPassageActive,
            leaderState.latestPortal, cohort, current)
        passageActive = ok and active == true
    end
    if passageActive then
        leaderState.portalPassageActive = true
        leaderState.portalReflowUntil = nil
    elseif leaderState.portalPassageActive then
        leaderState.portalPassageActive = false
        leaderState.portalReflowUntil = current
            + (utility.config("formationReflowDelayMs"))
    end
    local portalColumnUntil = math.max(
        tonumber(leaderState.portalReflowUntil) or 0,
        (tonumber(leaderState.latestPortalAt) or -portalHoldMs) + portalHoldMs)
    local portalColumn = passageActive or current < portalColumnUntil
    if portalColumn then
        clearOpenFormation = false
        openProofReason = "portal_column"
    end
    if not clearOpenFormation and (not indoor or portalColumn) then
        if portalColumn then
            state.trailModeUntil = math.max(tonumber(state.trailModeUntil) or 0,
                portalColumnUntil)
        else
            state.trailModeUntil = current + portalHoldMs
        end
    end
    local mode = clearOpenFormation and current >= (state.trailModeUntil or 0)
        and "open" or "trail"
    local shape = mode == "open" and (lineTravel and "column"
        or travelling and (threatNearby and "combat_spread" or "wedge") or "hold")
        or "column"
    local target, portal, followTrack, interceptPosition, idealSquare
    local formationClear = {}
    if stairRejoin then
        -- A long trail lag can leave a follower holding an upper-floor slot
        -- after the leader has descended. Aim one clear tile beyond the
        -- verified exit when available so a native path finishes the last
        -- fractional stair height before ordinary formation resumes.
        mode = "stair_rejoin"
        shape = "column"
        if trace then trace:mark("follow.formation.stair_target") end
        local exit = descent.clearance or descent.exit
        target = utility.gridSquare(exit.x, exit.y, descent.lowerZ)
        if target and not utility.isSquareFree(target) then target = nil end
    elseif commands.expeditionCohesionHold == true then
        -- A held expedition cannot resume while a follower is parked at an
        -- old breadcrumb more than eight tiles from the stationary leader.
        -- Bring that follower to a free square beside the leader; Navigation
        -- still validates every intervening door, window, and hazard.
        mode = "regroup"
        shape = "regroup"
        if trace then trace:mark("follow.formation.regroup_target") end
        target = availableTarget(actor, px, py, pz, snapshot,
            minimum, sameLeaderRoom, nil, formationClear)
    elseif indoor then
        target, mode, portal, followTrack = indoorTarget(actor, leader, leaderRoom, leaderState,
            snapshot, minimum, desiredDistance, slot, current, portalColumn, formationClear)
        shape = mode == "trail" and "column" or "hold"
        if not target then return nil, { mode = mode } end
    elseif mode == "trail" then
        local trail = leaderState.trail or {}
        if #trail >= 2 and (leaderState.totalDistance or 0) >= 0.35 then
            if trace then trace:mark("follow.formation.trail_target") end
            local lag = desiredDistance == 1
                and (0.65 + math.max(0, slot - 1) * 0.8)
                or (1.5 + math.max(0, slot - 1) * 1.1)
            local selectedIndex
            target, portal, selectedIndex = trailTarget(
                actor, leaderState, lag, snapshot, minimum, current, formationClear)
            if target ~= nil and selectedIndex ~= nil then
                if trace then trace:mark("follow.formation.trail_track") end
                followTrack = followTrackTo(leaderState, selectedIndex)
            end
        else
            -- Immediately after loading, the in-memory breadcrumb trail contains
            -- only the leader's current square. It does not describe the doorway
            -- or corner between an outdoor follower and an indoor player. Route to
            -- a free square beside the leader as a bootstrap goal, but keep this
            -- distinct from open formation so Navigation never treats wall-blocked
            -- startup as an ordinary lateral formation adjustment.
            if trace then trace:mark("follow.formation.bootstrap_target") end
            mode = "bootstrap"
            target = availableTarget(actor, px, py, pz, snapshot,
                minimum, sameLeaderRoom, nil, formationClear)
        end
    end
    if not target then
        if mode == "open" then
            if trace then trace:mark("follow.formation.open_target") end
            local freeCenter
            if lineTravel then
                -- A moving teammate can briefly occupy the next column slot.
                -- Keep that slot stable and let Navigation handle the body as
                -- dynamic traffic; picking a random lateral square on every
                -- pulse sends the rear follower through repeated replans.
                idealSquare = utility.gridSquare(targetX, targetY, pz)
                if idealSquare then
                    freeCenter = utility.isSquareFree(idealSquare) and idealSquare or false
                end
                if freeCenter and utility.distance(freeCenter, leader) >= minimum
                    and canReserve(actor, freeCenter, current, formationClear) then
                    target = freeCenter
                end
            end
            local roadPredicate = road and road.first and road.last
                and function(square)
                    local sx, sy = utility.position(square)
                    return sameLeaderRoom(square)
                        and sx ~= nil and sy ~= nil
                        and lineDistance(sx, sy, road.first, road.last)
                            <= road.width * 0.5 - 0.5
                end or nil
            target = target or (roadPredicate and availableTarget(actor,
                targetX, targetY, pz, snapshot, minimum, roadPredicate, freeCenter, formationClear)
                or availableTarget(actor,
                    targetX, targetY, pz, snapshot, minimum,
                    sameLeaderRoom, freeCenter, formationClear))
        else
            if trace then trace:mark("follow.formation.bootstrap_target") end
            mode = "bootstrap"
            target = availableTarget(actor, px, py, pz, snapshot,
                minimum, sameLeaderRoom, nil, formationClear)
        end
    end
    if trace then trace:mark("follow.formation.retain_target") end
    local previous = state.targetSquare
    local retainDistance = utility.config("formationTargetHysteresisDistance")
    if mode == "open" and target and previous and reservationKey(previous) ~= reservationKey(target)
        and utility.sameFloor(previous, target)
        and utility.distance(previous, target) <= retainDistance
        and sameLeaderRoom(previous)
        and utility.isSquareFree(previous)
        and (lineTravel or allyClear(actor, previous, snapshot, minimum))
        and canReserve(actor, previous, current, formationClear) then
        -- The continuous ideal point often straddles a tile boundary as a player
        -- slows or turns. Keep the previous valid slot across one neighbouring
        -- tile; release it once the formation has genuinely moved farther away.
        target = previous
    end
    if trace then trace:mark("follow.formation.result") end
    local slotLag
    if target then
        local targetKey = reservationKey(target)
        if mode == "open" and not idealSquare then
            idealSquare = utility.gridSquare(targetX, targetY, pz)
        end
        if idealSquare and (idealSquare == target or reservationKey(idealSquare) == targetKey) then
            interceptPosition = { x = targetX, y = targetY, z = pz }
        end
        if mode == "open" then
            local ax, ay = utility.position(actor)
            local gx, gy = interceptPosition and interceptPosition.x,
                interceptPosition and interceptPosition.y
            if gx == nil then gx, gy = utility.position(target) end
            if ax ~= nil and gx ~= nil then
                slotLag = (gx - ax) * forwardX + (gy - ay) * forwardY
            end
        end
        state.slot = slot
        state.targetKey = targetKey
        state.targetSquare = target
        state.predictionX, state.predictionY = predictionX, predictionY
        state.predictionDistance = math.sqrt(predictionX * predictionX + predictionY * predictionY)
        state.slotLag = slotLag
        state.openProofReason = openProofReason
        state.formationMode = mode
        state.formationShape = shape
        state.trailRevision = leaderState.revision or 0
        state.portalKey = portal and portal.key or nil
        state.columnIndex = slot
        state.travelIndex = lineTravel and lineIndex or nil
        state.cqbRole = fireteamMember and fireteamMember.cqbRole or nil
        state.fireteamSize = fireteamMember and fireteamMember.fireteamSize or #roster
        state.cohortKey = cohort
        state.velocityX, state.velocityY = velocityX, velocityY
    end
    return target, {
        mode = mode,
        shape = shape,
        indoor = formationClear.indoor,
        trailRevision = leaderState.revision or 0,
        portalKey = portal and portal.key or nil,
        portal = portal,
        columnIndex = slot,
        cqbRole = fireteamMember and fireteamMember.cqbRole or nil,
        fireteamSize = fireteamMember and fireteamMember.fireteamSize or #roster,
        cohortKey = cohort,
        participants = roster,
        followTrack = followTrack,
        interceptPosition = interceptPosition,
        slotLag = slotLag,
        movingLeader = (movingOk and moving == true)
            or current - (leaderState.lastMovedAt or -math.huge) <= 650,
        leaderDistance = distanceToLeader,
        desiredDistance = desiredDistance,
    }
end

function Positioning.cohortKey(actor, leader)
    return cohortKey(actor, leader)
end

function Positioning.cqbRole(actor, leader)
    if not actor or not leader then return nil end
    local current = U().nowMs()
    local commands = commandState(actor)
    local followers, slots = followerRoster(leader, current,
        commands and commands.group or nil)
    local slot = slots[actor]
    local entry = slot and followers[slot] or nil
    return entry and entry.cqbRole or nil,
        entry and entry.columnIndex or slot, #followers
end

local function followCatchUpDistance(desiredDistance)
    local far = U().config("followFarDistance")
    local desired = tonumber(desiredDistance) or 3
    return desired == 1 and 5 or math.min(far, math.max(7, desired + 4))
end

function Positioning.shouldHold(actor, target, formation, trace)
    if trace then trace:mark("follow.hold.eligibility") end
    if not actor or not target then return false end
    local state = stateFor(actor)
    if type(formation) == "table" and formation.mode == "ladder_crossing" then
        state.holdingFormation = false
        return false
    end
    if type(formation) == "table" and formation.mode == "stair_rejoin" then
        local _, _, actorZ = U().position(actor)
        local _, _, targetZ = U().position(target)
        if actorZ == nil or targetZ == nil
            or math.abs(actorZ - targetZ) > 0.05 then
            state.holdingFormation = false
            return false
        end
    end
    if type(formation) == "table" and formation.indoor and not U().sameSquare(actor, target) then
        -- Proximity must not end a step off a threshold or out of a trapped tile.
        state.holdingFormation = false
        return false
    end
    -- A trail breadcrumb is an intermediate waypoint. Reaching it must not
    -- park a follower while the moving player is already pulling away.
    if type(formation) == "table" and formation.mode == "trail"
        and formation.movingLeader == true
        and (tonumber(formation.leaderDistance) or 0)
            > (tonumber(formation.desiredDistance) or 3) + 0.5 then
        state.holdingFormation = false
        return false
    end
    local moving = type(formation) == "table" and formation.mode == "open"
        and formation.movingLeader == true
    if moving then
        -- A moving slot is a pacing target, not a place to stop. The old
        -- arrival hold restarted the native route every few steps.
        state.holdingFormation = false
        return false
    end
    if trace then trace:mark("follow.hold.arrival") end
    local point = moving and formation.interceptPosition or target
    local enter = moving and 0.35 or (U().config("formationArrivalDistance"))
    local leave = moving and 0.8
        or math.max(enter + 0.25, U().config("formationReleaseDistance"))
    local withinLeave, distance = U().arrived(actor, point, {
        targetKind = moving and "world" or "square", distance = leave,
    })
    if withinLeave and not U().sameSquare(actor, target) then
        -- Proximity across a wall or a parked car is not arrival. This short
        -- proof checks at most two tile edges; a blocked slot stays with the
        -- route planner instead of cancelling its detour as a formation hold.
        if trace then trace:mark("follow.hold.route_proof") end
        local navigation = SC.Navigation
        local prove = navigation and navigation._fastOpenRouteForRequest
        local okay, route
        if type(prove) == "function" then
            okay, route = pcall(prove, U().squareOf(actor), U().loadedSquare(target), {
                actor = actor, maximumSteps = 2, ignoreLivingCrowds = true,
                allowOccupiedFinal = true,
            })
        end
        if not okay or route == nil then
            state.holdingFormation = false
            return false
        end
    end
    if trace then trace:mark("follow.hold.settle") end
    if state.holdingFormation then
        if withinLeave then
            clearCatchUp(state)
            return true
        end
        state.holdingFormation = false
        return false
    end
    local withinEnter = distance <= enter
    if withinEnter then
        state.holdingFormation = true
        state.heldAt = U().nowMs()
        clearCatchUp(state)
        return true
    end
    return false
end

local function booleanState(character, method, variable)
    if not character then return false end
    local value, ok = U().call(character, method)
    if ok then return value == true end
    if variable then
        value, ok = U().call(character, "getVariableBoolean", variable)
        if ok then return value == true end
    end
    return false
end

function Positioning.playerMoveMode(player)
    if not player then return "walk" end
    if booleanState(player, "isSneaking", "isSneaking")
        or U().call(player, "getVariableBoolean", "isCrouching") == true then
        return "sneak"
    end
    if booleanState(player, "isSprinting", "isSprinting")
        or booleanState(player, "isRunning", "isRunning") then
        return "jog"
    end
    return "walk"
end

function Positioning.resolveMoveMode(requested, player)
    if requested == "copy" then return Positioning.playerMoveMode(player) end
    if requested == "jog" or requested == "sneak" then return requested end
    return "walk"
end

function Positioning.syncCopiedPosture(actor, player, requested)
    if requested ~= "copy" then return nil, "posture_not_copied" end
    local sneaking = Positioning.playerMoveMode(player) == "sneak"
    return U().move(actor, "walk", {
        action = "copy_player_posture",
        sneaking = sneaking,
        humanAnimationOnly = true,
    })
end

function Positioning.followMode(requested, stress, leaderDistance, player, desiredDistance,
        actor, commandSerial, slotLag, trace)
    if trace then trace:mark("follow.mode.requested") end
    local mode = Positioning.resolveMoveMode(requested, player)
    if trace then trace:mark("follow.mode.catch_up_threshold") end
    local desired = tonumber(desiredDistance) or 3
    local catchUp = followCatchUpDistance(desired)
    local slotError = tonumber(slotLag)
    -- A small formation error is ordinary walking room, not an emergency.
    -- Start a jog only after the assigned slot has pulled several tiles away.
    local hardCatchUp = slotError ~= nil and slotError >= 3.5
        or slotError == nil and leaderDistance >= catchUp
    if trace then trace:mark("follow.mode.catch_up_context") end
    local state = actor and stateFor(actor) or nil
    if state then
        -- A real command or a different leader invalidates an old run commitment.
        -- Combat does neither, so it may preempt this low-priority follow movement
        -- and the companion resumes catching up once the danger is handled.
        local leaderId = U().idOf(player)
        if state.catchUpLeaderId ~= nil and state.catchUpLeaderId ~= leaderId then
            clearCatchUp(state)
        elseif state.catchUpCommandSerial ~= nil
            and state.catchUpCommandSerial ~= commandSerial then
            clearCatchUp(state)
        end

        local current = U().nowMs()
        if trace then trace:mark("follow.mode.leader_posture") end
        local playerMode = Positioning.playerMoveMode(player)
        if trace then trace:mark("follow.mode.catch_up_commitment") end
        local leaderRunning = playerMode == "jog"
        local mirrorsLeaderSpeed = requested == "copy" or requested == "sneak"
        local stealth = requested == "sneak"
            or requested == "copy" and playerMode == "sneak"
        -- Release the jog before arrival so the final approach is on foot.
        if slotError ~= nil and (slotError <= 1.75 or stealth) then
            clearCatchUp(state)
        end
        local reason
        if slotError ~= nil then
            if not stealth and hardCatchUp then reason = "slot_catch_up" end
        else
            reason = hardCatchUp
                and (desired == 1 and "stay_close_catch_up" or "catch_up")
                or (leaderRunning and mirrorsLeaderSpeed and "leader_run_catch_up" or nil)
        end
        if reason ~= nil and state.catchUpActive ~= true
            and current >= (tonumber(state.catchUpRetryAt) or 0) then
            state.catchUpActive = true
            state.catchUpReason = reason
            state.catchUpStartedAt = current
            state.catchUpLeaderId = leaderId
            state.catchUpCommandSerial = commandSerial
        end
        if state.catchUpActive == true then
            -- Keep the requested post-run commitment, including Stealth mode,
            -- but never jog forever beside a player who has settled into a
            -- crouch while the formation slot is unreachable.
            local stealthMaximum = U().config(
                "formationCatchUpStealthMaximumMs")
            if playerMode == "sneak" and current - (tonumber(
                state.catchUpStartedAt) or current) >= stealthMaximum then
                state.catchUpActive = nil
                state.catchUpReason = nil
                state.catchUpStartedAt = nil
                state.catchUpRetryAt = current + (U().config(
                    "formationCatchUpRetryDelayMs"))
            else
                return "jog", state.catchUpReason or "catch_up_committed", true
            end
        end
    elseif hardCatchUp and not (slotError ~= nil and mode == "sneak") then
        return "jog", desired == 1 and "stay_close_catch_up" or "catch_up", true
    end
    if trace then trace:mark("follow.mode.final_posture") end
    if slotError == nil and leaderDistance > 8 and mode == "sneak" then
        return "walk", "closing_distance"
    end
    if requested ~= "copy" and tonumber(stress) and tonumber(stress) >= 72
        and leaderDistance <= 8 then
        return "sneak", "guarded"
    end
    return mode, tonumber(stress) and tonumber(stress) >= 42 and "alert" or "calm", false
end

function Positioning.updateHoldAwareness(actor, leader, snapshot)
    local utility = U()
    if not utility.isValidActor(actor) or not utility.isValidActor(leader) then
        return false, "invalid_awareness_actor"
    end
    local state = stateFor(actor)
    if type(snapshot) == "table" and ((tonumber(snapshot.threatCount) or 0) > 0
        or (tonumber(snapshot.immediateCount) or 0) > 0) then
        state.restoreFormationFacingAt = nil
        state.rearScanLeaderX, state.rearScanLeaderY = utility.position(leader)
        return nil, "danger_present"
    end

    local current = utility.nowMs()
    local forwardX, forwardY = leaderHeading(actor, leader, current)
    local actorX, actorY, actorZ = utility.position(actor)
    if not actorX then return false, "awareness_position_unavailable" end

    if state.cqbRole == "rear_guard" then
        state.restoreFormationFacingAt = nil
        local desiredX, desiredY = -forwardX, -forwardY
        local leaderX, leaderY = utility.position(leader)
        local facingX = select(1, utility.call(actor, "getForwardDirectionX"))
        local facingY = select(1, utility.call(actor, "getForwardDirectionY"))
        facingX, facingY = normalized(facingX, facingY)
        -- The player may turn to aim while standing still. Keep watching the
        -- established route behind the team until the leader actually moves.
        if facingX and state.rearWatchLeaderX and leaderX
            and (leaderX - state.rearWatchLeaderX)^2
                + (leaderY - state.rearWatchLeaderY)^2 < 0.64
            and facingX * -state.rearWatchHeadingX
                + facingY * -state.rearWatchHeadingY >= 0.85 then
            return nil, "rear_guard_already_covering"
        end
        if facingX and facingX * desiredX + facingY * desiredY >= 0.85 then
            return nil, "rear_guard_already_covering"
        end
        if not facingX and state.rearWatchHeadingX
            and state.rearWatchHeadingX * forwardX
                + state.rearWatchHeadingY * forwardY >= 0.85
            and (actorX - state.rearWatchX)^2
                + (actorY - state.rearWatchY)^2 < 0.36 then
            return nil, "rear_guard_already_covering"
        end
        local interval = utility.config("rearGuardRefreshMs")
        if not utility.isDue(actor, "formation_rear_guard", interval, current) then
            return nil, "rear_guard_watch_not_due"
        end
        if not utility.stop(actor) then return false, "rear_guard_stop_rejected" end
        local accepted, reason = utility.move(actor, "walk", {
            action = "rear_guard_watch",
            targetPosition = {
                x = actorX - forwardX * 2,
                y = actorY - forwardY * 2,
                z = actorZ,
            },
            stableFacing = true,
            awarenessMovement = true,
            cqbRole = "rear_guard",
        })
        if accepted then
            state.rearWatchHeadingX, state.rearWatchHeadingY = forwardX, forwardY
            state.rearWatchX, state.rearWatchY = actorX, actorY
            state.rearWatchLeaderX, state.rearWatchLeaderY = leaderX, leaderY
        end
        return accepted == true, reason or "rear_guard_watch_rejected"
    end

    if state.restoreFormationFacingAt then
        if current < state.restoreFormationFacingAt then return true, "rear_scan_observing" end
        local accepted, reason = utility.move(actor, "walk", {
            action = "face_formation",
            targetPosition = {
                x = actorX + forwardX * 2,
                y = actorY + forwardY * 2,
                z = actorZ,
            },
            stableFacing = true,
            awarenessMovement = true,
        })
        if accepted then state.restoreFormationFacingAt = nil end
        return accepted == true, reason or "formation_facing_restore_rejected"
    end

    -- The assigned rear guard covers a group. Other members keep their normal
    -- formation facing instead of taking turns spinning to inspect the rear.
    if (state.fireteamSize or 1) >= 2 then return nil, "rear_guard_covers_team" end
    local leaderX, leaderY = utility.position(leader)
    if not leaderX then return nil, "rear_scan_leader_unavailable" end
    if state.rearScanLeaderX == nil then
        state.rearScanLeaderX, state.rearScanLeaderY = leaderX, leaderY
        return nil, "rear_scan_route_not_travelled"
    end
    local dx, dy = leaderX - state.rearScanLeaderX, leaderY - state.rearScanLeaderY
    local travel = math.max(0, utility.config("rearScanTravelTiles"))
    if dx * dx + dy * dy < travel * travel then
        return nil, "rear_scan_route_not_travelled"
    end
    if current - (state.heldAt or current) < 500 then return nil, "rear_scan_settling" end
    local interval = utility.config("rearScanIntervalMs")
    if not utility.isDue(actor, "formation_rear_scan", interval, current) then
        return nil, "rear_scan_not_due"
    end
    if not utility.stop(actor) then return false, "rear_scan_stop_rejected" end
    local side = state.rearScanSide
        or (utility.stableHash(utility.idOf(actor)) % 2 == 0 and 1 or -1)
    local lookX, lookY = normalized(forwardX * 0.25 - forwardY * side,
        forwardY * 0.25 + forwardX * side)
    local accepted, reason = utility.move(actor, "walk", {
        action = "rear_scan",
        targetPosition = {
            x = actorX + lookX * 2,
            y = actorY + lookY * 2,
            z = actorZ,
        },
        stableFacing = true,
        awarenessMovement = true,
    })
    if accepted then
        state.restoreFormationFacingAt = current + (utility.config("rearScanHoldMs"))
        state.rearScanLeaderX, state.rearScanLeaderY = leaderX, leaderY
        state.rearScanSide = -side
    end
    return accepted == true, reason or "rear_scan_rejected"
end

local conversationArrivalDistance = 0.15

local function conversationTarget(actor, partner, snapshot, excludeCurrent)
    local utility = U()
    local px, py, pz = utility.position(partner)
    local ax, ay = utility.position(actor)
    if not px or not ax then return nil end
    local awayX, awayY = normalized(ax - px, ay - py)
    if awayX == nil then
        local hash = utility.stableHash(utility.idOf(actor)) % 4
        local directions = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }
        awayX, awayY = directions[hash + 1][1], directions[hash + 1][2]
    end
    local radius = utility.config("conversationPreferredDistance")
    local minimum = utility.config("conversationMinimumDistance")
    local maximum = utility.config("conversationMaximumDistance")
    return availableTarget(actor, px + awayX * radius, py + awayY * radius, pz,
        snapshot, utility.config("conversationCompanionSpacing"), function(square)
            -- Navigation ends at the tile centre, not the corner exposed by
            -- getX/Y. Leave room for its stopping radius inside talk range.
            local sx, sy = utility.targetPosition(square, "square")
            local distance = sx and math.sqrt((sx-px)^2 + (sy-py)^2) or math.huge
            -- Never a square someone else stands on: a route only pays a crowd
            -- cost for it, so the last step makes the search comb a wide area
            -- first. Live, a stranger left on the spot kept the next person
            -- searching past the add-on conversation's 30 s limit.
            return distance >= minimum and distance <= maximum - conversationArrivalDistance
                and (not excludeCurrent or not utility.sameSquare(actor, square))
                and utility.movingBlocker(square, actor) == nil
                and SC.Navigation
                and type(SC.Navigation.conversationStandAccessible) == "function"
                and SC.Navigation.conversationStandAccessible(actor, square, partner)
        end)
end

function Positioning.beginConversation(actor, partner, options)
    local utility = U()
    if not utility.isValidActor(actor) or not utility.isValidActor(partner) then
        return false, "invalid_conversation_actor"
    end
    local state = stateFor(actor)
    local current = utility.playMs()
    if state.conversation and type(state.conversation.onCancel) == "function" then
        pcall(state.conversation.onCancel, "conversation_replaced")
    end
    state.conversation = {
        partner = partner,
        action = type(options) == "table" and options.action or nil,
        emote = type(options) == "table" and options.emote or nil,
        stress = type(options) == "table" and tonumber(options.stress) or 0,
        expires = current + (type(options) == "table" and tonumber(options.timeoutMs)
            or utility.config("conversationHoldMs")),
        posed = type(options) == "table" and options.stay == true,
        -- An add-on's scene: stand where they are and look at the partner.
        stay = type(options) == "table" and options.stay == true or nil,
        bedside = type(options) == "table" and options.bedside == true or nil,
        allowInPlaceReply = type(options) == "table"
            and (options.allowInPlaceReply == true or options.allowSeatedReply == true),
        onReady = type(options) == "table" and options.onReady or nil,
        onCancel = type(options) == "table" and options.onCancel or nil,
        keepOnCancel = type(options) == "table" and options.keepOnCancel == true or nil,
        exchangeId = type(options) == "table" and options.exchangeId or nil,
        -- The walk over goes to the game's own pathfinder: a short approach
        -- through people near the player re-plans each time one of them
        -- moves, and the sliced search under load could not keep up.
        engineRoute = type(options) == "table" and options.engineRoute == true or nil,
    }
    return true, "conversation_staged"
end

SC.DecisionCandidateOffers = SC.DecisionCandidateOffers or {}
function SC.DecisionCandidateOffers.Positioning(context, scores)
    local actor, threatCount = context.actor, context.threatCount
    if threatCount == 0 and SC.Positioning
        and type(SC.Positioning.activeConversation) == "function"
        and SC.Positioning.activeConversation(actor) then
        -- A direct player request must outlast routine scavenging, logistics,
        -- and formation work while retaining emergency survival priority.
        return "conversation", scores.conversation
    end
end

function Positioning.activeConversation(actor)
    local state = actor and states[actor] or nil
    local conversation = state and state.conversation or nil
    if not conversation then return nil end
    local partnerAvailable = U().isValidActor(conversation.partner)
    if U().playMs() >= (conversation.expires or 0) or not partnerAvailable then
        state.conversation = nil
        if type(conversation.onCancel) == "function" then
            pcall(conversation.onCancel, partnerAvailable
                and "conversation_timed_out" or "conversation_partner_unavailable")
        end
        return nil
    end
    return conversation
end

-- Keeps an arrived conversation going for another hold period. Only the
-- action that started it may extend it.
function Positioning.holdConversation(actor, action)
    local conversation = Positioning.activeConversation(actor)
    if not conversation or conversation.action ~= action then return false end
    conversation.expires = U().playMs() + U().config("conversationHoldMs")
    return true
end

-- Who someone in a held conversation looks at from now on.
function Positioning.turnConversation(actor, action, partner)
    local conversation = Positioning.activeConversation(actor)
    if not conversation or conversation.action ~= action or not U().isValidActor(partner) then return false end
    conversation.partner = partner
    return true
end

function Positioning.cancelConversation(actor, reason)
    local state = actor and states[actor] or nil
    local conversation = state and state.conversation or nil
    if not conversation then return false end
    state.conversation = nil
    if type(conversation.onCancel) == "function" then
        pcall(conversation.onCancel, reason or "conversation_cancelled")
    end
    return true
end

local function updateConversation(actor, snapshot, posture)
    local utility = U()
    local conversation = Positioning.activeConversation(actor)
    if not conversation then return false, "no_conversation" end
    local inPlace = posture ~= nil
    if inPlace and (not conversation.allowInPlaceReply or not conversation.onReady
        or posture == "seated" and utility.call(actor, "isSittingOnFurniture") ~= true
        or utility.isSleeping(actor) or utility.call(actor, "isMoving") == true) then
        return false, "conversation_waiting"
    end
    if type(snapshot) == "table" and ((tonumber(snapshot.threatCount) or 0) > 0
        or (tonumber(snapshot.immediateCount) or 0) > 0 or snapshot.humanThreat ~= nil) then
        Positioning.cancelConversation(actor, "conversation_interrupted_by_danger")
        return false, "conversation_interrupted_by_danger"
    end

    -- The dialogue checks access and maintains this hold. Even on the
    -- tick an injury heals, never stop, face or route a bedside speaker.
    if conversation.bedside then return true, "conversation_at_rest" end

    local partner = conversation.partner
    local maximum = utility.config("conversationMaximumDistance")
    local partnerDistance = utility.distance(actor, partner)
    if not utility.sameFloor(actor, partner) then
        Positioning.cancelConversation(actor, "conversation_partner_unavailable")
        return false, "conversation_partner_unavailable"
    end
    -- A scene has its own limits, wider than a talk.
    if partnerDistance > 16 and not conversation.stay then
        Positioning.cancelConversation(actor, "conversation_partner_too_far")
        return false, "conversation_partner_too_far"
    end
    local accessBlocked = conversation.onReady and SC.Navigation
        and type(SC.Navigation.conversationAccess) == "function"
        and not SC.Navigation.conversationAccess(actor, partner)
    -- The preferred personal-space ring is for approaching from afar. Someone
    -- already beside the player can answer even when there is no room to step
    -- back, which is common near shelves, vehicles and other companions.
    if (partnerDistance > maximum or accessBlocked) and not conversation.stay then
        if inPlace then return false, "conversation_waiting" end
        if not SC.Navigation or type(SC.Navigation.request) ~= "function"
            or type(SC.Navigation.conversationStandAccessible) ~= "function" then
            Positioning.cancelConversation(actor, "conversation_navigation_unavailable")
            return false, "conversation_navigation_unavailable"
        end
        local target = conversationTarget(actor, partner, snapshot, accessBlocked)
        if not target then
            local reason = accessBlocked and "conversation_access_blocked"
                or "conversation_position_unavailable"
            Positioning.cancelConversation(actor, reason)
            return false, reason
        end
        return SC.Navigation.request(actor, target, "walk", {
            action = "conversation_approach",
            targetSquare = target,
            snapshot = snapshot,
            socialMovement = true,
            arrivalDistance = conversationArrivalDistance,
            desiredDistance = 0,
            requireSameSquare = true,
            continuousApproach = true,
            engineRoute = conversation.engineRoute,
        })
    end

    if conversation.onReady and (not SC.Navigation
        or type(SC.Navigation.conversationAccess) ~= "function") then
        Positioning.cancelConversation(actor, "conversation_access_blocked")
        return false, "conversation_access_blocked"
    end

    -- A reply after an approach needs a native stop. An in-place reply
    -- leaves the current downtime controller in charge of the pose.
    if not inPlace and not utility.stop(actor) then return false, "conversation_stop_rejected" end
    if conversation.onReady then
        local callback = conversation.onReady
        conversation.onReady = nil
        local called, accepted = pcall(callback)
        if not called or accepted ~= true then
            Positioning.cancelConversation(actor, "conversation_rejected")
            return false, "conversation_rejected"
        end
        conversation.expires = utility.playMs()
            + (utility.config("conversationHoldMs"))
        -- A held conversation (holdConversation) still hears how it ends.
        if not conversation.keepOnCancel then conversation.onCancel = nil end
        if inPlace then
            local state = stateFor(actor)
            if state.conversation == conversation then state.conversation = nil end
            return true, "conversation_replied"
        end
    end
    local action = conversation.posed and "face_conversation" or "conversation_pose"
    local emote = conversation.emote
    if not conversation.posed and (type(emote) ~= "string" or emote == "") then
        if conversation.stress >= 72 then emote = "undecided"
        elseif conversation.stress >= 42 then emote = "shrug"
        else emote = "yes" end
    end
    local accepted, reason = utility.move(actor, "walk", {
        action = action,
        targetPosition = partner,
        emote = not conversation.posed and emote or nil,
        socialMovement = true,
        stableFacing = true,
        stressPosture = conversation.stress >= 72 and "shaken"
            or conversation.stress >= 42 and "uneasy" or "calm",
    })
    if accepted then conversation.posed, conversation.settled = true, true end
    return accepted == true, reason or (accepted and "conversation_facing" or "conversation_pose_rejected")
end

function Positioning.updateConversation(actor, snapshot)
    return updateConversation(actor, snapshot)
end

function Positioning.replyWhileSeated(actor, snapshot)
    return updateConversation(actor, snapshot, "seated")
end

function Positioning.replyWhileWatchingTV(actor, snapshot, seated)
    return updateConversation(actor, snapshot, seated and "seated" or "standing")
end

function Positioning.debug(actor)
    local state = actor and states[actor] or nil
    if not state then return nil end
    return {
        slot = state.slot,
        targetKey = state.targetKey,
        holdingFormation = state.holdingFormation == true,
        catchUpActive = state.catchUpActive == true,
        catchUpReason = state.catchUpReason,
        catchUpStartedAt = state.catchUpStartedAt,
        predictionDistance = state.predictionDistance or 0,
        velocityX = state.velocityX or 0,
        velocityY = state.velocityY or 0,
        formationMode = state.formationMode,
        formationShape = state.formationShape,
        slotLag = state.slotLag,
        openProofReason = state.openProofReason,
        trailRevision = state.trailRevision,
        portalKey = state.portalKey,
        columnIndex = state.columnIndex,
        travelIndex = state.travelIndex,
        cqbRole = state.cqbRole,
        fireteamSize = state.fireteamSize,
        cohortKey = state.cohortKey,
        conversation = state.conversation and {
            action = state.conversation.action,
            posed = state.conversation.posed == true,
            expires = state.conversation.expires,
        } or nil,
    }
end

function Positioning.reset(actor)
    if actor then
        return Positioning.releaseActor(actor)
    else
        states = setmetatable({}, { __mode = "k" })
        leaderStates = setmetatable({}, { __mode = "k" })
        targetReservations = {}
        nextReservationSweepAt = 0
    end
end

function Positioning.releaseActor(actor)
    if actor == nil then return false end
    Positioning.cancelConversation(actor, "conversation_partner_unavailable")
    local state = states[actor]
    if state and state.reservationKey then
        local reservation = targetReservations[state.reservationKey]
        if reservation and reservation.actor == actor then
            targetReservations[state.reservationKey] = nil
        end
    end
    for key, reservation in pairs(targetReservations) do
        if reservation and reservation.actor == actor then targetReservations[key] = nil end
    end
    states[actor] = nil
    leaderStates[actor] = nil
    -- Fireteam arrays and their slot maps retain every follower strongly under
    -- Kahlua. Invalidate all bounded roster caches when one actor retires.
    for _, leaderState in pairs(leaderStates) do
        leaderState.fireteams = nil
        leaderState.fireteamsExpires = 0
    end
    return true
end

SC.provideRole("spacingDiagnostics", "Positioning")
SC.provideRole("spacingReset", "Positioning")
return Positioning
