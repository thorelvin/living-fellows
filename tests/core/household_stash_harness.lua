-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Factions, Stash = SC.Factions, SC.HouseholdStash
local checks = 0
local function check(condition, detail)
    checks = checks + 1
    assert(condition, "household stash check " .. checks .. ": " .. detail)
end

local document = { schema = 2, sequence = 12, order = {}, groups = {} }
for index = 1, 12 do
    local x = 100 + (index - 1) * 150
    local id = "household-test-" .. index
    document.order[index] = id
    document.groups[id] = {
        id = id, name = "Household " .. index, lifecycle = "settled",
        standing = "Tolerated", archetype = "barricaded_household", discovered = true,
        createdDay = 4,
        house = {
            id = "house:" .. index, bounds = { x1 = x - 1, x2 = x + 1, y1 = 0, y2 = 3 },
            anchor = { x = x, y = 1, z = 0 }, interior = {{ x = x, y = 1, z = 0 }},
            openings = {{ x = x, y = 0, z = 0, objectIndex = 0, kind = "door" }},
        },
        members = {{ key = "member-1", role = "leader", alive = true,
            identity = { forename = "Test", surname = "Resident", gender = "male" } }},
        request = { kind = "food", status = "available", required = {}, reward = {} },
        jobs = {}, offenses = {}, history = {},
    }
end
check(Factions.restore(document), "existing twelve groups restore")
check(Factions.count("barricaded_household") == 12, "twelve active houses")
check(Factions.count("barricaded_household", {x = 100, y = 1}) == 3, "300 tile boundary is included")
check(Factions.count("barricaded_household", {x = 99, y = 1}) == 2, "301 tile house is excluded")
SC.Config._setForTests("factionEnabled", true)
SC.Actor = { checkBridge = function() return true end }
SC.GameplayUtil.position = function(subject) return subject.x, subject.y, subject.z end
local player = { x = 100, y = 1, z = 0 }
local okay, reason = Factions.productionPulse(player)
check(not okay and reason == "faction_world_cap_reached", "twelve prevent another production spawn")
local group = Factions.group(document.order[1])
check(Factions.beginHouseholdDeparture(group), "ignored supply collapse frees a claim")
check(Factions.count("barricaded_household") == 11 and Factions.atPosition(player) == nil,
    "abandoned site no longer counts or owns the house")
check(Factions.restore(Factions.export()), "pending physical departure survives save")
SC.Config._setForTests("factionMaxHouseholds", 2)
okay, reason = Factions.productionPulse(player)
check(not okay and reason == "faction_cap_reached", "two nearby houses prevent a third under sandbox cap")
group = Factions.group(document.order[2])
local locator = { x = 250, y = 1, z = 0, objectIndex = 0, containerType = "crate" }
local loaded, failing, additions, refreshed = true, false, 0, 0
local contents = {}
local container = { getType = function() return "crate" end }
local data = {}
local holder = { getContainer = function() return container end,
    hasModData = function() return data.LF_HouseholdStash ~= nil end, getModData = function() return data end }
local objects = { holder }
SC.GameplayUtil = {
    squareObjects = function(_, visit) for index, object in ipairs(objects) do visit(object, index - 1) end end,
    gridSquare = function() if loaded then return {} end end,
    call = function(object, method)
        if object and type(object[method]) == "function" then return object[method](object), true end
    end,
    modData = function(object) return object:getModData() end,
    inventoryItems = function(_, limit)
        local result = {}
        for index = 1, math.min(limit, #contents) do result[index] = contents[index] end
        return result
    end,
    stableHash = function() return 1 end,
    containerHasRoom = function() return true end,
    containerContainsIdentity = function(_, item)
        for _, entry in ipairs(contents) do if entry == item then return true end end
        return false
    end,
    addItem = function(_, item)
        if failing and additions == 1 then return false end
        additions = additions + 1
        contents[#contents + 1] = item
        return true
    end,
    refreshContainerVisuals = function() refreshed = refreshed + 1 end,
}
function instanceItem(kind)
    local modData = {}
    return { kind = kind, hasModData = function() return modData.LF_HouseholdStock ~= nil end,
        getModData = function() return modData end }
end
check(Stash.choose(group, locator) and Stash.validate(group), "real furniture binding is schema-valid")
check(Stash.container(group) == container, "resolves the tagged native furniture")
local unrelated = { getContainer = function() return { getType = function() return "crate" end } end }
objects = { unrelated }
local missing, missingReason = Stash.container(group)
check(not missing and missingReason == "household_stash_missing", "same tile and furniture type cannot impersonate holder")
objects = { unrelated, holder }
check(Stash.container(group) == container, "same furniture survives changed native list index")
loaded = false
local closed, closedReason = Stash.restock(group, 5, player)
check(not closed and closedReason == "household_stash_unloaded" and additions == 0
    and group.stash.lastRestockDay == 3, "unloaded house consumes no restock budget")
loaded = true
group.life = { personality = { primary = "Resourceful" } }
failing = true
check(not Stash.restock(group, 5, player) and additions == 1 and group.stash.lastRestockDay == 3,
    "failed addition leaves same day's work pending")
failing = false
check(Stash.restock(group, 6, player) and #contents == 9 and refreshed == 1 and group.stash.lastRestockDay == 6,
    "next-day retry adds nine items for three Resourceful days without counting interrupted work twice")
check(not Stash.restock(group, 6, player) and #contents == 9, "same day never refills twice")
check(Stash.restock(group, 12, player) and #contents == 10, "catches up within one-member capacity")
group.members[1].alive = false
check(not Stash.restock(group, 14, player), "no stock generated by a household without residents")

-- The stash furniture goes missing: the household checks again half a
-- minute later, then takes the best other container in the house and
-- restocks from the day it had reached.
do
    local worldHour = 13 * 24 + 6
    local previousTime = getGameTime
    getGameTime = function() return { getWorldAgeHours = function() return worldHour end } end
    group.members[1].alive = true
    local building = { getDef = function() return {
        getX = function() return 249 end, getY = function() return 0 end,
        getX2 = function() return 251 end, getY2 = function() return 3 end } end }
    local shelf = { items = {}, getType = function() return "cabinet" end }
    local shelfData = {}
    local shelfHolder = { getContainer = function() return shelf end,
        hasModData = function() return shelfData.LF_HouseholdStash ~= nil end, getModData = function() return shelfData end }
    local fridge = { items = {}, getType = function() return "fridge" end }
    local fridgeHolder = { getContainer = function() return fridge end,
        hasModData = function() return false end, getModData = function() return {} end }
    local squares = {}
    local function squareAt(x, y, z)
        local key = x .. ":" .. y .. ":" .. z
        squares[key] = squares[key] or { x = x, y = y, z = z, objects = {},
            getBuilding = function() return building end }
        return squares[key]
    end
    squareAt(250, 1, 0).objects = {}
    squareAt(249, 0, 0).objects = { fridgeHolder }
    squareAt(251, 3, 0).objects = { shelfHolder }
    local priorUtil = SC.GameplayUtil
    local util = {}
    for key, value in pairs(priorUtil) do util[key] = value end
    util.gridSquare = function(x, y, z) return squareAt(x, y, z or 0) end
    util.squareObjects = function(square, visit)
        for index, object in ipairs(square.objects or {}) do visit(object, index - 1) end
    end
    util.inventoryItems = function(target, limit)
        local result = {}
        for index = 1, math.min(limit, #(target.items or {})) do result[index] = target.items[index] end
        return result
    end
    util.addItem = function(target, item)
        target.items = target.items or {}
        target.items[#target.items + 1] = item
        return true
    end
    util.containerContainsIdentity = function(target, item)
        for _, entry in ipairs(target.items or {}) do if entry == item then return true end end
        return false
    end
    local clock = 1000
    util.nowMs = function() return clock end
    SC.GameplayUtil = util
    local priorInstance = instanceItem
    instanceItem = function(kind)
        local item = priorInstance(kind)
        item.getFullType = function() return kind end
        item.getContainer = function() return shelf end
        return item
    end
    local before = group.stash
    check(before.lastRestockDay == 12 and Stash.container(group) == nil, "the old stash furniture is gone")
    for pass = 0, 6 do Factions.restockHousehold(group, player, 1000 + pass) end
    check(group.stash == before and #shelf.items == 0,
        "one missing look keeps the old stash; furniture can be gone for a moment")
    Factions.restockHousehold(group, player, 20000)
    check(group.stash == before, "the second look waits half a minute")
    SC.Trade = { hasPendingFaction = function(id) return id == group.id end }
    for pass = 0, 6 do Factions.restockHousehold(group, player, 31000 + pass) end
    check(group.stash == before, "a stash trade still under way keeps the old stash")
    SC.Trade = nil
    Factions.restockHousehold(group, player, 62000)
    for pass = 1, 6 do Factions.restockHousehold(group, player, 62000 + pass) end
    check(group.stash ~= before and Stash.validate(group) and group.stash.locator.x == 251
        and group.stash.locator.y == 3 and group.stash.locator.containerType == "cabinet"
        and group.stash.identity == before.identity,
        "after the second look the house picks its other cabinet, never the fridge")
    check(Stash.container(group) == shelf and shelfData.LF_HouseholdStash == before.identity,
        "the new cabinet is tagged as the household's stash")
    check(group.stash.lastRestockDay == 13 and #shelf.items == 3,
        "restocking carries on from day 12: one day's three items, not a full shelf")

    -- A restock while the player has the shelf open counts as the
    -- household's own stock. Taking one of the new items is theft.
    local inventory = { items = {} }
    local thief = { x = 250, y = 1, z = 0, getInventory = function() return inventory end }
    local listed = { size = function() return #shelf.items end,
        get = function(_, index) return shelf.items[index + 1] end }
    shelf.getItems = function() return listed end
    shelf.getSourceGrid = function() return squareAt(251, 3, 0) end
    util.position = function(subject) return subject.x, subject.y, subject.z end
    clock = 62000
    check(Factions.observeContainerOpened(shelf, thief), "the player opens the household's shelf")
    worldHour = 14 * 24 + 6
    local restocked, _, added = Stash.restock(group, 14, thief)
    check(restocked and added == 3 and #shelf.items == 6, "the next day's restock lands while the shelf is open")
    local taken = table.remove(shelf.items, 4)
    taken.getContainer = function() return inventory end
    inventory.items[1] = taken
    local offenses = #group.offenses
    Factions._observeContainerTransfersForTests(63000)
    check(#group.offenses == offenses + 1 and group.offenses[#group.offenses].kind == "theft",
        "taking a freshly restocked item from the open shelf is noticed as theft")
    SC.GameplayUtil = priorUtil
    instanceItem = priorInstance
    getGameTime = previousTime
end
-- The planks for boarding up: a couple on the person, the rest in the house.
do
    local priorUtil, priorGroups = SC.GameplayUtil, SC.AddonGroups
    local items, stuck = {}, false
    local function make(kind, held) return { getFullType = function() return kind end, isEquipped = function() return held == true end } end
    local bag = { Remove = function(_, item)
        for index, entry in ipairs(items) do if entry == item and not stuck then table.remove(items, index) return end end
    end, AddItem = function(_, kind) items[#items + 1] = make(kind) return items[#items] end }
    SC.GameplayUtil = { inventory = function() return bag end, inventoryItems = function() local copy = {} for index, entry in ipairs(items) do copy[index] = entry end return copy end,
        call = function(target, name, ...) return target[name](target, ...) end,
        inventoryContains = function(_, item) for _, entry in ipairs(items) do if entry == item then return true end end return false end }
    local function planks() local n = 0 for _, item in ipairs(items) do if item.getFullType() == "Base.Plank" then n = n + 1 end end return n end
    local home, person = { archetype = "barricaded_household" }, { key = "member-1" }
    local inHand = make("Base.Plank", true)
    items[1] = make("Base.Hammer")
    for _ = 1, 15 do items[#items + 1] = make("Base.Plank") end
    items[#items + 1] = inHand
    Stash.balanceBoards(home, person, {})
    check(planks() == 2 and person.boards == 14 and #items == 3, "two of sixteen planks stay on the person: " .. planks())
    check(items[#items] == inHand, "the one in their hands among them")
    Stash.balanceBoards(home, person, {})
    check(planks() == 2 and person.boards == 14, "a second look changes nothing")
    Stash.balanceBoards(home, person, {}, 4)
    check(planks() == 4 and person.boards == 12, "a window that needs four gets four")
    items = { make("Base.Hammer") }
    for _ = 1, 9 do
        Stash.balanceBoards(home, person, {}, 2)
        items = { make("Base.Hammer") }
    end
    Stash.balanceBoards(home, person, {}, 2)
    check(planks() == 0 and person.boards == nil, "and the store runs out after its own planks")
    person.boards = "many"
    Stash.balanceBoards(home, person, {})
    check(planks() == 0 and person.boards == nil, "a malformed store is empty")
    for _ = 1, 5 do items[#items + 1] = make("Base.Plank") end
    stuck = true
    Stash.balanceBoards(home, person, {})
    check(planks() == 5 and person.boards == nil, "a plank that will not leave the bag is not counted twice")
    stuck = false
    SC.AddonGroups = { memberSetup = function() return { kit = { "Base.Plank" } } end }
    home.addon = { id = "kin.a:x" }
    Stash.balanceBoards(home, person, {})
    check(planks() == 5, "an add-on's kit is left alone")
    home.addon, home.archetype = nil, "bandit_camp"
    Stash.balanceBoards(home, person, {})
    check(planks() == 5, "and so is a camp")
    SC.GameplayUtil, SC.AddonGroups = priorUtil, priorGroups
end
print("HOUSEHOLD_STASH_PASS checks=" .. checks)
