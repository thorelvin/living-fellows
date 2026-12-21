-- SPDX-License-Identifier: MIT

if not LivingFellows and type(require) == "function" then pcall(require, "SCNamespace") end
if (not LivingFellows or not LivingFellows.NativeList)
    and type(require) == "function" then pcall(require, "SCNativeList") end

local SC = LivingFellows
SC.Vitals = SC.Vitals or {}

local vitals = SC.Vitals

local function invoke(object, name, fallback, ...)
    if object == nil then
        return fallback
    end
    local method = object[name]
    if type(method) ~= "function" then
        return fallback
    end
    local ok, value = pcall(method, object, ...)
    if not ok then
        if SC.Call and type(SC.Call.logEngineFailure) == "function" then
            SC.Call.logEngineFailure(name, value)
        end
        return fallback
    end
    return value
end

local function finite(value, fallback)
    value = tonumber(value)
    if value == nil or value ~= value or value == math.huge or value == -math.huge then
        return fallback
    end
    return value
end

local function characterStat(name)
    if CharacterStat == nil then return nil end
    local ok, value = pcall(function() return CharacterStat[name] end)
    return ok and value or nil
end

local function captureStat(actor, name)
    local stats = invoke(actor, "getStats", nil)
    local stat = characterStat(name)
    if not stats or stat == nil then return nil end
    return finite(invoke(stats, "get", nil, stat), nil)
end

local STAT_VECTOR = {
    "ANGER", "BOREDOM", "DISCOMFORT", "ENDURANCE", "FATIGUE", "FITNESS",
    "FOOD_SICKNESS", "HUNGER", "IDLENESS", "INTOXICATION", "MORALE",
    "NICOTINE_WITHDRAWAL", "PAIN", "PANIC", "POISON", "SANITY", "SICKNESS",
    "STRESS", "TEMPERATURE", "THIRST", "UNHAPPINESS", "WETNESS",
    "ZOMBIE_FEVER", "ZOMBIE_INFECTION",
}

--- Read one native CharacterStat without mutating it. Unknown engine symbols
--- deliberately return the supplied fallback so minor native changes fail soft.
function vitals.characterStat(actor, name, fallback)
    local value = captureStat(actor, tostring(name or ""))
    if value == nil then return fallback end
    return value
end

function vitals.environmentalStress(actor)
    return vitals.characterStat(actor, "STRESS", 0)
end

function vitals.nicotineWithdrawal(actor)
    return vitals.characterStat(actor, "NICOTINE_WITHDRAWAL", 0)
end

function vitals.effectiveNicotineStress(actor)
    local stats = invoke(actor, "getStats", nil)
    return finite(invoke(stats, "getNicotineStress", nil), nil)
end

function vitals.characterStatsEnabled()
    if SystemDisabler == nil then return nil end
    local ok, value = pcall(function() return SystemDisabler.doCharacterStats end)
    if not ok then return nil end
    return value == true
end

--- Stable-order native vector used only by the opt-in live probe.
function vitals.statVector(actor)
    local values = {}
    for _, name in ipairs(STAT_VECTOR) do
        values[name] = captureStat(actor, name)
    end
    values.NICOTINE_EFFECTIVE = vitals.effectiveNicotineStress(actor)
    return values
end

function vitals.statNames()
    local copy = {}
    for index, name in ipairs(STAT_VECTOR) do copy[index] = name end
    return copy
end

local function setRequired(object, name, ...)
    if object == nil then return false, "native target is unavailable for " .. tostring(name) end
    local ok, callback = pcall(function() return object[name] end)
    if not ok or type(callback) ~= "function" then
        return false, "native setter is unavailable: " .. tostring(name)
    end
    local applied, reason = pcall(callback, object, ...)
    if not applied then
        if SC.Call and type(SC.Call.logEngineFailure) == "function" then
            SC.Call.logEngineFailure(name, reason)
        end
        return false, "native setter failed: " .. tostring(name) .. ": " .. tostring(reason)
    end
    return true
end

-- The clock Knox progress is measured against: the character's own survival
-- hours, falling back to world age exactly as BodyDamage.update() does. Shared
-- so the capture, the restore and the medical reading cannot drift apart.
function vitals.infectionClock(character)
    local current = finite(invoke(character, "getHoursSurvived", -1), -1)
    if current < 0 and type(getGameTime) == "function" then
        local ok, time = pcall(getGameTime)
        if ok and time ~= nil then
            current = finite(invoke(time, "getWorldAgeHours", -1), -1)
        end
    end
    if current < 0 then return nil end
    return current
end

-- Where the infection should read as having started, on this actor's clock, so
-- a restored companion carries on from where it left off. Saves written before
-- this existed keep their absolute value, which is the best they can offer.
function vitals.restoredInfectionTime(actor, saved)
    local elapsed = finite(saved.infectionElapsedHours, nil)
    if saved.infected == true and elapsed ~= nil and elapsed >= 0 then
        local now = vitals.infectionClock(actor)
        if now ~= nil then return math.max(0, now - elapsed) end
    end
    return finite(saved.infectionTime, -1)
end

local function capturePart(part)
    return {
        type = tostring(invoke(part, "getType", "unknown")),
        health = finite(invoke(part, "getHealth", 100), 100),
        bitten = invoke(part, "bitten", false) == true,
        knoxInfected = invoke(part, "IsInfected", false) == true,
        scratched = invoke(part, "scratched", false) == true,
        cut = invoke(part, "isCut", false) == true,
        deepWound = invoke(part, "isDeepWounded", false) == true,
        bleeding = invoke(part, "bleeding", false) == true,
        bandaged = invoke(part, "bandaged", false) == true,
        bandageDirty = invoke(part, "isBandageDirty", false) == true,
        bandageXp = invoke(part, "isGetBandageXp", nil),
        bandageLife = finite(invoke(part, "getBandageLife", 0), 0),
        bandageType = invoke(part, "getBandageType", nil),
        biteTime = finite(invoke(part, "getBiteTime", 0), 0),
        scratchTime = finite(invoke(part, "getScratchTime", 0), 0),
        cutTime = finite(invoke(part, "getCutTime", 0), 0),
        deepWoundTime = finite(invoke(part, "getDeepWoundTime", 0), 0),
        bleedingTime = finite(invoke(part, "getBleedingTime", 0), 0),
        fractureTime = finite(invoke(part, "getFractureTime", 0), 0),
        burnTime = finite(invoke(part, "getBurnTime", 0), 0),
        stitchTime = finite(invoke(part, "getStitchTime", 0), 0),
        stitchXp = invoke(part, "isGetStitchXp", nil),
        stitched = invoke(part, "stitched", false) == true,
        haveGlass = invoke(part, "haveGlass", false) == true,
        haveBullet = invoke(part, "haveBullet", false) == true,
        splint = invoke(part, "isSplint", false) == true,
        splintXp = invoke(part, "isGetSplintXp", nil),
        splintFactor = finite(invoke(part, "getSplintFactor", 0), 0),
        splintItem = invoke(part, "getSplintItem", nil),
        additionalPain = finite(invoke(part, "getAdditionalPain", 0), 0),
        stiffness = finite(invoke(part, "getStiffness", 0), 0),
        woundInfection = finite(invoke(part, "getWoundInfectionLevel", 0), 0),
        infectedWound = invoke(part, "isInfectedWound", false) == true,
        alcohol = finite(invoke(part, "getAlcoholLevel", 0), 0),
        plantain = finite(invoke(part, "getPlantainFactor", 0), 0),
        comfrey = finite(invoke(part, "getComfreyFactor", 0), 0),
        garlic = finite(invoke(part, "getGarlicFactor", 0), 0),
    }
end

function vitals.capture(actor, includeStress)
    if actor == nil then
        return nil, "actor is required"
    end
    local body = invoke(actor, "getBodyDamage", nil)
    if body == nil then
        return nil, "native body damage is unavailable"
    end

    -- Knox progress is measured from getInfectionTime against the character's
    -- OWN survival clock. A companion's native actor is built fresh on load, so
    -- that clock restarts at zero and a restored absolute timestamp put the
    -- infection back at the very beginning -- every load, for everybody. Save
    -- how far it had got instead, and re-anchor it to the new actor's clock.
    local infectionStarted = finite(invoke(body, "getInfectionTime", -1), -1)
    local infectionNow = vitals.infectionClock(actor)
    local infectionElapsed
    if invoke(body, "isInfected", false) == true and infectionStarted >= 0
        and infectionNow ~= nil and infectionNow >= 0 then
        infectionElapsed = math.max(0, infectionNow - infectionStarted)
    end

    local result = {
        health = finite(invoke(actor, "getHealth", 100), 100),
        hoursSurvived = finite(invoke(actor, "getHoursSurvived", -1), -1),
        infectionElapsedHours = infectionElapsed,
        overallHealth = finite(invoke(body, "getOverallBodyHealth", 100), 100),
        infected = invoke(body, "isInfected", false) == true,
        infectionTime = finite(invoke(body, "getInfectionTime", -1), -1),
        infectionMortalityDuration = finite(invoke(body, "getInfectionMortalityDuration", -1), -1),
        apparentInfection = finite(invoke(body, "getApparentInfectionLevel", 0), 0),
        hunger = captureStat(actor, "HUNGER"),
        thirst = captureStat(actor, "THIRST"),
        fatigue = captureStat(actor, "FATIGUE"),
        endurance = captureStat(actor, "ENDURANCE"),
        nicotine_withdrawal = captureStat(actor, "NICOTINE_WITHDRAWAL"),
        intoxication = captureStat(actor, "INTOXICATION"),
        timeSinceLastSmoke = finite(invoke(actor, "getTimeSinceLastSmoke", nil), nil),
        parts = {},
    }
    if includeStress then result.stress = captureStat(actor, "STRESS") end

    local parts = invoke(body, "getBodyParts", nil)
    if parts ~= nil and type(parts.size) == "function" and type(parts.get) == "function" then
        local count = math.min(32, SC.NativeList.size(parts))
        for index = 0, count - 1 do
            local part = SC.NativeList.get(parts, index)
            if part ~= nil then
                result.parts[#result.parts + 1] = capturePart(part)
            end
        end
    end
    return result
end

local function applyPart(part, saved, bodyInfected)
    -- BodyPart.SetBitten(boolean) infects the part even when passed false in
    -- Build 42.21. The two-argument overload only marks a real infected bite.
    -- Restore the part flag explicitly so BodyDamage.update cannot turn a
    -- healthy companion after the body's immediate post-restore verification.
    local partKnox = saved.knoxInfected == true
        or (saved.knoxInfected == nil and saved.bitten == true and bodyInfected)
    local operations = {
        { "SetHealth", finite(saved.health, 100) },
        { "SetBitten", saved.bitten == true, partKnox },
        { "SetInfected", partKnox },
        -- BodyPart.setScratched takes (flag, forceNoInfection). Verified in the
        -- 42.20.4 bytecode: a FALSE second argument makes the engine call
        -- generateZombieInfection(), a fresh Knox roll. BodyPart.setCut exposes
        -- only its one-argument, no-new-infection form. Restore must reproduce
        -- the saved state, never invent new infection -- the saved local wound
        -- level is written back below.
        { "setScratched", saved.scratched == true, true },
        { "setCut", saved.cut == true },
        { "setDeepWounded", saved.deepWound == true },
        { "setBleeding", saved.bleeding == true },
        { "setBandaged", saved.bandaged == true, finite(saved.bandageLife, 0),
            saved.bandageDirty == true, tostring(saved.bandageType or "") },
        { "setBiteTime", finite(saved.biteTime, 0) },
        { "setScratchTime", finite(saved.scratchTime, 0) },
        { "setCutTime", finite(saved.cutTime, 0) },
        { "setDeepWoundTime", finite(saved.deepWoundTime, 0) },
        { "setBleedingTime", finite(saved.bleedingTime, 0) },
        { "setFractureTime", finite(saved.fractureTime, 0) },
        { "setBurnTime", finite(saved.burnTime, 0) },
        { "setStitchTime", finite(saved.stitchTime, 0) },
        { "setStitched", saved.stitched == true },
        { "setHaveGlass", saved.haveGlass == true },
        { "setHaveBullet", saved.haveBullet == true, 0 },
        { "setSplint", saved.splint == true, finite(saved.splintFactor, 0) },
        { "setSplintFactor", finite(saved.splintFactor, 0) },
        { "setSplintItem", tostring(saved.splintItem or "") },
        { "setAdditionalPain", finite(saved.additionalPain, 0) },
        { "setStiffness", finite(saved.stiffness, 0) },
        { "setWoundInfectionLevel", finite(saved.woundInfection, 0) },
        { "setAlcoholLevel", finite(saved.alcohol, 0) },
        { "setPlantainFactor", finite(saved.plantain, 0) },
        { "setComfreyFactor", finite(saved.comfrey, 0) },
        { "setGarlicFactor", finite(saved.garlic, 0) },
    }
    local unpackFn = table.unpack or unpack
    for _, operation in ipairs(operations) do
        local ok, reason = setRequired(part, unpackFn(operation))
        if not ok then return false, reason end
    end
    -- Applying a cover can clear eligibility. Restore the saved flags after
    -- all wound setters so exposing and re-covering a part cannot award XP again.
    if type(saved.bandageXp) == "boolean" then
        local okay, reason = setRequired(part, "setGetBandageXp", saved.bandageXp)
        if not okay then return false, reason end
        if invoke(part, "isGetBandageXp", nil) ~= saved.bandageXp then
            return false, "bandage_xp_restore_mismatch"
        end
    end
    if type(saved.stitchXp) == "boolean" then
        local okay, reason = setRequired(part, "setGetStitchXp", saved.stitchXp)
        if not okay then return false, reason end
        if invoke(part, "isGetStitchXp", nil) ~= saved.stitchXp then
            return false, "stitch_xp_restore_mismatch"
        end
    end
    if type(saved.splintXp) == "boolean" then
        local okay, reason = setRequired(part, "setGetSplintXp", saved.splintXp)
        if not okay then return false, reason end
        if invoke(part, "isGetSplintXp", nil) ~= saved.splintXp then
            return false, "splint_xp_restore_mismatch"
        end
    end
    return true
end

function vitals.apply(actor, saved)
    if actor == nil or type(saved) ~= "table" then
        return false, "actor and native vitals are required"
    end
    local body = invoke(actor, "getBodyDamage", nil)
    if body == nil then
        return false, "native body damage is unavailable"
    end

    local currentParts = invoke(body, "getBodyParts", nil)
    local byType = {}
    if currentParts ~= nil and type(currentParts.size) == "function"
        and type(currentParts.get) == "function" then
        local count = math.min(32, SC.NativeList.size(currentParts))
        for index = 0, count - 1 do
            local part = SC.NativeList.get(currentParts, index)
            byType[tostring(invoke(part, "getType", "unknown"))] = part
        end
    end
    if type(saved.parts) == "table" then
        for _, savedPart in ipairs(saved.parts) do
            if type(savedPart) == "table" then
                local part = byType[tostring(savedPart.type)]
                if part == nil then
                    return false, "saved native body part is unavailable: " .. tostring(savedPart.type)
                end
                local applied, reason = applyPart(part, savedPart,
                    saved.infected == true)
                if not applied then return false, reason end
            end
        end
    end

    -- A replacement IsoPlayer starts with a fresh survival clock. Preserve the
    -- original age before re-anchoring infection time; otherwise an infection
    -- older than the new clock is clamped to hour zero and its percentage falls
    -- every time the companion is loaded. Older saves at least need a clock as
    -- long as their recorded infection span.
    local savedHours = finite(saved.hoursSurvived, -1)
    local elapsed = saved.infected == true
        and finite(saved.infectionElapsedHours, -1) or -1
    local clockTarget = savedHours >= 0 and math.max(savedHours, elapsed)
        or elapsed >= 0 and math.max(finite(vitals.infectionClock(actor), 0), elapsed)
        or nil
    if clockTarget ~= nil then
        local clockOk, clockReason = setRequired(actor, "setHoursSurvived", clockTarget)
        if not clockOk then return false, clockReason end
    end

    local overall = math.max(0.1, finite(saved.overallHealth, finite(saved.health, 100)))
    local actorHealth = math.max(0.1, finite(saved.health, overall))
    local operations = {
        { body, "setInfected", saved.infected == true },
        { body, "setInfectionTime", vitals.restoredInfectionTime(actor, saved) },
        { body, "setInfectionMortalityDuration", finite(saved.infectionMortalityDuration, -1) },
        { body, "setOverallBodyHealth", overall },
        { actor, "setHealth", actorHealth },
    }
    local unpackFn = table.unpack or unpack
    for _, operation in ipairs(operations) do
        local ok, reason = setRequired(unpackFn(operation))
        if not ok then return false, reason end
    end

    local stats = invoke(actor, "getStats", nil)
    local restoredNeeds = {}
    -- Companions are reconstructed on load. Optional fields retain older save
    -- compatibility, while new saves preserve exhaustion instead of granting
    -- a fresh actor's default sleep and stamina on every reload.
    for _, entry in ipairs({ { "HUNGER", saved.hunger }, { "THIRST", saved.thirst },
        { "FATIGUE", saved.fatigue }, { "ENDURANCE", saved.endurance },
        { "STRESS", saved.stress },
        { "NICOTINE_WITHDRAWAL", saved.nicotine_withdrawal, 0.51 },
        { "INTOXICATION", saved.intoxication, 100 } }) do
        local stat = characterStat(entry[1])
        local amount = finite(entry[2], nil)
        if stats and stat ~= nil and amount ~= nil then
            amount = math.max(0, math.min(entry[3] or 1, amount))
            local ok, reason = setRequired(stats, "set", stat, amount)
            if not ok then return false, reason end
            restoredNeeds[#restoredNeeds + 1] = { name = entry[1], amount = amount,
                field = string.lower(entry[1]) }
        end
    end

    local smokeTime = finite(saved.timeSinceLastSmoke, nil)
    if smokeTime ~= nil then
        smokeTime = math.max(0, math.min(10, smokeTime))
        local ok, reason = setRequired(actor, "setTimeSinceLastSmoke", smokeTime)
        if not ok then return false, reason end
    end
    local verified, verifyReason = vitals.capture(actor, saved.stress ~= nil)
    if verified == nil then return false, verifyReason end
    if smokeTime ~= nil and math.abs((verified.timeSinceLastSmoke or -1) - smokeTime) > 0.001 then
        return false, "smoke_time_restore_mismatch"
    end
    -- The survival clock is a double, but BodyDamage stores infection time as
    -- a 32-bit float on that same clock. Years into a game its rounding alone
    -- exceeds a thousandth of an hour, so allow a few float steps at this
    -- magnitude rather than rejecting a correct restore.
    local infectionTolerance = math.max(0.001,
        math.abs(finite(verified.hoursSurvived, 0)) * 2 ^ -22)
    if verified.infected ~= (saved.infected == true)
        or math.abs(finite(verified.overallHealth, -1) - overall) > 0.1
        or math.abs(finite(verified.health, -1) - actorHealth) > 0.1
        or clockTarget ~= nil and math.abs(finite(verified.hoursSurvived, -1)
            - clockTarget) > 0.001
        or elapsed >= 0 and math.abs(finite(verified.infectionElapsedHours, -1)
            - elapsed) > infectionTolerance then
        return false, "native vitals did not retain restored health/infection state"
    end
    for _, entry in ipairs(restoredNeeds) do
        local value = verified[entry.field]
        if type(value) ~= "number" or math.abs(value - entry.amount) > 0.001 then
            return false, "native vitals did not retain restored " .. string.lower(entry.name)
        end
    end
    return true
end

function vitals.summary(actor)
    if actor == nil then return nil, "actor is required" end
    local body = invoke(actor, "getBodyDamage", nil)
    if body == nil then return nil, "native body damage is unavailable" end
    local health = finite(invoke(body, "getOverallBodyHealth", 100), 100)
    local infected = invoke(body, "isInfected", false) == true
    local apparentInfection = finite(invoke(body, "getApparentInfectionLevel", 0), 0)
    local wounds = 0
    local bleeding = 0
    local bites = 0
    local parts = invoke(body, "getBodyParts", nil)
    if parts ~= nil and type(parts.size) == "function" and type(parts.get) == "function" then
        local count = math.min(32, SC.NativeList.size(parts))
        for index = 0, count - 1 do
            local part = SC.NativeList.get(parts, index)
            if part ~= nil then
                local bitten = invoke(part, "bitten", false) == true
                if bitten then bites = bites + 1 end
                if invoke(part, "bleeding", false) == true then bleeding = bleeding + 1 end
                if bitten or invoke(part, "scratched", false) == true
                    or invoke(part, "isCut", false) == true
                    or invoke(part, "isDeepWounded", false) == true
                    or finite(invoke(part, "getBurnTime", 0), 0) > 0 then
                    wounds = wounds + 1
                end
            end
        end
    end
    return {
        health = health,
        wounds = wounds,
        bleeding = bleeding,
        bites = bites,
        knox = infected,
        apparentInfection = apparentInfection,
    }
end

return vitals
