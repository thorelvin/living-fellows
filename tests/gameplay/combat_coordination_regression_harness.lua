-- SPDX-License-Identifier: MIT
-- Horde awareness: a horde in sight is not a horde in the fight.
--
-- Playtest report: a companion sees a crowd at a distance while only one or two
-- zombies are actually closing, and it retreats or kites instead of taking a
-- safe swing. The cause is arithmetic, not nerve. `snapshot.pressure` mixes
-- local danger with ambient sightings at 0.35 apiece, and retreat utility
-- multiplies the whole thing by 16 -- so twenty idle zombies on the far side of
-- a field move retreat by +112 and melee by -21 without a single fact about the
-- fight in front of the companion having changed.
--
-- These cases hold every local fact constant and vary only the distant count.
local SC, checks = LivingFellows, 0
local U = SC.GameplayUtil
local function check(value, message)
    checks = checks + 1
    assert(value, "combat coordination regression " .. checks .. ": " .. message)
end

local squares = {}
local function square(x, y, z)
    z = z or 0
    local key = tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z)
    if squares[key] then return squares[key] end
    local value = { x = x, y = y, z = z, objects = {}, moving = {} }
    function value:getX() return self.x end
    function value:getY() return self.y end
    function value:getZ() return self.z end
    function value:getObjects() return self.objects end
    function value:getSpecialObjects() return self.objects end
    function value:getMovingObjects() return self.moving end
    function value:isFree() return true end
    function value:isSolid() return false end
    function value:isSolidTrans() return false end
    function value:TreatAsSolidFloor() return true end
    squares[key] = value
    return value
end
local cell = { getGridSquare = function(_, x, y, z) return square(x, y, z) end }
function getCell() return cell end

local function body(health)
    local value = { health = health or 100, parts = {} }
    function value:getHealth() return self.health end
    function value:getBodyParts() return self.parts end
    function value:IsInfected() return false end
    function value:getApparentInfectionLevel() return 0 end
    return value
end

local function character(id, x, y, class)
    local value = { __class = class or "IsoPlayer", x = x, y = y, data = {},
        damage = body(100) }
    function value:getX() return self.x end
    function value:getY() return self.y end
    function value:getZ() return 0 end
    function value:getSquare() return square(math.floor(self.x), math.floor(self.y)) end
    function value:getCurrentSquare() return self:getSquare() end
    function value:getModData() return self.data end
    function value:isDead() return false end
    function value:isOnFloor() return false end
    function value:isProne() return false end
    function value:getBodyDamage() return self.damage end
    function value:getHealth() return self.damage.health end
    value.data.SC_Id = id
    return value
end

local weaponItem = { }
function weaponItem:getFullType() return "Base.Axe" end
function weaponItem:getType() return "Axe" end
function weaponItem:getCondition() return 10 end
function weaponItem:getConditionMax() return 10 end
function weaponItem:getCategory() return "Weapon" end
function weaponItem:getMaxDamage() return 2.0 end
function weaponItem:getMaxRange() return 1.5 end
function weaponItem:getMinRange() return 0.3 end

local fighter = character("sc-horde-fighter", 10.5, 10.5)
local player = character("sc-horde-player", 11.5, 10.5)
local weapon = { item = weaponItem, ranged = false, damage = 2.0, range = 1.5,
    minRange = 0.3, condition = 10, conditionRatio = 1,
    sharpness = 1, staminaCost = 1, weight = 1.5 }

local woundedZombie = character("z-wounded-priority", 12, 10.5, "IsoZombie")
woundedZombie.damage.health = 2
local woundedScore = SC.Combat._woundedTargetScoreForTests
check(woundedScore(woundedZombie, 2.25, 1000) == 0,
    "a fresh zombie gets no finish preference")
woundedZombie.damage.health = 0.5
check(woundedScore(woundedZombie, 2.25, 1600) > 20,
    "a badly wounded nearby zombie gets a bounded finish preference")
check(woundedScore(woundedZombie, 25, 1600) == 0,
    "a wounded distant zombie does not pull the fighter into danger")
woundedZombie.damage.health = 2
check(woundedScore(woundedZombie, 2.25, 2200) == 0,
    "a recovered health reading clears the finish preference")

local earlyZombie = character("z-early-swing", 12.3, 10.5, "IsoZombie")
local earlyThreat = { actor = earlyZombie, visible = true,
    obstructed = false, attacking = false, bearing = "front", closingSpeed = 1.0 }
local earlySnapshot = { allies = {}, threats = { earlyThreat },
    reachableImmediateCount = 1, reachableThreatSectors = 1,
    encircled = false }
local earlyReady = { health = 100, staminaCritical = false }
check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
    earlyThreat, weapon, earlyReady) ~= nil,
    "a closing frontal zombie permits a narrow swing before contact")
earlyZombie.x = 12.8
local earlyLead, earlyWait = SC.Combat.anticipatoryMeleeWindow(fighter,
    nil, earlySnapshot, earlyThreat, weapon, earlyReady, true)
check(earlyLead == nil and earlyWait == true,
    "the fighter faces a closing zombie instead of walking into its reach")
earlyZombie.x = 12.3
earlyThreat.closingSpeed = 0
check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
    earlyThreat, weapon, earlyReady) == nil,
    "a stationary zombie does not invite an out-of-range swing")
earlyThreat.closingSpeed = 1.0
earlyReady.health = 55
check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
    earlyThreat, weapon, earlyReady) == nil,
    "an injured fighter withdraws instead of starting an early swing")
earlyReady.health = 100
earlySnapshot.reachableImmediateCount = 2
check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
    earlyThreat, weapon, earlyReady) == nil,
    "an unverified second immediate zombie rules out the anticipatory swing")
local pairZombie = character("z-frontal-pair", 12.45, 10.5, "IsoZombie")
earlySnapshot.threats[2] = { actor = pairZombie, visible = true,
    obstructed = false, attacking = false }
earlySnapshot.reachableThreatSectors = 1
earlySnapshot.escapeSquares = { { square = square(9, 10), danger = 0 } }
check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
    earlyThreat, weapon, earlyReady) ~= nil,
    "two closing frontal zombies outside weapon reach permit a guarded early swing")
earlySnapshot.threats[3] = { actor = character("z-third-visible", 18, 10.5,
    "IsoZombie"), visible = true, obstructed = false }
check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
    earlyThreat, weapon, earlyReady) ~= nil,
    "a distant visible zombie does not suppress a safe local pair swing")
earlySnapshot.squadPlan = { mode = "give_ground" }
local pairActions = SC.Combat._actionUtilitiesForTests(fighter, nil,
    earlySnapshot, earlyThreat, weapon, nil,
    { combatDoctrine = "close_defense", morale = 70 })
local pairSwingOffered = false
for _, action in ipairs(pairActions or {}) do
    if action.kind == "melee" and action.anticipatorySwing == true then
        pairSwingOffered = true
    end
end
check(pairSwingOffered,
    "giving ground still offers an early swing against the local frontal pair")
earlySnapshot.squadPlan = nil
local thirdZombie = character("z-third-close", 13.1, 10.5, "IsoZombie")
earlySnapshot.threats[3] = { actor = thirdZombie, visible = true,
    obstructed = false, attacking = false }
earlyReady.close = 3
check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
    earlyThreat, weapon, earlyReady) ~= nil,
    "a third zombie outside the weapon's danger envelope does not suppress a safe swing")
thirdZombie.x = 12.55
earlySnapshot.reachableImmediateCount = 3
check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
    earlyThreat, weapon, earlyReady) == nil,
    "three immediate zombies still require withdrawal")
earlySnapshot.reachableImmediateCount = 2
earlySnapshot.threats[3] = nil
earlyReady.close = nil
pairZombie.x = 11.9
check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
    earlyThreat, weapon, earlyReady) == nil,
    "a second zombie already inside weapon reach cancels the early swing")
pairZombie.x, pairZombie.y = 10.7, 12.3
check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
    earlyThreat, weapon, earlyReady) == nil,
    "a flanking second zombie cancels the early swing")
pairZombie.x, pairZombie.y = 12.45, 10.5
earlySnapshot.escapeSquares = {}
check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
    earlyThreat, weapon, earlyReady) == nil,
    "without an escape lane the pair cannot be swung into safely")
earlySnapshot.threats[2] = nil
earlySnapshot.reachableImmediateCount = 1
local rearZombie = character("z-behind-early-swing", 9.5, 10.5, "IsoZombie")
earlySnapshot.threats[2] = { actor = rearZombie, visible = true,
    obstructed = false }
check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
    earlyThreat, weapon, earlyReady) == nil,
    "a nearby zombie behind the fighter cancels the early swing")
earlySnapshot.threats[2] = nil
local function rangedFixture(fullType, maximum, minimum)
    local item = setmetatable({}, { __index = weaponItem })
    function item:getFullType() return fullType end
    function item:getType() return string.match(fullType, "%.(.+)$") end
    function item:getMaxRange() return maximum end
    function item:getMinRange() return minimum end
    return item, { item = item, ranged = false, condition = 10,
        equipped = true, minRange = minimum }
end
local penItem, penWeapon = rangedFixture("Base.Pen", 0.8, 0.61)
local crowbarItem, crowbarWeapon = rangedFixture("Base.Crowbar", 1.25, 0.61)
local shovelItem, shovelWeapon = rangedFixture("Base.Shovel", 1.6, 0.61)
local _, penMax = SC.Combat.meleeRange(fighter, penItem)
local _, crowbarMax = SC.Combat.meleeRange(fighter, crowbarItem)
local _, shovelMax = SC.Combat.meleeRange(fighter, shovelItem)
check(penMax < crowbarMax and crowbarMax < shovelMax,
    "native weapon reach sets the pen, crowbar and shovel swing bands")
earlySnapshot.escapeSquares = { { square = square(9, 10), danger = 0 } }
earlySnapshot.reachableImmediateCount = 1
earlySnapshot.reachableThreatSectors = 1
for _, row in ipairs({ { crowbarWeapon, crowbarMax },
    { shovelWeapon, shovelMax } }) do
    earlyZombie.x = 10.5 + row[2] + 0.2
    pairZombie.x = earlyZombie.x + 0.1
    earlySnapshot.threats[2] = { actor = pairZombie, visible = true,
        obstructed = false, attacking = false }
    earlySnapshot.reachableImmediateCount = 2
    check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
        earlyThreat, row[1], earlyReady) ~= nil,
        "a frontal pair permits an early swing at the weapon's own reach")
end
earlyZombie.x = 10.5 + penMax + 0.17
pairZombie.x = earlyZombie.x + 0.1
check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
    earlyThreat, penWeapon, earlyReady) == nil,
    "a pen's narrow striking band does not permit a two-zombie early swing")
earlySnapshot.threats[2] = nil
earlySnapshot.reachableImmediateCount = 1
check(SC.Combat.anticipatoryMeleeWindow(fighter, nil, earlySnapshot,
    earlyThreat, penWeapon, earlyReady) ~= nil,
    "a pen can still counter one closing zombie inside its short lead")
earlyZombie.x = 10.5 + crowbarMax + 0.15
pairZombie.x = 12.85
thirdZombie.x, thirdZombie.y = 13.6, 10.5
earlySnapshot.threats[2] = { actor = pairZombie, visible = true,
    obstructed = false, attacking = false }
earlySnapshot.threats[3] = { actor = thirdZombie, visible = true,
    obstructed = false, attacking = false }
local guarded = SC.Combat._guardedKiteOpeningForTests
check(guarded(fighter, earlySnapshot, earlyThreat, crowbarWeapon,
    earlyReady, 1, 3, 1) == true,
    "a crowbar fighter may swing while two followers remain behind the leading zombie")
check(guarded(fighter, earlySnapshot, earlyThreat, penWeapon,
    earlyReady, 1, 3, 1) == false,
    "a pen does not grant a guarded opening against three zombies")
thirdZombie.x, thirdZombie.y = 10.5, 13.0
check(guarded(fighter, earlySnapshot, earlyThreat, crowbarWeapon,
    earlyReady, 1, 3, 2) == false,
    "a nearby flanker cancels the crowbar opening")
thirdZombie.x, thirdZombie.y = 13.6, 10.5
check(guarded(fighter, earlySnapshot, earlyThreat, crowbarWeapon,
    earlyReady, 3, 3, 1) == false,
    "three immediate attackers require retreat even with a crowbar")
earlySnapshot.threats[2], earlySnapshot.threats[3] = nil, nil
earlyZombie.x = 12.3
-- Two zombies genuinely in the fight, and nothing else about them changes.
local nearA = character("z-near-a", 11.4, 10.5, "IsoZombie")
local nearB = character("z-near-b", 10.5, 11.4, "IsoZombie")
local function localThreat(zombie, score)
    return { actor = zombie, square = zombie:getSquare(), distanceSq = 0.81,
        visible = true, obstructed = false, score = score, bearing = "front",
        close = true }
end

-- Idle contacts a long way off, on a bearing that touches nothing.
local function distantThreats(count)
    local list = {}
    for index = 1, count do
        local zombie = character("z-far-" .. tostring(index), 40 + index, 40, "IsoZombie")
        list[index] = { actor = zombie, square = zombie:getSquare(),
            distanceSq = 900 + index, visible = true, obstructed = false,
            score = 10, bearing = "front" }
    end
    return list
end

-- Identical local geometry every time. Only the ambient tail grows.
local function snapshotWith(distantCount)
    local threats = { localThreat(nearA, 90), localThreat(nearB, 80) }
    for _, far in ipairs(distantThreats(distantCount)) do
        threats[#threats + 1] = far
    end
    local snapshot = {
        threats = threats,
        immediateAttackers = { threats[1], threats[2] },
        immediate = { threats[1], threats[2] },
        immediateCount = 2,
        threatCount = #threats,
        closeThreatCount = 2,
        closeImmediateCount = 2,
        occupiedThreatSectors = 1,
        threatSectors = {},
        allies = {},
        escapeSquares = {
            { square = square(9, 10, 0), danger = 0, nearestThreatSq = 16 },
        },
        encircled = false,
    }
    -- Derived exactly as the sensing writers derive it. A fixture that invents
    -- its own arithmetic proves nothing about what the game computes.
    snapshot.directionalPressure = 2 * 1.8
    snapshot.pressure = 2 * 1.5 + math.max(0, #threats - 2) * 0.35
    SC.CombatThreatModel.apply(snapshot, {
        immediateCount = 2,
        closeThreatCount = 2,
        closeImmediateCount = 2,
        occupiedThreatSectors = 1,
        visibleCount = #threats,
        threats = threats,
        escapeSquares = snapshot.escapeSquares,
    })
    return snapshot
end

local function scoresFor(distantCount)
    local snapshot = snapshotWith(distantCount)
    local actions = SC.Combat._actionUtilitiesForTests(
        fighter, player, snapshot, snapshot.threats[1], weapon,
        nil, { combatDoctrine = "close_defense", morale = 70 }, nil)
    local byKind, best, bestScore = {}, nil, -math.huge
    for _, action in ipairs(actions or {}) do
        byKind[action.kind] = action.score
        if action.score > bestScore then best, bestScore = action.kind, action.score end
    end
    return byKind, best
end

-- T01: ambient invariance. Every local fact is identical across these three,
-- so the local decision has to be identical too.
local baseline, baselineBest = scoresFor(0)
local fiveMore, fiveBest = scoresFor(5)
local twentyMore, twentyBest = scoresFor(20)

-- The sensing pass reports each immediate zombie in directionalPressure too.
-- Overrun must count that attacker once, or a three-person squad drops its
-- attack every time one zombie comes within arm's reach.
local quietPressure = snapshotWith(0)
quietPressure.immediateCount, quietPressure.closeImmediateCount = 0, 0
quietPressure.closeThreatCount, quietPressure.directionalPressure = 0, 0
local singlePressure = snapshotWith(0)
singlePressure.immediateCount, singlePressure.closeImmediateCount = 1, 1
singlePressure.closeThreatCount, singlePressure.directionalPressure = 1, 1.8
local quietRisk = SC.Combat.assessOverrun(fighter, quietPressure, weapon,
    { combatMode = "defensive", morale = 70 })
local singleRisk = SC.Combat.assessOverrun(fighter, singlePressure, weapon,
    { combatMode = "defensive", morale = 70 })
check(math.abs(singleRisk.risk - quietRisk.risk - 12) < 0.01,
    "one nearby zombie contributes one immediate-count term, not two")
check(singleRisk.overrun == false,
    "a healthy armed fighter does not retreat solely from one nearby zombie")

local frontPressure = snapshotWith(0)
frontPressure.reachableCloseCount = 4
frontPressure.reachableImmediateCount = 0
frontPressure.reachableThreatSectors = 1
frontPressure.closeThreatCount = 4
frontPressure.immediateCount = 0
frontPressure.squadPlan = { mode = "hold", supportCount = 1 }
local supportedFront = SC.Combat.assessOverrun(fighter, frontPressure,
    weapon, { combatMode = "defensive", morale = 70 })
frontPressure.squadPlan.supportCount = 0
local unsupportedFront = SC.Combat.assessOverrun(fighter, frontPressure,
    weapon, { combatMode = "defensive", morale = 70 })
check(supportedFront.threshold >= unsupportedFront.threshold + 10,
    "supported fighters may hold the outer edge before a frontal group reaches contact")
frontPressure.squadPlan.supportCount = 1
frontPressure.reachableImmediateCount = 1
local contactFront = SC.Combat.assessOverrun(fighter, frontPressure,
    weapon, { combatMode = "defensive", morale = 70 })
check(contactFront.threshold < supportedFront.threshold,
    "the guarded outer-edge allowance ends when a zombie reaches contact")
check(baselineBest ~= nil, "the fixture produces a scored action at all")
check(baselineBest == fiveBest and baselineBest == twentyBest,
    "the chosen action is the same with 0, 5 and 20 idle zombies in the distance: "
        .. tostring(baselineBest) .. "/" .. tostring(fiveBest) .. "/" .. tostring(twentyBest))

for kind, score in pairs(baseline) do
    if fiveMore[kind] ~= nil then
        check(math.abs(fiveMore[kind] - score) < 0.001,
            kind .. " is unchanged by five distant idle zombies: "
                .. tostring(score) .. " then " .. tostring(fiveMore[kind]))
    end
    if twentyMore[kind] ~= nil then
        check(math.abs(twentyMore[kind] - score) < 0.001,
            kind .. " is unchanged by twenty distant idle zombies: "
                .. tostring(score) .. " then " .. tostring(twentyMore[kind]))
    end
end

-- T02: forecast still matters. Making distant contacts irrelevant is only
-- correct while they are actually idle. A pack observed closing, with an
-- estimated arrival inside the planning horizon, has to raise retreat again --
-- otherwise this patch has simply made companions deaf instead of discerning.
local function convergingSnapshot(count)
    local snapshot = snapshotWith(0)
    local threats = snapshot.threats
    for index = 1, count do
        local zombie = character("z-run-" .. tostring(index), 20 + index, 20, "IsoZombie")
        threats[#threats + 1] = { actor = zombie, square = zombie:getSquare(),
            distanceSq = 100 + index, visible = true, obstructed = false,
            score = 40, bearing = "front", closingSpeed = 1.2,
            timeToImpactMs = 2500 }
    end
    snapshot.threatCount = #threats
    SC.CombatThreatModel.apply(snapshot, {
        immediateCount = 2, closeThreatCount = 2, closeImmediateCount = 2,
        occupiedThreatSectors = 1, visibleCount = #threats, threats = threats,
        escapeSquares = snapshot.escapeSquares,
    })
    return snapshot
end

local idleRetreat = baseline["retreat"]
local convergingSix = convergingSnapshot(6)
check((tonumber(convergingSix.incomingCount) or 0) == 6,
    "six observed closing zombies are counted as incoming: "
        .. tostring(convergingSix.incomingCount))
local convergingActions = SC.Combat._actionUtilitiesForTests(
    fighter, player, convergingSix, convergingSix.threats[1], weapon,
    nil, { combatDoctrine = "close_defense", morale = 70 }, nil)
local convergingRetreat
for _, action in ipairs(convergingActions or {}) do
    if action.kind == "retreat" then convergingRetreat = action.score end
end
check(convergingRetreat ~= nil and convergingRetreat > idleRetreat,
    "a pack observed converging still raises retreat: " .. tostring(idleRetreat)
        .. " then " .. tostring(convergingRetreat))

-- The same zombies, seen but not observed closing, must not.
local seenNotClosing = convergingSnapshot(6)
for _, threat in ipairs(seenNotClosing.threats) do
    threat.closingSpeed, threat.timeToImpactMs = nil, nil
end
SC.CombatThreatModel.apply(seenNotClosing, {
    immediateCount = 2, closeThreatCount = 2, closeImmediateCount = 2,
    occupiedThreatSectors = 1, visibleCount = #seenNotClosing.threats,
    threats = seenNotClosing.threats, escapeSquares = seenNotClosing.escapeSquares,
})
check((tonumber(seenNotClosing.incomingCount) or 0) == 0
        and math.abs(seenNotClosing.localPressure - convergingSix.localPressure) < 0.001,
    "the same zombies merely seen are ambient, not incoming")

-- An arrival beyond the horizon is awareness, not a reason to break off.
local farFuture = convergingSnapshot(6)
for _, threat in ipairs(farFuture.threats) do
    if threat.timeToImpactMs then threat.timeToImpactMs = 60000 end
end
SC.CombatThreatModel.apply(farFuture, {
    immediateCount = 2, closeThreatCount = 2, closeImmediateCount = 2,
    occupiedThreatSectors = 1, visibleCount = #farFuture.threats,
    threats = farFuture.threats, escapeSquares = farFuture.escapeSquares,
})
check((tonumber(farFuture.incomingCount) or 0) == 0,
    "an arrival a minute away is not inside the planning horizon")

-- T03: personal danger still wins. A squad score cannot talk a companion out of
-- being surrounded, and proven multi-sided pressure is still encirclement.
local surrounded = snapshotWith(0)
SC.CombatThreatModel.apply(surrounded, {
    immediateCount = 4, closeThreatCount = 4, closeImmediateCount = 4,
    occupiedThreatSectors = 4, visibleCount = 4, threats = surrounded.threats,
    escapeSquares = surrounded.escapeSquares,
})
check(surrounded.encircled == true,
    "four close attackers on four bearings is still encirclement")
check(surrounded.localPressure > baseline["retreat"] * 0 + 4,
    "four immediate attackers produce real local pressure: "
        .. tostring(surrounded.localPressure))

-- T04: an escape search that produced nothing is its own state. It used to mean
-- "encircled" the moment two zombies were visible anywhere on the map.
local noRoute = snapshotWith(20)
SC.CombatThreatModel.apply(noRoute, {
    immediateCount = 0, closeThreatCount = 0, closeImmediateCount = 0,
    occupiedThreatSectors = 0, visibleCount = #noRoute.threats,
    threats = noRoute.threats, escapeSquares = {},
})
check(noRoute.encircled == false and noRoute.escapeStatus == "unknown",
    "no route and a distant crowd is unknown, not encircled: "
        .. tostring(noRoute.escapeStatus))
local pinned = snapshotWith(0)
SC.CombatThreatModel.apply(pinned, {
    immediateCount = 1, closeThreatCount = 2, closeImmediateCount = 1,
    occupiedThreatSectors = 2, visibleCount = 2, threats = pinned.threats,
    escapeSquares = {},
})
check(pinned.encircled == false and pinned.escapeStatus == "blocked",
    "no route with something already on us is blocked: " .. tostring(pinned.escapeStatus))

-- T05: two companions sent at one zombie both walked at its centre tile, so
-- they arrived in the same place, shouldered each other and staggered out of
-- their own swings. The second attacker should take the far side instead.
local zombie = character("z-flanked", 20.5, 20.5, "IsoZombie")
local first = character("sc-flank-first", 19.5, 20.5)   -- west of it
local second = character("sc-flank-second", 19.4, 20.6) -- almost on top of the first

local openEverywhere = true
local priorOpenSegment = SC.Navigation.openSegment
SC.Navigation.openSegment = function() return openEverywhere end

check(type(SC.Combat.engagementAim) == "function", "the flank aim is reachable")
check(type(SC.Combat.claimPartner) == "function", "the claim partner lookup is reachable")

-- With no claim at all there is nobody to stand apart from.
check(SC.Combat.engagementAim(second, zombie, 1.2, 1000) == nil,
    "an unclaimed target produces no flanking detour")

-- Give the first companion the primary claim and the second the support claim.
SC.Combat.scoreTargets(first, nil, snapshotWith(0), nil)
local claimed = SC.Combat._claimTargetForTests
if type(claimed) == "function" then
    claimed(zombie, first, 1000, "cohort-flank", "primary", "attack", 1.0)
    claimed(zombie, second, 1000, "cohort-flank", "support", "tracking", 1.1)

    -- The committed attacker keeps the line it already had.
    check(SC.Combat.engagementAim(first, zombie, 1.2, 1000) == nil,
        "the first attacker is not moved aside for the newcomer")

    -- The newcomer, almost on the same bearing, is sent to the far side.
    local aimX, aimY = SC.Combat.engagementAim(second, zombie, 1.2, 1000)
    check(aimX ~= nil and aimY ~= nil,
        "a second attacker on the same bearing is given a flank")
    check(aimX > 20.5,
        "the flank is on the far side of the zombie from the first attacker: "
            .. tostring(aimX))
    local span = math.sqrt((aimX - 20.5) ^ 2 + (aimY - 20.5) ^ 2)
    check(math.abs(span - 1.2) < 0.001,
        "the flank stands at weapon spacing, not on top of the zombie: " .. tostring(span))

    -- Already on opposite sides: a working approach is left alone.
    second.x, second.y = 21.6, 20.5
    check(SC.Combat.engagementAim(second, zombie, 1.2, 1000) == nil,
        "companions already apart are not shuffled around further")

    -- A third recruited fighter is a reserve claim, but a zombie in open
    -- ground has another side to attack from. It must not wait for the first
    -- two to finish while a companion is being bitten.
    local third = character("sc-flank-third", 19.3, 20.5)
    local thirdRole = claimed(zombie, third, 1000, "cohort-flank",
        nil, "tracking", 1.2)
    check(thirdRole == "reserve", "the third fighter starts as reserve")
    local thirdX, thirdY = SC.Combat.engagementAim(third, zombie, 1.2, 1000)
    check(thirdX ~= nil and math.abs(thirdY - 20.5) > 0.8,
        "a reserve finds a third open strike lane rather than the occupied two")
    check(SC.Combat.shouldYieldEngagement(third, zombie, 1.2, 1000) == false,
        "a reserve with a clear third lane may join the fight")
    check(SC.Combat._roleMayAttackForTests(third, "reserve", nil,
        { kind = "melee" }, { actor = zombie, distanceSq = 2.0 },
        { immediateCount = 1 }) == true,
        "a reserve in melee range may strike through a clear friendly-fire lane")
    openEverywhere = false
    check(SC.Combat.shouldYieldEngagement(third, zombie, 1.2, 1000) == true,
        "without a proven third route the reserve yields the shared lane")
    third.x, third.y = 16.5, 20.5
    check(SC.Combat.shouldYieldEngagement(third, zombie, 1.2, 1000) == false,
        "a distant reserve may approach before the crowded-lane check")
    third.x, third.y = 19.3, 20.5
    openEverywhere = true

    -- Ground that is not provably open is never crossed to flank.
    second.x, second.y = 19.4, 20.6
    openEverywhere = false
    check(SC.Combat.engagementAim(second, zombie, 1.2, 1000) == nil,
        "a flank across unproven ground is refused")
    openEverywhere = true
end
SC.Navigation.openSegment = priorOpenSegment

-- A pushed-down zombie can fail character CanSee even though its occupied
-- square is visible. The short floor-sight fallback must remain local and
-- reject an unseen square, an upright zombie, or one outside pursuit range.
local sightActor = character("sc-floor-sight", 40.5, 40.5)
local sightZombie = character("z-floor-sight", 41.5, 40.5, "IsoZombie")
function sightZombie:isOnFloor() return true end
local priorCanSee = U.canSee
U.canSee = function(_, value) return value == sightZombie:getSquare() end
check(SC.Combat._canSeeCombatTargetForTests(sightActor, sightZombie,
    sightZombie:getSquare(), 1) == true,
    "a nearby fallen zombie remains visible by square LOS")
U.canSee = function() return false end
check(SC.Combat._canSeeCombatTargetForTests(sightActor, sightZombie,
    sightZombie:getSquare(), 1) == false,
    "a blocked square does not admit a blind floor attack")
U.canSee = priorCanSee

-- The grounded pair keeps one finisher while their relative distance changes
-- during the sidestep. After the short lease it may choose again.
local fallen = character("z-grounded-lane", 25.5, 25.5, "IsoZombie")
function fallen:isOnFloor() return true end
local closer = character("sc-grounded-closer", 24.8, 25.5)
local farther = character("sc-grounded-farther", 24.2, 25.5)
local laneClaim = SC.Combat._groundedLaneClaimForTests
local claim, created = laneClaim(farther, fallen, closer, "support", 1000)
check(created == true and claim.finisher == closer and claim.yielder == farther,
    "the farther companion initially yields the grounded finishing lane")
farther.x, closer.x = 25.0, 23.8
local held, changed = laneClaim(closer, fallen, farther, "support", 1100)
check(changed == false and held == claim and held.yielder == farther,
    "distance reversal cannot swap finisher while the lane claim is live")
claim.goalX, claim.goalY = 25.0, 26.8
local previousOpen = SC.Navigation.openSegment
SC.Navigation.openSegment = function() return true end
local retained = SC.Combat._retainGroundedLaneActionForTests(farther, fallen,
    { kind = "approach", score = 10 }, 1200)
check(retained.kind == "kite" and retained.floorLaneYield == true
        and retained.moveY > 0,
    "the yielding companion continues to its clear side instead of re-approaching")
SC.Navigation.openSegment = function() return false end
local blockedRetain = SC.Combat._retainGroundedLaneActionForTests(farther, fallen,
    { kind = "approach", score = 10 }, 1200)
check(blockedRetain.kind == "hold_range",
    "an invalidated side route holds instead of crossing an unproven tile")
SC.Navigation.openSegment = previousOpen
local renewed, renewedNow = laneClaim(closer, fallen, farther, "support", 3000)
check(renewedNow == true and renewed.yielder == closer,
    "an expired lane claim permits a new finisher decision")
previousOpen = SC.Navigation.openSegment
SC.Navigation.openSegment = function() return false end
check(SC.Combat._groundedLaneYieldForTests(farther, fallen, closer, {}, 1.5) == nil,
    "a grounded sidestep must not cross unproven ground")
SC.Navigation.openSegment = function() return true end
local stepX, stepY = SC.Combat._groundedLaneYieldForTests(farther, fallen,
    closer, {}, 1.5)
check(stepX ~= nil and stepY ~= nil,
    "a loaded, pathable sidestep can clear the finishing lane")
SC.Navigation.openSegment = previousOpen

-- T06: a companion being bitten is a companion who needs help. isGrabbed only
-- becomes true once a grapple or synthetic pin exists, so during the bite
-- itself -- exactly when help is wanted -- the victim did not register as
-- pinned, nobody was given rescue priority, and the zombie stayed an ordinary
-- low-scoring target that nobody came to deal with.
local ZA = SC.ZombieAttack
check(type(ZA) == "table" and type(ZA.underAttack) == "function",
    "the under-attack query is reachable")

local victim = character("sc-bitten", 30.5, 30.5)
check(ZA.underAttack(victim, 1000) == false,
    "a companion nobody is attacking is not under attack")
check(ZA.underAttack(nil, 1000) == false, "a missing actor is tolerated")

local biter = character("z-biter", 31.4, 30.5, "IsoZombie")
local remembered = ZA._rememberPairForTests
if type(remembered) == "function" then
    remembered(biter, victim, 1000)
    check(ZA.underAttack(victim, 1100) == true,
        "a companion a zombie is attacking is under attack straight away")
    check(ZA.underAttack(victim, 1000 + 100000) == false,
        "the state expires rather than sticking")
end

-- The rescue itself: a bystander must see the bitten ally as pinned.
local bystander = character("sc-bystander", 28.5, 30.5)
local allySnapshot = { allies = { { actor = victim } }, threats = {} }
if type(remembered) == "function" then
    remembered(biter, victim, U.nowMs())
    local pinned = SC.Combat._pinnedAllies(bystander, allySnapshot)
    local sawVictim = false
    for _, ally in ipairs(pinned) do if ally == victim then sawVictim = true end end
    check(sawVictim, "a bystander sees the bitten ally as needing help")
    check(SC.Combat._rescuing(bystander, biter, pinned) == true,
        "the zombie doing the biting is a rescue target")
    -- The victim itself is not its own rescue case.
    local ownPinned = SC.Combat._pinnedAllies(victim, allySnapshot)
    check(#ownPinned == 0, "a companion is not rescuing itself")
end

-- T07 note: the claim-penalty waiver for a rescue is pinned in the static gate
-- rather than exercised here. scoreTargets declined to produce a record for a
-- synthetic zombie in this fixture and a test that quietly skips is worse than
-- no test, so it is asserted on the source instead and said so plainly. The
-- rescue detection it depends on is covered for real by T06 above.

-- T08: a doorway, corner or corridor offers exactly one place to stand and
-- swing. Walking in anyway put two companions on the same tile -- the playtest
-- log has two of them at 6011.5,5217.5 to the decimal -- where they shoulder
-- each other and neither can act, with the zombie free to bite either.
if type(SC.Combat._claimTargetForTests) == "function" then
    local penned = character("z-penned", 40.5, 40.5, "IsoZombie")
    local holder = character("sc-lane-holder", 39.5, 40.5)
    local latecomer = character("sc-lane-late", 39.4, 40.6)
    SC.Combat._claimTargetForTests(penned, holder, 1000, "cohort-lane", "primary", "attack", 1.0)
    SC.Combat._claimTargetForTests(penned, latecomer, 1000, "cohort-lane", "support", "tracking", 1.1)

    local openFar = true
    local priorOpen = SC.Navigation.openSegment
    SC.Navigation.openSegment = function() return openFar end

    -- Room on the far side: both can fight, nobody yields.
    check(SC.Combat.shouldYieldEngagement(latecomer, penned, 1.2, 1000) == false,
        "with a free far side the second attacker does not yield")

    -- No way round: the newcomer holds off instead of sharing the tile.
    openFar = false
    check(SC.Combat.shouldYieldEngagement(latecomer, penned, 1.2, 1000) == true,
        "with only one lane the second attacker yields")

    -- The companion already there never yields to the newcomer.
    check(SC.Combat.shouldYieldEngagement(holder, penned, 1.2, 1000) == false,
        "the companion already engaged keeps its place")

    -- A partner still walking in from across the room is not holding the lane.
    holder.x, holder.y = 30.5, 40.5
    check(SC.Combat.shouldYieldEngagement(latecomer, penned, 1.2, 1000) == false,
        "a distant partner does not reserve the only lane")
    holder.x, holder.y = 39.5, 40.5

    -- Already fighting from opposite sides: that is working, leave it be.
    latecomer.x, latecomer.y = 41.6, 40.5
    check(SC.Combat.shouldYieldEngagement(latecomer, penned, 1.2, 1000) == false,
        "companions already apart are not told to stand down")

    SC.Navigation.openSegment = priorOpen
end

-- Review 01: the incoming forecast read closingSpeed from the snapshot, but
-- combat wrote it onto utility.copyShallow(threat) -- a copy. The observation
-- never carried it, so the forecast was dead in the game while the old fixture
-- passed by inserting the fields by hand. Measure it the way perception does.
local motionSample = SC.Senses._sampleThreatMotionForTests
check(type(motionSample) == "function", "perception measures contact motion")

local watcher = character("sc-motion-watcher", 10.5, 10.5)
local runner = character("z-motion-runner", 20.5, 10.5, "IsoZombie")
local motionState = {}
local motionThreats = { { actor = runner } }

-- First look establishes the track; nothing can be known from one sample.
motionSample(watcher, motionState, motionThreats, 1000)
check(motionThreats[1].closingSpeed == nil,
    "one observation is not enough to call something incoming")

-- The zombie closes four tiles in half a second.
runner.x = 16.5
motionSample(watcher, motionState, motionThreats, 1500)
check((tonumber(motionThreats[1].closingSpeed) or 0) > 0,
    "a contact that moved closer is measured as closing: "
        .. tostring(motionThreats[1].closingSpeed))
check((tonumber(motionThreats[1].timeToImpactMs) or -1) > 0,
    "a closing contact has an estimated arrival")

-- The forecast now reaches the model from the observation alone.
local derived = SC.CombatThreatModel.derive({
    immediateCount = 0, closeThreatCount = 0, closeImmediateCount = 0,
    occupiedThreatSectors = 0, visibleCount = 1, threats = motionThreats,
    escapeSquares = {}, horizonMs = 60000,
})
check(derived.incomingCount == 1 and derived.incomingPressure > 0,
    "a measured approach reaches the incoming forecast: "
        .. tostring(derived.incomingCount))

-- The observer walking at a standing crowd is not the crowd chasing anybody.
local walker = character("sc-motion-walker", 40.5, 10.5)
local idle = character("z-motion-idle", 50.5, 10.5, "IsoZombie")
local walkState = {}
local walkThreats = { { actor = idle } }
motionSample(walker, walkState, walkThreats, 1000)
walker.x = 46.5
motionSample(walker, walkState, walkThreats, 1500)
check(walkThreats[1].closingSpeed == nil,
    "walking toward a standing crowd is not the crowd advancing")

-- Review 05: one actor may hold one slot. A support promoted to primary used
-- to renew with its stale role and end up in both, leaving a phantom holder
-- that blocked a third companion.
if type(SC.Combat._claimTargetForTests) == "function" then
    local slotZombie = character("z-slots", 60.5, 10.5, "IsoZombie")
    local slotA = character("sc-slot-a", 59.5, 10.5)
    local slotB = character("sc-slot-b", 61.5, 10.5)
    -- Stagger them, so A's claim lapses while B's is still live. Claimed at the
    -- same moment they expire together and no promotion ever happens, which is
    -- how this fixture quietly proved nothing the first time.
    local lease = SC.Config.get("runtime", "combatEngagementLeaseMs") or 2000
    SC.Combat._claimTargetForTests(slotZombie, slotA, 0, "cohort-slots", "primary", "attack", 1.0)
    SC.Combat._claimTargetForTests(slotZombie, slotB, lease * 0.5, "cohort-slots", "support", "tracking", 1.1)
    -- Past A's expiry, inside B's: B is promoted to primary.
    local lapsed = lease + 100
    -- B renews asking for the role it used to have. Without the fix that
    -- writes B into support while it is still primary.
    SC.Combat._claimTargetForTests(
        slotZombie, slotB, lapsed, "cohort-slots", "support", "committed", 1.1)
    local partner = SC.Combat.claimPartner(slotZombie, slotB, lapsed)
    check(partner ~= slotB, "a companion is never its own engagement partner")
    -- A third companion must find the support slot free, not blocked by a
    -- phantom holder that is really the primary wearing two hats.
    local slotC = character("sc-slot-c", 60.5, 11.5)
    local thirdRole = SC.Combat._claimTargetForTests(
        slotZombie, slotC, lapsed, "cohort-slots", nil, "tracking", 1.2)
    check(thirdRole ~= "reserve",
        "a third companion can take a support slot nobody is really in: "
            .. tostring(thirdRole))
end

-- Review 04: the unaligned fallback ignored other companions' reservations, so
-- two of them were handed the same tile to run to and the second quietly took
-- over the first's booking while the first kept its assignment.
--
-- These assert plan consistency, which is worth holding, but they do NOT
-- isolate the ownership fix: in this fixture the second companion is already
-- refused for an unrelated reason, so reverting the fix still passes. The
-- ownership checks themselves are pinned in the static gate and said so there.
if type(SC.Combat._sharedRetreatSquareForTests) == "function" then
    local retreat = SC.Combat._sharedRetreatSquareForTests
    local runnerA = character("sc-retreat-a", 70.5, 10.5)
    local runnerB = character("sc-retreat-b", 70.5, 11.5)
    local onlySquare = square(68, 10, 0)
    local escapeOnly = { escapeSquares = { { square = onlySquare, danger = 0 } } }
    -- The plan is internal and shared by cohort, so both companions in one
    -- cohort are competing for the same booking.
    local firstSquare = retreat(runnerA, { cohortKey = "cohort-retreat" },
        escapeOnly, nil, 1000, nil, nil)
    check(firstSquare == onlySquare, "the first companion takes the only way out")

    local secondSquare, plan, secondReason = retreat(runnerB,
        { cohortKey = "cohort-retreat" }, escapeOnly, nil, 1000, nil, nil)
    check(secondSquare == nil,
        "the second companion is not sent to the same tile: " .. tostring(secondReason))
    check(type(plan) == "table" and plan.assignments[runnerA] == onlySquare,
        "the first companion keeps the tile it booked")
    check(type(plan) == "table"
            and plan.reserved[SC.GameplayUtil.squareKey(onlySquare)] == runnerA,
        "the reservation still names the companion that holds it")
end

-- A shared plan must distinguish a fight the team can give ground through
-- from one it should leave. These are bounded snapshots, not world scans.
local squad = SC.CombatSquad
local originalUsable = SC.Combat.primaryWeaponUsable
local originalOpen = SC.Navigation.openSegment
SC.Combat.primaryWeaponUsable = function() return true end
SC.Navigation.openSegment = function() return true end
local function groupFight(memberCount, threatCount, start)
    squad.reset()
    local leader = character("squad-leader-" .. tostring(start), start, 80)
    local allies = {}
    for index = 2, memberCount do
        local ally = character("squad-ally-" .. tostring(start) .. ":" .. index,
            start + (index % 3) * 0.8, 80 + math.floor(index / 3) * 0.8)
        allies[#allies + 1] = { actor = ally, relationship = "party_ally",
            health = 100 }
    end
    local threats = {}
    for index = 1, threatCount do
        local angle = (index - 1) * 2 * math.pi / threatCount
        local x, y = start + math.cos(angle) * 3,
            80 + math.sin(angle) * 3
        local zombie = character("squad-zombie-" .. tostring(start) .. ":" .. index,
            x, y, "IsoZombie")
        threats[#threats + 1] = { actor = zombie, x = x, y = y,
            z = 0, visible = true, obstructed = false, posture = "upright",
            distanceSq = 9 }
    end
    local snapshot = { allies = allies, threats = threats }
    local plan = squad.forActor(leader, player, snapshot,
        "party:combat-test:home", start * 100)
    return leader, snapshot, plan
end

local solo = character("squad-solo", 130, 80)
check(squad.forActor(solo, player, { allies = {}, threats = {
    { actor = nearA, x = 130.8, y = 80, z = 0, visible = true },
} }, "party:combat-test:home", 1000) == nil,
    "solo fighters keep their local combat behavior")
local three, threeSnapshot, threePlan = groupFight(3, 6, 140)
-- Horde plan phase 3 (user decision 2026-11-13): a fit fighter holds two
-- zombies, so three facing six hold their ground; it was give_ground.
check(threePlan and threePlan.mode == "engage" and threePlan.capable == 3,
    "three armed companions facing six hold their ground, two each")
local exchange = snapshotWith(0)
exchange.threats = { exchange.threats[1] }
exchange.immediateAttackers = { exchange.threats[1] }
exchange.immediateCount, exchange.closeImmediateCount = 1, 1
exchange.closeThreatCount, exchange.directionalPressure = 1, 1.8
exchange.localPressure = SC.CombatThreatModel.localPressure(1, 1, 1)
exchange.squadPlan = { mode = "give_ground", supportCount = 2 }
local exchangeActions = SC.Combat._actionUtilitiesForTests(
    fighter, player, exchange, exchange.threats[1], weapon,
    nil, { combatDoctrine = "close_defense", morale = 70 }, nil)
local retreatScore, strikeScore = -math.huge, -math.huge
for _, action in ipairs(exchangeActions or {}) do
    if action.kind == "retreat" then retreatScore = action.score end
    if action.kind == "melee" or action.kind == "shove" then
        strikeScore = math.max(strikeScore, action.score)
    end
end
check(strikeScore > retreatScore,
    "giving ground still permits a healthy fighter to strike at a safe opening")
local _, _, threeEight = groupFight(3, 8, 160)
check(threeEight and threeEight.mode == "give_ground",
    "three armed companions facing eight still fight while yielding ground")
local hurtLeader, hurtSnapshot = groupFight(3, 8, 170)
hurtSnapshot.allies[1].health = 35
squad.reset()
local hurtPlan = squad.forActor(hurtLeader, player, hurtSnapshot,
    "party:combat-test:home", 17001)
check(hurtPlan and hurtPlan.capable == 2 and hurtPlan.mode == "disengage",
    "an injured fighter is not counted as usable support against eight")
local _, _, fiveTen = groupFight(5, 10, 180)
check(fiveTen and fiveTen.mode == "engage",
    "five armed companions facing ten hold their ground, two each")
local fiveLeader, fiveSnapshot, fiveTwelve = groupFight(5, 12, 200)
check(fiveTwelve and fiveTwelve.mode == "give_ground",
    "five armed companions facing twelve do not auto-disengage")
local cachedPlan = squad.forActor(fiveLeader, player, fiveSnapshot,
    "party:combat-test:home", 20100)
check(cachedPlan and cachedPlan.refreshedAt == fiveTwelve.refreshedAt,
    "the shared plan is reused inside its 250 millisecond planning window")
local refreshedPlan = squad.forActor(fiveLeader, player, fiveSnapshot,
    "party:combat-test:home", 20260)
check(refreshedPlan and refreshedPlan.refreshedAt == 20260,
    "the plan refreshes after 250 milliseconds")
local _, _, fiveThirteen = groupFight(5, 13, 220)
check(fiveThirteen and fiveThirteen.mode == "disengage",
    "a larger crowd makes the same team disengage")
local crowdedFinisher = { threats = {
    threeSnapshot.threats[1],
    { actor = threeSnapshot.threats[2].actor, x = 140.8, y = 80,
        z = 0, posture = "upright", obstructed = false },
} }
check(squad.safeFinisher(three, crowdedFinisher.threats[1].actor,
    crowdedFinisher) == false,
    "a surrounding upright attacker blocks a floor finisher")
local quietFinisher = { threats = {
    { actor = threeSnapshot.threats[1].actor, x = 143, y = 80,
        z = 0, posture = "downed" },
    { actor = threeSnapshot.threats[2].actor, x = 140.6, y = 80,
        z = 0, posture = "downed" },
} }
check(squad.safeFinisher(three, quietFinisher.threats[1].actor,
    quietFinisher) == true,
    "a second grounded zombie does not block a safe finisher")
quietFinisher.threats[2].gettingUp = true
check(squad.safeFinisher(three, quietFinisher.threats[1].actor,
    quietFinisher) == true,
    "a zombie still on the ground while getting up leaves a finisher opening")
quietFinisher.threats[2].posture = "upright"
check(squad.safeFinisher(three, quietFinisher.threats[1].actor,
    quietFinisher) == false,
    "the opening closes as soon as the other zombie is upright")

local crowdFront = {}
for index = 1, 4 do
    crowdFront[index] = { actor = character("front-" .. index,
        241 + index * 0.1, 80 + index * 0.1, "IsoZombie"),
        x = 241 + index * 0.1, y = 80 + index * 0.1,
        z = 0, posture = "upright" }
end
local reachableFront = SC.CombatThreatModel.reachable(crowdFront, 240, 80, 0)
check(reachableFront.close == 4 and reachableFront.surrounded == false,
    "four zombies on one side are pressure, not encirclement")
local ring = {}
for index = 1, 4 do
    local angle = (index - 1) * math.pi * 0.5
    ring[index] = { actor = character("ring-" .. index,
        240 + math.cos(angle), 80 + math.sin(angle), "IsoZombie"),
        x = 240 + math.cos(angle), y = 80 + math.sin(angle), z = 0 }
end
check(SC.CombatThreatModel.reachable(ring, 240, 80, 0).surrounded == true,
    "a four-sided ring is actual encirclement")
ring[1].obstructed = true
check(SC.CombatThreatModel.reachable(ring, 240, 80, 0).surrounded == false,
    "a solid barrier opens the encirclement assessment")
ring[1].obstructed = false
ring[2].posture = "downed"
ring[3].posture = "crawler"; ring[3].x = 243
check(SC.CombatThreatModel.reachable(ring, 240, 80, 0).close == 2,
    "downed and distant crawling zombies do not inflate reachable pressure")
local flankActor = character("squad-flank", 250, 80)
local flankTarget = character("squad-flank-target", 252, 80, "IsoZombie")
local flankBlocker = character("squad-flank-blocker", 251, 80, "IsoZombie")
check(squad.safePosition(flankActor, flankTarget, 252, 81, 0, {
    threats = { { actor = flankBlocker, x = 251, y = 80, z = 0,
        posture = "upright" } }, allies = {},
}, 25000) == false,
    "a flank is refused when the path crosses another upright zombie")
local laneActor = character("upright-lane-actor", 260, 80)
local laneTarget = character("upright-lane-target", 263, 80, "IsoZombie")
local laneBlocker = character("upright-lane-blocker", 261, 80)
local laneX, laneY = SC.Combat._uprightLaneYieldForTests(laneActor,
    laneTarget, laneBlocker, { threats = {}, allies = {
        { actor = laneBlocker },
    } }, 25000)
check(laneX ~= nil and laneY ~= nil and math.abs(laneY) >= 0.45
    and not SC.Combat.friendlyFireBlocked(laneActor, laneTarget, { kind = "melee",
        allies = { laneBlocker }, originX = 260 + laneX, originY = 80 + laneY }),
    "a fighter whose melee lane is blocked steps to a spot it can swing from")
squad.reset()
local granted = 0
for index = 1, 10 do
    if squad.positionProbe(26000) then granted = granted + 1 end
end
check(granted == 8, "a frame grants at most eight costly position proofs")
do
    -- With one proof left, the old executor proved the flank in its yield
    -- check, then tried to prove it again after exhausting the shared budget.
    -- It consequently used the precomputed centre vector into its partner.
    local target = character("budget-target", 300, 80, "IsoZombie")
    local primary = character("budget-primary", 299, 80)
    local support = character("budget-support", 298.9, 80.1)
    local priorNow, priorMove, priorSpacing = U.nowMs, U.move, SC.Combat.meleeSpacing
    U.nowMs = function() return 30000 end
    SC.Combat.meleeSpacing = function() return { desired = 1.2 } end
    local moved
    U.move = function(_, _, intent) moved = intent return true end
    SC.Navigation.openSegment = function() return true end
    SC.Combat._claimTargetForTests(target, primary, 30000, "budget-cohort", "primary", "attack", 1)
    SC.Combat._claimTargetForTests(target, support, 30000, "budget-cohort", "support", "tracking", 1.1)
    squad.reset()
    for _ = 1, 7 do check(squad.positionProbe(30000), "reserve a shared proof for another fighter") end
    local acted = SC.Combat._executeForTests(support, nil, { threats = {}, allies = {} },
        { actor = target }, { item = weaponItem, equipped = true },
        { kind = "approach", moveX = 0.1, moveY = 0, microSteered = true }, {}, {})
    check(acted and moved and moved.action == "combat_approach" and moved.dx > 2,
        "an approach retains its proven flank when the final shared proof is consumed")
    check(not squad.positionProbe(30000), "flank retention does not exceed the eight-proof frame budget")
    U.nowMs, U.move, SC.Combat.meleeSpacing = priorNow, priorMove, priorSpacing
end
do
    -- An approach towards a zombie on a friend walks to the clear spot the
    -- swing-spot planner gives, and may close to just inside its ring.
    local target = character("spot-target", 340, 80, "IsoZombie")
    local actor = character("spot-actor", 338, 80)
    local priorNow, priorMove, priorSpacing = U.nowMs, U.move, SC.Combat.meleeSpacing
    local priorSpot = SC.Combat.approachSwingSpot
    U.nowMs = function() return 50000 end
    SC.Combat.meleeSpacing = function() return { desired = 1.2 } end
    local moved, asked
    U.move = function(_, _, intent) moved = intent return true end
    SC.Combat.approachSwingSpot = function(who, _, _, zombie, spacing)
        asked = who == actor and zombie == target and spacing == 1.2
        return 340, 81, 1.0
    end
    local function approach()
        moved = nil
        squad.reset()
        return SC.Combat._executeForTests(actor, nil, { threats = {}, allies = {} },
            { actor = target }, { item = weaponItem, equipped = true },
            { kind = "approach", moveX = 2, moveY = 0, microSteered = true }, {}, {})
    end
    local acted = approach()
    check(acted and asked and moved and moved.action == "combat_approach"
        and math.abs(moved.dx - 2) < 1e-6 and math.abs(moved.dy - 1) < 1e-6
        and math.abs(moved.combatMinimumDistance - 0.75) < 1e-6,
        "an approach to a zombie on a friend walks to the clear spot, closing inside its ring")
    SC.Combat.approachSwingSpot = function() return nil end
    acted = approach()
    check(acted and moved and moved.dx == 2 and moved.dy == 0 and moved.combatMinimumDistance == 1.2,
        "without a clear spot the approach is unchanged")
    SC.Combat.approachSwingSpot = priorSpot
    U.nowMs, U.move, SC.Combat.meleeSpacing = priorNow, priorMove, priorSpacing
end
SC.Combat.primaryWeaponUsable = originalUsable
SC.Navigation.openSegment = originalOpen
squad.reset()

do
    local actor = character("facing-stability", 320, 80)
    local east = character("facing-east", 321.2, 80, "IsoZombie")
    local west = character("facing-west", 318.8, 80, "IsoZombie")
    function actor:getForwardDirectionX() return self.fx or 1 end
    function actor:getForwardDirectionY() return 0 end
    local see = U.canSee
    U.canSee = function() return true end
    local snapshot = { threats = {
        { actor = east, visible = true, distanceSq = 1.44 },
        { actor = west, visible = true, distanceSq = 1.44 },
    }, allies = {}, reachableImmediateCount = 2, encircled = false }
    local state = { target = east, targetCommitUntil = 30650 }
    for now = 30000, 32400, 100 do
        local scored = SC.Combat.scoreTargets(actor, nil, snapshot, state.target)
        check(#scored == 2, "the two surrounding contacts remain live candidates")
        local chosen = SC.Combat._selectDoctrineTargetForTests(actor, scored, nil,
            snapshot, { combatDoctrine = "weapons_free" }, state, now)
        check(chosen and chosen.actor == east,
            "turning toward one of two equal contacts must not promote the other rear contact every pulse")
        state.target, actor.fx = chosen.actor, chosen.actor == east and 1 or -1
    end
    snapshot.threats[2].attacking = true
    state.targetCommitUntil = 33000
    local scored = SC.Combat.scoreTargets(actor, nil, snapshot, state.target)
    local chosen = SC.Combat._selectDoctrineTargetForTests(actor, scored, nil,
        snapshot, { combatDoctrine = "weapons_free" }, state, 32500)
    check(chosen and chosen.actor == east,
        "an equal-range attacker cannot bypass the short commitment on every scan")
    state.targetCommitUntil = 32499
    local proposedCommit
    chosen, proposedCommit = SC.Combat._selectDoctrineTargetForTests(actor, scored, nil,
        snapshot, { combatDoctrine = "weapons_free" }, state, 32500)
    check(chosen and chosen.actor == west, "a newly attacking rear contact can still interrupt the incumbent")
    check(state.targetCommitUntil == 32499 and proposedCommit > 32500,
        "a provisional doctrine target cannot indefinitely extend the actual incumbent's commitment")
    snapshot.threats[1].attacking = true
    scored = SC.Combat.scoreTargets(actor, nil, snapshot, state.target)
    chosen = SC.Combat._selectDoctrineTargetForTests(actor, scored, nil,
        snapshot, { combatDoctrine = "weapons_free" }, state, 32600)
    check(chosen and chosen.actor == east,
        "two equally urgent attackers do not continually interrupt each other")
    snapshot.threats[1].attacking = false
    local close = { actor = west, visible = true, distanceSq = 0.36, score = 100 }
    local incumbent = { actor = east, visible = true, distanceSq = 1.44, score = 90 }
    chosen = SC.Combat._selectDoctrineTargetForTests(actor, { close, incumbent }, nil,
        snapshot, { combatDoctrine = "weapons_free" },
        { target = east, targetCommitUntil = 34000 }, 32600)
    check(chosen and chosen.actor == west, "a body-contact threat still breaks the short commitment immediately")
    local combatState = SC.Combat.peek(actor)
    combatState.target = east
    snapshot.threats[2].attacking = false
    snapshot.immediateAttackers = { snapshot.threats[2], snapshot.threats[1] }
    check(SC.Combat.facingThreat(actor, snapshot).actor == east,
        "a failed movement safety hold faces the same viable engagement, not the first scan entry")
    snapshot.threats[2].attacking = true
    check(SC.Combat.facingThreat(actor, snapshot).actor == east,
        "a safety hold does not oscillate between two equally close threats")
    snapshot.threats[2].distanceSq = 0.36
    check(SC.Combat.facingThreat(actor, snapshot).actor == west,
        "a safety hold still faces a higher-tier body-contact threat")
    snapshot.threats[2].attacking = false
    snapshot.threats = { snapshot.threats[2] }
    check(SC.Combat.facingThreat(actor, snapshot).actor == west,
        "a target missing from fresh sight is not kept as the safety-hold facing")
    U.canSee = see
end

do
    local actor = character("forward-gait-handoff", 350, 80)
    local target = character("forward-gait-enemy", 352, 80, "IsoZombie")
    local priorNow, priorMove = U.nowMs, U.move
    local now, intent = 40000, nil
    U.nowMs = function() return now end
    U.move = function(_, _, value) intent = value return true end
    local state = { forwardRetreatTarget = target, forwardRetreatUntil = 40650 }
    for _, kind in ipairs({ "approach", "kite", "backstep" }) do
        local ok = SC.Combat._executeForTests(actor, nil, { threats = {}, allies = {} },
            { actor = target }, { item = weaponItem, equipped = true },
            { kind = kind, moveX = -0.4, moveY = 0.3 }, {}, state)
        check(ok and intent.dx == -0.4 and intent.dy == 0.3,
            "the forward-gait handoff keeps the selected spacing action and exact vector")
        check(intent.weaponReady == false and intent.keepFacing == false and intent.facingTarget == nil,
            "repositioning cannot immediately steal facing back from a forward escape")
        check(intent.allowMovingTurn == true,
            "a forward-gait handoff keeps moving through a turn instead of waiting beside its pursuer")
    end
    now = 40651
    SC.Combat._executeForTests(actor, nil, { threats = {}, allies = {} }, { actor = target },
        { item = weaponItem, equipped = true }, { kind = "backstep", moveX = -1, moveY = 0 }, {}, state)
    check(intent.keepFacing == true and intent.weaponReady == true,
        "a quiet interval restores ordinary aimed backpedaling")
    now = 40100
    local strikeState = { forwardRetreatTarget = target, forwardRetreatUntil = 40650 }
    local acted = SC.Combat._executeForTests(actor, nil, { threats = {}, allies = {} },
        { actor = target }, { item = weaponItem, equipped = true }, { kind = "melee" }, {}, strikeState)
    check(acted and intent.action == "attack_melee" and strikeState.forwardRetreatUntil == nil,
        "an available attack preempts the facing interval immediately and clears it")
    U.nowMs, U.move = priorNow, priorMove
end

do
    local actor=character("sc-withdrawal",10.5,10.5)
    local opponent=character("sc-withdrawal-opponent",12,10.5)
    SC.Combat.scoreTargets(actor,nil,{threats={}},nil)
    SC.Combat.scoreTargets(opponent,nil,{threats={}},nil)
    local own,other=SC.Combat.peek(actor),SC.Combat.peek(opponent)
    own.active,own.target=true,opponent
    other.active,other.target=true,actor
    local swinging,canStop,stops,cancels,resets=false,false,0,0,0
    function actor:isAttackStarted() return swinging end
    function actor:setCompanionAimTarget(target) self.aim=target end
    actor.aim=opponent
    local oldStop,oldActorState=U.stop,U.actorState
    local oldNavigation,oldNative,oldSquad=SC.Navigation,SC.NativeActions,SC.CombatSquad
    local runtime={combatTarget=opponent,combatAction="aim",combatRole="primary"}
    U.stop=function() stops=stops+1;return canStop end
    U.actorState=function() return runtime end
    SC.Navigation={cancel=function(value) check(value==actor,"withdrawal cancels only its own route");cancels=cancels+1 end}
    SC.NativeActions={resetCombatEvents=function(value) check(value==actor,"withdrawal retires only its own receipts");resets=resets+1 end}
    SC.CombatSquad=nil
    swinging=true
    check(SC.Combat.disengage(actor,runtime)==false and stops==0 and SC.Combat.peek(actor)==own,
        "boarding cannot abort a committed native swing or discard its pending hit")
    swinging=false
    check(SC.Combat.disengage(actor,runtime)==false and SC.Combat.peek(actor)==own,
        "a rejected physical stop preserves the engagement for a safe retry")
    canStop=true
    check(SC.Combat.disengage(actor,runtime)==true and SC.Combat.peek(actor)==nil
        and actor.aim==nil and runtime.combatTarget==nil and runtime.combatAction==nil,
        "withdrawal clears the target, aim, route and published combat state")
    check(SC.Combat.peek(opponent)==other and other.target==actor and other.active,
        "withdrawal leaves the opponent's independent combat state intact")
    local priorStops=stops
    check(SC.Combat.disengage(actor,runtime)==true and stops==priorStops and cancels==1 and resets==1,
        "later boarding pulses do not repeatedly stop its new vehicle approach")
    function actor:getCompanionAimTarget() return self.aim end
    actor.aim=opponent
    check(SC.Combat.disengage(actor,runtime)==true and actor.aim==nil,
        "a cancelled owner cannot leave a native aim target behind after its Lua state was retired")
    U.stop,U.actorState=oldStop,oldActorState
    SC.Navigation,SC.NativeActions,SC.CombatSquad=oldNavigation,oldNative,oldSquad
    SC.Combat.reset(actor);SC.Combat.reset(opponent)
end
do
    local actor = character("sc-ranged-spacing", 0, 0)
    local target = character("z-ranged-spacing", 4, 0, "IsoZombie")
    local gun = { reach = 15 }
    function gun:getMaxRange() return self.reach end
    local ranged = { item = gun, ranged = true, range = 15, ammo = 8, equipped = true }
    local band = SC.Combat.rangedSpacing(actor, ranged, { combatSkill = 3 })
    check(band.firing > 3 and band.resume > band.firing and band.reload > band.firing,
        "firearms reserve separate firing, recovery and reload space")
    gun.reach = 3
    local short = SC.Combat.rangedSpacing(actor, ranged, { combatSkill = 3 })
    check(short.firing < 3 and short.resume < 3, "short modded guns keep their firing band inside actual reach")
    gun.reach = 15
    local navigation, queueApi = SC.Navigation, ISTimedActionQueue
    SC.Navigation = { combatVector = function() return -1, 0, true end }
    local state, shot = {}, { kind = "shoot", score = 80 }
    local threat = { actor = target, visible = true, obstructed = false }
    local snapshot = { threats = { threat } }
    actor.x, actor.y, target.y, target.z = 0, 0, 0, 0
    target.x = band.firing - 0.1
    local step = SC.Combat._rangedRepositionForTests(actor, snapshot, threat, ranged, nil,
        { combatSkill = 3 }, state, shot)
    check(step.rangedReposition and step.moveX < 0, "a gunner makes room before reaching grab distance")
    function target:isOnFloor() return true end
    local standing = character("z-standing-beside-prone", band.firing - 0.1, 0, "IsoZombie")
    local mixed = SC.Combat._rangedRepositionForTests(actor,
        { threats = { threat, { actor = standing, visible = true } } }, threat, ranged, nil,
        { combatSkill = 3 }, {}, shot)
    check(mixed.rangedReposition and mixed.spacingThreat == standing,
        "aiming at a prone target does not hide another upright zombie's closing pressure")
    function target:isOnFloor() return false end
    target.x = 8
    local focusState = { target = target }
    local focusedStep = SC.Combat._rangedRepositionForTests(actor,
        { threats = { threat, { actor = standing, visible = true } } }, threat, ranged, nil,
        { combatSkill = 3 }, focusState, shot)
    check(focusedStep.spacingThreat == standing and focusState.target == target,
        "a gunner kites away from the nearest upright zombie without changing its firing target")
    target.x = band.firing + 0.2
    check(SC.Combat._rangedRepositionForTests(actor, snapshot, threat, ranged, nil,
        { combatSkill = 3 }, state, shot).rangedReposition,
        "crossing the start boundary does not reverse a committed spacing move")
    local priorClock = SC_TEST_CLOCK
    SC_TEST_CLOCK = SC_TEST_CLOCK + 2300
    target.x = band.firing + 0.35
    check(SC.Combat._rangedRepositionForTests(actor, snapshot, threat, ranged, nil,
        { combatSkill = 3 }, state, shot) == shot,
        "adequate firing space ends an extended move instead of pursuing an unreachable ideal gap")
    SC_TEST_CLOCK = priorClock
    target.x = band.resume + 0.1
    check(SC.Combat._rangedRepositionForTests(actor, snapshot, threat, ranged, nil,
        { combatSkill = 3 }, state, shot) == shot and state.rangedReposition == nil,
        "the gunner stops repositioning at the resume boundary")
    target.x = (band.firing + band.reload) / 2
    ranged.jammed = true
    check(SC.Combat._rangedRepositionForTests(actor, snapshot, threat, ranged, nil,
        { combatSkill = 3 }, state, { kind = "unjam" }).rangedReposition,
        "clearing a firearm requests more space than an ordinary shot")
    local service = { kind = "unjam" }
    ISTimedActionQueue = { getTimedActionQueue = function()
        return { current = { gun = gun, Type = "ISRackFirearm" } }
    end }
    check(SC.Combat._rangedRepositionForTests(actor, snapshot, threat, ranged, nil,
        { combatSkill = 3 }, state, service) == service,
        "spacing never cancels the exact gun's native rack action")
    ISTimedActionQueue = { getTimedActionQueue = function()
        return { current = { Type = "ISInventoryTransferAction" },
            queue = { { Type = "ISInventoryTransferAction" }, { gun = gun, Type = "ISReloadWeaponAction" } } }
    end }
    check(SC.Combat._rangedRepositionForTests(actor, snapshot, threat, ranged, nil,
        { combatSkill = 3 }, state, service) == service,
        "native cartridge transfers retain the ownership of their queued gun reload")
    ISTimedActionQueue = nil
    SC.Navigation.combatVector = function() return nil end
    check(SC.Combat._rangedRepositionForTests(actor, snapshot, threat, ranged, nil,
        { combatSkill = 3 }, state, shot) == shot,
        "blocked spacing retains existing defence rather than issuing a blind move")
    local retreat = { kind = "retreat" }
    check(SC.Combat._rangedRepositionForTests(actor, snapshot, threat, ranged, nil,
        { combatSkill = 3 }, state, retreat) == retreat,
        "range calibration does not override survival withdrawal")
    SC.Navigation, ISTimedActionQueue = navigation, queueApi
    local policy = SC.Decision._ownerNeedsImmediatePreemptionForTests
    local crowd = { pressure = 8, threatCount = 5, immediateCount = 0 }
    check(not policy("native", crowd, {}, {}, { order = "stay" }, false, actor, nil, "reload"),
        "distant combat pressure does not preempt the gun's native reload")
    crowd.immediateCount = 1
    check(policy("native", crowd, {}, {}, { order = "stay" }, false, actor, nil, "reload"),
        "a real contact still preempts reloading")
    crowd.immediateCount = 0
    check(policy("native", crowd, {}, {}, { order = "retreat" }, false, actor, nil, "reload"),
        "an explicit withdrawal keeps priority over gun service")
end
do
    local actor = character("sc-walking-reload", 0, 0)
    local target = character("z-walking-reload", 4, 0, "IsoZombie")
    local gun = {}
    function gun:getMaxRange() return 15 end
    function actor:getPrimaryHandItem() return gun end
    local active = { Type = "ISReloadWeaponAction", character = actor, gun = gun,
        stopOnWalk = false, stopOnRun = true }
    local oldQueue, oldNavigation, oldMove, oldNative = ISTimedActionQueue, SC.Navigation, U.move, SC.NativeActions
    local oldService = SC.NativeCombatActions
    SC.NativeCombatActions = { serviceKind = function() return "reload", active end,
        releaseCompletedInput = function() return true end }
    ISTimedActionQueue = { queues = { [actor] = { current = active } } }
    SC.Navigation = { combatVector = function() return -1, 0, true end }
    local moves, holds = 0, 0
    SC.NativeActions = { holdCombatPosition = function() holds = holds + 1 return true end }
    U.move = function(owner, mode, intent)
        moves = moves + 1
        check(owner == actor and mode == "walk" and intent.dx < 0
            and intent.firearmService == active and intent.weapon == gun,
            "reload movement walks away and retains the exact native action receipt")
        return true
    end
    local snapshot = { threats = { { actor = target, visible = true } } }
    check(SC.Combat.updateRangedService(actor, snapshot) and moves == 1,
        "a nearby zombie permits a walking retreat during reload")
    target.x = 25
    check(not SC.Combat.updateRangedService(actor, snapshot) and moves == 1 and holds == 1,
        "sufficient separation stops the reload walk instead of wandering indefinitely")
    target.x = 4
    SC.Navigation.combatVector = function() return nil end
    check(not SC.Combat.updateRangedService(actor, snapshot) and moves == 1 and holds == 2,
        "a blocked reload step holds position without cancelling native service")
    U.move, SC.NativeActions = oldMove, oldNative
    SC.NativeCombatActions = oldService
    SC.Navigation, ISTimedActionQueue = oldNavigation, oldQueue
    SC.Combat.reset(actor)
end
do
    local actor = character("sc-nearer-gun-target", 0, 0)
    local gun = U.copyShallow(weapon)
    gun.ranged, gun.range, gun.ammo, gun.maxAmmo = true, 15, 8, 15
    local function shotScore(distance)
        local zombie = character("z-shot-distance-" .. distance, distance, 0, "IsoZombie")
        local actions = SC.Combat._actionUtilitiesForTests(actor, nil,
            { threats = {}, allies = {} }, { actor = zombie, visible = true },
            gun, nil, { combatDoctrine = "weapons_free", morale = 70 })
        for _, action in ipairs(actions) do
            if action.kind == "shoot" then return action.score end
        end
    end
    check(shotScore(4) > shotScore(10),
        "an otherwise identical nearer firearm target outranks a distant shot")
    gun.equipped = true
    gun.item = { getMaxRange = function() return 15 end }
    local current = { weapon = gun, action = { kind = "shoot" }, distance = 9, target = {} }
    local closer = { weapon = gun, action = { kind = "shoot" }, distance = 4, target = {} }
    local focus = SC.Combat._keepRangedFocusForTests
    check(focus(actor, current, closer), "a nearer ordinary shot does not split an ongoing firearm engagement")
    current.rangedFinish, closer.rangedFinish = 0, 16
    check(not focus(actor, current, closer), "a viable wounded target can regain focus after a temporary interruption")
    current.rangedFinish, closer.rangedFinish = 16, 18
    check(focus(actor, current, closer), "small injury differences do not cause repeated firearm target switches")
    current.action.kind, closer.action.kind = "reload", "reload"
    check(focus(actor, current, closer), "gun service preserves the same viable firing target")
    current.action.kind, closer.action.kind = "shoot", "shove"
    check(not focus(actor, current, closer), "focus fire does not outrank a contact defence action")
    closer.action.kind, closer.target.breaching = "shoot", true
    check(not focus(actor, current, closer), "a new breach remains eligible to replace ordinary focus")
    closer.target.breaching, current.distance = nil, 16
    check(not focus(actor, current, closer), "a target outside gun reach is not kept as a viable firing focus")
    local injured = character("z-ranged-finish-priority", 7, 0, "IsoZombie")
    injured.damage.health = 1
    woundedScore(injured, 49, 1000, 12)
    injured.damage.health = 0.5
    check(woundedScore(injured, 49, 1700, 12) > 20
        and woundedScore(injured, 49, 1700) == 0,
        "a ranged finish preference observes wounded targets without widening ordinary melee pursuit")
end
if SC_TEST_COMBAT_TRACE == nil then
    local Combat, Topology = SC.Combat, SC.Topology
    local subject = character("scoped-combat-reader", 40.5, 40.5)
    local contact = character("scoped-combat-threat", 41.5, 40.5, "IsoZombie")
    local left, right = subject:getSquare(), contact:getSquare()
    local gate = { open = true }
    function gate:IsOpen() return self.open end
    function gate:isLocked() return not self.open end
    function left:getDoorTo(other) return other == right and gate or nil end
    local target = { actor = contact, square = right, distanceSq = 1,
        score = 20, rescue = true, visible = true }
    local runtime = { snapshot = { threats = { target } } }
    local oldSquad, oldExpedition = SC.CombatSquad, SC.Expedition
    local oldScore, oldCanReturn = Combat.scoreTargets, Combat.canContinueScoutReturn
    local oldDisengage, oldOverrun = Combat.disengage, Combat.assessOverrun
    SC.CombatSquad, SC.Expedition = nil, nil
    Combat.scoreTargets = function() return {} end
    Combat.update(subject, player, runtime)
    local state = Combat.peek(subject)
    check(state ~= nil, "combat scope fixture acquires the normal decision state")
    state.active = true

    local function testEdge()
        return Topology.withReadBatch(Topology.classifyEdge, subject, left, right, {})
    end
    local refused, appearedOpen
    local stop = "end scoped score observation"
    SC.CombatSquad = { forActor = function()
        check(testEdge().traversable, "support proof sees the open gate before scout handoff")
    end }
    SC.Expedition = { scoutReturnWaypointFor = function() return {} end }
    Combat.scoreTargets = function() return { target } end
    Combat.canContinueScoutReturn = function() return true end
    Combat.disengage = function()
        gate.open, refused = false, true
        return false
    end
    Combat.assessOverrun = function()
        appearedOpen = testEdge().traversable
        error(stop, 0)
    end
    local ok, reason = pcall(Combat.update, subject, player, runtime)
    SC.CombatSquad, SC.Expedition = oldSquad, oldExpedition
    Combat.scoreTargets, Combat.canContinueScoutReturn = oldScore, oldCanReturn
    Combat.disengage, Combat.assessOverrun = oldDisengage, oldOverrun
    left.getDoorTo = nil
    check(not ok and reason == stop and refused,
        "a refused world action falls through to the later tactical read, error=" .. tostring(reason))
    check(appearedOpen == false, "tactical scoring cannot reuse the open gate after a refused handoff")
end
-- 0.27.249 fit, quick strike: a fit fighter with a quick weapon lands one
-- swing on the zombie in front before stepping back. One hit is still a hit.
do
    local Combat = SC.Combat
    local share = character("sc-share-fighter", 30.5, 30.5)
    local function zombieAt(id, x, y)
        local value = character(id, x, y, "IsoZombie")
        return value
    end
    local front = zombieAt("z-share-front", 31.5, 30.5)
    local side = zombieAt("z-share-side", 30.5, 31.6)
    local back = zombieAt("z-share-back", 29.4, 30.5)
    local wide = zombieAt("z-share-wide", 32.5, 32.5)
    local function row(zombie, bearing)
        local dx, dy = zombie.x - share.x, zombie.y - share.y
        return { actor = zombie, x = zombie.x, y = zombie.y, z = 0,
            distanceSq = dx * dx + dy * dy, visible = true, obstructed = false,
            attacking = false, bearing = bearing or "side", posture = "upright",
            closingSpeed = 0 }
    end
    local function crowd()
        local rows = { row(front, "front"), row(side), row(back, "rear"), row(wide) }
        local value = { threats = rows, allies = {}, escapeSquares = {
            { square = square(28, 28, 0), danger = 0, nearestThreatSq = 9 } },
            squadPlan = { mode = "engage", supportCount = 0, holds = 2 } }
        SC.CombatThreatModel.apply(value, {
            actorX = share.x, actorY = share.y, actorZ = 0,
            immediateCount = 3, closeThreatCount = 4, closeImmediateCount = 3,
            occupiedThreatSectors = 3, visibleCount = 4, threats = rows,
            escapeSquares = value.escapeSquares,
        })
        return value
    end
    local commands = { combatMode = "defensive", morale = 70 }

    -- Fit and quick.
    local quick = { item = weaponItem, ranged = false, equipped = true, condition = 10,
        conditionRatio = 1, minRange = 0.3, range = 1.5, weight = 2.0, baseSpeed = 1.0 }
    local fit = { health = 100, staminaCritical = false, endurance = 0.9,
        enduranceReserve = 0.3, woundPressure = 0, pain = 0 }
    check(Combat.fastFitStrike(quick, fit) == true, "OS05 a fit fighter with a crowbar-weight tool is quick")
    quick.weight = 3.0
    check(Combat.fastFitStrike(quick, fit) == true, "OS06a an axe-weight tool still strikes first")
    quick.weight = 6.0
    check(Combat.fastFitStrike(quick, fit) == false, "OS06 a sledgehammer-weight tool is not quick")
    quick.weight, quick.baseSpeed = 2.0, 0.8
    check(Combat.fastFitStrike(quick, fit) == false, "OS07 a slow shovel swing is not quick")
    quick.baseSpeed = 1.0
    fit.health = 80
    check(Combat.fastFitStrike(quick, fit) == false, "OS08 a hurt fighter is not fit for it")
    fit.health, fit.endurance = 100, 0.35
    check(Combat.fastFitStrike(quick, fit) == false, "OS09 a winded fighter is not fit for it")
    fit.endurance = 0.9

    -- The opening: one zombie in front inside the band. One more within the
    -- clear radius beside or behind closes it.
    local function opening(backX)
        back.x = backX or 28.0
        local value = crowd()
        value.threats = { row(front, "front"), row(back, "rear") }
        value.encircled = false
        local target = value.threats[1]
        local result = Combat.fastStrikeOpening(share, nil, value, target, quick, fit)
        back.x = 29.4
        return result, value, target
    end
    check(opening(28.0) == true, "OS10 a zombie 2.5 m behind leaves the swing open")
    check(opening(29.0) == false, "OS11 a zombie 1.5 m behind closes the swing")
    check(opening(29.6) == false, "OS12 a zombie at arm's length behind closes it")
    quick.weight = 6.0
    check(opening() == false, "OS13 a heavy tool never gets the opening")
    quick.weight = 2.0

    -- Retreat counter: fit and quick strikes first; the old path refuses
    -- with three contacts at arm's length.
    local moved
    local oldMove = U.move
    U.move = function(actor, mode, intent) moved = intent return true end
    local _, value, target = opening()
    back.x = 28.0
    local assessed = { immediate = 1, risk = 90, readiness = fit }
    local state = {}
    local ok, action = Combat._executeRetreatCounterForTests(share, nil, value, target,
        quick, commands, assessed, state, 900000)
    check(ok == true and action == "retreat_melee" and moved and moved.action == "attack_melee"
        and moved.target == front, "OS14 a fit, quick fighter swings at the zombie in front before stepping back")
    moved = nil
    quick.weight = 6.0
    ok = Combat._executeRetreatCounterForTests(share, nil, value, target,
        quick, commands, assessed, {}, 900000)
    quick.weight = 2.0
    check(ok == false and moved == nil, "OS15 a heavy tool keeps the old retreat counter rules")
    value.encircled = true
    ok = Combat._executeRetreatCounterForTests(share, nil, value, target,
        quick, commands, assessed, {}, 900000)
    value.encircled = false
    check(not (ok == true and moved and moved.action == "attack_melee"),
        "OS15b an encircled fighter does not stop to swing")
    moved = nil
    assessed.immediate = 3
    ok = Combat._executeRetreatCounterForTests(share, nil, value, target,
        quick, commands, assessed, {}, 900000)
    assessed.immediate = 1
    check(not (ok == true and moved and moved.action == "attack_melee"),
        "OS15c three zombies at arm's length rule out the swing")
    back.x = 29.4
    U.move = oldMove

    -- Kiting: the strike comes before the step back.
    local kiteTarget = { actor = front, visible = true, bearing = "front",
        attacking = false, closingSpeed = 0 }
    local context = { grounded = false, distance = 1.0, nearest = 1.0, second = 1.3,
        secondArrival = 0.5, count = 2, x = share.x, y = share.y, moveX = -1, moveY = 0,
        spacing = { maximum = 1.5, nativeMinimum = 0.45, desired = 1.2, defend = 0.6 } }
    local planned = SC.MeleeKiting.action(share, kiteTarget, quick, fit, context, {}, 900000)
    check(planned and planned.kind == "backstep", "OS16 without the opening a crowded kiter backs off")
    context.fastStrike = true
    planned = SC.MeleeKiting.action(share, kiteTarget, quick, fit, context, {}, 900000)
    check(planned and planned.kind == "melee", "OS17 with the opening the kiter swings first")

    -- A closing zombie just beyond reach takes the swing as it walks in.
    local _, reach = Combat.meleeRange(share, quick.item)
    front.x = share.x + reach + 0.2
    check(opening() == false, "OS18 without a lead a zombie beyond reach is not struck")
    local value = crowd()
    back.x = 28.0
    value.threats = { row(front, "front"), row(back, "rear") }
    check(Combat.fastStrikeOpening(share, nil, value, value.threats[1], quick, fit, 0.3) == true,
        "OS19 a short lead lets the swing meet a closing zombie")
    front.x = share.x + reach + 0.5
    value.threats[1] = row(front, "front")
    check(Combat.fastStrikeOpening(share, nil, value, value.threats[1], quick, fit, 5) == false,
        "OS20 the lead is capped at a third of a metre")
    front.x, back.x = 31.5, 29.4
    check(SC.MeleeKiting.strikeLead({ closingSpeed = 1 }, { maximum = 1.5, nativeMinimum = 0.45 }) > 0.08
        and SC.MeleeKiting.strikeLead({ closingSpeed = 0.2 }, { maximum = 1.5, nativeMinimum = 0.45 }) == 0,
        "OS21 only a closing zombie gets a lead")

end
-- Three zombies within arm's reach of a fighter make an overrun -- unless
-- they are all on a friend and cannot turn on the fighter. Counting them sent
-- every fellow beside a friend's crowd into retreat, leaving the friend alone.
do
    local pile = {}
    for index = 1, 3 do
        local px = 11.5 + index * 0.3
        pile[index] = { actor = character("ee-pile-" .. index, px, 11.2, "IsoZombie"),
            x = px, y = 11.2, z = 0, posture = "upright", visible = true,
            obstructed = false, distanceSq = (px - 10.5) ^ 2 + 0.49,
            engagedElsewhere = true }
    end
    local busy = SC.CombatThreatModel.reachable(pile, 10.5, 10.5, 0)
    check(busy ~= nil and busy.close == 0 and busy.immediate == 0 and busy.surrounded == false,
        "EE07 zombies engaged elsewhere are seen but not counted as reachable")
    local function pressed(engaged)
        local snapshot = snapshotWith(0)
        for _, threat in ipairs(pile) do threat.engagedElsewhere = engaged end
        snapshot.threats = pile
        snapshot.immediateAttackers, snapshot.immediate = pile, pile
        snapshot.immediateCount, snapshot.closeImmediateCount = 3, 3
        snapshot.closeThreatCount, snapshot.threatCount = 3, 3
        SC.CombatThreatModel.apply(snapshot, {
            actorX = 10.5, actorY = 10.5, actorZ = 0,
            immediateCount = 3, closeThreatCount = 3, closeImmediateCount = 3,
            occupiedThreatSectors = 1, visibleCount = 3, threats = pile,
            escapeSquares = snapshot.escapeSquares,
        })
        return SC.Combat.assessOverrun(fighter, snapshot, weapon,
            { combatMode = "defensive", morale = 70 })
    end
    local onMe = pressed(nil)
    check(onMe.overrun == true, "EE08 three zombies in arm's reach that can turn on the fighter overrun it")
    local onFriend = pressed(true)
    check(onFriend.overrun == false,
        "EE09 the same three on a friend leave the fighter in the fight: " .. tostring(onFriend.cause))
    pile[1].engagedElsewhere, pile[2].engagedElsewhere = nil, nil
end
print("COMBAT_COORDINATION_REGRESSION_PASS checks=" .. tostring(checks))
