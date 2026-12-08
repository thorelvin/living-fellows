-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local L, R, C = SC.FactionLife, SC.FactionRumours, SC.FactionContracts
local checks, hour, now = 0, 240, 10000
local groups, records, notes = {}, {}, {}
local action = "waiting"
local stash, loaded, seen, failType = {}, false, false, nil
local target = { id = "910:919:922:931", anchor = { x = 915, y = 922, z = 0 },
    bounds = { x1 = 910, y1 = 919, x2 = 922, y2 = 931 },
    questContainer = { x = 916, y = 921, z = 0, objectIndex = 2, containerType = "counter" } }

local function check(value, message)
    checks = checks + 1
    assert(value, "check " .. tostring(checks) .. ": " .. message)
end

local function square(x, y)
    return { x = x, y = y, z = 0, isWater = y == 913 or y == 914,
        getX = function(self) return self.x end, getY = function(self) return self.y end,
        getZ = function(self) return self.z end, isSeen = function() return seen end }
end

SC.Config = { get = function() return nil end }
SC.GameplayUtil = {
    call = function(object, name, ...)
        if object and type(object[name]) == "function" then
            return object[name](object, ...), true
        end
        return nil, false
    end,
    position = function(p) return p.x, p.y, p.z end,
    gridSquare = function(x, y) return loaded and square(x, y) or nil end,
    loadedSquare = function(p)
        if p.x >= 990 and p.x <= 1010 and p.y >= 912 and p.y <= 915 then
            return square(p.x, p.y)
        end
    end,
    isSquareFree = function() return true end,
    canSee = function() return true end,
    distance = function(a, b) return math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2) end,
    nowMs = function() return now end,
    text = function(_, fallback) return fallback end,
    inventoryItems = function() return stash end,
    itemType = function(item) return item.type end,
    addItem = function(_, fullType)
        if fullType == failType then return nil, "test_injected" end
        local item = { type = fullType, modData = {} }
        stash[#stash + 1] = item
        return item
    end,
    modData = function(item) return item.modData end,
}
getGameTime = function() return { getWorldAgeHours = function() return hour end } end
SC.Factions = {
    isActiveGroup = function(group) return group.lifecycle ~= "departed" end,
    memberIsPresent = function(member) return member.alive ~= false and not member.departed end,
    list = function() return groups end,
    pollHouseSearch = function(_, options, job)
        check(options.allowSeen == false and options.purpose == "quest"
            and options.excludeHouseIds[groups[4].life.rumourCache.houseId] == true,
            "cache uses unseen quest search with other reported houses reserved")
        if not job and action == "waiting" then
            return "pending", nil, "house_searching", {}
        end
        return "complete", target
    end,
    resolveQuestContainer = function(locator)
        check(locator == target.questContainer, "the actual selected target container is used")
        if action == "replaced" then return stash, "quest_container_relocated" end
        if not loaded then return nil, "container_square_unloaded" end
        return stash
    end,
}
SC.Registry = { byId = function(id) return records[id] end }
SC.Topology = { squareIsWater = function(at) return at.isWater end }
SC.ExpeditionTargets = { mapData = {} }
SCBridge = { mappedFishingBanks = function() return "1000:955" end,
    mappedFishingBankPlausible = function() return true end }

local function addGroup(id, x, y, stance, profiles)
    local actor = { x = x, y = y, z = 0 }
    local group = { id = id, name = id, archetype = "barricaded_household",
        standing = stance, lifecycle = "settled", house = { anchor = actor },
        members = { { key = id .. ":member", actorId = id, role = "leader" } },
        life = profiles }
    records[id] = { actor = actor }
    groups[#groups + 1] = group
    L.initialize(group)
    return group, actor
end

local legacy = { id = "old", x = 1010, y = 921, z = 0, shared = true, kind = "horde" }
local bogus = { id = "random", x = 1004, y = 919, z = 0, shared = false, kind = "horde" }
local home, actor = addGroup("Marsh household", 1000, 920, "Trusted", { rumours = { legacy, bogus } })
addGroup("Nearest hostile", 1001, 920, "Hostile")
local other = addGroup("Real household", 1028, 920, "Tolerated")
local departed = addGroup("Abandoned household", 999, 920, "Trusted")
departed.lifecycle = "departed"
departed.life.rumourCache = { houseId = "already-marked" }
local player = { x = 1000, y = 921, z = 0 }

local allowNote = true
L.addMapAnnotation = function(text, x, y)
    if not allowNote then return false, "world_map_symbol_add_failed" end
    notes[#notes + 1] = { text = text, x = x, y = y }
    return true
end

check(legacy.source == "legacy" and bogus.source == "legacy", "old reports are labelled legacy")
check(R.pendingCount(home, hour) == 1 and not R.recentSighting(home, hour),
    "no fabricated horde or inactive household counts as evidence")
allowNote = false
check(not L.shareRumour(home, player) and #home.life.rumours == 2,
    "failed annotations leave the report available for retry")
allowNote = true
check(L.shareRumour(home, player), "a living nearby household is reportable")
local first = home.life.rumours[3]
check(first.source == "household" and first.sourceId == other.id and first.sourceX == 1028
    and first.uncertaintyRadius >= 8 and first.uncertaintyRadius <= 20,
    "household source and displaced map tile are distinct")
check(notes[1].text:find("day 10", 1, true)
    and notes[1].text:find("meters from Marsh household", 1, true)
    and not notes[1].text:find("[LF]", 1, true), "plain date and distance")
check(legacy.x == 1010 and legacy.y == 921 and bogus.shared == false, "historical positions untouched")

local _, reason = L.shareRumour(home, player)
check(reason == "rumour_search_pending" and home.life.rumourCache == nil and #notes == 1,
    "the talk action performs no world searches or materialization")
R.pulseGroup(home, player, hour, now)
check(home.life.rumourCache and #stash == 0
    and home.life.rumourWater and home.life.rumourWater.y == 913,
    "a real water square is confirmed with the existing fishing finder")
R.pulseGroup(home, player, hour, now + 350)
local cache = home.life.rumourCache
check(cache.preparation == "ready" and #stash == 0 and L.validate(home),
    "an unloaded house stores a valid locator without seeding or sharing")
check(L.shareRumour(home, player) and home.life.rumours[4].source == "water"
    and home.life.rumours[4].sourceY == 913, "the water report records water, not a guessed bank")

loaded, failType = true, "Base.WaterBottle"
R.pulseGroup(home, player, hour, now + 700)
check(#stash == 1 and #cache.progress.spawn.slots == 1 and L.validate(home),
    "partial seeding stores exact successful progress")
local firstItem = table.remove(stash, 1)
R.reset()
failType = nil
R.pulseGroup(home, { x = 925, y = 924, z = 0 }, hour, now + 3000)
check(#stash == 2 and stash[1].type == "Base.WaterBottle" and stash[2].type == "Base.Bandage"
    and #cache.progress.spawn.slots == 3 and cache.progress.spawn.state == "spawned",
    "restored materialization completes missing slots without duplicating taken loot")
check(firstItem.modData.LF_RumourCacheId == cache.id
    and firstItem.modData.LF_RumourCacheSlot == 1 and not firstItem.modData.LF_QuestItem,
    "regular loot carries only its one-time cache identity")
check(L.shareRumour(home, player) and home.life.rumours[5].source == "house"
    and home.life.rumours[5].sourceId == target.id,
    "stocked-house note uses the native search result after physical seeding")
stash = {}
R.reset()
R.pulseGroup(home, player, hour, now)
check(#stash == 0, "emptying a completed cache never restocks")

local function sighting(size)
    local threats = {}
    for i = 1, size do
        threats[i] = { actor = {}, visible = true, x = 1002, y = 922, z = 0 }
    end
    return { actor = actor, origin = actor, valid = true, time = now,
        threats = threats, threatCount = size }
end

local snapshot = sighting(8)
snapshot.time = now - 2000
R.observe(home, actor, snapshot)
check(not R.recentSighting(home, hour), "stale snapshots do not create reports")
snapshot = sighting(8)
snapshot.threats[8].actor = snapshot.threats[7].actor
R.observe(home, actor, snapshot)
check(not R.recentSighting(home, hour), "a duplicate contact cannot inflate the horde count")
now = now + 3000
snapshot = sighting(9)
snapshot.threats[8].visible = false
snapshot.threats[9].x = 1039
R.observe(home, actor, snapshot)
check(not R.recentSighting(home, hour), "hidden and far contacts do not qualify")
now = now + 3000
R.observe(home, actor, sighting(36))
check(R.recentSighting(home, hour).count == 24, "confirmed sightings are bounded")
check(L.shareRumour(home, player)
    and home.life.rumours[6].source == "sighting"
    and home.life.rumours[6].observedCount == 24
    and home.life.rumours[6].reportedDay == 10, "only observed zombies are marked")
hour = hour + 49
check(not R.recentSighting(home, hour) and #notes == 4 and legacy.x == 1010,
    "sightings age without moving historic notes")
check(L.validate(home), "completed rumour record revalidates")
cache.progress.spawn.slots[4] = true
check(not L.validate(home), "invalid supply receipt is rejected")
cache.progress.spawn.slots[4] = nil
check(L.validate(home), "normal saved receipt validates")

local partial = { id = cache.id, kind = cache.kind, preparation = "ready",
    houseId = cache.houseId, target = cache.target, targetBounds = cache.targetBounds,
    container = cache.container, questItem = cache.questItem,
    progress = { spawn = { state = "pending", slots = { true } } } }
action = "replaced"
check(not C.prepareRumourCache(home, partial, player, {}) and #stash == 0
    and partial.progress.spawn.state == "closed" and C.validateRumourCache(partial),
    "replacing a partially seeded container closes its receipt without a second cache")
action = "waiting"
check(not C.prepareRumourCache(home, partial, player, {}) and #stash == 0,
    "a lost partial receipt cannot spawn in a different container")

local possible = SC.Fishing.bankNearPoint({ x = 1000, y = 955 }, { x = 1000, y = 955 }, 120)
local confirmed = SC.Fishing.bankNearPoint({ x = 1000, y = 955 }, { x = 1000, y = 955 }, 120, nil, true)
check(possible and possible.knowledge == "map_water_unconfirmed" and not confirmed,
    "rumours omit fishing map leads without loaded native water")

-- A house with no water in reach and no free house to point at says so once
-- its lookups come back empty, instead of promising another minute forever.
local dry = addGroup("Dry household", 5000, 5000, "Trusted")
local dryPlayer = { x = 5000, y = 5001, z = 0 }
local _, dryReason = L.shareRumour(dry, dryPlayer)
check(dryReason == "rumour_search_pending", "the first ask starts the lookups")
R.pulseGroup(dry, dryPlayer, hour, now)
R.pulseGroup(dry, dryPlayer, hour, now + 350)
check(not dry.life.rumourWater and dry.life.rumourCache.preparation == "pending",
    "no water in reach and the only house is already reported")
now = now + 61000
_, dryReason = L.shareRumour(dry, dryPlayer)
check(dryReason == "no_unshared_rumours" and R.pendingCount(dry, hour) == 0,
    "an empty lookup is not promised again a minute later")
hour = hour + 6
now = now + 61000
_, dryReason = L.shareRumour(dry, dryPlayer)
check(dryReason == "rumour_search_pending", "a fresh house search runs a few hours later")

print("HOUSEHOLD_RUMOURS_PASS checks=" .. tostring(checks))
