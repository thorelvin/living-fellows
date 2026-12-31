-- SPDX-License-Identifier: MIT
-- Add-on API step Q8: other mods' NPCs on zombie bodies (SCExternalNpcs), in
-- the gameplay world with the real GameplayUtil, Factions, Senses, Combat
-- and ZombieFacts. The public lf.npcs calls are covered in api-npcs.
local SC, f = LivingFellows, LivingFellows.TestFixture
local N, U = SC.ExternalNpcs, SC.GameplayUtil
local checks = 0
local function check(value, why)
    checks = checks + 1
    assert(value, "external npcs " .. checks .. ": " .. why)
end

N._clearForTests()
f.clock = 1000000
local player = f.player
local companion = f.actor("sc-npc-companion", 1, 1, {})
local campMember = f.actor("sc-npc-camp", 12, 9, {})
function companion:getAttackedBy() return self.attackedBy end
function companion:hasModData()
    for _ in pairs(self.modData) do return true end
    return false
end
function player:getAttackedBy() return self.attackedBy end
local records = {
    [companion.id] = { id = companion.id, actor = companion, recruited = true, runtime = {} },
    [campMember.id] = { id = campMember.id, actor = campMember, recruited = false, factionId = "camp-1", runtime = {} },
}
local oldById, oldSnapshot = SC.Registry.byId, SC.Registry.snapshot
SC.Registry.byId = function(id) return records[id] or oldById(id) end
SC.Registry.snapshot = function() return { records[companion.id], records[campMember.id] } end

-- The fixture's hasModData leans on next(), which this Kahlua lacks.
local function body(x, y)
    local value = f.zombie(x, y, {})
    function value:hasModData()
        for _ in pairs(self.modData) do return true end
        return false
    end
    return value
end
local guard = body(3, 1)
local plain = body(4, 1)
local far = body(9, 1)

-- E01: no definitions, so a marked body is an ordinary zombie.
guard.modData.ExGuard = true
check(U.isZombie(guard) and not U.isExternalHuman(guard) and not U.isAddonNpc(guard),
    "E01 with no definition a marked body is an ordinary zombie")

-- E02: what a definition must look like.
local function refused(spec, code, path)
    local ok, reason, where = N.define(spec)
    return ok == false and reason == code and where == path
end
check(refused({ owner = "ex.one", name = "Bad Name", modDataKey = "K" }, "npc_invalid", "name"),
    "E02 a name outside the add-on Name format is refused")
check(refused({ owner = "ex.one", name = "guards", modDataKey = "  " }, "npc_invalid", "modDataKey"),
    "E02b a blank mod data key is refused")
check(refused({ owner = "ex.one", name = "guards", modDataKey = "ExGuard", hostileKey = 7 }, "npc_invalid", "hostileKey"),
    "E02c a hostile key that is not text is refused")
check(refused({ owner = "ex.one", name = "guards", modDataKey = "ExGuard", rule = "ignore" }, "npc_invalid", "rule"),
    "E02d an unknown field is refused")
check(N.define({ owner = "ex.one", name = "guards", modDataKey = "ExGuard", hostileKey = "ExHostile" }),
    "E02e a valid definition is accepted")
check(refused({ owner = "ex.one", name = "guards", modDataKey = "Other" }, "npc_name_taken", "name"),
    "E02f a name is taken once per add-on")

-- E03: limits, two per add-on and eight in all.
check(N.define({ owner = "ex.one", name = "traders", modDataKey = "ExTrader" }), "E03 a second definition is accepted")
check(refused({ owner = "ex.one", name = "third", modDataKey = "ExThird" }, "npc_limit_reached", "name"),
    "E03b a third definition from one add-on is refused")
for index = 2, 4 do
    check(N.define({ owner = "ex.a" .. index, name = "one", modDataKey = "A" .. index .. "a" })
        and N.define({ owner = "ex.a" .. index, name = "two", modDataKey = "A" .. index .. "b" }),
        "E03c add-on " .. index .. " defines two")
end
check(refused({ owner = "ex.a5", name = "one", modDataKey = "A5" }, "npc_limit_reached", "name"),
    "E03d a ninth definition across add-ons is refused")

-- E04: which bodies are claimed.
check(not U.isZombie(guard) and U.isExternalHuman(guard) and U.isAddonNpc(guard),
    "E04 a body carrying the key is a person, not a zombie")
check(U.isZombie(plain) and not U.isAddonNpc(plain), "E04b a body without the key stays a zombie")
plain.modData.ExGuard = "guard"
check(U.isAddonNpc(plain), "E04c any value under the key claims the body")
plain.modData.ExGuard = false
check(U.isAddonNpc(plain), "E04c2 even false: only a missing key leaves it a zombie")
plain.modData.ExGuard = nil
plain.modData.Other = true
check(U.isZombie(plain), "E04d another key does not claim it")
plain.modData.Other = nil
check(not U.isAddonNpc(companion), "E04e a person's own body is never claimed")
companion.modData.ExGuard = true
check(not U.isAddonNpc(companion), "E04f not even with the key on it")
companion.modData.ExGuard = nil
-- Asking a body for its mod data makes it one (B42 getModData), so a body
-- without any is never asked.
local bare = f.zombie(5, 1, {})
local asked = 0
function bare:hasModData() return false end
function bare:getModData() asked = asked + 1; return {} end
check(not U.isAddonNpc(bare) and asked == 0, "E04g a body with no mod data is not asked for it")

-- E05: relationships. Hostile only to the party, and only for exactly true.
check(N.relationship(guard, companion, player) == "neutral" and N.relationship(guard, player, player) == "neutral",
    "E05 with no hostile key the body is neutral to the party")
guard.modData.ExHostile = true
check(N.relationship(guard, companion, player) == "hostile" and N.relationship(guard, player, player) == "hostile",
    "E05b a hostile key of true makes it hostile to the player and a companion")
check(N.relationship(guard, campMember, player) == "neutral", "E05c a camp of LF's own stays neutral to it")
for _, value in ipairs({ "true", 1, false }) do
    guard.modData.ExHostile = value
    check(N.relationship(guard, companion, player) == "neutral",
        "E05d a hostile key of " .. tostring(value) .. " is not hostile")
end
guard.modData.ExHostile = nil
check(N.relationship(plain, companion, player) == "unknown", "E05e an ordinary zombie is unknown")

-- E06: the built-in adapters keep their bodies.
local oldBanditOwns = SC.BanditsAdapter.owns
local banditBody = body(5, 1)
banditBody.modData.ExGuard = true
SC.BanditsAdapter.owns = function(value) return value == banditBody or oldBanditOwns(value) end
check(U.isBanditsNpc(banditBody) and not U.isAddonNpc(banditBody)
    and N.relationship(banditBody, companion, player) == "unknown",
    "E06 a body Bandits owns stays Bandits' though it carries an add-on key")
SC.BanditsAdapter.owns = oldBanditOwns

-- E07: the NPC definition wins over a target rule on the same body; rules
-- on other keys are unchanged.
check(SC.TargetRules.define({ owner = "ex.one", name = "marks", modDataKey = "ExGuard", rule = "priority" }),
    "E07 a target rule on the same key registers")
check(SC.TargetRules.define({ owner = "ex.one", name = "marks2", modDataKey = "ExMark", rule = "priority" }),
    "E07b a target rule on another key registers")
SC.ZombieFacts.reset()
local facts = SC.ZombieFacts.get(guard)
check(facts.zombie ~= true and facts.targetRule == nil, "E07c the NPC body has no zombie facts and no target rule")
local marked = body(6, 1)
marked.modData.ExMark = true
SC.ZombieFacts.reset()
check(SC.ZombieFacts.get(marked).targetRule == "priority" and U.isZombie(marked),
    "E07d a body with only the target rule's key is a zombie with its rule")

-- E08: allegiance through the real factions.
check(not SC.Factions.isHostileBetween(companion, guard, player)
    and SC.Factions.relationshipBetween(companion, guard, player) == "neutral"
    and SC.Factions.isProtectedBetween(companion, guard, player),
    "E08 a neutral body is protected and not hostile to a companion")
guard.modData.ExHostile = true
check(SC.Factions.isHostileBetween(companion, guard, player)
    and SC.Factions.isHostileBetween(guard, companion, player)
    and SC.Factions.relationshipBetween(companion, guard, player) == "hostile",
    "E08b a hostile body is hostile both ways")
check(not SC.Factions.isHostileBetween(campMember, guard, player), "E08c not to an LF camp")
guard.modData.ExHostile = nil

-- E09: perception. Neutral bodies are protected; a visible hostile one is
-- the human threat, labelled as an add-on's NPC.
local now = U.nowMs()
local _, protected, threat = SC.Senses._collectRelationshipsForTests(companion, player, { [guard] = now }, now)
local listed = false
for _, row in ipairs(protected) do if row.actor == guard then listed = true end end
check(listed and threat == nil, "E09 a neutral body is in the protected list and is no threat")
guard.modData.ExHostile = true
_, protected, threat = SC.Senses._collectRelationshipsForTests(companion, player, { [guard] = now }, now)
check(threat and threat.actor == guard and threat.external == "addon_npc" and threat.visible == true,
    "E09b a visible hostile body is the human threat, external addon_npc")
guard.modData.ExHostile = nil

-- E10: the friendly-fire guard covers a neutral body in the blow.
local bat = f.item("Base.BaseballBat", "Weapon", { damage = 1.4 })
bat.getMinAngle = function() return 0.75 end
companion.inventory = f.inventory({ bat })
companion.primary = bat
local walker = f.zombie(2, 1, {})
guard.square = f.cell:getGridSquare(3, 1, 0)
companion.worldX, companion.worldY = 0.6, 1.5
function walker:getX() return 1.6 end
function walker:getY() return 1.5 end
function guard:getX() return 2.0 end
function guard:getY() return 1.5 end
_, protected = SC.Senses._collectRelationshipsForTests(companion, player, { [guard] = now }, now)
check(SC.Combat.friendlyFireBlocked(companion, walker, { kind = "melee", snapshot = { protectedActors = protected } }),
    "E10 a neutral body behind the zombie blocks the swing")
check(not SC.Combat.friendlyFireBlocked(companion, walker, { kind = "melee", snapshot = { protectedActors = {} } }),
    "E10b without it the swing is clear")

-- E11: self-defence. A neutral body that strikes the party turns hostile
-- to it, and stays so until no one has seen it for 30 s.
check(not N.noteHit(guard, campMember, player), "E11 a strike on an LF camp is not the party's affair")
check(N.noteHit(guard, companion, player), "E11b a strike on a companion is noted")
check(N.relationship(guard, companion, player) == "hostile" and N.relationship(guard, player, player) == "hostile"
    and N.isAttacking(guard, companion) and not N.isAttacking(guard, player),
    "E11c it is hostile to the whole party and attacking the one it struck")
guard.target = campMember
check(not N.isAttacking(guard, player), "E11c2 going for someone else is not attacking the player")
guard.target = nil
check(N.relationship(guard, campMember, player) == "neutral", "E11d still neutral to a camp")
f.clock = f.clock + 20000
check(N.pulse(f.clock), "E11e the pulse runs while definitions exist")
f.clock = f.clock + 20000
check(N.relationship(guard, companion, player) == "hostile", "E11f seen 20 s ago: still hostile")
guard.square.losBlocked = true
N.pulse(f.clock)
f.clock = f.clock + 31000
N.pulse(f.clock)
check(N.relationship(guard, companion, player) == "neutral", "E11g out of sight for 31 s: neutral again")
guard.square.losBlocked = nil
check(N.noteHit(guard, player, player) and N.relationship(guard, companion, player) == "hostile",
    "E11h a strike on the player is noted too")
guard.dead = true
N.pulse(f.clock)
guard.dead = false
check(N.relationship(guard, companion, player) == "neutral", "E11i a dead body's grudge is dropped")
local many = {}
for index = 1, 17 do
    local other = body(20 + index, 20)
    other.modData.ExTrader = true
    many[index] = N.noteHit(other, companion, player)
end
check(many[16] == true and many[17] == false, "E11j at most 16 grudges are held")
for index = 1, 17 do many[index] = body(20 + index, 20) end
guard.square.losBlocked = true
for _, other in ipairs(many) do other.square.losBlocked = true end
N.pulse(f.clock)
f.clock = f.clock + 31000
N.pulse(f.clock)
local fresh = body(40, 20)
fresh.modData.ExTrader = true
check(N.noteHit(fresh, companion, player), "E11k grudges that ran out free their places")
guard.square.losBlocked = nil
N.reset()
SC.Factions.onWeaponHitCharacter(guard, companion, nil, 0.5)
check(N.relationship(guard, companion, player) == "hostile", "E11l a weapon hit the game reports is noted")
N.reset()

-- E12: the attacker mark. A bite fires no event, so the pulse reads it.
companion.body.parts = { f.bodyPart({}), f.bodyPart({}) }
companion.attackedBy = guard
N.pulse(f.clock)
check(N.relationship(guard, companion, player) == "neutral", "E12 the first look only records the mark")
f.clock = f.clock + 1000
N.pulse(f.clock)
check(N.relationship(guard, companion, player) == "neutral", "E12b the same mark with no new harm is nothing")
companion.body.health = companion.body.health - 5
f.clock = f.clock + 1000
N.pulse(f.clock)
check(N.relationship(guard, companion, player) == "neutral",
    "E12b2 health lost with no new wound (bleeding) is nothing: the mark outlives the fight, bodies are reused")
companion.body.parts[2].isScratched = true
f.clock = f.clock + 1000
N.pulse(f.clock)
check(N.relationship(guard, companion, player) == "hostile", "E12c the same mark with a new wound is a strike")
companion.body.parts[2].isScratched = false
N.reset()
companion.attackedBy = plain
N.pulse(f.clock)
companion.attackedBy = guard
f.clock = f.clock + 1000
N.pulse(f.clock)
check(N.relationship(guard, companion, player) == "hostile", "E12d a new mark by the body is a strike")
N.reset()
companion.attackedBy = plain
N.pulse(f.clock)
far.modData.ExGuard = true
companion.attackedBy = far
f.clock = f.clock + 1000
N.pulse(f.clock)
check(N.relationship(far, companion, player) == "neutral", "E12e a mark by a body 8 m off is stale, not a strike")
companion.attackedBy = nil
far.modData.ExGuard = nil
N.reset()

-- E13: status counts what was recognised in the last 5 s.
local second = body(7, 1)
second.modData.ExGuard = true
U.isZombie(guard)
U.isZombie(second)
local counts = N.status("ex.one", "guards")
check(counts and counts.neutral == 2 and counts.hostile == 0, "E13 two bodies seen, both neutral")
second.modData.ExHostile = true
counts = N.status("ex.one", "guards")
check(counts.neutral == 1 and counts.hostile == 1, "E13b one flips to hostile")
second.dead = true
counts = N.status("ex.one", "guards")
check(counts.neutral == 1 and counts.hostile == 0, "E13c a dead body is not counted")
f.clock = f.clock + 6000
counts = N.status("ex.one", "guards")
check(counts.neutral == 0 and counts.hostile == 0, "E13d0 nothing seen for 6 s counts nothing, pulse or not")
N.pulse(f.clock)
counts = N.status("ex.one", "guards")
check(counts.neutral == 0 and counts.hostile == 0, "E13d and the pulse forgets it")
check(N.status("ex.one", "traders").neutral == 0, "E13e another definition counts its own")
local missing, why = N.status("ex.one", "nobody")
check(missing == nil and why == "npc_not_found", "E13f an unknown name is not found")

-- E14: a world reset keeps the definitions; the session's are cleared only by tests.
N.reset()
check(N.active() and U.isAddonNpc(guard), "E14 a world reset keeps the add-ons' definitions")
N._clearForTests()
check(not N.active() and U.isZombie(guard), "E14b with none left the body is an ordinary zombie again")

SC.Registry.byId, SC.Registry.snapshot = oldById, oldSnapshot
print("EXTERNAL_NPCS_PASS checks=" .. checks)
