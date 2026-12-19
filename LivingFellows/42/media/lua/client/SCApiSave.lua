-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Host = SC.ApiHost
local Lifecycle = SC.Lifecycle
local Save = {}
Host.save = Save

local key, schema = "LF_AddonsV1", 1
local maximumEntries, maximumTotal, maximumDepth = 8192, 32768, 8
local installed = {}
local warned = {}

local function integer(value, minimum, maximum)
    return type(value) == "number" and value >= minimum and value <= maximum and value % 1 == 0
end

local function note(id, reason)
    local notice = id .. ":" .. reason
    if warned[notice] then return end
    warned[notice] = true
    if type(print) == "function" then pcall(print, "[LivingFellows/api] " .. id .. ": " .. reason) end
end

local function sectionLimits(value)
    if type(value) ~= "table" or getmetatable(value) ~= nil
        or not integer(value.entries, 1, maximumEntries) or not integer(value.depth, 0, maximumDepth) then
        return nil
    end
    return { depth = value.depth, entries = value.entries }
end

local function read()
    if type(ModData) ~= "table" or type(ModData.get) ~= "function" then
        return nil, "save_storage_unavailable"
    end
    local called, current = pcall(ModData.get, key)
    if not called then return nil, "save_storage_unavailable" end
    if current == nil then return { schema = schema, addons = {} } end
    if type(current) ~= "table" or getmetatable(current) ~= nil or current.schema ~= schema
        or type(current.addons) ~= "table" or getmetatable(current.addons) ~= nil then
        return nil, "save_schema_invalid"
    end
    return current
end

local function copySection(entry)
    if type(entry) ~= "table" or getmetatable(entry) ~= nil
        or type(entry.version) ~= "string" or #entry.version < 1 or #entry.version > 32
        or entry.data == nil then return nil, "save_section_invalid" end
    local limits = sectionLimits(entry.limits)
    if not limits then return nil, "save_section_invalid" end
    return Host.copyData(entry.data, limits)
end

local function savedEntries(entry)
    local _, reason, count = copySection(entry)
    return reason and maximumEntries or count, reason
end

local function restore()
    local store, failure = read()
    for _, record in ipairs(installed) do
        if not Host.disabledReason(record, "save") then
            local data, reason
            local entry = store and store.addons[record.id]
            if entry ~= nil then
                data, reason = copySection(entry)
            elseif not store then
                reason = failure
            end
            if reason then
                note(record.id, reason)
            else
                local called, accepted = Host.guard(record, "save", "restore", record.saveSection.restore, data)
                if not called or accepted == false then Host.disable(record, "all", "save_restore_failed") end
            end
        end
    end
end

local function capture()
    local store, failure = read()
    if not store then note("save", failure) return end
    local previous, total, counts = store.addons, 0, {}
    for id, entry in pairs(previous) do
        local visits, reason = savedEntries(entry)
        counts[id] = { visits = visits, reason = reason }
        total = total + visits
    end

    local updated
    for _, record in ipairs(installed) do
        local id = record.id
        local prior = counts[id]
        if not Host.disabledReason(record, "save") and not (prior and prior.reason) then
            local section = record.saveSection
            local called, captured = Host.guardOnce(record, "save", "capture", section.capture)
            if called then
                local data, reason, visits = Host.copyData(captured, section.limits)
                local oldCount = prior and prior.visits or 0
                if reason or data == nil then
                    note(id, reason or "save_capture_empty")
                elseif total - oldCount + visits > maximumTotal then
                    note(id, "save_capture_total_limit")
                else
                    if not updated then
                        updated = {}
                        for priorId, entry in pairs(previous) do updated[priorId] = entry end
                    end
                    updated[id] = { version = record.version,
                        limits = { depth = section.limits.depth, entries = section.limits.entries }, data = data }
                    total = total - oldCount + visits
                end
            end
        end
    end

    if not updated then return end
    local replacement = {}
    for field, value in pairs(store) do replacement[field] = value end
    replacement.addons = updated
    if type(ModData.add) ~= "function" then note("save", "save_storage_write_failed") return end
    local okay, accepted = pcall(ModData.add, key, replacement)
    if not okay or accepted == false then note("save", "save_storage_write_failed") end
end

function Save.sections()
    local store = read()
    local rows = {}
    if not store then return rows end
    for id, entry in pairs(store.addons) do
        if type(id) == "string" and #id <= 48 then
            local count, reason = savedEntries(entry)
            rows[#rows + 1] = { id = id, entries = not reason and count or nil,
                version = type(entry) == "table" and getmetatable(entry) == nil and type(entry.version) == "string"
                    and string.sub(entry.version, 1, 32) or nil,
                quarantined = reason ~= nil }
        end
    end
    table.sort(rows, function(a, b) return a.id < b.id end)
    return rows
end

local function bind(record)
    if not record.saveSection then return end
    installed[#installed + 1] = record
    if #installed == 1 then
        Lifecycle.on("persistence-after-restore", "api-save", restore)
        Lifecycle.on("persistence-after-save", "api-save", capture)
    end
end

Host.bindAtSeal("save", bind)
return Save
