-- SPDX-License-Identifier: MIT
-- Add-on API step Q8 in combat: an add-on's NPC on a zombie body, through the
-- production perception, friendly-fire guard, native combat dispatch and
-- human combat. LF never writes to the body or steers it.
local SC, f = LivingFellows, LivingFellows.TestFixture
local U, N, checks = SC.GameplayUtil, SC.ExternalNpcs, 0
local function check(value, why)
    checks = checks + 1
    assert(value, "NPC combat " .. checks .. ": " .. why)
end
N._clearForTests()
check(N.define({ owner = "ex.one", name = "guards", modDataKey = "ExGuard", hostileKey = "ExHostile" }),
    "an add-on defines its guards")
local actor = f.actor("sc-npc-guard", 10, 10, {})
local function body(x, y)
    local value = f.zombie(x, y, {})
    function value:hasModData()
        for _ in pairs(self.modData) do return true end
        return false
    end
    return value
end
local npc, zombie = body(11, 10), body(13, 10)
npc.modData.ExGuard = true
local writes = 0
for _, key in ipairs({ "pathToCharacter", "pathToLocation", "setUseless", "setCanWalk",
    "setTarget", "changeState", "setPath2", "setPathFindBehavior2", "setHealth", "Kill" }) do
    npc[key] = function() writes = writes + 1;error("foreign body mutation") end
end
local data = npc.modData
local modDataWrites = 0
npc.modData = setmetatable({}, {
    __index = data,
    __newindex = function(_, key, value) modDataWrites = modDataWrites + 1;data[key] = value end,
})
function npc:hasModData() return true end
local function flag(key, value) data[key] = value end

local record = { id = actor.id, actor = actor, recruited = true, runtime = {} }
local oldById = SC.Registry.byId
SC.Registry.byId = function(id) if id == actor.id then return record end return oldById(id) end
local priorNative = f.cell.getZombieList
function f.cell:getZombieList()
    return { size = function() return 2 end, get = function(_, index) return index == 0 and npc or zombie end }
end

-- C01-C04: a neutral NPC is protected and never a target.
local snapshot = SC.Senses.snapshot(actor, f.player, {})
local protected, threats = false, false
for _, row in ipairs(snapshot.protectedActors or {}) do if row.actor == npc then protected = true end end
for _, row in ipairs(snapshot.threats or {}) do
    check(row.actor ~= npc, "C01 the NPC never enters the zombie targets")
    if row.actor == zombie then threats = true end
end
check(protected and threats and snapshot.humanThreat == nil,
    "C02 perception protects the NPC and still finds the real zombie")
local blocked, blocker = SC.Combat.friendlyFireBlocked(actor, zombie, { kind = "melee", snapshot = snapshot })
check(blocked and blocker == npc, "C03 the NPC blocks a melee lane")
blocked, blocker = SC.Combat.friendlyFireBlocked(actor, zombie, { kind = "ranged", snapshot = snapshot })
check(blocked and blocker == npc, "C03b and a firearm lane")
local providerCalls = 0
local provider = { directNative = false, attack = function()
    providerCalls = providerCalls + 1;return true, "provider_attack"
end }
for _, action in ipairs({ "attack_melee", "attack_firearm", "shove", "stomp" }) do
    local okay, why = SC.NativeCombatActions.dispatch(actor, action, { target = npc }, provider)
    check(not okay and why == "addon_npc_target_not_hostile" and providerCalls == 0,
        "C04 a direct " .. action .. " at a neutral NPC is refused before any swing: " .. tostring(why))
end

-- C05-C06: hostile when its key is true: the human threat, and fair game.
flag("ExHostile", true)
snapshot = SC.Senses.snapshot(actor, f.player, {})
check(snapshot.humanThreat and snapshot.humanThreat.actor == npc and snapshot.humanThreat.external == "addon_npc",
    "C05 a hostile NPC is the human threat")
local stillProtected = false
for _, row in ipairs(snapshot.protectedActors or {}) do if row.actor == npc then stillProtected = true end end
check(not stillProtected, "C05b and no longer protected")
local okay, why = SC.NativeCombatActions.dispatch(actor, "attack_melee", { target = npc }, provider)
check(why ~= "addon_npc_target_not_hostile", "C06 a strike at a hostile NPC is not refused as protected: " .. tostring(why))

-- C07-C10: human combat engages it within the rules of engagement and
-- stops when the add-on flips the key mid-fight.
local commands = { recruited = true, combatDoctrine = "close_defense" }
local oldPeek, oldMove, oldStop = SC.Commands.peek, U.move, U.stop
SC.Commands.peek = function(value) if value == actor then return commands end return oldPeek(value) end
local intent
U.move = function(value, mode, options)
    if value ~= actor then return oldMove(value, mode, options) end
    intent = options
    return true, options.action
end
U.stop = function(value, ...) if value ~= actor then return oldStop(value, ...) end return true end
local bat = f.item("Base.BaseballBat", "Weapon", { damage = 1.4 })
bat.getMinAngle = function() return 0.75 end
actor.inventory = f.inventory({ bat })
actor.primary = bat
local function fight()
    intent = nil
    local threat = SC.Senses.snapshot(actor, f.player, {}).humanThreat
        or { actor = npc, external = "addon_npc", visible = true, x = npc:getX(), y = npc:getY(), z = 0 }
    return SC.FactionBehavior.updateHumanCombat(actor, f.player, record.runtime, threat, snapshot)
end
local handled, reason = fight()
check(handled and intent and (intent.target == npc or intent.facingTarget == npc),
    "C07 a companion fights a hostile NPC close by: " .. tostring(reason))
flag("ExHostile", nil)
handled, reason = fight()
check(handled == false and reason == "human_hostility_ended", "C08 the key flipped off mid-fight ends it: " .. tostring(reason))
flag("ExHostile", true)
npc.square = f.cell:getGridSquare(19, 10, 0)
snapshot = SC.Senses.snapshot(actor, f.player, {})
handled, reason = fight()
check(handled == false and reason == "human_outside_close_defense",
    "C09 under Close defence one 9 m off that is not attacking is left alone: " .. tostring(reason))
npc.target = actor
handled, reason = fight()
check(handled and intent and (intent.target == npc or intent.facingTarget == npc or intent.action ~= nil),
    "C10 but one coming at the companion is met: " .. tostring(reason))
npc.target = nil

-- C11: a missing key means an ordinary zombie again.
flag("ExGuard", nil)
flag("ExHostile", nil)
check(U.isZombie(npc) and not U.isExternalHuman(npc), "C11 with the key gone the body is an ordinary zombie")
check(writes == 0 and modDataWrites == 0, "C12 LF never wrote to the body or its mod data (the test's own flips aside)")

SC.Commands.peek, U.move, U.stop = oldPeek, oldMove, oldStop
SC.Registry.byId = oldById
f.cell.getZombieList = priorNative
N._clearForTests()
SC_TEST_REPORT = "EXTERNAL_NPCS_COMBAT_PASS checks=" .. checks
