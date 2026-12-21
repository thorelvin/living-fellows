-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local f, rules, facts = SC.TestFixture, SC.TargetRules, SC.ZombieFacts
local frame = 0
SC.Runtime = { frameSerial = function() return frame end }
-- Stock compatibility adapters can read ownership while their mod load is unknown
-- in a synthetic world. The target rule budget covers its own reads.
SC.GameplayUtil.isExternalHuman = function(actor)
    return actor.externalHuman == true
end

local function nextFrame()
    frame, SC_TEST_CLOCK = frame + 1, SC_TEST_CLOCK + 300
end

local function rule(owner, mode, name, key)
    return rules.define({ owner = owner, name = name or mode, modDataKey = key or mode, rule = mode })
end

local illegalWrites = 0
local function readOnly(zombie)
    local function refuse()
        illegalWrites = illegalWrites + 1
        error("target rules wrote to a zombie")
    end
    zombie.setTarget, zombie.pathToCharacter, zombie.setUseless, zombie.setVariable =
        refuse, refuse, refuse, refuse
    function zombie:hasModData() return self.modData.ignore ~= nil or self.modData.priority ~= nil end
    function zombie:getGrapplingTarget() return self.grab end
    return zombie
end

local actor = f.actor("c3-observer", 0, 0)
local victim = f.actor("c3-victim", 2, 0)
local player = f.actor("c3-player", 0, 1)
local stranger = f.actor("c3-stranger", 2, 0, { recruited = false })
f.registry[actor.id] = { actor = actor, recruited = true }
f.registry[victim.id] = { actor = victim, recruited = true }
f.registry[stranger.id] = { actor = stranger, recruited = false }
function getCell() return f.cell end
function getSpecificPlayer(slot) return slot == 0 and player or actor end
function getPlayer() return actor end

local zombie = readOnly(f.zombie(1, 0, { attacking = true }))
zombie.modData.ignore = true
local hasCalls = 0
function zombie:hasModData()
    hasCalls = hasCalls + 1
    return true
end
assert(facts.get(zombie).targetRule == nil and hasCalls == 0, "stock facts never read rule data")
assert(rule("c3.pet", "ignore"))
assert(rule("c3.pet", "priority"))
assert(not rule("c3.pet", "ignore", "third", "third"), "owner limit includes both kinds")
local accepted, _, path = rules.define({ owner = "c3.other", name = "bad", modDataKey = true, rule = "ignore" })
assert(accepted == false and path == "modDataKey", "report actual invalid target-rule field")
local firstMatch = facts.get(zombie)
assert(firstMatch.targetRule == "ignore" and hasCalls == 1,
    "new private registration invalidates same-frame facts: " .. tostring(firstMatch.targetRule)
        .. ", reads=" .. tostring(hasCalls) .. ", gone=" .. tostring(firstMatch.gone))
assert(facts.ignored(zombie) and hasCalls == 1, "multiple consumers share one marked read")
zombie.externalHuman = true
assert(not facts.get(zombie).zombie and hasCalls == 1, "live ownership still takes precedence over cached targeting")
zombie.externalHuman = false

zombie.target = stranger
nextFrame()
assert(facts.ignored(zombie), "an attacking zombie targeting an unrelated stranger stays ignored")

zombie.target = victim
local offset = 1.51
function victim:getX() return zombie:getX() + offset end
nextFrame()
assert(facts.ignored(zombie), "1.51 m is too far from the actual victim")
offset = 1.5
nextFrame()
assert(not facts.ignored(zombie) and facts.get(zombie).targetRule == nil, "the actual victim at 1.5 m restores ordinary danger")
offset = 1.49
function victim:getZ() return 1 end
nextFrame()
assert(facts.ignored(zombie), "distance on a different floor cannot enable defence")
function victim:getZ() return 0 end

zombie.target, zombie.grab = stranger, victim
nextFrame()
assert(not facts.ignored(zombie), "the exact active grappler is defended against with a different normal target")
zombie.grab = nil
nextFrame()
assert(facts.ignored(zombie), "the exception clears when the exact pair breaks")

zombie.target = player
nextFrame()
assert(not facts.ignored(zombie), "slot-zero player is protected during a secondary actor view")
zombie.target = nil
zombie.modData.ignore = "true"
nextFrame()
assert(not facts.ignored(zombie), "only a native boolean true matches")
zombie.modData.ignore, zombie.modData.priority = true, true
nextFrame()
assert(facts.get(zombie).targetRule == "ignore", "ignore wins an overlapping active mark")
zombie.target = victim
nextFrame()
assert(facts.get(zombie).targetRule == nil, "self-defence restores ordinary scoring even on overlap")
zombie.target, zombie.modData.priority = nil, nil
nextFrame()

local contact = { actor = zombie, x = zombie:getX(), y = zombie:getY(), z = 0,
    visible = true, distanceSq = 1, attacking = true }
local stale = { threats = { contact }, immediateAttackers = { contact }, immediateCount = 1, allies = {} }
assert(#SC.Combat.scoreTargets(actor, player, stale) == 0, "stale ignored contact never reaches combat")
assert(not SC.Combat._executeLastStandForTests(actor, player, stale, contact), "last stand skips ignored attackers")
local combatLocals = SC_TEST_CAPTURED_LOCALS.SCCombat
local floorZombie = readOnly(f.zombie(0, -1, { onFloor = true }))
floorZombie.modData.ignore = true
local fallback = {}
combatLocals.addNearbyGrounded(actor, player, stale, fallback)
assert(#fallback == 0, "raw nearby ground fallback excludes ignored contacts")
floorZombie.modData.ignore, floorZombie.modData.priority = nil, true
nextFrame()
combatLocals.addNearbyGrounded(actor, player, stale, fallback)
assert(#fallback == 1 and fallback[1].targetRule == "priority", "fallback ground contact preserves priority")
floorZombie.dead = true

local stairs = { stairs = { nextIncomingAt = SC_TEST_CLOCK + 50, incoming = { contact } } }
assert(#SC.StairCombat.incoming(actor, stairs, SC_TEST_CLOCK) == 0, "stair forecast drops its ignored cached row")

local function contains(rows, candidate)
    for _, row in ipairs(rows or {}) do
        if row.actor == candidate then return true end
    end
    return false
end

local viewRuntime = {}
local scan = SC.Senses.snapshot(actor, player, viewRuntime)
assert(not contains(scan.threats, zombie) and not contains(scan.immediateAttackers, zombie),
    "full perception does not report a marked zombie")
local refreshed = SC.Senses.refreshImmediate(actor, player, scan, viewRuntime)
assert(not contains(refreshed.threats, zombie), "reflex perception does not report a marked zombie")
zombie.target = victim
nextFrame()
refreshed = SC.Senses.refreshImmediate(actor, player, refreshed, viewRuntime)
assert(contains(refreshed.threats, zombie), "same perception path includes exact self-defence")
zombie.target = nil
nextFrame()
refreshed = SC.Senses.refreshImmediate(actor, player, refreshed, viewRuntime)
assert(not contains(refreshed.threats, zombie) and refreshed.lastKnownDanger == nil,
    "released self-defence disappears from threat sight and memory")

local base = { id = "c3-camp", core = { x = 0, y = 0, z = 0 }, settings = {},
    zones = { { kind = "area", x1 = -2, y1 = -2, x2 = 2, y2 = 2, z = 0 } } }
SC.BaseLife.active = function() return base end
SC.BaseLife.dutyResidentIds = function() return {} end
SC.BaseAlert.reset()
local duty = { recruited = true, order = "base_duty" }
assert(not SC.BaseAlert.observe(actor, player, stale, duty, SC_TEST_CLOCK), "camp alarm rejects a stale ignored contact")
zombie.grab = victim
nextFrame()
assert(SC.BaseAlert.observe(actor, player, stale, duty, SC_TEST_CLOCK), "the same camp observer reports an actual grab")

local ordinary = readOnly(f.zombie(4, -2, {}))
local priority = readOnly(f.zombie(4, -2, {}))
priority.modData.priority = true
local function sight(target)
    return { actor = target, visible = true, distanceSq = 20, x = target:getX(), y = target:getY(), z = 0 }
end
local fight = { threats = { sight(ordinary), sight(priority) }, allies = {} }
zombie.grab = nil
nextFrame()
local ranks = SC.Combat.scoreTargets(actor, player, fight)
assert(ranks[1] and ranks[1].actor == priority and ranks[2] and ranks[2].actor == ordinary,
    "a marked priority wins against an otherwise identical ordinary contact")
ordinary.grab = victim
SC.Config._setForTests("combatLiveLosChecksPerPulse", 1)
nextFrame()
ranks = SC.Combat.scoreTargets(actor, player, fight, priority)
assert(#ranks == 1 and ranks[1].actor == ordinary, "active grabber gets sight budget before priority incumbent")
SC.Config._setForTests("combatLiveLosChecksPerPulse", 8)
nextFrame()
ranks = SC.Combat.scoreTargets(actor, player, fight, priority)
local commands = { combatDoctrine = "weapons_free" }
local state = { target = priority, targetCommitUntil = SC_TEST_CLOCK + 20000 }
local chosen = SC.Combat._selectDoctrineTargetForTests(actor, ranks, player, fight, commands, state, SC_TEST_CLOCK)
assert(chosen and chosen.actor == ordinary, "priority commitment yields to an eligible active grabber")
local chosenPair = combatLocals.PairSelection.choose({
    actor = actor, now = SC_TEST_CLOCK, state = state,
    pairs = {
        { target = ranks[1], action = { kind = "shove" }, score = 20 },
        { target = ranks[2], action = { kind = "melee" }, score = 300 },
    },
})
assert(chosenPair and chosenPair.target.actor == ordinary, "actual grab precedes a higher utility priority action")
ordinary.grab = nil
nextFrame()
ranks = SC.Combat.scoreTargets(actor, player, fight)
assert(ranks[1] and ranks[1].actor == priority, "priority resumes after release")
assert(illegalWrites == 0, "no attempt was made to change a zombie")
SC_TEST_REPORT = "C3_TARGET_RULES_PASS registration, cache, defence, Senses, stair, alarm, combat and priority"
