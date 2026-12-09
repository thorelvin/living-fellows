-- SPDX-License-Identifier: MIT

local SC = LivingFellows
SC.FactionCollection = SC.FactionCollection or {}
local Collection = SC.FactionCollection

local PLAYER_RANGE = 60
local ARRIVAL_DISTANCE = 2.5
local CAMP_DISTANCE = 6
local CARGO_RETURN_HOURS = 2
local RETURN_LIMIT_HOURS = 4
local RETIRE_DISTANCE = 16
local turns = { 0, -.55, .55, -1.1, 1.1, -1.65, 1.65, math.pi }
local routeStates = setmetatable({}, { __mode = "k" })

local function U() return SC.GameplayUtil end

local function position(value)
    local x, y, z = U().position(value)
    return x and y and { x = math.floor(x), y = math.floor(y), z = math.floor(z or 0) } or nil
end

local function hour()
    local clock = type(getGameTime) == "function" and getGameTime() or nil
    local value = U().call(clock, "getWorldAgeHours")
    return tonumber(value) or U().nowMs() / 3600000
end

local function liveRecord(member)
    local record = member and member.actorId and SC.Registry.byId(member.actorId)
    return record and record.actor and not (record.runtime and record.runtime.inactive)
        and not U().isDead(record.actor) and record or nil
end

local function eligible(member)
    return SC.Factions.memberIsPresent(member) and not member.surrendered and not member.banditLeaving
end

local function campAvailable(camp)
    local bandit = camp and camp.bandit
    return bandit and not camp.nightParty and (bandit.engagement == nil or bandit.engagement == "unaware"
        or bandit.engagement == "paid") and not bandit.refund
        and not (bandit.drop and bandit.drop.settled ~= true)
end

function Collection.row(camp, member)
    local party = camp and camp.extortionCollection
    for _, row in ipairs(party and party.members or {}) do
        if member and row.key == member.key then return row, party end
    end
end

function Collection.includes(camp, member)
    local row = Collection.row(camp, member)
    return row ~= nil and row.returned ~= true
end

function Collection.meetingPoint(home, camp)
    local party = camp and camp.extortionCollection
    return party and home and party.homeId == home.id and party.door or nil
end

function Collection.actor(camp, partyIndex)
    local party = camp and camp.extortionCollection
    local row = party and party.members[partyIndex or 1]
    local member = row and SC.Factions.member(camp, row.key)
    local record = liveRecord(member)
    return eligible(member) and record and record.actor or nil, member
end

function Collection.hiddenStage(square, player, pending)
    if not player or not square or U().call(square, "isOutside") ~= true
        or not pending and not U().isClearActorSpawnSquare(square)
        or U().canSee(player, square) ~= false then
        return false
    end
    local index = U().call(player, "getPlayerNum")
    return index == nil or U().call(square, "isCanSee", math.floor(index)) == false
end

function Collection.mayWake(camp, member, square, player, pending)
    local row, party = Collection.row(camp, member)
    local home = party and SC.Factions.group(party.homeId)
    if not row or not row.temporary or not row.stage or party.phase ~= "outbound"
        or not SC.Factions.isActiveGroup(home) or not campAvailable(camp)
        or not player or not square or not eligible(member)
        or U().distance(player, home.house.anchor) > PLAYER_RANGE
        or U().distance(player, square) < 10 then return false end
    return U().squareKey(square) == U().squareKey(row.stage)
        and Collection.hiddenStage(square, player, pending)
end

local function stagingTiles(door, camp, player, count, reserved)
    local homeward = camp.house.anchor
    local angle = math.atan2(homeward.y - door.y, homeward.x - door.x)
    local points = {}
    for _, radius in ipairs({ 17, 23, 29 }) do
        for _, turn in ipairs(turns) do
            local x = math.floor(door.x + math.cos(angle + turn) * radius)
            local y = math.floor(door.y + math.sin(angle + turn) * radius)
            local tile = U().gridSquare(x, y, 0)
            local key = tile and U().squareKey(tile)
            if key and not reserved[key] and U().distance(player, tile) >= 10
                and Collection.hiddenStage(tile, player) then
                reserved[key] = true
                points[#points + 1] = { x = x, y = y, z = 0 }
                if #points == count then return points end
            end
        end
    end
    return points
end

function Collection.start(home, camp, player)
    local factions = SC.Factions
    if not factions.isActiveGroup(home) or not factions.isActiveGroup(camp)
        or camp.archetype ~= "bandit_camp" or not player
        or U().distance(player, home.house.anchor) > PLAYER_RANGE then
        return false, "collection_out_of_range"
    end
    local existing = camp.extortionCollection
    if existing then
        if existing.homeId == home.id and existing.phase == "outbound" then return true end
        return false, "collection_camp_busy"
    end
    if not campAvailable(camp) then return false, "collection_camp_busy" end
    local door = factions.collectionDoor(home)
    if not door then return false, "collection_house_door_unavailable" end

    local members, atDoor = {}, 0
    for _, member in ipairs(camp.members) do
        local record = liveRecord(member)
        -- A queued or recovering native identity belongs to its first caller.
        -- Let that path finish before reserving anyone for a collection.
        if eligible(member) and (record or (not member.spawnQueued and not member.waking
            and (member.hibernated and member.snapshot or member.actorId == nil))) then
            members[#members + 1] = { key = member.key, temporary = record == nil }
            if record then atDoor = atDoor + 1 end
            if #members == 2 then break end
        end
    end
    if #members ~= 2 then return false, "collection_two_fighters_unavailable" end
    local pending = #members - atDoor
    if pending > 0 then
        if factions.collectionCapacity() < pending then return false, "collection_actor_cap" end
        local points = stagingTiles(door, camp, player, pending, {})
        if #points ~= pending then return false, "collection_unseen_stage_unavailable" end
        for _, row in ipairs(members) do
            if row.temporary then row.stage = table.remove(points, 1) end
        end
    end
    camp.extortionCollection = {
        homeId = home.id, door = door, members = members, phase = "outbound",
        startedHour = hour(),
    }
    return true, "collection_started"
end

function Collection.finish(home, camp)
    local party = camp and camp.extortionCollection
    if not party or home and party.homeId ~= home.id then return false, "collection_unavailable" end
    party.phase, party.returnStartedHour = "returning", party.returnStartedHour or hour()
    return true, "collection_returning"
end

local function cargoFor(camp, member)
    local stash = camp.bandit and camp.bandit.stash
    for _, row in ipairs(stash and stash.cargo or {}) do
        if row.memberKey == member.key then return true end
    end
    return false
end

local function readyAt(actor, target, range)
    return actor and U().sameFloor(actor, target) and U().distance(actor, target) <= range
end

local function atDoor(actor, target)
    local square = readyAt(actor, target, ARRIVAL_DISTANCE) and U().loadedSquare(target)
    return square and U().directInteractionAccess(actor, square) == true
end

function Collection.pulseCamp(camp, player)
    local party = camp and camp.extortionCollection
    if not party then return "returned" end
    local home = SC.Factions.group(party.homeId)
    if party.phase == "outbound" then
        local extortion = home and home.extortion
        if SC.Factions.isActiveGroup(home) and SC.Factions.isActiveGroup(camp)
            and extortion and extortion.campId == camp.id and extortion.stage ~= "waiting" then
            return "pending"
        end
        Collection.finish(nil, camp)
    end

    local allHome = true
    for _, row in ipairs(party.members) do
        local member = SC.Factions.member(camp, row.key)
        if not row.returned and eligible(member) then
            local record = liveRecord(member)
            if record then
                local atCamp = readyAt(record.actor, camp.house.anchor, CAMP_DISTANCE)
                local loadedStash = camp.bandit and camp.bandit.stash
                    and camp.bandit.stash.locator and U().loadedSquare(camp.bandit.stash.locator)
                local returningCargo = cargoFor(camp, member) and loadedStash ~= nil
                    and hour() - (party.returnStartedHour or party.startedHour) < CARGO_RETURN_HOURS
                if atCamp and not returningCargo then
                    row.returned = true
                elseif row.temporary and not returningCargo and player
                    and U().distance(record.actor, party.door) >= RETIRE_DISTANCE
                    and U().distance(player, record.actor) >= RETIRE_DISTANCE
                    and SC.Factions.hibernateCollector(camp, member, player) == true then
                    row.returned = true
                elseif hour() - (party.returnStartedHour or party.startedHour) >= RETURN_LIMIT_HOURS then
                    -- A collector still on the road after the outbound limit
                    -- goes back to ordinary camp life, which walks it home or
                    -- puts it to sleep with the rest. The camp is free again.
                    row.returned = true
                end
            elseif not member.spawnQueued and not member.waking
                and (not member.actorId or member.hibernated or not SC.Persistence
                    or not SC.Persistence.isPending or not SC.Persistence.isPending(member.actorId)) then
                row.returned = true
            end
            if not row.returned then allHome = false end
        end
    end
    if allHome then
        camp.extortionCollection = nil
        return "returned"
    end
    return "pending"
end

function Collection.update(home, camp, player)
    local party = camp and camp.extortionCollection
    if not party or not home or party.homeId ~= home.id then return "returned" end
    if party.phase == "returning" then return Collection.pulseCamp(camp, player) end
    if not SC.Factions.isActiveGroup(home) or not SC.Factions.isActiveGroup(camp) then
        return "failed", "collection_party_unavailable"
    end
    if not player or U().distance(player, home.house.anchor) > PLAYER_RANGE then
        return "failed", "collection_player_left"
    end
    if not campAvailable(camp) then return "failed", "collection_camp_busy" end
    local currentDoor = SC.Factions.collectionDoor(home)
    if not currentDoor then return "pending", "collection_house_door_unavailable" end
    party.door = currentDoor

    local arrived, reserved = 0, {}
    for _, row in ipairs(party.members) do
        local square = row.stage and U().loadedSquare(row.stage)
        if square then reserved[U().squareKey(square)] = true end
    end
    for _, row in ipairs(party.members) do
        local member = SC.Factions.member(camp, row.key)
        if not eligible(member) then return "failed", "collection_two_fighters_unavailable" end
        local record = liveRecord(member)
        if record then
            if atDoor(record.actor, party.door) then arrived = arrived + 1 end
        elseif not member.spawnQueued and not member.waking
            and (member.hibernated or row.temporary and not member.actorId) then
            row.temporary = true
            local tile = row.stage and U().loadedSquare(row.stage)
            if not Collection.hiddenStage(tile, player) then
                row.stage = stagingTiles(party.door, camp, player, 1, reserved)[1]
                tile = row.stage and U().loadedSquare(row.stage)
            end
            if tile then SC.Factions.wakeCollector(camp, member, tile, player) end
        end
    end
    return arrived == 2 and "arrived" or "pending"
end

function Collection.intentFor(camp, member)
    local row, party = Collection.row(camp, member)
    if not row or row.returned or not eligible(member) or not campAvailable(camp) then return nil end
    return {
        priority = 66, kind = "faction", factionId = camp.id, memberKey = member.key,
        mode = party.phase == "returning" and "collection_return" or "collection_approach",
    }
end

local function movingWaypoint(actor, point, rejected)
    local at = position(actor)
    if not at then return nil end
    local x, y = point.x - at.x, point.y - at.y
    local heading = math.atan2(y, x)
    for _, turn in ipairs(turns) do
        for _, distance in ipairs({ 11, 7 }) do
            local square = U().gridSquare(math.floor(at.x + math.cos(heading + turn) * distance),
                math.floor(at.y + math.sin(heading + turn) * distance), point.z or 0)
            if square and U().isSquareFree(square) and U().squareKey(square) ~= rejected then
                return square
            end
        end
    end
end

function Collection.updateActor(actor, player, camp, intent)
    local member = SC.Factions.member(camp, intent.memberKey)
    local row, party = Collection.row(camp, member)
    if not row or row.returned or not eligible(member) then return false, "collection_member_unavailable" end
    local returning = party.phase == "returning"
    if not returning and (not Collection.actor(camp, 1) or not Collection.actor(camp, 2)) then
        U().stop(actor)
        return true, "collection_waiting_for_partner"
    end
    local target = returning and camp.house.anchor or party.door
    if (returning and readyAt(actor, target, CAMP_DISTANCE)) or (not returning and atDoor(actor, target)) then
        if returning and cargoFor(camp, member) and SC.BanditToll then
            local stashIntent = SC.BanditToll.intent(actor, camp, player)
            if stashIntent and stashIntent.mode == "bandit_store_toll" then
                return SC.BanditToll.update(actor, camp, player, stashIntent)
            end
        end
        U().stop(actor)
        return true, returning and "collection_returned" or "collection_at_door"
    end
    local navigation = SC.Navigation
    if not navigation then return false, "collection_navigation_unavailable" end
    local state = routeStates[actor]
    if not state or state.party ~= party or state.returning ~= returning then
        state = { party = party, returning = returning }
        routeStates[actor] = state
    end
    local square = U().loadedSquare(target)
    if not square or not U().isSquareFree(square) or U().squareKey(square) == state.rejected then
        if state.waypoint and U().distance(actor, state.waypoint) <= 1.4 then state.waypoint = nil end
        local now = U().nowMs()
        if not state.waypoint and now >= (state.retryAt or 0) then
            state.retryAt = now + 1000
            state.waypoint = movingWaypoint(actor, target, state.rejected)
        end
        square = state.waypoint
    end
    if not square then return false, "collection_route_unavailable" end
    local route = { action = returning and "faction_collection_return" or "faction_collection_approach",
        targetSquare = square, seekOpenEscape = true }
    if SC.FactionBehavior and SC.FactionBehavior.navigationIntent then
        route = SC.FactionBehavior.navigationIntent(camp, route)
    end
    local ok, reason = navigation.request(actor, square, "walk", route)
    if not ok and type(reason) == "string" and (reason:find("path_blocked:", 1, true) == 1
        or reason:find("recovery_exhausted:", 1, true) == 1) then
        state.rejected, state.waypoint = U().squareKey(square), nil
    end
    return ok, reason
end

function Collection.validate(camp)
    local party = camp.extortionCollection
    if party == nil then return true end
    local finite = SC.StableValue.isFinite
    local function point(value)
        return type(value) == "table" and finite(value.x) and finite(value.y)
            and value.x == math.floor(value.x) and value.y == math.floor(value.y) and value.z == 0
    end
    if camp.archetype ~= "bandit_camp" or type(party) ~= "table"
        or type(party.homeId) ~= "string" or party.homeId == camp.id
        or #party.homeId < 1 or #party.homeId > 96 or not point(party.door)
        or (party.phase ~= "outbound" and party.phase ~= "returning")
        or not finite(party.startedHour) or party.startedHour < 0
        or type(party.members) ~= "table"
        or not SC.StableValue.denseArray(party.members, "$.extortionCollection.members", nil, 2, 2)
        or party.returnStartedHour ~= nil and (party.phase ~= "returning"
            or not finite(party.returnStartedHour) or party.returnStartedHour < party.startedHour) then
        return false
    end
    local keys = {}
    for _, row in ipairs(party.members) do
        if type(row) ~= "table" or type(row.key) ~= "string" or keys[row.key]
            or not SC.Factions.member(camp, row.key)
            or type(row.temporary) ~= "boolean" or row.stage ~= nil and not point(row.stage)
            or row.returned ~= nil and (row.returned ~= true or party.phase ~= "returning") then
            return false
        end
        keys[row.key] = true
    end
    return true
end

return Collection
