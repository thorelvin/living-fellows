-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Topology, Traversal = SC.Topology, SC.NativeTraversalActions
local tiles, at, checks, airStatus = {}, 1000, 0, "clear"
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end

local function invoke(object, name, ...)
    local method = object and object[name]
    if type(method) ~= "function" then return false end
    return pcall(method, object, ...)
end

local function call(object, name, ...)
    local okay, result = invoke(object, name, ...)
    return result, okay
end

local function key(x, y, z) return table.concat({ math.floor(x), math.floor(y), math.floor(z) }, ":") end
local function squareAt(x, y, z) return tiles[key(x, y, z)] end

SC.GameplayUtil = {
    call = call,
    position = function(row) if row then return row.x, row.y, row.z end end,
    gridSquare = squareAt,
    nowMs = function() return at end,
    squareStaticBlocker = function(square) return square.blocked and square or nil end,
    squareOccupyingObject = function(square) return square.furniture and square or nil end,
    safehouseBlocker = function(square) return square.denied == true end,
    squareObjects = function() end,
    hasMethod = function(object, name) return type(object[name]) == "function" end,
    listSize = function(list) return #list end,
    instanceOf = function(item, kind) return item.kind == kind end,
    inventory = function(actor) return actor.inventory end,
    containerContainsIdentity = function(source, item)
        for _, candidate in ipairs(source.items) do if candidate == item then return true end end
        return false
    end,
}

SCBridge = {
    ladderAirExitStatus = function() return airStatus end,
    ladderLandingStatus = function(square, radius)
        square.lastDangerRadius = radius
        return square.dangerStatus or "clear"
    end,
}

Traversal.configure({
    invoke = invoke,
    useProvider = function() end,
    stopDirect = function() return true end,
})
Topology.classifyEdge = function(_, _, to) return { traversable = to.walkable ~= false } end

local facings = { N = { 0, -1 }, S = { 0, 1 }, W = { -1, 0 }, E = { 1, 0 } }

local function tile(x, y, z, floor, facing)
    local square = { x = x, y = y, z = z, floor = floor == true }
    square.getX = function(self) return self.x end
    square.getY = function(self) return self.y end
    square.getZ = function(self) return self.z end
    square.TreatAsSolidFloor = function(self) return self.floor end
    square.isSolidFloor = square.TreatAsSolidFloor
    square.isSolid = function(self) return self.solid == true end
    square.isSolidTrans = function(self) return self.solidTrans == true end
    square.getLadder = function(self) return self.rung end
    square.isWallTo = function(self) return self.blockWall == true end
    square.isHoppableTo = function(self) return self.lowRail == true end
    square.getLadderUnder = function(self)
        for direction, offset in pairs(facings) do
            local below = squareAt(self.x - offset[1], self.y - offset[2], self.z - 1)
            if below and below.rung and below.rung.facing == direction then return below.rung end
        end
    end
    if facing then
        local properties = { has = function(_, flag) return flag == "ladder" .. facing end }
        square.rung = { facing = facing, getSquare = function() return square end,
            getProperties = function() return properties end }
    end
    tiles[key(x, y, z)] = square
    return square
end

local function stand(actor, square, x, y)
    actor.square = square
    actor.x, actor.y, actor.z = square.x + (x or .5), square.y + (y or .5), square.z
end

local function fixture(facing, floor, steps)
    tiles, at, airStatus = {}, 1000, "clear"
    Traversal.reset()
    floor, steps = floor or 0, steps or 3
    local x, y = 100, 110
    local offset = facings[facing]
    local lower = tile(x, y, floor, true, facing)
    local final
    for i = 1, steps - 1 do final = tile(x, y, floor + i, false, facing) end
    local air = tile(x, y, floor + steps, false)
    local top = tile(x + offset[1], y + offset[2], floor + steps, true)
    local walkOff = tile(top.x + offset[1], top.y + offset[2], top.z, true)
    local actor = { actionName = "idle", protected = false, starts = 0, reversals = 0, inventory = { items = {} } }
    actor.getX = function(self) return self.x end
    actor.getY = function(self) return self.y end
    actor.getZ = function(self) return self.z end
    actor.getCurrentSquare = function(self) return self.square end
    actor.getCurrentState = function(self) return self.state end
    actor.getCompanionActionStateName = function(self) return self.actionName end
    actor.getClimbLadder = function(_, square)
        if square.floor then return square.rung end
    end
    actor.getClimbLadderDown = function(_, square)
        local rung = square:getLadderUnder()
        if rung then
            local below = rung:getSquare()
            local above = squareAt(below.x, below.y, below.z + 1)
            if not above or (not above.floor and not above.rung) then return rung end
        end
    end
    actor.canClimbSheetRope = function(_, square) return square.rope == true end
    actor.canClimbDownSheetRope = actor.canClimbSheetRope
    actor.isCompanionVerticalClimbProtected = function(self) return self.protected end
    actor.isClimbingLadder = function(self) return self.pendingUp == true or self.state == "ClimbState" end
    actor.isClimbingDownLadder = function(self) return self.pendingDown == true or self.state == "ClimbDownState" end
    actor.getVariableBoolean = function(self, name) return name == "climbLadderLoop" and self.loop == true end
    actor.getVariableString = function(self) return self.ladderDirection end
    actor.cancelCompanionTraversal = function(self)
        if self.state then return false end
        self.protected, self.pendingUp, self.pendingDown = false, nil, nil
        return true
    end
    actor.getPrimaryHandItem = function(self) return self.primary end
    actor.getSecondaryHandItem = function(self) return self.secondary end
    actor.setPrimaryHandItem = function(self, item) self.primary = item end
    actor.setSecondaryHandItem = function(self, item) self.secondary = item end
    actor.climb = function(self) self.pendingUp, self.protected, self.starts = true, true, self.starts + 1 end
    actor.climbDown = function(self) self.pendingDown, self.protected, self.starts = true, true, self.starts + 1 end
    actor.reportEvent = function(self, name)
        assert(name == "EventClimbDown")
        self.reversals = self.reversals + 1
    end
    stand(actor, lower)
    return actor, lower, top, air, final or lower, walkOff
end

for _, facing in ipairs({ "N", "S", "W", "E" }) do
    local actor, bottom, top, air, upperRung, walkOff = fixture(facing)
    local link = Topology.ladderLink(bottom, actor)
    check(link and link.bottom == bottom and link.top == top and link.facing == facing, "exact facing geometry")
    check(link.upObject == bottom.rung and link.downObject == upperRung.rung, "ascent and descent retain separate objects")
    check(Topology.ladderLink(top, actor).key == link.key, "stable shared choke key")
    check(Topology.ladderCandidate(bottom) and Topology.ladderCandidate(top) and not Topology.ladderCandidate(walkOff),
        "read-only candidate rejects ordinary floor")
    check(Topology.ladderLink(upperRung, actor) == nil, "a rung is not a supported endpoint")
    air.blockWall = true
    check(Topology.ladderLink(top, actor) == nil, "a full wall blocks the exit")
    air.lowRail = true
    check(Topology.ladderLink(top, actor) ~= nil, "stock hoppable edge allows the landing")
    air.floor = true
    check(Topology.ladderLink(bottom, actor) == nil, "ceiling stops the shaft")
    air.floor, air.blockWall, air.lowRail = false, false, false
    top.furniture = true
    check(Topology.ladderLink(bottom, actor) == nil, "furniture refuses a landing")
    top.furniture, walkOff.walkable = false, false
    check(Topology.ladderLink(bottom, actor) == nil, "there must be space to leave the upper landing")
    walkOff.walkable, upperRung.solidTrans = true, true
    check(Topology.ladderLink(top, actor) == nil, "blocked intermediate piece must be refused")
    upperRung.solidTrans = false
    tiles[key(air.x, air.y, air.z)] = nil
    check(Topology.ladderLink(bottom, actor) ~= nil, "missing air tile in a loaded chunk is distinguishable")
    airStatus = "unknown"
    local unavailable, reason = Topology.ladderLink(bottom, actor)
    check(not unavailable and reason == "ladder_shaft_unavailable", "unloaded shaft is never treated as clear")
end

do
    local actor, bottom, top = fixture("W", -1, 1)
    local link = Topology.ladderLink(top, actor)
    check(link and link.bottom == bottom and link.bottomZ == -1 and link.topZ == 0,
        "one-piece sewer link retains negative floor")
    check(link.upObject == link.downObject, "one-piece shaft uses the same stock piece from either end")
end

local direct = { directNative = true }

do
    local actor, bottom, top = fixture("N")
    local link = Topology.ladderLink(bottom, actor)
    bottom.dangerStatus = "danger"
    local okay, reason = Traversal.ladderSafety(actor, link, true)
    check(not okay and reason == "ladder_danger_below" and bottom.lastDangerRadius == 8, "down uses exact 8m landing floor")
    check(not Traversal.ladderSafety(actor, link, false) and bottom.lastDangerRadius == 2, "up refuses close bottom danger")
    check(Traversal.ladderSafety(actor, link, false, { ladderEscape = true }) and top.lastDangerRadius == 4,
        "a verified escape may leave bottom danger for a clear top")
    top.dangerStatus = "danger"
    check(not Traversal.ladderSafety(actor, link, false, { ladderEscape = true }), "unsafe escape destination")
    top.dangerStatus, bottom.dangerStatus = "clear", "unknown"
    okay, reason = Traversal.ladderSafety(actor, link, true)
    check(not okay and reason == "ladder_danger_unassessed", "unknown bottom observation fails safe")
    bottom.dangerStatus = "clear"
    actor.getAttachedAnimals = function() return { {} } end
    check(not Traversal.ladderSafety(actor, link, false), "leashed animal must not climb")
end

do
    local actor, bottom, top = fixture("N")
    local link = Topology.ladderLink(bottom, actor)
    stand(actor, top, .06, .06)
    local okay, reason = Traversal.ladder(actor, "climb_down_ladder", { ladderLink = link }, direct)
    check(not okay and reason == "ladder_not_at_entrance" and actor.starts == 0, "misaligned descent is refused")
    local x, y, z = Traversal.ladderPose(link, true)
    check(x == top.x + .5 and y == top.y + .7 and z == top.z, "north descent follows stock pose")
    stand(actor, top, .5, .7)
    top.rope = true
    check(not Traversal.ladder(actor, "climb_down_ladder", { ladderLink = link }, direct), "stock rope must not steal the ladder start")
    top.rope = false
    local bag = { kind = "InventoryContainer", getContainer = function() return actor.inventory end,
        getWorldItem = function() end }
    actor.inventory.items[1], actor.primary = bag, bag
    check(Traversal.ladder(actor, "climb_down_ladder", { ladderLink = link }, direct), "valid descent submits")
    check(actor.primary == nil and actor.inventory.items[1] == bag, "exact heavy bag stowed before submission")
    check(Traversal.poll(actor) == "starting", "queued data alone cannot prove native motion")
    check(Traversal.cancel(actor) and actor.primary == bag and not actor.protected, "queued cancellation restores hand custody")
    check(Traversal.ladder(actor, "climb_down_ladder", { ladderLink = link }, direct), "later submission remains available")
    actor.actionName, actor.state, actor.pendingDown = "climbLadderDown", "ClimbDownState", nil
    local phase, _, receipt = Traversal.poll(actor)
    check(phase == "active" and receipt.kind == "ladder" and receipt.fromSquare == top and receipt.toSquare == bottom,
        "active receipt keeps the exact departure and arrival for routing and save")
    check(not Traversal.cancel(actor), "native traversal cannot be force cancelled")
    stand(actor, bottom)
    actor.state, actor.actionName = nil, "idle"
    check(Traversal.poll(actor) == "active", "transition retains ownership until native footing settles")
    actor.protected = false
    phase, reason = Traversal.poll(actor)
    check(phase == "completed" and reason == "ladder_destination_verified", "exact descent exit is verified")
    check(actor.primary == nil and actor.inventory.items[1] == bag, "successful climb keeps exact bag stowed")
end

do
    local actor, bottom, top, _, rung = fixture("E", 0, 2)
    local link = Topology.ladderLink(bottom, actor)
    check(Traversal.ladder(actor, "climb_ladder", { ladderLink = link }, direct), "native ascent submits")
    actor.actionName, actor.state, actor.pendingUp, actor.loop = "climbLadder", "ClimbState", nil, true
    stand(actor, rung)
    actor.z, bottom.dangerStatus = rung.z + .19, "danger"
    top.blocked, at = true, at + 300
    local phase, why = Traversal.poll(actor)
    check(phase == "active" and why == "ladder_recovery_pending" and actor.reversals == 0,
        "late obstruction must retain native ownership without unsafe reversal")
    bottom.dangerStatus, at = "clear", at + 300
    phase, why = Traversal.poll(actor)
    check(phase == "active" and why == "ladder_retreating" and actor.reversals == 1,
        "unchanged safe return shaft permits the stock reversal")
    at = at + 300
    Traversal.poll(actor)
    check(actor.reversals == 1, "stock reversal is requested once")
    stand(actor, bottom)
    actor.state, actor.actionName, actor.protected = nil, "idle", false
    phase, why = Traversal.poll(actor)
    check(phase == "failed" and why == "ladder_retreated", "return to the original footing never claims a crossing")
end

do
    local actor, bottom, top, _, rung = fixture("E", 0, 2)
    local link = Topology.ladderLink(bottom, actor)
    bottom.dangerStatus = "danger"
    check(Traversal.ladder(actor, "climb_ladder", { ladderLink = link, ladderEscape = true }, direct),
        "escape begins if the destination has been assessed clear")
    actor.actionName, actor.state, actor.pendingUp, actor.loop = "climbLadder", "ClimbState", nil, true
    stand(actor, rung)
    actor.z, top.dangerStatus, at = rung.z + .19, "danger", at + 300
    local phase, why = Traversal.poll(actor)
    check(phase == "active" and why == "ladder_recovery_pending"
        and top.lastDangerRadius == 4 and actor.reversals == 0,
        "new destination danger during escape keeps native ownership while the bottom is unsafe")
    bottom.dangerStatus, at = "clear", at + 300
    phase, why = Traversal.poll(actor)
    check(phase == "active" and why == "ladder_retreating" and actor.reversals == 1,
        "stock retreat can return through the same shaft once its bottom becomes safe")
end

SC_TEST_REPORT = "LADDER_NATIVE_PASS checks=" .. tostring(checks)
