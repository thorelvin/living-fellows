-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Host = SC.ApiHost
local People = {}
SC.ApiPeople13 = People

local spawnRules = {
    request = "must be a plain table of spawn fields",
    owner = "comes from the registered add-on",
    how = "must be appear or walk_in, and appear for a person with a broken leg",
    recruited = "must be a boolean",
    at = "must give a reachable, safe location near the player",
    key = "must be an unused local Name, and is required for a person with a broken leg",
    identity = "must give a gender and valid optional names, background and personality",
    ["identity.gender"] = "must be female or male",
    ["identity.forename"] = "must be a valid Label",
    ["identity.surname"] = "must be a valid Label",
    ["identity.background"] = "must be a Living Fellows background ID",
    ["identity.personality"] = "must be brave, caring, cautious or practical",
    appearance = "must contain supported native appearance values",
    ["appearance.bodyVisuals"] = "must list up to eight different item types, each with its own ClothingItem",
    health = "must be between 25 and 100",
    needs = "must contain hunger, thirst, fatigue or stress between 0 and 1",
    skills = "must contain exact native perk IDs with whole levels from 0 to 5",
    kit = "must contain up to 20 exact item types in a dense list",
    weapon = "must give an exact weapon type and optional ranged loadout",
    ["weapon.type"] = "must be an exact weapon item type",
    ["weapon.loaded"] = "must be a boolean for a ranged weapon",
    ["weapon.ammo"] = "must be a whole number of reserve rounds from 0 to 60 for a ranged weapon",
    stayGameHours = "must give a stranger a stay from 1 to 72 game hours",
    canRecruit = "must be a function on a stranger request",
    greeting = "must be one of the add-on's registered dialogue topics on a stranger request",
    refusal = "must be one of the add-on's registered dialogue topics on a stranger request",
    relationship = "must give trust, bond or both as whole numbers from 0 to 50",
    clear = "must be a number of meters from 1 to 30",
    modData = "must be a table of up to 16 named values: text, numbers, true or false, or small tables of them. Names starting with LF_ or SC_ are taken",
    legWound = "must be a table with leg and kind",
    ["legWound.leg"] = "must be left or right",
    ["legWound.kind"] = "must be cut, or broken for a recruited person",
    limp = "must be left or right",
}

local function active(record, surface)
    return Host.isActive(record) and not Host.disabledReason(record, surface)
end

local function recruitmentCallback(record, callback)
    return function(id)
        if not active(record, "people") then return false end
        return callback({ person = id })
    end
end

local function fieldFailure(record, refused, reason, path, rule)
    if not path then return refused, reason end
    return Host.fieldFailure(record.id, refused, reason, path, rule)
end

-- The rule for a spawn field's path (also an add-on group member's,
-- SCAddonGroups).
function People.spawnRule(path)
    local root = path and path:match("^[^%.%[]+")
    return path and (spawnRules[path] or spawnRules[(path:gsub("%[%d+%]$", ""))] or root and spawnRules[root]) or nil
end

local function spawnFailure(record, reason, path, value)
    local rule = People.spawnRule(path)
    local visual = path and tonumber(path:match("^appearance%.bodyVisuals%[(%d+)%]$"))
    if visual and SC.PeopleSetup then rule = SC.PeopleSetup.visualRule(value.appearance.bodyVisuals, visual) or rule end
    if path == "at.x" or path == "at.y" then rule = "must be a finite map coordinate"
    elseif path == "at.z" then rule = "must be a finite, whole map level" end
    return fieldFailure(record, nil, reason, path, rule or "is not a supported spawn field")
end

function People.spawn(record, value)
    if not active(record, "people") or not SC.People then return nil, "api_unavailable" end
    if type(value) ~= "table" or getmetatable(value) ~= nil then
        return spawnFailure(record, "spawn_invalid", "request")
    end
    if value.owner ~= nil then return spawnFailure(record, "spawn_invalid", "owner") end
    local request = { owner = record.id }
    for field, entry in pairs(value) do request[field] = entry end
    for _, option in ipairs({ "greeting", "refusal" }) do
        local topic = value[option]
        if topic ~= nil and (type(topic) ~= "string" or not record.voiceOwned or not record.voiceOwned[topic]) then
            return spawnFailure(record, "spawn_invalid", option)
        end
    end
    if type(value.canRecruit) == "function" then
        request.canRecruit = recruitmentCallback(record, value.canRecruit)
    end
    local handle, reason, path = SC.People.spawn(request, nil, true, record.id)
    if handle then return handle end
    return spawnFailure(record, reason, path, value)
end

function People.setLimp(record, id, side)
    if not active(record, "people") or not SC.AddonBody then return nil, "api_unavailable" end
    local accepted, reason = SC.AddonBody.setLimp(record.id, id, side)
    if accepted then return true end
    if reason == "limp_invalid" then
        return fieldFailure(record, nil, reason, "side", "must be left, right or none")
    end
    return nil, reason
end

function People.spawnStatus(record, handle)
    if not active(record, "people") or not SC.People then return "failed", "api_unavailable" end
    local status, detail = SC.People.spawnStatus(handle, record.id)
    if detail == "spawn_not_found" and not record.spawnStatusRefusalReported then
        record.spawnStatusRefusalReported = true
        Host.fieldFailure(record.id, "failed", detail, "handle", "must identify a retained request from this add-on")
    end
    return status, detail
end

local startupRecruitment = {}
local startupProviderBound

local function registeredRecruitment(person)
    local callbacks = startupRecruitment[person.source]
    local callback = callbacks and callbacks[person.key]
    if callback and SC.People.recruitmentCandidate(person.source, person.key) == person.id then
        return callback
    end
end

Host.bindAtSeal("people", function(record)
    local pending = record.startupRecruitment
    if pending then
        local callbacks = {}
        for key, callback in pairs(pending.callbacks) do
            callbacks[key] = recruitmentCallback(record, callback)
        end
        startupRecruitment[record.id] = callbacks
        record.startupRecruitment = nil
    end
    if not startupProviderBound and SC.PeopleStrangers then
        SC.PeopleStrangers.bindStartupRecruitment(registeredRecruitment)
        startupProviderBound = true
    end
    return true
end)

function People.setCanRecruit(record, key, callback)
    local arrivals, strangers = SC.People, SC.PeopleStrangers
    if not active(record, "people") or not arrivals or not strangers then return false, "api_unavailable" end
    local id = arrivals.recruitmentCandidate(record.id, key)
    if not id then
        return fieldFailure(record, false, "person_not_found", "key",
            "must identify this add-on's current or pending guarded stranger")
    end
    if strangers.bindCurrentRecruitment(id, record.id, key, recruitmentCallback(record, callback)) then
        return true
    end
    return fieldFailure(record, false, "person_unavailable", "key",
        "names a stranger that is mid-check, leaving or gone")
end

function People.find(record, key)
    if active(record, "people") and SC.People then return SC.People.find(record.id, key) end
end

-- Read the marked native leg without running the movement controller.
-- Assistance changes what someone is doing, not what the leg can support.
local function startingInjury(owner, id)
    local entry = SC.Registry.byId(id)
    if not entry or entry.source ~= owner or not entry.recruited
        or (entry.rescueLeg ~= "right" and entry.rescueLeg ~= "left")
        or not entry.key or SC.People.find(owner, entry.key) ~= id then return nil end
    local actor = entry.actor
    if not actor or not SC.Registry.isActive(actor, id) or not SC.Actor.isCompanion(actor)
        or not SC.Actor.validateNative(actor, true) or actor:isDead() or not actor:getCurrentSquare() then return nil end
    local right = entry.rescueLeg == "right"
    local name = right and "LowerLeg_R" or "LowerLeg_L"
    local part = actor:getBodyDamage():getBodyPart(right and BodyPartType.LowerLeg_R or BodyPartType.LowerLeg_L)
    if not part or tostring(part:getType()) ~= name then return nil end
    local time, splint, factor = part:getFractureTime(), part:isSplint(), part:getSplintFactor()
    if not SC.StableValue.isFinite(time) or time <= 0 or type(splint) ~= "boolean"
        or not SC.StableValue.isFinite(factor) then return nil end
    local support = splint and math.max(0, factor) or 0
    return { part = name, fractureTime = time, splinted = splint, splintFactor = support,
        mobility = support > 0 and "assisted" or "down" }
end

function People.get(record, id)
    if not active(record, "people") or not Host.views then return nil end
    local person = Host.views.readPerson(id)
    if person and person.recruited and person.source == record.id and person.x ~= nil then
        local read, injury = pcall(startingInjury, record.id, id)
        if read then person.injury = injury end
        if SC.PatientCare then
            local ok, care = pcall(SC.PatientCare.read, record.id, id)
            if ok then person.care = care end
        end
    end
    return person
end

function People.adjust(record, id, changes)
    if not active(record, "companions") or not SC.CompanionAdjust then return nil, "api_unavailable" end
    local measured, reason, path, rule = SC.CompanionAdjust.adjust(id, changes)
    if measured then return measured end
    return fieldFailure(record, nil, reason, path, rule)
end

function People.sendAway(record, id, reason)
    if not active(record, "companions") or not SC.CompanionLife then return false, "api_unavailable" end
    if reason ~= nil and not SC.StableValue.isAddonText(reason, 120) then
        return fieldFailure(record, false, "send_away_invalid", "reason", "must be plain printable text up to 120 bytes")
    end
    return SC.CompanionLife.sendAway(id, reason)
end

function People.zombify(record, id)
    if not active(record, "companions") or not SC.CompanionLife then return false, "api_unavailable" end
    return SC.CompanionLife.zombify(id, record.id)
end

Host.bindAtSeal("interactions", function(record)
    for _, definition in ipairs(record.interactionDefinitions or {}) do
        local id, reason, path, rule = SC.Interactions.register(record.id, record.name, definition)
        Host.reportDefinition(record, definition, id ~= nil, reason, not id and (path or "definition") or nil)
        if not id then
            Host.fieldFailure(record.id .. ":" .. definition.name, false, reason,
                path or "definition", (rule or "could not bind") .. " (" .. reason .. ")")
        end
    end
    return true
end)

local targetReasons = {
    target_rule_duplicate = { "target_rule_taken", "is already registered" },
    target_rule_limit = { "target_rule_limit_reached", "allows up to eight target rules across add-ons" },
}

Host.bindAtSeal("targets", function(record)
    for _, definition in ipairs(record.targetDefinitions or {}) do
        local accepted, reason, path = SC.TargetRules.define(definition)
        if not accepted then
            local refusal = targetReasons[reason]
            local code = refusal and refusal[1] or reason
            local rule = refusal and refusal[2] or "could not bind as a target rule"
            Host.fieldFailure(record.id .. ":" .. definition.name, false, code,
                path or "definition", rule .. " (" .. code .. ")")
            Host.reportDefinition(record, definition, false, code, path or "definition")
        else
            Host.reportDefinition(record, definition, true)
        end
    end
    return true
end)

return People
