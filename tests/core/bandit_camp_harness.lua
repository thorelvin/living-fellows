-- SPDX-License-Identifier: MIT

-- Production owns camp creation, orders, placement, persistence and expiry.
-- The fixture supplies a small world, a clock, and observable actor actions.
local SC = LivingFellows
local Factions, Behavior = SC.Factions, SC.FactionBehavior
local checks, moves, barks, receipts = 0, {}, {}, {}
local records, tiles = {}, {}
local actorSerial, worldHour, randomOverride = 0, 251, nil
local player = { id = "player", x = 100, y = 100, z = 0 }
local calm = { threatCount = 0 }

local function check(condition, message)
    checks = checks + 1
    assert(condition, "bandit camp check " .. checks .. ": " .. message)
end

local function distance(a, b)
    return math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2)
end

local function tile(x, y, z)
    if z ~= 0 then return nil end
    local key = x .. ":" .. y
    if not tiles[key] then
        local square = { x = x, y = y, z = z, objects = {} }
        function square:getBuilding() return self.building end
        function square:getObjects() return self.objects end
        tiles[key] = square
    end
    return tiles[key]
end

local function at(subject)
    return tile(subject.x, subject.y, subject.z)
end

local function buildCandidate()
    local bounds = {}
    function bounds:getX() return 58 end
    function bounds:getX2() return 60 end
    function bounds:getY() return 136 end
    function bounds:getY2() return 138 end
    local house = { getDef = function() return bounds end }
    for x = 58, 60 do
        for y = 136, 138 do tile(x, y, 0).building = house end
    end
    local window = { __class = "IsoWindow", x = 59, y = 136, z = 0,
        getNorth = function() return true end }
    tile(59, 136, 0).objects[1] = window
    return window
end

local function inventory()
    local contents = { items = {} }
    function contents:AddItem(kind)
        local item = { kind = kind }
        self.items[#self.items + 1] = item
        return item
    end
    function contents:getFirstTypeRecurse(kind)
        for _, item in ipairs(self.items) do
            if item.kind == "Base." .. kind then return item end
        end
    end
    function contents:getFirstTagEvalRecurse(tag)
        if tag == ItemTag.HAMMER then return self:getFirstTypeRecurse("Hammer") end
    end
    function contents:getSomeTypeRecurse(kind)
        local result = {}
        for _, item in ipairs(self.items) do
            if item.kind == "Base." .. kind then result[#result + 1] = item end
        end
        return result
    end
    return contents
end

function getPlayer() return player end
function getSpecificPlayer(index) if index == 0 then return player end end
function getGameTime()
    return {
        getWorldAgeHours = function() return worldHour end,
        getTimeOfDay = function() return worldHour % 24 end,
    }
end
function ZombRand(maximum)
    if randomOverride ~= nil then return randomOverride end
    if maximum == 2 then return 1 end
    return 0
end

ItemTag = { HAMMER = "fixture-hammer-tag" }
ISTimedActionQueue = {
    getTimedActionQueue = function() return { queue = {} } end,
    add = function() error("native queue must remain untouched without a hammer") end,
}
ISBarricadeAction = {
    new = function() error("native action must not be constructed without a hammer") end,
}

SC.Registry = {
    byId = function(id) return records[id] end,
    isValidId = function(id) return type(id) == "string" and id:match("^bandit%-fixture%-") ~= nil end,
    snapshot = function()
        local rows = {}
        for _, record in pairs(records) do rows[#rows + 1] = record end
        return rows
    end,
}
SC.Registry.living = SC.Registry.snapshot
SC.Actor = {
    checkBridge = function() return true, "ready" end,
    remove = function(actor)
        records[actor.id] = nil
        return true
    end,
    beginSpawn = function(square, profile) return { square = square, profile = profile } end,
    pollSpawn = function(ticket)
        actorSerial = actorSerial + 1
        local square = ticket.square
        local actor = { id = "bandit-fixture-" .. actorSerial,
            x = square.x, y = square.y, z = square.z, inventory = inventory() }
        function actor:getInventory() return self.inventory end
        function actor:getPrimaryHandItem() return nil end
        local record = { actor = actor, id = actor.id, runtime = {} }
        assert(ticket.profile.initialize(actor, record))
        records[actor.id] = record
        return actor
    end,
}

SC.Persistence = {
    captureRecord = function(record) return { id = record.id } end,
}

SC.GameplayUtil = {
    config = SC.Config.get,
    nowMs = function() return SC_TEST_CLOCK end,
    call = function(object, name, ...)
        if not object or type(object[name]) ~= "function" then return nil, false end
        return object[name](object, ...), true
    end,
    position = function(value) if value then return value.x, value.y, value.z end end,
    gridSquare = tile,
    squareOf = at,
    loadedSquare = at,
    distance = distance,
    sameFloor = function(a, b) return a.z == b.z end,
    canSee = function(_, other) return other.hidden ~= true end,
    stableHash = function(value)
        local hash = 0
        for index = 1, #value do hash = (hash * 31 + value:byte(index)) % 100003 end
        return hash
    end,
    copyShallow = function(value)
        local copy = {}
        for key, field in pairs(value) do copy[key] = field end
        return copy
    end,
    idOf = function(actor) return actor and actor.id end,
    isValidActor = function(actor) return actor ~= nil end,
    isSquareFree = function(square) return square ~= nil end,
    isSafeSpawnSquare = function(square) return square ~= nil end,
    isClearActorSpawnSquare = function(square) return square ~= nil end,
    isDead = function() return false end,
    nativeHealth = function(actor) return actor and actor.health or 100 end,
    isStayWithMeNpc = function() return false end,
    isALifeNpc = function() return false end,
    isAddonNpc = function() return false end,
    stop = function() return true end,
    move = function(actor, _, intent)
        moves[#moves + 1] = intent
        if intent.action == "barricade" then
            return SC.NativeActions._startBarricadeForTests(actor, intent, { directNative = true })
        end
        return true, intent.action
    end,
}
SC.provideRole("companionSpeech", "Dialogue")
SC.Dialogue = { say = function(_, topic) barks[#barks + 1] = topic return true end }
SC.Navigation = {
    request = function(_, _, _, intent)
        moves[#moves + 1] = intent
        return true, intent.action
    end,
    interactionTargets = function(_, target) return { at(target) } end,
    requestAny = function(_, _, _, intent)
        moves[#moves + 1] = intent
        return true, intent.action
    end,
}

local function reset()
    Factions.reset()
    Behavior.reset()
    records, tiles, moves, barks = {}, {}, {}, {}
    SC.BaseLife = nil
    SC.Config.refreshSandbox({})
    actorSerial, worldHour, SC_TEST_CLOCK = 0, 251, 1000
    player.x, player.y, player.z, player.hidden = 100, 100, 0, nil
    player.isAiming = function() return false end
    return buildCandidate()
end

local function camp()
    local ok, groupId = Factions.banditProductionPulse(player)
    check(ok, "ordinary production search found the eligible loaded camp: " .. tostring(groupId))
    local group = assert(Factions.group(groupId))
    for _ = 1, 6 do Factions.pulse(player) end
    check(Factions.presentCount(groupId) == 2 and group.bandit.threatTier == "melee",
        "production seeded two live early bandits")
    return group, records[group.members[1].actorId].actor, records[group.members[2].actorId].actor
end

do
    reset()
    local group, leader, watch = camp()
    check(group.lifecycle == "settled" and #group.jobs == 0,
        "new bandit camp starts without household barricade jobs")
    for _, actor in ipairs({ leader, watch }) do
        local kit = actor:getInventory()
        check(#kit.items > 0 and not kit:getFirstTypeRecurse("Hammer")
                and not kit:getFirstTypeRecurse("Plank") and not kit:getFirstTypeRecurse("Nails"),
            "production bandit kit and absence of fortification kit are preserved")
    end
    worldHour = group.bandit.nextPatrolHour + 1
    check(Behavior.intentFor(watch, player, calm).mode == "bandit_patrol"
            and group.bandit.patrolMemberKey == group.members[2].key,
        "bandits patrol without first needing a zombie contact")
    for cycle = 1, 3 do
        SC_TEST_CLOCK = 1000 + (cycle - 1) * 9000
        check(Behavior.intentFor(watch, player, { threatCount = 1 }).mode == "zombie_defense"
                and group.lifecycle == "hostile" and #group.jobs == 0,
            "sustained zombie contact switches to defense without queueing emergency work")
    end
    SC_TEST_CLOCK = SC_TEST_CLOCK + 31000
    Behavior.intentFor(watch, player, calm)
    check(#group.jobs == 0, "clearing a camp threat does not generate reopening work")
    receipts[#receipts + 1] = "BANDIT_CAMP_BEHAVIOR_PASS default_jobs=0 patrol_without_contact=true emergency_jobs=0"
end

do
    reset()
    local group, leader = camp()
    local id = group.id
    local document = assert(Factions.export())
    local legacy = document.groups[id]
    legacy.lifecycle = "fortifying"
    legacy.bandit.createdHour = nil
    legacy.jobs = {
        { kind = "barricade", status = "active", assignedId = leader.id },
        { kind = "barricade", phase = "emergency_seal", status = "open" },
        { kind = "remove_barricade", phase = "emergency_reopen", status = "blocked" },
    }
    local restored, reason = Factions.restore(document)
    check(restored, "legacy camp restores successfully: " .. tostring(reason))
    group = Factions.group(id)
    check(group.lifecycle == "settled" and #group.jobs == 0 and #legacy.jobs == 3,
        "restore cancels all legacy bandit work on the private copy")
    check(group.members[1].actorId == leader.id and Factions.presentCount(id) == 2,
        "restore leaves camp membership and live actor identity intact")

    reset()
    player.x, player.y = 85, 113
    local ok, householdId = Factions.productionPulse(player)
    check(ok, "production household can use the same candidate house: " .. tostring(householdId))
    for _ = 1, 6 do Factions.pulse(player) end
    local household = Factions.group(householdId)
    local member = records[household.members[1].actorId].actor
    check(#household.jobs == 2, "households still receive barricade jobs")
    Behavior.intentFor(member, player, { threatCount = 1 })
    SC_TEST_CLOCK = SC_TEST_CLOCK + 8000
    Behavior.intentFor(member, player, { threatCount = 1 })
    check(#household.jobs == 3 and household.jobs[3].phase == "emergency_seal",
        "the same sustained threat creates an emergency seal for a household")
    receipts[#receipts + 1] = "BANDIT_CAMP_MIGRATION_PASS cancelled=3 preserved_members=2 household_emergency=true"
end

do
    reset()
    local group, leader = camp()
    local previousToll = SC.BanditToll
    SC.BanditToll = {
        quote = function() return { label = "canned beans", items = { { id = "beans" } } } end,
        intent = function() return nil end,
    }
    player.y = leader.y
    local function tick(elapsed, separation, mode)
        SC_TEST_CLOCK = 1000 + elapsed
        player.x = leader.x + separation
        local intent = assert(Behavior.intentFor(leader, player, calm))
        check(intent.mode == mode, "the faction picks the right human-facing behavior")
        local ok = Behavior.update(leader, player, {}, intent)
        check(ok, "faction behavior accepted the scoped human-facing action")
        return moves[#moves].action
    end
    check(tick(0, 9, "bandit_parley") == "face_alert"
            and group.bandit.engagement == "challenging" and barks[1] == "faction.bandit.challenge",
        "first sight starts the challenge")
    check(tick(2999, 11, "bandit_parley") == "face_alert" and group.bandit.engagement == "challenging",
        "the bandit holds for the full three seconds while an unarmed player walks away")
    check(tick(3000, 12, "bandit_parley") == "bandit_toll_approach"
            and group.bandit.engagement == "challenging",
        "a bandit at twelve metres walks to demand range without attacking")
    check(tick(3100, 8, "bandit_parley") == "face_alert"
            and group.bandit.engagement == "demanding" and barks[2] == "faction.bandit.demand",
        "the leader names the toll only within demand distance")
    check(tick(23099, 8, "bandit_parley") == "face_alert" and group.bandit.engagement == "demanding",
        "the player gets all twenty seconds to choose")
    check(tick(23100, 8, "bandit_human") == "faction_defend_territory"
            and group.bandit.engagement == "attacking" and barks[3] == "faction.bandit.refused",
        "the expired toll starts the native fight")
    SC.BanditToll = previousToll
    receipts[#receipts + 1] = "BANDIT_CAMP_ENCOUNTER_PASS challenge_ms=3000 toll_ms=20000 armed_hold=true"
end

local function oddball(x, claimedHouse)
    local point = { x = x, y = 140, z = 0 }
    return assert(Factions.createOddballGroup({
        kind = "resident", anchor = point, spawn = point,
        house = claimedHouse or {
            id = "authored-strange-folk-house-" .. x, anchor = point, interior = { point },
            bounds = { x1 = x - 1, x2 = x + 1, y1 = 139, y2 = 141, z = 0 },
            openings = {},
        },
    }, {
        id = "bandit-proof-strange-folk", name = "Fixture Strange Folk",
        archetype = "oddball_resident",
        identity = { forename = "Test", surname = "Resident", gender = "male", outfit = "Survivalist" },
    }, false))
end

do
    reset()
    local resident = oddball(150)
    check(resident.oddball ~= nil and resident.lifecycle == "settled" and Factions.count("bandit_camp") == 0,
        "the sole pre-existing group is genuine Strange Folk with a distinct house")
    local group = camp()
    check(group.house.anchor.x == 59 and group.house.anchor.y == 137,
        "Strange Folk 91 tiles away no longer blocks the camp")

    reset()
    local sameHouse = assert(Factions.oddballHouseAt(tile(59, 136, 0), player, false))
    oddball(59, sameHouse)
    local ok, reason = Factions.banditProductionPulse(player)
    check(not ok and reason == "no_valid_loaded_house:house_claimed_by_faction",
        "Strange Folk in the exact house still blocks the camp")
    local rerolled, rerollReason = Factions.banditProductionPulse(player)
    check(not rerolled and rerollReason == "bandit_daily_roll_already_made",
        "the exact-house rejection spends the day's production roll")

    local conflicts = Factions._conflictsWithExistingForTests
    local function spacedFrom(existing, candidate, limit)
        local origin = existing.house.anchor
        local probe = { id = "test-different-house", anchor = { x = origin.x + limit - 1, y = origin.y } }
        check(conflicts(probe, nil, candidate), "a different house inside " .. limit .. " tiles is rejected")
        probe.anchor.x = origin.x + limit
        check(not conflicts(probe, nil, candidate), "a different house at exactly " .. limit .. " tiles is eligible")
    end
    reset()
    group = camp()
    spacedFrom(group, "bandit_camp", 300)
    spacedFrom(group, "barricaded_household", 100)

    reset()
    player.x, player.y = 85, 113
    local created, id = Factions.productionPulse(player)
    check(created, "fixture can place a production household: " .. tostring(id))
    local household = Factions.group(id)
    spacedFrom(household, "bandit_camp", 100)
    spacedFrom(household, "barricaded_household", 120)
    receipts[#receipts + 1] = "BANDIT_CAMP_SPACING_PASS exact_house_claim=true household=120 mixed=100 bandit=300"
end

do
    reset()
    SC.BaseLife = { active = function() return { core = { x = 100, y = 100, z = 0 } } end }
    player.x = 250
    local group = camp()
    check(group.house.anchor.x == 59, "within exactly 150 tiles, bandits search from the active camp")

    reset()
    SC.BaseLife = { active = function() return { core = { x = 85, y = 113, z = 0 } } end }
    player.x, player.y = 235, 113
    local created, reason = Factions.productionPulse(player)
    check(created, "households also use the active camp at exactly 150 tiles: " .. tostring(reason))

    reset()
    SC.BaseLife = { active = function() return { core = { x = 251, y = 100, z = 0 } } end }
    group = camp()
    check(group.house.anchor.x == 59, "151 tiles from camp, production falls back to the player")

    reset()
    SC.BaseLife = { active = function() return { core = { x = "invalid", y = 100, z = 0 } } end }
    group = camp()
    check(group.house.anchor.x == 59, "invalid camp coordinates safely fall back to the player")

    reset()
    check(SC.Config.get("banditFactionDailySpawnChancePercent") == 10,
        "worlds without a stored override receive the new ten percent chance")
    SC.Config.refreshSandbox({ LivingFellows = { BanditCampDailyChance = 4 } })
    check(SC.Config.get("banditFactionDailySpawnChancePercent") == 4,
        "an old world's explicit four percent override survives")
    randomOverride = 4
    local spawned, reason = Factions.banditProductionPulse(player)
    randomOverride = nil
    check(not spawned and reason == "bandit_daily_roll_missed", "the actual daily roll still uses the saved four percent")
    receipts[#receipts + 1] = "BANDIT_CAMP_ORIGIN_PASS camp_distance=150 player_distance=151 default_chance=10 saved_chance=4"
end

do
    reset()
    local group, leader, watch = camp()
    player.x, leader.hidden = 300, true
    worldHour = group.bandit.createdHour + 7 * 24 - 0.01
    Factions.pulse(player)
    check(Factions.retainsActor(leader.id) and Factions.isActiveGroup(group)
            and records[watch.id] ~= nil,
        "existing hibernation holds the hidden member while a visible bandit stays live")
    worldHour = group.bandit.createdHour + 7 * 24
    Factions.pulse(player)
    check(Factions.count("bandit_camp") == 1 and Factions.retainsActor(leader.id),
        "seven days alone does not disperse a camp with a loaded member")
    watch.hidden = true
    Factions.pulse(player)
    check(group.lifecycle == "dispersed" and not Factions.isActiveGroup(group)
            and Factions.count("bandit_camp") == 0 and Factions.presentCount(group.id) == 0,
        "the camp disperses when the last member successfully hibernates")
    check(not Factions.retainsActor(leader.id) and not Factions.retainsActor(watch.id)
            and group.members[1].snapshot == nil and group.members[2].snapshot == nil,
        "retired camp drops both snapshots and actor claims")
    check(Factions.atPosition(group.house.anchor) == nil and #Factions.list(false) == 0
            and not Factions.markDiscovered(group.id),
        "the dispersed camp claims no house and cannot be discovered")
    local document = assert(Factions.export())
    local restored, reason = Factions.restore(document)
    check(restored and Factions.group(group.id).lifecycle == "dispersed",
        "the terminal camp state reloads: " .. tostring(reason))
    player.x = 100
    local rolled, cooldown = Factions.banditProductionPulse(player)
    check(not rolled and cooldown == "bandit_spawn_cooldown",
        "dispersal and reload preserve the original ten-day cooldown")
    worldHour = group.bandit.createdHour + 10 * 24
    local replaced, newId = Factions.banditProductionPulse(player)
    check(replaced and newId ~= group.id and Factions.group(newId).house.id == group.house.id,
        "the old camp's slot and exact house are eligible again after the cooldown")

    reset()
    group, leader, watch = camp()
    player.x, leader.hidden, watch.hidden = 300, true, true
    worldHour = group.bandit.createdHour + 7 * 24 - 0.01
    Factions.pulse(player)
    check(Factions.retainsActor(leader.id) and Factions.retainsActor(watch.id),
        "even a fully hibernated, undiscovered camp stays before seven complete days")
    Factions.markDiscovered(group.id)
    worldHour = group.bandit.createdHour + 15 * 24
    Factions.pulse(player)
    check(Factions.isActiveGroup(group) and Factions.retainsActor(leader.id)
            and Factions.retainsActor(watch.id),
        "discovering the camp makes it permanent even after both bandits hibernate")
    receipts[#receipts + 1] = "BANDIT_CAMP_EXPIRY_PASS days=7 loaded_wait=true discovered_permanent=true cooldown=10"
end

do
    local tier = Factions._banditTierForDayForTests
    local size = Factions._banditMemberCountForTests
    local function expectTier(day, draw, name, armed, forced)
        randomOverride = draw
        local actual, hasWeapon = tier(day, forced)
        check(actual == name and hasWeapon == armed, "tier and armed boundary at day " .. day .. " draw " .. draw)
    end
    expectTier(13, 0, "melee", false)
    expectTier(14, 19, "mixed", true)
    expectTier(14, 20, "mixed", false)
    expectTier(29, 99, "mixed", false)
    expectTier(30, 39, "armed", true)
    expectTier(30, 40, "armed", false)
    expectTier(3, 99, "armed", true, "armed")
    expectTier(40, 0, "melee", false, "melee")
    for draw = 0, 1 do
        randomOverride = draw
        check(size(13) == 1 + draw, "day 13 member-count boundary with draw " .. draw)
        check(size(14) == 2 + draw, "day 14 member-count boundary with draw " .. draw)
    end
    randomOverride = nil
    receipts[#receipts + 1] = "BANDIT_CAMP_SEAMS_PROOF eligible_tiers=melee,mixed,armed member_bounds=1-2,2-3"
end

do
    reset()
    local group, leader, watch = camp()
    local member = group.members[1]
    member.banditLeaving = true
    Factions.pulse(player)
    check(not member.departed and member.leavingRemoval == nil and records[leader.id],
        "a released bandit is not removed while the player can still see them")
    local playerX, playerY = player.x, player.y
    leader.hidden = true
    player.x, player.y = leader.x + 5, leader.y
    Factions.pulse(player)
    check(not member.departed and member.leavingRemoval == nil and records[leader.id],
        "a released bandit is not removed within twelve metres of the player")
    player.x, player.y = playerX, playerY
    member.banditLeaving, leader.hidden = true, true
    local normalRemove = SC.Actor.remove
    local attempts = 0
    SC.Actor.remove = function(actor)
        attempts = attempts + 1
        if attempts == 1 then
            records[actor.id].runtime.removalPending = true
            records[actor.id].runtime.inactive = true
            return false, "native retirement deferred"
        end
        return normalRemove(actor)
    end
    local capture = SC.Persistence.captureRecord
    SC.Persistence.captureRecord = function(record)
        return not record.runtime.inactive and capture(record) or nil
    end
    Factions.pulse(player)
    check(member.leavingRemoval and member.actorId == leader.id and not member.departed
            and attempts == 1 and records[leader.id],
        "a deferred native departure keeps the exact identity and its removal receipt")
    Factions.pulse(player)
    check(member.departed and member.actorId == nil and member.leavingRemoval == nil
            and records[leader.id] == nil and attempts == 2 and Factions.isActiveGroup(group),
        "the same deferred actor retries native removal without trying to snapshot an inactive registry row")
    SC.Actor.remove, SC.Persistence.captureRecord = normalRemove, capture

    group.members[2].banditLeaving, watch.hidden = true, true
    SC.Actor.remove = function(actor)
        records[actor.id].runtime.removalPending = true
        return false, "native retirement deferred after hidden preflight"
    end
    Factions.pulse(player)
    check(group.members[2].leavingRemoval, "a pending last departure is represented before saving")
    local saved = assert(Factions.export())
    records[watch.id] = nil
    check(Factions.restore(saved), "a pending release can cold-restore without the actor registry")
    SC.Actor.remove = normalRemove
    local restoring = true
    SC.Persistence.isPending = function(id) return id == watch.id and restoring end
    Factions.pulse(player)
    group = Factions.group(group.id)
    check(Factions.isActiveGroup(group) and group.members[2].leavingRemoval,
        "a pending actor restore owns the departing identity")
    restoring = false
    local rescues, removed = {}, {}
    SC.FactionWorld = {
        notePlayerAction = function(id, kind)
            rescues[#rescues + 1] = { id = id, kind = kind, lifecycle = Factions.group(id).lifecycle }
            return true
        end,
        onGroupRemoved = function(id) removed[#removed + 1] = id return true end,
    }
    Factions.pulse(player)
    SC.FactionWorld = nil
    check(#rescues == 1 and rescues[1].id == group.id and rescues[1].kind == "rescue"
            and rescues[1].lifecycle == "destroyed" and removed[1] == group.id,
        "ending the camp by release counts as clearing it for the households")
    SC.Persistence.isPending = nil
    check(group.lifecycle == "destroyed" and group.members[2].departed
            and group.members[2].actorId == nil and Factions.presentCount(group) == 0,
        "a verified completed retirement frees the camp without regenerating the bandit")
end

local function deepCopy(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for key, field in pairs(value) do copy[key] = deepCopy(field) end
    return copy
end

do
    -- Walkers pause the toll clock, and a stale fight order cannot skip the talk.
    reset()
    local group, leader = camp()
    local previousToll = SC.BanditToll
    SC.BanditToll = {
        quote = function() return { label = "canned beans", items = { { id = "beans" } } } end,
        intent = function() return nil end,
    }
    player.x, player.y = leader.x + 8, leader.y
    SC_TEST_CLOCK = 1000
    Behavior.intentFor(leader, player, calm)
    SC_TEST_CLOCK = 4100
    Behavior.intentFor(leader, player, calm)
    check(group.bandit.engagement == "demanding" and group.bandit.demand.remainingMs == 20000,
        "the fixture reaches a fresh toll demand")
    for step = 1, 6 do
        SC_TEST_CLOCK = 4100 + step * 5000
        check(Behavior.intentFor(leader, player, { threatCount = 1 }).mode == "zombie_defense",
            "walkers take the camp's attention")
    end
    SC_TEST_CLOCK = SC_TEST_CLOCK + 100
    check(Behavior.intentFor(leader, player, calm).mode == "bandit_parley"
            and group.bandit.engagement == "demanding" and group.bandit.demand.remainingMs == 19900,
        "a thirty-second walker fight does not use up the player's time to decide")
    local stale = { kind = "faction", mode = "bandit_human", factionId = group.id,
        humanThreat = { actor = player, id = player.id, x = player.x, y = player.y, z = 0, visible = true } }
    check(Behavior.update(leader, player, {}, stale) and moves[#moves].action == "face_alert"
            and group.bandit.engagement == "demanding",
        "a stale fight order keeps the bandit talking during a demand")
    SC.BanditToll = previousToll
    receipts[#receipts + 1] = "BANDIT_CAMP_PAUSE_PASS walker_ms=30000 remaining_ms=19900 stale_fight=parley"
end

do
    -- A companion's blow is a refusal; a stranger's is not.
    reset()
    local group, leader = camp()
    assert(SC.BanditEncounter.debugSet(group, "challenging"))
    local stranger = { id = "stranger-fixture", x = leader.x + 3, y = leader.y, z = 0 }
    records[stranger.id] = { actor = stranger, id = stranger.id, recruited = false }
    Factions.onWeaponHitCharacter(stranger, leader, {}, 1)
    check(group.bandit.engagement == "challenging", "a neutral stranger's blow does not start the camp's fight")
    local companion = { id = "companion-fixture", x = leader.x + 3, y = leader.y, z = 0 }
    records[companion.id] = { actor = companion, id = companion.id, recruited = true }
    Factions.onWeaponHitCharacter(companion, leader, {}, 1)
    check(group.bandit.engagement == "attacking" and barks[#barks] == "faction.bandit.hurt",
        "a companion's blow ends the parley, and the struck bandit says so")
    records[stranger.id], records[companion.id] = nil, nil
end

do
    -- A tip-off gives the player a week from the report, then the note goes.
    reset()
    local group, leader, watch = camp()
    local forgotten = {}
    SC.FactionLife = { forgetBanditTip = function(camp) forgotten[#forgotten + 1] = camp.id return true end }
    group.life = { banditTipHour = group.bandit.createdHour + 3 * 24 }
    player.x, leader.hidden, watch.hidden = 300, true, true
    worldHour = group.bandit.createdHour + 7 * 24
    Factions.pulse(player)
    Factions.pulse(player)
    check(Factions.isActiveGroup(group) and Factions.retainsActor(leader.id) and #forgotten == 0,
        "a camp reported on day three is still there on day seven")
    worldHour = group.bandit.createdHour + 10 * 24 - 0.01
    Factions.pulse(player)
    check(Factions.isActiveGroup(group), "the reported camp stays for seven full days after the tip")
    worldHour = group.bandit.createdHour + 10 * 24
    Factions.pulse(player)
    check(group.lifecycle == "dispersed" and #forgotten == 1 and forgotten[1] == group.id,
        "an unvisited reported camp leaves a week after the tip and takes its map note")
    SC.FactionLife = nil
    receipts[#receipts + 1] = "BANDIT_CAMP_TIP_EXPIRY_PASS tip_day=3 dispersed_day=10 note_removed=true"
end

do
    -- Stash choice: storage over appliances, for new and older camps alike.
    local function box(kind)
        return { getContainer = function() return { getType = function() return kind end } end }
    end
    local function fill(kind)
        for x = 58, 60 do
            for y = 136, 138 do
                local objects = tile(x, y, 0).objects
                objects[#objects + 1] = box(kind)
            end
        end
    end
    reset()
    fill("stove")
    local group = camp()
    check(group.bandit.stash == nil, "a new camp never keeps its stash in a stove")

    local previousToll = SC.BanditToll
    local seeded = {}
    SC.BanditToll = {
        seedStash = function(camp) seeded[#seeded + 1] = camp.bandit.stash.locator return true end,
        intent = function() return nil end,
    }
    for _ = 1, 12 do Factions.pulse(player) end
    check(group.bandit.stash == nil and #seeded == 0, "an older camp with only appliances keeps looking")
    fill("dresser")
    local crate = tile(60, 138, 0).objects
    crate[#crate + 1] = box("crate")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 31000
    for _ = 1, 12 do Factions.pulse(player) end
    local locator = group.bandit.stash and group.bandit.stash.locator
    check(locator and locator.x == 60 and locator.y == 138 and locator.containerType == "crate"
            and locator.objectIndex == #crate - 1 and #seeded > 0,
        "an older camp picks the crate over the stoves and dressers it finds first")
    SC.BanditToll = previousToll
    receipts[#receipts + 1] = "BANDIT_CAMP_STASH_CHOICE_PASS appliances=never legacy=crate"
end

do
    -- At the 128-record save limit, a new camp reuses a dispersed record.
    reset()
    local group, leader, watch = camp()
    player.x, leader.hidden, watch.hidden = 300, true, true
    worldHour = group.bandit.createdHour + 7 * 24
    Factions.pulse(player)
    Factions.pulse(player)
    check(group.lifecycle == "dispersed", "the fixture camp disperses before the save fills")
    local document = assert(Factions.export())
    local template = document.groups[group.id]
    for index = 2, 128 do
        local id = "fixture-dispersed-" .. index
        local copy = deepCopy(template)
        copy.id, copy.name = id, "Dispersed Fixture " .. index
        document.groups[id] = copy
        document.order[#document.order + 1] = id
    end
    local restored, reason = Factions.restore(document)
    check(restored and #document.order == 128, "a full save of dispersed camps restores: " .. tostring(reason))
    worldHour = group.bandit.createdHour + 10 * 24
    player.x = 100
    local created, newId = Factions.banditProductionPulse(player)
    check(created and Factions.group(group.id) == nil and Factions.group(newId) ~= nil
            and Factions.group("fixture-dispersed-2") ~= nil,
        "a new camp at the save limit reclaims only the oldest dispersed record: " .. tostring(newId))
    local saved = assert(Factions.export())
    check(#saved.order == 128, "the save stays at its 128-record limit")
    receipts[#receipts + 1] = "BANDIT_CAMP_RECLAIM_PASS limit=128 reclaimed=1"
end

do
    -- Households that moved away fill the save too. One with nobody left on
    -- the road is reclaimed; one with a resident still walking is kept.
    reset()
    local document = assert(Factions.export())
    local function household(index, leaving)
        local id, x = "fixture-departed-" .. index, 5000 + index * 10
        return id, {
            id = id, name = "Departed Fixture " .. index, lifecycle = "departed",
            standing = "Tolerated", archetype = "barricaded_household", discovered = true,
            createdDay = 1, departure = {},
            house = {
                id = "house:" .. id, bounds = { x1 = x - 1, x2 = x + 1, y1 = 0, y2 = 3 },
                anchor = { x = x, y = 1, z = 0 }, interior = {{ x = x, y = 1, z = 0 }},
                openings = {{ x = x, y = 0, z = 0, objectIndex = 0, kind = "door" }},
            },
            members = {{ key = "member-1", role = "leader", alive = true,
                departed = (not leaving) or nil, householdLeaving = leaving or nil,
                identity = { forename = "Test", surname = "Resident", gender = "male" } }},
            request = { kind = "food", status = "available", required = {}, reward = {} },
            jobs = {}, offenses = {}, history = {},
        }
    end
    for index = 1, 128 do
        local id, record = household(index, index == 1)
        document.groups[id] = record
        document.order[#document.order + 1] = id
    end
    local restored, reason = Factions.restore(document)
    check(restored and #document.order == 128, "a full save of departed households restores: " .. tostring(reason))
    local created, newId = Factions.banditProductionPulse(player)
    check(created and Factions.group("fixture-departed-1") ~= nil
            and Factions.group("fixture-departed-2") == nil
            and Factions.group("fixture-departed-3") ~= nil and Factions.group(newId) ~= nil,
        "a new camp reclaims the oldest empty household, not one still on the road: " .. tostring(newId))
    receipts[#receipts + 1] = "BANDIT_CAMP_DEPARTED_RECLAIM_PASS limit=128 kept_on_road=1"
end

do
    -- A scout far from its camp answers the player's blow where it stands.
    -- The camp's own fight rules would only turn it home under the blows.
    reset()
    local group, leader = camp()
    local stage = { x = 140, y = 136, z = 0 }
    group.nightParty = { kind = "scout", phase = "active", baseId = "base:1", target = stage,
        startedHour = worldHour, members = { { key = group.members[1].key, temporary = false,
            stage = { x = stage.x, y = stage.y, z = 0 } } } }
    leader.x, leader.y, leader.z = stage.x, stage.y, 0
    player.x, player.y, player.z = stage.x + 5, stage.y, 0
    check(Behavior.intentFor(leader, player, calm).mode == "bandit_night_party",
        "a scout nobody has touched keeps watching the camp")
    Factions.onWeaponHitCharacter(player, leader, {}, 1)
    check(group.bandit.engagement == "attacking" and barks[#barks] == "faction.bandit.hurt",
        "hitting a scout is a fight with its camp, and the scout says so")
    local defend = Behavior.intentFor(leader, player, calm)
    check(defend and defend.mode == "bandit_night_defend" and defend.priority == 110
            and defend.humanThreat.actor == player and defend.humanThreat.visible == true,
        "the struck scout turns on the player who hit it: " .. tostring(defend and defend.mode))
    check(Behavior.update(leader, player, {}, defend)
            and moves[#moves].action == "faction_defend_territory" and moves[#moves].target == player,
        "the scout closes on its attacker 80 meters from its own camp")
    Behavior.update(leader, player, {}, { kind = "faction", mode = "bandit_human",
        factionId = group.id, humanThreat = defend.humanThreat })
    check(moves[#moves].action == "faction_break_pursuit",
        "the camp's ordinary fight rule would have walked it home instead")
    leader.health = 30
    check(Behavior.intentFor(leader, player, calm).mode == "bandit_night_party",
        "a badly hurt scout does not stand and fight")
    leader.health = nil
    SC_TEST_CLOCK = SC_TEST_CLOCK + 10001
    check(Behavior.intentFor(leader, player, calm).mode == "bandit_night_party",
        "ten seconds after the last blow the scout goes on its way")

    -- An active raider defends itself against whoever hit it, without
    -- turning the camp against the player.
    reset()
    local raidCamp, first, second = camp()
    raidCamp.nightParty = { kind = "raid", phase = "active", baseId = "base:1", target = stage,
        startedHour = worldHour, members = {
            { key = raidCamp.members[1].key, temporary = false, stage = { x = stage.x, y = stage.y, z = 0 } },
            { key = raidCamp.members[2].key, temporary = false, stage = { x = stage.x + 1, y = stage.y, z = 0 } } } }
    first.x, first.y, first.z = stage.x, stage.y, 0
    second.x, second.y, second.z = stage.x + 1, stage.y + 2, 0
    player.x, player.y, player.z = stage.x + 2, stage.y + 2, 0
    local companion = { id = "companion-raid-fixture", x = stage.x + 6, y = stage.y + 2, z = 0 }
    local stranger = { id = "stranger-raid-fixture", x = stage.x + 4, y = stage.y + 2, z = 0 }
    records[companion.id] = { actor = companion, id = companion.id, recruited = true }
    records[stranger.id] = { actor = stranger, id = stranger.id, recruited = false }
    Factions.onWeaponHitCharacter(stranger, second, {}, 1)
    check(Behavior.intentFor(second, player, calm).mode == "bandit_night_party",
        "a stranger's blow does not count as the player's side")
    Factions.onWeaponHitCharacter(companion, second, {}, 1)
    check(raidCamp.bandit.engagement == "unaware",
        "defending the camp against a raider starts no fight with the whole camp")
    local guard = Behavior.intentFor(second, player, calm)
    check(guard and guard.mode == "bandit_night_defend" and guard.humanThreat.actor == companion,
        "the struck raider turns on the companion who hit it, not the nearer player")
    check(Behavior.intentFor(first, player, calm).mode == "bandit_night_party",
        "the raider who was not hit keeps searching")
    check(Behavior.update(second, player, {}, guard) and moves[#moves].target == companion
            and moves[#moves].action ~= "faction_break_pursuit",
        "the raider fights at the player's camp, not back at its own")
    records[companion.id], records[stranger.id] = nil, nil
    receipts[#receipts + 1] = "BANDIT_NIGHT_DEFENSE_PASS scout=fights raider=scoped hurt=leaves window_ms=10000"
end


receipts[#receipts + 1] = "BANDIT_CAMP_PROOF_PASS checks=" .. checks
SC_TEST_REPORT = table.concat(receipts, "\n")
