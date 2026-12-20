-- SPDX-License-Identifier: MIT
-- Observe authors' calls while passing their registrations through the real API.
local kit = { records = {}, refused = {}, rows = {} }
SC_ADDON_KIT = kit

local function refusal(name, result, reason)
    if result == nil or result == false then
        kit.refused[#kit.refused + 1] = name .. ": " .. tostring(reason)
    end
    return result, reason
end

local function observe(task, run)
    return function(...)
        task.calls = task.calls + 1
        local okay, value, reason = pcall(run, ...)
        if not okay then
            kit.refused[#kit.refused + 1] = task.name .. ": " .. tostring(value)
            error(value)
        end
        return value, reason
    end
end

local function addVoice(id, handle, kind, name, specification)
    local accepted, detail = handle[kind](name, specification)
    if not accepted then return refusal(id .. ".voice." .. kind, accepted, detail) end
    local topic = kind == "define" and detail or name
    if kind == "define" then
        kit.records[id].definitions[topic] = true
    end
    local namespace = topic .. "@" .. tostring(#kit.rows + 1)
    for voice, pool in pairs(specification) do
        if voice == "registers" then
            for style, moods in pairs(pool) do
                for mood, registered in pairs(moods) do
                    SCVoiceTextDump.pool(kit.rows, id, namespace, voice .. "." .. style .. "." .. mood, registered)
                end
            end
        else
            SCVoiceTextDump.pool(kit.rows, id, namespace, voice, pool)
        end
    end
    return accepted, detail
end

local function hookEvents(id, record, handle)
    local on, off = handle.on, handle.off
    handle.on = function(name, callback)
        if type(callback) ~= "function" then return refusal(id .. ".events.on", on(name, callback)) end
        local event = { name = id .. ".events." .. tostring(name), calls = 0 }
        local accepted, reason = on(name, observe(event, function(payload)
            event.payload = LivingFellows.ApiHost.copyData(payload, { entries = 32, depth = 3, stringBytes = 189 })
            return callback(payload)
        end))
        if accepted then record.events[name] = event end
        return refusal(id .. ".events.on", accepted, reason)
    end
    handle.off = function(name)
        local accepted, reason = off(name)
        if accepted then record.events[name] = nil end
        return refusal(id .. ".events.off", accepted, reason)
    end
end

local function hookTasks(id, record, handle)
    local every = handle.every
    handle.every = function(spec)
        if type(spec) ~= "table" or type(spec.run) ~= "function" or getmetatable(spec) ~= nil then
            return refusal(id .. ".tasks.every", every(spec))
        end
        local task = { name = id .. ".tasks." .. tostring(spec.name), calls = 0, interval = spec.intervalMs }
        local passed = {}
        for key, value in pairs(spec) do passed[key] = value end
        passed.run = observe(task, spec.run)
        local accepted, reason = every(passed)
        if accepted then record.tasks[spec.name] = task end
        return refusal(id .. ".tasks.every", accepted, reason)
    end
end

local function hookWork(id, definitions, handle, surface, callbackName)
    if not handle then return end
    local define = handle.define
    handle.define = function(spec)
        if type(spec) ~= "table" or getmetatable(spec) ~= nil then
            return refusal(id .. "." .. surface .. ".define", define(spec))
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
        local accepted, reason = define(passed)
        if accepted then
            observed.label, observed.interval = spec.label, spec.intervalMs
            definitions[id .. ":" .. spec.name] = observed
        end
        return refusal(id .. "." .. surface .. ".define", accepted, reason)
    end
end

local function hookSearch(id, definitions, handle)
    if not handle then return end
    local search = handle.search
    handle.search = function(spec)
        local accepted, reason = search(spec)
        if accepted then
            local kind = id .. ":" .. spec.name
            local observed = { label = spec.label, items = {} }
            for index, item in ipairs(spec.items) do observed.items[index] = item end
            definitions[kind] = observed
            SCVoiceTextDump.pool(kit.rows, id, kind .. "@label", "search", observed.label)
        end
        return refusal(id .. ".trips.search", accepted, reason)
    end
end

local assetRows, folkIds = {}, {}

local function noteAsset(...)
    assetRows[table.concat({ ... }, "\t")] = true
end

local function noteFolkItems(id, purpose, items)
    for _, item in ipairs(items or {}) do
        noteAsset("ADDON_FOLK_ITEM", id, purpose, item)
    end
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
                and identity.gender == folk.identity.gender and identity.outfit == folk.identity.outfit
                and sameItems(identity.extras or {}, folk.identity.extras)
                and sameItems(live.kit and live.kit.items or {}, folk.kit),
                "bound Folk identity or kit differs from its registration: " .. folk.id)
            observed.folk[folk.id], folkIds[folk.id] = folk, true
            hasFolk = true
            noteAsset("ADDON_FOLK_OUTFIT", folk.id, identity.gender, identity.outfit)
            noteFolkItems(folk.id, "extra", identity.extras)
            noteFolkItems(folk.id, "kit", live.kit and live.kit.items)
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

local function hookFolk(id, handle)
    if not handle then return end
    local define = handle.define
    handle.define = function(spec)
        return refusal(id .. ".folk.define", define(spec))
    end
end

local function hookSave(id, record, handle)
    local section = handle.section
    handle.section = function(spec)
        if type(spec) ~= "table" or type(spec.capture) ~= "function" or type(spec.restore) ~= "function"
            or getmetatable(spec) ~= nil then
            return refusal(id .. ".save.section", section(spec))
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
        local accepted, reason = section(passed)
        if accepted then record.saved, record.restored = saved, restored end
        return refusal(id .. ".save.section", accepted, reason)
    end
end

local api = LivingFellows.API
local addon = api.addon
api.addon = function(spec)
    local handle, reason = addon(spec)
    if not handle then return refusal("API.addon", handle, reason) end
    local id = spec.id
    local record = { events = {}, tasks = {}, definitions = {}, jobs = {}, activities = {},
        searches = {}, folk = {}, handle = handle }
    kit.records[id] = record
    local voice = handle.voice
    local extend, define = voice.extend, voice.define
    local operations = { extend = extend, define = define }
    voice.extend = function(topic, lines) return addVoice(id, operations, "extend", topic, lines) end
    voice.define = function(name, lines) return addVoice(id, operations, "define", name, lines) end
    hookEvents(id, record, handle.events)
    hookTasks(id, record, handle.tasks)
    hookSave(id, record, handle.save)
    hookSearch(id, record.searches, handle.trips)
    hookFolk(id, handle.folk)
    hookWork(id, record.jobs, handle.jobs, "jobs", "plan")
    hookWork(id, record.activities, handle.downtime, "downtime", "candidate")
    return handle
end
