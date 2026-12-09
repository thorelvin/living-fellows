-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Factions, Collection = SC.Factions, SC.FactionCollection
local checks, clock, occupied = 0, 240, 14
local live, tiles, houses, spawned, removed = {}, {}, {}, {}, {}
local seen, nativeSeen, barrier, cargoDropped = false, false, false, false
local latestRoute
local player = { x = 100, y = 100, z = 0, getPlayerNum = function() return 0 end }
local building = {}
local roomDoor = { __class = "IsoDoor", getNorth = function() return true end }

local function check(okay, reason)
    checks = checks + 1
    assert(okay, "check " .. checks .. " failed: " .. reason)
end

function getGameTime()
    return { getWorldAgeHours = function() return clock end }
end

local function square(x, y, z)
    local key = tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z or 0)
    if not tiles[key] then
        tiles[key] = { x = x, y = y, z = z or 0, key = key,
            isOutside = function(self) return self.building == nil end,
            getBuilding = function(self) return self.building end,
            isCanSee = function() return nativeSeen end,
            getObjects = function(self) return self.objects or {} end }
    end
    return tiles[key]
end

local function distance(a, b)
    return math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2 + (a.z - b.z)^2 * 9)
end

SC.GameplayUtil = {
    nowMs = function() return clock * 3600000 end,
    position = function(value) if value then return value.x, value.y, value.z end end,
    gridSquare = square,
    loadedSquare = function(value) if value then return square(value.x, value.y, value.z) end end,
    squareKey = function(value) return square(value.x, value.y, value.z).key end,
    distance = distance,
    sameFloor = function(a, b) return a.z == b.z end,
    isDead = function(actor) return actor.dead == true end,
    isSquareFree = function(tile) return tile and not tile.blocked end,
    isClearActorSpawnSquare = function(tile) return tile and not tile.blocked and tile:isOutside() end,
    directInteractionAccess = function(actor, tile)
        return not barrier and distance(actor, tile) <= 1.2
    end,
    canSee = function() return seen end,
    call = function(value, key, ...)
        if value and type(value[key]) == "function" then return value[key](value, ...), true end
        return nil, false
    end,
    stop = function() return true end,
}
SC.Config = { get = function(key) if key == "maxCompanions" then return 16 end end }
SC.Registry = {
    living = function()
        local list = {}
        for index = 1, occupied do list[index] = index end
        return list
    end,
    byId = function(id) return live[id] end,
}
SC.Navigation = { request = function(_, tile, mode, route)
    latestRoute = { tile = tile, mode = mode, action = route.action }
    return true, "path_requested"
end }

local home = { id = "oak", archetype = "barricaded_household", lifecycle = "settled",
    house = { anchor = { x = 104, y = 105, z = 0 },
        openings = { { kind = "door", x = 104, y = 104, z = 0, objectIndex = 0 } } } }
square(104, 105, 0).building = building
square(104, 104, 0).building, square(104, 104, 0).objects = building, { roomDoor }
local camp = { id = "pine", archetype = "bandit_camp", lifecycle = "settled",
    bandit = { engagement = "unaware" }, house = { anchor = { x = 149, y = 103, z = 0 } },
    members = {
        { key = "one", actorId = "sc-one", hibernated = true, snapshot = { id = "sc-one" } },
        { key = "two", actorId = "sc-two", hibernated = true, snapshot = { id = "sc-two" } },
        { key = "other", actorId = "sc-other", hibernated = true, snapshot = { id = "sc-other" } },
    },
}
houses[home.id], houses[camp.id] = home, camp
Factions.group = function(id) return houses[id] end

check(Factions.collectionDoor(home).y == 103, "real outside of a north-facing closed doorway")
square(104, 104, 0).building = nil
square(104, 103, 0).building = building
check(Factions.collectionDoor(home).y == 104, "door sprite on outside still picks correct side")
square(104, 104, 0).building, square(104, 103, 0).building = building, nil

occupied = 15
local success, reason = Collection.start(home, camp, player)
check(not success and reason == "collection_actor_cap" and not camp.extortionCollection,
    "two wake slots must fit the actor cap")
occupied = 14
nativeSeen = true
success, reason = Collection.start(home, camp, player)
check(not success and reason == "collection_unseen_stage_unavailable",
    "rejects a native-visible square independently of raycast")
nativeSeen = false
camp.members[2].surrendered, camp.members[3].banditLeaving = true, true
success, reason = Collection.start(home, camp, player)
check(not success and reason == "collection_two_fighters_unavailable",
    "surrendered and departing members cannot collect")
camp.members[2].surrendered, camp.members[3].banditLeaving = nil, nil
camp.bandit.drop = { settled = false }
check(not Collection.start(home, camp, player), "existing unpaid floor toll keeps its collector")
camp.bandit.drop = nil
player.x = 40
check(not Collection.start(home, camp, player), "outside witness range cannot stage an actor")
player.x = 100
check(Collection.start(home, camp, player) and Collection.validate(camp), "two collectors have a valid saved roster")
local party = camp.extortionCollection
check(Collection.includes(camp, camp.members[1]) and Collection.includes(camp, camp.members[2])
    and not Collection.includes(camp, camp.members[3]), "third fighter stays in camp")
check(Collection.meetingPoint(home, camp) == party.door, "meeting uses the validated exterior doorway")
check(party.members[1].stage.x ~= party.members[2].stage.x
    or party.members[1].stage.y ~= party.members[2].stage.y, "the two stage positions differ")
local goodKey = party.members[2].key
party.members[2].key = party.members[1].key
check(not Collection.validate(camp), "duplicate actor slots fail saved validation")
party.members[2].key = goodKey

Factions.wakeCollector = function(group, member, tile, witness)
    check(Collection.mayWake(group, member, tile, witness), "every spawn uses its exact unseen saved stage")
    spawned[#spawned + 1] = { member = member, id = member.snapshot.id,
        x = tile.x, y = tile.y, z = tile.z }
    member.waking, member.spawnQueued = true, true
    return true
end
Factions.hibernateCollector = function(group, member)
    check(Collection.includes(group, member) and live[member.actorId] ~= nil,
        "return snapshots the exact selected collector")
    removed[#removed + 1] = member.actorId
    member.hibernated = true
    live[member.actorId] = nil
    return true
end
home.extortion = { campId = camp.id, stage = "travelling" }
check(Collection.update(home, camp, player) == "pending" and #spawned == 2, "two and only two staged native wake requests")
check(Collection.update(home, camp, player) == "pending" and #spawned == 2, "retries do not duplicate queued wakes")
local firstStage = assert(SC.GameplayUtil.loadedSquare(party.members[1].stage))
firstStage.blocked = true
check(not Collection.mayWake(camp, camp.members[1], firstStage, player)
    and Collection.mayWake(camp, camp.members[1], firstStage, player, true),
    "an issued native ticket rechecks sight without rejecting its own provisional body")
nativeSeen = true
check(not Collection.mayWake(camp, camp.members[1], firstStage, player, true),
    "a stage revealed mid-spawn cancels even after requesting native creation")
firstStage.blocked, nativeSeen = false, false
for index, work in ipairs(spawned) do
    live[work.id] = { actor = { x = work.x, y = work.y, z = work.z, id = work.id } }
    work.member.waking, work.member.spawnQueued, work.member.hibernated = false, false, false
    if index == 1 then
        local actor = live[work.id].actor
        local intent = Collection.intentFor(camp, work.member)
        local waiting, why = Collection.updateActor(actor, player, camp, intent)
        check(waiting and why == "collection_waiting_for_partner" and not latestRoute,
            "first collector waits for their exact partner before approaching")
    end
end
camp.extortionCollection = assert(SC.StableValue.copyStrict(party))
check(Collection.validate(camp) and Collection.update(home, camp, player) == "pending"
    and #spawned == 2, "save and reload retain exact already-woken identities")
party = camp.extortionCollection
local first, member = Collection.actor(camp, 1)
check(first.id == "sc-one" and member == camp.members[1], "settlement binds the exact actor and owning member")
local intent = Collection.intentFor(camp, member)
check(intent.mode == "collection_approach" and Collection.updateActor(first, player, camp, intent)
    and latestRoute.mode == "walk" and latestRoute.tile.y == party.door.y,
    "collectors walk through normal navigation to the door")
local second = Collection.actor(camp, 2)
first.x, first.y, second.x, second.y = party.door.x, party.door.y, party.door.x + 1, party.door.y
barrier = true
check(Collection.update(home, camp, player) == "pending", "distance through a fence is insufficient")
barrier = false
check(Collection.update(home, camp, player) == "arrived", "both exact actors can reach the actual doorstep")
camp.bandit.engagement = "attacking"
check(not Collection.intentFor(camp, member),
    "existing angry camp behavior interrupts dedicated collector movement")
camp.bandit.engagement = "unaware"
check(Collection.finish(home, camp), "start physical departure after handover")
check(Collection.intentFor(camp, member).mode == "collection_return", "same carrier now heads home")
local locator = { x = 149, y = 103, z = 0 }
camp.bandit.stash = { locator = locator, cargo = { { memberKey = member.key } } }
SC.BanditToll = {
    intent = function(actor)
        if actor == first then return { mode = "bandit_store_toll" } end
    end,
    update = function()
        cargoDropped = true
        camp.bandit.stash.cargo = {}
        return true
    end,
}
first.x, first.y = locator.x, locator.y
seen = true
second.x, second.y = 122, 110
check(Collection.pulseCamp(camp, player) == "pending" and #removed == 1,
    "temporary departing escort hibernates only by the safe lifecycle path")
check(Collection.updateActor(first, player, camp, Collection.intentFor(camp, member)) and cargoDropped,
    "arriving exact collector stores its original cargo before party completion")
check(Collection.pulseCamp(camp, player) == "returned" and camp.extortionCollection == nil
    and live["sc-one"] ~= nil, "return records release ordinary camp ownership after stash intake")

-- A collector who was awake when the collection began has no out-of-sight
-- retirement. If it is still on the road after the outbound limit, it goes
-- back to ordinary camp life, so one stuck walker cannot hold the camp.
live["sc-two"] = { actor = { x = 120, y = 104, z = 0, id = "sc-two" } }
camp.members[2].hibernated = false
camp.extortionCollection = { homeId = home.id, door = { x = 104, y = 103, z = 0 },
    phase = "returning", startedHour = clock, returnStartedHour = clock,
    members = { { key = "one", temporary = false, returned = true }, { key = "two", temporary = false } } }
check(Collection.validate(camp), "a collector walking home is a valid saved party")
clock = clock + 3.9
check(Collection.pulseCamp(camp, player) == "pending" and Collection.includes(camp, camp.members[2])
    and Collection.intentFor(camp, camp.members[2]).mode == "collection_return",
    "a collector still on the road keeps its duty within the limit")
clock = clock + 0.1
check(Collection.pulseCamp(camp, player) == "returned" and camp.extortionCollection == nil
    and live["sc-two"] ~= nil and not Collection.intentFor(camp, camp.members[2]),
    "after four hours on the road the collector rejoins ordinary camp life")
check(Collection.start(home, camp, player) and camp.extortionCollection.phase == "outbound",
    "the freed camp can collect again")

SC_TEST_REPORT = "FACTION_COLLECTION_PASS checks=" .. checks
