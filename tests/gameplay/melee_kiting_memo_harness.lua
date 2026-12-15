-- SPDX-License-Identifier: MIT
local SC, f = LivingFellows, LivingFellows.TestFixture
local Combat, Kiting, Navigation = SC.Combat, SC.MeleeKiting, SC.Navigation
local U = SC.GameplayUtil
local actor = f.actor("kiting-cache-fighter", 4, 4, { forwardX = 1, forwardY = 0 })
f.registry[actor.id] = actor
local knife = f.item("Base.HuntingKnife", "Weapon", { range = 0.9, minRange = 0.61 })
actor:setPrimaryHandItem(knife)
actor.inventory:AddItem(knife)
local _, _, weapon = Combat.meleeRange(actor, knife)
weapon.equipped = true
local enemy = f.zombie(6, 4, {})
local target = { actor = enemy, visible = true, bearing = "front", distanceSq = 4,
    posture = "upright", closingSpeed = 1 }
local snapshot = { threats = {target}, allies = {}, immediateCount = 1, closeThreatCount = 1,
    escapeSquares = {{ square = f.cell:getGridSquare(1, 4, 0), danger = 0 }} }
local function readiness()
    return { indoors = false, support = 0, health = 100, woundPressure = 0, pain = 0,
        staminaCritical = false, endurance = 1, enduranceReserve = 0.25, tired = 0,
        heavyLoad = 0, footing = { tree = false }, close = 1 }
end
local segment, vector = Navigation.openSegment, Navigation.combatVector
local context, calls = Kiting.context, 0
Navigation.openSegment = function() return true end
Navigation.combatVector = function(_, _, kind)
    if kind == "approach" then return 1, 0, false end
    if kind == "kite" then return 0, 1, true end
    return -1, 0, false
end
Kiting.context = function(...)
    calls = calls + 1
    return context(...)
end

local memo = {}
local ready = readiness()
local function prove(held, data, selected, scene)
    return Kiting.contextForDecision(memo, actor, scene or snapshot, selected or target,
        held or weapon, data or ready)
end
local answer, reason = prove()
f.check(answer and reason == "open", "outdoor melee context proved the rear lane")
local repeated, repeatedReason = prove(U.copyShallow(weapon), readiness())
f.check(repeated == answer and repeatedReason == reason and calls == 1,
    "equal readiness and weapon values share one proof across distinct descriptors")

ready.support = 1
local denied, deniedReason = prove()
f.check(not denied and deniedReason == "indoors_or_support" and calls == 2,
    "in-place readiness change cannot reuse an earlier context")
local deniedAgain, repeatedDenial = prove()
f.check(deniedAgain == nil and repeatedDenial == deniedReason and calls == 2,
    "a cached nil preserves the exact refusal tuple")

ready = readiness()
local open = prove()
local sameZombie = U.copyShallow(target)
sameZombie.visible = false
local hidden, hiddenReason = prove(nil, nil, sameZombie)
f.check(open and hidden == nil and hiddenReason == "unseen" and calls == 4,
    "two records for the same zombie do not share conflicting visibility")
sameZombie.visible = true
f.check(prove(nil, nil, sameZombie) and calls == 5,
    "changing the same record makes the visible lane eligible")
sameZombie.attacking = true
local attacking = prove(nil, nil, sameZombie)
f.check(attacking and calls == 6, "target attack evidence is part of the spacing context")

local copy = U.copyShallow(weapon)
copy.conditionRatio = 0.1
local broken, brokenReason = prove(copy, nil, sameZombie)
f.check(not broken and brokenReason == "target_or_weapon" and calls == 7,
    "changed weapon condition cannot reuse an open context")
copy.conditionRatio = weapon.conditionRatio
copy.item = f.item("Base.KitchenKnife", "Weapon", { range = 1.2, minRange = 0.5 })
f.check(prove(copy, nil, sameZombie) and calls == 8, "a different item performs its own proof")
ready.footing.tree = true
local tree, treeReason = prove(copy, nil, sameZombie)
f.check(not tree and treeReason == "unsafe_ground_or_crowd" and calls == 9,
    "in-place footing changes invalidate copied evidence")
ready = readiness()
local otherSnapshot = U.copyShallow(snapshot)
otherSnapshot.incomingCount = 6
local crowd, crowdReason = prove(copy, nil, sameZombie, otherSnapshot)
f.check(not crowd and crowdReason == "unsafe_ground_or_crowd" and calls == 10,
    "a different snapshot cannot inherit an old lane proof")
memo = {}
f.check(prove() and calls == 11, "a new decision reads the lane again")

local originalClock = f.clock
Combat.update(actor, nil, { snapshot = {} })
local state = Combat.peek(actor)
state.kiteBurst = { target = enemy, untilAt = originalClock }
target.visible = false
f.clock = originalClock + 399
local beforeBurst = calls
local turning, turningReason = prove()
f.clock = originalClock + 400
local expired, expiredReason = prove()
f.check(turning and turningReason == "open" and expired == nil and expiredReason == "unseen"
        and calls == beforeBurst + 2,
    "a matching burst is checked again at the turn visibility expiry")
target.visible = true
state.kiteBurst = nil
f.clock = f.clock + 1000

-- Use the real top-level controller: the tactical and pair copies of the
-- equipped weapon and readiness must share a single proof. A refused native
-- step between those two reads may have changed the lane and is an invalidator.
local movement = U.move
local moves = 0
U.move = function() moves = moves + 1; return false end
local orders = SC.Commands.peek(actor)
orders.order, orders.combatDoctrine, orders.holdFire = "stay", "weapons_free", false
local first = calls
Combat.update(actor, nil, { snapshot = snapshot })
f.check(calls == first + 1, "one combat decision shares the tactical and pair lane proof")
state.postSwingBackstepUntil = f.clock + 1500
local second, previousMoves = calls, moves
Combat.update(actor, nil, { snapshot = snapshot })
f.check(moves > previousMoves and calls == second + 2,
    "a refused post-swing step requires a fresh pair proof")
U.move = movement

Kiting.context = context
Navigation.openSegment, Navigation.combatVector = segment, vector
f.clock = originalClock
SC_TEST_REPORT = "MELEE_KITING_DECISION_CACHE_PASS checks=" .. f.checks()
