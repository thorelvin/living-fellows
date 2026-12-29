-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Prepared = {}
SC.PreparedPlaces = Prepared

local VERSION, TOTAL, PER_OWNER, MAX_THINGS, MAX_BODIES, MAX_BODY_ITEMS = 1, 128, 32, 16, 3, 8
local MARK = "LF_PreparedPlace"
Prepared.limits = { depth = 6, entries = 65536, stringBytes = 128, arrayLength = TOTAL, rowEntries = 512 }

local rows, byName, byMark, attempts = {}, {}, {}, {}
local reserved, activeCount = {}, 0
local storage, ownerPresent, ready, cursor
local serial = 0
local function U() return SC.GameplayUtil end
local function B() return SC.PlaceBuildings end

local function invalid(path, rule)
    return nil, "place_invalid", path, rule
end

local function only(value, fields)
    if type(value) ~= "table" or getmetatable(value) ~= nil then return false end
    for key in pairs(value) do if not fields[key] then return false end end
    return true
end

local orderFields = { name = true, place = true, things = true }
local thingFields = { note = true, item = true, body = true, blood = true, room = true, at = true, inside = true }
local effects = { "note", "item", "body", "blood" }
local bodyFields = { gender = true, outfit = true, items = true }

local function bodySpec(value, path, restoring)
    if not only(value, bodyFields) then return invalid(path, "must give the body's gender and optional outfit and items") end
    if value.gender ~= "male" and value.gender ~= "female" then
        return invalid(path .. ".gender", "must be male or female")
    end
    if value.outfit ~= nil and not SC.StableValue.isAddonText(value.outfit, 96) then
        return invalid(path .. ".outfit", "must be an outfit name")
    end
    local copy = { gender = value.gender, outfit = value.outfit }
    if value.items ~= nil then
        local dense, count = SC.StableValue.denseArray(value.items, path, nil, MAX_BODY_ITEMS, 0)
        if not dense or getmetatable(value.items) ~= nil then
            return invalid(path .. ".items", "must list up to eight item types")
        end
        copy.items = {}
        for index = 1, count do
            local field = path .. ".items[" .. index .. "]"
            local kind = SC.FolkDefinition.copyItemType(value.items[index], field)
            if not kind or not restoring and not SC.PeopleSetup.itemType(kind, field) then
                return invalid(field, "must be an exact item type")
            end
            copy.items[index] = kind
        end
    end
    return copy
end

local function thingSpec(owner, value, path, house, restoring)
    if not only(value, thingFields) then return invalid(path, "must be a plain table of thing fields") end
    local effect
    for _, field in ipairs(effects) do
        if value[field] ~= nil then
            if effect then return invalid(path, "must give one note, item, body or blood count") end
            effect = field
        end
    end
    if not effect then return invalid(path, "must give one note, item, body or blood count") end
    if (value.room == nil) == (value.at == nil) then return invalid(path, "must give either room or at") end
    local copy = {}
    if value.room ~= nil then
        local name = B().roomName(value.room)
        if not name or not restoring and (not house or not house.roomNames[name]) then
            return invalid(path .. ".room", "must name a room in the building")
        end
        copy.room = name
    else
        local point, field = B().point(value.at, path .. ".at")
        if not point then return invalid(field, "must give a whole map coordinate and level") end
        if not restoring and not B().onMap(point) then return invalid(path .. ".at", "must be inside the map") end
        copy.at = point
    end
    if value.inside ~= nil then
        if type(value.inside) ~= "boolean" or effect ~= "item" and effect ~= "note" then
            return invalid(path .. ".inside", "must be a boolean on an item or note")
        end
        copy.inside = value.inside or nil
    end
    local field, entry = path .. "." .. effect, value[effect]
    if effect == "body" then
        local body, reason, where, rule = bodySpec(entry, field, restoring)
        if not body then return nil, reason, where, rule end
        entry = body
    elseif effect == "blood" then
        if not B().whole(entry, 1, 30) then return invalid(field, "must be a whole number from 1 to 30") end
    elseif effect == "item" then
        if not SC.FolkDefinition.copyItemType(entry, field) or not restoring and not SC.PeopleSetup.itemType(entry, field) then
            return invalid(field, "must be an exact item type")
        end
    elseif not SC.StableValue.isAddonName(entry) or not restoring and not (SC.Notes and SC.Notes.reference(owner, entry)) then
        return invalid(field, "must name one of the add-on's defined notes")
    end
    copy[effect] = entry
    return copy
end

local function orderSpec(owner, value, house, restoring)
    if not only(value, orderFields) then return invalid("request", "must be a plain table of preparation fields") end
    if not SC.StableValue.isAddonName(value.name) then return invalid("name", "must use the add-on Name format") end
    local dense, count = SC.StableValue.denseArray(value.things, "things", nil, MAX_THINGS, 1)
    if dense and getmetatable(value.things) ~= nil then dense = false end
    if not dense then return invalid("things", "must list one to sixteen things") end
    local things, bodies = {}, 0
    for index = 1, count do
        local path = "things[" .. index .. "]"
        if value.place == nil and type(value.things[index]) == "table" and rawget(value.things[index], "room") ~= nil then
            return invalid("place", "is needed with a room")
        end
        local thing, reason, field, rule = thingSpec(owner, value.things[index], path, house, restoring)
        if not thing then return nil, reason, field, rule end
        if thing.body then bodies = bodies + 1 end
        if bodies > MAX_BODIES then return invalid(path .. ".body", "allows up to three bodies") end
        things[index] = thing
    end
    return { name = value.name, place = value.place, things = things }
end

local function keyOf(owner, name) return owner .. ":" .. name end
local function markOf(row) return keyOf(row.owner, row.order.name) .. ":" .. row.stamp end

local function holds(row)
    return row.state == "pending" or row.state == "placed"
end

function Prepared.reserves(id, exceptOwner)
    local claim = id and reserved[id]
    return claim ~= nil and claim.owner ~= exceptOwner
end

-- A coordinate can be inside a different building from the named order.
-- Only the caller's complete room survey may exclude entire floors.
function Prepared.reservesInterior(def, floors)
    if not ready then return nil end
    if activeCount == 0 then return false end
    local x1, x2, y1, y2 = def:getX(), def:getX2(), def:getY(), def:getY2()
    local height, seen, probes = y2 - y1, {}, 0
    for index = 1, #rows do
        local row = rows[index]
        if holds(row) then
            local things = row.order.things
            for slot = 1, #things do
                local at = things[slot].at
                if at and at.x >= x1 and at.x < x2 and at.y >= y1 and at.y < y2
                    and (not floors or floors[at.z]) then
                    -- Validated points span exactly 64 levels, -32 through 31.
                    local key = ((at.x - x1) * height + at.y - y1) * 64 + at.z
                    if not seen[key] then
                        if probes >= 64 then return nil, "site_claim_probe_limit" end
                        seen[key], probes = true, probes + 1
                        local inside = SC.GameplayUtil.call(def, "containsXYZ", at.x, at.y, at.z)
                        if inside ~= false then return inside end
                    end
                end
            end
        end
    end
    return false
end

local function track(row, delta)
    activeCount = activeCount + delta
    local id = row.order.place
    if not id then return end
    local claim = reserved[id] or { owner = row.owner, count = 0 }
    claim.count = claim.count + delta
    reserved[id] = claim.count > 0 and claim or nil
end

function Prepared.holdsMark(mark)
    local row = type(mark) == "string" and byMark[mark]
    return row and holds(row) or false
end

SC.Custody.bindPreparedPlaces(Prepared.holdsMark)

local function equal(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for key, value in pairs(a) do if not equal(value, b[key]) then return false end end
    for key in pairs(b) do if a[key] == nil then return false end end
    return true
end

local function save() return storage.write(rows) == true end

function Prepared.prepare(owner, value)
    if not ready then return false, "api_unavailable" end
    if not only(value, orderFields) then return invalid("request", "must be a plain table of preparation fields") end
    local key = SC.StableValue.isAddonName(value.name) and keyOf(owner, value.name)
    local prior = key and byName[key]
    if prior and prior.state ~= "failed" then
        -- Repeat calls remain valid even if a note or room is no longer available.
        local order = orderSpec(owner, value, nil, true)
        if order and equal(prior.order, order) then return true end
        return false, "place_taken"
    end
    local house
    if value.place ~= nil then
        house = B().resolve(value.place)
        if not house then return invalid("place", "must identify a building") end
        if B().blocked(house, owner) then return false, "place_taken" end
    end
    local order, reason, path, rule = orderSpec(owner, value, house)
    if not order then return nil, reason, path, rule end
    local own, slot = 0, #rows + 1
    for index, row in ipairs(rows) do
        if row.owner == owner then own = own + 1 end
        if row == prior then slot = index end
    end
    if not prior and (own >= PER_OWNER or #rows >= TOTAL) then return false, "prepare_limit_reached" end
    serial = serial + 1
    local row = { version = VERSION, owner = owner, order = order, state = "pending", receipts = {},
        stamp = string.format("%.0f:%d", U().nowMs(), serial) }
    rows[slot] = row
    if not save() then rows[slot] = prior return false, "api_unavailable" end
    if prior then byMark[markOf(prior)], attempts[prior] = nil, nil end
    byName[key], byMark[markOf(row)] = row, row
    track(row, 1)
    return true
end

function Prepared.status(owner, name)
    if not ready then return nil, "api_unavailable" end
    local row = SC.StableValue.isAddonName(name) and byName[keyOf(owner, name)]
    if row then return row.state, row.reason end
    return nil, SC.StableValue.isAddonName(name) and "place_not_found" or "place_invalid"
end

local function transition(row, state, reason)
    local previous, previousReason = row.state, row.reason
    row.state, row.reason = state, reason
    if save() then
        attempts[row] = nil
        if not holds(row) then track(row, -1) end
        if reason and SC.Diagnostics then
            SC.Diagnostics.report("places", keyOf(row.owner, row.order.name), "prepared place failed", reason)
        end
        return true
    end
    row.state, row.reason = previous, previousReason
    return false
end

local savedFields = { version = true, owner = true, order = true, state = true, receipts = true,
    stamp = true, reason = true }
local states = { pending = true, placed = true, found = true, failed = true }
local failures = { home_burned = true, home_in_camp = true, home_safehouse = true, home_claimed = true,
    home_protected = true, home_no_clear_square = true, note_not_found = true, place_invalid = true }

local function readRow(row)
    if not only(row, savedFields) or row.version ~= VERSION or not states[row.state]
        or type(row.owner) ~= "string" or not SC.StableValue.isAddonKind(keyOf(row.owner, "place"))
        or type(row.stamp) ~= "string" or #row.stamp > 48 or not row.stamp:match("^%d+:%d+$")
        or (row.state == "failed" and not failures[row.reason]) or (row.state ~= "failed" and row.reason ~= nil) then return end
    if type(row.order) ~= "table" or row.order.place ~= nil and not B().bounds(row.order.place) then return end
    local order = orderSpec(row.owner, row.order, nil, true)
    if not order then return end
    local dense, count = SC.StableValue.denseArray(row.receipts, "receipts", nil, #order.things, 0)
    if not dense or (row.state == "placed" or row.state == "found") and count ~= #order.things then return end
    for index = 1, count do
        if not B().point(row.receipts[index], "receipt") then return end
    end
    row.order = order
    return row
end

function Prepared.bindHost(field, present) storage, ownerPresent = field, present end

function Prepared.start()
    if ready or not storage then return end
    local saved, reason = storage.read()
    if reason then return end
    local counts = {}
    for index, value in ipairs(saved or {}) do
        local row = readRow(value)
        local key = row and keyOf(row.owner, row.order.name)
        if row and not byName[key] and (counts[row.owner] or 0) < PER_OWNER
            and not (holds(row) and row.order.place and Prepared.reserves(row.order.place, row.owner)) then
            rows[#rows + 1], byName[key], byMark[markOf(row)] = row, row, row
            counts[row.owner] = (counts[row.owner] or 0) + 1
            if holds(row) then track(row, 1) end
        else
            print("[LivingFellows] prepared places: skipped damaged entry " .. index)
        end
    end
    ready, cursor = true, 0
end

function Prepared.reset()
    rows, byName, byMark, attempts, ready = {}, {}, {}, {}, false
    reserved, activeCount = {}, 0
end

local function wait(row, attempt, current, reason, delay)
    if attempt.reason ~= reason and SC.Diagnostics then
        SC.Diagnostics.report("places", keyOf(row.owner, row.order.name), "prepared place waiting", reason)
    end
    attempt.reason, attempt.retry = reason, current + (delay or 2000)
end

local function makeItem(kind)
    if type(instanceItem) ~= "function" then return end
    local okay, item = pcall(instanceItem, kind)
    if okay and item and U().call(item, "getFullType") == kind then return item end
end

local function getItems(row, attempt)
    local items = {}
    for index = #row.receipts + 1, #row.order.things do
        local thing = row.order.things[index]
        if thing.note then
            local key = SC.Notes and SC.Notes.reference(row.owner, thing.note)
            if not key then return nil, "note_not_found" end
            items[index] = attempt.items and attempt.items[index] or SC.Notes.createKey(key)
        elseif thing.item then
            items[index] = attempt.items and attempt.items[index] or makeItem(thing.item)
        elseif thing.body then
            items[index] = attempt.items and attempt.items[index] or {}
            for slot, kind in ipairs(thing.body.items or {}) do
                items[index][slot] = items[index][slot] or makeItem(kind)
                if not items[index][slot] then return nil, "place_invalid" end
            end
        end
        if (thing.note or thing.item) and not items[index] then return nil, "place_invalid" end
    end
    return items
end

local function containerAt(square, player, item)
    local found
    U().squareObjects(square, function(object)
        if found then return end
        local count = U().call(object, "getContainerCount") or 0
        for index = 0, math.min(count, 16) - 1 do
            local container = U().call(object, "getContainerByIndex", index)
            if container and U().containerHasRoom(container, player, item) then found = container return end
        end
        if count == 0 then
            local container = U().call(object, "getContainer")
            if container and U().containerHasRoom(container, player, item) then found = container end
        end
    end, 64)
    return found
end

local function standingOn(point, px, py, pz)
    return math.floor(px) == point.x and math.floor(py) == point.y and math.floor(pz) == point.z
end

local function surveySquare(row, rects, attempt, player, px, py, pz, point, square, room)
    local scan = attempt.scan
    local x, y, z = point.x, point.y, point.z
    local clear, refusal = U().isClearActorSpawnSquare(square)
    local visible = standingOn(point, px, py, pz) or not B().hidden(player, square)
    local accessible
    for index = #row.receipts + 1, #row.order.things do
        local thing = row.order.things[index]
        if thing.room then
            local choice = scan.choices[index] or {}
            scan.choices[index] = choice
            local sameRoom = room == thing.room
            local first = visible and "visibleContainer" or "container"
            local second = visible and "secondVisibleContainer" or "secondContainer"
            local floor = visible and "visibleFloor" or "floor"
            local cupboard = sameRoom and thing.inside and not choice[second]
                and containerAt(square, player, attempt.items[index])
            local occupied = refusal == "occupied"
            local distance
            if clear and not sameRoom and not choice.floor then
                local score = B().roomDistance(rects, thing.room, x, y, z)
                if not choice.distance or score < choice.distance or score == choice.distance and not visible then
                    distance = score
                end
            end
            if cupboard or sameRoom and clear and not choice[floor] or distance
                or occupied and (not choice.occupied or sameRoom and not choice.roomPossible) then
                if accessible == nil then accessible = B().roomAccess(scan, square, point) end
                if accessible == nil then return false end
                if accessible then
                    if cupboard then
                        if not choice[first] then choice[first] = point
                        else choice[second] = point end
                    end
                    if occupied then choice.occupied = true end
                    if sameRoom and (clear or occupied) then choice.roomPossible = true end
                    if sameRoom and clear then choice[floor] = choice[floor] or point end
                    if distance then choice.distance, choice.fallback = distance, point end
                end
            end
        end
    end
    return true
end

local function survey(row, house, attempt, player, px, py, pz)
    local rects = B().rectangles(house)
    if not attempt.scan then attempt.scan = { choices = {}, access = {} } end
    local scan = attempt.scan
    -- Allow 4 load checks, 16 final squares, 16 alternate floors and 32 sightings.
    scan.remaining = 60
    while scan.remaining > 0 do
        local point, room = scan.point, scan.room
        if not point then
            local x, y, z, name = B().step(rects, scan)
            if not x then return scan.choices end
            point, room = { x = x, y = y, z = z }, name
        end
        local square = B().readSquare(scan, point.x, point.y, point.z)
        if square then
            if B().burned(square) then return nil, "home_burned" end
            if not surveySquare(row, rects, attempt, player, px, py, pz, point, square, room) then
                scan.point, scan.room = point, room
                break
            end
        end
        scan.point, scan.room, scan.walk = nil, nil, nil
    end
    return nil, "home_searching"
end

local function plan(row, choices, attempt, player, px, py, pz)
    local actions, visible = {}, false
    for index, thing in ipairs(row.order.things) do
        local receipt = row.receipts[index]
        local choice = choices[index] or {}
        local cupboard = choice.container or choice.visibleContainer
        local point = receipt or (receipt == nil and (thing.at or cupboard or choice.floor or choice.visibleFloor
            or not choice.roomPossible and choice.fallback))
        if receipt == nil and not point then
            return nil, choice.occupied and "home_occupied" or "home_no_clear_square"
        end
        if point then
            local square = U().gridSquare(point.x, point.y, point.z)
            if not square then return nil, "home_unloaded" end
            if B().burned(square) then return nil, "home_burned" end
            if standingOn(point, px, py, pz) or not B().hidden(player, square) then visible = true end
            if receipt == nil then
                local container = thing.inside and (thing.at or cupboard == point)
                    and containerAt(square, player, attempt.items[index]) or nil
                if cupboard == point and not container then return nil, "home_searching" end
                local clear, refusal = U().isClearActorSpawnSquare(square)
                if not clear and not container then
                    if refusal == "occupied" then return nil, "home_occupied" end
                    if thing.room then return nil, "home_searching" end
                    -- An exact shelf square can still hold a loose item on the floor.
                    if not (thing.inside and U().call(square, "TreatAsSolidFloor") == true) then
                        return nil, "home_no_clear_square"
                    end
                end
                local action = { square = square, point = point, container = container }
                local otherCupboard = choice.secondContainer
                local alternate = otherCupboard or choice.floor
                if not alternate or alternate == point then
                    otherCupboard = choice.container and choice.visibleContainer or choice.secondVisibleContainer
                    alternate = otherCupboard or choice.visibleFloor
                end
                if container and alternate and alternate ~= point then
                    local at = alternate
                    local floor = U().gridSquare(at.x, at.y, at.z)
                    if floor and not B().burned(floor) and B().hidden(player, floor) and not standingOn(at, px, py, pz) then
                        local other = otherCupboard and containerAt(floor, player, attempt.items[index]) or nil
                        if other or U().isClearActorSpawnSquare(floor) then
                            action.alternate = { square = floor, point = at, container = other }
                        end
                    end
                end
                actions[index] = action
            end
        end
    end
    if visible then return nil, "home_waiting_unseen" end
    return actions
end

local function placeThing(row, thing, action, item)
    local square = action.square
    if thing.body then
        local called, body = SC.Call.static(RandomizedWorldBase, "createRandomDeadBody",
            square, nil, true, 0, 0, thing.body.outfit,
            thing.body.gender == "female" and 100 or 0)
        if not called then return false end
        -- A world without zombies still has the saved spot for discovery.
        if not body then return true end
        SC.Custody.mark(body, MARK, markOf(row))
        U().call(body, "setReanimateTime", -1)
        local inventory = U().call(body, "getContainer")
        for _, carried in ipairs(item) do
            SC.Custody.mark(carried, MARK, markOf(row))
            U().addItem(inventory, carried)
        end
    elseif thing.blood then
        return type(addBloodSplat) == "function" and pcall(addBloodSplat, square, thing.blood)
    else
        if not SC.Custody.mark(item, MARK, markOf(row)) then return false end
        local container = action.container
        if container then
            return U().addItem(container, item) ~= nil
        end
        local placed, called = U().call(square, "AddWorldInventoryItem", item, 0.5, 0.5, 0)
        return called and placed ~= nil
    end
    return true
end

-- The native body constructor can finish before a cold outfit has loaded.
-- Request its clothing on an unregistered descriptor one update ahead.
local function preloadOutfits(row, attempt)
    if attempt.outfitsRequested or not SurvivorDesc or not ItemVisuals then return false end
    attempt.outfitsRequested = true
    local requested = false
    for index = #row.receipts + 1, #row.order.things do
        local body = row.order.things[index].body
        if body and body.outfit then
            local made, desc = SC.Call.static(SurvivorDesc, "new", false)
            if made and desc and SC.Call.method(desc, "setFemale", body.gender == "female") then
                local visual = U().call(desc, "getHumanVisual")
                local ready, list = SC.Call.static(ItemVisuals, "new")
                if visual and ready and list and SC.Call.method(visual, "dressInNamedOutfit", body.outfit, list) then
                    requested = true
                end
            end
        end
    end
    return requested
end

local function setOut(row, attempt, player, px, py, pz, current)
    local house = row.order.place and B().resolve(row.order.place)
    if row.order.place and not house then return transition(row, "failed", "place_invalid") end
    if house then
        local blocked = B().blocked(house, row.owner)
        if blocked then return transition(row, "failed", blocked) end
        if not B().loaded(house) then
            attempt.scan = nil
            return wait(row, attempt, current, "home_unloaded")
        end
    end
    if preloadOutfits(row, attempt) then return wait(row, attempt, current, "home_searching", 0) end
    local items, reason = getItems(row, attempt)
    if not items then return transition(row, "failed", reason) end
    attempt.items = items
    local choices = {}
    if house and #row.receipts < #row.order.things then
        choices, reason = survey(row, house, attempt, player, px, py, pz)
        if not choices then
            if reason == "home_burned" then return transition(row, "failed", reason) end
            return wait(row, attempt, current, reason, reason == "home_searching" and 0 or nil)
        end
    end
    local actions
    actions, reason = plan(row, choices, attempt, player, px, py, pz)
    if reason ~= "home_waiting_unseen" then attempt.scan = nil end
    if not actions then
        if failures[reason] then return transition(row, "failed", reason) end
        return wait(row, attempt, current, reason)
    end
    for index = #row.receipts + 1, #row.order.things do
        local action, thing = actions[index], row.order.things[index]
        if action.container and not U().containerHasRoom(action.container, player, items[index]) then
            local replacement = containerAt(action.square, player, items[index])
            local alternate = action.alternate
            if replacement then action.container = replacement
            elseif alternate and (not alternate.container or U().containerHasRoom(alternate.container, player, items[index])) then
                action = alternate
            elseif thing.room then return wait(row, attempt, current, "home_searching", 0)
            else action.container = nil end
        end
        -- Once written, an uncertain native call must never be replayed.
        row.receipts[index] = action.point
        if not save() then
            row.receipts[index] = nil
            return wait(row, attempt, current, "api_unavailable")
        end
        if not placeThing(row, thing, action, items[index]) then
            return wait(row, attempt, current, "spawn_interrupted")
        end
    end
    return transition(row, "placed")
end

local function near(point, x, y, limit)
    return (point.x - x)^2 + (point.y - y)^2 <= limit * limit
end

local function due(row, px, py, wake)
    local bounds = row.order.place and B().bounds(row.order.place)
    if bounds and near({ x = math.max(bounds.x1, math.min(px, bounds.x2)),
        y = math.max(bounds.y1, math.min(py, bounds.y2)) }, px, py, wake) then return true end
    -- Exact spots may be outside the building. All must load before the order runs.
    for _, thing in ipairs(row.order.things) do
        if thing.at and near(thing.at, px, py, wake) then return true end
    end
    return false
end

local function found(row, player, px, py, pz, remaining)
    local hasClue = false
    for _, thing in ipairs(row.order.things) do
        if not thing.blood then hasClue = true break end
    end
    for index, point in ipairs(row.receipts) do
        if remaining <= 0 then break end
        local thing = row.order.things[index]
        if (not hasClue or not thing.blood) and point.z == math.floor(pz) and near(point, px, py, 6) then
            remaining = remaining - 1
            local square = U().gridSquare(point.x, point.y, point.z)
            if square and (standingOn(point, px, py, pz) or U().canSee(player, square)) and transition(row, "found") then
                local time = type(getGameTime) == "function" and getGameTime() or nil
                local hour = U().call(time, "getWorldAgeHours") or 0
                if SC.Lifecycle then SC.Lifecycle.publishPlaceFound(row.owner, row.order.name, point.x, point.y, point.z, hour) end
                break
            end
        end
    end
    return remaining
end

function Prepared.hasOrders() return ready and activeCount > 0 end

function Prepared.pulse(current)
    if not Prepared.hasOrders() then return end
    local player = B().player()
    if not player then return end
    local px, py, pz = U().position(player)
    if not px then return end
    local wake, remaining, selected = U().config("factionWakeDistance"), 32, nil
    local start = cursor
    for offset = 0, #rows - 1 do
        local index = (start + offset) % #rows + 1
        local row = rows[index]
        if row.state == "placed" and remaining > 0 then
            remaining = found(row, player, px, py, pz or 0, remaining)
        elseif not selected and row.state == "pending" and (not ownerPresent or ownerPresent(row.owner))
            and (not attempts[row] or current >= attempts[row].retry) and due(row, px, py, wake) then
            selected = row
        end
    end
    cursor = (start + 1) % #rows
    if selected then
        local attempt = attempts[selected] or { retry = 0 }
        attempts[selected] = attempt
        setOut(selected, attempt, player, px, py, pz or 0, current)
    end
end

return Prepared
