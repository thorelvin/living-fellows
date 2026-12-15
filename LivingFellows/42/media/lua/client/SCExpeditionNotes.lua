-- SPDX-License-Identifier: MIT
-- A save-owned journal of reported field work. Map drawing never inspects the world.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.SaveSections and type(require) == "function" then require "SCSaveSections" end
local Notes = {}
SC.ExpeditionNotes = Notes

local MAX_PINNED, MAX_TRIP_SITES, MAX_RECENT_TRIPS = 512, 24, 64
-- Keep a whole trip's worth of room even when every pin slot is occupied.
local MAX_SITES = MAX_PINNED + MAX_TRIP_SITES
local CELL = 64
local TASKS = { scout = true, search = true, fish = true, wood = true, fuel = true, forage = true,
    trap_set = true, trap_check = true }
local COVERAGE = { blocked = 1, observed = 2, partial = 3, worked = 4, searched = 5 }
local rows, buckets, recentTrips, appliedTrips = {}, {}, {}, {}
local total, pinnedTotal, serial, version, shown = 0, 0, 0, 0, true

local function copyTable(source)
    local result = {}
    for key, value in pairs(source) do result[key] = value end
    return result
end

local function hasEntries(values)
    for _ in pairs(values) do return true end
    return false
end

local function finite(value, maximum)
    return type(value) == "number" and value == value and math.abs(value) <= maximum
end

local function text(value, limit)
    if type(value) == "string" and #value <= limit and value:find("%S")
        and not value:find("%c") then return value end
end

local function scalarTable(value)
    local result, count = {}, 0
    if type(value) ~= "table" then return result end
    for key, field in pairs(value) do
        count = count + 1
        if count > 16 then return {} end
        if text(key, 32) and (type(field) == "boolean" or finite(field, 100000000)
            or text(field, 120)) then result[key] = field end
    end
    return result
end

local function gameHour()
    local clock = type(getGameTime) == "function" and getGameTime()
    if clock and type(clock.getWorldAgeHours) == "function" then
        local value = clock:getWorldAgeHours()
        if finite(value, 100000000) and value >= 0 then return value end
    end
    return 0
end

local function family(task)
    return (task == "trap_set" or task == "trap_check") and "trap" or task
end

local function mergeEvidence(previous, current)
    if previous == nil and current == nil then return nil end
    local result = {}
    -- These identify completed native actions across an active trip reload.
    for _, group in ipairs({ "searched", "checked" }) do
        local list, seen = {}, {}
        local function collect(source)
            local values = type(source) == "table" and source[group]
            if type(values) ~= "table" then return end
            for index = 1, math.min(#values, 64) do
                local value = text(values[index], 96)
                if value and not seen[value] and #list < 64 then
                    list[#list + 1], seen[value] = value, true
                end
            end
        end
        collect(previous)
        collect(current)
        if #list > 0 then result[group] = list end
    end
    return hasEntries(result) and result or nil
end

local function observation(row, includeEvidence)
    if type(row) ~= "table" or not TASKS[row.task] or not COVERAGE[row.status] then return nil end
    local point = row.at
    if type(point) ~= "table" or not finite(point.x, 1000000) or not finite(point.y, 1000000)
        or not finite(point.z, 32) then return nil end
    local x, y, z = math.floor(point.x), math.floor(point.y), math.floor(point.z)
    local siteId = text(row.siteId, 128) or (x .. ":" .. y .. ":" .. z)
    return { id = family(row.task) .. ":" .. siteId, siteId = siteId, task = row.task,
        label = text(row.label, 96), status = row.status, at = { x = x, y = y, z = z },
        worldHour = finite(row.worldHour, 100000000) and math.max(0, row.worldHour) or gameHour(),
        facts = scalarTable(row.facts), revisit = scalarTable(row.revisit),
        evidenceKeys = includeEvidence and mergeEvidence(nil, row.evidenceKeys) or nil }
end

local function copyObservations(source, includeEvidence)
    if type(source) ~= "table" then return nil end
    local result, seen = {}, {}
    for index = 1, math.min(#source, MAX_TRIP_SITES) do
        local row = observation(source[index], includeEvidence)
        if row and not seen[row.id] then
            result[#result + 1], seen[row.id] = row, true
        end
    end
    return #result > 0 and result or nil
end

function Notes.copyObservations(source)
    return copyObservations(source, true)
end

function Notes.observations(itinerary)
    return Notes.copyObservations(type(itinerary) == "table" and itinerary.mapObservations) or {}
end

function Notes.pending(itinerary, task, siteId)
    if type(itinerary) ~= "table" or not TASKS[task] or not text(siteId, 128) then return nil end
    local id = family(task) .. ":" .. siteId
    for _, row in ipairs(itinerary.mapObservations or {}) do
        if row.id == id then return row end
    end
end

function Notes.record(itinerary, evidence)
    if type(itinerary) ~= "table" then return false end
    local row = observation(evidence, true)
    if not row then return false end
    local pending = itinerary.mapObservations or {}
    itinerary.mapObservations = pending
    for index, previous in ipairs(pending) do
        if previous.id == row.id then
            local update = COVERAGE[row.status] >= COVERAGE[previous.status]
            local combined = copyTable(update and row or previous)
            local facts = copyTable(previous.facts)
            for key, value in pairs(row.facts) do facts[key] = value end
            combined.facts = scalarTable(facts)
            combined.evidenceKeys = mergeEvidence(previous.evidenceKeys, row.evidenceKeys)
            combined.revisit = hasEntries(row.revisit) and row.revisit or previous.revisit
            combined.label = row.label or previous.label
            combined.worldHour = math.max(row.worldHour, previous.worldHour)
            pending[index] = combined
            return true, combined
        end
    end
    if #pending >= MAX_TRIP_SITES then return false end
    pending[#pending + 1] = row
    return true, row
end

function Notes.copyReceipt(receipt)
    if type(receipt) ~= "table" or not text(receipt.tripId, 160) then return nil end
    local observations = copyObservations(receipt.observations, false)
    if not observations then return nil end
    return { tripId = receipt.tripId, leader = text(receipt.leader, 96), observations = observations }
end

function Notes.makeReceipt(tripId, itinerary, leader)
    return Notes.copyReceipt({ tripId = tripId, leader = leader,
        observations = itinerary and itinerary.mapObservations })
end

local function cellKey(x, y) return math.floor(x / CELL) .. ":" .. math.floor(y / CELL) end

local function remove(row)
    local key = cellKey(row.at.x, row.at.y)
    local cell = buckets[key]
    cell[row.id], rows[row.id] = nil, nil
    total = total - 1
    if row.pinned then pinnedTotal = pinnedTotal - 1 end
    if not hasEntries(cell) then buckets[key] = nil end
end

local function put(row)
    local current = rows[row.id]
    if current then remove(current) end
    local key = cellKey(row.at.x, row.at.y)
    buckets[key] = buckets[key] or {}
    buckets[key][row.id], rows[row.id] = row, row
    total = total + 1
    if row.pinned then pinnedTotal = pinnedTotal + 1 end
end

local function makeRoom()
    if total < MAX_SITES then return true end
    local oldest
    for _, row in pairs(rows) do
        if not row.pinned and (not oldest or row.order < oldest.order) then oldest = row end
    end
    if not oldest then return false end
    remove(oldest)
    return true
end

function Notes.publishReceipt(receipt)
    receipt = Notes.copyReceipt(receipt)
    if not receipt or appliedTrips[receipt.tripId] then return false end
    recentTrips[#recentTrips + 1], appliedTrips[receipt.tripId] = receipt.tripId, true
    if #recentTrips > MAX_RECENT_TRIPS then
        appliedTrips[table.remove(recentTrips, 1)] = nil
    end
    for _, row in ipairs(receipt.observations) do
        local previous = rows[row.id]
        if (not previous or previous.tripId ~= receipt.tripId) and (previous or makeRoom()) then
            serial = serial + 1
            row.tripId, row.leader, row.order = receipt.tripId, receipt.leader, serial
            row.pinned = previous and previous.pinned == true or false
            row.comment = previous and previous.comment or nil
            row.visitCount = math.min(99999, (previous and previous.visitCount or 0) + 1)
            put(row)
        end
    end
    version = version + 1
    return true
end

function Notes.visible() return shown end
function Notes.revision() return version end
function Notes.setVisible(value)
    value = value == true
    if value ~= shown then shown, version = value, version + 1 end
    return true
end

function Notes.get(id) return rows[id] end

local function change(id, key, value)
    local row = rows[id]
    if not row then return false end
    if row[key] ~= value then
        row = copyTable(row)
        row[key] = value
        put(row)
        version = version + 1
    end
    return true
end

function Notes.setPinned(id, pinned)
    local row = rows[id]
    if not row then return false end
    if pinned == true and not row.pinned and pinnedTotal >= MAX_PINNED then
        return false, "map_notes_pin_limit"
    end
    return change(id, "pinned", pinned == true)
end

function Notes.hide(id) return change(id, "hidden", true) end
function Notes.setComment(id, value)
    if type(value) ~= "string" or #value > 240 or value:find("%c") then
        return false, "map_notes_invalid_comment"
    end
    return change(id, "comment", text(value, 240))
end

function Notes.firstForTrip(tripId)
    local result
    if type(tripId) ~= "string" then return nil end
    for _, row in pairs(rows) do
        if row.tripId == tripId and not row.hidden and (not result or row.order < result.order) then
            result = row
        end
    end
    return result
end

function Notes.query(minX, minY, maxX, maxY, limit)
    local found = {}
    if not shown or not (finite(minX, 10000000) and finite(minY, 10000000)
        and finite(maxX, 10000000) and finite(maxY, 10000000)) then return found end
    if minX > maxX then minX, maxX = maxX, minX end
    if minY > maxY then minY, maxY = maxY, minY end
    local x1, y1, x2, y2 = math.floor(minX / CELL), math.floor(minY / CELL),
        math.floor(maxX / CELL), math.floor(maxY / CELL)
    local function collect(row)
        if not row.hidden and row.at.x >= minX and row.at.x <= maxX
            and row.at.y >= minY and row.at.y <= maxY then found[#found + 1] = row end
    end
    if (x2 - x1 + 1) * (y2 - y1 + 1) <= 256 then
        for x = x1, x2 do
            for y = y1, y2 do
                local cell = buckets[x .. ":" .. y]
                if cell then for _, row in pairs(cell) do collect(row) end end
            end
        end
    else
        for _, row in pairs(rows) do collect(row) end
    end
    table.sort(found, function(a, b)
        if a.pinned ~= b.pinned then return a.pinned == true end
        if a.order ~= b.order then return a.order > b.order end
        return a.id < b.id
    end)
    limit = math.max(0, math.min(MAX_SITES, math.floor(tonumber(limit) or MAX_SITES)))
    for index = #found, limit + 1, -1 do found[index] = nil end
    return found
end

function Notes.export()
    if total == 0 and #recentTrips == 0 and shown then return nil end
    -- Rows are replaced on edits. Capturing the collections gives staged
    -- save copies a stable view even if the player edits a note mid-save.
    return { schema = 1, rows = copyTable(rows), recentTrips = copyTable(recentTrips), visible = shown }
end

function Notes.reset()
    rows, buckets, recentTrips, appliedTrips = {}, {}, {}, {}
    shown, total, pinnedTotal, serial, version = true, 0, 0, 0, version + 1
end

function Notes.restore(saved)
    if saved == nil then Notes.reset(); return true end
    if type(saved) ~= "table" or saved.schema ~= 1 or type(saved.rows) ~= "table"
        or type(saved.recentTrips) ~= "table" or #saved.recentTrips > MAX_RECENT_TRIPS then
        return false, "invalid expedition notes"
    end
    local validated, count, lastOrder = {}, 0, 0
    for id, value in pairs(saved.rows) do
        local row = observation(value)
        count = count + 1
        if count > MAX_SITES or not row or row.id ~= id or not text(value.tripId, 160)
            or not finite(value.order, 100000000) or value.order < 1
            or not finite(value.visitCount, 99999) or value.visitCount < 1 then
            return false, "invalid expedition note"
        end
        row.tripId, row.leader = value.tripId, text(value.leader, 96)
        row.order, row.visitCount = math.floor(value.order), math.floor(value.visitCount)
        row.pinned, row.hidden = value.pinned == true, value.hidden == true
        row.comment = text(value.comment, 240)
        validated[id] = row
        lastOrder = math.max(lastOrder, row.order)
    end
    local recent, seen = {}, {}
    for _, tripId in ipairs(saved.recentTrips) do
        if not text(tripId, 160) or seen[tripId] then return false, "invalid expedition report receipt" end
        recent[#recent + 1], seen[tripId] = tripId, true
    end
    Notes.reset()
    shown, serial, recentTrips, appliedTrips = saved.visible ~= false, lastOrder, recent, seen
    for _, row in pairs(validated) do put(row) end
    return true
end

if SC.SaveSections then SC.SaveSections.publish("ExpeditionNotes", Notes) end

return Notes
