-- SPDX-License-Identifier: MIT

local SC = LivingFellows
SC.BanditRaidParty = SC.BanditRaidParty or {}
local Party = SC.BanditRaidParty

local CAMP_ARRIVAL, WITHDRAW_SAFETY, RETURN_HOURS = 6, 16, 2
-- A blow from the player's side makes the struck bandit defend itself for
-- this long after the last hit. Below this health it runs for home instead.
local DEFENSE_MS, HURT_HEALTH = 10000, 35
local routeStates = setmetatable({}, { __mode = "k" })
local nextRestageAt = setmetatable({}, { __mode = "k" })
local attacks = setmetatable({}, { __mode = "k" })
local raidTurns = { 0, -.3, .3, -.6, .6, -.9, .9, -1.16, 1.16 }
local scoutTurns = { 0, -.45, .45, -.9, .9, -1.35, 1.35, -1.9, 1.9, -2.45, 2.45, math.pi }
local stageOffsets = { {0,0}, {1,0}, {0,1}, {-1,0}, {0,-1},
    {1,1}, {1,-1}, {-1,1}, {-1,-1}, {2,0}, {0,2}, {-2,0}, {0,-2} }
local function U() return SC.GameplayUtil end

local function hour()
    local clock = type(getGameTime) == "function" and getGameTime() or nil
    local value = U().call(clock, "getWorldAgeHours")
    return tonumber(value) or U().nowMs() / 3600000
end

local function eligible(member)
    return SC.Factions.memberIsPresent(member) and not member.surrendered and not member.banditLeaving
end

local function liveActor(member)
    local record = member and member.actorId and SC.Registry.byId(member.actorId)
    return record and record.actor and not (record.runtime and record.runtime.inactive)
        and not U().isDead(record.actor) and record.actor or nil
end

local function availableCamp(camp)
    local state = camp and camp.bandit
    return SC.Factions.isActiveGroup(camp) and camp.archetype == "bandit_camp"
        and not camp.extortionCollection and state and not state.refund
        and not (state.drop and state.drop.settled ~= true)
        and (state.engagement == nil or state.engagement == "unaware"
            or state.engagement == "paid" or state.engagement == "grudge")
end

local function canDepart(member)
    return eligible(member) and (liveActor(member) ~= nil
        or (not member.spawnQueued and not member.waking and member.hibernated == true
            and member.actorId ~= nil and type(member.snapshot) == "table"
            and member.snapshot.id == member.actorId))
end

function Party.row(camp, member)
    local party = camp and camp.nightParty
    for _, row in ipairs(party and party.members or {}) do
        if member and row.key == member.key then return row, party end
    end
end

function Party.includes(camp, member)
    local row = Party.row(camp, member)
    return row ~= nil and row.returned ~= true
end

function Party.actorAt(camp, index)
    local party = camp and camp.nightParty
    local row = party and party.members[index or 1]
    local member = row and SC.Factions.member(camp, row.key)
    return eligible(member) and liveActor(member) or nil, member
end

function Party.activeRaider(camp, member)
    local row, party = Party.row(camp, member)
    return row ~= nil and row.returned ~= true and party.kind == "raid"
        and party.phase == "active" and eligible(member)
end

function Party.quietMember(camp, member)
    local row, party = Party.row(camp, member)
    return row ~= nil and row.returned ~= true and eligible(member)
        and (party.kind == "scout" or party.phase ~= "active")
end

-- Scouts and raiders work far beyond their camp's pursuit leash, so the camp's
-- own fight rules never reach them. A member who is hit answers its own
-- attackers instead, for a short while, and never starts a fight for the rest.
function Party.noteAttack(camp, member, attacker)
    if not attacker or not Party.includes(camp, member) then return false end
    local now = U().nowMs()
    local entry = attacks[member]
    if not entry then
        entry = { by = setmetatable({}, { __mode = "k" }) }
        attacks[member] = entry
    end
    entry.at, entry.by[attacker] = now, now
    return true
end

function Party.attackers(camp, member)
    local entry = member and attacks[member]
    if not entry then return nil end
    local now = U().nowMs()
    if not Party.includes(camp, member) or now - entry.at > DEFENSE_MS then
        attacks[member] = nil
        return nil
    end
    local result, count = {}, 0
    for attacker, at in pairs(entry.by) do
        if now - at <= DEFENSE_MS and not U().isDead(attacker) then
            result[attacker], count = true, count + 1
        end
    end
    return count > 0 and result or nil
end

function Party.badlyHurt(actor)
    if not actor or not U().nativeHealth then return false end
    local health = U().nativeHealth(actor)
    return type(health) == "number" and health < HURT_HEALTH
end

local function raidCargo(camp, member)
    local loot = SC.BanditRaidLoot
    return member ~= nil and loot ~= nil and type(loot.carrying) == "function"
        and loot.carrying(camp, member.key) == true
end

local function footprint(base)
    local ground, all = {}, {}
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "area" then
            all[#all + 1] = zone
            if (zone.z or 0) == 0 then ground[#ground + 1] = zone end
        end
    end
    if #ground > 0 then return ground end
    if #all > 0 then return all end
    local core = base.core
    return { { x1 = core.x, x2 = core.x, y1 = core.y, y2 = core.y } }
end

local function edgeDistance(x, y, areas)
    local best = math.huge
    for _, area in ipairs(areas) do
        local dx = math.max(area.x1 - x, 0, x - area.x2)
        local dy = math.max(area.y1 - y, 0, y - area.y2)
        best = math.min(best, dx * dx + dy * dy)
    end
    return math.sqrt(best)
end

-- Exit the marked footprint along this ray. Check nearby rectangles too:
-- an irregular camp can otherwise put a scout right against a second wall.
local function rayEdge(core, dx, dy, areas)
    local function span(at, direction, lower, upper)
        if math.abs(direction) < .000001 then
            if at < lower or at > upper then return math.huge, -math.huge end
            return -math.huge, math.huge
        end
        local first, last = (lower - at) / direction, (upper - at) / direction
        return math.min(first, last), math.max(first, last)
    end
    local distance = 0
    for _, area in ipairs(areas) do
        local minX, maxX = span(core.x, dx, area.x1, area.x2)
        local minY, maxY = span(core.y, dy, area.y1, area.y2)
        local enter, leave = math.max(minX, minY, 0), math.min(maxX, maxY)
        if enter <= leave then distance = math.max(distance, leave) end
    end
    return distance
end

local function stageCandidates(camp, base, player, kind, count)
    local core, source = base.core, camp.house.anchor
    local heading = math.atan2(source.y - core.y, source.x - core.x)
    local areas = footprint(base)
    local low = kind == "scout" and 25 or 35
    local high = low + 10
    local turns = kind == "scout" and scoutTurns or raidTurns
    local hidden = SC.FactionCollection.hiddenStage
    for _, turn in ipairs(turns) do
        local dx, dy = math.cos(heading + turn), math.sin(heading + turn)
        local edge = rayEdge(core, dx, dy, areas)
        for _, radius in ipairs({ low + 5, low + 2, high - 2 }) do
            local x = math.floor(core.x + dx * (edge + radius) + .5)
            local y = math.floor(core.y + dy * (edge + radius) + .5)
            local distance = edgeDistance(x, y, areas)
            local center = distance >= low and distance <= high and U().gridSquare(x, y, 0)
            if center and U().distance(player, center) >= 8 and hidden(center, player) then
                local found = { { x = x, y = y, z = 0 } }
                if count == 1 then return found end
                -- Only check neighboring squares after the center is usable.
                for index = 2, #stageOffsets do
                    local offset = stageOffsets[index]
                    local sx, sy = x + offset[1], y + offset[2]
                    distance = edgeDistance(sx, sy, areas)
                    local tile = distance >= low and distance <= high and U().gridSquare(sx, sy, 0)
                    if tile and U().distance(player, tile) >= 8 and hidden(tile, player) then
                        found[#found + 1] = { x = sx, y = sy, z = 0 }
                        if #found == count then return found end
                    end
                end
            end
        end
    end
end

local function isReady(actor, target, range)
    return actor and U().sameFloor(actor, target) and U().distance(actor, target) <= range
end

function Party.isAtLookout(camp)
    local party = camp and camp.nightParty
    if not party or party.kind ~= "scout" or party.phase ~= "active" then return false end
    return isReady(Party.actorAt(camp, 1), party.target, 1.35) == true
end

function Party.start(camp, base, player, kind, count)
    if not availableCamp(camp) or not base or not base.core or not player then
        return false, "night_party_unavailable"
    end
    if camp.nightParty then return false, "night_party_busy" end
    count = kind == "scout" and 1 or count
    if (kind ~= "scout" and kind ~= "raid") or (count ~= 1 and count ~= 2 and count ~= 3)
        or kind == "raid" and count < 2 then return false, "invalid_night_party_size" end
    local members, wakes = {}, 0
    for _, member in ipairs(camp.members or {}) do
        if canDepart(member) then
            local temporary = liveActor(member) == nil
            members[#members + 1] = { key = member.key, temporary = temporary }
            if temporary then wakes = wakes + 1 end
            if #members == count then break end
        end
    end
    if #members < count then return false, "night_party_members_unavailable" end
    if wakes > 0 and SC.Factions.collectionCapacity() < wakes then return false, "night_party_actor_cap" end
    local stages = stageCandidates(camp, base, player, kind, count)
    if not stages then return false, "night_party_unseen_stage_unavailable" end
    for index, row in ipairs(members) do row.stage = stages[index] end
    camp.nightParty = {
        kind = kind, baseId = base.id, target = stages[1],
        phase = "outbound", startedHour = hour(), members = members,
    }
    return true, "night_party_started"
end

function Party.mayWake(camp, member, square, player, pending)
    local row, party = Party.row(camp, member)
    local base = SC.BaseLife and SC.BaseLife.active()
    return row and party.phase == "outbound" and row.temporary
        and base and base.id == party.baseId and availableCamp(camp)
        and eligible(member) and player and square and U().distance(player, square) >= 8
        and U().squareKey(square) == U().squareKey(row.stage)
        and SC.FactionCollection.hiddenStage(square, player, pending)
end

function Party.withdraw(camp)
    local party = camp and camp.nightParty
    if not party then return false end
    if party.phase == "returning" then return true end
    local loot = SC.BanditRaidLoot
    if party.kind == "raid" and loot and loot.cancel then
        for index = 1, #party.members do
            local actor = Party.actorAt(camp, index)
            if actor then loot.cancel(actor) end
        end
    end
    party.phase, party.returnStartedHour = "returning", hour()
    return true
end

local function returnParty(camp, player, party)
    local allReturned, limit = true, hour() - party.returnStartedHour >= RETURN_HOURS
    for _, row in ipairs(party.members) do
        local member = SC.Factions.member(camp, row.key)
        if not row.returned and eligible(member) then
            local actor = liveActor(member)
            if actor then
                local stash = camp.bandit.stash
                -- Only this raid's own haul keeps the party together. Older
                -- toll cargo is stored by the camp's ordinary haul afterwards.
                local delivering = raidCargo(camp, member) and stash and stash.locator and U().loadedSquare(stash.locator)
                if (not delivering and isReady(actor, camp.house.anchor, CAMP_ARRIVAL)) or limit then
                    row.returned = true
                elseif row.temporary and not delivering and player
                    and U().distance(actor, party.target) >= WITHDRAW_SAFETY
                    and U().distance(actor, player) >= WITHDRAW_SAFETY
                    and SC.Factions.hibernateNightBandit(camp, member, player) == true then
                    row.returned = true
                end
            elseif not member.spawnQueued and not member.waking
                and (member.hibernated or not member.actorId or not SC.Persistence
                    or not SC.Persistence.isPending or not SC.Persistence.isPending(member.actorId)) then
                row.returned = true
            end
            if not row.returned then allReturned = false end
        end
    end
    if allReturned then camp.nightParty = nil return "returned" end
    return "pending"
end

local function restageIfHidden(camp, base, player, party)
    local now = U().nowMs()
    if now < (nextRestageAt[party] or 0) then return end
    local unqueued, started, reserved = {}, false, {}
    for index, row in ipairs(party.members) do
        local member = SC.Factions.member(camp, row.key)
        reserved[U().squareKey(row.stage)] = true
        if liveActor(member) or member and (member.waking or member.spawnQueued) then
            started = true
        elseif row.temporary and not Party.mayWake(camp, member, U().loadedSquare(row.stage), player) then
            unqueued[#unqueued + 1] = index
        end
    end
    if #unqueued == 0 then return end
    nextRestageAt[party] = now + 3000
    if not started then
        local points = stageCandidates(camp, base, player, party.kind, #party.members)
        if not points then return end
        for index, row in ipairs(party.members) do row.stage = points[index] end
        party.target = points[1]
        return
    end
    -- A partner can already have a native ticket when the player reveals the
    -- next square. Keep every issued reservation and replace only that slot.
    local areas, anchor = footprint(base), party.target
    local source = camp.house.anchor
    for _, index in ipairs(unqueued) do
        local row = party.members[index]
        for _, offset in ipairs(stageOffsets) do
            local x, y = anchor.x + offset[1], anchor.y + offset[2]
            local distance = edgeDistance(x, y, areas)
            local facing = (x - base.core.x) * (source.x - base.core.x)
                + (y - base.core.y) * (source.y - base.core.y)
            local tile = facing >= 0 and distance >= 35 and distance <= 45 and U().gridSquare(x, y, 0)
            local key = tile and U().squareKey(tile)
            if key and not reserved[key] and U().distance(player, tile) >= 8
                and SC.FactionCollection.hiddenStage(tile, player) then
                row.stage = { x = x, y = y, z = 0 }
                reserved[key] = true
                if index == 1 then party.target = row.stage end
                break
            end
        end
    end
end

function Party.update(camp, base, player)
    local party = camp and camp.nightParty
    if not party then return "returned" end
    if party.phase == "returning" then return returnParty(camp, player, party) end
    if not base or base.id ~= party.baseId or not availableCamp(camp) or not player then
        return "failed", "night_party_no_longer_available"
    end
    if party.phase == "active" then return "arrived" end
    restageIfHidden(camp, base, player, party)
    local ready = 0
    for _, row in ipairs(party.members) do
        local member = SC.Factions.member(camp, row.key)
        if not eligible(member) then return "failed", "night_party_member_unavailable" end
        local actor = liveActor(member)
        if isReady(actor, row.stage, 1.35) then
            ready = ready + 1
        elseif not actor and not member.waking and not member.spawnQueued and member.hibernated then
            row.temporary = true
            local tile = U().loadedSquare(row.stage)
            if Party.mayWake(camp, member, tile, player) then
                SC.Factions.wakeNightBandit(camp, member, tile, player)
            end
        end
    end
    return ready == #party.members and "arrived" or "pending"
end

function Party.activate(camp)
    local party = camp and camp.nightParty
    if not party or party.phase ~= "outbound" then return false end
    for _, row in ipairs(party.members) do
        local member = SC.Factions.member(camp, row.key)
        if not eligible(member) or not isReady(liveActor(member), row.stage, 1.35) then return false end
    end
    party.phase = "active"
    return true
end

function Party.intentFor(camp, member)
    local row = Party.row(camp, member)
    if not row or row.returned or not eligible(member) then return nil end
    return { kind = "faction", mode = "bandit_night_party", priority = 70,
        factionId = camp.id, memberKey = member.key }
end

function Party.routePoint(actor, target, admitted)
    local x, y = U().position(actor)
    if not x then return nil end
    local heading = math.atan2(target.y - y, target.x - x)
    for _, turn in ipairs(raidTurns) do
        local square = U().gridSquare(math.floor(x + math.cos(heading + turn) * 11),
            math.floor(y + math.sin(heading + turn) * 11), target.z or 0)
        if square and U().isSquareFree(square) and admitted(square) then return square end
    end
end

function Party.updateActor(actor, player, camp, intent, runtime)
    local member = SC.Factions.member(camp, intent.memberKey)
    local row, party = Party.row(camp, member)
    if not row or row.returned or not eligible(member) or liveActor(member) ~= actor then
        return false, "night_party_member_unavailable"
    end
    local loot = SC.BanditRaidLoot
    if party.phase == "active" then
        if party.kind == "raid" then
            if loot then return loot.updateActor(actor, player, camp, intent, runtime) end
            U().stop(actor)
            return true, "bandit_raid_loot_unavailable"
        end
        if Party.isAtLookout(camp) then
            U().stop(actor)
            return true, "bandit_scout_observing"
        end
    end
    local returning = party.phase == "returning"
    local target = returning and camp.house.anchor or row.stage
    local atTarget = isReady(actor, target, returning and CAMP_ARRIVAL or 1.35)
    local stash = camp.bandit and camp.bandit.stash
    if returning and (row.storing or atTarget) and loot and raidCargo(camp, member)
        and stash and stash.locator and U().loadedSquare(stash.locator) then
        row.storing = true
        local _, reason = loot.intake(actor, camp, player, member.key)
        return true, reason
    end
    if atTarget then
        U().stop(actor)
        return true, returning and "bandit_night_back_at_camp" or "bandit_night_at_stage"
    end
    local navigation = SC.Navigation
    if not navigation then return false, "night_party_navigation_unavailable" end
    local state = routeStates[actor]
    if not state or state.party ~= party or state.phase ~= party.phase then
        state = { party = party, phase = party.phase }
        routeStates[actor] = state
    end
    local square = U().loadedSquare(target)
    if not square or not U().isSquareFree(square) or U().squareKey(square) == state.rejected then
        if state.waypoint and U().distance(actor, state.waypoint) <= 1.4 then state.waypoint = nil end
        local now = U().nowMs()
        if not state.waypoint and now >= (state.nextStepAt or 0) then
            state.nextStepAt = now + 1000
            state.waypoint = Party.routePoint(actor, target, function(candidate)
                return U().squareKey(candidate) ~= state.rejected
            end)
        end
        square = state.waypoint
    end
    if not square then return false, "night_party_route_unavailable" end
    local route = { targetSquare = square, seekOpenEscape = true,
        action = returning and "bandit_night_withdraw" or "bandit_night_stage" }
    if SC.FactionBehavior and SC.FactionBehavior.navigationIntent then
        route = SC.FactionBehavior.navigationIntent(camp, route)
    end
    -- Someone who has just been hit heads home at a run.
    local pace = returning and Party.attackers(camp, member) and "jog" or "walk"
    local moved, reason = navigation.request(actor, square, pace, route)
    if not moved and type(reason) == "string" and (reason:find("path_blocked:", 1, true) == 1
        or reason:find("recovery_exhausted:", 1, true) == 1) then
        state.rejected, state.waypoint = U().squareKey(square), nil
    end
    return moved, reason
end

function Party.validate(camp)
    local party = camp.nightParty
    if party == nil then return true end
    local finite = SC.StableValue.isFinite
    local function point(value)
        return type(value) == "table" and finite(value.x) and finite(value.y)
            and value.x == math.floor(value.x) and value.y == math.floor(value.y) and value.z == 0
    end
    if camp.archetype ~= "bandit_camp" or type(party) ~= "table"
        or (party.kind ~= "scout" and party.kind ~= "raid")
        or (party.phase ~= "outbound" and party.phase ~= "active" and party.phase ~= "returning")
        or type(party.baseId) ~= "string" or #party.baseId < 1 or #party.baseId > 96
        or not point(party.target) or not finite(party.startedHour) or party.startedHour < 0
        or (party.phase == "returning" and (not finite(party.returnStartedHour)
            or party.returnStartedHour < party.startedHour))
        or (party.phase ~= "returning" and party.returnStartedHour ~= nil) then return false end
    local scout = party.kind == "scout"
    if not SC.StableValue.denseArray(party.members, "$.nightParty.members", nil,
        scout and 1 or 3, scout and 1 or 2) then return false end
    local keys, positions = {}, {}
    for _, row in ipairs(party.members) do
        if type(row) ~= "table" or type(row.key) ~= "string" or keys[row.key]
            or not SC.Factions.member(camp, row.key) or not point(row.stage)
            or type(row.temporary) ~= "boolean"
            or row.returned ~= nil and (row.returned ~= true or party.phase ~= "returning")
            or row.storing ~= nil and (row.storing ~= true or party.phase ~= "returning") then return false end
        local key = tostring(row.stage.x) .. ":" .. tostring(row.stage.y)
        if positions[key] then return false end
        keys[row.key], positions[key] = true, true
    end
    if party.target.x ~= party.members[1].stage.x or party.target.y ~= party.members[1].stage.y then return false end
    local loot = SC.BanditRaidLoot
    if party.loot ~= nil and (scout or not loot or not loot.validate(party.loot, party)) then return false end
    return true
end

return Party
