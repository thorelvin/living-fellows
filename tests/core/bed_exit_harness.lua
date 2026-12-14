-- SPDX-License-Identifier: MIT
-- Native-shaped two-tile beds, solid seams, real geometry and exit controller.
local SC, checks = LivingFellows, 0
local function check(ok, message)
    checks = checks + 1
    assert(ok, "bed exit " .. checks .. ": " .. message)
end
local function list(values)
    return { size = function() return #values end, get = function(_, index) return values[index + 1] end }
end
local function scene(wide)
    local tiles, room, chunk, grid = {}, {}, {}, {}
    local function key(x, y) return x .. ":" .. y end
    local cell = { reads = 0 }
    function cell:getGridSquare(x, y, z)
        self.reads = self.reads + 1
        return z == 1 and tiles[key(x, y)] or nil
    end
    getCell = function() return cell end
    for x = 8, 14 do for y = 8, 14 do
        local tile = { x = x, y = y, z = 1, room = room, floor = true, blocked = true,
            objects = {}, moving = {}, walls = {}, windows = {}, doors = {}, fences = {} }
        function tile:getX() return self.x end
        function tile:getY() return self.y end
        function tile:getZ() return self.z end
        function tile:getRoom() return self.room end
        function tile:getCell() if not self.unloaded then return cell end end
        function tile:getChunk() if not self.unloaded then return chunk end end
        function tile:getObjects() return list(self.objects) end
        function tile:getMovingObjects() return list(self.moving) end
        function tile:getVehicleContainer() return self.vehicle end
        function tile:HasStairs() return self.stairs == true end
        function tile:TreatAsSolidFloor() return self.floor end
        function tile:isSolid() return self.bed == true or self.blocked end
        function tile:isSolidTrans() return false end
        function tile:isFree() return not self:isSolid() and not self.selfOccupied end
        function tile:isSafeToSpawn() return self.unsafe ~= true end
        function tile:isBlockedTo(other) return self.walls[other] == true end
        function tile:isWindowTo(other) return self.windows[other] == true end
        function tile:isDoorTo(other) return self.doors[other] == true end
        function tile:isHoppableTo(other) return self.fences[other] == true end
        function tile:testCollideAdjacent(_, dx, dy)
            local target = tiles[key(self.x + dx, self.y + dy)]
            return not target or target:isSolid() or self:isBlockedTo(target)
        end
        tiles[key(x, y)] = tile
    end end
    function grid:getWidth() return wide and 2 or 1 end
    function grid:getHeight() return 2 end
    function grid:getSpriteGridPosX(sprite) return sprite.gx end
    function grid:getSpriteGridPosY(sprite) return sprite.gy end
    local function bed(x, y)
        local pieces = {}
        for gy = 0, 1 do for gx = 0, grid:getWidth() - 1 do
            local sprite = { gx = gx, gy = gy }
            function sprite:getSpriteGrid() return grid end
            function sprite:getName() return "furniture_bedding_01_" .. self.gy end
            function sprite:getProperties() return { get = function(_, name)
                if name == "CustomName" then return "Hospital Bed" end
                if name == "BedType" then return "goodBed" end
                if name == "Facing" and wide then return "S" end
            end } end
            local piece = { square = tiles[key(x + gx, y + gy)] }
            function piece:getSquare() return self.square end
            function piece:getSprite() return sprite end
            function piece:isMoveAble() return true end
            function piece:getSurfaceOffset() return 30 end
            function piece:setSatChair(value) self.sat = value end
            piece.square.bed, piece.square.blocked = true, false
            piece.square.objects[#piece.square.objects + 1] = piece
            pieces[#pieces + 1] = piece
        end end
        return pieces
    end
    local pieces = bed(10, 10)
    local neighbor = bed(12, 10) -- Same sprite grid, a different placed mattress.
    local actor = { px = 10.5, py = 10.5, square = tiles["10:10"], inventory = {}, health = 100,
        collidable = false, context = "idle", owner = "none" }
    function actor:getX() return self.px end
    function actor:getY() return self.py end
    function actor:getZ() return 1 end
    function actor:getWidth() return 0.3 end
    function actor:getCurrentSquare() return self.square end
    function actor:getSquare() return self.square end
    function actor:isDead() return self.dead == true end
    function actor:isOnBed() return self.onBed == true end
    function actor:isSittingOnFurniture() return false end
    function actor:isSitOnGround() return false end
    function actor:getCurrentActionContextStateName() return self.context end
    function actor:getCompanionMovementOwner() return self.owner end
    function actor:getSitOnFurnitureObject() return self.object end
    function actor:setSitOnFurnitureObject(value) self.object = value end
    function actor:setCollidable(value) self.collidable = value end
    function actor:isCollidable() return self.collidable end
    function actor:setIgnoreMovement(value) self.ignoreMovement = value end
    function actor:setBlockMovement(value) self.blockMovement = value end
    function actor:setVariable(name, value) self[name] = value end
    local recoveries, originalCargo = 0, actor.inventory
    SC.Actor = { recover = function(value, target)
        check(value == actor and value.inventory == originalCargo and value.health == 100,
            "recovery retains the original living actor and exact inventory")
        recoveries = recoveries + 1
        if not actor.noopRecovery then
            actor.px, actor.py, actor.square = target.x + 0.5, target.y + 0.5, target
            SC.GameplayUtil.invalidateSpatial(actor)
        end
        return true
    end }
    return { actor = actor, pieces = pieces, neighbor = neighbor, tiles = tiles, room = room, cell = cell,
        exit = tiles["10:12"], count = function() return recoveries end }
end
local function startExit(f)
    f.actor.onBed, f.actor.object, f.actor.context = true, f.pieces[1], "onbed"
    check(not SC.NativeActions.leaveSeating(f.actor) and f.actor.object == f.pieces[1],
        "native get-up retains the actual bed reference")
    f.actor.context = "getup"
    check(not SC.NativeActions.leaveSeating(f.actor), "recovery waits through the real get-up pose")
    f.actor.context, f.actor.onBed = "idle", false
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1500
end
do
    local f = scene()
    f.exit.blocked = false
    local messages, previousPrint = {}, print
    print = function(message) messages[#messages + 1] = message end
    SC.NativeActions.rememberBedExit(f.actor, "initial alarm cause")
    startExit(f)
    check(#messages == 0, "bed get-up stays quiet while the native pose is active")
    SC.NativeActions.rememberBedExit(f.actor, "later recovery retry")
    check(SC.NativeActions.leaveSeating(f.actor), "native get-up eventually clears its bed")
    check(SC.NativeActions.leaveSeating(f.actor), "a standing retry still succeeds")
    print = previousPrint
    check(#messages == 1 and messages[1] == "initial alarm cause",
        "verified bed exit emits the first reason exactly once")
end

do
    local f = scene()
    f.exit.blocked = false
    check(f.tiles["10:10"]:testCollideAdjacent(f.actor, 0, 1, 0), "solid mattress seam reproduces the old adjacent-tile refusal")
    local targets, touching = SC.BedGeometry.exitTargets(f.pieces[1], f.actor)
    check(touching and #targets == 1 and targets[1] == f.exit, "the foot-side opening is found through this bed's own second segment")
    local okay, why = SC.NativeActions.leaveSeating(f.actor)
    check(okay and f.actor.square == f.exit and f.actor.collidable,
        "an orphaned bed-edge follower recovers to the clear floor centre: " .. tostring(why))
    check(f.cell.reads < 200, "recovery probes a bounded local footprint")
end
for _, barrier in ipairs({ "walls", "windows", "doors", "fences" }) do
    local f = scene()
    f.exit.blocked = false
    f.tiles["10:10"][barrier][f.tiles["10:11"]] = true
    check(not SC.NativeActions.leaveSeating(f.actor) and f.count() == 0,
        "recovery never crosses a real " .. barrier .. " edge within the mattress")
end
for _, obstruction in ipairs({ "floor", "unloaded", "stairs", "vehicle", "body", "furniture" }) do
    local f = scene()
    f.exit.blocked = false
    local foot = f.tiles["10:11"]
    if obstruction == "floor" then foot.floor = false
    elseif obstruction == "unloaded" then foot.unloaded = true
    elseif obstruction == "stairs" then foot.stairs = true
    elseif obstruction == "vehicle" then foot.vehicle = {}
    elseif obstruction == "body" then foot.moving = { { isCollidable = function() return true end } }
    else foot.objects[#foot.objects + 1] = { isMoveAble = function() return true end } end
    check(not SC.NativeActions.leaveSeating(f.actor) and f.count() == 0,
        "a bed segment with " .. obstruction .. " is never a recovery corridor")
end
do
    local f = scene()
    f.exit.blocked, f.exit.room = false, {}
    check(not SC.NativeActions.leaveSeating(f.actor) and f.count() == 0, "exit stays in the same upstairs room")
    f.exit.room = f.room
    check(not SC.NativeActions.leaveSeating(f.actor) and f.count() == 0, "a blocked exit pauses instead of scanning every frame")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1001
    check(SC.NativeActions.leaveSeating(f.actor) and f.count() == 1, "a newly clear exit is retried automatically after the pause")
end
do
    local f = scene()
    f.exit.blocked, f.exit.unsafe = false, true
    local targets = SC.BedGeometry.exitTargets(f.pieces[1], f.actor)
    check(#targets == 1 and targets[1] == f.exit,
        "a verified narrow aisle remains usable for an existing sleeper")
    f.tiles["9:10"].blocked = false
    targets = SC.BedGeometry.exitTargets(f.pieces[1], f.actor)
    check(#targets == 2 and targets[1] == f.tiles["9:10"],
        "both clear sides are retained, nearest first")
    startExit(f)
    f.actor.px, f.actor.py, f.actor.square = 10.5, 12.05, f.exit
    check(SC.NativeActions.leaveSeating(f.actor) and f.count() == 1,
        "an existing actor can recenter its narrow aisle even when native spawning rejects it")
end
do
    local f = scene()
    startExit(f)
    local tableTile, aisle = f.exit, f.tiles["11:12"]
    f.actor.px, f.actor.py, f.actor.square = 10.9, 12.05, tableTile
    tableTile.blocked, aisle.blocked, aisle.unsafe = false, false, true
    tableTile.objects = { { getSurfaceOffset = function() return 30 end } }
    function f.actor:isCompanionMovementClear(x, y, z)
        return self.clearEscape and x == 11.5 and y == 12.5 and z == 1
    end
    check(not SC.NativeActions.leaveSeating(f.actor) and f.count() == 0,
        "a table-overlapping get-up cannot escape without native clearance")
    f.actor.clearEscape = true
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1001
    check(SC.NativeActions.leaveSeating(f.actor) and f.actor.square == aisle,
        "get-up already clipped into a low table escapes to verified adjacent floor with the table intact")
    check(#tableTile.objects == 1, "exit recovery never deletes the low table")
end
do
    local f = scene()
    f.exit.blocked, f.tiles["9:10"].blocked = false, false
    local recover, attempted = SC.Actor.recover, 0
    SC.Actor.recoverBedExit = function(actor, bed, tile)
        attempted = attempted + 1
        check(bed == f.pieces[1], "bed-specific recovery retains the original bed")
        if attempted == 1 then return false end
        return recover(actor, tile)
    end
    check(SC.NativeActions.leaveSeating(f.actor) and attempted == 2,
        "a destination rejected at application time does not hide the next clear exit")
end
for _, obstruction in ipairs({ "walls", "windows", "doors", "fences", "body", "table", "room", "distance" }) do
    local f = scene()
    startExit(f)
    local source, target = f.exit, f.tiles["11:12"]
    f.actor.px, f.actor.py, f.actor.square = 10.9, 12.05, source
    source.blocked, target.blocked = false, false
    source.objects = { { getSurfaceOffset = function() return 30 end } }
    function f.actor:isCompanionMovementClear() return true end
    if obstruction == "body" then target.moving = { { isCollidable = function() return true end } }
    elseif obstruction == "table" then target.objects = { { getSurfaceOffset = function() return 30 end } }
    elseif obstruction == "room" then target.room = {}
    elseif obstruction == "distance" then f.actor.px = 10.01
    else source[obstruction][target] = true end
    check(not SC.NativeActions.leaveSeating(f.actor) and f.count() == 0,
        "leaving an existing table overlap still rejects " .. obstruction)
end
do
    local f = scene()
    f.tiles["13:10"].blocked = false
    check(not SC.NativeActions.leaveSeating(f.actor) and f.count() == 0,
        "another identical bed cannot be crossed to reach distant clear floor")
end
do
    local f = scene()
    local tableTile, clearSide = f.tiles["11:10"], f.exit
    tableTile.blocked, clearSide.blocked = false, false
    tableTile.objects = { { getSurfaceOffset = function() return 30 end,
        isMoveAble = function() return true end } }
    local targets, touching = SC.BedGeometry.exitTargets(f.pieces[1], f.actor)
    check(touching and #targets == 1 and targets[1] == clearSide,
        "a bedside table blocks its exit side while the other mattress end remains usable")
    check(SC.NativeActions.leaveSeating(f.actor) and f.actor.square == clearSide,
        "a table beside the bed is avoided instead of stepped through on get-up")
end
do
    local f = scene()
    f.exit.blocked = false
    startExit(f)
    f.actor.px, f.actor.py, f.actor.square = 10.5, 12.05, f.exit
    f.exit.selfOccupied, f.exit.moving = true, { f.actor }
    check(SC.NativeActions.leaveSeating(f.actor) and f.actor.py == 12.5 and f.count() == 1,
        "a stock 0.05-tile ejection is recentered until the entire collision capsule clears")
end
do
    local f = scene()
    f.exit.blocked = false
    startExit(f)
    f.actor.px, f.actor.py, f.actor.square = 10.5, 12.5, f.exit
    check(SC.NativeActions.leaveSeating(f.actor) and f.count() == 0,
        "an already clear native exit needs no corrective movement")
end
do
    local f = scene()
    f.exit.blocked = false
    f.actor.px, f.actor.py, f.actor.square = 10.5, 12.5, f.exit
    local position = SC.GameplayUtil.position
    SC.GameplayUtil.position = function(value)
        if value == f.actor then return 10.5, 10.5, 1 end
        return position(value)
    end
    local _, touching = SC.BedGeometry.exitTargets(f.pieces[1], f.actor)
    SC.GameplayUtil.position = position
    check(touching == false, "a stale decision-batch position cannot pull a clear actor back onto the mattress")
end
for _, blocked in ipairs({ false, true }) do
    local f = scene()
    f.exit.blocked = false
    startExit(f)
    f.actor.px, f.actor.py, f.actor.square = 10.5, 12.05, f.exit
    f.exit.moving = { f.actor, { isCollidable = function() return true end } }
    local nextFloor = f.tiles["11:12"]
    nextFloor.blocked = false
    f.exit.doors[nextFloor] = blocked
    local okay = SC.NativeActions.leaveSeating(f.actor)
    if blocked then
        check(not okay and f.count() == 0, "a crowded edge exit still cannot cross a door")
    else
        check(okay and f.actor.square == nextFloor and f.count() == 1,
            "two sleepers sharing an aisle tile do not permanently block bed-edge clearance")
    end
end
do
    local f = scene()
    f.exit.blocked = false
    startExit(f)
    f.actor.px, f.actor.py, f.actor.square = 10.5, 12.05, f.exit
    f.exit.objects = { { isMoveAble = function() return true end } }
    f.tiles["11:12"].blocked = false
    check(not SC.NativeActions.leaveSeating(f.actor) and f.count() == 0,
        "the aisle recovery does not cross unrelated furniture at its source")
end
do
    local f = scene()
    f.exit.blocked = false
    f.actor.noopRecovery = true
    local okay, why = SC.NativeActions.leaveSeating(f.actor)
    check(not okay and why == "standing_from_bed_exit_unverified" and f.count() == 1,
        "a provider reporting success without moving the actor cannot release the exit gate")
end
for _, owner in ipairs({ "attack", "grapple", "traversal", "corpse_drag" }) do
    local f = scene()
    f.exit.blocked, f.actor.owner = false, owner
    check(not SC.NativeActions.leaveSeating(f.actor) and f.count() == 0 and not f.actor.collidable,
        "native " .. owner .. " retains ownership of the actor")
end
do
    local f = scene()
    f.actor.dead = true
    check(SC.NativeActions.leaveSeating(f.actor) and f.count() == 0, "death releases exit state without moving the body")
end
do
    local f = scene()
    function f.actor:getX() return nil end
    local targets, touching, why = SC.BedGeometry.exitTargets(f.pieces[1], f.actor)
    check(#targets == 0 and touching == true and why == "bed_exit_position_unavailable",
        "unknown physical coordinates cannot be reported as a verified clear exit")
    check(not SC.NativeActions.leaveSeating(f.actor) and f.count() == 0,
        "missing coordinates keep the exit gated instead of inventing a displacement")
end
do
    local f = scene()
    for _, piece in ipairs(f.pieces) do
        local sprite = piece:getSprite()
        function sprite:getProperties() return { get = function(_, name)
            if name == "CustomName" then return "Bedside Table" end
        end } end
    end
    check(SC.NativeActions.seatingStatus(f.actor) == "standing" and f.count() == 0,
        "bedding-sheet bedside furniture is never misclassified as a bed")
end
do
    local f = scene()
    f.exit.blocked = false
    startExit(f)
    f.actor.square, f.actor.px, f.actor.py = f.neighbor[1]:getSquare(), 12.5, 10.5
    local original = SC.BedGeometry.exitTargets
    SC.BedGeometry.exitTargets = function(bed, actor)
        if actor.square == f.exit then return {}, false end
        if bed == f.pieces[1] then return { f.exit }, true end
        return {}, true
    end
    local okay = SC.NativeActions.leaveSeating(f.actor)
    SC.BedGeometry.exitTargets = original
    check(okay and f.actor.square == f.exit,
        "the exit controller retains the entered bed when a different bed is now underfoot")
end
do
    local actions = SC.NativeActions
    local previousBridge, previousSeating = SCBridge, SeatingManager
    local previousQueue, previousPath = ISTimedActionQueue, ISPathFindAction
    local previousRest, previousGetOnBed = ISRestAction, ISGetOnBedAction
    local queue
    ISTimedActionQueue = {
        getTimedActionQueue = function() return queue end,
        add = function(action) queue.queue[#queue.queue + 1] = action end,
    }
    SeatingManager = { getInstance = function()
        return { getFacingDirection = function() return "S" end }
    end }
    local function pathAction()
        return { setOnComplete = function() end, setOnFail = function() end }
    end
    ISPathFindAction = {
        pathToSitOnFurniture = pathAction,
        pathToLocationF = pathAction,
    }
    ISRestAction = { new = function() return {} end }
    ISGetOnBedAction = ISRestAction

    local function startSleep(cot, wide)
        local f = scene(wide)
        f.exit.blocked = false
        if wide then f.tiles["9:11"].blocked = false end
        if cot then
            local sprite = f.pieces[1]:getSprite()
            function sprite:getSpriteGrid() return nil end
        end
        queue = { queue = {}, tick = function() end }
        local okay, reason = actions.dispatch(f.actor, "walk",
            { action = "rest_bed", object = f.pieces[1] }, { directNative = true })
        check(okay, "native rest tracks the requested bed: " .. tostring(reason))
        local record = actions._bedRestForTests(f.actor)
        f.actor.onBed, f.actor.object = not cot, record.object
        function f.actor:getVariableBoolean(name) return self[name] == true end
        return f
    end

    local entering = startSleep()
    local actor = entering.actor
    local record = actions._bedRestForTests(actor)
    local status, startedAt, detail = actions.bedStatus(actor)
    check(status == "entering" and startedAt == SC_TEST_CLOCK and detail == nil,
        "the stock bed pose can be active before the entry animation finishes")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1600
    status, startedAt, detail = actions.bedStatus(actor)
    check(status == "entering" and detail == nil,
        "a motionless stock entry cannot settle before the OnBedStarted end event")
    actor.OnBedStarted = true
    status, startedAt, detail = actions.bedStatus(actor)
    check(status == "entered" and detail == nil,
        "the exact normalized bed settles after the stock end event without losing its pose")

    actor.object = entering.neighbor[1]
    status, startedAt, detail = actions.bedStatus(actor)
    check(status == "failed" and detail == "native_bed_target_mismatch",
        "another bed with the same sprite grid cannot satisfy a tracked bed entry")
    actor.object = nil
    status, startedAt, detail = actions.bedStatus(actor)
    check(status == "failed" and detail == "native_bed_target_unavailable",
        "an on-bed flag without its reported object cannot complete entry")
    actor.object, actor.onBed = record.object, false
    queue.queue = {}
    status, startedAt, detail = actions.bedStatus(actor)
    check(status == "failed" and detail == "native_bed_pose_lost",
        "a vanished pose and finished native action report its terminal state")
    record.failed, record.failure = true, "bed_mattress_alignment_failed"
    record.alignmentFailure = "verified native pillow shift refusal"
    status, startedAt, detail = actions.bedStatus(actor)
    check(status == "failed" and detail == record.alignmentFailure,
        "the stored native alignment refusal survives the terminal status")

    local restored = scene()
    restored.actor.onBed = true
    status, startedAt, detail = actions.bedStatus(restored.actor)
    check(status == "entered" and startedAt == nil and detail == nil,
        "an already sleeping actor can still report the bed pose after a reload without a task record")

    local cot = startSleep(true)
    function cot.actor:isSittingOnFurniture() return true end
    check(actions.bedStatus(cot.actor) == "entering",
        "a seated cot retains its ordinary furniture path")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1600
    check(actions.bedStatus(cot.actor) == "entered",
        "a stationary cot pose can still settle without the lying-bed event")

    local foot = startSleep(false, true)
    local footActor = foot.actor
    local footRecord = actions._bedRestForTests(footActor)
    check(footRecord.bedEntry.pillow and footRecord.object == foot.pieces[3],
        "the south-facing double bed tracks the normalized foot piece and its pillow")
    -- Preserve Kenneth's fractional settled root on the native foot tile.
    footActor.px, footActor.py, footActor.square = 10.7764, 11.5586, foot.pieces[3]:getSquare()
    footActor.OnBedStarted = true
    local shifts, lifts, renders = 0, 0, 0
    SCBridge = {
        shiftOnBedPoseTowardPillow = function()
            shifts = shifts + 1
            return false
        end,
        setOnBedRenderLift = function()
            lifts = lifts + 1
            return true
        end,
        getLastFailure = function() return "shifted coordinates do not fall inside pillow square" end,
        alignSleepingBedModel = function(value, bed)
            check(value == footActor and bed == footRecord.object,
                "render centering uses the same verified double-bed object")
            renders = renders + 1
            return true
        end,
    }
    check(actions.bedStatus(footActor) == "entered"
        and actions.bedStatus(footActor) == "entered" and footRecord.mattressPositionVerified == true
        and shifts == 0 and lifts == 0 and footActor.square == foot.pieces[3]:getSquare()
        and footActor.px == 10.7764 and footActor.py == 11.5586,
        "a settled native foot anchor remains on its own mattress without a physical shift or lift")
    function footActor:getCompanionActiveAnimationNames() return "Bob_Asleep" end
    actions.alignSleepingBedModel(footActor)
    check(renders == 1, "a verified double-bed sleeper can use render centering")

    local off = startSleep(false, true)
    off.actor.px, off.actor.py, off.actor.square = 9.7764, 11.5586, off.tiles["9:11"]
    off.actor.OnBedStarted = true
    check(actions.bedStatus(off.actor) == "entering" and shifts == 1 and lifts == 0,
        "a native root outside the selected mattress must use checked physical recovery")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1500
    status, startedAt, detail = actions.bedStatus(off.actor)
    check(status == "failed" and shifts == 2 and lifts == 0
        and detail == "shifted coordinates do not fall inside pillow square"
        and not actions._bedRestForTests(off.actor).mattressPositionVerified,
        "a rejected off-mattress shift remains bounded and preserves its native reason")

    local side = startSleep(false, true)
    side.actor.px, side.actor.py, side.actor.square = 9.7764, 10.5586, side.tiles["9:10"]
    side.actor.OnBedStarted = true
    SCBridge.shiftOnBedPoseTowardPillow = function(value, x, y, z)
        check(value == side.actor and x == 10 and y == 10 and z == 1,
            "off-mattress correction asks the native bridge for the exact pillow")
        value.px, value.square = 10.2764, side.pieces[1]:getSquare()
        shifts = shifts + 1
        return true
    end
    check(actions.bedStatus(side.actor) == "entered"
        and actions._bedRestForTests(side.actor).mattressPositionVerified and shifts == 3 and lifts == 0,
        "a successful native correction completes entry without a legacy render lift")

    local f, attempts = startSleep(), 0
    SCBridge = { alignSleepingBedModel = function(actor, bed)
        check(actor == f.actor and bed == f.pieces[1], "alignment uses the tracked actor and mattress")
        attempts = attempts + 1
        return true
    end }
    function f.actor:getCompanionActiveAnimationNames() return self.clips end
    f.actor.clips = "Bob_Asleep|Bob_AwakeToAsleep"
    actions.alignSleepingBedModel(f.actor)
    check(attempts == 0, "alignment waits for the lying blend to finish")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1200
    f.actor.clips = "Bob_Asleep"
    actions.alignSleepingBedModel(f.actor)
    actions.alignSleepingBedModel(f.actor)
    check(attempts == 1, "settled sleep aligns immediately and only once")

    f = startSleep()
    function f.actor:getCompanionActiveAnimationNames() return "Bob_Asleep|Bob_AwakeToAsleep" end
    actions.alignSleepingBedModel(f.actor)
    SC_TEST_CLOCK = SC_TEST_CLOCK + 4500
    actions.alignSleepingBedModel(f.actor)
    check(attempts == 1, "a known blend still delays alignment past the fallback timer")

    f = startSleep()
    actions.alignSleepingBedModel(f.actor)
    SC_TEST_CLOCK = SC_TEST_CLOCK + 4499
    actions.alignSleepingBedModel(f.actor)
    check(attempts == 1, "without animation reporting, alignment waits for the old timer")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1
    actions.alignSleepingBedModel(f.actor)
    check(attempts == 2, "timer still aligns an actor without animation reporting")

    f = startSleep()
    function f.actor:getCompanionActiveAnimationNames() return "Bob_Asleep|Bob_AwakeToAsleep" end
    actions.alignSleepingBedModel(f.actor)
    SC_TEST_CLOCK = SC_TEST_CLOCK + 14999
    actions.alignSleepingBedModel(f.actor)
    check(attempts == 2, "a second track delays alignment until just short of its upper bound")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1
    actions.alignSleepingBedModel(f.actor)
    check(attempts == 3, "a track that never fades cannot keep the sleeping model unaligned")

    SCBridge, SeatingManager = previousBridge, previousSeating
    ISTimedActionQueue, ISPathFindAction = previousQueue, previousPath
    ISRestAction, ISGetOnBedAction = previousRest, previousGetOnBed
end
SC_TEST_REPORT = "BED_EXIT_PASS checks=" .. checks .. " native-seam=true capsule=true ownership=true bounded=true"
