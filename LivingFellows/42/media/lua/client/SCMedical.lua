-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.Lifecycle and type(require) == "function" then pcall(require, "SCLifecycle") end
local CoreLifecycle = SC.Lifecycle or {}
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end
if not SC.Dialogue and type(require) == "function" then pcall(require, "SCDialogue") end
if not SC.MedicalProcedures and type(require) == "function" then pcall(require, "SCMedicalProcedures") end
if not SC.MedicalMaintenance and type(require) == "function" then pcall(require, "SCMedicalMaintenance") end

SC.Medical = SC.Medical or {}
local Medical = SC.Medical
local nativeDamage = setmetatable({}, { __mode = "k" })
local healthSamples = setmetatable({}, { __mode = "k" })
-- Kahlua does not reliably collect weak-key tables. Release entries explicitly.
local assessmentCache = {}
local inventoryVersions = setmetatable({}, { __mode = "k" })
local bodyRevision = 0
local quietSupplyMisses = setmetatable({}, { __mode = "k" })
local QUIET_SUPPLY_MISS_MS = 1000
local noteHealthAssessment

function Medical.inventoryVersion(container)
    if container == nil then return nil end
    local version = inventoryVersions[container] or 0
    inventoryVersions[container] = version
    return version
end

function Medical.noteInventoryChanged(container)
    local version = inventoryVersions[container]
    if version ~= nil then inventoryVersions[container] = version + 1 end
end

function Medical.bodyRevision() return bodyRevision end

-- Quiet observations can renew early by actor and routine without extending
-- the time any caller can rely on an old observation.
function Medical.advisoryAge(actor,lane,maximum,spread)
    local utility=SC.GameplayUtil
    local key=tostring(utility.idOf(actor))..":"..lane
    return maximum-math.abs(utility.stableHash(key))%(spread+1)
end

local function ownedRecord(actor)
    local registry = SC.Registry
    local id = registry and registry.idOf and registry.idOf(actor)
    local record = id and registry.byId and registry.byId(id)
    return record and record.actor == actor and record or nil
end

-- BodyDamage may emit this inside a Lua-to-native call. Only copy supplied
-- arguments and Lua registry data here; defer native reads and logging.
function Medical.noteNativeDamage(actor, reason, amount)
    if not ownedRecord(actor) or type(reason) ~= "string" or type(amount) ~= "number"
        or amount ~= amount or amount <= 0 or amount == math.huge then return end
    assessmentCache[actor] = nil
    quietSupplyMisses[actor] = nil
    bodyRevision = bodyRevision + 1
    local events = nativeDamage[actor]
    if not events then events = {}; nativeDamage[actor] = events end
    reason = string.sub(reason, 1, 48)
    local latest = events[#events]
    if not latest or latest.reason ~= reason then
        if #events == 4 then table.remove(events, 1) end
        latest = { reason = reason, count = 0, amount = 0 }
        events[#events + 1] = latest
    end
    latest.count, latest.amount = latest.count + 1, latest.amount + amount
    latest.sampledAt = healthSamples[actor] and healthSamples[actor].at
end
local downed = setmetatable({}, { __mode = "k" })
local treatmentState = setmetatable({}, { __mode = "k" })
local travelRouteProof = setmetatable({}, { __mode = "k" })
local rescueRouteRetry = setmetatable({}, { __mode = "k" })
-- Companions the player is bandaging right now; they hold still until the
-- player's timed action ends or stops refreshing the hold.
local receivingCare = setmetatable({}, { __mode = "k" })
local helpRequestedAt = setmetatable({}, { __mode = "k" })
-- Decision scoring asks whether a helper carries a splint once per injured
-- ally on every pass; one recursive inventory scan serves them all briefly.
-- Treatment itself always searches afresh before taking the item.
local splintPresence = setmetatable({}, { __mode = "k" })
local SPLINT_PRESENCE_MS = 1000
-- helper -> patient -> { at, ready, reason } for decision reads of
-- canTreatPatient; cleared with the patient or helper it describes.
local treatReadiness = setmetatable({}, { __mode = "k" })
local TREAT_READINESS_MS = 1000
local bodyFactsScratch = {}
local treatmentSpeechAt = setmetatable({}, { __mode = "k" })

local function U()
    return SC.GameplayUtil
end

local function booleanMethod(value, names)
    local utility = U()
    for _, name in ipairs(names) do
        local result, ok = utility.call(value, name)
        if ok then return result == true end
    end
    return false
end

local function numberMethod(value, names, fallback)
    local utility = U()
    for _, name in ipairs(names) do
        local result, ok = utility.call(value, name)
        if ok and type(result) == "number" then return result end
    end
    return fallback or 0
end

-- Build 42's getApparentInfectionLevel() is max(ZOMBIE_FEVER, ZOMBIE_INFECTION,
-- FOOD_SICKNESS), so a companion with food poisoning reads as a rising Knox
-- infection and can trip the crisis escalation and turning thresholds while
-- perfectly free of the virus. Derive the real progress the way
-- BodyDamage.update() does -- (now - infectionTime) / infectionMortalityDuration
-- -- and keep the apparent value separately for anything that means "looks ill".
-- The engine measures an IsoPlayer (which companions are) against
-- getHoursSurvived() and everything else against world age; mirror that, and
-- fall back to the apparent value only when the native numbers are unusable.
local function knoxInfectionLevel(character, body, infected, apparent,
        nativeStart, nativeDuration)
    if not infected or body == nil then return 0 end
    local duration = tonumber(nativeDuration)
        or numberMethod(body, { "getInfectionMortalityDuration" }, -1)
    local started = tonumber(nativeStart)
        or numberMethod(body, { "getInfectionTime" }, -1)
    if duration <= 0 or started < 0 then return apparent end
    local current = numberMethod(character, { "getHoursSurvived" }, -1)
    if current < 0 and type(getGameTime) == "function" then
        local ok, time = pcall(getGameTime)
        if ok and time ~= nil then
            current = numberMethod(time, { "getWorldAgeHours" }, -1)
        end
    end
    if current < 0 then return apparent end
    local progress = (current - started) / duration
    -- NaN guard: a corrupted duration must not publish a nonsense percentage.
    if progress ~= progress then return apparent end
    return math.max(0, math.min(100, progress * 100))
end

local function bodyDamage(character)
    local body, ok = U().call(character, "getBodyDamage")
    if ok then return body end
    return nil
end

local function currentHealth(character)
    local utility = U()
    local body = bodyDamage(character)
    if body ~= nil then
        local value, ok = utility.call(body, "getHealth")
        if ok and type(value) == "number" then return value, body end
    end
    return utility.nativeHealth(character), body
end

local function partName(part, index)
    local utility = U()
    local partType, ok = utility.call(part, "getType")
    if ok and partType then return tostring(partType) end
    return "part_" .. tostring(index)
end

local function hasBodyFlag(flags, bit)
    return math.floor(flags / bit) % 2 == 1
end

local function countBodyFacts(reason)
    if SC.Performance and type(SC.Performance.count) == "function" then
        SC.Performance.count("medical.body-facts." .. reason)
    end
end

local function captureNativeBodyFacts(character)
    local bridge = type(_G) == "table" and rawget(_G, "SCBridge") or nil
    if bridge == nil or SC.Call == nil or type(SC.Call.static) ~= "function" then
        countBodyFacts("unavailable")
        return nil
    end
    local protocolOkay, protocol = SC.Call.static(bridge, "getProtocol")
    local expected = SC.Identity and SC.Identity.bridgeProtocol
    if protocolOkay ~= true or expected == nil or protocol ~= expected then
        countBodyFacts("protocol-mismatch")
        return nil
    end
    local called, count = SC.Call.static(bridge, "fillBodyFacts",
        character, bodyFactsScratch)
    count = called and tonumber(count) or nil
    if count == nil or count < 0 then
        countBodyFacts("refused")
        return nil
    end
    if count > 32 or count ~= math.floor(count)
        or type(bodyFactsScratch.health) ~= "number"
        or type(bodyFactsScratch.infected) ~= "boolean"
        or type(bodyFactsScratch.apparentInfection) ~= "number"
        or type(bodyFactsScratch.infectionTime) ~= "number"
        or type(bodyFactsScratch.infectionDuration) ~= "number"
        or bodyFactsScratch.count ~= count then
        countBodyFacts("invalid-header")
        return nil
    end
    for index = 1, count do
        local base = (index - 1) * 4 + 1
        local flags = bodyFactsScratch[base + 2]
        local partIndex = bodyFactsScratch[base + 1]
        if bodyFactsScratch[base] == nil
            or type(partIndex) ~= "number" or partIndex < 0 or partIndex > 31
            or partIndex ~= math.floor(partIndex)
            or type(flags) ~= "number" or flags < 1 or flags > 16383
            or flags ~= math.floor(flags)
            or type(bodyFactsScratch[base + 3]) ~= "string" then
            countBodyFacts("invalid-part")
            return nil
        end
    end
    return bodyFactsScratch, count
end

local function verifiedTimer(part, method)
    local value, okay = U().call(part, method)
    if okay and type(value) == "number" and value == value
        and value > -math.huge and value < math.huge then return value end
    return nil
end

local function inspectPart(part, index, factFlags, factName)
    local bleeding, bitten, infected, bandaged, dirtyBandage, scratched, cut
    local deep, burned, fracture, bullet, glass
    if factFlags ~= nil then
        bleeding = hasBodyFlag(factFlags, 1)
        bitten = hasBodyFlag(factFlags, 2)
        infected = hasBodyFlag(factFlags, 4)
        bandaged = hasBodyFlag(factFlags, 8)
        dirtyBandage = hasBodyFlag(factFlags, 16)
        scratched = hasBodyFlag(factFlags, 32)
        cut = hasBodyFlag(factFlags, 64)
        deep = hasBodyFlag(factFlags, 128)
        burned = hasBodyFlag(factFlags, 256)
        fracture = hasBodyFlag(factFlags, 512)
        bullet = hasBodyFlag(factFlags, 1024)
        glass = hasBodyFlag(factFlags, 2048)
    else
        bleeding = booleanMethod(part, { "bleeding" })
            or numberMethod(part, { "getBleedingTime" }, 0) > 0
        bitten = booleanMethod(part, { "bitten" })
    -- Local, treatable WOUND infection only -- never the character's Knox (zombie)
    -- infection. BodyPart.IsInfected() returns the Knox flag, which the engine
    -- propagates to EVERY body part, so a Knox-infected companion read every part as
    -- infected (severity 30 each) and tried to change bandages over its whole body
    -- forever, filling its work queue and locking it in place. Knox is assessed
    -- separately at the character level (knoxInfected).
        infected = booleanMethod(part, { "isInfectedWound" })
        bandaged = booleanMethod(part, { "bandaged" })
    -- Native isBandageDirty() only checks bandageLife <= 0, which is also
    -- true for every completely unbandaged healthy body part.
        dirtyBandage = bandaged and booleanMethod(part, { "isBandageDirty" })
        scratched = booleanMethod(part, { "scratched" })
        cut = booleanMethod(part, { "isCut" })
        deep = booleanMethod(part, { "deepWounded", "isDeepWounded" })
        burned = numberMethod(part, { "getBurnTime" }, 0) > 0
        fracture = numberMethod(part, { "getFractureTime" }, 0) > 0
        bullet = booleanMethod(part, { "haveBullet" })
        glass = booleanMethod(part, { "haveGlass" })
    end
    -- A stock dressing stops bleeding but can preserve the timer for the
    -- exposed wound. Keep the injury active for dressing changes and monitoring.
    if bandaged then bleeding = false end
    local biteTime = verifiedTimer(part, "getBiteTime")
    local scratchTime = verifiedTimer(part, "getScratchTime")
    local cutTime = verifiedTimer(part, "getCutTime")
    local deepTime = verifiedTimer(part, "getDeepWoundTime")
    local stitchTime = verifiedTimer(part, "getStitchTime")
    local fractureTime = verifiedTimer(part, "getFractureTime")
    bitten = bitten or (biteTime or 0) > 0
    scratched = scratched or (scratchTime or 0) > 0
    cut = cut or (cutTime or 0) > 0
    deep = deep or (deepTime or 0) > 0
    local stitched = factFlags ~= nil and hasBodyFlag(factFlags, 4096)
        or booleanMethod(part, { "stitched" }) or (stitchTime or 0) > 0
    local lodged = bullet or glass
    local splintFactor = numberMethod(part, { "getSplintFactor" }, 0)
    local splinted = factFlags ~= nil and hasBodyFlag(factFlags, 8192)
        or booleanMethod(part, { "isSplint" }) or splintFactor > 0
    local active = bleeding or bitten or infected or scratched or cut or deep
        or burned or fracture or lodged or stitched
    local healed = false
    if bandaged and not active and not splinted then
        local bleedingTime = verifiedTimer(part, "getBleedingTime")
        local burnTime = verifiedTimer(part, "getBurnTime")
        active = (bleedingTime or 0) > 0
        healed = biteTime ~= nil and biteTime <= 0
            and scratchTime ~= nil and scratchTime <= 0
            and cutTime ~= nil and cutTime <= 0 and deepTime ~= nil and deepTime <= 0
            and stitchTime ~= nil and stitchTime <= 0
            and fractureTime ~= nil and fractureTime <= 0
            and bleedingTime ~= nil and bleedingTime <= 0
            and burnTime ~= nil and burnTime <= 0
    end
    local boneHealed = splinted and fractureTime ~= nil and fractureTime == 0
    local needBurnWash = burned and booleanMethod(part, { "isNeedBurnWash" })
    local alcoholLevel = verifiedTimer(part, "getAlcoholLevel")
    local woundInfectionLevel = verifiedTimer(part, "getWoundInfectionLevel")
    active = active or (woundInfectionLevel or 0) > 0
    local bodyPartName = string.lower(tostring(factName or partName(part, index)))
    local splintable = bodyPartName ~= "head"
        and bodyPartName ~= "torso_upper" and bodyPartName ~= "torso_lower"
    local needsSplint = fracture and splintable and not splinted
    local severity = 0
    if bleeding then severity = severity + 28 end
    if bitten then severity = severity + 35 end
    if infected then severity = severity + 30 end
    if deep then severity = severity + 22 end
    if fracture then severity = severity + 18 end
    if burned then severity = severity + 12 end
    if scratched or cut then severity = severity + 8 end
    if lodged then severity = severity + 10 end
    if stitched then severity = severity + 8 end
    if bandaged and not dirtyBandage then severity = severity - 18 end
    -- A wound that stopped bleeding before anyone dressed it: it heals slowly
    -- and can get infected until it is covered. A bite is Knox's business.
    local openWound = not bandaged and not bleeding and not bitten
        and (scratched or cut or deep or burned)
    return {
        part = part,
        index = index,
        name = factName or partName(part, index),
        bleeding = bleeding,
        bitten = bitten,
        infected = infected,
        bandaged = bandaged,
        dirtyBandage = dirtyBandage,
        openWound = openWound,
        scratched = scratched,
        cut = cut,
        deepWound = deep,
        burned = burned,
        needBurnWash = needBurnWash,
        alcoholLevel = alcoholLevel,
        woundInfectionLevel = woundInfectionLevel,
        fractured = fracture,
        stitched = stitched,
        stitchTime = stitchTime,
        stitchReady = stitched and stitchTime ~= nil and stitchTime >= 40,
        splinted = splinted,
        boneHealed = boneHealed,
        healed = healed,
        active = active,
        needsMaintenance = stitched and stitchTime ~= nil and stitchTime >= 40 or boneHealed,
        needsSplint = needsSplint,
        lodged = lodged,
        bullet = bullet,
        glass = glass,
        severity = severity,
    }
end

Medical.inspectWound = inspectPart

function Medical.assess(character, runtime)
    local performance = SC.Performance
    local started = performance and type(performance.preciseNowMs) == "function"
        and performance.preciseNowMs() or nil
    local utility = U()
    local health, body = currentHealth(character)
    local wounds, bleedingCount, dirtyBandages, bites, openWounds, fractures = {}, 0, 0, 0, 0, 0
    local woundCount, maintenanceCount, procedureCount = 0, 0, 0
    local nativeFacts, nativeCount
    if body then
        nativeFacts, nativeCount = captureNativeBodyFacts(character)
    else
        countBodyFacts("no-body")
    end
    if nativeFacts then health = nativeFacts.health end
    local function appendWound(wound)
        if wound.active or wound.bandaged or wound.splinted then wounds[#wounds + 1] = wound end
        if wound.active then woundCount = woundCount + 1 end
        if wound.needsMaintenance then maintenanceCount = maintenanceCount + 1 end
        if wound.bullet or wound.glass or wound.needBurnWash or wound.deepWound and not wound.glass
            or wound.infected and SC.MedicalProcedures
                and SC.MedicalProcedures.disinfectReady(character,wound.index,wound.alcoholLevel) then
            procedureCount = procedureCount + 1
        end
        if wound.bleeding and not wound.bandaged then bleedingCount = bleedingCount + 1 end
        if wound.dirtyBandage and wound.active then dirtyBandages = dirtyBandages + 1 end
        if wound.bitten then bites = bites + 1 end
        if wound.openWound then openWounds = openWounds + 1 end
        if wound.needsSplint then fractures = fractures + 1 end
    end
    if nativeFacts then
        if performance and type(performance.count) == "function" then
            performance.count("medical.body-facts.bridge")
        end
        for index = 1, nativeCount do
            local base = (index - 1) * 4 + 1
            appendWound(inspectPart(nativeFacts[base], nativeFacts[base + 1],
                nativeFacts[base + 2], nativeFacts[base + 3]))
        end
    else
        if performance and type(performance.count) == "function" then
            performance.count("medical.body-facts.lua-fallback")
        end
        local bodyParts = body and select(1, utility.call(body, "getBodyParts")) or nil
        utility.each(bodyParts, 32, function(part, index)
            appendWound(inspectPart(part, index))
        end)
    end
    table.sort(wounds, function(a, b) return a.severity > b.severity end)

    local infected, apparentInfectionLevel
    if nativeFacts then
        infected = nativeFacts.infected
        apparentInfectionLevel = nativeFacts.apparentInfection
    else
        infected = body and booleanMethod(body, { "IsInfected", "isInfected" }) or false
        apparentInfectionLevel = body
            and numberMethod(body, { "getApparentInfectionLevel" }, 0) or 0
    end
    local infectionLevel = knoxInfectionLevel(character, body, infected,
        apparentInfectionLevel, nativeFacts and nativeFacts.infectionTime,
        nativeFacts and nativeFacts.infectionDuration)
    local terminalKnox = infected and infectionLevel >= 99.5
    local state = downed[character]
    local assessment = {
        actor = character,
        bodyDamage = body,
        health = health,
        alive = health > 0 and not utility.isDead(character),
        wounds = wounds,
        woundCount = woundCount,
        maintenanceCount = maintenanceCount,
        needsMaintenance = maintenanceCount > 0,
        procedureCount = procedureCount,
        needsProcedure = procedureCount > 0,
        bleedingCount = bleedingCount,
        dirtyBandages = dirtyBandages,
        bites = bites,
        knoxInfected = infected,
        infectionLevel = infectionLevel,
        apparentInfectionLevel = apparentInfectionLevel,
        terminalKnox = terminalKnox,
        -- Only an explicit legacy state requires recovery. Low body health is
        -- not a downed state and cannot be healed by an empty bandage action.
        downed = state ~= nil or type(runtime) == "table" and runtime.downed == true,
        critical = health > 0 and health <= (utility.config("medicalCriticalHealth")),
        needsBandage = bleedingCount > 0,
        needsBandageChange = dirtyBandages > 0,
        openWounds = openWounds,
        needsDressing = openWounds > 0,
        needsSplint = fractures > 0,
        unsplintedFractures = fractures,
    }
    if started and type(performance.record) == "function" then
        performance.record("medical.assess", nil,
            math.max(0, performance.preciseNowMs() - started))
    end
    if noteHealthAssessment then noteHealthAssessment(character, assessment) end
    return assessment
end

function Medical.invalidate(character)
    if character ~= nil then
        assessmentCache[character] = nil
        quietSupplyMisses[character] = nil
        bodyRevision = bodyRevision + 1
        splintPresence[character] = nil
        treatReadiness[character] = nil
        for _, byPatient in pairs(treatReadiness) do byPatient[character] = nil end
    end
end

-- Decision and presentation reads only. Treatment and its verification use
-- Medical.assess so both sides of a body mutation are read fresh.
function Medical.assessCached(character, runtime, maxAgeMs, allowStable)
    if character == nil then return Medical.assess(character, runtime) end
    local utility = U()
    local health, body = currentHealth(character)
    local now = utility.nowMs()
    local maxAge = math.max(0, tonumber(maxAgeMs)
        or utility.config("medicalAssessCacheMs"))
    local bucket = math.floor(health)
    local infected = body and booleanMethod(body, { "IsInfected", "isInfected" }) or false
    local entry = assessmentCache[character]
    local stable = allowStable and entry and entry.body == body and body ~= nil
        and entry.health == health and entry.assessment.alive and health > 0
        and not entry.assessment.critical and not entry.assessment.downed
        and not infected and type(entry.assessment.wounds) == "table" and #entry.assessment.wounds == 0
    if stable then
        entry.stableAge=entry.stableAge or Medical.advisoryAge(character,"personal-assessment",250,100)
        maxAge=math.max(maxAge,entry.stableAge)
    end
    if entry == nil or entry.body ~= body or entry.bucket ~= bucket
        or allowStable and entry.health ~= health
        or entry.assessment.knoxInfected ~= infected
        or now < entry.at or now - entry.at > maxAge then
        entry = { assessment = Medical.assess(character), body = body,
            health = health, bucket = bucket, at = now }
        assessmentCache[character] = entry
    end
    local result = {}
    for key, value in pairs(entry.assessment) do result[key] = value end
    local state = downed[character]
    result.health = health
    result.alive = health > 0 and not utility.isDead(character)
    result.downed = state ~= nil or type(runtime) == "table" and runtime.downed == true
    result.critical = health > 0
        and health <= (utility.config("medicalCriticalHealth"))
    if infected and body then
        local apparent = numberMethod(body, { "getApparentInfectionLevel" }, 0)
        result.apparentInfectionLevel = apparent
        result.infectionLevel = knoxInfectionLevel(character, body, infected, apparent)
        result.terminalKnox = result.infectionLevel >= 99.5
    end
    return result
end

function Medical.assessPersonal(character, runtime, quiet)
    local stable = quiet and character ~= nil and not treatmentState[character]
        and not receivingCare[character] and not downed[character]
        and not (type(runtime) == "table" and runtime.downed == true)
        and (not Medical.treatmentHolder or Medical.treatmentHolder(character) == nil)
    return Medical.assessCached(character, runtime, 100, stable)
end

function Medical.isLivingPatient(character, assessment)
    if character == nil or U().isDead(character) then return false end
    assessment = assessment or Medical.assess(character)
    return type(assessment) == "table" and assessment.alive ~= false
        and (tonumber(assessment.health) or U().nativeHealth(character)) > 0
        and assessment.terminalKnox ~= true
end

function Medical.hasActionableNeed(character, assessment, allowRecovery)
    assessment = assessment or Medical.assess(character)
    if not Medical.isLivingPatient(character, assessment) then return false end
    -- Recovery belongs to the downed actor; a helper cannot stand another actor
    -- up by calling treat(). Dirty-bandage replacement normally remains downtime
    -- work, but a critical patient may prioritize replacing a genuinely worn one.
    return allowRecovery == true and assessment.downed == true
        or assessment.needsBandage == true or (tonumber(assessment.bleedingCount) or 0) > 0
        or assessment.needsSplint == true
        or assessment.critical == true and (assessment.needsBandageChange == true
            or (tonumber(assessment.dirtyBandages) or 0) > 0)
end

local inventoryContains

local function inventoryRemove(inventory, item)
    local utility = U()
    local result, ok = utility.call(inventory, "Remove", item)
    if ok then return result ~= false and not inventoryContains(inventory, item) end
    if type(inventory) == "table" and type(inventory.items) == "table" then
        for index, value in ipairs(inventory.items) do
            if value == item then table.remove(inventory.items, index) return true end
        end
    end
    return false
end

inventoryContains = function(inventory, item)
    if not inventory or not item then return false end
    local contains, ok = U().call(inventory, "contains", item)
    if ok then return contains == true end
    for _, value in ipairs(U().inventoryItems(inventory, 160)) do
        if value == item then return true end
    end
    return false
end

local function restoreInventoryItem(inventory, item)
    if not inventory or not item then return false end
    if inventoryContains(inventory, item) then return true end
    return U().addItem(inventory, item) ~= nil
end

-- Vanilla lets a dirty rag or bandage dress a wound: it stops the bleeding but
-- goes on already soiled (ISApplyBandage gives it no bandage life).
local function dirtyDressing(item)
    local itemType = string.lower(U().itemType(item))
    return booleanMethod(item, { "isDirty" }) or booleanMethod(item, { "isBloody" })
        or string.find(itemType, "dirty", 1, true) ~= nil
end

local function bandageRank(item, allowDirty, wound)
    local utility = U()
    local itemType = string.lower(utility.itemType(item))
    -- Eligibility BEFORE quality (LF-05): the item must actually be a dressing. An
    -- isAlcoholic() flag (whiskey, disinfectant) or a "steril" substring in an
    -- unrelated name is NOT proof of a dressing, so those only modify the ranking
    -- of an item already shown to be bandage-capable -- they never make one
    -- eligible on their own.
    local isBandageType = string.find(itemType, "bandage", 1, true) ~= nil
    local isRippedSheet = string.find(itemType, "rippedsheet", 1, true) ~= nil
        or string.find(itemType, "ripped_sheet", 1, true) ~= nil
    -- CanBandage is an item property in Build 42 (denim and leather strips
    -- carry it), not a tag.
    local nativeBandage, nativeKnown = utility.call(item, "isCanBandage")
    if nativeKnown and type(nativeBandage) == "boolean" and nativeBandage ~= true then return nil end
    local canBandage = nativeKnown and nativeBandage == true
        or utility.itemHasTag(item, "CanBandage") == true
    if not (isBandageType or isRippedSheet or canBandage) then return nil end
    local dirty = dirtyDressing(item)
    if dirty and allowDirty ~= true then return nil end
    -- A dirty dressing is the last resort, after every clean one.
    if dirty then return 6 end
    local minor = type(wound) == "table" and (wound.scratched or wound.cut)
        and not (wound.bitten or wound.deepWound or wound.burned or wound.infected
            or wound.lodged or wound.stitched or wound.seriousAfterProcedure)
    if minor then
        if string.find(itemType, "steril", 1, true)
            or booleanMethod(item, { "isAlcoholic" }) then return 5 end
        if isBandageType then return 1 end
        if isRippedSheet then return 2 end
        return 3
    end
    -- Quality among eligible dressings (lower rank = preferred): sterile, then
    -- alcohol-treated, then a plain bandage, then a tagged dressing, then a ripped
    -- sheet.
    if string.find(itemType, "steril", 1, true) then return 1 end
    if booleanMethod(item, { "isAlcoholic" }) then return 2 end
    if isBandageType then return 3 end
    if canBandage then return 4 end
    return 5
end

-- Bounded recursive bandage search (LF-06). The old scan looked only at the first
-- 100 items of the actor's root inventory, so a bandage carried in a bag or a
-- first-aid container -- or past the 100th root item -- was invisible, making a
-- companion tear clothing (or the player-care preflight report no_bandage) despite
-- carrying supplies. This descends into nested containers up to a depth/item
-- budget, detects container cycles, and returns the item together with its ACTUAL
-- source container so consumption and rollback operate where the bandage lives.
local function findBandage(character, allowDirty, wound, observeContainer)
    local utility = U()
    local rootInventory = utility.inventory(character)
    local maxDepth = utility.config("medicalBandageSearchDepth")
    local maxItems = utility.config("medicalBandageSearchLimit")
    local best, bestRank, bestContainer
    local scanned = 0
    local seen, complete = {}, rootInventory ~= nil
    local function scan(inventory, depth)
        if inventory == nil or seen[inventory] or bestRank == 1 then return end
        if depth > maxDepth then complete = false; return end
        seen[inventory] = true
        if observeContainer then observeContainer(inventory) end
        for _, item in ipairs(utility.inventoryItems(inventory, maxItems)) do
            if bestRank == 1 or scanned >= maxItems then return end
            scanned = scanned + 1
            local protected = SC.PersonalItems and SC.PersonalItems.isProtected(
                item, character, "medical_consume")
            if not protected then
                local rank = bandageRank(item, allowDirty, wound)
                if rank and (not bestRank or rank < bestRank) then
                    best, bestRank, bestContainer = item, rank, inventory
                end
            end
            -- Protecting a bag from consumption does not hide its ordinary
            -- dressings. Each contained item is checked against its own receipt.
            if bestRank ~= 1 then
                local nested, ok = utility.containedInventory(item)
                if ok then scan(nested, depth + 1) end
            end
        end
    end
    scan(rootInventory, 1)
    return best, bestContainer or rootInventory, complete and scanned < maxItems
end
Medical._bandageRankForTests = bandageRank
Medical.dressingRank = bandageRank
Medical._findBandageForTests = findBandage

local function findSplint(character)
    local utility = U()
    local seen, scanned = {}, 0
    local limit = utility.config("medicalBandageSearchLimit")
    local depthLimit = utility.config("medicalBandageSearchDepth")
    local function scan(inventory, depth)
        if inventory == nil or seen[inventory] or depth > depthLimit then return nil end
        seen[inventory] = true
        for _, item in ipairs(utility.inventoryItems(inventory, limit)) do
            scanned = scanned + 1
            if scanned > limit then return nil end
            if string.lower(utility.itemType(item)) == "base.splint"
                and not (SC.PersonalItems and SC.PersonalItems.isProtected(
                    item, character, "medical_consume")) then
                return item, inventory
            end
            local nested, ok = utility.call(item, "getInventory")
            if ok and (type(nested) == "userdata" or type(nested) == "table") then
                local found, source = scan(nested, depth + 1)
                if found then return found, source end
            end
        end
        return nil
    end
    return scan(utility.inventory(character), 1)
end

function Medical.hasSplint(character)
    if character == nil then return false end
    local now = U().nowMs()
    local cached = splintPresence[character]
    if cached ~= nil and now >= cached.at and now - cached.at < SPLINT_PRESENCE_MS then
        return cached.present
    end
    local present = findSplint(character) ~= nil
    splintPresence[character] = { at = now, present = present }
    return present
end

-- A local player's queued vanilla first-aid action owns their wound as soon
-- as it is queued, even before its animation begins. Yield instead of racing
-- that action to the same body part or consuming a second supply.
function Medical.playerSelfCareActive(patient)
    if patient==nil then return false end
    local held=receivingCare[patient]
    if held and U().nowMs()<=(tonumber(held.untilAt) or 0) then return true end
    if type(getSpecificPlayer)~="function" then return false end
    local doctor=getSpecificPlayer(0)
    local queues=type(ISTimedActionQueue)=="table" and ISTimedActionQueue.queues
    local queue=doctor and type(queues)=="table" and queues[doctor]
    local actions=queue and queue.queue
    if type(actions)~="table" then return false end
    local medical={ISApplyBandage=true,ISSplint=true,ISStitch=true,ISRemoveBullet=true,ISRemoveGlass=true,
        ISCleanBurn=true,ISDisinfect=true,ISCleanWound=true,SCApplyCompanionBandage=true}
    for index=1,math.min(#actions,32) do
        local action=actions[index]
        local kind=action and tostring(action.Type or "") or ""
        if action and action.character==doctor then
            local target=action.otherPlayer or action.companion
            if kind=="HealthPanelAction" then
                local handler=action.handler
                target=handler and handler.panel and handler.panel.character
            end
            if (medical[kind] or kind=="HealthPanelAction") and (target==patient or target==nil and doctor==patient) then return true end
        end
    end
    return false
end

local essentialClothingTerms = {
    "coat", "jacket", "parka", "trouser", "pants", "shoe", "boot",
    "underwear", "bullet", "firefighter", "hazmat",
    "belt", "holster", "helmet", "armor", "armour",
}

local expendableWornTerms = { "tshirt", "shirt_", "socks", "scarf" }

local function isRecruitedTeam(character)
    if SC.Commands and type(SC.Commands.peek) == "function" then
        local ok, state = pcall(SC.Commands.peek, character)
        if ok and type(state) == "table" then return state.recruited == true end
    end
    local data = U().modData(character)
    return type(data) == "table" and data.SC_Recruited == true
end

local function isWorn(character, item)
    local utility = U()
    local equipped, equippedOk = utility.call(character, "isEquippedClothing", item)
    if equippedOk and equipped then return true end
    local wornItems, wornOk = utility.call(character, "getWornItems")
    if wornOk and wornItems then
        local contains, containsOk = utility.call(wornItems, "contains", item)
        if containsOk and contains then return true end
    end
    return false
end

local function restoreWornItem(character, item, location)
    if not location then return false end
    -- setWornItem needs the ItemBodyLocation object; the item carries its own, so
    -- resolve it from the item rather than passing a location string (which finds
    -- no matching native overload and silently leaves the item in inventory).
    local bodyLocation = select(1, U().call(item, "getBodyLocation")) or location
    local result, called = U().call(character, "setWornItem", bodyLocation, item)
    if not called or result == false then return false end
    return isWorn(character, item)
end

-- Build 42 rules: cotton tears into ripped sheets by hand; denim and leather
-- need scissors or a sharp knife and give denim or leather strips. All three
-- dress a wound.
local fabricMaterials = {
    cotton = "Base.RippedSheets", denim = "Base.DenimStrips", leather = "Base.LeatherStrips",
}
local cuttingToolCache = setmetatable({}, { __mode = "k" })

-- Fabric of a clothing item, and whether the game reported one at all. An
-- object without the fabric API falls back to the conservative name rules.
local function clothingFabric(item)
    local fabric, ok = U().call(item, "getFabricType")
    if not ok then return nil, false end
    fabric = fabric ~= nil and string.lower(tostring(fabric)) or nil
    if fabric and fabricMaterials[fabric] then return fabric, true end
    return nil, true
end

local function carriesCuttingTool(character)
    local utility = U()
    local current = utility.nowMs()
    local cached = cuttingToolCache[character]
    if cached and current - cached.at >= 0 and current - cached.at < 5000 then
        return cached.value
    end
    local found = false
    for _, item in ipairs(utility.inventoryItems(utility.inventory(character), 100)) do
        if utility.itemHasTag(item, "Scissors") or utility.itemHasTag(item, "SharpKnife") then
            found = true
            break
        end
    end
    cuttingToolCache[character] = { value = found, at = current }
    return found
end

local function isExpendableClothing(character, item, context)
    local utility = U()
    if SC.PersonalItems and SC.PersonalItems.isProtected(item, character, "clothing_tear") then
        return false
    end
    local category, categoryOk = utility.call(item, "getCategory")
    local itemType = string.lower(utility.itemType(item))
    if (not categoryOk or tostring(category) ~= "Clothing")
        and not string.find(itemType, "shirt", 1, true)
        and not string.find(itemType, "socks", 1, true)
        and not string.find(itemType, "scarf", 1, true) then return false end
    for _, term in ipairs(essentialClothingTerms) do
        if string.find(itemType, term, 1, true) then return false end
    end
    local primary, primaryOk = utility.call(character, "getPrimaryHandItem")
    local secondary, secondaryOk = utility.call(character, "getSecondaryHandItem")
    if (primaryOk and primary == item) or (secondaryOk and secondary == item) then return false end
    local fabric, fabricKnown = clothingFabric(item)
    local material = "Base.RippedSheets"
    if fabricKnown then
        if not fabric then return false end
        if fabric ~= "cotton" then
            if not (type(context) == "table" and type(context.hasCuttingTool) == "function"
                and context.hasCuttingTool()) then
                if type(context) == "table" then context.neededTool = true end
                return false
            end
        end
        material = fabricMaterials[fabric]
    end
    local worn = isWorn(character, item)
    if worn then
        if not isRecruitedTeam(character) then return false end
        if not fabricKnown then
            -- Without a fabric type only the conservative worn whitelist applies.
            local whitelisted = false
            for _, term in ipairs(expendableWornTerms) do
                if string.find(itemType, term, 1, true) then whitelisted = true break end
            end
            if not whitelisted then return false end
        end
        local location, locationOk = utility.call(item, "getBodyLocation")
        if not locationOk or location == nil then return false end
        return true, true, location, material
    end
    return true, false, nil, material
end

local function emergencyClothing(character)
    local utility = U()
    if not utility.isCompanion(character) then return nil, nil, nil, "not_companion" end
    local inventory = utility.inventory(character)
    if not inventory then return nil, nil, nil, "inventory_unavailable" end
    local context = {
        hasCuttingTool = function() return carriesCuttingTool(character) end,
    }
    local items = utility.inventoryItems(inventory, 100)
    -- Spare clothes go first; worn clothes only when nothing else will do.
    for pass = 1, 2 do
        for _, item in ipairs(items) do
            if (pass == 1) ~= (isWorn(character, item) == true) then
                local expendable, worn, wornLocation, material =
                    isExpendableClothing(character, item, context)
                if expendable then
                    return item, inventory, {
                        character = character,
                        clothing = item,
                        worn = worn == true,
                        wornLocation = wornLocation,
                        material = material,
                    }, nil
                end
            end
        end
    end
    return nil, inventory, nil,
        context.neededTool and "no_cutting_tool" or "no_expendable_clothing"
end

-- Test seam: which clothing a companion would tear for a dressing, and why not.
Medical._emergencyClothingForTests = emergencyClothing

-- Vanilla RipClothing (RecipeCodeOnCreate.ripClothing) gives one rag per body
-- part the garment covers, less its holes and patches: at least two when it
-- can, plus half the Tailoring level. The emergency rip kept one rag and lost
-- the rest, so a fellow with four bleeding wounds tore four garments, about
-- six seconds a wound, and bled out between them.
function Medical.emergencyRagCount(character, item)
    local utility = U()
    local covered = tonumber((utility.call(item, "getNbrOfCoveredParts"))) or 1
    local holes = tonumber((utility.call(item, "getHolesNumber"))) or 0
    local patches = tonumber((utility.call(item, "getPatchesNumber"))) or 0
    local most = math.max(math.floor(covered - holes - patches), 1)
    local least = most == 1 and 1 or 2
    local count = least
    if most > least then
        count = type(ZombRand) == "function" and ZombRand(least, most + 1)
            or math.random(least, most)
    end
    count = count + math.floor((tonumber(utility.perkLevel(character, "Tailoring", 0)) or 0) / 2)
    return math.max(1, math.min(count, most))
end

local function commitEmergencyBandage(inventory, candidate)
    if type(candidate) ~= "table" or not candidate.clothing then
        return nil, nil, "invalid_emergency_clothing"
    end
    local utility = U()
    local item = candidate.clothing
    if not inventoryContains(inventory, item) then return nil, nil, "clothing_missing" end
    if candidate.worn then
        local result, removed = utility.call(candidate.character, "removeWornItem", item, false)
        if not removed or result == false or isWorn(candidate.character, item) then
            return nil, nil, "clothing_unequip_failed"
        end
    end
    if not inventoryRemove(inventory, item) then
        local restored = not candidate.worn
            or restoreWornItem(candidate.character, item, candidate.wornLocation)
        return nil, nil, restored and "clothing_remove_failed"
            or "clothing_remove_rollback_failed"
    end
    local rag = utility.addItem(inventory, candidate.material or "Base.RippedSheets")
    if not rag then
        local restored = restoreInventoryItem(inventory, item)
        if candidate.worn then
            restored = restoreWornItem(candidate.character, item,
                candidate.wornLocation) and restored
        end
        return nil, nil, restored and "rag_creation_failed"
            or "rag_creation_rollback_failed"
    end
    -- The other rags of the vanilla yield go in the bag for the next wound,
    -- each dirty with a chance equal to the garment's dirt plus blood.
    local extras = {}
    if utility.config("medicalEmergencyRipVanillaYield") ~= false then
        local material = candidate.material or "Base.RippedSheets"
        local grime = (tonumber((utility.call(item, "getDirtiness"))) or 0)
            + (tonumber((utility.call(item, "getBloodLevel"))) or 0)
        for _ = 2, Medical.emergencyRagCount(candidate.character, item) do
            local roll = type(ZombRand) == "function" and ZombRand(99) + 1 or math.random(1, 99)
            local extra = utility.addItem(inventory, roll <= grime and (material .. "Dirty") or material)
            if extra then extras[#extras + 1] = extra end
        end
    end
    return rag, {
        character = candidate.character,
        clothing = item,
        rag = rag,
        extras = extras,
        wornLocation = candidate.wornLocation,
    }, nil
end

local function rollbackEmergencyBandage(inventory, transaction)
    if type(transaction) ~= "table" then return true end
    local ok = true
    if transaction.rag and inventoryContains(inventory, transaction.rag) then
        ok = inventoryRemove(inventory, transaction.rag) and ok
    end
    for _, extra in ipairs(transaction.extras or {}) do
        if inventoryContains(inventory, extra) then
            ok = inventoryRemove(inventory, extra) and ok
        end
    end
    if transaction.clothing then
        ok = restoreInventoryItem(inventory, transaction.clothing) and ok
        if transaction.wornLocation then
            ok = restoreWornItem(
                transaction.character,
                transaction.clothing,
                transaction.wornLocation
            ) and ok
        end
    end
    return ok
end
Medical._commitEmergencyBandageForTests = commitEmergencyBandage
Medical._rollbackEmergencyBandageForTests = rollbackEmergencyBandage

-- Bleeding first; with care included, then a wound that stopped bleeding
-- undressed, then a soiled dressing.
-- An undressed wound costs health in proportion to its bleeding time
-- (BodyPart.update: 0.2857 * damageScaler * bleedingTime / 10 a tick), and the
-- engine scales that time by the body part when the wound opens
-- (BodyPartType bleedingTimeModifier). A neck bleeds about seven times as fast
-- as a hand. When the timer cannot be read, the part's modifier stands in.
Medical.BLEED_PART_WEIGHT = {
    hand_l = 0.2, hand_r = 0.2, forearm_l = 0.3, forearm_r = 0.3,
    upperarm_l = 0.4, upperarm_r = 0.4, torso_upper = 0.5, torso_lower = 0.9,
    head = 1.0, neck = 1.5, groin = 0.5, upperleg_l = 0.4, upperleg_r = 0.4,
    lowerleg_l = 0.3, lowerleg_r = 0.3, foot_l = 0.2, foot_r = 0.2,
}

function Medical.bleedRate(wound)
    if type(wound) ~= "table" then return 0 end
    local time = wound.part and verifiedTimer(wound.part, "getBleedingTime") or nil
    if time and time > 0 then return time end
    return 10 * (Medical.BLEED_PART_WEIGHT[string.lower(tostring(wound.name or ""))] or 0.4)
end

-- The undressed bleeding wound that accept() allows and that bleeds fastest.
-- Wounds are listed by severity, where a bite counts 35 and a cut 8, so a
-- fellow with a bitten hand and a cut neck spent its last seconds dressing the
-- hand while the neck bled seven times as fast.
function Medical.worstBleed(wounds, accept)
    local worst, worstRate
    local byRate = U().config("medicalWorstBleedFirst") ~= false
    for _, wound in ipairs(wounds or {}) do
        if wound.bleeding and not wound.bandaged and (not accept or accept(wound)) then
            if not byRate then return wound end
            local rate = Medical.bleedRate(wound)
            if worst == nil or rate > worstRate then worst, worstRate = wound, rate end
        end
    end
    return worst
end

local function chooseWound(assessment, includeCare, patient)
    local maintenance = SC.MedicalMaintenance
    local function available(wound)
        return not patient or not maintenance or not maintenance.nativeFirstAidHold
            or not maintenance.nativeFirstAidHold(patient, wound.index, "bandage")
    end
    local bleeding = Medical.worstBleed(assessment.wounds, available)
    if bleeding then return bleeding end
    if includeCare then
        for _, wound in ipairs(assessment.wounds) do
            if wound.openWound and available(wound) then return wound end
        end
        for _, wound in ipairs(assessment.wounds) do
            if wound.dirtyBandage and wound.active and available(wound) then return wound end
        end
    end
    return nil
end
Medical._chooseWoundForTests = chooseWound

local function bandageSnapshot(wound)
    local bandageType = (U().call(wound.part, "getBandageType"))
    local maintenance = SC.MedicalMaintenance
    local bandaged = wound.bandaged == true
    return {
        bandaged = bandaged,
        dirty = wound.dirtyBandage == true,
        life = numberMethod(wound.part, { "getBandageLife" }, 0),
        alcoholic = bandaged and maintenance and type(maintenance.isAlcoholicDressing) == "function"
            and maintenance.isAlcoholicDressing(bandageType) or false,
        bandageType = bandageType,
    }
end

local function restoreBandage(body, wound, previous)
    if not body or not wound or not previous then return false end
    local _, restored = U().call(
        body,
        "SetBandaged",
        wound.index,
        previous.bandaged,
        previous.life or 0,
        previous.alcoholic == true,
        previous.bandageType
    )
    return restored
end

-- How long a dressing lasts before it reads as dirty. Vanilla ISApplyBandage
-- is the dressing's own power PLUS a term for the First Aid of whoever applied
-- it: ZombRandFloat((doctor + 1) * 0.5, (doctor + 1) * 1.0). Only the item's
-- power was used here, so a companion's bandages went dirty two to four times
-- faster than the player's doing exactly the same thing with the same item,
-- and a trained medic got nothing at all for the training -- which is why they
-- spent their days re-dressing the same wounds. The midpoint of vanilla's
-- range is used rather than its roll: a deterministic result is worth more
-- here than reproducing the jitter.
local function bandageLifeFor(helper, bandage)
    local power = numberMethod(bandage, { "getBandagePower" }, 0)
    local doctor = 0
    local perks = type(_G) == "table" and rawget(_G, "Perks") or nil
    if perks ~= nil and helper ~= nil then
        local ok, value = pcall(function() return perks.Doctor end)
        if ok and value ~= nil then
            local level, called = U().call(helper, "getPerkLevel", value)
            if called then doctor = math.max(0, tonumber(level) or 0) end
        end
    end
    return math.max(1, (doctor + 1) * 0.75 + power)
end
Medical._bandageLifeForTests = bandageLifeFor

-- Vanilla's ISApplyBandage works on the BodyPart, and that setter stops the
-- bleed. This path goes through BodyDamage:SetBandaged, which only flips the
-- dressing flags, so the wound went on bleeding under a fresh bandage. Nothing
-- then ever finished: the part could not close while it bled, so it soiled its
-- dressing and was re-dressed, over and over, and Logistics read the same
-- untreated injury and scavenged medicine at urgent priority without end -- a
-- companion in the 25 September playtest re-bandaged all session and kept
-- refilling to five dressings. Produce vanilla's outcome explicitly.
local function stopBleeding(wound)
    local utility = U()
    local part = type(wound) == "table" and wound.part or nil
    if part == nil then return false end
    utility.call(part, "setBleeding", false)
    utility.call(part, "setBleedingTime", 0)
    return booleanMethod(part, { "bleeding" }) ~= true
        and numberMethod(part, { "getBleedingTime" }, 0) <= 0
end
Medical._stopBleedingForTests = stopBleeding

local function commitBandage(patient, assessment, wound, bandage, inventory,
        emergencyTransaction, helper)
    local utility = U()
    if not assessment.bodyDamage or not wound or not bandage then return false, "invalid_treatment" end
    if not inventoryContains(inventory, bandage) then
        local rolledBack = rollbackEmergencyBandage(inventory, emergencyTransaction)
        return false, rolledBack and "bandage_missing" or "treatment_rollback_failed"
    end
    -- Contact again, at the moment it matters. A patient who moved off, changed
    -- floor or put a door between them must not have a dressing applied to them
    -- from wherever the helper is now standing.
    if helper ~= nil and not Medical.inContact(helper, patient) then
        local rolledBack = rollbackEmergencyBandage(inventory, emergencyTransaction)
        return false, rolledBack and "patient_out_of_contact" or "treatment_rollback_failed"
    end
    local bandageLife = bandageLifeFor(helper or patient, bandage)
    -- As in vanilla, a dirty dressing goes on already soiled.
    if dirtyDressing(bandage) then bandageLife = 0 end
    local alcoholic = booleanMethod(bandage, { "isAlcoholic" })
    local fullType = utility.itemType(bandage)
    local previous = bandageSnapshot(wound)
    local _, applied = utility.call(
        assessment.bodyDamage,
        "SetBandaged",
        wound.index,
        true,
        bandageLife,
        alcoholic,
        fullType
    )
    if not applied then
        local rolledBack = rollbackEmergencyBandage(inventory, emergencyTransaction)
        return false, rolledBack and "native_bandage_failed" or "treatment_rollback_failed"
    end
    Medical.invalidate(patient)
    -- Read back the wound before consuming the dressing (R2-07). The call-success
    -- flag above only proves the native setter returned normally; a no-op setter
    -- would report success without actually bandaging the part, and consuming the
    -- item then would silently waste it. Verify the postcondition here -- in the
    -- shared commit -- so both the companion and player-care callers get one
    -- verified result, and roll back (never consume) when it is unmet.
    if booleanMethod(wound.part, { "bandaged" }) ~= true then
        local nativeRestored = restoreBandage(assessment.bodyDamage, wound, previous)
        local rolledBack = rollbackEmergencyBandage(inventory, emergencyTransaction) and nativeRestored
        return false, rolledBack and "native_bandage_unverified" or "treatment_rollback_failed"
    end
    -- A dressing is transferred onto the body, not "used" in the inventory.
    -- Base.Bandage and ripped sheets have ReplaceOnUse=...Dirty: Use() would
    -- put a dirty copy straight back in the pack while the clean one is still
    -- on the wound. Vanilla ISApplyBandage removes the exact item instead.
    if not inventoryRemove(inventory, bandage) then
        local nativeRestored = restoreBandage(assessment.bodyDamage, wound, previous)
        local itemRestored = restoreInventoryItem(inventory, bandage)
        local rolledBack = rollbackEmergencyBandage(inventory, emergencyTransaction)
            and nativeRestored and itemRestored
        return false, rolledBack and "bandage_consume_failed" or "treatment_rollback_failed"
    end
    utility.touchInventoryIndex(inventory)
    -- Last, after everything that can still fail. Stopping the bleed earlier
    -- meant a dressing whose consumption failed rolled back the bandage and the
    -- clothing but left the wound cured: the treatment reported failure while
    -- the patient kept the benefit and the item. The snapshot restores the
    -- dressing, not the injury, so the injury must not be touched until the
    -- transaction can no longer be undone.
    --
    -- A dressing that is on the wound has stopped the bleeding, dirty or not.
    -- If the body part will not take the setter the dressing is still real, so
    -- the treatment stands and says so in the log rather than silently
    -- returning to the loop this was written to end.
    local wasBleeding = wound.bleeding == true
    if not stopBleeding(wound) and wasBleeding then
        utility.diagnostic("medical", helper or patient,
            "action=bandage part=" .. tostring(wound.name)
            .. " bleeding=unstopped type=" .. tostring(fullType))
    end
    if previous.bandaged and previous.dirty then
        local usedType = {
            ["base.bandage"] = "Base.BandageDirty",
            ["base.alcoholbandage"] = "Base.BandageDirty",
            ["base.bandagedirty"] = "Base.BandageDirty",
            ["base.rippedsheets"] = "Base.RippedSheetsDirty",
            ["base.alcoholrippedsheets"] = "Base.RippedSheetsDirty",
            ["base.rippedsheetsdirty"] = "Base.RippedSheetsDirty",
            ["base.denimstrips"] = "Base.DenimStripsDirty",
            ["base.denimstripsdirty"] = "Base.DenimStripsDirty",
            ["base.leatherstrips"] = "Base.LeatherStripsDirty",
            ["base.leatherstripsdirty"] = "Base.LeatherStripsDirty",
        }
        local oldType = string.lower(tostring(previous.bandageType or ""))
        if usedType[oldType] then
            local carrier = utility.inventory(helper or patient)
            local returned = carrier and utility.addItem(carrier, usedType[oldType])
            if not returned then
                utility.diagnostic("medical", helper or patient,
                    "action=return_dirty_bandage result=inventory_full")
            end
        end
    end
    if helper ~= nil then treatReadiness[helper] = nil end
    return true, "bandaged"
end

local function supportsVisualLifecycle()
    return type(SC.NativeActions) == "table"
        and type(SC.NativeActions.visualStatus) == "function"
        and type(SC.NativeActions.clearVisual) == "function"
end

local function supervisor()
    return type(SC.ActionSupervisor) == "table" and SC.ActionSupervisor or nil
end

local function supervisedTransition(state, phase, detail)
    local service = supervisor()
    if not service or not state or not state.supervisorToken then return true, phase end
    return service.transition(state.supervisorToken, phase, detail)
end

local function supervisedCommit(state, operation, detail)
    local service = supervisor()
    if service and state and state.supervisorToken
        and type(service.commit) == "function" then
        return service.commit(state.supervisorToken, operation, detail)
    end
    if type(operation) ~= "function" then return true, "committed", operation end
    local ok, accepted, reason, receipt = pcall(operation, state and state.supervisorToken)
    if not ok then return false, "commit_callback_failed", { error = tostring(accepted) } end
    return accepted == true, reason, receipt
end

local function supervisedProgress(state, signature, detail)
    local service = supervisor()
    if not service or not state or not state.supervisorToken then return true end
    return service.progress(state.supervisorToken, signature, detail)
end

local function supervisedVisualExpected(state, detail)
    local service = supervisor()
    if not service or not state or not state.supervisorToken then return true end
    return service.expectVisual(state.supervisorToken, detail)
end

local function supervisedVisualVerified(state, detail)
    local service = supervisor()
    if not service or not state or not state.supervisorToken then return true end
    return service.markVisualVerified(state.supervisorToken, detail)
end

local function treatmentWound(assessment, state)
    if state.maintenanceKind then
        for _, wound in ipairs(assessment.wounds or {}) do
            if wound.index == state.woundIndex then return wound end
        end
        local pending = SC.MedicalMaintenance and SC.MedicalMaintenance.pending(state.patient)
        return pending and pending.wound or nil
    end
    for _, wound in ipairs(assessment.wounds or {}) do
        if wound.index == state.woundIndex then
            if state.splintOnly then
                if wound.needsSplint then return wound end
            elseif state.dirtyOnly then
                if wound.dirtyBandage and wound.active or wound.openWound then return wound end
            elseif (wound.bleeding and not wound.bandaged) or wound.dirtyBandage and wound.active
                or wound.openWound then
                return wound
            end
        end
    end
    if state.splintOnly then
        for _, wound in ipairs(assessment.wounds or {}) do
            if wound.needsSplint then return wound end
        end
        return nil
    end
    if state.dirtyOnly then
        for _, wound in ipairs(assessment.wounds or {}) do
            if wound.dirtyBandage and wound.active then return wound end
        end
        for _, wound in ipairs(assessment.wounds or {}) do
            if wound.openWound then return wound end
        end
        return nil
    end
    return chooseWound(assessment, true)
end

local FirstAid = {}

function FirstAid.release(helper, state, reason)
    if not state.firstAidToken then return true end
    local native = SC.NativeMedicalActions
    local status, why, receipt = native.firstAidStatus(helper, state.firstAidToken)
    if status == "active" then
        local stopped, stopReason, finalReceipt = native.cancelFirstAid(helper, state.firstAidToken, reason)
        if not stopped then return false, stopReason end
        receipt = finalReceipt or receipt
        why = why or stopReason
    end
    local maintenance = SC.MedicalMaintenance
    local uncertain = receipt and receipt.uncertain and (why or "native_first_aid_unverified")
    if state.firstAidRedress then
        local settled, reason = maintenance.releaseNativeRedress(state.patient, state, uncertain or nil)
        if not settled then return false, reason end
        state.firstAidRedress = nil
    elseif uncertain and (not state.nativeProcedure or state.firstAidKind == "remove_bandage")
        and maintenance and maintenance.quarantineNativeFirstAid then
        maintenance.quarantineNativeFirstAid(state.patient, state.woundIndex,
            state.firstAidKind == "remove_bandage" and "bandage" or state.firstAidKind, uncertain)
    end
    state.firstAidToken = nil
    return true
end

-- Downtime proposes replacement, but the treatment state owns it through
-- removal, redressing and any native token handoff.
function FirstAid.activityStarted(helper, state)
    if state.dirtyOnly and state.patient == helper then
        CoreLifecycle.activityEvents.beginActivity(helper, "replace_bandage", state)
    end
end

function FirstAid.activityEnded(helper, state, outcome, reason)
    if not (state and state.dirtyOnly and state.patient == helper) then return end
    if outcome == nil then
        local failed = state.activityFailurePending or reason == "protected_pose_moved"
            or type(reason) == "string" and string.find(reason, "phase_timeout:", 1, true) == 1
        outcome = failed and "failed" or "cancelled"
    end
    CoreLifecycle.activityEvents.endActivity(helper, state, outcome)
end

local function releaseTreatmentResources(helper, state, reason, activityOutcome)
    state = state or treatmentState[helper]
    if not state then return true, reason or "no_treatment" end
    local stopped, stopReason = FirstAid.release(helper, state, reason or "medical_cancelled")
    if not stopped then
        if CoreLifecycle.activityEvents and activityOutcome == "failed" then state.activityFailurePending = true end
        return false, stopReason or "medical_cancellation_pending"
    end
    local rolledBack = rollbackEmergencyBandage(state.inventory,
        state.emergencyTransaction)
    if SC.NativeActions and type(SC.NativeActions.cancelVisual) == "function" then
        local visual = state.phase == "ripping" and "rip_clothing_for_bandage"
            or state.phase == "bandaging" and (state.visualAction or "kneel_treat") or nil
        if visual then
            SC.Call.checked("medical", "release-treatment-visual",
                SC.NativeActions.cancelVisual, helper, reason or "medical_cancelled")
        end
    end
    if state.phase == "approaching" and SC.Navigation
        and type(SC.Navigation.cancel) == "function" then
        SC.Call.checkedUnless("medical", "release-treatment-path", false,
            SC.Navigation.cancel, helper, reason or "medical_cancelled")
    end
    if rolledBack then
        if SC.MedicalMaintenance then SC.MedicalMaintenance.handoff(state) end
        if state.medicineKind and SC.MedicalMedicines then SC.MedicalMedicines.handoff(state) end
        state.emergencyTransaction = nil
        Medical.releasePatient(helper)
        treatmentState[helper] = nil
        if CoreLifecycle.activityEvents then FirstAid.activityEnded(helper, state, activityOutcome, reason) end
    end
    return rolledBack, rolledBack and (reason or "cancelled")
        or "treatment_rollback_failed"
end

local function clearTreatment(helper, state, reason, detail)
    if state and state.patient and state.patient ~= helper
        and state.phase == "approaching"
        and reason ~= "danger_preempted" and reason ~= "travel_rescue_deferred"
        and reason ~= "patient_taken_over" and reason ~= "player_self_care_started" then
        local retries = rescueRouteRetry[helper]
        if not retries then
            retries = setmetatable({}, { __mode = "k" })
            rescueRouteRetry[helper] = retries
        end
        retries[state.patient] = U().nowMs() + 5000
    end
    local rolledBack, finalReason = releaseTreatmentResources(helper, state, reason, "failed")
    if not rolledBack and state and state.firstAidToken then
        -- A transient custody read must not abandon the stock queue owner.
        local owner = supervisor()
        if owner and state.supervisorToken and owner.isCurrent(state.supervisorToken) then
            owner.cancel(helper, reason or "medical_cancelled", nil, true)
        end
        return true, finalReason or "medical_cancellation_pending"
    end
    if not rolledBack then
        finalReason = "treatment_rollback_failed"
        if state then state.emergencyTransaction = nil end
        Medical.releasePatient(helper)
        treatmentState[helper] = nil
        if CoreLifecycle.activityEvents then FirstAid.activityEnded(helper, state, "failed") end
    end
    local service = supervisor()
    local token = state and state.supervisorToken
    if service and token and service.isCurrent(token) then
        service.fail(token, finalReason or reason or "treatment_failed", detail)
    end
    return false, finalReason or reason or "treatment_failed"
end

local function startRipAnimation(helper, state)
    local expected, expectedReason = supervisedVisualExpected(state, {
        action = "rip_clothing_for_bandage",
        itemType = state.emergencyCandidate
            and U().itemType(state.emergencyCandidate.clothing) or nil,
    })
    if expected ~= true then return clearTreatment(helper, state,
        expectedReason or "visual_registration_failed") end
    local accepted, reason = U().move(helper, "walk", {
        action = "rip_clothing_for_bandage",
        item = state.emergencyCandidate and state.emergencyCandidate.clothing,
        emergency = state.emergency == true,
        durationTicks = 120,
        supervisorToken = state.supervisorToken,
    })
    if not accepted then return clearTreatment(helper, state,
        reason or "rip_action_rejected") end
    state.phase = "ripping"
    state.startedAt = U().nowMs()
    treatmentState[helper] = state
    local transitioned, transitionReason = supervisedTransition(state, "animating", {
        action = "rip_clothing_for_bandage",
    })
    if transitioned ~= true then return clearTreatment(helper, state,
        transitionReason or "animation_phase_rejected") end
    if CoreLifecycle.activityEvents then FirstAid.activityStarted(helper, state) end
    return true, "ripping_emergency_bandage"
end

-- Who says what around a treatment. The medic speaks as the work starts; the
-- patient answers once it is verified. Removing healed stitches or a splint is
-- not a fresh wound, so it has its own lines.
local PROCEDURE_TOPICS={remove_bullet="medical.remove_bullet",remove_glass="medical.remove_glass",
    clean_burn="medical.clean_burn",disinfect_wound="medical.disinfect",stitch_wound="medical.stitch",
    remove_stitches="medical.remove_stitches",remove_splint="medical.remove_splint"}
local MEDICINE_TOPICS={take_painkillers="medical.painkillers",take_antibiotics="medical.antibiotics"}
local MEDICINE_REPLIES={
    painkillers_taken={patient="medical.painkillers.taken",self="medical.painkillers.self"},
    antibiotics_taken={patient="medical.antibiotics.taken",self="medical.antibiotics.self"},
}
local AFTER_TOPICS={bullet_removed="medical.after.extraction",glass_removed="medical.after.extraction",
    burn_cleaned="medical.after.sting",wound_disinfected="medical.after.sting",
    wound_stitched="medical.after.stitch",stitches_removed="medical.after.healed",
    splint_removed="medical.after.healed"}

local function treatmentSpeech(helper, state, assessment, wound)
    if helper == state.patient or not SC.Dialogue
        or type(SC.Dialogue.say) ~= "function" then return end
    local now = U().nowMs()
    if now - (treatmentSpeechAt[helper] or -math.huge) < 8000 then return end
    local topic
    if state.returnOnly or state.recovery then return end
    if MEDICINE_TOPICS[state.medicineKind] then topic=MEDICINE_TOPICS[state.medicineKind]
    elseif not wound then return
    elseif PROCEDURE_TOPICS[state.maintenanceKind] then topic=PROCEDURE_TOPICS[state.maintenanceKind]
    elseif state.splintOnly then
        topic = "medical.splint"
    elseif state.dirtyOnly or wound.dirtyBandage then
        topic = "medical.bandage.replace"
    elseif assessment.critical or (tonumber(wound.severity) or 0) >= 35 then
        topic = "medical.bandage.serious"
    else
        topic = "medical.bandage.minor"
    end
    local ok, spoken = pcall(SC.Dialogue.say, helper, topic, nil, nil,
        { recentLimit = 6 })
    if ok and spoken == true then treatmentSpeechAt[helper] = now end
end
local function verifiedThanks(helper,state,reason)
    local patient=state.patient
    if helper==patient or not Medical.isLivingPatient(patient) or not SC.Dialogue
        or type(SC.Dialogue.say)~="function" then return end
    local now=U().nowMs()
    if now-(treatmentSpeechAt[patient] or -math.huge)<8000 then return end
    local topic=AFTER_TOPICS[reason] or "medical.thanks"
    local okay,spoken=pcall(SC.Dialogue.say,patient,topic,nil,nil,{recentLimit=6})
    if okay and spoken==true then treatmentSpeechAt[patient]=now end
end

function FirstAid.permitted(helper, state)
    if treatmentState[helper] ~= state then return false, "stale_treatment" end
    local owner = supervisor()
    if owner and state.supervisorToken and not owner.isCurrent(state.supervisorToken) then
        return false, "stale_token"
    end
    local patient = state.patient
    if Medical.treatmentHolder(patient) ~= helper then return false, "patient_taken_over" end
    if Medical.playerSelfCareActive(patient) then return false, "player_self_care_started" end
    if not Medical.sameCareGroup(helper, patient) then return false, "different_expedition_group" end
    return Medical.inContact(helper, patient)
end

function FirstAid.safe(helper, state)
    local runtime = state.runtime
    if state.maintenanceKind then
        return Medical.electiveSafe(helper, state.patient, runtime, state.campVisit)
    end
    local snapshot = runtime.senses and runtime.senses.current or runtime.snapshot
    if helper == state.patient then return Medical.canTreatNow(helper, snapshot) end
    return Medical.canRescueNow(helper, snapshot)
end

function FirstAid.supplyAvailable(helper, state)
    local item = state.bandage
    if not item then return false, "bandage_missing" end
    if SC.PersonalItems and SC.PersonalItems.isProtected
        and SC.PersonalItems.isProtected(item, helper, "medical_consume") then
        return false, "medical_supply_protected"
    end
    return true
end

function FirstAid.canStripDressing(helper, state)
    local available, reason = FirstAid.supplyAvailable(helper, state)
    if not available then return false, reason end
    if not SC.NativeMedicalActions.firstAidSupplyOwned(helper, state.bandage) then
        return false, "bandage_missing"
    end
    return true
end

function FirstAid.mayCommit(helper, state, redress)
    local eligible, reason = FirstAid.permitted(helper, state)
    if not eligible then return false, reason end
    if not Medical.isLivingPatient(state.patient) then return false, "patient_no_longer_alive" end
    local valid, why = Medical.careContextValid(helper, state.patient, state,
        redress and "recovery" or "commit")
    if not valid then return false, why end
    if not FirstAid.safe(helper, state) then return false, "danger_preempted" end
    return true
end

function FirstAid.commit(helper, state, wound, kind, redress, effect)
    local eligible, reason = FirstAid.mayCommit(helper, state, redress)
    if not eligible then return false, reason end
    if kind == "remove_bandage" and state.nativeProcedure and state.procedurePlan then
        local ready, why = SC.MedicalProcedures.validatePlan(helper, state.procedurePlan)
        if not ready then return false, why end
    end
    if kind == "bandage" or kind == "splint" or kind == "remove_bandage" then
        local usable, supplyReason = FirstAid.supplyAvailable(helper, state)
        if not usable then return false, supplyReason end
    end
    if kind == "bandage" and (state.firstAidRemoved or redress) then
        local current = inspectPart(wound.part, wound.index)
        if current.bandaged or not current.active then return false, "wound_no_longer_treatable" end
    elseif state.careKey then
        local need = Medical.selectCareNeed(state.patient, Medical.assess(state.patient),
            state.medicineContext)
        if not need or need.key ~= state.careKey then return false, "medical_need_changed" end
    end
    if kind == "remove_bandage" or redress and not state.redressToken then
        return effect()
    end
    return FirstAid.supervisedEffect(state, wound, kind, effect)
end

function FirstAid.supervisedEffect(state, wound, kind, effect)
    local detail = { action = kind, woundIndex = wound.index, native = true }
    local verified, verifyReason = supervisedVisualVerified(state, detail)
    if not verified then return false, verifyReason end
    local committing, commitReason = supervisedTransition(state, "committing", detail)
    if not committing then return false, commitReason end
    return supervisedCommit(state, effect, detail)
end

function FirstAid.queue(helper, state, wound, kind, redress)
    local native = SC.NativeMedicalActions
    if not native or not native.startFirstAid then return false, "native_first_aid_unavailable" end
    local eligible, reason = FirstAid.permitted(helper, state)
    if not eligible then return false, reason end
    if not FirstAid.safe(helper, state) then return false, "danger_preempted" end
    local maintenance = SC.MedicalMaintenance
    if maintenance and maintenance.nativeFirstAidHold then
        local why = maintenance.nativeFirstAidHold(state.patient, wound.index,
            kind == "remove_bandage" and "bandage" or kind)
        if why then return false, why end
    end
    local item = (kind == "bandage" or kind == "splint") and state.bandage or nil
    local accepted, startReason, token = native.startFirstAid(helper, state.patient, wound.part, kind, item, {
        token = state.supervisorToken,
        valid = function()
            local permitted, why = FirstAid.permitted(helper, state)
            if not permitted then return false, why end
            if kind == "remove_bandage" then return FirstAid.canStripDressing(helper, state) end
            return true
        end,
        commit = function(effect) return FirstAid.commit(helper, state, wound, kind, redress, effect) end,
    })
    state.firstAidToken = token
    state.firstAidKind = kind
    if not accepted then return false, startReason or "native_first_aid_rejected" end
    return true, startReason or "native_first_aid_started"
end

function FirstAid.queueProcedure(helper, state, wound)
    local kind = state.maintenanceKind
    local maintenance = SC.MedicalMaintenance
    local procedures = SC.MedicalProcedures
    local allowed, why = FirstAid.mayCommit(helper, state, false)
    if not allowed then return false, why end
    if state.procedurePlan then
        local ready, supplyReason = procedures.validatePlan(helper, state.procedurePlan)
        if not ready then return false, supplyReason end
    end
    local function valid()
        local eligible, reason = FirstAid.permitted(helper, state)
        if not eligible then return false, reason end
        if state.bandage then return FirstAid.canStripDressing(helper, state) end
        return true
    end
    local accepted, reason, token = SC.NativeProcedures.start(helper, state.patient, wound.part,
        kind, state.procedurePlan, {
            token = state.supervisorToken,
            valid = valid,
            commit = function(effect)
                local safe, why = FirstAid.mayCommit(helper, state, false)
                if not safe then return false, why end
                local need = Medical.selectCareNeed(state.patient, Medical.assess(state.patient),
                    state.medicineContext)
                -- Removing the cover can expose blood on this same wound.
                -- Preserve the reserved procedure unless a different need wins.
                if not need or need.key ~= state.careKey
                    and not (state.firstAidRemoved and need.woundIndex == wound.index
                        and need.kind == "bandage") then
                    return false, "medical_need_changed"
                end
                return FirstAid.supervisedEffect(state, wound, kind, function()
                    if state.poultice then
                        local applied, result, receipt = effect()
                        return applied, result, { action = kind, native = true, woundIndex = wound.index,
                            invoked = receipt and receipt.invoked or false }
                    end
                    local pending, issue = maintenance.beginNativeProcedure(helper, state, wound)
                    if not pending then return false, issue end
                    local applied, result, receipt = effect()
                    local verified, settlement = maintenance.settleNativeProcedure(state, pending,
                        applied, result, receipt)
                    return verified, settlement, {
                        action = kind, native = true, woundIndex = wound.index,
                        invoked = receipt and receipt.invoked or false,
                    }
                end)
            end,
        })
    state.firstAidToken, state.firstAidKind = token, kind
    return accepted, reason
end

function FirstAid.start(helper, state, assessment, wound, clinical)
    local kind = clinical and (wound.bandaged and not state.poultice and "remove_bandage" or state.maintenanceKind)
        or state.maintenanceKind == "remove_splint" and "remove_splint"
        or state.splintOnly and "splint" or wound.bandaged and "remove_bandage" or "bandage"
    local detail = { action = kind, woundIndex = wound.index, native = true }
    local expected, expectedReason = supervisedVisualExpected(state, detail)
    if not expected then return clearTreatment(helper, state, expectedReason or "visual_registration_failed") end
    local transitioned, transitionReason = supervisedTransition(state, "animating", detail)
    if not transitioned then return clearTreatment(helper, state, transitionReason or "animation_phase_rejected") end
    state.phase = "native_first_aid"
    state.startedAt = U().nowMs()
    state.woundIndex = wound.index
    state.firstAidWound = wound
    state.nativeProcedure = clinical == true
    local accepted, reason
    if clinical and kind ~= "remove_bandage" then
        accepted, reason = FirstAid.queueProcedure(helper, state, wound)
    else
        accepted, reason = FirstAid.queue(helper, state, wound, kind)
    end
    if not accepted then return clearTreatment(helper, state, reason) end
    if CoreLifecycle.activityEvents then FirstAid.activityStarted(helper, state) end
    treatmentSpeech(helper, state, assessment, wound)
    return true, reason
end

local function startBandageAnimation(helper, state)
    if Medical.playerSelfCareActive(state.patient) then
        return clearTreatment(helper, state, "player_self_care_started")
    end
    local assessment = Medical.assess(state.patient)
    local wound = treatmentWound(assessment, state)
    if not wound and not state.medicineKind then return clearTreatment(helper, state, "wound_no_longer_treatable") end
    if not state.medicineKind and state.maintenanceKind ~= "remove_splint"
        and not state.returnOnly and not state.poultice
        and not (state.maintenanceKind and SC.MedicalMaintenance and SC.MedicalMaintenance.pending(state.patient)
            and not SC.MedicalMaintenance.pending(state.patient).redress)
        and not (state.maintenanceKind == "remove_stitches" and not wound.bandaged)
        and not inventoryContains(state.inventory, state.bandage) then
        return clearTreatment(helper, state, "bandage_missing")
    end
    local clinical = state.maintenanceKind and not state.recovery and not state.returnOnly
        and (state.maintenanceKind == "remove_stitches" or state.procedurePlan ~= nil)
    local native = SC.NativeMedicalActions
    if state.poultice and (not native or not native.startOwnedFirstAid) then
        return clearTreatment(helper, state, "medical_native_procedure_unavailable")
    end
    if clinical and native and native.startOwnedFirstAid then
        if not SC.NativeProcedures or not SC.NativeProcedures.start then
            return clearTreatment(helper, state, "medical_native_procedure_unavailable")
        end
        return FirstAid.start(helper, state, assessment, wound, true)
    end
    if native and native.startFirstAid and not state.medicineKind
        and (not state.maintenanceKind or state.maintenanceKind == "remove_splint"
            and not state.recovery and not state.returnOnly
            and not SC.MedicalMaintenance.pending(state.patient)) then
        return FirstAid.start(helper, state, assessment, wound)
    end
    local expected, expectedReason = supervisedVisualExpected(state, {
        action = state.visualAction or "kneel_treat", woundIndex = wound and wound.index,
    })
    if expected ~= true then return clearTreatment(helper, state,
        expectedReason or "visual_registration_failed") end
    local accepted, reason = U().move(helper, "walk", {
        action = state.visualAction or "kneel_treat",
        patient = state.patient,
        bodyPartIndex = wound and wound.index,
        bodyPart = wound and wound.part,
        itemType = U().itemType(state.bandage),
        humanAnimationOnly = true,
        emergency = state.emergency == true,
        durationTicks = state.procedurePlan and state.procedurePlan.durationTicks
            or state.medicinePlan and state.medicinePlan.durationTicks or 100,
        supervisorToken = state.supervisorToken,
    })
    if not accepted then
        return clearTreatment(helper, state, reason or "treatment_action_rejected")
    end
    state.phase = "bandaging"
    state.woundIndex = wound and wound.index
    state.startedAt = U().nowMs()
    treatmentState[helper] = state
    local transitioned, transitionReason = supervisedTransition(state, "animating", {
        action = state.visualAction or "kneel_treat",
        woundIndex = wound and wound.index,
    })
    if transitioned ~= true then return clearTreatment(helper, state,
        transitionReason or "animation_phase_rejected") end
    if CoreLifecycle.activityEvents then FirstAid.activityStarted(helper, state) end
    if wound or state.medicineKind then treatmentSpeech(helper, state, assessment, wound) end
    return true, "treatment_animation_started"
end

local function beginDressingToken(helper, state, parentSerial, redress)
    local service = supervisor()
    if not service then return true, "unsupervised" end
    local token, reason, retry = service.begin(helper, {
        owner = "medical", action = redress and "replace_bandage" or state.supervisorAction or "treat_wound",
        targetKey = state.targetKey,
        targetLabel = tostring(U().nameOf(state.patient)) .. " "
            .. tostring(state.woundName),
        priority = state.supervisorPriority or service.Priority.COMBAT_RESCUE,
        interruptible = true, requiresVisual = false,
        allowedActions = {
            kneel_treat = true, replace_bandage = true,
        },
        onCancel = function(_, cancelReason)
            return releaseTreatmentResources(helper, state,
                cancelReason or "medical_cancelled")
        end,
        metadata = {
            woundIndex = state.woundIndex, emergencyStage = not redress and "apply" or nil,
            nativeRedress = redress == true, parentCommitSerial = parentSerial,
        },
    })
    if not token then
        if service.containsDeferredStatus and service.containsDeferredStatus(reason) then
            -- Urgent survival work was dispatched for this actor during begin(); the
    -- companion is committed to it this cycle.  That is the urgent succeeding,
    -- not this action failing, so report a deferral the decision layer can
    -- recognise instead of a refusal that would cool the target down.
            return false, "deferred:" .. tostring(reason)
        end
        return false, reason or "medical_apply_owner_rejected", retry
    end
    state.supervisorToken = token
    local reserved, reserveReason = service.reserve(token, state.bandage,
        redress and "medical_supply" or "emergency_bandage")
    if reserved ~= true then
        service.fail(token, reserveReason or "reservation_lost")
        state.supervisorToken = nil
        return false, reserveReason or "reservation_lost"
    end
    return true, redress and "medical_redress_selected" or "emergency_apply_selected"
end

local function finishEmergencyRip(helper, state, startVisual)
    local committing, commitReason = supervisedTransition(state, "committing", {
        action = "rip_clothing_for_bandage",
    })
    if committing ~= true then return clearTreatment(helper, state,
        commitReason or "commit_rejected") end

    local rag, transaction
    local committed, reason = supervisedCommit(state, function()
        local failure
        rag, transaction, failure = commitEmergencyBandage(
            state.inventory, state.emergencyCandidate)
        if not rag then
            return false, failure or "rag_creation_failed", {
                stage = "emergency_rip",
            }
        end
        return true, "emergency_bandage_created", {
            stage = "emergency_rip", itemType = U().itemType(rag),
        }
    end)
    if committed ~= true then return clearTreatment(helper, state,
        reason or "rag_creation_failed") end

    -- The rip is finished and final: the rag is kept even if applying it is
    -- interrupted, so the next attempt uses it instead of tearing again.
    -- Putting the clothing back made an interrupted treatment tear the same
    -- clothing over and over while the wound kept bleeding.
    state.bandage = rag
    state.emergencyRag = true
    state.emergencyTransaction = nil
    state.emergencyCandidate = nil
    local verifying, verifyReason = supervisedTransition(state, "verifying", {
        itemType = U().itemType(rag), stage = "emergency_rip",
    })
    if verifying ~= true or not inventoryContains(state.inventory, rag) then
        return clearTreatment(helper, state,
            verifyReason or "rag_verification_failed")
    end

    local service = supervisor()
    local parentToken = state.supervisorToken
    local urgent = service and type(service.urgentStatus) == "function"
        and service.urgentStatus(helper) or nil
    if service and parentToken and service.isCurrent(parentToken) then
        local completed, completeReason = service.complete(parentToken,
            "emergency_bandage_created", {
                itemType = U().itemType(rag), stage = "emergency_rip",
            })
        if completed ~= true then return clearTreatment(helper, state,
            completeReason or "emergency_rip_completion_failed") end
    end
    state.supervisorToken = nil

    -- Completion releases a queued survival intent. Do not immediately claim a
    -- second token over that hand-off; the rag stays for the next attempt.
    if urgent and (urgent.state == "queued" or urgent.state == "waiting_external") then
        local rolledBack = releaseTreatmentResources(helper, state,
            "urgent_preempted_after_emergency_rip")
        return false, rolledBack and "urgent_preempted_after_emergency_rip"
            or "treatment_rollback_failed"
    end

    local began, beginReason = beginDressingToken(helper, state,
        parentToken and parentToken.serial or nil)
    if began ~= true then
        local rolledBack = releaseTreatmentResources(helper, state,
            beginReason or "emergency_apply_owner_rejected", "failed")
        return false, rolledBack and (beginReason or "emergency_apply_owner_rejected")
            or "treatment_rollback_failed"
    end
    if startVisual ~= false then return startBandageAnimation(helper, state) end
    return true, "emergency_apply_selected"
end

local function commitSplint(helper, state, wound)
    local utility = U()
    if not wound.needsSplint or not inventoryContains(state.inventory, state.bandage)
        then return false, "splint_unavailable" end
    if not Medical.inContact(helper, state.patient) then
        return false, "patient_out_of_contact"
    end
    if Medical.playerSelfCareActive(state.patient) then
        return false, "player_self_care_started"
    end
    local factor = (math.max(0, utility.perkLevel(helper, "Doctor", 0)) + 1) / 2
    local _, setOk = utility.call(wound.part, "setSplint", true, factor)
    if not setOk or numberMethod(wound.part, { "getSplintFactor" }, 0) <= 0 then
        utility.call(wound.part, "setSplint", false, 0)
        return false, "native_splint_unverified"
    end
    if not inventoryRemove(state.inventory, state.bandage) then
        utility.call(wound.part, "setSplint", false, 0)
        return false, "splint_consume_failed"
    end
    splintPresence[helper] = nil
    treatReadiness[helper] = nil
    utility.call(wound.part, "setSplintItem", utility.itemType(state.bandage))
    if type(syncBodyPart) == "function" then
        pcall(syncBodyPart, wound.part, 0x430000000)
    end
    Medical.invalidate(state.patient)
    return true, "splinted"
end

function FirstAid.noteProgress(state)
    local fraction = select(1, U().call(state.firstAidToken, "getJobDelta"))
    local bucket
    if type(fraction) == "number" and fraction >= 0 and fraction <= 1 then
        bucket = math.floor(fraction * 20)
    end
    supervisedProgress(state, "native-first-aid:" .. tostring(state.firstAidKind) .. ":" .. tostring(bucket), {
        native = true, action = state.firstAidKind, progress = fraction,
    })
end

function FirstAid.redress(helper, state, pending, wound)
    local maintenance = SC.MedicalMaintenance
    if state.firstAidRedress then
        local status, why, receipt = SC.NativeMedicalActions.firstAidStatus(helper, state.firstAidToken)
        if status == "active" then
            FirstAid.noteProgress(state)
            return false
        end
        local verified = status == "completed" and receipt and receipt.achieved
        if verified and state.redressToken then
            verified, why = supervisedTransition(state, "verifying", {
                woundIndex = wound.index, action = "replace_bandage", native = true,
            })
        end
        local released, releaseReason = FirstAid.release(helper, state, why)
        if not released or not verified then
            state.firstAidRedressFailure = releaseReason or why or "native_redress_interrupted"
        end
        return released and verified == true
    end
    local owner, parent = supervisor(), state.supervisorToken
    if owner and parent and owner.isCurrent(parent) then
        local done, reason = owner.complete(parent, "medical_procedure_committed", {
            woundIndex = wound.index, native = pending.native == true, dressingPending = true,
        })
        if not done then
            state.firstAidRedressFailure = reason
            return false
        end
        state.supervisorToken = nil
        local began, beginReason = beginDressingToken(helper, state, parent.serial, true)
        if not began then
            state.firstAidRedressFailure = beginReason
            return false
        end
        state.redressToken = true
        local detail = { woundIndex = wound.index, action = "replace_bandage", native = true }
        local expected, expectReason = supervisedVisualExpected(state, detail)
        local accepted, startReason
        if expected then accepted, startReason = supervisedTransition(state, "animating", detail) end
        if not accepted then
            state.firstAidRedressFailure = expectReason or startReason or "medical_redress_owner_rejected"
            return false
        end
    end
    local pinned, why = maintenance.pinNativeRedress(state.patient, pending.index, state)
    if not pinned then
        state.firstAidRedressFailure = why or "native_redress_pin_rejected"
        return false
    end
    state.firstAidRedress = true
    local accepted, reason = FirstAid.queue(helper, state, wound, "bandage", true)
    if not accepted then
        if not state.firstAidToken then
            maintenance.releaseNativeRedress(state.patient, state)
            state.firstAidRedress = nil
        end
        state.firstAidRedressFailure = reason
    end
    return false
end

local function finishMaintenanceTreatment(helper, state)
    local runtime = state.runtime or U().actorState(helper)
    local snapshot = runtime.senses and runtime.senses.current or runtime.snapshot
    if type(snapshot) ~= "table" or not Medical.canTreatNow(helper, snapshot) then
        return clearTreatment(helper, state, "danger_preempted")
    end
    local contextOkay,contextReason=Medical.careContextValid(helper,state.patient,state,state.removalCommitted and "recovery" or "commit")
    if not contextOkay then return clearTreatment(helper,state,contextReason or "medical_visit_invalid") end
    if not Medical.electiveSafe(helper,state.patient,runtime,state.campVisit) then return clearTreatment(helper,state,"danger_preempted") end
    local assessment = Medical.assess(state.patient)
    local wound = treatmentWound(assessment, state)
    local pending=SC.MedicalMaintenance and SC.MedicalMaintenance.pending(state.patient)
    if not state.removalCommitted and not state.recovery and state.careKey then
        local need=Medical.selectCareNeed(state.patient,assessment,state.medicineContext)
        if not need or need.key~=state.careKey then return clearTreatment(helper,state,"medical_need_changed") end
    end
    if not wound or not Medical.isLivingPatient(state.patient, assessment) and not (pending and not pending.redress)
        or not (pending and not pending.redress) and not Medical.inContact(helper, state.patient)
        or Medical.playerSelfCareActive(state.patient) then
        return clearTreatment(helper, state, "medical_maintenance_unverified")
    end
    local continuing = state.phase == "redressing"
    if not state.firstAidRedress and state.maintenanceKind ~= "remove_splint"
        and not state.returnOnly
        and not (state.maintenanceKind and SC.MedicalMaintenance and SC.MedicalMaintenance.pending(state.patient)
            and not SC.MedicalMaintenance.pending(state.patient).redress)
        and not (state.maintenanceKind == "remove_stitches" and not wound.bandaged)
        and not inventoryContains(state.inventory, state.bandage) then
        if continuing and not state.nativeProcedure then return true, "medical_redress_pending" end
        return clearTreatment(helper, state, "no_clean_dressing_for_stitches")
    end
    if not continuing then
        local okay, reason = supervisedTransition(state, "committing", { woundIndex=wound.index })
        if okay ~= true then return clearTreatment(helper, state, reason) end
    end
    local operation = function()
        return SC.MedicalMaintenance.commit(helper, state, wound, function()
            local current = SC.MedicalMaintenance.pending(state.patient)
            if current and current.nativeRedress then
                -- Finish recording the preceding irreversible step before
                -- starting another timed action with a fresh owner.
                return continuing and FirstAid.redress(helper, state, current, wound) or false
            end
            local fresh = Medical.assess(state.patient)
            for _, part in ipairs(fresh.wounds or {}) do
                if part.index == wound.index then
                    return commitBandage(state.patient, fresh, part, state.bandage,
                        state.inventory, nil, helper)
                end
            end
            return false, "medical_redress_pending"
        end)
    end
    local accepted, reason
    if continuing then
        -- The committed removal remains final. This is the reserved redress
        -- obligation's verification/recovery, never another attachment removal.
        accepted, reason = operation()
    else
        accepted, reason = supervisedCommit(state, operation, {
            stage=state.maintenanceKind, woundIndex=wound.index,
        })
    end
    Medical.invalidate(state.patient)
    if state.firstAidRedressFailure then
        return clearTreatment(helper, state, state.firstAidRedressFailure)
    end
    if not accepted then return clearTreatment(helper, state, reason) end
    if not continuing then
        local okay, why = supervisedTransition(state, "verifying", { woundIndex=wound.index })
        if okay ~= true then return clearTreatment(helper, state, why) end
    end
    if reason == "medical_redress_pending" then
        state.phase = "redressing"
        state.startedAt = U().nowMs()
        if not state.firstAidRedress then
            supervisedProgress(state, "medical_redress_pending", {woundIndex=wound.index})
        end
        return true, reason
    end
    local service = supervisor()
    if service and state.supervisorToken and service.isCurrent(state.supervisorToken) then
        local completed, why = service.complete(state.supervisorToken, reason, {
            woundIndex=wound.index, patientId=U().idOf(state.patient), verified=true,
            removalCommitted=true,
        })
        if completed ~= true then return clearTreatment(helper, state, why) end
    end
    Medical.releasePatient(helper)
    treatmentState[helper] = nil
    if SC.NativeActions and type(SC.NativeActions.noteResult) == "function" then
        SC.NativeActions.noteResult(helper, "medical_treatment", reason, {kind="long"})
    end
    if reason=="bullet_removed" or reason=="glass_removed" or reason=="burn_cleaned"
        or reason=="wound_disinfected" or reason=="wound_stitched" or reason=="stitches_removed" or reason=="splint_removed" then verifiedThanks(helper,state,reason) end
    return true, reason
end

function FirstAid.finish(helper, state, wound)
    state.emergencyTransaction = nil
    local verifying, verifyReason = supervisedTransition(state, "verifying", {
        woundIndex = wound.index, native = state.firstAidKind ~= nil,
    })
    if verifying ~= true then
        Medical.releasePatient(helper)
        treatmentState[helper] = nil
        local service = supervisor()
        if service and state.supervisorToken and service.isCurrent(state.supervisorToken) then
            service.fail(state.supervisorToken, verifyReason or "verification_failed")
        end
        if CoreLifecycle.activityEvents then FirstAid.activityEnded(helper, state, "failed") end
        return false, verifyReason or "verification_failed"
    end
    local verifiedAssessment = Medical.assess(state.patient)
    local verifiedWound
    for _, candidate in ipairs(verifiedAssessment.wounds or {}) do
        if candidate.index == wound.index then verifiedWound = candidate break end
    end
    if not verifiedWound or (state.splintOnly and not verifiedWound.splinted)
        or (not state.splintOnly and (verifiedWound.bandaged ~= true
            or (verifiedWound.dirtyBandage == true
                and not dirtyDressing(state.bandage)))) then
        Medical.releasePatient(helper)
        treatmentState[helper] = nil
        local service = supervisor()
        if service and state.supervisorToken and service.isCurrent(state.supervisorToken) then
            service.fail(state.supervisorToken, "verification_failed", {
                woundIndex = wound.index,
            })
        end
        if CoreLifecycle.activityEvents then FirstAid.activityEnded(helper, state, "failed") end
        return false, "verification_failed"
    end
    -- Record the actual patient result once per completed treatment. In
    -- particular, a dressing on a fractured part does not replace a splint.
    -- The old log recorded only failures, making that distinction invisible
    -- after a live rescue.
    if type(print) == "function" then
        print("[LivingFellows/medical-treatment] helper=" .. tostring(U().idOf(helper))
            .. " patient=" .. tostring(U().idOf(state.patient))
            .. " action=" .. (state.splintOnly and "splint" or "bandage")
            .. " native=" .. tostring(state.firstAidKind ~= nil)
            .. " part=" .. tostring(verifiedWound.name)
            .. " bleeding=" .. tostring(verifiedWound.bleeding == true)
            .. " fractured=" .. tostring(verifiedWound.fractured == true)
            .. " splinted=" .. tostring(verifiedWound.splinted == true)
            .. " health=" .. tostring(math.floor(tonumber(verifiedAssessment.health) or 0)))
    end
    if helper ~= state.patient and SC.NicknameLife
        and type(SC.NicknameLife.noteEvent) == "function"
        and (tonumber(verifiedAssessment.health) or 100) < 25 then
        local patientRuntime = U().actorState(state.patient)
        if not patientRuntime.nicknameCrisisKey then
            patientRuntime.nicknameCrisisKey = tostring(U().idOf(state.patient)
                or "patient") .. ":" .. tostring(U().nowMs())
        end
        local crisisKey = patientRuntime.nicknameCrisisKey
        pcall(SC.NicknameLife.noteEvent, state.patient, "rescued", {
            crisisKey = crisisKey, helper = helper,
            patientHealth = verifiedAssessment.health,
        })
        pcall(SC.NicknameLife.noteEvent, helper, "rescuer", {
            crisisKey = crisisKey, patient = state.patient,
            patientHealth = verifiedAssessment.health, verified = true,
        })
    end
    Medical.releasePatient(helper)
    treatmentState[helper] = nil
    if SC.NativeActions and type(SC.NativeActions.noteResult) == "function" then
        SC.NativeActions.noteResult(helper, "medical_treatment",
            state.splintOnly and "splinted" or "bandaged", {
            kind = "long",
        })
    end
    local service = supervisor()
    local completed
    if service and state.supervisorToken and service.isCurrent(state.supervisorToken) then
        completed = service.complete(state.supervisorToken,
            state.splintOnly and "splinted" or "bandaged", {
            woundIndex = wound.index, patientId = U().idOf(state.patient), verified = true,
            native = state.firstAidKind ~= nil,
        })
    end
    if CoreLifecycle.activityEvents then
        local succeeded = completed == true or state.supervisorToken == nil
        FirstAid.activityEnded(helper, state, succeeded and "completed" or "failed")
    end
    -- Only a verified dressing reaches a private diary, with its real helper.
    if not state.splintOnly and SC.Diary
        and type(SC.Diary.noteBandage) == "function" then
        local player = type(getPlayer) == "function" and getPlayer() or nil
        pcall(SC.Diary.noteBandage, helper, state.patient, player, wound.name, {
            bleeding = wound.bleeding == true, tornClothing = state.emergencyRag == true,
        })
    end
    verifiedThanks(helper,state)
    return true, state.splintOnly and "splinted" or "bandaged"
end

local function finishTreatment(helper, state)
    if state.medicineKind then
        if not Medical.isLivingPatient(state.patient) or not Medical.inContact(helper,state.patient)
            or Medical.playerSelfCareActive(state.patient)
            or not Medical.electiveSafe(helper,state.patient,state.runtime,state.campVisit) then
            return clearTreatment(helper,state,"danger_preempted")
        end
        local valid,why=Medical.careContextValid(helper,state.patient,state,state.recovery and "recovery" or "commit")
        if not valid then return clearTreatment(helper,state,why or "medical_visit_invalid") end
        local need=Medical.selectCareNeed(state.patient,Medical.assess(state.patient),state.medicineContext)
        if not need or need.key~=state.careKey then return clearTreatment(helper,state,"medical_need_changed") end
        local okay,reason=supervisedTransition(state,"committing",{wholeBody=true,careKind=state.medicineKind})
        if not okay then return clearTreatment(helper,state,reason) end
        local accepted,result=supervisedCommit(state,function()
            if state.recovery then return SC.MedicalMedicines.recover(helper,state) end
            return SC.MedicalMedicines.commit(helper,state)
        end,{wholeBody=true,careKind=state.medicineKind})
        Medical.invalidate(state.patient)
        if not accepted then return clearTreatment(helper,state,result) end
        state.removalCommitted=true
        supervisedTransition(state,"verifying",{wholeBody=true})
        local service=supervisor()
        if service and state.supervisorToken and service.isCurrent(state.supervisorToken) then
            local completed,failure=service.complete(state.supervisorToken,result,{patientId=U().idOf(state.patient),verified=true,wholeBody=true})
            if completed~=true then return clearTreatment(helper,state,failure) end
        end
        Medical.releasePatient(helper)
        treatmentState[helper]=nil
        if SC.NativeActions and type(SC.NativeActions.noteResult)=="function" then
            SC.NativeActions.noteResult(helper,"medical_treatment",result,{kind="long"})
        end
        -- The medic spoke when the dose started. The person who swallowed it
        -- answers here, in their own words.
        local reply=MEDICINE_REPLIES[result]
        local topic=reply and (helper==state.patient and reply.self or reply.patient)
        local current=U().nowMs()
        if topic and SC.Dialogue and type(SC.Dialogue.say)=="function"
            and current-(treatmentSpeechAt[state.patient] or -math.huge)>=8000 then
            local okay,spoken=pcall(SC.Dialogue.say,state.patient,topic,nil,nil,{recentLimit=6})
            if okay and spoken==true then treatmentSpeechAt[state.patient]=current end
        end
        return true,result
    end
    if state.maintenanceKind then return finishMaintenanceTreatment(helper, state) end
    local assessment = Medical.assess(state.patient)
    if state.careKey and SC.MedicalProcedures then
        local need=Medical.selectCareNeed(state.patient,assessment,state.medicineContext)
        if not need or need.key~=state.careKey then return clearTreatment(helper,state,"medical_need_changed") end
    end
    local wound = treatmentWound(assessment, state)
    if not wound then return clearTreatment(helper, state, "wound_no_longer_treatable") end
    local committing, commitReason = supervisedTransition(state, "committing", {
        woundIndex = wound.index, itemType = U().itemType(state.bandage),
    })
    if committing ~= true then return clearTreatment(helper, state,
        commitReason or "commit_rejected") end
    local applied, reason = supervisedCommit(state, function()
        local accepted, result
        if state.splintOnly then
            accepted, result = commitSplint(helper, state, wound)
        else
            accepted, result = commitBandage(state.patient, assessment, wound,
                state.bandage, state.inventory, state.emergencyTransaction, helper)
        end
        return accepted, result, {
            stage = state.splintOnly and "apply_splint" or "apply_bandage",
            woundIndex = wound.index,
            itemType = U().itemType(state.bandage),
        }
    end)
    if not applied then return clearTreatment(helper, state, reason) end
    return FirstAid.finish(helper, state, wound)
end

function FirstAid.poll(helper, state)
    local kind = state.firstAidKind
    local wound = state.firstAidWound
    local status, reason, receipt = SC.NativeMedicalActions.firstAidStatus(helper, state.firstAidToken)
    if status == "active" then
        if not FirstAid.safe(helper, state) then
            return clearTreatment(helper, state, "danger_preempted")
        end
        FirstAid.noteProgress(state)
        return true, "treatment_animation_active"
    end
    if status ~= "completed" or not receipt or not receipt.achieved then
        return clearTreatment(helper, state, reason or "native_first_aid_unverified")
    end
    state.firstAidToken = nil
    Medical.invalidate(state.patient)
    treatReadiness[helper] = nil
    if kind == "splint" then splintPresence[helper] = nil end
    if kind == "remove_bandage" then
        state.firstAidRemoved = true
        local accepted, why
        if state.nativeProcedure then
            accepted, why = FirstAid.queueProcedure(helper, state, wound)
        else
            accepted, why = FirstAid.queue(helper, state, wound, "bandage")
        end
        if not accepted then return clearTreatment(helper, state, why) end
        return true, why
    end
    if state.nativeProcedure and not state.poultice then
        local verified, why = supervisedTransition(state, "verifying", {
            action = kind, woundIndex = wound.index, native = true,
        })
        if not verified then return clearTreatment(helper, state, why) end
        state.phase = "redressing"
        state.startedAt = U().nowMs()
        return finishMaintenanceTreatment(helper, state)
    end
    if kind == "remove_splint" or state.poultice then
        local result = state.poultice and reason or "splint_removed"
        local detail = { woundIndex = wound.index, patientId = U().idOf(state.patient),
            native = true, verified = true, removalCommitted = kind == "remove_splint" }
        local verified, why = supervisedTransition(state, "verifying", detail)
        if not verified then return clearTreatment(helper, state, why) end
        local owner = supervisor()
        if owner and state.supervisorToken then
            local complete, completeReason = owner.complete(state.supervisorToken, result, detail)
            if not complete then return clearTreatment(helper, state, completeReason) end
        end
        Medical.releasePatient(helper)
        treatmentState[helper] = nil
        if SC.NativeActions.noteResult then
            SC.NativeActions.noteResult(helper, "medical_treatment", result, { kind = "long" })
        end
        if state.poultice then
            U().diagnostic("medic.poultice.apply", helper, result .. " part=" .. tostring(wound.name))
        else
            verifiedThanks(helper, state, result)
        end
        return true, result
    end
    return FirstAid.finish(helper, state, wound)
end

local continueTreatmentApproach

local function advanceTreatment(helper, state, runtime)
    state.runtime = U().actorState(helper, runtime)
    if state.phase == "native_first_aid" then return FirstAid.poll(helper, state) end
    if state.patient~=helper and (state.procedurePlan or state.medicineKind)
        and not state.removalCommitted and not state.recovery and Medical.assess(helper).needsBandage then
        return clearTreatment(helper,state,"helper_needs_urgent_care")
    end
    if state.maintenanceKind or state.medicineKind then
        local stage=(state.removalCommitted or state.recovery) and "recovery" or "approach"
        local valid,why=Medical.careContextValid(helper,state.patient,state,stage)
        if not valid then return clearTreatment(helper,state,why or "medical_visit_invalid") end
        if not Medical.electiveSafe(helper,state.patient,state.runtime,state.campVisit) then
            return clearTreatment(helper,state,"danger_preempted")
        end
        if not state.removalCommitted and not state.recovery and state.careKey then
            local need=Medical.selectCareNeed(state.patient,Medical.assess(state.patient),state.medicineContext)
            if not need or need.key~=state.careKey then return clearTreatment(helper,state,"medical_need_changed") end
        end
    end
    local pending=SC.MedicalMaintenance and SC.MedicalMaintenance.pending(state.patient)
    if not Medical.isLivingPatient(state.patient) and not (pending and not pending.redress) then
        return clearTreatment(helper, state, "patient_no_longer_alive")
    end
    if Medical.playerSelfCareActive(state.patient) then
        return clearTreatment(helper, state, "player_self_care_started")
    end
    if state.phase == "approaching" then
        return continueTreatmentApproach(helper, state)
    end
    if state.phase == "redressing" then return finishTreatment(helper, state) end
    local expected = state.phase == "ripping" and "rip_clothing_for_bandage"
        or state.visualAction or "kneel_treat"
    local visualState = SC.NativeActions.visualStatus(helper, expected)
    if visualState == "active" then
        supervisedProgress(state, "visual:" .. tostring(state.phase)
            .. ":" .. tostring(state.startedAt), { visual = expected })
        return true, state.phase == "ripping" and "ripping_emergency_bandage"
            or "treatment_animation_active"
    end
    if visualState ~= "completed" then
        if visualState ~= "different" then SC.NativeActions.clearVisual(helper) end
        -- Surface why a treatment animation ended without completing (e.g. a rip
        -- that never finishes), so a repeated failure is diagnosable instead of
        -- silent. Bounded by the diagnostics circuit breaker.
        if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            SC.Diagnostics.report("medical", U().idOf(helper),
                "treatment animation did not complete",
                tostring(state.phase) .. ":" .. tostring(visualState))
        end
        return clearTreatment(helper, state, "treatment_animation_" .. tostring(visualState))
    end
    SC.NativeActions.clearVisual(helper)
    local verified, verifyReason = supervisedVisualVerified(state, {
        action = expected,
    })
    if verified ~= true then return clearTreatment(helper, state,
        verifyReason or "animation_verification_failed") end
    if state.phase == "ripping" then
        return finishEmergencyRip(helper, state, true)
    end
    return finishTreatment(helper, state)
end

-- Compatibility path for the isolated gameplay harness. The shipping runtime
-- always loads SCNativeActions and therefore always uses the staged lifecycle.
local function immediateTreatment(helper, patient, assessment, wound, bandage,
        inventory, emergencyTransaction, visualAction, state)
    local accepted = U().move(helper, "walk", {
        action = visualAction or "kneel_treat", patient = patient,
        bodyPartIndex = wound and wound.index, bodyPart = wound and wound.part,
        itemType = U().itemType(bandage), humanAnimationOnly = true,
        emergency = wound and wound.bleeding == true,
        supervisorToken = state and state.supervisorToken,
    })
    if not accepted then
        return clearTreatment(helper, state or {
            inventory = inventory, emergencyTransaction = emergencyTransaction,
        }, "treatment_action_rejected")
    end
    state = state or {
        patient = patient, woundIndex = wound.index, bandage = bandage,
        inventory = inventory, emergencyTransaction = emergencyTransaction,
        visualAction = visualAction,
    }
    state.bandage = bandage
    state.emergencyTransaction = emergencyTransaction
    if CoreLifecycle.activityEvents then FirstAid.activityStarted(helper, state) end
    return finishTreatment(helper, state)
end

local function treatmentTargets(helper, patient, navigation, snapshot)
    local utility = U()
    local range = utility.config("medicalRange")
    if range ~= range or range <= 0 or range == math.huge then return {}, 0.15 end
    local slack = math.min(0.15, range / 4)
    local targets = {}
    local candidates = navigation.interactionTargets(helper, patient, {
        snapshot = snapshot, maximum = 4, cardinalOnly = true,
    })
    for _, square in ipairs(candidates) do
        if utility.arrived(patient, square, {targetKind="square",distance=range-slack}) then
            targets[#targets+1] = square
        end
    end
    -- Every admitted goal, including its arrival radius, must remain inside
    -- actual patient contact. Adjacent tile centres alone are insufficient
    -- when the patient stands off centre; diagonal goals cannot promise reach.
    local patientSquare = utility.squareOf(patient)
    if #targets == 0 and patientSquare and utility.isSquareFree(patientSquare)
        and utility.squareOccupyingObject(patientSquare) == nil
        and not utility.safehouseBlocker(patientSquare, helper)
        and utility.arrived(patient, patientSquare, {targetKind="square",distance=range-slack}) then
        targets[1] = patientSquare
    end
    return targets, slack
end

local function rescueViable(helper, snapshot)
    if type(snapshot) ~= "table" then return true end
    local immediate = tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})
    local escapeCount = #(snapshot.escapeSquares or {})
    if immediate >= 2 then return false end
    if escapeCount == 0 and (tonumber(snapshot.threatCount) or #(snapshot.threats or {})) >= 2 then return false end
    return true
end

function Medical.canRescueNow(actor, snapshot)
    return rescueViable(actor, snapshot)
end

-- Self-bandaging is low priority: the companion must not stop to patch itself in
-- active combat. Only allow it when at least semi-safe -- nothing attacking in
-- melee range and not pinned by a crowd with no way out -- so it fights or
-- repositions first and treats the wound once the danger eases. Low health alone
-- never creates a downed state or a treatment that cannot affect that health.
local function bandageSemiSafe(helper, snapshot)
    if not rescueViable(helper, snapshot) then return false end
    if type(snapshot) ~= "table" then return true end
    local immediate = tonumber(snapshot.immediateCount) or #(snapshot.immediateAttackers or {})
    if immediate >= 1 then return false end
    -- A zombie inside the close-defense radius deserves a fight or retreat,
    -- even if it has not begun its melee animation yet.
    if (tonumber(snapshot.closeThreatCount) or 0) > 0 then return false end
    local threats = tonumber(snapshot.threatCount) or #(snapshot.threats or {})
    local escapeCount = #(snapshot.escapeSquares or {})
    if threats >= 1 and escapeCount == 0 then return false end
    return true
end

-- Decision must use the same safety gate as the treatment executor. Otherwise
-- urgent bleeding repeatedly wins selection while Medical can only say that
-- no action is safe, leaving the companion stationary beside attackers.
function Medical.canTreatNow(actor, snapshot)
    return bandageSemiSafe(actor, snapshot)
end

function Medical.selectCareNeed(patient,assessment,context)
    local P=SC.MedicalProcedures
    if not P then return nil end
    assessment=assessment or Medical.assess(patient)
    P.refreshInfectionEpisodes(patient,assessment)
    local wound=P.need(patient,assessment)
    -- Fresh bleeding retains absolute priority, including ahead of recovery.
    if wound and wound.rank==1 then return wound end
    local medicines=SC.MedicalMedicines
    local medicine=medicines and medicines.need(patient,assessment,context)
    if medicine and medicine.pending and (not wound or not wound.pending) then return medicine end
    local prefersAntibiotic = wound and medicine and medicine.kind=="take_antibiotics"
        and wound.kind=="disinfect_wound"
    if P.poulticeNeed and (not wound or wound.kind=="disinfect_wound" or wound.kind=="stitch_wound") then
        local poultice = P.poulticeNeed(patient,assessment,context,wound)
        if poultice then
            -- Pills already in hand (painkillers or antibiotics) go first; a
            -- poultice only leads while the medicine still has to be fetched.
            if not wound and not (medicine
                and (medicines.carriedDoses(poultice.helper,medicine.kind) or 0)>0) then return poultice end
            if wound then
                local _, reason = P.prepare(poultice.helper,wound,bandageRank)
                local missing = reason=="no_clean_bandage" or reason=="no_disinfectant" or reason=="no_stitching_kit"
                if missing and not (prefersAntibiotic
                    and (medicines.carriedDoses(poultice.helper,"take_antibiotics") or 0)>0) then return poultice end
            end
        end
    end
    if prefersAntibiotic then return medicine end
    return wound or medicine
end
function Medical.careNeed(patient, assessment, context)
    if not SC.MedicalProcedures then return nil end
    assessment=assessment or Medical.assess(patient)
    local need=Medical.selectCareNeed(patient,assessment,context)
    if need and need.wholeBody then
        return {kind=need.kind,key=need.key,rank=need.rank,wholeBody=true,
            visitEligible=need.visitEligible,pending=need.pending,terminalQuarantine=need.terminalQuarantine}
    end
    return SC.MedicalProcedures.publicNeed(need)
end
function Medical.campCareNeed(patient,assessment,context)
    local need=Medical.careNeed(patient,assessment,context)
    return need and need.visitEligible and need or nil
end
function Medical.pendingCare(patient)
    local wound=SC.MedicalMaintenance and SC.MedicalMaintenance.pendingView(patient)
    local medicine=SC.MedicalMedicines and SC.MedicalMedicines.pendingView(patient)
    if wound and not wound.terminalQuarantine then return wound end
    return medicine or wound
end
function Medical.careContextValid(helper,patient,options,stage)
    if not options or not options.campVisit then return true end
    if type(options.validateContext)~="function" then return false,"medical_visit_invalid" end
    local okay,valid,reason=pcall(options.validateContext,helper,patient,stage)
    return okay and valid==true,okay and reason or "medical_visit_invalid"
end
function Medical.isCareSnapshotSafe(actor,snapshot)
    if type(snapshot)~="table" or snapshot.valid~=true then return false,"danger_check_unavailable" end
    local current=U().nowMs()
    local observed
    for _,field in ipairs({"time","reflexTime"}) do
        local value=snapshot[field]
        if value~=nil then
            if type(value)~="number" or value~=value or value==math.huge or value<0 or value>current then return false,"danger_check_stale" end
            observed=math.max(observed or value,value)
        end
    end
    local maximum=U().config("perceptionSafetyFreshMs")
    if maximum~=maximum or maximum==math.huge or maximum<=0 then maximum=1500 end
    if observed==nil or current-observed>maximum then return false,"danger_check_stale" end
    for _,field in ipairs({"threatCount","immediateCount","closeThreatCount"}) do
        local value=snapshot[field]
        if type(value)~="number" or value~=value or value<0 or value==math.huge then return false,"danger_check_unavailable" end
    end
    if not Medical.canTreatNow(actor,snapshot) then return false,"danger_preempted" end
    return true
end
function Medical.electiveSafe(helper,patient,runtime,campVisit)
    runtime=U().actorState(helper,runtime)
    local snapshot=runtime.senses and runtime.senses.current or runtime.snapshot
    if not Medical.isCareSnapshotSafe(helper,snapshot) then return false end
    if patient~=helper and not U().isDead(patient) then
        local target=U().peekActorState(patient)
        local observed=target and (target.senses and target.senses.current or target.snapshot)
        if not Medical.isCareSnapshotSafe(patient,observed) then return false end
    end
    return true
end

local quietWoundFields={"part","index","scratched","cut","bitten","deepWound","burned",
    "infected","lodged","stitched","seriousAfterProcedure"}
local function inventoryIndexVersion(actor)
    return SC.InventoryIndex and SC.InventoryIndex.version and SC.InventoryIndex.version(actor) or 0
end
local function sameQuietSupplyMiss(miss,actor,assessment,need,current)
    if not miss or current<miss.at or current>=miss.expiresAt
        or miss.body~=assessment.bodyDamage or miss.key~=need.key or miss.rank~=need.rank
        or miss.inventory~=U().inventory(actor) or miss.version~=inventoryIndexVersion(actor) then return false end
    for _,key in ipairs(quietWoundFields) do
        if need.wound[key]~=miss.wound[key] then return false end
    end
    for container,version in pairs(miss.containers) do
        if Medical.inventoryVersion(container)~=version then return false end
    end
    return true
end
local function countProbe(name)
    if SC.Performance and SC.Performance.count then SC.Performance.count(name) end
end

local function treatmentCapability(helper,patient,options,assessment,exactStock,quietAdvice)
    options=type(options)=="table" and options or {}
    assessment=assessment or Medical.assess(patient)
    local P=SC.MedicalProcedures
    local pending=SC.MedicalMaintenance and SC.MedicalMaintenance.pending(patient)
    if not Medical.isLivingPatient(patient,assessment) and not (pending and not pending.redress) then return nil,"invalid_patient" end
    local context={}
    for key,value in pairs(options.supplyContext or options) do context[key]=value end
    context.helper=helper
    local previousStage=context.stage
    if exactStock then context.stage="prepare" end
    local need=Medical.selectCareNeed(patient,assessment,context)
    context.stage=previousStage
    if not need then return nil,assessment.needsSplint and "no_splint" or "no_treatable_wound" end
    if options.careKind and options.careKind~=need.kind or options.woundIndex~=nil and options.woundIndex~=need.woundIndex
        or options.careKey and options.careKey~=need.key then return nil,"medical_need_changed" end
    local wound=need.wound
    local common={assessment=assessment,wound=wound,careKind=need.kind,careKey=need.key,
        campVisit=options.campVisit==true,validateContext=options.validateContext,available=true}
    if need.wholeBody and SC.MedicalMedicines then
        local medicines=SC.MedicalMedicines
        common.medicineKind,common.wholeBody,common.medicineContext=need.kind,true,context
        common.inventory=U().inventory(helper)
        if need.pending then
            common.recovery=true;common.resources={}
        else
            local plan,reason=medicines.prepare(helper,patient,need,context)
            if not plan then return nil,reason end
            common.medicinePlan,common.resources=plan,plan.resources
        end
        return common
    end
    if need.pending then
        if pending.ownerId and pending.ownerId~=P.actorId(helper) then return nil,"medical_pending_owned" end
        if pending.terminalQuarantine then return nil,"medical_consumption_uncertain" end
        common.maintenanceKind=pending.kind;common.returnOnly=not pending.redress;common.recovery=true
        if pending.redress then
            local fresh,source=SC.MedicalMaintenance.preferredFresh(helper,pending)
            if pending.procedure and fresh and not P.itemAllowed(helper,fresh,false) then fresh=nil end
            if not fresh then
                local serious={};for key,value in pairs(wound) do serious[key]=value end
                serious.seriousAfterProcedure=pending.procedure~=nil
                fresh,source=findBandage(helper,false,serious)
                if pending.procedure and fresh and not P.itemAllowed(helper,fresh,false) then fresh=nil end
            end
            if not fresh then return nil,pending.kind=="remove_stitches" and "no_clean_dressing_for_stitches" or "no_clean_bandage" end
            common.bandage,common.inventory=fresh,source
        else common.inventory=U().inventory(helper) end
        common.resources={}
        if common.bandage then common.resources[#common.resources+1]=common.bandage end
        local data=pending.procedure
        if data and data.consumable and not data.debitDone and not data.quarantined and data.consumable.item then
            common.resources[#common.resources+1]=data.consumable.item
        end
        return common
    end
    if P and P.handles(need.kind) then
        local plan,reason=P.prepare(helper,need,bandageRank)
        if not plan then return nil,reason end
        common.maintenanceKind,common.procedurePlan=need.kind,plan
        if P.poultices and P.poultices[need.kind] then
            common.poultice,common.medicineContext,common.inventory=true,context,U().inventory(helper)
        else
            common.bandage,common.inventory=plan.fresh.item,plan.fresh.source
        end
        common.resources=plan.resources
        return common
    end
    if need.kind=="apply_splint" then
        local item,source=findSplint(helper)
        if not item then return nil,"no_splint" end
        common.bandage,common.inventory,common.splintOnly,common.visualAction=item,source,true,"apply_splint"
        return common
    end
    if need.kind=="remove_stitches" or need.kind=="remove_splint" then
        common.maintenanceKind=need.kind
        if need.kind=="remove_stitches" then
            common.bandage,common.inventory=findBandage(helper,false,wound)
            if not common.bandage and wound.bandaged then return nil,"no_clean_dressing_for_stitches" end
        end
        common.inventory=common.inventory or U().inventory(helper)
        return common
    end
    local urgent=need.rank==1
    common.dirtyOnly=need.kind=="replace_bandage"
    local quiet=quietAdvice and helper==patient and not urgent and wound~=nil
        and not assessment.critical and not assessment.downed
        and (need.kind=="bandage" or need.kind=="replace_bandage")
    local current=quiet and U().nowMs()
    local cached=quiet and quietSupplyMisses[helper]
    if cached and sameQuietSupplyMiss(cached,helper,assessment,need,current) then
        countProbe("medical.quiet-supply.hit")
        return nil,cached.reason
    end
    local containers=quiet and {}
    local observeContainer=quiet and function(container)
        containers[container]=Medical.inventoryVersion(container)
    end or nil
    if quiet then
        quietSupplyMisses[helper]=nil
        countProbe("medical.quiet-supply.search")
    end
    local complete
    common.bandage,common.inventory,complete=findBandage(helper,urgent,wound,observeContainer)
    if not common.bandage and options.carriedOnly then return nil,"no_bandage" end
    if not common.bandage then
        local clothing,source,candidate,reason=emergencyClothing(helper)
        if not clothing then
            common.available=false
            local failure=common.dirtyOnly and "no_clean_bandage" or reason or "no_bandage"
            if quiet and complete and (reason=="no_expendable_clothing" or reason=="no_cutting_tool") then
                quietSupplyMisses[helper]={at=current,
                    expiresAt=current+Medical.advisoryAge(helper,"quiet-supply",QUIET_SUPPLY_MISS_MS,200),
                    body=assessment.bodyDamage,key=need.key,
                    rank=need.rank,wound=wound,inventory=U().inventory(helper),
                    version=inventoryIndexVersion(helper),containers=containers,reason=failure}
            end
            return common,failure
        end
        common.inventory,common.emergencyCandidate=source,candidate
    end
    common.visualAction=options.visualAction
    return common
end

-- Keep a moving Follow squad together while still allowing immediate care for
-- someone already beside it. Only the short route proof needs a small cache.
local function travelLeader(helper)
    local expedition = SC.Expedition
    if expedition and type(expedition.isMember) == "function"
        and expedition.isMember(helper) == true then
        local mission = type(expedition.current) == "function"
            and expedition.current() or nil
        return mission and mission.leader and mission.leader.actor or nil
    end
    return type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
end

function Medical.travelRescueEligible(helper, patient, player)
    if not helper or not patient or helper == patient or not player then return true end
    local commands = SC.Commands and SC.Commands.peek and SC.Commands.peek(helper)
    if not commands or (commands.order ~= "follow" and commands.order ~= "regroup")
        or not SC.Positioning or type(SC.Positioning.playerMoveMode) ~= "function"
        or SC.Positioning.playerMoveMode(player) ~= "jog" then return true end
    -- A runner can still be treated when a helper is already alongside them.
    if patient == player then return U().distance(helper, patient) <= 3 end
    local patientCommands = SC.Commands.peek(patient)
    if not patientCommands or patientCommands.recruited ~= true
        or (patientCommands.order ~= "follow" and patientCommands.order ~= "regroup")
        or patientCommands.group ~= commands.group
        or not U().sameFloor(helper, patient)
        -- Care during a run is for someone already alongside the squad. A
        -- larger search radius makes successive medics chase one casualty
        -- while the player continues down the road.
        or U().distance(helper, patient) > 3
        or U().distance(player, helper) > 6
        or U().distance(player, patient) > 6 then return false end
    local source, goal = U().squareOf(helper), U().squareOf(patient)
    if not source or not goal then return false end
    local routeFn = SC.Navigation and SC.Navigation._fastOpenRouteForRequest
    if type(routeFn) ~= "function" then return true end
    local sourceKey, goalKey = U().squareKey(source), U().squareKey(goal)
    local byPatient = travelRouteProof[helper]
    local cached = byPatient and byPatient[patient]
    local now = U().nowMs()
    if cached and cached.source == sourceKey and cached.goal == goalKey
        and now < cached.untilAt then return cached.open end
    local ok, route = pcall(routeFn, source, goal, {
        actor = helper, ignoreLivingCrowds = true, allowOccupiedGoal = true,
    })
    local open = ok and route ~= nil
    if not byPatient then
        byPatient = setmetatable({}, { __mode = "k" })
        travelRouteProof[helper] = byPatient
    end
    byPatient[patient] = {
        source = sourceKey, goal = goalKey, open = open, untilAt = now + 350,
    }
    return open
end

function Medical.rescueRouteReady(helper, patient)
    local retries = helper and rescueRouteRetry[helper]
    return not retries or not retries[patient] or U().nowMs() >= retries[patient]
end

-- Decisions ask this every beat, for themselves and for each casualty, and
-- every answer is a fresh body assessment plus bandage, splint and clothing
-- searches. Treatment re-reads the capability itself, so a decision acting on
-- an answer up to a second old costs one refused treat() at most.
-- A bleeding companion able to dress its own wound takes it over from a
-- friend still walking to it: in a fight the friend's walk could take longer
-- than the wound leaves. The friend's next lease renewal fails and its trip
-- ends as "patient_taken_over". A friend already in reach, ripping a dressing
-- or applying it keeps the patient, and so does any camp visit.
function Medical.selfCareTakesOver(patient, holder)
    if patient == nil or holder == nil or holder == patient
        or U().config("medicalSelfCareTakesOver") == false then return false end
    local state = treatmentState[holder]
    if type(state) ~= "table" or state.patient ~= patient or state.campVisit
        or state.removalCommitted or state.recovery or state.phase ~= "approaching" then
        return false
    end
    if Medical.inContact(holder, patient) then return false end
    local assess = Medical.assessCached or Medical.assess
    local ok, assessment = pcall(assess, patient, nil, 250)
    return ok and type(assessment) == "table" and (tonumber(assessment.bleedingCount) or 0) > 0
end

function Medical.canTreatPatient(helper, patient, options)
    if not Medical.sameCareGroup(helper, patient) then
        return false, "different_expedition_group"
    end
    local active = treatmentState[helper]
    if active and active.patient == patient then return true, "treatment_active" end
    if not U().isValidActor(helper) or not U().isValidActor(patient) then
        return false, "invalid_patient"
    end
    if helper ~= patient and not Medical.rescueRouteReady(helper, patient) then
        return false, "rescue_route_cooldown"
    end
    local now = U().nowMs()
    -- A fresh supply check cannot make this helper eligible while somebody
    -- else owns the patient. Self-care must not win Decision repeatedly when
    -- an ally has already claimed this companion's wound.
    local holder = Medical.treatmentHolder and Medical.treatmentHolder(patient, now)
    if holder ~= nil and holder ~= helper
        and not (helper == patient and Medical.selfCareTakesOver(patient, holder)) then
        return false, "patient_already_treated"
    end
    local byPatient = treatReadiness[helper]
    local cached = byPatient and byPatient[patient]
    if type(options)~="table" and cached and now >= cached.at and now - cached.at < TREAT_READINESS_MS then
        return cached.ready, cached.reason
    end
    if type(options)=="table" then
        local valid,why=Medical.careContextValid(helper,patient,options,SC.MedicalMaintenance.pending(patient) and "recovery" or "selection")
        if not valid then return false,why or "medical_visit_invalid" end
        local selected,failure=treatmentCapability(helper,patient,options)
        return selected~=nil and selected.available==true,failure or "ready"
    end
    local capability, reason = treatmentCapability(helper, patient, {})
    local ready = capability ~= nil and capability.available == true
    reason = reason or (capability and "ready" or "no_treatable_wound")
    if byPatient == nil then
        byPatient = setmetatable({}, { __mode = "k" })
        treatReadiness[helper] = byPatient
    end
    byPatient[patient] = { at = now, ready = ready, reason = reason }
    return ready, reason
end

-- A remote expedition and the home group are separate care groups even when
-- their actors happen to be streamed into the same cell.
function Medical.sameCareGroup(helper, patient)
    if helper == nil or patient == nil then return false end
    if helper == patient then return true end
    -- A player who reaches the expedition in person may still administer care.
    if type(getSpecificPlayer) == "function" then
        local ok, player = pcall(getSpecificPlayer, 0)
        if ok and helper == player then return true end
    end
    local expedition = SC.Expedition
    if expedition == nil or type(expedition.isMember) ~= "function" then return true end
    return expedition.isMember(helper) == expedition.isMember(patient)
end

function Medical.canReplaceDirtyBandage(actor,assessment)
    if not U().isValidActor(actor) then return false, "invalid_actor" end
    local capability, reason = treatmentCapability(actor, actor, {
        dirtyOnly = true, visualAction = "replace_bandage",
    },assessment)
    return capability ~= nil and capability.available == true,
        reason or (capability and "ready" or "no_treatable_wound"), capability
end

function Medical.quietCareAvailable(actor,assessment)
    if not U().isValidActor(actor) then return false,"invalid_actor" end
    local capability,reason=treatmentCapability(actor,actor,{
        dirtyOnly=true,visualAction="replace_bandage",
    },assessment,false,true)
    return capability~=nil and capability.available==true,
        reason or (capability and "ready" or "no_treatable_wound")
end

-- patient -> { helper, untilAt }. Session-only; a lapsed lease is simply
-- retaken, so a helper that dies, is interrupted or wanders off never leaves a
-- casualty permanently spoken for.
local patientClaims = setmetatable({}, { __mode = "k" })

local function patientClaimLease()
    return math.max(2000, U().config("medicalTreatmentClaimMs"))
end

-- Who currently holds this patient, if anybody, and whether the hold is live.
function Medical.treatmentHolder(patient, now)
    if patient == nil then return nil end
    local claim = patientClaims[patient]
    if type(claim) ~= "table" then return nil end
    now = tonumber(now) or U().nowMs()
    if now >= (tonumber(claim.untilAt) or 0) then
        patientClaims[patient] = nil
        return nil
    end
    if claim.campVisit and SC.MedicalVisits and type(SC.MedicalVisits.isClaimValid)=="function" then
        local okay,valid=pcall(SC.MedicalVisits.isClaimValid,claim.helper,patient,claim.careKey)
        if not okay or valid~=true then patientClaims[patient]=nil;return nil end
    end
    if not U().isValidActor(claim.helper) then
        patientClaims[patient] = nil
        return nil
    end
    return claim.helper
end

-- True when this helper may work on this patient: either nobody holds them, or
-- the holder is this helper renewing its own turn.
function Medical.claimPatient(helper, patient, now, scope)
    if helper == nil or patient == nil then return false end
    if scope and scope.campVisit then
        local pending=SC.MedicalMaintenance and SC.MedicalMaintenance.pending(patient)
        local valid=Medical.careContextValid(helper,patient,scope,pending and "recovery" or scope.phase and "approach" or "selection")
        if not valid then return false end
    end
    now = tonumber(now) or U().nowMs()
    local holder = Medical.treatmentHolder(patient, now)
    if holder ~= nil and holder ~= helper
        and not (helper == patient and Medical.selfCareTakesOver(patient, holder)) then
        return false
    end
    patientClaims[patient] = { helper = helper, untilAt = now + patientClaimLease(),
        campVisit=scope and scope.campVisit==true,careKey=scope and scope.careKey }
    return true
end

-- May this helper work on this casualty? True when nobody holds them, or the
-- holder is this helper carrying on. Shared so every selector agrees.
-- Can this helper actually put a hand on this patient right now? Proximity
-- alone let a dressing start through a closed door -- the contact shortcut runs
-- before routing, so two characters either side of a wall read as close enough
-- -- and nothing rechecked it afterwards, so a patient who walked away still
-- had the bandage applied and the item consumed.
function Medical.inContact(helper, patient)
    local utility = U()
    if helper == nil or patient == nil then return false, "invalid_pair" end
    if helper == patient then return true, "self" end
    if not utility.isValidActor(helper) or not utility.isValidActor(patient) then
        return false, "invalid_actor"
    end
    if not utility.sameFloor(helper, patient) then return false, "different_floor" end
    local range = utility.config("medicalRange")
    if utility.distance(helper, patient) > range then return false, "out_of_range" end
    local from, to = utility.squareOf(helper), utility.squareOf(patient)
    if from ~= nil and to ~= nil and from ~= to
        and utility.edgeBlocked(from, to) then
        return false, "boundary_blocked"
    end
    return true, "contact"
end

function Medical.treatmentAvailable(helper, patient, now)
    if patient == nil then return false end
    if helper ~= nil and patient == helper then return true end
    local holder = Medical.treatmentHolder(patient, now)
    return holder == nil or holder == helper
end

function Medical.releasePatient(helper, patient)
    if patient ~= nil then
        local claim = patientClaims[patient]
        if type(claim) == "table" and (helper == nil or claim.helper == helper) then
            patientClaims[patient] = nil
        end
        return
    end
    if helper == nil then return end
    for held, claim in pairs(patientClaims) do
        if type(claim) == "table" and claim.helper == helper then patientClaims[held] = nil end
    end
end

local function beginTreatmentState(helper, patient, capability)
    local wound = capability.wound
    local action = capability.medicineKind and (helper~=patient and "give_medicine" or capability.medicineKind)
        or capability.maintenanceKind and capability.maintenanceKind ~= "redress" and capability.maintenanceKind
        or capability.splintOnly and "apply_splint"
        or capability.dirtyOnly and "replace_dirty_bandage" or "treat_wound"
    local targetKey = tostring(U().idOf(patient) or "patient") .. ":"
        .. (capability.wholeBody and "whole" or tostring(wound.index))
    local service = supervisor()
    local priority = service and (wound and wound.bleeding and service.Priority.COMBAT_RESCUE
        or service.Priority.NEEDS) or nil
    local state = {
        phase = "selected", patient = patient, woundIndex = wound and wound.index,
        woundName = wound and wound.name, dirtyOnly = capability.dirtyOnly == true,
        splintOnly = capability.splintOnly == true,
        maintenanceKind = capability.maintenanceKind,
        medicineKind = capability.medicineKind, medicinePlan = capability.medicinePlan,
        medicineContext = capability.medicineContext, wholeBody = capability.wholeBody,
        returnOnly = capability.returnOnly == true,
        procedurePlan = capability.procedurePlan, poultice = capability.poultice,
        careKind = capability.careKind, careKey = capability.careKey,
        campVisit = capability.campVisit, validateContext = capability.validateContext,
        recovery = capability.recovery,
        emergency = wound and wound.bleeding == true,
        inventory = capability.inventory, bandage = capability.bandage,
        emergencyCandidate = capability.emergencyCandidate,
        visualAction = capability.visualAction,
        targetKey = targetKey,
        supervisorAction = action, supervisorPriority = priority,
    }
    if service then
        local priorRetry = capability.available == true
            and service.retryStatusAny(helper, action, targetKey) or nil
        if priorRetry and priorRetry.category == "resources"
            and type(service.resetRetry) == "function" then
            service.resetRetry(helper, "medical_resources_available", action, targetKey)
        end
        local token, reason, retry = service.begin(helper, {
            owner = "medical", action = action, targetKey = targetKey,
            targetLabel = tostring(U().nameOf(patient)) .. (wound and " " .. tostring(wound.name) or " medicine"),
            priority = priority,
            interruptible = true, requiresVisual = false,
            -- With supplies present a repeatedly-failing treatment (e.g. a rip that
            -- never completes) previously had no retry cooldown, so it re-attempted
            -- every tick and locked the companion in a "trying to rip, never doing
            -- it" loop. Give it a bounded backoff so it gives up and clears instead
            -- of looping; the resources category still resets when supplies return.
            retryCategory = capability.available and "treatment" or "resources",
            allowedActions = {
                move_to_treat = true, kneel_treat = true, replace_bandage = true,
                rip_clothing_for_bandage = true, apply_splint = true,
            },
            onCancel = function(_, cancelReason)
                return releaseTreatmentResources(helper, state,
                    cancelReason or "medical_cancelled")
            end,
            metadata = { woundIndex = wound and wound.index, wholeBody=capability.wholeBody,dirtyOnly = capability.dirtyOnly == true },
        })
        if not token then
            if service.containsDeferredStatus and service.containsDeferredStatus(reason) then
                -- Urgent survival work was dispatched for this actor during begin(); the
        -- companion is committed to it this cycle.  That is the urgent succeeding,
        -- not this action failing, so report a deferral the decision layer can
        -- recognise instead of a refusal that would cool the target down.
                return nil, "deferred:" .. tostring(reason)
            end
            return nil, reason or "medical_owner_rejected", retry
        end
        state.supervisorToken = token
        if capability.available ~= true then
            service.fail(token, capability.dirtyOnly and "no_clean_bandage" or "no_supplies", {
                woundIndex = wound and wound.index,
            })
            return nil, capability.dirtyOnly and "no_clean_bandage" or "no_bandage"
        end
        local resources=capability.resources or {capability.bandage
            or capability.emergencyCandidate and capability.emergencyCandidate.clothing}
        for _,resource in ipairs(resources) do
            local reserved,reserveReason=service.reserve(token,resource,"medical_supply")
            if reserved~=true then service.fail(token,reserveReason or "reservation_lost");return nil,reserveReason or "reservation_lost" end
        end
    elseif capability.available ~= true then
        return nil, capability.dirtyOnly and "no_clean_bandage" or "no_bandage"
    end
    treatmentState[helper] = state
    return state, "selected"
end

continueTreatmentApproach = function(helper, state, runtime)
    local utility = U()
    if not Medical.sameCareGroup(helper, state.patient) then
        return clearTreatment(helper, state, "different_expedition_group")
    end
    local pending=SC.MedicalMaintenance and SC.MedicalMaintenance.pending(state.patient)
    if not utility.isValidActor(state.patient) and not (pending and not pending.redress) then
        return clearTreatment(helper, state, "invalid_target")
    end
    if Medical.playerSelfCareActive(state.patient) then
        return clearTreatment(helper, state, "player_self_care_started")
    end
    local rootRuntime = utility.actorState(helper, runtime)
    state.runtime = rootRuntime
    local contextOkay,contextReason=Medical.careContextValid(helper,state.patient,state,state.removalCommitted and "recovery" or "approach")
    if not contextOkay then return clearTreatment(helper,state,contextReason or "medical_visit_invalid") end
    local snapshot = rootRuntime.senses and rootRuntime.senses.current or rootRuntime.snapshot
    if state.returnOnly and pending and not pending.redress then return finishTreatment(helper,state) end
    -- Self-treatment holds to the stricter semi-safe bar so a threat closing back
    -- in preempts a mid-combat self-bandage; rescuing another still uses the
    -- rescue viability bar.
    local selfTreatment = state.patient == helper
    local stillViable
    if state.maintenanceKind or state.medicineKind then stillViable = Medical.electiveSafe(helper,state.patient,rootRuntime,state.campVisit)
    elseif selfTreatment then stillViable = bandageSemiSafe(helper, snapshot)
    else stillViable = rescueViable(helper, snapshot) end
    if not stillViable then
        return Medical.cancel(helper, "danger_preempted")
    end
    -- Bound the approach: if the helper can never settle within medical range (an
    -- unreachable or position-unavailable patient makes the distance read math.huge),
    -- the treatment would otherwise navigate forever, returning "arrived" every tick
    -- (observed in the sandbox as arrived x529). Give up after a budget so it clears
    -- instead of looping.
    if state.phase == "approaching" and state.approachStartedAt
        and utility.nowMs() - state.approachStartedAt
            > (utility.config("medicalApproachTimeoutMs")) then
        return clearTreatment(helper, state, "approach_timeout")
    end
    local distance = utility.distance(helper, state.patient)
    if distance + 0.35 < (state.bestApproachDistance or math.huge) then
        state.bestApproachDistance = distance
        state.lastApproachProgressAt = utility.nowMs()
    elseif state.phase == "approaching" and state.patient ~= helper
        and state.lastApproachProgressAt
        and utility.nowMs() - state.lastApproachProgressAt > 3000 then
        local player = travelLeader(helper)
        local commands = SC.Commands and SC.Commands.peek
            and SC.Commands.peek(helper) or nil
        if commands and (commands.order == "follow" or commands.order == "regroup")
            and player and SC.Positioning
            and SC.Positioning.playerMoveMode(player) == "jog" then
            return clearTreatment(helper, state, "approach_stalled")
        end
    end
    if Medical.inContact(helper, state.patient) then
        utility.stop(helper)
        local settled, settleReason = supervisedTransition(state, "settling", {
            patientId = U().idOf(state.patient),
        })
        if settled ~= true then return clearTreatment(helper, state,
            settleReason or "settle_rejected") end
        if state.emergencyCandidate then
            if supportsVisualLifecycle() then return startRipAnimation(helper, state) end
            local accepted = utility.move(helper, "walk", {
                action = "rip_clothing_for_bandage",
                item = state.emergencyCandidate.clothing,
                emergency = state.emergency,
                supervisorToken = state.supervisorToken,
            })
            if not accepted then return clearTreatment(helper, state, "rip_action_rejected") end
            local finished, finishReason = finishEmergencyRip(helper, state, false)
            if finished ~= true then return false, finishReason end
        end
        if state.poultice or supportsVisualLifecycle() then return startBandageAnimation(helper, state) end
        return immediateTreatment(helper, state.patient, Medical.assess(state.patient),
            treatmentWound(Medical.assess(state.patient), state), state.bandage,
            state.inventory, state.emergencyTransaction, state.visualAction, state)
    end
    local navigation = SC.Navigation
    if type(navigation) ~= "table" or type(navigation.requestAny) ~= "function" then
        return clearTreatment(helper, state, "navigation_unavailable")
    end
    local targets, arrival = treatmentTargets(helper, state.patient, navigation, snapshot)
    if #targets == 0 then return clearTreatment(helper, state, "no_interaction_point") end
    local transitioned, transitionReason = supervisedTransition(state, "approaching", {
        patientId = U().idOf(state.patient), candidates = #targets,
    })
    if transitioned ~= true then return clearTreatment(helper, state,
        transitionReason or "approach_rejected") end
    state.phase = "approaching"
    state.approachStartedAt = state.approachStartedAt or utility.nowMs()
    local ok, status = navigation.requestAny(helper, targets, "walk", {
        action = "move_to_treat", patient = state.patient, snapshot = snapshot,
        arrivalDistance = arrival, supervisorToken = state.supervisorToken,
        movingTarget = true,
    })
    if not ok then return clearTreatment(helper, state, status or "route_failed") end
    supervisedProgress(state, "approach:" .. tostring(status), {
        status = status, patientId = U().idOf(state.patient),
    })
    return true, status or "approaching_patient"
end

function Medical.treat(helper, patient, runtime, options)
    local utility = U()
    local pending=SC.MedicalMaintenance and SC.MedicalMaintenance.pending(patient)
    if not utility.isValidActor(helper) or not utility.isValidActor(patient) and not (pending and not pending.redress) then return false, "invalid_patient" end
    if not Medical.sameCareGroup(helper, patient) then return false, "different_expedition_group" end
    local active = treatmentState[helper]
    options=type(options)=="table" and options or {}
    if active and options.careKey and (active.patient~=patient or active.careKey~=options.careKey) then return false,"medical_helper_busy" end
    local stage=(active and active.removalCommitted or pending~=nil) and "recovery" or active and "approach" or "selection"
    local contextOkay,contextReason=Medical.careContextValid(helper,patient,active or options,stage)
    if not contextOkay then
        if active and active.patient==patient then Medical.cancel(helper,contextReason or "medical_visit_invalid") end
        return false,contextReason or "medical_visit_invalid"
    end
    -- Decision can delegate directly to treat() without running Medical.update.
    -- Recheck the active patient here so an approach started beside a moving
    -- squad is released as soon as that squad outruns the medic.
    local localPlayer = travelLeader(helper)
    local rescuePatient = active and active.patient or patient
    if rescuePatient ~= helper
        and not Medical.travelRescueEligible(helper, rescuePatient, localPlayer) then
        if active then Medical.cancel(helper, "travel_rescue_deferred") end
        return false, "travel_rescue_deferred"
    end
    if active then
        if Medical.playerSelfCareActive(active.patient) then
            Medical.cancel(helper, "player_self_care_started")
            return false, "player_self_care_started"
        end
        -- Renewal can fail: the lease lapsed and another helper took the
        -- casualty. Carrying on regardless meant two helpers advancing one
        -- treatment, so stop this one and leave the new holder's claim alone.
        if not Medical.claimPatient(helper, active.patient, utility.nowMs(), active) then
            -- Cancel only this helper's own work. releasePatient is deliberately
            -- not called with the patient: the new holder's claim is theirs.
            Medical.cancel(helper, "patient_taken_over")
            return false, "patient_taken_over"
        end
        return advanceTreatment(helper, active, runtime)
    end
    if Medical.playerSelfCareActive(patient) then
        return false, "player_self_care_started"
    end
    if helper ~= patient and not Medical.rescueRouteReady(helper, patient) then
        return false, "rescue_route_cooldown"
    end
    options = type(options) == "table" and options or {}
    local capability, capabilityReason = treatmentCapability(helper, patient, options, nil, true)
    if not capability then return false, capabilityReason or "no_treatable_wound" end
    local rootRuntime = utility.actorState(helper, runtime)
    local snapshot = rootRuntime.senses and rootRuntime.senses.current or rootRuntime.snapshot
    if (capability.maintenanceKind or capability.medicineKind) and not Medical.electiveSafe(helper,patient,rootRuntime,capability.campVisit) then
        return false, "danger_preempted"
    end
    if not rescueViable(helper, snapshot) then return false, "unsafe_rescue" end
    -- Somebody is already seeing to them. One pair of hands is enough, and the
    -- rest of the group has its own work.
    if not Medical.claimPatient(helper, patient, utility.nowMs(), capability) then
        return false, "patient_already_treated"
    end
    local state, stateReason = beginTreatmentState(helper, patient, capability)
    if not state then
        Medical.releasePatient(helper, patient)
        return false, stateReason or capabilityReason or "medical_owner_rejected"
    end
    return continueTreatmentApproach(helper, state, rootRuntime)
end

-- Player-initiated care: the local player treats a companion's wound with a
-- bandage from the player's own inventory. Preflight validates a treatable wound,
-- an available bandage, and range without changing any state, so the context menu
-- can gate the option and a timed action can re-check on completion. Returns
-- (ok, reason, context) where context carries the resolved wound/bandage.
function Medical.playerBandagePreflight(companion, player)
    local utility = U()
    if not utility.isValidActor(companion) then return false, "invalid_companion" end
    if not utility.isValidActor(player) then return false, "invalid_player" end
    local assessment = Medical.assess(companion)
    if not Medical.isLivingPatient(companion, assessment) then return false, "invalid_companion" end
    local wound = chooseWound(assessment, true, companion)
    if not wound then return false, "no_treatable_wound" end
    local bandage, inventory = findBandage(player,
        wound.bleeding == true and wound.bandaged ~= true)
    if not bandage then return false, "no_bandage" end
    local range = utility.config("medicalPlayerBandageRange")
    if utility.distance(player, companion) > range then return false, "out_of_range" end
    return true, "ready", {
        assessment = assessment, wound = wound, bandage = bandage, inventory = inventory,
    }
end

-- Commit the player's bandage onto the companion's wound. Re-runs the preflight so
-- a timed action that started while valid still refuses if the wound was already
-- treated, the bandage was consumed, or the player walked away; then applies the
-- same transactional, verified bandage the companion's own care uses, consuming
-- the item from the player's inventory.
function Medical.applyPlayerBandage(companion, player)
    if SC.PlayerCare and SC.PlayerCare.queueBandage then
        return SC.PlayerCare.queueBandage(player, companion)
    end
    if SC.NativeMedicalActions and SC.NativeMedicalActions.startFirstAid then
        return false, "player_care_unavailable"
    end
    local ok, reason, context = Medical.playerBandagePreflight(companion, player)
    if not ok then return false, reason end
    local applied, applyReason = commitBandage(companion, context.assessment, context.wound,
        context.bandage, context.inventory, nil, player)
    if not applied then return false, applyReason or "bandage_failed" end
    if SC.Diary and type(SC.Diary.noteBandage) == "function" then
        pcall(SC.Diary.noteBandage, player, companion, player, context.wound.name, {
            bleeding = context.wound.bleeding == true,
        })
    end
    return true, "bandaged"
end

function Medical.noteReceivingCare(companion, player, current)
    if companion == nil then return false end
    current = tonumber(current) or U().nowMs()
    receivingCare[companion] = {
        player = player,
        untilAt = current + (U().config("medicalReceivingCareHoldMs")),
    }
    return true
end

function Medical.clearReceivingCare(companion)
    if companion ~= nil then receivingCare[companion] = nil end
end

function Medical.isReceivingCare(actor, current)
    local entry = actor and receivingCare[actor] or nil
    if not entry then return false end
    current = tonumber(current) or U().nowMs()
    if current > (tonumber(entry.untilAt) or 0) then
        receivingCare[actor] = nil
        return false
    end
    return true
end

-- Why this companion cannot dress its own wound right now, or nil when it can
-- (it carries a bandage, or clothing it can tear into one).
function Medical.selfCareBlocker(actor)
    if not U().isValidActor(actor) then return "invalid_actor" end
    local ready, reason = Medical.canTreatPatient(actor, actor)
    if ready then return nil end
    return reason or "no_bandage"
end

local HELP_LINES = {
    common = {
        "I'm bleeding and I've got nothing to wrap it with!",
        "I need a bandage. Anything clean. Now would be good.",
        "I'm hit and I'm leaking. Got a bandage?",
        "Somebody patch me up before I paint the floor.",
    },
    brave = { "Just a scratch. A big, bleeding scratch. Bandage?" },
    cautious = { "I'm losing blood. A bandage, please, before it gets worse." },
    caring = { "I hate asking, but I need a bandage. I'm bleeding." },
    practical = { "Bleeding, no dressing. I need a bandage or a clean rag." },
    stressed = { "I'm bleeding out here! Bandage! Please!" },
}

-- A bleeding companion that cannot treat itself asks the player for a bandage,
-- at most once per cooldown.
function Medical.requestHelp(actor, player, current)
    if not U().isValidActor(actor) then return false, "invalid_actor" end
    current = tonumber(current) or U().nowMs()
    if current - (helpRequestedAt[actor] or -math.huge)
        < (U().config("medicalHelpRequestCooldownMs")) then
        return false, "help_request_cooldown"
    end
    helpRequestedAt[actor] = current
    local assessment = Medical.assess(actor)
    U().diagnostic("medical", actor, "action=seek_care bleeding="
        .. tostring(assessment.bleedingCount or 0)
        .. " health=" .. tostring(math.floor(tonumber(assessment.health) or 0))
        .. " selfCare=" .. tostring(Medical.selfCareBlocker(actor) or "able"))
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        pcall(SC.Dialogue.say, actor, "medical.need_bandage", HELP_LINES)
    end
    return true, "help_requested"
end

-- Deferred context for critical-health and death diagnostics.
function Medical.healthSummary(actor, assessment)
    local utility, fields = U(), {}
    local function field(key, value)
        fields[#fields + 1] = key .. "=" .. (value == nil and "unknown" or tostring(value))
    end
    field("name", utility.nameOf(actor))
    for _, name in ipairs({ "HUNGER", "THIRST", "FOOD_SICKNESS", "SICKNESS", "POISON", "TEMPERATURE" }) do
        field(string.lower(name), utility.characterStatValue(actor, name, nil))
    end
    local square = utility.squareOf(actor)
    local building = select(1, utility.call(square, "getBuilding"))
    field("buildingToxic", select(1, utility.call(building, "isToxic")))
    field("onFire", select(1, utility.call(actor, "isOnFire")))
    local body = assessment and assessment.bodyDamage or bodyDamage(actor)
    field("corpseSicknessRate", select(1, utility.call(body, "GetBaseCorpseSickness")))
    local x, y, z = utility.position(actor)
    field("position", x and (tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z)))
    local record = ownedRecord(actor)
    local runtime = record and record.runtime
    field("decision", runtime and runtime.decision and runtime.decision.current)
    local episode = SC.Autonomy and SC.Autonomy.episodeStatus and SC.Autonomy.episodeStatus(actor)
    field("episode", episode and episode.kind)
    field("episodeStage", episode and episode.stage)
    local events = nativeDamage[actor]
    local damage = {}
    for _, event in ipairs(events or {}) do
        damage[#damage + 1] = event.reason .. ":" .. tostring(event.amount)
            .. "/" .. tostring(event.count) .. "@sample:" .. tostring(event.sampledAt or "unknown")
    end
    field("recentNativeDamage", #damage > 0 and table.concat(damage, ",") or nil)
    return table.concat(fields, " ")
end

noteHealthAssessment = function(actor, assessment)
    if not ownedRecord(actor) then return end
    local sample = healthSamples[actor]
    if not sample then sample = {}; healthSamples[actor] = sample end
    sample.at = U().nowMs()
    if assessment.health >= 75 then sample.warned = nil end
    if assessment.health > 0 and assessment.health < 70 and not sample.warned then
        sample.warned = true
        print("[LivingFellows/health-decline] actor=" .. tostring(SC.Registry.idOf(actor))
            .. " health=" .. tostring(assessment.health) .. " " .. Medical.healthSummary(actor, assessment))
    end
end

-- One line describing a companion's body at death, for the log.
function Medical.deathSummary(actor)
    local assessment = Medical.assess(actor)
    local parts = {}
    for index, wound in ipairs(assessment.wounds or {}) do
        if index > 6 then break end
        local tags = {}
        if wound.bleeding then tags[#tags + 1] = "bleeding" end
        if wound.bitten then tags[#tags + 1] = "bite" end
        if wound.deepWound then tags[#tags + 1] = "deep" end
        if wound.scratched then tags[#tags + 1] = "scratch" end
        if wound.cut then tags[#tags + 1] = "cut" end
        if wound.lodged then tags[#tags + 1] = "lodged" end
        if wound.fractured then tags[#tags + 1] = "fracture" end
        if wound.burned then tags[#tags + 1] = "burn" end
        if wound.infected then tags[#tags + 1] = "infected" end
        if wound.bandaged then
            tags[#tags + 1] = wound.dirtyBandage and "dirty_bandage" or "bandaged"
        end
        parts[#parts + 1] = tostring(wound.name) .. ":" .. table.concat(tags, "+")
    end
    return "died health=" .. tostring(math.floor(tonumber(assessment.health) or 0))
        .. " bleeding=" .. tostring(assessment.bleedingCount or 0)
        .. " bites=" .. tostring(assessment.bites or 0)
        .. " knox=" .. tostring(assessment.knoxInfected == true)
        .. " infection=" .. tostring(math.floor(tonumber(assessment.infectionLevel) or 0))
        .. " wounds=" .. (#parts > 0 and table.concat(parts, ",") or "none")
        .. " " .. Medical.healthSummary(actor, assessment)
end

local function leaveDowned(actor, runtime)
    local utility = U()
    if not utility.move(actor, "walk", { action = "recover_from_downed", immobile = false }) then
        return false, "recovery_action_rejected"
    end
    downed[actor] = nil
    if type(runtime) == "table" then
        runtime.downed = nil
        runtime.needsRescue = nil
    end
    return true, "recovered"
end

function Medical.isDowned(actor)
    return actor ~= nil and downed[actor] ~= nil
end

local function rescueCandidate(actor, player, snapshot)
    local utility = U()
    local best, bestScore
    local commands = SC.Commands and SC.Commands.peek and SC.Commands.peek(actor)
    local care = commands and commands.care or nil
    local avoidPlayer = type(care) == "table"
        and ((tonumber(care.playerStrikes) or 0) >= 2
            or care.playerCeasefire == true or care.playerHostile == true)
    local function consider(candidate, relationship)
        if not candidate or candidate == actor or not utility.isValidActor(candidate) then return end
        if not Medical.sameCareGroup(actor, candidate) then return end
        if not Medical.travelRescueEligible(actor, candidate, player)
            or not Medical.rescueRouteReady(actor, candidate) then return end
        if candidate == player and avoidPlayer then return end
        if Medical.playerSelfCareActive(candidate) then return end
        if relationship ~= nil and SC.Factions
            and type(SC.Factions.areAlliesBetween) == "function" then
            local ok, allied = pcall(SC.Factions.areAlliesBetween,
                actor, candidate, player)
            if not ok or allied ~= true then return end
        end
        -- Somebody else is already seeing to them. Ranking them anyway meant
        -- the most urgent casualty was chosen, refused as already treated, and
        -- chosen again next pass -- while a second wounded companion nobody had
        -- claimed was never considered at all.
        if not Medical.treatmentAvailable(actor, candidate) then return end
        -- Candidate ranking is a decision read. Treatment rechecks the native
        -- body before choosing and verifying a wound.
        local assessment = Medical.assessCached(candidate, nil, 100)
        if not Medical.hasActionableNeed(candidate, assessment, false)
            and (tonumber(assessment.openWounds) or 0) == 0 then return end
        local splintCount = assessment.needsSplint and Medical.hasSplint(actor)
            and (tonumber(assessment.unsplintedFractures) or 1) or 0
        if (tonumber(assessment.bleedingCount) or 0) == 0
            and splintCount == 0
            and (tonumber(assessment.openWounds) or 0) == 0
            and not (assessment.critical and assessment.needsBandageChange)
            then return end
        local score = (assessment.downed and 80 or 0)
            + assessment.bleedingCount * 25
            + (assessment.openWounds or 0) * 14
            + splintCount * 28
            + math.max(0, 50 - assessment.health)
            - utility.distance(actor, candidate) * 2
        if not bestScore or score > bestScore then best, bestScore = candidate, score end
    end
    consider(player)
    if snapshot and type(snapshot.allies) == "table" then
        for _, ally in ipairs(snapshot.allies) do
            consider(ally.actor, ally.relationship)
        end
    end
    return best
end

-- A companion's own claimed controller is the authority for this short hold.
-- Player care and camp visit holds keep their existing separate lifecycles.
function Medical.isCompanionCareHeld(patient,runtime,assessment,current)
    if not U().isCompanion(patient) or Medical.playerSelfCareActive(patient) then return false end
    assessment=assessment or Medical.assess(patient)
    if not Medical.isLivingPatient(patient,assessment) or assessment.needsBandage then return false end
    local helper=Medical.treatmentHolder(patient,current)
    local state=helper and treatmentState[helper]
    if not helper or helper==patient or not state or state.patient~=patient or state.campVisit then return false end
    if not state.removalCommitted and not state.recovery and Medical.assess(helper).needsBandage then return false end
    if not Medical.sameCareGroup(helper,patient) or not U().sameFloor(helper,patient)
        or U().distance(helper,patient)>3 or not Medical.travelRescueEligible(helper,patient,travelLeader(helper)) then return false end
    local service=supervisor()
    if service and (not state.supervisorToken or not service.isCurrent(state.supervisorToken)
        or state.supervisorToken.owner~="medical") then return false end
    if not Medical.electiveSafe(helper,patient,state.runtime,state.campVisit) then return false end
    if not state.removalCommitted and not state.recovery then
        local need=Medical.selectCareNeed(patient,assessment,state.medicineContext)
        if not need or need.key~=state.careKey then return false end
    end
    return true
end

function Medical.preferredStitchHelper(patient,snapshot,player,assessment)
    if SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active()
        and SC.BaseLife.isInside and SC.BaseLife.isInside(patient) then return nil end
    local need=Medical.careNeed(patient,assessment)
    if not need or need.kind~="stitch_wound" or need.pending then return nil end
    local patientLevel=U().perkLevel(patient,"Doctor",0)
    local best,bestLevel,bestDistance
    for _,ally in ipairs(type(snapshot)=="table" and snapshot.allies or {}) do
        local helper=ally.actor
        local level=helper and U().perkLevel(helper,"Doctor",0) or -1
        local runtime=helper and U().peekActorState(helper)
        local busy=SC.ActionSupervisor and SC.ActionSupervisor.current and SC.ActionSupervisor.current(helper)
        local allied=helper and (not SC.Factions or not SC.Factions.areAlliesBetween
            or SC.Factions.areAlliesBetween(helper,patient,player)==true)
        if helper and helper~=patient and U().isCompanion(helper) and allied and U().isValidActor(helper)
            and level>=patientLevel+2 and not busy and not treatmentState[helper]
            and not Medical.hasActionableNeed(helper,Medical.assess(helper),false)
            and Medical.sameCareGroup(helper,patient) and U().sameFloor(helper,patient)
            and U().distance(helper,patient)<=3 and Medical.travelRescueEligible(helper,patient,player)
            and Medical.electiveSafe(helper,patient,runtime)
            and Medical.canTreatPatient(helper,patient,{careKind=need.kind,careKey=need.key,woundIndex=need.woundIndex}) then
            local distance=U().distance(helper,patient)
            if not best or level>bestLevel or level==bestLevel and distance<bestDistance then
                best,bestLevel,bestDistance=helper,level,distance
            end
        end
    end
    return best
end

-- A resting patient can press a dressing they already carry onto a bleeding
-- wound. They never fetch one, tear clothes or splint themselves. The broken
-- leg stays a job for someone else, and so does an unrecruited patient.
local restingCareAt = setmetatable({}, { __mode = "k" })
function Medical.restingCare(actor, runtime, assessment, snapshot)
    local active = treatmentState[actor]
    if active then return Medical.treat(actor, active.patient, runtime) end
    if (tonumber(assessment and assessment.bleedingCount) or 0) <= 0 then return false, "not_bleeding" end
    local now = U().nowMs()
    if now < (restingCareAt[actor] or 0) then return false, "resting_care_waiting" end
    if not bandageSemiSafe(actor, snapshot) then return false, "unsafe_self_care" end
    restingCareAt[actor] = now + 2000
    local entry = SC.Registry.byId(U().idOf(actor))
    if not entry or not SC.Rescue.fullRecruit(entry) or not SC.Commands.patientAtRest(actor, entry) then
        return false, "patient_not_resting"
    end
    return Medical.treat(actor, actor, runtime, { careKind = "bandage", carriedOnly = true })
end

function Medical.update(actor, player, runtime)
    local utility = U()
    if not utility or not utility.isValidActor(actor) then return false, "invalid_actor" end
    local active = treatmentState[actor]
    if active and active.patient ~= actor
        and not Medical.travelRescueEligible(actor, active.patient, player) then
        Medical.cancel(actor, "travel_rescue_deferred")
        return false, "travel_rescue_deferred"
    end
    if active and Medical.playerSelfCareActive(active.patient) then
        Medical.cancel(actor, "player_self_care_started")
        return false, "player_self_care_started"
    end
    local rootRuntime = utility.actorState(actor, runtime)
    local assessment = Medical.assess(actor, rootRuntime)
    if active and active.patient~=actor and (active.procedurePlan or active.medicineKind)
        and not active.removalCommitted and not active.recovery and assessment.needsBandage then
        Medical.cancel(actor,"helper_needs_urgent_care")
        active=treatmentState[actor]
    end
    rootRuntime.medicalAssessment = assessment
    if (tonumber(assessment.health) or 0) > 35 then
        rootRuntime.nicknameCrisisKey = nil
    end

    if SC.NicknameLife and type(SC.NicknameLife.noteEvent) == "function" then
        for _, wound in ipairs(assessment.wounds or {}) do
            if wound.burned then
                pcall(SC.NicknameLife.noteEvent, actor, "burn", {
                    part = wound.name, verified = true,
                })
                break
            end
        end
        local z = tonumber((utility.call(actor, "getZ")))
        local health = tonumber(assessment.health)
        local current = utility.nowMs()
        if z and rootRuntime.nicknameLastZ
            and rootRuntime.nicknameLastZ - z >= 1.8 then
            rootRuntime.nicknameRecentDropAt = current
        end
        if rootRuntime.nicknameRecentDropAt and health
            and rootRuntime.nicknameLastHealth
            and rootRuntime.nicknameLastHealth - health >= 3
            and current - rootRuntime.nicknameRecentDropAt <= 2500 then
            pcall(SC.NicknameLife.noteEvent, actor, "fall", {
                floors = 2, survived = true,
                healthLost = rootRuntime.nicknameLastHealth - health,
            })
            rootRuntime.nicknameRecentDropAt = nil
        end
        if z then rootRuntime.nicknameLastZ = z end
        if health then rootRuntime.nicknameLastHealth = health end
    end

    if not assessment.alive or assessment.health <= 0 or assessment.terminalKnox then
        if treatmentState[actor] then Medical.cancel(actor,
            assessment.terminalKnox and "terminal_knox" or "death", true) end
        downed[actor] = nil
        rootRuntime.downed = nil
        return false, assessment.terminalKnox and "terminal_knox" or "dead"
    end

    if Medical.isReceivingCare(actor) then
        -- The player is bandaging this companion: stand still for it.
        utility.stop(actor)
        return true, "receiving_care"
    end
    if active and (active.phase == "native_first_aid" or active.firstAidRedress
        or active.nativeProcedure and active.phase == "redressing") then
        -- A stock effect can clear the need before selection runs again.
        -- Continue polling the held patient until the exact action settles.
        return Medical.treat(actor, active.patient, rootRuntime)
    end
    if (tonumber(assessment.bleedingCount) or 0) > 0 then
        local names = {}
        for _, wound in ipairs(assessment.wounds or {}) do
            if wound.bleeding and not wound.bandaged and #names < 4 then
                names[#names + 1] = tostring(wound.name)
            end
        end
        utility.diagnostic("medical", actor, "bleeding=" .. tostring(assessment.bleedingCount)
            .. " health=" .. tostring(math.floor(tonumber(assessment.health) or 0))
            .. " parts=" .. table.concat(names, ","))
    end

    -- Knox and injuries lower a companion's health but never immobilize it. Like a
    -- player, it keeps acting -- fighting, fleeing, and being bandaged -- while its
    -- health drops, and only stops when it dies at zero health or turns at terminal
    -- Knox (handled above). Recover any companion still in a legacy health-downed
    -- state so it stands back up instead of lying frozen.
    if assessment.downed then
        return leaveDowned(actor, rootRuntime)
    end

    local snapshot = rootRuntime.senses and rootRuntime.senses.current or rootRuntime.snapshot
    local treatmentFailure
    if not assessment.needsBandage and SC.MedicalVisits and type(SC.MedicalVisits.isPatientHeld)=="function"
        and SC.MedicalVisits.isPatientHeld(actor,rootRuntime,assessment,utility.nowMs()) then
        utility.stop(actor);return true,"receiving_care"
    end
    if Medical.isCompanionCareHeld(actor,rootRuntime,assessment,utility.nowMs()) then
        utility.stop(actor);return true,"receiving_care"
    end
    local selfNeedsCare = Medical.hasActionableNeed(actor, assessment, false)
    if selfNeedsCare and bandageSemiSafe(actor, snapshot) then
        local ok, reason = Medical.treat(actor, actor, rootRuntime)
        if ok then return true, reason end
        treatmentFailure = reason
    elseif selfNeedsCare then
        treatmentFailure = "unsafe_self_care"
    end

    local explicitTarget = rootRuntime.rescueTarget
    if explicitTarget and (not Medical.sameCareGroup(actor, explicitTarget)
        or not Medical.travelRescueEligible(actor, explicitTarget, player)
        or not Medical.rescueRouteReady(actor, explicitTarget)) then
        explicitTarget = nil
        rootRuntime.rescueTarget = nil
    end
    local commands = SC.Commands and SC.Commands.peek and SC.Commands.peek(actor)
    local care = commands and commands.care or nil
    if explicitTarget == player and type(care) == "table"
        and ((tonumber(care.playerStrikes) or 0) >= 2
            or care.playerCeasefire == true or care.playerHostile == true) then
        explicitTarget = nil
        rootRuntime.rescueTarget = nil
    end
    local targetAssessment = explicitTarget
        and Medical.assessCached(explicitTarget, nil, 100) or nil
    local candidate = explicitTarget and (Medical.hasActionableNeed(
        explicitTarget, targetAssessment, false)
        or (tonumber(targetAssessment.openWounds) or 0) > 0)
        and explicitTarget or rescueCandidate(actor, player, snapshot)
    if candidate and rescueViable(actor, snapshot) then
        local ok, reason = Medical.treat(actor, candidate, rootRuntime)
        if ok then return true, reason end
        treatmentFailure = treatmentFailure or reason
    elseif candidate then
        treatmentFailure = treatmentFailure or "unsafe_rescue"
    end
    -- Quiet-time wound care, also offered by the decision outside downtime:
    -- dress a wound that stopped bleeding undressed or change a soiled
    -- dressing, and carry on with one already under way.
    if ((tonumber(assessment.openWounds) or 0) > 0
            or (tonumber(assessment.dirtyBandages) or 0) > 0
            or assessment.needsMaintenance == true
            or assessment.needsProcedure == true
            or SC.MedicalMaintenance and SC.MedicalMaintenance.pending(actor) ~= nil
            or treatmentState[actor] ~= nil
            or SC.MedicalMedicines and SC.MedicalMedicines.need(actor,assessment)~=nil)
        and bandageSemiSafe(actor, snapshot) then
        local preferred=not treatmentState[actor] and Medical.preferredStitchHelper(actor,snapshot,player)
        if preferred then
            local accepted,result=Medical.treat(preferred,actor,utility.peekActorState(preferred))
            if accepted then return true,result end
        end
        local ok, reason = Medical.replaceDirtyBandage(actor)
        if ok then return true, reason end
        treatmentFailure = treatmentFailure or reason
    end
    return false, treatmentFailure or "no_medical_action"
end

function Medical.replaceDirtyBandage(actor)
    return Medical.treat(actor, actor, nil, {
        dirtyOnly = true, visualAction = "replace_bandage",
    })
end

function Medical.cancelCare(helper,patient,key,reason,force)
    local state=helper and treatmentState[helper]
    if state and state.patient==patient and state.careKey==key then return Medical.cancel(helper,reason,force) end
    return SC.MedicalMaintenance.cancelOwned(helper,patient,key)
end

function Medical.cancel(actor, reason, force)
    local state = actor and treatmentState[actor] or nil
    if not state then return true, "no_active_treatment" end
    local service = supervisor()
    if service and state.supervisorToken and service.isCurrent(state.supervisorToken) then
        return service.cancel(actor, reason or "medical_cancelled", nil, force == true)
    end
    return releaseTreatmentResources(actor, state, reason or "medical_cancelled")
end

function Medical.peek(actor)
    local state = actor and treatmentState[actor] or nil
    if not state then return nil end
    return {
        phase = state.phase, patient = state.patient, woundIndex = state.woundIndex,
        woundName = state.woundName, dirtyOnly = state.dirtyOnly,
        emergency = state.emergency, startedAt = state.startedAt,
        supervisorToken = state.supervisorToken,
        careKind=state.careKind,careKey=state.careKey,committed=state.removalCommitted==true,
        wholeBody=state.wholeBody,pending=Medical.pendingCare(state.patient)~=nil,
    }
end

function Medical.statusText(character, assessment)
    local utility = U()
    assessment = assessment or Medical.assess(character)
    if not assessment.alive then return utility.text("UI_SC_Status_Dead", "Dead") end
    if assessment.terminalKnox then return utility.text("UI_SC_Status_TerminalKnox", "Terminal Knox infection") end
    if assessment.knoxInfected then
        return utility.text("UI_SC_Status_Knox", "Knox symptoms") .. " (" .. tostring(math.floor(assessment.infectionLevel)) .. "%)"
    end
    if assessment.downed then return utility.text("UI_SC_Status_Downed", "Downed") end
    if assessment.bleedingCount > 0 then
        return utility.text("UI_SC_Status_Bleeding", "Bleeding") .. " (" .. tostring(assessment.bleedingCount) .. ")"
    end
    if assessment.woundCount > 0 then return utility.text("UI_SC_Status_Wounded", "Wounded") end
    return utility.text("UI_SC_Status_Stable", "Stable")
end

function Medical.reset(actor)
    if actor then
        return Medical.releaseActor(actor)
    else
        nativeDamage, healthSamples = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
        assessmentCache = {}
        quietSupplyMisses = setmetatable({}, { __mode = "k" })
        inventoryVersions = setmetatable({}, { __mode = "k" })
        bodyRevision = bodyRevision + 1
        treatReadiness = setmetatable({}, { __mode = "k" })
        for subject in pairs(receivingCare) do receivingCare[subject] = nil end
        for subject in pairs(helpRequestedAt) do helpRequestedAt[subject] = nil end
        local helpers = {}
        for helper in pairs(treatmentState) do helpers[#helpers + 1] = helper end
        for _, helper in ipairs(helpers) do
            local state = treatmentState[helper]
            local service = supervisor()
            if state and service and state.supervisorToken and service.isCurrent(state.supervisorToken) then
                service.cancel(helper, "medical_reset_all", nil, true)
            elseif state then
                releaseTreatmentResources(helper, state, "medical_reset_all")
            end
            if CoreLifecycle.activityEvents and state and treatmentState[helper] == state then
                FirstAid.activityEnded(helper, state)
            end
        end
        downed = setmetatable({}, { __mode = "k" })
        treatmentState = setmetatable({}, { __mode = "k" })
        treatmentSpeechAt = setmetatable({}, { __mode = "k" })
        if SC.MedicalMaintenance then SC.MedicalMaintenance.reset() end
        if SC.MedicalProcedures then SC.MedicalProcedures.reset() end
        if SC.MedicalMedicines then SC.MedicalMedicines.reset() end
    end
end

function Medical.releaseActor(actor)
    if actor == nil then return false end
    nativeDamage[actor], healthSamples[actor] = nil, nil
    Medical.invalidate(actor)
    receivingCare[actor] = nil
    helpRequestedAt[actor] = nil
    treatmentSpeechAt[actor] = nil
    local helpers = {}
    for helper, state in pairs(treatmentState) do
        if helper == actor or (state and state.patient == actor) then
            helpers[#helpers + 1] = helper
        end
    end
    for _, helper in ipairs(helpers) do
        local state = treatmentState[helper]
        local service = supervisor()
        if state and service and state.supervisorToken
            and service.isCurrent(state.supervisorToken) then
            service.cancel(helper, "medical_actor_released", nil, true)
        elseif state then
            releaseTreatmentResources(helper, state, "medical_actor_released")
        end
        local pending = treatmentState[helper]
        Medical.releasePatient(helper)
        treatmentState[helper] = nil
        if CoreLifecycle.activityEvents and pending then FirstAid.activityEnded(helper, pending) end
    end
    downed[actor] = nil
    if SC.MedicalMaintenance then SC.MedicalMaintenance.releaseActor(actor) end
    if SC.MedicalProcedures then SC.MedicalProcedures.release(actor,U().isDead(actor)) end
    if SC.MedicalMedicines then SC.MedicalMedicines.releaseActor(actor) end
    return true
end

if SC.Lifecycle then
    SC.Lifecycle.on("death-report", "medical", function(actor)
        return Medical.deathSummary(actor)
    end)
end

if SC.GameplayUtil and SC.GameplayUtil.onContainerChanged then
    SC.GameplayUtil.onContainerChanged("medical", function(container)
        local medical = SC.Medical
        if medical and type(medical.noteInventoryChanged) == "function" then
            medical.noteInventoryChanged(container)
        end
    end, 30)
end

return Medical
