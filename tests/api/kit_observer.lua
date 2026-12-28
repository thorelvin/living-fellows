-- SPDX-License-Identifier: MIT
-- Observe authors' calls while passing their registrations through the real API.
local kit = { records = {}, refused = {}, rows = {} }
SC_ADDON_KIT = kit

local function outcome(name, accepted, ...)
    local result, reason, fieldPath = ...
    if result == nil or result == false then
        local field = fieldPath and " at " .. fieldPath or ""
        kit.refused[#kit.refused + 1] = name .. ": " .. tostring(reason) .. field
    elseif accepted then
        accepted(result)
    end
    return ...
end

local function observedCallback(task, okay, ...)
    if not okay then
        local failure = ...
        kit.refused[#kit.refused + 1] = task.name .. ": " .. tostring(failure)
        error(failure)
    end
    return ...
end

local function observe(task, run)
    return function(...)
        task.calls = task.calls + 1
        return observedCallback(task, pcall(run, ...))
    end
end

local function addVoice(id, handle, kind, name, specification)
    local function registered(topic)
        if kind == "define" then
            kit.records[id].definitions[topic] = true
        else
            topic = name
        end
        local namespace = topic .. "@" .. tostring(#kit.rows + 1)
        for voice, pool in pairs(specification) do
            if voice == "personalityMoods" then
                for personality, moods in pairs(pool) do
                    for mood, lines in pairs(moods) do
                        SCVoiceTextDump.pool(kit.rows, id, namespace, voice .. "." .. personality .. "." .. mood, lines)
                    end
                end
            else
                SCVoiceTextDump.pool(kit.rows, id, namespace, voice, pool)
            end
        end
    end
    return outcome(id .. ".voice." .. kind, registered, handle[kind](name, specification))
end

local function hookEvents(id, record, handle)
    local on, off = handle.on, handle.off
    handle.on = function(name, callback)
        if type(callback) ~= "function" then return outcome(id .. ".events.on", nil, on(name, callback)) end
        local event = { name = id .. ".events." .. tostring(name), calls = 0 }
        local wrapped = observe(event, function(payload)
            event.payload = LivingFellows.ApiHost.copyData(payload, { entries = 32, depth = 3, stringBytes = 189 })
            return callback(payload)
        end)
        return outcome(id .. ".events.on", function() record.events[name] = event end, on(name, wrapped))
    end
    handle.off = function(name)
        return outcome(id .. ".events.off", function() record.events[name] = nil end, off(name))
    end
end

local function hookTasks(id, record, handle)
    local every = handle.every
    handle.every = function(spec)
        if type(spec) ~= "table" or getmetatable(spec) ~= nil or type(spec.run) ~= "function" then
            return outcome(id .. ".tasks.every", nil, every(spec))
        end
        local task = { name = id .. ".tasks." .. tostring(spec.name), calls = 0, interval = spec.intervalMs }
        local passed = {}
        for key, value in pairs(spec) do passed[key] = value end
        passed.run = observe(task, spec.run)
        return outcome(id .. ".tasks.every", function() record.tasks[spec.name] = task end, every(passed))
    end
end

local function hookWork(id, definitions, handle, surface, callbackName)
    if not handle then return end
    local define = handle.define
    handle.define = function(spec)
        if type(spec) ~= "table" or getmetatable(spec) ~= nil then
            return outcome(id .. "." .. surface .. ".define", nil, define(spec))
        end
        local passed = {}
        for key, value in pairs(spec) do passed[key] = value end
        local observed = { name = id .. "." .. surface .. "." .. callbackName, calls = 0 }
        if type(spec[callbackName]) == "function" then
            passed[callbackName] = observe(observed, spec[callbackName])
        end
        if type(spec.finish) == "function" then
            passed.finish = observe({ name = id .. "." .. surface .. ".finish", calls = 0 }, spec.finish)
        end
        local function registered()
            local kind = id .. ":" .. spec.name
            observed.label, observed.interval = spec.label, spec.intervalMs
            definitions[kind] = observed
            if observed.label ~= nil then
                SCVoiceTextDump.add(kit.rows, id, kind .. "@label", surface .. "-label", 1, observed.label)
            end
        end
        return outcome(id .. "." .. surface .. ".define", registered, define(passed))
    end
end

local function hookSupplies(id, definitions, handle)
    if not handle then return end
    local define = handle.define
    handle.define = function(spec)
        local function registered()
            local kind = id .. ":" .. spec.name
            local observed = { label = spec.label, items = {} }
            for index, item in ipairs(spec.items) do observed.items[index] = item end
            definitions[kind] = observed
            SCVoiceTextDump.add(kit.rows, id, kind .. "@label", "supply-label", 1, observed.label)
        end
        return outcome(id .. ".supplies.define", registered, define(spec))
    end
end

local assetRows, folkIds = {}, {}

local function noteAsset(...)
    assetRows[table.concat({ ... }, "\t")] = true
end

local function noteFolkItems(id, purpose, items)
    for _, item in ipairs(items or {}) do
        if type(item) == "string" and not string.find(item, ":", 1, true) then
            noteAsset("ADDON_FOLK_ITEM", id, purpose, item)
        end
    end
end

local function nameText(identity, field)
    return identity.nameText and identity.nameText[field] or identity[field]
end

local function sameItems(first, second)
    if #first ~= #second then return false end
    for index, item in ipairs(first) do
        if item ~= second[index] then return false end
    end
    return true
end

function kit.collectFolk()
    local SC = LivingFellows
    local hasFolk = false
    for _, owner in ipairs(SC.ApiHost.ordered()) do
        local observed = assert(kit.records[owner.id], "unobserved add-on " .. owner.id)
        for _, folk in ipairs(owner.folkDefinitions or {}) do
            local live = assert(SC.Oddballs.definition(folk.id), "missing bound Folk: " .. folk.id)
            local identity = live.identity
            assert(identity.forename == folk.identity.forename and identity.surname == folk.identity.surname
                and SC.StableValue.addonTextKey(nameText(identity, "forename"))
                    == SC.StableValue.addonTextKey(nameText(folk.identity, "forename"))
                and SC.StableValue.addonTextKey(nameText(identity, "surname"))
                    == SC.StableValue.addonTextKey(nameText(folk.identity, "surname"))
                and identity.gender == folk.identity.gender and identity.outfit == folk.identity.outfit
                and sameItems(identity.extras or {}, folk.identity.extras)
                and sameItems(live.kit and live.kit.items or {}, folk.kit),
                "bound Folk identity or kit differs from its registration: " .. folk.id)
            observed.folk[folk.id], folkIds[folk.id] = folk, true
            hasFolk = true
            noteAsset("ADDON_FOLK_OUTFIT", folk.id, identity.gender, identity.outfit)
            noteFolkItems(folk.id, "extra", identity.extras)
            noteFolkItems(folk.id, "kit", live.kit and live.kit.items)
            SCVoiceTextDump.add(kit.rows, owner.id, folk.id .. "@identity.forename", "folk-name", 1,
                nameText(identity, "forename"))
            SCVoiceTextDump.add(kit.rows, owner.id, folk.id .. "@identity.surname", "folk-name", 1,
                nameText(identity, "surname"))
            for beat, lines in pairs(folk.lines) do
                SCVoiceTextDump.pool(kit.rows, owner.id, folk.id .. "@line." .. beat, "folk-line", lines)
            end
            for _, choice in ipairs(folk.menu) do
                SCVoiceTextDump.pool(kit.rows, owner.id, folk.id .. "@menu." .. choice.id, "folk-menu", choice.label)
            end
        end
    end

    if hasFolk then
        local exchange = SC.FolkExchange.run
        SC.FolkExchange.run = function(group, actor, player, result, speak)
            local story = group and group.oddball
            local id = story and story.id
            if id and folkIds[id] and type(result) == "table" then
                noteFolkItems(id, "ask", result.ask)
                noteFolkItems(id, "give", result.give)
            end
            return exchange(group, actor, player, result, speak)
        end
    end
end

function kit.folkAssets()
    local rows = {}
    for row in pairs(assetRows) do rows[#rows + 1] = row end
    table.sort(rows)
    return rows
end

function kit.notePerson(owner, name, person)
    local kind = owner .. ":" .. name
    local identity, appearance = person.identity, person.appearance or {}
    if appearance.outfit then noteAsset("ADDON_FOLK_OUTFIT", kind, identity.gender, appearance.outfit) end
    noteFolkItems(kind, "kit", person.kit)
    for _, entry in ipairs(appearance.clothes or {}) do
        noteFolkItems(kind, "extra", { type(entry) == "table" and entry.type or entry })
    end
    noteFolkItems(kind, "extra", appearance.bodyVisuals)
    if person.weapon then noteFolkItems(kind, "kit", { person.weapon.type }) end
end

local function hookFolk(id, handle)
    if not handle then return end
    local define = handle.define
    handle.define = function(spec)
        return outcome(id .. ".folk.define", nil, define(spec))
    end
end

local function hookDefinition(id, handle, name)
    if not handle then return end
    local define = handle.define
    handle.define = function(spec)
        local function registered()
            if name == "notes" then noteAsset("ADDON_FOLK_ITEM", id .. ":" .. spec.name, "note", spec.item or "Base.Note") end
        end
        return outcome(id .. "." .. name .. ".define", registered, define(spec))
    end
end

local function hookQuest(id, handle)
    if not handle then return end
    local set = handle.set
    handle.set = function(name, entry)
        return outcome(id .. ".quests.set", nil, set(name, entry))
    end
end

local function hookSave(id, record, handle)
    if handle.data then
        local data = handle.data
        handle.data = function(defaults)
            return outcome(id .. ".save.data", function(root) record.root, record.defaults = root, defaults end, data(defaults))
        end
    end
    local section = handle.section
    handle.section = function(spec)
        if type(spec) ~= "table" or getmetatable(spec) ~= nil
            or type(spec.capture) ~= "function" or type(spec.restore) ~= "function" then
            return outcome(id .. ".save.section", nil, section(spec))
        end
        local saved = { name = id .. ".save.capture", calls = 0 }
        local restored = { name = id .. ".save.restore", calls = 0 }
        local passed = {}
        for key, value in pairs(spec) do passed[key] = value end
        passed.capture = observe(saved, spec.capture)
        passed.restore = observe(restored, function(data)
            restored.data = LivingFellows.ApiHost.copyData(data,
                { entries = 8192, depth = 8, stringBytes = 4096 })
            return spec.restore(data)
        end)
        local function registered()
            record.saved, record.restored = saved, restored
        end
        return outcome(id .. ".save.section", registered, section(passed))
    end
end

local function hookPeople13(id, record, handle)
    if not handle.people then return end
    hookWork(id, record.orders, handle.orders, "orders", "apply")
    hookWork(id, record.behaviors, handle.behaviors, "behaviors", "propose")
    hookWork(id, record.actions, handle.timedActions, "timedActions", "start")
    hookWork(id, record.interactions, handle.interactions, "interactions", "run")
    hookWork(id, record.targets, handle.targets, "targets", "define")
    local spawn, bind = handle.people.spawn, handle.people.setCanRecruit
    handle.people.spawn = function(request)
        return outcome(id .. ".people.spawn", nil, spawn(request))
    end
    handle.people.setCanRecruit = function(key, callback)
        return outcome(id .. ".people.setCanRecruit", nil, bind(key, callback))
    end
end

local api = LivingFellows.API
local addon = api.addon
api.addon = function(spec)
    local function registered(handle)
        local id = spec.id
        local record = { events = {}, tasks = {}, definitions = {}, jobs = {}, activities = {},
            searches = {}, folk = {}, orders = {}, behaviors = {}, actions = {},
            interactions = {}, targets = {}, handle = handle }
        kit.records[id] = record
        local voice = handle.voice
        local operations = { extend = voice.extend, define = voice.define }
        voice.extend = function(topic, lines) return addVoice(id, operations, "extend", topic, lines) end
        voice.define = function(name, lines) return addVoice(id, operations, "define", name, lines) end
        hookEvents(id, record, handle.events)
        hookTasks(id, record, handle.tasks)
        hookSave(id, record, handle.save)
        hookSupplies(id, record.searches, handle.supplies)
        hookFolk(id, handle.folk)
        hookWork(id, record.jobs, handle.jobs, "jobs", "plan")
        hookWork(id, record.activities, handle.downtime, "downtime", "candidate")
        hookPeople13(id, record, handle)
        hookDefinition(id, handle.dialogue, "dialogue")
        hookDefinition(id, handle.groups, "groups")
        hookDefinition(id, handle.npcs, "npcs")
        hookDefinition(id, handle.scenarios, "scenarios")
        hookQuest(id, handle.quests)
        hookDefinition(id, handle.notes, "notes")
    end
    return outcome("API.addon", registered, addon(spec))
end
