-- SPDX-License-Identifier: MIT
-- Camp planning and custody for the stock trap and animal actions.
local SC = LivingFellows
local Trapper = {}
SC.TrapperWork = Trapper

local SITE = "LF_TrapperSite"
local CARRY = "LF_TrapperCarry"
local BODY = "LF_TrapperBody"
local MAX_SITES = 4
local MAX_SCAN = 36
local CARRY_SCAN_LIMIT, BAG_SCAN_LIMIT, BODY_SCAN_LIMIT = 256, 16, 32
local butchered = { rabbit = true, raccoon = true }
local supported = { rabbit = true, raccoon = true, squirrel = true, bird = true }
local nativeMeat = {
    rabdoe = "Base.Rabbitmeat", rabbuck = "Base.Rabbitmeat", rabkitten = "Base.Rabbitmeat",
    raccoonboar = "Base.Smallanimalmeat", raccoonsow = "Base.Smallanimalmeat", raccoonkit = "Base.Smallanimalmeat",
}
local offsets = { { -1, 0 }, { 0, -1 }, { 1, 0 }, { 0, 1 } }
local ring = { { -1, -1 }, { 0, -1 }, { 1, -1 }, { 1, 0 }, { 1, 1 }, { 0, 1 }, { -1, 1 }, { -1, 0 } }
local visits = setmetatable({}, { __mode = "k" })
local scans = setmetatable({}, { __mode = "k" })
local nextJobAt = setmetatable({}, { __mode = "k" })

local function U() return SC.GameplayUtil end
local function Life() return SC.BaseLife end
local function read(object, method, ...) return (U().call(object, method, ...)) end
local function square(at) return U().gridSquare(at.x, at.y, at.z) end
local function key(at) return U().squareKey(at) end
local function inventory(actor) return U().inventory(actor) end

local function listEntries(object, method, limit)
    local list, readable = U().call(object, method)
    if not readable or list == nil then return {}, false end
    local size, sizeKnown = U().call(list, "size")
    if not sizeKnown and type(list) == "table" then size = #list end
    if type(size) ~= "number" or size < 0 or size ~= math.floor(size) then return {}, false end
    local result = {}
    for index = 0, math.min(size, limit) - 1 do
        local value, known = U().call(list, "get", index)
        if not known and type(list) == "table" then value = list[index + 1] end
        if value == nil then return result, false end
        result[#result + 1] = value
    end
    return result, size <= limit
end

-- A missing item is only conclusive after all bounded native container
-- reads succeed. A partial result can still recover an item we found.
local function carriedItems(actor, verifyAll)
    local root = inventory(actor)
    if not root then return {}, false end
    local itemLimit = verifyAll and U().config("persistenceMaxInventoryItems") or CARRY_SCAN_LIMIT
    local bagLimit = verifyAll and itemLimit + 1 or BAG_SCAN_LIMIT
    local items, queue, seen = {}, { root }, { [root] = true }
    local complete = true
    for _, container in ipairs(queue) do
        local entries, readable = listEntries(container, "getItems", itemLimit - #items)
        complete = complete and readable
        for _, item in ipairs(entries) do
            items[#items + 1] = item
            local nested, known = U().containedInventory(item)
            if known and nested and not seen[nested] then
                seen[nested] = true
                if #queue < bagLimit then queue[#queue + 1] = nested
                else complete = false end
            elseif not known and U().instanceOf(item, "InventoryContainer") then
                complete = false
            end
        end
    end
    return items, complete
end

local function hasItem(actor, item)
    if U().inventoryContains(inventory(actor), item) then return true end
    local personal = SC.PersonalItems
    local owner = read(item, "getContainer")
    return owner ~= nil and U().inventoryContains(owner, item)
        and personal and personal.ownedBy and personal.ownedBy(item, actor) == true
end

local function systemRow(system, at)
    local instance = system and system.instance
    if instance then return instance:getLuaObjectAt(at.x, at.y, at.z) end
end

local function trapAt(base, at)
    local trap = systemRow(STrapSystem, at)
    if not trap then return nil end
    local object = trap:getIsoObject()
    local data = object and U().modData(object)
    return trap, object, data and data[SITE] == base.id
end

local function sameOwnedTrap(base, at, trap, object, client)
    local current, nativeObject, owned = trapAt(base, at)
    return current == trap and nativeObject == object and owned == true
        and systemRow(CTrapSystem, at) == client and client:getIsoObject() == object
end

local function ownerName(actor)
    local id = U().idOf(actor)
    return id and ("lf:" .. id) or nil
end

local function setOwnerName(actor)
    local name = ownerName(actor)
    if not name then return false end
    if read(actor, "getUsername") ~= name then U().call(actor, "setUsername", name) end
    return read(actor, "getUsername") == name
end

local function animalKind(trap)
    return type(trap.animal) == "table" and trap.animal.type or nil
end

local function speciesFor(kind, visit)
    for _, species in ipairs(TrapAnimals or {}) do
        if supported[species.type] and (species.traps[kind] or 0) > 0 then visit(species) end
    end
end

local function trapKind(kind)
    local found = false
    speciesFor(kind, function() found = true end)
    return found
end

local function zoneScore(kind, tile)
    local zones = TrapSystem and TrapSystem.getTrapZones(tile) or {}
    local score = 0
    speciesFor(kind, function(species)
        for zone in pairs(zones) do score = math.max(score, species.zone[zone] or 0) end
    end)
    return score
end

local function protectedTile(base, at)
    if Life().atStorageAccess(at) then return true end
    for _, zone in ipairs(base.zones) do
        if zone.kind ~= "area" and at.z == zone.z and at.x >= zone.x1 - 1 and at.x <= zone.x2 + 1
            and at.y >= zone.y1 - 1 and at.y <= zone.y2 + 1 then return true end
    end
    return false
end

local function bareOutdoor(tile)
    if not tile or read(tile, "isOutside") ~= true or read(tile, "HasStairs") == true
        or U().squareStaticBlocker(tile) ~= nil or U().squareOccupyingObject(tile) ~= nil then return false end
    local sprite = read(read(read(tile, "getFloor"), "getSprite"), "getName")
    return type(sprite) == "string" and not sprite:find("blends_street", 1, true)
        and not sprite:find("floors_exterior_street", 1, true)
        and not sprite:find("street_", 1, true)
end

-- A blocking cage must leave a complete walkable ring around its tile.
-- Doors, stairs, storage approaches and marked working zones stay free.
local function campTileAllowed(base, at)
    return Life().withinWorkReach(at) and not protectedTile(base, at)
end

local function clearSite(base, at, tile, allows)
    allows = allows or campTileAllowed
    if not bareOutdoor(tile) or not allows(base, at) then return false end
    if IsoObjectType and read(tile, "has", IsoObjectType.tree) == true then return false end
    local around = {}
    for index, offset in ipairs(ring) do
        local step = { x = at.x + offset[1], y = at.y + offset[2], z = at.z }
        local neighbor = square(step)
        if not bareOutdoor(neighbor) or not allows(base, step) or systemRow(STrapSystem, step)
            or U().edgeBlocked(tile, neighbor) == true then return false end
        around[index] = neighbor
    end
    for index, from in ipairs(around) do
        if U().edgeBlocked(from, around[index % #around + 1]) == true then return false end
    end
    return true
end

local function newScan(base, kind)
    local centers = {}
    for _, zone in ipairs(base.zones) do
        if zone.kind == "area" and zone.z == 0 then
            centers[#centers + 1] = { x = math.floor((zone.x1 + zone.x2) / 2),
                y = math.floor((zone.y1 + zone.y2) / 2) }
            if #centers == 3 then break end
        end
    end
    return { kind = kind, centers = centers, index = 1, checked = {}, candidates = {} }
end

local function separated(sites, at)
    for _, existing in ipairs(sites) do
        if math.max(math.abs(existing.x - at.x), math.abs(existing.y - at.y)) < 3 then return false end
    end
    return true
end

local function gatherCandidates(base, scan, sites)
    local span = 17
    for _ = 1, MAX_SCAN do
        local index = scan.index - 1
        local center = scan.centers[math.floor(index / (span * span)) + 1]
        if not center then
            table.sort(scan.candidates, function(left, right)
                if left.merit ~= right.merit then return left.merit > right.merit end
                return left.order < right.order
            end)
            scan.checked, scan.selection = nil, {}
            for _, at in ipairs(sites) do scan.selection[#scan.selection + 1] = at end
            scan.index = 1
            return
        end
        scan.index = scan.index + 1
        local dx, dy = index % span * 2 - 16, math.floor(index / span) % span * 2 - 16
        local at = { x = center.x + dx, y = center.y + dy, z = 0 }
        if not scan.checked[key(at)] then
            scan.checked[key(at)] = true
            if separated(sites, at) and Life().withinWorkReach(at) and not protectedTile(base, at) then
                local tile = square(at)
                local score = tile and zoneScore(scan.kind, tile) or 0
                if score > 0 then
                    scan.candidates[#scan.candidates + 1] = {
                        at = at, merit = score * 1000 - dx * dx - dy * dy, order = index,
                    }
                end
            end
        end
    end
end

local function scanSite(base, kind, sites)
    local scan = scans[base]
    if not scan or scan.kind ~= kind then scan = newScan(base, kind); scans[base] = scan end
    if not scan.selection then
        gatherCandidates(base, scan, sites)
        return nil, true
    end
    for _ = 1, MAX_SCAN do
        local candidate = scan.candidates[scan.index]
        if not candidate or #scan.selection >= MAX_SITES then
            scans[base] = nil
            if #scan.selection > #sites and Life().setTrapSites(scan.selection) then
                return scan.selection[#sites + 1]
            end
            return nil, false
        end
        scan.index = scan.index + 1
        local at = candidate.at
        if separated(scan.selection, at) and not systemRow(STrapSystem, at) and clearSite(base, at, square(at)) then
            scan.selection[#scan.selection + 1] = at
        end
    end
    return nil, true
end

local function itemCarry(base, item, data)
    data = data or U().modData(item)
    local carry = data and data[CARRY]
    return type(carry) == "table" and carry.base == base.id and carry or nil, data ~= nil
end

function Trapper.reserved(item, data)
    local base = Life() and Life().active()
    local carry = base and itemCarry(base, item, data)
    return carry ~= nil and Life().isTrapSite(carry) == true
end

local function recordCarry(base, item, at, kind, sourceId)
    local data = U().modData(item)
    if not data then return false end
    data[CARRY] = { base = base.id, x = at.x, y = at.y, z = at.z, kind = kind, source = sourceId }
    return true
end

local function carried(actor, base, kind, at)
    for _, item in ipairs(carriedItems(actor)) do
        local carry = itemCarry(base, item)
        if carry and (not kind or carry.kind == kind) and (not at or key(carry) == key(at)) then
            return item, carry
        end
    end
end

local function stockItemAvailable(item, actor)
    local personal = SC.PersonalItems
    return read(item, "isFavorite") ~= true
        and not (personal and personal.isProtected and personal.isProtected(item, actor, "camp_supply"))
end

local function stock(category, test)
    for _, row in ipairs(Life().storageRows(category, true)) do
        local container = Life().resolveContainer(row)
        if container then
            for _, item in ipairs(U().inventoryItems(container, 160)) do
                if stockItemAvailable(item) and test(item, row) then return { item = item, row = row, container = container } end
            end
        end
    end
end

local function usableBait(item, kind, tile, knownZones)
    if not U().instanceOf(item, "Food") or read(item, "isCooked") == true
        or read(item, "haveExtraItems") == true or read(item, "getCustomMenuOption") == "Drink"
        or (tonumber(read(item, "getHungChange")) or 0) >= 0
        or Life().chefSupplyReserved(U().modData(item) or {}) then return false end
    local fullType = U().itemType(item)
    if type(isItemFresh) ~= "function" or isItemFresh(fullType, read(item, "getAge")) ~= true then return false end
    local compatible = false
    local zones = knownZones or TrapSystem.getTrapZones(tile)
    speciesFor(kind, function(species)
        if (species.baits[fullType] or 0) > 0 then
            for zone in pairs(zones) do
                if (species.zone[zone] or 0) > 0 then compatible = true end
            end
        end
    end)
    return compatible
end

local function enoughBait(fullType)
    local count = 0
    for _, category in ipairs({ "food", "fresh_food" }) do
        for _, row in ipairs(Life().storageRows(category, true)) do
            count = count + Life().availableCountExact(row, fullType)
            if count > 1 then return true end
        end
    end
    return false
end

local function baitStock(kind, tile, knownZones)
    local best, bestAge = nil, -math.huge
    local enough = {}
    local zones = knownZones or TrapSystem.getTrapZones(tile)
    for _, category in ipairs({ "food", "fresh_food" }) do
        for _, row in ipairs(Life().storageRows(category, true)) do
            local container, available = Life().resolveContainer(row), {}
            if container then
                for _, item in ipairs(U().inventoryItems(container, 160)) do
                    if stockItemAvailable(item) and usableBait(item, kind, tile, zones) then
                        local fullType = U().itemType(item)
                        if enough[fullType] == nil then enough[fullType] = enoughBait(fullType) end
                        if available[fullType] == nil then
                            available[fullType] = Life().availableCountExact(row, fullType) > 0
                        end
                        local age = tonumber(read(item, "getAge")) or 0
                        local freshDays = tonumber(read(item, "getOffAge")) or 1
                        local relativeAge = age / math.max(1, freshDays)
                        if enough[fullType] and available[fullType] and relativeAge > bestAge then
                            bestAge = relativeAge
                            best = { item = item, row = row, container = container }
                        end
                    end
                end
            end
        end
    end
    return best
end

local function knife(item)
    return ItemTag and ItemTag.BUTCHER_ANIMAL and read(item, "hasTag", ItemTag.BUTCHER_ANIMAL) == true
        and (tonumber(read(item, "getCondition")) or 0) > 0
end

local function groundBody(base, at)
    local complete = true
    local marker = base.id .. ":" .. key(at)
    for _, offset in ipairs(offsets) do
        local nearby = square({ x = at.x + offset[1], y = at.y + offset[2], z = at.z })
        local bodies, readable = listEntries(nearby, "getStaticMovingObjects", BODY_SCAN_LIMIT)
        complete = complete and readable
        for _, body in ipairs(bodies) do
            if U().instanceOf(body, "IsoDeadBody") and read(body, "isAnimal") == true then
                local data = U().modData(body)
                if data and data[BODY] == marker then return body, true end
                if not data then complete = false end
            end
        end
    end
    return nil, complete
end

local function standingBeside(actor, at)
    local x, y, z = U().position(U().squareOf(actor))
    return x ~= nil and z == at.z and math.abs(x - at.x) + math.abs(y - at.y) == 1
end

local function nearbyStand(actor, at)
    local candidates = {}
    local current = U().squareOf(actor)
    for _, offset in ipairs(offsets) do
        local candidate = square({ x = at.x + offset[1], y = at.y + offset[2], z = at.z })
        if candidate and Life().withinWorkReach(candidate) and (candidate == current or bareOutdoor(candidate)) then
            if candidate == current then return true end
            candidates[#candidates + 1] = candidate
        end
    end
    if #candidates == 0 then return false, "trapper_approach_unavailable" end
    local moved, reason = SC.Navigation.requestAny(actor, candidates, "walk", {
        action = "approach_trap", workCampOnly = true, workReach = true, arrivalDistance = 0.45,
    })
    return false, reason, moved
end

local function take(actor, state, base, at, kind, selected, allowed)
    if not selected then return false, "trapper_" .. kind .. "_missing", true end
    local item = selected.item
    local moved, why = SC.BaseWork.withdrawFromStorage(actor, state, selected.row, selected.container, item, {
        validate = function() return U().modData(item) ~= nil and stockItemAvailable(item, actor) and allowed(item) end,
    })
    state.storageVisual = state.visualAt and SC.NativeActions.visualToken
        and SC.NativeActions.visualToken(actor, "loot_container") or nil
    if moved and why == "base_supply_taken" then
        state.visualAt = nil
        if not recordCarry(base, item, at, kind, selected.row.id) then return false, "trapper_receipt_unavailable" end
    elseif not moved then
        state[kind] = nil
    end
    return moved, why
end

local function store(actor, state, item, carry)
    local owner = read(item, "getContainer")
    local source = carry.source and Life().storage(carry.source) or nil
    if source and ((carry.kind == "bait" and source.category ~= "food" and source.category ~= "fresh_food")
        or (carry.kind == "trap" or carry.kind == "knife") and source.category ~= "tools") then source = nil end
    local rows = source and { source } or {}
    if carry.kind == "meat" or carry.kind == "bait" then
        for _, row in ipairs(Life().foodDepositRows(item)) do
            if row ~= source then rows[#rows + 1] = row end
        end
    else
        for _, row in ipairs(Life().depositStorageRows("tools")) do
            if row ~= source then rows[#rows + 1] = row end
        end
    end
    for _, row in ipairs(rows) do
        local container = Life().resolveContainer(row)
        if container and Life().storageAcceptsDeposit(row, container) == true
            and U().containerHasRoom(container, actor, item) == true then
            local previous = state.deposit
            if state.visualAt and previous and (previous.item ~= item or previous.owner ~= owner
                or previous.row ~= row or previous.container ~= container) then
                if not state.storageVisual then return false, "trapper_storage_visual_unverified" end
                local cancelled, reason = SC.NativeActions.cancelVisualOwned(actor, state.storageVisual, "trapper_cargo_changed")
                if not cancelled then return false, reason end
                state.visualAt, state.storageVisual, state.deposit = nil, nil, nil
                return false, "trapper_cargo_changed"
            end
            local moved, why = SC.BaseWork.depositToStorage(actor, state, row, container, item,
                { storageCategory = row.category, source = owner })
            state.storageVisual = state.visualAt and SC.NativeActions.visualToken
                and SC.NativeActions.visualToken(actor, "loot_container") or nil
            state.deposit = state.visualAt and { item = item, owner = owner, row = row, container = container } or nil
            if moved and U().inventoryContains(container, item) then
                local data = U().modData(item)
                if data then data[CARRY] = nil end
                state.visualAt = nil
            end
            return moved, why
        end
    end
    return false, "trapper_storage_full_or_unavailable", true
end

local function markNewInventory(actor, base, at, before, types)
    local found = false
    for _, item in ipairs(U().inventoryItems(inventory(actor), 160)) do
        local kind = types[U().itemType(item)]
        if kind and not before[item] then
            found = recordCarry(base, item, at, kind) or found
        end
    end
    return found
end

local function inventorySet(actor)
    local before = {}
    for _, item in ipairs(carriedItems(actor)) do before[item] = true end
    return before
end

local function enqueue(actor, base, at, operation, fields)
    local workSquare = fields.stand
    local ready, why, moving
    if workSquare and workSquare ~= U().squareOf(actor) then
        moving, why = SC.Navigation.requestAny(actor, { workSquare }, "walk", {
            action = "approach_trap", workCampOnly = true, workReach = true, arrivalDistance = 0.45,
        })
    else
        ready, why, moving = nearbyStand(actor, at)
    end
    if not ready then return moving == true, why or "trapper_approaching" end
    if not setOwnerName(actor) then return false, "trapper_native_owner_unavailable", true end
    local job = fields.job
    local validate = fields.validate
    fields.validate = function()
        return Life().active() == base and Life().isTrapSite(at) and Life().job(job.id) == job
            and job.reservedBy == U().idOf(actor) and (job.state == "reserved" or job.state == "active")
            and standingBeside(actor, at) and (not workSquare or workSquare == U().squareOf(actor))
            and read(actor, "getUsername") == ownerName(actor)
            and validate() == true
    end
    if operation == "drop" then fields.square = U().squareOf(actor) end
    fields.operation, fields.jobId, fields.job, fields.stand = operation, job.id, nil, nil
    return Trapper.startTrapping(actor, fields)
end

local function processAnimal(actor, base, at, job, state, animal, corpse, body, enqueueAction)
    enqueueAction = enqueueAction or enqueue
    if animal then
        local before
        return enqueueAction(actor, base, at, "kill", { job = job, item = animal,
            validate = function()
                before = inventorySet(actor)
                return hasItem(actor, animal)
            end,
            observe = function()
                return not hasItem(actor, animal)
                    and markNewInventory(actor, base, at, before, { ["Base.CorpseAnimal"] = "corpse" })
            end,
        })
    end
    local tool = carried(actor, base, "knife", at)
    if tool and not knife(tool) then tool = nil end
    if not tool then
        for _, item in ipairs(carriedItems(actor)) do
            if knife(item) then tool = item; break end
        end
    end
    if not tool and state.fieldVisit then return false, "trap_line_knife_missing" end
    if not tool then
        state.knife = state.knife or stock("tools", knife)
        return take(actor, state, base, at, "knife", state.knife, knife)
    end
    if corpse then
        local dropAt, previous
        return enqueueAction(actor, base, at, "drop", { job = job, item = corpse,
            validate = function()
                local existingBody, groundKnown = groundBody(base, at)
                if not hasItem(actor, corpse) or existingBody or not groundKnown then return false end
                dropAt, previous = U().squareOf(actor), {}
                if not bareOutdoor(dropAt) then return false end
                local objects, complete = listEntries(dropAt, "getStaticMovingObjects", BODY_SCAN_LIMIT)
                if not complete or #objects >= BODY_SCAN_LIMIT then return false end
                for _, object in ipairs(objects) do previous[object] = true end
                return true
            end,
            observe = function()
                local newBody, count = nil, 0
                local objects, complete = listEntries(dropAt, "getStaticMovingObjects", BODY_SCAN_LIMIT)
                if not complete then return false end
                for _, candidate in ipairs(objects) do
                    if not previous[candidate] and U().instanceOf(candidate, "IsoDeadBody")
                        and read(candidate, "isAnimal") == true then newBody, count = candidate, count + 1 end
                end
                local data = count == 1 and U().modData(newBody)
                if not data or hasItem(actor, corpse) then return false end
                data[BODY] = base.id .. ":" .. key(at)
                return true
            end,
        })
    end
    local meat = nativeMeat[read(body, "getAnimalType")]
    if not meat then return false, "trapper_animal_type_unavailable", true end
    local before
    return enqueueAction(actor, base, at, "butcher", { job = job, body = body, knife = tool, stand = U().squareOf(body),
        validate = function()
            before = inventorySet(actor)
            return groundBody(base, at) == body and U().distance(actor, body) <= 1.5 and knife(tool)
        end,
        observe = function()
            local found = markNewInventory(actor, base, at, before, { [meat] = "meat" })
            local data = found and U().modData(body)
            if data then data[BODY] = nil end
            return found
        end,
    })
end

local function updateSite(actor, state, base, at, job)
    local animal, corpse = carried(actor, base, "animal", at), carried(actor, base, "corpse", at)
    local body = groundBody(base, at)
    if animal or corpse or body then return processAnimal(actor, base, at, job, state, animal, corpse, body) end
    local trap, object, owned = trapAt(base, at)
    local item, carry = carried(actor, base, nil, at)
    local tile = square(at)
    if item and (carry.kind == "meat" or carry.kind == "knife"
        or carry.kind == "bait" and (not owned or trap.bait or animalKind(trap)
            or not tile or not usableBait(item, trap.trapType, tile))
        or carry.kind == "trap" and trap) then
        return store(actor, state, item, carry)
    end
    if trap and not owned then return true, "trapper_site_occupied", false, true end
    if not tile then return false, "trapper_site_unloaded" end
    if not trap then
        if not clearSite(base, at, tile) then return false, "trapper_site_obstructed", true end
        local carriedTrap = carried(actor, base, "trap", at)
        if not carriedTrap then
            state.trap = state.trap or stock("tools", function(candidate) return trapKind(U().itemType(candidate)) end)
            return take(actor, state, base, at, "trap", state.trap,
                function(candidate) return trapKind(U().itemType(candidate)) end)
        end
        return enqueue(actor, base, at, "place", { job = job, item = carriedTrap, square = tile,
            validate = function()
                return not trapAt(base, at) and clearSite(base, at, tile)
                    and hasItem(actor, carriedTrap)
            end,
            observe = function()
                local placed, native = trapAt(base, at)
                local data = native and U().modData(native)
                if not data or placed.player ~= ownerName(actor) or placed.trapType ~= U().itemType(carriedTrap)
                    or hasItem(actor, carriedTrap) then return false end
                data[SITE] = base.id
                return true
            end,
        })
    end
    local needsBait = not trap.bait and not animalKind(trap)
    if not needsBait and not supported[animalKind(trap)] then
        return true, "trapper_site_checked", false, true
    end
    local client = systemRow(CTrapSystem, at)
    if not client or client:getIsoObject() ~= object then return true, "trapper_trap_synchronizing" end
    if needsBait then
        local bait = carried(actor, base, "bait", at)
        if not bait then
            state.bait = state.bait or baitStock(trap.trapType, tile)
            if not state.bait then return true, "trapper_bait_missing", false, true end
            return take(actor, state, base, at, "bait", state.bait, function(candidate)
                return usableBait(candidate, trap.trapType, tile) and enoughBait(U().itemType(candidate))
            end)
        end
        return enqueue(actor, base, at, "bait", { job = job, item = bait, trap = client,
            validate = function()
                return sameOwnedTrap(base, at, trap, object, client) and not trap.bait and not animalKind(trap)
                    and hasItem(actor, bait) and usableBait(bait, trap.trapType, tile)
            end,
            observe = function() return trap.bait == U().itemType(bait) and trap.player == ownerName(actor) end,
        })
    end
    local before
    return enqueue(actor, base, at, "collect", { job = job, trap = client,
        validate = function()
            before = inventorySet(actor)
            return sameOwnedTrap(base, at, trap, object, client) and supported[animalKind(trap)] == true
        end,
        observe = function()
            return not animalKind(trap) and markNewInventory(actor, base, at, before, {
                ["Base.Animal"] = "animal", ["Base.CorpseAnimal"] = "corpse",
                ["Base.DeadSquirrel"] = "meat", ["Base.DeadBird"] = "meat",
            })
        end,
    })
end

function Trapper.ensureAutomaticJob(actor, resident)
    if not resident or resident.role ~= "trapper" or Life().trapJobFor(U().idOf(actor))
        or not STrapSystem or not CTrapSystem or not TrapSystem then return false end
    local now = U().nowMs()
    if now < (nextJobAt[actor] or 0) then return false end
    nextJobAt[actor] = now + 2500
    local base = Life().active()
    if not base then return false end
    local sites = Life().trapSites()
    local _, carry = carried(actor, base)
    local availableTrap
    local function schedule(at)
        return Life().enqueueJob({ type = "trap", assignedId = U().idOf(actor), priority = 2,
            target = { x = at.x, y = at.y, z = at.z } })
    end
    if carry and Life().isTrapSite(carry) and not Life().trapJobAt(carry.x, carry.y, carry.z) then
        return schedule(carry)
    end
    for _, at in ipairs(sites) do
        local tile = square(at)
        if tile and not Life().trapJobAt(at.x, at.y, at.z) then
            local trap, _, owned = trapAt(base, at)
            local kind = owned and animalKind(trap)
            if groundBody(base, at) or supported[kind] then
                return schedule(at)
            end
        end
    end
    for _, at in ipairs(sites) do
        local tile = square(at)
        if tile and not Life().trapJobAt(at.x, at.y, at.z) then
            local trap, _, owned = trapAt(base, at)
            if owned and not trap.bait and not animalKind(trap) and baitStock(trap.trapType, tile) then
                return schedule(at)
            end
            if not trap and not availableTrap then
                availableTrap = stock("tools", function(item) return trapKind(U().itemType(item)) end) or false
            end
            if not trap and availableTrap and clearSite(base, at, tile) then return schedule(at) end
        end
    end
    if #sites < MAX_SITES then
        if availableTrap == nil then
            availableTrap = stock("tools", function(item) return trapKind(U().itemType(item)) end)
        end
        if availableTrap then
            local at, pending = scanSite(base, U().itemType(availableTrap.item), sites)
            if at then return schedule(at) end
            if pending then nextJobAt[actor] = now + 250 end
        end
    end
    return false
end

function Trapper.update(actor, _, job)
    local base, at = Life().active(), job.target
    if not base or not at or not Life().isTrapSite(at) then return false, "trapper_site_unavailable", true end
    local state = visits[actor]
    if not state or state.job ~= job then state = { job = job }; visits[actor] = state end
    local status, reason = SC.NativeActions.workActionStatus(actor, job.id)
    if status == "active" then return true, "trapper_native_action" end
    if status == "different" then return false, "trapper_worker_busy", true end
    if status == "completed" or status == "failed" then
        local okay, detail = SC.NativeActions.finishWork(actor)
        if not okay then return false, detail end
        if status == "failed" then return false, reason or "trapper_action_failed", true end
    end
    -- Storage transactions keep their own approach and pose state, attached
    -- to the exact trap job rather than the next camp assignment.
    local handled, why, terminal, completed = updateSite(actor, state, base, at, job)
    if completed then visits[actor] = nil end
    return handled, why, terminal, completed
end

function Trapper.cancel(actor, reason, job)
    local state = visits[actor]
    local jobId = job and job.id or state and state.job.id
    if not jobId then return true end
    local status = SC.NativeActions.workActionStatus(actor, jobId)
    if status == "active" or status == "completed" or status == "failed" then
        local cancelled, detail = SC.NativeActions.cancelWork(actor, reason)
        if not cancelled then return false, detail end
    end
    if not state or state.job.id ~= jobId then return true end
    local token = state.storageVisual
    if token then
        local cancelled, detail = SC.NativeActions.cancelVisualOwned(actor, token, reason)
        if not cancelled then return false, detail end
    end
    visits[actor] = nil
    return true
end

function Trapper.summary()
    local counts = { set = 0, baited = 0, catches = 0 }
    local base = Life().active()
    if not base or not STrapSystem then return counts end
    for _, at in ipairs(Life().trapSites()) do
        local trap, object, owned = trapAt(base, at)
        if owned or trap and not object and type(trap.player) == "string" and trap.player:sub(1, 3) == "lf:" then
            counts.set = counts.set + 1
            if trap.bait then counts.baited = counts.baited + 1 end
            if animalKind(trap) then counts.catches = counts.catches + 1 end
        end
    end
    return counts
end

-- Forest expeditions provide their own movement, scheduling and site bounds.
-- These helpers share stock definitions and exact cargo receipts with camp.
Trapper.field = {
    siteMarker = SITE, carryMarker = CARRY, systemRow = systemRow, trapAt = trapAt,
    ownerName = ownerName, setOwnerName = setOwnerName, catchKind = animalKind,
    supportedCatch = supported, butcheredCatch = butchered, trapKind = trapKind, clearSite = clearSite,
    bareOutdoor = bareOutdoor, separated = separated, stock = stock,
    usableBait = usableBait, enoughBait = enoughBait, baitStock = baitStock, knife = knife,
    itemCarry = itemCarry, carried = carried, take = take, store = store,
    groundBody = groundBody, standingBeside = standingBeside, processAnimal = processAnimal,
    hasItem = hasItem, carriedItems = carriedItems, sameOwnedTrap = sameOwnedTrap,
    inventorySet = inventorySet, markNewInventory = markNewInventory,
}

local function checkTrapperCarry(item, data)
    local carry = data and data.LF_TrapperCarry
    if not carry then return end
    local line = SC.TrapLineWork
    if line and type(line.reserved) == "function" then
        if line.reserved(item, data) then return true end
    elseif type(carry) == "table" and type(carry.base) == "string" and carry.base:find(":trapline:", 1, true) then
        return true, "item_owner_unavailable"
    end
    local trapper = SC.TrapperWork
    if not trapper or type(trapper.reserved) ~= "function" then return true, "item_owner_unavailable" end
    if not trapper.reserved(item, data) then return end
    local personal = SC.PersonalItems
    if not personal or type(personal.heldByCampRole) ~= "function" then return true, "item_owner_unavailable" end
    if personal.heldByCampRole(item, "trapper") then return true end
end

if not SC.Custody and type(require) == "function" then require "SCCustody" end
local Custody = SC.Custody
if not Custody.registered("trapper-carry", "SCTrapperWork") then
    Custody.claim {
        name = "trapper-carry", owner = "SCTrapperWork",
        marks = { "LF_TrapperCarry" },
        check = checkTrapperCarry,
    }
end

if SC.CampJobs and SC.CampJobs.registerRolePlanner then
    SC.CampJobs.registerRolePlanner {
        name = "trapperOutdoor", role = "trapper", rank = 30, owner = "TrapperWork",
        method = "ensureAutomaticJob", noRestriction = true,
        notWatchLeader = true, notOutdoorNight = true,
    }
end

-- Stock trap actions own the effects. The job selects exact
-- inputs and verifies what changed, including effects whose callbacks return
-- success even when their target has gone away.
function Trapper.startTrapping(actor, intent)
    local native = SC.NativeActions
    local workKit = SC.NativeWorkKit
    if not actor or type(intent) ~= "table" or type(intent.jobId) ~= "string"
        or type(intent.validate) ~= "function" or type(intent.observe) ~= "function" then
        return false, "trapping_intent_invalid"
    end
    if (type(isClient) == "function" and isClient())
        or (type(isServer) == "function" and isServer()) then
        return false, "trapping_native_singleplayer_required"
    end
    if native.workKind(actor) ~= nil then return false, "work_action_pending" end
    local operation, item, square = intent.operation, intent.item, intent.square
    local trap, body, knife = intent.trap, intent.body, intent.knife
    local validate, observe = intent.validate, intent.observe
    local function ownsIntent()
        local ok, allowed = pcall(validate)
        return ok and allowed == true
    end
    if not ownsIntent() then return false, "trapping_intent_changed" end
    local actionClass = ({ place = ISBuildAction, bait = ISAddBaitAction,
        collect = ISCheckTrapAction, kill = ISKillAnimalInInventory,
        drop = ISDropAnimalCorpseAndThen, butcher = ISButcherAnimal })[operation]
    if not actionClass or type(actionClass.new) ~= "function" then
        return false, "trapping_native_action_unavailable"
    end
    local utility = SC.GameplayUtil
    local function knifeUsable()
        local ok, condition = workKit.invoke(knife, "getCondition")
        return ok and (tonumber(condition) or 0) > 0
            and utility.itemHasTag(knife, "BUTCHER_ANIMAL") == true
    end
    local function hasLiveAnimal()
        local readable, animal = workKit.invoke(item, "getAnimal")
        return readable and animal ~= nil
    end
    -- TrapBO is loaded by the stock server Lua files during single-player startup.
    if (operation == "place" and (not item or not square or not TrapBO))
        or (operation == "bait" and (not item or not trap))
        or (operation == "collect" and not trap)
        or (operation == "kill" and (utility.itemType(item) ~= "Base.Animal"
            or not hasLiveAnimal()))
        or (operation == "drop" and (utility.itemType(item) ~= "Base.CorpseAnimal" or not square))
        or (operation == "butcher" and (not body or not knifeUsable())) then
        return false, "trapping_native_target_invalid"
    end

    local carried = operation == "butcher" and knife or item
    local record, reason = workKit.prepareWorkInventory(actor, carried and { carried } or {},
        operation == "butcher" and knife or nil, nil)
    if not record then return false, reason end
    record.baseJobId, record.verifySurvivingItems = intent.jobId, true
    local proof = {}
    record.trapping = proof
    local builder
    local created, action = pcall(function()
        if operation == "place" then
            builder = TrapBO:new(actor, item)
            if not builder then return nil end
            -- This trap builder must not clear a real player's held build cursor.
            builder.player = -1
            local duration = builder.maxTime or (200 - actor:getPerkLevel(Perks.Woodwork) * 5)
            if actor:isTimedActionInstant() then duration = 1 end
            local build = actionClass:new(actor, builder, square:getX(), square:getY(),
                square:getZ(), false, builder:getSprite(), duration)
            if build then build.maxTime = math.max(1, build.maxTime) end
            return build
        elseif operation == "bait" then
            return actionClass:new(actor, item, trap)
        elseif operation == "collect" then
            return actionClass:new(actor, trap)
        elseif operation == "kill" or operation == "drop" then
            -- A nil continuation leaves corpse discovery and the separate
            -- butchering action to the job, with no stock player movement.
            return actionClass:new(actor, item)
        end
        local butcher = actionClass:new(actor, body)
        -- Stock update faces this field, while its constructor sets body.
        if butcher then butcher.animal = body end
        return butcher
    end)
    local method = operation == "place" and "perform" or "complete"
    if not created or not action or type(action[method]) ~= "function" then
        workKit.restoreWorkInventory(actor, record)
        return false, "trapping_native_action_creation_failed"
    end
    local nativeValid, nativeEffect, nativeStop = action.isValid, action[method], action.stop
    local function exactTarget(self)
        if self.character ~= actor or proof.cancelled or not ownsIntent() then return false end
        if operation == "place" then
            return self.item == builder and builder.trap == item and self.square == square
                and builder:isValid(square, false) == true
        elseif operation == "bait" then
            return self.bait == item and self.trap == trap
        elseif operation == "collect" then
            return self.trap == trap
        elseif operation == "kill" then
            return self.animalItem == item and hasLiveAnimal()
        elseif operation == "drop" then
            return self.item == item and select(2, workKit.invoke(actor, "getCurrentSquare")) == square
        end
        local _, index = workKit.invoke(body, "getStaticMovingObjectIndex")
        return self.body == body and (tonumber(index) or -1) >= 0 and knifeUsable()
            and select(2, workKit.invoke(actor, "getPrimaryHandItem")) == knife
    end
    action.isValid = function(self)
        if proof.attempted then return proof.completed == true end
        return exactTarget(self) and (type(nativeValid) ~= "function" or nativeValid(self) == true)
    end
    action.stop = function(self, ...)
        proof.cancelled = true
        if type(nativeStop) == "function" then return nativeStop(self, ...) end
    end
    local function rejectEffect(self, failure)
        proof.reason = failure
        if method == "perform" then
            SC.NativeActionSupport.cancelOwnedTimedAction(ISTimedActionQueue.getTimedActionQueue(actor), self)
        end
        return false
    end
    action[method] = function(self, ...)
        if proof.attempted then return proof.completed == true end
        local valid, ready = pcall(self.isValid, self)
        proof.attempted = true
        if not valid or ready ~= true then
            return rejectEffect(self, "trapping_intent_changed")
        end
        if operation == "place" or operation == "collect" then
            -- Keep unrelated gear out of the stock build/tool and heavy-item
            -- paths. The work record restores the exact surviving hand items.
            local primary = workKit.invoke(actor, "setPrimaryHandItem", nil)
            local secondary = workKit.invoke(actor, "setSecondaryHandItem", nil)
            if not primary or not secondary then
                return rejectEffect(self, "trapping_hands_unavailable")
            end
        end
        local called, result = pcall(nativeEffect, self, ...)
        if not called or result == false then
            return rejectEffect(self, "trapping_native_effect_failed")
        end
        local checked, observed, detail = pcall(observe, self, result)
        proof.completed = checked and observed == true
        proof.reason = proof.completed and "trapping_result_verified"
            or (checked and type(detail) == "string" and detail or "trapping_result_unverified")
        return proof.completed
    end
    return workKit.queueTrackedWork(actor, action, record, "trapping_" .. operation)
end

return Trapper
