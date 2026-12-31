-- SPDX-License-Identifier: MIT
-- A sleeping resident's bags must never stop the Living Fellows save.
local SC = LivingFellows
local Factions, Persistence = SC.Factions, SC.Persistence
local checks = 0
local function check(ok, message)
    checks = checks + 1
    assert(ok, "sleeping household check " .. checks .. ": " .. message)
end

local store = {}
ModData = { getOrCreate = function(key)
    assert(key == SC.Identity.worldSaveKey)
    return store
end }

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

-- A filled bottle at the given inventory level. Level 1 is a pocket.
local function packed(level)
    local item = { id = "i" .. level, type = "Base.WaterBottle", scalar = { uses = 1 }, modData = {},
        fluid = { amount = 1, fluids = { { type = "Water", amount = 1 } } } }
    for outer = level - 1, 1, -1 do
        item = { id = "i" .. outer, type = "Base.Bag_DuffelBag", scalar = { uses = 1 }, modData = {},
            children = { item } }
    end
    return { schema = 2, count = level, roots = { item } }
end

local id = "sc-1.7E9-9-700001"
local function document(level)
    return { schema = 1, sequence = 1, order = { "faction-asleep" }, groups = { ["faction-asleep"] = {
        id = "faction-asleep", archetype = "barricaded_household", name = "Sleeping household",
        lifecycle = "settled", standing = "Tolerated", reputation = 0, discovered = true,
        barterUnlocked = false, permanentHostility = false, shortageKind = "food",
        location = { coordinates = { x = 9001, y = 9001, z = 0 }, streetLookupComplete = true },
        house = { id = "house:9000", bounds = { x1 = 9000, y1 = 9000, x2 = 9003, y2 = 9003 },
            anchor = { x = 9001, y = 9001, z = 0 }, interior = { { x = 9001, y = 9001, z = 0 } }, openings = {} },
        members = { { key = "member-1", role = "leader", alive = true, hibernated = true, actorId = id,
            identity = { forename = "Test", surname = "Sleeper", gender = "female" },
            snapshot = { id = id, inventory = packed(level) } } },
        jobs = {}, offenses = {}, history = {},
        request = { kind = "food", status = "available", rewardReserved = true,
            required = { { category = "food", count = 1 } }, reward = {} },
    } } }
end
local function carried()
    return Factions.group("faction-asleep").members[1].snapshot.inventory
end

-- Every level the inventory rules allow, from a pocket to the deepest bag.
local deepest = SC.Config.get("persistenceMaxInventoryDepth")
check(deepest == 12, "the inventory rules allow twelve levels")
for level = 1, deepest do
    Persistence.reset() Factions.reset()
    store = {}
    check(Persistence.bindWorldStore(false), "a store is bound")
    local accepted, why = Factions.restore(document(level))
    check(accepted, "level " .. level .. " is accepted: " .. tostring(why))
    check(same(carried(), packed(level)), "level " .. level .. " is kept in memory")
    for load = 1, 2 do
        local saved, reason = Persistence.save(nil)
        check(saved, "level " .. level .. " saves: " .. tostring(reason))
        Persistence.reset() Factions.reset()
        check(Persistence.bindWorldStore(false), "the store is bound again")
        local loaded, pending = Persistence.restore(nil)
        check(loaded and pending == 0, "level " .. level .. " loads: " .. tostring(pending))
        check(not Persistence.isSubsystemQuarantined("factions"), "the households are not set aside")
        check(same(carried(), packed(level)), "level " .. level .. " comes back exactly, load " .. load)
    end
end

print("Sleeping household inventory harness PASS: " .. tostring(checks) .. " checks")
