-- SPDX-License-Identifier: MIT
-- Household relationships must load again for every number of households LF can keep.
local SC = LivingFellows
local World, Persistence = SC.FactionWorld, SC.Persistence
local checks = 0
local function check(ok, message)
    checks = checks + 1
    assert(ok, "household relations check " .. checks .. ": " .. message)
end

local rows, groups, store = {}, {}, {}
SC.Factions = {
    list = function(discoveredOnly) assert(discoveredOnly == false) return rows end,
    group = function(id) return groups[id] end,
}
ModData = { getOrCreate = function(key)
    assert(key == SC.Identity.worldSaveKey)
    return store
end }

SC.GameplayUtil = { nowMs = function() return 40 * 3600000 end }

local function size(value)
    local count = 0
    for _ in pairs(value) do count = count + 1 end
    return count
end
local function same(left, right)
    if type(left) ~= type(right) then return false end
    if type(left) ~= "table" then return left == right end
    if size(left) ~= size(right) then return false end
    for key, value in pairs(left) do if not same(value, right[key]) then return false end end
    return true
end
local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, entry in pairs(value) do result[key] = copy(entry) end
    return result
end
local function id(index) return string.format("group:%03d", index) end
local function add(index, extra)
    local row = { id = id(index), name = "Household " .. index, lifecycle = "settled",
        archetype = "barricaded_household", discovered = true, members = {} }
    for key, value in pairs(extra or {}) do row[key] = value end
    rows[#rows + 1], groups[row.id] = row, row
    check(World.onGroupAdded(row), "a new household meets the others")
end
local function remove(index)
    for position = #rows, 1, -1 do
        if rows[position].id == id(index) then table.remove(rows, position) end
    end
    groups[id(index)] = nil
end
local function begin(count)
    World.reset() Persistence.reset()
    rows, groups, store = {}, {}, {}
    check(Persistence.bindWorldStore(false), "a store is bound")
    for index = 1, count do add(index) end
end
local function pairsIn(document) return size(document.relations) end
local function reload(message)
    World.reset() Persistence.reset()
    check(Persistence.bindWorldStore(false), "a store is bound again")
    local loaded, pending = Persistence.restore(nil)
    check(loaded and pending == 0, message .. " loads: " .. tostring(pending))
end
local function save(message)
    local saved, document = Persistence.save(nil)
    check(saved, message .. " saves: " .. tostring(document))
    return document
end

-- Eleven households formed the last set that loaded with the old limit of 64.
for _, count in ipairs({ 11, 12, 31 }) do
    begin(count)
    add(count + 1, { oddball = { id = "qa:visitor" } })
    add(count + 2, { archetype = "bandit_camp" })
    local households = count + 1
    local relation = World.relation(id(1), id(2))
    relation.score, relation.status, relation.contactCount, relation.lastEventHour = 34, "Cooperative", 7, 90.5
    check(World.noteNeighborhoodReport("neighborhood_warning", id(1), id(3)), "news is recorded")
    local before = World.export()
    check(pairsIn(before) == households * (households - 1) / 2, count .. " households form every pair")
    check(World.relation(id(1), id(count + 2)).score == -60, "the camp is hostile")
    local document = save(count .. " households")
    check(same(document.factionWorld, before), "every pair is written")
    for load = 1, 2 do
        reload(count .. " households, load " .. load)
        check(not Persistence.isSubsystemQuarantined("factionWorld"), "nothing is set aside")
        check(same(World.export(), before), "scores, contacts and news come back exactly")
        save("load " .. load)
    end
    local contacts = World.relation(id(1), id(2)).contactCount
    check(SC.FactionWorld.noteNeighborhoodReport("neighborhood_warning", id(1), id(2)), "a new contact counts")
    save("the new contact")
    reload("the new contact")
    check(World.relation(id(1), id(2)).contactCount == contacts + 1, "the new contact is remembered")
end

-- Exactly 64, 65 and 66 saved pairs, as twelve households with one or two pairs
-- not made yet. Loading completes the set and changes none of the saved pairs.
for _, wanted in ipairs({ 64, 65, 66 }) do
    begin(12)
    local document = World.export()
    if wanted < 66 then document.relations[id(1) .. "|" .. id(12)] = nil end
    if wanted < 65 then document.relations[id(2) .. "|" .. id(12)] = nil end
    check(pairsIn(document) == wanted, "the case holds " .. wanted .. " pairs")
    World.reset()
    local accepted, reason = World.restore(copy(document))
    check(accepted and reason == 66, wanted .. " pairs load: " .. tostring(reason))
    for key, relation in pairs(document.relations) do
        check(same(World.export().relations[key], relation), "a saved pair is unchanged")
    end
end

-- A section set aside by an older version stays in the save while the world goes
-- on. Household 5 has left and 13 has arrived by the time it can be read again.
begin(12)
World.relation(id(1), id(2)).contactCount = 9
World.noteNeighborhoodReport("neighborhood_warning", id(4), id(5))
local old = World.export()
save("the older section")
remove(5)
rows[#rows + 1] = { id = id(13), name = "Household 13", lifecycle = "settled",
    archetype = "barricaded_household", discovered = true, members = {} }
groups[id(13)] = rows[#rows]
reload("the older section")
check(not Persistence.isSubsystemQuarantined("factionWorld"), "the older section is used again")
local now = World.export()
check(pairsIn(now) == 66 and World.relation(id(4), id(5)) == nil, "only the household that left is gone")
for key, relation in pairs(old.relations) do
    if relation.leftId ~= id(5) and relation.rightId ~= id(5) then
        check(same(now.relations[key], relation), "history survives being set aside")
    end
end
check(World.relation(id(1), id(13)) ~= nil and same(now.news, old.news), "the newcomer is met and old news kept")

-- When no household loaded, their section may have failed. The pairs must stay
-- in the save unchanged for the day it can be read.
rows, groups = {}, {}
local kept = copy(store.document.factionWorld)
reload("a world without its households")
check(Persistence.isSubsystemQuarantined("factionWorld"), "pairs without any household are set aside")
check(same(save("the pairs set aside").factionWorld, kept), "and written back unchanged")

-- The largest set LF can keep, with full news, passes every copy limit.
begin(128)
for index = 1, 60 do
    World.noteNeighborhoodReport("neighborhood_warning", id(index), id(index + 1))
end
local index = 0
for _, relation in pairs(World.relation(id(1), id(2)) and World.export().relations) do
    index = index + 1
    World.relation(relation.leftId, relation.rightId).lastEventHour = index
end
local full = World.export()
check(pairsIn(full) == 8128 and #full.news == 48, "128 households form 8128 pairs")
save("the largest world")
reload("the largest world")
check(not Persistence.isSubsystemQuarantined("factionWorld") and same(World.export(), full),
    "the largest world comes back exactly")
check(World.transaction(function() return true end), "a change to the largest world can be undone")

-- Damage is still refused, and refusing changes nothing.
local function refused(change, message)
    local damaged = copy(full)
    change(damaged)
    local accepted = World.restore(damaged)
    check(accepted == false and same(World.export(), full), message)
end
local first = id(1) .. "|" .. id(2)
refused(function(value) value.relations["group:001|zz"] = { key = "group:001|zz", leftId = "group:001",
    rightId = "zz", score = 0, status = "Neutral", contactCount = 0 } end, "more pairs than LF can make")
refused(function(value) value.relations[first].score = 101 end, "an impossible score")
refused(function(value) value.relations[first].contactCount = 0.5 end, "a broken contact count")
refused(function(value) value.relations[first].rightId = "group:900" end, "a pair under the wrong name")
refused(function(value)
    value.relations[first] = nil
    value.relations["group:001|zz"] = { leftId = "group:001", rightId = "zz", score = 500,
        status = "Allied", contactCount = 0 }
end, "damage in a pair whose household left")

print("Household relations harness PASS: " .. tostring(checks) .. " checks")
