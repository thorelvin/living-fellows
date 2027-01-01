-- SPDX-License-Identifier: MIT
local test = SC_TEST_DOORWAY
local floor = test.square(12, 12, 0)
local across = test.square(12, 11, 0)
local back = test.square(12, 13, 0)
local east = test.square(13, 12, 0)
local other = test.square(13, 13, 0)
local door = {}
floor.doors[across], across.doors[floor] = door, door
local actor = { x = 12.5, y = 14.5, z = 0, direction = IsoDirections.S }
test.actor = actor
local path = {}
function path:pathToLocationF(x, y, z) self.target = { x = x, y = y, z = z } end
function path:cancel() self.cancelled = true end
BehaviorResult = { Failed = 1, Succeeded = 2 }
function path:update()
    actor.x, actor.y, actor.z = self.target.x, self.target.y, self.target.z
    return BehaviorResult.Succeeded
end
function actor:getX() return self.x end
function actor:getY() return self.y end
function actor:getZ() return self.z end
function actor:getDir() return self.direction end
function actor:setIsFarming(_) end
function actor:setPath2(value) self.path2 = value end
function actor:getPathFindBehavior2() return path end
function actor:faceLocationF(...)
    assert(select("#", ...) == 2, "HOLD_DOORWAY_NATIVE_FACING_ARITY")
    local x, y = ...
    self.look = { x = x, y = y }
    if y < self.y then self.direction = IsoDirections.N end
end
local admitted, pending = 0, nil
local kit = {
    invoke = function(object, method, ...) return pcall(assert(object[method]), object, ...) end,
    queueTrackedWork = function(action)
        assert(action.character == actor and action.Type == "ISPathFindAction" and pending == nil)
        pending, admitted = action, admitted + 1
        return true, "native_action_queued"
    end,
}

local checks = 0
local function check(succeeded, label)
    assert(succeeded, "HOLD_DOORWAY_" .. label)
    checks = checks + 1
end
local function walk(x, y, z)
    local action = assert(pending)
    pending = nil
    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    action.action = {
        setPathfinding = function() end,
        setAllowedWhileDraggingCorpses = function() end,
        forceComplete = function(self) self.completed = true end,
    }
    queue.current, queue.queue[1] = action, action
    action:start()
    check(path.target.x == x and path.target.y == y and path.target.z == z, "STOCK_PATH_TO_TARGET")
    action:update()
    action:perform()
    check(action.action.completed and queue.current == nil and actor.look.x == 12.5
        and actor.look.y == 11.5 and actor.direction == IsoDirections.N, "STOCK_COMPLETION_TURNS_TOWARD_HALL")
end

local order, behavior, action = test.definitions.orders, test.definitions.behaviors, test.definitions.timedActions
check(test.spec.id == "example.doorway" and test.spec.name == "Hold the Doorway" and order.name == "hold_doorway"
    and order.menu == "ground" and order.label == "Hold the doorway" and not order.groupable, "PUBLIC_DEFINITIONS")
local owner = "watcher"
local ground = { menu = "ground", at = { x = 12, y = 12, z = 0 } }
check(order.available(owner, ground), "REAL_GROUND_DOOR_SELECTED")
check(not order.available(owner, { at = other }) and not order.available("stranger", ground), "NO_EMPTY_FLOOR_ORDER")
floor.doors[east] = {}
check(not order.available(owner, ground), "AMBIGUOUS_CORNER_REFUSED")
floor.doors[east] = nil
local intent = assert(order.apply(owner, order.payload(owner, ground), ground))
check(intent.behavior == "example.doorway:watch_doorway" and intent.data.dx == 0 and intent.data.dy == -1,
    "DURABLE_PLAIN_DOOR_SIDE")
local context = { order = "example.doorway:hold_doorway", at = actor, data = intent.data, threats = 0 }
local first = assert(behavior.propose(owner, context))
check(first.action == "example.doorway:take_post" and not first.data.retreat, "CALM_WATCH_OFFER")
check(action.start(actor, kit, first.data), "STOCK_WALK_QUEUED")
walk(12.5, 12.5, 0)
check(behavior.propose(owner, context) == nil, "NO_REPEATED_TURN_WHILE_FACING")

context.threats, context.recentThreats = 1, true
check(behavior.propose(owner, context) == nil, "CURRENT_FIGHT_HAS_PRIORITY")
context.threats = 0
floor.blocked[back] = true
check(behavior.propose(owner, context) == nil, "BLOCKED_BACK_EDGE_REFUSED")
floor.blocked[back] = nil
local retreat = assert(behavior.propose(owner, context))
check(retreat.data.retreat, "ONE_RECOVERY_STEP_OFFERED")
back.occupied = true
check(action.start(actor, kit, retreat.data) == false and admitted == 1, "NEWLY_OCCUPIED_BACKSTEP_REFUSED")
back.occupied = nil
check(action.start(actor, kit, retreat.data), "RECOVERY_WALK_QUEUED")
walk(12.5, 13.5, 0)
check(behavior.propose(owner, context) == nil, "NO_SECOND_BACKSTEP")
actor.y = 12.5
check(behavior.propose(owner, context) == nil, "SAME_PRESSURE_WINDOW_CANNOT_REPEAT")
actor.y, context.recentThreats = 13.5, false
local backToPost = assert(behavior.propose(owner, context))
check(not backToPost.data.retreat and action.start(actor, kit, backToPost.data), "RETURN_WHEN_CALM")
walk(12.5, 12.5, 0)

local turnAgain = assert(test.events["order.changed"])
turnAgain({ companion = owner })
local facing = assert(behavior.propose(owner, context))
check(action.start(actor, kit, facing.data) == false and admitted == 3, "ALREADY_FACING_SKIPS_NATIVE_QUEUE")
turnAgain({ companion = owner })
local fresh = assert(behavior.propose(owner, context))
actor.direction = IsoDirections.S
floor.doors[across] = nil
check(action.start(actor, kit, fresh.data) == false and admitted == 3, "LOST_DOOR_REFUSED_AT_START")
floor.doors[across] = door
actor.y = 11.5
check(action.start(actor, kit, fresh.data) == false and admitted == 3, "WRONG_SIDE_REFUSED_AT_START")
context.threats, context.recentThreats = 1, true
check(behavior.propose(owner, context) == nil, "FIGHT_BEYOND_DOOR_HAS_PRIORITY")
context.threats = 0
check(behavior.propose(owner, context) == nil, "NO_RETURN_THROUGH_DOOR_UNTIL_CALM")
context.recentThreats = false
check(not order.available(owner, { menu = "ground", at = { x = 12, y = 20, z = 0 } }), "NO_ORDER_WITHOUT_A_DOOR")
local comeBack = assert(behavior.propose(owner, context))
check(comeBack.data.comeBack and not comeBack.data.retreat
    and action.start(actor, kit, comeBack.data) and admitted == 4, "GUARD_COMES_BACK_THROUGH_DOOR")
walk(12.5, 12.5, 0)
actor.y = 2.5
check(behavior.propose(owner, context) == nil and action.start(actor, kit, comeBack.data) == false
    and admitted == 4, "NO_RETURN_FROM_FAR_AWAY")
actor.y, context.order = 12.5, "follow"
check(behavior.propose(owner, context) == nil, "CALLING_COMPANION_AWAY_ENDS_ORDER")

SC_TEST_REPORT = "HOLD_DOORWAY_EXAMPLE_PASS checks=" .. checks