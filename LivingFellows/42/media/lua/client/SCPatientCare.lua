-- SPDX-License-Identifier: MIT
-- Observations belong to a named recruit, not a handoff or an inventory slot.
-- A new table on each change lets a scheduled save reject stale clinical data.
local SC = LivingFellows
local Care = {}
SC.PatientCare = Care

local parts = { left = "LowerLeg_L", right = "LowerLeg_R" }
local enabled, bindings = false, {}

local function finite(value)
    return SC.StableValue.isFinite(value) and value >= 0
end

local function validType(value)
    return type(value) == "string" and #value <= 128 and value:match("^[%w_%-]+%.[%w_%-]+$") ~= nil
end

local function plain(row)
    return type(row) == "table" and getmetatable(row) == nil
end

local function meal(row)
    if plain(row) and finite(row.worldAgeHours) and validType(row.fullType)
        and finite(row.hungerRelief) and row.hungerRelief > 0 and row.hungerRelief <= 1
        and type(row.interrupted) == "boolean" then
        return { worldAgeHours = row.worldAgeHours, fullType = row.fullType,
            hungerRelief = row.hungerRelief, interrupted = row.interrupted }
    end
end

local function action(row, kind, id)
    if not plain(row) or not finite(row.worldAgeHours) or not validType(row.fullType)
        or row.kind ~= "bandage" and row.kind ~= "splint"
        or row.state ~= "completed" and row.state ~= "cancelled"
        or kind and (row.kind ~= kind or row.state ~= "completed") then return end
    if row.by == "companion" then
        if not SC.Registry.isValidId(row.helperId) or row.helperId == id then return end
    elseif row.by ~= "self" and row.by ~= "player" or row.helperId ~= nil then return end
    return { kind = row.kind, state = row.state, by = row.by, helperId = row.helperId,
        fullType = row.fullType, worldAgeHours = row.worldAgeHours }
end

-- This optional field cannot make a companion unrestorable. Copy only
-- recognized facts for this identity and this leg. Older saves have no log.
function Care.copy(record)
    local saved = record.patientCare
    if record.recruited ~= true or not record.source or not record.key or not plain(saved)
        or saved.owner ~= record.source or saved.key ~= record.key or saved.id ~= record.id
        or saved.part ~= parts.left and saved.part ~= parts.right
        or record.rescueLeg and parts[record.rescueLeg] ~= saved.part then return end
    return { owner = record.source, key = record.key, id = record.id, part = saved.part,
        lastMeal = meal(saved.lastMeal), lastAttempt = action(saved.lastAttempt, nil, record.id),
        lastBandage = action(saved.lastBandage, "bandage", record.id),
        lastSplint = action(saved.lastSplint, "splint", record.id) }
end

local function subject(actor)
    local id = actor and SC.Registry.idOf(actor)
    local entry = id and SC.Registry.byId(id)
    if entry and entry.actor == actor and entry.id == id and entry.source and entry.key
        and SC.Rescue.fullRecruit(entry) and SC.People.find(entry.source, entry.key) == id
        and SC.Registry.isActive(actor, id) and SC.Actor.isCompanion(actor)
        and SC.Actor.validateNative(actor, true) and actor:getCurrentSquare() and not actor:isDead() then
        return entry
    end
end

local function history(entry)
    local copy = Care.copy(entry)
    if copy then return copy end
    local name = parts[entry.rescueLeg]
    if name then return { owner = entry.source, key = entry.key, id = entry.id, part = name } end
end

-- Keep the last observed side across healing without extending the movement lock.
function Care.remember(entry)
    if entry.recruited and entry.source and entry.key and not Care.copy(entry) then
        entry.patientCare = history(entry)
    end
end

local function bodyPart(actor, name)
    local part = actor:getBodyDamage():getBodyPart(name == parts.right and BodyPartType.LowerLeg_R
        or BodyPartType.LowerLeg_L)
    if part and tostring(part:getType()) == name then return part end
end

function Care.read(owner, id)
    local entry = SC.Registry.byId(id)
    if not entry or entry.source ~= owner or subject(entry.actor) ~= entry then return end
    local copy = history(entry)
    if not copy then return end
    local part = bodyPart(entry.actor, copy.part)
    if not part then return end
    local time, splint = part:getFractureTime(), part:isSplint()
    local dressed, bleeding = part:bandaged(), part:bleeding()
    if not SC.StableValue.isFinite(time) or type(splint) ~= "boolean"
        or type(dressed) ~= "boolean" or type(bleeding) ~= "boolean" then return end
    return { part = copy.part, fractured = time > 0, splinted = splint, bandaged = dressed,
        bleeding = bleeding, lastMeal = copy.lastMeal, lastAttempt = copy.lastAttempt,
        lastBandage = copy.lastBandage, lastSplint = copy.lastSplint }
end

local function recordMeal(actor, fullType, relief, interrupted)
    local entry = subject(actor)
    if not entry or not parts[entry.rescueLeg] then return end
    local row = meal({ fullType = fullType, hungerRelief = relief, interrupted = interrupted,
        worldAgeHours = getGameTime():getWorldAgeHours() })
    if not row then return end
    local copy = history(entry)
    copy.lastMeal = row
    entry.patientCare = copy
end

-- The food action has already checked the patient's item and measured hunger.
function Care.meal(actor, fullType, relief, interrupted)
    pcall(recordMeal, actor, fullType, relief, interrupted)
end

local function doctor(helper, patient)
    if not helper or helper:isDead() then return end
    if helper == patient then return "self" end
    if helper == getSpecificPlayer(0) then return "player" end
    local id = SC.Registry.idOf(helper)
    local entry = id and SC.Registry.byId(id)
    if entry and entry.actor == helper and SC.Registry.isActive(helper, id)
        and SC.Rescue.fullRecruit(entry) and SC.Actor.isCompanion(helper)
        and SC.Actor.validateNative(helper, true) then return "companion", id end
end

local function attached(part, kind)
    if kind == "splint" then return part:isSplint() end
    return part:bandaged()
end

local function same(t, a)
    local entry = subject(t.patient)
    if not entry or entry ~= t.entry or entry.id ~= t.id or entry.source ~= t.owner or entry.key ~= t.key
        or a.character ~= t.helper or a.otherPlayer ~= t.patient or a.bodyPart ~= t.part
        or a.doIt ~= true or bodyPart(t.patient, t.name) ~= t.part
        or parts[entry.rescueLeg] ~= t.name or t.helper:getInventory() ~= t.bag then return false end
    local by, helperId = doctor(t.helper, t.patient)
    if by ~= t.by or helperId ~= t.helperId then return false end
    if t.kind == "splint" then return a.plank == t.item and a.rippedSheet == t.sheet end
    return a.item == t.item
end

local function inputs(t, a)
    return same(t, a) and attached(t.part, t.kind) == false and t.bag:contains(t.item) == true
        and t.item:getFullType() == t.fullType and (not t.sheet or t.bag:contains(t.sheet) == true)
end

local function finish(t, a, state)
    if not t.active then return end
    t.active = false
    if not enabled or not SC.State.active or not same(t, a) then return end
    if state == "completed" then
        if attached(t.part, t.kind) ~= true or t.bag:contains(t.item) ~= false
            or t.sheet and t.bag:contains(t.sheet) ~= false then return end
        local itemType
        if t.kind == "splint" then itemType = t.part:getSplintItem()
        else itemType = t.part:getBandageType() end
        if itemType ~= t.fullType then return end
    elseif not inputs(t, a) then return end
    local row = action({ kind = t.kind, state = state, by = t.by, helperId = t.helperId,
        fullType = t.fullType, worldAgeHours = getGameTime():getWorldAgeHours() }, nil, t.id)
    if not row then return end
    local copy = history(t.entry)
    copy.lastAttempt = row
    if state == "completed" then
        if t.kind == "splint" then copy.lastSplint = row else copy.lastBandage = row end
    end
    t.entry.patientCare = copy
end

-- Only observe an application that actually started. The same stock action
-- can be run by the health panel or by LF's supervised first-aid service.
local function watch(a, kind)
    if not SC.State.active or a.doIt ~= true or a.SC_onFirstAidCancelled then return end
    local patient, helper = a.otherPlayer, a.character
    if not patient or patient == getSpecificPlayer(0) then return end
    local entry = subject(patient)
    if not entry or not parts[entry.rescueLeg] then return end
    local by, helperId = doctor(helper, patient)
    if not by then return end
    local item, sheet = a.item, nil
    if kind == "splint" then item, sheet = a.plank, a.rippedSheet end
    if not item or sheet == item then return end
    local t = { active = true, patient = patient, helper = helper, entry = entry, id = entry.id,
        owner = entry.source, key = entry.key, name = parts[entry.rescueLeg], part = a.bodyPart,
        item = item, sheet = sheet, fullType = item:getFullType(), bag = helper:getInventory(),
        kind = kind, by = by, helperId = helperId }
    local complete, stop = a.complete, a.stop
    if not validType(t.fullType) or type(complete) ~= "function" or type(stop) ~= "function"
        or not inputs(t, a) then return end
    -- Supervised first aid can be cancelled without calling the stock stop.
    a.SC_onFirstAidCancelled = function(self) finish(t, self, "cancelled") end
    a.complete = function(self, ...)
        local observed, ready = pcall(inputs, t, self)
        local result = complete(self, ...)
        if observed and ready and result == true then pcall(finish, t, self, "completed") end
        t.active = false
        return result
    end
    a.stop = function(self, ...)
        local result = stop(self, ...)
        pcall(finish, t, self, "cancelled")
        return result
    end
end

local function bind(class, kind)
    if type(class) ~= "table" or bindings[kind] or type(class.start) ~= "function" then return end
    local hook = { class = class, start = class.start, active = true }
    hook.callback = function(self, ...)
        local result = hook.start(self, ...)
        if hook.active then pcall(watch, self, kind) end
        return result
    end
    class.start = hook.callback
    bindings[kind] = hook
end

function Care.install()
    enabled = true
    if type(isClient) == "function" and isClient() or type(isServer) == "function" and isServer() then
        return true
    end
    bind(ISApplyBandage, "bandage")
    bind(ISSplint, "splint")
    return true
end

function Care.remove()
    enabled = false
    for _, hook in pairs(bindings) do
        hook.active = false
        if hook.class.start == hook.callback then hook.class.start = hook.start end
    end
    bindings = {}
    return true
end

function Care.isInstalled() return enabled end

return Care
