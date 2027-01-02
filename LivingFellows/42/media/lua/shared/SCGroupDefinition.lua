-- SPDX-License-Identifier: MIT
-- lf.groups.define: an add-on household (kind = "household") or
-- bandit camp (kind = "bandits", 0.27.470), checked and copied when it is
-- defined. The add-on's people take the shapes of
-- lf.people.spawn; checks that need the game's loaded data (item scripts,
-- backgrounds, translation keys, appearance values) run when the group binds
-- (SCAddonGroups, through SC.PeopleSetup.validate).
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.StableValue and type(require) == "function" then require "SCStableValue" end
if not SC.FolkDefinition and type(require) == "function" then require "SCFolkDefinition" end

local Definition = { maxAdded = 4, maxTotal = 16, maxMembers = 4 }
local MIN_MEMBERS, MAX_KIT_ITEMS = 1, 20
local MIN_RADIUS, MAX_RADIUS = 1, 30
local Stable = SC.StableValue
SC.GroupDefinition = Definition

local fields = {
    name = true, kind = true, label = true, members = true, where = true,
    protect = true, clear = true, firstDay = true, lastDay = true, spawn = true,
    visitors = true, alarm = true,
}
local memberFields = {
    dialogue = true, identity = true, appearance = true, kit = true, skills = true, weapon = true, relationship = true,
}
local identityFields = { forename = true, surname = true, gender = true, personality = true, background = true }
local whereFields = { at = true, radius = true }
local homeFields = { x = true, y = true, z = true }
local weaponFields = { type = true, loaded = true, ammo = true }

local function plain(value)
    return type(value) == "table" and getmetatable(value) == nil
end

local function reject(path, rule)
    return nil, "group_definition_invalid", path, rule
end

local function fieldsFit(value, allowed, path)
    if not plain(value) then return reject(path, "must be a plain table") end
    local invalid
    for key in pairs(value) do
        if type(key) ~= "string" then return reject(path, "must use string fields") end
        if not allowed[key] and (invalid == nil or key < invalid) then invalid = key end
    end
    if invalid then return reject(path == "definition" and invalid or path .. "." .. invalid, "is not a supported field") end
    return true
end

local function wholeBetween(value, lower, upper)
    return Stable.isFinite(value) and value >= lower and value <= upper and value == math.floor(value)
end

-- Plain values only (text, numbers, booleans and tables of them), at most
-- three tables deep and 64 entries a table: appearance and weapon are copied
-- whole and checked field by field when the group binds.
local function copyPlain(value, path, depth)
    local kind = type(value)
    if kind == "string" or kind == "boolean" then return value end
    if kind == "number" then
        if Stable.isFinite(value) then return value end
        return reject(path, "must be a finite number")
    end
    if not plain(value) then return reject(path, "must hold only text, numbers, booleans and plain tables") end
    if depth >= 3 then return reject(path, "must be at most three tables deep") end
    local copy, count = {}, 0
    for key, entry in pairs(value) do
        count = count + 1
        if count > 64 then return reject(path, "must hold at most 64 entries") end
        if type(key) ~= "string" and not wholeBetween(key, 1, 64) then
            return reject(path, "must use text fields or list positions")
        end
        local entryCopy, reason, entryPath, rule = copyPlain(entry, path .. "." .. tostring(key), depth + 1)
        if entryCopy == nil then return nil, reason, entryPath, rule end
        copy[key] = entryCopy
    end
    return copy
end

local function copyList(value, path, limit, minimum, convert)
    if not plain(value) then return reject(path, "must be a dense array") end
    local okay, count, field, rule = Stable.denseArray(value, path, reject, limit, minimum)
    if not okay then return nil, count, field, rule end
    local copy = {}
    for index = 1, count do
        local entry, reason, entryPath, entryRule = convert(value[index], path .. "[" .. index .. "]", index)
        if entry == nil then return nil, reason, entryPath, entryRule end
        copy[index] = entry
    end
    return copy
end

local function copyText(value, path, maximumBytes, textCopier)
    if textCopier then
        local text, reason, rule = textCopier(value, maximumBytes, path)
        if text ~= nil then return text end
        return nil, reason or "group_definition_invalid", path, rule
    end
    if Stable.isAddonText(value, maximumBytes) then return value end
    return reject(path, "must be nonblank printable text up to " .. maximumBytes .. " UTF-8 bytes")
end

local function copyIdentity(value, path, textCopier)
    local okay, reason, field, rule = fieldsFit(value, identityFields, path)
    if not okay then return nil, reason, field, rule end
    if value.gender ~= "female" and value.gender ~= "male" then
        return reject(path .. ".gender", "must be female or male")
    end
    -- A member without names gets them from the game's name lists; one name
    -- alone would leave a stranger's surname on an authored forename.
    if (value.forename == nil) ~= (value.surname == nil) then
        local missing = value.forename == nil and "forename" or "surname"
        return reject(path .. "." .. missing, "must be given with the other name, or both left out")
    end
    local identity = { gender = value.gender }
    for _, key in ipairs({ "forename", "surname" }) do
        if value[key] ~= nil then
            local name, nameReason, namePath, nameRule = copyText(value[key], path .. "." .. key, 48, textCopier)
            if name == nil then return nil, nameReason, namePath, nameRule end
            identity[key] = name
        end
    end
    if value.personality ~= nil then
        if not SC.FolkDefinition.isPersonality(value.personality) then
            return reject(path .. ".personality", "must be brave, caring, cautious or practical")
        end
        identity.personality = value.personality
    end
    if value.background ~= nil then
        if type(value.background) ~= "string" or #value.background > 64 or value.background:find("%S") == nil then
            return reject(path .. ".background", "must be a Living Fellows background ID")
        end
        identity.background = value.background
    end
    return identity
end

local function copyWeapon(value, path)
    local okay, reason, field, rule = fieldsFit(value, weaponFields, path)
    if not okay then return nil, reason, field, rule end
    local kind = SC.FolkDefinition.copyItemType(value.type, path .. ".type")
    if not kind then return reject(path .. ".type", "must be an exact weapon item type") end
    if value.loaded ~= nil and type(value.loaded) ~= "boolean" then
        return reject(path .. ".loaded", "must be a boolean for a ranged weapon")
    end
    if value.ammo ~= nil and not wholeBetween(value.ammo, 0, 60) then
        return reject(path .. ".ammo", "must be a whole number of reserve rounds from 0 to 60 for a ranged weapon")
    end
    return { type = kind, loaded = value.loaded, ammo = value.ammo }
end

local function copySkills(value, path)
    -- The same check as Folk and lf.people.spawn; the map itself is kept for
    -- the bind-time check.
    local checked, failedPath = SC.FolkDefinition.copySkills(value)
    if not checked then
        return reject(path:sub(1, -8) .. "." .. failedPath,
            "must map exact native perk IDs to whole levels from 0 to 5, at most 64")
    end
    local copy = {}
    for _, entry in ipairs(checked) do copy[entry.id] = entry.level end
    return copy
end

-- allowed: the field names this kind of person takes.
local function copyMember(value, path, textCopier, allowed, storyStart)
    local okay, reason, field, rule = fieldsFit(value, allowed, path)
    if not okay then return nil, reason, field, rule end
    local member = {}
    local identityReason, identityPath, identityRule
    member.identity, identityReason, identityPath, identityRule = copyIdentity(value.identity, path .. ".identity", textCopier)
    if not member.identity then return nil, identityReason, identityPath, identityRule end
    if value.appearance ~= nil and not plain(value.appearance) then
        return reject(path .. ".appearance", "must be a plain table")
    end
    -- Copied whole here; their values are checked when the person binds.
    for _, key in ipairs({ "appearance", "health", "needs" }) do
        if value[key] ~= nil then
            local copy, copyReason, copyPath, copyRule = copyPlain(value[key], path .. "." .. key, 0)
            if copy == nil then return nil, copyReason, copyPath, copyRule end
            member[key] = copy
        end
    end
    if value.kit ~= nil then
        local kit, kitReason, kitPath, kitRule = copyList(value.kit, path .. ".kit", MAX_KIT_ITEMS, 0, function(entry, entryPath)
            local kind = SC.FolkDefinition.copyItemType(entry, entryPath)
            if kind then return kind end
            local note = SC.FolkDefinition.noteName(entry)
            if note then return { note = note } end
            return reject(entryPath, "must be an exact item type or note reference")
        end)
        if not kit then return nil, kitReason, kitPath, kitRule end
        member.kit = kit
    end
    if value.weapon ~= nil then
        local weapon, weaponReason, weaponPath, weaponRule = copyWeapon(value.weapon, path .. ".weapon")
        if not weapon then return nil, weaponReason, weaponPath, weaponRule end
        member.weapon = weapon
    end
    if value.skills ~= nil then
        local skills, skillsReason, skillsPath, skillsRule = copySkills(value.skills, path .. ".skills")
        if not skills then return nil, skillsReason, skillsPath, skillsRule end
        member.skills = skills
    end
    if storyStart and value.relationship == "family" then
        member.relationship = "family"
    elseif value.relationship ~= nil then
        local relationship, failedPath = SC.FolkDefinition.copyRelationship(value.relationship)
        if not relationship then
            if storyStart and type(value.relationship) ~= "table" then
                return reject(path .. ".relationship", 'must be "family" or a starting relationship')
            end
            return reject(path .. "." .. failedPath, "must give trust, bond or both as whole numbers from 0 to 50")
        end
        member.relationship = relationship
    end
    return member
end

-- The people of a story start (lf.scenarios.define) share these checks.
Definition.copyPerson = copyMember

-- How far members chase from home when where.radius is left out: LF's own
-- camps chase 24 m (user, 2026-12-25), households 20.
local HOUSEHOLD, BANDITS = "household", "bandits"
local DEFAULT_RADIUS = { [HOUSEHOLD] = 20, [BANDITS] = 24 }
-- How a household treats a player who comes near. Without it: warn.
local VISITORS = { "warn", "welcome", "ignore", "attack" }
Definition.defaultRadius = function(kind) return DEFAULT_RADIUS[kind] end

function Definition.limits()
    local kinds, defaults = { HOUSEHOLD, BANDITS }, {}
    for _, kind in ipairs(kinds) do defaults[kind] = DEFAULT_RADIUS[kind] end
    local visitors = {}
    for index, name in ipairs(VISITORS) do visitors[index] = name end
    return {
        maxPerAddon = Definition.maxAdded, maxGlobal = Definition.maxTotal,
        members = { min = MIN_MEMBERS, max = Definition.maxMembers },
        radius = { min = MIN_RADIUS, max = MAX_RADIUS },
        kinds = kinds, defaultRadius = defaults, maxKitItems = MAX_KIT_ITEMS,
        visitors = visitors,
    }
end

local function copyPoint(value)
    local okay, _, field, rule = fieldsFit(value, homeFields, "where.at")
    if not okay then return nil, nil, field, rule end
    for _, key in ipairs({ "x", "y" }) do
        if not wholeBetween(value[key], -1000000, 1000000) then
            return nil, key, "where.at." .. key, "must be a whole map coordinate"
        end
    end
    if not wholeBetween(value.z, -32, 31) then
        return nil, "z", "where.at.z", "must be a whole map level from -32 to 31"
    end
    return { x = value.x, y = value.y, z = value.z }
end

function Definition.copyPoint(value)
    local point, key = copyPoint(value)
    return point, key
end

local function copyHome(where, kind)
    local okay, reason, field, rule = fieldsFit(where, whereFields, "where")
    if not okay then return nil, reason, field, rule end
    if where.at == nil then return reject("where.at", "is needed with where") end
    local point, _, atPath, atRule = copyPoint(where.at)
    if not point then return reject(atPath, atRule) end
    local radius = where.radius
    if radius == nil then radius = DEFAULT_RADIUS[kind] end
    if not wholeBetween(radius, MIN_RADIUS, MAX_RADIUS) then
        return reject("where.radius", "must be a whole number of squares from 1 to 30")
    end
    point.radius = radius
    return point
end

-- value: the add-on's definition; owner: its ID; textCopier(value,
-- maximumBytes, path): the API's text copy (translation keys may be checked
-- later). Returns the copy, or nil, reason, field path and rule.
function Definition.copy(value, owner, textCopier)
    local okay, reason, path, rule = fieldsFit(value, fields, "definition")
    if not okay then return nil, reason, path, rule end
    if not Stable.isAddonName(value.name) then return reject("name", "must be a valid name") end
    if not DEFAULT_RADIUS[value.kind] then return reject("kind", "must be household or bandits") end
    if value.spawn ~= nil and value.spawn ~= "manual" then return reject("spawn", "must be manual") end
    local manual = value.spawn == "manual"
    if manual and value.where ~= nil then return reject("where", "cannot be used with manual spawning") end
    if value.alarm ~= nil and type(value.alarm) ~= "boolean" then return reject("alarm", "must be true or false") end
    if value.visitors ~= nil then
        if value.kind ~= HOUSEHOLD then return reject("visitors", "is only for a household") end
        local known = false
        for _, name in ipairs(VISITORS) do known = known or value.visitors == name end
        if not known then return reject("visitors", "must be warn, welcome, ignore or attack") end
    end
    local label
    if value.label ~= nil then
        local labelReason, labelPath, labelRule
        label, labelReason, labelPath, labelRule = copyText(value.label, "label", 48, textCopier)
        if label == nil then return nil, labelReason, labelPath, labelRule end
    end
    local members, membersReason, membersPath, membersRule = copyList(value.members, "members",
        Definition.maxMembers, MIN_MEMBERS, function(member, memberPath)
            local copy, reason, path, rule = copyMember(member, memberPath, textCopier, memberFields)
            if not copy then return nil, reason, path, rule end
            if member.dialogue ~= nil then
                if value.kind ~= HOUSEHOLD then
                    return reject(memberPath .. ".dialogue", "only a household member can offer a conversation")
                end
                if not Stable.isAddonName(member.dialogue) then
                    return reject(memberPath .. ".dialogue", "must name a conversation of this add-on")
                end
                copy.dialogue = member.dialogue
            end
            return copy
        end)
    if not members then return nil, membersReason, membersPath, membersRule end
    local placed
    if value.where ~= nil then
        local whereReason, wherePath, whereRule
        placed, whereReason, wherePath, whereRule = copyHome(value.where, value.kind)
        if not placed then return nil, whereReason, wherePath, whereRule end
    end
    if value.protect ~= nil then
        if not placed and not manual then return reject("protect", "needs where.at or manual spawning") end
        if value.protect ~= "room" and value.protect ~= "building" then
            return reject("protect", "must be room or building")
        end
        if placed then placed.protect = value.protect end
    end
    if value.clear ~= nil then
        if not placed and not manual then return reject("clear", "needs where.at or manual spawning") end
        if not Stable.isFinite(value.clear) or value.clear < 1 or value.clear > 30 then
            return reject("clear", "must be a number of meters from 1 to 30")
        end
        if placed then placed.clear = value.clear end
    end
    for _, key in ipairs({ "firstDay", "lastDay" }) do
        if value[key] ~= nil and not wholeBetween(value[key], 0, 1000000) then
            return reject(key, "must be a nonnegative whole world day")
        end
    end
    if value.lastDay ~= nil and value.lastDay < (value.firstDay or 0) then
        return reject("lastDay", "must not come before firstDay")
    end
    return {
        id = owner .. ":" .. value.name, owner = owner, name = value.name, kind = value.kind,
        label = label, members = members, placed = placed,
        manual = manual or nil, protect = manual and value.protect or nil, clear = manual and value.clear or nil,
        firstDay = value.firstDay, lastDay = value.lastDay, visitors = value.visitors, alarm = value.alarm,
    }
end

return Definition
