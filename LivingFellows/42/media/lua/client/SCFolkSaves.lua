-- SPDX-License-Identifier: MIT
local SC = LivingFellows
if not SC.StableValue and type(require) == "function" then require "SCStableValue" end
local Saves = {}
SC.FolkSaves = Saves

local VERSION = 1
local function named(id) return SC.StableValue.isAddonKind(id) end

local function addOnGroup(group)
    return type(group) == "table" and type(group.oddball) == "table" and named(group.oddball.id)
end

local function moveLedgerEntries(source, destination)
    for id, record in pairs(type(source) == "table" and source or {}) do
        if named(id) then
            destination[id], source[id] = record, nil
        end
    end
end

local function latestSeed(seeded)
    local latest
    for _, entry in pairs(seeded or {}) do
        if type(entry) == "table" and SC.StableValue.isFinite(entry.day) then
            latest = math.max(latest or entry.day, entry.day)
        end
    end
    return latest
end

local function splitLedger(oddballs, added)
    if type(oddballs) ~= "table" then return end
    moveLedgerEntries(oddballs.seeded, added.seeded)
    moveLedgerEntries(oddballs.retired, added.retired)
    if type(oddballs.pending) == "table" and named(oddballs.pending.id) then
        added.pending, oddballs.pending = oddballs.pending, nil
    end
    local namedDay = latestSeed(added.seeded)
    if namedDay ~= nil and oddballs.lastSeedDay == namedDay then
        local stockDay = latestSeed(oddballs.seeded)
        if not stockDay or stockDay < namedDay then
            added.lastSeedDay, oddballs.lastSeedDay = namedDay, stockDay
        end
    end
end

local function splitGroups(factions, actors, added)
    if type(factions) ~= "table" or type(factions.groups) ~= "table"
        or type(factions.order) ~= "table" then return end
    local order, groups, count = factions.order, factions.groups, 0
    for index, id in ipairs(order) do
        local group = groups[id]
        if addOnGroup(group) then
            added.groups[id], groups[id] = group, nil
            added.order[#added.order + 1] = { id = id, index = index }
        else
            count = count + 1
            if count ~= index then order[count] = id end
        end
    end
    for index = #order, count + 1, -1 do order[index] = nil end
    if #added.order == 0 or type(actors) ~= "table" then return end
    for id, record in pairs(actors) do
        if type(record) == "table" and added.groups[record.factionId] and record.recruited ~= true then
            added.factionActors[id], actors[id] = record, nil
        end
    end
end

local function hasEntries(bucket)
    for _ in pairs(bucket) do return true end
    return false
end

-- Move data inside the caller's already validated outgoing document. Its next
-- single assignment publishes the stock view and the sidecar together.
function Saves.pack(document)
    if document.addedFolk ~= nil then return end
    local added = { version = VERSION, seeded = {}, retired = {}, groups = {}, order = {}, factionActors = {} }
    splitLedger(document.oddballs, added)
    splitGroups(document.factions, document.factionActors, added)
    if added.pending or #added.order > 0 or hasEntries(added.seeded) or hasEntries(added.retired) then
        document.addedFolk = added
    end
end

local function mergeLedgerEntries(source, destination)
    for id, record in pairs(type(source) == "table" and source or {}) do
        if named(id) and destination[id] == nil then destination[id] = record end
    end
end

local function mergeLedger(oddballs, added)
    if type(oddballs) ~= "table" or type(oddballs.seeded) ~= "table"
        or type(oddballs.retired) ~= "table" then return end
    mergeLedgerEntries(added.seeded, oddballs.seeded)
    mergeLedgerEntries(added.retired, oddballs.retired)
    if oddballs.pending == nil and type(added.pending) == "table" and named(added.pending.id)
        and type(added.pending.groupId) == "string" then oddballs.pending = added.pending end
    local lastDay = added.lastSeedDay
    if SC.StableValue.isFinite(lastDay)
        and (oddballs.lastSeedDay == nil or (SC.StableValue.isFinite(oddballs.lastSeedDay)
            and lastDay > oddballs.lastSeedDay)) then oddballs.lastSeedDay = lastDay end
end

local function mergeGroups(document, added)
    local factions = document.factions
    if type(factions) ~= "table" or type(factions.groups) ~= "table"
        or type(factions.order) ~= "table" or type(added.groups) ~= "table"
        or type(added.order) ~= "table" then return end
    local restored = {}
    local maximum = SC.Factions and SC.Factions.savedGroupLimit and SC.Factions.savedGroupLimit()
        or math.huge
    for _, entry in ipairs(added.order) do
        if #factions.order >= maximum then break end
        local id = type(entry) == "table" and entry.id
        local group = type(id) == "string" and added.groups[id]
        if addOnGroup(group) and factions.groups[id] == nil
            and SC.StableValue.isFinite(entry.index) and entry.index >= 1 then
            factions.groups[id], restored[id] = group, true
            table.insert(factions.order, math.min(math.floor(entry.index), #factions.order + 1), id)
        end
    end
    if type(added.factionActors) ~= "table" then return end
    if document.factionActors ~= nil and type(document.factionActors) ~= "table" then return end
    local actors, companions = document.factionActors or {}, document.companions
    document.factionActors = actors
    for id, record in pairs(added.factionActors) do
        if type(record) == "table" and restored[record.factionId] and record.recruited ~= true
            and actors[id] == nil and (type(companions) ~= "table" or companions[id] == nil) then
            actors[id] = record
        end
    end
end

-- The caller owns this restore copy. Stock rows take priority if a sidecar
-- collides with them, and old versions never need to read the extra field.
function Saves.unpack(document)
    local added = document.addedFolk
    if type(added) ~= "table" or added.version ~= VERSION then return end
    mergeLedger(document.oddballs, added)
    mergeGroups(document, added)
    document.addedFolk = nil
end

local function shallow(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for key, entry in pairs(value) do copy[key] = entry end
    return copy
end

-- The outer sidecar is transport only. Reconstruct the canonical structure
-- before the usual depth and entry limits are run, without changing the raw
-- durable document or copying every actor and item twice.
function Saves.restoreView(document)
    if type(document.addedFolk) ~= "table" or document.addedFolk.version ~= VERSION then return document end
    local view = shallow(document)
    view.oddballs, view.factions = shallow(document.oddballs), shallow(document.factions)
    if type(view.oddballs) == "table" then
        view.oddballs.seeded, view.oddballs.retired = shallow(view.oddballs.seeded), shallow(view.oddballs.retired)
    end
    if type(view.factions) == "table" then
        view.factions.groups, view.factions.order = shallow(view.factions.groups), shallow(view.factions.order)
    end
    view.factionActors = shallow(document.factionActors)
    Saves.unpack(view)
    return view
end

function Saves.savedActor(document, bucket, id)
    if type(document) ~= "table" then return nil end
    local records = document[bucket]
    if type(records) == "table" and records[id] ~= nil then return records[id] end
    local sidecar = document.addedFolk
    if bucket ~= "factionActors" or type(sidecar) ~= "table"
        or sidecar.version ~= VERSION or type(sidecar.factionActors) ~= "table" then return nil end
    return sidecar.factionActors[id]
end

return Saves
