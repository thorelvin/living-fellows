-- SPDX-License-Identifier: MIT
-- Camp equipment and supplies inspected by the existing Chef job.
if type(require) == "function" then
    pcall(require, "Camping/CCampfireSystem")
    pcall(require, "Camping/ISCampingMenu")
    pcall(require, "TimedActions/ISToggleStoveAction")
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
    local object, reason, complete = SC.BaseLife.resolveObject(record)
    if not object then
        if reason == "object_identity_mismatch" and complete == true then
            return nil, "chef_cooker_replaced"
        end
        return nil, "chef_cooker_synchronizing"
    end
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

-- Oven ownership outlives its cooking receipt, as outdoor fire ownership does.
-- Only a verified native switch records a new source of heat.
function Heat.ovenStatus(stove)
    if not U().instanceOf(stove, "IsoStove") or not call(stove, "getSquare") then
        return nil, "preserve_oven_unavailable"
    end
    local container = call(stove, "getContainer")
    local active = call(stove, "Activated")
    if not container or type(active) ~= "boolean" then return nil, "preserve_oven_unavailable" end
    return { object = stove, container = container, powered = call(container, "isPowered") == true,
        active = active }
end

local function ovenActionAllowed(validate)
    if not validate then return true end
    local okay, allowed = pcall(validate)
    return okay and allowed == true
end

function Heat.toggleOven(actor, stove, enabled, observe, validate, inspect)
    inspect = inspect or Heat.ovenStatus
    local oven, reason = inspect(stove)
    if not oven then return nil, reason end
    if not actor or type(enabled) ~= "boolean" or not ISToggleStoveAction
        or type(ISToggleStoveAction.new) ~= "function" then return nil, "preserve_oven_unavailable" end
    if oven.active == enabled then return nil, "preserve_oven_already_set" end
    if enabled and not oven.powered then return nil, "preserve_oven_no_power" end
    local action = ISToggleStoveAction:new(actor, stove)
    local complete, stop, reported = action.complete, action.stop, false
    local function report(changed, why)
        if reported then return end
        reported = true
        if observe then observe(changed, why) end
    end
    action.complete = function(self)
        if reported then return false end
        local current, why = inspect(stove)
        if not current or current.container ~= oven.container or not ovenActionAllowed(validate) then
            report(false, why or "preserve_oven_changed")
            return false
        end
        if current.active == enabled then
            report(false, "preserve_oven_already_set")
            return false
        end
        if enabled and not current.powered then
            report(false, "preserve_oven_no_power")
            return false
        end
        local called, completed = pcall(complete, self)
        current = inspect(stove)
        if not called or completed ~= true or not current or current.active ~= enabled then
            report(false, "preserve_oven_outcome_unknown")
            return false
        end
        report(true)
        return true
    end
    action.stop = function(self)
        stop(self)
        report(false, "preserve_oven_interrupted")
    end
    return action
end

function Heat.ownedOven(base, stationId)
    for index, record in ipairs(base and base.chefOwnedOvens or {}) do
        if record.station.objectId == stationId then return record, index end
    end
end

function Heat.ovenOccupied(oven, jobId)
    local life = SC.BaseLife
    local base = life.active()
    if not base or not base.chefOwnedOvens or #base.chefOwnedOvens == 0 then return false end
    local exact = life.describeObject(oven, false)
    local record = exact and Heat.ownedOven(base, exact.objectId)
    return record ~= nil and record.jobId ~= jobId
end

local function canRecordOven(base, station, job)
    local old = Heat.ownedOven(base, station.objectId)
    if old then return old.jobId == job.id and old.kind == job.type end
    return #(base.chefOwnedOvens or {}) < SC.BaseLife.OWNED_OVEN_LIMIT
end

local function keepOven(base, station, job)
    if not station.objectId or not canRecordOven(base, station, job) then return false end
    local current = Heat.ownedOven(base, station.objectId)
    if not current then
        base.chefOwnedOvens = base.chefOwnedOvens or {}
        base.chefOwnedOvens[#base.chefOwnedOvens + 1] = {
            station = station, jobId = job.id, kind = job.type, switchedOnAt = Heat.gameMinute() or 0,
        }
    end
    return true
end

function Heat.removeOwnedOven(base, record)
    local current, index = Heat.ownedOven(base, record.station.objectId)
    if current ~= record then return false end
    local job = SC.BaseLife.job(record.jobId)
    if job and job.type == record.kind then
        if record.kind == "preserve" and job.target.station
            and job.target.station.objectId == record.station.objectId then
            job.target.ovenOwned = nil
        elseif record.kind == "cook" and (not job.target.ownedOven
            or job.target.ownedOven.objectId == record.station.objectId) then
            job.target.ownOven, job.target.ownedOven = nil, nil
        end
    end
    table.remove(base.chefOwnedOvens, index)
    return true
end

function Heat.proveOvenOff(oven, job)
    local life = SC.BaseLife
    local base = life.active()
    if not base or not base.chefOwnedOvens or #base.chefOwnedOvens == 0 then return end
    local station = life.describeObject(oven, false)
    local record = station and Heat.ownedOven(base, station.objectId)
    if record and record.jobId == job.id and call(oven, "Activated") == false then
        Heat.removeOwnedOven(base, record)
    end
end

function Heat.ownedToggle(actor, stove, enabled, job, station, observe, validate, inspect)
    local life = SC.BaseLife
    local base = life.active()
    station = station or life.describeObject(stove, true)
    if not base or not station or not station.objectId or life.resolveObject(station) ~= stove then
        return nil, "chef_cooker_unidentified"
    end
    local function current()
        local other = Heat.ownedOven(base, station.objectId)
        return life.active() == base and life.resolveObject(station) == stove and validate()
            and (not other or other.jobId == job.id and other.kind == job.type)
            and (not enabled or canRecordOven(base, station, job))
    end
    if enabled and not canRecordOven(base, station, job) then return nil, "preserve_oven_unavailable" end
    return Heat.toggleOven(actor, stove, enabled, function(done, reason)
        if done and enabled then
            keepOven(base, station, job)
        elseif not enabled and (done or reason == "preserve_oven_already_set") then
            Heat.proveOvenOff(stove, job)
        end
        if observe then observe(done, reason, station) end
    end, current, inspect)
end

function Heat.ovenReceipt(base, record)
    local life = SC.BaseLife
    local object, reason, complete = life.resolveObject(record.station)
    if not object then
        if reason == "object_identity_mismatch" and complete == true then Heat.removeOwnedOven(base, record) end
        return nil, reason
    end
    local status = Heat.ovenStatus(object)
    if status and not status.active then
        Heat.removeOwnedOven(base, record)
        return nil, "preserve_oven_already_set"
    end
    return status, status == nil and "preserve_oven_unavailable" or nil
end

-- Legacy meal saves contain coordinates but no stable oven identity. Adopt
-- them only when one oven on that square still holds the exact marked meal.
function Heat.recoverLegacyOven(base, job)
    local target = job.target
    if type(target) ~= "table" then return end
    if job.type == "preserve" and target.ovenOwned == true and target.method == "jar" and target.station then
        return keepOven(base, target.station, job)
    end
    if job.type ~= "cook" or target.ownOven ~= true then return end
    if target.ownedOven then return keepOven(base, target.ownedOven, job) end
    local square = target.ownedOvenX and U().gridSquare(target.ownedOvenX, target.ownedOvenY, target.ownedOvenZ)
    if not square then return end
    local found, count = nil, 0
    U().squareObjects(square, function(object)
        local status = Heat.ovenStatus(object)
        if status and status.active then
            for _, item in ipairs(U().inventoryItems(status.container, 500)) do
                local data = U().modData(item)
                if data and (data.SC_ChefJobId == job.id or data.SC_ChefPrepJobId == job.id) then
                    found, count = object, count + 1
                    break
                end
            end
        end
    end, 48)
    local exact = count == 1 and SC.BaseLife.describeObject(found, true)
    if exact then return keepOven(base, exact, job) end
end

function Heat.ownedOvensPending(base)
    for index = #(base.chefOwnedOvens or {}), 1, -1 do
        local record = base.chefOwnedOvens[index]
        Heat.ovenReceipt(base, record)
        if Heat.ownedOven(base, record.station.objectId) == record then return true end
    end
    return false
end

function Heat.ovenOrphaned(base, record)
    local life = SC.BaseLife
    local job = life.job(record.jobId)
    if not job or job.type ~= record.kind then return true end
    local worker = job.reservedBy or job.assignedId
    local resident = worker and life.resident(worker)
    if resident and resident.baseId == base.id and resident.duty == true and resident.role == "chef"
        and not SC.Lifecycle.isGone(worker) and U().resolveActor(worker)
        and life.workPermitted(worker, job) then
        record.orphanSince = nil
        return false
    end
    if not life.hasAvailableChef(base.id) then return true end
    local minute = Heat.gameMinute()
    if not minute then return true end
    if not record.orphanSince or minute < record.orphanSince then record.orphanSince = minute end
    return minute - record.orphanSince >= 3
end

function Heat.ovenCleanupCandidate(base, scheduled)
    for index = #(base.chefOwnedOvens or {}), 1, -1 do
        local record = base.chefOwnedOvens[index]
        if not scheduled[record.station.objectId] and Heat.ovenOrphaned(base, record)
            and Heat.ovenReceipt(base, record) then return record end
    end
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
    local predicate = ISCampingMenu[name]
    local success, accepted = pcall(predicate, item)
    if not success and type(predicate) == "function" and SC.Call and type(SC.Call.logEngineFailure) == "function" then
        SC.Call.logEngineFailure(name, accepted)
    end
    return success and accepted == true
end

function Heat.duration(item)
    if SC.Custody and SC.Custody.noteProtected(item) then return 0 end
    if not ISCampingMenu or not ISCampingMenu.getFuelDurationForItem then return 0 end
    local success, result = pcall(ISCampingMenu.getFuelDurationForItem, item)
    return success and (tonumber(result) or 0) or 0
end

function Heat.supplyKind(item, kind)
    if SC.Custody and SC.Custody.noteProtected(item) then return false end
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
            and U().listSize(call(item, "getLearnedRecipes")) == 0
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
