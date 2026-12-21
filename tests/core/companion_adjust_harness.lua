-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local f, adjust = SC.TestFixture, SC.CompanionAdjust.adjust
local persistence = SC_TEST_CAPTURED_LOCALS.SCPersistence
local now, checks = 48, 0
function getGameTime() return { getWorldAgeHours = function() return now end } end
function getCell() return f.cell end

local function check(value, message)
    checks = checks + 1
    assert(value, "companion adjustment check " .. checks .. ": " .. message)
end

local function near(a, b)
    return type(a) == "number" and math.abs(a - b) < 0.002
end

local weights = { 0.5, 1.5 }
BodyPartType = { getDamageModifyer = function(index) return weights[index + 1] end }
CharacterStat.FITNESS = { name = "FITNESS" }

local perks, perkList = {}, {}
for _, id in ipairs({ "Axe", "Cooking", "Fitness", "Strength", "MAX", "None" }) do
    local perk = { id = id }
    function perk:getId() return self.id end
    function perk:getType() return self end
    function perk:getTotalXpForLevel(level) return level * 75 end
    perks[id] = perk
    perkList[#perkList + 1] = perk
end
Perks = { FromString = function(id) return perks[id] or perks.MAX end,
    MAX = perks.MAX, None = perks.None }
PerkFactory = { PerkList = perkList }

SCBridge = { readSkillMultipliers = function(actor, output)
    if not actor.book then return 0 end
    output[1], output[2], output[3], output[4] = "Axe", actor.book[1], actor.book[2], actor.book[3]
    return 1
end }
SC.Registry.savedProvenance = SC.Registry.savedProvenance or function(source, key) return source, key end

local function subject(id)
    local actor = f.actor(id, 0, 0)
    local body = actor.body
    local parts = {
        { health = 50, wounded = true, bandage = "Base.Bandage" },
        { health = 90, wounded = false },
    }
    for _, part in ipairs(parts) do
        function part:getHealth() return self.health end
        function part:SetHealth(value) self.health = value end
    end
    function body:getBodyParts()
        return { size = function() return #parts end, get = function(_, index) return parts[index + 1] end }
    end
    function body:getOverallBodyHealth() return self.totalHealth end
    function body:calculateOverallHealth()
        self.totalHealth = 100 - (100 - parts[1].health) * weights[1]
            - (100 - parts[2].health) * weights[2] - (self.pills or 0)
    end
    body:calculateOverallHealth()
    actor.health, actor.parts = body.totalHealth, parts
    function actor:getHealth() return self.health end
    function actor:setHealth(value) self.health = value end

    local values = { HUNGER=0.2, THIRST=0.8, FATIGUE=0.9, STRESS=0.1,
        NICOTINE_WITHDRAWAL=0.4, ENDURANCE=0.71, FITNESS=0.25 }
    local stats = { values = values }
    function stats:get(stat) return self.values[stat.name] end
    function stats:set(stat, value)
        self.values[stat.name] = value
        if stat.name == self.failOnce then
            self.failOnce = nil
            error("stat write threw after a partial change")
        end
    end
    function actor:getStats() return stats end
    actor.liveStats = stats

    actor.level = { Axe=1, Cooking=0, Strength=4, Fitness=5 }
    actor.points = { Axe=80, Cooking=12, Strength=305, Fitness=390 }
    actor.skillInfos = { {perk=perks.Axe}, {perk=perks.Cooking}, {perk=perks.Fitness}, {perk=perks.Strength} }
    function actor:getPerkList() return self.skillInfos end
    function actor:getPerkLevel(perk) return self.level[perk.id] or 0 end
    function actor:setPerkLevelDebug(perk, level)
        self.level[perk.id] = level
        if self.failSkill == perk.id then
            self.failSkill = nil
            error("skill level setter threw after a partial change")
        end
    end
    local experience = {}
    function experience:getXP(perk) return actor.points[perk.id] or 0 end
    function experience:setXPToLevel(perk, level)
        actor.points[perk.id] = level * 75
        if perk.id == "Fitness" then values.FITNESS = 0.45 end
    end
    function experience:getMultiplier(perk) return perk.id == "Axe" and actor.book and actor.book[1] or 0 end
    function experience:addXpMultiplier(perk, value, low, high)
        if perk.id == "Axe" then actor.book = { value, low, high } end
    end
    function experience:AddXP(perk, earned)
        actor.points[perk.id] = (actor.points[perk.id] or 0) + earned
        if actor.onAward then actor.onAward() end
    end
    function actor:getXp() return experience end
    local record = { id = id, actor = actor, recruited = true, state = {}, runtime = {} }
    f.registry[id] = record
    return actor, record
end

local actor, record = subject("adjust-one")
actor.book = { 3, 1, 2 }
local result, reason = adjust(record.id, { health = 20,
    needs = { hunger = -0.9, thirst = 0.1, fatigue = 0.9, stress = 0.15 },
    skills = { Axe = 1, Strength = -1, Fitness = 1 } })
check(result and reason == nil and near(result.health, 20) and near(actor.health, 80), "return actual durable healing")
actor.body:calculateOverallHealth()
check(near(actor.body:getOverallBodyHealth(), 80), "stock part recomputation retains health")
check(actor.parts[1].wounded and actor.parts[1].bandage == "Base.Bandage", "wound and dressing remain intact")
check(near(result.needs.hunger, -0.2) and near(result.needs.thirst, 0.1)
    and near(result.needs.fatigue, 0.1) and near(result.needs.stress, 0.15), "reported need deltas are measured after clamp")
check(near(actor.liveStats.values.NICOTINE_WITHDRAWAL, 0.4)
    and near(actor.liveStats.values.ENDURANCE, 0.71), "environmental stress does not change nicotine or endurance")
check(result.skills.Axe == 1 and actor.level.Axe == 2 and near(actor.points.Axe, 155)
    and actor.book[2] == 1 and actor.book[3] == 2, "native level and XP change together with the same book")
check(result.skills.Strength == -1 and actor.level.Strength == 3 and near(actor.points.Strength, 230),
    "passive skills can decrease and keep their XP remainder")
check(actor.level.Fitness == 6 and near(actor.liveStats.values.FITNESS, 0.25), "debug XP cannot change native fitness condition")
check(record.adjustmentSerial == 1 and record.addonAdjustments.skillDays.Axe == 2
    and record.addonAdjustments.stress and record.addonAdjustments.exactPassive.Strength,
    "one commit records the game day and exact persistence policy")

local _, why, coolingPath = adjust(record.id, { health = -30, skills = { Axe = -1 } })
check(why == "skill_cooldown" and coolingPath == "skills.Axe" and near(actor.health, 80) and actor.level.Axe == 2,
    "a cooling-down skill rejects the whole request before any mutation")
local damage = adjust(record.id, { health = -50 })
check(damage and near(actor.body:getOverallBodyHealth(), 30), "bounded nominal damage is durable")
local floor = adjust(record.id, { health = -50 })
check(floor and actor.health >= 25 and actor.health <= 25.011, "health floor cannot be crossed")
actor.body:calculateOverallHealth()
check(actor.body:getOverallBodyHealth() >= 25, "the native next calculation keeps the floor")

local snapshot, whySaved = SC.Persistence.captureRecord(record)
check(snapshot and snapshot.addonAdjustments.skillDays.Axe == 2 and near(snapshot.vitals.stress, 0.25),
    "copy durable adjustment fields with the same other vitals: " .. tostring(whySaved))
local validated, validationReason = persistence.validateRecord(record.id, snapshot)
check(validated and validated.addonAdjustments and validated.addonAdjustments.skillDays.Axe == 2,
    "saved companion validation keeps the skill ledger: " .. tostring(validationReason))
local loaded, coldRecord = subject(record.id)
coldRecord.addonAdjustments = validated.addonAdjustments
check(SC.Persistence.applySkills(loaded, validated.skills, { exactPassive = coldRecord.addonAdjustments.exactPassive })
    and loaded.level.Strength == 3, "a cold replacement retains the intentionally reduced passive skill")
now = 71.999
local _, stillCooling = adjust(coldRecord.id, { skills = { Axe = 1 } })
check(stillCooling == "skill_cooldown", "cold replacement keeps the same in-game-day cooldown")
now = 72
result = adjust(coldRecord.id, { skills = { Axe = -1 } })
check(result and result.skills.Axe == -1 and loaded.level.Axe == 1,
    "next in-game day allows exactly one more level change")

local failed, failedRecord = subject("adjust-failure")
failed.failSkill = "Cooking"
local none, failedReason = adjust(failedRecord.id, { skills = { Cooking = 1, Axe = 1 },
    needs = { thirst = -0.5 } })
check(none == nil and failedReason == "adjustment_invalid" and failed.level.Axe == 1
    and failed.level.Cooking == 0 and near(failed.points.Axe, 80) and near(failed.points.Cooking, 12),
    "a late skill error rolls back both ranks and XP, including the failed write")
check(failedRecord.runtime.adjustmentPending == nil and failedRecord.addonAdjustments == nil
    and near(failed.liveStats.values.THIRST, 0.8), "failed skill does not commit stamps or later needs")

failed.liveStats.failOnce = "STRESS"
local callbackCount, blockedAdjustment, blockedSave = 0, true, true
failed.onAward = function()
    callbackCount = callbackCount + 1
    local _, busy = adjust(failedRecord.id, { health = -1 })
    blockedAdjustment = blockedAdjustment and busy == "companion_unavailable"
    local capture, reason = SC.Persistence.captureRecord(failedRecord)
    blockedSave = blockedSave and capture == nil and reason == "native adjustment is unsettled"
end
none = adjust(failedRecord.id, { health = 20, skills = { Axe = 1 }, needs = { hunger = 0.5, stress = 0.5 } })
check(callbackCount > 0 and blockedAdjustment, "native XP callback cannot re-enter the same actor")
check(blockedSave, "native XP callback cannot stage a partial save")
check(none == nil and failed.level.Axe == 1 and near(failed.health, 60)
    and near(failed.parts[1].health, 50) and near(failed.parts[2].health, 90)
    and near(failed.liveStats.values.HUNGER, 0.2) and near(failed.liveStats.values.STRESS, 0.1),
    "a late native needs refusal restores health basis, needs, skill, and prior XP")
check(failedRecord.runtime.adjustmentPending == nil and failedRecord.adjustmentSerial == nil,
    "rolled-back request leaves no live lock or revision")
failed.onAward = nil
result = adjust(failedRecord.id, { health = 2, skills = { Axe = 1 } })
check(result and result.skills.Axe == 1, "verified rollback did not spend the skill cooldown")
local before = failed.health
local _, invalid, invalidPath = adjust(failedRecord.id, { health = -20, skills = { IncorrectSkill = 1 } })
check(invalid == "adjustment_invalid" and invalidPath == "skills.IncorrectSkill" and near(failed.health, before),
    "unknown native perk identifies its exact key without changing health or needs")
local _, overLimit, needsPath, needsRule = adjust(failedRecord.id, { needs = { hunger = -2 } })
check(overLimit == "adjustment_invalid" and needsPath == "needs.hunger" and needsRule:find("-1 to 1", 1, true),
    "invalid need delta identifies its exact key and allowed limits")

local draft = { records = { failedRecord }, actorProofs = {}, document = { companions = {} } }
local staged, stagedReason = persistence.scheduledActor(draft, failedRecord)
check(staged, "ordinary actor stages before a later adjustment: " .. tostring(stagedReason))
local records = SC.Registry.records
SC.Registry.records = function() return { failedRecord } end
local beforeRecord = draft.document.companions[failedRecord.id]
check(adjust(failedRecord.id, { needs = { fatigue = -0.5 } }) ~= nil, "adjust once a save draft exists")
local verified, draftReason, recapture = persistence.verifyScheduledOwnership(draft)
SC.Registry.records = records
check(not verified and recapture == failedRecord and draftReason:find("actor adjustment changed", 1, true),
    "the draft recaptures exactly the actor whose adjustment changed")
check(persistence.scheduledActor(draft, failedRecord)
    and draft.document.companions[failedRecord.id] ~= beforeRecord
    and near(draft.document.companions[failedRecord.id].vitals.fatigue, 0.4),
    "recapture bundles amended native vitals with the existing skill cooldown")

local stressActor, stressRecord = subject("adjust-stock-stress")
local stressOnly = adjust(stressRecord.id, { needs = { stress = 0.35 } })
check(stressOnly and near(stressOnly.needs.stress, 0.35) and stressRecord.source == nil
    and stressRecord.addonAdjustments.stress and stressRecord.addonAdjustments.skillDays == nil,
    "stock companion persists stress independently of any skill adjustment")
local stressSave = SC.Persistence.captureRecord(stressRecord)
check(stressSave and stressSave.source == nil and near(stressSave.vitals.stress, 0.45)
    and stressSave.addonAdjustments.stress and stressSave.addonAdjustments.skillDays == nil
    and near(stressActor.liveStats.values.NICOTINE_WITHDRAWAL, 0.4),
    "stock stress-only native state is captured with no skill stamp or nicotine change")

local other, otherRecord = subject("adjust-unavailable")
local _, missing = adjust("adjust-unknown", { health = 5 })
check(missing == "companion_not_found", "unknown ID is reported separately")
otherRecord.actor = nil
local _, unloaded = adjust(otherRecord.id, { health = 5 })
check(unloaded == "companion_unavailable", "known actor without a loaded body is refused")
otherRecord.actor = other
SC.Vehicle = SC.Vehicle or {}
local priorContains = SC.Vehicle.contains
SC.Vehicle.contains = function(id) return id == otherRecord.id end
local _, stored = adjust(otherRecord.id, { health = 5 })
SC.Vehicle.contains = priorContains
check(stored == "companion_unavailable", "a vehicle-stored actor is refused")
SC.Expedition = SC.Expedition or {}
local priorMember = SC.Expedition.isMemberId
SC.Expedition.isMemberId = function(id) return id == otherRecord.id end
local _, away = adjust(otherRecord.id, { health = 5 })
SC.Expedition.isMemberId = priorMember
check(away == "companion_unavailable" and near(other.health, 60), "away companion is never changed")

SC_TEST_REPORT = "COMPANION_ADJUST_PASS checks=" .. checks
