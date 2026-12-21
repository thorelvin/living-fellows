-- SPDX-License-Identifier: MIT
-- Camp demand policy. The trap craft worker owns exact inputs, native work,
-- and the return of borrowed items; this module only decides what to make.
local SC = LivingFellows
local Camp = {}
SC.CampCraft = Camp

local roles = {
    trapper = { "CraftTwine" },
    forager = { "CraftTwine", "CraftRope" },
    medic = { "MakeSplint", "MakePlantainPoultice", "MakeComfreyPoultice", "MakeWildGarlicPoultice" },
    guard = { "CarveSpear" },
}
local dogbane = { ["Base.Dogbane"] = true }
local recipes = {
    CraftTwine = { output = "Base.Twine", category = "crafting", cap = 4, surface = true,
        minimum = "Base.Dogbane", amount = 1, materials = dogbane },
    CraftRope = { output = "Base.Rope", category = "crafting", cap = 2, surface = true,
        minimum = "Base.Dogbane", amount = 6, materials = dogbane },
    MakePlantainPoultice = { output = "Base.PlantainCataplasm", category = "medical", cap = 2,
        surface = true, minimum = "Base.Plantain", amount = 5 },
    MakeComfreyPoultice = { output = "Base.ComfreyCataplasm", category = "medical", cap = 1,
        surface = true, minimum = "Base.Comfrey", amount = 5 },
    MakeWildGarlicPoultice = { output = "Base.WildGarlicCataplasm", category = "medical", cap = 2,
        surface = true, minimum = "Base.WildGarlic", amount = 5 },
    MakeSplint = { output = "Base.Splint", category = "medical", cap = 1 },
    CarveSpear = { output = "Base.SpearCrafted", category = "weapons",
        materials = { ["Base.LongStick"] = true, ["Base.Sapling"] = true } },
}
local inputCategories = {
    construction = true, crafting = true, tools = true, general = true,
    weapons = true, medical = true,
}

local function U() return SC.GameplayUtil end
local function Life() return SC.BaseLife end
local function read(object, method, ...) return (U().call(object, method, ...)) end

function Camp.recipesFor(role) return roles[role] end

function Camp.recipe(name) return recipes[name] end

function Camp.allows(role, name)
    for _, recipe in ipairs(roles[role] or {}) do
        if recipe == name then return true end
    end
    return false
end

function Camp.stockCategory(category) return inputCategories[category] == true end

-- Stock forecasts use four marked endpoints per pass. The exact-input
-- selection is a separate bounded item scan; caps never use carried gear.
function Camp.beginDemand(names)
    local demand = { index = 1, counts = {}, available = {}, deposits = {} }
    local needsStock = false
    for _, name in ipairs(names) do
        local recipe = recipes[name]
        if recipe and recipe.cap then
            needsStock = true
            demand.counts[recipe.output] = 0
            demand.deposits[recipe.category] = false
            if recipe.minimum then demand.available[recipe.minimum] = 0 end
        end
    end
    demand.rows = needsStock and Life().storageRows() or {}
    return demand
end

function Camp.advanceDemand(demand)
    local stop = math.min(#demand.rows, demand.index + 3)
    for index = demand.index, stop do
        local row = demand.rows[index]
        if inputCategories[row.category] and Life().storage(row.id) == row then
            local container = Life().resolveContainer(row)
            if container then
                for fullType in pairs(demand.counts) do
                    demand.counts[fullType] = demand.counts[fullType]
                        + Life().availableCountExact(row, fullType, true, container)
                end
                if Life().withdrawable(row) then
                    for fullType in pairs(demand.available) do
                        demand.available[fullType] = demand.available[fullType]
                            + Life().availableCountExact(row, fullType, false, container)
                    end
                end
                local category = row.category
                if (category == "general" or demand.deposits[category] == false)
                    and Life().storageAcceptsDeposit(row, container) == true then
                    demand.deposits[category] = true
                end
            end
        end
    end
    demand.index = stop + 1
    return demand.index > #demand.rows
end

function Camp.depositRows(category)
    local rows = Life().depositStorageRows(category)
    for _, row in ipairs(Life().depositStorageRows("general")) do rows[#rows + 1] = row end
    return rows
end

local function snareWanted(actor, role)
    if not SC.TrapCraftWork.needsTrap() then return false end
    if role == "trapper" then return SC.TrapCraftWork.trapRecipeStatus(actor, "MakeSnareTrap") == true end
    for _, id in ipairs(Life().dutyResidentIds()) do
        local resident = Life().resident(id)
        if resident and resident.role == "trapper" then
            local trapper = U().resolveActor(id)
            if trapper and SC.TrapCraftWork.trapRecipeStatus(trapper, "MakeSnareTrap") == true then return true end
        end
    end
    return false
end

function Camp.unarmed(actor)
    return SC.Combat and SC.Combat.weaponAvailability and select(2, SC.Combat.weaponAvailability(actor)) == 0
end

function Camp.isNeeded(actor, role, name, demand, alreadyBorrowed)
    local recipe = recipes[name]
    if not recipe or not Camp.allows(role, name) or not demand then return false end
    -- The guard keeps the spear. Their own usable loadout is the cap, so
    -- the next unarmed guard can still craft one when this guard is armed.
    if name == "CarveSpear" then return Camp.unarmed(actor) end
    if name == "CraftTwine" and not snareWanted(actor, role) then return false end
    if name == "MakeSplint" and SC.Medical and SC.Medical.hasSplint(actor) == true then return false end
    if not (demand.deposits[recipe.category] or demand.deposits.general)
        or demand.counts[recipe.output] >= recipe.cap then return false end
    return not recipe.minimum or demand.available[recipe.minimum] + (alreadyBorrowed or 0) >= recipe.amount
end

function Camp.validSurface(actor, surface)
    if not surface or read(surface, "isGenericCraftingSurface") ~= true
        or read(actor, "canUseAsGenericCraftingSurface", surface) ~= true then return false end
    local square, at = U().squareOf(surface), U().squareOf(actor)
    local _, _, z = U().position(square)
    local _, _, az = U().position(at)
    return square and at and z == az and Life().isInside(square)
        and U().distance(actor, square) <= 3 and read(at, "canReachTo", square) == true
        and (not Life().outdoorNightRestricted() or Life().isOutdoorSquare(square) == false)
end

-- Reuse the bounded camp room survey already used by the chef. Actors can
-- search while otherwise idle and only get a job when a genuine worktop and
-- its interaction tiles are identified.
function Camp.findSurface(actor, base)
    if not HandcraftLogic then return nil end
    local logic = HandcraftLogic.new(actor, nil, nil)
    local nearby = read(logic, "findCraftSurface", actor, 3)
    if Camp.validSurface(actor, nearby) then return nearby end
    if not SC.ChefWork or not SC.ChefWork.craftSurfaces then return nil end
    local surfaces, done = SC.ChefWork.craftSurfaces(base)
    for _, surface in ipairs(surfaces) do
        local square = U().squareOf(surface)
        if read(surface, "isGenericCraftingSurface") == true and Life().isInside(square)
            and (not Life().outdoorNightRestricted() or Life().isOutdoorSquare(square) == false) then
            local at, stands = U().directInteractionAccess(actor, surface)
            if at or #stands > 0 then return surface end
        end
    end
    return nil, not done
end

SC.provideRole("campRecipes", "CampCraft")
