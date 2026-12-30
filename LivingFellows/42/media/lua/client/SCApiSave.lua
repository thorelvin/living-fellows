-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Host = SC.ApiHost
local Lifecycle = SC.Lifecycle
local Save = {}
Host.save = Save

local key, schema = "LF_AddonsV1", 1
local maximumEntries, maximumTotal, maximumDepth = 8192, 32768, 8
local installed, bound = {}, {}
local warned = {}
-- LF_AddonsV1.seen lists the add-on IDs that have reached game.ready in this
-- save, oldest first. nil means unknown: not restored yet, or unreadable.
local seenLimit = 256
local seenList, seenSet, seenChanged
local readyFacts = {}
local timerWrites = 0
local areaLimit = 16
local areasReady, listening = false, false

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

local function addonId(value)
    return type(value) == "string" and #value >= 3 and #value <= 48
        and string.match(value, "^[a-z0-9.%-]+$") ~= nil
end

-- The whole list is unreadable if any entry is: a partly trusted list could
-- report a first load twice.
local function readSeen(store)
    local value = store.seen
    if value == nil then return {}, {} end
    if type(value) ~= "table" or getmetatable(value) ~= nil then return nil end
    local size = #value
    if size > seenLimit then return nil end
    local list, set, count = {}, {}, 0
    for index, id in pairs(value) do
        if type(index) ~= "number" or index < 1 or index > size or index % 1 ~= 0
            or not addonId(id) or set[id] then return nil end
        set[id] = true
        list[index] = id
        count = count + 1
    end
    if count ~= size then return nil end
    return list, set
end

local function registered(id)
    for _, record in ipairs(bound) do
        if record.id == id then return true end
    end
    return false
end

-- Past the limit the oldest ID of an add-on that is not loaded now makes
-- room; a loaded add-on's ID is never dropped.
local function remember(id)
    if #seenList >= seenLimit then
        local drop
        for index, old in ipairs(seenList) do
            if not registered(old) then
                drop = index
                break
            end
        end
        if not drop then return end
        seenSet[table.remove(seenList, drop)] = nil
    end
    seenList[#seenList + 1] = id
    seenSet[id] = true
    seenChanged = true
end

local function restoreSeen(store)
    seenList, seenSet, seenChanged, readyFacts = nil, nil, false, {}
    if not store then return end
    seenList, seenSet = readSeen(store)
    if not seenList then
        note("save", "save_seen_invalid")
        return
    end
    -- A section saved before the list existed marks its add-on seen.
    for _, record in ipairs(bound) do
        if store.addons[record.id] ~= nil and not seenSet[record.id] then remember(record.id) end
    end
end

-- Host.startRuntime calls this just before Runtime publishes game.ready, so
-- each queued game.ready keeps the facts of its own start.
function Save.reachReady()
    if not SC.State or SC.State.active ~= true then return end
    local facts = {}
    for _, record in ipairs(bound) do
        if Host.isActive(record) then
            local first = seenList ~= nil and not seenSet[record.id]
            facts[record.id] = first
            if first then remember(record.id) end
        end
    end
    readyFacts = facts
end

function Save.readyFacts()
    return readyFacts
end

-- Named zones keep durations, never the session's sample time. The two
-- totals include the current interval. Only a confirmed side has a clock.
local areaFields = {
    x = true, y = true, radius = true, x1 = true, x2 = true, y1 = true, y2 = true, z = true,
    character = true, inside = true, hours = true, totalInsideHours = true, totalOutsideHours = true,
    lastInsideHours = true, lastOutsideHours = true,
}

local function plain(value)
    return type(value) == "table" and getmetatable(value) == nil
end

local function duration(value)
    return SC.StableValue.isFinite(value) and value >= 0
end

local function copyArea(row)
    if not plain(row) or row.z ~= nil and not integer(row.z, -32, 31) then return nil end
    if row.radius ~= nil then
        if row.x1 ~= nil or row.x2 ~= nil or row.y1 ~= nil or row.y2 ~= nil
            or not integer(row.x, -1000000, 1000000) or not integer(row.y, -1000000, 1000000)
            or not SC.StableValue.isFinite(row.radius) or row.radius < 1 or row.radius > 100 then return nil end
    elseif row.x ~= nil or row.y ~= nil
        or not integer(row.x1, -1000000, 1000000) or not integer(row.y1, -1000000, 1000000)
        or not integer(row.x2, row.x1, row.x1 + 200) or not integer(row.y2, row.y1, row.y1 + 200) then
        return nil
    end
    local inside, outside = row.totalInsideHours, row.totalOutsideHours
    if not duration(inside) or not duration(outside) then return nil end
    if row.character == nil then
        if row.inside ~= nil or inside ~= 0 or outside ~= 0
            or row.lastInsideHours ~= nil or row.lastOutsideHours ~= nil then return nil end
    elseif type(row.character) ~= "string" or #row.character < 1 or #row.character > 96 then return nil end
    if row.inside == nil then
        if row.hours ~= nil then return nil end
    elseif type(row.inside) ~= "boolean" or not duration(row.hours)
        or row.hours > (row.inside and inside or outside) then return nil end
    if row.lastInsideHours ~= nil and (not duration(row.lastInsideHours) or row.lastInsideHours > inside)
        or row.lastOutsideHours ~= nil and (not duration(row.lastOutsideHours) or row.lastOutsideHours > outside) then
        return nil
    end
    local copy = {}
    for key, value in pairs(row) do
        if not areaFields[key] then return nil end
        copy[key] = value
    end
    return copy
end

local function copyAreas(source)
    if source == nil then return {}, 0 end
    if not plain(source) then return nil end
    local rows, count = {}, 0
    for name, value in pairs(source) do
        if count >= areaLimit or not SC.StableValue.isAddonName(name) then return nil end
        rows[name] = copyArea(value)
        if not rows[name] then return nil end
        count = count + 1
    end
    return rows, count
end

function Save.areas(owner)
    if not areasReady or not addonId(owner) then return nil end
    local store = read()
    if not store or store.areas ~= nil and not plain(store.areas) then return nil end
    local rows = copyAreas(store.areas and store.areas[owner])
    return rows
end

-- A missing watcher breaks continuity without ending a trip or losing
-- confirmed totals. Only an explicit stop forgets the saved name.
local function mergeAreas(previous, active, removed)
    if not plain(active) or removed ~= nil and not plain(removed) then return nil end
    local rows, count = copyAreas(active)
    if not rows then return nil end
    if previous == nil then
        if count > 0 then return rows, count end
        return nil
    end
    local prior = copyAreas(previous)
    if not prior then return nil end
    local changed = count > 0
    for name, row in pairs(prior) do
        if not rows[name] then
            if removed and removed[name] == true then
                changed = true
            else
                if count >= areaLimit then return nil end
                if row.inside ~= nil then changed = true end
                row.inside, row.hours = nil, nil
                rows[name] = row
                count = count + 1
            end
        end
    end
    if changed then return rows, count end
end

local function captureAreas(store)
    local sample = SC.Places and SC.Places.captureZones
    if not areasReady or not sample or store.areas ~= nil and not plain(store.areas) then return nil end
    local prior, updated, saved, present = store.areas or {}, nil, {}, {}
    local function merge(owner, active, removed, disabled)
        local rows, count = mergeAreas(prior[owner], active, removed)
        if not rows then return end
        -- dropOwner has stopped sampling. Keep the observations and stops
        -- confirmed before disable, but never resume a disabled interval.
        if disabled then
            for _, row in pairs(rows) do row.inside, row.hours = nil, nil end
        end
        if not updated then
            updated = {}
            for id, value in pairs(prior) do updated[id] = value end
        end
        updated[owner] = count > 0 and rows or nil
        return true
    end
    for _, record in ipairs(bound) do
        local owner = record.id
        present[owner] = true
        local okay, active, removed = pcall(sample, owner)
        if okay and merge(owner, active, removed, not Host.placeOwnerPresent(owner)) then
            saved[#saved + 1] = owner
        end
    end
    for owner in pairs(prior) do
        if addonId(owner) and not present[owner] then merge(owner, {}) end
    end
    return updated, saved
end

local function restore()
    areasReady = false
    local reset = SC.Places and SC.Places.resetZones
    local okay, accepted = true, nil
    if reset then okay, accepted = pcall(reset) end
    local store, failure = read()
    areasReady = store ~= nil and okay and accepted ~= false
    restoreSeen(store)
    if SC.ApiTimers then SC.ApiTimers.restore(bound, store) end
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
                -- lf.save.data never keeps the previous world's values.
                if record.saveSection.reset then record.saveSection.reset() end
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
    if #bound == 0 and store.areas == nil then return end
    local before = timerWrites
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

    local writeSeen = seenList ~= nil and seenChanged == true
    local areas, saved = captureAreas(store)
    -- An add-on's capture callback may have started or stopped a timer.
    if timerWrites ~= before then
        local prior = store.areas
        store, failure = read()
        if not store then note("save", failure) return end
        if store.areas ~= prior then areas = nil end
    end
    if not updated and not writeSeen and not areas then return end
    local replacement = {}
    for field, value in pairs(store) do replacement[field] = value end
    if updated then replacement.addons = updated end
    if areas then replacement.areas = areas end
    if writeSeen then
        local list = {}
        for index, id in ipairs(seenList) do list[index] = id end
        replacement.seen = list
    end
    if type(ModData.add) ~= "function" then note("save", "save_storage_write_failed") return end
    local okay, accepted = pcall(ModData.add, key, replacement)
    if not okay or accepted == false then
        note("save", "save_storage_write_failed")
    else
        if writeSeen then seenChanged = false end
        if areas and SC.Places and SC.Places.zonesSaved then
            for _, owner in ipairs(saved) do pcall(SC.Places.zonesSaved, owner) end
        end
    end
end

-- A timer write replaces only this owner's deadlines. Keep uninstalled
-- owners and unknown fields, and never overwrite a changed or damaged row.
function Save.writeTimers(owner, prior, deadlines)
    local store = read()
    if not store or type(ModData.add) ~= "function" then return false end
    local rows = store.timers
    if rows == nil then rows = {} end
    if type(rows) ~= "table" or getmetatable(rows) ~= nil then return false end
    local row = rows[owner]
    if row == nil then row = {} end
    if type(row) ~= "table" or getmetatable(row) ~= nil then return false end
    for name, due in pairs(row) do if prior[name] ~= due then return false end end
    for name, due in pairs(prior) do if row[name] ~= due then return false end end
    local updated, replacement = {}, {}
    for id, value in pairs(rows) do updated[id] = value end
    updated[owner] = deadlines
    for field, value in pairs(store) do replacement[field] = value end
    replacement.timers = updated
    local okay, accepted = pcall(ModData.add, key, replacement)
    if not okay or accepted == false then
        note("save", "save_storage_write_failed")
        return false
    end
    timerWrites = timerWrites + 1
    return true
end

-- One more top-level field of LF_AddonsV1 for a Living Fellows feature,
-- beside addons and seen. A write reaches the world's data at once, like
-- SCPeople's ledger; capture keeps the field as it is.
function Save.field(name, limits)
    return {
        read = function()
            local store, failure = read()
            if not store then return nil, failure end
            if store[name] == nil then return nil end
            if limits and limits.arrayLength then
                -- Keep a bad row's index so the feature can log and skip it.
                local rows = store[name]
                if type(rows) ~= "table" or getmetatable(rows) ~= nil then return nil, "api_data_invalid" end
                local dense, count = SC.StableValue.denseArray(rows, name, nil, limits.arrayLength, 0)
                if not dense then return nil, "api_data_invalid" end
                local copy = {}
                local rowLimits = { depth = limits.depth - 1, entries = limits.rowEntries,
                    stringBytes = limits.stringBytes }
                for index = 1, count do
                    copy[index] = Host.copyData(rows[index], rowLimits) or false
                end
                return copy
            end
            local value, reason = Host.copyData(store[name], limits)
            return value, reason
        end,
        write = function(value)
            local store, failure = read()
            local copy
            if store then copy, failure = Host.copyData(value, limits) end
            if copy == nil or type(ModData.add) ~= "function" then
                note("save", failure or "save_storage_write_failed")
                return false
            end
            local replacement = {}
            for field, prior in pairs(store) do replacement[field] = prior end
            replacement[name] = copy
            local okay, accepted = pcall(ModData.add, key, replacement)
            if okay and accepted ~= false then return true end
            note("save", "save_storage_write_failed")
            return false
        end,
    }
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
    if record then
        bound[#bound + 1] = record
        if record.saveSection then installed[#installed + 1] = record end
    end
    if not listening then
        Lifecycle.on("persistence-after-restore", "api-save", restore)
        Lifecycle.on("persistence-after-save", "api-save", capture)
        listening = true
    end
end

-- Seal has no record to bind when the last add-on was removed.
function Save.bindAreas()
    if not listening then bind() end
end

Host.bindAtSeal("save", bind)
return Save
