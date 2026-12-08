-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local camp = SC.CampCraft
local resident, actor = {}, {}
local rows, byId, resolved = {}, {}, 0
local function bin(category, stock, reserve, sealed)
    local row = { id = tostring(#rows + 1), category = category,
        stock = stock or {}, reserve = reserve or {}, sealed = sealed }
    byId[row.id], rows[#rows + 1] = row, row
    return row
end
local dogbane, rope, twine = "Base.Dogbane", "Base.Rope", "Base.Twine"
local splint, plantain, plantainWrap = "Base.Splint", "Base.Plantain", "Base.PlantainCataplasm"
local craft = bin("crafting", { [dogbane] = 4, [rope] = 1 })
bin("general")
bin("tools")
bin("memorial", { [dogbane] = 50, [plantain] = 50 })
local herbs = bin("medical", { [plantain] = 5, [plantainWrap] = 1 })
local last = bin("tools", { [dogbane] = 3 }, { [dogbane] = 1 })
SC.BaseLife = {
    storageRows = function() return rows end,
    storage = function(id) return byId[id] end,
    resolveContainer = function(row) resolved = resolved + 1; return row end,
    withdrawable = function(row) return not row.sealed end,
    availableCountExact = function(row, itemType, includeReserve, container)
        assert(row == container, "demand resolves once per endpoint")
        return math.max(0, (row.stock[itemType] or 0) - (includeReserve and 0 or row.reserve[itemType] or 0))
    end,
    storageAcceptsDeposit = function(row) return not row.full end,
    dutyResidentIds = function() return { "trapper" } end,
    resident = function(id) assert(id == "trapper"); return resident end,
}
SC.GameplayUtil = { resolveActor = function() return actor end }
local trapNeeded, knowledge, armed, hasSplint = false, true, false, false
SC.TrapCraftWork = { needsTrap = function() return trapNeeded end }
SC.NativeActions = { trapRecipeStatus = function() return knowledge end }
SC.Combat = { weaponAvailability = function() return 0, armed and 1 or 0 end }
SC.Medical = { hasSplint = function() return hasSplint end }

local function observed(...)
    local demand = camp.beginDemand({ ... })
    repeat
        local previous = resolved
        local done = camp.advanceDemand(demand)
        assert(resolved - previous <= 4, "demand exceeded four storage rows in one pass")
        if done then return demand end
    until false
end

local demand = camp.beginDemand({ "CraftRope", "MakePlantainPoultice" })
assert(not camp.advanceDemand(demand) and resolved == 3, "memorial skipped and scan yielded after four rows")
assert(camp.advanceDemand(demand) and demand.available[dogbane] == 6
    and demand.available[plantain] == 5, "last shelves and protected reserve counted correctly")
assert(camp.isNeeded(actor, "forager", "CraftRope", demand), "six Dogbane opens the rope recipe")
assert(camp.isNeeded(actor, "medic", "MakePlantainPoultice", demand), "five herbs opens the craft")
assert(not camp.isNeeded(actor, "guard", "MakePlantainPoultice", demand), "wrong role refused")
-- A finished craft needs a marked shelf with room: its own category first,
-- General as the fallback, and never an unrelated category.
for _, row in ipairs(rows) do if row.category == "medical" or row.category == "general" then row.full = true end end
assert(not camp.isNeeded(actor, "medic", "MakePlantainPoultice", observed("MakePlantainPoultice")),
    "no Medical or General room means no poultice")
for _, row in ipairs(rows) do if row.category == "general" then row.full = nil end end
assert(camp.isNeeded(actor, "medic", "MakePlantainPoultice", observed("MakePlantainPoultice")),
    "General room takes a poultice when Medical is full")
for _, row in ipairs(rows) do if row.category == "general" then row.full = true end end
herbs.full = nil
assert(camp.isNeeded(actor, "medic", "MakePlantainPoultice", observed("MakePlantainPoultice")),
    "Medical room alone is enough")
herbs.full = true
for _, row in ipairs(rows) do if row.category == "crafting" or row.category == "tools" then row.full = nil end end
assert(not camp.isNeeded(actor, "medic", "MakePlantainPoultice", observed("MakePlantainPoultice")),
    "Crafting or Tools room does not count for a poultice")
for _, row in ipairs(rows) do row.full = nil end
herbs.stock[plantainWrap], herbs.reserve[plantainWrap] = 2, 2
craft.stock[rope] = 2
assert(not camp.isNeeded(actor, "medic", "MakePlantainPoultice", observed("MakePlantainPoultice")),
    "reserved poultices still count against the camp cap")
assert(not camp.isNeeded(actor, "forager", "CraftRope", observed("CraftRope")), "two rope satisfy the cap")
craft.stock[rope], last.sealed = 1, true
assert(not camp.isNeeded(actor, "forager", "CraftRope", observed("CraftRope")), "deposit-only stock cannot feed the recipe")
assert(camp.isNeeded(actor, "forager", "CraftRope", observed("CraftRope"), 2),
    "two work-owned borrowed Dogbane contribute at dispatch")
local twineStock = observed("CraftTwine")
assert(not camp.isNeeded(actor, "trapper", "CraftTwine", twineStock), "surplus traps suppress twine")
trapNeeded = true
assert(camp.isNeeded(actor, "trapper", "CraftTwine", twineStock), "trapper shortage requests twine")
assert(not camp.isNeeded(actor, "forager", "CraftTwine", twineStock), "no on-duty qualified trapper")
resident.role = "trapper"
assert(camp.isNeeded(actor, "forager", "CraftTwine", twineStock), "forager can cover an on-duty trapper")
knowledge = false
assert(not camp.isNeeded(actor, "forager", "CraftTwine", twineStock), "unknown snare recipe curtails twine")
assert(camp.recipesFor("medic")[1] == "MakeSplint" and not camp.recipe("MakeSplint").surface,
    "the medic's in-hand splint is considered before optional worktop poultices")
assert(camp.isNeeded(actor, "medic", "MakeSplint", observed("MakeSplint")), "medic without splint needs one")
hasSplint = true
assert(not camp.isNeeded(actor, "medic", "MakeSplint", observed("MakeSplint")), "medic kit splint satisfies need")
local spearStock = observed("CarveSpear")
assert(camp.isNeeded(actor, "guard", "CarveSpear", spearStock), "unarmed guard needs a spear")
armed = true
assert(not camp.isNeeded(actor, "guard", "CarveSpear", spearStock), "armed guard skips spear craft")
print("CAMP_CRAFT_DEMAND_PASS")
