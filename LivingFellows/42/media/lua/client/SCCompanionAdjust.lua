-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Adjust = {}
SC.CompanionAdjust = Adjust

local needFields = { hunger = true, thirst = true, fatigue = true, stress = true }
local relationshipFields = { trust = true, bond = true }
local skillOptions = { strict = true, exactPassive = true }
-- Each companion takes at most this much trust and this much bond change per
-- game day from all add-ons together, counted in measured size.
local RELATIONSHIP_BUDGET = 10

local function bounded(value, minimum, maximum)
    return type(value) == "number" and value >= minimum and value <= maximum
end

local function validate(change, relationship)
    if type(change) ~= "table" or getmetatable(change) ~= nil then
        return "changes", "must be a plain table"
    end
    local entries = 0
    for field, value in pairs(change) do
        if relationship and relationshipFields[field] then
            if not bounded(value, -10, 10) or value ~= math.floor(value) then
                return field, "must be a whole-number delta from -10 to 10"
            end
            entries = entries + 1
        elseif field == "health" then
            if not bounded(value, -50, 50) then return field, "must be a delta from -50 to 50" end
            entries = entries + 1
        elseif field == "needs" or field == "skills" then
            if type(value) ~= "table" or getmetatable(value) ~= nil then return field, "must be a plain table" end
            local count = 0
            for key, delta in pairs(value) do
                count = count + 1
                if field == "needs" and not needFields[key] then
                    return type(key) == "string" and field .. "." .. key or field,
                        "must name hunger, thirst, fatigue or stress"
                elseif field == "skills" then
                    if type(key) ~= "string" or #key == 0 or #key > 96 then
                        return field, "must use exact native perk IDs"
                    end
                    if count > 128 then return field, "allows up to 128 perks" end
                end
                if not bounded(delta, -1, 1) or field == "skills" and delta ~= math.floor(delta) then
                    return field .. "." .. key, field == "skills" and "must be -1, 0 or 1" or "must be a delta from -1 to 1"
                end
            end
            entries = entries + count
        else
            return type(field) == "string" and field or "changes", "is not an adjustment field"
        end
    end
    if entries == 0 then return "changes", "must include at least one delta" end
end

local function currentDay(utility)
    local clock = type(getGameTime) == "function" and getGameTime() or nil
    local hours = utility.call(clock, "getWorldAgeHours")
    if not bounded(hours, 0, math.huge) or hours == math.huge then return nil end
    return math.floor(hours / 24)
end

local function eligible(id)
    local registry, utility = SC.Registry, SC.GameplayUtil
    if not registry.isValidId(id) then return nil, "companion_not_found" end
    local record = registry.byId(id)
    if SC.Vehicle and SC.Vehicle.contains and SC.Vehicle.contains(id)
        or SC.Expedition and SC.Expedition.isMemberId and SC.Expedition.isMemberId(id)
        or SC.Persistence.pendingRestoreStatus and SC.Persistence.pendingRestoreStatus(id) then
        return nil, "companion_unavailable"
    end
    if record == nil or record.recruited ~= true or SC.PeopleEscort and SC.PeopleEscort.isEscorted(record) then
        return nil, "companion_not_found"
    end
    local actor = record.actor
    if actor == nil or not registry.isActive(actor, id)
        or utility.isDead(actor) or utility.squareOf(actor) == nil
        or type(record.runtime) == "table" and record.runtime.adjustmentPending then
        return nil, "companion_unavailable"
    end
    return record
end

local function applySkill(actor, row, slot)
    local called, applied = pcall(SC.Persistence.applySkills, actor, { row[slot] }, skillOptions)
    local fitnessOK = true
    if row.fitness ~= nil then
        local fitnessCalled, fitnessRestored = pcall(SC.Vitals.restoreFitnessCondition, actor, row.fitness)
        fitnessOK = fitnessCalled and fitnessRestored == true
    end
    return called and applied == true and fitnessOK
end

local function transact(record, plan, skills, measured)
    local actor = record.actor
    local runtime = type(record.runtime) == "table" and record.runtime or {}
    record.runtime = runtime
    runtime.adjustmentPending = true
    local completed, okay = 0, true
    for index, change in ipairs(skills) do
        completed = index
        okay = applySkill(actor, change, "after")
        if not okay then break end
        measured.skills[change.after.id] = change.after.level - change.before.level
    end
    local attemptedVitals = okay
    local actual
    if attemptedVitals then
        local called, applied, observed = pcall(SC.Vitals.apply, actor, plan, "apply")
        okay, actual = called and applied == true, observed
    end
    if okay then return actual, runtime end

    local restored = true
    if attemptedVitals then
        local called, rolledBack = pcall(SC.Vitals.apply, actor, plan, "rollback")
        restored = called and rolledBack == true
    end
    for index = completed, 1, -1 do
        restored = applySkill(actor, skills[index], "before") and restored
    end
    if restored then
        runtime.adjustmentPending = nil
    elseif SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
        SC.Diagnostics.report("companion-adjust", record.id, "native adjustment rollback could not be verified")
    end
    return nil
end

-- Today's remaining budget, or the field that would overspend it.
local function relationshipUsed(ledger, day)
    if ledger.relationshipDay ~= day then return 0, 0 end
    return ledger.trustUsed or 0, ledger.bondUsed or 0
end

local function overspent(ledger, day, change)
    local trustUsed, bondUsed = relationshipUsed(ledger, day)
    if change.trust and math.abs(change.trust) > RELATIONSHIP_BUDGET - trustUsed then return "trust" end
    if change.bond and math.abs(change.bond) > RELATIONSHIP_BUDGET - bondUsed then return "bond" end
end

local function spend(ledger, day, measured)
    local trustUsed, bondUsed = relationshipUsed(ledger, day)
    trustUsed = math.min(RELATIONSHIP_BUDGET, trustUsed + math.abs(measured.trust or 0))
    bondUsed = math.min(RELATIONSHIP_BUDGET, bondUsed + math.abs(measured.bond or 0))
    if trustUsed == 0 and bondUsed == 0 then return false end
    ledger.relationshipDay, ledger.trustUsed, ledger.bondUsed = day, trustUsed, bondUsed
    return true
end

local function commitAdjustment(record, ledger, skills, day, measured)
    local changed = measured.health ~= nil and math.abs(measured.health) > 0.001
    if (measured.trust or measured.bond) and spend(ledger, day, measured) then changed = true end
    for field, delta in pairs(measured.needs or {}) do
        if math.abs(delta) > 0.001 then
            changed = true
            if field == "stress" then ledger.stress = true end
        end
    end
    if #skills > 0 then
        local days = {}
        for id, last in pairs(ledger.skillDays or {}) do
            if last >= day then days[id] = last end
        end
        for _, row in ipairs(skills) do
            local id = row.after.id
            days[id] = day
            if id == "Strength" or id == "Fitness" then
                ledger.exactPassive = ledger.exactPassive or {}
                ledger.exactPassive[id] = true
            end
        end
        ledger.skillDays = days
        changed = true
    end
    if changed then
        record.addonAdjustments = SC.Persistence.copyAdjustmentLedger(ledger)
        record.adjustmentSerial = (record.adjustmentSerial or 0) + 1
    end
end

-- relationship is true for API 1.4 callers, which may also send trust and bond.
function Adjust.adjust(id, change, relationship)
    local record, reason = eligible(id)
    if not record then return nil, reason end
    local path, rule = validate(change, relationship == true)
    if path then return nil, "adjustment_invalid", path, rule end
    local persistence, utility = SC.Persistence, SC.GameplayUtil
    local ledger = persistence.copyAdjustmentLedger(record.addonAdjustments) or {}
    local measured, skills, day = {}, {}, nil
    local native, nativeFields = {}, false
    for field, value in pairs(change) do
        if not relationshipFields[field] then native[field], nativeFields = value, true end
    end
    local shifting = change.trust ~= nil or change.bond ~= nil
    if change.skills then
        local invalidPerk
        skills, measured.skills, invalidPerk = persistence.prepareSkillAdjustment(record.actor, change.skills)
        if not skills then
            if invalidPerk then
                return nil, "adjustment_invalid", "skills." .. invalidPerk, "must name an exact native perk"
            end
            return nil, "adjustment_invalid"
        end
        if #skills > 0 then
            day = currentDay(utility)
            if day == nil then return nil, "adjustment_invalid" end
            for _, row in ipairs(skills) do
                local previous = ledger.skillDays and ledger.skillDays[row.after.id]
                if previous and previous >= day then
                    return nil, "skill_cooldown", "skills." .. row.after.id, "can change once per companion per game day"
                end
            end
            local used = #skills
            for _, previous in pairs(ledger.skillDays or {}) do
                if previous >= day then used = used + 1 end
            end
            if used > 128 then return nil, "adjustment_invalid" end
        end
    end
    if shifting then
        day = day or currentDay(utility)
        if day == nil then return nil, "adjustment_invalid" end
        local field = overspent(ledger, day, change)
        if field then
            return nil, "relationship_limit_reached", field,
                "can change at most 10 per companion per game day across all add-ons"
        end
    end
    local plan
    if nativeFields then
        plan = SC.Vitals.prepareAdjustment(record.actor, native)
        if not plan then return nil, "adjustment_invalid" end
    end
    -- Trust and bond commit first because only their save write can fail
    -- cleanly; a later native failure puts them back exactly.
    local receipt
    if shifting then
        local shifted
        shifted, receipt = SC.Commands.adjustRelationship(record.actor, change.trust, change.bond)
        if not shifted then return nil, "adjustment_invalid" end
        measured.trust, measured.bond = shifted.trust, shifted.bond
    end
    local runtime
    if nativeFields then
        local actual
        actual, runtime = transact(record, plan, skills, measured)
        if actual == nil then
            if receipt and not SC.Commands.undoRelationship(receipt) and SC.Diagnostics then
                SC.Diagnostics.report("companion-adjust", record.id, "relationship rollback found a newer state")
            end
            return nil, "adjustment_invalid"
        end
        if actual.health then measured.health = actual.health - plan.health.before end
        if actual.needs then
            measured.needs = {}
            for field, value in pairs(actual.needs) do measured.needs[field] = value - plan.needs[field].before end
        end
    end
    commitAdjustment(record, ledger, skills, day, measured)
    if runtime then runtime.adjustmentPending = nil end
    if receipt then SC.Commands.finishRelationship(receipt) end
    return measured
end

return Adjust
