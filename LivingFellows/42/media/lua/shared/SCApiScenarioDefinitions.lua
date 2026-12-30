-- SPDX-License-Identifier: MIT
-- lf.scenarios.define and lf.scenarios.current: an add-on's story
-- starts, offered once in a brand-new world (SCScenarios). Definitions queue
-- during registration and bind at the seal; current reads the player's
-- answer. A story's people take the shapes of lf.people.spawn; checks that
-- need the game's loaded data run when the scenario binds.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.GroupDefinition and type(require) == "function" then require "SCGroupDefinition" end
local Definitions = {}
SC.ApiScenarioDefinitions = Definitions

local PER_ADDON, MAX_PEOPLE, LABEL_BYTES, DESCRIPTION_BYTES = 2, 4, 48, 400
local LOOK_BYTES, MIN_CLOTHES, MAX_CLOTHES = 120, 1, 8
local FIELDS = { name = true, label = true, description = true, people = true, run = true, content = true,
    site = true, outfit = true }
local OUTFIT_FIELDS = { player = true, partner = true, clothes = true }
local PERSON_FIELDS = {
    key = true, how = true, identity = true, appearance = true, health = true, needs = true,
    kit = true, skills = true, weapon = true, relationship = true, fracture = true, bed = true,
}

local SITE_FIELDS = { label = true, building = true, room = true, at = true, approach = true }

-- The shared script also runs before a cell or the client modules exist.
-- Validate the shape here. Only the loaded room can settle admission.
local function siteDefinition(host, raw, text, refuse)
    if type(raw) ~= "table" or getmetatable(raw) ~= nil then
        return refuse(nil, "site", "must be a plain table")
    end
    local extra = host.unexpectedField(raw, SITE_FIELDS)
    if extra then
        return refuse(nil, extra == "definition" and raw[extra] == nil and "site" or "site." .. extra,
            "is not a story location field")
    end
    local label, why, rule = text(raw.label, LABEL_BYTES, "site.label")
    if not label then return refuse(why, "site.label", rule) end
    local id = raw.building
    if type(id) ~= "string" or #id > 32 then
        return refuse(nil, "site.building", "must be a building ID from lf.places")
    end
    local x, y, right, bottom = string.match(id, "^(%d+):(%d+):(%d+):(%d+)$")
    x, y, right, bottom = tonumber(x), tonumber(y), tonumber(right), tonumber(bottom)
    if not x or right <= x or bottom <= y or right - x > 40 or bottom - y > 40
        or right > 30000 or bottom > 30000 or table.concat({ x, y, right, bottom }, ":") ~= id then
        return refuse(nil, "site.building", "must be a building ID from lf.places")
    end
    if not SC.StableValue.isAddonText(raw.room, 64) or not string.find(raw.room, "%S") then
        return refuse(nil, "site.room", "must name a room type in this building")
    end
    local copy = { label = label, building = id, room = string.lower(raw.room) }
    for _, name in ipairs({ "at", "approach" }) do
        local point, part = SC.GroupDefinition.copyPoint(raw[name])
        if not point then
            return refuse(nil, "site." .. name .. (part and "." .. part or ""), "must give a whole map point with x, y and z")
        end
        copy[name] = point
    end
    local at, road = copy.at, copy.approach
    if at.x < x or at.y < y or at.x >= right or at.y >= bottom then
        return refuse(nil, "site.at", "must identify an indoor square of this building")
    end
    if at.z < 0 then return refuse(nil, "site.at.z", "must be on the ground floor or above") end
    if road.z ~= 0 then return refuse(nil, "site.approach.z", "must be at ground level") end
    local gap = math.max(x - road.x, y - road.y, road.x - right + 1, road.y - bottom + 1)
    if gap < 8 or gap > 24 then
        return refuse(nil, "site.approach", "must be outdoors, 8 to 24 squares from the building")
    end
    return copy
end

function Definitions.siteKey(site)
    if not site then return end
    local at, road = site.at, site.approach
    return table.concat({ site.building, at.x, at.y, at.z, road.x, road.y, site.room }, ":")
end

-- Only the setup screen can grant permission for a change of clothes.
-- Copy the exact list, as well as the two descriptions, for comparison at Play.
local function outfitDefinition(host, raw, text, refuse)
    if type(raw) ~= "table" or getmetatable(raw) ~= nil then
        return refuse(nil, "outfit", "must be a plain table")
    end
    local bad = host.unexpectedField(raw, OUTFIT_FIELDS)
    if bad then return refuse(nil, "outfit." .. bad, "is not an outfit field") end
    local result = { clothes = {} }
    for _, who in ipairs({ "player", "partner" }) do
        local path = "outfit." .. who
        local label, why, rule = text(raw[who], LOOK_BYTES, path)
        if not label then return refuse(why, path, rule) end
        result[who] = label
    end
    local list = raw.clothes
    if type(list) ~= "table" or getmetatable(list) ~= nil
        or not SC.StableValue.denseArray(list, "outfit.clothes", nil, MAX_CLOTHES, MIN_CLOTHES) then
        return refuse(nil, "outfit.clothes", "must be a dense list of one to eight clothing types")
    end
    local seen = {}
    for index, kind in ipairs(list) do
        local path = "outfit.clothes[" .. index .. "]"
        if not SC.FolkDefinition.copyItemType(kind, path) or not string.match(kind, "^Base%.") or seen[kind] then
            return refuse(nil, path, "must be a distinct Base clothing type")
        end
        seen[kind], result.clothes[index] = true, kind
    end
    return result
end

function Definitions.copy(host, record, value)
    local function refuse(code, path, rule)
        return nil, code or "scenario_invalid", path, rule
    end
    if type(value) ~= "table" or getmetatable(value) ~= nil then
        return refuse(nil, "definition", "must be a plain table")
    end
    local field = host.unexpectedField(value, FIELDS)
    if field then return refuse(nil, field, "is not a scenario field") end
    if not SC.StableValue.isAddonName(value.name) then
        return refuse(nil, "name", "must use the add-on Name format")
    end

    local checks = {}
    local function text(raw, maximumBytes, path) return host.registrationText(raw, maximumBytes, path, checks) end
    local entry = { id = record.id .. ":" .. value.name, name = value.name, people = {} }
    for _, part in ipairs({ { "label", LABEL_BYTES }, { "description", DESCRIPTION_BYTES } }) do
        local copy, why, rule = text(value[part[1]], part[2], part[1])
        if not copy then return refuse(why, part[1], rule) end
        entry[part[1]] = copy
    end
    if value.run ~= nil and type(value.run) ~= "function" then return refuse(nil, "run", "must be a function") end
    entry.run = value.run
    if value.site ~= nil then
        local site, why, path, rule = siteDefinition(host, value.site, text, refuse)
        if not site then return nil, why, path, rule end
        entry.site = site
    end

    if value.outfit ~= nil then
        if not entry.site then return refuse(nil, "outfit", "requires a story site") end
        local outfit, why, path, rule = outfitDefinition(host, value.outfit, text, refuse)
        if not outfit then return nil, why, path, rule end
        entry.outfit = outfit
    end

    if value.content ~= nil then
        if type(value.content) ~= "table" or getmetatable(value.content) ~= nil then
            return refuse(nil, "content", "must be a plain table")
        end
        -- An early-loading add-on can check a draft before the normal
        -- shared-file pass reaches the sandbox catalog.
        if not SC.Config or not SC.Config.storyFields then require "SCConfig" end
        local invalid = host.unexpectedField(value.content, SC.Config.storyFields)
        if invalid then
            local path = invalid == "definition" and value.content[invalid] == nil and "content" or "content." .. invalid
            return refuse(nil, path, "is not a story setting")
        end
        entry.content = {}
        for name, enabled in pairs(value.content) do
            if type(enabled) ~= "boolean" then return refuse(nil, "content." .. name, "must be true or false") end
            if not enabled then entry.content[name] = false end
        end
    end

    if value.people ~= nil then
        local function badList(path, rule) return nil, path, rule end
        if type(value.people) ~= "table" or getmetatable(value.people) ~= nil then
            return refuse(nil, "people", "must be a dense array")
        end
        local dense, count, rule = SC.StableValue.denseArray(value.people, "people", badList, MAX_PEOPLE, 0)
        if not dense then return refuse(nil, count, rule) end
        local keys = {}
        for index = 1, count do
            local raw, path = value.people[index], "people[" .. index .. "]"
            local person, why, personPath, personRule = SC.GroupDefinition.copyPerson(raw, path, text, PERSON_FIELDS, true)
            if not person then
                return refuse(why ~= "group_definition_invalid" and why or nil, personPath, personRule)
            end
            if not SC.StableValue.isAddonName(raw.key) then
                return refuse(nil, path .. ".key", "must use the add-on Name format")
            end
            if keys[raw.key] then return refuse(nil, path .. ".key", "is already used in this scenario") end
            if raw.how ~= nil and raw.how ~= "appear" and raw.how ~= "walk_in" then
                return refuse(nil, path .. ".how", "must be appear or walk_in")
            end
            if entry.site and raw.how == "walk_in" then
                return refuse(nil, path .. ".how", "must be appear at a required story location")
            end
            if raw.fracture ~= nil then
                if raw.fracture ~= "left" and raw.fracture ~= "right" then
                    return refuse(nil, path .. ".fracture", "must be left or right for a lower leg fracture")
                end
                if raw.how == "walk_in" then
                    return refuse(nil, path .. ".how", "must be appear for a person with a fracture")
                end
                person.fracture = raw.fracture
            end
            if raw.bed ~= nil then
                if not person.fracture then
                    return refuse(nil, path .. ".bed", "requires a lower leg fracture")
                end
                local point, part = SC.GroupDefinition.copyPoint(raw.bed)
                if not point then
                    return refuse(nil, path .. ".bed" .. (part and "." .. part or ""),
                        "must give the foot of the bed as a whole map point with x, y and z")
                end
                person.bed = point
            end
            keys[raw.key] = true
            person.key, person.how = raw.key, raw.how or "appear"
            entry.people[index] = person
        end
    end

    entry.translationChecks = #checks > 0 and checks or nil
    return entry
end

local function define(record, value)
    local host = SC.ApiHost
    local open, reason = host.registrationAllowed()
    if not open then return false, reason end
    local function refuse(code, path, rule)
        return host.fieldFailure(record.id, false, code, path, rule)
    end
    local entry, failure, path, rule = Definitions.copy(host, record, value)
    if not entry then return refuse(failure, path, rule) end
    local entries = record.scenarioDefinitions or {}
    for _, known in ipairs(entries) do
        if known.name == entry.name then return refuse("scenario_name_taken", "name", "is already registered") end
    end
    if #entries >= PER_ADDON then
        return refuse("scenario_limit_reached", "name", "allows up to " .. PER_ADDON .. " per add-on")
    end
    entries[#entries + 1] = entry
    record.scenarioDefinitions = entries
    return true
end

-- The menu can load before the native translation bridge. A missing
-- catalog leaves the story for the in-world offer, never a raw key.
local function menuText(value, maximum)
    if type(value) == "string" then return value end
    local key = SC.StableValue.addonTextKey(value)
    if key and type(getTextOrNull) == "function" then
        local okay, text = pcall(getTextOrNull, key)
        if okay and text ~= key and SC.StableValue.isAddonText(text, maximum) then return text end
    end
end

function Definitions.preview(entry)
    local label = menuText(entry.label, LABEL_BYTES)
    local description = menuText(entry.description, DESCRIPTION_BYTES)
    local site = entry.site and menuText(entry.site.label, LABEL_BYTES)
    if not label or not description or entry.site and not site then return nil end
    local outfit
    if entry.outfit then
        local player = menuText(entry.outfit.player, LOOK_BYTES)
        local partner = menuText(entry.outfit.partner, LOOK_BYTES)
        if not player or not partner then return nil end
        outfit = { player = player, partner = partner, clothes = {} }
        for i, kind in ipairs(entry.outfit.clothes) do outfit.clothes[i] = kind end
    end
    return {
        outfit = outfit,
        id = entry.id, label = label, description = description, people = #entry.people,
        content = SC.Config.storyList(entry.content), site = site, siteKey = Definitions.siteKey(entry.site),
    }
end

-- The owner reads its scenario by the plain name it defined; another
-- add-on's reads as the full ID.
local function current(record)
    local host, scenarios = SC.ApiHost, SC.Scenarios
    if not host.isActive(record) or host.disabledReason(record, "scenarios")
        or not scenarios then
        return nil, "api_unavailable"
    end
    local id, state = scenarios.current()
    if not id then return nil, state end
    local prefix = record.id .. ":"
    if string.sub(id, 1, #prefix) == prefix then id = string.sub(id, #prefix + 1) end
    return id, state
end

local function story(record)
    local host = SC.ApiHost
    if not host.isActive(record) or host.disabledReason(record, "scenarios") or not SC.Scenarios then
        return nil, "api_unavailable"
    end
    return SC.Scenarios
end

local function getContent(record, name)
    local scenarios, reason = story(record)
    if not scenarios then return nil, reason end
    return scenarios.getContent(record.id, name)
end

local function setContent(record, name, enabled)
    local scenarios, reason = story(record)
    if not scenarios then return false, reason end
    return scenarios.setContent(record.id, name, enabled)
end

local refusals = {
    scenario_name_taken = "is already registered",
    scenario_limit_reached = "allows up to eight scenarios across add-ons",
}

-- The eight-in-all limit is checked here, in add-on load order.
local function bind(record)
    local definitions = record.scenarioDefinitions
    if not definitions then return true end
    local host, scenarios = SC.ApiHost, SC.Scenarios
    if not scenarios then return false end
    local spawnRule = SC.ApiPeople13 and SC.ApiPeople13.spawnRule
    for _, entry in ipairs(definitions) do
        local run = entry.run
        local accepted, reason, path = scenarios.define({
            id = entry.id, owner = record.id, name = entry.name, label = entry.label,
            description = entry.description, people = entry.people, content = entry.content, site = entry.site,
            siteKey = Definitions.siteKey(entry.site), outfit = entry.outfit,
            enabled = function() return not host.disabledReason(record, "scenarios") end,
            run = run and function(context) return host.guard(record, "scenarios", "scenario.run", run, context) end,
        })
        host.reportDefinition(record, entry, accepted, reason, not accepted and (path or "definition") or nil)
        if not accepted then
            local field = path and string.match(path, "^people%[%d+%]%.(.+)$")
            local rule = refusals[reason] or field and spawnRule and spawnRule(field) or "is not supported"
            host.fieldFailure(entry.id, false, reason, path or "definition", rule)
        end
    end
    return true
end

if SC.ApiHost and type(SC.ApiHost.bindAtSeal) == "function" then
    SC.ApiHost.bindAtSeal("scenarios", bind)
end

function Definitions.install(handle, record)
    handle.content = {
        get = function(name) return getContent(record, name) end,
        set = function(name, enabled) return setContent(record, name, enabled) end,
    }
    handle.scenarios = {
        define = function(definition) return define(record, definition) end,
        current = function() return current(record) end,
    }
end

return Definitions
