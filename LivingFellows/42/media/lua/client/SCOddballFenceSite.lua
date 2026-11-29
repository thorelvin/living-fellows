-- SPDX-License-Identifier: MIT
-- The encounter uses a real map enclosure. These are the stock closed steel
-- gate leaves and full-height, scrap-capable fence panels from Build 42.
local SC = LivingFellows
local Site = {}
SC.OddballFenceSite = Site

-- Leave room for the enclosing faction story in its saved 256-value budget.
local MAX_INTERIOR, MAX_EDGES, MAX_RADIUS = 30, 22, 7
local DIRECTIONS = { { 0, -1 }, { -1, 0 }, { 1, 0 }, { 0, 1 } }
local FENCES = {
    [40] = "W", [41] = "N", [42] = "NW",
    [56] = "N", [57] = "N", [58] = "W", [59] = "W", [60] = "NW",
    [64] = "N", [65] = "N", [66] = "W", [67] = "W", [68] = "NW",
    [80] = "N", [81] = "N", [82] = "W", [83] = "W", [84] = "NW",
}
local GATES = {
    [64] = "W", [65] = "W", [66] = "N", [67] = "N",
    [72] = "W", [73] = "W", [74] = "N", [75] = "N",
    [80] = "W", [81] = "W", [82] = "N", [83] = "N",
    [88] = "W", [89] = "W", [90] = "N", [91] = "N",
    [112] = "W", [113] = "W", [114] = "N", [115] = "N",
    [120] = "W", [121] = "W", [122] = "N", [123] = "N",
}

local function U() return SC.GameplayUtil end
local function get(object, method, ...)
    return (U().call(object, method, ...))
end

local function position(x, y)
    return { x = x, y = y, z = 0 }
end

local function location(object)
    local x, y, z = U().position(object)
    if x and y and z == 0 then return position(math.floor(x), math.floor(y)) end
end

local function key(point)
    return point.x .. ":" .. point.y
end

local function edgeKey(row)
    return key(row) .. (row.north and ":N" or ":W")
end

local function pointOkay(point)
    return type(point) == "table" and point.z == 0
        and type(point.x) == "number" and point.x >= 0 and point.x <= 30000 and point.x % 1 == 0
        and type(point.y) == "number" and point.y >= 0 and point.y <= 30000 and point.y % 1 == 0
end

local function rowDirection(sprite, gate)
    if type(sprite) ~= "string" then return nil end
    if gate then return GATES[tonumber(sprite:match("^fixtures_doors_fences_01_(%d+)$"))] end
    return FENCES[tonumber(sprite:match("^fencing_01_(%d+)$"))]
end

local function rowOkay(row)
    if not pointOkay(row) or type(row.north) ~= "boolean"
        or type(row.positiveInside) ~= "boolean" or type(row.gate) ~= "boolean" then return false end
    local direction = rowDirection(row.sprite, row.gate)
    return direction == "NW" or direction == (row.north and "N" or "W")
end

local function arrayOkay(array, minimum, maximum)
    if type(array) ~= "table" or #array < minimum or #array > maximum then return false end
    for index = 1, #array do if array[index] == nil then return false end end
    for index in pairs(array) do
        if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > #array then return false end
    end
    return true
end

local function edgePoints(row)
    local opposite = position(row.x - (row.north and 0 or 1), row.y - (row.north and 1 or 0))
    if row.positiveInside then return row, opposite end
    return opposite, row
end

local function edgeOwner(inside, outside)
    if inside.x == outside.x then
        if inside.y > outside.y then return inside, true, true end
        return outside, true, false
    end
    if inside.x > outside.x then return inside, false, true end
    return outside, false, false
end

function Site.validate(site)
    local pen = type(site) == "table" and site.fencedRescue or nil
    if type(pen) ~= "table" or not pointOkay(site.spawn) or not rowOkay(pen.gate)
        or not pen.gate.gate or not pointOkay(pen.inside) or not pointOkay(pen.outside)
        or not arrayOkay(pen.interior, 2, MAX_INTERIOR)
        or not arrayOkay(pen.panels, 6, MAX_EDGES) or not arrayOkay(pen.zombieSpawns, 3, 3) then
        return false, "fenced_rescue_invalid_site"
    end
    local inside, edges, zombies = {}, {}, {}
    for _, stamp in ipairs(pen.interior) do
        local x, y
        if type(stamp) == "string" then x, y = stamp:match("^(%d+):(%d+)$") end
        local point = position(tonumber(x), tonumber(y))
        if not pointOkay(point) or stamp ~= key(point) or inside[stamp]
            or math.abs(point.x - pen.gate.x) > MAX_RADIUS
            or math.abs(point.y - pen.gate.y) > MAX_RADIUS then
            return false, "fenced_rescue_invalid_interior"
        end
        inside[stamp] = point
    end
    local gate, gateCount, firstLeaf, lastLeaf
    for _, row in ipairs(pen.panels) do
        if not rowOkay(row) or edges[edgeKey(row)] then return false, "fenced_rescue_invalid_panel" end
        local inner, outer = edgePoints(row)
        if not inside[key(inner)] or inside[key(outer)] then return false, "fenced_rescue_invalid_panel" end
        edges[edgeKey(row)] = true
        if row.gate then
            gateCount = (gateCount or 0) + 1
            local axis, along = row.north and "y" or "x", row.north and row.x or row.y
            firstLeaf, lastLeaf = math.min(firstLeaf or along, along), math.max(lastLeaf or along, along)
            if row.north ~= pen.gate.north or row[axis] ~= pen.gate[axis] then
                return false, "fenced_rescue_invalid_gate"
            end
            if edgeKey(row) == edgeKey(pen.gate)
                and row.sprite == pen.gate.sprite and row.positiveInside == pen.gate.positiveInside then
                gate = row
            end
        end
    end
    if not gate or gateCount ~= 4 or lastLeaf - firstLeaf ~= 3 then
        return false, "fenced_rescue_invalid_gate"
    end
    for _, inner in pairs(inside) do
        for _, direction in ipairs(DIRECTIONS) do
            local outer = position(inner.x + direction[1], inner.y + direction[2])
            if not inside[key(outer)] then
                local owner, north = edgeOwner(inner, outer)
                if not edges[key(owner) .. (north and ":N" or ":W")] then
                    return false, "fenced_rescue_missing_boundary"
                end
            end
        end
    end
    local gateInside, gateOutside = edgePoints(gate)
    if key(pen.inside) ~= key(gateInside) or key(pen.outside) ~= key(gateOutside)
        or not inside[key(site.spawn)] then return false, "fenced_rescue_invalid_gate" end
    for _, point in ipairs(pen.zombieSpawns) do
        if not pointOkay(point) or inside[key(point)] or zombies[key(point)]
            or math.abs(point.x - gateOutside.x) + math.abs(point.y - gateOutside.y) > 3 then
            return false, "fenced_rescue_invalid_zombie_spawn"
        end
        zombies[key(point)] = true
    end
    return true
end

function Site.contains(site, object)
    local point = location(object)
    local pen = site and site.fencedRescue
    if not point or not pen then return false end
    local stamp = key(point)
    for _, inside in ipairs(pen.interior) do
        if stamp == inside then return true end
    end
    return false
end

local function spriteName(object)
    local sprite = get(object, "getSprite")
    return sprite and get(sprite, "getName")
end

local function isDoor(object)
    return U().instanceOf(object, "IsoDoor")
        or U().instanceOf(object, "IsoThumpable") and get(object, "isDoor") == true
end

local function isClosed(door)
    local open = get(door, "isOpen")
    if open == nil then open = get(door, "IsOpen") end
    return open == false and get(door, "isDestroyed") ~= true
end

local function loaded(point)
    return U().gridSquare(point.x, point.y, 0)
end

local function outdoor(square)
    return square ~= nil and get(square, "isOutside") == true
        and get(square, "getRoom") == nil and get(square, "TreatAsSolidFloor") == true
        and not (SC.BaseLife and SC.BaseLife.isInside(square))
end

local function edgeObject(square, north, exact)
    local object, name, gate
    U().squareObjects(square, function(candidate)
        local sprite = spriteName(candidate)
        if exact and sprite ~= exact then return end
        local gateDirection = rowDirection(sprite, true)
        if gateDirection == (north and "N" or "W") and isDoor(candidate)
            and isClosed(candidate) then
            object, name, gate = candidate, sprite, true
            return false
        end
        local fenceDirection = rowDirection(sprite, false)
        if fenceDirection == "NW" or fenceDirection == (north and "N" or "W") then
            object, name, gate = candidate, sprite, false
            return false
        end
    end, 32)
    return object, name, gate
end

local function survey(start, gateAt)
    local frontier, visited, panels, gates = { start }, { [key(start)] = true }, {}, {}
    local squares = {}
    local function square(point)
        local stamp = key(point)
        if squares[stamp] == nil then squares[stamp] = loaded(point) or false end
        return squares[stamp] or nil
    end
    local index = 1
    while index <= #frontier do
        local current = frontier[index]
        local here = square(current)
        if not outdoor(here) then return end
        for _, direction in ipairs(DIRECTIONS) do
            local nextPoint = position(current.x + direction[1], current.y + direction[2])
            local there = square(nextPoint)
            if not there then return end
            local owner, north, positiveInside = edgeOwner(current, nextPoint)
            local object, sprite, gate = edgeObject(square(owner), north)
            if object then
                if #panels >= MAX_EDGES then return end
                local row = { x = owner.x, y = owner.y, z = 0, north = north,
                    positiveInside = positiveInside, sprite = sprite, gate = gate }
                panels[#panels + 1] = row
                if gate then gates[#gates + 1] = row end
            elseif U().edgeBlocked(here, there) then
                return
            elseif not visited[key(nextPoint)] then
                if #frontier >= MAX_INTERIOR or math.abs(nextPoint.x - gateAt.x) > MAX_RADIUS
                    or math.abs(nextPoint.y - gateAt.y) > MAX_RADIUS then return end
                visited[key(nextPoint)] = true
                frontier[#frontier + 1] = nextPoint
            end
        end
        index = index + 1
    end
    if #frontier < 2 or #gates ~= 4 then return end
    return frontier, visited, panels, gates
end

local function makeSite(gateAt, north, player, allowSeen)
    local other = position(gateAt.x - (north and 0 or 1), gateAt.y - (north and 1 or 0))
    local interior, visited, panels, gates = survey(gateAt, gateAt)
    if not interior then interior, visited, panels, gates = survey(other, gateAt) end
    if not interior then return end
    local axis, cross = north and "x" or "y", north and "y" or "x"
    table.sort(gates, function(a,b) return a[axis] < b[axis] end)
    for index, gate in ipairs(gates) do
        if gate.north ~= north or gate[cross] ~= gateAt[cross]
            or gate[axis] ~= gates[1][axis] + index - 1 then return end
    end
    local main = gates[2]
    local inside, outside = edgePoints(main)
    local spawn = position(inside.x, inside.y)
    if not U().isClearActorSpawnSquare(loaded(spawn)) then return end
    local zombies = {}
    for _, gate in ipairs({ gates[2], gates[3], gates[1], gates[4] }) do
        local _, point = edgePoints(gate)
        local tile = loaded(point)
        if outdoor(tile) and not visited[key(point)] and U().isClearActorSpawnSquare(tile) then
            zombies[#zombies + 1] = position(point.x, point.y)
            if #zombies == 3 then break end
        end
    end
    if #zombies ~= 3 then return end
    local bounds = { x1 = spawn.x, x2 = spawn.x, y1 = spawn.y, y2 = spawn.y }
    local interiorKeys = {}
    for _, point in ipairs(interior) do
        interiorKeys[#interiorKeys + 1] = key(point)
        if not allowSeen and (not player or U().canSee(player, loaded(point))) then return end
        bounds.x1, bounds.x2 = math.min(bounds.x1, point.x), math.max(bounds.x2, point.x)
        bounds.y1, bounds.y2 = math.min(bounds.y1, point.y), math.max(bounds.y2, point.y)
    end
    for _, point in ipairs(zombies) do
        if not allowSeen and U().canSee(player, loaded(point)) then return end
    end
    return { kind = "fenced_rescue", room = "metal enclosure", anchor = spawn, spawn = spawn,
        house = { id = "fenced-rescue:" .. edgeKey(main), anchor = spawn, bounds = bounds,
            interior = interior, openings = {} },
        fencedRescue = { gate = main, panels = panels, interior = interiorKeys, inside = position(inside.x, inside.y),
            outside = position(outside.x, outside.y), zombieSpawns = zombies } }
end

local function gateOn(square)
    local north
    U().squareObjects(square, function(object)
        if not isDoor(object) or not isClosed(object) then return end
        local direction = rowDirection(spriteName(object), true)
        if direction then north = direction == "N" return false end
    end, 32)
    return north
end

function Site.find(square, player, allowSeen)
    local origin = location(square)
    if not origin or not outdoor(square) then return end
    local direction = gateOn(square)
    if direction ~= nil then
        local site = makeSite(origin, direction, player, allowSeen)
        if site then return site end
    end
    for _, offset in ipairs(DIRECTIONS) do
        local point = position(origin.x + offset[1], origin.y + offset[2])
        local candidate = loaded(point)
        local north = candidate and gateOn(candidate)
        if north ~= nil then
            local site = makeSite(point, north, player, allowSeen)
            if site then return site end
        end
    end
end

-- An open stock double gate changes both sprite and square. Keep those
-- nearby live leaves available to the protection owner for exact cleanup.
local function cleanupCandidates(rows, objects)
    local seen, scanned = {}, {}
    for _, row in ipairs(rows) do
        local radius = row.gate and 2 or 0
        for dx = -radius, radius do
            for dy = -radius, radius do
                local point = position(row.x + dx, row.y + dy)
                local stamp = key(point)
                if not scanned[stamp] then
                    scanned[stamp] = true
                    U().squareObjects(loaded(point), function(object)
                        local sprite = spriteName(object)
                        if not seen[object] and type(sprite) == "string"
                            and (sprite:match("^fixtures_doors_fences_01_")
                                or sprite:match("^fencing_")) then
                            seen[object] = true
                            objects[#objects + 1] = object
                        end
                    end, 32)
                end
            end
        end
    end
end

function Site.resolve(site)
    local pen = site and site.fencedRescue
    if not pen then return nil, "fenced_rescue_invalid_site" end
    local layout = { gates = {}, panels = {}, zombieSquares = {}, openings = {},
        inside = loaded(pen.inside), outside = loaded(pen.outside), cleanup = {} }
    if not layout.inside or not layout.outside then return nil, "fenced_rescue_unloaded" end
    for _, point in ipairs(pen.zombieSpawns) do
        local square = loaded(point)
        if not square then return nil, "fenced_rescue_unloaded" end
        layout.zombieSquares[#layout.zombieSquares + 1] = square
    end
    local seen, changed = {}, {}
    for _, row in ipairs(pen.panels) do
        local inner, outer = edgePoints(row)
        local from, to = loaded(inner), loaded(outer)
        if not from or not to then return nil, "fenced_rescue_unloaded" end
        local exact = edgeObject(row.positiveInside and from or to, row.north, row.sprite)
        if exact == nil then changed[#changed + 1] = row end
        if exact then
            if row.gate then layout.gates[#layout.gates + 1] = exact end
            if row.gate and edgeKey(row) == edgeKey(pen.gate) then layout.gate = exact
            elseif not seen[exact] then layout.panels[#layout.panels + 1] = exact end
            seen[exact] = true
        elseif get(from, "isBlockedTo", to) == false and get(to, "isBlockedTo", from) == false
            and get(from, "TreatAsSolidFloor") == true and get(to, "TreatAsSolidFloor") == true
            and get(to, "isSolid") ~= true and get(to, "isSolidTrans") ~= true then
            layout.openings[#layout.openings + 1] = { inside = from, outside = to }
        else
            layout.blocked = true
        end
    end
    cleanupCandidates(changed, layout.cleanup)
    layout.opening = layout.openings[1]
    return layout
end
