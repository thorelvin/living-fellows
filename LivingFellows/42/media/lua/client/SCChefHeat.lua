-- SPDX-License-Identifier: MIT
-- Camp equipment and supplies inspected by the existing Chef job.
if type(require) == "function" then
    pcall(require, "Camping/CCampfireSystem")
    pcall(require, "Camping/ISCampingMenu")
end

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Heat = {}
SC.ChefHeat = Heat

local function U() return SC.GameplayUtil end
local function call(value, method, ...)
    if value == nil then return nil end
    return (U().call(value, method, ...))
end

local function coord(value)
    local x, y, z = U().position(value)
    if x == nil or y == nil or z == nil then return nil end
    return { x = math.floor(x), y = math.floor(y), z = math.floor(z) }
end

local function distance(a, b)
    return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y))
end

function Heat.point(value)
    return coord(value)
end

function Heat.samePlace(a, b)
    return a and b and a.z == b.z and a.x == b.x and a.y == b.y
end

function Heat.square(ref)
    return ref and U().gridSquare(ref.x, ref.y, ref.z)
end

local function onFire(square)
    return call(square, "haveFire") == true
end

local function hasClass(object, name)
    return object ~= nil and type(instanceof) == "function" and instanceof(object, name)
end

local function campfireOnSquare(square)
    local system = CCampfireSystem and CCampfireSystem.instance
    local fire = call(system, "getLuaObjectOnSquare", square)
    local object = fire and (call(fire, "getIsoObject") or call(fire, "getObject"))
    if not object or call(object, "getSquare") ~= square then return nil end
    local container = call(object, "getContainer")
    if not container then return nil end
    return { kind = "campfire", fire = fire, object = object, container = container, square = square }
end

local function bbqOnSquare(square, exact)
    local result
    U().squareObjects(square, function(object)
        if (exact == nil or exact == object) and hasClass(object, "IsoBarbecue") then
            local container = call(object, "getContainer")
            if container then
                result = { kind = "bbq", object = object, container = container, square = square }
                return false
            end
        end
    end, 48)
    return result
end

function Heat.onSquare(square, exact)
    if not square then return nil end
    local fire = campfireOnSquare(square)
    if fire and (not exact or exact == fire.object) then return fire end
    return bbqOnSquare(square, exact)
end

function Heat.current(cooker)
    return cooker and Heat.onSquare(cooker.square, cooker.object) ~= nil
end

function Heat.identify(cooker)
    local record = cooker and SC.BaseLife.describeObject(cooker.object, true)
    if not record then return nil end
    record.kind = cooker.kind
    return record
end

function Heat.resolve(record)
    if not record then return nil, "chef_cooker_unidentified" end
    local square = Heat.square(record)
    if not square then return nil, "chef_cooker_unloaded" end
    local object = SC.BaseLife.resolveObject(record)
    if not object then return nil, "chef_cooker_replaced" end
    local cooker = Heat.onSquare(square, object)
    if not cooker then return nil, "chef_cooker_synchronizing" end
    if cooker.kind ~= record.kind then return nil, "chef_cooker_replaced" end
    return cooker
end

function Heat.lit(cooker)
    if cooker.kind == "campfire" then
        call(cooker.fire, "updateFromIsoObject")
        return cooker.fire.isLit == true
    end
    return call(cooker.object, "isLit") == true
end

function Heat.propane(cooker)
    return cooker.kind == "bbq" and call(cooker.object, "isPropaneBBQ") == true
end

function Heat.fuel(cooker)
    return cooker.kind == "campfire" and (tonumber(cooker.fire.fuelAmt) or 0)
        or (tonumber(call(cooker.object, "getFuelAmount")) or 0)
end

function Heat.working(cooker)
    if not Heat.current(cooker) then return false end
    if not Heat.lit(cooker) then return false end
    if Heat.propane(cooker) then return call(cooker.object, "hasFuel") == true end
    return Heat.fuel(cooker) > 0
end

function Heat.raining()
    local climate = type(getClimateManager) == "function" and getClimateManager()
    return call(climate, "isRaining") == true
end

local function age()
    local time = type(getGameTime) == "function" and getGameTime()
    return tonumber(call(time, "getWorldAgeHours"))
end

function Heat.gameMinute()
    local hours = age()
    return hours and hours * 60 or nil
end

function Heat.access(cooker, actor)
    local square = cooker.square
    local point = coord(square)
    if not point then return false, {} end
    local _, targets = U().directInteractionAccess(actor, cooker.object or square)
    local usable = {}
    for _, target in ipairs(targets or {}) do
        local stand = coord(target)
        if stand and stand.z == point.z and not Heat.samePlace(stand, point)
            and distance(stand, point) == 1 and not onFire(target) then
            if U().sameSquare(actor, target) then return true, { target } end
            usable[#usable + 1] = target
        end
    end
    return false, usable
end

function Heat.exactAt(cooker, actor)
    return (Heat.access(cooker, actor))
end

local function activePyre(square)
    return call(square, "haveFire") == true and SC.BaseLife.isInside(square, "pyre") == true
end

local function obstacle(square)
    if call(square, "getVehicleContainer") ~= nil then return true end
    local floor = call(square, "getFloor")
    local found = false
    U().squareObjects(square, function(object)
        if object == floor then return end
        local sprite = call(object, "getSprite")
        local props = call(sprite, "getProperties")
        local name = tostring(call(sprite, "getName") or "")
        found = hasClass(object, "IsoDoor") or hasClass(object, "IsoWindow")
            or hasClass(object, "IsoTree") or hasClass(object, "IsoThumpable")
            or name:find("^walls_") ~= nil or name:find("^fencing_") ~= nil
            or IsoFlagType and (call(props, "has", IsoFlagType.collideN) == true
                or call(props, "has", IsoFlagType.collideW) == true)
        if found then return false end
    end, 48)
    return found
end

function Heat.bareGround(square)
    if not square or call(square, "isOutside") ~= true
        or call(square, "getRoom") ~= nil or call(square, "isSolidTrans") == true then return false end
    local floor = call(square, "getFloor")
    local sprite = call(floor, "getSprite")
    local name = tostring(call(sprite, "getName") or "")
    if not name:find("^blends_natural_") then return false end
    local occupied = false
    U().squareObjects(square, function(object)
        if object ~= floor then
            occupied = true
            return false
        end
    end, 48)
    return not occupied and (not U().listSize or U().listSize(call(square, "getWorldObjects")) == 0)
end

local function accidentalFire(square)
    if not onFire(square) then return false end
    local cooker = campfireOnSquare(square)
    if not cooker or not Heat.lit(cooker) then return true end
    local sawPermanent, unsafe = false, false
    U().squareObjects(square, function(object)
        if hasClass(object, "IsoFire") then
            if call(object, "isPermanent") == true then
                sawPermanent = true
            else
                unsafe = true
                return false
            end
        end
    end, 48)
    return unsafe or not sawPermanent
end

function Heat.safeFixture(square)
    if not square then return false, "chef_cooker_unloaded" end
    local point = coord(square)
    if not point or call(square, "isOutside") ~= true
        or call(square, "getRoom") ~= nil or not SC.BaseLife.isInside(point) then
        return false, "chef_cooker_outside_camp"
    end
    if activePyre(square) or call(square, "getVehicleContainer") ~= nil or accidentalFire(square) then
        return false, "chef_cooker_unsafe"
    end
    return true
end

local fuelTypes = { ["Base.Log"] = true, ["Base.Plank"] = true,
    ["Base.TreeBranch"] = true, ["Base.TreeBranch2"] = true }

local function containerHasFuel(container, budget, depth)
    local items = call(container, "getItems")
    if not items or depth < 1 or U().listSize(items) > budget.left then return true end
    for _, item in ipairs(U().inventoryItems(container, budget.left)) do
        budget.left = budget.left - 1
        local kind = U().itemType(item)
        local fluid = call(item, "getFluidContainer")
        local petrol = fluid and Fluid and Fluid.Petrol and call(fluid, "contains", Fluid.Petrol) == true
        if petrol or fuelTypes[kind] or kind == "Base.Charcoal"
            or kind == "Base.PropaneTank" and (tonumber(call(item, "getCurrentUses")) or 0) > 0 then
            return true
        end
        local inner = call(item, "getInventory")
        if inner and containerHasFuel(inner, budget, depth - 1) then return true end
    end
    return false
end

local function hasStoredFuel(square)
    local found = false
    local budget = { left = 100 }
    U().squareObjects(square, function(object)
        if hasClass(object, "IsoBarbecue") and call(object, "hasFuel") == true then found = true; return false end
        local count = tonumber(call(object, "getContainerCount"))
        if count and count > 8 then found = true; return false end
        if count and count > 0 then
            for index = 0, count - 1 do
                local container = call(object, "getContainerByIndex", index)
                if not container or containerHasFuel(container, budget, 4) then found = true; return false end
            end
        else
            local container = call(object, "getContainer")
            if container and containerHasFuel(container, budget, 4) then found = true; return false end
        end
    end, 48)
    return found
end

function Heat.safeBuild(square)
    local safe, reason = Heat.safeFixture(square)
    if not safe then return false, reason end
    local point = coord(square)
    if point.z ~= 0 then return false, "chef_cooker_not_ground_level" end
    if not Heat.bareGround(square) then return false, "chef_cook_ground_occupied" end
    for dy = -2, 2 do
        for dx = -2, 2 do
            local near = U().gridSquare(point.x + dx, point.y + dy, point.z)
            if not near then return false, "chef_cook_clearance_unloaded" end
            if call(near, "isOutside") ~= true or call(near, "getBuilding") ~= nil
                or obstacle(near) or activePyre(near) or onFire(near) or hasStoredFuel(near) then
                return false, "chef_cook_clearance"
            end
        end
    end
    for _, storage in ipairs(SC.BaseLife.storageRows(nil, false)) do
        if storage.z == point.z and distance(point, storage) < 3 then
            if not SC.BaseLife.resolveContainer(storage) then return false, "chef_cook_clearance_unloaded" end
            if storage.category == "fuel" then return false, "chef_cook_clearance" end
        end
    end
    return true
end

function Heat.sorted(actor, rows, squareOf)
    local output, origin = {}, coord(actor)
    if not origin then return output end
    for _, row in ipairs(rows) do
        local point = coord(squareOf(row))
        if point then output[#output + 1] = { row = row, point = point, distance = distance(origin, point) } end
    end
    table.sort(output, function(a, b)
        if a.distance ~= b.distance then return a.distance < b.distance end
        if a.point.x ~= b.point.x then return a.point.x < b.point.x end
        return a.point.y < b.point.y
    end)
    return output
end

local kindlingTypes = { ["Base.WoodenStick"] = true, ["Base.WoodenStick2"] = true,
    ["Base.TreeBranch"] = true, ["Base.TreeBranch2"] = true }
local tinderTypes = { ["Base.Newspaper"] = true, ["Base.Magazine"] = true,
    ["Base.ComicBook"] = true, ["Base.PaperNapkins"] = true,
    ["Base.SheetPaper2"] = true, ["Base.SheetPaper"] = true,
    ["Base.PaperScraps"] = true, ["Base.PaperTowel"] = true }

local function stockPredicate(name, item)
    if not ISCampingMenu or not ISCampingMenu[name] then return false end
    local success, accepted = pcall(ISCampingMenu[name], item)
    return success and accepted == true
end

function Heat.duration(item)
    if not ISCampingMenu or not ISCampingMenu.getFuelDurationForItem then return 0 end
    local success, result = pcall(ISCampingMenu.getFuelDurationForItem, item)
    return success and (tonumber(result) or 0) or 0
end

function Heat.supplyKind(item, kind)
    local itemType = U().itemType(item)
    if kind == "stone" then return itemType == "Base.Stone2" end
    if kind == "fuel" then return fuelTypes[itemType] == true and stockPredicate("isValidFuel", item) end
    if kind == "plank" then return itemType == "Base.PercedWood" end
    if kind == "stick" then return kindlingTypes[itemType] == true end
    if kind == "igniter" then
        return ((itemType == "Base.Lighter" or itemType == "Base.Matches")
            or ItemTag and ItemTag.START_FIRE and call(item, "hasTag", ItemTag.START_FIRE) == true)
            and (tonumber(call(item, "getCurrentUses")) or 0) > 0
    end
    if kind == "petrol" then return stockPredicate("isPetrol", item) end
    if kind == "tinder" then
        return tinderTypes[itemType] == true
            and (tonumber(call(item, "getLvlSkillTrained")) or -1) <= 0
            and U().listSize(call(item, "getTeachedRecipes")) == 0
            and stockPredicate("isValidTinder", item)
    end
    return false
end

function Heat.operation(cooker, suffix)
    if Heat.propane(cooker) then return "toggle_propane" end
    if suffix == "off" then return "extinguish_" .. cooker.kind end
    if suffix == "fuel" then return "fuel_" .. cooker.kind end
    return "light_" .. cooker.kind .. "_" .. suffix
end
