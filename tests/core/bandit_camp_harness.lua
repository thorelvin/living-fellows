-- SPDX-License-Identifier: MIT

-- Phase 0 baseline proof. Production owns camp creation, orders, placement
-- checks and native barricade preflight. The fixture supplies a small world,
-- a clock, and observable movement at the game boundary.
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
    snapshot = function()
        local rows = {}
        for _, record in pairs(records) do rows[#rows + 1] = record end
        return rows
    end,
}
SC.Registry.living = SC.Registry.snapshot
SC.Actor = {
    checkBridge = function() return true, "ready" end,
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

SC.GameplayUtil = {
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
    isStayWithMeNpc = function() return false end,
    isALifeNpc = function() return false end,
    stop = function() return true end,
    move = function(actor, _, intent)
        moves[#moves + 1] = intent
        if intent.action == "barricade" then
            return SC.NativeActions._startBarricadeForTests(actor, intent, { directNative = true })
        end
        return true, intent.action
    end,
}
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
    local window = reset()
    local group, leader, watch = camp()
    check(group.lifecycle == "fortifying" and #group.jobs == 2,
        "new bandit camp received the two household barricade jobs")
    for _, actor in ipairs({ leader, watch }) do
        local kit = actor:getInventory()
        check(#kit.items > 0 and not kit:getFirstTypeRecurse("Hammer")
                and not kit:getFirstTypeRecurse("Plank") and not kit:getFirstTypeRecurse("Nails"),
            "production bandit kit lacks barricade tools and supplies")
    end
    worldHour = group.bandit.nextPatrolHour + 1
    for cycle = 1, 5 do
        SC_TEST_CLOCK = 1000 + (cycle - 1) * 10000
        for index = 1, #group.jobs do
            local intent = assert(Behavior.intentFor(leader, player, calm))
            check(intent.mode == "fortify" and group.bandit.patrolMemberKey == nil,
                "incomplete fortification takes priority over a due patrol")
            if cycle > 1 then
                check(group.jobs[index].retryAt == SC_TEST_CLOCK, "blocked job retries at ten seconds")
            end
            local ok, reason = Behavior.update(leader, player, {}, intent)
            local job = group.jobs[index]
            check(not ok and reason == "companion needs a hammer"
                    and job.lastFailure == reason and moves[#moves].object == window,
                "actual native barricade preflight rejects the exact window without a hammer")
            check(job.status == "blocked" and job.attempts == 0 and job.retryAt == SC_TEST_CLOCK + 10000,
                "failed job stays blocked and does not spend an attempt")
        end
        SC_TEST_CLOCK = SC_TEST_CLOCK + 9999
        local before = #moves
        local intent = assert(Behavior.intentFor(leader, player, calm))
        Behavior.update(leader, player, {}, intent)
        check(#moves == before or moves[#moves].action ~= "barricade", "retry cannot fire early")
    end
    check(Behavior.intentFor(watch, player, { threatCount = 1 }).mode == "zombie_defense"
            and group.lifecycle == "hostile", "a normal zombie contact exits the fortification lifecycle")
    check(Behavior.intentFor(watch, player, calm).mode == "bandit_patrol"
            and group.bandit.patrolMemberKey == group.members[2].key,
        "the same bandit can start the already-due patrol after contact")
    receipts[#receipts + 1] = "BANDIT_CAMP_FORTIFY_PROOF attempts=10 retry_ms=10000 stopped_by_zombie_contact=true"
end

do
    reset()
    local group, leader = camp()
    player.x, player.y = leader.x + 9, leader.y
    local function tick(elapsed, separation)
        SC_TEST_CLOCK = 1000 + elapsed
        player.x = leader.x + separation
        local intent = assert(Behavior.intentFor(leader, player, calm))
        check(intent.mode == "bandit_human" and intent.humanThreat.actor == player
                and intent.humanThreat.visible, "unarmed-in-the-fixture player remains visible during withdrawal")
        local ok = Behavior.update(leader, player, {}, intent)
        check(ok, "faction behavior accepted the scoped human-facing action")
        return moves[#moves].action
    end
    check(tick(0, 9) == "face_alert" and group.bandit.engagement == "challenging"
            and barks[1] == "faction.bandit.challenge", "first sight starts the challenge")
    check(tick(1999, 11) == "face_alert" and group.bandit.engagement == "challenging",
        "the bandit holds before the production two-second limit")
    check(tick(2000, 12) == "faction_defend_territory" and group.bandit.engagement == "attacking",
        "two-second timeout starts hostile pursuit as the non-aiming player walks farther away")
    player.hidden, SC_TEST_CLOCK = true, 9500
    Behavior.intentFor(leader, player, calm)
    player.hidden = false
    check(tick(9000, 9) == "faction_defend_territory" and #barks == 1,
        "new sight after the contact memory expired skips a second challenge")
    reset()
    group, leader = camp()
    player.y = leader.y
    check(tick(0, 0.6) == "face_alert" and tick(1999, 0.8) == "face_alert",
        "a withdrawing player within melee range still gets the full two-second hold")
    check(tick(2000, 1.2) == "shove" and moves[#moves].target == player,
        "a withdrawing player still in reach receives a direct attack intent at the timeout")
    receipts[#receipts + 1] = "BANDIT_CAMP_CHALLENGE_PROOF hold_ms=1999 pursue_ms=2000 shove_ms=2000 repeated_challenge=false"
end

local function oddball(x)
    local point = { x = x, y = 140, z = 0 }
    return assert(Factions.createOddballGroup({
        kind = "resident", anchor = point, spawn = point,
        house = {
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
    local ok, reason = Factions.banditProductionPulse(player)
    check(not ok and reason == "no_valid_loaded_house:house_too_close_to_faction",
        "nearby Strange Folk rejects the otherwise valid production camp")
    check(Factions.count("bandit_camp") == 0, "failed spacing search creates no camp")
    local rerolled, rerollReason = Factions.banditProductionPulse(player)
    check(not rerolled and rerollReason == "bandit_daily_roll_already_made",
        "the spacing rejection spends the day's production roll")
    reset()
    oddball(360)
    local group = camp()
    check(group.house.anchor.x == 59 and group.house.anchor.y == 137,
        "moving only the Strange Folk claim past 300 tiles restores the same exact camp candidate")
    receipts[#receipts + 1] = "BANDIT_CAMP_SPACING_PROOF reject=house_too_close_to_faction near=91 far=301"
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

receipts[#receipts + 1] = "BANDIT_CAMP_PROOF_PASS checks=" .. checks
SC_TEST_REPORT = table.concat(receipts, "\n")
